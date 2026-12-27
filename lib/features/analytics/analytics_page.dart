import 'package:flutter/material.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_header.dart';
import '../../app/trackx_theme.dart';
import '../../app/trackx_typography.dart';
import '../../core/firestore_requests.dart';
import '../../core/format_rupees.dart';
import '../../core/reporting_time.dart';
import '../categories/categories.dart';
import '../categories/category_selector.dart';
import '../home/home_view_model.dart';
import '../ledger/ledger.dart';
import 'analytics_charts.dart';
import 'cash_flow.dart';

enum AnalyticsView {
  overview('Overview', Icons.dashboard_outlined),
  credit('Credit', Icons.south_west_rounded),
  debit('Debit', Icons.north_east_rounded),
  accounts('Accounts', Icons.account_balance_wallet_outlined);

  const AnalyticsView(this.label, this.icon);
  final String label;
  final IconData icon;
}

typedef _LoadedWindowPayload = ({
  DateWindow window,
  DateWindow previousWindow,
  List<LedgerEntry> currentEntries,
  List<LedgerEntry>? previousEntries,
  WalletBalance? balance,
  List<TransactionCategory> categories,
});

class AnalyticsPage extends StatefulWidget {
  const AnalyticsPage({
    super.key,
    required this.ledger,
    required this.home,
    required this.active,
    required this.cacheRevision,
    this.categories,
    this.preview = false,
    this.initialPeriod,
    this.notificationReport,
    this.onPeriodChanged,
    this.onMonthlySnapshot,
    this.onRecordTransaction,
    this.onOpenLogs,
    this.tutorialSummaryKey,
    this.tutorialPeriodKey,
  });

  final LedgerRepository ledger;
  final HomeViewModel home;
  final bool active;
  final int cacheRevision;
  final CategoryRepository? categories;
  final bool preview;
  final String? initialPeriod;
  final ({ReportPeriod period, DateTime date})? notificationReport;
  final ValueChanged<ReportPeriod>? onPeriodChanged;
  final ValueChanged<CashFlowReport>? onMonthlySnapshot;
  final VoidCallback? onRecordTransaction;
  final void Function({
    EntryKind? kind,
    String? walletId,
    String? categoryId,
    DateTimeRange? range,
  })?
  onOpenLogs;
  final GlobalKey? tutorialSummaryKey;
  final GlobalKey? tutorialPeriodKey;

  @override
  State<AnalyticsPage> createState() => _AnalyticsPageState();
}

class _AnalyticsPageState extends State<AnalyticsPage> {
  static const _maxCachedWindows = 8;

  AnalyticsView _view = AnalyticsView.overview;
  late ReportPeriod _period =
      ReportPeriod.values
          .where((p) => p.name == widget.initialPeriod)
          .firstOrNull ??
      ReportPeriod.general;
  DateTime _anchor = DateTime.now();
  String? _walletFilter;
  String? _creditCategoryFilter;
  String? _debitCategoryFilter;
  String? _accountTrendWalletId;

