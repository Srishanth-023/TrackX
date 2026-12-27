import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/app/app_dependencies.dart';
import 'package:trackx/app/app_environment.dart';
import 'package:trackx/app/trackx_app.dart';
import 'package:trackx/app/trackx_theme.dart';
import 'package:trackx/data/mock_faults.dart';
import 'package:trackx/data/mock_workspace.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/onboarding/account_setup.dart';
import 'package:trackx/features/security/app_security.dart';
import 'package:trackx/features/security/lock_screen.dart';
import 'package:trackx/features/security/security_setup_page.dart';
import 'package:trackx/features/settings/app_security_section.dart';

class _MemStorage implements MockStorage {
  String? raw;

  @override
  Future<String> digest(String password, String salt) async =>
      '$salt:$password';

  @override
  Future<String?> read() async => raw;

  @override
  Future<void> write(String payload) async {
    raw = payload;
  }
}

class _SpyBiometricRepo extends InMemoryAppSecurityRepository {
  int biometricCalls = 0;

  @override
  Future<BiometricPromptOutcome> authenticateBiometrics(
    String scope,
    String uid, {
    required bool enabling,
    required String title,
    required String subtitle,
  }) {
    if (!enabling) biometricCalls += 1;
    return super.authenticateBiometrics(
      scope,
      uid,
      enabling: enabling,
      title: title,
      subtitle: subtitle,
    );
  }
}

