import '../core/kill_switch.dart';
import 'dart:math';

import '../core/end_user_consent.dart';
import '../core/store.dart';
import '../core/telemetry.dart';
import '../core/runtime_flags.dart';
import '../integration/nav_tracker.dart';
import '../integration/route_inventory.dart';
import 'pii.dart' show checkNoPii;

const crashPendingKey = 'boosthis:crash-pending:v2';
const crashHistoryKey = 'boosthis:crash-history:v1';
const _day = 86400000;
const _retry = [5000, 30000, 120000, 600000, 1800000];

typedef SealedCrashSubmitter =
    Future<bool> Function(Map<String, Object?> batch);

/// One UI isolate: every mutation reads again, never across an await.
class CrashDelivery {
  static SealedCrashSubmitter? submitter;
  static bool _sending = false;
  static int _step = 0;
  static int _due = 0;
  static String? _run;
  static int _lastHistoryWrite = 0;
  static final Set<String> _said = {};
  static int _generation = 0;
  static int _ladderGeneration = 0;
  static int? nowForTests;

  /// The bool submitter records only the two answers that stop a pass.
  static bool stopPass = false;

  static int get now => nowForTests ?? DateTime.now().millisecondsSinceEpoch;
  static List<Map<String, Object?>> _rows(Object? raw) => raw is List
      ? raw.whereType<Map>().map((v) => Map<String, Object?>.from(v)).toList()
      : [];

  static Map<String, Object?> _read() {
    final raw = Store.getFresh(crashPendingKey, null);
    if (raw is Map) return Map<String, Object?>.from(raw);
    final state = <String, Object?>{'open': [], 'batches': []};
    final old = Store.get('boosthis:crash-pending:v1', null);
    final adopted = <Map<String, Object?>>[];
    for (final entry in _rows(old)) {
      final count = (entry['unsent'] as num?)?.toInt() ?? 0;
      if (count <= 0 || entry['kind'] == 'render') continue;
      final at = (entry['lastSeen'] as num?)?.toInt() ?? now;
      final row = <String, Object?>{
        for (final key in [
          'signature',
          'errorName',
          'kind',
          'redactedFrame',
          'summary',
          'frames',
          'traceId',
          'spanId',
        ])
          if (entry[key] != null) key: entry[key],
        'occurrences': min(count, 100000),
        'countBucket': _bucket(count),
        'occurredAt': at,
        'firstAt': at,
        'partUnknown': 'part-not-tracked',
      };
      adopted.add(row);
      state['history'] = _noteHistory(at, count);
    }
    state['open'] = adopted;
    if (old is List && _write(state)) Store.delete('boosthis:crash-pending:v1');
    return state;
  }

  static bool _write(Map<String, Object?> state) {
    final kept = Store.setDurableVerified(crashPendingKey, state);
    if (!kept && Store.persistenceAllowed) {
      _keepFailed();
    }
    return kept;
  }

  static void _keepFailed() {
    if (Store.hasDurableDirectory) {
      say(
        'write-failed',
        'A crash was captured but could not be written to disk, so it will not survive this process. Check that the Boosthis state directory is writable.',
      );
    } else if (Store.stateFolderOpenToOthers) {
      // Writable, but other accounts can open it, so nothing is kept there.
      // "Give it a writable HOME" would send the developer the wrong way.
      say(
        'storage-not-durable',
        'This app\'s state folder can be opened by other accounts on this computer, so Boosthis keeps nothing in it, and a crash that kills the process cannot be kept for the next launch and will not be reported. Set BOOSTHIS_STATE_DIR to a folder only this account can open.',
      );
    } else {
      say(
        'storage-not-durable',
        'This app has nowhere to write, so a crash that kills the process cannot be kept for the next launch and will not be reported. Give the process a writable HOME or set BOOSTHIS_STATE_DIR.',
      );
    }
  }

  static String _bucket(int n) => n <= 1
      ? '1'
      : n <= 5
      ? '2-5'
      : n <= 20
      ? '6-20'
      : n <= 100
      ? '21-100'
      : '100+';

  // BOOSTHIS_FAILURE_PART_V1: read the observer's current stack, never a last screen.
  static Map<String, Object?> part() {
    if (!NavTracker.observerInstalled) {
      return {'partUnknown': 'part-not-tracked'};
    }
    final raw = NavTracker.currentRoute;
    if (raw == null) return {'partUnknown': 'no-part-open'};
    if (raw.isEmpty) return {'partUnknown': 'part-not-tracked'};
    final label = RouteInventory.safeScreenName(raw);
    return label == null
        ? {'partUnknown': 'part-refused'}
        : {'routeLabel': label};
  }

