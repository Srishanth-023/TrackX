# TrackX engineering progress

## Android notifications · 2 December 2026

Branch `notification` starts from `dev` at `f675314`. Native channels, per-account preferences, alarms, branded layouts, the Flutter Settings page, protected routes and the public GitHub update job are implemented. Keep financial summaries generic while TrackX is closed. Balance and recovery alerts reuse foreground evidence. Initial verification passed formatting, analysis, 128 Flutter tests, 22 Firestore Rules tests, Testing Android compilation, and unsigned Production isolation. On the Android 17 emulator, enabling notifications displayed the Android permission prompt, the system registered a daily alarm, and a lock-screen-private branded preview appeared in the notification shade while TrackX was in the background. The Android notification account-scoping test passed on the same emulator, and both Android mock regression cases passed. The sequential Production isolation build passed as `0.1.0+6` and its archive copy passed SHA-256 and 16 KB ZIP alignment. The first Firebase Android run tried to open Transfer during Home refresh. The retry waited for the enabled Transfer action and its editor, and advanced to a Flutter semantics geometry assertion matching upstream issue [#195316](https://github.com/flutter/flutter/issues/195316). The exact same assertion reproduced on pre-notification baseline `f675314`. The Firebase Android integration gate remains open. Continue with the pinned Flutter workflow and verify the full Android suite once a compatible upstream accessibility fix is available. Keep accessibility enabled during validation. Signed Production background delivery, real reboot delivery, and OEM comparison remain unverified. See [notification architecture](../NOTIFICATION_SYSTEM.md) for limitations.

## Updates, Spark quota and compatibility · 30 November 2026

Start from the current `feature/transaction-undo` working tree at `17c66b4`. Earlier Undo and export edits were already present. Keep them and the local APK archives.

| Stage | Status |
| --- | --- |
| Updates | Production lifecycle, Settings NavigationBar update badge, Settings card, package/cert checks, GitHub metadata & `trackx-update.json` validation, retry/rate-limit throttling, browser handoff confirmation, and builder manifest implemented and tested in `app_updates_test.dart`. |
| Spark quota | Shared `FirestoreRequests` cooldown, `quota-exceeded` auth mapping, bounded retries, and stale/read-only UI handling (Home/Analytics/Logs with safe `FutureBuilder` `.ignore()` guards) implemented and verified. Rules suite passed 22/22 cases (`0` skipped). |
| Upgrade preservation | Release floor pinned to archived signed `0.1.1+5`. `aapt`, `apksigner`, and SHA-256 verified the actual APK, legacy v1 storage/mock/export compatibility retained, and existing storage formats preserved. |
| Maintenance and final regression | Completed: `dart format` (`0` changes across 74 files), `flutter analyze` (`0` issues), Flutter suite (`125` passed), Android integration suites (`mock_workspace_test.dart` 2/2 and `firebase_emulator_test.dart` 1/1 on `emulator-5568`), unsigned isolation build (`0.1.2+6`, AOT/DEX `HITS: []`), mock Testing build, archive verify (`42` legacy, `4` Testing, `2` Production APKs), SDK pin (`Flutter 3.47.8`, `Dart 3.13.7`), OSV (`0` of 49 Pub packages), npm audit (`14` moderate, `0` high/critical), and `git diff --check`. |

Production deployment and a new signed production upgrade require a reviewed build and the owner’s signing key. The archived builds remain available.

## Historical final hardening audit

Start from `312a4cb` on local branch `feature/final-hardening`. The working tree was clean at the start. Keep the existing release archives and recovered signed `0.1.1+3` APK and symbols.

| Stage | Status | Evidence or next action |
| --- | --- | --- |
| 01 Backup and migration | Local checks passed. Restore writes and signed upgrade blocked. | Dart, Rules and Android tests verified export data, authenticated encryption and preflight. The archived Testing APK exported nine CSV rows to Android Downloads. A saved encrypted file reopened with nine transactions, ten receipts and the correct wallet totals. |
| 02 Security | Local review and release-package checks complete. Cloud checks blocked. | Owner-scoped bounded receipt listing tested. Existing auth, Rules write paths, App Check, and backup approval preserved. npm audit reproduced 14 moderate test-tooling entries, zero high or critical. OSV matched zero advisories across 49 locked Pub packages. A filename-only secret pattern scan returned zero matches. |
| 03 Financial integrity and sync | Local checks passed. | An independent 1,600-operation integer journal passed. Rules verified conflicting writes and replay. Android Firestore reconciled wallet totals and backup receipts after real network interruptions. |
| 04 Stress and chaos | Main local regression passed. | 95 Flutter tests, 18 Rules tests and three Android integration tests passed. Equal-time 10,000-record pagination and 10,001 rejection passed. Force-stop and restart retained the scoped encrypted operation. Replaying left 11,700 + 350 = 12,050 paise and removed only that account's pending record. |
| 05 Release | Local artifacts verified. External release gates open. | Testing mock and corrected unsigned Production build 4 verified and archived under `releases/verification/final-hardening`. All 42 legacy and four earlier Testing APKs, plus the recovered signed APK and symbols, passed checksums. |

## Existing baseline

At the cleanup baseline, 91 Flutter and 17 Rules tests passed, as did both Android integration tests. Existing features include server-only ledger reads, atomic mutations and receipts, transfer conservation, encrypted pending-operation storage, revision checks, scoped UI recovery, and Testing and Production isolation. These are historical results until the current regression runs.

## Decisions and blockers

- Implement offline user-directed encrypted backup and a read-only inspection preview. Merge and replacement require separate authorization. The current ledger permits one versioned operation per atomic wallet mutation, so the client has no interruption-safe way to import arbitrary history with original IDs, audit timestamps and receipts. Preserve that boundary.
- Keep the previously approved Android backup behavior. Keep emulator data and local QA builds isolated. Cloud deployment, signed distribution, and billing changes are outside this run.

## Changes so far

Export and backup touch Settings/app composition, the Firebase and mock repository adapters, ledger intent validation, and Android's existing Activity/channel. The export page rechecks the signed-in account after file selection before passing payload bytes to the Android write channel. Rules add only bounded owner receipt listing. Tests cover export reconciliation, CSV formula handling, session/mutation rejection, Rules scope, native authenticated encryption and the integer journal. The signed recovered APK and its symbols passed SHA-256 verification. The production numbering script now reads a tracked floor backed by that APK, so it starts above build 3 even with a clean archive.

The native crypto harness now copies immutable platform response bytes before tampering. The export page announces progress without animating behind modal dialogs. Integration tests use explicit frame pumping after two early Flutter scheduler semantics failures. Both final Android integration runs passed. The mock runner aligns and verifies the theme control after closing export.

## Exact continuation

1. Resume work in the existing dirty feature branch at `312a4cb`. Use the [consolidated report](FINAL_AUDIT_REPORT.md) for the completed test commands, outputs and open issues. Raw Android, Flutter, Rules, dependency and build logs are under `%TEMP%/trackx-final-hardening`.
2. The local QA catalog, corrected unsigned APK and hashes are in `releases/verification/final-hardening`. Preparation uses `scripts/trackx-build.ps1 -Environment mock -ReleaseDirectory <new-directory>` and `scripts/trackx-build.ps1 -Version 0.1.1 -Yes -UnsignedVerification -ReleaseDirectory <new-directory>`. Reuse the verified archives when source is unchanged. Keep recovered signed `0.1.1+3` and its symbols under `releases/recovered`.
3. Reproduce local tests after relevant edits with `flutter pub get --enforce-lockfile`, `dart format --output=none --set-exit-if-changed lib test integration_test`, `flutter analyze --no-pub`, `flutter test --no-pub`, and `npm --prefix rules-tests run test:emulator`. Android uses the same mock and Firebase integration commands recorded in the audit. Run network fault and force-stop checks only on a disposable device with `demo-trackx` fixtures.
4. Remaining gates are safe restoration design, signed in-place upgrade, approved isolated Firebase project and Rules deployment, hosted CI, signed physical-device checks, and Play Integrity enforcement. A compatible replacement for the moderate-advisory emulator toolchain and a native advisory review are open. Existing local tests need no rerun to assess these gates while their tested source is unchanged.

## Build script consolidation

`scripts/trackx-build.ps1` now dispatches both streams and verifies their archives directly. The Testing workflow and current guides use it. The PowerShell parser, argument guards, existing archive checks, real Testing mock build, and unsigned Production build 4 checksum passed. The emulator, USB and unsigned staging options forwarded the expected Flutter flags.

The unified entry point now lives in `scripts/`. Both CI workflows use that path. The relocated script verified the existing archive, built Testing mock and unsigned Production from outside the repository, and verified their outputs.

## Release source review

On 30 November 2026, formatting, static analysis, 95 Flutter tests, 18 Firestore Rules tests and the archive verification passed. The archive includes signed Production build `0.1.0+4`. It was compiled from a working tree with uncommitted changes. Rebuild the next signed candidate from the reviewed release commit, then check it on the phone before publishing.
