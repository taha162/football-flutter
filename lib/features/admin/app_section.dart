import 'dart:async';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/app_update.dart' show buildOfVersion, storeLink, versionOfBuild;
import '../../core/errors.dart';
import '../../core/format.dart' show formatListTime;
import '../../core/upload.dart';
import '../../data/models.dart';
import '../../data/repository.dart' show dbCode, publicUrl;
import '../../ui/toast.dart';
import '../../ui/bits.dart';
import '../../ui/form.dart';
import '../../ui/glass.dart';
import '../../ui/icons.dart';
import '../../ui/image_editor.dart';
import '../../ui/kit.dart';
import 'opening_section.dart';
import 'season_section.dart';

SupabaseClient get _db => Supabase.instance.client;

/// The admins' section for what the app shows (the site's /admin/app, …0058,
/// …0062, …0065, …0067): the opening screen, an occasion's look, a notification to everyone, the home banners (2:1, up to ten:
/// add, link, show or hide, order, delete) and the new-version notice. The
/// database checks the admin role on every call; storage lets only admins
/// write the pictures.
class AdminAppSection extends StatefulWidget {
  const AdminAppSection({super.key, required this.say});

  final void Function(Tone, String) say;

  @override
  State<AdminAppSection> createState() => _AdminAppSectionState();
}

class _AdminAppSectionState extends State<AdminAppSection> {
  List<({HomeBanner banner, bool active})>? _banners;
  bool _missing = false, _busy = false;
  final _link = TextEditingController();
  final _build = TextEditingController(), _title = TextEditingController(), _body = TextEditingController();
  final _android = TextEditingController(), _ios = TextEditingController();
  bool _updateActive = false;

