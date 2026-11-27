class WalletBalance {
  const WalletBalance({required this.cashPaise, required this.digitalPaise});

  final int cashPaise;
  final int digitalPaise;

  int get totalPaise => cashPaise + digitalPaise;
}

abstract interface class WalletRepository {
  Future<WalletBalance?> readBalance();
}

abstract interface class ProfileRepository {
  Future<String?> readNickname();
}

class HomeSnapshot {
  const HomeSnapshot({required this.balance, required this.nickname});

  final WalletBalance? balance;
  final String? nickname;
}

class HomeViewModel {
  const HomeViewModel({required this.wallet, required this.profile});

  final WalletRepository wallet;
  final ProfileRepository profile;

  Future<HomeSnapshot> load() async {
    final (balance, nickname) = await (
      wallet.readBalance(),
      profile.readNickname(),
    ).wait;
    return HomeSnapshot(balance: balance, nickname: nickname);
  }
}
