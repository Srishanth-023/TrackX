import 'package:flutter/services.dart';

import 'e2ee_cloud_recovery.dart';

class AndroidBlockStoreRecoveryStore implements CloudRecoveryBackupStore {
  const AndroidBlockStoreRecoveryStore();

  static const _channel = MethodChannel('trackx/e2ee-blockstore');

  CloudRecoveryCapability _capabilityFromStatus(String? status) =>
      switch (status) {
        'supported' => CloudRecoveryCapability.supported,
        'e2ee_unavailable' => CloudRecoveryCapability.e2eeUnavailable,
        'play_services_unavailable' =>
          CloudRecoveryCapability.playServicesUnavailable,
        'store_failed' ||
        'retrieve_failed' => CloudRecoveryCapability.disabledOrFailed,
        _ => CloudRecoveryCapability.unavailable,
      };

  @override
  Future<CloudRecoveryAvailability> checkAvailability() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'checkAvailability',
      );
      if (raw == null) {
        return const CloudRecoveryAvailability(
          playServicesAvailable: false,
          e2eeAvailable: false,
          capability: CloudRecoveryCapability.unavailable,
        );
      }
      final playServices = raw['playServicesAvailable'] == true;
      final e2ee = raw['e2eeAvailable'] == true;
      return CloudRecoveryAvailability(
        playServicesAvailable: playServices,
        e2eeAvailable: e2ee,
        capability: _capabilityFromStatus(raw['status'] as String?),
      );
    } on PlatformException {
      return const CloudRecoveryAvailability(
        playServicesAvailable: false,
        e2eeAvailable: false,
        capability: CloudRecoveryCapability.unavailable,
      );
    } on MissingPluginException {
      return const CloudRecoveryAvailability(
        playServicesAvailable: false,
        e2eeAvailable: false,
        capability: CloudRecoveryCapability.unavailable,
      );
    }
  }

  @override
  Future<CloudRecoveryBackupResult> backup(CloudRecoveryRecord record) async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'storeRecovery',
        {
          'scope': record.scope,
          'uid': record.uid,
          'payload': record.toStorageJson(),
        },
      );
      if (raw == null) {
        return const CloudRecoveryBackupResult(
          saved: false,
          cloudSyncVerified: false,
          capability: CloudRecoveryCapability.unavailable,
          status: 'unavailable',
        );
      }
      return CloudRecoveryBackupResult(
        saved: raw['saved'] == true,
        cloudSyncVerified: raw['cloudSyncVerified'] == true,
        capability: _capabilityFromStatus(raw['status'] as String?),
        status: (raw['status'] as String?) ?? 'unavailable',
        bytesStored: raw['bytesStored'] as int?,
      );
    } on PlatformException {
      return const CloudRecoveryBackupResult(
        saved: false,
        cloudSyncVerified: false,
        capability: CloudRecoveryCapability.disabledOrFailed,
        status: 'store_failed',
      );
    } on MissingPluginException {
      return const CloudRecoveryBackupResult(
        saved: false,
        cloudSyncVerified: false,
        capability: CloudRecoveryCapability.unavailable,
        status: 'unavailable',
      );
    }
  }

  @override
  Future<({bool available, String status, CloudRecoveryRecord? record})>
  retrieve(String scope, String uid) async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'retrieveRecovery',
        {'scope': scope, 'uid': uid},
      );
      if (raw == null) {
        return (available: false, status: 'unavailable', record: null);
      }
      final available = raw['available'] == true;
      final status = (raw['status'] as String?) ?? 'unavailable';
      final payload = raw['payload'];
      if (payload is! String || payload.isEmpty) {
        return (available: available, status: status, record: null);
      }
      final parsed = CloudRecoveryRecord.tryParse(
        payload,
        expectedScope: scope,
        expectedUid: uid,
      );
      return (
        available: available,
        status: parsed == null ? 'corrupt' : status,
        record: parsed,
      );
    } on PlatformException {
      return (available: false, status: 'retrieve_failed', record: null);
    } on MissingPluginException {
      return (available: false, status: 'unavailable', record: null);
    }
  }

  @override
  Future<bool> delete(String scope, String uid) async {
    try {
      return await _channel.invokeMethod<bool>('deleteRecovery', {
            'scope': scope,
            'uid': uid,
          }) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<void> clearAllMockForTestingReset() async {
    try {
      await _channel.invokeMethod<bool>('clearAllMockForTestingReset');
    } on PlatformException {
      // Best-effort cleanup for testing workspace resets.
    } on MissingPluginException {
      // Host widget tests do not provide the Android channel.
    }
  }
}
