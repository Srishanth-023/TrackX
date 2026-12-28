import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:crypto/crypto.dart' as digest_crypto;
import 'package:flutter/foundation.dart' show visibleForTesting;

const int e2eeSchemaVersion = 3;
const int e2eeEncryptionVersion = 1;
const String e2eeAlgorithmId = 'A256GCM';
const int e2eeKeyBytes = 32;
const int e2eeNonceBytes = 12;
const int e2eeTagBytes = 16;
const int e2eeSaltBytes = 16;
const int maxEncryptedPayloadBase64Length = 24576;

enum E2eeFailureCode {
  invalidKey,
  authenticationFailed,
  invalidFormat,
  missingKey,
  keyVersionMismatch,
  recoveryKeyChecksumFailed,
}

class E2eeFailure implements Exception {
  const E2eeFailure(this.code, this.message);

  final E2eeFailureCode code;
  final String message;

  @override
  String toString() => 'E2eeFailure(${code.name}): $message';
}

enum E2eeDomain {
  profile('profile'),
  wallets('wallets'),
  ledger('ledger'),
  categories('categories'),
  debts('debts'),
  reminders('reminders'),
  devices('devices');

  const E2eeDomain(this.wireName);
  final String wireName;
}

enum E2eeRecordType {
  profile('profile'),
  walletCurrent('wallet_current'),
  archivedWallet('archived_wallet'),
  transaction('transaction'),
  operation('operation'),
  walletOp('wallet_op'),
  category('category'),
  debt('debt'),
  debtRepayment('debt_repayment'),
  reminder('reminder'),
  reminderOccurrence('reminder_occurrence'),
  keyEnvelope('key_envelope'),
  device('device');

  const E2eeRecordType(this.wireName);
  final String wireName;
}

bool constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

void zeroBytes(Uint8List? buffer) {
  if (buffer == null || buffer.isEmpty) return;
  buffer.fillRange(0, buffer.length, 0);
}

/// 256-bit recovery key codec encoded in Crockford Base32 with a 24-bit SHA-256
/// integrity checksum (35 bytes = 56 characters = 14 four-character groups).
abstract final class RecoveryKeyCodec {
  static const String _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  static const int entropyBytes = 32;
  static const int checksumBytes = 3;
  static const int totalBytes = entropyBytes + checksumBytes; // 35 bytes
  static const int encodedLength = 56; // 35 * 8 / 5
  static const int groupSize = 4;
  static const int groupCount = encodedLength ~/ groupSize; // 14

  static final Map<int, int> _decodeMap = _buildDecodeMap();

  static Map<int, int> _buildDecodeMap() {
    final map = <int, int>{};
    for (var i = 0; i < _alphabet.length; i++) {
      final upper = _alphabet.codeUnitAt(i);
      map[upper] = i;
      if (upper >= 65 && upper <= 90) {
        map[upper + 32] = i; // lowercase
      }
    }
    // Common Crockford visual ambiguities mapped safely: I/i/L/l -> 1, O/o -> 0
    map['I'.codeUnitAt(0)] = 1;
    map['i'.codeUnitAt(0)] = 1;
    map['L'.codeUnitAt(0)] = 1;
    map['l'.codeUnitAt(0)] = 1;
    map['O'.codeUnitAt(0)] = 0;
    map['o'.codeUnitAt(0)] = 0;
    return Map.unmodifiable(map);
  }

  static Uint8List _checksum(List<int> entropy) {
    final prefix = utf8.encode('trackx.recovery.checksum.v1|');
    final digest = digest_crypto.sha256.convert([...prefix, ...entropy]).bytes;
    return Uint8List.fromList(digest.sublist(0, checksumBytes));
  }

  static Uint8List generateEntropy([Random? random]) {
    final rng = random ?? Random.secure();
    return Uint8List.fromList(
      List<int>.generate(entropyBytes, (_) => rng.nextInt(256)),
    );
  }

