import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'app/app_dependencies.dart';
import 'app/app_environment.dart';
import 'app/firebase_build_options.dart';
import 'app/trackx_app.dart';
import 'core/app_reliability.dart';
import 'core/e2ee/e2ee_cloud_recovery_android.dart';
import 'core/e2ee/e2ee_key_storage_android.dart';
import 'core/e2ee/e2ee_session.dart';
import 'data/app_recovery_store.dart';
import 'data/e2ee_migration.dart';
import 'data/firebase_account_deletion_repository.dart';
import 'data/firebase_account_setup_repository.dart';
import 'data/firebase_auth_session_repository.dart';
import 'data/firebase_category_repository.dart';
import 'data/firebase_cloud.dart';
import 'data/firebase_debt_repository.dart';
import 'data/firebase_e2ee_repository.dart';
import 'data/firebase_emulator.dart';
import 'data/firebase_ledger_repository.dart';
import 'data/firebase_reminder_repository.dart';
import 'data/mock_faults.dart';
import 'data/mock_workspace.dart';
import 'data/recoverable_ledger.dart';
import 'features/onboarding/auth_session.dart';
import 'features/security/app_security.dart';
import 'features/settings/app_updates.dart';
import 'features/tutorial/tutorial_storage.dart';
import 'features/wallets/default_wallet_preference.dart';

@pragma('vm:entry-point')
Future<void> trackxNotificationUpdate() async {
  WidgetsFlutterBinding.ensureInitialized();
  const worker = MethodChannel('trackx/background-update');
  if (kTrackXPlayDistribution) {
    await worker.invokeMethod<void>('finish', const <String, Object?>{});
    return;
  }
  final updates = AppUpdates();
  try {
    await updates.check();
    final release = updates.failure == null ? updates.release : null;
    await worker.invokeMethod<void>('finish', {
      if (updates.retryAt case final retry?)
        'retryAt': retry.millisecondsSinceEpoch,
      if (release != null) ...{
        'version': release.version,
        'build': release.build,
        'bytes': release.bytes,
      },
    });
  } finally {
    updates.dispose();
  }
}

void main() {
  runTrackXGuarded(() {
    TrackXDiagnostics.instance.breadcrumb('app.main');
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
    runApp(
      TrackXApp(
        initialize: _initialize,
        waitForLaunchHandoff: _waitForLaunchHandoff,
        recoveryStore: const AndroidRecoveryStore(),
        securityRepository: const AndroidAppSecurityRepository(),
        tutorialStorage: const AndroidTutorialStorage(),
        defaultWalletStorage: const AndroidDefaultWalletStorage(),
      ),
    );
  });
}

Future<void> _waitForLaunchHandoff() async {
  await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  try {
    await const MethodChannel('trackx/launch')
        .invokeMethod<void>('awaitSplashExit')
        .timeout(const Duration(milliseconds: 500));
  } on TimeoutException {
    // Android only reports an exit when it displayed a system splash.
  } on PlatformException {
    // Flutter can finish startup if the native handoff is unavailable.
  } on MissingPluginException {
    // Hosts without the Android channel can use the first rasterized frame.
  }
}

