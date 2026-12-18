import 'dart:async';
import 'dart:math';

import 'credential_renewal.dart';
import 'call_recovery.dart';
import 'kit_version.dart';
import 'runtime_flags.dart';
import 'safe.dart';
import 'store.dart';
import 'telemetry.dart';
import 'transmit.dart';
import 'job_reporter.dart';
import 'kit.dart';
import 'samples.dart';
import 'sample_uploader.dart';
import '../integration/span_emitter.dart';
import '../observers/candidate_rules.dart';
import '../observers/crash_delivery.dart';
import '../integration/network_sampler.dart';
import '../integration/ai_calls.dart';
import '../integration/nav_tracker.dart';
import '../integration/trace.dart';
import '../integration/outbound_call.dart';
import '../integration/span_scope.dart';
import '../integration/trace_propagation.dart' show OwnServers;
import '../meters/suspend_sensor.dart';
import '../observers/live_detectors.dart';
import '../boosthis_facade.dart' show Boosthis;

/// The entitlement vault — gate 1, and the only gate that can turn the whole
/// kit off from the server side.
///
/// DEFAULT CLOSED. A project that has never had a successful `active` answer
/// measures nothing, uploads nothing and shows nothing. Deliberate: an install
/// that cannot reach the server on its very first run must not quietly behave
/// like a paid one.
///
/// Once a project HAS been activated, an offline patch is not punished: the last
/// `active` answer stays good for the grace window the server handed back. Any
/// non-active answer is sticky immediately.
///
/// The recovery request itself is never gated (only BOOSTHIS_DISABLED stops it),
/// or an install could never come back from `revoked`.
class KillSwitch {
  KillSwitch._();

  static const String key = 'entitlement';

  /// How often a healthy install re-checks (6 hours).
  static const int checkIntervalMs = 21600000;

  /// Fallback when the server does not state a grace window (7 days).
  static const int defaultGraceSeconds = 604800;
  static const int maxGraceSeconds = 7 * 24 * 60 * 60;

  static const String active = 'active';
  static const String revoked = 'revoked';
  static const String unpaid = 'unpaid';
  static const String tampered = 'tampered';
  static const String paused = 'paused';
  static const String dissolved = 'dissolved';

  /// A visible lock never exposes measurements or local diagnoses.
  static bool get renewOnly =>
      const {revoked, unpaid, paused, dissolved}.contains(state()['status']);
  static bool stoppedUntilRestart = false;
  static bool restartProbe = false;
  static bool _probeRegistration = false;
  static bool _probeCheck = false;

  static bool beginRestartProbe() {
    if (restartProbe || stoppedUntilRestart) return false;
    restartProbe = true;
    _probeRegistration = false;
    _probeCheck = false;
    return true;
  }

  /// A dissolved launch has a hard wire budget, also covering credential
  /// renewal and host calls racing the launch coroutine.
  static bool allowRequest(String url) {
    if (stoppedUntilRestart) return false;
    if (!restartProbe) return true;
    final path = Uri.tryParse(url)?.path ?? '';
    if (path.endsWith('/installs/consent') && !_probeRegistration) {
      _probeRegistration = true;
      return true;
    }
    if (path.endsWith('/entitlements/check') && !_probeCheck) {
      _probeCheck = true;
      return true;
    }
    return false;
  }
  static int handoverGeneration = 0;
  static final List<Object?> checks = [];
  static final List<void Function()> measurements = [];
  static bool _inert = false;
  static String? _dissolvedMessage;
  static const ruleRefusal = 'Boosthis is locked for this project, so this kit answers no rule questions until the project is active again. Renew at boosthis.com.';
  static String? _refusedRead;
  static String? _refusedReadToken;
  static int _readRecheckAt = 0;

  /// The stdio tool cannot read a phone's verdict. An unreachable server
  /// therefore leaves it answering from the built-in book, until a refusal
  /// is actually received. Learned refusals are sticky, with bounded rechecks.
  static void observeRead(String url, String? token, int status,
      Map<String, Object?>? body) {
    final reason = body?['error'] ?? body?['reason'];
    if (status == 402 || (status == 403 &&
        (url.contains('/installs/') || url.contains('/snapshot?') ||
         url.contains('/crashes/risk?') ||
         const {'invite_key_revoked', 'plan_required',
           'account_closure_pending'}.contains(reason)))) {
      _refusedRead = url;
      _refusedReadToken = token;
      _readRecheckAt = Telemetry.nowMs() + checkIntervalMs;
      handoverGeneration++;
      checks.clear();
      Store.delete('community_rules');
    } else if (status == 200 && url == _refusedRead) {
      _refusedRead = null;
      _refusedReadToken = null;
    }
  }

