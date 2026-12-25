---
lane: cross-domain
plan: knowledge-base/project/plans/2026-12-23-feat-claude-cli-sdk-2-1-354-pins-plan.md
issue: 14551
---

# Tasks: Claude Code CLI 2.1.354 and Agent SDK 0.3.354

The plan holds the detail and the pass conditions. `Ref #14551`, never `Closes`. The repository is public: task 1 is only ever "open" or "finished" here.

## 1. Group A, first and blocking

- [x] 1.1 (1b.1) Settings precedence on both pins, run by the lead. Follow the publication rule in the plan. Finished 2026-12-24.

## 2. Stub commit

- [x] 2.1 `anthropic-stub.ts`: record method, path and body; configurable token usage. Move the `model-tiers.test.ts` regex with it.

## 3. Group B, measurements (parallel after 3.1; results go to `pr-evidence.md`)

- [x] 3.1 (1b.3) Name the invocation without the selector variable; report any `--args`
- [x] 3.2 (1b.2) Changelog, four readers; hits equal rows (the last row closed together with 1.1)
- [x] 3.3 (1b.4) Approval cards on both pins: the read-only set and the must-ask set
- [x] 3.4 (1b.4) Compaction threshold on both pins; cost per warm turn and per cold resume

## 3b. Changes the measurements asked for (added 2026-12-23)

- [x] 3b.1 (1b.12) `worktree-manager.sh`: read-only probe, marker, `adopt`, existing worktrees, cleanup, gitignore; tests first
- [x] 3b.2 (1b.12) `EnterWorktree`/`ExitWorktree` validator in the callback and a deny-only hook; support list; resume hint; telemetry
- [x] 3b.3 (1b.12) Skills and ADR-099 addendum
- [x] 3b.4 (1b.12) Acceptance test with the real CLI on both pins
- [x] 3b.5 (1b.13) Subagent limit of 20 in both environments, model for the two one-shots, heartbeat tests and comment

## 4. Group C, model guards

- [x] 4.1 (1b.5) Synthetic mutation rows first, then the rewritten Guards 4 to 6; delete the row and alias scanners in the same commit
- [x] 4.2 (1b.5) `[2b]` in `audit-models.sh`, its test, and two passages in `SKILL.md`

## 5. Group D, harnesses and capture

- [x] 5.1 Wrapper, installer, local runner, wrapper test with census, both workflows
- [x] 5.2 Move the harness sites in the plan's table; each finds its own command in its log
- [x] 5.3 Plugin-root probe fails when it captured nothing
- [x] 5.4 Limit the capture harnesses to the scripted command and remove the real `bwrap` before a model turn
- [x] 5.5 New capture file with two recorders; capture on 0.3.321; add its path to both trigger lists
- [x] 5.6 Delete the builder-tail, mount and bridge scanners, each with its replacement
- [x] 5.7 Network-cache harness: overlay first, `shim-ran`, two controls; rehearse on 0.3.353 from a clean worktree

## 6. Group E, deploy gate and runbook

- [x] 6.1 (1b.9) Tests for armed and disarmed, each verdict class, aliased ledger, failed ledger write
- [x] 6.2 (1b.9) Gate code, two fields on the smoke row, page and email text, contract script, `deploy-status-debugging.md`, ADR-079
- [ ] 6.3 (1b.9) Body of #10548 and the text of its script
- [x] 6.4 (1b.11) `canary-probe-set.md`, `betterstack-log-query.md`, `betterstack-logs-alerts.tf`

## 7. Group F, small changes

- [x] 7.1 (1b.10) Pause code on two frames; pause text; schema test
- [x] 7.2 (1b.11) `web-bash-synthetic.test.sh`, `issue-alerts.tf`, `heartbeat-manifest.ts`, archived notes

## 8. Evidence on the old pins

- [x] 8.1 Push; dispatch `ci.yml` on the branch; record URL and commit
- [x] 8.2 Dispatch `main-health-monitor.yml` with `dry_run=true`; record the URL

## 9. Group G, pins (one commit; only when 1.1 is finished and 8.1 is green)

- [x] 9.1 (1b.7) Four manifests, both lockfiles, lockfile proof with signatures, image hash check
- [x] 9.2 (1b.7) Version-bound literals and the sweep; `npm ci` in both directories

## 10. Group H, re-measure

- [ ] 10.1 (1b.8a) The check table, on the installed packages; also needless Bash prompts (changelog 2.1.354, line 94)
- [x] 10.2 If it is before 2026-12-24 18:19:03 UTC: write the resume state and stop
- [x] 10.3 (1b.8b) Network-cache re-measure; `MEASURED_BASELINE`; ADR-278 addendum
- [ ] 10.4 (1b.8c) ADR amendments; `sdk-bump-verified:` commit
- [x] 10.5 (1b.8d) Rollback message and rehearsal

## 11. Merge and after

- [ ] 11.1 Affected test gate locally; CI's required `test` check on the pushed head
- [ ] 11.2 Read back the live PR body: override heading, evidence, `Ref #14551`
- [ ] 11.3 Both "Operator Holds" lines cleared; no auto-merge before that
- [ ] 11.4 Script hash, smoke rows and runtime rows for both hosts; must-ask probe; marketplace canary; comment on #14551
