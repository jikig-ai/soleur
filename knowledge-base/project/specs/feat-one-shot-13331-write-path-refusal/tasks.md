# Tasks — feat-one-shot-13331-write-path-refusal

Plan: `knowledge-base/project/plans/2026-12-02-fix-write-paths-refuse-without-apply-and-review-seat-guard-plan.md`

## Phase 1 — RED: write paths

- [x] 1.1 No-arg / unknown / `--help` / write-form rows for all five scripts (stub logs empty on refusal)
- [x] 1.2 Alert suites: `--apply` at call sites, pin-matching Sentry fixture, blanked-domain row
- [x] 1.3 rule-audit `--dry-run` row with `GH_TOKEN` set (no `gh issue` call); jaccard positive assertion
- [x] 1.4 Confirm red for the right reason

## Phase 2 — GREEN: write paths

- [x] 2.1 Gates in the five scripts; xtrace refusal (sourced-safe in the alert scripts); Rule D pins
- [x] 2.2 Callers: `rule-audit.yml`, `test-jaccard-duplicates.sh`, repush mutation suite, rule-audit learning
- [x] 2.3 Baseline drawdown in the same commit; repo-wide and `--changed` lint green

## Phase 3 — RED: review-seat guard

- [x] 3.0 Capture a real seat PreToolUse envelope (headless child + dump hook); commit sanitized fixture
- [x] 3.1 Guard Contract rows M1-M10, harness rows, must-PASS rows, floor

## Phase 4 — GREEN: review-seat guard

- [x] 4.1 Wrapper-name list + parity row against destructive-command-guard.sh decide_walk
- [x] 4.2 `review-seat-guard.sh` + probe; register in `hooks.json` and every parity site
- [x] 4.3 AC6/AC6b prefix behaviour rows (gh, doppler, credential.helper incl. injected, ssh, BASH_ENV)

## Phase 5 — Docs

- [x] 5.1 Amend test-design-reviewer and observability-coverage-reviewer
- [x] 5.2 review SKILL.md seat-brief line, ≥50 bytes under ceiling
- [x] 5.3 ADR-339, ADR-157 note, C4 model/views + C4 tests

## Phase 6 — PIR

- [~] 6.1 `soleur:incident` inline; no production write — SKIPPED by operator decision (2026-12-02); AC9 deliberately unmet
