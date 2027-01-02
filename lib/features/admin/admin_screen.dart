import 'dart:async';
import 'dart:convert';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'app_section.dart';
import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../core/site_api.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../core/upload.dart';
import '../../data/admin.dart';
import '../../ui/bits.dart';
import '../../ui/form.dart';
import '../../ui/glass.dart' show confirmDialog, isApple;
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/layout.dart';
import '../../ui/person.dart';
import '../../ui/media_player.dart';

String _a(String key, [Map<String, Object?> args = const {}]) => st('admin.$key', args);

/// The system's fixed-width font, for codes and keys.
String _mono(BuildContext context) => isApple(context) ? 'Menlo' : 'monospace';

final _thousands = RegExp(r'\B(?=(\d{3})+(?!\d))');

/// A count as the app writes numbers: grouped by thousands.
String groupDigits(num x) => x.round().toString().replaceAll(_thousands, ',');

/// What happened after an action: the site's success wording, or its error.
typedef Say = void Function(Tone tone, String text);

/// Runs one admin action through the site; true when it went through.
typedef AdminRun = Future<bool> Function(String op, Map<String, dynamic> input);

/// The site's ConfirmAction: a question first; with a reason, a sheet asks
/// for it (required where the site requires it). The reason ('' without
/// one), or null when the admin changed their mind.
Future<String?> confirmAdmin(
  BuildContext context, {
  required String title,
  String? body,
  required String confirm,
  String? reason,
  bool destructive = true,
}) async {
  if (reason != null) {
    return askText(context, title: title, label: _a('reason'), hint: body, saveLabel: confirm, maxLength: 1000, required: reason == 'required');
  }
  final ok = await confirmDialog(context, title: title, body: body, confirm: confirm, cancel: st('messages.cancel'), destructive: destructive);
  return ok ? '' : null;
}

/// The admin and moderator pages (the site's /admin), in one screen with its
/// sections. Showing them is a convenience: the database checks the role
/// again for everything read here and every action.
class AdminScreen extends ConsumerStatefulWidget {
  const AdminScreen({super.key, this.section});

  final String? section;

  @override
  ConsumerState<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends ConsumerState<AdminScreen> {
  String? _section;
  ({Tone tone, String text})? _notice;
  Timer? _clear;
  bool _noSecondFactor = false;

  @override
  void initState() {
    super.initState();
    hasSecondFactor().then((has) => mounted ? setState(() => _noSecondFactor = !has) : null);
  }

  @override
  void dispose() {
    _clear?.cancel();
    super.dispose();
  }

  void _say(Tone tone, String text) {
    _clear?.cancel();
    setState(() => _notice = (tone: tone, text: text));
    _clear = Timer(const Duration(seconds: 4), () => mounted ? setState(() => _notice = null) : null);
  }

  Future<bool> _run(String op, Map<String, dynamic> input) async {
    final res = await adminAction(op, input);
    if (!mounted) return false;
    if (res.ok) {
      HapticFeedback.mediumImpact();
      final message = res.data['message'] as String?;
      _say(Tone.success, message != null && hasText('success.$message') ? st('success.$message') : _a('update'));
      return true;
    }
    HapticFeedback.heavyImpact();
    _say(Tone.danger, res.fieldError != null ? fieldText(res.fieldError!) : errorText(res.error));
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final roles = ref.watch(authProvider.select((a) => a.profile?.roles ?? const <String>[]));
    final me = ref.watch(authProvider.select((a) => a.userId)) ?? '';
    final allowed = sectionsFor(roles);
    if (allowed.isEmpty) {
      return Scaffold(
        appBar: PageBar(title: _a('title')),
        body: EmptyState(icon: PhFill.lock, title: st('errors.forbidden')),
      );
    }
    final section = allowed.contains(_section ?? widget.section) ? (_section ?? widget.section)! : 'overview';
    void go(String s) {
      if (allowed.contains(s)) setState(() => _section = s);
    }

    return FormPage(
      title: _a('title'),
      children: [
        Row(
          children: [
            Expanded(
              child: T(_a('nav.label'), weight: FontWeight.w700, size: 12, color: c.accentText),
            ),
            T(roles.contains('admin') ? _a('roleAdmin') : _a('roleModerator'), muted: true, size: 12),
          ],
        ),
        PillTabs<String>(
          tabs: [for (final s in allowed) (s, _a('nav.$s'))],
          value: section,
          onChanged: (s) => setState(() {
            _notice = null;
            _section = s;
          }),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          child: _notice == null ? const SizedBox(width: double.infinity) : Notice(_notice!.text, tone: _notice!.tone),
        ),
        KeyedSubtree(
          key: ValueKey(section),
          child: switch (section) {
            'reports' => _Reports(run: _run),
            'users' => _Users(run: _run, me: me),
            'venues' => _Venues(run: _run, admin: roles.contains('admin')),
            'content' => _Content(run: _run, admin: roles.contains('admin')),
            'bookings' => const _Bookings(),
            'promotions' => _Promotions(say: _say),
            'app' => AdminAppSection(say: _say),
            'audit' => const _Audit(),
            'settings' => _Settings(run: _run),
            _ => _Overview(go: go, noSecondFactor: _noSecondFactor),
          },
        ),
      ],
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => const Column(
    children: [
      Skeleton(height: 120, radius: 22),
      SizedBox(height: 12),
      Skeleton(height: 120, radius: 22),
      SizedBox(height: 12),
      Skeleton(height: 120, radius: 22),
    ],
  );
}

/// Items one under the other, with the page's spacing.
class _Stack extends StatelessWidget {
  const _Stack(this.children, {this.gap = 14});

  final List<Widget> children;
  final double gap;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < children.length; i++) ...[if (i > 0) SizedBox(height: gap), children[i]],
    ],
  );
}

/// A label and its value, on one line.
class _Line extends StatelessWidget {
  const _Line(this.label, this.value, {this.color, this.personId});

  final String label, value;
  final Color? color;

  /// When the value is a person: their page, on a tap.
  final String? personId;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        T(label, muted: true, size: 14),
        const SizedBox(width: 12),
        Expanded(
          child: PersonTap(
            id: personId,
            name: value,
            child: T(value, weight: FontWeight.w600, align: TextAlign.end, color: color),
          ),
        ),
      ],
    ),
  );
}

/// Data the site shows as code (a report's snapshot, an audit entry's details).
class _Code extends StatelessWidget {
  const _Code(this.value);

  final Object? value;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      constraints: const BoxConstraints(maxHeight: 160),
      decoration: ShapeDecoration(
        color: c.surface2,
        shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(10),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: SelectableText(
            const JsonEncoder.withIndent('  ').convert(value),
            style: TextStyle(fontFamily: _mono(context), fontSize: 12, color: c.muted),
          ),
        ),
      ),
    );
  }
}

/// A search box with its button.
class _Search extends StatelessWidget {
  const _Search({required this.controller, required this.label, required this.onSearch});

  final TextEditingController controller;
  final String label;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      Expanded(
        child: Field(label: label, controller: controller, action: TextInputAction.search, onSubmitted: (_) => onSearch()),
      ),
      const SizedBox(width: 8),
      SmallButton(icon: PhBold.magnifyingGlass, label: _a('search'), onTap: onSearch),
    ],
  );
}

