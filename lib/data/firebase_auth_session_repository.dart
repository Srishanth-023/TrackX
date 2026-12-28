import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';

import '../features/onboarding/auth_session.dart';

class FirebaseAuthSessionRepository implements AuthSessionRepository {
  const FirebaseAuthSessionRepository(
    this._auth, {
    this.requestTimeout = const Duration(seconds: 25),
  });

  final FirebaseAuth _auth;
  final Duration requestTimeout;

  Future<T> _runAuth<T>(
    Future<T> Function() action, {
    OnboardingFailure Function(FirebaseAuthException error)? onError,
  }) async {
    try {
      return await action().timeout(requestTimeout);
    } on FirebaseAuthException catch (error) {
      if (onError != null) throw onError(error);
      throw _failure(error.code);
    } on TimeoutException {
      throw const OnboardingFailure(
        'Connection timed out while contacting the authentication service. Check your internet connection and try again.',
      );
    }
  }

  @override
  Stream<AuthSession> watch() => _auth
      .authStateChanges()
      .map((user) => AuthSession(user?.uid, email: user?.email))
      .distinct(
        (left, right) => left.uid == right.uid && left.email == right.email,
      );

  @override
  Future<String> createAccount(String email, String password) =>
      _runAuth(() async {
        final credential = await _auth.createUserWithEmailAndPassword(
          email: email,
          password: password,
        );
        final uid = credential.user?.uid;
        if (uid == null) {
          throw const OnboardingFailure('Check your sign-in and try again.');
        }
        return uid;
      });

  @override
  Future<void> signIn(String email, String password) => _runAuth(
    () => _auth.signInWithEmailAndPassword(email: email, password: password),
  );

  @override
  Future<void> reauthenticate(String password) async {
    final user = _auth.currentUser;
    final email = user?.email;
    if (user == null || email == null || email.isEmpty) {
      throw const OnboardingFailure(
        'Sign in with your account email and password to continue.',
      );
    }
    if (password.isEmpty) {
      throw const OnboardingFailure('Enter your account password.');
    }
    await _runAuth(() async {
      await user.reauthenticateWithCredential(
        EmailAuthProvider.credential(email: email, password: password),
      );
      await user.getIdToken(true);
    });
  }

  @override
  Future<void> sendPasswordReset(String email) async {
    try {
      await _auth.sendPasswordResetEmail(email: email).timeout(requestTimeout);
    } on FirebaseAuthException catch (error) {
      if (error.code != 'user-not-found') throw _failure(error.code);
    } on TimeoutException {
      throw const OnboardingFailure(
        'Connection timed out while contacting the authentication service. Check your internet connection and try again.',
      );
    }
  }

  @override
  Future<void> deleteCurrentUser() async {
    final user = _auth.currentUser;
    if (user == null) {
      throw const OnboardingFailure(
        'Sign in again to complete account deletion.',
      );
    }
    await _runAuth(
      () => user.delete(),
      onError: (error) {
        if (error.code == 'requires-recent-login') {
          return const OnboardingFailure(
            'Your sign-in verification expired. Verify your password again to finish deleting your account.',
          );
        }
        return _failure(error.code);
      },
    );
  }

  @override
  Future<void> signOut() => _runAuth(() => _auth.signOut());

  OnboardingFailure _failure(String code) => OnboardingFailure(switch (code) {
    'network-request-failed' => 'No internet connection. Please try again.',
    'too-many-requests' ||
    'quota-exceeded' => 'Too many attempts. Please try again later.',
    'invalid-email' => 'Enter a valid email address.',
    'weak-password' => 'Use at least 6 characters.',
    'email-already-in-use' => 'Try signing in or resetting your password.',
    'requires-recent-login' => 'Please verify your password again to continue.',
    'user-mismatch' =>
      'The credentials entered do not match the signed-in account.',
    'invalid-credential' ||
    'wrong-password' ||
    'user-not-found' => 'Unable to sign in with these credentials.',
    _ => 'Unable to connect to the authentication service.',
  });
}
