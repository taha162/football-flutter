import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app.dart';
import 'core/config.dart';
import 'core/texts.dart';
import 'core/net.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Apple's Liquid Glass (refraction, rim light) drawn by shaders, warmed up
  // once on iPhone. Android draws the same glass without shaders (below).
  await lg.LiquidGlassWidgets.initialize(enablePerformanceMonitor: false, warmUpMode: _android ? lg.GlassWarmUpMode.never : lg.GlassWarmUpMode.auto);
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  await Texts.load();
  await _start();
}

/// Asks the site where the database is, then opens the app. The session is
/// kept by supabase_flutter in the app's own storage (SharedPreferences), so
/// it survives the app being re-signed or reinstalled over itself.
Future<void> _start() async {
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
  runApp(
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
  );
}

bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
