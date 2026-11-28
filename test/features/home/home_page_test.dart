import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/data/fake_repositories.dart';
import 'package:trackx/features/home/home_page.dart';
import 'package:trackx/features/home/home_view_model.dart';
import 'package:trackx/features/ledger/ledger.dart';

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
      expect(find.text('₹1.50'), findsOneWidget);
    },
  );
}
