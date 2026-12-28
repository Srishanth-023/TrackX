import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/core/e2ee/e2ee_crypto.dart';
import 'package:trackx/features/onboarding/auth_session.dart';
import 'package:trackx/features/security/app_security.dart';
import 'package:trackx/features/security/e2ee_device_unlock_page.dart';
import 'package:trackx/features/security/e2ee_onboarding_page.dart';
import 'package:trackx/features/settings/app_security_section.dart';

class _FakeSecurityRepo implements AppSecurityRepository {
  @override
  Future<AppSecurityState> status(String scope, String uid) async =>
      const AppSecurityState.initial();
  @override
  Future<AppSecurityState> markSetupSkipped(String scope, String uid) async =>
      const AppSecurityState.initial();
  @override
  Future<AppSecurityState> setupPin(
    String scope,
    String uid,
    String pin,
  ) async => const AppSecurityState.initial();
  @override
  Future<PinVerificationResult> verifyPin(
    String scope,
    String uid,
    String pin,
  ) async => const PinVerificationResult(
    verified: true,
    failedAttempts: 0,
    lockoutRemainingSeconds: 0,
  );
  @override
  Future<AppSecurityState> resetPinAfterRecovery(
    String scope,
    String uid,
    String newPin,
  ) async => const AppSecurityState.initial();
  @override
  Future<AppSecurityState> setAppLockEnabled(
    String scope,
    String uid,
    bool enabled,
  ) async => const AppSecurityState.initial();
  @override
  Future<AppSecurityState> disableBiometrics(String scope, String uid) async =>
      const AppSecurityState.initial();
  @override
  Future<BiometricPromptOutcome> authenticateBiometrics(
    String scope,
    String uid, {
    required bool enabling,
    required String title,
    required String subtitle,
  }) async => BiometricPromptOutcome.unavailable;
  @override
  Future<AppSecurityState> setAutoLockSeconds(
    String scope,
    String uid,
    int seconds,
  ) async => const AppSecurityState.initial();
  @override
  Future<AppSecurityState> setHideAppPreview(
    String scope,
    String uid,
    bool hide,
  ) async => const AppSecurityState.initial();
  @override
  Future<void> applyWindowPrivacy({required bool secured}) async {}
  @override
  Future<void> cancelBiometrics() async {}
  @override
  Future<void> clearScope(String scope, String uid) async {}
  @override
  Future<void> clearAllMockForTestingReset() async {}
}

class _FakeAuthSessions implements AuthSessionRepository {
  @override
  Stream<AuthSession> watch() => const Stream.empty();
  @override
  Future<String> createAccount(String email, String password) async => 'u';
  @override
  Future<void> signIn(String email, String password) async {}
  @override
  Future<void> reauthenticate(String password) async {}
  @override
  Future<void> sendPasswordReset(String email) async {}
  @override
  Future<void> deleteCurrentUser() async {}
  @override
  Future<void> signOut() async {}
}

