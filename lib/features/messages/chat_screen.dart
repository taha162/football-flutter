import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/audio_focus.dart';
import '../../core/calls.dart';
import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/media.dart';
import '../../core/upload.dart' show pickPicture;
import '../../core/session.dart';
import '../../core/site_api.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../core/unread.dart';
import '../calls/group_call_bar.dart';
import 'conversation_options.dart';
import 'message_menu.dart';
import 'message_tile.dart';
import 'reactions.dart';
import 'swipe_to_reply.dart';
import '../../data/models.dart';
import '../../data/reactions.dart';
import '../../data/repository.dart';
import '../../ui/kit.dart';
import '../../ui/person.dart';
import '../../ui/link_text.dart' show splitLinks;
import '../../ui/message_text.dart';
import '../../ui/bits.dart';
import '../../ui/emoji.dart';
import '../../ui/emoji_motion.dart';
import '../../ui/emoji_picker.dart';
import '../../ui/glass.dart';
import '../../ui/image_editor.dart';
import '../../ui/media_player.dart';
import '../../ui/motion_icons.dart';
import '../../ui/report.dart';
import '../../ui/toast.dart';
import '../../ui/icons.dart';
import '../../ui/form.dart';

/// One conversation: its latest messages, live; text to send. Pictures show
/// as signed thumbnails (tap to see them whole); voice, video, places and
/// calls are named until this version plays them.
class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, required this.conversationId, this.title});

  final String conversationId;
  final String? title;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> with SingleTickerProviderStateMixin {
  final _input = EmojiTextController();
  List<ChatMessage>? _messages;
  final _names = <String, String>{};
  bool _group = false;
  String _kind = '';
  bool _locked = false;
  bool _sending = false;
  String? _error;
  RealtimeChannel? _channel;
  CallPeer? _peer;

  String? get _me => ref.read(authProvider).userId;

  late final UnreadCounts _unread;

  /// The message being answered (swiped), shown above the composer.
  ChatMessage? _replyTo;

  /// One's own message being changed, in the place it was written; and what
  /// was being written there, which comes back after it.
  ChatMessage? _editing;
  String _draft = '';

  void _startEdit(ChatMessage m) {
    if (_editing == null) _draft = _input.text;
    setState(() {
      _editing = m;
      _replyTo = null;
      _error = null;
    });
    _write(m.body);
    _focus.requestFocus();
  }

  void _stopEdit() {
    if (_editing == null) return;
    setState(() => _editing = null);
    _write(_draft);
    _draft = '';
  }

  void _write(String text) => _input.value = TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: text.length),
  );

  void _replaceMessage(int id, ChatMessage Function(ChatMessage) change) =>
      setState(() => _messages = [for (final x in _messages ?? const <ChatMessage>[]) x.id == id ? change(x) : x]);

  /// The new text shows at once; if it couldn't be saved the message is as it
  /// was, and the text is back in the bar to try again.
  Future<void> _saveEdit() async {
    final m = _editing;
    final text = _input.text.trim();
    if (m == null || text.isEmpty) return;
    _stopEdit();
    if (text == m.body) return;
    HapticFeedback.lightImpact();
    _replaceMessage(m.id, (x) => x.edited(text));
    try {
      await Supabase.instance.client.rpc('edit_message', params: {'p_message_id': m.id, 'p_body': text});
    } catch (e) {
      if (!mounted) return;
      HapticFeedback.heavyImpact();
      _replaceMessage(m.id, (x) => x.deleted ? x : m);
      // Not over something else begun meanwhile.
      if (_editing == null && _input.text == _draft) {
        _startEdit(m);
        _write(text);
      }
      setState(() => _error = dbCode(e));
    }
  }

  /// A group's own photo.
  String? _photo;
  String? _groupTitle;

  @override
  void initState() {
    super.initState();
    _input.addListener(() => setState(() {}));
    _unread = ref.read(unreadProvider);
    _life = AppLifecycleListener(onResume: _showUnseen);
    _load();
    _channel = Supabase.instance.client
        .channel('chat:${widget.conversationId}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'messages',
          filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'conversation_id', value: widget.conversationId),
          callback: _onChange,
        )
        .subscribe();
    // A safety net under the live feed: whatever arrived (or the app came
    // back), and every 8 seconds, the newest messages are asked for.
    _unread.activity.addListener(_catchUp);
    _poll = Timer.periodic(const Duration(seconds: 8), (_) => _catchUp());
  }

  Timer? _poll;
  bool _catching = false;

  /// Whether this chat is on top (no other page over it), and whether
  /// something arrived in it that the member hasn't been shown yet.
  bool _onTop = true, _unseen = false;
  late final AppLifecycleListener _life;

  /// The chat stays open behind another app, a locked screen or another page,
  /// and messages still reach it there: those are delivered, not read.
  void _markSeen() {
    final state = WidgetsBinding.instance.lifecycleState;
    _unseen = !_onTop || (state != null && state != AppLifecycleState.resumed);
    if (!_unseen) markRead(widget.conversationId);
  }

  void _showUnseen() {
    if (_unseen) _markSeen();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Off for a page under another one, on again when it comes back.
    final onTop = TickerMode.valuesOf(context).enabled;
    if (onTop == _onTop) return;
    _onTop = onTop;
    if (onTop) _showUnseen();
  }

  /// Adds the messages newer than the newest shown (cheap: by their key).
  Future<void> _catchUp() async {
    final list = _messages;
    if (_catching || list == null || !mounted) return;
    _catching = true;
    try {
      final newest = list.isEmpty ? 0 : list.first.id;
      final fresh = await newerMessages(widget.conversationId, newest);
      if (fresh.isEmpty || !mounted) return;
      setState(() {
        final merged = [...?_messages];
        for (final m in fresh) {
          final at = merged.indexWhere((x) => x.id == m.id);
          at >= 0 ? merged[at] = m : merged.add(m);
        }
        merged.sort(_newestFirst);
        _messages = merged;
        _arrived.addAll([for (final m in fresh) m.id]);
      });
      if (fresh.any((m) => m.senderId != _me)) {
        _markSeen();
        _fetchNames(fresh);
      }
    } catch (_) {
      // Offline: the next tick tries again.
    } finally {
      _catching = false;
    }
  }

  @override
  void dispose() {
    _unread.activity.removeListener(_catchUp);
    _poll?.cancel();
    _life.dispose();
    _focus.dispose();
    _panel.dispose();
    _panelWait?.cancel();
    _feed?.dispose();
    // What was read here no longer counts on the Messages tab.
    _unread.refresh();
    _input.dispose();
    _recTick?.cancel();
    _recorder?.stop(keep: false);
    _upload?.cancel();
    final rc = _receipts;
    if (rc != null) Supabase.instance.client.removeChannel(rc);
    final ch = _channel;
    if (ch != null) Supabase.instance.client.removeChannel(ch);
    super.dispose();
  }

  // Attachments: a picture, a video (with its progress), a voice note, a place.
  VoiceRecorder? _recorder;
  Timer? _recTick;
  Duration _recElapsed = Duration.zero;
  VideoUpload? _upload;
  double? _progress;

  /// Puts a problem into words: the site's codes, and the phone's own.
  static String _problem(String code) => switch (code) {
    'location_denied' => 'اسمح للتطبيق بمعرفة موقعك من إعدادات الهاتف لإرساله.',
    'location_off' || 'location_failed' => st('messages.locationFailed'),
    'mic_denied' => 'لم يُسمح باستخدام الميكروفون. فعّله من إعدادات هاتفك (الإعدادات ← الملعب ← الميكروفون) ثم حاول مجدداً.',
    'record_failed' => st('messages.recordFailed'),
    'in_call' => 'لا يمكن تسجيل رسالة صوتية أثناء مكالمة. أنهِ المكالمة ثم سجّل.',
    'record_limit' => st('messages.recordLimit'),
    _ => errorText(code),
  };

  Future<void> _sent(Future<SiteResult> run) async {
    setState(() {
      _sending = true;
      _error = null;
    });
    final res = await run;
    if (!mounted) return;
    setState(() => _sending = false);
    if (res.data['cancelled'] == true) return;
    if (!res.ok) {
      setState(() => _error = res.error);
      return;
    }
    HapticFeedback.lightImpact();
  }

  /// A picture: seen and cropped first, then sent.
  Future<void> _sendPicture(ImageSource source) async {
    final picked = await pickPicture(source, max: 1600);
    if (picked == null || !mounted) return;
    final ready = await editPicture(context, picked);
    if (ready == null || !mounted) return;
    await _sent(sendAttachment(widget.conversationId, file: ready));
  }

  Future<void> _attach(BuildContext source) async {
    FocusScope.of(context).unfocus();
    final choices = <(GlassAction, Future<void> Function())>[
      (const GlassAction('صورة من المعرض', icon: PhFill.image), () => _sendPicture(ImageSource.gallery)),
      (const GlassAction('التقاط صورة', icon: PhFill.camera), () => _sendPicture(ImageSource.camera)),
      (const GlassAction('فيديو من المعرض', icon: PhFill.videoCamera), () => _sendVideo(ImageSource.gallery)),
      (const GlassAction('تصوير فيديو', icon: PhFill.videoCamera), () => _sendVideo(ImageSource.camera)),
      (GlassAction(st('messages.shareLocation'), icon: PhFill.mapPin), () => _sent(sendLocation(widget.conversationId))),
    ];
    final i = await showGlassOptions(context, title: st('messages.attach'), options: [for (final c in choices) c.$1]);
    if (i != null) await choices[i].$2();
  }

  Future<void> _sendVideo(ImageSource source) async {
    setState(() => _error = null);
    final picked = await pickVideo(source);
    if (!mounted) return;
    if (picked.error != null) return setState(() => _error = picked.error);
    final video = picked.video;
    if (video == null) return;
    final upload = _upload = VideoUpload();
    final body = _input.text.trim();
    setState(() {
      _sending = true;
      _progress = 0;
    });
    final res = await upload.send(widget.conversationId, video, body, (p) {
      if (mounted) setState(() => _progress = p);
    });
    if (!mounted) return;
    _upload = null;
    setState(() {
      _sending = false;
      _progress = null;
      if (!res.ok && res.error != 'upload_cancelled') _error = res.error;
    });
    if (res.ok) {
      HapticFeedback.mediumImpact();
      if (body.isNotEmpty) _input.clear();
    }
  }

  Future<void> _startRecording() async {
    FocusScope.of(context).unfocus();
    // The microphone is the call's: recording would take it from the call (as on WhatsApp, not during a call).
    if (callAudioActive.value) {
      HapticFeedback.heavyImpact();
      setState(() => _error = 'in_call');
      return;
    }
    setState(() => _error = null);
    final recorder = VoiceRecorder();
    try {
      if (!await recorder.start()) {
        await recorder.dispose();
        if (mounted) setState(() => _error = 'mic_denied');
        return;
      }
    } catch (_) {
      await recorder.dispose();
      if (mounted) setState(() => _error = 'record_failed');
      return;
    }
    HapticFeedback.mediumImpact();
    setState(() {
      _recorder = recorder;
      _recElapsed = Duration.zero;
    });
    _recTick = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!mounted) return;
      setState(() => _recElapsed = recorder.elapsed);
      // Two minutes at most, as on the site: what was said is sent.
      if (recorder.elapsed.inSeconds >= maxVoiceSeconds) {
        _error = 'record_limit';
        _stopRecording(send: true);
      }
    });
  }

  Future<void> _stopRecording({required bool send}) async {
    final recorder = _recorder;
    if (recorder == null) return;
    _recTick?.cancel();
    setState(() => _recorder = null);
    final note = await recorder.stop(keep: send);
    await recorder.dispose();
    if (note != null && mounted) await _sent(sendVoice(widget.conversationId, note));
  }

  /// The message lifted off the page now (its place in the list stays empty).
  int? _lifted;

  /// A long press on a message, [from] where it is: reactions to choose from,
  /// and its options: copy, edit or delete one's own, report someone else's.
  Future<void> _menu(ChatMessage m, Rect from, Widget message) async {
    if (m.deleted) return;
    HapticFeedback.mediumImpact();
    final mine = m.senderId == _me;
    final options = <(String, GlassAction)>[
      if (m.body.isNotEmpty) ('copy', const GlassAction('نسخ النص', icon: PhBold.copy)),
      if (mine && m.plain && m.body.isNotEmpty) ('edit', GlassAction(st('messages.edit'), icon: PhBold.pencilSimple)),
      if (mine)
        ('delete', GlassAction(st('messages.delete'), destructive: true, icon: PhBold.trash))
      else
        ('report', GlassAction(st('report.open'), destructive: true, icon: PhBold.flag)),
    ];
    setState(() => _lifted = m.id);
    final choice = await showMessageMenu(
      context,
      from: from,
      message: message,
      start: mine,
      options: [for (final o in options) o.$2],
      reactions: _canReact(m),
      mine: _reactions?[m.id]?.mine,
      onGone: () {
        if (mounted) setState(() => _lifted = null);
      },
    );
    if (choice == null || !mounted) return;
    if (choice.more) {
      // In the keyboard's place, or the panel's: the messages move as it goes.
      final moves = _inset > 0 || _emoji;
      _focus.unfocus();
      final emoji = await showEmojiSheet(context);
      if (emoji != null && mounted) await _react(m, emoji, from: moves ? null : from);
      return;
    }
    if (choice.emoji case final emoji?) return _react(m, emoji, from: from);
    final chosen = options[choice.option!].$1;
    if (!mounted) return;
    if (chosen == 'copy') {
      await Clipboard.setData(ClipboardData(text: m.body));
      if (mounted) showToast(context, 'نُسخ النص', tone: Tone.success);
    } else if (chosen == 'edit') {
      _startEdit(m);
    } else if (chosen == 'delete') {
      final ok = await confirmDialog(
        context,
        title: st('messages.deleteTitle'),
        body: st('messages.deleteBody'),
        confirm: st('messages.delete'),
        cancel: st('messages.cancel'),
        destructive: true,
      );
      if (!ok) return;
      try {
        await Supabase.instance.client.rpc('delete_message', params: {'p_message_id': m.id});
        if (mounted) _replaceMessage(m.id, (x) => x.removed());
      } catch (e) {
        if (mounted) setState(() => _error = dbCode(e));
      }
    } else if (chosen == 'report') {
      await openReport(context, 'message', '${m.id}');
    }
  }

  Future<void> _load() async {
    final me = _me;
    if (me == null) return;
    try {
      final r = await loadConversation(widget.conversationId, me);
      if (!mounted) return;
      setState(() {
        _messages = r.messages;
        _group = r.group;
        _kind = r.kind;
        _photo = r.photo;
        _groupTitle = r.title;
        _locked = r.locked;
      });
      _markSeen();
      unawaited(_followReceipts());
      unawaited(_loadReactions());
      _fetchNames(r.messages);
      // A direct conversation: a voice call with the other member from its header (as on the site).
      if (r.kind == 'direct') {
        final other = await otherMember(widget.conversationId, me);
        if (mounted && other != null) setState(() => _peer = CallPeer(id: other.id, name: other.name, avatarUrl: publicUrl('avatars', other.avatar)));
      }
    } catch (e) {
      if (mounted) setState(() => _error = dbCode(e));
    }
  }

  /// The reactions on the messages shown; null while it isn't known that the
  /// database keeps them (…0069): then a held message shows its options alone.
  Map<int, Reactions>? _reactions;
  ReactionFeed? _feed;

  /// Each message's last change made here: an older answer doesn't undo it.
  final _turns = <int, int>{};
  final _reacting = <int>{};

  bool _canReact(ChatMessage m) => _reactions != null && !_locked && m.id > 0 && !m.deleted && !m.call;

  Future<void> _loadReactions() async {
    try {
      final ids = [
        for (final m in _messages ?? const <ChatMessage>[])
          if (m.id > 0 && !m.deleted && !m.call) m.id,
      ];
      final all = await loadReactions(widget.conversationId, ids.take(200).toList());
      if (!mounted) return;
      setState(() {
        final now = _reactions;
        _reactions = {
          ...all,
          // What is still on its way there stays as chosen.
          for (final id in _reacting) id: ?now?[id],
        };
      });
      _feed ??= ReactionFeed(widget.conversationId, onChange: _reacted, onJoined: _loadReactions);
    } catch (_) {
      // Offline, or before …0069: the messages show without them.
    }
  }

  /// Someone's reaction, live.
  void _reacted(int id, String? by, String? emoji, Object? counts) {
    if (!mounted || _reacting.contains(id)) return;
    final all = _reactions;
    if (all == null) return;
    setState(() => all[id] = Reactions.fromCounts(counts, mine: by == _me ? emoji : all[id]?.mine));
  }

  /// The member's reaction to [m]: shown at once, then sent. The one already
  /// theirs is taken back. A new one flies up from the message ([from]).
  Future<void> _react(ChatMessage m, String chosen, {Rect? from}) async {
    final all = _reactions;
    if (all == null || !_canReact(m)) return;
    final before = all[m.id] ?? Reactions.none;
    final emoji = before.mine == chosen ? null : chosen;
    final turn = _turns[m.id] = (_turns[m.id] ?? 0) + 1;
    _reacting.add(m.id);
    setState(() {
      _error = null;
      all[m.id] = before.choosing(emoji);
    });
    if (emoji != null && from != null) {
      // From where the reaction lands, once the message is back in its place.
      final right = (Directionality.of(context) == TextDirection.rtl) == (m.senderId == _me);
      final at = Offset(right ? from.right - 30 : from.left + 30, from.bottom + 4);
      Timer(const Duration(milliseconds: 170), () {
        if (mounted) burstEmoji(context, emoji, at);
      });
    }
    try {
      final now = await sendReaction(m.id, emoji);
      if (mounted && _turns[m.id] == turn) setState(() => _reactions?[m.id] = now);
    } catch (e) {
      if (!mounted || _turns[m.id] != turn) return;
      HapticFeedback.heavyImpact();
      setState(() {
        _reactions?[m.id] = before;
        _error = dbCode(e);
      });
      _reacting.remove(m.id);
      // What it really is now (an earlier one may have failed as well).
      unawaited(_loadReactions());
    } finally {
      if (_turns[m.id] == turn) _reacting.remove(m.id);
    }
  }

  /// The conversation's options (pin, mute, nickname, block, delete for me).
  Future<void> _options() async {
    final me = _me;
    if (me == null) return;
    final prefs = await loadConversationPrefs(widget.conversationId, me);
    if (!mounted) return;
    final change = await showConversationOptions(
      context,
      conversationId: widget.conversationId,
      kind: _kind,
      title: _name,
      prefs: prefs,
      other: _peer == null ? null : (id: _peer!.id, name: _peer!.name),
      inChat: true,
    );
    if (change == ConversationChange.cleared && mounted) Navigator.of(context).maybePop();
  }

  Future<void> _fetchNames(List<ChatMessage> list) async {
    if (!_group) return;
    final missing = list.map((m) => m.senderId).whereType<String>().where((id) => id != _me && !_names.containsKey(id)).toSet().toList();
    if (missing.isEmpty) return;
    try {
      final names = await profileNames(missing);
      if (mounted) setState(() => _names.addAll(names));
    } catch (_) {}
  }

  Future<void> _onChange(PostgresChangePayload p) async {
    if (p.newRecord.isEmpty || p.newRecord['id'] == null) return;
    var m = ChatMessage.fromJson(p.newRecord);
    if (!m.deleted && (m.imagePath != null || m.voicePath != null || m.videoPath != null)) m = (await signOne(m)).first;
    if (!mounted) return;
    setState(() {
      final list = [...?_messages];
      final at = list.indexWhere((x) => x.id == m.id);
      if (at >= 0) {
        list[at] = m;
      } else if (p.eventType == PostgresChangeEvent.insert) {
        list.insert(0, m);
        list.sort(_newestFirst);
        _arrived.add(m.id);
      }
      _messages = list;
    });
    // Deleted from another phone while its text was being changed here.
    if (m.deleted && _editing?.id == m.id) _stopEdit();
    if (p.eventType == PostgresChangeEvent.insert && m.senderId != _me) {
      _markSeen();
      _fetchNames([m]);
    }
  }

  /// Newest first; a message still on its way (a negative id) above all.
  static int _newestFirst(ChatMessage a, ChatMessage b) {
    int rank(ChatMessage m) => m.id < 0 ? (1 << 52) - m.id : m.id;
    return rank(b).compareTo(rank(a));
  }

  /// The messages that came while the chat is open: large emoji among them move
  /// as they arrive.
  final _arrived = <int>{};

  /// A sent message's own number on this phone, before the server gave it its
  /// id: it stays the same message on the screen.
  final _firstIds = <int, int>{};
  int _idOf(ChatMessage m) => _firstIds[m.id] ?? m.id;

  int _localSeq = 0;
  final _failed = <int>{};
  Future<void> _queue = Future.value();

  /// The message shows at once with a clock; it is sent in the background,
  /// one after another in the order written (as on WhatsApp). One that
  /// fails stays, marked, and a tap sends it again.
  Future<void> _send() async {
    final body = _input.text.trim();
    if (body.isEmpty) return;
    final answering = _replyTo;
    final local = ChatMessage(id: -(++_localSeq), senderId: _me, body: body, createdAt: DateTime.now().toUtc().toIso8601String(), replyToId: answering?.id);
    HapticFeedback.lightImpact();
    _input.clear();
    setState(() {
      _replyTo = null;
      _error = null;
      _arrived.add(local.id);
      _messages = [local, ...?_messages];
    });
    _queue = _queue.then((_) => _deliver(local, answering));
  }

  Future<void> _deliver(ChatMessage local, ChatMessage? answering) async {
    try {
      final sent = answering == null
          ? (id: await sendMessage(widget.conversationId, local.body), linked: false)
          : await sendReply(widget.conversationId, local.body, answering.id);
      if (!mounted) return;
      setState(() {
        _failed.remove(local.id);
        _firstIds[sent.id] = local.id;
        final list = [...?_messages]..removeWhere((m) => m.id == local.id);
        // Its server copy (with the server's time) may already be here, from the live feed.
        if (!list.any((m) => m.id == sent.id)) {
          list.add(ChatMessage(id: sent.id, senderId: _me, body: local.body, createdAt: local.createdAt, replyToId: sent.linked ? answering!.id : null));
        }
        list.sort(_newestFirst);
        _messages = list;
      });
    } catch (e) {
      if (!mounted) return;
      HapticFeedback.heavyImpact();
      setState(() {
        _failed.add(local.id);
        _error = dbCode(e);
      });
    }
  }

  /// A message that didn't go: sent again.
  void _retry(ChatMessage m) {
    if (!_failed.contains(m.id)) return;
    final answering = m.replyToId == null ? null : _messages?.where((x) => x.id == m.replyToId).firstOrNull;
    setState(() {
      _failed.remove(m.id);
      _error = null;
    });
    _queue = _queue.then((_) => _deliver(m, answering));
  }

  // The other member's read and delivered times (a direct conversation): the
  // ticks on one's own messages, kept live (…0033, …0061).
  DateTime? _otherRead, _otherDelivered;
  RealtimeChannel? _receipts;

  Future<void> _followReceipts() async {
    final me = _me;
    if (me == null || _kind != 'direct' || _receipts != null) return;
    final db = Supabase.instance.client;
    void take(String table, Map<String, dynamic> row) {
      if (row['user_id'] == null || row['user_id'] == me || !mounted) return;
      final at = DateTime.tryParse('${row[table == 'conversation_reads' ? 'last_read_at' : 'last_delivered_at']}');
      if (at == null) return;
      setState(() => table == 'conversation_reads' ? _otherRead = at : _otherDelivered = at);
    }

    var ch = db.channel('receipts:${widget.conversationId}');
    for (final table in ['conversation_reads', 'conversation_deliveries']) {
      ch = ch.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: table,
        filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'conversation_id', value: widget.conversationId),
        callback: (p) => take(table, p.newRecord),
      );
    }
    _receipts = ch.subscribe();
    try {
      final rows = await Future.wait([
        db.from('conversation_reads').select('user_id, last_read_at').eq('conversation_id', widget.conversationId).neq('user_id', me),
        db.from('conversation_deliveries').select('user_id, last_delivered_at').eq('conversation_id', widget.conversationId).neq('user_id', me),
      ]);
      for (final r in rows[0]) {
        take('conversation_reads', r);
      }
      for (final r in rows[1]) {
        take('conversation_deliveries', r);
      }
    } catch (_) {
      // Before the site's migration 0061 there are no deliveries: read and sent still show.
    }
  }

  /// The ticks on one of the member's own messages.
  Tick? _tickOf(ChatMessage m) => tickFor(m, me: _me, failed: _failed.contains(m.id), direct: _kind == 'direct', read: _otherRead, delivered: _otherDelivered);

  late final _focus = FocusNode()..addListener(_focusChanged);

  // The panel of Al-Malab's own emoji, in the keyboard's place.
  late final AnimationController _panel = AnimationController(vsync: this, duration: const Duration(milliseconds: 260));
  Timer? _panelWait;
  bool _emoji = false;

  /// The keyboard's height the last time it was up: the panel is as tall, so
  /// nothing jumps between the two.
  double _keyboard = 0, _inset = 0;

  void _keyboardIs(double inset) {
    // Only as it rises: on its way down it is every height.
    if (inset > 140 && inset >= _inset) _keyboard = inset;
    _inset = inset;
  }

  void _openEmoji() {
    _panelWait?.cancel();
    final still = MediaQuery.disableAnimationsOf(context);
    setState(() => _emoji = true);
    // The keyboard goes down over the panel; without one, the panel slides up.
    _inset > 0 || still ? _panel.value = 1 : _panel.forward();
    // The caret shows where the emoji go. Once the field no longer asks for the
    // keyboard: it would come up, and go down again.
    if (!_focus.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _emoji) _focus.requestFocus();
      });
    }
  }

  void _backToKeyboard() {
    setState(() => _emoji = false);
    _focus.requestFocus();
    // It stays under the keyboard as this rises, then goes (a keyboard on a
    // cable never comes up).
    _panelWait?.cancel();
    _panelWait = Timer(const Duration(milliseconds: 450), () {
      if (mounted && !_emoji) _panel.reverse();
    });
  }

  void _closeEmoji() {
    _panelWait?.cancel();
    if (!mounted) return;
    if (_emoji) setState(() => _emoji = false);
    _panel.reverse();
  }

  /// Leaving the field (a tap on the page, a drag of the messages, another
  /// page) puts the panel away as it does the keyboard.
  void _focusChanged() {
    if (!_focus.hasFocus && _panel.value > 0) _closeEmoji();
  }

  /// Who it is with: the name it was opened by, or what the database says
  /// (opened from a notification, which carries none).
  String get _name {
    for (final t in [widget.title, _peer?.name, _groupTitle]) {
      if (t != null && t.trim().isNotEmpty) return t;
    }
    return _kind != 'direct' && hasText('messages.kind.$_kind') ? st('messages.kind.$_kind') : st('messages.untitled');
  }

  String _senderName(ChatMessage m) => m.senderId == _me ? 'أنت' : (_names[m.senderId] ?? _peer?.name ?? widget.title ?? '');

  /// What a reply quotes: who wrote the answered message and its start.
  ({String name, String text})? _quoteOf(int? id, List<ChatMessage> list) {
    if (id == null) return null;
    final m = list.where((x) => x.id == id).firstOrNull;
    if (m == null) return (name: '', text: 'رسالة سابقة');
    return (name: _senderName(m), text: messageSnippet(m));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final list = _messages;
    return PopScope(
      // Android's back puts the panel away first, then leaves the change.
      canPop: (!_emoji && _editing == null) || isApple(context),
      onPopInvokedWithResult: (gone, _) {
        if (!gone) _emoji ? _closeEmoji() : _stopEdit();
      },
      child: Scaffold(
        // The room under the messages is made below: for the keyboard, or the
        // emoji in its place.
        resizeToAvoidBottomInset: false,
        appBar: _ChatHeader(
          title: _name,
          // The name or the photo opens their page (a group: its information).
          onOpen: _peer != null
              ? () => context.push('/player/${_peer!.id}')
              : (_kind == 'group' ? () => context.push('/group/${widget.conversationId}') : null),
          avatarUrl: _peer?.avatarUrl ?? publicUrl('group-photos', _photo),
          group: _kind.isNotEmpty && _kind != 'direct',
          actions: [
            if (_peer != null && !_locked)
              GlassIconButton(
                icon: PhFill.phone,
                label: st('calls.call'),
                size: GlassBack.size,
                onTap: () => ref.read(callProvider).start(widget.conversationId, _peer!),
              ),
            if (_kind == 'group' && !_locked)
              GlassIconButton(
                icon: PhFill.phone,
                label: st('calls.groupCall'),
                size: GlassBack.size,
                onTap: () => ref.read(callProvider).joinGroup(widget.conversationId, title: _name, photoUrl: publicUrl('group-photos', _photo)),
              ),
            if (_kind == 'group')
              GlassIconButton(
                icon: PhBold.info,
                label: st('messages.groupInfo'),
                size: GlassBack.size,
                onTap: () => context.push('/group/${widget.conversationId}'),
              ),
            if (_kind.isNotEmpty) GlassIconButton(icon: PhBold.dotsThreeVertical, label: 'خيارات المحادثة', size: GlassBack.size, onTap: _options),
          ],
        ),
        body: Column(
          children: [
            if (_kind == 'group' && !_locked)
              GroupCallBar(
                conversationId: widget.conversationId,
                onJoin: () => ref.read(callProvider).joinGroup(widget.conversationId, title: _name, photoUrl: publicUrl('group-photos', _photo)),
              ),
            Expanded(
              child: list == null
                  ? (_error != null
                        ? Center(
                            child: Padding(padding: const EdgeInsets.all(20), child: Notice(errorText(_error))),
                          )
                        : const _ChatSkeleton())
                  : list.isEmpty
                  ? EmptyState(icon: PhFill.chatCircleDots, title: st('messages.noMessages'))
                  : ListView.builder(
                      reverse: true,
                      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                      itemCount: list.length,
                      // Each message keeps its own state (a voice note playing) as new ones come.
                      findChildIndexCallback: (key) {
                        final at = list.indexWhere((m) => _idOf(m) == (key as ValueKey<int>).value);
                        return at < 0 ? null : at;
                      },
                      itemBuilder: (context, i) {
                        final m = list[i];
                        final older = i + 1 < list.length ? list[i + 1] : null;
                        final newDay = older == null || formatDay(older.createdAt) != formatDay(m.createdAt);
                        final mine = m.senderId == _me;
                        final showName = _group && !mine && (older == null || older.senderId != m.senderId || newDay);
                        final quote = _quoteOf(m.replyToId, list);
                        final face = Reacted(
                          start: mine,
                          reactions: m.deleted ? null : _reactions?[m.id],
                          under: quote == null && bigEmojiOf(m) != null,
                          onTap: () => showReactors(
                            context,
                            m.id,
                            me: _me,
                            onRemove: () {
                              final own = _reactions?[m.id]?.mine;
                              if (own != null) _react(m, own);
                            },
                          ),
                          child: ChatBubble(
                            message: m,
                            mine: mine,
                            tick: _tickOf(m),
                            name: showName ? (_names[m.senderId] ?? st('messages.deletedUser')) : null,
                            nameId: _names[m.senderId] == null ? null : m.senderId,
                            quote: quote,
                            arriving: _arrived.contains(_idOf(m)) || _arrived.contains(m.id),
                          ),
                        );
                        return Column(
                          key: ValueKey(_idOf(m)),
                          children: [
                            if (newDay)
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: 10),
                                child: LiquidGlass(
                                  radius: null,
                                  opacity: c.dark ? 0.5 : 0.7,
                                  shadow: false,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                                    child: T(formatDay(m.createdAt), size: 12, weight: FontWeight.w700, muted: true),
                                  ),
                                ),
                              ),
                            SwipeToReply(
                              enabled: !m.deleted && !m.call && !_locked,
                              onReply: () {
                                _stopEdit();
                                setState(() => _replyTo = m);
                                _focus.requestFocus();
                              },
                              child: HeldMessage(
                                lifted: _lifted == m.id,
                                onHold: m.id < 0 || m.deleted ? null : (from) => _menu(m, from, face),
                                onTap: _failed.contains(m.id) ? () => _retry(m) : null,
                                // Not where a tap opens something (a link, a picture): it would have to wait for a second one.
                                onTwice: _canReact(m) && m.plain && splitLinks(m.body).every((p) => p.uri == null)
                                    ? (from) => _react(m, tapTwiceReaction, from: from)
                                    : null,
                                child: face,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
            ),
            if (_error != null && list != null) Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 8), child: Notice(_problem(_error!))),
            AnimatedBuilder(
              animation: _panel,
              builder: (context, _) {
                // Read here: as the keyboard moves only this is built again,
                // not the messages.
                final media = MediaQuery.of(context);
                _keyboardIs(media.viewInsets.bottom);
                final tall = math.min(_keyboard > 0 ? _keyboard : 300 + media.viewPadding.bottom, media.size.height * 0.5);
                final room = math.max(media.viewInsets.bottom, tall * Curves.easeOutCubic.transform(_panel.value));
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    MediaQuery(
                      // Clear of the phone's lower edge only where nothing is under it.
                      data: media.copyWith(padding: media.padding.copyWith(bottom: math.max(0, media.viewPadding.bottom - room))),
                      child: _bottom(c),
                    ),
                    SizedBox(
                      width: double.infinity,
                      height: room,
                      child: _panel.value == 0
                          ? null
                          : ClipRect(
                              child: OverflowBox(
                                alignment: Alignment.topCenter,
                                minHeight: tall,
                                maxHeight: tall,
                                child: EmojiPanel(onPick: _input.insert, onBackspace: _input.backspace),
                              ),
                            ),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  /// The bar to write in, or why there is none.
  Widget _bottom(Palette c) => _locked
      ? SafeArea(
          top: false,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            color: c.surface2,
            child: Row(
              children: [
                Icon(PhRegular.lock, size: 16, color: c.muted),
                const SizedBox(width: 8),
                Expanded(child: T(st('messages.locked'), muted: true, weight: FontWeight.w600)),
              ],
            ),
          ),
        )
      : ChatComposer(
          controller: _input,
          sending: _sending,
          onSend: _editing == null ? _send : _saveEdit,
          onAttach: _attach,
          onRecord: _startRecording,
          recording: _recorder != null,
          elapsed: _recElapsed,
          onStopRecording: (send) => _stopRecording(send: send),
          progress: _progress,
          onCancelUpload: () => _upload?.cancel(),
          focusNode: _focus,
          replyTo: _replyTo == null ? null : (name: _senderName(_replyTo!), text: messageSnippet(_replyTo!)),
          onCancelReply: () => setState(() => _replyTo = null),
          editing: _editing?.body,
          onCancelEdit: _stopEdit,
          emojiOpen: _emoji,
          onEmoji: () => _emoji ? _backToKeyboard() : _openEmoji(),
        );
}

/// The bar to write in: attach, the text, and send (or the microphone when
/// there is no text); recording, it becomes the note's bar; a video on its
/// way shows its progress. Glass, over the conversation.
class ChatComposer extends StatelessWidget {
  const ChatComposer({
    super.key,
    required this.controller,
    required this.sending,
    required this.onSend,
    required this.onAttach,
    required this.onRecord,
    required this.recording,
    required this.elapsed,
    required this.onStopRecording,
    required this.progress,
    required this.onCancelUpload,
    this.focusNode,
    this.replyTo,
    this.onCancelReply,
    this.editing,
    this.onCancelEdit,
    this.emojiOpen = false,
    this.onEmoji,
  });

  final FocusNode? focusNode;

  /// Whether Al-Malab's emoji are under the bar in the keyboard's place, and
  /// what changes between the two.
  final bool emojiOpen;
  final VoidCallback? onEmoji;

  /// The message being answered: a strip above the bar, with a ×.
  final ({String name, String text})? replyTo;
  final VoidCallback? onCancelReply;

  /// The text of the message being changed, as it was: the strip says so, and
  /// the bar saves instead of sending.
  final String? editing;
  final VoidCallback? onCancelEdit;

  final TextEditingController controller;
  final bool sending, recording;
  final VoidCallback onSend, onRecord, onCancelUpload;
  final ValueChanged<BuildContext> onAttach;
  final ValueChanged<bool> onStopRecording;
  final Duration elapsed;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final hasText = controller.text.trim().isNotEmpty;
    Widget round({required IconData icon, required String label, required VoidCallback? onTap, Color? tint, Color? ink}) => Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Tap(
        onTap: onTap,
        haptic: true,
        child: SizedBox.square(
          dimension: 44,
          child: LiquidGlass(
            radius: null,
            tint: onTap == null ? null : tint,
            tintStrength: 0.92,
            interactive: onTap != null,
            child: Center(child: Icon(icon, size: 21, color: onTap == null ? c.faint : (ink ?? c.ink))),
          ),
        ),
      ),
    );

    Widget bar;
    if (progress != null) {
      bar = Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                T(
                  '${st('messages.uploadingVideo')} · ${st('messages.uploadPercent', {'percent': (progress! * 100).round()})}',
                  size: 13,
                  weight: FontWeight.w600,
                ),
                const SizedBox(height: 6),
                ClipRSuperellipse(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(value: progress, minHeight: 5, backgroundColor: c.line, color: c.accentText),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          round(icon: PhBold.x, label: st('messages.cancel'), onTap: onCancelUpload),
        ],
      );
    } else if (recording) {
      bar = Row(
        children: [
          round(icon: PhBold.trash, label: st('messages.discardRecording'), onTap: () => onStopRecording(false), ink: c.danger),
          const SizedBox(width: 10),
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(color: c.danger, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 8),
                  T(st('messages.recording'), weight: FontWeight.w700),
                  const SizedBox(width: 8),
                  T('${elapsed.inMinutes}:${(elapsed.inSeconds % 60).toString().padLeft(2, '0')} / 2:00', muted: true),
                ],
              ),
            ),
          ),
          Transform.flip(
            flipX: Directionality.of(context) == TextDirection.rtl,
            child: round(icon: PhFill.paperPlaneRight, label: st('messages.sendVoice'), onTap: () => onStopRecording(true), tint: c.accent, ink: c.accentInk),
          ),
        ],
      );
    } else {
      // Send (or the microphone) at the start (the right, in Arabic), the
      // plus for attachments at the end, as the member asked.
      bar = Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          // The microphone spins into the send arrow as you start typing.
          SwapIcon(
            child: sending
                ? SizedBox.square(
                    key: const ValueKey('sending'),
                    dimension: 44,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: CircularProgressIndicator(strokeWidth: 2, color: c.accentText),
                    ),
                  )
                : editing != null
                ? KeyedSubtree(
                    key: const ValueKey('save'),
                    child: round(icon: PhBold.check, label: st('messages.save'), onTap: hasText ? onSend : null, tint: c.accent, ink: c.accentInk),
                  )
                : hasText
                ? Transform.flip(
                    // The arrow points the way the text runs (leftward in Arabic).
                    key: const ValueKey('send'),
                    flipX: Directionality.of(context) == TextDirection.rtl,
                    child: round(icon: PhFill.paperPlaneRight, label: st('messages.send'), onTap: onSend, tint: c.accent, ink: c.accentInk),
                  )
                : KeyedSubtree(
                    key: const ValueKey('mic'),
                    child: round(icon: PhFill.microphone, label: st('messages.record'), onTap: onRecord, tint: c.accent, ink: c.accentInk),
                  ),
          ),
          const SizedBox(width: 8),
          Expanded(
            // One line is exactly as tall as the round buttons beside it,
            // so the microphone, the field and the plus sit on one line.
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              alignment: AlignmentDirectional.centerStart,
              decoration: BoxDecoration(
                color: c.dark ? Colors.white.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.035),
                borderRadius: BorderRadius.circular(22),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(child: _field(context)),
                  if (onEmoji != null)
                    Tap(
                      onTap: onEmoji,
                      haptic: true,
                      label: st(emojiOpen ? 'messages.keyboard' : 'messages.emojiOpen'),
                      child: SizedBox(
                        width: 42,
                        height: 44,
                        child: SwapIcon(
                          child: Icon(emojiOpen ? PhRegular.keyboard : PhRegular.smiley, key: ValueKey(emojiOpen), size: 24, color: c.muted),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          // Only the text of a message can be changed.
          if (editing == null) ...[
            const SizedBox(width: 8),
            Builder(
              builder: (source) => round(icon: PhBold.plus, label: st('messages.attach'), onTap: sending ? null : () => onAttach(source)),
            ),
          ],
        ],
      );
    }
    final r = replyTo, e = editing;
    final strip = progress != null || recording
        ? null
        : e != null
        ? _Strip(key: const ValueKey('editing'), icon: PhBold.pencilSimple, title: 'تعديل الرسالة', text: e, cancel: 'إلغاء التعديل', onCancel: onCancelEdit)
        : r != null
        ? _Strip(key: const ValueKey('reply'), title: 'الرد على ${r.name}', text: r.text, cancel: 'إلغاء الرد', onCancel: onCancelReply)
        : null;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // It rises out of the bar, and sinks back into it.
            AnimatedSize(
              duration: MediaQuery.of(context).disableAnimations ? Duration.zero : const Duration(milliseconds: 200),
              curve: Motion.easeOut,
              alignment: Alignment.bottomCenter,
              child: strip ?? const SizedBox(width: double.infinity),
            ),
            // One floating dock of glass holding the whole bar.
            LiquidGlass(
              radius: 30,
              backdrop: true,
              child: Padding(padding: const EdgeInsets.all(5), child: bar),
            ),
          ],
        ),
      ),
    );
  }

  /// The text being written, as it will be in its message: the phone's size.
  Widget _field(BuildContext context) {
    final c = context.colors;
    final style = TextStyle(fontFamily: Fonts.text, fontSize: messageSize, height: 1.3, color: c.ink);
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: messageScaler(context).clamp(maxScaleFactor: 1.6)),
      child: TextField(
        textAlignVertical: TextAlignVertical.center,
        controller: controller,
        focusNode: focusNode,
        // With the emoji in the keyboard's place, only the caret stays.
        readOnly: emojiOpen,
        showCursor: true,
        onTap: emojiOpen ? onEmoji : null,
        style: style,
        strutStyle: StrutStyle(fontSize: messageSize, height: 1.3, forceStrutHeight: true, leadingDistribution: TextLeadingDistribution.even),
        minLines: 1,
        maxLines: 5,
        maxLength: 4000,
        textInputAction: TextInputAction.newline,
        keyboardType: TextInputType.multiline,
        decoration: InputDecoration(
          hint: Hint(st('messages.placeholder'), style: style, color: c.muted),
          counterText: '',
          isDense: true,
          filled: false,
          contentPadding: EdgeInsetsDirectional.fromSTEB(16, 10, onEmoji == null ? 16 : 0, 10),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
        ),
      ),
    );
  }
}

