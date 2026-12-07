import 'dart:math';

import '../../core/reporting_time.dart';
import '../home/home_view_model.dart';
import '../ledger/ledger.dart';
import '../wallets/wallets.dart';

enum ReportPeriod {
  general('General'),
  daily('Daily'),
  weekly('Weekly'),
  monthly('Monthly'),
  yearly('Yearly');

  const ReportPeriod(this.label);
  final String label;
}

class DateWindow {
  const DateWindow(this.start, this.end);
  final DateTime start;
  final DateTime end;

  bool contains(DateTime instant) =>
      !instant.isBefore(start) && instant.isBefore(end);
}

DateWindow reportWindow(ReportPeriod period, DateTime anchor) {
  final local = reportingTime(anchor);
  final year = local.year;
  final month = local.month;
  final day = local.day;
  final monday = day - local.weekday + DateTime.monday;
  return switch (period) {
    ReportPeriod.general => DateWindow(
      reportingDate(year, month, day - 29),
      reportingDate(year, month, day + 1),
    ),
    ReportPeriod.daily => DateWindow(
      reportingDate(year, month, day),
      reportingDate(year, month, day + 1),
    ),
    ReportPeriod.weekly => DateWindow(
      reportingDate(year, month, monday),
      reportingDate(year, month, monday + 7),
    ),
    ReportPeriod.monthly => DateWindow(
      reportingDate(year, month, 1),
      reportingDate(year, month + 1, 1),
    ),
    ReportPeriod.yearly => DateWindow(
      reportingDate(year, 1, 1),
      reportingDate(year + 1, 1, 1),
    ),
  };
}

DateTime shiftReport(ReportPeriod period, DateTime anchor, int step) {
  final local = reportingTime(anchor);
  final start = reportingTime(reportWindow(period, anchor).start);
  return switch (period) {
    ReportPeriod.general => reportingDate(
      local.year,
      local.month,
      local.day + step * 30,
    ),
    ReportPeriod.daily => reportingDate(
      local.year,
      local.month,
      local.day + step,
    ),
    ReportPeriod.weekly => reportingDate(
      start.year,
      start.month,
      start.day + step * 7,
    ),
    ReportPeriod.monthly => reportingDate(start.year, start.month + step, 1),
    ReportPeriod.yearly => reportingDate(start.year + step, 1, 1),
  };
}

class CashFlowBucket {
  const CashFlowBucket(
    this.start,
    this.creditPaise,
    this.debitPaise, [
    this.netDeltaPaise = 0,
  ]);

  final DateTime start;
  final int creditPaise;
  final int debitPaise;
  final int netDeltaPaise;
}

class BalancePoint {
  const BalancePoint(this.timestamp, this.totalPaise);

  final DateTime timestamp;
  final int totalPaise;
}

class WalletPeriodStats {
  const WalletPeriodStats({
    required this.walletId,
    required this.label,
    required this.creditPaise,
    required this.debitPaise,
    required this.transactionCount,
    this.archived = false,
  });

  final String walletId;
  final String label;
  final int creditPaise;
  final int debitPaise;
  final int transactionCount;
  final bool archived;

  int get netPaise => creditPaise - debitPaise;
}

class CashFlowReport {
  const CashFlowReport({
    required this.window,
    required this.buckets,
    required this.creditPaise,
    required this.cashDebitPaise,
    required this.digitalDebitPaise,
    required this.adjustments,
    this.transfers = 0,
    this.lentPaise = 0,
    this.recoveredPaise = 0,
    this.walletBreakdown = const [],
    this.walletFilter,
  });

  final DateWindow window;
  final List<CashFlowBucket> buckets;
  final int creditPaise;
  final int cashDebitPaise;
  final int digitalDebitPaise;
  final int adjustments;
  final int transfers;
  final int lentPaise;
  final int recoveredPaise;
  final List<WalletPeriodStats> walletBreakdown;
  final String? walletFilter;
  int get debitPaise => cashDebitPaise + digitalDebitPaise;
  int get netPaise => creditPaise - debitPaise;
}

