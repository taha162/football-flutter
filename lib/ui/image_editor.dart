import 'dart:io';

import 'package:crop_your_image/crop_your_image.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../core/image_clean.dart';
import '../core/theme.dart';
import 'glass.dart';
import 'icons.dart';
import 'kit.dart';

/// A picked picture before it goes anywhere: seen whole, and cropped by
/// dragging the frame. [square] holds the frame square under a circle (a
/// profile or group photo). [action] names what the button does (Send, Use).
/// The cropped picture, or null when closed.
Future<XFile?> editPicture(BuildContext context, XFile picked, {bool square = false, double? ratio, String action = 'إرسال'}) async {
  final bytes = await picked.readAsBytes();
  if (!context.mounted) return null;
  return Navigator.of(context, rootNavigator: true).push<XFile>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => _Editor(bytes: bytes, square: square, ratio: ratio, action: action),
    ),
  );
}

class _Editor extends StatefulWidget {
  const _Editor({required this.bytes, required this.square, required this.action, this.ratio});

  /// A fixed shape (2 for a 2:1 banner); [square] is 1.
  final double? ratio;

  final Uint8List bytes;
  final bool square;
  final String action;

  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  final _crop = CropController();
  bool _busy = false, _ready = false;

  Future<void> _done(CropResult r) async {
    if (r is! CropSuccess) {
      setState(() => _busy = false);
      return;
    }
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/picture_${DateTime.now().millisecondsSinceEpoch}.jpg');
    // Saved without where the photo was taken (the crop can carry the original's EXIF).
    await file.writeAsBytes(cleanJpeg(r.croppedImage), flush: true);
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    Navigator.of(context).pop(XFile(file.path, mimeType: 'image/jpeg', name: 'picture.jpg'));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Column(
        children: [
          SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: Row(
                children: [GlassIconButton(icon: PhBold.x, label: 'إغلاق', onDark: true, onTap: () => Navigator.of(context).pop())],
              ),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Crop(
                image: widget.bytes,
                controller: _crop,
                aspectRatio: widget.ratio ?? (widget.square ? 1 : null),
                withCircleUi: widget.square,
                interactive: true,
                baseColor: Colors.black,
                maskColor: Colors.black.withValues(alpha: 0.6),
                radius: widget.square ? 0 : 12,
                progressIndicator: const CircularProgressIndicator.adaptive(),
                onStatusChanged: (s) {
                  if (s == CropStatus.ready && !_ready) setState(() => _ready = true);
                },
                cornerDotBuilder: (size, edge) => Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    color: c.accent,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.black26),
                  ),
                ),
                onCropped: _done,
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, bottom + 12),
            child: PrimaryButton(
              label: widget.action,
              busy: _busy,
              onPressed: !_ready || _busy
                  ? null
                  : () {
                      setState(() => _busy = true);
                      _crop.crop();
                    },
            ),
          ),
        ],
      ),
    );
  }
}
