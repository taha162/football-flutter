/// Background jobs — what a Flutter app tells Boosthis about the work it runs
/// when nobody is looking at it, under the name the app gave that work.
///
/// WHY THIS EXISTS. Workmanager, background fetch and the app's own syncs run
/// the app's own Dart with no screen open. This kit could not say WHICH job
/// ran, or that one ran at all — so a nightly sync that quietly stopped looked
/// exactly like one that never existed. Each finished run is now filed by
/// name, on the same terms as every other kit's jobs, so it reaches the
/// project's list of jobs and the back half of the map.
///
/// WHAT IS REPORTED, AND NOTHING ELSE. Four facts per run: the job's own name,
/// how long ago it finished, how long it took, and whether it succeeded. No
/// input, output, arguments, tags or error detail — there is no field for
/// them here, on the wire, or on the server.
///
/// THE NAME IS SCREENED, NEVER RESHAPED. [checkJobName] is the server's own
/// rule: a name longer than [maxJobName], or one carrying an email address, a
/// token, an IP address, a phone number, a UUID or a run of six or more
/// digits, is refused here — counted, and said once per rule in the app's log
/// without the name — rather than shortened or sent. Spaces are fine:
/// "queue drain" is a name.
///
/// TIME IS RELATIVE ON PURPOSE. A run reports `finishedAgoMs`, an age, never a
/// wall-clock time, so a phone whose clock is set wrong still files the run on
/// the right day: the finish and the upload are read from the same clock. A
/// run that waited past the server's seven-day ceiling is dropped and
/// counted, never re-dated onto a day it did not run.
///
/// WHEN IT IS SENT. A finished run asks for an upload straight away, at most
/// one every [eagerFlushGapMs], because a phone may stop a background isolate
/// soon after its work returns. Whatever is still held rides the uploader's
/// tick every [jobFlushMs] and the moment the app leaves the screen. A
/// background isolate that is about to return awaits `Boosthis.flushJobRuns()`
/// so nothing it measured is left behind.
///
/// ALWAYS-ON, LIKE CRASHES. A developer must be told a nightly job stopped
/// whether or not they turned on sharing, so job runs ride the entitlement
/// gate, the registration credential and the end user's own permission — but
/// not the meter-sharing switch.
///
/// NO COUNT LINES. A phone's background jobs run at most every fifteen minutes
/// (Workmanager's own floor), so [maxBufferedJobRuns] held runs is days of
/// failed uploads; past it the OLDEST run is given up and counted.
///
/// NO RHYTHM IS DECLARED. A job is judged against a rhythm only when one was
/// declared, on the job's page. Workmanager's `frequency` is a floor the OS
/// may stretch for hours, so it is not read as one.
///
/// THE KIT IS A GUEST. Nothing here throws into the host or waits on the
/// network on the caller's stack.
library;

import 'dart:async';
import 'dart:math' as math;

import '../observers/pii.dart' show checkJobName, maxJobName;
import 'kill_switch.dart';
import 'line_sink.dart';
import 'safe.dart';
import 'telemetry.dart';

/// Send one batch of runs. Returns the runs accepted, [JobReporter.retry] when
/// the batch did not arrive for a reason that can pass, or
/// [JobReporter.refused] when it would be refused again.
typedef JobRunSubmitter =
    Future<int> Function(List<Map<String, Object?>> runs);

class _HeldRun {
  _HeldRun(this.job, this.finishedAtMs, this.durationMs, this.ok);
  final String job;
  final int finishedAtMs;
  final int durationMs;
  final bool ok;
}

class JobReporter {
  JobReporter._();

  /// Most runs one upload carries — the server's own batch bound.
  static const int maxJobRunBatch = 50;

  /// Most runs held while uploads keep failing.
  static const int maxBufferedJobRuns = 200;

  /// The oldest a run may be when it is sent, and the longest it may have
  /// taken: a week, the server's own ceiling on both.
  static const int maxJobMs = 604800000;

  /// The regular upload cadence, read on the uploader's tick.
  static const int jobFlushMs = 30000;

  /// The least time between two uploads a finished run asks for itself.
  static const int eagerFlushGapMs = 5000;

  /// A submitter's answer: did not arrive, keep the batch.
  static const int retry = -1;

  /// A submitter's answer: refused for its shape, here or by the server.
  static const int refused = -2;

  /// Bounded: a name built from a value is exactly the unbounded input.
  static const int maxRefusedNamesTracked = 50;

  static JobRunSubmitter? _submitter;
  static bool Function() _authorized = () => false;
  static final List<_HeldRun> _buffer = <_HeldRun>[];
  static int _lost = 0;
  static int _generation = 0;
  static bool _inFlight = false;
  static bool _flushScheduled = false;
  static int? _lastFlushAtMs;
  static bool _automaticFlush = true;

