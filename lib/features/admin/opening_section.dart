import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/errors.dart';
import '../../core/theme.dart';
import '../../data/repository.dart' show dbCode, publicUrl;
import '../../ui/bits.dart';
import '../../ui/form.dart';
import '../../ui/glass.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/toast.dart';
import '../opening/opening_file.dart';
import '../opening/opening_look.dart';
import '../opening/opening_screen.dart';

SupabaseClient get _db => Supabase.instance.client;
const _bucket = 'app-openings';

/// One of the admins' openings: what phones show, its name here, and whether it is on.
typedef AdminOpening = ({OpeningLook look, String name, bool active});

AdminOpening adminOpening(Map<String, dynamic> j) => (look: OpeningLook.fromJson(j), name: '${j['name'] ?? ''}', active: j['is_active'] == true);

const _scenes = [
  (OpeningScene.kick, 'ضربة اللاعب'),
  (OpeningScene.pitch, 'الملعب يرتسم'),
  (OpeningScene.lights, 'أضواء الملعب'),
  (OpeningScene.pulse, 'نبضة سريعة'),
  (OpeningScene.file, 'ملف من عندي'),
  (OpeningScene.none, 'بدون شاشة'),
];
const _effects = [
  (OpeningEffect.none, 'بدون'),
  (OpeningEffect.confetti, 'قصاصات ملوّنة'),
  (OpeningEffect.fireworks, 'ألعاب نارية'),
  (OpeningEffect.ramadan, 'هلال وفوانيس'),
  (OpeningEffect.iraq, 'ألوان العراق'),
];

/// Ready ones for an occasion, as on the site (src/lib/app-opening.ts).
const openingPresets = <(String, OpeningLook)>[
  (
    'العيد',
    OpeningLook(
      title: 'عيدكم مبارك',
      line: 'كل عام وأنتم بخير، والملعب يجمعنا',
      background: Color(0xFF0B1B3A),
      accent: Color(0xFFFFC83D),
      effect: OpeningEffect.confetti,
    ),
  ),
  ('رمضان', OpeningLook(title: 'رمضان كريم', background: Color(0xFF14123A), accent: Color(0xFFF2C14E), effect: OpeningEffect.ramadan)),
  (
    'مباراة المنتخب',
    OpeningLook(
      scene: OpeningScene.lights,
      title: 'كلنا ويا العراق',
      line: 'اليوم نشجّع، وباچر نلعب',
      background: Color(0xFF0A0F0B),
      accent: Color(0xFF22B35A),
      effect: OpeningEffect.iraq,
    ),
  ),
  (
    'نهائي البطولة',
    OpeningLook(scene: OpeningScene.lights, title: 'يوم النهائي', line: 'منو يرفع الكاس؟', accent: Color(0xFFFFC83D), effect: OpeningEffect.fireworks),
  ),
];

const _offset = Duration(hours: 3); // Baghdad, no summer time

/// A day in Baghdad as the moment it starts; with [end], as the moment it is over.
DateTime openingDayStart(DateTime day, {bool end = false}) => DateTime.utc(day.year, day.month, day.day + (end ? 1 : 0)).subtract(_offset);

/// Back to the day in Baghdad; with [end], the last day it still shows.
DateTime openingDay(DateTime at, {bool end = false}) {
  final b = at.toUtc().add(_offset).subtract(end ? const Duration(milliseconds: 1) : Duration.zero);
  return DateTime(b.year, b.month, b.day);
}

String openingDayText(DateTime d) => '${d.year}/${d.month}/${d.day}';

String openingDates(OpeningLook l) {
  final from = l.starts == null ? null : openingDayText(openingDay(l.starts!)), to = l.ends == null ? null : openingDayText(openingDay(l.ends!, end: true));
  if (from != null && to != null) return 'من $from إلى $to';
  if (from != null) return 'من $from';
  return to != null ? 'حتى $to' : 'دائمًا';
}

