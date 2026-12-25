import 'dart:io';

import 'package:al_malab/core/home_widget_sync.dart';
import 'package:flutter_test/flutter_test.dart';

/// One app id everywhere. A place left behind fails without a word: an empty
/// widget, no notifications, or links that don't open the app.
void main() {
  String read(String path) => File(path).readAsStringSync();
  final id = RegExp(r'^val appId = "(.+)"$', multiLine: true).firstMatch(read('android/app/build.gradle.kts'))![1]!;

  test('Android: the code, the widget and the launch check', () {
    final code = Directory('android/app/src/main/kotlin/${id.replaceAll('.', '/')}').listSync().cast<File>();
    expect(code, isNotEmpty);
    for (final f in code) {
      expect(f.readAsStringSync(), startsWith('package $id\n'), reason: f.path);
    }
    expect(androidWidget, '$id.NextMatchWidgetProvider');
    expect(RegExp(r'(?:monkey -p|pidof) (com\.\S+)').allMatches(read('.github/workflows/android.yml')).map((m) => m[1]).toSet(), {id});
  });

  test('iPhone: the app, its widget and the group they share', () {
    final ids = RegExp(r'PRODUCT_BUNDLE_IDENTIFIER = (.+);').allMatches(read('ios/Runner.xcodeproj/project.pbxproj')).map((m) => m[1]).toSet();
    expect(ids, {id, '$id.NextMatchWidget', '$id.NotificationService', '$id.RunnerTests'});
    expect(widgetAppGroup, 'group.$id');
    for (final path in ['ios/Runner/Runner.entitlements', 'ios/NextMatchWidget/NextMatchWidget.entitlements']) {
      expect(read(path), contains('<string>group.$id</string>'), reason: path);
    }
    for (final path in ['ios/Runner/AppDelegate.swift', 'ios/NextMatchWidget/NextMatchWidget.swift']) {
      expect(read(path), contains('static let appGroup = "group.$id"'), reason: path);
    }
  });
}
