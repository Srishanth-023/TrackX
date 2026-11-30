import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import '../features/home/home_view_model.dart';
import '../features/ledger/ledger.dart';
import '../features/onboarding/account_setup.dart';
import '../features/onboarding/auth_session.dart';
import '../features/settings/financial_export.dart';

abstract interface class MockStorage {
  Future<String?> read();
  Future<void> write(String payload);
  Future<String> digest(String password, String salt);
}

class AndroidMockStorage implements MockStorage {
  const AndroidMockStorage();

  static const _channel = MethodChannel('trackx/mock-workspace');

  @override
  Future<String?> read() => _channel.invokeMethod<String>('read');

  @override
  Future<void> write(String payload) =>
      _channel.invokeMethod<void>('write', payload);

  @override
  Future<String> digest(String password, String salt) async => (await _channel
      .invokeMethod<String>('digest', {'password': password, 'salt': salt}))!;
}

class MockWorkspace implements AuthSessionRepository, AccountSetupRepository {
  FinancialExport exportFor(String uid) => FinancialExport(
    identity: (realm: 'mock', uid: uid),
    isCurrentAccount: () => _state.uid == uid,
    ledger: ledgerFor(uid),
    readState: () async {
      final account = _state.accountFor(uid);
      final profile = account.profile;
      if (profile == null) {
        throw const ExportFailure('Your profile is unavailable.');
      }
      return (
        username: profile.username,
        nickname: profile.nickname,
        cashPaise: account.cashPaise,
        digitalPaise: account.digitalPaise,
        revision: account.receipts.length,
        lastOperationId: account.receipts.keys.lastOrNull ?? '',
        profileStamp: '',
        walletStamp: '',
      );
    },
    readReceipts: () async => [
      for (final payload in _state.accountFor(uid).receipts.values)
        Map<String, Object?>.from(jsonDecode(payload) as Map),
    ],
  );

  MockWorkspace._(this._storage, this._state);

  /// Built-in local credential seeded once per mock workspace installation.
  static const demoEmail = 'demo@example.test';
  static const demoPassword = 'TrackX@1234';

  static Future<MockWorkspace> open(MockStorage storage) async {
    final raw = await storage.read();
    final state = raw == null ? _WorkspaceState() : _WorkspaceState.decode(raw);
    final workspace = MockWorkspace._(storage, state);
    await workspace._ensureDemoAccount();
    return workspace;
  }

  Future<void> _ensureDemoAccount() async {
    if (_state.demoSeeded) return;
    await _change((state) async {
      if (state.demoSeeded) return;
      if (!state.accounts.values.any((account) => account.email == demoEmail)) {
        final uid = LedgerIntent.newOperationId();
        final salt = LedgerIntent.newOperationId();
        final digest = await _storage.digest(demoPassword, salt);
        final account = _MockAccount(
          email: demoEmail,
          salt: salt,
          digest: digest,
          profile: ProfileDraft('demo', 'Demo'),
        );
        _seed(account);
        state.accounts[uid] = account;
      }
      state
        ..demoSeeded = true
        ..changed = true;
    });
  }

  final MockStorage _storage;
  _WorkspaceState _state;
  Future<void> _writes = Future.value();
  final _sessions = StreamController<AuthSession>.broadcast();

  static String _email(String value) {
    final email = value.trim().toLowerCase();
    if (validateAuthEmail(email) != null || !email.endsWith('@example.test')) {
      throw const OnboardingFailure('Use a disposable @example.test email.');
    }
    return email;
  }

  static void _validateNewPassword(String password) {
    if (password.length < 6 || password.length > 128) {
      throw const OnboardingFailure(
        'Use 6 to 128 characters for a mock password.',
      );
    }
  }

  AuthSession get _session =>
      AuthSession(_state.uid, email: _state.accounts[_state.uid]?.email);

  @override
  Stream<AuthSession> watch() => Stream.multi((listener) {
    final updates = _sessions.stream.listen(listener.add);
    listener.onCancel = updates.cancel;
    listener.add(_session);
  });

