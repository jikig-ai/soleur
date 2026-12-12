---
title: "ci: evaluate merge_queue grouping_strategy=HEADGREEN and pin ALLGREEN in Guard-2 (#13851)"
date: 2026-12-11
slug: ci-evaluate-merge-queue-headgreen
branch: feat-one-shot-13851-headgreen-merge-queue
issue: 13851
closes: [13851]
type: chore
priority: p2-medium
domain: engineering
lane: single-domain
brand_survival_threshold: aggregate pattern
requires_cpo_signoff: false
---

# Plan: Evaluate `merge_queue.grouping_strategy=HEADGREEN` and Pin `ALLGREEN` in Guard-2 (#13851)

## Overview

Issue `#13851` (under Epic `#11556`) asked to evaluate switching `main`'s GitHub merge queue `grouping_strategy` from `ALLGREEN` to `HEADGREEN` (keeping `max_entries_to_build = 1` and `max_entries_to_merge = 3`), gated on three required pre-change checks:

1. Formal `soleur:legal:clo` + `soleur:engineering:cto` ruling against ADR-032 (`ASSUMPTION to re-check (ADR-270 per-position build)`) and ADR-270.
2. Bisection / failure blast-radius analysis (including `#12724` auto-merge disarm on ejection).
3. Parity guard review (`infra/github/ruleset-ci-required.tf`, `scripts/create-ci-required-ruleset.sh`, `infra/github/README.md`, and Guard-2 `T-mq-1`).

Both domain leaders have ruled (`decision-challenges.md`): **DECLINE flipping `grouping_strategy` to `HEADGREEN`**, keep `ALLGREEN` live on ruleset `14145388`, harden Guard-2 (`T-mq-1` in `tests/scripts/test-audit-ruleset-bypass.sh`) to safety-pin `grouping_strategy == "ALLGREEN"` with a parity-preserved mutation test, and record the evaluation findings and preconditions in `infra/github/ruleset-ci-required.tf`, `infra/github/README.md`, `ADR-270`, and `ADR-032`. Issue `#12269` (`max_entries_to_build`) remains strictly separate.

## Research Insights

### Premise Validation (Phase 0.6)

- **GitHub Merge Queue official semantics (verified 2026-12-11 against `docs.github.com/.../managing-a-merge-queue` and `/rest/repos/rules`):**
  - `Build concurrency` (`max_entries_to_build`): "The maximum number of `merge_group` webhooks to dispatch (between 1 and 100), throttling the total amount of concurrent CI builds."
  - `Merge limits` (`max_entries_to_merge`): "**Note: Merge limits do not combine `merge_group` builds.** Merge limits only affect merges to the base branch once one or more `merge_group` has satisfied build checks." (Already documented in `ADR-270` Addendum 2026-10-31.)
  - `Only merge non-failing pull requests` (`ALLGREEN` vs `HEADGREEN`): `HEADGREEN` does **not** combine 3 PRs into 1 build; it allows an earlier PR whose own required checks failed to merge anyway if a deeper concurrent PR in the group passes.
  - **Premise falsified:** At `max_entries_to_build = 1` (live ruleset `14145388`), GitHub dispatches at most one `merge_group` webhook at a time, so `HEADGREEN` yields **0x burst throughput gain and 0% runner-minute reduction**. Even at `max_entries_to_build >= 2`, GitHub still runs one full `merge_group` build per concurrent entry.
- **Per-PR `merge_group` evaluators audited:**
  - `scripts/merge-queue-cla-verify.sh` (`cla-check` / `cla-evidence`, `#11681`) — enumerates every entry `position <= anchor_pos`, fails closed on `hasNextPage`, contiguity gaps, non-maximal `named_pos`, or missing/red `app.id == 15368` check-runs. **CLO ruling:** per-member CLA legal gate is already satisfied; no `docs/legal/**`, Art. 30, or `2026-08-17-clo-ruling-cla-evidence-admin-bypass-7597.md` addendum required on decline.
  - `scripts/ci-oracle-review.sh` (`mg_arm`) — parity-pinned member enumeration (`position <= anchor_pos`).
  - `scripts/ci-parked-hold.sh` — single-PR evaluator (`MG_HEAD_REF` only). Under `HEADGREEN` + `max_entries_to_build >= 2`, a `parked` position-1 PR whose own build fails `parked-hold` would merge when position 2 passes `parked-hold` (directly violating `ADR-032` `ASSUMPTION to re-check (ADR-270 per-position build)` and CLO Condition C-2).
  - `scripts/ci-kb-archive-gate.sh` — diffs cumulative `MG_BASE_SHA..MG_HEAD_SHA` but checks `kb-archive-exempt` only on `MG_HEAD_REF`. Under `HEADGREEN` + `max_entries_to_build >= 2`, an exempt deeper PR would silently exempt an unexempt shallower PR's live KB files.
