# TrackX — E2EE Performance & Firebase Spark Report

**Branch:** `feature/end-to-end-encryption`

All figures below were measured directly from `test/core/e2ee/e2ee_performance_test.dart`, `test/app/performance_benchmark_test.dart`, and `scripts/trackx-build.ps1` runs on this branch (no estimated or synthetic claims).

---

## 1. Cryptographic Throughput & Latency

Measured on host VM (`test/core/e2ee/e2ee_performance_test.dart`, `E2eeDocumentCodec` + `E2eeKeyring` with HKDF domain-key caching):

| Metric | Measured Value | Notes |
|---|---|---|
| First document encrypt (`firstEncryptUs`) | **25.33 ms** (`25,330 µs`) | Includes first-use HKDF-SHA-256 domain key derivation + AES-256-GCM encryption |
| Batch encrypt (500 transaction docs) | **221 ms** (~**0.44 ms / doc**) | Reuses cached HKDF domain key in memory (`E2eeKeyring._domainKeyCache`) |
| Batch decrypt (500 transaction docs) | **156 ms** (~**0.31 ms / doc**) | Includes AAD construction, GCM tag verification, and JSON decoding |
| 5,000-entry Analytics summary + balance trend (`analytics5kMs`) | **31 ms** | Client-side `summarize` + `balanceTrend` over 5,000 decrypted entries |
| Existing non-E2EE analytics benchmark (`agg5k_us`) | **42.28 ms** (`42,275 µs`) | `test/app/performance_benchmark_test.dart` baseline |

### Why Latency Stays Low
- **Single-pass HKDF per epoch/domain:** `E2eeKeyring` caches derived 256-bit domain keys (`(keyVersion, E2eeDomain)`) for the active unlocked session rather than re-running HKDF on every record.
- **No password-KDF on hot paths:** High-entropy 256-bit CSPRNG Recovery Keys use fast HKDF-SHA-256 wrapping (`E2eeCryptoEngine`) only during onboarding, new-device unlock, and recovery key regeneration.

---

## 2. Serialized Payload Expansion & Storage Impact

Measured on a representative transaction (`categoryId`, `categoryNameSnapshot`, `walletNameSnapshot`, `amountPaise: 42550`, `note`, `occurredAtMs`) via `test/core/e2ee/e2ee_performance_test.dart`:

| Payload Representation | UTF-8 JSON Size | Difference |
|---|---|---|
| Legacy plaintext transaction (`schemaVersion: 2`) | **334 bytes** | Baseline |
| E2EE transaction envelope (`schemaVersion: 3` + Base64 ciphertext + 12B nonce + 16B GCM authTag + `occurredYm` + `revision` + `lastOperationId`) | **564 bytes** | **+230 bytes** |

- All encrypted document payloads remain strictly bounded in Firestore Rules (`maxEncryptedPayloadBase64Length = 24576`), well below Firestore's 1 MiB document ceiling.

---

## 3. Firebase Spark Quota & Read/Write Architecture

- **Zero extra backend services:** No Cloud KMS, no paid Cloud Functions, and no background polling listeners were added.
- **Month-bucketed ledger queries (`occurredYm`):** `FirebaseLedgerRepository.fetchPage` queries Firestore using coarse `occurredYm` integer buckets alongside bounded `limit` (100/page) and maintains an in-memory `_monthCache` invalidated only when mutations or `keyVersion` changes occur—preventing repeated downloads of full encrypted history when switching tabs or filters.
- **Bounded migration chunks:** `E2eeMigrationCoordinator` reads at most 100 docs per query page and commits at most **20 docs per `WriteBatch`**, keeping Spark write rates controlled and resumable.
- **Keyring / device cost:** Registering a device adds 1 doc under `users/{uid}/devices/{deviceId}` and 1 envelope doc under `users/{uid}/encryption/keyEnvelope` (read once on unlock/migration check).

---

## 4. Android Application Bundle Size Impact

Measured via `scripts/trackx-build.ps1 -UnsignedVerification -Yes` (`arm64-v8a` production release APK):

| Artifact | Pre-E2EE Observed (2026-12-27) | Post-E2EE Observed (2026-12-28) | Delta |
|---|---|---|---|
| `app-production-release.apk` (`com.srishanth.trackx`) | **24,638,165 bytes** | **25,158,349 bytes** (~24.0 MB) | **+520,184 bytes (+508.0 KiB / +2.11%)** |
| `app-production-release.aab` (Play bundle) | — | **25.2 MB** | Built cleanly |

Adding `cryptography: ^2.9.0`, E2EE crypto/session/migration modules, `TrackXE2eeKeyStore.kt`, and UI/Recovery Kit flows increased the stripped release APK by ~508 KiB (2.11%).
