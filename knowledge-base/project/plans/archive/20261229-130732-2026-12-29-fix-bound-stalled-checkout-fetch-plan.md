---
title: "fix(ci): bound a stalled git fetch in actions/checkout so its own retry starts"
type: fix
date: 2026-12-29
slug: fix-bound-stalled-checkout-fetch
branch: feat-one-shot-14911-bound-stalled-checkout-fetch
issue: 14911
closes: 14911
lane: cross-domain
priority: p2
brand_survival_threshold: none
---

# fix(ci): bound a stalled git fetch in actions/checkout so its own retry starts

## Enhancement Summary

**Deepened on:** 2026-12-29. **Agents:** `soleur:engineering:cto`, repo-research-analyst, learnings-researcher,
code-simplicity-reviewer, architecture-strategist. The full agent fan-out was not run: this is a small CI change on a
contended machine.

1. The block in `ci.yml` goes above `concurrency:`. Above `jobs:` it would turn `ci-parked-hold.test.sh` red.
2. Three workflows with recorded stalls are left out, because editing them starts Doppler reads.
3. Guard 1 lives in the existing engine, with six rows instead of a second checker with eight.

## Overview

`actions/checkout` retries a failed fetch three times, 10 to 20 s apart. A stalled fetch never fails, so it runs to the
job limit, the required check goes red, and the merge queue removes a green PR.

Fix: export two variables that git reads and that `actions/checkout` passes on.

```yaml
env:
  GIT_HTTP_LOW_SPEED_LIMIT: "1000"
  GIT_HTTP_LOW_SPEED_TIME: "60"
```

Git then ends a fetch that stays under 1000 bytes/s for 60 s, and the existing retry starts. They go at workflow level in
four workflows: `ci.yml`, `pr-quality-guards.yml`, `secret-scan.yml` and `vendor-pin-verify.yml`.

**This is a partial fix, by constraint.** Three required contexts with recorded stalls stay unbounded, because editing
their workflow files starts Doppler secret reads in CI: `sentry-destroy-required`, `rundevoo-destroy-required`,
`tenant-integration-required`. They go to one follow-up issue. The PR body must say so.

Spec lacks valid lane: defaulted to cross-domain (TR2 fail-closed).

## Research Insights

**Measured 2026-12-29 (read-only `gh`, plus local servers):**

| Question | Result |
|---|---|
| Healthy checkout step, `ci.yml` | 1966 steps in 107 runs: p50 27 s, p99 41 s, max 69 s for the whole step |
| Healthy checkout step, other required-check workflows and infra-validation | 746 steps: p50 24 s, max 39 s |
| Longest silence on the wire from GitHub | 10 s, 9 s (depth 1) and 5 s (full, 4250 wants). Three requests only |
| Does the CI log show the silence? | No. checkout runs git without `--progress`, so the log is empty for the whole fetch |
| Keepalive-only server (5 bytes per 5 s) | `LIMIT=1000` ends it after TIME; `LIMIT=1` never does (still waiting at 40 s) |
| Silent server, four stall points | exit 128 after TIME (measured before this plan) |
| Stalled TLS handshake | not covered by the variables; curl's connect timeout ended it at 300 s, exit 128, so the retry starts then |
| Retry line in 97 sampled logs | none |

**Stalls that ran to the job limit:** `ci.yml` 4 in those 107 runs (two of them `merge_group`), plus those listed in the
issue. Since 2026-12-20: `pr-quality-guards.yml` 2 (`quality-guards`, `skill-security-scan`), `apply-rundevoo-infra.yml` 3,
`apply-sentry-infra.yml` 1. ADR-270's addendum of 2026-11-03 (#12030) records one in `tenant-integration-required` that
removed a PR from the queue. None found in `secret-scan.yml` or `vendor-pin-verify.yml`.

**Time budget.** A success on the third attempt costs 2 x 60 s + 2 x 20 s = 160 s (2.7 min) more if the stalls start at once,
and more if they start late. The last column uses 160 s. Above 228 s a slow `quality-guards` run no longer fits.

