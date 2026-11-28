# Android typography and appearance

## Root cause

The archived pre-redesign Android preview `bad535c3c3f0` declares only `MaterialIcons` in its APK font manifest. The pre-redesign source on `main` had no bundled text face or explicit theme font family and defaulted to `ThemeMode.system`. The archive has no verified source commit for this APK. Android therefore supplied the default typeface and appearance. On devices with a customized default font, that default could be decorative.

The Soft Minimal Finance redesign bundled Inter and made Light the default. It still supplied a standalone navigation label style and a standalone chart tooltip style without a font family. The chart library draws tooltips using a `TextPainter` outside Flutter's inherited text style. Those paths could still use Android's fallback fonts. TrackX now supplies both styles from the same app typography as the rest of the interface.

## Fonts and text roles

`lib/app/trackx_typography.dart` defines the 15 Material 3 text roles. `pubspec.yaml` bundles one variable file per family with its SIL Open Font License in `assets/fonts/`. Every role resolves `Inter` first, then `Noto Sans Devanagari` and `Noto Sans Tamil` for names and notes that use those scripts. Flutter's variable font weight mapping selects the requested weight from the bundled files. There are no runtime font downloads or new dependencies. [Inter](https://github.com/google/fonts/tree/main/ofl/inter) · [Noto Sans Devanagari](https://github.com/google/fonts/tree/main/ofl/notosansdevanagari) · [Noto Sans Tamil](https://github.com/google/fonts/tree/main/ofl/notosanstamil) · [Flutter variable font weights](https://docs.flutter.dev/release/breaking-changes/font-weight-variation)

| Role | Size | Weight |
| --- | --- | --- |
| Hero balance | 36sp | Semibold |
| Screen title | 26sp | Semibold |
| Section heading | 18sp | Semibold |
| Wallet balance | 22sp | Semibold |
| Body text | 14–16sp | Regular |
| Buttons | 14sp | Medium |
| Labels | 12–14sp | Medium |
| Supporting metadata | 11–12sp | Regular |

`lib/app/trackx_theme.dart` applies the shared roles to app bars, input labels, hints, errors, buttons, navigation, chips, segmented buttons, dialogs, snackbars, list tiles, dropdowns, menus, and tooltips. Authentication, onboarding, settings, and bottom sheets inherit the same roles. The Light palette uses the requested background, surface, brand, primary text, and border. Secondary, credit, and debit foregrounds retain the redesign's darker shades because the proposed shades fall below 4.5:1 on the backgrounds where those labels appear.

`lib/app/finance_widgets.dart`, `lib/features/analytics/analytics_page.dart`, and `lib/features/ledger/ledger_dialog.dart` reuse these roles for balances, chart labels and tooltips, and editable financial text. Financial values use Inter's tabular numerals with existing responsive layouts and INR formatting. The formatter, supplied signs, Indian grouping, two decimal places, and integer-paise calculations retain their existing behavior.

## Appearance and accessibility

`lib/app/trackx_app.dart` reuses the Light and Dark theme objects in a single `MaterialApp`. A fresh install opens in Light. Light, Dark, and System are saved with the existing Android appearance channel. System follows Android brightness when explicitly selected. Theme changes rebuild presentation while retaining the existing initialization future and navigation/input state. The Android day and night launch resources share the light startup background and initial system icon contrast. Flutter applies the selected theme's system overlay style when rendering the application.

Android font scaling remains enabled. The regression tests exercise 200% text scaling on a 320dp-wide viewport and verify navigation targets and formatted amount layout. TrackX controls the typography used for Flutter-rendered text covered by its bundled fonts. Android still controls the keyboard, permission dialogs, status-bar text, and other system surfaces. Text in additional scripts and emoji can use platform fallback when none of the three bundled fonts covers a glyph.

## Verification

`test/app/trackx_typography_test.dart` checks themed roles and components, the chart tooltip and ledger input, financial amounts with a simulated inherited typeface, and actual Inter glyph metrics with tabular numerals. `test/app/trackx_app_test.dart` checks Light at first launch under simulated Android Dark, persisted System appearance, and preserving the current tab and typed search while System changes brightness.

- Formatting and static analysis passed. All 29 Flutter tests and the Android emulator integration test against local Firebase Auth and Firestore emulators passed.
- The ARM64 Preview and unsigned release APKs both contain one manifest entry and one variable font file per family, with the three bundled licenses. The font check confirmed weights 100–900, Latin letters, digits, ₹, punctuation, signs, and samples of Devanagari and Tamil. Inter's tabular numeral feature is present in the APK and tested in Flutter.
- The release manifest and APK resources exclude the debug network configuration. Its Dart snapshot excludes the TrackX emulator endpoints. The unsigned APK was inspected locally without connecting to a Firebase cloud project.
- A Pixel emulator at 150% system text size displayed the Home balance as ₹3,625.50 and started in Light while Android was in Dark mode. Screenshots confirmed explicit Dark, Dark after a process restart, and System following Android in both directions across the checks.
- The isolated Preview APK installed on a Vivo V2403 running Android 16 with Dark mode enabled. The phone remained locked during verification. Physical rendering and the active OEM typeface are unverified.