/// The overview: the platform's numbers (worked out every 5 minutes) and what waits.
class _Overview extends StatefulWidget {
  const _Overview({required this.go, required this.noSecondFactor});

  final ValueChanged<String> go;
  final bool noSecondFactor;

  @override
  State<_Overview> createState() => _OverviewState();
}

class _OverviewState extends State<_Overview> {
  ({Map<String, num> stats, String? computedAt, bool error})? _data;

  @override
  void initState() {
    super.initState();
    loadStats().then((d) => mounted ? setState(() => _data = d) : null);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final d = _data;
    if (d == null) return const _Loading();
    final s = d.stats;
    return _Stack([
      if (widget.noSecondFactor)
        Tap(
          onTap: () => context.push('/security'),
          child: Notice('${_a('secondFactorAdvice')} ${_a('secondFactorAdviceAction')}', tone: Tone.info),
        ),
      if (d.error) Notice(_a('loadError')),
      LayoutBuilder(
        builder: (context, box) {
          final columns = box.maxWidth >= 560 ? 3 : 2;
          final w = (box.maxWidth - 10 * (columns - 1)) / columns;
          return Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final (i, k) in statKeys.indexed)
                SizedBox(
                  width: w,
                  child: Rise(
                    index: i,
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: c.surface,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: c.line),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            groupDigits(s[k] ?? 0),
                            style: TextStyle(fontFamily: Fonts.score, fontFeatures: Fonts.tabular, fontSize: 28, height: 1.1, color: c.ink),
                          ),
                          T(_a('stats.$k'), muted: true, size: 12, maxLines: 2),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
      if (d.computedAt != null) T(_a('statsAsOf', {'time': formatDateTime(d.computedAt!)}), muted: true, size: 12),
      if ((s['reports_open'] ?? 0) > 0) WideButton(icon: PhBold.flag, label: _a('reviewReports'), onTap: () => widget.go('reports')),
      if ((s['venues_pending_verification'] ?? 0) > 0) WideButton(icon: PhFill.sealCheck, label: _a('reviewVenues'), onTap: () => widget.go('venues')),
    ]);
  }
}

/// Reports by status: what was reported and by whom, its media, and what a
/// moderator can do.
class _Reports extends StatefulWidget {
  const _Reports({required this.run});

  final AdminRun run;

  @override
  State<_Reports> createState() => _ReportsState();
}

class _ReportsState extends State<_Reports> {
  String _status = 'open';
  ({List<AdminReport> rows, Map<String, ReportMedia> media})? _data;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await loadReports(_status);
      if (mounted) setState(() => _data = d);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(null));
    }
  }

  Future<void> _act(String op, Map<String, dynamic> input) async {
    if (await widget.run(op, input)) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return _Stack([
      T(_a('reportsDescription'), muted: true),
      PillTabs<String>(
        tabs: [for (final s in reportStatuses) (s, _a('reportStatuses.$s'))],
        value: _status,
        onChanged: (s) {
          setState(() {
            _status = s;
            _data = null;
          });
          _load();
        },
      ),
      if (_error != null) Notice(_error!),
      if (d == null && _error == null) const _Loading(),
      if (d != null && d.rows.isEmpty) EmptyState(icon: PhFill.flag, title: _a('noReports')),
      if (d != null)
        for (final (i, r) in d.rows.indexed)
          Rise(
            index: i,
            child: ReportCard(key: ValueKey(r.id), report: r, media: d.media[r.targetId], act: _act),
          ),
    ]);
  }
}

class ReportCard extends StatefulWidget {
  const ReportCard({super.key, required this.report, this.media, required this.act});

  final AdminReport report;
  final ReportMedia? media;
  final Future<void> Function(String op, Map<String, dynamic> input) act;

  @override
  State<ReportCard> createState() => ReportCardState();
}

class ReportCardState extends State<ReportCard> {
  late String _next = widget.report.status == 'open' ? 'in_review' : widget.report.status;
  late final _note = TextEditingController(text: widget.report.resolutionNote);
  bool _busy = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _ask(String title, String op, Map<String, dynamic> input, {String? body, String confirm = ''}) async {
    final reason = await confirmAdmin(context, title: title, body: body, confirm: confirm.isEmpty ? title : confirm, reason: 'required');
    if (reason != null && reason.isNotEmpty) await widget.act(op, {...input, 'reason': reason});
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final r = widget.report;
    final m = widget.media;
    return Panel(
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Tag(st('report.categories.${r.category}'), tone: c.danger),
            Tag(_a('targets.${r.targetType}')),
            PersonTap(
              id: r.reporterId,
              name: r.reporter ?? '',
              child: T('${formatDateTime(r.createdAt)} · ${_a('reportedBy', {'name': r.reporter ?? '-'})}', muted: true, size: 12),
            ),
          ],
        ),
        if (r.details != null && r.details!.isNotEmpty) T(r.details!),
        _Code(r.snapshot),
        if (m?.image != null)
          ClipRSuperellipse(
            borderRadius: BorderRadius.circular(12),
            child: Semantics(
              label: _a('reportedPicture'),
              image: true,
              child: CachedNetworkImage(
                imageUrl: m!.image!,
                height: 220,
                width: double.infinity,
                fit: BoxFit.contain,
                memCacheHeight: (220 * MediaQuery.devicePixelRatioOf(context)).round(),
              ),
            ),
          ),
        // The reported voice note or video, played here.
        if (m?.voice != null) VoiceNote(url: m!.voice!),
        if (m?.video != null) VideoThumb(url: m!.video!),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (r.route != null) SmallButton(icon: PhRegular.eye, label: _a('viewTarget'), onTap: () => context.push(r.route!)),
            if (r.hideable)
              SmallButton(
                icon: PhRegular.eyeSlash,
                label: _a('hideContent'),
                tone: ButtonTone.danger,
                onTap: () => _ask(_a('hideContent'), 'set_hidden', {'entity_type': r.targetType, 'entity_id': r.targetId, 'hidden': true}),
              ),
            if (r.isMessage)
              SmallButton(
                icon: PhBold.trash,
                label: _a('removeMessage'),
                tone: ButtonTone.danger,
                onTap: () => _ask(_a('removeMessage'), 'remove_message', {'message_id': r.targetId}, body: _a('removeMessageDescription')),
              ),
            if (r.userTarget != null)
              SmallButton(
                icon: PhBold.prohibit,
                label: _a('suspendUser'),
                tone: ButtonTone.danger,
                onTap: () => _ask(
                  _a('suspendUser'),
                  'set_user_status',
                  {'user_id': r.userTarget, 'status': 'suspended'},
                  body: _a('suspendDescription'),
                  confirm: _a('suspend'),
                ),
              ),
          ],
        ),
        Container(
          padding: const EdgeInsets.only(top: 10),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: c.line)),
          ),
          child: _Stack(gap: 10, [
            Select<String>(
              label: _a('reportStatus'),
              options: [for (final s in reportStatuses) (s, _a('reportStatuses.$s'))],
              value: _next,
              onChanged: (v) => setState(() => _next = v),
            ),
            Field(label: _a('resolutionNote'), controller: _note, lines: 2, maxLength: 1000, keyboardType: TextInputType.multiline),
            PrimaryButton(
              label: _a('update'),
              busy: _busy,
              onPressed: _busy
                  ? null
                  : () async {
                      setState(() => _busy = true);
                      await widget.act('update_report', {'report_id': r.id, 'status': _next, 'note': _note.text});
                      if (mounted) setState(() => _busy = false);
                    },
            ),
          ]),
        ),
      ],
    );
  }
}

