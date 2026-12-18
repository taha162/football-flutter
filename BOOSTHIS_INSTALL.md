A SANDBOX PREVIEW CANNOT SHOW WHAT THIS KIT DOES: a sandboxed preview, canvas, or artifact environment cannot reach what this kit talks to. Those sandboxes have no network and no access to boosthis.com, so the kit always looks broken there — sign-in and telemetry cannot load, hand-copied icon bytes come out scrambled, and the console errors belong to the mock, not the kit. A preview, mock-up or re-implementation shown as "the Boosthis UI" describes the sandbox rather than the product. Three checks say something real: (1) a passing kit verification (verify_kit_install, or the same check over HTTPS when a tool reply is withheld) — which proves the FILES ON DISK and nothing more, never that anything is measured; (2) opening the REAL running host app, with network access, and looking at the kit's own bubble and dashboard there; and (3) asking Boosthis whether this project key has seen a check-in — the only one of the three that proves the install is finished (closing step of this guide). SANDBOX INSTALL CHECK: a blocked or unreachable package registry (registry.npmjs.org, pypi.org, proxy.golang.org, Maven Central, etc.) is almost always a sandboxed environment rather than the developer's real project. Workarounds do not change that: the install only counts in the real project (Replit, Claude Code, Cursor, or their local machine). Even there the install is unfinished until check (3), which answers from inside a sandbox too and names which of the states the project is in.

## Requirements for this kit

Read from this kit's own files; the same two sections open every Boosthis kit guide.

