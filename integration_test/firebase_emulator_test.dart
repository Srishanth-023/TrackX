import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:trackx/data/firebase_account_setup_repository.dart';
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

    Future<void> waitFor(Finder target) async {
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      while (target.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      expect(target, findsOneWidget);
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
  });
}
