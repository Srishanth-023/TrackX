import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  Directory resolveRepoRoot() {
    var dir = Directory.current;
    while (!File(
          '${dir.path}${Platform.pathSeparator}pubspec.yaml',
        ).existsSync() ||
        !Directory(
          '${dir.path}${Platform.pathSeparator}ios_app',
        ).existsSync()) {
      final parent = dir.parent;
      if (parent.path == dir.path) {
        fail(
          'Could not locate TrackX repository root from ${Directory.current.path}.',
        );
      }
      dir = parent;
    }
    return dir;
  }

  test(
    'personal distribution stays isolated from official App Store config',
    () {
      final root = resolveRepoRoot();
      String readRepoFile(String relativePath) => File(
        '${root.path}${Platform.pathSeparator}$relativePath',
      ).readAsStringSync();

      final prodEntitlements = readRepoFile(
        'ios_app/ios/Runner/Production.entitlements',
      );
      expect(
        prodEntitlements,
        contains('com.apple.developer.devicecheck.appattest-environment'),
      );

      final personalEntitlements = readRepoFile(
        'ios_app/ios/Runner/Personal.entitlements',
      );
      expect(
        personalEntitlements,
        isNot(
          contains('com.apple.developer.devicecheck.appattest-environment'),
        ),
      );
      expect(personalEntitlements, isNot(contains('aps-environment')));
      expect(personalEntitlements, contains('<dict/>'));

      final personalScheme = readRepoFile(
        'ios_app/ios/Runner.xcodeproj/xcshareddata/xcschemes/personal.xcscheme',
      );
      expect(personalScheme, contains('Debug-personal'));
      expect(personalScheme, contains('Profile-personal'));
      expect(personalScheme, contains('Release-personal'));

      final pbxproj = readRepoFile(
        'ios_app/ios/Runner.xcodeproj/project.pbxproj',
      );
      expect(pbxproj, contains('name = "Release-personal";'));
      expect(
        pbxproj,
        contains('CODE_SIGN_ENTITLEMENTS = Runner/Personal.entitlements;'),
      );
      expect(
        pbxproj,
        contains('CODE_SIGN_ENTITLEMENTS = Runner/Production.entitlements;'),
      );

      final workflow = readRepoFile('.github/workflows/ios-personal-build.yml');
      expect(workflow, contains('contents: read'));
      expect(workflow, contains('timeout-minutes: 90'));
      expect(workflow, contains('trackx-build-ios-personal.sh'));
      expect(workflow, contains('::add-mask::'));
      expect(workflow, contains('Git status diagnostics (post-setup)'));
      expect(workflow, contains('Git status diagnostics (post-verification)'));
      expect(workflow, isNot(contains('TRACKX_IOS_ALLOW_DIRTY=1')));
      expect(
        workflow.indexOf(
          'Validate and materialize Firebase client configuration',
        ),
        lessThan(workflow.indexOf('Setup Flutter and iOS toolchain')),
      );

      final buildScript = readRepoFile(
        'ios_app/scripts/trackx-build-ios-personal.sh',
      );
      expect(buildScript, contains(r'ipa_path="$temp/$name.ipa"'));
      expect(buildScript, contains(r'zip -qry "$ipa_path" Payload'));
      expect(buildScript, contains(r'Package\.resolved'));
      expect(buildScript, contains('TRACKX_IOS_SKIP_SETUP'));

      final iosGitignore = readRepoFile('ios_app/ios/.gitignore');
      expect(
        iosGitignore,
        contains('**/xcshareddata/swiftpm/Package.resolved'),
      );

      final iosFirebase = readRepoFile('ios_app/lib/ios_firebase.dart');
      expect(iosFirebase, isNot(contains('AppleDebugProvider')));
    },
  );
}
