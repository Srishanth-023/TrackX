import '../core/e2ee/e2ee_crypto.dart';
import '../core/e2ee/e2ee_session.dart';
import '../data/e2ee_migration.dart';
import '../data/fake_repositories.dart';
import '../data/firebase_e2ee_repository.dart';
import '../features/categories/categories.dart';
import '../features/debts/debts.dart';
import '../features/home/home_view_model.dart';
import '../features/ledger/ledger.dart';
import '../features/onboarding/account_setup.dart';
import '../features/onboarding/auth_session.dart';
import '../features/reminders/reminders.dart';
import '../features/settings/account_deletion.dart';
import '../features/settings/financial_export.dart';
import '../features/wallets/wallets.dart';
import 'app_environment.dart';

typedef EncryptedAccountInitializer =
    Future<void> Function(
      String uid,
      ProfileDraft draft, {
      required E2eeKeyring keyring,
      required KeyEnvelopeDocument keyEnvelope,
      required String deviceLabel,
    });

class AppDependencies {
  const AppDependencies({
    required this.home,
    required this.hasSampleData,
    this.onboarding,
    this.ledgerFor,
    this.walletManagerFor,
    this.remindersFor,
    this.categoriesFor,
    this.debtsFor,
    this.exportFor,
    this.accountDeletionFor,
    this.e2ee,
    this.e2eeFor,
    this.e2eeMigrationFor,
    this.initializeEncryptedAccount,
    this.firebaseProjectId,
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
    CategoryRepository Function(String uid)? categoriesFor,
    DebtRepository Function(String uid)? debtsFor,
    FinancialExport Function(String uid)? exportFor,
    AccountDeletionRepository Function(String uid)? accountDeletionFor,
    E2eeSessionController? e2ee,
    FirebaseE2eeRepository Function(String uid)? e2eeFor,
    E2eeMigrationCoordinator Function(String uid)? e2eeMigrationFor,
    EncryptedAccountInitializer? initializeEncryptedAccount,
    String? firebaseProjectId,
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
      categoriesFor: categoriesFor,
      debtsFor: debtsFor,
      exportFor: exportFor,
      accountDeletionFor: accountDeletionFor,
      e2ee: e2ee,
      e2eeFor: e2eeFor,
      e2eeMigrationFor: e2eeMigrationFor,
      initializeEncryptedAccount: initializeEncryptedAccount,
      firebaseProjectId: firebaseProjectId,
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
  final CategoryRepository Function(String uid)? categoriesFor;
  final DebtRepository Function(String uid)? debtsFor;
  final FinancialExport Function(String uid)? exportFor;
  final AccountDeletionRepository Function(String uid)? accountDeletionFor;
  final E2eeSessionController? e2ee;
  final FirebaseE2eeRepository Function(String uid)? e2eeFor;
  final E2eeMigrationCoordinator Function(String uid)? e2eeMigrationFor;
  final EncryptedAccountInitializer? initializeEncryptedAccount;
  final String? firebaseProjectId;
  final AppEnvironment? environment;
  final Future<void> Function(String, String)? resetMockPassword;
  final Object? mockFaults;
  final Future<int> Function()? seedSampleData;
  final Future<void> Function()? resetMockWorkspace;
}
