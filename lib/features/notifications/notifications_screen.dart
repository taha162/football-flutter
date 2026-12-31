import 'dart:async';

import '../../core/chat_types.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/format.dart';
import '../../core/errors.dart';
import '../../data/repository.dart' show dbCode, publicUrl;
import '../../ui/link_text.dart' show openLink;
import '../../core/links.dart';
import '../../core/session.dart';
import '../../core/unread.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../ui/bits.dart' show GlassBack;
import '../../ui/glass.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/layout.dart';
import '../../ui/soon.dart';
import '../../ui/toast.dart';

SupabaseClient get _db => Supabase.instance.client;

class NotificationRow {
  NotificationRow(Map<String, dynamic> j)
    : id = j['id'] as String,
      type = j['type'] as String? ?? '',
      payload = (j['payload'] as Map?)?.cast<String, dynamic>() ?? const {},
      read = j['read_at'] != null,
      createdAt = j['created_at'] as String;

  final String id, type, createdAt;
  final Map<String, dynamic> payload;
  bool read;
}

/// The kind of news, by its icon.
IconData notificationIcon(String type) {
  if (type == 'broadcast') return PhFill.megaphone;
  if (type.startsWith('friend')) return PhFill.userPlus;
  if (type.startsWith('booking')) return PhFill.calendarCheck;
  if (type.startsWith('challenge')) return PhFill.sword;
  if (type.startsWith('tournament')) return PhFill.trophy;
  if (type.startsWith('team') || type.startsWith('recruitment')) return PhFill.usersThree;
  if (type.startsWith('review')) return PhFill.star;
  if (type.startsWith('venue')) return PhFill.court;
  if (type.contains('security') || type.endsWith('_changed')) return PhFill.shieldCheck;
  if (type.startsWith('group')) return PhFill.users;
  return PhFill.soccerBall;
}

