# TrackX — Multiple Digital Wallets Architecture

## 1. Overview & Owner Decisions

TrackX extends its dual-balance model (**Cash** + **Digital**) to optionally support up to **five active Digital wallets** (maximum **six active wallets** total, including Cash) without breaking single-wallet simplicity or legacy `schemaVersion: 1` compatibility.

- **Decision A1 (Home Layout)**:
  - Single active Digital wallet (`digitalWallets.length == 1`): Preserves the existing Cash + Digital card pair (showing the custom Digital name if renamed).
  - Multiple Digital wallets (`2..5` active): Keeps the Hero Total + 2-column **Cash** and **Combined Digital** cards on top, followed by a compact 2-column grid of individual Digital wallets plus a **Manage** shortcut to [`ManageWalletsPage`](../lib/features/wallets/manage_wallets_page.dart).
- **Decision A2 (Migration & Rollout)**:
  - Untouched accounts remain at `schemaVersion: 1`.
  - Lazy upgrade (`schemaVersion: 1 -> 2`) executes automatically on the first multi-wallet action (`add`, `rename`, `customize`, `reorder`, or `archive`).
- **Decision A3 (Reminder Scheduling)**:
  - Custom & SIP reminders extend TrackX's native Android alarm/notification engine rather than introducing third-party polling or scheduling plugins.

## 2. Wallet Identity & Storage Schema

Defined in [`lib/features/wallets/wallets.dart`](../lib/features/wallets/wallets.dart) and decoded in [`lib/data/firebase_wallet_codec.dart`](../lib/data/firebase_wallet_codec.dart):

- **Cash wallet**: Fixed canonical ID `'cash'`. Always active; cannot be archived or deleted.
- **Primary legacy Digital wallet**: Canonical ID `'digital'`, defaulting to `'Digital'` (renamable without changing its ID).
- **Additional Digital wallets**: Stable immutable IDs matching `^dw_[0-9a-f]{12}$` (e.g. `dw_9f1a2b3c4d5e`).
- **Caps & Validation**:
  - Minimum 1 active Digital wallet; maximum 5 active Digital wallets (`maxActiveDigitalWallets = 5`).
  - Maximum 6 active total wallets including Cash (`maxTotalActiveWallets = 6`).
  - Integer paise invariant: `0 <= balancePaise <= 999999999999` (`maxWalletPaise`); `digitalPaise == sum(activeDigitalBalances)` at all times in `schemaVersion: 2`.
  - Unique trimmed non-empty names up to 32 characters without control characters.

### Firestore Paths

- `users/{uid}/wallets/current`:
  - `schemaVersion`: `1` (legacy single Digital) or `2` (multi-wallet).
  - `cashPaise`, `digitalPaise` (sum of active Digital balances), `revision`, `lastOperationId`.
  - When `schemaVersion == 2`:
    - `digitalOrder`: ordered `List<String>` of `1..5` active Digital IDs.
    - `digitalWallets`: map of `walletId -> { id, name, balancePaise, icon, color, createdAt, updatedAt }`.
- `users/{uid}/archivedWallets/{walletId}`:
  - Bounded archived wallet metadata (`archived: true`, `balancePaise: 0`, `archivedAt`, `updatedAt`).
- `users/{uid}/walletOps/{operationId}`:
  - Immutable wallet lifecycle audit receipts (`migrate_v2`, `wallet_add`, `wallet_update`, `wallet_reorder`, `wallet_archive`, `wallet_restore`).
- `users/{uid}/transactions/{entryId}` & `users/{uid}/operations/{operationId}`:
  - Store `wallet` (immutable `walletId`), optional `destination` (`destinationId`), and when `schemaVersion >= 2`, historical display snapshots `walletNameSnapshot` / `destinationNameSnapshot` alongside optional `reminderId` / `reminderOccurrenceKey`.

## 3. Ledger Integrity & Operations

- **Opening Balances**: Creating a new wallet defaults to `0` paise; any nonzero opening balance atomically increments both the new wallet's balance and `digitalPaise`, while creating a legitimate `EntryKind.adjustment` ledger entry (`adjustmentDirection: 1`) and `operations/{operationId}` receipt linked to the `wallet_add` `walletOps` receipt.
- **Transfers**: Supports `Cash <-> Digital`, `Digital -> Cash`, and `Digital <-> Digital` transfers (`EntryKind.transfer`) while enforcing source balance sufficiency, destination headroom (`<= maxWalletPaise`), `source != destination`, and excluding transfers from Income/Expense cash-flow totals.
- **Archival & Restore**:
  - Archival requires zero remaining balance (`balancePaise == 0`), at least one active Digital wallet remaining, and no unpaused active custom reminders referencing that wallet (`ManageWalletsPage` offers direct balance transfer and reminder pause/reassign guidance).
  - Historical transactions, analytics, and receipts referencing archived wallets retain full identity via `archivedWallets` and transaction name snapshots.
  - Restoring an archived wallet enforces the 5-active-Digital cap in both client code and Firestore Security Rules.
