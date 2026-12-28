import 'dart:math';

import '../categories/categories.dart';
import '../home/home_view_model.dart';
import '../wallets/wallets.dart';

const maxWalletPaise = 100000000;
const maxNoteLength = 200;

enum WalletKind {
  cash('Cash'),
  digital('Digital');

  const WalletKind(this.label);
  final String label;

  WalletKind get other => this == cash ? digital : cash;
}

enum EntryKind {
  credit('Credit'),
  debit('Debit'),
  adjustment('Balance adjustment'),
  transfer('Internal transfer'),
  reversal('Reversal'),
  debt('Debt lent'),
  repayment('Debt repayment');

  const EntryKind(this.label);
  final String label;

  bool get canReverse =>
      this == credit || this == debit || this == debt || this == repayment;
}

class LedgerFailure implements Exception {
  const LedgerFailure(this.message, {this.uncertain = false});

  final String message;
  final bool uncertain;
}

class LedgerIntent {
  LedgerIntent({
    required this.operationId,
    required this.kind,
    String? walletId,
    WalletKind? wallet,
    required this.amountPaise,
    required this.note,
    required DateTime occurredAt,
    String? destinationId,
    WalletKind? destination,
    this.walletNameSnapshot,
    this.destinationNameSnapshot,
    this.categoryId,
    this.categoryNameSnapshot,
    this.categoryCleared = false,
    this.reminderId,
    this.reminderOccurrenceKey,
    this.debtId,
    this.entryId,
    this.expectedRevision,
  }) : walletId = walletId ?? wallet?.name ?? cashWalletId,
       destinationId = destinationId ?? destination?.name,
       occurredAt = DateTime.fromMillisecondsSinceEpoch(
         occurredAt.millisecondsSinceEpoch,
         isUtc: true,
       );

  final String operationId;
  final EntryKind kind;
  final String walletId;
  final String? destinationId;
  final String? walletNameSnapshot;
  final String? destinationNameSnapshot;
  final String? categoryId;
  final String? categoryNameSnapshot;
  final bool categoryCleared;
  final String? reminderId;
  final String? reminderOccurrenceKey;
  final String? debtId;
  final int amountPaise;
  final String note;
  final DateTime occurredAt;
  final String? entryId;
  final int? expectedRevision;

  WalletKind get walletCategory =>
      isCashWalletId(walletId) ? WalletKind.cash : WalletKind.digital;

  WalletKind? get destinationCategory => destinationId == null
      ? null
      : (isCashWalletId(destinationId!) ? WalletKind.cash : WalletKind.digital);

  bool get isReversal => kind == EntryKind.reversal;
  bool get isEdit => entryId != null && !isReversal;
  String get resultEntryId => isEdit ? entryId! : operationId;
  int get resultRevision => isEdit ? expectedRevision! + 1 : 0;

  factory LedgerIntent.reverse(LedgerEntry entry) => LedgerIntent(
    operationId: newOperationId(),
    kind: EntryKind.reversal,
    walletId: entry.walletId,
    walletNameSnapshot: entry.walletNameSnapshot,
    categoryId: entry.categoryId,
    categoryNameSnapshot: entry.categoryNameSnapshot,
    amountPaise: entry.amountPaise,
    note: '',
    occurredAt: DateTime.now(),
    entryId: entry.id,
    expectedRevision: entry.revision,
    reminderId: entry.reminderId,
    reminderOccurrenceKey: entry.reminderOccurrenceKey,
  );