  static String encode(Uint8List entropy) {
    if (entropy.length != entropyBytes) {
      throw const E2eeFailure(
        E2eeFailureCode.invalidKey,
        'Recovery key must contain exactly 256 bits of entropy.',
      );
    }
    final check = _checksum(entropy);
    final payload = Uint8List(totalBytes)
      ..setRange(0, entropyBytes, entropy)
      ..setRange(entropyBytes, totalBytes, check);

    final chars = StringBuffer();
    var buffer = 0;
    var bitsLeft = 0;
    for (final byte in payload) {
      buffer = (buffer << 8) | byte;
      bitsLeft += 8;
      while (bitsLeft >= 5) {
        bitsLeft -= 5;
        final index = (buffer >> bitsLeft) & 0x1F;
        chars.write(_alphabet[index]);
      }
    }
    zeroBytes(payload);
    final raw = chars.toString();
    assert(raw.length == encodedLength);
    final grouped = StringBuffer();
    for (var i = 0; i < raw.length; i += groupSize) {
      if (i > 0) grouped.write('-');
      grouped.write(raw.substring(i, i + groupSize));
    }
    return grouped.toString();
  }

  static String generateFormatted([Random? random]) {
    final entropy = generateEntropy(random);
    try {
      return encode(entropy);
    } finally {
      zeroBytes(entropy);
    }
  }

  static List<String> groups(String formattedKey) {
    final normalized = normalizeCompact(formattedKey);
    if (normalized.length != encodedLength) {
      throw const E2eeFailure(
        E2eeFailureCode.invalidFormat,
        'Recovery key length is invalid.',
      );
    }
    return [
      for (var i = 0; i < encodedLength; i += groupSize)
        normalized.substring(i, i + groupSize),
    ];
  }

  /// Normalizes user input into canonical uppercase 56-character Crockford form
  /// without hyphens or whitespace, rejecting unsupported characters cleanly.
  static String normalizeCompact(String input) {
    final sb = StringBuffer();
    for (final unit in input.codeUnits) {
      if (unit == 45 /* - */ ||
          unit == 32 /* space */ ||
          unit == 10 ||
          unit == 13 ||
          unit == 9) {
        continue;
      }
      final idx = _decodeMap[unit];
      if (idx == null) {
        throw const E2eeFailure(
          E2eeFailureCode.invalidFormat,
          'Recovery key contains invalid characters.',
        );
      }
      sb.write(_alphabet[idx]);
    }
    return sb.toString();
  }

  static Uint8List decode(String input) {
    final compact = normalizeCompact(input);
    if (compact.length != encodedLength) {
      throw const E2eeFailure(
        E2eeFailureCode.invalidFormat,
        'Enter all 14 recovery key groups (56 characters).',
      );
    }
    final payload = Uint8List(totalBytes);
    var outIndex = 0;
    var buffer = 0;
    var bitsLeft = 0;
    for (final unit in compact.codeUnits) {
      final value = _decodeMap[unit]!;
      buffer = (buffer << 5) | value;
      bitsLeft += 5;
      if (bitsLeft >= 8) {
        bitsLeft -= 8;
        payload[outIndex++] = (buffer >> bitsLeft) & 0xFF;
      }
    }
    assert(outIndex == totalBytes && bitsLeft == 0);
    final entropy = Uint8List.fromList(payload.sublist(0, entropyBytes));
    final actualCheck = payload.sublist(entropyBytes, totalBytes);
    final expectedCheck = _checksum(entropy);
    zeroBytes(payload);
    if (!constantTimeEquals(actualCheck, expectedCheck)) {
      zeroBytes(entropy);
      throw const E2eeFailure(
        E2eeFailureCode.recoveryKeyChecksumFailed,
        'Recovery key check failed. Check every character and try again.',
      );
    }
    return entropy;
  }
}

class EncryptedEnvelope {
  const EncryptedEnvelope({
    required this.encryptionVersion,
    required this.keyVersion,
    required this.nonceBase64,
    required this.authTagBase64,
    required this.ciphertextBase64,
  });

  final int encryptionVersion;
  final int keyVersion;
  final String nonceBase64;
  final String authTagBase64;
  final String ciphertextBase64;

  Uint8List get nonceBytes {
    try {
      final bytes = base64Decode(nonceBase64);
      if (bytes.length != e2eeNonceBytes) {
        throw const FormatException();
      }
      return bytes;
    } on FormatException {
      throw const E2eeFailure(
        E2eeFailureCode.invalidFormat,
        'Encrypted nonce is malformed.',
      );
    }
  }

