import 'package:flutter/gestures.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/config.dart' show siteUrl;
import '../core/links.dart';
import '../core/theme.dart';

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

/// A message's text with its links tappable (underlined, in the accent
/// colour). Without links it is ordinary selectable text.
class LinkText extends StatefulWidget {
  const LinkText(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  State<LinkText> createState() => _LinkTextState();
}

class _LinkTextState extends State<LinkText> {
  final _taps = <TapGestureRecognizer>[];

  @override
  void dispose() {
    for (final t in _taps) {
      t.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final style = widget.style ?? TextStyle(fontFamily: Fonts.text, fontSize: 15, color: c.ink, height: 1.45);
    final parts = splitLinks(widget.text);
    if (parts.every((p) => p.uri == null)) return SelectableText(widget.text, style: style);
    for (final t in _taps) {
      t.dispose();
    }
    _taps.clear();
    return Text.rich(
      TextSpan(
        style: style,
        children: [
          for (final p in parts)
            if (p.uri == null)
              TextSpan(text: p.text)
            else
              TextSpan(
                text: p.text,
                style: TextStyle(color: c.accentText, decoration: TextDecoration.underline, decorationColor: c.accentText),
                recognizer: (TapGestureRecognizer()..onTap = () => openLink(context, p.uri!)).also(_taps.add),
              ),
        ],
      ),
    );
  }
}

extension<T> on T {
  T also(void Function(T) f) {
    f(this);
    return this;
  }
}
