# TrackX — Encrypted Cloud Firestore Schema Specification (`v3`)

**Status:** Approved Phase 02–05 Specification (`D-E2EE-01` .. `D-E2EE-06`)  
**Rule Coexistence:** Supports `v1`/`v2` plaintext accounts cleanly alongside locked `v3` E2EE accounts. Any account at `schemaVersion >= 3` or with an active `encryptionMigration` lock permanently rejects `v1`/`v2` writes and schema downgrades.

---

## 1. Common Encrypted Envelope Fields

Every encrypted document (`schemaVersion: 3`) carries:
- `schemaVersion`: `3` (`int`)
- `encryptionVersion`: `1` (`int`)
- `keyVersion`: `int >= 1`
- `nonce`: Base64-encoded 12-byte CSPRNG IV
- `authTag`: Base64-encoded 16-byte AES-256-GCM authentication tag
- `encryptedPayload`: Base64-encoded AES-256-GCM ciphertext (`<= 24576` Base64 chars)

Canonical AAD format (UTF-8):
```text
trackx:v1|u:<len>:<uid>|t:<len>:<recordType>|d:<len>:<docId>|s:<schema>|e:<encVer>|k:<keyVer>|b:<len>:<binding>
```

---

## 2. Collection-by-Collection Schema & Visible Metadata Justification