  static String newOperationId() {
    final random = Random.secure();
    final id = StringBuffer();
    for (var index = 0; index < 16; index++) {
      id.write(random.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return id.toString();
  }

  Map<String, Object?> toRecoveryJson() => {
    'version': 1,
    'operationId': operationId,
    'kind': kind.name,
    'wallet': walletId,
    'destination': ?destinationId,
    'walletNameSnapshot': ?walletNameSnapshot,
    'destinationNameSnapshot': ?destinationNameSnapshot,
    'categoryId': ?categoryId,
    'categoryNameSnapshot': ?categoryNameSnapshot,
    if (categoryCleared) 'categoryCleared': true,
    'reminderId': ?reminderId,
    'reminderOccurrenceKey': ?reminderOccurrenceKey,
    'debtId': ?debtId,
    'amountPaise': amountPaise,
    'note': note,
    'occurredAt': occurredAt.millisecondsSinceEpoch,
    'entryId': entryId,
    'expectedRevision': expectedRevision,
  };

  factory LedgerIntent.fromRecoveryJson(Map<String, dynamic> json) {
    final version = json['version'];
    if (version != 1 && version != 2) {
      throw const FormatException('Unsupported recovery format.');
    }
    final rawWallet = json['wallet'] as String;
    if (!isValidWalletId(rawWallet)) {
      throw const FormatException('Invalid source wallet.');
    }
    final rawDest = switch (json['destination']) {
      final String target when isValidWalletId(target) => target,
      null => null,
      _ => throw const FormatException('Invalid destination wallet.'),
    };
    return LedgerIntent(
      operationId: json['operationId'] as String,
      kind: EntryKind.values.byName(json['kind'] as String),
      walletId: rawWallet,
      destinationId: rawDest,
      walletNameSnapshot: json['walletNameSnapshot'] as String?,
      destinationNameSnapshot: json['destinationNameSnapshot'] as String?,
      categoryId: json['categoryId'] as String?,
      categoryNameSnapshot: json['categoryNameSnapshot'] as String?,
      categoryCleared: json['categoryCleared'] as bool? ?? false,
      reminderId: json['reminderId'] as String?,
      reminderOccurrenceKey: json['reminderOccurrenceKey'] as String?,
      debtId: json['debtId'] as String?,
      amountPaise: json['amountPaise'] as int,
      note: json['note'] as String,
      occurredAt: DateTime.fromMillisecondsSinceEpoch(
        json['occurredAt'] as int,
        isUtc: true,
      ),
      entryId: json['entryId'] as String?,
      expectedRevision: json['expectedRevision'] as int?,
    );
  }

  void validate() => validateAt(DateTime.now());

  void validateAt(DateTime referenceTime) {
    if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(operationId)) {
      throw const LedgerFailure('TrackX couldn’t identify this operation.');
    }
    if (!isValidWalletId(walletId)) {
      throw const LedgerFailure('Choose a valid wallet.');
    }
    if (destinationId != null && !isValidWalletId(destinationId!)) {
      throw const LedgerFailure('Choose a valid destination wallet.');
    }
    if (isEdit || isReversal) {
      final id = entryId;
      final revision = expectedRevision;
      if (id == null ||
          !RegExp(r'^[0-9a-f]{32}$').hasMatch(id) ||
          id == operationId ||
          revision == null ||
          revision < 0 ||
          revision >= 2147483647 ||
          kind == EntryKind.adjustment) {
        throw const LedgerFailure(
          'TrackX couldn’t identify the original transaction.',
        );
      }
      if (occurredAt.isAfter(referenceTime)) {
        throw const LedgerFailure(
          'Choose a date and time that has already occurred.',
        );
      }
    } else if (expectedRevision != null) {
      throw const LedgerFailure('TrackX couldn’t identify this operation.');
    }
    if ((reminderId == null) != (reminderOccurrenceKey == null)) {
      throw const LedgerFailure(
        'TrackX couldn’t verify the reminder occurrence details.',
      );
    }
    if (reminderId != null &&
        !isReversal &&
        (kind != EntryKind.debit || isEdit)) {
      throw const LedgerFailure(
        'Reminder actions can only record a new debit.',
      );
    }
    if (kind == EntryKind.transfer
        ? (destinationId == null || destinationId == walletId)
        : destinationId != null) {
      throw const LedgerFailure('Choose two different wallets for a transfer.');
    }
    final minimum = kind == EntryKind.adjustment ? 0 : 1;
    if (amountPaise < minimum || amountPaise > maxWalletPaise) {
      throw const LedgerFailure('The amount is outside the allowed range.');
    }
    if (note.runes.length > maxNoteLength ||
        ((kind == EntryKind.adjustment || isReversal) && note.isNotEmpty)) {
      throw const LedgerFailure('Check the note and try again.');
    }
    final allowsCategory =
        kind == EntryKind.credit ||
        kind == EntryKind.debit ||
        kind == EntryKind.reversal;
    if (categoryId != null) {
      if (!allowsCategory || !isValidCategoryId(categoryId!)) {
        throw const LedgerFailure('Choose a valid category.');
      }
      if (categoryNameSnapshot != null &&
          categoryNameSnapshot!.runes.length > maxCategoryNameLength) {
        throw const LedgerFailure('Check the category name and try again.');
      }
    } else if (categoryNameSnapshot != null) {
      throw const LedgerFailure('Choose a valid category.');
    }
    if (categoryCleared && (!isEdit || !allowsCategory || categoryId != null)) {
      throw const LedgerFailure('TrackX couldn’t verify this category change.');
    }
  }
}

int? parseRupees(String input) {
  final value = input.trim();
  if (!RegExp(r'^[0-9]+(\.[0-9]{1,2})?$').hasMatch(value)) return null;
  final parts = value.split('.');
  final whole = int.tryParse(parts.first);
  if (whole == null || whole > maxWalletPaise ~/ 100) return null;
  final fraction = parts.length == 1
      ? 0
      : int.parse(parts.last.padRight(2, '0'));
  final paise = whole * 100 + fraction;
  return paise <= maxWalletPaise ? paise : null;
}

int ledgerDelta(LedgerIntent intent, int currentPaise) {
  final delta = switch (intent.kind) {
    EntryKind.credit || EntryKind.repayment => intent.amountPaise,
    EntryKind.debit ||
    EntryKind.transfer ||
    EntryKind.debt => -intent.amountPaise,
    EntryKind.adjustment => intent.amountPaise - currentPaise,
    EntryKind.reversal => throw const LedgerFailure(
      'A reversal needs the original transaction.',
    ),
  };
  if (delta == 0) {
    throw const LedgerFailure('This wallet already has that balance.');
  }
  validateWalletBalance(currentPaise + delta);
  return delta;
}

({
  LedgerEntry entry,
  LedgerEntry? reversedOriginal,
  int cashDelta,
  Map<String, int> digitalDeltas,
  int digitalDelta,
})
planLedgerMutation(
  LedgerIntent intent, {
  required int cashPaise,
  int? digitalPaise,
  Map<String, int>? digitalBalances,
  LedgerEntry? previous,
}) {
  final activeDigital =
      digitalBalances ?? {defaultDigitalWalletId: digitalPaise ?? 0};
  int? currentBalanceFor(String walletId) =>
      isCashWalletId(walletId) ? cashPaise : activeDigital[walletId];

  if ((intent.isEdit || intent.isReversal) != (previous != null)) {
    throw const LedgerFailure('TrackX couldn’t verify this operation.');
  }
  if (previous?.reversedByEntryId != null) {
    throw const LedgerFailure('This transaction has already been reversed.');
  }
  if (previous != null &&
      (previous.id != intent.entryId ||
          previous.revision != intent.expectedRevision ||
          (!intent.isReversal && previous.kind != intent.kind))) {
    throw const LedgerFailure(
      'This transaction changed. Reload it and try again.',
    );
  }
  if (intent.isReversal &&
      (!previous!.kind.canReverse ||
          previous.walletId != intent.walletId ||
          previous.amountPaise != intent.amountPaise)) {
    throw const LedgerFailure(
      'TrackX couldn’t verify the original transaction.',
    );
  }
  final sourceBefore = currentBalanceFor(intent.walletId);
  if (sourceBefore == null) {
    throw LedgerFailure(
      intent.isReversal
          ? 'Restore that wallet before reversing this transaction.'
          : 'This wallet is no longer active. Select an active wallet.',
    );
  }
  if (intent.destinationId case final targetId?) {
    if (currentBalanceFor(targetId) == null) {
      throw const LedgerFailure('The destination wallet is no longer active.');
    }
  }
  if (previous != null) {
    if (currentBalanceFor(previous.walletId) == null) {
      throw const LedgerFailure(
        'Restore the original wallet before editing this transaction.',
      );
    }
    if (previous.destinationId case final prevDest?) {
      if (currentBalanceFor(prevDest) == null) {
        throw const LedgerFailure(
          'Restore the original destination wallet before editing this transfer.',
        );
      }
    }
  }

  final adjustment = intent.kind == EntryKind.adjustment
      ? ledgerDelta(intent, sourceBefore)
      : 0;
  final entry = LedgerEntry(
    id: intent.resultEntryId,
    kind: intent.kind,
    walletId: intent.walletId,
    destinationId: intent.destinationId,
    walletNameSnapshot: intent.walletNameSnapshot,
    destinationNameSnapshot: intent.destinationNameSnapshot,
    categoryId: intent.isReversal
        ? previous!.categoryId
        : (intent.categoryCleared
              ? null
              : (intent.categoryId ??
                    (intent.isEdit ? previous!.categoryId : null))),
    categoryNameSnapshot: intent.isReversal
        ? previous!.categoryNameSnapshot
        : (intent.categoryCleared
              ? null
              : (intent.categoryId != null
                    ? intent.categoryNameSnapshot
                    : (intent.isEdit ? previous!.categoryNameSnapshot : null))),
    reminderId: intent.reminderId ?? previous?.reminderId,
    reminderOccurrenceKey:
        intent.reminderOccurrenceKey ?? previous?.reminderOccurrenceKey,
    debtId: intent.debtId ?? previous?.debtId,
    amountPaise: adjustment == 0 ? intent.amountPaise : adjustment.abs(),
    note: intent.note,
    occurredAt: intent.occurredAt,
    revision: intent.resultRevision,
    adjustmentDirection: intent.isReversal
        ? -previous!.signedPaise.sign
        : adjustment.sign,
    reversesEntryId: intent.isReversal ? previous!.id : null,
  );
  final replaced = intent.isEdit ? previous : null;
  final touchedIds = <String>{
    entry.walletId,
    ?entry.destinationId,
    ?replaced?.walletId,
    ?replaced?.destinationId,
  };
  final cashDelta =
      entry.contributionToId(cashWalletId) -
      (replaced?.contributionToId(cashWalletId) ?? 0);
  final digitalDeltas = <String, int>{};
  for (final id in touchedIds) {
    if (isCashWalletId(id)) continue;
    final delta =
        entry.contributionToId(id) - (replaced?.contributionToId(id) ?? 0);
    if (delta != 0) digitalDeltas[id] = delta;
  }

  // Check source headroom first so unaffordable transfers report insufficient funds.
  final sourceDelta =
      entry.contributionToId(entry.walletId) -
      (replaced?.contributionToId(entry.walletId) ?? 0);
  validateWalletBalance(sourceBefore + sourceDelta);

  validateWalletBalance(cashPaise + cashDelta);
  var digitalDelta = 0;
  for (final id in activeDigital.keys) {
    final d = digitalDeltas[id] ?? 0;
    digitalDelta += d;
    if (d != 0) {
      validateWalletBalance(activeDigital[id]! + d);
    }
  }

  return (
    entry: entry,
    reversedOriginal: intent.isReversal
        ? previous!.markReversed(entry.id)
        : null,
    cashDelta: cashDelta,
    digitalDeltas: Map<String, int>.unmodifiable(digitalDeltas),
    digitalDelta: digitalDelta,
  );
}

void validateWalletBalance(int balancePaise) {
  if (balancePaise < 0) {
    throw const LedgerFailure('This wallet has insufficient funds.');
  }
  if (balancePaise > maxWalletPaise) {
    throw const LedgerFailure('The wallet would exceed ₹10,00,000.00.');
  }
}

void verifyWalletInvariant(int cashPaise, int digitalPaise) {
  validateWalletBalance(cashPaise);
  if (digitalPaise < 0) {
    throw const LedgerFailure('This wallet has insufficient funds.');
  }
}

void verifyMultiWalletInvariant(WalletBalance balance) {
  validateWalletBalance(balance.cashPaise);
  for (final wallet in balance.digitalWallets) {
    validateWalletBalance(wallet.balancePaise);
  }
}

({
  int cashPaise,
  int digitalPaise,
  Map<String, int> digitalBalances,
  int totalPaise,
  bool matches,
})
reconcileLedgerEntries(
  Iterable<LedgerEntry> entries, {
  required int cashPaise,
  int? digitalPaise,
  Map<String, int>? digitalBalances,
  int openingCashPaise = 0,
  Map<String, int> openingDigitalBalances = const {},
}) {
  final expectedDigital =
      digitalBalances ?? {defaultDigitalWalletId: digitalPaise ?? 0};
  var cash = openingCashPaise;
  final perDigital = <String, int>{
    for (final entry in expectedDigital.entries)
      entry.key: openingDigitalBalances[entry.key] ?? 0,
  };
  for (final entry in entries) {
    cash += entry.contributionToId(cashWalletId);
    if (!isCashWalletId(entry.walletId)) {
      perDigital[entry.walletId] =
          (perDigital[entry.walletId] ?? 0) +
          entry.contributionToId(entry.walletId);
    }
    if (entry.destinationId case final target? when !isCashWalletId(target)) {
      perDigital[target] =
          (perDigital[target] ?? 0) + entry.contributionToId(target);
    }
  }
  final digitalSum = perDigital.values.fold<int>(
    0,
    (sum, value) => sum + value,
  );
  final expectedDigitalSum = expectedDigital.values.fold<int>(
    0,
    (sum, value) => sum + value,
  );
  final perWalletMatches = expectedDigital.entries.every(
    (item) => (perDigital[item.key] ?? 0) == item.value,
  );
  return (
    cashPaise: cash,
    digitalPaise: digitalSum,
    digitalBalances: Map<String, int>.unmodifiable(perDigital),
    totalPaise: cash + digitalSum,
    matches:
        cash == cashPaise &&
        digitalSum == expectedDigitalSum &&
        perWalletMatches,
  );
}

abstract interface class LedgerRepository {
  Future<void> commit(LedgerIntent intent);

