# Changelog

## Unreleased

- Preserve the exact encrypted transaction retry on Android across process restarts and keep the retry action accessible when Home cannot load balances.
- Expand local regression coverage for receipt immutability, account isolation, ledger reconciliation, recovery, and the 5,000-entry analytics cap.
- Added a versioned Android APK archive and PowerShell workflow for local and CI verification.
- Preserved the available `0.1.0+1` APKs and recorded their provenance and SHA-256 checksums.
- Made the existing debug-only Firebase emulator initialization explicit to the Dart compiler so release APKs can exclude it.

## 0.1.0+1 local candidate

- Added Android onboarding with email and password, Cash and Digital wallets, an atomic ledger, analytics, editable logs, and device-only data clearing.
- Verified the original candidate locally with Firebase emulators. See the [release runbook](RELEASE.md) for the distribution gates.
