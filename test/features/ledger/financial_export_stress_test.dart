import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/settings/financial_export.dart';

String _id(int number) => number.toRadixString(16).padLeft(32, '0');

class _PagedLedger implements LedgerRepository {
  _PagedLedger(this.count);

  final int count;
  final date = DateTime.utc(2024, 2, 29);
  int pages = 0;

  @override
  Future<LedgerPage> fetchPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    int limit = 100,
  }) async {
    expect(limit, lessThanOrEqualTo(100));
    pages++;
    final first = after == null ? 1 : int.parse(after.id, radix: 16) + 1;
    final last = min(count, first + limit - 1);
    return LedgerPage([
      for (var index = first; index <= last; index++)
        LedgerEntry(
          id: _id(index),
          kind: EntryKind.credit,
          wallet: WalletKind.cash,
          amountPaise: 1,
          note: 'Synthetic row',
          occurredAt: date,
          revision: 0,
          adjustmentDirection: 0,
        ),
    ], last < count ? LedgerCursor(date, _id(last)) : null);
  }

  @override
  Future<void> commit(LedgerIntent intent) async =>
      fail('Export attempted a write.');
}

FinancialExport _source(_PagedLedger ledger) => FinancialExport(
  identity: (realm: 'mock', uid: 'fixture'),
  isCurrentAccount: () => true,
  ledger: ledger,
  readState: () async => (
    username: 'fixture',
    nickname: 'Fixture',
    cashPaise: ledger.count,
    digitalPaise: 0,
    revision: ledger.count,
    lastOperationId: _id(ledger.count),
    profileStamp: 'unchanged',
    walletStamp: 'unchanged',
  ),
  readReceipts: () async => [
    for (var index = 1; index <= ledger.count; index++)
      LedgerIntent(
        operationId: _id(index),
        kind: EntryKind.credit,
        wallet: WalletKind.cash,
        amountPaise: 1,
        note: 'Synthetic row',
        occurredAt: ledger.date,
      ).toRecoveryJson(),
  ],
);

void main() {
  test('backup and report verify all 10,000 same-time rows exactly once', () async {
    final ledger = _PagedLedger(maxExportRecords);
    final source = _source(ledger);
    final watch = Stopwatch()..start();
    final bytes = await source.backup('test');
    final preview = inspectBackup(bytes, source.identity);
    watch.stop();
    expect(ledger.pages, 100);
    expect(preview.transactions, maxExportRecords);
    expect(preview.receipts, maxExportRecords);
    expect(preview.cashPaise, maxExportRecords);
    expect(bytes.length, lessThan(maxExportBytes));
    // This measures the bounded Dart pipeline, excluding Firestore and Android IO.
    printOnFailure(
      '10,000-row backup: ${bytes.length} bytes in ${watch.elapsedMilliseconds} ms',
    );

    final report = await source.report(csv: false, appVersion: 'test');
    final records =
        (jsonDecode(utf8.decode(report)) as Map)['transactions'] as List;
    expect(ledger.pages, 200);
    expect(
      records.map((record) => (record as Map)['id']).toSet(),
      hasLength(maxExportRecords),
    );
  });

  test(
    'exports exceeding the supported volume fail without returning partial data',
    () async {
      final ledger = _PagedLedger(maxExportRecords + 1);
      final source = _source(ledger);
      await expectLater(source.backup('test'), throwsA(isA<ExportFailure>()));
      expect(ledger.pages, 0);
      await expectLater(
        source.report(csv: true, appVersion: 'test'),
        throwsA(isA<ExportFailure>()),
      );
      expect(ledger.pages, 101);
    },
  );
}