/// Members (admins only): search, suspend or restore, roles, two-step reset,
/// and deleting a member.
class _Users extends StatefulWidget {
  const _Users({required this.run, required this.me});

  final AdminRun run;
  final String me;

  @override
  State<_Users> createState() => _UsersState();
}

class _UsersState extends State<_Users> {
  final _q = TextEditingController();
  String _search = '';
  int _page = 0;
  ({List<AdminUser> rows, bool more, Set<String> secondFactor})? _data;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await loadUsers(_search, _page);
      if (mounted) {
        setState(() {
          _data = d;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = errorText(null));
    }
  }

  Future<void> _act(String op, Map<String, dynamic> input) async {
    if (await widget.run(op, input)) await _load();
  }

  Future<void> _menu(AdminUser u) async {
    final secondFactor = _data?.secondFactor.contains(u.id) ?? false;
    final choice = await showSheet<String>(
      context,
      title: u.name,
      builder: (context) => Column(
        children: [
          SheetOption(icon: PhFill.userCircle, label: 'الملف الشخصي', onTap: () => Navigator.pop(context, 'open')),
          if (u.status == 'active')
            SheetOption(icon: PhBold.prohibit, label: _a('suspend'), onTap: () => Navigator.pop(context, 'suspend'))
          else
            SheetOption(icon: PhBold.check, label: _a('restore'), onTap: () => Navigator.pop(context, 'restore')),
          for (final role in const ['moderator', 'admin'])
            u.roles.contains(role)
                ? SheetOption(icon: PhBold.userMinus, label: _a('revoke.$role'), onTap: () => Navigator.pop(context, 'revoke:$role'))
                : SheetOption(icon: PhFill.crown, label: _a('grant.$role'), onTap: () => Navigator.pop(context, 'grant:$role')),
          if (secondFactor) SheetOption(icon: PhFill.shield, label: _a('resetSecondFactor'), onTap: () => Navigator.pop(context, 'reset')),
          // An admin must lose the role before they can be deleted.
          if (!u.roles.contains('admin')) SheetOption(icon: PhBold.trash, label: _a('deleteMember'), onTap: () => Navigator.pop(context, 'delete')),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case 'open':
        context.push('/player/${u.id}');
      case 'suspend':
        final reason = await confirmAdmin(context, title: _a('suspendUser'), body: _a('suspendDescription'), confirm: _a('suspend'), reason: 'required');
        if (reason != null && reason.isNotEmpty) await _act('set_user_status', {'user_id': u.id, 'status': 'suspended', 'reason': reason});
      case 'restore':
        await _act('set_user_status', {'user_id': u.id, 'status': 'active'});
      case 'reset':
        final reason = await confirmAdmin(
          context,
          title: _a('resetSecondFactor'),
          body: _a('resetSecondFactorDescription'),
          confirm: _a('resetSecondFactor'),
          reason: 'optional',
        );
        if (reason != null) await _act('reset_second_factor', {'user_id': u.id, 'reason': reason});
      case 'delete':
        await showSheet<void>(
          context,
          title: _a('deleteMemberTitle'),
          builder: (_) => _DeleteMember(user: u, run: widget.run, onDone: _load),
        );
      default:
        final (verb, role) = (choice.split(':').first, choice.split(':').last);
        final grant = verb == 'grant';
        final ok = await confirmAdmin(
          context,
          title: _a('$verb.$role'),
          body: grant ? _a('grantDescription.$role') : null,
          confirm: _a('$verb.$role'),
          destructive: !grant,
        );
        if (ok != null) await _act('set_role', {'user_id': u.id, 'role': role, 'grant': grant});
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final d = _data;
    void search() {
      setState(() {
        _page = 0;
        _search = cleanTerm(_q.text);
        _data = null;
      });
      _load();
    }

    void page(int p) {
      setState(() {
        _page = p;
        _data = null;
      });
      _load();
    }

    return _Stack([
      _Search(controller: _q, label: _a('searchUsers'), onSearch: search),
      if (_error != null) Notice(_error!),
      if (d == null && _error == null) const _Loading(),
      if (d != null && d.rows.isEmpty) const EmptyState(icon: PhFill.users, title: 'لا نتائج'),
      if (d != null)
        for (final (i, u) in d.rows.indexed)
          Rise(
            index: i,
            child: Panel(
              gap: 6,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    T(u.name, weight: FontWeight.w700, size: 16),
                    if (u.status == 'suspended') Tag(_a('suspended'), tone: c.danger),
                    if (d.secondFactor.contains(u.id)) Tag(_a('secondFactor'), tone: c.success),
                    for (final r in u.roles) Tag(_a('role.$r'), tone: c.accentText),
                  ],
                ),
                if (u.contact.isNotEmpty) Directionality(textDirection: TextDirection.ltr, child: T(u.contact, muted: true, size: 13)),
                if (u.id != widget.me)
                  WithButtons(
                    min: 120,
                    buttons: [SmallButton(icon: PhBold.slidersHorizontal, label: _a('actions'), onTap: () => _menu(u))],
                    child: T('${_a('joined')}: ${formatDateTime(u.createdAt)}', muted: true, size: 12),
                  )
                else
                  Ends(start: T('${_a('joined')}: ${formatDateTime(u.createdAt)}', muted: true, size: 12), end: T(_a('you'), muted: true, size: 12)),
              ],
            ),
          ),
      if (d != null && (_page > 0 || d.more))
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          children: [
            if (_page > 0) SmallButton(icon: PhBold.caretRight, label: st('common.previous'), onTap: () => page(_page - 1)),
            if (d.more) SmallButton(icon: PhBold.caretLeft, label: st('common.next'), onTap: () => page(_page + 1)),
          ],
        ),
    ]);
  }
}

/// Deleting a member for good: what goes and what stays, or why they can't
/// be; the admin types the word.
class _DeleteMember extends StatefulWidget {
  const _DeleteMember({required this.user, required this.run, required this.onDone});

  final AdminUser user;
  final AdminRun run;
  final Future<void> Function() onDone;

  @override
  State<_DeleteMember> createState() => _DeleteMemberState();
}

