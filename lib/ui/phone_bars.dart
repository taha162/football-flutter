import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/theme.dart';

/// The phone's own bars over the app: the clock's at the top, with
/// [lightIcons] where the page is dark under it (the theme decides without
/// it), and Android's buttons at the bottom. Both are see-through: Android
/// before 15 otherwise lays a grey strip behind the clock and a black one
/// behind its buttons, whatever the page's colour.
///
/// [night]: the page is dark in the light theme too (a video, the player's card).
SystemUiOverlayStyle phoneBars(BuildContext context, {bool? lightIcons, bool night = false}) {
  final dark = night || context.colors.dark;
  final light = lightIcons ?? dark;
  // Android 9 and older keep their buttons outside the app, on black.
  final under = MediaQuery.viewPaddingOf(context).bottom > 0;
  return SystemUiOverlayStyle(
    statusBarColor: const Color(0x00000000),
    statusBarIconBrightness: light ? Brightness.light : Brightness.dark,
    statusBarBrightness: light ? Brightness.dark : Brightness.light,
    systemStatusBarContrastEnforced: false,
    systemNavigationBarColor: under ? const Color(0x00000000) : const Color(0xFF000000),
    systemNavigationBarIconBrightness: under && !dark ? Brightness.dark : Brightness.light,
  );
}

/// How high Android's three buttons reach where they lie over the app
/// (Android 10 and later): what floats at the bottom stands above them. The
/// line of the gestures, like the iPhone's, is thin enough to float over, so
/// it counts for nothing here; and a keyboard covers either.
double buttonsUnder(BuildContext context) =>
    defaultTargetPlatform == TargetPlatform.android && MediaQuery.viewPaddingOf(context).bottom > 32 ? MediaQuery.paddingOf(context).bottom : 0;