  Uint8List get authTagBytes {
    try {
      final bytes = base64Decode(authTagBase64);
      if (bytes.length != e2eeTagBytes) {
        throw const FormatException();
      }
      return bytes;
    } on FormatException {
      throw const E2eeFailure(
        E2eeFailureCode.invalidFormat,
        'Encrypted authentication tag is malformed.',
      );
    }
  }

  Uint8List get ciphertextBytes {
    try {
      final bytes = base64Decode(ciphertextBase64);
      if (bytes.isEmpty) throw const FormatException();
      return bytes;
    } on FormatException {
      throw const E2eeFailure(
        E2eeFailureCode.invalidFormat,
        'Encrypted payload is malformed.',
      );
    }
  }

  Map<String, Object?> toFirestoreFields() => {
    'encryptionVersion': encryptionVersion,
    'keyVersion': keyVersion,
    'nonce': nonceBase64,
    'authTag': authTagBase64,
    'encryptedPayload': ciphertextBase64,
  };

  Map<String, Object?> toCompactJson() => {
    'ev': encryptionVersion,
    'kv': keyVersion,
    'n': nonceBase64,
    't': authTagBase64,
    'p': ciphertextBase64,
  };

  factory EncryptedEnvelope.fromFirestoreMap(Map<String, dynamic> map) {
    final ev = map['encryptionVersion'];
    final kv = map['keyVersion'];
    final nonce = map['nonce'];
    final tag = map['authTag'];
    final ct = map['encryptedPayload'];
    if (ev is! int ||
        ev != e2eeEncryptionVersion ||
        kv is! int ||
        kv < 1 ||
        nonce is! String ||
        tag is! String ||
        ct is! String ||
        ct.isEmpty ||
        ct.length > maxEncryptedPayloadBase64Length) {
      throw const E2eeFailure(
        E2eeFailureCode.invalidFormat,
        'Encrypted record header is invalid or unsupported.',
      );
    }
    final env = EncryptedEnvelope(
      encryptionVersion: ev,
      keyVersion: kv,
      nonceBase64: nonce,
      authTagBase64: tag,
      ciphertextBase64: ct,
    );
    env.nonceBytes;
    env.authTagBytes;
    env.ciphertextBytes;
    return env;
  }

  factory EncryptedEnvelope.fromCompactJson(Map<String, dynamic> map) {
    final ev = map['ev'];
    final kv = map['kv'];
    final nonce = map['n'];
    final tag = map['t'];
    final ct = map['p'];
    if (ev is! int ||
        ev != e2eeEncryptionVersion ||
        kv is! int ||
        kv < 1 ||
        nonce is! String ||
        tag is! String ||
        ct is! String ||
        ct.isEmpty ||
        ct.length > maxEncryptedPayloadBase64Length) {
      throw const E2eeFailure(
        E2eeFailureCode.invalidFormat,
        'Encrypted slot header is invalid or unsupported.',
      );
    }
    final env = EncryptedEnvelope(
      encryptionVersion: ev,
      keyVersion: kv,
      nonceBase64: nonce,
      authTagBase64: tag,
      ciphertextBase64: ct,
    );
    env.nonceBytes;
    env.authTagBytes;
    env.ciphertextBytes;
    return env;
  }
}

class WrappedMekSlot {
  const WrappedMekSlot({
    required this.keyVersion,
    required this.saltBase64,
    required this.envelope,
  });

  final int keyVersion;
  final String saltBase64;
  final EncryptedEnvelope envelope;

  Uint8List get saltBytes {
    try {
      final bytes = base64Decode(saltBase64);
      if (bytes.length != e2eeSaltBytes) throw const FormatException();
      return bytes;
    } on FormatException {
      throw const E2eeFailure(
        E2eeFailureCode.invalidFormat,
        'Key derivation salt is malformed.',
      );
    }
  }

  Map<String, Object?> toJson() => {
    'keyVersion': keyVersion,
    'salt': saltBase64,
    'envelope': envelope.toCompactJson(),
  };

