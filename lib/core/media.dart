/// Sending a chat's attachments as the site does: a picture, a voice note
/// or a place through the site (/api/app/message), which checks each file by
/// its first bytes; a video straight to storage through a one-time link the
/// site gives (with its progress), then the site makes it a message.
library;

import 'dart:async';
import 'dart:io';

import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:video_player/video_player.dart';

import 'config.dart';
import 'site_api.dart';
import 'upload.dart';

/// As on the site: two minutes at most.
const maxVoiceSeconds = 120;

/// As on the site (src/lib/message-video.ts): mp4, mov or webm, 50 MB at most.
const maxVideoBytes = 50 * 1024 * 1024;
const _videoTypes = {'mp4': 'video/mp4', 'm4v': 'video/mp4', 'mov': 'video/quicktime', 'webm': 'video/webm'};

/// A video's type from its name, or null when the site doesn't take it.
String? videoTypeOf(String name) => _videoTypes[name.split('.').last.toLowerCase()];

/// A picture, a voice note or a place, as one message (with [body] as its text).
Future<SiteResult> sendAttachment(String conversationId, {Map<String, String> fields = const {}, String field = 'image', XFile? file}) =>
    siteUpload('/api/app/message', field: field, file: file, fields: {'conversation_id': conversationId, ...fields});

Future<SiteResult> sendPicture(String conversationId, ImageSource source) async {
  final picked = await pickPicture(source, max: 1600);
  if (picked == null) return const SiteResult({'cancelled': true});
  return sendAttachment(conversationId, file: picked);
}

/// Where the phone is, asking for leave the first time; or why not.
Future<({double? lat, double? lng, double? accuracy, String? error})> currentPosition() async {
  try {
    if (!await Geolocator.isLocationServiceEnabled()) return (lat: null, lng: null, accuracy: null, error: 'location_off');
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
    if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
      return (lat: null, lng: null, accuracy: null, error: 'location_denied');
    }
    final here = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 20)),
    );
    return (lat: here.latitude, lng: here.longitude, accuracy: here.accuracy, error: null);
  } catch (_) {
    return (lat: null, lng: null, accuracy: null, error: 'location_failed');
  }
}

/// Where the member stands, sent as a place on the map.
Future<SiteResult> sendLocation(String conversationId) async {
  final here = await currentPosition();
  if (here.error != null) return SiteResult(const {}, error: here.error);
  return sendAttachment(
    conversationId,
    fields: {'location_lat': '${here.lat}', 'location_lng': '${here.lng}', 'location_accuracy': '${here.accuracy!.round()}'},
  );
}

/// Records a voice note (AAC in an m4a file, as iPhones and the site play).
class VoiceRecorder {
  final _recorder = AudioRecorder();
  DateTime? _started;
  String? _path;

  /// False when the member didn't allow the microphone.
  Future<bool> start() async {
    if (!await _recorder.hasPermission()) return false;
    final dir = await getTemporaryDirectory();
    _path = '${dir.path}/voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
    await _recorder.start(const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 64000, sampleRate: 44100, numChannels: 1), path: _path!);
    _started = DateTime.now();
    return true;
  }

  Duration get elapsed => _started == null ? Duration.zero : DateTime.now().difference(_started!);

  /// The recording and its length in seconds, or null when thrown away.
  Future<({XFile file, int seconds})?> stop({bool keep = true}) async {
    final seconds = elapsed.inMilliseconds / 1000;
    _started = null;
    String? path;
    try {
      path = await _recorder.stop();
    } catch (_) {
      path = _path;
    }
    path ??= _path;
    if (!keep || path == null) {
      if (path != null) unawaited(File(path).delete().catchError((_) => File(path!)));
      return null;
    }
    return (file: XFile(path, mimeType: 'audio/mp4', name: 'voice.m4a'), seconds: seconds.ceil().clamp(1, maxVoiceSeconds));
  }

  Future<void> dispose() => _recorder.dispose();
}

