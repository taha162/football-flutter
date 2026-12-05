import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../ui/kit.dart';
import '../../ui/soon.dart';
import '../../ui/icons.dart';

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

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _input = TextEditingController();
  List<ChatMessage>? _messages;
  final _names = <String, String>{};
  bool _group = false;
  String _kind = '';
  bool _locked = false;
  bool _sending = false;
  String? _error;
  RealtimeChannel? _channel;

  String? get _me => ref.read(authProvider).userId;

  @override
  void initState() {
    super.initState();
    _input.addListener(() => setState(() {}));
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
  }

  @override
  void dispose() {
    _input.dispose();
    final ch = _channel;
    if (ch != null) Supabase.instance.client.removeChannel(ch);
    super.dispose();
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
        _locked = r.locked;
      });
      _fetchNames(r.messages);
    } catch (e) {
      if (mounted) setState(() => _error = dbCode(e));
    }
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
    if (m.imagePath != null && !m.deleted) m = (await signOne(m)).first;
    if (!mounted) return;
    setState(() {
      final list = [...?_messages];
      final at = list.indexWhere((x) => x.id == m.id);
      if (at >= 0) {
        list[at] = m;
      } else if (p.eventType == PostgresChangeEvent.insert) {
        list.insert(0, m);
        list.sort((a, b) => b.id.compareTo(a.id));
      }
      _messages = list;
    });
    if (p.eventType == PostgresChangeEvent.insert && m.senderId != _me) {
      markRead(widget.conversationId);
      _fetchNames([m]);
    }
  }

  Future<void> _send() async {
    final body = _input.text.trim();
    if (body.isEmpty || _sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final id = await sendMessage(widget.conversationId, body);
      HapticFeedback.lightImpact();
      _input.clear();
      setState(() {
        final list = [...?_messages];
        if (!list.any((m) => m.id == id)) {
          list.insert(0, ChatMessage(id: id, senderId: _me, body: body, createdAt: DateTime.now().toUtc().toIso8601String()));
        }
        _messages = list;
      });
    } catch (e) {
      setState(() => _error = dbCode(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final list = _messages;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title ?? st('messages.untitled'), maxLines: 1, overflow: TextOverflow.ellipsis),
        leading: IconButton(tooltip: 'رجوع', icon: const Icon(PhBold.caretRight), onPressed: () => Navigator.of(context).maybePop()),
        // A group's information (members, name, photo) from its header.
        actions: [
          if (_kind == 'group')
            IconButton(tooltip: st('messages.groupInfo'), icon: const Icon(PhBold.info), onPressed: () => context.push('/group/${widget.conversationId}')),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: list == null
                ? (_error != null
                      ? Center(
                          child: Padding(padding: const EdgeInsets.all(20), child: Notice(errorText(_error))),
                        )
                      : const Center(child: CircularProgressIndicator.adaptive()))
                : list.isEmpty
                ? EmptyState(icon: PhFill.chatCircleDots, title: st('messages.noMessages'))
                : ListView.builder(
                    reverse: true,
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                    itemCount: list.length,
                    itemBuilder: (context, i) {
                      final m = list[i];
                      final older = i + 1 < list.length ? list[i + 1] : null;
                      final newDay = older == null || formatDay(older.createdAt) != formatDay(m.createdAt);
                      final mine = m.senderId == _me;
                      final showName = _group && !mine && (older == null || older.senderId != m.senderId || newDay);
                      return Column(
                        children: [
                          if (newDay)
                            Container(
                              margin: const EdgeInsets.symmetric(vertical: 8),
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                              decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(999)),
                              child: T(formatDay(m.createdAt), size: 12, weight: FontWeight.w600, muted: true),
                            ),
                          _Bubble(message: m, mine: mine, name: showName ? (_names[m.senderId] ?? st('messages.deletedUser')) : null),
                        ],
                      );
                    },
                  ),
          ),
          if (_error != null && list != null) Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 8), child: Notice(errorText(_error))),
          _locked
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
              : _Composer(controller: _input, sending: _sending, onSend: _send, onAttach: () => showSoon(context, 'إرسال الصور والصوت والفيديو')),
        ],
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer({required this.controller, required this.sending, required this.onSend, required this.onAttach});

  final TextEditingController controller;
  final bool sending;
  final VoidCallback onSend, onAttach;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final can = controller.text.trim().isNotEmpty && !sending;
    return Container(
      decoration: BoxDecoration(
        color: c.bg,
        border: Border(top: BorderSide(color: c.line)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              IconButton(
                tooltip: 'إرفاق',
                onPressed: onAttach,
                icon: Icon(PhRegular.plusCircle, color: c.muted, size: 26),
              ),
              Expanded(
                child: TextField(
                  controller: controller,
                  minLines: 1,
                  maxLines: 5,
                  maxLength: 4000,
                  textInputAction: TextInputAction.newline,
                  keyboardType: TextInputType.multiline,
                  decoration: InputDecoration(
                    hintText: st('messages.placeholder'),
                    counterText: '',
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(22),
                      borderSide: BorderSide(color: c.line),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(22),
                      borderSide: BorderSide(color: c.line),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(22),
                      borderSide: BorderSide(color: c.pitch, width: 1.5),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Semantics(
                button: true,
                label: st('messages.send'),
                child: Tap(
                  onTap: can ? onSend : null,
                  haptic: true,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(color: can ? c.accent : c.surface3, shape: BoxShape.circle),
                    child: sending
                        ? Padding(
                            padding: const EdgeInsets.all(12),
                            child: CircularProgressIndicator(strokeWidth: 2, color: c.accentInk),
                          )
                        // The arrow points the way the text runs (leftward in Arabic).
                        : Transform.flip(
                            flipX: Directionality.of(context) == TextDirection.rtl,
                            child: Icon(PhFill.paperPlaneRight, size: 20, color: can ? c.accentInk : c.faint),
                          ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.message, required this.mine, this.name});

  final ChatMessage message;
  final bool mine;
  final String? name;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final m = message;
    Widget content;
    if (m.deleted) {
      content = T(st('messages.deleted'), muted: true, size: 14);
    } else if (m.imagePath != null) {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: m.imageUrl == null ? null : () => _openImage(context, m.fullUrl ?? m.imageUrl!),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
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
          ),
          if (m.body.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: T(m.body)),
        ],
      );
    } else if (m.voicePath != null || m.videoPath != null || m.hasLocation || m.call) {
      final (icon, label) = m.voicePath != null
          ? (PhFill.microphone, st('messages.voice'))
          : m.videoPath != null
          ? (PhFill.videoCamera, st('messages.video'))
          : m.hasLocation
          ? (PhFill.mapPin, st('messages.location'))
          : (PhFill.phone, st('messages.call'));
      content = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: c.accentText),
          const SizedBox(width: 6),
          Flexible(child: T(m.body.isNotEmpty && m.videoPath != null ? m.body : label, weight: FontWeight.w600)),
        ],
      );
    } else {
      content = SelectableText(
        m.body,
        style: TextStyle(fontFamily: Fonts.text, fontSize: 15, color: c.ink, height: 1.45),
      );
    }

    return Align(
      alignment: mine ? AlignmentDirectional.centerStart : AlignmentDirectional.centerEnd,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.82),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 2),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: mine ? c.mine : c.surface2,
            borderRadius: BorderRadiusDirectional.only(
              topStart: const Radius.circular(20),
              topEnd: const Radius.circular(20),
              bottomStart: Radius.circular(mine ? 6 : 20),
              bottomEnd: Radius.circular(mine ? 20 : 6),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (name != null) T(name!, size: 12, weight: FontWeight.w700, color: c.accentText),
              content,
              const SizedBox(height: 2),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: T(formatTime(m.createdAt), size: 11, color: c.faint),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A picture, whole, over everything: pinch to zoom, tap or swipe to close.
void _openImage(BuildContext context, String url) {
  Navigator.of(context).push(
    PageRouteBuilder<void>(
      opaque: false,
      barrierColor: Colors.black,
      pageBuilder: (context, _, _) => GestureDetector(
        onTap: () => Navigator.of(context).pop(),
        onVerticalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0).abs() > 300) Navigator.of(context).pop();
        },
        child: Stack(
          children: [
            Positioned.fill(
              child: InteractiveViewer(
                maxScale: 4,
                child: Center(
                  child: CachedNetworkImage(imageUrl: url, fit: BoxFit.contain),
                ),
              ),
            ),
            SafeArea(
              child: Align(
                alignment: AlignmentDirectional.topStart,
                child: IconButton(
                  tooltip: 'إغلاق',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(PhBold.x, color: Colors.white),
                ),
              ),
            ),
          ],
        ),
      ),
      transitionsBuilder: (_, anim, _, child) => FadeTransition(opacity: anim, child: child),
    ),
  );
}
