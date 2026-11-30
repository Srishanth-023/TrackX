# TrackX edge-case audit and transaction Undo

## Verified findings

| ID | Severity | Reproduction and actual behavior | Expected behavior and implemented fix | Regression evidence |
| --- | --- | --- | --- | --- |
| ECU-01 | P1 | Save an incorrect credit or debit. The existing correction options require editing the entry or creating an ordinary transaction, which can distort cash-flow totals. | Home offers a nine-second Undo tied to the saved ID and revision. Logs previews the wallet balance and confirms the reversal. The ledger writes the exact compensating entry, reciprocal link, wallet delta, and immutable receipt atomically. See `ledger.dart`, `firebase_ledger_repository.dart`, `mock_workspace.dart`, `firestore.rules`, `home_page.dart`, and `logs_page.dart`. | Ledger boundary and 600-step independent-journal tests, Home and Logs widget tests, and local Rules tests verify this behavior. |
| ECU-02 | P1 | Load a pending JSON record with a field of the wrong type. The cast throws a Dart error outside the original exception handler. | Preserve the record and show the uncertain recovery state without emitting a fatal event. See `recoverable_ledger.dart`. | The recovery test injects a wrong-type amount and confirms the record is retained without a server mutation. |
| ECU-03 | P1 | Restore a pending edit or reversal after the wall clock moves backward. Comparing the persisted date with the current clock prevents the receipt check. | Validate the stored structure at load and check the authoritative receipt before validating the date for a new write. Resume pending Home transactions directly on Home. See `recoverable_ledger.dart`, `firebase_ledger_repository.dart`, `mock_workspace.dart`, and `app_shell.dart`. | Recovery tests verify that the persisted payload stays visible and that lost responses replay one operation ID. |
| ECU-04 | P2 | Request a password reset, go back to sign-in, then reopen password reset during the cooldown. Navigation resets the timer and permits a repeat send. | Keep the countdown across authentication panels and display it while the action is disabled. See `auth_landing.dart`. | The authentication widget test verifies disabled resend after leaving and reopening reset, and verifies expiry. |
| ECU-05 | P2 | Save a Home transaction and immediately tap the next Credit or Debit control. The standard Snackbar covered the next touch target. Android testing also found that a Logs edit notification could cover Home controls after switching tabs. | Position the Undo Snackbar above the controls. Retire the notification when Home loses focus, another transaction is opened, or the balance is hidden. Clear tab-specific notifications when changing tabs. See `home_page.dart` and `app_shell.dart`. | The existing consecutive-action widget test still requires both buttons to be tappable. A new regression verifies that the second notification reverses only the second operation. |

## Financial and reporting decisions

- Undo applies to credits and debits. A reversal uses the original revision displayed in Logs, which the server verifies at commit. An older Home Undo fails if another device already edited that entry. Insufficient balances and the existing wallet cap apply to the reversal.
- Transfer reversal would require funds to still exist in the destination wallet and headroom in the original source wallet. Adjustment reversal would require an explicit policy for applying a historical delta after later changes. Transfers retain their current editing flow, and adjustments retain their established wallet workflow.
- The owner approved excluding both entries from cash flow, counts, and balance trends in every Analytics period. Logs and exports preserve both IDs and the audit sequence. Current wallet balances include every committed ledger effect.
- Reversal receipts use a new operation ID. Recovery reads the persisted canonical intent and retries the same ID. An authoritative existing receipt confirms success without a second write.

## Coverage and remaining verification

| Area | Evidence and remaining cases |
| --- | --- |
| Financial validation | Existing tests cover blank and malformed amounts, exact paise, transfer bounds and directions, wallet caps and stale edits. New tests cover spent credits, a full wallet when returning a debit, rejected edits after reversal, one-paise ledger operations, and random sequences checked against independent balances. |
| Auth and account isolation | Existing widget, mock, Rules and integration fixtures cover malformed credentials, onboarding, password reset, account switching and local clearing. Real email delivery, token expiry or revocation, and physical-device transfer remain release smoke tests. |
| Network and lifecycle | The recovery suite injects response loss, pending-record corruption and clock changes. The Android Firebase fixture exercises the native encrypted retry store. Production quota exhaustion and unsupported-device backup behavior require separate isolated test arrangements. |
| Reporting and history | Tests cover India midnight, month and year boundaries, old and new periods, equal timestamps and bounded pagination. New year-end coverage excludes a reversed pair from both periods. Logs detail tests verify the preview, reciprocal references and read-only status after reversal. |
| Export and UI | Existing coverage includes CSV, JSON, 10,000 records, size and range failures, file-picker cancellation, wrong passphrases, corruption, keyboard behavior and accessibility scaling. A new mock test verifies reversal references, rejects damaged links, and independently reconciles the encrypted backup payload. Third-party document providers, physical-device accessibility and long-duration resource profiling remain separate checks. |

## Verification results

- Dart formatting and Flutter static analysis passed.
- All 108 Flutter tests passed, including the existing 1,600-operation journal and a new 600-operation reversal journal.
- All 22 Firestore Rules tests passed on the local emulator. The suite verifies the exact inverse, immutable links, owner isolation, duplicate reversal rejection, and serialized edit-versus-reversal outcomes.
- The Android Firebase integration passed on a disposable Pixel AVD against the Auth and Firestore emulators. It exercised Home Undo, a committed reversal followed by a simulated lost response, replay from the Android encrypted retry store, and subsequent backup reconciliation.
- The Android process-restart fixture used the `TRACKX_TEST_REVERSAL_RESTART` option with `--no-uninstall`. After a force-stop and install over the existing Testing app, the app reopened on the pending reversal despite Settings being the last selected tab. Selecting **Check transaction status** confirmed the prior commit and removed just that account’s pending record. The other test account's older record stayed intact.
- Both Android mock tests passed on the disposable Pixel AVD. They cover native authenticated encryption and tamper rejection, plus app navigation, offline mock operations, persistence, and account isolation.
- Archive verification passed for 42 legacy APKs, four Testing APKs, and two signed Production APKs.
- Verification used repository fixtures and the isolated demo project. Production data and deployment approvals were outside the verification scope.

## Rollout

Reversal support is additive for existing data. Older clients can fail to decode the new entry kind once the first reversal exists. Use the matched APK and Rules, upgrade devices sharing the ledger before recording reversals, and keep an Undo-aware rollback build. Production deployment, signed physical-device App Check, and any future expansion to transfer or adjustment reversals require separate approval. [Release runbook](../RELEASE.md)
