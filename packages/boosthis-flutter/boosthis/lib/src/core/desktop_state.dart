/// Where a Flutter DESKTOP app keeps the kit's state, and which app it is.
///
/// A phone app hands the kit a folder inside its own sandbox. A desktop app
/// has no such folder to hand over, and the folder it was started from is
/// wherever the person or the system happened to be: Program Files on
/// Windows, the root of the disk for a macOS app opened from Finder. That is
/// often not writable, so every launch registered as a new install; and where
/// it was writable, the kit's folder appeared wherever the app had started.
///
/// So on desktop the kit uses the person's own application-data folder for
/// that system, and keeps each app apart inside it with a hash of the app's
/// own path, the way every other kit hashes its app root. Two apps on one
/// machine get two folders. Two windows of one app share one.
///
/// Pure functions over an OS name (as `Platform.operatingSystem` spells it)
/// and an environment map, so a test can stand in for any of the three
/// systems on any machine.
library;

import 'dart:convert';

/// One place a desktop app may keep the kit's state: the data folder, and the
/// app root its own folder inside is named from.
class DesktopPlace {
  const DesktopPlace(this.dataFolder, this.appRoot);

  final String dataFolder;
  final String appRoot;

  @override
  bool operator ==(Object other) =>
      other is DesktopPlace &&
      other.dataFolder == dataFolder &&
      other.appRoot == appRoot;

  @override
  int get hashCode => Object.hash(dataFolder, appRoot);

  @override
  String toString() => '$dataFolder | $appRoot';
}

class DesktopState {
  DesktopState._();

  /// The systems this file answers for. Every other value — a phone, the
  /// browser, Fuchsia — keeps whatever the kit did before.
  static const Set<String> systems = <String>{'windows', 'macos', 'linux'};

  /// The person's application-data folder on [os], or null when [env] does
  /// not say where it is. Never a relative path: a relative answer would land
  /// wherever the app was started, which is the fault this file exists for.
  static String? dataFolder(String os, Map<String, String> env) {
    switch (os) {
      case 'windows':
        // The LOCAL half on purpose. Roaming follows the account to every
        // machine it signs in to, and an install is one machine.
        final local = _rooted(os, env['LOCALAPPDATA']);
        if (local != null) return local;
        final profile = _rooted(os, env['USERPROFILE']);
        return profile == null ? null : '$profile\\AppData\\Local';
      case 'macos':
        final home = _rooted(os, env['HOME']);
        return home == null ? null : '$home/Library/Application Support';
      case 'linux':
        // The XDG rule: a relative XDG_DATA_HOME is invalid and is ignored.
        final data = _rooted(os, env['XDG_DATA_HOME']);
        if (data != null) return data;
        final home = _rooted(os, env['HOME']);
        return home == null ? null : '$home/.local/share';
    }
    return null;
  }

  /// The path that names THIS app, from its own executable [exe] (inside the
  /// app, `Platform.resolvedExecutable`). Null when there is nothing to name.
  ///
  /// Where the system moves the executable on every launch or every update,
  /// the stable name is used instead, so neither is a new install:
  ///
  ///   * macOS: the enclosing `.app` bundle, which is the app's own root and
  ///     what a person names when they point a tool at the app. One that
  ///     macOS runs from a randomised copy (a download opened where it
  ///     landed) has a path that is new on every launch, so it is named by
  ///     the bundle identifier in its own `Info.plist`, read with [read] —
  ///     the name macOS itself keeps an app's preferences under — beside the
  ///     bundle's name. Both forms Xcode writes are read, XML and binary.
  ///     Two unrelated downloads that are both `My App.app` stay apart. With
  ///     no identifier to read, the copy names itself: a new install each
  ///     launch, never two apps sharing one.
  ///   * Linux AppImage: the `.AppImage` file, never the mount point it is
  ///     unpacked to, which is new on every launch.
  ///   * Linux snap: `/snap/<name>/current`, never the numbered revision.
  ///   * Windows MSIX: the package family (name and publisher), never the
  ///     full package name with its version in it.
  ///   * Windows: one spelling. The file system ignores case, so
  ///     `C:\Apps\x.exe` and `c:/apps/X.EXE` are one app.
  ///
  /// [read] returns a file's bytes, or null when it cannot; without it
  /// nothing is read, so the answer stays a pure function of its arguments.
  static String? appRoot(String os, String exe, Map<String, String> env,
      {List<int>? Function(String path)? read}) {
    if (exe.isEmpty) return null;
    switch (os) {
      case 'macos':
        return _macBundle(exe, read);
      case 'linux':
        return _linuxStable(exe, env);
      case 'windows':
        return _windowsStable(exe);
    }
    return exe;
  }