- **Guard-2 enforcement gap (`tests/scripts/test-audit-ruleset-bypass.sh`, `_mq_guard2`):**
  - Currently pins `max_entries_to_merge in {1,3}`, `max_entries_to_build in {1,2}`, `merge_method == SQUASH`, and `check_response_timeout_minutes > STALL_THRESHOLD_MINUTES`, but does **not** pin `grouping_strategy`. Because `{1,2}` already allows a value-only `max_entries_to_build` `1 -> 2` flip without editing Guard-2, leaving `grouping_strategy` unpinned allows a silent `HEADGREEN` flip that bypasses `parked-hold` and `kb-archive`.
- **Bisection / `#12724`:**
  - `#12724` (`OPEN`) records that merge-queue ejection disarms `autoMergeRequest` outright. Live multi-member bisection vs group-atomic ejection remains unobserved (`ADR-270` Addendum 2026-11-01).
- **Separate `#12269` follow-through (`max_entries_to_build`):**
  - `scripts/followthroughs/mq-lever-e-verdict-12269.sh` currently exits `5` (`REEVAL verdict=revert-warranted churn=6 p50=2530s p90=4096s floor=2940s tracker=12755`), driven by `churn=6` (`>= 2` cancelled runs) while `p50`/`p90` remain below regression ceilings. CTO ruled keeping `#12269` strictly separate from `#13851`.

### Property List & Cut List (Phase 0.6b)

- **Property 1:** No PR can flip `merge_queue.grouping_strategy` away from `ALLGREEN` (even with parity across `.tf`, DR skeleton, and `README.md`) without explicitly updating Guard-2 (`T-mq-1`) and confronting the `ci-parked-hold.sh` / `ci-kb-archive-gate.sh` preconditions.
- **Property 2:** The `#13851` CTO + CLO evaluation verdict, exact GitHub `HEADGREEN` non-combining semantics, bisection/`#12724` posture, and re-open preconditions are durably recorded in `ADR-270`, `ADR-032`, `infra/github/README.md`, and `infra/github/ruleset-ci-required.tf`.
- **Cut List:**
  - Flipping `grouping_strategy` to `HEADGREEN` -> buys 0 throughput at `max_entries_to_build = 1` and plants a dormant bypass -> CUT (CTO + CLO).
  - Adding member enumeration to `ci-parked-hold.sh` / `ci-kb-archive-gate.sh` now -> unnecessary while `ALLGREEN` is retained -> CUT (CTO).
  - Editing `max_entries_to_build` / `merge-queue-stall-check.yml` (`#12269`) -> separate open follow-through -> CUT (CTO).
  - Appending a CLO addendum to `2026-08-17-clo-ruling-cla-evidence-admin-bypass-7597.md` -> not warranted on decline (live posture unchanged) -> CUT (CLO).

## Research Reconciliation — Spec vs. Codebase

| Issue #13851 Claim | Verified Reality | Plan Response |
|---|---|---|
| `HEADGREEN` with `max_entries_to_build=1` and `max_entries_to_merge=3` builds one combined `merge_group` commit for 3 PRs (2-3x burst throughput, 1/3 runner minutes) | GitHub docs explicitly state *"Merge limits do not combine `merge_group` builds"*; `max_entries_to_build=1` dispatches at most 1 build at a time, so `HEADGREEN` is inert (0x gain) | Decline flip; record verbatim semantics in ADR-270, README, and `.tf` comment |
| Gate 1 focuses on whether `#11681` CLA verification covers `HEADGREEN` | `merge-queue-cla-verify.sh` and `ci-oracle-review.sh` already enumerate `position <= anchor_pos` (CLO gate satisfied), **but** `ci-parked-hold.sh` and `ci-kb-archive-gate.sh` only inspect `MG_HEAD_REF` | Safety-pin `grouping_strategy == "ALLGREEN"` in Guard-2 (`T-mq-1`) and document both enumeration blockers |
| Guard-2 (`T-mq-1`) parity covers all 7 params | Guard-2 checks parity of 7 params but has **no** safety pin on `grouping_strategy` | Add `grouping_strategy == "ALLGREEN"` safety pin + parity-preserved mutation row `T-mq-1.m16` |