/// Where one stands: the same words as the site's list.
String openingStanding(AdminOpening o, OpeningLook? shown, DateTime now) {
  if (!o.active) return 'متوقفة';
  if (o.look.ends != null && !now.isBefore(o.look.ends!)) return 'انتهت';
  if (o.look.starts != null && now.isBefore(o.look.starts!)) return 'مجدولة';
  return shown?.id == o.look.id ? 'تعمل الآن' : 'مفعّلة، وغيرها يظهر قبلها';
}

/// Plays [look] over the page, as the app would at its next start.
Future<void> playOpening(BuildContext context, OpeningLook look, {String? file}) {
  FocusScope.of(context).unfocus();
  return Navigator.of(context, rootNavigator: true).push<void>(
    PageRouteBuilder(
      opaque: false,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (context, _, _) =>
          OpeningScreen(look: look, file: file, greeting: look.greet ? 'مساء الخير يا بطل' : null, onReveal: () {}, onDone: () => Navigator.of(context).pop()),
    ),
  );
}

/// A saved opening's file, brought to the phone to be played.
Future<String?> _fetch(String? media) async {
  final url = media == null ? null : publicUrl(_bucket, media);
  if (url == null) return null;
  final file = File('${(await getTemporaryDirectory()).path}/$media');
  if (await file.exists()) return file.path;
  final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 40));
  if (res.statusCode != 200 || res.bodyBytes.isEmpty) return null;
  await file.writeAsBytes(res.bodyBytes, flush: true);
  return file.path;
}

/// The app's opening screens, for the admins (the site's /admin/app, …0065).
/// The database checks the admin role on every call.
class AdminOpenings extends StatefulWidget {
  const AdminOpenings({super.key, required this.say});

  final void Function(Tone, String) say;

  @override
  State<AdminOpenings> createState() => _AdminOpeningsState();
}

