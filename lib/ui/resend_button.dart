import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'bits.dart';
import 'icons.dart';

/// Asking for another code: the button waits out the minute between two codes
/// (the site's e-mails to one address are spaced by it), counting down on
/// itself, and again after each new one. It is shown just after a code went out.
class ResendButton extends StatefulWidget {
  const ResendButton({super.key, required this.label, required this.onResend});

  final String label;

  /// Asks for the new code; true when one is on its way.
  final Future<bool> Function() onResend;

  static const wait = 60;

  @override
  State<ResendButton> createState() => _ResendButtonState();
}

class _ResendButtonState extends State<ResendButton> {
  Timer? _timer;
  late DateTime _since;
  int _ticks = 0;
  int _left = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _start() {
    _timer?.cancel();
    _since = DateTime.now();
    _ticks = 0;
    _left = ResendButton.wait;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      _ticks++;
      // By the clock too: while the member is in their mail app the ticks stop.
      final passed = DateTime.now().difference(_since).inSeconds;
      final left = ResendButton.wait - (passed > _ticks ? passed : _ticks);
      setState(() => _left = left > 0 ? left : 0);
      if (_left == 0) _timer?.cancel();
    });
  }

  Future<void> _resend() async {
    setState(() => _busy = true);
    final sent = await widget.onResend();
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (sent) _start();
    });
  }

  @override
  Widget build(BuildContext context) {
    final time = '${_left ~/ 60}:${(_left % 60).toString().padLeft(2, '0')}';
    return SmallButton(
      icon: PhRegular.arrowClockwise,
      label: _left > 0 ? '${widget.label} بعد $time' : widget.label,
      busy: _busy,
      onTap: _left > 0 ? null : _resend,
    );
  }
}
