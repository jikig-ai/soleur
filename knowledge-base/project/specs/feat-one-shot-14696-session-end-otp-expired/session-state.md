# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-25-fix-session-end-otp-expired-unsaved-git-data-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14696-session-end-otp-expired-20261225T210817Z

run_health_dir: .soleur/runs/feat-one-shot-14696-session-end-otp-expired-20261225T210817Z

### Errors
- One dev measurement hit the Supabase per-IP verify limit and measured nothing; re-run after a wait gave a clean result.
- Three CTO rulings (marker timing, erasure tombstone, ADR scope) were replaced after reviewers found new code evidence.
- Narrowed steps: deepen-plan ran five focused reviewers, not the whole catalogue; the community functional-overlap search was not run.

### Decisions
- Requests on one server share a single remint when the cached token is stale or denied.
- mintFounderJwt retries once with a fresh link on otp_expired, after 250 to 750 ms.
- The session-end save retries a failed mint after about 1 s and 4 s and pages only on final failure.
- Guards: shutdown fails waiting saves at once, a save stops if its workspace is erased while it runs, the mint checks the token's sub, and a late lease release no longer ends a newer chat's lease.
- Tests use a deterministic one-token fake; no cross-server lock.

### Components Invoked
- soleur:plan, soleur:gdpr-gate, soleur:plan-review, soleur:deepen-plan; CTO, CPO and CLO agents; nine research and review agents.

cto_spawns=0 (main context; the planning subagent's CTO rulings are in decision-challenges.md)

## Work Phase

### Failing run (AC9)
`main` source plus an inert stub of the two new exports, 4 test files: 20 failed on an assertion, 16 passed.
- 1. a stale cache with 3 concurrent callers generates one link and all 3 resolve
- 2. a denied cached token with 3 concurrent callers generates one link and nobody gets the denied client
- 6. a shared remint that fails rejects every waiting caller after one link, and the next call mints again
- 3. resolves on the second attempt, after the wait, with the intent row written before each link
- 4. rejects with jwt_mint after exactly 2 links when both tokens were replaced
- 5. keeps one 429 budget across both attempts
- 5. generates no second link when the second intent row cannot be written
- 7. never returns another user's token, and forgets the cached email
- release() leaves the row alone while another handle here holds the same lease; the last one frees it
- 8. a cold cache and one replaced token: the save completes, with one membership check and no page
- 9. a stale cache and a concurrent repo lookup share one link; both succeed
- 10. a mint that fails twice: the save waits, checks again and completes, and never writes a marker
- 11. a mint that always fails: 3 checks, then the marker, one page and one report
- 15. a user who is gone (the intent row is refused (23503)): refused as a non-member, no retry, marker or page
- 15. a user who is gone (the email lookup answers user_not_found): refused as a non-member, no retry, marker or page
- 13. marks and pages only the save whose mint had already failed, once
- 13. a marked save that still completes clears its marker
- 16a. a tombstone that appears while the save is queued stops it before the store repository is created
- 16b. a tombstone that appears during the wait: the save fails without writing a marker
- the boot callback calls logGitDataHostKeyPinAtStartup exactly once

The controls passed: 12 (4 cases), 14, 16c, "any other error" of 5 and the case-only `sub` of 7.

### Differences from the plan
- `tenant-jwt-refresh.test.ts` needed no edit: its second user already sets the matching `sub`.
- Added one log line, op `git-data-user-gone`: a missing user found by the email lookup would otherwise leave no trace.

### Checks
- The 10 test files of AC10: 262 of 262 pass at `e9a088f28f`. Typecheck and lint pass.
- `preflight-discoverability-test`: 178 of 179 pass; G1 went over bun's 5 s limit on the loaded machine and passes with a longer limit.
- Affected gate: stopped at its 40-minute limit with tests left over, so CI's full battery at ready is the authoritative run.
- Its one red, `scratch-residue`, is a time cap on `ship-unpushed-commits-gate.test.sh`, which passes alone (279 of 279, 142 s). Not touched by this branch.
- GDPR gate: no changed path matches the canonical regex, so it was skipped. The CLO agent ruled on the erasure gap at plan time.

### Follow-up issues
#14711 (erasure race, due 2027-01-25), #14712, #14713, #14714, #14715, and a comment on #14619.

## Operator Constraints

- constraint: Way back 14398 is open and green, merge only on my typed go.
- constraint: Hold 14414.
- constraint: 9051 is still wanted, so its leftover test-database rows stay.
- constraint: One epic step per session, this session is 14696 only.
