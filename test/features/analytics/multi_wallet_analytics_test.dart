import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/app/trackx_theme.dart';
import 'package:trackx/features/analytics/analytics_charts.dart';
import 'package:trackx/features/analytics/cash_flow.dart';
import 'package:trackx/features/home/home_view_model.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/wallets/wallets.dart';

void main() {
  test(
    'summarize computes per-wallet breakdown, excludes transfers/adjustments/reversals, and supports wallet filtering',
    () {
      const hdfc = 'dw_aaaa11112222';
      const sbi = 'dw_bbbb33334444';
      const archivedId = 'dw_cccc55556666';
      final balance = WalletBalance(
        cashPaise: 5000,
        schemaVersion: 2,
        digitalWallets: const [
          DigitalWalletAccount(
            id: hdfc,
            name: 'HDFC Main',
            balancePaise: 12000,
          ),
          DigitalWalletAccount(id: sbi, name: 'SBI Card', balancePaise: 3000),
        ],
        archivedWallets: const [
          DigitalWalletAccount(
            id: archivedId,
            name: 'Old Bank',
            balancePaise: 0,
            archived: true,
          ),
        ],
      );

      final window = reportWindow(
        ReportPeriod.monthly,
        DateTime.utc(2025, 8, 10),
      );
      final ts = DateTime.utc(2025, 8, 5, 10, 0);
      final reversedId = LedgerIntent.newOperationId();
      final reversalId = LedgerIntent.newOperationId();
      final entries = <LedgerEntry>[
        LedgerEntry(
          id: LedgerIntent.newOperationId(),
          kind: EntryKind.credit,
          walletId: hdfc,
          amountPaise: 10000,
          note: 'Salary',
          occurredAt: ts,
          revision: 0,
          adjustmentDirection: 0,
        ),
        LedgerEntry(
          id: LedgerIntent.newOperationId(),
          kind: EntryKind.debit,
          walletId: hdfc,
          amountPaise: 2500,
          note: 'SIP',
          occurredAt: ts,
          revision: 0,
          adjustmentDirection: 0,
        ),
        LedgerEntry(
          id: LedgerIntent.newOperationId(),
          kind: EntryKind.debit,
          walletId: sbi,
          amountPaise: 1500,
          note: 'Fuel',
          occurredAt: ts,
          revision: 0,
          adjustmentDirection: 0,
        ),
        LedgerEntry(
          id: LedgerIntent.newOperationId(),
          kind: EntryKind.debit,
          walletId: archivedId,
          walletNameSnapshot: 'Old Bank',
          amountPaise: 700,
          note: 'Legacy fee',
          occurredAt: ts,
          revision: 0,
          adjustmentDirection: 0,
        ),
        LedgerEntry(
          id: LedgerIntent.newOperationId(),
          kind: EntryKind.transfer,
          walletId: hdfc,
          destinationId: sbi,
          amountPaise: 4000,
          note: 'Transfer D2D',
          occurredAt: ts,
          revision: 0,
          adjustmentDirection: 0,
        ),
        LedgerEntry(
          id: LedgerIntent.newOperationId(),
          kind: EntryKind.adjustment,
          walletId: cashWalletId,
          amountPaise: 5000,
          adjustmentDirection: 1,
          note: 'Opening cash',
          occurredAt: ts,
          revision: 0,
        ),
        LedgerEntry(
          id: reversedId,
          kind: EntryKind.debit,
          walletId: cashWalletId,
          amountPaise: 999,
          note: 'Mistake',
          occurredAt: ts,
          revision: 0,
          adjustmentDirection: 0,
          reversedByEntryId: reversalId,
        ),
        LedgerEntry(
          id: reversalId,
          kind: EntryKind.reversal,
          walletId: cashWalletId,
          amountPaise: 999,
          note: '',
          occurredAt: ts,
          revision: 0,
          adjustmentDirection: 0,
          reversesEntryId: reversedId,
        ),
      ];

      final full = summarize(
        ReportPeriod.monthly,
        window,
        entries,
        balance: balance,
      );
      expect(full.creditPaise, 10000);
      expect(full.debitPaise, 4700);
      expect(full.cashDebitPaise, 0);
      expect(full.digitalDebitPaise, 4700);
      expect(full.transfers, 1);
      expect(full.adjustments, 1);
      expect(full.walletBreakdown.length, 4);

      final hdfcStat = full.walletBreakdown.singleWhere(
        (w) => w.walletId == hdfc,
      );
      expect(hdfcStat.creditPaise, 10000);
      expect(hdfcStat.debitPaise, 2500);
      expect(hdfcStat.netPaise, 7500);
      expect(hdfcStat.transactionCount, 2);

      final archivedStat = full.walletBreakdown.singleWhere(
        (w) => w.walletId == archivedId,
      );
      expect(archivedStat.archived, isTrue);
      expect(archivedStat.debitPaise, 700);

      final sbiFiltered = summarize(
        ReportPeriod.monthly,
        window,
        entries,
        walletId: sbi,
        balance: balance,
      );
      expect(sbiFiltered.creditPaise, 0);
      expect(sbiFiltered.debitPaise, 1500);
      expect(sbiFiltered.transfers, 1);
    },
  );

  testWidgets(
    'MultiWalletDistributionCard & WalletComparisonCard render multi-wallet and empty zero states without overflow',
    (tester) async {
      final zeroBalance = WalletBalance(
        cashPaise: 0,
        schemaVersion: 2,
        digitalWallets: const [
          DigitalWalletAccount(
            id: 'dw_111111111111',
            name: 'Bank A',
            balancePaise: 0,
          ),
          DigitalWalletAccount(
            id: 'dw_222222222222',
            name: 'Bank B',
            balancePaise: 0,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: trackxTheme(Brightness.light),
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  MultiWalletDistributionCard(balance: zeroBalance),
                  const WalletComparisonCard(breakdown: []),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('No wallet balances yet.'), findsOneWidget);
      expect(find.text('No wallet comparison activity yet.'), findsOneWidget);

      final populated = WalletBalance(
        cashPaise: 2500,
        schemaVersion: 2,
        digitalWallets: const [
          DigitalWalletAccount(
            id: 'dw_111111111111',
            name: 'Bank A',
            balancePaise: 10000,
            color: WalletColor.indigo,
          ),
          DigitalWalletAccount(
            id: 'dw_222222222222',
            name: 'Bank B',
            balancePaise: 7500,
            color: WalletColor.teal,
          ),
        ],
      );
      String? selected;
      await tester.pumpWidget(
        MaterialApp(
          theme: trackxTheme(Brightness.dark),
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  MultiWalletDistributionCard(balance: populated),
                  WalletComparisonCard(
                    breakdown: const [
                      WalletPeriodStats(
                        walletId: cashWalletId,
                        label: 'Cash',
                        creditPaise: 2000,
                        debitPaise: 500,
                        transactionCount: 2,
                      ),
                      WalletPeriodStats(
                        walletId: 'dw_111111111111',
                        label: 'Bank A',
                        creditPaise: 15000,
                        debitPaise: 5000,
                        transactionCount: 4,
                      ),
                    ],
                    onSelectWallet: (id) => selected = id,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Combined Digital subtotal:'), findsOneWidget);
      await tester.ensureVisible(find.text('Bank A').last);
      await tester.tap(find.text('Bank A').last);
      expect(selected, 'dw_111111111111');
    },
  );
}
