import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/data/firebase_auth_session_repository.dart';
import 'package:trackx/features/onboarding/auth_session.dart';

class _StalledFirebaseAuth implements FirebaseAuth {
  @override
  Future<UserCredential> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) => Completer<UserCredential>().future;

  @override
  Future<UserCredential> createUserWithEmailAndPassword({
    required String email,
    required String password,
  }) => Completer<UserCredential>().future;

  @override
  Future<void> sendPasswordResetEmail({
    required String email,
    ActionCodeSettings? actionCodeSettings,
  }) => Completer<void>().future;

  @override
  Future<void> signOut() => Completer<void>().future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test(
    'stalled auth operations time out with an OnboardingFailure instead of loading forever',
    () async {
      final repo = FirebaseAuthSessionRepository(
        _StalledFirebaseAuth(),
        requestTimeout: const Duration(milliseconds: 25),
      );
      final timedOut = throwsA(
        isA<OnboardingFailure>().having(
          (failure) => failure.message,
          'message',
          contains('timed out'),
        ),
      );

      await expectLater(repo.signIn('anish@example.com', 'secret12'), timedOut);
      await expectLater(
        repo.createAccount('anish@example.com', 'secret12'),
        timedOut,
      );
      await expectLater(repo.sendPasswordReset('anish@example.com'), timedOut);
      await expectLater(repo.signOut(), timedOut);
    },
  );
}
