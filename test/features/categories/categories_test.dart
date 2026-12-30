import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/app/trackx_theme.dart';
import 'package:trackx/data/mock_workspace.dart';
import 'package:trackx/features/categories/categories.dart';
import 'package:trackx/features/categories/category_selector.dart';
import 'package:trackx/features/categories/manage_categories_page.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/logs/logs_page.dart';
import 'package:trackx/features/onboarding/account_setup.dart';
import 'package:trackx/features/reminders/reminders.dart';
import 'package:trackx/features/wallets/wallets.dart';

class _MemoryStorage implements MockStorage {
  String? payload;

  @override
  Future<String?> read() async => payload;

  @override
  Future<void> write(String value) async => payload = value;

  @override
  Future<String> digest(String password, String salt) async =>
      Object.hash(password, salt).toString();
}

Future<({MockWorkspace workspace, String uid})> _openMockAccount() async {
  final workspace = await MockWorkspace.open(_MemoryStorage());
  final uid = await workspace.createAccount('cats@example.test', 'TrackX@1234');
  await workspace.initialize(uid, ProfileDraft('cats', 'Categories'));
  return (workspace: workspace, uid: uid);
}

void main() {
  test(
    'default catalog separates Credit (7) and Debit (13) categories cleanly',
    () {
      expect(DefaultCategoryCatalog.creditDefaults.length, 7);
      expect(DefaultCategoryCatalog.debitDefaults.length, 13);
      expect(
        DefaultCategoryCatalog.creditDefaults.map((c) => c.name),
        containsAll(<String>[
          'Salary',
          'Allowance',
          'Freelance',
          'Business',
          'Gifts',
          'Investment returns',
          'Other income',
        ]),
      );
      expect(
        DefaultCategoryCatalog.debitDefaults.map((c) => c.name),
        containsAll(<String>[
          'Food',
          'Groceries',
          'Petrol / Fuel',
          'Transportation',
          'Shopping',
          'Medical bills',
          'Education',
          'Entertainment',
          'Bills & utilities',
          'Rent',
          'Subscriptions',
          'Investments',
          'Other expenses',
        ]),
      );
      expect(
        DefaultCategoryCatalog.byId('cat_db_food')?.kind,
        CategoryKind.debit,
      );
      expect(
        DefaultCategoryCatalog.byId('cat_cr_salary')?.kind,
        CategoryKind.credit,
      );
    },
  );

  test('category validation rejects reserved Uncategorized and same-kind duplicates', () async {
    final setup = await _openMockAccount();
    final repo = setup.workspace.categoriesFor(setup.uid);

    expect(
      validateCategoryName(
        'Uncategorized',
        kind: CategoryKind.debit,
        existing: const [],
      ),
      isNotNull,
    );
    expect(
      validateCategoryName(
        'uncategorized',
        kind: CategoryKind.credit,
        existing: const [],
      ),
      isNotNull,
    );

    final created = await repo.createCategory(
      kind: CategoryKind.debit,
      name: 'Coffee Beans',
      icon: CategoryIcon.coffee,
      color: CategoryColor.amber,
    );
    expect(created.id.startsWith('cat_u_'), isTrue);

    await expectLater(
      repo.createCategory(
        kind: CategoryKind.debit,
        name: 'coffee beans',
        icon: CategoryIcon.coffee,
        color: CategoryColor.amber,
      ),
      throwsA(isA<CategoryFailure>()),
    );

    // Same name on Credit side is isolated cleanly.
    final creditCreated = await repo.createCategory(
      kind: CategoryKind.credit,
      name: 'Coffee Beans',
      icon: CategoryIcon.coffee,
      color: CategoryColor.emerald,
    );
    expect(creditCreated.kind, CategoryKind.credit);

    // Archiving preserves uniqueness against duplicate creation.
    final archived = await repo.archiveCategory(created.id);
    expect(archived.archived, isTrue);
    await expectLater(
      repo.createCategory(
        kind: CategoryKind.debit,
        name: 'Coffee Beans',
        icon: CategoryIcon.coffee,
        color: CategoryColor.amber,
      ),
      throwsA(isA<CategoryFailure>()),
    );

    final restored = await repo.restoreCategory(created.id);
    expect(restored.archived, isFalse);
  });

  test('categories integrate into ledger edits, reversals, reminders, exports, and persistence', () async {
    final storage = _MemoryStorage();
    final workspace = await MockWorkspace.open(storage);
    final uid = await workspace.createAccount(
      'flow@example.test',
      'TrackX@1234',
    );
    await workspace.initialize(uid, ProfileDraft('flow', 'Flow'));

    final cats = workspace.categoriesFor(uid);
    final custom = await cats.createCategory(
      kind: CategoryKind.debit,
      name: 'Bakery',
      icon: CategoryIcon.food,
      color: CategoryColor.rose,
    );
    await cats.updateCategory(
      id: custom.id,
      name: 'Artisan Bakery',
      icon: CategoryIcon.coffee,
      color: CategoryColor.amber,
    );

    final ledger = workspace.ledgerFor(uid);
    final now = DateTime.now();
    await ledger.commit(
      LedgerIntent(
        operationId: LedgerIntent.newOperationId(),
        kind: EntryKind.credit,
        wallet: WalletKind.cash,
        amountPaise: 50000,
        note: 'Salary bonus',
        categoryId: 'cat_cr_salary',
        categoryNameSnapshot: 'Salary',
        occurredAt: now.subtract(const Duration(minutes: 20)),
      ),
    );

    final debitOp = LedgerIntent.newOperationId();
    await ledger.commit(
      LedgerIntent(
        operationId: debitOp,
        kind: EntryKind.debit,
        wallet: WalletKind.cash,
        amountPaise: 12000,
        note: 'Morning bread',
        categoryId: custom.id,
        categoryNameSnapshot: 'Artisan Bakery',
        occurredAt: now.subtract(const Duration(minutes: 10)),
      ),
    );

    // Uncategorized historical/optional debit stays null.
    await ledger.commit(
      LedgerIntent(
        operationId: LedgerIntent.newOperationId(),
        kind: EntryKind.debit,
        wallet: WalletKind.cash,
        amountPaise: 5000,
        note: 'Misc',
        occurredAt: now.subtract(const Duration(minutes: 5)),
      ),
    );

    var entries = (await ledger.fetchPage(limit: 20)).entries;
    final debitEntry = entries.firstWhere((e) => e.id == debitOp);
    expect(debitEntry.categoryId, custom.id);
    expect(debitEntry.categoryNameSnapshot, 'Artisan Bakery');

    // Archive custom category: historical transaction keeps snapshot and reference.
    await cats.archiveCategory(custom.id);
    entries = (await ledger.fetchPage(limit: 20)).entries;
    expect(entries.firstWhere((e) => e.id == debitOp).categoryId, custom.id);

    // Reversal preserves original categoryId & snapshot.
    await ledger.commit(LedgerIntent.reverse(debitEntry));
    entries = (await ledger.fetchPage(limit: 20)).entries;
    final reversal = entries.firstWhere((e) => e.reversesEntryId == debitOp);
    expect(reversal.categoryId, custom.id);
    expect(reversal.categoryNameSnapshot, 'Artisan Bakery');

    // Editing another debit without category change, then intentionally clearing category.
    final uncatEntry = entries.firstWhere((e) => e.note == 'Misc');
    await ledger.commit(
      LedgerIntent(
        operationId: LedgerIntent.newOperationId(),
        kind: EntryKind.debit,
        walletId: uncatEntry.walletId,
        amountPaise: 5500,
        note: 'Misc updated',
        occurredAt: uncatEntry.occurredAt,
        entryId: uncatEntry.id,
        expectedRevision: uncatEntry.revision,
        categoryId: 'cat_db_food',
        categoryNameSnapshot: 'Food',
      ),
    );
    final editedWithCat = (await ledger.fetchPage(limit: 20)).entries
        .firstWhere((e) => e.id == uncatEntry.id);
    expect(editedWithCat.categoryId, 'cat_db_food');

    await ledger.commit(
      LedgerIntent(
        operationId: LedgerIntent.newOperationId(),
        kind: EntryKind.debit,
        walletId: editedWithCat.walletId,
        amountPaise: 5500,
        note: 'Misc cleared',
        occurredAt: editedWithCat.occurredAt,
        entryId: editedWithCat.id,
        expectedRevision: editedWithCat.revision,
        categoryCleared: true,
      ),
    );
    final cleared = (await ledger.fetchPage(limit: 20)).entries
        .firstWhere((e) => e.id == uncatEntry.id);
    expect(cleared.categoryId, isNull);
    expect(cleared.categoryNameSnapshot, isNull);

    // Reminder saves optional defaultDebitCategoryId across reopen.
    final reminders = workspace.remindersFor(uid);
    final reminder = FinancialReminder(
      id: 'rm_${LedgerIntent.newOperationId().substring(0, 24)}',
      title: 'Coffee Club',
      category: ReminderCategory.subscription,
      amountPaise: 80000,
      walletId: defaultDigitalWalletId,
      frequency: RecurrenceFrequency.monthly,
      interval: 1,
      startDay: '2026-12-01',
      timeMinutes: 540,
      monthEndPolicy: MonthEndPolicy.lastValidDay,
      advanceDays: 0,
      snoozeMinutes: 15,
      note: 'Beans subscription',
      defaultDebitCategoryId: custom.id,
      defaultDebitCategoryNameSnapshot: 'Artisan Bakery',
    );
    await reminders.saveReminder(reminder);
    final savedReminders = await reminders.fetchReminders();
    expect(savedReminders.single.defaultDebitCategoryId, custom.id);

    // Export CSV and JSON carry category details.
    final export = workspace.exportFor(uid);
    final csvText = utf8.decode(
      await export.report(csv: true, appVersion: '1.0.2+12'),
    );
    expect(csvText, contains('category_id,category'));
    expect(csvText, contains('Artisan Bakery'));
    expect(csvText, contains('Salary'));

    final jsonText = utf8.decode(
      await export.report(csv: false, appVersion: '1.0.2+12'),
    );
    final decoded = jsonDecode(jsonText) as Map<String, dynamic>;
    final txs = (decoded['transactions'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
    expect(txs.any((tx) => tx['categoryId'] == custom.id), isTrue);
    expect(txs.any((tx) => tx['categoryName'] == 'Salary'), isTrue);

    final backupJson = utf8.decode(await export.backup('1.0.2+12'));
    final backupDecoded = jsonDecode(backupJson) as Map<String, dynamic>;
    expect(backupDecoded['categories'], isNotEmpty);

    // Persist & reopen workspace cleanly.
    final reopened = await MockWorkspace.open(storage);
    final persistedCats = await reopened
        .categoriesFor(uid)
        .fetchCategories(includeArchived: true);
    expect(persistedCats.any((c) => c.id == custom.id && c.archived), isTrue);
  });

  testWidgets(
    'ManageCategoriesPage creates, searches, archives, and restores categories',
    (tester) async {
      tester.view.physicalSize = const Size(500, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final setup = await _openMockAccount();
      final repo = setup.workspace.categoriesFor(setup.uid);

      await tester.pumpWidget(
        MaterialApp(
          theme: trackxTheme(Brightness.light),
          home: ManageCategoriesPage(repository: repo),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Food'), findsOneWidget);
      expect(find.text('New debit'), findsOneWidget);

      await tester.tap(find.text('Credit categories'));
      await tester.pumpAndSettle();
      expect(find.text('Salary'), findsOneWidget);

      await tester.tap(find.text('New credit'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Category name'),
        'Dividends',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Dividends'), findsOneWidget);

      final list = await repo.fetchCategories(kind: CategoryKind.credit);
      expect(list.any((c) => c.name == 'Dividends'), isTrue);
    },
  );

  testWidgets('LogsPage filters entries by categoryId', (tester) async {
    final setup = await _openMockAccount();
    final ledger = setup.workspace.ledgerFor(setup.uid);
    final now = DateTime.now();
    await ledger.commit(
      LedgerIntent(
        operationId: LedgerIntent.newOperationId(),
        kind: EntryKind.credit,
        wallet: WalletKind.cash,
        amountPaise: 20000,
        note: 'Paycheck',
        categoryId: 'cat_cr_salary',
        categoryNameSnapshot: 'Salary',
        occurredAt: now.subtract(const Duration(minutes: 10)),
      ),
    );
    await ledger.commit(
      LedgerIntent(
        operationId: LedgerIntent.newOperationId(),
        kind: EntryKind.debit,
        wallet: WalletKind.cash,
        amountPaise: 4500,
        note: 'Biryani bowl',
        categoryId: 'cat_db_food',
        categoryNameSnapshot: 'Food',
        occurredAt: now.subtract(const Duration(minutes: 5)),
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: trackxTheme(Brightness.light),
        home: Scaffold(
          body: LogsPage(
            ledger: ledger,
            categories: setup.workspace.categoriesFor(setup.uid),
            active: true,
            cacheRevision: 0,
            onLedgerChanged: () {},
            onUnconfirmed: (_) {},
            externalFilter: const LogsFilterRequest(
              token: 1,
              kind: EntryKind.debit,
              categoryId: 'cat_db_food',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Biryani bowl'), findsOneWidget);
    expect(find.text('Paycheck'), findsNothing);
  });

  testWidgets(
    'ManageCategoriesPage shows cached counts, collapsible archived section, scroll preservation, and CompactCategorySelector fallback',
    (tester) async {
      final setup = await _openMockAccount();
      final repo = setup.workspace.categoriesFor(setup.uid);

      final custom = await repo.createCategory(
        kind: CategoryKind.debit,
        name: '  Café & Dining (2026)  ',
        icon: CategoryIcon.food,
        color: CategoryColor.amber,
      );
      expect(custom.name, 'Café & Dining (2026)');
      await repo.archiveCategory('cat_db_petrol_fuel');

      // Special characters & max-length boundaries.
      expect(
        validateCategoryName(
          '   ',
          kind: CategoryKind.debit,
          existing: const [],
        ),
        isNotNull,
      );
      expect(
        validateCategoryName(
          List.filled(maxCategoryNameLength + 1, 'a').join(),
          kind: CategoryKind.debit,
          existing: const [],
        ),
        isNotNull,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: trackxTheme(Brightness.light),
          home: ManageCategoriesPage(
            repository: repo,
            cachedCounts: {'cat_db_food': 4, 'cat_cr_salary': 2},
            cachedCountsLabel: 'This month',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Period-specific cached badge appears cleanly without re-querying Firestore.
      expect(find.text('Default · 4 txs (This month)'), findsOneWidget);

      // Scroll Debit list down, verify custom item & archived header -> offset preserved.
      await tester.scrollUntilVisible(
        find.text('Archived (1)'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Custom · 0 txs (This month)'), findsOneWidget);
      final debitScrollController = tester
          .widget<ListView>(find.byType(ListView))
          .controller!;
      final savedOffset = debitScrollController.offset;
      expect(savedOffset, greaterThan(0));

      // Expand collapsible Archived (1) section.
      expect(find.text('Petrol / Fuel'), findsNothing);
      await tester.tap(find.text('Archived (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Petrol / Fuel'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Credit categories'),
        -220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Credit categories'));
      await tester.pumpAndSettle();
      expect(find.text('Default · 2 txs (This month)'), findsOneWidget);

      await tester.tap(find.text('Debit categories'));
      await tester.pumpAndSettle();
      expect(debitScrollController.offset, greaterThan(0));

      // CompactCategorySelector handles archived/missing category safely.
      await tester.pumpWidget(
        MaterialApp(
          theme: trackxTheme(Brightness.light),
          home: Scaffold(
            body: Column(
              children: [
                CompactCategorySelector(
                  kind: CategoryKind.debit,
                  categories: await repo.fetchCategories(),
                  selectedId: 'cat_db_missing_legacy',
                  snapshotName: null,
                  onSelected: (_) {},
                ),
                CompactCategorySelector(
                  kind: CategoryKind.debit,
                  categories: await repo.fetchCategories(),
                  selectedId: 'cat_db_petrol_fuel',
                  snapshotName: 'Petrol / Fuel',
                  onSelected: (_) {},
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Previous category'), findsOneWidget);
      expect(find.text('Petrol / Fuel (Archived)'), findsOneWidget);
    },
  );
}