  /// Every place a kit tool running OUTSIDE the app should look for the state
  /// of the app at [exe] (the path a person names: the `.app`, the `.exe`,
  /// the executable), the place the app uses when it runs where it is first.
  ///
  /// Only macOS has more than one. An app in the App Sandbox (Flutter's
  /// macOS template turns it on) has its container as its home, so its data
  /// folder is inside `~/Library/Containers/<bundle identifier>`; and an app
  /// macOS ran from a randomised copy is named by its bundle identifier, not
  /// by the path the person names. Both are worked out from the bundle's own
  /// `Info.plist`, read with [read], so the tool and the app arrive at the
  /// same folder from the original bundle. Empty when there is nothing to go
  /// on.
  static List<DesktopPlace> outsidePlaces(
      String os, String exe, Map<String, String> env,
      {List<int>? Function(String path)? read}) {
    final folder = dataFolder(os, env);
    final root = appRoot(os, exe, env, read: read);
    if (folder == null || root == null) return const <DesktopPlace>[];
    final places = <DesktopPlace>[DesktopPlace(folder, root)];
    if (os != 'macos' || read == null) return places;
    final bundle = _bundlePath(exe);
    if (bundle == null) return places;
    final id = _bundleIdentifier(read('$bundle/Contents/Info.plist'));
    if (id == null) return places;
    final home = _rooted(os, env['HOME']);
    final container = home == null
        ? null
        : '$home/Library/Containers/$id/Data/Library/Application Support';
    final copy = 'AppTranslocation/$id/${bundle.split('/').last}';
    for (final candidate in <DesktopPlace>[
      if (container != null) DesktopPlace(container, root),
      DesktopPlace(folder, copy),
      if (container != null) DesktopPlace(container, copy),
    ]) {
      if (!places.contains(candidate)) places.add(candidate);
    }
    return places;
  }

  /// The app a kit tool running OUTSIDE the app was told to read, from its
  /// command line: `--desktop-app=<path>` or `--desktop-app <path>`. Null
  /// when the flag is absent or names nothing.
  static String? appArgument(List<String> args) {
    const flag = '--desktop-app';
    for (var i = 0; i < args.length; i++) {
      final a = args[i];
      if (a.startsWith('$flag=')) {
        final v = a.substring(flag.length + 1);
        return v.isEmpty ? null : v;
      }
      if (a == flag && i + 1 < args.length && args[i + 1].isNotEmpty) {
        return args[i + 1];
      }
    }
    return null;
  }

  // ── helpers ─────────────────────────────────────────────────────────────

  /// [raw] when it is an absolute path on [os], without trailing separators.
  /// On Windows a drive (`C:\`), a network share (`\\server\share`) and a
  /// path from the root of the current drive (`\Users\x`) all count: none of
  /// them moves with the folder the app was started from.
  static String? _rooted(String os, String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final ok = os == 'windows'
        ? RegExp(r'^(?:[A-Za-z]:)?[\\/]').hasMatch(raw)
        : raw.startsWith('/');
    if (!ok) return null;
    return raw.replaceAll(RegExp(r'[\\/]+$'), '');
  }

  static final RegExp _translocated =
      RegExp(r'/AppTranslocation/[^/]+/d/([^/]+\.app)$', caseSensitive: false);

