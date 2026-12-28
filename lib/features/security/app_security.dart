import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum AutoLockDuration {
  immediately(0, 'Immediately'),
  seconds30(30, 'After 30 seconds'),
  minute1(60, 'After 1 minute'),
  minutes5(300, 'After 5 minutes'),
  minutes15(900, 'After 15 minutes');

  const AutoLockDuration(this.seconds, this.label);

  final int seconds;
  final String label;

  Duration get duration => Duration(seconds: seconds);

  static AutoLockDuration fromSeconds(int? seconds) => values.firstWhere(
    (item) => item.seconds == seconds,
    orElse: () => AutoLockDuration.minute1,
  );
}

enum BiometricPromptOutcome {
  succeeded,
  cancelled,
  lockedOut,
  enrollmentChanged,
  noneEnrolled,
  pinRequired,
  disabled,
  unavailable,
  failed;

  static BiometricPromptOutcome fromWire(String? raw) => switch (raw) {
    'succeeded' => succeeded,
    'cancelled' => cancelled,
    'locked_out' => lockedOut,
    'enrollment_changed' => enrollmentChanged,
    'none_enrolled' => noneEnrolled,
    'pin_required' => pinRequired,
    'disabled' => disabled,
    'unavailable' => unavailable,
    _ => failed,
  };
}

class AppSecurityState {
  const AppSecurityState({
    required this.supported,
    required this.enrolled,
    required this.hasPin,
    required this.appLockEnabled,
    required this.biometricsEnabled,
    required this.setupPrompted,
    required this.autoLock,
    required this.hideAppPreview,
    required this.failedAttempts,
    required this.lockoutRemainingSeconds,
    required this.biometricInvalidated,
  });

  const AppSecurityState.initial({
    this.supported = false,
    this.enrolled = false,
  }) : hasPin = false,
       appLockEnabled = false,
       biometricsEnabled = false,
       setupPrompted = false,
       autoLock = AutoLockDuration.minute1,
       hideAppPreview = true,
       failedAttempts = 0,
       lockoutRemainingSeconds = 0,
       biometricInvalidated = false;

  final bool supported;
  final bool enrolled;
  final bool hasPin;
  final bool appLockEnabled;
  final bool biometricsEnabled;
  final bool setupPrompted;
  final AutoLockDuration autoLock;
  final bool hideAppPreview;
  final int failedAttempts;
  final int lockoutRemainingSeconds;
  final bool biometricInvalidated;

  bool get canUseBiometricsForUnlock =>
      appLockEnabled &&
      hasPin &&
      biometricsEnabled &&
      supported &&
      enrolled &&
      !biometricInvalidated;

  AppSecurityState copyWith({
    bool? supported,
    bool? enrolled,
    bool? hasPin,
    bool? appLockEnabled,
    bool? biometricsEnabled,
    bool? setupPrompted,
    AutoLockDuration? autoLock,
    bool? hideAppPreview,
    int? failedAttempts,
    int? lockoutRemainingSeconds,
    bool? biometricInvalidated,
  }) => AppSecurityState(
    supported: supported ?? this.supported,
    enrolled: enrolled ?? this.enrolled,
    hasPin: hasPin ?? this.hasPin,
    appLockEnabled: appLockEnabled ?? this.appLockEnabled,
    biometricsEnabled: biometricsEnabled ?? this.biometricsEnabled,
    setupPrompted: setupPrompted ?? this.setupPrompted,
    autoLock: autoLock ?? this.autoLock,
    hideAppPreview: hideAppPreview ?? this.hideAppPreview,
    failedAttempts: failedAttempts ?? this.failedAttempts,
    lockoutRemainingSeconds:
        lockoutRemainingSeconds ?? this.lockoutRemainingSeconds,
    biometricInvalidated: biometricInvalidated ?? this.biometricInvalidated,
  );

