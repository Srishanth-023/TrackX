import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'e2ee_cloud_recovery.dart';
import 'e2ee_crypto.dart';

class DeviceKeyRecord {
  const DeviceKeyRecord({
    required this.deviceId,
    required this.activeKeyVersion,
    required this.masterKeysByVersion,
    this.recoveryBackedUp = true,
    this.pendingRecoveryKey,
    this.passphraseConfigured = false,
    this.cloudBackupStaged = false,
  });

  final String deviceId;
  final int activeKeyVersion;
  final Map<int, Uint8List> masterKeysByVersion;
  final bool recoveryBackedUp;
  final String? pendingRecoveryKey;
  final bool passphraseConfigured;
  final bool cloudBackupStaged;

  void zeroAll() {
    for (final bytes in masterKeysByVersion.values) {
      zeroBytes(bytes);
    }
  }

  Map<String, Object?> toStorageJson() => {
    'v': 1,
    'deviceId': deviceId,
    'activeKeyVersion': activeKeyVersion,
    'recoveryBackedUp': recoveryBackedUp,
    if (pendingRecoveryKey != null && pendingRecoveryKey!.isNotEmpty)
      'pendingRecoveryKey': pendingRecoveryKey,
    if (passphraseConfigured) 'passphraseConfigured': true,
    if (cloudBackupStaged) 'cloudBackupStaged': true,
    'keys': {
      for (final entry in masterKeysByVersion.entries)
        entry.key.toString(): base64Encode(entry.value),
    },
  };

  factory DeviceKeyRecord.fromStorageJson(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic> || decoded['v'] != 1) {
      throw const E2eeFailure(
        E2eeFailureCode.invalidFormat,
        'Stored device key record is invalid.',
      );
    }
    final deviceId = decoded['deviceId'];
    final active = decoded['activeKeyVersion'];
    final keysMap = decoded['keys'];
    final backedUp = decoded['recoveryBackedUp'];
    final pendingKey = decoded['pendingRecoveryKey'];
    final passConfigured = decoded['passphraseConfigured'];
    final cloudStaged = decoded['cloudBackupStaged'];
    if (deviceId is! String ||
        !RegExp(r'^dv_[0-9a-f]{24}$').hasMatch(deviceId) ||
        active is! int ||
        active < 1 ||
        keysMap is! Map<String, dynamic>) {
      throw const E2eeFailure(
        E2eeFailureCode.invalidFormat,
        'Stored device key fields are invalid.',
      );
    }
    final parsed = <int, Uint8List>{};
    for (final entry in keysMap.entries) {
      final version = int.tryParse(entry.key);
      final b64 = entry.value;
      if (version == null || version < 1 || b64 is! String) {
        throw const E2eeFailure(
          E2eeFailureCode.invalidFormat,
          'Stored key epoch is malformed.',
        );
      }
      final bytes = base64Decode(b64);
      if (bytes.length != e2eeKeyBytes) {
        zeroBytes(bytes);
        throw const E2eeFailure(
          E2eeFailureCode.invalidKey,
          'Stored key length is invalid.',
        );
      }
      parsed[version] = bytes;
    }
    if (!parsed.containsKey(active)) {
      for (final b in parsed.values) {
        zeroBytes(b);
      }
      throw const E2eeFailure(
        E2eeFailureCode.missingKey,
        'Active master key missing on device.',
      );
    }
    return DeviceKeyRecord(
      deviceId: deviceId,
      activeKeyVersion: active,
      masterKeysByVersion: parsed,
      recoveryBackedUp: backedUp is bool ? backedUp : true,
      pendingRecoveryKey: pendingKey is String && pendingKey.isNotEmpty
          ? pendingKey
          : null,
      passphraseConfigured: passConfigured == true,
      cloudBackupStaged: cloudStaged == true,
    );
  }
}

/// Platform-agnostic interface for OS-backed hardware/Keystore/Keychain key
/// persistence (AndroidKeyStore in Kotlin now, Apple Keychain compatible).
abstract interface class DeviceKeyStorage {
  Future<DeviceKeyRecord?> read(String scope, String uid);
  Future<void> write(String scope, String uid, DeviceKeyRecord record);
  Future<void> clearScope(String scope, String uid);
  Future<void> clearAllMockForTestingReset();
}

class InMemoryDeviceKeyStorage implements DeviceKeyStorage {
  final Map<String, String> _records = {};

  String _key(String scope, String uid) => '$scope::$uid';

  @override
  Future<DeviceKeyRecord?> read(String scope, String uid) async {
    final raw = _records[_key(scope, uid)];
    if (raw == null) return null;
    return DeviceKeyRecord.fromStorageJson(raw);
  }