  /// The innermost `.app` bundle [exe] sits in (or is), or null.
  static String? _bundlePath(String exe) {
    final parts = exe.replaceAll(RegExp(r'/+$'), '').split('/');
    for (var i = parts.length - 1; i > 0; i--) {
      if (parts[i].toLowerCase().endsWith('.app')) {
        return parts.sublist(0, i + 1).join('/');
      }
    }
    return null;
  }

  static String _macBundle(String exe, List<int>? Function(String path)? read) {
    final bundle = _bundlePath(exe);
    if (bundle == null) return exe.replaceAll(RegExp(r'/+$'), '');
    final moved = _translocated.firstMatch(bundle);
    if (moved == null) return bundle;
    final id = read == null
        ? null
        : _bundleIdentifier(read('$bundle/Contents/Info.plist'));
    return id == null ? bundle : 'AppTranslocation/$id/${moved.group(1)}';
  }

  /// Only the characters Apple allows in a bundle identifier, so a value can
  /// never reach outside its own segment of a name.
  static final RegExp _bundleIdShape =
      RegExp(r'^[A-Za-z0-9][A-Za-z0-9.-]{0,254}$');

  static final RegExp _xmlBundleId = RegExp(
      r'<key>\s*CFBundleIdentifier\s*</key>\s*<string>\s*([^<]{1,300}?)\s*</string>');

  /// `CFBundleIdentifier` from an `Info.plist` in either form Xcode writes:
  /// XML, or binary (`bplist00`). Null for anything else, and for a value
  /// that is not a well-formed identifier.
  static String? _bundleIdentifier(List<int>? plist) {
    if (plist == null) return null;
    String? id;
    try {
      id = _isBinaryPlist(plist)
          ? _binaryPlistString(plist, 'CFBundleIdentifier')
          : _xmlBundleId
              .firstMatch(utf8.decode(plist, allowMalformed: true))
              ?.group(1);
    } catch (_) {
      id = null;
    }
    return id != null && _bundleIdShape.hasMatch(id) ? id : null;
  }

  static const List<int> _bplistMagic = <int>[
    0x62, 0x70, 0x6c, 0x69, 0x73, 0x74, 0x30, 0x30, // "bplist00"
  ];

  static bool _isBinaryPlist(List<int> b) {
    if (b.length < _bplistMagic.length) return false;
    for (var i = 0; i < _bplistMagic.length; i++) {
      if (b[i] != _bplistMagic[i]) return false;
    }
    return true;
  }

  /// The string value of [key] in a binary property list whose top object
  /// is a dictionary, or null. Every offset and count is checked against the
  /// file before it is used, so a damaged or hostile file is null, never a
  /// read outside it. The format: objects after the 8-byte header, then a
  /// table of their offsets, then a 32-byte trailer giving the widths of an
  /// offset and an object reference, the object count, the top object and
  /// where the table starts.
  static String? _binaryPlistString(List<int> b, String key) {
    const trailerSize = 32;
    if (b.length < _bplistMagic.length + trailerSize) return null;
    final trailer = b.length - trailerSize;
    final offsetSize = b[trailer + 6];
    final refSize = b[trailer + 7];
    if (offsetSize < 1 || offsetSize > 8 || refSize < 1 || refSize > 8) {
      return null;
    }
    final count = _uintAt(b, trailer + 8, 8, b.length);
    final top = _uintAt(b, trailer + 16, 8, b.length);
    final table = _uintAt(b, trailer + 24, 8, b.length);
    if (count == null || top == null || table == null) return null;
    if (count < 1 || top >= count || table < _bplistMagic.length) return null;
    if (table + count * offsetSize > trailer) return null;
    // Objects live between the header and the offset table.
    final end = table;
    int? objectAt(int ref) {
      if (ref >= count) return null;
      final at = _uintAt(b, table + ref * offsetSize, offsetSize, trailer);
      return at == null || at < _bplistMagic.length || at >= end ? null : at;
    }

    final topAt = objectAt(top);
    if (topAt == null) return null;
    final dict = _objectHead(b, topAt, end);
    if (dict == null || dict[0] != 0xD) return null;
    final entries = dict[1];
    final refs = dict[2];
    if (refs + entries * 2 * refSize > end) return null;
    for (var i = 0; i < entries; i++) {
      final keyRef = _uintAt(b, refs + i * refSize, refSize, end);
      final keyAt = keyRef == null ? null : objectAt(keyRef);
      if (keyAt == null || _plistStringAt(b, keyAt, end) != key) continue;
      final valueRef =
          _uintAt(b, refs + (entries + i) * refSize, refSize, end);
      final valueAt = valueRef == null ? null : objectAt(valueRef);
      return valueAt == null ? null : _plistStringAt(b, valueAt, end);
    }
    return null;
  }