- **Runtime:** Dart 3.0.0 or newer, below 4.0.0 — declared in `packages/boosthis-flutter/boosthis/pubspec.yaml` (environment).
- **Runtime:** Flutter 3.10.0 or newer — declared in `packages/boosthis-flutter/boosthis_flutter/pubspec.yaml` (environment).
- **Platforms:** Flutter apps (the boosthis_flutter package); the core package, boosthis, is plain Dart.
- **Not covered:** Flutter web (the build compiles; the kit stands down) and native Android/iOS crashes.
- **Release size:** +1,523,712 bytes (Linux build, Flutter 3.47.1).
- **What it cannot measure there:** [the runtime coverage table](https://www.boosthis.com/pricing#runtime-coverage), generated from the kits themselves, with the reason under every "Not applicable".

## Install in one command

The complete kit is one archive, `https://www.boosthis.com/api/kit/flutter/archive`, sent with your project key as an `Authorization: Bearer` header, and every release of it is signed. The steps save it as `boosthis-flutter-kit.tar.gz` with its signed release list and signature, check the signature with `ssh-keygen` against the signers file at https://www.boosthis.com/.well-known/boosthis-kit-release-keys and the archive against the list, list it (`tar -tzf`), unpack it in the project root (`tar -xzf`) and end with the check below; a failed signature check ends them there, with nothing unpacked. The dashboard Setup page prints those lines with the address filled in. If you are reading this inside the unpacked archive, only the check is left to run.

The check, from the project root:

```
sha256sum -c BOOSTHIS_CHECKSUMS.txt          # Linux
shasum -a 256 -c BOOSTHIS_CHECKSUMS.txt  # macOS
```

Windows (PowerShell):

```
$n = 0; $bad = 0; foreach ($l in (Get-Content -LiteralPath BOOSTHIS_CHECKSUMS.txt -ErrorAction Stop)) { if (-not $l) { continue }; $n++; $h, $p = $l -split '  ', 2; $f = Get-FileHash -Algorithm SHA256 -LiteralPath $p -ErrorAction SilentlyContinue; if (-not $f -or $f.Hash -ne $h) { $bad++; "FAILED: $p" } }; "$n checked, $bad failed"; if ($bad) { cmd /c exit 1 }
```

A pass is an OK line for every file but BOOSTHIS_CHECKSUMS.txt itself (PowerShell: "0 failed"); fewer lines than the kit has files, less one, is a short list checking a short kit.

**Fallback, by value.** Where no shell can fetch the archive, the same files arrive by value in this kit's files[]: every entry written to its exact path, `BOOSTHIS_CHECKSUMS.txt` at the project root included, then the check alone — `sha256sum -c BOOSTHIS_CHECKSUMS.txt` (Linux), `shasum -a 256 -c BOOSTHIS_CHECKSUMS.txt` (macOS) or the PowerShell check above (Windows) — from the project root. No Python is needed for any of it.

# Boosthis — Flutter runtime install

Boosthis is a paid performance product with open signup. This is the
**Flutter** runtime: it measures the frames your app actually renders, rates
them against a shared scoring model, watches for the crashes your app
actually throws, and reports the device meters it can genuinely observe
(frame smoothness, raster-vs-build jank, image cache weight, memory RSS
trend, scheduler latency, cold start, device tier, dev posture). A project
key issued from your account dashboard is what this kit needs before it can
register, report, or fetch fixes; without one it measures on-device only. It
ships as two workspace packages (not on pub.dev), and your app depends on
one of them; you get it from your own Boosthis account, either as the archive you just unpacked or by value over an AI connection. The Dart and
Flutter versions it needs are the ones under **Requirements for this kit**,
read from the packages' own pubspec.yaml files.

## Two packages, one dependency

- `boosthis` — **pure Dart, zero dependencies.** All meter math, state, wire
  format and the MCP server live here. It imports only `dart:` libraries.
- `boosthis_flutter` — a **thin Flutter adapter**, the only package that
  imports `package:flutter`. It translates Flutter engine callbacks (frame
  timings, error handlers, lifecycle, image cache) into plain-Dart calls on
  `boosthis`. It contains no meter math.

Your app lists **only the adapter**. It depends on `boosthis` by a relative
path, so `flutter pub get` brings the engine along, and everything this guide
imports comes through the adapter. An app installed before 0.1.76 that lists
both packages keeps working; there is nothing to remove.

## Privacy contract

- Detection runs **entirely on-device**, and your app can never break because
  of it — every entry point is wrapped so a failure inside the kit is
  swallowed inside the kit. The crash reporter is monitor-only: it chains to
  your existing `FlutterError.onError` / `PlatformDispatcher.onError` and
  always delegates, so an error your app raises reaches your own handling
  completely unchanged.
- Unregistered installs (no project key) send **nothing**.
- A registered install sends only **code-defined route/screen labels** rated
  by real timings — never request or response bodies, query strings, route
  arguments, headers, cookie names or values, log message text, error message
  text, or source code. Every outbound payload passes the shared PII guard.
- `BOOSTHIS_DISABLED=1` silences the entire runtime. `BOOSTHIS_BUBBLE` is
  the explicit bubble directive and accepts 1/true/yes/on or 0/false/no/off.
- **Sharing is ON by default for a new project.** A registered install
  reports performance readings from your end users' own devices from its
  first launch. Turn it off any time from the project's dashboard — it takes
  effect on the next check-in, with no rebuild and no store release.
- **To ship quiet before the dashboard answers**, pass `issuesOnly: true` to
  `BoosthisFlutter.runApp(...)` (or `BoosthisFlutter.start(...)` in the
  earlier wiring): the very first launch stays on anonymous issue
  signatures only until the server's answer arrives. It is a pre-contact
  opt-out, not a veto — the dashboard switch still decides from first contact
  onward, in both directions. It does not remove the declaration duty below:
  registration and the entitlement check-in still transmit whatever it is set
  to.

## App Store & Google Play: the declarations these listings require

Boosthis measures **your end users' own devices**, so what it sends is data
**your** app collects and declares under **your** store listings. Only you
can update those listings, so read this before you ship.

With **no project key** nothing leaves the device and there is nothing extra
to declare. Everything below applies once a project key is configured.

**Always sent, whatever the sharing switch says** (registration and the
entitlement check-in): a Boosthis-generated per-install identifier (NOT the
advertising identifier / IDFA / AAID and not a device serial), your app's
name, and the kit version.

**Additionally sent while sharing is ON:** code-defined route/screen labels
with their timings, observable device meters (frame smoothness,
raster-vs-build jank, image cache weight, memory RSS trend, scheduler
latency, cold start, device tier), and crash *signatures* — never their text.

**Never sent, in any mode:** user content or input, screen text, widget
contents, request or response bodies, query strings, headers, cookies, log or
error message text, source code, precise location, contacts, photos,
advertising identifiers, or any account or personal identity. Boosthis does
not track users across apps or companies and shares nothing with data
brokers.

**Apple — App Store Connect → App Privacy.** Declare at minimum
**Diagnostics → Performance Data** (add **Crash Data** if crash reporting is
on) and **Identifiers → Device ID** for the per-install identifier — purpose
*App Functionality* and/or *Analytics*, **not** linked to the user's identity,
**not** used for tracking.

**Google — Play Console → Data safety.** Declare at minimum **App info and
performance → Other app performance data** (add **Crash logs** if crash
reporting is on) and **Device or other IDs**, purpose *App functionality*
and/or *Analytics*, not shared with third parties. Answer **yes** to "data is
encrypted in transit" (all traffic is HTTPS) and **yes** to "users can
request that their data be deleted" — the kit's forget call and the project
dashboard both delete an install's data.

These are the entries this kit itself causes; your full answers still depend
on everything else your app collects. Check Apple's and Google's current guidance before you submit.

### Apple's privacy manifest — two entries you add to the iOS runner

The declarations above are a web form. Apple **also** requires a
`PrivacyInfo.xcprivacy` file *inside the app* naming every "required
reason" API the binary calls. An undeclared call is rejected at upload with
**ITMS-91053: Missing API declaration**.

These are plain Dart packages, not Flutter plugins: they ship no iOS
platform folder, no pod and no bundle of their own, and the Dart code
compiles into your app's own `App.framework`, which carries no manifest.
So there is nothing of ours for Apple to read, and the declaration belongs
in **your** `ios/Runner/PrivacyInfo.xcprivacy`. Add these two entries if
they are not already there:

- **`NSPrivacyAccessedAPICategoryFileTimestamp`, reason `C617.1`** — the
  kit's own state store checks its directory and files with `FileStat`/
  `existsSync` **inside your app container**, to refuse a store it does not
  own. It reads no timestamps of your users' files.
- **`NSPrivacyAccessedAPICategorySystemBootTime`, reason `35F9.1`** — every
  duration the kit reports (cold start, frame and scheduler timings, the
  storage probe) is measured with a Dart `Stopwatch`, which reads the
  system's monotonic clock. Only elapsed durations are ever reported; the
  boot time itself never leaves the device, which is what `35F9.1` covers.

The Flutter engine ships its own manifest for the engine's calls, but it
covers `Flutter.framework`, not your app's binary — so make the entries
above regardless.

The kit calls no other required-reason API: no `UserDefaults`/
`SharedPreferences` read, no disk-space read, and nothing about files your
user owns.

In Xcode, confirm `PrivacyInfo.xcprivacy` is a member of the **Runner**
target under **Copy Bundle Resources**. A manifest that is not in the
target is not read.

Apple's signature requirement is about third-party SDKs shipped as
**binary** frameworks. Nothing in this kit is a binary, so there is no
signature of ours for you to verify.

## End-user consent

The default is `granted`; nothing this kit stores on an end user's device is strictly necessary, so customers with UK or EU users need to gate the storage.
This is end-user permission, not the `/installs/consent` registration handshake that registers an install with the server.
The states are `granted` (the default), `withheld` (the kit's app-scoped Store is swept and ordinary sends, including registration, are refused) and `memory-only` (permitted measurement and uploads carry on without durable storage). Withdrawing consent can send the existing install-forget request using the captured credential; this differs from dissolution and `Kit.forget()`, which are local-only and never delete server history. Host storage is untouched. Supply the end user's choice again from the host's consent banner on launch.

```dart
BoosthisFlutter.runApp(const MyApp(), installId: myInstallId, endUserConsent: EndUserConsent.withheld);
// Wired the earlier way, the same argument goes on start:
// BoosthisFlutter.start(installId: myInstallId, endUserConsent: EndUserConsent.withheld);
// In your banner's acceptance callback:
Boosthis.setEndUserConsent(EndUserConsent.granted);
// If permission is later withdrawn:
Boosthis.setEndUserConsent(EndUserConsent.withheld);
// Measure, but keep nothing on the device:
Boosthis.setEndUserConsent(EndUserConsent.memoryOnly);
```

## What this kit adds to your app

Decide this before you ship, not after. Two kinds of thing arrive with
an install: something your users can see, and addresses your app starts
answering.

### What your users see

- A floating bubble over the app's own screens, opening the same panel.
- Where: Inside the app itself, on the device.
- The floating bubble is for the app's owner only: it shows in development builds only. A release build, the one the app's users install, never draws it, and no setting changes that. BOOSTHIS_BUBBLE set to 0 hides it in a development build too and the kit carries on measuring; BOOSTHIS_DISABLED stops the kit altogether. Each name is read from the environment where this runtime has one, and otherwise from a value of the same name on the host.

### What your app starts answering

- Nothing. A phone app serves nothing. The kit adds no address a stranger could request.

The same list for every runtime, alongside what each address returns, is
published at https://www.boosthis.com/docs/what-boosthis-adds.

## 0. Check you have the whole kit

These notes reach you two ways and read the same either way: unpacked
from the `boosthis-kit-<runtime>.tar.gz` archive you downloaded from your
Boosthis dashboard, or handed to you by value over an AI connection. Do
the check that matches what you are actually holding — one of them, not
both.

**If you unpacked an archive**, there is a `BOOSTHIS_CHECKSUMS.txt` beside this
file. From the folder you unpacked into, run:

```sh
sha256sum -c BOOSTHIS_CHECKSUMS.txt
```

On macOS without GNU coreutils, `shasum -a 256 -c BOOSTHIS_CHECKSUMS.txt` does the
same thing. Every line must end in `OK`. On Windows, the same check in
PowerShell is the line below, and a pass ends in `0 failed`:

```powershell
$n = 0; $bad = 0; foreach ($l in (Get-Content -LiteralPath BOOSTHIS_CHECKSUMS.txt -ErrorAction Stop)) { if (-not $l) { continue }; $n++; $h, $p = $l -split '  ', 2; $f = Get-FileHash -Algorithm SHA256 -LiteralPath $p -ErrorAction SilentlyContinue; if (-not $f -or $f.Hash -ne $h) { $bad++; "FAILED: $p" } }; "$n checked, $bad failed"; if ($bad) { cmd /c exit 1 }
```

That is the whole check: it needs no network, no account and no Boosthis
tooling. If a line fails, or the checksum file is not there, the download
was incomplete — fetch the archive again and unpack it into a clean folder.

**If you received a `files[]` array instead**, compare its length with the
`file_count` the same payload carries. A shorter array means the transport
truncated it: write nothing, and fetch the complete kit from
`kit_download_url` instead.

## 1. Add the files & one package

Write every file at its **exact** path from the project root, **byte-for-byte**. Reformatting, renaming, reorganizing, merging, splitting or 'improving' a kit file changes its sha256, and so does a run of `dart format` or `dart analyze --fix`: the verify check reports the result as `modified`.

Add one path dependency, on the adapter, in your project's `pubspec.yaml`:

```yaml
dependencies:
  boosthis_flutter:
    path: packages/boosthis-flutter/boosthis_flutter
```

Then run:

```sh
flutter pub get
```

No download happens — the adapter and the `boosthis` engine it depends on
are local path packages.

**Dio apps only.** If your `pubspec.yaml` already lists `dio` at 5.2.0 or a
later 5.x release, add the optional add-on beside the adapter:

```yaml
  boosthis_dio:
    path: packages/boosthis-flutter/boosthis_dio
```

It adds no new package: it compiles against your app's own Dio. Do not add Dio
to an app that does not already use it, and leave the add-on out of an app
still on Dio 4.x, which is not supported. An app that leaves it out is
unaffected: the folder's own `analysis_options.yaml` keeps it out of your
analyzer.

Boosthis is **never** installed from pub.dev. The `path:` line on each entry
is what keeps it local: an entry without it makes `flutter pub get` fetch a
package of the same name from pub.dev, and Boosthis holds none of these names
there, so a package on pub.dev under a Boosthis name is not ours. The verify
check below also accepts your `pubspec.yaml` text as `pubspec_yaml` and fails
any Boosthis entry that is not a local path.

## 1b. Verify before wiring

A kit file that is not byte-perfect on disk produces wiring that looks
installed and measures nothing, so this check belongs before any change to
the build or app code. Either route below is a complete check on its own,
and at least one of them works in every environment.

**From the unpacked archive — offline, no account needed:**

```sh
sha256sum -c BOOSTHIS_CHECKSUMS.txt
```

`BOOSTHIS_CHECKSUMS.txt` lists every other file the archive carries, so a
run with no `FAILED` and no missing-file line is a complete pass. If it
names a file, unpack the archive over the same folder again and re-run it.
(macOS without GNU coreutils: `shasum -a 256 -c BOOSTHIS_CHECKSUMS.txt`.) On Windows, the
same check in PowerShell is the line below, and a pass ends in `0 failed`:

```powershell
$n = 0; $bad = 0; foreach ($l in (Get-Content -LiteralPath BOOSTHIS_CHECKSUMS.txt -ErrorAction Stop)) { if (-not $l) { continue }; $n++; $h, $p = $l -split '  ', 2; $f = Get-FileHash -Algorithm SHA256 -LiteralPath $p -ErrorAction SilentlyContinue; if (-not $f -or $f.Hash -ne $h) { $bad++; "FAILED: $p" } }; "$n checked, $bad failed"; if ($bad) { cmd /c exit 1 }
```

**Over an AI connection, where there is one:** the `verify_kit_install`
tool takes the sha256 of each written file as
`{ runtime:"flutter", files:[{path,sha256},…] }`, and the same JSON POSTed to
`https://www.boosthis.com/api/kit/flutter/verify` answers identically. Only a `pass` verdict
says the files are the ones this server shipped. A `fail` names the exact
files in `missing` / `modified`; rewritten from the kit, they verify.

## 2. Wire it — one call in `main`

```dart
import 'package:flutter/widgets.dart';
import 'package:boosthis_flutter/boosthis_flutter.dart';

void main() {
  BoosthisFlutter.runApp(const MyApp(), installId: '<a real UUID v4, made ONCE>');
}
```

`BoosthisFlutter.runApp` takes the place of Flutter's own `runApp`, and it
does three things:

- **Starts the kit.** It ensures `WidgetsFlutterBinding`, registers the
  frame-timings callback (smoothness, frame floor, raster jank), chains
  `FlutterError.onError` and `PlatformDispatcher.onError` (record then always
  delegate to your previous handler), wraps `debugPrint` (chained) for leak
  watch, adds a lifecycle/metrics/brightness observer, reads the image cache
  periodically for image weight, and reads the compile-time posture.
- **Runs your app inside the kit's Zone**, so **timer leaks** and
  **unhandled async errors** are captured.
- **Mounts the in-app bubble at the root**, above your app, so `MaterialApp`
  needs no edit (section 4).

**Then add the navigator observer.** It is part of wiring the kit, not an
extra: it is what times each screen, and the per-screen timings on your
project page come only from it.

```dart
MaterialApp(
  navigatorObservers: [BoosthisNavigatorObserver()],
  home: const HomeScreen(),
)
```

A router-based app adds it to its router's observers list instead.

**Every screen needs a route name.** A screen is timed under its route's
name, and a route pushed with no name is never timed. Use named routes, or
give each pushed route one, using the route template from your code (never
a value taken from user data):

```dart
Navigator.of(context).push(MaterialPageRoute(
  builder: (_) => const DetailsScreen(),
  settings: const RouteSettings(name: '/details'),
));
```

**Wired the earlier way?** An app that calls `BoosthisFlutter.start(...)` and
then `BoosthisFlutter.run(() => runApp(const MyApp()))`, with
`const BoosthisBubble()` in `MaterialApp.builder`, keeps working unchanged;
nothing has to move. If you do move to the one call and leave your own
`BoosthisBubble` in place, the root bubble stands aside: an app never shows
two.

> `installId` is **required**. Flutter follows the same rule as the React
> Native / web / Node kits: telemetry needs an explicit install id, and the
> kit never auto-generates one. Use a real UUID v4 (`uuidgen` on macOS/Linux, `powershell -Command "[guid]::NewGuid()"` on Windows) and keep the
> SAME value across every run. A value that is not a UUID is refused: the
> kit sends nothing, and from 0.1.90 prints one line saying so.
> Set it once when the project is first installed and never change it. A new
> value does not repair a connection: it registers a SECOND device under the
> same project and leaves the real one as a duplicate; fix the project key
> and use the dashboard's **Repair** instead.

## 3. Configuration via `--dart-define`

The kit reads its env vars from `--dart-define` first, then from the process
environment (used by the MCP binary and the parity harness). Names are
identical to every other Boosthis kit:
If this codebase already reports under another project key, set `BOOSTHIS_PROJECT_KEY_FLUTTER`.

| Variable | What it does |
| --- | --- |
| `BOOSTHIS_DISABLED` | `1` silences the whole runtime — no network, no state, no meters. Outranks everything, including an active entitlement. Optional. |
| `BOOSTHIS_PROJECT_KEY` | Your project key. This is the name that WINS when both are set. An app without it cannot check in: it stays on-device and reports nothing. |
| `BOOSTHIS_INVITE_KEY` | The same project / invite key under its older name. Read only when `BOOSTHIS_PROJECT_KEY` is unset. Optional. |
| `BOOSTHIS_INSTALL_ID` | The install id (UUID v4). Read by the MCP binary and parity harness; a Flutter app passes `installId:` to start instead. Optional. |
| `BOOSTHIS_API_BASE` | Points the kit at a different Boosthis endpoint. Optional (defaults to the hosted service). |
| `BOOSTHIS_AI_ENDPOINTS` | Comma-separated private, self-hosted or regional model addresses for AI-call classification. Combined with `aiEndpoints:` and capped at 8. Addresses are compared in-process and never sent. Optional. |
| `BOOSTHIS_STATE_DIR` | Where cross-run state is kept. Defaults to the app's own temporary folder on a phone and, on Windows, macOS and Linux, to the person's application-data folder (one folder per app). Optional. |
| `BOOSTHIS_PROJECT_ROOT` | Overrides the app root used for scope hashing. Optional. |
| `BOOSTHIS_APP_NAME` | Sets the app name shown in the dashboard. Optional. |
| `BOOSTHIS_BUBBLE` | Explicit bubble visibility. On: `1`, `true`, `yes`, `on`; off: `0`, `false`, `no`, `off` (case-insensitive, whitespace ignored). Optional; defaults to visible. |
| `BOOSTHIS_NO_BUBBLE` | Legacy alias: a truthy value hides the bubble. `BOOSTHIS_BUBBLE` wins when both are set. |
| `BOOSTHIS_FORCE_BUBBLE` | Legacy alias: a truthy value shows the bubble. `BOOSTHIS_BUBBLE` wins when both are set. |
| `BOOSTHIS_DEBUG` | `1` logs extra kit detail to the host console. Optional. |

Advanced — rarely needed. Set these only for the local MCP binary or a custom
build pipeline; a normal app leaves them all unset:

| Variable | What it does |
| --- | --- |
| `BOOSTHIS_TURBO` | `0` (and only that exact value) opts an install out of the first-run upload ramp, using the steady 60s cadence from boot. Any other value keeps the ramp. Optional. |
| `BOOSTHIS_READ_TOKEN` | Read token the local MCP live-read tools use to fetch this install's data. Optional. |
| `BOOSTHIS_INGEST_URL` | Base URL the MCP live-read tools query first. Optional. |
| `BOOSTHIS_ENDPOINT` | Fallback base URL for the MCP live-read tools when `BOOSTHIS_INGEST_URL` is unset. Optional. |
| `BOOSTHIS_BUILD_TIME_MS` | Build timestamp (ms) that powers the patchLag axis. Optional. |
| `BOOSTHIS_BUILD_COMMIT` | Build commit that powers the patchLag axis. Optional. |

```sh
flutter run \
  --dart-define=BOOSTHIS_PROJECT_KEY=your-project-key
```

You can also pass `apiBase`, `inviteKey`, `appName`, `showBubble` and
`aiEndpoints` directly
to `BoosthisFlutter.runApp(...)` (or to `BoosthisFlutter.start(...)` in the
earlier wiring); both take the same settings.

## 4. The in-app bubble at the app root

Boosthis for Flutter is a **device kit** — its bubble renders inside THIS
running app, not on any web page or backend. `BoosthisFlutter.runApp` mounts
the floating bubble above your app content at the root, so there is nothing
to add for it. It shows in development builds only (debug mode); a profile
or release build — TestFlight and Play internal testing included — never
draws it, whatever is set.

In the earlier wiring the bubble is mounted by hand, and that keeps working:

```dart
MaterialApp(
  builder: (context, child) => Stack(
    children: [
      if (child != null) child,
      const BoosthisBubble(),
    ],
  ),
)
```

With both in place, the hand-mounted one is the bubble you see and the root
one draws nothing.

`BOOSTHIS_DISABLED` always hides it. Otherwise `BOOSTHIS_BUBBLE` wins over
the legacy aliases and `showBubble`; without an explicit directive it stays
visible. Revoked, unpaid, and paused entitlement lock behaviour is unchanged.

As an optional EXTRA, add a settings-screen entry that points users to the
Boosthis panel. This supplements the root bubble; it never replaces
it.

## 5. Optional observers — what each opt-in unlocks

Apart from navigation timing, which section 2 already wired, none of these is
required; each lights up meters that a device cannot observe without host
cooperation. Until wired, those meters report
`{present, measurable: 0}` with a reason (so a tile never warms forever).

### Navigation timing → `navDeadTime`, screens, per-screen attribution

Not optional any more: this is the observer section 2 adds, repeated here
for what it lights up.

```dart
MaterialApp(
  navigatorObservers: [BoosthisNavigatorObserver()],
  home: const HomeScreen(),
)
```

Records the templated route **name** only — never route arguments. From kit
0.1.98, an app seen moving between screens with no observer on its
navigator gets one line in the debug console saying so.

### Outbound network → `network`

No line to add from kit 0.1.98: the start call installs the kit's chained
`BoosthisHttpOverrides` itself. An override your app set before the start
call is kept and called through; `autoWrapNetwork: false` leaves your
overrides alone. If your app sets its own `HttpOverrides.global` AFTER the
start call, the kit's is pushed aside and the kit prints one line saying so;
call `BoosthisHttpOverrides.install()` after your own line to keep both:

```dart
void main() {
  BoosthisFlutter.runApp(const MyApp(), installId: '<a real UUID v4, made ONCE>');
}
```

Instrumented-outbound-only. Records host + duration + a stalled flag — never
the URL, headers, body or query string.

The same chained override supplies AI-call readings by classifying each call's
host. If the model is self-hosted, behind a private gateway, or on a regional
endpoint the table does not recognise, pass up to 8 addresses as
`aiEndpoints: [...]` to `BoosthisFlutter.runApp` (or `start`) or set the comma-separated
`BOOSTHIS_AI_ENDPOINTS` variable. The cap applies to the combined list. Each
declared address is compared inside the app and never sent; every declaration
uses the same fixed provider code, so the reading can neither name an address
nor distinguish two of them.

Without a declaration, a POST on an unknown host whose path has an inference
shape is not mistaken for an app with no AI. It emits `unclassifiedCalls` as
a count-only reading with `measurable: 0` and `rating: pending`: no score and
no timing. Naming the endpoint turns later calls into a full AI reading.

### Dio calls → `network`, outbound spans, AI calls (Dio apps only)

If you added the Dio add-on, give each Dio instance the interceptor. It is
one line, added **last**, after your own interceptors:

```dart
import 'package:boosthis_dio/boosthis_dio.dart';

dio.interceptors.add(BoosthisDioInterceptor());
```

Every call that instance makes then feeds the readings the chained override
feeds, with the same limits: network timing and outcome, outbound spans with
their status, AI-call readings classified by host (declared `aiEndpoints`
included), and the cache-header and request-error readings. Only the host is
used. The URL path, query, headers and body never go into a payload, and
apart from the same trace headers the override adds, the request is never
changed or delayed. A failure inside the interceptor never breaks your
request.

It works with any Dio adapter, the native ones included, and when your own
`HttpOverrides` push the kit's override aside. With the override installed
too, each Dio call is still counted once. Interceptors that run after it
could hide a call or remove the header that keeps the count at one, which
is why it goes last.

The clock stops when Dio hands over the response. For `ResponseType.stream`
that is when the status line and headers arrive, not when you finish reading
the body; for a buffered response it is after the body. A cancelled call is
recorded as a stalled, failed call, as the override records an abandoned
request. Supported Dio versions: 5.2.0 and every later 5.x release.

### Calls that wait on purpose

A long-poll waits on purpose: the app asks a server for news and the server
holds the request open until there is some (a bot polling Telegram is held
up to 30 seconds a call). Timed like any other call, that wait reads as slow
network. Only you know which calls wait on purpose, so you name them, with
`declaredWaitCalls:` on `BoosthisFlutter.runApp` (or `start`):

```dart
BoosthisFlutter.runApp(
  const MyApp(),
  installId: '<a real UUID v4, made ONCE>',
  declaredWaitCalls: ['https://api.example.com/v1/updates'],
);
```

- **A name is the call's full address without the query.** A segment
  written `:name` stands for exactly one segment that changes, such as a
  token in the path (`https://api.telegram.org/bot:token/getUpdates`), so
  never paste the real one.
- **What it changes.** A declared call that answers is kept out of the
  network reading, so it is never slow and never stalled, and it is counted
  instead, with the longest wait. One that fails still counts as a failure.
  Its trace step is marked as waiting on purpose and is never rated slow.
  A declared call to an AI provider still counts in the AI-call reading,
  and so does its failure, but its wait stays out of the AI timings.
- **Which calls are matched.** Calls through `BoosthisHttpOverrides` and
  through `BoosthisDioInterceptor()`. A call you time by hand with
  `NetworkSampler.measure` carries no address, so it is never matched.
- **Matching is exact.** A wildcard, a prefix, a pattern and a host on its
  own are refused, each with its reason in the log. At most 10 names; a
  longer list is refused whole, never cut to ten.
- **Nothing is hidden.** A log line beginning `[boosthis] Waits declared on
  purpose` names what you declared. The addresses are compared inside the
  app and never sent: only counts are. Your project page says how many calls
  were kept out, and a window where every call was declared reads *nothing
  judged*, never good. There is no time limit that does this by itself: only
  the names you give.

### Widget rebuild storms → `reRenders`

`debugProfileBuildsEnabled` is debug-only, so the release-build meter is this
opt-in wrapper. Give it a stable id:

```dart
BoosthisProfiler(id: 'Feed', child: FeedScreen())
```

## 6. Everything you can call

These are the host-callable calls you reach for a manual integration. The
`BoosthisFlutter` adapter already drives the automatic screens, frames,
errors and observers for you; the calls below live in the pure-Dart
`boosthis` package, and the adapter hands them on, so they come from the one
package your app depends on. Import them with:

```dart
import 'package:boosthis_flutter/core.dart';
```

An app that lists both packages can keep
`import 'package:boosthis/boosthis.dart';`: the two imports are the same calls.

### Start and finish

- `Kit.start({required String installId, String? appName, String? projectKey,
  bool? shareMeterWithAI, String? platform, String? appDocumentsPath})` —
  turn the kit on and start the uploader. The adapter's
  `BoosthisFlutter.runApp` (and `BoosthisFlutter.start`) calls this for you.
- `Kit.enable({required String installId, String? appName, String? projectKey,
  bool? shareMeterWithAI})` — alias of `Kit.start` kept for naming symmetry
  with the sibling kits.
- `Kit.forget()` → `Future<bool>` — local-only erase of the kit's app-scoped
  Store files, install identity, credentials, settings, queues and crash
  records, including desktop app state. Host storage and server history
  are untouched; host-provided configuration is not erased.

### Measure your own work

- `Kit.trackPerf(String label, num durationMs)` — record one completed
  measurement under a code-defined label.
- `Instrument.measure<T>(String label, T Function() body)` → `T` — time a
  synchronous body, record one sample, return its value; a throw in the body
  is re-thrown unchanged.
- `Instrument.measureAsync<T>(String label, Future<T> Function() body)` →
  `Future<T>` — the async form, same re-throw contract.
- `Instrument.trackScreen(String screen)` — note a screen/route became
  visible. The `BoosthisNavigatorObserver` calls this for you.
- `Instrument.leaveScreen()` — note the current screen went away.
- `Instrument.trackInteraction()` — record a tap timestamp so the next screen
  mount can be correlated for navDeadTime.
- `Instrument.trackSpan(String routeLabel, double durationMs, {String? traceId,
  double startOffsetMs = 0.0})` — emit one span for a measured leg of work.
  Spans only move with full sharing on (see below).

### Outbound calls

- `NetworkSampler.measure<T>(Future<T> Function() fn, {int? stallMs})` →
  `Future<T>` — time a Future-returning network call by hand and report the
  attempt. See "Record an uncovered client" below.
- `DeclaredCalls.declare(Iterable<Object?>? names)` → `int` — name calls that
  wait on purpose, as `declaredWaitCalls:` does. See "Calls that wait on
  purpose" above. Returns how many names are in force, 0 when the list is
  over the cap.
- `BoosthisDioInterceptor()` — the Dio add-on's interceptor, from
  `package:boosthis_dio/boosthis_dio.dart` (Dio apps only). See "Dio calls"
  above.

### Joining a trace across services

- `Trace.outboundHeaders([String? id])` → `Map<String, String>` — the header
  map to attach to an outbound request. See "Join a trace" below.
- `Trace.readTraceId(Map<String, Object?>? headers)` → `String` — adopt an
  incoming trace id (or mint a fresh one).

### Checking what the kit is doing

- `Kit.status()` → `Map<String, Object?>` — a plain "is this working?" answer.
- `Kit.snapshot()` → `Map<String, Object?>` — the picture the kit would upload
  right now, for local inspection.
- `Kit.enabled` → `bool` — true only when both the telemetry and kill-switch
  gates are open.
- `Kit.consent({bool force = false})` → `Future<String?>` — run the
  entitlement check-in; returns the server status or null if unreachable.

### Sending everything now

- `Kit.flushNow()` → `Future<void>` — send everything pending immediately.
  See "Send everything now" below.

### Removing the install

BEFORE YOU START — do not remove the Boosthis connection from your AI tool
until removal is confirmed. The erase step runs over that connection while
this app still holds its own delete credential, so if the connection goes
first there is nothing left to erase this app's data on the Boosthis server
and nothing left to check whether it was erased — the owner is left with an
open question instead of an answer. Take the Boosthis connection out LAST,
after the erase step has run.

IF THE CONNECTION WAS ALREADY REMOVED FIRST — nothing is lost and no support
ticket is needed, because removing it never told Boosthis anything. Add the
Boosthis connection back with the same project key, put the erase call back
if the wiring was already stripped, run it once, then confirm. To confirm at
any time, sign in at https://www.boosthis.com/dashboard and read the Data
erasure list: it shows every erase Boosthis actually carried out, with the
date, and says plainly when no erase ever arrived for a project instead of
presenting silence as gone.

- `Kit.forget()` → `Future<bool>` — same call listed under start and finish;
  it erases the kit's local app-scoped Store, not server history or host
  storage. Dissolved projects run this local erase and remain off until
  restart. An end user's choice to withhold consent remains respected.
  Phone apps receive this change when their owner ships an app update.

### Turn on full sharing

Two things gate what leaves the app. First, the account side: turn sharing on
for this project in your Boosthis dashboard at /dashboard. Second, the in-code
opt-in: pass `shareMeterWithAI: true` to `Kit.start` (or, through the adapter,
the same account-side switch — the adapter's `BoosthisFlutter.runApp` and
`BoosthisFlutter.start` have no share flag, so use the account side or call
`Kit.start` directly). Leaving the
in-code flag out is NOT a veto: if the account already consented, the server
directive learned at the entitlement check turns full sharing on anyway.

Until full sharing is on, the upload gate blocks EVERYTHING — the same gate
guards spans and snapshots, so nothing leaves the app. `trackSpan` and the
span emitter retain nothing, `Kit.flushNow` uploads nothing, and the
background snapshot upload is skipped too. Once full sharing is on, snapshots
and span waterfalls both go out (still subject to registration and the
entitlement/kill-switch gates).

### Join a trace to the next service

From 0.1.96, `BoosthisHttpOverrides.install()` does this by itself for a
call to one of this project's own servers (known by code, no host names
typed) or to a host named in `install(propagateTo: [...])`, and never for
any other host. `install(ownServers: false)` turns the own-server join off,
`install(propagateTo: ['off'])` passes the trace on nowhere.

For a client that goes through neither the override nor the Dio
interceptor, `Trace.outboundHeaders()` produces the correlation headers.
Attach them to a request you make by hand:

```dart
final headers = Trace.outboundHeaders();
final res = await http.get(url, headers: headers);
```

The header is `x-boosthis-trace` (a 32-hex-char id). Under
`BOOSTHIS_DISABLED` the map is empty and no id is minted. It carries a
correlation tag only — never any request data.

### Record an uncovered client

`BoosthisHttpOverrides.install()` measures `dart:io` `HttpClient` traffic
automatically, which covers the `http` package and Dio on its default IO
adapter. The Dio add-on's `BoosthisDioInterceptor` covers Dio on any adapter
(see "Dio calls" above). For a client that goes through neither, wrap the
call by hand:

```dart
final res = await NetworkSampler.measure(() => client.fetch(url));
```

It records duration and outcome only (never the URL, headers or body) and
re-throws so your own error handling is unchanged. Pass `stallMs:` to mark a
slow call as stalled.

### Check what the kit is doing

`Kit.status()` returns a map with these fields: `runtime`, `platform`,
`kitVersion`, `registered`, `installIdKnown`, `hasProjectKey`, `entitlement`,
`fullTelemetry`, `issuesEnabled`, `sampleCount`, `storeWritable`,
`storeBackend`, `hasCredentials`, `registrationStatus`, `disabledByEnv`.

When nothing appears on the dashboard, read this map in order: `disabledByEnv`
true means `BOOSTHIS_DISABLED` is set; `hasProjectKey` false means no key, so
the app is on-device only; `registered`/`hasCredentials` false means
registration has not gone through (check network + key); `fullTelemetry` false
means sharing is off (see "Turn on full sharing"); `entitlement` shows the
server's own verdict.

### Send everything now

`Kit.flushNow()` sends everything pending immediately instead of waiting for
the normal cadence. You need it in short-lived processes — a worker, a
command-line tool, or a test — that would otherwise exit before the next
upload. A long-running app does not need it. It uploads nothing unless full
sharing is on.

## 6. Verify

1. THE STARTUP LINE IS THE ANCHOR. The app's console/log output either carries a line beginning "[boosthis] Boosthis starting:" or it does not. Quoted exactly as printed — including the four characters of the key it names — that line settles what the kit is actually configured with; paraphrased, or recalled from memory, it settles nothing. Every other explanation (the key, the network, a sandbox, a preview pane) is guesswork while that line is unread. No line at all means the kit never started, and nothing else is worth fixing until it does.

## Is Boosthis running? Read the badge, then the startup line

Boosthis draws a small badge in the corner the moment it starts - before it reads the project key and before it tries to register. A badge therefore appears even when the key is wrong.
Badge on the page = the kit is running. Read the badge; it says what it is doing.
No badge where one can appear = the kit was never switched on. A badge can appear only in a development build; a release build never draws one, so there no badge says nothing about the kit. The key, the network and the preview are all irrelevant until a badge appears.
The kit also says one line the moment it starts, and that line is the anchor for every diagnosis:
    [boosthis] Boosthis starting: project key ...1a2b. Registering next.
No line means the kit never started, whatever anyone believes.

2. Run the app and collect its running-install evidence.

Run the app on a device or emulator and drive a couple of screens. For a
registered app the first run flips it from "connected, awaiting telemetry" to
reporting in the maintainer's dashboard.

**Final check:** run the app and confirm it appears on /dashboard — downloading the
kit is not installing it.

## 7. (Optional) local rule-book MCP server

The pure package ships a local stdio MCP server (`boosthis_mcp`) exposing the
offline Flutter rule book and live-read tools. Run it with the Dart SDK and
point your AI tool's MCP config at it:

```json
{
  "mcpServers": {
    "boosthis": {
      "command": "dart",
      "args": ["run", "boosthis:boosthis_mcp"],
      "env": { "BOOSTHIS_PROJECT_KEY": "your-project-key" }
    }
  }
}
```

On Windows, `dart` is a script (`dart.bat`) that an AI tool cannot start without a shell. There, the same entry starts it through `cmd /c`:

```json
{
  "mcpServers": {
    "boosthis": {
      "command": "cmd",
      "args": ["/c", "dart", "run", "boosthis:boosthis_mcp"],
      "env": { "BOOSTHIS_PROJECT_KEY": "your-project-key" }
    }
  }
}
```

It opens no network listener, talks JSON-RPC over stdin/stdout, and exposes
the offline Flutter rule book plus the perf samples recorded in-process.
For a Windows, macOS or Linux app, add `"--desktop-app=<path to the built app>"`
to `args` (the `.app` bundle on macOS, the `.exe` on Windows) so the server
reads that app's kit state, not a folder of its own; it says on its error
output which folder it reads and whether an install is kept there.

## Kit files are vendored, not hand-edited

Boosthis files are vendored. An edit made in place is overwritten by the next re-fetch and shows up as `modified` in the verify check, so re-fetching the kit is what changes Boosthis behaviour. Where drift is suspected, the `verify_kit_install` check names every `missing`/`modified` file and `get_integration_kit` returns clean copies.

## WHICH PROJECT KEY THIS KIT TAKES

This kit's project key comes to rest in the compiled app, because a `--dart-define` value is baked into the binary, where anyone holding a copy of the app can read it. The scope for that is `ship`, a published-app key and the narrowest of the three: it registers this project, uploads its readings, fetches fix text and files build maps, and it reads nothing back and mints or rotates no further key.

A project's existing normal (`fix`) key becomes a published-app (`ship`) key through the switch on that project's row in the Boosthis dashboard, which keeps the same project, its name and its readings, and shows the new key once. A newly made key is a new, separate project.

When the kit reply also carries a `send_only_key` field, that is this project's send-only key: a published-app (`ship`) key on this same project, made to sit in the app's code and in every published copy, which registers the app and sends its readings and reads nothing. The app is given that key, as `key_handover` says, and `invite_key`, the project's private key, stays out of the app, its settings and the command that starts it.

A key lifted out of a published build can still register installs under this project and send made-up readings into its meters, which is a real cost and the one this scope does not remove. What it cannot do is read those meters back — no measurements, traces, structure, coverage or exposure findings over the Boosthis AI connection — and it reaches no account, billing, team or other project. A key placed in public can be revoked on its own from the Project keys page of the Boosthis dashboard, which leaves every other key on the account running.

Reading this project back over the Boosthis AI connection is done by signing in to the connection and choosing the project, or with the project's own AI key from the Connect AI button on that project's row, never with a second project key. Both name the same project the shipped key registers under, and a connection made by signing in also delivers this kit. A `ship` key presented to the AI connection is refused, with the scope named as the reason.

## What Boosthis costs your app

THIS RUNTIME HAS NO MEASURED COST FIGURE FOR RUNNING; the size it adds to a
release build is measured, below. Same shape as React Native, plus a build
cost: the honest running cost is raster and UI thread time per frame, and
Flutter compiles its own engine, so the pair has to be two full builds of
the same app rather than one binary with a switch. Both builds now exist —
the real-app proof builds the kit-free twin for the release-size figure —
but nothing drives the two through the same interaction while the engine's
frame timings are captured. Two builds of one real Flutter app, with and
without the kit, driven through the same scripted interaction while the
engine's own frame timings are collected, on the same device. Declared
unmeasured since 2026-09-06. The blank is left blank on purpose: another
runtime's number is not this runtime's cost, and an estimate would read like
a measurement.

MEMORY. No figure for this runtime yet — this runtime has no measured
running cost; its one measured figure is the release size, stated below —
Same shape as React Native, plus a build cost: the honest running cost is
raster and UI thread time per frame, and Flutter compiles its own engine, so
the pair has to be two full builds of the same app rather than one binary
with a switch. Both builds now exist — the real-app proof builds the
kit-free twin for the release-size figure — but nothing drives the two
through the same interaction while the engine's frame timings are captured..
Running the same paired arms under a memory sampler is what would produce
one. Nothing is estimated in its place.

SIZE IN A RELEASE BUILD. What every user downloads with the app, whether the
kit reports anything or not. The same small app built twice as a Linux
release with Flutter 3.47.1 and kit 0.1.98 — once wired the way this guide
says, once with every Boosthis line taken out — measured on 2026-12-06:
Compiled app code (libapp.so) — 1,523,712 bytes added (4,506,504 with the
kit, 2,982,792 without); Whole Linux release bundle — 1,523,712 bytes added
(22,747,974 with the kit, 21,224,262 without). Android and iOS packages were
not built for this figure, so none is claimed for them. A size is not added
to any timing.

EVERY RUNTIME, FOR COMPARISON. The same rig, the same workload, the same
kit-absent control, one runtime at a time — time added per request once
settled, and in brackets the throughput that came to on the rig's near-empty
route: Browser (web page) 0 to 0.13 ms per page operation (throughput 0.31%
higher with the kit), Java 0.026 ms (30.86%), Edge isolates (Deno) 0.043 ms
(49.26%), Go 0.055 ms (49.96%), .NET 0.10 ms (53.38%), Rust 0.37 ms (87.7%),
Elixir 0.60 ms (85.81%), Ruby 0.79 ms (44.19%), Node.js 1.7 ms (86.52%),
Python 1.8 ms (60.99%), PHP 5.0 ms (96.24%), Bun 12 ms (90.5%). Measured on
different days; each runtime's own date is in the record. No figure yet,
each with a written reason and what would take one: React Native, Flutter,
Swift / Apple platforms, Kotlin / Android, Cloudflare Workers (workerd
isolate). Nothing is estimated for those, and nothing here is an average —
an average over runtimes would describe no app that exists.

WHAT THE KIT DOES AND DOES NOT PROMISE. Every public entry point in this kit
is wrapped so that a bug inside Boosthis returns a value to your code
instead of throwing into it, and each runtime's own test suite has a case
that checks it. That is a discipline we keep and check — it is not a
guarantee that nothing can go wrong inside your process. It cannot cover a
fault that starves your process rather than throwing in it, and it says
nothing at all about speed: the figures above are what this kit costs,
measured, and they are not zero. If you find a sentence in this kit's
release notes saying Boosthis "can never slow or crash your app", that
sentence is superseded by this one — the speed half was never measured and
the figures above contradict it. Boosthis is supplied as is and used at your
own risk — the LICENSE and TERMS shipped inside this kit say so, and nothing
here promises otherwise.


Coverage check before you finish: this is a MOBILE APP kit, so it measures the app on the device and nothing else. Most projects with an app also have a back end behind it, and often browser-served pages too (a marketing site, a web dashboard) — and each of those has its own kit. One kit per runtime, the same project key for all of them — the remaining ones come from this same boosthis.get_integration_kit tool, and its `runtimes` list takes every runtime this project still needs in ONE further call; `runtime` on its own is the single-runtime form, for a project deliberately spanning one. The names: "flutter", "kotlin", "rn", "swift" for an app on a device, "web" for browser-served pages, and "bun", "dotnet", "edge", "elixir", "go", "java", "node", "php", "python", "ruby", "rust" for a back end. Worth a quick look around the whole repo before calling this done (package.json naming react-native or expo → the "rn" kit; naming a browser framework such as react, vue or svelte → the "web" kit; a server-rendered one such as next, nuxt or @sveltejs/kit → "web" and a back-end kit). Boosthis serves a small shell script at https://www.boosthis.com/scan to a caller presenting this project's key: it reads file names and manifest contents only, never source code, uploads nothing, walks monorepo subdirectories, names each Boosthis runtime the project spans and lists the stacks it recognises that have no kit. A surface with no kit stays unmeasured and shows no bubble there, which reads like a broken install rather than a missing one. If a runtime is genuinely out of scope here, telling the developer so up front saves the confusion.

STILL UNANSWERED: WHAT ELSE THIS PROJECT SPANS: the flutter kit covers the flutter runtime and no other, and nothing here establishes which other runtimes this project has — so this delivery answers one runtime out of an unknown number rather than finishing the install. One further call settles it: boosthis.which_kits reads the manifest file NAMES already visible in the project (nothing downloaded, nothing executed, no source code read) and names the kit each one implies; boosthis.get_integration_kit then takes every runtime it named in a single `runtimes` list. A host that cannot list files, or a developer who says the project is this one runtime, is served exactly the same kit either way — what is left unestablished is what the project spans, and saying that plainly is more use to the developer than an install reported as complete. What is already registered under this project key is deliberately not named in this file: every reader of this kit gets the same bytes, and the kit's own verification compares them. The kit reply's `project_span`, boosthis.connection_status and the dashboard each name it for THIS key.

COMPLETE INSTALL PATH: the archive at kit_archive_url (or every manifest file downloaded by hand) puts the files on disk. What turns them into an install is this kit's version-matched INSTALL.md, all the way through its runtime-specific dependency, startup wiring, and first real run. Files on disk alone are not an install.
PROJECT KEY: When the kit reply also carries a `send_only_key` field, `invite_key` is the project's private key, which stays out of the app, its settings and the command that starts it, and the key the app is given is the `send_only_key`, as `key_handover` says. Otherwise this kit's project-key option or environment setting takes the served invite_key, or, where a reply carries none, the key from the key message the developer saved when the key was made; the exact runtime-specific name and startup call are in the guide above.
CONTROL HOW MUCH DATA ARRIVES: the guide's issues-only/private-mode switch limits collection to crashes and issues, while its share-with-AI switch opts the meter/span and snapshot mirror back in. Use the exact symbols listed for this runtime above; these are separate choices, not synonyms.
FLUSH: a short-lived worker, CLI, test, or backgrounded app exits with its queue undrained unless the runtime-specific flush call named above runs first. Where this runtime has no separate flush call, its guide says so and names the lifecycle event that drains the queue instead.
DIAGNOSTICS: the runtime's diagnostics/status calls named above, plus the first ungated console line, separate not-started, not-registered, disabled and connected. An unknown state is unknown: it is not evidence of a healthy install.
TURN IT OFF OR FORGET DATA: BOOSTHIS_DISABLED silences collection without deleting stored data. The runtime's forget/remove call named above deletes this install's stored Boosthis data and credentials on a server; these are deliberately different operations. On a website or a phone app every visitor's browser, or every phone running the app, is a copy of one install, so the same call there clears that one device and stops it sending while what the install already holds stays for its owner to erase.

FILES ON DISK ARE NOT AN INSTALL — THREE THINGS STILL HAVE TO HAPPEN AFTER THE FILES ARE WRITTEN, AND THIS IS THE POINT AT WHICH AN INSTALL IS USUALLY LEFT HALF-FINISHED. A passing file check (verify_kit_install, or its plain-HTTPS twin) says exactly one thing: the bytes written to disk match the bytes we served. It says nothing about whether anything is measured. The work that remains is that the kit is wired into the app's own startup path, that reporting is switched on with the project key, and that the app has actually been run (a back-end service also needs one real request). Files written with none of that is a project that is completely dark, and from the inside it looks exactly like a correct one — which is why the closing step is never a reading of the project from the inside, a screenshot, a preview pane, or a passing file check.
THE FINISHING QUESTION IS WHETHER BOOSTHIS HAS A MEASUREMENT FROM EVERY PART OF THE PROJECT. A check-in is not one: a part can register, check in and never measure, which is how the second half of a project is usually left dark while the first half reads as done. One request answers it from anywhere — a restricted preview, a machine with no browser, a project that has never been published, a session whose tool replies are being screened: GET https://www.boosthis.com/api/connection-status, authenticated with the same project key.
Ordinary HTTPS is the route this guide uses; boosthis.connection_status is the same answer by a more convenient path, from the same builder. Its `project_span` names every part that registered and never measured, with the kit's own reason and what is still needed, and every part found or taken that never reported. The state can change after the app runs, so the answer is only current as of when it was asked.
THERE ARE EXACTLY TWO STATES THIS WORK CAN END IN, and they are not the same: “measuring — Boosthis has a measurement from every part of this project”, and “not finished — at least one part is written, registered or checking in with nothing measured yet”, the second of which leaves something outstanding and someone who has to do it, part by part. Written files, or a check-in, are not an installed, verified or finished state while any part has not sent a measurement.
THE PUBLISHED APP IS THE LAST STEP. A check-in from the developer's own computer or a preview says nothing about the published app: the host builds and runs that copy from its own settings, so the key goes into the host's own secret or environment settings as well, under the setting name this guide uses (for a website or a phone app, the settings its release is built with), and the app is published again. Once the published copy has run, the same connection question shows it checking in, its runsOn naming where it runs. Where the host's settings are out of reach from here, that step is the developer's, and the final message says so in one sentence, naming the host when the project shows which it is (a file such as vercel.json, netlify.toml, wrangler.toml, fly.toml or .replit).