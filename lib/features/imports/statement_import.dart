import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../core/reporting_time.dart';
import '../ledger/ledger.dart';

const maxStatementRows = 300;

class StatementRow {
  const StatementRow({
    required this.id,
    required this.raw,
    required this.date,
    required this.hasTime,
    required this.kind,
    required this.amountPaise,
    required this.description,
    required this.reference,
  });
  final String id;
  final String raw;
  final DateTime? date;
  final bool hasTime;
  final EntryKind? kind;
  final int? amountPaise;
  final String description;
  final String? reference;
}

class StatementPreview {
  const StatementPreview(this.issuer, this.rows, this.duplicateRows);
  final String issuer;
  final List<StatementRow> rows;
  final int duplicateRows;
}

class StatementFailure implements Exception {
  const StatementFailure(this.message);
  final String message;
}

abstract interface class StatementParser {
  StatementPreview parse(List<String> pages);
}

/// Provider names are detection hints only. No provider-specific column
/// mapping is trusted without a representative, verified statement fixture.
class GenericStatementParser implements StatementParser {
  const GenericStatementParser();
  static const _issuers = <String, String>{
    'state bank of india|\\bsbi\\b': 'SBI',
    'hdfc': 'HDFC Bank',
    'icici': 'ICICI Bank',
    'axis bank': 'Axis Bank',
    'kotak': 'Kotak Bank',
    'canara bank': 'Canara Bank',
    'indian overseas bank|\\biob\\b': 'Indian Overseas Bank',
    'indian bank': 'Indian Bank',
    'punjab national bank|\\bpnb\\b': 'PNB',
    'bank of baroda': 'Bank of Baroda',
    'union bank': 'Union Bank',
    'federal bank': 'Federal Bank',
    'google pay|\\bgpay\\b': 'Google Pay',
    'phonepe': 'PhonePe',
    'paytm': 'Paytm',
    '\\bbhim\\b': 'BHIM',
  };

  static final _dateStart = RegExp(
    r'^\s*(\d{4}[-/]\d{1,2}[-/]\d{1,2}|\d{1,2}[-/.]\d{1,2}[-/.]\d{2,4}|\d{1,2}[- ](?:Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:tember)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)[- ]\d{2,4}|(?:Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:tember)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?) +\d{1,2},? +\d{4})(?=\s|T|[|,]|$)',
    caseSensitive: false,
  );
  static final _time = RegExp(
    r'^\s*(?:[|T]\s*)?(\d{1,2}):(\d{2})(?::(\d{2}))?\s*(AM|PM)?(?=\s|[|,]|$)',
    caseSensitive: false,
  );
  static final _money = RegExp(
    r'(?:₹|INR|Rs\.?)?\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)',
    caseSensitive: false,
  );
  static final _directionAmount = RegExp(
    r'(?<![0-9.,])(?:₹|INR|Rs\.?)?\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)\s*(CR|DR|CREDIT|DEBIT)\b|\b(CR|DR|CREDIT|DEBIT)\s*[:|]?\s*(?:₹|INR|Rs\.?)?\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)(?![0-9.,])\b',
    caseSensitive: false,
  );
  static final _currencyAmount = RegExp(
    r'(?:₹|INR|Rs\.?)\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)(?![0-9.,])',
    caseSensitive: false,
  );
  static final _signedAmount = RegExp(
    r'(?<![0-9a-z.,])([+-])\s*(?:₹|INR|Rs\.?)?\s*([0-9][0-9,]*\.[0-9]{1,2})(?![0-9.,])',
    caseSensitive: false,
  );
  static final _summary = RegExp(
    r'\b(opening balance|closing balance|brought forward|carried forward|total (?:credits?|debits?|transactions?|withdrawals?|deposits?)|statement (?:period|summary)|available balance|page \d+)\b',
    caseSensitive: false,
  );
  static final _transfer = RegExp(
    r'\b(self transfer|internal transfer|own account|transfer between)\b',
    caseSensitive: false,
  );
  static final _reference = RegExp(
    r'\b(?:UTR|RRN|reference|transaction id|txn id)\s*[:#]?\s*([a-z0-9-]{5,40})',
    caseSensitive: false,
  );

