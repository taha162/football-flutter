import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/calls.dart';
import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../data/repository.dart' show dbCode, publicUrl;
import '../../ui/bits.dart';
import '../../ui/form.dart';
import '../../ui/glass.dart';
import '../../ui/media_player.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/report.dart';

SupabaseClient get _db => Supabase.instance.client;

/// Asking, answering and ending a friendship; an error code, or null (the
/// database decides).
Future<String?> friendAction(String kind, {required String id, String? username}) async {
  try {
    switch (kind) {
      case 'add':
        await _db.rpc('send_friend_request', params: {'p_username': username ?? ''});
      case 'accept' || 'decline':
        await _db.rpc('respond_friend_request', params: {'p_user_id': id, 'p_accept': kind == 'accept'});
      case 'cancel':
        await _db.rpc('cancel_friend_request', params: {'p_user_id': id});
      default:
        await _db.rpc('remove_friend', params: {'p_user_id': id});
    }
    return null;
  } catch (e) {
    return dbCode(e);
  }
}

/// A one-to-one conversation with someone (made once, then reused).
Future<({String? id, String? error})> directConversation(String userId) async {
  try {
    final id = await _db.rpc('start_direct_conversation', params: {'p_user_id': userId});
    return (id: id as String, error: null);
  } catch (e) {
    return (id: null, error: dbCode(e));
  }
}

class FriendRow {
  FriendRow({required this.id, required this.name, this.username, this.avatar, this.relation = 'none'});

  final String id, name;
  final String? username, avatar;

  /// none, friend, requested, incoming, self, blocked (the site's friend_relation).
  final String relation;
}

/// Friends, as the site's «الأصدقاء»: find someone by @username, answer the
/// requests that came in, see those sent, and the friends themselves.
class FriendsScreen extends ConsumerStatefulWidget {
  const FriendsScreen({super.key});

  @override
  ConsumerState<FriendsScreen> createState() => _FriendsScreenState();
}

