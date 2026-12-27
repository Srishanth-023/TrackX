import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/core/reporting_time.dart';
import 'package:trackx/data/mock_workspace.dart';
import 'package:trackx/features/analytics/cash_flow.dart';
import 'package:trackx/features/debts/debt_management_page.dart';
import 'package:trackx/features/debts/debts.dart';
import 'package:trackx/features/home/home_page.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/onboarding/account_setup.dart';
import 'package:trackx/features/reminders/reminder_scheduler.dart';
import 'package:trackx/features/wallets/wallets.dart';

class _MemoryStorage implements MockStorage {
  String? payload;

  @override
  Future<String?> read() async => payload;

  @override
  Future<void> write(String value) async {
    payload = value;
  }

  @override
  Future<String> digest(String password, String salt) async =>
      Object.hash(password, salt).toString();
}

void main() {
  test(
    'MockWorkspace handles debt creation, partial & full repayments, over-repay guard, analytics exclusion, and safe reversal',
    () async {
      final storage = _MemoryStorage();
      final workspace = await MockWorkspace.open(storage);
      final uid = await workspace.createAccount(
        'debt@example.test',
        'mock-password-123',
      );
      await workspace.initialize(uid, ProfileDraft('debt', 'Debt'));
      final ledger = workspace.ledgerFor(uid);
      final debts = workspace.debtsFor(uid);
      final home = workspace.homeFor(uid);

      // Fund Digital wallet with ₹1,000.00.
      await ledger.commit(
        LedgerIntent(
          operationId: LedgerIntent.newOperationId(),
          kind: EntryKind.credit,
          walletId: defaultDigitalWalletId,
          amountPaise: 100000,
          note: 'Salary',
          occurredAt: DateTime.now(),
        ),
      );

      // Create debt of ₹400.00 from Digital with reminder enabled.
      final debtId = newDebtId();
      final debtOp = LedgerIntent.newOperationId();
      await debts.createDebt(
        operationId: debtOp,
        debtId: debtId,
        borrowerName: 'Rohan',
        amountPaise: 40000,
        sourceWalletId: defaultDigitalWalletId,
        lentAt: DateTime.now(),
        expectedRepaymentDay: '2026-12-20',
        note: 'Dinner split',
        reminderEnabled: true,
        reminderTimeMinutes: 540,
      );

      // Idempotent replay with same operationId commits at most once.
      await debts.createDebt(
        operationId: debtOp,
        debtId: debtId,
        borrowerName: 'Rohan',
        amountPaise: 40000,
        sourceWalletId: defaultDigitalWalletId,
        lentAt: DateTime.now(),
      );

      var bal = (await home.wallet.readBalance())!;
      expect(bal.digitalPaise, 60000);

      // Insufficient balance throws cleanly.
      await expectLater(
        debts.createDebt(
          operationId: LedgerIntent.newOperationId(),
          debtId: newDebtId(),
          borrowerName: 'Amit',
          amountPaise: 70000,
          sourceWalletId: defaultDigitalWalletId,
          lentAt: DateTime.now(),
        ),
        throwsA(isA<LedgerFailure>()),
      );

      // Partial repayment ₹150.00 into Cash.
      final rep1 = LedgerIntent.newOperationId();
      await debts.recordRepayment(
        operationId: rep1,
        debtId: debtId,
        amountPaise: 15000,
        receivingWalletId: cashWalletId,
        occurredAt: DateTime.now(),
        note: 'First part',
      );
      // Duplicate replay is a no-op.
      await debts.recordRepayment(
        operationId: rep1,
        debtId: debtId,
        amountPaise: 15000,
        receivingWalletId: cashWalletId,
        occurredAt: DateTime.now(),
      );

      // Over-repayment (> ₹250.00 remaining) fails.
      await expectLater(
        debts.recordRepayment(
          operationId: LedgerIntent.newOperationId(),
          debtId: debtId,
          amountPaise: 30000,
          receivingWalletId: cashWalletId,
          occurredAt: DateTime.now(),
        ),
        throwsA(isA<LedgerFailure>()),
      );

      var list = await debts.fetchDebts();
      expect(
        list.single.statusAt(reportingDate(2026, 12, 10)),
        DebtStatus.partiallyRepaid,
      );
      expect(
        list.single.statusAt(reportingDate(2026, 12, 21)),
        DebtStatus.overdue,
      );
      expect(list.single.outstandingPaise, 25000);

      // Cancelling a debt that already has repayments is blocked.
      await expectLater(
        debts.cancelDebt(
          operationId: LedgerIntent.newOperationId(),
          debt: list.single,
        ),
        throwsA(isA<LedgerFailure>()),
      );

      // Notification sync includes due reminder while outstanding > 0.
      final syncItems = buildCustomReminderSyncPayload(
        reminders: const [],
        occurrences: const [],
        debts: list,
        balance: bal,
        now: reportingDate(2026, 12, 10),
      );
      expect(syncItems.single['title'], 'Repayment due · Rohan');

      // Full remaining repayment ₹250.00 into Digital -> auto marks Fully repaid.
      await debts.recordRepayment(
        operationId: LedgerIntent.newOperationId(),
        debtId: debtId,
        amountPaise: 25000,
        receivingWalletId: defaultDigitalWalletId,
        occurredAt: DateTime.now(),
      );

      bal = (await home.wallet.readBalance())!;
      expect(bal.cashPaise, 15000);
      expect(bal.digitalPaise, 85000);

      list = await debts.fetchDebts();
      expect(list.single.isFullyRepaid, isTrue);
      expect(list.single.statusAt(), DebtStatus.fullyRepaid);

      // Analytics excludes debt lent & repayment from income/expenses!
      final entries = (await ledger.fetchPage(limit: 20)).entries;
      final report = summarize(
        ReportPeriod.monthly,
        reportWindow(ReportPeriod.monthly, DateTime.now()),
        entries,
        balance: bal,
      );
      expect(report.creditPaise, 100000);
      expect(report.debitPaise, 0);
      expect(report.lentPaise, 40000);
      expect(report.recoveredPaise, 40000);

      // Reopening persistence preserves debt and repayments, and creating + cancelling a fresh debt reverses cleanly.
      final reopened = await MockWorkspace.open(storage);
      final d2Id = newDebtId();
      await reopened
          .debtsFor(uid)
          .createDebt(
            operationId: LedgerIntent.newOperationId(),
            debtId: d2Id,
            borrowerName: 'Mistake',
            amountPaise: 5000,
            sourceWalletId: cashWalletId,
            lentAt: DateTime.now(),
          );
      final d2 = (await reopened.debtsFor(uid).fetchDebts()).firstWhere(
        (d) => d.id == d2Id,
      );
      await reopened
          .debtsFor(uid)
          .cancelDebt(operationId: LedgerIntent.newOperationId(), debt: d2);
      final afterCancel = (await reopened.homeFor(uid).wallet.readBalance())!;
      expect(afterCancel.cashPaise, 15000);
    },
  );

  testWidgets(
    'Home displays Money to receive without inflating Total available and opens DebtManagementPage',
    (tester) async {
      final storage = _MemoryStorage();
      final workspace = await MockWorkspace.open(storage);
      final uid = await workspace.createAccount(
        'debtui@example.test',
        'mock-password-123',
      );
      await workspace.initialize(uid, ProfileDraft('debtui', 'Sam'));
      await workspace
          .ledgerFor(uid)
          .commit(
            LedgerIntent(
              operationId: LedgerIntent.newOperationId(),
              kind: EntryKind.credit,
              walletId: defaultDigitalWalletId,
              amountPaise: 50000,
              note: 'Init',
              occurredAt: DateTime.now(),
            ),
          );
      await workspace
          .debtsFor(uid)
          .createDebt(
            operationId: LedgerIntent.newOperationId(),
            debtId: newDebtId(),
            borrowerName: 'Kiran',
            amountPaise: 20000,
            sourceWalletId: defaultDigitalWalletId,
            lentAt: DateTime.now(),
          );

      var openedDebts = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomePage(
              viewModel: workspace.homeFor(uid),
              hasSampleData: false,
              ledger: workspace.ledgerFor(uid),
              debts: workspace.debtsFor(uid),
              onOpenDebts: () => openedDebts = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Total available is ₹300.00 (not ₹500.00); Money to receive is ₹200.00.
      expect(find.text('Total available'), findsOneWidget);
      await tester.tap(find.byTooltip('Show balances'));
      await tester.pumpAndSettle();
      expect(find.text('₹300.00'), findsWidgets);
      expect(find.text('Money to receive'), findsOneWidget);
      expect(find.text('₹200.00'), findsOneWidget);

      await tester.tap(find.text('Money to receive'));
      expect(openedDebts, isTrue);

      await tester.scrollUntilVisible(find.text('Debt'), 120);
      expect(find.text('Debt'), findsOneWidget);
      expect(find.text('Transfer'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Debt')).dx,
        lessThan(tester.getTopLeft(find.text('Transfer')).dx),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: DebtManagementPage(
            debts: workspace.debtsFor(uid),
            readBalance: workspace.homeFor(uid).wallet.readBalance,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Kiran'), findsOneWidget);
      expect(find.text('Total outstanding'), findsOneWidget);
    },
  );
}
