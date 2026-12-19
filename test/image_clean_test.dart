import 'dart:convert';
import 'dart:typed_data';

import 'package:al_malab/core/image_clean.dart';
import 'package:flutter_test/flutter_test.dart';

// An 8×8 JPEG as a phone (or someone hiding something) would send it: EXIF with
// orientation 6, camera "Cam" and a GPS place (33° 18' 30.5" N, 44° 22' 10" E);
// XMP repeating the place; a comment holding a script; a script after the end.
const _jpeg =
    '/9j/4AAQSkZJRgABAQAAAQABAAD/4QCgRXhpZgAATU0AKgAAAAgAAwEPAAIAAAAEQ2FtAAESAAMAAAABAAYAAIglAAQAAAABAAAAMgAAAAAABAABAAIAAAACTgAAAAACAAUAAAADAAAAaAADAAIAAAACRQAAAAAEAAUAAAADAAAAgAAAAAAAAAAhAAAAAQAAABIAAAABAAAAPQAAAAIAAAAsAAAAAQAAABYAAAABAAAACgAAAAH/4QDzaHR0cDovL25zLmFkb2JlLmNvbS94YXAvMS4wLwA8eDp4bXBtZXRhIHhtbG5zOng9ImFkb2JlOm5zOm1ldGEvIj48cmRmOlJERiB4bWxuczpyZGY9Imh0dHA6Ly93d3cudzMub3JnLzE5OTkvMDIvMjItcmRmLXN5bnRheC1ucyMiPjxyZGY6RGVzY3JpcHRpb24geG1sbnM6ZXhpZj0iaHR0cDovL25zLmFkb2JlLmNvbS9leGlmLzEuMC8iIGV4aWY6R1BTTGF0aXR1ZGU9IjMzLDE4LjVOIi8+PC9yZGY6UkRGPjwveDp4bXBtZXRhPv/+ABs8c2NyaXB0PmFsZXJ0KDEpPC9zY3JpcHQ+/9sAQwAQCwwODAoQDg0OEhEQExgoGhgWFhgxIyUdKDozPTw5Mzg3QEhcTkBEV0U3OFBtUVdfYmdoZz5NcXlwZHhcZWdj/9sAQwEREhIYFRgvGhovY0I4QmNjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2Nj/8AAEQgACAAIAwEiAAIRAQMRAf/EAB8AAAEFAQEBAQEBAAAAAAAAAAABAgMEBQYHCAkKC//EALUQAAIBAwMCBAMFBQQEAAABfQECAwAEEQUSITFBBhNRYQcicRQygZGhCCNCscEVUtHwJDNicoIJChYXGBkaJSYnKCkqNDU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6g4SFhoeIiYqSk5SVlpeYmZqio6Slpqeoqaqys7S1tre4ubrCw8TFxsfIycrS09TV1tfY2drh4uPk5ebn6Onq8fLz9PX29/j5+v/EAB8BAAMBAQEBAQEBAQEAAAAAAAABAgMEBQYHCAkKC//EALURAAIBAgQEAwQHBQQEAAECdwABAgMRBAUhMQYSQVEHYXETIjKBCBRCkaGxwQkjM1LwFWJy0QoWJDThJfEXGBkaJicoKSo1Njc4OTpDREVGR0hJSlNUVVZXWFlaY2RlZmdoaWpzdHV2d3h5eoKDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uLj5OXm5+jp6vLz9PX29/j5+v/aAAwDAQACEQMRAD8Ax6KKK4T6g//ZPHNjcmlwdD5hbGVydCgyKTwvc2NyaXB0Pg==';

bool _has(Uint8List b, List<int> needle) {
  outer:
  for (var i = 0; i + needle.length <= b.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (b[i + j] != needle[j]) continue outer;
    }
    return true;
  }
  return false;
}

void main() {
  final before = base64Decode(_jpeg);
  // 30.5 seconds is stored as the fraction 61/2, in either byte order.
  const le = [61, 0, 0, 0, 2, 0, 0, 0], be = [0, 0, 0, 61, 0, 0, 0, 2];

  test('a photo loses where it was taken and anything hidden, and keeps the rest', () {
    expect(_has(before, le) || _has(before, be), isTrue);
    final after = cleanJpeg(before);
    expect(_has(after, le), isFalse);
    expect(_has(after, be), isFalse);
    expect(_has(after, ascii.encode('GPSLatitude')), isFalse);
    expect(_has(after, ascii.encode('<script>')), isFalse);
    expect(_has(after, ascii.encode('Cam\x00')), isTrue);
    expect(after.sublist(0, 2), [0xff, 0xd8]);
    expect(after.sublist(after.length - 2), [0xff, 0xd9]);
    // The original is left as it was.
    expect(_has(before, ascii.encode('<script>')), isTrue);
  });

  test('a file it cannot follow comes back as it was', () {
    final odd = Uint8List.fromList([0xff, 0xd8, 0xff, 0xe0, 0xff, 0xff]);
    expect(identical(cleanJpeg(odd), odd), isTrue);
    final png = Uint8List.fromList([0x89, 0x50, 0x4e, 0x47]);
    expect(identical(cleanJpeg(png), png), isTrue);
  });
}
