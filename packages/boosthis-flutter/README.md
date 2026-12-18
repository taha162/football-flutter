# Boosthis for Flutter

**Version:** `0.1.98`

## One codebase can hold more than one project

Locked projects stop measuring and uploading; visible locks show only a renew
notice. A dissolved project erases the kit's app-scoped Store (including
desktop install identity, credentials, registration and consent directives,
project labels, settings, crash history and queued reports), clears held
measurements, and stays off until restart. This is local-only: server history
and host-app storage are untouched. Host-provided configuration and the end
user's in-process choice to withhold consent are not erased.
`Kit.forget()` uses the same local Store sweep; it never calls the server's
install-deletion endpoint. Phone apps receive these changes when their owner
ships an app update.

Set `BOOSTHIS_PROJECT_KEY_FLUTTER` with `--dart-define` (or in the process
environment for command-line tools). The dart define is read first. This
per-language value wins over a key passed in code, followed by the existing
shared `BOOSTHIS_PROJECT_KEY` and legacy `BOOSTHIS_INVITE_KEY` values. Check
`Kit.status()` to confirm the masked key and its source before shipping.

Honest performance, crash and device meters for Flutter apps — readable by you,
and by your AI assistant.

The kit measures the frames your app actually renders, notices the errors it
actually throws, and reports what it can genuinely observe on the device. When
it cannot measure something, it says so and shows nothing rather than inventing
a number.

- **Your app can never break because of it.** Every entry point is wrapped so a
  failure inside the kit is swallowed inside the kit. The crash reporter is
  monitor-only: it chains to your existing `FlutterError.onError` /
  `PlatformDispatcher.onError` and always delegates — it never suppresses your
  errors.
- **Outbound work stays off the hot path.** A fatal crash is kept with a small
  synchronous file write before your handler continues; uploads ride the kit's
  existing uploader tick.
- **Your users' data never leaves the device un-checked.** No log message text,
  no request/response bodies, no query strings, no route arguments. Everything
  is checked against the PII guard on the way out.


## Crashes that survive a launch

`BoosthisFlutter.runApp` installs monitor-only error hooks and runs the app in
the guarded zone (the earlier wiring does the same with `BoosthisFlutter.start`
and `BoosthisFlutter.run`). PlatformDispatcher errors are crashes
(`unhandledRejection`), even when the previous handler answers true; errors
escaping the guarded zone are `uncaught` and still reach the parent zone.
FlutterError errors and caught render errors are non-fatal: they are never kept,
sent or counted in crash-free. No native crashes or system not-responding kills
are captured by this Dart-only kit.

Kept crashes use `boosthis:crash-pending:v2` in the kit's state directory;
version 1 entries are adopted on first read. Sealed batches contain at most 50
reports with a stable delivery id, and each report carries its latest
`occurredAt`. Only a real server 2xx removes a batch. Locked or unregistered
crashes wait for the credential/activation, and then follow the retry ladder.
After 30 days unsent occurrences are removed and the kit says why. Crash-free
uses the rolling 24-hour `boosthis:crash-history:v1` history, not only this run.
The navigator observer supplies the displayed screen through the route-label
privacy screen; install it to name screens instead of `part-not-tracked`.

On Android/iOS the adapter chooses `Directory.systemTemp`, inside the app
sandbox, not `Directory.current` (which can be `/`). The OS may purge temporary
files. For a longer-lived location use `Boosthis.boot(stateDir: ...)` with a
writable app-owned directory, or `BOOSTHIS_STATE_DIR`; no storage plugin is added.