  static Future<bool> ruleQuestionsAllowed() async {
    if (stoppedUntilRestart || (isActivated() && !isActive())) return false;
    if (_refusedRead != null && Telemetry.nowMs() >= _readRecheckAt) {
      _readRecheckAt = Telemetry.nowMs() + checkIntervalMs;
      await Transmit.safeGet(_refusedRead!, authToken: _refusedReadToken);
    }
    return _refusedRead == null;
  }

  static Map<String, Object?> renewNotice() => <String, Object?>{
    'renewOnly': true,
    'status': state()['status'],
    'title': state()['status'] == dissolved
        ? 'Boosthis has ended for this project' : 'Boosthis is locked',
    'message': message() ?? (state()['status'] == dissolved
        ? 'This project stayed locked, so Boosthis erased what it kept on this device and switched itself off. Nothing on our server was deleted. Renew at boosthis.com, then restart the app to turn it back on.'
        : 'Renew at boosthis.com to turn Boosthis back on.'),
  };

  static void unhook() {
    _inert = true;
    handoverGeneration++;
    checks.clear();
    Store.delete('community_rules');
    Store.delete('vitals:samples');
    SuspendSensor.clear();
    NetworkSampler.clear();
    AiCalls.clearMeasurements();
    NavTracker.reset();
    Trace.resetRoots();
    OutboundCall.resetForTests();
    OwnServers.clear();
    SpanScope.resetForTests();
    clearDetectors();
    Samples.clear();
    SampleUploader.clear();
    SpanEmitter.clear();
    CandidateRules.clearAll();
    CrashDelivery.forget();
    JobReporter.clear();
    Safe.fire(Boosthis.clearHeldMeasurements);
    for (final clear in List<void Function()>.of(measurements)) {
      Safe.fire(clear);
    }
    measurements.clear();
    _notify();
  }

  static Future<void> erase() async {
    stoppedUntilRestart = true;
    stopActivationChase();
    OwnServers.clear();
    await Kit.forget();
    // EndUserConsentGate's identity-free withheld choice remains in process.
    // Store's sweep covers the phone AND desktop app-scoped state directory.
    Store.set(key, <String, Object?>{
      'status': dissolved, 'checkedAt': Telemetry.nowMs(),
    }, durable: true);
    Store.writesFrozen = true;
    _notify();
  }

  /// A lapsed offline grace window (and, at the callers, the env kill switch
  /// and a tampered install) — nothing readable, so draw nothing.
  static const String hidden = 'hidden';

  /// Running, but no check-in has ever succeeded. Deliberately NOT [hidden]:
  /// the bubble DRAWS and the panel renders its own "Not registered yet"
  /// notice. Nothing is measured or uploaded in this state.
  /// See docs/kit-bubble-draw-contract.md.
  static const String unregistered = 'unregistered';

  static final Set<void Function()> _listeners = <void Function()>{};
  static Timer? _chaseTimer;
  static bool _hasBeenActive = false;

  /// Cached activation counts from the first read in this run.
  static bool get hasBeenActive {
    isActive();
    return _hasBeenActive;
  }

  static int _chaseStep = 0;
  static bool _chasing = false;
  static bool _chaseHadCredential = false;
  static int _checkNotBefore = 0;
  static int _chaseGeneration = 0;
  static bool _credentialOverrideSet = false;
  static String? _credentialOverride;
  static List<int> _chaseDelaysMs = const <int>[1500, 3000, 6000, 12000, 24000];
  static Timer Function(Duration, void Function()) _chaseScheduler =
      (delay, callback) => Timer(delay, callback);

  /// True once the server has answered at least once, including a refusal.
  static bool isActivated() {
    final status = state()['status'];
    return status is String;
  }

