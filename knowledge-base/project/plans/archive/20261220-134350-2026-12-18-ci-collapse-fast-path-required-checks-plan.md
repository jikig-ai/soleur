---
title: "ci: collapse the 2-hop detect-changes -> *-required fast path into one job and gate preflight in the sentry, rundevoo and vendor-pin workflows"
type: refactor
date: 2026-12-18
slug: ci-collapse-fast-path-required-checks
branch: feat-one-shot-14320-collapse-fast-path-required
issue: 14320
closes: 14320
priority: p2-medium
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# ci: collapse the 2-hop fast path into one job (sentry, rundevoo, vendor-pin)

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-18
**Sections enhanced:** 17 (Overview, Research Reconciliation, Research Insights, Target shape, Verdict
contract, Per-workflow edits, Phase 1, Phase 5, Files to Edit, Latency Measurement, ADR, Guard Contract,
User-Brand Impact, Acceptance Criteria, Test Scenarios, Dependencies & Risks, Sharp Edges)
**Research agents used:** framework-docs-researcher (GitHub Actions semantics against docs.github.com),
git-history-analyzer (claim, attribution and push-filter verification), security-sentinel,
test-design-reviewer, pattern-recognition-specialist (precedent diff and follow-through template),
soleur:engineering:cto (rulings D1-D8). Plan-review earlier ran architecture-strategist,
code-simplicity-reviewer and the CTO devex review.

### Key Improvements

1. **Credential containment in the collapsed job.** The plan steps export prod R2 and Cloudflare creds
   to `$GITHUB_ENV`. In one job those would reach the `always()` verdict step, which runs a PR-checkout
   script. The verdict now runs under `env -i` (D1). The checkout drops its persisted token (D3), and
   the heavy guard keeps `plan_pr`'s `event_name == 'pull_request' &&` conjunct (D2).
2. **Structural suite rebuilt on exact equality.** The substring predicates were bypassable (for
   example `always() || <guard>`, a partly wrapped `${{ }}` guard, `|| 'false'` on the verdict flag, or
   an unguarded step after `gate`). They are replaced by closed-set pins, a duplicate-key-raising
   loader, an executed E-row with a control, and an in-suite mutation self-test (D8b). The suite is
   renamed without an issue number (D5).
3. **Push-trigger effect corrected.** Landing the PR also cuts a routine plugin release
   (`version-bump-and-release.yml`, from the `plugins/soleur/test/*` edits) and runs vendor-pin's new
   push arm. The earlier "no other edited path is on a push filter" was wrong.
4. **Verdict-suite harness fixed.** The old H1 row (a count floor) could not catch a helper that
   always records a pass. It is now an instrument canary. "Missing 3rd arg" is tested by direct argc-2
   and argc-0 calls, with flag near-miss cells.
5. **Follow-through probe aligned with the sweeper contract.** Exits 0/1/2/3/78 and
   `DEADLINE_DAYS=14` (D6), following the sibling template.
6. **Target-shape syntax bug fixed.** `env: { X: steps.filter.outcome }` is a literal string in
   GitHub Actions. Every verdict env value is now `${{ … }}`.

### New Considerations Discovered

- `apply-rundevoo-infra.yml`'s detect body is executed by no suite today. A `rundevoo-filter`
  `STEP_MANIFEST` row is added (D8a).
- The sentry adoption-guard predicates (A2/A8/A9/A11) would read the new header comment and the detect
  and verdict steps. They are re-scoped to the gate step's parsed `run` (D8c).
- Test registration needs `suite-shard-legs.tsv`, `suite-durations.tsv` and `test-affected-paths.sh`
  rows, not only a `run_suite` line. `lint-orphan-test-suites.sh` reds an unclassified suite.
- Several comment-only stale mentions sit under `apps/web-platform/**`, where an edit would trigger a
  production deploy. They join the deferral issue.
- The docs are silent on whether `merge_group` runs get secrets, and on whether a skipped job enters a
  concurrency group. The design depends on neither, and the plan says so.

## Overview

Three required-check workflows queue for a hosted runner twice on every pull request and every
merge-queue entry: a `detect-changes` job first, then the required aggregator after it. Their guarded
paths change in only 0-4% of those runs. The three workflows are the sentry destroy gate
(`sentry-destroy-required`), the rundevoo destroy gate (`rundevoo-destroy-required`) and the
vendor-pin gate (`vendor-pin-required`). In the 30-run audit the second queue wait was the largest
part of their p90 latency: tail DAG wait of 243-443s on pull requests, all three in BREACH in the
2026-12-16..17 audit. The fresh 2026-12-18 BEFORE run has sentry and rundevoo in BREACH and vendor-pin
OK, with the same DAG-dominated shape (see `## Latency Measurement`).

**Merge effect (first line of the PR body):** merging this PR runs one production workflow. The edit
to `scripts/rundevoo-destroy-gate-verdict.sh` is on `apply-rundevoo-infra.yml`'s push `paths:` list,
which re-fires on gate-logic edits by design. So the merge push runs the rundevoo `apply` job on
`main`:
- It runs a full-root plan against an unchanged `infra/rundevoo-run/` and is expected to be a
  0-change apply.
- The apply-plan destroy gate still guards it.
- It is the first live exercise of the job-level `apply` concurrency group and of the gated
  `preflight`.

The merge push also fires these workflows (deepen-plan push-filter intersection, every `on.push.paths`
parsed and matched against Files to Edit + Files to Create):
- `version-bump-and-release.yml` (push filter `plugins/soleur/**`): this PR edits
  `plugins/soleur/test/pr-fanout-ledger.test.sh` and `changed-path-readers.test.sh`, so the merge cuts a
  normal plugin version bump + release. That is the routine effect of any `plugins/soleur/**` merge,
  not a production deploy.
- `codex-marketplace.yml` (also `plugins/soleur/**`): verify-only.
- `vendor-pin-verify.yml` has no `paths:` filter, so it fires on every push to `main`. The merge push
  is the first run of the collapsed job's push arm (`vendor=true`, verification runs).
- Workflows with no `paths:` filter (`ci.yml`, `secret-scan.yml` and the like) run on every push
  regardless.

No other production workflow fires. The sentry README edit was dropped for this reason (see
`Deliberately not edited`). The sentry verdict script is not on the sentry push `paths:` list. Neither
apply workflow lists its own file (or `.github/workflows/**`) in its push `paths:`, so their own
workflow edits do not fire them; vendor-pin is the exception noted above.

This plan does three things:

1. Turns each gate into **one job** that keeps its required check name. The job has a detect step,
   heavy steps that run only when the detect step says the surface changed, and a final verdict step
   that fails closed.
2. Stops the kill-switch `preflight` job in the two apply workflows from running on pull requests
   and merge-queue entries.
3. Moves the apply serialization lock from workflow level to the `apply` job.

On the fast path this removes 5 hosted-runner acquisitions per pull request and per merge-queue
entry, and it removes the second queue wait from all three required checks.

