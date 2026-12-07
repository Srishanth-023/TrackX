# TrackX — Custom & SIP Recurring Financial Reminders

## 1. Domain Model & Schedule Calculation

Implemented in [`lib/features/reminders/reminders.dart`](../lib/features/reminders/reminders.dart):

- **Supported Categories**: `SIP investment`, `Recurring stocks`, `Mutual funds`, `EMI payment`, `Insurance premium`, `Rent`, `Subscription`, `Other deduction`.
- **Recurrence Frequencies**:
  - `once` (one-time)
  - `daily`, `weekly`, `monthly`, `yearly`
  - `customDays` (every N days), `customMonths` (every N months)
- **Date & Time Determinism**:
  - All occurrence keys (`YYYY-MM-DD`) and trigger timestamps resolve in **Asia/Kolkata** via [`reportingTime`](../lib/core/reporting_time.dart).
  - Days 29, 30, and 31 on monthly/yearly/custom-month schedules expose an explicit **`MonthEndPolicy`**:
    - `lastValidDay`: Fires on the last valid day of shorter months (including Feb 29 on leap years and Feb 28 in non-leap years).
    - `skip`: Skips months that do not contain that calendar day.
  - Optional `endDay` stops future occurrence generation; `advanceDays` (`0, 1, 2, 3, 7`) schedules an optional advance alert prior to the due date.

## 2. Persistence & Double-Record Prevention

- **Reminder definitions**: `users/{uid}/reminders/{reminderId}` (up to `50` per account, validated by [`FirebaseReminderRepository`](../lib/data/firebase_reminder_repository.dart) and [`firestore.rules`](../firestore.rules)).
- **Occurrence tracking**: `users/{uid}/reminderOccurrences/{reminderId}_{occurrenceKey}`:
  - Tracks per-occurrence states (`upcoming`, `due`, `snoozed`, `recorded`, `skipped`, `missed`, `pendingVerification`).
  - When a user confirms a prefilled debit via [`LedgerDialog`](../lib/features/ledger/ledger_dialog.dart), the atomic ledger transaction verifies the occurrence doc does not already exist in a terminal `recorded`/`skipped` state before claiming it (`state: 'recorded'`, linking `entryId`, `operationId`, `recordedAmountPaise`). Duplicate attempts fail safely without double-debiting.
  - **Reversal Safety**: Reversing a recorded reminder debit preserves the reminder and its linked `reminderOccurrences` doc with `reversedByEntryId`, displaying `"Recorded · Debit reversed"` rather than silently erasing audit history.
- **No Auto-Debit Guarantee**: Background alarms and reminder actions NEVER mutate wallet balances. Tapping `"Record debit"` always opens TrackX into Home with a confirmation dialog (`LedgerDialog`).

## 3. Native Android Offline Alarm Engine

Implemented in [`TrackXCustomReminders.kt`](../android/app/src/main/kotlin/com/srishanth/trackx/TrackXCustomReminders.kt), [`MainActivity.kt`](../android/app/src/main/kotlin/com/srishanth/trackx/MainActivity.kt), and [`lib/features/reminders/reminder_scheduler.dart`](../lib/features/reminders/reminder_scheduler.dart):

- Registered channel: `custom_reminders` (`IMPORTANCE_HIGH`, `"SIP & custom reminders"`).
- `AlarmManager.setAndAllowWhileIdle` schedules up to upcoming + snoozed + advance triggers per active (non-paused) reminder completely offline without background Firestore reads or polling.
- Re-syncs automatically across `BOOT_COMPLETED`, `MY_PACKAGE_REPLACED`, `TIME_SET`, and `TIMEZONE_CHANGED`.
- Respects master `enabled`, `details` privacy hiding (omitting amounts and wallet names by default unless explicitly enabled), `private` lockscreen redaction, and account sign-out cleanup (`clearCustomReminders`).
- Notification tray actions: **Record debit** (deep-links with prefill for manual confirmation), **Remind 1h** (schedules +1h offline snooze and queues sync action), and **Skip** (queues skip sync action for Firestore persistence on next open).
