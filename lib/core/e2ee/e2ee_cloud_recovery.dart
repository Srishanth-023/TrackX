import 'dart:convert';

import 'e2ee_crypto.dart';

enum CloudRecoveryCapability {
  supported,
  e2eeUnavailable,
  playServicesUnavailable,
  unavailable,
  disabledOrFailed,
}

class CloudRecoveryAvailability {
  const CloudRecoveryAvailability({
    required this.playServicesAvailable,
    required this.e2eeAvailable,
    required this.capability,
  });

  final bool playServicesAvailable;
  final bool e2eeAvailable;
  final CloudRecoveryCapability capability;
}

class CloudRecoveryBackupResult {
  const CloudRecoveryBackupResult({
    required this.saved,
    required this.cloudSyncVerified,
    required this.capability,
    required this.status,
    this.bytesStored,
  });

  final bool saved;

  /// Always `false` for Google Play Services Block Store because the API
  /// exposes no callback or query confirming off-device cloud upload finished.
  final bool cloudSyncVerified;
  final CloudRecoveryCapability capability;
  final String status;
  final int? bytesStored;
}

class CloudRecoveryRecord {
  const CloudRecoveryRecord({
    required this.scope,
    required this.uid,
    required this.recoveryKeyId,
    required this.activeKeyVersion,
    required this.recoveryKey,
    required this.updatedAtMs,
  });

  final String scope;
  final String uid;
  final String recoveryKeyId;
  final int activeKeyVersion;
  final String recoveryKey;
  final int updatedAtMs;

  String toStorageJson() => jsonEncode({
    'v': 1,
    'scope': scope,
    'uid': uid,
    'recoveryKeyId': recoveryKeyId,
    'activeKeyVersion': activeKeyVersion,
    'recoveryKey': recoveryKey,
    'updatedAtMs': updatedAtMs,
  });

  static CloudRecoveryRecord? tryParse(
    String raw, {
    required String expectedScope,
    required String expectedUid,
  }) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic> || decoded['v'] != 1) {
        return null;
      }
      final scope = decoded['scope'];
      final uid = decoded['uid'];
      final keyId = decoded['recoveryKeyId'];
      final active = decoded['activeKeyVersion'];
      final recoveryKey = decoded['recoveryKey'];
      final updatedAtMs = decoded['updatedAtMs'];
      if (scope != expectedScope ||
          uid != expectedUid ||
          keyId is! String ||
          !RegExp(r'^[0-9a-f]{16}$').hasMatch(keyId) ||
          active is! int ||
          active < 1 ||
          recoveryKey is! String ||
          updatedAtMs is! int) {
        return null;
      }
      final entropy = RecoveryKeyCodec.decode(recoveryKey);
      zeroBytes(entropy);
      return CloudRecoveryRecord(
        scope: scope,
        uid: uid,
        recoveryKeyId: keyId,
        activeKeyVersion: active,
        recoveryKey: recoveryKey,
        updatedAtMs: updatedAtMs,
      );
    } on FormatException {
      return null;
    } on E2eeFailure {
      return null;
    }
  }
}

/// Platform-agnostic interface for OS-backed encrypted credential backup
/// (Android Google Play Services Block Store today; future Apple iCloud Keychain
/// / equivalent iOS mechanism without coupling core E2EE to Android APIs).
abstract interface class CloudRecoveryBackupStore {
  Future<CloudRecoveryAvailability> checkAvailability();

  Future<CloudRecoveryBackupResult> backup(CloudRecoveryRecord record);

  Future<({bool available, String status, CloudRecoveryRecord? record})>
  retrieve(String scope, String uid);

  Future<bool> delete(String scope, String uid);

  Future<void> clearAllMockForTestingReset();
}

class InMemoryCloudRecoveryBackupStore implements CloudRecoveryBackupStore {
  InMemoryCloudRecoveryBackupStore({
    this.availability = const CloudRecoveryAvailability(
      playServicesAvailable: true,
      e2eeAvailable: true,
      capability: CloudRecoveryCapability.supported,
    ),
    this.shouldFailStore = false,
    this.shouldFailRetrieve = false,
  });

  CloudRecoveryAvailability availability;
  bool shouldFailStore;
  bool shouldFailRetrieve;
  final Map<String, String> _entries = {};

  String _key(String scope, String uid) => '$scope:$uid';

  String? rawEntry(String scope, String uid) => _entries[_key(scope, uid)];

  void seedCorrupt(String scope, String uid, String raw) {
    _entries[_key(scope, uid)] = raw;
  }

  @override
  Future<CloudRecoveryAvailability> checkAvailability() async => availability;

  @override
  Future<CloudRecoveryBackupResult> backup(CloudRecoveryRecord record) async {
    if (!availability.playServicesAvailable) {
      return CloudRecoveryBackupResult(
        saved: false,
        cloudSyncVerified: false,
        capability: availability.capability,
        status: 'play_services_unavailable',
      );
    }
    if (!availability.e2eeAvailable) {
      return const CloudRecoveryBackupResult(
        saved: false,
        cloudSyncVerified: false,
        capability: CloudRecoveryCapability.e2eeUnavailable,
        status: 'e2ee_unavailable',
      );
    }
    if (shouldFailStore) {
      return const CloudRecoveryBackupResult(
        saved: false,
        cloudSyncVerified: false,
        capability: CloudRecoveryCapability.disabledOrFailed,
        status: 'store_failed',
      );
    }
    final encoded = record.toStorageJson();
    _entries[_key(record.scope, record.uid)] = encoded;
    return CloudRecoveryBackupResult(
      saved: true,
      cloudSyncVerified: false,
      capability: CloudRecoveryCapability.supported,
      status: 'supported',
      bytesStored: utf8.encode(encoded).length,
    );
  }

  @override
  Future<({bool available, String status, CloudRecoveryRecord? record})>
  retrieve(String scope, String uid) async {
    if (!availability.playServicesAvailable) {
      return (
        available: false,
        status: 'play_services_unavailable',
        record: null,
      );
    }
    if (shouldFailRetrieve) {
      return (available: false, status: 'retrieve_failed', record: null);
    }
    final raw = _entries[_key(scope, uid)];
    if (raw == null) {
      return (available: true, status: 'empty', record: null);
    }
    final parsed = CloudRecoveryRecord.tryParse(
      raw,
      expectedScope: scope,
      expectedUid: uid,
    );
    return (
      available: true,
      status: parsed == null ? 'corrupt' : 'found',
      record: parsed,
    );
  }

  @override
  Future<bool> delete(String scope, String uid) async {
    return _entries.remove(_key(scope, uid)) != null;
  }

  @override
  Future<void> clearAllMockForTestingReset() async {
    _entries.clear();
  }
}
