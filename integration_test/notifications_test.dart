import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:trackx/features/settings/notification_settings.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Android scopes preferences and delivers a branded preview', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final stamp = DateTime.now().microsecondsSinceEpoch;
      final first = AccountNotifications('notice-test-first-$stamp', 'mock');
      final second = AccountNotifications('notice-test-second-$stamp', 'mock');
      Future<void> setValue(
        AccountNotifications service,
        String key,
        Object value,
      ) async {
        final state = await service.call<Map>('save', {
          'key': key,
          'value': value,
        });
        expect(state?[key], value);
      }

      try {
        await first.call<void>('bind');
        final initial = await first.call<Map>('status');
        expect(initial?['enabled'], false);
        expect(initial?['details'], false);
        expect(initial?['private'], true);
        expect(initial?['dailyTime'], 1260);
        expect(
          initial?['allowed'],
          true,
          reason:
              'Grant notification permission to the disposable Testing emulator first.',
        );
        await setValue(first, 'enabled', true);
        await setValue(first, 'daily', true);
        await setValue(first, 'cashThreshold', 23456);
        expect(await first.call<bool>('preview', {'kind': 'daily'}), true);

        await second.call<void>('bind');
        expect(await first.call<Map>('status'), isNull);
        final fresh = await second.call<Map>('status');
        expect(fresh?['enabled'], false);
        expect(fresh?['cashThreshold'], 20000);
        expect(await second.call<bool>('preview', {'kind': 'daily'}), false);

        await first.call<void>('bind');
        expect((await first.call<Map>('status'))?['cashThreshold'], 23456);
        await setValue(first, 'enabled', false);
        expect(await first.call<bool>('preview', {'kind': 'daily'}), false);
      } finally {
        await AccountNotifications.clearAccount();
      }
    });
  });
}
