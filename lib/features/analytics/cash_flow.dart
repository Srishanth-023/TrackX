import 'dart:math';

import '../../core/reporting_time.dart';
import '../categories/categories.dart';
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
    this.internalTransferInPaise = 0,
    this.internalTransferOutPaise = 0,
    this.internalTransferCount = 0,
    this.currentBalancePaise,
  });

  final String walletId;
  final String label;
  final int creditPaise;
  final int debitPaise;
  final int transactionCount;
  final bool archived;
  final int internalTransferInPaise;
  final int internalTransferOutPaise;
  final int internalTransferCount;
  final int? currentBalancePaise;

  int get netPaise => creditPaise - debitPaise;
}

class CategoryPeriodStats {
  const CategoryPeriodStats({
    required this.categoryId,
    required this.name,
    required this.icon,
    required this.color,
    required this.totalPaise,
    required this.transactionCount,
    this.archived = false,
    this.isUncategorized = false,
    this.previousComparison,
  });

  final String categoryId;
  final String name;
  final CategoryIcon icon;
  final CategoryColor color;
  final int totalPaise;
  final int transactionCount;
  final bool archived;
  final bool isUncategorized;
  final PeriodComparison? previousComparison;

  int get averagePaise =>
      transactionCount == 0 ? 0 : totalPaise ~/ transactionCount;
}

class PeriodComparison {
  const PeriodComparison({
    required this.currentTotalPaise,
    required this.previousTotalPaise,
    required this.previousTransactionCount,
  });

  final int currentTotalPaise;
  final int previousTotalPaise;
  final int previousTransactionCount;

  bool get hasSufficientPreviousData => previousTransactionCount > 0;
  int get deltaPaise => currentTotalPaise - previousTotalPaise;

  double? get percentChange => previousTotalPaise <= 0
      ? null
      : (deltaPaise * 100.0) / previousTotalPaise;
}

class FlowSectionSummary {
  const FlowSectionSummary({
    required this.totalPaise,
    required this.count,
    required this.largestEntry,
    required this.categoryBreakdown,
    required this.walletBreakdown,
    required this.buckets,
    this.previousComparison,
  });

  final int totalPaise;
  final int count;
  int get averagePaise => count == 0 ? 0 : totalPaise ~/ count;
  final LedgerEntry? largestEntry;
  final List<CategoryPeriodStats> categoryBreakdown;
  final List<WalletPeriodStats> walletBreakdown;
  final List<CashFlowBucket> buckets;
  final PeriodComparison? previousComparison;
}

class TransferRouteSummary {
  const TransferRouteSummary({
    required this.fromWalletId,
    required this.toWalletId,
    required this.fromLabel,
    required this.toLabel,
    required this.count,
    required this.totalPaise,
  });

  final String fromWalletId;
  final String toWalletId;
  final String fromLabel;
  final String toLabel;
  final int count;
  final int totalPaise;
}

class AnalyticsDetailReport {
  const AnalyticsDetailReport({
    required this.overview,
    required this.creditSummary,
    required this.debitSummary,
    required this.accountStats,
    required this.internalTransferCount,
    required this.internalTransferVolumePaise,
    required this.transferRoutes,
    required this.walletBalanceTrends,
    this.categoryFilter,
  });

  final CashFlowReport overview;
  final FlowSectionSummary creditSummary;
  final FlowSectionSummary debitSummary;
  final List<WalletPeriodStats> accountStats;
  final int internalTransferCount;
  final int internalTransferVolumePaise;
  final List<TransferRouteSummary> transferRoutes;
  final Map<String, List<BalancePoint>> walletBalanceTrends;
  final String? categoryFilter;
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
  _WalletAccum(
    this.walletId,
    this.label, {
    this.archived = false,
    this.currentBalancePaise,
  });
  final String walletId;
  String label;
  bool archived;
  int? currentBalancePaise;
  int creditPaise = 0;
  int debitPaise = 0;
  int transactionCount = 0;
  int transferInPaise = 0;
  int transferOutPaise = 0;
  int transferCount = 0;
}

class _CategoryAccum {
  _CategoryAccum(
    this.categoryId,
    this.name,
    this.icon,
    this.color, {
    required this.archived,
    required this.isUncategorized,
  });

