import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'app/app_dependencies.dart';
import 'app/app_environment.dart';
import 'app/trackx_app.dart';
import 'data/firebase_account_setup_repository.dart';
import 'data/firebase_auth_session_repository.dart';
import 'data/firebase_emulator.dart';
import 'data/firebase_ledger_repository.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(TrackXApp(initialize: _initialize));
}

Future<AppDependencies> _initialize() async {
  final environment = AppEnvironment.fromBuild(
    value: const String.fromEnvironment('TRACKX_ENV', defaultValue: 'preview'),
    isDebug: kDebugMode,
  );
  if (environment == AppEnvironment.emulator) {
    final firebase = await configureFirebaseEmulator();
    return AppDependencies.local(
      environment,
      onboarding: (
        sessions: FirebaseAuthSessionRepository(firebase.auth),
        accounts: FirebaseAccountSetupRepository(firebase.firestore),
      ),
      ledgerFor: (uid) => FirebaseLedgerRepository(firebase.firestore, uid),
    );
  }
  return AppDependencies.local(environment);
}
