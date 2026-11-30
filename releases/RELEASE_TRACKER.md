# TrackX Release Tracker

Central release ledger tracking both **Testing** and **Production** streams.  
See [RELEASE_STREAMS.md](../docs/RELEASE_STREAMS.md) for flavor, branching, versioning, isolation, and promotion policies.

---

## 1. Stream Snapshot

| Stream | App Label & ID | Current Version | Build # | Source Branch | Latest Manifest | Production Ready |
|---|---|---|---:|---|---|---|
| **Testing** | `TrackX Testing` (`com.srishanth.trackx.testing`) | `0.2.0-alpha.1` | `2` | `dev` | [testing/latest/manifest.json](testing/latest/manifest.json) | Testing only |
| **Production** | `TrackX` (`com.srishanth.trackx`) | `0.1.0` prompt default | Calculated from the Production archive and version tags | `main` | `releases/production/latest.json` (local) | Signed build and rollout require approval |
| **Legacy Archive** | Pre-stream `0.1.0+1` | `0.1.0` | `1` | Historical `main`/`dev` | [releases/latest/manifest.json](latest/manifest.json) | Preserved read-only |

---

## 2. Latest Archived Build Locations

### Testing Stream (`releases/testing/archive/v0.2.0-alpha.1+2/`)
| Configuration | Environment | ABI(s) | Signing | Size (bytes) | Archive Path (`releases/testing/`) | SHA-256 Prefix | Verification |
|---|---|---|---|---:|---|---|---|
| `mock` | `mock` (offline) | `arm64-v8a`, `armeabi-v7a`, `x86_64` | `debug-signed` | 161,109,819 | `archive/v0.2.0-alpha.1+2/mock/trackx-testing-v0.2.0-alpha.1+2-mock-05f235508a3b.apk` | `05f235508a3b` | `artifact-checks-passed` |
| `emulator` | `emulator` (`10.0.2.2`) | `x86_64` | `debug-signed` | 161,109,579 | `archive/v0.2.0-alpha.1+2/emulator/trackx-testing-v0.2.0-alpha.1+2-emulator-0e880cae8ef5.apk` | `0e880cae8ef5` | `artifact-checks-passed` |
| `emulator-usb` | `emulator` (ADB reverse) | `arm64-v8a` | `debug-signed` | 161,109,674 | `archive/v0.2.0-alpha.1+2/emulator/trackx-testing-v0.2.0-alpha.1+2-emulator-usb-a18c0858bda0.apk` | `a18c0858bda0` | `artifact-checks-passed` |
| `staging-unsigned` | `staging` (release) | `arm64-v8a` | `unsigned` | 21,838,170 | `archive/v0.2.0-alpha.1+2/staging/trackx-testing-v0.2.0-alpha.1+2-staging-unsigned-dba65575acad.apk` | `dba65575acad` | `artifact-checks-passed` |

### Production Stream (`releases/production/`, git-ignored local archive)
Verified signed production builds created via `.\scripts\trackx-build.ps1` are stored locally under:
- `releases/production/v<ver>/build-<num>/TrackX-v<ver>.apk`
- `releases/production/v<ver>/build-<num>/metadata.json`
- `releases/production/v<ver>/build-<num>/RELEASE_NOTES.md`
- `releases/production/v<ver>/build-<num>/SHA256SUMS.txt`
- `releases/production/latest.json` (updated only after APK, SHA-256, signing, and isolation checks pass).

---

## 3. Feature & Fix Traceability Ledger

Allowed statuses: `Planned`, `In Development`, `Testing`, `Failed Verification`, `Verified`, `Ready for Production`, `Released`.