  factory WrappedMekSlot.fromJson(Map<String, dynamic> map) {
    final kv = map['keyVersion'];
    final salt = map['salt'];
    final envRaw = map['envelope'];
    if (kv is! int ||
        kv < 1 ||
        salt is! String ||
        envRaw is! Map<String, dynamic>) {
      throw const E2eeFailure(
        E2eeFailureCode.invalidFormat,
        'Key envelope slot is invalid.',
      );
    }
    final envelope = EncryptedEnvelope.fromCompactJson(envRaw);
    if (envelope.keyVersion != kv) {
      throw const E2eeFailure(
        E2eeFailureCode.keyVersionMismatch,
        'Key envelope version mismatch.',
      );
    }
    final slot = WrappedMekSlot(
      keyVersion: kv,
      saltBase64: salt,
      envelope: envelope,
    );
    slot.saltBytes;
    return slot;
  }
}

class PassphraseKdfParams {
  const PassphraseKdfParams({
    this.algorithm = 'argon2id',
    this.memoryKiB = defaultMemoryKiB,
    this.iterations = defaultIterations,
    this.parallelism = defaultParallelism,
  });

  static const int minPassphraseLength = 12;
  static const int defaultMemoryKiB = 19456;
  static const int defaultIterations = 2;
  static const int defaultParallelism = 2;

  final String algorithm;
  final int memoryKiB;
  final int iterations;
  final int parallelism;

  Map<String, Object?> toJson() => {
    'alg': algorithm,
    'm': memoryKiB,
    't': iterations,
    'p': parallelism,
  };

  factory PassphraseKdfParams.fromJson(Map<String, dynamic> map) {
    final alg = map['alg'];
    final m = map['m'];
    final t = map['t'];
    final p = map['p'];
    if (alg != 'argon2id' ||
        m is! int ||
        m < 1024 ||
        m > 65536 ||
        t is! int ||
        t < 1 ||
        t > 16 ||
        p is! int ||
        p < 1 ||
        p > 8) {
      throw const E2eeFailure(
        E2eeFailureCode.invalidFormat,
        'Stored passphrase KDF parameters are unsupported.',
      );
    }
    return PassphraseKdfParams(
      algorithm: alg as String,
      memoryKiB: m,
      iterations: t,
      parallelism: p,
    );
  }
}

class KeyEnvelopeDocument {
  const KeyEnvelopeDocument({
    required this.schemaVersion,
    required this.encryptionVersion,
    required this.activeKeyVersion,
    required this.recoveryKeyId,
    required this.slots,
    this.passphraseKdf,
    this.passphraseSlots,
  });

  final int schemaVersion;
  final int encryptionVersion;
  final int activeKeyVersion;
  final String recoveryKeyId;
  final Map<int, WrappedMekSlot> slots;
  final PassphraseKdfParams? passphraseKdf;
  final Map<int, WrappedMekSlot>? passphraseSlots;

  bool get hasPassphraseRecovery =>
      passphraseKdf != null &&
      passphraseSlots != null &&
      passphraseSlots!.containsKey(activeKeyVersion);

  Map<String, Object?> toFirestoreMap() => {
    'schemaVersion': schemaVersion,
    'encryptionVersion': encryptionVersion,
    'activeKeyVersion': activeKeyVersion,
    'recoveryKeyId': recoveryKeyId,
    'slots': {
      for (final entry in slots.entries)
        entry.key.toString(): entry.value.toJson(),
    },
    if (passphraseKdf != null && passphraseSlots != null) ...{
      'passphraseKdf': passphraseKdf!.toJson(),
      'passphraseSlots': {
        for (final entry in passphraseSlots!.entries)
          entry.key.toString(): entry.value.toJson(),
      },
    },
  };

  static Map<int, WrappedMekSlot> _parseSlotMap(
    Map<String, dynamic> rawSlots,
    int active,
  ) {
    final parsed = <int, WrappedMekSlot>{};
    for (final entry in rawSlots.entries) {
      final keyNum = int.tryParse(entry.key);
      final value = entry.value;
      if (keyNum == null || keyNum < 1 || value is! Map<String, dynamic>) {
        throw const E2eeFailure(
          E2eeFailureCode.invalidFormat,
          'Stored key slot is malformed.',
        );
      }
      final slot = WrappedMekSlot.fromJson(value);
      if (slot.keyVersion != keyNum) {
        throw const E2eeFailure(
          E2eeFailureCode.keyVersionMismatch,
          'Key slot version mismatch.',
        );
      }
      parsed[keyNum] = slot;
    }
    if (!parsed.containsKey(active)) {
      throw const E2eeFailure(
        E2eeFailureCode.missingKey,
        'Active key slot is missing from envelope.',
      );
    }
    return Map.unmodifiable(parsed);
  }

