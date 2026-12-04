---
feature: Replace the admin-scoped Actions event policy probe with a CLA run-outcome check
issue: "#13457"
pr: "#13526"
branch: feat-one-shot-13520-cla-startup-failure-check
plan: knowledge-base/project/plans/2026-12-04-fix-cla-startup-failure-drift-check-plan.md
lane: cross-domain
status: ready-for-work
---

# Tasks: CLA startup_failure drift check (#13457)

Rulings: `decision-challenges.md` in this directory (effective design = plan `## Decisions`).

## Phase 1 — Tests first (RED)

- [ ] 1.1 Write `scripts/cla-startup-failure-check.test.sh`: EXIT cleanup trap before `source test-helpers.sh`; fake `gh` (argv record, fixtures keyed by basename + `status=`); injected `NOW`; Guard 1 rows 1-19, H1, H2, P1-P3; live canonical pin with the removal-checklist failure message.
- [ ] 1.2 Rewrite `plugins/soleur/test/terraform-drift-step-order.test.sh` T4/T5 → T4'/T5' (Guard 2 rows 1-11, H1, P1; T5' under `bash -e`); drop the probe entry from the reporter loop.
- [ ] 1.3 Confirm both suites fail on the current tree.

## Phase 2 — Script and workflow (GREEN)

- [ ] 2.1 Create `scripts/cla-startup-failure-check.sh` (executable): xtrace refusal, `GH_HOST=github.com`, constants, two reads per workflow, shape/consistency checks, validated finding lines, per-workflow ladder, combine, one EXIT trap keyed on `FINISHED`, exit codes 0/1/3/2.
- [ ] 2.2 Workflow: job-level permissions; delete the 4 probe steps + header comment; add the check step before the label step; swap the 3 reporter disjuncts; add filer (one title, fail-closed dedupe) and close arm; email env/subject/body; Sentry term + comment block.
- [ ] 2.3 Registration: `suite-durations.tsv` row → `regenerate-shard-manifest.py --incremental --write` → `run_suite` in `scripts/test-all.sh` → `AFFECTED_SCRIPTS_CLA_STARTUP_FAILURE_CHECK_PATHS` in `scripts/lib/test-affected-paths.sh` → recompute `PJ_TRIPLES`.

## Phase 3 — Census and floors

- [ ] 3.1 G7f `5` → `4`, message, dated history line, comment rewrite (no other rows; #13416).
- [ ] 3.2 Re-derive step-order floors from the new row count.

## Phase 4 — Local policy script text

- [ ] 4.1 `scripts/apply-actions-event-policy.sh` header: local-only sentence, neutral token-file sentence, AUTH paragraph with `Administration: write even for --check`.

## Phase 5 — Docs and architecture

- [ ] 5.1 `infra/github/README.md` Actions event policies section (L271, L281-290, L326-344, L349, L380-384).
- [ ] 5.2 ADR-032 2026-12-04 addendum (+ superseded marker on the 2026-12-03 clause).
- [ ] 5.3 AP-029 row.
- [ ] 5.4 2026-12-03 learning: L44-46 correction + "policy GET needs Administration write" section.
- [ ] 5.5 `model.c4` L778/L873 edges → `bash scripts/regenerate-c4-model.sh`.
- [ ] 5.6 `.github/workflows/ci.yml` L941-943 comment.

## Phase 6 — Verify

- [ ] 6.1 Every pre-merge Acceptance Criterion in the plan, including the live smoke (record output + UTC time).
- [ ] 6.2 PR body: `Closes #13457`, no `#13520`.
- [ ] 6.3 Post-merge: dispatch the drift workflow, check the verdict against an independent read, close #13520 by comment.
