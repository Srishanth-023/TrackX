import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/e2ee/e2ee_cloud_recovery.dart';
import '../core/e2ee/e2ee_crypto.dart';
import '../core/e2ee/e2ee_document_codec.dart';
import '../core/e2ee/e2ee_session.dart';
import '../core/firestore_requests.dart';
import '../features/ledger/ledger.dart';
import 'firebase_wallet_codec.dart';

enum AccountEncryptionMode {
  uninitialized,
  legacyPlaintext,
  migrating,
  encryptedActive,
}

class E2eeAccountStatus {
  const E2eeAccountStatus({
    required this.mode,
    this.activeKeyVersion,
    this.recoveryKeyId,
    this.migrationState,
    this.hasPassphraseRecovery = false,
  });

  final AccountEncryptionMode mode;
  final int? activeKeyVersion;
  final String? recoveryKeyId;
  final String? migrationState;
  final bool hasPassphraseRecovery;

  bool get isEncrypted =>
      mode == AccountEncryptionMode.encryptedActive ||
      mode == AccountEncryptionMode.migrating;
}

class FirebaseE2eeRepository {
  FirebaseE2eeRepository(
    this._firestore,
    this.uid, {
    required this.scope,
    required this.session,
    CloudRecoveryBackupStore? cloudRecovery,
    E2eeCryptoEngine? crypto,
    E2eeDocumentCodec? codec,
  }) : _user = _firestore.collection('users').doc(uid),
       _requests = FirestoreRequests.forDatabase(_firestore),
       _cloudRecovery = cloudRecovery ?? session.cloudRecovery,
       _crypto = crypto ?? E2eeCryptoEngine(),
       _codec = codec ?? E2eeDocumentCodec(crypto: crypto);

  final FirebaseFirestore _firestore;
  final String uid;
  final String scope;
  final E2eeSessionController session;
  final CloudRecoveryBackupStore? _cloudRecovery;
  final DocumentReference<Map<String, dynamic>> _user;
  final FirestoreRequests _requests;
  final E2eeCryptoEngine _crypto;
  final E2eeDocumentCodec _codec;

  static const GetOptions _server = GetOptions(source: Source.server);

  DocumentReference<Map<String, dynamic>> get _walletRef =>
      _user.collection('wallets').doc('current');

  DocumentReference<Map<String, dynamic>> get _envelopeRef =>
      _user.collection('encryption').doc('keyEnvelope');

  DocumentReference<Map<String, dynamic>> get _migrationRef =>
      _user.collection('encryption').doc('migration');

  CollectionReference<Map<String, dynamic>> get _devicesRef =>
      _user.collection('devices');

  Future<E2eeAccountStatus> inspectStatus() => _requests.read(() async {
    final snaps = await Future.wait([
      _user.get(_server),
      _walletRef.get(_server),
      _envelopeRef.get(_server),
      _migrationRef.get(_server),
    ]);
    final [profileSnap, walletSnap, envSnap, migSnap] = snaps;
    final profileData = profileSnap.data();
    final walletData = walletSnap.data();
    if (!profileSnap.exists && !walletSnap.exists) {
      return const E2eeAccountStatus(mode: AccountEncryptionMode.uninitialized);
    }
    if (profileSnap.exists != walletSnap.exists ||
        profileData == null ||
        walletData == null) {
      throw const LedgerFailure(
        'Your account setup is incomplete. Try again later.',
      );
    }
    final migData = migSnap.data();
    final migState = migData?['state'] as String?;
    final profileSchema = profileData['schemaVersion'];
    final walletSchema = walletData['schemaVersion'];
    KeyEnvelopeDocument? envDoc;
    if (envSnap.exists && envSnap.data() != null) {
      envDoc = KeyEnvelopeDocument.fromFirestoreMap(envSnap.data()!);
    }

    if (migSnap.exists && migState != 'complete') {
      return E2eeAccountStatus(
        mode: AccountEncryptionMode.migrating,
        activeKeyVersion: envDoc?.activeKeyVersion,
        recoveryKeyId: envDoc?.recoveryKeyId,
        migrationState: migState,
        hasPassphraseRecovery: envDoc?.hasPassphraseRecovery == true,
      );
    }
    if (profileSchema == e2eeSchemaVersion ||
        walletSchema == e2eeSchemaVersion ||
        profileData['encryptionState'] == 'active') {
      if (profileSchema != e2eeSchemaVersion ||
          walletSchema != e2eeSchemaVersion ||
          envDoc == null) {
        throw const LedgerFailure(
          'Your encrypted account state could not be verified.',
        );
      }
      return E2eeAccountStatus(
        mode: AccountEncryptionMode.encryptedActive,
        activeKeyVersion: envDoc.activeKeyVersion,
        recoveryKeyId: envDoc.recoveryKeyId,
        migrationState: migState,
        hasPassphraseRecovery: envDoc.hasPassphraseRecovery,
      );
    }
    return const E2eeAccountStatus(mode: AccountEncryptionMode.legacyPlaintext);
  });