  @override
  StatementPreview parse(List<String> pages) {
    final full = pages.join('\n');
    if (full.trim().isEmpty) {
      throw const StatementFailure(
        'This PDF has no selectable text. Scanned statements require OCR.',
      );
    }
    final issuer =
        _issuers.entries
            .where(
              (item) => RegExp(
                item.key,
                caseSensitive: false,
              ).hasMatch(full.substring(0, full.length.clamp(0, 4000))),
            )
            .firstOrNull
            ?.value ??
        'Unknown provider';
    final rows = <StatementRow>[];
    final seen = <String>{};
    var duplicateRows = 0;
    for (final page in pages) {
      final lines = page.split(RegExp(r'\r?\n'));
      final groups = <String>[];
      String? pending;
      String? header;
      for (final source in lines) {
        final line = source.trim();
        if (line.isEmpty) continue;
        if (_summary.hasMatch(line)) {
          if (pending != null) groups.add(pending);
          pending = null;
          continue;
        }
        final lower = line.toLowerCase();
        if (lower.contains('date') &&
            (lower.contains('debit') || lower.contains('withdrawal')) &&
            (lower.contains('credit') || lower.contains('deposit'))) {
          if (pending != null) groups.add(pending);
          pending = null;
          header = line;
          continue;
        }
        if (_dateStart.hasMatch(line)) {
          if (pending != null) groups.add(pending);
          pending = line;
        } else if (pending != null) {
          // Keep continuation evidence (narration, reference, amount).
          pending = '$pending $line';
        }
      }
      if (pending != null) groups.add(pending);
      for (final raw in groups) {
        if (_summary.hasMatch(raw)) continue;
        final row = _parseRow(raw, header, issuer);
        if (!seen.add(row.id)) {
          duplicateRows++;
          continue;
        }
        rows.add(row);
        if (rows.length > maxStatementRows) {
          throw const StatementFailure(
            'This statement exceeds 300 candidate transactions. Split it into shorter periods.',
          );
        }
      }
    }
    if (rows.isEmpty) {
      throw const StatementFailure(
        'No recognizable transaction dates were found. Try a text-based statement with dated transaction rows.',
      );
    }
    return StatementPreview(issuer, rows, duplicateRows);
  }

