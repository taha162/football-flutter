/// A name as it is looked for: however the member writes its alef, its last
/// ta or ya, with vowel marks or without, in capitals or not.
String foldName(String s) => s
    .toLowerCase()
    .replaceAll(RegExp('[\u064B-\u0652\u0670\u0640]'), '')
    .replaceAll(RegExp('[أإآٱ]'), 'ا')
    .replaceAll('ة', 'ه')
    .replaceAll('ى', 'ي')
    .replaceAll('ؤ', 'و')
    .replaceAll('ئ', 'ي')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// The start of a username in what was typed (with or without its @), or null
/// where it can't be one. Usernames are Latin letters, digits and _.
String? usernameStart(String typed) {
  final t = typed.trim().replaceFirst(RegExp('^@+'), '').toLowerCase();
  return RegExp(r'^[a-z][a-z0-9_.]{1,19}$').hasMatch(t) ? t : null;
}
