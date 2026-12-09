import 'package:firebase_auth/firebase_auth.dart';

import '../features/onboarding/auth_session.dart';

class FirebaseAuthSessionRepository implements AuthSessionRepository {
  const FirebaseAuthSessionRepository(this._auth);

  final FirebaseAuth _auth;

  @override
  Stream<AuthSession> watch() => _auth
      .authStateChanges()
      .map((user) => AuthSession(user?.uid, email: user?.email))
      .distinct(
        (left, right) => left.uid == right.uid && left.email == right.email,
      );

  @override
  Future<String> createAccount(String email, String password) async {
    try {
      final credential = await _auth.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );
      final uid = credential.user?.uid;
      if (uid == null) {
        throw const OnboardingFailure('Check your sign-in and try again.');
      }
      return uid;
    } on FirebaseAuthException catch (error) {
      throw _failure(error.code);
    }
  }

  @override
  Future<void> signIn(String email, String password) async {
    try {
      await _auth.signInWithEmailAndPassword(email: email, password: password);
    } on FirebaseAuthException catch (error) {
      throw _failure(error.code);
    }
  }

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
    try {
      await user.reauthenticateWithCredential(
        EmailAuthProvider.credential(email: email, password: password),
      );
    } on FirebaseAuthException catch (error) {
      throw _failure(error.code);
    }
  }

  @override
  Future<void> sendPasswordReset(String email) async {
    try {
      await _auth.sendPasswordResetEmail(email: email);
    } on FirebaseAuthException catch (error) {
      if (error.code != 'user-not-found') throw _failure(error.code);
    }
  }

  @override
  Future<void> signOut() async {
    try {
      await _auth.signOut();
    } on FirebaseAuthException catch (error) {
      throw _failure(error.code);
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
    try {
      await user.delete();
    } on FirebaseAuthException catch (error) {
      if (error.code == 'requires-recent-login') {
        throw const OnboardingFailure(
          'Your sign-in verification expired. Verify your password again to finish deleting your account.',
        );
      }
      throw _failure(error.code);
    }
  }

  OnboardingFailure _failure(String code) => OnboardingFailure(switch (code) {
    'network-request-failed' => 'No internet connection. Please try again.',
    'too-many-requests' ||
    'quota-exceeded' => 'Too many attempts. Please try again later.',
    'invalid-email' => 'Enter a valid email address.',
    'weak-password' => 'Use at least 6 characters.',
    'email-already-in-use' => 'Try signing in or resetting your password.',
    'requires-recent-login' =>
      'Please verify your password again to continue.',
    'user-mismatch' =>
      'The credentials entered do not match the signed-in account.',
    'invalid-credential' ||
    'wrong-password' ||
    'user-not-found' => 'Unable to sign in with these credentials.',
    _ => 'Unable to connect to the authentication service.',
  });
}