class _AdminOpeningsState extends State<AdminOpenings> {
  List<AdminOpening>? _list;
  bool _missing = false, _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = await _db
          .from('app_openings')
          .select('id, name, scene, title, line, background, accent, effect, sound, greet, media_path, seconds, starts_at, ends_at, is_active')
          .order('updated_at', ascending: false);
      if (!mounted) return;
      setState(() {
        _missing = false;
        _list = [for (final r in rows) adminOpening(r)];
      });
    } catch (_) {
      if (mounted) setState(() => _missing = true);
    }
  }

  Future<void> _do(Future<void> Function() run, String done) async {
    setState(() => _busy = true);
    try {
      await run();
      widget.say(Tone.success, done);
      await _load();
    } on StorageException {
      widget.say(Tone.danger, errorText('upload_failed'));
    } catch (e) {
      widget.say(Tone.danger, errorText(dbCode(e)));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _open([AdminOpening? o]) async {
    final saved = await Navigator.of(context, rootNavigator: true).push<bool>(MaterialPageRoute(builder: (_) => OpeningEditor(opening: o)));
    if (saved != true || !mounted) return;
    widget.say(Tone.success, 'حُفظت شاشة الافتتاح. تظهر من الفتحة التالية.');
    await _load();
  }

  Future<void> _play(OpeningLook look) async {
    setState(() => _busy = true);
    String? file;
    var failed = false;
    try {
      file = await _fetch(look.media);
      failed = look.scene == OpeningScene.file && file == null;
    } catch (_) {
      failed = true;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (failed) {
      showToast(context, errorText('network'), tone: Tone.danger);
      return;
    }
    await playOpening(context, look, file: file);
  }

  Future<void> _delete(AdminOpening o) async {
    if (!await confirmDialog(context, title: 'حذف شاشة ${o.name}؟', confirm: 'حذف', destructive: true)) return;
    await _do(() async {
      final path = await _db.rpc('admin_delete_opening', params: {'p_id': o.look.id});
      if (path is String) await _db.storage.from(_bucket).remove([path]);
    }, 'حُذفت شاشة الافتتاح.');
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    final now = DateTime.now();
    final shown = list == null
        ? null
        : openingAt([
            for (final o in list)
              if (o.active) o.look,
          ], now);
    return Section(
      title: 'شاشة الافتتاح',
      children: [
        T('تطلع مع كل فتحة للتطبيق، وأي تغيير هنا يوصل للموبايلات بدون تحديث، من الفتحة التالية.', muted: true, size: 13),
        if (_missing)
          const Notice('شغّل تحديث قاعدة البيانات 0065 لتظهر شاشات الافتتاح.', tone: Tone.info)
        else if (list == null)
          const Skeleton(height: 120, radius: 22)
        else ...[
          for (final o in list) _card(o, openingStanding(o, shown, now)),
          Panel(
            children: [
              _head(const OpeningLook(), 'شاشة التطبيق الأساسية', 'لاعب الشعار يضرب الكرة. تظهر متى ما ماكو غيرها.', shown == null ? 'تعمل الآن' : 'احتياط'),
              Wrap(
                children: [SmallButton(icon: PhBold.play, label: 'شغّلها هسه', onTap: _busy ? null : () => _play(const OpeningLook()))],
              ),
            ],
          ),
          if (list.length < 20)
            PrimaryButton(label: 'شاشة جديدة', onPressed: _busy ? null : _open)
          else
            T('وصلت إلى 20 شاشة: احذف واحدة لإضافة غيرها.', muted: true, size: 13),
        ],
      ],
    );
  }

  Widget _head(OpeningLook look, String name, String sub, String standing) => Row(
    children: [
      _Swatch(look.background, look.accent),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            T(name, weight: FontWeight.w700, maxLines: 2),
            T(sub, muted: true, size: 13),
            const SizedBox(height: 6),
            Tag(standing, tone: standing == 'تعمل الآن' ? context.colors.success : null),
          ],
        ),
      ),
    ],
  );

  Widget _card(AdminOpening o, String standing) => Panel(
    children: [
      _head(o.look, o.name, '${_scenes.firstWhere((s) => s.$1 == o.look.scene).$2} · ${openingDates(o.look)}', standing),
      SwitchRow(
        label: 'مفعّلة',
        value: o.active,
        onChanged: _busy ? null : (v) => _do(() => _db.rpc('admin_set_opening_active', params: {'p_id': o.look.id, 'p_is_active': v}), 'حُفظت شاشة الافتتاح.'),
      ),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          if (o.look.scene != OpeningScene.none) SmallButton(icon: PhBold.play, label: 'شغّلها هسه', onTap: _busy ? null : () => _play(o.look)),
          SmallButton(icon: PhBold.pencilSimple, label: 'تعديل', onTap: _busy ? null : () => _open(o)),
          SmallButton(icon: PhBold.trash, label: 'حذف', tone: ButtonTone.danger, onTap: _busy ? null : () => _delete(o)),
        ],
      ),
    ],
  );
}

/// Its two colours, side by side.
class _Swatch extends StatelessWidget {
  const _Swatch(this.ground, this.accent);

  final Color ground, accent;

  @override
  Widget build(BuildContext context) => Container(
    width: 44,
    height: 44,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(13),
      border: Border.all(color: context.colors.line),
      gradient: LinearGradient(begin: Alignment.topRight, end: Alignment.bottomLeft, colors: [ground, ground, accent, accent], stops: const [0, .5, .5, 1]),
    ),
  );
}

/// An opening screen: a new one, or [opening] changed. True when saved.
class OpeningEditor extends StatefulWidget {
  const OpeningEditor({super.key, this.opening});

  final AdminOpening? opening;

  @override
  State<OpeningEditor> createState() => _OpeningEditorState();
}

class _OpeningEditorState extends State<OpeningEditor> {
  late final _was = widget.opening?.look;
  late var _scene = _was?.scene ?? OpeningScene.kick;
  late var _effect = _was?.effect ?? OpeningEffect.none;
  late var _ground = _was?.background ?? OpeningLook.night, _accent = _was?.accent ?? OpeningLook.lime;
  late var _sound = _was?.sound ?? true, _greet = _was?.greet ?? true, _active = widget.opening?.active ?? true;
  late var _seconds = _was?.seconds ?? 3.0;
  late DateTime? _from = _was?.starts == null ? null : openingDay(_was!.starts!);
  late DateTime? _to = _was?.ends == null ? null : openingDay(_was!.ends!, end: true);
  late final _name = TextEditingController(text: widget.opening?.name);
  late final _title = TextEditingController(text: _was?.title ?? OpeningLook.defaultTitle);
  late final _line = TextEditingController(text: _was?.line ?? OpeningLook.defaultLine);