/// Over the bar while answering a message or changing one: which, and a × to leave it.
class _Strip extends StatelessWidget {
  const _Strip({super.key, this.icon, required this.title, required this.text, required this.cancel, required this.onCancel});

  final IconData? icon;
  final String title, text, cancel;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: LiquidGlass(
        radius: 18,
        shadow: false,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 4, 8),
          child: Row(
            children: [
              if (icon != null)
                Icon(icon, size: 20, color: c.accentText)
              else
                Container(
                  width: 3,
                  height: 34,
                  decoration: ShapeDecoration(
                    color: c.accent,
                    shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(2)),
                  ),
                ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    T(title, size: 12, weight: FontWeight.w700, color: c.accentText, maxLines: 1),
                    T(text, size: 13, muted: true, maxLines: 1),
                  ],
                ),
              ),
              IconButton(
                tooltip: cancel,
                onPressed: onCancel,
                icon: Icon(PhBold.x, size: 18, color: c.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The ticks of [m] for [me]: none on others' messages (or calls, or deleted
/// ones); a clock or a warning while it isn't on the server (a negative id);
/// then sent, delivered or read by the other member of a direct conversation
/// (in a group, one tick: who read it is not shown there).
Tick? tickFor(ChatMessage m, {required String? me, bool failed = false, bool direct = false, DateTime? read, DateTime? delivered}) {
  if (m.senderId != me || m.deleted || m.call) return null;
  if (m.id < 0) return failed ? Tick.failed : Tick.sending;
  if (!direct) return Tick.sent;
  final at = DateTime.tryParse(m.createdAt);
  if (at == null) return Tick.sent;
  if (read != null && !at.isAfter(read)) return Tick.read;
  if (delivered != null && !at.isAfter(delivered)) return Tick.delivered;
  return Tick.sent;
}

/// Where one's own message is (WhatsApp's ticks): on its way (a clock), not
/// sent (a warning: tap to send again), sent (one tick), delivered to the
/// other's phone (two), read (two, green).
enum Tick { sending, failed, sent, delivered, read }

/// The time, and the ticks after it on one's own messages. A tick that
/// changes swaps with a small pop.
class _Stamp extends StatelessWidget {
  const _Stamp({required this.time, required this.tick, required this.color});

  final String time;
  final Tick? tick;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = tick;
    final (IconData icon, Color tint, String label) = switch (t) {
      Tick.sending => (PhBold.clock, color, 'قيد الإرسال'),
      Tick.failed => (PhBold.warningCircle, c.danger, 'لم تُرسل، اضغط لإعادة الإرسال'),
      Tick.sent => (PhBold.check, color, 'أُرسلت'),
      Tick.delivered => (PhBold.checks, color, 'وصلت'),
      Tick.read => (PhBold.checks, c.success, 'قُرئت'),
      null => (PhBold.check, color, ''),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        T(time, size: 11, color: color),
        if (t != null) ...[
          const SizedBox(width: 3),
          AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 260),
            switchInCurve: Curves.easeOutBack,
            transitionBuilder: (child, anim) => ScaleTransition(
              scale: anim,
              child: FadeTransition(opacity: anim, child: child),
            ),
            child: Semantics(
              key: ValueKey(t),
              label: label,
              child: Icon(icon, size: 14, color: tint),
            ),
          ),
        ],
      ],
    );
  }
}