  static void capture(Map<String, Object?> crash) {
    if (!KillSwitch.isActive() || !EndUserConsentGate.maySend) return;
    final at = now;
    final state = _read();
    final open = _rows(state['open']);
    final item = {
      ...crash,
      ...part(),
      'occurredAt': at,
      'firstAt': at,
      'occurrences': 1,
      'countBucket': '1',
    };
    final match = open.where(
      (v) =>
          v['signature'] == item['signature'] &&
          v['kind'] == item['kind'] &&
          v['routeLabel'] == item['routeLabel'] &&
          v['partUnknown'] == item['partUnknown'],
    );
    if (match.isNotEmpty) {
      final row = match.first;
      final count = min(100000, (row['occurrences'] as int) + 1);
      row.addAll({
        ...item,
        'firstAt': row['firstAt'],
        'occurrences': count,
        'countBucket': _bucket(count),
      });
    } else {
      open.add(item);
    }
    state['open'] = open;
    // History is kept on this same synchronous capture path before host handling.
    state['history'] = _noteHistory(at, 1);
    _write(state);
    restart();
    // A dying phone is not asked to finish an upload.
  }

  static void launch() {
    if (!KillSwitch.isActive()) return;
    if (RuntimeFlags.disabled) return;
    _read();
    _run ??= '${now}-${_id()}';
    historyTick(force: true);
    restart();
  }

  static void restart() {
    _ladderGeneration++;
    _step = 0;
    _due = now + _retry.first;
  }

  /// Borrow the existing uploader tick; no crash timer keeps Dart alive.
  static Future<void> tick() async {
    historyTick();
    if (_due == 0 || now < _due) return;
    final generation = _ladderGeneration;
    await offer();
    if (generation != _ladderGeneration) return;
    if (pending().isEmpty) {
      _due = 0;
      return;
    }
    _step = min(_step + 1, _retry.length - 1);
    _due = now + _retry[_step];
  }

  static Future<void> offer() async {
    if (_sending || RuntimeFlags.disabled) return;
    var state = _read();
    _prune(state);
    if (submitter == null || !EndUserConsentGate.maySend) return;
    final id = Telemetry.installId;
    if (id == null || !Telemetry.hasCredentials) return;
    final open = _rows(state['open']);
    final batches = _rows(state['batches']);
    if (open.isNotEmpty) {
      final taken = open.take(50).toList();
      // Judged once, here, before a retry identity exists, and exactly as each
      // row will go on the wire: a row the privacy check refuses is removed
      // now rather than sealed into a batch that could never be sent.
      final selected = <Map<String, Object?>>[];
      final refused = <Map<String, Object?>>[];
      for (final row in taken) {
        final hit = checkNoPii(_wireRow(row));
        if (hit == null) {
          selected.add(row);
        } else {
          Telemetry.noteRefusedOnDevice(hit, wholeSend: false);
          refused.add(row);
        }
      }
      if (selected.isNotEmpty) {
        batches.add({'deliveryId': _id(), 'installId': id, 'sealedAt': now,
          'crashes': selected});
      }
      state['open'] = open.skip(taken.length).toList();
      state['batches'] = batches;
      if (!_write(state) && Store.persistenceAllowed) return;
      _sayRefusedOnDevice(refused);
    }
    _sending = true;
    final generation = _generation;
    try {
      for (final batch in batches) {
        if (generation != _generation ||
            submitter == null ||
            !EndUserConsentGate.maySend ||
            RuntimeFlags.disabled)
          break;
        if (batch['installId'] != id) {
          refusal('credential-refused', _occurrences(_rows(batch['crashes'])));
          continue;
        }
        final wire = {...batch,
          'crashes': _rows(batch['crashes']).map(_wireRow).toList()};
        wire.remove('sealedAt');
        bool accepted;
        stopPass = false;
        try {
          accepted = await submitter!(wire);
        } catch (_) {
          accepted = false;
          stopPass = true;
          refusal('unreachable', _occurrences(_rows(batch['crashes'])));
        }
        if (accepted &&
            generation == _generation &&
            EndUserConsentGate.maySend &&
            submitter != null) {
          state = _read();
          state['batches'] = _rows(
            state['batches'],
          ).where((v) => v['deliveryId'] != batch['deliveryId']).toList();
          _write(state);
        }
        if (stopPass) break;
      }
    } finally {
      if (generation == _generation) _sending = false;
    }
  }

