import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:trackx/app/app_environment.dart';
import 'package:trackx/core/app_reliability.dart';

enum IosDistribution {
  official('official'),
  personal('personal');

  const IosDistribution(this.rawName);
  final String rawName;

  static IosDistribution fromName(String raw) {
    final normalized = raw.trim().toLowerCase();
    for (final value in IosDistribution.values) {
      if (value.rawName == normalized) return value;
    }
    throw const BuildConfigurationFailure(
      'Invalid iOS distribution configuration.',
    );
  }
}

enum IosAppCheckStatus {
  uninitialized,
  active,
  unavailableUnderPersonalSigning,
}

IosAppCheckStatus _lastIosAppCheckStatus = IosAppCheckStatus.uninitialized;
IosAppCheckStatus get lastIosAppCheckStatus => _lastIosAppCheckStatus;

@visibleForTesting
void resetIosAppCheckStatusForTesting() {
  _lastIosAppCheckStatus = IosAppCheckStatus.uninitialized;
}

class IosCloudConfig {
  const IosCloudConfig({
    required this.project,
    required this.appId,
    required this.apiKey,
    required this.sender,
    required this.bundle,
  });

  final String project;
  final String appId;
  final String apiKey;
  final String sender;
  final String bundle;

  static final RegExp _personalBundlePattern = RegExp(
    r'^com\.srishanth\.trackx(\.[A-Za-z0-9-]+)?$',
  );

  static bool isAllowedBundle({
    required AppEnvironment environment,
    required IosDistribution distribution,
    required String configuredBundle,
    required String installedBundle,
  }) {
    if (configuredBundle.isEmpty || installedBundle.isEmpty) {
      return false;
    }
    if (distribution == IosDistribution.personal) {
      if (environment != AppEnvironment.production) {
        return false;
      }
      if (configuredBundle != 'com.srishanth.trackx') {
        return false;
      }
      if (installedBundle == 'com.srishanth.trackx.testing') {
        return false;
      }
      return _personalBundlePattern.hasMatch(installedBundle);
    }
    return installedBundle == configuredBundle;
  }

  FirebaseOptions options(
    AppEnvironment environment,
    String installedBundle, {
    IosDistribution distribution = IosDistribution.official,
  }) {
    final prod = environment == AppEnvironment.production;
    if ((!prod && environment != AppEnvironment.staging) ||
        (distribution == IosDistribution.personal && !prod) ||
        (prod ? project != 'trackx-23' : project == 'trackx-23') ||
        !RegExp(r'^[a-z][a-z0-9-]{4,28}[a-z0-9]$').hasMatch(project) ||
        project.startsWith('demo-') ||
        !RegExp(r'^[0-9]+$').hasMatch(sender) ||
        !RegExp('^1:$sender:ios:[0-9a-f]+\$').hasMatch(appId) ||
        apiKey.trim().isEmpty ||
        !isAllowedBundle(
          environment: environment,
          distribution: distribution,
          configuredBundle: bundle,
          installedBundle: installedBundle,
        )) {
      throw const BuildConfigurationFailure(
        'Invalid iOS Firebase configuration.',
      );
    }
    return FirebaseOptions(
      apiKey: apiKey,
      appId: appId,
      messagingSenderId: sender,
      projectId: project,
      iosBundleId: bundle,
    );
  }
}

@visibleForTesting
Future<IosAppCheckStatus> activateIosAppCheck({
  required IosDistribution distribution,
  required Future<void> Function() activate,
}) async {
  try {
    await activate();
    _lastIosAppCheckStatus = IosAppCheckStatus.active;
    TrackXDiagnostics.instance.breadcrumb('ios_app_check:active');
    return _lastIosAppCheckStatus;
  } on TimeoutException {
    if (distribution != IosDistribution.personal) rethrow;
  } on FirebaseException {
    if (distribution != IosDistribution.personal) rethrow;
  } on PlatformException {
    if (distribution != IosDistribution.personal) rethrow;
  }
  _lastIosAppCheckStatus = IosAppCheckStatus.unavailableUnderPersonalSigning;
  TrackXDiagnostics.instance.breadcrumb(
    'ios_app_check:unavailable_personal_signing',
  );
  return _lastIosAppCheckStatus;
}

