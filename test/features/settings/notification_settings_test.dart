import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/features/settings/notification_settings.dart';

void main() {
  testWidgets('notifications are opt-in and permissions are requested once', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final state = <String, Object>{
      'enabled': false,
      'allowed': false,
      'asked': false,
      'private': true,
      'dailyTime': 1260,
      'weeklyTime': 540,
      'monthlyTime': 540,
      'weeklyDay': 1,
      'snooze': 30,
      'cashThreshold': 20000,
      'digitalThreshold': 50000,
      'blocked': <String>[],
    };
    final calls = <String>[];
    messenger.setMockMethodCallHandler(AccountNotifications.channel, (
      MethodCall call,
    ) async {
      calls.add(call.method);
      expect(call.arguments['owner'], 'local-user');
      expect(call.arguments['scope'], 'mock');
      if (call.method == 'save') {
        final key = call.arguments['key'] as String;
        state[key] = call.arguments['value'] as Object;
      }
      if (call.method == 'request') state['asked'] = true;
      return call.method == 'request' ? null : state;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        AccountNotifications.channel,
        null,
      ),
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: NotificationSettings(
          service: AccountNotifications('local-user', 'mock'),
          testing: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(calls, ['refresh']);
    final master = find.widgetWithText(SwitchListTile, 'Enable notifications');
    final daily = find.widgetWithText(SwitchListTile, 'Daily expense reminder');
    expect(tester.widget<SwitchListTile>(daily).onChanged, isNull);
    await tester.tap(master);
    await tester.pumpAndSettle();
    expect(calls.where((value) => value == 'request').length, 1);
    expect(tester.widget<SwitchListTile>(daily).onChanged, isNotNull);
    await tester.tap(master);
    await tester.pumpAndSettle();
    await tester.tap(master);
    await tester.pumpAndSettle();
    expect(calls.where((value) => value == 'request').length, 1);
  });

  test('a missing Android plugin leaves account flows usable', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const service = AccountNotifications('local-user', 'mock');
    expect(await service.call<Map>('status'), isNull);
    await AccountNotifications.clearAccount();
  });
}