  /// An object's kind (its marker's high four bits), its count and where its
  /// contents start, or null. A count of 15 is followed by the real count as
  /// an integer object.
  static List<int>? _objectHead(List<int> b, int at, int end) {
    if (at >= end) return null;
    final marker = b[at];
    final kind = marker >> 4;
    var count = marker & 0x0F;
    var next = at + 1;
    if (count == 0x0F && kind >= 0x4) {
      if (next >= end || b[next] >> 4 != 0x1) return null;
      final width = 1 << (b[next] & 0x0F);
      if (width > 8) return null;
      final real = _uintAt(b, next + 1, width, end);
      if (real == null) return null;
      count = real;
      next += 1 + width;
    }
    return <int>[kind, count, next];
  }

  /// An ASCII (kind 5) or UTF-16 (kind 6) string object, or null.
  static String? _plistStringAt(List<int> b, int at, int end) {
    final head = _objectHead(b, at, end);
    if (head == null) return null;
    final count = head[1];
    final start = head[2];
    if (head[0] == 0x5) {
      if (start + count > end) return null;
      return String.fromCharCodes(b.sublist(start, start + count));
    }
    if (head[0] == 0x6) {
      if (start + count * 2 > end) return null;
      return String.fromCharCodes(<int>[
        for (var i = 0; i < count; i++)
          b[start + 2 * i] * 256 + b[start + 2 * i + 1],
      ]);
    }
    return null;
  }

  /// A big-endian unsigned integer of [width] bytes at [at], or null when it
  /// does not fit before [end] or is larger than any offset in a file this
  /// small can be. Multiplication, not shifts, so no platform's integer width
  /// can wrap it.
  static int? _uintAt(List<int> b, int at, int width, int end) {
    if (at < 0 || width < 1 || at + width > end) return null;
    var value = 0;
    for (var i = 0; i < width; i++) {
      value = value * 256 + b[at + i];
      if (value > 0x7FFFFFFF) return null;
    }
    return value;
  }

  static final RegExp _snapRevision = RegExp(r'^/snap/([^/]+)/x?\d+(/.*)?$');

  static String _linuxStable(String exe, Map<String, String> env) {
    final image = env['APPIMAGE'] ?? '';
    final mount = (env['APPDIR'] ?? '').replaceAll(RegExp(r'/+$'), '');
    // The variables alone are not enough: a program an AppImage app starts
    // inherits them, and must not take that app's install as its own.
    if (image.startsWith('/') &&
        mount.startsWith('/') &&
        exe.startsWith('$mount/')) {
      return image;
    }
    final snap = _snapRevision.firstMatch(exe);
    if (snap != null) return '/snap/${snap.group(1)}/current${snap.group(2) ?? ''}';
    return exe;
  }

  static final RegExp _msixPackage = RegExp(
    r'\\WindowsApps\\([^\\_]+)_[^\\_]+_[^\\_]*_[^\\_]*_([^\\_]+)(?=\\|$)',
    caseSensitive: false,
  );

  static String _windowsStable(String exe) {
    final path = exe.replaceAll('/', '\\');
    return path
        .replaceAllMapped(
            _msixPackage, (m) => '\\WindowsApps\\${m.group(1)}_${m.group(2)}')
        .toLowerCase();
  }
}