  @override
  Future<void> write(String scope, String uid, DeviceKeyRecord record) async {
    _records[_key(scope, uid)] = jsonEncode(record.toStorageJson());
  }

  @override
  Future<void> clearScope(String scope, String uid) async {
    _records.remove(_key(scope, uid));
  }

  @override
  Future<void> clearAllMockForTestingReset() async {
    _records.clear();
  }
}

String newDeviceId([E2eeCryptoEngine? engine]) {
  final bytes = (engine ?? E2eeCryptoEngine()).randomBytes(12);
  final id = StringBuffer('dv_');
  for (final b in bytes) {
    id.write(b.toRadixString(16).padLeft(2, '0'));
  }
  zeroBytes(bytes);
  return id.toString();
}

class AuthorizedDeviceInfo {
  const AuthorizedDeviceInfo({
    required this.deviceId,
    required this.label,
    required this.keyVersion,
    required this.revoked,
    required this.createdAt,
    this.lastSeenAt,
    this.revokedAt,
  });

  final String deviceId;
  final String label;
  final int keyVersion;
  final bool revoked;
  final DateTime? createdAt;
  final DateTime? lastSeenAt;
  final DateTime? revokedAt;
}

/// Holds the active user's in-memory E2EE keyring and derived domain keys.
/// Keys remain in memory only while the account session is active/unlocked and
/// buffers are scrubbed when locked, signed out, or switched.
class E2eeKeyring {
  E2eeKeyring({
    required this.uid,
    required this.deviceId,
    required this._activeKeyVersion,
    required Map<int, Uint8List> masterKeysByVersion,
    E2eeCryptoEngine? crypto,
  }) : _crypto = crypto ?? E2eeCryptoEngine() {
    for (final entry in masterKeysByVersion.entries) {
      _masterKeys[entry.key] = Uint8List.fromList(entry.value);
    }
    if (!_masterKeys.containsKey(_activeKeyVersion)) {
      throw const E2eeFailure(
        E2eeFailureCode.missingKey,
        'Active encryption key version is unavailable.',
      );
    }
  }

  final String uid;
  final String deviceId;
  final E2eeCryptoEngine _crypto;
  int _activeKeyVersion;
  final Map<int, Uint8List> _masterKeys = {};
  final Map<(int, E2eeDomain), Uint8List> _domainKeyCache = {};
  bool _disposed = false;

  int get activeKeyVersion => _activeKeyVersion;
  bool get isDisposed => _disposed;
  Iterable<int> get availableKeyVersions => _masterKeys.keys;

  void _requireActive() {
    if (_disposed) {
      throw const E2eeFailure(
        E2eeFailureCode.missingKey,
        'Encryption session is locked. Unlock TrackX to continue.',
      );
    }
  }

  Uint8List masterKeyFor(int keyVersion) {
    _requireActive();
    final key = _masterKeys[keyVersion];
    if (key == null) {
      throw E2eeFailure(
        E2eeFailureCode.missingKey,
        'Encryption key version v$keyVersion is unavailable on this device. Authorize this device with your recovery key.',
      );
    }
    return key;
  }

  Future<Uint8List> domainKey(E2eeDomain domain, {int? keyVersion}) async {
    _requireActive();
    final version = keyVersion ?? _activeKeyVersion;
    final cacheKey = (version, domain);
    final cached = _domainKeyCache[cacheKey];
    if (cached != null) return cached;
    final master = masterKeyFor(version);
    final derived = await _crypto.deriveDomainKey(
      masterKey: master,
      domain: domain,
      uid: uid,
      keyVersion: version,
    );
    if (_disposed) {
      zeroBytes(derived);
      throw const E2eeFailure(
        E2eeFailureCode.missingKey,
        'Encryption session was locked.',
      );
    }
    _domainKeyCache[cacheKey] = derived;
    return derived;
  }

  void addOrRotateEpoch(int keyVersion, Uint8List newMasterKey) {
    _requireActive();
    if (keyVersion <= _activeKeyVersion) {
      throw const E2eeFailure(
        E2eeFailureCode.keyVersionMismatch,
        'Rotated key version must advance monotonically.',
      );
    }
    _masterKeys[keyVersion] = Uint8List.fromList(newMasterKey);
    _activeKeyVersion = keyVersion;
  }

