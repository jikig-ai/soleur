# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-31-chore-factory-runner-a1-access-stage-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14503-a1-access-stage-20261231T093710Z
- cto_spawns=1 in the main context (review findings), and 3 rulings inside the planning agent

run_health_dir: .soleur/runs/feat-one-shot-14503-a1-access-stage-20261231T093710Z

### Errors

- The prepared patch comment named the tfvars file and failed one row of pr-plan-inert-tfvars.test.sh; corrected in a1-v2.patch.
- runner-scripts.test.sh was cut off by a time limit in planning (235 rows passed, 0 failed); it must run in full.

### Decisions

- Only Apply 0 is a hold of this PR; the PR stays a draft until Apply 0 is verified.
- The `steady` plan always runs just before the merge; the tree diff is an early warning (T3, amended in review).
- PR 15026 must not merge between this merge and the end of the A1 apply.

### Components Invoked

- soleur:plan, soleur:deepen-plan, soleur:engineering:cto, architecture-strategist, code-simplicity-reviewer, learnings-researcher

## Operator Constraints

- constraint: 14503 holds stand, prepare and verify only. No terraform apply, no plan against real state, no Hetzner resources and no Doppler secret reads without my explicit per-command go.
- constraint: A Doppler probe uses an invalid token against a non-existent name.
- constraint: the machine is contended. CI is the gate for the full battery only, the pre-ready checks, the ratchet lane and its workflow suites still run locally, systemd-run, 2 cores, 4 GB.
- constraint: Start the lane only when the load is below 16, one lane at a time. Never drop a test to save time.
- constraint: CI pins Terraform 1.10.5.
- constraint: Review-Evidence in the machine format, review seats run no gh, doppler or ssh.
- constraint: Technical forks go to soleur:engineering:cto.
- constraint: If a PR leaves the merge queue, check whether it merged or failed before reporting progress.
- ci-is-the-gate: CI is the gate for the full battery only

## Review Phase

- Panel head: 3e323a7fd585763a6dd7a4cdc174d11d3e7fa4ad. Class non-code, tier none (source: plan), design-risk no. 7 of 7 seats returned, and the guard canary was denied.
- dedup: 14 raw → 11 unique. Structural-cause roll-up: CQ-1, PRS-1, PRS-2 and S1 are one gap (the tests pin committed values that the baseline does not set).

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| CQ-1 (P2), PRS-1 (P2), PRS-2 (P3), S1 (P3) | tests pin the committed type, location and generation | code-quality-analyst, pattern-recognition-specialist, code-simplicity-reviewer | review fixes (plan text, R1); the code change goes to the rehearsal PR |
| CQ-2 (P2) | the cure of a capacity FAIL sits in a PR that cannot merge | code-quality-analyst | review fixes (plan and runbook, R2) |
| ARCH-1 (P2) | the restore recovery is prescribed after a partial A1 | architecture-strategist | review fixes (plan, R4) |
| ARCH-2 (P3) | the capacity reading can be old | architecture-strategist | review fixes (plan, R2) |
| ARCH-3 (P3) | the live heartbeat is first checked after the merge | architecture-strategist | review fixes (plan, R5) |
| S2 (P3) | the tree diff competes with the runbook's `steady` rule | code-simplicity-reviewer | review fixes (plan, T3 amended) |
| CQ-3 (P3) | the hold line omits the preflight | code-quality-analyst | review fixes (plan) |
| CQ-4 (P3) | two texts disagree on `runner-scripts.test.sh` | code-quality-analyst | review fixes (plan, tasks); the suite ran in full: 535 passed |
| CQ-5 (P3) | lifetime of the result file | code-quality-analyst | review fixes (plan) |
| SEC-1 (P3, pre-existing) | the Access policy check is not closed | security-sentinel | the rehearsal PR (R6), recorded on #14503 |
| SEC-2 (P3) | a session path in the plan | security-sentinel | review fixes (plan) |

HIST-1 and HIST-2 were requests to confirm GitHub facts. Confirmed on 2026-12-31: #14530 merged on 2026-12-22, and #15026 is an open draft that changes both Worker bundles.

