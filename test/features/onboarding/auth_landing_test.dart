import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/app/trackx_brand.dart';
import 'package:trackx/app/trackx_theme.dart';
import 'package:trackx/features/onboarding/auth_landing.dart';
import 'package:trackx/features/onboarding/auth_session.dart';

void main() {
  Widget wrap(
    Widget child, {
    Size size = const Size(393, 851),
    double textScale = 1,
  }) => MediaQuery(
    data: MediaQueryData(size: size, textScaler: TextScaler.linear(textScale)),
    child: MaterialApp(theme: trackxTheme(Brightness.light), home: child),
  );

  testWidgets('sign in renders Soft Minimal layout without outer form card', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrap(
        AuthLanding(
          signIn: (_, _) async {},
          register: (_, _, _) async {},
          resetPassword: (_) async {},
        ),
      ),
    );
    expect(find.text('TrackX'), findsOneWidget);
    expect(find.byType(TrackXLogo), findsOneWidget);
    expect(find.text('Welcome back.'), findsOneWidget);
    expect(
      find.text('Sign in to take control of your finances.'),
      findsOneWidget,
    );
    expect(find.byType(Card), findsNothing);
    expect(find.text('Forgot password?'), findsOneWidget);
    expect(find.text('Create account'), findsOneWidget);

    final toggle = find.byTooltip('Show password');
    expect(toggle, findsOneWidget);
    expect(tester.getSize(toggle).width, greaterThanOrEqualTo(48));
    expect(tester.getSize(toggle).height, greaterThanOrEqualTo(48));
    final signInButton = find.widgetWithText(FilledButton, 'Sign in');
    expect(tester.getSize(signInButton).height, greaterThanOrEqualTo(52));
  });

  testWidgets(
    'validates email/password, toggles visibility, prevents double submit, and preserves input on error',
    (tester) async {
      var attempts = 0;
      Completer<void>? pending;
      await tester.pumpWidget(
        wrap(
          AuthLanding(
            signIn: (email, password) async {
              attempts++;
              pending = Completer<void>();
              await pending!.future;
            },
            register: (_, _, _) async {},
            resetPassword: (_) async {},
          ),
        ),
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await tester.pumpAndSettle();
      expect(find.text('Enter your email address.'), findsOneWidget);
      expect(find.text('Enter your password.'), findsOneWidget);
      expect(attempts, 0);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email'),
        'bad@email',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await tester.pumpAndSettle();
      expect(find.text('Enter a valid email address.'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email'),
        '  sam@example.com  ',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Password'),
        'secret123',
      );

      await tester.tap(find.byTooltip('Show password'));
      await tester.pump();
      expect(
        tester
            .widget<EditableText>(
              find.descendant(
                of: find.widgetWithText(TextFormField, 'Password'),
                matching: find.byType(EditableText),
              ),
            )
            .obscureText,
        isFalse,
      );
      expect(find.text('secret123'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Signing in…'));
      await tester.pump();
      expect(attempts, 1);
      expect(find.text('Signing in…'), findsOneWidget);

      pending!.completeError(
        const OnboardingFailure('Unable to sign in with these credentials.'),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Unable to sign in with these credentials.'),
        findsOneWidget,
      );
      expect(find.text('  sam@example.com  '), findsOneWidget);
      expect(find.text('secret123'), findsOneWidget);
    },
  );

  testWidgets('forgot password prefills email and enforces cooldown', (
    tester,
  ) async {
    String? resetEmail;
    await tester.pumpWidget(
      wrap(
        AuthLanding(
          signIn: (_, _) async {},
          register: (_, _, _) async {},
          resetPassword: (email) async => resetEmail = email,
        ),
      ),
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Email'),
      'sam@example.com',
    );
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();

    expect(find.text('sam@example.com'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Reset password'));
    await tester.pumpAndSettle();

    expect(resetEmail, 'sam@example.com');
    expect(
      find.text(
        'If an account exists for that email, a password reset link has been sent.',
      ),
      findsOneWidget,
    );
    expect(find.text('Resend in 30s'), findsOneWidget);

    await tester.tap(find.text('Back to sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Welcome back.'), findsOneWidget);
  });

  testWidgets(
    'registration and reset fit 320dp at 2.0x text scale without overflow',
    (tester) async {
      final errors = <FlutterErrorDetails>[];
      final previousOnError = FlutterError.onError;
      FlutterError.onError = errors.add;
      addTearDown(() => FlutterError.onError = previousOnError);

      await tester.pumpWidget(
        wrap(
          AuthLanding(
            signIn: (_, _) async {},
            register: (_, _, _) async {},
            resetPassword: (_) async {},
            connectionHelp: 'Local Firebase test build.',
          ),
          size: const Size(320, 640),
          textScale: 2.0,
        ),
      );
      await tester.pumpAndSettle();
      expect(errors, isEmpty);

      await tester.ensureVisible(
        find.widgetWithText(TextButton, 'Create account'),
      );
      await tester.tap(find.widgetWithText(TextButton, 'Create account'));
      await tester.pumpAndSettle();
      expect(find.text('Create your account.'), findsOneWidget);
      expect(errors, isEmpty);
    },
  );
}
