import 'dart:math';

import 'package:flutter/material.dart';

import '../../core/reporting_time.dart';
import '../ledger/ledger.dart';

const maxReminderTitleLength = 60;
const maxRemindersPerAccount = 50;

enum ReminderCategory {
  sip('SIP investment', Icons.autorenew_rounded),
  stocks('Recurring stocks', Icons.show_chart_rounded),
  mutualFunds('Mutual funds', Icons.pie_chart_outline_rounded),
  emi('EMI payment', Icons.request_quote_outlined),
  insurance('Insurance premium', Icons.verified_user_outlined),
  rent('Rent', Icons.home_work_outlined),
  subscription('Subscription', Icons.subscriptions_outlined),
  other('Other deduction', Icons.event_repeat_outlined);

  const ReminderCategory(this.label, this.icon);
  final String label;
  final IconData icon;

  static ReminderCategory fromStorage(Object? raw) =>
      ReminderCategory.values.where((v) => v.name == raw).firstOrNull ??
      ReminderCategory.other;
}

enum RecurrenceFrequency {
  once('One-time', 'once'),
  daily('Daily', 'daily'),
  weekly('Weekly', 'weekly'),
  monthly('Monthly', 'monthly'),
  yearly('Yearly', 'yearly'),
  customDays('Every N days', 'custom_days'),
  customMonths('Every N months', 'custom_months');

  const RecurrenceFrequency(this.label, this.storageName);
  final String label;
  final String storageName;

  bool get usesMonthEndPolicy =>
      this == monthly || this == yearly || this == customMonths;

  static RecurrenceFrequency fromStorage(Object? raw) =>
      RecurrenceFrequency.values
          .where((v) => v.storageName == raw || v.name == raw)
          .firstOrNull ??
      RecurrenceFrequency.monthly;
}

enum MonthEndPolicy {
  lastValidDay('Use last valid day of month', 'last_valid_day'),
  skip('Skip shorter months', 'skip');

  const MonthEndPolicy(this.label, this.storageName);
  final String label;
  final String storageName;

  static MonthEndPolicy fromStorage(Object? raw) =>
      MonthEndPolicy.values
          .where((v) => v.storageName == raw || v.name == raw)
          .firstOrNull ??
      MonthEndPolicy.lastValidDay;
}

enum ReminderStatus {
  active('Active'),
  paused('Paused');

  const ReminderStatus(this.label);
  final String label;

  static ReminderStatus fromStorage(Object? raw) =>
      ReminderStatus.values.where((v) => v.name == raw).firstOrNull ??
      ReminderStatus.active;
}

enum OccurrenceState {
  upcoming('Upcoming'),
  due('Due'),
  snoozed('Snoozed'),
  recorded('Recorded'),
  skipped('Skipped'),
  missed('Missed'),
  pendingVerification('Pending verification');

  const OccurrenceState(this.label);
  final String label;

  bool get isTerminal => this == recorded || this == skipped;
}