class _DeleteMemberState extends State<_DeleteMember> {
  static const _word = 'حذف';
  late final Future<DeletionPreview?> _preview = deletionPreview(widget.user.id);
  final _confirm = TextEditingController();
  final _reason = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _confirm.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _confirm.dispose();
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: FutureBuilder<DeletionPreview?>(
        future: _preview,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator.adaptive()),
            );
          }
          final p = snap.data;
          if (p == null) return Notice(_a('deleteUnavailable'), tone: Tone.info);
          final blocked = p.self
              ? _a('deleteBlockedSelf')
              : p.admin
              ? _a('deleteBlockedAdmin')
              : p.ownsVenues.isNotEmpty
              ? _a('deleteBlockedVenue', {'venues': p.ownsVenues.join('، ')})
              : null;
          return _Stack(gap: 10, [
            T(_a('deleteMemberIntro', {'name': p.name})),
            T(_a('deleteGoes'), weight: FontWeight.w700, color: c.danger),
            for (final x in [
              _a('deleteGoesAccount'),
              _a('deleteGoesMatches', {'count': groupDigits(p.matches), 'tournaments': groupDigits(p.tournaments)}),
              _a('deleteGoesMessages', {'count': groupDigits(p.messages)}),
              _a('deleteGoesTeams', {'count': groupDigits(p.teams)}),
              _a('deleteGoesReviews', {'count': groupDigits(p.reviews)}),
            ])
              T('• $x', muted: true),
            T(_a('deleteStays'), weight: FontWeight.w700),
            for (final x in [
              _a('deleteStaysBookings', {'count': groupDigits(p.bookings), 'upcoming': groupDigits(p.upcomingBookings)}),
              _a('deleteStaysRecords'),
            ])
              T('• $x', muted: true),
            if (blocked != null)
              Notice(blocked, tone: Tone.info)
            else ...[
              Field(label: _a('deleteReason'), controller: _reason, maxLength: 500),
              Field(label: _a('deleteConfirm', {'word': _word}), controller: _confirm),
              PrimaryButton(
                label: _a('deleteSubmit'),
                busy: _busy,
                onPressed: _confirm.text.trim() != _word || _busy
                    ? null
                    : () async {
                        setState(() => _busy = true);
                        final ok = await widget.run('delete_member', {'user_id': widget.user.id, 'confirm': _confirm.text.trim(), 'reason': _reason.text});
                        if (!context.mounted) return;
                        setState(() => _busy = false);
                        if (ok) {
                          Navigator.of(context).pop();
                          await widget.onDone();
                        }
                      },
              ),
            ],
          ]);
        },
      ),
    );
  }
}

/// What deleting something for good takes with it, what stays, and why it
/// can't go yet.
typedef DeletionInfo = ({String intro, String goesTitle, List<String> goes, List<String> stays, String? blocked});

/// Deleting a match or a venue for good: what goes and what stays, or what
/// has to be done first; the admin types the word.
class DeleteForever extends StatefulWidget {
  const DeleteForever({super.key, required this.preview, required this.delete, this.onBlocked});

  /// Asked once, as the sheet opens: a sheet is built again with every step of
  /// the keyboard. Null when the database can't delete yet (migration 0070).
  final Future<DeletionInfo?> Function() preview;
  final Future<bool> Function(String confirm, String reason) delete;

  /// Where to settle what stands in the way.
  final ({String label, VoidCallback open})? onBlocked;

  @override
  State<DeleteForever> createState() => _DeleteForeverState();
}

class _DeleteForeverState extends State<DeleteForever> {
  static const _word = 'حذف';
  late final Future<DeletionInfo?> _preview = widget.preview();
  final _confirm = TextEditingController();
  final _reason = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _confirm.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _confirm.dispose();
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: FutureBuilder<DeletionInfo?>(
        future: _preview,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator.adaptive()),
            );
          }
          final p = snap.data;
          if (p == null) return Notice(_a('deleteNotReady'), tone: Tone.info);
          return _Stack(gap: 10, [
            T(p.intro),
            T(p.goesTitle, weight: FontWeight.w700, color: c.danger),
            for (final x in p.goes) T('• $x', muted: true),
            if (p.stays.isNotEmpty) ...[T(_a('deleteVenueStays'), weight: FontWeight.w700), for (final x in p.stays) T('• $x', muted: true)],
            if (p.blocked != null) ...[
              Notice(p.blocked!, tone: Tone.info),
              if (widget.onBlocked != null)
                PrimaryButton(
                  label: widget.onBlocked!.label,
                  onPressed: () {
                    Navigator.of(context).pop();
                    widget.onBlocked!.open();
                  },
                ),
            ] else ...[
              Field(label: _a('deleteReason'), controller: _reason, maxLength: 500),
              Field(label: _a('deleteConfirm', {'word': _word}), controller: _confirm),
              PrimaryButton(
                label: _a('deleteSubmit'),
                busy: _busy,
                onPressed: _confirm.text.trim() != _word || _busy
                    ? null
                    : () async {
                        setState(() => _busy = true);
                        final ok = await widget.delete(_confirm.text.trim(), _reason.text);
                        if (!context.mounted) return;
                        setState(() => _busy = false);
                        if (ok) Navigator.of(context).pop();
                      },
              ),
            ],
          ]);
        },
      ),
    );
  }
}

/// Venues by verification status: verify or reject with a note, hide or show,
/// and (admins) delete for good.
class _Venues extends StatefulWidget {
  const _Venues({required this.run, required this.admin});

  final AdminRun run;
  final bool admin;

  @override
  State<_Venues> createState() => _VenuesState();
}

class _VenuesState extends State<_Venues> {
  Future<void> _delete(AdminVenue v) => showSheet<void>(
    context,
    title: _a('deleteVenueTitle'),
    builder: (_) => DeleteForever(
      preview: () => venueDeletion(v.id).then(
        (p) => p == null
            ? null
            : (
                intro: _a('deleteVenueIntro', {'name': p.name}),
                goesTitle: _a('deleteGoes'),
                goes: [
                  _a('deleteVenueBookings', {'count': groupDigits(p.bookings)}),
                  _a('deleteVenueReviews', {'count': groupDigits(p.reviews)}),
                  _a('deleteVenueImages', {'count': groupDigits(p.images)}),
                  _a('deleteVenueStaff', {'count': groupDigits(p.staff)}),
                ],
                stays: [
                  _a('deleteVenueMatches', {'count': groupDigits(p.matches)}),
                ],
                blocked: p.upcoming > 0
                    ? _a('deleteVenueBlockedBookings', {'count': groupDigits(p.upcoming)})
                    : p.refunds > 0
                    ? _a('deleteVenueBlockedRefunds', {'count': groupDigits(p.refunds)})
                    : null,
              ),
      ),
      onBlocked: (label: _a('deleteVenueManage'), open: () => context.push('/manage/venue/${v.id}')),
      delete: (confirm, reason) async {
        final ok = await widget.run('delete_venue', {'venue_id': v.id, 'confirm': confirm, 'reason': reason});
        if (ok) await _load();
        return ok;
      },
    ),
  );

