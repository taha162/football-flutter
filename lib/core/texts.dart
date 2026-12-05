import 'dart:convert';

import 'package:flutter/services.dart';

/// The site's own Arabic texts (`messages/ar.json`, as the React Native app
/// syncs them), so the app says exactly what the site says.
class Texts {
  Texts._(this._tree);

  final Map<String, dynamic> _tree;
  static Texts? _instance;

  static Future<void> load() async {
    final raw = await rootBundle.loadString('assets/texts/ar.json');
    _instance = Texts._(jsonDecode(raw) as Map<String, dynamic>);
  }

  /// For tests: texts from a map.
  static void useForTests(Map<String, dynamic> tree) => _instance = Texts._(tree);

  static Texts get instance => _instance ?? (throw StateError('Texts.load() first'));

  String? raw(String path) {
    final node = this.node(path);
    return node is String ? node : null;
  }

  /// A whole part of the texts (a policy page with its sections), or null.
  Object? node(String path) {
    dynamic node = _tree;
    for (final part in path.split('.')) {
      if (node is Map<String, dynamic> && node.containsKey(part)) {
        node = node[part];
      } else {
        return null;
      }
    }
    return node;
  }
}

/// A site text by its path, filled in: `st('errors.generic')`,
/// `st('matches.spots', {'count': 3})`. A missing path shows the path, so it is
/// noticed rather than blank.
String st(String path, [Map<String, Object?> args = const {}]) {
  final text = Texts.instance.raw(path);
  return text == null ? path : formatMessage(text, args);
}

bool hasText(String path) => Texts.instance.raw(path) != null;

/// Arabic's plural forms (CLDR): zero, one, two, few (3–10), many (11–99),
/// other. Written out, as in the React Native app: the phones' engines don't
/// all carry the rules.
String arabicPlural(num n) {
  if (n != n.truncate()) return 'other';
  final i = n.toInt();
  final r = i.abs() % 100;
  if (i == 0) return 'zero';
  if (i == 1) return 'one';
  if (i == 2) return 'two';
  if (r >= 3 && r <= 10) return 'few';
  if (r >= 11 && r <= 99) return 'many';
  return 'other';
}

/// The text inside the braces that open at [start] (nested braces kept).
(String, int) _block(String src, int start) {
  var depth = 0;
  for (var i = start; i < src.length; i++) {
    if (src[i] == '{') {
      depth++;
    } else if (src[i] == '}') {
      depth--;
      if (depth == 0) return (src.substring(start + 1, i), i + 1);
    }
  }
  return (src.substring(start + 1), src.length);
}

final _caseKey = RegExp(r'\s*([=\w]+)\s*');

/// "zero {…} one {…} other {…}" → its cases.
Map<String, String> _cases(String src) {
  final out = <String, String>{};
  var i = 0;
  while (i < src.length) {
    final m = _caseKey.matchAsPrefix(src, i);
    if (m == null || m.end >= src.length || src[m.end] != '{') break;
    final (body, end) = _block(src, m.end);
    out[m.group(1)!] = body;
    i = end;
  }
  return out;
}

final _tags = RegExp(r'</?[a-z]+>');

/// Fills a site text the way the site does (ICU messages): `{name}`,
/// `{count, plural, …}` with Arabic's six forms and `#`, and
/// `{x, select, …}`. Rich-text tags (`<b>…</b>`) become plain text.
String formatMessage(String text, [Map<String, Object?> args = const {}]) {
  final out = StringBuffer();
  var i = 0;
  while (i < text.length) {
    final open = text.indexOf('{', i);
    if (open == -1) {
      out.write(text.substring(i));
      break;
    }
    out.write(text.substring(i, open));
    final (inner, end) = _block(text, open);
    i = end;
    final comma = inner.indexOf(',');
    if (comma == -1) {
      final key = inner.trim();
      out.write(args[key] != null ? '${args[key]}' : '{$key}');
      continue;
    }
    final key = inner.substring(0, comma).trim();
    final rest = inner.substring(comma + 1);
    final kindEnd = rest.indexOf(',');
    final kind = (kindEnd == -1 ? rest : rest.substring(0, kindEnd)).trim();
    final options = _cases(kindEnd == -1 ? '' : rest.substring(kindEnd + 1));
    final value = args[key];
    if (kind == 'plural') {
      final n = value is num ? value : num.tryParse('${value ?? 0}') ?? 0;
      final shown = n == n.truncate() ? '${n.toInt()}' : '$n';
      final chosen = options['=$shown'] ?? options[arabicPlural(n)] ?? options['other'] ?? '';
      out.write(formatMessage(chosen.replaceAll('#', shown), args));
    } else {
      final word = value == true
          ? 'yes'
          : value == false
          ? 'no'
          : '${value ?? ''}';
      out.write(formatMessage(options[word] ?? options['other'] ?? '', args));
    }
  }
  return out.toString().replaceAll(_tags, '');
}
