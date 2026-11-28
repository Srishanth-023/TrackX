import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/recoverable_ledger.dart';
import '../features/ledger/ledger.dart';
import '../features/onboarding/session_gate.dart';
import '../features/onboarding/startup_progress.dart';
import 'app_dependencies.dart';
import 'app_shell.dart';
import 'finance_widgets.dart';
import 'trackx_theme.dart';

class TrackXApp extends StatefulWidget {
  const TrackXApp({super.key, required this.initialize});

  final Future<AppDependencies> Function() initialize;

  @override
  State<TrackXApp> createState() => _TrackXAppState();
}

class _TrackXAppState extends State<TrackXApp> {
  late Future<AppDependencies> _dependencies = widget.initialize();
  static const _appearanceChannel = MethodChannel('trackx/appearance');
  static final _lightTheme = trackxTheme(Brightness.light);
  static final _darkTheme = trackxTheme(Brightness.dark);
  ThemeMode _appearance = ThemeMode.light;
  bool _appearanceChanged = false;

  @override
  void initState() {
    super.initState();
    _restoreAppearance();
  }

  Future<void> _restoreAppearance() async {
    try {
      final name = await _appearanceChannel.invokeMethod<String>('read');
      final saved = ThemeMode.values
          .where((mode) => mode.name == name)
          .firstOrNull;
      if (mounted && !_appearanceChanged && saved != null) {
        setState(() => _appearance = saved);
      }
    } on PlatformException {
      // Light remains usable if the device cannot read its preference.
    } on MissingPluginException {
      // Device preferences are unavailable in the host widget runner.
    }
  }

  Future<void> _setAppearance(ThemeMode mode) async {
    _appearanceChanged = true;
    setState(() => _appearance = mode);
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

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TrackX',
      debugShowCheckedModeBanner: false,
      theme: _lightTheme,
      darkTheme: _darkTheme,
      themeMode: _appearance,
      scaffoldMessengerKey: _messenger,
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: trackxSystemBars(Theme.of(context)),
        child: child!,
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
                home: (uid, home) => _LedgerRecoveryGate(
                  key: ValueKey(uid),
                  ledger: dependencies.ledgerFor?.call(uid),
                  builder: (ledger, pending) => AppShell(
                    dependencies: AppDependencies(
                      home: home,
                      hasSampleData: false,
                    ),
                    signOut: onboarding.sessions.signOut,
                    readProfile: () => onboarding.accounts.readProfile(uid),
                    ledger: ledger,
                    initialPending: pending,
                    appearance: _appearance,
                    onAppearance: _setAppearance,
                  ),
                ),
              );
            }
            return AppShell(
              dependencies: dependencies,
              appearance: _appearance,
              onAppearance: _setAppearance,
            );
          }
          return Scaffold(
            appBar: AppBar(title: const Text('TrackX')),
            body: SafeArea(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  FinanceState(
                    icon: Icons.cloud_off_outlined,
                    title: 'TrackX couldn’t start.',
                    detail: 'Check the app configuration and try again.',
                    action: FilledButton.tonal(
                      onPressed: () {
                        final retry = widget.initialize();
                        setState(() {
                          _dependencies = retry;
                        });
                      },
                      child: const Text('Try again'),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _LedgerRecoveryGate extends StatefulWidget {
  const _LedgerRecoveryGate({
    super.key,
    required this.ledger,
    required this.builder,
  });

  final LedgerRepository? ledger;
  final Widget Function(LedgerRepository?, LedgerIntent?) builder;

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
              ],
            ),
          ),
        );
      },
    );
  }
}
