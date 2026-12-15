import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/data/mock_workspace.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/onboarding/account_setup.dart';
import 'package:trackx/features/reminders/reminders.dart';
import 'package:trackx/features/settings/financial_export.dart';
import 'package:trackx/features/wallets/manage_wallets_page.dart';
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
    'multi-wallet planner enforces D2D transfers, active caps, and reconciliation',
    () {
      const hdfc = 'dw_111111111111';
      const sbi = 'dw_222222222222';
      const archived = 'dw_333333333333';
      final when = DateTime.utc(2025, 6, 15, 10, 0);

      final t1 = planLedgerMutation(
        LedgerIntent(
          operationId: LedgerIntent.newOperationId(),
          kind: EntryKind.transfer,
          walletId: hdfc,
          destinationId: sbi,
          amountPaise: 4500,
          note: 'Bank sweep',
          occurredAt: when,
        ),
        cashPaise: 1000,
        digitalBalances: {hdfc: 10000, sbi: 500},
      );
      expect(t1.cashDelta, 0);
      expect(t1.digitalDeltas, {hdfc: -4500, sbi: 4500});
      expect(t1.digitalDelta, 0);

      // Edit transfer to Cash and verify delta calculation.
      final t1Edited = planLedgerMutation(
        LedgerIntent(
          operationId: LedgerIntent.newOperationId(),
          kind: EntryKind.transfer,
          walletId: hdfc,
          destinationId: cashWalletId,
          amountPaise: 2000,
          note: 'ATM',
          occurredAt: when,
          entryId: t1.entry.id,
          expectedRevision: t1.entry.revision,
        ),
        cashPaise: 1000,
        digitalBalances: {hdfc: 5500, sbi: 5000},
        previous: t1.entry,
      );
      expect(t1Edited.cashDelta, 2000);
      expect(t1Edited.digitalDeltas[hdfc], 2500);
      expect(t1Edited.digitalDeltas[sbi], -4500);

      // Archived wallet rejects new debit.
      expect(
        () => planLedgerMutation(
          LedgerIntent(
            operationId: LedgerIntent.newOperationId(),
            kind: EntryKind.debit,
            walletId: archived,
            amountPaise: 100,
            note: '',
            occurredAt: when,
          ),
          cashPaise: 1000,
          digitalBalances: {hdfc: 5000},
        ),
        throwsA(isA<LedgerFailure>()),
      );

      final report = reconcileLedgerEntries(
        [t1Edited.entry],
        cashPaise: 2000,
        digitalBalances: {hdfc: -2000, sbi: 0},
      );
      expect(report.matches, isTrue);
    },
  );

  test(
    'MockWorkspace supports lazy v1->v2 migration, 5-wallet cap, rename, reorder, archive & restore',
    () async {
      final storage = _MemoryStorage();
      final workspace = await MockWorkspace.open(storage);
      final uid = await workspace.createAccount(
        'multi@example.test',
        'mock-password-123',
      );
      await workspace.initialize(uid, ProfileDraft('multi', 'Multi'));
      final home = workspace.homeFor(uid);
      final ledger = workspace.ledgerFor(uid);
      final manager = workspace.walletManagerFor(uid);
      final reminders = workspace.remindersFor(uid);

      // Initially starts at v1 single digital wallet.
      var bal = (await home.wallet.readBalance())!;
      expect(bal.schemaVersion, 1);
      expect(bal.isSingleDigital, isTrue);
      expect(bal.digitalWallets.single.id, defaultDigitalWalletId);

      // Rename first wallet upgrades lazily to v2.
      await manager.updateDigitalWallet(
        operationId: LedgerIntent.newOperationId(),
        walletId: defaultDigitalWalletId,
        name: 'HDFC Bank',
        icon: WalletIcon.bank,
        color: WalletColor.indigo,
      );
      bal = (await home.wallet.readBalance())!;
      expect(bal.schemaVersion, 2);
      expect(bal.primaryDigital.name, 'HDFC Bank');

      // Add up to 4 more wallets (total 5 digital active wallets).
      final addedIds = <String>[];
      for (final (name, openPaise) in [
        ('SBI Savings', 25000),
        ('ICICI UPI', 0),
        ('Axis Bank', 1200),
        ('Canara Bank', 0),
      ]) {
        final id = newDigitalWalletId();
        addedIds.add(id);
        await manager.addDigitalWallet(
          operationId: LedgerIntent.newOperationId(),
          walletId: id,
          name: name,
          openingBalancePaise: openPaise,
          icon: WalletIcon.upi,
          color: WalletColor.teal,
        );
      }

      bal = (await home.wallet.readBalance())!;
      expect(bal.digitalWallets.length, 5);
      expect(bal.digitalPaise, 26200);
      expect(bal.canAddDigitalWallet, isFalse);

      // Duplicate name & 6th active Digital wallet both fail cleanly.
      await expectLater(
        manager.addDigitalWallet(
          operationId: LedgerIntent.newOperationId(),
          walletId: newDigitalWalletId(),
          name: 'hdfc bank',
        ),
        throwsA(isA<LedgerFailure>()),
      );
      await expectLater(
        manager.addDigitalWallet(
          operationId: LedgerIntent.newOperationId(),
          walletId: newDigitalWalletId(),
          name: 'Sixth Bank',
        ),
        throwsA(isA<LedgerFailure>()),
      );

      // Reorder Digital wallets.
      final reversedOrder = bal.activeDigitalIds.reversed.toList();
      await manager.reorderDigitalWallets(
        operationId: LedgerIntent.newOperationId(),
        orderedIds: reversedOrder,
      );
      bal = (await home.wallet.readBalance())!;
      expect(bal.activeDigitalIds, reversedOrder);

      // Archiving non-zero balance fails until transferred out.
      final sbiId = addedIds[0];
      await expectLater(
        manager.archiveDigitalWallet(
          operationId: LedgerIntent.newOperationId(),
          walletId: sbiId,
        ),
        throwsA(isA<LedgerFailure>()),
      );

      // Record debit then attach active reminder to SBI, verify archival blocks on active reminder too.
      final rem = FinancialReminder(
        id: newReminderId(),
        title: 'SBI SIP',
        category: ReminderCategory.sip,
        amountPaise: 5000,
        walletId: sbiId,
        frequency: RecurrenceFrequency.monthly,
        startDay: '2026-01-10',
        timeMinutes: 540,
      );
      await reminders.saveReminder(rem);

      // Transfer remaining balance out of SBI.
      await ledger.commit(
        LedgerIntent(
          operationId: LedgerIntent.newOperationId(),
          kind: EntryKind.transfer,
          walletId: sbiId,
          destinationId: defaultDigitalWalletId,
          amountPaise: 25000,
          note: 'Before archive',
          occurredAt: DateTime.now(),
        ),
      );

      // Still blocked because of active reminder!
      await expectLater(
        manager.archiveDigitalWallet(
          operationId: LedgerIntent.newOperationId(),
          walletId: sbiId,
        ),
        throwsA(isA<LedgerFailure>()),
      );

      // Pause reminder -> now archival succeeds!
      await reminders.saveReminder(
        FinancialReminder(
          id: rem.id,
          title: rem.title,
          category: rem.category,
          amountPaise: rem.amountPaise,
          walletId: rem.walletId,
          frequency: rem.frequency,
          startDay: rem.startDay,
          timeMinutes: rem.timeMinutes,
          status: ReminderStatus.paused,
        ),
      );
      await manager.archiveDigitalWallet(
        operationId: LedgerIntent.newOperationId(),
        walletId: sbiId,
      );

      // Reopen persistence and inspect v2 backup + CSV wallet columns.
      final reopened = await MockWorkspace.open(storage);
      final latestBal = (await reopened.homeFor(uid).wallet.readBalance())!;
      expect(latestBal.digitalWallets.length, 4);
      expect(latestBal.archivedWallets.single.id, sbiId);

      final exporter = reopened.exportFor(uid);
      final backupBytes = await exporter.backup('1.0.0');
      final preview = inspectBackup(backupBytes, exporter.identity);
      expect(preview.activeDigitalCount, 4);
      expect(preview.archivedWalletCount, 1);
      expect(preview.reminderCount, 1);

      final csv = utf8.decode(
        await exporter.report(csv: true, appVersion: '1.0.0'),
      );
      expect(csv, contains('wallet_id,destination_wallet_id'));
      expect(csv, contains('SBI Savings'));

      // Restore SBI brings active count back to 5.
      await reopened
          .walletManagerFor(uid)
          .restoreDigitalWallet(
            operationId: LedgerIntent.newOperationId(),
            walletId: sbiId,
          );
      final afterRestore = (await reopened.homeFor(uid).wallet.readBalance())!;
      expect(afterRestore.digitalWallets.length, 5);
      expect(afterRestore.archivedWallets, isEmpty);
    },
  );

  testWidgets(
    'ManageWalletsPage displays wallets and allows adding a Digital wallet',
    (tester) async {
      final storage = _MemoryStorage();
      final workspace = await MockWorkspace.open(storage);
      final uid = await workspace.createAccount(
        'ui@example.test',
        'mock-password-123',
      );
      await workspace.initialize(uid, ProfileDraft('ui', 'UI'));
      var changedCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: ManageWalletsPage(
            readBalance: workspace.homeFor(uid).wallet.readBalance,
            ledger: workspace.ledgerFor(uid),
            walletManager: workspace.walletManagerFor(uid),
            reminders: workspace.remindersFor(uid),
            onChanged: () => changedCount++,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Manage wallets'), findsOneWidget);
      expect(find.text('Cash'), findsOneWidget);
      expect(find.text('Digital'), findsOneWidget);

      await tester.tap(find.text('Add wallet'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextField, 'Wallet name'),
        'Canara Bank',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Opening balance'),
        '1500',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(changedCount, 1);
      expect(find.text('Canara Bank'), findsOneWidget);
      final bal = (await workspace.homeFor(uid).wallet.readBalance())!;
      expect(bal.digitalWallets.length, 2);
      expect(bal.digitalPaise, 150000);
    },
  );
}