## Scope Check

- **Ask mapping:** Every item in `#13851` is mapped: Gate 1 (CLO + CTO rulings executed and recorded), Gate 2 (bisection / `#12724` recorded), Gate 3 (Guard-2 hardened + `.tf`/`README` updated; DR skeleton already carries `ALLGREEN` and needs no value change).
- **Item provenance:** All 5 planned edits derive directly from `#13851` + binding CTO/CLO rulings (zero inferred scope creep).
- **Split assessment:** Single cohesive PR (`Closes #13851`), zero live ruleset mutation. `#12269` stays strictly separate.

## Open Code-Review Overlap

None. (Verified 2026-12-11 against all open `code-review` issues via `gh issue list --label code-review --state open --limit 200` for all 5 planned file paths.)

## Files to Edit

1. `tests/scripts/test-audit-ruleset-bypass.sh`
   - `_mq_guard2`: add `gs=$(_mq_val "$tf_p" grouping_strategy)` safety pin requiring `gs == "ALLGREEN"` with diagnostic naming `ci-parked-hold.sh`, `ci-kb-archive-gate.sh`, ADR-032, ADR-270, and `#13851`.
   - `t_mq_mutations`: add `T-mq-1.m16` mutating `ALLGREEN -> HEADGREEN` across `tf,dr,readme` (parity preserved) and asserting Guard-2 fails with `grouping_strategy`.
2. `infra/github/ruleset-ci-required.tf`
   - Add `#` line-comment block above `merge_queue {` documenting `#13851` evaluation verdict (`grouping_strategy = "ALLGREEN"` safety-pinned by Guard-2; `HEADGREEN` does not combine builds; enumeration preconditions). Avoid any `max_entries_to_build = <digit>` assignment text so `mq-lever-e-verdict-12269.sh`'s `git log -G` pickaxe does not move `FLIP_MERGED`.
3. `infra/github/README.md`
   - Update the `grouping_strategy` row in the `merge_queue` params table (keeping the ``| `grouping_strategy` | `ALLGREEN` | ... |`` format intact) to record `#13851` findings and Guard-2 safety pin.
4. `knowledge-base/engineering/architecture/decisions/ADR-270-merge-queue-with-advisory-codeql-and-post-merge-alert-gate.md`
   - Append `### Addendum 2026-12-11 (#13851): grouping_strategy=HEADGREEN evaluated and declined; ALLGREEN safety-pinned in Guard-2`.
5. `knowledge-base/engineering/architecture/decisions/ADR-032-github-branch-protection-as-iac.md`
   - Append `## Addendum 2026-12-11 (#13851): Guard-2 pins grouping_strategy=ALLGREEN for parked-hold and kb-archive per-position invariants`.

## Implementation Phases

### Phase 1: RED test first (`cq-write-failing-tests-before`)

- Add `T-mq-1.m16` (`ALLGREEN -> HEADGREEN` across `tf,dr,readme` expecting `grouping_strategy` safety-pin failure) to `tests/scripts/test-audit-ruleset-bypass.sh` and run `bash tests/scripts/test-audit-ruleset-bypass.sh` to confirm `T-mq-1.m16` fails RED against the unpatched `_mq_guard2`.

### Phase 2: GREEN Guard-2 safety pin

- Add the `grouping_strategy == "ALLGREEN"` safety pin in `_mq_guard2` in `tests/scripts/test-audit-ruleset-bypass.sh` and re-run `bash tests/scripts/test-audit-ruleset-bypass.sh` to confirm every row (including `T-mq-1.m16` and `T-mq-ctl1..ctl8`) passes GREEN.

### Phase 3: Documentation & ADR addenda

