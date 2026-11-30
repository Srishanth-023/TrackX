# TrackX — Testing & Production Release Stream Management

## 1. Overview
TrackX maintains one shared Flutter/Dart and Android codebase serving two strictly separated release streams:

- **Testing Stream (`com.srishanth.trackx.testing`, label `TrackX Testing`)**: continuous development, interactive offline mock testing (`demo@example.test`), local Firebase Emulators, isolated Firebase staging when a separate project is configured, development diagnostics, synthetic data tools, and fault injection.
- **Production Stream (`com.srishanth.trackx`, label `TrackX`)**: verified personal financial releases connecting solely to the approved production Firebase project with App Check (Play Integrity) and all testing tools removed at compile and native build time.

Both applications install side-by-side on the same Android device without overwriting each other and display distinct launcher icons (**TrackX Testing** includes an amber `TEST` badge; **TrackX** keeps the clean official monogram).

## 2. Git Branching & Promotion Strategy

| Branch | Role | Direct Commits |
|---|---|---|
| `main` | Stable production-ready baseline & release tags | **Prohibited** (promote from `dev` only after owner signoff, or urgent hotfixes via PR) |
| `dev` | Active Testing stream integration & QA | Via PR / reviewed work branches |
| `feature/<name>` / `fix/<name>` | Feature & bug-fix work off `dev` | Active work |
| `hotfix/<issue>` | Critical production fix off `main` | Cherry-picked / merged into **both** `main` (with approval) and `dev` |
| `release/<version>` | Stabilization branch prior to Production tag | QA fixes only, merged back to `dev` and promoted to `main` |

Historical phase branches (`phase/01`–`phase/07`) and pre-stream archive artifacts (`releases/archive/v0.1.0+1/`) remain preserved without history rewrites.

## 3. Build Flavors & Compile-Time Isolation

### Android Gradle Product Flavors ([android/app/build.gradle.kts](../android/app/build.gradle.kts))
- `pubspec.yaml` sets `flutter.default-flavor: dev` so plain `flutter run` resolves the `dev` flavor (`TrackX Testing`) automatically alongside `AppEnvironment.defaultDebugEnvironment = 'mock'` in [lib/main.dart](../lib/main.dart).
- `flavorDimensions += "stream"`
  - `dev` flavor (Testing stream): `applicationIdSuffix = ".testing"` -> `com.srishanth.trackx.testing`, label `TrackX Testing`, badged resources from `android/app/src/dev/res/`.
  - `production` flavor (Production stream): base `applicationId = "com.srishanth.trackx"`, label `TrackX`, official resources from `android/app/src/main/res/`.
- Gradle task guards fail immediately if:
  - A `dev` build selects `TRACKX_ENV=production` or `TRACKX_STREAM=production`.
  - A `production` build selects `debug`/`profile` buildType, `TRACKX_STREAM=testing`, `TRACKX_EMULATOR_USB=true`, or any non-`production` `TRACKX_ENV`.
- Native source isolation:
  - `src/devDebug/kotlin/.../MockWorkspaceStorage.kt` compiles ONLY into `devDebug` and registers `trackx/mock-workspace` strictly for `com.srishanth.trackx.testing`.
  - `src/production/kotlin/.../DevelopmentWorkspace.kt` (no-op stub) compiles into `production*`, `devProfile`, and `devRelease`.

### Dart Compile-Time Pruning ([lib/app/app_environment.dart](../lib/app/app_environment.dart))
- `kTrackXTestingStream` evaluates to compile-time `false` whenever `TRACKX_ENV=production` or `TRACKX_STREAM=production` (and `!kDebugMode`).
- Production AOT trees completely exclude `MockWorkspace`, `MockWorkspace._seed`, `MockFaultController`, **Settings → Diagnostics**, **Settings → Testing tools** (`Generate sample data`, `Reset mock database`), and **Mock fault injection**.

## 4. Environment & Database Isolation

| Stream | Environment | Backend / Auth | App Check | Writes Allowed | Local Storage Scope |
|---|---|---|---|---|---|
| **Testing** | `mock` (`debug`) | On-device `MockWorkspace` (`demo@example.test` / `TrackX@1234`, or `@example.test`) | N/A | Local atomic JSON only | `com.srishanth.trackx.testing` `noBackupFilesDir/trackx-local-mock-v1.json` |
| **Testing** | `emulator` (`debug`) | Local Auth `:9099` + Firestore `:8180` (`demo-trackx`) | Disabled | Emulator only | Scoped `(demo-trackx, uid)` |
| **Testing** | `staging` (`release`/`profile`) | Separately approved staging Firebase project | Play Integrity | Staging only | Scoped `(stagingProjectId, uid)` |
| **Production** | `production` (`release`) | `trackx-23` (Spark, Mumbai) | Play Integrity | Production only | Scoped `(prodProjectId, uid)` |

