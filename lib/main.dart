import 'package:boosthis_flutter/boosthis_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app.dart';
import 'features/opening/opening_look.dart';
import 'features/opening/opening_screen.dart';
import 'features/season/season.dart';
import 'features/welcome/welcome_screen.dart';
import 'core/config.dart';
import 'core/phone_font.dart';
import 'core/texts.dart';
import 'core/net.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Apple's Liquid Glass (refraction, rim light) drawn by shaders, warmed up
  // once on iPhone. Android draws the same glass without shaders (below).
  await lg.LiquidGlassWidgets.initialize(enablePerformanceMonitor: false, warmUpMode: _android ? lg.GlassWarmUpMode.never : lg.GlassWarmUpMode.auto);
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  await Future.wait([Texts.load(), PhoneFont.load()]);
  await Welcome.load();
  await Opening.load();
  await Seasons.load();
  await _start();
}

/// Asks the site where the database is, then opens the app. The session is
/// kept by supabase_flutter in the app's own storage (SharedPreferences), so
/// it survives the app being re-signed or reinstalled over itself.
Future<void> _start() async {
  // The very first start waits for the site: the ball keeps itself up meanwhile.
  if (Opening.playing && !await RemoteConfig.known) runApp(const OpeningWait());
  final config = await RemoteConfig.load();
  if (config == null) {
    runApp(OfflineApp(onRetry: _start));
    return;
  }
  await Supabase.initialize(
    url: config.supabaseUrl,
    publishableKey: config.supabaseAnonKey,
    // The live connection stays open when the member leaves the app (until
    // the phone itself pauses the app): a call in progress keeps hearing
    // its answers and its end, and a call can still ring.
    realtimeLifecycleOptions: const RealtimeLifecycleOptions.manual(),
    // Time limits on every request, and reads tried again on a weak signal (core/net.dart).
    httpClient: SteadyClient(),
  );
  // Boosthis (boosthis.com): the app's crashes and problems, from the phones
  // it runs on. Issues only (anonymous problem signatures) until the owner
  // turns more on from the Boosthis dashboard; the app's network calls are
  // left unwrapped. BOOSTHIS_DISABLED=1 (a --dart-define) silences it.
  BoosthisFlutter.runApp(
    lg.LiquidGlassWidgets.wrap(
      brightnessResolver: Theme.maybeBrightnessOf,
      // Android: frosted glass (blur, tint, rim) with no refraction shader,
      // which costs a frame's budget on most Android phones. Same shapes and
      // colours; iPhone keeps Apple's refraction.
      theme: _android ? const lg.GlassThemeData.minimal() : null,
      adaptiveQuality: _android,
      adaptiveConfig: _android
          ? const lg.GlassAdaptiveScopeConfig(maxQuality: lg.GlassQuality.minimal, initialQuality: lg.GlassQuality.minimal, allowStepUp: false)
          : null,
      child: const ProviderScope(child: MalaabApp()),
    ),
    installId: _boosthisInstall,
    inviteKey: const String.fromEnvironment('BOOSTHIS_PROJECT_KEY', defaultValue: _boosthisSendOnlyKey),
    appName: 'الملعب',
    issuesOnly: true,
    autoWrapNetwork: false,
  );
}

/// This app's install id on Boosthis: made once, never changed (a new one
/// registers a second app under the same project).
const _boosthisInstall = '5afe59c4-df4d-4e4e-a279-f74043402004';

/// Boosthis's send-only key for this project: it registers the app and sends
/// its readings, and reads nothing back, so it is meant to sit in the code
/// and in every published copy. Revocable on its own from the Boosthis dashboard.
const _boosthisSendOnlyKey = 'bksend_ab459e2462b05134b1751f944c0c2eb54a2fb01316c3955bdb01b4f16bf16467';

bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
