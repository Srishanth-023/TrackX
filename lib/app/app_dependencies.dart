import '../data/fake_repositories.dart';
import '../features/home/home_view_model.dart';
import 'app_environment.dart';

class AppDependencies {
  const AppDependencies({required this.home, required this.hasSampleData});

  factory AppDependencies.local(AppEnvironment environment) {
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
    );
  }

  final HomeViewModel home;
  final bool hasSampleData;
}
