import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:trackx/main.dart' as app;

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.onlyPumps;

  testWidgets(
    'Native Android Keystore PIN hardening, progressive cooldown, account/stream isolation, and FLAG_SECURE channel invariants hold on device',
    (_) async {
      const channel = MethodChannel('trackx/app-security');
      final uidA = 'sec-e2e-a-${DateTime.now().microsecondsSinceEpoch}';
      final uidB = 'sec-e2e-b-${DateTime.now().microsecondsSinceEpoch}';

      Future<Map<Object?, Object?>> call(
        String method,
        String scope,
        String uid, [
        Map<String, Object?> extra = const {},
      ]) async {
        final res = await channel.invokeMapMethod<Object?, Object?>(method, {
          'scope': scope,
          'uid': uid,
          ...extra,
        });
        return res ?? <Object?, Object?>{};
      }

      try {
        final initial = await call('status', 'mock', uidA);
        expect(initial['hasPin'], isFalse);
        expect(initial['appLockEnabled'], isFalse);
        expect(initial['setupPrompted'], isFalse);

        final afterSetup = await call('setupPin', 'mock', uidA, {
          'pin': '147258',
        });
        expect(afterSetup['hasPin'], isTrue);
        expect(afterSetup['appLockEnabled'], isTrue);

        // Account & Testing/Production isolation.
        expect((await call('status', 'mock', uidB))['hasPin'], isFalse);
        expect((await call('status', 'production', uidA))['hasPin'], isFalse);

        // Correct PIN works.
        final ok = await call('verifyPin', 'mock', uidA, {'pin': '147258'});
        expect(ok['verified'], isTrue);
        expect(ok['failedAttempts'], 0);

        // 5 failed attempts trigger persistent cooldown in Android Keystore sealed record.
        for (var i = 1; i <= 4; i++) {
          final fail = await call('verifyPin', 'mock', uidA, {'pin': '000000'});
          expect(fail['verified'], isFalse);
          expect(fail['failedAttempts'], i);
          expect(fail['lockoutRemainingSeconds'], 0);
        }
        final fifth = await call('verifyPin', 'mock', uidA, {'pin': '000000'});
        expect(fifth['verified'], isFalse);
        expect(fifth['failedAttempts'], 5);
        expect(
          fifth['lockoutRemainingSeconds'] as int,
          greaterThanOrEqualTo(25),
        );

        // Right PIN is still blocked while cooldown holds.
        final blocked = await call('verifyPin', 'mock', uidA, {
          'pin': '147258',
        });
        expect(blocked['verified'], isFalse);
        expect(
          blocked['lockoutRemainingSeconds'] as int,
          greaterThanOrEqualTo(20),
        );

        // Verified recovery resets PIN & clears cooldown.
        final recovered = await call('resetPinAfterRecovery', 'mock', uidA, {
          'pin': '654321',
        });
        expect(recovered['failedAttempts'], 0);
        expect(recovered['lockoutRemainingSeconds'], 0);
        expect(
          (await call('verifyPin', 'mock', uidA, {
            'pin': '654321',
          }))['verified'],
          isTrue,
        );

        // FLAG_SECURE toggle succeeds without error.
        await channel.invokeMethod<void>('applyWindowPrivacy', {
          'secured': true,
        });
        await channel.invokeMethod<void>('applyWindowPrivacy', {
          'secured': false,
        });
      } finally {
        await call('clearScope', 'mock', uidA);
        await call('clearScope', 'mock', uidB);
      }
    },
  );

  testWidgets(
    'Android device E2E covers Secure your finances PIN setup, Settings App security, Manual Lock, Back block, Forgot PIN recovery, and skip persistence',
    (tester) async {
      final email =
          'secui-${DateTime.now().microsecondsSinceEpoch}@example.test';
      const password = 'DeviceSec@123';

      Future<void> waitFor(
        Finder finder, {
        Duration timeout = const Duration(seconds: 20),
      }) async {
        final deadline = DateTime.now().add(timeout);
        while (DateTime.now().isBefore(deadline)) {
          await tester.pump(const Duration(milliseconds: 40));
          if (finder.evaluate().isNotEmpty) {
            await tester.pumpAndSettle();
            return;
          }
          await Future<void>.delayed(const Duration(milliseconds: 40));
        }
        await tester.pumpAndSettle();
        expect(finder, findsWidgets);
      }

      Future<void> press(Finder button) async {
        await waitFor(button);
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      Future<void> enterDigits(String digits) async {
        for (var i = 0; i < digits.length; i++) {
          final key = find.bySemanticsLabel('Digit ${digits[i]}').last;
          await waitFor(key);
          await tester.ensureVisible(key);
          await tester.tap(key);
          await tester.pump();
        }
        await tester.pumpAndSettle();
      }

      Future<void> fill(String label, String value) async {
        final field = find.widgetWithText(TextFormField, label).last;
        await waitFor(field);
        await tester.ensureVisible(field);
        await tester.enterText(field, value);
        await tester.pumpAndSettle();
      }

      Finder settingsScroll() => find.descendant(
        of: find.byKey(const PageStorageKey<String>('settings')),
        matching: find.byType(Scrollable),
      );

      Future<void> setting(String label) async {
        final row = find.text(label);
        if (row.evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            row,
            150,
            scrollable: settingsScroll(),
          );
        }
        await Scrollable.ensureVisible(tester.element(row), alignment: .35);
        await tester.pumpAndSettle();
        await tester.tap(row.hitTestable());
        await tester.pumpAndSettle();
      }

      app.main();
      await tester.pumpAndSettle();

      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 40));
        if (find
                .widgetWithText(TextButton, 'Skip for now')
                .evaluate()
                .isNotEmpty ||
            find
                .widgetWithText(NavigationDestination, 'Settings')
                .evaluate()
                .isNotEmpty ||
            find
                .widgetWithText(TextButton, 'Create account')
                .evaluate()
                .isNotEmpty) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
      await tester.pumpAndSettle();

      if (find
          .widgetWithText(TextButton, 'Skip for now')
          .evaluate()
          .isNotEmpty) {
        await press(find.widgetWithText(TextButton, 'Skip for now'));
      }
      if (find
          .widgetWithText(NavigationDestination, 'Settings')
          .evaluate()
          .isNotEmpty) {
        await press(find.widgetWithText(NavigationDestination, 'Settings'));
        await setting('Clear Local Data');
        await press(find.widgetWithText(FilledButton, 'Clear and sign out'));
      }

      await press(find.widgetWithText(TextButton, 'Create account'));
      await fill('Username', 'sec_device');
      await fill('Nickname', 'Sec');
      await fill('Email', email);
      await fill('Password', password);
      await press(find.widgetWithText(FilledButton, 'Create account'));

      await waitFor(find.text('Secure your finances'));
      await press(find.text('Set up PIN'));
      await enterDigits('135790');
      await enterDigits('135790');

      await waitFor(find.text('Skip for now'));
      await press(find.text('Skip for now'));

      await waitFor(find.textContaining(', Sec'));
      await press(find.widgetWithText(FilledButton, 'Credit'));
      await fill('Amount', '750.00');
      await press(
        find.descendant(
          of: find.byType(SegmentedButton<String>),
          matching: find.text('Cash'),
        ),
      );
      await press(find.widgetWithText(FilledButton, 'Save'));
      await waitFor(find.text('₹ ••••.••'));
      expect(find.text('₹750.00'), findsNothing);
      await press(find.byTooltip('Show balances'));
      await waitFor(find.text('₹750.00'));

      await press(find.widgetWithText(NavigationDestination, 'Settings'));
      await setting('Auto-lock duration');
      await waitFor(find.text('Confirm identity'));
      await enterDigits('135790');
      await waitFor(find.text('Immediately'));
      await press(find.text('Immediately'));

      await setting('Lock TrackX now');
      await waitFor(find.text('Unlock TrackX'));
      expect(find.text('₹750.00').hitTestable(), findsNothing);

      // Android Back must be blocked while locked.
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('Unlock TrackX'), findsOneWidget);

      // Recover forgotten PIN cleanly via live password verification.
      await press(find.text('Forgot PIN'));
      await waitFor(find.byType(TextFormField));
      await tester.enterText(find.byType(TextFormField).last, password);
      await tester.pumpAndSettle();
      await press(find.widgetWithText(FilledButton, 'Verify & continue'));
      await waitFor(find.text('Reset PIN'));
      await enterDigits('246802');
      await enterDigits('246802');

      await waitFor(find.widgetWithText(NavigationDestination, 'Home'));
      expect(find.text('Unlock TrackX'), findsNothing);
      await press(find.widgetWithText(NavigationDestination, 'Home'));
      await waitFor(find.text('₹750.00'));
    },
  );
}
