import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_reliability.dart';
import '../core/e2ee/e2ee_session.dart';
import '../data/app_recovery_store.dart';
import '../data/recoverable_ledger.dart';
import '../features/ledger/ledger.dart';
import '../features/onboarding/auth_session.dart';
import '../features/onboarding/launch_intro.dart';
import '../features/onboarding/session_gate.dart';
import '../features/onboarding/startup_progress.dart';
import '../features/security/app_security.dart';
import '../features/security/lock_screen.dart';
import '../features/security/security_setup_page.dart';
import '../features/settings/account_deletion.dart';
import '../features/settings/app_updates.dart';
import '../features/settings/delete_account_page.dart';
import '../features/settings/settings_page.dart';
import '../features/settings/notification_settings.dart';
import '../features/tutorial/tutorial_storage.dart';
import '../features/wallets/default_wallet_preference.dart';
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
    this.securityRepository,
    this.securityClock,
    this.tutorialStorage,
    this.defaultWalletStorage,
    this.deletionCheckpoints,
  });

  final Future<AppDependencies> Function() initialize;
  final Future<void> Function()? waitForLaunchHandoff;
  final RecoveryStore? recoveryStore;
  final AppSecurityRepository? securityRepository;
  final DateTime Function()? securityClock;
  final TutorialStorage? tutorialStorage;
  final DefaultWalletStorage? defaultWalletStorage;
  final DeletionCheckpointStore? deletionCheckpoints;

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
  final _launchCompleted = ValueNotifier<bool>(false);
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

  late final AppSecurityController? _security =
      widget.securityRepository == null
      ? null
      : AppSecurityController(
          repository: widget.securityRepository!,
          clock: widget.securityClock,
        );
  final _lockNavigator = GlobalKey<NavigatorState>();
  AuthSessionRepository? _activeSessions;
  String? _activeEmail;
  Future<void> Function()? _activeSignOut;
  E2eeSessionController? _activeE2ee;
  bool _securityBound = false;

  void _syncE2eeWithAppLock() {
    final sec = _security;
    final e2ee = _activeE2ee;
    if (sec == null || e2ee == null) return;
    if (sec.isLocked) {
      e2ee.lock();
    } else if (e2ee.hasDeviceKeys && !e2ee.isUnlocked) {
      unawaited(e2ee.unlockFromStorage());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_securityBound) _security?.removeListener(_syncE2eeWithAppLock);
    _security?.dispose();
    _activeE2ee?.dispose();
    _updates?.dispose();
    _appearance.dispose();
    _launchCompleted.dispose();
    super.dispose();
  }

  Future<AppDependencies> _initialize() async {
    final dependencies = await widget.initialize();
    _activeE2ee = dependencies.e2ee;
    if (!_securityBound && _security != null) {
      _securityBound = true;
      _security.addListener(_syncE2eeWithAppLock);
    }
    if (mounted &&
        !kTrackXTestingStream &&
        !kTrackXPlayDistribution &&
        defaultTargetPlatform == TargetPlatform.android &&
        dependencies.environment == AppEnvironment.production) {
      final updates = _updates ??= AppUpdates();
      unawaited(updates.check());
    }
    return dependencies;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _security?.onLifecycleState(state);
    if (state == AppLifecycleState.resumed) unawaited(_updates?.check());
  }

  @override
  Future<bool> didPopRoute() async {
    final security = _security;
    if (security != null && security.isLocked) {
      final lockNav = _lockNavigator.currentState;
      if (lockNav != null && lockNav.canPop()) {
        await lockNav.maybePop();
      }
      return true;
    }
    return super.didPopRoute();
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

  void _onAccountDeleted() {
    _navigator.currentState?.popUntil((route) => route.isFirst);
    _activeSessions = null;
    _activeEmail = null;
    _activeSignOut = null;
    _messenger.currentState?.showSnackBar(
      const SnackBar(
        content: Text(
          'Your TrackX account and associated data have been permanently deleted.',
        ),
      ),
    );
  }

  LocalAccountCleanup _localCleanupFor(
    AppDependencies dependencies,
    String uid,
  ) {
    final scope = dependencies.environment?.name ?? 'app';
    final checkpoints =
        widget.deletionCheckpoints ?? const AndroidDeletionCheckpointStore();
    return LocalAccountCleanup(
      clearSecurity: () async {
        await _security?.clearAccountSecurity(scope, uid);
        await dependencies.e2ee?.eraseAccount(scope, uid);
      },
      clearNotificationsAndReminders: () =>
          AccountNotifications.eraseAccount(uid, scope),
      clearPendingLedger: () async {
        final projectId = dependencies.firebaseProjectId;
        if (projectId != null && projectId.isNotEmpty) {
          await AndroidPendingLedgerStore.eraseAccount(projectId, uid);
        }
      },
      clearRecoveryState: () async {
        await widget.recoveryStore?.clearUiState();
      },
      clearTutorialProgress: () async {
        await widget.tutorialStorage?.clear(scope, uid);
        await widget.defaultWalletStorage?.clear(scope, uid);
      },
      setLocalDeletionPending: (pending) =>
          checkpoints.setDeletionPending(scope, uid, pending),
      isLocalDeletionPending: () => checkpoints.isDeletionPending(scope, uid),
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
        builder: (context, child) {
          final security = _security;
          Widget content = child!;
          if (security != null) {
            content = _AppSecurityOverlay(
              controller: security,
              lockNavigatorKey: _lockNavigator,
              launchCompleted: _launchCompleted,
              sessions: () => _activeSessions,
              email: () => _activeEmail,
              onSignOut: () => _activeSignOut,
              child: content,
            );
          }
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: trackxSystemBars(Theme.of(context)),
            child: TrackXLaunch(
              waitForHandoff: widget.waitForLaunchHandoff,
              onCompleted: () => _launchCompleted.value = true,
              child: content,
            ),
          );
        },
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
                        e2ee: dependencies.e2ee,
                        e2eeScope: dependencies.environment?.name ?? 'app',
                        e2eeFor: dependencies.e2eeFor,
                        e2eeMigrationFor: dependencies.e2eeMigrationFor,
                        initializeEncryptedAccount:
                            dependencies.initializeEncryptedAccount,
                        onSessionChanged: (uid) {
                          if (uid == null) {
                            _activeSessions = null;
                            _activeEmail = null;
                            _activeSignOut = null;
                            dependencies.e2ee?.lock();
                            unawaited(_security?.unbindAccount());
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
                        hasPendingDeletion:
                            dependencies.accountDeletionFor == null
                            ? null
                            : (uid) async {
                                final cleanup = _localCleanupFor(
                                  dependencies,
                                  uid,
                                );
                                if (await cleanup.isLocalDeletionPending()) {
                                  return true;
                                }
                                return dependencies.accountDeletionFor!(uid)
                                    .hasPendingDeletion();
                              },
                        deletionRecoveryBuilder:
                            dependencies.accountDeletionFor == null
                            ? null
                            : (session, signOut) => DeleteAccountPage(
                                email: session.email,
                                sessions: onboarding.sessions,
                                deletionRepository: dependencies
                                    .accountDeletionFor!(session.uid!),
                                localCleanup: _localCleanupFor(
                                  dependencies,
                                  session.uid!,
                                ),
                                security: _security,
                                onCompleted: _onAccountDeleted,
                                onSignOut: signOut,
                                initialRecoveryMode: true,
                              ),
                        onDeviceSettings: () =>
                            _openDeviceSettings(dependencies.environment),
                        resetMockPassword: dependencies.resetMockPassword,
                        signInHelp: switch (dependencies.environment) {
                          AppEnvironment.mock when kDebugMode =>
                            'Mock workspace · local only. Sign in with demo@example.test / TrackX@1234 or create any @example.test account.',
                          AppEnvironment.emulator =>
                            const bool.fromEnvironment('TRACKX_EMULATOR_USB')
                                ? 'Local Firebase test build. Connect by USB and enable ADB reverse for Auth and Firestore.'
                                : 'Local Firebase test build for an Android emulator. Start Auth and Firestore before signing in.',
                          _ => null,
                        },
                        home: (session, home) {
                          Future<void> signOutAction() async {
                            await widget.recoveryStore?.clearUiState();
                            dependencies.e2ee?.lock();
                            await onboarding.sessions.signOut();
                          }

                          Future<void> clearLocalKeysAction() async {
                            await dependencies.e2ee?.clearCurrentAccount();
                          }

                          Widget buildShell() => _LedgerRecoveryGate(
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
                                categoriesFor: dependencies.categoriesFor,
                                debtsFor: dependencies.debtsFor,
                                exportFor: dependencies.exportFor,
                                accountDeletionFor:
                                    dependencies.accountDeletionFor,
                                e2ee: dependencies.e2ee,
                                e2eeFor: dependencies.e2eeFor,
                                e2eeMigrationFor: dependencies.e2eeMigrationFor,
                                initializeEncryptedAccount:
                                    dependencies.initializeEncryptedAccount,
                                firebaseProjectId:
                                    dependencies.firebaseProjectId,
                                mockFaults: dependencies.mockFaults,
                                seedSampleData: dependencies.seedSampleData,
                                resetMockWorkspace:
                                    dependencies.resetMockWorkspace,
                              ),
                              uid: session.uid,
                              recoveryStore: widget.recoveryStore,
                              initialTabIndex: restoredUi?.tabIndex,
                              initialReportPeriod: restoredUi?.reportPeriod,
                              signOut: signOutAction,
                              clearLocalKeys: clearLocalKeysAction,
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
                              security: _security,
                              sessions: onboarding.sessions,
                              tutorialStorage: widget.tutorialStorage,
                              tutorialScope:
                                  dependencies.environment?.name ?? 'app',
                              defaultWalletStorage: widget.defaultWalletStorage,
                              localCleanup: session.uid == null
                                  ? null
                                  : _localCleanupFor(
                                      dependencies,
                                      session.uid!,
                                    ),
                              onAccountDeleted: _onAccountDeleted,
                            ),
                          );

                          final security = _security;
                          if (security == null) return buildShell();
                          final scope = dependencies.environment?.name ?? 'app';
                          return _SecuritySessionGate(
                            key: ValueKey('$scope:${session.uid}'),
                            controller: security,
                            scope: scope,
                            uid: session.uid!,
                            email: session.email,
                            sessions: onboarding.sessions,
                            signOut: signOutAction,
                            onActivateContext: (sessions, email, signOut) {
                              _activeSessions = sessions;
                              _activeEmail = email;
                              _activeSignOut = signOut;
                            },
                            onDeviceSettings: () =>
                                _openDeviceSettings(dependencies.environment),
                            childBuilder: buildShell,
                          );
                        },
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
                  detail:
                      'TrackX couldn’t check for an unconfirmed transaction. No balances were modified.',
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

class _SecuritySessionGate extends StatefulWidget {
  const _SecuritySessionGate({
    super.key,
    required this.controller,
    required this.scope,
    required this.uid,
    required this.email,
    required this.sessions,
    required this.signOut,
    required this.onActivateContext,
    required this.onDeviceSettings,
    required this.childBuilder,
  });

  final AppSecurityController controller;
  final String scope;
  final String uid;
  final String? email;
  final AuthSessionRepository sessions;
  final Future<void> Function() signOut;
  final void Function(
    AuthSessionRepository sessions,
    String? email,
    Future<void> Function() signOut,
  )
  onActivateContext;
  final VoidCallback onDeviceSettings;
  final Widget Function() childBuilder;

  @override
  State<_SecuritySessionGate> createState() => _SecuritySessionGateState();
}

class _SecuritySessionGateState extends State<_SecuritySessionGate> {
  @override
  void initState() {
    super.initState();
    _activate();
  }

  @override
  void didUpdateWidget(covariant _SecuritySessionGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != widget.scope ||
        oldWidget.uid != widget.uid ||
        oldWidget.sessions != widget.sessions ||
        oldWidget.email != widget.email) {
      _activate();
    }
  }

  void _activate() {
    widget.onActivateContext(widget.sessions, widget.email, widget.signOut);
    Future<void>.microtask(() {
      if (mounted) {
        unawaited(widget.controller.bindAccount(widget.scope, widget.uid));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        if (ctrl.uid != widget.uid ||
            ctrl.scope != widget.scope ||
            !ctrl.initialized) {
          if (ctrl.error case final error?) {
            return Scaffold(
              appBar: AppBar(title: const Text('TrackX')),
              body: SafeArea(
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    FinanceState(
                      icon: Icons.shield_outlined,
                      title: 'Security check unavailable',
                      detail: error,
                      action: FilledButton.tonal(
                        onPressed: () => unawaited(ctrl.retryBind()),
                        child: const Text('Try again'),
                      ),
                    ),
                    TextButton(
                      onPressed: widget.onDeviceSettings,
                      child: const Text('Device settings'),
                    ),
                  ],
                ),
              ),
            );
          }
          return const StartupProgress(message: 'Checking security status');
        }
        if (ctrl.requiresFirstTimeSetup) {
          return SecuritySetupPage(controller: ctrl);
        }
        if (ctrl.hideContentBeforeInitialUnlock) {
          return Scaffold(
            backgroundColor: TrackXColors.of(context).background,
            body: const SizedBox.shrink(),
          );
        }
        return widget.childBuilder();
      },
    );
  }
}