class ChatBubble extends StatelessWidget {
  const ChatBubble({super.key, required this.message, required this.mine, this.name, this.nameId, this.quote, this.tick, this.arriving = false});

  final ChatMessage message;
  final bool mine;
  final String? name;

  /// Whose name it is: a tap on it opens their page.
  final String? nameId;

  /// One's own message's ticks (null for others' messages).
  final Tick? tick;

  /// It came while the chat is open: its large emoji move as they arrive.
  final bool arriving;

  /// The message this one answers: who wrote it and its start.
  final ({String name, String text})? quote;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final m = message;
    Widget? content;
    if (m.deleted) {
      content = T(st('messages.deleted'), muted: true, size: 14);
    } else if (m.imagePath != null) {
      content = GestureDetector(
        onTap: m.imageUrl == null ? null : () => openImage(context, m.fullUrl ?? m.imageUrl!, fresh: () => signedFile('message-images', m.imagePath!)),
        child: ClipRSuperellipse(
          borderRadius: BorderRadius.circular(16),
          child: m.imageUrl == null
              ? Container(
                  width: 220,
                  height: 160,
                  color: c.surface3,
                  child: Icon(PhRegular.image, color: c.faint),
                )
              : CachedNetworkImage(
                  imageUrl: m.imageUrl!,
                  cacheKey: m.imagePath,
                  width: 220,
                  height: 220,
                  fit: BoxFit.cover,
                  memCacheWidth: 660,
                  placeholder: (_, _) => Container(width: 220, height: 220, color: c.surface3),
                  errorWidget: (_, _, _) => Container(
                    width: 220,
                    height: 160,
                    color: c.surface3,
                    child: Icon(PhRegular.image, color: c.faint),
                  ),
                ),
        ),
      );
    } else if (m.voicePath != null) {
      content = m.voiceUrl != null
          ? VoiceNote(url: m.voiceUrl!, mine: mine, fresh: () => signedFile('message-voice', m.voicePath!))
          : _Label(icon: PhFill.microphone, text: st('messages.voice'));
    } else if (m.videoPath != null) {
      content = m.videoUrl != null
          ? VideoThumb(url: m.videoUrl!, poster: m.posterUrl, fresh: () => signedFile('message-videos', m.videoPath!))
          : _Label(icon: PhFill.videoCamera, text: st('messages.video'));
    } else if (m.hasLocation) {
      content = Tap(
        onTap: () => openDirections(context, m.lat!, m.lng!),
        label: 'فتح الموقع في الخرائط',
        child: _Label(icon: PhFill.mapPin, text: '${st('messages.location')} · افتح في الخرائط'),
      );
    } else if (m.call) {
      final secs = m.callSeconds;
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          T(
            m.callOutcome == 'missed'
                ? st('messages.callMissed')
                : m.callOutcome == 'no_answer'
                ? st('messages.callNoAnswer')
                : st('messages.call'),
            size: 13,
            weight: FontWeight.w700,
            maxLines: 1,
          ),
          // How long an answered call lasted.
          if (m.callOutcome == 'answered' && secs != null)
            Directionality(
              textDirection: TextDirection.ltr,
              child: Text(
                '${secs ~/ 60}:${(secs % 60).toString().padLeft(2, '0')}',
                style: TextStyle(fontFamily: Fonts.text, fontSize: 12, color: c.muted, fontFeatures: Fonts.tabular),
              ),
            ),
        ],
      );
    } else {
      // Its words (below).
      content = null;
    }

    final media = !m.deleted && m.body.isEmpty && (m.imagePath != null || m.videoPath != null);
    final time = formatTime(m.createdAt);
    final radius = BorderRadiusDirectional.only(
      topStart: const Radius.circular(20),
      topEnd: const Radius.circular(20),
      // The tail: a tight corner on the sender's side, at the bottom.
      bottomStart: Radius.circular(mine ? 4 : 20),
      bottomEnd: Radius.circular(mine ? 20 : 4),
    );

    // A call or a deleted message: a compact pill, not a bubble.
    if (m.call || m.deleted) {
      return Align(
        alignment: mine ? AlignmentDirectional.centerStart : AlignmentDirectional.centerEnd,
        child: Container(
          // Every call the same width (a missed call's), whatever its words;
          // wider with the phone's larger text, to hold them all.
          width: m.call && !m.deleted ? MediaQuery.textScalerOf(context).scale(190) : null,
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsetsDirectional.fromSTEB(6, 6, 14, 6),
          decoration: BoxDecoration(
            color: m.deleted ? Colors.transparent : c.surface,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: m.deleted ? c.lineStrong : c.line),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: m.deleted ? c.surface2 : (m.callOutcome == 'missed' || m.callOutcome == 'no_answer' ? c.danger : c.accent),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  m.deleted ? PhRegular.prohibit : PhFill.phone,
                  size: 15,
                  color: m.deleted ? c.faint : (m.callOutcome == 'missed' || m.callOutcome == 'no_answer' ? Colors.white : c.accentInk),
                ),
              ),
              const SizedBox(width: 8),
              if (m.deleted)
                Flexible(
                  child: Text(
                    st('messages.deleted'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontFamily: Fonts.text, fontSize: 13, fontStyle: FontStyle.italic, color: c.muted),
                  ),
                )
              else
                Expanded(child: content!),
              const SizedBox(width: 10),
              _Stamp(time: time, tick: tick, color: c.faint),
            ],
          ),
        ),
      );
    }

    final side = mine ? AlignmentDirectional.centerStart : AlignmentDirectional.centerEnd;
    final width = MediaQuery.sizeOf(context).width;
    final stamp = _Stamp(time: time, tick: tick, color: c.faint);
    final who = name == null
        ? null
        : PersonTap(
            id: nameId,
            name: name!,
            child: Padding(
              padding: const EdgeInsetsDirectional.only(end: 16, bottom: 2),
              child: T(name!, size: 14, weight: FontWeight.w700, color: c.accentText, maxLines: 1),
            ),
          );

    // One to three emoji and nothing else: large, on the page itself.
    final big = quote == null ? bigEmojiOf(m) : null;
    if (big != null) {
      return Align(
        alignment: side,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: mine ? CrossAxisAlignment.start : CrossAxisAlignment.end,
            children: [
              ?who,
              BigEmoji(big, arriving: arriving, scale: (messageScaler(context).scale(messageSize) / messageSize).clamp(0.9, 1.35)),
              const SizedBox(height: 3),
              DecoratedBox(
                decoration: ShapeDecoration(color: c.surface, shape: const StadiumBorder()),
                child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2), child: stamp),
              ),
            ],
          ),
        ),
      );
    }

    // A shared location keeps its earlier look: the tinted bubble, full width.
    final classic = m.hasLocation;
    final fill = mine ? c.mine : (classic ? c.surface2 : (c.dark ? const Color(0xFF18231E) : c.surface));
    final words = m.body.isNotEmpty && m.voicePath == null && !classic;
    // A picture's words are as wide as it is; a message, most of the screen (on a tablet, a comfortable line).
    final most = words && content != null ? 220.0 + 24 : math.min(width * 0.8, 560.0);
    // At the start, as wide as it is: a bubble is stretched to its widest line.
    Widget own(Widget child, {bool end = false}) =>
        Align(alignment: end ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart, widthFactor: 1, child: child);
    final parts = [
      if (who != null) own(who),
      if (quote case final q?)
        Container(
          margin: const EdgeInsets.only(bottom: 6, top: 2),
          padding: const EdgeInsetsDirectional.fromSTEB(10, 6, 10, 6),
          decoration: BoxDecoration(
            color: (c.dark ? Colors.white : const Color(0xFF0D1B14)).withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(10),
            border: BorderDirectional(start: BorderSide(color: c.dark ? c.accent : c.pitch, width: 3)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (q.name.isNotEmpty) T(q.name, size: 13, weight: FontWeight.w700, color: c.accentText, maxLines: 1),
              T(q.text, size: 14, muted: true, maxLines: 2),
            ],
          ),
        ),
      if (content != null) own(content),
      // Links in the text open where the member's phone opens them (link_text.dart).
      if (words)
        Padding(
          padding: EdgeInsets.only(top: content == null ? 0 : 6),
          child: MessageText(m.body, stamp: stamp),
        )
      else
        own(Padding(padding: const EdgeInsets.only(top: 2), child: stamp), end: true),
    ];
    return Align(
      alignment: side,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: most),
        child: Container(
          width: classic ? double.infinity : null,
          margin: const EdgeInsets.symmetric(vertical: 2),
          // Pictures and videos sit edge to edge in a slim frame.
          padding: media ? const EdgeInsets.all(4) : const EdgeInsets.fromLTRB(12, 7, 12, 7),
          decoration: BoxDecoration(
            color: fill,
            borderRadius: classic
                ? BorderRadiusDirectional.only(
                    topStart: const Radius.circular(20),
                    topEnd: const Radius.circular(20),
                    bottomStart: Radius.circular(mine ? 6 : 20),
                    bottomEnd: Radius.circular(mine ? 20 : 6),
                  )
                : radius,
            border: mine || c.dark || classic ? null : Border.all(color: c.line),
          ),
          child: media
              ? Stack(
                  children: [
                    content!,
                    // The time over the picture, on a soft shade.
                    PositionedDirectional(
                      end: 8,
                      bottom: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.45), borderRadius: BorderRadius.circular(999)),
                        child: _Stamp(time: time, tick: tick, color: Colors.white),
                      ),
                    ),
                  ],
                )
              // As wide as its words.
              : Hug(children: parts),
        ),
      ),
    );
  }
}

