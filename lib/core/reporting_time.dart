import 'package:timezone/timezone.dart' as tz;

// Asia/Kolkata has maintained a fixed UTC+05:30 offset since 1945, so a single
// static location avoids synchronously parsing the global tzdb on startup.
final reportingZone = tz.Location(
  'Asia/Kolkata',
  [tz.minTime],
  const [0],
  const [
    tz.TimeZone(
      Duration(hours: 5, minutes: 30),
      isDst: false,
      abbreviation: 'IST',
    ),
  ],
);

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
