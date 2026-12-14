import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/app/app_dependencies.dart';
import 'package:trackx/app/app_environment.dart';
import 'package:trackx/app/app_shell.dart';
import 'package:trackx/app/trackx_theme.dart';
import 'package:trackx/data/fake_repositories.dart';
import 'package:trackx/features/home/home_view_model.dart';
import 'package:trackx/features/settings/app_updates.dart';
import 'package:trackx/features/settings/app_updates_section.dart';

final _digest = List.filled(64, 'a').join();
final _certificate = List.filled(64, 'c').join();
final _installed = InstalledUpdateInfo(
  version: '0.1.9',
  build: 10,
  sdk: 36,
  abis: {'arm64-v8a'},
  certificate: _certificate,
);

Map<String, Object?> _manifest(String version, int build) => {
  'schemaVersion': 1,
  'releaseStream': 'production',
  'applicationId': 'com.srishanth.trackx',
  'version': version,
  'buildNumber': build,
  'gitCommit': List.filled(40, 'b').join(),
  'workingTreeClean': true,
  'artifactFile': 'TrackX-v$version.apk',
  'architectures': ['arm64-v8a'],
  'minimumSdk': 24,
  'certificateSha256': _certificate,
  'sizeBytes': 20000000,
  'sha256': _digest,
};

Map<String, Object?> _release(
  String version, {
  String prefix = 'v',
  bool draft = false,
  bool prerelease = false,
  String name = 'TrackX release',
  String? digest,
  String host = 'github.com',
}) {
  final tag = '$prefix$version';
  Map<String, Object?> asset(String name, int size) => {
    'state': 'uploaded',
    'name': name,
    'size': size,
    'digest': 'sha256:${digest ?? _digest}',
    'browser_download_url':
        'https://$host/Srishanth-023/TrackX/releases/download/$tag/$name',
  };
  return {
    'tag_name': tag,
    'name': name,
    'draft': draft,
    'prerelease': prerelease,
    'published_at': '2026-11-30T00:00:00Z',
    'body': 'Fixes and improvements.\nhttps://example.test/updates',
    'assets': [
      asset('trackx-update.json', 500),
      asset('TrackX-v$version.apk', 20000000),
    ],
  };
}

