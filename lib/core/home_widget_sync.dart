/// The home-screen widget (iPhone WidgetKit, Android AppWidget): the app
/// writes the member's next match into storage the widget can read, and a
/// tap on the widget opens that match.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;

import 'links.dart';

import 'package:home_widget/home_widget.dart';

import '../data/models.dart';
import '../features/opening/opening_look.dart';

/// Shared between the app and the iPhone widget extension (App Group).
const widgetAppGroup = 'group.com.almalab.flutter';

/// The iPhone widget's `kind`, and the Android provider's class name.
const _iosWidget = 'NextMatchWidget';
const _androidWidget = 'com.almalab.al_malab.NextMatchWidgetProvider';

const _days = ['الأحد', 'الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت'];
const _months = ['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];

/// What the widget shows. A plain date ("الخميس 12 ديسمبر"), never "today"
/// or "tomorrow": the widget may be read a day after it was written. The
/// start and end are kept in milliseconds (as text, read the same way on both
/// systems) so the widget can count down and
/// stop showing a match that is over.
Map<String, String?> widgetEntries(MatchCard? next) {
  if (next == null) {
    return const {
      'match_id': null,
      'match_title': null,
      'match_date': null,
      'match_time': null,
      'match_place': null,
      'match_players': null,
      'match_starts': null,
      'match_ends': null,
    };
  }
  final starts = DateTime.parse(next.startsAt).toUtc();
  final baghdad = starts.add(const Duration(hours: 3));
  final h = baghdad.hour;
  final time = '${h % 12 == 0 ? 12 : h % 12}:${baghdad.minute.toString().padLeft(2, '0')} ${h < 12 ? 'ص' : 'م'}';
  return {
    'match_id': next.id,
    'match_title': next.title.isEmpty ? 'مباراة' : next.title,
    'match_date': '${_days[baghdad.weekday % 7]} ${baghdad.day} ${_months[baghdad.month - 1]}',
    'match_time': time,
    'match_place': next.place,
    'match_players': '${next.confirmedCount + next.reservedSpots}/${next.totalPlayers}',
    'match_starts': '${starts.millisecondsSinceEpoch}',
    'match_ends': '${DateTime.parse(next.endsAt).toUtc().millisecondsSinceEpoch}',
  };
}

/// Where a tap on the widget leads. Only a match id made of the characters
/// ids are made of is accepted, so a crafted link can't open any other page.
String? widgetRoute(Uri? uri) {
  if (uri == null) return null;
  // A shared link opened from the site (almalab://open?to=/venues/…): only the
  // app's own screens, the rest is home.
  if (uri.host == 'open') return screenFor(uri.queryParameters['to'] ?? '/');
  final id = uri.queryParameters['id'];
  if (uri.host == 'match' && id != null && RegExp(r'^[0-9a-fA-F-]{8,64}$').hasMatch(id)) return '/match/$id';
  return '/';
}

bool get _supported => !kIsWeb && (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.android);

String? _lastWritten;

/// Writes the next match (or nothing, after sign-out) and asks the widget to
/// redraw. Never fails the caller: a phone without the widget, or an
/// unsigned iPhone build whose App Group isn't granted, just keeps its old
/// widget.
Future<void> syncHomeWidget(MatchCard? next) async {
  // Also for the opening's line: «مباراتك اليوم …».
  unawaited(Opening.rememberMatch(next?.startsAt));
  if (!_supported) return;
  final entries = widgetEntries(next);
  final key = entries.toString();
  if (key == _lastWritten) return;
  var saved = false;
  // iPhone: also where an install without the App Group (re-signed with a
  // certificate, as ESign or Scarlet do) still shares it with the widget:
  // the team's keychain (ios/Runner/AppDelegate.swift, WidgetStore). The
  // widget there stayed empty, whatever the next match.
  if (defaultTargetPlatform == TargetPlatform.iOS) {
    try {
      saved =
          await _widget.invokeMethod<bool>('save', {
            for (final e in entries.entries)
              if (e.value != null) e.key: e.value,
          }) ??
          false;
    } catch (e) {
      debugPrint('home widget (keychain): $e');
    }
  }
  try {
    await HomeWidget.setAppGroupId(widgetAppGroup);
    for (final e in entries.entries) {
      await HomeWidget.saveWidgetData<String>(e.key, e.value);
    }
    await HomeWidget.updateWidget(iOSName: _iosWidget, qualifiedAndroidName: _androidWidget);
    saved = true;
  } catch (e) {
    debugPrint('home widget: $e');
  }
  if (saved) _lastWritten = key;
}

const _widget = MethodChannel('malaab/widget');

/// Opens the match the widget was tapped on: the tap that started the app,
/// and every tap while it runs.
StreamSubscription<Uri?>? listenToWidgetTaps(void Function(String route) open) {
  if (!_supported) return null;
  HomeWidget.setAppGroupId(widgetAppGroup).catchError((_) => null);
  HomeWidget.initiallyLaunchedFromHomeWidget().then((uri) {
    final route = widgetRoute(uri);
    if (route != null && route != '/') open(route);
  }, onError: (_) {});
  return HomeWidget.widgetClicked.listen((uri) {
    final route = widgetRoute(uri);
    if (route != null) open(route);
  }, onError: (_) {});
}
