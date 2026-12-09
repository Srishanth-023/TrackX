import 'package:flutter/foundation.dart';

import '../core/app_reliability.dart';
import '../features/home/home_view_model.dart';
import '../features/ledger/ledger.dart';
import '../features/onboarding/account_setup.dart';
import '../features/onboarding/auth_session.dart';
import '../features/wallets/wallets.dart';

enum MockCommitFault {
  none('Normal'),
  failBeforeWrite('Fail before write'),
  failAfterCommitUncertain('Lost response after commit'),
  conflict('Stale revision conflict');

  const MockCommitFault(this.label);
  final String label;
}

class MockFaultController extends ChangeNotifier {
  bool _networkOffline = false;
  int _slowDelayMs = 0;
  bool _failNextAuth = false;
  bool _failNextRead = false;
  MockCommitFault _nextCommitFault = MockCommitFault.none;

  bool get networkOffline => _networkOffline;
  int get slowDelayMs => _slowDelayMs;
  bool get failNextAuth => _failNextAuth;
  bool get failNextRead => _failNextRead;
  MockCommitFault get nextCommitFault => _nextCommitFault;

  set networkOffline(bool value) {
    if (_networkOffline == value) return;
    _networkOffline = value;
    TrackXDiagnostics.instance.breadcrumb('mock.fault.offline.$value');
    notifyListeners();
  }

  set slowDelayMs(int value) {
    if (_slowDelayMs == value) return;
    _slowDelayMs = value;
    TrackXDiagnostics.instance.breadcrumb('mock.fault.slow.$value');
    notifyListeners();
  }

  set failNextAuth(bool value) {
    _failNextAuth = value;
    notifyListeners();
  }

  set failNextRead(bool value) {
    _failNextRead = value;
    notifyListeners();
  }

  set nextCommitFault(MockCommitFault value) {
    _nextCommitFault = value;
    notifyListeners();
  }

  void resetAll() {
    _networkOffline = false;
    _slowDelayMs = 0;
    _failNextAuth = false;
    _failNextRead = false;
    _nextCommitFault = MockCommitFault.none;
    notifyListeners();
  }

  Future<void> delayIfConfigured() async {
    if (_slowDelayMs > 0) {
      await Future<void>.delayed(Duration(milliseconds: _slowDelayMs));
    }
  }

  bool consumeAuthFailure() {
    if (!_failNextAuth) return false;
    _failNextAuth = false;
    notifyListeners();
    return true;
  }

  bool consumeReadFailure() {
    if (!_failNextRead) return false;
    _failNextRead = false;
    notifyListeners();
    return true;
  }

  MockCommitFault consumeCommitFault() {
    final fault = _nextCommitFault;
    if (fault != MockCommitFault.none) {
      _nextCommitFault = MockCommitFault.none;
      notifyListeners();
    }
    return fault;
  }
}

class FaultInjectingAuthRepository implements AuthSessionRepository {
  FaultInjectingAuthRepository(this._inner, this._faults);

  final AuthSessionRepository _inner;
  final MockFaultController _faults;

  @override
  Stream<AuthSession> watch() => _inner.watch();

  Future<void> _guard() async {
    await _faults.delayIfConfigured();
    if (_faults.networkOffline) {
      throw const OnboardingFailure(
        'No internet connection. Please try again.',
      );
    }
    if (_faults.consumeAuthFailure()) {
      throw const OnboardingFailure('Simulated authentication failure.');
    }
  }

  @override
  Future<String> createAccount(String email, String password) async {
    await _guard();
    return _inner.createAccount(email, password);
  }

  @override
  Future<void> signIn(String email, String password) async {
    await _guard();
    return _inner.signIn(email, password);
  }

  @override
  Future<void> reauthenticate(String password) async {
    await _guard();
    return _inner.reauthenticate(password);
  }

  @override
  Future<void> sendPasswordReset(String email) async {
    await _guard();
    return _inner.sendPasswordReset(email);
  }

  @override
  Future<void> signOut() async {
    await _faults.delayIfConfigured();
    return _inner.signOut();
  }

  @override
  Future<void> deleteCurrentUser() async {
    await _guard();
    return _inner.deleteCurrentUser();
  }
}

class FaultInjectingAccountSetupRepository implements AccountSetupRepository {
  FaultInjectingAccountSetupRepository(this._inner, this._faults);

  final AccountSetupRepository _inner;
  final MockFaultController _faults;

  Future<void> _guardRead() async {
    await _faults.delayIfConfigured();
    if (_faults.networkOffline) {
      throw const OnboardingFailure(
        'No internet connection. Please try again.',
      );
    }
    if (_faults.consumeReadFailure()) {
      throw const OnboardingFailure('Simulated database read failure.');
    }
  }

  @override
  Future<bool> isInitialized(String uid) async {
    await _guardRead();
    return _inner.isInitialized(uid);
  }

  @override
  Future<void> initialize(String uid, ProfileDraft draft) async {
    await _guardRead();
    return _inner.initialize(uid, draft);
  }

  @override
  Future<ProfileDraft> readProfile(String uid) async {
    await _guardRead();
    return _inner.readProfile(uid);
  }

