import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import '../features/categories/categories.dart';
import '../features/debts/debts.dart';
import '../features/home/home_view_model.dart';
import '../features/ledger/ledger.dart';
import '../features/onboarding/account_setup.dart';
import '../features/onboarding/auth_session.dart';
import '../features/reminders/reminders.dart';
import '../features/settings/account_deletion.dart';
import '../features/settings/financial_export.dart';
import '../features/wallets/wallets.dart';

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
    reminders: remindersFor(uid),
    categories: categoriesFor(uid),
    readState: () async {
      final account = _state.accountFor(uid);
      final profile = account.profile;
      if (profile == null) {
        throw const ExportFailure('Your profile is unavailable.');
      }
      final balance = account.toWalletBalance();
      return (
        username: profile.username,
        nickname: profile.nickname,
        cashPaise: balance.cashPaise,
        digitalPaise: balance.digitalPaise,
        revision: account.receipts.length,
        lastOperationId: account.receipts.keys.lastOrNull ?? '',
        profileStamp: '',
        walletStamp: '',
      );
    },
    readWalletBalance: () async => _state.accountFor(uid).toWalletBalance(),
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

  @override
  Future<void> reauthenticate(String password) async {
    final uid = _state.uid;
    final account = uid == null ? null : _state.accounts[uid];
    if (account == null) {
      throw const OnboardingFailure(
        'Sign in with your mock account to verify your password.',
      );
    }
    if (password.isEmpty ||
        password.length > 128 ||
        !await _checkPassword(account, password)) {
      throw const OnboardingFailure(
        'The mock password you entered is incorrect.',
      );
    }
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
  Future<void> deleteCurrentUser() => _change((state) {
    final uid = state.uid;
    if (uid == null) return;
    state.accounts.remove(uid);
    state.uid = null;
    state.changed = true;
  });

  @override
  Future<bool> isInitialized(String uid) async =>
      _state.accountFor(uid).profile != null;

  @override
  Future<void> initialize(String uid, ProfileDraft draft) => _change((state) {
    final account = state.accountFor(uid);
    if (account.deletionPending) {
      throw const OnboardingFailure('Account deletion is in progress.');
    }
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
    if (account.deletionPending) {
      throw const OnboardingFailure('Account deletion is in progress.');
    }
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

  WalletManagementRepository walletManagerFor(String uid) =>
      _MockLedger(this, uid);

  ReminderRepository remindersFor(String uid) => _MockReminders(this, uid);

  CategoryRepository categoriesFor(String uid) => _MockCategories(this, uid);

  DebtRepository debtsFor(String uid) => _MockDebts(this, uid);

  AccountDeletionRepository accountDeletionFor(String uid) =>
      _MockAccountDeletion(this, uid);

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
    this.schemaVersion = 1,
    this.cashPaise = 0,
    List<DigitalWalletAccount>? digitalWallets,
    List<DigitalWalletAccount>? archivedWallets,
    int digitalPaise = 0,
    Map<String, LedgerEntry>? entries,
    Map<String, String>? receipts,
    Map<String, FinancialReminder>? reminders,
    Map<String, ReminderOccurrenceRecord>? occurrences,
    Map<String, DebtRecord>? debts,
    Map<String, DebtRepayment>? debtRepayments,
    Map<String, TransactionCategory>? categories,
    this.deletionPending = false,
  }) : digitalWallets =
           digitalWallets ??
           [
             DigitalWalletAccount(
               id: defaultDigitalWalletId,
               name: 'Digital',
               balancePaise: digitalPaise,
             ),
           ],
       archivedWallets = archivedWallets ?? [],
       entries = entries ?? {},
       receipts = receipts ?? {},
       reminders = reminders ?? {},
       occurrences = occurrences ?? {},
       debts = debts ?? {},
       debtRepayments = debtRepayments ?? {},
       categories = categories ?? {};

  final String email;
  String salt;
  String digest;
  ProfileDraft? profile;
  int schemaVersion;
  int cashPaise;
  final List<DigitalWalletAccount> digitalWallets;
  final List<DigitalWalletAccount> archivedWallets;
  final Map<String, LedgerEntry> entries;
  final Map<String, String> receipts;
  final Map<String, FinancialReminder> reminders;
  final Map<String, ReminderOccurrenceRecord> occurrences;
  final Map<String, DebtRecord> debts;
  final Map<String, DebtRepayment> debtRepayments;
  final Map<String, TransactionCategory> categories;
  bool deletionPending;
  List<LedgerEntry>? _sortedEntries;

  int get digitalPaise =>
      digitalWallets.fold<int>(0, (sum, w) => sum + w.balancePaise);

  WalletBalance toWalletBalance() => WalletBalance(
    cashPaise: cashPaise,
    digitalWallets: digitalWallets,
    archivedWallets: archivedWallets,
    schemaVersion: schemaVersion,
    revision: receipts.length,
    lastOperationId: receipts.keys.lastOrNull ?? '',
  );

  _MockAccount clone() => _MockAccount(
    email: email,
    salt: salt,
    digest: digest,
    profile: profile,
    schemaVersion: schemaVersion,
    cashPaise: cashPaise,
    digitalWallets: List<DigitalWalletAccount>.of(digitalWallets),
    archivedWallets: List<DigitalWalletAccount>.of(archivedWallets),
    entries: Map<String, LedgerEntry>.of(entries),
    receipts: Map<String, String>.of(receipts),
    reminders: Map<String, FinancialReminder>.of(reminders),
    occurrences: Map<String, ReminderOccurrenceRecord>.of(occurrences),
    debts: Map<String, DebtRecord>.of(debts),
    debtRepayments: Map<String, DebtRepayment>.of(debtRepayments),
    categories: Map<String, TransactionCategory>.of(categories),
    deletionPending: deletionPending,
  ).._sortedEntries = _sortedEntries;

  List<LedgerEntry> get sortedEntries =>
      _sortedEntries ??= entries.values.toList()
        ..sort((left, right) {
          final byDate = right.occurredAt.compareTo(left.occurredAt);
          return byDate == 0 ? right.id.compareTo(left.id) : byDate;
        });

  bool _ensureV2Migrated() {
    if (schemaVersion == 2) return false;
    schemaVersion = 2;
    final opId = LedgerIntent.newOperationId();
    receipts[opId] = jsonEncode({
      'version': 2,
      'operationId': opId,
      'action': 'migrate_v2',
      'wallet': defaultDigitalWalletId,
      'walletName': 'Digital',
      'amountPaise': digitalPaise,
      'expectedRevision': receipts.length,
      'resultRevision': receipts.length + 1,
    });
    return true;
  }

  bool addWallet({
    required String operationId,
    required String walletId,
    required String name,
    required int openingBalancePaise,
    required WalletIcon icon,
    required WalletColor color,
  }) {
    if (profile == null) {
      throw const LedgerFailure('Finish setting up your mock profile.');
    }
    if (receipts.containsKey(operationId)) return false;
    if (!isValidDigitalWalletId(walletId) ||
        walletId == defaultDigitalWalletId) {
      throw const LedgerFailure('TrackX couldn’t identify the new wallet.');
    }
    if (openingBalancePaise < 0 || openingBalancePaise > maxWalletPaise) {
      throw const LedgerFailure(
        'Opening balance is outside the allowed range.',
      );
    }
    _ensureV2Migrated();
    if (digitalWallets.length >= maxActiveDigitalWallets) {
      throw const LedgerFailure(
        'You can have at most 5 active Digital wallets.',
      );
    }
    if (digitalWallets.any((w) => w.id == walletId) ||
        archivedWallets.any((w) => w.id == walletId)) {
      throw const LedgerFailure('That wallet ID already exists.');
    }
    final trimmed = name.trim();
    final err = validateWalletName(
      trimmed,
      existingNames: [
        ...digitalWallets.map((w) => w.name),
        ...archivedWallets.map((w) => w.name),
      ],
    );
    if (err != null) throw LedgerFailure(err);

    final now = DateTime.now().toUtc();
    digitalWallets.add(
      DigitalWalletAccount(
        id: walletId,
        name: trimmed,
        balancePaise: openingBalancePaise,
        icon: icon,
        color: color,
        createdAt: now,
        updatedAt: now,
      ),
    );
    if (openingBalancePaise > 0) {
      entries[operationId] = LedgerEntry(
        id: operationId,
        kind: EntryKind.adjustment,
        walletId: walletId,
        walletNameSnapshot: trimmed,
        amountPaise: openingBalancePaise,
        note: '',
        occurredAt: now,
        revision: 0,
        adjustmentDirection: 1,
      );
      _sortedEntries = null;
    }
    receipts[operationId] = jsonEncode({
      'version': 2,
      'operationId': operationId,
      'action': 'wallet_add',
      'wallet': walletId,
      'walletName': trimmed,
      'amountPaise': openingBalancePaise,
      'expectedRevision': receipts.length,
      'resultRevision': receipts.length + 1,
    });
    return true;
  }

  bool updateWallet({
    required String operationId,
    required String walletId,
    required String name,
    required WalletIcon icon,
    required WalletColor color,
  }) {
    if (receipts.containsKey(operationId)) return false;
    _ensureV2Migrated();
    final idx = digitalWallets.indexWhere((w) => w.id == walletId);
    if (idx < 0) throw const LedgerFailure('Select an active Digital wallet.');
    final trimmed = name.trim();
    final err = validateWalletName(
      trimmed,
      existingNames: [
        for (final w in digitalWallets)
          if (w.id != walletId) w.name,
        ...archivedWallets.map((w) => w.name),
      ],
    );
    if (err != null) throw LedgerFailure(err);

    digitalWallets[idx] = digitalWallets[idx].copyWith(
      name: trimmed,
      icon: icon,
      color: color,
      updatedAt: DateTime.now().toUtc(),
    );
    receipts[operationId] = jsonEncode({
      'version': 2,
      'operationId': operationId,
      'action': 'wallet_update',
      'wallet': walletId,
      'walletName': trimmed,
      'amountPaise': 0,
      'expectedRevision': receipts.length,
      'resultRevision': receipts.length + 1,
    });
    return true;
  }

  bool reorderWallets({
    required String operationId,
    required List<String> orderedIds,
  }) {
    if (receipts.containsKey(operationId)) return false;
    _ensureV2Migrated();
    final currentIds = digitalWallets.map((w) => w.id).toList();
    if (orderedIds.length != currentIds.length ||
        orderedIds.toSet().length != currentIds.length ||
        !currentIds.toSet().containsAll(orderedIds)) {
      throw const LedgerFailure(
        'The wallet list changed. Refresh and try again.',
      );
    }
    final byId = {for (final w in digitalWallets) w.id: w};
    digitalWallets
      ..clear()
      ..addAll(orderedIds.map((id) => byId[id]!));
    receipts[operationId] = jsonEncode({
      'version': 2,
      'operationId': operationId,
      'action': 'wallet_reorder',
      'wallet': orderedIds.first,
      'walletName': digitalWallets.first.name,
      'amountPaise': 0,
      'expectedRevision': receipts.length,
      'resultRevision': receipts.length + 1,
    });
    return true;
  }

  bool archiveWallet({required String operationId, required String walletId}) {
    if (receipts.containsKey(operationId)) return false;
    _ensureV2Migrated();
    if (reminders.values.any(
      (r) => r.walletId == walletId && r.status == ReminderStatus.active,
    )) {
      throw const LedgerFailure(
        'Pause or reassign active recurring reminders linked to this wallet before archiving.',
      );
    }
    if (digitalWallets.length <= 1) {
      throw const LedgerFailure('Keep at least one active Digital wallet.');
    }
    final idx = digitalWallets.indexWhere((w) => w.id == walletId);
    if (idx < 0) throw const LedgerFailure('Select an active Digital wallet.');
    final target = digitalWallets[idx];
    if (target.balancePaise != 0) {
      throw const LedgerFailure(
        'Transfer the remaining balance to another wallet before archiving.',
      );
    }
    digitalWallets.removeAt(idx);
    archivedWallets.add(
      target.copyWith(archived: true, archivedAt: DateTime.now().toUtc()),
    );
    receipts[operationId] = jsonEncode({
      'version': 2,
      'operationId': operationId,
      'action': 'wallet_archive',
      'wallet': walletId,
      'walletName': target.name,
      'amountPaise': 0,
      'expectedRevision': receipts.length,
      'resultRevision': receipts.length + 1,
    });
    return true;
  }

  bool restoreWallet({required String operationId, required String walletId}) {
    if (receipts.containsKey(operationId)) return false;
    _ensureV2Migrated();
    if (digitalWallets.length >= maxActiveDigitalWallets) {
      throw const LedgerFailure(
        'Archive or keep at most 5 active Digital wallets before restoring.',
      );
    }
    final idx = archivedWallets.indexWhere((w) => w.id == walletId);
    if (idx < 0) {
      throw const LedgerFailure('Archived wallet could not be found.');
    }
    final arch = archivedWallets.removeAt(idx);
    digitalWallets.add(
      arch.copyWith(
        archived: false,
        balancePaise: 0,
        updatedAt: DateTime.now().toUtc(),
      ),
    );
    receipts[operationId] = jsonEncode({
      'version': 2,
      'operationId': operationId,
      'action': 'wallet_restore',
      'wallet': walletId,
      'walletName': arch.name,
      'amountPaise': 0,
      'expectedRevision': receipts.length,
      'resultRevision': receipts.length + 1,
    });
    return true;
  }

  bool commit(LedgerIntent intent) {
    if (deletionPending) {
      throw const LedgerFailure('Account deletion is in progress.');
    }
    intent.validateAt(intent.occurredAt);
    final balance = toWalletBalance();
    final withSnapshots = LedgerIntent(
      operationId: intent.operationId,
      kind: intent.kind,
      walletId: intent.walletId,
      destinationId: intent.destinationId,
      walletNameSnapshot:
          intent.walletNameSnapshot ?? balance.nameFor(intent.walletId),
      destinationNameSnapshot: intent.destinationId == null
          ? null
          : (intent.destinationNameSnapshot ??
                balance.nameFor(intent.destinationId!)),
      categoryId: intent.categoryId,
      categoryNameSnapshot: intent.categoryNameSnapshot,
      categoryCleared: intent.categoryCleared,
      reminderId: intent.reminderId,
      reminderOccurrenceKey: intent.reminderOccurrenceKey,
      amountPaise: intent.amountPaise,
      note: intent.note,
      occurredAt: intent.occurredAt,
      entryId: intent.entryId,
      expectedRevision: intent.expectedRevision,
    );
    final payload = jsonEncode(withSnapshots.toRecoveryJson());
    final receipt = receipts[intent.operationId];
    if (receipt != null) {
      if (receipt == payload) return false;
      final existing = jsonDecode(receipt) as Map<String, dynamic>;
      if (existing['operationId'] == intent.operationId &&
          existing['kind'] == intent.kind.name &&
          existing['wallet'] == intent.walletId &&
          existing['destination'] == intent.destinationId &&
          existing['amountPaise'] == intent.amountPaise &&
          existing['note'] == intent.note &&
          existing['occurredAt'] == intent.occurredAt.millisecondsSinceEpoch) {
        return false;
      }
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
    if (!intent.isEdit &&
        !intent.isReversal &&
        intent.kind == EntryKind.debit &&
        intent.reminderId != null &&
        intent.reminderOccurrenceKey != null) {
      final occId = reminderOccurrenceDocId(
        intent.reminderId!,
        intent.reminderOccurrenceKey!,
      );
      final existing = occurrences[occId];
      if (existing != null && existing.state != OccurrenceState.snoozed) {
        throw LedgerFailure(
          'This reminder occurrence is already ${existing.state.name}.',
        );
      }
    }

    final mutation = planLedgerMutation(
      withSnapshots,
      cashPaise: cashPaise,
      digitalBalances: balance.activeDigitalBalances,
      previous: entries[intent.entryId ?? intent.operationId],
    );
    cashPaise += mutation.cashDelta;
    for (final d in mutation.digitalDeltas.entries) {
      final idx = digitalWallets.indexWhere((w) => w.id == d.key);
      digitalWallets[idx] = digitalWallets[idx].copyWith(
        balancePaise: digitalWallets[idx].balancePaise + d.value,
      );
    }
    entries[mutation.entry.id] = mutation.entry;
    if (mutation.reversedOriginal case final original?) {
      entries[original.id] = original;
    }
    if (!intent.isEdit &&
        !intent.isReversal &&
        intent.kind == EntryKind.debit &&
        intent.reminderId != null &&
        intent.reminderOccurrenceKey != null) {
      final occId = reminderOccurrenceDocId(
        intent.reminderId!,
        intent.reminderOccurrenceKey!,
      );
      occurrences[occId] = ReminderOccurrenceRecord(
        reminderId: intent.reminderId!,
        occurrenceKey: intent.reminderOccurrenceKey!,
        scheduledAt: intent.occurredAt,
        state: OccurrenceState.recorded,
        walletId: mutation.entry.walletId,
        entryId: mutation.entry.id,
        operationId: intent.operationId,
        recordedAmountPaise: mutation.entry.amountPaise,
      );
    } else if (intent.isReversal &&
        mutation.reversedOriginal?.reminderId != null &&
        mutation.reversedOriginal?.reminderOccurrenceKey != null) {
      final occId = reminderOccurrenceDocId(
        mutation.reversedOriginal!.reminderId!,
        mutation.reversedOriginal!.reminderOccurrenceKey!,
      );
      final oldOcc = occurrences[occId];
      if (oldOcc != null && oldOcc.entryId == mutation.reversedOriginal!.id) {
        occurrences[occId] = ReminderOccurrenceRecord(
          reminderId: oldOcc.reminderId,
          occurrenceKey: oldOcc.occurrenceKey,
          scheduledAt: oldOcc.scheduledAt,
          state: oldOcc.state,
          walletId: oldOcc.walletId,
          entryId: oldOcc.entryId,
          operationId: oldOcc.operationId,
          recordedAmountPaise: oldOcc.recordedAmountPaise,
          reversedByEntryId: mutation.entry.id,
        );
      }
    }
    if (intent.isReversal &&
        mutation.reversedOriginal?.debtId != null &&
        (mutation.reversedOriginal!.kind == EntryKind.debt ||
            mutation.reversedOriginal!.kind == EntryKind.repayment)) {
      final original = mutation.reversedOriginal!;
      final debt = debts[original.debtId!];
      if (debt != null) {
        if (original.kind == EntryKind.debt) {
          if (debt.repaidPaise > 0) {
            throw const LedgerFailure(
              'Reverse repayments before cancelling this debt.',
            );
          }
          debts[debt.id] = DebtRecord(
            id: debt.id,
            borrowerName: debt.borrowerName,
            amountLentPaise: debt.amountLentPaise,
            repaidPaise: debt.repaidPaise,
            sourceWalletId: debt.sourceWalletId,
            sourceWalletNameSnapshot: debt.sourceWalletNameSnapshot,
            lentAt: debt.lentAt,
            expectedRepaymentDay: debt.expectedRepaymentDay,
            note: debt.note,
            reminderEnabled: debt.reminderEnabled,
            reminderTimeMinutes: debt.reminderTimeMinutes,
            entryId: debt.entryId,
            cancelled: true,
            createdAt: debt.createdAt,
            updatedAt: DateTime.now().toUtc(),
          );
        } else if (original.kind == EntryKind.repayment) {
          final nextRepaid = debt.repaidPaise - original.amountPaise;
          if (nextRepaid < 0) {
            throw const LedgerFailure('Repaid total cannot drop below zero.');
          }
          debts[debt.id] = DebtRecord(
            id: debt.id,
            borrowerName: debt.borrowerName,
            amountLentPaise: debt.amountLentPaise,
            repaidPaise: nextRepaid,
            sourceWalletId: debt.sourceWalletId,
            sourceWalletNameSnapshot: debt.sourceWalletNameSnapshot,
            lentAt: debt.lentAt,
            expectedRepaymentDay: debt.expectedRepaymentDay,
            note: debt.note,
            reminderEnabled: debt.reminderEnabled,
            reminderTimeMinutes: debt.reminderTimeMinutes,
            entryId: debt.entryId,
            cancelled: debt.cancelled,
            createdAt: debt.createdAt,
            updatedAt: DateTime.now().toUtc(),
          );
          final oldRep = debtRepayments[original.id];
          if (oldRep != null) {
            debtRepayments[oldRep.id] = DebtRepayment(
              id: oldRep.id,
              debtId: oldRep.debtId,
              amountPaise: oldRep.amountPaise,
              walletId: oldRep.walletId,
              walletNameSnapshot: oldRep.walletNameSnapshot,
              note: oldRep.note,
              occurredAt: oldRep.occurredAt,
              reversed: true,
            );
          }
        }
      }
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
    'schemaVersion': schemaVersion,
    'deletionPending': deletionPending,
    'cashPaise': cashPaise,
    'digitalPaise': digitalPaise,
    'digitalWallets': [
      for (final w in digitalWallets)
        {
          'id': w.id,
          'name': w.name,
          'balancePaise': w.balancePaise,
          'icon': w.icon.name,
          'color': w.color.name,
        },
    ],
    'archivedWallets': [
      for (final w in archivedWallets)
        {
          'id': w.id,
          'name': w.name,
          'icon': w.icon.name,
          'color': w.color.name,
        },
    ],
    'entries': entries.map(
      (id, entry) => MapEntry(id, {
        'kind': entry.kind.name,
        'wallet': entry.walletId,
        'destination': entry.destinationId,
        if (entry.walletNameSnapshot != null)
          'walletNameSnapshot': entry.walletNameSnapshot,
        if (entry.destinationNameSnapshot != null)
          'destinationNameSnapshot': entry.destinationNameSnapshot,
        if (entry.categoryId != null) 'categoryId': entry.categoryId,
        if (entry.categoryNameSnapshot != null)
          'categoryNameSnapshot': entry.categoryNameSnapshot,
        if (entry.reminderId != null) 'reminderId': entry.reminderId,
        if (entry.reminderOccurrenceKey != null)
          'reminderOccurrenceKey': entry.reminderOccurrenceKey,
        if (entry.debtId != null) 'debtId': entry.debtId,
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
    'reminders': [
      for (final r in reminders.values)
        {
          'id': r.id,
          'title': r.title,
          'category': r.category.name,
          'amountPaise': r.amountPaise,
          'walletId': r.walletId,
          'frequency': r.frequency.storageName,
          'interval': r.interval,
          'startDay': r.startDay,
          'endDay': r.endDay,
          'timeMinutes': r.timeMinutes,
          'monthEndPolicy': r.monthEndPolicy.storageName,
          'advanceDays': r.advanceDays,
          'snoozeMinutes': r.snoozeMinutes,
          'note': r.note,
          'status': r.status.name,
          if (r.defaultDebitCategoryId != null)
            'defaultDebitCategoryId': r.defaultDebitCategoryId,
          if (r.defaultDebitCategoryNameSnapshot != null)
            'defaultDebitCategoryNameSnapshot':
                r.defaultDebitCategoryNameSnapshot,
        },
    ],
    'occurrences': [
      for (final o in occurrences.values)
        {
          'reminderId': o.reminderId,
          'occurrenceKey': o.occurrenceKey,
          'scheduledAt': o.scheduledAt.millisecondsSinceEpoch,
          'state': o.state.name,
          'walletId': o.walletId,
          'snoozedUntil': o.snoozedUntil?.millisecondsSinceEpoch,
          'entryId': o.entryId,
          'operationId': o.operationId,
          'recordedAmountPaise': o.recordedAmountPaise,
          'reversedByEntryId': o.reversedByEntryId,
        },
    ],
    'debts': [
      for (final d in debts.values)
        {
          'id': d.id,
          'borrowerName': d.borrowerName,
          'amountLentPaise': d.amountLentPaise,
          'repaidPaise': d.repaidPaise,
          'sourceWalletId': d.sourceWalletId,
          'sourceWalletNameSnapshot': d.sourceWalletNameSnapshot,
          'lentAt': d.lentAt.millisecondsSinceEpoch,
          'expectedRepaymentDay': d.expectedRepaymentDay,
          'note': d.note,
          'reminderEnabled': d.reminderEnabled,
          'reminderTimeMinutes': d.reminderTimeMinutes,
          'entryId': d.entryId,
          'cancelled': d.cancelled,
        },
    ],
    'debtRepayments': [
      for (final rep in debtRepayments.values)
        {
          'id': rep.id,
          'debtId': rep.debtId,
          'amountPaise': rep.amountPaise,
          'walletId': rep.walletId,
          'walletNameSnapshot': rep.walletNameSnapshot,
          'note': rep.note,
          'occurredAt': rep.occurredAt.millisecondsSinceEpoch,
          'reversed': rep.reversed,
        },
    ],
    'categories': [for (final c in categories.values) c.toJson()],
  };

  factory _MockAccount.fromJson(Map<String, dynamic> json) {
    final rawDigital = json['digitalWallets'] as List<dynamic>?;
    final digital = rawDigital == null
        ? null
        : [
            for (final item in rawDigital)
              DigitalWalletAccount(
                id: item['id'] as String,
                name: item['name'] as String,
                balancePaise: item['balancePaise'] as int,
                icon: WalletIcon.fromStorage(item['icon']),
                color: WalletColor.fromStorage(item['color']),
              ),
          ];
    final rawArchived = json['archivedWallets'] as List<dynamic>? ?? const [];
    final archived = [
      for (final item in rawArchived)
        DigitalWalletAccount(
          id: item['id'] as String,
          name: item['name'] as String,
          balancePaise: 0,
          icon: WalletIcon.fromStorage(item['icon']),
          color: WalletColor.fromStorage(item['color']),
          archived: true,
        ),
    ];
    final reminderMap = <String, FinancialReminder>{};
    for (final raw in json['reminders'] as List<dynamic>? ?? const []) {
      final r = raw as Map<String, dynamic>;
      reminderMap[r['id'] as String] = FinancialReminder(
        id: r['id'] as String,
        title: r['title'] as String,
        category: ReminderCategory.fromStorage(r['category']),
        amountPaise: r['amountPaise'] as int,
        walletId: r['walletId'] as String,
        frequency: RecurrenceFrequency.fromStorage(r['frequency']),
        interval: (r['interval'] as int?) ?? 1,
        startDay: r['startDay'] as String,
        endDay: r['endDay'] as String?,
        timeMinutes: r['timeMinutes'] as int,
        monthEndPolicy: MonthEndPolicy.fromStorage(r['monthEndPolicy']),
        advanceDays: (r['advanceDays'] as int?) ?? 0,
        snoozeMinutes: (r['snoozeMinutes'] as int?) ?? 60,
        note: (r['note'] as String?) ?? '',
        status: ReminderStatus.fromStorage(r['status']),
        defaultDebitCategoryId: r['defaultDebitCategoryId'] as String?,
        defaultDebitCategoryNameSnapshot:
            r['defaultDebitCategoryNameSnapshot'] as String?,
      );
    }
    final occMap = <String, ReminderOccurrenceRecord>{};
    for (final raw in json['occurrences'] as List<dynamic>? ?? const []) {
      final o = raw as Map<String, dynamic>;
      final rid = o['reminderId'] as String;
      final key = o['occurrenceKey'] as String;
      occMap[reminderOccurrenceDocId(rid, key)] = ReminderOccurrenceRecord(
        reminderId: rid,
        occurrenceKey: key,
        scheduledAt: DateTime.fromMillisecondsSinceEpoch(
          o['scheduledAt'] as int,
          isUtc: true,
        ),
        state: OccurrenceState.values.byName(o['state'] as String),
        walletId: o['walletId'] as String,
        snoozedUntil: o['snoozedUntil'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(
                o['snoozedUntil'] as int,
                isUtc: true,
              ),
        entryId: o['entryId'] as String?,
        operationId: o['operationId'] as String?,
        recordedAmountPaise: o['recordedAmountPaise'] as int?,
        reversedByEntryId: o['reversedByEntryId'] as String?,
      );
    }
    final debtMap = <String, DebtRecord>{};
    for (final raw in json['debts'] as List<dynamic>? ?? const []) {
      final d = raw as Map<String, dynamic>;
      debtMap[d['id'] as String] = DebtRecord(
        id: d['id'] as String,
        borrowerName: d['borrowerName'] as String,
        amountLentPaise: d['amountLentPaise'] as int,
        repaidPaise: (d['repaidPaise'] as int?) ?? 0,
        sourceWalletId: d['sourceWalletId'] as String,
        sourceWalletNameSnapshot: d['sourceWalletNameSnapshot'] as String?,
        lentAt: DateTime.fromMillisecondsSinceEpoch(
          d['lentAt'] as int,
          isUtc: true,
        ),
        expectedRepaymentDay: d['expectedRepaymentDay'] as String?,
        note: (d['note'] as String?) ?? '',
        reminderEnabled: d['reminderEnabled'] == true,
        reminderTimeMinutes: (d['reminderTimeMinutes'] as int?) ?? 540,
        entryId: d['entryId'] as String,
        cancelled: d['cancelled'] == true,
      );
    }
    final repMap = <String, DebtRepayment>{};
    for (final raw in json['debtRepayments'] as List<dynamic>? ?? const []) {
      final rep = raw as Map<String, dynamic>;
      repMap[rep['id'] as String] = DebtRepayment(
        id: rep['id'] as String,
        debtId: rep['debtId'] as String,
        amountPaise: rep['amountPaise'] as int,
        walletId: rep['walletId'] as String,
        walletNameSnapshot: rep['walletNameSnapshot'] as String?,
        note: (rep['note'] as String?) ?? '',
        occurredAt: DateTime.fromMillisecondsSinceEpoch(
          rep['occurredAt'] as int,
          isUtc: true,
        ),
        reversed: rep['reversed'] == true,
      );
    }
    final catMap = <String, TransactionCategory>{};
    for (final raw in json['categories'] as List<dynamic>? ?? const []) {
      final cat = TransactionCategory.fromJson(raw as Map<String, dynamic>);
      catMap[cat.id] = cat;
    }
    return _MockAccount(
      email: json['email'] as String,
      salt: json['salt'] as String,
      digest: json['digest'] as String,
      profile: json['username'] == null
          ? null
          : ProfileDraft(
              json['username'] as String,
              json['nickname'] as String,
            ),
      schemaVersion: (json['schemaVersion'] as int?) ?? 1,
      cashPaise: json['cashPaise'] as int,
      digitalPaise: json['digitalPaise'] as int,
      digitalWallets: digital,
      archivedWallets: archived,
      receipts: Map<String, String>.from(json['receipts'] as Map),
      reminders: reminderMap,
      occurrences: occMap,
      debts: debtMap,
      debtRepayments: repMap,
      categories: catMap,
      deletionPending: json['deletionPending'] == true,
      entries: (json['entries'] as Map<String, dynamic>).map((id, value) {
        final entry = value as Map<String, dynamic>;
        return MapEntry(
          id,
          LedgerEntry(
            id: id,
            kind: EntryKind.values.byName(entry['kind'] as String),
            walletId: entry['wallet'] as String,
            destinationId: entry['destination'] as String?,
            walletNameSnapshot: entry['walletNameSnapshot'] as String?,
            destinationNameSnapshot:
                entry['destinationNameSnapshot'] as String?,
            categoryId: entry['categoryId'] as String?,
            categoryNameSnapshot: entry['categoryNameSnapshot'] as String?,
            reminderId: entry['reminderId'] as String?,
            reminderOccurrenceKey: entry['reminderOccurrenceKey'] as String?,
            debtId: entry['debtId'] as String?,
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
}

class _MockAccountView implements WalletRepository, ProfileRepository {
  const _MockAccountView(this._workspace, this._uid);

  final MockWorkspace _workspace;
  final String _uid;

  @override
  Future<WalletBalance?> readBalance() async {
    final account = _workspace._state.accountFor(_uid);
    if (account.profile == null) return null;
    return account.toWalletBalance();
  }

  @override
  Future<String?> readNickname() async =>
      _workspace._state.accountFor(_uid).profile?.nickname;
}

class _MockLedger implements LedgerRepository, WalletManagementRepository {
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
  Future<void> addDigitalWallet({
    required String operationId,
    required String walletId,
    required String name,
    int openingBalancePaise = 0,
    WalletIcon icon = WalletIcon.bank,
    WalletColor color = WalletColor.indigo,
  }) => _workspace._change((state) {
    if (state
        .accountFor(_uid)
        .addWallet(
          operationId: operationId,
          walletId: walletId,
          name: name,
          openingBalancePaise: openingBalancePaise,
          icon: icon,
          color: color,
        )) {
      state.changed = true;
    }
  });

  @override
  Future<void> updateDigitalWallet({
    required String operationId,
    required String walletId,
    required String name,
    required WalletIcon icon,
    required WalletColor color,
  }) => _workspace._change((state) {
    if (state
        .accountFor(_uid)
        .updateWallet(
          operationId: operationId,
          walletId: walletId,
          name: name,
          icon: icon,
          color: color,
        )) {
      state.changed = true;
    }
  });

  @override
  Future<void> reorderDigitalWallets({
    required String operationId,
    required List<String> orderedIds,
  }) => _workspace._change((state) {
    if (state
        .accountFor(_uid)
        .reorderWallets(operationId: operationId, orderedIds: orderedIds)) {
      state.changed = true;
    }
  });

  @override
  Future<void> archiveDigitalWallet({
    required String operationId,
    required String walletId,
  }) => _workspace._change((state) {
    if (state
        .accountFor(_uid)
        .archiveWallet(operationId: operationId, walletId: walletId)) {
      state.changed = true;
    }
  });

  @override
  Future<void> restoreDigitalWallet({
    required String operationId,
    required String walletId,
  }) => _workspace._change((state) {
    if (state
        .accountFor(_uid)
        .restoreWallet(operationId: operationId, walletId: walletId)) {
      state.changed = true;
    }
  });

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

class _MockReminders implements ReminderRepository {
  const _MockReminders(this._workspace, this._uid);

  final MockWorkspace _workspace;
  final String _uid;

  @override
  Future<List<FinancialReminder>> fetchReminders() async {
    final account = _workspace._state.accountFor(_uid);
    return account.reminders.values.toList(growable: false);
  }

  @override
  Future<List<ReminderOccurrenceRecord>> fetchOccurrences({
    String? reminderId,
  }) async {
    final account = _workspace._state.accountFor(_uid);
    return account.occurrences.values
        .where((o) => reminderId == null || o.reminderId == reminderId)
        .toList(growable: false);
  }

  @override
  Future<void> saveReminder(FinancialReminder reminder) =>
      _workspace._change((state) {
        final account = state.accountFor(_uid);
        account.reminders[reminder.id] = reminder;
        state.changed = true;
      });

  @override
  Future<void> deleteReminder(String reminderId) => _workspace._change((state) {
    final account = state.accountFor(_uid);
    account.reminders.remove(reminderId);
    state.changed = true;
  });

  @override
  Future<void> skipOccurrence({
    required FinancialReminder reminder,
    required String occurrenceKey,
    required DateTime scheduledAt,
  }) => _workspace._change((state) {
    final account = state.accountFor(_uid);
    final id = reminderOccurrenceDocId(reminder.id, occurrenceKey);
    final existing = account.occurrences[id];
    if (existing?.state.isTerminal == true) return;
    account.occurrences[id] = ReminderOccurrenceRecord(
      reminderId: reminder.id,
      occurrenceKey: occurrenceKey,
      scheduledAt: scheduledAt,
      state: OccurrenceState.skipped,
      walletId: reminder.walletId,
    );
    state.changed = true;
  });

  @override
  Future<void> snoozeOccurrence({
    required FinancialReminder reminder,
    required String occurrenceKey,
    required DateTime scheduledAt,
    required DateTime snoozedUntil,
  }) => _workspace._change((state) {
    final account = state.accountFor(_uid);
    final id = reminderOccurrenceDocId(reminder.id, occurrenceKey);
    final existing = account.occurrences[id];
    if (existing?.state.isTerminal == true) return;
    account.occurrences[id] = ReminderOccurrenceRecord(
      reminderId: reminder.id,
      occurrenceKey: occurrenceKey,
      scheduledAt: scheduledAt,
      state: OccurrenceState.snoozed,
      walletId: reminder.walletId,
      snoozedUntil: snoozedUntil,
    );
    state.changed = true;
  });
}

class _MockDebts implements DebtRepository {
  _MockDebts(this._workspace, this._uid);

  final MockWorkspace _workspace;
  final String _uid;

  @override
  Future<List<DebtRecord>> fetchDebts() async {
    final account = _workspace._state.accountFor(_uid);
    final list = account.debts.values.toList()
      ..sort((a, b) => b.lentAt.compareTo(a.lentAt));
    return list;
  }

  @override
  Future<List<DebtRepayment>> fetchRepayments({String? debtId}) async {
    final account = _workspace._state.accountFor(_uid);
    final list =
        account.debtRepayments.values
            .where((r) => debtId == null || r.debtId == debtId)
            .toList()
          ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    return list;
  }

  @override
  Future<void> createDebt({
    required String operationId,
    required String debtId,
    required String borrowerName,
    required int amountPaise,
    required String sourceWalletId,
    required DateTime lentAt,
    String? expectedRepaymentDay,
    String note = '',
    bool reminderEnabled = false,
    int reminderTimeMinutes = 540,
  }) => _workspace._change((state) {
    final account = state.accountFor(_uid);
    if (account.receipts.containsKey(operationId)) return;
    final name = borrowerName.trim();
    if (name.isEmpty || name.runes.length > maxBorrowerNameLength) {
      throw const LedgerFailure('Enter a valid borrower name.');
    }
    if (!isValidDebtId(debtId)) {
      throw const LedgerFailure('TrackX couldn’t identify this debt record.');
    }
    final trimmed = note.trim();
    final ledgerNote = trimmed.isEmpty
        ? 'Lent to $name'
        : 'Lent to $name · $trimmed';
    final capped = ledgerNote.runes.length > maxNoteLength
        ? String.fromCharCodes(ledgerNote.runes.take(maxNoteLength))
        : ledgerNote;
    final snapName = account.toWalletBalance().nameFor(sourceWalletId);
    final intent = LedgerIntent(
      operationId: operationId,
      kind: EntryKind.debt,
      walletId: sourceWalletId,
      walletNameSnapshot: snapName,
      debtId: debtId,
      amountPaise: amountPaise,
      note: capped,
      occurredAt: lentAt,
    );
    account.commit(intent);
    account.debts[debtId] = DebtRecord(
      id: debtId,
      borrowerName: name,
      amountLentPaise: amountPaise,
      repaidPaise: 0,
      sourceWalletId: sourceWalletId,
      sourceWalletNameSnapshot: snapName,
      lentAt: lentAt.toUtc(),
      expectedRepaymentDay: expectedRepaymentDay,
      note: trimmed,
      reminderEnabled: reminderEnabled,
      reminderTimeMinutes: reminderTimeMinutes,
      entryId: operationId,
    );
    state.changed = true;
  });

  @override
  Future<void> recordRepayment({
    required String operationId,
    required String debtId,
    required int amountPaise,
    required String receivingWalletId,
    required DateTime occurredAt,
    String note = '',
  }) => _workspace._change((state) {
    final account = state.accountFor(_uid);
    if (account.receipts.containsKey(operationId)) return;
    final debt = account.debts[debtId];
    if (debt == null) {
      throw const LedgerFailure('This debt record could not be found.');
    }
    if (debt.cancelled) {
      throw const LedgerFailure('This debt has already been cancelled.');
    }
    if (amountPaise < 1 || amountPaise > debt.outstandingPaise) {
      throw const LedgerFailure(
        'Repayment amount cannot exceed the remaining outstanding debt.',
      );
    }
    final trimmed = note.trim();
    final ledgerNote = trimmed.isEmpty
        ? 'Repayment from ${debt.borrowerName}'
        : 'Repayment from ${debt.borrowerName} · $trimmed';
    final capped = ledgerNote.runes.length > maxNoteLength
        ? String.fromCharCodes(ledgerNote.runes.take(maxNoteLength))
        : ledgerNote;
    final snapName = account.toWalletBalance().nameFor(receivingWalletId);
    final intent = LedgerIntent(
      operationId: operationId,
      kind: EntryKind.repayment,
      walletId: receivingWalletId,
      walletNameSnapshot: snapName,
      debtId: debtId,
      amountPaise: amountPaise,
      note: capped,
      occurredAt: occurredAt,
    );
    account.commit(intent);
    account.debts[debtId] = DebtRecord(
      id: debt.id,
      borrowerName: debt.borrowerName,
      amountLentPaise: debt.amountLentPaise,
      repaidPaise: debt.repaidPaise + amountPaise,
      sourceWalletId: debt.sourceWalletId,
      sourceWalletNameSnapshot: debt.sourceWalletNameSnapshot,
      lentAt: debt.lentAt,
      expectedRepaymentDay: debt.expectedRepaymentDay,
      note: debt.note,
      reminderEnabled: debt.reminderEnabled,
      reminderTimeMinutes: debt.reminderTimeMinutes,
      entryId: debt.entryId,
      cancelled: debt.cancelled,
    );
    account.debtRepayments[operationId] = DebtRepayment(
      id: operationId,
      debtId: debtId,
      amountPaise: amountPaise,
      walletId: receivingWalletId,
      walletNameSnapshot: snapName,
      note: trimmed,
      occurredAt: occurredAt.toUtc(),
    );
    state.changed = true;
  });

  @override
  Future<void> updateDebt({
    required String debtId,
    required String borrowerName,
    String? expectedRepaymentDay,
    required String note,
    required bool reminderEnabled,
    required int reminderTimeMinutes,
  }) => _workspace._change((state) {
    final account = state.accountFor(_uid);
    final debt = account.debts[debtId];
    if (debt == null) {
      throw const LedgerFailure('This debt record could not be found.');
    }
    final name = borrowerName.trim();
    if (name.isEmpty || name.runes.length > maxBorrowerNameLength) {
      throw const LedgerFailure('Enter a valid borrower name.');
    }
    account.debts[debtId] = DebtRecord(
      id: debt.id,
      borrowerName: name,
      amountLentPaise: debt.amountLentPaise,
      repaidPaise: debt.repaidPaise,
      sourceWalletId: debt.sourceWalletId,
      sourceWalletNameSnapshot: debt.sourceWalletNameSnapshot,
      lentAt: debt.lentAt,
      expectedRepaymentDay: expectedRepaymentDay,
      note: note.trim(),
      reminderEnabled: reminderEnabled,
      reminderTimeMinutes: reminderTimeMinutes,
      entryId: debt.entryId,
      cancelled: debt.cancelled,
    );
    state.changed = true;
  });

  @override
  Future<void> cancelDebt({
    required String operationId,
    required DebtRecord debt,
  }) => _workspace._change((state) {
    final account = state.accountFor(_uid);
    final current = account.debts[debt.id];
    if (current == null || current.cancelled) return;
    if (current.repaidPaise > 0) {
      throw const LedgerFailure(
        'Reverse repayments before cancelling this debt.',
      );
    }
    final entry = account.entries[current.entryId];
    if (entry == null) {
      throw const LedgerFailure('The original debt transaction was not found.');
    }
    account.commit(LedgerIntent.reverse(entry));
    state.changed = true;
  });
}

class _MockCategories implements CategoryRepository {
  const _MockCategories(this._workspace, this._uid);

  final MockWorkspace _workspace;
  final String _uid;

  @override
  Future<List<TransactionCategory>> fetchCategories({
    CategoryKind? kind,
    bool includeArchived = true,
  }) async {
    final account = _workspace._state.accountFor(_uid);
    final merged = DefaultCategoryCatalog.mergeWithOverrides(
      account.categories.values,
      kind: kind,
    );
    return includeArchived
        ? merged
        : merged.where((c) => !c.archived).toList(growable: false);
  }

  @override
  Future<TransactionCategory> createCategory({
    required CategoryKind kind,
    required String name,
    required CategoryIcon icon,
    required CategoryColor color,
  }) => _workspace._change((state) {
    final account = state.accountFor(_uid);
    final merged = DefaultCategoryCatalog.mergeWithOverrides(
      account.categories.values,
      kind: kind,
    );
    if (merged.length >= maxCategoriesPerKind) {
      throw CategoryFailure(
        'You can keep up to $maxCategoriesPerKind ${kind.label.toLowerCase()} categories.',
      );
    }
    final err = validateCategoryName(name, kind: kind, existing: merged);
    if (err != null) throw CategoryFailure(err);

    final active = merged.where((c) => !c.archived);
    final nextOrder = active.isEmpty
        ? 0
        : (active.map((c) => c.sortOrder).reduce((a, b) => a > b ? a : b) + 1)
              .clamp(0, 100);
    final now = DateTime.now().toUtc();
    final created = TransactionCategory(
      id: newCustomCategoryId(),
      kind: kind,
      name: name.trim(),
      icon: icon,
      color: color,
      sortOrder: nextOrder,
      isDefault: false,
      archived: false,
      createdAt: now,
      updatedAt: now,
    );
    account.categories[created.id] = created;
    state.changed = true;
    return created;
  });

  @override
  Future<TransactionCategory> updateCategory({
    required String id,
    required String name,
    required CategoryIcon icon,
    required CategoryColor color,
  }) => _workspace._change((state) {
    final account = state.accountFor(_uid);
    final merged = DefaultCategoryCatalog.mergeWithOverrides(
      account.categories.values,
    );
    final target = merged.where((c) => c.id == id).firstOrNull;
    if (target == null) {
      throw const CategoryFailure('Category could not be found.');
    }
    final err = validateCategoryName(
      name,
      kind: target.kind,
      existing: merged,
      excludeId: id,
    );
    if (err != null) throw CategoryFailure(err);
    final updated = target.copyWith(
      name: name.trim(),
      icon: icon,
      color: color,
      createdAt: target.createdAt ?? DateTime.now().toUtc(),
      updatedAt: DateTime.now().toUtc(),
    );
    account.categories[id] = updated;
    state.changed = true;
    return updated;
  });

  @override
  Future<void> reorderCategories(CategoryKind kind, List<String> orderedIds) =>
      _workspace._change((state) {
        final account = state.accountFor(_uid);
        final merged = DefaultCategoryCatalog.mergeWithOverrides(
          account.categories.values,
          kind: kind,
        );
        final activeMap = {
          for (final c in merged)
            if (!c.archived) c.id: c,
        };
        if (orderedIds.length != activeMap.length ||
            orderedIds.toSet().length != orderedIds.length ||
            !orderedIds.every(activeMap.containsKey)) {
          throw const CategoryFailure(
            'Refresh categories and try reordering again.',
          );
        }
        final now = DateTime.now().toUtc();
        for (var i = 0; i < orderedIds.length; i++) {
          final item = activeMap[orderedIds[i]]!;
          account.categories[item.id] = item.copyWith(
            sortOrder: i,
            createdAt: item.createdAt ?? now,
            updatedAt: now,
          );
        }
        state.changed = true;
      });

  @override
  Future<TransactionCategory> archiveCategory(String id) =>
      _setArchived(id, true);

  @override
  Future<TransactionCategory> restoreCategory(String id) =>
      _setArchived(id, false);

  Future<TransactionCategory> _setArchived(String id, bool archived) =>
      _workspace._change((state) {
        final account = state.accountFor(_uid);
        final merged = DefaultCategoryCatalog.mergeWithOverrides(
          account.categories.values,
        );
        final target = merged.where((c) => c.id == id).firstOrNull;
        if (target == null) {
          throw const CategoryFailure('Category could not be found.');
        }
        if (target.archived == archived) return target;
        final now = DateTime.now().toUtc();
        final updated = target.copyWith(
          archived: archived,
          createdAt: target.createdAt ?? now,
          updatedAt: now,
          archivedAt: archived ? () => now : () => null,
        );
        account.categories[id] = updated;
        state.changed = true;
        return updated;
      });
}

class _MockAccountDeletion implements AccountDeletionRepository {
  const _MockAccountDeletion(this._workspace, this._uid);

  final MockWorkspace _workspace;
  final String _uid;

  @override
  Future<bool> hasPendingDeletion() async =>
      _workspace._state.accounts[_uid]?.deletionPending ?? false;

  @override
  Future<bool> hasCloudAccountData() async {
    final account = _workspace._state.accounts[_uid];
    if (account == null) return false;
    if (account.profile != null || account.deletionPending) return true;
    return !await verifySubcollectionsEmpty();
  }

  @override
  Future<void> activateDeletionLock() => _workspace._change((state) {
    final account = state.accountFor(_uid);
    if (!account.deletionPending) {
      account.deletionPending = true;
      state.changed = true;
    }
  });

  @override
  Future<int> deleteNextBatch({
    required String collection,
    int limit = accountDeletionBatchLimit,
  }) => _workspace._change((state) {
    final account = state.accounts[_uid];
    if (account == null) return 0;
    final clamped = limit.clamp(1, accountDeletionBatchLimit);
    var removed = 0;
    switch (collection) {
      case 'transactions':
        removed = _takeKeys(account.entries, clamped);
        if (removed > 0) account._sortedEntries = null;
      case 'operations':
        removed = _takeKeys(account.receipts, clamped);
      case 'walletOps':
        removed = 0;
      case 'archivedWallets':
        final count = account.archivedWallets.length < clamped
            ? account.archivedWallets.length
            : clamped;
        if (count > 0) {
          account.archivedWallets.removeRange(0, count);
        }
        removed = count;
      case 'categories':
        removed = _takeKeys(account.categories, clamped);
      case 'reminders':
        removed = _takeKeys(account.reminders, clamped);
      case 'reminderOccurrences':
        removed = _takeKeys(account.occurrences, clamped);
      case 'debts':
        removed = _takeKeys(account.debts, clamped);
      case 'debtRepayments':
        removed = _takeKeys(account.debtRepayments, clamped);
      default:
        removed = 0;
    }
    if (removed > 0) state.changed = true;
    return removed;
  });

  static int _takeKeys<K, V>(Map<K, V> map, int count) {
    final keys = map.keys.take(count).toList();
    for (final key in keys) {
      map.remove(key);
    }
    return keys.length;
  }

  @override
  Future<bool> verifySubcollectionsEmpty() async {
    final account = _workspace._state.accounts[_uid];
    if (account == null) return true;
    return account.entries.isEmpty &&
        account.receipts.isEmpty &&
        account.archivedWallets.isEmpty &&
        account.categories.isEmpty &&
        account.reminders.isEmpty &&
        account.occurrences.isEmpty &&
        account.debts.isEmpty &&
        account.debtRepayments.isEmpty;
  }

  @override
  Future<void> deleteRootDocuments() => _workspace._change((state) {
    final account = state.accounts[_uid];
    if (account == null) return;
    account
      ..profile = null
      ..cashPaise = 0
      ..schemaVersion = 1;
    account.digitalWallets.clear();
    state.changed = true;
  });

  @override
  Future<void> clearDeletionLock() => _workspace._change((state) {
    final account = state.accounts[_uid];
    if (account == null) return;
    if (account.deletionPending) {
      account.deletionPending = false;
      state.changed = true;
    }
  });
}
