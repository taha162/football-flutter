import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/errors.dart';
import '../../core/texts.dart';
import '../../data/repository.dart';
import '../../ui/glass.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/report.dart';
import '../../ui/toast.dart';

SupabaseClient get _db => Supabase.instance.client;

/// The member's own settings for one conversation (the site's
/// conversation_prefs): only they see them.
class ConversationPrefs {
  const ConversationPrefs({this.pinned = false, this.muted = false, this.favorite = false, this.nickname});

  final bool pinned, muted, favorite;
  final String? nickname;
}

Future<ConversationPrefs> loadConversationPrefs(String conversationId, String userId) async {
  try {
    final r = await _db
        .from('conversation_prefs')
        .select('pinned_at, muted_until, favorite, nickname')
        .eq('conversation_id', conversationId)
        .eq('user_id', userId)
        .maybeSingle();
    if (r == null) return const ConversationPrefs();
    final until = r['muted_until'] as String?;
    return ConversationPrefs(
      pinned: r['pinned_at'] != null,
      muted: until != null && (until == 'infinity' || (DateTime.tryParse(until)?.isAfter(DateTime.now()) ?? false)),
      favorite: r['favorite'] == true,
      nickname: r['nickname'] as String?,
    );
  } catch (_) {
    return const ConversationPrefs();
  }
}

/// What a choice did: nothing, a setting changed (read the list again), or
/// the conversation was deleted for the member (leave it).
enum ConversationChange { none, changed, cleared }

/// The options of a conversation, from a long press in the list or «⋯» in
/// the chat: pin, mute, favourite, a nickname, group info, the other
/// member's page, block, report, delete for me.
Future<ConversationChange> showConversationOptions(
  BuildContext context, {
  required String conversationId,
  required String kind,
  required String title,
  required ConversationPrefs prefs,
  ({String id, String name})? other,
  bool inChat = false,
}) async {
  HapticFeedback.selectionClick();
  final options = <(String, GlassAction)>[
    ('pin', GlassAction(prefs.pinned ? st('messages.unpin') : st('messages.pin'), icon: PhRegular.pushPin)),
    ('mute', GlassAction(prefs.muted ? st('messages.unmute') : st('messages.mute'), icon: prefs.muted ? PhRegular.bell : PhRegular.bellSlash)),
    ('favorite', GlassAction(prefs.favorite ? st('messages.unfavorite') : st('messages.favorite'), icon: PhRegular.star)),
    ('nickname', GlassAction(prefs.nickname == null ? st('messages.addNickname') : st('messages.editNickname'), icon: PhRegular.pencilSimple)),
    if (kind == 'group') ('group', GlassAction(st('messages.groupInfo'), icon: PhRegular.usersThree)),
    if (other != null && inChat) ('profile', GlassAction('صفحة ${other.name}', icon: PhRegular.userCircle)),
    if (other != null) ('block', GlassAction(st('player.block'), icon: PhRegular.prohibit, destructive: true)),
    if (other != null) ('report', GlassAction(st('report.open'), icon: PhRegular.flag, destructive: true)),
    ('clear', GlassAction(st('messages.deleteChat'), icon: PhRegular.trash, destructive: true)),
  ];
  final i = await showGlassOptions(context, title: title, options: [for (final o in options) o.$2]);
  if (i == null || !context.mounted) return ConversationChange.none;

  Future<ConversationChange> run(String fn, Map<String, Object?> params, {String? done, ConversationChange result = ConversationChange.changed}) async {
    try {
      await _db.rpc(fn, params: params);
      if (done != null && context.mounted) showToast(context, done, tone: Tone.success);
      return result;
    } catch (e) {
      if (context.mounted) showToast(context, errorText(dbCode(e)), tone: Tone.danger);
      return ConversationChange.none;
    }
  }

  final id = {'p_conversation_id': conversationId};
  switch (options[i].$1) {
    case 'pin':
      return run('pin_conversation', {...id, 'p_pinned': !prefs.pinned});
    case 'mute':
      if (prefs.muted) return run('mute_conversation', {...id, 'p_hours': 0});
      const hours = [8, 168, -1];
      final h = await showGlassOptions(
        context,
        title: st('messages.muteTitle'),
        options: [
          GlassAction(st('messages.mute8h'), icon: PhRegular.clock),
          GlassAction(st('messages.muteWeek'), icon: PhRegular.calendarBlank),
          GlassAction(st('messages.muteAlways'), icon: PhRegular.bellSlash),
        ],
      );
      if (h == null || !context.mounted) return ConversationChange.none;
      return run('mute_conversation', {...id, 'p_hours': hours[h]}, done: st('messages.muted'));
    case 'favorite':
      return run('favorite_conversation', {...id, 'p_favorite': !prefs.favorite});
    case 'nickname':
      final name = await askInAlert(
        context,
        title: st('messages.nicknameTitle'),
        message: st('messages.nicknameHint'),
        placeholder: st('messages.nicknameLabel'),
        saveLabel: 'حفظ',
        maxLength: 40,
        initial: prefs.nickname ?? '',
      );
      if (name == null || !context.mounted) return ConversationChange.none;
      return run('set_conversation_nickname', {...id, 'p_nickname': name});
    case 'group':
      context.push('/group/$conversationId');
      return ConversationChange.none;
    case 'profile':
      context.push('/player/${other!.id}');
      return ConversationChange.none;
    case 'block':
      final ok = await confirmDialog(
        context,
        title: 'حظر ${other!.name}؟',
        body: 'لن يراسلك ولن يرى متى كنت نشطاً.',
        confirm: st('player.block'),
        cancel: 'تراجع',
        destructive: true,
      );
      if (!ok || !context.mounted) return ConversationChange.none;
      return run('block_user', {'p_user_id': other.id}, done: st('success.user_blocked'));
    case 'report':
      await openReport(context, 'user', other!.id);
      return ConversationChange.none;
    case 'clear':
      final ok = await confirmDialog(
        context,
        title: st('messages.deleteChatTitle'),
        body: st('messages.deleteChatBody'),
        confirm: st('messages.delete'),
        destructive: true,
      );
      if (!ok || !context.mounted) return ConversationChange.none;
      return run('clear_conversation', id, result: ConversationChange.cleared);
  }
  return ConversationChange.none;
}
