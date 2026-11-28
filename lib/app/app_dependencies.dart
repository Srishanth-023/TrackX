import '../data/fake_repositories.dart';
import '../features/home/home_view_model.dart';
import '../features/ledger/ledger.dart';
import '../features/onboarding/account_setup.dart';
import '../features/onboarding/auth_session.dart';
import 'app_environment.dart';

class AppDependencies {
  const AppDependencies({
    required this.home,
    required this.hasSampleData,
    this.onboarding,
    this.ledgerFor,
  });

  factory AppDependencies.forEnvironment(
    AppEnvironment environment, {
    ({AuthSessionRepository sessions, AccountSetupRepository accounts})?
    onboarding,
    LedgerRepository Function(String uid)? ledgerFor,
  }) {
    final showSamples = environment == AppEnvironment.preview;
    return AppDependencies(
      home: HomeViewModel(
        wallet: FakeWalletRepository(
          showSamples
              ? const WalletBalance(cashPaise: 125000, digitalPaise: 237550)
              : null,
        ),
        profile: FakeProfileRepository(showSamples ? 'Sam' : null),
      ),
      hasSampleData: showSamples,
      onboarding: onboarding,
      ledgerFor: ledgerFor,
    );
  }

  final HomeViewModel home;
  final bool hasSampleData;
  final ({AuthSessionRepository sessions, AccountSetupRepository accounts})?
  onboarding;
  final LedgerRepository Function(String uid)? ledgerFor;
}
