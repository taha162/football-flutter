import 'dart:convert' show utf8;
import 'dart:io';
import 'dart:typed_data';

import 'desktop_state.dart';
import 'json.dart';
import 'runtime_flags.dart';
import 'safe.dart';

/// Cross-restart state.
///
/// Flutter runs one long-lived UI isolate, so the PRIMARY backend is an
/// in-memory map that is the source of truth for the life of the process. It
/// persists to a per-app directory on disk for the handful of things that must
/// outlive a restart (install id, tokens, consent, kill-switch cache, cadence
/// stamps). Disk is a durability layer, NOT the hot path.
///
/// SCOPE IS PER APPLICATION, never machine-wide and never per kit copy. The
/// scope key is derived from the HOST app path (the documents/support dir the
/// adapter hands in, a desktop app's own executable, or an explicit
/// `BOOSTHIS_PROJECT_ROOT`), the same way the sibling kits hash a project root
/// — never the kit's own source path, and never the folder a desktop app was
/// started from. See [useDesktopAppFolder].
///
/// GUEST SAFETY: a read-only or absent filesystem degrades to "no disk
/// persistence", never to an exception in the host. Writes flush to the OS but
/// NEVER fsync on the hot path — measurements are disposable, the host's frame
/// budget is not.
///
/// CREDENTIALS ON DISK. The scope directory's name is a truncated hash of the
/// host app path — public information, never a secret — and the files inside it
/// hold this install's bearer credentials: the delete token authorizes ingest
/// and forget, the read token authorizes reads of this install's private
/// telemetry. On a phone the app container is already private, but the package
/// falls back to the SYSTEM TEMP directory when no app state path is handed in,
/// which is exactly what a CLI or shared-host integration gets — and on a
/// shared Unix host that hands both tokens to every other local account. A
/// Flutter desktop app gets the person's application-data folder instead, and
/// that is a folder the kit chose too: it is judged by the same rule.
///
/// Dart cannot fix that by tightening the directory: `dart:io` exposes a file's
/// mode but has no way to SET one, and both ways round that are closed to this
/// kit. Reaching `chmod(2)` through `dart:ffi` would re-open the silent-sensor
/// blind spot this kit is exempt from precisely because it loads nothing at
/// runtime, and spawning `/bin/chmod` costs a process per write and is
/// forbidden on iOS. So the kit does the half it can — it READS, and declines
/// to persist credentials it can see are reachable by other local accounts. See
/// [_prepareDir] for the rule and why it is not simply "must be 0700".
class Store {
  /// Dissolution freezes writes after the sticky marker has been saved.
  static bool writesFrozen = false;
  Store._();

  static const String dirPrefix = 'boosthis-';
  static final RegExp _keySanitize = RegExp(r'[^A-Za-z0-9._-]');

  /// Traversal bits for group and other (0o011). A directory that grants
  /// NEITHER cannot be walked into by anyone but its owner, whatever the modes
  /// deeper inside it are.
  static const int _othersTraverse = 0x9; // 0o011

  static final Map<String, Object?> _mem = <String, Object?>{};
  /// Durable half of the end-user gate. Keep this in the store leaf so the
  /// state machine can sweep it without a module cycle.
  static bool _persistenceAllowed = true;
  static void setPersistenceAllowed(bool allowed) => _persistenceAllowed = allowed;
  static bool get persistenceAllowed => _persistenceAllowed;
  static String? _scopeDir;
  static bool _scopeDirPrivate = false;
  static bool _scopeDirOpen = false;
  static bool _scopeInDesktopFolder = false;
  static String? _scopeKey;
  static String? _hostAppPath;
  static bool _desktopApp = false;
  static String? _desktopExecutable;
  static bool _desktopFromOutside = false;

  // Test seams. Production never sets these.
  static String? _osForTests;
  static Map<String, String>? _environmentForTests;
  static void Function(File file, List<int> bytes, bool flush)? _writeForTests;
  static void Function(File from, String to)? _renameForTests;
  static void Function(Duration pause)? _pauseForTests;
  static void Function(FileSystemEntity entity)? _deleteForTests;

  /// Declared by the adapter/test: the host app's own documents/support
  /// directory. Resolved-once — only the first non-empty value is honoured.
  static void setHostAppPath(String? path) {
    if (path == null || path.isEmpty) return;
    _hostAppPath ??= path;
  }