| Item ID | Change Summary | Stream | Origin Commit / Branch | Status | Target Promotion | Verification Notes |
|---|---|---|---|---|---|---|
| `REL-01` | Core ledger, Home, Analytics charts, Logs, Settings (`v0.1.0+1` baseline) | Both | `974d92a` (`main`/`dev`) | `Verified` | `v1.0.0` | Passed unit, widget, rules, and emulator tests; archived in `releases/archive/v0.1.0+1/`. |
| `REL-02` | Startup reveal, rendering & mock performance optimizations | Testing → Production Candidate | `2350cf1` (`main`/`dev`) | `Verified` | `v1.0.0` | Benchmarked in [PERFORMANCE_OPTIMIZATION.md](../docs/audit/PERFORMANCE_OPTIMIZATION.md). |
| `REL-03` | Global crash capture, native watchdog, recovery screens, retry/reconciliation | Testing → Production Candidate | `d0d1587` (`main`/`dev`) | `Verified` | `v1.0.0` | Documented in [CRASH_RECOVERY.md](../docs/audit/CRASH_RECOVERY.md). |
| `REL-04` | Automatic `-Pdart-defines` mock/USB applicationId resolution (superseded by flavor separation) | Historical fix | `0e8e63b` (`main`/`dev`) | `Verified` | Superseded by `REL-06` | Replaced cleanly by explicit `dev` / `production` Gradle flavors. |
| `REL-05` | Built-in `demo@example.test` / `TrackX@1234` local mock login credential + sign-in hint | Testing only | `a303e0c` (`dev`) | `Verified` | N/A (Testing only) | Unit tested in `mock_workspace_test.dart`; tree-shaken out of Production. |
| `REL-06` | Two-stream release separation, default `flutter run` Testing mock flow, root `.\trackx-build.ps1` interactive Production builder, `/releases/production/` git-ignored archive, CI gate & isolation | Both | `feature/release-streams` | `Testing` | Pending `dev` PR + owner approval | Full unit (`91`+), Rules (`17`), Android AVD & coexistence checks, build-script negative/monotonic/clean tests, and AOT/DEX isolation scans. |
| `REL-07` | External Google Play compliance (approved production Firebase client options, keystore signing, Play Integrity verification, account-deletion process) | Production | External gate | `Planned` | Required before `v1.0.0` `Released` | Blocked pending owner credentials, keystore setup, and Play Console policy items. |

---

## 4. Test Verification Summary

| Suite | Result | Scope |
|---|---|---|
| `dart format --output=none --set-exit-if-changed lib test integration_test` | Passed (`0` changed across `62` Dart files) | Clean code formatting across codebase, tests, and integration suite. |
| `flutter analyze --no-pub` | `No issues found!` | Zero analyzer errors or lints. |
| `flutter test --no-pub --concurrency=2 --reporter compact` | `90/90` passed | Covers domain ledger math, analytics, onboarding, Home, Logs, Settings Testing tools, crash recovery, and stream guards. |
| `npm --prefix rules-tests run test:emulator` | `17/17` passed | Owner-only Firestore access, immutable receipts, coupled atomic writes, transfer & bootstrap bounds. |
| Android Mock Integration (`--flavor dev`) | Passed (`integration_test/mock_workspace_test.dart` on `Pixel_10`) | Offline mock auth/reset, transfers, Logs edits, Dark/Settings restoration, diagnostics, and lost-response fault recovery. |
| Android Emulator Integration (`--flavor dev`) | Passed (`integration_test/firebase_emulator_test.dart` on `Pixel_10`) | Zero-wallet bootstrap, rules denial, encrypted pending recovery replay, transfers, edits, and balance reconciliation. |
| Side-by-Side Coexistence (`vivo V2403`) | Passed | Verified `com.srishanth.trackx.testing` and `com.srishanth.trackx` installed concurrently via `adb shell pm list packages`. |
| Production AOT/DEX Isolation Check | Passed | Verified zero `mock`, `emulator`, `Diagnostics`, `Testing tools`, or `TrackX@1234` markers in Production `libapp.so` / `classes*.dex`. |

---

## 5. Known Bugs, Rollback & External Release Blockers

### Known Issues & Open Blockers
- **External Cloud Configuration**: Staging (`trackx-23`) and Production Firebase Android client options (`TRACKX_PRODUCTION_*` JSON) are kept outside the repository and required for signed cloud APKs/AABs.
- **Local Production archive recovery**: A signed APK for `0.1.1+3` and native symbols were recovered from generated output. The local copy is in `releases/recovered/v0.1.1+3/` with verified checksums. Before the next signed build on this machine, restore the approved release catalog or confirm a build-number floor above `3` so previously distributed installations can upgrade.
- **Production Keystore & App Check**: Approved release keystore (`TRACKX_SIGN_RELEASE=true`) and Play Integrity enforcement check on a physical signed device remain pending before first Production rollout (`v1.0.0`).
- **Google Play Account Deletion Policy**: Approved in-app and external cloud account-deletion workflow remains required before store distribution (see [RELEASE_READINESS.md](../docs/audit/RELEASE_READINESS.md)).

### Rollback Procedure
1. Pause Play Console / distribution rollout immediately; retain affected `metadata.json` and `SHA256SUMS.txt` entries.
2. Check Firestore v1 schema compatibility ([ARCHITECTURE.md](../docs/ARCHITECTURE.md)) before rolling back app versions (never downgrade past transfer/schema breaks without reviewing stored documents).
3. Direct users to settle pending encrypted transactions through **Check transaction status → Retry**. Once the fix is approved for both branches, use the root build script and confirm the generated Android build number is higher than the distributed build. [Production versioning](../docs/RELEASE_STREAMS.md)