  Future<_LoadedWindowPayload>? _result;
  final Map<String, _LoadedWindowPayload> _windowCache = {};
  WalletBalance? _cachedBalance;
  bool _balanceLoaded = false;
  int _generation = 0;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    if (widget.active) _result = _load()..ignore();
  }

  @override
  void didUpdateWidget(covariant AnalyticsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final report = widget.notificationReport;
    if (report != null && report != oldWidget.notificationReport) {
      _period = report.period;
      _anchor = report.date;
      _result = _load()..ignore();
      return;
    }
    if (oldWidget.cacheRevision != widget.cacheRevision ||
        oldWidget.ledger != widget.ledger ||
        oldWidget.categories != widget.categories) {
      _generation++;
      _result = null;
      _windowCache.clear();
      _cachedBalance = null;
      _balanceLoaded = false;
    } else if (!widget.active && _loading) {
      _generation++;
      _result = null;
    }
    if (widget.active && _result == null) _result = _load()..ignore();
  }

  String _cacheKey(ReportPeriod period, DateWindow window) =>
      '${period.name}:${window.start.millisecondsSinceEpoch}:${window.end.millisecondsSinceEpoch}';

  void _storeCachedWindow(String key, _LoadedWindowPayload payload) {
    _windowCache.remove(key);
    _windowCache[key] = payload;
    if (_windowCache.length > _maxCachedWindows) {
      _windowCache.remove(_windowCache.keys.first);
    }
  }

  Future<_LoadedWindowPayload> _load({bool forceRefresh = false}) async {
    final period = _period;
    final anchor = _anchor;
    final window = reportWindow(period, anchor);
    final prevAnchor = shiftReport(period, anchor, -1);
    final prevWindow = reportWindow(period, prevAnchor);
    final key = _cacheKey(period, window);

    final needPrevious =
        _view == AnalyticsView.credit || _view == AnalyticsView.debit;
    final existing = _windowCache[key];

    if (!forceRefresh &&
        _balanceLoaded &&
        existing != null &&
        (!needPrevious || existing.previousEntries != null)) {
      return existing;
    }

    final generation = ++_generation;
    bool isCurrent() => mounted && widget.active && generation == _generation;
    _loading = true;
    try {
      final balance = (!forceRefresh && _balanceLoaded)
          ? _cachedBalance
          : await widget.home.wallet.readBalance();
      if (!isCurrent()) throw const LedgerFailure('Report selection changed.');
      _cachedBalance = balance;
      _balanceLoaded = true;

      final catRepo = widget.categories;
      final catsFuture = (!forceRefresh && existing != null)
          ? Future.value(existing.categories)
          : catRepo == null
          ? Future.value(DefaultCategoryCatalog.allDefaults)
          : catRepo
                .fetchCategories(includeArchived: true)
                .catchError((Object _) => DefaultCategoryCatalog.allDefaults);

      final entriesFuture = (!forceRefresh && existing != null)
          ? Future.value(existing.currentEntries)
          : loadWindowEntries(widget.ledger, window, isCurrent: isCurrent);
      final prevFuture = !needPrevious
          ? Future<List<LedgerEntry>?>.value(existing?.previousEntries)
          : (!forceRefresh && existing?.previousEntries != null)
          ? Future<List<LedgerEntry>?>.value(existing!.previousEntries)
          : loadWindowEntries(widget.ledger, prevWindow, isCurrent: isCurrent)
                .then<List<LedgerEntry>?>((list) => list)
                .catchError((Object _) => const <LedgerEntry>[]);

      final currentEntries = await entriesFuture;
      final previousEntries = await prevFuture;
      final categories = await catsFuture;
      if (!isCurrent()) throw const LedgerFailure('Report selection changed.');

      final payload = (
        window: window,
        previousWindow: prevWindow,
        currentEntries: currentEntries,
        previousEntries: previousEntries,
        balance: balance,
        categories: categories,
      );
      _storeCachedWindow(key, payload);

      if (period == ReportPeriod.monthly && window.contains(DateTime.now())) {
        final overview = summarize(
          period,
          window,
          payload.currentEntries,
          balance: balance,
        );
        widget.onMonthlySnapshot?.call(overview);
      }
      return payload;
    } finally {
      if (generation == _generation) _loading = false;
    }
  }

  void _changePeriodOrAnchor(
    ReportPeriod period,
    DateTime anchor, {
    bool forceRefresh = false,
  }) {
    final periodChanged = _period != period;
    setState(() {
      _period = period;
      _anchor = anchor;
      _result = _load(forceRefresh: forceRefresh)..ignore();
    });
    if (periodChanged) widget.onPeriodChanged?.call(period);
  }

  Future<void> _chooseReportDate() async {
    final current = reportingTime(_anchor);
    final now = reportingTime(DateTime.now());
    final today = DateTime(now.year, now.month, now.day);
    final selected = DateTime(current.year, current.month, current.day);
    final date = await showDatePicker(
      context: context,
      helpText: 'Jump to report date',
      initialDate: selected.isAfter(today) ? today : selected,
      firstDate: DateTime(current.year < 1900 ? current.year : 1900),
      lastDate: today,
    );
    if (!mounted || date == null) return;
    if (date.year == current.year &&
        date.month == current.month &&
        date.day == current.day) {
      return;
    }
    _changePeriodOrAnchor(
      _period,
      reportingDate(date.year, date.month, date.day),
    );
  }

  DateTimeRange _dateRangeFor(DateWindow window) {
    final startLocal = reportingTime(window.start);
    final endLocal = reportingTime(
      window.end.subtract(const Duration(microseconds: 1)),
    );
    return DateTimeRange(
      start: DateTime(startLocal.year, startLocal.month, startLocal.day),
      end: DateTime(endLocal.year, endLocal.month, endLocal.day),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active && _result == null) return const SizedBox.shrink();
    final window = reportWindow(_period, _anchor);
    final start = reportingDateLabel(window.start);
    final end = reportingDateLabel(
      window.end.subtract(const Duration(microseconds: 1)),
    );
    final disableAnimations = MediaQuery.disableAnimationsOf(context);

    return ListView(
      key: const PageStorageKey<String>('analytics'),
      padding: const EdgeInsets.fromLTRB(
        TrackXSpace.gutter,
        TrackXSpace.l,
        TrackXSpace.gutter,
        TrackXSpace.xl,
      ),
      children: [
        TrackXHeader(
          active: widget.active,
          title: 'Analytics',
          subtitle: 'Understand your money better.',
          icon: Icons.bar_chart_outlined,
          actions: [
            TrackXHeaderAction(
              icon: Icons.calendar_today_outlined,
              tooltip: 'Choose report date',
              onPressed: _chooseReportDate,
            ),
            TrackXHeaderAction(
              icon: Icons.refresh,
              tooltip: 'Refresh report',
              onPressed: () =>
                  _changePeriodOrAnchor(_period, _anchor, forceRefresh: true),
            ),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.preview) const Text('Visual preview · sample layout'),
              Row(
                children: [
                  IconButton(
                    tooltip: 'Previous period',
                    icon: const Icon(Icons.chevron_left),
                    onPressed: () => _changePeriodOrAnchor(
                      _period,
                      shiftReport(_period, _anchor, -1),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      '${start == end ? start : '$start – $end'}\nAsia/Kolkata',
                      style: Theme.of(context).textTheme.labelLarge,
                      textAlign: TextAlign.center,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Next period',
                    icon: const Icon(Icons.chevron_right),
                    onPressed: () => _changePeriodOrAnchor(
                      _period,
                      shiftReport(_period, _anchor, 1),
                    ),
                  ),
                ],
              ),
              Wrap(
                key: widget.tutorialPeriodKey,
                spacing: TrackXSpace.xs,
                runSpacing: TrackXSpace.xs,
                children: [
                  for (final period in ReportPeriod.values)
                    ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      label: Text(
                        period == ReportPeriod.general
                            ? 'Overview'
                            : period.label,
                      ),
                      selected: period == _period,
                      showCheckmark: false,
                      onSelected: (selected) {
                        if (selected) _changePeriodOrAnchor(period, _anchor);
                      },
                    ),
                ],
              ),
              const SizedBox(height: TrackXSpace.m),
              _AnalyticsViewBar(
                selected: _view,
                onSelected: (view) => setState(() {
                  _view = view;
                  if (_view == AnalyticsView.credit ||
                      _view == AnalyticsView.debit) {
                    _result = _load()..ignore();
                  }
                }),
              ),
            ],
          ),
        ),
        const SizedBox(height: TrackXSpace.m),
        KeyedSubtree(
          key: widget.tutorialSummaryKey,
          child: FutureBuilder<_LoadedWindowPayload>(
            future: _result,
            builder: (context, snapshot) {
              final cached = _windowCache[_cacheKey(_period, window)];
              if (snapshot.connectionState != ConnectionState.done &&
                  cached == null) {
                return const FinanceSkeleton(label: 'Loading report');
              }
              final payload = snapshot.data;
              final activePayload = payload ?? cached;
              if (activePayload == null) {
                final error = snapshot.error;
                return FinanceState(
                  icon: Icons.cloud_off_outlined,
                  title: switch (error) {
                    LedgerFailure(:final message) ||
                    FirestoreFailure(:final message) => message,
                    _ => 'This report is unavailable.',
                  },
                  action: TextButton(
                    onPressed: () => _changePeriodOrAnchor(
                      _period,
                      _anchor,
                      forceRefresh: true,
                    ),
                    child: const Text('Refresh report'),
                  ),
                );
              }

              final registry = CategoryRegistry(activePayload.categories);
              final detail = buildAnalyticsDetailReport(
                _period,
                activePayload.window,
                activePayload.currentEntries,
                previousEntries: activePayload.previousEntries ?? const [],
                previousWindow: activePayload.previousEntries == null
                    ? null
                    : activePayload.previousWindow,
                walletId: _walletFilter,
                creditCategoryId: _creditCategoryFilter,
                debitCategoryId: _debitCategoryFilter,
                balance: activePayload.balance,
                categories: registry,
              );

              final content = switch (_view) {
                AnalyticsView.overview => _OverviewSection(
                  key: const ValueKey('view_overview'),
                  period: _period,
                  report: detail.overview,
                  balance: activePayload.balance,
                  onRecordTransaction: widget.onRecordTransaction,
                ),
                AnalyticsView.credit => _FlowDetailSection(
                  key: const ValueKey('view_credit'),
                  period: _period,
                  isCredit: true,
                  summary: detail.creditSummary,
                  allWallets: detail.accountStats,
                  selectedWalletId: _walletFilter,
                  selectedCategoryId: _creditCategoryFilter,
                  categories: registry.all
                      .where((c) => c.kind == CategoryKind.credit)
                      .toList(growable: false),
                  onSelectWallet: (w) => setState(() => _walletFilter = w),
                  onSelectCategory: (c) =>
                      setState(() => _creditCategoryFilter = c),
                  onTapCategory: widget.onOpenLogs == null
                      ? null
                      : (stat) => widget.onOpenLogs!(
                          kind: EntryKind.credit,
                          walletId: _walletFilter,
                          categoryId: stat.categoryId,
                          range: _dateRangeFor(activePayload.window),
                        ),
                  onTapWallet: widget.onOpenLogs == null
                      ? null
                      : (w) => widget.onOpenLogs!(
                          kind: EntryKind.credit,
                          walletId: w.walletId,
                          categoryId: _creditCategoryFilter,
                          range: _dateRangeFor(activePayload.window),
                        ),
                  onRecordTransaction: widget.onRecordTransaction,
                ),
                AnalyticsView.debit => _FlowDetailSection(
                  key: const ValueKey('view_debit'),
                  period: _period,
                  isCredit: false,
                  summary: detail.debitSummary,
                  allWallets: detail.accountStats,
                  selectedWalletId: _walletFilter,
                  selectedCategoryId: _debitCategoryFilter,
                  categories: registry.all
                      .where((c) => c.kind == CategoryKind.debit)
                      .toList(growable: false),
                  onSelectWallet: (w) => setState(() => _walletFilter = w),
                  onSelectCategory: (c) =>
                      setState(() => _debitCategoryFilter = c),
                  onTapCategory: widget.onOpenLogs == null
                      ? null
                      : (stat) => widget.onOpenLogs!(
                          kind: EntryKind.debit,
                          walletId: _walletFilter,
                          categoryId: stat.categoryId,
                          range: _dateRangeFor(activePayload.window),
                        ),
                  onTapWallet: widget.onOpenLogs == null
                      ? null
                      : (w) => widget.onOpenLogs!(
                          kind: EntryKind.debit,
                          walletId: w.walletId,
                          categoryId: _debitCategoryFilter,
                          range: _dateRangeFor(activePayload.window),
                        ),
                  onRecordTransaction: widget.onRecordTransaction,
                ),
                AnalyticsView.accounts => _AccountsSection(
                  key: const ValueKey('view_accounts'),
                  period: _period,
                  detail: detail,
                  balance: activePayload.balance,
                  selectedWalletId: _walletFilter,
                  trendWalletId: _accountTrendWalletId,
                  onSelectWallet: (w) => setState(() {
                    _walletFilter = w;
                    if (w != null) _accountTrendWalletId = w;
                  }),
                  onSelectTrendWallet: (w) =>
                      setState(() => _accountTrendWalletId = w),
                  onTapWalletLogs: widget.onOpenLogs == null
                      ? null
                      : (wId) => widget.onOpenLogs!(
                          walletId: wId,
                          range: _dateRangeFor(activePayload.window),
                        ),
                  onRecordTransaction: widget.onRecordTransaction,
                ),
              };

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (snapshot.hasError && cached != null) ...[
                    FinanceState(
                      icon: Icons.cloud_off_outlined,
                      title: switch (snapshot.error) {
                        LedgerFailure(:final message) ||
                        FirestoreFailure(:final message) => message,
                        _ => 'This report is unavailable.',
                      },
                      detail: 'Showing the last loaded report for this period.',
                      action: TextButton(
                        onPressed: () => _changePeriodOrAnchor(
                          _period,
                          _anchor,
                          forceRefresh: true,
                        ),
                        child: const Text('Refresh report'),
                      ),
                    ),
                    const SizedBox(height: TrackXSpace.m),
                  ],
                  AnimatedSwitcher(
                    duration: disableAnimations
                        ? Duration.zero
                        : const Duration(milliseconds: 220),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, animation) =>
                        FadeTransition(opacity: animation, child: child),
                    child: content,
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

String _intervalLabel(ReportPeriod period, DateTime instant) {
  final local = reportingTime(instant);
  return switch (period) {
    ReportPeriod.daily => '${local.hour.toString().padLeft(2, '0')}:00',
    ReportPeriod.weekly => const [
      'Mon',
      'Tue',
      'Wed',
      'Thu',
      'Fri',
      'Sat',
      'Sun',
    ][local.weekday - 1],
    ReportPeriod.yearly => const [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ][local.month - 1],
    _ => '${local.day}/${local.month}',
  };
}

class _OverviewSection extends StatelessWidget {
  const _OverviewSection({
    super.key,
    required this.period,
    required this.report,
    required this.balance,
    this.onRecordTransaction,
  });

  final ReportPeriod period;
  final CashFlowReport report;
  final WalletBalance? balance;
  final VoidCallback? onRecordTransaction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = TrackXColors.of(context);
    final label = theme.textTheme.labelLarge!;
    final hasActivity = report.creditPaise > 0 || report.debitPaise > 0;
    final currentTotal = balance?.totalPaise;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FinancePanel(
          padding: EdgeInsets.all(hasActivity ? TrackXSpace.m : TrackXSpace.s),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (hasActivity) ...[
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.end,
                  spacing: TrackXSpace.l,
                  runSpacing: TrackXSpace.s,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Net flow', style: theme.textTheme.labelLarge),
                        const SizedBox(height: 2),
                        FinanceAmount(
                          report.netPaise,
                          style: theme.textTheme.headlineMedium,
                        ),
                      ],
                    ),
                    if (currentTotal != null)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Available balance',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 2),
                          FinanceAmount(
                            currentTotal,
                            style: theme.textTheme.titleMedium,
                          ),
                        ],
                      ),
                  ],
                ),
                const SizedBox(height: TrackXSpace.s),
                Row(
                  children: [
                    Expanded(
                      child: _MetricTile(
                        label: 'Total income',
                        paise: report.creditPaise,
                        color: palette.credit,
                      ),
                    ),
                    const SizedBox(width: TrackXSpace.s),
                    Expanded(
                      child: _MetricTile(
                        label: 'Total expenditure',
                        paise: report.debitPaise,
                        color: palette.debit,
                      ),
                    ),
                  ],
                ),
              ] else ...[
                Wrap(
                  spacing: TrackXSpace.m,
                  runSpacing: TrackXSpace.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Net flow  ', style: theme.textTheme.titleSmall),
                        FinanceAmount(
                          report.netPaise,
                          style: theme.textTheme.titleSmall,
                        ),
                      ],
                    ),
                    if (currentTotal != null)
                      Text(
                        'Available · ${formatRupees(currentTotal)}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    Text(
                      'Income ₹0.00 · Spend ₹0.00',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ],
              if (report.adjustments > 0) ...[
                const SizedBox(height: TrackXSpace.s),
                Text(
                  '${report.adjustments} balance adjustments excluded from cash flow.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
              if (report.transfers > 0) ...[
                const SizedBox(height: TrackXSpace.xs),
                Text(
                  report.transfers == 1
                      ? '1 internal transfer excluded from cash flow.'
                      : '${report.transfers} internal transfers excluded from cash flow.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
              if (report.lentPaise > 0 || report.recoveredPaise > 0) ...[
                const SizedBox(height: TrackXSpace.xs),
                Text(
                  'Debt activity · Lent ${formatRupees(report.lentPaise)} · Recovered ${formatRupees(report.recoveredPaise)} (excluded from income & expenses).',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
        SizedBox(height: hasActivity ? TrackXSpace.l : TrackXSpace.s),
        if (hasActivity) ...[
          const FinanceHeading('Cash flow'),
          const SizedBox(height: TrackXSpace.xs),
        ],
        if (!hasActivity)
          FinanceState(
            icon: Icons.bar_chart,
            title: 'No credits or debits in this period.',
            detail: 'Record transactions to see your cash flow here.',
            action: onRecordTransaction == null
                ? null
                : TextButton(
                    onPressed: onRecordTransaction,
                    child: const Text('Go to Home to record'),
                  ),
          )
        else ...[
          FinancePanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: TrackXSpace.l,
                  children: [
                    Text(
                      'Credit · left bar',
                      style: label.copyWith(color: palette.credit),
                    ),
                    Text(
                      'Debit · right bar',
                      style: label.copyWith(color: palette.debit),
                    ),
                  ],
                ),
                const SizedBox(height: TrackXSpace.s),
                CreditDebitBarChart(
                  buckets: report.buckets,
                  label: (d) => _intervalLabel(period, d),
                ),
              ],
            ),
          ),
          ExpansionTile(
            key: const PageStorageKey<String>('amounts-by-interval'),
            title: const Text('Amounts by interval'),
            children: [
              for (final bucket in report.buckets)
                ListTile(
                  dense: true,
                  title: Text(_intervalLabel(period, bucket.start)),
                  subtitle: Text(
                    'Credit ${formatRupees(bucket.creditPaise)} · Debit ${formatRupees(bucket.debitPaise)}',
                    style: TrackXTypography.financial(
                      theme.textTheme.bodySmall!,
                    ),
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: TrackXSpace.l),
        const FinanceHeading('Balance trend'),
        const SizedBox(height: TrackXSpace.s),
        BalanceTrendCard(
          report: report,
          balance: balance,
          label: (d) => _intervalLabel(period, d),
          now: DateTime.now(),
          onRecordTransaction: onRecordTransaction,
        ),
        const SizedBox(height: TrackXSpace.l),
        const FinanceHeading(
          'Cash vs Digital',
          description: 'Current wallet distribution',
        ),
        const SizedBox(height: TrackXSpace.s),
        CashDigitalDonutCard(
          balance: balance,
          onRecordTransaction: onRecordTransaction,
        ),
        const SizedBox(height: TrackXSpace.l),
        const FinanceHeading('Spending by payment method'),
        const SizedBox(height: TrackXSpace.s),
        SpendingByMethodCard(
          cashDebitPaise: report.cashDebitPaise,
          digitalDebitPaise: report.digitalDebitPaise,
          onRecordTransaction: onRecordTransaction,
        ),
      ],
    );
  }
}

class _FlowDetailSection extends StatelessWidget {
  const _FlowDetailSection({
    super.key,
    required this.period,
    required this.isCredit,
    required this.summary,
    required this.allWallets,
    required this.selectedWalletId,
    required this.selectedCategoryId,
    required this.categories,
    required this.onSelectWallet,
    required this.onSelectCategory,
    this.onTapCategory,
    this.onTapWallet,
    this.onRecordTransaction,
  });

  final ReportPeriod period;
  final bool isCredit;
  final FlowSectionSummary summary;
  final List<WalletPeriodStats> allWallets;
  final String? selectedWalletId;
  final String? selectedCategoryId;
  final List<TransactionCategory> categories;
  final ValueChanged<String?> onSelectWallet;
  final ValueChanged<String?> onSelectCategory;
  final ValueChanged<CategoryPeriodStats>? onTapCategory;
  final ValueChanged<WalletPeriodStats>? onTapWallet;
  final VoidCallback? onRecordTransaction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final palette = TrackXColors.of(context);
    final accent = isCredit ? palette.credit : palette.debit;
    final hasActivity = summary.count > 0 && summary.totalPaise > 0;
    final topCategory = summary.categoryBreakdown.isEmpty
        ? null
        : summary.categoryBreakdown.first;
    final selectedCat = selectedCategoryId == null
        ? null
        : (selectedCategoryId == uncategorizedCategoryId
              ? null
              : categories
                    .where((c) => c.id == selectedCategoryId)
                    .firstOrNull);

    final selectedWallet = selectedWalletId == null
        ? null
        : allWallets.where((w) => w.walletId == selectedWalletId).firstOrNull;
    final walletLabel = selectedWallet == null
        ? 'All wallets'
        : (selectedWallet.archived
              ? '${selectedWallet.label} (Archived)'
              : selectedWallet.label);
    final categoryLabel = selectedCategoryId == null
        ? 'All categories'
        : selectedCategoryId == uncategorizedCategoryId
        ? uncategorizedCategoryName
        : (selectedCat?.name ?? 'Selected category');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _FlowFilterBar(
          walletLabel: walletLabel,
          walletActive: selectedWalletId != null,
          onTapWallet: () async {
            final chosen = await _WalletFilterSheet.show(
              context,
              wallets: allWallets,
              selectedId: selectedWalletId,
            );
            if (chosen != null) {
              onSelectWallet(chosen.walletId);
            }
          },
          onClearWallet: selectedWalletId == null
              ? null
              : () => onSelectWallet(null),
          categoryLabel: categoryLabel,
          categoryIcon: selectedCat?.icon.iconData ?? Icons.category_outlined,
          categoryColor: selectedCat?.color.resolve(theme.brightness),
          categoryActive: selectedCategoryId != null,
          onTapCategory: () async {
            final chosen = await _AnalyticsCategoryFilterSheet.show(
              context,
              kind: isCredit ? CategoryKind.credit : CategoryKind.debit,
              categories: categories,
              selectedId: selectedCategoryId,
            );
            if (chosen != null) {
              onSelectCategory(chosen.categoryId);
            }
          },
          onClearCategory: selectedCategoryId == null
              ? null
              : () => onSelectCategory(null),
        ),
        const SizedBox(height: TrackXSpace.m),
        FinancePanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isCredit ? 'Total income' : 'Total expenditure',
                style: theme.textTheme.labelLarge,
              ),
              const SizedBox(height: TrackXSpace.xs),
              Row(
                children: [
                  Expanded(
                    child: FinanceAmount(
                      summary.totalPaise,
                      style: theme.textTheme.headlineLarge?.copyWith(
                        color: accent,
                      ),
                    ),
                  ),
                  if (summary.previousComparison case final cmp?
                      when cmp.hasSufficientPreviousData)
                    _ComparisonBadge(comparison: cmp, isCredit: isCredit),
                ],
              ),
              const SizedBox(height: TrackXSpace.m),
              Row(
                children: [
                  Expanded(
                    child: _MetricTextTile(
                      label: isCredit ? 'Credit entries' : 'Debit entries',
                      value: '${summary.count}',
                    ),
                  ),
                  const SizedBox(width: TrackXSpace.s),
                  Expanded(
                    child: _MetricTile(
                      label: isCredit ? 'Average credit' : 'Average expense',
                      paise: summary.averagePaise,
                      color: accent,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: TrackXSpace.s),
              Row(
                children: [
                  Expanded(
                    child: _MetricTile(
                      label: isCredit ? 'Largest credit' : 'Largest expense',
                      paise: summary.largestEntry?.amountPaise ?? 0,
                      color: accent,
                    ),
                  ),
                  if (!isCredit && topCategory != null) ...[
                    const SizedBox(width: TrackXSpace.s),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(TrackXSpace.s),
                        decoration: BoxDecoration(
                          color: colors.surfaceContainerHighest.withValues(
                            alpha: 0.45,
                          ),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Highest category',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              topCategory.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: TrackXSpace.l),
        FinanceHeading(isCredit ? 'Income trend' : 'Expenditure trend'),
        const SizedBox(height: TrackXSpace.s),
        if (!hasActivity)
          FinanceState(
            icon: Icons.show_chart_rounded,
            title: isCredit
                ? 'No credits recorded for this selection.'
                : 'No debits recorded for this selection.',
            detail: 'Try clearing filters or switching reporting period.',
            action: onRecordTransaction == null
                ? null
                : TextButton(
                    onPressed: onRecordTransaction,
                    child: const Text('Go to Home to record'),
                  ),
          )
        else
          FinancePanel(
            child: FlowTrendLineChart(
              buckets: summary.buckets,
              isCredit: isCredit,
              label: (d) => _intervalLabel(period, d),
            ),
          ),
        const SizedBox(height: TrackXSpace.l),
        FinanceHeading(
          isCredit ? 'Income by category' : 'Spending by category',
        ),
        const SizedBox(height: TrackXSpace.s),
        CategoryDistributionCard(
          stats: summary.categoryBreakdown,
          totalPaise: summary.totalPaise,
          isCredit: isCredit,
          selectedCategoryId: selectedCategoryId,
          onTapCategory: onTapCategory,
        ),
        const SizedBox(height: TrackXSpace.l),
        FinanceHeading(isCredit ? 'Income by wallet' : 'Spending by wallet'),
        const SizedBox(height: TrackXSpace.s),
        WalletFlowBreakdownCard(
          stats: summary.walletBreakdown,
          isCredit: isCredit,
          onTapWallet: onTapWallet,
        ),
      ],
    );
  }
}

class _AccountsSection extends StatelessWidget {
  const _AccountsSection({
    super.key,
    required this.period,
    required this.detail,
    required this.balance,
    required this.selectedWalletId,
    required this.trendWalletId,
    required this.onSelectWallet,
    required this.onSelectTrendWallet,
    this.onTapWalletLogs,
    this.onRecordTransaction,
  });

  final ReportPeriod period;
  final AnalyticsDetailReport detail;
  final WalletBalance? balance;
  final String? selectedWalletId;
  final String? trendWalletId;
  final ValueChanged<String?> onSelectWallet;
  final ValueChanged<String?> onSelectTrendWallet;
  final ValueChanged<String>? onTapWalletLogs;
  final VoidCallback? onRecordTransaction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final palette = TrackXColors.of(context);
    final b = balance;
    final isSingleDigital = b == null || b.isSingleDigital;
    final total = b?.totalPaise ?? 0;

    final availableTrendIds = detail.walletBalanceTrends.keys.toList();
    final activeTrendId =
        trendWalletId != null &&
            detail.walletBalanceTrends.containsKey(trendWalletId)
        ? trendWalletId!
        : (availableTrendIds.isNotEmpty ? availableTrendIds.first : null);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!isSingleDigital && b.allKnownSummaries.isNotEmpty) ...[
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ChoiceChip(
                  label: const Text('All accounts'),
                  selected: selectedWalletId == null,
                  onSelected: (_) => onSelectWallet(null),
                ),
                const SizedBox(width: TrackXSpace.s),
                for (final w in b.allKnownSummaries) ...[
                  ChoiceChip(
                    label: Text(w.archived ? '${w.name} (Archived)' : w.name),
                    selected: selectedWalletId == w.id,
                    onSelected: (sel) => onSelectWallet(sel ? w.id : null),
                  ),
                  const SizedBox(width: TrackXSpace.s),
                ],
              ],
            ),
          ),
          const SizedBox(height: TrackXSpace.m),
        ],
        FinancePanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Current balances', style: theme.textTheme.labelLarge),
              const SizedBox(height: TrackXSpace.xs),
              FinanceAmount(total, style: theme.textTheme.headlineLarge),
              const SizedBox(height: TrackXSpace.m),
              Row(
                children: [
                  Expanded(
                    child: _MetricTile(
                      label: 'Cash',
                      paise: b?.cashPaise ?? 0,
                      color: palette.credit,
                    ),
                  ),
                  const SizedBox(width: TrackXSpace.s),
                  Expanded(
                    child: _MetricTile(
                      label: isSingleDigital
                          ? (b?.primaryDigital.name ?? 'Digital')
                          : 'Combined Digital',
                      paise: b?.digitalPaise ?? 0,
                      color: colors.primary,
                    ),
                  ),
                ],
              ),
              if (!isSingleDigital) ...[
                const Divider(height: TrackXSpace.l),
                for (final w in b.activeSummaries) ...[
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: onTapWalletLogs == null
                        ? null
                        : () => onTapWalletLogs!(w.id),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          FinanceIcon(
                            w.icon,
                            color: w.color.resolve(theme.brightness),
                            background: w.color
                                .resolve(theme.brightness)
                                .withValues(alpha: 0.14),
                          ),
                          const SizedBox(width: TrackXSpace.m),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  w.name,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                Text(
                                  total == 0
                                      ? '0% of total'
                                      : '${((w.balancePaise * 100) / total).toStringAsFixed(1)}% of total',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          FinanceAmount(
                            w.balancePaise,
                            style: theme.textTheme.titleSmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
        const SizedBox(height: TrackXSpace.l),
        FinanceHeading(
          isSingleDigital ? 'Cash vs Digital' : 'Wallet distribution',
          description: 'Current share of total balance',
        ),
        const SizedBox(height: TrackXSpace.s),
        if (isSingleDigital)
          CashDigitalDonutCard(
            balance: b,
            onRecordTransaction: onRecordTransaction,
          )
        else
          MultiWalletDistributionCard(
            balance: b,
            onRecordTransaction: onRecordTransaction,
          ),
        const SizedBox(height: TrackXSpace.l),
        const FinanceHeading(
          'Period activity by wallet',
          description:
              'External credits, debits, and net cash flow (distinct from current balance)',
        ),
        const SizedBox(height: TrackXSpace.s),
        if (detail.accountStats.isEmpty)
          FinanceState(
            icon: Icons.account_balance_wallet_outlined,
            title: 'No wallet activity in this period.',
            action: onRecordTransaction == null
                ? null
                : TextButton(
                    onPressed: onRecordTransaction,
                    child: const Text('Go to Home to record'),
                  ),
          )
        else
          WalletComparisonCard(
            breakdown: detail.accountStats,
            selectedWalletId: selectedWalletId,
            onSelectWallet: onSelectWallet,
            onRecordTransaction: onRecordTransaction,
          ),
        const SizedBox(height: TrackXSpace.l),
        const FinanceHeading(
          'Internal transfers',
          description:
              'Moves between your wallets (excluded from income & expenditure)',
        ),
        const SizedBox(height: TrackXSpace.s),
        FinancePanel(
          child: detail.internalTransferCount == 0
              ? Text(
                  'No internal transfers in this period.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: _MetricTextTile(
                            label: 'Transfer count',
                            value: '${detail.internalTransferCount}',
                          ),
                        ),
                        const SizedBox(width: TrackXSpace.s),
                        Expanded(
                          child: _MetricTile(
                            label: 'Total moved',
                            paise: detail.internalTransferVolumePaise,
                            color: colors.primary,
                          ),
                        ),
                      ],
                    ),
                    if (detail.transferRoutes.isNotEmpty) ...[
                      const Divider(height: TrackXSpace.l),
                      for (final route in detail.transferRoutes)
                        Padding(
                          padding: const EdgeInsets.only(
                            bottom: TrackXSpace.xs,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${route.fromLabel} → ${route.toLabel} (${route.count})',
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                              FinanceAmount(
                                route.totalPaise,
                                style: theme.textTheme.labelLarge,
                              ),
                            ],
                          ),
                        ),
                    ],
                  ],
                ),
        ),
        if (!isSingleDigital && activeTrendId != null) ...[
          const SizedBox(height: TrackXSpace.l),
          const FinanceHeading(
            'Individual wallet balance trend',
            description:
                'Available when today falls inside the selected reporting period',
          ),
          const SizedBox(height: TrackXSpace.s),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final wId in availableTrendIds) ...[
                  ChoiceChip(
                    label: Text(b.nameFor(wId)),
                    selected: wId == activeTrendId,
                    onSelected: (_) => onSelectTrendWallet(wId),
                  ),
                  const SizedBox(width: TrackXSpace.s),
                ],
              ],
            ),
          ),
          const SizedBox(height: TrackXSpace.s),
          WalletBalanceTrendCard(
            points: detail.walletBalanceTrends[activeTrendId]!,
            walletLabel: b.nameFor(activeTrendId),
            accent:
                b.digitalById(activeTrendId)?.color.resolve(theme.brightness) ??
                colors.primary,
            label: (d) => _intervalLabel(period, d),
          ),
        ],
      ],
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.label,
    required this.paise,
    required this.color,
  });

  final String label;
  final int paise;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(TrackXSpace.s),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.45,
        ),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 2),
          FinanceAmount(
            paise,
            style: theme.textTheme.titleMedium?.copyWith(color: color),
          ),
        ],
      ),
    );
  }
}

