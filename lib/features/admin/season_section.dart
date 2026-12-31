import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/repository.dart' show dbCode;
import '../../ui/bits.dart';
import '../../ui/form.dart';
import '../../ui/glass.dart' show confirmDialog;
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/toast.dart';
import '../season/season.dart';
import '../season/season_layer.dart';
import 'opening_section.dart' show openingDay, openingDayStart;

SupabaseClient get _db => Supabase.instance.client;

const _effects = [
  (SeasonEffect.snow, 'ثلج خفيف'),
  (SeasonEffect.fireworks, 'ألعاب نارية بمنتصف الليل'),
  (SeasonEffect.confetti, 'قصاصات بمنتصف الليل'),
  (SeasonEffect.lights, 'حبل أضوية أعلى الصفحة'),
];
const _transition = 'انتقال خاص بين الصفحات';
const _name = 'رأس السنة';

/// The same words as the site's list.
String seasonStanding(SeasonState s) => switch (s) {
  SeasonState.on => 'تعمل الآن',
  SeasonState.waiting => 'مفعّلة، وغيرها يظهر قبلها',
  SeasonState.coming => 'مجدولة',
  SeasonState.ended => 'انتهت',
  SeasonState.off => 'متوقفة',
};

/// The looks for occasions over the site and the app, for the admins (the
/// site's /admin/app, …0067): added, switched on or off, changed, deleted.
/// The database checks the admin role on every call.
class AdminSeasons extends StatefulWidget {
  const AdminSeasons({super.key, required this.say});

  final void Function(Tone, String) say;

  @override
  State<AdminSeasons> createState() => _AdminSeasonsState();
}

class _AdminSeasonsState extends State<AdminSeasons> {
  List<Season>? _list;
  bool _missing = false, _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final row = await _db.from('platform_settings').select('value').eq('key', 'app.season').maybeSingle();
      if (!mounted) return;
      setState(() {
        _missing = row == null;
        _list = readSeasons(row?['value']);
      });
    } catch (e) {
      if (mounted && _list == null) setState(() => _missing = true);
    }
  }

  Future<void> _do(Future<void> Function() run, String done) async {
    setState(() => _busy = true);
    try {
      await run();
      widget.say(Tone.success, done);
      // On this phone at once, whatever the live signal does.
      unawaited(Seasons.refresh(atOnce: true));
      await _load();
    } catch (e) {
      widget.say(Tone.danger, errorText(dbCode(e)));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _open([Season? s]) async {
    final saved = await Navigator.of(context, rootNavigator: true).push<bool>(MaterialPageRoute(builder: (_) => SeasonEditor(season: s)));
    if (saved != true || !mounted) return;
    widget.say(Tone.success, 'حُفظت المناسبة.');
    await _load();
  }

  Future<void> _delete(Season s) async {
    if (!await confirmDialog(context, title: 'حذف $_name؟', confirm: 'حذف', destructive: true)) return;
    await _do(() => _db.rpc('admin_delete_season', params: {'p_id': s.id}), 'حُذفت المناسبة.');
  }

  @override
  Widget build(BuildContext context) {
    final list = _list, now = DateTime.now();
    final shown = list == null ? null : seasonAt(list, now);
    return Section(
      title: 'أجواء رأس السنة',
      children: [
        T('ثلج خفيف وزينة هادئة فوق الموقع والتطبيق أيام رأس السنة. تشتغل بأيامها وتنتهي وحدها.', muted: true, size: 13),
        if (_missing)
          const Notice('شغّل تحديث قاعدة البيانات 0067 لتظهر أجواء رأس السنة.', tone: Tone.info)
        else if (list == null)
          const Skeleton(height: 120, radius: 22)
        else ...[
          if (list.isEmpty) T('ماكو شي مضاف. التطبيق والموقع بشكلهم المعتاد.', muted: true, size: 13),
          for (final s in list) _card(s, seasonState(s, shown, now)),
          if (list.length < 12)
            PrimaryButton(label: 'مناسبة جديدة', onPressed: _busy ? null : _open)
          else
            T('وصلت إلى 12 مناسبة: احذف واحدة لإضافة غيرها.', muted: true, size: 13),
        ],
      ],
    );
  }

  Widget _card(Season s, SeasonState state) => Panel(
    children: [
      Row(
        children: [
          const _Mark(),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                T(_name, weight: FontWeight.w700),
                T('من ${dayMonthYear(openingDay(s.starts))} إلى ${dayMonthYear(openingDay(s.ends, end: true))}', muted: true, size: 13),
                T(
                  [
                    for (final (e, name) in _effects)
                      if (s.has(e)) name,
                    if (s.transition) _transition,
                  ].join(' · '),
                  muted: true,
                  size: 13,
                ),
                const SizedBox(height: 6),
                Tag(seasonStanding(state), tone: state == SeasonState.on ? context.colors.success : null),
              ],
            ),
          ),
        ],
      ),
      // One that is over is changed (new days) or deleted, not switched on.
      if (state != SeasonState.ended)
        SwitchRow(
          label: 'مفعّلة',
          value: s.active,
          onChanged: _busy ? null : (v) => _do(() => _db.rpc('admin_set_season_active', params: {'p_id': s.id, 'p_is_active': v}), 'حُفظت المناسبة.'),
        ),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _PreviewButton(look: s),
          SmallButton(icon: PhBold.pencilSimple, label: 'تعديل', onTap: _busy ? null : () => _open(s)),
          SmallButton(icon: PhBold.trash, label: 'حذف', tone: ButtonTone.danger, onTap: _busy ? null : () => _delete(s)),
        ],
      ),
    ],
  );
}