| Job (tightest first) | Limit | Longest recent success | With two stalls |
|---|---|---|---|
| `oracle-selection` | 3 min | 0.8 | 3.5: does not fit; one stall does (2.1). Job is `continue-on-error`, failure means a full battery |
| `oracle-review-required` | 5 min | 0.7 | 3.4 |
| `web-platform-build` | 10 min | 3.6 | 6.3 |
| `skill-security-scan PR gate` | 10 min | 0.8 | 3.5 |
| `quality-guards` | 15 min | 11.2 | 13.9 |
| `test-scripts` | 60 min | 37.4 | 40.1 |

**Reach of a workflow-level env:**

- All three checkout pins in these files (v4.3.1, v4.2.2, v4.1.7) copy `process.env` into git's environment and have the
  same three-attempt retry. Read at each pinned commit.
- `ci.yml` has five explicit `git fetch` steps. They are now bounded too, with no retry. Four end in `|| true` and go on
  with the `origin/main` that checkout fetched; the one in `rule-body-lint` goes red sooner than before.
  The same holds for `scripts/check-backstop-revision.sh` in `pr-quality-guards.yml` (found in review).
- No docker build, npm dependency or suite in these workflows depends on the two variables. `docker build` does not
  receive them. The suites that assert `lowSpeed` check the arguments of a stub git.
- `e2e` and `critical-css-gate` run in a container (git 2.34.1). AC4 checks the variables there.

**Pins that react to a workflow-level env:**

- `scripts/ci-push-dedupe.test.sh`, mode `prsel`: tag `P-TOPENV` rejects ANY workflow-level `env` in `ci.yml`, because
  such a block reaches every job. Must change here.
- `scripts/ci-parked-hold.test.sh`, row `bash-env-workflow-level-new-block`: depends on the order of the top-level keys in
  `ci.yml`. Not edited; the block's position keeps it valid (Files to Edit, item 1).
- `merge-queue-cla-synthetics.yml`: whole-file sha256 in `scripts/lint-bot-synthetic-completeness.sh`, and check W14 "no
  workflow env" in `merge-queue-cla-workflow-wiring.test.sh`. Not edited.
- `plugins/soleur/test/workflow-file-size.test.ts` allows 490,000 bytes; `ci.yml` has 204,378.

**Side effects of editing a workflow file (why four files and not seven):**

- `apply-sentry-infra.yml` and `apply-rundevoo-infra.yml`: the plan step's `filter` regex includes the workflow's own file
  name, so an edit makes the PR read `prd_terraform` and run a full plan.
- `tenant-integration.yml`: its `detect-changes` regex includes its own file name, so an edit starts the tenant suite with
  a dev-config Doppler read. That suite failed on 62 of the last 100 `main` pushes (#14539, #14845), so it could also block
  this PR.
- None of those filters matches the files this plan edits. The edit under `plugins/soleur/` does start the usual plugin
  release workflow after the merge; its Doppler steps are skipped because that caller passes no docker image.

**Premise Validation.** #14911 is open, no PR closes it. The issue says 25 checkout uses in `ci.yml`; the parsed file has
18 checkout steps. The issue proposes `timeout-minutes` on the step plus a retry; the retry already exists. Draft PR
#14920 is this branch. #14833, #14908, #7390 and #14903 share no edited line with this plan (#14903 edits other lines of
`secret-scan.yml`).

**Property List.** (P1) A fetch that stops receiving data fails within about a minute. (P2) After that failure the checkout
is tried again. (P3) A healthy fetch is never ended. (P4) A new required-check workflow with a checkout cannot omit the
bound unnoticed.

**Cut List.** Second checkout step -> P2 -> already in `retry-helper.ts`. Step-level `timeout-minutes` -> P1 -> covered by the
two variables. Behavioural test with a stalled local server -> tests git, not this repo -> cut by the CTO ruling.

## Hypotheses

The cause of the stall is not known, and this plan does not claim one. Layers, in order:

- L3 firewall / allow-list: not applicable. The path is a GitHub-hosted runner to github.com; no Soleur firewall is on it.
- L3 DNS / routing: not verified. The job log prints nothing between the fetch command and the cancellation.
- L7 TLS: not verified. A handshake stall would end at 300 s through curl, and the seen stalls ran 10 to 35 minutes, so a
  handshake stall alone does not explain them.
- L7 application (upload-pack goes silent, or only keepalives arrive): not verified; both are covered by the chosen values.

## User-Brand Impact

- **If this lands broken, the user experiences:** CI checkouts that fail on a slow but healthy fetch, so Soleur fixes reach
  app.soleur.ai later. No page, account or data changes.
