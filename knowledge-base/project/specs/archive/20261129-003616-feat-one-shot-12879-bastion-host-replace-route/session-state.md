# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-11-28-feat-bastion-host-replace-route-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-12879-bastion-host-replace-route-20261128T101017Z
- cto_spawns=2 (2nd: review-phase rulings Q-R1..Q-R10)

### Errors

- First gh issue create blocked by a hook (variable body-file path); recovered with a literal path.
- Chained sleep waits blocked; recovered with Monitor.
- lint-encryption-posture.py does not accept a plan path; skipped.

### Decisions

- Route lives in a new reusable workflow bastion-host-replace.yml with a thin caller job; apply workflow ends at or under 488,000 bytes (CTO Q4/Q4b, first slice of #8385).
- Three sources must agree on the server id (dispatch input, Hetzner API, state), plus NIC and firewall-attachment pins; per-address allowed-action table.
- Pre-apply bastion ids are never powered off on cancel or failed apply, on both routes; replace plan JSON holding the host private key is written umask 077, masked, never printed, deleted always.
- Shared birth/replace checks move to bastion-gate-common.sh in their own commit; birth suite mutation count stays 11.
- PR uses Ref for #12879, #9421 and #12008; #12879 closes after the post-merge plan_only run passes.

### Components Invoked

- soleur:plan, soleur:plan-review, soleur:deepen-plan, soleur:engineering:cto, review and research agents.

## Operator Constraints

- constraint: never SSH
- constraint: never read a live secret
- constraint: use Ref, never Closes, for 12008 and 9421
- constraint: no production dispatch without the owners typed go naming the exact command
- constraint: end with Needs-you and a resume prompt

## Work Phase

- Status: complete (implementation by one delegated agent, lead verified)
- Affected gate: rc=1 under contention (load 27). Own defect fixed: missing weight row for the new suite. Isolated re-runs green: tmp-purge, check-deps-adapter-drift, ci-head-verdict, lint-orphan-test-suites rows 19-40, decide-boundary, c4-render-argv-fixture, sandbox-wrapped-command-runtime, compound-promote-create-persist. redirect-tombstones and roster-entry-gate were red because the shared repo had been made shallow (tracked class 8607); unshallowed, both green. pencil-adapter-stub-repl two-sessions hang is tracked in 12853. approval-guard1-mutation timed out at 580s under load (UNRESOLVED, contention); CI required test context is the merge gate.
- Apply workflow bytes: 487285 after the first rebase, 487032 after the final main merge (2313cdcb1f)

## Review Phase

- Status: complete. Panel 9/9 (design pass 2, panel 7), tier none. Trailers af4de716d9 (Reviewed-Coverage full 9/9) and f6c4248997 (fix round full 4/4, range dbdf69153d..c45b5c187f).
- CTO rulings Q-R1..Q-R10 recorded in decision-challenges.md (the 2nd and last CTO spawn).
- Fix rounds: 2, then one verification seat. Its two P2 survivors were siblings of round 2, so the class was closed and the suite's residuals stated (commit f914b39541); the lead verified with 2 sandboxed mutants, both RED. No third seat round at that point.
- Filed #13127 (not-ready comment target off epic #9421). Updated the #9421 checklist; carry-overs on #13113; gate note on #12867.
- Known: the shared .git/config has core.hooksPath=/dev/null (since 2026-10-08 at the latest; not set by this session). Lints run by hand: lint-infra-no-human-steps, markdownlint, shellcheck, actionlint.
- Pre-existing wontfix: raw dispatch input echoed into ::error:: in other apply-workflow routes.
- Correction (2026-11-28): a third fix round was owed the full-class escalation, and the f6c4248997 trailer's
  "full 4/4 ..c45b5c187f" covered f914b39541, which no seat had read. The escalation panel (6 seats: security,
  test-design, code-quality, architecture, pattern, git-history) ran on 182d12a8a9 and found two P1s (the replace arm
  refused every healthy bastion; a failed replace could not be recovered) and the P2s fixed in 182d12a8a9..dc338421fb.
  One security verification seat on dc338421fb: 10 closed, 4 residual, 0 open, no new P1/P2.
- Q-R1/Q-R2 were amended by the lead on measurement (provider source and real plans), not by a CTO ruling: the CTO spawn
  cap was spent.
- Unresolved locally, left to CI: test-argv-bearer-sweep.sh (806 rows ok, timed out at 500 s under load);
  `--print-selection` for the two new edges (verified by the fixing agent, not by the verifier).

## Ship Phase

- The bastion was born on 2026-11-28 (run 46196464336) by another session, before this PR merged and before #12942. The ADR-327, C4 and runbook sentences that denied it were corrected here; #13140 owns the runbook `State` line and the cost ledgers.
- The plan's "every push apply fails" is stale: push apply 46165910913 (19bd251d05) succeeded on 2026-11-28, so the merge of this PR runs a real per-merge apply (the bastion addresses are excluded from it).
- The advisor consult found one gap: `bastion_replace_next_dispatch` printed a command when the API showed a server and state held none. Fixed with two rows (both RED before the fix).
- `Ref #12879`, not a closing keyword (Q6, AC12).
