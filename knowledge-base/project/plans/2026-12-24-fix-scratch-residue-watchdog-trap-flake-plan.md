---
title: "fix: scratch-residue flake - the wait watchdog ran the suite's own cleanup"
type: fix
date: 2026-12-24
slug: fix-scratch-residue-watchdog-trap-flake
branch: feat-one-shot-13330-scratch-residue-flake
issue: 13330
closes: 13330
lane: cross-domain
brand_survival_threshold: none
---

# fix: scratch-residue flake - the wait watchdog ran the suite's own cleanup

Spec lacks valid lane: - defaulted to cross-domain (TR2 fail-closed).

## Overview

`tests/scripts/test-scratch-residue.sh` sometimes fails 22 of its 224 CI rows and blocks #14252 (epic #11556).

Cause: `bounded_wait()` forks a watchdog subshell and sends it TERM as soon as the waited child is gone. For a
SIGKILLed child that is at once. On bash 5.2.21 (the ubuntu-24.04 runners), a TERM that lands before the fork has
dropped the inherited EXIT trap makes the watchdog run the suite's own `cleanup()`. That deletes `$BASE`, and every later
probe finds nothing.

Fix:

1. `bounded_wait()` polls and starts no watchdog, so nothing that carries the suite's trap is ever signalled.
2. `cleanup()` returns at once unless it runs in the suite's own process.
3. Four new rows cover this. Three fail on the old code on any bash version; the fourth is a control.
4. Three other suites stop a watchdog the same way: TERM becomes KILL. T14 also gains a `wait`.

Retrying #14252 is a separate, later PR.

## Research Insights

**Premise validation (2026-12-24).** #13330 and #14252 are open. The only open PR that names #13330 is this branch's own
draft. The brief says to update `FIXED_CASES`, but no such variable exists: the header comment names it, and the code has
`FULL_CASES=136`. A full run is 232 cases (measured; 39 leaves), so that floor would have let 96 rows disappear unnoticed.
The four H5 rows bring a full run to 236.

**Measurements** in Docker `ubuntu:24.04`, bash 5.2.21. A loss is counted by checking the directory. The first-round
counter used a `[ ]` test inside the trap, which is the form that misreports, so its "21 in 40,000" was too low.

| Form | `wait` calls | `$BASE` lost | `No record` lines |
|---|---|---|---|
| Today's code | 17,713 | 2,073 | 0 |
| Today's code, bash 5.3.20 (dev host) | 23,729 | 0 | 0 |
| `[[ "$BASHPID" == "$$" ]]` guard only | 21,583 | 0 | 206 |
| Polling, no guard | 1,362 | 0 | 0 |
| `[ ]` guard (earlier round) | 5,380 | 887 | not counted |
| Watchdog that reports ready first (earlier round) | 3,495 | 0 | 0 |

- The guard alone protects `$BASE`, but the child still enters the suite's trap and still prints the CI signature.
- Why `[ ]` fails: in the leaked trap, a false `[ ]` returned 0 in 701 cases and 127 in 24 (CTO measurement). `[[ ]]` is
  not affected. This has not been confirmed in the bash source.
- `kill -0` polling ends promptly: bash reaps its own children on SIGCHLD, and 20 exited children took 1,030 ms in total
  on both bash versions. Exit codes survive: 7 stays 7, TERM gives 143, and a hung child gives 137.

**Siblings.** I read the 21 other scripts from the first grep, plus a wider sweep of scripts with an EXIT trap.

| Class | Scripts | Action |
|---|---|---|
| TERM to a recently forked subshell, destructive trap, parent continues (in T14 the fork is older, so that edit is a precaution) | `_wait_bound` in `scripts/test-all-affected.test.sh`; the T14 watchdog in `.claude/hooks/memory-backstop.test.sh` | fix here |
| Signals only while already exiting, so the parent deletes the same state anyway | `scripts/test-all.sh` disarm functions, `scripts/workflow-consumer-suites.sh`, `zot-fill-rate-standing-wiring`, kills inside `cleanup` | none |
| Waits for a readiness file, a marker or a long step before TERM | `monitor-lock`, `shellcheck-polite`, `review-scan-gate`, `audit-suite-reads`, `ci-head-verdict`, `workspaces-luks-provision`, `test-all-orphan-log-retention`, `agent-token-tee`, `teardown`, `bastion-runcmd-rehearsal`, `cloudflare-readonly` tests | none |
| Uses KILL, which cannot run a trap, or sends no such signal | `orphan-process-reaper`, `git-commit-secret-scan`, `run-registered-suites`, `key-rotate-workflow`, `kb-semantic-stage2`, `inngest-luks-key-probe` tests | none |