class _WalletAccum {
  _WalletAccum(this.walletId, this.label, {this.archived = false});
  final String walletId;
  String label;
  bool archived;
  int creditPaise = 0;
  int debitPaise = 0;
  int transactionCount = 0;
}

CashFlowReport summarize(
  ReportPeriod period,
  DateWindow window,
  Iterable<LedgerEntry> entries, {
  String? walletId,
  WalletBalance? balance,
}) {
  final start = reportingTime(window.start);
  final buckets = <DateTime>[];
  for (var index = 0; ; index++) {
    final boundary = switch (period) {
      ReportPeriod.daily => reportingDate(
        start.year,
        start.month,
        start.day,
        index,
      ),
      ReportPeriod.yearly => reportingDate(start.year, start.month + index, 1),
      _ => reportingDate(start.year, start.month, start.day + index),
    };
    if (!boundary.isBefore(window.end)) break;
    buckets.add(boundary);
  }

  final credit = List<int>.filled(buckets.length, 0);
  final debit = List<int>.filled(buckets.length, 0);
  final netDelta = List<int>.filled(buckets.length, 0);
  var cashDebit = 0;
  var digitalDebit = 0;
  var adjustments = 0;
  var transfers = 0;
  var lentPaise = 0;
  var recoveredPaise = 0;

  final bucketMicros = List<int>.generate(
    buckets.length,
    (index) => buckets[index].millisecondsSinceEpoch,
    growable: false,
  );

  final walletStats = <String, _WalletAccum>{
    cashWalletId: _WalletAccum(cashWalletId, 'Cash'),
  };
  if (balance != null) {
    for (final w in balance.digitalWallets) {
      walletStats[w.id] = _WalletAccum(w.id, w.name);
    }
    for (final w in balance.archivedWallets) {
      walletStats[w.id] = _WalletAccum(w.id, w.name, archived: true);
    }
  }

  _WalletAccum accumFor(LedgerEntry entry) {
    final id = entry.walletId;
    return walletStats.putIfAbsent(id, () {
      final archived = balance?.archivedWallets.any((w) => w.id == id) ?? false;
      final knownName = balance?.nameFor(
        id,
        snapshot: entry.walletNameSnapshot,
      );
      final label =
          knownName ??
          entry.walletNameSnapshot ??
          (id == defaultDigitalWalletId ? 'Digital' : id);
      return _WalletAccum(id, label, archived: archived);
    });
  }

  for (final entry in entries) {
    if (!window.contains(entry.occurredAt) ||
        entry.kind == EntryKind.reversal ||
        entry.reversedByEntryId != null) {
      continue;
    }

    // Per-wallet breakdown across all wallets before optional single-wallet filtering.
    if (entry.kind == EntryKind.credit || entry.kind == EntryKind.debit) {
      final accum = accumFor(entry);
      accum.transactionCount++;
      if (entry.kind == EntryKind.credit) {
        accum.creditPaise += entry.amountPaise;
      } else {
        accum.debitPaise += entry.amountPaise;
      }
    }

    if (walletId != null) {
      final touchesWallet =
          entry.walletId == walletId || entry.destinationId == walletId;
      if (!touchesWallet) continue;
    }

    final bucket = _bucketIndex(
      bucketMicros,
      entry.occurredAt.millisecondsSinceEpoch,
    );
    if (bucket >= 0) {
      if (walletId != null) {
        netDelta[bucket] += entry.contributionToId(walletId);
      } else {
        netDelta[bucket] +=
            entry.contributionTo(WalletKind.cash) +
            entry.contributionTo(WalletKind.digital);
      }
    }
    if (entry.kind == EntryKind.transfer) {
      transfers++;
      continue;
    }
    if (walletId != null && entry.walletId != walletId) {
      continue;
    }
    if (entry.kind == EntryKind.adjustment) {
      adjustments++;
      continue;
    }
    if (entry.kind == EntryKind.debt) {
      lentPaise += entry.amountPaise;
      continue;
    }
    if (entry.kind == EntryKind.repayment) {
      recoveredPaise += entry.amountPaise;
      continue;
    }
    if (entry.kind == EntryKind.credit) {
      credit[bucket] += entry.amountPaise;
    } else {
      debit[bucket] += entry.amountPaise;
      if (entry.walletCategory == WalletKind.cash) {
        cashDebit += entry.amountPaise;
      } else {
        digitalDebit += entry.amountPaise;
      }
    }
  }

  final breakdown = walletStats.values
      .where(
        (w) => !w.archived || w.transactionCount > 0 || w.walletId == walletId,
      )
      .map(
        (w) => WalletPeriodStats(
          walletId: w.walletId,
          label: w.label,
          creditPaise: w.creditPaise,
          debitPaise: w.debitPaise,
          transactionCount: w.transactionCount,
          archived: w.archived,
        ),
      )
      .toList(growable: false);

  return CashFlowReport(
    window: window,
    buckets: List.unmodifiable([
      for (var index = 0; index < buckets.length; index++)
        CashFlowBucket(
          buckets[index],
          credit[index],
          debit[index],
          netDelta[index],
        ),
    ]),
    creditPaise: credit.fold(0, (sum, amount) => sum + amount),
    cashDebitPaise: cashDebit,
    digitalDebitPaise: digitalDebit,
    adjustments: adjustments,
    transfers: transfers,
    lentPaise: lentPaise,
    recoveredPaise: recoveredPaise,
    walletBreakdown: List<WalletPeriodStats>.unmodifiable(breakdown),
    walletFilter: walletId,
  );
}

