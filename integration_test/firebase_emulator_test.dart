import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:trackx/app/app_dependencies.dart';
import 'package:trackx/app/app_environment.dart';
import 'package:trackx/app/trackx_app.dart';
import 'package:trackx/core/e2ee/e2ee_key_storage_android.dart';
import 'package:trackx/core/e2ee/e2ee_session.dart';
import 'package:trackx/data/e2ee_migration.dart';
import 'package:trackx/data/firebase_account_setup_repository.dart';
import 'package:trackx/data/firebase_auth_session_repository.dart';
import 'package:trackx/data/firebase_debt_repository.dart';
import 'package:trackx/data/firebase_e2ee_repository.dart';
import 'package:trackx/data/firebase_ledger_repository.dart';
import 'package:trackx/data/firebase_reminder_repository.dart';
import 'package:trackx/data/recoverable_ledger.dart';
import 'package:trackx/features/debts/debts.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/onboarding/account_setup.dart';
import 'package:trackx/features/onboarding/auth_session.dart';
import 'package:trackx/features/reminders/reminders.dart';
import 'package:trackx/features/settings/financial_export.dart';
import 'package:trackx/features/wallets/manage_wallets_page.dart';
import 'package:trackx/features/wallets/wallets.dart';
import 'package:trackx/main.dart' as app;

class _LostResponse implements LedgerRepository {
  _LostResponse(this.delegate);

  final LedgerRepository delegate;

  @override
  Future<void> commit(LedgerIntent intent) async {
    await delegate.commit(intent);
    throw const LedgerFailure('Simulated response loss.', uncertain: true);
  }

