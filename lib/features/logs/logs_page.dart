import 'package:flutter/material.dart';

import '../../app/finance_widgets.dart';
import '../../core/firestore_requests.dart';
import '../../app/trackx_header.dart';
import '../../app/trackx_theme.dart';
import '../../core/reporting_time.dart';
import '../home/home_view_model.dart';
import '../ledger/ledger.dart';
import '../ledger/ledger_dialog.dart';
import '../ledger/reversal_sheet.dart';
import '../wallets/wallets.dart';

class LogsPage extends StatefulWidget {
  const LogsPage({
    super.key,
    required this.ledger,
    required this.active,
    required this.onLedgerChanged,
    required this.onUnconfirmed,
    required this.cacheRevision,
    this.initialPending,
    this.onPendingOperation,
    this.readBalance,
    this.onRecordTransaction,
    this.preview = false,
    this.blockedByOtherOperation = false,
    this.tutorialHistoryKey,
    this.onTutorialModalChanged,
  });

  final LedgerRepository ledger;
  final bool active;
  final VoidCallback onLedgerChanged;
  final ValueChanged<bool> onUnconfirmed;
  final ValueChanged<LedgerIntent?>? onPendingOperation;
  final int cacheRevision;
  final LedgerIntent? initialPending;
  final Future<WalletBalance?> Function()? readBalance;
  final VoidCallback? onRecordTransaction;
  final bool preview;
  final bool blockedByOtherOperation;
  final GlobalKey? tutorialHistoryKey;
  final ValueChanged<bool>? onTutorialModalChanged;

  @override
  State<LogsPage> createState() => _LogsPageState();
}

enum _DetailAction { edit, reverse }

class _LogsPageState extends State<LogsPage> {
  List<LedgerEntry> _entries = const [];
  List<LedgerEntry> _visible = const [];
  List<String> _dayLabels = const [];
  final Map<String, String> _searchIndex = {};
  LedgerCursor? _next;
  late LedgerIntent? _unconfirmed = widget.initialPending;
  final _search = TextEditingController();
  EntryKind? _kind;
  String? _wallet;
  WalletBalance? _balance;
  DateTimeRange? _range;
  bool _filterOpen = false;
  bool _detailsOpen = false;
  bool _mutationOpen = false;
  bool _loading = false;
  bool _loaded = false;
  String? _error;
  int _request = 0;

  void _rebuildVisible({bool entriesChanged = false}) {
    if (entriesChanged) {
      _searchIndex.clear();
      for (final entry in _entries) {
        _searchIndex[entry.id] = [
          entry.note,
          entry.kind.label,
          entry.walletLabel,
          entry.walletLabelFor(_balance),
          entry.id,
          if (entry.reversedByEntryId case final reversal?)
            'Reversed $reversal',
          ?entry.reversesEntryId,
        ].join(' ').toLowerCase();
      }
    }
    final query = _search.text.trim().toLowerCase();
    final filtered = <LedgerEntry>[];
    final labels = <String>[];
    for (final entry in _entries) {
      if (_kind != null && entry.kind != _kind) continue;
      if (_wallet != null &&
          entry.walletId != _wallet &&
          entry.destinationId != _wallet) {
        continue;
      }
      if (query.isNotEmpty &&
          !(_searchIndex[entry.id]?.contains(query) ?? false)) {
        continue;
      }
      filtered.add(entry);
      labels.add(reportingDateLabel(entry.occurredAt));
    }
    _visible = List<LedgerEntry>.unmodifiable(filtered);
    _dayLabels = List<String>.unmodifiable(labels);
  }

  String _walletFilterLabel(String walletId) {
    if (walletId == cashWalletId) return 'Cash';
    final balance = _balance;
    if (balance != null) {
      for (final w in balance.digitalWallets) {
        if (w.id == walletId) return w.name;
      }
      for (final w in balance.archivedWallets) {
        if (w.id == walletId) return '${w.name} (Archived)';
      }
    }
    for (final entry in _entries) {
      if (entry.walletId == walletId && entry.walletNameSnapshot != null) {
        return entry.walletNameSnapshot!;
      }
      if (entry.destinationId == walletId &&
          entry.destinationNameSnapshot != null) {
        return entry.destinationNameSnapshot!;
      }
    }
    return walletId == defaultDigitalWalletId ? 'Digital' : walletId;
  }

