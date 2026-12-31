/// Times as the site shows them: Baghdad time (UTC+3 all year: Iraq keeps no
/// summer time), in Arabic, without relying on the phone's date settings.
library;

const _days = ['الأحد', 'الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت'];
const _months = ['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];
const _offset = Duration(hours: 3);

DateTime _baghdad(DateTime t) => t.toUtc().add(_offset);

/// Dart's weekday is 1 (Monday) … 7 (Sunday); the list starts on Sunday.
String _dayName(DateTime d) => _days[d.weekday % 7];

/// Keeps a figure and what it counts on the same line (a price and its
/// currency, an hour and its half of the day).
const _with = '\u00A0';

String formatTime(String iso) {
  final d = _baghdad(DateTime.parse(iso));
  final h = d.hour;
  final m = d.minute.toString().padLeft(2, '0');
  return '${h % 12 == 0 ? 12 : h % 12}:$m$_with${h < 12 ? 'ص' : 'م'}';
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
  return [n, currency == 'IQD' ? 'د.ع' : currency].join(_with);
}

/// "5v5" → "5 × 5".
String formatLabel(String format) => format.replaceFirst('v', ' × ');

const _shortDays = ['أحد', 'اثنين', 'ثلاثاء', 'أربعاء', 'خميس', 'جمعة', 'سبت'];

/// The next [count] days in Baghdad: "YYYY-MM-DD" and how to say it (اليوم، غداً، خميس 12 ديسمبر).
List<({String date, String label})> comingDays(int count, {DateTime? now}) {
  final start = _baghdad(now ?? DateTime.now());
  return [
    for (var i = 0; i < count; i++)
      () {
        final d = DateTime.utc(start.year, start.month, start.day + i);
        final date = '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
        final word = i == 0 ? 'اليوم' : (i == 1 ? 'غداً' : _shortDays[d.weekday % 7]);
        return (date: date, label: '$word ${d.day} ${_months[d.month - 1]}');
      }(),
  ];
}

/// "20:30" → "8:30 م".
String clock(String hhmm) {
  final parts = hhmm.split(':');
  final h = int.tryParse(parts.first) ?? 0;
  final m = parts.length > 1 ? parts[1].padLeft(2, '0') : '00';
  return '${h % 12 == 0 ? 12 : h % 12}:$m$_with${h < 12 ? 'ص' : 'م'}';
}

/// A moment as the day and the time in Baghdad: ("2026-12-05", "20:30").
({String day, String time}) baghdadParts(String iso) {
  final d = _baghdad(DateTime.parse(iso));
  String two(int n) => n.toString().padLeft(2, '0');
  return (day: '${d.year}-${two(d.month)}-${two(d.day)}', time: '${two(d.hour)}:${two(d.minute)}');
}
