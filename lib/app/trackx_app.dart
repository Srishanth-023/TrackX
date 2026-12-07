import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_reliability.dart';
import '../data/app_recovery_store.dart';
import '../data/recoverable_ledger.dart';
import '../features/ledger/ledger.dart';
import '../features/onboarding/auth_session.dart';
import '../features/onboarding/launch_intro.dart';
import '../features/onboarding/session_gate.dart';
import '../features/onboarding/startup_progress.dart';
import '../features/settings/app_updates.dart';
import '../features/settings/settings_page.dart';
import '../features/settings/notification_settings.dart';
import 'app_dependencies.dart';
import 'app_environment.dart';
import 'app_shell.dart';
import 'finance_widgets.dart';
import 'trackx_theme.dart';

class TrackXApp extends StatefulWidget {
  const TrackXApp({
    super.key,
    required this.initialize,
    this.waitForLaunchHandoff,
    this.recoveryStore,
  });

  final Future<AppDependencies> Function() initialize;
  final Future<void> Function()? waitForLaunchHandoff;
  final RecoveryStore? recoveryStore;

  @override
  State<TrackXApp> createState() => _TrackXAppState();
}

class _TrackXAppState extends State<TrackXApp> with WidgetsBindingObserver {
  AppUpdates? _updates;
  Future<AppDependencies>? _dependencies;
  StartupGuardState? _guardState;
  bool _checkingGuard = false;
  bool _inRecoveryMode = false;
  bool _markedHealthy = false;
  static const _appearanceChannel = MethodChannel('trackx/appearance');
  static final _lightTheme = trackxTheme(Brightness.light);
  static final _darkTheme = trackxTheme(Brightness.dark);
  final _appearance = ValueNotifier(ThemeMode.light);
  bool _appearanceChanged = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _restoreAppearance();
    if (widget.recoveryStore == null) {
      _dependencies = _initialize();
    } else {
      _checkingGuard = true;
      _checkStartupGuard();
    }
  }

  Future<void> _checkStartupGuard() async {
    final store = widget.recoveryStore!;
    final state = await store.beginStartup();
    if (state.lastNativeCrash != null) {
      TrackXDiagnostics.instance.setNativeCrashSummary(state.lastNativeCrash);
      TrackXDiagnostics.instance.breadcrumb('startup.native_crash_detected');
    }
    if (!mounted) return;
    if (state.needsRecovery) {
      TrackXDiagnostics.instance.breadcrumb('startup.recovery_mode');
      setState(() {
        _guardState = state;
        _checkingGuard = false;
        _inRecoveryMode = true;
      });
    } else {
      setState(() {
        _guardState = state;
        _checkingGuard = false;
        _dependencies = _initialize();
      });
    }
  }

  void _retryFromRecovery() {
    TrackXDiagnostics.instance.breadcrumb('startup.recovery_retry');
    setState(() {
      _inRecoveryMode = false;
      _markedHealthy = false;
      _dependencies = _initialize();
    });
  }

  void _notifyHealthyIfNeeded() {
    if (_markedHealthy || widget.recoveryStore == null) return;
    _markedHealthy = true;
    TrackXDiagnostics.instance.breadcrumb('app.healthy');
    widget.recoveryStore!.markHealthy();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _updates?.dispose();
    _appearance.dispose();
    super.dispose();
  }

  Future<AppDependencies> _initialize() async {
    final dependencies = await widget.initialize();
    if (mounted &&
        !kTrackXTestingStream &&
        defaultTargetPlatform == TargetPlatform.android &&
        dependencies.environment == AppEnvironment.production) {
      final updates = _updates ??= AppUpdates();
      unawaited(updates.check());
    }
    return dependencies;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_updates?.check());
  }

  Future<void> _restoreAppearance() async {
    try {
      final name = await _appearanceChannel.invokeMethod<String>('read');
      final saved = ThemeMode.values
          .where((mode) => mode.name == name)
          .firstOrNull;
      if (mounted && !_appearanceChanged && saved != null) {
        _appearance.value = saved;
      }
    } on PlatformException {
      // Light remains usable if the device cannot read its preference.
    } on MissingPluginException {
      // Device preferences are unavailable in the host widget runner.
    }
  }

  Future<void> _setAppearance(ThemeMode mode) async {
    _appearanceChanged = true;
    _appearance.value = mode;
    try {
      await _appearanceChannel.invokeMethod<void>('write', mode.name);
    } on PlatformException {
      _messenger.currentState?.showSnackBar(
        const SnackBar(
          content: Text(
            'Appearance changed for this session. Couldn’t save it on this device.',
          ),
        ),
      );
    } on MissingPluginException {
      // The setting still applies for the current session.
    }
  }

  final _messenger = GlobalKey<ScaffoldMessengerState>();
  final _navigator = GlobalKey<NavigatorState>();

  void _openDeviceSettings(AppEnvironment? environment) {
    final navigator = _navigator.currentState;
    if (navigator == null) return;
    navigator.push<void>(
      MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: AppBar(),
          body: SafeArea(
            child: ValueListenableBuilder(
              valueListenable: _appearance,
              builder: (context, mode, child) => SettingsPage(
                active: true,
                updates: _updates,
                hasUnconfirmedOperation: false,
                environment: environment,
                appearance: mode,
                onAppearance: _setAppearance,
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _showDiagnosticsSheet(
    BuildContext? context,
    AppEnvironment? environment,
  ) {
    if (!kTrackXTestingStream) return;
    final targetContext = context ?? _navigator.currentContext;
    if (targetContext == null) return;
    final report = TrackXDiagnostics.instance.exportReport(
      environment: environment?.name ?? 'uninitialized',
    );
    showFinanceSheet<void>(
      context: targetContext,
      builder: (context) => FinanceSheet(
        title: 'Sanitized diagnostics',
        body: SelectableText(
          report,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: report));
              Navigator.of(context).pop();
            },
            child: const Text('Copy report'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: _appearance,
      builder: (context, appearance, _) => MaterialApp(
        title: 'TrackX',
        debugShowCheckedModeBanner: false,
        theme: _lightTheme,
        darkTheme: _darkTheme,
        themeMode: appearance,
        navigatorKey: _navigator,
        scaffoldMessengerKey: _messenger,
        builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
          value: trackxSystemBars(Theme.of(context)),
          child: TrackXLaunch(
            waitForHandoff: widget.waitForLaunchHandoff,
            child: child!,
          ),
        ),
        home: _checkingGuard
            ? const StartupProgress(message: 'Checking startup safety')
            : _inRecoveryMode
            ? _StartupRecoveryScreen(
                guardState: _guardState,
                onRetry: _retryFromRecovery,
                onClearCache: () async {
                  TrackXDiagnostics.instance.clearTemporary();
                  await widget.recoveryStore?.clearUiState();
                  _messenger.currentState?.showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Temporary cache cleared. Pending ledger records were preserved.',
                      ),
                    ),
                  );
                },
                onResetPreferences: () async {
                  _appearanceChanged = true;
                  _appearance.value = ThemeMode.light;
                  await widget.recoveryStore?.resetPreferences();
                  _messenger.currentState?.showSnackBar(
                    const SnackBar(
                      content: Text('Local preferences reset to defaults.'),
                    ),
                  );
                },
                onDiagnostics: kTrackXTestingStream
                    ? (sheetContext) =>
                          _showDiagnosticsSheet(sheetContext, null)
                    : null,
              )
            : FutureBuilder<AppDependencies>(
                future: _dependencies,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const StartupProgress(message: 'Starting TrackX');
                  }
                  final dependencies = snapshot.data;
                  if (dependencies != null) {
                    _notifyHealthyIfNeeded();
                    final onboarding = dependencies.onboarding;
                    if (onboarding != null) {
                      return SessionGate(
                        repository: onboarding.sessions,
                        onSessionChanged: (uid) {
                          if (uid == null) {
                            unawaited(AccountNotifications.clearAccount());
                          } else {
                            unawaited(
                              AccountNotifications(
                                uid,
                                dependencies.environment?.name ?? 'unknown',
                              ).call<void>('bind'),
                            );
                          }
                        },
                        accounts: onboarding.accounts,
                        onDeviceSettings: () =>
                            _openDeviceSettings(dependencies.environment),
                        resetMockPassword: dependencies.resetMockPassword,
                        signInHelp: switch (dependencies.environment) {
                          AppEnvironment.mock when kDebugMode => 'Mock workspace · local only. Sign in with demo@example.test / TrackX@1234 or create any @example.test account.',
                          AppEnvironment.emulator =>
                            const bool.fromEnvironment('TRACKX_EMULATOR_USB')
                                ? 'Local Firebase test build. Connect by USB and enable ADB reverse for Auth and Firestore.'
                                : 'Local Firebase test build for an Android emulator. Start Auth and Firestore before signing in.',
                          _ => null,
                        },
                        home: (session, home) => _LedgerRecoveryGate(
                          key: ValueKey(session.uid),
                          uid: session.uid,
                          ledger: dependencies.ledgerFor?.call(session.uid!),
                          recoveryStore: widget.recoveryStore,
                          onDeviceSettings: () =>
                              _openDeviceSettings(dependencies.environment),
                          onDiagnostics: kTrackXTestingStream
                              ? (sheetContext) => _showDiagnosticsSheet(
                                  sheetContext,
                                  dependencies.environment,
                                )
                              : null,
                          builder: (ledger, pending, restoredUi) => AppShell(
                            dependencies: AppDependencies(
                              home: home,
                              hasSampleData: false,
                              environment: dependencies.environment,
                              walletManagerFor: dependencies.walletManagerFor,
                              remindersFor: dependencies.remindersFor,
                              debtsFor: dependencies.debtsFor,
                              exportFor: dependencies.exportFor,
                              mockFaults: dependencies.mockFaults,
                              seedSampleData: dependencies.seedSampleData,
                              resetMockWorkspace:
                                  dependencies.resetMockWorkspace,
                            ),
                            uid: session.uid,
                            recoveryStore: widget.recoveryStore,
                            initialTabIndex: restoredUi?.tabIndex,
                            initialReportPeriod: restoredUi?.reportPeriod,
                            signOut: () async {
                              await widget.recoveryStore?.clearUiState();
                              await onboarding.sessions.signOut();
                            },
                            readProfile: () =>
                                onboarding.accounts.readProfile(session.uid!),
                            saveProfile: (previous, draft) => onboarding
                                .accounts
                                .updateProfile(session.uid!, previous, draft),
                            email: session.email,
                            resetPassword:
                                session.email == null ||
                                    dependencies.environment ==
                                        AppEnvironment.mock
                                ? null
                                : () => onboarding.sessions.sendPasswordReset(
                                    session.email!,
                                  ),
                            ledger: ledger,
                            initialPending: pending,
                            updates: _updates,
                            appearance: appearance,
                            onAppearance: _setAppearance,
                          ),
                        ),
                      );
                    }
                    return AppShell(
                      dependencies: dependencies,
                      updates: _updates,
                      appearance: appearance,
                      onAppearance: _setAppearance,
                    );
                  }
                  final error = snapshot.error;
                  if (error != null) {
                    TrackXDiagnostics.instance.recordError(
                      error,
                      snapshot.stackTrace,
                      operation: 'app.initialize',
                    );
                  }
                  final badBuild = error is BuildConfigurationFailure;
                  return Scaffold(
                    appBar: AppBar(title: const Text('TrackX')),
                    body: SafeArea(
                      child: ListView(
                        padding: const EdgeInsets.all(16),
                        children: [
                          FinanceState(
                            icon: Icons.cloud_off_outlined,
                            title: badBuild
                                ? 'Build configuration unavailable'
                                : 'TrackX couldn’t start.',
                            detail: badBuild
                                ? '${error.message} Install a correctly configured TrackX build.'
                                : error is OnboardingFailure
                                ? error.message
                                : 'Check your connection and try again.',
                            action: badBuild
                                ? null
                                : FilledButton.tonal(
                                    onPressed: () {
                                      final retry = widget.initialize();
                                      setState(() {
                                        _dependencies = retry;
                                      });
                                    },
                                    child: const Text('Try again'),
                                  ),
                          ),
                          Builder(
                            builder: (innerContext) => Column(
                              children: [
                                TextButton(
                                  onPressed: () => _openDeviceSettings(null),
                                  child: const Text('Device settings'),
                                ),
                                if (kTrackXTestingStream)
                                  TextButton(
                                    onPressed: () => _showDiagnosticsSheet(
                                      innerContext,
                                      null,
                                    ),
                                    child: const Text('View diagnostics'),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
      ),
    );
  }
}

class _StartupRecoveryScreen extends StatelessWidget {
  const _StartupRecoveryScreen({
    required this.guardState,
    required this.onRetry,
    required this.onClearCache,
    required this.onResetPreferences,
    this.onDiagnostics,
  });

  final StartupGuardState? guardState;
  final VoidCallback onRetry;
  final Future<void> Function() onClearCache;
  final Future<void> Function() onResetPreferences;
  final void Function(BuildContext)? onDiagnostics;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('TrackX Recovery')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(TrackXSpace.gutter),
          children: [
            FinanceState(
              icon: Icons.health_and_safety_outlined,
              title: 'Startup recovery mode',
              detail:
                  'TrackX detected repeated startup interruptions'
                  '${guardState?.lastNativeCrash != null ? ' (${guardState!.lastNativeCrash})' : ''}. '
                  'Your cloud financial records and pending operations remain safe.',
              action: FilledButton(
                onPressed: onRetry,
                child: const Text('Try again'),
              ),
            ),
            const SizedBox(height: TrackXSpace.l),
            FinancePanel(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.cleaning_services_outlined),
                    title: const Text('Clear local cache'),
                    subtitle: const Text(
                      'Clears temporary UI cache while keeping your sign-in and pending transactions.',
                    ),
                    onTap: onClearCache,
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.tune_outlined),
                    title: const Text('Reset local preferences'),
                    subtitle: const Text(
                      'Restores Light theme and default tab preferences.',
                    ),
                    onTap: onResetPreferences,
                  ),
                  if (onDiagnostics case final showDiagnostics?) ...[
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.bug_report_outlined),
                      title: const Text('View sanitized diagnostics'),
                      subtitle: const Text(
                        'Inspect safe error categories without financial data.',
                      ),
                      onTap: () => showDiagnostics(context),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LedgerRecoveryGate extends StatefulWidget {
  const _LedgerRecoveryGate({
    super.key,
    required this.ledger,
    required this.builder,
    required this.onDeviceSettings,
    this.onDiagnostics,
    this.uid,
    this.recoveryStore,
  });

  final String? uid;
  final LedgerRepository? ledger;
  final RecoveryStore? recoveryStore;
  final Widget Function(LedgerRepository?, LedgerIntent?, RestorableShellState?)
  builder;
  final VoidCallback onDeviceSettings;
  final void Function(BuildContext)? onDiagnostics;

  @override
  State<_LedgerRecoveryGate> createState() => _LedgerRecoveryGateState();
}

class _LedgerRecoveryGateState extends State<_LedgerRecoveryGate> {
  late final _ledger = widget.ledger;
  late Future<({LedgerIntent? pending, RestorableShellState? uiState})>?
  _startup = _load();

  Future<({LedgerIntent? pending, RestorableShellState? uiState})>? _load() {
    final ledger = _ledger;
    final hasPendingCheck = ledger is RecoverableLedger;
    final hasUiCheck = widget.uid != null && widget.recoveryStore != null;
    if (!hasPendingCheck && !hasUiCheck) return null;
    return () async {
      final pending = hasPendingCheck ? await ledger.loadPending() : null;
      final uiState = hasUiCheck
          ? await widget.recoveryStore!.readUiState(widget.uid!)
          : null;
      return (pending: pending, uiState: uiState);
    }();
  }

  @override
  Widget build(BuildContext context) {
    final startup = _startup;
    if (startup == null) return widget.builder(_ledger, null, null);
    return FutureBuilder<
      ({LedgerIntent? pending, RestorableShellState? uiState})
    >(
      future: startup,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const StartupProgress(message: 'Checking transaction status');
        }
        if (!snapshot.hasError) {
          final data = snapshot.data;
          return widget.builder(_ledger, data?.pending, data?.uiState);
        }
        return Scaffold(
          appBar: AppBar(title: const Text('TrackX')),
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                FinanceState(
                  icon: Icons.sync_problem_outlined,
                  title: 'Recovery record unavailable',
                  detail: 'TrackX couldn’t check for an unconfirmed transaction. No balances were modified.',
                  action: FilledButton.tonal(
                    onPressed: () {
                      final retry = _load();
                      setState(() {
                        _startup = retry;
                      });
                    },
                    child: const Text('Try again'),
                  ),
                ),
                TextButton(
                  onPressed: widget.onDeviceSettings,
                  child: const Text('Device settings'),
                ),
                if (widget.onDiagnostics case final showDiagnostics?)
                  TextButton(
                    onPressed: () => showDiagnostics(context),
                    child: const Text('View diagnostics'),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
