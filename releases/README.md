# TrackX Android Release & Build Archive

Use PowerShell 5.1+ on Windows or PowerShell 7 in CI (`pwsh`), with the pinned Flutter/Java versions in [README.md](../README.md) and Android SDK Build Tools (`aapt`, `apksigner`). Set `ANDROID_HOME` / `ANDROID_SDK_ROOT` or pass `-AndroidSdk`.

## Directory Layout

- `testing/` — Active **Testing Stream** (`com.srishanth.trackx.testing`, **TrackX Testing**, amber `TEST` badge):
  - `version.json` — Independent Testing SemVer & monotonic `buildNumber` (`0.2.0-alpha.1+2`).
  - `archive/v<ver>+<build>/` — Immutable builds grouped under `mock/`, `emulator/`, and `staging/` alongside `metadata.json`, `RELEASE_NOTES.md`, and `SHA256SUMS.txt`.
  - `latest/manifest.json` — Pointers to the newest verified Testing APKs per environment.
  - `CHANGELOG.md` — Testing stream release history.
- `production/` — **Git-ignored** local **Production Stream** archive (`com.srishanth.trackx`, **TrackX**, ignored via `/releases/production/` in `.gitignore`):
  - `v<ver>/build-<num>/` — Immutable verified signed release folder holding `TrackX-v<ver>.apk`, `metadata.json`, `RELEASE_NOTES.md`, and `SHA256SUMS.txt`. New signed builds also include `trackx-update.json` for [GitHub updates](../docs/UPDATE_SYSTEM.md).
  - `latest.json` — Pointer to the newest verified signed Production build (updated only after SHA-256 and artifact verification succeed).
- `archive/v0.1.0+1/` & `latest/manifest.json` — **Pre-stream candidates** with immutable files and a historical catalog.
- `recovered/` — Git-ignored copies of build evidence preserved from generated output. Each recovery folder has independent checksums and observed build metadata. The managed stream catalogs record release provenance and approval separately.
- `RELEASE_TRACKER.md` — Cross-stream release tracker, feature/bug promotion ledger, and release blockers.

## Managed Commands

```powershell
# Interactive Production Release Builder (TrackX - com.srishanth.trackx)
.\scripts\trackx-build.ps1                         # Interactive SemVer prompt, signing + Firebase checks, archive to releases/production/
.\scripts\trackx-build.ps1 -UnsignedVerification   # Isolation check only (never updates latest.json)
.\scripts\trackx-build.ps1 -Verify                 # Verify legacy, Testing, and Production archives

# Build Testing APKs (TrackX Testing - com.srishanth.trackx.testing)
.\scripts\trackx-build.ps1 -Environment mock
.\scripts\trackx-build.ps1 -Environment emulator
.\scripts\trackx-build.ps1 -Environment emulator -Usb
.\scripts\trackx-build.ps1 -Environment staging -Unsigned
```

The build script checks flavor isolation, manifest flags, and signing and debug state. It scans release `libapp.so` and `classes*.dex` binaries for mock or emulator markers. Content-addressed filenames (`trackx-<stream>-v<ver>+<build>-<config>-<sha12>.apk`) prevent overwriting historical binaries, and failed builds never modify `latest/manifest.json`. See [docs/RELEASE_STREAMS.md](../docs/RELEASE_STREAMS.md) for the complete branching, versioning, and promotion workflow.