class _AppSecurityOverlay extends StatefulWidget {
  const _AppSecurityOverlay({
    required this.controller,
    required this.lockNavigatorKey,
    required this.launchCompleted,
    required this.sessions,
    required this.email,
    required this.onSignOut,
    required this.child,
  });

  final AppSecurityController controller;
  final GlobalKey<NavigatorState> lockNavigatorKey;
  final ValueListenable<bool> launchCompleted;
  final AuthSessionRepository? Function() sessions;
  final String? Function() email;
  final Future<void> Function()? Function() onSignOut;
  final Widget child;

  @override
  State<_AppSecurityOverlay> createState() => _AppSecurityOverlayState();
}

class _AppSecurityOverlayState extends State<_AppSecurityOverlay> {
  bool _wasLocked = false;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.controller, widget.launchCompleted]),
      builder: (context, child) {
        final locked = widget.controller.isLocked;
        final canAutoTriggerBiometrics = widget.launchCompleted.value;
        if (locked && !_wasLocked) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) FocusManager.instance.primaryFocus?.unfocus();
          });
        }
        _wasLocked = locked;

        return Stack(
          fit: StackFit.expand,
          children: [
            Visibility(
              visible: !locked,
              maintainState: true,
              child: ExcludeFocus(
                excluding: locked,
                child: ExcludeSemantics(
                  excluding: locked,
                  child: IgnorePointer(ignoring: locked, child: child),
                ),
              ),
            ),
            if (locked)
              Positioned.fill(
                child: FocusScope(
                  autofocus: true,
                  child: HeroControllerScope.none(
                    child: Navigator(
                      key: widget.lockNavigatorKey,
                      onGenerateRoute: (_) => MaterialPageRoute<void>(
                        builder: (_) => _LockScreenHost(
                          key: ValueKey(
                            'lock:${widget.controller.scope}:${widget.controller.uid}',
                          ),
                          controller: widget.controller,
                          launchCompleted: widget.launchCompleted,
                          sessions: widget.sessions(),
                          email: widget.email(),
                          onSignOut: widget.onSignOut(),
                          initialAutoTrigger: canAutoTriggerBiometrics,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
      child: widget.child,
    );
  }
}

class _LockScreenHost extends StatelessWidget {
  const _LockScreenHost({
    super.key,
    required this.controller,
    required this.launchCompleted,
    required this.initialAutoTrigger,
    this.sessions,
    this.email,
    this.onSignOut,
  });

  final AppSecurityController controller;
  final ValueListenable<bool> launchCompleted;
  final bool initialAutoTrigger;
  final AuthSessionRepository? sessions;
  final String? email;
  final Future<void> Function()? onSignOut;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: launchCompleted,
      builder: (context, completed, _) => TrackXLockScreen(
        controller: controller,
        sessions: sessions,
        email: email,
        onSignOut: onSignOut,
        autoTriggerBiometrics: initialAutoTrigger || completed,
      ),
    );
  }
}
