import 'package:flutter/material.dart';

import '../../app/finance_widgets.dart';
import '../../core/firestore_requests.dart';
import '../../app/trackx_header.dart';
import '../../app/trackx_theme.dart';
import '../../app/trackx_typography.dart';
import '../../core/format_rupees.dart';
import '../../core/reporting_time.dart';
import '../home/home_view_model.dart';
import '../ledger/ledger.dart';
import 'analytics_charts.dart';
import 'cash_flow.dart';

class AnalyticsPage extends StatefulWidget {
  const AnalyticsPage({
    super.key,
    required this.ledger,
    required this.home,
    required this.active,
    required this.cacheRevision,
    this.preview = false,
    this.initialPeriod,
    this.notificationReport,
    this.onPeriodChanged,
    this.onMonthlySnapshot,
    this.onRecordTransaction,
    this.tutorialSummaryKey,
    this.tutorialPeriodKey,
  });

  final LedgerRepository ledger;
  final HomeViewModel home;
  final bool active;
  final int cacheRevision;
  final bool preview;
  final String? initialPeriod;
  final ({ReportPeriod period, DateTime date})? notificationReport;
  final ValueChanged<ReportPeriod>? onPeriodChanged;
  final ValueChanged<CashFlowReport>? onMonthlySnapshot;
  final VoidCallback? onRecordTransaction;
  final GlobalKey? tutorialSummaryKey;
  final GlobalKey? tutorialPeriodKey;

  @override
  State<AnalyticsPage> createState() => _AnalyticsPageState();
}

class _AnalyticsPageState extends State<AnalyticsPage> {
  static const _maxCachedReports = 12;