- Update `infra/github/ruleset-ci-required.tf` (comment only), `infra/github/README.md` (`grouping_strategy` table row), `ADR-270`, and `ADR-032`.
- Verify `scripts/followthroughs/mq-lever-e-verdict-12269.sh`'s `git log -G` pickaxe still points at the `#12495` flip commit (not our commit).
- Run all affected suites (`tests/scripts/test-audit-ruleset-bypass.sh`, `plugins/soleur/test/merge-queue-stall-check.test.sh`, `plugins/soleur/test/required-checks-merge-group-coverage.test.sh`, `scripts/ci-parked-hold.test.sh`, `scripts/followthroughs/mq-lever-e-verdict-12269.test.sh`, markdownlint, and `scripts/pre-push-ratchet-lane.sh`).

## Guard Contract

| Row | Input | Expected Outcome | Proves |
|---|---|---|---|
| `T-mq-1` (real) | Repo `.tf`, DR skeleton, README, canonical JSON (`ALLGREEN`) | GREEN | Live `ALLGREEN` passes the new safety pin |
| `T-mq-1.m16` | Parity-preserved `ALLGREEN -> HEADGREEN` across `tf,dr,readme` | RED matching `grouping_strategy` | Parity alone cannot sneak `HEADGREEN` past Guard-2 |
| `T-mq-1.H2` | Non-canonical reordered layout with `ALLGREEN` | GREEN | Pin does not depend on file layout |
| `T-mq-ctl3` | `t_mq_mutations` (including `m16`) under always-green stub | GREEN (every mutation fails under stub) | `m16` is falsifiable and not vacuous |
| `T-mq-1.off1` | Queue-off rollback fixture (no `merge_queue` block) | GREEN (`queue off`) | Pin stays queue-on-only and never blocks rollback |
| Pickaxe invariance | `git log -1 --first-parent -G'^[[:space:]]*max_entries_to_build[[:space:]]*=[[:space:]]*[0-9]+' -- infra/github/ruleset-ci-required.tf` | Points to `#12495` (2026-11-09), NOT our commit | Comment edit does not shift `#12269` soak baseline |

## Acceptance Criteria

1. `tests/scripts/test-audit-ruleset-bypass.sh` passes 100% including new `T-mq-1.m16` (`ALLGREEN -> HEADGREEN` parity mutation -> RED) and all `T-mq-ctl*` controls.
2. `infra/github/ruleset-ci-required.tf` carries zero functional/live HCL changes (`terraform` diff is 0 changes; `grouping_strategy` stays `"ALLGREEN"`), documents `#13851` in `#` comments only, and does not shift the `mq-lever-e-verdict-12269.sh` `git log -G` pickaxe.
3. `infra/github/README.md`, `ADR-270`, and `ADR-032` accurately record the CTO + CLO rulings, GitHub non-combining semantics, `ci-parked-hold.sh` / `ci-kb-archive-gate.sh` enumeration blockers, `#12724`/bisection analysis, and `#12269` separation.
4. `merge-queue-stall-check.test.sh`, `required-checks-merge-group-coverage.test.sh`, `ci-parked-hold.test.sh`, `mq-lever-e-verdict-12269.test.sh`, and markdownlint all pass cleanly.
5. `technical-ruling-gate.sh --branch` exits 0 with all rulings persisted in `decision-challenges.md`.

## Test Scenarios

1. **RED -> GREEN TDD proof:** Run `bash tests/scripts/test-audit-ruleset-bypass.sh` with `T-mq-1.m16` added before updating `_mq_guard2` (must FAIL on `T-mq-1.m16`), then add the safety pin and re-run (must PASS all rows).
2. **Affected suite parity:** Run `bash tests/scripts/test-audit-ruleset-bypass.sh`, `bash plugins/soleur/test/merge-queue-stall-check.test.sh`, `bash plugins/soleur/test/required-checks-merge-group-coverage.test.sh`, `bash scripts/ci-parked-hold.test.sh`, and `bash scripts/followthroughs/mq-lever-e-verdict-12269.test.sh`.
3. **Markdown & ruleset hygiene:** Run markdownlint on edited `.md` files and verify `git log -G` pickaxe on `infra/github/ruleset-ci-required.tf` still resolves to the `#12495` flip commit.