  factory AppSecurityState.fromMap(Map<Object?, Object?> map) {
    final autoLockRaw = map['autoLockSeconds'];
    final failedRaw = map['failedAttempts'];
    final lockoutRaw = map['lockoutRemainingSeconds'];
    return AppSecurityState(
      supported: map['supported'] == true,
      enrolled: map['enrolled'] == true,
      hasPin: map['hasPin'] == true,
      appLockEnabled: map['appLockEnabled'] == true,
      biometricsEnabled: map['biometricsEnabled'] == true,
      setupPrompted: map['setupPrompted'] == true,
      autoLock: AutoLockDuration.fromSeconds(
        autoLockRaw is num ? autoLockRaw.toInt() : null,
      ),
      hideAppPreview: map['hideAppPreview'] != false,
      failedAttempts: failedRaw is num ? failedRaw.toInt() : 0,
      lockoutRemainingSeconds: lockoutRaw is num ? lockoutRaw.toInt() : 0,
      biometricInvalidated: map['biometricInvalidated'] == true,
    );
  }
}

class PinVerificationResult {
  const PinVerificationResult({
    required this.verified,
    required this.failedAttempts,
    required this.lockoutRemainingSeconds,
  });

  final bool verified;
  final int failedAttempts;
  final int lockoutRemainingSeconds;
}

class AppSecurityFailure implements Exception {
  const AppSecurityFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

bool isValidPinFormat(String pin) => RegExp(r'^\d{6}$').hasMatch(pin);

String formatCooldownLabel(int totalSeconds) {
  final clamped = totalSeconds < 0 ? 0 : totalSeconds;
  final minutes = clamped ~/ 60;
  final seconds = clamped % 60;
  if (minutes > 0) {
    return '${minutes}m ${seconds.toString().padLeft(2, '0')}s';
  }
  return '${seconds}s';
}

abstract interface class AppSecurityRepository {
  Future<AppSecurityState> status(String scope, String uid);
  Future<AppSecurityState> markSetupSkipped(String scope, String uid);
  Future<AppSecurityState> setupPin(String scope, String uid, String pin);
  Future<PinVerificationResult> verifyPin(String scope, String uid, String pin);
  Future<AppSecurityState> resetPinAfterRecovery(
    String scope,
    String uid,
    String newPin,
  );
  Future<AppSecurityState> setAppLockEnabled(
    String scope,
    String uid,
    bool enabled,
  );
  Future<AppSecurityState> disableBiometrics(String scope, String uid);
  Future<BiometricPromptOutcome> authenticateBiometrics(
    String scope,
    String uid, {
    required bool enabling,
    required String title,
    required String subtitle,
  });
  Future<AppSecurityState> setAutoLockSeconds(
    String scope,
    String uid,
    int seconds,
  );
  Future<AppSecurityState> setHideAppPreview(
    String scope,
    String uid,
    bool hide,
  );
  Future<void> applyWindowPrivacy({required bool secured});
  Future<void> cancelBiometrics();
  Future<void> clearScope(String scope, String uid);
  Future<void> clearAllMockForTestingReset();
}

class AndroidAppSecurityRepository implements AppSecurityRepository {
  const AndroidAppSecurityRepository();

  static const _channel = MethodChannel('trackx/app-security');

  Future<AppSecurityState> _invokeState(
    String method,
    String scope,
    String uid, [
    Map<String, Object?> extras = const {},
  ]) async {
    try {
      final map = await _channel
          .invokeMapMethod<Object?, Object?>(method, {
            'scope': scope,
            'uid': uid,
            ...extras,
          })
          .timeout(const Duration(seconds: 10));
      if (map == null) {
        throw const AppSecurityFailure(
          'Security status is unavailable on this device.',
        );
      }
      return AppSecurityState.fromMap(map);
    } on PlatformException catch (error) {
      throw AppSecurityFailure(
        error.message ?? 'Could not update application security.',
      );
    } on TimeoutException {
      throw const AppSecurityFailure(
        'Checking app security timed out. Try again.',
      );
    } on MissingPluginException {
      return const AppSecurityState.initial(supported: false, enrolled: false);
    }
  }

  @override
  Future<AppSecurityState> status(String scope, String uid) =>
      _invokeState('status', scope, uid);

