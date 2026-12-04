# Tasks: feat-one-shot-12867-bastion-heartbeat-grace-480

Plan: `knowledge-base/project/plans/2026-12-04-infra-bastion-heartbeat-grace-480-plan.md`.
Ref #12867, Ref #9421, never Closes. Draft PR #13540.

## 1. Setup

- [x] 1.1 Read the plan's Files to Edit, Guard Contract and Acceptance Criteria. Read
  `decision-challenges.md`, rulings T1-T7 and R1.

## 2. Core implementation

- [x] 2.1 RED: in `apps/web-platform/infra/uptime-alerts.tf`, set `grace     = 480` only. Confirm that
  `bastion.test.sh` fails with "the grace mutation did not land" and that the parity suite fails with
  `heartbeat grace reads ["480"], want 1200`.
- [x] 2.2 `bastion.test.sh`:
  - [x] 2.2.1 the comment at :1014-1016 says `360 < 480`;
  - [x] 2.2.2 the mutation from-text becomes `grace     = 480`;
  - [x] 2.2.3 add the `grace = 360` boundary row through `hbr_src`, with a comment on why equality is
    unsafe.
- [x] 2.3 `plugins/soleur/test/terraform-target-parity.test.ts`: set `BASTION_HB_PINS.grace` to `"480"`,
  and set both `10 grace` rows to from-text `"= 480\n"`.
- [x] 2.4 Run Guard 1 row 5 by hand, as the plan's Phase 2 describes, on scratch copies. Use the
  pre-#13157 pair (`15min` + `MAX_AGE_S=2700`) and a scratch `hb_render_ok` whose `UNITS` timer pin reads
  15min. It must be red ("interval order") at 480 and green at 1200. Record the result for the PR body.
- [x] 2.5 Rewrite the `uptime-alerts.tf` reason comment in about four lines: the window, the page time,
  boot-verify plus the run 47296484060 first boot, the history, and a pointer to the runbook rollback
  paragraph.
- [x] 2.6 `bastion-host.md`:
  - [x] 2.6.1 :94 becomes about 9 minutes;
  - [x] 2.6.2 :135 states the birth fact and grace 480 / about 9 minutes;
  - [x] 2.6.3 add the new "Rolling the template back" paragraph;
  - [x] 2.6.4 :185 becomes "after about 9 minutes";
  - [x] 2.6.5 add the triage sentence on a self-clearing rotation page.
- [x] 2.7 `host-kernel-patch-cadence.md` :42 and :104 become about 9 minutes.
- [x] 2.8 `model.c4:1089` becomes "about 9 minutes (grace 480 s)". Run
  `bash scripts/regenerate-c4-model.sh` and commit `model.likec4.json` in the same commit.
- [x] 2.9 ADR-327: add the dated sentence to the Grace bullet, and the pointers at :215 and :237.

## 3. Testing and verification

- [x] 3.1 `bash apps/web-platform/infra/bastion.test.sh` and
  `bun test plugins/soleur/test/terraform-target-parity.test.ts` pass.
- [x] 3.2 These pass: `bash plugins/soleur/test/c4-model-freshness.test.sh`,
  `bash plugins/soleur/test/c4-count-parity.test.sh`, and
  `(cd apps/web-platform && ./node_modules/.bin/vitest run test/c4-code-syntax.test.ts test/c4-render.test.ts)`.
- [x] 3.3 Both residual sweeps from the plan's Acceptance Criteria print only the expected lines.
- [x] 3.4 `python3 scripts/lint-guard-contract.py <plan>` passes.
- [ ] 3.5 The PR plan comment shows `betteruptime_heartbeat.bastion` updated in place, with grace
  1200 -> 480.
- [ ] 3.6 The PR body carries `Ref #12867` and `Ref #9421`, and no Closes.

## 4. Pre-ready (parent session)

- [x] 4.1 The kernel-marker delivery read (runbook "Replacing the bastion", step 4). Record the result on
  #12867.

## 5. Post-merge

- [ ] 5.1 Merge only on the owner's typed go naming the exact merge command (O1).
- [ ] 5.2 Find and watch the merge's push-triggered apply run (arm the watch). Its `apply` job succeeds.
- [ ] 5.3 Read-only status form, from a clean detached worktree at the merge commit:
  `paused=false status=up period=60 grace=480`.
- [ ] 5.4 If the read shows `grace=1200`, read the apply log first. The manual-rerun dispatch runs only on
  the owner's typed go (O2).
- [ ] 5.5 Comment the read-back line and its UTC time on #12867.