| Path | Visible Unencrypted Metadata | Why Required by Rules / Spark Sync | Encrypted Inside `encryptedPayload` (`recordType`, `binding`) |
|---|---|---|---|
| `users/{uid}` | `schemaVersion: 3`, `encryptionState: 'migrating'\|'active'`, `encryptionVersion`, `keyVersion`, `nonce`, `authTag`, `encryptedPayload`, `createdAt`, `updatedAt` | Anti-downgrade rule enforcement, migration state lock, audit timestamps | `recordType=profile`, `docId=uid`, `binding="profile"` -> `username`, `nickname`, `currency: 'INR'` |
| `users/{uid}/encryption/keyEnvelope` | `schemaVersion: 1`, `encryptionVersion: 1`, `activeKeyVersion`, `recoveryKeyId` (`16hex`), `slots` (map of `WrappedMekSlot`), optional `passphraseKdf` (`alg:'argon2id', m, t, p`), optional `passphraseSlots`, `updatedAt` | Enables authorized new-device recovery unwrap via Recovery Key or optional Argon2id Passphrase without backend functions (contains AES-GCM ciphertext + 16B random salts only) | Master key bytes (`MEK`) wrapped under `KEK_rec` (`binding="slot:<keyVersion>"`) and optionally `KEK_pass` (`binding="slot:pass:<keyVersion>"`) |
| `users/{uid}/encryption/migration` | `schemaVersion: 1`, `state` (`locking\|migrating\|verifying\|cleaning\|complete`), `fromWalletSchema` (`1\|2`), `migratedTransactions`, `expectedTransactions`, `updatedAt` | Server-enforced lock stopping legacy `v1`/`v2` writes during mid-flight migration; strictly zero financial figures | No financial data stored in migration checkpoint |
| `users/{uid}/devices/{deviceId}` | `schemaVersion: 1`, `deviceId` (`dv_<24hex>`), `encryptionVersion`, `keyVersion`, `status` (`active\|revoked`), `nonce`, `authTag`, `encryptedPayload`, `createdAt`, `lastSeenAt`, `revokedAt?` | Device authorization audit & revocation check without revealing device OS/model names in plaintext | `recordType=device`, `docId=deviceId`, `binding="device"` -> `deviceLabel` |
| `users/{uid}/wallets/current` | `schemaVersion: 3`, `encryptionVersion`, `keyVersion`, `revision` (`int >= 0`), `lastOperationId` (`""` or `32hex`), `nonce`, `authTag`, `encryptedPayload`, `updatedAt` | Optimistic concurrency, monotonic `revision == before.revision + 1`, atomic replay lock | `recordType=wallet_current`, `docId="current"`, `binding="rev:<revision>\|op:<lastOperationId>"` -> `cashPaise`, `digitalPaise`, `activeDigitalIds`, `digitalWallets` array (`id`, `name`, `balancePaise`, `icon`, `color`, `createdAtMs`, `updatedAtMs`) |
| `users/{uid}/archivedWallets/{walletId}` | `schemaVersion: 3`, `encryptionVersion`, `keyVersion`, `lastOperationId`, `nonce`, `authTag`, `encryptedPayload`, `archivedAt` | Server wallet-archive/restore atomic coupling & list pagination (`archivedAt DESC`) | `recordType=archived_wallet`, `docId=walletId`, `binding="op:<lastOperationId>"` -> `name`, `icon`, `color`, `createdAtMs`, `archivedAtMs` |
| `users/{uid}/transactions/{id}` | `schemaVersion: 3`, `encryptionVersion`, `keyVersion`, `revision`, `lastOperationId`, `occurredYm` (`int` `100001..999912`), `reversesEntryId?`, `reversedByEntryId?`, `nonce`, `authTag`, `encryptedPayload`, `createdAt`, `updatedAt` | Coarse `YYYYMM` Spark query bucket (`D-E2EE-01`), write-once reversal lock, replay & edit linking | `recordType=transaction`, `docId=id`, `binding="op:<lastOperationId>\|rev:<revision>\|ym:<occurredYm>"` -> `kind`, `wallet`, `destination`, `walletNameSnapshot`, `destinationNameSnapshot`, `categoryId`, `categoryNameSnapshot`, `reminderId`, `reminderOccurrenceKey`, `debtId`, `amountPaise`, `adjustmentDirection`, `note`, `occurredAtMs` |
| `users/{uid}/operations/{id}` | `schemaVersion: 3`, `encryptionVersion`, `keyVersion`, `action` (`create\|adjust\|edit\|reverse`), `entryId`, `expectedRevision`, `resultRevision`, `reversesEntryId?`, `nonce`, `authTag`, `encryptedPayload`, `createdAt` | Single-use `!exists(operations/{id})` replay guard, atomic transaction coupling, monotonic edit revision verification | `recordType=operation`, `docId=id`, `binding="act:<action>\|entry:<entryId>\|exp:<expectedRevision>\|res:<resultRevision>"` -> full receipt intent fields (`kind`, `wallet`, `destination`, snapshots, category, reminder, debt, `amountPaise`, `note`, `occurredAtMs`, `categoryCleared`) |
| `users/{uid}/walletOps/{id}` | `schemaVersion: 3`, `encryptionVersion`, `keyVersion`, `action` (`wallet_add\|wallet_update\|wallet_reorder\|wallet_archive\|wallet_restore\|migrate_v3`), `walletId`, `expectedRevision`, `resultRevision`, `nonce`, `authTag`, `encryptedPayload`, `createdAt` | Single-use wallet lifecycle idempotency & revision check | `recordType=wallet_op`, `docId=id`, `binding="act:<action>\|w:<walletId>\|exp:<expectedRevision>\|res:<resultRevision>"` -> `walletName`, `amountPaise` |
| `users/{uid}/categories/{categoryId}` | `schemaVersion: 3`, `encryptionVersion`, `keyVersion`, `nonce`, `authTag`, `encryptedPayload`, `createdAt`, `updatedAt` | Document identity (`cat_cr_*`, `cat_db_*`, `cat_u_*`) + owner isolation (`limit <= 100`) | `recordType=category`, `docId=categoryId`, `binding="category"` -> `kind`, `name`, `icon`, `color`, `sortOrder`, `isDefault`, `archived`, `archivedAtMs`, `createdAtMs` |
| `users/{uid}/debts/{id}` | `schemaVersion: 3`, `encryptionVersion`, `keyVersion`, `lentYm`, `entryId`, `nonce`, `authTag`, `encryptedPayload`, `createdAt`, `updatedAt` | Coarse `YYYYMM` ordering, atomic entry coupling on creation | `recordType=debt`, `docId=id`, `binding="entry:<entryId>\|ym:<lentYm>"` -> `borrowerName`, `amountLentPaise`, `repaidPaise`, `sourceWalletId`, `sourceWalletNameSnapshot`, `lentAtMs`, `expectedRepaymentDay`, `note`, `reminderEnabled`, `reminderTimeMinutes`, `cancelled` |
| `users/{uid}/debtRepayments/{id}` | `schemaVersion: 3`, `encryptionVersion`, `keyVersion`, `debtId`, `occurredYm`, `nonce`, `authTag`, `encryptedPayload`, `createdAt`, `updatedAt` | Debt grouping (`db_<24hex>`) + coarse `YYYYMM` ordering | `recordType=debt_repayment`, `docId=id`, `binding="debt:<debtId>\|ym:<occurredYm>"` -> `amountPaise`, `walletId`, `walletNameSnapshot`, `note`, `occurredAtMs`, `reversed` |
| `users/{uid}/reminders/{id}` | `schemaVersion: 3`, `encryptionVersion`, `keyVersion`, `nonce`, `authTag`, `encryptedPayload`, `createdAt`, `updatedAt` | Owner-scoped document sync (`rm_<24hex>`) | `recordType=reminder`, `docId=id`, `binding="reminder"` -> `title`, `category`, `amountPaise`, `walletId`, `frequency`, `interval`, `startDay`, `endDay`, `timeMinutes`, `monthEndPolicy`, `advanceDays`, `snoozeMinutes`, `note`, `status`, `defaultDebitCategoryId`, `defaultDebitCategoryNameSnapshot`, `snoozedOccurrenceKey`, `snoozedUntilMs` |
| `users/{uid}/reminderOccurrences/{id}` | `schemaVersion: 3`, `encryptionVersion`, `keyVersion`, `reminderId`, `state` (`snoozed\|skipped\|recorded`), `entryId?`, `operationId?`, `reversedByEntryId?`, `nonce`, `authTag`, `encryptedPayload`, `createdAt`, `updatedAt` | Atomic reminder-claim lock (`!exists` or `snoozed` -> `recorded`, prevent double-recording) + reversal marking | `recordType=reminder_occurrence`, `docId=id`, `binding="rem:<reminderId>\|st:<state>\|op:<operationId??''>"` -> `occurrenceKey`, `scheduledAtMs`, `walletId`, `snoozedUntilMs`, `recordedAmountPaise` |