  @override
  Future<AppSecurityState> markSetupSkipped(String scope, String uid) =>
      _invokeState('markSetupSkipped', scope, uid);

  @override
  Future<AppSecurityState> setupPin(String scope, String uid, String pin) =>
      _invokeState('setupPin', scope, uid, {'pin': pin});

  @override
  Future<PinVerificationResult> verifyPin(
    String scope,
    String uid,
    String pin,
  ) async {
    try {
      final map = await _channel.invokeMapMethod<Object?, Object?>(
        'verifyPin',
        {'scope': scope, 'uid': uid, 'pin': pin},
      );
      final failedRaw = map?['failedAttempts'];
      final lockoutRaw = map?['lockoutRemainingSeconds'];
      return PinVerificationResult(
        verified: map?['verified'] == true,
        failedAttempts: failedRaw is num ? failedRaw.toInt() : 0,
        lockoutRemainingSeconds: lockoutRaw is num ? lockoutRaw.toInt() : 0,
      );
    } on PlatformException catch (error) {
      throw AppSecurityFailure(error.message ?? 'Could not verify PIN.');
    } on MissingPluginException {
      return const PinVerificationResult(
        verified: false,
        failedAttempts: 0,
        lockoutRemainingSeconds: 0,
      );
    }
  }

  @override
  Future<AppSecurityState> resetPinAfterRecovery(
    String scope,
    String uid,
    String newPin,
  ) => _invokeState('resetPinAfterRecovery', scope, uid, {'pin': newPin});

  @override
  Future<AppSecurityState> setAppLockEnabled(
    String scope,
    String uid,
    bool enabled,
  ) => _invokeState('setAppLockEnabled', scope, uid, {'enabled': enabled});

  @override
  Future<AppSecurityState> disableBiometrics(String scope, String uid) =>
      _invokeState('disableBiometrics', scope, uid);

  @override
  Future<BiometricPromptOutcome> authenticateBiometrics(
    String scope,
    String uid, {
    required bool enabling,
    required String title,
    required String subtitle,
  }) async {
    try {
      final map = await _channel.invokeMapMethod<Object?, Object?>(
        'authenticateBiometrics',
        {
          'scope': scope,
          'uid': uid,
          'enabling': enabling,
          'title': title,
          'subtitle': subtitle,
        },
      );
      return BiometricPromptOutcome.fromWire(map?['status'] as String?);
    } on PlatformException {
      return BiometricPromptOutcome.unavailable;
    } on MissingPluginException {
      return BiometricPromptOutcome.unavailable;
    }
  }

  @override
  Future<AppSecurityState> setAutoLockSeconds(
    String scope,
    String uid,
    int seconds,
  ) => _invokeState('setAutoLockSeconds', scope, uid, {'seconds': seconds});

  @override
  Future<AppSecurityState> setHideAppPreview(
    String scope,
    String uid,
    bool hide,
  ) => _invokeState('setHideAppPreview', scope, uid, {'hide': hide});

  @override
  Future<void> applyWindowPrivacy({required bool secured}) async {
    try {
      await _channel.invokeMethod<void>('applyWindowPrivacy', {
        'secured': secured,
      });
    } on MissingPluginException {
      // Host widget tests do not host Android Window flags.
    } on PlatformException {
      // Non-fatal fallback.
    }
  }

  @override
  Future<void> cancelBiometrics() async {
    try {
      await _channel.invokeMethod<void>('cancelBiometrics');
    } on MissingPluginException {
      // Host widget tests do not host BiometricPrompt.
    } on PlatformException {
      // Best-effort cancellation.
    }
  }

  @override
  Future<void> clearScope(String scope, String uid) async {
    try {
      await _channel.invokeMethod<void>('clearScope', {
        'scope': scope,
        'uid': uid,
      });
    } on MissingPluginException {
      // Host widget tests do not host Android channels.
    } on PlatformException {
      // Best-effort account cleanup.
    }
  }

