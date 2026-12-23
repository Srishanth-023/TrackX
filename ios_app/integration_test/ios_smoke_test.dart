import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:trackx_ios/main.dart' as app;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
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
