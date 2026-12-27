# Dev integration and financial PDF features

## Branch audit

The repository began on `feature/ios-platform-support` at `a168c5c1811df7cc1d11c13a87fb344ab9097ed1`, with a clean tracked working tree. There was no local or remote `dev`. Production `main` remained untouched at `e0f5625a16b3b61383382c40efe9ec3748af170c`. The categories branch tip was `0823f6b066034589b8de6139ac7cc869fb0d4cc3`. The branches diverged at `591786d` (11 production-side commits and three feature-side commits).

Created `dev` from the production baseline and merged `feature/categories-analytics-account-deletion` (`0823f6b066034589b8de6139ac7cc869fb0d4cc3`) with a two-parent merge, `9c44e2e427fe3006ff3bf9d6ac5028391d34c9f6`. Resolved 16 overlapping files individually, including the account-deletion implementation, default wallet preferences, app updates, mock storage, Rules, analytics, ledger dialog, and session routing. Kept the richer account-scoped deletion orchestrator and its checkpoint, removed the redundant older deletion UI, and preserved the older `pending` marker format under recent-authentication Rules. Retained default wallet preferences and legal/support screens. The feature's category fields remain optional, so legacy records require no migration. Existing category IDs and transaction links stay intact.

The production (`main`) and iOS (`feature/ios-platform-support`) branches remain completely untouched. The existing remote `play-release` branch (`be03a0af6a95aea3a86f3efe6b06bbd5342a5a20`) has separate work and was left untouched. Local generated iOS remnants were preserved.

## Feedback tracker

| Feedback | Original status, root cause, and resolution | Modified areas | Verification |
|---|---|---|---|
| Capitalization | Nickname and category inputs already used keyboard capitalization. Added `TextCapitalization.words` to username, wallet, borrower/recipient, and reminder title fields, and `TextCapitalization.sentences` to transaction, debt, repayment, reminder, and import description notes. No stored text transformation. | `auth_landing.dart`, `manage_wallets_page.dart`, `debt_management_page.dart`, `custom_reminders_page.dart`, `ledger_dialog.dart`, `statement_import_page.dart` | Formatting, static analysis, and widget/regression suites |
| Home amount visibility | Previously visible by default and session-only. Changed default to hidden (`false`) and persisted per account and environment scope in `MainActivity.kt` (`trackx/transaction-preferences`), cleared on local wipe/deletion. Masks total balance, Cash, Combined Digital, individual Digital wallets, Money to receive, recent activity, and monthly summary. | `home_page.dart`, `app_shell.dart`, `MainActivity.kt` | Account-isolation preference/semantics tests, responsive matrix, and Android `app_security_device_test.dart` |
| Food and Petrol | Both already existed in `DefaultCategoryCatalog` (`cat_db_food` and `cat_db_petrol_fuel`, displayed as `Petrol / Fuel`), with case-insensitive duplicate guards and archive/custom support. Verified without duplicating. | None (verified existing catalog and Rules) | Category unit/widget tests and Firestore Rules suite |
| Dotted amount indicator | Bare dots (`••••`) could be mistaken for a 3-dot overflow menu. Redesigned `FinanceAmount` masked output to `₹ ••••.••` with `Balance hidden` accessibility label, paired with explicit `Show balances` / `Hide balances` eye icon button (`48dp` target). | `finance_widgets.dart`, `home_page.dart` | Home visibility/semantics tests and responsive audit tests |
| PDF report export | CSV and JSON existed. Added local A4 PDF report generation as primary format (`PDF` / `CSV` / `JSON`), sharing filters, logo, Inter/Noto fonts, exact integer-paise totals, charts, wallet cash flow, and repeating table headers. | `transaction_pdf.dart`, `financial_export.dart`, `financial_export_page.dart`, `FinancialFiles.kt`, `trackx_header.dart` | `transaction_pdf_test.dart`, `financial_export_page_test.dart`, rendered PNG inspection (`releases/verification/pdf-examples/`), and Android integration tests |
| PDF statement import | No statement import existed. Added isolated Android PDF extraction service (`StatementPdfService`), generic detection & parser, mandatory per-row review, duplicate checks, explicit confirmation, and ledger-engine commits. | `statement_import.dart`, `statement_import_page.dart`, `logs_page.dart`, `StatementPdfService.kt`, `FinancialFiles.kt`, `AndroidManifest.xml` | `statement_import_test.dart`, `statement_import_page_test.dart`, and Android `pdf_statement_device_test.dart` |
| Persistent success feedback | Inline `'Transaction saved.'` stayed visible until navigation/scroll and Snackbar action could keep feedback open. Added 4-second auto-dismiss timers for both inline confirmation and Undo Snackbar, smooth `AnimatedSwitcher` fade, replacement on consecutive commits, and cancellation on navigation/dispose. Reversal remains available in Logs. | `home_page.dart` | Home timer, rapid consecutive transaction, and Undo tests |

