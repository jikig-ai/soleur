# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-26-fix-egress-session-rows-hang-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14571-session-rows-hang-20261226T140746Z

### Errors

- None blocking. Reduced deepen passes fitting a three-file fix. Runner process-group sharing unproven until commit A's CI run.

### Decisions

- Commit A (start lines, timeout -k 10 480, 12 min step limit) must finish its CI run before commit B is pushed.
- Commit B removes the untyped mint stub cast and adds signalPid at the three kill sites. No new vitest (CTO ruling).
- Workflow paths add server/approval/canonical.ts and tools.ts, not github-app.ts (CTO ruling).
- Green means all 27 rows report verdict=pass.

### Components Invoked

- soleur:plan, soleur:plan-review, soleur:deepen-plan; soleur:engineering:cto

run_health_dir: .soleur/runs/feat-one-shot-14571-session-rows-hang-20261226T140746Z

## Operator Constraints

- ci-is-the-gate: shall we rely on CI given the machine is contended?
- constraint: the pre-ready checks, the ratchet lane and its selected workflow-consumer suites still run
- constraint: the broker flag stays off everywhere
- constraint: Ask me before any production write other than the merge itself
- constraint: Use Ref, not Closes, for 11637 and 13946
- constraint: a longer limit or a skipped row is not a fix
- constraint: The host has 16 cores and is shared with other sessions

## Work Phase

- Commit A `7be1abce4f`, run 51963071206: red, `SESSION_ROW_START row=hook-hung-watchdog` has no verdict, rc 137 after 4 s.
- Commit B `8a85954637`, run 51963704815: green, 27 rows `verdict=pass`, 69 s.
- `release-fetch-preflight` failed once on run 51963071206 (HTTP 503 while fetching the cosign public key) and passed on the next run.
- The required `test` check is red on the draft by design ("draft: full battery owed at ready"). It is owed at ready.
- Commit B was pushed after the `session-rows` job of run 51963071206 ended but before the whole run did, so `runner-build` was cancelled there. The row evidence is not affected.

## Review Phase

- cto_spawns=2 (rows B-r and E, then the overlap vehicle row, of decision-challenges.md).
- Panel at `aba85b71b0`: 9 of 9 seats plus one coverage consult. 0 P1, 2 P2, the rest P3.
- Run 51965865570 at that head: green, 27 rows `verdict=pass`, 71 s.
- Fixed in the review commit: an empty or incomplete row list no longer exits 0; a live chain whose processes were not found is an error, not a pass; results are written after each row; a second outer `timeout`; comment and failure-text corrections.
- Closed without a change: the cast in `test/egress-chain.test.ts` (its arguments are pinned by an assertion), a regression test for the wrapper line (ruling A), and the scanner's dynamic-regexp finding (its input is a two-value literal type).
- Ratchet lane on the tree before the review commit: `verdict=UNMEASURED`, one timeout (`workflow-consumers`, load 64 on 16 cores), nothing red. This is not a pass.
- 2026-12-26: the operator asked to rely on CI because the host is contended. Local suites stop. The lane still runs once on the head being readied, because ship's ready gate needs its PASS.
- Fix round 1 at `071914cc1d`: 8 of 8 seats, 0 P1, 0 P2, 8 distinct P3, all fixed. The outer `timeout` of ruling B-r got a 20 s kill delay instead of 10 s, so the inner one acts first on a TERM.
- Verification pass at `adc94a8622`: 1 seat, all 15 findings closed, nothing new.
- QA skipped by its own rule: the plan has no `## Test Scenarios`. The live `session-rows` run is the end-to-end check.
- Compound: one learning (test-failures, 2026-12-26) and one constitution rule on cast stubs. The rule went to the constitution and not to a plugin skill, because this PR may only change the three harness files and `knowledge-base/` (AC5). Archival waits for ship, which still reads this directory.
