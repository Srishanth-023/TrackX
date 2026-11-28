import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:trackx/data/firebase_account_setup_repository.dart';
import 'package:trackx/data/firebase_ledger_repository.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/onboarding/account_setup.dart';
import 'package:trackx/main.dart' as app;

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
    addTearDown(auth.signOut);
    await tester.pumpAndSettle();
    expect(find.text('Forgot password?'), findsOneWidget);
    expect(find.text('Sample balances'), findsNothing);

    final firestore = FirebaseFirestore.instanceFor(app: firebase);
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
    await waitFor(find.text('₹2.00'));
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
  });
}
