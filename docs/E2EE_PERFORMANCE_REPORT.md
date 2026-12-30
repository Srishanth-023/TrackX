# TrackX — E2EE Performance & Firebase Spark Report

**Branch:** `feature/automatic-e2ee-recovery` (extending `dev` / `feature/transparent-e2ee`)

All figures below were measured directly from `test/core/e2ee/e2ee_performance_test.dart`, `test/app/performance_benchmark_test.dart`, and `scripts/trackx-build.ps1` runs on `feature/automatic-e2ee-recovery` (no estimated or synthetic claims).

---

## 1. Cryptographic Throughput & Latency

Measured on host VM (`flutter test --no-pub -r expanded test/core/e2ee/e2ee_performance_test.dart`, `E2eeDocumentCodec` + `E2eeKeyring` with HKDF domain-key caching + `Argon2id` recovery passphrase wrapping):

| Metric | Isolated Run | Full-Suite Parallel Run | Notes |
|---|---|---|---|
| First document encrypt (`firstEncryptUs`) | **21.38 ms** (`21,383 µs`) | **27.82 ms** (`27,818 µs`) | Includes first-use HKDF-SHA-256 domain key derivation + AES-256-GCM encryption |
| Batch encrypt (500 transaction docs) | **156 ms** (~**0.31 ms / doc**) | **272 ms** (~**0.54 ms / doc**) | Reuses cached HKDF domain key in memory (`E2eeKeyring._domainKeyCache`) |
| Batch decrypt (500 transaction docs) | **111 ms** (~**0.22 ms / doc**) | **189 ms** (~**0.38 ms / doc**) | Includes AAD construction, GCM tag verification, and JSON decoding |
| 5,000-entry Analytics summary + balance trend (`analytics5kMs`) | **23 ms** | **35 ms** | Client-side `summarize` + `balanceTrend` over 5,000 decrypted entries |
| Optional Argon2id passphrase wrap (`argon2idWrapMs`) | **240 ms** | **386 ms** | One-time KEK derivation (`19,456 KiB`, `2 iterations`, `2 parallelism`, `cryptography` `Argon2id`) during passphrase setup/rotation |
| Optional Argon2id passphrase unwrap (`argon2idUnwrapMs`) | **105 ms** | **141 ms** | One-time unlock/verification on new device or key rotation |
| Non-E2EE analytics baseline (`agg5k_us`) | — | **37.04 ms** (`37,041 µs`) | `test/app/performance_benchmark_test.dart` baseline |

### Why Latency Stays Low
- **Single-pass HKDF per epoch/domain:** `E2eeKeyring` caches derived 256-bit domain keys (`(keyVersion, E2eeDomain)`) for the active unlocked session rather than re-running HKDF on every record.
- **No password-KDF on hot paths:** High-entropy 256-bit CSPRNG Recovery Keys use fast HKDF-SHA-256 wrapping (`E2eeCryptoEngine`), and optional `Argon2id` passphrase derivation runs only when setting, verifying, or restoring with an explicit recovery passphrase.

---

## 2. Serialized Payload Expansion & Storage Impact

Measured on a representative transaction (`categoryId`, `categoryNameSnapshot`, `walletNameSnapshot`, `amountPaise: 42550`, `note`, `occurredAtMs`) via `test/core/e2ee/e2ee_performance_test.dart`:

| Payload Representation | UTF-8 JSON Size | Difference |
|---|---|---|
| Legacy plaintext transaction (`schemaVersion: 2`) | **334 bytes** | Baseline |
| E2EE transaction envelope (`schemaVersion: 3` + Base64 ciphertext + 12B nonce + 16B GCM authTag + `occurredYm` + `revision` + `lastOperationId`) | **564 bytes** | **+230 bytes** |

- All encrypted document payloads remain strictly bounded in Firestore Rules (`maxEncryptedPayloadBase64Length = 24576`), well below Firestore's 1 MiB document ceiling.
- Optional passphrase recovery adds `passphraseKdf` + bounded `passphraseSlots` (`<= 4` active/historical epochs) only inside `users/{uid}/encryption/keyEnvelope`.

---

## 3. Firebase Spark Quota & Read/Write Architecture

- **Zero extra backend services:** No Cloud KMS, no paid Cloud Functions, and no background polling listeners were added.
- **Month-bucketed ledger queries (`occurredYm`):** `FirebaseLedgerRepository.fetchPage` queries Firestore using coarse `occurredYm` integer buckets alongside bounded `limit` (100/page) and maintains an in-memory `_monthCache` invalidated only when mutations or `keyVersion` changes occur—preventing repeated downloads of full encrypted history when switching tabs or filters.
- **Bounded migration chunks:** `E2eeMigrationCoordinator` reads at most 100 docs per query page and commits at most **20 docs per `WriteBatch`**, keeping Spark write rates controlled and resumable.
- **Keyring / device cost:** Auto-initialization creates 1 doc under `users/{uid}/devices/{deviceId}` and 1 envelope doc under `users/{uid}/encryption/keyEnvelope` (read once on session restoration/unlock/migration check). Retaining Android Keystore-sealed device keys across ordinary `Sign out` avoids extra recovery-unlock writes on routine re-login on the same device.

---

## 4. Android Application Bundle Size Impact

Measured via `scripts/trackx-build.ps1 -Version 1.0.9 -UnsignedVerification -Yes` (`arm64-v8a` production release APK & Play AAB):

| Artifact | Pre-E2EE Baseline (2026-12-27) | Transparent E2EE (`dev`) | Auto Block Store Recovery (`feature/automatic-e2ee-recovery`) | Delta vs Transparent E2EE | Total Delta vs Pre-E2EE |
|---|---|---|---|---|---|
| `app-production-release.apk` (`com.srishanth.trackx`) | **24,638,165 bytes** | **25,289,489 bytes** (~24.1 MiB) | **25,289,819 bytes** (~24.1 MiB) | **+330 bytes (+0.001%)** | **+651,654 bytes (+636.4 KiB / +2.64%)** |
| `app-production-release.aab` (Play bundle) | — | **26,490,098 bytes** (~25.3 MiB) | **26,513,978 bytes** (~25.3 MiB) | **+23,880 bytes (+23.3 KiB)** | Built cleanly (`play-services-auth-blockstore:16.4.0` R8-shrunk) |

Adding `com.google.android.gms:play-services-auth-blockstore:16.4.0` and automatic recovery coordination added only **330 bytes** to the R8-shrunk release APK (`25,289,819` bytes) and **23.3 KiB** to the AAB (`26,513,978` bytes).

Also measured on `feature/automatic-e2ee-recovery` via isolated `flutter test --no-pub -r expanded test/core/e2ee/e2ee_performance_test.dart`:
`firstEncryptUs=9316` (~9.3 ms), `encrypt500Ms=85`, `decrypt500Ms=65`, `analytics5kMs=16`, `argon2idWrapMs=181`, `argon2idUnwrapMs=70`, `plaintextBytes=334`, `encryptedBytes=564` (`+230 bytes`).

Real-device Vivo `V2403i` (`Android 16`, `GMS 26.49.34`) Block Store operations completed synchronously in sub-second interactive latency (~144 ms for `storeBytes` `233` bytes; ~45 ms for `retrieveBytes` across clean reinstall).
