import 'dart:convert';
import 'dart:typed_data';

import '../ledger/ledger.dart';
import '../onboarding/account_setup.dart';

const maxExportRecords = 10000;
const maxExportBytes = 16 * 1024 * 1024;
final _firstLedgerTime = DateTime.utc(1);
final _lastLedgerDay = DateTime.utc(10000);

bool _validLedgerTime(DateTime date) =>
    !date.isBefore(_firstLedgerTime) && date.isBefore(_lastLedgerDay);

typedef ExportIdentity = ({String realm, String uid});
typedef ExportState = ({
  String username,
  String nickname,
  int cashPaise,
  int digitalPaise,
  int revision,
  String lastOperationId,
  String profileStamp,
  String walletStamp,
});

class FinancialExport {
  const FinancialExport({
    required this.identity,
    required this.isCurrentAccount,
    required this.ledger,
    required this.readState,
    required this.readReceipts,
  });

  final ExportIdentity identity;
  final bool Function() isCurrentAccount;
  final LedgerRepository ledger;
  final Future<ExportState> Function() readState;
  final Future<List<Map<String, Object?>>> Function() readReceipts;

  void checkAccount() {
    if (!isCurrentAccount()) {
      throw const ExportFailure('Your account changed. Open Settings again.');
    }
  }

  Future<List<LedgerEntry>> _entries({DateTime? start, DateTime? end}) async {
    final entries = <LedgerEntry>[];
    LedgerCursor? after;
    do {
      checkAccount();
      final page = await ledger.fetchPage(start: start, end: end, after: after);
      entries.addAll(page.entries);
      if (entries.length > maxExportRecords) {
        throw const ExportFailure(
          'This export exceeds 10,000 transactions. Choose a shorter report period.',
        );
      }
      after = page.next;
    } while (after != null);
    return entries;
  }

  Future<Uint8List> report({
    required bool csv,
    required String appVersion,
    DateTime? start,
    DateTime? end,
    EntryKind? kind,
  }) async {
    checkAccount();
    final before = await readState();
    final entries = await _entries(start: start, end: end);
    await _confirmUnchanged(before);
    final selected = entries.where(
      (entry) => kind == null || entry.kind == kind,
    );
    return _encode(
      csv
          ? transactionCsv(selected)
          : jsonEncode({
              'format': 'trackx-report',
              'version': 1,
              'appVersion': appVersion,
              'exportedAt': DateTime.now().toUtc().toIso8601String(),
              'currency': 'INR',
              'filter': {
                'fromInclusive': start?.toUtc().toIso8601String(),
                'toExclusive': end?.toUtc().toIso8601String(),
                'kind': kind?.name,
              },
              'transactions': selected.map(_entryJson).toList(),
            }),
    );
  }

  Future<Uint8List> backup(String appVersion) async {
    checkAccount();
    final before = await readState();
    if (before.revision > maxExportRecords) {
      throw const ExportFailure(
        'This account exceeds 10,000 backup operations.',
      );
    }
    final entries = await _entries();
    final receipts = await readReceipts();
    await _confirmUnchanged(before);
    final data = _encode(
      jsonEncode({
        'format': 'trackx-backup',
        'version': 1,
        'ledgerSchema': 1,
        'appVersion': appVersion,
        'exportedAt': DateTime.now().toUtc().toIso8601String(),
        'currency': 'INR',
        'owner': {'realm': identity.realm, 'uid': identity.uid},
        'profile': {'username': before.username, 'nickname': before.nickname},
        'wallet': {
          'cashPaise': before.cashPaise,
          'digitalPaise': before.digitalPaise,
          'revision': before.revision,
          'lastOperationId': before.lastOperationId,
        },
        'transactions': entries.map(_entryJson).toList(),
        'receipts': receipts,
      }),
    );
    inspectBackup(data, identity);
    return data;
  }

  Future<void> _confirmUnchanged(ExportState before) async {
    checkAccount();
    final current = await readState();
    checkAccount();
    if (current != before) {
      throw const ExportFailure(
        'Your ledger or profile changed during export. Try again.',
      );
    }
  }
}

class ExportFailure implements Exception {
  const ExportFailure(this.message);
  final String message;
}

Uint8List _encode(String text) {
  final data = utf8.encode(text);
  if (data.length > maxExportBytes) {
    throw const ExportFailure('This export exceeds the 16 MiB file limit.');
  }
  return Uint8List.fromList(data);
}

Map<String, Object?> _entryJson(LedgerEntry entry) => {
  'id': entry.id,
  'kind': entry.kind.name,
  'wallet': entry.wallet.name,
  if (entry.destination case final destination?)
    'destination': destination.name,
  'amountPaise': entry.amountPaise,
  'adjustmentDirection': entry.adjustmentDirection,
  'note': entry.note,
  'occurredAt': entry.occurredAt.millisecondsSinceEpoch,
  'revision': entry.revision,
  'reversesEntryId': ?entry.reversesEntryId,
  'reversedByEntryId': ?entry.reversedByEntryId,
};

