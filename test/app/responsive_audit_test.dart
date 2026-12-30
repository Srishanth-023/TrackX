import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/app/app_dependencies.dart';
import 'package:trackx/app/app_shell.dart';
import 'package:trackx/app/trackx_theme.dart';
import 'package:trackx/data/fake_repositories.dart';
import 'package:trackx/features/home/home_view_model.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/onboarding/account_setup.dart';

final _longNote = List.filled(20, 'Long note ').join().trimRight();

class _Ledger implements LedgerRepository {
  @override
  Future<void> commit(LedgerIntent intent) async {}

  @override
  Future<LedgerPage> fetchPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    int limit = 100,
  }) async {
    final entry = LedgerEntry(
      id: 'fixture',
      kind: EntryKind.credit,
      wallet: WalletKind.cash,
      amountPaise: maxWalletPaise,
      note: _longNote,
      occurredAt: DateTime.now().subtract(const Duration(minutes: 1)),
      revision: 0,
      adjustmentDirection: 0,
    );
    return LedgerPage([entry], null);
  }
}

void main() {
  for (final width in [320.0, 360.0, 393.0, 412.0, 480.0, 600.0]) {
    for (final scale in [1.0, 1.3, 1.5, 2.0]) {
      testWidgets(
        'financial routes at ${width.toInt()}dp and ${(scale * 100).round()}%',
        (tester) async {
          tester.view.physicalSize = Size(width, width < 360 ? 640 : 820);
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetViewInsets);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

          final username = List.filled(40, 'W').join();
          final nickname = List.filled(40, 'M').join();
          await tester.pumpWidget(
            MaterialApp(
              theme: trackxTheme(Brightness.light),
              home: AppShell(
                dependencies: AppDependencies(
                  home: HomeViewModel(
                    wallet: const FakeWalletRepository(
                      WalletBalance(
                        cashPaise: maxWalletPaise,
                        digitalPaise: maxWalletPaise,
                      ),
                    ),
                    profile: FakeProfileRepository(nickname),
                  ),
                  hasSampleData: false,
                ),
                ledger: _Ledger(),
                appearance: ThemeMode.light,
                onAppearance: (_) {},
                readProfile: () async => ProfileDraft(username, nickname),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final reveal = find.byTooltip('Show balances');
          final homeScroll = find.descendant(
            of: find.byKey(const PageStorageKey<String>('home')),
            matching: find.byType(Scrollable),
          );
          await tester.scrollUntilVisible(reveal, 100, scrollable: homeScroll);
          await tester.pumpAndSettle();
          if (reveal.hitTestable().evaluate().isEmpty) {
            await tester.drag(homeScroll, const Offset(0, -120));
            await tester.pumpAndSettle();
          }
          await tester.tap(reveal.hitTestable());
          await tester.pumpAndSettle();
          final total = find.text('₹20,00,000.00');
          await tester.scrollUntilVisible(
            total,
            100,
            scrollable: find.descendant(
              of: find.byKey(const PageStorageKey<String>('home')),
              matching: find.byType(Scrollable),
            ),
          );
          await tester.pumpAndSettle();
          expect(total.hitTestable(), findsOneWidget);
          expect(tester.takeException(), isNull);

          Future<void> select(String tab) async {
            await tester.tap(find.widgetWithText(NavigationDestination, tab));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
          }

          final debit = find
              .widgetWithText(FilledButton, 'Debit')
              .hitTestable();
          expect(debit, findsOneWidget);
          await tester.tap(debit);
          await tester.pumpAndSettle();
          tester.view.viewInsets = const FakeViewPadding(bottom: 240);
          await tester.pumpAndSettle();
          expect(
            find.widgetWithText(FilledButton, 'Save').hitTestable(),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
          await tester.tap(
            find.widgetWithText(TextButton, 'Cancel').hitTestable(),
          );
          await tester.pumpAndSettle();
          tester.view.resetViewInsets();

          final transfer = find.widgetWithText(OutlinedButton, 'Transfer');
          await tester.scrollUntilVisible(
            transfer,
            100,
            scrollable: find.descendant(
              of: find.byKey(const PageStorageKey<String>('home')),
              matching: find.byType(Scrollable),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(transfer.hitTestable());
          await tester.pumpAndSettle();
          tester.view.viewInsets = const FakeViewPadding(bottom: 240);
          await tester.pumpAndSettle();
          expect(
            find.widgetWithText(FilledButton, 'Confirm transfer').hitTestable(),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
          await tester.tap(
            find.widgetWithText(TextButton, 'Cancel').hitTestable(),
          );
          await tester.pumpAndSettle();
          tester.view.resetViewInsets();

          await select('Analytics');
          expect(find.text('Yearly'), findsWidgets);
          final categoriesView = find.text('Categories').last;
          await Scrollable.ensureVisible(
            tester.element(categoriesView),
            alignment: .35,
          );
          await tester.pumpAndSettle();
          await tester.tap(categoriesView.hitTestable());
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final overviewTab = find.text('Overview').first;
          await Scrollable.ensureVisible(
            tester.element(overviewTab),
            alignment: .35,
          );
          await tester.pumpAndSettle();
          await tester.tap(overviewTab.hitTestable());
          await tester.pumpAndSettle();
          final weekly = find.widgetWithText(ChoiceChip, 'Weekly');
          await Scrollable.ensureVisible(
            tester.element(weekly),
            alignment: .35,
          );
          await tester.pumpAndSettle();
          await tester.tap(weekly.hitTestable());
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await select('Logs');
          final note = find.text(_longNote);
          await tester.scrollUntilVisible(
            note,
            100,
            scrollable: find.descendant(
              of: find.byKey(const PageStorageKey<String>('logs')),
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is Scrollable &&
                    widget.axisDirection == AxisDirection.down,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(note, findsOneWidget);
          await tester.tap(note.hitTestable());
          await tester.pumpAndSettle();
          final sheet = find.byType(BottomSheet);
          expect(
            find.descendant(of: sheet, matching: find.text(_longNote)),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
          await tester.tap(
            find.widgetWithText(TextButton, 'Close').hitTestable(),
          );
          await tester.pumpAndSettle();
          await select('Settings');
          expect(find.text(username), findsOneWidget);
          expect(find.text(nickname), findsOneWidget);
          await tester.scrollUntilVisible(
            find.text('About & legal'),
            200,
            maxScrolls: 80,
            scrollable: find.descendant(
              of: find.byKey(const PageStorageKey<String>('settings')),
              matching: find.byType(Scrollable),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('Support & legal'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
