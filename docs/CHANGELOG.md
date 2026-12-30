# Changelog

## Unreleased

- Enhanced the category experience across Home, Category Management, Interactive Tutorials, and Analytics: added a Home **Categories** shortcut, `ManageCategoriesPage` Debit/Credit animations with preserved scroll and collapsible archived categories, a sandboxed 6-step auto-launching Category Tutorial with Help & tutorials replay, a dedicated **Categories** view in Analytics (Share donut & Compare bar charts, ranked comparisons, insights sheet, and Spark-cached period counts), and synced per-account default-hidden amount visibility across Home and Analytics.
- Integrated custom transaction categories, adaptive Credit/Debit/Accounts analytics and resumable account deletion on dev.
- Added branded PDF reports with date, type, wallet and category filtering while preserving CSV, JSON and encrypted backup.
- Added reviewed text-based PDF statement imports through the existing atomic ledger engine, with password support and duplicate checks.
- Home balances start hidden, save the account-specific visibility preference, and show a currency mask. Confirmed operation feedback dismisses after four seconds, with Undo still accessible through Logs.

- Hardened Android release & Play Store readiness: disabled Android Auto Backup/device transfer (`allowBackup=false`, `data_extraction_rules.xml`, `backup_rules.xml`), enabled R8 minification & resource shrinking (`proguard-rules.pro`), enabled Dart `--obfuscate --split-debug-info`, added 16 KB ELF page-alignment verification on APK & Play AAB (`scripts/trackx-build.ps1`), and gated off-Play GitHub APK update checks/notifications behind `TRACKX_DISTRIBUTION=play`.
- Implemented Spark-compatible multi-step In-App Account Deletion (`AccountDeletionPage`, `FirebaseAccountDeletionRepository`, `SessionGate` interrupted-deletion recovery, and Firestore Rules write freeze via `users/{uid}/accountMeta/deletion` before bounded batch cleanup, local keystore/notification cleanup, and Firebase Auth deletion).
- Added In-App Legal, Privacy & Support UI (`Privacy Policy`, `Terms & Conditions`, `Financial Disclaimer`, `Help & support` with FAQ and sanitized diagnostic copy, `About TrackX`, and Auth sign-in footer links; clearly marked owner review placeholders).
- Added configurable Default Transaction Wallet preference (`DefaultWalletStorage` + Settings selector; Credit & Debit default to explicit wallet selection unless configured) and updated `scripts/trackx-build.ps1` Production version prompt to default to the latest release version.
- Aligned CI/maintenance Flutter pin (`3.44.5` / Dart `3.12.2`) across GitHub Actions and `scripts/trackx-maintenance.ps1`, updated `rules-tests` tooling dependencies to resolve critical/high npm advisories (`0` critical, `0` high), and documented data inventory & SBOM (`docs/audit/PRIVACY_DATA_INVENTORY.md`, `docs/audit/SBOM_LICENSES.md`).
- Replaced the startup arcs with two money tracks that converge into the supplied TrackX mark.
- Added an isolated Android mock workspace with local auth, saved sessions, and a fully interactive account and ledger.
- Added Cash ↔ Digital transfers, transfer previews and edits, and separate transfer reporting outside income and expenditure.

- Preserve the exact encrypted transaction retry on Android across process restarts and keep the retry action accessible when Home cannot load balances.
- Expand local regression coverage for receipt immutability, account isolation, ledger reconciliation, recovery, and the 5,000-entry analytics cap.
- Added a versioned Android APK archive and PowerShell workflow for local and CI verification.
- Preserved the available `0.1.0+1` APKs and recorded their provenance and SHA-256 checksums.
- Made the existing debug-only Firebase emulator initialization explicit to the Dart compiler so release APKs can exclude it.

## 0.1.0+1 local candidate

- Added Android onboarding with email and password, Cash and Digital wallets, an atomic ledger, analytics, editable logs, and device-only data clearing.
- Verified the original candidate locally with Firebase emulators. See the [release runbook](RELEASE.md) for the distribution gates.
