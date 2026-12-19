import 'dart:typed_data';

/// A JPEG photo without where it was taken, as the site keeps them
/// (src/lib/image-clean.ts): the GPS block of the EXIF is emptied in place (so
/// orientation and the rest stay readable), XMP, Photoshop/IPTC and comments
/// are dropped, and anything after the picture's end is cut. For pictures the
/// app stores itself; what goes through the site is cleaned there too.
/// Anything else, or a JPEG this can't follow, comes back as it was.
Uint8List cleanJpeg(Uint8List src) {
  try {
    return _cleanJpeg(src);
  } catch (_) {
    return src;
  }
}

Uint8List _cleanJpeg(Uint8List src) {
  if (src.length < 4 || src[0] != 0xff || src[1] != 0xd8) return src;
  final b = Uint8List.fromList(src); // GPS is emptied in place: work on a copy
  final out = BytesBuilder(copy: false)..add(Uint8List.sublistView(b, 0, 2));
  var i = 2;
  while (true) {
    if (i + 4 > b.length || b[i] != 0xff) return src;
    final marker = b[i + 1];
    if (marker == 0xd9) return src;
    final len = (b[i + 2] << 8) | b[i + 3];
    if (len < 2 || i + 2 + len > b.length) return src;
    final start = i + 4;
    final end = i + 2 + len;
    if (marker == 0xda) {
      // Picture data runs to the first FF D9 (inside it FF is followed by 00 or a restart marker).
      for (var j = end; j + 1 < b.length; j++) {
        if (b[j] == 0xff && b[j + 1] == 0xd9) {
          out.add(Uint8List.sublistView(b, i, j + 2));
          return out.takeBytes();
        }
      }
      return src;
    }
    final isExif = marker == 0xe1 && len >= 8 && String.fromCharCodes(b.sublist(start, start + 6)) == 'Exif\x00\x00';
    if (isExif) clearExifGps(b, start + 6, end);
    final dropped = (marker == 0xe1 && !isExif) || marker == 0xed || marker == 0xfe;
    if (!dropped) out.add(Uint8List.sublistView(b, i, end));
    i = end;
  }
}

const _typeSize = {1: 1, 2: 1, 3: 2, 4: 4, 5: 8, 6: 1, 7: 1, 8: 2, 9: 4, 10: 8, 11: 4, 12: 8};

/// Empties the GPS block (and the coordinates it points to) of an EXIF whose
/// TIFF structure runs from [tiff] to [end].
void clearExifGps(Uint8List b, int tiff, int end) {
  final le = b[tiff] == 0x49 && b[tiff + 1] == 0x49;
  int u16(int o) => le ? b[o] | (b[o + 1] << 8) : (b[o] << 8) | b[o + 1];
  int u32(int o) =>
      le ? (b[o] | (b[o + 1] << 8) | (b[o + 2] << 16)) + b[o + 3] * 0x1000000 : b[o] * 0x1000000 + ((b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3]);
  final ifd0 = tiff + u32(tiff + 4);
  if (ifd0 + 2 > end) return;
  final entries = u16(ifd0);
  for (var n = 0; n < entries; n++) {
    final e = ifd0 + 2 + n * 12;
    if (e + 12 > end) return;
    if (u16(e) != 0x8825) continue; // GPSInfo
    final gps = tiff + u32(e + 8);
    if (gps + 2 > end) return;
    final count = u16(gps);
    for (var k = 0; k < count; k++) {
      final g = gps + 2 + k * 12;
      if (g + 12 > end) break;
      final size = (_typeSize[u16(g + 2)] ?? 1) * u32(g + 4);
      final at = tiff + u32(g + 8);
      if (size > 4 && at + size <= end) b.fillRange(at, at + size, 0);
    }
    final stop = gps + 2 + count * 12;
    b.fillRange(gps, stop < end ? stop : end, 0);
  }
}
