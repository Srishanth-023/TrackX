import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/core/e2ee/e2ee_crypto.dart';
import 'package:trackx/core/e2ee/e2ee_document_codec.dart';
import 'package:trackx/core/e2ee/e2ee_session.dart';
import 'package:trackx/core/reporting_time.dart';
import 'package:trackx/features/analytics/cash_flow.dart';
import 'package:trackx/features/ledger/ledger.dart';

void main() {
  test(
    'benchmark AES-256-GCM document encryption/decryption, payload size overhead, and 5k analytics',
    () async {
      final crypto = E2eeCryptoEngine();
      final codec = E2eeDocumentCodec(crypto: crypto);
      final mek = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
      final keyring = E2eeKeyring(
        uid: 'uid_perf_bench',
        deviceId: '00112233445566778899aabbccddeeff',
        activeKeyVersion: 1,
        masterKeysByVersion: {1: mek},
        crypto: crypto,
      );

      final samplePayload = <String, Object?>{
        'kind': 'debit',
        'wallet': 'wlt_0123456789abcdef',
        'walletNameSnapshot': 'HDFC Main Account',
        'categoryId': 'cat_food',
        'categoryNameSnapshot': 'Food',
        'amountPaise': 42550,
        'adjustmentDirection': 0,
        'note': 'Lunch order from canteen',
        'occurredAtMs': 1798440000000,
      };
      const opId = '0123456789abcdef0123456789abcdef';
      const binding = 'op:$opId|rev:0|ym:202612';

      // Warm HKDF domain key cache once, then measure per-record throughput.
      final firstWatch = Stopwatch()..start();
      final encryptedSample = await codec.encryptDocument(
        keyring: keyring,
        domain: E2eeDomain.ledger,
        recordType: E2eeRecordType.transaction,
        docId: opId,
        payload: samplePayload,
        binding: binding,
      );
      firstWatch.stop();

      final plaintextJson = {
        ...samplePayload,
        'revision': 0,
        'lastOperationId': opId,
        'schemaVersion': 2,
      };
      final encryptedDoc = {
        ...encryptedSample,
        'revision': 0,
        'lastOperationId': opId,
        'occurredYm': 202612,
      };
      final plaintextBytes = utf8.encode(jsonEncode(plaintextJson)).length;
      final encryptedBytes = utf8.encode(jsonEncode(encryptedDoc)).length;

      const batchCount = 500;
      final envelopes = <Map<String, Object?>>[];
      final encryptWatch = Stopwatch()..start();
      for (var i = 0; i < batchCount; i++) {
        final docId = i.toRadixString(16).padLeft(32, '0');
        envelopes.add(
          await codec.encryptDocument(
            keyring: keyring,
            domain: E2eeDomain.ledger,
            recordType: E2eeRecordType.transaction,
            docId: docId,
            payload: {...samplePayload, 'amountPaise': 100 + i},
            binding: 'op:$docId|rev:0|ym:202612',
          ),
        );
      }
      encryptWatch.stop();

      final decryptWatch = Stopwatch()..start();
      for (var i = 0; i < batchCount; i++) {
        final docId = i.toRadixString(16).padLeft(32, '0');
        final clear = await codec.decryptDocument(
          keyring: keyring,
          domain: E2eeDomain.ledger,
          recordType: E2eeRecordType.transaction,
          docId: docId,
          data: envelopes[i],
          binding: 'op:$docId|rev:0|ym:202612',
        );
        expect(clear['amountPaise'], 100 + i);
      }
      decryptWatch.stop();

      final now = reportingTime(DateTime.utc(2026, 12, 28, 12, 0));
      final window = reportWindow(ReportPeriod.general, now);
      final entries5k = List<LedgerEntry>.generate(5000, (index) {
        final kind = index % 10 == 0
            ? EntryKind.transfer
            : index.isEven
            ? EntryKind.credit
            : EntryKind.debit;
        return LedgerEntry(
          id: index.toRadixString(16).padLeft(32, '0'),
          kind: kind,
          wallet: index.isEven ? WalletKind.cash : WalletKind.digital,
          destination: kind == EntryKind.transfer
              ? (index.isEven ? WalletKind.digital : WalletKind.cash)
              : null,
          amountPaise: 150 + (index % 500),
          note: 'Item $index',
          occurredAt: window.start.add(Duration(minutes: index * 8)),
          revision: 0,
          adjustmentDirection: 0,
        );
      });
      final analyticsWatch = Stopwatch()..start();
      final report = summarize(ReportPeriod.general, window, entries5k);
      final trend = balanceTrend(report, currentTotalPaise: 500000, now: now);
      analyticsWatch.stop();
      expect(trend, isNotEmpty);

      final argonWrapWatch = Stopwatch()..start();
      final passSlot = await crypto.wrapMekWithPassphrase(
        passphrase: 'trackx-benchmark-passphrase-2026',
        masterKey: mek,
        uid: 'uid_perf_bench',
        keyVersion: 1,
      );
      argonWrapWatch.stop();

      final argonUnwrapWatch = Stopwatch()..start();
      final recoveredMek = await crypto.unwrapMekWithPassphrase(
        passphrase: 'trackx-benchmark-passphrase-2026',
        slot: passSlot,
        uid: 'uid_perf_bench',
        params: const PassphraseKdfParams(),
      );
      argonUnwrapWatch.stop();
      expect(recoveredMek, mek);
      zeroBytes(recoveredMek);

      debugPrint(
        'E2EE_BENCHMARK firstEncryptUs=${firstWatch.elapsedMicroseconds} '
        'encrypt500Ms=${encryptWatch.elapsedMilliseconds} '
        'decrypt500Ms=${decryptWatch.elapsedMilliseconds} '
        'plaintextBytes=$plaintextBytes encryptedBytes=$encryptedBytes '
        'expansionBytes=${encryptedBytes - plaintextBytes} '
        'analytics5kMs=${analyticsWatch.elapsedMilliseconds} '
        'argon2idWrapMs=${argonWrapWatch.elapsedMilliseconds} '
        'argon2idUnwrapMs=${argonUnwrapWatch.elapsedMilliseconds}',
      );

      expect(encryptWatch.elapsedMilliseconds, lessThan(15000));
      expect(decryptWatch.elapsedMilliseconds, lessThan(15000));
      expect(encryptedBytes, lessThan(4096));
      keyring.dispose();
    },
  );
}