  @override
  Future<void> clearAllMockForTestingReset() async {
    try {
      await _channel.invokeMethod<void>('clearAllMockForTestingReset');
    } on MissingPluginException {
      // Host widget tests do not host Android channels.
    } on PlatformException {
      // Best-effort reset.
    }
  }
}

class _StoredSecurityEntry {
  String? salt;
  String? verifier;
  bool appLockEnabled = false;
  bool biometricsEnabled = false;
  bool setupPrompted = false;
  int autoLockSeconds = 60;
  bool hideAppPreview = true;
  int failedAttempts = 0;
  int remainingCooldownMs = 0;
  DateTime? lastTick;
  bool biometricInvalidated = false;

  bool get hasPin => salt != null && verifier != null;
}

/// Deterministic repository used in unit, widget, and failure-injection tests.
class InMemoryAppSecurityRepository implements AppSecurityRepository {
  InMemoryAppSecurityRepository({
    DateTime Function()? clock,
    this.biometricSupported = true,
    this.biometricEnrolled = true,
    this.nextBiometricOutcome = BiometricPromptOutcome.succeeded,
  }) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  bool biometricSupported;
  bool biometricEnrolled;
  BiometricPromptOutcome nextBiometricOutcome;
  bool lastWindowPrivacySecured = false;
  int biometricCancelCount = 0;

  final Map<String, _StoredSecurityEntry> _entries = {};
  final Random _random = Random(42);

  _StoredSecurityEntry _entryFor(String scope, String uid) =>
      _entries.putIfAbsent('$scope:$uid', _StoredSecurityEntry.new);

  /// Exposes raw stored fields in tests to verify no plaintext PIN exists.
  String? debugRawStoredRecord(String scope, String uid) {
    final e = _entryFor(scope, uid);
    return jsonEncode({
      'salt': e.salt,
      'verifier': e.verifier,
      'appLockEnabled': e.appLockEnabled,
      'biometricsEnabled': e.biometricsEnabled,
      'setupPrompted': e.setupPrompted,
      'autoLockSeconds': e.autoLockSeconds,
      'hideAppPreview': e.hideAppPreview,
      'failedAttempts': e.failedAttempts,
      'remainingCooldownMs': e.remainingCooldownMs,
    });
  }

  /// Simulates biometric enrollment mutation on device.
  void simulateBiometricEnrollmentChange(String scope, String uid) {
    final e = _entryFor(scope, uid);
    if (e.biometricsEnabled) {
      e.biometricsEnabled = false;
      e.biometricInvalidated = true;
    }
  }

  String _hashPin(String pin, String salt) {
    var bytes = utf8.encode('$salt:$pin:trackx-test-kdf');
    for (var round = 0; round < 32; round++) {
      var acc = 0x811c9dc5;
      for (final b in bytes) {
        acc ^= b;
        acc = (acc * 0x01000193) & 0xffffffff;
      }
      bytes = utf8.encode('$acc:$salt:${bytes.length}');
    }
    return base64Encode(bytes);
  }

  void _settleCooldown(_StoredSecurityEntry e) {
    if (e.remainingCooldownMs <= 0) {
      e.lastTick = _clock();
      return;
    }
    final now = _clock();
    final previous = e.lastTick ?? now;
    final elapsedMs = max(0, now.difference(previous).inMilliseconds);
    e.remainingCooldownMs = max(0, e.remainingCooldownMs - elapsedMs);
    e.lastTick = now;
  }

  int _cooldownMsForAttempts(int attempts) {
    if (attempts < 5) return 0;
    return switch (attempts) {
      5 => 30000,
      6 => 60000,
      7 => 300000,
      _ => 900000,
    };
  }

