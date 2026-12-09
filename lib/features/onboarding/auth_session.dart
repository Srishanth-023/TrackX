String? validateAuthEmail(String? value) {
  final trimmed = value?.trim() ?? '';
  if (trimmed.isEmpty) return 'Enter your email address.';
  final valid = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$').hasMatch(trimmed);
  return valid ? null : 'Enter a valid email address.';
}

class AuthSession {
  const AuthSession(this.uid, {this.email});

  final String? uid;
  final String? email;
}

abstract interface class AuthSessionRepository {
  Stream<AuthSession> watch();
  Future<String> createAccount(String email, String password);
  Future<void> signIn(String email, String password);
  Future<void> reauthenticate(String password);
  Future<void> sendPasswordReset(String email);
  Future<void> signOut();
  Future<void> deleteCurrentUser();
}

class OnboardingFailure implements Exception {
  const OnboardingFailure(this.message);

  final String message;
}