The [cloud database reset script](../scripts/flush_database.py) blocks full-database resets on `trackx-23` and any project set in `TRACKX_PRODUCTION_PROJECT_ID`, requiring a separate `TRACKX_STAGING_PROJECT_ID` with interactive confirmation (single-user deletion on production requires explicit `--user-email`/`--uid`, `--allow-production-user`, matching credentials, and a `DELETE USER` confirmation phrase). The Testing cloud build also rejects `trackx-23`.

## 5. Versioning & Archive Policy

- Independent versioning:
  - [releases/testing/version.json](../releases/testing/version.json): Semantic Pre-Release (`0.2.0-alpha.1` + monotonically increasing Android `buildNumber` starting at `2`).
  - **Production Stream (`.\scripts\trackx-build.ps1`)**: Prompts for `MAJOR.MINOR.PATCH` version (`0.1.0` default) and computes the next monotonic Android `buildNumber` from the [verified historical floor](../releases/production-build-floor.json), local archive entries under `/releases/production/`, and Git `v*` release tags. The floor records the observed signed `0.1.1+3` APK and its SHA-256 without changing either stream’s current version. Passes `--build-name` and `--build-number` directly to Flutter without mutating `pubspec.yaml` or Testing versions.
- **No-Overwrite Rule & Local Production Archive**: Production builds are archived locally under `/releases/production/v<ver>/build-<num>/` (`TrackX-v<ver>.apk`, `metadata.json`, `RELEASE_NOTES.md`, `SHA256SUMS.txt`, and, for new builds, `trackx-update.json`) with `releases/production/latest.json` updated only after SHA-256 and isolation checks pass. `/releases/production/` is ignored by Git in `.gitignore` so artifacts survive `flutter clean` and never pollute commits. Previous builds in `releases/archive/v0.1.0+1/` remain untouched.

## 6. Development & Build Commands

```powershell
# Default Flutter development flow (launches TrackX Testing in interactive mock mode)
flutter run

# Explicit Testing Flutter run overrides (dev flavor via pubspec.yaml default-flavor)
flutter run --dart-define=TRACKX_ENV=emulator
flutter run --dart-define=TRACKX_ENV=emulator --dart-define=TRACKX_EMULATOR_USB=true

# Testing Stream APK archival (TrackX Testing - com.srishanth.trackx.testing)
.\scripts\trackx-build.ps1 -Environment mock
.\scripts\trackx-build.ps1 -Environment emulator
.\scripts\trackx-build.ps1 -Environment emulator -Usb
.\scripts\trackx-build.ps1 -Environment staging -Unsigned
.\scripts\trackx-build.ps1 -Environment staging -ClientOptions 'path\to\staging-options.json'

# Production Stream Release Builder (TrackX - com.srishanth.trackx)
.\scripts\trackx-build.ps1                         # Interactive version/build confirmation + signed archive
.\scripts\trackx-build.ps1 -UnsignedVerification   # Isolation check only (never writes latest.json)
.\scripts\trackx-build.ps1 -Verify                 # Verify legacy, Testing, and Production archives
```

## 7. Testing-to-Production Promotion Workflow

```text
dev / feature branch
  -> Testing build (mock / emulator / staging)
  -> Functional + Rules + Performance + Crash Recovery verification
  -> PR & owner review into dev -> Testing RC (e.g. vX.Y.Z-rc.N)
  -> Release Gate workflow (.github/workflows/production-release.yml)
  -> Explicit owner approval -> Merge dev into main -> Production build & signoff
```

Every production promotion updates [releases/RELEASE_TRACKER.md](../releases/RELEASE_TRACKER.md) and records build provenance in `releases/production/v<ver>/build-<num>/RELEASE_NOTES.md` and `metadata.json`.

## 8. Production Hotfix Workflow

1. Create `hotfix/<issue>` from `main`.
2. Fix the defect, run unit, Rules, and isolation checks, then run `.\scripts\trackx-build.ps1 -Environment mock` and `.\scripts\trackx-build.ps1 -UnsignedVerification`.
3. Obtain explicit owner approval, promote to `main`, build the signed Production release with a new `MAJOR.MINOR.PATCH` version and monotonically incremented build number via `.\scripts\trackx-build.ps1`, then **immediately cherry-pick or merge `main` back into `dev`** so Testing and Production never diverge.
