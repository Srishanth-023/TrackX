# TrackX UI and usability audit

The final local audit starts from Prompt 3 at `d82e6e3`. It compares the functional Android app with the [approved flow and financial decisions](../ARCHITECTURE.md), the [Soft Minimal Finance design](../design/soft-minimal-finance.md), the [typography audit](../design/android-typography.md), and the earlier [release audit](FINAL_AUDIT_REPORT.md).

## Verified findings

| ID | Severity and interface | Reproduction and observed result | Expected result, root cause and fix | Verification |
| --- | --- | --- | --- | --- |
| TX-QA-01 | P1 · Home transaction forms | With ₹125.50 in Cash, open Credit or Debit. The new amount field contained `125.50` before entry. The new regression failed on that exact value. | New entries require a deliberately entered amount. LedgerDialog shared its initializer with balance adjustments. It now pre-fills only an existing entry, an adjustment, or the exact recovery intent. | Passed · The regression opens both forms from funded wallets, tries a blank submission, then checks an intentional ₹10.50 save. Adjustment retains its current balance. |
| TX-QA-02 | P1 · Home consecutive transactions | Save Credit, then immediately tap Debit after the balance loads. The save snackbar sat over the action row. Prompt 3's Android test had to dismiss it before the next tap. | Commit feedback should remain visible while the next action is reachable. Home now announces the successful commit in its footer below the buttons. It clears that feedback when editing again or leaving Home. | Passed · The Home regression and Android test immediately open Debit following Credit without dismissing feedback. |
| TX-QA-03 | P2 · Home balance split at large text sizes | Render funded Cash and Digital wallets at 320dp and 200% text. The widget harness reproduced a 24px horizontal overflow on the hero's Cash/Digital labels. | Both labels should remain reachable at the requested text size. The two labels had no width constraint in their row. Equal flexible regions now let the labels wrap and keep their respective alignment. | Passed · Responsive widget matrix and targeted 320dp/200% regression. |
| TX-QA-05 | P2 · Transaction rows | A maximum signed amount overflowed horizontally by 32px at 320dp and 100% in the responsive harness. The amount consumed the remaining row width before the note could lay out. | The amount and note must both remain readable. Rows now measure the rendered amount at the current text scale, reserve room for details, and stack the amount when needed. | Passed · The 24-case matrix covers populated Logs and maximum valid amounts. |
| TX-QA-06 | P2 · Analytics chart | On the Pixel AVD, a nonzero Overview displayed an empty chart viewport because the visible portion started at the oldest dates. The populated bars were offscreen with no scroll cue. | The chart now starts near the latest interval containing activity, retains all earlier and later intervals, and indicates when it scrolls. Tooltips stay inside the chart canvas. | Passed · The widget test checks the scroll offset, overflow cue and tooltip bounds setting. Android visual evidence below. |
| TX-QA-04 | P3 · Developer setup | Compare the architecture's preview-default description with the debug entry point. It still described behavior before Prompt 3. | Startup documentation should direct testers to functional builds. The architecture now describes the emulator default and explicit preview. | Passed · Source and guide agree. |

Source references for the findings are the [ledger dialog](../../lib/features/ledger/ledger_dialog.dart), [Home page](../../lib/features/home/home_page.dart), [transaction row and amount](../../lib/app/finance_widgets.dart), [Analytics chart](../../lib/features/analytics/analytics_page.dart), and [architecture guide](../ARCHITECTURE.md). Verification is in the [Home regressions](../../test/features/home/home_page_test.dart), [responsive matrix](../../test/app/responsive_audit_test.dart), [chart and typography tests](../../test/app/trackx_typography_test.dart), and [Android integration](../../integration_test/firebase_emulator_test.dart).

## Android visual review

Inspected 20 live emulator captures under `build/final-quality/screens/` (`sign-in`, `registration`, `password-reset`, `home-empty`, `home-populated`, `credit`, `debit`, `adjustment`, `analytics-empty`, `analytics-populated`, `logs-empty`, `logs-no-results`, `logs-populated`, `transaction-details`, `transaction-edit`, `settings`, `settings-dark`, `profile-edit`, `confirmation`, and `restart-recovered`). All reviewed screens render cleanly without overflow, clipping, or stale system overlays.

The reference palette uses the whitish-gray scaffold, white surfaces, indigo focus and hero accents, distinct credit and debit fills, and stronger supporting text colors for contrast. The two wallets sit side by side when width and text sizes permit, with a vertical layout at narrower viewports. Cash remains the left wallet and Credit remains the left action in landscape-independent reading order. Modal actions remain at the bottom with scrolling fields above them. Font and accessibility evidence is in the [accessibility report](ACCESSIBILITY_REPORT.md).

## Heuristics

| Nielsen heuristic | Local evaluation |
| --- | --- |
| Visibility of system status | TX-QA-02 separates confirmation from inputs. Recovery distinguishes an uncertain commit from a saved one. |
| Match with the real world | Wallet names, signed INR amounts, and Asia/Kolkata dates reflect the approved tracker terminology. TX-QA-01 removes a misleading initial amount. |
| User control and freedom | Edit and cancel controls remain visible in reviewed sheets. Device-only clearing uses a confirmation. Ledger deletion and reversal remain outside the approved behavior. |
| Consistency and standards | Shared headings, typography, colored directions and sheet controls were reviewed across the core routes. |
| Error prevention | Blank amount, insufficient funds, stale revisions, replay, and pending-operation interlocks were exercised. |
| Recognition rather than recall | Visible wallet selection, report periods, search and filters remain available when applicable. |
| Flexibility and efficiency | Home actions are reachable in sequence. Logs search works on loaded records and labels that coverage. |
| Aesthetic and minimalist design | Responsive cards, grouped Settings, and distinct empty versus loaded reports were inspected. TX-QA-03 and TX-QA-05 address large-text overflow. TX-QA-06 makes activity visible when opening a report. |
| Recognize and recover from errors | Conditional startup Settings, retry and unconfirmed-transaction messages were exercised by widget and Android tests. |
| Help and documentation | TX-QA-04 corrects setup. The [USB guide](../development/functional-android-testing.md) documents the separate app and local backend. |

The evaluation is a developer inspection. It does not estimate real-user success rates or first-time discoverability. [Nielsen Norman Group heuristics](https://www.nngroup.com/articles/ten-usability-heuristics/)

## Red routes

| Route | Scripted steps | Evidence and status |
| --- | --- | --- |
| Record Credit | Open Credit, enter amount, save | Passed · Default Cash, confirmed ledger and wallet. |
| Record Debit | Open Debit after Credit, enter amount, save | Passed · The action stayed reachable. Insufficient funds stayed enforced. |
| Adjust balance | Open the Cash edit control, enter target, save | Passed · Approved adjustment entry and confirmed wallet. |
| Understand spending | Open Analytics, select Monthly, expand interval totals | Passed · Populated and empty views, exact textual totals, and chart tooltip widget verification. |
| Find and edit | Open Logs, search, clear search, open row, edit, replace amount, save | Passed · No-match view, editing, and stale revision rejection. |
| Manage preferences | Open Settings, select appearance, reopen | Passed · Immediate theme and persistence coverage. Profile, reset, and data clearing have separate checks. |

The steps count one field entry as a single scripted interaction. They exclude scrolling, optional notes, different wallet selection, and visual pauses added by the harness. See [performance results](PERFORMANCE_REPORT.md) for timed samples.