  /// The host app path the adapter declared, if any. Read by observers that
  /// need to know whether the HOST named this location or the kit fell back to
  /// one of its own — a kit-chosen temp directory is not the app's store.
  static String? get hostAppPath => _hostAppPath;

  /// Declared by the Flutter adapter on Windows, macOS and Linux, and by a kit
  /// tool running outside the app once it is told which app to read: this is a
  /// desktop app, so when nothing names a folder, keep its state in the
  /// person's application-data folder for this system, in a folder named from
  /// the app's own executable ([executable], else this process's own).
  ///
  /// A desktop app has no folder of its own to hand over the way a phone app
  /// does, and the folder it was started from is wherever it happened to
  /// start: Program Files on Windows, the root of the disk for a macOS app
  /// opened from Finder. Where that could not be written every launch was a
  /// new install; where it could, the kit's folder appeared there.
  ///
  /// A folder the host names still wins (BOOSTHIS_STATE_DIR, or one passed to
  /// [setHostAppPath]), and BOOSTHIS_PROJECT_ROOT still names the app. Safe to
  /// call more than once; the first executable named is the one kept.
  ///
  /// [fromOutside] is for a kit tool reading the app from outside it. The app
  /// may have kept its state in more than one place the tool cannot tell
  /// apart from the path it was given — a macOS app in the App Sandbox, or
  /// one macOS ran from a randomised copy (see [DesktopState.outsidePlaces])
  /// — so the tool reads whichever of those places was written most
  /// recently, and the first when none exists yet.
  static void useDesktopAppFolder(
      {String? executable, bool fromOutside = false}) {
    final named =
        executable != null && executable.isNotEmpty ? executable : null;
    final newlyOutside = fromOutside && !_desktopFromOutside;
    _desktopFromOutside = _desktopFromOutside || fromOutside;
    if (!newlyOutside &&
        _desktopApp &&
        (named == null || _desktopExecutable != null)) {
      return;
    }
    _desktopApp = true;
    _desktopExecutable ??= named;
    // Anything that asked before this declaration was given the folder this
    // declaration exists to leave behind, so the next use asks again.
    _scopeDir = null;
    _scopeDirPrivate = false;
    _scopeDirOpen = false;
    _scopeInDesktopFolder = false;
    _scopeKey = null;
  }

  /// What a kit tool started with `--desktop-app=<path>` does: read the state
  /// of the desktop app at [named], taking the path as the app itself sees
  /// its executable — absolute, with links resolved — and looking in every
  /// place the app may have kept its state ([useDesktopAppFolder] with
  /// `fromOutside`). False when [named] is not on this machine; the folder
  /// that path would use is read all the same.
  static bool useDesktopAppFromOutside(String named) {
    final entity = File(named).absolute;
    var executable = entity.path;
    var found = false;
    try {
      executable = entity.resolveSymbolicLinksSync();
      found = true;
    } catch (_) {
      found = false;
    }
    useDesktopAppFolder(executable: executable, fromOutside: true);
    return found;
  }

  /// True when this run's state folder is the desktop default: the person's
  /// application-data folder, which is where a desktop app keeps its own files
  /// too — not the system temp folder the kit falls back to.
  static bool get inDesktopDataFolder {
    Safe.run<String?>(null, dir);
    return _scopeInDesktopFolder;
  }

  /// True when this run's state folder was refused because other accounts on
  /// this machine can walk into it, not because it could not be written. The
  /// two need different words: one is fixed by a writable folder, the other
  /// only by a folder no other account can open.
  static bool get stateFolderOpenToOthers {
    Safe.run<String?>(null, dir);
    return _scopeDirOpen;
  }

  static String _os() =>
      _osForTests ?? Safe.run<String>('', () => Platform.operatingSystem);

  static Map<String, String> _environment() =>
      _environmentForTests ??
      Safe.run<Map<String, String>>(
          const <String, String>{}, () => Platform.environment);

  static bool get _isPhone {
    final os = _os();
    return os == 'android' || os == 'ios';
  }

  static bool get _desktopDeclared =>
      _desktopApp && DesktopState.systems.contains(_os());