  // A notification to everyone (…0062): its title, text, picture and link, and the last ones sent.
  final _bTitle = TextEditingController(), _bBody = TextEditingController(), _bLink = TextEditingController();
  Uint8List? _bPicture;
  List<Map<String, dynamic>>? _sent;
  bool _sentMissing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_link, _build, _title, _body, _android, _ios, _bTitle, _bBody, _bLink]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    unawaited(_loadSent());
    try {
      final rows = await _db.from('home_banners').select('id, image_path, link, is_active').order('position').order('created_at');
      final update = await _db.from('platform_settings').select('value').eq('key', 'app.update').maybeSingle();
      final v = update?['value'];
      if (!mounted) return;
      setState(() {
        _missing = false;
        _banners = [for (final r in rows) (banner: HomeBanner.fromJson(r), active: r['is_active'] == true)];
        if (v is Map) {
          _updateActive = v['active'] == true;
          final b = (v['build'] as num?)?.toInt() ?? 0;
          _build.text = versionOfBuild(b) ?? (b == 0 ? '' : '$b');
          _title.text = '${v['title'] ?? ''}';
          _body.text = '${v['body'] ?? ''}';
          _android.text = storeLink(TargetPlatform.android, v['android_url']);
          _ios.text = storeLink(TargetPlatform.iOS, v['ios_url']);
        }
      });
    } catch (_) {
      if (mounted) setState(() => _missing = true);
    }
  }

  Future<void> _loadSent() async {
    try {
      final rows = await _db.from('broadcasts').select('id, title, body, image_path, recipients, created_at').order('created_at', ascending: false).limit(5);
      if (!mounted) return;
      setState(() {
        _sent = List<Map<String, dynamic>>.from(rows);
        _sentMissing = false;
      });
    } catch (_) {
      // Before …0062 the table is missing.
      if (mounted) setState(() => _sentMissing = true);
    }
  }

  /// The notification's picture: from the phone, cropped to 2:1.
  Future<void> _pickBroadcastPicture() async {
    final picked = await pickPicture(ImageSource.gallery, max: 2400);
    if (picked == null || !mounted) return;
    final cropped = await editPicture(context, picked, ratio: 2, action: 'استخدام الصورة');
    if (cropped == null || !mounted) return;
    final bytes = await cropped.readAsBytes();
    if (mounted) setState(() => _bPicture = bytes);
  }

  /// To every active member, once the admin confirms: it can't be taken back.
  Future<void> _sendBroadcast() async {
    FocusScope.of(context).unfocus();
    final title = _bTitle.text.trim(), body = _bBody.text.trim(), link = _bLink.text.trim();
    if (title.isEmpty || body.isEmpty) {
      showToast(context, 'اكتب العنوان والنص.', tone: Tone.danger);
      return;
    }
    final ok = await confirmDialog(
      context,
      title: 'إرسال إلى كل الأعضاء؟',
      body: 'يصل الإشعار إلى كل الأعضاء في الجرس وعلى هواتفهم، ولا يمكن سحبه بعد الإرسال.',
      confirm: 'إرسال',
    );
    if (!ok || !mounted) return;
    final picture = _bPicture;
    var count = 0;
    await _do(() async {
      String? path;
      if (picture != null) {
        path = '${DateTime.now().millisecondsSinceEpoch}-${picture.length}.jpg';
        await _db.storage
            .from('broadcasts')
            .uploadBinary(
              path,
              picture,
              fileOptions: const FileOptions(contentType: 'image/jpeg', cacheControl: '31536000'),
            );
      }
      try {
        final sent = await _db.rpc(
          'admin_send_broadcast',
          params: {'p_title': title, 'p_body': body, 'p_image_path': ?path, if (link.isNotEmpty) 'p_link': link},
        );
        count = (sent as num?)?.toInt() ?? 0;
      } catch (_) {
        if (path != null) await _db.storage.from('broadcasts').remove([path]);
        rethrow;
      }
      _bTitle.clear();
      _bBody.clear();
      _bLink.clear();
      if (mounted) setState(() => _bPicture = null);
    }, 'أُرسل الإشعار.');
    if (count > 0 && mounted) showToast(context, 'وصل الإشعار إلى $count عضو.', tone: Tone.success);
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

  /// A picture from the phone, cropped to 2:1, then its link.
  Future<void> _add() async {
    final picked = await pickPicture(ImageSource.gallery, max: 2400);
    if (picked == null || !mounted) return;
    final cropped = await editPicture(context, picked, ratio: 2, action: 'استخدام الصورة');
    if (cropped == null || !mounted) return;
    final link = _link.text.trim();
    await _do(() async {
      final bytes = await cropped.readAsBytes();
      final path = '${DateTime.now().millisecondsSinceEpoch}-${bytes.length}.jpg';
      await _db.storage
          .from('home-banners')
          .uploadBinary(
            path,
            bytes,
            fileOptions: const FileOptions(contentType: 'image/jpeg', cacheControl: '31536000'),
          );
      try {
        await _db.rpc('admin_add_home_banner', params: {'p_image_path': path, if (link.isNotEmpty) 'p_link': link});
      } catch (_) {
        await _db.storage.from('home-banners').remove([path]);
        rethrow;
      }
      _link.clear();
    }, 'أُضيف الإعلان.');
  }

  Future<void> _edit(HomeBanner b, bool active) async {
    final field = TextEditingController(text: b.link ?? '');
    final chosen = await showGlassAlert(
      context,
      title: 'رابط الإعلان',
      message: 'صفحة من التطبيق مثل /venues/… أو عنوان يبدأ بـ https://، أو اتركه فارغًا.',
      field: field,
      placeholder: '/venues/… · https://…',
      actions: const [GlassAction('إلغاء'), GlassAction('حفظ')],
    );
    if (chosen != 1) return;
    await _do(() => _db.rpc('admin_update_home_banner', params: {'p_id': b.id, 'p_link': field.text.trim(), 'p_is_active': active}), 'حُفظ الإعلان.');
  }

  Future<void> _move(int at, int dir) async {
    final list = [for (final x in _banners!) x.banner.id];
    final to = at + dir;
    if (to < 0 || to >= list.length) return;
    final id = list.removeAt(at);
    list.insert(to, id);
    await _do(() => _db.rpc('admin_order_home_banners', params: {'p_ids': list}), 'حُفظ الترتيب.');
  }

  Future<void> _delete(HomeBanner b) async {
    final ok = await confirmDialog(context, title: 'حذف هذا الإعلان؟', confirm: 'حذف', destructive: true);
    if (!ok) return;
    await _do(() async {
      final path = await _db.rpc('admin_delete_home_banner', params: {'p_id': b.id});
      if (path is String) await _db.storage.from('home-banners').remove([path]);
    }, 'حُذف الإعلان.');
  }

  Future<void> _saveUpdate() async {
    FocusScope.of(context).unfocus();
    if (_updateActive && buildOfVersion(_build.text) == null) {
      showToast(context, 'اكتب الإصدار الجديد هكذا: 1.0.1', tone: Tone.danger);
      return;
    }
    await _do(
      () => _db.rpc(
        'admin_set_app_update',
        params: {
          'p_active': _updateActive,
          'p_build': buildOfVersion(_build.text) ?? int.tryParse(_build.text.trim()) ?? 0,
          'p_title': _title.text.trim(),
          'p_body': _body.text.trim(),
          'p_android_url': _android.text.trim(),
          'p_ios_url': _ios.text.trim(),
        },
      ),
      'حُفظت نافذة التحديث.',
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_missing) return const Notice('شغّل تحديث قاعدة البيانات 0058 لتظهر هذه الإعدادات.', tone: Tone.info);
    final list = _banners;
    if (list == null) return const Skeleton(height: 220, radius: 22);
    final sent = _sent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AdminOpenings(say: widget.say),

        AdminSeasons(say: widget.say),
        const SizedBox(height: 22),
        Section(
          title: 'إشعار للجميع',
          children: [
            if (_sentMissing)
              const Notice('شغّل تحديث قاعدة البيانات 0062 لإرسال إشعار للجميع.', tone: Tone.info)
            else ...[
              T('يصل إلى كل الأعضاء في الجرس وعلى هواتفهم، بعنوانك ونصك وصورتك.', muted: true, size: 13),
              Panel(
                children: [
                  Field(label: 'العنوان', controller: _bTitle, maxLength: 80),
                  Field(label: 'النص', controller: _bBody, lines: 4, maxLength: 500, keyboardType: TextInputType.multiline),
                  Field(label: 'رابط عند الضغط (اختياري)', controller: _bLink, ltr: true, placeholder: '/tournaments · https://…'),
                  if (_bPicture != null)
                    ClipRSuperellipse(
                      borderRadius: BorderRadius.circular(16),
                      child: AspectRatio(aspectRatio: 2, child: Image.memory(_bPicture!, fit: BoxFit.cover)),
                    ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      SmallButton(icon: PhBold.image, label: _bPicture == null ? 'إضافة صورة' : 'تغيير الصورة', onTap: _busy ? null : _pickBroadcastPicture),
                      if (_bPicture != null)
                        SmallButton(
                          icon: PhBold.trash,
                          label: 'بلا صورة',
                          tone: ButtonTone.danger,
                          onTap: _busy ? null : () => setState(() => _bPicture = null),
                        ),
                    ],
                  ),
                  PrimaryButton(label: 'إرسال الإشعار', busy: _busy, onPressed: _busy ? null : _sendBroadcast),
                ],
              ),
              if (sent != null && sent.isNotEmpty)
                Panel(
                  children: [
                    T('آخر ما أُرسل', weight: FontWeight.w700),
                    for (final b in sent)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          T('${b['title']}', weight: FontWeight.w600, maxLines: 1),
                          T('${b['body']}', muted: true, size: 13, maxLines: 2),
                          T('${formatListTime('${b['created_at']}')} · وصل إلى ${b['recipients']} عضو', size: 12, muted: true),
                        ],
                      ),
                  ],
                ),
            ],
          ],
        ),
        const SizedBox(height: 22),
        Section(
          title: 'إعلانات الصفحة الرئيسية',
          children: [
            T('صور بمقاس 1200×600 (2:1)، حتى 10 صور. تتقلّب وحدها ويمكن تقليبها باليد.', muted: true, size: 13),
            for (var i = 0; i < list.length; i++)
              Panel(
                children: [
                  ClipRSuperellipse(
                    borderRadius: BorderRadius.circular(16),
                    child: AspectRatio(
                      aspectRatio: 2,
                      child: CachedNetworkImage(imageUrl: publicUrl('home-banners', list[i].banner.imagePath) ?? '', fit: BoxFit.cover),
                    ),
                  ),
                  T((list[i].banner.link ?? '').isEmpty ? 'بلا رابط' : list[i].banner.link!, size: 13, muted: (list[i].banner.link ?? '').isEmpty, maxLines: 1),
                  SwitchRow(
                    label: 'يظهر في التطبيق',
                    value: list[i].active,
                    onChanged: _busy
                        ? (_) {}
                        : (v) => _do(
                            () =>
                                _db.rpc('admin_update_home_banner', params: {'p_id': list[i].banner.id, 'p_link': list[i].banner.link ?? '', 'p_is_active': v}),
                            'حُفظ الإعلان.',
                          ),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      SmallButton(icon: PhBold.pencilSimple, label: 'الرابط', onTap: _busy ? null : () => _edit(list[i].banner, list[i].active)),
                      if (i > 0) SmallButton(icon: PhBold.caretRight, label: 'قبله', onTap: _busy ? null : () => _move(i, -1)),
                      if (i < list.length - 1) SmallButton(icon: PhBold.caretLeft, label: 'بعده', onTap: _busy ? null : () => _move(i, 1)),
                      SmallButton(icon: PhBold.trash, label: 'حذف', tone: ButtonTone.danger, onTap: _busy ? null : () => _delete(list[i].banner)),
                    ],
                  ),
                ],
              ),
            if (list.length < 10)
              Panel(
                children: [
                  Field(label: 'رابط الإعلان الجديد (اختياري)', controller: _link, ltr: true, placeholder: '/venues/… · https://…'),
                  PrimaryButton(label: 'اختيار صورة وإضافتها', busy: _busy, onPressed: _busy ? null : _add),
                ],
              )
            else
              T('وصلت إلى 10 إعلانات: احذف واحدًا لإضافة غيره.', muted: true, size: 13),
          ],
        ),
        const SizedBox(height: 22),
        Section(
          title: 'نافذة التحديث',
          children: [
            Panel(
              children: [
                T('تظهر عند فتح التطبيق لمن إصداره أقل من الإصدار أدناه. زر ذكّرني لاحقًا يخفيها حتى اليوم التالي.', muted: true, size: 13),
                SwitchRow(label: 'تفعيل نافذة التحديث', value: _updateActive, onChanged: (v) => setState(() => _updateActive = v)),
                Field(
                  label: 'الإصدار الجديد',
                  controller: _build,
                  ltr: true,
                  placeholder: '1.0.1',
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                ),
                Field(label: 'العنوان', controller: _title, maxLength: 80),
                Field(label: 'ما الجديد', controller: _body, lines: 4, maxLength: 600, keyboardType: TextInputType.multiline),
                Field(label: 'رابط التحديث للأندرويد', controller: _android, ltr: true, keyboardType: TextInputType.url, placeholder: 'https://…'),
                Field(label: 'رابط التحديث للآيفون', controller: _ios, ltr: true, keyboardType: TextInputType.url, placeholder: 'https://…'),
                PrimaryButton(label: 'حفظ', busy: _busy, onPressed: _busy ? null : _saveUpdate),
              ],
            ),
          ],
        ),
      ],
    );
  }
}
