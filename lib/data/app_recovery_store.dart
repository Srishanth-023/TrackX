import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

class StartupGuardState {
  const StartupGuardState({
    required this.consecutiveFailures,
    this.lastNativeCrash,
  });

  final int consecutiveFailures;
  final String? lastNativeCrash;

  bool get needsRecovery => consecutiveFailures >= 2 || lastNativeCrash != null;
}

class RestorableShellState {
  const RestorableShellState({
    required this.uid,
    required this.tabIndex,
    this.reportPeriod,
  });

  final String uid;
  final int tabIndex;
  final String? reportPeriod;

  Map<String, Object?> toJson() => {
    'version': 1,
    'uid': uid,
    'tabIndex': tabIndex,
    if (reportPeriod != null) 'reportPeriod': reportPeriod,
  };

  static RestorableShellState? decode(String? raw, {required String uid}) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final map = jsonDecode(raw);
      if (map is! Map<String, dynamic> || map['version'] != 1) return null;
      if (map['uid'] != uid) return null;
      final tab = map['tabIndex'];
      if (tab is! int || tab < 0 || tab > 3) return null;
      final period = map['reportPeriod'];
      if (period != null && period is! String) return null;
      return RestorableShellState(
        uid: uid,
        tabIndex: tab,
        reportPeriod: period as String?,
      );
    } on Exception {
      return null;
    }
  }
}

abstract interface class RecoveryStore {
  Future<StartupGuardState> beginStartup();
  Future<void> markHealthy();
  Future<void> resetPreferences();
  Future<RestorableShellState?> readUiState(String uid);
  Future<void> writeUiState(RestorableShellState state);
  Future<void> clearUiState();
}

class AndroidRecoveryStore implements RecoveryStore {
  const AndroidRecoveryStore();

  static const _channel = MethodChannel('trackx/recovery');

  @override
  Future<StartupGuardState> beginStartup() async {
    try {
      final result = await _channel
          .invokeMapMethod<String, dynamic>('beginStartup')
          .timeout(const Duration(seconds: 5));
      final failures = result?['consecutiveFailures'];
      final nativeCrash = result?['lastNativeCrash'];
      return StartupGuardState(
        consecutiveFailures: failures is int && failures >= 0 ? failures : 0,
        lastNativeCrash: nativeCrash is String && nativeCrash.isNotEmpty
            ? nativeCrash
            : null,
      );
    } on TimeoutException {
      return const StartupGuardState(consecutiveFailures: 0);
    } on PlatformException {
      return const StartupGuardState(consecutiveFailures: 0);
    } on MissingPluginException {
      return const StartupGuardState(consecutiveFailures: 0);
    }
  }

  @override
  Future<void> markHealthy() async {
    try {
      await _channel.invokeMethod<void>('markHealthy');
    } on PlatformException {
      // Non-critical startup marker.
    } on MissingPluginException {
      // Host widget tests do not provide the Android channel.
    }
  }

  @override
  Future<void> resetPreferences() async {
    try {
      await _channel.invokeMethod<void>('resetPreferences');
    } on PlatformException {
      // Best-effort preference recovery.
    } on MissingPluginException {
      // Host widget tests do not provide the Android channel.
    }
  }

  @override
  Future<RestorableShellState?> readUiState(String uid) async {
    try {
      final raw = await _channel.invokeMethod<String>('readUiState');
      return RestorableShellState.decode(raw, uid: uid);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<void> writeUiState(RestorableShellState state) async {
    try {
      await _channel.invokeMethod<void>(
        'writeUiState',
        jsonEncode(state.toJson()),
      );
    } on PlatformException {
      // Best-effort UI state persistence.
    } on MissingPluginException {
      // Host widget tests do not provide the Android channel.
    }
  }

  @override
  Future<void> clearUiState() async {
    try {
      await _channel.invokeMethod<void>('clearUiState');
    } on PlatformException {
      // Best-effort UI state cleanup.
    } on MissingPluginException {
      // Host widget tests do not provide the Android channel.
    }
  }
}