  /// Subscribe to entitlement answers/gate changes. Listener failures are
  /// isolated so a UI subscriber can never break the host or another listener.
  static void Function() subscribe(void Function() listener) {
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }

  static void _notify() {
    for (final listener in List<void Function()>.of(_listeners)) {
      Safe.fire(listener);
    }
  }

  static Map<String, Object?> state() {
    final v = Store.get(key, <String, Object?>{});
    final s = v is Map<String, Object?>
        ? v
        : (v is Map ? Map<String, Object?>.from(v) : <String, Object?>{});
    if (s['graceSeconds'] is int) {
      s['graceSeconds'] = min(maxGraceSeconds, max(0, s['graceSeconds'] as int));
    }
    return s;
  }

  /// Is the kit allowed to run right now? Everything visible or outbound asks
  /// this first. DEFAULT CLOSED.
  static bool isActive() {
    if (RuntimeFlags.disabled || stoppedUntilRestart || _inert) return false;
    final s = state();
    if (s['status'] != active) return false;
    final lastSuccess = s['lastSuccessAt'];
    if (lastSuccess is! int) return false;
    var grace = s['graceSeconds'] is int
        ? s['graceSeconds'] as int
        : defaultGraceSeconds;
    grace = min(maxGraceSeconds, max(0, grace));
    final activeNow = (Telemetry.nowMs() - lastSuccess) <= (grace * 1000);
    if (activeNow) _hasBeenActive = true;
    return activeNow;
  }

  /// What to show a developer: `unregistered` for a project that has never
  /// checked in (the bubble draws and says so), `hidden` only for the states
  /// with nothing readable — a lapsed offline grace window here, plus the env
  /// kill switch and a tampered install resolved by the caller — else the
  /// server's own word so the bubble can explain itself.
  static String visibleStatus() {
    final s = state();
    final status = s['status'];
    if (status is! String) return unregistered;
    if (status == active && !isActive()) return hidden;
    return status;
  }

  static String? message() {
    if (state()['status'] == dissolved && _dissolvedMessage != null) {
      return _dissolvedMessage;
    }
    final m = state()['message'];
    return m is String && m.isNotEmpty ? m : null;
  }

  /// True only after registration has handed this install a non-empty
  /// credential. Getter/storage failures are treated as not registered.
  static bool hasInstallCredential() {
    if (_credentialOverrideSet) {
      return _credentialOverride != null && _credentialOverride!.isNotEmpty;
    }
    return Safe.run<bool>(false, () {
      final token = _entitlementCredential();
      return token != null && token.isNotEmpty;
    });
  }

  static String? _entitlementCredential() {
    // The check-in rides the install's WRITE credential whenever it has one.
    // The server refuses to stamp lastEntitlementCheckAt or the kit version
    // from a read-only token (that one is handed to AI clients), so a
    // read-first preference makes a live install read "never activated" for
    // ever. Uploads already use the delete token.
    return Telemetry.deleteToken ?? Telemetry.selfReadToken;
  }

  /// True when a fresh check is due (or none has ever succeeded).
  static bool checkDue() {
    if (stoppedUntilRestart) return false;
    if (!isActive() && !_inert && isActivated()) {
      unhook();
      _notify();
    }
    final next = state()['nextCheckAt'];
    if (state()['status'] != active && next is int &&
        Telemetry.nowMs() < next) return false;
    final at = state()['checkedAt'];
    if (at is! int) return true;
    return (Telemetry.nowMs() - at) >= checkIntervalMs;
  }

  /// POST /entitlements/check. Returns the status string on success, null when
  /// the server could not be reached (which leaves the stored answer alone — an
  /// unreachable server is not a revocation).
  static Future<String?> check({
    Map<String, Object?>? integrity,
    bool force = false,
    bool launch = false,
  }) {
    return _check(integrity: integrity, force: force, launch: launch);
  }