  Future<T> _change<T>(FutureOr<T> Function(_WorkspaceState) update) {
    final next = _writes.then((_) async {
      final updated = _state.clone();
      final result = await update(updated);
      if (!updated.changed && _state.uid == updated.uid) {
        return result;
      }
      final payload = updated.encode();
      try {
        await _storage.write(payload);
      } on PlatformException {
        // A failed acknowledgment can follow a durable atomic replacement.
        if (await _storage.read() != payload) rethrow;
      }
      final changedAccount = _state.uid != updated.uid;
      _state = updated;
      if (changedAccount) _sessions.add(_session);
      return result;
    });
    _writes = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  @override
  Future<String> createAccount(String email, String password) {
    final address = _email(email);
    _validateNewPassword(password);
    return _change((state) async {
      if (state.accounts.values.any((account) => account.email == address)) {
        throw const OnboardingFailure('That mock account already exists.');
      }
      final uid = LedgerIntent.newOperationId();
      final salt = LedgerIntent.newOperationId();
      final digest = await _storage.digest(password, salt);
      state
        ..accounts[uid] = _MockAccount(
          email: address,
          salt: salt,
          digest: digest,
        )
        ..uid = uid
        ..changed = true;
      return uid;
    });
  }

  @override
  Future<void> signIn(String email, String password) {
    final address = _email(email);
    return _change((state) async {
      final record = state.accounts.entries
          .where((entry) => entry.value.email == address)
          .firstOrNull;
      if (record == null ||
          password.isEmpty ||
          password.length > 128 ||
          !await _checkPassword(record.value, password)) {
        throw const OnboardingFailure(
          'The mock email or password is incorrect.',
        );
      }
      state.uid = record.key;
    });
  }

  Future<bool> _checkPassword(_MockAccount account, String password) async {
    final digest = await _storage.digest(password, account.salt);
    if (digest.length != account.digest.length) return false;
    var difference = 0;
    for (var index = 0; index < digest.length; index++) {
      difference |= digest.codeUnitAt(index) ^ account.digest.codeUnitAt(index);
    }
    return difference == 0;
  }

  @override
  Future<void> sendPasswordReset(String email) async {
    throw const OnboardingFailure(
      'Use Reset password on the mock sign-in screen.',
    );
  }

  Future<void> resetMockPassword(String email, String password) {
    final address = _email(email);
    _validateNewPassword(password);
    return _change((state) async {
      final account = state.accounts.values
          .where((account) => account.email == address)
          .firstOrNull;
      if (account == null) {
        throw const OnboardingFailure(
          'No mock account uses that email on this device.',
        );
      }
      final salt = LedgerIntent.newOperationId();
      final digest = await _storage.digest(password, salt);
      account
        ..salt = salt
        ..digest = digest;
      state.changed = true;
    });
  }

  @override
  Future<void> signOut() => _change((state) {
    if (state.uid != null) {
      state.uid = null;
      state.changed = true;
    }
  });

  @override
  Future<bool> isInitialized(String uid) async =>
      _state.accountFor(uid).profile != null;

  @override
  Future<void> initialize(String uid, ProfileDraft draft) => _change((state) {
    final account = state.accountFor(uid);
    if (account.profile != null) return;
    _validateProfile(draft);
    account.profile = draft;
    if (account.email == 'sample@example.test') _seed(account);
    state.changed = true;
  });

  @override
  Future<ProfileDraft> readProfile(String uid) async =>
      _state.accountFor(uid).profile ??
      (throw const OnboardingFailure('Finish setting up your mock profile.'));

  @override
  Future<void> updateProfile(
    String uid,
    ProfileDraft previous,
    ProfileDraft draft,
  ) => _change((state) {
    final account = state.accountFor(uid);
    final profile = account.profile;
    if (profile?.username != previous.username ||
        profile?.nickname != previous.nickname) {
      throw const OnboardingFailure(
        'Your profile changed. Reload it before editing.',
      );
    }
    _validateProfile(draft);
    account.profile = draft;
    state.changed = true;
  });

  static void _validateProfile(ProfileDraft draft) {
    final error =
        ProfileDraft.validateName(draft.username) ??
        ProfileDraft.validateName(draft.nickname);
    if (error != null) throw OnboardingFailure(error);
  }

  @override
  HomeViewModel homeFor(String uid) {
    final account = _MockAccountView(this, uid);
    return HomeViewModel(wallet: account, profile: account);
  }

  LedgerRepository ledgerFor(String uid) => _MockLedger(this, uid);

  static void _seed(_MockAccount account) {
    final now = DateTime.now();
    for (final (age, kind, wallet, paise, note) in [
      (5, EntryKind.credit, WalletKind.digital, 1650000, 'Sample income'),
      (3, EntryKind.credit, WalletKind.cash, 150000, 'Sample cash receipt'),
      (
        2,
        EntryKind.transfer,
        WalletKind.digital,
        65000,
        'Sample cash withdrawal',
      ),
      (1, EntryKind.debit, WalletKind.cash, 18500, 'Sample groceries'),
    ]) {
      final intent = LedgerIntent(
        operationId: LedgerIntent.newOperationId(),
        kind: kind,
        wallet: wallet,
        destination: kind == EntryKind.transfer ? wallet.other : null,
        amountPaise: paise,
        note: note,
        occurredAt: now.subtract(Duration(days: age)),
      );
      account.commit(intent);
    }
  }

  /// Appends synthetic transactions to the currently signed-in mock account
  /// while respecting all wallet bounds.
  Future<int> seedSampleEntriesForCurrent() {
    return _change((state) {
      final uid = state.uid;
      if (uid == null) {
        throw const OnboardingFailure('Sign in to a mock account first.');
      }
      final account = state.accountFor(uid);
      final now = DateTime.now();
      var added = 0;
      for (final (offsetHours, kind, wallet, paise, note) in [
        (36, EntryKind.credit, WalletKind.digital, 50000, 'Testing stipend'),
        (24, EntryKind.credit, WalletKind.cash, 25000, 'Testing cash'),
        (12, EntryKind.transfer, WalletKind.digital, 10000, 'Testing ATM'),
        (4, EntryKind.debit, WalletKind.cash, 7500, 'Testing coffee'),
      ]) {
        final intent = LedgerIntent(
          operationId: LedgerIntent.newOperationId(),
          kind: kind,
          wallet: wallet,
          destination: kind == EntryKind.transfer ? wallet.other : null,
          amountPaise: paise,
          note: note,
          occurredAt: now.subtract(Duration(hours: offsetHours)),
        );
        try {
          if (account.commit(intent)) added++;
        } on LedgerFailure {
          // Skip items that would violate wallet caps/bounds on full test wallets.
        }
      }
      if (added > 0) state.changed = true;
      return added;
    });
  }

  /// Clears all local mock accounts and ledgers and re-seeds the default
  /// local testing credential (`demo@example.test`).
  Future<void> resetWorkspace() async {
    await _change((state) {
      state.uid = null;
      state.accounts.clear();
      state.demoSeeded = false;
      state.changed = true;
    });
    await _ensureDemoAccount();
  }
}

class _WorkspaceState {
  _WorkspaceState({
    this.uid,
    Map<String, _MockAccount>? accounts,
    this.demoSeeded = false,
  }) : accounts = accounts ?? {};

