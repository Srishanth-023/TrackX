# Firebase Spark quota handling

The Firestore free quota for the eligible database includes 50,000 document reads, 20,000 writes and 20,000 deletes per day, and 1 GiB stored data. Daily quotas reset around midnight Pacific time. Firestore can return `RESOURCE_EXHAUSTED` for quota or other capacity limits. The SDK error alone does not identify which limit triggered it. Check the Firebase Console Usage tab and Cloud quota metrics before deciding how long to wait. Firebase Authentication has separate request and abuse limits. [Firestore usage and limits](https://firebase.google.com/docs/firestore/quotas) · [Firestore errors](https://docs.cloud.google.com/firestore/native/docs/use-rest-api#section-6) · [Authentication limits](https://firebase.google.com/docs/auth/limits)

## Behavior in TrackX

- Firestore resource exhaustion and request throttling pause new requests to the same database for about a minute with a small jitter. A retry after the pause makes a fresh request. The app does not poll during cooldown.
- Retry-safe reads use the shared three-attempt limit with exponential delay and jitter for transient service, network, contention and deadline failures. Permission, session and configuration errors use separate messages. Authentication throttling remains in the sign-in/reset flow.
- Home can show its last confirmed balances. Analytics can show the last loaded report for the selected period, and Logs can retain entries already loaded for the selected range. Each labels stale data and provides a refresh action. These snapshots are scoped to the current account and held in memory, so a cold launch may have no financial snapshot to show. The device Settings and appearance remain available during profile bootstrap recovery.
- Pending financial changes retain their original operation ID and input. Use **Check transaction status** when the service is available. The Firestore transaction checks its immutable receipt and the wallet revision before applying a mutation. A quota response or deadline never confirms the mutation or triggers an application-layer blind replay. [Firestore transaction contention](https://firebase.google.com/docs/firestore/transaction-data-contention)
- Logs still fetch 25 entries per page. Analytics pages bounded queries and cancels stale report loads between page requests. Reports and backups require server data, and exports do not finish from an incomplete scan. No Firestore snapshot listeners were added. Debug breadcrumbs record only coarse failure categories. Usage and billing figures come from Firebase metrics.

## Recovery

If the console confirms the daily request quota was reached, wait for the reset and refresh once. Reconcile any pending operation before entering it again. If usage is below the allowance, check Firebase service status, device connectivity and the specific error message.

If storage remains at its limit, waiting for a daily request reset will not free storage. Review the console metrics, preserve the ledger, and retain a verified encrypted backup if Firebase still permits the required reads. Any storage or index change needs separate review for risk to existing data and queries. TrackX stays on Spark and does not enable billing or delete financial history to recover.