void main() {
  testWidgets(
    'E2eeOnboardingPage enforces 3-group verification and acknowledgement',
    (tester) async {
      final fixedEntropy = RecoveryKeyCodec.generateEntropy(Random(42));
      final expectedGroups = RecoveryKeyCodec.groups(
        RecoveryKeyCodec.encode(fixedEntropy),
      );
      E2eeOnboardingResult? completed;

      await tester.pumpWidget(
        MaterialApp(
          home: E2eeOnboardingPage(
            uid: 'uid_onboard',
            email: 'user@example.test',
            entropyOverride: fixedEntropy,
            challengeIndicesOverride: const [0, 5, 13],
            onComplete: (result) async {
              completed = result;
            },
          ),
        ),
      );

      expect(
        find.textContaining(
          'TrackX cannot recover your encrypted financial data',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('01. ${expectedGroups[0]}'), findsOneWidget);

      await tester.ensureVisible(
        find.widgetWithText(FilledButton, 'I saved my recovery key'),
      );
      await tester.tap(
        find.widgetWithText(FilledButton, 'I saved my recovery key'),
      );
      await tester.pumpAndSettle();

      expect(find.widgetWithText(TextFormField, 'Group #1'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'Group #6'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'Group #14'), findsOneWidget);

      // Wrong verification segment blocks completion.
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Group #1'),
        'ZZZZ',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Group #6'),
        expectedGroups[5],
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Group #14'),
        expectedGroups[13],
      );
      await tester.ensureVisible(
        find.widgetWithText(FilledButton, 'Activate encryption'),
      );
      await tester.tap(
        find.widgetWithText(FilledButton, 'Activate encryption'),
      );
      await tester.pumpAndSettle();
      expect(completed, isNull);
      expect(find.textContaining('Group #1 does not match'), findsOneWidget);

      // Enter correct lowercase group #1, check confirmation checkbox, and succeed.
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Group #1'),
        expectedGroups[0].toLowerCase(),
      );
      final checkbox = find.byType(CheckboxListTile);
      await tester.ensureVisible(checkbox);
      await tester.tap(checkbox);
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.widgetWithText(FilledButton, 'Activate encryption'),
      );
      await tester.tap(
        find.widgetWithText(FilledButton, 'Activate encryption'),
      );
      await tester.pumpAndSettle();

      expect(completed, isNotNull);
      expect(
        completed!.formattedRecoveryKey,
        RecoveryKeyCodec.encode(fixedEntropy),
      );
    },
  );

  testWidgets(
    'E2eeDeviceUnlockPage validates checksum locally before authorizing',
    (tester) async {
      final validKey = RecoveryKeyCodec.generateFormatted(Random(77));
      String? authorizedKey;
      String? authorizedDevice;

      await tester.pumpWidget(
        MaterialApp(
          home: E2eeDeviceUnlockPage(
            email: 'user@example.test',
            onSignOut: () async {},
            onAuthorize: (key, label) async {
              authorizedKey = key;
              authorizedDevice = label;
            },
          ),
        ),
      );

      await tester.enterText(
        find.widgetWithText(TextFormField, '256-bit recovery key'),
        'AAAA-BBBB',
      );
      await tester.ensureVisible(
        find.widgetWithText(FilledButton, 'Unlock encrypted data'),
      );
      await tester.tap(
        find.widgetWithText(FilledButton, 'Unlock encrypted data'),
      );
      await tester.pumpAndSettle();
      expect(authorizedKey, isNull);
      expect(
        find.textContaining('Enter all 14 recovery key groups'),
        findsOneWidget,
      );

      await tester.enterText(
        find.widgetWithText(TextFormField, '256-bit recovery key'),
        validKey,
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Device name'),
        'Work Pixel',
      );
      await tester.ensureVisible(
        find.widgetWithText(FilledButton, 'Unlock encrypted data'),
      );
      await tester.tap(
        find.widgetWithText(FilledButton, 'Unlock encrypted data'),
      );
      await tester.pumpAndSettle();

      expect(authorizedKey, validKey);
      expect(authorizedDevice, 'Work Pixel');
    },
  );

  testWidgets(
    'E2eeDeviceUnlockPage supports switching to optional passphrase',
    (tester) async {
      String? authorizedPassphrase;
      String? authorizedDevice;

      await tester.pumpWidget(
        MaterialApp(
          home: E2eeDeviceUnlockPage(
            email: 'user@example.test',
            allowPassphrase: true,
            onSignOut: () async {},
            onAuthorize: (_, _) async {},
            onAuthorizePassphrase: (pass, label) async {
              authorizedPassphrase = pass;
              authorizedDevice = label;
            },
          ),
        ),
      );

      expect(find.text('Passphrase'), findsOneWidget);
      await tester.tap(find.text('Passphrase'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Recovery passphrase'),
        'my-strong-passphrase-123',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Device name'),
        'Backup Phone',
      );
      await tester.ensureVisible(
        find.widgetWithText(FilledButton, 'Unlock encrypted data'),
      );
      await tester.tap(
        find.widgetWithText(FilledButton, 'Unlock encrypted data'),
      );
      await tester.pumpAndSettle();

      expect(authorizedPassphrase, 'my-strong-passphrase-123');
      expect(authorizedDevice, 'Backup Phone');
    },
  );

  testWidgets('AppSecuritySection displays Data protection row when wired', (
    tester,
  ) async {
    final ctrl = AppSecurityController(repository: _FakeSecurityRepo());
    await ctrl.bindAccount('production', 'uid_1');
    var opened = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppSecuritySection(
            controller: ctrl,
            sessions: _FakeAuthSessions(),
            onOpenE2ee: () => opened = true,
            e2eeStatusLabel: 'Protected automatically',
          ),
        ),
      ),
    );

    expect(find.text('Data protection'), findsOneWidget);
    expect(find.text('Protected automatically'), findsOneWidget);
    await tester.tap(find.text('Data protection'));
    await tester.pump();
    expect(opened, isTrue);
  });
}