  Future<LedgerPage> fetchPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    int limit = 100,
  });
}

class LedgerEntry {
  LedgerEntry({
    required this.id,
    required this.kind,
    String? walletId,
    WalletKind? wallet,
    required this.amountPaise,
    required this.note,
    required this.occurredAt,
    required this.revision,
    required this.adjustmentDirection,
    String? destinationId,
    WalletKind? destination,
    this.walletNameSnapshot,
    this.destinationNameSnapshot,
    this.categoryId,
    this.categoryNameSnapshot,
    this.reminderId,
    this.reminderOccurrenceKey,
    this.debtId,
    this.reversesEntryId,
    this.reversedByEntryId,
  }) : walletId = walletId ?? wallet!.name,
       destinationId = destinationId ?? destination?.name;

  final String id;
  final EntryKind kind;
  final String walletId;
  final String? destinationId;
  final String? walletNameSnapshot;
  final String? destinationNameSnapshot;
  final String? categoryId;
  final String? categoryNameSnapshot;
  final String? reminderId;
  final String? reminderOccurrenceKey;
  final String? debtId;
  final int amountPaise;
  final String note;
  final DateTime occurredAt;
  final int revision;
  final int adjustmentDirection;
  final String? reversesEntryId;
  final String? reversedByEntryId;