  String _status = 'pending';
  List<AdminVenue>? _rows;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = await loadAdminVenues(_status);
      if (mounted) setState(() => _rows = rows);
    } catch (_) {
      if (mounted) setState(() => _error = errorText(null));
    }
  }

  Future<void> _act(String op, Map<String, dynamic> input) async {
    if (await widget.run(op, input)) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return _Stack([
      T(_a('venuesDescription'), muted: true),
      PillTabs<String>(
        tabs: [for (final s in verificationStatuses) (s, st('venuePage.verification.$s'))],
        value: _status,
        onChanged: (s) {
          setState(() {
            _status = s;
            _rows = null;
          });
          _load();
        },
      ),
      if (_error != null) Notice(_error!),
      if (rows == null && _error == null) const _Loading(),
      if (rows != null && rows.isEmpty) EmptyState(icon: PhFill.court, title: _a('noVenues')),
      if (rows != null)
        for (final (i, v) in rows.indexed)
          Rise(
            index: i,
            child: AdminVenueCard(key: ValueKey('${v.id}${v.verification}${v.hidden}'), venue: v, act: _act, onDelete: widget.admin ? () => _delete(v) : null),
          ),
    ]);
  }
}

class AdminVenueCard extends StatefulWidget {
  const AdminVenueCard({super.key, required this.venue, required this.act, this.onDelete});

  final AdminVenue venue;

  /// Deleting it for good (admins only).
  final VoidCallback? onDelete;
  final Future<void> Function(String op, Map<String, dynamic> input) act;

  @override
  State<AdminVenueCard> createState() => AdminVenueCardState();
}

class AdminVenueCardState extends State<AdminVenueCard> {
  late String _status = widget.venue.verification == 'pending' ? 'verified' : widget.venue.verification;
  late final _note = TextEditingController(text: widget.venue.note);
  bool _busy = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final v = widget.venue;
    return Panel(
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Tap(
              onTap: () => context.push('/venue/${v.id}'),
              child: T(v.name, weight: FontWeight.w700, size: 17),
            ),
            if (v.city != null) Tag(v.city!),
            if (v.hidden) Tag(_a('hidden'), tone: c.danger),
          ],
        ),
        PersonTap(
          id: v.ownerId,
          name: v.owner ?? '',
          child: Facts(size: 13, [
            (PhRegular.user, '${_a('owner')}: ${v.owner ?? '-'}'),
            if (v.phone != null) (PhRegular.phone, v.phone!),
            if (v.address != null) (PhRegular.mapPin, v.address!),
            (PhRegular.clock, formatDateTime(v.createdAt)),
          ]),
        ),
        Select<String>(
          label: _a('verificationStatus'),
          options: [for (final s in verificationStatuses) (s, st('venuePage.verification.$s'))],
          value: _status,
          onChanged: (s) => setState(() => _status = s),
        ),
        Field(label: _a('verificationNote'), controller: _note, maxLength: 300),
        PrimaryButton(
          label: _a('update'),
          busy: _busy,
          onPressed: _busy
              ? null
              : () async {
                  setState(() => _busy = true);
                  await widget.act('set_verification', {'venue_id': v.id, 'status': _status, 'note': _note.text});
                  if (mounted) setState(() => _busy = false);
                },
        ),
        T(_a('verificationChecklist'), muted: true, size: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _HideButton(hidden: v.hidden, type: 'venue', id: v.id, act: widget.act),
            if (widget.onDelete != null) SmallButton(icon: PhBold.trash, label: _a('deleteForever'), tone: ButtonTone.danger, onTap: widget.onDelete),
          ],
        ),
      ],
    );
  }
}

/// Hiding something from members (with a reason), or showing it again.
class _HideButton extends StatelessWidget {
  const _HideButton({required this.hidden, required this.type, required this.id, required this.act});

  final bool hidden;
  final String type, id;
  final Future<void> Function(String op, Map<String, dynamic> input) act;

  @override
  Widget build(BuildContext context) => SmallButton(
    icon: hidden ? PhRegular.eye : PhRegular.eyeSlash,
    label: hidden ? _a('unhide') : _a('hideContent'),
    tone: hidden ? ButtonTone.accent : ButtonTone.danger,
    onTap: () async {
      if (hidden) {
        final ok = await confirmAdmin(context, title: _a('unhide'), confirm: _a('unhide'), destructive: false);
        if (ok != null) await act('set_hidden', {'entity_type': type, 'entity_id': id, 'hidden': false});
      } else {
        final reason = await confirmAdmin(context, title: _a('hideContent'), confirm: _a('hideContent'), reason: 'required');
        if (reason != null && reason.isNotEmpty) await act('set_hidden', {'entity_type': type, 'entity_id': id, 'hidden': true, 'reason': reason});
      }
    },
  );
}

/// Matches, teams and tournaments: search, hide or show, cancel a match, and
/// (admins) delete the matches that are over, one or all the old ones.
class _Content extends StatefulWidget {
  const _Content({required this.run, required this.admin});

  final AdminRun run;
  final bool admin;

  @override
  State<_Content> createState() => _ContentState();
}

class _ContentState extends State<_Content> {
  Future<void> _delete(ContentRow r) => showSheet<void>(
    context,
    title: _a('deleteMatchTitle'),
    builder: (_) => DeleteForever(
      preview: () => matchDeletion(r.id).then(
        (p) => p == null
            ? null
            : (
                intro: _a('deleteMatchIntro', {'name': p.title, 'date': formatDay(p.startsAt)}),
                goesTitle: _a('deleteMatchGoes'),
                goes: [
                  _a('deleteMatchPlayers', {'count': groupDigits(p.players)}),
                  _a('deleteMatchMessages', {'count': groupDigits(p.messages)}),
                  _a('deleteMatchReviews', {'count': groupDigits(p.reviews)}),
                ],
                stays: const <String>[],
                blocked: p.blocked ? _a('deleteMatchBlocked') : null,
              ),
      ),
      delete: (confirm, reason) async {
        final ok = await widget.run('delete_match', {'match_id': r.id, 'confirm': confirm, 'reason': reason});
        if (ok) await _load();
        return ok;
      },
    ),
  );

  String _kind = 'match';
  final _q = TextEditingController();
  String _search = '';
  List<ContentRow>? _rows;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final rows = await loadContent(_kind, _search);
      if (mounted) {
        setState(() {
          _rows = rows;
          _failed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _act(String op, Map<String, dynamic> input) async {
    if (await widget.run(op, input)) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final rows = _rows;
    String route(String id) => switch (_kind) {
      'match' => '/match/$id',
      'team' => '/team/$id',
      _ => '/tournament/$id',
    };
    return _Stack([
      T(_a('contentDescription'), muted: true),
      PillTabs<String>(
        tabs: [for (final k in contentKinds) (k, _a('targets.$k'))],
        value: _kind,
        onChanged: (k) {
          setState(() {
            _kind = k;
            _rows = null;
            _failed = false;
          });
          _load();
        },
      ),
      _Search(
        controller: _q,
        label: _a('search'),
        onSearch: () {
          setState(() {
            _search = _q.text.trim();
            _rows = null;
            _failed = false;
          });
          _load();
        },
      ),
      if (rows == null && _failed)
        LoadFailed(
          onRetry: () {
            setState(() => _failed = false);
            _load();
          },
        ),
      if (rows == null && !_failed) const _Loading(),
      if (rows != null && rows.isEmpty) const EmptyState(icon: PhRegular.magnifyingGlass, title: 'لا نتائج'),
      if (rows != null)
        for (final (i, r) in rows.indexed)
          Rise(
            index: i,
            child: Panel(
              gap: 8,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Tap(
                        onTap: () => context.push(route(r.id)),
                        child: T(r.name, weight: FontWeight.w700),
                      ),
                    ),
                    if (r.status != null) ...[const SizedBox(width: 6), Tag(_contentStatus(_kind, r.status!))],
                    if (r.hidden) ...[const SizedBox(width: 6), Tag(_a('hidden'), tone: c.danger)],
                  ],
                ),
                T(formatDateTime(r.createdAt), muted: true, size: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _HideButton(hidden: r.hidden, type: _kind, id: r.id, act: _act),
                    if (_kind == 'match' && r.status != null && r.status != 'completed' && r.status != 'cancelled')
                      SmallButton(
                        icon: PhBold.prohibit,
                        label: _a('cancelMatch'),
                        tone: ButtonTone.danger,
                        onTap: () async {
                          final reason = await confirmAdmin(context, title: _a('cancelMatch'), confirm: _a('cancelMatch'), reason: 'required');
                          if (reason != null && reason.isNotEmpty) await _act('cancel_match', {'match_id': r.id, 'reason': reason});
                        },
                      ),
                    if (widget.admin && _kind == 'match' && (r.over || r.status == 'cancelled' || r.status == 'completed'))
                      SmallButton(icon: PhBold.trash, label: _a('deleteForever'), tone: ButtonTone.danger, onTap: () => _delete(r)),
                  ],
                ),
              ],
            ),
          ),
      if (widget.admin && _kind == 'match' && rows != null) OldMatchesCard(run: widget.run, onDone: _load),
    ]);
  }
}

