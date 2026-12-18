/// The pure-Dart Boosthis API, reached through the Flutter adapter.
///
/// An app lists ONE Boosthis package in its pubspec — `boosthis_flutter` —
/// and still calls everything the guide documents (`Kit`, `Instrument`,
/// `NetworkSampler`, `Trace`, `Boosthis`, ...) through this import:
///
///     import 'package:boosthis_flutter/core.dart';
///
/// It is exactly what `package:boosthis/boosthis.dart` exports, so an app that
/// already imports that (the older two-package wiring) keeps working
/// unchanged, and a file may import both.
///
/// Kept apart from `boosthis_flutter.dart` on purpose: that barrel exports only
/// the few names the wiring needs, so it cannot start colliding with a name an
/// existing app already imports from elsewhere (`Trace`, for one, is also a
/// class in `package:stack_trace`).
library boosthis_flutter.core;

export 'package:boosthis/boosthis.dart';
