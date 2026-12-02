import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/app_reliability.dart';
import '../data/app_recovery_store.dart';
import '../features/analytics/analytics_page.dart';
import '../features/analytics/cash_flow.dart';
import '../features/home/home_page.dart';
import '../features/ledger/ledger.dart';
import '../features/logs/logs_page.dart';
import '../features/onboarding/account_setup.dart';
import '../features/settings/app_updates.dart';
import '../features/settings/app_updates_section.dart';
import '../features/settings/notification_settings.dart';
import '../features/home/home_view_model.dart';
import '../core/reporting_time.dart';
import 'finance_widgets.dart';
import '../features/settings/settings_page.dart';
import 'app_dependencies.dart';
import 'app_environment.dart';

enum _Destination {
  home('Home', Icons.home_outlined, Icons.home),
  analytics('Analytics', Icons.bar_chart_outlined, Icons.bar_chart),
  logs('Logs', Icons.receipt_long_outlined, Icons.receipt_long),
  settings('Settings', Icons.settings_outlined, Icons.settings);

  const _Destination(this.label, this.icon, this.selectedIcon);
  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.dependencies,
    this.signOut,
    this.readProfile,
    this.saveProfile,
    this.email,
    this.resetPassword,
    this.ledger,
    this.initialPending,
    this.appearance = ThemeMode.light,
    this.onAppearance,
    this.uid,
    this.recoveryStore,
    this.initialTabIndex,
    this.initialReportPeriod,
    this.updates,
  });

  final AppDependencies dependencies;
  final Future<void> Function()? signOut;
  final Future<ProfileDraft> Function()? readProfile;
  final Future<void> Function(ProfileDraft, ProfileDraft)? saveProfile;
  final String? email;
  final Future<void> Function()? resetPassword;
  final LedgerRepository? ledger;
  final LedgerIntent? initialPending;
  final ThemeMode appearance;
  final ValueChanged<ThemeMode>? onAppearance;
  final String? uid;
  final RecoveryStore? recoveryStore;
  final int? initialTabIndex;
  final String? initialReportPeriod;
  final AppUpdates? updates;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  late final AccountNotifications? _notices =
      widget.uid == null || defaultTargetPlatform != TargetPlatform.android
      ? null
      : AccountNotifications(
          widget.uid!,
          widget.dependencies.environment?.name ?? 'unknown',
        );
  int _debitRequest = 0;
  ({ReportPeriod period, DateTime date})? _notificationReport;

  @override
  void initState() {
    super.initState();
    final notices = _notices;
    if (notices == null) return;
    WidgetsBinding.instance.addObserver(this);
    widget.updates?.addListener(_notifyUpdate);
    AccountNotifications.channel.setMethodCallHandler((call) async {
      if (call.method == 'opened') _readNoticeRoute();
      if (call.method == 'permission') {
        _notifyUpdate();
        _notifyRecovery(_pending);
      }
    });
    _bindNotices(notices);
  }

  LedgerIntent? _pending;

  Future<void> _bindNotices(AccountNotifications notices) async {
    await notices.call<void>('bind');
    if (!mounted) return;
    _notifyRecovery(_pending ?? widget.initialPending);
    _notifyUpdate();
    _readNoticeRoute();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    unawaited(_notices?.call<void>('refresh'));
    _readNoticeRoute();
    _notifyUpdate();
  }

  void _notifyBalances(WalletBalance balance) {
    if (!balance.confirmed || _unconfirmedHome || _unconfirmedLog) return;
    unawaited(
      _notices?.call<void>('wallets', {
        'cash': balance.cashPaise,
        'digital': balance.digitalPaise,
      }),
    );
  }

  void _notifyRecovery(LedgerIntent? intent) {
    _pending = intent;
    unawaited(
      _notices?.call<void>('recovery', {'operation': intent?.operationId}),
    );
  }

  void _notifyUpdate() {
    final updates = widget.updates;
    final release = updates?.release;
    if (release == null || updates?.failure != null) return;
    unawaited(
      _notices?.call<void>('update', {
        'version': release.version,
        'build': release.build,
        'bytes': release.bytes,
      }),
    );
  }

  Future<void> _readNoticeRoute() async {
    final payload = await _notices?.call<Map<Object?, Object?>>('route');
    final route = payload?['route'];
    if (!mounted ||
        route == null ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    switch (route) {
      case 'debit':
        _select(_Destination.home);
        if (!_unconfirmedHome && !_unconfirmedLog) {
          setState(() => _debitRequest++);
        }
      case 'wallet':
        _select(_Destination.home);
      case 'weekly' || 'monthly':
        final at = payload?['at'];
        final now = reportingTime(
          at is int && at > 0
              ? DateTime.fromMillisecondsSinceEpoch(at)
              : DateTime.now(),
        );
        final date = route == 'weekly'
            ? reportingDate(now.year, now.month, now.day - now.weekday)
            : reportingDate(now.year, now.month, 0);
        final period = route == 'weekly'
            ? ReportPeriod.weekly
            : ReportPeriod.monthly;
        _select(_Destination.analytics);
        setState(() {
          _reportPeriod = period.name;
          _notificationReport = (period: period, date: date);
        });
        _persistUiState();
      case 'recovery':
        if (_unconfirmedHome || _unconfirmedLog) {
          _select(_unconfirmedLog ? _Destination.logs : _Destination.home);
        }
      case 'update' || 'notes':
        _select(_Destination.settings);
        final updates = widget.updates;
        if (updates == null) return;
        await updates.check();
        if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
        final section = AppUpdatesSection(updates: updates);
        final release = updates.failure == null ? updates.release : null;
        if (route == 'notes' && release != null) {
          await section.showNotes(context, release);
        } else {
          await showFinanceSheet<void>(
            context: context,
            builder: (_) => FinanceSheet(
              title: 'TrackX updates',
              body: section,
              actions: const [],
            ),
          );
        }
    }
  }

  late _Destination _selected = _unconfirmedLog
      ? _Destination.logs
      : _unconfirmedHome
      ? _Destination.home
      : _Destination.values[(widget.initialTabIndex ?? 0).clamp(0, 3)];
  late String? _reportPeriod = widget.initialReportPeriod;
  int _homeRevision = 0;
  int _analyticsRevision = 0;
  int _logsRevision = 0;
  int _profileRevision = 0;
  late bool _unconfirmedHome = widget.initialPending?.isEdit == false;
  late bool _unconfirmedLog = widget.initialPending?.isEdit == true;
  final _monthly = ValueNotifier<CashFlowReport?>(null);

  @override
  void dispose() {
    if (_notices != null) {
      WidgetsBinding.instance.removeObserver(this);
      widget.updates?.removeListener(_notifyUpdate);
      AccountNotifications.channel.setMethodCallHandler(null);
    }
    _monthly.dispose();
    super.dispose();
  }

  void _persistUiState() {
    final uid = widget.uid;
    final store = widget.recoveryStore;
    if (uid == null || store == null) return;
    store.writeUiState(
      RestorableShellState(
        uid: uid,
        tabIndex: _selected.index,
        reportPeriod: _reportPeriod,
      ),
    );
  }

  void _select(_Destination selected, {bool profile = false}) {
    if (_selected == selected && !profile) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (_selected != selected) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..removeCurrentSnackBar();
    }
    TrackXDiagnostics.instance.breadcrumb('nav.${selected.name}');
    setState(() {
      _selected = selected;
      if (profile) _profileRevision++;
    });
    _persistUiState();
  }

  void _invalidate({bool home = true, bool logs = true}) {
    _monthly.value = null;
    setState(() {
      if (home) _homeRevision++;
      if (logs) _logsRevision++;
      _analyticsRevision++;
    });
  }

  Widget _destinationIcon(_Destination destination, {required bool selected}) {
    final icon = Icon(
      selected ? destination.selectedIcon : destination.icon,
      size: 23,
    );
    final updates = widget.updates;
    if (destination != _Destination.settings || updates == null) return icon;
    return ListenableBuilder(
      listenable: updates,
      builder: (context, child) {
        final hasUpdate = updates.failure == null && updates.release != null;
        return Badge(
          isLabelVisible: hasUpdate,
          child: hasUpdate
              ? Semantics(label: 'Update available', child: child)
              : child,
        );
      },
      child: icon,
    );
  }

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final ledger = widget.ledger ?? const _EmptyLedger();
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: IndexedStack(
          index: _selected.index,
          sizing: StackFit.expand,
          children: [
            HomePage(
              viewModel: widget.dependencies.home,
              onVerifiedBalance: _notifyBalances,
              debitRequest: _debitRequest,
              onPendingOperation: _notifyRecovery,
              hasSampleData: widget.dependencies.hasSampleData,
              ledger: widget.ledger,
              refreshRevision: _homeRevision,
              active: _selected == _Destination.home,
              initialPending: widget.initialPending?.isEdit == false
                  ? widget.initialPending
                  : null,
              blockedByOtherOperation: _unconfirmedLog,
              onUnconfirmed: (pending) =>
                  setState(() => _unconfirmedHome = pending),
              onProfile: () => _select(_Destination.settings, profile: true),
              onViewLogs: () => _select(_Destination.logs),
              onLedgerChanged: () => _invalidate(home: false),
              monthlySnapshot: _monthly,
            ),
            AnalyticsPage(
              ledger: ledger,
              home: widget.dependencies.home,
              active: _selected == _Destination.analytics,
              cacheRevision: _analyticsRevision,
              preview: widget.ledger == null,
              initialPeriod: _reportPeriod,
              notificationReport: _notificationReport,
              onPeriodChanged: (period) {
                _reportPeriod = period.name;
                _persistUiState();
              },
              onRecordTransaction: widget.ledger == null
                  ? null
                  : () => _select(_Destination.home),
              onMonthlySnapshot: widget.ledger == null
                  ? null
                  : (report) => _monthly.value = report,
            ),
            LogsPage(
              onPendingOperation: _notifyRecovery,
              ledger: ledger,
              readBalance: widget.dependencies.home.wallet.readBalance,
              active: _selected == _Destination.logs,
              onLedgerChanged: () => _invalidate(logs: false),
              cacheRevision: _logsRevision,
              initialPending: widget.initialPending?.isEdit == true
                  ? widget.initialPending
                  : null,
              blockedByOtherOperation: _unconfirmedHome,
              onUnconfirmed: (pending) =>
                  setState(() => _unconfirmedLog = pending),
              preview: widget.dependencies.hasSampleData,
              onRecordTransaction: widget.ledger == null
                  ? null
                  : () => _select(_Destination.home),
            ),
            SettingsPage(
              updates: widget.updates,
              notifications: _notices,
              financialExport: widget.uid == null
                  ? null
                  : widget.dependencies.exportFor?.call(widget.uid!),
              active: _selected == _Destination.settings,
              readProfile: widget.readProfile,
              saveProfile: widget.saveProfile == null
                  ? null
                  : (previous, draft) async {
                      await widget.saveProfile!(previous, draft);
                      if (mounted) setState(() => _homeRevision++);
                    },
              email: widget.email,
              resetPassword: widget.resetPassword,
              environment: widget.dependencies.environment,
              clearCache: _invalidate,
              signOut: widget.signOut == null
                  ? null
                  : () async {
                      await widget.signOut!();
                      await AccountNotifications.clearAccount();
                    },
              hasUnconfirmedOperation: _unconfirmedHome || _unconfirmedLog,
              appearance: widget.appearance,
              onAppearance: widget.onAppearance,
              profileRevision: _profileRevision,
              mockFaults: widget.dependencies.mockFaults,
              onSeedSampleData:
                  !kTrackXTestingStream ||
                      widget.dependencies.seedSampleData == null
                  ? null
                  : () async {
                      final added = await widget.dependencies.seedSampleData!();
                      if (mounted) _invalidate();
                      return added;
                    },
              onResetMockWorkspace:
                  !kTrackXTestingStream ||
                      widget.dependencies.resetMockWorkspace == null
                  ? null
                  : () async {
                      await widget.recoveryStore?.clearUiState();
                      await widget.dependencies.resetMockWorkspace!();
                    },
            ),
          ],
        ),
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: colors.outlineVariant)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.dependencies.environment == AppEnvironment.mock)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Mock workspace',
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: colors.primary),
                ),
              ),
            NavigationBar(
              animationDuration: disableAnimations
                  ? Duration.zero
                  : const Duration(milliseconds: 175),
              selectedIndex: _selected.index,
              onDestinationSelected: (index) =>
                  _select(_Destination.values[index]),
              destinations: [
                for (final destination in _Destination.values)
                  NavigationDestination(
                    icon: _destinationIcon(destination, selected: false),
                    selectedIcon: _destinationIcon(destination, selected: true),
                    label: destination.label,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyLedger implements LedgerRepository {
  const _EmptyLedger();

  @override
  Future<void> commit(LedgerIntent intent) async => throw const LedgerFailure(
    'Recording transactions requires a signed-in wallet.',
  );

  @override
  Future<LedgerPage> fetchPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    int limit = 25,
  }) async => const LedgerPage([], null);
}