class _FriendsScreenState extends ConsumerState<FriendsScreen> {
  List<FriendRow>? _people;
  final _query = TextEditingController();
  FriendRow? _found;
  bool _searched = false;
  ({Tone tone, String text})? _message;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final data = await _db.rpc('my_friends');
      if (!mounted) return;
      setState(
        () => _people = [
          for (final p in (data as List? ?? const []).whereType<Map>())
            FriendRow(
              id: p['user_id'] as String,
              name: p['display_name'] as String? ?? '',
              username: p['username'] as String?,
              avatar: p['avatar_path'] as String?,
              relation: p['relation'] as String? ?? 'none',
            ),
        ],
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _people = const [];
          _message = (tone: Tone.danger, text: errorText(dbCode(e)));
        });
      }
    }
  }

  Future<void> _search() async {
    final name = _query.text.trim().replaceFirst(RegExp(r'^@+'), '');
    if (name.isEmpty) return;
    FocusScope.of(context).unfocus();
    try {
      final data = await _db.rpc('find_member', params: {'p_username': name});
      final row = (data as List? ?? const []).whereType<Map>().firstOrNull;
      if (!mounted) return;
      setState(() {
        _searched = true;
        _found = row == null
            ? null
            : FriendRow(
                id: row['id'] as String,
                name: row['display_name'] as String? ?? '',
                username: row['username'] as String?,
                avatar: row['avatar_path'] as String?,
                relation: row['relation'] as String? ?? 'none',
              );
      });
    } catch (e) {
      if (mounted) setState(() => _message = (tone: Tone.danger, text: errorText(dbCode(e))));
    }
  }

  Future<void> _act(String kind, FriendRow p, String done) async {
    setState(() => _message = null);
    final error = await friendAction(kind, id: p.id, username: p.username);
    if (!mounted) return;
    if (error != null) return setState(() => _message = (tone: Tone.danger, text: errorText(error)));
    HapticFeedback.mediumImpact();
    setState(() {
      _message = (tone: Tone.success, text: done);
      _found = null;
      _searched = false;
    });
    await _load();
  }

  Widget _row(FriendRow p, List<Widget> actions) => Tap(
    depth: 0.99,
    onTap: () => context.push('/player/${p.id}'),
    label: p.name,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Avatar(name: p.name, url: publicUrl('avatars', p.avatar), size: 46),
          const SizedBox(width: 12),
          Expanded(child: T(p.name, weight: FontWeight.w600, maxLines: 1)),
          ...actions,
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final people = _people;
    final incoming = people?.where((p) => p.relation == 'incoming').toList() ?? const [];
    final sent = people?.where((p) => p.relation == 'requested').toList() ?? const [];
    final friends = people?.where((p) => p.relation == 'friend').toList() ?? const [];
    final found = _found;
    return FormPage(
      title: 'الأصدقاء',
      gap: 14,
      children: [
        TextField(
          controller: _query,
          textDirection: TextDirection.ltr,
          keyboardType: TextInputType.visiblePassword,
          autocorrect: false,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _search(),
          decoration: InputDecoration(
            hintText: 'اسم مستخدم صديقك',
            prefixIcon: Padding(
              padding: const EdgeInsets.all(14),
              child: T('@', color: c.faint, size: 17),
            ),
            suffixIcon: IconButton(
              tooltip: 'بحث',
              icon: Icon(PhBold.magnifyingGlass, color: c.accentText),
              onPressed: _search,
            ),
          ),
        ),
        if (_searched && found == null) Notice('لا يوجد عضو باسم المستخدم @${_query.text.trim().replaceFirst(RegExp(r'^@+'), '')}.', tone: Tone.info),
        if (found != null)
          Panel(
            children: [
              _row(found, [
                if (found.relation == 'none')
                  SmallButton(icon: PhBold.userPlus, label: 'إضافة صديق', tone: ButtonTone.accent, onTap: () => _act('add', found, 'تم إرسال الطلب.')),
                if (found.relation == 'incoming')
                  SmallButton(icon: PhBold.check, label: 'قبول', tone: ButtonTone.accent, onTap: () => _act('accept', found, 'أصبحتما صديقين.')),
                if (found.relation == 'requested') const T('تم إرسال الطلب', muted: true),
                if (found.relation == 'friend') T('صديقك', color: c.accentText),
              ]),
            ],
          ),
        if (_message != null) Notice(_message!.text, tone: _message!.tone),
        if (people == null)
          const Skeleton(height: 200, radius: 22)
        else ...[
          if (incoming.isNotEmpty)
            Section(
              title: 'طلبات وصلتك (${incoming.length})',
              children: [
                Panel(
                  gap: 0,
                  children: [
                    for (final p in incoming)
                      _row(p, [
                        SmallButton(icon: PhBold.check, label: 'قبول', tone: ButtonTone.accent, onTap: () => _act('accept', p, 'أصبحتما صديقين.')),
                        const SizedBox(width: 6),
                        SmallButton(icon: PhBold.x, label: 'رفض', onTap: () => _act('decline', p, 'رُفض الطلب.')),
                      ]),
                  ],
                ),
              ],
            ),
          Section(
            title: 'أصدقاؤك (${friends.length})',
            children: [
              if (friends.isEmpty)
                const EmptyState(icon: PhFill.users, title: 'لا أصدقاء بعد', body: 'ابحث عن صديقك باسم المستخدم في الأعلى.')
              else
                Panel(
                  gap: 0,
                  children: [
                    for (final p in friends) _row(p, [Icon(PhRegular.caretLeft, size: 18, color: c.faint)]),
                  ],
                ),
            ],
          ),
          if (sent.isNotEmpty)
            Section(
              title: 'طلبات أرسلتها (${sent.length})',
              children: [
                Panel(
                  gap: 0,
                  children: [
                    for (final p in sent) _row(p, [SmallButton(icon: PhBold.x, label: 'إلغاء', onTap: () => _act('cancel', p, 'أُلغي الطلب.'))]),
                  ],
                ),
              ],
            ),
        ],
      ],
    );
  }
}

