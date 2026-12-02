import 'package:flutter/material.dart';

import '../../app/finance_widgets.dart';
import '../../core/firestore_requests.dart';
import '../../app/trackx_brand.dart';
import '../../app/trackx_header.dart';
import '../../app/trackx_theme.dart';
import '../../core/format_rupees.dart';
import '../../core/reporting_time.dart';
import '../analytics/cash_flow.dart';
import '../ledger/ledger.dart';
import '../ledger/ledger_dialog.dart';
import '../ledger/reversal_sheet.dart';
import 'home_view_model.dart';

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
    this.initialPending,
    this.blockedByOtherOperation = false,
    this.onProfile,
    this.onViewLogs,
    this.onLedgerChanged,
    this.monthlySnapshot,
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
  final LedgerIntent? initialPending;
  final bool blockedByOtherOperation;
  final VoidCallback? onProfile;
  final VoidCallback? onViewLogs;
  final VoidCallback? onLedgerChanged;
  final ValueNotifier<CashFlowReport?>? monthlySnapshot;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  Future<HomeSnapshot>? _snapshot;
  HomeSnapshot? _lastConfirmed;
  int _generation = 0;
  int _handledDebit = 0;
  Future<List<LedgerEntry>?>? _recent;
  late LedgerIntent? _unconfirmed = widget.initialPending;
  bool _showBalance = true;
  bool _editing = false;
  bool _saved = false;
  ScaffoldMessengerState? _undoMessenger;
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _undoNotice;

  @override
  void initState() {
    super.initState();
    if (widget.active) _load();
  }

  @override
  void didUpdateWidget(covariant HomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active) _saved = false;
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
    _dismissUndoAfterFrame();
    super.dispose();
  }

  void _dismissUndoAfterFrame() {
    final messenger = _undoMessenger;
    final notice = _undoNotice;
    if (messenger == null || notice == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (messenger.mounted && identical(_undoNotice, notice)) {
        messenger
          ..clearSnackBars()
          ..removeCurrentSnackBar();
      }
    });
  }

  void _openRequestedDebit() {
    final requested = widget.debitRequest;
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
      await _open(EntryKind.debit, balance: balance);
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
  }

  Future<List<LedgerEntry>?> _readRecent() async {
    try {
      final page = await widget.ledger?.fetchPage(limit: 4);
      return page?.entries ?? const [];
    } on Exception {
      return null;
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
    WalletKind wallet = WalletKind.cash,
    WalletBalance? balance,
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
    try {
      await showFinanceSheet<bool>(
        context: context,
        protectInput: true,
        builder: (context) => LedgerDialog(
          kind: pending?.kind ?? kind,
          wallet: wallet,
          balancePaise: wallet == WalletKind.cash
              ? balance?.cashPaise
              : balance?.digitalPaise,
          cashPaise: balance?.cashPaise,
          digitalPaise: balance?.digitalPaise,
          readBalance: widget.viewModel.wallet.readBalance,
          retry: pending,
          repository: ledger,
          onUnconfirmed: _setUnconfirmed,
          onCommitted: (intent) => committed = intent,
        ),
      );
    } finally {
      _editing = false;
    }
    final intent = committed;
    if (!mounted || intent == null) return;
    widget.onLedgerChanged?.call();
    setState(() => _saved = true);
    if (intent.kind.canReverse) _offerUndo(intent);
    await _refresh();
  }

  void _offerUndo(LedgerIntent saved) {
    final label = saved.kind == EntryKind.credit ? 'Credited' : 'Debited';
    final direction = saved.kind == EntryKind.credit ? 'to' : 'from';
    final amount = _showBalance ? ' ${formatRupees(saved.amountPaise)}' : '';
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    final notice = messenger.showSnackBar(
      SnackBar(
        content: Text('$label$amount $direction ${saved.wallet.label}.'),
        duration: const Duration(seconds: 9),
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
              wallet: saved.wallet,
              amountPaise: saved.amountPaise,
              note: '',
              occurredAt: DateTime.now(),
              entryId: saved.resultEntryId,
              expectedRevision: saved.resultRevision,
            ),
          ),
        ),
      ),
    );
    _undoMessenger = messenger;
    _undoNotice = notice;
    notice.closed.then((_) {
      if (identical(_undoNotice, notice)) _undoNotice = null;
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
          showAmount: _showBalance,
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
                        icon: Icons.cloud_off_outlined,
                        title: switch (snapshot.error) {
                          FirestoreFailure(:final message) => message,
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
                        child: _HeroBalance(
                          balance: balance,
                          visible: _showBalance,
                          onVisibilityChanged: () {
                            if (_showBalance && _undoNotice != null) {
                              ScaffoldMessenger.of(context)
                                ..clearSnackBars()
                                ..removeCurrentSnackBar();
                            }
                            setState(() => _showBalance = !_showBalance);
                          },
                        ),
                      ),
                      const SizedBox(height: TrackXSpace.l),
                      const FinanceHeading('Wallets'),
                      const SizedBox(height: TrackXSpace.s),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final cash = _WalletCard(
                            wallet: WalletKind.cash,
                            paise: balance.cashPaise,
                            visible: _showBalance,
                            onEdit: canWrite
                                ? () => _open(
                                    EntryKind.adjustment,
                                    balance: balance,
                                  )
                                : null,
                          );
                          final digital = _WalletCard(
                            wallet: WalletKind.digital,
                            paise: balance.digitalPaise,
                            visible: _showBalance,
                            onEdit: canWrite
                                ? () => _open(
                                    EntryKind.adjustment,
                                    wallet: WalletKind.digital,
                                    balance: balance,
                                  )
                                : null,
                          );
                          if (constraints.maxWidth < 310 ||
                              MediaQuery.textScalerOf(context).scale(14) > 18) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                cash,
                                const SizedBox(height: TrackXSpace.s),
                                digital,
                              ],
                            );
                          }
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: cash),
                              const SizedBox(width: TrackXSpace.m),
                              Expanded(child: digital),
                            ],
                          );
                        },
                      ),
                      if (widget.ledger != null) ...[
                        const SizedBox(height: TrackXSpace.s),
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: OutlinedButton.icon(
                            onPressed: canWrite
                                ? () => _open(
                                    EntryKind.transfer,
                                    balance: balance,
                                  )
                                : null,
                            icon: const Icon(Icons.swap_horiz_rounded),
                            label: const Text('Transfer'),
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
                                        visible: _showBalance,
                                      ),
                                      Text(
                                        'Debits',
                                        style: theme.textTheme.labelLarge,
                                      ),
                                      FinanceAmount(
                                        report.debitPaise,
                                        visible: _showBalance,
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
                                  showAmount: _showBalance,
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
                            kind: EntryKind.debit,
                            onPressed: canWrite && balance.totalPaise > 0
                                ? () => _open(EntryKind.debit, balance: balance)
                                : null,
                          ),
                        ),
                      ],
                    ),
                    if (_saved)
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          'Transaction saved.',
                          style: theme.textTheme.bodySmall,
                        ),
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
  const _QuickAction({required this.kind, required this.onPressed});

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
  });

  final WalletBalance balance;
  final bool visible;
  final VoidCallback onVisibilityChanged;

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
            if (visible &&
                total > 0 &&
                balance.cashPaise >= 0 &&
                balance.digitalPaise >= 0) ...[
              const SizedBox(height: TrackXSpace.l),
              ExcludeSemantics(
                child: LinearProgressIndicator(
                  value: balance.cashPaise / total,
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
          ],
        ),
      ),
    );
  }
}

class _WalletCard extends StatelessWidget {
  const _WalletCard({
    required this.wallet,
    required this.paise,
    required this.visible,
    this.onEdit,
  });

  final WalletKind wallet;
  final int paise;
  final bool visible;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FinancePanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              FinanceIcon(
                wallet == WalletKind.cash
                    ? Icons.payments_outlined
                    : Icons.account_balance_wallet_outlined,
              ),
              if (onEdit != null)
                IconButton(
                  tooltip: 'Edit ${wallet.label} balance',
                  icon: const Icon(Icons.edit_outlined, size: 17),
                  onPressed: onEdit,
                )
              else
                const SizedBox(height: TrackXSpace.tap),
            ],
          ),
          Text(
            wallet.label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: TrackXSpace.xs),
          FinanceAmount(
            paise,
            visible: visible,
            style: theme.textTheme.headlineSmall,
          ),
        ],
      ),
    );
  }
}