  static int _nameRefusedRuns = 0;
  static final Set<int> _nameRefusedNames = <int>{};
  static final Set<String> _saidRules = <String>{};

  /// Wire the sender and the always-on gate. A null submitter lets every held
  /// run go: nothing can send them.
  static void configure({
    required JobRunSubmitter? submitter,
    required bool Function() authorized,
  }) {
    _submitter = submitter;
    _authorized = authorized;
    if (submitter == null) clear();
  }

  static bool get hasSubmitter => _submitter != null;

  /// Runs held, waiting for an upload.
  static int get pendingJobRunCount => _buffer.length;

  /// Runs given up: aged out, pushed past the cap, too long to describe, or
  /// refused for good. A count, so a gap in a job's history has a number.
  static int get lostJobRuns => _lost;

  /// Runs refused for their name, and how many distinct names that was.
  static ({int runs, int names}) get jobNameRefusals =>
      (runs: _nameRefusedRuns, names: _nameRefusedNames.length);

  static int _now() => Telemetry.nowMs();

  /// File one finished run of a named background job. Screens the name, holds
  /// the run, asks for an upload and returns whether the run was kept. Never
  /// throws.
  ///
  /// [finishedAgoMs] is for a run whose bookkeeping is written after the
  /// fact; leave it at 0 for a run that has just finished.
  static bool reportJobRun({
    required String? job,
    required int durationMs,
    required bool ok,
    int finishedAgoMs = 0,
  }) {
    return Safe.run<bool>(false, () {
      // Nothing in this isolate could ever send the run: hold nothing.
      if (_submitter == null) return false;
      if (!KillSwitch.isActive()) return false;
      final name = job?.trim() ?? '';
      // The server's own screen, at the one door every run comes through.
      // Counted and said once per rule rather than dropped in silence: a run
      // refused here makes the job vanish entirely.
      final rule = checkJobName(name);
      if (rule != null) {
        noteNameRefused(name, rule);
        return false;
      }
      // A run longer than the server can store is not one this kit can
      // describe truthfully: counted, never clamped to a week it did not take.
      if (durationMs < 0 || durationMs > maxJobMs) {
        _lost += 1;
        return false;
      }
      final ago = math.min(maxJobMs, math.max(0, finishedAgoMs));
      _buffer.add(_HeldRun(name, _now() - ago, durationMs, ok));
      while (_buffer.length > maxBufferedJobRuns) {
        _buffer.removeAt(0);
        _lost += 1;
      }
      _requestEagerFlush();
      return true;
    });
  }

  /// Ask for an upload now, unless one is queued or on the wire, or the last
  /// began less than [eagerFlushGapMs] ago. A burst of runs asks for one
  /// upload, and a slow server is never sent a second while the first is out.
  static void _requestEagerFlush() {
    if (!_automaticFlush || _submitter == null) return;
    if (_flushScheduled || _inFlight) return;
    final last = _lastFlushAtMs;
    if (last != null && _now() - last < eagerFlushGapMs) return;
    _flushScheduled = true;
    Timer.run(() {
      _flushScheduled = false;
      unawaited(flush());
    });
  }

  /// The regular cadence, from the uploader's tick: every [jobFlushMs], and
  /// always as the app leaves the screen.
  static Future<int> flushIfDue({bool exiting = false}) {
    if (_buffer.isEmpty) return Future<int>.value(0);
    final last = _lastFlushAtMs;
    final due = exiting || last == null || _now() - last >= jobFlushMs;
    return due ? flush() : Future<int>.value(0);
  }

  /// Send up to one batch, off the caller's stack. Returns the runs the
  /// server accepted.
  ///
  /// A batch that did not arrive for a reason that can pass is put back, so
  /// nothing is sent twice and nothing is lost; one refused for its shape is
  /// let go and counted, because it would be refused again. While the gate is
  /// shut — not registered yet, the end user's permission not given — the
  /// runs wait; a lock lets them go through [clear].
  static Future<int> flush() {
    return Safe.runAsync<int>(0, () async {
      final submitter = _submitter;
      if (submitter == null || _inFlight || _buffer.isEmpty) return 0;
      if (!KillSwitch.isActive() || !_authorized()) return 0;
      final now = _now();
      _inFlight = true;
      _lastFlushAtMs = now;
      final generation = _generation;
      final take = math.min(maxJobRunBatch, _buffer.length);
      final taken = _buffer.sublist(0, take);
      _buffer.removeRange(0, take);
      final held = <_HeldRun>[];
      final wire = <Map<String, Object?>>[];
      for (final r in taken) {
        // A wall clock that stepped back makes a run look newer than now,
        // which is the clock's fault and not the run's: read as just finished.
        final ago = math.max(0, now - r.finishedAtMs);
        if (ago > maxJobMs) {
          _lost += 1;
          continue;
        }
        held.add(r);
        wire.add(<String, Object?>{
          'job': r.job,
          'finishedAgoMs': ago,
          'durationMs': r.durationMs,
          'ok': r.ok,
        });
      }
      if (wire.isEmpty) {
        _inFlight = false;
        return 0;
      }
      var answer = retry;
      try {
        answer = await submitter(wire);
      } catch (_) {
        answer = retry;
      } finally {
        _inFlight = false;
      }
      // A clear that landed while the batch was on the wire keeps it gone.
      if (generation != _generation) return answer > 0 ? answer : 0;
      if (answer == retry) {
        _buffer.insertAll(0, held);
        while (_buffer.length > maxBufferedJobRuns) {
          _buffer.removeAt(0);
          _lost += 1;
        }
        return 0;
      }
      if (answer == refused || answer < 0) {
        _lost += held.length;
        return 0;
      }
      // A backlog past one batch leaves in the next upload, not the next tick.
      if (_buffer.isNotEmpty && _automaticFlush) {
        _flushScheduled = true;
        Timer.run(() {
          _flushScheduled = false;
          unawaited(flush());
        });
      }
      return answer;
    });
  }

