# TrackX final hardening audit

29 November 2026. Scope covers data portability and migration, security, financial integrity, stress and fault handling, and Android release gates. Local branch `feature/final-hardening` started at `312a4cb`. Tests used Windows, Flutter 3.47.8 / Dart 3.13.7, an Android API 37 Pixel_10 AVD, and local Auth and Firestore emulators for `demo-trackx`. No cloud deployment, project mutation, billing change or release promotion occurred.

## Implemented and retained

- Added Settings reports in CSV and versioned JSON, plus a separate authenticated encrypted financial backup. Users control the destination through Android's document picker. Backup inspection validates the original account, environment, receipts, and wallet totals before showing a read-only preview. Reports support IST dates and transaction types. [Backup, restore and migration guide](BACKUP_RESTORE.md)
- Kept atomic ledger and wallet changes, immutable receipts, exact paise arithmetic, revision conflicts, server-confirmed reads and encrypted pending intent recovery. Added an explicit owner-only, query-limited receipt list permission for backup. Existing schemas and write Rules are unchanged.
- Recorded signed Android build `0.1.1+3` in the Production build-number floor. Verifying an empty release catalog proposed build 4. Historical archives and active version files remained intact.
- Package, UI and repository changes are listed in [the progress tracker](MASTER_PROGRESS.md). Existing privacy, network, auth and crash behavior is described in the [security audit](../audit/SECURITY_AUDIT.md) and [recovery audit](../audit/CRASH_RECOVERY.md).

## Local verification

| Scope | Command or evidence | Result |
| --- | --- | --- |
| Formatting and analysis | `dart format --output=none --set-exit-if-changed lib test integration_test` and `flutter analyze --no-pub` | 66 Dart files checked. No analyzer issues. |
| Financial and app regression | `flutter test --no-pub --reporter expanded` | 95 passed, versus 91 at the baseline. Includes exact decimal boundaries, IST calendar fixtures, edit and recovery behavior, and layouts at up to 200% text scale. |
| Rules and separate clients | `npm --prefix rules-tests run test:emulator` | 18 passed, versus 17. Cross-owner and unauthenticated reads denied. Bounded owner receipt reads passed. Concurrent credit, debit and transfer results and revision checks passed. |
| Financial oracle | `flutter test --no-pub test/features/ledger/ledger_test.dart test/features/ledger/financial_export_stress_test.dart` | Eight passed. The seeded journal checked 1,600 legal and rejected operations against an independent integer calculation. |
| Bounded exports | Same targeted suite | Backup and JSON report fully covered 10,000 equal-time transactions in 100 pages each. The 10,001-record path failed without returning an incomplete file. |
| Android document picker | Installed archived Testing APK, saved to Android Downloads, pulled with ADB, and reopened through **Inspect backup** | CSV contained nine synthetic rows and passed the app's reread. The 4,088-byte encrypted file had the v1 envelope and reopened with nine transactions, ten receipts, Cash 2,800 plus Digital 3,200 = 6,000 paise. |
| Android crash/restart | `adb shell am force-stop`, same-package emulator APK reinstall, relaunch and retry | The newest encrypted pending fixture survived process death and was removed on replay. A different account's older fixture stayed intact. Cash 11,700 + Digital 350 = total 12,050 paise. |
| Android integration | `flutter test --no-pub --no-uninstall -d emulator-5568` against both integration targets, plus real Android network toggles | Two mock/Android crypto tests and one Firebase end-to-end test passed. The mock flow opened export and passphrase confirmation. Firebase verified credit and transfer interruptions, exact replay, and backup reconciliation. |
| Historical assets | `./trackx-build.ps1 -Verify`, artifact inspection, `Get-FileHash -Algorithm SHA256` | 42 legacy and four Testing APKs verified. Recovered signed Production APK and native symbol ZIP verified separately. |
| Candidate builds | `scripts/build_testing.ps1 -Environment mock`, `scripts/build_testing.ps1 -Verify`, and `trackx-build.ps1 -Version 0.1.1 -Yes -UnsignedVerification` | Verified the Testing mock package and unsigned ARM64 Production flavor. Production input validation, default version prompt and cancellation behaved as expected. Release script parsing and local workflow path checks passed. |

Raw logs from this run are in `%TEMP%/trackx-final-hardening`. The host benchmark measured 6.397 ms for reporting timezone initialization, 21.363 ms for aggregation and trend over 5,000 entries, and 990 ms for 402 mock ledger writes. Pagination took 5.774 ms across 17 pages. The previous optimization audit recorded 2.507–3.454 ms for timezone initialization and 7.816–8.626 ms for aggregation after that change. This run used the concurrent full suite and cannot establish a performance regression or improvement. Real device memory, energy, first usable cloud data, 50,000-row UI stress, and sustained Firestore load were not measured in this run. [Prior benchmark](../audit/PERFORMANCE_OPTIMIZATION.md) · [Quota and performance model](../audit/PERFORMANCE_REPORT.md)

## Verified Android artifacts

The local candidate catalog is under `releases/verification/final-hardening`. Both builds came from the dirty feature branch with base commit `312a4cb`. Published latest pointers, active version files, and historical archives were preserved.

