import 'package:cloud_firestore/cloud_firestore.dart';

import '../features/home/home_view_model.dart';
import '../features/ledger/ledger.dart';
import '../features/wallets/wallets.dart';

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
