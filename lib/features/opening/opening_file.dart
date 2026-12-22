// The admins' own file for the opening, picked on the phone (…0065): the same
// checks as the site's (src/lib/storage.ts, inspectOpeningFile), since the app
// puts it in storage itself.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/image_clean.dart';
import '../../core/media.dart' show pickVideo;
import '../../ui/image_editor.dart';

const maxOpeningBytes = 4 * 1024 * 1024;

/// Ready to go up: its bytes, its kind, and where it is on the phone.
typedef OpeningFile = ({Uint8List bytes, String ext, String type, String path});
typedef PickedOpening = ({OpeningFile? file, String? error});

/// What the file is by its first bytes, whatever its name says, and why phones
/// couldn't show it ([error]). [video]: a video may stand here.
({String? ext, String? type, String? error}) openingKind(Uint8List b, {required bool video}) {
  final head = b.length < 12 ? '\x00' * 12 : String.fromCharCodes(b, 0, 12);
  final (ext, type) = switch (head) {
    _ when head.startsWith('GIF87a') || head.startsWith('GIF89a') => ('gif', 'image/gif'),
    _ when head.startsWith('RIFF') && head.endsWith('WEBP') => ('webp', 'image/webp'),
    _ when head.startsWith('\u0089PNG') => ('png', 'image/png'),
    _ when head.startsWith('\u00FF\u00D8\u00FF') => ('jpg', 'image/jpeg'),
    _ when head.startsWith('ftypqt  ', 4) => (null, 'video/quicktime'),
    _ when head.startsWith('ftypheic', 4) || head.startsWith('ftypheix', 4) || head.startsWith('ftypmif1', 4) => (null, null),
    _ when head.startsWith('ftyp', 4) => ('mp4', 'video/mp4'),
    _ => (null, null),
  };
  final moves = type?.startsWith('video/') ?? false;
  final error = type == null
      ? 'opening_file_type'
      : moves && !video
      ? 'opening_logo_picture'
      : moves && (ext == null || !_isH264(b))
      ? 'opening_video_format'
      : b.length > maxOpeningBytes
      ? 'opening_too_large'
      : null;
  return (ext: ext, type: type, error: error);
}

/// An MP4 every phone plays holds H.264: the kind its sample table («stsd») names.
bool _isH264(Uint8List b) {
  var found = false;
  for (var i = 4; i + 20 <= b.length; i++) {
    if (b[i] != 0x73 || b[i + 1] != 0x74 || b[i + 2] != 0x73 || b[i + 3] != 0x64) continue;
    final kind = String.fromCharCodes(b, i + 16, i + 20);
    if (kind == 'avc1' || kind == 'avc3') {
      found = true;
    } else if (RegExp(r'^(hvc1|hev1|dvh1|dvhe|av01|vp08|vp09|mp4v)$').hasMatch(kind)) {
      return false;
    }
  }
  return found;
}

/// A video from the phone's gallery (an iPhone turns its own into H.264 first).
Future<PickedOpening> pickOpeningVideo() async {
  final picked = await pickVideo(ImageSource.gallery);
  final video = picked.video;
  if (video == null) return (file: null, error: picked.error == null ? null : 'opening_video_format');
  if (video.size > maxOpeningBytes) return (file: null, error: 'opening_too_large');
  return _read(video.file, video: true);
}

/// A picture from the gallery. A moving one, and one with a clear background,
/// go as they are; a photo is cropped to [ratio] and made smaller.
Future<PickedOpening> pickOpeningPicture(BuildContext context, {required double ratio}) async {
  XFile? picked;
  try {
    // No size asked: resizing keeps only the first frame of a GIF.
    picked = await ImagePicker().pickImage(source: ImageSource.gallery, requestFullMetadata: false);
  } catch (_) {
    // No permission: nothing picked.
  }
  if (picked == null) return (file: null, error: null);
  final bytes = await picked.readAsBytes();
  final kind = openingKind(bytes, video: false);
  if (kind.ext == 'gif' || kind.ext == 'webp' || (kind.ext == 'png' && kind.error == null)) return _read(picked, video: false);
  final small = await _smaller(bytes);
  if (small == null) return (file: null, error: 'opening_file_type');
  if (kind.ext == 'png') return _read(small, video: false);
  if (!context.mounted) return (file: null, error: null);
  final cropped = await editPicture(context, small, ratio: ratio, action: 'استخدام الصورة');
  return cropped == null ? (file: null, error: null) : _read(cropped, video: false);
}

/// The picture as the phone reads it (HEIC too), at most 1600 pixels on its
/// long side; null when it can't be read.
Future<XFile?> _smaller(Uint8List bytes) async {
  try {
    final codec = await ui.instantiateImageCodecWithSize(
      await ui.ImmutableBuffer.fromUint8List(bytes),
      getTargetSize: (w, h) =>
          w <= 1600 && h <= 1600 ? const ui.TargetImageSize() : (w > h ? const ui.TargetImageSize(width: 1600) : const ui.TargetImageSize(height: 1600)),
    );
    final image = (await codec.getNextFrame()).image;
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    codec.dispose();
    final file = File('${(await getTemporaryDirectory()).path}/opening_${DateTime.now().millisecondsSinceEpoch}.png');
    await file.writeAsBytes(png!.buffer.asUint8List(), flush: true);
    return XFile(file.path, mimeType: 'image/png');
  } catch (_) {
    return null;
  }
}

Future<PickedOpening> _read(XFile file, {required bool video}) async {
  final bytes = await file.readAsBytes();
  final kind = openingKind(bytes, video: video);
  if (kind.error != null) return (file: null, error: kind.error);
  return (file: (bytes: kind.ext == 'jpg' ? cleanJpeg(bytes) : bytes, ext: kind.ext!, type: kind.type!, path: file.path), error: null);
}
