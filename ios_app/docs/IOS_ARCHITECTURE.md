# iOS architecture

The iPhone host lives in `ios_app` and depends on the root TrackX package. Authentication, Firestore repositories, transaction validation, analytics, UI and financial calculations use the shared implementation. Native Swift services implement the existing platform channels for Keychain, local notifications, file selection, encryption, appearance, mock storage and package metadata. The iOS store update widget is injected through the shared Settings screen. Production uses `com.srishanth.trackx`; Testing uses `com.srishanth.trackx.testing`. iOS 15 is the minimum supported version.

## Isolated Distribution Modes

TrackX separates official App Store builds from free personal sideloading (`TRACKX_IOS_DISTRIBUTION`):

- **Official App Store (`official`, default):** Uses Xcode scheme `production` (`Release-production`) with `ios/Runner/Production.entitlements` (retaining `com.apple.developer.devicecheck.appattest-environment = production`), requires exact installed bundle `com.srishanth.trackx`, and activates Firebase App Check fail-closed (`AppleAppAttestWithDeviceCheckFallbackProvider`).
- **Personal Distribution (`personal`):** Uses Xcode scheme `personal` (`Release-personal`) with `ios/Runner/Personal.entitlements` (empty `<dict/>`, zero restricted capabilities), targets production Firebase project `trackx-23`, accepts `com.srishanth.trackx` or a Free-Team suffix (`^com\.srishanth\.trackx(\.[A-Za-z0-9-]+)?$`, excluding `.testing`), and allows startup when Apple attestation throws/times out under `trackx-23` App Check **Monitoring** mode without introducing debug providers or fake tokens.

`ios_app/scripts/validate-stream.sh` strictly blocks `personal` flags from building under `Release-production` or `testing`.

