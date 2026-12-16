import 'package:intl/intl.dart';

/// Dates are plain local calendar days as 'yyyy-MM-dd' strings (like the
/// prototype), so comparisons are simple string comparisons.
final _ymd = DateFormat('yyyy-MM-dd');

String ymd(DateTime d) => _ymd.format(d);

DateTime parseYmd(String s) {
  final p = s.split('-').map(int.parse).toList();
  return DateTime(p[0], p[1], p[2], 12);
}

bool isYmd(String? s) => s != null && RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(s);

String addDays(String day, int n) {
  final d = parseYmd(day);
  return ymd(DateTime(d.year, d.month, d.day + n, 12));
}

/// Day + n months, clamped to the month's last day (Jan 31 + 1 → Feb 28/29).
String addMonths(String day, int n) {
  final d = parseYmd(day);
  final first = DateTime(d.year, d.month + n, 1, 12);
  final last = DateTime(first.year, first.month + 1, 0).day;
  return ymd(DateTime(first.year, first.month, d.day > last ? last : d.day, 12));
}

/// 'HH:mm' from a Postgres time ('18:30:00') or null.
String? hhmm(Object? v) {
  if (v == null) return null;
  final s = v.toString();
  if (s.isEmpty) return null;
  return s.length >= 5 ? s.substring(0, 5) : s;
}

/// "Tue, 15 Dec at 18:00"
String whenLabel(String? date, String? time) {
  if (date == null || date.isEmpty) return '';
  return DateFormat('EEE, d MMM').format(parseYmd(date)) + (time != null && time.isNotEmpty ? ' at $time' : '');
}

/// "Tuesday, Dec 15"
String longDayLabel(String day) => DateFormat('EEEE, MMM d').format(parseYmd(day));

String relativeTime(DateTime t, DateTime now) {
  final d = now.difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  if (d.inDays < 7) return '${d.inDays} d ago';
  return DateFormat('d MMM').format(t);
}

String formatInr(num v) => '₹${NumberFormat.decimalPattern('en_IN').format(v)}';
