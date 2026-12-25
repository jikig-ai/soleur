# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-25-chore-retire-fr-s2-probe-plan.md
- Status: complete
- Plan artifact: complete (selector=branch)
- cto_spawns=2 (technical-ruling gate, REVIEW-4 and REVIEW-5; review dissents CS-1, STR-1, ARCH-2)

run_health_dir: .soleur/runs/feat-one-shot-13946-retire-fr-s2-probe-20261225T104902Z

### Errors

- A scratch terraform apply was refused by the repository hook; nothing ran. The prevent_destroy claim rests on HashiCorp docs.
- Plan review and deepening shared one reduced panel. The census check timed out at 58 s and is owed under AC5.

### Decisions

- Destroy the environment and policy in this PR, in a separate revertible commit; both -target lines stay until it returns 404.
- TR4 moves to workflow-environment-binders.test.ts at zero binders, with the deleted suite's mutation rows.
- TS-7 is fixed in the live unroutedEntries; the original function never reached main.
- retire runs late from origin/main's copy; the ack commit is pushed only on the operator's merge go.

### Components Invoked

- soleur:plan, soleur:deepen-plan, soleur:engineering:cto, four review agents

## Merge freeze (peer request)

- Received 2026-12-25T11:09Z from the peer session "Admin Server/Bastion Epic" (it reports owner approval; not confirmed in this session). Covers about 5 hours, or until that session says it is over.
- Reason: the live SSH jump switch in PR 14397 and its way back, PR 14398 (epic 9421).
- Until lifted: no merge to main, no arming of auto-merge, no dispatch of apply-web-platform-infra, apply-deploy-pipeline-fix or cutover workflows.
- Still allowed: coding, pushes, PR checks.
- Before arming a merge: check whether the freeze was lifted.

## Operator Constraints

- constraint: retire the FR-S2 probe, the admission check from PR 14634 is live

## Work Phase

- Commits A, B and C are pushed. AC1 to AC8 hold at 16698b70d2.
- Affected gate at 16698b70d2: NOT passed. The 2400 s budget expired (`reason=failed-before-budget`) on a contended host; 366 suites never ran and are owed to CI's full battery at ready.
- Its one red, `tests/scripts/scratch-residue`, is the open flake #14644: the leaf `ship-unpushed-commits-gate.test.sh` hits its time limit under load. Alone it passes 279 of 279, in 223 s against 57 s recorded. The diff does not touch it.
- Run by hand and green: every suite of AC5, the argv-bearer sweep (831 of 831) included.
- CI on the draft: `test` is red by design ("full battery owed at ready").
- The Terraform plan comment at 16698b70d2 has a "will be destroyed" line for each of the two addresses. AC9 is read again for the archive commit.

## Review Phase

- Panel: 13 of 13 seats at 64d26958e8 (class code, tier none from the plan, design-risk no). P1 0, P2 2, P3 about 15 after dedup.
- Structural cause: the binder test's checks were narrower than its header (STR-1, STR-3, SEC-2, CQ-5, TD-2; STR-2 and TD-1 for the file read). The structural-enumeration seat found it.
- Coverage consult: three classes added after checking each one (the lookup reads another endpoint than the check, no revert order after the merge, no live record of the kept fork).
- Found while fixing: Sentry answers 410 to events queries without a dataset. Five runbook queries now pass `dataset=errors`; #14247 had missed them.
- Rulings: CS-1-r, STR-1-r, ARCH-2-r. CTO spawns are used up (2 of 2).
- Dropped: git-history F1 was wrong (both rows are in the new test). PERF-2 (parity file about 1% under its size limit) predates this PR, which improves it. STR-4 goes to the #14436 note.
- Kept against CS-5: "two of them empty" in the review reference, because the #13946 line asks for it.
- Fix round 1: 11 of 11 seats at 0daa622ca7, P1 0, P2 0, seven P3s after dedup; all first-panel findings closed.
- Fixed after round 1: rows for comments and allowlisted files, a message on the directory check, recovery and re-read text in the plan, the dataset rule in `followthrough-convention.md`, and the event list in the broker runbook (Sentry returns at most ten events a page and ignores `per_page`, so the command now takes a time window).
- Not changed: FR-CS-1 (the #13946 line asks for the newest-event command), FR-CS-2 (the filter stays, with a message), FR-STR-1 (YAML escapes are named in the test header as not seen), the snippet in the learning of 2026-10-29 (a dated record; the convention that links to it has the rule).
- Verification pass at 5196b703d7: P1 0, P2 0, two P3s on plan wording (V-1, V-2). Their corrected text goes into the #13946 note, not into a commit.
- Lead gate: time budget ran out at 172 of 479 suites; four red tests, none from this PR (#14699). Ratchet lane 19 of 20 pass, one timed out here and on main.
- Trailers: ddccadefd5 (panel 13/13), 4a16cd0000 (fix round 12/12).

## QA and Compound

- QA: unit and integration scenarios pass. The live checks (AC10, AC12, AC13) wait for the two goes and the merge.
- Compound: learning of 2026-12-25 and one bullet in the review reference. Issues #14699 and #14700.
- Archival of this folder is left to ship, after its last live read.
- The merge freeze ended at 14:08 UTC (message of the session that asked for it).
