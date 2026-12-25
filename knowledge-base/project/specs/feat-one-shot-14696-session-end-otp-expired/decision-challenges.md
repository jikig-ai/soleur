# Decisions: #14696, session-end save lost to `otp_expired`

Evidence for every row is in the plan: `knowledge-base/project/plans/2026-12-25-fix-session-end-otp-expired-unsaved-git-data-plan.md`.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| D1 share one remint per server when the cached token is stale or denied | technical | Ruled by CTO agent, 2026-12-25: confirm, as a loop that repeats the deny probe and freshness check on every joined entry, with no await between the last comparison and `cache.set` - it is the measured same-process cause, and a joiner that skipped the probe could return a revoked token |
| D2 one mint retry on `otp_expired` | technical | Ruled by CTO agent, 2026-12-25: confirm, with one 429 budget shared by both links and a separate debounce class for the retry warning - unshared budgets allow 8 verifies per mint against about 30 per 5 minutes per server address. Dissent: the retry narrows the cross-server collision without removing it; the structural fix is a mint that does not use the shared link token |
| D2b re-read the email uncached before the second link | technical | Ruled by CTO agent, 2026-12-25: drop it and repeat the intent upsert on every attempt, with a test that a failing second upsert makes no second link - the foreign key in migration 049 already blocks an erased user |
| D3 keep work safe while the save is retried (replaces the first ruling, which wrote the marker before the wait) | technical | Ruled by CTO agent, 2026-12-25: no interim marker; register each save until it settles, and on SIGTERM write a marker for each one synchronously with one warning and no page - the handler never awaits saves and its drain starts new ones, and an early marker showed a wrong card and prompt line |
| D4 test level | technical | Ruled by CTO agent, 2026-12-25: deterministic unit fake only, with a control that fails on the unchanged code - a live test spends the shared verify budget and proves the vendor's behaviour, not ours |
| D5 decision records | technical | Ruled by CTO agent, 2026-12-25: amend ADR-033 (runtime JWT), ADR-348 (unpaged shutdown marker) and ADR-068 (one line, the lease release is now conditional), no cross-server lock - a lock adds a dependency to every mint and still cannot order user sign-ins |
| D6 storage card stuck after a retried save | technical | Ruled by CTO agent, 2026-12-25: dropped, no card change - without an interim marker the card only ever shows a final state |
| D7 late lease release while a newer chat holds the same lease | technical | Ruled by CTO agent, 2026-12-25: fix here inside `release()`, no migration; file it separately if it grows beyond that - the release matches on a generation that a same-server acquire keeps, so it ends the live session's lease |
| D8 erasure while a save is running | technical | Ruled by CTO agent, 2026-12-25: treat intent upsert code 23503 as non-member, and check the existing workspace tombstone before writing a marker and before provisioning - the signal already exists and an erased id never returns |
| D9 which failed mints the save retries | technical | Ruled by CTO agent, 2026-12-25: every `jwt_mint` except `over_request_rate_limit` and 23503, after 1 s and 4 s with 25% jitter - a wasted retry costs about 5 s, a missed transient error loses the save |
| L1 ship while a save on the other server can still re-create an erased store | operator (legal-risk) | Ruled by CLO agent, 2026-12-25: ship with the residual if the tombstone check sits immediately before provisioning and the follow-up is P1, due 2027-01-25 - the race already exists and the retry adds seconds, but nothing would find a re-created store |
| Milestone of #14696 | operator (priority) | CPO agent suggests moving it from "Post-MVP / Later" to Phase 4 because the threshold is a single-user incident; not changed by this plan |
