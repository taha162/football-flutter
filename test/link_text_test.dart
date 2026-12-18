import 'package:al_malab/ui/link_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('links in a message: found, without the punctuation after them', () {
    final parts = splitLinks('شوف هذا https://example.com/a?b=1. وهذا www.instagram.com/almalab، تمام');
    final links = parts.where((p) => p.uri != null).toList();
    expect(links.map((p) => p.text), ['https://example.com/a?b=1', 'www.instagram.com/almalab']);
    expect(links[1].uri.toString(), 'https://www.instagram.com/almalab');
    expect(parts.map((p) => p.text).join(), 'شوف هذا https://example.com/a?b=1. وهذا www.instagram.com/almalab، تمام');
  });

  test('only web links: other schemes and plain text stay text', () {
    expect(splitLinks('javascript:alert(1) و ftp://x.y').every((p) => p.uri == null), isTrue);
    expect(splitLinks('لا روابط هنا').single.uri, isNull);
  });

  test("a link to the site's shared pages opens the app's own page", () {
    expect(
      appRouteFor(Uri.parse('https://al-malab.vercel.app/ar/matches/0b3f1c2e-1111-4222-8333-944455556666')),
      '/match/0b3f1c2e-1111-4222-8333-944455556666',
    );
    expect(appRouteFor(Uri.parse('https://example.com/ar/matches/0b3f1c2e-1111-4222-8333-944455556666')), isNull);
  });
}