  /// The path the scope key is hashed from — never the kit's own source path.
  /// Precedence: BOOSTHIS_PROJECT_ROOT, else adapter host path, else a desktop
  /// app's own executable, else cwd, else the temp dir.
  static String hostRoot() {
    final override = RuntimeFlags.projectRoot;
    if (override != null && override.isNotEmpty) return _trimSep(override);
    if (_hostAppPath != null && _hostAppPath!.isNotEmpty) {
      return _trimSep(_hostAppPath!);
    }
    if (_desktopDeclared) {
      final root = Safe.run<String?>(
          null,
          () => DesktopState.appRoot(
              _os(),
              _desktopExecutable ?? Platform.resolvedExecutable,
              _environment(),
              read: _readSmallBytes));
      if (root != null && root.isNotEmpty) return _trimSep(root);
    }
    final cwd = Safe.run<String?>(null, () => Directory.current.path);
    if (cwd != null && cwd.isNotEmpty) return _trimSep(cwd);
    final tmp = Safe.run<String?>(null, () => Directory.systemTemp.path);
    return _trimSep(tmp ?? '.');
  }

  static String _trimSep(String p) => p.replaceAll(RegExp(r'[/\\]+$'), '');

  /// The bytes of a small file, or null: what [DesktopState.appRoot] reads a
  /// macOS bundle's `Info.plist` with. An oversized file, or one that is not
  /// there, is null, never a throw.
  static List<int>? _readSmallBytes(String path) =>
      Safe.run<List<int>?>(null, () {
        final f = File(path);
        if (!f.existsSync() || f.lengthSync() > (1 << 20)) return null;
        return f.readAsBytesSync();
      });

  /// Where a kit tool reading a desktop app from OUTSIDE it finds the app's
  /// folder: of the places the app may have kept it, the one written most
  /// recently, else the first. Null when something else names the app
  /// (BOOSTHIS_PROJECT_ROOT, or a host path) or there is nothing to go on.
  static DesktopPlace? _outsidePlace() {
    final override = RuntimeFlags.projectRoot;
    if (override != null && override.isNotEmpty) return null;
    if (_hostAppPath != null && _hostAppPath!.isNotEmpty) return null;
    final places = DesktopState.outsidePlaces(
        _os(),
        _desktopExecutable ?? Platform.resolvedExecutable,
        _environment(),
        read: _readSmallBytes);
    if (places.isEmpty) return null;
    var best = places.first;
    var bestAt = -1;
    for (final place in places) {
      final at = _lastWritten(_folderIn(place));
      if (at > bestAt) {
        best = place;
        bestAt = at;
      }
    }
    return best;
  }

  static String _folderIn(DesktopPlace place) =>
      '${_trimSep(place.dataFolder)}${Platform.pathSeparator}$dirPrefix'
      '${_sha1Hex(_trimSep(place.appRoot)).substring(0, 16)}';

  /// When anything in [d] was last written, in milliseconds; -1 when it is
  /// not a folder (a link is not one), so a place nothing was kept in never
  /// wins. Looks at a bounded number of entries.
  static int _lastWritten(String d) => Safe.run<int>(-1, () {
        if (FileSystemEntity.typeSync(d, followLinks: false) !=
            FileSystemEntityType.directory) {
          return -1;
        }
        var newest = FileStat.statSync(d).modified.millisecondsSinceEpoch;
        var seen = 0;
        for (final entry in Directory(d).listSync(followLinks: false)) {
          if (++seen > 256) break;
          if (entry is! File) continue;
          final at = entry.statSync().modified.millisecondsSinceEpoch;
          if (at > newest) newest = at;
        }
        return newest;
      });

  /// 16-hex-char scope key = SHA1(hostRoot)[0..16], identical in shape to the
  /// sibling kits (Ruby Digest::SHA1 / .NET SHA1, truncated to 16).
  static String scopeKey() =>
      _scopeKey ??= _sha1Hex(hostRoot()).substring(0, 16);

  /// Directory holding this app's durable state files. Read-only/full FS
  /// degrades to no-disk, never an exception.
  static String dir() {
    final cached = _scopeDir;
    if (cached != null) return cached;
    // Did the HOST name this location, or did the kit pick one itself? Only a
    // folder the kit picked gets judged and refused — see [_prepareDir]. That
    // includes a desktop app's application-data folder: the kit chose it.
    final hostChosen = RuntimeFlags.stateDir ?? _hostAppPath;
    final outside = hostChosen == null && _desktopDeclared && _desktopFromOutside
        ? Safe.run<DesktopPlace?>(null, _outsidePlace)
        : null;
    if (outside != null) {
      _scopeKey = _sha1Hex(_trimSep(outside.appRoot)).substring(0, 16);
    }
    final desktopBase = outside?.dataFolder ??
        (hostChosen == null && _desktopDeclared
            ? Safe.run<String?>(
                null, () => DesktopState.dataFolder(_os(), _environment()))
            : null);
    final base = hostChosen ??
        desktopBase ??
        Safe.run<String?>(null, () => Directory.systemTemp.path) ??
        '.';
    final d =
        '${_trimSep(base)}${Platform.pathSeparator}$dirPrefix${scopeKey()}';
    _scopeInDesktopFolder = desktopBase != null;
    _scopeDirPrivate = Safe.run<bool>(
        false, () => _prepareDir(d, hostChosen != null || _isPhone));
    return _scopeDir = d;
  }