  factory KeyEnvelopeDocument.fromFirestoreMap(Map<String, dynamic> map) {
    final schema = map['schemaVersion'];
    final ev = map['encryptionVersion'];
    final active = map['activeKeyVersion'];
    final keyId = map['recoveryKeyId'];
    final rawSlots = map['slots'];
    if (schema is! int ||
        schema != 1 ||
        ev is! int ||
        ev != e2eeEncryptionVersion ||
        active is! int ||
        active < 1 ||
        keyId is! String ||
        !RegExp(r'^[0-9a-f]{16}$').hasMatch(keyId) ||
        rawSlots is! Map<String, dynamic>) {
      throw const E2eeFailure(
        E2eeFailureCode.invalidFormat,
        'Stored encryption key envelope is invalid.',
      );
    }
    final parsed = _parseSlotMap(rawSlots, active);

    PassphraseKdfParams? passParams;
    Map<int, WrappedMekSlot>? passSlots;
    final rawPassKdf = map['passphraseKdf'];
    final rawPassSlots = map['passphraseSlots'];
    if (rawPassKdf != null || rawPassSlots != null) {
      if (rawPassKdf is! Map<String, dynamic> ||
          rawPassSlots is! Map<String, dynamic>) {
        throw const E2eeFailure(
          E2eeFailureCode.invalidFormat,
          'Stored passphrase recovery fields are malformed.',
        );
      }
      passParams = PassphraseKdfParams.fromJson(rawPassKdf);
      passSlots = _parseSlotMap(rawPassSlots, active);
    }

    return KeyEnvelopeDocument(
      schemaVersion: schema,
      encryptionVersion: ev,
      activeKeyVersion: active,
      recoveryKeyId: keyId,
      slots: parsed,
      passphraseKdf: passParams,
      passphraseSlots: passSlots,
    );
  }
}

class E2eeCryptoEngine {
  E2eeCryptoEngine({AesGcm? aesGcm, Hkdf? hkdf, Random? random})
    : _aesGcm = aesGcm ?? AesGcm.with256bits(nonceLength: e2eeNonceBytes),
      _hkdf = hkdf ?? Hkdf(hmac: Hmac.sha256(), outputLength: e2eeKeyBytes),
      _random = random ?? Random.secure();

  final AesGcm _aesGcm;
  final Hkdf _hkdf;
  final Random _random;

  Uint8List randomBytes(int length) => Uint8List.fromList(
    List<int>.generate(length, (_) => _random.nextInt(256)),
  );

  Uint8List generateMasterKey() => randomBytes(e2eeKeyBytes);

  /// Length-prefixed canonical UTF-8 AAD preventing ambiguity or cross-context
  /// ciphertext substitution attacks.
  List<int> buildAad({
    required String uid,
    required E2eeRecordType recordType,
    required String docId,
    required int schemaVersion,
    required int encryptionVersion,
    required int keyVersion,
    required String binding,
  }) {
    final typeName = recordType.wireName;
    return utf8.encode(
      'trackx:v1'
      '|u:${uid.length}:$uid'
      '|t:${typeName.length}:$typeName'
      '|d:${docId.length}:$docId'
      '|s:$schemaVersion'
      '|e:$encryptionVersion'
      '|k:$keyVersion'
      '|b:${binding.length}:$binding',
    );
  }

  Future<Uint8List> deriveRecoveryKek({
    required Uint8List recoveryEntropy,
    required Uint8List salt,
    required String uid,
    required int keyVersion,
  }) async {
    _requireKey32(recoveryEntropy, 'recovery key');
    if (salt.length != e2eeSaltBytes) {
      throw const E2eeFailure(
        E2eeFailureCode.invalidFormat,
        'Salt length must be 16 bytes.',
      );
    }
    final info = utf8.encode(
      'trackx.e2ee.v1.kek.recovery|u:${uid.length}:$uid|k:$keyVersion',
    );
    final derived = await _hkdf.deriveKey(
      secretKey: SecretKeyData(recoveryEntropy),
      nonce: salt,
      info: info,
    );
    return Uint8List.fromList(await derived.extractBytes());
  }