  Future<KeyEnvelopeDocument?> fetchKeyEnvelope() => _requests.read(() async {
    final snap = await _envelopeRef.get(_server);
    final data = snap.data();
    if (!snap.exists || data == null) return null;
    return KeyEnvelopeDocument.fromFirestoreMap(data);
  });

  /// Builds an initial [KeyEnvelopeDocument], [E2eeKeyring], and formatted
  /// 256-bit recovery key. When [recoveryEntropy] is omitted, fresh CSPRNG
  /// recovery entropy is generated automatically on-device.
  Future<
    ({
      KeyEnvelopeDocument envelope,
      E2eeKeyring keyring,
      String formattedRecoveryKey,
    })
  >
  prepareNewKeyMaterial({
    Uint8List? recoveryEntropy,
    String? existingDeviceId,
  }) async {
    final ownedEntropy = recoveryEntropy == null
        ? RecoveryKeyCodec.generateEntropy()
        : null;
    final effectiveEntropy = recoveryEntropy ?? ownedEntropy!;
    final mek = _crypto.generateMasterKey();
    try {
      final formatted = RecoveryKeyCodec.encode(effectiveEntropy);
      final slot = await _crypto.wrapMekWithRecoveryKey(
        recoveryEntropy: effectiveEntropy,
        masterKey: mek,
        uid: uid,
        keyVersion: 1,
      );
      final keyId = await _crypto.deriveRecoveryKeyId(
        recoveryEntropy: effectiveEntropy,
        uid: uid,
      );
      final envelope = KeyEnvelopeDocument(
        schemaVersion: 1,
        encryptionVersion: e2eeEncryptionVersion,
        activeKeyVersion: 1,
        recoveryKeyId: keyId,
        slots: {1: slot},
      );
      final deviceId = existingDeviceId ?? newDeviceId(_crypto);
      final keyring = E2eeKeyring(
        uid: uid,
        deviceId: deviceId,
        activeKeyVersion: 1,
        masterKeysByVersion: {1: mek},
        crypto: _crypto,
      );
      return (
        envelope: envelope,
        keyring: keyring,
        formattedRecoveryKey: formatted,
      );
    } finally {
      zeroBytes(mek);
      zeroBytes(ownedEntropy);
    }
  }

  /// Authorizes the current device using the primary 256-bit Recovery Key.
  Future<E2eeKeyring> authorizeWithRecoveryKey(
    String formattedRecoveryKey, {
    required String deviceLabel,
  }) async {
    final entropy = RecoveryKeyCodec.decode(formattedRecoveryKey);
    final unwrapped = <int, Uint8List>{};
    try {
      final env = await fetchKeyEnvelope();
      if (env == null) {
        throw const E2eeFailure(
          E2eeFailureCode.missingKey,
          'Encryption key envelope could not be found for this account.',
        );
      }
      final keyId = await _crypto.deriveRecoveryKeyId(
        recoveryEntropy: entropy,
        uid: uid,
      );
      if (keyId != env.recoveryKeyId) {
        throw const E2eeFailure(
          E2eeFailureCode.invalidKey,
          'This recovery key does not match this account.',
        );
      }
      for (final entry in env.slots.entries) {
        unwrapped[entry.key] = await _crypto.unwrapMekWithRecoveryKey(
          recoveryEntropy: entropy,
          slot: entry.value,
          uid: uid,
        );
      }
      final keyring = await _registerAuthorizedDevice(
        env: env,
        unwrappedKeys: unwrapped,
        deviceLabel: deviceLabel,
      );
      await syncCloudRecoveryBackup(
        recoveryKey: RecoveryKeyCodec.encode(entropy),
        recoveryKeyId: env.recoveryKeyId,
        activeKeyVersion: env.activeKeyVersion,
      );
      return keyring;
    } finally {
      zeroBytes(entropy);
      for (final k in unwrapped.values) {
        zeroBytes(k);
      }
    }
  }

