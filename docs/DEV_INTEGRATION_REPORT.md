# Dev integration and financial PDF features

## Branch audit

The repository began on `feature/ios-platform-support` at `a168c5c1811df7cc1d11c13a87fb344ab9097ed1`, with a clean tracked working tree. There was no local or remote `dev`. Production `main` was `e0f5625a16b3b61383382c40efe9ec3748af170c`. The categories branch tip was `0823f6b066034589b8de6139ac7cc869fb0d4cc3`. The branches diverged at `591786d` (11 production-side commits and three feature-side commits).

Created `dev` from the production baseline and merged the feature with a two-parent merge, `9c44e2e`. Resolved 16 overlapping files individually, including the account-deletion implementation, default wallet preferences, app updates, mock storage, Rules, analytics, ledger dialog, and session routing. Kept the richer account-scoped deletion orchestrator and its checkpoint, removed the redundant older deletion UI, and preserved the older `pending` marker format under recent-authentication Rules. Retained default wallet preferences and legal/support screens. The feature's category fields remain optional, so legacy records require no migration. Existing category IDs and transaction links stay intact.

The production and iOS branches are protected for this task. The existing remote `play-release` branch has separate work and is outside the authorized feature-branch removal scope. Local generated iOS remnants were preserved.

## Feedback tracker

| Feedback | Original status and resolution | Verification |
|---|---|---|
| Capitalization | Nickname/category input already had keyboard capitalization. Added word capitalization to username, wallet/person/reminder names and sentence capitalization to notes. No stored text transformation. | Formatting, analysis and regression tests. |
| Home amount visibility | Previously visible and session-only. Default hidden, saved through account-scoped native preferences; the eye control also masks debt, wallet, recent-activity and monthly amounts. | Account-isolation preference/semantics test and responsive matrix. |
| Food and Petrol | Both already present, Petrol displayed as Petrol / Fuel. Retained `cat_db_food` and `cat_db_petrol_fuel`, including existing archive/custom behavior. | Category and Rules suites. |
| Dotted amount indicator | Bare dots resembled a menu. Currency-shaped masking and explicit visibility control; hidden values have a privacy semantics label. | Home and accessibility/responsive tests. |
| PDF report export | CSV and JSON existed. PDF is now the primary format, generated locally, with shared filtering and exact totals. | Synthetic report tests, rendered PDF inspection and existing export tests. |
| PDF statement import | No statement import existed. Added isolated native text extraction, generic detection/parse, per-row review, explicit confirmation and ledger-engine import. | Synthetic parser/duplicate/retry tests and Android PDF device tests. |
| Persistent success feedback | Inline success state persisted and snackbar action could delay expiry. Replaced on consecutive success, dismisses after four seconds with animation; cancellation on navigation/dispose. Logs retains the reversal workflow. | Home timer, Undo, especially rapid consecutive transaction tests. |

## PDF report workflow

Settings → Export & backup → select PDF, period, transaction type, and optionally wallet/category through the filter icon. The report warning must be accepted before a file can be saved. The report snapshot uses the existing bounded ledger reads, checks the account and ledger/profile stamps, and runs PDF rendering in a Dart isolate. Android saves via its system document picker, verifies the written bytes, and offers sharing of the saved PDF. CSV and JSON use the same filters. Encrypted backup and read-only backup inspection retain their existing data formats.

The A4 report contains the official logo, bundled Inter and available Noto font fallbacks, reporting and generation dates, exact Credit/Debit/net totals, income/expenditure and category illustrations, wallet flow, and transaction rows (including debt, repayments, transfers, adjustments, and reversals). Both sides of a reversal are excluded from external cash-flow totals, matching Analytics. Opening and closing balances are omitted in a filtered report because an exact historical running balance requires complete, unfiltered wallet reconciliation. Table headings repeat on later pages. Financial amounts use integer paise and INR formatting.

