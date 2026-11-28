enum AppEnvironment {
  preview,
  emulator,
  staging,
  production;

  static AppEnvironment fromBuild({
    required String value,
    required bool isDebug,
    bool isRelease = false,
  }) {
    final environment = switch (value) {
      'preview' => AppEnvironment.preview,
      'emulator' => AppEnvironment.emulator,
      'staging' => AppEnvironment.staging,
      'production' => AppEnvironment.production,
      _ => throw const BuildConfigurationFailure(
        'This build is missing a valid TrackX environment.',
      ),
    };
    final local = environment == preview || environment == emulator;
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
