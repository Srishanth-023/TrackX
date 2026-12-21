# TrackX: Google Play submission pack

Prepared 2026-12-16 from the repository state at `12039c9` (`0.1.0+1`). Everything here is derived from the code and docs in this repo. Items marked **OWNER** need a decision or value that only the developer or publisher can supply. Nothing in this pack has been submitted.

## 1. Status

| Area | Status | Note |
|---|---|---|
| Target API 36, minSdk 24 | Ready | Verified in merged manifest of a production build. |
| AAB, arm64-v8a only, R8, obfuscation | Ready | Builder: `scripts/trackx-build.ps1 -Distribution play` (or `both`). |
| 16 KB page alignment | Ready | Checked by the builder. |
| Off-Play self-update disabled | Ready | `TRACKX_DISTRIBUTION=play` gates the GitHub APK updater. **Never ship the `github` build to Play.** |
| Backups disabled | Ready | `allowBackup=false`, extraction rules exclude everything. |
| Tests | Ready | 173 Flutter tests passed and analyze reported 0 errors and 0 warnings (baseline). After the tip change, Settings and app tests pass in both normal and `TRACKX_DISTRIBUTION=play` modes. |
| UPI tip in Play build | Done | Hidden when `kTrackXPlayDistribution` is true. See section 5. |
| In-app account deletion | Ready | Settings, Security and privacy, Delete account. |
| Web deletion + privacy URLs | **Hosting open** | Pages updated (publisher, 18+, tip note) but still need a public HTTPS URL, e.g. GitHub Pages on `docs/`. Requires pushing the repo. |
| Release signing / upload key | Created | Upload key at `~/TrackX Signing/trackx-production.p12` (alias `trackx-upload`, regenerated 2026-12-21, valid to 2056, SHA-1 `8A:35:8E:AB:F6:FD:D6:85:C6:CF:36:94:C1:22:F9:80:09:F1:57:76`; password kept by the owner, mode 600). Back it up offline. Upload-cert SHA-256: `EC:6D:02:DE:9C:14:9D:C1:51:D8:76:75:9A:7A:85:15:7D:5B:E5:71:E3:A8:A1:8A:53:6C:D8:E0:7A:46:03:F4`. Enrol in Play App Signing when creating the app. |
| Production Firebase project | **OWNER** | `trackx-23`: client options JSON, SHA-1/SHA-256 of the Play app-signing and upload certs registered, Play Integrity enabled. `.firebaserc` default is `demo-trackx`. |
| Publisher identity | Done | In-app Terms and About say "MECXN UTILITIES" (developer and publisher). Use the same name as the Play developer name; update the MECXN site pages to match. |
| Play developer account type | **OWNER** | Personal accounts created after Nov 2023 need a closed test (at least 12 testers, 14 days) before production access. Organisation accounts need a D-U-N-S number. |
| Real-device signed test | Open | Release gate in `docs/audit/RELEASE_READINESS.md`: signed build on a physical device, Play Integrity attestation, upgrade-over-previous test. |
| Android Gradle toolchain here | Note | This machine has Flutter 3.47.5, JDK 17 and Gradle 9.1.0 wrapper. The repo pins Flutter 3.47.8 and JDK 21. A scratch build only worked with `--android-skip-build-dependency-validation`. Build the release on the pinned toolchain. |

## 2. Store listing

**App name** (max 30): `TrackX: Expense Tracker`

**Short description** (max 80):
```
Private INR expense tracker with wallets, debts, reminders and app lock.
```

