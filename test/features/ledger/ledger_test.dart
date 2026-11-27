import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/features/ledger/ledger.dart';

void main() {
  test('parses only exact decimal INR amounts within the upper bound', () {
    expect(parseRupees(' 125.5 '), 12550);
    expect(parseRupees('0.01'), 1);
    expect(parseRupees('1000000.00'), maxWalletPaise);
    for (final value in [
      '1e2',
      'NaN',
      '-1.00',
      '1,000',
      '1.001',
      '1000000.01',
    ]) {
      expect(parseRupees(value), isNull, reason: value);
    }
  });

  test(
    'credit, debit, and adjustment preserve bounds using integer deltas',
    () {
      LedgerIntent intent(EntryKind kind, int amountPaise) => LedgerIntent(
        operationId: LedgerIntent.newOperationId(),
        kind: kind,
        wallet: WalletKind.cash,
        amountPaise: amountPaise,
        note: '',
        occurredAt: DateTime.utc(2026),
      );
      expect(ledgerDelta(intent(EntryKind.credit, 100), 0), 100);
      expect(ledgerDelta(intent(EntryKind.debit, 75), 100), -75);
      expect(ledgerDelta(intent(EntryKind.adjustment, 0), 100), -100);
      expect(
        () => ledgerDelta(intent(EntryKind.debit, 101), 100),
        throwsA(isA<LedgerFailure>()),
      );
      expect(
        () => ledgerDelta(intent(EntryKind.credit, 1), maxWalletPaise),
        throwsA(isA<LedgerFailure>()),
      );
      expect(
        () => ledgerDelta(intent(EntryKind.adjustment, 100), 100),
        throwsA(isA<LedgerFailure>()),
      );
    },
  );
}
