import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:trackx/app/app_dependencies.dart';
import 'package:trackx/app/app_environment.dart';
import 'package:trackx/app/trackx_app.dart';
import 'package:trackx/data/firebase_account_setup_repository.dart';
import 'package:trackx/data/firebase_auth_session_repository.dart';
import 'package:trackx/data/firebase_ledger_repository.dart';
import 'package:trackx/data/recoverable_ledger.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/onboarding/account_setup.dart';
import 'package:trackx/features/onboarding/auth_session.dart';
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
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Android creates zero wallets and restores them on sign-in', (
    tester,
  ) async {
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

    await fill('Username', 'owner');
    await fill('Nickname', 'Sam');
    await fill('Email', email);
    await fill('Password', password);
    await submit('Create account');
    await waitFor(find.text('Hi, Sam'));

    final uid = auth.currentUser!.uid;
    final repository = FirebaseAccountSetupRepository(firestore);
    await repository.initialize(uid, ProfileDraft('changed', 'Changed'));
    final profile = firestore.collection('users').doc(uid);
    final data =
        (await profile
                .collection('wallets')
                .doc('current')
                .get(const GetOptions(source: Source.server)))
            .data();
    expect(data?['cashPaise'], 0);
    expect(data?['digitalPaise'], 0);

    await auth.signOut();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
    await fill('Email', email);
    await submit('Reset password');
    await waitFor(
      find.text('If an account exists, look for a password reset email.'),
    );
    await tester.tap(find.text('Back to sign in'));
    await tester.pumpAndSettle();
    await expectLater(
      FirebaseAuthSessionRepository(auth)
          .signIn(email, 'wrong-fixture-password'),
      throwsA(
        isA<OnboardingFailure>().having(
          (error) => error.message,
          'message',
          'Check your email and password and try again.',
        ),
      ),
    );
    expect(auth.currentUser, isNull);
    await fill('Email', email);
    await fill('Password', password);
    await submit('Sign in');
    await waitFor(find.text('Hi, Sam'));
    expect(auth.currentUser?.uid, uid);

    await submit('Credit');
    await fill('Amount', '125.50');
    await submit('Save');
    await waitFor(find.text('₹125.50'), count: findsNWidgets(2));

    final ledger = FirebaseLedgerRepository(firestore, uid);
    final debit = LedgerIntent(
      operationId: LedgerIntent.newOperationId(),
      kind: EntryKind.debit,
      wallet: WalletKind.cash,
      amountPaise: 2550,
      note: '',
      occurredAt: DateTime.now(),
    );
    await ledger.commit(debit);
    await ledger.commit(debit);
    final wallet =
        (await profile
                .collection('wallets')
                .doc('current')
                .get(const GetOptions(source: Source.server)))
            .data();
    expect(wallet?['cashPaise'], 10000);
    expect(wallet?['revision'], 2);

    await Future.wait([
      ledger.commit(
        LedgerIntent(
          operationId: LedgerIntent.newOperationId(),
          kind: EntryKind.adjustment,
          wallet: WalletKind.cash,
          amountPaise: 11500,
          note: '',
          occurredAt: DateTime.now(),
        ),
      ),
      ledger.commit(
        LedgerIntent(
          operationId: LedgerIntent.newOperationId(),
          kind: EntryKind.credit,
          wallet: WalletKind.cash,
          amountPaise: 100,
          note: '',
          occurredAt: DateTime.now(),
        ),
      ),
    ]);
    final after =
        (await profile
                .collection('wallets')
                .doc('current')
                .get(const GetOptions(source: Source.server)))
            .data();
    expect(after?['revision'], 4);
    expect(after?['cashPaise'], anyOf(11500, 11600));

    await tester.tap(find.widgetWithText(NavigationDestination, 'Analytics'));
    await tester.pumpAndSettle();
    await waitFor(find.textContaining('Credits  ₹126.50'));
    expect(find.textContaining('Debits  ₹25.50'), findsOneWidget);
    expect(find.textContaining('balance adjustments excluded'), findsOneWidget);

    final smallCredit = (await ledger.fetchPage()).entries.singleWhere(
      (entry) => entry.kind == EntryKind.credit && entry.amountPaise == 100,
    );
    await tester.tap(find.widgetWithText(NavigationDestination, 'Logs'));
    await tester.pumpAndSettle();
    final row = find.byKey(ValueKey(smallCredit.id));
    await waitFor(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    await submit('Edit transaction');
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
    final clearCache = find.text('Clear Cache');
    await tester.ensureVisible(clearCache);
    await tester.tap(clearCache);
    await tester.pumpAndSettle();
    expect(auth.currentUser?.uid, uid);

    final clearData = find.text('Clear Data');
    await tester.ensureVisible(clearData);
    await tester.tap(clearData);
    await tester.pumpAndSettle();
    await submit('Clear and sign out');
    await waitFor(find.text('Forgot password?'));
    expect(auth.currentUser, isNull);

    await fill('Email', email);
    await fill('Password', password);
    await submit('Sign in');
    await waitFor(find.text('Hi, Sam'));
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
      final contribution = switch (entry.kind) {
        EntryKind.credit => entry.amountPaise,
        EntryKind.debit => -entry.amountPaise,
        EntryKind.adjustment => entry.adjustmentDirection * entry.amountPaise,
      };
      totals.update(entry.wallet, (value) => value + contribution);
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
    expect(savedBalance?['digitalPaise'], 300);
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
          ledgerFor: (uid) => RecoverableLedger(
            FirebaseLedgerRepository(firestore, uid),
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
    await tester.ensureVisible(find.text('Clear Cache'));
    await tester.tap(find.text('Clear Cache'));
    await tester.pumpAndSettle();
    expect(await store.read(), isNotNull);
    await tester.tap(find.widgetWithText(NavigationDestination, 'Home'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Check transaction status'));
    await tester.pumpAndSettle();
    await submit('Retry');
    await waitFor(find.text('Transaction saved.'));
    expect(await store.read(), isNull);
    expect((await walletPath.get(server)).data(), savedBalance);

    if (const bool.fromEnvironment('TRACKX_AUDIT_KEEP_RECOVERY')) {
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
      expect((await walletPath.get(server)).data()?['digitalPaise'], 350);
      leaveRecoveryFixture = true;
    }
  });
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
