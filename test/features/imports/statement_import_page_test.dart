import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/app/trackx_theme.dart';
import 'package:trackx/features/categories/categories.dart';
import 'package:trackx/features/home/home_view_model.dart';
import 'package:trackx/features/imports/statement_import_page.dart';
import 'package:trackx/features/ledger/ledger.dart';

class _ReviewLedger implements LedgerRepository {
  final entries = <LedgerIntent>[];
  @override
  Future<void> commit(LedgerIntent intent) async => entries.add(intent);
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
    'PDF review requires wallet, row approval and explicit confirmation before any write',
    (tester) async {
      tester.view.physicalSize = const Size(500, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const channel = MethodChannel('trackx/financial-files');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'choosePdf':
            return Uint8List.fromList([37, 80, 68, 70, 45]);
          case 'extractPdf':
            return ['01/12/2025 09:30 Cafe 12.01 DR'];
          default:
            fail('Unexpected file request');
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final ledger = _ReviewLedger();
      await tester.pumpWidget(
        MaterialApp(
          theme: trackxTheme(Brightness.light),
          home: StatementImportPage(
            ledger: ledger,
            wallets: const WalletBalance(cashPaise: 5000, digitalPaise: 0),
            categories: DefaultCategoryCatalog.allDefaults,
            isCurrent: () => true,
            onPending: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text('Choose PDF'));
        await Future<void>.delayed(const Duration(milliseconds: 500));
      });
      await tester.pumpAndSettle();
      expect(ledger.entries, isEmpty);
      expect(find.text('1 Dec 2025'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Check duplicates and confirm'),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.byType(DropdownButtonFormField<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cash').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('1 Dec 2025'));
      await tester.pumpAndSettle();
      expect(find.text('Review extracted transaction'), findsOneWidget);
      await tester.tap(find.text('Approve row'));
      await tester.pumpAndSettle();
      expect(ledger.entries, isEmpty);
      await tester.tap(find.text('Check duplicates and confirm'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Confirm financial import'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(ledger.entries, isEmpty);
      await tester.tap(find.text('Check duplicates and confirm'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.text('Import transactions'));
      await tester.pumpAndSettle();
      expect(ledger.entries, hasLength(1));
      expect(ledger.entries.single.amountPaise, 1201);
      expect(ledger.entries.single.kind, EntryKind.debit);
      expect(ledger.entries.single.walletId, 'cash');
      expect(find.textContaining('1 imported'), findsOneWidget);
    },
  );
}