  DeviceKeyRecord exportDeviceRecord() {
    _requireActive();
    return DeviceKeyRecord(
      deviceId: deviceId,
      activeKeyVersion: _activeKeyVersion,
      masterKeysByVersion: {
        for (final entry in _masterKeys.entries)
          entry.key: Uint8List.fromList(entry.value),
      },
    );
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final k in _masterKeys.values) {
      zeroBytes(k);
    }
    _masterKeys.clear();
    for (final k in _domainKeyCache.values) {
      zeroBytes(k);
    }
    _domainKeyCache.clear();
  }
}

/// Manages active account E2EE state across onboarding, lock/unlock,
/// recovery authorization, key rotation, Block Store backup state, and
/// device cleanup.
class E2eeSessionController extends ChangeNotifier {
  E2eeSessionController({
    required this.storage,
    this.cloudRecovery,
    E2eeCryptoEngine? crypto,
  }) : crypto = crypto ?? E2eeCryptoEngine();

  final DeviceKeyStorage storage;
  final CloudRecoveryBackupStore? cloudRecovery;
  final E2eeCryptoEngine crypto;

  String? _scope;
  String? _uid;
  E2eeKeyring? _keyring;
  bool _hasDeviceKeys = false;
  bool _recoveryBackedUp = true;
  String? _pendingRecoveryKey;
  bool _passphraseConfigured = false;
  bool _cloudBackupStaged = false;
  CloudRecoveryCapability? _cloudCapability;

  String? get scope => _scope;
  String? get uid => _uid;
  E2eeKeyring? get keyring => _keyring;
  bool get hasDeviceKeys => _hasDeviceKeys;
  bool get isUnlocked => _keyring != null;
  bool get recoveryBackedUp => _recoveryBackedUp;
  String? get pendingRecoveryKey => _pendingRecoveryKey;
  bool get passphraseConfigured => _passphraseConfigured;
  bool get cloudBackupStaged => _cloudBackupStaged;
  CloudRecoveryCapability? get cloudCapability => _cloudCapability;
  bool get hasPendingRecoveryBackup =>
      isUnlocked && !_recoveryBackedUp && !_passphraseConfigured;

  Future<void> bindAccount(
    String scope,
    String uid, {
    bool unlock = true,
  }) async {
    if (_scope == scope && _uid == uid && _keyring != null && unlock) {
      return;
    }
    lock();
    _scope = scope;
    _uid = uid;
    final stored = await storage.read(scope, uid);
    if (_scope != scope || _uid != uid) {
      stored?.zeroAll();
      return;
    }
    _hasDeviceKeys = stored != null;
    _recoveryBackedUp = stored?.recoveryBackedUp ?? true;
    _pendingRecoveryKey = stored?.pendingRecoveryKey;
    _passphraseConfigured = stored?.passphraseConfigured ?? false;
    _cloudBackupStaged = stored?.cloudBackupStaged ?? false;
    if (stored != null && unlock) {
      _keyring = E2eeKeyring(
        uid: uid,
        deviceId: stored.deviceId,
        activeKeyVersion: stored.activeKeyVersion,
        masterKeysByVersion: stored.masterKeysByVersion,
        crypto: crypto,
      );
      stored.zeroAll();
    } else {
      stored?.zeroAll();
    }
    notifyListeners();
  }

  Future<void> unlockFromStorage() async {
    final scope = _scope;
    final uid = _uid;
    if (scope == null || uid == null || _keyring != null) return;
    final stored = await storage.read(scope, uid);
    if (_scope != scope || _uid != uid) {
      stored?.zeroAll();
      return;
    }
    _hasDeviceKeys = stored != null;
    _recoveryBackedUp = stored?.recoveryBackedUp ?? true;
    _pendingRecoveryKey = stored?.pendingRecoveryKey;
    _passphraseConfigured = stored?.passphraseConfigured ?? false;
    _cloudBackupStaged = stored?.cloudBackupStaged ?? false;
    if (stored != null) {
      _keyring = E2eeKeyring(
        uid: uid,
        deviceId: stored.deviceId,
        activeKeyVersion: stored.activeKeyVersion,
        masterKeysByVersion: stored.masterKeysByVersion,
        crypto: crypto,
      );
      stored.zeroAll();
      notifyListeners();
    }
  }

  void lock() {
    if (_keyring != null) {
      _keyring!.dispose();
      _keyring = null;
      _pendingRecoveryKey = null;
      notifyListeners();
    }
  }