  AppSecurityState _toState(_StoredSecurityEntry e) {
    _settleCooldown(e);
    if (e.biometricsEnabled &&
        (!biometricSupported || !biometricEnrolled || !e.hasPin)) {
      e.biometricsEnabled = false;
      e.biometricInvalidated = e.hasPin;
    }
    return AppSecurityState(
      supported: biometricSupported,
      enrolled: biometricSupported && biometricEnrolled,
      hasPin: e.hasPin,
      appLockEnabled: e.hasPin && e.appLockEnabled,
      biometricsEnabled:
          e.hasPin &&
          e.biometricsEnabled &&
          biometricSupported &&
          biometricEnrolled,
      setupPrompted: e.setupPrompted,
      autoLock: AutoLockDuration.fromSeconds(e.autoLockSeconds),
      hideAppPreview: e.hideAppPreview,
      failedAttempts: e.failedAttempts,
      lockoutRemainingSeconds: (e.remainingCooldownMs + 999) ~/ 1000,
      biometricInvalidated: e.biometricInvalidated,
    );
  }

  @override
  Future<AppSecurityState> status(String scope, String uid) async =>
      _toState(_entryFor(scope, uid));

  @override
  Future<AppSecurityState> markSetupSkipped(String scope, String uid) async {
    final e = _entryFor(scope, uid);
    e.setupPrompted = true;
    return _toState(e);
  }

  @override
  Future<AppSecurityState> setupPin(
    String scope,
    String uid,
    String pin,
  ) async {
    if (!isValidPinFormat(pin)) {
      throw const AppSecurityFailure('PIN must contain 6 digits.');
    }
    final e = _entryFor(scope, uid);
    final salt = List<int>.generate(16, (_) => _random.nextInt(256));
    e
      ..salt = base64Encode(salt)
      ..verifier = _hashPin(pin, base64Encode(salt))
      ..appLockEnabled = true
      ..setupPrompted = true
      ..failedAttempts = 0
      ..remainingCooldownMs = 0
      ..lastTick = _clock();
    return _toState(e);
  }

  @override
  Future<PinVerificationResult> verifyPin(
    String scope,
    String uid,
    String pin,
  ) async {
    final e = _entryFor(scope, uid);
    _settleCooldown(e);
    if (!e.hasPin) {
      return const PinVerificationResult(
        verified: false,
        failedAttempts: 0,
        lockoutRemainingSeconds: 0,
      );
    }
    if (e.remainingCooldownMs > 0) {
      return PinVerificationResult(
        verified: false,
        failedAttempts: e.failedAttempts,
        lockoutRemainingSeconds: (e.remainingCooldownMs + 999) ~/ 1000,
      );
    }
    final candidate = _hashPin(pin, e.salt!);
    if (isValidPinFormat(pin) && candidate == e.verifier) {
      e
        ..failedAttempts = 0
        ..remainingCooldownMs = 0
        ..lastTick = _clock();
      return const PinVerificationResult(
        verified: true,
        failedAttempts: 0,
        lockoutRemainingSeconds: 0,
      );
    }
    e.failedAttempts += 1;
    e.remainingCooldownMs = _cooldownMsForAttempts(e.failedAttempts);
    e.lastTick = _clock();
    return PinVerificationResult(
      verified: false,
      failedAttempts: e.failedAttempts,
      lockoutRemainingSeconds: (e.remainingCooldownMs + 999) ~/ 1000,
    );
  }

  @override
  Future<AppSecurityState> resetPinAfterRecovery(
    String scope,
    String uid,
    String newPin,
  ) => setupPin(scope, uid, newPin);

  @override
  Future<AppSecurityState> setAppLockEnabled(
    String scope,
    String uid,
    bool enabled,
  ) async {
    final e = _entryFor(scope, uid);
    if (enabled && !e.hasPin) {
      throw const AppSecurityFailure('Set up a 6-digit PIN first.');
    }
    if (enabled) {
      e
        ..appLockEnabled = true
        ..setupPrompted = true;
    } else {
      e
        ..appLockEnabled = false
        ..biometricsEnabled = false
        ..biometricInvalidated = false
        ..failedAttempts = 0
        ..remainingCooldownMs = 0;
    }
    return _toState(e);
  }

  @override
  Future<AppSecurityState> disableBiometrics(String scope, String uid) async {
    final e = _entryFor(scope, uid);
    e
      ..biometricsEnabled = false
      ..biometricInvalidated = false;
    return _toState(e);
  }