  /// Authorizes the current device using an optional Argon2id Recovery
  /// Passphrase configured on this account.
  Future<E2eeKeyring> authorizeWithRecoveryPassphrase(
    String passphrase, {
    required String deviceLabel,
  }) async {
    if (passphrase.trim().isEmpty) {
      throw const E2eeFailure(
        E2eeFailureCode.invalidKey,
        'Enter your recovery passphrase.',
      );
    }
    final unwrapped = <int, Uint8List>{};
    try {
      final env = await fetchKeyEnvelope();
      if (env == null) {
        throw const E2eeFailure(
          E2eeFailureCode.missingKey,
          'Encryption key envelope could not be found for this account.',
        );
      }
      if (!env.hasPassphraseRecovery) {
        throw const E2eeFailure(
          E2eeFailureCode.missingKey,
          'No recovery passphrase is set for this account. Use your 14-group recovery key instead.',
        );
      }
      final params = env.passphraseKdf!;
      for (final entry in env.passphraseSlots!.entries) {
        unwrapped[entry.key] = await _crypto.unwrapMekWithPassphrase(
          passphrase: passphrase,
          slot: entry.value,
          uid: uid,
          params: params,
        );
      }
      return await _registerAuthorizedDevice(
        env: env,
        unwrappedKeys: unwrapped,
        deviceLabel: deviceLabel,
      );
    } finally {
      for (final k in unwrapped.values) {
        zeroBytes(k);
      }
    }
  }

  Future<CloudRecoveryAvailability> checkCloudBackupAvailability() async {
    final store = _cloudRecovery;
    if (store == null) {
      const unavailable = CloudRecoveryAvailability(
        playServicesAvailable: false,
        e2eeAvailable: false,
        capability: CloudRecoveryCapability.unavailable,
      );
      session.updateCloudAvailability(unavailable);
      return unavailable;
    }
    final avail = await store.checkAvailability();
    session.updateCloudAvailability(avail);
    return avail;
  }

  /// Stores recovery material into the platform E2EE backup store (e.g. Android
  /// Block Store) strictly when hardware/screen-lock E2EE is available. Never
  /// treats `saved == true` as proof that an off-device cloud backup uploaded.
  Future<CloudRecoveryBackupResult> syncCloudRecoveryBackup({
    required String recoveryKey,
    required String recoveryKeyId,
    required int activeKeyVersion,
  }) async {
    final store = _cloudRecovery;
    if (store == null) {
      const result = CloudRecoveryBackupResult(
        saved: false,
        cloudSyncVerified: false,
        capability: CloudRecoveryCapability.unavailable,
        status: 'unavailable',
      );
      await session.recordCloudBackupResult(result);
      return result;
    }
    final record = CloudRecoveryRecord(
      scope: scope,
      uid: uid,
      recoveryKeyId: recoveryKeyId,
      activeKeyVersion: activeKeyVersion,
      recoveryKey: recoveryKey,
      updatedAtMs: DateTime.now().toUtc().millisecondsSinceEpoch,
    );
    final result = await store.backup(record);
    await session.recordCloudBackupResult(result);
    return result;
  }

