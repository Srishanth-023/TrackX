import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/main.dart' as app;

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // The tests explicitly pump UI transitions while hosted work runs separately.
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.onlyPumps;

  testWidgets('Android backup authenticates data and rejects tampering', (
    _,
  ) async {
    const files = MethodChannel('trackx/financial-files');
    final bytes = Uint8List.fromList(
      utf8.encode('synthetic-financial-archive'),
    );
    const password = 'device-only test passphrase';
    expect(await files.invokeMethod<bool>('encryptionAvailable'), isTrue);
    Future<Uint8List> invoke(
      String action,
      Uint8List input,
      String key,
    ) async => (await files.invokeMethod<Uint8List>(action, {
      'bytes': input,
      'password': key,
    }))!;
    final first = await invoke('seal', bytes, password);
    final second = await invoke('seal', bytes, password);
    expect(first, isNot(orderedEquals(second)));
    expect(await invoke('unseal', first, password), orderedEquals(bytes));
    await expectLater(
      invoke('unseal', first, 'a different passphrase'),
      throwsA(isA<PlatformException>()),
    );
    final tampered = Uint8List.fromList(first);
    tampered[tampered.length - 1] ^= 1;
    await expectLater(
      invoke('unseal', tampered, password),
      throwsA(isA<PlatformException>()),
    );
  });

  testWidgets(
    'Android mock is offline, interactive, persistent and account scoped',
    (tester) async {
      final email =
          'mock-${DateTime.now().microsecondsSinceEpoch}@example.test';
      const password = 'demo-device-password';
      const replacement = 'demo-replacement-password';

      Future<void> press(Finder button) async {
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      Future<void> textButton(String label) =>
          press(find.widgetWithText(TextButton, label));

      Future<void> submit(String label) =>
          press(find.widgetWithText(FilledButton, label));

      Future<void> select(String label) =>
          press(find.widgetWithText(NavigationDestination, label));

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

      Future<void> fill(String label, String value) async {
        final field = find.widgetWithText(TextFormField, label);
        await tester.ensureVisible(field);
        await tester.enterText(field, value);
        await tester.pumpAndSettle();
      }

      Future<void> login(String address, String secret) async {
        await fill('Email', address);
        await fill('Password', secret);
        await submit('Sign in');
      }

      Future<void> register(String address, String nickname) async {
        await textButton('Create account');
        await fill('Username', 'tester');
        await fill('Nickname', nickname);
        await fill('Email', address);
        await fill('Password', password);
        await submit('Create account');
      }

      Future<void> record(
        String name,
        String amount, {
        bool digital = false,
      }) async {
        await submit(name);
        await fill('Amount', amount);
        if (digital) {
          await press(
            find.descendant(
              of: find.byType(SegmentedButton<WalletKind>),
              matching: find.text('Digital'),
            ),
          );
        }
        await submit('Save');
      }

      Future<void> adjust(String label, String amount) async {
        await press(find.byTooltip('Edit $label balance'));
        await fill('New balance', amount);
        await submit('Save');
      }

      app.main();
      await tester.pumpAndSettle();
      expect(Firebase.apps, isEmpty);
      if (find.text('Welcome back.').evaluate().isEmpty) {
        await select('Settings');
        await setting('Clear Local Data');
        await submit('Clear and sign out');
      }
      expect(find.text('Welcome back.'), findsOneWidget);
      expect(find.textContaining('local only'), findsOneWidget);
      await fill('Email', 'tester@example.com');
      await fill('Password', password);
      await submit('Sign in');
      expect(
        find.text('Use a disposable @example.test email.'),
        findsOneWidget,
      );
      await register(email, 'Asha');
      expect(find.textContaining(', Asha'), findsOneWidget);
      expect(find.text('Mock workspace'), findsOneWidget);
      expect(find.text('₹0.00'), findsWidgets);

      await record('Credit', '20.00');
      await record('Credit', '30.00', digital: true);
      await record('Debit', '1.00');
      await record('Debit', '2.00', digital: true);
      await adjust('Cash', '20.00');
      await adjust('Digital', '30.00');
      expect(find.text('₹50.00'), findsWidgets);

      await press(find.widgetWithText(OutlinedButton, 'Transfer'));
      await fill('Amount', '5.00');
      await fill('Note (optional)', 'Mock transfer');
      expect(find.text('Total stays ₹50.00'), findsOneWidget);
      await submit('Confirm transfer');
      expect(find.text('₹15.00'), findsWidgets);
      expect(find.text('₹35.00'), findsWidgets);
      expect(find.text('₹50.00'), findsWidgets);

      await press(find.widgetWithText(OutlinedButton, 'Transfer'));
      await press(find.byTooltip('Switch transfer direction'));
      await fill('Amount', '2.00');
      await submit('Confirm transfer');
      expect(find.text('₹17.00'), findsWidgets);
      expect(find.text('₹33.00'), findsWidgets);
      expect(find.text('₹50.00'), findsWidgets);

      await select('Analytics');
      expect(find.text('Credits  ₹50.00'), findsOneWidget);
      expect(find.text('Debits  ₹3.00'), findsOneWidget);
      expect(
        find.text('2 internal transfers excluded from cash flow.'),
        findsOneWidget,
      );
      await select('Logs');
      await press(find.text('Cash → Digital').first);
      expect(find.text('Mock transfer'), findsOneWidget);
      await submit('Edit transaction');
      await fill('Amount', '4.00');
      await fill('Note (optional)', 'Edited mock transfer');
      await submit('Save');
      await select('Home');
      expect(find.text('₹18.00'), findsWidgets);
      expect(find.text('₹32.00'), findsWidgets);
      expect(find.text('₹50.00'), findsWidgets);

      await select('Settings');
      await setting('Export & backup');
      expect(find.text('Transaction reports'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Export transaction report'),
        160,
      );
      await submit('Export transaction report');
      expect(find.text('Save an unencrypted report?'), findsOneWidget);
      await textButton('Cancel');
      final encrypt = find.widgetWithText(
        FilledButton,
        'Create encrypted backup',
      );
      await tester.scrollUntilVisible(encrypt, 160);
      await press(encrypt);
      expect(find.text('Set backup passphrase'), findsOneWidget);
      await textButton('Cancel');
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();

      final dark = find.widgetWithText(ChoiceChip, 'Dark');
      if (dark.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          dark,
          -150,
          scrollable: settingsScroll(),
        );
      }
      await Scrollable.ensureVisible(tester.element(dark), alignment: .35);
      await tester.pumpAndSettle();
      await press(dark.hitTestable());
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.dark,
      );
      await tester.pumpWidget(const SizedBox());
      app.main();
      await tester.pumpAndSettle();
      // Active user's dark theme and last selected tab (Settings) restore cleanly.
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.dark,
      );
      await select('Home');
      expect(find.textContaining(', Asha'), findsOneWidget);
      expect(find.text('Welcome back.'), findsNothing);
      expect(find.text('₹50.00'), findsWidgets);
      await select('Settings');
      await setting('Clear Cache');
      await submit('Clear temporary data');
      await setting('Clear Local Data');
      await submit('Clear and sign out');
      expect(find.text('Welcome back.'), findsOneWidget);
      await textButton('Forgot password?');
      await fill('Email', email);
      await fill('Password', replacement);
      await submit('Set mock password');
      expect(find.textContaining('Mock password updated.'), findsOneWidget);
      await textButton('Back to sign in');
      await login(email, password);
      expect(
        find.text('The mock email or password is incorrect.'),
        findsOneWidget,
      );
      await register('other-$email', 'Dev');
      expect(find.textContaining(', Dev'), findsOneWidget);
      expect(find.text('₹50.00'), findsNothing);
      await select('Settings');
      await setting('Clear Local Data');
      await submit('Clear and sign out');
      await login(email, replacement);
      expect(find.textContaining(', Asha'), findsOneWidget);
      expect(find.text('₹50.00'), findsWidgets);
      await select('Settings');
      await setting('Diagnostics');
      expect(find.text('Sanitized diagnostics'), findsOneWidget);
      await submit('Close');
      await setting('Lost response after commit');
      await select('Home');
      await submit('Credit');
      await fill('Amount', '10.00');
      await submit('Save');
      expect(
        find.textContaining('Simulated lost response after save'),
        findsOneWidget,
      );
      await submit('Retry');
      expect(find.text('₹60.00'), findsWidgets);
      expect(Firebase.apps, isEmpty);
    },
  );
}
