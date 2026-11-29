import 'package:trackx/app/app_dependencies.dart';
import 'package:trackx/data/fake_repositories.dart';
import 'package:trackx/features/home/home_view_model.dart';

const visualFixture = AppDependencies(
  home: HomeViewModel(
    wallet: FakeWalletRepository(
      WalletBalance(cashPaise: 125000, digitalPaise: 237550),
    ),
    profile: FakeProfileRepository('Sam'),
  ),
  hasSampleData: true,
);
