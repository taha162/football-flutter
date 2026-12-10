import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app.dart';
import 'core/config.dart';
import 'core/texts.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Apple's Liquid Glass (refraction, rim light) drawn by shaders, warmed up once.
  await lg.LiquidGlassWidgets.initialize();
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
  );
  runApp(
    lg.LiquidGlassWidgets.wrap(
      brightnessResolver: Theme.maybeBrightnessOf,
      child: const ProviderScope(child: MalaabApp()),
    ),
  );
}
