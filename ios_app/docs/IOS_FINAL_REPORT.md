# iOS implementation report

Feature branch: `feature/ios-platform-support`. The isolated iPhone host (`ios_app/`), native Swift platform channels, shared financial/Firestore engine, and free Apple Personal Distribution packaging pipeline (`Release-personal`, `Personal.entitlements`, `trackx-build-ios-personal.sh`, and `.github/workflows/ios-personal-build.yml`) are implemented.

- **Official App Store pipeline:** Preserved in `Release-production`, `ios/Runner/Production.entitlements` (with `App Attest`), and `ios_app/scripts/trackx-build-ios.sh`.
- **Personal Distribution pipeline:** Targets `trackx-23` under existing App Check Monitoring mode without `AppleDebugProvider` or debug tokens, generates an unsigned ARM64 release `.ipa` on GitHub Actions `macos-15`, and supports Windows sideloading via Sideloadly or AltStore Classic (`IOS_PERSONAL_INSTALLATION_GUIDE.md`).

See `IOS_IMPLEMENTATION_PROGRESS.md` for verification results and `IOS_KNOWN_LIMITATIONS.md` for remaining manual secrets/physical iPhone acceptance steps.