  static int _occurrences(List<Map<String, Object?>> rows) => rows.fold(
    0,
    (n, row) => n + ((row['occurrences'] as num?)?.toInt() ?? 1),
  );

  /// A kept row as it goes on the wire: everything but `firstAt`, which stays
  /// on the device.
  static Map<String, Object?> _wireRow(Map<String, Object?> row) =>
      <String, Object?>{for (final e in row.entries)
        if (e.key != 'firstAt') e.key: e.value};

  /// A whole sealed batch the kit's own privacy check refused at the send —
  /// one sealed before rows were screened at sealing. It can never be sent,
  /// so it is removed by id like an accepted one, and said as removed: never
  /// held for another offer, never said as Boosthis refusing it.
  static void dropRefusedOnDevice(Object? deliveryId, List<Object?> rows) {
    // forget/consent-off must never be undone by an in-flight response.
    if (EndUserConsentGate.maySend) {
      final state = _read();
      final batches = _rows(state['batches']);
      final kept =
          batches.where((v) => v['deliveryId'] != deliveryId).toList();
      if (kept.length != batches.length) {
        state['batches'] = kept;
        _write(state);
      }
    }
    _sayRefusedOnDevice(_rows(rows));
  }

  /// Crash rows the kit's own privacy check refused, so they were removed
  /// instead of being held: the check would refuse them on every offer, and
  /// an unsendable receipt kept for 30 days is a promise the kit cannot keep.
  static void _sayRefusedOnDevice(List<Map<String, Object?>> rows) {
    if (rows.isEmpty) return;
    final n = _occurrences(rows);
    say('refused-on-device', n == 1
        ? "1 crash occurrence this app kept was not sent: the kit's privacy check found something shaped like personal data in it, so it was removed from this device. This project's crash count is lower than the truth by that many."
        : "$n crash occurrences this app kept were not sent: the kit's privacy check found something shaped like personal data in them, so they were removed from this device. This project's crash count is lower than the truth by that many.");
  }

  static void _prune(Map<String, Object?> state) {
    final dropped = <Map<String, Object?>>[];
    bool keep(Map<String, Object?> row) {
      if (now - (row['occurredAt'] as int) <= 30 * _day) return true;
      dropped.add(row);
      return false;
    }

    state['open'] = _rows(state['open']).where(keep).toList();
    final batches = _rows(state['batches']);
    for (final batch in batches) {
      batch['crashes'] = _rows(batch['crashes']).where(keep).toList();
    }
    state['batches'] = batches
        .where((v) => (v['crashes'] as List).isNotEmpty)
        .toList();
    if (dropped.isEmpty) return;
    _write(state);
    final count = _occurrences(dropped);
    final oldest = dropped.map((v) => v['occurredAt'] as int).reduce(min);
    final day = DateTime.fromMillisecondsSinceEpoch(
      oldest,
      isUtc: true,
    ).toIso8601String().substring(0, 10);
    say(
      'given-up:$oldest:$count',
      count == 1
          ? '1 crash occurrence this app kept was older than the 30 days Boosthis keeps crash receipts for, so it was not sent and has been removed. It happened on $day.'
          : '$count crash occurrences this app kept were older than the 30 days Boosthis keeps crash receipts for, so they were not sent and have been removed. The oldest happened on $day.',
    );
  }

