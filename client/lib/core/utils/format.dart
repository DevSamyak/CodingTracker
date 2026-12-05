import 'package:intl/intl.dart';

final NumberFormat _grouped = NumberFormat.decimalPattern();

/// `toLocaleString()` equivalent: 1151 -> "1,151".
String formatInt(int value) => _grouped.format(value);

/// "2h 30m", "2h" or "45m" - the duration format used on contest cards.
String formatDurationSeconds(int seconds) {
  final totalMinutes = (seconds / 60).round();
  final hours = totalMinutes ~/ 60;
  final minutes = totalMinutes % 60;
  if (hours > 0) {
    return minutes > 0 ? '${hours}h ${minutes}m' : '${hours}h';
  }
  return '${minutes}m';
}

/// Local calendar day key, `YYYY-MM-DD`.
String dateKey(DateTime date) {
  final d = date.toLocal();
  final m = d.month.toString().padLeft(2, '0');
  final day = d.day.toString().padLeft(2, '0');
  return '${d.year}-$m-$day';
}

String todayKey() => dateKey(DateTime.now());

String yesterdayKey() {
  final n = DateTime.now();
  return dateKey(DateTime(n.year, n.month, n.day - 1));
}

bool isSameDay(DateTime a, DateTime b) {
  final x = a.toLocal();
  final y = b.toLocal();
  return x.year == y.year && x.month == y.month && x.day == y.day;
}

bool isTomorrow(DateTime date) {
  final n = DateTime.now();
  return isSameDay(date, DateTime(n.year, n.month, n.day + 1));
}

/// "MMM d, HH:mm" in the device's local time, e.g. "May 23, 17:30".
String formatContestDate(DateTime date) =>
    DateFormat('MMM d, HH:mm').format(date.toLocal());

/// "MMM d, yyyy", e.g. "May 23, 2026".
String formatFullDate(DateTime date) =>
    DateFormat('MMM d, yyyy').format(date.toLocal());

/// "FRI, MAY 22" style header label.
String formatHeaderDate(DateTime date) =>
    DateFormat('EEE, MMM d').format(date).toUpperCase();