String _contentStatus(String kind, String status) {
  for (final key in [if (kind == 'match') 'matchStatus.$status' else 'enums.tournamentStatus.$status', 'matchStatus.$status']) {
    if (hasText(key)) return st(key);
  }
  return status;
}

/// Empties the database of matches long over: how old, how many there are,
/// and the typed word.
class OldMatchesCard extends StatefulWidget {
  const OldMatchesCard({super.key, required this.run, required this.onDone, this.counts});

  final AdminRun run;
  final Future<void> Function() onDone;

  /// How many matches there are per age, instead of asking (tests).
  final Map<int, int>? counts;

  @override
  State<OldMatchesCard> createState() => _OldMatchesCardState();
}

class _OldMatchesCardState extends State<OldMatchesCard> {
  static const _word = 'حذف';
  late Map<int, int>? _counts = widget.counts;
  int? _picked;

  /// The oldest there are, until the admin picks.
  int get _days => _picked ?? oldMatchDays.lastWhere((d) => (_counts?[d] ?? 0) > 0, orElse: () => 0);
  final _confirm = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _confirm.addListener(() => setState(() {}));
    if (_counts == null) _load();
  }

  @override
  void dispose() {
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final counts = await oldMatchCounts();
    if (mounted) setState(() => _counts = counts);
  }

  @override
  Widget build(BuildContext context) {
    final counts = _counts;
    // None to delete, or a database that can't yet: nothing to offer.
    if (counts == null || counts.values.every((n) => n == 0)) return const SizedBox.shrink();
    return Panel(
      gap: 12,
      children: [
        T(_a('oldMatchesTitle'), weight: FontWeight.w700, size: 16),
        T(_a('oldMatchesNote'), muted: true),
        Select<int>(
          label: _a('oldMatchesAge'),
          options: [
            for (final d in oldMatchDays) (d, _a('oldMatchesOption', {'days': '$d', 'count': groupDigits(counts[d] ?? 0)})),
          ],
          value: _days,
          onChanged: (d) => setState(() => _picked = d),
        ),
        Field(label: _a('deleteConfirm', {'word': _word}), controller: _confirm),
        PrimaryButton(
          label: _a('oldMatchesSubmit'),
          busy: _busy,
          onPressed: _confirm.text.trim() != _word || _busy || (counts[_days] ?? 0) == 0
              ? null
              : () async {
                  setState(() => _busy = true);
                  final ok = await widget.run('delete_old_matches', {'days': _days, 'confirm': _confirm.text.trim()});
                  if (!mounted) return;
                  setState(() => _busy = false);
                  if (ok) {
                    _confirm.clear();
                    _picked = null;
                    await Future.wait([_load(), widget.onDone()]);
                  }
                },
        ),
      ],
    );
  }
}

/// Every venue's last 100 bookings; handled from each venue's own dashboard.
class _Bookings extends StatefulWidget {
  const _Bookings();

  @override
  State<_Bookings> createState() => _BookingsState();
}

class _BookingsState extends State<_Bookings> {
  List<AdminBooking>? _rows;

  @override
  void initState() {
    super.initState();
    loadAdminBookings().then((r) => mounted ? setState(() => _rows = r) : null, onError: (_) => mounted ? setState(() => _rows = const []) : null);
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return _Stack(gap: 12, [
      T(_a('bookingsDescription'), muted: true),
      if (rows == null) const _Loading(),
      if (rows != null && rows.isEmpty) const EmptyState(icon: PhFill.calendar, title: 'لا حجوزات'),
      if (rows != null)
        for (final (i, r) in rows.indexed)
          Rise(
            index: i,
            child: Panel(
              gap: 4,
              children: [
                Row(
                  children: [
                    Expanded(child: T(r.venue ?? '-', weight: FontWeight.w700)),
                    Tag(st('bookings.status.${r.status}')),
                  ],
                ),
                _Line(_a('customer'), r.requester ?? st('bookings.kind.${r.kind}'), personId: r.requester == null ? null : r.requesterId),
                _Line(_a('when'), formatDateTime(r.startsAt)),
                _Line(_a('value'), formatPrice(r.price, r.currency)),
                if (r.venueId != null)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: SmallButton(
                      icon: PhFill.gear,
                      label: _a('handle'),
                      onTap: () => context.push('/manage/venue/${r.venueId}', extra: 'bookings'),
                    ),
                  ),
              ],
            ),
          ),
    ]);
  }
}

/// The audit log (admins only), newest first, 50 at a time.
class _Audit extends StatefulWidget {
  const _Audit();

  @override
  State<_Audit> createState() => _AuditState();
}

class _AuditState extends State<_Audit> {
  final _stack = <int?>[null];
  ({List<AuditRow> rows, int? older})? _data;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _data = null);
    try {
      final d = await loadAudit(_stack.last);
      if (mounted) setState(() => _data = d);
    } catch (_) {
      if (mounted) setState(() => _data = (rows: const <AuditRow>[], older: null));
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return _Stack(gap: 12, [
      T(_a('auditDescription'), muted: true),
      if (d == null) const _Loading(),
      if (d != null)
        for (final (i, r) in d.rows.indexed)
          Rise(
            index: i,
            child: Panel(
              gap: 6,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: PersonTap(
                        id: r.actorId,
                        name: r.actor ?? '',
                        child: T(r.actor ?? _a('system'), weight: FontWeight.w700),
                      ),
                    ),
                    T(formatDateTime(r.createdAt), muted: true, size: 12),
                  ],
                ),
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Text(
                    '${r.action} · ${r.entityType}:${(r.entityId ?? '').length > 8 ? r.entityId!.substring(0, 8) : r.entityId ?? ''}',
                    style: TextStyle(fontFamily: _mono(context), fontSize: 13, color: context.colors.ink),
                  ),
                ),
                if (r.details is Map && (r.details as Map).isNotEmpty) _Code(r.details),
              ],
            ),
          ),
      if (d != null && (_stack.length > 1 || d.older != null))
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          children: [
            if (_stack.length > 1)
              SmallButton(
                icon: PhRegular.arrowClockwise,
                label: _a('auditNewest'),
                onTap: () {
                  _stack
                    ..clear()
                    ..add(null);
                  _load();
                },
              ),
            if (d.older != null)
              SmallButton(
                icon: PhBold.caretLeft,
                label: st('common.next'),
                onTap: () {
                  _stack.add(d.older);
                  _load();
                },
              ),
          ],
        ),
    ]);
  }
}

