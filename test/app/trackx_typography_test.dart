import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/app/finance_widgets.dart';
import 'package:trackx/app/trackx_theme.dart';
import 'package:trackx/app/trackx_typography.dart';
import 'package:trackx/data/fake_repositories.dart';
import 'package:trackx/features/analytics/analytics_page.dart';
import 'package:trackx/features/home/home_view_model.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/ledger/ledger_dialog.dart';

class _LedgerFixture implements LedgerRepository {
  @override
  Future<void> commit(LedgerIntent intent) async {}

  @override
  Future<LedgerPage> fetchPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    int limit = 25,
  }) async => LedgerPage([
    LedgerEntry(
      id: 'fixture',
      kind: EntryKind.credit,
      wallet: WalletKind.cash,
      amountPaise: 123456,
      note: '',
      occurredAt: DateTime.now().subtract(const Duration(minutes: 2)),
      revision: 0,
      adjustmentDirection: 0,
    ),
  ], null);
}

void main() {
  void expectBundled(TextStyle? style) {
    expect(style?.fontFamily, TrackXTypography.family);
    expect(style?.fontFamilyFallback, TrackXTypography.fallbackFamilies);
  }

  test('both themes configure every text role and component', () {
    for (final brightness in Brightness.values) {
      final theme = trackxTheme(brightness);
      final text = theme.textTheme;
      final roles = [
        text.displayLarge,
        text.displayMedium,
        text.displaySmall,
        text.headlineLarge,
        text.headlineMedium,
        text.headlineSmall,
        text.titleLarge,
        text.titleMedium,
        text.titleSmall,
        text.bodyLarge,
        text.bodyMedium,
        text.bodySmall,
        text.labelLarge,
        text.labelMedium,
        text.labelSmall,
      ];
      for (final role in roles) {
        expectBundled(role);
      }
      expectBundled(theme.primaryTextTheme.headlineMedium);
      expect(text.headlineLarge?.fontSize, 36);
      expect(text.headlineLarge?.fontWeight, FontWeight.w600);
      expect(text.bodyLarge?.fontWeight, FontWeight.w400);
      expect(text.labelLarge?.fontWeight, FontWeight.w500);

      final nav = theme.navigationBarTheme.labelTextStyle!;
      expect(nav.resolve({WidgetState.selected})?.fontWeight, FontWeight.w700);
      for (final style in [
        nav.resolve({WidgetState.selected}),
        nav.resolve({}),
        theme.appBarTheme.titleTextStyle,
        theme.appBarTheme.toolbarTextStyle,
        theme.inputDecorationTheme.hintStyle,
        theme.inputDecorationTheme.labelStyle,
        theme.filledButtonTheme.style?.textStyle?.resolve({}),
        theme.outlinedButtonTheme.style?.textStyle?.resolve({}),
        theme.textButtonTheme.style?.textStyle?.resolve({}),
        theme.chipTheme.labelStyle,
        theme.segmentedButtonTheme.style?.textStyle?.resolve({}),
        theme.dialogTheme.titleTextStyle,
        theme.dialogTheme.contentTextStyle,
        theme.snackBarTheme.contentTextStyle,
        theme.listTileTheme.titleTextStyle,
        theme.listTileTheme.subtitleTextStyle,
        theme.dropdownMenuTheme.textStyle,
        theme.popupMenuTheme.textStyle,
        theme.tooltipTheme.textStyle,
      ]) {
        expectBundled(style);
      }
    }
  });

  testWidgets('large signed INR amounts keep the bundled font and can wrap', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        theme: trackxTheme(Brightness.light),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 175,
              child: DefaultTextStyle(
                style: const TextStyle(fontFamily: 'OEM handwritten'),
                child: const Column(
                  children: [
                    FinanceAmount(200000000),
                    FinanceAmount(100000000, signed: true),
                    FinanceAmount(-100000000, signed: true),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    for (final amount in [
      '₹20,00,000.00',
      '+₹10,00,000.00',
      '-₹10,00,000.00',
    ]) {
      final value = find.text(amount);
      final widget = tester.widget<Text>(value);
      expectBundled(widget.style);
      expect(
        widget.style?.fontFeatures,
        contains(const FontFeature.tabularFigures()),
      );
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: value, matching: find.byType(RichText)),
      );
      expect(paragraph.didExceedMaxLines, isFalse);
      expect(paragraph.textScaler.scale(16), 32);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a chart tooltip and transaction inputs use the same typography',
    (tester) async {
      final repo = _LedgerFixture();
      await tester.pumpWidget(
        MaterialApp(
          theme: trackxTheme(Brightness.light),
          home: Scaffold(
            body: AnalyticsPage(
              ledger: repo,
              home: const HomeViewModel(
                wallet: FakeWalletRepository(null),
                profile: FakeProfileRepository(null),
              ),
              active: true,
              cacheRevision: 0,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final maskedChart = tester.widget<BarChart>(find.byType(BarChart));
      final maskedGroup = maskedChart.data.barGroups.singleWhere(
        (group) => group.barRods.first.toY > 0,
      );
      final maskedTooltip = maskedChart.data.barTouchData.touchTooltipData
          .getTooltipItem(
            maskedGroup,
            maskedGroup.x,
            maskedGroup.barRods.first,
            0,
          )!;
      expect(maskedTooltip.text, 'Credit ₹ ••••.••');
      await tester.tap(find.byTooltip('Show balances'));
      await tester.pumpAndSettle();
      final chartFinder = find.byType(BarChart);
      final chartScroll = tester.widget<SingleChildScrollView>(
        find.ancestor(
          of: chartFinder,
          matching: find.byType(SingleChildScrollView),
        ),
      );
      expect(chartScroll.controller!.offset, greaterThan(0));
      expect(find.text('Scroll to explore all intervals'), findsOneWidget);
      final chart = tester.widget<BarChart>(chartFinder);
      expect(
        chart.data.barTouchData.touchTooltipData.fitInsideHorizontally,
        isTrue,
      );
      final group = chart.data.barGroups.singleWhere(
        (group) => group.barRods.first.toY > 0,
      );
      final tooltip = chart.data.barTouchData.touchTooltipData.getTooltipItem(
        group,
        group.x,
        group.barRods.first,
        0,
      )!;
      expect(tooltip.text, 'Credit ₹1,234.56');
      expectBundled(tooltip.textStyle);
      expect(
        tooltip.textStyle.fontFeatures,
        contains(const FontFeature.tabularFigures()),
      );
      expectBundled(tester.widget<Text>(find.text('Credit · left bar')).style);

      await tester.pumpWidget(
        MaterialApp(
          theme: trackxTheme(Brightness.light),
          home: Scaffold(
            body: LedgerDialog(
              kind: EntryKind.credit,
              repository: repo,
              onUnconfirmed: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final editable = tester.widgetList<EditableText>(
        find.byType(EditableText),
      );
      expect(editable, hasLength(2));
      for (final field in editable) {
        expectBundled(field.style);
      }
      expect(
        editable.first.style.fontFeatures,
        contains(const FontFeature.tabularFigures()),
      );
    },
  );

  test(
    'bundled Inter renders equal-width tabular digits and INR punctuation',
    () async {
      final loader = FontLoader(TrackXTypography.family)
        ..addFont(rootBundle.load('assets/fonts/Inter-Variable.ttf'));
      await loader.load();
      final style = TrackXTypography.financial(
        trackxTheme(Brightness.light).textTheme.headlineLarge!,
      );

      double width(String value) {
        final painter = TextPainter(
          text: TextSpan(text: value, style: style),
          textDirection: TextDirection.ltr,
        )..layout();
        final measured = painter.width;
        painter.dispose();
        return measured;
      }

      expect(width('₹11,111.11'), closeTo(width('₹88,888.88'), .02));
      expect(width('₹'), greaterThan(0));
      expect(width('+₹0.00'), greaterThan(width('₹0.00')));
      expect(width('-₹0.00'), greaterThan(width('₹0.00')));
    },
  );
}