  StatementRow _parseRow(String raw, String? header, String issuer) {
    final match = _dateStart.firstMatch(raw)!;
    final day = _parseDate(match[1]!);
    var remaining = raw.substring(match.end);
    final clock = _time.firstMatch(remaining);
    DateTime? date = day;
    bool hasTime = false;
    if (clock != null && day != null) {
      var hour = int.parse(clock[1]!);
      final minute = int.parse(clock[2]!);
      final second = int.tryParse(clock[3] ?? '0')!;
      final meridiem = clock[4]?.toUpperCase();
      if (meridiem != null && hour >= 1 && hour <= 12) {
        hour = hour % 12 + (meridiem == 'PM' ? 12 : 0);
      } else if (meridiem != null) {
        hour = 24;
      }
      if (hour <= 23 && minute <= 59 && second <= 59) {
        date = day.add(Duration(hours: hour, minutes: minute, seconds: second));
        hasTime = true;
      }
      remaining = remaining.substring(clock.end);
    }
    EntryKind? kind;
    int? amount;
    final markers = _directionAmount.allMatches(remaining).toList();
    List<String> cellsFor(String line) => line
        .split(line.contains('|') ? '|' : RegExp(r'\s{2,}|\t+'))
        .map((value) => value.trim())
        .toList();
    if (header != null) {
      // Explicit separators preserve empty debit and credit columns. Positional
      // inference is deliberately disabled for collapsed whitespace tables.
      final names = cellsFor(header)
          .map(
            (value) =>
                value.toLowerCase().replaceAll(RegExp(r'\s*\(inr\)'), ''),
          )
          .toList();
      final cells = cellsFor(raw);
      final debit = names.indexWhere(
        (name) => RegExp(r'^(debits?|withdrawals?)( amount)?$').hasMatch(name),
      );
      final credit = names.indexWhere(
        (name) => RegExp(r'^(credits?|deposits?)( amount)?$').hasMatch(name),
      );
      if (cells.length == names.length && debit >= 0 && credit >= 0) {
        final outgoing = _parseAmount(cells[debit]);
        final incoming = _parseAmount(cells[credit]);
        if ((outgoing ?? 0) > 0 &&
            (incoming ?? 0) == 0 &&
            _emptyOrZero(cells[credit])) {
          kind = EntryKind.debit;
          amount = outgoing;
        } else if ((incoming ?? 0) > 0 &&
            (outgoing ?? 0) == 0 &&
            _emptyOrZero(cells[debit])) {
          kind = EntryKind.credit;
          amount = incoming;
        }
        final narration = names.indexWhere(
          (name) =>
              RegExp(r'^(description|narration|particulars|details)$')
                  .hasMatch(name),
        );
        if (narration >= 0) remaining = cells[narration];
      }
    } else if (markers.length == 1) {
      final mark = markers.single;
      kind = _kind(mark[2] ?? mark[3]!);
      amount = _parseAmount(mark[1] ?? mark[4]!);
      remaining = remaining.replaceRange(mark.start, mark.end, ' ');
    } else if (markers.isEmpty) {
      final signed = _signedAmount.allMatches(remaining).toList();
      final currency = _currencyAmount.allMatches(remaining).toList();
      if (signed.length == 1) {
        final token = signed.single;
        kind = token[1] == '+' ? EntryKind.credit : EntryKind.debit;
        amount = _parseAmount(token[2]!);
        remaining = remaining.replaceRange(token.start, token.end, ' ');
      } else if (currency.length == 1) {
        final value = currency.single;
        amount = _parseAmount(value[1]!);
        final debit = RegExp(
          r'\b(paid to|debited|sent to|payment to)\b',
          caseSensitive: false,
        ).hasMatch(remaining);
        final credit = RegExp(
          r'\b(received from|credited)\b',
          caseSensitive: false,
        ).hasMatch(remaining);
        if (debit != credit) kind = debit ? EntryKind.debit : EntryKind.credit;
        remaining = remaining.replaceRange(value.start, value.end, ' ');
      }
    }
    if (_transfer.hasMatch(raw)) kind = null;
    final reference = _reference.firstMatch(raw)?[1];
    final canonical = raw.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();
    final id = sha256
        .convert(utf8.encode('trackx-pdf-v1|$issuer|$canonical'))
        .toString()
        .substring(0, 32);
    var description = remaining.replaceAll(RegExp(r'^[\s|,]+|[\s|,]+$'), '');
    if (reference != null && !description.contains(reference)) {
      description = '$description Reference: $reference'.trim();
    }
    return StatementRow(
      id: id,
      raw: raw,
      date: date,
      hasTime: hasTime,
      kind: kind,
      amountPaise: amount,
      description: description,
      reference: reference,
    );
  }

  static EntryKind _kind(String marker) =>
      ['CR', 'CREDIT'].contains(marker.toUpperCase())
      ? EntryKind.credit
      : EntryKind.debit;

  static bool _emptyOrZero(String value) =>
      value.trim().isEmpty || value.trim() == '-' || _parseAmount(value) == 0;

  static int? _parseAmount(String value) {
    final trimmed = value.trim();
    final match = _money.matchAsPrefix(trimmed);
    if (match == null || match.end != trimmed.length) return null;
    final number = match[1]!;
    // Accept either Western or Indian grouping, and exact decimal paise.
    if (number.contains(',') &&
        !RegExp(
          r'^\d{1,3}(?:,\d{3})+(?:\.\d{1,2})?$|^\d{1,2}(?:,\d{2})+,\d{3}(?:\.\d{1,2})?$',
        ).hasMatch(number)) {
      return null;
    }
    return parseRupees(number.replaceAll(',', ''));
  }

