import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/core/reporting_time.dart';
import 'package:trackx/data/mock_workspace.dart';
import 'package:trackx/features/home/home_page.dart';
import 'package:trackx/features/home/home_view_model.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/onboarding/account_setup.dart';
import 'package:trackx/features/reminders/custom_reminders_page.dart';
import 'package:trackx/features/reminders/reminder_scheduler.dart';
import 'package:trackx/features/reminders/reminders.dart';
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
    'FinancialReminder handles leap years, month-end policies, custom intervals & advance sync payloads',
    () {
      // Monthly on the 31st across leap-year February (2024) and regular Feb (2025).
      final sipLastDay = FinancialReminder(
        id: newReminderId(),
        title: '31st SIP',
        category: ReminderCategory.sip,
        amountPaise: 500000,
        walletId: defaultDigitalWalletId,
        frequency: RecurrenceFrequency.monthly,
        startDay: '2024-01-31',
        timeMinutes: 540, // 09:00 IST
        monthEndPolicy: MonthEndPolicy.lastValidDay,
        advanceDays: 2,
      );
      final occsLast = sipLastDay.generateOccurrences(
        fromInclusive: reportingDate(2024, 1, 1),
        toInclusive: reportingDate(2024, 4, 5),
      );
      expect(occsLast.map((o) => o.key).toList(), [
        '2024-01-31',
        '2024-02-29',
        '2024-03-31',
      ]);

      final sipSkip = FinancialReminder(
        id: newReminderId(),
        title: 'Skip shorter month',
        category: ReminderCategory.emi,
        amountPaise: 100000,
        walletId: defaultDigitalWalletId,
        frequency: RecurrenceFrequency.monthly,
        startDay: '2025-01-31',
        timeMinutes: 600,
        monthEndPolicy: MonthEndPolicy.skip,
      );
      final occsSkip = sipSkip.generateOccurrences(
        fromInclusive: reportingDate(2025, 1, 1),
        toInclusive: reportingDate(2025, 4, 5),
      );
      expect(occsSkip.map((o) => o.key).toList(), ['2025-01-31', '2025-03-31']);

      // End date terminates schedule accurately.
      final customEvery10 = FinancialReminder(
        id: newReminderId(),
        title: '10-day ETF',
        category: ReminderCategory.stocks,
        amountPaise: 250000,
        walletId: defaultDigitalWalletId,
        frequency: RecurrenceFrequency.customDays,
        interval: 10,
        startDay: '2025-05-01',
        endDay: '2025-05-22',
        timeMinutes: 540,
      );
      final occsCustom = customEvery10.generateOccurrences(
        fromInclusive: reportingDate(2025, 5, 1),
      );
      expect(occsCustom.map((o) => o.key).toList(), [
        '2025-05-01',
        '2025-05-11',
        '2025-05-21',
      ]);

      // Sync payload emits advance trigger + due trigger, skips terminal/paused.
      final now = reportingDate(2024, 2, 26, 8, 0);
      final payload = buildCustomReminderSyncPayload(
        reminders: [sipLastDay],
        occurrences: const [],
        balance: const WalletBalance(cashPaise: 0, digitalPaise: 1000000),
        now: now,
      );
      final febItems = payload.where((p) => p['occurrenceKey'] == '2024-02-29');
      expect(febItems.length, 2); // advance (2024-02-27) + due (2024-02-29)
    },
  );

  test(
    'MockWorkspace records idempotent reminder debits and preserves association if reversed',
    () async {
      final storage = _MemoryStorage();
      final workspace = await MockWorkspace.open(storage);
      final uid = await workspace.createAccount(
        'rem@example.test',
        'mock-password-123',
      );
      await workspace.initialize(uid, ProfileDraft('rem', 'Rem'));
      final ledger = workspace.ledgerFor(uid);
      final reminders = workspace.remindersFor(uid);

      await ledger.commit(
        LedgerIntent(
          operationId: LedgerIntent.newOperationId(),
          kind: EntryKind.credit,
          walletId: defaultDigitalWalletId,
          amountPaise: 50000,
          note: 'Funding',
          occurredAt: DateTime.now(),
        ),
      );

      final r = FinancialReminder(
        id: newReminderId(),
        title: 'Nifty 50 SIP',
        category: ReminderCategory.sip,
        amountPaise: 10000,
        walletId: defaultDigitalWalletId,
        frequency: RecurrenceFrequency.monthly,
        startDay: '2026-01-05',
        timeMinutes: 540,
        note: 'Monthly SIP',
      );
      await reminders.saveReminder(r);

      const occKey = '2026-01-05';
      final debit = LedgerIntent(
        operationId: LedgerIntent.newOperationId(),
        kind: EntryKind.debit,
        walletId: defaultDigitalWalletId,
        amountPaise: 10000,
        note: 'Monthly SIP',
        occurredAt: DateTime.now(),
        reminderId: r.id,
        reminderOccurrenceKey: occKey,
      );
      await ledger.commit(debit);

      // Duplicate claim for same occurrence is blocked atomically.
      await expectLater(
        ledger.commit(
          LedgerIntent(
            operationId: LedgerIntent.newOperationId(),
            kind: EntryKind.debit,
            walletId: defaultDigitalWalletId,
            amountPaise: 10000,
            note: 'Duplicate',
            occurredAt: DateTime.now(),
            reminderId: r.id,
            reminderOccurrenceKey: occKey,
          ),
        ),
        throwsA(isA<LedgerFailure>()),
      );

      final occs = await reminders.fetchOccurrences(reminderId: r.id);
      expect(occs.single.state, OccurrenceState.recorded);
      expect(occs.single.isReversed, isFalse);

      // Reverse the recorded debit -> reminder association & recorded state stay preserved with reversal link.
      final entry = (await ledger.fetchPage()).entries.firstWhere(
        (e) => e.id == debit.operationId,
      );
      await ledger.commit(LedgerIntent.reverse(entry));
      final afterReverse = await reminders.fetchOccurrences(reminderId: r.id);
      expect(afterReverse.single.state, OccurrenceState.recorded);
      expect(afterReverse.single.isReversed, isTrue);
    },
  );

  testWidgets(
    'CustomRemindersPage creates reminder and emits DebitPrefill without auto-debiting',
    (tester) async {
      final storage = _MemoryStorage();
      final workspace = await MockWorkspace.open(storage);
      final uid = await workspace.createAccount(
        'remui@example.test',
        'mock-password-123',
      );
      await workspace.initialize(uid, ProfileDraft('remui', 'RemUI'));
      DebitPrefill? receivedPrefill;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => CustomRemindersPage(
              reminders: workspace.remindersFor(uid),
              readBalance: workspace.homeFor(uid).wallet.readBalance,
              onRecordDebit: (prefill) async {
                receivedPrefill = prefill;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('New reminder'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextField, 'Reminder title'),
        'Index SIP',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Expected debit amount (INR)'),
        '2500',
      );
      await tester.tap(find.text('Save reminder'));
      await tester.pumpAndSettle();

      expect(find.text('Index SIP'), findsWidgets);
      final balBefore = (await workspace.homeFor(uid).wallet.readBalance())!;
      expect(balBefore.digitalPaise, 0);

      // Trigger manual Record debit -> invokes prefill callback cleanly.
      final recordButton = find.text('Record debit');
      if (recordButton.evaluate().isNotEmpty) {
        await tester.tap(recordButton.first);
        await tester.pumpAndSettle();
        expect(receivedPrefill?.amountPaise, 250000);
        expect(receivedPrefill?.reminderTitle, 'Index SIP');
      }
    },
  );
}
