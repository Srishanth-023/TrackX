import '../features/home/home_view_model.dart';

class FakeWalletRepository implements WalletRepository {
  const FakeWalletRepository(this.balance);

  final WalletBalance? balance;

  @override
  Future<WalletBalance?> readBalance() async => balance;
}

class FakeProfileRepository implements ProfileRepository {
  const FakeProfileRepository(this.nickname);

  final String? nickname;

  @override
  Future<String?> readNickname() async => nickname;
}
