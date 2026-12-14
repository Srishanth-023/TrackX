import 'package:flutter/services.dart';

import 'wallets.dart';

abstract interface class DefaultWalletStorage {
  Future<String?> read(String scope, String uid);
  Future<void> write(String scope, String uid, String? walletId);
  Future<void> clear(String scope, String uid);
  Future<void> clearAllMockForTestingReset();
}

class AndroidDefaultWalletStorage implements DefaultWalletStorage {
  const AndroidDefaultWalletStorage();

  static const _channel = MethodChannel('trackx/transaction-preferences');

  @override
  Future<String?> read(String scope, String uid) async {
    try {
      final raw = await _channel.invokeMethod<String>('read', {
        'scope': scope,
        'uid': uid,
      });
      if (raw == null || raw.isEmpty || !isValidWalletId(raw)) return null;
      return raw;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<void> write(String scope, String uid, String? walletId) async {
    if (walletId != null && !isValidWalletId(walletId)) {
      throw ArgumentError.value(walletId, 'walletId', 'Invalid wallet ID.');
    }
    try {
      await _channel.invokeMethod<void>('write', {
        'scope': scope,
        'uid': uid,
        'walletId': walletId,
      });
    } on PlatformException {
      // Best-effort preference persistence; active session remains updated.
    } on MissingPluginException {
      // Host widget tests run without the Android channel.
    }
  }

  @override
  Future<void> clear(String scope, String uid) async {
    try {
      await _channel.invokeMethod<void>('clear', {'scope': scope, 'uid': uid});
    } on PlatformException {
      // Best-effort preference cleanup.
    } on MissingPluginException {
      // Host widget tests run without the Android channel.
    }
  }

  @override
  Future<void> clearAllMockForTestingReset() async {
    try {
      await _channel.invokeMethod<void>('clearAllMockForTestingReset');
    } on PlatformException {
      // Best-effort testing reset.
    } on MissingPluginException {
      // Host widget tests run without the Android channel.
    }
  }
}

class InMemoryDefaultWalletStorage implements DefaultWalletStorage {
  final Map<String, String> _store = {};

  String _key(String scope, String uid) => '$scope::$uid';

  @override
  Future<String?> read(String scope, String uid) async =>
      _store[_key(scope, uid)];

  @override
  Future<void> write(String scope, String uid, String? walletId) async {
    if (walletId == null) {
      _store.remove(_key(scope, uid));
      return;
    }
    if (!isValidWalletId(walletId)) {
      throw ArgumentError.value(walletId, 'walletId', 'Invalid wallet ID.');
    }
    _store[_key(scope, uid)] = walletId;
  }

  @override
  Future<void> clear(String scope, String uid) async {
    _store.remove(_key(scope, uid));
  }

  @override
  Future<void> clearAllMockForTestingReset() async {
    _store.clear();
  }
}
