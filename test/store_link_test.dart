import 'package:al_malab/core/app_update.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const ios = 'https://apps.apple.com/app/id6852158965', android = 'https://play.google.com/store/apps/details?id=com.almalab.app';

  test('"update" opens the app on its store, whatever else was written there before', () {
    for (final given in [null, '', 7, 'nonsense', 'https://instagram.com/someone', 'http://apps.apple.com/app/id1', 'https://apps.apple.com.example.com/app']) {
      expect(storeLink(TargetPlatform.iOS, given), ios);
      expect(storeLink(TargetPlatform.android, given), android);
    }
  });

  test('the admins\' link when it is on that store', () {
    const iraq = 'https://apps.apple.com/iq/app/id6852158965';
    expect(storeLink(TargetPlatform.iOS, ' $iraq '), iraq);
    expect(storeLink(TargetPlatform.android, iraq), android);
    expect(storeLink(TargetPlatform.android, '$android&hl=ar'), '$android&hl=ar');
  });
}
