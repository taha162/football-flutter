import 'package:al_malab/core/links.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test("a notification from the admins to everyone opens their link: a page of the site or a web address", () {
    expect(notificationHref('broadcast', {'link': '/tournaments'}), '/tournaments');
    expect(notificationHref('broadcast', {'link': 'https://example.com/winter'}), 'https://example.com/winter');
    expect(notificationHref('broadcast', {}), '/notifications');
    // "//…" is another site; anything else isn't a link.
    expect(notificationHref('broadcast', {'link': '//evil.example/x'}), '/notifications');
    expect(notificationHref('broadcast', {'link': 'javascript:alert(1)'}), '/notifications');
    // A match in the payload doesn't take over the admins' link.
    expect(notificationHref('broadcast', {'link': '/venues', 'match_id': 'x'}), '/venues');
  });
}