  /// Attempts automatic device restoration from the platform E2EE backup store
  /// after Firebase Authentication. Fails closed on missing, mismatched,
  /// corrupted, or rotated recovery credentials without replacing the MEK.
  Future<({bool restored, String status})> tryAutoRecoverFromCloudBackup({
    required String deviceLabel,
  }) async {
    final store = _cloudRecovery;
    if (store == null) {
      return (restored: false, status: 'unavailable');
    }
    final retrieved = await store.retrieve(scope, uid);
    if (!retrieved.available || retrieved.record == null) {
      return (restored: false, status: retrieved.status);
    }
    final rec = retrieved.record!;
    final unwrapped = <int, Uint8List>{};
    Uint8List? entropy;
    try {
      entropy = RecoveryKeyCodec.decode(rec.recoveryKey);
      final env = await fetchKeyEnvelope();
      if (env == null) {
        return (restored: false, status: 'missing_envelope');
      }
      final derivedId = await _crypto.deriveRecoveryKeyId(
        recoveryEntropy: entropy,
        uid: uid,
      );
      if (derivedId != rec.recoveryKeyId || derivedId != env.recoveryKeyId) {
        await store.delete(scope, uid);
        await session.setCloudBackupStaged(false);
        return (restored: false, status: 'stale_or_mismatched_key');
      }
      for (final entry in env.slots.entries) {
        unwrapped[entry.key] = await _crypto.unwrapMekWithRecoveryKey(
          recoveryEntropy: entropy,
          slot: entry.value,
          uid: uid,
        );
      }
      await _registerAuthorizedDevice(
        env: env,
        unwrappedKeys: unwrapped,
        deviceLabel: deviceLabel,
        recoveryBackedUp: env.hasPassphraseRecovery,
        pendingRecoveryKey: env.hasPassphraseRecovery ? null : rec.recoveryKey,
        clearPendingRecoveryKey: env.hasPassphraseRecovery,
        cloudBackupStaged: true,
      );
      return (restored: true, status: 'restored');
    } on E2eeFailure {
      await store.delete(scope, uid);
      await session.setCloudBackupStaged(false);
      return (restored: false, status: 'invalid_key');
    } finally {
      zeroBytes(entropy);
      for (final k in unwrapped.values) {
        zeroBytes(k);
      }
    }
  }

  Future<void> clearDeviceCloudRecoveryBackup() async {
    await _cloudRecovery?.delete(scope, uid);
    await session.setCloudBackupStaged(false);
  }

  Future<E2eeKeyring> _registerAuthorizedDevice({
    required KeyEnvelopeDocument env,
    required Map<int, Uint8List> unwrappedKeys,
    required String deviceLabel,
    bool recoveryBackedUp = true,
    String? pendingRecoveryKey,
    bool clearPendingRecoveryKey = true,
    bool cloudBackupStaged = false,
  }) async {
    final deviceId = session.keyring?.deviceId ?? newDeviceId(_crypto);
    final keyring = E2eeKeyring(
      uid: uid,
      deviceId: deviceId,
      activeKeyVersion: env.activeKeyVersion,
      masterKeysByVersion: unwrappedKeys,
      crypto: _crypto,
    );
    final encryptedDevice = await _codec.encryptDocument(
      keyring: keyring,
      domain: E2eeDomain.devices,
      recordType: E2eeRecordType.device,
      docId: deviceId,
      payload: {
        'label': deviceLabel.trim().isEmpty
            ? 'Android device'
            : deviceLabel.trim(),
      },
      binding: 'device',
      schemaVersion: 1,
    );
    await _requests.run(() async {
      final now = FieldValue.serverTimestamp();
      await _devicesRef.doc(deviceId).set({
        ...encryptedDevice,
        'deviceId': deviceId,
        'status': 'active',
        'createdAt': now,
        'lastSeenAt': now,
      });
    });
    await session.saveUnlockedKeyring(
      scope,
      uid,
      keyring,
      recoveryBackedUp: recoveryBackedUp,
      pendingRecoveryKey: pendingRecoveryKey,
      clearPendingRecoveryKey: clearPendingRecoveryKey,
      passphraseConfigured: env.hasPassphraseRecovery,
      cloudBackupStaged: cloudBackupStaged,
    );
    return keyring;
  }

  /// Checks whether this device still holds an active device record and latest
  /// key version on the server. Returns `false` if revoked.
  Future<bool> verifyCurrentDeviceActive() async {
    final keyring = session.keyring;
    if (keyring == null || keyring.isDisposed) return false;
    final snap = await _requests.read(
      () => _devicesRef.doc(keyring.deviceId).get(_server),
    );
    final data = snap.data();
    if (!snap.exists || data == null) return true;
    return data['status'] != 'revoked';
  }