## PDF report workflow

Settings → Export & backup → select PDF, period, transaction type, and optionally wallet/category through the filter icon. The report warning must be accepted before a file can be saved. The report snapshot uses the existing bounded ledger reads, checks the account and ledger/profile stamps, and runs PDF rendering in a Dart isolate. Android saves via its system document picker, verifies the written bytes, and offers sharing of the saved PDF. CSV and JSON use the same filters. Encrypted backup and read-only backup inspection retain their existing data formats.

The A4 report contains the official logo, bundled Inter and available Noto font fallbacks, reporting and generation dates, exact Credit/Debit/net totals, income/expenditure and category illustrations, wallet flow, and transaction rows (including debt, repayments, transfers, adjustments, and reversals). Both sides of a reversal are excluded from external cash-flow totals, matching Analytics. Opening and closing balances are omitted in a filtered report because an exact historical running balance requires complete, unfiltered wallet reconciliation. Table headings repeat on later pages. Financial amounts use integer paise and INR formatting.

Synthetic examples were generated locally by `test/features/settings/transaction_pdf_test.dart` into `releases/verification/pdf-examples/` (`empty.pdf`, `small.pdf`, `large.pdf` and rendered PNGs `empty-page1.png`, `small-page1.png`, `large-page1.png`, `large-page24.png`). Visual inspection confirmed the empty (1 page), small (1 page: credit `₹1,234.56`, debit `₹12.51`, net `₹1,222.05`), and large (24 pages, 180 records) layouts, `₹` glyph rendering, page numbers, and repeating table headings.

## Statement import workflow and limits

Logs → Import PDF statement → Choose PDF. Android 15 or a compatible Android PDF system extension is required for the framework text extraction APIs. The PDF is processed using a bounded, non-exported isolated Android service without application permissions. Its seekable file descriptor is created in private app cache and unlinked before parsing. Passwords are passed only for the current extraction. The 16 MiB, 100-page, 200,000-character, 300-candidate and 60-second limits bound processing. The original document remains where the owner selected it. No PDF, password or OCR payload is uploaded to an external service.

Automatic provider detection recognizes name hints for SBI, HDFC, ICICI, Axis, Kotak, Canara, Indian Bank, IOB, PNB, Bank of Baroda, Union Bank, Federal Bank, Google Pay, PhonePe, Paytm and BHIM. It is not a verified bank-specific parser list. The generic parser handles explicit CR/DR markers, signed decimal amounts, recognizable paid/received text, explicit separated debit and credit columns, numeric/textual dates and multiple pages. Ambiguous data remains blank or requires correction. Two-digit years require correction. When date-only values have no time, the owner may explicitly choose midnight. Internal/self-transfer classification is left unresolved; opening/closing balances and statement totals are skipped. No real bank samples were supplied, so provider-specific compatibility remains unverified.

Choose Cash or an active Digital wallet, tap each candidate, review source text, correct date/time/type/amount/description, assign a category and approve the row. Review duplicate results and explicitly confirm the import. Stable SHA-256-derived operation IDs are 32 hex characters supported by existing ledger receipts. Duplicate detection checks repeated source rows, similar same-day existing wallet entries and matching reviewed rows; possible duplicates are conservatively skipped. Each approved row commits through the existing recovery-aware ledger engine. Commits are atomic individually, not one batch across the statement. Stop on errors or uncertain acknowledgement and preserve the pending operation ID. Reopen the same statement after resolving a pending transaction. No ledger schema changes, direct database writes or new Firebase services.

