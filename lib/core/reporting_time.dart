import 'package:timezone/data/latest.dart' as database;
import 'package:timezone/timezone.dart' as tz;

final reportingZone = _loadReportingZone();

tz.Location _loadReportingZone() {
  database.initializeTimeZones();
  return tz.getLocation('Asia/Kolkata');
}

tz.TZDateTime reportingTime(DateTime instant) =>
    tz.TZDateTime.from(instant, reportingZone);

tz.TZDateTime reportingDate(
  int year,
  int month,
  int day, [
  int hour = 0,
  int minute = 0,
]) => tz.TZDateTime(reportingZone, year, month, day, hour, minute);

String reportingDateLabel(DateTime instant) {
  final local = reportingTime(instant);
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${local.day} ${months[local.month - 1]} ${local.year}';
}

String reportingClock(DateTime instant) {
  final local = reportingTime(instant);
  return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}
