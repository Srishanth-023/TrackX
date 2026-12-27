import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/app/app_dependencies.dart';
import 'package:trackx/app/app_environment.dart';
import 'package:trackx/app/trackx_app.dart';
import 'package:trackx/app/trackx_theme.dart';
import 'package:trackx/data/mock_workspace.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/settings/account_deletion.dart';
import 'package:trackx/features/settings/delete_account_page.dart';
import 'package:trackx/features/onboarding/account_setup.dart';
import 'package:trackx/features/security/app_security.dart';
import 'package:trackx/features/settings/notification_settings.dart';
import 'package:trackx/features/tutorial/tutorial_models.dart';
import 'package:trackx/features/tutorial/tutorial_storage.dart';
import 'package:trackx/features/wallets/wallets.dart';

class _MemMockStorage implements MockStorage {
  String? _payload;

  @override
  Future<String?> read() async => _payload;

  @override
  Future<void> write(String payload) async => _payload = payload;

  @override
  Future<String> digest(String password, String salt) async =>
      base64Encode(utf8.encode('$salt:$password'));
}

void main() {
  testWidgets(
    '5-step AccountDeletionPage validates guards, erases cloud & local state, and blocks deleted sign-in',
    (tester) async {
      tester.view.physicalSize = const Size(500, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final notificationMethods = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(AccountNotifications.channel, (
        call,
      ) async {
        notificationMethods.add(call.method);
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          AccountNotifications.channel,
          null,
        ),
      );

      final workspace = await MockWorkspace.open(_MemMockStorage());
      final uid = await workspace.createAccount(
        'delete-me@example.test',
        'Pass@1234',
      );
      await workspace.initialize(uid, ProfileDraft('deluser', 'Riya'));
      await workspace
          .ledgerFor(uid)
          .commit(
            LedgerIntent(
              operationId: LedgerIntent.newOperationId(),
              kind: EntryKind.credit,
              walletId: cashWalletId,
              amountPaise: 50000,
              note: 'Salary',
              occurredAt: DateTime.now(),
            ),
          );

      final securityRepo = InMemoryAppSecurityRepository(
        biometricSupported: false,
        biometricEnrolled: false,
      );
      final security = AppSecurityController(repository: securityRepo);
      await security.bindAccount('mock', uid);
      await security.setupPinAndUnlock('147258');

      var localCleanupCalled = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: trackxTheme(Brightness.light),
          home: DeleteAccountPage(
            email: 'delete-me@example.test',
            sessions: workspace,
            deletionRepository: workspace.accountDeletionFor(uid),
            security: security,
            localCleanup: LocalAccountCleanup(
              clearSecurity: () async {
                localCleanupCalled = true;
                await securityRepo.clearScope('mock', uid);
              },
              clearNotificationsAndReminders: () async {},
              clearPendingLedger: () async {},
              clearRecoveryState: () async {},
              clearTutorialProgress: () async {},
              setLocalDeletionPending: (_) async {},
              isLocalDeletionPending: () async => false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Step 1: Consequences
      expect(find.text('Step 1 of 5'), findsOneWidget);
            await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      // Step 2: Optional backup
      expect(find.text('Step 2 of 5'), findsOneWidget);
      await tester.ensureVisible(
        find.text('Continue without creating a backup'),
      );
      await tester.tap(find.text('Continue without creating a backup'));
      await tester.pumpAndSettle();

      // Step 3: App security PIN verification
      expect(find.text('Step 3 of 5'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, '147258');
      await tester.tap(find.text('Verify PIN & continue'));
      await tester.pumpAndSettle();
      // Step 4: Firebase password reauthentication
      expect(find.text('Step 4 of 5'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, 'WrongPass@1');
      await tester.tap(find.text('Verify & continue'));
      await tester.pumpAndSettle();
      expect(
        find.text('The mock password you entered is incorrect.'),
        findsOneWidget,
      );

      await tester.enterText(find.byType(TextField).first, 'Pass@1234');
      await tester.tap(find.text('Verify & continue'));
      await tester.pumpAndSettle();

      // Step 5: Final explicit confirmation requires DELETE
      expect(find.text('Step 5 of 5'), findsOneWidget);
      final deleteButton = find.widgetWithText(
        FilledButton,
        'Permanently delete account',
      );
      expect(tester.widget<FilledButton>(deleteButton).onPressed, isNull);

      await tester.enterText(find.byType(TextField).first, 'delete');
      await tester.pump();
      expect(tester.widget<FilledButton>(deleteButton).onPressed, isNull);

      await tester.enterText(find.byType(TextField).first, 'DELETE');
      await tester.pump();
      expect(tester.widget<FilledButton>(deleteButton).onPressed, isNotNull);

      await tester.tap(deleteButton);
      await tester.pumpAndSettle();

      expect(localCleanupCalled, isTrue);
      expect(
        securityRepo.debugRawStoredRecord('mock', uid),
        isNot(contains('"appLockEnabled":true')),
      );
      expect(
        () => workspace.signIn('delete-me@example.test', 'Pass@1234'),
        throwsA(anything),
      );
    },
  );

  testWidgets(
    'SessionGate blocks Home and shows resume screen when account deletion is pending',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final notificationMethods = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(AccountNotifications.channel, (
        call,
      ) async {
        notificationMethods.add(call.method);
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          AccountNotifications.channel,
          null,
        ),
      );

      final workspace = await MockWorkspace.open(_MemMockStorage());
      final uid = await workspace.createAccount(
        'interrupted@example.test',
        'Pass@1234',
      );
      await workspace.initialize(uid, ProfileDraft('interrupted', 'Dev'));
      await workspace.accountDeletionFor(uid).activateDeletionLock();

      final tutorialStorage = InMemoryTutorialStorage();
      await tutorialStorage.write(
        'mock',
        uid,
        const TutorialProgress(completed: true),
      );

      await tester.pumpWidget(
        TrackXApp(
          waitForLaunchHandoff: () async {},
          tutorialStorage: tutorialStorage,
          deletionCheckpoints: InMemoryDeletionCheckpointStore(),
          initialize: () async => AppDependencies.forEnvironment(
            AppEnvironment.mock,
            onboarding: (sessions: workspace, accounts: workspace),
            ledgerFor: workspace.ledgerFor,
            walletManagerFor: workspace.walletManagerFor,
            remindersFor: workspace.remindersFor,
            debtsFor: workspace.debtsFor,
            exportFor: workspace.exportFor,
            accountDeletionFor: workspace.accountDeletionFor,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Resume account deletion'), findsOneWidget);
      expect(
        find.text('Verify your account password to finish deletion'),
        findsOneWidget,
      );
      expect(find.text('Total available'), findsNothing);

      // Completing resume deletion transitions cleanly to AuthLanding.
      await tester.enterText(find.byType(TextField).first, 'Pass@1234');
      await tester.tap(find.text('Verify & resume deletion'));
      await tester.pumpAndSettle();

      expect(find.text('Welcome back.'), findsOneWidget);
      expect(notificationMethods, contains('eraseAccount'));
    },
  );
}