  late ReportPeriod _period =
      ReportPeriod.values
          .where((p) => p.name == widget.initialPeriod)
          .firstOrNull ??
      ReportPeriod.general;
  DateTime _anchor = DateTime.now();
  String? _walletFilter;
  Future<({CashFlowReport report, WalletBalance? balance})>? _result;
  final Map<String, CashFlowReport> _reportCache = {};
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
        oldWidget.ledger != widget.ledger) {
      _generation++;
      _result = null;
      _reportCache.clear();
      _cachedBalance = null;
      _balanceLoaded = false;
    } else if (!widget.active && _loading) {
      _generation++;
      _result = null;
    }
    if (widget.active && _result == null) _result = _load()..ignore();
  }

  String _cacheKey(ReportPeriod period, DateWindow window, String? walletId) =>
      '${period.name}:${window.start.millisecondsSinceEpoch}:${window.end.millisecondsSinceEpoch}:${walletId ?? 'all'}';

  void _storeCachedReport(String key, CashFlowReport report) {
    _reportCache.remove(key);
    _reportCache[key] = report;
    if (_reportCache.length > _maxCachedReports) {
      _reportCache.remove(_reportCache.keys.first);
    }
  }

  Future<({CashFlowReport report, WalletBalance? balance})> _load({
    bool forceRefresh = false,
  }) async {
    final period = _period;
    final anchor = _anchor;
    final walletFilter = _walletFilter;
    final window = reportWindow(period, anchor);
    final key = _cacheKey(period, window, walletFilter);
    if (!forceRefresh && _balanceLoaded && _reportCache.containsKey(key)) {
      return (report: _reportCache[key]!, balance: _cachedBalance);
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
      final report = (!forceRefresh && _reportCache.containsKey(key))
          ? _reportCache[key]!
          : await loadCashFlow(
              widget.ledger,
              period,
              anchor,
              isCurrent: isCurrent,
              walletId: walletFilter,
              balance: balance,
            );
      if (!isCurrent()) throw const LedgerFailure('Report selection changed.');
      _storeCachedReport(key, report);
      if (walletFilter == null &&
          period == ReportPeriod.monthly &&
          report.window.contains(DateTime.now())) {
        widget.onMonthlySnapshot?.call(report);
      }
      return (report: report, balance: balance);
    } finally {
      if (generation == _generation) _loading = false;
    }
  }

  void _change(
    ReportPeriod period,
    DateTime anchor, {
    bool forceRefresh = false,
    String? walletFilter,
    bool updateWalletFilter = false,
  }) {
    final periodChanged = _period != period;
    setState(() {
      _period = period;
      _anchor = anchor;
      if (updateWalletFilter) _walletFilter = walletFilter;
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
    _change(_period, reportingDate(date.year, date.month, date.day));
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active && _result == null) return const SizedBox.shrink();
    final window = reportWindow(_period, _anchor);
    final start = reportingDateLabel(window.start);
    final end = reportingDateLabel(
      window.end.subtract(const Duration(microseconds: 1)),
    );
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
              onPressed: () => _change(_period, _anchor, forceRefresh: true),
            ),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.preview) const Text('Visual preview · sample layout'),
              Row(
                children: [
                  IconButton(
                    tooltip: 'Previous period',
                    icon: const Icon(Icons.chevron_left),
                    onPressed: () =>
                        _change(_period, shiftReport(_period, _anchor, -1)),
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
                    onPressed: () =>
                        _change(_period, shiftReport(_period, _anchor, 1)),
                  ),
                ],
              ),
              Wrap(
                key: widget.tutorialPeriodKey,
                spacing: TrackXSpace.s,
                runSpacing: TrackXSpace.xs,
                children: [
                  for (final period in ReportPeriod.values)
                    ChoiceChip(
                      label: Text(
                        period == ReportPeriod.general
                            ? 'Overview'
                            : period.label,
                      ),
                      selected: period == _period,
                      showCheckmark: false,
                      onSelected: (selected) {
                        if (selected) _change(period, _anchor);
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: TrackXSpace.m),
        KeyedSubtree(
          key: widget.tutorialSummaryKey,
          child:
              FutureBuilder<({CashFlowReport report, WalletBalance? balance})>(
                future: _result,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const FinanceSkeleton(label: 'Loading report');
                  }
                  final result = snapshot.data;
                  if (result == null) {
                    final error = snapshot.error;
                    final cached =
                        _reportCache[_cacheKey(_period, window, _walletFilter)];
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        FinanceState(
                          icon: Icons.cloud_off_outlined,
                          title: switch (error) {
                            LedgerFailure(:final message) ||
                            FirestoreFailure(:final message) => message,
                            _ => 'This report is unavailable.',
                          },
                          detail: cached == null ? null : 'Showing the last loaded report for this period.',
                          action: TextButton(
                            onPressed: () =>
                                _change(_period, _anchor, forceRefresh: true),
                            child: const Text('Refresh report'),
                          ),
                        ),
                        if (cached != null) ...[
                          const SizedBox(height: TrackXSpace.m),
                          _CashFlowContent(
                            period: _period,
                            report: cached,
                            balance: _cachedBalance,
                            onRecordTransaction: null,
                            onSelectWallet: (walletId) => _change(
                              _period,
                              _anchor,
                              walletFilter: walletId,
                              updateWalletFilter: true,
                            ),
                          ),
                        ],
                      ],
                    );
                  }
                  return _CashFlowContent(
                    period: _period,
                    report: result.report,
                    balance: result.balance,
                    onRecordTransaction: widget.onRecordTransaction,
                    onSelectWallet: (walletId) => _change(
                      _period,
                      _anchor,
                      walletFilter: walletId,
                      updateWalletFilter: true,
                    ),
                  );
                },
              ),
        ),
      ],
    );
  }
}

class _CashFlowContent extends StatelessWidget {
  const _CashFlowContent({
    required this.period,
    required this.report,
    required this.balance,
    this.onRecordTransaction,
    this.onSelectWallet,
  });

  final VoidCallback? onRecordTransaction;
  final ValueChanged<String?>? onSelectWallet;
  final ReportPeriod period;
  final CashFlowReport report;
  final WalletBalance? balance;