  String? uid;
  final Map<String, _MockAccount> accounts;
  bool demoSeeded;
  bool changed = false;

  _WorkspaceState clone() => _WorkspaceState(
    uid: uid,
    demoSeeded: demoSeeded,
    accounts: {
      for (final entry in accounts.entries) entry.key: entry.value.clone(),
    },
  );

  _MockAccount accountFor(String uid) {
    final account = accounts[uid];
    if (this.uid != uid || account == null) {
      throw const OnboardingFailure('Sign in to this mock account first.');
    }
    return account;
  }

  String encode() => jsonEncode({
    'version': 1,
    'uid': uid,
    'demoSeeded': demoSeeded,
    'accounts': accounts.map((id, account) => MapEntry(id, account.toJson())),
  });

  factory _WorkspaceState.decode(String payload) {
    final json = jsonDecode(payload) as Map<String, dynamic>;
    if (json['version'] != 1) {
      throw const FormatException('Unknown mock data format.');
    }
    final accounts = (json['accounts'] as Map<String, dynamic>).map(
      (id, record) =>
          MapEntry(id, _MockAccount.fromJson(record as Map<String, dynamic>)),
    );
    final uid = json['uid'] as String?;
    if (uid != null && !accounts.containsKey(uid)) {
      throw const FormatException('Unknown mock account session.');
    }
    return _WorkspaceState(
      uid: uid,
      accounts: accounts,
      demoSeeded: json['demoSeeded'] as bool? ?? false,
    );
  }
}

class _MockAccount {
  _MockAccount({
    required this.email,
    required this.salt,
    required this.digest,
    this.profile,
    this.cashPaise = 0,
    this.digitalPaise = 0,
    Map<String, LedgerEntry>? entries,
    Map<String, String>? receipts,
  }) : entries = entries ?? {},
       receipts = receipts ?? {};

