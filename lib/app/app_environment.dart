enum AppEnvironment {
  preview,
  emulator;

  static AppEnvironment fromBuild({
    required String value,
    required bool isDebug,
  }) {
    if (!isDebug) {
      throw StateError('TrackX has no configured release environment.');
    }

    return switch (value) {
      'preview' => AppEnvironment.preview,
      'emulator' => AppEnvironment.emulator,
      _ => throw ArgumentError.value(value, 'TRACKX_ENV'),
    };
  }
}
