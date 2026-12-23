import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'app/app_dependencies.dart';
import 'app/app_environment.dart';
import 'app/firebase_build_options.dart';
import 'app/trackx_app.dart';
import 'app/trackx_assets.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'core/app_reliability.dart';
import 'data/app_recovery_store.dart';
import 'data/firebase_account_deletion_repository.dart';
import 'data/firebase_account_setup_repository.dart';
import 'data/firebase_auth_session_repository.dart';
import 'data/firebase_cloud.dart';
import 'data/firebase_debt_repository.dart';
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

void main() => startTrackX();

void startTrackX({
  bool packageHost = false,
  Widget? storeUpdates,
  Future<({FirebaseAuth auth, FirebaseFirestore firestore})> Function(
    AppEnvironment environment,
  )?
  initializeCloud,
}) {
  TrackXAssets.packageHost = packageHost;
  runTrackXGuarded(() {
    TrackXDiagnostics.instance.breadcrumb('app.main');
    LicenseRegistry.addLicense(() async* {
      for (final font in const {
        'Inter': 'Inter',
        'Noto Sans Devanagari': 'NotoSansDevanagari',
        'Noto Sans Tamil': 'NotoSansTamil',
      }.entries) {
        yield LicenseEntryWithLineBreaks(
          [font.key],
          await rootBundle.loadString(
            TrackXAssets.key('assets/fonts/${font.value}-OFL.txt'),
          ),
        );
      }
    });
    runApp(
      TrackXApp(
        storeUpdates: storeUpdates,
        initialize: () => _initialize(initializeCloud),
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

Future<AppDependencies> _initialize(
  Future<({FirebaseAuth auth, FirebaseFirestore firestore})> Function(
    AppEnvironment environment,
  )?
  initializeCloud,
) async {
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
      debtsFor: workspace.debtsFor,
      exportFor: workspace.exportFor,
      accountDeletion: workspace,
      resetMockPassword: workspace.resetMockPassword,
      mockFaults: faults,
      seedSampleData: workspace.seedSampleEntriesForCurrent,
      resetMockWorkspace: workspace.resetWorkspace,
    );
  }
  final firebase = initializeCloud != null
      ? await initializeCloud(environment)
      : kDebugMode && environment == AppEnvironment.emulator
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
    walletManagerFor: (uid) =>
        FirebaseLedgerRepository(firebase.firestore, uid),
    remindersFor: (uid) => FirebaseReminderRepository(firebase.firestore, uid),
    debtsFor: (uid) => FirebaseDebtRepository(firebase.firestore, uid),
    exportFor: (uid) =>
        FirebaseLedgerRepository(firebase.firestore, uid).exportFor(
          () => firebase.auth.currentUser?.uid == uid,
          environment: environment.name,
          reminders: FirebaseReminderRepository(firebase.firestore, uid),
        ),
    accountDeletion: FirebaseAccountDeletionRepository(firebase.firestore),
  );
}