CI at the panel head: `deploy-script-tests (1/4)` is red for two suites that also fail on other branches: `git-data-runcmd-rehearsal.test.sh` (#15045, a date that expired on 2026-12-31) and `web-hosts-generic.test.sh` (#14969, PR #15044). `test` is red because the PR is a draft ("full battery owed at ready").

### Fix round 1

- Range 3e323a7fd5..ba493d3940. 5 of 5 seats returned: 0 P1, 0 P2, 9 unique P3. All P1 and P2 findings of the panel are closed.
- Fixed in the next commit: a missing result file does not prove that no A1 apply started (SEC-4, F4, FR1-PRS-4, FR1-1); the runbook recovery had no limit (FR1-PRS-1); a go sentence for every live command (SEC-3); two stale plan rows (FR1-PRS-2, FR1-PRS-3); other refusals of `steady` (FR1-3); duplicates of the capacity rule and of condition 5 cut (F2, F3, F5).
- Not changed: F1 asked to cut the tree diff. T3 as amended keeps it as an early warning, because it is the only check between the merge and the A1 apply that needs no go.
- Heartbeat evidence: the `scheduled-terraform-drift.yml` run of 2026-12-31 06:00 UTC printed `SOLEUR_HEARTBEAT_RECONCILE_OK surface=heartbeats checked=23 live=23`.

### Verification pass

- One fresh seat read 3e323a7fd5..24996b1382: 0 P1, 0 P2, 3 P3. Every P1 and P2 of the panel is closed, or deferred by a ruling (R1, R6).
- VER-1, VER-2 and VER-3 are not fixed here: a fix after this pass owes a new class panel. VER-1 and VER-2 (runbook §3.0 and §2.2 item 2) go to the token-rehearsal PR, which edits the same runbook, and are posted on #14503, so that they are known before the A1 commands run. VER-3 (the plan's list of runbook edits omits §3.0) is recorded here only.

## QA and Compound

- QA: skipped, the plan has no Test Scenarios. AC1 to AC3 were measured again on 5a2b0514f2 and hold; no file under `apps/` changed since the tested head 3e323a7fd5.
- Learning: `knowledge-base/project/learnings/2026-12-31-a-merge-condition-of-a-held-pr-had-a-fix-that-could-not-merge.md`. Its line for `plan-sharp-edges.md` goes to the token-rehearsal PR, because AC1 allows no other file here.
- The plan and spec are NOT archived yet: the PR is held for Apply 0, and ship reads `decision-challenges.md`. Archive them in ship, before the merge.

## Resume, 2026-12-31 evening

- Rebased from 3c6a71fdf8 (base 242eedf6a5) onto `main` a4e8de6ded, without a conflict, so the commit ids above this section are the ones from before the rebase. The replayed head was 5f686d5bd9 (from 3c6a71fdf8).
- PR 15077 (merged, 49d3a6eca7) changed the committed type to `cpx12`. The runbook's §2.2 item 2 no longer names `cpx12` as the fallback, and its sentence on the committed type now has a date.
- The review evidence of 5a2b0514f2 does not cover this head: the arm check needs its head as an ancestor. A new review is due before ready.
- The third preflight (21:30 UTC) failed on `Tunnel Edit answered 403` only. The owner then had Cloudflare Tunnel Write added to the token, and the fourth (22:22 UTC) passed, with `cpx12 available at hel1`: that reading of merge condition 2 is valid until 2027-01-01 22:22 UTC.
- Apply 0 ended `exit=0` at 22:48 UTC on app tree 76ff69cfdb7ada0b56840fe48c7b3cc1daa2024b and was verified at 22:53 UTC. All on #14503.
- PR 15099 (the date fix for #15045) must merge before this PR is synced with `main` for ready, or `deploy-script-tests` stays red here.
- Still to do: the new review, the sync with `main`, conditions 3 (`steady`, its own go), 4 and 5 just before the merge.

### Second review, head dd2899ec9b

- 6 of 6 seats returned: 0 P1, 1 P2, 12 unique P3. Seats: git-history-analyzer, pattern-recognition-specialist, security-sentinel, code-quality-analyst, test-design-reviewer, code-simplicity-reviewer.
- Structural-cause roll-up: most P3 are one gap (text that still described the time before Apply 0).

| raw finding | canonical defect key | reporting seat(s) | disposition |
|---|---|---|---|
| CQ-6 (P2) | conditions 2 and 3 name no checkout, and the refusal reads as "merge first" | code-quality-analyst | fixed in the plan and the PR body |
| PRC-1, S1, CQ-10 (P3) | "#15026 merges before Apply 0" is past | pattern, simplicity, code-quality | fixed |
| PRC-2, S2, S3 (P3) | leftovers of the removed hold | pattern, simplicity | fixed |
| PRC-3 (P3) | tasks omit the sync after PR 15099 | pattern | fixed |
| CQ-7, CQ-8, CQ-9, CQ-12 (P3) | fail actions missing in conditions 2 to 5 | code-quality | fixed |
| TD-1 (P3) | the PR body says that all three test files failed | test-design | fixed in the PR body |
| H-1 (P3) | the Apply 0 tree is the one of `main` a4e8de6ded, not of this branch | git-history | recorded here |
| S4, S5, CQ-11 (P3), and the null baseline of two tokens (TD, optional) | runbook §2.2 and §3.0 wording; `runner-stages` baseline | simplicity, code-quality, test-design | the token-rehearsal PR, recorded on #14503 |
