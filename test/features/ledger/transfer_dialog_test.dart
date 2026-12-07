import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/ledger/ledger_dialog.dart';

class _Ledger implements LedgerRepository {
  final attempts = <LedgerIntent>[];
  final answer = Completer<void>();

  @override
  Future<void> commit(LedgerIntent intent) async {
    attempts.add(intent);
    if (attempts.length == 1) await answer.future;
  }

  @override
  Future<LedgerPage> fetchPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    int limit = 100,
  }) async => const LedgerPage([], null);
}

void main() {
  testWidgets(
    'validates transfer precision, prevents duplicate taps and retries the same intent',
    (tester) async {
      final ledger = _Ledger();
      final updates = <LedgerIntent?>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => LedgerDialog(
                    kind: EntryKind.transfer,
                    repository: ledger,
                    cashPaise: 10000,
                    digitalPaise: 20000,
                    onUnconfirmed: updates.add,
                  ),
                ),
                child: const Text('Open transfer'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open transfer'));
      await tester.pumpAndSettle();
      final button = find.widgetWithText(FilledButton, 'Confirm transfer');
      final amount = find.widgetWithText(TextFormField, 'Amount');
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('Enter an amount to transfer.'), findsOneWidget);
      await tester.ensureVisible(amount);
      await tester.enterText(amount, '0.001');
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('Use up to two decimal places.'), findsOneWidget);
      await tester.enterText(amount, '1.00');
      final switchDirection = find.byTooltip('Switch transfer direction');
      await tester.ensureVisible(switchDirection);
      await tester.tap(switchDirection);
      await tester.pumpAndSettle();
      expect(find.text('Total stays ₹300.00'), findsOneWidget);
      await tester.tap(button);
      await tester.tap(button);
      await tester.pump();
      expect(ledger.attempts, hasLength(1));
      expect(ledger.attempts.single.walletCategory, WalletKind.digital);
      expect(ledger.attempts.single.destinationCategory, WalletKind.cash);
      ledger.answer.completeError(
        const LedgerFailure('Connection interrupted.', uncertain: true),
      );
      await tester.pumpAndSettle();
      expect(find.text('Connection interrupted.'), findsOneWidget);
      expect(find.text('1.00'), findsOneWidget);
      expect(updates.single, same(ledger.attempts.first));
      await tester.tap(find.widgetWithText(FilledButton, 'Retry'));
      await tester.pumpAndSettle();
      expect(ledger.attempts, hasLength(2));
      expect(ledger.attempts.last, same(ledger.attempts.first));
      expect(updates.last, isNull);
    },
  );
}