Epic #11556. This follows the #14041 decomposition (PR #14316) and the #14319 cancelled-run lock fix
(PR #14357, merged 2026-12-18T06:38Z).

**Out of scope:** the tunnel-connector-drift census issue (not touched), `tenant-integration.yml`
(CTO F9), and the operator queue that comes next (#14159, then #14252, then #13881). Each of those is
a separate one-shot run.

## Research Reconciliation — Spec vs. Codebase

| Claim (issue #14320 / brief) | Reality on this branch | Plan response |
|---|---|---|
| "each workflow still schedules two sequential GitHub-hosted jobs (`detect-changes` → `*-required`)" | True on the fast path. vendor-pin actually has 3 jobs (`detect-changes` → `verify-upstream-blobs` → `vendor-pin-required`) and the middle one is skipped on the fast path. | All three collapse to one job; vendor-pin goes from 3 declared jobs to 1. |
| "`concurrency:` already job-scoped" in vendor-pin | True: it is on `verify-upstream-blobs`, not on the required aggregator. | The group is dropped, not moved onto the required job (CTO F3). Moving it would put pending-run eviction on the required context. |
| "preserve fail-closed ADR-032 / ADR-139 invariants" | Today the sentry and rundevoo verdict scripts pass `(success, skipped)` without knowing whether the surface changed. vendor-pin already binds the flag. | All three verdict scripts bind the changed flag (CTO F1). This is strictly stronger than today. |
| Sentry aggregator runs on every event (`if: always()`) | On push its detect arm hard-codes `sentry=false`: a green that asserts nothing. | Sentry and rundevoo collapsed jobs run on `pull_request` + `merge_group` only (CTO F4). |
| vendor-pin push arm skips duplicates via `main-push-duplicate-skip.sh … verify-upstream-blobs` | Measured over the last 15 push runs: `verify-upstream-blobs` concluded success 15/15, so the dedupe never fires. Keyed on the collapsed job name, it would treat a fast-path green as coverage (fail-open). | Remove the call; push and dispatch always verify (CTO F2). |
| ADR-032 "always-run aggregator" is the canonical shape | ADR-032 `## Amendment — 2026-09-21 (#8450)` (line ~800) records the in-job step gate (`ci.yml` `e2e`). It rejected a detect job + `needs:` only where the heavy job is itself the registered context (a detector failure needs-skips it and a skipped required check posts green), and it kept the `always()` aggregator as the accepted form for the sentry, tenant and vendor-pin gates (it does not name rundevoo). Its prose also says heavy steps carry `== 'true'`, while the shipped `e2e` uses `!= 'false'`. | The ADR-032 amendment extends the #8450 variant to these three gates (CTO F8). |

## Research Insights

### Premise Validation (Phase 0.6)

- #14320 is OPEN, and the draft PR #14395 is this pipeline's own. No other open PR names it.
- #14041 is CLOSED (PR #14316) and #14319 is CLOSED (PR #14357, merged 2026-12-18T06:38:45Z). PR
  #14357 touched three workflows (`pr-quality-guards.yml`, `skill-security-scan-corpus.yml`,
  `validate-vector-config.yml`) plus ADR-216, `plugins/soleur/test/pr-fanout-ledger.test.sh`,
  `scripts/probe-merge-group-coverage.sh`, `scripts/lib/gha_if_split.py` and
  `required-checks-merge-group-coverage.test.sh`. None of the three target workflows is in it, so it
  does not change the contexts measured here. It did just rewrite the A8 ledger test this PR edits, so
  work from the current file, not from a memory of it.
- #11556 (epic), #14159, #14252 and #13881 are OPEN and out of scope.
- The collision pre-check flagged two foreign `test-all.sh` processes owned by other worktrees'
  pre-push lanes (pids 3218014 and 3255457). They are unrelated and not duplicates of this issue.
  They are recorded because the rule says to report every hit.
- All three workflow files, all three verdict scripts and their tests exist on `origin/main`. This is
  a restructure of a live surface, not a build.
- The mechanism (an in-job step gate) is not a rejected alternative anywhere in the ADR corpus. ADR-032
  #8450 is the accepted precedent. The rejected shapes are a separate detect job plus `needs:`
  feeding a required job, and a job-level `if:` on a required job, both of which a skip turns green.

### Property List (Phase 0.6b)

- **P1:** On a pull request or merge-queue entry that does not touch the guarded surface, each of the
  three required contexts reports after exactly **one** hosted-runner acquisition.
- **P2:** Each required context still reports on **every** pull request and merge-queue entry. It
  never stays pending, and it is never skipped on `pull_request` or `merge_group` (ADR-032 / ADR-276
  Decision 4).
- **P3:** When the surface **did** change, the context goes green only if the heavy check (full-root
  plan + destroy gate, or upstream-blob verification) ran and succeeded. A skipped heavy check with
  `changed=true` is red.
- **P4:** When detection fails (a git error, an anchor grep error), the context is red.
- **P5:** Applies on `main` stay serialized per root: one `apply` at a time per ref (ADR-006 R2
  partial serialization; #5585 R3 `cancel-in-progress: false`).
- **P6:** The kill switch (`[skip-*-apply]`) and the apply event guard behave exactly as today on push
  and dispatch.
- **P7:** The required context names are byte-identical: `sentry-destroy-required`,
  `rundevoo-destroy-required`, `vendor-pin-required`.

### Cut List (Phase 0.6b)

- `main-push-duplicate-skip.sh` call in vendor-pin → it was meant to save a duplicate push
  verification → but it buys nothing: it fired 0 times in the last 15 push runs, and re-keying it would
  be fail-open (CTO F2).
- `verify-upstream-blobs` job-level concurrency group → it was meant to serialize per ref → but the
  verification is read-only and `cancel-superseded-pr-runs.yml` already reaps superseded runs
  (CTO F3).
- Sentry aggregator's push-event arm → it was meant to report a context on push → nothing consumes
  that context on push, because the ruleset applies on pull_request and merge_group (CTO F4).
- A new step-level proof in `main-push-duplicate-skip.sh` → no property needs it (CTO F2), so it is
  not built.

### Value-Proposition Measurement (Phase 0.6c)

The saving is measured, not asserted.

- **Baseline (audit, 2026-12-16..17):** tail-mean DAG wait 443s / 343s / 243s on pull requests for
  sentry / rundevoo / vendor-pin, with 86.9-93.2% of it upstream queue. The audit also names 5 wasted
  runner acquisitions per pull request and per merge-queue entry.
- **This branch:** a fresh BEFORE run of `scripts/decompose-check-latency-14041.sh --sample 30` is
  saved under `knowledge-base/project/specs/feat-one-shot-14320-collapse-fast-path-required/` (see
  `## Latency Measurement`).

### Relevant files (verified on this branch)

- `.github/workflows/apply-sentry-infra.yml`
  - workflow-level `concurrency:` block (`group: terraform-apply-sentry-infra-${{ github.ref }}`)
  - jobs `preflight`, `detect-changes` (step `id: filter`, output `sentry`), `plan_pr` (job-scoped
    `permissions: contents/actions read`, timeout 15), `sentry-destroy-required` (`if: always()`),
    `apply`
- `.github/workflows/apply-rundevoo-infra.yml`: the same shape, output `rundevoo`; the aggregator has
  `if: always() && (pull_request || merge_group)`.
- `.github/workflows/vendor-pin-verify.yml`
  - `detect-changes` (step `id: filter`, output `vendor`; its push arm calls
    `main-push-duplicate-skip.sh`)
  - `verify-upstream-blobs` (job-level concurrency)
  - `vendor-pin-required` (`if: always()`)
- Verdict scripts and their unit suites (registered in `scripts/test-all.sh`):
  - `scripts/sentry-destroy-gate-verdict.sh` + `tests/scripts/test-sentry-destroy-gate-verdict.sh`
  - `scripts/rundevoo-destroy-gate-verdict.sh` + `tests/scripts/test-rundevoo-destroy-gate-verdict.sh`
  - `scripts/vendor-pin-gate-verdict.sh` + `tests/scripts/test-vendor-pin-gate-verdict.sh`
- Required-context registration, keyed on the job key with
  `integration_id = var.actions_integration_id` (15368). **None of these change.**
  - `infra/github/ruleset-ci-required.tf`
  - `scripts/required-checks.txt`
  - `scripts/ci-required-ruleset-canonical-required-status-checks.json`
  - `.github/actions/bot-pr-with-synthetic-checks/action.yml`
- Tests and ledgers that pin job names (must change):
  - `plugins/soleur/test/pr-fanout-ledger.test.sh`: the `EXEMPT` keys for both `*-destroy-required`
    jobs, and the B-A8-2 stale-line count of 5
  - `scripts/pr-fanout-ledger.txt`: the rows for `apply-sentry-infra.yml`, `apply-rundevoo-infra.yml`
    and `vendor-pin-verify.yml`
  - `tests/scripts/test-sentry-alert-adoption-guards.sh`: `_job_region`, the A8/A9 loops over
    `plan_pr apply`, A11 `doc["jobs"]["plan_pr"]`, and the decoy fixture
  - `tests/scripts/test-sentry-full-root-apply.sh`: T14 `jobs["plan_pr"]`
  - `plugins/soleur/test/changed-path-readers.test.sh`: `STEP_MANIFEST` rows `sentry-filter` and
    `vendor-filter`, keyed on (workflow, job, step id)
- Checks that pass if the edit follows the rules:
  - `scripts/probe-merge-group-coverage.sh`: the producing job's `if:` must be absent, a status form,
    or name `merge_group` positively; `a == 'pull_request' || b == 'merge_group'` is accepted
  - `scripts/lint-workflow-local-action-checkout.py`
  - `scripts/lint-workflow-step-env-refs.py`
  - `plugins/soleur/test/vendor-bundle-coverage.test.sh`: a TS4 whole-file grep of the literal anchors,
    which must stay byte-identical
  - the step-text count pins in `test-sentry-destroy-counts.sh` T8, `test-destroy-guard-counter-*.sh`
    and `test-destroy-guard-regex-parity.sh`
- Unchanged by key, checked:
  - `scripts/sentry-last-applied-sha.sh`: keys on job `apply` and its apply step only
  - `scripts/required-check-wallclock-bounds.tsv`: keyed on context names
- State locking: both roots set `use_lockfile = false` (`apps/web-platform/infra/sentry/main.tf`,
  `infra/rundevoo-run/main.tf`). No backend lock exists for concurrent PR plans to contend for
  (CTO F5).

### Institutional learnings applied

- `2026-06-29-required-check-anchors-must-cover-verified-surface-not-inherited-paths.md`: the detect
  anchors are part of the security contract. They move into the step **byte-identical**.
- `2026-11-09-a-merge-commit-may-never-carry-a-push-run-check-merge-group.md`: `merge_group` is the
  queue's evidence. The collapsed jobs must run on it, and the merge-group probe verifies that.
- `workflow-issues/2026-12-17-process-sub-exit-swallowing-symlink-trailing-slash-and-always-concurrency-lock.md`: no
  `!cancelled()` on required jobs. With concurrency moved off the PR path, the A8 exemptions for both
  aggregators go stale and are removed.
- `best-practices/2026-07-05-cross-pipeline-serialization-via-shared-job-level-concurrency-group.md`:
  the job-level group literal on `apply` must equal today's workflow-level literal byte-for-byte.
- `workflow-issues/2026-10-10-a-text-pin-on-a-gate-step-is-not-the-gate-and-each-fix-needed-its-own-executed-pin.md`:
  verdict cells are tested by executing the script, not by grepping YAML.
- `best-practices/2026-07-02-gha-run-default-shell-has-pipefail-guard-grep-substitutions.md` and
  ADR-170 (a `run:` step must clear inherited errexit before treating an exit code as data): the detect
  step keeps its `|| grep_rc=$?` capture and its `set +e` brackets verbatim.

### CLAUDE.md / AGENTS.md conventions

- `cq-write-failing-tests-before`: add the verdict flag cells to the tests before changing the scripts.
- `hr-github-app-auth-not-pat`: not touched.
- `wg-use-closes-n-in-pr-body-not-title-to`: the PR body carries `Closes #14320`.

## Stack Skills

- soleur:typescript-node (repo signature: tsconfig present). No `.ts` file is in this diff. Load it
  only if a TS file is added.
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform). No file under `apps/web-platform`
  is edited (the sentry README edit was dropped, see `Deliberately not edited`). The skill does not
  bind this diff.

## Problem Statement

From the 2026-12-17 audit (pull_request surface), each check pays two runner queues:

| Check | p90 | bound | tail DAG wait (upstream-queue share) | tail runner queue | fast-path share |
|---|---:|---:|---|---:|---|
| `sentry-destroy-required` | 589s | 180s | 443s (93.2%) | 171s | 23/24 |
| `rundevoo-destroy-required` | 558s | 180s | 343s (87.3%) | 197s | 23/24 |
| `vendor-pin-required` | 481s | 180s | 243s (86.9%) | 271s | 23/23 |

The same two waits apply on `merge_group` (sentry p90 171s and vendor-pin 251s, both BREACH against
120s). In addition, `jobs.preflight` in both apply workflows runs on every pull request and
merge-queue entry, although its only consumer (`apply`) runs only on push and dispatch. Workflow-level
`concurrency:` in both apply workflows holds pull-request runs (rundevoo `p90_conc=124s`).

The 60-concurrent-job account pool (ADR-276) cannot be fixed per workflow. What can be cut is the
number of times these workflows enter that pool.

## Proposed Solution

### Target shape (all three workflows)

Each gate becomes one job whose key is the required context:

```yaml
<context-name>:                 # job key == required context, byte-identical; NO `name:` key
  if: <event guard>             # sentry/rundevoo: PR || merge_group; vendor-pin: no `if:` (all events)
  runs-on: <unchanged runner label>
  timeout-minutes: <15 | 15 | 10>   # comment per #8020 convention: measured max + headroom (sentry slow path 47-63s)
  permissions: { ... }          # restated: a job block REPLACES the workflow default (CTO F7)
  steps:
    - checkout                  # ONE checkout, no `if:`; with: { fetch-depth: ${{ github.event_name == 'pull_request' && '0' || '1' }}, persist-credentials: false } (CTO D3)
    - id: filter                # detect step: body moved VERBATIM from detect-changes (anchors byte-identical)
    - <heavy steps>             # sentry/rundevoo: if: github.event_name == 'pull_request' && steps.filter.outputs.<flag> == 'true' (CTO D2)
                                # vendor-pin:      if: steps.filter.outputs.vendor == 'true' (it verifies on push too)
    - id: gate                  # the LAST heavy gate step carries the id the verdict reads
    - <failure()-only steps>    # sentry only: `failure() && github.event_name == 'pull_request' && steps.filter.outputs.sentry == 'true'` (CTO F6, D2)
    - name: Aggregate gate verdict (fail-closed)
      if: always()
      env:                      # `${{ }}` is REQUIRED in env: (only `if:` auto-wraps); a bare `steps.x` is a literal string
        DETECT_OUTCOME: ${{ steps.filter.outcome }}
        HEAVY_OUTCOME: ${{ steps.gate.outcome }}
        FLAG: ${{ steps.filter.outputs.<flag> }}
      # CTO D1: allow-list env. The plan steps export prod R2 / Cloudflare creds to $GITHUB_ENV, which
      # every later step in the job inherits. `env -i` drops them so the PR-checkout script runs clean.
      run: env -i PATH="$PATH" HOME="$HOME" GITHUB_STEP_SUMMARY="${GITHUB_STEP_SUMMARY:-}" bash scripts/<x>-gate-verdict.sh "$DETECT_OUTCOME" "$HEAVY_OUTCOME" "$FLAG"
```

**Why `env -i` on the verdict step (CTO D1):** the sentry plan steps (`apply-sentry-infra.yml`
lines ~301-302) and the rundevoo plan steps (`apply-rundevoo-infra.yml` lines ~232-235) write the R2
AWS keys, `CLOUDFLARE_API_TOKEN` and `TF_VAR_cf_api_token_rundevoo` to `$GITHUB_ENV`. Today the verdict
runs in a separate, credential-free job. In one job, those values would reach the `always()` verdict
step, which runs a script from the PR checkout. An allow-list cannot go stale when a new export is
added; a deny-list (`env -u …`) can. The outcomes travel as positional arguments, so `env -i` loses
nothing the script needs. The script treats an empty `GITHUB_STEP_SUMMARY` as unset. The `run:`
string contains no `${{` (no expression interpolation in shell), and the structural suite pins it
exactly.

**Why the event conjunct on the sentry/rundevoo heavy steps (CTO D2):** today `plan_pr`'s job `if:`
is exactly `github.event_name == 'pull_request' && needs.detect-changes.outputs.<flag> == 'true'`. The
collapsed job admits `merge_group`, and the docs do not promise that secrets are absent there. Keeping
both keys on every heavy step is a faithful transplant and does not depend on the detect body's
non-PR arm alone. If the flag were ever `true` on `merge_group`, the gate is skipped with
`flag=true`, which is a FAIL cell, so it fails closed.

**Why the step id stays `filter`:** `changed-path-readers.test.sh`'s `STEP_MANIFEST` keys on
(workflow, job, step id). Keeping `filter` means only the job column of two manifest rows changes.

**Why `fetch-depth` uses the string `'0'`:** the expression `&& 0 || 1` takes its falsy-zero arm and
silently yields `1` (ADR-276 amendment 2026-10-12, the `e2e` KB-only skip bug). The string `'0'` is
truthy. The full history is needed on pull requests: the detect diff runs
`git diff origin/$BASE_REF...HEAD`, and the sentry create gate reads the last applied commit. Every
other event gets a shallow clone. That keeps the merge-queue fast path cheaper than today's
full-history `detect-changes` checkout.

### Verdict contract (CTO F1)

All three scripts take `<detect-outcome> <heavy-outcome> <changed-flag>` (GitHub step `outcome`
vocabulary). Exactly two cells pass. The heavy guard keeps the `== 'true'` polarity on all three (CTO D4): an empty
flag skips the heavy steps and then fails at the verdict, so `!= 'false'` would only add a credentialed
or network run before the same red. One polarity across the three gates is also what lets the
structural suite pin each guard string exactly.

| detect | heavy | flag | verdict |
|---|---|---|---|
| success | success | `true` | PASS |
| success | skipped | `false` | PASS. All three print a `::notice::` and a step-summary line saying the surface did not change (CTO D7; vendor-pin already does, sentry/rundevoo gain it), so a fast-path green says why it is green |
| anything else, including an empty or missing flag, `cancelled`, `failure`, `(success, success, false)` and `(success, skipped, true)` | | | FAIL closed |

The job conclusion already turns red on any failed or cancelled step. The flag binding is the only
defence against "nothing failed, nothing ran": a mistyped guard expression or detect output that skips
the heavy steps while the surface changed.

### Per-workflow edits

**`apply-sentry-infra.yml`**

1. Delete the workflow-level `concurrency:` block. Add the byte-identical block to `jobs.apply`:
   `concurrency: { group: terraform-apply-sentry-infra-${{ github.ref }}, cancel-in-progress: false }`.
   Move the comment explaining #5585 R3 along with it, and reword "a PR's plan cannot cancel main's
   apply" to describe the apply-only scope.
2. `jobs.preflight`: add `if: github.event_name == 'push' || github.event_name == 'workflow_dispatch'`.
   `apply`'s `if:` already requires push/dispatch on `main`, so on pull requests and merge groups both
   jobs skip. Neither is a required context, so a skip is correct.
3. Delete `jobs.detect-changes` and `jobs.plan_pr`. Rebuild `jobs.sentry-destroy-required` per the
   target shape:
   - `if: github.event_name == 'pull_request' || github.event_name == 'merge_group'`
   - `permissions: { contents: read, actions: read, pull-requests: read }`, `timeout-minutes: 15`.
     This stays at 15 per CTO ruling R1: recent slow-path plans took 47-63s, so raising it would
     only delay a red that is already final.
   - Steps: checkout → `filter` (body verbatim, output `sentry`) → every former `plan_pr` step in order
     (fork refusal, setup-terraform, Doppler CLI, secrets check, backend creds, init, "Full-root plan +
     destroy gate" with `id: gate`). Each is guarded
     `if: github.event_name == 'pull_request' && steps.filter.outputs.sentry == 'true'`. Then the sweep
     (`if: failure() && github.event_name == 'pull_request' && steps.filter.outputs.sentry == 'true'`),
     the upload (unchanged `failure() && steps.sweep.outcome == 'success'`), and finally the verdict.
   - The `plan_pr` checkout step is dropped. The single leading checkout replaces it, with full
     history on pull requests.
4. Rewrite the YAML comments (outside `run:` bodies) that name `detect-changes` / `plan_pr` as jobs:
   the header block, the `pull_request:` and `merge_group:` trigger comments, the push-`paths:`
   comment that says the gate is exercised "via the detect-changes regex below", and the destroy-gate
   comment. They become "detect step" / "plan steps". Comment-only.
   - Comments and the `::error::` string **inside** the detect `run:` body that mention
     `detect-changes` are left byte-identical (AC5 compares the `run:` strings). This applies to sentry,
     rundevoo and vendor-pin. The deferral issue lists them.
   - Every transplanted heavy step keeps its `run:` text AND its indentation byte-identical. Several
     suites grep the whole file at fixed indentation: `test-sentry-full-root-apply.sh` T15/T16/T18/T19
     anchor on `          # sentry-plan-410-handler (#8451)` (exactly 2 anchors), and the
     destroy-guard counter and parity suites count literals file-wide. Both the old `plan_pr` steps and
     the new job's steps sit at 6-space step indentation, so a cut-and-paste move keeps them.

**`apply-rundevoo-infra.yml`**: the same three moves as sentry.

- `if:` normalised to `github.event_name == 'pull_request' || github.event_name == 'merge_group'`
  (drop `always() &&`: there is no `needs:` left for it to override).
- `permissions: { contents: read, pull-requests: read }`, `timeout-minutes: 15`.
- Heavy steps guarded `if: github.event_name == 'pull_request' && steps.filter.outputs.rundevoo == 'true'`.
- Gate step "Full-root plan + destroy gate" gets `id: gate`.
- No `failure()`-only steps exist here (verified at deepen time: none of `plan_pr`'s steps has an `if:`).

**`vendor-pin-verify.yml`**

1. Delete `jobs.detect-changes` and `jobs.verify-upstream-blobs`. Rebuild `jobs.vendor-pin-required`.
   The detect step drops its now-unused `GH_TOKEN` and `MERGE_SHA` env keys (their only consumer was
   `main-push-duplicate-skip.sh`). Least privilege: no token in a step that needs none. The job has:
   - no `if:` (all events)
   - `permissions: { contents: read }` and `timeout-minutes: 10`
   - checkout (`fetch-depth` as above) with **no `if:`**. Today's detect checkout carries
     `if: pull_request || push` and `workflow_dispatch` skips it, which works only because
     `verify-upstream-blobs` has its own checkout. Copied into the single job, dispatch would run the
     gate with no tree and go red every time.
   - `filter`, keeping the merge_group arm `vendor=false`. The push/dispatch arm becomes an
     unconditional `vendor=true`, with no `main-push-duplicate-skip.sh` call (CTO F2). The pull-request
     arm and its anchor regex stay **byte-identical**.
   - the "Verify NOTICE upstream-blob-sha values" step with `id: gate`, guarded by
     `if: steps.filter.outputs.vendor == 'true'`, body verbatim
   - the verdict
2. No `concurrency:` block anywhere in the file (CTO F3).
3. Rewrite the header comment: it names jobs, the #8919 duplicate proof and the job-level group.

**Verdict scripts**

- `scripts/sentry-destroy-gate-verdict.sh` and `scripts/rundevoo-destroy-gate-verdict.sh` gain arg 3
  (the flag), the contract table above, and the skip-arm `::notice::` + step-summary line (CTO D7). The
  step-summary write is skipped when `GITHUB_STEP_SUMMARY` is unset or empty.
- Their stdout and `::error::` text names `detect`, `plan` and `flag` (not the deleted job names).
  `scripts/vendor-pin-gate-verdict.sh` binds the flag on the success arm too:
  `(success, success, ≠true)` → FAIL.
- In vendor-pin, the `(success, cancelled)` "concurrency EVICTION" diagnostic and the `skipped_msg`
  #8919 clause describe mechanisms this PR deletes. Rewrite them as
  "cancelled: manual cancel, superseded-run reaper, or runner loss".

**Tests and ledgers (same PR, tests first)**

- The three `tests/scripts/test-*-gate-verdict.sh`: add flag cells (the two PASS cells, plus
  `(success,skipped,true)`, `(success,success,false)`, `(success,skipped,"")`,
  `(success,success,"")`, `(success,skipped,maybe)` as FAIL). Update the existing 2-arg calls and the
  stdout-literal matches (`plan_pr=skipped` → `plan=skipped`). Drop or retarget the eviction-text
  asserts in the vendor suite.
- `plugins/soleur/test/pr-fanout-ledger.test.sh`:
  - Delete the two `EXEMPT` keys `apply-sentry-infra.yml:sentry-destroy-required` and
    `apply-rundevoo-infra.yml:rundevoo-destroy-required`. Both workflows leave A8 scope, because A8
    only covers workflow-level concurrency.
  - B-A8-2's expected stale-line count changes from 5 to 3. Re-derive it by running the suite, do not
    hand-edit a guess.
  - Drop the two apply-* files from the B-A8-2 mutation loop if the run shows they no longer
    contribute.
  - Census of every literal tied to the exemption count, all updated together:
    - the header comment ("a sixth key needs a review" becomes "a fourth key"), line ~88
    - "Fixed minimum per run: 5 exemption checks" (becomes 3), line ~513
    - B-A8-2 "all five exemptions go stale" and "exactly five times", lines ~859-860
    - `exactly 5 stale-exemption lines` and the expected `"5"`, lines ~871-873
    - "B-A8-2 exact-five count", lines ~1016-1019
    - the `214` / `134` MIN_CASES defaults, line ~1027

    Line numbers are as of the branch base; locate by text. Before committing, re-grep the file for
    `five`, `5 ` and `sixth` near "exemption".
- `scripts/pr-fanout-ledger.txt`:
  - Job counts: `apply-sentry-infra.yml` 5→3, `apply-rundevoo-infra.yml` 5→3,
    `vendor-pin-verify.yml` 3→1.
  - Rewrite the free-text column. Check A5 requires every `cancel=no` row to contain the phrase
    `no cancel`, so each row keeps that clause:
    - apply-* rows: "required context <ctx>, single always-reporting job with step-gated plan
      (#14320, ADR-032 ABI); no cancel: concurrency only on `apply` (job-level, per-ref,
      cancel-in-progress:false); R2 use_lockfile=false, no state lock; superseded runs reaped by
      cancel-superseded-pr-runs.yml"
    - vendor-pin row: "required context vendor-pin-required, single always-reporting job with
      step-gated upstream-blob verification (#14320, ADR-032 ABI); no cancel: no concurrency group;
      superseded runs reaped by cancel-superseded-pr-runs.yml"
  - The `cancel` column stays `no`.
- `plugins/soleur/test/pr-fanout-ledger.test.sh` B-A8-10 mutant: today it adds a `zz-advisory`
  always() job to `apply-sentry-infra.yml` and expects `FAIL: A8 apply-sentry-infra.yml:zz-advisory`.
  After this PR that file is out of A8 scope, so the mutant stays green. Retarget it to a
  pull_request-firing workflow that keeps a workflow-level `concurrency:` block (pick one by reading
  the A8 scope rule, e.g. `scheduled-real-sdk-ask-probe.yml`, which B-A8-2 already loops over), and
  update its comment and expected FAIL line. Also update the MIN_CASES derivation comment near the end
  of the file ("12 (5 exemption checks…) -> 134 … 214"). Re-derive the literals from a run; do not
  hand-compute them.
- `tests/scripts/test-sentry-alert-adoption-guards.sh`: re-key `plan_pr` → `sentry-destroy-required`
  in `_job_region` callers, the A8/A9 `for job in …` loops, A11's `("plan_pr", "apply")` tuple, the
  messages and the decoy-job fixture.
  - Confirm L5 still counts exactly 2 `sentry-last-applied-sha.sh` call sites (one in the collapsed
    job, one in `apply`).
  - Re-scope A2, A8, A9 and A11 for the collapsed job (CTO D8c). The job region now also holds the
    checkout, detect and verdict steps, plus the Phase 1.5 header comment, so region-text predicates
    can match a comment or the wrong step:
    - A2 (tripwire before `ack_destroy=false`) and A8/A9 (each guard script is invoked) read the
      comment-stripped `run` of the `id: gate` step, parsed from the YAML.
    - Where a predicate's target sits in a non-gate heavy step (the Doppler or creds step), it reads
      the comment-stripped runs of the flag-guarded heavy-step set instead.
    - A11 (guards at base indent) loops over the gate step only. Today the filter anchor contains
      `scripts/sentry-monitor-binding-gate\.sh$`; that line does not match only because of the `\.`
      escape.
    - `apply` keeps its region greps.
    - Each re-scoped predicate is run against a mutated copy and must go red: AG1 (a comment names all
      four guards, and the calls are removed from the gate step) and AG2 (a comment naming the
      tripwire sits above the call).
    - Rename the decoy jobs-API fixture's `plan_pr` to a neutral `decoy-not-apply`.
- `tests/scripts/test-sentry-full-root-apply.sh` T14: `jobs["plan_pr"]` → `jobs["sentry-destroy-required"]`.
- `plugins/soleur/test/changed-path-readers.test.sh` `STEP_MANIFEST`: change the job column of
  `sentry-filter` to `sentry-destroy-required` and of `vendor-filter` to `vendor-pin-required`
  (step id `filter` unchanged). Add a `rundevoo-filter` row
  (`apply-rundevoo-infra.yml`, `rundevoo-destroy-required`, `filter`), and raise `STEP_FLOOR` from 15
  to 16 (CTO D8a). Today no suite executes the rundevoo detect body, and this PR moves it.

**Operator-facing text and stale comments outside the three workflows:**
- `.github/workflows/scheduled-sentry-alert-drift.yml`: three mentions, all text. The header comment
  (line ~11, "`plan_pr`'s reference gate"), the `UNMANAGED` printf ("a merge that bypassed `plan_pr`")
  and the "If the drift is intentional" printf ("the reference gate in `plan_pr`"). Each becomes "the
  `sentry-destroy-required` plan steps". This file is on no push filter.
- `scripts/sentry-alert-live-fidelity.sh`: the header comment that says "in `plan_pr`" (comment-only;
  the script is not on any push `paths:` filter).
- `.github/workflows/cancel-superseded-pr-runs.yml`: the header comment cites `vendor-pin-verify.yml`'s
  `cancel-in-progress: false` block, which this PR deletes. Reword it to name only
  `tenant-integration.yml`. Comment-only.

**Deliberately not edited:**

- `apps/web-platform/infra/sentry/README.md` and `apps/web-platform/infra/sentry/issue-alerts.tf`
  (prose and comments that name `plan_pr` / `detect-changes` as jobs). Any edit under
  `apps/web-platform/infra/sentry/**` fires the Sentry `apply` on push, and anything under
  `apps/web-platform/**` also fires `web-platform-release.yml` (release + deploy), which costs a
  production deploy for a doc fix. The ship phase files a deferral issue: "sentry README /
  issue-alerts.tf prose names the retired `plan_pr` / `detect-changes` jobs (#14320)". Fold it into
  the next PR that touches that tree for a real reason.
- Comment-only `plan_pr` / `detect-changes` mentions that carry no assertion and sit on no push
  `paths:` filter:
  - `scripts/sentry-alert-reference-gate.sh`
  - `scripts/sentry-adoption-plan-assert.sh`
  - `scripts/sentry-destroy-counts.sh`
  - `tests/scripts/test-sentry-destroy-counts.sh`
  - `tests/scripts/test-destroy-guard-counter-rundevoo.sh`
  - `tests/scripts/test-audit-ruleset-bypass.sh`

  - `scripts/sentry-last-applied-sha.sh` (line ~7 comment)
  - `scripts/required-checks.txt` (comments naming `verify-upstream-blobs`; its keys are unchanged)
  - `scripts/test-all.sh` (one comment near the verdict-suite registrations)
  - `tests/scripts/test-sentry-full-root-apply.sh` T14/T15/T19 message text other than the T14 key
  - `plugins/soleur/test/vendor-bundle-coverage.test.sh` (PASS strings "vendor-pin-verify.yml
    detect-changes"; cosmetic)
  - under `apps/web-platform/` (each edit would fire `web-platform-release.yml`, a production deploy):
    `server/agent-auth-mode.ts`, `server/inngest/functions/_cron-safe-commit.ts`, and the three
    `test/sentry-*-alert-op-contract.test.ts` comments
  - the in-`run:` comments and `::error::` text of the three detect bodies (see the sentry step 4
    note)

  These go into the same deferral issue rather than this PR, to keep the diff to what the change
  needs. The rundevoo counter test's T13 counts step text, not comments, so it is unaffected.

- `infra/github/ruleset-ci-required.tf` comments ("path-gated behind detect-changes"). A comment-only
  edit fires `apply-github-infra.yml` on push for zero behaviour change, and the context names are
  unchanged. The ADR-032 amendment is the record of the new topology.
- `scripts/required-checks.txt`, the canonical JSON, the bot synthetic-check action and
  `scripts/required-check-wallclock-bounds.tsv`. Their keys are unchanged.
- `scripts/main-push-duplicate-skip.sh`. It has 4 other callers, and only its vendor-pin caller is
  removed.
- `tenant-integration.yml` (CTO F9).

## Implementation Phases

### Phase 0: Baseline (done at plan time)

- 0.1 BEFORE measurement captured (`## Latency Measurement`).

### Phase 1: Tests first (RED)

- 1.1 Add the flag-binding cells to `tests/scripts/test-sentry-destroy-gate-verdict.sh`,
  `test-rundevoo-destroy-gate-verdict.sh` and `test-vendor-pin-gate-verdict.sh`, and update the stdout
  literals. The cell list, the argc-direct calls, the H1 canary and the H1b counts are in AC7.
  - Rundevoo: extend its total 5×5 detect×heavy loop to 5×5×4 flags (`true`, `false`, `""`, `maybe`).
    The oracle stays a literal set of the two PASS tuples, not a re-implemented predicate.
  - Sentry: its T11 is labelled "no arguments" but passes two empty strings. Relabel it, and add the
    real argc-0 call.

  Run each suite and confirm the new cells are RED against the unchanged scripts.
- 1.2 Re-key `test-sentry-alert-adoption-guards.sh`, `test-sentry-full-root-apply.sh` T14 and the
  `changed-path-readers.test.sh` manifest rows to the collapsed job names. They go RED until Phase 3
  (`plan_pr` still exists, and the new keys do not yet).
- 1.3 Write the new structural suite `tests/scripts/test-single-job-required-gates.sh` (no issue
  number in the name: it is a permanent pin, CTO D5). PyYAML, offline, written before the workflow
  edits. Every assertion message names the ADR-032 2026-12-18 amendment, so the next editor knows why
  it exists. Pins are **exact equality over closed sets**, not substring or "references" checks (CTO
  D8b, replacing the earlier substring (c)/(c')/(d) predicates).

  **Loader and normalization.**
  - A `SafeLoader` subclass whose `construct_mapping` raises on a duplicate key (PyYAML otherwise keeps
    the last value silently).
  - `on:` parses to the key `True`: read `doc.get('on', doc.get(True))`.
  - Normalize an `if:` value: fail if it is not a `str` (`if: true` parses to a bool); strip the
    `${{ }}` wrapper only when `re.fullmatch(r'\s*\$\{\{(.*)\}\}\s*', v, re.S)` matches the whole
    value; fail if any `${{` remains (a partly wrapped `${{ x }} == 'true'` is a truthy string that
    runs on every PR); collapse whitespace with `' '.join(v.split())` (covers `>-` and `|` blocks);
    then compare by **equality**.

  **Assertions, for each of the three workflows:**
  - (a) The required job key exists, with no `name:` and no `needs:`. Its `if:` equals
    `github.event_name == 'pull_request' || github.event_name == 'merge_group'` (sentry, rundevoo) or
    is absent (vendor-pin).
  - (b) Job `permissions` equals exactly the CTO F7 set (sentry `{contents: read, actions: read,
    pull-requests: read}`, rundevoo `{contents: read, pull-requests: read}`, vendor-pin
    `{contents: read}`). No `environment:` key.
  - (c) Steps before `filter` are exactly `[checkout]`. The checkout has no `if:`, its `with` keys are
    exactly `{fetch-depth, persist-credentials}`, `persist-credentials` is `false`, and `fetch-depth`
    equals `${{ github.event_name == 'pull_request' && '0' || '1' }}` with `'0'` quoted.
  - (d) The detect step has `id: filter`, no `if:`, and writes exactly one distinct output key (parsed
    from its `printf '<k>=` / `echo "<k>=` lines). That key is the `<flag>` every guard and the
    verdict `FLAG` must use.
  - (e) Every step strictly between `filter` and the verdict, except the named sentry `sweep` and
    upload, has a normalized `if:` **equal to** the job's guard:
    `github.event_name == 'pull_request' && steps.filter.outputs.<flag> == 'true'` (sentry, rundevoo)
    or `steps.filter.outputs.vendor == 'true'` (vendor-pin). The sentry sweep's `if:` equals
    `failure() && github.event_name == 'pull_request' && steps.filter.outputs.sentry == 'true'`; the
    upload's equals `failure() && steps.sweep.outcome == 'success'`. The guard set is closed: a step
    that reads secrets or calls a local action is covered without classifying what it reads.
  - (f) Exactly one step has `id: gate`. The steps after it are exactly `[sweep, upload, verdict]`
    (sentry) or `[verdict]` (rundevoo, vendor-pin), matched by `id` / `uses` prefix / position.
  - (g) The verdict step is last. Its key set is exactly `{name, if, env, run}`. Its normalized `if`
    equals `always()`. Its `env` **equals**
    `{DETECT_OUTCOME: '${{ steps.filter.outcome }}', HEAVY_OUTCOME: '${{ steps.gate.outcome }}', FLAG: '${{ steps.filter.outputs.<flag> }}'}`.
    Its `run` **equals**
    `env -i PATH="$PATH" HOME="$HOME" GITHUB_STEP_SUMMARY="${GITHUB_STEP_SUMMARY:-}" bash scripts/<x>-gate-verdict.sh "$DETECT_OUTCOME" "$HEAVY_OUTCOME" "$FLAG"`.
  - (h) No step in the job has `continue-on-error` or a `shell:` key on `gate` or the verdict. No
    `defaults:` at workflow or job level. The workflow- and job-level `env` key sets contain no
    `BASH_ENV`, `ENV` or `SHELLOPTS`, and no value matching
    `\$\{\{[^}]*\b(secrets\b|github\.token\b)|(?i:doppler)|GITHUB_TOKEN` (those would reach
    checkout and filter before the fork refusal).
  - (i) The workflow has no top-level `concurrency:`. In the apply workflows,
    `jobs.apply.concurrency` is the exact group/cancel pair, and `jobs.preflight.if` is the
    push/dispatch expression.
  - (j) The set of trigger event keys is pinned (the keys only, never the `paths:` lists, which change
    often): `{push, pull_request, merge_group, workflow_dispatch}` as each file has them today. This
    matters most for vendor-pin, which has no job `if:` and would run on any trigger added later.

  **Executed row (E-row).** For each workflow, take the verdict step from the parsed YAML, map each
  **exact** env expression to a scenario value (any unrecognized expression fails the row), refuse a
  `shell` key, and run `bash -e -c "$run"` from the repo root with that env. Expected rc:
  `(success,success,true)` 0, `(success,skipped,false)` 0, `(success,skipped,true)` 1,
  `(success,skipped,"")` 1, `(success,success,false)` 1. **Control (H3):** append ` || true` to the
  extracted `run` in memory; the `(success,skipped,true)` cell must then return 0, which proves the row
  executes the real run line.

  **Mutation self-test.** For each assertion, the suite applies one in-memory mutation to a copy of
  the parsed workflow and asserts the check goes red (the Guard 1 rows 10-24). It ends with an
  expected-count floor.

  Register it per the `scripts/test-all.sh` / `suite-shard-legs.tsv` / `suite-durations.tsv` /
  `test-affected-paths.sh` bullets in Files to Edit, with a measured duration and minimal rows (#14159
  and #14252 rework those files). It goes RED until Phase 3.
- 1.4 (transient, not committed as a test) Before editing a workflow, snapshot the ordered `run:` and
  `env:` of each `plan_pr` / `verify-upstream-blobs` step from `git show origin/main:<file>`. After
  Phase 3, assert that the new job's flag-gated steps match the snapshot exactly. Only the added
  `if:`, the `id: gate`, and the dropped duplicate checkout may differ. The move is a transplant, not
  a rewrite. A comparison against `origin/main` cannot be a permanent test, because it goes stale at
  merge. It is a work-phase check only and is not recorded in the PR body. Reviewers can use
  `git diff --color-moved=dimmed-zebra` for the same view.
- 1.5 At the head of each collapsed job, add a 4-line comment for the next editor:
  - Step order: detect, flag-guarded heavy steps, `id: gate`, verdict.
  - Every new heavy step needs the flag guard.
  - `gate` stays the last heavy step.
  - `tests/scripts/test-single-job-required-gates.sh` enforces this.

### Phase 2: Verdict scripts (GREEN for 1.1)

- 2.1 Implement the 3-arg contract in the sentry and rundevoo scripts. Tighten the vendor-pin success
  arm. Rewrite the vendor eviction and #8919 text.
- 2.2 Re-run the three verdict suites → GREEN.

### Phase 3: Workflows

- 3.1 `vendor-pin-verify.yml` collapse (the smallest, which proves the shape).
- 3.2 `apply-rundevoo-infra.yml`: collapse + `preflight` gate + concurrency move.
- 3.3 `apply-sentry-infra.yml`: collapse + `preflight` gate + concurrency move + `failure()` guard
  audit. While collapsing, check each heavy step that carries `always()` / `failure()`. Only the
  sweep and the upload are expected, and none is in `apply`'s scope.
- 3.4 Run `actionlint` (if present) and `python3 -c 'import yaml,sys; yaml.safe_load(open(sys.argv[1]))'`
  on each file.
- 3.5 Re-run the 1.2 suites → GREEN.

### Phase 4: Ledgers, docs, ADRs

- 4.1 `scripts/pr-fanout-ledger.txt` rows + `plugins/soleur/test/pr-fanout-ledger.test.sh` exemptions,
  count and comment. Run the suite.
- 4.2 `scheduled-sentry-alert-drift.yml` printf text, plus the header comments in
  `scripts/sentry-alert-live-fidelity.sh` and `cancel-superseded-pr-runs.yml`. The sentry README is
  deliberately NOT edited; see `Deliberately not edited`.
- 4.3 ADR-032 amendment + ADR-216 addendum via `soleur:architecture` (see
  `## Architecture Decision (ADR/C4)`).

### Phase 5: Verification sweep

Run each affected gate directly, not `test-all.sh`:

- `bash scripts/probe-merge-group-coverage.sh` → `merge-group-coverage=OK`
- `bash plugins/soleur/test/required-checks-merge-group-coverage.test.sh`
- `bash plugins/soleur/test/required-checks-canonical-parity.test.sh`
- `bash plugins/soleur/test/pr-fanout-ledger.test.sh`
- `bash plugins/soleur/test/changed-path-readers.test.sh`
- `bash plugins/soleur/test/vendor-bundle-coverage.test.sh`
- `bash tests/scripts/test-sentry-alert-adoption-guards.sh`
- `bash tests/scripts/test-sentry-full-root-apply.sh`
- `bash tests/scripts/test-sentry-destroy-counts.sh`
- `bash tests/scripts/test-destroy-guard-counter-sentry.sh`
- `bash tests/scripts/test-destroy-guard-counter-rundevoo.sh`
- `bash tests/scripts/test-destroy-guard-regex-parity.sh`
- `bash tests/scripts/test-sentry-ac17-derived-counts.sh`
- `bash tests/scripts/test-sentry-alert-drift-workflow.sh` (W18 iterates every job)
- `bash tests/scripts/test-destroy-guard-sentry-scope-guard.sh`
- `bash tests/scripts/test-main-duplicate-skip.sh`
- `bash plugins/soleur/test/r2-p4-fence.test.sh`
- `bash plugins/soleur/test/terraform-drift-sentry-leg.test.sh`
- `bash scripts/test-all-affected.test.sh` and `bash scripts/lint-orphan-test-suites.sh`
- the three `test-*-gate-verdict.sh`
- `python3 scripts/lint-workflow-local-action-checkout.py`
- `python3 scripts/lint-workflow-step-env-refs.py`
- `bash plugins/soleur/test/c4-count-parity.test.sh`
- `npx vitest run plugins/soleur/test/terraform-target-parity.test.ts`, or the repo's registered
  runner for it

Then CI's required `test` check on the pushed head.

A final grep must return nothing in the three workflow files:

```bash
git grep -nE 'needs\.(detect-changes|plan_pr|verify-upstream-blobs)|^  (detect-changes|plan_pr|verify-upstream-blobs):' -- .github/workflows/apply-sentry-infra.yml .github/workflows/apply-rundevoo-infra.yml .github/workflows/vendor-pin-verify.yml
```

### Phase 6: Follow-through enrollment for the AFTER measurement (see `## Latency Measurement`)

- 6.1 Create `scripts/followthroughs/required-check-single-hop-14320.sh` plus a fixture test
  (`.test.sh`).
- 6.2 At ship, file the tracker issue with the follow-through directive and the `follow-through`
  label (`secrets=GH_TOKEN`).

## Files to Edit

- `.github/workflows/apply-sentry-infra.yml`
- `.github/workflows/apply-rundevoo-infra.yml`
- `.github/workflows/vendor-pin-verify.yml`
- `.github/workflows/scheduled-sentry-alert-drift.yml` (operator printf text only)
- `scripts/sentry-destroy-gate-verdict.sh`
- `scripts/rundevoo-destroy-gate-verdict.sh`
- `scripts/vendor-pin-gate-verdict.sh`
- `scripts/pr-fanout-ledger.txt`
- `tests/scripts/test-sentry-destroy-gate-verdict.sh`
- `tests/scripts/test-rundevoo-destroy-gate-verdict.sh`
- `tests/scripts/test-vendor-pin-gate-verdict.sh`
- `tests/scripts/test-sentry-alert-adoption-guards.sh`
- `tests/scripts/test-sentry-full-root-apply.sh`
- `plugins/soleur/test/pr-fanout-ledger.test.sh`
- `plugins/soleur/test/changed-path-readers.test.sh`
- `scripts/sentry-alert-live-fidelity.sh` (header comment only)
- `.github/workflows/cancel-superseded-pr-runs.yml` (header comment only)
- `knowledge-base/engineering/architecture/decisions/ADR-032-github-branch-protection-as-iac.md` (append amendment)
- `knowledge-base/engineering/architecture/decisions/ADR-216-machinery-ledger-and-filing-time-lever.md` (append addendum line)
- `scripts/test-all.sh`: one `run_suite` line per new suite (the structural suite next to the three
  verdict suites; the follow-through fixture test as
  `run_suite "scripts/required-check-single-hop-14320" bash scripts/followthroughs/required-check-single-hop-14320.test.sh`
  next to `legacy-cf-final-charge-13198`). Placement in `test-all.sh` does not pick the leg: legs come
  from `scripts/suite-shard-legs.tsv` (the three verdict suites sit on legs 2, 3 and 12).
- `scripts/suite-shard-legs.tsv` and `scripts/suite-durations.tsv`: one row per new suite, generated
  with `python3 scripts/regenerate-shard-manifest.py --incremental --write` (rows `label<TAB>leg` and
  `label<TAB>ms<TAB>measured`), as `ci-push-dedupe-soak-9512` and `legacy-cf-final-charge-13198` have.
- `scripts/lib/test-affected-paths.sh`: an `AFFECTED_<LABEL>_PATHS` array per new suite (pattern:
  `AFFECTED_TESTS_SCRIPTS_RUNDEVOO_DESTROY_GATE_VERDICT_PATHS`), listing the files each suite reads
  (the three workflows; the probe script). `scripts/lint-orphan-test-suites.sh` reds an unclassified
  suite.
- `.github/CODEOWNERS`: add `/scripts/followthroughs/required-check-single-hop-14320.sh` and `.test.sh` lines (`@deruelle`), mirroring the `ci-push-dedupe-soak-9512` pair.

## Files to Create

- `scripts/followthroughs/required-check-single-hop-14320.sh`
- `scripts/followthroughs/required-check-single-hop-14320.test.sh`
- `tests/scripts/test-single-job-required-gates.sh` (structural pins, Phase 1.3; registered in `scripts/test-all.sh`)
- `knowledge-base/project/specs/feat-one-shot-14320-collapse-fast-path-required/latency-before.md` (BEFORE table, created at plan time)

## Open Code-Review Overlap

None. The open `code-review` issues (114) were checked against every path in the Files to Edit list
with `jq contains`, and there are zero matches.

## Latency Measurement

**BEFORE (captured at plan time, 2026-12-18):** the output of
`( set +x; bash scripts/decompose-check-latency-14041.sh --sample 30 --save-fetch <scratch> --format markdown )`
is saved to
`knowledge-base/project/specs/feat-one-shot-14320-collapse-fast-path-required/latency-before.md`. The
three target rows are quoted in `### Before — target rows` below. The PR body carries that table
verbatim, under a `## Required-check latency (before / after)` heading.

**AFTER (post-merge, automated):** the collapsed shape only governs runs whose workflow file is the
merged one, so a 30-run AFTER sample needs about 30 pull-request and 30 merge-group runs created
after the merge. At the audit's observed rate (30 PR runs in about 21h) that is 1-2 days. Two parts:

1. **Automated verdict (follow-through):** `scripts/followthroughs/required-check-single-hop-14320.sh`
   (`earliest=<merge>+1d`, `secrets=GH_TOKEN`), run by `scheduled-followthrough-sweeper.yml`.
   - The merge floor is derived from the committer time of the commit that added the probe
     (`env -i` rule, #10552).
   - For each of the three workflows, it reads up to 5 completed `pull_request` runs and 5
     completed `merge_group` runs created after that floor. That is about 6 list calls plus 30 jobs
     calls, well inside the shared GITHUB_TOKEN budget.
   - It asserts on every sampled run that the jobs list contains no `detect-changes`, `plan_pr`,
     `verify-upstream-blobs` or non-skipped `preflight` job, and that the required job is the run's
     only non-skipped job. That makes its `created_at` minus the run's first job's `created_at`
     equal 0, which is P1.
   - It asserts P1 only and prints no latency percentiles. Its own-run timings
     (`completed_at - run.created_at`) are not comparable with the decompose script's
     `check.completed_at - ci_run.created_at`, which includes the anchor-skew term. Printing them next
     to the BEFORE table would credit the change with a different measurement.
   - Exit codes (sweeper contract, CTO D6): `0` when the property holds over at least 5 runs per
     check and surface; `1` on any run that violates it, or a cell still below 5 runs after
     `DEADLINE_DAYS=14`; `2` NOT YET (below the floor, inside the deadline); `3` CANNOT ESTABLISH (any
     read, parse, shallow, non-repo or missing-tool failure); `78` refused under xtrace.
   - It follows the sibling template (`scripts/followthroughs/ci-push-dedupe-soak-9512.sh` for the
     runs-list + jobs reads and `DEADLINE_DAYS`; `deploy-channel-first-run-log-13587.sh` for the floor
     and `cannot` helper; `legacy-cf-final-charge-13198.sh` for the xtrace-refusal prologue):
     - `set -uo pipefail` without `-e`, and the xtrace refusal first
     - a dependency loop that exits 3, and `[ -n "${GH_TOKEN:-}" ]`, never `${VAR:?}`
     - the floor from `git log --no-renames --diff-filter=A --format=%cI -- ":(top)<probe path>" | tail -n 1`
       with `GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null`, refusing a shallow or non-repo
       checkout. No lag: a workflow edit takes effect at merge.
     - reads with `status=completed`, `created=%3E<floor>`, `per_page=100`, and jobs with
       `filter=latest`, failing with exit 3 on an incomplete jobs page (`total_count` above the jobs listed);
       a full runs page is expected, not a failure, because the newest-5 post-floor sample is the evidence
       bar (W1, Ruled by CTO agent, 2026-12-18)
     - output limited to counts, workflow filenames, run ids and a closed vocabulary (it lands in a
       public comment)
     - a RETIREMENT header block that lists every registration site
2. **Comparable AFTER numbers (same script, same method as BEFORE):** the tracker issue carries a
   checklist item with the exact agent-runnable command,
   `( set +x; bash scripts/decompose-check-latency-14041.sh --sample 30 --format markdown )`, plus
   the instruction to paste the three target contexts' six rows next to the BEFORE rows from
   `latency-before.md` and to append them to the audit doc.
   - The live mode refuses `GITHUB_ACTIONS=true` (the shared token budget), so it cannot run in the
     sweeper. Any agent session with `gh` auth can run it; it needs no operator credential.
   - It is not tied to any other issue's one-shot.
   - The follow-through closes on P1. The comparable numbers are recorded on the tracker as a
     separate item.

The success criterion, from #14320 item 4: on the fast path, the required check is the run's first
job, so `tail_mean_dag_s` for the three contexts drops to about 0s on both surfaces.

### Before — target rows

Captured 2026-12-18 (exit 0; `RUNS_SAMPLED_PR=30`, `RUNS_SAMPLED_MG=30`,
`UTC_SPAN_PR=2026-12-17T09:37:03Z..2026-12-18T11:20:29Z`,
`UTC_SPAN_MG=2026-12-17T02:26:02Z..2026-12-18T11:59:26Z`, `FETCH_FAIL=0`). The full 14-context table
is in `latency-before.md`.

| Check | Surface | n | p50 | p90 | Bound | Status | Tail mean lat/conc/DAG/q/exec (s) | DAG up-queue share | Attribution |
|---|---|---:|---:|---:|---:|---|---|---:|---|
| `sentry-destroy-required` | pull_request | 22 | 108 | 284 | 180 | BREACH | 359/42/217/87/21 | 84.4% | DAG-position (upstream-queue) |
| `sentry-destroy-required` | merge_group | 30 | 62 | 167 | 120 | BREACH | 194/1/120/54/20 | 76.1% | DAG-position (upstream-queue) |
| `rundevoo-destroy-required` | pull_request | 22 | 93 | 354 | 180 | BREACH | 362/25/212/111/20 | 79.5% | DAG-position (upstream-queue) |
| `rundevoo-destroy-required` | merge_group | 30 | 66 | 210 | 120 | BREACH | 235/0/113/102/20 | 70.7% | mixed (DAG-position+runner-queue) |
| `vendor-pin-required` | pull_request | 22 | 79 | 209 | 180 | OK | 241/1/117/110/21 | 72.6% | mixed (DAG-position+runner-queue) |
| `vendor-pin-required` | merge_group | 30 | 41 | 123 | 120 | OK | 161/0/58/81/21 | 93.5% | runner-queue |

**Reading.** Today's window is quieter than the audit's: PR p90 is 209-354s, against 481-589s in the
audit. The shape is the same, though. The DAG wait is still the largest tail component on 5 of the 6
rows (58-217s tail mean, 70.7-93.5% of it upstream queue), and it is the hop this PR removes. The
remaining runner-queue tail (54-111s) is the single acquisition that stays. Expected AFTER: the
tail-mean DAG wait goes to about 0s on all six rows, and p90 drops by roughly that amount.

**Sample note.** The pull_request rows have `n=22` from 30 sampled ci.yml runs. The script's
per-check matching decides `n`, and the audit's pull_request rows had the same shortfall (n=22-24).
The AFTER run must use the same script and `--sample 30` so the two sides are matched the same way.

## Architecture Decision (ADR/C4)

### ADR

- **Amend ADR-032.** Append `## Amendment — 2026-12-18 (#14320): the in-job step gate replaces
  detect → heavy → aggregator for three path-gated required checks`. It records:
  - The single-job, step-gated required check (the #8450 variant) is the preferred shape for a
    path-gated required check whose heavy work needs **no** job-level concurrency or mutex.
    `sentry-destroy-required`, `rundevoo-destroy-required` and `vendor-pin-required` now use it.
  - The detect → heavy → aggregator shape stays for gates whose heavy job holds a mutex
    (`tenant-integration-required`, dev-Supabase).
  - The verdict scripts bind the changed flag.
  - The heavy guard is `== 'true'` (fail closed at the verdict on an empty flag). This deliberately
    inverts the `!= 'false'` polarity the #8450 text describes for `e2e`, and the amendment corrects
    that stale sentence (CTO D4).
  - The job-level `if:` on sentry/rundevoo is a pure event literal with no `needs:` and no data
    dependence. #8450 rejected a detector-derived job-level `if:`, which can green-skip. An event
    literal skips only on push and dispatch, where the context gates nothing.
  - The verdict step runs its script under `env -i` because the plan steps export credentials to
    `$GITHUB_ENV` (CTO D1).
  - The job-level `apply` concurrency replaces the workflow-level block; keeping both with the same
    group name would self-deadlock.
  - This is not an ADR-276 stage (Decision 3(g) does not apply).
  - The context names, the ruleset and ADR-276 Decision 4 are unchanged.
  - Cite the measured saving.
- **ADR-216 addendum line** (append-only, prose only): the two A8 exemption keys
  (`apply-sentry-infra.yml:sentry-destroy-required`, `apply-rundevoo-infra.yml:rundevoo-destroy-required`)
  are retired. Both workflows left A8 scope when their concurrency moved to the job-level `apply`
  group. ADR-216's `## Addendum - 2026-12-17 (#14319)` names the `EXEMPT` literal in
  `pr-fanout-ledger.test.sh` as the single source of truth and does not copy the list, so the addendum
  states the retirement in prose and edits no list. The reaper wording that named the old aggregator
  jobs now refers to the collapsed jobs.
- **ADR-276 Decision 3(g)** (a dated amendment for any "stage" that changes CI behaviour) does not
  apply: this PR is not an ADR-276 stage. It removes runner acquisitions inside three workflows and
  changes no pool, kill switch or census. The ADR-032 amendment says so in one sentence, so a reader of
  ADR-276 is not left wondering.
- ADR-006's table row for `apps/web-platform/infra/sentry/` names the group literal, which is
  unchanged. No edit, because the serializer is the same group, now scoped to `apply`.

### C4 views

No C4 impact. All three model files
(`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) were checked:

- **External human actors:** none new. Operators merge PRs, as before.
- **External systems:** Sentry, Cloudflare (rundevoo), the GitHub Actions pool and the upstream vendor
  repo are already modeled or out of view. No new vendor.
- **Containers and data stores:** the R2 state backend is unchanged.
- **Access relationships:** unchanged.
- The only topology prose that mentions these workflows is `model.c4` (sentry description:
  "gated pre-merge by `sentry-destroy-required` + `[ack-destroy]`"; and the rundevoo comment). It
  stays true.

A green `bash plugins/soleur/test/c4-count-parity.test.sh` run backs this conclusion. That check runs
in Phase 5.

### Sequencing

The amendment lands in this PR and describes the shipped state.

## Guard Contract

### Guard 1 — collapsed required-gate verdict (flag-bound allow-list)

**Property.** For each of the three required contexts, on `pull_request` and `merge_group`, the job
concludes `success` only when (a) the detect step succeeded, and (b) either the surface changed
(`flag=true`) and the last heavy gate step ran and succeeded, or the surface did not change
(`flag=false`) and that step was skipped.

**Assembly.** The chokepoint is the final `if: always()` verdict step of each collapsed job, which
calls the verdict script (under `env -i`) with three step-derived values (`steps.filter.outcome`,
`steps.gate.outcome`, `steps.filter.outputs.<flag>`). There are **three** call sites, one per
workflow, and **three** scripts. A fourth instance would be a new required context registered in
`infra/github/ruleset-ci-required.tf` with the same shape. The heavy chain is every step between
`filter` and `gate`. Any of them failing skips `gate`, so it is covered by the `(success, skipped,
true)` cell. The native job conclusion covers any failed step after `gate` (the sentry sweep).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Verdict script: accept `(success, skipped, true)` (drop the flag binding on the skipped arm) | RED (verdict suite cell `success skipped true` → expects FAIL) |
| 2 | Verdict script: accept any `heavy` value when `detect == success` (deny-list form) | RED (cells `success cancelled true`, `success failure true`) |
| 3 | Verdict script: exit 0 before evaluating any cell (vacuous dispatch) | RED (every FAIL cell in the suite) |
| 4 | Verdict script: correct first cell, but a second PASS cell `(success, success, false)` added after it | RED (cell `success success false` expects FAIL) |
| 5 | Verdict script: treat an empty or missing flag as `false` | RED (cells `success skipped ""`, missing 3rd arg) |
| 6 | Workflow: the guard on the `gate` step reads `steps.filter.outputs.sentryy` (typo → always skipped) | RED offline by the structural suite's exact-guard-string assertion. Also RED at runtime on the PR that makes the edit: each workflow file is its own detect anchor, so that PR takes the slow path, the flag is `true`, gate is `skipped`, and the verdict FAILs |
| 7 | Workflow: the verdict step loses `if: always()` | RED (`test-single-job-required-gates.sh` assertion (g), all three files) |
| 8 | Workflow: the collapsed job gains `if: github.event_name == 'pull_request'` (drops merge_group) | RED (`scripts/probe-merge-group-coverage.sh` FAILs the context; also assertion (a)) |
| 9 | Workflow: the job key is renamed, or a `name:` key is added | RED (`required-checks-canonical-parity.test.sh` / the merge-group probe finds zero producers; assertion (a)) |
| 10 | Workflow: a SECOND heavy step, after a compliant first, loses its guard (runs on every PR with secrets in env) | RED (assertion (e) checks every step between `filter` and the verdict, not the first) |
| 11 | Workflow: the sentry job's `permissions` drops `pull-requests: read` or gains `issues: write` | RED (assertion (b), exact-set equality) |
| 12 | Verdict `FLAG: ${{ steps.filter.outputs.<flag> \|\| 'false' }}` | RED: (g) exact env, and the E-row `(success,skipped,"")` |
| 13 | Verdict `run` gains `\|\| true` or `; exit 0` | RED: (g) exact run, and the E-row |
| 14 | Verdict `HEAVY_OUTCOME: ${{ steps.gate.conclusion }}` paired with `continue-on-error: true` on gate | RED: (g) exact env, and (h) |
| 15 | `id: gate` moved to "Terraform init" (an earlier heavy step) | RED: (f), the steps after gate are no longer the closed list |
| 16 | A guarded heavy step appended after `gate` | RED: (f) |
| 17 | An unguarded `uses: DopplerHQ/cli-action` after `gate` | RED: (e) and (f) |
| 18 | A heavy step's `if` becomes `always() \|\| <guard>`, or the partly wrapped `${{ steps.filter.outputs.<flag> }} == 'true'` | RED: exact `if` with whole-wrapper-only normalization (e) |
| 19 | The filter writes `changed=` while the guards and verdict read `<flag>` | RED: (d) |
| 20 | Workflow or job `defaults: run: shell: 'true {0}'`, or a verdict `shell:` | RED: (h), and the E-row refuses `shell` |
| 21 | Workflow or job `env: BASH_ENV: …` | RED: (h) |
| 22 | Verdict `FLAG: 'false'` (a literal) | RED: (g) exact env. Also red at runtime on the PR that makes the edit |
| 23 | Script `flag="${3-false}"` | RED: the argc-2 direct call in the verdict suite (AC7) |
| 24 | Script case-folds the flag (`${flag,,}`) | RED: the near-miss `True` cell (AC7) |
| 25 | The sentry/rundevoo heavy guard drops the `github.event_name == 'pull_request' &&` conjunct | RED: (e) exact guard |
| 26 | The verdict `run` drops `env -i …` (the PR-checkout script inherits `$GITHUB_ENV` creds) | RED: (g) exact run |
| 27 | Checkout gains `persist-credentials: true` or an `if:` | RED: (c) |
| AG1 | A comment in the collapsed job names all four sentry guards, and the calls are removed from the gate step | RED: A8/A9 scoped to the gate step (D8c) |
| AG2 | A comment naming the tripwire sits above the call | RED: A2 scoped to the comment-stripped gate run (D8c) |

**Harness rows:**

| # | Harness edit | Expected |
|---|---|---|
| H1 | Verdict suite: the comparison helper (`_expect` in sentry/vendor; the inline loop comparison in rundevoo) ignores rc and always records a pass | RED via an **instrument canary**: in a subshell, `_expect 0` on `success skipped true` must record `fail=1 pass=0`, and `_expect 1` on `success success true` likewise. The canary reports with `printf …; exit 1`, not through `_report`, so the edit that disarms the helper cannot also disarm it. A count floor alone cannot catch this mutant: every case still increments `pass`. |
| H1b | Verdict suite: cells deleted (suite gutted) | RED via the expected-count check. Sentry has none today: add `EXPECTED_TESTS=<re-derived>` equality before its final `fail -eq 0` line. Rundevoo's `EXPECTED_TESTS=30` equality is re-derived for the flag dimension. Vendor's `MIN_ASSERTIONS=26` (a `>=` floor) is raised to the new count. |
| H3 | E-row control: the extracted verdict `run` gets ` \|\| true` in memory | `(success,skipped,true)` must flip to rc 0, else the E-row is not executing the run line |
| H2 | must-PASS non-canonical input: `(success, skipped, false)` with `GITHUB_STEP_SUMMARY` unset for vendor-pin | PASS (exit 0, notice printed, no summary write error). This already exists as vendor suite T16; keep it. |

**Anchor.** The scripts and their suites live in the same diff, so one PR could weaken both. The
outside anchor is the ruleset: the context names are pinned by `infra/github/ruleset-ci-required.tf`
and `scripts/ci-required-ruleset-canonical-required-status-checks.json`, which are checked against the
live ruleset by the daily audit. CODEOWNERS covers `scripts/` and `.github/workflows/`.

### Guard 2 — follow-through probe `required-check-single-hop-14320.sh`

**Property.** The probe exits 0 only when every sampled post-merge `pull_request` and `merge_group` run
of the three workflows (at least 5 per check and surface) contains no `detect-changes`, `plan_pr`,
`verify-upstream-blobs` or non-skipped `preflight` job, and its required job is the run's only
non-skipped job. Exit codes follow the sweeper contract (CTO D6): 0 PASS; 1 a run violates the
property, or a cell is still below the floor after `DEADLINE_DAYS=14` from the floor date; 2 NOT YET
(a cell below the floor, inside the deadline); 3 CANNOT ESTABLISH (any read, parse, shallow-checkout,
non-repo or missing-tool failure); 78 refused (xtrace with `GH_TOKEN` set).

**Assembly.** One loop over the 3 workflows × 2 events. The per-run jobs predicate is one jq filter
over `/actions/runs/{id}/jobs`. The floor check is one count per (workflow, event) cell.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Fixture: one sampled run carries a `detect-changes` job | RED (exit 1) |
| 2 | Probe: the sample loop iterates zero workflows (empty array) | RED (exit 2: floor not met; a "0 checked → exit 0" is the vacuous case) |
| 2b | Fixture: the jobs read fails (fake `gh` exits non-zero), or the checkout is shallow | exit 3 (cannot establish), never 0 or 2 |
| 2c | Fixture: a cell holds 4 runs and the injected clock is floor + 15 days | exit 1 (deadline passed) |
| 2d | Probe run with `set -x` and `GH_TOKEN` set | exit 78 |
| 2e | Probe run under `env -i` with only `PATH`, `HOME` and `GH_TOKEN` (the sweeper's environment) | runs to its verdict, no unbound-variable crash |
| 3 | Fixture: the first workflow is compliant; a second workflow's run carries a non-skipped `preflight` job | RED (exit 1: the check must not stop at the first workflow) |
| 4 | Fixture: 4 runs for one cell, inside the deadline | exit 2 (NOT YET) |
| 5 | Fixture: a pre-merge run (created before the floor) carrying `detect-changes` | PASS (exit 0: the window is pinned past the merge) |

## Observability

```yaml
liveness_signal:
  what: "the three required check-runs (sentry-destroy-required, rundevoo-destroy-required, vendor-pin-required) on every PR head and merge_group candidate"
  cadence: "per-run"
  alert_target: "PR merge box (required context red or Expected) + merge-queue-stall-check.yml for a merge_group context that never reports"
  configured_in: ".github/workflows/apply-sentry-infra.yml, .github/workflows/apply-rundevoo-infra.yml, .github/workflows/vendor-pin-verify.yml, infra/github/ruleset-ci-required.tf"

error_reporting:
  destination: "GitHub check-run annotations (::error:: from the verdict scripts) + step summary"
  fail_loud: "'::error::<x> gate FAILED closed (detect=…, plan|verify=…, flag=…)' line on the required check-run"

failure_modes:
  - mode: "collapsed job excludes merge_group, so the context never reports and the queue stalls"
    detection: "scripts/probe-merge-group-coverage.sh in CI (required-checks-merge-group-coverage.test.sh) + merge-queue-stall-check.yml"
    alert_route: "red required test check on the PR / merge-queue stall issue"
  - mode: "heavy steps skipped while the surface changed (guard typo)"
    detection: "verdict flag binding FAILs the required context on the next surface-touching PR"
    alert_route: "red required context on that PR"
  - mode: "job key renamed, so the context silently stops being produced"
    detection: "required-checks-canonical-parity.test.sh + merge-group probe (zero producers)"
    alert_route: "red required test check"
  - mode: "fast path still pays 2 hops after merge (regression)"
    detection: "scripts/followthroughs/required-check-single-hop-14320.sh via scheduled-followthrough-sweeper.yml"
    alert_route: "follow-through tracker issue stays open / sweeper failure comment"

logs:
  where: "GitHub Actions run logs for the three workflows"
  retention: "90 days (repository Actions log retention)"

discoverability_test:
  command: bash scripts/probe-merge-group-coverage.sh
  expected_output: "merge-group-coverage=OK"
```

## User-Brand Impact

- **If this lands broken, the user experiences:** every PR in the repo (including community and bot
  PRs) sits at "Expected — Waiting" on `sentry-destroy-required`, `rundevoo-destroy-required` or
  `vendor-pin-required`, or the merge queue stalls. The other failure is fail-open: an unacknowledged
  Sentry monitor destroy or rundevoo.run zone destroy merges, and the live alerting or DNS
  disappears after the push-to-main apply. The apply's own destroy gate on push still catches that
  case.
- **If this leaks, the user's workflow is exposed via:** none new.
  - The collapsed job keeps `pull_request` (never `pull_request_target`).
  - Prod secrets are referenced only by steps guarded
    `github.event_name == 'pull_request' && steps.filter.outputs.<flag> == 'true'`, the same two keys
    as `plan_pr`'s job `if:` today (CTO D2).
  - The credentials those steps export to `$GITHUB_ENV` do not reach the `always()` verdict step,
    which runs under `env -i` (CTO D1). The checkout no longer persists the token in `.git/config`
    (CTO D3).
  - GitHub withholding secrets from fork `pull_request` runs is the boundary. The fork refusal turns
    that into a named error.
  - Scope deltas, all read-only: on sentry, `actions: read` now also covers checkout and detect, and
    `pull-requests: read` is explicit for the plan steps (CTO F7; today `plan_pr`'s PR-commits read
    works without it only because the repository is public). Vendor-pin's detect loses
    `actions: read`, `pull-requests: read` and the unused `GH_TOKEN`. Rundevoo is unchanged.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** CI-topology change behind three fail-closed layers: the
  flag-bound verdict, the merge-group probe, and the push-time apply destroy gate. No user data, no
  credential scope widening, and no production write path changes. A defect shows up as a red or
  pending check on PRs, not as user-facing breakage.

*Scope-out override:* `threshold: none, reason: the diff touches workflow files that read prod
credentials (Sentry IaC token, Doppler prd_terraform) but moves those reads verbatim behind the same
pull_request-and-flag guard and fork refusal, strips the exported credentials from the verdict step
with env -i, and adds no new secret consumer or write scope.`

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "#14320 implement and ship" [brief] | Phases 1-6, all Files to Edit | mapped |
| 2 | "Collapse the `pull_request` / `merge_group` path-detection + conditional heavy check + required check emission of `apply-sentry-infra.yml` (`sentry-destroy-required`), `apply-rundevoo-infra.yml` (`rundevoo-destroy-required`), and `vendor-pin-verify.yml` (`vendor-pin-required`) into a **single job** per workflow" [issue #14320] | Phase 3.1-3.3; the three workflow files | mapped |
| 3 | "Preserve exact required check-run names … and fail-closed `ADR-032` / `ADR-139` invariants" [issue #14320] | Target shape (no `name:`, job key = context); Verdict contract; Guard 1 | mapped |
| 4 | "Gate `jobs.preflight` in `apply-sentry-infra.yml` and `apply-rundevoo-infra.yml` with `if: github.event_name == 'push' \|\| github.event_name == 'workflow_dispatch'`" [issue #14320] | Per-workflow edits, step 2 | mapped |
| 5 | "Move `concurrency:` … from workflow-level to job-level on `jobs.apply`" [issue #14320] | Per-workflow edits, step 1 | mapped |
| 6 | "Re-measure with `scripts/decompose-check-latency-14041.sh --sample 30`" [issue #14320] | `## Latency Measurement` AFTER; Phase 6 | mapped |
| 7 | "Read knowledge-base/engineering/audits/2026-12-17-required-check-latency-decomposition.md first" [brief] | Problem Statement; Research Insights | mapped |
| 8 | "measure required-check latency before/after with scripts/decompose-check-latency-14041.sh and record both in the PR body" [brief] | `## Latency Measurement` (BEFORE file + PR-body section; AFTER follow-through) | mapped |
| 9 | "Do not touch the tunnel-connector-drift census issue." [brief] | Overview Out of scope | mapped |
| 10 | "#14159 … then #13881 — those are separate one-shot runs, not part of this PR." [brief] | Overview Out of scope | descoped — justification: the brief says explicitly that these are separate runs |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Three workflow edits | asks 2, 4, 5 | asked |
| Verdict scripts gain the flag binding | "fail-closed `ADR-032` / `ADR-139` invariants" | asked |
| Verdict suites (tests) | — | inferred — justification: `cq-write-failing-tests-before`; the verdict contract changes and its unit suites are the enforcement contract |
| `pr-fanout-ledger.txt` + `pr-fanout-ledger.test.sh` | — | inferred — justification: the test FAILs on stale A8 exemption keys once concurrency leaves workflow level (CTO risk 1); the ledger prose would become false |
| `test-sentry-alert-adoption-guards.sh`, `test-sentry-full-root-apply.sh`, `changed-path-readers.test.sh` | — | inferred — justification: they key on the deleted `plan_pr` / `detect-changes` job names and would FAIL (KeyError / MISSING) |
| Removal of the vendor-pin duplicate-skip call | — | inferred — justification: keyed on a job this PR deletes; re-keying is fail-open (CTO F2) |
| `scheduled-sentry-alert-drift.yml` text + `sentry-alert-live-fidelity.sh` / `cancel-superseded-pr-runs.yml` comments | — | inferred — justification: operator-facing text and comments would name a job or block that no longer exists |
| ADR-032 amendment + ADR-216 addendum | — | inferred — justification: `wg-architecture-decision-is-a-plan-deliverable`; ADR-216 is the named source of truth for the A8 exemption list (CTO F8) |
| Follow-through probe + test | "measure required-check latency before/after … and record both" | asked (the AFTER half needs post-merge runs and an automated closure per plan Phase 2.9.1) |
| `latency-before.md` | "measure required-check latency before" | asked |

### Split Assessment

- Subsystems touched: 5 — `.github`, `scripts`, `tests`, `plugins/soleur`, `knowledge-base`
- Planned files: 27 (23 edit + 4 create) | Estimated changed lines: ~1,000 (3 workflows ~300 mostly moved lines and net-negative, verdict scripts + suites ~180, new structural suite with E-row and mutation self-test ~250, ledger/test re-keys + adoption-guard re-scope ~120, follow-through probe + test ~180, shard/affected-path rows ~10, ADR/comments ~50)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines (all three are now
  over: the deepen pass added the shard/affected-path registration files and tightened the suites)
- Recommendation: single PR. The subsystem-root count and the line estimate are over the threshold,
  but every root outside `.github`/`scripts` is a pin or a record of the workflow change: tests keyed
  on job names, an ADR amendment. About 300 of the lines are moved verbatim (the transplant). Splitting would land a workflow change whose pinning tests are red, or
  tests that describe a topology that does not exist yet. The one separable seam is the follow-through
  probe (Phase 6), which can land in the same PR or a follow-up without breaking anything. It stays
  here because the AFTER measurement is part of the ask.

## Acceptance Criteria

<!-- founder-stated check: see plan-founder-check.md -->

- [ ] AC1: `jobs` in `apply-sentry-infra.yml` is exactly `{preflight, sentry-destroy-required, apply}`;
  in `apply-rundevoo-infra.yml` exactly `{preflight, rundevoo-destroy-required, apply}`; in
  `vendor-pin-verify.yml` exactly `{vendor-pin-required}`. Verified with
  `python3 -c "import yaml,sys;print(sorted(yaml.safe_load(open(sys.argv[1]))['jobs']))" <file>`.
- [ ] AC2: none of the three required jobs has a `name:` key or a `needs:` key. The sentry and rundevoo
  jobs' `if:` is `github.event_name == 'pull_request' || github.event_name == 'merge_group'`. The
  vendor-pin job has no `if:`. Asserted by `bash tests/scripts/test-single-job-required-gates.sh`
  (a), and `bash scripts/probe-merge-group-coverage.sh` prints `merge-group-coverage=OK`.
- [ ] AC3: neither apply workflow has a top-level `concurrency:` key. Each `jobs.apply.concurrency`
  equals `{group: terraform-apply-<x>-infra-${{ github.ref }}, cancel-in-progress: false}` with the
  group string byte-identical to the pre-change workflow-level one. Compare against
  `git show "$(git merge-base origin/main HEAD)":<file>`, never against a moving `origin/main`.
- [ ] AC4: `jobs.preflight.if` in both apply workflows is
  `github.event_name == 'push' || github.event_name == 'workflow_dispatch'`, and `jobs.apply.if` is
  unchanged versus the merge-base (`git show "$(git merge-base origin/main HEAD)":<file>`).
- [ ] AC5: the detect step (`id: filter`) `run:` bodies are byte-identical to the merge-base's
  `detect-changes` step bodies (`git show "$(git merge-base origin/main HEAD)":<file>`; diff the
  `yaml.safe_load`-extracted strings). There are two named exceptions, both in vendor-pin: the push
  arm loses its `main-push-duplicate-skip.sh` call, and the step `env` loses `GH_TOKEN` and
  `MERGE_SHA`. The anchor regex lines are unchanged in all three.
- [ ] AC6: every step strictly between `filter` and the verdict in each collapsed job has an `if:`
  **equal to** the job's guard: `github.event_name == 'pull_request' && steps.filter.outputs.<flag> == 'true'`
  (sentry, rundevoo) or `steps.filter.outputs.vendor == 'true'` (vendor-pin). Two named exceptions in
  sentry: the sweep (AC8) and the upload, whose unchanged `failure() && steps.sweep.outcome == 'success'`
  is covered through the sweep. Exactly one step has `id: gate`, followed by the closed list
  `[sweep, upload, verdict]` (sentry) or `[verdict]`. The verdict step is last, `if: always()`, its
  `env` is exactly the three `${{ steps.… }}` values, and its `run` is exactly the `env -i …` line from
  the Target shape. The checkout is the only step before `filter`, has no `if:`, and sets
  `persist-credentials: false`. Asserted by `test-single-job-required-gates.sh` (c)-(h) and the E-row.
- [ ] AC7: the three verdict suites pass, and each contains the cells `(success,success,true)` →
  PASS, `(success,skipped,false)` → PASS, and FAIL for `(success,skipped,true)`,
  `(success,success,false)`, `(success,skipped,"")`, `(success,cancelled,true)`,
  `(failure,skipped,false)`, and the flag near-misses `True`, `FALSE`, `true ` and `false ` on both
  PASS arms. The missing-argument cells call the script **directly** with argc 2
  (`bash "$VERDICT" success skipped`) and argc 0, not through `_expect` (which always passes three
  positional args, so "missing" would silently equal `""` and a `${3-false}` mutant would survive).
  The `(success,skipped,true)` FAIL cell also asserts that the `::error::` text contains `flag=true`.
  Each suite carries the H1 canary and the H1b count.
- [ ] AC8: in the sentry collapsed job, the sweep step's `if:` is
  `failure() && github.event_name == 'pull_request' && steps.filter.outputs.sentry == 'true'`. No step in any collapsed job other than the
  verdict carries a bare `always()`. Check:
  `python3 -c "import yaml,sys;j=yaml.safe_load(open(sys.argv[1]))['jobs'][sys.argv[2]];print([s.get('name',s.get('id')) for s in j['steps'] if 'always()' in str(s.get('if',''))])" <file> <job>`
  prints exactly the verdict step's name.
- [ ] AC9: `vendor-pin-verify.yml` contains no `concurrency:` key and no `main-push-duplicate-skip`
  token. `scripts/main-push-duplicate-skip.sh` is unchanged.
- [ ] AC10: `infra/github/ruleset-ci-required.tf`, `scripts/required-checks.txt`,
  `scripts/ci-required-ruleset-canonical-required-status-checks.json` and
  `scripts/required-check-wallclock-bounds.tsv` are unchanged in the PR diff
  (`git diff --name-only origin/main...HEAD` does not list them).
- [ ] AC11: these suites pass locally:
  - `bash plugins/soleur/test/pr-fanout-ledger.test.sh` (no EXEMPT keys for the two
    `*-destroy-required` jobs; B-A8-2 re-derived)
  - `bash plugins/soleur/test/changed-path-readers.test.sh` (now with the `rundevoo-filter` row,
    `STEP_FLOOR=16`)
  - `bash tests/scripts/test-sentry-alert-adoption-guards.sh` (A2/A8/A9/A11 gate-step-scoped, AG1/AG2
    red on their mutants)
  - `bash tests/scripts/test-sentry-full-root-apply.sh`
  - `bash plugins/soleur/test/vendor-bundle-coverage.test.sh`
  - `bash plugins/soleur/test/required-checks-canonical-parity.test.sh`
  - `bash plugins/soleur/test/required-checks-merge-group-coverage.test.sh`
  - `bash plugins/soleur/test/c4-count-parity.test.sh`
  - `bash tests/scripts/test-single-job-required-gates.sh`
  - `bash scripts/followthroughs/required-check-single-hop-14320.test.sh`
  - the destroy-guard counter and parity suites, and the extra suites added to Phase 5
  - `bash scripts/lint-orphan-test-suites.sh` (both new suites classified)
- [ ] AC12: `scripts/pr-fanout-ledger.txt` job counts are 3 / 3 / 1 for the three rows, and no row text
  claims a workflow-level group or a `verify-upstream-blobs` group.
- [ ] AC13: the ADR-032 amendment and the ADR-216 addendum are appended. Nothing above them in either
  ADR is edited (ADR-216 is append-only).
- [ ] AC14: `knowledge-base/project/specs/feat-one-shot-14320-collapse-fast-path-required/latency-before.md`
  exists, and the PR body contains `## Required-check latency (before / after)` with the three BEFORE
  rows and the AFTER method (the follow-through tracker issue number and the decompose command).
- [ ] AC15: `scripts/followthroughs/required-check-single-hop-14320.sh` and its `.test.sh` exist. The
  test drives the Guard 2 matrix rows to the stated exit codes. The ship phase files the tracker with
  the `<!-- soleur:followthrough script=scripts/followthroughs/required-check-single-hop-14320.sh earliest=<merge+1d> secrets=GH_TOKEN -->`
  directive and the `follow-through` label.
- [ ] AC16: on the PR's own `pull_request` CI, all three required contexts report and are green.
  This PR touches every anchor, so the gate step runs with outcome `success`: the slow path, verdict
  cell `(success,success,true)`. On the PR's own `merge_group` run (the merge-queue candidate is built
  from this PR's workflow files), all three report green via the fast-path cell
  `(success,skipped,false)` with exactly one non-skipped job per workflow. Both are read from this
  PR's own runs (`gh run view <id> --json jobs`), so no unrelated PR is needed.
- [ ] AC17: the PR body records the measured local runtime of each new suite
  (`test-single-job-required-gates.sh`, `required-check-single-hop-14320.test.sh`). Both are
  offline. The body also states the leg they are registered in, because #14159 and #14252 rebalance
  `scripts/test-all.sh`.
- [ ] Post-merge AC18 (the merge effect): the merge push fires `apply-rundevoo-infra.yml`, because
  `scripts/rundevoo-destroy-gate-verdict.sh` is on its push `paths:` list. In that run:
  - `preflight` runs and is not skipped.
  - `apply` concludes `success`, and its plan step prints `No changes.`
  - No pull_request-shaped job (`rundevoo-destroy-required`) runs on the push.

  Verify with `gh run list -w apply-rundevoo-infra.yml -e push -L 1` and `gh run view <id> --json jobs`.
  The ship/postmerge phase names that run in a PR comment.
- [ ] Post-merge (automated by the follow-through): over 10 or more post-merge PR and merge_group runs
  per check, the required job is the only non-skipped job.

## Domain Review

**Domains relevant:** none

No cross-domain implications detected: this is an infrastructure/tooling change. The only actor
affected is the CI pipeline (PR authors see faster required checks). There is no product, marketing,
legal, finance, sales, support or operations surface, no UI file, no user data and no new vendor.

## Test Scenarios

- **Unit (verdict suites).** Given the 3-arg verdict script, when called with every cell of the
  contract table, then exactly `(success,success,true)` and `(success,skipped,false)` exit 0, and
  every other cell exits 1 with an `::error::` line naming detect, heavy and flag.
- **Unit (vendor-pin notice).** Given `(success,skipped,false)` with `GITHUB_STEP_SUMMARY` set to a
  temp file, then exit 0, the summary gains the warning line, and the text no longer cites #8919
  duplicate proof.
- **Integration (structure pins).** Given the edited workflows, when the adoption-guard,
  full-root-apply, changed-path-readers, fan-out-ledger and merge-group-coverage suites run, then all
  pass with the collapsed job keys.
- **Integration (live, PR's own CI).** Given this PR edits `.github/workflows/apply-sentry-infra.yml`,
  `apply-rundevoo-infra.yml` and `vendor-pin-verify.yml` (each is its own anchor), when CI runs, then
  each collapsed job takes the slow path (flag `true`), the heavy steps run, and the verdict passes on
  `(success,success,true)`. This is the self-trigger exercise of the new shape.
- **Integration (live, merge_group).** When this PR enters the merge queue, then each collapsed job
  takes the `merge_group` arm (flag `false`), the gate is skipped, and the verdict passes on
  `(success,skipped,false)`. This is the first fast-path exercise.
- **Unit (follow-through).** The Guard 2 matrix rows (1-5, 2b-2e) run against fixture JSON with a fake
  `gh` on PATH and an injected clock and floor. No network.
- **Executed wiring (E-row).** Given the verdict step parsed from each edited workflow, when its exact
  `run:` is executed with each scenario env, then the two PASS cells exit 0 and the three FAIL cells
  exit 1. With ` || true` appended in memory, the `(success,skipped,true)` cell flips to 0 (control).
- **Regression.** Given a PR that does not touch the anchors, then preflight, apply and the heavy
  steps do not run, and the required job is the run's only non-skipped job (post-merge
  follow-through).

## Success Metrics

- Fast-path PR and merge_group runs of the three workflows acquire 1 hosted runner each instead of 2,
  3 or 3 (5 fewer per PR and per merge_group entry in total, issue #14320).
- AFTER `tail_mean_dag_s` for the three contexts is about 0s on both surfaces, measured by the same
  script, and p90 drops by roughly the removed upstream-queue hop (243-443s PR).

## Dependencies & Risks

- **Risk: the runner queue dominates anyway.** The 60-job pool saturation (ADR-276) still applies to
  the one remaining acquisition, so the p90 may stay above the 180s bound on busy days. The win is
  removing one of the two queue waits, not the queue itself.
- **Risk: a heavier single checkout.** The PR fast path now does one full-history checkout (as
  `detect-changes` did) instead of a full one plus a shallow one. The merge_group fast path does a
  shallow one instead of a full plus a shallow. Both are net-negative.
- **Risk: the PR's own runs take the slow path.** This PR touches every anchor, so its runs show the
  slow path. They cannot serve as the fast-path AFTER sample, which is why the follow-through exists.
- **Dependency:** none blocking. #14319 has already merged.

### Precedent diff (deepen-plan §4.4)

The closest in-repo precedent is the `e2e` job in `.github/workflows/ci.yml` (ADR-032 #8450),
pinned by `plugins/soleur/test/ci-e2e-skip-anchors.test.sh`. No other required check uses the
single-job step-gate shape.

| Axis | Precedent (`ci.yml` `e2e`) | This plan | Disposition |
|---|---|---|---|
| Job-level `if:` | `!cancelled() && (…)` with `needs: [push-dedupe]` (the ADR-032 S2 named exception) | Event literal `pull_request \|\| merge_group` (sentry, rundevoo), none (vendor-pin); no `needs:` | Stricter. Recorded in the ADR amendment |
| `fetch-depth` | `(pull_request \|\| merge_group) && '0' \|\| '1'` | `pull_request && '0' \|\| '1'` | Justified: the `merge_group` arm emits `false` without diffing. Pinned by assertion (c) |
| Detect id / output | `id: detect`, `applicable` (true means run) | `id: filter`, `<flag>` (true means changed) | Justified: keeps the `STEP_MANIFEST` change to the job column |
| Guard polarity | `!= 'false'` (empty runs the heavy steps) | `== 'true'` + verdict fails closed on an empty flag | Deliberate inversion (CTO D4). The amendment corrects the stale #8450 sentence |
| Verdict | none; the job conclusion is the verdict | final `always()` step, allow-list script under `env -i` | Required by the inversion; stricter |
| Skip legibility | `::notice::` + step summary | `::notice::` + step summary in all three scripts | Aligned (CTO D7) |
| `timeout-minutes` | 20, with a #8020 headroom comment | 15 / 15 / 10, with a headroom comment | Aligned on the comment (R1 keeps the values) |
| Structural pin | `ci-e2e-skip-anchors.test.sh` (no issue number) | `test-single-job-required-gates.sh` (no issue number) | Aligned (CTO D5) |

Job-level concurrency precedents (`apply-web-platform-infra.yml`, `apply-deploy-pipeline-fix.yml`,
`apply-git-data-root-key.yml`) all use `cancel-in-progress: false` with stable literal groups. This plan
keeps the expression group `terraform-apply-<x>-infra-${{ github.ref }}` byte-identical to today's
workflow-level one, so an in-flight old-shape run and a new-shape `apply` contend on the same name
across the cutover. `apply`'s `if:` pins `refs/heads/main`, so the expression is effectively a
constant there. Per learning `best-practices/2026-07-05-cross-pipeline-serialization-via-shared-job-level-concurrency-group.md`,
a workflow-level and a job-level block with the same group self-deadlock. Assertion (i) pins that the
workflow-level block is gone.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold fails `deepen-plan` Phase 4.6. This one is filled.
- **A bare `steps.x.outcome` in `env:` is a literal string.** Only `if:` auto-wraps expressions. Every
  verdict `env:` value is written `${{ steps.… }}`, and the structural suite pins the exact strings.
- **Do not write `fetch-depth: ${{ … && 0 || 1 }}`.** The falsy zero yields `1`, the detect diff
  against `origin/$BASE_REF` then fails, and the gate goes red on every PR. Use the string `'0'`.
- **Do not add `always()` to the collapsed jobs' job-level `if:` as a habit.** There is no `needs:`
  left for it to override, and `always() &&` adds nothing. The probe accepts the plain `||` form.
- **Do not move the vendor-pin job-level concurrency onto the required job** (CTO F3).
- **A job-level `permissions:` block replaces the workflow default.** Restate `actions: read`
  (sentry: `sentry-last-applied-sha.sh`, which breaks without it). Add `pull-requests: read`
  explicitly: today the PR-commits read for `[ack-destroy]` works without it only because the repo is
  public (CTO F7), and making the scope explicit removes that dependency.
- GitHub's docs list `skipped` as a possible `steps.<id>.outcome` value but do not separate "its `if:`
  was false" from "an earlier step failed". The design does not depend on the distinction: the verdict
  passes two exact cells and fails closed on any other value, including `''` for a step that never
  resolved. (docs.github.com, contexts reference, `steps` context.)
- Timeout and cancel always end the job non-success, and the docs say a cancelled, failed or timed-out
  check does not satisfy a required status check ("Successful check statuses are `success`, `skipped`,
  and `neutral`"). The `always()` verdict step is a diagnostic on those paths, not the safety net. The
  docs recommend `!cancelled()` over `always()`; the repo learning forbids `!cancelled()` on required
  jobs, and step-level `always()` on the verdict is deliberate.
- **Job-level `permissions:`**: the quotable rule is "if you specify the access for any of these
  permissions, all of those that are not specified are set to `none`". The plan's "a job block
  replaces the workflow default" is the practical consequence.
- Do not write anywhere (ADR, ledger, comments) that `merge_group` runs have secrets. The docs are
  silent. The design does not need it: the `merge_group` arm sets the flag `false` before any
  secret-reading step.
- Job-level concurrency has the same one-running-plus-one-pending semantics as workflow-level, and a
  newer pending `apply` evicts an older pending one regardless of `cancel-in-progress`. Whether a job
  skipped by its `if:` enters the group is undocumented. `apply` skips on pull requests and merge
  groups, and AC18 is the first live check.
- The `merge_group` event has no `github.base_ref`. The detect step's non-PR short-circuit comes before
  any `git diff`, and it must stay first.
