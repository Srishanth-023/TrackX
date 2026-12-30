import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/core/firestore_requests.dart';
import 'package:trackx/data/fake_repositories.dart';
import 'package:trackx/features/home/home_page.dart';
import 'package:trackx/features/home/home_view_model.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/wallets/wallets.dart';

class _RetryWallet implements WalletRepository {
  final firstRead = Completer<WalletBalance?>();
  int reads = 0;

  @override
  Future<WalletBalance?> readBalance() async {
    if (++reads == 1) return firstRead.future;
    return const WalletBalance(cashPaise: 100, digitalPaise: 50);
  }
}

class _UnconfirmedLedger implements LedgerRepository {
  final attempts = <LedgerIntent>[];
  final firstResponse = Completer<void>();

  @override
  Future<void> commit(LedgerIntent intent) async {
    attempts.add(intent);
    if (attempts.length == 1) {
      await firstResponse.future;
    }
  }

  @override
  Future<LedgerPage> fetchPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    int limit = 100,
  }) async => const LedgerPage([], null);
}

void main() {
  testWidgets('Home starts private and remembers an explicit account choice', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final states = <String, bool>{};
    const channel = MethodChannel('trackx/transaction-preferences');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map;
      final uid = args['uid'] as String;
      if (call.method == 'readBalanceVisibility') return states[uid];
      if (call.method == 'writeBalanceVisibility') {
        states[uid] = args['visible'] as bool;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Widget screen(String uid) => MaterialApp(
      home: Scaffold(
        body: HomePage(
          key: ValueKey(uid),
          visibilityScope: (scope: 'mock', uid: uid),
          viewModel: const HomeViewModel(
            wallet: FakeWalletRepository(
              WalletBalance(cashPaise: 12550, digitalPaise: 3200),
            ),
            profile: FakeProfileRepository('Sam'),
          ),
          hasSampleData: false,
        ),
      ),
    );
    await tester.pumpWidget(screen('a'));
    await tester.pumpAndSettle();
    expect(find.text('₹157.50'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('Balance hidden')), findsWidgets);
    await tester.tap(find.byTooltip('Show balances'));
    await tester.pumpAndSettle();
    expect(find.text('₹157.50'), findsOneWidget);
    await tester.pumpWidget(screen('b'));
    await tester.pumpAndSettle();
    expect(find.text('₹157.50'), findsNothing);
    await tester.pumpWidget(screen('a'));
    await tester.pumpAndSettle();
    expect(find.text('₹157.50'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('new entries start blank and consecutive actions stay tappable', (
    tester,
  ) async {
    final ledger = _UnconfirmedLedger();
    ledger.firstResponse.complete();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: NavigationBar(
            destinations: const [
              NavigationDestination(icon: Icon(Icons.home), label: 'Home'),
              NavigationDestination(
                icon: Icon(Icons.settings),
                label: 'Settings',
              ),
            ],
          ),
          body: HomePage(
            viewModel: const HomeViewModel(
              wallet: FakeWalletRepository(
                WalletBalance(cashPaise: 12550, digitalPaise: 3200),
              ),
              profile: FakeProfileRepository('Sam'),
            ),
            hasSampleData: false,
            ledger: ledger,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final amount = find.widgetWithText(TextFormField, 'Amount');
    final credit = find.widgetWithText(FilledButton, 'Credit');
    final debit = find.widgetWithText(FilledButton, 'Debit');
    final save = find.widgetWithText(FilledButton, 'Save');
    await tester.tap(credit);
    await tester.pumpAndSettle();
    expect(tester.widget<TextFormField>(amount).controller!.text, isEmpty);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Select a wallet.'), findsOneWidget);
    expect(ledger.attempts, isEmpty);
    await tester.enterText(amount, '10.50');
    await tester.tap(
      find.descendant(
        of: find.byType(SegmentedButton<String>),
        matching: find.text('Cash'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Select a wallet.'), findsNothing);
    await tester.tap(save);
    await tester.pumpAndSettle();

    expect(find.text('Transaction saved.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Transaction saved.'), findsNothing);
    expect(find.text('Undo'), findsNothing);
    expect(debit.hitTestable(), findsOneWidget);
    await tester.tap(debit);
    await tester.pumpAndSettle();
    expect(tester.widget<TextFormField>(amount).controller!.text, isEmpty);
    expect(ledger.attempts.single.amountPaise, 1050);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    final edit = find.byTooltip('Edit Cash balance');
    await tester.ensureVisible(edit);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    final adjustment = find.widgetWithText(TextFormField, 'New balance');
    expect(tester.widget<TextFormField>(adjustment).controller!.text, '125.50');
  });

  testWidgets('the Undo snackbar reverses the latest exact transaction', (
    tester,
  ) async {
    final ledger = _UnconfirmedLedger()..firstResponse.complete();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: NavigationBar(
            destinations: const [
              NavigationDestination(icon: Icon(Icons.home), label: 'Home'),
              NavigationDestination(icon: Icon(Icons.list), label: 'Logs'),
            ],
          ),
          body: HomePage(
            viewModel: const HomeViewModel(
              wallet: FakeWalletRepository(
                WalletBalance(cashPaise: 12550, digitalPaise: 3200),
              ),
              profile: FakeProfileRepository('Sam'),
            ),
            hasSampleData: false,
            ledger: ledger,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> credit(String value) async {
      await tester.tap(
        find.widgetWithText(FilledButton, 'Credit').hitTestable(),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Amount'),
        value,
      );
      await tester.tap(
        find.descendant(
          of: find.byType(SegmentedButton<String>),
          matching: find.text('Cash'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
    }

    await credit('1.10');
    await credit('2.01');
    expect(find.text('Credited to Cash.'), findsOneWidget);
    final notice = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(notice.duration, const Duration(seconds: 4));
    final saved = ledger.attempts.last;
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(ledger.attempts, hasLength(3));
    final reversal = ledger.attempts.last;
    expect(reversal.isReversal, isTrue);
    expect(reversal.entryId, saved.operationId);
    expect(reversal.expectedRevision, 0);
    expect(reversal.amountPaise, 201);
    expect(find.text('Transaction reversed.'), findsOneWidget);
  });

  testWidgets('transaction save stays reachable above the keyboard', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomePage(
            viewModel: HomeViewModel(
              wallet: const FakeWalletRepository(
                WalletBalance(cashPaise: 0, digitalPaise: 0),
              ),
              profile: const FakeProfileRepository('Sam'),
            ),
            hasSampleData: false,
            ledger: _UnconfirmedLedger(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Credit'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(FilledButton, 'Save').hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a failed balance read leaves the exact retry accessible', (
    tester,
  ) async {
    final wallet = _RetryWallet();
    wallet.firstRead.complete(
      const WalletBalance(cashPaise: 100, digitalPaise: 50),
    );
    final ledger = _UnconfirmedLedger();
    var revision = 0;
    Future<void> render() => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomePage(
            viewModel: HomeViewModel(
              wallet: revision == 0 ? wallet : _RetryWallet(),
              profile: const FakeProfileRepository(null),
            ),
            hasSampleData: false,
            ledger: ledger,
            refreshRevision: revision,
          ),
        ),
      ),
    );
    await render();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Credit'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Amount'),
      '1.00',
    );
    await tester.tap(
      find.descendant(
        of: find.byType(SegmentedButton<String>),
        matching: find.text('Cash'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.tap(find.text('Save'));
    expect(ledger.attempts, hasLength(1));
    ledger.firstResponse.completeError(
      const LedgerFailure('Connection interrupted.', uncertain: true),
    );
    await tester.pumpAndSettle();
    expect(find.text('Connection interrupted.'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    revision++;
    await render();
    final page = tester.widget<HomePage>(find.byType(HomePage));
    (page.viewModel.wallet as _RetryWallet).firstRead.completeError(
      const LedgerFailure('Balances temporarily inaccessible.'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Balances are unavailable.'), findsOneWidget);
    await tester.tap(find.text('Check transaction status'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(ledger.attempts, hasLength(2));
    expect(ledger.attempts.last, same(ledger.attempts.first));
  });

  testWidgets(
    'Home distinguishes loading, read failure, and successful retry',
    (tester) async {
      final wallet = _RetryWallet();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomePage(
              viewModel: HomeViewModel(
                wallet: wallet,
                profile: const FakeProfileRepository(null),
              ),
              hasSampleData: false,
            ),
          ),
        ),
      );
      expect(find.bySemanticsLabel('Loading balances'), findsOneWidget);

      wallet.firstRead.completeError(StateError('Internal repository error'));
      await tester.pumpAndSettle();
      expect(find.text('Balances are unavailable.'), findsOneWidget);
      expect(find.textContaining('Internal repository error'), findsNothing);

      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(wallet.reads, 2);
      await tester.tap(find.byTooltip('Show balances'));
      await tester.pumpAndSettle();
      expect(find.text('₹1.50'), findsOneWidget);
    },
  );

  testWidgets(
    'Home preserves last confirmed balances cleanly and disables writes during Spark quota exhaustion',
    (tester) async {
      var failQuota = false;
      final wallet = _ConfigurableWallet(
        onRead: () async {
          if (failQuota) throw const FirestoreFailure(FirestoreIssue.limited);
          return const WalletBalance(cashPaise: 12000, digitalPaise: 34500);
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomePage(
              viewModel: HomeViewModel(
                wallet: wallet,
                profile: const FakeProfileRepository('Sam'),
              ),
              hasSampleData: false,
              ledger: _UnconfirmedLedger(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Show balances'));
      await tester.pumpAndSettle();
      expect(find.text('₹465.00'), findsOneWidget);

      failQuota = true;
      await tester.drag(find.byType(ListView), const Offset(0, 300));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Database usage limits may have been reached. Your saved records remain intact. Try again later.',
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'Showing your last confirmed balances. Refresh to continue recording.',
        ),
        findsOneWidget,
      );
      expect(find.text('₹465.00'), findsOneWidget);
      final credit = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Credit'),
      );
      expect(credit.onPressed, isNull);

      failQuota = false;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Database usage limits may have been reached. Your saved records remain intact. Try again later.',
        ),
        findsNothing,
      );
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Credit'))
            .onPressed,
        isNotNull,
      );
    },
  );

  testWidgets(
    'Credit and Debit pre-select only an active defaultWalletId and leave Transfer defaulted',
    (tester) async {
      final ledger = _UnconfirmedLedger()..firstResponse.complete();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomePage(
              viewModel: const HomeViewModel(
                wallet: FakeWalletRepository(
                  WalletBalance(cashPaise: 5000, digitalPaise: 8000),
                ),
                profile: FakeProfileRepository('Sam'),
              ),
              hasSampleData: false,
              ledger: ledger,
              defaultWalletId: defaultDigitalWalletId,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Pre-selected default wallet works cleanly for Debit without re-tapping wallet.
      await tester.tap(find.widgetWithText(FilledButton, 'Debit'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SegmentedButton<String>>(
              find.byType(SegmentedButton<String>),
            )
            .selected,
        {defaultDigitalWalletId},
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Amount'),
        '15.00',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(ledger.attempts.last.walletId, defaultDigitalWalletId);
      expect(ledger.attempts.last.amountPaise, 1500);

      // Transfer still keeps Cash -> Digital defaulted.
      final transfer = find.text('Transfer');
      await tester.ensureVisible(transfer);
      await tester.pumpAndSettle();
      await tester.tap(transfer);
      await tester.pumpAndSettle();
      expect(find.text('Transfer between wallets'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Inactive/archived defaultWalletId falls back safely to no default.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomePage(
              viewModel: const HomeViewModel(
                wallet: FakeWalletRepository(
                  WalletBalance(cashPaise: 5000, digitalPaise: 8000),
                ),
                profile: FakeProfileRepository('Sam'),
              ),
              hasSampleData: false,
              ledger: ledger,
              defaultWalletId: 'dw_deadbeef0000',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Credit'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SegmentedButton<String>>(
              find.byType(SegmentedButton<String>),
            )
            .selected,
        isEmpty,
      );
    },
  );

  testWidgets(
    'Home exposes compact Categories shortcut and honours external amountsVisible',
    (tester) async {
      var openedCategories = 0;
      var toggled = 0;
      var visible = false;

      Widget buildHome() => MaterialApp(
        home: Scaffold(
          body: HomePage(
            viewModel: const HomeViewModel(
              wallet: FakeWalletRepository(
                WalletBalance(cashPaise: 12000, digitalPaise: 8000),
              ),
              profile: FakeProfileRepository('Sam'),
            ),
            hasSampleData: false,
            amountsVisible: visible,
            onToggleAmountsVisible: () {
              toggled++;
              visible = !visible;
            },
            onOpenCategories: () => openedCategories++,
          ),
        ),
      );

      await tester.pumpWidget(buildHome());
      await tester.pumpAndSettle();

      expect(find.text('₹200.00'), findsNothing);
      await tester.tap(find.byTooltip('Show balances'));
      await tester.pumpAndSettle();
      expect(toggled, 1);

      await tester.pumpWidget(buildHome());
      await tester.pumpAndSettle();
      expect(find.text('₹200.00'), findsOneWidget);

      final catButton = find.widgetWithText(OutlinedButton, 'Categories');
      await tester.ensureVisible(catButton);
      await tester.pumpAndSettle();
      await tester.tap(catButton);
      await tester.pumpAndSettle();
      expect(openedCategories, 1);
    },
  );
}

class _ConfigurableWallet implements WalletRepository {
  _ConfigurableWallet({required this.onRead});
  final Future<WalletBalance?> Function() onRead;

  @override
  Future<WalletBalance?> readBalance() => onRead();
}
