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

No other edited path is on a push filter. The sentry README edit was dropped for this reason (see
`Deliberately not edited`). The sentry verdict script is not on the sentry push `paths:` list, and
`.github/workflows/*` edits do not fire their own push triggers.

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
| ADR-032 "always-run aggregator" is the canonical shape | ADR-032 `## Amendment — 2026-09-21 (#8450)` already records the in-job step gate (`ci.yml` `e2e`) and rejects a detect job + `needs:` for a required check. | The ADR-032 amendment extends the #8450 variant to these three gates (CTO F8). |

## Research Insights

### Premise Validation (Phase 0.6)

- #14320 is OPEN, and the draft PR #14395 is this pipeline's own. No other open PR names it.
- #14041 is CLOSED (PR #14316) and #14319 is CLOSED (PR #14357, merged 2026-12-18T06:38:45Z). #14319
  touched `pr-quality-guards.yml` only, so it does not change the three contexts measured here.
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
- `2026-12-17-process-sub-exit-swallowing-symlink-trailing-slash-and-always-concurrency-lock.md`: no
  `!cancelled()` on required jobs. With concurrency moved off the PR path, the A8 exemptions for both
  aggregators go stale and are removed.
- `best-practices/2026-07-05-cross-pipeline-serialization-via-shared-job-level-concurrency-group.md`:
  the job-level group literal on `apply` must equal today's workflow-level literal byte-for-byte.
- `workflow-issues/2026-10-10-a-text-pin-on-a-gate-step-is-not-the-gate-and-each-fix-needed-its-own-executed-pin.md`:
  verdict cells are tested by executing the script, not by grepping YAML.
- `best-practices/2026-07-02-gha-run-default-shell-has-pipefail-guard-grep-substitutions.md` and
  ADR-170: the detect step keeps its `|| grep_rc=$?` capture and its `set +e` brackets verbatim.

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
  timeout-minutes: <15 | 15 | 10>
  permissions: { ... }          # restated: a job block REPLACES the workflow default (CTO F7)
  steps:
    - checkout                  # ONE checkout; fetch-depth: ${{ github.event_name == 'pull_request' && '0' || '1' }}
    - id: filter                # detect step: body moved VERBATIM from detect-changes (anchors byte-identical)
    - <heavy steps>             # each: if: steps.filter.outputs.<flag> == 'true'
    - id: gate                  # the LAST heavy gate step carries the id the verdict reads
    - <failure()-only steps>    # sentry only: `failure() && steps.filter.outputs.sentry == 'true'` (CTO F6)
    - name: Aggregate gate verdict (fail-closed)
      if: always()
      env: { DETECT_OUTCOME: steps.filter.outcome, HEAVY_OUTCOME: steps.gate.outcome, FLAG: steps.filter.outputs.<flag> }
      run: bash scripts/<x>-gate-verdict.sh "$DETECT_OUTCOME" "$HEAVY_OUTCOME" "$FLAG"
