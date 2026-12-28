import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/services.dart' show rootBundle;
import '../../core/reporting_time.dart';
import 'transaction_pdf.dart';

import '../categories/categories.dart';
import '../home/home_view_model.dart';
import '../ledger/ledger.dart';
import '../onboarding/account_setup.dart';
import '../reminders/reminders.dart';
import '../wallets/wallets.dart';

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
    this.readWalletBalance,
    this.reminders,
    this.categories,
  });

  final ExportIdentity identity;
  final bool Function() isCurrentAccount;
  final LedgerRepository ledger;
  final ReminderRepository? reminders;
  final CategoryRepository? categories;
  final Future<ExportState> Function() readState;
  final Future<WalletBalance> Function()? readWalletBalance;
  final Future<List<Map<String, Object?>>> Function() readReceipts;

  Future<WalletBalance> _resolveBalance(ExportState state) async =>
      await readWalletBalance?.call() ??
      WalletBalance(
        cashPaise: state.cashPaise,
        digitalPaise: state.digitalPaise,
        revision: state.revision,
        lastOperationId: state.lastOperationId,
      );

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

  Future<WalletBalance> reportWallets() async {
    checkAccount();
    final wallets = await _resolveBalance(await readState());
    checkAccount();
    return wallets;
  }

  Future<Uint8List> report({
    required bool csv,
    bool pdf = false,
    required String appVersion,
    DateTime? start,
    DateTime? end,
    EntryKind? kind,
    String? walletId,
    String? categoryId,
  }) async {
    checkAccount();
    final before = await readState();
    final walletState = await _resolveBalance(before);
    final categoryList = categories == null
        ? DefaultCategoryCatalog.allDefaults
        : await categories!.fetchCategories(includeArchived: true);
    final categoryRegistry = CategoryRegistry(categoryList);
    final entries = await _entries(start: start, end: end);
    await _confirmUnchanged(before);
    final selected = entries.where(
      (entry) =>
          (kind == null || entry.kind == kind) &&
          (walletId == null ||
              entry.walletId == walletId ||
              entry.destinationId == walletId) &&
          (categoryId == null ||
              (categoryId == uncategorizedCategoryId
                  ? ((entry.kind == EntryKind.credit ||
                            entry.kind == EntryKind.debit) &&
                        entry.categoryId == null)
                  : entry.categoryId == categoryId)),
    );
    if (pdf) {
      final dates = start == null && end == null
          ? 'Complete history'
          : '${start == null ? "Beginning" : reportingDateLabel(start)} - ${end == null ? "Present" : reportingDateLabel(end.subtract(const Duration(milliseconds: 1)))} (IST)';
      final data = PdfReportData(
        rows: [
          for (final entry in selected)
            (
              date: entry.occurredAt,
              kind: entry.kind,
              category:
                  entry.kind == EntryKind.credit ||
                      entry.kind == EntryKind.debit ||
                      entry.kind == EntryKind.reversal
                  ? categoryRegistry.resolveForEntry(entry).name
                  : '',
              wallet: entry.walletLabelFor(walletState),
              note: entry.note,
              amount: entry.kind == EntryKind.transfer
                  ? entry.amountPaise
                  : entry.signedPaise,
              reversed: entry.reversedByEntryId != null,
            ),
        ],
        period: dates,
        filters:
            '${kind?.label ?? "All transaction types"} | ${walletId == null ? "All wallets" : walletState.nameFor(walletId)} | ${categoryId == null
                ? "All categories"
                : categoryId == uncategorizedCategoryId
                ? uncategorizedCategoryName
                : categoryRegistry.byId(categoryId)?.name ?? categoryId}',
        generatedAt: DateTime.now(),
        logo: (await rootBundle.load(
          'assets/branding/trackx-mark.png',
        )).buffer.asUint8List(),
        font: await rootBundle.load('assets/fonts/Inter-Variable.ttf'),
        fallbackFonts: [
          await rootBundle.load('assets/fonts/NotoSansDevanagari-Variable.ttf'),
          await rootBundle.load('assets/fonts/NotoSansTamil-Variable.ttf'),
        ],
      );
      final result = await compute(generateTransactionPdf, data);
      checkAccount();
      if (result.length > maxExportBytes) {
        throw const ExportFailure(
          'This export exceeds the 16 MiB file limit. Choose a shorter period.',
        );
      }
      return result;
    }
    return _encode(
      csv
          ? transactionCsv(
              selected,
              wallets: walletState,
              categories: categoryRegistry,
            )
          : jsonEncode({
              'format': 'trackx-report',
              'version': walletState.schemaVersion >= 2 ? 2 : 1,
              'appVersion': appVersion,
              'exportedAt': DateTime.now().toUtc().toIso8601String(),
              'currency': 'INR',
              'filter': {
                'fromInclusive': start?.toUtc().toIso8601String(),
                'toExclusive': end?.toUtc().toIso8601String(),
                'kind': kind?.name,
                'walletId': ?walletId,
                'categoryId': ?categoryId,
              },
              if (walletState.schemaVersion >= 2)
                'wallets': [
                  for (final w in walletState.allKnownSummaries)
                    {
                      'id': w.id,
                      'name': w.name,
                      'balancePaise': w.balancePaise,
                      'archived': w.archived,
                    },
                ],
              'transactions': selected
                  .map(
                    (entry) => _entryJson(
                      entry,
                      wallets: walletState,
                      categories: categoryRegistry,
                    ),
                  )
                  .toList(),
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
    final walletState = await _resolveBalance(before);
    final categoryList = categories == null
        ? DefaultCategoryCatalog.allDefaults
        : await categories!.fetchCategories(includeArchived: true);
    final categoryRegistry = CategoryRegistry(categoryList);
    final entries = await _entries();
    final receipts = await readReceipts();
    final reminderRepo = reminders;
    final reminderDefs = reminderRepo == null
        ? const <FinancialReminder>[]
        : await reminderRepo.fetchReminders();
    final reminderOccs = reminderRepo == null
        ? const <ReminderOccurrenceRecord>[]
        : await reminderRepo.fetchOccurrences();
    await _confirmUnchanged(before);
    final isV2 =
        walletState.schemaVersion >= 2 ||
        reminderDefs.isNotEmpty ||
        reminderOccs.isNotEmpty ||
        categoryList.any(
          (c) => !c.isDefault || c.archived || c.updatedAt != null,
        );
    final data = _encode(
      jsonEncode({
        'format': 'trackx-backup',
        'version': isV2 ? 2 : 1,
        'ledgerSchema': walletState.schemaVersion >= 2 ? 2 : 1,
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
          if (isV2) ...{
            'digitalWallets': [
              for (final w in walletState.digitalWallets)
                {
                  'id': w.id,
                  'name': w.name,
                  'balancePaise': w.balancePaise,
                  'icon': w.icon.name,
                  'color': w.color.name,
                  'archived': false,
                },
            ],
            'archivedWallets': [
              for (final w in walletState.archivedWallets)
                {
                  'id': w.id,
                  'name': w.name,
                  'balancePaise': w.balancePaise,
                  'icon': w.icon.name,
                  'color': w.color.name,
                  'archived': true,
                },
            ],
          },
        },
        'transactions': entries
            .map(
              (entry) => _entryJson(
                entry,
                wallets: walletState,
                categories: categoryRegistry,
              ),
            )
            .toList(),
        'receipts': receipts,
        if (isV2) ...{
          'categories': [for (final c in categoryList) c.toJson()],
          'reminders': [
            for (final r in reminderDefs)
              {
                'id': r.id,
                'title': r.title,
                'category': r.category.name,
                if (r.defaultDebitCategoryId != null)
                  'defaultDebitCategoryId': r.defaultDebitCategoryId,
                if (r.defaultDebitCategoryNameSnapshot != null)
                  'defaultDebitCategoryNameSnapshot':
                      r.defaultDebitCategoryNameSnapshot,
                'amountPaise': r.amountPaise,
                'walletId': r.walletId,
                'walletName': walletState.nameFor(r.walletId),
                'frequency': r.frequency.storageName,
                'interval': r.interval,
                'startDay': r.startDay,
                'endDay': ?r.endDay,
                'timeMinutes': r.timeMinutes,
                'monthEndPolicy': r.monthEndPolicy.storageName,
                'advanceDays': r.advanceDays,
                'note': r.note,
                'status': r.status.name,
              },
          ],
          'reminderOccurrences': [
            for (final o in reminderOccs)
              {
                'reminderId': o.reminderId,
                'occurrenceKey': o.occurrenceKey,
                'scheduledAt': o.scheduledAt.millisecondsSinceEpoch,
                'state': o.state.name,
                'walletId': o.walletId,
                if (o.snoozedUntil != null)
                  'snoozedUntil': o.snoozedUntil!.millisecondsSinceEpoch,
                'entryId': ?o.entryId,
                'operationId': ?o.operationId,
                'recordedAmountPaise': ?o.recordedAmountPaise,
                'reversedByEntryId': ?o.reversedByEntryId,
              },
          ],
        },
      }),
    );
    inspectBackup(data, identity);
    return data;
  }

  Future<void> _confirmUnchanged(ExportState before) async {
    checkAccount();
    final current = await readState();
    checkAccount();
    if (current.username != before.username ||
        current.nickname != before.nickname ||
        current.cashPaise != before.cashPaise ||
        current.digitalPaise != before.digitalPaise ||
        current.revision != before.revision ||
        current.lastOperationId != before.lastOperationId ||
        current.profileStamp != before.profileStamp ||
        current.walletStamp != before.walletStamp) {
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

Map<String, Object?> _entryJson(
  LedgerEntry entry, {
  WalletBalance? wallets,
  CategoryRegistry? categories,
}) {
  final isCategorizable =
      entry.kind == EntryKind.credit ||
      entry.kind == EntryKind.debit ||
      entry.kind == EntryKind.reversal;
  final resolvedCat = isCategorizable && categories != null
      ? categories.resolveForEntry(entry).name
      : entry.categoryNameSnapshot;
  return {
    'id': entry.id,
    'kind': entry.kind.name,
    'wallet': entry.walletId,
    if (wallets != null || entry.walletNameSnapshot != null)
      'walletName': entry.walletName(wallets),
    'walletNameSnapshot': ?entry.walletNameSnapshot,
    if (entry.destinationId case final destination?) ...{
      'destination': destination,
      if (wallets != null || entry.destinationNameSnapshot != null)
        'destinationName': entry.destinationName(wallets),
      'destinationNameSnapshot': ?entry.destinationNameSnapshot,
    },
    'categoryId': ?entry.categoryId,
    if (resolvedCat != null && isCategorizable) 'categoryName': resolvedCat,
    'categoryNameSnapshot': ?entry.categoryNameSnapshot,
    'reminderId': ?entry.reminderId,
    'reminderOccurrenceKey': ?entry.reminderOccurrenceKey,
    'amountPaise': entry.amountPaise,
    'adjustmentDirection': entry.adjustmentDirection,
    'note': entry.note,
    'occurredAt': entry.occurredAt.millisecondsSinceEpoch,
    'revision': entry.revision,
    'reversesEntryId': ?entry.reversesEntryId,
    'reversedByEntryId': ?entry.reversedByEntryId,
  };
}

String transactionCsv(
  Iterable<LedgerEntry> entries, {
  WalletBalance? wallets,
  CategoryRegistry? categories,
}) {
  final out = StringBuffer(
    'id,type,amount_inr,wallet,source_wallet,destination_wallet,note,occurred_at_utc,adjustment_direction,reverses_entry_id,reversed_by_entry_id,reversal_direction,wallet_id,destination_wallet_id,category_id,category\r\n',
  );
  for (final entry in entries) {
    final transfer = entry.kind == EntryKind.transfer;
    final paise = entry.amountPaise;
    final srcName = wallets == null
        ? entry.walletId
        : entry.walletName(wallets);
    final dstName = entry.destinationId == null
        ? ''
        : (wallets == null
              ? entry.destinationId!
              : entry.destinationName(wallets)!);
    final isCategorizable =
        entry.kind == EntryKind.credit ||
        entry.kind == EntryKind.debit ||
        entry.kind == EntryKind.reversal;
    final catName = !isCategorizable
        ? ''
        : (categories?.resolveForEntry(entry).name ??
              entry.categoryNameSnapshot ??
              (entry.categoryId == null ? uncategorizedCategoryName : ''));
    out.write(
      [
        _csv(entry.id),
        _csv(entry.kind.name),
        '${paise ~/ 100}.${(paise % 100).toString().padLeft(2, '0')}',
        _csv(srcName),
        _csv(transfer ? srcName : ''),
        _csv(dstName),
        _csv(entry.note),
        _csv(entry.occurredAt.toUtc().toIso8601String()),
        entry.kind == EntryKind.adjustment ? entry.adjustmentDirection : '',
        _csv(entry.reversesEntryId ?? ''),
        _csv(entry.reversedByEntryId ?? ''),
        entry.kind == EntryKind.reversal ? entry.adjustmentDirection : '',
        _csv(entry.walletId),
        _csv(entry.destinationId ?? ''),
        _csv(entry.categoryId ?? ''),
        _csv(catName),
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
  int activeDigitalCount,
  int archivedWalletCount,
  int reminderCount,
  DateTime exportedAt,
});

BackupPreview inspectBackup(Uint8List bytes, ExportIdentity identity) {
  try {
    if (bytes.length > maxExportBytes) throw const FormatException();
    final data = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    final version = data['version'];
    final schema = data['ledgerSchema'];
    if (data['format'] != 'trackx-backup' ||
        version is! int ||
        (version != 1 && version != 2) ||
        schema is! int ||
        (schema != 1 && schema != 2) ||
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
    if ((version == 1 &&
            (schema != 1 || wallet.containsKey('digitalWallets'))) ||
        (version == 2 && !wallet.containsKey('digitalWallets'))) {
      throw const FormatException();
    }
    final cash = wallet['cashPaise'] as int;
    final digital = wallet['digitalPaise'] as int;
    verifyWalletInvariant(cash, digital);

    final activeDigitalBalances = <String, int>{};
    var activeDigitalCount = 1;
    var archivedWalletCount = 0;
    if (schema == 2 || wallet.containsKey('digitalWallets')) {
      final rawDigital = wallet['digitalWallets'] as List<dynamic>;
      if (rawDigital.isEmpty || rawDigital.length > maxActiveDigitalWallets) {
        throw const FormatException();
      }
      var sum = 0;
      for (final raw in rawDigital) {
        final item = raw as Map<String, dynamic>;
        final id = item['id'] as String;
        final name = item['name'] as String;
        final bal = item['balancePaise'] as int;
        if (!isValidDigitalWalletId(id) ||
            validateWalletName(name) != null ||
            activeDigitalBalances.containsKey(id)) {
          throw const FormatException();
        }
        validateWalletBalance(bal);
        activeDigitalBalances[id] = bal;
        sum += bal;
      }
      if (sum != digital) throw const FormatException();
      activeDigitalCount = activeDigitalBalances.length;
      final rawArchived =
          wallet['archivedWallets'] as List<dynamic>? ?? const [];
      archivedWalletCount = rawArchived.length;
    } else {
      validateWalletBalance(digital);
      activeDigitalBalances[defaultDigitalWalletId] = digital;
    }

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
    if (!reconcileLedgerEntries(
      indexed.values,
      cashPaise: cash,
      digitalBalances: activeDigitalBalances,
    ).matches) {
      throw const FormatException();
    }
    final ids = <String>{};
    (int, int)? newest;
    (int, int)? latestTime;
    var latestIsCurrent = false;
    var walletLifecycleReceipts = 0;
    var openingBalanceReceipts = 0;
    final cloud = identity.realm.startsWith('firebase:');
    final revisions = <(String, int)>{};
    for (final raw in receipts) {
      final receipt = raw as Map<String, dynamic>;
      final receiptOpId = receipt['operationId'] as String?;
      if (receipt['version'] == 2 && receipt.containsKey('action')) {
        if (receiptOpId == null || !ids.add(receiptOpId)) {
          throw const FormatException();
        }
        walletLifecycleReceipts++;
        if (receipt['action'] == 'wallet_add' &&
            (receipt['amountPaise'] as int) > 0) {
          openingBalanceReceipts++;
          expectedReceipts -=
              1; // already counted inside indexed adjustment revision+1
        }
        if (cloud) {
          final stamp = receipt['serverCreatedAt'] as Map<String, dynamic>;
          final seconds = stamp['seconds'] as int;
          final nanos = stamp['nanoseconds'] as int;
          final time = (seconds, nanos);
          final previous = newest;
          if (previous == null ||
              seconds > previous.$1 ||
              (seconds == previous.$1 && nanos > previous.$2)) {
            newest = time;
          }
          if (receiptOpId == latest) latestTime = time;
        }
        if (receiptOpId == latest) latestIsCurrent = true;
        continue;
      }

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
              (entry.walletId != intent.walletId ||
                  entry.destinationId != intent.destinationId ||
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
    if (expectedReceipts +
            walletLifecycleReceipts +
            openingBalanceReceipts -
            openingBalanceReceipts !=
        receipts.length) {
      throw const FormatException();
    }
    if (revision == 0
        ? latest.isNotEmpty
        : !latestIsCurrent || (cloud && latestTime != newest)) {
      throw const FormatException();
    }
    final reminderList = data['reminders'] as List<dynamic>? ?? const [];
    return (
      transactions: rows.length,
      receipts: receipts.length,
      cashPaise: cash,
      digitalPaise: digital,
      activeDigitalCount: activeDigitalCount,
      archivedWalletCount: archivedWalletCount,
      reminderCount: reminderList.length,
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
          original.walletId != entry.walletId ||
          original.signedPaise != -entry.signedPaise) {
        throw const FormatException();
      }
    }
  }
}

LedgerEntry _decodeEntry(Map<String, dynamic> row) {
  final id = row['id'] as String;
  final kind = EntryKind.values.byName(row['kind'] as String);
  final wallet = row['wallet'] as String;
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
      !isValidWalletId(wallet) ||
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
          ? (destination == null ||
                !isValidWalletId(destination) ||
                destination == wallet)
          : row.containsKey('destination'))) {
    throw const FormatException();
  }
  return LedgerEntry(
    id: id,
    kind: kind,
    walletId: wallet,
    destinationId: destination,
    walletNameSnapshot: row['walletNameSnapshot'] as String?,
    destinationNameSnapshot: row['destinationNameSnapshot'] as String?,
    categoryId: row['categoryId'] as String?,
    categoryNameSnapshot: row['categoryNameSnapshot'] as String?,
    reminderId: row['reminderId'] as String?,
    reminderOccurrenceKey: row['reminderOccurrenceKey'] as String?,
    amountPaise: amount,
    note: note,
    revision: revision,
    adjustmentDirection: direction,
    reversesEntryId: reverses,
    reversedByEntryId: reversedBy,
    occurredAt: occurredAt,
  );
}
