import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/app/app_environment.dart';
import 'package:trackx/core/app_reliability.dart';
import 'package:trackx_ios/ios_firebase.dart';

void main() {
  const config = IosCloudConfig(
    project: 'trackx-23',
    appId: '1:123:ios:abc123',
    apiKey: 'test-public-key',
    sender: '123',
    bundle: 'com.srishanth.trackx',
  );

  setUp(() {
    resetIosAppCheckStatusForTesting();
    TrackXDiagnostics.instance.clearTemporary();
  });

  test('official production configuration stays scoped to exact bundle ID', () {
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
    expect(
      () => config.options(
        AppEnvironment.production,
        'com.srishanth.trackx.TEAM123',
        distribution: IosDistribution.official,
      ),
      throwsA(isA<BuildConfigurationFailure>()),
    );
  });

  test(
    'personal distribution allows trackx-23 and Free-Team bundle suffix',
    () {
      expect(IosDistribution.fromName('official'), IosDistribution.official);
      expect(IosDistribution.fromName('personal'), IosDistribution.personal);
      expect(
        () => IosDistribution.fromName('adhoc'),
        throwsA(isA<BuildConfigurationFailure>()),
      );

      final exact = config.options(
        AppEnvironment.production,
        'com.srishanth.trackx',
        distribution: IosDistribution.personal,
      );
      expect(exact.projectId, 'trackx-23');
      expect(exact.iosBundleId, 'com.srishanth.trackx');

      final teamSuffixed = config.options(
        AppEnvironment.production,
        'com.srishanth.trackx.TEAM123AB',
        distribution: IosDistribution.personal,
      );
      expect(teamSuffixed.projectId, 'trackx-23');
      expect(teamSuffixed.iosBundleId, 'com.srishanth.trackx');

      expect(
        () => config.options(
          AppEnvironment.production,
          'com.srishanth.trackx.testing',
          distribution: IosDistribution.personal,
        ),
        throwsA(isA<BuildConfigurationFailure>()),
      );
      expect(
        () => config.options(
          AppEnvironment.production,
          'com.attacker.trackx',
          distribution: IosDistribution.personal,
        ),
        throwsA(isA<BuildConfigurationFailure>()),
      );
      expect(
        () => config.options(
          AppEnvironment.staging,
          'com.srishanth.trackx',
          distribution: IosDistribution.personal,
        ),
        throwsA(isA<BuildConfigurationFailure>()),
      );
    },
  );

  test(
    'App Check records honest fallback only for personal attestation failure',
    () async {
      final ok = await activateIosAppCheck(
        distribution: IosDistribution.official,
        activate: () async {},
      );
      expect(ok, IosAppCheckStatus.active);
      expect(lastIosAppCheckStatus, IosAppCheckStatus.active);

      await expectLater(
        activateIosAppCheck(
          distribution: IosDistribution.official,
          activate: () async =>
              throw PlatformException(code: 'app_check_unavailable'),
        ),
        throwsA(isA<PlatformException>()),
      );

      for (final error in <Exception>[
        PlatformException(code: 'app_attest_unsupported'),
        FirebaseException(plugin: 'firebase_app_check', code: 'unknown'),
        TimeoutException('attestation timed out'),
      ]) {
        resetIosAppCheckStatusForTesting();
        final status = await activateIosAppCheck(
          distribution: IosDistribution.personal,
          activate: () async => throw error,
        );
        expect(status, IosAppCheckStatus.unavailableUnderPersonalSigning);
        expect(
          lastIosAppCheckStatus,
          IosAppCheckStatus.unavailableUnderPersonalSigning,
        );
      }

      await expectLater(
        activateIosAppCheck(
          distribution: IosDistribution.personal,
          activate: () async => throw StateError('unexpected failure'),
        ),
        throwsStateError,
      );

      expect(
        TrackXDiagnostics.instance.breadcrumbs.map((b) => b.tag),
        contains('ios_app_check:unavailable_personal_signing'),
      );
    },
  );
}
