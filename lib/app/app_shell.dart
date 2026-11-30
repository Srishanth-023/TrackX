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

class _AppShellState extends State<AppShell> {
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
              signOut: widget.signOut,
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
