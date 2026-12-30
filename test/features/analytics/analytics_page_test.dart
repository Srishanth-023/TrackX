import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/app/trackx_theme.dart';
import 'package:trackx/core/firestore_requests.dart';
import 'package:trackx/data/fake_repositories.dart';
import 'package:trackx/features/analytics/analytics_page.dart';
import 'package:trackx/features/home/home_view_model.dart';
import 'package:trackx/features/ledger/ledger.dart';

class _CountingWallet extends FakeWalletRepository {
  _CountingWallet(super.balance);

  int reads = 0;

  @override
  Future<WalletBalance?> readBalance() async {
    reads++;
    return super.readBalance();
  }
}

class _TestLedger implements LedgerRepository {
  _TestLedger(this.entries);

  final List<LedgerEntry> entries;
  int reads = 0;

  @override
  Future<void> commit(LedgerIntent intent) async => throw UnimplementedError();

  @override
  Future<LedgerPage> fetchPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    int limit = 100,
  }) async {
    reads++;
    final filtered = entries
        .where(
          (entry) =>
              (start == null || !entry.occurredAt.isBefore(start)) &&
              (end == null || entry.occurredAt.isBefore(end)),
        )
        .toList();
    return LedgerPage(filtered, null);
  }
}

void main() {
  Widget wrap(
    Widget child, {
    Size size = const Size(393, 851),
    double textScale = 1,
  }) => MediaQuery(
    data: MediaQueryData(size: size, textScaler: TextScaler.linear(textScale)),
    child: MaterialApp(
      theme: trackxTheme(Brightness.light),
      home: Scaffold(body: child),
    ),
  );

  testWidgets('empty account retains dashboard structure and zero summaries', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrap(
        AnalyticsPage(
          ledger: _TestLedger(const []),
          home: const HomeViewModel(
            wallet: FakeWalletRepository(
              WalletBalance(cashPaise: 0, digitalPaise: 0),
            ),
            profile: FakeProfileRepository('Sam'),
          ),
          active: true,
          cacheRevision: 0,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('Show balances'), findsOneWidget);
    expect(find.text('₹0.00'), findsNothing);
    await tester.tap(find.byTooltip('Show balances'));
    await tester.pumpAndSettle();

    expect(find.text('₹0.00'), findsWidgets);
    expect(find.text('No credits or debits in this period.'), findsOneWidget);
    expect(find.text('Balance trend'), findsOneWidget);
    expect(find.text('No balance history yet.'), findsOneWidget);
    expect(find.text('Cash vs Digital'), findsOneWidget);
    expect(find.text('No wallet balances yet.'), findsOneWidget);
    expect(find.text('Spending by payment method'), findsOneWidget);
    expect(find.text('No spending in this period.'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Weekly'));
    await tester.pumpAndSettle();
    expect(find.text('No credits or debits in this period.'), findsOneWidget);
  });

  testWidgets(
    'populated account renders all four visualizations in order and handles single-wallet split',
    (tester) async {
      final now = DateTime.now().toUtc();
      final entries = [
        LedgerEntry(
          id: 'c1',
          kind: EntryKind.credit,
          wallet: WalletKind.cash,
          amountPaise: 30000,
          note: 'Allowance',
          occurredAt: now.subtract(const Duration(hours: 2)),
          revision: 0,
          adjustmentDirection: 0,
        ),
        LedgerEntry(
          id: 'd1',
          kind: EntryKind.debit,
          wallet: WalletKind.cash,
          amountPaise: 10000,
          note: 'Lunch',
          occurredAt: now.subtract(const Duration(hours: 1)),
          revision: 0,
          adjustmentDirection: 0,
        ),
        LedgerEntry(
          id: 't1',
          kind: EntryKind.transfer,
          wallet: WalletKind.cash,
          destination: WalletKind.digital,
          amountPaise: 5000,
          note: '',
          occurredAt: now.subtract(const Duration(minutes: 30)),
          revision: 0,
          adjustmentDirection: 0,
        ),
      ];
      await tester.pumpWidget(
        wrap(
          AnalyticsPage(
            ledger: _TestLedger(entries),
            home: const HomeViewModel(
              wallet: FakeWalletRepository(
                WalletBalance(cashPaise: 20000, digitalPaise: 0),
              ),
              profile: FakeProfileRepository('Sam'),
            ),
            active: true,
            cacheRevision: 0,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('₹200.00 · 100%'), findsNothing);
      await tester.tap(find.byTooltip('Show balances'));
      await tester.pumpAndSettle();

      expect(find.byType(BarChart), findsOneWidget);
      expect(find.byType(LineChart), findsOneWidget);
      expect(find.byType(PieChart), findsOneWidget);
      expect(find.text('100%'), findsNothing);
      expect(find.text('₹200.00 · 100%'), findsOneWidget);
      expect(find.text('₹100.00 · 100%'), findsOneWidget);
      expect(
        find.text('1 internal transfer excluded from cash flow.'),
        findsOneWidget,
      );

      final netY = tester.getTopLeft(find.text('Net flow')).dy;
      final cashFlowY = tester.getTopLeft(find.text('Cash flow')).dy;
      final trendY = tester.getTopLeft(find.text('Balance trend')).dy;
      final donutY = tester.getTopLeft(find.text('Cash vs Digital')).dy;
      final methodY = tester
          .getTopLeft(find.text('Spending by payment method'))
          .dy;
      expect(netY, lessThan(cashFlowY));
      expect(cashFlowY, lessThan(trendY));
      expect(trendY, lessThan(donutY));
      expect(donutY, lessThan(methodY));

      await tester.tap(find.widgetWithText(ChoiceChip, 'Daily'));
      await tester.pumpAndSettle();
      expect(find.byType(PieChart), findsOneWidget);
    },
  );

  testWidgets('analytics renders cleanly at 320dp and 2.0x text scale', (
    tester,
  ) async {
    final errors = <FlutterErrorDetails>[];
    final previous = FlutterError.onError;
    FlutterError.onError = errors.add;
    addTearDown(() => FlutterError.onError = previous);

    final now = DateTime.now().toUtc();
    await tester.pumpWidget(
      wrap(
        AnalyticsPage(
          ledger: _TestLedger([
            LedgerEntry(
              id: 'c1',
              kind: EntryKind.credit,
              wallet: WalletKind.cash,
              amountPaise: 50000,
              note: '',
              occurredAt: now.subtract(const Duration(hours: 1)),
              revision: 0,
              adjustmentDirection: 0,
            ),
            LedgerEntry(
              id: 'd1',
              kind: EntryKind.debit,
              wallet: WalletKind.digital,
              amountPaise: 12500,
              note: '',
              occurredAt: now.subtract(const Duration(minutes: 20)),
              revision: 0,
              adjustmentDirection: 0,
            ),
          ]),
          home: const HomeViewModel(
            wallet: FakeWalletRepository(
              WalletBalance(cashPaise: 50000, digitalPaise: 25000),
            ),
            profile: FakeProfileRepository('Sam'),
          ),
          active: true,
          cacheRevision: 0,
        ),
        size: const Size(320, 640),
        textScale: 2.0,
      ),
    );
    await tester.pumpAndSettle();
    expect(errors, isEmpty);
  });

  testWidgets('analytics caches periods and invalidates on cacheRevision', (
    tester,
  ) async {
    final ledger = _TestLedger(const []);
    final wallet = _CountingWallet(
      const WalletBalance(cashPaise: 1000, digitalPaise: 2000),
    );
    Widget buildPage(int revision) => wrap(
      AnalyticsPage(
        ledger: ledger,
        home: HomeViewModel(
          wallet: wallet,
          profile: const FakeProfileRepository('Sam'),
        ),
        active: true,
        cacheRevision: revision,
      ),
    );

    await tester.pumpWidget(buildPage(0));
    await tester.pumpAndSettle();
    expect(ledger.reads, 1);
    expect(wallet.reads, 1);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Daily'));
    await tester.pumpAndSettle();
    expect(ledger.reads, 2);
    expect(wallet.reads, 1); // balance reused across periods

    await tester.tap(find.widgetWithText(ChoiceChip, 'Overview'));
    await tester.pumpAndSettle();
    expect(ledger.reads, 2); // Overview hit report cache
    expect(wallet.reads, 1);

    await tester.pumpWidget(buildPage(1));
    await tester.pumpAndSettle();
    expect(ledger.reads, 3);
    expect(wallet.reads, 2);
  });

  testWidgets(
    'analytics keeps last loaded report with freshness message on Spark quota failure',
    (tester) async {
      final now = DateTime.now().toUtc();
      var failQuota = false;
      final ledger = _QuotaSwitchLedger(
        entries: [
          LedgerEntry(
            id: 'c1',
            kind: EntryKind.credit,
            wallet: WalletKind.cash,
            amountPaise: 5000,
            note: 'Cash in',
            occurredAt: now.subtract(const Duration(hours: 1)),
            revision: 0,
            adjustmentDirection: 0,
          ),
        ],
        shouldFail: () => failQuota,
      );
      await tester.pumpWidget(
        wrap(
          AnalyticsPage(
            ledger: ledger,
            home: const HomeViewModel(
              wallet: FakeWalletRepository(
                WalletBalance(cashPaise: 5000, digitalPaise: 0),
              ),
              profile: FakeProfileRepository('Sam'),
            ),
            active: true,
            cacheRevision: 0,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('₹50.00'), findsNothing);
      await tester.tap(find.byTooltip('Show balances'));
      await tester.pumpAndSettle();
      expect(find.text('₹50.00'), findsWidgets);

      failQuota = true;
      await tester.tap(find.byTooltip('Refresh report'));
      await tester.pumpAndSettle();
      expect(find.text(FirestoreIssue.limited.message), findsOneWidget);
      expect(
        find.text('Showing the last loaded report for this period.'),
        findsOneWidget,
      );
      expect(find.text('₹50.00'), findsWidgets);

      failQuota = false;
      await tester.tap(find.text('Refresh report'));
      await tester.pumpAndSettle();
      expect(find.text(FirestoreIssue.limited.message), findsNothing);
    },
  );
}

class _QuotaSwitchLedger extends _TestLedger {
  _QuotaSwitchLedger({
    required List<LedgerEntry> entries,
    required this.shouldFail,
  }) : super(entries);
  final bool Function() shouldFail;

  @override
  Future<LedgerPage> fetchPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    int limit = 100,
  }) async {
    if (shouldFail()) throw const FirestoreFailure(FirestoreIssue.limited);
    return super.fetchPage(start: start, end: end, after: after, limit: limit);
  }
}
