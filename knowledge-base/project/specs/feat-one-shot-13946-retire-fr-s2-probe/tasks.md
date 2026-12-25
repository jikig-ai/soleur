---
lane: cross-domain
issue: 13946
plan: knowledge-base/project/plans/2026-12-25-chore-retire-fr-s2-probe-plan.md
---

# Tasks: retire the FR-S2 probe (#13946 PR 2)

The plan holds the exact text, commands and expected values. Rulings are in `decision-challenges.md`.

## 1. Commit A: delete the probe, move TR4

- [x] 1.1 Write the Guard 1 rows in `plugins/soleur/test/workflow-environment-binders.test.ts` and see them fail
- [x] 1.2 Move the scanner and allowlist there as `binderFindings`; type `jobs` and `job` as `unknown` (TS-8); use the finding strings and the `tsc` command of the plan
- [x] 1.3 Remove scanner, allowlist and TR4 test from `terraform-target-parity.test.ts`; `TEST_FLOOR` 599 with a history line
- [x] 1.4 Delete the workflow, both scripts and the suite
- [x] 1.5 `git add` the new file, then regenerate: shard tables, fixture-relative baseline, kb-consumers baseline
- [x] 1.6 Edit by hand: workflow-consumer census (three rows), `PJ_TRIPLES` and its exempt row, `S4_SCRIPT_MANIFEST`
- [x] 1.7 Reword comments: `egress-chain-measure.yml`, `scheduled-egress-injector-watch.test.sh`

## 2. Commit B: small fixes

- [x] 2.1 TS-7: write the test, then `unparsedUnroutedEntries` in `sentry-cron-monitor-routing-parity.test.ts`
- [x] 2.2 Runbook: missing-field exception and lookup
- [x] 2.3 Learning (commit count and session error 8) and the review bullet

## 3. Commit C: destroy the environment

- [ ] 3.1 Delete `fr-s2-probe-environment.tf`; keep both `-target` lines
- [ ] 3.2 Add both addresses to `INTENDED_DESTROYS` with the "404 first" comment
- [ ] 3.3 Remove the remaining `fr_s2_probe` pins from the parity test; `TEST_FLOOR` 595

## 4. Verify

- [ ] 4.1 AC1 to AC8 and AC11, the affected gate, and CI's required `test` check on the pushed head
- [ ] 4.2 AC9: the PR's Terraform plan comment names both addresses as destroyed; read it again for the archive commit

## 5. Ship (two operator goes)

- [ ] 5.1 Merge freeze in `session-state.md` lifted (read it before archiving); review done; both holds in the PR body as standing; archive commit pushed, CI green, no probe run open
- [ ] 5.2 Go 1: `retire`; read back zero secrets (AC10)
- [ ] 5.3 Create commit D locally and run its fix-round review there, which adds the empty commit T; show both addresses, the merge block and the SHAs of D and T
- [ ] 5.4 Go 2: push D and T, evidence comment with `head=T`, CI green, full enqueue read, merge block unchanged; read AC11 again

## 6. After the merge

- [ ] 6.1 AC12 and AC13; the fork still reads `true`
- [ ] 6.2 Issue notes on #13946, #14393, #14394 and #14436 (AC14); close none of them
