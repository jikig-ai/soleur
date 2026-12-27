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

## Enhancement Summary

**Deepened on:** 2026-12-18
**Sections enhanced:** 9 (Phase 1, Phase 3, Guard Contract Guards 1-3, Observability (new), Technical Considerations, Files to Edit/Create, Test Scenarios, Research Reconciliation, Conventions)
**Agents used:**
- a realism and self-audit pass (§4.45);
- `soleur:engineering:review:test-design-reviewer`;
- a precedent and citation pass (§4.4 plus the quality checks: line citations, `gh` issue and PR states, rule IDs);
- a GitHub Actions docs fetch. Context7 was over its monthly quota, so no Context7 query ran.

Before this pass, plan review (architecture-strategist, code-simplicity-reviewer, the CTO devex seat) and CTO rulings T7-T14 had already reshaped the plan; see `decision-challenges.md`.

### Key Improvements

1. **Guard 1: one decision function.** Every census decision goes through one `classify()` in `scripts/lib/gha_if_split.py`, which the enumerator and the unit rows share. Before this, a naive substring check in the enumerator would have passed every child row while the unit rows tested unused code.
2. **Guard 1: honest stale cases.** The stale-exemption rows now cover the two cases #14320 will actually hit: an exempt job that drops `always()`, and one that moves out of scope. A quote-aware splitter row is also added.
3. **Guard 2: rows that test what they name.**
   - Bound assertions select the member's own shim line. `worktree add` and the probes also go through `run_bounded`, so unscoped "logs N" assertions false-passed or false-failed.
   - The label row gets the stub `test-all.sh` it needs.
   - The `member_line` row asserts the real 7-field TIMEOUT line, which also pins `tally_member`.
   - Rows are added for lookup order, the `>=` boundary and ms truncation.
4. **Guard 3: no wall-clock dependence.** Load-wait rows count sleep-stub calls, pin distinct per-field loadavg values, and assert the printed values. `gmrow` literals are made unique, because the retry and load-wait lines now share a substring.
5. **Observability section added.** deepen-plan Phase 4.7 applies, because the plan edits `scripts/*.sh` and workflows.
6. **The lifted splitter has a home.** It lives in `scripts/lib/` (the `scripts/lib/` convention), imported via the caller's own `SCRIPT_DIR`, and the probe test's sandbox copies it.

### New Considerations Discovered

- **The T12 precondition premise was wrong.** `cla-evidence.yml` is in scope and triggers on `pull_request_target`. The precondition was narrowed to in-scope workflows that have a job-level `always()` job.
- **The probe's existing test must change by one line.** Its `env -i` sandbox copies only the engine, so `build_pristine()` must also copy the module (recorded as pending-assumed in `decision-challenges.md`).
- **GitHub's docs give the mechanism but not the timing.** They state that `always()` "returns `true`, even when canceled" and that a concurrency group holds "at most one running job or workflow … at any time". They do not document whether a new run waits for the cancelled run's `always()` jobs. The live run pairs and the `oracle-index-check` control remain the authority.
- **Every cited line number checks out except one:** fence-test `:142` is `run_block() {`, and the assignment is at `:144`. All ten cited issues and PRs are in the states the plan claims, and all six cited rule IDs exist.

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
| "Check other jobs in pr-quality-guards.yml for the same shape" | Only `quality-advisory` (line 376) carries a job-level `always()` in that file. Repo-wide, among PR-firing workflows with a workflow-level `concurrency:` block, nine jobs carry `always()` without `!cancelled()`: `ci.yml:test`, `infra-validation.yml:infra-validate-required`, `infra-validation.yml:deploy-script-tests-done`, `infra-validation.yml:notify-main-failure`, `apply-sentry-infra.yml:sentry-destroy-required`, `apply-rundevoo-infra.yml:rundevoo-destroy-required`, `scheduled-real-sdk-ask-probe.yml:file-issue`, `skill-security-scan-corpus.yml:calibration` and `validate-vector-config.yml:validate-vector-config`. A tenth in-scope job, `ci.yml:oracle-index-check`, already complies. | CTO T1: fold the two advisory ones and exempt the other three. CTO T12 sets the census scope: PR-firing workflows with a workflow-level `concurrency:` block, whatever `cancel-in-progress` says, because the reaper cancels PR runs regardless. That adds two required-aggregator exemptions (`apply-sentry-infra.yml:sentry-destroy-required`, `apply-rundevoo-infra.yml:rundevoo-destroy-required`). `tenant-integration.yml` and `vendor-pin-verify.yml` leave scope: their concurrency is job-level only, so a zombie there burns runner minutes but holds no workflow lock. A scope rule removes two PR-excluded jobs. No additional workflow edits. |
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