| Artifact | Bytes | SHA-256 |
| --- | ---: | --- |
| `testing/archive/v0.2.0-alpha.1+2/mock/trackx-testing-v0.2.0-alpha.1+2-mock-7de7aa82303f.apk` | 161,145,711 | `7de7aa82303fe90252ac7239a8504959aced658fb2b51cbe9815c9a3f568be24` |
| `abi-verified/production/verification-unsigned/app-production-release-unsigned.apk` | 21,948,459 | `cc4008d16be77dfbd0d22383c3f6fab7be70a75f6c3792033c03fae0ee9847c6` |

Testing uses the `com.srishanth.trackx.testing` package and a debug certificate. The unsigned `com.srishanth.trackx` APK reports version `0.1.1+4`, `arm64-v8a`, and a non-debuggable manifest. It has minSdk 24, targetSdk 36, the TrackX mark and bundled Inter, Noto Sans Devanagari and Noto Sans Tamil fonts. It has no emulator/debug network configuration and no known mock or emulator markers in the inspected binaries. Its metadata records that Firebase client configuration was not supplied and `productionReady=false`.

The first unsigned diagnostic APK listed ARMv7 and x86-64 because a transitive library carried those ABIs without a matching Flutter engine. Production-only packaging removes those entries and the builder now rejects any discrepancy between Flutter AOT, Flutter engine and complete native APK ABIs. Direct APK inspection confirmed only ARM64 in the corrected candidate. The original unsigned diagnostic is retained separately for audit evidence. [Android variant packaging](https://developer.android.com/reference/tools/gradle-api/8.4/com/android/build/api/variant/JniLibsPackaging)

## Security and synchronization findings

- No P0 issue surfaced in this local scope. A filename-only scan for private-key, service-account and API key literals in app code, Android source, workflows and Firebase files returned no matches. It did not cover Git history or all credential formats.
- npm audit found 14 moderate entries, zero high and zero critical. The findings remain in the pinned Rules/emulator test toolchain. The OSV batch API returned zero advisories across 49 pinned Pub packages. The lockfiles are unchanged. A comprehensive native dependency advisory and Play Integrity enforcement review remain open. [Advisory inventory](../audit/SECURITY_AUDIT.md#npm-advisory-investigation) · [OSV batch API](https://google.github.io/osv.dev/post-v1-querybatch/)
- Apps still use server-confirmed reads and one auth stream. Export uses before/after profile and wallet stamps, a finite record/byte budget, and rejects account changes. A cross-device edit can change the scope between ordinary Logs or Analytics pages until refresh. A stable cloud export checks wallet revision across pages rather than changing the normal screens' query behavior.
- Android backup and device transfer retain the owner's prior policy. The pending intent remains in encrypted app-private `noBackupFilesDir`. User-exported CSV and JSON contain readable financial data by design. Auth token expiry, revocation, email delivery and OEM backup/transfer were not exercised in the current environment.
- Spark compatibility uses ordinary Firestore reads, no paid service and no billing change. A full supported backup can consume roughly 20,006 document reads plus applicable indexing/Rules charges. Review quota from the matching project before rolling back or deploying cloud changes. [Firestore quotas](https://firebase.google.com/docs/firestore/quotas)

## Defects resolved during verification

- Export confirmation previously kept an animated progress indicator behind the dialog. A static live-region status avoids needless background animation while files and consent are pending.
- The initial crypto harness tried to tamper with immutable platform response bytes. The corrected test uses a copy and verified that wrong passphrases and tampered data are rejected.
- Two early Firebase integration runs reported a Flutter scheduler semantics exception. Explicit frame pumping stabilized the automated run while retaining semantic checks. The host mock runner also now aligns the theme control after returning from export. Live accessibility under network changes on physical devices remains unchecked.

## External release gates and recovery

| Severity | Gate | Status |
| --- | --- | --- |
| P1 | Restore that safely reconstructs the ledger and can resume after interruption | Blocked. Preview is implemented. The current Rules and same-UID model make new-account import, merge and replacement unsafe without an approved privileged design. |
| P1 | Authorized signing, approved Firebase target, staged Rules deployment, hosted CI, physical-device staging and Play Integrity enforcement | Blocked. No credentials or project changes were used. Local APK checks only cover package and compile-time isolation. |
| P1 | Signed in-place upgrade from recovered `0.1.1+3` | Blocked on a new candidate signed with the approved certificate and an isolated upgrade fixture. The old APK, verified symbols and build floor are retained. |
| P2 | Emulator dependency advisories, physical-device and third-party file provider behavior, long-duration device and network measurements | Open. Current evidence is from a Windows host and one disposable AVD. |

If export fails, preserve the previous verified copy. If a financial update has an uncertain result, use the existing recovery action to replay the same operation ID. Keep the affected account, build, failure time and wallet revision in the incident record without copying financial notes or credentials. Compare against the server-confirmed wallet and immutable receipts. Roll back application binaries or Rules only through the approved runbook. Removing the receipt list permission disables cloud backup generation in the updated app. It leaves existing writes and stored history intact. [Release and rollback runbook](../RELEASE.md)

## Working tree

Work remains uncommitted on local `feature/final-hardening` at `312a4cb`. `git diff --check` passed. Application changes are confined to export/backup and their wiring, the bounded read permission, the Android file channel, compatibility checks, test extensions, release numbering and documentation. Feature integration preserves existing signed artifacts and version files.

READY FOR LOCAL RELEASE CANDIDATE VERIFICATION ONLY.
