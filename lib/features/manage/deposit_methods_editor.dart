import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors.dart';
import '../../core/theme.dart';
import '../../core/upload.dart';
import '../../data/deposit.dart';
import '../../data/repository.dart' show dbCode, publicUrl;
import '../../ui/bits.dart';
import '../../ui/form.dart';

import 'package:supabase_flutter/supabase_flutter.dart' show StorageException;

import '../../ui/icons.dart';
import '../../ui/kit.dart';

/// For the venue's owners and managers: the card to receive deposits on (its
/// number and holder) and the Zain Cash wallet (its number and QR picture).
/// Whoever books sees them on the deposit page and copies them with a tap.
/// Hidden where the database doesn't have them yet.
class DepositMethodsEditor extends StatefulWidget {
  const DepositMethodsEditor({super.key, required this.venueId, required this.say});

  final String venueId;
  final void Function(Tone, String) say;

  @override
  State<DepositMethodsEditor> createState() => _DepositMethodsEditorState();
}

class _DepositMethodsEditorState extends State<DepositMethodsEditor> {
  final _card = TextEditingController(), _holder = TextEditingController(), _zain = TextEditingController();
  DepositMethods? _saved;
  bool _loaded = false, _busy = false;
  String? _qr;
  XFile? _newQr;

  @override
  void initState() {
    super.initState();
    loadDepositMethods(widget.venueId).then((m) {
      if (!mounted) return;
      setState(() {
        _loaded = true;
        _saved = m;
        _card.text = m?.card ?? '';
        _holder.text = m?.holder ?? '';
        _zain.text = m?.zainCash ?? '';
        _qr = m?.qrPath;
      });
    });
  }

  @override
  void dispose() {
    _card.dispose();
    _holder.dispose();
    _zain.dispose();
    super.dispose();
  }

  Future<void> _pickQr() async {
    final file = await pickPicture(ImageSource.gallery, max: 1200);
    if (file != null && mounted) setState(() => _newQr = file);
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    try {
      var qr = _qr;
      if (_newQr != null) qr = await uploadDepositQr(widget.venueId, _newQr!);
      await saveDepositMethods(widget.venueId, card: _card.text, holder: _holder.text, zainCash: _zain.text, qrPath: qr);
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      setState(() {
        _qr = qr;
        _newQr = null;
        _busy = false;
      });
      widget.say(Tone.success, 'حُفظت طرق استلام العربون.');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      widget.say(Tone.danger, errorText(e is StorageException ? 'upload_failed' : dbCode(e)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (!_loaded) return const Skeleton(height: 120, radius: 22);
    if (_saved == null) return const SizedBox.shrink();
    final digits = [FilteringTextInputFormatter.digitsOnly];
    final qrUrl = publicUrl('venue-deposit-qr', _qr);
    return Panel(
      children: [
        const T('طرق استلام العربون', weight: FontWeight.w800, size: 16),
        T('تظهر لمن يحجز مع زر نسخ، ثم يرفع صورة الوصل وتصلك لتتحقق منها.', muted: true, size: 13),
        Field(label: 'رقم البطاقة (ماستركارد / كي كارد)', controller: _card, keyboardType: TextInputType.number, formatters: digits, maxLength: 24),
        Field(label: 'اسم صاحب البطاقة', controller: _holder, maxLength: 80),
        Field(label: 'رقم زين كاش', controller: _zain, keyboardType: TextInputType.phone, formatters: digits, maxLength: 15),
        const T('باركود زين كاش (QR)', weight: FontWeight.w700, size: 14),
        Row(
          children: [
            Container(
              width: 92,
              height: 92,
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: c.line),
              ),
              child: _newQr != null
                  ? FutureBuilder(
                      future: _newQr!.readAsBytes(),
                      builder: (context, s) => s.hasData ? Image.memory(s.data!, fit: BoxFit.contain) : const SizedBox(),
                    )
                  : qrUrl != null
                  ? CachedNetworkImage(imageUrl: qrUrl, fit: BoxFit.contain, memCacheWidth: 240)
                  : Icon(PhRegular.qrCode, size: 36, color: c.faint),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  SmallButton(icon: PhBold.plus, label: _qr == null && _newQr == null ? 'رفع الباركود' : 'تغيير الباركود', onTap: _pickQr),
                  if (_qr != null || _newQr != null)
                    SmallButton(
                      icon: PhBold.x,
                      label: 'إزالة',
                      tone: ButtonTone.danger,
                      onTap: () => setState(() {
                        _qr = null;
                        _newQr = null;
                      }),
                    ),
                ],
              ),
            ),
          ],
        ),
        PrimaryButton(label: 'حفظ طرق الاستلام', busy: _busy, onPressed: _save),
      ],
    );
  }
}