Future<SiteResult> sendVoice(String conversationId, ({XFile file, int seconds}) note) =>
    sendAttachment(conversationId, field: 'voice', file: note.file, fields: {'voice_seconds': '${note.seconds}'});

/// A video picked to send: its file, type, size and length.
typedef PickedVideo = ({XFile file, String type, int size, int? seconds});

/// A video from the gallery or the camera. Null when cancelled; an error
/// code when the site won't take it (its kind, its size).
Future<({PickedVideo? video, String? error})> pickVideo(ImageSource source) async {
  try {
    final file = await ImagePicker().pickVideo(source: source, maxDuration: const Duration(minutes: 3));
    if (file == null) return (video: null, error: null);
    final type = (file.mimeType != null && _videoTypes.values.contains(file.mimeType))
        ? file.mimeType!
        : videoTypeOf(file.name.isNotEmpty ? file.name : file.path);
    if (type == null) return (video: null, error: 'video_type_not_allowed');
    final size = await file.length();
    if (size > maxVideoBytes) return (video: null, error: 'video_too_large');
    int? seconds;
    final probe = VideoPlayerController.file(File(file.path));
    try {
      await probe.initialize().timeout(const Duration(seconds: 8));
      final d = probe.value.duration;
      if (d > Duration.zero) seconds = (d.inMilliseconds / 1000).ceil();
    } catch (_) {
      // The length is a nicety: the video goes without it.
    } finally {
      unawaited(probe.dispose());
    }
    return (video: (file: file, type: type, size: size, seconds: seconds), error: null);
  } catch (_) {
    return (video: null, error: null);
  }
}

/// A video on its way: [cancel] stops it.
class VideoUpload {
  http.Client? _client;
  bool _cancelled = false;

  void cancel() {
    _cancelled = true;
    _client?.close();
  }

  Future<SiteResult> send(String conversationId, PickedVideo video, String body, void Function(double share) onProgress) async {
    final start = await siteUpload(
      '/api/app/video',
      field: 'poster',
      fields: {'op': 'start', 'conversation_id': conversationId, 'type': video.type, 'size': '${video.size}'},
    );
    final url = start.data['url'] as String?, path = start.data['path'] as String?;
    if (!start.ok || url == null || path == null) return SiteResult(const {}, error: start.error ?? 'upload_failed');
    if (_cancelled) return const SiteResult({}, error: 'upload_cancelled');
    final client = _client = http.Client();
    try {
      final req = http.StreamedRequest('PUT', Uri.parse(url))
        ..contentLength = video.size
        ..headers.addAll({'content-type': video.type, 'cache-control': 'max-age=31536000', 'x-upsert': 'false', 'apikey': _publicKey()});
      final sending = client.send(req);
      var sent = 0;
      await for (final chunk in video.file.openRead()) {
        if (_cancelled) break;
        req.sink.add(chunk);
        sent += chunk.length;
        onProgress(video.size == 0 ? 1 : sent / video.size);
      }
      await req.sink.close();
      if (_cancelled) return const SiteResult({}, error: 'upload_cancelled');
      final res = await sending.timeout(const Duration(minutes: 5));
      await res.stream.drain<void>();
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return SiteResult(const {}, error: res.statusCode == 413 ? 'video_too_large' : 'upload_failed');
      }
    } catch (_) {
      return SiteResult(const {}, error: _cancelled ? 'upload_cancelled' : 'upload_failed');
    } finally {
      client.close();
      _client = null;
    }
    return siteUpload(
      '/api/app/video',
      field: 'poster',
      fields: {'op': 'send', 'conversation_id': conversationId, 'video_path': path, 'body': body, 'video_seconds': ?video.seconds?.toString()},
    );
  }
}

/// The app's public key for storage (the one every visitor's browser has;
/// never a secret): what the database's own client sends.
String _publicKey() => Supabase.instance.client.rest.headers['apikey'] ?? RemoteConfig.publicKey ?? '';