  /// The scope directory ONLY when it is safe to keep this install's tokens in.
  /// Every durable read and write goes through this; null switches disk off for
  /// the run. State we refuse to write is also state we must not read back —
  /// otherwise a directory another account pre-created at the predictable path
  /// becomes a way to feed the kit someone else's install id and tokens.
  static String? _durableDir() {
    if (!_persistenceAllowed) return null;
    final d = dir();
    return _scopeDirPrivate ? d : null;
  }

  static bool get hasDurableDirectory => _durableDir() != null;

  /// The primary backing store is always the in-process memory map.
  static String backend() => 'memory';

  /// Can durable state survive a restart? False also covers a scope directory
  /// other local accounts can reach — credentials are never written into one,
  /// so there is nothing durable to promise.
  static bool writable() {
    return Safe.run<bool>(false, () {
      final d = _durableDir();
      if (d == null) return false;
      final probe =
          File('$d${Platform.pathSeparator}.boosthis-probe-$pid.tmp');
      probe.writeAsStringSync('');
      probe.deleteSync();
      return true;
    });
  }

  /// Where a key's file lives when the directory may hold credentials. Null
  /// switches disk off — see [_durableDir].
  static String? _pathFor(String key) {
    final d = _durableDir();
    if (d == null) return null;
    return '$d${Platform.pathSeparator}${_fileNameFor(key)}';
  }

  /// Where a key's file lives whatever the directory's permissions are. Used by
  /// removal only — sweeping a directory we refuse to write into is still right.
  static String _anyPathFor(String key) =>
      '${dir()}${Platform.pathSeparator}${_fileNameFor(key)}';

  static String _fileNameFor(String key) =>
      '${key.replaceAll(_keySanitize, '_')}.json';

  // ── may this directory hold credentials? ──────────────────────────────

  /// Decide whether [d] may hold this install's delete and read tokens.
  ///
  /// The rule is NOT "the directory must be 0700", because Dart cannot make it
  /// so and because a 0755 directory is not automatically exposed. What matters
  /// is whether another local account can WALK to it: a state file is only
  /// reachable if every directory on the way in grants group or other traversal.
  /// One component that grants neither shuts the whole path — which is how a
  /// 0755 scope directory inside a private per-user temp (macOS `$TMPDIR`) or
  /// inside an app's own container stays private with no chmod anywhere.
  ///
  /// Two things are refused outright:
  ///
  ///   * a SYMLINK at the predictable path. It leads somewhere the kit never
  ///     chose, which is the cheapest way for another account to have the
  ///     tokens written where it can read them.
  ///   * a scope directory the kit picked ITSELF — the system-temp fallback a
  ///     CLI or shared-host integration gets, or the application-data folder
  ///     a desktop app gets — that other accounts can walk into, judged where
  ///     it really is (see [_openToOthers]). There the tokens stay in memory
  ///     for the run instead.
  ///
  /// A location the HOST named ([RuntimeFlags.stateDir] or the app container
  /// handed to [setHostAppPath]) is used as before when the walk says it is
  /// reachable. Those permissions are the host's to set, and second-guessing
  /// them would cost every phone install its durable state: an iOS container is
  /// isolated by the sandbox rather than by POSIX modes, and its path is
  /// traversable by design.
  ///
  /// Windows has no POSIX modes, so the walk is skipped there — but the link
  /// check is not. A link or junction at the predictable path still leads
  /// wherever it points, on every system.
  static bool _prepareDir(String d, bool hostChosen) {
    _scopeDirOpen = false;
    final dirObj = Directory(d);
    if (!dirObj.existsSync()) {
      Safe.fire(() => dirObj.createSync(recursive: true));
    }
    if (!dirObj.existsSync()) return false;
    if (Safe.run<bool>(false, () => FileSystemEntity.isLinkSync(d))) {
      return false;
    }
    final usable = hostChosen || !_posixModes || !_openToOthers(d);
    _scopeDirOpen = !usable;
    if (usable) Safe.fire(() => _sweepLeftovers(dirObj));
    return usable;
  }