  final String email;
  String salt;
  String digest;
  ProfileDraft? profile;
  int cashPaise;
  int digitalPaise;
  final Map<String, LedgerEntry> entries;
  final Map<String, String> receipts;
  List<LedgerEntry>? _sortedEntries;

  _MockAccount clone() => _MockAccount(
    email: email,
    salt: salt,
    digest: digest,
    profile: profile,
    cashPaise: cashPaise,
    digitalPaise: digitalPaise,
    entries: Map<String, LedgerEntry>.of(entries),
    receipts: Map<String, String>.of(receipts),
  ).._sortedEntries = _sortedEntries;

  List<LedgerEntry> get sortedEntries =>
      _sortedEntries ??= entries.values.toList()
        ..sort((left, right) {
          final byDate = right.occurredAt.compareTo(left.occurredAt);
          return byDate == 0 ? right.id.compareTo(left.id) : byDate;
        });

  bool commit(LedgerIntent intent) {
    intent.validateAt(intent.occurredAt);
    final payload = jsonEncode(intent.toRecoveryJson());
    final receipt = receipts[intent.operationId];
    if (receipt != null) {
      if (receipt == payload) return false;
      throw const LedgerFailure(
        'This operation ID belongs to a different request.',
      );
    }
    intent.validate();
    if (profile == null) {
      throw const LedgerFailure('Finish setting up your mock profile.');
    }
    if (!intent.isEdit && entries.containsKey(intent.resultEntryId)) {
      throw const LedgerFailure(
        'This operation ID belongs to a different request.',
      );
    }
    final mutation = planLedgerMutation(
      intent,
      cashPaise: cashPaise,
      digitalPaise: digitalPaise,
      previous: entries[intent.entryId ?? intent.operationId],
    );
    cashPaise += mutation.cashDelta;
    digitalPaise += mutation.digitalDelta;
    entries[mutation.entry.id] = mutation.entry;
    if (mutation.reversedOriginal case final original?) {
      entries[original.id] = original;
    }
    receipts[intent.operationId] = payload;
    _sortedEntries = null;
    return true;
  }

