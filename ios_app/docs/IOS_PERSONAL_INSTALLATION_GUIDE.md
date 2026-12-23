# TrackX iOS Personal Distribution & Windows Sideloading Guide

This guide explains how to build, verify, and install the **Personal Distribution** build of TrackX (`com.srishanth.trackx`) on your personal iPhone from **Windows**, without a physical Mac or paid Apple Developer Program membership.

- **Firebase backend:** `trackx-23` (Production Cloud Firestore & Firebase Authentication; same account, wallets, categories, debts, and transactions as Android).
- **App Check mode:** Monitoring (enforcement disabled) on Cloud Firestore and Firebase Auth; Spark plan preserved; **no debug provider or debug tokens**.
- **Signing model:** Unsigned physical-device ARM64 release `.ipa` (`Release-personal` flavor), signed locally on Windows by your personal Free Apple ID using **Sideloadly** (recommended) or **AltStore Classic**.

---

## 1. One-Time GitHub Actions Secret Setup (Public Repo Safe)

Because `Srishanth-023/TrackX` is public and `ios_app/config/production/client-options.json` is gitignored, GitHub Actions reads your Firebase production client config from **Repository Secrets** and masks secret values during the build.

1. Open `https://github.com/Srishanth-023/TrackX/settings/secrets/actions`.
2. Add **either**:
   - **Recommended:** A single secret named `TRACKX_IOS_PRODUCTION_CLIENT_OPTIONS_JSON` whose value is the exact JSON content of your local `ios_app/config/production/client-options.json`.
   - **Or** three individual secrets:
     - `TRACKX_PRODUCTION_APP_ID`
     - `TRACKX_PRODUCTION_API_KEY`
     - `TRACKX_PRODUCTION_SENDER_ID`
3. Trigger **TrackX iOS Personal Distribution Build** (`Actions` tab -> `.github/workflows/ios-personal-build.yml` -> **Run workflow** on branch `feature/ios-platform-support`), or push to `feature/ios-platform-support`.

> Never commit `client-options.json`, `.p12`, `.p8`, `.mobileprovision`, or signed `.ipa` files.

---

## 2. Download & Verify the Unsigned `.ipa` on Windows

