import 'dart:async';

import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show StorageException;

import '../../core/site_api.dart';
import '../../ui/design_system/swipe_to_confirm.dart';
import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../core/upload.dart';
import '../../data/deposit.dart';
import '../../data/repository.dart';
import '../../ui/form.dart';
import '../../ui/glass.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';

/// What the payment page needs to know about the booking.
class DepositBooking {
  const DepositBooking({
    required this.id,
    required this.venueId,
    required this.venueName,
    required this.price,
    required this.deposit,
    required this.currency,
    this.sendBy,
    this.instructions,
    this.create,
    this.cancelHours,
  });

  /// Empty until [create] makes the booking (a new one, paid on this page).
  final String id, venueId, venueName, currency;
  final num price, deposit;
  final String? sendBy, instructions;

  /// A booking not made yet: made only once the receipt is in and the
  /// payment confirmed, so the venue never sees an unpaid one. Its id.
  final Future<String> Function()? create;

  /// How long before the start it can still be cancelled (the deposit isn't returned).
  final int? cancelHours;
}

/// Opens the deposit page; true when the deposit was sent.
Future<bool?> openDepositPayment(BuildContext context, DepositBooking booking) =>
    Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => DepositPaymentScreen(booking: booking)));

const _tabular = [FontFeature.tabularFigures()];

/// Paying a booking's deposit the way transfers work in Iraq: what is owed,
/// the venue's card or Zain Cash wallet to send it to (copied with a tap),
/// then a screenshot of the receipt. Venues that haven't set a card or a
/// wallet yet show their written instructions and take a reference instead.
class DepositPaymentScreen extends StatefulWidget {
  const DepositPaymentScreen({super.key, required this.booking, this.methods});

  final DepositBooking booking;

  /// Known already (tests): not asked again.
  final DepositMethods? methods;

  @override
  State<DepositPaymentScreen> createState() => _DepositPaymentScreenState();
}

enum _Method { card, zainCash }

class _DepositPaymentScreenState extends State<DepositPaymentScreen> {
  DepositMethods? _methods;
  bool _loading = true, _busy = false;
  _Method? _method;
  XFile? _receipt;
  final _reference = TextEditingController();
  String? _error;

  DepositBooking get b => widget.booking;

  @override
  void initState() {
    super.initState();
    _reference.addListener(() => setState(() {}));
    (widget.methods != null ? Future.value(widget.methods) : loadDepositMethods(b.venueId)).then((m) {
      if (!mounted) return;
      setState(() {
        _methods = m;
        _loading = false;
        _method = m == null ? null : (m.hasCard ? _Method.card : (m.hasZainCash ? _Method.zainCash : null));
      });
    });
  }

  @override
  void dispose() {
    _reference.dispose();
    super.dispose();
  }

  bool get _withMethods => _methods?.any ?? false;
  bool get _ready => _withMethods ? _receipt != null : _reference.text.trim().isNotEmpty;

  Future<void> _pick() async {
    final source = await showGlassOptions(
      context,
      title: 'صورة الوصل',
      options: const [
        GlassAction('من الصور', icon: PhRegular.image),
        GlassAction('التقاط صورة', icon: PhBold.camera),
      ],
    );
    if (source == null || !mounted) return;
    final file = await pickPicture(source == 0 ? ImageSource.gallery : ImageSource.camera, max: 1800);
    if (file != null && mounted) setState(() => _receipt = file);
  }

