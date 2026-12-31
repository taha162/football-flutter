import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'repository.dart' show publicUrl;

/// The emoji on one message (…0069): how many members chose each, the most
/// chosen first, and which is the member's own.
@immutable
class Reactions {
  const Reactions(this.counts, {this.mine});

  /// From the database's list ({emoji, count}, already in order).
  factory Reactions.fromCounts(Object? counts, {String? mine}) => Reactions([
    if (counts is List)
      for (final x in counts)
        if (x is Map && x['emoji'] is String && x['count'] is num && (x['count'] as num) > 0) (emoji: x['emoji'] as String, count: (x['count'] as num).toInt()),
  ], mine: mine);

  static const none = Reactions([]);

  final List<({String emoji, int count})> counts;
  final String? mine;

  bool get isEmpty => counts.isEmpty;
  int get total => counts.fold(0, (n, x) => n + x.count);

  /// As it will be once the member chooses [emoji] (or takes theirs back,
  /// null): shown at once, before the database answers.
  Reactions choosing(String? emoji) {
    final next = <String, int>{for (final x in counts) x.emoji: x.count};
    if (mine case final old?) next[old] = (next[old] ?? 1) - 1;
    if (emoji != null) next[emoji] = (next[emoji] ?? 0) + 1;
    final list = [
      for (final e in next.entries)
        if (e.value > 0) (emoji: e.key, count: e.value),
    ];
    // The order the database gives: the most chosen first, then the earliest.
    final at = {for (final (i, x) in list.indexed) x.emoji: i};
    list.sort((a, b) => a.count != b.count ? b.count.compareTo(a.count) : at[a.emoji]!.compareTo(at[b.emoji]!));
    return Reactions(list, mine: emoji);
  }
}

/// Someone who reacted to a message.
typedef Reactor = ({String id, String name, String? avatarUrl, String emoji});

SupabaseClient get _db => Supabase.instance.client;

/// The reactions on [ids], the conversation's messages on the screen. Asked
/// for even with none: whether the database keeps them at all shows by it.
Future<Map<int, Reactions>> loadReactions(String conversationId, List<int> ids) async {
  final rows = await _db.rpc('message_reactions_of', params: {'p_conversation_id': conversationId, 'p_message_ids': ids});
  final counts = <int, List<({String emoji, int count})>>{};
  final mine = <int, String>{};
  for (final r in rows as List) {
    final id = (r['message_id'] as num).toInt();
    final emoji = r['emoji'] as String;
    (counts[id] ??= []).add((emoji: emoji, count: (r['count'] as num).toInt()));
    if (r['mine'] == true) mine[id] = emoji;
  }
  return {for (final e in counts.entries) e.key: Reactions(e.value, mine: mine[e.key])};
}

/// The member's reaction to a message: [emoji], or null to take it back.
Future<Reactions> sendReaction(int messageId, String? emoji) async {
  final counts = await _db.rpc('react_to_message', params: {'p_message_id': messageId, 'p_emoji': emoji});
  return Reactions.fromCounts(counts, mine: emoji);
}

/// Who reacted to a message: the member first, then the newest.
Future<List<Reactor>> loadReactors(int messageId) async {
  final rows = await _db.rpc('message_reactors', params: {'p_message_id': messageId});
  return [
    for (final r in rows as List)
      (
        id: r['user_id'] as String,
        name: r['display_name'] as String? ?? '',
        avatarUrl: publicUrl('avatars', r['avatar_path'] as String?),
        emoji: r['emoji'] as String,
      ),
  ];
}

/// What others do to a conversation's messages, the moment they do it: its
/// private topic says a message's id, who changed theirs, and what it shows now.
class ReactionFeed {
  ReactionFeed(String conversationId, {required this.onChange, required this.onJoined}) {
    // Widget tests have no server to listen to.
    if (!kIsWeb && Platform.environment.containsKey('FLUTTER_TEST')) return;
    _channel = _db
        .channel('reactions:$conversationId', opts: const RealtimeChannelConfig(private: true))
        .onBroadcast(event: 'changed', callback: _take)
        .subscribe((status, _) {
          // Also when the connection comes back: what was missed is read again.
          if (status == RealtimeSubscribeStatus.subscribed) onJoined();
        });
  }

  final void Function(int messageId, String? by, String? emoji, Object? counts) onChange;
  final VoidCallback onJoined;
  RealtimeChannel? _channel;

  void _take(Map<String, dynamic> message) {
    final inner = message['payload'];
    final p = inner is Map ? inner : message;
    final id = p['id'];
    if (p['kind'] != 'reaction' || id is! num) return;
    onChange(id.toInt(), p['by'] as String?, p['emoji'] as String?, p['counts']);
  }

  void dispose() {
    final ch = _channel;
    if (ch != null) _db.removeChannel(ch);
  }
}
