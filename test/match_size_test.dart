import 'package:al_malab/features/match/match_form.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a match records the size nearest to its number of players', () {
    expect(formatForPlayers(10), '5v5');
    expect(formatForPlayers(12), '6v6');
    expect(formatForPlayers(14), '7v7');
    expect(formatForPlayers(22), '11v11');
    expect(formatForPlayers(20), '9v9');
    expect(formatForPlayers(2), '5v5');
    expect(formatForPlayers(40), '11v11');
  });
}
