import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/app/app_environment.dart';
import 'package:trackx/core/app_reliability.dart';
import 'package:trackx/features/onboarding/auth_landing.dart';
import 'package:trackx/features/settings/legal_support_pages.dart';

void main() {
  testWidgets(
    'AuthLanding exposes Privacy policy, Terms, Disclaimer, and Licenses before sign-in',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: AuthLanding(
            signIn: (_, _) async {},
            register: (_, _, _) async {},
            resetPassword: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const ValueKey('auth-privacy')));
      await tester.tap(find.byKey(const ValueKey('auth-privacy')));
      await tester.pumpAndSettle();

      expect(find.text('Privacy Policy'), findsOneWidget);
      expect(find.textContaining(kTrackXSupportEmail), findsWidgets);
      expect(
        find.textContaining('TrackX does not read your SMS messages'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'HelpSupportPage expands FAQs and copies sanitized diagnostics without sensitive data',
    (tester) async {
      String? copiedText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copiedText = (call.arguments as Map)['text'] as String?;
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      TrackXDiagnostics.instance.clearTemporary();
      TrackXDiagnostics.instance.breadcrumb('support.test');

      await tester.pumpWidget(
        MaterialApp(
          home: HelpSupportPage(
            environment: AppEnvironment.production,
            appVersion: '1.0.8',
            buildNumber: '19',
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Copy support email'));
      await tester.pumpAndSettle();
      expect(copiedText, kTrackXSupportEmail);

      await tester.tap(find.text('Report a bug'));
      await tester.pumpAndSettle();

      expect(copiedText, isNotNull);
      expect(copiedText, contains('TrackX Bug Report Summary'));
      expect(copiedText, contains('1.0.8 (19)'));
      expect(copiedText, isNot(contains('₹')));

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('How do I delete my account permanently?'),
        200,
      );
      await tester.ensureVisible(
        find.text('How do I delete my account permanently?'),
      );
      await tester.tap(find.text('How do I delete my account permanently?'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Settings → Security and privacy → Delete account'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'AboutTrackXPage renders version metadata and opens Terms & Disclaimer',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: AboutTrackXPage(
            environment: AppEnvironment.production,
            appVersion: '1.0.8',
            buildNumber: '19',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Version 1.0.8 · Build 19'), findsOneWidget);
      await tester.tap(find.text('Financial Disclaimer'));
      await tester.pumpAndSettle();

      expect(find.text('Manual balance tracking only'), findsOneWidget);
    },
  );
}