String transactionCsv(Iterable<LedgerEntry> entries) {
  final out = StringBuffer(
    'id,type,amount_inr,wallet,source_wallet,destination_wallet,note,occurred_at_utc,adjustment_direction,reverses_entry_id,reversed_by_entry_id,reversal_direction\r\n',
  );
  for (final entry in entries) {
    final transfer = entry.kind == EntryKind.transfer;
    final paise = entry.amountPaise;
    out.write(
      [
        _csv(entry.id),
        _csv(entry.kind.name),
        '${paise ~/ 100}.${(paise % 100).toString().padLeft(2, '0')}',
        _csv(entry.wallet.name),
        _csv(transfer ? entry.wallet.name : ''),
        _csv(entry.destination?.name ?? ''),
        _csv(entry.note),
        _csv(entry.occurredAt.toUtc().toIso8601String()),
        entry.kind == EntryKind.adjustment ? entry.adjustmentDirection : '',
        _csv(entry.reversesEntryId ?? ''),
        _csv(entry.reversedByEntryId ?? ''),
        entry.kind == EntryKind.reversal ? entry.adjustmentDirection : '',
      ].join(','),
    );
    out.write('\r\n');
  }
  return out.toString();
}

String _csv(String value) {
  final unsafe = RegExp(r'^[\s\u200B\uFEFF]*[=+\-@＝＋－＠]|^[\t\r\n]');
  final safe = unsafe.hasMatch(value) ? "'$value" : value;
  return '"${safe.replaceAll('"', '""')}"';
}

typedef BackupPreview = ({
  int transactions,
  int receipts,
  int cashPaise,
  int digitalPaise,
  DateTime exportedAt,
});

BackupPreview inspectBackup(Uint8List bytes, ExportIdentity identity) {
  try {
    if (bytes.length > maxExportBytes) throw const FormatException();
    final data = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    if (data['format'] != 'trackx-backup' ||
        data['version'] is! int ||
        data['version'] != 1 ||
        data['ledgerSchema'] is! int ||
        data['ledgerSchema'] != 1 ||
        data['currency'] != 'INR' ||
        data['appVersion'] is! String ||
        (data['appVersion'] as String).isEmpty) {
      throw const FormatException();
    }
    final owner = data['owner'] as Map<String, dynamic>;
    if (owner['realm'] != identity.realm || owner['uid'] != identity.uid) {
      throw const ExportFailure(
        'This backup belongs to a different account or environment.',
      );
    }
    final profile = data['profile'] as Map<String, dynamic>;
    if (ProfileDraft.validateName(profile['username'] as String?) != null ||
        ProfileDraft.validateName(profile['nickname'] as String?) != null) {
      throw const FormatException();
    }
    final wallet = data['wallet'] as Map<String, dynamic>;
    final cash = wallet['cashPaise'] as int;
    final digital = wallet['digitalPaise'] as int;
    verifyWalletInvariant(cash, digital);
    final revision = wallet['revision'] as int;
    final latest = wallet['lastOperationId'] as String;
    final rows = data['transactions'] as List<dynamic>;
    final receipts = data['receipts'] as List<dynamic>;
    if (revision < 0 ||
        revision > maxExportRecords ||
        receipts.length != revision ||
        rows.length > revision) {
      throw const FormatException();
    }
    final indexed = <String, LedgerEntry>{};
    var expectedReceipts = 0;
    for (final raw in rows) {
      final row = raw as Map<String, dynamic>;
      final entry = _decodeEntry(row);
      if (indexed.containsKey(entry.id) || entry.revision >= revision) {
        throw const FormatException();
      }
      indexed[entry.id] = entry;
      expectedReceipts += entry.revision + 1;
    }
    _verifyReversalLinks(indexed);
    if (expectedReceipts != receipts.length ||
        !reconcileLedgerEntries(
          indexed.values,
          cashPaise: cash,
          digitalPaise: digital,
        ).matches) {
      throw const FormatException();
    }
    final ids = <String>{};
    (int, int)? newest;
    (int, int)? latestTime;
    var latestIsCurrent = false;
    final cloud = identity.realm.startsWith('firebase:');
    final revisions = <(String, int)>{};
    for (final raw in receipts) {
      final receipt = raw as Map<String, dynamic>;
      final intent = LedgerIntent.fromRecoveryJson(receipt);
      intent.validateAt(_lastLedgerDay);
      if (!_validLedgerTime(intent.occurredAt)) throw const FormatException();
      if (cloud) {
        final stamp = receipt['serverCreatedAt'] as Map<String, dynamic>;
        final seconds = stamp['seconds'] as int;
        final nanos = stamp['nanoseconds'] as int;
        if (seconds < -62135596800 ||
            seconds > 253402300799 ||
            nanos < 0 ||
            nanos >= 1000000000) {
          throw const FormatException();
        }
        final time = (seconds, nanos);
        final previous = newest;
        if (previous == null ||
            seconds > previous.$1 ||
            (seconds == previous.$1 && nanos > previous.$2)) {
          newest = time;
        }
        if (intent.operationId == latest) latestTime = time;
      }
      final entry = indexed[intent.resultEntryId];
      final result = intent.resultRevision;
      final original = indexed[intent.entryId];
      if (intent.isReversal &&
          (original == null ||
              original.revision != intent.expectedRevision ||
              entry?.reversesEntryId != original.id)) {
        throw const FormatException();
      }
      if (entry == null ||
          entry.kind != intent.kind ||
          !ids.add(intent.operationId) ||
          !revisions.add((entry.id, result)) ||
          result > entry.revision ||
          (result == entry.revision &&
              (entry.wallet != intent.wallet ||
                  entry.destination != intent.destination ||
                  entry.note != intent.note ||
                  entry.occurredAt != intent.occurredAt ||
                  (entry.kind != EntryKind.adjustment &&
                      entry.amountPaise != intent.amountPaise)))) {
        throw const FormatException();
      }
      if (intent.operationId == latest) {
        latestIsCurrent = result == entry.revision;
      }
    }
    if (revision == 0
        ? latest.isNotEmpty
        : !latestIsCurrent || (cloud && latestTime != newest)) {
      throw const FormatException();
    }
    return (
      transactions: rows.length,
      receipts: receipts.length,
      cashPaise: cash,
      digitalPaise: digital,
      exportedAt: DateTime.parse(data['exportedAt'] as String).toUtc(),
    );
  } on ExportFailure {
    rethrow;
  } catch (error) {
    if (error is! FormatException &&
        error is! TypeError &&
        error is! ArgumentError &&
        error is! LedgerFailure) {
      rethrow;
    }
    throw const ExportFailure(
      'The backup format or financial records could not be verified.',
    );
  }
}