class _MetricTextTile extends StatelessWidget {
  const _MetricTextTile({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(TrackXSpace.s),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.45,
        ),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: TrackXTypography.financial(theme.textTheme.titleMedium!),
          ),
        ],
      ),
    );
  }
}

class _ComparisonBadge extends StatelessWidget {
  const _ComparisonBadge({required this.comparison, required this.isCredit});

  final PeriodComparison comparison;
  final bool isCredit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pct = comparison.percentChange;
    final up = comparison.deltaPaise >= 0;
    final palette = TrackXColors.of(context);
    final positiveGood = isCredit ? up : !up;
    final badgeColor = positiveGood ? palette.credit : palette.debit;
    final label = pct == null
        ? '${up ? '+' : ''}${formatRupees(comparison.deltaPaise)} vs prev'
        : '${up ? '+' : ''}${pct.toStringAsFixed(0)}% vs prev';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: badgeColor.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          color: badgeColor,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _AnalyticsViewBar extends StatelessWidget {
  const _AnalyticsViewBar({required this.selected, required this.onSelected});

  final AnalyticsView selected;
  final ValueChanged<AnalyticsView> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final scaledLabelPx = MediaQuery.textScalerOf(context).scale(13);

    Widget buildSegment(AnalyticsView view, {EdgeInsetsGeometry? margin}) {
      final isSelected = view == selected;
      return Semantics(
        button: true,
        selected: isSelected,
        label: view.label,
        child: Material(
          color: isSelected ? colors.primaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            onTap: () => onSelected(view),
            borderRadius: BorderRadius.circular(10),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              margin: margin,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: isSelected
                    ? Border.all(
                        color: colors.primary.withValues(alpha: 0.28),
                        width: 1,
                      )
                    : null,
              ),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    view.label,
                    maxLines: 1,
                    softWrap: false,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: isSelected
                          ? FontWeight.w600
                          : FontWeight.w500,
                      color: isSelected
                          ? colors.onPrimaryContainer
                          : colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final compactTwoByTwo =
            constraints.maxWidth < 260 || scaledLabelPx > 20;
        return Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(13),
            border: Border.all(
              color: colors.outlineVariant.withValues(alpha: 0.7),
            ),
          ),
          child: compactTwoByTwo
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(child: buildSegment(AnalyticsView.overview)),
                        const SizedBox(width: 3),
                        Expanded(child: buildSegment(AnalyticsView.credit)),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Expanded(child: buildSegment(AnalyticsView.debit)),
                        const SizedBox(width: 3),
                        Expanded(child: buildSegment(AnalyticsView.accounts)),
                      ],
                    ),
                  ],
                )
              : Row(
                  children: [
                    for (final view in AnalyticsView.values)
                      Expanded(child: buildSegment(view)),
                  ],
                ),
        );
      },
    );
  }
}

