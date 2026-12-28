import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/e2ee/e2ee_crypto.dart';
import '../core/e2ee/e2ee_document_codec.dart';
import '../core/e2ee/e2ee_session.dart';
import '../core/firestore_requests.dart';
import '../features/home/home_view_model.dart';
import '../features/onboarding/account_setup.dart';
import '../features/onboarding/auth_session.dart';
import '../features/wallets/wallets.dart';
import 'firebase_wallet_codec.dart';

class FirebaseAccountSetupRepository implements AccountSetupRepository {
  FirebaseAccountSetupRepository(
    this._firestore, {
    this.e2ee,
    E2eeDocumentCodec? codec,
  }) : _codec = codec ?? E2eeDocumentCodec();

  final FirebaseFirestore _firestore;
  final E2eeSessionController? e2ee;
  final E2eeDocumentCodec _codec;

  FirestoreRequests get _requests => FirestoreRequests.forDatabase(_firestore);
  static const GetOptions _server = GetOptions(source: Source.server);

  DocumentReference<Map<String, dynamic>> _profile(String uid) =>
      _firestore.collection('users').doc(uid);

  DocumentReference<Map<String, dynamic>> _wallet(String uid) =>
      _profile(uid).collection('wallets').doc('current');

  E2eeKeyring _requireKeyring(String uid) {
    final keyring = e2ee?.keyring;
    if (keyring == null || keyring.isDisposed || keyring.uid != uid) {
      throw const E2eeFailure(
        E2eeFailureCode.missingKey,
        'Unlock encryption keys to access this account.',
      );
    }
    return keyring;
  }

  @override
  Future<bool> isInitialized(String uid) => _requests.read(() async {
    final profile = await _profile(uid).get(_server);
    final wallet = await _wallet(uid).get(_server);
    return _validatePair(profile, wallet);
  });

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

  /// Atomically initializes a brand-new end-to-end encrypted account (`schemaVersion: 3`)
  /// with wrapped MEK envelope and initial device record. Never falls back to plaintext.
  Future<void> initializeEncrypted(
    String uid,
    ProfileDraft draft, {
    required E2eeKeyring keyring,
    required KeyEnvelopeDocument keyEnvelope,
    required String deviceLabel,
  }) async {
    if (ProfileDraft.validateName(draft.username) != null ||
        ProfileDraft.validateName(draft.nickname) != null) {
      throw const OnboardingFailure('Check the username and nickname.');
    }
    if (keyring.uid != uid || keyring.isDisposed) {
      throw const E2eeFailure(
        E2eeFailureCode.invalidKey,
        'Encryption keyring does not match this account.',
      );
    }

    final profilePayload = await _codec.encryptDocument(
      keyring: keyring,
      domain: E2eeDomain.profile,
      recordType: E2eeRecordType.profile,
      docId: uid,
      payload: {
        'username': draft.username,
        'nickname': draft.nickname,
        'currency': 'INR',
      },
      binding: 'profile',
    );
    final openingBalance = WalletBalance(
      cashPaise: 0,
      digitalWallets: const [
        DigitalWalletAccount(
          id: defaultDigitalWalletId,
          name: 'Digital',
          balancePaise: 0,
        ),
      ],
      schemaVersion: e2eeSchemaVersion,
    );
    final walletPayload = await encodeEncryptedWalletFields(
      openingBalance,
      lastOperationId: '',
      revision: 0,
      keyring: keyring,
      codec: _codec,
    );
    final devicePayload = await _codec.encryptDocument(
      keyring: keyring,
      domain: E2eeDomain.devices,
      recordType: E2eeRecordType.device,
      docId: keyring.deviceId,
      payload: {
        'label': deviceLabel.trim().isEmpty
            ? 'Primary device'
            : deviceLabel.trim(),
      },
      binding: 'device',
      schemaVersion: 1,
    );

    final envelopeRef = _profile(uid)
        .collection('encryption')
        .doc('keyEnvelope');
    final deviceRef = _profile(uid).collection('devices').doc(keyring.deviceId);

    await _requests.run(
      () => _firestore.runTransaction((transaction) async {
        final profile = await transaction.get(_profile(uid));
        final wallet = await transaction.get(_wallet(uid));
        if (_validatePair(profile, wallet)) {
          final existingEnvelope = await transaction.get(envelopeRef);
          final existingKeyId = existingEnvelope.data()?['recoveryKeyId'];
          if (existingEnvelope.exists &&
              existingKeyId != keyEnvelope.recoveryKeyId) {
            throw const E2eeFailure(
              E2eeFailureCode.invalidKey,
              'Encryption keys already exist for this account. Authorize this device with your recovery option.',
            );
          }
          return;
        }

        final audit = FieldValue.serverTimestamp();
        transaction.set(profile.reference, {
          ...profilePayload,
          'encryptionState': 'active',
          'createdAt': audit,
          'updatedAt': audit,
        });
        transaction.set(wallet.reference, {
          ...walletPayload,
          'updatedAt': audit,
        });
        transaction.set(envelopeRef, {
          ...keyEnvelope.toFirestoreMap(),
          'updatedAt': audit,
        });
        transaction.set(deviceRef, {
          ...devicePayload,
          'deviceId': keyring.deviceId,
          'status': 'active',
          'createdAt': audit,
          'lastSeenAt': audit,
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
      final pSchema = profileData?['schemaVersion'];
      final wSchema = walletData?['schemaVersion'];
      if (pSchema == e2eeSchemaVersion || wSchema == e2eeSchemaVersion) {
        if (pSchema != e2eeSchemaVersion ||
            wSchema != e2eeSchemaVersion ||
            profileData?['encryptedPayload'] is! String ||
            walletData?['encryptedPayload'] is! String ||
            profileData?.containsKey('username') == true ||
            walletData?.containsKey('cashPaise') == true) {
          throw const OnboardingFailure(
            'TrackX couldn’t verify your encrypted account state.',
          );
        }
        return true;
      }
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
    return _decodeProfile(uid, (await _profile(uid).get(_server)).data());
  });

  Future<ProfileDraft> _decodeProfile(
    String uid,
    Map<String, dynamic>? profile,
  ) async {
    if (profile == null) {
      throw const OnboardingFailure(
        'TrackX couldn’t read your account details.',
      );
    }
    if (profile['schemaVersion'] == e2eeSchemaVersion) {
      final keyring = _requireKeyring(uid);
      final plain = await _codec.decryptDocument(
        keyring: keyring,
        domain: E2eeDomain.profile,
        recordType: E2eeRecordType.profile,
        docId: uid,
        data: profile,
        binding: 'profile',
      );
      final username = plain['username'];
      final nickname = plain['nickname'];
      if (username is! String || nickname is! String) {
        throw const OnboardingFailure(
          'TrackX couldn’t read your decrypted account details.',
        );
      }
      return ProfileDraft(username, nickname);
    }
    final username = profile['username'];
    final nickname = profile['nickname'];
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
        final snap = await transaction.get(reference);
        final raw = snap.data();
        final profile = await _decodeProfile(uid, raw);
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
        if (raw?['schemaVersion'] == e2eeSchemaVersion) {
          final keyring = _requireKeyring(uid);
          final sealed = await _codec.encryptDocument(
            keyring: keyring,
            domain: E2eeDomain.profile,
            recordType: E2eeRecordType.profile,
            docId: uid,
            payload: {
              'username': draft.username,
              'nickname': draft.nickname,
              'currency': 'INR',
            },
            binding: 'profile',
          );
          transaction.update(reference, {
            ...sealed,
            'encryptionState': raw?['encryptionState'] ?? 'active',
            'updatedAt': FieldValue.serverTimestamp(),
          });
        } else {
          transaction.update(reference, {
            'username': draft.username,
            'nickname': draft.nickname,
            'updatedAt': FieldValue.serverTimestamp(),
          });
        }
      }),
    );
  }

  @override
  HomeViewModel homeFor(String uid) {
    final repository = _FirebaseHomeRepository(
      uid,
      _profile(uid),
      _wallet(uid),
      _requests,
      e2ee,
      _codec,
    );
    return HomeViewModel(wallet: repository, profile: repository);
  }
}

class _FirebaseHomeRepository implements WalletRepository, ProfileRepository {
  const _FirebaseHomeRepository(
    this._uid,
    this._profile,
    this._wallet,
    this._requests,
    this._e2ee,
    this._codec,
  );