  String _bucketLabel(DateTime instant) {
    final local = reportingTime(instant);
    return switch (period) {
      ReportPeriod.daily => reportingClock(instant),
      ReportPeriod.yearly => reportingDateLabel(instant).split(' ')[1],
      _ => '${local.day}/${local.month}',
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = theme.textTheme.labelMedium!;
    final figures = TrackXTypography.financial(theme.textTheme.bodyMedium!);
    final palette = TrackXColors.of(context);
    final hasActivity = report.creditPaise != 0 || report.debitPaise != 0;
    final wallet = balance;
    final showMultiWallet =
        wallet != null &&
        (!wallet.isSingleDigital ||
            wallet.archivedWallets.isNotEmpty ||
            report.walletBreakdown.length > 2 ||
            report.walletFilter != null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showMultiWallet && onSelectWallet != null) ...[
          Wrap(
            spacing: TrackXSpace.s,
            runSpacing: TrackXSpace.xs,
            children: [
              ChoiceChip(
                label: const Text('All wallets'),
                selected: report.walletFilter == null,
                onSelected: (selected) {
                  if (selected) onSelectWallet!(null);
                },
              ),
              for (final stat in report.walletBreakdown)
                ChoiceChip(
                  label: Text(
                    stat.archived ? '${stat.label} (Archived)' : stat.label,
                  ),
                  selected: report.walletFilter == stat.walletId,
                  onSelected: (selected) {
                    if (selected) onSelectWallet!(stat.walletId);
                  },
                ),
            ],
          ),
          const SizedBox(height: TrackXSpace.m),
        ],
        FinancePanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Net flow', style: theme.textTheme.labelLarge),
              const SizedBox(height: TrackXSpace.xs),
              FinanceAmount(
                report.netPaise,
                style: theme.textTheme.headlineLarge,
              ),
              const SizedBox(height: TrackXSpace.m),
              Wrap(
                spacing: TrackXSpace.l,
                runSpacing: TrackXSpace.s,
                children: [
                  Text(
                    'Credits  ${formatRupees(report.creditPaise)}',
                    style: figures.copyWith(color: palette.credit),
                  ),
                  Text(
                    'Debits  ${formatRupees(report.debitPaise)}',
                    style: figures.copyWith(color: palette.debit),
                  ),
                ],
              ),
              if (report.adjustments > 0) ...[
                const SizedBox(height: TrackXSpace.s),
                Text(
                  '${report.adjustments} balance adjustments excluded from cash flow.',
                ),
              ],
              if (report.transfers > 0) ...[
                const SizedBox(height: TrackXSpace.s),
                Text(
                  report.transfers == 1
                      ? '1 internal transfer excluded from cash flow.'
                      : '${report.transfers} internal transfers excluded from cash flow.',
                ),
              ],
              if (report.lentPaise > 0 || report.recoveredPaise > 0) ...[
                const SizedBox(height: TrackXSpace.s),
                Text(
                  'Debt activity · Lent ${formatRupees(report.lentPaise)} · Recovered ${formatRupees(report.recoveredPaise)} (excluded from income & expenses).',
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: TrackXSpace.l),
        const FinanceHeading('Cash flow'),
        const SizedBox(height: TrackXSpace.s),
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
        else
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
                  label: _bucketLabel,
                ),
              ],
            ),
          ),
        if (hasActivity) ...[
          ExpansionTile(
            key: const PageStorageKey<String>('amounts-by-interval'),
            title: const Text('Amounts by interval'),
            children: [
              for (final bucket in report.buckets)
                ListTile(
                  dense: true,
                  title: Text(_bucketLabel(bucket.start)),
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
          label: _bucketLabel,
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
        if (wallet != null && !wallet.isSingleDigital) ...[
          const SizedBox(height: TrackXSpace.l),
          const FinanceHeading(
            'Wallet distribution',
            description: 'Cash and individual Digital wallets',
          ),
          const SizedBox(height: TrackXSpace.s),
          MultiWalletDistributionCard(
            balance: wallet,
            onRecordTransaction: onRecordTransaction,
          ),
        ],
        if (showMultiWallet && report.walletBreakdown.isNotEmpty) ...[
          const SizedBox(height: TrackXSpace.l),
          const FinanceHeading(
            'Wallet comparison',
            description: 'Period credits, debits, and net flow by wallet',
          ),
          const SizedBox(height: TrackXSpace.s),
          WalletComparisonCard(
            breakdown: report.walletBreakdown,
            selectedWalletId: report.walletFilter,
            onSelectWallet: onSelectWallet,
            onRecordTransaction: onRecordTransaction,
          ),
        ],
      ],
    );
  }
}
