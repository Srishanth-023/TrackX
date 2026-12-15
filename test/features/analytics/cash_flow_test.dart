import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/core/reporting_time.dart';
import 'package:trackx/features/analytics/cash_flow.dart';
import 'package:trackx/features/ledger/ledger.dart';

LedgerEntry entry(
  String id,
  EntryKind kind,
  WalletKind wallet,
  int amount,
  DateTime time,
) => LedgerEntry(
  id: id,
  kind: kind,
  wallet: wallet,
  amountPaise: amount,
  note: '',
  occurredAt: time,
  revision: 0,
  adjustmentDirection: kind == EntryKind.adjustment ? 1 : 0,
  destination: kind == EntryKind.transfer ? wallet.other : null,
);

void main() {
  test(
    'general report processes 5,000 entries with exact totals and bounds',
    () async {
      final anchor = reportingDate(2024, 3, 1, 12);
      final window = reportWindow(ReportPeriod.general, anchor);
      expect(window.start, reportingDate(2024, 2, 1));
      expect(window.end, reportingDate(2024, 3, 2));
      final fixtures = [
        for (var i = 0; i < 10000; i++)
          entry(
            '$i',
            i.isEven ? EntryKind.credit : EntryKind.debit,
            WalletKind.digital,
            i.isEven ? 125 : 100,
            window.start,
          ),
      ];
      final atLimit = _SyntheticPages(fixtures.take(5000).toList());
      final timer = Stopwatch()..start();
      final report = await loadCashFlow(atLimit, ReportPeriod.general, anchor);
      timer.stop();
      debugPrint(
        'Synthetic 5,000-entry pagination and summary: ${timer.elapsedMicroseconds} us',
      );
      expect(report.creditPaise, 312500);
      expect(report.digitalDebitPaise, 250000);
      expect(report.netPaise, 62500);
      expect(report.buckets, hasLength(30));
      expect(atLimit.reads, 51);
      final tenThousand = _SyntheticPages(fixtures);
      await expectLater(
        loadCashFlow(tenThousand, ReportPeriod.general, anchor),
        throwsA(isA<LedgerFailure>()),
      );
      expect(tenThousand.reads, 51);
    },
  );

  test('abandoned reports stop requesting older pages', () async {
    final repository = _PageRepository();
    await expectLater(
      loadCashFlow(
        repository,
        ReportPeriod.general,
        DateTime.utc(2026, 11, 27),
        isCurrent: () => repository.reads == 0,
      ),
      throwsA(isA<LedgerFailure>()),
    );
    expect(repository.reads, 1);
  });

  test('daily reports follow India midnight and use half-open boundaries', () {
    final window = reportWindow(ReportPeriod.daily, DateTime.utc(2026, 11, 27));
    expect(window.start.toUtc(), DateTime.utc(2026, 11, 26, 18, 30));
    expect(window.end.toUtc(), DateTime.utc(2026, 11, 27, 18, 30));
    final report = summarize(ReportPeriod.daily, window, [
      entry('start', EntryKind.credit, WalletKind.cash, 12345, window.start),
      entry('end', EntryKind.credit, WalletKind.cash, 500, window.end),
      entry(
        'debit',
        EntryKind.debit,
        WalletKind.digital,
        345,
        window.start.add(const Duration(hours: 1)),
      ),
      entry('adjust', EntryKind.adjustment, WalletKind.cash, 50, window.start),
    ]);
    expect(report.buckets, hasLength(24));
    expect(report.buckets.first.creditPaise, 12345);
    expect(report.buckets[1].debitPaise, 345);
    expect(report.netPaise, 12000);
    expect(report.cashDebitPaise, 0);
    expect(report.digitalDebitPaise, 345);
    expect(report.adjustments, 1);
  });

  test('week, leap month, and year use India calendar boundaries', () {
    final leapDay = reportingDate(2024, 2, 29, 12);
    final week = reportWindow(ReportPeriod.weekly, leapDay);
    expect(week.start, reportingDate(2024, 2, 26));
    expect(week.end, reportingDate(2024, 3, 4));

    final month = reportWindow(ReportPeriod.monthly, leapDay);
    expect(summarize(ReportPeriod.monthly, month, []).buckets, hasLength(29));
    expect(
      shiftReport(ReportPeriod.monthly, leapDay, 1),
      reportingDate(2024, 3, 1),
    );

    final year = reportWindow(ReportPeriod.yearly, leapDay);
    expect(year.end, reportingDate(2025, 1, 1));
    expect(summarize(ReportPeriod.yearly, year, []).buckets, hasLength(12));
  });

  test(
    'transfers are classified separately across every India reporting period',
    () {
      final anchor = reportingDate(2024, 2, 29, 12);
      for (final period in ReportPeriod.values) {
        final window = reportWindow(period, anchor);
        final report = summarize(period, window, [
          entry('credit', EntryKind.credit, WalletKind.cash, 500, window.start),
          entry(
            'debit',
            EntryKind.debit,
            WalletKind.digital,
            100,
            window.start,
          ),
          entry('left', EntryKind.transfer, WalletKind.cash, 200, window.start),
          entry('right', EntryKind.transfer, WalletKind.digital, 300, anchor),
          entry(
            'outside',
            EntryKind.transfer,
            WalletKind.digital,
            300,
            window.end,
          ),
        ]);
        expect(report.transfers, 2, reason: period.name);
        expect(report.creditPaise, 500);
        expect(report.debitPaise, 100);
        expect(report.netPaise, 400);
        expect(report.cashDebitPaise, 0);
        expect(report.digitalDebitPaise, 100);
        expect(
          report.buckets.fold(0, (sum, bucket) => sum + bucket.debitPaise),
          100,
        );
      }
    },
  );

  test(
    'balanceTrend reconstructs exact balances and omits unanchored periods',
    () {
      final anchor = reportingDate(2026, 11, 29, 14);
      final window = reportWindow(ReportPeriod.daily, anchor);
      final report = summarize(ReportPeriod.daily, window, [
        entry(
          'c1',
          EntryKind.credit,
          WalletKind.cash,
          5000,
          reportingDate(2026, 11, 29, 9),
        ),
        entry(
          't1',
          EntryKind.transfer,
          WalletKind.cash,
          2000,
          reportingDate(2026, 11, 29, 10),
        ),
        entry(
          'd1',
          EntryKind.debit,
          WalletKind.digital,
          1200,
          reportingDate(2026, 11, 29, 11),
        ),
        entry(
          'a1',
          EntryKind.adjustment,
          WalletKind.cash,
          300,
          reportingDate(2026, 11, 29, 12),
        ),
      ]);
      // Total at 14:00 is 10000 paise; opening before 09:00 was 10000 - 5000 + 1200 - 300 = 5900.
      final points = balanceTrend(
        report,
        currentTotalPaise: 10000,
        now: anchor,
      );
      expect(points, hasLength(15));
      expect(points[8].totalPaise, 5900);
      expect(points[9].totalPaise, 10900);
      expect(points[10].totalPaise, 10900); // transfer leaves total unchanged
      expect(points[11].totalPaise, 9700);
      expect(points[12].totalPaise, 10000);
      expect(points.last.totalPaise, 10000);

      // Past period without an anchor must not fabricate historical balances.
      expect(
        balanceTrend(
          report,
          currentTotalPaise: 10000,
          now: anchor.add(const Duration(days: 2)),
        ),
        isEmpty,
      );
    },
  );
}

class _SyntheticPages extends _PageRepository {
  _SyntheticPages(this.entries);

  final List<LedgerEntry> entries;

  @override
  Future<LedgerPage> fetchPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    int limit = 100,
  }) async {
    reads++;
    final offset = after == null ? 0 : int.parse(after.id) + 1;
    final page = entries.skip(offset).take(limit).toList();
    final last = page.length == limit ? page.last : null;
    return LedgerPage(
      page,
      last == null ? null : LedgerCursor(last.occurredAt, last.id),
    );
  }
}

class _PageRepository implements LedgerRepository {
  int reads = 0;

  @override
  Future<void> commit(LedgerIntent intent) async => throw UnimplementedError();

  @override
  Future<LedgerPage> fetchPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    int limit = 100,
  }) async {
    reads++;
    return LedgerPage(
      const [],
      LedgerCursor(DateTime.utc(2026, 11, 26), 'fixture'),
    );
  }
}
