# Architecture

The SwiftUI app uses Core Motion for sensor readings, SwiftData for local persistence and Swift Charts for history. Supabase handles optional accounts and shared group data.

```text
Core Motion -> interval snapshot -> local save -> consented outbox -> group rankings
CSV import  -> local history
```

The demo scheme uses an in-memory store and has no cloud client. The live app scopes sensor callbacks to the current account, session and refresh cycle.

## Measurement and storage

- `AppModel` owns the foreground sensor/session lifecycle. Scope includes local owner, installation, session UUID and refresh generation. A source/account/interval change stops and invalidates old work.
- `CoreMotionStepProvider` is the only production sensor. `PedometerCallbacks` creates explicitly Sendable handlers in nonisolated factories, preventing Swift 6 from inheriting the provider's MainActor requirement for callbacks invoked on Core Motion's background queue. The handlers extract primitive counts/dates before crossing actors: queries resume a checked continuation, and live readings explicitly hop to MainActor. Query time and measured-through time stay separate.
- `DayBoundaryService` uses a Gregorian Calendar in an explicit IANA zone; Monday week start and 23/25-hour DST days are tested. Seven-day sensor retention is a rolling duration, separate from calendar-day arithmetic.
- `StepRepository` saves one absolute snapshot per owner/source/timezone/**exact interval**. Newer downward corrections are accepted. Successful zero is a value; missing is absence; failed reads keep saved data. An unchanged re-query advances local query-order metadata without generating a new upload revision.
- `GoalService` snapshots targets from onboarding onward. It fills elapsed goal days before accepting today's change. It never assigns goals before onboarding.

## Accounts and synchronization

- `SocialModel` owns authentication and profile operations; `GroupRepository` exposes group/member/ranking operations. `ScopedBackend` pins each operation's bearer token to its initiating account after SDK refresh; a later login cannot retarget it. Sessions and source proofs use AfterFirstUnlockThisDeviceOnly Keychain storage.
- `PendingStepSync` and per-snapshot acknowledgment receipts persist in SwiftData. Sensor save precedes queueing. Owner-scoped cached group/source metadata lets offline queries preserve group-timezone windows. Old/mismatched acknowledgments cannot delete newer writes. Permanent rejections remain visible and non-retryable; transient failures retain payloads with exponential jittered backoff.
- A cancellable two-second foreground loop checks calendar rollover/permission changes and queries only today's exact interval, with one poll in flight per generation. The live stream starts before historical backfill and remains open through these polls. Sensor callbacks publish actual absolute totals immediately; no interpolated counts. Background/inactive transitions stop the stream and invalidate pending work; callbacks check owner/source/session/generation, interval and foreground state. Failed live streams retry on the next poll. A separate 15-second task checks for cloud work, still throttled by SyncCoordinator to at most once per minute; slow network work cannot delay the local polling loop. Connectivity restoration and explicit refresh also attempt sync. Background transition uses a bounded UIApplication background task for saved uploads only; it promises no ongoing background delivery.
- `PrimarySource` is registered server-side with an account-bound random proof, not just a client UUID. Other phones view only. Replacement immediately revokes the old source; the new epoch begins the next midnight separately for every group timezone. Old day totals are preserved and transition coverage is marked incomplete.
- Postgres functions authorize every group operation. Profile RLS uses a nonrecursive definer helper for current peers; private settings stay separate. No direct source, membership or step-table writes are granted. All privileged routines use an empty search_path and restricted execution grants.
- Server snapshots are keyed by membership/date and constrained to registered source/revision. Duplicate/older writes change neither total nor measured/received freshness. Rank is computed from the latest accepted snapshots with competition ties; missing rows remain null/unranked and coverage is explicit.
- Invite codes contain 144 random bits; only SHA-256 hashes persist. Failed attempts return errors instead of rolling back rate counters. Group/user locks enforce limits transactionally.
- PhotosPicker supplies user-selected images only. ImageIO bounds decoding, UIKit square-crops/resizes to 512px, and JPEG re-encoding discards original metadata. Private Storage allows owners/current peers; paths are flat and owner-scoped. Orphan cleanup marks/locks candidates so a profile cannot repoint to an object already claimed for deletion.
- Account deletion verifies the authenticated Supabase user and matching Apple subject, exchanges fresh Apple authorization, stores only an AES-GCM encrypted revocation token in a private job, revokes with Apple, removes Storage bytes, then deletes Auth/cascaded data. Maintenance retries durable jobs; no app-held service key.
