import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/features/onboarding/account_setup.dart';
import 'package:trackx/features/settings/settings_page.dart';

void main() {
  testWidgets(
    'cache clearing preserves the session and device data requires confirmation',
    (tester) async {
      var cacheClears = 0;
      var signOuts = 0;
      tester.view.physicalSize = const Size(480, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsPage(
              active: true,
              readProfile: () async => ProfileDraft('owner', 'Sam'),
              clearCache: () => cacheClears++,
              signOut: () async {
                signOuts++;
              },
              hasUnconfirmedOperation: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('owner'), findsOneWidget);
      await tester.tap(find.text('Clear Cache'));
      await tester.pumpAndSettle();
      expect(cacheClears, 0);
      await tester.tap(find.text('Clear temporary data'));
      await tester.pumpAndSettle();
      expect(cacheClears, 1);
      expect(signOuts, 0);

      await tester.ensureVisible(find.text('Clear Local Data'));
      await tester.tap(find.text('Clear Local Data'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(cacheClears, 1);
      expect(signOuts, 0);

      await tester.tap(find.text('Clear Local Data'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear and sign out'));
      await tester.pumpAndSettle();
      expect(cacheClears, 2);
      expect(signOuts, 1);
    },
  );
}
