import 'dart:async';

import 'package:flutter/material.dart';

import '../wallets/wallets.dart';

class WalletBalance {
  const WalletBalance({
    required this.cashPaise,
    int digitalPaise = 0,
    List<DigitalWalletAccount>? digitalWallets,
    this.archivedWallets = const [],
    this.schemaVersion = 1,
    this.revision = 0,
    this.lastOperationId = '',
    this.confirmed = true,
  }) : _legacyDigitalPaise = digitalPaise,
       // ignore: prefer_initializing_formals
       _digitalWallets = digitalWallets;

  final int cashPaise;
  final int _legacyDigitalPaise;
  final List<DigitalWalletAccount>? _digitalWallets;
  final List<DigitalWalletAccount> archivedWallets;
  final int schemaVersion;
  final int revision;
  final String lastOperationId;
  final bool confirmed;

  List<DigitalWalletAccount> get digitalWallets =>
      _digitalWallets ??
      [
        DigitalWalletAccount(
          id: defaultDigitalWalletId,
          name: 'Digital',
          balancePaise: _legacyDigitalPaise,
        ),
      ];

  int get digitalPaise => _digitalWallets == null
      ? _legacyDigitalPaise
      : _digitalWallets.fold<int>(0, (sum, w) => sum + w.balancePaise);

  int get totalPaise => cashPaise + digitalPaise;

  bool get isSingleDigital => digitalWallets.length == 1;

  bool get isMultiWallet => digitalWallets.length > 1;

  bool get canAddDigitalWallet =>
      digitalWallets.length < maxActiveDigitalWallets;

  bool get canArchiveDigitalWallet => digitalWallets.length > 1;

  DigitalWalletAccount get primaryDigital => digitalWallets.first;

  List<String> get activeDigitalIds =>
      digitalWallets.map((w) => w.id).toList(growable: false);

  Map<String, int> get activeDigitalBalances => {
    for (final w in digitalWallets) w.id: w.balancePaise,
  };

  DigitalWalletAccount? activeDigitalById(String walletId) {
    for (final w in digitalWallets) {
      if (w.id == walletId) return w;
    }
    return null;
  }

  DigitalWalletAccount? digitalById(String walletId) {
    for (final w in digitalWallets) {
      if (w.id == walletId) return w;
    }
    for (final w in archivedWallets) {
      if (w.id == walletId) return w;
    }
    return null;
  }

  bool isActiveWallet(String walletId) =>
      isCashWalletId(walletId) || activeDigitalById(walletId) != null;

  int? balanceFor(String walletId) => isCashWalletId(walletId)
      ? cashPaise
      : activeDigitalById(walletId)?.balancePaise;

  String nameFor(String walletId, {String? snapshot}) {
    if (isCashWalletId(walletId)) return 'Cash';
    final known = digitalById(walletId)?.name;
    if (known != null && known.isNotEmpty) return known;
    if (snapshot != null && snapshot.isNotEmpty) return snapshot;
    return walletId == defaultDigitalWalletId ? 'Digital' : 'Archived wallet';
  }

  List<WalletSummary> get activeSummaries => [
    WalletSummary(
      id: cashWalletId,
      name: 'Cash',
      balancePaise: cashPaise,
      icon: Icons.payments_outlined,
      color: WalletColor.emerald,
    ),
    for (final w in digitalWallets)
      WalletSummary(
        id: w.id,
        name: w.name,
        balancePaise: w.balancePaise,
        icon: w.icon.iconData,
        color: w.color,
      ),
  ];

  List<WalletSummary> get allKnownSummaries => [
    ...activeSummaries,
    for (final w in archivedWallets)
      WalletSummary(
        id: w.id,
        name: w.name,
        balancePaise: w.balancePaise,
        icon: w.icon.iconData,
        color: w.color,
        archived: true,
      ),
  ];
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