  @override
  Future<void> updateProfile(
    String uid,
    ProfileDraft previous,
    ProfileDraft draft,
  ) async {
    await _guardRead();
    return _inner.updateProfile(uid, previous, draft);
  }

  @override
  HomeViewModel homeFor(String uid) {
    final innerHome = _inner.homeFor(uid);
    return HomeViewModel(
      wallet: _FaultWallet(innerHome.wallet, _faults),
      profile: _FaultProfile(innerHome.profile, _faults),
    );
  }
}

class _FaultWallet implements WalletRepository {
  const _FaultWallet(this._inner, this._faults);

  final WalletRepository _inner;
  final MockFaultController _faults;

  @override
  Future<WalletBalance?> readBalance() async {
    await _faults.delayIfConfigured();
    if (_faults.networkOffline) {
      throw const LedgerFailure('No internet connection. Please try again.');
    }
    if (_faults.consumeReadFailure()) {
      throw const LedgerFailure('Simulated wallet read failure.');
    }
    return _inner.readBalance();
  }
}

class _FaultProfile implements ProfileRepository {
  const _FaultProfile(this._inner, this._faults);

  final ProfileRepository _inner;
  final MockFaultController _faults;

  @override
  Future<String?> readNickname() async {
    await _faults.delayIfConfigured();
    if (_faults.networkOffline) {
      throw const OnboardingFailure(
        'No internet connection. Please try again.',
      );
    }
    return _inner.readNickname();
  }
}

class FaultInjectingLedgerRepository implements LedgerRepository {
  FaultInjectingLedgerRepository(this._inner, this._faults);

  final LedgerRepository _inner;
  final MockFaultController _faults;

  @override
  Future<void> commit(LedgerIntent intent) async {
    await _faults.delayIfConfigured();
    if (_faults.networkOffline) {
      throw const LedgerFailure(
        'TrackX couldn’t confirm the transaction. Retry to check its status.',
        uncertain: true,
      );
    }
    switch (_faults.consumeCommitFault()) {
      case MockCommitFault.none:
        await _inner.commit(intent);
      case MockCommitFault.failBeforeWrite:
        throw const LedgerFailure(
          'Simulated failure before saving transaction.',
        );
      case MockCommitFault.failAfterCommitUncertain:
        await _inner.commit(intent);
        throw const LedgerFailure(
          'Simulated lost response after save. Retry to verify status.',
          uncertain: true,
        );
      case MockCommitFault.conflict:
        throw const LedgerFailure(
          'This transaction changed. Reload it before editing.',
        );
    }
  }

  @override
  Future<LedgerPage> fetchPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    int limit = 100,
  }) async {
    await _faults.delayIfConfigured();
    if (_faults.networkOffline) {
      throw const LedgerFailure('No internet connection. Please try again.');
    }
    if (_faults.consumeReadFailure()) {
      throw const LedgerFailure('Simulated ledger read failure.');
    }
    return _inner.fetchPage(start: start, end: end, after: after, limit: limit);
  }
}

class FaultInjectingWalletManager implements WalletManagementRepository {
  const FaultInjectingWalletManager(this._inner, this._faults);

  final WalletManagementRepository _inner;
  final MockFaultController _faults;

  Future<T> _guard<T>(Future<T> Function() run) async {
    await _faults.delayIfConfigured();
    if (_faults.networkOffline) {
      throw const LedgerFailure('No internet connection. Please try again.');
    }
    if (_faults.consumeReadFailure()) {
      throw const LedgerFailure('Simulated wallet management failure.');
    }
    return run();
  }

  @override
  Future<void> addDigitalWallet({
    required String operationId,
    required String walletId,
    required String name,
    int openingBalancePaise = 0,
    WalletIcon icon = WalletIcon.bank,
    WalletColor color = WalletColor.indigo,
  }) => _guard(
    () => _inner.addDigitalWallet(
      operationId: operationId,
      walletId: walletId,
      name: name,
      openingBalancePaise: openingBalancePaise,
      icon: icon,
      color: color,
    ),
  );

  @override
  Future<void> updateDigitalWallet({
    required String operationId,
    required String walletId,
    required String name,
    required WalletIcon icon,
    required WalletColor color,
  }) => _guard(
    () => _inner.updateDigitalWallet(
      operationId: operationId,
      walletId: walletId,
      name: name,
      icon: icon,
      color: color,
    ),
  );

  @override
  Future<void> reorderDigitalWallets({
    required String operationId,
    required List<String> orderedIds,
  }) => _guard(
    () => _inner.reorderDigitalWallets(
      operationId: operationId,
      orderedIds: orderedIds,
    ),
  );

  @override
  Future<void> archiveDigitalWallet({
    required String operationId,
    required String walletId,
  }) => _guard(
    () => _inner.archiveDigitalWallet(
      operationId: operationId,
      walletId: walletId,
    ),
  );

  @override
  Future<void> restoreDigitalWallet({
    required String operationId,
    required String walletId,
  }) => _guard(
    () => _inner.restoreDigitalWallet(
      operationId: operationId,
      walletId: walletId,
    ),
  );
}