  List<({String id, String label})> _walletFilterOptions() {
    final seen = <String, String>{cashWalletId: 'Cash'};
    final balance = _balance;
    if (balance != null) {
      for (final w in balance.digitalWallets) {
        seen[w.id] = w.name;
      }
      for (final w in balance.archivedWallets) {
        seen.putIfAbsent(w.id, () => '${w.name} (Archived)');
      }
    } else {
      seen[defaultDigitalWalletId] = 'Digital';
    }
    for (final entry in _entries) {
      seen.putIfAbsent(
        entry.walletId,
        () =>
            entry.walletNameSnapshot ??
            (entry.walletId == defaultDigitalWalletId
                ? 'Digital'
                : entry.walletId),
      );
      if (entry.destinationId case final dest?) {
        seen.putIfAbsent(
          dest,
          () =>
              entry.destinationNameSnapshot ??
              (dest == defaultDigitalWalletId ? 'Digital' : dest),
        );
      }
    }
    if (_wallet case final selected? when !seen.containsKey(selected)) {
      seen[selected] = _walletFilterLabel(selected);
    }
    return seen.entries
        .map((e) => (id: e.key, label: e.value))
        .toList(growable: false);
  }

  @override
  void initState() {
    super.initState();
    if (widget.active) _load(refresh: true);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant LogsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cacheRevision != widget.cacheRevision ||
        oldWidget.ledger != widget.ledger) {
      _request++;
      _entries = const [];
      _visible = const [];
      _dayLabels = const [];
      _searchIndex.clear();
      _next = null;
      _loaded = false;
      _loading = false;
      _error = null;
    }
    if (widget.active && !_loaded && !_loading) _load(refresh: true);
  }

  Future<void> _load({required bool refresh}) async {
    if (_loading) return;
    final request = ++_request;
    final range = _range;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      WalletBalance? latestBalance = _balance;
      if (refresh && widget.readBalance != null) {
        try {
          latestBalance = await widget.readBalance!();
        } on Exception {
          // Retain cached wallet metadata if only balance lookup fails.
        }
      }
      final page = await widget.ledger.fetchPage(
        start: range == null
            ? null
            : reportingDate(
                range.start.year,
                range.start.month,
                range.start.day,
              ),
        end: range == null
            ? null
            : reportingDate(range.end.year, range.end.month, range.end.day + 1),
        after: refresh ? null : _next,
        limit: 25,
      );
      if (!mounted || request != _request) return;
      setState(() {
        _balance = latestBalance;
        final known = refresh
            ? <String, LedgerEntry>{}
            : {for (final entry in _entries) entry.id: entry};
        for (final entry in page.entries) {
          known.putIfAbsent(entry.id, () => entry);
        }
        _entries = known.values.toList(growable: false);
        _rebuildVisible(entriesChanged: true);
        _next = page.next;
        _loaded = true;
        _loading = false;
      });
    } on Exception catch (error) {
      if (!mounted || request != _request) return;
      setState(() {
        _error = switch (error) {
          FirestoreFailure(:final message) ||
          LedgerFailure(:final message) => message,
          _ => 'TrackX couldn’t load transactions. Try again.',
        };
        _loading = false;
      });
    }
  }

  void _setRange(DateTimeRange? value) {
    setState(() {
      _range = value;
      _loading = false;
      _entries = const [];
      _visible = const [];
      _dayLabels = const [];
      _searchIndex.clear();
      _next = null;
      _loaded = false;
    });
    _load(refresh: true);
  }

  Future<void> _chooseRange() async {
    final today = reportingTime(DateTime.now());
    final value = await showDateRangePicker(
      context: context,
      firstDate: DateTime(1900),
      lastDate: DateTime(today.year, today.month, today.day),
      initialDateRange: _range,
      helpText: 'Date range · Asia/Kolkata',
    );
    if (!mounted || value == null) return;
    _setRange(value);
  }

  Future<void> _details(LedgerEntry entry) async {
    if (_detailsOpen) return;
    _detailsOpen = true;
    widget.onTutorialModalChanged?.call(true);
    final transfer = entry.kind == EntryKind.transfer;
    final reversed = entry.reversedByEntryId != null;
    final canMutate =
        !_loading &&
        _error == null &&
        !reversed &&
        entry.kind != EntryKind.adjustment &&
        entry.kind != EntryKind.reversal &&
        _unconfirmed == null &&
        !widget.blockedByOtherOperation;
    try {
      final action = await showFinanceSheet<_DetailAction>(
        context: context,
        builder: (context) => FinanceSheet(
          title: reversed ? '${entry.kind.label} · Reversed' : entry.kind.label,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FinanceAmount(
                transfer ? entry.amountPaise : entry.signedPaise,
                signed: !transfer,
                style: Theme.of(context).textTheme.headlineLarge,
              ),
              const SizedBox(height: TrackXSpace.s),
              Text(
                '${entry.walletLabelFor(_balance)} · ${reportingDateLabel(entry.occurredAt)} · ${reportingClock(entry.occurredAt)} IST',
              ),
              if (entry.kind != EntryKind.reversal) ...[
                const SizedBox(height: TrackXSpace.m),
                Text(entry.note.isEmpty ? 'No note' : entry.note),
              ],
              if (entry.reversedByEntryId case final reversal?) ...[
                const SizedBox(height: TrackXSpace.m),
                SelectableText('Reversed by $reversal'),
              ],
              if (entry.reversesEntryId case final original?) ...[
                const SizedBox(height: TrackXSpace.m),
                SelectableText('Reversal of $original'),
              ],
              if (entry.kind.canReverse ||
                  entry.kind == EntryKind.reversal) ...[
                const SizedBox(height: TrackXSpace.s),
                SelectableText('Transaction reference: ${entry.id}'),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close'),
            ),
            if (canMutate && entry.kind.canReverse)
              TextButton(
                onPressed: () =>
                    Navigator.of(context).pop(_DetailAction.reverse),
                child: const Text('Reverse transaction'),
              ),
            if (canMutate &&
                entry.kind != EntryKind.debt &&
                entry.kind != EntryKind.repayment)
              FilledButton(
                onPressed: () => Navigator.of(context).pop(_DetailAction.edit),
                child: const Text('Edit transaction'),
              ),
          ],
        ),
      );
      if (!mounted) return;
      switch (action) {
        case _DetailAction.reverse:
          await _reverse(LedgerIntent.reverse(entry), original: entry);
        case _DetailAction.edit:
          await _edit(entry);
        case null:
          break;
      }
    } finally {
      _detailsOpen = false;
      widget.onTutorialModalChanged?.call(false);
    }
  }

  void _setUnconfirmed(LedgerIntent? intent) {
    if (!mounted) return;
    widget.onUnconfirmed(intent != null);
    widget.onPendingOperation?.call(intent);
    setState(() => _unconfirmed = intent);
  }

  Future<void> _reverse(LedgerIntent intent, {LedgerEntry? original}) =>
      _mutate(
        'Transaction reversed.',
        (_) => ReversalSheet(
          intent: intent,
          repository: widget.ledger,
          original: original,
          readBalance: widget.readBalance,
          onUnconfirmed: _setUnconfirmed,
        ),
      );

  Future<void> _edit(LedgerEntry? entry) async {
    final retry = _unconfirmed;
    if (retry?.isReversal == true) {
      await _reverse(retry!);
      return;
    }
    final kind = retry?.kind ?? entry?.kind;
    if (kind == null) return;
    await _mutate(
      'Transaction updated.',
      (_) => LedgerDialog(
        kind: kind,
        repository: widget.ledger,
        entry: entry,
        retry: retry,
        readBalance: widget.readBalance,
        onUnconfirmed: _setUnconfirmed,
      ),
    );
  }

  Future<void> _mutate(String success, WidgetBuilder builder) async {
    if (_mutationOpen || widget.blockedByOtherOperation) return;
    _mutationOpen = true;
    try {
      final saved = await showFinanceSheet<bool>(
        context: context,
        protectInput: true,
        builder: builder,
      );
      if (saved == true && mounted) {
        widget.onLedgerChanged();
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(success)));
        await _load(refresh: true);
      }
    } finally {
      _mutationOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active && !_loaded) return const SizedBox.shrink();
    final query = _search.text.trim();
    final visible = _visible;
    final hasFilters = _kind != null || _wallet != null || _range != null;
    return RefreshIndicator(
      onRefresh: () => _load(refresh: true),
      child: CustomScrollView(
        key: const PageStorageKey<String>('logs'),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              TrackXSpace.gutter,
              TrackXSpace.l,
              TrackXSpace.gutter,
              TrackXSpace.m,
            ),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TrackXHeader(
                    active: widget.active,
                    title: 'Logs',
                    subtitle: 'Every transaction, in one place.',
                    icon: Icons.receipt_long_outlined,
                    actions: [
                      TrackXHeaderAction(
                        tooltip: 'Refresh transactions',
                        onPressed: () => _load(refresh: true),
                        icon: Icons.refresh,
                      ),
                    ],
                    child: Column(
                      key: !_loading && visible.isEmpty
                          ? widget.tutorialHistoryKey
                          : null,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (widget.preview) ...[
                          const Text('Visual preview · sample layout'),
                          const SizedBox(height: TrackXSpace.s),
                        ],
                        TextField(
                          controller: _search,
                          onChanged: (_) => setState(_rebuildVisible),
                          textInputAction: TextInputAction.search,
                          decoration: InputDecoration(
                            labelText: 'Search loaded transactions',
                            prefixIcon: const Icon(Icons.search_outlined),
                            suffixIcon: query.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: 'Clear search',
                                    icon: const Icon(Icons.close),
                                    onPressed: () => setState(() {
                                      _search.clear();
                                      _rebuildVisible();
                                    }),
                                  ),
                          ),
                        ),
                        const SizedBox(height: TrackXSpace.s),
                        Wrap(
                          spacing: TrackXSpace.s,
                          runSpacing: TrackXSpace.xs,
                          children: [
                            FilterChip(
                              label: const Text('Filters'),
                              avatar: const Icon(Icons.tune, size: 17),
                              selected: _filterOpen || hasFilters,
                              onSelected: (_) =>
                                  setState(() => _filterOpen = !_filterOpen),
                            ),
                            if (_kind case final kind?)
                              InputChip(
                                label: Text('Type · ${kind.label}'),
                                deleteButtonTooltipMessage:
                                    'Remove transaction type filter',
                                onDeleted: () => setState(() {
                                  _kind = null;
                                  _rebuildVisible();
                                }),
                              ),
                            if (_wallet case final walletId?)
                              InputChip(
                                label: Text(
                                  'Wallet · ${_walletFilterLabel(walletId)}',
                                ),
                                deleteButtonTooltipMessage:
                                    'Remove wallet filter',
                                onDeleted: () => setState(() {
                                  _wallet = null;
                                  _rebuildVisible();
                                }),
                              ),
                            if (_range case final range?)
                              InputChip(
                                label: Text(
                                  '${range.start.day}/${range.start.month} – ${range.end.day}/${range.end.month}',
                                ),
                                deleteButtonTooltipMessage:
                                    'Remove date range filter',
                                onDeleted: () => _setRange(null),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: TrackXSpace.s),
                  if (_entries.isNotEmpty && (_loading || _error != null))
                    Padding(
                      padding: const EdgeInsets.only(bottom: TrackXSpace.s),
                      child: Text(
                        _error == null
                            ? 'Refreshing previously loaded transactions.'
                            : 'Showing previously loaded transactions. Refresh to check for updates.',
                      ),
                    ),
                  if (_filterOpen) ...[
                    const SizedBox(height: TrackXSpace.s),
                    FinancePanel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const FinanceHeading('Transaction type'),
                          Wrap(
                            spacing: TrackXSpace.s,
                            children: [
                              for (final kind in EntryKind.values)
                                FilterChip(
                                  label: Text(switch (kind) {
                                    EntryKind.adjustment => 'Adjustment',
                                    EntryKind.transfer => 'Transfer',
                                    _ => kind.label,
                                  }),
                                  selected: _kind == kind,
                                  onSelected: (value) => setState(() {
                                    _kind = value ? kind : null;
                                    _rebuildVisible();
                                  }),
                                ),
                            ],
                          ),
                          const FinanceHeading('Wallet'),
                          Wrap(
                            spacing: TrackXSpace.s,
                            runSpacing: TrackXSpace.xs,
                            children: [
                              for (final option in _walletFilterOptions())
                                FilterChip(
                                  label: Text(option.label),
                                  selected: _wallet == option.id,
                                  onSelected: (value) => setState(() {
                                    _wallet = value ? option.id : null;
                                    _rebuildVisible();
                                  }),
                                ),
                            ],
                          ),
                          TextButton.icon(
                            onPressed: _chooseRange,
                            icon: const Icon(Icons.date_range),
                            label: const Text('Choose date range'),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (_unconfirmed != null)
                    TextButton(
                      onPressed: () => _edit(null),
                      child: const Text('Check the unconfirmed edit'),
                    ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: TrackXSpace.gutter),
            sliver: SliverList.builder(
              itemCount: visible.length,
              itemBuilder: (context, index) {
                final entry = visible[index];
                final day = _dayLabels[index];
                final newDay = index == 0 || day != _dayLabels[index - 1];
                return RepaintBoundary(
                  key: index == 0 ? widget.tutorialHistoryKey : null,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (newDay)
                        Padding(
                          padding: const EdgeInsets.only(
                            top: TrackXSpace.m,
                            bottom: TrackXSpace.s,
                          ),
                          child: FinanceHeading(day),
                        ),
                      FinancePanel(
                        padding: EdgeInsets.zero,
                        child: TransactionRow(
                          key: ValueKey(entry.id),
                          entry: entry,
                          wallets: _balance,
                          onTap: () => _details(entry),
                        ),
                      ),
                      const SizedBox(height: TrackXSpace.xs),
                    ],
                  ),
                );
              },
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              TrackXSpace.gutter,
              TrackXSpace.s,
              TrackXSpace.gutter,
              TrackXSpace.xl,
            ),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_loading)
                    const FinanceSkeleton(label: 'Loading transactions')
                  else if (_error case final error?)
                    FinanceState(
                      icon: Icons.cloud_off_outlined,
                      title: error,
                      action: TextButton(
                        onPressed: () => _load(refresh: true),
                        child: const Text('Try again'),
                      ),
                    )
                  else if (visible.isEmpty)
                    FinanceState(
                      icon: Icons.receipt_long_outlined,
                      title: query.isEmpty && !hasFilters
                          ? 'No ledger entries to show yet.'
                          : 'No matching transactions',
                      detail: query.isEmpty && !hasFilters
                          ? 'New transactions appear here after they are saved.'
                          : _next != null
                          ? 'Search and wallet/type filters apply to loaded transactions. Load more to continue.'
                          : 'Try changing the search or filters.',
                      action:
                          query.isEmpty &&
                              !hasFilters &&
                              widget.onRecordTransaction != null
                          ? TextButton(
                              onPressed: widget.onRecordTransaction,
                              child: const Text('Go to Home to record'),
                            )
                          : null,
                    ),
                  if (!_loading && _error == null && _next != null)
                    TextButton(
                      onPressed: () => _load(refresh: false),
                      child: const Text('Load more'),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