  @override
  Future<BiometricPromptOutcome> authenticateBiometrics(
    String scope,
    String uid, {
    required bool enabling,
    required String title,
    required String subtitle,
  }) async {
    final e = _entryFor(scope, uid);
    if (!biometricSupported) return BiometricPromptOutcome.unavailable;
    if (!biometricEnrolled) return BiometricPromptOutcome.noneEnrolled;
    if (!e.hasPin) return BiometricPromptOutcome.pinRequired;
    if (!enabling && !e.biometricsEnabled) {
      return e.biometricInvalidated
          ? BiometricPromptOutcome.enrollmentChanged
          : BiometricPromptOutcome.disabled;
    }
    if (nextBiometricOutcome == BiometricPromptOutcome.enrollmentChanged) {
      e
        ..biometricsEnabled = false
        ..biometricInvalidated = true;
      return BiometricPromptOutcome.enrollmentChanged;
    }
    if (nextBiometricOutcome == BiometricPromptOutcome.succeeded) {
      if (enabling) {
        e
          ..appLockEnabled = true
          ..biometricsEnabled = true
          ..setupPrompted = true
          ..biometricInvalidated = false;
      } else {
        e
          ..failedAttempts = 0
          ..remainingCooldownMs = 0
          ..biometricInvalidated = false;
      }
    }
    return nextBiometricOutcome;
  }

  @override
  Future<AppSecurityState> setAutoLockSeconds(
    String scope,
    String uid,
    int seconds,
  ) async {
    final e = _entryFor(scope, uid);
    e.autoLockSeconds = seconds;
    return _toState(e);
  }

  @override
  Future<AppSecurityState> setHideAppPreview(
    String scope,
    String uid,
    bool hide,
  ) async {
    final e = _entryFor(scope, uid);
    e.hideAppPreview = hide;
    return _toState(e);
  }

  @override
  Future<void> applyWindowPrivacy({required bool secured}) async {
    lastWindowPrivacySecured = secured;
  }

  @override
  Future<void> cancelBiometrics() async {
    biometricCancelCount += 1;
  }

  @override
  Future<void> clearScope(String scope, String uid) async {
    _entries.remove('$scope:$uid');
    lastWindowPrivacySecured = false;
  }

