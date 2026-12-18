#!/usr/bin/env dart
// boosthis_mcp runs the Boosthis Flutter kit as a local stdio MCP server: it
// speaks newline-delimited JSON-RPC 2.0 over stdin/stdout so an AI editor
// (Replit AI, Cursor, Claude, …) can browse the Flutter performance rule book,
// match rules against code, and read this project's recorded perf samples — the
// Flutter sibling of lib/boosthis-php/bin/boosthis-mcp,
// lib/boosthis-go/cmd/boosthis-mcp, `java app.boosthis.Mcp`, and
// lib/boosthis-ruby/bin/boosthis-mcp.
//
// It opens no network listener. Its outbound bytes are the fire-and-forget,
// PII-guarded rule proposal from the report_unmatched_pattern tool, and the
// bounded, keyed reads get_rule and list_rules make to ask Boosthis for rules
// approved after this kit release.
//
// NOTE: this entrypoint is PLAIN DART (dart:io), so it runs with the standalone
// `dart` VM without a Flutter SDK — an AI editor can launch it from any checkout.
// The kit's on-device meters need the Flutter engine, but the rule book and the
// recorded-sample tools do not, so the MCP server is fully useful here.
//
// Usage: register this binary as an MCP server in your editor's MCP config, e.g.
//
//   {
//     "mcpServers": {
//       "boosthis": { "command": "dart", "args": ["run", "boosthis:boosthis_mcp"] }
//     }
//   }
//
// On Windows the `dart` on the path is usually the Flutter SDK's script
// (`dart.bat`), which an AI tool cannot start without a shell. There, the
// same entry starts it through `cmd /c`:
//
//       "boosthis": { "command": "cmd", "args": ["/c", "dart", "run", "boosthis:boosthis_mcp"] }
//
// A Flutter DESKTOP app keeps the kit's state in the person's application-data
// folder, in a folder named from the app's own executable. To read that app's
// install from here, name it — the built `.app` on macOS, the `.exe` on
// Windows, the bundle's executable on Linux:
//
//   "args": ["run", "boosthis:boosthis_mcp",
//            "--desktop-app=build/macos/Build/Products/Debug/my_app.app"]
//
// On macOS the same `.app` also finds an app that kept its state in its App
// Sandbox container, or that macOS ran from a randomised copy: both are worked
// out from the bundle's own Info.plist, and the place written most recently is
// read. A folder the app was given in BOOSTHIS_STATE_DIR is read when this
// server is given the same one — the way to reach a Windows MSIX, snap or
// Flatpak app, whose data folder its package moves somewhere this server
// does not look.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../lib/src/core/desktop_state.dart';
import '../lib/src/core/store.dart';
import '../lib/src/core/telemetry.dart';
import '../lib/src/mcp/mcp.dart';

Future<void> main(List<String> args) async {
  _declareDesktopApp(args);

  // stdio MCP servers must keep stdout clean: no stray warnings, prompts, or
  // output may reach the JSON-RPC pipe. Decode stdin as UTF-8 line-by-line and
  // write UTF-8 lines back, flushing each intact.
  final lines = stdin
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .asBroadcastStream();
  final iterator = StreamIterator<String>(lines);

  await Mcp.run(
    () async {
      final has = await iterator.moveNext();
      return has ? iterator.current : null;
    },
    (String out) {
      stdout.write(out);
    },
  );
}

/// `--desktop-app=<path>`: read the state of the desktop app at <path>, the
/// way [Store.useDesktopAppFromOutside] finds it, and say where and whether
/// an install is kept there. Anything said goes to stderr: stdout is the
/// JSON-RPC pipe.
void _declareDesktopApp(List<String> args) {
  final named = DesktopState.appArgument(args);
  if (named == null) return;
  if (!Store.useDesktopAppFromOutside(named)) {
    stderr.writeln('boosthis_mcp: --desktop-app names nothing on this machine '
        '(${File(named).absolute.path}); reading the folder that path would '
        'use.');
  }
  final kept = Telemetry.installId != null;
  stderr.writeln('boosthis_mcp: reading the desktop app\'s state in '
      '${Store.dir()}: '
      '${kept ? 'an install is kept there' : 'no install is kept there yet'}.');
}