Synthetic examples are created locally by `test/features/settings/transaction_pdf_test.dart` with `TRACKX_PDF_FIXTURE_DIR` set to a local directory. The inspected run produced empty (1 page), small (1 page) and large (24 pages, 180 transactions) PDFs. The small example reconciles credit ₹1,234.56, debit ₹12.51 and net ₹1,222.05. The PDF renderer confirmed the rupee glyph, page numbers and repeated table headings.

## Statement import workflow and limits

Logs → Import PDF statement → Choose PDF. Android 15 or a compatible Android PDF system extension is required for the framework text extraction APIs. The PDF is processed using a bounded, non-exported isolated Android service without application permissions. Its seekable file descriptor is created in private app cache and unlinked before parsing. Passwords are passed only for the current extraction. The 16 MiB, 100-page, 200,000-character, 300-candidate and 60-second limits bound processing. The original document remains where the owner selected it. No PDF, password or OCR payload is uploaded to an external service.

Automatic provider detection recognizes name hints for SBI, HDFC, ICICI, Axis, Kotak, Canara, Indian Bank, IOB, PNB, Bank of Baroda, Union Bank, Federal Bank, Google Pay, PhonePe, Paytm and BHIM. It is not a verified bank-specific parser list. The generic parser handles explicit CR/DR markers, signed decimal amounts, recognizable paid/received text, explicit separated debit and credit columns, numeric/textual dates and multiple pages. Ambiguous data remains blank or requires correction. Two-digit years require correction. When date-only values have no time, the owner may explicitly choose midnight. Internal/self-transfer classification is left unresolved; opening/closing balances and statement totals are skipped. No real bank samples were supplied, so provider-specific compatibility remains unverified.

Choose Cash or an active Digital wallet, tap each candidate, review source text, correct date/time/type/amount/description, assign a category and approve the row. Review duplicate results and explicitly confirm the import. Stable SHA-256-derived operation IDs are 32 hex characters supported by existing ledger receipts. Duplicate detection checks repeated source rows, similar same-day existing wallet entries and matching reviewed rows; possible duplicates are conservatively skipped. Each approved row commits through the existing recovery-aware ledger engine. Commits are atomic individually, not one batch across the statement. Stop on errors or uncertain acknowledgement and preserve the pending operation ID. Reopen the same statement after resolving a pending transaction. No ledger schema changes, direct database writes or new Firebase services.

For scanned PDFs, the app reports that selectable text is unavailable. On-device ML Kit Text Recognition v2 is a possible next parser input: the bundled Latin model works without a download at the cost of approximately 4 MB per architecture/script; the unbundled variant depends on Google Play Services downloading its model. OCR financial accuracy and scan layout require redacted examples before enabling it. [ML Kit Android text recognition](https://developers.google.com/ml-kit/vision/text-recognition/v2/android). [Android PDF text extraction](https://developer.android.com/reference/android/graphics/pdf/PdfRenderer.Page#getTextContents()).

## Security and deployment

The Rules retain owner isolation, atomic wallet/entry/receipt changes, replay protection, revision checks, and category preservation. Self-service deletion freezes writing while a server marker exists, accepts the legacy marker with recent authentication, and resumes on-device. Local cleanup occurs while the marker is present. Firebase Auth deletion and Firestore cleanup are separate services; a narrow interval remains between marker clearance and Auth deletion. A fully atomic cross-service erasure would require a separately approved privileged backend or tombstone retention policy. No production Rules deployment, live data mutation, billing change, iOS development, or release publication was done.

New dependencies are pinned `pdf 3.14.0` (Apache 2.0) and `crypto 3.0.7` (BSD-3-Clause). The report uses only bundled assets. Native text extraction uses the Android framework rather than bundling a third-party PDF parser. [PDF package](https://pub.dev/packages/pdf/versions/3.14.0). Firebase Spark remains compatible; exports and import deduplication use bounded reads and approved client writes.

## Verification and continuation

Verification evidence is maintained in local ignored tooling logs and the final status below. No production signing or real bank statement verification has been claimed. The final feature branch removal is conditional on successful regression verification and the verified merge reaching remote `dev`.

**Status:** implementation and local verification in progress. Run the full Flutter suite, Rules emulator tests, Android integrations, release isolation build and repository audit before completing the handover.
