# Tasks: feat-one-shot-12931-phase5-cleanup

Plan: `knowledge-base/project/plans/2026-12-01-chore-cf-account-migration-phase5-cleanup-plan.md`.
PR body: `Ref #12931`, `Ref #13199`; never `Closes #12931`. No live act (delete, revoke, Doppler write, dispatch) in this work.

## 1. Setup (read-only preconditions)

- [ ] 1.1 No queued or in-progress `cf-account-migrate.yml` run.
- [ ] 1.2 Newest gated `apply-web-platform-infra.yml` run logs `verdict=cf-account-migration-complete`; otherwise stop and ask the CTO agent.
- [ ] 1.3 Check #13274 state and #13169 (overlap). No commit that deletes a Phase 1 path is pushed until the branch is rebased onto MERGED #13274; the deletions and the scope-suite trim land in one commit, with every Phase 2/3 removal of a row or entry for a deleted path.
- [ ] 1.4 Before deleting the gate lib: confirm its required set (`cfam_required_addresses`/`cfam_required_records`) covers all 30 import `to` addresses (plan Phase 0 item 4); a miss is a CTO stop.

## 2. Core implementation

- [ ] 2.1 `git rm` exactly the 15 paths in plan `## Files to Delete` (incl. `cf-tunnel-host-predelete.sh` + test per Q8); `action.yml` and `variables.tf` are edited, never removed.
- [ ] 2.2 `action.yml`: delete the gate step (619-647); reword the narrow-arm comment and notice (245-249).
- [ ] 2.3 `variables.tf`: delete the two `cf_migration_*` variables (581-604); `web-hosts-eu-pin.tftest.hcl`: delete 101-104 (comment + assignment).
- [ ] 2.4 Registries: `test-all.sh`, `scripts/suite-*.tsv`, infra `suite-*.tsv`, `run-registered-suites.sh`, `infra-validation.yml` paths (drop 3; add `scripts/check-cloudflare-token-drift.sh` + `scripts/tunnel-connector-census.sh`), `test-affected-paths.sh`, kb-consumers baseline, fixture-relative-assert baseline, `merge-effect-class.ci-only.tsv`, grep-q-pipe-guard rows (re-run the guard after deletions; rewrite stale reason text; re-derive the census comment) + `PJ_TRIPLES` (recipe at line 2032), guard-vacuity-floor `PROMOTED_FILES` (grounds paragraph kept verbatim), argv-bearer-sweep manifest + `S4_SCALLS_FLOOR` measured (expected 15).
- [ ] 2.5 Guards: AC5 parity -> `CF_VERIFY_ACCOUNT` (Q4); delete the seo gate-lib test through its closing `});` (Q5); M5h reads stdout only, no filter constant, + reword cf-token-scope SKILL.md (:246, :340-345) and script comment :628-630 (Q6 re-ruled); target-parity fixture positive control via a named predicate (Q7).
- [ ] 2.6 Comments: census, scheduled-inngest-health, destroy-guard jq, seo-config-rules.tf (past tense, no deleted path).
- [ ] 2.7 Runbook corrections (plan Phase 5 items 1-6): banner (`git log --diff-filter=D` form), drop the dead trigger, Ids cell, Halt stop sentence, ordered Phase 5 list, step 5 prerequisites, token-done citations.
- [ ] 2.8 Post-mortem resolved + timestamps + rows (#12931 resolved with PRs; #12988, #13301, #13302 open).
- [ ] 2.9 ADR-329 `status: accepted` (frontmatter only); expenses row 46 zone-plan clause; infra-security.md line 47 (Q11); 8209 unchanged.
- [ ] 2.10 C4: model.c4 lines 373, 486, 1057 only; regenerate `model.likec4.json` with `plugins/soleur/scripts/render-c4-model.sh`.
- [ ] 2.11 (after #13274 merges, rebase first) trim `test-cf-account-migration-scope.sh` in place per Q1 (`MIXED_OK <= set(NARROW_WANT)`, cutover counted, A12-total measured (expected 59), floor 10, narrow set 11; header names #9294 and #13303).
- [ ] 2.12 `action.yml:106` `source` output description reword.
- [ ] 2.13 After rebasing onto #13169: repoint `test-cf-lb-overlay-gate.sh` d4_row to `NEW_ZONE_ID=` in `cf-token-scope.sh:139` (or post it on #13169 if this PR lands first).
- [ ] 2.14 Q13/Q14: `deploy-policy-gate.sh` UNWEDGE string + `::error::` parenthetical + header comment; `test-deploy-access-token-forget.sh` comments and row label (keep the `UNWEDGE:` prefix).
- [ ] 2.15 Q15: runbook "only the tunnel phase's plan passes" sentence to past tense (Phase 5 item 9), unconditionally; mark the predicate troubleshooting row historical (item 10).

## 3. Testing

- [ ] 3.1 Trim `test-cf-account-migration-runbook.sh` per Q2 plus plan Phase 5 item 8 (BOOTSTRAP check, NZ/NA/OZ/OA read, helpers only the dropped rows use), so it reaches its rows; add Guard 2 needle rows with generated mutants and the order row; re-measure `FLOOR=`.
- [ ] 3.2 Run by name every suite in AC5-AC8 (incl. `invocation-axis.test.ts`, shard/orphan suites, `c4-canonical-mirror.test.ts`); the four `-chdir` Terraform commands of plan Phase 7 item 2 under TF 1.10.5 (AC4).
- [ ] 3.3 AC1 residual sweep against its allow-list; AC2/AC3 checks; AC11/AC12 merge-base diff commands; AC9/AC10 text checks; AC14 CI plan lines.
- [ ] 3.4 Final pass on the rebased tree: repeat 1.1/1.2 and re-run every count recipe (`PJ_TRIPLES`, `S4_SCALLS_FLOOR`, A12, `TEST_FLOOR`, shard manifests, fixture baseline, `c4-count-parity`).
- [ ] 3.5 PR body per AC13 (collapsed inventory, pointer to runbook Phase 5, After-merge section); merge alone (AC15); read the merge's apply run with the AC16 anchors (a red run goes to apply-web-platform-infra-red-run.md, never an agent re-run); record the merge sha on #13199 (AC17); read the first post-merge `scheduled-terraform-drift.yml` web-platform run (AC18) and the `registry-host-replace-dispatch.yml` gate run (`deliver=false`, AC19).