  static DateTime? _parseDate(String value) {
    final monthFirst = RegExp(r'^([a-zA-Z]+) +(\d{1,2}),? +(\d{4})$')
        .firstMatch(value);
    final normalized = monthFirst == null
        ? value
        : '${monthFirst[2]} ${monthFirst[1]} ${monthFirst[3]}';
    final fields = normalized.split(RegExp(r'[-/. ]+'));
    if (fields.length != 3) return null;
    final iso = fields.first.length == 4;
    final yearText = iso ? fields[0] : fields[2];
    // A two-digit year is ambiguous without a verified statement period.
    if (yearText.length != 4) return null;
    final year = int.tryParse(yearText);
    final day = int.tryParse(iso ? fields[2] : fields[0]);
    final months = [
      'jan',
      'feb',
      'mar',
      'apr',
      'may',
      'jun',
      'jul',
      'aug',
      'sep',
      'oct',
      'nov',
      'dec',
    ];
    final month =
        int.tryParse(fields[1]) ??
        months.indexOf(
              fields[1].toLowerCase().substring(
                0,
                fields[1].length.clamp(0, 3),
              ),
            ) +
            1;
    if (year == null ||
        day == null ||
        year < 1900 ||
        month < 1 ||
        month > 12 ||
        day < 1 ||
        day > 31) {
      return null;
    }
    final parsed = reportingDate(year, month, day);
    return parsed.year == year && parsed.month == month && parsed.day == day
        ? parsed
        : null;
  }
}

typedef StatementImportResult = ({
  int imported,
  int skipped,
  int failed,
  LedgerIntent? pending,
  String? error,
});

/// Uses the same recovery-aware ledger contract as the normal transaction form.
class StatementImporter {
  const StatementImporter(this.ledger);
  final LedgerRepository ledger;

  Future<Set<String>> duplicates(List<LedgerIntent> intents) async {
    if (intents.isEmpty) return {};
    final dates =
        intents.map((intent) => reportingTime(intent.occurredAt)).toList()
          ..sort((a, b) => a.compareTo(b));
    final first = dates.first;
    final last = dates.last;
    final existing = <LedgerEntry>[];
    LedgerCursor? after;
    do {
      final page = await ledger.fetchPage(
        start: reportingDate(first.year, first.month, first.day),
        end: reportingDate(last.year, last.month, last.day + 1),
        after: after,
      );
      existing.addAll(page.entries);
      if (existing.length > 10000) {
        throw const StatementFailure(
          'Duplicate checking exceeds 10,000 existing transactions. Choose a shorter statement.',
        );
      }
      after = page.next;
    } while (after != null);
    final duplicates = <String>{};
    final seen = <String>{};
    final fingerprints = <(EntryKind, String, String, int, String)>{};
    for (final intent in intents) {
      if (!seen.add(intent.operationId) ||
          !fingerprints.add((
            intent.kind,
            intent.walletId,
            reportingDateLabel(intent.occurredAt),
            intent.amountPaise,
            intent.note.trim().toLowerCase(),
          )) ||
          existing.any(
            (entry) =>
                entry.id == intent.operationId ||
                (entry.kind == intent.kind &&
                    entry.walletId == intent.walletId &&
                    entry.amountPaise == intent.amountPaise &&
                    reportingDateLabel(entry.occurredAt) ==
                        reportingDateLabel(intent.occurredAt)),
          )) {
        duplicates.add(intent.operationId);
      }
    }
    return duplicates;
  }

  Future<StatementImportResult> commit(
    List<LedgerIntent> intents, {
    required Set<String> duplicates,
    required bool Function() isCurrent,
    required void Function(int count) progress,
  }) async {
    var imported = 0;
    var skipped = 0;
    var failed = 0;
    LedgerIntent? pending;
    String? error;
    final sorted = [...intents]
      ..sort((a, b) => a.occurredAt.compareTo(b.occurredAt));
    for (final intent in sorted) {
      if (!isCurrent()) {
        error = 'Account or session changed. Import stopped.';
        break;
      }
      if (duplicates.contains(intent.operationId)) {
        skipped++;
        continue;
      }
      try {
        if (intent.kind != EntryKind.credit && intent.kind != EntryKind.debit ||
            intent.occurredAt.isAfter(DateTime.now())) {
          throw const LedgerFailure(
            'Review the transaction type and occurrence date.',
          );
        }
        intent.validate();
        await ledger.commit(intent);
        imported++;
      } on LedgerFailure catch (failure) {
        failed++;
        error = failure.message;
        if (failure.uncertain) pending = intent;
        break;
      } on Exception {
        failed++;
        pending = intent;
        error =
            'Import paused. Confirm the pending transaction before retrying.';
        break;
      }
      progress(imported + skipped + failed);
    }
    return (
      imported: imported,
      skipped: skipped,
      failed: failed,
      pending: pending,
      error: error,
    );
  }
}