/// The one to three emoji a message is made of, or null for any other.
List<EmojiRun>? bigEmojiOf(ChatMessage m) => m.plain && !m.deleted && m.body.isNotEmpty ? onlyEmoji(m.body) : null;

/// An attachment that can't show itself (yet): its icon and name.
class _Label extends StatelessWidget {
  const _Label({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 18, color: context.colors.accentText),
      const SizedBox(width: 6),
      Flexible(child: T(text, weight: FontWeight.w600)),
    ],
  );
}

/// The chat's top bar: back, the avatar and name (with what kind of
/// conversation it is), then round buttons for a call and the options. Glass
/// over the messages with a hairline under it.
class _ChatHeader extends StatelessWidget implements PreferredSizeWidget {
  const _ChatHeader({required this.title, this.avatarUrl, this.group = false, this.actions = const [], this.onOpen});

  final String title;
  final String? avatarUrl;
  final VoidCallback? onOpen;
  final bool group;
  final List<Widget> actions;

  @override
  Size get preferredSize => const Size.fromHeight(64);

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final top = MediaQuery.paddingOf(context).top;
    // On a folded phone the name gets the room the gaps would take.
    final tight = MediaQuery.sizeOf(context).width < 340;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: c.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          const Positioned.fill(child: TopFade()),
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(tight ? 8 : 12, top + 8, tight ? 8 : 12, 10),
            child: Row(
              children: [
                GlassIconButton(icon: PhBold.caretRight, label: 'رجوع', size: GlassBack.size, onTap: () => Navigator.of(context).maybePop()),
                SizedBox(width: tight ? 6 : 10),
                Expanded(
                  child: Tap(
                    onTap: onOpen,
                    label: title,
                    child: Row(
                      children: [
                        group && avatarUrl == null
                            ? Container(
                                width: tight ? 34 : 40,
                                height: tight ? 34 : 40,
                                decoration: BoxDecoration(color: c.accent.withValues(alpha: 0.22), shape: BoxShape.circle),
                                child: Icon(PhFill.usersThree, size: 20, color: c.accentText),
                              )
                            : Avatar(name: title, url: avatarUrl, size: tight ? 34 : 40),
                        SizedBox(width: tight ? 6 : 10),
                        Expanded(
                          // A bar's title keeps close to its own size, as the phone's bars do.
                          child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.15, child: T(title, weight: FontWeight.w700, size: 17, maxLines: 1)),
                        ),
                      ],
                    ),
                  ),
                ),
                for (final a in actions) ...[SizedBox(width: tight ? 6 : 8), a],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A message in a few words (a quoted reply, the reply strip).
String messageSnippet(ChatMessage m) {
  if (m.deleted) return st('messages.deleted');
  if (m.imagePath != null) return m.body.isNotEmpty ? m.body : 'صورة';
  if (m.voicePath != null) return st('messages.voice');
  if (m.videoPath != null) return m.body.isNotEmpty ? m.body : st('messages.video');
  if (m.hasLocation) return st('messages.location');
  if (m.call) return st('messages.call');
  return m.body;
}

/// The conversation's shape while its messages load: bubbles on both sides.
class _ChatSkeleton extends StatelessWidget {
  const _ChatSkeleton();

  @override
  Widget build(BuildContext context) {
    const rows = [(true, 190.0), (false, 140.0), (false, 230.0), (true, 120.0), (false, 170.0), (true, 210.0)];
    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      children: [
        for (final (mine, width) in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Align(
              alignment: mine ? AlignmentDirectional.centerStart : AlignmentDirectional.centerEnd,
              child: Skeleton(height: 40, width: width, radius: 18),
            ),
          ),
      ],
    );
  }
}