/// The occasion's mark, in its colours.
class _Mark extends StatelessWidget {
  const _Mark();

  @override
  Widget build(BuildContext context) => Container(
    width: 44,
    height: 44,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(13),
      gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF22301F), Color(0xFF0C0E0B)]),
    ),
    child: const Icon(PhBold.sparkle, size: 24, color: Color(0xFFFFD166)),
  );
}

/// Plays [look] over the page, for the admin alone.
class _PreviewButton extends StatefulWidget {
  const _PreviewButton({required this.look, this.wide = false});

  final SeasonLook look;
  final bool wide;

  @override
  State<_PreviewButton> createState() => _PreviewButtonState();
}

class _PreviewButtonState extends State<_PreviewButton> {
  Timer? _playing;

  void _play() {
    if (_playing?.isActive ?? false) return;
    FocusScope.of(context).unfocus();
    playSeason(context, widget.look);
    _playing = Timer(const Duration(seconds: 11), () {});
  }

  @override
  void dispose() {
    _playing?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.wide ? WideButton(icon: PhBold.play, label: 'شوفها هسه', onTap: _play) : SmallButton(icon: PhBold.play, label: 'شوفها هسه', onTap: _play);
}

/// An occasion's look: a new one, or [season] changed. True when saved.
class SeasonEditor extends StatefulWidget {
  const SeasonEditor({super.key, this.season});

  final Season? season;

  @override
  State<SeasonEditor> createState() => _SeasonEditorState();
}

class _SeasonEditorState extends State<SeasonEditor> {
  late Set<SeasonEffect> _chosen = (widget.season?.effects ?? seasonPreset).toSet();
  late bool _turns = widget.season?.transition ?? false, _active = widget.season?.active ?? true;
  late DateTime _from, _to;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final was = widget.season, days = seasonDays(DateTime.now());
    _from = was == null ? days.from : openingDay(was.starts);
    _to = was == null ? days.to : openingDay(was.ends, end: true);
  }

  SeasonLook get _look => SeasonLook(
    effects: [
      for (final e in SeasonEffect.values)
        if (_chosen.contains(e)) e,
    ],
    transition: _turns,
  );

  Future<void> _day({required bool end}) async {
    final now = DateTime.now();
    final first = DateTime(now.year - 1), last = DateTime(now.year + 5, 12, 31);
    final at = end ? _to : _from;
    final day = await showDatePicker(context: context, initialDate: at.isBefore(first) || at.isAfter(last) ? now : at, firstDate: first, lastDate: last);
    if (day != null && mounted) setState(() => end ? _to = day : _from = day);
  }

  Future<void> _save() async {
    final look = _look, starts = openingDayStart(_from), ends = openingDayStart(_to, end: true);
    final wrong = look.effects.isEmpty && !look.transition
        ? 'season_empty'
        : !starts.isBefore(ends)
        ? 'invalid_dates'
        : ends.difference(starts) > const Duration(days: 45)
        ? 'season_too_long'
        : null;
    if (wrong != null) {
      showToast(context, errorText(wrong), tone: Tone.danger);
      return;
    }
    setState(() => _busy = true);
    try {
      await _db.rpc(
        'admin_save_season',
        params: {
          'p_id': widget.season?.id,
          'p_occasion': newYear,
          'p_effects': [for (final e in look.effects) e.name],
          'p_transition': look.transition,
          'p_starts_at': starts.toIso8601String(),
          'p_ends_at': ends.toIso8601String(),
          'p_is_active': _active,
        },
      );
      unawaited(Seasons.refresh(atOnce: true));
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showToast(context, errorText(dbCode(e)), tone: Tone.danger);
    }
  }

  @override
  Widget build(BuildContext context) {
    final look = _look;
    return FormPage(
      title: widget.season == null ? 'مناسبة جديدة' : 'تعديل المناسبة',
      children: [
        const FieldLabel('شنو يطلع'),
        Choice(options: _effects, selected: _chosen, multiple: true, onChanged: (e) => setState(() => _chosen = e)),
        SwitchRow(label: _transition, sub: 'الصفحة تنفتح من مكان اللمسة.', value: _turns, onChanged: (v) => setState(() => _turns = v)),
        const FieldLabel('متى تظهر'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            SmallButton(icon: PhBold.calendar, label: 'من ${dayMonthYear(_from)}', onTap: () => _day(end: false)),
            SmallButton(icon: PhBold.calendar, label: 'إلى ${dayMonthYear(_to)}', onTap: () => _day(end: true)),
          ],
        ),
        T('بتوقيت بغداد، واليوم الأخير كامل. أطول مدة 45 يوم.', muted: true, size: 13),
        SwitchRow(label: 'مفعّلة', value: _active, onChanged: (v) => setState(() => _active = v)),
        if (look.effects.isNotEmpty || look.transition) ...[
          _PreviewButton(look: look, wide: true),
          T(
            'تطلع فوق هذه الصفحة إلك وحدك، بدون ما تنحفظ. الثلج اللي ينلعب بيه يطلع فوق الشريط بالصفحة الرئيسية. إذا موبايلك مفعّل بيه تقليل الحركة تشوف الأضوية وحدها، وهيج يشوفها كل واحد مفعّلها.',
            muted: true,
            size: 13,
          ),
        ],
        PrimaryButton(label: widget.season == null ? 'إضافة المناسبة' : 'حفظ', busy: _busy, onPressed: _busy ? null : _save),
      ],
    );
  }
}
