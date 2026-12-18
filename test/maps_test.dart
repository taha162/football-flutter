import 'package:al_malab/ui/bits.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('iPhone offers Apple Maps and Google Maps, and Waze when the phone has it', () {
    final apps = mapAppsFor(33.31, 44.36, directions: true);
    expect(apps.map((a) => a.label), ['خرائط Apple', 'خرائط Google']);
    expect(apps[0].uri.toString(), 'maps://?daddr=33.31,44.36&dirflg=d');
    // Without the Google Maps app: its site.
    expect(apps[1].uri.toString(), 'https://www.google.com/maps/dir/?api=1&destination=33.31,44.36');
    final all = mapAppsFor(33.31, 44.36, directions: true, hasGoogle: true, hasWaze: true);
    expect(all.map((a) => a.label), ['خرائط Apple', 'خرائط Google', 'Waze']);
    expect(all[1].uri.scheme, 'comgooglemaps');
    expect(all[2].uri.toString(), 'waze://?ll=33.31,44.36&navigate=yes');
  });

  test("a place is shown with its name, safely in the link", () {
    final apps = mapAppsFor(33.31, 44.36, name: 'ملعب الأندلس & النخيل', directions: false, hasGoogle: true, hasWaze: true);
    expect(apps[0].uri.scheme, 'maps');
    expect(apps[0].uri.queryParameters['q'], 'ملعب الأندلس & النخيل');
    expect(apps[0].uri.queryParameters['ll'], '33.31,44.36');
    expect(apps[1].uri.toString(), 'comgooglemaps://?q=33.31,44.36&center=33.31,44.36&zoom=16');
    expect(apps[2].uri.toString(), 'waze://?ll=33.31,44.36');
  });
}
