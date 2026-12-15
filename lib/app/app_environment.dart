import 'package:flutter/foundation.dart';

/// Release streams keep Testing and Production strictly separated while sharing
/// one validated codebase.
enum AppReleaseStream { testing, production }

/// Compile-time flag that drops testing-only tools (mock workspace, synthetic
/// data generator, fault injection, and dev diagnostics) from Production builds.
const bool kTrackXTestingStream =
    String.fromEnvironment('TRACKX_STREAM') != 'production' &&
    String.fromEnvironment('TRACKX_ENV') != 'production' &&
    (kDebugMode ||
        String.fromEnvironment('TRACKX_ENV') == 'staging' ||
        String.fromEnvironment('TRACKX_STREAM') == 'testing');

/// Compile-time distribution flag. Play Store builds set `TRACKX_DISTRIBUTION=play`
/// to disable off-Play APK update checking and GitHub release downloads.
const bool kTrackXPlayDistribution =
    String.fromEnvironment('TRACKX_DISTRIBUTION') == 'play';

enum AppEnvironment {
  mock,
  emulator,
  staging,
  production;

  AppReleaseStream get releaseStream => this == production
      ? AppReleaseStream.production
      : AppReleaseStream.testing;

  bool get isTestingStream => this != production;

  /// Debug runs without an explicit `TRACKX_ENV` launch the interactive local
  /// mock Testing workspace so plain `flutter run` stays offline and isolated.
  static const String defaultDebugEnvironment = 'mock';

  static AppEnvironment fromBuild({
    required String value,
    required bool isDebug,
    bool isRelease = false,
    String stream = '',
  }) {
    final environment = switch (value) {
      'mock' || 'preview' => AppEnvironment.mock,
      'emulator' => AppEnvironment.emulator,
      'staging' => AppEnvironment.staging,
      'production' => AppEnvironment.production,
      _ => throw const BuildConfigurationFailure(
        'This build is missing a valid TrackX environment.',
      ),
    };
    if (stream.isNotEmpty && stream != 'testing' && stream != 'production') {
      throw const BuildConfigurationFailure(
        'This build specifies an invalid TrackX release stream.',
      );
    }
    if (stream == 'production' && environment != production) {
      throw const BuildConfigurationFailure(
        'Production stream builds must use the production environment.',
      );
    }
    if (stream == 'testing' && environment == production) {
      throw const BuildConfigurationFailure(
        'Testing stream builds cannot target production.',
      );
    }
    final local = environment == mock || environment == emulator;
    if (isDebug != local || (environment == production && !isRelease)) {
      throw const BuildConfigurationFailure(
        'This build cannot use the selected TrackX environment.',
      );
    }
    return environment;
  }
}

class BuildConfigurationFailure implements Exception {
  const BuildConfigurationFailure(this.message);

  final String message;
}