Future<({FirebaseAuth auth, FirebaseFirestore firestore})>
initializeIosFirebase(AppEnvironment environment) async {
  if (defaultTargetPlatform != TargetPlatform.iOS) {
    throw const BuildConfigurationFailure('This host requires iOS.');
  }
  final distribution = IosDistribution.fromName(
    const String.fromEnvironment(
      'TRACKX_IOS_DISTRIBUTION',
      defaultValue: 'official',
    ),
  );
  if (distribution == IosDistribution.personal &&
      environment != AppEnvironment.production) {
    throw const BuildConfigurationFailure(
      'Personal iOS distribution requires the production environment.',
    );
  }
  final package = await const MethodChannel(
    'trackx/package',
  ).invokeMapMethod<String, String>('version');
  final bundle = package?['bundleId'] ?? '';
  final stream = package?['stream'];
  if (environment.isTestingStream
      ? stream != 'testing'
      : stream != 'production') {
    throw const BuildConfigurationFailure(
      'The native iOS release stream does not match.',
    );
  }
  if (environment == AppEnvironment.emulator && kDebugMode) {
    final app = Firebase.apps.isEmpty
        ? await Firebase.initializeApp(
            name: defaultFirebaseAppName,
            demoProjectId: 'demo-trackx',
          )
        : Firebase.app();
    if (app.options.projectId != 'demo-trackx') {
      throw const BuildConfigurationFailure(
        'Incorrect local emulator project.',
      );
    }
    const host = String.fromEnvironment(
      'TRACKX_IOS_EMULATOR_HOST',
      defaultValue: '127.0.0.1',
    );
    final auth = FirebaseAuth.instanceFor(app: app);
    await auth.useAuthEmulator(host, 9099, automaticHostMapping: false);
    final db = FirebaseFirestore.instanceFor(app: app);
    db.settings = const Settings(persistenceEnabled: false);
    db.useFirestoreEmulator(host, 8180, automaticHostMapping: false);
    return (auth: auth, firestore: db);
  }
  const production = IosCloudConfig(
    project: String.fromEnvironment('TRACKX_PRODUCTION_PROJECT_ID'),
    appId: String.fromEnvironment('TRACKX_PRODUCTION_APP_ID'),
    apiKey: String.fromEnvironment('TRACKX_PRODUCTION_API_KEY'),
    sender: String.fromEnvironment('TRACKX_PRODUCTION_SENDER_ID'),
    bundle: String.fromEnvironment('TRACKX_PRODUCTION_IOS_BUNDLE_ID'),
  );
  const staging = IosCloudConfig(
    project: String.fromEnvironment('TRACKX_STAGING_PROJECT_ID'),
    appId: String.fromEnvironment('TRACKX_STAGING_APP_ID'),
    apiKey: String.fromEnvironment('TRACKX_STAGING_API_KEY'),
    sender: String.fromEnvironment('TRACKX_STAGING_SENDER_ID'),
    bundle: String.fromEnvironment('TRACKX_STAGING_IOS_BUNDLE_ID'),
  );
  final selected = environment == AppEnvironment.production
      ? production
      : staging;
  final options = selected.options(
    environment,
    bundle,
    distribution: distribution,
  );
  final app = Firebase.apps.isEmpty
      ? await Firebase.initializeApp(
          options: options,
        ).timeout(const Duration(seconds: 15))
      : Firebase.app();
  if (app.options.appId != options.appId ||
      app.options.projectId != options.projectId) {
    throw const BuildConfigurationFailure(
      'Incorrect native Firebase application.',
    );
  }
  await activateIosAppCheck(
    distribution: distribution,
    activate: () => FirebaseAppCheck.instanceFor(app: app)
        .activate(
          providerApple: const AppleAppAttestWithDeviceCheckFallbackProvider(),
        )
        .timeout(const Duration(seconds: 15)),
  );
  final db = FirebaseFirestore.instanceFor(app: app);
  db.settings = const Settings(persistenceEnabled: false);
  return (auth: FirebaseAuth.instanceFor(app: app), firestore: db);
}
