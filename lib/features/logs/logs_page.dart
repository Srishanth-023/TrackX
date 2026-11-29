import 'package:flutter/material.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_header.dart';
import '../../app/trackx_theme.dart';
import '../../core/reporting_time.dart';
import '../home/home_view_model.dart';
import '../ledger/ledger.dart';
import '../ledger/ledger_dialog.dart';

class LogsPage extends StatefulWidget {
  const LogsPage({
    super.key,
    required this.ledger,
    required this.active,
    required this.onLedgerChanged,
    required this.onUnconfirmed,
    required this.cacheRevision,
    this.initialPending,
    this.readBalance,
    this.onRecordTransaction,
    this.preview = false,
    this.blockedByOtherOperation = false,
  });

  final LedgerRepository ledger;
  final bool active;
  final VoidCallback onLedgerChanged;
  final ValueChanged<bool> onUnconfirmed;
  final int cacheRevision;
  final LedgerIntent? initialPending;
  final Future<WalletBalance?> Function()? readBalance;
  final VoidCallback? onRecordTransaction;
  final bool preview;
  final bool blockedByOtherOperation;

  @override
  State<LogsPage> createState() => _LogsPageState();
}

class _LogsPageState extends State<LogsPage> {
  List<LedgerEntry> _entries = const [];
  List<LedgerEntry> _visible = const [];
  List<String> _dayLabels = const [];
  final Map<String, String> _searchIndex = {};
  LedgerCursor? _next;
  late LedgerIntent? _unconfirmed = widget.initialPending;
  final _search = TextEditingController();
  EntryKind? _kind;
  WalletKind? _wallet;
  DateTimeRange? _range;
  bool _filterOpen = false;
  bool _loading = false;
  bool _loaded = false;
  String? _error;
  int _request = 0;

  void _rebuildVisible({bool entriesChanged = false}) {
    if (entriesChanged) {
      _searchIndex.clear();
      for (final entry in _entries) {
        _searchIndex[entry.id] =
            '${entry.note} ${entry.kind.label} ${entry.walletLabel}'
                .toLowerCase();
      }
    }
    final query = _search.text.trim().toLowerCase();
    final filtered = <LedgerEntry>[];
    final labels = <String>[];
    for (final entry in _entries) {
      if (_kind != null && entry.kind != _kind) continue;
      if (_wallet != null &&
          entry.wallet != _wallet &&
          entry.destination != _wallet) {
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
    if (_loading && !refresh) return;
    final request = ++_request;
    final range = _range;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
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
    } on Exception {
      if (!mounted || request != _request) return;
      setState(() {
        _error = 'TrackX couldn’t load transactions. Try again.';
        _loading = false;
      });
    }
  }

  void _setRange(DateTimeRange? value) {
    setState(() {
      _range = value;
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
    final transfer = entry.kind == EntryKind.transfer;
    final edit = await showFinanceSheet<bool>(
      context: context,
      builder: (context) => FinanceSheet(
        title: entry.kind.label,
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
              '${entry.walletLabel} · ${reportingDateLabel(entry.occurredAt)} · ${reportingClock(entry.occurredAt)} IST',
            ),
            const SizedBox(height: TrackXSpace.m),
            Text(entry.note.isEmpty ? 'No note' : entry.note),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
          if (entry.kind != EntryKind.adjustment &&
              _unconfirmed == null &&
              !widget.blockedByOtherOperation)
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Edit transaction'),
            ),
        ],
      ),
    );
    if (edit == true && mounted) await _edit(entry);
  }

  Future<void> _edit(LedgerEntry? entry) async {
    final retry = _unconfirmed;
    final kind = retry?.kind ?? entry?.kind;
    if (kind == null) return;
    final saved = await showFinanceSheet<bool>(
      context: context,
      protectInput: true,
      builder: (context) => LedgerDialog(
        kind: kind,
        repository: widget.ledger,
        entry: entry,
        retry: retry,
        readBalance: widget.readBalance,
        onUnconfirmed: (intent) {
          if (!mounted) return;
          widget.onUnconfirmed(intent != null);
          setState(() => _unconfirmed = intent);
        },
      ),
    );
    if (saved == true && mounted) {
      widget.onLedgerChanged();
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Transaction updated.')));
      await _load(refresh: true);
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
                            if (_wallet case final wallet?)
                              InputChip(
                                label: Text('Wallet · ${wallet.label}'),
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
                            children: [
                              for (final wallet in WalletKind.values)
                                FilterChip(
                                  label: Text(wallet.label),
                                  selected: _wallet == wallet,
                                  onSelected: (value) => setState(() {
                                    _wallet = value ? wallet : null;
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
