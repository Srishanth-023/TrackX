import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/recoverable_ledger.dart';
import '../features/ledger/ledger.dart';
import '../features/onboarding/auth_session.dart';
import '../features/onboarding/launch_intro.dart';
import '../features/onboarding/session_gate.dart';
import '../features/onboarding/startup_progress.dart';
import '../features/settings/settings_page.dart';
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
  });

  final Future<AppDependencies> Function() initialize;
  final Future<void> Function()? waitForLaunchHandoff;

  @override
  State<TrackXApp> createState() => _TrackXAppState();
}

class _TrackXAppState extends State<TrackXApp> {
  late Future<AppDependencies> _dependencies = widget.initialize();
  static const _appearanceChannel = MethodChannel('trackx/appearance');
  static final _lightTheme = trackxTheme(Brightness.light);
  static final _darkTheme = trackxTheme(Brightness.dark);
  final _appearance = ValueNotifier(ThemeMode.light);
  bool _appearanceChanged = false;

  @override
  void initState() {
    super.initState();
    _restoreAppearance();
  }

  @override
  void dispose() {
    _appearance.dispose();
    super.dispose();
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

  void _openDeviceSettings(BuildContext context, AppEnvironment? environment) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: AppBar(),
          body: SafeArea(
            child: ValueListenableBuilder(
              valueListenable: _appearance,
              builder: (context, mode, child) => SettingsPage(
                active: true,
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
        scaffoldMessengerKey: _messenger,
        builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
          value: trackxSystemBars(Theme.of(context)),
          child: TrackXLaunch(
            waitForHandoff: widget.waitForLaunchHandoff,
            child: child!,
          ),
        ),
        home: FutureBuilder<AppDependencies>(
          future: _dependencies,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const StartupProgress(message: 'Starting TrackX');
            }
            final dependencies = snapshot.data;
            if (dependencies != null) {
              final onboarding = dependencies.onboarding;
              if (onboarding != null) {
                return SessionGate(
                  repository: onboarding.sessions,
                  accounts: onboarding.accounts,
                  onDeviceSettings: () =>
                      _openDeviceSettings(context, dependencies.environment),
                  resetMockPassword: dependencies.resetMockPassword,
                  signInHelp: switch (dependencies.environment) {
                    AppEnvironment.mock => 'Mock workspace · local only. Use a disposable @example.test account and password.',
                    AppEnvironment.emulator =>
                      const bool.fromEnvironment('TRACKX_EMULATOR_USB')
                          ? 'Local Firebase test build. Connect by USB and enable ADB reverse for Auth and Firestore.'
                          : 'Local Firebase test build for an Android emulator. Start Auth and Firestore before signing in.',
                    _ => null,
                  },
                  home: (session, home) => _LedgerRecoveryGate(
                    key: ValueKey(session.uid),
                    ledger: dependencies.ledgerFor?.call(session.uid!),
                    onDeviceSettings: () =>
                        _openDeviceSettings(context, dependencies.environment),
                    builder: (ledger, pending) => AppShell(
                      dependencies: AppDependencies(
                        home: home,
                        hasSampleData: false,
                        environment: dependencies.environment,
                      ),
                      signOut: onboarding.sessions.signOut,
                      readProfile: () =>
                          onboarding.accounts.readProfile(session.uid!),
                      saveProfile: (previous, draft) => onboarding.accounts
                          .updateProfile(session.uid!, previous, draft),
                      email: session.email,
                      resetPassword:
                          session.email == null ||
                              dependencies.environment == AppEnvironment.mock
                          ? null
                          : () => onboarding.sessions.sendPasswordReset(
                              session.email!,
                            ),
                      ledger: ledger,
                      initialPending: pending,
                      appearance: appearance,
                      onAppearance: _setAppearance,
                    ),
                  ),
                );
              }
              return AppShell(
                dependencies: dependencies,
                appearance: appearance,
                onAppearance: _setAppearance,
              );
            }
            final error = snapshot.error;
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
                    TextButton(
                      onPressed: () => _openDeviceSettings(context, null),
                      child: const Text('Device settings'),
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

class _LedgerRecoveryGate extends StatefulWidget {
  const _LedgerRecoveryGate({
    super.key,
    required this.ledger,
    required this.builder,
    required this.onDeviceSettings,
  });

  final LedgerRepository? ledger;
  final Widget Function(LedgerRepository?, LedgerIntent?) builder;
  final VoidCallback onDeviceSettings;

  @override
  State<_LedgerRecoveryGate> createState() => _LedgerRecoveryGateState();
}

class _LedgerRecoveryGateState extends State<_LedgerRecoveryGate> {
  late final _ledger = widget.ledger;
  late Future<LedgerIntent?>? _pending = _load();

  Future<LedgerIntent?>? _load() {
    final ledger = _ledger;
    return ledger is RecoverableLedger ? ledger.loadPending() : null;
  }

  @override
  Widget build(BuildContext context) {
    if (_pending == null) return widget.builder(_ledger, null);
    return FutureBuilder<LedgerIntent?>(
      future: _pending,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const StartupProgress(message: 'Checking transaction status');
        }
        if (!snapshot.hasError) return widget.builder(_ledger, snapshot.data);
        return Scaffold(
          appBar: AppBar(title: const Text('TrackX')),
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Text(
                  'TrackX couldn’t check for an unconfirmed transaction.',
                ),
                TextButton(
                  onPressed: () {
                    final retry = _load();
                    setState(() {
                      _pending = retry;
                    });
                  },
                  child: const Text('Try again'),
                ),
                TextButton(
                  onPressed: widget.onDeviceSettings,
                  child: const Text('Device settings'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
