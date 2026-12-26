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

- ci-is-the-gate: CI is the gate for the full battery only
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
