import 'package:flutter/material.dart';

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
                home: (uid, home) => AppShell(
                  key: ValueKey(uid),
                  dependencies: AppDependencies(
                    home: home,
                    hasSampleData: false,
                  ),
                  signOut: onboarding.sessions.signOut,
                  readProfile: () => onboarding.accounts.readProfile(uid),
                  ledger: dependencies.ledgerFor?.call(uid),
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
