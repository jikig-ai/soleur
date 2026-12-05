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
Follow-ups already filed (do not implement here): #13528, #13537, #13538.

## Phase 1 — Tests first (RED)

- [ ] 1.1 Write `scripts/cla-startup-failure-check.test.sh`: EXIT cleanup trap before `source test-helpers.sh`; exact-argv fake `gh` with refusal log and real failure output shape (stdout JSON error body, stderr `(HTTP nnn)`); `CLA_CHECK_NOW_FOR_TEST=1764849600` with literal `created=>=2025-12-03T10:00:00Z`; Guard 1 rows 1-21, H1-H3, P1-P3; canonical pin reads `--print-watched`, shape-checks the canonical, prints the removal checklist.
- [ ] 1.2 Rewrite `plugins/soleur/test/terraform-drift-step-order.test.sh` T4/T5 → T4'/T5' (Guard 2 rows 1-13, H1, P1; T5' under `bash -e`; non-existent `RUNNER_TEMP` row); drop the probe entry from the reporter loop; scope control m1 to the `cla_startup_failure` block.
- [ ] 1.3 Add T6' (empty `CLA_VERDICT` → `ERROR` subject) to `plugins/soleur/test/terraform-drift-sentry-leg.test.sh`.
- [ ] 1.4 Confirm all three suites fail on the current tree.

## Phase 2 — Script and workflow (GREEN)

- [ ] 2.1 Create `scripts/cla-startup-failure-check.sh` (executable): xtrace refusal, `GH_HOST=github.com`, constants + `--print-watched`, validated test clock, two reads per workflow with stderr to scratch, empty/shape/consistency checks, jq date math, validated finding lines, per-workflow ladder, combine starting at `unverifiable` with an `evaluated` count, one EXIT trap keyed on `FINISHED`, exit codes 0/1/3/2.
- [ ] 2.2 Workflow: job-level permissions; `persist-credentials: false` on the drift-check checkout (L88); delete the 4 probe steps + header comment; add the check step (report pre-check, annotation with first finding line) before the label step; swap the 3 reporter disjuncts to `(matrix.directory == 'infra/github' && steps.cla_startup_failure.outcome != 'success')`; add filer (precedent shape: label + milestone, exact `--jq` dedupe `--limit 100`, `LIST_RC` exit 1, per-op error slugs, short comment on existing issue, `CLA_STEPS` heredoc) and close arm; email env/subject/body (empty verdict → unverifiable); Sentry term + comment block + "Known limit" clause citing #13538.
- [ ] 2.3 Registration: `suite-durations.tsv` row → `regenerate-shard-manifest.py --incremental --write` → `run_suite` in `scripts/test-all.sh` → `AFFECTED_SCRIPTS_CLA_STARTUP_FAILURE_CHECK_PATHS` in `scripts/lib/test-affected-paths.sh` → recompute `PJ_TRIPLES`.

## Phase 3 — Census and floors

- [ ] 3.1 G7f `5` → `4`, message, dated history line, comment rewrite (no other rows; #13416).
- [ ] 3.2 Re-derive step-order floors from the new row count.

## Phase 4 — Local policy script text

- [ ] 4.1 `scripts/apply-actions-event-policy.sh` header: L17 local-only sentence; L46-47 two-line span → `(keep it mode 0600)`; AUTH paragraph with `Administration: write even for --check`.

## Phase 5 — Docs and architecture

- [ ] 5.1 `infra/github/README.md` Actions event policies section (L271, L281-290, L326, L326-344, L349, L363-366, L380-384); no `twice-daily` or `administration:read` left.
- [ ] 5.2 ADR-032 2026-12-04 addendum (+ superseded marker on the 2026-12-03 clause).
- [ ] 5.3 AP-029 row.
- [ ] 5.4 2026-12-03 learning: L44-46 correction + "policy GET needs Administration write" section.
- [ ] 5.5 `model.c4` L778 clause and L873 sentences → `bash scripts/regenerate-c4-model.sh`.
- [ ] 5.6 `.github/workflows/ci.yml` L942-944 comment (keep the trailing `-I` text).

## Phase 6 — Verify

- [ ] 6.1 Every pre-merge Acceptance Criterion in the plan, including the live smoke (record output + UTC time).
- [ ] 6.2 PR body: `Closes #13457`, no `#13520`.
- [ ] 6.3 Post-merge: dispatch the drift workflow, check the verdict against an independent read, close #13520 by comment.