  /// A temporary file a run left behind when it died between writing and
  /// renaming — never one another window of this app is writing right now,
  /// which is younger than this.
  static const Duration _leftoverAge = Duration(minutes: 1);

  static final RegExp _leftoverName =
      RegExp(r'^(?:.+\.json\.|\.boosthis-probe-)\d+\.tmp$');

  static void _sweepLeftovers(Directory dirObj) {
    final cutoff = DateTime.now().subtract(_leftoverAge);
    for (final entry in dirObj.listSync(followLinks: false)) {
      if (entry is! File) continue;
      final name = entry.uri.pathSegments.last;
      if (!_leftoverName.hasMatch(name)) continue;
      Safe.fire(() {
        if (entry.statSync().modified.isBefore(cutoff)) entry.deleteSync();
      });
    }
  }

  /// Can an account other than the owner reach [d]? True only when every
  /// directory from [d] up to the filesystem root grants group or other
  /// traversal. Group membership is treated as hostile, which is the
  /// conservative reading on a shared host.
  ///
  /// The walk starts from where [d] really is, never from the path as
  /// written. Read as written, a private home whose `.local/share` is a link
  /// into a tree other accounts can walk would pass at the home, while the
  /// tokens landed in that tree; resolved first, the walk judges the target's
  /// own parents. A path that cannot be resolved is judged open. The walk is
  /// bounded, so a pathological path never spins the host's isolate.
  static bool _openToOthers(String d) {
    return Safe.run<bool>(true, () {
      var cur = Directory(d).resolveSymbolicLinksSync();
      for (var depth = 0; depth < 64; depth++) {
        final stat = FileStat.statSync(cur);
        if (stat.type == FileSystemEntityType.notFound) return true;
        if (stat.mode & _othersTraverse == 0) return false;
        final parent = Directory(cur).parent.path;
        if (parent == cur) return true;
        cur = parent;
      }
      return true;
    });
  }

  /// Windows has no POSIX modes, so the reachability walk is skipped there
  /// rather than refusing every directory. The link refusal still applies.
  static bool get _posixModes => _os() != 'windows';

  /// Read a value. Corrupt disk state is treated as absent, never a throw.
  static Object? get(String key, [Object? fallback]) {
    if (RuntimeFlags.disabled) return fallback;
    return Safe.run<Object?>(fallback, () {
      if (_mem.containsKey(key)) return _deepDup(_mem[key]);
      final val = _readDisk(key);
      return val ?? fallback;
    });
  }

  /// Write a value. Memory always holds it; [durable] also flushes to disk.
  /// Crash mutations must re-read the current durable value, not an upload's copy.
  static Object? getFresh(String key, [Object? fallback]) {
    return Safe.run<Object?>(fallback, () {
      final disk = _readDisk(key);
      if (disk != null) _mem[key] = _deepDup(disk);
      return _deepDup(_mem[key] ?? fallback);
    });
  }

  static void set(String key, Object? value, {bool durable = false}) {
    if (RuntimeFlags.disabled || writesFrozen) return;
    Safe.fire(() {
      _mem[key] = _deepDup(value);
      if (durable) _writeDisk(key, value);
    });
  }

  /// Read-modify-write; single UI isolate, so no cross-thread lock needed.
  ///
  /// TWO CALL SHAPES are accepted so every sibling group's existing call sites
  /// compile against one Store:
  ///   • `update(key, fn, fallback: seed)`  — mutator is the 2nd positional
  ///   • `update(key, seed, fn)`            — seed is the 2nd positional, the
  ///                                          mutator is the 3rd
  /// They are told apart at runtime: when the 2nd positional is itself a
  /// function it is the mutator (shape 1); otherwise it is the seed and the 3rd
  /// positional is the mutator (shape 2). The seed is the value handed to the
  /// mutator when the key is currently absent.
  static Object? update(
    String key,
    Object? secondArg, [
    Object? Function(Object? current)? maybeMutator,
    bool durable = false,
  ]) {
    if (RuntimeFlags.disabled || writesFrozen) return null;

    final Object? Function(Object? current) mutator;
    final Object? seed;
    if (maybeMutator == null && secondArg is Object? Function(Object?)) {
      // Shape 1: update(key, fn) — no seed; absent key mutates over null.
      mutator = secondArg;
      seed = null;
    } else {
      // Shape 2: update(key, seed, fn) — seed handed to the mutator when the
      // key is absent.
      seed = secondArg;
      if (maybeMutator == null) return seed;
      mutator = maybeMutator;
    }

    return Safe.run<Object?>(seed, () {
      final Object? cur =
          _mem.containsKey(key) ? _mem[key] : (_readDisk(key) ?? seed);
      final next = mutator(cur);
      _mem[key] = _deepDup(next);
      if (durable) _writeDisk(key, next);
      return next;
    });
  }

