import 'dart:convert';

import 'package:flutter/services.dart';

import 'tutorial_models.dart';

abstract interface class TutorialStorage {
  Future<TutorialProgress> read(String scope, String uid);
  Future<void> write(String scope, String uid, TutorialProgress progress);
  Future<void> clear(String scope, String uid);
  Future<void> clearAllMockForTestingReset();
}

class AndroidTutorialStorage implements TutorialStorage {
  const AndroidTutorialStorage();

  static const _channel = MethodChannel('trackx/tutorial');

  @override
  Future<TutorialProgress> read(String scope, String uid) async {
    try {
      final raw = await _channel.invokeMethod<String>('read', {
        'scope': scope,
        'uid': uid,
      });
      return TutorialProgress.decode(raw);
    } on PlatformException {
      return const TutorialProgress();
    } on MissingPluginException {
      return const TutorialProgress();
    }
  }

  @override
  Future<void> write(
    String scope,
    String uid,
    TutorialProgress progress,
  ) async {
    try {
      await _channel.invokeMethod<void>('write', {
        'scope': scope,
        'uid': uid,
        'payload': jsonEncode(progress.toJson()),
      });
    } on PlatformException {
      // Best-effort tutorial persistence.
    } on MissingPluginException {
      // Host widget tests may run without the Android channel.
    }
  }

  @override
  Future<void> clear(String scope, String uid) async {
    try {
      await _channel.invokeMethod<void>('clear', {'scope': scope, 'uid': uid});
    } on PlatformException {
      // Best-effort tutorial cleanup.
    } on MissingPluginException {
      // Host widget tests may run without the Android channel.
    }
  }

  @override
  Future<void> clearAllMockForTestingReset() async {
    try {
      await _channel.invokeMethod<void>('clearAllMockForTestingReset');
    } on PlatformException {
      // Best-effort testing reset.
    } on MissingPluginException {
      // Host widget tests may run without the Android channel.
    }
  }
}

class InMemoryTutorialStorage implements TutorialStorage {
  final Map<String, TutorialProgress> _store = {};

  String _key(String scope, String uid) => '$scope::$uid';

  @override
  Future<TutorialProgress> read(String scope, String uid) async =>
      _store[_key(scope, uid)] ?? const TutorialProgress();

  @override
  Future<void> write(
    String scope,
    String uid,
    TutorialProgress progress,
  ) async {
    _store[_key(scope, uid)] = progress;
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
