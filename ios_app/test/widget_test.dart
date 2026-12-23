import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/app/app_environment.dart';
import 'package:trackx_ios/ios_firebase.dart';

void main() {
  const config = IosCloudConfig(
    project: 'trackx-23',
    appId: '1:123:ios:abc123',
    apiKey: 'test-public-key',
    sender: '123',
    bundle: 'com.srishanth.trackx',
  );
  test('production configuration is scoped to the installed application', () {
    expect(
      config.options(AppEnvironment.production, config.bundle).projectId,
      'trackx-23',
    );
    expect(
      () => config.options(AppEnvironment.staging, config.bundle),
      throwsA(isA<BuildConfigurationFailure>()),
    );
    expect(
      () => config.options(AppEnvironment.production, 'other'),
      throwsA(isA<BuildConfigurationFailure>()),
    );
  });
}
