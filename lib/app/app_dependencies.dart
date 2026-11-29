import 'package:flutter/foundation.dart';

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
    this.environment,
    this.resetMockPassword,
    this.mockFaults,
    this.seedSampleData,
    this.resetMockWorkspace,
  });

  factory AppDependencies.forEnvironment(
    AppEnvironment environment, {
    ({AuthSessionRepository sessions, AccountSetupRepository accounts})?
    onboarding,
    LedgerRepository Function(String uid)? ledgerFor,
    Future<void> Function(String, String)? resetMockPassword,
    Object? mockFaults,
    Future<int> Function()? seedSampleData,
    Future<void> Function()? resetMockWorkspace,
  }) {
    final showSamples = kDebugMode && environment == AppEnvironment.preview;
    if (!showSamples && (onboarding == null || ledgerFor == null)) {
      throw const BuildConfigurationFailure(
        'This build is missing its account or ledger configuration.',
      );
    }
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
  final AppEnvironment? environment;
  final Future<void> Function(String, String)? resetMockPassword;
  final Object? mockFaults;
  final Future<int> Function()? seedSampleData;
  final Future<void> Function()? resetMockWorkspace;
}