void main() {
  Future<void> enterDigits(WidgetTester tester, String digits) async {
    for (var i = 0; i < digits.length; i++) {
      await tester.tap(find.bySemanticsLabel('Digit ${digits[i]}').last);
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  test(
    'repository stores salted non-plaintext verifier, isolates accounts/streams, and enforces progressive cooldown across restarts',
    () async {
      var now = DateTime(2026, 12, 7, 10, 0, 0);
      final repo = InMemoryAppSecurityRepository(clock: () => now);

      await repo.setupPin('mock', 'uid-a', '135790');
      await repo.setupPin('mock', 'uid-b', '135790');
      await repo.setupPin('production', 'uid-a', '246801');

      final rawA = repo.debugRawStoredRecord('mock', 'uid-a')!;
      final rawB = repo.debugRawStoredRecord('mock', 'uid-b')!;
      expect(rawA, isNot(contains('135790')));
      expect(rawA, isNot(equals(rawB)));
      expect(
        (await repo.verifyPin('mock', 'uid-a', '135790')).verified,
        isTrue,
      );
      expect(
        (await repo.verifyPin('production', 'uid-a', '135790')).verified,
        isFalse,
      );
      expect(
        (await repo.verifyPin('production', 'uid-a', '246801')).verified,
        isTrue,
      );

      // Failed-attempt progressive cooldown: 5->30s, 6->60s, 7->300s, 8->900s.
      for (var attempt = 1; attempt <= 4; attempt++) {
        final r = await repo.verifyPin('mock', 'uid-a', '000000');
        expect(r.verified, isFalse);
        expect(r.failedAttempts, attempt);
        expect(r.lockoutRemainingSeconds, 0);
      }

      final fifth = await repo.verifyPin('mock', 'uid-a', '000000');
      expect(fifth.failedAttempts, 5);
      expect(fifth.lockoutRemainingSeconds, 30);

      // Even the correct PIN is blocked while cooldown is active (simulating app restart).
      final restartedController = AppSecurityController(
        repository: repo,
        clock: () => now,
      );
      await restartedController.bindAccount('mock', 'uid-a');
      expect(restartedController.isLocked, isTrue);
      expect(restartedController.state.lockoutRemainingSeconds, 30);

      final blockedAttempt = await restartedController.unlockWithPin('135790');
      expect(blockedAttempt.verified, isFalse);
      expect(blockedAttempt.lockoutRemainingSeconds, 30);
      expect(restartedController.isLocked, isTrue);

      // Advance clock 31 seconds -> cooldown clears and valid PIN succeeds.
      now = now.add(const Duration(seconds: 31));
      final recovered = await restartedController.unlockWithPin('135790');
      expect(recovered.verified, isTrue);
      expect(restartedController.isLocked, isFalse);
    },
  );

  testWidgets(
    'first-time security setup allows skipping once without re-prompting, and hides biometrics when unsupported',
    (tester) async {
      final storage = _MemStorage();
      final workspace = await MockWorkspace.open(storage);
      final uid = await workspace.createAccount(
        'skip@example.test',
        'Pass@1234',
      );
      await workspace.initialize(uid, ProfileDraft('skipuser', 'Skip'));
      await workspace.signIn('skip@example.test', 'Pass@1234');

      final secRepo = InMemoryAppSecurityRepository(
        biometricSupported: false,
        biometricEnrolled: false,
      );

      Widget buildApp() => TrackXApp(
        securityRepository: secRepo,
        initialize: () async => AppDependencies.forEnvironment(
          AppEnvironment.mock,
          onboarding: (sessions: workspace, accounts: workspace),
          ledgerFor: workspace.ledgerFor,
        ),
      );

      await tester.pumpWidget(buildApp());
      await tester.pumpAndSettle();

      expect(find.text('Secure your finances'), findsOneWidget);
      expect(
        find.text(
          'Add an extra layer of protection to keep your financial information private.',
        ),
        findsOneWidget,
      );
      expect(find.text('Set up PIN'), findsOneWidget);
      expect(find.text('Enable biometrics'), findsNothing);
      expect(find.text('Skip for now'), findsOneWidget);

      await tester.tap(find.text('Skip for now'));
      await tester.pumpAndSettle();
      expect(find.text('Total available'), findsOneWidget);

      // Re-opening after sign-out & sign-in must NOT re-prompt skipped user.
      await workspace.signOut();
      await tester.pumpAndSettle();
      await workspace.signIn('skip@example.test', 'Pass@1234');
      await tester.pumpAndSettle();
      expect(find.text('Secure your finances'), findsNothing);
      expect(find.text('Total available'), findsOneWidget);
    },
  );

  testWidgets(
    'PIN setup, cold-start lock without flashing financial info, Back bypass block, auto-lock form preservation, and biometric enrollment invalidation',
    (tester) async {
      var now = DateTime(2026, 12, 7, 12, 0, 0);
      final storage = _MemStorage();
      final workspace = await MockWorkspace.open(storage);
      final uid = await workspace.createAccount(
        'pin@example.test',
        'Pass@1234',
      );
      await workspace.initialize(uid, ProfileDraft('pinuser', 'Rohan'));
      await workspace.signIn('pin@example.test', 'Pass@1234');
      await workspace
          .ledgerFor(uid)
          .commit(
            LedgerIntent(
              operationId: LedgerIntent.newOperationId(),
              kind: EntryKind.credit,
              wallet: WalletKind.cash,
              amountPaise: 250000,
              occurredAt: now,
              note: 'Salary',
            ),
          );

      final secRepo = InMemoryAppSecurityRepository(
        clock: () => now,
        biometricSupported: true,
        biometricEnrolled: true,
      );

      Widget buildApp() => TrackXApp(
        securityRepository: secRepo,
        securityClock: () => now,
        initialize: () async => AppDependencies.forEnvironment(
          AppEnvironment.mock,
          onboarding: (sessions: workspace, accounts: workspace),
          ledgerFor: workspace.ledgerFor,
        ),
      );

      await tester.pumpWidget(buildApp());
      await tester.pumpAndSettle();

      // Enable biometrics from first-time setup -> requires creating fallback 6-digit PIN first.
      await tester.tap(find.text('Enable biometrics'));
      await tester.pumpAndSettle();
      expect(find.text('Create fallback PIN'), findsOneWidget);
      await enterDigits(tester, '112233');
      // Mismatch test first.
      await enterDigits(tester, '999999');
      expect(find.textContaining('PINs didn’t match'), findsOneWidget);
      await enterDigits(tester, '112233');
      await enterDigits(tester, '112233');

      expect(find.text('Total available'), findsOneWidget);
      final s = await secRepo.status('mock', uid);
      expect(s.appLockEnabled, isTrue);
      expect(s.biometricsEnabled, isTrue);
      expect(secRepo.lastWindowPrivacySecured, isTrue);

      // Simulate cold start -> assert financial balances are NEVER visible on any startup frame before unlock.
      secRepo.nextBiometricOutcome = BiometricPromptOutcome.cancelled;
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(buildApp());
      for (var tick = 0; tick < 12; tick++) {
        await tester.pump(const Duration(milliseconds: 120));
        expect(find.text('Total available'), findsNothing);
        expect(find.text('₹2,500.00'), findsNothing);
      }
      await tester.pumpAndSettle();
      expect(find.text('Unlock TrackX'), findsOneWidget);
      expect(find.text('Total available'), findsNothing);

      // System Back must NOT bypass the lock screen.
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('Unlock TrackX'), findsOneWidget);

      // Biometric enrollment invalidation falls back cleanly to PIN.
      secRepo.simulateBiometricEnrollmentChange('mock', uid);
      await enterDigits(tester, '112233');
      expect(find.text('Total available'), findsOneWidget);
      await tester.tap(find.byTooltip('Show balances'));
      await tester.pumpAndSettle();
      expect(find.text('₹2,500.00'), findsWidgets);

      // Open Debit sheet and enter an amount to verify unsaved form preservation across auto-lock.
      await tester.tap(find.text('Debit'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Note (optional)'),
        'Groceries draft',
      );
      await tester.pump();

      // Background for 20s (< 1m default) -> must remain unlocked.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      now = now.add(const Duration(seconds: 20));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Unlock TrackX'), findsNothing);
      expect(find.text('Groceries draft'), findsOneWidget);

      // Background for 65s (>= 1m default) -> locks AND preserves Debit sheet underneath!
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      now = now.add(const Duration(seconds: 65));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Unlock TrackX'), findsOneWidget);
      expect(find.text('Groceries draft').hitTestable(), findsNothing);

      await enterDigits(tester, '112233');
      expect(find.text('Unlock TrackX'), findsNothing);
      expect(find.text('Groceries draft'), findsOneWidget);
    },
  );

  testWidgets(
    'Settings App security changes require existing auth, and Forgot PIN requires connectivity + live password verification while preserving balances',
    (tester) async {
      final storage = _MemStorage();
      final workspace = await MockWorkspace.open(storage);
      final faults = MockFaultController();
      final auth = FaultInjectingAuthRepository(workspace, faults);
      final uid = await workspace.createAccount(
        'sec@example.test',
        'Secret@123',
      );
      await workspace.initialize(uid, ProfileDraft('secuser', 'Neha'));
      await workspace.signIn('sec@example.test', 'Secret@123');
      await workspace
          .ledgerFor(uid)
          .commit(
            LedgerIntent(
              operationId: LedgerIntent.newOperationId(),
              kind: EntryKind.credit,
              wallet: WalletKind.digital,
              amountPaise: 99000,
              occurredAt: DateTime(2026, 12, 7, 9, 0),
              note: 'Bonus',
            ),
          );

      final secRepo = InMemoryAppSecurityRepository(
        biometricSupported: true,
        biometricEnrolled: true,
      );
      await secRepo.setupPin('mock', uid, '123456');

      final controller = AppSecurityController(repository: secRepo);
      await controller.bindAccount('mock', uid);
      // Unlock into active session for Settings testing.
      expect((await controller.unlockWithPin('123456')).verified, isTrue);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                AppSecuritySection(
                  controller: controller,
                  sessions: auth,
                  email: 'sec@example.test',
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('App security'), findsOneWidget);
      expect(find.text('Application lock'), findsOneWidget);
      expect(find.text('PIN protection'), findsOneWidget);
      expect(find.text('Biometric unlock'), findsOneWidget);
      expect(find.text('Auto-lock duration'), findsOneWidget);
      expect(find.text('Hide app preview'), findsOneWidget);
      expect(find.text('Lock TrackX now'), findsOneWidget);

      // Tapping Auto-lock duration prompts for current PIN before showing durations.
      await tester.tap(find.text('Auto-lock duration'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm identity'), findsOneWidget);
      await enterDigits(tester, '123456');
      await tester.tap(find.text('Immediately'));
      await tester.pumpAndSettle();
      expect(controller.state.autoLock, AutoLockDuration.immediately);

      // Now lock and test Forgot PIN while offline vs online.
      controller.lockNow();
      expect(controller.isLocked, isTrue);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        MaterialApp(
          home: TrackXLockScreen(
            controller: controller,
            sessions: auth,
            email: 'sec@example.test',
            autoTriggerBiometrics: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Offline Forgot PIN fails cleanly without unlocking or modifying PIN.
      faults.networkOffline = true;
      await tester.ensureVisible(find.text('Forgot PIN'));
      await tester.tap(find.text('Forgot PIN'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), 'Secret@123');
      await tester.tap(find.text('Verify & continue'));
      await tester.pumpAndSettle();
      expect(
        find.text('No internet connection. Please try again.'),
        findsOneWidget,
      );
      expect(controller.isLocked, isTrue);

      // Offline local PIN unlock STILL works!
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect((await controller.unlockWithPin('123456')).verified, isTrue);

      // Lock again and test online Forgot PIN with wrong password then right password.
      controller.lockNow();
      await tester.pumpAndSettle();
      faults.networkOffline = false;
      await tester.ensureVisible(find.text('Forgot PIN'));
      await tester.tap(find.text('Forgot PIN'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), 'WrongPass');
      await tester.tap(find.text('Verify & continue'));
      await tester.pumpAndSettle();
      expect(
        find.text('The mock password you entered is incorrect.'),
        findsOneWidget,
      );

      await tester.enterText(find.byType(TextFormField), 'Secret@123');
      await tester.tap(find.text('Verify & continue'));
      await tester.pumpAndSettle();

      // Create & confirm replacement PIN '654321'.
      expect(find.text('Reset PIN'), findsOneWidget);
      await enterDigits(tester, '654321');
      await enterDigits(tester, '654321');

      expect(controller.isLocked, isFalse);
      final balance = await workspace.homeFor(uid).wallet.readBalance();
      expect(balance?.digitalPaise, 99000);
      expect((await secRepo.verifyPin('mock', uid, '654321')).verified, isTrue);
    },
  );

  testWidgets(
    'SecuritySetupPage and TrackXLockScreen render without overflow in light/dark themes at 320dp and 2x scale',
    (tester) async {
      final secRepo = InMemoryAppSecurityRepository(
        biometricSupported: true,
        biometricEnrolled: true,
      );
      await secRepo.setupPin('mock', 'uid-theme', '111111');
      final controller = AppSecurityController(repository: secRepo);
      await controller.bindAccount('mock', 'uid-theme');

      for (final brightness in [Brightness.light, Brightness.dark]) {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          tester.platformDispatcher.clearTextScaleFactorTestValue();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: trackxTheme(brightness),
            home: SecuritySetupPage(controller: controller),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Secure your finances'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(
          MaterialApp(
            theme: trackxTheme(brightness),
            home: TrackXLockScreen(
              controller: controller,
              email: 'user@example.test',
              autoTriggerBiometrics: false,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Unlock TrackX'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'waits for TrackX launch reveal animation to finish before prompting biometrics',
    (tester) async {
      final storage = _MemStorage();
      final workspace = await MockWorkspace.open(storage);
      final uid = await workspace.createAccount(
        'launch@example.test',
        'Pass@1234',
      );
      await workspace.initialize(uid, ProfileDraft('launchuser', 'Launch'));
      await workspace.signIn('launch@example.test', 'Pass@1234');

      final spyRepo = _SpyBiometricRepo();
      await spyRepo.setupPin('mock', uid, '135790');
      await spyRepo.authenticateBiometrics(
        'mock',
        uid,
        enabling: true,
        title: 'Enable',
        subtitle: 'Sub',
      );

      await tester.pumpWidget(
        TrackXApp(
          securityRepository: spyRepo,
          initialize: () async => AppDependencies.forEnvironment(
            AppEnvironment.mock,
            onboarding: (sessions: workspace, accounts: workspace),
            ledgerFor: workspace.ledgerFor,
          ),
        ),
      );

      // Mid-way through the 820ms TrackXLaunch reveal, biometrics MUST NOT prompt yet.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.bySemanticsLabel('Launching TrackX'), findsOneWidget);
      expect(spyRepo.biometricCalls, 0);

      // Once TrackXLaunch completes, biometrics fires once and unlocks cleanly.
      await tester.pumpAndSettle();
      expect(spyRepo.biometricCalls, 1);
      expect(find.text('Total available'), findsOneWidget);
    },
  );
}
