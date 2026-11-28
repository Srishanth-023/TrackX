# TrackX Android accessibility audit

The local audit uses selected WCAG 2.2 AA principles and Flutter accessibility guidelines. Results cover the app surfaces exercised below. Formal conformance and real assistive-technology evaluation remain outside these results. [WCAG 2.2](https://www.w3.org/TR/WCAG22/) · [Flutter accessibility testing](https://docs.flutter.dev/ui/accessibility/accessibility-testing)

| Check | Status | Evidence |
| --- | --- | --- |
| Responsive layout and large text | Passed | The widget matrix checks 320, 360, 393, 412, 480 and 600dp at 100%, 130%, 150% and 200%. It exercises max total, persistent actions, keyboard insets on Debit, report selection, a long transaction note, and 40-character profile names. |
| Touch targets and labels | Passed | Flutter Android target-size and labeled-target checks on Home. Android screenshot and semantics checks supplement the widget checks. |
| Balance masking | Passed | The approved temporary Home control masks financial values with a semantic label instead of the amount. Analytics and Logs remain outside that control. |
| Alert and form feedback | Passed | Saved status uses a live region. Blank amount validation blocks a write. Unconfirmed writes present retry and preserve the intent. |
| Motion and directions | Passed | Source checks for reduced-motion handling in startup, sheets, bars and Home. Credit/debit keep signs, names or directional icons as well as color. |
| Flutter text and INR | Passed | The typography suite checks all Material roles, input and component overrides, chart tooltip inheritance, actual Inter glyph metrics and tabular digits. APK manifests and assets are checked in the [release report](RELEASE_READINESS.md). |
| Selected palette contrast | Passed | Light primary 16.08:1, supporting 4.93:1, hero white 7.90:1, hero supporting 6.32:1, credit 4.78:1, debit 5.50:1. Dark body/surface 13.73:1 and supporting/surface 7.79:1. This is a selected color-pair calculation. |
| Chart accessibility | Passed | Textual credit and debit totals and expandable exact interval data accompany the visual chart. |
| TalkBack and physical focus traversal | Not Executed | Widget and Android semantics checks are available. Full TalkBack, switch access, and hardware keyboard pass remain separate. |
| OEM handwritten typeface on Vivo | Blocked | Bundle and simulated fallback evidence covers Flutter-rendered text. No physical Vivo device was attached in this local audit. The system keyboard, permission prompts, and status labels belong to Android. Additional glyphs beyond the three bundled fonts may use platform fallback. |

Details for TX-QA-03 and the reviewed screens are in the [UI audit](UI_UX_AUDIT.md).