  static String _id() {
    final random = Random.secure();
    return List.generate(
      32,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  static const refusalText = {
    'unreachable': 'Boosthis could not be reached',
    'not-registered': 'this install is not registered with Boosthis',
    'credential-refused': "this install's credential was refused",
    'rate-limited': 'Boosthis is rate-limiting this install',
    'rejected': 'Boosthis rejected the report',
    'server-error': 'Boosthis answered with an error',
    'unknown': 'Boosthis did not accept it and gave no reason we recognise',
  };

  static void refusal(String reason, int count) {
    say(
      'refused:$reason',
      'Boosthis did not accept $count crash occurrence${count == 1 ? '' : 's'} this app reported: ${refusalText[reason] ?? refusalText['unknown']}. They are still held and will be offered again; until they are accepted this project\'s crash count is lower than the truth.',
    );
  }

  static void say(String key, String line) {
    if (!_said.add(key)) return;
    try {
      print('[boosthis] $line');
    } catch (_) {}
  }

  static Map<String, Object?> _history() {
    final raw = Store.getFresh(crashHistoryKey, null);
    final history = raw is Map
        ? Map<String, Object?>.from(raw)
        : <String, Object?>{'runs': [], 'crashes': [], 'runsAtLeast': false};
    // Capture writes this copy atomically WITH the queued crash. If the separate
    // history mirror could not be written, a restart must not lose that evidence.
    final pending = Store.getFresh(crashPendingKey, null);
    final captured = pending is Map ? pending['history'] : null;
    if (captured is Map &&
        ((captured['revision'] as int?) ?? 0) >
            ((history['revision'] as int?) ?? 0)) {
      return Map<String, Object?>.from(captured);
    }
    return history;
  }

  static void _saveHistory(Map<String, Object?> history) {
    final runs = _rows(
      history['runs'],
    ).where((v) => (v['lastSeen'] as int) >= now - _day).toList();
    if (runs.length > 32) {
      history['runsDroppedUntil'] =
          (runs[runs.length - 33]['lastSeen'] as int) + _day;
    }
    history['runsAtLeast'] =
        ((history['runsDroppedUntil'] as int?) ?? 0) >= now;
    history['runs'] = runs.skip(max(0, runs.length - 32)).toList();
    history['crashes'] = _rows(
      history['crashes'],
    ).where((v) => (v['at'] as int) >= now - _day).toList();
    history['revision'] = ((history['revision'] as int?) ?? 0) + 1;
    if (!Store.setDurableVerified(crashHistoryKey, history) &&
        Store.persistenceAllowed &&
        _rows(history['crashes']).isNotEmpty) {
      _keepFailed();
    }
  }

  static Map<String, Object?> _noteHistory(int at, int count) {
    final history = _history();
    history['crashes'] = [
      ..._rows(history['crashes']),
      {'at': at, 'count': count},
    ];
    final runs = _rows(history['runs']);
    for (final run in runs) {
      if (run['id'] == _run) run['lastSeen'] = max(at, run['lastSeen'] as int);
    }
    history['runs'] = runs;
    _saveHistory(history);
    return history;
  }

  static void historyTick({bool force = false}) {
    if (!KillSwitch.isActive()) return;
    if (_run == null || !EndUserConsentGate.maySend) return;
    if (!force && now - _lastHistoryWrite < 60000) return;
    _lastHistoryWrite = now;
    final history = _history();
    final runs = _rows(history['runs']);
    final own = runs.where((v) => v['id'] == _run);
    if (own.isEmpty) {
      runs.add({'id': _run, 'start': now, 'lastSeen': now});
    } else {
      own.first['lastSeen'] = now;
    }
    history['runs'] = runs;
    _saveHistory(history);
  }

  static Map<String, int> reading() {
    final history = _history();
    final from = now - _day;
    final runs = _rows(
      history['runs'],
    ).where((v) => (v['lastSeen'] as int) >= from).toList();
    var observed = 0;
    for (final run in runs) {
      final end = run['id'] == _run ? now : run['lastSeen'] as int;
      observed += max(0, min(end, now) - max(run['start'] as int, from));
    }
    return {
      'crashes': _rows(history['crashes'])
          .where((v) => (v['at'] as int) >= from && (v['at'] as int) <= now)
          .fold(0, (n, v) => n + (v['count'] as int)),
      'windowMin': observed ~/ 60000,
      'runsInWindow': runs.length,
      'runsAtLeast': ((history['runsDroppedUntil'] as int?) ?? 0) >= now
          ? 1
          : 0,
    };
  }

  static List<Map<String, Object?>> pending() {
    final state = _read();
    return [
      ..._rows(state['open']),
      for (final batch in _rows(state['batches'])) ..._rows(batch['crashes']),
    ];
  }

  static void forget() {
    reset();
    Store.delete(crashPendingKey);
    Store.delete(crashHistoryKey);
    Store.delete('boosthis:crash-pending:v1');
  }

  static void reset({bool keepSubmitter = false}) {
    _generation++;
    if (!keepSubmitter) submitter = null;
    _sending = false;
    stopPass = false;
    _run = null;
    _due = 0;
    _step = 0;
    _ladderGeneration++;
    _lastHistoryWrite = 0;
    _said.clear();
    nowForTests = null;
  }
}
