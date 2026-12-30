import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/core/e2ee/e2ee_cloud_recovery.dart';
import 'package:trackx/core/e2ee/e2ee_crypto.dart';
import 'package:trackx/core/e2ee/e2ee_document_codec.dart';
import 'package:trackx/core/e2ee/e2ee_session.dart';

Uint8List _hex(String raw) {
  final clean = raw.replaceAll(RegExp(r'\s+'), '');
  return Uint8List.fromList([
    for (var i = 0; i < clean.length; i += 2)
      int.parse(clean.substring(i, i + 2), radix: 16),
  ]);
}

String _toHex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  late E2eeCryptoEngine crypto;

  setUp(() {
    crypto = E2eeCryptoEngine();
  });

  group('Standard Cryptographic Test Vectors', () {
    test(
      'NIST SP 800-38D Test Case 16 (AES-256-GCM with 12-byte IV and AAD)',
      () async {
        final key = _hex(
          'feffe9928665731c6d6a8f9467308308'
          'feffe9928665731c6d6a8f9467308308',
        );
        final iv = _hex('cafebabefacedbaddecaf888');
        final plaintext = _hex(
          'd9313225f88406e5a55909c5aff5269a'
          '86a7a9531534f7da2e4c303d8a318a72'
          '1c3c0c95956809532fcf0e2449a6b525'
          'b16aedf5aa0de657ba637b39',
        );
        final aad = _hex('feedfacedeadbeeffeedfacedeadbeefabaddad2');
        const expectedCiphertextHex =
            '522dc1f099567d07f47f37a32a84427d'
            '643a8cdcbfe5c0c97598a2bd2555d1aa'
            '8cb08e48590dbb3da7b08b1056828838'
            'c5f61e6393ba7a0abcc9f662';
        const expectedTagHex = '76fc6ece0f4e1768cddf8853bb2d551b';

        final envelope = await crypto.encryptBytesWithDeterministicNonce(
          key: key,
          plaintext: plaintext,
          aad: aad,
          keyVersion: 1,
          nonce: iv,
        );

        expect(_toHex(envelope.ciphertextBytes), expectedCiphertextHex);
        expect(_toHex(envelope.authTagBytes), expectedTagHex);

        final decrypted = await crypto.decryptBytes(
          key: key,
          envelope: envelope,
          aad: aad,
        );
        expect(decrypted, plaintext);
      },
    );

    test('RFC 5869 Test Case 1 (HKDF-SHA-256)', () async {
      final ikm = _hex('0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b');
      final salt = _hex('000102030405060708090a0b0c');
      final info = _hex('f0f1f2f3f4f5f6f7f8f9');
      const expectedOkm =
          '3cb25f25faacd57a90434f64d0362f2a'
          '2d2d0a90cf1a5a4c5db02d56ecc4c5bf';

      final derived = await crypto.hkdfRawTestVector(
        ikm: ikm,
        salt: salt,
        info: info,
      );
      expect(_toHex(derived), expectedOkm);
    });
  });

  group('RecoveryKeyCodec (256-bit Checksummed Crockford Base32)', () {
    test('encodes 14x4 groups and decodes identically', () {
      final entropy = RecoveryKeyCodec.generateEntropy(Random(42));
      final formatted = RecoveryKeyCodec.encode(entropy);
      final groups = RecoveryKeyCodec.groups(formatted);

      expect(groups.length, 14);
      for (final g in groups) {
        expect(g.length, 4);
      }
      expect(RecoveryKeyCodec.decode(formatted), entropy);
    });

    test('normalizes whitespace, lowercase, and Crockford ambiguities', () {
      final entropy = RecoveryKeyCodec.generateEntropy(Random(7));
      final formatted = RecoveryKeyCodec.encode(entropy);
      final noisy = formatted
          .replaceAll('-', ' ')
          .toLowerCase()
          .replaceAll('0', 'o')
          .replaceAll('1', 'l');
      expect(RecoveryKeyCodec.decode(noisy), entropy);
    });

    test('rejects single-character typo via 24-bit SHA-256 checksum', () {
      final formatted = RecoveryKeyCodec.generateFormatted(Random(99));
      final chars = formatted.split('');
      final idx = chars.length - 1;
      chars[idx] = chars[idx] == 'A' ? 'B' : 'A';
      expect(
        () => RecoveryKeyCodec.decode(chars.join()),
        throwsA(
          isA<E2eeFailure>().having(
            (e) => e.code,
            'code',
            E2eeFailureCode.recoveryKeyChecksumFailed,
          ),
        ),
      );
    });
  });

  group('Envelope Encryption & Adversarial Security Checks', () {
    test('produces unique nonces and distinct domain keys', () async {
      final mek = crypto.generateMasterKey();
      final dekWallets = await crypto.deriveDomainKey(
        masterKey: mek,
        domain: E2eeDomain.wallets,
        uid: 'uid_alice',
        keyVersion: 1,
      );
      final dekLedger = await crypto.deriveDomainKey(
        masterKey: mek,
        domain: E2eeDomain.ledger,
        uid: 'uid_alice',
        keyVersion: 1,
      );
      final dekLedgerBob = await crypto.deriveDomainKey(
        masterKey: mek,
        domain: E2eeDomain.ledger,
        uid: 'uid_bob',
        keyVersion: 1,
      );

      expect(dekWallets, isNot(dekLedger));
      expect(dekLedger, isNot(dekLedgerBob));

      final aad = crypto.buildAad(
        uid: 'uid_alice',
        recordType: E2eeRecordType.transaction,
        docId: 'abcd' * 8,
        schemaVersion: e2eeSchemaVersion,
        encryptionVersion: e2eeEncryptionVersion,
        keyVersion: 1,
        binding: 'op1',
      );
      final e1 = await crypto.encryptJson(
        key: dekLedger,
        payload: {'amountPaise': 50000},
        aad: aad,
        keyVersion: 1,
      );
      final e2 = await crypto.encryptJson(
        key: dekLedger,
        payload: {'amountPaise': 50000},
        aad: aad,
        keyVersion: 1,
      );
      expect(e1.nonceBase64, isNot(e2.nonceBase64));
      expect(e1.ciphertextBase64, isNot(e2.ciphertextBase64));
    });

    test('fails closed on corrupted ciphertext, tag, wrong key, and AAD substitution', () async {
      final keyring = E2eeKeyring(
        uid: 'uid_alice',
        deviceId: 'dv_${'a1' * 12}',
        activeKeyVersion: 1,
        masterKeysByVersion: {1: crypto.generateMasterKey()},
        crypto: crypto,
      );
      final codec = E2eeDocumentCodec(crypto: crypto);
      final doc = await codec.encryptDocument(
        keyring: keyring,
        domain: E2eeDomain.ledger,
        recordType: E2eeRecordType.transaction,
        docId: '11' * 16,
        payload: {'amountPaise': 125000, 'note': 'Dinner'},
        binding: 'op_${'11' * 16}|rev:0',
      );

      // Valid open succeeds
      final plain = await codec.decryptDocument(
        keyring: keyring,
        domain: E2eeDomain.ledger,
        recordType: E2eeRecordType.transaction,
        docId: '11' * 16,
        data: doc,
        binding: 'op_${'11' * 16}|rev:0',
      );
      expect(plain['amountPaise'], 125000);

      // 1. Cross-document substitution
      await expectLater(
        () => codec.decryptDocument(
          keyring: keyring,
          domain: E2eeDomain.ledger,
          recordType: E2eeRecordType.transaction,
          docId: '22' * 16,
          data: doc,
          binding: 'op_${'11' * 16}|rev:0',
        ),
        throwsA(isA<E2eeFailure>()),
      );

      // 2. Cross-recordType substitution
      await expectLater(
        () => codec.decryptDocument(
          keyring: keyring,
          domain: E2eeDomain.ledger,
          recordType: E2eeRecordType.operation,
          docId: '11' * 16,
          data: doc,
          binding: 'op_${'11' * 16}|rev:0',
        ),
        throwsA(isA<E2eeFailure>()),
      );

      // 3. Revision/binding rollback mismatch
      await expectLater(
        () => codec.decryptDocument(
          keyring: keyring,
          domain: E2eeDomain.ledger,
          recordType: E2eeRecordType.transaction,
          docId: '11' * 16,
          data: doc,
          binding: 'op_${'11' * 16}|rev:1',
        ),
        throwsA(isA<E2eeFailure>()),
      );

      // 4. Cross-user ciphertext substitution
      final bobKeyring = E2eeKeyring(
        uid: 'uid_bob',
        deviceId: 'dv_${'b2' * 12}',
        activeKeyVersion: 1,
        masterKeysByVersion: {1: keyring.masterKeyFor(1)},
        crypto: crypto,
      );
      await expectLater(
        () => codec.decryptDocument(
          keyring: bobKeyring,
          domain: E2eeDomain.ledger,
          recordType: E2eeRecordType.transaction,
          docId: '11' * 16,
          data: doc,
          binding: 'op_${'11' * 16}|rev:0',
        ),
        throwsA(isA<E2eeFailure>()),
      );

      // 5. Corrupted ciphertext byte
      final badCt = base64Decode(doc['encryptedPayload'] as String);
      badCt[0] ^= 0xFF;
      final tamperedDoc = {...doc, 'encryptedPayload': base64Encode(badCt)};
      await expectLater(
        () => codec.decryptDocument(
          keyring: keyring,
          domain: E2eeDomain.ledger,
          recordType: E2eeRecordType.transaction,
          docId: '11' * 16,
          data: tamperedDoc,
          binding: 'op_${'11' * 16}|rev:0',
        ),
        throwsA(
          isA<E2eeFailure>().having(
            (e) => e.code,
            'code',
            E2eeFailureCode.authenticationFailed,
          ),
        ),
      );

      // 6. Corrupted authTag byte
      final badTag = base64Decode(doc['authTag'] as String);
      badTag[0] ^= 0x01;
      await expectLater(
        () => codec.decryptDocument(
          keyring: keyring,
          domain: E2eeDomain.ledger,
          recordType: E2eeRecordType.transaction,
          docId: '11' * 16,
          data: {...doc, 'authTag': base64Encode(badTag)},
          binding: 'op_${'11' * 16}|rev:0',
        ),
        throwsA(isA<E2eeFailure>()),
      );

      keyring.dispose();
      bobKeyring.dispose();
    });

    test(
      'recovery key wrapping, wrong key failure, and key epoch rotation',
      () async {
        final recoveryFormatted = RecoveryKeyCodec.generateFormatted(
          Random(11),
        );
        final recoveryEntropy = RecoveryKeyCodec.decode(recoveryFormatted);
        final wrongFormatted = RecoveryKeyCodec.generateFormatted(Random(12));
        final wrongEntropy = RecoveryKeyCodec.decode(wrongFormatted);

        final mekV1 = crypto.generateMasterKey();
        final mekV2 = crypto.generateMasterKey();
        final slot1 = await crypto.wrapMekWithRecoveryKey(
          recoveryEntropy: recoveryEntropy,
          masterKey: mekV1,
          uid: 'uid_alice',
          keyVersion: 1,
        );
        final slot2 = await crypto.wrapMekWithRecoveryKey(
          recoveryEntropy: recoveryEntropy,
          masterKey: mekV2,
          uid: 'uid_alice',
          keyVersion: 2,
        );

        final doc = KeyEnvelopeDocument.fromFirestoreMap({
          'schemaVersion': 1,
          'encryptionVersion': 1,
          'activeKeyVersion': 2,
          'recoveryKeyId': await crypto.deriveRecoveryKeyId(
            recoveryEntropy: recoveryEntropy,
            uid: 'uid_alice',
          ),
          'slots': {'1': slot1.toJson(), '2': slot2.toJson()},
        });

        final recoveredV1 = await crypto.unwrapMekWithRecoveryKey(
          recoveryEntropy: recoveryEntropy,
          slot: doc.slots[1]!,
          uid: 'uid_alice',
        );
        final recoveredV2 = await crypto.unwrapMekWithRecoveryKey(
          recoveryEntropy: recoveryEntropy,
          slot: doc.slots[2]!,
          uid: 'uid_alice',
        );
        expect(recoveredV1, mekV1);
        expect(recoveredV2, mekV2);

        await expectLater(
          () => crypto.unwrapMekWithRecoveryKey(
            recoveryEntropy: wrongEntropy,
            slot: doc.slots[2]!,
            uid: 'uid_alice',
          ),
          throwsA(isA<E2eeFailure>()),
        );

        // Device keyring lock zeros key buffers and rejects subsequent access
        final session = E2eeSessionController(
          storage: InMemoryDeviceKeyStorage(),
          crypto: crypto,
        );
        await session.bindAccount('production', 'uid_alice');
        final keyring = E2eeKeyring(
          uid: 'uid_alice',
          deviceId: newDeviceId(crypto),
          activeKeyVersion: 1,
          masterKeysByVersion: {1: recoveredV1},
          crypto: crypto,
        );
        await session.saveUnlockedKeyring('production', 'uid_alice', keyring);
        expect(session.isUnlocked, isTrue);

        final codec = E2eeDocumentCodec(crypto: crypto);
        final docV1 = await codec.encryptDocument(
          keyring: keyring,
          domain: E2eeDomain.wallets,
          recordType: E2eeRecordType.walletCurrent,
          docId: 'current',
          payload: {'cashPaise': 50000},
          binding: 'rev:1',
        );

        // Rotate key epoch on device
        keyring.addOrRotateEpoch(2, recoveredV2);
        await session.saveUnlockedKeyring('production', 'uid_alice', keyring);
        final docV2 = await codec.encryptDocument(
          keyring: keyring,
          domain: E2eeDomain.wallets,
          recordType: E2eeRecordType.walletCurrent,
          docId: 'current',
          payload: {'cashPaise': 60000},
          binding: 'rev:2',
        );

        // Historical v1 and rotated v2 both decrypt on upgraded keyring
        expect(
          (await codec.decryptDocument(
            keyring: keyring,
            domain: E2eeDomain.wallets,
            recordType: E2eeRecordType.walletCurrent,
            docId: 'current',
            data: docV1,
            binding: 'rev:1',
          ))['cashPaise'],
          50000,
        );
        expect(
          (await codec.decryptDocument(
            keyring: keyring,
            domain: E2eeDomain.wallets,
            recordType: E2eeRecordType.walletCurrent,
            docId: 'current',
            data: docV2,
            binding: 'rev:2',
          ))['cashPaise'],
          60000,
        );

        // Revoked v1-only device cannot decrypt v2 record
        final revokedKeyring = E2eeKeyring(
          uid: 'uid_alice',
          deviceId: 'dv_${'c3' * 12}',
          activeKeyVersion: 1,
          masterKeysByVersion: {1: mekV1},
          crypto: crypto,
        );
        await expectLater(
          () => codec.decryptDocument(
            keyring: revokedKeyring,
            domain: E2eeDomain.wallets,
            recordType: E2eeRecordType.walletCurrent,
            docId: 'current',
            data: docV2,
            binding: 'rev:2',
          ),
          throwsA(
            isA<E2eeFailure>().having(
              (e) => e.code,
              'code',
              E2eeFailureCode.missingKey,
            ),
          ),
        );
        revokedKeyring.dispose();

        session.lock();
        expect(session.isUnlocked, isFalse);
        expect(() => keyring.masterKeyFor(1), throwsA(isA<E2eeFailure>()));
      },
    );

    test('Argon2id passphrase wrapping, cross-UID isolation, and pending recovery backup scrubbing', () async {
      final crypto = E2eeCryptoEngine();
      final mek = Uint8List.fromList(List<int>.generate(32, (i) => 255 - i));
      const params = PassphraseKdfParams();

      // Short passphrase rejected cleanly.
      await expectLater(
        () => crypto.wrapMekWithPassphrase(
          passphrase: 'too-short',
          masterKey: mek,
          uid: 'uid_pass',
          keyVersion: 1,
          params: params,
        ),
        throwsA(
          isA<E2eeFailure>().having(
            (e) => e.code,
            'code',
            E2eeFailureCode.invalidFormat,
          ),
        ),
      );

      final passSlot = await crypto.wrapMekWithPassphrase(
        passphrase: 'correct-horse-battery-staple-99',
        masterKey: mek,
        uid: 'uid_pass',
        keyVersion: 1,
        params: params,
      );
      final unwrapped = await crypto.unwrapMekWithPassphrase(
        passphrase: 'correct-horse-battery-staple-99',
        slot: passSlot,
        uid: 'uid_pass',
        params: params,
      );
      expect(unwrapped, mek);
      zeroBytes(unwrapped);

      // Wrong passphrase or cross-UID binding fails closed.
      await expectLater(
        () => crypto.unwrapMekWithPassphrase(
          passphrase: 'wrong-horse-battery-staple-99',
          slot: passSlot,
          uid: 'uid_pass',
          params: params,
        ),
        throwsA(
          isA<E2eeFailure>().having(
            (e) => e.code,
            'code',
            E2eeFailureCode.invalidKey,
          ),
        ),
      );
      await expectLater(
        () => crypto.unwrapMekWithPassphrase(
          passphrase: 'correct-horse-battery-staple-99',
          slot: passSlot,
          uid: 'uid_attacker',
          params: params,
        ),
        throwsA(
          isA<E2eeFailure>().having(
            (e) => e.code,
            'code',
            E2eeFailureCode.invalidKey,
          ),
        ),
      );

      // Session preserves sealed device key across lock() and scrubs pending recovery on confirmation.
      final storage = InMemoryDeviceKeyStorage();
      final session = E2eeSessionController(storage: storage, crypto: crypto);
      final recFormatted = RecoveryKeyCodec.generateFormatted(Random(11));
      final kr = E2eeKeyring(
        uid: 'uid_pass',
        deviceId: 'dv_${'d4' * 12}',
        activeKeyVersion: 1,
        masterKeysByVersion: {1: mek},
        crypto: crypto,
      );
      await session.bindAccount('production', 'uid_pass', unlock: false);
      await session.saveUnlockedKeyring(
        'production',
        'uid_pass',
        kr,
        recoveryBackedUp: false,
        pendingRecoveryKey: recFormatted,
      );
      expect(session.hasPendingRecoveryBackup, isTrue);
      expect(session.pendingRecoveryKey, recFormatted);

      session.lock();
      expect(session.isUnlocked, isFalse);
      expect(session.hasDeviceKeys, isTrue);
      await session.unlockFromStorage();
      expect(session.isUnlocked, isTrue);
      expect(session.pendingRecoveryKey, recFormatted);

      await session.markRecoveryBackedUp(clearLocalRecoveryCopy: true);
      expect(session.hasPendingRecoveryBackup, isFalse);
      expect(session.pendingRecoveryKey, isNull);

      await session.clearCurrentAccount();
      expect(session.hasDeviceKeys, isFalse);
      zeroBytes(mek);
    });

    test('Block Store backup requires E2EE availability, isolates accounts/scopes, never claims verified cloud sync, and cleans up on wipe', () async {
      final storage = InMemoryDeviceKeyStorage();
      final cloud = InMemoryCloudRecoveryBackupStore();
      final session = E2eeSessionController(
        storage: storage,
        cloudRecovery: cloud,
        crypto: crypto,
      );
      final keyA = RecoveryKeyCodec.generateFormatted(Random(21));
      final keyIdA = await crypto.deriveRecoveryKeyId(
        recoveryEntropy: RecoveryKeyCodec.decode(keyA),
        uid: 'uid_a',
      );
      final keyB = RecoveryKeyCodec.generateFormatted(Random(22));
      final keyIdB = await crypto.deriveRecoveryKeyId(
        recoveryEntropy: RecoveryKeyCodec.decode(keyB),
        uid: 'uid_b',
      );
      final mekA = crypto.generateMasterKey();
      final krA = E2eeKeyring(
        uid: 'uid_a',
        deviceId: 'dv_${'a1' * 12}',
        activeKeyVersion: 1,
        masterKeysByVersion: {1: mekA},
        crypto: crypto,
      );

      // 1. Refuse storing recovery material when E2EE is unavailable (e.g. no screen lock).
      cloud.availability = const CloudRecoveryAvailability(
        playServicesAvailable: true,
        e2eeAvailable: false,
        capability: CloudRecoveryCapability.e2eeUnavailable,
      );
      final refused = await cloud.backup(
        CloudRecoveryRecord(
          scope: 'production',
          uid: 'uid_a',
          recoveryKeyId: keyIdA,
          activeKeyVersion: 1,
          recoveryKey: keyA,
          updatedAtMs: 1000,
        ),
      );
      expect(refused.saved, isFalse);
      expect(refused.cloudSyncVerified, isFalse);
      expect(cloud.rawEntry('production', 'uid_a'), isNull);

      // 2. When E2EE is available, staging succeeds locally with cloudSyncVerified == false
      //    and leaves offline recovery reminder intact (`hasPendingRecoveryBackup == true`).
      cloud.availability = const CloudRecoveryAvailability(
        playServicesAvailable: true,
        e2eeAvailable: true,
        capability: CloudRecoveryCapability.supported,
      );
      await session.bindAccount('production', 'uid_a', unlock: false);
      await session.saveUnlockedKeyring(
        'production',
        'uid_a',
        krA,
        recoveryBackedUp: false,
        pendingRecoveryKey: keyA,
      );
      final staged = await cloud.backup(
        CloudRecoveryRecord(
          scope: 'production',
          uid: 'uid_a',
          recoveryKeyId: keyIdA,
          activeKeyVersion: 1,
          recoveryKey: keyA,
          updatedAtMs: 2000,
        ),
      );
      await session.recordCloudBackupResult(staged);
      expect(staged.saved, isTrue);
      expect(staged.cloudSyncVerified, isFalse);
      expect(session.cloudBackupStaged, isTrue);
      expect(session.hasPendingRecoveryBackup, isTrue);

      // Seed another account + scope to prove isolation across wipes.
      await cloud.backup(
        CloudRecoveryRecord(
          scope: 'production',
          uid: 'uid_b',
          recoveryKeyId: keyIdB,
          activeKeyVersion: 1,
          recoveryKey: keyB,
          updatedAtMs: 2000,
        ),
      );
      await cloud.backup(
        CloudRecoveryRecord(
          scope: 'emulator',
          uid: 'uid_a',
          recoveryKeyId: keyIdA,
          activeKeyVersion: 1,
          recoveryKey: keyA,
          updatedAtMs: 2000,
        ),
      );

      // Wrong UID / wrong scope / corrupt entry rejection.
      expect(
        CloudRecoveryRecord.tryParse(
          cloud.rawEntry('production', 'uid_a')!,
          expectedScope: 'production',
          expectedUid: 'uid_b',
        ),
        isNull,
      );
      expect(
        CloudRecoveryRecord.tryParse(
          cloud.rawEntry('production', 'uid_a')!,
          expectedScope: 'emulator',
          expectedUid: 'uid_a',
        ),
        isNull,
      );
      cloud.seedCorrupt('production', 'uid_corrupt', '{bad-json');
      final corruptRead = await cloud.retrieve('production', 'uid_corrupt');
      expect(corruptRead.record, isNull);
      expect(corruptRead.status, 'corrupt');

      // 3. Routine Sign out (lock()) preserves Keystore + Block Store.
      session.lock();
      expect(session.isUnlocked, isFalse);
      expect(cloud.rawEntry('production', 'uid_a'), isNotNull);
      await session.unlockFromStorage();
      expect(session.isUnlocked, isTrue);
      expect(session.cloudBackupStaged, isTrue);

      // 4. Clear Local Data wipes BOTH Keystore and Block Store for the active account only.
      await session.clearCurrentAccount();
      expect(session.hasDeviceKeys, isFalse);
      expect(session.cloudBackupStaged, isFalse);
      expect(cloud.rawEntry('production', 'uid_a'), isNull);
      expect(cloud.rawEntry('production', 'uid_b'), isNotNull);
      expect(cloud.rawEntry('emulator', 'uid_a'), isNotNull);

      // 5. eraseAccount wipes target account Block Store cleanly.
      await session.eraseAccount('production', 'uid_b');
      expect(cloud.rawEntry('production', 'uid_b'), isNull);

      zeroBytes(mekA);
    });

    test('Block Store backup requires E2EE availability, isolates accounts/scopes, never claims verified cloud sync, and cleans up on wipe', () async {
      final storage = InMemoryDeviceKeyStorage();
      final cloud = InMemoryCloudRecoveryBackupStore();
      final session = E2eeSessionController(
        storage: storage,
        cloudRecovery: cloud,
        crypto: crypto,
      );
      final keyA = RecoveryKeyCodec.generateFormatted(Random(21));
      final keyIdA = await crypto.deriveRecoveryKeyId(
        recoveryEntropy: RecoveryKeyCodec.decode(keyA),
        uid: 'uid_a',
      );
      final keyB = RecoveryKeyCodec.generateFormatted(Random(22));
      final keyIdB = await crypto.deriveRecoveryKeyId(
        recoveryEntropy: RecoveryKeyCodec.decode(keyB),
        uid: 'uid_b',
      );
      final mekA = crypto.generateMasterKey();
      final krA = E2eeKeyring(
        uid: 'uid_a',
        deviceId: 'dv_${'a1' * 12}',
        activeKeyVersion: 1,
        masterKeysByVersion: {1: mekA},
        crypto: crypto,
      );

      // 1. Refuse storing recovery material when E2EE is unavailable (e.g. no screen lock).
      cloud.availability = const CloudRecoveryAvailability(
        playServicesAvailable: true,
        e2eeAvailable: false,
        capability: CloudRecoveryCapability.e2eeUnavailable,
      );
      final refused = await cloud.backup(
        CloudRecoveryRecord(
          scope: 'production',
          uid: 'uid_a',
          recoveryKeyId: keyIdA,
          activeKeyVersion: 1,
          recoveryKey: keyA,
          updatedAtMs: 1000,
        ),
      );
      expect(refused.saved, isFalse);
      expect(refused.cloudSyncVerified, isFalse);
      expect(cloud.rawEntry('production', 'uid_a'), isNull);

      // 2. When E2EE is available, staging succeeds locally with cloudSyncVerified == false
      //    and leaves offline recovery reminder intact (`hasPendingRecoveryBackup == true`).
      cloud.availability = const CloudRecoveryAvailability(
        playServicesAvailable: true,
        e2eeAvailable: true,
        capability: CloudRecoveryCapability.supported,
      );
      await session.bindAccount('production', 'uid_a', unlock: false);
      await session.saveUnlockedKeyring(
        'production',
        'uid_a',
        krA,
        recoveryBackedUp: false,
        pendingRecoveryKey: keyA,
      );
      final staged = await cloud.backup(
        CloudRecoveryRecord(
          scope: 'production',
          uid: 'uid_a',
          recoveryKeyId: keyIdA,
          activeKeyVersion: 1,
          recoveryKey: keyA,
          updatedAtMs: 2000,
        ),
      );
      await session.recordCloudBackupResult(staged);
      expect(staged.saved, isTrue);
      expect(staged.cloudSyncVerified, isFalse);
      expect(session.cloudBackupStaged, isTrue);
      expect(session.hasPendingRecoveryBackup, isTrue);

      // Seed another account + scope to prove isolation across wipes.
      await cloud.backup(
        CloudRecoveryRecord(
          scope: 'production',
          uid: 'uid_b',
          recoveryKeyId: keyIdB,
          activeKeyVersion: 1,
          recoveryKey: keyB,
          updatedAtMs: 2000,
        ),
      );
      await cloud.backup(
        CloudRecoveryRecord(
          scope: 'emulator',
          uid: 'uid_a',
          recoveryKeyId: keyIdA,
          activeKeyVersion: 1,
          recoveryKey: keyA,
          updatedAtMs: 2000,
        ),
      );

      // Wrong UID / wrong scope / corrupt entry rejection.
      expect(
        CloudRecoveryRecord.tryParse(
          cloud.rawEntry('production', 'uid_a')!,
          expectedScope: 'production',
          expectedUid: 'uid_b',
        ),
        isNull,
      );
      expect(
        CloudRecoveryRecord.tryParse(
          cloud.rawEntry('production', 'uid_a')!,
          expectedScope: 'emulator',
          expectedUid: 'uid_a',
        ),
        isNull,
      );
      cloud.seedCorrupt('production', 'uid_corrupt', '{bad-json');
      final corruptRead = await cloud.retrieve('production', 'uid_corrupt');
      expect(corruptRead.record, isNull);
      expect(corruptRead.status, 'corrupt');

      // 3. Routine Sign out (lock()) preserves Keystore + Block Store.
      session.lock();
      expect(session.isUnlocked, isFalse);
      expect(cloud.rawEntry('production', 'uid_a'), isNotNull);
      await session.unlockFromStorage();
      expect(session.isUnlocked, isTrue);
      expect(session.cloudBackupStaged, isTrue);

      // 4. Clear Local Data wipes BOTH Keystore and Block Store for the active account only.
      await session.clearCurrentAccount();
      expect(session.hasDeviceKeys, isFalse);
      expect(session.cloudBackupStaged, isFalse);
      expect(cloud.rawEntry('production', 'uid_a'), isNull);
      expect(cloud.rawEntry('production', 'uid_b'), isNotNull);
      expect(cloud.rawEntry('emulator', 'uid_a'), isNotNull);

      // 5. eraseAccount wipes target account Block Store cleanly.
      await session.eraseAccount('production', 'uid_b');
      expect(cloud.rawEntry('production', 'uid_b'), isNull);

      zeroBytes(mekA);
    });
  });
}