  Future<void> _send() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    var id = b.id;
    var made = false;
    try {
      if (id.isEmpty) {
        id = await b.create!();
        made = true;
      }
      if (_withMethods) {
        await submitDeposit(id, _receipt!, reference: _reference.text);
      } else {
        await reportDeposit(id, _reference.text);
      }
      HapticFeedback.mediumImpact();
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      // Made here but the receipt didn't go: the booking is withdrawn, as if never made.
      if (made) unawaited(siteApi('/api/app/booking', {'op': 'cancel', 'booking_id': id}, withSession: true));
      if (mounted) {
        setState(() {
          _busy = false;
          _error = errorText(e is SiteFailure ? e.code : (e is StorageException ? 'upload_failed' : dbCode(e)));
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      appBar: AppBar(
        title: const Text('دفع العربون'),
        leading: IconButton(tooltip: 'رجوع', icon: const Icon(PhBold.caretRight), onPressed: () => Navigator.of(context).maybePop()),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator.adaptive())
          : ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.fromLTRB(18, 8, 18, 120 + bottom),
              children: [
                _Summary(booking: b),
                const SizedBox(height: 22),
                if (_withMethods) ...[
                  const T('طريقة الدفع', size: 17, weight: FontWeight.w800),
                  const SizedBox(height: 10),
                  if (_methods!.hasCard)
                    _MethodTile(
                      icon: PhRegular.creditCard,
                      title: 'ماستركارد',
                      sub: 'تحويل للحساب + الوصل',
                      selected: _method == _Method.card,
                      onTap: () => setState(() => _method = _Method.card),
                    ),
                  if (_methods!.hasZainCash)
                    _MethodTile(
                      icon: PhRegular.qrCode,
                      title: 'زين كاش',
                      sub: 'حوالة + صورة الوصل',
                      selected: _method == _Method.zainCash,
                      onTap: () => setState(() => _method = _Method.zainCash),
                    ),
                  const SizedBox(height: 12),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 260),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      child: switch (_method) {
                        _Method.card => _CardTransfer(key: const ValueKey('card'), methods: _methods!, amount: formatPrice(b.deposit, b.currency)),
                        _Method.zainCash => _ZainCashTransfer(key: const ValueKey('zain'), methods: _methods!, amount: formatPrice(b.deposit, b.currency)),
                        null => const SizedBox.shrink(),
                      },
                    ),
                  ),
                  const SizedBox(height: 14),
                  _ReceiptZone(file: _receipt, onPick: _pick),
                  const SizedBox(height: 12),
                  Field(label: 'رقم العملية (اختياري)', controller: _reference, maxLength: 120),
                ] else ...[
                  if ((b.instructions ?? '').trim().isNotEmpty) _InstructionsCard(text: b.instructions!.trim()),
                  const SizedBox(height: 12),
                  Field(label: 'رقم العملية أو الرقم الذي حوّلت منه', controller: _reference, maxLength: 120),
                ],
                if (_error != null) ...[const SizedBox(height: 10), Notice(_error!)],
                if (b.cancelHours != null) ...[
                  const SizedBox(height: 8),
                  T(st('booking.cancellationRuleDeposit', {'hours': b.cancelHours!}), muted: true, size: 12, align: TextAlign.center),
                ],
              ],
            ),
      bottomNavigationBar: _loading
          ? null
          // Slid to the end to confirm: a payment isn't a tap away.
          : _StickyBar(
              child: SwipeToConfirmSlider(label: 'اسحب لتأكيد الدفع', busy: _busy, onConfirm: _ready && !_busy ? _send : null),
            ),
    );
  }
}

/// The receipt: total, the deposit now, the rest at the venue.
class _Summary extends StatelessWidget {
  const _Summary({required this.booking});

