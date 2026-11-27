import 'dart:math';

const maxWalletPaise = 100000000;
const maxNoteLength = 200;

enum WalletKind {
  cash('Cash'),
  digital('Digital');

  const WalletKind(this.label);
  final String label;
}

enum EntryKind {
  credit('Credit'),
  debit('Debit'),
  adjustment('Balance adjustment');

  const EntryKind(this.label);
  final String label;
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
    this.entryId,
    this.expectedRevision,
  }) : occurredAt = DateTime.fromMillisecondsSinceEpoch(
         occurredAt.millisecondsSinceEpoch,
         isUtc: true,
       );

  final String operationId;
  final EntryKind kind;
  final WalletKind wallet;
  final int amountPaise;
  final String note;
  final DateTime occurredAt;
  final String? entryId;
  final int? expectedRevision;
  bool get isEdit => entryId != null;

  static String newOperationId() {
    final random = Random.secure();
    final id = StringBuffer();
    for (var index = 0; index < 16; index++) {
      id.write(random.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return id.toString();
  }

  void validate() {
    if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(operationId)) {
      throw const LedgerFailure('TrackX couldn’t identify this operation.');
    }
    if (isEdit) {
      final id = entryId;
      final revision = expectedRevision;
      if (id == null ||
          !RegExp(r'^[0-9a-f]{32}$').hasMatch(id) ||
          revision == null ||
          revision < 0 ||
          kind == EntryKind.adjustment) {
        throw const LedgerFailure('TrackX couldn’t identify this edit.');
      }
      if (occurredAt.isAfter(DateTime.now())) {
        throw const LedgerFailure(
          'Choose a date and time that has already occurred.',
        );
      }
    } else if (expectedRevision != null) {
      throw const LedgerFailure('TrackX couldn’t identify this operation.');
    }
    final minimum = kind == EntryKind.adjustment ? 0 : 1;
    if (amountPaise < minimum || amountPaise > maxWalletPaise) {
      throw const LedgerFailure('The amount is outside the allowed range.');
    }
    if (note.runes.length > maxNoteLength ||
        (kind == EntryKind.adjustment && note.isNotEmpty)) {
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
    EntryKind.debit => -intent.amountPaise,
    EntryKind.adjustment => intent.amountPaise - currentPaise,
  };
  if (delta == 0) {
    throw const LedgerFailure('This wallet already has that balance.');
  }
  validateWalletBalance(currentPaise + delta);
  return delta;
}

void validateWalletBalance(int balancePaise) {
  if (balancePaise < 0) {
    throw const LedgerFailure('This wallet has insufficient funds.');
  }
  if (balancePaise > maxWalletPaise) {
    throw const LedgerFailure('The wallet would exceed ₹10,00,000.00.');
  }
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
  });

  final String id;
  final EntryKind kind;
  final WalletKind wallet;
  final int amountPaise;
  final String note;
  final DateTime occurredAt;
  final int revision;
  final int adjustmentDirection;

  int get signedPaise => switch (kind) {
    EntryKind.credit => amountPaise,
    EntryKind.debit => -amountPaise,
    EntryKind.adjustment => amountPaise * adjustmentDirection,
  };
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
