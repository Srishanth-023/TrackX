import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:trackx/main.dart' as app;

Future<void> _waitForAppReady(WidgetTester tester) async {
  await tester.pumpAndSettle();
  for (var i = 0; i < 250; i++) {
    await tester.pump(const Duration(milliseconds: 40));
    if (find.text('Welcome back.').evaluate().isNotEmpty ||
        find.widgetWithText(TextButton, 'Skip for now').evaluate().isNotEmpty ||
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
}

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
            maxScrolls: 80,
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

      Future<void> skipSecuritySetupIfShown() async {
        final skip = find.widgetWithText(TextButton, 'Skip for now');
        for (var i = 0; i < 3 && skip.evaluate().isNotEmpty; i++) {
          await press(skip.first);
        }
      }

      Future<void> register(String address, String nickname) async {
        await textButton('Create account');
        await fill('Username', 'tester');
        await fill('Nickname', nickname);
        await fill('Email', address);
        await fill('Password', password);
        await submit('Create account');
        await skipSecuritySetupIfShown();
      }

      Future<void> record(
        String name,
        String amount, {
        bool digital = false,
      }) async {
        await submit(name);
        await fill('Amount', amount);
        await press(
          find.descendant(
            of: find.byType(SegmentedButton<String>),
            matching: find.text(digital ? 'Digital' : 'Cash'),
          ),
        );
        await submit('Save');
      }

      Future<void> adjust(String label, String amount) async {
        await press(find.byTooltip('Edit $label balance'));
        await fill('New balance', amount);
        await submit('Save');
      }

      app.main();
      await _waitForAppReady(tester);
      expect(Firebase.apps, isEmpty);
      await skipSecuritySetupIfShown();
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
      await press(find.byTooltip('Show balances'));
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
      expect(find.text('Total income'), findsOneWidget);
      expect(find.text('₹50.00'), findsWidgets);
      expect(find.text('Total expenditure'), findsOneWidget);
      expect(find.text('₹3.00'), findsWidgets);
      expect(
        find.text('2 internal transfers excluded from cash flow.'),
        findsOneWidget,
      );
      await press(find.text('Categories').last);
      expect(find.text('Total categorized expenditure'), findsOneWidget);
      expect(find.text('₹3.00'), findsWidgets);
      await select('Home');
      await press(find.widgetWithText(OutlinedButton, 'Categories'));
      expect(find.text('Step 1 of 6 · Sample data'), findsOneWidget);
      await press(find.text('Skip tutorial'));
      await press(find.widgetWithText(OutlinedButton, 'Categories'));
      expect(find.text('New debit'), findsOneWidget);
      await press(find.byTooltip('Back'));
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
      if (find.text('Got it').evaluate().isNotEmpty) {
        await press(find.text('Got it'));
      }
      expect(find.text('Transaction reports'), findsOneWidget);
      final exportScroll = find
          .descendant(
            of: find.byType(Scaffold).last,
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('Export transaction report'),
        160,
        scrollable: exportScroll,
      );
      await submit('Export transaction report');
      expect(find.text('Save an unencrypted report?'), findsOneWidget);
      await textButton('Cancel');
      final encrypt = find.widgetWithText(
        FilledButton,
        'Create encrypted backup',
      );
      await tester.scrollUntilVisible(encrypt, 160, scrollable: exportScroll);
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
      await _waitForAppReady(tester);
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
      if (find.byTooltip('Show balances').evaluate().isNotEmpty) {
        await press(find.byTooltip('Show balances'));
      }
      expect(find.text('₹50.00'), findsWidgets);
      await select('Settings');
      await setting('Diagnostics');
      expect(find.text('Sanitized diagnostics'), findsOneWidget);
      await submit('Close');
      await setting('Lost response after commit');
      await select('Home');
      await submit('Credit');
      await fill('Amount', '10.00');
      await tester.tap(
        find.descendant(
          of: find.byType(SegmentedButton<String>),
          matching: find.text('Cash'),
        ),
      );
      await tester.pumpAndSettle();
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

  testWidgets(
    'Android mock E2E supports multi-wallet v1->v2 migration, Home grid, transfers, Analytics, Logs & Custom Reminders',
    (tester) async {
      final email = 'mw-${DateTime.now().microsecondsSinceEpoch}@example.test';
      const password = 'demo-multi-password';

      Future<void> press(Finder button) async {
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      Future<void> fill(String label, String value) async {
        final field = find.widgetWithText(TextField, label).last;
        await tester.ensureVisible(field);
        await tester.enterText(field, value);
        await tester.pumpAndSettle();
      }

      Future<void> fillForm(String label, String value) async {
        final field = find.widgetWithText(TextFormField, label).last;
        await tester.ensureVisible(field);
        await tester.enterText(field, value);
        await tester.pumpAndSettle();
      }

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
            maxScrolls: 80,
            scrollable: settingsScroll(),
          );
        }
        await Scrollable.ensureVisible(tester.element(row), alignment: .35);
        await tester.pumpAndSettle();
        await tester.tap(row.hitTestable());
        await tester.pumpAndSettle();
      }

      app.main();
      await _waitForAppReady(tester);

      final skipPrompt = find.widgetWithText(TextButton, 'Skip for now');
      for (var i = 0; i < 3 && skipPrompt.evaluate().isNotEmpty; i++) {
        await press(skipPrompt.first);
      }

      // Sign out cleanly if previous session is still signed in.
      if (find
          .widgetWithText(NavigationDestination, 'Settings')
          .evaluate()
          .isNotEmpty) {
        await select('Settings');
        await setting('Clear Local Data');
        await press(find.widgetWithText(FilledButton, 'Clear and sign out'));
      }

      await press(find.widgetWithText(TextButton, 'Create account'));
      await fill('Username', 'multi_e2e');
      await fill('Nickname', 'Multi');
      await fill('Email', email);
      await fill('Password', password);
      await press(find.widgetWithText(FilledButton, 'Create account'));
      for (var i = 0; i < 3 && skipPrompt.evaluate().isNotEmpty; i++) {
        await press(skipPrompt.first);
      }
      expect(find.textContaining(', Multi'), findsOneWidget);
      await press(find.byTooltip('Show balances'));

      // Single-Digital v1 layout starts without Home Manage shortcut.
      expect(find.widgetWithText(TextButton, 'Manage'), findsNothing);

      // Navigate Settings -> Wallets -> Manage wallets.
      await select('Settings');
      await setting('Manage wallets');
      if (find.text('Got it').evaluate().isNotEmpty) {
        await press(find.text('Got it'));
      }
      expect(find.text('Manage wallets'), findsOneWidget);

      // Add a 2nd Digital wallet with ₹500.00 opening balance (lazy v1->v2 migration).
      await press(find.text('Add wallet'));
      await fillForm('Wallet name', 'HDFC Bank');
      await fillForm('Opening balance', '500.00');
      await press(find.widgetWithText(FilledButton, 'Save'));
      expect(find.text('HDFC Bank'), findsWidgets);
      expect(find.text('₹500.00'), findsWidgets);

      // Add a 0-balance Temp Wallet and archive it cleanly.
      await press(find.text('Add wallet'));
      await fillForm('Wallet name', 'Temp Wallet');
      await press(find.widgetWithText(FilledButton, 'Save'));
      expect(find.text('Temp Wallet'), findsWidgets);
      await press(find.widgetWithText(TextButton, 'Archive').last);
      await press(find.widgetWithText(FilledButton, 'Archive'));
      expect(find.textContaining('Archived wallets (1)'), findsOneWidget);

      // Return to Home -> collapsed by default (only Cash + Digital(2) + Manage);
      // tapping Digital expands individual wallets, tapping again collapses.
      await press(find.byTooltip('Back'));
      await select('Home');
      expect(find.widgetWithText(TextButton, 'Manage'), findsOneWidget);
      expect(find.text('HDFC Bank'), findsNothing);
      await press(find.byIcon(Icons.keyboard_arrow_down_rounded));
      expect(find.text('HDFC Bank'), findsWidgets);
      await press(find.byIcon(Icons.keyboard_arrow_down_rounded));
      expect(find.text('HDFC Bank'), findsNothing);

      // Record a Digital-to-Digital transfer from HDFC Bank -> Digital.
      await press(find.text('Transfer'));
      await fill('Amount', '100.00');
      await press(find.widgetWithText(ChoiceChip, 'HDFC Bank').first);
      await press(find.widgetWithText(FilledButton, 'Confirm transfer'));
      await press(find.byIcon(Icons.keyboard_arrow_down_rounded));
      expect(find.text('HDFC Bank'), findsWidgets);
      expect(find.text('₹400.00'), findsWidgets);

      // Verify Adaptive Analytics renders multi-wallet charts.
      await select('Analytics');
      await press(find.text('Accounts').first);
      expect(find.text('Wallet distribution'), findsOneWidget);
      expect(find.text('Period activity by wallet'), findsOneWidget);

      // Verify Logs displays transactions with multi-wallet labels.
      await select('Logs');
      expect(find.textContaining('HDFC Bank'), findsWidgets);

      // Navigate Settings -> Notifications -> Custom & SIP reminders & create a reminder.
      await select('Settings');
      await setting('Custom & SIP reminders');
      if (find.text('Got it').evaluate().isNotEmpty) {
        await press(find.text('Got it'));
      }
      expect(find.text('Custom & SIP reminders'), findsWidgets);
      await press(find.text('New reminder'));
      await fill('Reminder title', 'Nifty 50 SIP');
      await fill('Expected debit amount (INR)', '2500');
      await press(find.widgetWithText(FilledButton, 'Save reminder'));
      expect(find.text('Nifty 50 SIP'), findsWidgets);

      // Return to Settings and verify Support & legal renders intact.
      // (SupportDevelopmentSection / Buy me a coffee is temporarily commented out.)
      await press(find.byTooltip('Back'));
      await tester.scrollUntilVisible(
        find.text('About & legal'),
        150,
        maxScrolls: 80,
        scrollable: settingsScroll(),
      );
      expect(find.text('Support & legal'), findsOneWidget);
      expect(find.text('About & legal'), findsOneWidget);
    },
  );
}