  Future<List<AuthorizedDeviceInfo>> fetchAuthorizedDevices() async {
    final keyring = _requireUnlockedKeyring();
    final snap = await _requests.read(
      () => _devicesRef
          .orderBy('createdAt', descending: true)
          .limit(100)
          .get(_server),
    );
    final list = <AuthorizedDeviceInfo>[];
    for (final doc in snap.docs) {
      final data = doc.data();
      String label = 'Device';
      if (data.containsKey('encryptedPayload')) {
        try {
          final clear = await _codec.decryptDocument(
            keyring: keyring,
            domain: E2eeDomain.devices,
            recordType: E2eeRecordType.device,
            docId: doc.id,
            data: data,
            binding: 'device',
            expectedSchemaVersion: 1,
          );
          final parsed = clear['label'];
          if (parsed is String && parsed.trim().isNotEmpty) {
            label = parsed.trim();
          }
        } on E2eeFailure {
          // Device enrolled under a newer or inaccessible key epoch.
          label = 'Device (rotated key)';
        }
      }
      list.add(
        AuthorizedDeviceInfo(
          deviceId: doc.id,
          label: label,
          keyVersion: (data['keyVersion'] as int?) ?? 1,
          revoked: data['status'] == 'revoked',
          createdAt: (data['createdAt'] as Timestamp?)?.toDate().toUtc(),
          lastSeenAt: (data['lastSeenAt'] as Timestamp?)?.toDate().toUtc(),
          revokedAt: (data['revokedAt'] as Timestamp?)?.toDate().toUtc(),
        ),
      );
    }
    return list;
  }

  /// Generates a brand-new 256-bit recovery key for an already unlocked account,
  /// re-wrapping all key epochs `1..activeKeyVersion` atomically so the old
  /// recovery key can no longer unwrap any slot while preserving any configured
  /// recovery passphrase slots.
  Future<void> regenerateRecoveryKey(String newFormattedRecoveryKey) async {
    final keyring = _requireUnlockedKeyring();
    final newEntropy = RecoveryKeyCodec.decode(newFormattedRecoveryKey);
    try {
      final currentEnv = await fetchKeyEnvelope();
      final newKeyId = await _crypto.deriveRecoveryKeyId(
        recoveryEntropy: newEntropy,
        uid: uid,
      );
      final newSlots = <int, WrappedMekSlot>{};
      for (final version in keyring.availableKeyVersions) {
        newSlots[version] = await _crypto.wrapMekWithRecoveryKey(
          recoveryEntropy: newEntropy,
          masterKey: keyring.masterKeyFor(version),
          uid: uid,
          keyVersion: version,
        );
      }
      final nextEnv = KeyEnvelopeDocument(
        schemaVersion: 1,
        encryptionVersion: e2eeEncryptionVersion,
        activeKeyVersion: keyring.activeKeyVersion,
        recoveryKeyId: newKeyId,
        slots: newSlots,
        passphraseKdf: currentEnv?.passphraseKdf,
        passphraseSlots: currentEnv?.passphraseSlots,
      );
      await _requests.run(
        () => _envelopeRef.set({
          ...nextEnv.toFirestoreMap(),
          'updatedAt': FieldValue.serverTimestamp(),
        }),
      );
      await session.markRecoveryBackedUp(clearLocalRecoveryCopy: true);
      final backupRes = await syncCloudRecoveryBackup(
        recoveryKey: newFormattedRecoveryKey,
        recoveryKeyId: newKeyId,
        activeKeyVersion: keyring.activeKeyVersion,
      );
      if (!backupRes.saved) {
        await clearDeviceCloudRecoveryBackup();
      }
    } finally {
      zeroBytes(newEntropy);
    }
  }

  /// Adds or updates an optional Argon2id recovery passphrase slot on the
  /// account key envelope, wrapping all key epochs `1..activeKeyVersion`.
  Future<void> configureRecoveryPassphrase(String passphrase) async {
    final keyring = _requireUnlockedKeyring();
    final env = await fetchKeyEnvelope();
    if (env == null) {
      throw const E2eeFailure(
        E2eeFailureCode.missingKey,
        'Encryption key envelope could not be found for this account.',
      );
    }
    const params = PassphraseKdfParams();
    final passSlots = <int, WrappedMekSlot>{};
    for (final version in keyring.availableKeyVersions) {
      passSlots[version] = await _crypto.wrapMekWithPassphrase(
        passphrase: passphrase,
        masterKey: keyring.masterKeyFor(version),
        uid: uid,
        keyVersion: version,
        params: params,
      );
    }
    final nextEnv = KeyEnvelopeDocument(
      schemaVersion: 1,
      encryptionVersion: env.encryptionVersion,
      activeKeyVersion: env.activeKeyVersion,
      recoveryKeyId: env.recoveryKeyId,
      slots: env.slots,
      passphraseKdf: params,
      passphraseSlots: passSlots,
    );
    await _requests.run(
      () => _envelopeRef.set({
        ...nextEnv.toFirestoreMap(),
        'updatedAt': FieldValue.serverTimestamp(),
      }),
    );
    await session.setPassphraseConfigured(true);
  }

