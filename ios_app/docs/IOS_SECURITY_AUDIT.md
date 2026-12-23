# Security review

The production build requires the approved bundle, project and environment. Debug mock storage is restricted to Testing debug builds. Sensitive pending data and PIN verifiers use device-only Keychain protection. Native biometrics bind to enrollment state. App switcher privacy uses a cover on inactive scenes. Encrypted backups use AES-GCM and PBKDF2 matching the Android TXBK format; document exports use the system picker. Firestore rules and billing are shared and unchanged. No credentials or signing keys are committed.

## Firebase App Check & Personal Distribution Findings

- **App Attest (`com.apple.developer.devicecheck.appattest-environment`):** Officially requires paid Apple Developer Program provisioning; rejected by free Apple Personal Team provisioning and stripped by Sideloadly/AltStore. Retained exclusively in `ios/Runner/Production.entitlements` for future App Store builds.
- **DeviceCheck Fallback:** Requires uploading an Apple Developer `.p8` key to Firebase Console (paid Apple Developer Portal required).
- **Personal Build Attestation Boundary (`trackx-23`):** `trackx-23` runs Cloud Firestore and Firebase Auth App Check in **Monitoring** mode (enforcement disabled). Personal builds (`Release-personal`) continue using `AppleAppAttestWithDeviceCheckFallbackProvider` (zero `AppleDebugProvider` or embedded debug tokens). If native activation throws `PlatformException`, `FirebaseException`, or `TimeoutException` due to missing personal signing capabilities, `ios_firebase.dart` records `IosAppCheckStatus.unavailableUnderPersonalSigning` and a sanitized breadcrumb instead of faking success. All user authentication and Firestore Security Rules remain enforced server-side.

## Apple Capability & Entitlement Compatibility Matrix

| Capability / API | Paid ADP (`production`) | Free Personal Signing (`personal`) | Notes |
|---|---|---|---|
| Keychain (`LocalKeychain`) | Supported | Supported | Device-only protection (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`); tied to Team ID + Bundle ID |
| Face ID / Touch ID (`LAContext`) | Supported | Supported | `NSFaceIDUsageDescription` in `Info.plist`; works without paid entitlements |
| Local Notifications (`UNUserNotificationCenter`) | Supported | Supported | Standard OS permission; no paid entitlement needed |
| Document Picker / Files (`UIDocumentPickerViewController`) | Supported | Supported | System picker `.txbk`, CSV, JSON import/export works in sandbox |
| App Sandboxing | Supported | Supported | Standard container; 7-day re-sign with same Apple ID + Bundle ID preserves local state |
| Firebase Auth & Cloud Firestore | Supported | Supported | Targets `trackx-23`; server-side Auth & Firestore Security Rules fully active |
| App Attest / DeviceCheck | Supported | **Unsupported** | Restricted by Apple to paid ADP; omitted from `Personal.entitlements` |
| Remote Push Notifications (`aps-environment`) | Optional (Paid) | **Unsupported** | Not used by TrackX |