  /// Its file: one picked now, or the one saved ([_media]).
  OpeningFile? _file;
  late String? _media = _was?.media;
  bool _busy = false;

  bool get _own => _scene == OpeningScene.file;
  bool get _none => _scene == OpeningScene.none;

  /// The saved file where it fits: a video can't stand in the logo's place.
  String? get _kept => _none || (!_own && (_media?.endsWith('.mp4') ?? false)) ? null : _media;
  OpeningFile? get _picked => _none || (!_own && _file?.ext == 'mp4') ? null : _file;

  @override
  void dispose() {
    for (final c in [_name, _title, _line]) {
      c.dispose();
    }
    super.dispose();
  }

  OpeningLook _look() => OpeningLook(
    scene: _scene,
    title: _title.text.trim(),
    line: _line.text.trim(),
    background: _ground,
    accent: _accent,
    effect: _effect,
    sound: _sound,
    greet: _greet,
    media: _picked == null ? _kept : 'picked.${_picked!.ext}',
    seconds: _seconds,
  );

  void _use((String, OpeningLook) preset) {
    final (name, look) = preset;
    setState(() {
      _name.text = name;
      _title.text = look.title;
      _line.text = look.line;
      _scene = look.scene;
      _effect = look.effect;
      _ground = look.background;
      _accent = look.accent;
    });
  }

