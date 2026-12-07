import 'dart:math';

import 'package:flutter/material.dart';

const cashWalletId = 'cash';
const defaultDigitalWalletId = 'digital';
const maxActiveDigitalWallets = 5;
const maxTotalActiveWallets = 6;
const maxWalletNameLength = 32;

bool isCashWalletId(String id) => id == cashWalletId;

bool isValidDigitalWalletId(String id) =>
    id == defaultDigitalWalletId || RegExp(r'^dw_[0-9a-f]{12}$').hasMatch(id);

bool isValidWalletId(String id) =>
    isCashWalletId(id) || isValidDigitalWalletId(id);

String newDigitalWalletId() {
  final random = Random.secure();
  final buffer = StringBuffer('dw_');
  for (var i = 0; i < 6; i++) {
    buffer.write(random.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  return buffer.toString();
}

enum WalletIcon {
  bank('Bank account', Icons.account_balance_outlined),
  card('Card', Icons.credit_card_outlined),
  upi('UPI / Instant', Icons.qr_code_2_outlined),
  wallet('Wallet', Icons.account_balance_wallet_outlined),
  savings('Savings', Icons.savings_outlined);

  const WalletIcon(this.label, this.iconData);
  final String label;
  final IconData iconData;

  static WalletIcon fromStorage(Object? raw) =>
      WalletIcon.values.where((v) => v.name == raw).firstOrNull ??
      WalletIcon.bank;
}

enum WalletColor {
  indigo('Indigo', Color(0xFF4338CA), Color(0xFFA5B4FC)),
  teal('Teal', Color(0xFF0F766E), Color(0xFF5EEAD4)),
  amber('Amber', Color(0xFFB45309), Color(0xFFFCD34D)),
  emerald('Emerald', Color(0xFF15803D), Color(0xFF86EFAC)),
  rose('Rose', Color(0xFFBE123C), Color(0xFFFDA4AF)),
  slate('Slate', Color(0xFF334155), Color(0xFFCBD5E1));

  const WalletColor(this.label, this.lightColor, this.darkColor);
  final String label;
  final Color lightColor;
  final Color darkColor;

  Color resolve(Brightness brightness) =>
      brightness == Brightness.dark ? darkColor : lightColor;

  static WalletColor fromStorage(Object? raw) =>
      WalletColor.values.where((v) => v.name == raw).firstOrNull ??
      WalletColor.indigo;
}

String? validateWalletName(
  String raw, {
  Iterable<String> existingNames = const [],
}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return 'Enter a wallet name.';
  if (trimmed.runes.length > maxWalletNameLength) {
    return 'Use up to $maxWalletNameLength characters for a wallet name.';
  }
  if (RegExp(r'[\x00-\x1F\x7F]').hasMatch(trimmed)) {
    return 'Remove control characters from the wallet name.';
  }
  final normalized = trimmed.toLowerCase();
  if (normalized == cashWalletId) {
    return '“Cash” is reserved for your Cash wallet.';
  }
  for (final other in existingNames) {
    if (other.trim().toLowerCase() == normalized) {
      return 'Another wallet already uses that name.';
    }
  }
  return null;
}

class DigitalWalletAccount {
  const DigitalWalletAccount({
    required this.id,
    required this.name,
    required this.balancePaise,
    this.icon = WalletIcon.bank,
    this.color = WalletColor.indigo,
    this.archived = false,
    this.createdAt,
    this.updatedAt,
    this.archivedAt,
  });

  final String id;
  final String name;
  final int balancePaise;
  final WalletIcon icon;
  final WalletColor color;
  final bool archived;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? archivedAt;

  DigitalWalletAccount copyWith({
    String? name,
    int? balancePaise,
    WalletIcon? icon,
    WalletColor? color,
    bool? archived,
    DateTime? updatedAt,
    DateTime? archivedAt,
  }) => DigitalWalletAccount(
    id: id,
    name: name ?? this.name,
    balancePaise: balancePaise ?? this.balancePaise,
    icon: icon ?? this.icon,
    color: color ?? this.color,
    archived: archived ?? this.archived,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    archivedAt: archivedAt ?? this.archivedAt,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DigitalWalletAccount &&
          other.id == id &&
          other.name == name &&
          other.balancePaise == balancePaise &&
          other.icon == icon &&
          other.color == color &&
          other.archived == archived;

  @override
  int get hashCode =>
      Object.hash(id, name, balancePaise, icon, color, archived);
}

class WalletSummary {
  const WalletSummary({
    required this.id,
    required this.name,
    required this.balancePaise,
    required this.icon,
    required this.color,
    this.archived = false,
  });

  final String id;
  final String name;
  final int balancePaise;
  final IconData icon;
  final WalletColor color;
  final bool archived;

  bool get isCash => isCashWalletId(id);
}

abstract interface class WalletManagementRepository {
  Future<void> addDigitalWallet({
    required String operationId,
    required String walletId,
    required String name,
    int openingBalancePaise = 0,
    WalletIcon icon = WalletIcon.bank,
    WalletColor color = WalletColor.indigo,
  });

  Future<void> updateDigitalWallet({
    required String operationId,
    required String walletId,
    required String name,
    required WalletIcon icon,
    required WalletColor color,
  });

  Future<void> reorderDigitalWallets({
    required String operationId,
    required List<String> orderedIds,
  });

  Future<void> archiveDigitalWallet({
    required String operationId,
    required String walletId,
  });

  Future<void> restoreDigitalWallet({
    required String operationId,
    required String walletId,
  });
}
