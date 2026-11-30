# Android upgrade and data compatibility

The Production package stays `com.srishanth.trackx`. Its release script checks the archived signing identity and assigns a build number above both the published floor and local archive. The verified floor is `0.1.1+5`. Use a newer release version and the same original signing key for the next public release. Install the new APK over the installed app. The Testing package stays separate so emulator and mock work can continue independently. [Android app signing](https://developer.android.com/studio/publish/app-signing)

## Stored data contracts

| Data | Compatibility contract |
| --- | --- |
| Firebase Auth | Keep the same package, Firebase project and native app storage for session restoration. Auth can require a fresh sign-in if its session is invalid. |
| Wallets, profiles, entries and receipts | Firestore schema v1 retains integer paise, the wallet revision, original IDs and server audit timestamps. Legacy entries omitting reversal links remain readable. |
| Appearance and local preferences | Stable `trackx_appearance` preference namespace and mode names. UI navigation recovery state is v1. |
| Pending operations | Existing encrypted, account-scoped recovery records retain the same version, namespace and operation IDs. A pending change is reconciled against its receipt. |
| Financial display cache | Account-scoped process memory. The next successful server read repopulates it. |
| Mock workspace | V1 local snapshots accept older records with absent optional fields. |
| Backup and export | Backup envelope and payload v1 remain readable. Encrypted backup inspection remains read-only. |

This change requires no schema migration, database scan or app-data reset. Use backward-compatible optional fields for future data additions. For a future migration, review the old and new readers first, use a versioned idempotent transform and checkpoint, retain the original until verification, and test interrupted execution. A destructive or incompatible migration requires verified backups and explicit owner approval.

Transaction types introduced by previous work have rollout requirements. Older clients can misread a transaction with reversal references or fail when they encounter a new entry kind. For shared accounts, upgrade all devices to a compatible APK before recording the new transaction kind. Retain compatible Rules and a compatible rollback build. See the [release runbook](RELEASE.md#stage-and-release) and [backup and restore](final-audit/BACKUP_RESTORE.md).

## Recovery and rollback

- If Android rejects the APK, compare its checksum, signer, package, build code, SDK and ABI with the compatible release. Leave the installed app and app data in place.
- If an update stops while downloading, retry a clean download. If a local record appears invalid after installation, retain it and check recovery status. If authentication needs renewal, use the same Firebase account.
- If the new build has a regression, pause publishing. When needed, release a reviewed compatible fix or rollback build signed with the original key and carrying a new higher Android build number. Android normally rejects downgrades. Keep compatible Rules and immutable receipts in place.
- For release QA, record an isolated account's profile, balances, entries, receipts, appearance, pending operation and encrypted backup before installing the candidate over the previous APK. Verify the session and saved state afterward, then reconcile the pending receipt and inspect the existing backup. Record the device and exact before/after build numbers. Protect the original signing key and never copy signing secrets into test logs.
