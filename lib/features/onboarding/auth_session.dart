class AuthSession {
  const AuthSession(this.uid, {this.email});

  final String? uid;
  final String? email;
}

abstract interface class AuthSessionRepository {
  Stream<AuthSession> watch();
  Future<String> createAccount(String email, String password);
  Future<void> signIn(String email, String password);
  Future<void> sendPasswordReset(String email);
  Future<void> signOut();
}

class OnboardingFailure implements Exception {
  const OnboardingFailure(this.message);

  final String message;
}