  /// Durable write that is CONFIRMED to have hit disk, with ONE retry,
  /// returning whether it persisted. Memory always holds [value] (so the
  /// running session already reflects it); the bool reports only whether the
  /// value will survive a restart. Used for the one directive an owner's OFF
  /// depends on — a screen-bearing sharing switch the next launch must not
  /// silently forget and re-open under the pre-contact "share" default. See
  /// .agents/memory/phone-kit-sharing-posture.md.
  ///
  /// When durable state is not writable (a read-only sandbox, the parity
  /// harness) there is nowhere to confirm, so this reports false — the caller
  /// then keeps the session closed rather than trusting a memory-only OFF a
  /// restart would drop.
  static bool setDurableVerified(String key, Object? value) {
    if (RuntimeFlags.disabled || writesFrozen) return false;
    return Safe.run<bool>(false, () {
      _mem[key] = _deepDup(value);
      final encoded = Json.encode(value);
      if (encoded == null) return false;
      for (var attempt = 0; attempt < 2; attempt++) {
        // Only a write that completed may be confirmed: a failed one leaves
        // the previous value on disk, which can read back equal to this one.
        if (!_writeDisk(key, value)) continue;
        final readBack = _readDisk(key);
        if (readBack != null && Json.encode(readBack) == encoded) return true;
      }
      return false;
    });
  }

  static void delete(String key) {
    if (writesFrozen) return;
    Safe.fire(() {
      _mem.remove(key);
      final f = File(_anyPathFor(key));
      if (f.existsSync()) f.deleteSync();
    });
  }

  /// Erase this kit's app-scoped Store map and regular files, including the
  /// desktop install state. Does not touch the host's files or server history.
  ///
  /// True only when none of the kit's files is left on disk. Windows refuses
  /// to delete a file another process has open, so a brief refusal is waited
  /// out the way a replace is; a file still refused after that is left, every
  /// other file is still deleted, and the answer is false, so an erase that
  /// did not finish is never reported as done. An empty folder that stays
  /// holds nothing of the install and does not change the answer.
  static bool forgetAll() {
    if (writesFrozen) return false;
    return Safe.run<bool>(false, () {
      _mem.clear();
      final d = _scopeDir ?? dir();
      final dirObj = Directory(d);
      var left = false;
      if (dirObj.existsSync()) {
        for (final f in dirObj.listSync()) {
          if (f is File && !_deleteWaitingOutRefusals(f)) left = true;
        }
        _deleteWaitingOutRefusals(dirObj);
      }
      _scopeDir = null;
      _scopeDirPrivate = false;
      _scopeDirOpen = false;
      return !left;
    });
  }

  /// Deletes [entity], waiting out a brief Windows refusal as a replace does.
  /// True when it is gone afterwards.
  static bool _deleteWaitingOutRefusals(FileSystemEntity entity) {
    for (var attempt = 0;; attempt++) {
      try {
        final delete = _deleteForTests;
        if (delete != null) {
          delete(entity);
        } else {
          entity.deleteSync();
        }
        return true;
      } on FileSystemException catch (err) {
        if (!entity.existsSync()) return true;
        final brief = _os() == 'windows' &&
            _briefRefusals.contains(err.osError?.errorCode);
        if (!brief || attempt >= _renameRetryMs.length) return false;
        _pause(Duration(milliseconds: _renameRetryMs[attempt]));
      } catch (_) {
        return !entity.existsSync();
      }
    }
  }

  /// Test seam: point the store at a throwaway directory and clear memory.
  ///
  /// A directory handed in here stands in for one the HOST named, which is what
  /// the permissions rule treats it as. Pass `hostChosen: false` to exercise the
  /// other side — the system-temp fallback the kit picks for itself.
  static void useDirectoryForTests(String d, {bool hostChosen = true}) {
    writesFrozen = false;
    _scopeDir = d;
    _mem.clear();
    _scopeDirPrivate = Safe.run<bool>(false, () => _prepareDir(d, hostChosen));
  }