- **If this leaks, the user's data is exposed via:** no vector. The two values are public constants.
- **Brand-survival threshold:** none
- threshold: none, reason: `secret-scan.yml` gets two timing constants for git, and no scan rule, permission or secret changes.
- **Threshold decision (challengeable):** `none`, because the worst case is a red CI run that a re-run clears.

## Files to Edit

1. `.github/workflows/ci.yml`: add the `env:` block **above the `concurrency:` key**, not above `jobs:`. The comment names
   #14911 and says why the block must stay there: `scripts/ci-parked-hold.test.sh` inserts a second `env:` with `BASH_ENV`
   just above `concurrency:` and expects a red. PyYAML keeps the last duplicate key, so a real block further down would hide
   that mutant and turn the suite red. Checked by parsing both placements. Do not repeat the value line in the comment.
2. `.github/workflows/pr-quality-guards.yml`: same block, also above `concurrency:`.
3. `.github/workflows/vendor-pin-verify.yml`: same block.
4. `.github/workflows/secret-scan.yml`: two lines in the existing `env:`.
5. `scripts/ci-push-dedupe.test.sh`: Guard 2.
6. `scripts/probe-merge-group-coverage.sh`: Guard 1, a loop of about 15 lines before `if failures:`. This engine already
   parses every workflow and handles every `on:` form. Leave its OK line unchanged (the suite matches it by regex).
7. `plugins/soleur/test/required-checks-merge-group-coverage.test.sh`: the six rows of Guard 1. Already registered and
   census-listed, so no registration edit. Raise `EXPECTED_PASSES` (now 73) by the exact number of new assertions.
8. `knowledge-base/engineering/architecture/decisions/ADR-270-merge-queue-with-advisory-codeql-and-post-merge-alert-gate.md`:
   one dated addendum.

## Files to Create

None.

## Open Code-Review Overlap

1 open scope-out names a planned file: #3829 (a CI gate for Sentry monitor types, in `pr-quality-guards.yml`). **Acknowledge:** a
different concern in the same file; it stays open.

## Implementation Phases

