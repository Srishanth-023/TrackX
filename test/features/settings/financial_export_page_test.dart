import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/app/trackx_theme.dart';
import 'package:trackx/app/trackx_typography.dart';
import 'package:trackx/core/reporting_time.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/settings/financial_export.dart';
import 'package:trackx/features/settings/financial_export_page.dart';

class _Ledger implements LedgerRepository {
  @override
  Future<void> commit(LedgerIntent intent) async =>
      fail('Export wrote to ledger');

  @override
  Future<LedgerPage> fetchPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    int limit = 100,
  }) async => LedgerPage([], null);
}

void main() {
  const channel = MethodChannel('trackx/financial-files');
  late FinancialExport source;

  setUp(() {
    source = FinancialExport(
      identity: (realm: 'mock', uid: 'fixture'),
      isCurrentAccount: () => true,
      ledger: _Ledger(),
      readState: () async => (
        username: 'fixture',
        nickname: 'Fixture',
        cashPaise: 0,
        digitalPaise: 0,
        revision: 0,
        lastOperationId: '',
        profileStamp: 'unchanged',
        walletStamp: 'unchanged',
      ),
      readReceipts: () async => [],
    );
  });

  Future<void> open(
    WidgetTester tester,
    Future<Object?> Function(MethodCall) handler, {
    Size size = const Size(393, 851),
    double textScale = 1,
    bool androidInsets = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    if (androidInsets) {
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
      addTearDown(tester.view.resetPadding);
    }
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, handler);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      MaterialApp(
        theme: trackxTheme(Brightness.light),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: FinancialExportPage(source: source, appVersion: '0.1.1+5'),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final visible = find.text(label).hitTestable();
    final target = visible.evaluate().isNotEmpty
        ? visible.first
        : find.text(label);
    if (target.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        target,
        200,
        scrollable: find.byType(Scrollable).first,
      );
    }
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('the main export and backup controls fit a phone screen', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final font = FontLoader(TrackXTypography.family)
        ..addFont(rootBundle.load('assets/fonts/Inter-Variable.ttf'));
      await font.load();
    });

    await open(
      tester,
      (call) async => call.method == 'encryptionAvailable',
      size: const Size(360, 720),
      androidInsets: true,
    );

    void expectSingleScreen() {
      final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
      expect(scroll.position.axisDirection, AxisDirection.down);
      expect(scroll.position.maxScrollExtent, 0);
      for (final label in [
        'Reporting period',
        'Transaction type',
        'Export transaction report',
        'Create encrypted backup',
        'Inspect backup',
      ]) {
        expect(find.text(label).hitTestable(), findsOneWidget);
      }
    }

    final csv = find.widgetWithText(OutlinedButton, 'CSV');
    final json = find.widgetWithText(OutlinedButton, 'JSON');
    expect(tester.getSize(csv), tester.getSize(json));
    expect(tester.getTopLeft(csv).dy, tester.getTopLeft(json).dy);
    expect(tester.getSize(csv).height, greaterThanOrEqualTo(48));
    expect(find.text('Spreadsheet-compatible report'), findsNothing);
    expect(find.text('Structured transaction data'), findsNothing);
    expectSingleScreen();

    await tap(tester, 'Complete history');
    await tap(tester, 'Custom date range');
    expect(find.text('Start date').hitTestable(), findsOneWidget);
    expect(find.text('End date').hitTestable(), findsOneWidget);
    expectSingleScreen();

    await tap(tester, 'Custom date range');
    await tap(tester, 'Complete history');
    tester.view.physicalSize = const Size(320, 640);
    await tester.pumpAndSettle();
    expectSingleScreen();

    tester.view.physicalSize = const Size(393, 851);
    await tester.pumpAndSettle();
    expectSingleScreen();
    final cards = find.byType(Card);
    expect(cards, findsNWidgets(2));
    final reportRect = tester.getRect(cards.at(0));
    final backupRect = tester.getRect(cards.at(1));
    expect(backupRect.bottom, closeTo(851 - 24 - TrackXSpace.m, 1.0));
    expect(reportRect.height, greaterThan(400));
    expect(backupRect.height, greaterThan(190));
    final exportBtn = find.widgetWithText(
      FilledButton,
      'Export transaction report',
    );
    expect(
      tester.getRect(exportBtn).bottom,
      closeTo(reportRect.bottom - TrackXSpace.l, 2.0),
    );
    final inspectBtn = find.widgetWithText(OutlinedButton, 'Inspect backup');
    expect(
      tester.getRect(inspectBtn).bottom,
      closeTo(backupRect.bottom - TrackXSpace.l, 2.0),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('report selectors feed JSON filters and save verified CSV', (
    tester,
  ) async {
    final saved = <String, String>{};
    var format = '';
    await open(tester, (call) async {
      switch (call.method) {
        case 'encryptionAvailable':
          return true;
        case 'chooseDestination':
          format = call.arguments['format'] as String;
          return true;
        case 'writeSelected':
          saved[format] = utf8.decode(call.arguments['bytes'] as Uint8List);
          return true;
        case 'discardDestination':
          return null;
        default:
          fail('Unexpected file call: ${call.method}');
      }
    });

    await tap(tester, 'Complete history');
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    await tap(tester, 'Current month');
    await tap(tester, 'All types');
    expect(find.text('Credit'), findsOneWidget);
    expect(find.text('Debit'), findsOneWidget);
    expect(find.text('Balance adjustment'), findsOneWidget);
    await tap(tester, 'Internal transfer');
    await tap(tester, 'JSON');
    await tap(tester, 'Export transaction report');
    await tap(tester, 'Continue');
    expect(find.text('Report saved and verified.'), findsOneWidget);
    final report = jsonDecode(saved['json']!) as Map<String, dynamic>;
    expect(report['appVersion'], '0.1.1+5');
    expect(report['filter']['kind'], 'transfer');
    final now = reportingTime(DateTime.now());
    expect(
      report['filter']['fromInclusive'],
      reportingDate(now.year, now.month, 1).toUtc().toIso8601String(),
    );
    expect(
      report['filter']['toExclusive'],
      reportingDate(now.year, now.month + 1, 1).toUtc().toIso8601String(),
    );

    await tap(tester, 'CSV');
    await tap(tester, 'Export transaction report');
    await tap(tester, 'Continue');
    expect(saved['csv'], startsWith('id,'));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'custom dates and cancellation remain usable at 320dp and 2x text',
    (tester) async {
      var pickerCalls = 0;
      await open(
        tester,
        (call) async {
          if (call.method == 'encryptionAvailable') return false;
          pickerCalls++;
          return false;
        },
        size: const Size(320, 640),
        textScale: 2,
      );

      await tap(tester, 'Complete history');
      await tap(tester, 'Custom date range');
      expect(find.text('Start date'), findsOneWidget);
      expect(find.text('End date'), findsOneWidget);
      await tap(tester, 'Start date');
      expect(find.text('Choose start date'), findsOneWidget);
      await tap(tester, 'Cancel');
      await tap(tester, 'Export transaction report');
      expect(
        find.text('Choose both a start date and an end date.'),
        findsOneWidget,
      );
      expect(pickerCalls, 0);

      await tester.drag(find.byType(Scrollable).first, const Offset(0, 700));
      await tester.pumpAndSettle();
      await tap(tester, 'Custom date range');
      await tap(tester, 'Current year');
      await tap(tester, 'CSV');
      await tap(tester, 'Export transaction report');
      await tap(tester, 'Continue');
      expect(find.text('Report export cancelled.'), findsOneWidget);
      expect(pickerCalls, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'backup actions verify encrypted bytes and recover from a wrong passphrase',
    (tester) async {
      final stored = Uint8List.fromList([1, 2, 3]);
      Uint8List? backup;
      final picker = Completer<bool>();
      const passphrase = 'a test passphrase';
      var choiceCount = 0;
      await open(tester, (call) async {
        switch (call.method) {
          case 'encryptionAvailable':
            return true;
          case 'seal':
            backup = call.arguments['bytes'] as Uint8List;
            return stored;
          case 'unseal':
            if (call.arguments['password'] != passphrase) {
              throw PlatformException(code: 'financial-file');
            }
            expect(call.arguments['bytes'], orderedEquals(stored));
            return backup;
          case 'chooseBackup':
            return stored;
          case 'chooseDestination':
            choiceCount++;
            expect(call.arguments['format'], 'txbk');
            return picker.future;
          case 'writeSelected':
            expect(call.arguments['bytes'], orderedEquals(stored));
            return true;
          case 'discardDestination':
            return null;
          default:
            fail('Unexpected file call: ${call.method}');
        }
      });

      await tap(tester, 'Create encrypted backup');
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Passphrase'),
        passphrase,
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Confirm passphrase'),
        passphrase,
      );
      await tap(tester, 'Continue');
      expect(find.text('Choose where to save the file…'), findsOneWidget);
      final inspect = find.widgetWithText(OutlinedButton, 'Inspect backup');
      expect(tester.widget<OutlinedButton>(inspect).onPressed, isNull);
      picker.complete(true);
      await tester.pumpAndSettle();
      expect(choiceCount, 1);
      expect(find.text('Encrypted backup saved and verified.'), findsOneWidget);

      await tap(tester, 'Inspect backup');
      await tester.enterText(
        find.byType(TextFormField),
        'wrong but long enough',
      );
      await tap(tester, 'Continue');
      expect(find.textContaining('Check the passphrase'), findsOneWidget);
      await tap(tester, 'Inspect backup');
      await tester.enterText(find.byType(TextFormField), passphrase);
      await tap(tester, 'Continue');
      expect(find.text('Verified backup'), findsOneWidget);
      expect(
        find.textContaining('Backup inspection is read-only'),
        findsOneWidget,
      );
      await tap(tester, 'Done');
      expect(find.text('Backup verified.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