  /// Test seam: stand in for a desktop app on [os] (`windows`, `macos` or
  /// `linux`) on any machine, with [environment] as its process environment
  /// and [executable] as its own executable — what the adapter declares on a
  /// real desktop. Undone by [resetForTests].
  static void simulateDesktopForTests({
    required String os,
    required Map<String, String> environment,
    String? executable,
  }) {
    _osForTests = os;
    _environmentForTests = Map<String, String>.of(environment);
    if (executable != null) useDesktopAppFolder(executable: executable);
  }

  /// Test seam: replace the steps a state file is written with, so a test can
  /// fail each one where it names. Null keeps the real step; undone by
  /// [resetForTests]. [pause] receives each wait between rename attempts and
  /// between delete attempts; [delete] stands in for each delete [forgetAll]
  /// makes.
  static void setFileStepsForTests({
    void Function(File file, List<int> bytes, bool flush)? write,
    void Function(File from, String to)? rename,
    void Function(Duration pause)? pause,
    void Function(FileSystemEntity entity)? delete,
  }) {
    _writeForTests = write;
    _renameForTests = rename;
    _pauseForTests = pause;
    _deleteForTests = delete;
  }

  /// Test seam: fully reset in-memory + scope resolution.
  static void resetForTests() {
    _persistenceAllowed = true;
    _mem.clear();
    _scopeDir = null;
    _scopeDirPrivate = false;
    _scopeDirOpen = false;
    _scopeInDesktopFolder = false;
    _scopeKey = null;
    _hostAppPath = null;
    _desktopApp = false;
    _desktopExecutable = null;
    _desktopFromOutside = false;
    _osForTests = null;
    _environmentForTests = null;
    _writeForTests = null;
    _renameForTests = null;
    _pauseForTests = null;
    _deleteForTests = null;
  }

  // ── disk ──────────────────────────────────────────────────────────────

  static Object? _readDisk(String key) {
    return Safe.run<Object?>(null, () {
      final path = _pathFor(key);
      if (path == null) return null;
      final f = File(path);
      if (!f.existsSync()) return null;
      final raw = f.readAsStringSync();
      if (raw.isEmpty) return null;
      return Json.decodeAny(raw);
    });
  }

  /// Persist [value] under [key], returning whether the new file is now in
  /// place. Never throws.
  static bool _writeDisk(String key, Object? value) {
    return Safe.run<bool>(false, () {
      final encoded = Json.encode(value);
      if (encoded == null) return false;
      final path = _pathFor(key);
      if (path == null) return false;
      return _replaceFile(path, utf8.encode(encoded),
          flush: key.startsWith('boosthis:crash-'));
    });
  }

  /// Replace the file at [path] with [bytes]: write a new file beside it, then
  /// rename it over the old one. The old file is never deleted first, so a
  /// write that fails at any step — short, halfway, or at the rename — leaves
  /// the previous value in place for the next start, and the new file is
  /// removed rather than left behind.
  static bool _replaceFile(String path, List<int> bytes, {required bool flush}) {
    final tmpFile = File('$path.$pid.tmp');
    try {
      // Dart's write takes no mode, so the file lands at the process umask.
      // What keeps it away from other accounts is the DIRECTORY: _pathFor only
      // answers for a scope directory they cannot walk into.
      final write = _writeForTests;
      if (write != null) {
        write(tmpFile, bytes, flush);
      } else {
        tmpFile.writeAsBytesSync(bytes, flush: flush);
      }
      // A write that reports success but put down fewer bytes than it was
      // given is not a new value; renaming it would replace a good file with
      // a cut one.
      if (tmpFile.lengthSync() != bytes.length) {
        _discard(tmpFile);
        return false;
      }
      _renameOver(tmpFile, path);
      return true;
    } catch (_) {
      _discard(tmpFile);
      return false;
    }
  }

  /// Waits between attempts when Windows briefly refuses to replace a file.
  static const List<int> _renameRetryMs = <int>[5, 10, 20, 40, 80];

  /// The Windows refusals that are usually brief: another process — an
  /// antivirus scan, the search indexer, this app's other window reading the
  /// same file — has the old file open. Access denied (5) also covers a
  /// file someone made read-only, which the bounded retry gives up on.
  static const Set<int> _briefRefusals = <int>{5, 32, 33};

