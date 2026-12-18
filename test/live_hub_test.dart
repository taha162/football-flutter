import 'package:al_malab/core/live_hub.dart';
import 'package:al_malab/core/session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthState;

/// Records what the hub asks of the session instead of signing anyone out.
class _Auth extends AuthState {
  final ended = <String>[];
  int profileReads = 0;

  @override
  Future<void> endAccount(String status) async => ended.add(status);

  @override
  Future<void> refreshProfile() async => profileReads++;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://localhost:1', publishableKey: 'test');
  });

  // A broadcast arrives as {type, event, payload}.
  Map<String, dynamic> msg(String event, Map<String, dynamic> payload) => {'type': 'broadcast', 'event': event, 'payload': payload};

  test('an admin suspending or deleting the member signs them out', () {
    final auth = _Auth();
    final hub = LiveHub(auth, 'me');
    hub.receive('user:me', 'account', msg('account', {'status': 'suspended'}));
    hub.receive('user:me', 'account', msg('account', {'status': 'active'}));
    hub.receive('user:me', 'account', msg('account', {'status': 'deleted'}));
    expect(auth.ended, ['suspended', 'deleted']);
    hub.dispose();
  });

  test("the member's kinds reach their screens; a role reads the profile again", () {
    final auth = _Auth();
    final hub = LiveHub(auth, 'me');
    var bookings = 0, invitations = 0, friends = 0, teams = 0;
    hub.bookings.addListener(() => bookings++);
    hub.invitations.addListener(() => invitations++);
    hub.friends.addListener(() => friends++);
    hub.teams.addListener(() => teams++);
    for (final kind in ['bookings', 'bookings', 'invitations', 'friends', 'teams', 'roles', 'something-new']) {
      hub.receive('user:me', 'changed', msg('changed', {'kind': kind}));
    }
    expect((bookings, invitations, friends, teams), (2, 1, 1, 1));
    expect(auth.profileReads, 1);
    expect(auth.ended, isEmpty);
    hub.dispose();
  });

  test('banners and a public setting from the admins reach every app', () {
    final hub = LiveHub(_Auth(), 'me');
    var banners = 0;
    final keys = <String>[];
    hub.banners.addListener(() => banners++);
    hub.setting.addListener(() {
      if (hub.setting.value case final k?) keys.add(k);
    });
    hub.receive('app', 'changed', msg('changed', {'kind': 'banners'}));
    hub.receive('app', 'changed', msg('changed', {'kind': 'settings', 'key': 'app.update'}));
    hub.receive('app', 'changed', msg('changed', {'kind': 'settings', 'key': 'app.update'}));
    expect(banners, 1);
    expect(keys, ['app.update', 'app.update']);
    hub.dispose();
  });
}
