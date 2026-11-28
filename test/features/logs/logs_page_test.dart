import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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

void main() {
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
}