  Future<String> deriveRecoveryKeyId({
    required Uint8List recoveryEntropy,
    required String uid,
  }) async {
    _requireKey32(recoveryEntropy, 'recovery key');
    final derived = await _hkdf.deriveKey(
      secretKey: SecretKeyData(recoveryEntropy),
      nonce: utf8.encode('trackx.e2ee.v1.recovery_id.salt'),
      info: utf8.encode('trackx.e2ee.v1.recovery_id|u:${uid.length}:$uid'),
    );
    final bytes = await derived.extractBytes();
    final id = [
      for (final b in bytes.take(8)) b.toRadixString(16).padLeft(2, '0'),
    ].join();
    if (bytes is Uint8List) zeroBytes(bytes);
    return id;
  }

  Future<Uint8List> deriveDomainKey({
    required Uint8List masterKey,
    required E2eeDomain domain,
    required String uid,
    required int keyVersion,
  }) async {
    _requireKey32(masterKey, 'master key');
    final domainName = domain.wireName;
    final derived = await _hkdf.deriveKey(
      secretKey: SecretKeyData(masterKey),
      nonce: utf8.encode('trackx.e2ee.v1.dek.salt|k:$keyVersion'),
      info: utf8.encode(
        'trackx.e2ee.v1.dek.${domainName.length}:$domainName'
        '|u:${uid.length}:$uid|k:$keyVersion',
      ),
    );
    return Uint8List.fromList(await derived.extractBytes());
  }

  Future<EncryptedEnvelope> encryptBytes({
    required Uint8List key,
    required List<int> plaintext,
    required List<int> aad,
    required int keyVersion,
  }) => _encryptWithNonce(
    key: key,
    plaintext: plaintext,
    aad: aad,
    keyVersion: keyVersion,
    nonce: randomBytes(e2eeNonceBytes),
  );

  @visibleForTesting
  Future<EncryptedEnvelope> encryptBytesWithDeterministicNonce({
    required Uint8List key,
    required List<int> plaintext,
    required List<int> aad,
    required int keyVersion,
    required List<int> nonce,
  }) => _encryptWithNonce(
    key: key,
    plaintext: plaintext,
    aad: aad,
    keyVersion: keyVersion,
    nonce: nonce,
  );

  Future<EncryptedEnvelope> _encryptWithNonce({
    required Uint8List key,
    required List<int> plaintext,
    required List<int> aad,
    required int keyVersion,
    required List<int> nonce,
  }) async {
    _requireKey32(key, 'encryption key');
    if (nonce.length != e2eeNonceBytes) {
      throw const E2eeFailure(
        E2eeFailureCode.invalidFormat,
        'AES-GCM nonce must be 12 bytes.',
      );
    }
    if (keyVersion < 1) {
      throw const E2eeFailure(
        E2eeFailureCode.invalidFormat,
        'Key version must be positive.',
      );
    }
    final box = await _aesGcm.encrypt(
      plaintext,
      secretKey: SecretKeyData(key),
      nonce: nonce,
      aad: aad,
    );
    final ctB64 = base64Encode(box.cipherText);
    if (ctB64.length > maxEncryptedPayloadBase64Length) {
      throw const E2eeFailure(
        E2eeFailureCode.invalidFormat,
        'Encrypted payload exceeds maximum permitted document size.',
      );
    }
    return EncryptedEnvelope(
      encryptionVersion: e2eeEncryptionVersion,
      keyVersion: keyVersion,
      nonceBase64: base64Encode(box.nonce),
      authTagBase64: base64Encode(box.mac.bytes),
      ciphertextBase64: ctB64,
    );
  }

  Future<Uint8List> decryptBytes({
    required Uint8List key,
    required EncryptedEnvelope envelope,
    required List<int> aad,
  }) async {
    _requireKey32(key, 'decryption key');
    final box = SecretBox(
      envelope.ciphertextBytes,
      nonce: envelope.nonceBytes,
      mac: Mac(envelope.authTagBytes),
    );
    try {
      final clear = await _aesGcm.decrypt(
        box,
        secretKey: SecretKeyData(key),
        aad: aad,
      );
      return Uint8List.fromList(clear);
    } on SecretBoxAuthenticationError {
      throw const E2eeFailure(
        E2eeFailureCode.authenticationFailed,
        'TrackX could not verify the integrity of an encrypted record.',
      );
    }
  }