**CLAUDE.md / AGENTS conventions:** `hr-technical-fork-is-not-an-operator-question` (CTO rulings T1-T14), `wg-use-closes-n-in-pr-body-not-title-to` (the PR body says `Closes #14319`, CTO T13), `cq-write-failing-tests-before` (each guard row is written RED first), `cq-assert-anchor-not-bare-token` (the census asserts a parsed conjunct, not a bare token).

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
     - **Lift, do not copy (CTO T12).** Move only `_split_top` and `_wrapped_in_parens` (anchors `def _split_top`, `def _wrapped_in_parens` in `scripts/probe-merge-group-coverage.sh`) into `scripts/lib/gha_if_split.py`; `on_of`/`triggers` stay in the probe because mutant H1 seds `for k in ("on", True):` inside the engine copy (CTO, 2026-12-18), and the census reads triggers itself, and add `classify(if_str) -> (member, in_scope, complies)` there (Guard 1 Assembly). The probe's `_term`, `_conj` and `_expr` stay in the probe and import the lifted helpers.
     - **Location and import (deepen-plan precedent check).** There is no precedent for a `scripts/` file importing from `plugins/soleur/test/lib/`. The in-repo convention for a `scripts/` module is `scripts/lib/` with a path derived from the script's own location: `scripts/lint-encryption-posture.py:105-110` and `scripts/lint-rule-bodies.py:65`. The probe runs its Python from a stdin heredoc (`exec python3 - "$ROOT" <<'PY'`), which has no `__file__`. Pass the bash `SCRIPT_DIR` in as an argument, and insert `"$SCRIPT_DIR/lib"` into `sys.path`. Do not use the repo root, because the probe's test runs it under `env -i` from a sandbox root. A8's heredoc does the same with its own script directory.
     - **Sandbox copy.** `plugins/soleur/test/required-checks-merge-group-coverage.test.sh` `build_pristine()` (`:73-81`) copies only the engine and its inputs into `$PRISTINE`. Extend it to copy `scripts/lib/gha_if_split.py`, otherwise the lifted import fails inside every sandboxed row. This is the one permitted edit to that test. It adds no assertion and changes none, so "passes unchanged" means every existing assertion and mutant, untouched, stays GREEN. The existing `eng_mutate` anchors (`return "merge_queue" in stripped`, `strip_hcl_comments(text)`, `"!true", "!1", `, `return can_run and (positive or status)`, `if not terminated:`) touch none of the lifted functions, and H1's `for k in ("on", True):` anchor stays in the probe because `on_of` is not lifted.
     - **Condition.** The lift is accepted only if `probe-merge-group-coverage`'s existing assertions pass with only the `build_pristine` copy added. If they do not, stop and record why. A copy of the splitter is not an acceptable fallback.
     - Do not write a third splitter.
   - **Evaluate inside Python.** Do the scope and compliance evaluation inside the PyYAML enumerator. Emit only `CANC\t<file>\t<job>\t<in|out>\t<complies yes|no>`, never the raw expression. Block-scalar `if:` values contain newlines, and the record stream is line-based TSV read with `awk -F'\t'`.
   - **Compliance:** a record complies only when, after splitting the expression on `&&` at parenthesis depth 0, one conjunct (whitespace-normalised, case-insensitive) equals `!cancelled()`.
   - **Stale exemptions.** An exemption is **stale**, and FAILs, when its key is not an in-scope, non-compliant census record, **for any reason**. That covers a job that is absent, renamed, already compliant, dropped `always()`, or moved out of scope. The last two are what #14320 will likely do to the `*-required` jobs.
   - **Failure messages** (devex F3):
     - Stale row: `A8 stale exemption <file>:<job>: delete the row in EXEMPT (pr-fanout-ledger.test.sh)`.
     - Non-exempt member: `A8 <file>:<job>: add !cancelled() as a top-level && conjunct (advisory jobs are not exempted)`.
   - **Anti-vacuity:** the set of compliant in-scope records must contain at least `ci.yml:oracle-index-check`, `pr-quality-guards.yml:quality-advisory`, `skill-security-scan-corpus.yml:calibration` and `validate-vector-config.yml:validate-vector-config`. This is pinned as a superset check, so a future compliant job does not redden it. A bare count of 3 would let one fixed job drop out of scope and stay GREEN (simplicity review).
   - **A7 floors.** Do **not** set them to the measured count; that turns A7 red whenever a workflow is legitimately deleted.
     - The floors are derived from the `A0_FLOOR` lower bound: Part A = 15 × 8 + 2 = 122, AB = 122 + 45 Part B = 167, against 223 measured (`pr-fanout-ledger.test.sh:721-735`).
     - Add A8's fixed minimum (5 stale-exemption checks + 1 precondition check + 1 anti-vacuity check + the 3 fixed-job records + the 2 named scope PASS lines) and 2 cases per new child-run Part B row (11 after deepen-plan: rows 1-5, 7, 8, 10, 12-14) to the derivation comment and to both literals. The `classify` unit rows are Part B only and add 1 case each.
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
   - **Seams on `run_block`.** Add `RATCHET_READY_MODE="${RLF_MODE:-}"` next to `PREPUSH_LANE_BUDGET="${RLF_BUDGET:-}"` (the `PREPUSH_LANE_BUDGET="${RLF_BUDGET:-}"` assignment inside `run_block() {`), plus `PREPUSH_LANE_LOADAVG_FILE`/`PREPUSH_LANE_CORES` from `RLF_LOADAVG`/`RLF_CORES`. Every load-wait row pins both. The sandbox PATH has no `getconf`, `nproc` or `seq`, and a test must never read the host's `/proc/loadavg`.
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
   - **Arithmetic (deepen-plan).** Guard both values with a numeric regex first (`[[ $l =~ ^[0-9]+([.][0-9]+)?$ ]]`, and for cores `^[0-9]+$`), then compare with `awk -v l="$l" -v c="$c" 'BEGIN{exit !(l<c)}'`. That is the lane's own `timeout_load` float-compare idiom, with the operator flipped. Never use `$(( ))` or `-lt`, which crash or misread a float under `set -e`.
   - **Precedent divergences, all deliberate.** The precedents are `lane_load1`/`timeout_load` in `pre-push-ratchet-lane.sh`, `review-scan-gate.sh` (~598-632) and `audit-suite-reads.sh` (~715-723).
     - **Field.** All three read load1 (field 1). This fence reads load5 per the brief ("load5 < cores"), and Guard 3 row 7 pins the field with distinct per-field seam values.
     - **Non-numeric values.** All three fail open (`unknown` means proceed). This fence fails closed (keep waiting), because a launch on an unknown load is exactly what the retry is guarding against.
     - **Comparison.** `timeout_load` uses `>`, while this fence uses strict `<`: exactly equal keeps waiting (H2).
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

