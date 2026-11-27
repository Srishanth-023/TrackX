import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/data/fake_repositories.dart';
import 'package:trackx/features/home/home_page.dart';
import 'package:trackx/features/home/home_view_model.dart';

class _RetryWallet implements WalletRepository {
  final firstRead = Completer<WalletBalance?>();
  int reads = 0;

  @override
  Future<WalletBalance?> readBalance() async {
    if (++reads == 1) return firstRead.future;
    return const WalletBalance(cashPaise: 100, digitalPaise: 50);
  }
}

void main() {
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
      final progress = tester.widget<CircularProgressIndicator>(
        find.byType(CircularProgressIndicator),
      );
      expect(progress.semanticsLabel, 'Loading balances');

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
