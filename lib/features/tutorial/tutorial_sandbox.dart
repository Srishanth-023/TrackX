import '../../core/reporting_time.dart';
import '../categories/categories.dart';
import '../debts/debts.dart';
import '../home/home_view_model.dart';
import '../ledger/ledger.dart';
import '../wallets/wallets.dart';

class TutorialSandbox
    implements
        WalletRepository,
        ProfileRepository,
        LedgerRepository,
        DebtRepository,
        CategoryRepository {
  TutorialSandbox({bool multiWallet = true, DateTime? now}) {
    final anchor = reportingTime(now ?? DateTime.now());
    _balance = multiWallet
        ? const WalletBalance(
            cashPaise: 250000, // ₹2,500
            digitalWallets: [
              DigitalWalletAccount(
                id: 'dw_000000000001',
                name: 'Bank (Demo)',
                balancePaise: 850000, // ₹8,500
                icon: WalletIcon.bank,
                color: WalletColor.indigo,
              ),
              DigitalWalletAccount(
                id: 'dw_000000000002',
                name: 'UPI (Demo)',
                balancePaise: 400000, // ₹4,000
                icon: WalletIcon.upi,
                color: WalletColor.teal,
              ),
            ],
            revision: 1,
          )
        : const WalletBalance(
            cashPaise: 250000,
            digitalPaise: 1250000,
            revision: 1,
          );

    final primaryDigitalId = _balance.primaryDigital.id;
    final primaryDigitalName = _balance.primaryDigital.name;

    _entries = [
      LedgerEntry(
        id: '00000000000000000000000000000001',
        kind: EntryKind.credit,
        walletId: primaryDigitalId,
        walletNameSnapshot: primaryDigitalName,
        categoryId: 'cat_cr_salary',
        categoryNameSnapshot: 'Salary',
        amountPaise: 1500000,
        adjustmentDirection: 0,
        note: 'Salary (Demo)',
        occurredAt: anchor.subtract(const Duration(days: 2)),
        revision: 0,
      ),
      LedgerEntry(
        id: '00000000000000000000000000000002',
        kind: EntryKind.debit,
        walletId: cashWalletId,
        walletNameSnapshot: 'Cash',
        categoryId: 'cat_db_groceries',
        categoryNameSnapshot: 'Groceries',
        amountPaise: 45000,
        adjustmentDirection: 0,
        note: 'Groceries (Demo)',
        occurredAt: anchor.subtract(const Duration(days: 1)),
        revision: 0,
      ),
      LedgerEntry(
        id: '00000000000000000000000000000003',
        kind: EntryKind.debit,
        walletId: primaryDigitalId,
        walletNameSnapshot: primaryDigitalName,
        categoryId: 'cat_db_food',
        categoryNameSnapshot: 'Food',
        amountPaise: 18000,
        adjustmentDirection: 0,
        note: 'Coffee & snacks (Demo)',
        occurredAt: anchor.subtract(const Duration(hours: 5)),
        revision: 0,
      ),
    ];

    _debts = [
      DebtRecord(
        id: 'db_000000000000000000000001',
        borrowerName: 'Alex (Demo)',
        amountLentPaise: 100000, // ₹1,000
        repaidPaise: 25000, // ₹250
        sourceWalletId: primaryDigitalId,
        sourceWalletNameSnapshot: primaryDigitalName,
        lentAt: anchor.subtract(const Duration(days: 3)),
        note: 'Lunch split (Demo)',
        entryId: '00000000000000000000000000000004',
      ),
    ];
    _repayments = [
      DebtRepayment(
        id: 'demo_rep_1',
        debtId: 'db_000000000000000000000001',
        amountPaise: 25000,
        walletId: cashWalletId,
        walletNameSnapshot: 'Cash',
        occurredAt: anchor.subtract(const Duration(days: 1)),
        note: 'Partial repayment (Demo)',
      ),
    ];
  }

  late WalletBalance _balance;
  late List<LedgerEntry> _entries;
  late List<DebtRecord> _debts;
  late List<DebtRepayment> _repayments;
  int _seq = 100;

  // Cached: a new instance per rebuild made HomePage reload on every step.
  late final HomeViewModel homeViewModel = HomeViewModel(
    wallet: this,
    profile: this,
  );

  @override
  Future<WalletBalance> readBalance() async => _balance;

  @override
  Future<String?> readNickname() async => 'Demo';

  String _walletName(String walletId) => _balance.nameFor(walletId);

  String _nextHexId() {
    final value = _seq++;
    return value.toRadixString(16).padLeft(32, '0');
  }

  void _updateWalletBalance(String walletId, int newPaise) {
    if (newPaise < 0 || newPaise > maxWalletPaise) {
      throw const LedgerFailure('Balance must stay within wallet limits.');
    }
    if (isCashWalletId(walletId)) {
      _balance = WalletBalance(
        cashPaise: newPaise,
        digitalWallets: _balance.digitalWallets,
        archivedWallets: _balance.archivedWallets,
        schemaVersion: _balance.schemaVersion,
        revision: _balance.revision + 1,
        lastOperationId: _balance.lastOperationId,
      );
      return;
    }
    final updated = [
      for (final dw in _balance.digitalWallets)
        dw.id == walletId ? dw.copyWith(balancePaise: newPaise) : dw,
    ];
    _balance = WalletBalance(
      cashPaise: _balance.cashPaise,
      digitalWallets: updated,
      archivedWallets: _balance.archivedWallets,
      schemaVersion: _balance.schemaVersion,
      revision: _balance.revision + 1,
      lastOperationId: _balance.lastOperationId,
    );
  }

  @override
  Future<void> commit(LedgerIntent intent) async {
    if (intent.isReversal) {
      final targetId = intent.entryId;
      final index = _entries.indexWhere((e) => e.id == targetId);
      if (index < 0) {
        throw const LedgerFailure('Entry not found in tutorial sandbox.');
      }
      final target = _entries[index];
      if (target.reversedByEntryId != null) {
        throw const LedgerFailure('This entry has already been reversed.');
      }
      final current = _balance.balanceFor(target.walletId) ?? 0;
      final delta = switch (target.kind) {
        EntryKind.credit || EntryKind.repayment => -target.amountPaise,
        EntryKind.debit || EntryKind.debt => target.amountPaise,
        _ => 0,
      };
      _updateWalletBalance(target.walletId, current + delta);
      final revId = _nextHexId();
      _entries[index] = LedgerEntry(
        id: target.id,
        kind: target.kind,
        walletId: target.walletId,
        walletNameSnapshot: target.walletNameSnapshot,
        amountPaise: target.amountPaise,
        adjustmentDirection: target.adjustmentDirection,
        note: target.note,
        occurredAt: target.occurredAt,
        destinationId: target.destinationId,
        destinationNameSnapshot: target.destinationNameSnapshot,
        debtId: target.debtId,
        revision: target.revision,
        reversedByEntryId: revId,
      );
      _entries.add(
        LedgerEntry(
          id: revId,
          kind: EntryKind.reversal,
          walletId: target.walletId,
          walletNameSnapshot: target.walletNameSnapshot,
          amountPaise: target.amountPaise,
          adjustmentDirection: 0,
          note: intent.note,
          occurredAt: intent.occurredAt,
          reversesEntryId: target.id,
          revision: 0,
        ),
      );
      return;
    }

    if (intent.isEdit) {
      final index = _entries.indexWhere((e) => e.id == intent.entryId);
      if (index < 0) {
        throw const LedgerFailure('Entry not found in tutorial sandbox.');
      }
      final existing = _entries[index];
      _entries[index] = LedgerEntry(
        id: existing.id,
        kind: existing.kind,
        walletId: intent.walletId,
        walletNameSnapshot: _walletName(intent.walletId),
        amountPaise: intent.amountPaise,
        adjustmentDirection: existing.adjustmentDirection,
        note: intent.note,
        occurredAt: intent.occurredAt,
        destinationId: intent.destinationId,
        destinationNameSnapshot: intent.destinationId == null
            ? null
            : _walletName(intent.destinationId!),
        debtId: existing.debtId,
        revision: existing.revision + 1,
        reversedByEntryId: existing.reversedByEntryId,
      );
      return;
    }

    var adjustmentDirection = 0;
    switch (intent.kind) {
      case EntryKind.credit:
        final current = _balance.balanceFor(intent.walletId) ?? 0;
        _updateWalletBalance(intent.walletId, current + intent.amountPaise);
      case EntryKind.debit:
        final current = _balance.balanceFor(intent.walletId) ?? 0;
        if (current < intent.amountPaise) {
          throw const LedgerFailure('Insufficient balance in selected wallet.');
        }
        _updateWalletBalance(intent.walletId, current - intent.amountPaise);
      case EntryKind.adjustment:
        final current = _balance.balanceFor(intent.walletId) ?? 0;
        adjustmentDirection = (intent.amountPaise - current).sign;
        _updateWalletBalance(intent.walletId, intent.amountPaise);
      case EntryKind.transfer:
        final destId = intent.destinationId;
        if (destId == null || destId == intent.walletId) {
          throw const LedgerFailure('Select a different destination wallet.');
        }
        final fromCurrent = _balance.balanceFor(intent.walletId) ?? 0;
        if (fromCurrent < intent.amountPaise) {
          throw const LedgerFailure('Insufficient balance in source wallet.');
        }
        final toCurrent = _balance.balanceFor(destId) ?? 0;
        _updateWalletBalance(intent.walletId, fromCurrent - intent.amountPaise);
        _updateWalletBalance(destId, toCurrent + intent.amountPaise);
      case EntryKind.reversal:
      case EntryKind.debt:
      case EntryKind.repayment:
        break;
    }

    _entries.add(
      LedgerEntry(
        id: intent.operationId,
        kind: intent.kind,
        walletId: intent.walletId,
        walletNameSnapshot: _walletName(intent.walletId),
        amountPaise: intent.amountPaise,
        adjustmentDirection: adjustmentDirection,
        note: intent.note,
        occurredAt: intent.occurredAt,
        destinationId: intent.destinationId,
        destinationNameSnapshot: intent.destinationId == null
            ? null
            : _walletName(intent.destinationId!),
        revision: 0,
      ),
    );
  }

  @override
  Future<LedgerPage> fetchPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    int limit = 25,
  }) async {
    final sorted = [..._entries]
      ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    final filtered = sorted.where((entry) {
      if (start != null && entry.occurredAt.isBefore(start)) return false;
      if (end != null && !entry.occurredAt.isBefore(end)) return false;
      return true;
    }).toList();
    return LedgerPage(filtered.take(limit).toList(), null);
  }

  @override
  Future<List<DebtRecord>> fetchDebts() async => List.unmodifiable(_debts);

  @override
  Future<List<DebtRepayment>> fetchRepayments({String? debtId}) async =>
      debtId == null
      ? List.unmodifiable(_repayments)
      : _repayments.where((r) => r.debtId == debtId).toList();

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
  }) async {
    final current = _balance.balanceFor(sourceWalletId) ?? 0;
    if (current < amountPaise) {
      throw const LedgerFailure('Insufficient balance in selected wallet.');
    }
    _updateWalletBalance(sourceWalletId, current - amountPaise);
    final entryId = _nextHexId();
    _entries.add(
      LedgerEntry(
        id: entryId,
        kind: EntryKind.debt,
        walletId: sourceWalletId,
        walletNameSnapshot: _walletName(sourceWalletId),
        amountPaise: amountPaise,
        adjustmentDirection: 0,
        note: note.isEmpty ? 'Lent to $borrowerName' : note,
        occurredAt: lentAt,
        debtId: debtId,
        revision: 0,
      ),
    );
    _debts.insert(
      0,
      DebtRecord(
        id: debtId,
        borrowerName: borrowerName,
        amountLentPaise: amountPaise,
        repaidPaise: 0,
        sourceWalletId: sourceWalletId,
        sourceWalletNameSnapshot: _walletName(sourceWalletId),
        lentAt: lentAt,
        expectedRepaymentDay: expectedRepaymentDay,
        note: note,
        reminderEnabled: reminderEnabled,
        reminderTimeMinutes: reminderTimeMinutes,
        entryId: entryId,
      ),
    );
  }

  @override
  Future<void> recordRepayment({
    required String operationId,
    required String debtId,
    required int amountPaise,
    required String receivingWalletId,
    required DateTime occurredAt,
    String note = '',
  }) async {
    final index = _debts.indexWhere((d) => d.id == debtId);
    if (index < 0) throw const LedgerFailure('Debt record not found.');
    final debt = _debts[index];
    final current = _balance.balanceFor(receivingWalletId) ?? 0;
    _updateWalletBalance(receivingWalletId, current + amountPaise);
    final entryId = _nextHexId();
    _entries.add(
      LedgerEntry(
        id: entryId,
        kind: EntryKind.repayment,
        walletId: receivingWalletId,
        walletNameSnapshot: _walletName(receivingWalletId),
        amountPaise: amountPaise,
        adjustmentDirection: 0,
        note: note.isEmpty ? 'Repayment from ${debt.borrowerName}' : note,
        occurredAt: occurredAt,
        debtId: debtId,
        revision: 0,
      ),
    );
    _debts[index] = DebtRecord(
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
    );
    _repayments.insert(
      0,
      DebtRepayment(
        id: 'demo_rep_${_seq++}',
        debtId: debtId,
        amountPaise: amountPaise,
        walletId: receivingWalletId,
        walletNameSnapshot: _walletName(receivingWalletId),
        occurredAt: occurredAt,
        note: note,
      ),
    );
  }

  @override
  Future<void> updateDebt({
    required String debtId,
    required String borrowerName,
    String? expectedRepaymentDay,
    required String note,
    required bool reminderEnabled,
    required int reminderTimeMinutes,
  }) async {
    final index = _debts.indexWhere((d) => d.id == debtId);
    if (index < 0) return;
    final debt = _debts[index];
    _debts[index] = DebtRecord(
      id: debt.id,
      borrowerName: borrowerName,
      amountLentPaise: debt.amountLentPaise,
      repaidPaise: debt.repaidPaise,
      sourceWalletId: debt.sourceWalletId,
      sourceWalletNameSnapshot: debt.sourceWalletNameSnapshot,
      lentAt: debt.lentAt,
      expectedRepaymentDay: expectedRepaymentDay,
      note: note,
      reminderEnabled: reminderEnabled,
      reminderTimeMinutes: reminderTimeMinutes,
      entryId: debt.entryId,
      cancelled: debt.cancelled,
    );
  }

  @override
  Future<void> cancelDebt({
    required String operationId,
    required DebtRecord debt,
  }) async {
    final index = _debts.indexWhere((d) => d.id == debt.id);
    if (index < 0) return;
    _debts[index] = DebtRecord(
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
    );
  }

  final List<TransactionCategory> _categories = List<TransactionCategory>.of(
    DefaultCategoryCatalog.allDefaults,
  );

  @override
  Future<List<TransactionCategory>> fetchCategories({
    CategoryKind? kind,
    bool includeArchived = true,
  }) async => _categories
      .where(
        (c) =>
            (kind == null || c.kind == kind) &&
            (includeArchived || !c.archived),
      )
      .toList(growable: false);

  @override
  Future<TransactionCategory> createCategory({
    required CategoryKind kind,
    required String name,
    required CategoryIcon icon,
    required CategoryColor color,
  }) async {
    final created = TransactionCategory(
      id: newCustomCategoryId(),
      kind: kind,
      name: name.trim(),
      icon: icon,
      color: color,
      sortOrder: _categories.where((c) => c.kind == kind).length,
      isDefault: false,
    );
    _categories.add(created);
    return created;
  }

  @override
  Future<TransactionCategory> updateCategory({
    required String id,
    required String name,
    required CategoryIcon icon,
    required CategoryColor color,
  }) async {
    final idx = _categories.indexWhere((c) => c.id == id);
    final updated = _categories[idx].copyWith(
      name: name.trim(),
      icon: icon,
      color: color,
    );
    _categories[idx] = updated;
    return updated;
  }

  @override
  Future<void> reorderCategories(
    CategoryKind kind,
    List<String> orderedIds,
  ) async {}

  @override
  Future<TransactionCategory> archiveCategory(String id) async {
    final idx = _categories.indexWhere((c) => c.id == id);
    final updated = _categories[idx].copyWith(archived: true);
    _categories[idx] = updated;
    return updated;
  }

  @override
  Future<TransactionCategory> restoreCategory(String id) async {
    final idx = _categories.indexWhere((c) => c.id == id);
    final updated = _categories[idx].copyWith(archived: false);
    _categories[idx] = updated;
    return updated;
  }
}