String newReminderId() {
  final random = Random.secure();
  final buffer = StringBuffer('rm_');
  for (var i = 0; i < 12; i++) {
    buffer.write(random.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  return buffer.toString();
}

bool isValidReminderId(String id) => RegExp(r'^rm_[0-9a-f]{24}$').hasMatch(id);

String formatDayKey(DateTime reportingDateOnly) {
  final y = reportingDateOnly.year.toString().padLeft(4, '0');
  final m = reportingDateOnly.month.toString().padLeft(2, '0');
  final d = reportingDateOnly.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

({int year, int month, int day})? parseDayKey(String raw) {
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(raw);
  if (match == null) return null;
  final y = int.parse(match.group(1)!);
  final m = int.parse(match.group(2)!);
  final d = int.parse(match.group(3)!);
  if (m < 1 || m > 12 || d < 1 || d > daysInMonth(y, m)) return null;
  return (year: y, month: m, day: d);
}

int daysInMonth(int year, int month) {
  const table = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
  if (month == 2 && isLeapYear(year)) return 29;
  return table[month - 1];
}

bool isLeapYear(int year) =>
    (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0);

String reminderOccurrenceDocId(String reminderId, String occurrenceKey) =>
    '${reminderId}_$occurrenceKey';

class FinancialReminder {
  const FinancialReminder({
    required this.id,
    required this.title,
    required this.category,
    required this.amountPaise,
    required this.walletId,
    required this.frequency,
    this.interval = 1,
    required this.startDay,
    this.endDay,
    required this.timeMinutes,
    this.monthEndPolicy = MonthEndPolicy.lastValidDay,
    this.advanceDays = 0,
    this.snoozeMinutes = 60,
    this.note = '',
    this.status = ReminderStatus.active,
    this.defaultDebitCategoryId,
    this.defaultDebitCategoryNameSnapshot,
    this.snoozedOccurrenceKey,
    this.snoozedUntil,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String title;
  final ReminderCategory category;
  final int amountPaise;
  final String walletId;
  final RecurrenceFrequency frequency;
  final int interval;
  final String startDay;
  final String? endDay;
  final int timeMinutes;
  final MonthEndPolicy monthEndPolicy;
  final int advanceDays;
  final int snoozeMinutes;
  final String note;
  final ReminderStatus status;
  final String? defaultDebitCategoryId;
  final String? defaultDebitCategoryNameSnapshot;
  final String? snoozedOccurrenceKey;
  final DateTime? snoozedUntil;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  bool get isPaused => status == ReminderStatus.paused;

  DateTime? occurrenceAtKey(String key) {
    final parsed = parseDayKey(key);
    if (parsed == null) return null;
    return reportingDate(
      parsed.year,
      parsed.month,
      parsed.day,
      timeMinutes ~/ 60,
      timeMinutes % 60,
    );
  }

  /// Generates scheduled reporting occurrences inside `[fromInclusive, toInclusive]`
  /// (up to [maxCount] occurrences).
  List<({String key, DateTime scheduledAt})> generateOccurrences({
    required DateTime fromInclusive,
    DateTime? toInclusive,
    int maxCount = 24,
  }) {
    final anchor = parseDayKey(startDay);
    if (anchor == null) return const [];
    final parsedEnd = endDay == null ? null : parseDayKey(endDay!);
    final endLimit = parsedEnd == null
        ? null
        : reportingDate(parsedEnd.year, parsedEnd.month, parsedEnd.day, 23, 59);
    final hour = timeMinutes ~/ 60;
    final minute = timeMinutes % 60;
    final step = interval < 1 ? 1 : interval;
    final out = <({String key, DateTime scheduledAt})>[];

    void consider(DateTime candidate) {
      if (endLimit != null && candidate.isAfter(endLimit)) return;
      if (toInclusive != null && candidate.isAfter(toInclusive)) return;
      if (candidate.isBefore(fromInclusive)) return;
      final local = reportingTime(candidate);
      out.add((key: formatDayKey(local), scheduledAt: candidate));
    }

    switch (frequency) {
      case RecurrenceFrequency.once:
        final dt = reportingDate(
          anchor.year,
          anchor.month,
          anchor.day,
          hour,
          minute,
        );
        consider(dt);
        return out;

      case RecurrenceFrequency.daily ||
          RecurrenceFrequency.weekly ||
          RecurrenceFrequency.customDays:
        final stepDays = switch (frequency) {
          RecurrenceFrequency.daily => 1,
          RecurrenceFrequency.weekly => 7,
          RecurrenceFrequency.customDays => step,
          _ => 1,
        };
        final first = reportingDate(
          anchor.year,
          anchor.month,
          anchor.day,
          hour,
          minute,
        );
        var index = 0;
        if (fromInclusive.isAfter(first)) {
          final diffDays = fromInclusive.difference(first).inDays;
          index = (diffDays ~/ stepDays).clamp(0, 1000000);
        }
        while (out.length < maxCount) {
          final candidate = reportingDate(
            anchor.year,
            anchor.month,
            anchor.day + index * stepDays,
            hour,
            minute,
          );
          if (endLimit != null && candidate.isAfter(endLimit)) break;
          if (toInclusive != null && candidate.isAfter(toInclusive)) break;
          if (!candidate.isBefore(fromInclusive)) {
            consider(candidate);
          }
          index++;
          if (index > 20000) break;
        }
        return out;

      case RecurrenceFrequency.monthly ||
          RecurrenceFrequency.customMonths ||
          RecurrenceFrequency.yearly:
        final stepMonths = switch (frequency) {
          RecurrenceFrequency.monthly => 1,
          RecurrenceFrequency.customMonths => step,
          RecurrenceFrequency.yearly => 12,
          _ => 1,
        };
        var monthsOffset = 0;
        final fromLocal = reportingTime(fromInclusive);
        final approxMonths =
            (fromLocal.year - anchor.year) * 12 +
            (fromLocal.month - anchor.month);
        if (approxMonths > stepMonths) {
          monthsOffset = ((approxMonths ~/ stepMonths) - 1) * stepMonths;
        }
        var guard = 0;
        while (out.length < maxCount && guard < 1200) {
          guard++;
          final zeroMonth = (anchor.month - 1) + monthsOffset;
          final year = anchor.year + (zeroMonth ~/ 12);
          final month = (zeroMonth % 12) + 1;
          final maxDay = daysInMonth(year, month);
          int? resolvedDay;
          if (anchor.day <= maxDay) {
            resolvedDay = anchor.day;
          } else if (monthEndPolicy == MonthEndPolicy.lastValidDay) {
            resolvedDay = maxDay;
          }
          if (resolvedDay != null) {
            final candidate = reportingDate(
              year,
              month,
              resolvedDay,
              hour,
              minute,
            );
            if (endLimit != null && candidate.isAfter(endLimit)) break;
            if (toInclusive != null && candidate.isAfter(toInclusive)) break;
            if (!candidate.isBefore(fromInclusive)) {
              consider(candidate);
            }
          }
          monthsOffset += stepMonths;
        }
        return out;
    }
  }

  ({String key, DateTime scheduledAt})? nextOccurrenceAfter(DateTime now) {
    if (isPaused) return null;
    final list = generateOccurrences(fromInclusive: now, maxCount: 1);
    return list.isEmpty ? null : list.first;
  }

  String scheduleSummary() {
    final anchor = parseDayKey(startDay);
    final clock = reportingClock(
      reportingDate(2026, 1, 1, timeMinutes ~/ 60, timeMinutes % 60),
    );
    final freq = switch (frequency) {
      RecurrenceFrequency.once =>
        'Once on ${anchor == null ? startDay : reportingDateLabel(reportingDate(anchor.year, anchor.month, anchor.day))}',
      RecurrenceFrequency.daily => 'Daily at $clock',
      RecurrenceFrequency.weekly => 'Weekly at $clock',
      RecurrenceFrequency.monthly =>
        'Monthly on day ${anchor?.day ?? 1} at $clock',
      RecurrenceFrequency.yearly =>
        'Yearly on ${anchor?.day ?? 1}/${anchor?.month ?? 1} at $clock',
      RecurrenceFrequency.customDays => 'Every $interval days at $clock',
      RecurrenceFrequency.customMonths =>
        'Every $interval months on day ${anchor?.day ?? 1} at $clock',
    };
    return advanceDays > 0 ? '$freq · ${advanceDays}d advance' : freq;
  }
}

class ReminderOccurrenceRecord {
  const ReminderOccurrenceRecord({
    required this.reminderId,
    required this.occurrenceKey,
    required this.scheduledAt,
    required this.state,
    required this.walletId,
    this.snoozedUntil,
    this.entryId,
    this.operationId,
    this.recordedAmountPaise,
    this.reversedByEntryId,
    this.createdAt,
    this.updatedAt,
  });

  final String reminderId;
  final String occurrenceKey;
  final DateTime scheduledAt;
  final OccurrenceState state;
  final String walletId;
  final DateTime? snoozedUntil;
  final String? entryId;
  final String? operationId;
  final int? recordedAmountPaise;
  final String? reversedByEntryId;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  bool get isReversed => reversedByEntryId != null;
}

class ResolvedReminderOccurrence {
  const ResolvedReminderOccurrence({
    required this.reminder,
    required this.occurrenceKey,
    required this.scheduledAt,
    required this.state,
    this.record,
    this.pendingIntent,
  });

  final FinancialReminder reminder;
  final String occurrenceKey;
  final DateTime scheduledAt;
  final OccurrenceState state;
  final ReminderOccurrenceRecord? record;
  final LedgerIntent? pendingIntent;

  bool get canAct =>
      state == OccurrenceState.upcoming ||
      state == OccurrenceState.due ||
      state == OccurrenceState.snoozed ||
      state == OccurrenceState.missed;
}

OccurrenceState resolveOccurrenceState({
  required DateTime scheduledAt,
  required DateTime now,
  ReminderOccurrenceRecord? record,
  LedgerIntent? pendingIntent,
}) {
  if (pendingIntent != null) return OccurrenceState.pendingVerification;
  if (record != null) {
    if (record.state == OccurrenceState.recorded) {
      return OccurrenceState.recorded;
    }
    if (record.state == OccurrenceState.skipped) {
      return OccurrenceState.skipped;
    }
    if (record.state == OccurrenceState.snoozed) {
      final until = record.snoozedUntil;
      if (until != null && until.isAfter(now)) return OccurrenceState.snoozed;
      return now.difference(scheduledAt) > const Duration(hours: 24)
          ? OccurrenceState.missed
          : OccurrenceState.due;
    }
  }
  if (scheduledAt.isAfter(now)) return OccurrenceState.upcoming;
  if (now.difference(scheduledAt) > const Duration(hours: 24)) {
    return OccurrenceState.missed;
  }
  return OccurrenceState.due;
}

abstract interface class ReminderRepository {
  Future<List<FinancialReminder>> fetchReminders();
  Future<List<ReminderOccurrenceRecord>> fetchOccurrences({String? reminderId});
  Future<void> saveReminder(FinancialReminder reminder);
  Future<void> deleteReminder(String reminderId);
  Future<void> skipOccurrence({
    required FinancialReminder reminder,
    required String occurrenceKey,
    required DateTime scheduledAt,
  });
  Future<void> snoozeOccurrence({
    required FinancialReminder reminder,
    required String occurrenceKey,
    required DateTime scheduledAt,
    required DateTime snoozedUntil,
  });
}