## Observability

```yaml
liveness_signal:
  what: the pr-quality-guards required check runs (quality-guards, dependency-review, skill-security-scan PR gate) are created within seconds of a PR push instead of waiting behind a superseded run's quality-advisory job; the A8 census runs on every PR inside the required test check
  cadence: per PR push (pull_request runs); per ready-path ship for the ratchet-lane bound and READY_LANE lines
  alert_target: the PR's required-check status, which blocks merge when the A8 census is RED or a required context never starts; the shipping session's READY_LANE line, which leaves the PR a draft
  configured_in: .github/workflows/pr-quality-guards.yml (workflow concurrency block and the quality-advisory job if), plugins/soleur/test/pr-fanout-ledger.test.sh (row A8), scripts/pre-push-ratchet-lane.sh (branch_bound and the bound line)

error_reporting:
  destination: GitHub Actions check runs on the PR and their logs; this is CI configuration and local dev tooling, so there is no Sentry surface
  fail_loud: "A8 <file>:<job>: add !cancelled() as a top-level && conjunct" or "A8 stale exemption <file>:<job>" in the required test check; "RATCHET_LANE verdict=UNMEASURED" and the READY_LANE load-wait or retry spent lines in the ship session

failure_modes:
  - mode: a new job-level always() job without !cancelled() lands in an in-scope workflow
    detection: A8 census in pr-fanout-ledger.test.sh, run by the required test check on the PR that adds it
    alert_route: red required test check on that PR, naming the file and job
  - mode: a superseded run's advisory job again holds the workflow concurrency group (regression of #14319)
    detection: the concurrency_wait_s column of scripts/decompose-check-latency-14041.sh, re-measured by the next epic session
    alert_route: comment on epic #11556
  - mode: a ratchet-lane branch member is still killed at its timeout under load
    detection: the member line verdict=TIMEOUT overloaded=yes and the lane's UNMEASURED verdict, read by the ready-run-wait.md step-3 verdict block
    alert_route: the READY_LANE line in the shipping session; the PR stays a draft

logs:
  where: GitHub Actions run logs for pr-quality-guards.yml and ci.yml; the lane's output file under the ship session's ready-run directory
  retention: the repository's GitHub Actions log retention; the lane output lasts for the ship session

discoverability_test:
  command: grep -c "always() && !cancelled() && github.event_name == 'pull_request'" .github/workflows/pr-quality-guards.yml
  expected_output: "1"
```

## Technical Considerations

- **GitHub Actions semantics (docs, fetched 2026-12-18).**
  - **Expressions page, "Status check functions".** `always` "returns `true`, even when canceled", and the page recommends `if: ${{ !cancelled() }}` as the alternative to `always()`.
  - **Workflow syntax page, `concurrency`.** "there can be at most one running job or workflow in a concurrency group at any time".
  - **The gap.** The docs do not say whether a cancelled run's post-cancel `always()` job blocks the next run, so the plan relies on the live pairs and the in-repo control.
  - **Sources:** <https://docs.github.com/en/actions/reference/workflows-and-actions/expressions> and <https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax>.
- **Fail-open safety (P2).** None of the three edited jobs is a required context (`scripts/required-checks.txt`, `scripts/ci-required-ruleset-canonical-required-status-checks.json`). The census's `ci.yml:test` exemption goes stale, and the census goes RED, if `!cancelled()` is ever added to `test`. The ADR-032 prohibition is therefore pinned mechanically.
- **`merge_group` and `push`.** `cancel-in-progress` is false on those events (the ternary is `pull_request`-only), so `cancelled()` is false unless someone cancels by hand. Behaviour on `main` and in the merge queue does not change. `quality-advisory` does not run on `merge_group` anyway.
- **Post-merge workflow validation.** Ship Phase 5.85's `workflow_dispatch` validation does not apply: none of the three edited workflows has a `workflow_dispatch` trigger. The live validation is this PR's own pull_request runs (the probe), plus the merge_group run that executes the merged workflow files.
- **Observability.** See `## Observability` below. deepen-plan Phase 4.7 applies because the files to edit include `scripts/*.sh` and `.github/workflows/*`.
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

**Property.** In every pull_request-firing workflow that declares a workflow-level `concurrency:` block, every job that can run on a pull_request run and whose job-level `if:` contains `always()` also carries `!cancelled()` as a top-level `&&` conjunct, unless it is one of exactly five named, non-stale exemptions. A job cannot run on a pull_request run when its `if:` has no top-level `||` and has a top-level conjunct `github.event_name != 'pull_request'` or `github.event_name == '<non-PR event>'`. An exempt key that is not an in-scope, non-compliant record, for any reason, fails.

