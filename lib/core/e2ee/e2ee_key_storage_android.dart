import 'dart:convert';

import 'package:flutter/services.dart';

import 'e2ee_crypto.dart';
import 'e2ee_session.dart';

class AndroidDeviceKeyStorage implements DeviceKeyStorage {
  const AndroidDeviceKeyStorage();

  static const _channel = MethodChannel('trackx/e2ee-keys');

  @override
  Future<DeviceKeyRecord?> read(String scope, String uid) async {
    try {
      final raw = await _channel.invokeMethod<String>('read', {
        'scope': scope,
        'uid': uid,
      });
      if (raw == null || raw.isEmpty) return null;
      return DeviceKeyRecord.fromStorageJson(raw);
    } on PlatformException catch (error) {
      throw E2eeFailure(
        E2eeFailureCode.invalidFormat,
        error.message ?? 'TrackX could not unlock device encryption keys.',
      );
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<void> write(String scope, String uid, DeviceKeyRecord record) async {
    final payload = jsonEncode(record.toStorageJson());
    try {
      await _channel.invokeMethod<void>('write', {
        'scope': scope,
        'uid': uid,
        'payload': payload,
      });
    } on PlatformException catch (error) {
      throw E2eeFailure(
        E2eeFailureCode.invalidKey,
        error.message ??
            'TrackX could not save encryption keys securely on this device.',
      );
    } on MissingPluginException {
      // Desktop/host widget runner fallback when native keystore is absent.
    }
  }

  @override
  Future<void> clearScope(String scope, String uid) async {
    try {
      await _channel.invokeMethod<void>('clearScope', {
        'scope': scope,
        'uid': uid,
      });
    } on PlatformException {
      // Best-effort cleanup on sign out or account deletion.
    } on MissingPluginException {
      // Host widget tests do not provide the Android channel.
    }
  }

  @override
  Future<void> clearAllMockForTestingReset() async {
    try {
      await _channel.invokeMethod<void>('clearAllMockForTestingReset');
    } on PlatformException {
      // Best-effort cleanup in testing workspace reset.
    } on MissingPluginException {
      // Host widget tests do not provide the Android channel.
    }
  }
}
