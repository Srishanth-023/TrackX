import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/e2ee/e2ee_crypto.dart';
import '../core/e2ee/e2ee_document_codec.dart';
import '../core/e2ee/e2ee_session.dart';
import '../core/firestore_requests.dart';
import '../features/categories/categories.dart';
import '../features/home/home_view_model.dart';
import '../features/ledger/ledger.dart';
import '../features/reminders/reminders.dart';
import '../features/settings/financial_export.dart';
import '../features/wallets/wallets.dart';
import 'firebase_wallet_codec.dart';

class FirebaseLedgerRepository
    implements LedgerRepository, WalletManagementRepository {
  FirebaseLedgerRepository(
    FirebaseFirestore firestore,
    String uid, {
    this.e2ee,
    E2eeDocumentCodec? codec,
  }) : _user = firestore.collection('users').doc(uid),
       _requests = FirestoreRequests.forDatabase(firestore),
       _codec = codec ?? E2eeDocumentCodec();

  final DocumentReference<Map<String, dynamic>> _user;
  final FirestoreRequests _requests;
  final E2eeSessionController? e2ee;
  final E2eeDocumentCodec _codec;

  bool? _cachedEncryptedAccount;
  int? _monthCacheKeyVersion;
  final Map<int, List<LedgerEntry>> _monthCache = {};

  static const GetOptions _server = GetOptions(source: Source.server);

  E2eeKeyring _requireKeyring() {
    final keyring = e2ee?.keyring;
    if (keyring == null || keyring.isDisposed || keyring.uid != _user.id) {
      throw const E2eeFailure(
        E2eeFailureCode.missingKey,
        'Unlock encryption keys to access your financial data.',
      );
    }
    return keyring;
  }

  void invalidateLocalCache() {
    _monthCache.clear();
  }

  Future<bool> _isEncryptedAccount() async {
    if (_cachedEncryptedAccount == true) return true;
    final walletSnap = await _requests.read(
      () => _user.collection('wallets').doc('current').get(_server),
    );
    final encrypted = walletSnap.data()?['schemaVersion'] == e2eeSchemaVersion;
    _cachedEncryptedAccount = encrypted;
    return encrypted;
  }

  FinancialExport exportFor(
    bool Function() isCurrentAccount, {
    required String environment,
    ReminderRepository? reminders,
    CategoryRepository? categories,
  }) => FinancialExport(
    identity: (
      realm: 'firebase:$environment:${_user.firestore.app.options.projectId}',
      uid: _user.id,
    ),
    isCurrentAccount: isCurrentAccount,
    ledger: this,
    reminders: reminders,
    categories: categories,
    readState: _readExportState,
    readWalletBalance: () async {
      final walletSnap = await _requests.read(
        () => _user.collection('wallets').doc('current').get(_server),
      );
      final schema = walletSnap.data()?['schemaVersion'];
      List<DocumentSnapshot<Map<String, dynamic>>> archivedDocs = const [];
      if (schema == 2 || schema == e2eeSchemaVersion) {
        archivedDocs = (await _requests.read(
          () => _user
              .collection('archivedWallets')
              .orderBy('archivedAt', descending: true)
              .limit(100)
              .get(_server),
        )).docs;
      }
      return decodeAnyFirestoreWalletBalance(
        walletSnap,
        archivedSnapshots: archivedDocs,
        keyring: e2ee?.keyring,
        codec: _codec,
      );
    },
    readReceipts: _readExportReceipts,
  );

  Future<ExportState> _readExportState() async {
    final snapshots = await _requests.read(
      () => Future.wait([
        _user.get(_server),
        _user.collection('wallets').doc('current').get(_server),
      ]),
    );
    final [profileSnapshot, walletSnapshot] = snapshots;
    final profile = profileSnapshot.data();
    final wallet = walletSnapshot.data();
    final profileTime = profile?['updatedAt'];
    final walletTime = wallet?['updatedAt'];
    if (profile == null ||
        wallet == null ||
        profileSnapshot.metadata.hasPendingWrites ||
        walletSnapshot.metadata.hasPendingWrites ||
        profileTime is! Timestamp ||
        walletTime is! Timestamp) {
      throw const ExportFailure(
        'TrackX couldn’t verify the account for export.',
      );
    }

    final pSchema = profile['schemaVersion'];
    final wSchema = wallet['schemaVersion'];
    final String username;
    final String nickname;
    if (pSchema == e2eeSchemaVersion) {
      final keyring = _requireKeyring();
      final plain = await _codec.decryptDocument(
        keyring: keyring,
        domain: E2eeDomain.profile,
        recordType: E2eeRecordType.profile,
        docId: _user.id,
        data: profile,
        binding: 'profile',
      );
      if (plain['currency'] != 'INR' ||
          plain['username'] is! String ||
          plain['nickname'] is! String) {
        throw const ExportFailure(
          'TrackX couldn’t verify the account for export.',
        );
      }
      username = plain['username'] as String;
      nickname = plain['nickname'] as String;
    } else if (pSchema == 1 &&
        profile['currency'] == 'INR' &&
        profile['username'] is String &&
        profile['nickname'] is String) {
      username = profile['username'] as String;
      nickname = profile['nickname'] as String;
    } else {
      throw const ExportFailure(
        'TrackX couldn’t verify the account for export.',
      );
    }

    List<DocumentSnapshot<Map<String, dynamic>>> archivedDocs = const [];
    if (wSchema == 2 || wSchema == e2eeSchemaVersion) {
      final arch = await _requests.read(
        () => _user
            .collection('archivedWallets')
            .orderBy('archivedAt', descending: true)
            .limit(100)
            .get(_server),
      );
      if (arch.metadata.hasPendingWrites) {
        throw const ExportFailure('Wait for pending changes before exporting.');
      }
      archivedDocs = arch.docs;
    }
    final WalletBalance balance;
    try {
      balance = await decodeAnyFirestoreWalletBalance(
        walletSnapshot,
        archivedSnapshots: archivedDocs,
        keyring: e2ee?.keyring,
        codec: _codec,
      );
      verifyMultiWalletInvariant(balance);
    } on FormatException {
      throw const ExportFailure(
        'TrackX couldn’t verify the account for export.',
      );
    } on LedgerFailure {
      throw const ExportFailure(
        'TrackX couldn’t verify the account for export.',
      );
    } on E2eeFailure {
      throw const ExportFailure(
        'Unlock encryption keys to export your encrypted ledger.',
      );
    }
    return (
      username: username,
      nickname: nickname,
      cashPaise: balance.cashPaise,
      digitalPaise: balance.digitalPaise,
      revision: balance.revision,
      lastOperationId: balance.lastOperationId,
      profileStamp: '${profileTime.seconds}:${profileTime.nanoseconds}',
      walletStamp: '${walletTime.seconds}:${walletTime.nanoseconds}',
    );
  }

  Future<List<Map<String, Object?>>> _readExportReceipts() async {
    final ordered = _user
        .collection('operations')
        .orderBy(FieldPath.documentId);
    final receipts = <Map<String, Object?>>[];
    QueryDocumentSnapshot<Map<String, dynamic>>? last;
    while (true) {
      final source = last == null ? ordered : ordered.startAfterDocument(last);
      final page = await _requests.read(() => source.limit(100).get(_server));
      if (page.metadata.hasPendingWrites) {
        throw const ExportFailure('Wait for pending changes before exporting.');
      }
      for (final document in page.docs) {
        final raw = document.data();
        final expected = raw['expectedRevision'];
        final resultRevision = raw['resultRevision'];
        final created = raw['createdAt'];
        final action = raw['action'];
        final entryId = raw['entryId'];
        if (expected is! int ||
            expected < -1 ||
            resultRevision is! int ||
            created is! Timestamp ||
            action is! String ||
            entryId is! String) {
          throw const ExportFailure(
            'A saved operation receipt could not be verified.',
          );
        }

        final Map<String, dynamic> data;
        if (raw['schemaVersion'] == e2eeSchemaVersion) {
          final keyring = _requireKeyring();
          data = await _codec.decryptDocument(
            keyring: keyring,
            domain: E2eeDomain.ledger,
            recordType: E2eeRecordType.operation,
            docId: document.id,
            data: raw,
            binding:
                'act:$action|entry:$entryId|exp:$expected|res:$resultRevision',
          );
        } else {
          data = raw;
        }

        final occursMs = data['occurredAt'] is Timestamp
            ? (data['occurredAt'] as Timestamp).millisecondsSinceEpoch
            : data['occurredAtMs'];
        final adjusted = data['kind'] == EntryKind.adjustment.name;
        final reversed = data['kind'] == EntryKind.reversal.name;
        if (resultRevision != (reversed ? 0 : expected + 1) ||
            occursMs is! int ||
            action !=
                (reversed
                    ? 'reverse'
                    : (expected >= 0
                          ? 'edit'
                          : (adjusted ? 'adjust' : 'create'))) ||
            ((expected == -1 || reversed) && entryId != document.id) ||
            (reversed && (expected < 0 || raw['reversesEntryId'] is! String))) {
          throw const ExportFailure(
            'A saved operation receipt could not be verified.',
          );
        }
        receipts.add({
          'version': 1,
          'operationId': document.id,
          'kind': data['kind'],
          'wallet': data['wallet'],
          if (data.containsKey('destination') && data['destination'] != null)
            'destination': data['destination'],
          if (data.containsKey('walletNameSnapshot') &&
              data['walletNameSnapshot'] != null)
            'walletNameSnapshot': data['walletNameSnapshot'],
          if (data.containsKey('destinationNameSnapshot') &&
              data['destinationNameSnapshot'] != null)
            'destinationNameSnapshot': data['destinationNameSnapshot'],
          if (data.containsKey('reminderId') && data['reminderId'] != null)
            'reminderId': data['reminderId'],
          if (data.containsKey('reminderOccurrenceKey') &&
              data['reminderOccurrenceKey'] != null)
            'reminderOccurrenceKey': data['reminderOccurrenceKey'],
          'amountPaise': data['amountPaise'],
          'note': data['note'],
          'occurredAt': occursMs,
          'entryId': reversed
              ? raw['reversesEntryId']
              : (expected >= 0 ? entryId : null),
          'expectedRevision': expected >= 0 ? expected : null,
          'serverCreatedAt': {
            'seconds': created.seconds,
            'nanoseconds': created.nanoseconds,
          },
        });
        if (receipts.length > maxExportRecords) {
          throw const ExportFailure(
            'This account exceeds 10,000 backup operations.',
          );
        }
      }
      if (page.size < 100) break;
      last = page.docs.last;
    }

    // Also include immutable wallet lifecycle receipts if present.
    final orderedWalletOps = _user
        .collection('walletOps')
        .orderBy(FieldPath.documentId);
    QueryDocumentSnapshot<Map<String, dynamic>>? lastOp;
    while (true) {
      final source = lastOp == null
          ? orderedWalletOps
          : orderedWalletOps.startAfterDocument(lastOp);
      final page = await _requests.read(() => source.limit(100).get(_server));
      if (page.metadata.hasPendingWrites) {
        throw const ExportFailure('Wait for pending changes before exporting.');
      }
      for (final document in page.docs) {
        final raw = document.data();
        final expected = raw['expectedRevision'];
        final resultRev = raw['resultRevision'];
        final created = raw['createdAt'];
        final action = raw['action'];
        if (expected is! int ||
            expected < 0 ||
            resultRev is! int ||
            resultRev != expected + 1 ||
            created is! Timestamp ||
            action is! String) {
          throw const ExportFailure(
            'A saved wallet receipt could not be verified.',
          );
        }
        final String walletId;
        final String walletName;
        final int amountPaise;
        if (raw['schemaVersion'] == e2eeSchemaVersion) {
          final rawWid = raw['walletId'];
          if (rawWid is! String) {
            throw const ExportFailure(
              'A saved wallet receipt could not be verified.',
            );
          }
          final keyring = _requireKeyring();
          final dec = await _codec.decryptDocument(
            keyring: keyring,
            domain: E2eeDomain.wallets,
            recordType: E2eeRecordType.walletOp,
            docId: document.id,
            data: raw,
            binding: 'act:$action|w:$rawWid|exp:$expected|res:$resultRev',
          );
          if (dec['walletName'] is! String || dec['amountPaise'] is! int) {
            throw const ExportFailure(
              'A saved wallet receipt could not be verified.',
            );
          }
          walletId = rawWid;
          walletName = dec['walletName'] as String;
          amountPaise = dec['amountPaise'] as int;
        } else {
          if (raw['wallet'] is! String ||
              raw['walletName'] is! String ||
              raw['amountPaise'] is! int) {
            throw const ExportFailure(
              'A saved wallet receipt could not be verified.',
            );
          }
          walletId = raw['wallet'] as String;
          walletName = raw['walletName'] as String;
          amountPaise = raw['amountPaise'] as int;
        }
        receipts.add({
          'version': 2,
          'operationId': document.id,
          'action': action,
          'wallet': walletId,
          'walletName': walletName,
          'amountPaise': amountPaise,
          'expectedRevision': expected,
          'resultRevision': resultRev,
          'serverCreatedAt': {
            'seconds': created.seconds,
            'nanoseconds': created.nanoseconds,
          },
        });
        if (receipts.length > maxExportRecords) {
          throw const ExportFailure(
            'This account exceeds 10,000 backup operations.',
          );
        }
      }
      if (page.size < 100) return receipts;
      lastOp = page.docs.last;
    }
  }

  @override
  Future<LedgerPage> fetchPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    int limit = 100,
  }) async {
    if (limit < 1 || limit > 100) throw ArgumentError.value(limit, 'limit');
    if (await _isEncryptedAccount()) {
      return _fetchEncryptedPage(
        start: start,
        end: end,
        after: after,
        limit: limit,
      );
    }
    Query<Map<String, dynamic>> query = _user.collection('transactions');
    if (start != null) {
      query = query.where(
        'occurredAt',
        isGreaterThanOrEqualTo: Timestamp.fromDate(start),
      );
    }
    if (end != null) {
      query = query.where('occurredAt', isLessThan: Timestamp.fromDate(end));
    }
    query = query
        .orderBy('occurredAt', descending: true)
        .orderBy(FieldPath.documentId, descending: true);
    if (after != null) {
      query = query.startAfter([
        Timestamp.fromDate(after.occurredAt),
        after.id,
      ]);
    }
    final results = await _requests.read(() => query.limit(limit).get(_server));
    final entries = List<LedgerEntry>.unmodifiable(
      results.docs.map(_decodePlaintextEntry),
    );
    final last = entries.length == limit ? entries.last : null;
    return LedgerPage(
      entries,
      last == null ? null : LedgerCursor(last.occurredAt, last.id),
    );
  }

  Future<LedgerPage> _fetchEncryptedPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    required int limit,
  }) async {
    final keyring = _requireKeyring();
    if (after == null || _monthCacheKeyVersion != keyring.activeKeyVersion) {
      _monthCache.clear();
      _monthCacheKeyVersion = keyring.activeKeyVersion;
    }

    final lowerYm = start == null ? 100001 : utcYearMonthBucket(start);
    final upperYm = end == null
        ? 999912
        : utcYearMonthBucket(end.subtract(const Duration(milliseconds: 1)));

    int? searchUpperYm = after?.bucketYm ?? upperYm;
    final collected = <LedgerEntry>[];
    var hasMore = false;

    while (searchUpperYm != null && searchUpperYm >= lowerYm) {
      final int? monthYm = _monthCache.containsKey(searchUpperYm)
          ? searchUpperYm
          : await _nextNonEmptyMonth(maxYm: searchUpperYm, minYm: lowerYm);
      if (monthYm == null) break;

      final monthEntries = await _loadDecryptedMonth(monthYm, keyring);
      for (final entry in monthEntries) {
        if (start != null && entry.occurredAt.isBefore(start)) continue;
        if (end != null && !entry.occurredAt.isBefore(end)) continue;
        if (after != null && _compareDesc(entry, after) <= 0) continue;
        if (collected.length < limit) {
          collected.add(entry);
        } else {
          hasMore = true;
          break;
        }
      }
      if (collected.length >= limit) {
        if (!hasMore && monthYm - 1 >= lowerYm) {
          final older = await _nextNonEmptyMonth(
            maxYm: monthYm - 1,
            minYm: lowerYm,
          );
          hasMore = older != null;
        }
        break;
      }
      searchUpperYm = monthYm - 1;
    }

    if (collected.isEmpty || !hasMore) {
      return LedgerPage(List<LedgerEntry>.unmodifiable(collected), null);
    }
    final last = collected.last;
    return LedgerPage(
      List<LedgerEntry>.unmodifiable(collected),
      LedgerCursor(
        last.occurredAt,
        last.id,
        bucketYm: utcYearMonthBucket(last.occurredAt),
        docId: last.id,
      ),
    );
  }

  /// Strict comparator returning positive if [entry] sorts strictly AFTER
  /// [cursor] in descending `(occurredAt, id)` order (i.e. entry is older).
  int _compareDesc(LedgerEntry entry, LedgerCursor cursor) {
    final tCmp = cursor.occurredAt.compareTo(entry.occurredAt);
    if (tCmp != 0) return tCmp;
    return cursor.id.compareTo(entry.id);
  }

  Future<int?> _nextNonEmptyMonth({
    required int maxYm,
    required int minYm,
  }) async {
    if (maxYm < minYm) return null;
    final probe = await _requests.read(
      () => _user
          .collection('transactions')
          .where('occurredYm', isLessThanOrEqualTo: maxYm)
          .where('occurredYm', isGreaterThanOrEqualTo: minYm)
          .orderBy('occurredYm', descending: true)
          .limit(1)
          .get(_server),
    );
    if (probe.docs.isEmpty) return null;
    final raw = probe.docs.first.data()['occurredYm'];
    return raw is int ? raw : null;
  }

  Future<List<LedgerEntry>> _loadDecryptedMonth(
    int ym,
    E2eeKeyring keyring,
  ) async {
    final cached = _monthCache[ym];
    if (cached != null) return cached;

    final entries = <LedgerEntry>[];
    DocumentSnapshot<Map<String, dynamic>>? lastDoc;
    while (true) {
      Query<Map<String, dynamic>> query = _user
          .collection('transactions')
          .where('occurredYm', isEqualTo: ym)
          .orderBy(FieldPath.documentId);
      if (lastDoc != null) {
        query = query.startAfterDocument(lastDoc);
      }
      final snap = await _requests.read(() => query.limit(100).get(_server));
      for (final doc in snap.docs) {
        entries.add(await decodeEntry(doc, keyringOverride: keyring));
      }
      if (snap.size < 100) break;
      lastDoc = snap.docs.last;
    }
    entries.sort((a, b) {
      final t = b.occurredAt.compareTo(a.occurredAt);
      return t != 0 ? t : b.id.compareTo(a.id);
    });
    final frozen = List<LedgerEntry>.unmodifiable(entries);
    _monthCache[ym] = frozen;
    return frozen;
  }

  Future<LedgerEntry> decodeEntry(
    DocumentSnapshot<Map<String, dynamic>> document, {
    E2eeKeyring? keyringOverride,
  }) async {
    final data = document.data();
    if (data == null) {
      throw const LedgerFailure('This transaction is unavailable.');
    }
    if (data['schemaVersion'] == e2eeSchemaVersion) {
      final keyring = keyringOverride ?? _requireKeyring();
      final lastOpId = data['lastOperationId'];
      final revision = data['revision'];
      final ym = data['occurredYm'];
      if (lastOpId is! String || revision is! int || ym is! int) {
        throw const LedgerFailure(
          'TrackX couldn’t read an encrypted transaction.',
        );
      }
      final plain = await _codec.decryptDocument(
        keyring: keyring,
        domain: E2eeDomain.ledger,
        recordType: E2eeRecordType.transaction,
        docId: document.id,
        data: data,
        binding: 'op:$lastOpId|rev:$revision|ym:$ym',
      );
      final occursMs = plain['occurredAtMs'];
      if (occursMs is! int) {
        throw const LedgerFailure('TrackX couldn’t verify transaction date.');
      }
      final occurredAt = DateTime.fromMillisecondsSinceEpoch(
        occursMs,
        isUtc: true,
      );
      if (utcYearMonthBucket(occurredAt) != ym) {
        throw const LedgerFailure(
          'Encrypted transaction month bucket mismatch.',
        );
      }
      return _buildValidatedEntry(
        id: document.id,
        kindName: plain['kind'],
        walletId: plain['wallet'],
        destinationId: plain['destination'],
        walletNameSnap: plain['walletNameSnapshot'],
        destNameSnap: plain['destinationNameSnapshot'],
        categoryId: plain['categoryId'],
        categoryNameSnap: plain['categoryNameSnapshot'],
        reminderId: plain['reminderId'],
        occKey: plain['reminderOccurrenceKey'],
        debtId: plain['debtId'],
        amountPaise: plain['amountPaise'],
        note: plain['note'],
        occurredAt: occurredAt,
        revision: revision,
        direction: plain['adjustmentDirection'],
        reversesEntryId: data['reversesEntryId'],
        reversedByEntryId: data['reversedByEntryId'],
        hasDestinationKey:
            plain.containsKey('destination') && plain['destination'] != null,
        hasReversesKey: data.containsKey('reversesEntryId'),
        hasReversedByKey: data.containsKey('reversedByEntryId'),
      );
    }
    return _decodePlaintextEntry(document);
  }

  LedgerEntry _decodePlaintextEntry(
    DocumentSnapshot<Map<String, dynamic>> document,
  ) {
    final data = document.data();
    if (data == null) {
      throw const LedgerFailure('This transaction is unavailable.');
    }
    final schemaVersion = data['schemaVersion'];
    final occurrence = data['occurredAt'];
    final revision = data['revision'];
    if (schemaVersion is! int ||
        (schemaVersion != 1 && schemaVersion != 2) ||
        occurrence is! Timestamp) {
      throw const LedgerFailure('TrackX couldn’t read a saved transaction.');
    }
    return _buildValidatedEntry(
      id: document.id,
      kindName: data['kind'],
      walletId: data['wallet'],
      destinationId: data['destination'],
      walletNameSnap: data['walletNameSnapshot'],
      destNameSnap: data['destinationNameSnapshot'],
      categoryId: data['categoryId'],
      categoryNameSnap: data['categoryNameSnapshot'],
      reminderId: data['reminderId'],
      occKey: data['reminderOccurrenceKey'],
      debtId: data['debtId'],
      amountPaise: data['amountPaise'],
      note: data['note'],
      occurredAt: occurrence.toDate().toUtc(),
      revision: revision,
      direction: data['adjustmentDirection'],
      reversesEntryId: data['reversesEntryId'],
      reversedByEntryId: data['reversedByEntryId'],
      hasDestinationKey: data.containsKey('destination'),
      hasReversesKey: data.containsKey('reversesEntryId'),
      hasReversedByKey: data.containsKey('reversedByEntryId'),
    );
  }

  LedgerEntry _buildValidatedEntry({
    required String id,
    required Object? kindName,
    required Object? walletId,
    required Object? destinationId,
    required Object? walletNameSnap,
    required Object? destNameSnap,
    required Object? categoryId,
    required Object? categoryNameSnap,
    required Object? reminderId,
    required Object? occKey,
    required Object? debtId,
    required Object? amountPaise,
    required Object? note,
    required DateTime occurredAt,
    required Object? revision,
    required Object? direction,
    required Object? reversesEntryId,
    required Object? reversedByEntryId,
    required bool hasDestinationKey,
    required bool hasReversesKey,
    required bool hasReversedByKey,
  }) {
    final kind = EntryKind.values
        .where((value) => value.name == kindName)
        .firstOrNull;
    final reversal = kind == EntryKind.reversal;
    if (kind == null ||
        walletId is! String ||
        !isValidWalletId(walletId) ||
        (kind == EntryKind.transfer
            ? (destinationId is! String ||
                  !isValidWalletId(destinationId) ||
                  destinationId == walletId)
            : hasDestinationKey) ||
        (walletNameSnap != null && walletNameSnap is! String) ||
        (destNameSnap != null && destNameSnap is! String) ||
        (categoryId != null &&
            (categoryId is! String ||
                !isValidCategoryId(categoryId) ||
                (kind != EntryKind.credit &&
                    kind != EntryKind.debit &&
                    !reversal))) ||
        (categoryNameSnap != null &&
            (categoryNameSnap is! String ||
                categoryId == null ||
                categoryNameSnap.runes.length > maxCategoryNameLength)) ||
        (reminderId != null && reminderId is! String) ||
        (occKey != null && occKey is! String) ||
        (debtId != null && debtId is! String) ||
        amountPaise is! int ||
        amountPaise < 1 ||
        amountPaise > maxWalletPaise ||
        note is! String ||
        note.runes.length > maxNoteLength ||
        revision is! int ||
        revision < 0 ||
        direction is! int ||
        (kind == EntryKind.adjustment || reversal
            ? direction.abs() != 1
            : direction != 0) ||
        (reversal
            ? !_validLinkedId(reversesEntryId, id) ||
                  revision != 0 ||
                  note.isNotEmpty
            : hasReversesKey) ||
        (hasReversedByKey &&
            (!kind.canReverse || !_validLinkedId(reversedByEntryId, id)))) {
      throw const LedgerFailure('TrackX couldn’t read a saved transaction.');
    }
    return LedgerEntry(
      id: id,
      kind: kind,
      walletId: walletId,
      destinationId: destinationId as String?,
      walletNameSnapshot: walletNameSnap as String?,
      destinationNameSnapshot: destNameSnap as String?,
      categoryId: categoryId as String?,
      categoryNameSnapshot: categoryNameSnap as String?,
      reminderId: reminderId as String?,
      reminderOccurrenceKey: occKey as String?,
      debtId: debtId as String?,
      amountPaise: amountPaise,
      note: note,
      occurredAt: occurredAt,
      revision: revision,
      adjustmentDirection: direction,
      reversesEntryId: reversesEntryId as String?,
      reversedByEntryId: reversedByEntryId as String?,
    );
  }

  bool _validLinkedId(Object? value, String self) =>
      value is String &&
      value != self &&
      RegExp(r'^[0-9a-f]{32}$').hasMatch(value);

  @override
  Future<void> commit(LedgerIntent intent) async {
    intent.validateAt(intent.occurredAt);
    final id = intent.operationId;
    final entryId = intent.resultEntryId;
    final expected = intent.expectedRevision ?? -1;
    final wallet = _user.collection('wallets').doc('current');
    final entries = _user.collection('transactions');
    final entry = entries.doc(entryId);
    final original = intent.isReversal ? entries.doc(intent.entryId!) : null;
    final operation = _user.collection('operations').doc(id);
    final occurredAt = Timestamp.fromDate(intent.occurredAt);
    final occurredAtMs = intent.occurredAt.millisecondsSinceEpoch;
    final occurredYm = utcYearMonthBucket(intent.occurredAt);
    final action = intent.isReversal
        ? 'reverse'
        : intent.isEdit
        ? 'edit'
        : intent.kind == EntryKind.adjustment
        ? 'adjust'
        : 'create';

    for (var attempt = 0; ; attempt++) {
      int? attemptedRevision;
      Map<String, Object?>? lastPayload;
      try {
        await _requests.run(
          () => _user.firestore.runTransaction((transaction) async {
            final walletSnap = await transaction.get(wallet);
            final rawWalletSchema = walletSnap.data()?['schemaVersion'];
            final isEncrypted = rawWalletSchema == e2eeSchemaVersion;
            if (isEncrypted) _cachedEncryptedAccount = true;
            final E2eeKeyring? keyring = isEncrypted ? _requireKeyring() : null;

            final WalletBalance parsedWallet;
            try {
              parsedWallet = await decodeAnyFirestoreWalletBalance(
                walletSnap,
                keyring: keyring,
                codec: _codec,
              );
            } on FormatException {
              throw const LedgerFailure(
                'TrackX couldn’t verify the wallet balances.',
              );
            }
            if (parsedWallet.revision >= 2147483647) {
              throw const LedgerFailure(
                'TrackX couldn’t verify the wallet balances.',
              );
            }
            final walletSnapName =
                intent.walletNameSnapshot ??
                parsedWallet.nameFor(intent.walletId);
            final destSnapName = intent.destinationId == null
                ? null
                : (intent.destinationNameSnapshot ??
                      parsedWallet.nameFor(intent.destinationId!));
            final payload = <String, Object?>{
              'action': action,
              'entryId': entryId,
              'kind': intent.kind.name,
              'wallet': intent.walletId,
              'destination': ?intent.destinationId,
              if (parsedWallet.schemaVersion >= 2)
                'walletNameSnapshot': walletSnapName,
              if (parsedWallet.schemaVersion >= 2 && destSnapName != null)
                'destinationNameSnapshot': destSnapName,
              'categoryId': ?intent.categoryId,
              if (intent.categoryId != null &&
                  intent.categoryNameSnapshot != null)
                'categoryNameSnapshot': intent.categoryNameSnapshot,
              if (intent.isEdit && intent.categoryCleared)
                'categoryCleared': true,
              'reminderId': ?intent.reminderId,
              'reminderOccurrenceKey': ?intent.reminderOccurrenceKey,
              'debtId': ?intent.debtId,
              'amountPaise': intent.amountPaise,
              'note': intent.note,
              'occurredAt': isEncrypted ? occurredAtMs : occurredAt,
              'expectedRevision': expected,
              'resultRevision': intent.resultRevision,
              if (intent.isReversal) 'reversesEntryId': intent.entryId,
            };
            lastPayload = payload;

            final receiptSnap = await transaction.get(operation);
            final receiptData = receiptSnap.data();
            if (receiptData != null) {
              final decodedReceipt = isEncrypted
                  ? await _decryptOperationReceipt(
                      keyring: keyring!,
                      opId: id,
                      data: receiptData,
                    )
                  : receiptData;
              if (_receiptMatchesPayload(decodedReceipt, payload)) {
                return;
              }
              throw const LedgerFailure(
                'This operation ID belongs to a different request.',
              );
            }

            // A matching receipt is authoritative even if the local clock moved.
            intent.validate();
            final previousDocument = await transaction.get(entry);
            if (previousDocument.exists != intent.isEdit) {
              throw const LedgerFailure(
                'TrackX couldn’t verify this operation.',
              );
            }
            final previous = original != null
                ? await decodeEntry(
                    await transaction.get(original),
                    keyringOverride: keyring,
                  )
                : (intent.isEdit
                      ? await decodeEntry(
                          previousDocument,
                          keyringOverride: keyring,
                        )
                      : null);

            final DocumentReference<Map<String, dynamic>>? occRef;
            final DocumentSnapshot<Map<String, dynamic>>? occSnap;
            final occReminderId = intent.reminderId ?? previous?.reminderId;
            final occKey =
                intent.reminderOccurrenceKey ?? previous?.reminderOccurrenceKey;
            if (occReminderId != null &&
                occKey != null &&
                ((action == 'create' && intent.kind == EntryKind.debit) ||
                    intent.isReversal)) {
              occRef = _user
                  .collection('reminderOccurrences')
                  .doc(reminderOccurrenceDocId(occReminderId, occKey));
              occSnap = await transaction.get(occRef);
            } else {
              occRef = null;
              occSnap = null;
            }

            DocumentReference<Map<String, dynamic>>? debtRef;
            DocumentSnapshot<Map<String, dynamic>>? debtSnap;
            DocumentReference<Map<String, dynamic>>? repRef;
            DocumentSnapshot<Map<String, dynamic>>? repSnap;
            if (intent.isReversal &&
                previous?.debtId != null &&
                (previous!.kind == EntryKind.debt ||
                    previous.kind == EntryKind.repayment)) {
              debtRef = _user.collection('debts').doc(previous.debtId!);
              debtSnap = await transaction.get(debtRef);
              if (previous.kind == EntryKind.repayment) {
                repRef = _user.collection('debtRepayments').doc(previous.id);
                repSnap = await transaction.get(repRef);
              }
            }

            if (occSnap != null && action == 'create') {
              final existingState = occSnap.data()?['state'];
              if (occSnap.exists &&
                  existingState != null &&
                  existingState != 'snoozed') {
                throw LedgerFailure(
                  'This reminder occurrence is already $existingState.',
                );
              }
            }

            attemptedRevision = parsedWallet.revision;
            final mutation = planLedgerMutation(
              intent,
              cashPaise: parsedWallet.cashPaise,
              digitalBalances: parsedWallet.activeDigitalBalances,
              previous: previous,
            );
            final staged = mutation.entry;
            final audit = FieldValue.serverTimestamp();

            if (isEncrypted) {
              final kr = keyring!;
              final nextCash = parsedWallet.cashPaise + mutation.cashDelta;
              final nextDigital = [
                for (final w in parsedWallet.digitalWallets)
                  w.copyWith(
                    balancePaise:
                        w.balancePaise + (mutation.digitalDeltas[w.id] ?? 0),
                  ),
              ];
              final nextBalance = WalletBalance(
                cashPaise: nextCash,
                digitalWallets: nextDigital,
                archivedWallets: parsedWallet.archivedWallets,
                schemaVersion: e2eeSchemaVersion,
                revision: parsedWallet.revision + 1,
                lastOperationId: id,
              );
              final encryptedWallet = await encodeEncryptedWalletFields(
                nextBalance,
                lastOperationId: id,
                revision: parsedWallet.revision + 1,
                keyring: kr,
                codec: _codec,
              );
              final encryptedTx = await _codec.encryptDocument(
                keyring: kr,
                domain: E2eeDomain.ledger,
                recordType: E2eeRecordType.transaction,
                docId: entryId,
                payload: {
                  'kind': staged.kind.name,
                  'wallet': staged.walletId,
                  'destination': ?staged.destinationId,
                  'walletNameSnapshot': walletSnapName,
                  'destinationNameSnapshot': ?destSnapName,
                  'categoryId': ?staged.categoryId,
                  if (staged.categoryId != null)
                    'categoryNameSnapshot': ?staged.categoryNameSnapshot,
                  'reminderId': ?staged.reminderId,
                  'reminderOccurrenceKey': ?staged.reminderOccurrenceKey,
                  'debtId': ?staged.debtId,
                  'amountPaise': staged.amountPaise,
                  'adjustmentDirection': staged.adjustmentDirection,
                  'note': staged.note,
                  'occurredAtMs': occurredAtMs,
                },
                binding: 'op:$id|rev:${staged.revision}|ym:$occurredYm',
              );
              final opPayload = <String, Object?>{
                'kind': intent.kind.name,
                'wallet': intent.walletId,
                'destination': ?intent.destinationId,
                'walletNameSnapshot': walletSnapName,
                'destinationNameSnapshot': ?destSnapName,
                'categoryId': ?intent.categoryId,
                if (intent.categoryId != null &&
                    intent.categoryNameSnapshot != null)
                  'categoryNameSnapshot': intent.categoryNameSnapshot,
                if (intent.isEdit && intent.categoryCleared)
                  'categoryCleared': true,
                'reminderId': ?intent.reminderId,
                'reminderOccurrenceKey': ?intent.reminderOccurrenceKey,
                'debtId': ?intent.debtId,
                'amountPaise': intent.amountPaise,
                'note': intent.note,
                'occurredAtMs': occurredAtMs,
              };
              final encryptedOp = await _codec.encryptDocument(
                keyring: kr,
                domain: E2eeDomain.ledger,
                recordType: E2eeRecordType.operation,
                docId: id,
                payload: opPayload,
                binding:
                    'act:$action|entry:$entryId|exp:$expected|res:${intent.resultRevision}',
              );

              // Compute any encrypted updates for linked reminders/debts BEFORE writes.
              Map<String, Object?>? occFieldsToWrite;
              if (occRef != null) {
                if (action == 'create' && intent.kind == EntryKind.debit) {
                  final encOcc = await _codec.encryptDocument(
                    keyring: kr,
                    domain: E2eeDomain.reminders,
                    recordType: E2eeRecordType.reminderOccurrence,
                    docId: occRef.id,
                    payload: {
                      'occurrenceKey': occKey,
                      'scheduledAtMs': occurredAtMs,
                      'walletId': staged.walletId,
                      'recordedAmountPaise': staged.amountPaise,
                    },
                    binding: 'rem:$occReminderId|st:recorded|op:$id',
                  );
                  occFieldsToWrite = {
                    ...encOcc,
                    'reminderId': occReminderId,
                    'state': 'recorded',
                    'entryId': id,
                    'operationId': id,
                    'updatedAt': audit,
                    if (occSnap == null || !occSnap.exists) 'createdAt': audit,
                  };
                } else if (intent.isReversal &&
                    occSnap != null &&
                    occSnap.exists &&
                    occSnap.data()?['state'] == 'recorded' &&
                    occSnap.data()?['entryId'] == original?.id) {
                  occFieldsToWrite = {
                    'reversedByEntryId': id,
                    'updatedAt': audit,
                  };
                }
              }

              Map<String, Object?>? encryptedDebtUpdate;
              Map<String, Object?>? encryptedRepUpdate;
              if (intent.isReversal &&
                  debtRef != null &&
                  debtSnap != null &&
                  debtSnap.exists) {
                final rawDebt = debtSnap.data()!;
                final lentYm = rawDebt['lentYm'] as int;
                final debtClear = await _codec.decryptDocument(
                  keyring: kr,
                  domain: E2eeDomain.debts,
                  recordType: E2eeRecordType.debt,
                  docId: debtRef.id,
                  data: rawDebt,
                  binding: 'entry:${rawDebt['entryId']}|ym:$lentYm',
                );
                if (previous!.kind == EntryKind.debt) {
                  final repaid = (debtClear['repaidPaise'] as int?) ?? 0;
                  if (repaid > 0) {
                    throw const LedgerFailure(
                      'Reverse repayments before cancelling this debt.',
                    );
                  }
                  final sealedDebt = await _codec.encryptDocument(
                    keyring: kr,
                    domain: E2eeDomain.debts,
                    recordType: E2eeRecordType.debt,
                    docId: debtRef.id,
                    payload: {...debtClear, 'cancelled': true},
                    binding: 'entry:${rawDebt['entryId']}|ym:$lentYm',
                  );
                  encryptedDebtUpdate = {...sealedDebt, 'updatedAt': audit};
                } else if (previous.kind == EntryKind.repayment) {
                  final currentRepaid = (debtClear['repaidPaise'] as int?) ?? 0;
                  if (currentRepaid < previous.amountPaise) {
                    throw const LedgerFailure(
                      'Repaid total cannot drop below zero.',
                    );
                  }
                  final sealedDebt = await _codec.encryptDocument(
                    keyring: kr,
                    domain: E2eeDomain.debts,
                    recordType: E2eeRecordType.debt,
                    docId: debtRef.id,
                    payload: {
                      ...debtClear,
                      'repaidPaise': currentRepaid - previous.amountPaise,
                    },
                    binding: 'entry:${rawDebt['entryId']}|ym:$lentYm',
                  );
                  encryptedDebtUpdate = {...sealedDebt, 'updatedAt': audit};
                  if (repRef != null && repSnap != null && repSnap.exists) {
                    final rawRep = repSnap.data()!;
                    final repYm = rawRep['occurredYm'] as int;
                    final repClear = await _codec.decryptDocument(
                      keyring: kr,
                      domain: E2eeDomain.debts,
                      recordType: E2eeRecordType.debtRepayment,
                      docId: repRef.id,
                      data: rawRep,
                      binding: 'debt:${rawRep['debtId']}|ym:$repYm',
                    );
                    final sealedRep = await _codec.encryptDocument(
                      keyring: kr,
                      domain: E2eeDomain.debts,
                      recordType: E2eeRecordType.debtRepayment,
                      docId: repRef.id,
                      payload: {...repClear, 'reversed': true},
                      binding: 'debt:${rawRep['debtId']}|ym:$repYm',
                    );
                    encryptedRepUpdate = {...sealedRep, 'updatedAt': audit};
                  }
                }
              }

              // Execute atomic writes.
              final txFields = <String, Object?>{
                ...encryptedTx,
                'revision': staged.revision,
                'lastOperationId': id,
                'occurredYm': occurredYm,
                'reversesEntryId': ?staged.reversesEntryId,
                'updatedAt': audit,
                if (!intent.isEdit) 'createdAt': audit,
              };
              if (!intent.isEdit) {
                transaction.set(entry, txFields);
              } else {
                transaction.update(entry, txFields);
              }
              if (original != null) {
                transaction.update(original, {'reversedByEntryId': id});
              }
              if (occRef != null && occFieldsToWrite != null) {
                if (occSnap != null && occSnap.exists) {
                  transaction.update(occRef, occFieldsToWrite);
                } else {
                  transaction.set(occRef, occFieldsToWrite);
                }
              }
              if (encryptedDebtUpdate != null && debtRef != null) {
                transaction.update(debtRef, encryptedDebtUpdate);
              }
              if (encryptedRepUpdate != null && repRef != null) {
                transaction.update(repRef, encryptedRepUpdate);
              }
              transaction.update(wallet, {
                ...encryptedWallet,
                'updatedAt': audit,
              });
              transaction.set(operation, {
                ...encryptedOp,
                'action': action,
                'entryId': entryId,
                'expectedRevision': expected,
                'resultRevision': intent.resultRevision,
                if (intent.isReversal) 'reversesEntryId': intent.entryId,
                'createdAt': audit,
              });
            } else {
              // Legacy plaintext v1/v2 atomic write path.
              final entryFields = <String, Object?>{
                'kind': staged.kind.name,
                'wallet': staged.walletId,
                'destination': ?staged.destinationId,
                if (parsedWallet.schemaVersion >= 2)
                  'walletNameSnapshot': walletSnapName,
                if (parsedWallet.schemaVersion >= 2 && destSnapName != null)
                  'destinationNameSnapshot': destSnapName,
                if (intent.isEdit && intent.categoryCleared) ...{
                  'categoryId': FieldValue.delete(),
                  'categoryNameSnapshot': FieldValue.delete(),
                } else if (staged.categoryId != null) ...{
                  'categoryId': staged.categoryId,
                  'categoryNameSnapshot': ?staged.categoryNameSnapshot,
                },
                'reminderId': ?staged.reminderId,
                'reminderOccurrenceKey': ?staged.reminderOccurrenceKey,
                'debtId': ?staged.debtId,
                'amountPaise': staged.amountPaise,
                'adjustmentDirection': staged.adjustmentDirection,
                'note': staged.note,
                'occurredAt': occurredAt,
                'updatedAt': audit,
                'revision': staged.revision,
                'reversesEntryId': ?staged.reversesEntryId,
                'lastOperationId': id,
              };
              if (!intent.isEdit) {
                transaction.set(entry, {
                  ...entryFields,
                  'createdAt': audit,
                  'schemaVersion': parsedWallet.schemaVersion,
                });
              } else {
                transaction.update(entry, entryFields);
              }
              if (original != null) {
                transaction.update(original, {'reversedByEntryId': id});
              }
              if (occRef != null) {
                if (action == 'create' && intent.kind == EntryKind.debit) {
                  final occFields = <String, Object?>{
                    'schemaVersion': 1,
                    'reminderId': occReminderId,
                    'occurrenceKey': occKey,
                    'scheduledAt': occurredAt,
                    'state': 'recorded',
                    'walletId': staged.walletId,
                    'entryId': id,
                    'operationId': id,
                    'recordedAmountPaise': staged.amountPaise,
                    'updatedAt': audit,
                  };
                  if (occSnap != null && occSnap.exists) {
                    transaction.update(occRef, {
                      ...occFields,
                      'snoozedUntil': FieldValue.delete(),
                    });
                  } else {
                    transaction.set(occRef, {...occFields, 'createdAt': audit});
                  }
                } else if (intent.isReversal &&
                    occSnap != null &&
                    occSnap.exists &&
                    occSnap.data()?['state'] == 'recorded' &&
                    occSnap.data()?['entryId'] == original?.id) {
                  transaction.update(occRef, {
                    'reversedByEntryId': id,
                    'updatedAt': audit,
                  });
                }
              }
              if (intent.isReversal &&
                  debtRef != null &&
                  debtSnap != null &&
                  debtSnap.exists) {
                if (previous!.kind == EntryKind.debt) {
                  final repaid = (debtSnap.data()?['repaidPaise'] as int?) ?? 0;
                  if (repaid > 0) {
                    throw const LedgerFailure(
                      'Reverse repayments before cancelling this debt.',
                    );
                  }
                  transaction.update(debtRef, {
                    'cancelled': true,
                    'updatedAt': audit,
                  });
                } else if (previous.kind == EntryKind.repayment) {
                  final currentRepaid =
                      (debtSnap.data()?['repaidPaise'] as int?) ?? 0;
                  if (currentRepaid < previous.amountPaise) {
                    throw const LedgerFailure(
                      'Repaid total cannot drop below zero.',
                    );
                  }
                  transaction.update(debtRef, {
                    'repaidPaise': FieldValue.increment(-previous.amountPaise),
                    'updatedAt': audit,
                  });
                  if (repRef != null && repSnap != null && repSnap.exists) {
                    transaction.update(repRef, {
                      'reversed': true,
                      'updatedAt': audit,
                    });
                  }
                }
              }

              final walletUpdate = <String, Object?>{
                if (mutation.cashDelta != 0)
                  'cashPaise': FieldValue.increment(mutation.cashDelta),
                if (mutation.digitalDelta != 0)
                  'digitalPaise': FieldValue.increment(mutation.digitalDelta),
                'revision': FieldValue.increment(1),
                'lastOperationId': id,
                'updatedAt': audit,
              };
              if (parsedWallet.schemaVersion == 2) {
                for (final dEntry in mutation.digitalDeltas.entries) {
                  walletUpdate['digitalWallets.${dEntry.key}.balancePaise'] =
                      FieldValue.increment(dEntry.value);
                  walletUpdate['digitalWallets.${dEntry.key}.updatedAt'] =
                      audit;
                }
              }
              transaction.update(wallet, walletUpdate);
              transaction.set(operation, {...payload, 'createdAt': audit});
            }
          }),
        );
        invalidateLocalCache();
        return;
      } on FirestoreFailure catch (error) {
        if (error.issue == FirestoreIssue.permission) {
          final revisionAtCommit = attemptedRevision;
          if (attempt < 2 &&
              revisionAtCommit != null &&
              await _walletChanged(wallet, revisionAtCommit)) {
            continue;
          }
          try {
            final receiptSnap = await _requests.read(
              () => operation.get(_server),
            );
            final receiptData = receiptSnap.data();
            if (receiptData != null && lastPayload != null) {
              final decoded = receiptData['schemaVersion'] == e2eeSchemaVersion
                  ? await _decryptOperationReceipt(
                      keyring: _requireKeyring(),
                      opId: id,
                      data: receiptData,
                    )
                  : receiptData;
              if (_receiptMatchesPayload(decoded, lastPayload!)) {
                invalidateLocalCache();
                return;
              }
            }
          } on FirestoreFailure catch (failure) {
            throw _unconfirmed(failure);
          }
          throw const LedgerFailure(
            'TrackX couldn’t authorize this transaction.',
          );
        }
        throw _unconfirmed(error);
      }
    }
  }

  Future<Map<String, dynamic>> _decryptOperationReceipt({
    required E2eeKeyring keyring,
    required String opId,
    required Map<String, dynamic> data,
  }) async {
    final action = data['action'] as String;
    final entryId = data['entryId'] as String;
    final expected = data['expectedRevision'] as int;
    final resultRevision = data['resultRevision'] as int;
    final clear = await _codec.decryptDocument(
      keyring: keyring,
      domain: E2eeDomain.ledger,
      recordType: E2eeRecordType.operation,
      docId: opId,
      data: data,
      binding: 'act:$action|entry:$entryId|exp:$expected|res:$resultRevision',
    );
    return {
      ...clear,
      'action': action,
      'entryId': entryId,
      'expectedRevision': expected,
      'resultRevision': resultRevision,
      if (clear['occurredAtMs'] != null) 'occurredAt': clear['occurredAtMs'],
      if (data.containsKey('reversesEntryId'))
        'reversesEntryId': data['reversesEntryId'],
    };
  }

  static bool _receiptMatchesPayload(
    Map<String, dynamic> receipt,
    Map<String, Object?> payload,
  ) => payload.entries.every((field) => receipt[field.key] == field.value);

  Future<void> _ensureV2OrEncrypted() async {
    final wallet = _user.collection('wallets').doc('current');
    final opId = LedgerIntent.newOperationId();
    final operation = _user.collection('walletOps').doc(opId);
    await _requests.run(
      () => _user.firestore.runTransaction((transaction) async {
        final snap = await transaction.get(wallet);
        final data = snap.data();
        if (data == null) {
          throw const LedgerFailure('TrackX couldn’t verify the wallet.');
        }
        final schema = data['schemaVersion'];
        if (schema == 2 || schema == e2eeSchemaVersion) {
          if (schema == e2eeSchemaVersion) _cachedEncryptedAccount = true;
          return;
        }
        if (schema != 1) {
          throw const LedgerFailure('Unsupported wallet schema version.');
        }
        final balance = decodeFirestoreWalletBalance(snap);
        final audit = FieldValue.serverTimestamp();
        transaction.update(wallet, {
          'schemaVersion': 2,
          'activeDigitalIds': [defaultDigitalWalletId],
          'digitalWallets': {
            defaultDigitalWalletId: {
              'name': 'Digital',
              'balancePaise': balance.digitalPaise,
              'icon': WalletIcon.bank.name,
              'color': WalletColor.indigo.name,
              'createdAt': audit,
              'updatedAt': audit,
            },
          },
          'revision': FieldValue.increment(1),
          'lastOperationId': opId,
          'updatedAt': audit,
        });
        transaction.set(operation, {
          'action': 'migrate_v2',
          'wallet': defaultDigitalWalletId,
          'walletName': 'Digital',
          'amountPaise': balance.digitalPaise,
          'expectedRevision': balance.revision,
          'resultRevision': balance.revision + 1,
          'createdAt': audit,
        });
      }),
    );
  }

  Future<List<DigitalWalletAccount>> _readArchivedWallets() async {
    final snap = await _requests.read(
      () => _user
          .collection('archivedWallets')
          .orderBy('archivedAt', descending: true)
          .limit(100)
          .get(_server),
    );
    final list = <DigitalWalletAccount>[];
    for (final doc in snap.docs) {
      final raw = doc.data();
      if (raw['schemaVersion'] == e2eeSchemaVersion) {
        final keyring = _requireKeyring();
        final op = raw['lastOperationId'] as String;
        final clear = await _codec.decryptDocument(
          keyring: keyring,
          domain: E2eeDomain.wallets,
          recordType: E2eeRecordType.archivedWallet,
          docId: doc.id,
          data: raw,
          binding: 'op:$op',
        );
        list.add(
          DigitalWalletAccount(
            id: doc.id,
            name: clear['name'] as String? ?? 'Archived wallet',
            balancePaise: 0,
            icon: WalletIcon.fromStorage(clear['icon']),
            color: WalletColor.fromStorage(clear['color']),
            archived: true,
          ),
        );
      } else {
        list.add(
          DigitalWalletAccount(
            id: doc.id,
            name: raw['name'] as String? ?? 'Archived wallet',
            balancePaise: 0,
            icon: WalletIcon.fromStorage(raw['icon']),
            color: WalletColor.fromStorage(raw['color']),
            archived: true,
          ),
        );
      }
    }
    return list;
  }

  @override
  Future<void> addDigitalWallet({
    required String operationId,
    required String walletId,
    required String name,
    int openingBalancePaise = 0,
    WalletIcon icon = WalletIcon.bank,
    WalletColor color = WalletColor.indigo,
  }) async {
    if (!isValidDigitalWalletId(walletId) ||
        walletId == defaultDigitalWalletId) {
      throw const LedgerFailure('TrackX couldn’t identify the new wallet.');
    }
    if (openingBalancePaise < 0 || openingBalancePaise > maxWalletPaise) {
      throw const LedgerFailure(
        'Opening balance is outside the allowed range.',
      );
    }
    await _ensureV2OrEncrypted();
    final archived = await _readArchivedWallets();
    final trimmed = name.trim();
    final wallet = _user.collection('wallets').doc('current');
    final operation = _user.collection('walletOps').doc(operationId);
    final openingEntry = _user.collection('transactions').doc(operationId);

    await _requests.run(
      () => _user.firestore.runTransaction((transaction) async {
        final receipt = (await transaction.get(operation)).data();
        if (receipt != null) {
          final recWallet = receipt['walletId'] ?? receipt['wallet'];
          if (receipt['action'] == 'wallet_add' && recWallet == walletId) {
            return;
          }
          throw const LedgerFailure(
            'This operation ID belongs to a different request.',
          );
        }
        final snap = await transaction.get(wallet);
        final isEncrypted = snap.data()?['schemaVersion'] == e2eeSchemaVersion;
        final keyring = isEncrypted ? _requireKeyring() : null;
        final balance = await decodeAnyFirestoreWalletBalance(
          snap,
          archivedSnapshots: const [],
          keyring: keyring,
          codec: _codec,
        );
        if (!balance.canAddDigitalWallet) {
          throw const LedgerFailure(
            'You can have at most 5 active Digital wallets.',
          );
        }
        if (balance.activeDigitalById(walletId) != null ||
            archived.any((w) => w.id == walletId)) {
          throw const LedgerFailure('That wallet ID already exists.');
        }
        final nameError = validateWalletName(
          trimmed,
          existingNames: [
            ...balance.digitalWallets.map((w) => w.name),
            ...archived.map((w) => w.name),
          ],
        );
        if (nameError != null) throw LedgerFailure(nameError);

        final audit = FieldValue.serverTimestamp();
        if (isEncrypted) {
          final kr = keyring!;
          final nowUtc = DateTime.now().toUtc();
          final nextBalance = WalletBalance(
            cashPaise: balance.cashPaise,
            digitalWallets: [
              ...balance.digitalWallets,
              DigitalWalletAccount(
                id: walletId,
                name: trimmed,
                balancePaise: openingBalancePaise,
                icon: icon,
                color: color,
                createdAt: nowUtc,
                updatedAt: nowUtc,
              ),
            ],
            schemaVersion: e2eeSchemaVersion,
            revision: balance.revision + 1,
            lastOperationId: operationId,
          );
          final encryptedWallet = await encodeEncryptedWalletFields(
            nextBalance,
            lastOperationId: operationId,
            revision: balance.revision + 1,
            keyring: kr,
            codec: _codec,
          );
          Map<String, Object?>? encryptedOpening;
          final occurredYm = utcYearMonthBucket(nowUtc);
          if (openingBalancePaise > 0) {
            encryptedOpening = await _codec.encryptDocument(
              keyring: kr,
              domain: E2eeDomain.ledger,
              recordType: E2eeRecordType.transaction,
              docId: operationId,
              payload: {
                'kind': EntryKind.adjustment.name,
                'wallet': walletId,
                'walletNameSnapshot': trimmed,
                'amountPaise': openingBalancePaise,
                'adjustmentDirection': 1,
                'note': '',
                'occurredAtMs': nowUtc.millisecondsSinceEpoch,
              },
              binding: 'op:$operationId|rev:0|ym:$occurredYm',
            );
          }
          final encryptedOp = await _codec.encryptDocument(
            keyring: kr,
            domain: E2eeDomain.wallets,
            recordType: E2eeRecordType.walletOp,
            docId: operationId,
            payload: {
              'walletName': trimmed,
              'amountPaise': openingBalancePaise,
            },
            binding:
                'act:wallet_add|w:$walletId|exp:${balance.revision}|res:${balance.revision + 1}',
          );

          transaction.update(wallet, {...encryptedWallet, 'updatedAt': audit});
          if (encryptedOpening != null) {
            transaction.set(openingEntry, {
              ...encryptedOpening,
              'revision': 0,
              'lastOperationId': operationId,
              'occurredYm': occurredYm,
              'createdAt': audit,
              'updatedAt': audit,
            });
          }
          transaction.set(operation, {
            ...encryptedOp,
            'action': 'wallet_add',
            'walletId': walletId,
            'expectedRevision': balance.revision,
            'resultRevision': balance.revision + 1,
            'createdAt': audit,
          });
        } else {
          transaction.update(wallet, {
            'activeDigitalIds': FieldValue.arrayUnion([walletId]),
            'digitalWallets.$walletId': {
              'name': trimmed,
              'balancePaise': openingBalancePaise,
              'icon': icon.name,
              'color': color.name,
              'createdAt': audit,
              'updatedAt': audit,
            },
            if (openingBalancePaise > 0)
              'digitalPaise': FieldValue.increment(openingBalancePaise),
            'revision': FieldValue.increment(1),
            'lastOperationId': operationId,
            'updatedAt': audit,
          });
          if (openingBalancePaise > 0) {
            transaction.set(openingEntry, {
              'kind': EntryKind.adjustment.name,
              'wallet': walletId,
              'walletNameSnapshot': trimmed,
              'amountPaise': openingBalancePaise,
              'adjustmentDirection': 1,
              'note': '',
              'occurredAt': audit,
              'createdAt': audit,
              'updatedAt': audit,
              'revision': 0,
              'schemaVersion': 2,
              'lastOperationId': operationId,
            });
          }
          transaction.set(operation, {
            'action': 'wallet_add',
            'wallet': walletId,
            'walletName': trimmed,
            'amountPaise': openingBalancePaise,
            'expectedRevision': balance.revision,
            'resultRevision': balance.revision + 1,
            'createdAt': audit,
          });
        }
      }),
    );
    invalidateLocalCache();
  }

  @override
  Future<void> updateDigitalWallet({
    required String operationId,
    required String walletId,
    required String name,
    required WalletIcon icon,
    required WalletColor color,
  }) async {
    await _ensureV2OrEncrypted();
    final archived = await _readArchivedWallets();
    final trimmed = name.trim();
    final wallet = _user.collection('wallets').doc('current');
    final operation = _user.collection('walletOps').doc(operationId);

    await _requests.run(
      () => _user.firestore.runTransaction((transaction) async {
        final receipt = (await transaction.get(operation)).data();
        if (receipt != null) {
          final recWallet = receipt['walletId'] ?? receipt['wallet'];
          if (receipt['action'] == 'wallet_update' && recWallet == walletId) {
            return;
          }
          throw const LedgerFailure(
            'This operation ID belongs to a different request.',
          );
        }
        final snap = await transaction.get(wallet);
        final isEncrypted = snap.data()?['schemaVersion'] == e2eeSchemaVersion;
        final keyring = isEncrypted ? _requireKeyring() : null;
        final balance = await decodeAnyFirestoreWalletBalance(
          snap,
          keyring: keyring,
          codec: _codec,
        );
        final existing = balance.activeDigitalById(walletId);
        if (existing == null) {
          throw const LedgerFailure('Select an active Digital wallet.');
        }
        final nameError = validateWalletName(
          trimmed,
          existingNames: [
            for (final w in balance.digitalWallets)
              if (w.id != walletId) w.name,
            ...archived.map((w) => w.name),
          ],
        );
        if (nameError != null) throw LedgerFailure(nameError);

        final audit = FieldValue.serverTimestamp();
        if (isEncrypted) {
          final kr = keyring!;
          final nowUtc = DateTime.now().toUtc();
          final nextBalance = WalletBalance(
            cashPaise: balance.cashPaise,
            digitalWallets: [
              for (final w in balance.digitalWallets)
                if (w.id == walletId)
                  w.copyWith(
                    name: trimmed,
                    icon: icon,
                    color: color,
                    updatedAt: nowUtc,
                  )
                else
                  w,
            ],
            schemaVersion: e2eeSchemaVersion,
            revision: balance.revision + 1,
            lastOperationId: operationId,
          );
          final encryptedWallet = await encodeEncryptedWalletFields(
            nextBalance,
            lastOperationId: operationId,
            revision: balance.revision + 1,
            keyring: kr,
            codec: _codec,
          );
          final encryptedOp = await _codec.encryptDocument(
            keyring: kr,
            domain: E2eeDomain.wallets,
            recordType: E2eeRecordType.walletOp,
            docId: operationId,
            payload: {'walletName': trimmed, 'amountPaise': 0},
            binding:
                'act:wallet_update|w:$walletId|exp:${balance.revision}|res:${balance.revision + 1}',
          );
          transaction.update(wallet, {...encryptedWallet, 'updatedAt': audit});
          transaction.set(operation, {
            ...encryptedOp,
            'action': 'wallet_update',
            'walletId': walletId,
            'expectedRevision': balance.revision,
            'resultRevision': balance.revision + 1,
            'createdAt': audit,
          });
        } else {
          transaction.update(wallet, {
            'digitalWallets.$walletId.name': trimmed,
            'digitalWallets.$walletId.icon': icon.name,
            'digitalWallets.$walletId.color': color.name,
            'digitalWallets.$walletId.updatedAt': audit,
            'revision': FieldValue.increment(1),
            'lastOperationId': operationId,
            'updatedAt': audit,
          });
          transaction.set(operation, {
            'action': 'wallet_update',
            'wallet': walletId,
            'walletName': trimmed,
            'amountPaise': 0,
            'expectedRevision': balance.revision,
            'resultRevision': balance.revision + 1,
            'createdAt': audit,
          });
        }
      }),
    );
  }

  @override
  Future<void> reorderDigitalWallets({
    required String operationId,
    required List<String> orderedIds,
  }) async {
    await _ensureV2OrEncrypted();
    final wallet = _user.collection('wallets').doc('current');
    final operation = _user.collection('walletOps').doc(operationId);

    await _requests.run(
      () => _user.firestore.runTransaction((transaction) async {
        final receipt = (await transaction.get(operation)).data();
        if (receipt != null && receipt['action'] == 'wallet_reorder') return;
        final snap = await transaction.get(wallet);
        final isEncrypted = snap.data()?['schemaVersion'] == e2eeSchemaVersion;
        final keyring = isEncrypted ? _requireKeyring() : null;
        final balance = await decodeAnyFirestoreWalletBalance(
          snap,
          keyring: keyring,
          codec: _codec,
        );
        final currentIds = balance.activeDigitalIds;
        if (orderedIds.length != currentIds.length ||
            orderedIds.toSet().length != currentIds.length ||
            !currentIds.toSet().containsAll(orderedIds)) {
          throw const LedgerFailure(
            'The wallet list changed. Refresh and try again.',
          );
        }
        final audit = FieldValue.serverTimestamp();
        if (isEncrypted) {
          final kr = keyring!;
          final reordered = [
            for (final id in orderedIds) balance.activeDigitalById(id)!,
          ];
          final nextBalance = WalletBalance(
            cashPaise: balance.cashPaise,
            digitalWallets: reordered,
            schemaVersion: e2eeSchemaVersion,
            revision: balance.revision + 1,
            lastOperationId: operationId,
          );
          final encryptedWallet = await encodeEncryptedWalletFields(
            nextBalance,
            lastOperationId: operationId,
            revision: balance.revision + 1,
            keyring: kr,
            codec: _codec,
          );
          final encryptedOp = await _codec.encryptDocument(
            keyring: kr,
            domain: E2eeDomain.wallets,
            recordType: E2eeRecordType.walletOp,
            docId: operationId,
            payload: {
              'walletName': balance.activeDigitalById(orderedIds.first)!.name,
              'amountPaise': 0,
            },
            binding:
                'act:wallet_reorder|w:${orderedIds.first}|exp:${balance.revision}|res:${balance.revision + 1}',
          );
          transaction.update(wallet, {...encryptedWallet, 'updatedAt': audit});
          transaction.set(operation, {
            ...encryptedOp,
            'action': 'wallet_reorder',
            'walletId': orderedIds.first,
            'expectedRevision': balance.revision,
            'resultRevision': balance.revision + 1,
            'createdAt': audit,
          });
        } else {
          transaction.update(wallet, {
            'activeDigitalIds': orderedIds,
            'revision': FieldValue.increment(1),
            'lastOperationId': operationId,
            'updatedAt': audit,
          });
          transaction.set(operation, {
            'action': 'wallet_reorder',
            'wallet': orderedIds.first,
            'walletName': balance.activeDigitalById(orderedIds.first)!.name,
            'amountPaise': 0,
            'expectedRevision': balance.revision,
            'resultRevision': balance.revision + 1,
            'createdAt': audit,
          });
        }
      }),
    );
  }

  @override
  Future<void> archiveDigitalWallet({
    required String operationId,
    required String walletId,
  }) async {
    await _ensureV2OrEncrypted();
    final wallet = _user.collection('wallets').doc('current');
    final archiveRef = _user.collection('archivedWallets').doc(walletId);
    final operation = _user.collection('walletOps').doc(operationId);

    // Block archiving if any active recurring reminder points to this wallet.
    final activeReminders = await _requests.read(
      () => _user.collection('reminders').limit(100).get(_server),
    );
    for (final doc in activeReminders.docs) {
      final raw = doc.data();
      final Map<String, dynamic> data;
      if (raw['schemaVersion'] == e2eeSchemaVersion) {
        data = await _codec.decryptDocument(
          keyring: _requireKeyring(),
          domain: E2eeDomain.reminders,
          recordType: E2eeRecordType.reminder,
          docId: doc.id,
          data: raw,
          binding: 'reminder',
        );
      } else {
        data = raw;
      }
      if (data['walletId'] == walletId && data['status'] == 'active') {
        throw const LedgerFailure(
          'Pause or reassign active recurring reminders linked to this wallet before archiving.',
        );
      }
    }

    await _requests.run(
      () => _user.firestore.runTransaction((transaction) async {
        final receipt = (await transaction.get(operation)).data();
        final recWallet = receipt?['walletId'] ?? receipt?['wallet'];
        if (receipt != null &&
            receipt['action'] == 'wallet_archive' &&
            recWallet == walletId) {
          return;
        }
        final walletSnap = await transaction.get(wallet);
        final isEncrypted =
            walletSnap.data()?['schemaVersion'] == e2eeSchemaVersion;
        final keyring = isEncrypted ? _requireKeyring() : null;
        final balance = await decodeAnyFirestoreWalletBalance(
          walletSnap,
          keyring: keyring,
          codec: _codec,
        );
        final rawMap = walletSnap.data()?['digitalWallets'];
        final rawWalletEntry = rawMap is Map ? rawMap[walletId] : null;
        final rawCreatedAt = rawWalletEntry is Map
            ? rawWalletEntry['createdAt']
            : null;
        if (!balance.canArchiveDigitalWallet) {
          throw const LedgerFailure('Keep at least one active Digital wallet.');
        }
        final target = balance.activeDigitalById(walletId);
        if (target == null) {
          throw const LedgerFailure('Select an active Digital wallet.');
        }
        if (target.balancePaise != 0) {
          throw const LedgerFailure(
            'Transfer the remaining balance to another wallet before archiving.',
          );
        }
        final audit = FieldValue.serverTimestamp();
        if (isEncrypted) {
          final kr = keyring!;
          final nowUtc = DateTime.now().toUtc();
          final remaining = balance.digitalWallets
              .where((w) => w.id != walletId)
              .toList();
          final nextBalance = WalletBalance(
            cashPaise: balance.cashPaise,
            digitalWallets: remaining,
            schemaVersion: e2eeSchemaVersion,
            revision: balance.revision + 1,
            lastOperationId: operationId,
          );
          final encryptedWallet = await encodeEncryptedWalletFields(
            nextBalance,
            lastOperationId: operationId,
            revision: balance.revision + 1,
            keyring: kr,
            codec: _codec,
          );
          final encryptedArchive = await _codec.encryptDocument(
            keyring: kr,
            domain: E2eeDomain.wallets,
            recordType: E2eeRecordType.archivedWallet,
            docId: walletId,
            payload: {
              'name': target.name,
              'icon': target.icon.name,
              'color': target.color.name,
              'createdAtMs':
                  (target.createdAt ?? nowUtc).millisecondsSinceEpoch,
              'archivedAtMs': nowUtc.millisecondsSinceEpoch,
            },
            binding: 'op:$operationId',
          );
          final encryptedOp = await _codec.encryptDocument(
            keyring: kr,
            domain: E2eeDomain.wallets,
            recordType: E2eeRecordType.walletOp,
            docId: operationId,
            payload: {'walletName': target.name, 'amountPaise': 0},
            binding:
                'act:wallet_archive|w:$walletId|exp:${balance.revision}|res:${balance.revision + 1}',
          );
          transaction.update(wallet, {...encryptedWallet, 'updatedAt': audit});
          transaction.set(archiveRef, {
            ...encryptedArchive,
            'lastOperationId': operationId,
            'archivedAt': audit,
          });
          transaction.set(operation, {
            ...encryptedOp,
            'action': 'wallet_archive',
            'walletId': walletId,
            'expectedRevision': balance.revision,
            'resultRevision': balance.revision + 1,
            'createdAt': audit,
          });
        } else {
          final remaining = balance.activeDigitalIds
              .where((id) => id != walletId)
              .toList();
          transaction.update(wallet, {
            'activeDigitalIds': remaining,
            'digitalWallets.$walletId': FieldValue.delete(),
            'revision': FieldValue.increment(1),
            'lastOperationId': operationId,
            'updatedAt': audit,
          });
          transaction.set(archiveRef, {
            'name': target.name,
            'icon': target.icon.name,
            'color': target.color.name,
            'createdAt': rawCreatedAt is Timestamp
                ? rawCreatedAt
                : (target.createdAt == null
                      ? audit
                      : Timestamp.fromDate(target.createdAt!)),
            'archivedAt': audit,
            'lastOperationId': operationId,
          });
          transaction.set(operation, {
            'action': 'wallet_archive',
            'wallet': walletId,
            'walletName': target.name,
            'amountPaise': 0,
            'expectedRevision': balance.revision,
            'resultRevision': balance.revision + 1,
            'createdAt': audit,
          });
        }
      }),
    );
  }

  @override
  Future<void> restoreDigitalWallet({
    required String operationId,
    required String walletId,
  }) async {
    await _ensureV2OrEncrypted();
    final wallet = _user.collection('wallets').doc('current');
    final archiveRef = _user.collection('archivedWallets').doc(walletId);
    final operation = _user.collection('walletOps').doc(operationId);

    await _requests.run(
      () => _user.firestore.runTransaction((transaction) async {
        final receipt = (await transaction.get(operation)).data();
        final recWallet = receipt?['walletId'] ?? receipt?['wallet'];
        if (receipt != null &&
            receipt['action'] == 'wallet_restore' &&
            recWallet == walletId) {
          return;
        }
        final walletSnap = await transaction.get(wallet);
        final isEncrypted =
            walletSnap.data()?['schemaVersion'] == e2eeSchemaVersion;
        final keyring = isEncrypted ? _requireKeyring() : null;
        final balance = await decodeAnyFirestoreWalletBalance(
          walletSnap,
          keyring: keyring,
          codec: _codec,
        );
        final archSnap = await transaction.get(archiveRef);
        final arch = archSnap.data();
        if (!archSnap.exists || arch == null) {
          throw const LedgerFailure('Archived wallet could not be found.');
        }
        if (!balance.canAddDigitalWallet) {
          throw const LedgerFailure(
            'Archive or keep at most 5 active Digital wallets before restoring.',
          );
        }
        final audit = FieldValue.serverTimestamp();
        if (isEncrypted) {
          final kr = keyring!;
          final archOp = arch['lastOperationId'] as String;
          final archClear = await _codec.decryptDocument(
            keyring: kr,
            domain: E2eeDomain.wallets,
            recordType: E2eeRecordType.archivedWallet,
            docId: walletId,
            data: arch,
            binding: 'op:$archOp',
          );
          final name = archClear['name'] as String;
          final icon = WalletIcon.fromStorage(archClear['icon']);
          final color = WalletColor.fromStorage(archClear['color']);
          final createdAtMs = archClear['createdAtMs'];
          final createdDt = createdAtMs is int
              ? DateTime.fromMillisecondsSinceEpoch(createdAtMs, isUtc: true)
              : DateTime.now().toUtc();
          final nowUtc = DateTime.now().toUtc();
          final nextBalance = WalletBalance(
            cashPaise: balance.cashPaise,
            digitalWallets: [
              ...balance.digitalWallets,
              DigitalWalletAccount(
                id: walletId,
                name: name,
                balancePaise: 0,
                icon: icon,
                color: color,
                createdAt: createdDt,
                updatedAt: nowUtc,
              ),
            ],
            schemaVersion: e2eeSchemaVersion,
            revision: balance.revision + 1,
            lastOperationId: operationId,
          );
          final encryptedWallet = await encodeEncryptedWalletFields(
            nextBalance,
            lastOperationId: operationId,
            revision: balance.revision + 1,
            keyring: kr,
            codec: _codec,
          );
          final encryptedOp = await _codec.encryptDocument(
            keyring: kr,
            domain: E2eeDomain.wallets,
            recordType: E2eeRecordType.walletOp,
            docId: operationId,
            payload: {'walletName': name, 'amountPaise': 0},
            binding:
                'act:wallet_restore|w:$walletId|exp:${balance.revision}|res:${balance.revision + 1}',
          );
          transaction.update(wallet, {...encryptedWallet, 'updatedAt': audit});
          transaction.delete(archiveRef);
          transaction.set(operation, {
            ...encryptedOp,
            'action': 'wallet_restore',
            'walletId': walletId,
            'expectedRevision': balance.revision,
            'resultRevision': balance.revision + 1,
            'createdAt': audit,
          });
        } else {
          final name = arch['name'] as String;
          final icon = arch['icon'] as String? ?? WalletIcon.bank.name;
          final color = arch['color'] as String? ?? WalletColor.indigo.name;
          final created = arch['createdAt'];
          transaction.update(wallet, {
            'activeDigitalIds': FieldValue.arrayUnion([walletId]),
            'digitalWallets.$walletId': {
              'name': name,
              'balancePaise': 0,
              'icon': icon,
              'color': color,
              'createdAt': created is Timestamp ? created : audit,
              'updatedAt': audit,
            },
            'revision': FieldValue.increment(1),
            'lastOperationId': operationId,
            'updatedAt': audit,
          });
          transaction.delete(archiveRef);
          transaction.set(operation, {
            'action': 'wallet_restore',
            'wallet': walletId,
            'walletName': name,
            'amountPaise': 0,
            'expectedRevision': balance.revision,
            'resultRevision': balance.revision + 1,
            'createdAt': audit,
          });
        }
      }),
    );
  }

  LedgerFailure _unconfirmed(FirestoreFailure error) => LedgerFailure(
    '${error.message} Use Check transaction status to reconcile this operation.',
    uncertain: true,
  );

  Future<bool> _walletChanged(
    DocumentReference<Map<String, dynamic>> wallet,
    int revision,
  ) async {
    try {
      final latest = (await _requests.read(
        () => wallet.get(_server),
      )).data()?['revision'];
      return latest is int && latest != revision;
    } on FirestoreFailure {
      return false;
    }
  }
}
