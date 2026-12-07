import 'dart:math';

import '../../core/reporting_time.dart';
import '../reminders/reminders.dart';

const maxBorrowerNameLength = 60;

enum DebtStatus {
  outstanding('Outstanding'),
  partiallyRepaid('Partially repaid'),
  overdue('Overdue'),
  fullyRepaid('Fully repaid'),
  cancelled('Cancelled');

  const DebtStatus(this.label);
  final String label;
}

String newDebtId() {
  final random = Random.secure();
  final buffer = StringBuffer('db_');
  for (var i = 0; i < 12; i++) {
    buffer.write(random.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  return buffer.toString();
}

bool isValidDebtId(String id) => RegExp(r'^db_[0-9a-f]{24}$').hasMatch(id);

class DebtRecord {
  const DebtRecord({
    required this.id,
    required this.borrowerName,
    required this.amountLentPaise,
    required this.repaidPaise,
    required this.sourceWalletId,
    this.sourceWalletNameSnapshot,
    required this.lentAt,
    this.expectedRepaymentDay,
    this.note = '',
    this.reminderEnabled = false,
    this.reminderTimeMinutes = 540,
    required this.entryId,
    this.cancelled = false,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String borrowerName;
  final int amountLentPaise;
  final int repaidPaise;
  final String sourceWalletId;
  final String? sourceWalletNameSnapshot;
  final DateTime lentAt;
  final String? expectedRepaymentDay;
  final String note;
  final bool reminderEnabled;
  final int reminderTimeMinutes;
  final String entryId;
  final bool cancelled;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  int get outstandingPaise =>
      cancelled ? 0 : (amountLentPaise - repaidPaise).clamp(0, amountLentPaise);

  bool get isFullyRepaid => !cancelled && outstandingPaise == 0;

  DebtStatus statusAt([DateTime? now]) {
    if (cancelled) return DebtStatus.cancelled;
    if (outstandingPaise == 0) return DebtStatus.fullyRepaid;
    final dueDay = expectedRepaymentDay;
    if (dueDay != null) {
      final parsed = parseDayKey(dueDay);
      if (parsed != null) {
        final localNow = reportingTime(now ?? DateTime.now());
        final todayKey = formatDayKey(localNow);
        if (todayKey.compareTo(dueDay) > 0) {
          return DebtStatus.overdue;
        }
      }
    }
    if (repaidPaise > 0) return DebtStatus.partiallyRepaid;
    return DebtStatus.outstanding;
  }

  DateTime? dueReminderTriggerAt() {
    final dueDay = expectedRepaymentDay;
    if (!reminderEnabled ||
        cancelled ||
        outstandingPaise <= 0 ||
        dueDay == null) {
      return null;
    }
    final parsed = parseDayKey(dueDay);
    if (parsed == null) return null;
    return reportingDate(
      parsed.year,
      parsed.month,
      parsed.day,
      reminderTimeMinutes ~/ 60,
      reminderTimeMinutes % 60,
    );
  }
}

class DebtRepayment {
  const DebtRepayment({
    required this.id,
    required this.debtId,
    required this.amountPaise,
    required this.walletId,
    this.walletNameSnapshot,
    required this.note,
    required this.occurredAt,
    this.reversed = false,
  });

  final String id;
  final String debtId;
  final int amountPaise;
  final String walletId;
  final String? walletNameSnapshot;
  final String note;
  final DateTime occurredAt;
  final bool reversed;
}

class DebtSummary {
  const DebtSummary({
    required this.totalLentPaise,
    required this.totalRecoveredPaise,
    required this.totalOutstandingPaise,
    required this.activeCount,
    required this.overdueCount,
  });

  final int totalLentPaise;
  final int totalRecoveredPaise;
  final int totalOutstandingPaise;
  final int activeCount;
  final int overdueCount;

  static DebtSummary summarize(Iterable<DebtRecord> debts, {DateTime? now}) {
    var lent = 0;
    var recovered = 0;
    var outstanding = 0;
    var active = 0;
    var overdue = 0;
    for (final debt in debts) {
      if (debt.cancelled) continue;
      lent += debt.amountLentPaise;
      recovered += debt.repaidPaise;
      outstanding += debt.outstandingPaise;
      final status = debt.statusAt(now);
      if (status != DebtStatus.fullyRepaid) active++;
      if (status == DebtStatus.overdue) overdue++;
    }
    return DebtSummary(
      totalLentPaise: lent,
      totalRecoveredPaise: recovered,
      totalOutstandingPaise: outstanding,
      activeCount: active,
      overdueCount: overdue,
    );
  }
}

abstract interface class DebtRepository {
  Future<List<DebtRecord>> fetchDebts();
  Future<List<DebtRepayment>> fetchRepayments({String? debtId});

  Future<void> createDebt({
    required String operationId,
    required String debtId,
    required String borrowerName,
    required int amountPaise,
    required String sourceWalletId,
    required DateTime lentAt,
    String? expectedRepaymentDay,
    String note = '',
    bool reminderEnabled = false,
    int reminderTimeMinutes = 540,
  });

  Future<void> recordRepayment({
    required String operationId,
    required String debtId,
    required int amountPaise,
    required String receivingWalletId,
    required DateTime occurredAt,
    String note = '',
  });

  Future<void> updateDebt({
    required String debtId,
    required String borrowerName,
    String? expectedRepaymentDay,
    required String note,
    required bool reminderEnabled,
    required int reminderTimeMinutes,
  });

  Future<void> cancelDebt({
    required String operationId,
    required DebtRecord debt,
  });
}