class _FlowFilterBar extends StatelessWidget {
  const _FlowFilterBar({
    required this.walletLabel,
    required this.walletActive,
    required this.onTapWallet,
    this.onClearWallet,
    required this.categoryLabel,
    required this.categoryIcon,
    this.categoryColor,
    required this.categoryActive,
    required this.onTapCategory,
    this.onClearCategory,
  });

  final String walletLabel;
  final bool walletActive;
  final VoidCallback onTapWallet;
  final VoidCallback? onClearWallet;
  final String categoryLabel;
  final IconData categoryIcon;
  final Color? categoryColor;
  final bool categoryActive;
  final VoidCallback onTapCategory;
  final VoidCallback? onClearCategory;

  @override
  Widget build(BuildContext context) {
    final stackVertically = MediaQuery.textScalerOf(context).scale(14) > 22;
    final walletPill = _FilterDropdownPill(
      icon: Icons.account_balance_wallet_outlined,
      label: walletLabel,
      active: walletActive,
      onTap: onTapWallet,
      onClear: onClearWallet,
    );
    final categoryPill = _FilterDropdownPill(
      icon: categoryIcon,
      iconColor: categoryColor,
      label: categoryLabel,
      active: categoryActive,
      onTap: onTapCategory,
      onClear: onClearCategory,
    );
    if (stackVertically) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          walletPill,
          const SizedBox(height: TrackXSpace.xs),
          categoryPill,
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: walletPill),
        const SizedBox(width: TrackXSpace.s),
        Expanded(child: categoryPill),
      ],
    );
  }
}