  Future<void> saveUnlockedKeyring(
    String scope,
    String uid,
    E2eeKeyring keyring, {
    bool? recoveryBackedUp,
    String? pendingRecoveryKey,
    bool clearPendingRecoveryKey = false,
    bool? passphraseConfigured,
    bool? cloudBackupStaged,
  }) async {
    final wasUnbound = _scope == null && _uid == null;
    final nextBackedUp = recoveryBackedUp ?? _recoveryBackedUp;
    final nextPendingKey = clearPendingRecoveryKey
        ? null
        : (pendingRecoveryKey ?? _pendingRecoveryKey);
    final nextPassphrase = passphraseConfigured ?? _passphraseConfigured;
    final nextCloudStaged = cloudBackupStaged ?? _cloudBackupStaged;
    final base = keyring.exportDeviceRecord();
    final record = DeviceKeyRecord(
      deviceId: base.deviceId,
      activeKeyVersion: base.activeKeyVersion,
      masterKeysByVersion: base.masterKeysByVersion,
      recoveryBackedUp: nextBackedUp,
      pendingRecoveryKey: nextPendingKey,
      passphraseConfigured: nextPassphrase,
      cloudBackupStaged: nextCloudStaged,
    );
    try {
      await storage.write(scope, uid, record);
    } finally {
      record.zeroAll();
    }
    if ((_scope == scope && _uid == uid) ||
        (wasUnbound && _scope == null && _uid == null)) {
      _scope = scope;
      _uid = uid;
      if (_keyring != null && !identical(_keyring, keyring)) {
        _keyring!.dispose();
      }
      _keyring = keyring;
      _hasDeviceKeys = true;
      _recoveryBackedUp = nextBackedUp;
      _pendingRecoveryKey = nextPendingKey;
      _passphraseConfigured = nextPassphrase;
      _cloudBackupStaged = nextCloudStaged;
      notifyListeners();
    } else if (!identical(_keyring, keyring)) {
      keyring.dispose();
    }
  }

  Future<void> markRecoveryBackedUp({
    bool clearLocalRecoveryCopy = true,
  }) async {
    final kr = _keyring;
    final s = _scope;
    final u = _uid;
    if (kr == null || s == null || u == null) return;
    await saveUnlockedKeyring(
      s,
      u,
      kr,
      recoveryBackedUp: true,
      clearPendingRecoveryKey: clearLocalRecoveryCopy,
    );
  }

  Future<void> setPassphraseConfigured(bool configured) async {
    final kr = _keyring;
    final s = _scope;
    final u = _uid;
    if (kr == null || s == null || u == null) return;
    await saveUnlockedKeyring(
      s,
      u,
      kr,
      recoveryBackedUp: _recoveryBackedUp || configured,
      passphraseConfigured: configured,
    );
  }

  void updateCloudAvailability(CloudRecoveryAvailability availability) {
    if (_cloudCapability == availability.capability) return;
    _cloudCapability = availability.capability;
    notifyListeners();
  }

  Future<void> recordCloudBackupResult(CloudRecoveryBackupResult result) async {
    _cloudCapability = result.capability;
    final kr = _keyring;
    final s = _scope;
    final u = _uid;
    if (kr != null &&
        s != null &&
        u != null &&
        _cloudBackupStaged != result.saved) {
      await saveUnlockedKeyring(s, u, kr, cloudBackupStaged: result.saved);
      return;
    }
    _cloudBackupStaged = result.saved;
    notifyListeners();
  }

  Future<void> setCloudBackupStaged(bool staged) async {
    final kr = _keyring;
    final s = _scope;
    final u = _uid;
    if (kr != null && s != null && u != null) {
      await saveUnlockedKeyring(s, u, kr, cloudBackupStaged: staged);
      return;
    }
    if (_cloudBackupStaged == staged) return;
    _cloudBackupStaged = staged;
    notifyListeners();
  }

  Future<void> clearCurrentAccount() async {
    final scope = _scope;
    final uid = _uid;
    lock();
    _hasDeviceKeys = false;
    _recoveryBackedUp = true;
    _pendingRecoveryKey = null;
    _passphraseConfigured = false;
    _cloudBackupStaged = false;
    _cloudCapability = null;
    _scope = null;
    _uid = null;
    if (scope != null && uid != null) {
      await storage.clearScope(scope, uid);
      await cloudRecovery?.delete(scope, uid);
    }
    notifyListeners();
  }

  Future<void> eraseAccount(String scope, String uid) async {
    if (_scope == scope && _uid == uid) {
      lock();
      _hasDeviceKeys = false;
      _recoveryBackedUp = true;
      _pendingRecoveryKey = null;
      _passphraseConfigured = false;
      _cloudBackupStaged = false;
      _cloudCapability = null;
      _scope = null;
      _uid = null;
    }
    await storage.clearScope(scope, uid);
    await cloudRecovery?.delete(scope, uid);
    notifyListeners();
  }

  @override
  void dispose() {
    lock();
    super.dispose();
  }
}
