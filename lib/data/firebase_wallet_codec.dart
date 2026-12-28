import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/e2ee/e2ee_crypto.dart';
import '../core/e2ee/e2ee_document_codec.dart';
import '../core/e2ee/e2ee_session.dart';
import '../features/home/home_view_model.dart';
import '../features/ledger/ledger.dart';
import '../features/wallets/wallets.dart';

Future<Map<String, Object?>> encodeEncryptedWalletFields(
  WalletBalance balance, {
  required String lastOperationId,
  required int revision,
  required E2eeKeyring keyring,
  required E2eeDocumentCodec codec,
}) async {
  verifyMultiWalletInvariant(balance);
  final payload = <String, Object?>{
    'cashPaise': balance.cashPaise,
    'digitalPaise': balance.digitalPaise,
    'activeDigitalIds': balance.activeDigitalIds,
    'digitalWallets': [
      for (final w in balance.digitalWallets)
        {
          'id': w.id,
          'name': w.name,
          'balancePaise': w.balancePaise,
          'icon': w.icon.name,
          'color': w.color.name,
          if (w.createdAt != null)
            'createdAtMs': w.createdAt!.millisecondsSinceEpoch,
          if (w.updatedAt != null)
            'updatedAtMs': w.updatedAt!.millisecondsSinceEpoch,
        },
    ],
  };
  final sealed = await codec.encryptDocument(
    keyring: keyring,
    domain: E2eeDomain.wallets,
    recordType: E2eeRecordType.walletCurrent,
    docId: 'current',
    payload: payload,
    binding: 'rev:$revision|op:$lastOperationId',
  );
  return {...sealed, 'revision': revision, 'lastOperationId': lastOperationId};
}