  WalletKind get walletCategory =>
      isCashWalletId(walletId) ? WalletKind.cash : WalletKind.digital;

  WalletKind? get destinationCategory => destinationId == null
      ? null
      : (isCashWalletId(destinationId!) ? WalletKind.cash : WalletKind.digital);

  LedgerEntry markReversed(String reversalId) => LedgerEntry(
    id: id,
    kind: kind,
    walletId: walletId,
    destinationId: destinationId,
    walletNameSnapshot: walletNameSnapshot,
    destinationNameSnapshot: destinationNameSnapshot,
    categoryId: categoryId,
    categoryNameSnapshot: categoryNameSnapshot,
    reminderId: reminderId,
    reminderOccurrenceKey: reminderOccurrenceKey,
    debtId: debtId,
    amountPaise: amountPaise,
    note: note,
    occurredAt: occurredAt,
    revision: revision,
    adjustmentDirection: adjustmentDirection,
    reversedByEntryId: reversalId,
  );

  String walletName(WalletBalance? wallets) =>
      wallets?.nameFor(walletId, snapshot: walletNameSnapshot) ??
      walletNameSnapshot ??
      (isCashWalletId(walletId) ? 'Cash' : 'Digital');

  String? destinationName(WalletBalance? wallets) {
    final target = destinationId;
    if (target == null) return null;
    return wallets?.nameFor(target, snapshot: destinationNameSnapshot) ??
        destinationNameSnapshot ??
        (isCashWalletId(target) ? 'Cash' : 'Digital');
  }