  Future<EncryptedEnvelope> encryptJson({
    required Uint8List key,
    required Map<String, Object?> payload,
    required List<int> aad,
    required int keyVersion,
  }) async {
    final encoded = utf8.encode(jsonEncode(payload));
    return encryptBytes(
      key: key,
      plaintext: encoded,
      aad: aad,
      keyVersion: keyVersion,
    );
  }

  Future<Map<String, dynamic>> decryptJson({
    required Uint8List key,
    required EncryptedEnvelope envelope,
    required List<int> aad,
  }) async {
    final clear = await decryptBytes(key: key, envelope: envelope, aad: aad);
    try {
      final decoded = jsonDecode(utf8.decode(clear));
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException();
      }
      return decoded;
    } on FormatException {
      throw const E2eeFailure(
        E2eeFailureCode.invalidFormat,
        'Decrypted payload could not be parsed.',
      );
    } finally {
      zeroBytes(clear);
    }
  }

  Future<WrappedMekSlot> wrapMekWithRecoveryKey({
    required Uint8List recoveryEntropy,
    required Uint8List masterKey,
    required String uid,
    required int keyVersion,
  }) async {
    _requireKey32(recoveryEntropy, 'recovery key');
    _requireKey32(masterKey, 'master key');
    final salt = randomBytes(e2eeSaltBytes);
    final kek = await deriveRecoveryKek(
      recoveryEntropy: recoveryEntropy,
      salt: salt,
      uid: uid,
      keyVersion: keyVersion,
    );
    try {
      final aad = buildAad(
        uid: uid,
        recordType: E2eeRecordType.keyEnvelope,
        docId: 'keyEnvelope',
        schemaVersion: 1,
        encryptionVersion: e2eeEncryptionVersion,
        keyVersion: keyVersion,
        binding: 'slot:$keyVersion',
      );
      final envelope = await encryptBytes(
        key: kek,
        plaintext: masterKey,
        aad: aad,
        keyVersion: keyVersion,
      );
      return WrappedMekSlot(
        keyVersion: keyVersion,
        saltBase64: base64Encode(salt),
        envelope: envelope,
      );
    } finally {
      zeroBytes(kek);
    }
  }

  Future<Uint8List> unwrapMekWithRecoveryKey({
    required Uint8List recoveryEntropy,
    required WrappedMekSlot slot,
    required String uid,
  }) async {
    _requireKey32(recoveryEntropy, 'recovery key');
    final kek = await deriveRecoveryKek(
      recoveryEntropy: recoveryEntropy,
      salt: slot.saltBytes,
      uid: uid,
      keyVersion: slot.keyVersion,
    );
    try {
      final aad = buildAad(
        uid: uid,
        recordType: E2eeRecordType.keyEnvelope,
        docId: 'keyEnvelope',
        schemaVersion: 1,
        encryptionVersion: slot.envelope.encryptionVersion,
        keyVersion: slot.keyVersion,
        binding: 'slot:${slot.keyVersion}',
      );
      final mek = await decryptBytes(
        key: kek,
        envelope: slot.envelope,
        aad: aad,
      );
      _requireKey32(mek, 'unwrapped master key');
      return mek;
    } finally {
      zeroBytes(kek);
    }
  }

  Future<Uint8List> derivePassphraseKek({
    required String passphrase,
    required Uint8List salt,
    required String uid,
    required int keyVersion,
    required PassphraseKdfParams params,
  }) async {
    if (salt.length != e2eeSaltBytes) {
      throw const E2eeFailure(
        E2eeFailureCode.invalidFormat,
        'Salt length must be 16 bytes.',
      );
    }
    final passBytes = Uint8List.fromList(utf8.encode(passphrase));
    if (passBytes.isEmpty) {
      throw const E2eeFailure(
        E2eeFailureCode.invalidKey,
        'Enter a recovery passphrase.',
      );
    }
    final argon2id = Argon2id(
      parallelism: params.parallelism,
      memory: params.memoryKiB,
      iterations: params.iterations,
      hashLength: e2eeKeyBytes,
    );
    Uint8List? stretchedBytes;
    try {
      final stretched = await argon2id.deriveKey(
        secretKey: SecretKeyData(passBytes),
        nonce: salt,
      );
      stretchedBytes = Uint8List.fromList(await stretched.extractBytes());
      final derived = await _hkdf.deriveKey(
        secretKey: SecretKeyData(stretchedBytes),
        nonce: salt,
        info: utf8.encode(
          'trackx.e2ee.v1.kek.passphrase|u:${uid.length}:$uid|k:$keyVersion',
        ),
      );
      return Uint8List.fromList(await derived.extractBytes());
    } finally {
      zeroBytes(passBytes);
      zeroBytes(stretchedBytes);
    }
  }

  Future<WrappedMekSlot> wrapMekWithPassphrase({
    required String passphrase,
    required Uint8List masterKey,
    required String uid,
    required int keyVersion,
    PassphraseKdfParams params = const PassphraseKdfParams(),
  }) async {
    if (passphrase.trim().length < PassphraseKdfParams.minPassphraseLength) {
      throw const E2eeFailure(
        E2eeFailureCode.invalidFormat,
        'Recovery passphrase must be at least ${PassphraseKdfParams.minPassphraseLength} characters.',
      );
    }
    _requireKey32(masterKey, 'master key');
    final salt = randomBytes(e2eeSaltBytes);
    final kek = await derivePassphraseKek(
      passphrase: passphrase,
      salt: salt,
      uid: uid,
      keyVersion: keyVersion,
      params: params,
    );
    try {
      final aad = buildAad(
        uid: uid,
        recordType: E2eeRecordType.keyEnvelope,
        docId: 'keyEnvelope',
        schemaVersion: 1,
        encryptionVersion: e2eeEncryptionVersion,
        keyVersion: keyVersion,
        binding: 'slot:pass:$keyVersion',
      );
      final envelope = await encryptBytes(
        key: kek,
        plaintext: masterKey,
        aad: aad,
        keyVersion: keyVersion,
      );
      return WrappedMekSlot(
        keyVersion: keyVersion,
        saltBase64: base64Encode(salt),
        envelope: envelope,
      );
    } finally {
      zeroBytes(kek);
    }
  }

  Future<Uint8List> unwrapMekWithPassphrase({
    required String passphrase,
    required WrappedMekSlot slot,
    required String uid,
    required PassphraseKdfParams params,
  }) async {
    final kek = await derivePassphraseKek(
      passphrase: passphrase,
      salt: slot.saltBytes,
      uid: uid,
      keyVersion: slot.keyVersion,
      params: params,
    );
    try {
      final aad = buildAad(
        uid: uid,
        recordType: E2eeRecordType.keyEnvelope,
        docId: 'keyEnvelope',
        schemaVersion: 1,
        encryptionVersion: slot.envelope.encryptionVersion,
        keyVersion: slot.keyVersion,
        binding: 'slot:pass:${slot.keyVersion}',
      );
      final mek = await decryptBytes(
        key: kek,
        envelope: slot.envelope,
        aad: aad,
      );
      _requireKey32(mek, 'unwrapped master key');
      return mek;
    } on E2eeFailure catch (error) {
      if (error.code == E2eeFailureCode.authenticationFailed) {
        throw const E2eeFailure(
          E2eeFailureCode.invalidKey,
          'Incorrect recovery passphrase for this account.',
        );
      }
      rethrow;
    } finally {
      zeroBytes(kek);
    }
  }

  @visibleForTesting
  Future<List<int>> hkdfRawTestVector({
    required List<int> ikm,
    required List<int> salt,
    required List<int> info,
  }) async {
    final key = await _hkdf.deriveKey(
      secretKey: SecretKeyData(ikm),
      nonce: salt,
      info: info,
    );
    return key.extractBytes();
  }

  void _requireKey32(Uint8List bytes, String label) {
    if (bytes.length != e2eeKeyBytes) {
      throw E2eeFailure(E2eeFailureCode.invalidKey, 'Invalid $label length.');
    }
  }
}
