import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/core/firestore_requests.dart';
import 'package:trackx/features/home/home_view_model.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/logs/logs_page.dart';

class _PagedLedger implements LedgerRepository {
  int reads = 0;
  final day = DateTime.utc(2026, 11, 28, 6);

  LedgerEntry entry(String id, String note, EntryKind kind) => LedgerEntry(
    id: id,
    kind: kind,
    wallet: WalletKind.cash,
    amountPaise: 200,
    note: note,
    occurredAt: day,
    revision: 0,
    adjustmentDirection: 0,
  );

  @override
  Future<void> commit(LedgerIntent intent) async => throw UnimplementedError();

  @override
  Future<LedgerPage> fetchPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    int limit = 25,
  }) async {
    reads++;
    expect(limit, 25);
    if (after == null) {
      return LedgerPage([
        entry('first', 'Lunch', EntryKind.debit),
      ], LedgerCursor(day, 'first'));
    }
    expect(after.id, 'first');
    return LedgerPage([entry('second', 'Book refund', EntryKind.credit)], null);
  }
}

class _ReversalLedger implements LedgerRepository {
  _ReversalLedger(this.original);

  LedgerEntry original;
  LedgerEntry? reversal;
  int cash = 500;

  @override
  Future<void> commit(LedgerIntent intent) async {
    final result = planLedgerMutation(
      intent,
      cashPaise: cash,
      digitalPaise: 0,
      previous: original,
    );
    cash += result.cashDelta;
    original = result.reversedOriginal!;
    reversal = result.entry;
  }

  @override
  Future<LedgerPage> fetchPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    int limit = 100,
  }) async => LedgerPage([?reversal, original], null);
}

void main() {
  testWidgets(
    'Logs previews the wallet change and links both immutable history rows',
    (tester) async {
      final ledger = _ReversalLedger(
        LedgerEntry(
          id: 'a' * 32,
          kind: EntryKind.credit,
          wallet: WalletKind.cash,
          amountPaise: 500,
          note: 'Wrong cash entry',
          occurredAt: DateTime.utc(2024),
          revision: 0,
          adjustmentDirection: 0,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LogsPage(
              ledger: ledger,
              active: true,
              onLedgerChanged: () {},
              onUnconfirmed: (_) {},
              cacheRevision: 0,
              readBalance: () async =>
                  WalletBalance(cashPaise: ledger.cash, digitalPaise: 0),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Wrong cash entry'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reverse transaction'));
      await tester.pumpAndSettle();
      expect(find.text('Expected balance: ₹0.00'), findsOneWidget);
      expect(ledger.cash, 500);
      await tester.tap(find.text('Confirm reversal'));
      await tester.pumpAndSettle();
      expect(ledger.cash, 0);
      expect(find.text('Transaction reversed.'), findsOneWidget);

      await tester.tap(find.text('Wrong cash entry'));
      await tester.pumpAndSettle();
      expect(find.text('Credit · Reversed'), findsOneWidget);
      expect(find.text('Edit transaction'), findsNothing);
      expect(find.text('Reverse transaction'), findsNothing);
      expect(find.text('Reversed by ${ledger.reversal!.id}'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ValueKey(ledger.reversal!.id)));
      await tester.pumpAndSettle();
      expect(find.text('Reversal of ${ledger.original.id}'), findsOneWidget);
    },
  );

  testWidgets(
    'Logs searches loaded pages and applies filters without refetching',
    (tester) async {
      final ledger = _PagedLedger();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LogsPage(
              ledger: ledger,
              active: true,
              onLedgerChanged: () {},
              onUnconfirmed: (_) {},
              cacheRevision: 0,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Lunch'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'refund');
      await tester.pumpAndSettle();
      expect(find.text('No matching transactions'), findsOneWidget);
      expect(ledger.reads, 1);
      await tester.tap(find.text('Load more'));
      await tester.pumpAndSettle();
      expect(find.text('Book refund'), findsOneWidget);
      expect(find.text('Lunch'), findsNothing);
      expect(ledger.reads, 2);

      await tester.tap(find.byTooltip('Clear search'));
      await tester.tap(find.widgetWithText(FilterChip, 'Filters'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilterChip, 'Debit'));
      await tester.pumpAndSettle();
      expect(find.text('Book refund'), findsNothing);
      expect(ledger.reads, 2);
    },
  );

  testWidgets(
    'Logs keeps loaded entries and blocks mutations on Spark quota refresh error',
    (tester) async {
      var failQuota = false;
      final base = _PagedLedger();
      final ledger = _QuotaLogsLedger(base, () => failQuota);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LogsPage(
              ledger: ledger,
              active: true,
              onLedgerChanged: () {},
              onUnconfirmed: (_) {},
              cacheRevision: 0,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Lunch'), findsOneWidget);

      failQuota = true;
      await tester.tap(find.byTooltip('Refresh transactions'));
      await tester.pumpAndSettle();
      expect(find.text(FirestoreIssue.limited.message), findsOneWidget);
      expect(
        find.text(
          'Showing previously loaded transactions. Refresh to check for updates.',
        ),
        findsOneWidget,
      );
      expect(find.text('Lunch'), findsOneWidget);

      await tester.tap(find.text('Lunch'));
      await tester.pumpAndSettle();
      expect(find.text('Edit transaction'), findsNothing);
      expect(find.text('Reverse transaction'), findsNothing);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      failQuota = false;
      final tryAgain = find.text('Try again');
      await Scrollable.ensureVisible(tester.element(tryAgain), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(tryAgain);
      await tester.pumpAndSettle();
      expect(find.text(FirestoreIssue.limited.message), findsNothing);
    },
  );
}

class _QuotaLogsLedger implements LedgerRepository {
  _QuotaLogsLedger(this.delegate, this.shouldFail);
  final LedgerRepository delegate;
  final bool Function() shouldFail;

  @override
  Future<void> commit(LedgerIntent intent) => delegate.commit(intent);

  @override
  Future<LedgerPage> fetchPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    int limit = 25,
  }) async {
    if (shouldFail()) throw const FirestoreFailure(FirestoreIssue.limited);
    return delegate.fetchPage(
      start: start,
      end: end,
      after: after,
      limit: limit,
    );
  }
}
