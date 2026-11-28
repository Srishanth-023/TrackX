import 'package:flutter/material.dart';

import '../data/recoverable_ledger.dart';
import '../features/ledger/ledger.dart';
import '../features/onboarding/session_gate.dart';
import '../features/onboarding/startup_progress.dart';
import 'app_dependencies.dart';
import 'app_shell.dart';
import 'trackx_theme.dart';

class TrackXApp extends StatefulWidget {
  const TrackXApp({super.key, required this.initialize});

  final Future<AppDependencies> Function() initialize;

  @override
  State<TrackXApp> createState() => _TrackXAppState();
}

class _TrackXAppState extends State<TrackXApp> {
  late Future<AppDependencies> _dependencies = widget.initialize();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TrackX',
      theme: trackxTheme(Brightness.light),
      darkTheme: trackxTheme(Brightness.dark),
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
                  ),
                ),
              );
            }
            return AppShell(dependencies: dependencies);
          }
          return Scaffold(
            appBar: AppBar(title: const Text('TrackX')),
            body: SafeArea(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const Text(
                    'TrackX couldn’t start. Check the app configuration and try again.',
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: FilledButton.tonal(
                      onPressed: () {
                        final dependencies = widget.initialize();
                        setState(() {
                          _dependencies = dependencies;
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
                  onPressed: () => setState(() => _pending = _load()),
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