/// The platform's settings (admins only): policies, cities and areas.
class _Settings extends StatefulWidget {
  const _Settings({required this.run});

  final AdminRun run;

  @override
  State<_Settings> createState() => _SettingsState();
}

class _SettingsState extends State<_Settings> {
  ({List<Setting> settings, List<CityRow> cities, List<({String id, String slug, String name, String cityId})> areas})? _data;
  final _fields = <String, TextEditingController>{};
  final _active = <String, bool>{};
  String? _areaCity;
  bool _busy = false;
  int _version = 0;

  static const _cityFields = ['slug', 'name_en', 'name_ar', 'timezone', 'country_code', 'currency'];
  static const _blankCity = {'slug': '', 'name_en': '', 'name_ar': '', 'timezone': 'Asia/Baghdad', 'country_code': 'IQ', 'currency': 'IQD'};

  String _label(String k) => switch (k) {
    'slug' => 'slug',
    'name_en' => _a('nameEn'),
    'name_ar' => _a('nameAr'),
    'timezone' => _a('timezone'),
    'country_code' => _a('country'),
    _ => _a('currency'),
  };

  TextEditingController _field(String key, String initial) => _fields.putIfAbsent(key, () => TextEditingController(text: initial));

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await loadSettings();
      if (mounted) setState(() => _data = d);
    } catch (_) {}
  }

  Future<bool> _act(String op, Map<String, dynamic> input) async {
    setState(() => _busy = true);
    final ok = await widget.run(op, input);
    if (ok) await _load();
    if (mounted) setState(() => _busy = false);
    return ok;
  }

  Map<String, dynamic> _take(String prefix, Iterable<String> keys) => {for (final k in keys) k: _fields['$prefix$k']?.text ?? ''};

  @override
  Widget build(BuildContext context) {
    final d = _data;
    if (d == null) return const _Loading();
    return _Stack([
      const Notice('حالة بوت واتساب والمكالمات الصوتية (التشخيص وربط الرقم) تظهر في صفحة إعدادات الإدارة في الموقع.', tone: Tone.info),
      T(_a('policies'), weight: FontWeight.w700, size: 18),
      for (final s in d.settings)
        Panel(
          gap: 6,
          children: [
            Directionality(
              textDirection: TextDirection.ltr,
              child: T(s.key, weight: FontWeight.w600, size: 13),
            ),
            if (s.description != null) T(s.description!, muted: true, size: 12),
            Field(label: s.key, controller: _field('setting:${s.key}', jsonEncode(s.value)), ltr: true),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: SmallButton(
                icon: PhBold.check,
                label: _a('update'),
                onTap: () => _act('update_setting', {'key': s.key, 'value': _fields['setting:${s.key}']!.text}),
              ),
            ),
          ],
        ),
      T(_a('cities'), weight: FontWeight.w700, size: 18),
      for (final city in d.cities)
        Panel(
          gap: 8,
          children: [
            for (final k in _cityFields) Field(label: _label(k), controller: _field('city:${city['id']}:$k', '${city[k] ?? ''}'), ltr: k != 'name_ar'),
            SwitchRow(
              label: _a('active'),
              value: _active[city['id']] ?? city['is_active'] == true,
              onChanged: (v) => setState(() => _active[city['id'] as String] = v),
            ),
            PrimaryButton(
              label: _a('update'),
              busy: _busy,
              onPressed: _busy
                  ? null
                  : () => _act('upsert_city', {
                      'id': city['id'],
                      ..._take('city:${city['id']}:', _cityFields),
                      'is_active': (_active[city['id']] ?? city['is_active'] == true) ? '1' : '0',
                    }),
            ),
          ],
        ),
      Panel(
        key: ValueKey('newCity$_version'),
        gap: 8,
        children: [
          T(_a('addCity'), weight: FontWeight.w700),
          for (final k in _cityFields) Field(label: _label(k), controller: _field('newCity$_version:$k', _blankCity[k]!), ltr: k != 'name_ar'),
          PrimaryButton(
            label: _a('add'),
            busy: _busy,
            onPressed: _busy
                ? null
                : () async {
                    if (await _act('upsert_city', _take('newCity$_version:', _cityFields))) setState(() => _version++);
                  },
          ),
        ],
      ),
      T(_a('areas'), weight: FontWeight.w700, size: 18),
      Panel(
        key: ValueKey('newArea$_version'),
        gap: 8,
        children: [
          T(_a('addArea'), weight: FontWeight.w700),
          Select<String>(
            label: _a('city'),
            options: [for (final city in d.cities) (city['id'] as String, '${city['name_ar']}')],
            value: _areaCity,
            onChanged: (v) => setState(() => _areaCity = v),
          ),
          for (final k in const ['slug', 'name_en', 'name_ar']) Field(label: _label(k), controller: _field('newArea$_version:$k', ''), ltr: k != 'name_ar'),
          PrimaryButton(
            label: _a('add'),
            busy: _busy,
            onPressed: _areaCity == null || _busy
                ? null
                : () async {
                    if (await _act('upsert_area', {
                      'city_id': _areaCity,
                      ..._take('newArea$_version:', const ['slug', 'name_en', 'name_ar']),
                    })) {
                      setState(() => _version++);
                    }
                  },
          ),
        ],
      ),
      Wrap(spacing: 6, runSpacing: 6, children: [for (final x in d.areas) Tag('${x.name} · ${x.slug}')]),
    ]);
  }
}

/// Promotional WhatsApp messages (admins only): who agreed, a new campaign,
/// and the campaigns so far.
class _Promotions extends StatefulWidget {
  const _Promotions({required this.say});

  final Say say;

  @override
  State<_Promotions> createState() => _PromotionsState();
}