/// The bell (the site's /notifications): newest first, unread ones lit, each
/// opening its screen. Opening the list marks them read, as on the site.
class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key});

  @override
  ConsumerState<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> {
  static const _size = 30;
  final _scroll = ScrollController();
  List<NotificationRow>? _rows;
  bool _failed = false;
  bool _more = false, _loading = false;
  Timer? _markRead;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_more && !_loading && _scroll.position.extentAfter < 500) _load(more: true);
    });
    _load();
    // A new notification shows here the moment it arrives.
    _arrived = ref.read(unreadProvider).notificationArrived..addListener(_fresh);
  }

  ValueNotifier<int>? _arrived;

  void _fresh() {
    if (mounted) _load();
  }

  @override
  void dispose() {
    try {
      _arrived?.removeListener(_fresh);
    } catch (_) {}
    _markRead?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  /// The newest first; [more] continues after the last one shown (by its
  /// time and id, so a page never skips or repeats one when new ones arrive
  /// meanwhile, and the database starts right there on its index instead of
  /// counting past every earlier row).
  Future<void> _load({bool more = false}) async {
    final me = ref.read(authProvider).userId;
    if (me == null) return;
    final after = more ? _rows?.lastOrNull : null;
    if (more && after == null) return;
    _loading = true;
    try {
      var q = _db.from('notifications').select('id, type, payload, read_at, created_at').eq('user_id', me).not('type', 'in', chatNotificationTypes);
      if (after != null) {
        q = q.or('created_at.lt."${after.createdAt}",and(created_at.eq."${after.createdAt}",id.lt.${after.id})');
      }
      final data = await q.order('created_at', ascending: false).order('id', ascending: false).limit(_size + 1);
      final list = (data as List).whereType<Map<String, dynamic>>().map(NotificationRow.new).toList();
      if (!mounted) return;
      setState(() {
        _failed = false;
        _rows = more ? [...?_rows, ...list.take(_size)] : list.take(_size).toList();
        _more = list.length > _size;
      });
      _scheduleRead();
    } catch (_) {
      if (mounted && _rows == null) setState(() => _failed = true);
    } finally {
      _loading = false;
    }
  }

  // Everything unread is read by opening this screen (the site's markNotificationsSeen).
  void _scheduleRead() {
    final unread = [
      for (final r in _rows ?? const <NotificationRow>[])
        if (!r.read) r.id,
    ];
    if (unread.isEmpty) return;
    // Read as soon as they are shown (leaving at once still counts): the
    // badge goes now, and the database is told.
    final counts = ref.read(unreadProvider)..notificationsSeen();
    () async {
      try {
        // All of them: the badge counts every unread one, not only this page.
        await _db.rpc('mark_notifications_read');
      } catch (_) {}
      await counts.refresh();
    }();
  }

  /// Deletes one, or (without one) all of them: gone from the list at once,
  /// and back with a word if the database couldn't.
  Future<void> _delete([NotificationRow? r]) async {
    if (r == null) {
      final ok = await confirmDialog(
        context,
        title: st('notificationsPage.clearTitle'),
        body: st('notificationsPage.clearNote'),
        confirm: st('notificationsPage.clear'),
        destructive: true,
      );
      if (!ok || !mounted) return;
    }
    final before = _rows ?? const <NotificationRow>[];
    HapticFeedback.lightImpact();
    setState(() {
      _rows = r == null ? [] : [...before.where((x) => x.id != r.id)];
      if (r == null) _more = false;
    });
    try {
      await _db.rpc(
        'delete_notifications',
        params: {
          'p_ids': r == null ? null : [r.id],
        },
      );
      if (mounted && _rows!.isEmpty && r != null) await _load();
    } catch (e) {
      if (!mounted) return;
      setState(() => _rows = before);
      showToast(context, errorText(dbCode(e)), tone: Tone.danger);
    }
  }

  void _open(NotificationRow r) {
    final href = notificationHref(r.type, r.payload);
    // The admins' web address: opened as any link (the app's own screen for the site's pages).
    if (href.startsWith('https://')) {
      unawaited(openLink(context, Uri.parse(href)));
      return;
    }
    final route = screenFor(href);
    if (route == '/notifications') return;
    if (screenBuilt(route)) {
      context.push(route);
    } else {
      showSoon(context, 'هذه الصفحة');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final rows = _rows;
    return Scaffold(
      body: RefreshIndicator.adaptive(
        color: c.accentText,
        edgeOffset: MediaQuery.paddingOf(context).top + 48,
        onRefresh: () => _load(),
        child: CustomScrollView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverGlassBar(
              title: st('notificationsPage.title'),
              leading: GlassIconButton(icon: PhBold.caretRight, label: 'رجوع', size: GlassBack.size, onTap: () => context.pop()),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              sliver: SliverToBoxAdapter(
                child: Ends(
                  runGap: 0,
                  start: Semantics(header: true, child: T(st('notificationsPage.title'), size: 30, weight: FontWeight.w700)),
                  end: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (rows != null && rows.isNotEmpty)
                        TextButton.icon(
                          onPressed: _delete,
                          icon: Icon(PhRegular.trash, size: 18, color: c.danger),
                          label: T(st('notificationsPage.clear'), color: c.danger, weight: FontWeight.w600),
                        ),
                      GlassIconButton(icon: PhRegular.gear, label: st('notificationsPage.preferences'), size: 40, onTap: () => context.push('/settings')),
                    ],
                  ),
                ),
              ),
            ),
            if (rows == null && _failed)
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                sliver: SliverToBoxAdapter(
                  child: LoadFailed(
                    onRetry: () {
                      setState(() => _failed = false);
                      _load();
                    },
                  ),
                ),
              )
            else if (rows == null)
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                sliver: SliverList.separated(
                  itemCount: 6,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, _) => const Skeleton(height: 72, radius: 20),
                ),
              )
            else if (rows.isEmpty)
              SliverEmptyState(icon: PhFill.bell, title: st('notificationsPage.empty'))
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 24 + MediaQuery.paddingOf(context).bottom),
                sliver: SliverList.separated(
                  itemCount: rows.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, i) => Rise(
                    key: ValueKey(rows[i].id),
                    index: i % 12,
                    child: _Item(row: rows[i], onTap: () => _open(rows[i]), onDelete: () => _delete(rows[i])),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Item extends StatelessWidget {
  const _Item({required this.row, required this.onTap, required this.onDelete});

  final NotificationRow row;
  final VoidCallback onTap, onDelete;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final unread = !row.read;
    final broadcast = row.type == 'broadcast';
    String part(String k) => row.payload[k] is String ? row.payload[k] as String : '';
    final text = broadcast ? '${part('title')}: ${part('body')}' : notificationText(row.type, row.payload);
    final image = broadcast ? publicUrl('broadcasts', part('image').isEmpty ? null : part('image')) : null;
    // Swiped away either way, or deleted with its cross.
    return Dismissible(
      key: ValueKey('swipe${row.id}'),
      onDismissed: (_) => onDelete(),
      background: const _Swiped(start: true),
      secondaryBackground: const _Swiped(start: false),
      child: Tap(
        onTap: onTap,
        depth: 0.98,
        label: unread ? '${st('notificationsPage.new')}: $text' : text,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: unread ? c.accent.withValues(alpha: 0.10) : c.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: unread ? c.accent.withValues(alpha: 0.4) : c.line),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: ShapeDecoration(
                  color: unread ? c.accent : c.surface2,
                  shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: Icon(notificationIcon(row.type), size: 21, color: unread ? c.accentInk : c.muted),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (broadcast) ...[
                      // The admins' own title and text.
                      T(part('title'), weight: FontWeight.w700),
                      const SizedBox(height: 2),
                      T(part('body'), color: c.muted),
                    ] else
                      T(text, weight: unread ? FontWeight.w600 : FontWeight.w400),
                    if (image != null) ...[
                      const SizedBox(height: 10),
                      ClipRSuperellipse(
                        borderRadius: BorderRadius.circular(14),
                        child: AspectRatio(
                          aspectRatio: 2,
                          child: CachedNetworkImage(
                            imageUrl: image,
                            fit: BoxFit.cover,
                            memCacheWidth: 900,
                            errorWidget: (_, _, _) => ColoredBox(color: c.surface2),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 4),
                    T(formatListTime(row.createdAt), size: 12, color: c.faint),
                  ],
                ),
              ),
              Tap(
                onTap: onDelete,
                label: '${st('notificationsPage.delete')}: $text',
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(12, 2, 0, 12),
                  child: Icon(PhBold.x, size: 16, color: c.faint),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What shows under a notification being swiped away.
class _Swiped extends StatelessWidget {
  const _Swiped({required this.start});

  final bool start;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      alignment: start ? AlignmentDirectional.centerStart : AlignmentDirectional.centerEnd,
      padding: const EdgeInsets.symmetric(horizontal: 22),
      decoration: ShapeDecoration(
        color: c.danger.withValues(alpha: 0.14),
        shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(20)),
      ),
      child: Icon(PhFill.trash, size: 22, color: c.danger),
    );
  }
}