Future<WalletBalance> decodeEncryptedWalletBalance(
  DocumentSnapshot<Map<String, dynamic>> walletSnapshot, {
  List<DocumentSnapshot<Map<String, dynamic>>> archivedSnapshots = const [],
  required E2eeKeyring keyring,
  required E2eeDocumentCodec codec,
}) async {
  final data = walletSnapshot.data();
  final schema = data?['schemaVersion'];
  final revision = data?['revision'];
  final lastOp = data?['lastOperationId'];
  if (data == null ||
      schema is! int ||
      schema != e2eeSchemaVersion ||
      revision is! int ||
      revision < 0 ||
      lastOp is! String) {
    throw const FormatException('Invalid encrypted wallet.');
  }
  if (data.containsKey('cashPaise') ||
      data.containsKey('digitalPaise') ||
      data.containsKey('digitalWallets')) {
    throw const FormatException(
      'Encrypted wallet contains disallowed plaintext.',
    );
  }

  final plain = await codec.decryptDocument(
    keyring: keyring,
    domain: E2eeDomain.wallets,
    recordType: E2eeRecordType.walletCurrent,
    docId: 'current',
    data: data,
    binding: 'rev:$revision|op:$lastOp',
  );
  final confirmed =
      !walletSnapshot.metadata.isFromCache &&
      !walletSnapshot.metadata.hasPendingWrites;

  final cash = plain['cashPaise'];
  final digital = plain['digitalPaise'];
  final rawIds = plain['activeDigitalIds'];
  final rawWallets = plain['digitalWallets'];
  if (cash is! int ||
      digital is! int ||
      cash < 0 ||
      cash > maxWalletPaise ||
      rawIds is! List ||
      rawIds.isEmpty ||
      rawIds.length > maxActiveDigitalWallets ||
      rawWallets is! List) {
    throw const FormatException('Invalid decrypted wallet payload.');
  }

  final byId = <String, Map<String, dynamic>>{};
  for (final item in rawWallets) {
    if (item is! Map<String, dynamic>) {
      throw const FormatException('Invalid wallet.');
    }
    final id = item['id'];
    if (id is! String) throw const FormatException('Invalid wallet.');
    byId[id] = item;
  }

  final ids = <String>[];
  final active = <DigitalWalletAccount>[];
  var sum = 0;
  for (final rawId in rawIds) {
    if (rawId is! String ||
        !isValidDigitalWalletId(rawId) ||
        ids.contains(rawId)) {
      throw const FormatException('Invalid wallet ID.');
    }
    final entry = byId[rawId];
    if (entry == null) throw const FormatException('Missing digital wallet.');
    final name = entry['name'];
    final bal = entry['balancePaise'];
    if (name is! String ||
        validateWalletName(name) != null ||
        bal is! int ||
        bal < 0 ||
        bal > maxWalletPaise) {
      throw const FormatException('Invalid digital wallet entry.');
    }
    ids.add(rawId);
    sum += bal;
    active.add(
      DigitalWalletAccount(
        id: rawId,
        name: name,
        balancePaise: bal,
        icon: WalletIcon.fromStorage(entry['icon']),
        color: WalletColor.fromStorage(entry['color']),
        createdAt: _millis(entry['createdAtMs']),
        updatedAt: _millis(entry['updatedAtMs']),
      ),
    );
  }
  if (byId.length != ids.length || sum != digital) {
    throw const FormatException('Digital wallet balance mismatch.');
  }

  final archived = <DigitalWalletAccount>[];
  for (final doc in archivedSnapshots) {
    final raw = doc.data();
    if (raw == null || !isValidDigitalWalletId(doc.id)) continue;
    if (raw['schemaVersion'] == e2eeSchemaVersion) {
      final archOp = raw['lastOperationId'];
      if (archOp is! String) continue;
      final archPlain = await codec.decryptDocument(
        keyring: keyring,
        domain: E2eeDomain.wallets,
        recordType: E2eeRecordType.archivedWallet,
        docId: doc.id,
        data: raw,
        binding: 'op:$archOp',
      );
      final name = archPlain['name'];
      if (name is! String || name.trim().isEmpty) continue;
      archived.add(
        DigitalWalletAccount(
          id: doc.id,
          name: name,
          balancePaise: 0,
          icon: WalletIcon.fromStorage(archPlain['icon']),
          color: WalletColor.fromStorage(archPlain['color']),
          archived: true,
          createdAt: _millis(archPlain['createdAtMs']),
          archivedAt:
              _millis(archPlain['archivedAtMs']) ??
              _timestamp(raw['archivedAt']),
        ),
      );
    } else {
      final name = raw['name'];
      if (name is! String || name.trim().isEmpty) continue;
      archived.add(
        DigitalWalletAccount(
          id: doc.id,
          name: name,
          balancePaise: 0,
          icon: WalletIcon.fromStorage(raw['icon']),
          color: WalletColor.fromStorage(raw['color']),
          archived: true,
          createdAt: _timestamp(raw['createdAt']),
          archivedAt: _timestamp(raw['archivedAt']),
        ),
      );
    }
  }

  return WalletBalance(
    cashPaise: cash,
    digitalWallets: active,
    archivedWallets: archived,
    schemaVersion: e2eeSchemaVersion,
    revision: revision,
    lastOperationId: lastOp,
    confirmed: confirmed,
  );
}

Future<WalletBalance> decodeAnyFirestoreWalletBalance(
  DocumentSnapshot<Map<String, dynamic>> walletSnapshot, {
  List<DocumentSnapshot<Map<String, dynamic>>> archivedSnapshots = const [],
  E2eeKeyring? keyring,
  E2eeDocumentCodec? codec,
}) async {
  final schema = walletSnapshot.data()?['schemaVersion'];
  if (schema == e2eeSchemaVersion) {
    if (keyring == null || keyring.isDisposed) {
      throw const E2eeFailure(
        E2eeFailureCode.missingKey,
        'Unlock encryption keys to read your encrypted wallet.',
      );
    }
    return decodeEncryptedWalletBalance(
      walletSnapshot,
      archivedSnapshots: archivedSnapshots,
      keyring: keyring,
      codec: codec ?? E2eeDocumentCodec(),
    );
  }
  return decodeFirestoreWalletBalance(
    walletSnapshot,
    archivedSnapshots: archivedSnapshots,
  );
}

