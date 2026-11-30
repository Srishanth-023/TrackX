import 'dart:math';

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
  reversal('Reversal');

  const EntryKind(this.label);
  final String label;

  bool get canReverse => this == credit || this == debit;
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
    required this.wallet,
    required this.amountPaise,
    required this.note,
    required DateTime occurredAt,
    this.destination,
    this.entryId,
    this.expectedRevision,
  }) : occurredAt = DateTime.fromMillisecondsSinceEpoch(
         occurredAt.millisecondsSinceEpoch,
         isUtc: true,
       );

  final String operationId;
  final EntryKind kind;
  final WalletKind wallet;
  final WalletKind? destination;
  final int amountPaise;
  final String note;
  final DateTime occurredAt;
  final String? entryId;
  final int? expectedRevision;
  bool get isReversal => kind == EntryKind.reversal;
  bool get isEdit => entryId != null && !isReversal;
  String get resultEntryId => isEdit ? entryId! : operationId;
  int get resultRevision => isEdit ? expectedRevision! + 1 : 0;

  factory LedgerIntent.reverse(LedgerEntry entry) => LedgerIntent(
    operationId: newOperationId(),
    kind: EntryKind.reversal,
    wallet: entry.wallet,
    amountPaise: entry.amountPaise,
    note: '',
    occurredAt: DateTime.now(),
    entryId: entry.id,
    expectedRevision: entry.revision,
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
    'wallet': wallet.name,
    if (destination case final target?) 'destination': target.name,
    'amountPaise': amountPaise,
    'note': note,
    'occurredAt': occurredAt.millisecondsSinceEpoch,
    'entryId': entryId,
    'expectedRevision': expectedRevision,
  };

  factory LedgerIntent.fromRecoveryJson(Map<String, dynamic> json) {
    if (json['version'] != 1) {
      throw const FormatException('Unsupported recovery format.');
    }
    return LedgerIntent(
      operationId: json['operationId'] as String,
      kind: EntryKind.values.byName(json['kind'] as String),
      wallet: WalletKind.values.byName(json['wallet'] as String),
      destination: switch (json['destination']) {
        final String target => WalletKind.values.byName(target),
        null => null,
        _ => throw const FormatException('Invalid destination wallet.'),
      },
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
    if (kind == EntryKind.transfer
        ? destination != wallet.other
        : destination != null) {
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
    EntryKind.credit => intent.amountPaise,
    EntryKind.debit || EntryKind.transfer => -intent.amountPaise,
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
  int digitalDelta,
})
planLedgerMutation(
  LedgerIntent intent, {
  required int cashPaise,
  required int digitalPaise,
  LedgerEntry? previous,
}) {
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
          previous.wallet != intent.wallet ||
          previous.amountPaise != intent.amountPaise)) {
    throw const LedgerFailure(
      'TrackX couldn’t verify the original transaction.',
    );
  }
  final adjustment = intent.kind == EntryKind.adjustment
      ? ledgerDelta(
          intent,
          intent.wallet == WalletKind.cash ? cashPaise : digitalPaise,
        )
      : 0;
  final entry = LedgerEntry(
    id: intent.resultEntryId,
    kind: intent.kind,
    wallet: intent.wallet,
    destination: intent.destination,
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
  final cashDelta =
      entry.contributionTo(WalletKind.cash) -
      (replaced?.contributionTo(WalletKind.cash) ?? 0);
  final digitalDelta =
      entry.contributionTo(WalletKind.digital) -
      (replaced?.contributionTo(WalletKind.digital) ?? 0);
  // Check the source first so an unaffordable transfer reports insufficient funds.
  if (entry.kind == EntryKind.transfer && entry.wallet == WalletKind.digital) {
    validateWalletBalance(digitalPaise + digitalDelta);
  }
  validateWalletBalance(cashPaise + cashDelta);
  validateWalletBalance(digitalPaise + digitalDelta);
  return (
    entry: entry,
    reversedOriginal: intent.isReversal
        ? previous!.markReversed(entry.id)
        : null,
    cashDelta: cashDelta,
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
  validateWalletBalance(digitalPaise);
}

({int cashPaise, int digitalPaise, int totalPaise, bool matches})
reconcileLedgerEntries(
  Iterable<LedgerEntry> entries, {
  required int cashPaise,
  required int digitalPaise,
  int openingCashPaise = 0,
  int openingDigitalPaise = 0,
}) {
  var cash = openingCashPaise;
  var digital = openingDigitalPaise;
  for (final entry in entries) {
    cash += entry.contributionTo(WalletKind.cash);
    digital += entry.contributionTo(WalletKind.digital);
  }
  final total = cash + digital;
  return (
    cashPaise: cash,
    digitalPaise: digital,
    totalPaise: total,
    matches: cash == cashPaise && digital == digitalPaise,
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
  const LedgerEntry({
    required this.id,
    required this.kind,
    required this.wallet,
    required this.amountPaise,
    required this.note,
    required this.occurredAt,
    required this.revision,
    required this.adjustmentDirection,
    this.destination,
    this.reversesEntryId,
    this.reversedByEntryId,
  });

  final String id;
  final EntryKind kind;
  final WalletKind wallet;
  final WalletKind? destination;
  final int amountPaise;
  final String note;
  final DateTime occurredAt;
  final int revision;
  final int adjustmentDirection;
  final String? reversesEntryId;
  final String? reversedByEntryId;

  LedgerEntry markReversed(String reversalId) => LedgerEntry(
    id: id,
    kind: kind,
    wallet: wallet,
    destination: destination,
    amountPaise: amountPaise,
    note: note,
    occurredAt: occurredAt,
    revision: revision,
    adjustmentDirection: adjustmentDirection,
    reversedByEntryId: reversalId,
  );

  String get walletLabel => switch (destination) {
    final target? => '${wallet.label} → ${target.label}',
    null => wallet.label,
  };

  int get signedPaise => switch (kind) {
    EntryKind.credit => amountPaise,
    EntryKind.debit || EntryKind.transfer => -amountPaise,
    EntryKind.adjustment ||
    EntryKind.reversal => amountPaise * adjustmentDirection,
  };

  int contributionTo(WalletKind target) {
    if (wallet == target) return signedPaise;
    return destination == target ? amountPaise : 0;
  }
}

class LedgerCursor {
  const LedgerCursor(this.occurredAt, this.id);
  final DateTime occurredAt;
  final String id;
}

class LedgerPage {
  const LedgerPage(this.entries, this.next);
  final List<LedgerEntry> entries;
  final LedgerCursor? next;
}
