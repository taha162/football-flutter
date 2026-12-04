/// Times as the site shows them: Baghdad time (UTC+3 all year: Iraq keeps no
/// summer time), in Arabic, without relying on the phone's date settings.
library;

const _days = ['الأحد', 'الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت'];
const _months = ['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];
const _offset = Duration(hours: 3);

DateTime _baghdad(DateTime t) => t.toUtc().add(_offset);

/// Dart's weekday is 1 (Monday) … 7 (Sunday); the list starts on Sunday.
String _dayName(DateTime d) => _days[d.weekday % 7];

String formatTime(String iso) {
  final d = _baghdad(DateTime.parse(iso));
  final h = d.hour;
  final m = d.minute.toString().padLeft(2, '0');
  return '${h % 12 == 0 ? 12 : h % 12}:$m ${h < 12 ? 'ص' : 'م'}';
}

String formatDay(String iso, {DateTime? now}) {
  final d = _baghdad(DateTime.parse(iso));
  final today = _baghdad(now ?? DateTime.now());
  final days = DateTime.utc(d.year, d.month, d.day).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
  if (days == 0) return 'اليوم';
  if (days == 1) return 'غداً';
  if (days == -1) return 'أمس';
  return '${_dayName(d)} ${d.day} ${_months[d.month - 1]}';
}

String formatDateTime(String iso) => '${formatDay(iso)}، ${formatTime(iso)}';

/// The list of conversations: the time today, else the day.
String formatListTime(String iso) => formatDay(iso) == 'اليوم' ? formatTime(iso) : formatDay(iso);

/// A match ticket's date stub.
({String weekday, String day, String month, String time}) dateParts(String iso) {
  final d = _baghdad(DateTime.parse(iso));
  final label = formatDay(iso);
  return (weekday: label == 'اليوم' || label == 'غداً' ? label : _dayName(d), day: '${d.day}', month: _months[d.month - 1], time: formatTime(iso));
}

final _thousands = RegExp(r'\B(?=(\d{3})+(?!\d))');

String formatPrice(num amount, [String currency = 'IQD']) {
  if (amount == 0) return 'مجاناً';
  final n = amount.round().toString().replaceAll(_thousands, ',');
  return currency == 'IQD' ? '$n د.ع' : '$n $currency';
}

/// "5v5" → "5 × 5".
String formatLabel(String format) => format.replaceFirst('v', ' × ');
