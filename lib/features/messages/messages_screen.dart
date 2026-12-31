import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/calls.dart' show callProvider;
import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/search_text.dart';
import '../../core/session.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../core/unread.dart';
import 'conversation_options.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../ui/bits.dart';
import '../../ui/glass.dart';
import '../../ui/glass_tab_bar.dart';
import '../../ui/kit.dart';
import '../../ui/icons.dart';
import '../../ui/person.dart';
import '../../ui/form.dart';
import '../../ui/toast.dart';
import '../people/people.dart' show FriendRow, directConversation, myFriends;
import '../people/people_search.dart' show PersonResult, searchUsernames;

/// What the last message was, in a line.
String conversationPreview(Conversation r) {
  switch (r.lastKind) {
    case 'location':
      return '📍 ${st('messages.location')}';
    case 'voice':
      return '🎤 ${st('messages.voice')}';
    case 'video':
      return '🎥 ${(r.lastMessage ?? '').isEmpty ? st('messages.video') : r.lastMessage}';
    case 'call':
      return '📞 ${st('messages.call')}';
  }
  if (r.lastMessage == '[deleted]' || r.lastMessage == '[removed]') return st('messages.deleted');
  if (r.lastMessage == '') return '📷 ${st('messages.photo')}';
  return r.lastMessage ?? st('messages.noMessages');
}

String conversationTitle(Conversation r, Face? other) {
  for (final t in [r.nickname, r.title, other?.name]) {
    if (t != null && t.trim().isNotEmpty) return t;
  }
  return hasText('messages.kind.${r.kind}') ? st('messages.kind.${r.kind}') : st('messages.untitled');
}

/// The member's conversations: pinned first, then the newest; live, so a new
/// message moves its conversation up.
class MessagesScreen extends ConsumerStatefulWidget {
  const MessagesScreen({super.key});

