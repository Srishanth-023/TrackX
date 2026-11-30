import '../data/fake_repositories.dart';
import '../features/home/home_view_model.dart';
import '../features/ledger/ledger.dart';
import '../features/onboarding/account_setup.dart';
import '../features/onboarding/auth_session.dart';
import '../features/settings/financial_export.dart';
import 'app_environment.dart';

class AppDependencies {
  const AppDependencies({
    required this.home,
    required this.hasSampleData,
    this.onboarding,
    this.ledgerFor,
    this.exportFor,
    this.environment,
    this.resetMockPassword,
    this.mockFaults,
    this.seedSampleData,
    this.resetMockWorkspace,
  });

  factory AppDependencies.forEnvironment(
    AppEnvironment environment, {
    required ({AuthSessionRepository sessions, AccountSetupRepository accounts})
    onboarding,
    required LedgerRepository Function(String uid) ledgerFor,
    FinancialExport Function(String uid)? exportFor,
    Future<void> Function(String, String)? resetMockPassword,
    Object? mockFaults,
    Future<int> Function()? seedSampleData,
    Future<void> Function()? resetMockWorkspace,
  }) {
    return AppDependencies(
      home: const HomeViewModel(
        wallet: FakeWalletRepository(null),
        profile: FakeProfileRepository(null),
      ),
      hasSampleData: false,
      onboarding: onboarding,
      ledgerFor: ledgerFor,
      exportFor: exportFor,
      environment: environment,
      resetMockPassword: resetMockPassword,
      mockFaults: mockFaults,
      seedSampleData: seedSampleData,
      resetMockWorkspace: resetMockWorkspace,
    );
  }

  final HomeViewModel home;
  final bool hasSampleData;
  final ({AuthSessionRepository sessions, AccountSetupRepository accounts})?
  onboarding;
  final LedgerRepository Function(String uid)? ledgerFor;
  final FinancialExport Function(String uid)? exportFor;
  final AppEnvironment? environment;
  final Future<void> Function(String, String)? resetMockPassword;
  final Object? mockFaults;
  final Future<int> Function()? seedSampleData;
  final Future<void> Function()? resetMockWorkspace;
}
