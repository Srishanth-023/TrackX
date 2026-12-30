import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/app/trackx_theme.dart';
import 'package:trackx/data/fake_repositories.dart';
import 'package:trackx/features/analytics/analytics_charts.dart';
import 'package:trackx/features/analytics/analytics_page.dart';
import 'package:trackx/features/analytics/cash_flow.dart';
import 'package:trackx/features/categories/categories.dart';
import 'package:trackx/features/home/home_view_model.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/wallets/wallets.dart';

class _TestLedger implements LedgerRepository {
  _TestLedger(this.entries);

  final List<LedgerEntry> entries;

  @override
  Future<void> commit(LedgerIntent intent) async => throw UnimplementedError();

  @override
  Future<LedgerPage> fetchPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    int limit = 100,
  }) async {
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

class _TestCategoryRepo implements CategoryRepository {
  _TestCategoryRepo(this.items);
  final List<TransactionCategory> items;

  @override
  Future<List<TransactionCategory>> fetchCategories({
    CategoryKind? kind,
    bool includeArchived = true,
  }) async => items
      .where(
        (c) =>
            (kind == null || c.kind == kind) &&
            (includeArchived || !c.archived),
      )
      .toList();

  @override
  Future<TransactionCategory> archiveCategory(String id) async =>
      throw UnimplementedError();

  @override
  Future<TransactionCategory> createCategory({
    required CategoryKind kind,
    required String name,
    required CategoryIcon icon,
    required CategoryColor color,
  }) async => throw UnimplementedError();

  @override
  Future<void> reorderCategories(
    CategoryKind kind,
    List<String> orderedIds,
  ) async => throw UnimplementedError();

  @override
  Future<TransactionCategory> restoreCategory(String id) async =>
      throw UnimplementedError();

  @override
  Future<TransactionCategory> updateCategory({
    required String id,
    required String name,
    required CategoryIcon icon,
    required CategoryColor color,
  }) async => throw UnimplementedError();
}

LedgerEntry _entry({
  required String id,
  required EntryKind kind,
  required int paise,
  required DateTime occurredAt,
  String walletId = 'cash',
  String? destinationId,
  String? categoryId,
  String? categoryNameSnapshot,
  String note = '',
  String? reversedByEntryId,
  String? reversesEntryId,
  int adjustmentDirection = 0,
}) => LedgerEntry(
  id: id,
  kind: kind,
  walletId: walletId,
  destinationId: destinationId,
  categoryId: categoryId,
  categoryNameSnapshot: categoryNameSnapshot,
  amountPaise: paise,
  adjustmentDirection: adjustmentDirection,
  note: note,
  occurredAt: occurredAt,
  revision: 0,
  reversedByEntryId: reversedByEntryId,
  reversesEntryId: reversesEntryId,
);

void main() {
  test('buildAnalyticsDetailReport reconciles integer-paise category totals, previous comparisons, and internal transfer exclusions', () {
    final now = DateTime.utc(2026, 12, 8, 12, 0);
    final window = reportWindow(ReportPeriod.monthly, now);
    final prevWindow = reportWindow(
      ReportPeriod.monthly,
      shiftReport(ReportPeriod.monthly, now, -1),
    );

    final customArchived = TransactionCategory(
      id: 'cat_u_archivedcafe',
      kind: CategoryKind.debit,
      name: 'Old Cafe',
      icon: CategoryIcon.coffee,
      color: CategoryColor.amber,
      sortOrder: 99,
      archived: true,
    );
    final registry = CategoryRegistry([
      ...DefaultCategoryCatalog.allDefaults,
      customArchived,
    ]);

    final entries = <LedgerEntry>[
      _entry(
        id: 'c1',
        kind: EntryKind.credit,
        paise: 100000,
        walletId: 'dw_bank',
        categoryId: 'cat_cr_salary',
        categoryNameSnapshot: 'Salary',
        occurredAt: window.start.add(const Duration(days: 1)),
      ),
      _entry(
        id: 'c2',
        kind: EntryKind.credit,
        paise: 25000,
        walletId: 'cash',
        occurredAt: window.start.add(const Duration(days: 2)),
      ),
      _entry(
        id: 'd1',
        kind: EntryKind.debit,
        paise: 40000,
        walletId: 'dw_bank',
        categoryId: 'cat_db_food',
        categoryNameSnapshot: 'Food',
        occurredAt: window.start.add(const Duration(days: 2)),
      ),
      _entry(
        id: 'd2',
        kind: EntryKind.debit,
        paise: 15000,
        walletId: 'cash',
        categoryId: customArchived.id,
        categoryNameSnapshot: 'Old Cafe',
        occurredAt: window.start.add(const Duration(days: 3)),
      ),
      _entry(
        id: 'd3',
        kind: EntryKind.debit,
        paise: 5000,
        walletId: 'cash',
        reversedByEntryId: 'r3',
        categoryId: 'cat_db_food',
        categoryNameSnapshot: 'Food',
        occurredAt: window.start.add(const Duration(days: 4)),
      ),
      _entry(
        id: 'r3',
        kind: EntryKind.reversal,
        paise: 5000,
        walletId: 'cash',
        adjustmentDirection: 1,
        reversesEntryId: 'd3',
        occurredAt: window.start.add(const Duration(days: 4, hours: 1)),
      ),
      _entry(
        id: 't1',
        kind: EntryKind.transfer,
        paise: 30000,
        walletId: 'dw_bank',
        destinationId: 'cash',
        occurredAt: window.start.add(const Duration(days: 5)),
      ),
    ];

    final prevEntries = <LedgerEntry>[
      _entry(
        id: 'pc1',
        kind: EntryKind.credit,
        paise: 100000,
        walletId: 'dw_bank',
        categoryId: 'cat_cr_salary',
        occurredAt: prevWindow.start.add(const Duration(days: 2)),
      ),
      _entry(
        id: 'pd1',
        kind: EntryKind.debit,
        paise: 50000,
        walletId: 'cash',
        categoryId: 'cat_db_food',
        occurredAt: prevWindow.start.add(const Duration(days: 3)),
      ),
    ];

    final report = buildAnalyticsDetailReport(
      ReportPeriod.monthly,
      window,
      entries,
      previousEntries: prevEntries,
      previousWindow: prevWindow,
      categories: registry,
      balance: const WalletBalance(
        cashPaise: 50000,
        schemaVersion: 2,
        digitalWallets: [
          DigitalWalletAccount(
            id: 'dw_bank',
            name: 'SBI',
            balancePaise: 150000,
          ),
        ],
      ),
    );

    // Internal transfer excluded from credit & debit totals.
    expect(report.creditSummary.totalPaise, 125000);
    expect(report.creditSummary.count, 2);
    expect(report.debitSummary.totalPaise, 55000); // reversed d3 excluded
    expect(report.debitSummary.count, 2);

    // Category sums reconcile exactly with Credit and Debit totals.
    final creditCatSum = report.creditSummary.categoryBreakdown.fold<int>(
      0,
      (sum, c) => sum + c.totalPaise,
    );
    final debitCatSum = report.debitSummary.categoryBreakdown.fold<int>(
      0,
      (sum, c) => sum + c.totalPaise,
    );
    expect(creditCatSum, report.creditSummary.totalPaise);
    expect(debitCatSum, report.debitSummary.totalPaise);

    // Uncategorized credit and archived debit appear accurately.
    expect(
      report.creditSummary.categoryBreakdown.any(
        (c) => c.isUncategorized && c.totalPaise == 25000,
      ),
      isTrue,
    );
    expect(
      report.debitSummary.categoryBreakdown.any(
        (c) => c.archived && c.name == 'Old Cafe' && c.totalPaise == 15000,
      ),
      isTrue,
    );

    // Previous comparison delta: 125000 vs 100000 -> +25%
    expect(
      report.creditSummary.previousComparison?.hasSufficientPreviousData,
      isTrue,
    );
    expect(
      report.creditSummary.previousComparison?.percentChange,
      closeTo(25.0, 0.01),
    );

    // Accounts summary preserves transfer count & balance breakdown.
    expect(report.internalTransferCount, 1);
    expect(report.internalTransferVolumePaise, 30000);
  });

  testWidgets(
    'AnalyticsPage navigates across Overview, Credit, Debit, and Accounts views and opens filtered Logs',
    (tester) async {
      tester.view.physicalSize = const Size(500, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final now = DateTime.now().subtract(const Duration(minutes: 10));
      final entries = <LedgerEntry>[
        _entry(
          id: '1',
          kind: EntryKind.credit,
          paise: 150000,
          walletId: 'digital',
          categoryId: 'cat_cr_salary',
          categoryNameSnapshot: 'Salary',
          occurredAt: now,
        ),
        _entry(
          id: '2',
          kind: EntryKind.debit,
          paise: 42000,
          walletId: 'cash',
          categoryId: 'cat_db_food',
          categoryNameSnapshot: 'Food',
          occurredAt: now.add(const Duration(minutes: 1)),
        ),
        _entry(
          id: '3',
          kind: EntryKind.transfer,
          paise: 25000,
          walletId: 'digital',
          destinationId: 'cash',
          occurredAt: now.add(const Duration(minutes: 2)),
        ),
      ];

      EntryKind? openedKind;
      String? openedCategoryId;
      await tester.pumpWidget(
        MaterialApp(
          theme: trackxTheme(Brightness.light),
          home: Scaffold(
            body: AnalyticsPage(
              ledger: _TestLedger(entries),
              home: const HomeViewModel(
                wallet: FakeWalletRepository(
                  WalletBalance(cashPaise: 60000, digitalPaise: 240000),
                ),
                profile: FakeProfileRepository(null),
              ),
              categories: _TestCategoryRepo(DefaultCategoryCatalog.allDefaults),
              active: true,
              cacheRevision: 0,
              onOpenLogs: ({kind, walletId, categoryId, range}) {
                openedKind = kind;
                openedCategoryId = categoryId;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Overview'), findsAtLeastNWidgets(1));
      expect(find.text('Credit'), findsOneWidget);
      expect(find.text('Debit'), findsOneWidget);
      expect(find.text('Accounts'), findsOneWidget);

      await tester.tap(find.text('Debit'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Food'), findsAtLeastNWidgets(1));

      await tester.scrollUntilVisible(
        find.text('Food').last,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Food').last);
      await tester.pumpAndSettle();
      expect(openedKind, EntryKind.debit);
      expect(openedCategoryId, 'cat_db_food');

      await tester.tap(find.text('Accounts'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Cash'), findsAtLeastNWidgets(1));
      expect(find.textContaining('Digital'), findsAtLeastNWidgets(1));
    },
  );

  testWidgets(
    'Analytics view switcher fits unclipped on 360dp and 2-pill filter bar filters Credit by wallet and category',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final now = DateTime.now().subtract(const Duration(minutes: 10));
      final entries = <LedgerEntry>[
        _entry(
          id: 'c1',
          kind: EntryKind.credit,
          paise: 100000,
          walletId: 'cash',
          categoryId: 'cat_cr_salary',
          categoryNameSnapshot: 'Salary',
          occurredAt: now,
        ),
        _entry(
          id: 'c2',
          kind: EntryKind.credit,
          paise: 50000,
          walletId: 'digital',
          categoryId: 'cat_cr_gifts',
          categoryNameSnapshot: 'Gifts',
          occurredAt: now.add(const Duration(minutes: 1)),
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: trackxTheme(Brightness.light),
          home: Scaffold(
            body: AnalyticsPage(
              ledger: _TestLedger(entries),
              home: const HomeViewModel(
                wallet: FakeWalletRepository(
                  WalletBalance(cashPaise: 100000, digitalPaise: 50000),
                ),
                profile: FakeProfileRepository(null),
              ),
              categories: _TestCategoryRepo(DefaultCategoryCatalog.allDefaults),
              active: true,
              cacheRevision: 0,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (final label in const ['Overview', 'Credit', 'Debit', 'Accounts']) {
        final tabFinder = label == 'Overview'
            ? find.text('Overview').last
            : find.text(label);
        final rect = tester.getRect(tabFinder);
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(360));
      }

      await tester.tap(find.text('Credit'));
      await tester.pumpAndSettle();
      expect(find.text('All wallets'), findsOneWidget);
      expect(find.text('All categories'), findsOneWidget);

      await tester.tap(find.text('All wallets'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cash').last);
      await tester.pumpAndSettle();
      expect(find.text('Cash'), findsAtLeastNWidgets(1));

      await tester.tap(find.text('All categories'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Gifts').last);
      await tester.pumpAndSettle();
      expect(find.text('Gifts'), findsAtLeastNWidgets(1));
    },
  );

  testWidgets(
    'AnalyticsPage renders cleanly in narrow dark mode with 2.0x text scaling',
    (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
          child: MaterialApp(
            theme: trackxTheme(Brightness.dark),
            home: Scaffold(
              body: AnalyticsPage(
                ledger: _TestLedger(const []),
                home: const HomeViewModel(
                  wallet: FakeWalletRepository(
                    WalletBalance(cashPaise: 0, digitalPaise: 0),
                  ),
                  profile: FakeProfileRepository(null),
                ),
                categories: _TestCategoryRepo(
                  DefaultCategoryCatalog.allDefaults,
                ),
                active: true,
                cacheRevision: 0,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Categories analytics view renders distribution & comparison charts, masks amounts by default, opens insights sheet, and reuses cached window without extra reads',
    (tester) async {
      final semantics = tester.ensureSemantics();

      final now = DateTime.now().toUtc();
      final lastMonth = shiftReport(ReportPeriod.monthly, now, -1);
      final ledger = _CountingLedger([
        _entry(
          id: 'd1',
          kind: EntryKind.debit,
          paise: 150000,
          categoryId: 'cat_db_food',
          categoryNameSnapshot: 'Food',
          note: 'Groceries & lunch',
          occurredAt: now.subtract(const Duration(hours: 2)),
        ),
        _entry(
          id: 'd2',
          kind: EntryKind.debit,
          paise: 50000,
          categoryId: 'cat_db_petrol_fuel',
          categoryNameSnapshot: 'Petrol / Fuel',
          note: 'Fuel',
          occurredAt: now.subtract(const Duration(hours: 1)),
        ),
        _entry(
          id: 'd_uncat',
          kind: EntryKind.debit,
          paise: 50000,
          note: 'Unassigned coffee',
          occurredAt: now.subtract(const Duration(minutes: 40)),
        ),
        _entry(
          id: 't_excl',
          kind: EntryKind.transfer,
          paise: 99900,
          destinationId: 'digital',
          occurredAt: now.subtract(const Duration(minutes: 20)),
        ),
        _entry(
          id: 'd_prev',
          kind: EntryKind.debit,
          paise: 100000,
          categoryId: 'cat_db_food',
          categoryNameSnapshot: 'Food',
          occurredAt: lastMonth,
        ),
        _entry(
          id: 'c1',
          kind: EntryKind.credit,
          paise: 400000,
          categoryId: 'cat_cr_salary',
          categoryNameSnapshot: 'Salary',
          occurredAt: now.subtract(const Duration(hours: 3)),
        ),
      ]);
      final catRepo = _CountingCategoryRepo(DefaultCategoryCatalog.allDefaults);

      ({EntryKind? kind, String? categoryId})? openedLogs;
      await tester.pumpWidget(
        MaterialApp(
          theme: trackxTheme(Brightness.light),
          home: Scaffold(
            body: AnalyticsPage(
              ledger: ledger,
              home: const HomeViewModel(
                wallet: FakeWalletRepository(
                  WalletBalance(cashPaise: 300000, digitalPaise: 0),
                ),
                profile: FakeProfileRepository('Sam'),
              ),
              categories: catRepo,
              initialPeriod: ReportPeriod.monthly.name,
              active: true,
              cacheRevision: 0,
              onOpenLogs: ({kind, walletId, categoryId, range}) {
                openedLogs = (kind: kind, categoryId: categoryId);
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final readsAfterInitialLoad = ledger.reads;
      final catReadsAfterInitialLoad = catRepo.reads;

      // Switch to Categories view — fetches previous period once and reuses current & categories cache.
      await tester.tap(find.text('Categories'));
      await tester.pumpAndSettle();
      expect(ledger.reads, readsAfterInitialLoad + 1);
      expect(catRepo.reads, catReadsAfterInitialLoad);
      final readsAfterCategories = ledger.reads;

      // Masked by default (Decision A2): amounts hidden, % share & category names visible.
      expect(find.textContaining('₹1,500.00'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('Balance hidden')), findsWidgets);
      expect(find.text('1 entry · 60.0%'), findsAtLeastNWidgets(1));
      expect(find.text('Food'), findsAtLeastNWidgets(1));
      expect(find.text('Uncategorized: 1 entry · 20.0%'), findsOneWidget);
      expect(find.byType(PieChart), findsOneWidget);

      // Reveal via header toggle -> exact INR amounts appear.
      await tester.tap(find.byTooltip('Show balances'));
      await tester.pumpAndSettle();
      expect(find.text('Total categorized expenditure'), findsOneWidget);
      expect(find.text('₹2,000.00'), findsOneWidget);
      expect(find.text('₹1,500.00'), findsAtLeastNWidgets(1));
      expect(find.text('+150% vs prev'), findsOneWidget);
      expect(find.text('+50% vs prev'), findsOneWidget);

      // Switch to Bar comparison chart.
      final outerScroll = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      );
      await tester.scrollUntilVisible(
        find.text('Compare'),
        150,
        scrollable: outerScroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Compare'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byType(CategoryComparisonBarChart),
        150,
        scrollable: outerScroll,
      );
      await tester.pumpAndSettle();
      expect(find.byType(CategoryComparisonBarChart), findsOneWidget);

      // Switch to Credit categories -> shows Salary ₹4,000.00 without Debit leak.
      await tester.scrollUntilVisible(
        find.text('Credit categories'),
        -200,
        scrollable: outerScroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Credit categories'));
      await tester.pumpAndSettle();
      expect(find.text('₹4,000.00'), findsAtLeastNWidgets(1));
      expect(find.text('Salary'), findsAtLeastNWidgets(1));

      // Switch to Debit tab and back to Categories -> zero extra reads (full window hit).
      await tester.scrollUntilVisible(
        find.text('Accounts'),
        -200,
        scrollable: outerScroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Debit').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Categories'));
      await tester.pumpAndSettle();
      expect(ledger.reads, readsAfterCategories);
      expect(catRepo.reads, catReadsAfterInitialLoad);

      // Inspect Food category insights sheet -> open filtered Logs.
      await tester.scrollUntilVisible(
        find.text('Debit categories'),
        150,
        scrollable: outerScroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Debit categories'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Ranked categories'),
        150,
        scrollable: outerScroll,
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('1 entry · 60.0%'),
        150,
        scrollable: outerScroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('1 entry · 60.0%').last);
      await tester.pumpAndSettle();

      expect(find.text('Average amount'), findsOneWidget);
      expect(find.text('Spending trend'), findsOneWidget);
      expect(find.text('Groceries & lunch'), findsOneWidget);
      expect(find.text('View in Logs'), findsOneWidget);

      await tester.tap(find.text('View in Logs'));
      await tester.pumpAndSettle();
      expect(openedLogs, (kind: EntryKind.debit, categoryId: 'cat_db_food'));
      semantics.dispose();
    },
  );
}

class _CountingLedger extends _TestLedger {
  _CountingLedger(super.entries);
  int reads = 0;

  @override
  Future<LedgerPage> fetchPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    int limit = 100,
  }) {
    reads++;
    return super.fetchPage(start: start, end: end, after: after, limit: limit);
  }
}

class _CountingCategoryRepo extends _TestCategoryRepo {
  _CountingCategoryRepo(super.items);
  int reads = 0;

  @override
  Future<List<TransactionCategory>> fetchCategories({
    CategoryKind? kind,
    bool includeArchived = true,
  }) {
    reads++;
    return super.fetchCategories(kind: kind, includeArchived: includeArchived);
  }
}