  @override
  Future<void> clearAllMockForTestingReset() async {
    _entries.removeWhere((key, _) => key.startsWith('mock:'));
    lastWindowPrivacySecured = false;
  }
}

class AppSecurityController extends ChangeNotifier {
  AppSecurityController({required this.repository, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppSecurityRepository repository;
  final DateTime Function() _clock;

  String? _scope;
  String? _uid;
  bool _initialized = false;
  bool _loading = false;
  String? _error;
  AppSecurityState _state = const AppSecurityState.initial();
  bool _locked = false;
  bool _unlockedOnceInSession = false;
  DateTime? _backgroundedAt;
  bool _biometricInFlight = false;
  int _bindGeneration = 0;

  String? get scope => _scope;
  String? get uid => _uid;
  bool get initialized => _initialized;
  bool get loading => _loading;
  String? get error => _error;
  AppSecurityState get state => _state;
  bool get biometricInFlight => _biometricInFlight;

  bool get requiresFirstTimeSetup =>
      _uid != null &&
      _initialized &&
      !_state.setupPrompted &&
      !_state.appLockEnabled &&
      !_state.hasPin;

  bool get isLocked =>
      _uid != null && _initialized && _state.appLockEnabled && _locked;

  bool get hideContentBeforeInitialUnlock =>
      _uid != null &&
      (!_initialized || (_state.appLockEnabled && !_unlockedOnceInSession));

  bool get _shouldSecureWindow =>
      _uid != null &&
      _initialized &&
      _state.appLockEnabled &&
      (_locked || _state.hideAppPreview);

  Future<void> _syncWindowPrivacy() =>
      repository.applyWindowPrivacy(secured: _shouldSecureWindow);

  Future<void> bindAccount(String scope, String uid) async {
    if (_scope == scope && _uid == uid && (_initialized || _loading)) {
      return;
    }
    final gen = ++_bindGeneration;
    await repository.cancelBiometrics();
    _scope = scope;
    _uid = uid;
    _initialized = false;
    _loading = true;
    _error = null;
    _locked = false;
    _unlockedOnceInSession = false;
    _backgroundedAt = null;
    _biometricInFlight = false;
    notifyListeners();

    try {
      final loaded = await repository.status(scope, uid);
      if (_bindGeneration != gen || _scope != scope || _uid != uid) return;
      _state = loaded;
      _initialized = true;
      _loading = false;
      _locked = loaded.appLockEnabled;
      _unlockedOnceInSession = !loaded.appLockEnabled;
      notifyListeners();
      await _syncWindowPrivacy();
    } on AppSecurityFailure catch (failure) {
      if (_bindGeneration != gen) return;
      _loading = false;
      _error = failure.message;
      notifyListeners();
    } on Exception {
      if (_bindGeneration != gen) return;
      _loading = false;
      _error = 'TrackX couldn’t check your app security settings.';
      notifyListeners();
    }
  }

  Future<void> retryBind() async {
    final s = _scope;
    final u = _uid;
    if (s == null || u == null) return;
    _initialized = false;
    _loading = false;
    await bindAccount(s, u);
  }

  Future<void> refreshStatus() async {
    final s = _scope;
    final u = _uid;
    if (s == null || u == null) return;
    final loaded = await repository.status(s, u);
    if (_scope != s || _uid != u) return;
    _state = loaded;
    notifyListeners();
    await _syncWindowPrivacy();
  }

  Future<void> unbindAccount() async {
    _bindGeneration++;
    await repository.cancelBiometrics();
    _scope = null;
    _uid = null;
    _initialized = false;
    _loading = false;
    _error = null;
    _state = const AppSecurityState.initial();
    _locked = false;
    _unlockedOnceInSession = false;
    _backgroundedAt = null;
    _biometricInFlight = false;
    notifyListeners();
    await repository.applyWindowPrivacy(secured: false);
  }

  Future<void> clearAccountSecurity(String scope, String uid) async {
    if (_scope == scope && _uid == uid) {
      await unbindAccount();
    }
    await repository.clearScope(scope, uid);
  }

  void onLifecycleState(AppLifecycleState lifecycleState) {
    if (_uid == null || !_initialized || !_state.appLockEnabled) return;
    if (_biometricInFlight) {
      // Android displays a system biometric overlay without backgrounding the user.
      if (lifecycleState == AppLifecycleState.resumed) {
        _backgroundedAt = null;
      }
      return;
    }
    switch (lifecycleState) {
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        _backgroundedAt ??= _clock();
        if (_state.autoLock == AutoLockDuration.immediately && !_locked) {
          _locked = true;
          notifyListeners();
        }
        unawaited(_syncWindowPrivacy());
      case AppLifecycleState.resumed:
        final leftAt = _backgroundedAt;
        _backgroundedAt = null;
        if (!_locked &&
            (_state.autoLock == AutoLockDuration.immediately ||
                (leftAt != null &&
                    _clock().difference(leftAt) >= _state.autoLock.duration))) {
          _locked = true;
          notifyListeners();
        }
        unawaited(refreshStatus());
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  void lockNow() {
    if (_uid == null || !_initialized || !_state.appLockEnabled || _locked) {
      return;
    }
    _backgroundedAt = null;
    _locked = true;
    notifyListeners();
    unawaited(_syncWindowPrivacy());
  }

  Future<void> skipFirstTimeSetup() async {
    final s = _scope;
    final u = _uid;
    if (s == null || u == null) return;
    final updated = await repository.markSetupSkipped(s, u);
    if (_scope != s || _uid != u) return;
    _state = updated;
    _locked = false;
    _unlockedOnceInSession = true;
    notifyListeners();
    await _syncWindowPrivacy();
  }

  Future<void> setupPinAndUnlock(String pin) async {
    final s = _scope;
    final u = _uid;
    if (s == null || u == null) return;
    final updated = await repository.setupPin(s, u, pin);
    if (_scope != s || _uid != u) return;
    _state = updated;
    _locked = false;
    _unlockedOnceInSession = true;
    _backgroundedAt = null;
    notifyListeners();
    await _syncWindowPrivacy();
  }

  Future<PinVerificationResult> verifyExistingPin(String pin) async {
    final s = _scope;
    final u = _uid;
    if (s == null || u == null) {
      return const PinVerificationResult(
        verified: false,
        failedAttempts: 0,
        lockoutRemainingSeconds: 0,
      );
    }
    final result = await repository.verifyPin(s, u, pin);
    if (_scope != s || _uid != u) return result;
    _state = _state.copyWith(
      failedAttempts: result.failedAttempts,
      lockoutRemainingSeconds: result.lockoutRemainingSeconds,
    );
    notifyListeners();
    return result;
  }

  Future<PinVerificationResult> unlockWithPin(String pin) async {
    final result = await verifyExistingPin(pin);
    if (result.verified) {
      _locked = false;
      _unlockedOnceInSession = true;
      _backgroundedAt = null;
      await refreshStatus();
    }
    return result;
  }

  Future<BiometricPromptOutcome> authenticateBiometrics({
    required bool enabling,
    String title = 'Unlock TrackX',
    String subtitle = 'Use your fingerprint or face unlock',
  }) async {
    final s = _scope;
    final u = _uid;
    if (s == null || u == null) return BiometricPromptOutcome.unavailable;
    if (_biometricInFlight) return BiometricPromptOutcome.cancelled;
    _biometricInFlight = true;
    try {
      final outcome = await repository.authenticateBiometrics(
        s,
        u,
        enabling: enabling,
        title: title,
        subtitle: subtitle,
      );
      if (_scope == s && _uid == u) {
        if (outcome == BiometricPromptOutcome.succeeded && !enabling) {
          _locked = false;
          _unlockedOnceInSession = true;
          _backgroundedAt = null;
        }
        await refreshStatus();
      }
      return outcome;
    } finally {
      _biometricInFlight = false;
    }
  }

  Future<void> recoverPinAfterReauth(String newPin) async {
    final s = _scope;
    final u = _uid;
    if (s == null || u == null) return;
    final updated = await repository.resetPinAfterRecovery(s, u, newPin);
    if (_scope != s || _uid != u) return;
    _state = updated;
    _locked = false;
    _unlockedOnceInSession = true;
    _backgroundedAt = null;
    notifyListeners();
    await _syncWindowPrivacy();
  }

  Future<void> setAppLockEnabled(bool enabled) async {
    final s = _scope;
    final u = _uid;
    if (s == null || u == null) return;
    final updated = await repository.setAppLockEnabled(s, u, enabled);
    if (_scope != s || _uid != u) return;
    _state = updated;
    if (!enabled) {
      _locked = false;
      _unlockedOnceInSession = true;
    }
    notifyListeners();
    await _syncWindowPrivacy();
  }

  Future<void> disableBiometrics() async {
    final s = _scope;
    final u = _uid;
    if (s == null || u == null) return;
    final updated = await repository.disableBiometrics(s, u);
    if (_scope != s || _uid != u) return;
    _state = updated;
    notifyListeners();
    await _syncWindowPrivacy();
  }

  Future<void> setAutoLock(AutoLockDuration duration) async {
    final s = _scope;
    final u = _uid;
    if (s == null || u == null) return;
    final updated = await repository.setAutoLockSeconds(s, u, duration.seconds);
    if (_scope != s || _uid != u) return;
    _state = updated;
    notifyListeners();
  }

  Future<void> setHideAppPreview(bool hide) async {
    final s = _scope;
    final u = _uid;
    if (s == null || u == null) return;
    final updated = await repository.setHideAppPreview(s, u, hide);
    if (_scope != s || _uid != u) return;
    _state = updated;
    notifyListeners();
    await _syncWindowPrivacy();
  }
}
