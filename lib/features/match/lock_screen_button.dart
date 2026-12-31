import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/errors.dart';
import '../../core/match_board.dart';
import '../../core/theme.dart';
import '../../data/match_detail.dart';
import '../../data/repository.dart' show dbCode;
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/toast.dart';

/// iPhone, from four hours before a match until it ends: puts it on the lock
/// screen (and in the Dynamic Island), or takes it down. Nothing at all on
/// other phones, or where the member has turned such activities off: its own
/// space goes with it.
class LockScreenButton extends StatefulWidget {
  const LockScreenButton({super.key, required this.match});

  final MatchDetail match;

  @override
  State<LockScreenButton> createState() => _LockScreenButtonState();
}

class _LockScreenButtonState extends State<LockScreenButton> with WidgetsBindingObserver {
  bool _can = false, _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_look());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back in the app: taken down on the lock screen meanwhile, or allowed in the settings.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_look());
  }

  Future<void> _look() async {
    final can = await MatchBoards.supported();
    await MatchBoards.refresh();
    if (mounted && can != _can) setState(() => _can = can);
  }

  Future<void> _tap(bool isUp) async {
    setState(() => _busy = true);
    try {
      if (isUp) {
        await MatchBoards.end(widget.match.id);
      } else if (!await MatchBoards.show(widget.match.id) && mounted) {
        showToast(context, 'تعذّر عرضها على شاشة القفل.', tone: Tone.danger);
      }
    } catch (e) {
      if (mounted) showToast(context, errorText(dbCode(e)), tone: Tone.danger);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    if (!_can) return const SizedBox.shrink();
    return ValueListenableBuilder(
      valueListenable: MatchBoards.up,
      builder: (context, up, _) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: LockScreenRow(isUp: up.contains(widget.match.id), busy: _busy, onTap: _tap),
      ),
    );
  }
}

class LockScreenRow extends StatelessWidget {
  const LockScreenRow({super.key, required this.isUp, required this.busy, required this.onTap});

  final bool isUp, busy;
  final void Function(bool isUp) onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final label = isUp ? 'المباراة على شاشة القفل' : 'تابعها على شاشة القفل';
    return Tap(
      onTap: busy ? null : () => onTap(isUp),
      haptic: true,
      label: label,
      depth: 0.985,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: ShapeDecoration(
          color: c.surface,
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(22),
            side: BorderSide(color: c.line),
          ),
        ),
        child: Row(
          children: [
            Icon(PhFill.deviceMobile, size: 22, color: c.accentText),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  T(label, weight: FontWeight.w700),
                  T(isUp ? 'اضغط لإزالتها.' : 'العد التنازلي ثم النتيجة، من دون فتح التطبيق.', muted: true, size: 12),
                ],
              ),
            ),
            const SizedBox(width: 10),
            if (busy)
              SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: c.accentText))
            else if (isUp)
              Icon(PhFill.checkCircle, size: 24, color: c.accentText),
          ],
        ),
      ),
    );
  }
}