/// A player's page (the site's /players/[id]): who they are and how they
/// play, when they were last active, their numbers, how reliable others
/// found them, their teams and last matches; adding, messaging, blocking or
/// reporting them.
class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({super.key, required this.id});

  final String id;

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen> {
  Map<String, dynamic>? _player;
  bool _loaded = false;
  String _relation = 'none';
  String? _seen;
  Map<String, dynamic>? _stats, _rep;
  List<({String id, String name, String role})> _teams = const [];
  List<({String id, String title, String startsAt})> _history = const [];
  bool _busy = false;
  ({Tone tone, String text})? _message;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final id = widget.id;
    try {
      final r = await Future.wait<dynamic>([
        _db
            .from('profiles')
            .select(
              'id, display_name, username, avatar_path, bio, positions, skill_level, preferred_formats, status, city:cities(name_ar), area:areas(name_ar)',
            )
            .eq('id', id)
            .maybeSingle(),
        _db.rpc('player_stats', params: {'p_user_id': id}).then<Object?>((v) => v, onError: (_) => null),
        _db.rpc('player_reputation', params: {'p_user_id': id}).then<Object?>((v) => v, onError: (_) => null),
        _db.from('team_members').select('role, team:teams(id, name, is_archived)').eq('user_id', id),
        _db
            .from('match_participants')
            .select('match:matches(id, title, starts_at)')
            .eq('user_id', id)
            .eq('status', 'confirmed')
            .order('joined_at', ascending: false)
            .limit(15),
        _db
            .rpc(
              'last_seen',
              params: {
                'p_user_ids': [id],
              },
            )
            .then<Object?>((v) => v, onError: (_) => null),
      ]);
      final p = r[0] as Map<String, dynamic>?;
      var relation = 'none';
      final me = ref.read(authProvider).userId;
      if (p?['username'] is String && p!['id'] != me) {
        final rel = await _db.rpc('find_member', params: {'p_username': p['username']});
        relation = ((rel as List? ?? const []).whereType<Map>().firstOrNull?['relation'] as String?) ?? 'none';
      }
      if (!mounted) return;
      setState(() {
        _loaded = true;
        _player = p;
        _relation = relation;
        _stats = r[1] is Map ? (r[1] as Map).cast<String, dynamic>() : null;
        _rep = r[2] is Map ? (r[2] as Map).cast<String, dynamic>() : null;
        _teams = [
          for (final t in (r[3] as List).whereType<Map>())
            if (t['team'] is Map && (t['team'] as Map)['is_archived'] != true)
              (id: (t['team'] as Map)['id'] as String, name: (t['team'] as Map)['name'] as String? ?? '', role: t['role'] as String? ?? 'player'),
        ];
        _history = [
          for (final h in (r[4] as List).whereType<Map>())
            if (h['match'] is Map)
              (
                id: (h['match'] as Map)['id'] as String,
                title: (h['match'] as Map)['title'] as String? ?? '',
                startsAt: (h['match'] as Map)['starts_at'] as String,
              ),
        ];
        _seen = (r[5] as List? ?? const []).whereType<Map>().firstOrNull?['last_seen_at'] as String?;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loaded = true;
          _message = (tone: Tone.danger, text: errorText(dbCode(e)));
        });
      }
    }
  }

  Future<void> _run(Future<String?> Function() fn, String done) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    final error = await fn();
    if (!mounted) return;
    setState(() => _busy = false);
    if (error != null) return setState(() => _message = (tone: Tone.danger, text: errorText(error)));
    HapticFeedback.mediumImpact();
    setState(() => _message = (tone: Tone.success, text: done));
    await _load();
  }

  Future<void> _openChat(String name) async {
    setState(() => _busy = true);
    final res = await directConversation(widget.id);
    if (!mounted) return;
    setState(() => _busy = false);
    if (res.id == null) return setState(() => _message = (tone: Tone.danger, text: errorText(res.error)));
    context.push('/chat/${res.id}', extra: name);
  }

  Future<void> _toggleBlock() async {
    final blocked = _relation == 'blocked';
    final ok = await confirmDialog(
      context,
      title: blocked ? 'إلغاء حظر هذا اللاعب؟' : 'حظر هذا اللاعب؟',
      body: blocked ? null : 'لن يراسلك ولن يرى متى كنت نشطاً.',
      confirm: blocked ? st('player.unblock') : st('player.block'),
      cancel: 'تراجع',
      destructive: !blocked,
    );
    if (!ok) return;
    await _run(() async {
      try {
        await _db.rpc(blocked ? 'unblock_user' : 'block_user', params: {'p_user_id': widget.id});
        return null;
      } catch (e) {
        return dbCode(e);
      }
    }, blocked ? st('success.user_unblocked') : st('success.user_blocked'));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final p = _player;
    final top = MediaQuery.paddingOf(context).top;
    Widget body;
    if (!_loaded) {
      body = ListView(
        padding: EdgeInsets.fromLTRB(20, top + 60, 20, 20),
        children: const [Skeleton(height: 260, radius: 30), SizedBox(height: 14), Skeleton(height: 120, radius: 22)],
      );
    } else if (p == null) {
      body = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_message != null) Notice(_message!.text, tone: _message!.tone),
            const EmptyState(icon: PhFill.userCircle, title: 'لم نجد هذا اللاعب'),
          ],
        ),
      );
    } else {
      final me = ref.watch(authProvider.select((a) => a.userId));
      final self = p['id'] == me;
      final name = p['display_name'] as String? ?? '';
      final seen = _seen;
      final activeNow = seen != null && DateTime.now().difference(DateTime.parse(seen)).inSeconds < 150;
      final place = [(p['area'] as Map?)?['name_ar'], (p['city'] as Map?)?['name_ar']].whereType<String>().join('، ');
      final positions = ((p['positions'] as List?) ?? const []).whereType<String>();
      final formats = ((p['preferred_formats'] as List?) ?? const []).whereType<String>();
      final stats = _stats;
      final rep = _rep;
      final username = p['username'] as String?;
      ({String label, IconData icon, VoidCallback onTap, bool primary})? friend;
      if (!self && _relation != 'blocked' && username != null) {
        friend = switch (_relation) {
          'none' => (
            label: 'إضافة صديق',
            icon: PhBold.userPlus,
            primary: true,
            onTap: () => _run(() => friendAction('add', id: widget.id, username: username), 'تم إرسال الطلب.'),
          ),
          'incoming' => (
            label: 'قبول الصداقة',
            icon: PhBold.check,
            primary: true,
            onTap: () => _run(() => friendAction('accept', id: widget.id), 'أصبحتما صديقين.'),
          ),
          'requested' => (
            label: 'تم إرسال الطلب',
            icon: PhBold.timer,
            primary: false,
            onTap: () => _run(() => friendAction('cancel', id: widget.id), 'سُحب الطلب.'),
          ),
          _ => (
            label: 'صديقك',
            icon: PhBold.check,
            primary: false,
            onTap: () async {
              if (await confirmDialog(context, title: 'إزالة الصديق؟', confirm: 'إزالة', cancel: 'تراجع', destructive: true)) {
                await _run(() => friendAction('remove', id: widget.id), 'أُزيل من أصدقائك.');
              }
            },
          ),
        };
      }
      body = RefreshIndicator.adaptive(
        color: c.accentText,
        onRefresh: _load,
        child: ListView(
          padding: EdgeInsets.only(bottom: 32 + MediaQuery.paddingOf(context).bottom),
          children: [
            // The player card on the pitch at night.
            Container(
              padding: EdgeInsets.fromLTRB(20, top + 56, 20, 26),
              decoration: const BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF06120B), Color(0xFF0F3A1F)]),
                borderRadius: BorderRadius.vertical(bottom: Radius.circular(34)),
              ),
              child: Column(
                children: [
                  Rise(
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(shape: BoxShape.circle, color: activeNow ? c.accent : Colors.white.withValues(alpha: 0.15)),
                      child: Tap(
                        label: 'عرض الصورة',
                        onTap: publicUrl('avatars', p['avatar_path'] as String?) == null
                            ? null
                            : () => openImage(context, publicUrl('avatars', p['avatar_path'] as String?)!),
                        child: Avatar(name: name, url: publicUrl('avatars', p['avatar_path'] as String?), size: 104),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  T(name, size: 26, weight: FontWeight.w700, color: Colors.white, align: TextAlign.center),
                  if (username != null)
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: T('@$username', weight: FontWeight.w600, color: c.accent),
                    ),
                  if (seen != null) T(activeNow ? '● نشط الآن' : 'نشط ${formatDay(seen)}', size: 13, color: Colors.white.withValues(alpha: 0.7)),
                  if (place.isNotEmpty) T(place, color: Colors.white.withValues(alpha: 0.7)),
                  const SizedBox(height: 10),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final x in positions) Tag(st('enums.position.$x'), tone: c.accent),
                      if (p['skill_level'] is String) Tag(st('player.selfReported', {'level': st('enums.skill.${p['skill_level']}')}), onDark: true),
                      for (final f in formats) Tag(formatLabel(f), onDark: true),
                      if (p['status'] == 'suspended') Tag(st('player.suspended'), tone: c.danger),
                    ],
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_message != null) ...[Notice(_message!.text, tone: _message!.tone), const SizedBox(height: 16)],
                  if (self)
                    WideButton(icon: PhFill.userCircleGear, label: st('player.editProfile'), onTap: () => context.push('/onboarding'))
                  else if (_relation != 'blocked')
                    Row(
                      children: [
                        if (friend != null) ...[
                          Expanded(
                            child: _Action(icon: friend.icon, label: friend.label, primary: friend.primary, busy: _busy, onTap: friend.onTap),
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          child: _Action(icon: PhBold.chatCircle, label: st('player.message'), busy: _busy, onTap: () => _openChat(name)),
                        ),
                        const SizedBox(width: 10),
                        // A voice call (their direct conversation is opened first).
                        Expanded(
                          child: _Action(
                            icon: PhFill.phone,
                            label: st('calls.call'),
                            onTap: () => ref
                                .read(callProvider)
                                .start(null, CallPeer(id: widget.id, name: name, avatarUrl: publicUrl('avatars', p['avatar_path'] as String?))),
                          ),
                        ),
                      ],
                    ),
                  if ((p['bio'] as String? ?? '').trim().isNotEmpty) ...[const SizedBox(height: 18), T((p['bio'] as String).trim(), muted: true, size: 15)],
                  const SizedBox(height: 22),
                  Section(
                    title: st('player.stats'),
                    index: 1,
                    children: [
                      if (stats == null)
                        T(st('player.statsHidden'), muted: true)
                      else ...[
                        LayoutBuilder(
                          builder: (context, box) {
                            final w = (box.maxWidth - 10) / 2;
                            return Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              children: [
                                for (final (k, label, icon) in [
                                  ('matches_played', st('player.matchesPlayed'), PhFill.soccerBall),
                                  ('goals', st('player.goals'), PhFill.lightning),
                                  ('assists', st('player.assists'), PhFill.handshake),
                                  ('clean_sheets', st('player.cleanSheets'), PhFill.shield),
                                ])
                                  SizedBox(
                                    width: w,
                                    child: _Stat(value: (stats[k] as num?)?.toInt() ?? 0, label: label, icon: icon),
                                  ),
                              ],
                            );
                          },
                        ),
                        T(st('player.statsNote', {'verified': stats['verified_results'] ?? 0}), muted: true, size: 12),
                      ],
                    ],
                  ),
                  const SizedBox(height: 22),
                  Section(
                    title: st('player.reliability'),
                    index: 2,
                    children: [
                      if (rep?['visible'] == true)
                        Panel(
                          children: [
                            for (final k in ['reliability', 'punctuality', 'sportsmanship', if (rep?['organization'] != null) 'organization'])
                              _Meter(label: st('player.rating.$k'), value: rep?[k] as num?),
                          ],
                        )
                      else
                        T(st('player.notEnoughReviews', {'count': rep?['count'] ?? 0}), muted: true),
                      if (stats != null && ((stats['attendance_marked'] as num?) ?? 0) > 0)
                        T(
                          st('player.attendance', {
                            'noShows': stats['no_shows'] ?? 0,
                            'marked': stats['attendance_marked'] ?? 0,
                            'late': stats['late_withdrawals'] ?? 0,
                          }),
                          muted: true,
                          size: 12,
                        ),
                      T(st('player.reliabilityNote'), muted: true, size: 12),
                    ],
                  ),
                  if (_teams.isNotEmpty) ...[
                    const SizedBox(height: 22),
                    Section(
                      title: st('player.teams'),
                      index: 3,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final t in _teams)
                              SmallButton(
                                icon: PhFill.usersThree,
                                label: t.role == 'player' ? t.name : '${t.name} · ${st('player.role.${t.role}')}',
                                onTap: () => context.push('/team/${t.id}'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 22),
                  Section(
                    title: st('player.history'),
                    index: 4,
                    children: [
                      if (_history.isEmpty)
                        T(st('player.noHistory'), muted: true)
                      else
                        Panel(
                          gap: 0,
                          padding: EdgeInsets.zero,
                          children: [
                            for (final (i, h) in _history.indexed)
                              Tap(
                                depth: 0.99,
                                onTap: () => context.push('/match/${h.id}'),
                                label: h.title,
                                child: Container(
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    border: i == 0 ? null : Border(top: BorderSide(color: c.line)),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(PhRegular.soccerBall, size: 18, color: c.muted),
                                      const SizedBox(width: 10),
                                      Expanded(child: T(h.title, maxLines: 1)),
                                      T(formatDay(h.startsAt), muted: true, size: 12),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                    ],
                  ),
                  if (!self) ...[
                    const SizedBox(height: 16),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 12,
                      children: [
                        TextButton.icon(
                          onPressed: _toggleBlock,
                          icon: Icon(PhRegular.prohibit, size: 16, color: c.danger),
                          label: T(_relation == 'blocked' ? st('player.unblock') : st('player.block'), color: c.danger),
                        ),
                        ReportLink(target: 'user', id: widget.id),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    }
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        leading: GlassBack(onTap: () => Navigator.of(context).maybePop()),
      ),
      body: AnnotatedRegion<SystemUiOverlayStyle>(value: SystemUiOverlayStyle.light, child: body),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({required this.icon, required this.label, required this.onTap, this.primary = false, this.busy = false});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool primary, busy;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final ink = primary ? c.accentInk : c.ink;
    return Tap(
      onTap: busy ? null : onTap,
      haptic: primary,
      label: label,
      child: Container(
        height: 50,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: primary ? c.accent : c.surface,
          borderRadius: BorderRadius.circular(999),
          border: primary ? null : Border.all(color: c.line),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 19, color: ink),
            const SizedBox(width: 8),
            Flexible(
              child: T(label, weight: FontWeight.w700, color: ink, maxLines: 1),
            ),
          ],
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label, required this.icon});

  final int value;
  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: c.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: c.accentText),
          Text(
            '$value',
            style: TextStyle(
              fontFamily: Fonts.score,
              fontFeatures: Fonts.tabular,
              fontFamilyFallback: const [Fonts.text],
              fontSize: 34,
              height: 1.2,
              fontWeight: FontWeight.w700,
              color: c.ink,
            ),
          ),
          T(label, muted: true, size: 12, maxLines: 1),
        ],
      ),
    );
  }
}

/// A rating out of five, as a bar.
class _Meter extends StatelessWidget {
  const _Meter({required this.label, required this.value});

  final String label;
  final num? value;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final share = value == null ? 0.0 : (value! / 5).clamp(0.0, 1.0).toDouble();
    return Semantics(
      label: label,
      value: value == null ? '—' : '$value من 5',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: T(label, weight: FontWeight.w600)),
              Text(
                value == null ? '—' : '$value',
                style: TextStyle(
                  fontFamily: Fonts.score,
                  fontFeatures: Fonts.tabular,
                  fontFamilyFallback: const [Fonts.text],
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: c.ink,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRSuperellipse(
            borderRadius: BorderRadius.circular(4),
            child: SizedBox(
              height: 8,
              child: Stack(
                children: [
                  Container(color: c.surface3),
                  FractionallySizedBox(
                    alignment: AlignmentDirectional.centerStart,
                    widthFactor: share,
                    child: Container(color: c.accentText),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