class _PromotionsState extends State<_Promotions> {
  Promotions? _data;
  final _body = TextEditingController();
  final _link = TextEditingController();
  String _city = '', _place = '';
  XFile? _image;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _body.addListener(() => setState(() {}));
    _load();
  }

  @override
  void dispose() {
    _body.dispose();
    _link.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await loadPromotions();
      if (mounted) setState(() => _data = d);
    } catch (_) {
      if (mounted) setState(() => _error = errorText(null));
    }
  }

  Future<void> _send(int count) async {
    final ok = await confirmDialog(
      context,
      title: _a('promoConfirmTitle'),
      body: '${_a('promoConfirmCount', {'count': groupDigits(count)})}\n\n${_a('promoConfirmBody')}',
      confirm: _a('promoConfirm'),
      cancel: st('messages.cancel'),
    );
    if (!ok || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final res = await PromotionActions.start(
      body: _body.text.trim(),
      cityId: _city.isEmpty ? null : _city,
      venueId: _place.isEmpty ? null : _place,
      link: _link.text.trim().isEmpty ? null : _link.text.trim(),
      image: _image,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (res.ok) {
      widget.say(Tone.success, st('success.campaign_started'));
      _body.clear();
      _link.clear();
      setState(() {
        _image = null;
        _place = '';
      });
      await _load();
    } else {
      final field = res.data['field'];
      setState(() => _error = field is Map && field['error'] is String ? fieldText(field['error'] as String) : errorText(res.error));
    }
  }

  Future<void> _stop(Campaign c) async {
    final ok = await confirmDialog(
      context,
      title: _a('promoStopTitle'),
      body: _a('promoStopBody', {'waiting': groupDigits(c.waiting)}),
      confirm: _a('promoStop'),
      cancel: st('messages.cancel'),
      destructive: true,
    );
    if (!ok) return;
    final SiteResult res = await PromotionActions.stop(c.id);
    widget.say(res.ok ? Tone.success : Tone.danger, res.ok ? st('success.campaign_stopped') : errorText(res.error));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final d = _data;
    if (d == null) return _error != null ? Notice(_error!) : const _Loading();
    final names = {for (final x in d.cities) x.id: x.name};
    final audience = [
      ('', _a('promoEveryone', {'count': groupDigits(d.total)}), d.total),
      for (final e in d.byCity.entries)
        if (names.containsKey(e.key)) (e.key, _a('promoCity', {'city': names[e.key], 'count': groupDigits(e.value)}), e.value),
    ];
    final count = audience.where((o) => o.$1 == _city).firstOrNull?.$3 ?? 0;
    final active = d.campaigns.any((x) => x.status == 'sending');
    return _Stack([
      T(_a('promotionsDescription'), muted: true),
      if (!d.canSend) Notice(_a('waNotConfigured'), tone: Tone.info) else if (d.audienceError) Notice(_a('waDatabaseMissing'), tone: Tone.info),
      Panel(
        gap: 2,
        children: [
          _Line(_a('promoOptedIn'), groupDigits(d.optedIn ?? d.total)),
          _Line(_a('promoLeftToday'), groupDigits(d.leftToday)),
          _Line(_a('waBotAnswer'), _a('promoBot.${d.canSend ? d.bot : 'not_configured'}'), color: d.bot == 'ready' ? c.success : c.danger),
          const SizedBox(height: 6),
          T(_a('promoPacingHint'), muted: true, size: 12),
        ],
      ),
      T(_a('promoNew'), weight: FontWeight.w700, size: 18),
      if (active)
        Notice(_a('promoOneAtATime'), tone: Tone.info)
      else
        Panel(
          gap: 12,
          children: [
            if (_error != null) Notice(_error!),
            Field(label: _a('promoText'), hint: _a('promoTextHint'), controller: _body, lines: 4, maxLength: 1000, keyboardType: TextInputType.multiline),
            Select<String>(
              label: _a('promoAudience'),
              options: [for (final o in audience) (o.$1, o.$2)],
              value: _city,
              onChanged: (v) => setState(() => _city = v),
            ),
            if (d.media) ...[
              T(_a('promoImage'), weight: FontWeight.w600, size: 14),
              T(_a('promoImageHint'), muted: true, size: 12),
              if (_image != null)
                ClipRSuperellipse(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    height: 180,
                    width: double.infinity,
                    child: Image(image: XFileImage(_image!), fit: BoxFit.cover),
                  ),
                ),
              Wrap(
                spacing: 8,
                children: [
                  SmallButton(
                    icon: PhFill.image,
                    label: _a('promoImage'),
                    onTap: () async {
                      final p = await pickPicture(ImageSource.gallery, max: 1600);
                      if (p != null && mounted) setState(() => _image = p);
                    },
                  ),
                  if (_image != null)
                    SmallButton(icon: PhBold.trash, label: _a('promoImageRemove'), tone: ButtonTone.danger, onTap: () => setState(() => _image = null)),
                ],
              ),
              Select<String>(
                label: _a('promoPlace'),
                hint: _a('promoPlaceHint'),
                options: [('', _a('promoPlaceNone')), for (final v in d.venues) (v.id, v.address != null ? '${v.name} · ${v.address}' : v.name)],
                value: _place,
                onChanged: (v) => setState(() => _place = v),
              ),
              Field(label: _a('promoLink'), hint: _a('promoLinkHint'), controller: _link, placeholder: 'https://', ltr: true, keyboardType: TextInputType.url),
            ] else
              T(_a('promoMediaOld'), muted: true, size: 12),
            PrimaryButton(
              label: _a('promoSend'),
              busy: _busy,
              onPressed: !d.canSend || _body.text.trim().length < 5 || count == 0 || _busy ? null : () => _send(count),
            ),
          ],
        ),
      T(_a('promoCampaigns'), weight: FontWeight.w700, size: 18),
      if (d.campaigns.isEmpty) T(_a('promoNone'), muted: true),
      for (final (i, x) in d.campaigns.indexed)
        Rise(
          index: i,
          child: Panel(
            gap: 6,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Tag(_a('promoStatus.${x.status}'), tone: x.status == 'sending' ? c.accentText : null),
                  Tag(x.cityId != null ? (names[x.cityId] ?? '-') : _a('promoAll')),
                  if (x.image) Tag(_a('promoWithImage')),
                  if (x.link) Tag(_a('promoWithLink')),
                  T('${formatDateTime(x.createdAt)}${x.by != null ? ' · ${x.by}' : ''}', muted: true, size: 12),
                ],
              ),
              T(x.body, maxLines: 4),
              if (x.place != null) T('📍 ${x.place}', muted: true, size: 13),
              T(
                '${_a('promoRecipients', {'count': groupDigits(x.recipients)})} · ${_a('promoReportValue', {'sent': groupDigits(x.sent), 'failed': groupDigits(x.failed), 'skipped': groupDigits(x.skipped), 'waiting': groupDigits(x.waiting)})}',
                muted: true,
                size: 13,
              ),
              if (x.status == 'sending')
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: SmallButton(icon: PhBold.prohibit, label: _a('promoStop'), tone: ButtonTone.danger, onTap: () => _stop(x)),
                ),
            ],
          ),
        ),
    ]);
  }
}

/// A picked picture, before it is sent.
class XFileImage extends ImageProvider<XFileImage> {
  const XFileImage(this.file);

  final XFile file;

  @override
  Future<XFileImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(XFileImage key, ImageDecoderCallback decode) => OneFrameImageStreamCompleter(
    file.readAsBytes().then((b) => ImmutableBuffer.fromUint8List(b)).then(decode).then((codec) => codec.getNextFrame()).then((f) => ImageInfo(image: f.image)),
  );

  @override
  bool operator ==(Object other) => other is XFileImage && other.file.path == file.path;

  @override
  int get hashCode => file.path.hashCode;
}