class _FilterDropdownPill extends StatelessWidget {
  const _FilterDropdownPill({
    required this.icon,
    this.iconColor,
    required this.label,
    required this.active,
    required this.onTap,
    this.onClear,
  });

  final IconData icon;
  final Color? iconColor;
  final String label;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final fg = active ? colors.onSecondaryContainer : colors.onSurface;
    return Material(
      color: active ? colors.secondaryContainer : colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: active
              ? colors.primary.withValues(alpha: 0.35)
              : colors.outlineVariant,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: TrackXSpace.s,
            vertical: 9,
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 16,
                color:
                    iconColor ??
                    (active ? colors.primary : colors.onSurfaceVariant),
              ),
              const SizedBox(width: TrackXSpace.xs),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: fg,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
              if (onClear != null)
                GestureDetector(
                  onTap: onClear,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Icon(Icons.close_rounded, size: 16, color: fg),
                  ),
                )
              else
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: colors.onSurfaceVariant,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WalletFilterSheet extends StatelessWidget {
  const _WalletFilterSheet({required this.wallets, this.selectedId});

  final List<WalletPeriodStats> wallets;
  final String? selectedId;

  static Future<({String? walletId})?> show(
    BuildContext context, {
    required List<WalletPeriodStats> wallets,
    String? selectedId,
  }) => showModalBottomSheet<({String? walletId})>(
    context: context,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) =>
        _WalletFilterSheet(wallets: wallets, selectedId: selectedId),
  );

  @override
  Widget build(BuildContext context) {
    return FinanceSheet(
      title: 'Filter by wallet',
      body: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.all_inclusive_rounded),
            title: const Text('All wallets'),
            trailing: selectedId == null ? const Icon(Icons.check) : null,
            onTap: () => Navigator.of(context).pop((walletId: null)),
          ),
          for (final w in wallets)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.account_balance_wallet_outlined),
              title: Text(w.archived ? '${w.label} (Archived)' : w.label),
              trailing: selectedId == w.walletId
                  ? const Icon(Icons.check)
                  : null,
              onTap: () => Navigator.of(context).pop((walletId: w.walletId)),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _AnalyticsCategoryFilterSheet extends StatefulWidget {
  const _AnalyticsCategoryFilterSheet({
    required this.kind,
    required this.categories,
    this.selectedId,
  });

  final CategoryKind kind;
  final List<TransactionCategory> categories;
  final String? selectedId;

  static Future<({String? categoryId})?> show(
    BuildContext context, {
    required CategoryKind kind,
    required List<TransactionCategory> categories,
    String? selectedId,
  }) => showModalBottomSheet<({String? categoryId})>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _AnalyticsCategoryFilterSheet(
      kind: kind,
      categories: categories,
      selectedId: selectedId,
    ),
  );

  @override
  State<_AnalyticsCategoryFilterSheet> createState() =>
      _AnalyticsCategoryFilterSheetState();
}

