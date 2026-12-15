import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/app/app_environment.dart';
import 'package:trackx/app/firebase_build_options.dart';

void main() {
  test('debug builds accept explicit local environments', () {
    expect(
      AppEnvironment.fromBuild(value: 'preview', isDebug: true),
      AppEnvironment.mock,
    );
    expect(
      AppEnvironment.fromBuild(value: 'mock', isDebug: true),
      AppEnvironment.mock,
    );
    expect(
      AppEnvironment.fromBuild(value: 'emulator', isDebug: true),
      AppEnvironment.emulator,
    );
    expect(
      () => AppEnvironment.fromBuild(value: 'production', isDebug: true),
      throwsA(isA<BuildConfigurationFailure>()),
    );
  });

  test('non-debug builds cannot start local environments', () {
    for (final environment in ['preview', 'mock', 'emulator']) {
      expect(
        () => AppEnvironment.fromBuild(value: environment, isDebug: false),
        throwsA(isA<BuildConfigurationFailure>()),
      );
    }
  });

  test(
    'production requires release mode and staging is available for profile builds',
    () {
      expect(
        AppEnvironment.fromBuild(value: 'staging', isDebug: false),
        AppEnvironment.staging,
      );
      expect(
        () => AppEnvironment.fromBuild(value: 'production', isDebug: false),
        throwsA(isA<BuildConfigurationFailure>()),
      );
      expect(
        AppEnvironment.fromBuild(
          value: 'production',
          isDebug: false,
          isRelease: true,
        ),
        AppEnvironment.production,
      );
    },
  );

  test(
    'cloud builds validate project separation and Android client identifiers',
    () {
      FirebaseBuildOptions config(
        String project, {
        String appId = '1:123:android:abc',
      }) => FirebaseBuildOptions(
        projectId: project,
        appId: appId,
        apiKey: 'fixture-public-client-key',
        senderId: '123',
      );
      expect(
        config('trackx-stage-fixture')
            .options(
              environment: AppEnvironment.staging,
              otherProjectId: 'trackx-prod-fixture',
            )
            .projectId,
        'trackx-stage-fixture',
      );
      expect(
        () => config('trackx-stage-fixture').options(
          environment: AppEnvironment.staging,
          otherProjectId: 'trackx-stage-fixture',
        ),
        throwsA(isA<BuildConfigurationFailure>()),
      );
      expect(
        () => config(
          'demo-trackx',
        ).options(environment: AppEnvironment.staging, otherProjectId: ''),
        throwsA(isA<BuildConfigurationFailure>()),
      );
      expect(
        () => config(
          'trackx-stage-fixture',
          appId: '1:456:android:abc',
        ).options(environment: AppEnvironment.staging, otherProjectId: ''),
        throwsA(isA<BuildConfigurationFailure>()),
      );
      expect(
        () => config(
          'trackx-23',
        ).options(environment: AppEnvironment.staging, otherProjectId: ''),
        throwsA(isA<BuildConfigurationFailure>()),
      );
      expect(
        config('trackx-23')
            .options(environment: AppEnvironment.production, otherProjectId: '')
            .projectId,
        'trackx-23',
      );
      expect(
        () => FirebaseBuildOptions.cloud(AppEnvironment.staging),
        throwsA(isA<BuildConfigurationFailure>()),
      );
    },
  );

  test('release stream guards block testing/production cross-wiring', () {
    expect(
      AppEnvironment.fromBuild(
        value: 'mock',
        isDebug: true,
        stream: 'testing',
      ).releaseStream,
      AppReleaseStream.testing,
    );
    expect(
      AppEnvironment.fromBuild(
        value: 'staging',
        isDebug: false,
        isRelease: true,
        stream: 'testing',
      ).releaseStream,
      AppReleaseStream.testing,
    );
    expect(
      AppEnvironment.fromBuild(
        value: 'production',
        isDebug: false,
        isRelease: true,
        stream: 'production',
      ).releaseStream,
      AppReleaseStream.production,
    );
    expect(
      () => AppEnvironment.fromBuild(
        value: 'mock',
        isDebug: true,
        stream: 'production',
      ),
      throwsA(isA<BuildConfigurationFailure>()),
    );
    expect(
      () => AppEnvironment.fromBuild(
        value: 'staging',
        isDebug: false,
        isRelease: true,
        stream: 'production',
      ),
      throwsA(isA<BuildConfigurationFailure>()),
    );
    expect(
      () => AppEnvironment.fromBuild(
        value: 'production',
        isDebug: false,
        isRelease: true,
        stream: 'testing',
      ),
      throwsA(isA<BuildConfigurationFailure>()),
    );
    expect(
      () => AppEnvironment.fromBuild(
        value: 'mock',
        isDebug: true,
        stream: 'unknown',
      ),
      throwsA(isA<BuildConfigurationFailure>()),
    );
  });

  test('debug default launches isolated mock Testing stream safely', () {
    expect(AppEnvironment.defaultDebugEnvironment, 'mock');
    final resolved = AppEnvironment.fromBuild(
      value: AppEnvironment.defaultDebugEnvironment,
      isDebug: true,
    );
    expect(resolved, AppEnvironment.mock);
    expect(resolved.releaseStream, AppReleaseStream.testing);
    expect(resolved.isTestingStream, isTrue);
  });
}
