import 'kill_switch.dart';
import 'dart:async';

import '../integration/route_inventory.dart';
import '../observers/pii.dart' show transmitLabelHasPii;
import 'safe.dart';
import 'telemetry.dart';

/// Returns the accepted count, or [SampleUploader.retry] for a missing answer.
typedef SampleSubmitter =
    Future<int> Function(List<Map<String, Object?>> samples);

/// The bounded, privacy-gated queue behind the per-request `/samples` channel.
///
/// Flushing is work-gated: an enqueue schedules one deferred send when the
/// 15-second throttle is due, or immediately when a complete batch is waiting.
/// There is no polling timer keeping an otherwise-idle host app awake.
class SampleUploader {
  SampleUploader._();

  /// Locked to the server's `IngestSamplesBody` bounds.
  static const int maxSampleBatch = 100;
  /// A missing answer keeps the batch for a later uploader pass.
  static const int retry = -1;
  static const int maxBufferedSamples = 500;
  static const int maxSampleRouteLabel = 100;
  static const int maxSampleDurationMs = 600000;
  static const int flushThrottleMs = 15000;
  static const Set<String> allowedRatings = <String>{
    'good',
    'needs-work',
    'poor',
  };

  static SampleSubmitter? _submitter;
  static bool Function() _authorized = () => false;
  static bool Function() _waiting = () => false;
  static final List<Map<String, Object?>> _buffer = <Map<String, Object?>>[];
  static bool _inFlight = false;
  static bool _flushScheduled = false;
  static int _lastFlushAtMs = 0;
  static bool _automaticFlush = true;
  static bool _pendingRetry = false;

  /// Wire the sender and the SAME effective gate used by snapshot upload.
  static void configure({
    required SampleSubmitter? submitter,
    required bool Function() authorized,
    bool Function()? waiting,
  }) {
    _submitter = submitter;
    _authorized = authorized;
    _waiting = waiting ?? (() => false);
    if (submitter == null) clear();
  }

  static bool get hasSubmitter => _submitter != null;
  static int get bufferLength => _buffer.length;

  /// Retain exactly the closed three-field wire row, or nothing.
  static void enqueue(String routeLabel, num durationMs, String rating) {
    if (!KillSwitch.isActive()) return;
    Safe.fire(() {
      if (_submitter == null || (!_authorized() && !_waiting())) {
        // A gate that closed after the preceding measurement also erases any
        // rows waiting from the formerly-authorized interval.
        clear();
        return;
      }
      if (!allowedRatings.contains(rating)) return;

      final label = RouteInventory.safeScreenName(
        routeLabel,
        allowMethodPath: true,
      );
      if (label == null || transmitLabelHasPii(label) != null) {
        Telemetry.noteUploadRejected(UploadFailReason.rejected, 1);
        return;
      }

      var duration = durationMs.isFinite ? durationMs.round() : 0;
      if (duration < 0) duration = 0;
      if (duration > maxSampleDurationMs) duration = maxSampleDurationMs;
      _buffer.add(<String, Object?>{
        'routeLabel': label,
        'durationMs': duration,
        'rating': rating,
      });
      while (_buffer.length > maxBufferedSamples) {
        _buffer.removeAt(0);
      }
      if (_automaticFlush) _maybeScheduleFlush();
    });
  }

  static void _maybeScheduleFlush() {
    if (_flushScheduled || _inFlight || _buffer.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final due = now - _lastFlushAtMs >= flushThrottleMs;
    final full = _buffer.length >= maxSampleBatch;
    if (!due && !full) return;
    _lastFlushAtMs = now;
    _flushScheduled = true;
    // Timer.run is the same deferred event-loop mechanism used by the kit's
    // uploader timers: capture + HTTP never runs on the measured host stack.
    Timer.run(() {
      _flushScheduled = false;
      unawaited(flush());
    });
  }

  /// Drain one batch; only a permanent refusal is deliberately lost.
  static Future<int> flush() {
    return Safe.runAsync<int>(0, () async {
      final submitter = _submitter;
      // A locked or ended project drops what it held rather than waiting.
      if (KillSwitch.isActive() && _waiting()) {
        _pendingRetry = _buffer.isNotEmpty;
        return 0;
      }
      final authorized = KillSwitch.isActive() && _authorized();
      if (submitter == null || !authorized || _inFlight || _buffer.isEmpty) {
        if (submitter == null || !authorized) clear();
        return 0;
      }
      _inFlight = true;
      final wasPending = _pendingRetry;
      _pendingRetry = false;
      final take = _buffer.length < maxSampleBatch
          ? _buffer.length
          : maxSampleBatch;
      final batch = _buffer.sublist(0, take);
      _buffer.removeRange(0, take);
      var retrying = false;
      void keep() {
        retrying = true;
        // A lock that landed while the batch was on the wire keeps it dropped.
        if (_submitter != submitter || !KillSwitch.isActive() ||
            (!_authorized() && !_waiting())) return;
        _pendingRetry = true;
        _buffer.insertAll(0, batch);
        if (_buffer.length > maxBufferedSamples) {
          _buffer.removeRange(0, _buffer.length - maxBufferedSamples);
        }
      }
      try {
        final accepted = await submitter(batch);
        if (accepted == retry) {
          keep();
          return 0;
        }
        return accepted;
      } catch (_) {
        keep();
        return 0;
      } finally {
        _inFlight = false;
        if (wasPending && _buffer.isNotEmpty) _pendingRetry = true;
        if (!retrying && _automaticFlush && _buffer.length >= maxSampleBatch) {
          _maybeScheduleFlush();
        }
      }
    });
  }

  static List<Map<String, Object?>> buffered() =>
      List<Map<String, Object?>>.from(_buffer);

  /// Only stood-down or unanswered work borrows the existing uploader tick.
  /// Ordinary measurements keep their work-gated throttle.
  static Future<int> flushPending() =>
      _pendingRetry ? flush() : Future<int>.value(0);

  static void clear() {
    _buffer.clear();
    _pendingRetry = false;
  }

  static void resetForTests() {
    _submitter = null;
    _authorized = () => false;
    _waiting = () => false;
    _buffer.clear();
    _inFlight = false;
    _flushScheduled = false;
    _lastFlushAtMs = 0;
    _automaticFlush = false;
    _pendingRetry = false;
  }
}
