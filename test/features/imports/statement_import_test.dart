import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/features/imports/statement_import.dart';
import 'package:trackx/features/ledger/ledger.dart';

class _Ledger implements LedgerRepository {
  final saved = <LedgerIntent>[];
  LedgerFailure? failure;
  @override
  Future<void> commit(LedgerIntent intent) async {
    if (failure case final issue?) throw issue;
    if (!saved.any((item) => item.operationId == intent.operationId)) {
      saved.add(intent);
    }
  }

  @override
  Future<LedgerPage> fetchPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    int limit = 100,
  }) async => LedgerPage([
    for (final item in saved)
      LedgerEntry(
        id: item.operationId,
        kind: item.kind,
        walletId: item.walletId,
        amountPaise: item.amountPaise,
        note: item.note,
        occurredAt: item.occurredAt,
        revision: 0,
        adjustmentDirection: 0,
      ),
  ], null);
}

void main() {
  test('textual UPI dates, signed amounts and malformed precision', () {
    final rows = const GenericStatementParser().parse([
      'PhonePe\nDecember 1, 2025 11:30 AM Paid to Cafe -12.30\n2025-12-02T13:01 Received +10.00\n03/12/2025 Bad 1.234 CR',
    ]).rows;
    expect(rows.first.kind, EntryKind.debit);
    expect(rows.first.amountPaise, 1230);
    expect(rows.first.hasTime, isTrue);
    expect(rows[1].kind, EntryKind.credit);
    expect(rows[1].amountPaise, 1000);
    expect(rows[2].amountPaise, isNull);
  });

  const parser = GenericStatementParser();
  test(
    'multi-page statement: explicit CR/DR, provider hint, date-only and duplicate handling',
    () {
      final result = parser.parse([
        'HDFC Bank\n01/12/2025 09:30 Salary 1,23,456.78 CR\n02-Dec-2025 Cafe 120.01 DR\n03/12/2025 Opening balance 4000',
        '01/12/2025 09:30 Salary 1,23,456.78 CR\n2025-12-04 Paid to Merchant INR 250.50\n05/12/2025 own account transfer 100 DR',
      ]);
      expect(result.issuer, 'HDFC Bank');
      expect(result.duplicateRows, 1);
      expect(result.rows.length, 4);
      expect(result.rows[0].amountPaise, 12345678);
      expect(result.rows[0].kind, EntryKind.credit);
      expect(result.rows[0].hasTime, true);
      expect(result.rows[1].kind, EntryKind.debit);
      expect(result.rows[1].amountPaise, 12001);
      expect(result.rows[1].hasTime, false);
      expect(result.rows[2].kind, EntryKind.debit);
      expect(result.rows[3].kind, isNull);
    },
  );
  test('explicit debit/credit table, uncertain date and invalid precision', () {
    final rows = parser.parse([
      'Date | Narration | Debit | Credit | Balance\n01/12/2025 | Shopping | 120.00 | - | 1000.00\n02/12/2025 | Salary | - | 2100.00 | 3100.00\n31/02/2025 Bad date 10 CR\n03/12/25 Unknown year 10 CR',
    ]).rows;
    expect(rows[0].kind, EntryKind.debit);
    expect(rows[0].amountPaise, 12000);
    expect(rows[1].kind, EntryKind.credit);
    expect(rows[1].amountPaise, 210000);
    expect(rows[2].date, isNull);
    expect(rows[3].date, isNull);
    expect(() => parser.parse(['']), throwsA(isA<StatementFailure>()));
    expect(
      () => parser.parse(['No usable rows']),
      throwsA(isA<StatementFailure>()),
    );
  });
  test(
    'import uses stable operation IDs and stops on uncertain commit',
    () async {
      final row = parser
          .parse(['SBI\n01/12/2025 09:30 Salary 10.00 CR'])
          .rows
          .single;
      final intent = LedgerIntent(
        operationId: row.id,
        kind: row.kind!,
        walletId: 'cash',
        amountPaise: row.amountPaise!,
        note: row.description,
        occurredAt: row.date!,
      );
      final ledger = _Ledger();
      final importer = StatementImporter(ledger);
      expect(await importer.duplicates([intent]), isEmpty);
      final first = await importer.commit(
        [intent],
        duplicates: {},
        isCurrent: () => true,
        progress: (_) {},
      );
      expect(first.imported, 1);
      expect(await importer.duplicates([intent]), {intent.operationId});
      final skipped = await importer.commit(
        [intent],
        duplicates: {intent.operationId},
        isCurrent: () => true,
        progress: (_) {},
      );
      expect(skipped.skipped, 1);
      expect(ledger.saved, hasLength(1));
      ledger.failure = const LedgerFailure('Connection lost', uncertain: true);
      final failed = await importer.commit(
        [intent],
        duplicates: {},
        isCurrent: () => true,
        progress: (_) {},
      );
      expect(failed.pending, same(intent));
      expect(failed.failed, 1);
    },
  );
}