  /// Send everything held, batch after batch, for a background isolate that
  /// is about to return. Stops at the first batch that does not leave, so a
  /// dead network costs one attempt, not a loop. Returns the runs accepted.
  static Future<int> flushAll() {
    return Safe.runAsync<int>(0, () async {
      var accepted = 0;
      // A batch already on the wire is waited for, so its answer is known
      // before the isolate returns.
      for (var waited = 0; _inFlight && waited < 100; waited++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      while (_buffer.isNotEmpty) {
        final before = _buffer.length;
        final sent = await flush();
        accepted += sent;
        if (_buffer.length >= before) break;
      }
      return accepted;
    });
  }

  // ── Refused names: counted, said once per rule, never echoed ────────────

  /// Record one run refused for its NAME, and say so once per rule.
  ///
  /// The name is never printed. It is precisely the string a VALUE rule
  /// matched — an email address, a token, a customer id — so printing it would
  /// copy that value into the app's log in order to explain that it must not
  /// travel. What is printed is the rule and the length.
  static void noteNameRefused(String name, String rule) {
    _nameRefusedRuns += 1;
    if (_nameRefusedNames.length < maxRefusedNamesTracked) {
      _nameRefusedNames.add(_fingerprint(name));
    }
    if (!_saidRules.add(rule)) return;
    final String why;
    if (rule == '~empty-label') {
      why = 'a job needs a name, and this one is empty. Name it where you '
          "wrap it: Boosthis.trackJob('nightly-sync', ...).";
    } else if (rule == '~over-length') {
      why = 'its name is ${name.length} characters, and a job name must be '
          '$maxJobName or fewer. It is refused rather than shortened, because '
          'two names cut to the same $maxJobName characters would be filed as '
          'one job, and a shortened name would be screened with its tail '
          'already gone.';
    } else {
      why = 'its name (${name.length} characters) matched $rule, so it reads '
          'as something built out of a value rather than a label. Spaces are '
          'fine — "queue drain" is a name. An email address, a token, an IP '
          'address, a phone number, a UUID or a run of six or more digits is '
          'not.';
    }
    final unprinted = rule == '~empty-label'
        ? ''
        : ' The name itself is deliberately not printed — it is exactly the '
              'string that must not travel, and your logs are somewhere it '
              'would travel to.';
    KitLineSink.say(
      '[boosthis] Boosthis is not filing a background job run: $why '
      'The job will not appear in the project\'s list of jobs: it is not '
      'late, and it is not "never reported"; it does not exist there.'
      '$unprinted',
    );
  }

  static int _fingerprint(String name) {
    var h = 5381;
    for (final unit in name.codeUnits) {
      h = ((h * 33) ^ unit) & 0xffffffff;
    }
    return h;
  }

  /// Let every held run go (a lock, an erase, a withdrawn permission, or a
  /// submitter unwired). Bumps the generation so an upload that answers after
  /// the clear cannot put its runs back.
  static void clear() {
    _buffer.clear();
    _generation += 1;
    _flushScheduled = false;
  }

  static void resetForTests() {
    _submitter = null;
    _authorized = () => false;
    _buffer.clear();
    _lost = 0;
    _generation += 1;
    _inFlight = false;
    _flushScheduled = false;
    _lastFlushAtMs = null;
    _automaticFlush = false;
    _nameRefusedRuns = 0;
    _nameRefusedNames.clear();
    _saidRules.clear();
  }

  /// Test seam: let a finished run ask for its own upload, as it does in an
  /// app.
  static void setAutomaticFlushForTests(bool on) {
    _automaticFlush = on;
  }
}
