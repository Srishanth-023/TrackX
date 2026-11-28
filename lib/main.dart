import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'app/app_dependencies.dart';
import 'app/app_environment.dart';
import 'app/firebase_build_options.dart';
import 'app/trackx_app.dart';
import 'data/firebase_account_setup_repository.dart';
import 'data/firebase_auth_session_repository.dart';
import 'data/firebase_cloud.dart';
import 'data/firebase_emulator.dart';
import 'data/firebase_ledger_repository.dart';
import 'data/recoverable_ledger.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    for (final font in const {
      'Inter': 'Inter',
      'Noto Sans Devanagari': 'NotoSansDevanagari',
      'Noto Sans Tamil': 'NotoSansTamil',
    }.entries) {
      yield LicenseEntryWithLineBreaks([
        font.key,
      ], await rootBundle.loadString('assets/fonts/${font.value}-OFL.txt'));
    }
  });
  runApp(TrackXApp(initialize: _initialize));
}

Future<AppDependencies> _initialize() async {
  final environment = AppEnvironment.fromBuild(
    value: const String.fromEnvironment(
      'TRACKX_ENV',
      defaultValue: kDebugMode ? 'emulator' : '',
    ),
    isDebug: kDebugMode,
    isRelease: kReleaseMode,
  );
  if (environment == AppEnvironment.preview) {
    return AppDependencies.forEnvironment(environment);
  }
  final firebase = kDebugMode && environment == AppEnvironment.emulator
      ? await configureFirebaseEmulator()
      : await configureFirebaseCloud(FirebaseBuildOptions.cloud(environment));
  return AppDependencies.forEnvironment(
    environment,
    onboarding: (
      sessions: FirebaseAuthSessionRepository(firebase.auth),
      accounts: FirebaseAccountSetupRepository(firebase.firestore),
    ),
    ledgerFor: (uid) => RecoverableLedger(
      FirebaseLedgerRepository(firebase.firestore, uid),
      AndroidPendingLedgerStore(firebase.firestore.app.options.projectId, uid),
    ),
  );
}