**Phase 1, follow-up issue.** File one issue for `tenant-integration.yml`, `apply-sentry-infra.yml` and
`apply-rundevoo-infra.yml`. It names the needed authorization: one PR that edits these files starts one dev-config and two
`prd_terraform` Doppler reads in CI. `tenant-integration.yml` also waits for a green suite on `main` (#14539). It comes
first because the exemption reasons cite its number.

**Phase 2, test first (RED).** Write Guard 1 in the engine and its rows. The suite must be red on the unedited tree, naming
the four workflows.

**Phase 3, the fix (GREEN).** Add the block to the four workflows; quote both values. In the same step change Guard 2 and its
mutants: they edit the real `env:` block of `ci.yml`, which does not exist before this phase.

**Phase 4, record.** ADR-270 addendum: the two values, the measured silence (10 s, three requests), the four exemptions with
reasons, the 300 s handshake residual (one retry fits a usual run of the jobs of 10 minutes or more, not a slow `quality-guards` or `oracle-review-required`), what would
reopen the choice (retry lines on many jobs of the same run), and the way back: `git revert` of the squash commit, because
the values are pinned in four workflows, the engine and `ci-push-dedupe.test.sh`. That revert goes through the same queue
with the bound still active, which holds unless healthy fetches fail three times in a row.

**Local runs.** Guard 1's suite (about 15 s) and `scripts/ci-parked-hold.test.sh` (about 8 s), inside
`systemd-run --user --scope -p CPUQuota=200% -p MemoryMax=4G`, at the same time. `ci-push-dedupe.test.sh` takes about 208 s
and its checker is not a separate file: leave it to CI. The required `test` check on the pushed head is the full battery.

## Guard Contract

### Guard 1 — required-check checkouts carry the bound

**Property.** Every workflow that runs on `merge_group` and uses `actions/checkout` sets both variables to the exact strings
`"1000"` and `"60"` at workflow level, with no job or step overriding them, unless it is exempt by name with a reason.

**Assembly.** The parsed `on:` and `jobs.*.steps[].uses` of every file under `.github/workflows/` (both extensions, `on:` as
string, list or map, and the PyYAML `True` key). `merge_group` in the parsed trigger is the chokepoint: a required context
cannot report in the queue without it. A text search is not enough, because `infra-validation.yml` names `merge_group` only
in comments. Not covered: a checkout inside a local composite action or a called reusable workflow; none of these workflows
gets its checkout that way today.

**Threat model.** Accidental drift: a new required workflow without the block, or an edited value. Not deliberate evasion.

**Mutation matrix:**

| # | Mutation (on a copy) | Expected |
|---|---|---|
| 1 | `"60"` to `"600"` in `pr-quality-guards.yml` only, so the first member still complies | RED, names that file |
| 2 | step-level `GIT_HTTP_LOW_SPEED_TIME` on one checkout step of `ci.yml` | RED |
| 3 | new workflow with `on: [merge_group]` and a checkout, no env | RED |
| 4 | an exempt workflow gains both variables | RED, stale exemption |
| 5 | job-level `GIT_HTTP_LOW_SPEED_LIMIT` on one job of `ci.yml` | RED, names the variable and the job |
| 6 | own dispatch: engine mutant whose checkout test matches nothing | RED: `ci.yml` exists but was not examined |

The must-PASS input is the live tree: `secret-scan.yml` keeps other keys in the same `env:`. The suite's synthesized fixtures
have no checkout, so they stay green. No exact workflow count is asserted: a ninth workflow that carries the bound must pass.

### Guard 2 — ci.yml's workflow-level env is exactly the bound

**Property.** `ci.yml` has no workflow-level `env` other than exactly these two keys with these two string values.

**Assembly.** The top-level `env` of the parsed `ci.yml` in `chk.py`, mode `prsel`, the only place a run-wide variable can
enter that file. `P-TOPDEFAULTS` stays as it is. Residual: a duplicate `env:` above the real block is invisible to this
parser; `check-workflow-duplicate-keys.py`, run by `pr-quality-guards.yml`, catches it.

**Threat model.** Accidental: someone adds a run-wide switch that reaches every job, the bug class the pin was written for.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `y-top-env`, moved into the real block as a third key (a second `env:` is red only through the last-key rule) | RED `P-TOPENV` |
| 2 | new: value `"60"` changed to `"5"` | RED `P-TOPENV` |
| 3 | own dispatch: the comparison in `prsel` replaced by a check that never tags; rows 1 and 2 then find no tag | RED |
| 4 | must PASS: the live `ci.yml` | no tag |

Dispatch is covered by the suite's own `live_check` and `mutate_yml` helpers, which fail when a mutation does not land.

## Observability

```yaml
liveness_signal:
  what: the step header of each checkout lists both variables under "env:" in the job log
  cadence: every CI run
  alert_target: none needed; a missing block turns Guard 1 red in the required test check
  configured_in: .github/workflows/ci.yml
error_reporting:
  destination: GitHub Actions job log and check run
  fail_loud: "The process '/usr/bin/git' failed with exit code 128, then: Waiting N seconds before trying again"
failure_modes:
  - mode: a stall is ended and the retry succeeds
    detection: the "Waiting N seconds" line in a green job's log
    alert_route: none; the job is green
  - mode: three stalls in a row
    detection: the checkout step fails and the check is red with a cause in its log
    alert_route: the PR check and the merge queue removal, as before
  - mode: a healthy fetch is ended
    detection: retry lines on many jobs in one run, or checkout steps over 60 s in job timings
    alert_route: follow the reopen note in ADR-270
logs:
  where: GitHub Actions job logs
  retention: the repository's Actions log retention
discoverability_test:
  command: grep -c GIT_HTTP_LOW_SPEED_ .github/workflows/ci.yml
  expected_output: "2"
```

## Architecture Decision (ADR/C4)

- **ADR:** addendum to ADR-270, which owns queue removals and already records one checkout hang (addendum of 2026-11-03). No new ADR.
- **C4 views:** no change. Checked in `model.c4`: GitHub is already modelled with its edges, and this adds no actor, system,
  store, access relation or count. CI's `c4-count-parity.test.sh` confirms the counts.

## Alternatives Considered

| Alternative | Why not |
|---|---|
| `timeout-minutes` plus a second checkout step | 18 steps in `ci.yml` alone, two steps each; repeats a retry that exists; whole minutes only |
| `LIMIT=1` | does not end a fetch that only receives keepalives |
| `TIME=30` | 3x the longest measured silence instead of 6x, from three samples |
| Step-level env | 18 blocks, and a new checkout can miss it |
| All of the roughly 129 files with a checkout | a stall outside the required checks does not remove a PR from the queue |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "a stalled git fetch in actions/checkout runs to the job limit and drops a green PR from the merge queue" | Files 1 to 4 | mapped |
| 2 | "decide on the other workflows that run on merge_group or produce a required check" | Files 2 to 4, four exemptions, Phase 1 | mapped |
| 3 | "Compare with timeout-minutes plus a second checkout step" | Alternatives Considered | mapped |
| 4 | "Check that a slow but healthy fetch is not cut off" | Research Insights | mapped |
| 5 | "that three attempts plus waits fit in each affected job's timeout-minutes" | Time budget | mapped |
| 6 | "whether workflow-level env reaches other git or docker calls in those jobs and what that changes" | Research Insights, reach | mapped |
| 7 | "whether any test or lint pins the env block or the job shape of ci.yml" | Guard 2 | mapped |
| 8 | "whether an ADR covers CI job limits and needs a line" | File 8 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Files 1 to 4 | "set the two variables as workflow-level env" | asked |
| Guard 2 | "whether any test or lint pins the env block" | asked |
| Guard 1 | — | inferred — justification: without it a new or edited required workflow loses the bound silently, and the exemptions have no record |
| ADR-270 addendum | "whether an ADR covers CI job limits and needs a line" | asked |
| Follow-up issue (Phase 1) | "do not widen the scope to every workflow without a reason you can state" | asked |

### Split Assessment

- Subsystems touched: 4 — `.github/workflows`, `scripts`, `plugins/soleur/test`, `knowledge-base`
- Planned files: 8 | Estimated changed lines: about 130, of which about 18 are in workflows
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. The root count is met only because the pin and the guard must change with the workflows they
  read; splitting would leave `ci.yml` red.

## Acceptance Criteria

### Pre-merge (PR)

- [x] AC1. `git diff --name-only origin/main...HEAD` lists only the eight files above, this feature's plan and spec files, its
  learning, and one bullet in the plan skill. Nothing under `apps/web-platform/infra`, `scripts/lib` or `scripts/test-all.sh`, and none of the four exempt workflows.
- [x] AC2. Guard 1 was red before Phase 3, naming the four workflows, and is green after it. All rows behave as in the matrix.
- [ ] AC3. The required `test` check is green on the pushed head, which includes `scripts/ci-push-dedupe` and
  `scripts/ci-parked-hold`.
- [ ] AC4. In this PR's own CI run, the checkout step header of `test-webplat`, of `e2e` (container) and of
  `skill-security-scan PR gate` (v4.2.2) lists `GIT_HTTP_LOW_SPEED_TIME: 60`. Read with `gh api --allow-escape-sequences`.
- [x] AC5. No check starts a Doppler read because of this diff (some workflows read Doppler on every PR): the plan steps of `sentry-destroy-required` and
  `rundevoo-destroy-required` are skipped, and the `tenant-integration` job is skipped.
- [x] AC6. The PR body has `Closes #14911`, names the three uncovered contexts and the follow-up issue, and says the stall's
  cause is unknown.

### Post-merge (read by hand once 20 runs exist, read-only)

- [ ] AC7. In the first 20 `ci.yml` runs after the merge, no run has the retry line "Waiting N seconds before trying again" in
  the checkout of three or more jobs. A single one is a recovered stall; a cluster means healthy fetches are being ended,
  and reopens the values in ADR-270. (A log cannot tell the two apart for one job, because the fetch prints nothing.)

## Domain Review

**Domains relevant:** none

No cross-domain implications: a CI timing change. The CTO ruled the technical forks (see `decision-challenges.md`).

## Test Scenarios

Covered by the two mutation matrices. No behavioural test of git: the exit was measured today and is recorded above.

## Risks

- **Three samples for the server's silence.** Mitigation: 6x margin; no healthy checkout step in 2712 took over 69 s in
  total; AC7 watches for early ends.
- **A stall that starts late in the fetch** adds the time already spent in that attempt.
- **Precedent.** `plugins/soleur/scripts/deploy-arm.sh` and `web-platform-release.yml` already use 1000 bytes/s with 20 s
  through `-c http.lowSpeed*` on small fetches. Neither runs under the new env.
- **PreToolUse hook.** The workflow security reminder may block the first edit of a workflow file; repeat the edit.
