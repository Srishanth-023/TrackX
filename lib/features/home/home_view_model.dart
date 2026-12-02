import 'dart:async';

class WalletBalance {
  const WalletBalance({
    required this.cashPaise,
    required this.digitalPaise,
    this.confirmed = true,
  });

  final int cashPaise;
  final int digitalPaise;
  final bool confirmed;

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
    try {
      final (balance, nickname) = await (
        wallet.readBalance(),
        profile.readNickname(),
      ).wait;
      return HomeSnapshot(balance: balance, nickname: nickname);
    } on ParallelWaitError<
      (WalletBalance?, String?),
      (AsyncError?, AsyncError?)
    > catch (failure) {
      final cause = (failure.errors.$1 ?? failure.errors.$2)!;
      Error.throwWithStackTrace(cause.error, cause.stackTrace);
    }
  }
}
