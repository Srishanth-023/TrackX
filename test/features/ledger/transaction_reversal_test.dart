import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/features/analytics/cash_flow.dart';
import 'package:trackx/features/ledger/ledger.dart';

String id(int n) => n.toRadixString(16).padLeft(32, '0');

void main() {
  final date = DateTime.utc(2024, 12, 31, 18, 0);

  LedgerEntry entry(EntryKind kind, {int revision = 0, int amount = 100}) =>
      LedgerEntry(
        id: id(1),
        kind: kind,
        wallet: WalletKind.cash,
        amountPaise: amount,
        note: '',
        occurredAt: date,
        revision: revision,
        adjustmentDirection: 0,
      );

  LedgerIntent reverse(LedgerEntry original, {int number = 2, DateTime? at}) =>
      LedgerIntent(
        operationId: id(number),
        kind: EntryKind.reversal,
        wallet: original.walletCategory,
        amountPaise: original.amountPaise,
        note: '',
        occurredAt: at ?? date,
        entryId: original.id,
        expectedRevision: original.revision,
      );

  test(
    'spent credits, full wallets, stale revisions and forbidden edits are rejected',
    () {
      final credit = entry(EntryKind.credit);
      final debit = entry(EntryKind.debit);
      final undo = reverse(credit);
      expect(
        () => planLedgerMutation(
          undo,
          cashPaise: 99,
          digitalPaise: 900,
          previous: credit,
        ),
        throwsA(isA<LedgerFailure>()),
      );
      expect(
        () => planLedgerMutation(
          reverse(debit),
          cashPaise: maxWalletPaise,
          digitalPaise: 0,
          previous: debit,
        ),
        throwsA(isA<LedgerFailure>()),
      );
      final edited = entry(EntryKind.credit, revision: 1, amount: 143);
      expect(
        () => planLedgerMutation(
          undo,
          cashPaise: 143,
          digitalPaise: 0,
          previous: edited,
        ),
        throwsA(isA<LedgerFailure>()),
      );
      final corrected = planLedgerMutation(
        reverse(edited),
        cashPaise: 143,
        digitalPaise: 0,
        previous: edited,
      );
      expect(corrected.cashDelta, -143);
      expect(corrected.reversedOriginal!.revision, edited.revision);
      expect(corrected.reversedOriginal!.reversedByEntryId, corrected.entry.id);
      expect(
        () => planLedgerMutation(
          reverse(edited, number: 3),
          cashPaise: 143,
          digitalPaise: 0,
          previous: corrected.reversedOriginal,
        ),
        throwsA(isA<LedgerFailure>()),
      );
      final edit = LedgerIntent(
        operationId: id(3),
        kind: EntryKind.credit,
        wallet: WalletKind.cash,
        amountPaise: 90,
        note: '',
        occurredAt: date,
        entryId: edited.id,
        expectedRevision: edited.revision,
      );
      expect(
        () => planLedgerMutation(
          edit,
          cashPaise: 0,
          digitalPaise: 0,
          previous: corrected.reversedOriginal,
        ),
        throwsA(isA<LedgerFailure>()),
      );
      final transfer = entry(EntryKind.transfer);
      expect(
        () => planLedgerMutation(
          reverse(transfer),
          cashPaise: 143,
          digitalPaise: 0,
          previous: transfer,
        ),
        throwsA(isA<LedgerFailure>()),
      );
    },
  );

  test(
    'a reversal spanning India midnight and year-end is excluded from both periods',
    () {
      final credit = entry(EntryKind.credit);
      final nextYear = DateTime.utc(2024, 12, 31, 18, 31);
      final mutation = planLedgerMutation(
        reverse(credit, at: nextYear),
        cashPaise: 100,
        digitalPaise: 0,
        previous: credit,
      );
      final pair = [mutation.reversedOriginal!, mutation.entry];
      for (final anchor in [date, nextYear]) {
        final report = summarize(
          ReportPeriod.yearly,
          reportWindow(ReportPeriod.yearly, anchor),
          pair,
        );
        expect(report.creditPaise, 0);
        expect(report.debitPaise, 0);
        expect(report.netPaise, 0);
        expect(report.adjustments, 0);
      }
      expect(
        reconcileLedgerEntries(pair, cashPaise: 0, digitalPaise: 0).matches,
        isTrue,
      );
    },
  );

  test(
    'random credits, debits and reversals match an independent integer journal',
    () {
      final random = Random(4851);
      final entries = <String, LedgerEntry>{};
      final amounts = <String, (WalletKind, int)>{};
      final balances = {WalletKind.cash: 0, WalletKind.digital: 0};
      final live = <String>[];
      for (var step = 1; step <= 600; step++) {
        final reverseExisting = live.isNotEmpty && random.nextInt(3) == 0;
        final original = reverseExisting
            ? entries[live[random.nextInt(live.length)]]
            : null;
        final wallet =
            original?.walletCategory ?? WalletKind.values[random.nextInt(2)];
        final int effect;
        final LedgerIntent intent;
        if (original != null) {
          effect = -amounts[original.id]!.$2;
          intent = reverse(original, number: step);
        } else {
          final amount = 1 + random.nextInt(1000);
          final isCredit = random.nextBool();
          effect = isCredit ? amount : -amount;
          intent = LedgerIntent(
            operationId: id(step),
            kind: isCredit ? EntryKind.credit : EntryKind.debit,
            wallet: wallet,
            amountPaise: amount,
            note: '',
            occurredAt: date,
          );
        }
        final expected = balances[wallet]! + effect;
        final cash = balances[WalletKind.cash]!;
        final digital = balances[WalletKind.digital]!;
        if (expected < 0) {
          expect(
            () => planLedgerMutation(
              intent,
              cashPaise: cash,
              digitalPaise: digital,
              previous: original,
            ),
            throwsA(isA<LedgerFailure>()),
          );
        } else {
          final result = planLedgerMutation(
            intent,
            cashPaise: cash,
            digitalPaise: digital,
            previous: original,
          );
          balances[wallet] = expected;
          expect(cash + result.cashDelta, balances[WalletKind.cash]);
          expect(digital + result.digitalDelta, balances[WalletKind.digital]);
          entries[result.entry.id] = result.entry;
          amounts[result.entry.id] = (wallet, effect);
          if (result.reversedOriginal case final marked?) {
            entries[marked.id] = marked;
            live.remove(marked.id);
          } else {
            live.add(result.entry.id);
          }
        }
        expect(
          reconcileLedgerEntries(
            entries.values,
            cashPaise: balances[WalletKind.cash]!,
            digitalPaise: balances[WalletKind.digital]!,
          ).matches,
          isTrue,
        );
      }
    },
  );
}