  Future<void> _pick() async {
    var video = false;
    if (_own) {
      final chosen = await showGlassOptions(
        context,
        title: 'ملف الشاشة',
        options: const [
          GlassAction('فيديو قصير', icon: PhBold.play),
          GlassAction('صورة أو GIF', icon: PhBold.image),
        ],
      );
      if (chosen == null || !mounted) return;
      video = chosen == 0;
    }
    setState(() => _busy = true);
    final picked = video ? await pickOpeningVideo() : await pickOpeningPicture(context, ratio: _own ? 9 / 16 : 1);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (picked.file != null) _file = picked.file;
    });
    if (picked.error != null) showToast(context, errorText(picked.error), tone: Tone.danger);
  }

  Future<void> _day({required bool end}) async {
    final now = DateTime.now();
    final first = DateTime(now.year - 1), last = DateTime(now.year + 5, 12, 31);
    final at = (end ? _to ?? _from : _from) ?? now;
    final day = await showDatePicker(context: context, initialDate: at.isBefore(first) || at.isAfter(last) ? now : at, firstDate: first, lastDate: last);
    if (day != null && mounted) setState(() => end ? _to = day : _from = day);
  }

  Future<void> _play() async {
    setState(() => _busy = true);
    var path = _picked?.path;
    try {
      path ??= await _fetch(_kept);
    } catch (_) {}
    if (!mounted) return;
    setState(() => _busy = false);
    if (_own && path == null) {
      showToast(context, errorText(_kept == null ? 'opening_file_required' : 'network'), tone: Tone.danger);
      return;
    }
    await playOpening(context, _look(), file: path);
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    final name = _name.text.trim(), file = _picked;
    final starts = _from == null ? null : openingDayStart(_from!), ends = _to == null ? null : openingDayStart(_to!, end: true);
    final wrong = name.isEmpty
        ? 'اكتب اسمًا للشاشة.'
        : _own && file == null && _kept == null
        ? errorText('opening_file_required')
        : starts != null && ends != null && !starts.isBefore(ends)
        ? errorText('invalid_dates')
        : null;
    if (wrong != null) {
      showToast(context, wrong, tone: Tone.danger);
      return;
    }
    setState(() => _busy = true);
    final files = _db.storage.from(_bucket);
    String? path, failed;
    try {
      if (file != null) {
        path = '${DateTime.now().millisecondsSinceEpoch}-${file.bytes.length}.${file.ext}';
        await files.uploadBinary(
          path,
          file.bytes,
          fileOptions: FileOptions(contentType: file.type, cacheControl: '31536000'),
        );
      }
      final Object? saved;
      try {
        saved = await _db.rpc(
          'admin_save_opening',
          params: {
            'p_id': _was?.id,
            'p_name': name,
            'p_scene': _scene.name,
            'p_title': _title.text.trim(),
            'p_line': _line.text.trim(),
            'p_background': OpeningLook.hexOf(_ground),
            'p_accent': OpeningLook.hexOf(_accent),
            'p_effect': _effect.name,
            'p_sound': _sound,
            'p_greet': _greet,
            'p_media_path': path ?? _kept,
            'p_seconds': _seconds,
            'p_starts_at': starts?.toIso8601String(),
            'p_ends_at': ends?.toIso8601String(),
            'p_is_active': _active,
          },
        );
      } catch (_) {
        if (path != null) await files.remove([path]);
        rethrow;
      }
      // The file it no longer uses. Saved all the same if this fails.
      final old = saved is Map ? saved['removed'] : null;
      if (old is String) unawaited(files.remove([old]).then<void>((_) {}, onError: (_) {}));
      unawaited(Opening.refresh(now: true));
    } on StorageException {
      failed = 'upload_failed';
    } catch (e) {
      failed = dbCode(e);
    }
    if (!mounted) return;
    if (failed == null) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _busy = false);
      showToast(context, errorText(failed), tone: Tone.danger);
    }
  }

  @override
  Widget build(BuildContext context) {
    final has = _picked != null || _kept != null;
    return FormPage(
      title: widget.opening == null ? 'شاشة جديدة' : 'تعديل الشاشة',
      children: [
        if (widget.opening == null) ...[
          const FieldLabel('ابدأ من جاهزة'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [for (final p in openingPresets) SmallButton(icon: PhBold.plus, label: p.$1, onTap: () => _use(p))],
          ),
        ],
        Field(label: 'اسمها عندك', hint: 'لك وحدك، ما يظهر في التطبيق.', controller: _name, maxLength: 60, required: true),
        const FieldLabel('الحركة'),
        Choice(options: _scenes, selected: {_scene}, onChanged: (s) => setState(() => _scene = s.first)),
        if (!_none) ...[
          FieldLabel(_own ? 'الفيديو أو الصورة المتحركة' : 'صورة مكان الشعار (اختياري)'),
          T(_own ? 'حتى 4 ميغابايت، والأفضل بالطول. الفيديو يشتغل بدون صوته.' : 'PNG بخلفية شفافة أو GIF متحركة، حتى 4 ميغابايت.', muted: true, size: 13),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              SmallButton(icon: PhBold.image, label: has ? 'تغيير الملف' : 'اختيار ملف', busy: _busy, onTap: _busy ? null : _pick),
              if (has)
                SmallButton(
                  icon: PhBold.trash,
                  label: 'بلا ملف',
                  tone: ButtonTone.danger,
                  onTap: _busy
                      ? null
                      : () => setState(() {
                          _file = null;
                          _media = null;
                        }),
                ),
            ],
          ),
        ],
        if (_own)
          Select<double>(
            label: 'كم ثانية تبقى',
            hint: 'الفيديو الأقصر ينتهي وحده.',
            options: [for (var s = 2; s <= 12; s++) (s / 2, '${s.isEven ? s ~/ 2 : s / 2} ثانية')],
            value: _seconds,
            onChanged: (v) => setState(() => _seconds = v),
          ),
        if (!_own && !_none) ...[
          Field(label: 'الاسم الكبير', controller: _title, maxLength: 40),
          Field(label: 'السطر تحته', hint: 'ما بعد الفاصلة ينزل لسطر ثانٍ بلون الحركة.', controller: _line, maxLength: 90),
          const FieldLabel('أجواء المناسبة'),
          Choice(options: _effects, selected: {_effect}, onChanged: (e) => setState(() => _effect = e.first)),
        ],
        if (!_none) _Colours(label: 'لون الخلفية', value: _ground, options: _grounds, onChanged: (c) => setState(() => _ground = c)),
        if (!_own && !_none) ...[
          _Colours(label: 'لون الحركة', value: _accent, options: _accents, onChanged: (c) => setState(() => _accent = c)),
          Panel(
            gap: 0,
            children: [
              SwitchRow(label: 'صوت الضربة واهتزاز خفيف', sub: 'يسكت إذا الموبايل على الصامت.', value: _sound, onChanged: (v) => setState(() => _sound = v)),
              SwitchRow(
                label: 'تحية باسم العضو',
                sub: 'أو موعد مباراته إذا عنده مباراة اليوم.',
                value: _greet,
                divider: true,
                onChanged: (v) => setState(() => _greet = v),
              ),
            ],
          ),
        ],
        const FieldLabel('متى تظهر'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            SmallButton(icon: PhBold.calendar, label: _from == null ? 'من يوم…' : 'من ${openingDayText(_from!)}', onTap: () => _day(end: false)),
            SmallButton(icon: PhBold.calendar, label: _to == null ? 'إلى يوم…' : 'إلى ${openingDayText(_to!)}', onTap: () => _day(end: true)),
            if (_from != null || _to != null)
              SmallButton(
                icon: PhBold.x,
                label: 'دائمًا',
                onTap: () => setState(() {
                  _from = null;
                  _to = null;
                }),
              ),
          ],
        ),
        T('بلا تاريخ تبقى دائمًا. المؤقتة تغلب الدائمة، وبعد آخر يوم ترجع الدائمة وحدها. بتوقيت بغداد.', muted: true, size: 13),
        SwitchRow(label: 'مفعّلة', value: _active, onChanged: (v) => setState(() => _active = v)),
        if (!_none) WideButton(icon: PhBold.play, label: 'شغّلها هسه', onTap: () => _busy ? null : _play()),
        PrimaryButton(label: 'حفظ', busy: _busy, onPressed: _busy ? null : _save),
      ],
    );
  }
}

