import 'package:intl/intl.dart';

DateTime dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

String formatDue(DateTime d, bool allDay) {
  final now = DateTime.now();
  final today = dayOf(now);
  final diff = dayOf(d).difference(today).inDays;
  String day;
  if (diff == 0) {
    day = 'Сьогодні';
  } else if (diff == 1) {
    day = 'Завтра';
  } else if (diff == -1) {
    day = 'Вчора';
  } else if (diff > 1 && diff < 7) {
    day = _cap(DateFormat('EEEE', 'uk').format(d));
  } else if (d.year == now.year) {
    day = DateFormat('d MMMM', 'uk').format(d);
  } else {
    day = DateFormat('d MMMM y', 'uk').format(d);
  }
  return allDay ? day : '$day, ${DateFormat('HH:mm').format(d)}';
}

String formatTime(DateTime d) => DateFormat('HH:mm').format(d);

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