  final String categoryId;
  final String name;
  final CategoryIcon icon;
  final CategoryColor color;
  final bool archived;
  final bool isUncategorized;
  int totalPaise = 0;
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
    walletStats[cashWalletId] = _WalletAccum(
      cashWalletId,
      'Cash',
      currentBalancePaise: balance.cashPaise,
    );
    for (final w in balance.digitalWallets) {
      walletStats[w.id] = _WalletAccum(
        w.id,
        w.name,
        currentBalancePaise: w.balancePaise,
      );
    }
    for (final w in balance.archivedWallets) {
      walletStats[w.id] = _WalletAccum(
        w.id,
        w.name,
        archived: true,
        currentBalancePaise: 0,
      );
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
    } else if (entry.kind == EntryKind.transfer) {
      final srcAccum = accumFor(entry);
      srcAccum.transferOutPaise += entry.amountPaise;
      srcAccum.transferCount++;
      final dstId = entry.destinationId;
      if (dstId != null) {
        final dstAccum = walletStats.putIfAbsent(dstId, () {
          final archived =
              balance?.archivedWallets.any((w) => w.id == dstId) ?? false;
          final knownName = balance?.nameFor(
            dstId,
            snapshot: entry.destinationNameSnapshot,
          );
          return _WalletAccum(
            dstId,
            knownName ??
                entry.destinationNameSnapshot ??
                (dstId == defaultDigitalWalletId ? 'Digital' : dstId),
            archived: archived,
          );
        });
        dstAccum.transferInPaise += entry.amountPaise;
        dstAccum.transferCount++;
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
        (w) =>
            !w.archived ||
            w.transactionCount > 0 ||
            w.transferCount > 0 ||
            w.walletId == walletId,
      )
      .map(
        (w) => WalletPeriodStats(
          walletId: w.walletId,
          label: w.label,
          creditPaise: w.creditPaise,
          debitPaise: w.debitPaise,
          transactionCount: w.transactionCount,
          archived: w.archived,
          internalTransferInPaise: w.transferInPaise,
          internalTransferOutPaise: w.transferOutPaise,
          internalTransferCount: w.transferCount,
          currentBalancePaise: w.currentBalancePaise,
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

Future<List<LedgerEntry>> loadWindowEntries(
  LedgerRepository repository,
  DateWindow window, {
  bool Function()? isCurrent,
}) async {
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
  return entries.values.toList(growable: false);
}

AnalyticsDetailReport buildAnalyticsDetailReport(
  ReportPeriod period,
  DateWindow window,
  Iterable<LedgerEntry> entries, {
  Iterable<LedgerEntry> previousEntries = const [],
  DateWindow? previousWindow,
  String? walletId,
  String? creditCategoryId,
  String? debitCategoryId,
  WalletBalance? balance,
  CategoryRegistry? categories,
  DateTime? now,
}) {
  final registry = categories ?? CategoryRegistry.defaults();
  final overview = summarize(
    period,
    window,
    entries,
    walletId: walletId,
    balance: balance,
  );

  bool matchesCategory(LedgerEntry entry, String? filterId) {
    if (filterId == null) return true;
    if (filterId == uncategorizedCategoryId) {
      return entry.categoryId == null;
    }
    return entry.categoryId == filterId;
  }

  FlowSectionSummary summarizeFlow(
    EntryKind targetKind,
    String? filterCategoryId,
    Iterable<LedgerEntry> prevList,
  ) {
    final start = reportingTime(window.start);
    final bucketStarts = <DateTime>[];
    for (var i = 0; ; i++) {
      final b = switch (period) {
        ReportPeriod.daily => reportingDate(
          start.year,
          start.month,
          start.day,
          i,
        ),
        ReportPeriod.yearly => reportingDate(start.year, start.month + i, 1),
        _ => reportingDate(start.year, start.month, start.day + i),
      };
      if (!b.isBefore(window.end)) break;
      bucketStarts.add(b);
    }
    final bucketMs = List<int>.generate(
      bucketStarts.length,
      (i) => bucketStarts[i].millisecondsSinceEpoch,
      growable: false,
    );
    final bucketAmounts = List<int>.filled(bucketStarts.length, 0);
    final catAccum = <String, _CategoryAccum>{};
    final walAccum = <String, _WalletAccum>{};
    var total = 0;
    var count = 0;
    LedgerEntry? largest;

    for (final entry in entries) {
      if (!window.contains(entry.occurredAt) ||
          entry.kind != targetKind ||
          entry.reversedByEntryId != null) {
        continue;
      }
      if (walletId != null && entry.walletId != walletId) continue;

      final resolvedCat = registry.resolveForEntry(entry);
      if (!matchesCategory(entry, filterCategoryId)) continue;

      total += entry.amountPaise;
      count++;
      if (largest == null || entry.amountPaise > largest.amountPaise) {
        largest = entry;
      }
      final idx = _bucketIndex(
        bucketMs,
        entry.occurredAt.millisecondsSinceEpoch,
      );
      if (idx >= 0) bucketAmounts[idx] += entry.amountPaise;

      final catKey = entry.categoryId ?? uncategorizedCategoryId;
      final ca = catAccum.putIfAbsent(
        catKey,
        () => _CategoryAccum(
          catKey,
          resolvedCat.name,
          resolvedCat.icon,
          resolvedCat.color,
          archived: resolvedCat.archived,
          isUncategorized: entry.categoryId == null,
        ),
      );
      ca.totalPaise += entry.amountPaise;
      ca.transactionCount++;

      final wa = walAccum.putIfAbsent(
        entry.walletId,
        () => _WalletAccum(
          entry.walletId,
          entry.walletName(balance),
          archived:
              balance?.archivedWallets.any((w) => w.id == entry.walletId) ??
              false,
        ),
      );
      wa.transactionCount++;
      if (targetKind == EntryKind.credit) {
        wa.creditPaise += entry.amountPaise;
      } else {
        wa.debitPaise += entry.amountPaise;
      }
    }

    PeriodComparison? comparison;
    final prevCatTotal = <String, int>{};
    final prevCatCount = <String, int>{};
    if (previousWindow != null) {
      var prevTotal = 0;
      var prevCount = 0;
      for (final entry in prevList) {
        if (!previousWindow.contains(entry.occurredAt) ||
            entry.kind != targetKind ||
            entry.reversedByEntryId != null) {
          continue;
        }
        if (walletId != null && entry.walletId != walletId) continue;
        if (!matchesCategory(entry, filterCategoryId)) continue;
        final prevCatKey = entry.categoryId ?? uncategorizedCategoryId;
        prevCatTotal[prevCatKey] =
            (prevCatTotal[prevCatKey] ?? 0) + entry.amountPaise;
        prevCatCount[prevCatKey] = (prevCatCount[prevCatKey] ?? 0) + 1;
        prevTotal += entry.amountPaise;
        prevCount++;
      }
      if (prevCount > 0) {
        comparison = PeriodComparison(
          currentTotalPaise: total,
          previousTotalPaise: prevTotal,
          previousTransactionCount: prevCount,
        );
      }
    }

    final catList = catAccum.values.map((c) {
      final prevC = prevCatCount[c.categoryId] ?? 0;
      return CategoryPeriodStats(
        categoryId: c.categoryId,
        name: c.name,
        icon: c.icon,
        color: c.color,
        totalPaise: c.totalPaise,
        transactionCount: c.transactionCount,
        archived: c.archived,
        isUncategorized: c.isUncategorized,
        previousComparison: prevC > 0
            ? PeriodComparison(
                currentTotalPaise: c.totalPaise,
                previousTotalPaise: prevCatTotal[c.categoryId] ?? 0,
                previousTransactionCount: prevC,
              )
            : null,
      );
    }).toList()..sort((a, b) => b.totalPaise.compareTo(a.totalPaise));

    final walList =
        walAccum.values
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
            .toList()
          ..sort(
            (a, b) =>
                (targetKind == EntryKind.credit ? b.creditPaise : b.debitPaise)
                    .compareTo(
                      targetKind == EntryKind.credit
                          ? a.creditPaise
                          : a.debitPaise,
                    ),
          );

    return FlowSectionSummary(
      totalPaise: total,
      count: count,
      largestEntry: largest,
      categoryBreakdown: List.unmodifiable(catList),
      walletBreakdown: List.unmodifiable(walList),
      buckets: List.unmodifiable([
        for (var i = 0; i < bucketStarts.length; i++)
          CashFlowBucket(
            bucketStarts[i],
            targetKind == EntryKind.credit ? bucketAmounts[i] : 0,
            targetKind == EntryKind.debit ? bucketAmounts[i] : 0,
          ),
      ]),
      previousComparison: comparison,
    );
  }

  // Internal transfers summary (respecting optional walletId filter).
  var transferCount = 0;
  var transferVolume = 0;
  final routeMap =
      <
        String,
        ({
          String fromId,
          String toId,
          String fromLabel,
          String toLabel,
          int count,
          int totalPaise,
        })
      >{};
  for (final entry in entries) {
    if (!window.contains(entry.occurredAt) ||
        entry.kind != EntryKind.transfer ||
        entry.reversedByEntryId != null ||
        entry.destinationId == null) {
      continue;
    }
    if (walletId != null &&
        entry.walletId != walletId &&
        entry.destinationId != walletId) {
      continue;
    }
    transferCount++;
    transferVolume += entry.amountPaise;
    final fromLabel = entry.walletName(balance);
    final toLabel = entry.destinationName(balance) ?? entry.destinationId!;
    final key = '${entry.walletId}->${entry.destinationId}';
    final existing = routeMap[key];
    routeMap[key] = (
      fromId: entry.walletId,
      toId: entry.destinationId!,
      fromLabel: fromLabel,
      toLabel: toLabel,
      count: (existing?.count ?? 0) + 1,
      totalPaise: (existing?.totalPaise ?? 0) + entry.amountPaise,
    );
  }
  final transferRoutes = [
    for (final r in routeMap.values)
      TransferRouteSummary(
        fromWalletId: r.fromId,
        toWalletId: r.toId,
        fromLabel: r.fromLabel,
        toLabel: r.toLabel,
        count: r.count,
        totalPaise: r.totalPaise,
      ),
  ]..sort((a, b) => b.totalPaise.compareTo(a.totalPaise));

  // Per-wallet historical balance trends when current window contains `now`.
  final walletTrends = <String, List<BalancePoint>>{};
  final evalNow = now ?? DateTime.now();
  if (balance != null && window.contains(evalNow)) {
    for (final w in balance.activeSummaries) {
      final wReport = summarize(
        period,
        window,
        entries,
        walletId: w.id,
        balance: balance,
      );
      final pts = balanceTrend(
        wReport,
        currentTotalPaise: w.balancePaise,
        now: evalNow,
      );
      if (pts.isNotEmpty) walletTrends[w.id] = pts;
    }
  }

  return AnalyticsDetailReport(
    overview: overview,
    creditSummary: summarizeFlow(
      EntryKind.credit,
      creditCategoryId,
      previousEntries,
    ),
    debitSummary: summarizeFlow(
      EntryKind.debit,
      debitCategoryId,
      previousEntries,
    ),
    accountStats: overview.walletBreakdown,
    internalTransferCount: transferCount,
    internalTransferVolumePaise: transferVolume,
    transferRoutes: List.unmodifiable(transferRoutes),
    walletBalanceTrends: Map.unmodifiable(walletTrends),
    categoryFilter: creditCategoryId ?? debitCategoryId,
  );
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

/// Returns active (non-reversed) Credit or Debit entries inside [window]
/// matching [categoryId] (or uncategorized when [uncategorizedCategoryId])
/// and optional [walletId], ordered newest first.
List<LedgerEntry> filterCategoryWindowEntries(
  Iterable<LedgerEntry> entries, {
  required DateWindow window,
  required EntryKind kind,
  required String categoryId,
  String? walletId,
}) {
  final isUncat = categoryId == uncategorizedCategoryId;
  final matches = <LedgerEntry>[];
  for (final entry in entries) {
    if (!window.contains(entry.occurredAt) ||
        entry.kind != kind ||
        entry.reversedByEntryId != null) {
      continue;
    }
    if (walletId != null && entry.walletId != walletId) continue;
    final matchesCat = isUncat
        ? (entry.categoryId == null || entry.categoryId!.isEmpty)
        : entry.categoryId == categoryId;
    if (!matchesCat) continue;
    matches.add(entry);
  }
  matches.sort((a, b) {
    final t = b.occurredAt.compareTo(a.occurredAt);
    return t != 0 ? t : b.id.compareTo(a.id);
  });
  return List<LedgerEntry>.unmodifiable(matches);
}

/// Counts active Credit and Debit entries per category within [window] using
/// already-fetched [entries] (zero extra Firestore reads).
Map<String, int> countEntriesByCategory(
  Iterable<LedgerEntry> entries,
  DateWindow window,
) {
  final counts = <String, int>{};
  for (final entry in entries) {
    if (!window.contains(entry.occurredAt) ||
        entry.reversedByEntryId != null ||
        (entry.kind != EntryKind.credit && entry.kind != EntryKind.debit)) {
      continue;
    }
    final key = entry.categoryId ?? uncategorizedCategoryId;
    counts[key] = (counts[key] ?? 0) + 1;
  }
  return Map<String, int>.unmodifiable(counts);
}