Added after review (2026-12-24). The table above missed three sites. All have at least one command or process between the
fork and the TERM, which narrows the window but does not close it: with one external command in between, a loaded bash 5.2.21
container still lost the directory in 529 of 20,946 calls.

| Site | Action |
|---|---|
| `signal_run` watchdog, `scripts/ci-demand-census.test.sh` | changed to KILL here; the suite runs in CI |
| `_tc_stop_heartbeat`, `scripts/lib/test-contention.sh`, under the EXIT trap of `scripts/test-all.sh` | none: skipped when `CI` is set; 0 losses in 4,399 real calls on 5.2.21. KILL would leak its `sleep`. An owner guard inside `_soleur_scratch_cleanup` would break the runner's watchdog, which deletes the root from a subshell on purpose. A guard at the head of the runner's EXIT trap might fit better (not tested), but is not worth a change to the runner for a loss nobody has seen |
| `stop_load_sampler`, `scripts/pre-push-ratchet-lane.sh` | none: a whole member run sits in between; not measured. KILL would leak its `sleep` |

The guard is the wrong fix for `_wait_bound` and T14. Both also trap TERM, so a guarded child would return from the handler and
keep sleeping. Measured on the `_wait_bound` shape, 15 s per form, bash 5.2.21: TERM lost the directory 203 times in 682
calls and gave 9 false timeouts; KILL gave 0 and 0 in 4,556. KILL adds no orphan, because TERM already leaves the
watchdog's `sleep` behind.

On 5.2.21 a just-forked simple command (`sleep 60 & kill $!`) is exposed too: 185 losses in 194. That goes into the
learning file, not an issue: no such site has failed.

**Learnings applied.** Test on the bash that CI runs, not the dev host's
(`knowledge-base/project/learnings/test-failures/2026-11-30-my-suites-were-green-on-a-bash-ci-does-not-run.md`). A new
workflow cannot be started with `workflow_dispatch` until it is on the default branch, so the probe uses `push`.

**Property list.** P1: only the suite's own process deletes `$BASE` or kills its background jobs. P2: every wait stays
bounded and keeps the child's exit status. P3: a regression of P1 in this suite fails on any bash version. P4: no row can disappear
without failing the suite.