Future<CashFlowReport> loadCashFlow(
  LedgerRepository repository,
  ReportPeriod period,
  DateTime anchor, {
  bool Function()? isCurrent,
  String? walletId,
  WalletBalance? balance,
}) async {
  final window = reportWindow(period, anchor);
  final entries = <String, LedgerEntry>{};
  var scanned = 0;
  LedgerCursor? next;
  do {
    if (isCurrent?.call() == false) {
      throw const LedgerFailure('Report selection changed.');
    }
    final page = await repository.fetchPage(
      start: window.start,
      end: window.end,
      after: next,
      limit: min(100, 5001 - scanned),
    );
    scanned += page.entries.length;
    for (final entry in page.entries) {
      entries[entry.id] = entry;
    }
    if (scanned > 5000) {
      throw const LedgerFailure(
        'This period has more than 5,000 entries. Choose a shorter period.',
      );
    }
    next = page.next;
  } while (next != null);
  return summarize(
    period,
    window,
    entries.values,
    walletId: walletId,
    balance: balance,
  );
}

/// Reconstructs exact end-of-bucket total balances for the active period by
/// walking backward from the authoritative [currentTotalPaise]. Returns an empty
/// list when [now] lies outside [report.window] so historical balances are not
/// fabricated without an anchor.
List<BalancePoint> balanceTrend(
  CashFlowReport report, {
  required int? currentTotalPaise,
  required DateTime now,
}) {
  if (currentTotalPaise == null ||
      !report.window.contains(now) ||
      report.buckets.isEmpty) {
    return const [];
  }
  final lastIndex = report.buckets.lastIndexWhere(
    (bucket) => !bucket.start.isAfter(now),
  );
  if (lastIndex < 0) return const [];

  var running = currentTotalPaise;
  for (var index = report.buckets.length - 1; index > lastIndex; index--) {
    running -= report.buckets[index].netDeltaPaise;
  }

  final points = List<BalancePoint?>.filled(lastIndex + 1, null);
  for (var index = lastIndex; index >= 0; index--) {
    final bucket = report.buckets[index];
    points[index] = BalancePoint(bucket.start, running);
    running -= bucket.netDeltaPaise;
  }
  return List.unmodifiable(points.cast<BalancePoint>());
}

int _bucketIndex(List<int> boundariesMs, int targetMs) {
  var low = 0;
  var high = boundariesMs.length - 1;
  var match = -1;
  while (low <= high) {
    final mid = (low + high) >> 1;
    if (boundariesMs[mid] <= targetMs) {
      match = mid;
      low = mid + 1;
    } else {
      high = mid - 1;
    }
  }
  return match;
}
