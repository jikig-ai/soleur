# Decisions: #14696, session-end save lost to `otp_expired`

Evidence for every row is in the plan: `knowledge-base/project/plans/2026-12-25-fix-session-end-otp-expired-unsaved-git-data-plan.md`.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| D1 share one remint per server when the cached token is stale or denied | technical | Ruled by CTO agent, 2026-12-25: confirm, as a loop that repeats the deny probe and freshness check on every joined entry, with no await between the last comparison and `cache.set` - it is the measured same-process cause, and a joiner that skipped the probe could return a revoked token |
| D2 one mint retry on `otp_expired` | technical | Ruled by CTO agent, 2026-12-25: confirm, with one 429 budget shared by both links and a separate debounce class for the retry warning - unshared budgets allow 8 verifies per mint against a limited number per server address. Dissent: the retry narrows the cross-server collision without removing it; the structural fix is a mint that does not use the shared link token |
| D2b re-read the email uncached before the second link | technical | Ruled by CTO agent, 2026-12-25: drop it and repeat the intent upsert on every attempt, with a test that a failing second upsert makes no second link - the foreign key in migration 049 already blocks an erased user |
| D3 keep work safe while the save is retried (third ruling; it replaces a marker before the wait and a registry of every save) | technical | Ruled by CTO agent, 2026-12-25: no interim marker; at SIGTERM, only saves whose first mint already failed get their marker and page at once - that is today's behaviour for them, while marking every open save would keep a full copy and email on ordinary deploys |
| D4 test level | technical | Ruled by CTO agent, 2026-12-25: deterministic unit fake only, with a control that fails on the unchanged code - a live test spends the shared verify budget and proves the vendor's behaviour, not ours |
| D5 decision records | technical | Ruled by CTO agent, 2026-12-25: amend ADR-033 (runtime JWT) and ADR-068 (one line, the lease release is now conditional), no ADR-348 change and no cross-server lock - a lock adds a dependency to every mint and still cannot order user sign-ins |
| D6 storage card stuck after a retried save | technical | Ruled by CTO agent, 2026-12-25: dropped, no card change - without an interim marker the card only ever shows a final state |
| D7 late lease release while a newer chat holds the same lease | technical | Ruled by CTO agent, 2026-12-25: fix here inside `release()`, no migration; file it separately if it grows beyond that - the release matches on a generation that a same-server acquire keeps, so it ends the live session's lease |
| D8 erasure while a save is running | technical | Ruled by CTO agent, 2026-12-25: treat a missing user as non-member, and stop on a workspace tombstone only if it appeared since the save started - a failed deletion leaves a tombstone on a live user, whose saves must go on |
| D9 which failed mints the save retries | technical | Ruled by CTO agent, 2026-12-25: every `jwt_mint` except `over_request_rate_limit` and 23503, after 1 s and 4 s with 25% jitter - a wasted retry costs about 5 s, a missed transient error loses the save |
| D10 compare the token's `sub` with the requested user | technical | Ruled by CTO agent, 2026-12-25: include here, evict the cached email and throw `jwt_mint` on a mismatch - nothing compares them today and the failure would be access to another account |
| L1 ship while a save can still re-create an erased store | operator (legal-risk) | Ruled by CLO agent, 2026-12-25: ship with the residual if the tombstone baseline is read once at the start, it is re-checked immediately before provisioning, the P1 follow-up due 2027-01-25 names both open cases, and the PR does not claim the same server is fully covered - ending a live user's saves would lose their data |
| Milestone of #14696 | operator (priority) | CPO agent suggests moving it from "Post-MVP / Later" to Phase 4 because the threshold is a single-user incident; not changed by this plan |
