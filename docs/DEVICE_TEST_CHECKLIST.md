# Two-device acceptance tests

Run these checks against a dedicated test deployment. Leave each item open until verified on hardware.

## Setup

- [ ] Configure signing and Sign in with Apple for the app identifier.
- [ ] Install the live build on two iPhones with different accounts.
- [ ] Apply all migrations and deploy both Edge Functions.
- [ ] Configure the Apple provider and verify revocation with a test account.
- [ ] Configure the maintenance secrets and verify scheduled cleanup.

## Phone steps and local history
- [ ] Record device model, OS, home timezone, app build, phone placement and test interval.
- [ ] First launch: pick positive personal goal and fixed IANA timezone; explain then grant Motion & Fitness.
- [ ] Compare displayed count with the same CMPedometer query interval, not Health's merged count.
- [ ] Keep Today open for a counted walk: real totals advance automatically without tapping or pulling to refresh; record observed sensor latency.
- [ ] Leave Today open stationary: repeated two-second polls never add the same cumulative reading twice. Check energy use during an extended session.
- [ ] Double-tap Today: confetti replays without changing steps/revision or the automatic milestone receipt; check Reduce Motion.
- [ ] Import an older CSV through Files, relaunch and view History → All; reimport leaves totals unchanged and no upload is queued. Recover recent phone history separately.
- [ ] Reach 10k/20k/30k real daily steps: respective green/blue/purple confetti appears once per tier, remains tappable, and does not replay after reopening Today or the app. Check the still banner with Reduce Motion and the VoiceOver announcement.
- [ ] Walk carrying the phone while app is locked/closed. Reopen and retrieve intervening steps.
- [ ] Reopen ten times: cumulative totals do not multiply.
- [ ] Stationary successful zero displays as zero; unsupported/denied/restricted show distinct explanations.
- [ ] Deny/revoke permission in Settings; saved values remain and are labeled unavailable/stale. Regrant and recover.
- [ ] Airplane mode: personal history and goal editing work. Restore connectivity and sync pending snapshots.
- [ ] Relaunch after days away: available recent history is saved; unrecoverable gaps are honest.
- [ ] Stay open across home midnight and significant clock/timezone changes; home timezone remains fixed.
- [ ] Edit today's goal: older completed-day targets stay unchanged. Before-onboarding dates have no goal.
- [ ] Goal chart: imported days use the current comparison goal without writing historical targets; stored targets remain authoritative. Check the 10k line, under-goal colors, streak brackets/current/best, gaps and midnight rollover.

## Two people, two real phones
- [ ] Each person signs in, separately consents to cloud use, sets name and photo; initials fallback/removal work.
- [ ] Group owner adds/renames the group and sets/replaces/removes its picture; another member can view it, unrelated users cannot.
- [ ] Weekly individual charts agree with server rank totals after refresh; blank/partial days remain honest.
- [ ] Account A creates a private group; A shares its code through the system share sheet.
- [ ] B previews code, reads sharing terms, explicitly joins. Duplicate redemption keeps one membership.
- [ ] Both phones record distinct real readings; synchronize; both see the same server leaderboard.
- [ ] Repeated uploads/retries leave absolute scores unchanged. Newer downward corrections are accepted.
- [ ] Today and Monday-based This Week use the group's fixed timezone; different-timezone groups query different intervals.
- [ ] Ties share competition rank; personal goal changes cannot improve group rank.
- [ ] Unsynced members have no fabricated score/rank; weekly missing/partial days are visible.
- [ ] Friend freshness reflects measured-through time, not the time of a replayed request.
- [ ] A third unrelated real account cannot read group/member/profile/avatar data through direct APIs.
- [ ] Leave/remove membership: future reads and queued uploads fail, shared steps disappear, other groups remain intact.
- [ ] Rotate/revoke invites: old codes fail; owner must delete owned group before leaving.

## Identity, replacement and lifecycle
- [ ] Sign out during an in-flight query/upload; sign in to another account. No local/history/outbox leakage.
- [ ] Explicit guest-history association works; declining keeps guest records separate.
- [ ] Sign the same account into a second iPhone: it is view-only until explicit replacement.
- [ ] Replacement revokes old source immediately, preserves prior scores, marks transition partial, and starts new measurements only at next midnight in each group timezone.
- [ ] Delete account using fresh Apple authorization: Apple revocation, avatar bytes, Auth user, settings, memberships, snapshots and owned groups are removed.
- [ ] Interrupt deletion after revocation/storage cleanup; scheduled retry finishes without requiring a deleted account to sign back in.
- [ ] Verify local erase/keep choice and export before deletion. Retained records stay hidden under the old account identity.
- [ ] Exercise actual 30-day retention and orphan cleanup schedules on a non-production hosted test project.

## Accessibility / release gates
- [ ] VoiceOver on a real iPhone, largest Dynamic Type, Increase Contrast, dark mode, Reduce Motion and small-screen scrolling.
- [ ] Energy/foreground behavior: no GPS/raw sampling/fake background workout; no per-step HTTP uploads.
- [ ] Publish real privacy/support pages, accurate privacy declarations, reviewer access and SDK privacy review before distribution.
- [ ] Before broader social distribution: filtering, reporting, blocking, operator review/contact, and community terms. These are deferred release gates, not claimed complete in this closed POC.

Completion requires the two-real-iPhone scenario above. Current status: implementation and local verification delivered; POC acceptance not yet complete.