  /// Removes the optional Argon2id recovery passphrase while preserving the
  /// primary 256-bit recovery key slots.
  Future<void> removeRecoveryPassphrase() async {
    _requireUnlockedKeyring();
    final env = await fetchKeyEnvelope();
    if (env == null) {
      throw const E2eeFailure(
        E2eeFailureCode.missingKey,
        'Encryption key envelope could not be found for this account.',
      );
    }
    final nextEnv = KeyEnvelopeDocument(
      schemaVersion: 1,
      encryptionVersion: env.encryptionVersion,
      activeKeyVersion: env.activeKeyVersion,
      recoveryKeyId: env.recoveryKeyId,
      slots: env.slots,
    );
    await _requests.run(
      () => _envelopeRef.set({
        ...nextEnv.toFirestoreMap(),
        'updatedAt': FieldValue.serverTimestamp(),
      }),
    );
    await session.setPassphraseConfigured(false);
  }

  /// Revokes a target device, creates a new MEK epoch (`keyVersion + 1`)
  /// wrapped strictly under the verified Recovery Key (so the revoked device
  /// cannot derive the new MEK from its old `MEK`), updates `keyEnvelope`, and
  /// re-encrypts active state (`users/{uid}`, `wallets/current`, `archivedWallets`,
  /// `categories`, `debts`, `reminders`, current device doc).
  Future<int> revokeDeviceAndRotateKey({
    required String targetDeviceId,
    required String formattedRecoveryKey,
    String? recoveryPassphrase,
  }) async {
    final keyring = _requireUnlockedKeyring();
    if (targetDeviceId == keyring.deviceId) {
      throw const E2eeFailure(
        E2eeFailureCode.invalidFormat,
        'You cannot revoke the device you are currently using. Sign out or clear keys instead.',
      );
    }
    final entropy = RecoveryKeyCodec.decode(formattedRecoveryKey);
    final newMek = _crypto.generateMasterKey();
    try {
      final env = await fetchKeyEnvelope();
      if (env == null) {
        throw const E2eeFailure(
          E2eeFailureCode.missingKey,
          'Encryption key envelope is missing.',
        );
      }
      final expectedId = await _crypto.deriveRecoveryKeyId(
        recoveryEntropy: entropy,
        uid: uid,
      );
      if (expectedId != env.recoveryKeyId) {
        throw const E2eeFailure(
          E2eeFailureCode.invalidKey,
          'Recovery key did not match this account.',
        );
      }
      final nextVersion = env.activeKeyVersion + 1;
      final newSlot = await _crypto.wrapMekWithRecoveryKey(
        recoveryEntropy: entropy,
        masterKey: newMek,
        uid: uid,
        keyVersion: nextVersion,
      );
      final updatedSlots = {...env.slots, nextVersion: newSlot};

      PassphraseKdfParams? nextPassKdf;
      Map<int, WrappedMekSlot>? nextPassSlots;
      if (env.hasPassphraseRecovery &&
          recoveryPassphrase != null &&
          recoveryPassphrase.trim().isNotEmpty) {
        final verifiedPassKey = await _crypto.unwrapMekWithPassphrase(
          passphrase: recoveryPassphrase,
          slot: env.passphraseSlots![env.activeKeyVersion]!,
          uid: uid,
          params: env.passphraseKdf!,
        );
        zeroBytes(verifiedPassKey);
        nextPassKdf = env.passphraseKdf;
        nextPassSlots = {
          ...env.passphraseSlots!,
          nextVersion: await _crypto.wrapMekWithPassphrase(
            passphrase: recoveryPassphrase,
            masterKey: newMek,
            uid: uid,
            keyVersion: nextVersion,
            params: env.passphraseKdf!,
          ),
        };
      }

      final nextEnv = KeyEnvelopeDocument(
        schemaVersion: 1,
        encryptionVersion: e2eeEncryptionVersion,
        activeKeyVersion: nextVersion,
        recoveryKeyId: env.recoveryKeyId,
        slots: updatedSlots,
        passphraseKdf: nextPassKdf,
        passphraseSlots: nextPassSlots,
      );

      // Stage new epoch into a clone keyring to encrypt updated active documents.
      final stagedKeyring = E2eeKeyring(
        uid: uid,
        deviceId: keyring.deviceId,
        activeKeyVersion: keyring.activeKeyVersion,
        masterKeysByVersion: {
          for (final v in keyring.availableKeyVersions)
            v: keyring.masterKeyFor(v),
        },
        crypto: _crypto,
      )..addOrRotateEpoch(nextVersion, newMek);

      await _requests.run(
        () => _firestore.runTransaction((tx) async {
          final profileSnap = await tx.get(_user);
          final walletSnap = await tx.get(_walletRef);
          final deviceSnap = await tx.get(_devicesRef.doc(targetDeviceId));
          final selfDeviceSnap = await tx.get(
            _devicesRef.doc(keyring.deviceId),
          );

          final profilePlain = await _codec.decryptDocument(
            keyring: stagedKeyring,
            domain: E2eeDomain.profile,
            recordType: E2eeRecordType.profile,
            docId: uid,
            data: profileSnap.data()!,
            binding: 'profile',
          );
          final walletBalance = await decodeEncryptedWalletBalance(
            walletSnap,
            keyring: stagedKeyring,
            codec: _codec,
          );
          String selfLabel = 'Current device';
          if (selfDeviceSnap.exists && selfDeviceSnap.data() != null) {
            final d = await _codec.decryptDocument(
              keyring: stagedKeyring,
              domain: E2eeDomain.devices,
              recordType: E2eeRecordType.device,
              docId: keyring.deviceId,
              data: selfDeviceSnap.data()!,
              binding: 'device',
              expectedSchemaVersion: 1,
            );
            selfLabel = (d['label'] as String?) ?? selfLabel;
          }

          final nextOpId = LedgerIntent.newOperationId();
          final nextRev = walletBalance.revision + 1;
          final reencryptedProfile = await _codec.encryptDocument(
            keyring: stagedKeyring,
            domain: E2eeDomain.profile,
            recordType: E2eeRecordType.profile,
            docId: uid,
            payload: profilePlain,
            binding: 'profile',
          );
          final reencryptedWallet = await encodeEncryptedWalletFields(
            walletBalance,
            lastOperationId: nextOpId,
            revision: nextRev,
            keyring: stagedKeyring,
            codec: _codec,
          );
          final reencryptedWalletOp = await _codec.encryptDocument(
            keyring: stagedKeyring,
            domain: E2eeDomain.wallets,
            recordType: E2eeRecordType.walletOp,
            docId: nextOpId,
            payload: {'walletName': 'key_rotate', 'amountPaise': 0},
            binding:
                'act:key_rotate|w:all|exp:${walletBalance.revision}|res:$nextRev',
          );
          final reencryptedSelfDevice = await _codec.encryptDocument(
            keyring: stagedKeyring,
            domain: E2eeDomain.devices,
            recordType: E2eeRecordType.device,
            docId: keyring.deviceId,
            payload: {'label': selfLabel},
            binding: 'device',
            schemaVersion: 1,
          );

          final audit = FieldValue.serverTimestamp();
          tx.set(_envelopeRef, {
            ...nextEnv.toFirestoreMap(),
            'updatedAt': audit,
          });
          if (deviceSnap.exists) {
            tx.update(_devicesRef.doc(targetDeviceId), {
              'status': 'revoked',
              'revokedAt': audit,
            });
          }
          tx.set(_devicesRef.doc(keyring.deviceId), {
            ...reencryptedSelfDevice,
            'deviceId': keyring.deviceId,
            'status': 'active',
            'createdAt': selfDeviceSnap.data()?['createdAt'] ?? audit,
            'lastSeenAt': audit,
          });
          tx.update(_user, {
            ...reencryptedProfile,
            'encryptionState': 'active',
            'updatedAt': audit,
          });
          tx.set(_walletRef, {...reencryptedWallet, 'updatedAt': audit});
          tx.set(_user.collection('walletOps').doc(nextOpId), {
            ...reencryptedWalletOp,
            'action': 'key_rotate',
            'walletId': 'digital',
            'expectedRevision': walletBalance.revision,
            'resultRevision': nextRev,
            'createdAt': audit,
          });
        }),
      );

      // Re-encrypt smaller active metadata collections under nextVersion cleanly.
      await _reencryptSmallCollections(stagedKeyring);
      await session.saveUnlockedKeyring(
        scope,
        uid,
        stagedKeyring,
        passphraseConfigured: nextPassSlots != null,
      );
      await syncCloudRecoveryBackup(
        recoveryKey: formattedRecoveryKey,
        recoveryKeyId: env.recoveryKeyId,
        activeKeyVersion: nextVersion,
      );
      return nextVersion;
    } finally {
      zeroBytes(entropy);
      zeroBytes(newMek);
    }
  }

