import 'dart:math';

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
      expect(mutation.entry.destinationCategory, source.other);
      expect(mutation.entry.amountPaise, amount);
    }
  });

  test(
    'transfer checks amount, direction, source balance and destination headroom',
    () {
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
    },
  );

  test(
    'transfer edit corrects contributions without changing total or accepting a stale revision',
    () {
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
    },
  );
  test('seeded mutations and edits match an independent integer journal', () {
    final random = Random(85322);
    final balances = [0, 0];
    final journal = <String, (int, int)>{};
    final entries = <String, LedgerEntry>{};
    final date = DateTime.utc(2024, 2, 29);
    final originalKinds = EntryKind.values
        .where((kind) => kind != EntryKind.reversal)
        .toList();
    var accepted = 0;
    var rejected = 0;
    for (var step = 0; step < 1600; step++) {
      final candidates = entries.values
          .where((entry) => entry.kind != EntryKind.adjustment)
          .toList();
      final prior = candidates.isNotEmpty && random.nextInt(3) == 0
          ? candidates[random.nextInt(candidates.length)]
          : null;
      final kind =
          prior?.kind ?? originalKinds[random.nextInt(originalKinds.length)];
      final source = random.nextInt(2);
      final target = 1 - source;
      final amount = step % 13 == 0
          ? maxWalletPaise + 1
          : 1 + random.nextInt(maxWalletPaise);
      final intent = LedgerIntent(
        operationId: (step + 1).toRadixString(16).padLeft(32, '0'),
        kind: kind,
        wallet: WalletKind.values[source],
        destination: kind == EntryKind.transfer
            ? WalletKind.values[target]
            : null,
        amountPaise: amount,
        note: '',
        occurredAt: date,
        entryId: prior?.id,
        expectedRevision: prior?.revision,
      );
      final previous = journal[prior?.id] ?? (0, 0);
      final effect = [0, 0];
      effect[source] = switch (kind) {
        EntryKind.credit || EntryKind.repayment => amount,
        EntryKind.debit || EntryKind.transfer || EntryKind.debt => -amount,
        EntryKind.adjustment => amount - balances[source],
        EntryKind.reversal => throw StateError(
          'Reversals use a separate journal test.',
        ),
      };
      if (kind == EntryKind.transfer) effect[target] = amount;
      final next = [
        balances[0] - previous.$1 + effect[0],
        balances[1] - previous.$2 + effect[1],
      ];
      final valid =
          amount <= maxWalletPaise &&
          next.every((value) => value >= 0 && value <= maxWalletPaise) &&
          (kind != EntryKind.adjustment || effect[source] != 0);

      ({
        LedgerEntry entry,
        LedgerEntry? reversedOriginal,
        int cashDelta,
        int digitalDelta,
        Map<String, int> digitalDeltas,
      })
      apply() {
        intent.validate();
        return planLedgerMutation(
          intent,
          cashPaise: balances[0],
          digitalPaise: balances[1],
          previous: prior,
        );
      }

      if (!valid) {
        expect(apply, throwsA(isA<LedgerFailure>()), reason: 'step $step');
        rejected++;
        continue;
      }
      final result = apply();
      expect(balances[0] + result.cashDelta, next[0], reason: 'step $step');
      expect(balances[1] + result.digitalDelta, next[1], reason: 'step $step');
      if (kind == EntryKind.transfer) {
        expect(result.cashDelta + result.digitalDelta, 0);
      }
      expect(result.entry.revision, (prior?.revision ?? -1) + 1);
      balances.setAll(0, next);
      journal[result.entry.id] = (effect[0], effect[1]);
      entries[result.entry.id] = result.entry;
      accepted++;
    }
    expect(accepted, greaterThan(300));
    expect(rejected, greaterThan(300));
    expect(
      reconcileLedgerEntries(
        entries.values,
        cashPaise: balances[0],
        digitalPaise: balances[1],
      ).matches,
      isTrue,
    );
  });
}