  @override
  ConsumerState<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends ConsumerState<MessagesScreen> {
  ({List<Conversation> rows, Map<String, Face> others, Map<String, String> photos})? _data;
  String? _error;
  String _query = '';
  String _filter = 'all';
  RealtimeChannel? _channel;
  Timer? _debounce, _poll;
  UnreadCounts? _counts;

  // People the search finds besides the conversations: friends by their name,
  // and anyone by their username.
  List<FriendRow> _friends = const [];
  List<PersonResult> _byUsername = const [];
  Timer? _typing;
  int _asked = 0;
  String? _opening;

  Future<void> _loadFriends() async {
    try {
      final all = await myFriends();
      if (mounted) setState(() => _friends = all);
    } catch (_) {
      // The conversations are still searched.
    }
  }

  void _search(String text) {
    setState(() {
      _query = text;
      _byUsername = const [];
    });
    _typing?.cancel();
    final turn = ++_asked;
    final start = usernameStart(text);
    if (start == null) return;
    _typing = Timer(const Duration(milliseconds: 300), () async {
      try {
        final found = await searchUsernames(start, exclude: ref.read(authProvider).userId);
        if (mounted && turn == _asked) setState(() => _byUsername = found);
      } catch (_) {}
    });
  }

  /// The chat with someone found, made if there wasn't one.
  Future<void> _openWith(String id, String name) async {
    if (_opening != null) return;
    setState(() => _opening = id);
    final r = await directConversation(id);
    if (!mounted) return;
    setState(() => _opening = null);
    if (r.id == null) return showToast(context, errorText(r.error), tone: Tone.danger);
    await context.push('/chat/${r.id}', extra: name);
    _load();
  }

  @override
  void initState() {
    super.initState();
    // Calls are made from here: what they need is asked now, not mid-call.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(ref.read(callProvider).prepare());
    });
    _load();
    _loadFriends();
    // A new message anywhere the member can read (the database's rules decide
    // which reach them): the list is read again, once for a burst.
    _channel = Supabase.instance.client
        .channel('my-messages')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'messages',
          callback: (_) {
            _debounce?.cancel();
            _debounce = Timer(const Duration(milliseconds: 600), _load);
          },
        )
        .subscribe();
    // Also when anything arrives for the member (a filtered live feed that
    // keeps working where the message feed is quiet) or the app comes back,
    // and every 30 seconds while the list is on screen: never a pull to see
    // new messages.
    final UnreadCounts counts = ref.read(unreadProvider);
    _counts = counts;
    counts.activity.addListener(_soon);
    _poll = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && TickerMode.valuesOf(context).enabled) _load();
    });
  }

  void _soon() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), _load);
  }

  @override
  void dispose() {
    _counts?.activity.removeListener(_soon);
    _poll?.cancel();
    _debounce?.cancel();
    _typing?.cancel();
    final ch = _channel;
    if (ch != null) Supabase.instance.client.removeChannel(ch);
    super.dispose();
  }

  Future<void> _load() async {
    final id = ref.read(authProvider).userId;
    if (id == null) return;
    try {
      final d = await myConversations(id);
      if (mounted) {
        setState(() {
          _data = d;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = dbCode(e));
    }
  }

  Widget _people(String title, List<PersonResult> people) => SliverList.list(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
        child: Semantics(header: true, child: T(title, size: 14, weight: FontWeight.w700, muted: true)),
      ),
      for (final p in people) _Person(key: ValueKey('person${p.id}'), person: p, busy: _opening == p.id, onTap: () => _openWith(p.id, p.name)),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final top = MediaQuery.of(context).padding.top;
    final data = _data;
    final q = foldName(_query);
    final rows = data?.rows
        .where((r) => q.isEmpty || foldName(conversationTitle(r, data.others[r.id])).contains(q))
        .where(
          (r) => switch (_filter) {
            'unread' => r.unread > 0,
            'favorites' => r.favorite,
            'groups' => r.kind != 'direct',
            _ => true,
          },
        )
        .toList();
    // Not twice: whoever's conversation is already in the list above.
    final shown = {
      for (final r in rows ?? const <Conversation>[])
        if (r.kind == 'direct') ?data?.others[r.id]?.id,
    };
    final friends = [
      if (q.isNotEmpty)
        for (final f in _friends)
          if (f.relation == 'friend' && foldName(f.name).contains(q) && shown.add(f.id))
            PersonResult(id: f.id, name: f.name, username: f.username, avatar: f.avatar),
    ];
    final others = [
      if (q.isNotEmpty)
        for (final p in _byUsername)
          if (shown.add(p.id)) p,
    ];
    final waiting = _friends.where((f) => f.relation == 'incoming').length;

    return Scaffold(
      body: RefreshIndicator.adaptive(
        color: c.accentText,
        edgeOffset: top + 48,
        onRefresh: _load,
        child: CustomScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverGlassBar(title: st('messages.title')),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Semantics(header: true, child: T(st('messages.title'), size: 30, weight: FontWeight.w700)),
                        ),
                        Badge(
                          isLabelVisible: waiting > 0,
                          label: Text('$waiting'),
                          backgroundColor: c.accent,
                          textColor: c.accentInk,
                          child: GlassIconButton(
                            icon: PhBold.userPlus,
                            label: 'إضافة صديق',
                            size: GlassBack.size,
                            onTap: () async {
                              await context.push('/friends', extra: 'add');
                              _loadFriends();
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        GlassIconButton(icon: PhBold.usersThree, label: st('groups.create'), size: GlassBack.size, onTap: () => context.push('/group-new')),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      onChanged: _search,
                      autocorrect: false,
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hint: const Hint('ابحث بالاسم أو @اسم المستخدم'),
                        prefixIcon: Icon(PhRegular.magnifyingGlass, color: c.muted),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(999),
                          borderSide: BorderSide(color: c.line),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(999),
                          borderSide: BorderSide(color: c.line),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(999),
                          borderSide: BorderSide(color: c.pitch, width: 2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    PillTabs<String>(
                      tabs: [
                        for (final f in const ['all', 'unread', 'favorites', 'groups']) (f, st('messages.filter.$f')),
                      ],
                      value: _filter,
                      onChanged: (v) => setState(() => _filter = v),
                    ),
                  ],
                ),
              ),
            ),
            if (_error != null && data == null)
              SliverPadding(
                padding: const EdgeInsets.all(20),
                sliver: SliverToBoxAdapter(child: Notice(errorText(_error))),
              )
            else if (rows == null)
              SliverList.builder(
                itemCount: 8,
                itemBuilder: (_, _) => const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                  child: Row(
                    children: [
                      Skeleton(width: 56, height: 56, radius: 28),
                      SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [Skeleton(height: 16, width: 140), SizedBox(height: 8), Skeleton(height: 12)],
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else if (rows.isEmpty && (friends.isNotEmpty || others.isNotEmpty))
              const SliverToBoxAdapter(child: SizedBox.shrink())
            else if (rows.isEmpty && q.isNotEmpty)
              const SliverEmptyState(icon: PhRegular.magnifyingGlass, title: 'لا نتائج')
            else if (rows.isEmpty)
              _filter == 'favorites' && q.isEmpty
                  ? SliverEmptyState(icon: PhFill.star, title: st('messages.emptyFavorites'))
                  : SliverEmptyState(
                      icon: PhFill.chatsCircle,
                      title: st('messages.empty'),
                      body: q.isEmpty && _filter == 'all' ? st('messages.emptyBody') : null,
                    )
            else
              SliverList.builder(
                itemCount: rows.length,
                itemBuilder: (context, i) {
                  final r = rows[i];
                  final other = data!.others[r.id];
                  final title = conversationTitle(r, other);
                  return _Row(
                    key: ValueKey(r.id),
                    row: r,
                    title: title,
                    avatarUrl: r.kind == 'direct' ? publicUrl('avatars', other?.avatarPath) : publicUrl('group-photos', data.photos[r.id]),
                    personId: r.kind == 'direct' ? other?.id : null,
                    onTap: () async {
                      await context.push('/chat/${r.id}', extra: title);
                      _load();
                    },
                    onLongPress: () async {
                      final change = await showConversationOptions(
                        context,
                        conversationId: r.id,
                        kind: r.kind,
                        title: title,
                        prefs: ConversationPrefs(pinned: r.pinned, muted: r.muted, favorite: r.favorite, nickname: r.nickname),
                        other: other == null ? null : (id: other.id, name: other.name),
                      );
                      if (change != ConversationChange.none) {
                        _load();
                        if (mounted) refreshUnread(ref);
                      }
                    },
                  );
                },
              ),
            if (friends.isNotEmpty) _people('الأصدقاء', friends),
            if (others.isNotEmpty) _people('اسم المستخدم', others),
            SliverToBoxAdapter(child: SizedBox(height: GlassTabBar.spaceOf(context))),
          ],
        ),
      ),
    );
  }
}

