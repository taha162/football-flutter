import 'texts.dart';

/// The site's wording for an error code from the site or the database.
String errorText(String? code) {
  if (code == null || code.isEmpty) return st('errors.generic');
  if (code == 'network') return 'لا يوجد اتصال بالإنترنت. تحقّق من الشبكة ثم أعد المحاولة.';
  // The site answered, but not as it should: its fault, not the member's connection.
  if (code == 'server_slow') return 'تأخّر الرد من الخادم. أعد المحاولة بعد قليل.';
  if (code == 'server_error') return 'حدث خطأ في الخادم، ونحن نعمل عليه. أعد المحاولة بعد قليل.';
  if (hasText('errors.$code')) return st('errors.$code');
  if (hasText('validation.$code')) return st('validation.$code');
  return st('errors.generic');
}

/// A field's own message (invalid_phone, required…).
String fieldText(String code) {
  if (hasText('validation.$code')) return st('validation.$code');
  return errorText(code);
}
