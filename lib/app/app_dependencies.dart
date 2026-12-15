import '../data/fake_repositories.dart';
import '../features/debts/debts.dart';
import '../features/home/home_view_model.dart';
import '../features/ledger/ledger.dart';
import '../features/onboarding/account_deletion.dart';
import '../features/onboarding/account_setup.dart';
import '../features/onboarding/auth_session.dart';
import '../features/reminders/reminders.dart';
import '../features/settings/financial_export.dart';
import '../features/wallets/wallets.dart';
import 'app_environment.dart';

class AppDependencies {
  const AppDependencies({
    required this.home,
    required this.hasSampleData,
    this.onboarding,
    this.ledgerFor,
    this.walletManagerFor,
    this.remindersFor,
    this.debtsFor,
    this.exportFor,
    this.accountDeletion,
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
    WalletManagementRepository Function(String uid)? walletManagerFor,
    ReminderRepository Function(String uid)? remindersFor,
    DebtRepository Function(String uid)? debtsFor,
    FinancialExport Function(String uid)? exportFor,
    AccountDeletionRepository? accountDeletion,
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
      walletManagerFor: walletManagerFor,
      remindersFor: remindersFor,
      debtsFor: debtsFor,
      exportFor: exportFor,
      accountDeletion: accountDeletion,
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
  final WalletManagementRepository Function(String uid)? walletManagerFor;
  final ReminderRepository Function(String uid)? remindersFor;
  final DebtRepository Function(String uid)? debtsFor;
  final FinancialExport Function(String uid)? exportFor;
  final AccountDeletionRepository? accountDeletion;
  final AppEnvironment? environment;
  final Future<void> Function(String, String)? resetMockPassword;
  final Object? mockFaults;
  final Future<int> Function()? seedSampleData;
  final Future<void> Function()? resetMockWorkspace;
}