/// Someone the search found: a tap opens the chat, the picture their page.
class _Person extends StatelessWidget {
  const _Person({super.key, required this.person, required this.busy, required this.onTap});

  final PersonResult person;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = person;
    return Tap(
      onTap: onTap,
      depth: 0.98,
      label: p.name,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        child: Row(
          children: [
            PersonTap(
              id: p.id,
              name: p.name,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Avatar(name: p.name, url: publicUrl('avatars', p.avatar), size: 48),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  T(p.name, size: 16, weight: FontWeight.w600, maxLines: 1),
                  if (p.username != null)
                    Text(
                      '@${p.username}',
                      textDirection: TextDirection.ltr,
                      maxLines: 1,
                      style: TextStyle(fontSize: 14, color: context.colors.muted),
                    ),
                ],
              ),
            ),
            if (busy) const SizedBox.square(dimension: 20, child: CircularProgressIndicator.adaptive(strokeWidth: 2)),
          ],
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.row,
    required this.title,
    required this.avatarUrl,
    required this.personId,
    required this.onTap,
    required this.onLongPress,
  });

  final Conversation row;
  final String title;
  final String? avatarUrl;

  /// Who the chat is with, when it is with one person.
  final String? personId;
  final VoidCallback onTap, onLongPress;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final unread = row.unread > 0;
    return GestureDetector(
      onLongPress: onLongPress,
      child: Tap(
        onTap: onTap,
        depth: 0.98,
        label: '$title${unread ? '، ${st('messages.unread', {'count': row.unread})}' : ''}',
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          child: Row(
            children: [
              row.kind == 'direct' || avatarUrl != null
                  // The picture opens their page; the rest of the row, the chat.
                  ? PersonTap(
                      id: personId,
                      name: title,
                      child: Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          // A ring of lime while something waits unread.
                          border: Border.all(color: unread && !row.muted ? c.accent : Colors.transparent, width: 2),
                        ),
                        child: Avatar(name: title, url: avatarUrl, size: 52),
                      ),
                    )
                  : Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(color: c.accent.withValues(alpha: 0.2), shape: BoxShape.circle),
                      child: Icon(
                        row.kind == 'team'
                            ? PhFill.usersThree
                            : row.kind == 'match'
                            ? PhFill.soccerBall
                            : PhFill.chatsCircle,
                        size: 26,
                        color: c.accentText,
                      ),
                    ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (row.pinned) ...[Icon(PhFill.pushPin, size: 13, color: c.faint), const SizedBox(width: 4)],
                        if (row.favorite) ...[Icon(PhFill.star, size: 13, color: c.warning), const SizedBox(width: 4)],
                        Expanded(child: T(title, size: 16, weight: unread ? FontWeight.w700 : FontWeight.w600, maxLines: 1)),
                        if (row.lastMessageAt != null)
                          T(
                            formatListTime(row.lastMessageAt!),
                            size: 12,
                            color: unread ? c.accentText : c.faint,
                            weight: unread ? FontWeight.w700 : FontWeight.w400,
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        if (row.locked) ...[Icon(PhRegular.lock, size: 13, color: c.faint), const SizedBox(width: 4)],
                        if (row.muted) ...[Icon(PhRegular.bellSlash, size: 14, color: c.faint), const SizedBox(width: 4)],
                        Expanded(
                          child: T(conversationPreview(row), size: 14, muted: !unread, weight: unread ? FontWeight.w600 : FontWeight.w400, maxLines: 1),
                        ),
                        if (unread)
                          Container(
                            margin: const EdgeInsetsDirectional.only(start: 8),
                            padding: const EdgeInsets.symmetric(horizontal: 7),
                            constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
                            alignment: Alignment.center,
                            decoration: ShapeDecoration(
                              color: row.muted ? c.surface2 : c.accent,
                              shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(11)),
                            ),
                            child: T(row.unread > 99 ? '99+' : '${row.unread}', size: 12, weight: FontWeight.w700, color: row.muted ? c.muted : c.accentInk),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
