# TrackX QA test report

## Prompt 4 final regression

Windows PowerShell 5.1, Flutter 3.47.8, Dart 3.13.7, Android SDK/Build Tools 36, JDK 21, Node 24.18.0 and a Pixel_10 x86_64 AVD on API 37. All financial test data was synthetic and the Firebase test target was loopback `demo-trackx`.

| Check | Status | Evidence |
| --- | --- | --- |
| Formatter and static analysis | Passed | `dart format --output=none --set-exit-if-changed lib test integration_test` (45 files, 0 changed) and `flutter analyze --no-pub` (0 issues). |
| Flutter regression | Passed | `flutter test --no-pub --concurrency=2 --reporter compact` · 56 passed. |
| Firestore Rules | Passed | `firebase emulators:exec --only auth,firestore --project demo-trackx` and `npm --prefix rules-tests test` · 14 passed. |
| Android integration | Passed | `flutter test --no-pub --no-uninstall integration_test/firebase_emulator_test.dart -d emulator-5568 --dart-define=TRACKX_ENV=emulator --dart-define=TRACKX_AUDIT_KEEP_RECOVERY=true --dart-define=TRACKX_AUDIT_SCREENSHOTS=true`. Uses a separate disposable test app ID (`com.srishanth.trackx.finalpass`). |
| Empty, filtered, loaded, slow/failure states | Passed | Confirmed zero wallet, Ledger/Analytics empty screens, Logs search without matches, injected startup failure, and confirmed-balance retry. Delayed fixture reads were tested as widget states. |
| No accidental or duplicate finance write | Passed | Home blocked blank submission. Existing and expanded tests checked exact paise, insufficient funds, atomic receipts, replay, stale edits, wallet reconciliation, ordering, bounded paging and India time windows. |
| Device settings | Passed | Profile name updates, actual email, appearance, version channel, password reset, sign-out and clear actions. The widget test checks the license entry. |
| Offline and process restart | Passed | Real emulator network toggle, server-confirmed reconciliation and pending idempotency. Force-stopped `com.srishanth.trackx.finalpass` with 1 encrypted pending record, reinstalled debug APK, relaunched, tapped `Check transaction status` and `Retry`; Digital settled at 350 paise (₹3.50), Cash ₹117.00 + Digital ₹3.50 reconciled to Total ₹120.50, and pending files dropped to 0. |
| Signed staging, physical live expiry and hosted CI | Blocked | Local emulator testing cannot stand in for external release gates. See the [release decision](RELEASE_READINESS.md). |

The [product audit](UI_UX_AUDIT.md) records the remedied defects. The [accessibility report](ACCESSIBILITY_REPORT.md) records the width and text scale matrix. Historical results below remain for comparison.

## Environment and historical comparison

Windows PowerShell 5.1, pinned Flutter 3.47.8 and Dart 3.13.7, Node 24.18.0, Java 21, Android SDK 36 build tools, and a disposable Pixel_10 x86_64 AVD on Android API 37. Firebase emulators use the isolated `demo-trackx` project and local Auth/Firestore endpoints. Test accounts, notes, and balances are synthetic. No production Firebase was accessed.

| Command or check | Historical result | Audit evidence |
| --- | --- | --- |
| `flutter pub get --enforce-lockfile` | Pass | Pass. No lockfile change. |
| `dart format --output=none --set-exit-if-changed .` | Pass | **40 files checked, 0 changes.** |
| `flutter analyze --no-pub` | Pass | **No issues.** A misplaced named argument was caught and corrected before the final run. |
| `flutter test --no-pub --reporter=expanded` | 17 passed | **21 passed.** New tests cover exact request recovery after replacing the repository, fail-closed storage, simultaneous taps, failed Home balance reads, and the 5,000-entry analytics boundary. |
| `npm --prefix rules-tests run test:emulator` | 12 passed | **13 passed.** Validated immutable receipts and cross-account isolation. The contention test now uses separate authenticated contexts for the same synthetic UID. |
| `flutter test --no-pub --no-uninstall integration_test/firebase_emulator_test.dart -d emulator-5568 --dart-define=TRACKX_ENV=emulator --dart-define=TRACKX_AUDIT_KEEP_RECOVERY=true` | 1 passed | **1 passed.** Included network loss, both-wallet ledger reconciliation, denied debit atomicity, exact replay, account/project recovery isolation, and cache clearing with a pending operation. |
| `adb -s emulator-5568 shell am force-stop com.srishanth.trackx` and normal emulator APK relaunch | Not executed | **Passed with follow-up assertions.** Confirmed a pending record before restarting. The app offered the exact retry after restart. The recovered Digital amount stayed at 350 paise, the displayed Cash and Digital reconciled to the displayed total, and the pending record was removed. |
| `npm --prefix rules-tests audit --json` | 14 moderate | **14 moderate**, expected nonzero exit. `npm --prefix rules-tests ls --omit=dev --depth=0` returned an empty production tree. |

## Coverage and limitations

- **Financial integrity** covers integer paise parsing, amount bounds, cash credit/debit, adjustments, duplicate requests, session contention, stale edits, and denied partial writes. Expanded Android assertions reconcile both wallets against ledger contributions, including adjustments, verify insufficient-funds atomicity, and check network-off exact retry.
- **Auth and Settings** cover signup, account bootstrap, password reset initiation, wrong-password mapping, sign-out, reauthentication, cache clearing, and preservation of the cloud ledger. Cloud email delivery, token age/expiry, and administrative revocation were not executed.
- **Analytics and Logs** cover the India-time midnight boundary, Monday-start weeks, leap month/year rollovers, 30-day General coverage, adjustments, same-time cursor ordering, and 5,000 synthetic entries. The synthetic data exercises client paging and aggregation, not real Firestore request throughput or long-list rendering. Two developer-host runs took **20.614 ms and 27.207 ms** including fake paging and aggregation.
- **UI and navigation** were read through every screen implementation. Widget tests cover preview navigation, 320 × 640 at 2× font scaling, labeled tap targets, retry messaging, and startup loading/error. The Android test exercises forms, tabs, dialogs, Analytics, Logs, and Settings. TalkBack, physical-device back gestures, landscape/keyboard configurations, and full dark-theme contrast were not manually verified.
- **Offline behavior** uses Android shell airplane mode plus Wi-Fi and mobile-data toggles on the disposable AVD. The test probes the demo Firestore TCP endpoint before each transition. A separate lost-response fixture commits the Firestore transaction before returning an uncertain result. It verifies idempotency after a commit with an uncertain response. It does not inject packet loss at a particular point in a real commit.

## Failures observed and resolution

- The Home regression first failed because the status action disappeared on a read error. The corrected widget passed and preserved the exact intent across retry.
- The first Android audit run timed out on an immediate UI sign-in retry after the wrong-password fixture. The Firebase Auth adapter was then checked directly for the denied credential, and the normal UI sign-in path proceeded successfully. An immediate second UI submission after an auth error was not reverified.
- The Firestore SDK's `disableNetwork()` call did not prevent the Android test transaction from reaching the local server. The audit used an actual AVD transport interruption and verified no receipt or entry before retry.
- Flutter test initially uninstalled the fixture app before the host could inspect it. With `--no-uninstall`, the host found the encrypted pending record, force-stopped the process, installed the normal emulator APK with `adb install -r`, launched `.MainActivity`, and tapped the recovered status and Retry actions. The initial final UI selector expected the amount in its own node. A follow-up XML assertion parsed the merged label and amount for each wallet and verified the total, 350 paise Digital, and zero pending files. The Android test itself exited successfully.
