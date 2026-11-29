# Prompt 1 — Soft Minimal Finance

## Design system

- Default Light uses a #F5F5F7 canvas, white surfaces, #EEF0F3 secondary surfaces and a #4338CA balance card. Dark and System are explicit choices saved on the Android device.
- Inter is bundled under the SIL Open Font License. The scale uses 36sp for the hero amount, 26sp for screen headings, 18sp for sections and 22sp for wallet amounts. Financial amounts use the existing INR formatter with tabular figures. [Inter source](https://github.com/google/fonts/tree/main/ofl/inter)
- The shared theme sets a 20dp page gutter, 16dp cards, 12dp fields and buttons, low-elevation surfaces and 48dp action targets. Amounts can wrap and wallet cards stack on narrow screens or at large text sizes.
- Contrast measurements for the selected light pairs are 7.90:1 for white on the indigo hero, 4.93:1 for secondary text on the canvas, 4.78:1 for the Credit action and 5.50:1 for the Debit action. The light green, red and secondary text colors are darker than the brief’s baseline to meet the 4.5:1 text target.

## Components and screens

| Area | Implementation |
| --- | --- |
| Shared components | `FinanceAmount`, `FinanceHeading`, `FinancePanel`, `FinanceState`, `FinanceSkeleton`, `FinanceIcon`, `TransactionRow` and `FinanceSheet` in `lib/app/finance_widgets.dart` |
| Theme and navigation | `trackx_theme.dart`, `trackx_app.dart` and `app_shell.dart` centralize typography, themes, system bars, tab state and low-motion behavior |
| Startup and authentication | `startup_progress.dart` and `auth_landing.dart` share the branded TrackX wordmark and provide guided forms, keyboard submission and password visibility |
| Home and transaction entry | `home_page.dart` and `ledger_dialog.dart` provide the balance card, adaptive wallets, recent transactions, persistent actions and keyboard-aware sheets |
| Analytics | `analytics_page.dart` provides reporting controls, empty states, grouped bars, selected-value highlighting, text alternatives and current wallet distribution |
| Logs | `logs_page.dart` provides grouped rows, search, wallet and type filters, bounded date queries, pagination and transaction detail sheets |
| Settings | `settings_page.dart` and Android `MainActivity.kt` provide grouped settings and persistent appearance. Account, cache and sign-out actions use existing functionality. |
| USB emulator testing | `firebase_emulator.dart`, the debug network configuration and the build verifier support a loopback connection to the local Auth and Firestore emulators. [USB setup instructions](../../README.md#test-a-real-ledger-flow-on-an-android-phone-over-usb) |

## Verification

- Formatting and static analysis passed. All 25 Flutter tests passed, including Light default and persisted System mode, balance masking, keyboard access on a 320 × 640 screen, loaded-page Logs search and filtering, and the existing transaction retry checks.
- The isolated Firebase Emulator Suite passed 13 Rules tests. The Android integration test passed against the demo project through ADB reverse on a Pixel 10 emulator. It exercised onboarding, zero balances, a committed credit, ledger edits, report values and replay.
- An Android process restart retained the selected Dark appearance. The before-and-after gallery in `build/design-review/before-after.png` compares the four Preview tabs on the same emulator and resolution.

- The x86_64 debug Preview and unsigned ARM64 release built successfully. The release APK passed ZIP alignment and packaged-font verification, and its manifest and Dart AOT contained no local emulator configuration.

## Product boundaries

Home fetches at most four recent transactions. The current-month snapshot appears after an eligible Analytics report has been loaded and adds no Firestore query of its own. Logs searches the loaded pages and says so in the field label. Date-range filtering uses server-side India-time bounds with the existing cursor and page limit. Manual refresh retrieves changes from other devices.

Preview identifies its sample balances and explains why transaction entry is unavailable. Emulator mode exercises sign-in, opens real zero balances for new test accounts and records transactions against the local demo project. A USB test build can use that mode while cloud setup is on hold. The release build still excludes emulator routing, and Firestore Rules, schema, financial calculations and atomic writes are unchanged.

The remaining Settings and build options can be addressed in the dedicated prompt. A production-ready sign-off still requires the signed-device and backend checks in the [release readiness report](../audit/RELEASE_READINESS.md).

## Page headers

Home, Analytics, Logs and Settings share one tonal header surface, semibold Inter titles and a consistent action style. The panels scroll with their pages so that large text and the keyboard leave space for transactions and settings. The tab transition uses a short opacity change and respects Android reduced motion. The existing safe area and system-bar styling remain in use.

- Home uses the India reporting clock for its greeting and date. Branding, date, and the Settings avatar share the compact top row. The greeting uses the full width, and the visibility control sits beside Total available on the balance card.
- Analytics groups the selected India-time date range with the reporting periods. The calendar jumps to an anchor date in the selected period. The arrows and refresh keep their existing behavior.
- Logs groups search, filters and refresh. Active type, wallet and date filters are individually removable. Search still applies to loaded transactions.
- Settings shows the nickname, profile initials, username and signed-in email using the existing profile result. The edit action uses the existing profile editor.

The headers do not add Firebase listeners or profile reads. The [USB testing guide](../development/functional-android-testing.md) describes how to install the archived ARM64 test APK and connect it to local Firebase.

## Branding assets

The supplied PNG and SVG live in [assets/branding](../../assets/branding/). The transparent Flutter mark and Android icon exports use the SVG's central symbol. `TrackXWordmark` pairs it with Inter lettering. After the native splash, two indigo tracks travel toward the mark on `#F5F5F7`. The upper track lands on the horizontal stroke and the lower track rises across the diagonal. The supplied mark takes over their shared silhouette, then the lettering resolves before the app fades into the ready screen or a quiet progress view. Reduced motion opens the relevant route as soon as it is ready.

The outlined **Transfer** action aligns to the trailing edge under the Home wallet cards. The sheet uses distinct Cash and Digital selectors, a direction switch, and a three-balance preview. Recent Activity and Logs use a neutral indigo swap icon and an unsigned amount. The persistent Credit and Debit buttons retain their visual priority.
