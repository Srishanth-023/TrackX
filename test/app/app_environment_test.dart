import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/app/app_environment.dart';

void main() {
  test('debug builds accept explicit local environments', () {
    expect(
      AppEnvironment.fromBuild(value: 'preview', isDebug: true),
      AppEnvironment.preview,
    );
    expect(
      AppEnvironment.fromBuild(value: 'emulator', isDebug: true),
      AppEnvironment.emulator,
    );
    expect(
      () => AppEnvironment.fromBuild(value: 'production', isDebug: true),
      throwsArgumentError,
    );
  });

  test('non-debug builds cannot start local environments', () {
    for (final environment in AppEnvironment.values) {
      expect(
        () => AppEnvironment.fromBuild(value: environment.name, isDebug: false),
        throwsStateError,
      );
    }
  });
}