  @override
  Future<LedgerPage> fetchPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    int limit = 100,
  }) => delegate.fetchPage(start: start, end: end, after: after, limit: limit);
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // The tests explicitly pump UI transitions while hosted work runs separately.
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.onlyPumps;

  testWidgets('Android creates zero wallets and restores them on sign-in', (
    tester,
  ) async {
    if (const bool.fromEnvironment('TRACKX_AUDIT_SCREENSHOTS')) {
      final frames = <FrameTiming>[];
      final scheduler = SchedulerBinding.instance;
      scheduler.addTimingsCallback(frames.addAll);
      addTearDown(() {
        scheduler.removeTimingsCallback(frames.addAll);
        if (frames.isEmpty) return;
        final ui = frames.map((f) => f.buildDuration.inMicroseconds).toList()
          ..sort();
        final raster =
            frames.map((f) => f.rasterDuration.inMicroseconds).toList()..sort();
        final p95 = (frames.length * .95).ceil() - 1;
        final overBudget = frames
            .where(
              (f) =>
                  f.buildDuration.inMicroseconds > 16667 ||
                  f.rasterDuration.inMicroseconds > 16667,
            )
            .length;
        debugPrint(
          'TRACKX_AUDIT_FRAMES ${frames.length} UI_p95_us=${ui[p95]} raster_p95_us=${raster[p95]} over_60Hz_budget=$overBudget',
        );
      });
    }

    Future<void> capture(String screen) async {
      if (!const bool.fromEnvironment('TRACKX_AUDIT_SCREENSHOTS')) return;
      await tester.pumpAndSettle();
      debugPrint('TRACKX_AUDIT_SCREEN $screen');
      await tester.pump(const Duration(milliseconds: 650));
    }

    void record(String task, Stopwatch timer) {
      if (!const bool.fromEnvironment('TRACKX_AUDIT_SCREENSHOTS')) return;
      debugPrint('TRACKX_AUDIT_TASK $task ${timer.elapsedMilliseconds}');
    }

    app.main();
    await tester.pumpAndSettle();

    final firebase = Firebase.app();
    expect(firebase.options.projectId, 'demo-trackx');
    final auth = FirebaseAuth.instanceFor(app: firebase);
    await auth.signOut();
    var leaveRecoveryFixture = false;
    addTearDown(() async {
      if (!leaveRecoveryFixture) await auth.signOut();
    });
    await tester.pumpAndSettle();
    expect(find.text('Forgot password?'), findsOneWidget);
    expect(find.text('Sample balances'), findsNothing);
    await capture('sign-in');

    final firestore = FirebaseFirestore.instanceFor(app: firebase);
    const usbLoopback = bool.fromEnvironment('TRACKX_EMULATOR_USB');
    expect(
      firestore.settings.host,
      usbLoopback ? '127.0.0.1:8180' : '10.0.2.2:8180',
    );
    await expectLater(
      firestore
          .doc('foundationSmoke/denied')
          .get(const GetOptions(source: Source.server))
          .timeout(const Duration(seconds: 15)),
      throwsA(
        isA<FirebaseException>().having(
          (error) => error.code,
          'code',
          'permission-denied',
        ),
      ),
    );

    final email =
        'trackx-${DateTime.now().microsecondsSinceEpoch}@example.test';
    const password = 'test-fixture-password';
    await tester.tap(find.widgetWithText(TextButton, 'Create account'));
    await tester.pumpAndSettle();

    Future<void> fill(String field, String value) async {
      final input = find.widgetWithText(TextFormField, field);
      await tester.ensureVisible(input);
      await tester.enterText(input, value);
    }

    Future<void> submit(String text) async {
      final button = find.widgetWithText(FilledButton, text);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    Future<void> waitFor(
      Finder target, {
      Matcher count = findsOneWidget,
    }) async {
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      while (target.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      expect(target, count);
    }

    Future<void> tapSetting(String label) async {
      final row = find.text(label);
      await Scrollable.ensureVisible(tester.element(row), alignment: .35);
      await tester.pumpAndSettle();
      await tester.tap(row.hitTestable());
      await tester.pumpAndSettle();
    }

    Future<String> completeE2eeOnboarding() async {
      await waitFor(find.text('Your 256-bit recovery key (14 groups)'));
      final groups = List<String>.filled(14, '');
      final pattern = RegExp(r'^(\d{2})\.\s+([0-9A-Z]{4})$');
      for (final widget in tester.widgetList<Text>(find.byType(Text))) {
        final match = pattern.firstMatch(widget.data ?? '');
        if (match == null) continue;
        final idx = int.parse(match.group(1)!) - 1;
        if (idx >= 0 && idx < 14) {
          groups[idx] = match.group(2)!;
        }
      }
      expect(groups.every((g) => g.length == 4), isTrue);
      final formatted = groups.join('-');
      await submit('I saved my recovery key');
      for (var n = 1; n <= 14; n++) {
        final field = find.widgetWithText(TextFormField, 'Group #$n');
        if (field.evaluate().isNotEmpty) {
          await tester.ensureVisible(field);
          await tester.enterText(field, groups[n - 1]);
        }
      }
      final ack = find.byType(CheckboxListTile);
      await tester.ensureVisible(ack);
      await tester.tap(ack);
      await tester.pumpAndSettle();
      await submit('Activate encryption');
      return formatted;
    }

    Future<void> unlockDeviceIfPrompted(String recoveryKey) async {
      final deadline = DateTime.now().add(const Duration(seconds: 20));
      while (DateTime.now().isBefore(deadline)) {
        if (find.text('Authorize this device').evaluate().isNotEmpty) {
          await fill('256-bit recovery key', recoveryKey);
          await submit('Unlock encrypted data');
          break;
        }
        if (find.textContaining(', Sam').evaluate().isNotEmpty) {
          return;
        }
        await tester.pump(const Duration(milliseconds: 150));
      }
    }

    await capture('registration');
    await fill('Username', 'owner');
    await fill('Nickname', 'Sam');
    await fill('Email', email);
    await fill('Password', password);
    await submit('Create account');
    final recoveryKey = await completeE2eeOnboarding();
    for (var i = 0; i < 3; i++) {
      final skip = find.widgetWithText(TextButton, 'Skip for now');
      if (skip.evaluate().isEmpty) break;
      await tester.tap(skip.first);
      await tester.pumpAndSettle();
    }
    await waitFor(find.textContaining(', Sam'));
    await capture('home-empty');

    final uid = auth.currentUser!.uid;
    final e2eeSession = E2eeSessionController(
      storage: const AndroidDeviceKeyStorage(),
    );
    await e2eeSession.bindAccount('emulator', uid);
    expect(e2eeSession.isUnlocked, isTrue);

    final repository = FirebaseAccountSetupRepository(
      firestore,
      e2ee: e2eeSession,
    );
    await repository.initialize(uid, ProfileDraft('changed', 'Changed'));
    final profile = firestore.collection('users').doc(uid);
    final data =
        (await profile
                .collection('wallets')
                .doc('current')
                .get(const GetOptions(source: Source.server)))
            .data();
    expect(data?['schemaVersion'], 3);
    expect(data?.containsKey('cashPaise'), isFalse);
    expect(data?.containsKey('digitalPaise'), isFalse);
    expect(data?['encryptedPayload'], isA<String>());
    final initialBalance = await repository.homeFor(uid).wallet.readBalance();
    expect(initialBalance?.cashPaise, 0);
    expect(initialBalance?.digitalPaise, 0);
    expect(
      find.text('Add funds with Credit before recording a debit.'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Debit'))
          .onPressed,
      isNull,
    );
    expect(find.byTooltip('Edit Cash balance'), findsOneWidget);
    await tester.tap(find.widgetWithText(NavigationDestination, 'Analytics'));
    await tester.pumpAndSettle();
    for (final period in ['Overview', 'Daily', 'Weekly', 'Monthly', 'Yearly']) {
      expect(find.widgetWithText(ChoiceChip, period), findsOneWidget);
    }
    await waitFor(find.text('Income ₹0.00 · Spend ₹0.00'));
    await capture('analytics-empty');
    await tester.tap(find.widgetWithText(NavigationDestination, 'Logs'));
    await tester.pumpAndSettle();
    await waitFor(find.text('No ledger entries to show yet.'));
    expect(find.text('Search loaded transactions'), findsOneWidget);
    expect(find.text('Filters'), findsOneWidget);
    await capture('logs-empty');
    await tester.ensureVisible(find.text('Go to Home to record'));
    await tester.tap(find.text('Go to Home to record'));
    await tester.pumpAndSettle();
    await waitFor(find.textContaining(', Sam'));

    await auth.signOut();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
    await fill('Email', email);
    await capture('password-reset');
    await submit('Reset password');
    await waitFor(
      find.text(
        'If an account exists for that email, a password reset link has been sent.',
      ),
    );
    await tester.tap(find.text('Back to sign in'));
    await tester.pumpAndSettle();
    await expectLater(
      FirebaseAuthSessionRepository(
        auth,
      ).signIn(email, 'wrong-fixture-password'),
      throwsA(
        isA<OnboardingFailure>().having(
          (error) => error.message,
          'message',
          'Unable to sign in with these credentials.',
        ),
      ),
    );
    expect(auth.currentUser, isNull);
    await fill('Email', email);
    await fill('Password', password);
    await submit('Sign in');
    await unlockDeviceIfPrompted(recoveryKey);
    await waitFor(find.textContaining(', Sam'));
    expect(auth.currentUser?.uid, uid);
    if (find.byTooltip('Show balances').evaluate().isNotEmpty) {
      await tester.tap(find.byTooltip('Show balances'));
      await tester.pumpAndSettle();
    }

    await submit('Credit');
    await capture('credit');
    await fill('Amount', '125.50');
    await tester.tap(
      find.descendant(
        of: find.byType(SegmentedButton<String>),
        matching: find.text('Cash'),
      ),
    );
    await tester.pumpAndSettle();
    final creditTimer = Stopwatch()..start();
    await submit('Save');
    await waitFor(find.text('₹125.50'), count: findsNWidgets(2));
    await waitFor(find.text('Transaction saved.'));
    record('credit-confirmation', creditTimer);

    final ledger = FirebaseLedgerRepository(firestore, uid, e2ee: e2eeSession);
    await submit('Debit');
    await capture('debit');
    await fill('Amount', '25.50');
    await tester.tap(
      find.descendant(
        of: find.byType(SegmentedButton<String>),
        matching: find.text('Cash'),
      ),
    );
    await tester.pumpAndSettle();
    final debitTimer = Stopwatch()..start();
    await submit('Save');
    await waitFor(find.text('₹100.00'), count: findsNWidgets(2));
    record('debit-confirmation', debitTimer);
    final savedDebit = (await ledger.fetchPage()).entries.singleWhere(
      (entry) => entry.kind == EntryKind.debit,
    );
    final debit = LedgerIntent(
      operationId: savedDebit.id,
      kind: EntryKind.debit,
      wallet: WalletKind.cash,
      amountPaise: 2550,
      note: '',
      occurredAt: savedDebit.occurredAt,
    );
    await ledger.commit(debit);
    await ledger.commit(debit);
    final wallet =
        (await profile
                .collection('wallets')
                .doc('current')
                .get(const GetOptions(source: Source.server)))
            .data();
    expect(wallet?['schemaVersion'], 3);
    expect(wallet?.containsKey('cashPaise'), isFalse);
    expect(wallet?['revision'], 2);
    expect(
      (await repository.homeFor(uid).wallet.readBalance())?.cashPaise,
      10000,
    );

    final editCash = find.byTooltip('Edit Cash balance');
    await tester.ensureVisible(editCash);
    await tester.tap(editCash);
    await tester.pumpAndSettle();
    await capture('adjustment');
    await fill('New balance', '115');
    final adjustmentTimer = Stopwatch()..start();
    await submit('Save');
    await waitFor(find.text('₹115.00'), count: findsNWidgets(2));
    record('adjustment-confirmation', adjustmentTimer);
    await submit('Credit');
    await fill('Amount', '1');
    await tester.tap(
      find.descendant(
        of: find.byType(SegmentedButton<String>),
        matching: find.text('Cash'),
      ),
    );
    await tester.pumpAndSettle();
    await submit('Save');
    await waitFor(find.text('₹116.00'), count: findsNWidgets(2));
    await capture('home-populated');
    final after =
        (await profile
                .collection('wallets')
                .doc('current')
                .get(const GetOptions(source: Source.server)))
            .data();
    expect(after?['revision'], 4);
    expect(after?.containsKey('cashPaise'), isFalse);
    expect(
      (await repository.homeFor(uid).wallet.readBalance())?.cashPaise,
      11600,
    );

    await tester.tap(find.widgetWithText(NavigationDestination, 'Analytics'));
    await tester.pumpAndSettle();
    await waitFor(find.text('₹126.50'));
    expect(find.text('₹25.50'), findsWidgets);
    expect(find.textContaining('balance adjustments excluded'), findsOneWidget);
    await capture('analytics-populated');
    await tester.tap(find.widgetWithText(ChoiceChip, 'Monthly'));
    await tester.pumpAndSettle();
    await waitFor(find.text('₹126.50'));
    final amountsByInterval = find.text('Amounts by interval');
    await Scrollable.ensureVisible(
      tester.element(amountsByInterval),
      alignment: .25,
    );
    await tester.pumpAndSettle();
    await tester.tap(amountsByInterval);
    await tester.pumpAndSettle();
    expect(find.textContaining('Credit ₹126.50'), findsWidgets);

    final smallCredit = (await ledger.fetchPage()).entries.singleWhere(
      (entry) => entry.kind == EntryKind.credit && entry.amountPaise == 100,
    );
    await tester.tap(find.widgetWithText(NavigationDestination, 'Logs'));
    await tester.pumpAndSettle();
    final row = find.byKey(ValueKey(smallCredit.id));
    await waitFor(row);
    await capture('logs-populated');
    final search = find.widgetWithText(TextField, 'Search loaded transactions');
    await tester.enterText(search, 'no result fixture');
    await tester.pumpAndSettle();
    expect(find.text('No matching transactions'), findsOneWidget);
    await capture('logs-no-results');
    await tester.enterText(search, '');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    await capture('transaction-details');
    await submit('Edit transaction');
    await capture('transaction-edit');
    await fill('Amount', '2.00');
    await submit('Save');
    await waitFor(find.text('+₹2.00'));
    final edited = (await ledger.fetchPage()).entries.singleWhere(
      (entry) => entry.id == smallCredit.id,
    );
    expect(edited.amountPaise, 200);
    expect(edited.revision, 1);
    await expectLater(
      ledger.commit(
        LedgerIntent(
          operationId: LedgerIntent.newOperationId(),
          kind: EntryKind.credit,
          wallet: WalletKind.cash,
          amountPaise: 500,
          note: '',
          occurredAt: smallCredit.occurredAt,
          entryId: smallCredit.id,
          expectedRevision: smallCredit.revision,
        ),
      ),
      throwsA(isA<LedgerFailure>()),
    );

    await tester.tap(find.widgetWithText(NavigationDestination, 'Settings'));
    await tester.pumpAndSettle();
    await waitFor(find.text('owner'));
    expect(find.text(email), findsOneWidget);
    await capture('settings');
    Future<void> editProfile(String username, String nickname) async {
      final edit = find.text('Edit profile');
      await tester.ensureVisible(edit);
      await tester.tap(edit);
      await tester.pumpAndSettle();
      if (nickname == 'Asha') await capture('profile-edit');
      await fill('Username', username);
      await fill('Nickname', nickname);
      await submit('Save profile');
      await waitFor(find.text('Profile saved.'));
    }

    await editProfile('edited-owner', 'Asha');
    expect((await repository.readProfile(uid)).nickname, 'Asha');
    await tester.tap(find.widgetWithText(NavigationDestination, 'Home'));
    await tester.pumpAndSettle();
    await waitFor(find.textContaining(', Asha'));
    await tester.tap(find.widgetWithText(NavigationDestination, 'Settings'));
    await tester.pumpAndSettle();
    await editProfile('owner', 'Sam');
    final dark = find.widgetWithText(ChoiceChip, 'Dark');
    await Scrollable.ensureVisible(tester.element(dark), alignment: .25);
    await tester.pumpAndSettle();
    await tester.tap(dark.hitTestable());
    await tester.pumpAndSettle();
    expect(Theme.of(tester.element(dark)).brightness, Brightness.dark);
    await capture('settings-dark');
    final light = find.widgetWithText(ChoiceChip, 'Light');
    await Scrollable.ensureVisible(tester.element(light), alignment: .25);
    await tester.pumpAndSettle();
    await tester.tap(light.hitTestable());
    await tester.pumpAndSettle();
    await tapSetting('Clear Cache');
    await submit('Clear temporary data');
    expect(auth.currentUser?.uid, uid);

    await tapSetting('Clear Local Data');
    await capture('confirmation');
    await submit('Clear and sign out');
    await waitFor(find.text('Forgot password?'));
    expect(auth.currentUser, isNull);

    await fill('Email', email);
    await fill('Password', password);
    await submit('Sign in');
    await unlockDeviceIfPrompted(recoveryKey);
    await waitFor(find.textContaining(', Sam'));
    e2eeSession.lock();
    await e2eeSession.bindAccount('emulator', uid);
    expect(auth.currentUser?.uid, uid);
    final retained = (await ledger.fetchPage()).entries.singleWhere(
      (entry) => entry.id == smallCredit.id,
    );
    expect(retained.amountPaise, 200);
    expect(retained.revision, 1);

    final offlineCredit = LedgerIntent(
      operationId: LedgerIntent.newOperationId(),
      kind: EntryKind.credit,
      wallet: WalletKind.digital,
      amountPaise: 375,
      note: '',
      occurredAt: DateTime.now(),
    );
    final receipt = profile
        .collection('operations')
        .doc(offlineCredit.operationId);
    final digitalEntry = profile
        .collection('transactions')
        .doc(offlineCredit.operationId);
    const server = GetOptions(source: Source.server);
    if (const bool.fromEnvironment('TRACKX_AUDIT_KEEP_RECOVERY')) {
      debugPrint('TRACKX_AUDIT_DISCONNECT_NETWORK');
      try {
        await _waitForEmulatorTransport(online: false);
        await expectLater(
          ledger.commit(offlineCredit).timeout(const Duration(seconds: 45)),
          throwsA(
            isA<LedgerFailure>().having(
              (error) => error.uncertain,
              'uncertain',
              isTrue,
            ),
          ),
        );
      } finally {
        debugPrint('TRACKX_AUDIT_RECONNECT_NETWORK');
        await _waitForEmulatorTransport(online: true);
        // The native Firestore channel can still be reconnecting after TCP is up.
        await _waitForFirestoreServer(profile);
      }
    }
    expect((await receipt.get(server)).exists, isFalse);
    expect((await digitalEntry.get(server)).exists, isFalse);

    await ledger.commit(offlineCredit);
    await ledger.commit(offlineCredit);
    final digitalDebit = LedgerIntent(
      operationId: LedgerIntent.newOperationId(),
      kind: EntryKind.debit,
      wallet: WalletKind.digital,
      amountPaise: 125,
      note: '',
      occurredAt: DateTime.now(),
    );
    await ledger.commit(digitalDebit);
    final walletPath = profile.collection('wallets').doc('current');
    final beforeRejectedDebit = (await walletPath.get(server)).data();
    final rejected = LedgerIntent(
      operationId: LedgerIntent.newOperationId(),
      kind: EntryKind.debit,
      wallet: WalletKind.digital,
      amountPaise: 251,
      note: '',
      occurredAt: DateTime.now(),
    );
    await expectLater(ledger.commit(rejected), throwsA(isA<LedgerFailure>()));
    expect((await walletPath.get(server)).data(), beforeRejectedDebit);
    expect(
      (await profile
              .collection('operations')
              .doc(rejected.operationId)
              .get(server))
          .exists,
      isFalse,
    );
    expect(
      (await profile
              .collection('transactions')
              .doc(rejected.operationId)
              .get(server))
          .exists,
      isFalse,
    );

    final ledgerEntries = (await ledger.fetchPage()).entries;
    final totals = {for (final wallet in WalletKind.values) wallet: 0};
    for (final entry in ledgerEntries) {
      for (final wallet in WalletKind.values) {
        totals.update(wallet, (value) => value + entry.contributionTo(wallet));
      }
    }
    final balance = await repository.homeFor(uid).wallet.readBalance();
    expect(balance!.cashPaise, totals[WalletKind.cash]);
    expect(balance.digitalPaise, 250);
    expect(balance.digitalPaise, totals[WalletKind.digital]);
    expect(balance.totalPaise, totals.values.reduce((a, b) => a + b));

    final store = AndroidPendingLedgerStore('demo-trackx', uid);
    final responseLost = LedgerIntent(
      operationId: LedgerIntent.newOperationId(),
      kind: EntryKind.credit,
      wallet: WalletKind.digital,
      amountPaise: 50,
      note: 'Recovery fixture',
      occurredAt: DateTime.now(),
    );
    await expectLater(
      RecoverableLedger(_LostResponse(ledger), store).commit(responseLost),
      throwsA(isA<LedgerFailure>()),
    );
    final savedBalance = (await walletPath.get(server)).data();
    expect(savedBalance?['schemaVersion'], 3);
    expect(savedBalance?.containsKey('digitalPaise'), isFalse);
    expect(
      (await repository.homeFor(uid).wallet.readBalance())?.digitalPaise,
      300,
    );
    expect(
      await const AndroidPendingLedgerStore('demo-trackx', 'other-user').read(),
      isNull,
    );
    expect(await AndroidPendingLedgerStore('demo-other', uid).read(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      TrackXApp(
        initialize: () async => AppDependencies.forEnvironment(
          AppEnvironment.emulator,
          onboarding: (
            sessions: FirebaseAuthSessionRepository(auth),
            accounts: repository,
          ),
          e2ee: e2eeSession,
          e2eeFor: (u) => FirebaseE2eeRepository(
            firestore,
            u,
            scope: 'emulator',
            session: e2eeSession,
          ),
          e2eeMigrationFor: (u) => E2eeMigrationCoordinator(
            firestore,
            u,
            scope: 'emulator',
            session: e2eeSession,
          ),
          ledgerFor: (uid) => RecoverableLedger(
            FirebaseLedgerRepository(firestore, uid, e2ee: e2eeSession),
            AndroidPendingLedgerStore('demo-trackx', uid),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await waitFor(find.text('Check transaction status'));
    await tester.tap(find.widgetWithText(NavigationDestination, 'Settings'));
    await tester.pumpAndSettle();
    expect(
      find.text('Confirm the pending transaction before signing out.'),
      findsOneWidget,
    );
    await tapSetting('Clear Cache');
    await submit('Clear temporary data');
    expect(await store.read(), isNotNull);
    await tester.tap(find.widgetWithText(NavigationDestination, 'Home'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Check transaction status'));
    await tester.pumpAndSettle();
    await submit('Retry');
    await waitFor(find.text('Transaction saved.'));
    expect(await store.read(), isNull);
    expect((await walletPath.get(server)).data(), savedBalance);

    final beforeTransferBal = (await repository
        .homeFor(uid)
        .wallet
        .readBalance())!;
    final cashBefore = beforeTransferBal.cashPaise;
    final digitalBefore = beforeTransferBal.digitalPaise;
    final totalBefore = cashBefore + digitalBefore;

    Future<void> checkTransferred(int cash, int digital) async {
      final current = (await repository.homeFor(uid).wallet.readBalance())!;
      expect(current.cashPaise, cash);
      expect(current.digitalPaise, digital);
      expect(current.totalPaise, totalBefore);
    }

    final transferButton = find.ancestor(
      of: find.text('Transfer'),
      matching: find.byWidgetPredicate(
        (widget) => widget is OutlinedButton && widget.onPressed != null,
      ),
    );
    final logsTab = find
        .widgetWithText(NavigationDestination, 'Logs')
        .hitTestable();
    await waitFor(transferButton);
    await tester.ensureVisible(transferButton);
    await tester.tap(transferButton);
    await tester.pumpAndSettle();
    await waitFor(find.widgetWithText(TextFormField, 'Amount'));
    await fill('Amount', '5.00');
    await fill('Note (optional)', 'Emulator transfer');
    await tester.ensureVisible(find.textContaining('Total stays'));
    expect(find.textContaining('Total stays'), findsOneWidget);
    await submit('Confirm transfer');
    await waitFor(logsTab);
    await waitFor(find.text('Transaction saved.'));
    await checkTransferred(cashBefore - 500, digitalBefore + 500);

    final transfer = (await ledger.fetchPage()).entries.singleWhere(
      (entry) => entry.kind == EntryKind.transfer,
    );
    expect(transfer.walletCategory, WalletKind.cash);
    expect(transfer.destinationCategory, WalletKind.digital);
    final replay = LedgerIntent(
      operationId: transfer.id,
      kind: EntryKind.transfer,
      wallet: transfer.walletCategory,
      destination: transfer.destinationCategory,
      amountPaise: transfer.amountPaise,
      note: transfer.note,
      occurredAt: transfer.occurredAt,
    );
    await ledger.commit(replay);
    await checkTransferred(cashBefore - 500, digitalBefore + 500);

    await tester.tap(logsTab);
    await tester.pumpAndSettle();
    final transferRow = find.byKey(ValueKey(transfer.id));
    await waitFor(transferRow);
    await tester.ensureVisible(transferRow);
    await tester.tap(transferRow);
    await tester.pumpAndSettle();
    expect(find.textContaining('Cash → Digital'), findsWidgets);
    await submit('Edit transaction');
    await fill('Amount', '2.00');
    await submit('Save');
    await waitFor(find.text('Transaction updated.'));
    await checkTransferred(cashBefore - 200, digitalBefore + 200);
    expect(
      (await ledger.fetchPage()).entries
          .singleWhere((entry) => entry.id == transfer.id)
          .revision,
      1,
    );

    final incoming = LedgerIntent(
      operationId: LedgerIntent.newOperationId(),
      kind: EntryKind.transfer,
      wallet: WalletKind.digital,
      destination: WalletKind.cash,
      amountPaise: 200,
      note: 'Reconnect fixture',
      occurredAt: DateTime.now(),
    );
    if (const bool.fromEnvironment('TRACKX_TEST_TRANSFER_INTERRUPTION')) {
      debugPrint('TRACKX_AUDIT_DISCONNECT_NETWORK');
      try {
        await _waitForEmulatorTransport(online: false);
        await expectLater(
          ledger.commit(incoming).timeout(const Duration(seconds: 45)),
          throwsA(
            isA<LedgerFailure>().having(
              (error) => error.uncertain,
              'uncertain',
              isTrue,
            ),
          ),
        );
      } finally {
        debugPrint('TRACKX_AUDIT_RECONNECT_NETWORK');
        await _waitForEmulatorTransport(online: true);
        await _waitForFirestoreServer(profile);
      }
    }
    expect(
      (await profile
              .collection('operations')
              .doc(incoming.operationId)
              .get(server))
          .exists,
      false,
    );
    await checkTransferred(cashBefore - 200, digitalBefore + 200);
    await ledger.commit(incoming);
    await ledger.commit(incoming);
    await checkTransferred(cashBefore, digitalBefore);

    // The latest confirmation targets the exact transaction written by Home.
    await tester.tap(find.widgetWithText(NavigationDestination, 'Home'));
    await tester.pumpAndSettle();
    await waitFor(find.widgetWithText(FilledButton, 'Credit').hitTestable());
    await submit('Credit');
    await fill('Amount', '0.01');
    await fill('Note (optional)', 'Immediate reversal fixture');
    await tester.tap(
      find.descendant(
        of: find.byType(SegmentedButton<String>),
        matching: find.text('Cash'),
      ),
    );
    await tester.pumpAndSettle();
    await submit('Save');
    final undoAction = find
        .widgetWithText(SnackBarAction, 'Undo')
        .hitTestable();
    await waitFor(undoAction);
    await tester.tap(undoAction);
    await tester.pumpAndSettle();
    await waitFor(find.text('Transaction reversed.'));
    await checkTransferred(cashBefore, digitalBefore);
    final credited = (await ledger.fetchPage()).entries.singleWhere(
      (entry) => entry.note == 'Immediate reversal fixture',
    );
    expect(credited.reversedByEntryId, isNotNull);

    final debitFixture = LedgerIntent(
      operationId: LedgerIntent.newOperationId(),
      kind: EntryKind.debit,
      wallet: WalletKind.cash,
      amountPaise: 1,
      note: 'Recovery reversal fixture',
      occurredAt: DateTime.now(),
    );
    await ledger.commit(debitFixture);
    final debitEntry = (await ledger.fetchPage()).entries.singleWhere(
      (entry) => entry.id == debitFixture.operationId,
    );
    final reversal = LedgerIntent.reverse(debitEntry);
    await expectLater(
      RecoverableLedger(_LostResponse(ledger), store).commit(reversal),
      throwsA(
        isA<LedgerFailure>().having(
          (error) => error.uncertain,
          'uncertain',
          isTrue,
        ),
      ),
    );
    await checkTransferred(cashBefore, digitalBefore);
    final restoredLedger = RecoverableLedger(ledger, store);
    final pendingReversal = (await restoredLedger.loadPending())!;
    expect(pendingReversal.toRecoveryJson(), reversal.toRecoveryJson());
    await restoredLedger.commit(pendingReversal);
    expect(await store.read(), isNull);
    await checkTransferred(cashBefore, digitalBefore);
    expect(
      (await ledger.fetchPage()).entries.where(
        (entry) => entry.reversesEntryId == debitEntry.id,
      ),
      hasLength(1),
    );

    final source = ledger.exportFor(
      () => auth.currentUser?.uid == uid,
      environment: 'emulator',
    );
    final backup = inspectBackup(
      await source.backup('integration'),
      source.identity,
    );
    final authoritative = await source.readState();
    expect(backup.cashPaise, authoritative.cashPaise);
    expect(backup.digitalPaise, authoritative.digitalPaise);
    expect(backup.receipts, authoritative.revision);
    expect(backup.transactions, greaterThan(0));

    if (const bool.fromEnvironment('TRACKX_TEST_REVERSAL_RESTART')) {
      await tester.tap(find.widgetWithText(NavigationDestination, 'Settings'));
      await tester.pumpAndSettle();
      final original = LedgerIntent(
        operationId: LedgerIntent.newOperationId(),
        kind: EntryKind.credit,
        wallet: WalletKind.digital,
        amountPaise: 50,
        note: 'Process reversal fixture',
        occurredAt: DateTime.now(),
      );
      await ledger.commit(original);
      final entry = (await ledger.fetchPage()).entries.singleWhere(
        (entry) => entry.id == original.operationId,
      );
      final undo = LedgerIntent.reverse(entry);
      await expectLater(
        RecoverableLedger(_LostResponse(ledger), store).commit(undo),
        throwsA(
          isA<LedgerFailure>().having(
            (error) => error.uncertain,
            'uncertain',
            isTrue,
          ),
        ),
      );
      await checkTransferred(cashBefore, digitalBefore);
      expect(await store.read(), contains(undo.operationId));
      leaveRecoveryFixture = true;
    } else if (const bool.fromEnvironment('TRACKX_AUDIT_KEEP_RECOVERY')) {
      final processFixture = LedgerIntent(
        operationId: LedgerIntent.newOperationId(),
        kind: EntryKind.credit,
        wallet: WalletKind.digital,
        amountPaise: 50,
        note: 'Process restart fixture',
        occurredAt: DateTime.now(),
      );
      await expectLater(
        RecoverableLedger(_LostResponse(ledger), store).commit(processFixture),
        throwsA(isA<LedgerFailure>()),
      );
      expect(
        (await repository.homeFor(uid).wallet.readBalance())?.digitalPaise,
        350,
      );
      leaveRecoveryFixture = true;
    }
  });

  testWidgets(
    'newly registered Firebase account supports lazy v1->v2 migration, 5 wallets, rename, archive/restore, debts, reminders, and export',
    (tester) async {
      final auth = FirebaseAuth.instance;
      final firestore = FirebaseFirestore.instance;
      final sessions = FirebaseAuthSessionRepository(auth);
      final accounts = FirebaseAccountSetupRepository(firestore);
      final email =
          'mw-emu-${DateTime.now().microsecondsSinceEpoch}@example.test';
      const password = 'EmuMulti@1234';

      final uid = await sessions.createAccount(email, password);
      await accounts.initialize(uid, ProfileDraft('mw_emu', 'EmuUser'));

      final ledger = FirebaseLedgerRepository(firestore, uid);
      final reminders = FirebaseReminderRepository(firestore, uid);
      final debts = FirebaseDebtRepository(firestore, uid);
      final home = accounts.homeFor(uid);

      try {
        // Newly registered account starts at schemaVersion 1.
        final initial = await home.wallet.readBalance();
        expect(initial?.schemaVersion, 1);
        expect(initial?.digitalWallets.length, 1);

        // Open ManageWalletsPage UI directly and verify it loads cleanly without permission-denied.
        await tester.pumpWidget(
          MaterialApp(
            home: ManageWalletsPage(
              readBalance: home.wallet.readBalance,
              ledger: ledger,
              walletManager: ledger,
              reminders: reminders,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Manage wallets'), findsOneWidget);
        expect(
          find.textContaining('Firestore denied this request'),
          findsNothing,
        );

        // Add 2nd wallet with zero balance (triggers lazy v1->v2 migration).
        final w2 = newDigitalWalletId();
        await ledger.addDigitalWallet(
          operationId: LedgerIntent.newOperationId(),
          walletId: w2,
          name: 'HDFC Bank',
          openingBalancePaise: 0,
        );

        // Add 3rd wallet with nonzero opening balance (₹250.00).
        final w3 = newDigitalWalletId();
        await ledger.addDigitalWallet(
          operationId: LedgerIntent.newOperationId(),
          walletId: w3,
          name: 'Canara Bank',
          openingBalancePaise: 25000,
          icon: WalletIcon.upi,
          color: WalletColor.teal,
        );

        // Rename w3 and verify balance is preserved.
        await ledger.updateDigitalWallet(
          operationId: LedgerIntent.newOperationId(),
          walletId: w3,
          name: 'Canara UPI',
          icon: WalletIcon.upi,
          color: WalletColor.emerald,
        );

        // Digital-to-Digital transfer: Canara UPI -> HDFC Bank (₹100.00).
        await ledger.commit(
          LedgerIntent(
            operationId: LedgerIntent.newOperationId(),
            kind: EntryKind.transfer,
            walletId: w3,
            destinationId: w2,
            amountPaise: 10000,
            note: 'Move funds',
            occurredAt: DateTime.now(),
          ),
        );

        // Archive zero-balance wallet (default 'digital'), then restore it.
        await ledger.archiveDigitalWallet(
          operationId: LedgerIntent.newOperationId(),
          walletId: defaultDigitalWalletId,
        );
        var bal = await home.wallet.readBalance();
        expect(bal?.archivedWallets.length, 1);
        await ledger.restoreDigitalWallet(
          operationId: LedgerIntent.newOperationId(),
          walletId: defaultDigitalWalletId,
        );

        // Add 4th and 5th wallets, then ensure 6th is rejected.
        for (final name in ['SBI', 'Axis Bank']) {
          await ledger.addDigitalWallet(
            operationId: LedgerIntent.newOperationId(),
            walletId: newDigitalWalletId(),
            name: name,
          );
        }
        await expectLater(
          ledger.addDigitalWallet(
            operationId: LedgerIntent.newOperationId(),
            walletId: newDigitalWalletId(),
            name: 'Sixth Bank',
          ),
          throwsA(isA<LedgerFailure>()),
        );

        // Create Custom & SIP Reminder linked to w2.
        await reminders.saveReminder(
          FinancialReminder(
            id: newReminderId(),
            title: 'Monthly SIP',
            category: ReminderCategory.sip,
            amountPaise: 2000,
            walletId: w2,
            frequency: RecurrenceFrequency.monthly,
            interval: 1,
            startDay: '2026-12-05',
            timeMinutes: 540,
          ),
        );
        expect((await reminders.fetchReminders()).length, 1);

        // Create Debt from w3 (₹50.00) and record partial repayment into w2 (₹20.00).
        final debtId = newDebtId();
        await debts.createDebt(
          operationId: LedgerIntent.newOperationId(),
          debtId: debtId,
          borrowerName: 'Kiran',
          amountPaise: 5000,
          sourceWalletId: w3,
          lentAt: DateTime.now(),
        );
        await debts.recordRepayment(
          operationId: LedgerIntent.newOperationId(),
          debtId: debtId,
          amountPaise: 2000,
          receivingWalletId: w2,
          occurredAt: DateTime.now(),
        );
        final fetchedDebts = await debts.fetchDebts();
        expect(fetchedDebts.single.outstandingPaise, 3000);
        expect(
          (await debts.fetchRepayments(debtId: debtId)).single.amountPaise,
          2000,
        );

        // Sign out and sign back in -> balances & 5 wallets persist cleanly.
        await sessions.signOut();
        await sessions.signIn(email, password);
        bal = await accounts.homeFor(uid).wallet.readBalance();
        expect(bal?.schemaVersion, 2);
        expect(bal?.activeDigitalIds.length, 5);
        expect(bal?.digitalPaise, 22000); // 25000 - 5000 + 2000

        // Export & encrypted backup verify cleanly.
        final exporter = ledger.exportFor(
          () => auth.currentUser?.uid == uid,
          environment: 'emulator',
          reminders: reminders,
        );
        final backupBytes = await exporter.backup('emu-passphrase');
        final inspected = inspectBackup(backupBytes, exporter.identity);
        expect(inspected.digitalPaise, 22000);
      } finally {
        await auth.currentUser?.delete();
      }
    },
  );
}

Future<void> _waitForEmulatorTransport({required bool online}) async {
  final deadline = DateTime.now().add(const Duration(seconds: 25));
  do {
    var connected = false;
    try {
      final socket = await Socket.connect(
        const bool.fromEnvironment('TRACKX_EMULATOR_USB')
            ? '127.0.0.1'
            : '10.0.2.2',
        8180,
        timeout: const Duration(milliseconds: 750),
      );
      socket.destroy();
      connected = true;
    } on SocketException {
      // The host harness toggles the disposable emulator's connectivity.
    }
    if (connected == online) return;
    await Future<void>.delayed(const Duration(milliseconds: 250));
  } while (DateTime.now().isBefore(deadline));
  throw StateError('The Android transport did not reach the expected state.');
}

Future<void> _waitForFirestoreServer(
  DocumentReference<Map<String, dynamic>> reference,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 25));
  while (true) {
    try {
      await reference.get(const GetOptions(source: Source.server));
      return;
    } on FirebaseException catch (error) {
      if (error.code != 'unavailable' || DateTime.now().isAfter(deadline)) {
        rethrow;
      }
      await Future<void>.delayed(const Duration(milliseconds: 350));
    }
  }
}
