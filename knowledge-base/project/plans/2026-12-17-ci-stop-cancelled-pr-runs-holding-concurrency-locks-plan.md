---
title: "ci: stop cancelled PR runs from holding concurrency locks (pr-quality-guards quality-advisory + sibling advisories), and fold the five 2026-12-17 ratchet-lane retrospective proposals"
type: fix
date: 2026-12-17
slug: ci-stop-cancelled-pr-runs-holding-concurrency-locks
branch: feat-one-shot-14319-cancelled-run-concurrency-locks
issue: 14319
closes: 14319
pr: 14357
priority: p2-medium
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# ci: stop cancelled PR runs from holding concurrency locks, and fold the five ratchet-lane retrospective proposals

## Overview

When a newer push supersedes a pull_request run of `PR quality guards (#2905)`, GitHub cancels the old run. The advisory job `quality-advisory` has a job-level `if: always() && github.event_name == 'pull_request'` and no `!cancelled()`, so GitHub still creates and runs it on the dead commit. The new head's run sits with **zero jobs created** until that job finishes. This freezes the three required contexts in that workflow (`quality-guards`, `dependency-review`, `skill-security-scan PR gate`) for about 10 minutes on each supersession.

This PR does six things:

1. Adds `!cancelled()` to the job-level `if:` of `quality-advisory`, and of the two sibling advisory jobs that have the same shape in self-cancelling PR workflows (`calibration` in `skill-security-scan-corpus.yml`, `validate-vector-config` in `validate-vector-config.yml`). Ruled by CTO (T1).
2. Adds a repo-wide **cancellation census** row to the existing PR fan-out ledger guard (`plugins/soleur/test/pr-fanout-ledger.test.sh`). In every pull_request-firing workflow that declares a workflow-level `concurrency:` block (the lock a zombie job can hold), every job-level `if:` containing `always()` must also carry `!cancelled()` as a top-level conjunct. This holds whatever the block's `cancel-in-progress` value is, because the repo-wide reaper `cancel-superseded-pr-runs.yml` cancels PR runs regardless. Five named exemptions apply, a stale exemption fails, and jobs that never run on pull_request are out of scope (CTO T1, T7, T9, T12).
3. Measures before and after: a live 30-run decomposition before, and a deterministic supersession probe on this PR after (cancel the PR's own run while `detect` is queued, CTO T13). The probe plus the census lets the PR say `Closes #14319` (CTO T14 cut the post-merge follow-through).
4. Applies retrospective proposals 1 and 2. A branch-tier ratchet-lane member's timeout is derived from its measured duration, and the lane stops printing a relaunch hint once its bounds are already raised.
5. Applies retrospective proposals 3 and 4 in `ready-run-wait.md` and `rely-on-ci-reply.md`. Step 3's verdict block is the only thing that decides. A spent retry gets one load-gated run instead of an immediate draft.
6. Applies retrospective proposal 5 as a new learning under `knowledge-base/project/learnings/workflow-issues/`.

Items 4 to 6 are in this PR by the operator's scope decision of 2026-12-17.

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Problem Statement / Motivation

From the #14041 30-run decomposition (`knowledge-base/engineering/audits/2026-12-17-required-check-latency-decomposition.md`, rows 38/42/79-81), the concurrency wait is the largest component of the pull_request p90 for three required contexts:

| Required context (pull_request) | p90 | tail_mean_conc | share |
|---|---|---|---|
| `dependency-review` | 839 s (bound 360 s, BREACH) | 462 s | 65.7 % |
| `skill-security-scan PR gate` | 723 s (bound 300 s, BREACH) | 481 s | 67.7 % |
| `quality-guards` | 1066 s | 363 s | 32.7 % |

This bears directly on epic #11556's target (required checks done in 20 minutes or less).

## Research Reconciliation — Spec vs. Codebase

| Claim (issue / brief) | Reality (verified 2026-12-17) | Plan response |
|---|---|---|
| A cancelled run's `quality-advisory` freezes the new head's run in the same concurrency group | **Confirmed live.** Cancelled run `50152518640`: `detect` was cancelled at 20:40:03. `quality-advisory` was created at 20:40:03, after the cancel, and ran until 20:49:46 (27 steps, `success`). Successor `50152575386` was created at 20:40:02, but its first jobs were created at 20:49:47: a **585 s freeze**, ending 1 s after the zombie finished. A second pair (`50150781264` → `50151171211`) froze for **618 s**. | Fix as the issue proposes. Use these two pairs as the before baseline next to the live decomposition. |
| Step-level `!cancelled()` on the member steps protects the job | **False.** Every member step carries `if: ${{ !cancelled() }}`, yet all 27 steps ran inside the post-cancel job. Step-level `cancelled()` does not reflect the run's cancellation for a job that started through job-level `always()`. | The guard must be at **job** level. The learning records this (Phase 6). |
| Job-level `always() && !cancelled()` stops the job on cancellation | **Confirmed by an in-repo control.** `ci.yml` `oracle-index-check` has `if: ${{ always() && !cancelled() && (...) }}`. In cancelled ci runs `50152518693` and `50150781297` its job records were created and concluded `cancelled` within 0 to 5 s with 0 steps run. Meanwhile `test`, which has `always()` without `!cancelled()`, ran after the cancel. | The fix shape is proven in this repo, so no new mechanism is needed. |
| "Check other jobs in pr-quality-guards.yml for the same shape" | Only `quality-advisory` (line 376) carries a job-level `always()` in that file. Repo-wide, among workflows with `cancel=yes` in `scripts/pr-fanout-ledger.txt`, five jobs have the shape: `ci.yml:test`, `infra-validation.yml:infra-validate-required`, `infra-validation.yml:deploy-script-tests-done`, `skill-security-scan-corpus.yml:calibration` and `validate-vector-config.yml:validate-vector-config`. | CTO T1: fold the two advisory ones and exempt the other three. CTO T12 sets the census scope: PR-firing workflows with a workflow-level `concurrency:` block, whatever `cancel-in-progress` says, because the reaper cancels PR runs regardless. That adds two required-aggregator exemptions (`apply-sentry-infra.yml:sentry-destroy-required`, `apply-rundevoo-infra.yml:rundevoo-destroy-required`). `tenant-integration.yml` and `vendor-pin-verify.yml` leave scope: their concurrency is job-level only, so a zombie there burns runner minutes but holds no workflow lock. A scope rule removes two PR-excluded jobs. No additional workflow edits. |
| Lever box to tick: "likely Lever A item 4" and "Items 1–2 tick Lever E item 2" | Lever A item 4 reads "Order jobs so cheap, high-signal checks fail first …; cancel-in-progress on a new push everywhere it is safe". Lever E item 2 reads "Extend the per-suite time bounds so a new slow suite is flagged when it lands". This PR delivers one slice of each. | CTO T6: leave both boxes unticked and post one append-only progress comment on #11556 after merge (see Post-merge). |
| Proposal 4: on `retry spent`, "ask the operator once with two options" | Whether to wait for load is a technical fork (`hr-technical-fork-is-not-an-operator-question`). | CTO T4: no question. Every mode takes one bounded load-gated run, then stops at draft. |

**Premise Validation.** #14319 is OPEN with no closing PR. The cited files exist on this branch (`.github/workflows/pr-quality-guards.yml`, `scripts/decompose-check-latency-14041.sh`, `scripts/pre-push-ratchet-lane.sh`, `scripts/pre-push-ratchet-lane.test.sh`, `plugins/soleur/test/ready-ratchet-lane-fence.test.sh`, `plugins/soleur/skills/ship/references/ready-run-wait.md`, `scripts/suite-durations.tsv`). The ADR corpus does not reject the proposed mechanism: ADR-032 and ADR-276 Decision 4 forbid `!cancelled()` only on **required** jobs, and the census pins that prohibition. `ci-head-verdict.test.sh` is measured at 362936 ms (`scripts/suite-durations.tsv` row `plugins/soleur/test/ci-head-verdict.test.sh`). The collision pre-check found only this branch's own draft PR #14357. The four foreign `test-all.sh` processes it listed belong to other worktrees; they add host load but do not overlap this work. The five queued proposals are all `pending-operator`.

## Research Insights

**Property List (Phase 0.6b):**

- P1: A superseded pull_request run of a self-cancelling workflow holds its concurrency group no longer than its own cancellation takes (seconds), so the new head's required contexts are created immediately.
- P2: No required context becomes skippable (fail-open) as a side effect.
- P3: A future workflow that copies the `always()` shape into a self-cancelling PR workflow is caught before merge.
- P4: A ratchet-lane branch-tier member is never bounded below its own measured duration on an idle host.
- P5: An agent on the ship ready path acts only on step 3's verdict line, never on raw lane output, and never runs an unbounded or improvised retry.
- P6: When the single retry is spent because the host is overloaded, the ship path gets one chance to measure once load drops, and then stops.
- P7: The learning from the latency-decomposition session is recorded.

**Cut List (Phase 0.6b):**

- "Add a new parity test file" → P3 → already covered by the census enumerator in `plugins/soleur/test/pr-fanout-ledger.test.sh`, which already PyYAML-parses every PR-firing workflow and derives its `cancel` flag. Extend that guard instead of adding a suite, which would need a new `AFFECTED_*_PATHS` declaration and degrade the affected gate (sharp edge, `plan-sharp-edges.md`).
- "Remove `always()` from `quality-advisory`" → no property. `always()` defeats needs-skip propagation from `detect` (its fail-open escape, B4a in `plugins/soleur/test/ci-path-gating.test.sh:151` pins it), so it stays.
- "Diagnostic-only `bound-below-measured` line" (proposal 1's smaller alternative) → it does not deliver P4. Cut by CTO T2.
- "Ask the operator on retry spent" (proposal 4 as written) → a technical fork. Cut by CTO T4.

**Value-Proposition Measurement (Phase 0.6c).** The saving was measured at plan time with `gh api repos/jikig-ai/soleur/actions/runs/<id>/jobs` over two supersession pairs: 585 s and 618 s of frozen required contexts per supersession. In the 30-run sample, 7 of 24 PR runs had a concurrency wait above 60 s, and the decomposition's tail mean was 363 to 481 s per context. A live re-measure before the change is a work-phase deliverable (Phase 3).

**Relevant files:**

- `.github/workflows/pr-quality-guards.yml:36-38` (concurrency) and `:362-382` (the `quality-advisory` comment block, `needs: detect`, job `if:`)
- `.github/workflows/skill-security-scan-corpus.yml:55-61`, `.github/workflows/validate-vector-config.yml:86-91`
- `.github/workflows/infra-validation.yml:743-746` and `:1505-1509` (the exempted aggregators; `:1561-1571` holds the designed SUPERSEDED-CLASS classifier)
- `.github/workflows/ci.yml:2447-2458` (`oracle-index-check`, the in-repo positive control)
- `plugins/soleur/test/pr-fanout-ledger.test.sh` (the enumerator at `cancel_form()` / the `FIRE` record; the A7 floor at `MIN_CASES`, currently 167 for AB and 122 for A)
- `scripts/pr-fanout-ledger.txt` (`cancel=yes` rows: ci.yml, pr-quality-guards.yml, infra-validation.yml, skill-security-scan-corpus.yml, validate-vector-config.yml, among others)
- `scripts/lint-umbrella-aggregate.sh:130` (`quality-advisory` may carry a job-level `if`; the lint validates step-level `if:` atoms only, so a job-level `!cancelled()` passes it)
- `scripts/pre-push-ratchet-lane.sh:136-144` (bounds), `:249-267` (`say`, `member_line`, `verdict_out`), `:659-666` (`timeout_load`), `:1279-1290` (branch-tier dispatch), `:1309` (the UNMEASURED hint)
- `scripts/pre-push-ratchet-lane.test.sh` arm 27 (the `a27_fixture` timeout shim, `PREPUSH_LANE_LOADAVG_FILE` / `PREPUSH_LANE_CORES` seams)
- `plugins/soleur/test/ready-ratchet-lane-fence.test.sh` rows R26, R31-R36 (retry and retry-spent; R35 greps the lane's `verdict_out "UNMEASURED .*host overloaded at the timeout` source line and compares its bounds with the doc's RETRY line)
- `plugins/soleur/skills/ship/references/ready-run-wait.md` §"Last guard: the ratchet lane must print PASS" (launch, wait and verdict fences; the UNMEASURED bullet)
- `plugins/soleur/skills/ship/references/rely-on-ci-reply.md` item 5
- `scripts/lib/test-affected-paths.sh` `AFFECTED_SCRIPTS_PRE_PUSH_RATCHET_LANE_PATHS` (~line 1221) and `AFFECTED_PLUGINS_SOLEUR_TEST_READY_RATCHET_LANE_FENCE_TEST_SH_PATHS` (~line 1595)
- `scripts/decompose-check-latency-14041.sh` (the safe invocation is in its header and in the runbook `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` §"On-demand latency decomposition")
- ADR-242 lines ~1224-1229 say "a second UNMEASURED leaves the PR a draft", which this plan amends. ADR-216 §"cancel-superseded-pr-runs" covers the cancel column and the repo-wide reaper.

**Institutional learnings applied:**

- `knowledge-base/project/learnings/workflow-issues/2026-12-17-process-sub-exit-swallowing-symlink-trailing-slash-and-always-concurrency-lock.md`: the originating observation for this fix.
- `knowledge-base/project/learnings/2026-11-05-an-implicit-success-in-a-job-level-if-stopped-the-apply-jobs-and-the-evaluators-agreed.md`: job-level `if:` semantics are easy to model wrongly. Test against the parsed workflow and include a control.
- `knowledge-base/project/learnings/workflow-patterns/2026-10-31-a-pattern-grep-guard-is-satisfied-by-dead-branches-pin-the-control-flow-skeleton.md`: a token grep is satisfied by a comment or a dead `||` arm. The census parses YAML and requires a **top-level conjunct**.
- `knowledge-base/project/learnings/2026-12-04-my-guard-named-a-property-and-checked-one-file.md`: this is why the guard is a census, not a check of one file.
- `knowledge-base/project/learnings/2026-12-11-a-ready-guard-run-from-the-plugin-root-scanned-the-main-checkout.md` and `knowledge-base/project/learnings/test-failures/2026-12-02-every-fix-round-fixed-the-instance-until-the-real-engine-became-the-judge.md`: an rc 124 under contention means "not measured", never a verdict.
- `knowledge-base/project/learnings/2026-10-29-editing-a-pr-body-right-after-a-push-cancels-the-push-triggered-ci.md`: `pull_request: edited` triggers this workflow. Editing the PR body during the supersession probe would itself supersede a run and confound the probe.
- `knowledge-base/project/learnings/2026-12-06-shell-wrapper-fd-redirects-and-cross-subtree-affected-edges.md`: `floor` rows are not measurements, so the lane ignores them.

**CLAUDE.md / AGENTS conventions:** `hr-technical-fork-is-not-an-operator-question` (CTO rulings T1-T14), `wg-use-closes-n-in-pr-body-not-title-to` (the PR body says `Ref #14319`, because the follow-through closes it), `cq-write-failing-tests-before` (each guard row is written RED first), `cq-assert-anchor-not-bare-token` (the census asserts a parsed conjunct, not a bare token).

**External research:** skipped. The fix shape is proven by an in-repo control (`oracle-index-check`), and strong local patterns exist. Functional discovery found no community overlap (3 of 3 registries reachable, nothing installed).

**Stack skills:** the detectors would match `soleur:typescript-node` and `soleur:nextjs-react` repo-wide, but this diff is YAML, bash and markdown only, so no `## Stack Skills` section is emitted.

**Overlap note (do not touch):** stale draft PR #13287 (branch `learning-ready-run-guard-quartet`, last updated 2026-12-06) also edits `plugins/soleur/skills/ship/references/ready-run-wait.md`. Whichever PR lands second resolves the conflict; this PR does not touch #13287.

## Proposed Solution

### Phase 1 — Workflow fix (RED census first, then the one-token edits)

1. In `plugins/soleur/test/pr-fanout-ledger.test.sh`, add **Part A row A8 (cancellation census)** and its Part B mutants (Guard 1 below), then run it against the current tree. It must go RED on `pr-quality-guards.yml:quality-advisory`, `skill-security-scan-corpus.yml:calibration` and `validate-vector-config.yml:validate-vector-config`.
   - **Enumerator:** extend the existing PyYAML enumerator (the same pass that derives the firing set). Take every firing workflow that declares a **workflow-level** `concurrency:` key, whatever its `cancel-in-progress` value. For each, emit one record per job whose `if` (as a string, `${{ }}` stripped) matches `always\s*\(\s*\)`, case-insensitive (CTO T12).
     - **Why that scope.** The #14319 defect is a zombie holding a workflow-level lock. The reaper `cancel-superseded-pr-runs.yml` cancels PR runs whatever `cancel-in-progress` says (ADR-216), so `apply-sentry-infra.yml` and `apply-rundevoo-infra.yml` (`cancel-in-progress: false`) can hold their group.
     - **Out of scope.** `tenant-integration.yml` and `vendor-pin-verify.yml` declare concurrency only at job level, on a different job (`:319`, `:159`), so they leave scope.
   - **Precondition (CTO T12, premise corrected at plan review).** The census FAILs if an in-scope workflow that has **at least one job-level `always()` job** also has a `pull_request_target` trigger. The message is `A8: <file> is in scope and triggers on pull_request_target; add a scope rule for that trigger`. This is fail-closed and replaces a per-job `pull_request_target` clause.
     - **Why the narrowing.** T12 assumed no in-scope workflow had that trigger. `cla-evidence.yml` does: it fires on PRs, has a workflow-level `concurrency:` and a `pull_request_target` trigger. It has no job-level `always()` job, so a precondition over every in-scope workflow would fail on today's tree.
     - **Test.** Add a must-PASS harness row for that `cla-evidence.yml` shape, and a RED row that adds an `always()` job to a `pull_request_target` workflow copy.
   - **Scope rule (CTO T9; fail-closed).** A job is out of scope, with no exemption, only when **both** of these hold:
     - **No top-level `||`.** Its job-level `if:` (`${{ }}` stripped; PyYAML already folds block scalars) has no top-level `||`.
     - **A PR-excluding conjunct.** Split on top-level `&&` (outside parentheses and quotes), one conjunct is exactly `github.event_name != 'pull_request'`, or `github.event_name == '<x>'` with `<x>` not in {`pull_request`, `pull_request_target`}.
     - Any other form stays in scope and fails unless exempted: a top-level `||`, `contains(...)`, `startsWith(...)`, the predicate nested in parentheses, or an unparseable expression. An unrecognised predicate must never silently drop a job.
   - **Prototype census at plan time** (PyYAML over the ledger's firing set, re-scoped to T12). It finds 11 in-scope job-level `always()` jobs:
     - 1 already complies: `ci.yml:oracle-index-check`.
     - 3 are this PR's fixes.
     - 5 are the exemptions.
     - 2 are out of scope under the scope rule: `infra-validation.yml:notify-main-failure` (block-scalar `if: |` with top-level `github.event_name == 'push'`; a single-line grep misses it) and `scheduled-real-sdk-ask-probe.yml:file-issue` (top-level `github.event_name != 'pull_request'`; that workflow has a workflow-level `concurrency:` at `:68`, so it is in scope).
     - The census therefore needs no edit beyond the three fixes. Re-run the prototype at work time; the census must match it.
   - **Exemptions:** keyed `<file>:<job-id>`, each carrying a one-line reason. Five in total (CTO T12):
     - `ci.yml:test`: required context, ADR-032 / ADR-276 Decision 4; a skipped required check can pass fail-open.
     - `apply-sentry-infra.yml:sentry-destroy-required` and `apply-rundevoo-infra.yml:rundevoo-destroy-required`: required aggregators (`scripts/required-checks.txt`) the reaper can cancel; ADR-032. #14320 owns any behaviour change to them; these rows only record the status quo.
     - `infra-validation.yml:infra-validate-required`: aggregator; seconds-long, holds only its own workflow's group.
     - `infra-validation.yml:deploy-script-tests-done`: designed SUPERSEDED-CLASS cancellation classifier, `infra-validation.yml:1561-1571`.
   - **One shared splitter (plan review).** The scope rule and the compliance check use one quote-aware, depth-0 splitter. A parenthesis or `&&` inside a `'…'` literal must not change depth, and an unbalanced expression stays in scope.
     - **Lift, do not copy (CTO T12).** Move `_split_top` (`scripts/probe-merge-group-coverage.sh:172`), `_wrapped_in_parens` (`:206`) and `on_of`/`triggers` (`:113-121`) into one shared Python module that both the probe and A8 import.
     - **Condition.** The lift is accepted only if `probe-merge-group-coverage`'s existing test passes **unchanged**. If it does not, stop and record why. A copy is not an acceptable fallback.
     - Do not write a third splitter.
   - **Evaluate inside Python.** Do the scope and compliance evaluation inside the PyYAML enumerator. Emit only `CANC\t<file>\t<job>\t<in|out>\t<complies yes|no>`, never the raw expression. Block-scalar `if:` values contain newlines, and the record stream is line-based TSV read with `awk -F'\t'`.
   - **Compliance:** a record complies only when, after splitting the expression on `&&` at parenthesis depth 0, one conjunct (whitespace-normalised, case-insensitive) equals `!cancelled()`.
   - **Stale exemptions.** An exemption is **stale**, and FAILs, when its key is not an in-scope, non-compliant census record, **for any reason**. That covers a job that is absent, renamed, already compliant, dropped `always()`, or moved out of scope. The last two are what #14320 will likely do to the `*-required` jobs.
   - **Failure messages** (devex F3):
     - Stale row: `A8 stale exemption <file>:<job>: delete the row in EXEMPT (pr-fanout-ledger.test.sh)`.
     - Non-exempt member: `A8 <file>:<job>: add !cancelled() as a top-level && conjunct (advisory jobs are not exempted)`.
   - **Anti-vacuity:** the set of compliant in-scope records must contain exactly `ci.yml:oracle-index-check`, `pr-quality-guards.yml:quality-advisory`, `skill-security-scan-corpus.yml:calibration` and `validate-vector-config.yml:validate-vector-config`. This is pinned as a superset check, so a future compliant job does not redden it. A bare count of 3 would let one fixed job drop out of scope and stay GREEN (simplicity review).
   - **A7 floors.** Do **not** set them to the measured count; that turns A7 red whenever a workflow is legitimately deleted.
     - The floors are derived from the `A0_FLOOR` lower bound: Part A = 15 × 8 + 2 = 122, AB = 122 + 45 Part B = 167, against 223 measured (`pr-fanout-ledger.test.sh:723-735`).
     - Add A8's fixed minimum (5 stale-exemption checks + 1 precondition check + 1 anti-vacuity check + the 3 fixed-job records) and 2 cases per new child-run Part B row to the derivation comment and to both literals.
     - Keep `MIN_CASES="${PR_FANOUT_MIN_CASES:-N}"` on the line directly next to its `if`: `guard-vacuity-floor.test.sh` builds its mutant from that line.
2. Edit the three job `if:` lines:
   - `.github/workflows/pr-quality-guards.yml` `quality-advisory`: `if: always() && !cancelled() && github.event_name == 'pull_request'`. Keep `always()`, because B4a pins it. Update the `quality-advisory` comment block (`:362-373`) with one sentence: `!cancelled()` at job level keeps a superseded run from re-spawning this job and holding the workflow's concurrency group (#14319), and step-level `!cancelled()` does not do this.
   - `.github/workflows/skill-security-scan-corpus.yml` `calibration`: `if: always() && !cancelled() && needs.detect-duplicate.outputs.duplicate != 'true'`.
   - `.github/workflows/validate-vector-config.yml` `validate-vector-config`: same shape.
3. Re-run `pr-fanout-ledger.test.sh` (GREEN), `plugins/soleur/test/ci-path-gating.test.sh` (B4a still GREEN), `scripts/lint-umbrella-aggregate.sh`, `scripts/ci-parked-hold.test.sh`, and `actionlint` on the three workflows.
4. Load `plugins/soleur/skills/ship/references/ci-workflow-authoring.md` before editing workflows. Ship's rule requires it for workflow edits.

### Phase 2 — Ratchet-lane bounds and hint (proposals 1-2; CTO T2, T3, T10)

1. **Tests first** (`scripts/pre-push-ratchet-lane.test.sh`): add a new arm (Guard 2) built on the arm-27 timeout shim, extended so the shim **appends its bound argument to a log file**. Then add the hint rows of Guard 3 (lane side).
2. In `scripts/pre-push-ratchet-lane.sh`:
   - **Detect the override first.** Capture `MEMBER_TIMEOUT_EXPLICIT=${PREPUSH_LANE_MEMBER_TIMEOUT:+1}` before line 136 assigns the default. An empty value counts as not explicit, matching the `:-300` default. Name the compiled default as a constant (for example `MEMBER_TIMEOUT_DEFAULT=300`); do not repeat the literal in comparisons.
   - **Bound formula (CTO T10, superseding T2's verbatim rule).** For each **branch-tier** member, with `derived = ceil(1.5 * measured_s)`:
     - **Not explicit:** `bound = min(COND_TIMEOUT, max(MEMBER_TIMEOUT, derived))`.
     - **Explicit and below the default** (the test seams use 2 and 7): the explicit value wins verbatim.
     - **Explicit and at or above the default:** it is a floor, `bound = min(COND_TIMEOUT, max(explicit, derived))`.
     - **Why.** The ready path's own retry exports 600. Under a verbatim rule, the retry would *lower* the bound for exactly the members proposal 1 targets: `scripts/jump-flip-preflight` (509 s measured, derived 764) and `scripts/test-all-infra-coverage-notice` (466 s, derived 700) would both drop to 600.
   - **Lookup (CTO T10).** `measured_s` comes from `$SCRATCH/scripts/suite-durations.tsv`, the merged tree the member runs from, never the repo root. Use rows whose third field is exactly `measured`. Try two keys in order:
     - **The exact repo path** (`$bf`).
     - **The `run_suite` label** from the same `SUITE_COMMAND` record the lane already enumerates (`pre-push-ratchet-lane.sh:979-1010`). The label is the field before the first tab of `_erest`, verified against `test-all.sh:301` (`SUITE_COMMAND\t<label>\t<argv0>…`). Store it, for example as `SUITE_LABEL["$tok"]`, instead of discarding it. When `MEMBERSHIP_OK=0` the map is empty and the bound stays flat.
     - **Why the label.** The table keys most `scripts/` suites by label: 397 of 430 `run_suite` registrations match only that way, and `scripts/test-all-infra-coverage-notice` cannot be derived from any filename. No `.sh`-stripping heuristic.
   - **Missing data.** An absent or unreadable table, or no matching row, gives the flat bound. That fails toward today's behaviour.
   - **Bound line.** When the bound differs from `MEMBER_TIMEOUT`, print a separate `say "bound member=<name> measured_s=<n> bound_s=<b>"` line before the member runs. Never add a field to `member_line`: the ready verdict block's awk reads `$4 == "verdict=TIMEOUT"` and `$NF == "overloaded=yes"`.
   - **Use the derived bound everywhere.** Pass it to `run_bounded` and to `tally_member`, so the "killed at its Ns timeout" text is correct.
   - **Conditional members are unchanged.** `LANE_BUDGET` is unchanged.
   - **The UNMEASURED hint (`:1309`).** When `MEMBER_TIMEOUT`, `COND_TIMEOUT` and `LANE_BUDGET` all equal their defaults (300/900/1800), keep the hint **byte-for-byte**, because R35 greps that source line. Otherwise emit `hint='bounds already non-default: no lane-side retry; the READY_LANE verdict block decides'`, with no `PREPUSH_LANE_` assignment. Write it as a second `verdict_out` in an `if/else`, so R35's `grep -E '^[[:space:]]*verdict_out "UNMEASURED .*host overloaded at the timeout'` still finds exactly the default line.
   - **Header.** Update the header comment (RECEIPT and TEST SEAMS paragraphs) to document the bound derivation, the `bound` line, and the explicit-override rule.
3. **No `AFFECTED_*` edge for the table.** Do not add `scripts/suite-durations.tsv` to `AFFECTED_SCRIPTS_PRE_PUSH_RATCHET_LANE_PATHS`.
   - **Why.** The lane reads the table at runtime from `$SCRATCH`, and `pre-push-ratchet-lane.test.sh` reads only fixture tables. `changed-path-readers.test.sh` checks git-diff changed-path readers, not suite inputs (its header, `:3-20`). The table changed in 85 commits in 30 days, so the edge would re-run the ~108 s lane suite on each of them with no added coverage.
   - **Comment.** Add a one-line comment in that block stating this (plan review: CTO devex F5, architecture finding 14, simplicity finding 5).
4. **Lane test isolation.** At the top of `scripts/pre-push-ratchet-lane.test.sh`, `unset PREPUSH_LANE_MEMBER_TIMEOUT PREPUSH_LANE_CONDITIONAL_TIMEOUT PREPUSH_LANE_BUDGET`. `run_lane` uses `env "$@"` and inherits the caller's environment (`:124`), so a suite run from a shell holding the retry exports would turn the default-bounds rows into false REDs, or false GREENs (architecture finding 17).

### Phase 3 — Ready-path docs and fence (proposals 3-4; CTO T3, T4, T11; #14072 ARCH-E1 folded)

1. **Fence tests first** (`plugins/soleur/test/ready-ratchet-lane-fence.test.sh`, Guard 3). Update R32/R33 to the new texts and add new rows (Test Scenarios). Harness changes the existing suite needs (architecture findings 4, 5, 18):
   - **Re-target GU5 and GU6** (`:754-755`). They search the doc for the `RETRY=` spent assignment and the `echo "${PREPUSH_LANE_BUDGET:-default}" > "$D/bounds"` write, both of which this PR rewrites. Without this they fail with "mutation did not land".
   - **Extract the new fence.** Add `loadwait:ready-ratchet-lane-loadwait` to the extraction `for bm` list (`:72-73`).
   - **Floor.** Update `FLOOR=154` and its derivation comment (`:763-765`) by the new rows.
   - **Seams on `run_block`.** Add `RATCHET_READY_MODE="${RLF_MODE:-}"` next to `PREPUSH_LANE_BUDGET="${RLF_BUDGET:-}"` (`:142`), plus `PREPUSH_LANE_LOADAVG_FILE`/`PREPUSH_LANE_CORES` from `RLF_LOADAVG`/`RLF_CORES`. Every load-wait row pins both. The sandbox PATH has no `getconf`, `nproc` or `seq`, and a test must never read the host's `/proc/loadavg`.
2. **`ready-run-wait.md`, step 2.** Add one sentence after the wait fence: run the fence exactly as written and append nothing. After `RATCHET_READY settled`, the next lane action is step 3. Only a `READY_LANE` line from step 3 decides retry, load-gated run, draft or ready. Raw `RATCHET_LANE` lines in `$D/out`, including the lane's `hint=`, are diagnostics only.
3. **`ready-run-wait.md`, launch fence.** Write `${RATCHET_READY_MODE:+$RATCHET_READY_MODE:}${PREPUSH_LANE_BUDGET:-default}` to `$D/bounds` in place of `${PREPUSH_LANE_BUDGET:-default}`. No mode validation or refusal branch: any value containing `:` is terminal at the verdict fence, so a mistyped mode fails safe to draft (simplicity finding 7). This closes #14072 ARCH-E1 for the load-gated run: its marker survives in `$D/bounds`, so the cap is machine-visible.
4. **`ready-run-wait.md`, verdict fence (CTO T11).** Replace the two-state RETRY logic with three states read from `$D/bounds`:
   - `""` or `default` → the existing `READY_LANE retry: …` line, unchanged.
   - any value containing `:` (the load-gated run) → the **unchanged** `READY_LANE retry spent: leave the PR a draft`. There is one stop line, and it is the existing one, so `SPENT_LINE` does not change.
   - any other value (the raised-bounds retry) → a new verb, worded exactly: `READY_LANE load-wait: run the load-wait block; on load-ok run the launch block once with export RATCHET_READY_MODE=load-gated PREPUSH_LANE_MEMBER_TIMEOUT=600 PREPUSH_LANE_CONDITIONAL_TIMEOUT=1800 PREPUSH_LANE_BUDGET=3600 in the same Bash call; on load-timeout leave the PR a draft`.
   - **R35 is extended** so every copy of the three retry bounds stays equal: the lane hint, the `READY_LANE retry:` line and the `READY_LANE load-wait:` line. The step-5 prose does not restate the values.
5. **`ready-run-wait.md`, new load-wait fence** (`<!-- ready-ratchet-lane-loadwait:start -->`). Run it with the Monitor tool, `timeout_ms: 1800000`.
   - **Poll count, not wall clock (CTO T11).** `n=0; until [ "$n" -ge 29 ]; do …; sleep 60; n=$((n+1)); done`. 29 polls is 1740 s, inside the Monitor's 1800000 ms maximum, so the terminal line is never lost to a Monitor kill.
   - **Load check.** Each poll compares load5 (field 2 of `${PREPUSH_LANE_LOADAVG_FILE:-/proc/loadavg}`) with `${PREPUSH_LANE_CORES:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || nproc)}`, strictly `<`. A non-numeric load or core count means keep waiting; the poll cap still bounds it.
   - **Output.** It ends with `RATCHET_READY load-ok load5=<x> cores=<n>` or `RATCHET_READY load-timeout load5=<x> cores=<n>`. The seam names reuse the lane's documented test seams.
   - **On `load-ok`,** run the launch block once with the exports printed on the `READY_LANE load-wait:` line, then steps 2 and 3. **On `load-timeout`,** leave the PR a draft and report the line.
   - **Caps.** The load-wait Monitor sits outside the four-wait cap and has its own 29-poll cap. The load-gated run has the usual four-wait cap.
   - **Worst case (CTO T11 c).** State it in the doc, computed from the caps: about 5.5 h of ready-path wall clock before the draft outcome. That is the first run (2 waits, 3600 s), plus the retry (4 waits, 7200 s), plus the load wait (1740 s), plus the load-gated run (4 waits, 7200 s). The session keeps waiting through it; ending the turn mid-protocol was rejected (CTO T11 d).
6. **`ready-run-wait.md`, UNMEASURED bullet.** Rewrite its last sentences to match:
   - It is one raised-bounds retry plus at most one load-gated run, then draft.
   - Never relaunch on a raw hint.
   - Applies in every mode (interactive, headless, autonomous). This is not an operator question (CTO T4).
7. **`rely-on-ci-reply.md` item 5.** On `READY_LANE load-wait`, follow the line: the load-wait, then one load-gated run. On `READY_LANE retry spent`, leave the PR a draft and say so; do not re-run the lane.
8. **Byte ceilings.** No `skill-body-budget.json` entry covers either reference at plan time. Re-check any other budget lint at work time (sharp edge).

### Phase 4 — Learning (proposal 5)

Create `knowledge-base/project/learnings/workflow-issues/2026-12-17-a-ratchet-lane-member-bounded-below-its-measured-runtime-is-never-measured.md` with the proposal's frontmatter and Symptoms/Prevention text. Update Prevention (1) and (2) to point at the shipped mechanisms: the verdict block, the load-wait fence and the derived bound.

Put the companion finding in the existing always()-lock learning, not in this lane-bounds one: `knowledge-base/project/learnings/workflow-issues/2026-12-17-process-sub-exit-swallowing-symlink-trailing-slash-and-always-concurrency-lock.md` already holds that finding (simplicity finding 13). Add one line: a job started through job-level `always()` after a run is cancelled runs its step-level `!cancelled()` steps anyway, so the guard must be on the job. Cite the two run pairs as data.

### Phase 5 — Architecture records

- **ADR-242:** add a dated 2026-12-17 amendment (`soleur:architecture`). It covers branch-tier member bounds derived from `suite-durations.tsv` (formula, ceiling, explicit override); the non-default-bounds hint; the retry sequence (one raised-bounds retry, one load-gated run, then draft); and the explicit supersession of "a second UNMEASURED leaves the PR a draft". It also records the explicit-override floor rule (CTO T10) and the worst-case ready-path wall clock (about 5.5 h, CTO T11).
- **ADR-216:** add a 2026-12-17 addendum. The ledger guard gains the cancellation census (row A8). Its scope is every pull_request-firing workflow with a workflow-level `concurrency:` block, whatever `cancel-in-progress` says, because the reaper cancels PR runs regardless (CTO T12). The addendum states the rules (scope, stale-exemption rule, top-level-conjunct scope rule) and names the `EXEMPT` literal in `pr-fanout-ledger.test.sh` as the single source of truth for the exemption list. It does not copy the list, which would be a second, unenforced copy (simplicity finding 12).

### Phase 6 — Measurement and PR evidence

1. **Before**, at work start, before pushing the workflow edit. Run the documented safe invocation into the session scratchpad:

   ```bash
   ( set +x; bash scripts/decompose-check-latency-14041.sh --sample 30 --save-fetch <scratch>/decomp-fetch --format markdown > <scratch>/decomp-before.md )
   ```

   Record the pull_request rows for `dependency-review`, `skill-security-scan PR gate` and `quality-guards` (p90, `tail_mean_conc`, `p90_conc`). The script is aggregate-only per ADR-057.
2. **Pre-merge supersession probe on this PR (CTO T13: deterministic, binding).**
   - **When the bug fires.** The zombie only happens when the cancel lands while `detect` is still queued or running. Measured by the advisor consult over the 25 most recent cancelled pull_request runs:
     - **`detect` cancelled (5 runs):** a zombie every time, 23-27 steps, 7-10 min after the cancel.
     - **`detect` succeeded (14 runs):** `quality-advisory` finished before the cancel arrived.
     - **No jobs created (6 runs).**
   - **Why not two quick pushes.** `lefthook.yml:586-588` runs the ratchet lane on every `git push`, which takes minutes, so pushes cannot land seconds apart. `--no-verify` is rejected, because it would log a bypass incident to manufacture a probe.
   - **Steps.**
     - Push the head carrying the workflow edit normally; the ratchet lane runs.
     - As soon as run A of `pr-quality-guards.yml` for that head exists, run `gh run cancel <A>` while `detect` is `queued` or `in_progress`. Record `detect`'s status at the moment of the cancel. Cancelling this PR's own CI run is reversible and touches nothing in production (Class R).
     - Push a trivial successor commit (a spec-file line); this is run B.
     - Read both with `gh api repos/jikig-ai/soleur/actions/runs/<id>/jobs`.
   - **Binding pass:** A's `detect` concluded `cancelled`, AND A's `quality-advisory` concluded `cancelled`, was skipped, or is absent, with 0 steps run. A probe that ran this path and failed is a merge block.
   - **Corroboration:** record B's concurrency wait (first job `created_at` minus run `created_at`). It must be 60 s or less only if B was created within 10 min of A's cancel, the pre-fix zombie window. Otherwise record it with that note.
   - **Negative control:** cite the 5-of-5 pre-fix zombies and the two baseline pairs.
   - Do not edit the PR body during the probe (learning `2026-10-29`).
   - State the claim at job level. `test` is red on a draft by design (ADR-276 Option R), so the probe makes no run-level claim (sharp edge).
3. **PR body:** include the before table, the two baseline pairs (585 s, 618 s), the probe result with run IDs, `Closes #14319` and `Ref #11556`. `Closes` is acceptable because the binding probe plus the census prove the fix (CTO T13).
4. **No post-merge follow-through (CTO T14).** It was cut. The probe in step 2 runs the same workflow content `main` runs after merge (`refs/pull/N/merge`), and the A8 census pins regressions statically. The 30-run re-measure is posted on #11556 by the next epic session and gates nothing.

## Technical Considerations

- **Fail-open safety (P2).** None of the three edited jobs is a required context (`scripts/required-checks.txt`, `scripts/ci-required-ruleset-canonical-required-status-checks.json`). The census's `ci.yml:test` exemption goes stale, and the census goes RED, if `!cancelled()` is ever added to `test`. The ADR-032 prohibition is therefore pinned mechanically.
- **`merge_group` and `push`.** `cancel-in-progress` is false on those events (the ternary is `pull_request`-only), so `cancelled()` is false unless someone cancels by hand. Behaviour on `main` and in the merge queue does not change. `quality-advisory` does not run on `merge_group` anyway.
- **Post-merge workflow validation.** Ship Phase 5.85's `workflow_dispatch` validation does not apply: none of the three edited workflows has a `workflow_dispatch` trigger. The live validation is this PR's own pull_request runs (the probe), plus the merge_group run that executes the merged workflow files.
- **Observability.** No `## Observability` section: the diff touches no `apps/*/server|src|infra` or `plugins/*/scripts/` code and adds no infrastructure. The signals are GitHub's own run/job records, read by the follow-through probe, and the lane's `RATCHET_LANE bound` / verdict lines.
- **Host contention for this PR's own lane run.** The lane run uses the branch's lane script, so the derived bound covers `ci-head-verdict.test.sh` (363 s → 545 s) if it is selected. Before launching, check `/proc/loadavg` against `nproc` (16) and wait until load5 is below 16 (it was 45 at plan time). After `RATCHET_READY settled`, always run step 3. If the lane still comes back UNMEASURED, the documented retry bounds apply (`PREPUSH_LANE_MEMBER_TIMEOUT=600 PREPUSH_LANE_CONDITIONAL_TIMEOUT=1800 PREPUSH_LANE_BUDGET=3600`).
- **NFR.** This lowers required-check latency (the epic's NFR) and hosted-runner waste on the 60-job pool. It has no security or privacy surface.

## User-Brand Impact

- **If this lands broken, the user experiences:** a founder's PR sits longer in review, or a required check posts green without running. The census pins the second failure (fail-open) RED.
- **If this leaks, the user's workflow is exposed via:** nothing. The change touches no user data, secrets or credentials. The supersession probe reads and cancels only this PR's own CI runs.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** CI-config and local dev-tooling change on the maintainers' own repo, with no runtime user surface; a regression costs minutes of CI, not a user incident.

*Scope-out override:* `threshold: none, reason: the touched .github/workflows files change only when an advisory job is skipped after a run is already cancelled, and no required context, secret or user-data path changes.`

## Guard Contract

### Guard 1 — cancellation census (pr-fanout-ledger row A8)

**Property.** In every pull_request-firing workflow that declares a workflow-level `concurrency:` block, every job that can run on a pull_request run and whose job-level `if:` contains `always()` also carries `!cancelled()` as a top-level `&&` conjunct, unless it is one of exactly five named, non-stale exemptions. A job cannot run on a pull_request run when its `if:` has no top-level `||` and has a top-level conjunct `github.event_name != 'pull_request'` or `github.event_name == '<non-PR event>'`.

**Assembly.** One chokepoint: the PyYAML enumerator in `plugins/soleur/test/pr-fanout-ledger.test.sh` over `${PR_FANOUT_WORKFLOWS_DIR:-.github/workflows}/*.yml`. That enumerator already derives the firing set, including the transitive `workflow_run` fixpoint. A8 reads that same firing set, keeps the workflows with a top-level `concurrency:` key whatever their `cancel` flag (the reaper can cancel any of them), and reads every `jobs.<id>.if` of those files. It reads no second list of workflows. The exemption set is one literal in the same file.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove `!cancelled()` from `pr-quality-guards.yml` `quality-advisory` | RED, names `pr-quality-guards.yml:quality-advisory` |
| 2 | Own dispatch: in the workflow copy, strip `always()` from every job-level `if:`, so A8's record list comes back empty. Part B can only mutate the copy (`make_copy` / `mutate_yaml`). | RED on the anti-vacuity set (the stale-exemption FAILs that also appear are allowed by `assert_red`) |
| 3 | Second member: after compliant `calibration`, add an advisory job `extra` with `if: always()` to `validate-vector-config.yml` | RED, names `validate-vector-config.yml:extra` |
| 4 | Move the guard into a disjunct: `always() && (github.event_name == 'x' \|\| !cancelled())` | RED (not a top-level conjunct) |
| 5 | Put `!cancelled()` only in a YAML comment on the `if:` line, applied with a raw `sed` edit (`mutate_yaml` round-trips through `yaml.safe_dump`, which drops comments, so it cannot land this mutant) | RED (the parser drops comments) |
| 6 | Wrapper and case spelling: `if: ${{ Always() && github.event_name == 'pull_request' }}` | RED (case-insensitive, `${{ }}` stripped) |
| 7 | Add `!cancelled()` to required `ci.yml` `test` | RED: stale exemption (pins the ADR-032 prohibition) |
| 8 | Rename the job `deploy-script-tests-done` | RED: stale exemption (absent job) |
| 9 | Flip `skill-security-scan-corpus.yml` to `cancel-in-progress: false` and drop its `!cancelled()` | RED: the scope keys on the workflow-level `concurrency:` key, not on `cancel` (reaper-reachable) |
| 10 | Add an advisory `if: always()` job to `apply-sentry-infra.yml` (`cancel-in-progress: false`, workflow-level concurrency) | RED, names `apply-sentry-infra.yml:<job>` |
| 13 | Add an `if: always()` job to a `cla-evidence.yml` copy (in scope, triggers on `pull_request_target`) | RED on the precondition |
| 11 | Move `github.event_name != 'pull_request'` in `scheduled-real-sdk-ask-probe.yml` job `file-issue` into a `\|\|` disjunct | RED (the scope rule needs a top-level conjunct) |
| 12 | Remove `github.event_name == 'push' &&` from `infra-validation.yml:notify-main-failure` (block-scalar `if: \|`), with a raw `sed` edit so the block scalar survives | RED, names `infra-validation.yml:notify-main-failure` (proves block-scalar `if:` values are enumerated) |

**Predicate rows run as unit calls.** Rows 4 and 6 and harness rows H2, H3, H6 and H7 test the predicate on a string. Run them as direct calls to the scope and compliance predicate (string in, verdict out), not as full-tree child runs. Each child run costs about 2 s on a 41 s suite that sits on the latency epic's own path (simplicity finding 3). Rows that need the enumerator stay child runs.

**Harness rows:** (H1, a one-time harness check under the header `:34-36` convention, not a standing row) point a mutant's child run at the real tree instead of its temp copy: `assert_red` must report `mutant SURVIVED`. `assert_landed` compares the copy with the pristine copy, so it would pass. (H2) must-PASS non-canonical: `if: ${{ !cancelled() && always() }}` (conjuncts swapped, wrapped) is GREEN. (H3) must-PASS: a job with `if: ${{ !cancelled() }}` and no `always()` is not a census member and is GREEN. (H4) must-PASS: `vendor-pin-verify.yml`'s `vendor-pin-required` as committed (job-level concurrency only) is out of scope and GREEN with no exemption. (H5) must-PASS: a synthetic member whose `if: |` block scalar spans two lines and carries `!cancelled()` on the second line is GREEN. (H6) In-scope (RED when it has no `!cancelled()`): a synthetic job `if: always() && (github.event_name == 'push' || x)`, which is parenthesised, so the scope rule does not apply. (H7) In-scope (RED): `if: always() || github.event_name == 'push'`, which has a top-level `||`. (H8) must-PASS: `cla-evidence.yml` as committed (in scope, `pull_request_target`, no `always()` job) does not trip the precondition.

**Anchor.** The exemption set is compared by exact set identity with the five keys, not by a count. A diff that adds a sixth exemption must edit that literal, which the ADR-216 addendum names as the source of truth. That anchor is review-only, not mechanical. Recorded honestly: a single diff can edit both, and CODEOWNERS on `plugins/soleur/test/` is what makes it visible.

### Guard 2 — derived branch-tier member bound

**Property.** A branch-tier lane member with a `measured` row in the merged tree's `scripts/suite-durations.tsv` runs under `min(COND_TIMEOUT, max(B, ceil(1.5 × measured_s)))`. `B` is `MEMBER_TIMEOUT`, or the explicit `PREPUSH_LANE_MEMBER_TIMEOUT` when that is set at or above the default; an explicit value below the default runs verbatim (CTO T10). The row is found by exact repo path, then by the member's `run_suite` label.

**Assembly.** One chokepoint per tier site. The branch-tier dispatch `run_bounded "<bound>" … bash -- "$bf"` (today `:1279`) and its `tally_member … "<bound>"` (today `:1290`) must both take the bound from one helper, for example `branch_bound "$bf"`. The conditional loop (`:859-904`) is deliberately not a member. The bound value flows `branch_bound` → `run_bounded` → the `timeout` binary, which is where the shim observes it.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `branch_bound` returns `MEMBER_TIMEOUT` unconditionally | RED: the shim logs 300 for a 363000 ms row, and no `bound` line appears |
| 2 | Own dispatch: the lookup reads `$REPO_ROOT/scripts/suite-durations.tsv` instead of `$SCRATCH/…` (fixture: the row exists only in the merged tree) | RED |
| 3 | Second member: two branch members, the first without a row (300) and the second with 363000 ms; a helper that caches the first result | RED on the second (expects 545) |
| 4 | Drop the ceiling (row 900000 ms gives 1350) | RED (expects 900) |
| 5 | Accept `floor` rows (a 600000 ms `floor` row) | RED (expects 300) |
| 6 | Drop the label key (fixture row keyed by `run_suite` label `scripts/foo` for member `scripts/foo.test.sh`) | RED (expects the derived bound) |
| 7 | Treat an explicit `PREPUSH_LANE_MEMBER_TIMEOUT=2` as a floor (scaled to 545) | RED (the shim must log 2, with no `bound` line) |
| 9 | Treat an explicit `PREPUSH_LANE_MEMBER_TIMEOUT=600` as verbatim, with a 509000 ms row | RED (expects 764 under the floor rule; the shim must not log 600) |
| 10 | Capture explicitness with `${PREPUSH_LANE_MEMBER_TIMEOUT+1}` (set-but-empty counts) and export it empty | RED (expects the derived bound, not a verbatim empty value) |
| 8 | Add `bound_s=` to `member_line` instead of a separate line | RED: the existing ready fence `members()` / awk rows fail on the shifted `$NF` (cross-suite), plus a lane-suite row asserting `member_line` keeps exactly 5 or 6 fields |

**Harness rows:** (H1) the shim is not on `PATH`: the row asserts the shim log exists and is non-empty, so a missing shim is a FAIL, not a pass. The CRLF/extra-column row was cut at plan review: the generated three-column LF table cannot produce that input.

**Anchor.** The measured value is a committed table that a branch can edit. The ceiling (`COND_TIMEOUT`, 900 s) bounds any self-inflation, and `LANE_BUDGET` (1800 s) is unchanged. A diff that edits both the table and the suite is visible in review as a `suite-durations.tsv` hunk.

### Guard 3 — single retry, one load-gated run, no relaunch hint on raised bounds

**Property.** From a first UNMEASURED (or `ABORT retry=load`), the ready path offers exactly one raised-bounds retry, then exactly one load-gated run after a bounded load wait, then a terminal draft line. No lane verdict line from a run with non-default bounds names a `PREPUSH_LANE_` assignment.

**Assembly.** Two chokepoints. (a) The verdict fence's RETRY selection from `$D/bounds` in `ready-run-wait.md`, written only by the launch fence. (b) The lane's UNMEASURED `verdict_out` in `scripts/pre-push-ratchet-lane.sh`. Both fences are executed verbatim by `ready-ratchet-lane-fence.test.sh`. The lane side is executed by `pre-push-ratchet-lane.test.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | The verdict fence maps every non-default `$D/bounds` to `READY_LANE retry spent: leave the PR a draft` | RED (the bounds=3600 row expects the `READY_LANE load-wait:` line) |
| 2 | The verdict fence ignores the `:` marker (treats `load-gated:3600` like `3600`) | RED (expects the unchanged `READY_LANE retry spent: leave the PR a draft`, with no second `load-wait` line) |
| 3 | The launch fence drops `RATCHET_READY_MODE` from `$D/bounds` | RED (the row launches with the mode exported and asserts `$D/bounds` is `load-gated:3600`) |
| 4 | Second verdict shape: `ABORT reason=budget-exceeded retry=load` under `load-gated:3600` prints the `load-wait` line again | RED (the stop line is expected for both shapes) |
| 5 | The lane's non-default UNMEASURED hint still says `re-launch once with PREPUSH_LANE_MEMBER_TIMEOUT=600 …` | RED (lane-suite row with `PREPUSH_LANE_MEMBER_TIMEOUT=600` exported) |
| 6 | Edit the default hint's bounds | RED (existing R35 parity) |
| 7 | Drop the load-wait fence's poll cap (an unbounded `until`) | RED (row runs the fence with `RLF_LOADAVG` pinned above `RLF_CORES` and the sandbox's 0.1 s `sleep` stub; 29 polls finish well inside `run_block`'s cap and must print `RATCHET_READY load-timeout`) |
| 9 | Change one copy of the retry bounds (for example 600 to 900) in the `READY_LANE load-wait:` line only | RED (extended R35: every copy of the bounds must be equal) |
| 8 | Append `; grep '^RATCHET_LANE' "$D/out"` to the step-2 wait fence | RED (row asserts the wait fence's output is exactly `RATCHET_READY settled`, its last statement that echo) |

**Harness rows:** (H1) an empty load-wait extraction is a FAIL, never a skip (the existing `extract` contract). (H2) must-PASS non-canonical: a loadavg seam at exactly `cores - 0.01` yields `load-ok`, and one at exactly `cores` keeps waiting (and so ends in `load-timeout` after 29 stubbed polls). The comparison is strict `<`, matching the brief's "load5 < cores". (H3) a non-numeric seam value keeps waiting and never prints `load-ok`.

**Anchor.** Not applicable. No stored value is compared; the fence is executed verbatim.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "stop cancelled PR runs from holding concurrency locks via unguarded `if: always()` in .github/workflows/pr-quality-guards.yml" [brief] | Phase 1.2 (pr-quality-guards edit) | mapped |
| 2 | "Guard `jobs.quality-advisory` … with `always() && !cancelled() && github.event_name == 'pull_request'`" [issue #14319] | Phase 1.2 | mapped |
| 3 | "Add a workflow parity test asserting `jobs.quality-advisory` carries `!cancelled()`" [issue #14319] | Phase 1.1, Guard 1 (census row A8; row 1 names quality-advisory) | mapped |
| 4 | "Re-measure with `scripts/decompose-check-latency-14041.sh --sample 30`" [issue #14319] / "Measure before and after … and put the numbers in the PR body" [brief] | Phase 6.1-6.3 (before decomposition; binding supersession probe as the after-measure; the aggregate re-measure goes to #11556, CTO T14) | mapped |
| 5 | "also check other jobs in pr-quality-guards.yml for the same unguarded always() shape" [brief] | Research Reconciliation row 4; Phase 1.2 (siblings, CTO T1) | mapped |
| 6 | "do NOT add `!cancelled()` to required check `jobs.test` in ci.yml" [brief] | Guard 1 exemption `ci.yml:test`, mutation row 7 | mapped |
| 7 | "tick the matching lever box in the epic #11556 body when this lands" [brief] | Post-merge step 2 (progress comment; boxes stay unticked per CTO T6) | mapped (CTO-ruled variant) |
| 8 | "(1) lane-branch-bound-below-measured-duration" [brief] | Phase 2.2, Guard 2 | mapped |
| 9 | "(2) lane-test-bound-vs-duration-and-hint" [brief] | Phase 2.1, Guard 2 rows, Guard 3 rows 5-6 | mapped |
| 10 | "(3) lane-verdict-block-is-sole-decider" [brief] | Phase 3.2, Guard 3 row 8 | mapped |
| 11 | "(4) load-gated-relaunch-after-retry-spent" [brief] | Phase 3.3-3.7, Guard 3 rows 1-4 and 7 | mapped (CTO T4 variant: no operator question) |
| 12 | "(5) learning-lane-unmeasured-by-construction" [brief] | Phase 4 | mapped |
| 13 | "mark each applied via the queue script" [brief] | Post-merge step 3 | mapped |
| 14 | "This PR edits .github/workflows, so ship must run the workflow-run checks." [brief] | Technical Considerations ("Post-merge workflow validation"); Phase 6.2 probe; Phase 1.4 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `.github/workflows/pr-quality-guards.yml` | asks 1-2 | asked |
| `.github/workflows/skill-security-scan-corpus.yml`, `.github/workflows/validate-vector-config.yml` | ask 5 ("same unguarded always() shape") | inferred — justification: CTO T1 ruled the identical one-token defect on the same 60-job runner pool is cheaper to fold than to file. The census (ask 3) would otherwise need two more exemptions that are themselves defects. |
| `plugins/soleur/test/pr-fanout-ledger.test.sh` (A8) | ask 3 | asked (as a census, CTO T1) |
| `scripts/pre-push-ratchet-lane.sh`, `scripts/pre-push-ratchet-lane.test.sh` | asks 8-9 | asked |
| `scripts/lib/test-affected-paths.sh` (comment only) | — | inferred — justification: one comment recording that the lane reads `suite-durations.tsv` at runtime and its suite is fixture-only, so the next author does not add the edge (plan review). |
| shared splitter module (lifted from `scripts/probe-merge-group-coverage.sh`) | ask 3 | inferred — justification: CTO T12 requires one quote-aware splitter shared by A8 and the probe, instead of a third copy. |
| `plugins/soleur/skills/ship/references/ready-run-wait.md`, `plugins/soleur/test/ready-ratchet-lane-fence.test.sh` | asks 10-11 | asked |
| `plugins/soleur/skills/ship/references/rely-on-ci-reply.md` | ask 11 (proposal 4 names "rely-on-ci-reply.md item 5" as a target) | asked |
| learning file | ask 12 | asked |
| ADR-242 amendment, ADR-216 addendum | — | inferred — justification: plan Phase 2.10 (`wg-architecture-decision-is-a-plan-deliverable`). ADR-242 currently states "a second UNMEASURED leaves the PR a draft", which this PR changes. ADR-216 owns the ledger guard this PR extends. |

### Split Assessment

- Subsystems touched: 4: `.github`, `plugins/soleur`, `scripts`, `knowledge-base`
- Planned files: 16 | Estimated changed lines: ~750 (the follow-through, about 1000 lines by its template, was cut at plan review)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — workflow fix + census as one PR, and lane/ready-path proposals 1-5 as a second. **Overridden by the operator's scope decision of 2026-12-17** ("fold all five pending-operator retrospective proposals … into this PR"), recorded as an `operator (scope)` row in `decision-challenges.md`. The `.github` root trips the threshold only because the workflow edit is itself the issue.

## Open Code-Review Overlap

2 open scope-outs touch these files:

- **#14072** (workflow-consumer selector and lane ready-flow P3 residuals) names `scripts/pre-push-ratchet-lane.sh` and `ready-run-wait.md`.
  - **Fold in (partial):** ARCH-E1 ("the 'one retry in total' cap depends on `$D/bounds`, which a launch without the raised exports resets"). The load-gated marker in `$D/bounds` (Phase 3.3) makes the post-retry cap machine-visible. The rest of ARCH-E1 (a hand relaunch without exports still resets to `default`) stays.
  - **Acknowledge:** all other items (selector SEC/CQ/TD rows, ARCH-E2/E3, PAT-3, AN-ESC-*) are different concerns. Note this partial fold in #14072 after merge. It is not a `Closes`.
- **#3829** (CI gate enforcing new Sentry monitor type → sentry-scrub.ts) names `pr-quality-guards.yml`.
  - **Acknowledge:** unrelated concern (a content gate), untouched by a job-level `if:` edit.

## Files to Edit

- `.github/workflows/pr-quality-guards.yml`: `quality-advisory` job `if:` and its comment block
- `.github/workflows/skill-security-scan-corpus.yml`: `calibration` job `if:`
- `.github/workflows/validate-vector-config.yml`: `validate-vector-config` job `if:`
- `plugins/soleur/test/pr-fanout-ledger.test.sh`: row A8, Part B mutants, A7 floors, header ASSEMBLY note
- `scripts/pre-push-ratchet-lane.sh`: `branch_bound` helper, `SUITE_LABEL` capture in the enumeration loop, `bound` line, explicit-override capture and floor rule, UNMEASURED hint split, header
- `scripts/pre-push-ratchet-lane.test.sh`: env `unset` at the top, Guard 2 arm, Guard 3 lane rows
- `scripts/lib/test-affected-paths.sh`: a one-line comment in `AFFECTED_SCRIPTS_PRE_PUSH_RATCHET_LANE_PATHS` saying the lane reads `suite-durations.tsv` at runtime and the suite is fixture-only
- `scripts/probe-merge-group-coverage.sh`: import `_split_top`, `_wrapped_in_parens`, `on_of`/`triggers` from the new shared module (its existing test must pass unchanged)
- `plugins/soleur/skills/ship/references/ready-run-wait.md`: step 2 sentence, launch-fence mode marker, three-state RETRY, load-wait fence, UNMEASURED bullet
- `plugins/soleur/test/ready-ratchet-lane-fence.test.sh`: R32/R33 update, GU5/GU6 re-target, extended R35, load-wait extraction, `RLF_MODE`/`RLF_LOADAVG`/`RLF_CORES` seams, new rows, `FLOOR`
- `plugins/soleur/skills/ship/references/rely-on-ci-reply.md`: item 5
- `knowledge-base/engineering/architecture/decisions/ADR-242-the-local-gate-defaults-to-affected-suites-and-always-on-ratchets.md`: 2026-12-17 amendment
- `knowledge-base/engineering/architecture/decisions/ADR-216-machinery-ledger-and-filing-time-lever.md`: 2026-12-17 addendum

## Files to Create

- `knowledge-base/project/learnings/workflow-issues/2026-12-17-a-ratchet-lane-member-bounded-below-its-measured-runtime-is-never-measured.md`
- A shared Python module holding the lifted splitter (for example `plugins/soleur/test/lib/gha_if_split.py`; pick the path both callers can import, per CTO T12)
- Edit, not create: `knowledge-base/project/learnings/workflow-issues/2026-12-17-process-sub-exit-swallowing-symlink-trailing-slash-and-always-concurrency-lock.md` gets one line (Phase 4)

## Architecture Decision (ADR/C4)

### ADR

- **ADR-242: amend** (2026-12-17). Branch-tier lane member bounds derive from measured durations (formula, 900 s ceiling, explicit override wins). The retry sequence becomes one raised-bounds retry, then one load-gated run after a load5-below-cores wait of at most 1800 s, then draft. This supersedes "a second UNMEASURED leaves the PR a draft". The non-default-bounds hint carries no relaunch assignment.
- **ADR-216: addendum** (2026-12-17). The fan-out ledger guard gains the cancellation census. It covers its scope (every pull_request-firing workflow with a workflow-level `concurrency:` block, because the reaper cancels PR runs whatever `cancel-in-progress` says), the stale-exemption rule, the PR-excluding scope rule, the `pull_request_target` precondition, and a pointer to the `EXEMPT` literal as the single source of truth for the five exemptions. #14320 still owns any behaviour change to the apply-* pair.
- No new ADR: both decisions extend an existing record.

### C4 views

No C4 impact. Checked with a targeted grep of `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}` for `pr-quality-guards`, `quality-advisory`, `ratchet`, `pre-push`, `follow-through`/`followthrough`, `sweeper`, `cancel-in-progress` and `concurrency group`: no element models these CI internals. Each class was enumerated:

- **(a) External human actors:** none new. The PR author's PR-head execution boundary (`model.c4:154`) is unchanged, because no step's trust or credential scope changes.
- **(b) External systems:** GitHub Actions only, already the CI substrate; no new vendor.
- **(c) Containers or stores:** none.
- **(d) Access relationships:** none change.
- **Counts:** no workflow or monitor count changes (no workflow added or removed, no monitor). The work phase must back this with a green `plugins/soleur/test/c4-count-parity.test.sh` run.

This is a grep-backed conclusion, not a full read of the three files, and is disclosed as such. deepen-plan or the work phase reads them in full if a reviewer disputes it.

### Sequencing

Both ADR edits ship in this PR, describing the shipped state. No soak-gated status flip.

## Task Design

None. This PR adds no scheduled, event-driven or sweeper-run task. The post-merge follow-through probe was cut at plan review (CTO T14).

## Acceptance Criteria

<!-- founder-stated check: see plan-founder-check.md -->

**Workflow fix**

- [ ] The parsed `jobs.quality-advisory.if` in `pr-quality-guards.yml` has `!cancelled()` as a top-level `&&` conjunct and still contains `always()`. Same for `skill-security-scan-corpus.yml` `calibration` and `validate-vector-config.yml` `validate-vector-config`.
- [ ] `ci.yml` `jobs.test.if` is byte-identical to `origin/main` (`git diff origin/main -- .github/workflows/ci.yml` is empty).
- [ ] `infra-validation.yml` is untouched.
- [ ] `actionlint` is clean on the three edited workflows.

**Guards (written RED before their fixes)**

- [ ] `bash plugins/soleur/test/pr-fanout-ledger.test.sh` is GREEN on the tree. Every Guard 1 matrix row and harness row is RED or PASS as specified. Its A7 line reports the new floor.
- [ ] Before the workflow edits, the same suite was RED, naming exactly the three non-exempt jobs. The PR body quotes the RED excerpt.
- [ ] `bash plugins/soleur/test/ci-path-gating.test.sh`, `bash scripts/ci-parked-hold.test.sh` and `bash scripts/lint-umbrella-aggregate.sh` are GREEN.
- [ ] `bash scripts/pre-push-ratchet-lane.test.sh` is GREEN, including every Guard 2 row and Guard 3 rows 5-6.
- [ ] `bash plugins/soleur/test/ready-ratchet-lane-fence.test.sh` is GREEN, including R35 and Guard 3 rows 1-4, 7 and 8.
- [ ] `scripts/lint-orphan-test-suites.sh` is GREEN after the `test-affected-paths.sh` edit.
- [ ] `plugins/soleur/test/c4-count-parity.test.sh` is GREEN.
- [ ] `probe-merge-group-coverage`'s existing test passes unchanged after the splitter lift.
- [ ] CI's required `test` check is green on the head's `ready_for_review` run. A draft's `test` is red by design (ADR-276 Option R), so the draft runs do not count. That run is the full-battery gate; no bare local full-battery invocation is required.

**Ready-path docs**

- [ ] `ready-run-wait.md` step 2 states that the wait fence runs exactly as written, with nothing appended, and that only step 3's `READY_LANE` line decides.
- [ ] The verdict fence prints the three RETRY states as specified.
- [ ] The load-wait fence exists between `<!-- ready-ratchet-lane-loadwait:start -->` and `:end` markers.
- [ ] `rely-on-ci-reply.md` item 5 matches the new sequence.
- [ ] `grep -c 'do not retry again in this session' plugins/soleur/skills/ship/references/ready-run-wait.md` prints `0`.

**Learning**

- [ ] `knowledge-base/project/learnings/workflow-issues/2026-12-17-a-ratchet-lane-member-bounded-below-its-measured-runtime-is-never-measured.md` exists with the proposal's frontmatter keys (`title`, `module`, `date`, `problem_type`, `component`, `root_cause`, `resolution_type`).

**Measurement**

- [ ] The PR body carries the before-decomposition rows for the three contexts, the two baseline pairs, and the probe result.
- [ ] The binding probe (CTO T13) passes: run A, cancelled by `gh run cancel` while `detect` was queued or in progress, shows `detect` concluded `cancelled` and `quality-advisory` cancelled, skipped or absent with 0 steps. The PR body records B's lag with its 10-min-window note.
- [ ] The PR body says `Closes #14319` and `Ref #11556`.

**Ship-time procedure for this PR (not acceptance criteria)**

These are steps for running ship. They are not properties of the diff, because host load is ambient state (`cq-ac-must-not-depend-on-concurrent-sessions`). The code property under them, that the load-wait fence gates on load5 < cores, is pinned by Guard 3 row 7 over a synthetic loadavg seam.

- Launch the ratchet lane only once `/proc/loadavg` field 2 is below `nproc`.
- Run step 3's verdict block after `RATCHET_READY settled`. Only its `READY_LANE ok` line readies the PR.

## Test Scenarios

**Workflow fix and census (Guard 1)**

- (unit, Guard 1 row 1) Given the census and a temp copy of the workflows with `!cancelled()` removed from `quality-advisory`, when A8 runs, then it FAILs naming `pr-quality-guards.yml:quality-advisory`.
- (unit, Guard 1 rows 3-6) Given a second always()-job, a disjunct placement, a comment-only placement, and a `${{ Always() … }}` spelling, then each is RED.
- (unit, Guard 1 rows 7-8) Given `!cancelled()` added to `ci.yml:test`, or a renamed exempt job, then A8 FAILs as a stale exemption.
- (unit, harness H2-H3) Given swapped conjuncts in a `${{ }}` wrapper, or a `!cancelled()`-only job, then A8 is GREEN.
- (integration, Phase 6.2, job-level claim only) Given the fixed head pushed and its run A cancelled with `gh run cancel` while `detect` is queued, then A's `detect` concludes `cancelled` and A's `quality-advisory` runs 0 steps. Successor B's first-job lag is recorded as corroboration. This is the binding regression check for #14319's bug.
- (unit, Guard 1 scope) Given `vendor-pin-verify.yml` as committed (job-level concurrency only), and `cla-evidence.yml` as committed (`pull_request_target`, no `always()` job), then A8 is GREEN for both. Given an `always()` job added to the `cla-evidence.yml` copy, then A8 FAILs on the precondition.

**Derived lane bound (Guard 2)**

- (unit, rows 1 and 3) Given a branch member with a 363000 ms `measured` row in the merged tree, then the shim logs `545` and the lane prints `RATCHET_LANE bound member=<m> measured_s=363 bound_s=545`. A second member without a row logs `300`.
- (unit, rows 4-7, 9-10) Ceiling 900; `floor` row ignored; a row keyed by the `run_suite` label is matched; explicit `PREPUSH_LANE_MEMBER_TIMEOUT=2` gives 2 and no bound line; explicit 600 with a 509000 ms row gives 764; an exported empty value gives the derived bound.
- (unit) Given no `scripts/suite-durations.tsv` in the merged tree, then every branch member runs at `MEMBER_TIMEOUT` and no bound line is printed.

**Retry sequence (Guard 3)**

- (unit, row 5 and R35) Given an overload fixture with default bounds, then the UNMEASURED hint is the existing default text, byte-identical, and R35 passes. With `PREPUSH_LANE_MEMBER_TIMEOUT=600` exported, the hint contains no `PREPUSH_LANE_`.
- (unit, rows 1-4) Given `$D/bounds` = `default`, then the verdict fence prints the retry line. Given `3600`, it prints the `READY_LANE load-wait:` line. Given `load-gated:3600` (or any value containing `:`), it prints the unchanged `READY_LANE retry spent: leave the PR a draft`, for both the UNMEASURED and the `ABORT retry=load` shapes. No verdict file is written in any of these.
- (unit, row 7, H2, H3) Given `RLF_LOADAVG` at load5 32 and `RLF_CORES=16` with the stubbed `sleep`, then the load-wait fence prints `RATCHET_READY load-timeout` after 29 polls. At 15.99 on 16 it prints `RATCHET_READY load-ok`. At 16.00, or with a non-numeric value, it keeps waiting and ends in `load-timeout`.
- (unit, row 8) Given the step-2 wait fence extracted verbatim, then its entire output is `RATCHET_READY settled`.
- (unit) Given the launch fence with `RLF_MODE=load-gated`, then `$D/bounds` is `load-gated:<budget>`. With `RLF_MODE=bogus`, it is `bogus:<budget>`, which the verdict fence treats as terminal (fails safe to draft).

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** The CTO ruled T1-T9 on 2026-12-17 and T10-T14 on 2026-12-18 (rulings in `decision-challenges.md`):

- **T1, T7, T9, T12:** fold the two advisory siblings. The census covers PR-firing workflows with a workflow-level `concurrency:` block, whatever `cancel-in-progress` says, with five exemptions, a stale-exemption rule, a fail-closed PR-excluding scope rule, a `pull_request_target` precondition, and one shared splitter.
- **T2, T10:** derived branch-tier bound at 1.5 times the measured duration, ceiling `COND_TIMEOUT`, keyed by path then `run_suite` label. An explicit bound below the default is verbatim; at or above it is a floor.
- **T3:** split the lane hint on non-default bounds; keep the default text byte-identical for R35.
- **T4, T11:** no operator question. One raised-bounds retry, then a `READY_LANE load-wait` of at most 29 polls, then one load-gated run, then the single stop line.
- **T5, T8, T13, T14:** live before-measure plus a deterministic, binding supersession probe; `Closes #14319`; no post-merge follow-through.
- **T6:** leave the epic boxes unticked; post an append-only progress comment.

Product, Marketing, Legal, Finance, Operations, Sales and Support: no implications. This is CI and dev-tooling on the maintainers' own repository, with no user-facing surface, no data processing and no spend. No UI-surface file is in the Files lists, so the mechanical Product/UX override does not fire.

## Post-merge (agent-run)

1. Confirm the merge_group run of this PR's merge commit went green, and that #14319 closed through `Closes #14319`.
2. **Epic progress (CTO T6).** Post one comment on #11556; do not edit the body or tick any box:
   - `A4 partial: #14319 — cancelled PR runs no longer hold the pr-quality-guards group (+2 sibling advisories, census in the fan-out ledger guard); job ordering not addressed.`
   - `E2 partial: #14319 — local ratchet-lane branch-tier member bounds derive from suite-durations.tsv; CI-side flag-on-land not addressed.`
3. **Retrospective proposals.** For each of the five ids (`lane-branch-bound-below-measured-duration`, `lane-test-bound-vs-duration-and-hint`, `lane-verdict-block-is-sole-decider`, `load-gated-relaunch-after-retry-spent`, `learning-lane-unmeasured-by-construction`):
   - **Approve.** `decide --decision approve` refuses when `HEADLESS_MODE=true` or `--headless`. It must therefore be run from the operator-attached session, citing the operator's 2026-12-17 scope decision as the rationale. Never set `HEADLESS_MODE=false` to get past the refusal in a headless run; in that case the items stay `pending-operator` and the summary says so.
   - **Apply.** Once each is `approved` and `gh pr view <N> --json state` reads `MERGED`, run `bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh apply --id <id> --pr <N> --rationale "applied in PR #<N>" --queue-dir /data/git-repositories/jikig-ai/soleur/.soleur/retrospective-proposals`. `apply` runs headless, and each prints `applied <id> pr=<N>`.
4. **#14072.** Comment that ARCH-E1 is partially folded (the load-gated marker), not closed.
5. **Next in the epic** (one PR per issue, in order): #14320, then #14159 (unblocks #14252), then #13881. The `ci/tunnel-connector-drift` issue is out of scope and belongs to the tunnel holder flip work.

## Success Metrics

- `concurrency_wait_s` on the PR surface for the three pr-quality-guards required contexts falls from a `tail_mean_conc` of 363-481 s toward roughly 0-15 s. This is measured by the next 30-run decomposition, posted on #11556, and does not gate this PR.
- No ready-path session improvises a third lane run. Every lane decision line in a session is a `READY_LANE` line.

## Dependencies & Risks

- **Risk: GitHub's semantics for job-level `cancelled()` differ from the in-repo control.** Mitigation: the PR supersession probe measures it on this PR before merge.
- **Risk: #14320 restructures `sentry-destroy-required` or `rundevoo-destroy-required`.** It will likely drop `always()` from those jobs. Their exemptions then go stale (not an in-scope non-compliant record), and A8 fails with the delete-the-row message. That is the census working: #14320 deletes those exemption rows in the same PR.
- **Risk: a rebase conflict with stale draft #13287** on `ready-run-wait.md`. This PR does not touch #13287.
- **Dependency:** none blocking.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. This one is filled (`none`, with the scope-out reason).
- **R35 parity.** Keep the default-bounds UNMEASURED `verdict_out` line byte-identical, and keep it the only line matching `^[[:space:]]*verdict_out "UNMEASURED .*host overloaded at the timeout`. Give the non-default variant different wording so the grep cannot match it.
- **`member_line` field positions are an ABI.** The ready verdict fence's awk keys on `$2`, `$4` and `$NF`. The bound goes on its own `RATCHET_LANE bound …` line, whose `$2` (`bound`) never equals `member=<m>`.
- **A7 floors.** Adding A8 rows and Part B mutants raises the assertion count. Extend the `A0_FLOOR`-based derivation (Phase 1.1), never set the measured count, or A7 reddens when a workflow is legitimately deleted.
- **Do not edit the PR body during the supersession probe.** `pull_request: edited` re-triggers this workflow, which would supersede a run and confound the measurement.
- **The draft `test` leg is red by design** (ADR-276 Option R). The probe's claim is job-level only.
- **Lane runs on this host are load-sensitive** (load5 was 27-45 at plan time on 16 cores). Gate the launch on load5 being below 16. On UNMEASURED, use the retry bounds and never relaunch on the raw hint. With this PR's own derived bound, `ci-head-verdict.test.sh` gets 545 s, but a loaded host can still exceed that.
- **Byte ceilings.** At plan time `plugins/soleur/test/skill-body-budget.json` holds no entry for `ready-run-wait.md` or `rely-on-ci-reply.md` (`grep -c` printed 0). Re-check at work time against any other budget lint before adding prose.
- **`Closes #14319`.** The binding probe plus the census prove the fix (CTO T13), so the PR body closes the issue directly.
- **Probe cancel timing.** `detect` takes only seconds. Poll `gh run list --workflow pr-quality-guards.yml --branch <branch> --limit 1` right after the push, and cancel run A the moment it shows. If `detect` had already finished when the cancel landed, the trial does not exercise the bug path: push another head and repeat, and record each attempt.
- **Sharp-edges catalogue pass (Phase 6.5)** was applied as a targeted pass: a keyword search over `plan-sharp-edges.md` for workflow, `always()`/`cancelled()`, concurrency, census, reader-declaration, canary, measurement and post-merge-program entries, with the hits folded in above. It was not a full five-page read; this is disclosed.