void main() {
  test(
    'finds the greatest stable version and ignores non-production releases',
    () async {
      expect(stableVersion('v0.1.10+meta.2'), (major: 0, minor: 1, patch: 10));
      expect(stableVersion('V0.1.4'), (major: 0, minor: 1, patch: 4));
      expect(stableVersion('v00.1.10'), isNull);
      final result = await selectProductionUpdate(
        [
          _release('0.1.9'),
          _release('9.0.0', draft: true),
          _release('9.2.0', prerelease: true),
          _release('9.3.0-alpha.1'),
          _release('9.4.0-beta.2'),
          _release('9.5.0-rc.1'),
          _release('9.6.0', name: 'TrackX Testing release'),
          _release('bad'),
          _release('0.1.10', prefix: 'V'),
        ],
        _installed,
        (uri) async {
          expect(uri.toString(), endsWith('/V0.1.10/trackx-update.json'));
          return _manifest('0.1.10', 11);
        },
      );
      expect(result?.version, '0.1.10');
      expect(result?.bytes, 20000000);
      expect(result?.download.host, 'github.com');
      expect(
        result?.download.path,
        '/Srishanth-023/TrackX/releases/download/V0.1.10/TrackX-v0.1.10.apk',
      );
      expect(result?.notes, startsWith('Fixes'));
    },
  );

  test(
    'requires an increasing build number and bars version downgrades',
    () async {
      Future<UpdateRelease?> resolve(String version, int build) =>
          selectProductionUpdate(
            [_release(version)],
            _installed,
            (_) async => _manifest(version, build),
          );
      expect(await resolve('0.1.9', 10), isNull);
      expect((await resolve('0.1.9', 11))?.build, 11);
      await expectLater(
        resolve('0.1.8', 12),
        throwsA(isA<UpdateCheckFailure>()),
      );
      await expectLater(
        resolve('0.1.10', 9),
        throwsA(isA<UpdateCheckFailure>()),
      );
    },
  );

  test(
    'rejects empty releases, missing files, foreign source and invalid digest',
    () async {
      for (final releases in [
        [],
        [_release('0.1.10')..['assets'] = []],
        [_release('0.1.10', host: 'example.test')],
        [_release('0.1.10', digest: 'wrong')],
      ]) {
        await expectLater(
          selectProductionUpdate(
            releases,
            _installed,
            (_) async => _manifest('0.1.10', 11),
          ),
          throwsA(anyOf(isA<FormatException>(), isA<UpdateCheckFailure>())),
        );
      }
    },
  );

  testWidgets(
    'supports newer GitHub APK releases via SHA-256 digest when trackx-update.json is absent',
    (tester) async {
      Map<String, Object?> apkOnlyRelease(String version, {String? digest}) {
        final full = _release(version, digest: digest);
        final assets = List<Map<String, Object?>>.from(full['assets']! as List)
          ..removeWhere((item) => item['name'] == 'trackx-update.json');
        return {...full, 'assets': assets};
      }

      // Same semantic version without manifest cannot prove a newer build.
      expect(
        await selectProductionUpdate(
          [apkOnlyRelease('0.1.9')],
          _installed,
          (_) async => fail('Should not fetch absent manifest'),
        ),
        isNull,
      );

      // Invalid APK digest is still rejected when manifest is absent.
      await expectLater(
        selectProductionUpdate(
          [apkOnlyRelease('0.1.10', digest: 'wrong')],
          _installed,
          (_) async => fail('Should not fetch absent manifest'),
        ),
        throwsA(isA<UpdateCheckFailure>()),
      );

      final update = await selectProductionUpdate(
        [apkOnlyRelease('0.1.10')],
        _installed,
        (_) async => fail('Should not fetch absent manifest'),
      );
      expect(update, isNotNull);
      expect(update!.version, '0.1.10');
      expect(update.build, isNull);
      expect(update.sha256, _digest);

      final updates = AppUpdates(
        readInstalled: () async => _installed,
        fetch: (_) async => update,
      );
      addTearDown(updates.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: AppUpdatesSection(updates: updates)),
        ),
      );
      await updates.check();
      await tester.pumpAndSettle();
      expect(find.text('Update available'), findsOneWidget);
      expect(find.text('Available 0.1.10'), findsOneWidget);
    },
  );

  test(
    'rejects wrong signing identity, package, SDK, ABI, or dirty source',
    () async {
      for (final override in <String, Object?>{
        'certificateSha256': _digest,
        'applicationId': 'com.srishanth.trackx.testing',
        'minimumSdk': 37,
        'architectures': ['x86_64'],
        'workingTreeClean': false,
      }.entries) {
        await expectLater(
          selectProductionUpdate(
            [_release('0.1.10')],
            _installed,
            (_) async =>
                _manifest('0.1.10', 11)..[override.key] = override.value,
          ),
          throwsA(anyOf(isA<FormatException>(), isA<UpdateCheckFailure>())),
        );
      }
    },
  );

  test('deduplicates work and respects a rate-limit cooldown', () async {
    var now = DateTime.utc(2026, 11, 30);
    var calls = 0;
    final response = Completer<UpdateRelease?>();
    final updates = AppUpdates(
      readInstalled: () async => _installed,
      now: () => now,
      fetch: (_) {
        calls++;
        if (calls == 1) return response.future;
        return Future.value();
      },
    );
    addTearDown(updates.dispose);
    final first = updates.check();
    await updates.check(manual: true);
    response.completeError(
      UpdateCheckFailure(
        'Rate limit',
        retryAt: now.add(const Duration(minutes: 15)),
      ),
    );
    await first;
    now = now.add(const Duration(minutes: 2));
    await updates.check(manual: true);
    expect(updates.checked, isFalse);
    expect(updates.failure, 'Rate limit');
    expect(calls, 1);
    now = now.add(const Duration(minutes: 15));
    await updates.check(manual: true);
    expect(updates.checked, isTrue);
    expect(updates.failure, isNull);
    expect(calls, 2);
  });

  testWidgets(
    'automatically surfaces a verified update and cancels browser handoff',
    (tester) async {
      final update = await tester.runAsync(
        () => selectProductionUpdate(
          [_release('0.1.10')],
          _installed,
          (_) async => _manifest('0.1.10', 11),
        ),
      );
      const channel = MethodChannel('trackx/package');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var handoffs = 0;
      messenger.setMockMethodCallHandler(channel, (_) async {
        handoffs++;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final updates = AppUpdates(
        readInstalled: () async => _installed,
        fetch: (_) async => update,
      );
      addTearDown(updates.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: AppUpdatesSection(updates: updates)),
        ),
      );
      await updates.check();
      await tester.pumpAndSettle();
      expect(find.text('Update available'), findsOneWidget);
      final notesRect = tester.getRect(
        find.widgetWithText(OutlinedButton, 'What’s new'),
      );
      final downloadRect = tester.getRect(
        find.widgetWithText(FilledButton, 'Download update'),
      );
      final checkRect = tester.getRect(
        find.widgetWithText(TextButton, 'Check for updates'),
      );
      expect(
        downloadRect.top - notesRect.bottom,
        greaterThanOrEqualTo(TrackXSpace.s),
      );
      expect(
        checkRect.top - downloadRect.bottom,
        greaterThanOrEqualTo(TrackXSpace.xs),
      );
      await tester.tap(find.text('What’s new'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Fixes and improvements.'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Download update'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(handoffs, 0);
    },
  );

  testWidgets('manual checks show progress, the result and the cooldown', (
    tester,
  ) async {
    final response = Completer<UpdateRelease?>();
    var calls = 0;
    final updates = AppUpdates(
      readInstalled: () async => _installed,
      fetch: (_) {
        calls++;
        return response.future;
      },
    );
    addTearDown(updates.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AppUpdatesSection(updates: updates)),
      ),
    );
    await tester.tap(find.text('Check for updates'));
    await tester.pump();
    expect(find.text('Checking for updates…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(
      tester.widget<TextButton>(find.byType(TextButton)).onPressed,
      isNull,
    );
    response.complete(null);
    await tester.pumpAndSettle();
    expect(find.text('You’re up to date'), findsOneWidget);
    expect(find.textContaining('Last checked'), findsOneWidget);

    await tester.tap(find.text('Check for updates'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('checked less than a minute ago'),
      findsOneWidget,
    );
    expect(calls, 1);
  });

  testWidgets('rate-limited checks show when the user can retry', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 11, 30);
    var calls = 0;
    final updates = AppUpdates(
      readInstalled: () async => _installed,
      now: () => now,
      fetch: (_) async {
        calls++;
        throw UpdateCheckFailure(
          'Rate limit',
          retryAt: now.add(const Duration(minutes: 15)),
        );
      },
    );
    addTearDown(updates.dispose);
    await updates.check();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AppUpdatesSection(updates: updates)),
      ),
    );
    expect(find.textContaining('Try again after'), findsOneWidget);
    await tester.tap(find.text('Check for updates'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.textContaining('Try again after'),
      ),
      findsOneWidget,
    );
    expect(calls, 1);
  });

  testWidgets('does not report up to date after offline refresh', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 11, 30);
    var online = true;
    final updates = AppUpdates(
      readInstalled: () async => _installed,
      now: () => now,
      fetch: (_) async {
        if (!online) throw TimeoutException('offline');
        return null;
      },
    );
    addTearDown(updates.dispose);
    await updates.check();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AppUpdatesSection(updates: updates)),
      ),
    );
    expect(find.text('You’re up to date'), findsOneWidget);
    online = false;
    now = now.add(const Duration(minutes: 2));
    await tester.tap(find.text('Check for updates'));
    await tester.pumpAndSettle();
    expect(find.text('Update check unavailable'), findsOneWidget);
    expect(find.text('You’re up to date'), findsNothing);
  });

  test(
    'manual retry recovers right after offline error while throttling auto checks',
    () async {
      var now = DateTime.utc(2026, 11, 30);
      var failOffline = true;
      var calls = 0;
      final updates = AppUpdates(
        readInstalled: () async => _installed,
        now: () => now,
        fetch: (_) async {
          calls++;
          if (failOffline) throw TimeoutException('offline');
          return null;
        },
      );
      addTearDown(updates.dispose);
      await updates.check();
      expect(calls, 1);
      expect(updates.failure, isNotNull);

      // Auto checks remain throttled within 4 hours.
      now = now.add(const Duration(seconds: 10));
      await updates.check();
      expect(calls, 1);

      // Manual retry proceeds right after an offline error once connectivity returns.
      failOffline = false;
      await updates.check(manual: true);
      expect(calls, 2);
      expect(updates.failure, isNull);
      expect(updates.checked, isTrue);

      // Manual checks after a completed check wait 1 minute.
      now = now.add(const Duration(seconds: 20));
      await updates.check(manual: true);
      expect(calls, 2);

      // A clock correction must not extend a successful check's cooldown.
      now = now.subtract(const Duration(hours: 1));
      await updates.check(manual: true);
      expect(calls, 3);
    },
  );

  testWidgets(
    'confirms browser handoff, handles browser unavailability, and badges Settings tab',
    (tester) async {
      final update = await tester.runAsync(
        () => selectProductionUpdate(
          [_release('0.1.10')],
          _installed,
          (_) async => _manifest('0.1.10', 11),
        ),
      );
      const channel = MethodChannel('trackx/package');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final urls = <Object?>[];
      var throwNoBrowser = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'openReleaseDownload') {
          if (throwNoBrowser) {
            throw PlatformException(code: 'no_browser', message: 'unavailable');
          }
          urls.add(call.arguments);
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final updates = AppUpdates(
        readInstalled: () async => _installed,
        fetch: (_) async => update,
      );
      addTearDown(updates.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: AppShell(
            dependencies: const AppDependencies(
              home: HomeViewModel(
                wallet: FakeWalletRepository(
                  WalletBalance(cashPaise: 100, digitalPaise: 200),
                ),
                profile: FakeProfileRepository('Sam'),
              ),
              hasSampleData: false,
              environment: AppEnvironment.production,
            ),
            updates: updates,
          ),
        ),
      );
      await updates.check();
      await tester.pumpAndSettle();

      final badge = tester.widget<Badge>(find.byType(Badge));
      expect(badge.isLabelVisible, isTrue);

      await tester.tap(find.widgetWithText(NavigationDestination, 'Settings'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Download update'),
        200,
        scrollable: find.descendant(
          of: find.byKey(const PageStorageKey<String>('settings')),
          matching: find.byType(Scrollable),
        ),
      );
      await Scrollable.ensureVisible(
        tester.element(find.text('Download update')),
        alignment: 0.35,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Download update'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open GitHub download'));
      await tester.pumpAndSettle();
      expect(urls, [
        'https://github.com/Srishanth-023/TrackX/releases/download/v0.1.10/TrackX-v0.1.10.apk',
      ]);

      throwNoBrowser = true;
      await tester.tap(find.text('Download update'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open GitHub download'));
      await tester.pumpAndSettle();
      expect(find.text('Couldn’t open the GitHub download.'), findsOneWidget);
    },
  );

  test(
    'automatic checks recover promptly after a transient failure instead of waiting 4 hours',
    () async {
      var now = DateTime.utc(2026, 12, 7, 10, 0);
      var failNext = true;
      final updates = AppUpdates(
        readInstalled: () async => _installed,
        now: () => now,
        fetch: (_) async {
          if (failNext) throw const FormatException();
          return UpdateRelease(
            version: '1.0.4',
            build: 14,
            name: 'TrackX 1.0.4',
            notes: 'Clean build.',
            published: now,
            bytes: 123456,
            download: Uri.https(
              'github.com',
              '/Srishanth-023/TrackX/releases/download/v1.0.4/TrackX-v1.0.4.apk',
            ),
            sha256: _digest,
          );
        },
      );
      addTearDown(updates.dispose);

      expect(await updates.check(), UpdateCheckOutcome.completed);
      expect(updates.failure, isNotNull);

      // Still inside 1-minute failure backoff.
      now = now.add(const Duration(seconds: 30));
      expect(await updates.check(), UpdateCheckOutcome.cached);

      // After 61 seconds, automatic check retries and recovers without waiting 4 hours.
      failNext = false;
      now = now.add(const Duration(seconds: 31));
      expect(await updates.check(), UpdateCheckOutcome.completed);
      expect(updates.failure, isNull);
      expect(updates.release?.version, '1.0.4');
    },
  );

  test(
    'falls back to GitHub Web release CDN when API is rate-limited or times out',
    () async {
      final latestBase = Uri.https(
        'github.com',
        '/Srishanth-023/TrackX/releases/latest',
      );
      expect(
        latestReleaseTagFromLocation(
          latestBase,
          'https://github.com/Srishanth-023/TrackX/releases/tag/v1.0.8',
        ),
        'v1.0.8',
      );
      expect(
        latestReleaseTagFromLocation(
          latestBase,
          'https://github.com/Srishanth-023/TrackX/releases/tag/V1.0.8',
        ),
        'V1.0.8',
      );
      expect(
        latestReleaseTagFromLocation(
          latestBase,
          'https://evil.example/Srishanth-023/TrackX/releases/tag/v1.0.8',
        ),
        isNull,
      );
      expect(
        latestReleaseTagFromLocation(
          latestBase,
          'https://github.com/Srishanth-023/TrackX/releases/tag/v1.0.8-rc.1',
        ),
        isNull,
      );

      var now = DateTime.utc(2026, 12, 14, 6);
      var apiCalls = 0;
      var webCalls = 0;
      DateTime? blockedUntil;
      final webRelease = selectProductionUpdateFromManifest(
        _manifest('1.0.8', 18),
        _installed,
        tag: 'v1.0.8',
        published: now,
        name: 'TrackX v1.0.8',
      );

      final first = await fetchProductionUpdateWithFallback(
        now: now,
        apiBlockedUntil: blockedUntil,
        onApiRateLimited: (until) => blockedUntil = until,
        fetchApi: () async {
          apiCalls++;
          throw UpdateCheckFailure(
            'Rate limited',
            retryAt: now.add(const Duration(minutes: 15)),
          );
        },
        fetchWeb: () async {
          webCalls++;
          return webRelease;
        },
      );
      expect(first?.version, '1.0.8');
      expect(apiCalls, 1);
      expect(webCalls, 1);
      expect(blockedUntil, now.add(const Duration(minutes: 15)));

      // While blockedUntil is active, skips the rate-limited API cleanly.
      now = now.add(const Duration(minutes: 2));
      final second = await fetchProductionUpdateWithFallback(
        now: now,
        apiBlockedUntil: blockedUntil,
        onApiRateLimited: (until) => blockedUntil = until,
        fetchApi: () async {
          apiCalls++;
          return null;
        },
        fetchWeb: () async {
          webCalls++;
          return webRelease;
        },
      );
      expect(second?.version, '1.0.8');
      expect(apiCalls, 1);
      expect(webCalls, 2);

      // TimeoutException also falls back to Web CDN.
      now = now.add(const Duration(minutes: 20));
      final third = await fetchProductionUpdateWithFallback(
        now: now,
        apiBlockedUntil: blockedUntil,
        fetchApi: () async {
          apiCalls++;
          throw TimeoutException('api stalled');
        },
        fetchWeb: () async {
          webCalls++;
          return webRelease;
        },
      );
      expect(third?.version, '1.0.8');
      expect(apiCalls, 2);
      expect(webCalls, 3);
    },
  );

  test(
    'preserves discovered update across transient background failure and respects Settings auto cooldown',
    () async {
      var now = DateTime.utc(2026, 12, 14, 8);
      var mode = 'ok';
      var calls = 0;
      final found = selectProductionUpdateFromManifest(
        _manifest('1.0.8', 18),
        _installed,
        tag: 'v1.0.8',
        published: now,
      );
      final updates = AppUpdates(
        readInstalled: () async => _installed,
        now: () => now,
        fetch: (_) async {
          calls++;
          if (mode == 'offline') throw const SocketException('offline');
          if (mode == 'none') return null;
          return found;
        },
      );
      addTearDown(updates.dispose);

      // Initial startup check sees no update yet.
      mode = 'none';
      await updates.check();
      expect(calls, 1);
      expect(updates.release, isNull);

      // 6 minutes later, Settings opens with a 5-minute cooldown and finds v1.0.8.
      now = now.add(const Duration(minutes: 6));
      mode = 'ok';
      await updates.check(automaticCooldown: const Duration(minutes: 5));
      expect(calls, 2);
      expect(updates.release?.version, '1.0.8');
      expect(updates.failure, isNull);

      // Later background check offline preserves the already-discovered update.
      now = now.add(const Duration(hours: 5));
      mode = 'offline';
      await updates.check();
      expect(calls, 3);
      expect(updates.release?.version, '1.0.8');
      expect(updates.failure, isNull);
    },
  );
}
