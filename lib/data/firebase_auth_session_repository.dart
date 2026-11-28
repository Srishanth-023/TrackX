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

  OnboardingFailure _failure(String code) => OnboardingFailure(switch (code) {
    'network-request-failed' => 'Check your connection and try again.',
    'too-many-requests' => 'Too many attempts. Please try again later.',
    'invalid-email' => 'Enter a valid email address.',
    'weak-password' => 'Choose a stronger password.',
    'email-already-in-use' => 'Try signing in or resetting your password.',
    'invalid-credential' ||
    'wrong-password' ||
    'user-not-found' => 'Check your email and password and try again.',
    _ => 'TrackX couldn’t complete the request. Try again.',
  });
}