class _AnalyticsCategoryFilterSheetState
    extends State<_AnalyticsCategoryFilterSheet> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final matching = widget.categories
        .where((c) => c.kind == widget.kind)
        .where(
          (c) =>
              _query.isEmpty ||
              c.name.toLowerCase().contains(_query.toLowerCase()),
        )
        .toList(growable: false);

    return FinanceSheet(
      title: 'Filter ${widget.kind.label.toLowerCase()} category',
      body: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _search,
            onChanged: (v) => setState(() => _query = v.trim()),
            decoration: InputDecoration(
              hintText: 'Search categories…',
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear search',
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () {
                        _search.clear();
                        setState(() => _query = '');
                      },
                    ),
            ),
          ),
          const SizedBox(height: TrackXSpace.s),
          if (_query.isEmpty) ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.all_inclusive_rounded),
              title: Text(
                widget.kind == CategoryKind.credit
                    ? 'All income categories'
                    : 'All expense categories',
              ),
              trailing: widget.selectedId == null
                  ? const Icon(Icons.check)
                  : null,
              onTap: () => Navigator.of(context).pop((categoryId: null)),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const CategoryBadge(
                icon: CategoryIcon.other,
                color: CategoryColor.slate,
              ),
              title: const Text(uncategorizedCategoryName),
              trailing: widget.selectedId == uncategorizedCategoryId
                  ? const Icon(Icons.check)
                  : null,
              onTap: () => Navigator.of(
                context,
              ).pop((categoryId: uncategorizedCategoryId)),
            ),
          ],
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 280),
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: matching.length,
              itemBuilder: (context, index) {
                final cat = matching[index];
                final label = cat.archived
                    ? '${cat.name} (Archived)'
                    : cat.name;
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CategoryBadge(icon: cat.icon, color: cat.color),
                  title: Text(label),
                  trailing: widget.selectedId == cat.id
                      ? const Icon(Icons.check)
                      : null,
                  onTap: () => Navigator.of(context).pop((categoryId: cat.id)),
                );
              },
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
