# TrackX backup, inspection, and upgrade safety

## Export on Android

1. Sign in and open **Settings → Data and storage → Export & backup**. Resolve any unconfirmed transaction first. For a cloud account, connect to the network.
2. To save a report, choose **Complete history**, **Current month**, **Current year**, or **Custom date range**. For a custom period, choose both a start and an end date. Optionally select a transaction type and choose CSV or JSON.
3. Tap **Export transaction report**. Review the unencrypted-file prompt, then use Android’s file picker to choose where to save it. Android Files can share the saved document. Reports include financial amounts and notes, so choose the destination and recipients carefully.
4. To make a complete backup, tap **Create encrypted backup** on Android 8 or newer. Enter and confirm a passphrase of 12–128 characters, choose a destination, and wait for **Encrypted backup saved and verified**. Store the file and passphrase separately. Keep dated copies in a location independent of your phone.
5. Tap **Inspect backup**, choose the saved file, and enter the passphrase. Check the verified transaction and receipt counts, the export date, and the wallet totals. This preview is read-only.

Cloud reports and backups use confirmed server reads. Reporting dates follow Asia/Kolkata. CSV escapes fields and neutralizes spreadsheet formulas. JSON reports are versioned and include the selected transactions. Reports keep reversed originals and compensating entries for audit. JSON includes the reciprocal identifiers when present. CSV adds two reference columns and a reversal direction column. This representation is independent of the Analytics exclusion policy. Both report formats omit reusable credentials. Encrypted backup carries the complete supported financial dataset: profile names, owner and environment identifiers, wallet state, current ledger entries and revisions, receipts, and occurrence and receipt timestamps. It omits sign-in credentials and profile email.

## File format and verification

The `.txbk` envelope is the four ASCII bytes `TXBK`, one version byte `01`, a 16-byte salt, a 12-byte nonce, and AES-256-GCM ciphertext with a 16-byte authentication tag. The header is authenticated. The key is derived with JCA PBKDF2-HMAC-SHA256 and 600,000 iterations. The payload is UTF-8 JSON with `format=trackx-backup`, `version=1`, `ledgerSchema=1`, and `currency=INR`. TrackX requires the original passphrase to open the file. [OWASP password storage guidance](https://cheatsheetseries.owasp.org/cheatsheets/Password_Storage_Cheat_Sheet.html)

TrackX compares profile and wallet revision stamps around paginated server reads. If the ledger changes during export, retry when activity settles. Inspection authenticates the envelope and checks ownership before showing a preview. It validates amounts, wallet references, revisions, dates, matching receipts and duplicate IDs, checks the reciprocal references and exact inverse for each reversal, then independently reconciles both wallet totals against the ledger. The inspector also reads earlier backups that contain no reversals. The app decrypts and compares the new ciphertext before saving. Android reopens the saved bytes and compares them before reporting success. Keep the previous verified copy if the picker or destination reports a write error.

Reports support up to 10,000 transactions per selected date range. Backups support up to 10,000 ledger operations, counting edits, and both have a 16 MiB payload limit. Report type filtering happens after dates and read limits are applied. An export that exceeds a limit fails without producing a truncated backup. The app uses the Android Storage Access Framework to access the document the user selects. [Android document storage](https://developer.android.com/training/data-storage/shared/documents-files)

## Restoration boundary

The app can inspect a backup while signed in to its original Firebase project, environment, and UID, or original local mock account. It does not write restored data. Ordinary Firestore sync does not provide an independent copy of the ledger. Existing Rules require a wallet, ledger entry and immutable receipt to change together and bind each write to the current revision. Replaying the whole ledger as user writes can stop partway, recreate audit timestamps, or change history. A newly initialized account also has a different UID. Merge, replacement, and privileged recovery remain blocked on authorization and a tested restore design. The backup v1 file does not preserve every original profile, wallet and entry audit timestamp required for byte-for-byte reconstruction.

The app uses ordinary Spark reads. Cloud backup and restore, point-in-time recovery, and managed export/import remain outside this workflow. A full backup at the supported limit can use about 20,006 document reads plus applicable index or Rules reads. The total depends on transaction and receipt counts, empty terminating queries, and current Firestore pricing rules. Project quota is shared, so avoid repeating large exports while actively editing. [Firestore quotas](https://firebase.google.com/docs/firestore/quotas) · [Firestore pricing](https://firebase.google.com/docs/firestore/pricing)

## Migration safety

Firestore documents, mock persistence, native pending operations and exported financial files retain their format version 1. Existing scoped UI preferences and caches have no format change. The one Rules change permits paged receipt reads for the same authenticated owner. It requires deployment in the matching environment before cloud backup works there. No collection migration, data rewrite or new index is required. Old clients keep their existing read/write permissions. Restore preflight rejects unsupported versions and inconsistent money instead of substituting data.

The recovered signed `0.1.1+3` APK and symbols are preserved. A real upgrade from it requires a new package signed with the same authorized certificate and isolated account fixtures. That upgrade was not executed. The tracked Production build-number floor protects Android upgrade ordering even when the original release catalog is unavailable.

## Verification

See the [consolidated hardening audit](FINAL_AUDIT_REPORT.md) for current test commands and results, and [MASTER_PROGRESS.md](MASTER_PROGRESS.md) to resume verification.