On Windows, macOS and Linux the state lives in the person's application-data
folder — `%LOCALAPPDATA%`, `~/Library/Application Support`, or `$XDG_DATA_HOME`
(else `~/.local/share`) — in a folder named from a hash of the app's own
executable (the `.app` bundle on macOS, or for a download macOS runs from a
randomised copy, the bundle identifier in its `Info.plist`, XML or binary),
never the folder the app was started from. Two apps on one machine keep separate installs; two
windows of one app share one. The kit judges that folder as one it chose: a
link at the path is refused, and on macOS and Linux a folder other local
accounts can walk into — judged where any link on the way really leads — is
not used for credentials. On Windows and macOS that keeps one install across
launches. On Linux it does wherever the home folder or the data folder is
closed to other accounts. Where every folder on the way in can be opened by
them, the kit cannot make its own folder private (Dart has no way to set a
folder's permissions), so the install lasts one launch, as before: name a
folder only that person can open with `BOOSTHIS_STATE_DIR` to keep one
install. The first launch after upgrading from an earlier release registers
once more, because the old folder sat wherever the app had started.
The local rule-book MCP server reads a desktop app's kit state when started
with `--desktop-app=<path to the built app>`. On macOS that same path also
finds an app that ran in its App Sandbox or from a randomised copy; where the
app kept state in more than one of those places, the most recently written is
read. The server says on its error output which folder it reads and whether an
install is kept there. A Windows MSIX package, a snap or a Flatpak moves the
app's data folder somewhere of its own that the server does not look in: give
the app and the server the same `BOOSTHIS_STATE_DIR` there.
See [PROBLEM-REPORTING.md](PROBLEM-REPORTING.md) for boundaries and delivery words.

## Two packages (this matters)

The kit ships as **two packages**:

- `boosthis` — **pure Dart, zero dependencies.** All meter math, state, wire
  format and the MCP server live here. It imports only `dart:` libraries and can
  be analysed and run with the Dart SDK alone.
- `boosthis_flutter` — a **thin Flutter adapter**, the only package that imports
  `package:flutter`. It translates Flutter engine callbacks (frame timings,
  error handlers, lifecycle, image cache) into plain-Dart calls on `boosthis`.
  It contains no meter math.

Your app depends on the adapter alone, which brings `boosthis` with it by a
relative path, and calls the adapter. See `INSTALL.md`.

A third package rides beside them, and only an app that already uses Dio adds
it:

- `boosthis_dio` — an **optional Dio add-on**. One line on each Dio instance,
  `dio.interceptors.add(BoosthisDioInterceptor())`, added last, feeds every Dio
  call into the same readings the chained `BoosthisHttpOverrides` feed, on any
  Dio adapter, and counts each call once when the overrides are installed too.
  It declares the app's own `dio` (5.2.0 or a later 5.x release) and nothing
  else. Left out, its folder is inert: its own `analysis_options.yaml` keeps it
  out of the app's analyzer.

## The frame pipeline — the strongest signal a device runtime gives us

`SchedulerBinding.instance.addTimingsCallback` delivers a `FrameTiming` for
every frame with build, raster, vsync overhead and total span separated. That
powers smoothness, frozen frames, the frame floor, scroll smoothness, app-hang,
and **jank attribution split into build vs raster** — a distinction no other
Boosthis runtime can make.

## What gets measured

Every meter is either **genuinely measured or absent**. Each self-gates on its
own evidence floor (enough samples, enough observed wall time); until that floor
is met a meter is simply missing, and the dashboard renders it as **warming up**,
never as a fabricated `0` or `100`.

**Drop-in (no host cooperation, works in a release build):** smoothness, stability,
frozen frames, frame floor, app-hang, scroll, responsiveness, resilience,
`rasterJank` (build-vs-raster attribution), unhandled errors, swallowed errors,
leak watch, image weight (exact, from `PaintingBinding.instance.imageCache`),
foreground residency, background recovery, dimension churn, appearance churn,
memory stability (RSS trend/peak), scheduler latency (event-loop lag), storage
latency, cold start (first-frame future), device tier, dev posture, and the
crash-free / stability structural axes.

**Opt-in (report `{present, measurable:0}` with a reason until you wire them):**

- `navDeadTime` / `pressToScreen` / screens / per-screen timings — add
  `BoosthisNavigatorObserver`
  to your app. This is also the kit's per-request equivalent: without it the
  meters still report, but no screen timings are filed.
- `network` — from 0.1.98 the start call installs the chained
  `BoosthisHttpOverrides` itself (`autoWrapNetwork: false` opts out); for Dio
  on any adapter, add the optional `boosthis_dio` add-on's
  `BoosthisDioInterceptor()` to each Dio instance, last.
- `platformChannels` — only counted for channels created through the kit's
  wrapper.
- `reRenders` — wrap a subtree in `BoosthisProfiler` (the release-build stand-in
  for the debug-only build profiler), plus `timerLeaks` through the kit's Zone
  (`BoosthisFlutter.runApp`, or `BoosthisFlutter.run` in the earlier wiring).

**Cannot know — recorded as such, never a warming tile:** GC and heap axes (the
Dart VM Service is compiled out of release builds; RSS trend is the honest
substitute), isolate-level scheduling beyond the main isolate, and the
server-only meters (access pressure, cookie exposure, load deflection, latency
floor over routes, idle CPU share) that do not apply to a device kit.


## Calls that wait on purpose

A long-poll waits on purpose: the app asks a server for news and the server
holds the request open until there is some. Timed like any other call, that
wait reads as slow network. Name those calls and the kit keeps them out:

```dart
BoosthisFlutter.runApp(
  const MyApp(),
  installId: '<a real UUID v4, made ONCE>',
  declaredWaitCalls: ['https://api.telegram.org/bot:token/getUpdates'],
);
```

- A name is the call's full address without the query. A segment written
  `:name` stands for exactly one segment that changes, so a token in the path
  is never pasted in.
- A declared call that answers is kept out of the network reading and counted
  instead, with the longest wait: never slow, never stalled. One that fails
  still counts as a failure. Its trace step is marked as waiting on purpose.
  A declared call to an AI provider still counts in the AI-call reading, and
  so does its failure, but its wait stays out of the AI timings.
- Calls through `BoosthisHttpOverrides` and `BoosthisDioInterceptor()` are
  matched. A call timed by hand with `NetworkSampler.measure` carries no
  address, so it is never matched.
- Matching is exact: a wildcard, a prefix, a pattern and a host on its own are
  refused, each with its reason in the log. At most 10 names; a longer list is
  refused whole.
- The addresses are compared on the device and never sent. The network reading
  carries four counts (`waitDeclaredNames`, `waitDeclaredMatched`,
  `waitDeclaredExcluded`, `waitDeclaredWorstMs`), and a window in which every
  call was declared reads *nothing judged*, never good.

The pure package takes the same list as `Boosthis.boot(declaredWaitCalls:)`
or `DeclaredCalls.declare(...)`.

## Background jobs

Workmanager and background fetch run a task's Dart in an isolate of its own,
where `main()` never ran, so the kit is not running there until the task
starts it. Start it at the top of the task with the same settings `main()`
uses plus `backgroundTask: true`, wrap the work once, and await
`Boosthis.flushJobRuns()` before the task returns, because the phone may stop
the isolate straight after:

```dart
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    BoosthisFlutter.start(
      installId: '<the same install id main() passes>',
      backgroundTask: true,
    );
    final ok = await Boosthis.trackJob('nightly-sync', () => syncNow(),
        succeeded: (worked) => worked);
    await Boosthis.flushJobRuns();
    return ok;
  });
}
```

Each run is filed under the name you wrote, with how long it took and whether
it worked, and nothing else: it appears in the project's list of jobs and on
the back half of the map. A run that throws is recorded as failed and the
exception reaches Workmanager untouched; with no `succeeded`, a run that
returns counts as one that worked. Started with `backgroundTask: true`, the
kit uses the install `main()` registered and sends that task's job runs, and
nothing measured from an isolate nobody is looking at: no frames, no screens,
no snapshot.

The kit does not watch Workmanager by itself: the plugin is not one of its
dependencies, and only the task knows whether its run worked. A name carrying
an email address, a token, a UUID or a run of six or more digits, or one
longer than 80 characters, is refused, counted and said once in the log, and
it is not shortened. The kit declares no rhythm, because Workmanager's
frequency is a floor the phone may stretch for hours: set one on the job's
page.

## A person's tap starts the action

An action a person sits through — tap Save, wait for the answer — starts at
the tap. Hand the kit the tap's code, and the calls that code starts are drawn
under one step that opens at the tap:

```dart
ElevatedButton(
  onPressed: () => Instrument.trackTap(() async {
    await api.saveOrder(order);
  }),
  child: const Text('Save'),
)
```

`trackTap` counts the tap for press-to-screen exactly as `trackInteraction()`
does, so call one or the other for a tap, never both.

- A call is the tap's only when the wrapped code started it: while the code
  ran, or in a microtask or zero-length timer it queued. A call made after a
  network answer, after a timer with a delay or after a dialog the person had
  to answer first stays an action of its own, and so does a call inside a span
  you opened yourself. The kit never ties a call to a tap by how soon it
  followed.
- The step lasts until its calls have answered and a screen the code pushed
  has had its first frame drawn, timed by the same rule as that screen's own
  reading. At most 30 seconds.
- A tap step carries the label of the screen it was made on and how long the
  wait lasted. Never which control was pressed, its text, its key or where the
  finger was. A tap whose code made no call sends nothing.
- One tap's action holds at most 20 steps, the tap's own included; a call past
  that stays an action of its own and is counted.
- Not seen: a tap you did not wrap (the kit watches no gestures by itself), a
  call a newly opened screen makes while it is first built, and a call from
  another isolate.
- A tap carries the screen the kit saw open. On a new install's first launch,
  the screen the app opens with appears before the kit's first answer from
  Boosthis, so the kit never sees it: a tap there carries no screen and starts
  no step during that launch.

## When screens or network calls are not being timed

From 0.1.98 the kit says so, once, in the debug console — never on the user's
screen — and in its coverage report:

- **Screens.** About 20 seconds after the start call the kit looks, a few
  bounded times, for the app's root navigator. Only when that navigator really
  held more than one screen and no `BoosthisNavigatorObserver` is on it does
  the kit print one line naming the observer to add. A single-screen app, an
  app it never saw navigate, or a navigator it cannot find is never reported.
- **Network.** The start call installs the kit's chained network wrapper. If
  the app later sets its own `HttpOverrides.global`, the kit's wrapper is
  pushed aside; the kit then prints one line saying to call
  `BoosthisHttpOverrides.install()` after that line, so both keep working.

## Privacy

**Sent:** frame/latency statistics, counts, durations, error class names, a
hashed crash signature, templated route/screen names, and the meter values above.
For a tap the app wraps in `trackTap`, one step holding the screen's label and
how long the wait lasted, never anything about the control.

**Never sent:** log message text, request/response bodies, query strings, route
arguments, headers, cookies, source code, or anything typed by one of your users.

## The kill switch and entitlement

The runtime honours `BOOSTHIS_DISABLED` and the server entitlement gate,
identically to every sibling kit.

The floating bubble is for the app's owner only: it shows in development
builds only. A release build, the one the app's users install, never draws it,
and no setting changes that. `BOOSTHIS_BUBBLE` set to 0 hides it in a
development build too and the kit carries on measuring; `BOOSTHIS_DISABLED`
stops the kit altogether. Each name is read from the environment where this
runtime has one, and otherwise from a value of the same name on the host.

A development build is a debug build (`flutter run`). A profile or release
build draws nothing, and neither does anything installed from TestFlight or a
store.

## The MCP server

The pure package ships `boosthis-mcp`, a local stdio MCP server (JSON-RPC 2.0,
newline-delimited) that any MCP client can talk to over stdin/stdout. It exposes
the offline Flutter rule book plus the perf samples recorded in this process.
Run it with the Dart SDK:

```bash
dart run boosthis:boosthis_mcp
```

## Honest ceiling

About **36 meters drop-in, +4 opt-in ≈ 40** — above the PHP and Ruby kits, just
below Node/Go/Java, and slightly ahead of React Native because the engine hands
us raster-thread truth and an exact image cache where RN can only estimate.

## Changelog

### 0.1.98

The kit now times the app's network calls by itself: the start call installs
its chained network wrapper, so `BoosthisHttpOverrides.install()` is no longer
a line to add. An override the app set earlier is kept and called through, and
`autoWrapNetwork: false` leaves the app's overrides alone. Two things the kit
cannot fix by itself are now said once in the debug console and in the kit's
coverage report: the app moved between screens but no
`BoosthisNavigatorObserver` is on its navigator, or the app replaced the kit's
network wrapper after the start call. An app with one screen, or one the kit
never saw navigate, is never told anything.

### 0.1.97

The line the kit prints when it starts with no project key now points to how a
key arrives today: the project's setup message, pasted into the AI again, or a
fresh one from the Copy button on the project's connect screen on Boosthis. It
also names the one setting the kit reads the key from. It used to send the
reader to the Setup page for a key to copy by hand. Nothing the kit measures or
sends changed.

### 0.1.96

The trace now goes only where it should. `BoosthisHttpOverrides.install()`
and the Dio add-on's `BoosthisDioInterceptor()` used to write the trace
headers on every call they saw, to any host. They now write them only on a
call to one of this project's own servers, known by a code Boosthis hands the
kit at check-in with no host name typed, or to a host named in
`BoosthisHttpOverrides.install(propagateTo: [...])`, so the same line now
joins the app's calls to its own servers on the board with nothing typed.
`install(ownServers: false)` turns the own-server join off;
`install(propagateTo: ['off'])` passes the trace on nowhere. A header the app
set itself is never replaced, and a call that carries the trace follows its
redirects one hop at a time, so the headers never reach another host. With
Dio, a call made with `followRedirects: false` gets them from the
interceptor; with Dio's default the installed overrides add them. Measuring
the call is unchanged. A failure inside the kit never reaches the app. Proved
by the kit's own tests on a Dart toolchain here, and built into a real Flutter
app (a Linux release build, with and without Dio, and a web build); it has not
yet run on a phone.

### 0.1.95

A person's tap now starts the action it caused. Wrap a tap's code in
`Instrument.trackTap(...)`, and the calls that code starts — while it runs, or
in a microtask or zero-length timer it queued — are drawn under one step that
opens at the tap and carries the screen's label, never anything about the
control. A call made after a network answer, a delay or a dialog is not tied:
the kit never guesses from timing. The step lasts until its calls have
answered and a screen the code pushed has had its first frame drawn, at most
30 seconds. A tap with no call sends nothing, one tap's action holds at most 20
steps, and an unwrapped tap is not seen. Call it instead of
`trackInteraction()`, not as well. A tap on the screen a new install opens
with, on its first launch, starts no step: that screen appears before the
kit's first answer from Boosthis, so the kit never saw it.

Fixed: since 0.1.47 the upload dropped from every step what kind of work it
was and whether it worked, and since 0.1.88 the mark on a call declared as
waiting on purpose, so Boosthis rated those calls like any other. All three
now arrive.

Proved in a real Flutter release build run against Boosthis: the call a
wrapped tap's code started arrived under one tap step carrying only the
screen's label, a call made after that call answered and the calls made
outside the tap arrived as actions of their own, and every call arrived saying
what kind of work it was and that it worked.

### 0.1.94

Background jobs now reach Boosthis. A Workmanager or background-fetch task
wrapped in `Boosthis.trackJob` is filed under the name written in the app,
with how long it took and whether it worked, and nothing else; it appears in
the project's list of jobs and on the back half of the map. Such a task runs
in an isolate of its own where `main()` never ran, so the kit is started at
the top of the task with the same settings plus `backgroundTask: true`, and
the task awaits `Boosthis.flushJobRuns()` before it returns. Started that way
the kit uses the install `main()` registered and sends no frames, screens or
snapshot from the background. A job name is held to the server's own rule:
one carrying an email address, a token, a UUID or a long number, or one
longer than 80 characters, is refused, counted and said once in the log, and
it is not shortened.

### 0.1.93

A screen name handed over as an address written in Arabic or another non-Latin
script is now named by its letters. Such an address can arrive with each letter
escaped, six characters for one Arabic letter, so a two-word Arabic path ran
past the 100-character name limit and its timings were refused here. The kit now
turns escaped letters and digits back into characters before it measures and
screens the name; escaped spaces, slashes and symbols stay as they arrived. A
long number in Arabic-Indic digits is refused as the same number in 0–9 is.

### 0.1.92

A retired rule now reads as retired, not as missing: the kit's AI connection
says why it was retired, names the rule that replaced it and points at fetching
that one. A rule Boosthis declines to hand over, or a fix it holds back under
the project's allowance, now comes with Boosthis's own reason instead of
reading as unknown. A list of approved rules cut at its limit says how many it
left out. Matching pasted code to rule names now skips everyday words such as
function, return, true and false, so two rules whose names hold those words no
longer come up for almost any snippet. The crash read's suggested rules now all
come from this kit's own rule book.

### 0.1.91

The setup guide now says where the project key comes from the way the AI
connection hands it over: the key in the reply when it carries one, otherwise
the key message the developer saved when the key was made, with the Setup
page's lost-key advice if that is lost. An app without its key is not called
set up. The guide names the setting BOOSTHIS_PROJECT_KEY; the older name is
still read, so a working app needs no change. Guide text only: nothing
measured or sent has changed.

### 0.1.90

Fixed: an app that timed no screen could send nothing at all. The kit sent its
readings only once a screen had been timed, an AI-call fact had been seen or a
call declared as waiting on purpose had been counted, so an app with no
navigator observer kept its smoothness, memory and start-up readings on the
phone (an Android app on the same rule checked in for two days and showed
nothing). The kit now also sends when the device's own readings hold a real
number; a reading still warming up is not one. An `installId` that is not a
UUID is still refused, and the kit now prints one line saying nothing will be
sent, where before it said nothing. The guides now make the navigator observer
part of wiring the kit and say that every screen needs a route name: a route
pushed with no name is never timed.

### 0.1.89

On Windows, forgetting an install now waits out a brief refusal to delete one
of the kit's files, the way saving one already did: Windows refuses while
another program has the file open. A file still refused after that wait is
left, every other file is still deleted, and `forget()` returns false, so an
erase that did not finish is never reported as done. The AI-connection
launcher's notes now also show the form Windows starts without a shell. Other
systems are unchanged.

### 0.1.88

A call the app makes can now be declared as waiting on purpose, such as a
long-poll, with the `declaredWaitCalls` option of `BoosthisFlutter.runApp` or
`start`. A declared call that answers is kept out of the network reading and
counted instead, so its wait is never read as slow or stalled network; one that
fails still counts as a failure, and its trace step is marked as waiting on
purpose. A declared call to an AI provider still counts in the AI-call reading,
and so does its failure, but its wait stays out of the AI timings. Calls
through the kit's `HttpOverrides` and through the Dio
interceptor are matched; a call timed by hand is not. A name is a full address
without its query, a `:name` segment stands for one segment that changes, at
most ten names are accepted, and a refused name is logged with its reason. The
addresses are compared on the device and never sent: the network reading
carries four counts instead. An app that declares nothing is measured exactly
as before.

### 0.1.87

When a project is locked, the kit now stops completely: it removes its
watchers, drops held readings and everything Boosthis handed it, stops sending,
and its panel and rule tools show only the renew notice. It asks again no more
often than Boosthis says, and at least six hours apart. If the project stays
locked until Boosthis says it has ended (never before the new Terms take
effect), the kit erases what it stored on the device, nothing on our server,
and stays off until the next launch. A grace period is now at most 7 days. Your
app needs no change; your users get this when you ship an update.

### 0.1.86

Spans, samples, snapshots and fix outcomes that the server refuses for good no
longer hold back later uploads, and a refusal by the kit's own privacy or
encoding check counts as refused, not unreachable. Rows recorded while the kit
is starting wait until it is active. One problem report the server will not
take is set aside while the rest are sent, and a failed send is tried again.
One refused crash no longer holds back the others, and crash retries keep
going while anything is unsent.

### 0.1.85

The kit now really checks every upload, and the address it is sent to, for
personal data before anything leaves the app. Until now that check was never
switched on, so nothing was screened. A payload holding something like an email
address now stays on the device: an upload drops it and counts it as refused,
and never sends it again, and a blocked registration is treated like Boosthis's
own privacy refusal and not retried on a timer. Normal readings still go out,
including type names with `::` or dots and stack frames written as file, line
and column. Your app needs no change.

### 0.1.84

A Flutter app now recovers when one call to Boosthis fails. A registration that
got no answer, a timeout, a server error or a page that is not ours is asked
again after 15 s, 45 s, 2 and 5 minutes, then every 5 minutes, and when the app
returns to the foreground, instead of once an hour. A missed first verdict is
asked for until one arrives. A renewal or launch consent call that got no
answer is tried again, Reconnect applies at the next check-in, and the list of
what the kit watches counts as sent only once Boosthis accepts it. A refused
install id stops only that id, and boot() counts as done only once its setup
succeeded, so a key passed on a later call is used.

### 0.1.83

A Flutter app on Windows or macOS now keeps one install across launches, and
so does one on Linux wherever the person's home or data folder is closed to
other accounts. Its state lives in the person's own application-data folder,
in a folder named from the app itself, instead of the folder the app happened
to start in — Program Files on Windows, the root of the disk for a macOS app
opened from Finder — which usually could not be written, so every launch
registered as a new install. Two apps on one machine stay apart; two windows
of one app share one install, and two different macOS downloads with the same
name, run where they landed, stay apart by their bundle identifiers. On a
Linux machine where every folder on the way in can be opened by other
accounts, the kit still keeps the install's keys in memory, so the install
lasts one launch as before; naming a folder only that person can open with
`BOOSTHIS_STATE_DIR` keeps one install there, and the line the kit prints when
it cannot keep a crash now says the folder is open to other accounts instead
of asking for a writable home folder. A folder named with
`BOOSTHIS_STATE_DIR` or `stateDir` still wins, and phones are unchanged. The
kit now judges a folder where any link on the way really leads, refuses a link
planted at its state folder on Windows too, no longer judges Windows folders
by POSIX permission bits Windows does not have, and retries a brief Windows
refusal to replace a state file. The first launch after this update registers
once more on desktop. The local MCP server reads a desktop app's kit state
when started with `--desktop-app=<path to the app>`, including a macOS app
that ran in its App Sandbox or from a randomised copy, and says which folder
it reads. Nothing new is measured and nothing new is sent.

### 0.1.82

Eleven new rules, each a lesson first met in our own Node.js build history and
written here for Flutter: reject NUL characters before a write; on a Drift or
sqflite database, give rows created together a tiebreaker, sort by the exact
expression an index was built from, keep network calls out of transactions and
re-check the condition in the DELETE itself; restart into a known state after
an unhandled error; record owed work in a local outbox before showing done;
time a network call when its body has been read; start from flags stored on the
device; do not trip a breaker on the first call after the app resumes; and do
not read a cancelled request or an inactive app as the user giving up. Rule
book only: nothing new is measured and nothing new is sent.

### 0.1.81

Asked for a rule id this release does not carry, the kit's AI connection now
asks Boosthis, with the project key, instead of answering unknown rule. A rule
a person approved after this release comes back with its fix, marked as not
built into this release; an id Boosthis has no live rule for gets the
unknown-rule answer as before; and when Boosthis cannot be asked, the answer
says the rule may still exist. The rule list adds the approved rules for this
language once Boosthis lists them, and until then says rules approved since
this release may be missing.

### 0.1.80

A screen reading now counts only time the app was on screen. A screen the app
left for the background before it drew, or one that opened while the app was
hidden or paused, is no longer graded; before, the first frame after the
return completed the reading with the time away included. A moment of
`inactive`, such as a system dialog, is not the background. The readings left
ungraded are counted on the device. Nothing new is sent.

### 0.1.79

Four new security rules. Three are for an app that reads its database
directly, as with Supabase or Firebase: give every table the app reads
directly a row policy — never ship with it switched off; keep private columns
out of tables the app reads directly — a narrower query protects nothing; and
base every row rule on the verified user — never on a field the user can edit.
The fourth: escape stored text before it reaches a WebView — never build its
HTML or script by hand. Each names what to write instead. Rule book only:
nothing new is measured and nothing new is sent.

### 0.1.78

Answers from Boosthis are now read under a size ceiling and a time limit while
they arrive, in the transport the kit's exchanges share, instead of being held
whole in the app's memory first. An answer that is too large, too slow or not
JSON counts as a failed exchange: its body is dropped quietly, an upload's
status still decides whether it landed, and the kit asks again on its normal
schedule.

### 0.1.77

When the server refuses an upload or a check-in because this copy's credential
was replaced (another phone running the same build reconnected), the kit
reconnects once without it, keeps the credential that comes back and sends the
refused batch once more. It never changes the install id, renews at most once
per credential, and never renews on a rate limit, a server error or a network
error. The server does not yet send that refusal, so until it does this stays
idle.

In a development build a refused upload now also writes one console line per
launch and reason, naming the reason and pointing to the project page. The
guide now says that a switch-off or `forget()` clears this device and stops
sending, and that the project's owner erases a whole install from the
dashboard.

### 0.1.76

A new install needs one Boosthis package and one call. The adapter now carries
everything the guide imports, the core's whole API included
(`package:boosthis_flutter/core.dart`), so a pubspec lists `boosthis_flutter`
alone, plus `boosthis_dio` in an app that uses Dio. `BoosthisFlutter.runApp`
starts the kit, runs the app inside the kit's zone and mounts the bubble at the
root, with no `MaterialApp.builder` edit; an app that mounts its own bubble
still shows exactly one. The stated floors are now the oldest a real release
build and run of the kit proved: Dart 3.0.0 and Flutter 3.10.0, down from Dart
3.10.0 and Flutter 3.38.1. On Flutter web the kit stands down, so an app that
also targets the web keeps building for it, and the Dio add-on passes web calls
through without the trace headers a browser would preflight.

**Existing installs need to change nothing.** Both packages in the pubspec,
`start` and `run`, and a bubble in `MaterialApp.builder` keep working exactly
as before.

### 0.1.75

Crash reports name the error and the app code behind it. Every crash is named
by the real type of what was thrown, whichever handler caught it, instead of
"Error". A framework error that came with no stack says so, names the part of
Flutter that caught it and, in debug and profile builds, where the widget that
caused it was created. When the top frame is in Flutter, the Dart SDK or
another package, the report also carries the first frame in your own code. The
kit works out which packages are yours on the device and never sends that
list. A crash from a debug build is marked as one. An error the kit's zone
recorded and handed on to the root zone is no longer recorded a second time
when it reaches PlatformDispatcher: one escape is one crash, counted once.

**One-time regrouping.** Because a crash's identity is built from what the kit
reports, crashes already on your crash page may reappear under new names or
split into several rows once this version reports them. Boosthis treats this
release as a boundary: an old row that goes quiet is not called stopped, and a
regrouped crash is not announced as new.

### 0.1.74

The Flutter adapter package now states the floor the kit already had: Dart
3.10.0 or newer and Flutter 3.38.1 or newer, the same as the core package it
depends on. Its pubspec said 3.0 for both, though no app below Dart 3.10 could
resolve the kit, because the core package already required it; the guide's
requirement line said 3.0 too and now says the same as both pubspecs. No code
changed, so an app that builds today has nothing to do.

### 0.1.73

The install guide now says outright that Boosthis is never installed from
pub.dev: an entry without its path: line makes flutter pub get fetch a
stranger's package of the same name, because Boosthis holds none of its
package names there. The install check also reads the app's pubspec.yaml when
it is sent as pubspec_yaml, and fails any Boosthis entry that is not a local
path. No kit code changed.

### 0.1.72

- The crash that ends an app is kept before your handler continues and offered
  on the next launch, on registration or activation, and again after 5 seconds,
  30 seconds, 2 minutes, 10 minutes and 30 minutes. A retry keeps the same receipt
  identity, so it counts once, and cannot erase a crash captured during upload.
- Framework errors that Flutter recovers from and caught render errors are not
  crashes. An error escaping the guarded zone is handed to the parent handler;
  an error reaching PlatformDispatcher is kept regardless of its previous
  handler's answer. Crash-free now reads the last 24 hours across launches.
- Reports name the observer's current screen or say why it is unknown.
  Undelivered crashes older than 30 days are removed with an explanation.
  Phone state uses the OS's app-scoped temporary directory instead of `/`;
  that directory can be purged by the OS. Native deaths are not captured.

### 0.1.71

An official Dio interceptor, as an optional add-on. An app that already uses
Dio lists the `boosthis_dio` package (it adds no new package: it compiles
against the app's own Dio, 5.2.0 or any later 5.x) and adds one line,
`dio.interceptors.add(BoosthisDioInterceptor())`, last. Every Dio call then
feeds the same network, outbound-span, AI-call, cache-header and request-error
readings the chained HttpOverrides feed — on any Dio adapter, and when the
app's own HttpOverrides push the kit's aside — and each call is counted once
even with both installed, however many calls are in flight at once. Only the
host is used. The old sentence saying this
interceptor already existed is gone, and a crash summary whose first line
carries a URL no longer sends it. An app without Dio has nothing to change.

### 0.1.70

The bubble draws in debug builds only: a profile or release build's users
never see it, whatever the bubble setting says, and the startup line names
that state instead of reporting a missing badge.

### 0.1.69

An end-user consent gate. BoosthisFlutter.start(endUserConsent:),
Boosthis.setEndUserConsent() and Boosthis.getEndUserConsent() let your
permission prompt start the kit inert, switch it on, and switch it off —
switching off ERASES what the kit put in the device's storage rather than
merely stopping new writes. memoryOnly measures and uploads while keeping
nothing on the device; readings that need state across a launch go absent
rather than being guessed. The default is granted, so an unchanged install
behaves exactly as before.

### 0.1.68

The generated NOTICE now travels beside the kit's licence.

### 0.1.67

Apple's privacy manifest. No code change: these are plain Dart packages, not
Flutter plugins, so they ship no iOS bundle that could carry a manifest of
their own and the Dart compiles into your app's own `App.framework`. The
install guide now names the two required-reason API entries to add to your
`ios/Runner/PrivacyInfo.xcprivacy` — file timestamp `C617.1` for the state
store's own directory and file checks inside your app container, and system
boot time `35F9.1` for the `Stopwatch` behind every duration the kit reports.
An app that submits without them is rejected at upload with ITMS-91053.

### 0.1.66

An axis band with equal, reversed or non-finite good and poor constants is
now refused with InvertedAxisBandError rather than scored. This exposes a typo
in the kit's own scoring thresholds instead of reporting a misleading
perfect verdict.

### 0.1.65

The navigation reading now spans the whole wait: from the press until the
destination screen's own measurement completes, rather than stopping when that
screen began to mount. The dead time before anything appeared stays beside it
as its own number, and the time the screen then took to settle sits next to
it. A press that could not be joined to a screen is counted and reported — one
count for a screen that arrived past the join bound, one for a press no screen
followed — where before a slow navigation was discarded and only the quicker
ones were reported. The bound is 15 seconds, and it is stated with the
reading. An app without the navigator observer joins nothing and says so,
rather than sitting on a warming tile. Nothing here feeds the overall score.

### 0.1.64

The README and the install guide now say plainly what this kit adds to the app
it is installed in, before you ship it rather than after. The floating bubble
is described as on by default in every build, including release builds, with
the setting that hides it named in the same breath, and no guide calls it a
mandatory setup step any more. A phone app serves nothing, so this kit mounts
no address a stranger could request, and the guide now says so instead of
leaving you to work it out. The same statement for every Boosthis runtime is
published in one place. Nothing about what the kit measures, sends or displays
changed.

### 0.1.63

One rule now decides what a part of the app is called — a route here, a
screen on the device kits — and every Boosthis kit takes it from the same
source instead of carrying its own copy of the idea. The limit is 100
characters, the same bound the server enforces, so this kit never sends a
name the wire would quietly reshape. A longer name is REFUSED rather than
shortened: two routes whose names differ only past that point used to be
stored as one row with a pooled timing, under a name neither developer
wrote. A name the rule refuses is counted, and where you wrote it by hand
the kit says so once through the warning channel it already uses, with the
reason and an acceptable form — never echoing the rejected text back. This
kit no longer replaces a label containing a space or a privacy hit with the
literal `[redacted]`, and no longer truncates at 200. That placeholder was a
real-looking screen whose history was a pool of unrelated ones; a screen
that cannot be named is now refused and counted instead.

### 0.1.62

Seven new readings about the request path, errors and timers: what the services
this app calls served from their own cache, app-wide totals for failing screens
and the calls beneath them, and Dart timers created and never cancelled, with
the platform's own timer systems counted separately as the part this kit does
not watch, so a partial view never reads as a complete one. Rates are counted
per foreground hour, because an app in a pocket is not an app that failed to do
anything. Background work, held-open connections, process uptime and idle time
each say in a sentence why Flutter cannot expose them, instead of reporting a
zero.

### 0.1.61

Frozen frames and app hangs now wait for a foreground window long enough to
express their per-hour rate instead of publishing one immediately. Reporting
early meant dividing by a one-minute floor, so a single frozen frame was
published as "60 an hour" beside a window the same reading reported as zero
minutes — a confident poor verdict over nothing. Nothing is lost: the counts
keep accruing and both readings appear as soon as the window is real.

### 0.1.60

Four readings are no longer graded: how long the app was in the foreground, how often the screen rotated, how often the theme changed, and how many memory warnings the operating system sent. Those score what the person and the device did, not the app — a phone left in a pocket read as a red 0 out of 100 and no change to your app could move it. The numbers still ship; only the score and its bands are gone. Return-from-background recovery is still graded: that one is your app's own resume work. Warm-up now waits on foreground time rather than wall time, so a reading can no longer open on time the app spent in the background.

### 0.1.59

Added CPU consumption and thread-footprint readings from Android procfs, with
explicit not-measurable reasons on iOS, plus blocked-async counts from the
periodic scheduler timer the kit already runs.

### 0.1.58

The in-app panel now includes the new memory and collection readings in its
warming set, so it shows the same meter set as the web dashboard for this
Flutter app while those rows fill.

### 0.1.57

Peak and resident-memory trends and memory warnings now use the shared names,
units and bands used by the other kits. Memory trends now carry the standard
error used to judge them and abstain while movement sits inside it. When this
Flutter engine cannot sample process memory, the reading now declares the
reason instead of showing a zero or leaving the dashboard blank.

### 0.1.56

The kit now reports system load from the kernel's one-minute runnable-task
average, scoped to this device. Its existing storage speed and storage
failures readings now also state that their probe describes this device. When
the app has a store but the probe cannot be completed, the dashboard shows the
reason rather than a zero; an app with no store still sends no storage
reading.

### 0.1.55

- The whole screen list now reaches the app map, so a screen nobody has opened
  is drawn and marked "not seen" instead of being invisible. Pass your route
  table to the observer — `BoosthisNavigatorObserver(routes: routes)` — or hand
  over a `GoRouter` with `Boosthis.registerRouteTable(router)`; screens built at
  run time can be named by hand with `Boosthis.declareScreens([...])` and ride
  the same list marked as declared. An app with no router to read says there
  was nothing to read rather than sending an empty list.

### 0.1.54

- The kit no longer says measuring has started just because Boosthis confirmed
  the install. A confirmation is permission, not a reading, and announcing one
  as the other sent a developer hunting a fault that was not there while our
  own server correctly reported the same install as never having measured
  anything. The line now says what a confirmation actually proves, and what
  produces a reading: one is taken when a page view or screen finishes. Every
  Boosthis kit carrying this line was corrected together.

### 0.1.53

- Storage Failures — a new reading beside Storage Speed, taken at the same
  probe. The kit reported how long its small state-dir write took but never
  whether it worked, so a device whose storage answers instantly and refuses
  every write read as healthy. The new tile is the share of those probes that
  did not complete, kept separate from the timing because a slow store and a
  failing store are different problems. It still touches only the kit’s own
  files. A device with nowhere to write shows both tiles saying so in their
  own words rather than a 0% nobody measured, and neither reading feeds your
  score.

### 0.1.52

- An app that had already healed a damaged install id stopped registering on
  every later launch. The host still hands the kit the id baked into the build,
  the kit found a different id already settled in storage, and it treated that
  as a second installation and refused. It now recognises the id it replaced
  and carries on as the same install, so the readings continue on one line
  instead of stopping at the next restart. Nothing measured changed.

### 0.1.51

- The panel this kit draws inside your app now fits a phone: its width is
  capped against the real screen instead of a flat 240, its height against just
  under three-quarters of the screen, and anything past that scrolls behind a
  thumb that is always drawn. Nothing measured changed.

### 0.1.50

- A clean AI tile no longer hides the calls this kit could not see. The number
  of HTTP clients loaded in your app that Boosthis cannot watch now rides on
  the AI reading, including zero — the kit saying it looked and found nothing
  here that can bypass it. Only the count leaves; which libraries your app uses
  is never sent.

### 0.1.49

- An app that calls a model this kit does not recognise — one you host, a
  private gateway, a regional endpoint — no longer looks like an app with no AI
  in it. A POST whose path is an inference shape is counted, and the AI reading
  appears saying it cannot be measured, carrying that count and nothing else:
  no address, no path, never timed or scored. Name the endpoint in
  `BOOSTHIS_AI_ENDPOINTS` or `BoosthisFlutter.start(aiEndpoints: ...)` to turn
  later calls into a full reading; the address is compared inside the app and
  never leaves it.

### 0.1.48

- Wording only; nothing the kit measures, sends or decides changed. A
  comment in the kit's own source named a number of kits that was two
  releases out of date. It now says “every kit”, which cannot go stale.

### 0.1.47

- Spans now say what kind of work they were and whether the work succeeded: one
  word from a fixed list — handler, db, http, cache, queue, job, render, other
  — and one of `ok` or `error`. The outgoing calls the kit stands inside are
  labelled `http` and carry the status they came back with, taken where the kit
  already measures, so nothing extra is watched or timed.
- A crash raised inside a measured synchronous frame reports the action it
  happened in. Both fields are optional, and a leg you time yourself through
  `trackSpan` carries neither, because the kit is not told what sort of work it
  was: absence reads as not reporting, never as a clean result.

### 0.1.46

- Your app now helps answer what a phone actually allows. As it runs, the kit
  notices whether work left pending survived being backgrounded, whether a
  timer armed before backgrounding really fired, and whether the system asked
  it to give memory back — and reports those three answers alongside the
  Android API level or iOS version they were seen on. Nothing about the device
  or its owner is sent: the answers are pooled per platform, so what we hold is
  a fact about Android 14, not about anybody's handset. A fact this app could
  not measure is sent as nothing at all, never as a no.
- On Apple hardware the kit stays quiet until your app tells it which device it
  is: `Boosthis.recordDeviceIdentity(isPad: …)`, once at startup. Dart reports
  `ios` for an iPad too, and iPadOS is a different platform with different
  background rules — an iPad's answer filed under iOS would be a wrong answer
  rather than a vague one. Android needs no such call; the OS prints its own
  API level, and where it does not, the kit reports nothing rather than
  guessing a version.

### 0.1.45

- A fast screen can no longer be reported as steady. Interactions are timed
  in whole milliseconds, so work that finishes in under half a millisecond
  records as 0ms, and a screen whose earlier window is all zeros leaves the
  baseline axis nothing to divide by. Those screens were counted as examined
  and then dropped in silence, so an app whose sub-millisecond screen
  suddenly took 100ms still scored 100 and read “steady”. A screen that
  cannot be divided by is now reported as too fast to compare, the steady
  count names only the screens actually compared, and an app where every
  screen was too fast says it cannot judge rather than scoring full marks.
  Screens slow enough to compare are judged exactly as before.

### 0.1.44

- Traces from a Flutter app now actually arrive. Every outbound call this kit
  traced was labelled in a shape the server refuses — a bare verb, where a
  route was expected — so the row was thrown away at the door and no Flutter
  trace ever reached your dashboard, with nothing to say why. The label is now
  the canonical form the server reads, and the kit checks a span label on the
  device before sending it, so an unusable one is dropped here rather than
  counted as a delivery that quietly went nowhere.

### 0.1.43

- Crashes are now actually delivered. The Flutter kit recorded every crash it
  saw and then kept it on the device for ever: nothing connected the reporter
  to the network, so the reports piled up locally and no crash ever reached
  your dashboard. Two smaller faults went with it — the kit described a crash
  using words the server rejects, and it threw the stack away before recording
  it, so every crash looked identical and nameless. Crash reports now leave the
  device, carry the top line of the stack, and a crash that killed the app is
  sent on the next launch.

### 0.1.42

- A running install no longer reports itself as never activated. The kit
  sent its regular licence check-in with the read-only credential, and the
  server records nothing from that one — so the time of the check-in and the
  kit version were never written down, and your dashboard (and any AI
  assistant reading it) was told this install had never activated for as long
  as it ran. The check-in now uses the install own write credential, the same
  one every measurement upload has always used.

### 0.1.41

- Cold start now says which interval it measured: from Boosthis starting to
  the first frame your app rendered. Pure Dart cannot see the launch itself,
  so the engine bring-up before that is outside the figure — the reading is
  therefore reported without a rating rather than being scored as if it were
  the whole start-up. The number is unchanged.

### 0.1.40

- The kit now reports which parts of the app it is watching and which it found
  but cannot watch, so the project page can show blind spots.

### 0.1.39

- A crash frame from an obfuscated release build now carries the ELF build id
  and the DSO-relative address the stack prints — what a `--split-debug-info`
  symbol file is keyed on. Until now the frame carried a file and a line, which
  a symbol file cannot be looked up by, so a release crash stayed a column of
  hex for ever. Both halves of the key travel together or neither does: half a
  key would match against the wrong build. The launch-specific absolute address
  is a lookup input only and never leaves the device, and a readable
  (non-obfuscated) stack is unchanged.

### 0.1.38

- A trace that crosses into this runtime now nests the whole way through. Each
  measured leg of an action records which leg called it, and passes its own
  identity on to the next service it calls, so a full-stack action draws as a
  waterfall instead of going flat at this hop. The identifiers are random,
  carry no request data, and nothing new is uploaded.

### 0.1.37

- An app using the navigation observer now files a timing every time a screen
  arrives: the wait from the route being pushed to the first frame the engine
  reports afterwards. That observer used to feed the navigation meters only,
  so a Flutter project could register, go active and report every meter while
  its project page still said no measurements had arrived. Nothing new is
  collected — the route name it already recorded, with the wait beside it. A
  screen popped before it ever drew files nothing; a frame report too prompt
  to be that screen's own (the engine hands over completed frames in batches)
  is skipped rather than filed as an instant screen; and a wait beyond ten
  seconds — a backgrounded app — is dropped rather than filed as a very slow
  one.

### 0.1.36

- Screens and interactions this kit already timed now reach your project page.
  They upload in small batches (100 at most) under the same sharing
  permission, privacy guard and credential as the snapshot it already sent,
  and are dropped rather than queued for ever when the server cannot be
  reached. Nothing new is measured — a project that could only ever say
  "registered, no measurements yet" now fills in its own timings.

### 0.1.35

- Six new AI-provider rules catch package `http`, Dio and `dart:io`
  `HttpClient` calls without `Future.timeout` or cancellation, retries that
  ignore `Retry-After`, serial independent work instead of `Future.wait`,
  duplicate normalized prompts, unstable shared prefixes that defeat prompt
  caching or `cache_control`, and streams missing
  `stream_options.include_usage` or their final usage event. Rule book only:
  nothing new is measured and nothing new is sent.

### 0.1.34

- A deliberately cut project credential now makes the installed kit stop and
  report the server's non-active status immediately. An ordinary unauthorized
  response or an unreachable server still preserves the cached entitlement, so
  recoverable installs are not stranded.

### 0.1.33

- Six new rules about calling an outside service: a call with no deadline,
  retries with no cap, independent calls made one after another instead of
  together, a vendor call left on the visitor's own path, and the two
  background-job versions of the same mistake — a job with no time limit, and
  one that retries forever with nowhere to fail to. Each names the fix, and is
  written against Dart's own mechanisms — `Future.timeout`, a capped retry,
  `Future.wait` and a give-up path. Rule book only: nothing new is measured
  and nothing new is sent.

### 0.1.32

- A leg the kit cannot honestly place on its trace is now left out instead of
  drawn at the start of the action. The kit remembers where each trace began in
  a table of fifty; a screen with more actions in flight than that could lose
  its own trace's start and report the next leg at zero — a bar at the left
  edge that can out-rank the layer the action really began on. Those legs are
  now withheld and counted instead of reported in the wrong place.

### 0.1.31

- A leg of a trace the kit measures now carries a real start offset. The
  offset was left at zero unless the app passed one, so an app measuring two
  legs of one action got both bars drawn on top of each other at the left
  edge. The public argument stays available for a leg an app records by hand.

### 0.1.30

- Your install's access tokens are no longer left where other accounts on the
  same machine can read them. This kit keeps the tokens the server issues in a
  state file so a restart does not orphan the install. Inside a phone app's
  own folder that is already private, but a desktop or command-line Flutter
  app falls back to the system temporary folder, where any other local account
  could read them and then send or erase this project's measurements. The kit
  now checks that folder before trusting it: a link left at its path is
  refused, and a fallback folder other accounts can walk into is not used at
  all — state stays in memory for that run instead. A folder your own app
  hands the kit is used exactly as before. Nothing about what is measured or
  sent has changed.

### 0.1.29

- Carries the shared list of problem kinds that every reporting kit keeps in
  step, now that the back-end kits report caching problems (a reply served with
  no caching instruction, a blanket never-cache, and a cacheable reply with no
  version stamp). This kit measures nothing new and reports none of those
  kinds — it holds the same list its siblings hold so the words never drift.

### 0.1.28

- The kit now reports the problems it keeps seeing: retries hammering the same
  destination without backing off, and a burst of calls fanning out at once.
  Fix outcomes are reported too, so a change that worked can be recommended to
  another project. Nothing new is measured. Only a hashed signature travels
  (kind, severity band, rough count) — never a screen name, address, value or
  code — and nothing is sent before the install is registered and its consent
  answer allows it. The work stays off the interface thread.

### 0.1.27

- Refused upload loss now counts the measurement rows in each batch rather than
  counting each batch as one.

### 0.1.25

- A refused upload batch is now recorded and shown. Non-2xx replies and
  requests that never answer are classified (credentials rejected, batch
  rejected, Boosthis failed to store it, no answer), and the panel names the
  reason and how many uploads have been lost instead of showing a healthy
  reading.

### 0.1.25 — 2026-08-26

- The Boosthis button now appears before the first successful check-in. Until
  now it stayed hidden until Boosthis had confirmed the install, so an app
  that could not reach Boosthis at all — a preview with no outbound network, a
  rejected or rotated project key, a reinstall — showed nothing and looked
  broken. The button now draws straight away and opens on the kit's existing
  “Not registered yet” notice, with the reason when one is known. Everything
  that hid the button before still hides it: the kill switch, the bubble-off
  directive, the in-code option set false, a tampered install and a lapsed
  offline grace window. Nothing is measured or uploaded before the install is
  confirmed — that is unchanged.

### 0.1.24 — 2026-08-26

- Four new checklist rules cover connecting to the address actually validated,
  leaving the host's logging and exception hooks alone, avoiding re-entry of
  non-reentrant locks, and cancelling an abandoned attempt before retrying.

### 0.1.23

- Waiting for a first confirmation is now honest end to end: the kit only says
  it registered once registration really succeeded, it waits for the whole
  confirmation chase before reporting that nothing confirmed the install, and
  stopping the kit now leaves no timer or watch running.

### 0.1.22

- A newly registered app now explains a first-confirmation wait after a short
  grace, reports whether Boosthis confirmed or locked it, and chases that first
  answer on a bounded retry ladder instead of waiting for the next heartbeat.

### 0.1.21

- Registration refusals now distinguish revoked, billing-paused, unrecognised,
  and generic keys. Deliberate local-only mode is distinguished from a missing
  project key, and every inactive reason is shown in the app and on stderr.

### 0.1.20

- The rule book gains four new checks for refusals that get mistaken for
  outages: an app that throws away its credential and sends the person back to
  sign in the moment a service answers with a sign-in challenge, one identical
  message shown for every different refusal, a credential check that is strict
  about letter case, quoting or spacing, and a protection that fails open in
  silence with nothing recorded. The fifth check in this family — a shared
  allowance with no per-caller share — does not apply to an app running on a
  device, which serves no callers of its own.

### 0.1.19

- The in-app panel now asks Boosthis whether this install is registered, clearly
  distinguishes registered, not registered, and unable to check, and always
  shows the install id. It only says nothing is being sent when the check
  confirms that.

## Licence

Apache-2.0.