  Map<String, Object?> toJson() => {
    'email': email,
    'salt': salt,
    'digest': digest,
    'username': profile?.username,
    'nickname': profile?.nickname,
    'cashPaise': cashPaise,
    'digitalPaise': digitalPaise,
    'entries': entries.map(
      (id, entry) => MapEntry(id, {
        'kind': entry.kind.name,
        'wallet': entry.wallet.name,
        'destination': entry.destination?.name,
        'amountPaise': entry.amountPaise,
        'note': entry.note,
        'occurredAt': entry.occurredAt.millisecondsSinceEpoch,
        'revision': entry.revision,
        'adjustmentDirection': entry.adjustmentDirection,
        'reversesEntryId': ?entry.reversesEntryId,
        'reversedByEntryId': ?entry.reversedByEntryId,
      }),
    ),
    'receipts': receipts,
  };

  factory _MockAccount.fromJson(Map<String, dynamic> json) => _MockAccount(
    email: json['email'] as String,
    salt: json['salt'] as String,
    digest: json['digest'] as String,
    profile: json['username'] == null
        ? null
        : ProfileDraft(json['username'] as String, json['nickname'] as String),
    cashPaise: json['cashPaise'] as int,
    digitalPaise: json['digitalPaise'] as int,
    receipts: Map<String, String>.from(json['receipts'] as Map),
    entries: (json['entries'] as Map<String, dynamic>).map((id, value) {
      final entry = value as Map<String, dynamic>;
      return MapEntry(
        id,
        LedgerEntry(
          id: id,
          kind: EntryKind.values.byName(entry['kind'] as String),
          wallet: WalletKind.values.byName(entry['wallet'] as String),
          destination: entry['destination'] == null
              ? null
              : WalletKind.values.byName(entry['destination'] as String),
          amountPaise: entry['amountPaise'] as int,
          note: entry['note'] as String,
          occurredAt: DateTime.fromMillisecondsSinceEpoch(
            entry['occurredAt'] as int,
            isUtc: true,
          ),
          revision: entry['revision'] as int,
          adjustmentDirection: entry['adjustmentDirection'] as int,
          reversesEntryId: entry['reversesEntryId'] as String?,
          reversedByEntryId: entry['reversedByEntryId'] as String?,
        ),
      );
    }),
  );
}

class _MockAccountView implements WalletRepository, ProfileRepository {
  const _MockAccountView(this._workspace, this._uid);

  final MockWorkspace _workspace;
  final String _uid;

  @override
  Future<WalletBalance?> readBalance() async {
    final account = _workspace._state.accountFor(_uid);
    if (account.profile == null) return null;
    return WalletBalance(
      cashPaise: account.cashPaise,
      digitalPaise: account.digitalPaise,
    );
  }

  @override
  Future<String?> readNickname() async =>
      _workspace._state.accountFor(_uid).profile?.nickname;
}

class _MockLedger implements LedgerRepository {
  const _MockLedger(this._workspace, this._uid);

  final MockWorkspace _workspace;
  final String _uid;

  @override
  Future<void> commit(LedgerIntent intent) async {
    try {
      await _workspace._change((state) {
        if (state.accountFor(_uid).commit(intent)) state.changed = true;
      });
    } on OnboardingFailure catch (error) {
      throw LedgerFailure(error.message);
    } on PlatformException {
      throw const LedgerFailure(
        'TrackX couldn’t save the mock transaction. Try again.',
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
    if (limit < 1 || limit > 100) throw ArgumentError.value(limit, 'limit');
    final account = _workspace._state.accountFor(_uid);
    final entries = <LedgerEntry>[];
    for (final entry in account.sortedEntries) {
      if (end != null && !entry.occurredAt.isBefore(end)) continue;
      if (start != null && entry.occurredAt.isBefore(start)) break;
      if (after != null) {
        final cmp = entry.occurredAt.compareTo(after.occurredAt);
        if (cmp > 0 || (cmp == 0 && entry.id.compareTo(after.id) >= 0)) {
          continue;
        }
      }
      entries.add(entry);
      if (entries.length == limit) break;
    }
    final result = List<LedgerEntry>.unmodifiable(entries);
    final last = result.length == limit ? result.last : null;
    return LedgerPage(
      result,
      last == null ? null : LedgerCursor(last.occurredAt, last.id),
    );
  }
}
