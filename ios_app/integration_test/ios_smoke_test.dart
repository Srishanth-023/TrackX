import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:trackx_ios/main.dart' as app;

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.onlyPumps;
  testWidgets('native encrypted backup interoperates with TXBK v1', (_) async {
    const files = MethodChannel('trackx/financial-files');
    const password = 'device-only test passphrase';
    final plaintext = Uint8List.fromList(
      utf8.encode('synthetic-financial-archive'),
    );
    // Independent PBKDF2-SHA256 / AES-GCM fixture with a fixed salt and nonce.
    final fixture = base64Decode(
      'VFhCSwEAAQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobV+H+jM3WouBUVyBJjXmXlgvBmazLgGdNgdh1DWrBbFoL6LkJNKOUwPHVdQ==',
    );
    Future<Uint8List> crypt(String method, Uint8List bytes) async =>
        (await files.invokeMethod<Uint8List>(method, {
          'bytes': bytes,
          'password': password,
        }))!;
    expect(await crypt('unseal', fixture), orderedEquals(plaintext));
    final sealed = Uint8List.fromList(await crypt('seal', plaintext));
    expect(await crypt('unseal', sealed), orderedEquals(plaintext));
    sealed[sealed.length - 1] ^= 1;
    await expectLater(
      crypt('unseal', sealed),
      throwsA(isA<PlatformException>()),
    );
  });
  testWidgets('native pending storage is account scoped and conflict safe', (
    _,
  ) async {
    const channel = MethodChannel('trackx/pending-ledger');
    final scope = {
      'projectId': 'demo-trackx',
      'uid': 'ios-ci-${DateTime.now().microsecondsSinceEpoch}',
    };
    final other = {...scope, 'uid': '${scope['uid']}-other'};
    const payload = 'synthetic-pending-operation';
    try {
      await channel.invokeMethod<void>('write', {...scope, 'payload': payload});
      expect(await channel.invokeMethod<String>('read', scope), payload);
      expect(await channel.invokeMethod<String>('read', other), isNull);
      await expectLater(
        channel.invokeMethod<void>('write', {...scope, 'payload': 'conflict'}),
        throwsA(isA<PlatformException>()),
      );
      await channel.invokeMethod<void>('clear', {...scope, 'payload': payload});
      expect(await channel.invokeMethod<String>('read', scope), isNull);
    } finally {
      await channel.invokeMethod<void>('clearAccount', scope);
    }
  });
  testWidgets('native testing stream and shared sign-in screen', (
    tester,
  ) async {
    final metadata = await const MethodChannel(
      'trackx/package',
    ).invokeMapMethod<String, String>('version');
    expect(metadata?['bundleId'], 'com.srishanth.trackx.testing');
    expect(metadata?['stream'], 'testing');
    app.main();
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text('Sign in'), findsWidgets);
  });
}