For scanned PDFs, the app reports that selectable text is unavailable. On-device ML Kit Text Recognition v2 is a possible next parser input: the bundled Latin model works without a download at the cost of approximately 4 MB per architecture/script; the unbundled variant depends on Google Play Services downloading its model. OCR financial accuracy and scan layout require redacted examples before enabling it. [ML Kit Android text recognition](https://developers.google.com/ml-kit/vision/text-recognition/v2/android). [Android PDF text extraction](https://developer.android.com/reference/android/graphics/pdf/PdfRenderer.Page#getTextContents()).

## Security, dependencies, and performance

- **Firestore Rules:** `30/30` emulator Rules tests passed (`rules-tests`), covering owner isolation, coupled atomic ledger/wallet/receipt invariants, replay protection, revision checks, category preservation, and resumable `accountMeta/deletion` write freeze (including legacy `pending` marker compatibility).
- **Dependency audits:**
  - Pub (`pdf 3.14.0` Apache 2.0, `crypto 3.0.7` BSD-3-Clause, and transitive deps): `61` packages scanned via OSV (`dev-pub-osv.json`), `0` vulnerabilities.
  - Android Maven runtime: constrained `com.google.guava:guava:33.8.0-android` in `android/app/build.gradle.kts` (`cdb8cb9`); `127` packages rescanned via OSV (`dev-maven-osv-patched.json`), `0` vulnerabilities.
  - `rules-tests` npm tooling: `0` critical, `0` high (`14` moderate, `1` low in dev-only `firebase-tools` dependencies).
- **Performance comparison (`test/app/performance_benchmark_test.dart`):**
  - Baseline (`dev-baseline-perf.log`): `tz_us=1688`, `agg5k_us=35351`, `mock402_write_ms=726`, `mock402_page_us=3420` (17 pages, `214,932` bytes).
  - Current `dev`: `tz_us=1515`, `agg5k_us=22658`, `mock402_write_ms=450`, `mock402_page_us=2606` (17 pages, `215,012` bytes).
- **Production isolation verification:** `.\scripts\trackx-build.ps1 -UnsignedVerification` passed on `0.1.0` build `6` (APK `23.5 MB`, AAB `24.7 MB`, SHA-256 `8b7d4825a89be18a413a03a46ab2be6d3d4efc2994537ed2aed0693cc8ae7452`), confirming 16 KB ELF alignment and zero emulator/mock/debug markers in AOT/DEX. Release archive integrity (`.\scripts\trackx-build.ps1 -Verify`) verified `42` legacy APKs, `4` Testing stream APKs, and `7` Production stream APKs.

## Verification summary and remaining limitations

All local automated checks passed on `dev`:
- `dart format --output=none --set-exit-if-changed .`: `0` changed across `132` Dart files.
- `flutter analyze --no-pub`: `No issues found!`.
- `flutter test --no-pub`: `193/193` tests passed (a pre-existing Flutter test framework hit-test warning prints on the 320×568 `Next` tap in `test/features/tutorial/tutorial_test.dart` while passing).
- `rules-tests` against local Auth + Firestore emulators: `30/30` passed.
- Android emulator (`emulator-5554`) integration tests:
  - `integration_test/pdf_statement_device_test.dart`: `1/1` passed.
  - `integration_test/mock_workspace_test.dart`: `3/3` passed.
  - `integration_test/firebase_emulator_test.dart` (`TRACKX_ENV=emulator`): `2/2` passed.
  - `integration_test/app_security_device_test.dart` (updated for default-hidden Home amounts): `2/2` passed.
  - `integration_test/notifications_test.dart` (`POST_NOTIFICATIONS` granted): `1/1` passed.

**Remaining limitations:**
1. Real Indian bank and UPI PDF statement parsers are not yet verified against redacted real statements; only the generic text parser and synthetic multi-page/encrypted/malformed Android device fixtures are verified.
2. Scanned image-only PDFs are detected and rejected clearly rather than OCR-processed.
3. No production Firebase Rules deployment, production release signing, or Google Play submission was performed (by design).

**Verdict:** Ready on `dev` for owner review, Testing stream distribution, and optional collection of redacted real bank/UPI statement PDFs prior to any future release promotion to `main`.
