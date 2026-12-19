import 'package:al_malab/data/teams.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only a real id goes into the team page filter', () {
    expect(isUuid('7c9e6679-7425-40de-944b-e07fc1f90ae7'), isTrue);
    expect(isUuid('7C9E6679-7425-40DE-944B-E07FC1F90AE7'), isTrue);
    // Text that would add conditions to the filter expression.
    expect(isUuid('7c9e6679-7425-40de-944b-e07fc1f90ae7,status.eq.cancelled'), isFalse);
    expect(isUuid('x,team_id.not.is.null'), isFalse);
    expect(isUuid(''), isFalse);
  });

  test('a page asked for with anything but an id loads nothing, without asking the database', () async {
    final page = await loadTeamPage('x),or(id.not.is.null', 'u');
    expect(page.team, isNull);
    expect(page.matches, isEmpty);
  });
}
