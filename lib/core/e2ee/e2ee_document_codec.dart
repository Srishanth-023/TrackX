import 'dart:typed_data';

import 'e2ee_crypto.dart';
import 'e2ee_session.dart';

/// Computes coarse `YYYYMM` integer month bucket in UTC (`100001..999912`).
int utcYearMonthBucket(DateTime utcOrLocal) {
  final utc = utcOrLocal.toUtc();
  return utc.year * 100 + utc.month;
}

/// Validates and decodes encrypted document envelopes with canonical domain,
/// schema, version, and state-binding AAD verification.
class E2eeDocumentCodec {
  E2eeDocumentCodec({E2eeCryptoEngine? crypto})
    : _crypto = crypto ?? E2eeCryptoEngine();

  final E2eeCryptoEngine _crypto;

  Future<Map<String, Object?>> encryptDocument({
    required E2eeKeyring keyring,
    required E2eeDomain domain,
    required E2eeRecordType recordType,
    required String docId,
    required Map<String, Object?> payload,
    String binding = '',
    int schemaVersion = e2eeSchemaVersion,
  }) async {
    final keyVersion = keyring.activeKeyVersion;
    final key = await keyring.domainKey(domain, keyVersion: keyVersion);
    final aad = _crypto.buildAad(
      uid: keyring.uid,
      recordType: recordType,
      docId: docId,
      schemaVersion: schemaVersion,
      encryptionVersion: e2eeEncryptionVersion,
      keyVersion: keyVersion,
      binding: binding,
    );
    final envelope = await _crypto.encryptJson(
      key: key,
      payload: payload,
      aad: aad,
      keyVersion: keyVersion,
    );
    return {'schemaVersion': schemaVersion, ...envelope.toFirestoreFields()};
  }

  Future<Map<String, dynamic>> decryptDocument({
    required E2eeKeyring keyring,
    required E2eeDomain domain,
    required E2eeRecordType recordType,
    required String docId,
    required Map<String, dynamic> data,
    String binding = '',
    int expectedSchemaVersion = e2eeSchemaVersion,
  }) async {
    final schema = data['schemaVersion'];
    if (schema is! int || schema != expectedSchemaVersion) {
      throw const E2eeFailure(
        E2eeFailureCode.invalidFormat,
        'Unsupported encrypted document schema version.',
      );
    }
    final envelope = EncryptedEnvelope.fromFirestoreMap(data);
    final Uint8List key = await keyring.domainKey(
      domain,
      keyVersion: envelope.keyVersion,
    );
    final aad = _crypto.buildAad(
      uid: keyring.uid,
      recordType: recordType,
      docId: docId,
      schemaVersion: schema,
      encryptionVersion: envelope.encryptionVersion,
      keyVersion: envelope.keyVersion,
      binding: binding,
    );
    return _crypto.decryptJson(key: key, envelope: envelope, aad: aad);
  }
}