WalletBalance decodeFirestoreWalletBalance(
  DocumentSnapshot<Map<String, dynamic>> walletSnapshot, {
  List<DocumentSnapshot<Map<String, dynamic>>> archivedSnapshots = const [],
}) {
  final data = walletSnapshot.data();
  final cash = data?['cashPaise'];
  final digital = data?['digitalPaise'];
  final schema = data?['schemaVersion'];
  final revision = data?['revision'];
  final lastOp = data?['lastOperationId'];
  if (data == null ||
      cash is! int ||
      digital is! int ||
      cash < 0 ||
      cash > maxWalletPaise ||
      schema is! int ||
      revision is! int ||
      revision < 0 ||
      lastOp is! String) {
    throw const FormatException('Invalid wallet.');
  }
  final confirmed =
      !walletSnapshot.metadata.isFromCache &&
      !walletSnapshot.metadata.hasPendingWrites;

  final archived = <DigitalWalletAccount>[];
  for (final doc in archivedSnapshots) {
    final raw = doc.data();
    if (raw == null || !isValidDigitalWalletId(doc.id)) continue;
    final name = raw['name'];
    if (name is! String || name.trim().isEmpty) continue;
    archived.add(
      DigitalWalletAccount(
        id: doc.id,
        name: name,
        balancePaise: 0,
        icon: WalletIcon.fromStorage(raw['icon']),
        color: WalletColor.fromStorage(raw['color']),
        archived: true,
        createdAt: _timestamp(raw['createdAt']),
        archivedAt: _timestamp(raw['archivedAt']),
      ),
    );
  }

  if (schema == 1) {
    if (digital < 0 || digital > maxWalletPaise) {
      throw const FormatException('Invalid wallet.');
    }
    return WalletBalance(
      cashPaise: cash,
      digitalWallets: [
        DigitalWalletAccount(
          id: defaultDigitalWalletId,
          name: 'Digital',
          balancePaise: digital,
        ),
      ],
      archivedWallets: archived,
      schemaVersion: 1,
      revision: revision,
      lastOperationId: lastOp,
      confirmed: confirmed,
    );
  }

  if (schema != 2) {
    throw const FormatException('Unsupported wallet schema version.');
  }

  final rawIds = data['activeDigitalIds'];
  final rawMap = data['digitalWallets'];
  if (rawIds is! List ||
      rawIds.isEmpty ||
      rawIds.length > maxActiveDigitalWallets ||
      rawMap is! Map) {
    throw const FormatException('Invalid wallet.');
  }

  final ids = <String>[];
  final active = <DigitalWalletAccount>[];
  var sum = 0;
  for (final rawId in rawIds) {
    if (rawId is! String ||
        !isValidDigitalWalletId(rawId) ||
        ids.contains(rawId)) {
      throw const FormatException('Invalid wallet.');
    }
    final entry = rawMap[rawId];
    if (entry is! Map) throw const FormatException('Invalid wallet.');
    final name = entry['name'];
    final bal = entry['balancePaise'];
    if (name is! String ||
        validateWalletName(name) != null ||
        bal is! int ||
        bal < 0 ||
        bal > maxWalletPaise) {
      throw const FormatException('Invalid wallet.');
    }
    ids.add(rawId);
    sum += bal;
    active.add(
      DigitalWalletAccount(
        id: rawId,
        name: name,
        balancePaise: bal,
        icon: WalletIcon.fromStorage(entry['icon']),
        color: WalletColor.fromStorage(entry['color']),
        createdAt: _timestamp(entry['createdAt']),
        updatedAt: _timestamp(entry['updatedAt']),
      ),
    );
  }
  if (rawMap.length != ids.length || sum != digital) {
    throw const FormatException('Invalid wallet.');
  }

  return WalletBalance(
    cashPaise: cash,
    digitalWallets: active,
    archivedWallets: archived,
    schemaVersion: 2,
    revision: revision,
    lastOperationId: lastOp,
    confirmed: confirmed,
  );
}

DateTime? _timestamp(Object? raw) =>
    raw is Timestamp ? raw.toDate().toUtc() : null;

DateTime? _millis(Object? raw) =>
    raw is int ? DateTime.fromMillisecondsSinceEpoch(raw, isUtc: true) : null;