```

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
vocabulary). Exactly two cells pass:

| detect | heavy | flag | verdict |
|---|---|---|---|
| success | success | `true` | PASS |
| success | skipped | `false` | PASS (sentry/rundevoo stay silent on this arm; vendor-pin keeps its `::notice::` + step-summary warning) |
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
     destroy gate" with `id: gate`). Each is guarded `if: steps.filter.outputs.sentry == 'true'`.
     Then the sweep (`if: failure() && steps.filter.outputs.sentry == 'true'`), the upload (unchanged
     `failure() && steps.sweep.outcome == 'success'`), and finally the verdict.
   - The `plan_pr` checkout step is dropped. The single leading checkout replaces it, with full
     history on pull requests.
4. Rewrite the comments that name `detect-changes` / `plan_pr` as jobs (the header block, the
   `pull_request:` and `merge_group:` trigger comments, the destroy-gate comment) to say "detect step"
   / "plan steps". Comment-only.

**`apply-rundevoo-infra.yml`**: the same three moves as sentry.

- `if:` normalised to `github.event_name == 'pull_request' || github.event_name == 'merge_group'`
  (drop `always() &&`: there is no `needs:` left for it to override).
- `permissions: { contents: read, pull-requests: read }`, `timeout-minutes: 15`.
- Gate step "Full-root plan + destroy gate" gets `id: gate`.
- No `failure()`-only steps exist here. Audit to confirm.

**`vendor-pin-verify.yml`**

1. Delete `jobs.detect-changes` and `jobs.verify-upstream-blobs`. Rebuild `jobs.vendor-pin-required`.
   The detect step drops its now-unused `GH_TOKEN` and `MERGE_SHA` env keys (their only consumer was
   `main-push-duplicate-skip.sh`). Least privilege: no token in a step that needs none. The job has:
   - no `if:` (all events)
   - `permissions: { contents: read }` and `timeout-minutes: 10`
   - checkout (`fetch-depth` as above)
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
  (the flag) and the contract table above.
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
  - Census of every literal tied to the exemption count, all updated together: the header comment
    ("a sixth key needs a review" becomes "a fourth key"), the comment "Fixed minimum per run: 5
    exemption checks" (becomes 3), and the B-A8-2 comment "all five exemptions go stale" (becomes
    three). Before committing, re-grep the file for `five`/`5 ` near "exemption".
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
  - Assertions that slice by job region now see the detect and verdict steps inside the region. Read
    every A8/A9/A11 predicate and confirm none breaks on the extra steps. If a predicate asserts "no
    step in this job does X", scope it to the gate steps.
- `tests/scripts/test-sentry-full-root-apply.sh` T14: `jobs["plan_pr"]` → `jobs["sentry-destroy-required"]`.
- `plugins/soleur/test/changed-path-readers.test.sh` `STEP_MANIFEST`: change the job column of
  `sentry-filter` to `sentry-destroy-required` and of `vendor-filter` to `vendor-pin-required`
  (step id `filter` unchanged).

**Operator-facing text and stale comments outside the three workflows:**
- `.github/workflows/scheduled-sentry-alert-drift.yml`: the printf lines that say "the reference gate
  in `plan_pr`" become "in the `sentry-destroy-required` plan steps".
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
  literals. Run each suite and confirm the new cells are RED against the unchanged scripts.
- 1.2 Re-key `test-sentry-alert-adoption-guards.sh`, `test-sentry-full-root-apply.sh` T14 and the
  `changed-path-readers.test.sh` manifest rows to the collapsed job names. They go RED until Phase 3
  (`plan_pr` still exists, and the new keys do not yet).
- 1.3 Write the new structural suite `tests/scripts/test-single-job-required-gates-14320.sh` (PyYAML,
  offline, written before the workflow edits). For each of the three workflows it asserts:
  - (a) The required job key exists, with no `name:` and no `needs:`.
  - (b) Job `permissions` equals exactly the CTO F7 set (sentry `{contents: read, actions: read,
    pull-requests: read}`, rundevoo `{contents: read, pull-requests: read}`, vendor-pin
    `{contents: read}`), with no write scope.
  - (c) The first flag-gated step is the fork refusal (sentry/rundevoo). It comes before any step
    whose `env`, `with` or `run` references `secrets.`, `doppler` or `DOPPLER_`. Neither the job-level
    `env:` nor the workflow-level `env:` references `secrets.`, because those would reach checkout
    and filter before the refusal.
  - (c') Every step in the job, wherever it sits, whose `env`, `with` or `run` references
    `secrets.`, `doppler` or `DOPPLER_` carries the flag guard. This catches a secret-reading step
    appended after `gate` without the guard, which would run on every PR.
  - (d) Every step between `filter` and `gate` has `steps.filter.outputs.<flag> == 'true'` in its
    `if:`.
  - (e) No step in the job has `continue-on-error`.
  - (f) The verdict step is last, its `if:` is `always()`, and its `env` references only
    `steps.filter.*` and `steps.gate.*`. It never reads `steps.sweep`.
  - (g) The workflow has no top-level `concurrency:`. In the apply workflows, `jobs.apply.concurrency`
    is the exact group/cancel pair.
  - (h) `jobs.preflight.if` is the push/dispatch expression.

  Register the suite in `scripts/test-all.sh` next to the verdict suites. It goes RED until Phase 3.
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
  - `tests/scripts/test-single-job-required-gates-14320.sh` enforces this.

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
- `scripts/test-all.sh`: register `tests/scripts/test-single-job-required-gates-14320.sh` next to
  the three verdict suites, in the same leg. Also register the new follow-through fixture test with one `run_suite "scripts/required-check-single-hop-14320" bash scripts/followthroughs/required-check-single-hop-14320.test.sh` line next to the sibling `legacy-cf-final-charge-13198` registration. If the registered-suite parity gates (`scripts/lib/test-affected-paths.sh` / shard manifests) reject an unmapped suite, add the matching row the failure names.
- `.github/CODEOWNERS`: add `/scripts/followthroughs/required-check-single-hop-14320.sh` and `.test.sh` lines (`@deruelle`), mirroring the `ci-push-dedupe-soak-9512` pair.

## Files to Create

- `scripts/followthroughs/required-check-single-hop-14320.sh`
- `scripts/followthroughs/required-check-single-hop-14320.test.sh`
- `tests/scripts/test-single-job-required-gates-14320.sh` (structural pins, Phase 1.3; registered in `scripts/test-all.sh`)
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
   - Exit codes: `0` when the property holds over at least 5 runs per check and surface; `1` on any
     run that violates it; `2` (cannot establish) on fewer than 5 runs or any read failure.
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
  - The context names, the ruleset and ADR-276 Decision 4 are unchanged.
  - Cite the measured saving.
- **ADR-216 addendum line** (append-only): the two A8 exemptions
  (`apply-sentry-infra.yml:sentry-destroy-required`, `apply-rundevoo-infra.yml:rundevoo-destroy-required`)
  are retired. Both workflows left A8 scope when their concurrency moved to the job-level `apply`
  group. The reaper wording that named the old aggregator jobs now refers to the collapsed jobs.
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
calls the shared verdict script with three step-derived values (`steps.filter.outcome`,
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
| 6 | Workflow: the guard on the `gate` step reads `steps.filter.outputs.sentryy` (typo → always skipped) | RED at runtime on a surface-touching PR: the flag is `true` and gate is `skipped`, so the verdict FAILs. Covered offline by mutation 1's cell |
| 7 | Workflow: the verdict step loses `if: always()` | RED (`test-single-job-required-gates-14320.sh` assertion (f), all three files) |
| 10 | Workflow: a SECOND heavy step, after a compliant first, loses its flag guard (runs on every PR with secrets in env) | RED (assertion (d) checks every step between `filter` and `gate`, not the first) |
| 11 | Workflow: the sentry job's `permissions` drops `pull-requests: read` or gains `issues: write` | RED (assertion (b), exact-set equality) |
| 8 | Workflow: the collapsed job gains `if: github.event_name == 'pull_request'` (drops merge_group) | RED (`scripts/probe-merge-group-coverage.sh` FAILs the context) |
| 9 | Workflow: the job key is renamed, or a `name:` key is added | RED (`required-checks-canonical-parity.test.sh` / the merge-group probe finds zero producers) |

**Harness rows:**

| # | Harness edit | Expected |
|---|---|---|
| H1 | Verdict suite: `run_case` helper ignores rc (always records pass) | RED: the suite's final `fail == 0 && pass == N` floor (add an explicit expected-count assertion if the suite lacks one) |
| H2 | must-PASS non-canonical input: `(success, skipped, false)` with `GITHUB_STEP_SUMMARY` unset for vendor-pin | PASS (exit 0, notice printed, no summary write error) |

**Anchor.** The scripts and their suites live in the same diff, so one PR could weaken both. The
outside anchor is the ruleset: the context names are pinned by `infra/github/ruleset-ci-required.tf`
and `scripts/ci-required-ruleset-canonical-required-status-checks.json`, which are checked against the
live ruleset by the daily audit. CODEOWNERS covers `scripts/` and `.github/workflows/`.

### Guard 2 — follow-through probe `required-check-single-hop-14320.sh`

**Property.** The probe exits 0 only when every sampled post-merge `pull_request` and `merge_group` run
of the three workflows (at least 5 per check and surface) contains no `detect-changes`, `plan_pr`,
`verify-upstream-blobs` or non-skipped `preflight` job, and its required job is the run's only
non-skipped job.

**Assembly.** One loop over the 3 workflows × 2 events. The per-run jobs predicate is one jq filter
over `/actions/runs/{id}/jobs`. The floor check is one count per (workflow, event) cell.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Fixture: one sampled run carries a `detect-changes` job | RED (exit 1) |
| 2 | Probe: the sample loop iterates zero workflows (empty array) | RED (exit 2: floor not met; a "0 checked → exit 0" is the vacuous case) |
| 3 | Fixture: the first workflow is compliant; a second workflow's run carries a non-skipped `preflight` job | RED (exit 1: the check must not stop at the first workflow) |
| 4 | Fixture: 4 runs for one cell | exit 2 (cannot establish) |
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
- **If this leaks, the user's workflow is exposed via:** none new. The collapsed job keeps
  `pull_request` (never `pull_request_target`), keeps the fork refusal before any secret read, and
  grants only read scopes. Secrets reach only the guarded heavy steps, exactly as in `plan_pr` today.
  The one scope change is an explicit `pull-requests: read` on the sentry job (CTO F7). Today
  `plan_pr`'s PR-commits read works without it only because the repository is public. That is a
  read-only scope the workflow default already grants to every other job in the file. Vendor-pin's
  detect step loses its unused `GH_TOKEN`.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** CI-topology change behind three fail-closed layers: the
  flag-bound verdict, the merge-group probe, and the push-time apply destroy gate. No user data, no
  credential scope widening, and no production write path changes. A defect shows up as a red or
  pending check on PRs, not as user-facing breakage.

*Scope-out override:* `threshold: none, reason: the diff touches workflow files that read prod
credentials (Sentry IaC token, Doppler prd_terraform) but moves those reads verbatim behind the same
fork refusal and event guards, adding no new secret consumer or write scope.`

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
- Planned files: 25 | Estimated changed lines: ~850 (3 workflows ~300 mostly moved lines and net-negative, verdict scripts + suites ~150, new structural suite ~150, ledger/test re-keys ~80, follow-through probe + test ~150, ADR/comments ~40)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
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
  vendor-pin job has no `if:`. Asserted by `bash tests/scripts/test-single-job-required-gates-14320.sh`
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
- [ ] AC6: every step between `filter` and `gate` (inclusive) in each collapsed job carries
  `steps.filter.outputs.<flag> == 'true'` in its `if:`. Two named exceptions in sentry: the sweep
  (AC8) and the upload, whose unchanged `failure() && steps.sweep.outcome == 'success'` is
  flag-covered through the sweep. The gate step has `id: gate`. The verdict step is last, has
  `if: always()`, and passes `steps.filter.outcome`, `steps.gate.outcome` and
  `steps.filter.outputs.<flag>`. Asserted by `test-single-job-required-gates-14320.sh` (d) and (f).
- [ ] AC7: the three verdict suites pass, and each contains the cells `(success,success,true)` →
  PASS, `(success,skipped,false)` → PASS, and FAIL for `(success,skipped,true)`,
  `(success,success,false)`, `(success,skipped,"")`, the missing 3rd arg, `(success,cancelled,true)`
  and `(failure,skipped,false)`.
- [ ] AC8: in the sentry collapsed job, the sweep step's `if:` is
  `failure() && steps.filter.outputs.sentry == 'true'`. No step in any collapsed job other than the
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
  - `bash plugins/soleur/test/changed-path-readers.test.sh`
  - `bash tests/scripts/test-sentry-alert-adoption-guards.sh`
  - `bash tests/scripts/test-sentry-full-root-apply.sh`
  - `bash plugins/soleur/test/vendor-bundle-coverage.test.sh`
  - `bash plugins/soleur/test/required-checks-canonical-parity.test.sh`
  - `bash plugins/soleur/test/required-checks-merge-group-coverage.test.sh`
  - `bash plugins/soleur/test/c4-count-parity.test.sh`
  - `bash tests/scripts/test-single-job-required-gates-14320.sh`
  - `bash scripts/followthroughs/required-check-single-hop-14320.test.sh`
  - the destroy-guard counter and parity suites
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
  (`test-single-job-required-gates-14320.sh`, `required-check-single-hop-14320.test.sh`). Both are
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
- **Unit (follow-through).** The Guard 2 matrix rows 1-5 run against fixture JSON. No network.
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

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold fails `deepen-plan` Phase 4.6. This one is filled.
- **Do not write `fetch-depth: ${{ … && 0 || 1 }}`.** The falsy zero yields `1`, the detect diff
  against `origin/$BASE_REF` then fails, and the gate goes red on every PR. Use the string `'0'`.
- **Do not add `always()` to the collapsed jobs' job-level `if:` as a habit.** There is no `needs:`
  left for it to override, and `always() &&` adds nothing. The probe accepts the plain `||` form.
- **Do not move the vendor-pin job-level concurrency onto the required job** (CTO F3).
- **A job-level `permissions:` block replaces the workflow default.** Restate `actions: read`
  (sentry: `sentry-last-applied-sha.sh`, which breaks without it). Add `pull-requests: read`
  explicitly: today the PR-commits read for `[ack-destroy]` works without it only because the repo is
  public (CTO F7), and making the scope explicit removes that dependency.
- The `steps.<id>.outcome` of a step skipped because an earlier step failed is `skipped`. With
  `flag=true` that is a FAIL cell, which is the intended fail-closed behaviour.
- The `merge_group` event has no `github.base_ref`. The detect step's non-PR short-circuit comes before
  any `git diff`, and it must stay first.