  Future<void> _reencryptSmallCollections(E2eeKeyring nextKeyring) async {
    Future<void> rewriteCollection({
      required String collection,
      required E2eeDomain domain,
      required E2eeRecordType recordType,
      required String Function(String docId, Map<String, dynamic> raw)
      bindingOf,
      List<String> extraFieldsToKeep = const [],
    }) async {
      final snap = await _requests.read(
        () => _user.collection(collection).limit(100).get(_server),
      );
      if (snap.docs.isEmpty) return;
      final batch = _firestore.batch();
      var count = 0;
      for (final doc in snap.docs) {
        final raw = doc.data();
        if (raw['schemaVersion'] != e2eeSchemaVersion) continue;
        final binding = bindingOf(doc.id, raw);
        final clear = await _codec.decryptDocument(
          keyring: nextKeyring,
          domain: domain,
          recordType: recordType,
          docId: doc.id,
          data: raw,
          binding: binding,
        );
        final sealed = await _codec.encryptDocument(
          keyring: nextKeyring,
          domain: domain,
          recordType: recordType,
          docId: doc.id,
          payload: clear,
          binding: binding,
        );
        final update = <String, Object?>{
          ...sealed,
          for (final k in extraFieldsToKeep)
            if (raw.containsKey(k)) k: raw[k],
          if (raw.containsKey('updatedAt'))
            'updatedAt': FieldValue.serverTimestamp(),
        };
        batch.set(doc.reference, update);
        count++;
      }
      if (count > 0) {
        await _requests.run(() => batch.commit());
      }
    }

    await rewriteCollection(
      collection: 'categories',
      domain: E2eeDomain.categories,
      recordType: E2eeRecordType.category,
      bindingOf: (_, _) => 'category',
      extraFieldsToKeep: const ['createdAt'],
    );
    await rewriteCollection(
      collection: 'reminders',
      domain: E2eeDomain.reminders,
      recordType: E2eeRecordType.reminder,
      bindingOf: (_, _) => 'reminder',
      extraFieldsToKeep: const ['createdAt'],
    );
    await rewriteCollection(
      collection: 'debts',
      domain: E2eeDomain.debts,
      recordType: E2eeRecordType.debt,
      bindingOf: (_, raw) => 'entry:${raw['entryId']}|ym:${raw['lentYm']}',
      extraFieldsToKeep: const ['lentYm', 'entryId', 'createdAt'],
    );
    await rewriteCollection(
      collection: 'archivedWallets',
      domain: E2eeDomain.wallets,
      recordType: E2eeRecordType.archivedWallet,
      bindingOf: (_, raw) => 'op:${raw['lastOperationId']}',
      extraFieldsToKeep: const ['lastOperationId', 'archivedAt'],
    );
  }

  E2eeKeyring _requireUnlockedKeyring() {
    final keyring = session.keyring;
    if (keyring == null || keyring.isDisposed || keyring.uid != uid) {
      throw const E2eeFailure(
        E2eeFailureCode.missingKey,
        'Unlock encryption keys to access your encrypted financial data.',
      );
    }
    return keyring;
  }
}