  static Future<String?> _check({
    Map<String, Object?>? integrity,
    bool force = false,
    bool launch = false,
    int? chaseGeneration,
  }) async {
    if (RuntimeFlags.disabled || stoppedUntilRestart) return null;
    if (Telemetry.nowMs() < _checkNotBefore) return null;
    // A forced foreground/panel/chase request is still an automatic request.
    final next = state()['nextCheckAt'];
    if (!launch && state()['status'] != active && next is int &&
        Telemetry.nowMs() < next) return null;

    if (!launch && !force && !checkDue()) {
      final status = state()['status'];
      return status is String ? status : null;
    }

    return Safe.runAsync<String?>(null, () async {
      final installId = Telemetry.installId;
      final generation = Telemetry.callGeneration;
      final token = _entitlementCredential();
      if (installId == null || token == null) return null;

      final payload = <String, Object?>{
        'installId': installId,
        'kitVersion': RUNTIME_VERSION,
        'understands': <String>['dissolved'],
      };
      if (integrity != null) payload['integrity'] = integrity;
      // The own-server join (OwnServers): "auto" asks for the list of this
      // project's own servers, by code; "off" says the app switched it off.
      // The list it answers with is bound to this install and project key.
      OwnServers.setHolder(installId, Telemetry.effectiveProjectKey);
      payload['ownServerJoin'] = OwnServers.joinWord;

      // A check-in refused because this copy's credential was REPLACED (another
      // copy of the same install reconnected) renews it once and checks in
      // once more (CredentialRenewal). Every other answer is judged as before.
      final res = await CredentialRenewal.send(
        token,
        (credential) => Transmit.safeTransmit(
          '${RuntimeFlags.apiBase}/entitlements/check',
          payload,
          authToken: credential,
          timeoutMs: 4000,
        ),
      );
      if (RuntimeFlags.disabled || generation != Telemetry.callGeneration ||
          installId != Telemetry.installId) return null;
      if (chaseGeneration != null &&
          (!_chasing || chaseGeneration != _chaseGeneration)) {
        return null;
      }
      final status = res.status;
      if (status == 429) {
        _checkNotBefore = Telemetry.nowMs() + CallRecovery.retryAfter(res);
      }
      final body = res.body;
      if (status < 200 || status >= 300) {
        if (restartProbe) return null;
        if (status == 401 &&
            body != null &&
            body['error'] == 'credentials_cut') {
          final serverReason = body['reason'];
          final reason = serverReason == revoked ||
                  serverReason == unpaid ||
                  serverReason == tampered ||
                  serverReason == paused
              ? serverReason as String
              : revoked;
          final detail =
              body['detail'] is String ? body['detail'] as String : null;
          _store(reason, detail, defaultGraceSeconds, false);
          return reason;
        }
        return null;
      }
      final answer = body?['status'] is String
          ? body!['status'] as String : 'unknown';

      final grace = body?['graceSeconds'] is int
          ? body!['graceSeconds'] as int
          : defaultGraceSeconds;
      final msg = body?['message'] is String ? body!['message'] as String : null;
      final reconnect = answer == active &&
          (Telemetry.disconnected || state()['status'] == paused);
      _store(answer, msg, grace, answer == active);
      // Only an ACTIVE answer carries the list; an absent one keeps the list
      // held, an unreadable one is refused whole.
      if (answer == active) {
        OwnServers.adopt(body?['ownServers']);
      } else {
        OwnServers.clear();
      }
      if (answer == active) restartProbe = false;
      if (answer == 'dissolved') {
        _dissolvedMessage = msg;
        // Dissolved always waits until the next launch, including when an
        // older proxy omitted askAgain: "after-restart".
        final afterRestart = body?['askAgain'] == 'after-restart';
        if (afterRestart || answer == dissolved) await erase();
        return answer;
      }
      if (answer != active) {
        final wait = body?['recheckAfterSeconds'];
        final seconds = wait is num && wait.isFinite ? max(0, wait).toInt() : 0;
        Store.update(key, <String, Object?>{}, (cur) =>
            Map<String, Object?>.from(cur as Map)
              ..['nextCheckAt'] = Telemetry.nowMs() +
                  max(checkIntervalMs, seconds * 1000), true);
      }
      if (reconnect) await Telemetry.reconnectConsent();
      return answer;
    });
  }

  /// An idempotent ladder for the first entitlement answer. Each step
  /// waits for the preceding request, stops immediately on an answer/disable,
  /// and costs no request while registration has not minted a credential.
  static void chaseFirstActivation() {
    Safe.fire(() {
      if (_chasing && !_chaseHadCredential && hasInstallCredential()) {
        stopActivationChase();
      }
      if (RuntimeFlags.disabled || _chasing || isActivated()) return;
      _chaseHadCredential = hasInstallCredential();
      _chasing = true;
      _chaseStep = 0;
      _chaseGeneration++;
      _scheduleChase();
    });
  }