**Full description** (max 4000):
```
TrackX is a simple, private expense tracker for people who like to enter their own money movements. Everything is manual: no SMS reading, no bank login, no ads.

TRACK YOUR MONEY IN INR
• Record credits and debits with notes and dates.
• Keep separate Cash and Digital wallets and move money between them with transfers.
• Edit entries, or reverse a mistake: every change stays visible in your Logs.

SEE WHERE IT GOES
• Reports and charts by period and wallet.
• Income, spending and transfers are kept separate so your totals stay honest.

DEBTS AND REMINDERS
• Note money you lent and record repayments.
• Set custom and SIP reminders. Notifications are optional and you control them.

PRIVATE BY DESIGN
• Optional app lock with a PIN and fingerprint or face unlock.
• No advertising networks and no behavioural tracking.
• TrackX never reads your SMS, contacts, location, camera or microphone.
• Your data is tied to your account and protected by strict server rules.

YOUR DATA, YOUR CALL
• Export CSV or JSON, or make an encrypted backup you can restore later.
• Delete your account and cloud data any time inside the app.

TrackX records what you enter. It does not move money, connect to your bank or give financial advice.

TrackX is free. A voluntary support option in Settings lets you tip the developer; it unlocks nothing.
```

**Category:** Finance. **Tags:** Expense tracker, Budgeting, Personal finance, Wallet.
**Contact email (public):** **OWNER** (privacy policy currently lists the developer's Gmail).
**Website:** `https://www.mecxn.in/utilities/trackx` (MECXN site; pages live in the `mecxn` site repo, `src/app/trackx/`, not in this repo).
**Privacy policy URL:** `https://www.mecxn.in/utilities/trackx/privacy` (also: terms `/utilities/trackx/terms`, disclaimer `/utilities/trackx/disclaimer`, support `/utilities/trackx/support`). All verified live (HTTP 200) on 2026-12-21.

### Graphics

| Asset | Source | Play requirement | Status |
|---|---|---|---|
| App icon | `docs/play/graphics/icon-512.png` | 512 x 512 PNG, 32-bit, max 1 MB | Done (168 KB) |
| Feature graphic | `docs/play/graphics/feature-graphic-1024x500.png` | 1024 x 500 PNG/JPG | Done |
| Phone screenshots | `docs/play/screenshots/` | 2 to 8, long side at most 2x the short side, 320 to 3840 px | Done: 6 PNGs at 1080x2160 (sign-in, home, analytics, logs, settings, transfer). Sign-in is from the production build; the rest are from the Testing build with mock demo data and the "Mock workspace" strip hidden locally. No real emails or balances. |

### Release notes (first release, max 500)
```
First release of TrackX.
• Cash and Digital wallets, credits, debits and transfers in INR.
• Reports and charts, debts and repayments, custom and SIP reminders.
• App lock, CSV/JSON export and encrypted backups, in-app account deletion.
```

## 3. App content declarations

| Declaration | Answer |
|---|---|
| App access | Login required. Provide a reviewer account: a dedicated Firebase test user with sample data. **OWNER** to create. Do not use the `demo@example.test` mock credentials; they only work in the Testing build. |
| Ads | No ads. |
| Target audience | 18 and over. The privacy policy currently says "not intended for children under 13"; align it to 18+ (or at least 13+) consistently. |
| Content rating (IARC) | Utility/finance. No user-generated content, violence, gambling, or sharing of location. Expected: Everyone. |
| Financial features | Personal finance management/record-keeping only. No loans, credit, banking, trading, crypto or payments. State that "Lend money" is a personal note-keeping feature, not loan origination. |
| Government app / News / Health / COVID | No. |
| Data deletion | In-app path plus the web URL `https://www.mecxn.in/utilities/trackx/delete-account`. |
| Advertising ID | Not used. Declare "No". |
| Permissions declarations | `POST_NOTIFICATIONS` (opt-in reminders), `RECEIVE_BOOT_COMPLETED` (re-arm reminders after reboot/time change), `USE_BIOMETRIC` (optional app lock), `INTERNET` / `ACCESS_NETWORK_STATE` (Firebase). No exact-alarm, SMS, contacts, location, media or overlay permissions; reminders use inexact `setAndAllowWhileIdle`. No Play form needed for these. |
| Foreground service, `REQUEST_INSTALL_PACKAGES` | Not used. |

## 4. Data safety form (draft, verify before submitting)

| Data type | Collected | Shared | Purpose | Required | Notes |
|---|---|---|---|---|---|
| Email address | Yes | No | Account management | Yes | Firebase Authentication |
| Name (username, nickname) | Yes | No | App functionality, account management | Yes | Profile in Firestore |
| User IDs (Firebase UID) | Yes | No | App functionality, account management | Yes | Ownership boundary for all data |
| Other financial info (wallets, balances, transactions, debts) | Yes | No | App functionality | Yes | Firestore, user-entered |
| Device or other IDs | **Verify** | No | Fraud prevention, security | Yes | Firebase App Check with Play Integrity attests the app and device. Declare unless confirmed otherwise. |
| App activity, diagnostics, crash logs | No | n/a | n/a | n/a | Diagnostics stay in memory and are copied only by the user. No crash SDK. |
| Location, contacts, SMS, photos, files, audio | No | n/a | n/a | n/a | |

- Data is encrypted in transit (TLS): **Yes**.
- Users can request deletion: **Yes** (in-app and web URL).
- Firebase acts as a service provider/processor, so it is not "sharing" under Play's definition.
- Independent security review badge: not claimed.

## 5. Support-tip (UPI)

Settings has a "Support" section that opens a `upi://pay` intent to the developer's UPI ID. Nothing is unlocked by paying. This is outside Play Billing.

| Option | Pros | Risk |
|---|---|---|
| Keep in Play build, as is | Matches the plan to accept tips | Play's Payments policy is strict about external payment links; a tip that unlocks nothing is usually tolerated but not guaranteed. A review rejection or later enforcement is possible. |
| Keep, but reword | Lower risk | State clearly "voluntary, no features unlocked", no pricing language, no urgency. |
| Hide in Play build (`kTrackXPlayDistribution`), keep in GitHub build | Lowest policy risk | Tips only from the GitHub/sideload build. |

Implemented: option 3. The section is hidden in Play builds (`settings_page.dart`) and unchanged in the GitHub build. The privacy policy mentions the option for builds that include it. To re-enable on Play later, remove the `kTrackXPlayDistribution` guard and update the Data safety and Payments answers.

## 6. Policy pages

Done: publisher line, 18+ statement, tip note. Remaining:

- Contact email is now the MECXN support address (`kTrackXSupportEmail` and the site pages). Confirm it is the address to show publicly on Play.
- Remove "owner review placeholders" in the in-app Legal pages (`lib/features/settings/legal_support_pages.dart`) once final.

## 7. Build and upload steps

1. Install the pinned toolchain (Flutter 3.47.8 / Dart 3.13.7, JDK 21, Android SDK 36, NDK 28.2.13676358).
2. Use the upload keystore from section 1 (set `TRACKX_KEYSTORE_FILE`, `TRACKX_KEY_ALIAS` and the two passwords, or let the builder find `~/TrackX Signing/trackx-production.p12`). Enrol in Play App Signing.
3. In the production Firebase project, register the package `com.srishanth.trackx` with the SHA-256 of the upload key **and** the Play app-signing key (from Play Console, App integrity). Enable Play Integrity and review App Check metrics before enforcing.
4. Put the production client options JSON in an ignored location (`android/production-client-options.json`).
5. Build on Linux: `TRACKX_KEYSTORE_FILE=... TRACKX_KEYSTORE_PASSWORD=... TRACKX_KEY_ALIAS=... TRACKX_KEY_PASSWORD=... scripts/build-play-aab.sh <version> <build>` (reads the client options from step 4, enforces the build-number floor, signs, pins the certificate with `TRACKX_EXPECTED_CERT_SHA256`, scans for testing markers, and writes `build/play-release/v<ver>+<build>/` with the AAB, checksum, R8 mapping and Dart symbols). On Windows use `./scripts/trackx-build.ps1 -Distribution play`. Enter the passwords in your own terminal; never paste them in chat or commit them.
6. Upload `app-production-release.aab` to an internal testing track first. Upload the `--split-debug-info` symbols and the R8 mapping file for crash deobfuscation.
7. Smoke test on a physical device from the Play internal link: sign-up, wallets, credit/debit/transfer, reminders, app lock, export/restore, account deletion, upgrade over a previous version.
8. Complete the declarations (sections 3 and 4), then closed test if required, then production.

## 8. Versioning

Current: `0.1.0+1`. Every Play upload needs a higher `versionCode`. The builder derives it from the build number you enter.
