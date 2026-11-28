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
      _ => throw ArgumentError.value(value, 'TRACKX_ENV'),
    };
    final local = environment == preview || environment == emulator;
    if (isDebug != local || (environment == production && !isRelease)) {
      throw StateError(
        'This build cannot use the selected TrackX environment.',
      );
    }
    return environment;
  }
}