  final DepositBooking booking;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final b = booking;
    final rest = (b.price - b.deposit) < 0 ? 0 : b.price - b.deposit;
    Widget line(String label, String value, {bool strong = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Expanded(
            child: T(label, muted: !strong, weight: strong ? FontWeight.w800 : FontWeight.w500, size: strong ? 16 : 14),
          ),
          Text(
            value,
            style: TextStyle(
              fontFamily: Fonts.text,
              fontFeatures: _tabular,
              fontWeight: strong ? FontWeight.w800 : FontWeight.w600,
              fontSize: strong ? 18 : 14,
              color: strong ? c.ink : c.muted,
            ),
          ),
        ],
      ),
    );
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: ShapeDecoration(
                  color: c.accent,
                  shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: Icon(PhFill.receipt, color: c.accentInk, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(child: T(b.venueName, weight: FontWeight.w800, size: 16, maxLines: 1)),
            ],
          ),
          const SizedBox(height: 8),
          line('إجمالي الحجز', formatPrice(b.price, b.currency)),
          Divider(height: 1, color: c.line),
          line('المتبقي عند الملعب', formatPrice(rest, b.currency)),
          Divider(height: 1, color: c.line),
          line('العربون المطلوب الآن', formatPrice(b.deposit, b.currency), strong: true),
          if (b.sendBy != null) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(PhRegular.clock, size: 15, color: c.warning),
                const SizedBox(width: 6),
                Expanded(
                  child: T('أرسله قبل ${formatDateTime(b.sendBy!)}', size: 13, color: c.warning, weight: FontWeight.w600),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _MethodTile extends StatelessWidget {
  const _MethodTile({required this.icon, required this.title, required this.sub, required this.selected, required this.onTap});

  final IconData icon;
  final String title, sub;
  final bool selected;
  final VoidCallback onTap;

  /// The tile's surface: Liquid Glass on iPhone (lime-tinted when chosen),
  /// a plain card elsewhere; a crisp border marks the chosen one.
  Widget _tile(BuildContext context, Widget child) {
    final c = context.colors;
    final border = Border.all(color: selected ? (c.dark ? c.accent : c.pitch) : c.line, width: selected ? 1.6 : 1);
    const pad = EdgeInsets.symmetric(horizontal: 16, vertical: 14);
    if (useGlass(context)) {
      return DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), border: selected ? border : null),
        child: LiquidGlass(
          radius: 20,
          tint: selected ? c.accent : null,
          tintStrength: c.dark ? 0.14 : 0.24,
          opacity: c.dark ? 0.62 : 0.92,
          child: Padding(padding: pad, child: child),
        ),
      );
    }
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      padding: pad,
      decoration: BoxDecoration(
        color: selected ? c.accent.withValues(alpha: c.dark ? 0.12 : 0.16) : c.surface,
        borderRadius: BorderRadius.circular(20),
        border: border,
      ),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        selected: selected,
        button: true,
        label: '$title، $sub',
        excludeSemantics: true,
        child: Tap(
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          depth: 0.98,
          child: _tile(
            context,
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: ShapeDecoration(
                    color: selected ? c.accent : c.surface2,
                    shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(13)),
                  ),
                  child: Icon(icon, size: 21, color: selected ? c.accentInk : c.ink),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      T(title, weight: FontWeight.w800, size: 15),
                      T(sub, muted: true, size: 12),
                    ],
                  ),
                ),
                AnimatedOpacity(
                  opacity: selected ? 1 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: Icon(PhFill.checkCircle, color: c.dark ? c.accent : c.pitch),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// «نسخ»: copies, then says «تم النسخ ✓» for a moment.
class _CopyPill extends StatefulWidget {
  const _CopyPill({required this.label, required this.value});

  final String label, value;

  @override
  State<_CopyPill> createState() => _CopyPillState();
}

class _CopyPillState extends State<_CopyPill> {
  bool _done = false;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Tap(
      label: widget.label,
      onTap: () async {
        await Clipboard.setData(ClipboardData(text: widget.value));
        HapticFeedback.lightImpact();
        if (!mounted) return;
        setState(() => _done = true);
        await Future<void>.delayed(const Duration(milliseconds: 1800));
        if (mounted) setState(() => _done = false);
      },
      child: LiquidGlass(
        radius: null,
        tint: _done ? c.accent : null,
        tintStrength: 0.9,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            child: Row(
              key: ValueKey(_done),
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(_done ? PhBold.check : PhRegular.copy, size: 16, color: _done ? c.accentInk : c.ink),
                const SizedBox(width: 6),
                T(_done ? 'تم النسخ' : widget.label, weight: FontWeight.w700, size: 13, color: _done ? c.accentInk : c.ink),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _groups(String digits, {int size = 4}) {
  final out = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && i % size == 0) out.write(' ');
    out.write(digits[i]);
  }
  return out.toString();
}

/// Transfer to the venue's card: the card itself, its number to copy.
class _CardTransfer extends StatelessWidget {
  const _CardTransfer({super.key, required this.methods, required this.amount});

  final DepositMethods methods;
  final String amount;

  @override
  Widget build(BuildContext context) {
    return _Card(
      child: Column(
        children: [
          T('حوّل $amount على حساب الماستركارد', weight: FontWeight.w800, size: 15, align: TextAlign.center),
          const SizedBox(height: 14),
          Directionality(
            textDirection: TextDirection.ltr,
            child: AspectRatio(
              aspectRatio: 1.68,
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF222B26), Color(0xFF141917), Color(0xFF1C2420)],
                  ),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.16), blurRadius: 22, offset: const Offset(0, 10), spreadRadius: -12)],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 38,
                          height: 28,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(6),
                            gradient: const LinearGradient(colors: [Color(0xFFD8C28A), Color(0xFFA88B4A)]),
                          ),
                        ),
                        const Spacer(),
                        SizedBox(
                          width: 44,
                          height: 28,
                          child: Stack(
                            children: [
                              Positioned(left: 0, child: _dot(const Color(0xFFEB001B))),
                              Positioned(right: 0, child: _dot(const Color(0xFFF79E1B).withValues(alpha: 0.9))),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const Spacer(),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        _groups(methods.card!),
                        style: const TextStyle(
                          fontFamily: Fonts.score,
                          fontFeatures: _tabular,
                          color: Colors.white,
                          fontSize: 26,
                          letterSpacing: 2,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    if ((methods.holder ?? '').isNotEmpty)
                      Directionality(
                        textDirection: TextDirection.rtl,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: T(methods.holder!, color: Colors.white70, size: 13, weight: FontWeight.w600, maxLines: 1),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          _CopyPill(label: 'نسخ رقم الحساب', value: methods.card!),
          const SizedBox(height: 10),
        ],
      ),
    );
  }

  static Widget _dot(Color color) => Container(
    width: 28,
    height: 28,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

/// Transfer by Zain Cash: the wallet's QR in a framed card, its number to copy.
class _ZainCashTransfer extends StatelessWidget {
  const _ZainCashTransfer({super.key, required this.methods, required this.amount});

  final DepositMethods methods;
  final String amount;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final qr = publicUrl('venue-deposit-qr', methods.qrPath);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return _Card(
      child: Column(
        children: [
          T('حوّل $amount على زين كاش', weight: FontWeight.w800, size: 15, align: TextAlign.center),
          if (qr != null) ...[
            const SizedBox(height: 4),
            const SizedBox(height: 14),
            Container(
              width: 214,
              height: 214,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: c.line),
              ),
              child: CustomPaint(
                foregroundPainter: _Brackets(color: c.dark ? c.accent : c.stadium),
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: CachedNetworkImage(
                    imageUrl: qr,
                    fit: BoxFit.contain,
                    memCacheWidth: (190 * dpr).round(),
                    errorWidget: (_, _, _) => Icon(PhRegular.image, color: c.faint),
                  ),
                ),
              ),
            ),
          ],
          if ((methods.zainCash ?? '').isNotEmpty) ...[
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: Text(
                      methods.zainCash!,
                      style: TextStyle(
                        fontFamily: Fonts.score,
                        fontFeatures: _tabular,
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.5,
                        color: c.ink,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                _CopyPill(label: 'نسخ الرقم', value: methods.zainCash!),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Four corner brackets around the QR code.
class _Brackets extends CustomPainter {
  const _Brackets({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const l = 22.0, r = 8.0;
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    void corner(double x, double y, double dx, double dy) {
      canvas.drawPath(
        Path()
          ..moveTo(x, y + dy * l)
          ..lineTo(x, y + dy * r)
          ..quadraticBezierTo(x, y, x + dx * r, y)
          ..lineTo(x + dx * l, y),
        p,
      );
    }

    corner(0, 0, 1, 1);
    corner(size.width, 0, -1, 1);
    corner(0, size.height, 1, -1);
    corner(size.width, size.height, -1, -1);
  }

  @override
  bool shouldRepaint(_Brackets old) => old.color != color;
}

/// The written instructions (venues without a card or a wallet yet).
class _InstructionsCard extends StatelessWidget {
  const _InstructionsCard({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          T(st('bookings.howToPay'), weight: FontWeight.w800),
          const SizedBox(height: 6),
          SelectableText(
            text,
            style: TextStyle(fontFamily: Fonts.text, color: c.ink, height: 1.6),
          ),
        ],
      ),
    );
  }
}

/// «ارفع صورة الوصل»: a dashed drop zone, then the screenshot with «تغيير الصورة».
class _ReceiptZone extends StatelessWidget {
  const _ReceiptZone({required this.file, required this.onPick});

  final XFile? file;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final f = file;
    return Tap(
      label: f == null ? 'ارفع صورة الوصل' : 'تغيير الصورة',
      onTap: onPick,
      depth: 0.98,
      child: CustomPaint(
        painter: _Dashed(color: f == null ? (c.dark ? c.accent : c.pitch).withValues(alpha: 0.6) : c.line),
        child: f == null
            ? Padding(
                padding: const EdgeInsets.symmetric(vertical: 26, horizontal: 16),
                child: Column(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(color: c.accent.withValues(alpha: 0.18), shape: BoxShape.circle),
                      child: Icon(PhRegular.paperclip, color: c.dark ? c.accent : c.pitch),
                    ),
                    const SizedBox(height: 10),
                    const T('ارفع صورة الوصل (سكرين شوت)', weight: FontWeight.w800),
                  ],
                ),
              )
            : Padding(
                padding: const EdgeInsets.all(8),
                child: ClipRSuperellipse(
                  borderRadius: BorderRadius.circular(16),
                  child: Stack(
                    alignment: Alignment.bottomCenter,
                    children: [
                      SizedBox(
                        height: 220,
                        width: double.infinity,
                        child: kIsWeb ? Image.network(f.path, fit: BoxFit.cover) : Image.file(File(f.path), fit: BoxFit.cover, cacheWidth: 900),
                      ),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black54]),
                        ),
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(PhRegular.arrowClockwise, color: Colors.white, size: 16),
                            SizedBox(width: 6),
                            T('تغيير الصورة', color: Colors.white, weight: FontWeight.w700, size: 13),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}

class _Dashed extends CustomPainter {
  const _Dashed({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(22)));
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 12) {
        canvas.drawPath(m.extractPath(d, d + 7), p);
      }
    }
  }

  @override
  bool shouldRepaint(_Dashed old) => old.color != color;
}

/// A white (or night) card with a hairline and a soft shadow.
class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (useGlass(context)) {
      return LiquidGlass(
        radius: 24,
        opacity: c.dark ? 0.62 : 0.92,
        child: Padding(padding: const EdgeInsets.all(18), child: child),
      );
    }
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: c.line),
        boxShadow: c.dark
            ? null
            : [BoxShadow(color: const Color(0xFF0D261A).withValues(alpha: 0.05), blurRadius: 24, offset: const Offset(0, 8), spreadRadius: -12)],
      ),
      child: child,
    );
  }
}

/// The bar at the bottom holding the confirmation, above the home indicator.
class _StickyBar extends StatelessWidget {
  const _StickyBar({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return LiquidGlass(
      radius: 0,
      rim: false,
      shadow: false,
      backdrop: true,
      child: Padding(padding: EdgeInsets.fromLTRB(18, 12, 18, bottom > 0 ? bottom : 14), child: child),
    );
  }
}