  static void _renameOver(File tmpFile, String path) {
    for (var attempt = 0;; attempt++) {
      try {
        final rename = _renameForTests;
        if (rename != null) {
          rename(tmpFile, path);
        } else {
          tmpFile.renameSync(path);
        }
        return;
      } on FileSystemException catch (err) {
        final brief = _os() == 'windows' &&
            _briefRefusals.contains(err.osError?.errorCode);
        if (!brief || attempt >= _renameRetryMs.length) rethrow;
        _pause(Duration(milliseconds: _renameRetryMs[attempt]));
      }
    }
  }

  static void _pause(Duration pause) {
    final wait = _pauseForTests;
    if (wait != null) {
      wait(pause);
    } else {
      sleep(pause);
    }
  }

  static void _discard(File tmpFile) {
    Safe.fire(() {
      if (tmpFile.existsSync()) tmpFile.deleteSync();
    });
  }

  static Object? _deepDup(Object? value) {
    if (value is Map) {
      final out = <String, Object?>{};
      value.forEach((k, v) => out['$k'] = _deepDup(v));
      return out;
    }
    if (value is List) return value.map(_deepDup).toList();
    return value;
  }

  // ── SHA1 (pure Dart, zero-dependency) ───────────────────────────────────
  static String _sha1Hex(String input) {
    final bytes = _utf8Bytes(input);
    var h0 = 0x67452301;
    var h1 = 0xEFCDAB89;
    var h2 = 0x98BADCFE;
    var h3 = 0x10325476;
    var h4 = 0xC3D2E1F0;

    final ml = bytes.length * 8;
    final padded = <int>[...bytes, 0x80];
    while (padded.length % 64 != 56) {
      padded.add(0);
    }
    for (var i = 7; i >= 0; i--) {
      padded.add((ml >> (i * 8)) & 0xff);
    }

    final w = Int32List(80);
    for (var chunk = 0; chunk < padded.length; chunk += 64) {
      for (var i = 0; i < 16; i++) {
        final j = chunk + i * 4;
        w[i] = (padded[j] << 24) |
            (padded[j + 1] << 16) |
            (padded[j + 2] << 8) |
            padded[j + 3];
      }
      for (var i = 16; i < 80; i++) {
        w[i] = _rotl(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
      }

      var a = h0, b = h1, c = h2, d = h3, e = h4;
      for (var i = 0; i < 80; i++) {
        int f, k;
        if (i < 20) {
          f = (b & c) | (~b & d);
          k = 0x5A827999;
        } else if (i < 40) {
          f = b ^ c ^ d;
          k = 0x6ED9EBA1;
        } else if (i < 60) {
          f = (b & c) | (b & d) | (c & d);
          k = 0x8F1BBCDC;
        } else {
          f = b ^ c ^ d;
          k = 0xCA62C1D6;
        }
        final temp = (_rotl(a, 5) + f + e + k + w[i]) & 0xFFFFFFFF;
        e = d;
        d = c;
        c = _rotl(b, 30);
        b = a;
        a = temp;
      }
      h0 = (h0 + a) & 0xFFFFFFFF;
      h1 = (h1 + b) & 0xFFFFFFFF;
      h2 = (h2 + c) & 0xFFFFFFFF;
      h3 = (h3 + d) & 0xFFFFFFFF;
      h4 = (h4 + e) & 0xFFFFFFFF;
    }

    return _hex32(h0) + _hex32(h1) + _hex32(h2) + _hex32(h3) + _hex32(h4);
  }

  static int _rotl(int v, int bits) =>
      ((v << bits) | ((v & 0xFFFFFFFF) >> (32 - bits))) & 0xFFFFFFFF;

  static String _hex32(int v) =>
      (v & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0');

  static List<int> _utf8Bytes(String s) {
    final out = <int>[];
    for (final rune in s.runes) {
      if (rune < 0x80) {
        out.add(rune);
      } else if (rune < 0x800) {
        out.add(0xC0 | (rune >> 6));
        out.add(0x80 | (rune & 0x3F));
      } else if (rune < 0x10000) {
        out.add(0xE0 | (rune >> 12));
        out.add(0x80 | ((rune >> 6) & 0x3F));
        out.add(0x80 | (rune & 0x3F));
      } else {
        out.add(0xF0 | (rune >> 18));
        out.add(0x80 | ((rune >> 12) & 0x3F));
        out.add(0x80 | ((rune >> 6) & 0x3F));
        out.add(0x80 | (rune & 0x3F));
      }
    }
    return out;
  }
}
