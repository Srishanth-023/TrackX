import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/firestore_requests.dart';
import '../features/home/home_view_model.dart';
import '../features/ledger/ledger.dart';
import '../features/onboarding/account_setup.dart';
import '../features/onboarding/auth_session.dart';

class FirebaseAccountSetupRepository implements AccountSetupRepository {
  const FirebaseAccountSetupRepository(this._firestore);

  final FirebaseFirestore _firestore;
  FirestoreRequests get _requests => FirestoreRequests.forDatabase(_firestore);

  DocumentReference<Map<String, dynamic>> _profile(String uid) =>
      _firestore.collection('users').doc(uid);

  DocumentReference<Map<String, dynamic>> _wallet(String uid) =>
      _profile(uid).collection('wallets').doc('current');

  @override
  Future<bool> isInitialized(String uid) => _requests.read(
    () => _firestore.runTransaction((transaction) async {
      final profile = await transaction.get(_profile(uid));
      final wallet = await transaction.get(_wallet(uid));
      return _validatePair(profile, wallet);
    }),
  );

  @override
  Future<void> initialize(String uid, ProfileDraft draft) async {
    if (ProfileDraft.validateName(draft.username) != null ||
        ProfileDraft.validateName(draft.nickname) != null) {
      throw const OnboardingFailure('Check the username and nickname.');
    }
    await _requests.run(
      () => _firestore.runTransaction((transaction) async {
        final profile = await transaction.get(_profile(uid));
        final wallet = await transaction.get(_wallet(uid));
        if (_validatePair(profile, wallet)) return;

        transaction.set(profile.reference, {
          'username': draft.username,
          'nickname': draft.nickname,
          'currency': 'INR',
          'schemaVersion': 1,
          'createdAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
        transaction.set(wallet.reference, {
          'cashPaise': 0,
          'digitalPaise': 0,
          'revision': 0,
          'lastOperationId': '',
          'schemaVersion': 1,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }),
    );
  }

  bool _validatePair(
    DocumentSnapshot<Map<String, dynamic>> profile,
    DocumentSnapshot<Map<String, dynamic>> wallet,
  ) {
    if (profile.exists != wallet.exists) {
      throw const OnboardingFailure(
        'Your account setup is incomplete. Try again later.',
      );
    }
    if (profile.exists) {
      final profileData = profile.data();
      final walletData = wallet.data();
      if (profileData?['username'] is! String ||
          profileData?['nickname'] is! String ||
          profileData?['currency'] != 'INR' ||
          walletData?['cashPaise'] is! int ||
          walletData?['digitalPaise'] is! int) {
        throw const OnboardingFailure(
          'TrackX couldn’t read your account details.',
        );
      }
    }
    return profile.exists;
  }

  @override
  Future<ProfileDraft> readProfile(String uid) => _requests.read(() async {
    return _decodeProfile(
      (await _profile(uid).get(const GetOptions(source: Source.server))).data(),
    );
  });

  ProfileDraft _decodeProfile(Map<String, dynamic>? profile) {
    final username = profile?['username'];
    final nickname = profile?['nickname'];
    if (username is! String || nickname is! String) {
      throw const OnboardingFailure(
        'TrackX couldn’t read your account details.',
      );
    }
    return ProfileDraft(username, nickname);
  }

  @override
  Future<void> updateProfile(
    String uid,
    ProfileDraft previous,
    ProfileDraft draft,
  ) async {
    if (ProfileDraft.validateName(draft.username) != null ||
        ProfileDraft.validateName(draft.nickname) != null) {
      throw const OnboardingFailure('Check the username and nickname.');
    }
    await _requests.run(
      () => _firestore.runTransaction((transaction) async {
        final reference = _profile(uid);
        final profile = _decodeProfile(
          (await transaction.get(reference)).data(),
        );
        if (profile.username == draft.username &&
            profile.nickname == draft.nickname) {
          return;
        }
        if (profile.username != previous.username ||
            profile.nickname != previous.nickname) {
          throw const OnboardingFailure(
            'Your profile changed. Refresh Settings before trying again.',
          );
        }
        transaction.update(reference, {
          'username': draft.username,
          'nickname': draft.nickname,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }),
    );
  }

  @override
  HomeViewModel homeFor(String uid) {
    final repository = _FirebaseHomeRepository(
      _profile(uid),
      _wallet(uid),
      _requests,
    );
    return HomeViewModel(wallet: repository, profile: repository);
  }
}

class _FirebaseHomeRepository implements WalletRepository, ProfileRepository {
  const _FirebaseHomeRepository(this._profile, this._wallet, this._requests);

  final FirestoreRequests _requests;

  final DocumentReference<Map<String, dynamic>> _profile;
  final DocumentReference<Map<String, dynamic>> _wallet;

  @override
  Future<String?> readNickname() => _requests.read(() async {
    final data = (await _profile.get(const GetOptions(source: Source.server)))
        .data();
    final nickname = data?['nickname'];
    if (nickname is! String) throw const FormatException('Invalid profile.');
    return nickname;
  });

  @override
  Future<WalletBalance?> readBalance() => _requests.read(() async {
    final snapshot = await _wallet.get(const GetOptions(source: Source.server));
    final data = snapshot.data();
    final cash = data?['cashPaise'];
    final digital = data?['digitalPaise'];
    if (cash is! int ||
        digital is! int ||
        cash < 0 ||
        cash > maxWalletPaise ||
        digital < 0 ||
        digital > maxWalletPaise) {
      throw const FormatException('Invalid wallet.');
    }
    return WalletBalance(
      cashPaise: cash,
      digitalPaise: digital,
      confirmed:
          !snapshot.metadata.isFromCache && !snapshot.metadata.hasPendingWrites,
    );
  });
}