**Cut list.** The readiness handshake (more code than polling, same result). Per-arm subshells (the parent's trap would
still delete the parent's `$BASE`). A stress row inside the suite (not deterministic). A permanent repeat-run workflow. A
follow-up issue for the siblings (fixed here instead).

## Files to Edit

- `tests/scripts/test-scratch-residue.sh`
- `scripts/test-all-affected.test.sh`
- `.claude/hooks/memory-backstop.test.sh`
- `scripts/ci-demand-census.test.sh` (added after review)
- `scripts/lib/scratch-root.sh` (added after review; one comment)

## Files to Create

None. The learning file is written by the compound step.

## Implementation Phases

### Phase 1 - failing rows first

In `tests/scripts/test-scratch-residue.sh`, after the H4 row, add H5a-H5d. Run the suite once: H5a, H5b and H5d must be red
and H5c green.

```bash
# H5 (#13330): only this process may run cleanup's body, and bounded_wait starts nothing that inherits the trap.
sleep 0.1 & h5_pid=$!; bounded_wait "$h5_pid" 5
verdict "$([[ "$!" == "$h5_pid" ]] && echo 0 || echo 1)" "H5a: bounded_wait starts no background job of its own"
mkdir -p "$BASE/h5/forked" "$BASE/h5/owner"; sleep 60 & h5_canary=$!; BG_PIDS+=("$h5_canary")
h5_forked_cleanup() { local BASE="$1"; ( cleanup ); }; h5_forked_cleanup "$BASE/h5/forked"
verdict "$([[ -d "$BASE/h5/forked" ]] && kill -0 "$h5_canary" 2>/dev/null && echo 0 || echo 1)" "H5b: cleanup in a forked child deletes nothing and kills nothing"
kill -KILL "$h5_canary" 2>/dev/null; wait "$h5_canary" 2>/dev/null   # the leaf section ends in a bare wait
BASE="$BASE/h5/owner" bash -c "$(declare -f assert_fixture_dir cleanup); BG_PIDS=(); trap cleanup EXIT"
verdict "$([[ -d "$BASE/h5" && ! -e "$BASE/h5/owner" ]] && echo 0 || echo 1)" "H5c: control: the owning process still deletes its base"
h5_first="$(declare -f cleanup | sed -n 3p)"
verdict "$([[ "$h5_first" == *'[[ "$BASHPID" == "$$" ]] || return 0'* && "$(trap -p EXIT)" == "trap -- 'cleanup' EXIT" ]] && echo 0 || echo 1)" "H5d: the EXIT trap is cleanup, and cleanup starts with the [[ ]] owner guard (a [ ] guard does not hold on bash 5.2: ${h5_first:-<none>})"
```

- H5b uses the suite's real `BG_PIDS`, so on the old code it also kills the H4 child, which is already dead. `BASE` is
  repointed only inside the helper function, so the old code fails one row instead of destroying the run.
- `$!` and `$$` inside `verdict "$( ... )"` keep the suite's values, because a command substitution inherits both. Confirm
  this in the full suite too: H5a must be red in Phase 1 and green after Phase 2.

### Phase 2 - the fix

```bash
cleanup() {
  [[ "$BASHPID" == "$$" ]] || return 0   # [[ ]], not [ ]: see H5d
  ...
}

bounded_wait() {
  local p="$1" t0=$SECONDS
  while kill -0 "$p" 2>/dev/null; do
    (( SECONDS - t0 > $2 )) && { kill -KILL "$p" 2>/dev/null; break; }
    sleep 0.05
  done
  wait "$p" 2>/dev/null; BW_RC=$?
  return 0
}
```

- Use `>` and not `>=`: `SECONDS` is a whole number, so `>=` can fire after 0.1 s of a 1 s bound. With `>`, a 1 s bound fires
  between 1 and 2 s, inside H4's 5 s limit.
- Rewrite the comment above `bounded_wait`: say why there is no watchdog, name bash 5.2 and #13330, and say it must be
  called from the main shell.
- Set `FULL_CASES=236`. Correct the header comment that says the floor is derived from `FIXED_CASES`: the number is typed,
  is the exact count of a full run, and must be raised with every new row.
- In `_wait_bound`, change `kill "$_k"` to `kill -KILL "$_k"`. In T14, change `kill "$WATCHDOG"` to
  `kill -KILL "$WATCHDOG"`. Add a one-line reason to each.

The three sibling edits have no row of their own: changing KILL back to TERM there turns nothing red. Only the comment
protects them.

### Phase 3 - local checks

Run the independent parts together, at most three heavy ones at a time.

- The full suite on the dev host: expect `OK: 236/236`.
- The H5 rows and the wait stress in Docker `ubuntu:24.04`, with the functions extracted from the working tree and from
  `origin/main`.
- `bash scripts/test-all-affected.test.sh --rows 28-28`, the block that calls `_wait_bound`.
- `bash .claude/hooks/memory-backstop.test.sh` on a host where the live arm runs. T14 must report a pass, not a skip.
- `shellcheck` and `scripts/lint-trap-tempfile-ownership.py` on the changed scripts, then the affected gate.

### Phase 4 - evidence on a GitHub runner

A temporary workflow on a throwaway branch, `probe-13330-scratch-residue`. It is never part of this PR's diff.

- **Trigger:** `on: push` to that branch only. `ubuntu-24.04`, `permissions: contents: read`, `timeout-minutes: 45`, and the
  setup steps copied from the `test-scripts` job in `ci.yml`.
- **Stress job (the gate).** It extracts `cleanup` and `bounded_wait` from `origin/main` and from the PR head, then runs each
  for 60 s. The old code must lose `$BASE` at least once; otherwise the runner did not reproduce the bug and the result says
  nothing. The new code must lose it 0 times in at least 300 calls. The
  new calls must also have been enough to see the bug: `new_calls * old_losses / old_calls` must be at least 5. If it is
  lower, the result is inconclusive: run longer and pool all counts from both arms. No old-code loss is also
  inconclusive, never a pass. Any new-code loss is a failure at once.
- **Matrix job (supporting evidence).** 10 jobs x 5 runs, `fail-fast: false`, no retries. Each run goes beside a looping
  `scripts/check-web-host-escrow-config.test.sh`, the suite it ran next to in both failures of the #14252 trial. Each run
  prints its result line. A job takes about 17 minutes, so the matrix takes about 20.
- The probe branch also edits the suite to print the log tail of any failing leaf, for both arms (`d.<leaf>.log` and
  `c.<leaf>.log`), because the suite deletes those logs on exit. At the time that was the only difference from the PR's suite;
  the rows were tightened after review and have not had these 50 runs.
  `fetch-depth: 0` comes with the copied checkout step, and the stress job needs it to read `origin/main`.
- Push once, watch the run with Monitor, and delete the branch afterwards. The run's logs stay available.

**What 50 green runs show.** They put the failure rate below about 5.8% (95% confidence). They cannot show more, because
the failure is rare when suites run one at a time. That is why the stress job is the gate. The runs are spread over ten
machines, so they are 50 of 50 rather than strictly consecutive; the PR says so.

**If one of the 50 is red:**

| Log shows | Action |
|---|---|
| A `No record of process` line, or `$BASE` gone | The fix failed. Do not merge. |
| A named, unrelated cause: a leaf's rc=124, or a leaf's own failure whose log tail shows why (an rc=1 without a visible reason is unexplained) | Report "49 of 50 plus one other", file that cause, and merge. Never re-run it away. |
| No explanation | Do not merge. |

### Phase 5 - close-out

- The PR body carries the measurement table, the probe run's link, and the two out-of-scope notes below.
- After merge, a comment on #13330 names the two other mechanisms.
- The learning file records the bash 5.2 behaviour, the `[ ]` trap, and the wider simple-command form.

## Non-Goals

| Item | Why it is out |
|---|---|
| The 2026-12-14 comment: the anti-vacuity row fails when a leaf exits non-zero (rc=1, created=89) | Different cause. The row already prints both numbers, so it can be diagnosed, and splitting the label would stop no failure. The leaf's rc=1 is still unexplained. |
| The 2026-12-18 comment: a leaf hit its 240 s limit under local load (rc=124) | Different cause: load on a dev host. |
| Retrying #14252 | A separate PR, after this one merges. |

Neither comment gets an issue now. If either shows up again, including in the 50 runs, it is filed then.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. A Soleur contributor would see a red required `test`
  check on an unrelated PR, or a hung test leg.
- **If this leaks, the user's data is exposed via:** no path. The change is confined to four test scripts (and one comment in `scripts/lib/scratch-root.sh`) that work in
  private temporary directories.
- **Brand-survival threshold:** none
- **Threshold decision (challengeable):** test-only shell code, with no production path, credential or user data.

## Observability

```yaml
liveness_signal:
  what: "the suite's result line in the test-scripts CI job (OK: n/n)"
  cadence: "every CI run"
  alert_target: "the required test check on the PR"
  configured_in: "scripts/test-all.sh (run_suite tests/scripts/scratch-residue)"
error_reporting:
  destination: "CI job log; no Sentry, because this is test code"
  fail_loud: "FAILED: n/m, or a [FATAL] vacuity floor line, with exit code 1"
failure_modes:
  - mode: "a forked child runs the suite's cleanup again"
    detection: "rows H5a, H5b and H5d, on any bash version"
    alert_route: "red test check"
  - mode: "rows stop running"
    detection: "the FULL_CASES floor"
    alert_route: "red test check"
logs:
  where: "GitHub Actions job log for test-scripts"
  retention: "the repository's Actions log retention"
discoverability_test:
  command: git grep -hE '^  \[\[ "\$BASHPID" == "\$\$" \]\] \|\| return 0' -- ':(glob)**/*scratch-residue.sh'
  expected_output: "return 0"
```

## Guard Contract

### Guard 1 - cleanup ownership (rows H5a-H5d)

**Property.** In this suite, only the suite's own process ever runs the body of `cleanup()`.

**Assembly.** Every process forked from the suite inherits the one EXIT trap, so there are two chokepoints: the entry of
`cleanup()`, which the installed trap must call (H5d checks that), and `bounded_wait()`, the only function that ends a wait by signalling.

**Mutation matrix.** Rows 1-7 were run on bash 5.2.21 and 5.3.20, using the exact code from Phases 1 and 2 in a small
harness. The fixed code turned no row red. Row 8 was run on the full suite in Phase 3: 235 cases against 236.

**Review amendment (2026-12-24).** The row count is unchanged, but the rows check more than the Phase 1 code shows. H4 also
requires at least 0.9 s and no new background job; H5a uses a child that runs 2.5 s and exits 7; H5c also requires that the
owner kills its background job. Before the floor, the suite checks that the EXIT trap is still `cleanup`, and a count above
`FULL_CASES` now fails too. The old functions therefore fail H4 as well as H5a, H5b and H5d. On bash 5.3.20, in a 10-row slice of the
suite, these mutants each went red: `>=` for `>`, a bound fixed at 1 s, a wrong exit status, a fork on the timeout path, no
kill loop, no guard, a late inline trap, one row added, one row dropped.

| # | Mutation | Must go red |
|---|---|---|
| 1 | Restore the watchdog in `bounded_wait`, keep the guard | H5a |
| 2 | Remove the guard from `cleanup` | H5b, H5d |
| 3 | Replace `[[ ]]` with `[ ]` in the guard | H5d |
| 4 | Make `cleanup` always return (the guard rejects everyone) | H5c, H5d |
| 5 | Restore both old functions (today's code) | H5a, H5b, H5d |
| 6 | Move the guard below the `kill` loop | H5d; H5b usually (it missed 3 of 40 parallel runs) |
| 7 | Install an inline trap, `trap 'rm -rf "$BASE"' EXIT`, instead of `cleanup` | H5d |
| 8 | Delete any one H5 row (the harness) | the floor: 235 cases against `FULL_CASES=236` |

**Must pass, and is not the canonical input.** H5c: a different process with its own base deletes it.

**Anchor.** The floor and the rows sit in the same file, so one edit can change both. What stands outside is the diff review
and the stress job, which runs both functions as committed.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "The suite passes 50 consecutive runs on a GitHub runner, or the SIGKILL arm reaps its child in a way that cannot leak into later arms (each arm in its own subshell with a fresh TMPDIR)" [issue #13330] | Phases 2 and 4 | mapped |
| 2 | "Prefer the smallest change that removes the cause." [brief] | Phase 2 | mapped |
| 3 | "A regression row that fails on the old code DETERMINISTICALLY on any bash." [brief] | Phase 1 | mapped |
| 4 | "Update FIXED_CASES and any floors to match." [brief] | Phase 2, `FULL_CASES` | mapped |
| 5 | "How to get 50 consecutive green runs on a GitHub runner cheaply." [brief] | Phase 4 | mapped |
| 6 | "Decide whether to fix any inline or file ONE follow-up issue." [brief] | Phase 2, sibling edits | mapped |
| 7 | "Say explicitly whether they are in or out of scope and why" [brief] | Non-Goals | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `tests/scripts/test-scratch-residue.sh` | asks 1-4 | asked |
| `scripts/test-all-affected.test.sh`, `.claude/hooks/memory-backstop.test.sh` | ask 6 | asked |
| Phase 3 local checks | "pair them with the direct in-container stress measurement" | asked |
| Phase 4 throwaway workflow | "Do not leave a permanent workflow behind without a reason." | asked |
| Phase 5 close-out | ask 7 | asked |

### Split Assessment

- Subsystems touched: 3 - tests, scripts, .claude
- Planned files: 3 | Estimated changed lines: 45
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Open Code-Review Overlap

None. No open code-review issue names `test-scratch-residue`.

## Acceptance Criteria

- [x] H5a, H5b and H5d are red and H5c is green on the old functions; all four are green on the new ones. Shown on the dev
      host and on bash 5.2.21.
- [x] The full suite prints `OK: 236/236` on the dev host. The CI leg prints `OK: 228/228`, because the two vitest leaves are
      skipped there.
- [x] Mutation rows 1-8 each turn the named row red, and the file is restored after each one.
- [x] The runner stress job shows at least one loss for the `origin/main` functions, and 0 losses in at least 300 calls for
      the PR's functions, with an expected old-code loss count of at least 5 over the same number of calls.
- [x] All 50 matrix runs are reported in the PR body, and any red one is handled by the Phase 4 table.
- [x] `--rows 28-28` passes, and T14 passes on a host where its live arm runs.
- [x] The PR's diff has no file under `.github/workflows/`, and the probe branch is deleted.
- [x] The PR body says `Closes #13330`, names both out-of-scope comments, and says #14252 is retried separately.

<!-- no-test-scenarios -->
Note, 2026-12-24 (no-test-scenarios): this plan has no browser or API scenarios. The behaviour change is in test
scripts only (`scripts/lib/scratch-root.sh` changes in a comment), and the suites named above are its functional check.

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled on five forks on 2026-12-24, and a test-design review of this plan found nothing
blocking; its seven corrections are applied. The rulings are in
`knowledge-base/project/specs/feat-one-shot-13330-scratch-residue-flake/decision-challenges.md`.

## Risks

- **A reused PID.** After bash reaps the child, another process could in theory take its PID, and the poll would then wait
  out its bound and kill that process. It would have to happen within 50 ms, so this is accepted.
- **Slower failures.** A hung child is now killed up to about 1 s after its bound.
- **Setup drift in the probe.** The copied setup steps must match `ci.yml` at the PR's base, or a red run could come from the
  probe itself.
