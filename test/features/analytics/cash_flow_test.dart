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
);

void main() {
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
