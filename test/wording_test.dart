import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/texts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() => Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>));

  test('hours read as Arabic counts them', () {
    expect(st('matchDetail.leavePolicy', {'hours': 6}), contains('قبل أقل من 6 ساعات'));
    expect(st('matchDetail.leavePolicy', {'hours': 1}), contains('ساعة واحدة'));
    expect(st('matchDetail.leavePolicy', {'hours': 2}), contains('ساعتين'));
    expect(st('matchDetail.leavePolicy', {'hours': 24}), contains('24 ساعة'));
    expect(st('booking.cancellationRule', {'hours': 12}), contains('12 ساعة'));
  });

  test('the corrected wording', () {
    final all = File('assets/texts/ar.json').readAsStringSync();
    expect(all, isNot(contains('يتثبت الحجز')));
    expect(all, isNot(contains('لم تُدخل تكلفة')));
  });

  // The owner's rule: no long dash and no angle quotes in anything people read.
  test('no long dash or angle quotes in the texts or the screens', () {
    final banned = RegExp('[«»—]');
    expect(banned.allMatches(File('assets/texts/ar.json').readAsStringSync()), isEmpty);
    final found = [
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart')))
        for (final (i, line) in f.readAsLinesSync().indexed)
          // Not the comments, nor the punctuation a link ends before.
          if (banned.hasMatch(line.replaceFirst(RegExp(r'(^|\s)//.*$'), '')) && !f.path.endsWith('link_text.dart')) '${f.path}:${i + 1}',
    ];
    expect(found, isEmpty);
  });
}
