import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/config.dart' show siteUrl;
import '../core/links.dart';

/// Web addresses in a text: "https://…", "http://…" or "www.…", without the
/// punctuation that often follows them in a sentence.
final _link = RegExp(r'''(?:https?://|www\.)[^\s<>"']+''', caseSensitive: false);
const _trailing = '.,;:!?)]}»"\'،؛؟';

/// The parts of [text]: plain runs and links (with the address to open).
List<({String text, Uri? uri})> splitLinks(String text) {
  final parts = <({String text, Uri? uri})>[];
  var at = 0;
  for (final m in _link.allMatches(text)) {
    var end = m.end;
    while (end > m.start && _trailing.contains(text[end - 1])) {
      end--;
    }
    final raw = text.substring(m.start, end);
    final uri = Uri.tryParse(raw.toLowerCase().startsWith('www.') ? 'https://$raw' : raw);
    if (uri == null || uri.host.isEmpty || (uri.scheme != 'https' && uri.scheme != 'http')) continue;
    if (m.start > at) parts.add((text: text.substring(at, m.start), uri: null));
    parts.add((text: raw, uri: uri));
    at = end;
  }
  if (at < text.length) parts.add((text: text.substring(at), uri: null));
  return parts;
}

/// The app's own page for a link to the site (a shared match, venue or
/// tournament), or null.
String? appRouteFor(Uri uri) {
  final site = Uri.tryParse(siteUrl);
  if (site == null || uri.host.toLowerCase() != site.host.toLowerCase()) return null;
  final path = uri.path.replaceFirst(RegExp(r'^/(ar|en)(?=/)'), '');
  final route = screenFor(path + (uri.hasQuery ? '?${uri.query}' : ''));
  return route == '/' ? null : route;
}

/// Opens a link the way the member's phone would: the app made for it when
/// there is one (Instagram, YouTube, Maps…), otherwise their own browser (on
/// Android the phone asks which one when none is set as default). A link to
/// one of the app's own pages opens that page here.
Future<void> openLink(BuildContext context, Uri uri) async {
  final route = appRouteFor(uri);
  if (route != null) {
    context.push(route);
    return;
  }
  try {
    if (await launchUrl(uri, mode: LaunchMode.externalNonBrowserApplication)) return;
  } catch (_) {}
  try {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {}
}