Future<AppDependencies> _initialize() async {
  TrackXDiagnostics.instance.breadcrumb('app.initialize');
  final environment = AppEnvironment.fromBuild(
    value: const String.fromEnvironment(
      'TRACKX_ENV',
      defaultValue: kDebugMode ? AppEnvironment.defaultDebugEnvironment : '',
    ),
    isDebug: kDebugMode,
    isRelease: kReleaseMode,
    stream: const String.fromEnvironment('TRACKX_STREAM'),
  );
  if (kTrackXTestingStream &&
      kDebugMode &&
      environment == AppEnvironment.mock) {
    final MockWorkspace workspace;
    try {
      workspace = await MockWorkspace.open(const AndroidMockStorage());
    } on MissingPluginException {
      throw const BuildConfigurationFailure(
        'Mock mode requires a debug TrackX Testing build (com.srishanth.trackx.testing).',
      );
    } on PlatformException {
      throw const OnboardingFailure(
        'TrackX couldn’t read the local mock workspace. Try again.',
      );
    } on FormatException {
      throw const OnboardingFailure(
        'The saved mock workspace could not be read. See the mock reset instructions.',
      );
    }
    final faults = MockFaultController();
    return AppDependencies.forEnvironment(
      environment,
      onboarding: (
        sessions: FaultInjectingAuthRepository(workspace, faults),
        accounts: FaultInjectingAccountSetupRepository(workspace, faults),
      ),
      ledgerFor: (uid) =>
          FaultInjectingLedgerRepository(workspace.ledgerFor(uid), faults),
      walletManagerFor: (uid) =>
          FaultInjectingWalletManager(workspace.walletManagerFor(uid), faults),
      remindersFor: workspace.remindersFor,
      categoriesFor: workspace.categoriesFor,
      debtsFor: workspace.debtsFor,
      exportFor: workspace.exportFor,
      accountDeletionFor: workspace.accountDeletionFor,
      resetMockPassword: workspace.resetMockPassword,
      mockFaults: faults,
      seedSampleData: workspace.seedSampleEntriesForCurrent,
      resetMockWorkspace: workspace.resetWorkspace,
    );
  }
  final firebase = kDebugMode && environment == AppEnvironment.emulator
      ? await configureFirebaseEmulator()
      : await configureFirebaseCloud(FirebaseBuildOptions.cloud(environment));
  final e2eeSession = E2eeSessionController(
    storage: const AndroidDeviceKeyStorage(),
    cloudRecovery: const AndroidBlockStoreRecoveryStore(),
  );
  final accountSetup = FirebaseAccountSetupRepository(
    firebase.firestore,
    e2ee: e2eeSession,
  );
  return AppDependencies.forEnvironment(
    environment,
    onboarding: (
      sessions: FirebaseAuthSessionRepository(firebase.auth),
      accounts: accountSetup,
    ),
    ledgerFor: (uid) => RecoverableLedger(
      FirebaseLedgerRepository(firebase.firestore, uid, e2ee: e2eeSession),
      AndroidPendingLedgerStore(firebase.firestore.app.options.projectId, uid),
    ),
    walletManagerFor: (uid) =>
        FirebaseLedgerRepository(firebase.firestore, uid, e2ee: e2eeSession),
    remindersFor: (uid) =>
        FirebaseReminderRepository(firebase.firestore, uid, e2ee: e2eeSession),
    categoriesFor: (uid) =>
        FirebaseCategoryRepository(firebase.firestore, uid, e2ee: e2eeSession),
    debtsFor: (uid) =>
        FirebaseDebtRepository(firebase.firestore, uid, e2ee: e2eeSession),
    exportFor: (uid) =>
        FirebaseLedgerRepository(
          firebase.firestore,
          uid,
          e2ee: e2eeSession,
        ).exportFor(
          () => firebase.auth.currentUser?.uid == uid,
          environment: environment.name,
          reminders: FirebaseReminderRepository(
            firebase.firestore,
            uid,
            e2ee: e2eeSession,
          ),
          categories: FirebaseCategoryRepository(
            firebase.firestore,
            uid,
            e2ee: e2eeSession,
          ),
        ),
    accountDeletionFor: (uid) =>
        FirebaseAccountDeletionRepository(firebase.firestore, uid),
    e2ee: e2eeSession,
    e2eeFor: (uid) => FirebaseE2eeRepository(
      firebase.firestore,
      uid,
      scope: environment.name,
      session: e2eeSession,
    ),
    e2eeMigrationFor: (uid) => E2eeMigrationCoordinator(
      firebase.firestore,
      uid,
      scope: environment.name,
      session: e2eeSession,
    ),
    initializeEncryptedAccount: accountSetup.initializeEncrypted,
    firebaseProjectId: firebase.firestore.app.options.projectId,
  );
}