  final String _uid;
  final FirestoreRequests _requests;
  final DocumentReference<Map<String, dynamic>> _profile;
  final DocumentReference<Map<String, dynamic>> _wallet;
  final E2eeSessionController? _e2ee;
  final E2eeDocumentCodec _codec;

  @override
  Future<String?> readNickname() => _requests.read(() async {
    final data = (await _profile.get(const GetOptions(source: Source.server)))
        .data();
    if (data?['schemaVersion'] == e2eeSchemaVersion) {
      final keyring = _e2ee?.keyring;
      if (keyring == null || keyring.isDisposed || keyring.uid != _uid) {
        throw const E2eeFailure(
          E2eeFailureCode.missingKey,
          'Unlock encryption keys to view your profile.',
        );
      }
      final plain = await _codec.decryptDocument(
        keyring: keyring,
        domain: E2eeDomain.profile,
        recordType: E2eeRecordType.profile,
        docId: _uid,
        data: data!,
        binding: 'profile',
      );
      final nickname = plain['nickname'];
      if (nickname is! String) throw const FormatException('Invalid profile.');
      return nickname;
    }
    final nickname = data?['nickname'];
    if (nickname is! String) throw const FormatException('Invalid profile.');
    return nickname;
  });

  @override
  Future<WalletBalance?> readBalance() => _requests.read(() async {
    const server = GetOptions(source: Source.server);
    final snapshot = await _wallet.get(server);
    final data = snapshot.data();
    final schema = data?['schemaVersion'];
    List<DocumentSnapshot<Map<String, dynamic>>> archivedDocs = const [];
    if (schema == 2 || schema == e2eeSchemaVersion) {
      final arch = await _profile
          .collection('archivedWallets')
          .orderBy('archivedAt', descending: true)
          .limit(100)
          .get(server);
      archivedDocs = arch.docs;
    }
    return decodeAnyFirestoreWalletBalance(
      snapshot,
      archivedSnapshots: archivedDocs,
      keyring: _e2ee?.keyring,
      codec: _codec,
    );
  });
}