void _verifyReversalLinks(Map<String, LedgerEntry> entries) {
  for (final entry in entries.values) {
    final reversalId = entry.reversedByEntryId;
    if (reversalId != null &&
        entries[reversalId]?.reversesEntryId != entry.id) {
      throw const FormatException();
    }
    if (entry.kind == EntryKind.reversal) {
      final original = entries[entry.reversesEntryId];
      if (original == null ||
          !original.kind.canReverse ||
          original.reversedByEntryId != entry.id ||
          original.wallet != entry.wallet ||
          original.signedPaise != -entry.signedPaise) {
        throw const FormatException();
      }
    }
  }
}

LedgerEntry _decodeEntry(Map<String, dynamic> row) {
  final id = row['id'] as String;
  final kind = EntryKind.values.byName(row['kind'] as String);
  final wallet = WalletKind.values.byName(row['wallet'] as String);
  final destination = row['destination'] as String?;
  final amount = row['amountPaise'] as int;
  final direction = row['adjustmentDirection'] as int;
  final revision = row['revision'] as int;
  final note = row['note'] as String;
  final reversedBy = row['reversedByEntryId'] as String?;
  final reverses = row['reversesEntryId'] as String?;
  final reversal = kind == EntryKind.reversal;
  final occurredAt = DateTime.fromMillisecondsSinceEpoch(
    row['occurredAt'] as int,
    isUtc: true,
  );
  if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(id) ||
      !_validLedgerTime(occurredAt) ||
      amount < 1 ||
      amount > maxWalletPaise ||
      revision < 0 ||
      note.runes.length > maxNoteLength ||
      (kind == EntryKind.adjustment || reversal
          ? direction.abs() != 1 || revision != 0 || note.isNotEmpty
          : direction != 0) ||
      (reversal ? reverses == null : row.containsKey('reversesEntryId')) ||
      (row.containsKey('reversedByEntryId') &&
          (!kind.canReverse || reversedBy == null)) ||
      (kind == EntryKind.transfer
          ? destination != wallet.other.name
          : row.containsKey('destination'))) {
    throw const FormatException();
  }
  return LedgerEntry(
    id: id,
    kind: kind,
    wallet: wallet,
    destination: destination == null
        ? null
        : WalletKind.values.byName(destination),
    amountPaise: amount,
    note: note,
    revision: revision,
    adjustmentDirection: direction,
    reversesEntryId: reverses,
    reversedByEntryId: reversedBy,
    occurredAt: occurredAt,
  );
}