  String walletLabelFor(WalletBalance? wallets) {
    final source = walletName(wallets);
    final target = destinationName(wallets);
    return target == null ? source : '$source → $target';
  }

  String get walletLabel => walletLabelFor(null);

  int get signedPaise => switch (kind) {
    EntryKind.credit || EntryKind.repayment => amountPaise,
    EntryKind.debit || EntryKind.transfer || EntryKind.debt => -amountPaise,
    EntryKind.adjustment ||
    EntryKind.reversal => amountPaise * adjustmentDirection,
  };

  int contributionToId(String targetWalletId) {
    if (walletId == targetWalletId) return signedPaise;
    return destinationId == targetWalletId ? amountPaise : 0;
  }

  int contributionTo(WalletKind target) {
    if (target == WalletKind.cash) {
      return contributionToId(cashWalletId);
    }
    var sum = 0;
    if (!isCashWalletId(walletId)) sum += signedPaise;
    if (destinationId != null && !isCashWalletId(destinationId!)) {
      sum += amountPaise;
    }
    return sum;
  }
}

class LedgerCursor {
  const LedgerCursor(this.occurredAt, this.id, {this.bucketYm, this.docId});
  final DateTime occurredAt;
  final String id;
  final int? bucketYm;
  final String? docId;
}

class LedgerPage {
  const LedgerPage(this.entries, this.next);
  final List<LedgerEntry> entries;
  final LedgerCursor? next;
}
