import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/finance_widgets.dart';
import '../../core/e2ee/e2ee_crypto.dart';
import '../../core/firestore_requests.dart';
import '../../app/trackx_brand.dart';
import '../../app/trackx_header.dart';
import '../../app/trackx_theme.dart';
import '../../core/format_rupees.dart';
import '../../core/reporting_time.dart';
import '../analytics/cash_flow.dart';
import '../categories/categories.dart';
import '../debts/debt_management_page.dart';
import '../debts/debts.dart';
import '../ledger/ledger.dart';
import '../ledger/ledger_dialog.dart';
import '../ledger/reversal_sheet.dart';
import '../tutorial/tutorial_models.dart';
import '../wallets/wallets.dart';
import 'home_view_model.dart';

class DebitPrefill {
  const DebitPrefill({
    required this.token,
    this.amountPaise,
    this.walletId,
    this.note,
    this.categoryId,
    this.categoryNameSnapshot,
    this.reminderId,
    this.reminderOccurrenceKey,
    this.reminderTitle,
  });

  final int token;
  final int? amountPaise;
  final String? walletId;
  final String? note;
  final String? categoryId;
  final String? categoryNameSnapshot;
  final String? reminderId;
  final String? reminderOccurrenceKey;
  final String? reminderTitle;
}

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.viewModel,
    required this.hasSampleData,
    this.ledger,
    this.refreshRevision = 0,
    this.active = true,
    this.onUnconfirmed,
    this.onPendingOperation,
    this.onVerifiedBalance,
    this.debitRequest = 0,
    this.debitPrefill,
    this.initialPending,
    this.blockedByOtherOperation = false,
    this.onProfile,
    this.onManageWallets,
    this.onOpenCategories,
    this.onOpenDebts,
    this.debts,
    this.categories,
    this.onViewLogs,
    this.onLedgerChanged,
    this.monthlySnapshot,
    this.tutorialKeyFor,
    this.onTutorialModalChanged,
    this.onTutorialSnackBarChanged,
    this.defaultWalletId,
    this.visibilityScope,
    this.amountsVisible,
    this.onToggleAmountsVisible,
    this.protectionBanner,
  });

  final HomeViewModel viewModel;
  final bool hasSampleData;
  final LedgerRepository? ledger;
  final bool active;
  final int refreshRevision;
  final ValueChanged<bool>? onUnconfirmed;
  final ValueChanged<LedgerIntent?>? onPendingOperation;
  final ValueChanged<WalletBalance>? onVerifiedBalance;
  final int debitRequest;
  final DebitPrefill? debitPrefill;
  final LedgerIntent? initialPending;
  final bool blockedByOtherOperation;
  final VoidCallback? onProfile;
  final VoidCallback? onManageWallets;
  final VoidCallback? onOpenCategories;
  final VoidCallback? onOpenDebts;
  final DebtRepository? debts;
  final CategoryRepository? categories;
  final VoidCallback? onViewLogs;
  final VoidCallback? onLedgerChanged;
  final ValueNotifier<CashFlowReport?>? monthlySnapshot;
  final GlobalKey Function(TutorialTargetId)? tutorialKeyFor;
  final ValueChanged<bool>? onTutorialModalChanged;
  final ValueChanged<bool>? onTutorialSnackBarChanged;
  final String? defaultWalletId;
  final ({String scope, String uid})? visibilityScope;
  final bool? amountsVisible;
  final VoidCallback? onToggleAmountsVisible;
  final Widget? protectionBanner;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  Future<HomeSnapshot>? _snapshot;
  HomeSnapshot? _lastConfirmed;
  int _generation = 0;
  int _handledDebit = 0;
  Future<List<LedgerEntry>?>? _recent;
  int _outstandingDebtPaise = 0;
  List<TransactionCategory> _categories = DefaultCategoryCatalog.allDefaults;
  late LedgerIntent? _unconfirmed = widget.initialPending;
  bool _showBalance = false;
  bool _visibilityChanged = false;
  bool get _effectiveShowBalance => widget.amountsVisible ?? _showBalance;
  Timer? _successTimer;
  Timer? _undoTimer;
  static const _preferences = MethodChannel('trackx/transaction-preferences');
  bool _digitalExpanded = false;
  bool _editing = false;
  bool _saved = false;
  ScaffoldMessengerState? _undoMessenger;
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _undoNotice;

  @override
  void initState() {
    super.initState();
    _showBalance = widget.tutorialKeyFor != null;
    unawaited(_loadVisibility());
    if (widget.active) _load();
  }

  @override
  void didUpdateWidget(covariant HomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active && oldWidget.active) {
      _successTimer?.cancel();
      _saved = false;
      _undoTimer?.cancel();
      _dismissUndoAfterFrame();
    }
    if (oldWidget.visibilityScope != widget.visibilityScope ||
        (oldWidget.tutorialKeyFor == null) != (widget.tutorialKeyFor == null)) {
      _showBalance = widget.tutorialKeyFor != null;
      _visibilityChanged = false;
      unawaited(_loadVisibility());
    }
    if (widget.refreshRevision != oldWidget.refreshRevision ||
        widget.viewModel != oldWidget.viewModel ||
        widget.ledger != oldWidget.ledger) {
      _generation++;
      _snapshot = null;
      _lastConfirmed = null;
      _recent = null;
    }
    if (widget.active && _snapshot == null) _load();
    if (widget.active && widget.debitRequest != oldWidget.debitRequest) {
      _openRequestedDebit();
    }
  }

  @override
  void dispose() {
    _successTimer?.cancel();
    _undoTimer?.cancel();
    _dismissUndoAfterFrame();
    super.dispose();
  }

  Future<void> _loadVisibility() async {
    if (widget.amountsVisible != null) return;
    final scope = widget.visibilityScope;
    if (scope == null || widget.tutorialKeyFor != null) return;
    try {
      final visible = await _preferences.invokeMethod<bool>(
        'readBalanceVisibility',
        {'scope': scope.scope, 'uid': scope.uid},
      );
      if (mounted &&
          widget.visibilityScope == scope &&
          !_visibilityChanged &&
          widget.tutorialKeyFor == null) {
        setState(() => _showBalance = visible ?? false);
      }
    } on PlatformException {
      // Keep amounts hidden when preferences cannot be read.
    } on MissingPluginException {
      // Host tests have no native preference store.
    }
  }

  Future<void> _toggleVisibility() async {
    if (widget.onToggleAmountsVisible != null) {
      if (_effectiveShowBalance && _undoNotice != null) _undoNotice?.close();
      widget.onToggleAmountsVisible!();
      return;
    }
    _visibilityChanged = true;
    if (_showBalance && _undoNotice != null) _undoNotice?.close();
    setState(() => _showBalance = !_showBalance);
    final scope = widget.visibilityScope;
    if (scope == null || widget.tutorialKeyFor != null) return;
    try {
      await _preferences.invokeMethod<void>('writeBalanceVisibility', {
        'scope': scope.scope,
        'uid': scope.uid,
        'visible': _showBalance,
      });
    } on PlatformException {
      // Session preference remains active.
    } on MissingPluginException {
      // Host tests have no native preference store.
    }
  }

  void _showSuccess() {
    _successTimer?.cancel();
    setState(() => _saved = true);
    _successTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _saved = false);
    });
  }

  void _dismissUndoAfterFrame() {
    final messenger = _undoMessenger;
    final notice = _undoNotice;
    if (messenger == null || notice == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (messenger.mounted && identical(_undoNotice, notice)) {
        notice.close();
      }
    });
  }

  void _openRequestedDebit() {
    final requested = widget.debitRequest;
    final prefill = widget.debitPrefill;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final balance = await _snapshot?.then(
        (snapshot) => snapshot.balance,
        onError: (Object _) => null,
      );
      if (!mounted ||
          !widget.active ||
          requested != widget.debitRequest ||
          requested == _handledDebit ||
          _unconfirmed != null ||
          balance == null ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      _handledDebit = requested;
      await _open(
        EntryKind.debit,
        walletId: prefill?.walletId ?? balance.primaryDigital.id,
        balance: balance,
        prefill: prefill,
      );
    });
  }

  void _load() {
    final generation = ++_generation;
    _snapshot = widget.viewModel.load().then((snapshot) {
      if (mounted && generation == _generation) {
        _lastConfirmed = snapshot;
        if (snapshot.balance case final balance?) {
          widget.onVerifiedBalance?.call(balance);
        }
      }
      return snapshot;
    })..ignore();
    _recent = _readRecent();
    _readOutstandingDebt(generation);
    _readCategories(generation);
  }

  Future<void> _readCategories(int generation) async {
    final repo = widget.categories;
    if (repo == null) return;
    try {
      final list = await repo.fetchCategories(includeArchived: true);
      if (mounted && generation == _generation) {
        setState(() => _categories = list);
      }
    } on Exception {
      // Keep cached or default categories cleanly.
    }
  }

  Future<void> _readOutstandingDebt(int generation) async {
    final debts = widget.debts;
    if (debts == null) return;
    try {
      final list = await debts.fetchDebts();
      final total = DebtSummary.summarize(list).totalOutstandingPaise;
      if (mounted && generation == _generation) {
        setState(() => _outstandingDebtPaise = total);
      }
    } on Exception {
      // Keep last known outstanding debt total if offline.
    }
  }

  Future<List<LedgerEntry>?> _readRecent() async {
    try {
      final page = await widget.ledger?.fetchPage(limit: 4);
      return page?.entries ?? const [];
    } on Exception {
      return null;
    }
  }

  Future<void> _openDebt(WalletBalance balance) async {
    final debts = widget.debts;
    if (_editing || widget.blockedByOtherOperation || debts == null) return;
    _editing = true;
    widget.onTutorialModalChanged?.call(true);
    try {
      final saved = await showCreateDebtSheet(
        context: context,
        balance: balance,
        debts: debts,
      );
      if (saved == true && mounted) {
        widget.onLedgerChanged?.call();
        _showSuccess();
        await _refresh();
      }
    } finally {
      _editing = false;
      widget.onTutorialModalChanged?.call(false);
    }
  }

  Future<void> _refresh() async {
    setState(_load);
    try {
      await _snapshot;
    } catch (_) {
      // The balance view presents the error and retry action.
    }
  }

  void _setUnconfirmed(LedgerIntent? intent) {
    if (!mounted) return;
    widget.onUnconfirmed?.call(intent != null);
    widget.onPendingOperation?.call(intent);
    setState(() => _unconfirmed = intent);
  }

  Future<void> _open(
    EntryKind kind, {
    String? walletId,
    WalletBalance? balance,
    DebitPrefill? prefill,
  }) async {
    final ledger = widget.ledger;
    if (ledger == null || _editing || widget.blockedByOtherOperation) return;
    final pending = _unconfirmed;
    if (pending?.isReversal == true) {
      await _reverse(pending!);
      return;
    }
    _editing = true;
    if (_undoNotice != null) ScaffoldMessenger.of(context).clearSnackBars();
    if (_saved) setState(() => _saved = false);
    LedgerIntent? committed;
    final requiresInitialWallet =
        kind == EntryKind.transfer || kind == EntryKind.adjustment;
    final candidateWalletId =
        walletId ??
        (requiresInitialWallet ? cashWalletId : widget.defaultWalletId);
    final String? selectedWalletId = candidateWalletId == null
        ? null
        : (balance == null || balance.isActiveWallet(candidateWalletId))
        ? candidateWalletId
        : (requiresInitialWallet ? cashWalletId : null);
    widget.onTutorialModalChanged?.call(true);
    try {
      await showFinanceSheet<bool>(
        context: context,
        protectInput: true,
        builder: (context) => LedgerDialog(
          kind: pending?.kind ?? kind,
          walletId: pending?.walletId ?? selectedWalletId,
          balancePaise: selectedWalletId == null
              ? null
              : balance?.balanceFor(selectedWalletId),
          cashPaise: balance?.cashPaise,
          digitalPaise: balance?.digitalPaise,
          balance: balance,
          readBalance: widget.viewModel.wallet.readBalance,
          retry: pending,
          repository: ledger,
          onUnconfirmed: _setUnconfirmed,
          onCommitted: (intent) => committed = intent,
          initialAmountPaise: prefill?.amountPaise,
          initialNote: prefill?.note,
          initialCategoryId: prefill?.categoryId,
          initialCategoryNameSnapshot: prefill?.categoryNameSnapshot,
          categoryRepository: widget.categories,
          categories: _categories,
          reminderId: prefill?.reminderId,
          reminderOccurrenceKey: prefill?.reminderOccurrenceKey,
          reminderTitle: prefill?.reminderTitle,
        ),
      );
    } finally {
      _editing = false;
      widget.onTutorialModalChanged?.call(false);
    }
    final intent = committed;
    if (!mounted || intent == null) return;
    widget.onLedgerChanged?.call();
    _showSuccess();
    if (intent.kind.canReverse) _offerUndo(intent, balance: balance);
    await _refresh();
  }

  void _offerUndo(LedgerIntent saved, {WalletBalance? balance}) {
    final label = saved.kind == EntryKind.credit ? 'Credited' : 'Debited';
    final direction = saved.kind == EntryKind.credit ? 'to' : 'from';
    final amount = _effectiveShowBalance
        ? ' ${formatRupees(saved.amountPaise)}'
        : '';
    final walletName =
        saved.walletNameSnapshot ??
        balance?.nameFor(saved.walletId) ??
        (isCashWalletId(saved.walletId) ? 'Cash' : 'Digital');
    final messenger = ScaffoldMessenger.of(context);
    _undoTimer?.cancel();
    _undoNotice?.close();
    messenger.clearSnackBars();
    widget.onTutorialSnackBarChanged?.call(true);
    final notice = messenger.showSnackBar(
      SnackBar(
        content: Text('$label$amount $direction $walletName.'),
        duration: const Duration(seconds: 4),
        showCloseIcon: true,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(
          TrackXSpace.gutter,
          0,
          TrackXSpace.gutter,
          TrackXSpace.tap + TrackXSpace.l,
        ),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () => _reverse(
            LedgerIntent(
              operationId: LedgerIntent.newOperationId(),
              kind: EntryKind.reversal,
              walletId: saved.walletId,
              walletNameSnapshot: walletName,
              amountPaise: saved.amountPaise,
              note: '',
              occurredAt: DateTime.now(),
              entryId: saved.resultEntryId,
              expectedRevision: saved.resultRevision,
              reminderId: saved.reminderId,
              reminderOccurrenceKey: saved.reminderOccurrenceKey,
            ),
          ),
        ),
      ),
    );
    _undoMessenger = messenger;
    _undoNotice = notice;
    _undoTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && identical(_undoNotice, notice)) notice.close();
    });
    notice.closed.then((_) {
      if (identical(_undoNotice, notice)) {
        _undoTimer?.cancel();
        _undoNotice = null;
        if (mounted) widget.onTutorialSnackBarChanged?.call(false);
      }
    });
  }

  Future<void> _reverse(LedgerIntent intent) async {
    if (!mounted) return;
    final ledger = widget.ledger;
    if (ledger == null ||
        _editing ||
        widget.blockedByOtherOperation ||
        (_unconfirmed != null &&
            _unconfirmed?.operationId != intent.operationId)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Finish the pending transaction, then reverse this entry from Logs.',
          ),
        ),
      );
      return;
    }
    _editing = true;
    bool? saved;
    try {
      saved = await showFinanceSheet<bool>(
        context: context,
        protectInput: true,
        builder: (_) => ReversalSheet(
          intent: intent,
          repository: ledger,
          onUnconfirmed: _setUnconfirmed,
          showAmount: _effectiveShowBalance,
        ),
      );
    } finally {
      _editing = false;
    }
    if (!mounted || saved != true) return;
    widget.onLedgerChanged?.call();
    setState(() => _saved = false);
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Transaction reversed.')));
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active && _snapshot == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return FutureBuilder<HomeSnapshot>(
      future: _snapshot,
      builder: (context, snapshot) {
        final home = snapshot.hasError ? _lastConfirmed : snapshot.data;
        final balance = home?.balance;
        final canWrite =
            widget.ledger != null &&
            !snapshot.hasError &&
            _unconfirmed == null &&
            !widget.blockedByOtherOperation &&
            snapshot.connectionState == ConnectionState.done &&
            balance != null;
        final nickname = home?.nickname;
        final now = reportingTime(DateTime.now());
        final greeting = switch (now.hour) {
          < 12 => 'Good morning',
          < 17 => 'Good afternoon',
          _ => 'Good evening',
        };
        final pending = _unconfirmed;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (pending != null)
              TextButton(
                onPressed: () => _open(pending.kind, balance: balance),
                child: const Text('Check transaction status'),
              ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _refresh,
                child: ListView(
                  key: const PageStorageKey<String>('home'),
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(
                    TrackXSpace.gutter,
                    TrackXSpace.l,
                    TrackXSpace.gutter,
                    TrackXSpace.l,
                  ),
                  children: [
                    TrackXHeader(
                      active: widget.active,
                      eyebrow: const TrackXWordmark(compact: true),
                      title: nickname == null
                          ? 'Your money'
                          : '$greeting, $nickname',
                      subtitle: reportingDateLabel(now),
                      actions: [
                        if (widget.onProfile != null)
                          TrackXAvatar(
                            name: nickname,
                            onPressed: widget.onProfile,
                          ),
                      ],
                    ),
                    const SizedBox(height: TrackXSpace.m),
                    if (balance != null &&
                        snapshot.connectionState ==
                            ConnectionState.waiting) ...[
                      const LinearProgressIndicator(
                        semanticsLabel: 'Refreshing balances',
                      ),
                      const SizedBox(height: TrackXSpace.s),
                    ],
                    if (widget.hasSampleData) ...[
                      const Text('Sample balances'),
                      const SizedBox(height: TrackXSpace.s),
                    ],
                    if (snapshot.hasError) ...[
                      FinanceState(
                        icon: snapshot.error is E2eeFailure
                            ? Icons.lock_outline
                            : Icons.cloud_off_outlined,
                        title: switch (snapshot.error) {
                          FirestoreFailure(:final message) ||
                          E2eeFailure(:final message) => message,
                          _ => 'Balances are unavailable.',
                        },
                        detail: balance == null ? null : 'Showing your last confirmed balances. Refresh to continue recording.',
                        action: FilledButton.tonal(
                          onPressed: _refresh,
                          child: const Text('Try again'),
                        ),
                      ),
                      const SizedBox(height: TrackXSpace.s),
                    ],
                    if (!snapshot.hasError &&
                        balance == null &&
                        snapshot.connectionState != ConnectionState.done)
                      const FinanceSkeleton(label: 'Loading balances')
                    else if (!snapshot.hasError && balance == null)
                      const FinanceState(
                        icon: Icons.account_balance_wallet_outlined,
                        title: 'No wallet balances are available yet.',
                      )
                    else if (balance != null) ...[
                      RepaintBoundary(
                        key: widget.tutorialKeyFor?.call(
                          TutorialTargetId.totalBalanceBanner,
                        ),
                        child: _HeroBalance(
                          balance: balance,
                          visible: _effectiveShowBalance,
                          outstandingDebtPaise: _outstandingDebtPaise,
                          showDebtSummary: widget.debts != null,
                          onTapMoneyToReceive: widget.onOpenDebts,
                          onVisibilityChanged: _toggleVisibility,
                        ),
                      ),
                      if (widget.protectionBanner case final banner?) ...[
                        const SizedBox(height: TrackXSpace.m),
                        banner,
                      ],
                      const SizedBox(height: TrackXSpace.l),
                      Column(
                        key: widget.tutorialKeyFor?.call(
                          TutorialTargetId.walletsSection,
                        ),
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          FinanceHeading(
                            'Wallets',
                            action:
                                balance.isMultiWallet &&
                                    widget.onManageWallets != null
                                ? TextButton(
                                    onPressed: widget.onManageWallets,
                                    child: const Text('Manage'),
                                  )
                                : null,
                          ),
                          const SizedBox(height: TrackXSpace.s),
                          LayoutBuilder(
                            builder: (context, constraints) {
                              final narrow =
                                  constraints.maxWidth < 310 ||
                                  MediaQuery.textScalerOf(context).scale(14) >
                                      18;
                              final cashCard = _WalletCard(
                                label: 'Cash',
                                icon: Icons.payments_outlined,
                                paise: balance.cashPaise,
                                visible: _effectiveShowBalance,
                                onEdit: canWrite
                                    ? () => _open(
                                        EntryKind.adjustment,
                                        walletId: cashWalletId,
                                        balance: balance,
                                      )
                                    : null,
                              );
                              if (balance.isSingleDigital) {
                                final onlyDigital = balance.primaryDigital;
                                final digitalCard = _WalletCard(
                                  label: onlyDigital.name,
                                  icon:
                                      onlyDigital.icon == WalletIcon.bank &&
                                          onlyDigital.name == 'Digital'
                                      ? Icons.account_balance_wallet_outlined
                                      : onlyDigital.icon.iconData,
                                  paise: onlyDigital.balancePaise,
                                  visible: _effectiveShowBalance,
                                  onEdit: canWrite
                                      ? () => _open(
                                          EntryKind.adjustment,
                                          walletId: onlyDigital.id,
                                          balance: balance,
                                        )
                                      : null,
                                );
                                if (narrow) {
                                  return Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      cashCard,
                                      const SizedBox(height: TrackXSpace.s),
                                      digitalCard,
                                    ],
                                  );
                                }
                                return Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(child: cashCard),
                                    const SizedBox(width: TrackXSpace.m),
                                    Expanded(child: digitalCard),
                                  ],
                                );
                              }

                              final reduceMotion =
                                  MediaQuery.disableAnimationsOf(context);
                              final combinedDigitalCard = _WalletCard(
                                label: 'Digital',
                                countBadge: '${balance.digitalWallets.length}',
                                icon: Icons.account_balance_wallet_outlined,
                                paise: balance.digitalPaise,
                                visible: _effectiveShowBalance,
                                expanded: _digitalExpanded,
                                reduceMotion: reduceMotion,
                                onTap: () => setState(
                                  () => _digitalExpanded = !_digitalExpanded,
                                ),
                              );
                              final digitalCards = [
                                for (final dw in balance.digitalWallets)
                                  _WalletCard(
                                    label: dw.name,
                                    icon: dw.icon.iconData,
                                    accent: dw.color.resolve(theme.brightness),
                                    paise: dw.balancePaise,
                                    visible: _effectiveShowBalance,
                                    compact: true,
                                    onEdit: canWrite
                                        ? () => _open(
                                            EntryKind.adjustment,
                                            walletId: dw.id,
                                            balance: balance,
                                          )
                                        : null,
                                  ),
                              ];
                              Widget pairRow(Widget left, [Widget? right]) =>
                                  narrow || right == null
                                  ? Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        left,
                                        if (right != null) ...[
                                          const SizedBox(height: TrackXSpace.s),
                                          right,
                                        ],
                                      ],
                                    )
                                  : Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Expanded(child: left),
                                        const SizedBox(width: TrackXSpace.m),
                                        Expanded(child: right),
                                      ],
                                    );
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  pairRow(cashCard, combinedDigitalCard),
                                  AnimatedSize(
                                    duration: reduceMotion
                                        ? Duration.zero
                                        : const Duration(milliseconds: 240),
                                    curve: Curves.easeOutCubic,
                                    alignment: Alignment.topCenter,
                                    child: _digitalExpanded
                                        ? Padding(
                                            padding: const EdgeInsets.only(
                                              top: TrackXSpace.m,
                                            ),
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.stretch,
                                              children: [
                                                for (
                                                  var i = 0;
                                                  i < digitalCards.length;
                                                  i += narrow ? 1 : 2
                                                ) ...[
                                                  pairRow(
                                                    digitalCards[i],
                                                    !narrow &&
                                                            i + 1 <
                                                                digitalCards
                                                                    .length
                                                        ? digitalCards[i + 1]
                                                        : null,
                                                  ),
                                                  if (i + (narrow ? 1 : 2) <
                                                      digitalCards.length)
                                                    const SizedBox(
                                                      height: TrackXSpace.s,
                                                    ),
                                                ],
                                              ],
                                            ),
                                          )
                                        : const SizedBox.shrink(),
                                  ),
                                ],
                              );
                            },
                          ),
                        ],
                      ),
                      if (widget.ledger != null ||
                          widget.onOpenCategories != null) ...[
                        const SizedBox(height: TrackXSpace.s),
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: Wrap(
                            spacing: TrackXSpace.s,
                            runSpacing: TrackXSpace.xs,
                            alignment: WrapAlignment.end,
                            children: [
                              if (widget.onOpenCategories != null)
                                OutlinedButton.icon(
                                  key: widget.tutorialKeyFor?.call(
                                    TutorialTargetId.categoriesShortcut,
                                  ),
                                  onPressed:
                                      _unconfirmed == null &&
                                          !widget.blockedByOtherOperation &&
                                          !_editing
                                      ? () {
                                          HapticFeedback.selectionClick();
                                          widget.onOpenCategories!();
                                        }
                                      : null,
                                  icon: const Icon(Icons.category_outlined),
                                  label: const Text('Categories'),
                                ),
                              if (widget.debts != null && widget.ledger != null)
                                OutlinedButton.icon(
                                  key: widget.tutorialKeyFor?.call(
                                    TutorialTargetId.debtAndReceiveSection,
                                  ),
                                  onPressed: canWrite
                                      ? () => _openDebt(balance)
                                      : null,
                                  icon: const Icon(Icons.handshake_outlined),
                                  label: const Text('Debt'),
                                ),
                              if (widget.ledger != null)
                                OutlinedButton.icon(
                                  key: widget.tutorialKeyFor?.call(
                                    TutorialTargetId.transferButton,
                                  ),
                                  onPressed: canWrite
                                      ? () => _open(
                                          EntryKind.transfer,
                                          balance: balance,
                                        )
                                      : null,
                                  icon: const Icon(Icons.swap_horiz_rounded),
                                  label: const Text('Transfer'),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ],
                    if (widget.monthlySnapshot case final monthly?)
                      ValueListenableBuilder<CashFlowReport?>(
                        valueListenable: monthly,
                        builder: (context, report, child) {
                          if (report == null ||
                              !report.window.contains(DateTime.now())) {
                            return const SizedBox.shrink();
                          }
                          return Padding(
                            padding: const EdgeInsets.only(top: TrackXSpace.xl),
                            child: FinancePanel(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const FinanceHeading('This month'),
                                  const SizedBox(height: TrackXSpace.s),
                                  Wrap(
                                    spacing: TrackXSpace.l,
                                    runSpacing: TrackXSpace.s,
                                    children: [
                                      Text(
                                        'Credits',
                                        style: theme.textTheme.labelLarge,
                                      ),
                                      FinanceAmount(
                                        report.creditPaise,
                                        visible: _effectiveShowBalance,
                                      ),
                                      Text(
                                        'Debits',
                                        style: theme.textTheme.labelLarge,
                                      ),
                                      FinanceAmount(
                                        report.debitPaise,
                                        visible: _effectiveShowBalance,
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    const SizedBox(height: TrackXSpace.xl),
                    FinanceHeading(
                      'Recent activity',
                      action: widget.onViewLogs == null
                          ? null
                          : TextButton(
                              onPressed: widget.onViewLogs,
                              child: const Text('View all'),
                            ),
                    ),
                    const SizedBox(height: TrackXSpace.xs),
                    FutureBuilder<List<LedgerEntry>?>(
                      future: _recent,
                      builder: (context, activity) {
                        if (activity.connectionState != ConnectionState.done) {
                          return const FinanceSkeleton(
                            label: 'Loading recent activity',
                          );
                        }
                        final entries = activity.data;
                        if (entries == null) {
                          return FinanceState(
                            icon: Icons.cloud_off_outlined,
                            title: 'Recent activity is unavailable.',
                            action: TextButton(
                              onPressed: _refresh,
                              child: const Text('Refresh'),
                            ),
                          );
                        }
                        if (entries.isEmpty) {
                          return const FinanceState(
                            icon: Icons.receipt_long_outlined,
                            title: 'No recent transactions',
                            detail: 'Use Credit to record your first transaction. Saved activity will appear here.',
                          );
                        }
                        return FinancePanel(
                          padding: EdgeInsets.zero,
                          child: Column(
                            children: [
                              for (final entry in entries)
                                TransactionRow(
                                  entry: entry,
                                  wallets: balance,
                                  categories: CategoryRegistry(_categories),
                                  showAmount: _effectiveShowBalance,
                                  showDate: true,
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
            Material(
              color: theme.colorScheme.surface,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  TrackXSpace.gutter,
                  TrackXSpace.s,
                  TrackXSpace.gutter,
                  TrackXSpace.s,
                ),
                child: Column(
                  children: [
                    if (widget.hasSampleData)
                      Padding(
                        padding: const EdgeInsets.only(bottom: TrackXSpace.xs),
                        child: Text(
                          'Preview mode · recording unavailable',
                          style: theme.textTheme.bodySmall,
                        ),
                      )
                    else if (widget.blockedByOtherOperation)
                      Text(
                        'Check the pending edit in Logs.',
                        style: theme.textTheme.bodySmall,
                      )
                    else if (canWrite && balance.totalPaise == 0)
                      Text(
                        'Add funds with Credit before recording a debit.',
                        style: theme.textTheme.bodySmall,
                      ),
                    Row(
                      children: [
                        Expanded(
                          child: _QuickAction(
                            key: widget.tutorialKeyFor?.call(
                              TutorialTargetId.creditButton,
                            ),
                            kind: EntryKind.credit,
                            onPressed: canWrite
                                ? () =>
                                      _open(EntryKind.credit, balance: balance)
                                : null,
                          ),
                        ),
                        const SizedBox(width: TrackXSpace.m),
                        Expanded(
                          child: _QuickAction(
                            key: widget.tutorialKeyFor?.call(
                              TutorialTargetId.debitButton,
                            ),
                            kind: EntryKind.debit,
                            onPressed: canWrite && balance.totalPaise > 0
                                ? () => _open(EntryKind.debit, balance: balance)
                                : null,
                          ),
                        ),
                      ],
                    ),
                    AnimatedSwitcher(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 180),
                      child: _saved
                          ? Semantics(
                              liveRegion: true,
                              child: Text(
                                'Transaction saved.',
                                style: theme.textTheme.bodySmall,
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _QuickAction extends StatelessWidget {
  const _QuickAction({super.key, required this.kind, required this.onPressed});

  final EntryKind kind;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = TrackXColors.of(context);
    final credit = kind == EntryKind.credit;
    return FilledButton.tonal(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: credit
            ? palette.creditContainer
            : palette.debitContainer,
        foregroundColor: credit ? palette.credit : palette.debit,
        padding: const EdgeInsets.symmetric(
          horizontal: TrackXSpace.s,
          vertical: TrackXSpace.s,
        ),
      ),
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: TrackXSpace.s,
        children: [
          Icon(credit ? Icons.south_west : Icons.north_east, size: 18),
          Text(kind.label),
        ],
      ),
    );
  }
}

class _HeroBalance extends StatelessWidget {
  const _HeroBalance({
    required this.balance,
    required this.visible,
    required this.onVisibilityChanged,
    this.outstandingDebtPaise = 0,
    this.showDebtSummary = false,
    this.onTapMoneyToReceive,
  });

  final WalletBalance balance;
  final bool visible;
  final VoidCallback onVisibilityChanged;
  final int outstandingDebtPaise;
  final bool showDebtSummary;
  final VoidCallback? onTapMoneyToReceive;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final total = balance.totalPaise;
    final animate = !MediaQuery.disableAnimationsOf(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: TrackXColors.hero,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          TrackXSpace.gutter,
          TrackXSpace.m,
          TrackXSpace.gutter,
          TrackXSpace.gutter,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Total available',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: TrackXColors.heroMuted,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: visible ? 'Hide balances' : 'Show balances',
                  onPressed: onVisibilityChanged,
                  style: IconButton.styleFrom(
                    minimumSize: const Size.square(TrackXSpace.tap),
                    foregroundColor: TrackXColors.onHero,
                    backgroundColor: TrackXColors.onHero.withValues(alpha: .14),
                  ),
                  icon: Icon(
                    visible
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 20,
                  ),
                ),
              ],
            ),
            TweenAnimationBuilder<double>(
              key: ValueKey((total, visible)),
              tween: Tween(begin: animate ? .68 : 1, end: 1),
              duration: animate
                  ? const Duration(milliseconds: 155)
                  : Duration.zero,
              builder: (context, opacity, child) =>
                  Opacity(opacity: opacity, child: child),
              child: FinanceAmount(
                total,
                visible: visible,
                style: theme.textTheme.headlineLarge?.copyWith(
                  color: TrackXColors.onHero,
                ),
              ),
            ),
            if (total > 0 &&
                balance.cashPaise >= 0 &&
                balance.digitalPaise >= 0) ...[
              const SizedBox(height: TrackXSpace.l),
              ExcludeSemantics(
                child: LinearProgressIndicator(
                  value: visible ? balance.cashPaise / total : 0,
                  minHeight: 5,
                  color: TrackXColors.onHero,
                  backgroundColor: const Color(0xFF8D85EE),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(height: TrackXSpace.s),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Cash',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: TrackXColors.onHero,
                      ),
                    ),
                  ),
                  const SizedBox(width: TrackXSpace.s),
                  Expanded(
                    child: Text(
                      'Digital',
                      textAlign: TextAlign.end,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: TrackXColors.heroMuted,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            if (showDebtSummary || outstandingDebtPaise > 0) ...[
              const SizedBox(height: TrackXSpace.m),
              Divider(
                height: 1,
                thickness: 0.7,
                color: TrackXColors.onHero.withValues(alpha: .18),
              ),
              const SizedBox(height: TrackXSpace.s),
              Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: onTapMoneyToReceive,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 4,
                      horizontal: 2,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Money to receive',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: TrackXColors.heroMuted,
                            ),
                          ),
                        ),
                        Flexible(
                          child: FinanceAmount(
                            outstandingDebtPaise,
                            visible: visible,
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: TrackXColors.onHero,
                            ),
                          ),
                        ),
                        if (onTapMoneyToReceive != null) ...[
                          const SizedBox(width: 4),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: TrackXColors.heroMuted,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _WalletCard extends StatelessWidget {
  const _WalletCard({
    required this.label,
    required this.icon,
    required this.paise,
    required this.visible,
    this.accent,
    this.compact = false,
    this.countBadge,
    this.expanded,
    this.reduceMotion = false,
    this.onTap,
    this.onEdit,
  });

  final String label;
  final IconData icon;
  final Color? accent;
  final bool compact;
  final String? countBadge;
  final bool? expanded;
  final bool reduceMotion;
  final int paise;
  final bool visible;
  final VoidCallback? onTap;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final card = FinancePanel(
      padding: compact
          ? const EdgeInsets.all(TrackXSpace.m)
          : const EdgeInsets.all(TrackXSpace.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              FinanceIcon(
                icon,
                color: accent,
                background: accent?.withValues(alpha: 0.14),
              ),
              if (onEdit != null)
                IconButton(
                  tooltip: 'Edit $label balance',
                  icon: const Icon(Icons.edit_outlined, size: 17),
                  onPressed: onEdit,
                )
              else if (expanded != null)
                SizedBox(
                  height: TrackXSpace.tap,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (countBadge case final badge?)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: colors.primaryContainer,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            badge,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.onPrimaryContainer,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      const SizedBox(width: 2),
                      AnimatedRotation(
                        turns: expanded! ? 0.5 : 0.0,
                        duration: reduceMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        child: Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 20,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                )
              else
                const SizedBox(height: TrackXSpace.tap),
            ],
          ),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: TrackXSpace.xs),
          FinanceAmount(
            paise,
            visible: visible,
            style: compact
                ? theme.textTheme.titleLarge
                : theme.textTheme.headlineSmall,
          ),
        ],
      ),
    );
    if (onTap == null) return card;
    return Semantics(
      button: true,
      toggled: expanded,
      label:
          '$label wallets (${countBadge ?? ''}), tap to ${expanded == true ? 'collapse' : 'expand'}',
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(TrackXSpace.cardRadius),
        child: InkWell(
          borderRadius: BorderRadius.circular(TrackXSpace.cardRadius),
          onTap: onTap,
          child: card,
        ),
      ),
    );
  }
}