const _grounds = [OpeningLook.night, Color(0xFF0B1B3A), Color(0xFF14123A), Color(0xFF3A0D16), Color(0xFF0D3B22), Color(0xFFFFFFFF), Color(0xFFBAFF1B)];
const _accents = [OpeningLook.lime, Color(0xFFFFC83D), Color(0xFF22B35A), Color(0xFFE23B3B), Color(0xFF36B8FF), Color(0xFFFF7A2F), Color(0xFFFFFFFF)];

/// A row of colours to pick from, and any other by its code.
class _Colours extends StatelessWidget {
  const _Colours({required this.label, required this.value, required this.options, required this.onChanged});

  final String label;
  final Color value;
  final List<Color> options;
  final ValueChanged<Color> onChanged;

  Future<void> _other(BuildContext context) async {
    final text = await askInAlert(
      context,
      title: label,
      message: 'اكتب رمز اللون، مثل #1E90FF',
      placeholder: '#1E90FF',
      saveLabel: 'استخدام',
      maxLength: 7,
      initial: OpeningLook.hexOf(value),
    );
    if (text == null || !context.mounted) return;
    final c = OpeningLook.colorOf(text.startsWith('#') ? text : '#$text');
    c == null ? showToast(context, errorText('invalid_colour'), tone: Tone.danger) : onChanged(c);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final all = [...options, if (!options.contains(value)) value];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FieldLabel(label),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final o in all)
              Semantics(
                button: true,
                selected: o == value,
                label: '$label ${OpeningLook.hexOf(o)}',
                child: Tap(
                  onTap: () => onChanged(o),
                  child: Container(
                    width: 42,
                    height: 42,
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: o == value ? c.accent : c.line, width: o == value ? 3 : 1),
                    ),
                    child: DecoratedBox(
                      decoration: BoxDecoration(shape: BoxShape.circle, color: o),
                    ),
                  ),
                ),
              ),
            SmallButton(icon: PhBold.pencilSimple, label: 'لون آخر', onTap: () => _other(context)),
          ],
        ),
      ],
    );
  }
}
