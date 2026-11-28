import '../home/home_view_model.dart';

class ProfileDraft {
  ProfileDraft(String username, String nickname)
    : username = username.trim(),
      nickname = nickname.trim();

  final String username;
  final String nickname;

  static const maxNameLength = 40;

  static String? validateName(String? input) {
    final value = input?.trim() ?? '';
    if (value.isEmpty) return 'Enter a name.';
    if (value.runes.length > maxNameLength) return 'Use up to 40 characters.';
    if (value.runes.any((character) => character < 32 || character == 127)) {
      return 'Enter a name on one line.';
    }
    return null;
  }
}

abstract interface class AccountSetupRepository {
  Future<bool> isInitialized(String uid);
  Future<void> initialize(String uid, ProfileDraft draft);
  Future<ProfileDraft> readProfile(String uid);
  Future<void> updateProfile(
    String uid,
    ProfileDraft previous,
    ProfileDraft draft,
  );
  HomeViewModel homeFor(String uid);
}
