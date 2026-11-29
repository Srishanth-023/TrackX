# TrackX v0.1.0+1

The original local candidate covers onboarding, wallets and the ledger, analytics, editable logs, and device-only data clearing. The archive preserves the original universal debug, x86_64 emulator, and unsigned ARM64 staging APKs.

The original unsigned staging APK passed the Android manifest check and contains emulator markers in its compiled Dart code. Keep it as a historical artifact. Rebuilt APKs share this version and have their own SHA-256 entries. See [metadata](../../../releases/archive/v0.1.0+1/metadata.json) and the [latest build manifest](../../../releases/latest/manifest.json).

Distribution requires the gates in the [Android release runbook](../../RELEASE.md).

## Startup, interactive mock, and wallet transfers

- Startup draws two money tracks that converge into the supplied TrackX mark. The branded sequence is followed by the resolved route or the existing initialization progress view. Reduced motion skips the animation.
- **TrackX Mock** adds offline authentication, sessions, accounts, wallet operations, editable Logs, and Analytics in a separate Android package. Register with any disposable `@example.test` address. The reserved `sample@example.test` address opts into a small synthetic ledger.
- **Transfer** moves recorded money between Cash and Digital in one atomic ledger operation. Both wallets and the receipt update together. Transfers remain separate from income, expenditure, net external flow, and the spending split.
- Transfer-aware clients continue to read all existing records. Upgrade clients before enabling transfer writes in production, because earlier versions cannot decode a transfer record.

See the [Android testing guide](../../development/functional-android-testing.md), [ledger and environment architecture](../../ARCHITECTURE.md), and [latest build manifest](../../../releases/latest/manifest.json).
