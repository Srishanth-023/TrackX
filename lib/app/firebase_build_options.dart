import 'package:firebase_core/firebase_core.dart';

import 'app_environment.dart';

class FirebaseBuildOptions {
  const FirebaseBuildOptions({
    required this.projectId,
    required this.appId,
    required this.apiKey,
    required this.senderId,
  });

  final String projectId;
  final String appId;
  final String apiKey;
  final String senderId;

  static FirebaseOptions cloud(AppEnvironment environment) {
    const staging = FirebaseBuildOptions(
      projectId: String.fromEnvironment('TRACKX_STAGING_PROJECT_ID'),
      appId: String.fromEnvironment('TRACKX_STAGING_APP_ID'),
      apiKey: String.fromEnvironment('TRACKX_STAGING_API_KEY'),
      senderId: String.fromEnvironment('TRACKX_STAGING_SENDER_ID'),
    );
    const production = FirebaseBuildOptions(
      projectId: String.fromEnvironment('TRACKX_PRODUCTION_PROJECT_ID'),
      appId: String.fromEnvironment('TRACKX_PRODUCTION_APP_ID'),
      apiKey: String.fromEnvironment('TRACKX_PRODUCTION_API_KEY'),
      senderId: String.fromEnvironment('TRACKX_PRODUCTION_SENDER_ID'),
    );
    return switch (environment) {
      AppEnvironment.staging => staging.options(
        environment: environment,
        otherProjectId: production.projectId,
      ),
      AppEnvironment.production => production.options(
        environment: environment,
        otherProjectId: staging.projectId,
      ),
      _ => throw StateError('Cloud options require a cloud environment.'),
    };
  }

  FirebaseOptions options({
    required AppEnvironment environment,
    required String otherProjectId,
  }) {
    if (environment == AppEnvironment.staging && projectId == 'trackx-23') {
      throw const BuildConfigurationFailure(
        'TrackX Testing cannot use the live Firebase project trackx-23.',
      );
    }
    if (!RegExp(r'^[a-z][a-z0-9-]{4,28}[a-z0-9]$').hasMatch(projectId) ||
        projectId.startsWith('demo-') ||
        projectId == otherProjectId ||
        !RegExp(r'^[0-9]+$').hasMatch(senderId) ||
        !RegExp('^1:$senderId:android:[0-9a-f]+\$').hasMatch(appId) ||
        apiKey.trim().isEmpty) {
      throw const BuildConfigurationFailure(
        'TrackX requires valid, separate Android Firebase configurations.',
      );
    }
    return FirebaseOptions(
      apiKey: apiKey,
      appId: appId,
      messagingSenderId: senderId,
      projectId: projectId,
    );
  }
}
