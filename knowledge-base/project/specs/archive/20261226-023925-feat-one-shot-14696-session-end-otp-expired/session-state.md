# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/archive/20261226-023925-2026-12-25-fix-session-end-otp-expired-unsaved-git-data-plan.md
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

cto_spawns=1 (first panel) (one agent, asked again once on a dissent; main context, review rulings of 2026-12-26; the planning subagent's CTO rulings are in decision-challenges.md)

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

## Review Phase

Panel at `394af8fba1`: 15 of 15 seats returned, 0 P1. A coverage consult added one finding. The CTO agent ruled 14 forks and the CLO agent one (rows R1 to R5.10 and L2 of `decision-challenges.md`).

### Dedup ledger

| Raw findings | Canonical defect | Seats | Fix |
|---|---|---|---|
| PR-1, NX-1 | K1 token cache per bundle, so one server still voids its own token | pattern-recognition, nextjs | R1, inline |
| PR-2, NX-2, NX-3 | K2 save and lease state per bundle | pattern-recognition, nextjs | R2, inline |
| DI-1, UI-1, CQ1, AS-1, AS-2, SEC-5, TS-1, S-6, F4 | K3 the shutdown registry covers the wrong part of a save | data-integrity, user-impact, code-quality, architecture, security, typescript, simplicity, test-design | R3, inline |
| PERF-1, PERF-4 | K4 no deadline on a mint | performance | R4 and R4b, inline |
| CQ2, SEC-1, PERF-5 | K5 the intent-row comment names a hook that is no longer live | code-quality, security, performance | inline |
| F1, SEC-4 | K6 no test for a denied shared remint | test-design, security | inline |
| F2, F3, F5, F6 | K7 missing tests: `sub` on the retry, erasure then a good mint, the 4 s wait, link failures | test-design | inline |
| OBS-1, AN-1, AN-3, OBS-4 | K8 AC13 query and observability rows | observability, agent-native | inline (plan) |
| OBS-2, PR-7 | K9 the outage runbook does not explain a shutdown page | observability, pattern-recognition | R5.5, inline |
| UI-2 | K10 a crash while a save waits | user-impact | R5.2, inline |
| OBS-5 | K11 a failed tombstone read can end a live user's save | observability | R5.7 and L2, inline |
| TS-2, DI-3, AS-3, CQ4 | K12 release while a sibling acquire is in flight | typescript, data-integrity, architecture, code-quality | R5.1, stated |
| AS-4, PERF-2, PERF-3 | K13 the retry holds the turn and spends verifies | architecture, performance | R5.8, accepted |
| DI-2 | K14 marker for a member removed in the same second | data-integrity | R5.3, accepted |
| S-1, S-2, S-3, S-4, S-5, S-7, PR-8, CQ7 | K15 retry code can be smaller | simplicity, pattern-recognition, code-quality | R5.9, inline |
| PR-4, OBS-7 | K16 rate limit and missing-jti failures without a name | pattern-recognition, observability | inline |
| PR-5, TS-3, TS-4, UI-3 | K17 small code points: id case, null payload, parameter type, check order | pattern-recognition, typescript, user-impact | inline |
| SEC-3, OBS-3 | K18 no security tag on a wrong `sub` | security, observability | R5.6, inline |
| OBS-6, AS-6 | K19 the shutdown count includes unmarked saves | observability, architecture | inline |
| PR-6, HG-1, HG-2, AS-5, CQ3, CQ5, CQ6, CQ8 | K20 comments, ADRs and PR text | pattern-recognition, git-history, architecture, code-quality | inline |
| consult, PR-3, SEC-2 | K21 a mint or its retry voids an emailed code; stale address | consult, pattern-recognition, security | R5.10; #14714 updated |
| DI-4, AN-2 | K22 residuals of an aborted deletion and of a prompt built during the wait | data-integrity, agent-native | #14712 and #14715 updated |
| F7 | K23 the fake ignores intent rows | test-design | rejected: the live hook (079) does not read them either |
| F8, F9 | K24 test placement and numbered titles | test-design | declined: the numbers map to the plan's scenarios |

dedup: 58 -> 24. Structural roll-up: K1 and K2 are one cause (module state in two bundles); K3, K10 and K19 are one cause (what "waiting" means at process end).

Found by the lead while fixing: `sentry-git-data-unavailable-alert-op-contract.test.ts` counts the paging call sites and had been red since `e9a088f28f`. Fixed; it now also counts the callers of the once-per-save wrapper.

### Checks of the review fixes
- 25 mutants of the fixes (before R4b), one test file each: 25 killed.
- Every unit and repo-wide test file that touches the changed modules: 202 files, 3,975 tests pass. 14 of them timed out while the machine was overloaded (load 55 to 73) and passed in a second run of their 10 files.
- Typecheck and lint: 0 errors.
- R4b on dissent: the simplicity reviewer refused to co-sign a filing for the two unbounded lookups, and the CTO agent agreed. Fixed here, nothing filed.

## Fix Round 1 (2026-12-26)

16 seats, report-only, over `394af8fba1..0ee511ac23`: no P1, 4 distinct P2, the rest P3. Every first-round finding is closed, superseded by a ruling, or listed below.

| Raw findings | Canonical defect | Fix |
|---|---|---|
| DI-5, FQ4 | L1 (P2) a queued save, or one whose failed push is being re-checked, dies at shutdown with no marker or page | R3b, inline, 6 tests |
| AN-4, FX-1, FX-2, FX-3, AN-5, AN-6, GH-2 | L2 (P2) runbook and AC13 miss or misname events | inline |
| G1, PERF-6, FQ3, AS2-2 | L3 (P2) no test for an abandoned mint's second link; it still retried a 429 | inline, 2 tests |
| G2, PR2-2 | L4 (P2) no test that both bundles share the push chain | inline, 1 test |
| M6 | L5 no test that both bundles share the email cache | inline, 1 test |
| DI-6 | L6 a carried-over tombstone can stop a live save | R6, #14712 |
| DI-7 | L7 the marker window for a removed member is minutes, not a second | R7 and L3, #14711, Article 30 register |
| DI-8, AS2-1, FQ1, FS-4 | L8 log text and ADR-068 promise too much at shutdown | R8, inline |
| UI-4, UI-5, PERF-7 | L9 plan impact and risk text | inline |
| FS-1, FS-2, FS-3, FS-5, PR2-3, TS-6, FQ6, HG-1 | L10 smaller code, comments and one ADR sentence | inline |

Declined: SEC-6 (an abandoned mint can cache an old address: the `sub` check refuses the token and evicts it). GH-1 (the case-insensitive id match closes first-round PR-5). GH-3 (follows R2 and R3). FS-6 and TS-5 (the older lease call sites are out of scope, and both callers pass a query). TS-7, FQ2, FQ5, NF-1 (no reachable failure). PR2-1 and FX-4 predate this change: the comment on the success-marker cap, and the crash report's `fatal` tag.

Mutants of this round: 10 of 10 killed (one survived until the "refused to a non-member is forgotten" test was added).

cto_spawns=2 (the same agent, resumed for R3b and R6 to R8). One CLO spawn for L3.

### Verification pass (one seat, `a72226ce71`): 0 P1, 0 P2, 5 P3

| Finding | Fix |
|---|---|
| CI check `lint-bot-statuses` red: three rows of `decision-challenges.md` read as a human-run infra step | reworded |
| V-1 an abandoned mint could send one more verify and report a retry that never happened | inline, 1 new test and 1 stronger one, 2 mutants killed |
| V-2 the Article 30 entry named too many saves, and one exception of two | inline, text from the CLO agent; #14711 names both |
| V-3 the runbook's shutdown match could catch a tester with a real storage failure | inline |
| V-4 the `created_at` note for #14619 | already in the comment on #14619; no change |
| V-5 plan scenario 13 | inline |

`fix-round-cap: escalate escalations=0 cap=2 source=tally shas= post_cap=0`: these fixes come after the verification pass, so the class panel reads them.

The affected-test run on `a72226ce71` was stopped at 96 of 353 suites, none failed, because this commit replaced that tree.

### Escalated panel (15 of 15 seats, `fa2b8be46e`): 0 P1, 1 P2, the rest P3

| Raw findings | Canonical defect | Fix |
|---|---|---|
| AN-7, AN-8 | M1 (P2, older than this PR) the outage runbook matched two hashes that can never be equal | inline |
| SEC-7 | M2 (older) a refused intent row logged a deleted user's raw id | inline, test |
| SEC-8, PERF-8, NX-4, AS3-1, CQE-1, TS-8, UI-9, TD-3, ESC-OBS-1 | M3 a replaced token just before the deadline was reported as retried | inline, test; the late row is in the plan |
| ESC-OBS-2 | M4 a mint that stopped itself at the deadline could report nothing | inline, test |
| TD-1, TD-2, TD-4 | M5 two rules without a test, one test that took others down | inline |
| UI-6, UI-7, UI-8, AS3-2, PR3-1, ESC-OBS-3, CQE-2 | M6 plan, ADR-068, PR body and comments | inline; `failWaitingSavesForShutdown` keeps its name, which the register and issues cite |
| DI-9 | M7 the Article 30 entry left out `overlay-pending` | inline, text from the CLO agent; #14711 updated |

Mutants of this commit: 5 of 5 killed.

Declined: HIST-1 (later rulings widened D5) and HIST-2 (same as FQ5). The filing gate refused two issues for M1 to M5 because the fixes are small, so they are in this PR.

### Second escalated panel (15 of 15 seats, `7782a3432c`): 0 P1, 0 P2, 2 P3

- AS4-1, CQF-1, UI-10 and DI-10 are one defect: the new ADR-068 sentence said an erased workspace's save never pages and never provisions. Fixed inline.
- HIST-3 (the shutdown sends no page for an erased workspace, R5.4 leaves the page) is declined: R5.4 covers a failed push or queue wait, a storage signal. A save stopped by the end of the process says nothing about storage.
- `fix-round-cap: capped escalations=2 cap=2 source=tally shas=8007a27a48,56b696df06 post_cap=0`, so the ADR fix gets one verification seat.
- That seat (`46a97dac60`, 0/0/1) found VF-1: the new sentence had lost "while it runs". Fixed; the same seat checks the fix.

## Operator Constraints

- constraint: Way back 14398 is open and green, merge only on my typed go.
- constraint: Hold 14414.
- constraint: 9051 is still wanted, so its leftover test-database rows stay.
- constraint: One epic step per session, this session is 14696 only.

## Ship Phase 5.5 (2026-12-26)
- Counsel review: the CLO agent discharged #14696; audit in `knowledge-base/legal/audits/2026-12-counsel-review-14696.md`.
- Advisor check: two possible gaps, both dismissed by reading the code. `writeGitDataMarker` catches its own errors, so one failed marker cannot stop the shutdown loop. The other two places that throw `GitDataAuthorizationError` are the restore fetch and the export fetch, not the save.
- Net issue flow: +5, overridden with one reason per issue in the PR body. #14718 carries the priority question for the owner.
- Post-incident report: not required. The scan of the PR body and plan found no signal; the two failed saves were our own check sessions for #12867, and the working copies stayed on the servers.
