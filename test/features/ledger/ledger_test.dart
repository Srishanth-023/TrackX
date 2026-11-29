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

  LedgerIntent transfer(
    int amount,
    WalletKind source, {
    WalletKind? target,
    LedgerEntry? edit,
  }) => LedgerIntent(
    operationId: LedgerIntent.newOperationId(),
    kind: EntryKind.transfer,
    wallet: source,
    destination: target ?? source.other,
    amountPaise: amount,
    note: 'Moved between wallets',
    occurredAt: DateTime.utc(2024, 2, 29),
    entryId: edit?.id,
    expectedRevision: edit?.revision,
  );

  test('one paise and the full source balance transfer in both directions', () {
    for (final (source, amount, cashDelta, digitalDelta) in [
      (WalletKind.cash, 1, -1, 1),
      (WalletKind.cash, 250, -250, 250),
      (WalletKind.digital, 1, 1, -1),
      (WalletKind.digital, 150, 150, -150),
    ]) {
      final intent = transfer(amount, source)..validate();
      final mutation = planLedgerMutation(
        intent,
        cashPaise: 250,
        digitalPaise: 150,
      );
      expect(mutation.cashDelta, cashDelta);
      expect(mutation.digitalDelta, digitalDelta);
      expect((250 + mutation.cashDelta) + (150 + mutation.digitalDelta), 400);
      expect(mutation.entry.destination, source.other);
      expect(mutation.entry.amountPaise, amount);
    }
  });

  test('transfer checks amount, direction, source balance and destination headroom', () {
    for (final invalid in [
      transfer(0, WalletKind.cash),
      transfer(-1, WalletKind.cash),
      transfer(maxWalletPaise + 1, WalletKind.cash),
      transfer(1, WalletKind.cash, target: WalletKind.cash),
    ]) {
      expect(invalid.validate, throwsA(isA<LedgerFailure>()));
    }
    expect(
      () => planLedgerMutation(
        transfer(251, WalletKind.cash),
        cashPaise: 250,
        digitalPaise: 0,
      ),
      throwsA(isA<LedgerFailure>()),
    );
    expect(
      () => planLedgerMutation(
        transfer(1, WalletKind.cash),
        cashPaise: 250,
        digitalPaise: maxWalletPaise,
      ),
      throwsA(isA<LedgerFailure>()),
    );
  });

  test('transfer edit corrects contributions without changing total or accepting a stale revision', () {
    final original = planLedgerMutation(
      transfer(500, WalletKind.cash),
      cashPaise: 2000,
      digitalPaise: 3000,
    ).entry;
    final intent = transfer(100, WalletKind.digital, edit: original)
      ..validate();
    final edited = planLedgerMutation(
      intent,
      cashPaise: 1500,
      digitalPaise: 3500,
      previous: original,
    );
    expect(edited.entry.id, original.id);
    expect(edited.entry.revision, 1);
    expect(1500 + edited.cashDelta, 2100);
    expect(3500 + edited.digitalDelta, 2900);
    expect((1500 + edited.cashDelta) + (3500 + edited.digitalDelta), 5000);
    expect(
      () => planLedgerMutation(
        intent,
        cashPaise: 2100,
        digitalPaise: 2900,
        previous: edited.entry,
      ),
      throwsA(isA<LedgerFailure>()),
    );
  });
}