1. Open the completed workflow run under **Actions -> TrackX iOS Personal Distribution Build**.
2. Download the artifact named `trackx-ios-personal-ipa-v<version>-build-<build>`.
3. Extract the `.zip` archive on Windows into a clean folder (for example, `C:\Users\<You>\Downloads\TrackX-iOS\`).
4. Open PowerShell in that folder and verify the SHA-256 checksum matches `SHA256SUMS.txt`:

```powershell
Get-Content .\SHA256SUMS.txt
Get-FileHash .\TrackX-v*-personal-unsigned.ipa -Algorithm SHA256
```

Do not install the `.ipa` if the SHA-256 hash differs from `SHA256SUMS.txt`.

---

## 3. Windows Prerequisites

1. **Apple Drivers (non-Microsoft-Store version required by Sideloadly/AltStore):**
   - Install **iTunes** (direct Apple Windows installer, not Microsoft Store) or **Apple Devices** + **iCloud** as directed by your chosen sideloading tool so Windows recognizes your iPhone over USB.
2. **Trust Computer:** Connect your iPhone to Windows with a USB cable, unlock the iPhone, and tap **Trust** if prompted.
3. **Free Apple ID Constraints:**
   - Maximum **3 active sideloaded apps** signed by a free Apple ID at once.
   - Maximum **10 new App IDs per 7-day rolling window**.
   - Signatures expire after **7 days** and must be refreshed before expiry.

---

## 4. Install via Sideloadly (Recommended)

1. Download and install **Sideloadly** for Windows from `https://sideloadly.io/`.
2. Launch **Sideloadly** and connect your iPhone via USB (confirm your iPhone appears in **iDevice**).
3. Drag `TrackX-v<version>-build-<build>-personal-unsigned.ipa` into the IPA box.
4. Enter your **Apple ID** email.
5. Expand **Advanced Options**:
   - Under Signing Mode, keep **Apple ID Sideload**.
   - Enable **Use original Bundle ID** when available so the installed bundle remains `com.srishanth.trackx`. (If your Apple ID must append a suffix like `com.srishanth.trackx.<TEAMID>`, TrackX's Personal configuration explicitly validates `^com\.srishanth\.trackx(\.[A-Za-z0-9-]+)?$`.)
   - Leave **Inject dylibs** / tweak injection **disabled**.
   - Keep **Automatic App Refresh (Daemon)** enabled if you want Sideloadly to renew over Wi-Fi every few days.
6. Click **Start** and complete Apple ID / 2FA verification if prompted.
7. Wait until Sideloadly reports `Done.`.

---

## 5. Alternative: Install via AltStore Classic

1. Install **AltServer** for Windows (`https://altstore.io/`) and install **AltStore** onto your iPhone.
2. Copy the verified unsigned `.ipa` to iPhone **Files** (via iCloud Drive / USB / AirDrop / local transfer).
3. Open **AltStore** on iPhone -> **My Apps** -> `+` -> select `TrackX-v<version>-build-<build>-personal-unsigned.ipa`.
4. Note: AltStore Classic automatically appends your Free Team ID suffix (`com.srishanth.trackx.<TEAMID>`) and drops restricted capabilities (`Personal.entitlements` already contains zero restricted entitlements). TrackX Personal mode accepts the team-suffixed identifier while passing `iosBundleId: com.srishanth.trackx` to Firebase.

---

## 6. First-Time Trust & Developer Mode on iPhone

Before TrackX can open on iOS:

1. **Trust Signing Certificate:**
   - Open iPhone **Settings -> General -> VPN & Device Management**.
   - Under **Developer App**, tap your Apple ID email -> tap **Trust "<Your Apple ID>"** -> confirm **Trust**.
2. **Enable Developer Mode (iOS 16+):**
   - Open iPhone **Settings -> Privacy & Security -> Developer Mode**.
   - Toggle **Developer Mode** ON, restart the iPhone when prompted, unlock, and confirm enabling Developer Mode.

---

## 7. Sign-In & Physical Device Verification Checklist

Open **TrackX** on your iPhone and verify:

- [ ] App launches cleanly to TrackX sign-in screen (no crash or "Invalid iOS Firebase configuration").
- [ ] Sign in using your existing `trackx-23` production email/password account (or existing session).
- [ ] Cash balance, all Digital wallets, custom categories, recurring SIP/custom reminders, debts/repayments, Analytics, and Logs match your Android app in real time.
- [ ] Perform a test transaction / edit / undo and confirm Android reflects the update cleanly.
- [ ] **Face ID & PIN lock:** Enable PIN + Face ID in **Settings -> App security** and verify lock/unlock + switcher privacy cover (`Hide app preview`).
- [ ] **Local Notifications:** Schedule a reminder in **Settings** and confirm notification delivery.
- [ ] **Encrypted Backup (`.txbk`) & Exports:** Export `.txbk` via Files picker, import/verify passphrase protection, and test CSV/JSON export.
- [ ] Confirm **Settings -> App updates** safely reports that App Store listing checks are unconfigured for personal builds instead of failing with an error.

---

## 8. 7-Day Renewal & Updating Without Data Loss

- **Preserve Keychain & Settings:** Always re-sign/update using the **exact same Apple ID** and **same final Bundle Identifier** without uninstalling TrackX first. Uninstalling deletes app sandbox & Keychain entries (local PIN/preferences), though all cloud financial data stays safely stored in Firebase `trackx-23`.
- **Automatic Renewal:** Keep Sideloadly's Wi-Fi daemon running on Windows (same Wi-Fi network as iPhone), or keep AltServer running on Windows for AltStore background refresh every ~6 days.
- **Manual Renewal / Newer Version:** Download a newer unsigned IPA from GitHub Actions, verify `SHA256SUMS.txt`, and drag into Sideloadly over the existing installation.

---

## 9. Troubleshooting Matrix

| Symptom | Likely Cause | Fix |
|---|---|---|
| *"Untrusted Developer"* on launch | Certificate not trusted yet | `Settings -> General -> VPN & Device Management -> Trust` |
| *"Developer Mode Required"* on launch | Developer Mode disabled on iOS 16+ | `Settings -> Privacy & Security -> Developer Mode -> On` & reboot |
| *"Maximum number of apps for free profiles (3)"* | 3 sideloaded apps already active | Uninstall an unused sideloaded app on iPhone and retry |
| *"App ID limit reached"* | >10 App IDs registered in 7 days | Wait until oldest App ID expires from the 7-day rolling window |
| Sideloadly Anisette / iTunes error | Microsoft Store iTunes installed or outdated | Install standalone Apple iTunes + iCloud installers for Windows |
| TrackX shows startup config failure | Personal bundle check or Firebase JSON mismatch | Confirm build came from `ios-personal-build.yml` / `Release-personal` with valid `trackx-23` options |
| Face ID doesn't trigger after reinstall | Uninstalled prior app or Team ID changed | Enable PIN & Face ID again in **Settings -> App security** |
| App crashes immediately after 7 days | Free provisioning profile expired | Connect to Sideloadly/AltServer with the **same Apple ID** and re-sign (do not uninstall first) |