**Assembly.** Two pieces, one decision function.
- **Enumeration.** The PyYAML enumerator in `plugins/soleur/test/pr-fanout-ledger.test.sh` runs over `${PR_FANOUT_WORKFLOWS_DIR:-.github/workflows}/*.yml`. It already derives the firing set, including the transitive `workflow_run` fixpoint. A8 reads that same firing set, keeps the workflows with a top-level `concurrency:` key whatever their `cancel` flag (the reaper can cancel any of them), and reads every `jobs.<id>.if` of those files. It reads no second list of workflows.
- **Classification.** Every decision about one `if:` string goes through a single `classify(if_str) -> (member, in_scope, complies)` in the shared module `scripts/lib/gha_if_split.py` (deepen-plan; test-design finding 1). That covers the `${{ }}` strip, the `always()` membership regex, the quote-aware depth-0 split, the scope rule and the compliance check. The enumerator heredoc calls only that function, and the unit rows call the same function.
- **The exemption set** is one literal (`EXEMPT`) in the test file.

**Mutation matrix** (child runs unless marked *unit*; *unit* rows call `classify` directly and run in Part B only, never in Part A, so the ~30 child runs do not repeat them):

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove `!cancelled()` from `pr-quality-guards.yml` `quality-advisory` | RED, names `pr-quality-guards.yml:quality-advisory` |
| 2 | Own dispatch: in the workflow copy, replace `always()` with `true` in every job-level `if:` of the in-scope files from the prototype census (`ci.yml`, `pr-quality-guards.yml`, `skill-security-scan-corpus.yml`, `validate-vector-config.yml`, `apply-sentry-infra.yml`, `apply-rundevoo-infra.yml`, `infra-validation.yml`, `scheduled-real-sdk-ask-probe.yml`) | RED on the anti-vacuity message AND exactly five `A8 stale exemption` lines (the "dropped `always()`" stale case) |
| 3 | Second member: after compliant `validate-vector-config`, add a job named `test` with `if: always()` to `validate-vector-config.yml` | RED, names `validate-vector-config.yml:test` (also catches an exemption lookup keyed on job id alone, since `ci.yml:test` is exempt) |
| 4 | Move the guard into a disjunct: `always() && (github.event_name == 'x' \|\| !cancelled())`. Kept as a **child run**: the one row that proves the enumerator calls the shared `classify` (a naive substring check survives every other child row) | RED (not a top-level conjunct) |
| 5 | Put `!cancelled()` only in a YAML comment: a raw `sed` scoped to the `quality-advisory` `if:` line (`:376`, which already carries a `# advisory PR-only …` comment). Before the child runs, assert that the parsed `jobs.quality-advisory.if` has no `!cancelled()` AND that raw line matches `#.*!cancelled\(\)`, so the row cannot silently degrade into row 1 | RED (the parser drops comments) |
| 6 | *unit* — wrapper and case spelling: `${{ Always() && github.event_name == 'pull_request' }}` | member, in scope, non-compliant |
| 7 | Add `!cancelled()` to required `ci.yml` `test` | RED: stale exemption (pins the ADR-032 prohibition) |
| 8 | Rename the job `deploy-script-tests-done` | RED: stale exemption (absent job) |
| 10 | Add an advisory `if: always()` job to `apply-sentry-infra.yml` (`cancel-in-progress: false`, workflow-level concurrency) | RED, names `apply-sentry-infra.yml:<job>` (the scope does not key on `cancel`) |
| 11 | *unit* — `scheduled-real-sdk-ask-probe.yml` `file-issue`'s real `if:` string with `github.event_name != 'pull_request'` moved into a `\|\|` disjunct | in scope (the scope rule needs a top-level conjunct) |
| 12 | Remove `github.event_name == 'push' &&` from `infra-validation.yml:notify-main-failure` (block-scalar `if: \|`), with a raw `sed` edit so the block scalar survives | RED, names `infra-validation.yml:notify-main-failure` (proves block-scalar `if:` values reach the TSV intact) |
| 13 | Add an `if: always()` job to a `cla-evidence.yml` copy (in scope, triggers on `pull_request_target`) | RED on the precondition |
| 14 | Add a top-level `github.event_name == 'push' &&` conjunct to `infra-validation.yml:infra-validate-required` | RED: `A8 stale exemption infra-validation.yml:infra-validate-required` (the "moved out of scope" stale case #14320 will hit) |

Row 9 (flip `cancel-in-progress` on `skill-security-scan-corpus.yml`) was cut at deepen-plan. It tested the same axis as row 10, and it also tripped A4b, so it was two mutations in one row.

**Harness rows:**
- **(H1)** A one-time harness check under the header `:34-36` convention, not a standing row. Point a mutant's child run at the real tree instead of its temp copy: `assert_red` must report `mutant SURVIVED`. (`assert_landed` compares the copy with the pristine copy, so it would pass.)
- **(H2, *unit*)** must-PASS non-canonical: `${{ !cancelled() && always() }}` (conjuncts swapped, wrapped) complies.
- **(H3, *unit*)** must-PASS: `${{ !cancelled() }}` with no `always()` is not a member.
- **(H5, *unit*)** an `if` string containing `\n` with `!cancelled()` on the second line complies.
- **(H6, *unit*)** `always() && (github.event_name == 'push' || x)` is in scope: the predicate is parenthesised, so the scope rule does not apply.
- **(H7, *unit*)** `always() || github.event_name == 'push'` is in scope: it has a top-level `||`.
- **(H9, *unit*)** `always() && github.event_name != 'pull_request' && contains(github.head_ref, ')') || github.event_name == 'pull_request'` is in scope. A quote-unaware splitter hides the top-level `||` at depth −1 and wrongly scores the job out of scope.
- **Named PASS lines, not separate rows:**
  - `A8 scope: vendor-pin-verify.yml out (no workflow-level concurrency)` and `A8 precondition: cla-evidence.yml has no always() job`. These replace the former H4 and H8; Part A on the tree already requires both green.
  - `A8 anti-vacuity`: the compliant in-scope records **contain at least** `ci.yml:oracle-index-check`, `pr-quality-guards.yml:quality-advisory`, `skill-security-scan-corpus.yml:calibration` and `validate-vector-config.yml:validate-vector-config`. This is a superset check, so a future compliant job does not redden it.

**Anchor.** The exemption set is compared by exact set identity with the five keys, not by a count. A diff that adds a sixth exemption must edit that literal, which the ADR-216 addendum names as the source of truth. That anchor is review-only, not mechanical. Recorded honestly: a single diff can edit both, and CODEOWNERS on `plugins/soleur/test/` is what makes it visible.

### Guard 2 — derived branch-tier member bound

**Property.** A branch-tier lane member with a `measured` row in the merged tree's `scripts/suite-durations.tsv` runs under `min(COND_TIMEOUT, max(B, ceil(1.5 × measured_s)))`.
- `measured_s` is the row's ms value divided by 1000, truncated. So 509421 ms gives 509 s and a bound of 764.
- `B` is `MEMBER_TIMEOUT`, or the explicit `PREPUSH_LANE_MEMBER_TIMEOUT` when that is set at or above the default. An explicit value below the default runs verbatim (CTO T10).
- The row is found by exact repo path, then by the member's `run_suite` label. Path wins when both exist.

**Assembly.** One chokepoint per tier site. The branch-tier dispatch `run_bounded "<bound>" … bash -- "$bf"` (today `:1279`) and its `tally_member … "<bound>"` (today `:1290`) must both take the bound from one helper, for example `branch_bound "$bf"`. The conditional loop (`:859-904`) is deliberately not a member. The bound value flows `branch_bound` → `run_bounded` → the `timeout` binary, which is where the shim observes it.

**Harness mechanics (test-design findings 12, 14, 18, 19).**
- **Member-scoped shim log.** The shim appends `$*`, the arm-15b form. Every bound assertion selects the one log line matching `-- <member path>$` and reads its bound field. `run_bounded "$MEMBER_TIMEOUT"` also wraps `worktree add` (`:416`) and `:780`, and the probes log 90, so an unscoped "logs N" assertion false-passes or false-fails.
- **One shared fixture.** It has up to 12 branch members (`BRANCH_TIER_CAP`), ordered so the member with no row sorts first. Rows 1, 3, 4, 5, 6, 11 and 13 each assert their own member's line from one lane run. Only the env-varied rows (7, 9, 10, 12) need separate runs.
- **Stub `test-all.sh`.** The fixture commits a stub `scripts/test-all.sh` that exits 0 for `--enumerate-commands` in all five groups (scripts, bun, webplat, infra, scripts-heavy). For `scripts` it prints `SUITE_COMMAND\tscripts/foo\tscripts/foo.test.sh`. Without it `MEMBERSHIP_OK=0` and the label map stays empty.
- **How SUT mutations land.** Each matrix row is a standing fixture row. Each SUT mutation is spliced once with the arm-15b idiom: `sed '/^branch_bound()/,/^}/…' "$SUT" > "$MUT"`, a `cmp -s` landed check, and `scripts/lib/*.sh` copied to `$FD/lib`. It runs in an allocated sandbox, and the outcome (rc=1 means caught) is recorded in the PR body.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `branch_bound` returns `MEMBER_TIMEOUT` unconditionally | RED: the member's shim line shows 300 for a 363000 ms row, and no `bound` line appears |
| 2 | Own dispatch: the lookup reads the repo root before `$SCRATCH`. Fixture: the table with a 363000 ms row is committed on the fixture's `main` after branching and pushed (so only the merged tree has it), AND an untracked `scripts/suite-durations.tsv` in the working tree carries 900000 ms for the same member | RED (expects 545; `worktree add HEAD` does not carry untracked files, so only a `$SCRATCH` lookup gets 545) |
| 3 | Second member: the member without a row (300) sorts before one with 363000 ms; a helper that caches the first result | RED on the second (expects 545) |
| 4 | Drop the ceiling (row 900000 ms gives 1350) | RED (expects 900) |
| 5 | Accept `floor` rows (a 600000 ms `floor` row) | RED (expects 300) |
| 6 | Drop the label key (row keyed by `run_suite` label `scripts/foo` for member `scripts/foo.test.sh`, via the stub `test-all.sh`) | RED (expects the derived bound) |
| 7 | Treat an explicit `PREPUSH_LANE_MEMBER_TIMEOUT=2` as a floor (scaled to 545) | RED (the member's line must show 2, with no `bound` line) |
| 8 | Add `bound_s=` to `member_line`, or pass `MEMBER_TIMEOUT` to `tally_member` | RED: a branch member with a 363000 ms row, killed through the `*-to.sh` shim at load 32/16, must give exactly `^RATCHET_LANE member=<m> tier=branch verdict=TIMEOUT seconds=[0-9]+ load=32\.00/16 overloaded=yes$` and the text `killed at its 545s timeout` |
| 9 | Treat an explicit `PREPUSH_LANE_MEMBER_TIMEOUT=600` as verbatim, with a 509000 ms row | RED (the member's line must show 764, not 600) |
| 10 | Capture explicitness with `${PREPUSH_LANE_MEMBER_TIMEOUT+1}` AND compare the raw env value against the default; export it empty | RED (expects the derived bound; the mutant uses an empty value verbatim, and `timeout 0` means no limit) |
| 11 | Lookup order: path row 363000 and label row 600000 for the same member; a mutant that prefers the label | RED (expects 545) |
| 12 | `≥` boundary: `PREPUSH_LANE_MEMBER_TIMEOUT=300` with a 363000 ms row; a mutant using `-gt` | RED (expects 545) |
| 13 | ms rounding: a 363400 ms row; a mutant computing in ms | RED (expects bound 545 and `measured_s=363`) |

**Harness rows:** (H1) the shim is not on `PATH`: the row asserts the shim log exists and is non-empty, so a missing shim is a FAIL, not a pass. The CRLF/extra-column row was cut at plan review: the generated three-column LF table cannot produce that input.

**Anchor.** The measured value is a committed table that a branch can edit. The ceiling (`COND_TIMEOUT`, 900 s) bounds any self-inflation, and `LANE_BUDGET` (1800 s) is unchanged. A diff that edits both the table and the suite is visible in review as a `suite-durations.tsv` hunk.

### Guard 3 — single retry, one load-gated run, no relaunch hint on raised bounds

**Property.** From a first UNMEASURED (or `ABORT retry=load`), the ready path offers exactly one raised-bounds retry, then exactly one load-gated run after a bounded load wait, then a terminal draft line. No lane verdict line from a run with non-default bounds names a `PREPUSH_LANE_` assignment.

**Assembly.** Two chokepoints. (a) The verdict fence's RETRY selection from `$D/bounds` in `ready-run-wait.md`, written only by the launch fence. (b) The lane's UNMEASURED `verdict_out` in `scripts/pre-push-ratchet-lane.sh`. Both fences are executed verbatim by `ready-ratchet-lane-fence.test.sh`. The lane side is executed by `pre-push-ratchet-lane.test.sh`.

**Harness mechanics (test-design findings 20, 22).**
- **Unique literals.** After this PR, `PREPUSH_LANE_BUDGET=3600 in the same Bash call` appears in both the `READY_LANE retry:` and the `READY_LANE load-wait:` lines. Every `gmrow` literal that could match both must include a distinguishing tail, and the row asserts `s.count(old) == 1` before replacing:
  - row 9 uses `; on load-timeout leave the PR a draft`;
  - GU8 uses `; on lane still running`.
- **Load-wait rows.**
  - **Timeout.** Load-wait rows pass `to=60` to `run_block`.
  - **Sleep stub.** It appends to a call log, so each row asserts a call count, not wall-clock time.
  - **Pinned values.** Every row asserts the printed `load5=<x> cores=<n>` equals its pinned values. That catches a row that forgot the pin and fell back to `/proc/loadavg`.
  - **Distinct fields.** Fixtures pin distinct values per field, so a fence reading load1 cannot pass.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | The verdict fence maps every non-default `$D/bounds` to `READY_LANE retry spent: leave the PR a draft` | RED (the bounds=3600 row expects the `READY_LANE load-wait:` line) |
| 2 | The verdict fence ignores the `:` marker (treats `load-gated:3600` like `3600`) | RED (expects the unchanged `READY_LANE retry spent: leave the PR a draft`, with no second `load-wait` line) |
| 3 | The launch fence drops `RATCHET_READY_MODE` from `$D/bounds` | RED (the row launches with `RLF_MODE=load-gated` and asserts `$D/bounds` is `load-gated:3600`) |
| 4 | Second verdict shape: `ABORT reason=budget-exceeded retry=load` under `load-gated:3600` prints the `load-wait` line again | RED (the stop line is expected for both shapes) |
| 5 | The lane's non-default UNMEASURED hint still names a `PREPUSH_LANE_` assignment, or the "all defaults" test checks only `MEMBER_TIMEOUT` | RED. The lane-suite row runs three times, exporting one of `PREPUSH_LANE_MEMBER_TIMEOUT=600`, `PREPUSH_LANE_CONDITIONAL_TIMEOUT=1800` or `PREPUSH_LANE_BUDGET=3600` each time; no hint may contain `PREPUSH_LANE_` |
| 6 | Edit the default hint's bounds | RED (existing R35 parity) |
| 7 | Drop the load-wait fence's poll cap (an unbounded `until`), or read field 1 | RED. Seam `1.00 32.00 1.00` with `RLF_CORES=16` must print `RATCHET_READY load-timeout load5=32.00 cores=16` after exactly 29 sleep-stub calls |
| 8 | Append `; grep '^RATCHET_LANE' "$D/out"` to the step-2 wait fence | RED (the row asserts the wait fence's output is exactly `RATCHET_READY settled`) |
| 9 | Change one copy of the retry bounds (for example 600 to 900) in the `READY_LANE load-wait:` line only | RED (extended R35: every copy of the bounds must be equal) |

**Harness rows:**
- **(H1)** An empty load-wait extraction is a FAIL, never a skip (the existing `extract` contract).
- **(H2)** must-PASS non-canonical; the comparison is strict `<`, matching the brief's "load5 < cores":
  - Seam `32.00 15.99 32.00` on 16 cores yields `load-ok` with **0** sleep calls. That also catches a fence that always waits out the cap.
  - Seam `1.00 16.00 1.00` keeps waiting and ends in `load-timeout` after 29 calls.
- **(H3)** A non-numeric field 2 keeps waiting and never prints `load-ok`.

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
- `scripts/probe-merge-group-coverage.sh`: import `_split_top` and `_wrapped_in_parens` (not `on_of`/`triggers`) from `scripts/lib/gha_if_split.py` via its own `SCRIPT_DIR`
- `plugins/soleur/test/required-checks-merge-group-coverage.test.sh`: `build_pristine()` also copies `scripts/lib/gha_if_split.py` (no assertion changes)
- `plugins/soleur/skills/ship/references/ready-run-wait.md`: step 2 sentence, launch-fence mode marker, three-state RETRY, load-wait fence, UNMEASURED bullet
- `plugins/soleur/test/ready-ratchet-lane-fence.test.sh`: R32/R33 update, GU5/GU6 re-target, extended R35, load-wait extraction, `RLF_MODE`/`RLF_LOADAVG`/`RLF_CORES` seams, new rows, `FLOOR`
- `plugins/soleur/skills/ship/references/rely-on-ci-reply.md`: item 5
- `knowledge-base/engineering/architecture/decisions/ADR-242-the-local-gate-defaults-to-affected-suites-and-always-on-ratchets.md`: 2026-12-17 amendment
- `knowledge-base/engineering/architecture/decisions/ADR-216-machinery-ledger-and-filing-time-lever.md`: 2026-12-17 addendum

## Files to Create

- `knowledge-base/project/learnings/workflow-issues/2026-12-17-a-ratchet-lane-member-bounded-below-its-measured-runtime-is-never-measured.md`
- `scripts/lib/gha_if_split.py`: the lifted splitter helpers plus `classify` (CTO T12; location per the `scripts/lib/` precedent)
- Edit, not create: `knowledge-base/project/learnings/workflow-issues/2026-12-17-process-sub-exit-swallowing-symlink-trailing-slash-and-always-concurrency-lock.md` gets one line (Phase 4)

## Architecture Decision (ADR/C4)

### ADR

- **ADR-242: amend** (2026-12-17). Branch-tier lane member bounds derive from measured durations (formula, 900 s ceiling, explicit override wins). The retry sequence becomes one raised-bounds retry, then one load-gated run after a load5-below-cores wait of at most 29 polls (1740 s), then draft. The worst case is about 5.5 h of ready-path wall clock before the draft outcome. This supersedes "a second UNMEASURED leaves the PR a draft". The non-default-bounds hint carries no relaunch assignment.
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

- [x] The parsed `jobs.quality-advisory.if` in `pr-quality-guards.yml` has `!cancelled()` as a top-level `&&` conjunct and still contains `always()`. Same for `skill-security-scan-corpus.yml` `calibration` and `validate-vector-config.yml` `validate-vector-config`.
- [x] `ci.yml` `jobs.test.if` is byte-identical to `origin/main` (`git diff origin/main -- .github/workflows/ci.yml` is empty).
- [x] `infra-validation.yml` is untouched.
- [x] `actionlint` is clean on the three edited workflows. (structural lint clean with `-shellcheck=`; the 8 embedded shellcheck notes in `pr-quality-guards.yml` are byte-identical on `origin/main`, pre-existing)

**Guards (written RED before their fixes)**

- [x] `bash plugins/soleur/test/pr-fanout-ledger.test.sh` is GREEN on the tree. Every Guard 1 matrix row and harness row is RED or PASS as specified. Its A7 line reports the new floor. (313 passed, 0 failed)
- [x] Before the workflow edits, the same suite was RED, naming exactly the three non-exempt jobs. The PR body quotes the RED excerpt.
- [x] `bash plugins/soleur/test/ci-path-gating.test.sh`, `bash scripts/ci-parked-hold.test.sh` and `bash scripts/lint-umbrella-aggregate.sh` are GREEN. (47 passed; parked-hold selftest ok; umbrella-aggregate OK)
- [x] `bash scripts/pre-push-ratchet-lane.test.sh` is GREEN, including every Guard 2 row and Guard 3 rows 5-6. (326 passed, 0 failed)
- [x] `bash plugins/soleur/test/ready-ratchet-lane-fence.test.sh` is GREEN, including R35 and Guard 3 rows 1-4, 7 and 8. (194 passed, 0 failed)
- [x] `scripts/lint-orphan-test-suites.sh` is GREEN after the `test-affected-paths.sh` edit. (orphan test suites: none; the index edit itself moved to #14372 per the CTO ruling)
- [x] `plugins/soleur/test/c4-count-parity.test.sh` is GREEN. (13 passed)
- [x] `probe-merge-group-coverage`'s existing test passes unchanged after the splitter lift. (73 passed; one added copy line in `build_pristine()` per the deepen-plan CTO ruling)
- [ ] CI's required `test` check is green on the head's `ready_for_review` run. A draft's `test` is red by design (ADR-276 Option R), so the draft runs do not count. That run is the full-battery gate; no bare local full-battery invocation is required.

**Ready-path docs**

- [x] `ready-run-wait.md` step 2 states that the wait fence runs exactly as written, with nothing appended, and that only step 3's `READY_LANE` line decides.
- [x] The verdict fence prints the three RETRY states as specified.
- [x] The load-wait fence exists between `<!-- ready-ratchet-lane-loadwait:start -->` and `:end` markers.
- [x] `rely-on-ci-reply.md` item 5 matches the new sequence.
- [x] `grep -c 'do not retry again in this session' plugins/soleur/skills/ship/references/ready-run-wait.md` prints `0`.

**Learning**

- [x] `knowledge-base/project/learnings/workflow-issues/2026-12-17-a-ratchet-lane-member-bounded-below-its-measured-runtime-is-never-measured.md` exists with the proposal's frontmatter keys (`title`, `module`, `date`, `problem_type`, `component`, `root_cause`, `resolution_type`).

**Measurement**

- [x] The PR body carries the before-decomposition rows for the three contexts, the two baseline pairs, and the probe result.
- [x] The binding probe (CTO T13) passes: run A, cancelled by `gh run cancel` while `detect` was queued or in progress, shows `detect` concluded `cancelled` and `quality-advisory` cancelled, skipped or absent with 0 steps. The PR body records B's lag with its 10-min-window note.
- [x] The PR body says `Closes #14319` and `Ref #11556`.

**Ship-time procedure for this PR (not acceptance criteria)**

These are steps for running ship. They are not properties of the diff, because host load is ambient state (`cq-ac-must-not-depend-on-concurrent-sessions`). The code property under them, that the load-wait fence gates on load5 < cores, is pinned by Guard 3 row 7 over a synthetic loadavg seam.

- Launch the ratchet lane only once `/proc/loadavg` field 2 is below `nproc`.
- Run step 3's verdict block after `RATCHET_READY settled`. Only its `READY_LANE ok` line readies the PR.

## Test Scenarios

**Workflow fix and census (Guard 1)**

- (unit, Guard 1 row 1) Given the census and a temp copy of the workflows with `!cancelled()` removed from `quality-advisory`, when A8 runs, then it FAILs naming `pr-quality-guards.yml:quality-advisory`.
- (unit, Guard 1 rows 3-6, 11, 14) Given a second always() job named `test` in `validate-vector-config.yml`, a disjunct placement (child run), a comment-only placement (raw sed, with the landed assertion), a `${{ Always() … }}` spelling (unit), a `\|\|`-moved scope conjunct (unit), and an exempt job moved out of scope, then each is RED or classified as specified.
- (unit, Guard 1 rows 7-8) Given `!cancelled()` added to `ci.yml:test`, or a renamed exempt job, then A8 FAILs as a stale exemption.
- (unit, harness H2-H3, H5-H7, H9) Given `classify` called on swapped conjuncts in a `${{ }}` wrapper, a `!cancelled()`-only string, a newline-bearing string, a parenthesised or top-level-`||` predicate, and a quoted `')'`, then each verdict is as specified.
- (integration, Phase 6.2, job-level claim only) Given the fixed head pushed and its run A cancelled with `gh run cancel` while `detect` is queued, then A's `detect` concludes `cancelled` and A's `quality-advisory` runs 0 steps. Successor B's first-job lag is recorded as corroboration. This is the binding regression check for #14319's bug.
- (unit, Guard 1 scope) Given `vendor-pin-verify.yml` as committed (job-level concurrency only), and `cla-evidence.yml` as committed (`pull_request_target`, no `always()` job), then A8 is GREEN for both. Given an `always()` job added to the `cla-evidence.yml` copy, then A8 FAILs on the precondition.

**Derived lane bound (Guard 2)**

- (unit, rows 1 and 3) Given a branch member with a 363000 ms `measured` row in the merged tree, then that member's shim line (selected by `-- <member path>$`) shows `545` and the lane prints `RATCHET_LANE bound member=<m> measured_s=363 bound_s=545`. A member without a row shows `300`.
- (unit, rows 4-7, 9-10) Ceiling 900; `floor` row ignored; a row keyed by the `run_suite` label is matched; explicit `PREPUSH_LANE_MEMBER_TIMEOUT=2` gives 2 and no bound line; explicit 600 with a 509000 ms row gives 764; an exported empty value gives the derived bound.
- (unit) Given no `scripts/suite-durations.tsv` in the merged tree, then every branch member runs at `MEMBER_TIMEOUT` and no bound line is printed.

**Retry sequence (Guard 3)**

- (unit, row 5 and R35) Given an overload fixture with default bounds, then the UNMEASURED hint is the existing default text, byte-identical, and R35 passes. With any one of `PREPUSH_LANE_MEMBER_TIMEOUT=600`, `PREPUSH_LANE_CONDITIONAL_TIMEOUT=1800` or `PREPUSH_LANE_BUDGET=3600` exported, the hint contains no `PREPUSH_LANE_`.
- (unit, rows 1-4) Given `$D/bounds` = `default`, then the verdict fence prints the retry line. Given `3600`, it prints the `READY_LANE load-wait:` line. Given `load-gated:3600` (or any value containing `:`), it prints the unchanged `READY_LANE retry spent: leave the PR a draft`, for both the UNMEASURED and the `ABORT retry=load` shapes. No verdict file is written in any of these.
- (unit, row 7, H2, H3) Given the seam `1.00 32.00 1.00` and `RLF_CORES=16`, then the load-wait fence prints `RATCHET_READY load-timeout load5=32.00 cores=16` after exactly 29 sleep-stub calls. Given `32.00 15.99 32.00`, it prints `RATCHET_READY load-ok` with 0 sleep calls. Given `1.00 16.00 1.00`, or a non-numeric field 2, it keeps waiting and ends in `load-timeout`.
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