  static void _scheduleChase() {
    if (RuntimeFlags.disabled || isActivated()) {
      stopActivationChase();
      return;
    }
    final step = _chaseStep++;
    final delay = step < _chaseDelaysMs.length
        ? _chaseDelaysMs[step]
        : CallRecovery.delay(step - _chaseDelaysMs.length);
    final generation = _chaseGeneration;
    try {
      _chaseTimer = _chaseScheduler(Duration(milliseconds:
          max(delay, _checkNotBefore - Telemetry.nowMs())), () {
        if (!_chasing || generation != _chaseGeneration) return;
        _chaseTimer = null;
        Safe.fireAsync(() async {
          if (!_chasing || generation != _chaseGeneration) return;
          if (RuntimeFlags.disabled || isActivated()) {
            stopActivationChase();
            return;
          }
          // check() itself refuses to transmit without an install credential.
          await _check(force: true, chaseGeneration: generation);
          if (!_chasing || generation != _chaseGeneration) return;
          if (RuntimeFlags.disabled || isActivated()) {
            stopActivationChase();
          } else {
            _scheduleChase();
          }
        });
      });
    } catch (_) {
      stopActivationChase();
    }
  }

  static void stopActivationChase() {
    _chaseGeneration++;
    Safe.fire(() => _chaseTimer?.cancel());
    _chaseTimer = null;
    _chaseStep = 0;
    _chasing = false;
  }

  /// Test seam.
  static void seedForTests(
    String status, [
    int graceSeconds = defaultGraceSeconds,
  ]) {
    _store(status, null, graceSeconds, status == active);
  }

  static void clear() {
    final answered = isActivated();
    Store.delete(key);
    if (answered) _notify();
  }

  static void _store(
    String status,
    String? message,
    int graceSeconds,
    bool success,
  ) {
    final wasActivated = isActivated();
    final wasActive = isActive();
    final wasVisible = visibleStatus();
    if (!success) unhook();
    if (success) _inert = false;
    Store.update(key, <String, Object?>{}, (cur) {
      final rec = cur is Map
          ? Map<String, Object?>.from(cur)
          : <String, Object?>{};
      rec['status'] = status;
      rec['message'] = message;
      rec['graceSeconds'] = min(maxGraceSeconds, max(0, graceSeconds));
      rec['checkedAt'] = Telemetry.nowMs();
      rec['nextCheckAt'] = success ? 0 : Telemetry.nowMs() + checkIntervalMs;
      if (success) rec['lastSuccessAt'] = Telemetry.nowMs();
      return rec;
    }, true);
    if (!wasActivated ||
        isActive() != wasActive ||
        visibleStatus() != wasVisible) {
      _notify();
    }
  }

  static void setChaseTestHooks({
    List<int>? delaysMs,
    Timer Function(Duration, void Function())? scheduler,
  }) {
    if (delaysMs != null) _chaseDelaysMs = List<int>.of(delaysMs);
    if (scheduler != null) _chaseScheduler = scheduler;
  }

  /// Test-only stand-in for registration handing over (or failing to hand
  /// over) a credential. Pass null to represent no credential.
  static void setInstallCredentialForTests(String? token) {
    _credentialOverrideSet = true;
    _credentialOverride = token;
  }

  static void resetForTests() {
    restartProbe = false;
    _probeRegistration = false;
    _probeCheck = false;
    _dissolvedMessage = null;
    _refusedRead = null;
    _refusedReadToken = null;
    _readRecheckAt = 0;
    Store.writesFrozen = false;
    stoppedUntilRestart = false;
    _inert = false;
    checks.clear();
    measurements.clear();
    _checkNotBefore = 0;
    _hasBeenActive = false;
    stopActivationChase();
    _listeners.clear();
    _chaseDelaysMs = const <int>[1500, 3000, 6000, 12000, 24000];
    _chaseScheduler = (delay, callback) => Timer(delay, callback);
    _credentialOverrideSet = false;
    _credentialOverride = null;
    clear();
  }
}
