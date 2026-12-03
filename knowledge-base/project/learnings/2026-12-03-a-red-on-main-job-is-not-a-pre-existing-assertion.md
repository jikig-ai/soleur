---
title: A job that is red on main is not proof that its failing assertion is pre-existing
date: 2026-12-03
category: workflow-issues
module: inngest archive-stale-apps op (PR #13369); ship CI triage; markdown tables
tags: [ci-triage, pre-existing, red-on-main, readonly, sourced-script, markdown-table, cla-outage]
pr: 13369
issues: [12742, 13445, 13464, 13483]
---

# Learning: a job that is red on main is not proof that its failing assertion is pre-existing

## Problem

PR #13369 added `op=archive-stale-apps` (a reviewer-gated hook that archives the two dead
Inngest app rows). It merged as squash `bb03ea88ad`. Late in review, three CI reds were
reported as pre-existing. This branch had caused all three:

1. `validate-vector-config` failed AC3 (vector-pii-scrub). AC3 builds the expected
   SYSLOG_IDENTIFIER set from `SyslogIdentifier=`, `logger -t <literal>` or a `LOG_TAG=`
   assignment. The new marker emitter called `logger -t "$ARCHIVE_TAG"`, which matches none
   of them, so the new `inngest-archive-stale-apps` entry in `vector.toml` had no emitter.
2. `workflow-run-deploy-invariants` G8 failed. The new runbook text in `inngest-server.md`
   listed the web-release runs without naming the deploy arm.
3. `grep-q-pipe-guard` failed on `scripts/cutover-inngest.sh`. The new fixed-token parse
   piped into `grep -m1`, a shape the guard rejects repo-wide because under `pipefail` an
   early-exit grep's match can read as a miss when the exit status is tested. Here the
   output was captured with `|| true`, so it was a guard violation, not a live misread.

All three were fixed, one line each, in pre-squash commit 074260dc83 (`review: close three
branch-caused CI reds the panel missed (P2)`), which reached main through the squash.

A fourth red was not in that list. #13369's PR run 47065562117 (08:20Z) already failed
`deploy-script-tests (4/4)` on GuardA (`drifted: vector.toml`: the new `vector.toml` entry
no longer matched the baked image). Main's 4/4 was green on run 47103712680 and first went
red on 47117129763, the squash push. Bot pin-bump PR #13460 re-bakes the image; at its
head 7a3ad8b8ea (run 47117887383) shard 4/4 passes.

## Solution

- AC3: the emitter uses the literal tag, `logger -t inngest-archive-stale-apps ...`. A
  comment inside `_marker()`, above its `logger` call, explains why the variable can't be
  used.
- G8: the runbook command names the deploy arm (`--event workflow_run`; a later commit on
  the branch added `--event workflow_dispatch`).
- grep-q-pipe: the parse in `_archive_call` reads a herestring
  (`line=$(grep -m1 -E "$re" <<<"$BODY" || true)`), not `printf ... | grep -m1`.

## Key Insight

"Red on main" is a verdict about a **job**. "Pre-existing" is a claim about an
**assertion**. They differ whenever main is already red in the same job for another reason,
which is common: on 2026-12-03 `deploy-script-tests (2/4)` (#13335) was red on main until
#13451 (green on run 47142843404), `(3/4)` (#13329) until #13449 (green on run 47134989921),
and `(4/4)` from #13369's own merge (run 47117129763). A branch-caused failure inside such a
job looks like the old one unless the failure lines are compared.

The three #13369 reds did not even need that comparison. All three checks were green on
main when they failed: `validate-vector-config` is path-filtered and green on main, and
G8 and grep-q-pipe sit in `test-scripts (12/12)`, which main's push runs usually skip
(push-dedupe) but which ran green on main push run 46973371300, the fifth run in the
probe's window at the time. The probe would have said `green-on-main` for all three. The
error was not running the probe.

When the probe does say `red-on-main`, the comparison is in the Sharp edges of
`plugins/soleur/skills/ship/references/red-on-main-quarantine.md`. This session wrote five
inline extraction scripts for it and review found a bug in each, so the script is tracked as
a tested `plugins/soleur/scripts/ci-failure-lines.sh` in #13483. Each draft's bug is a
constraint any extraction must meet:

- Read one job's log, by job id, through
  `gh api --allow-escape-sequences repos/{owner}/{repo}/actions/jobs/<id>/logs`. A run's
  `gh run view --log-failed` mixes every failed job and refuses while the run is in progress.
- Check every `gh` call's exit status and that the job id is numeric: a 502 error body was
  once read as a job id.
- Strip ANSI escapes, carriage returns, timestamps and per-run timings (`(12ms)`,
  `[1.23ms]`, vitest's trailing `23ms`), or every line differs.
- Match this repo's shapes (`FAIL:`, `[FAIL]`, `ERROR:`, the runner's `RED` and
  `UNACCOUNTED` lines, bun `(fail)`, vitest `❯ … N failed`) and `##[error]<msg>` lines, which is how `::error::` is
  logged; drop only `##[error]Process completed with exit code N.`.
- Do not filter self-test control lines (`… EXPECTED …`, `… discounted below`): a filter on
  "expected" deletes real assertions (`FAIL: expected exit 0, got …`), and against a red
  main job the control lines cancel out. On #13369's `test-scripts (12/12)` run 47065562153
  the extraction is the G8 and grep-q-pipe lines, two failing suite names and 9 control lines.
- Compare sorted lines with duplicates kept (`comm -23`) and count after the diff; counting
  first (`uniq -c`) breaks the sort order and marks shared lines as PR-only.
- Report three outcomes distinctly: shared, branch-caused (a PR-only line, or the PR side
  empty while main's is not) and unverified (both sides empty, or a log still unreadable
  after one retry). Empty output must never read as "shared".

## Session Errors

1. **Three branch-caused CI reds were called pre-existing.** See Problem and Key Insight.
   Recovery: fixed one line each in 074260dc83. **Prevention:** run the red-on-main probe
   before calling any CI red pre-existing; `green-on-main` means the red is this PR's. On
   `red-on-main`, compare failure lines first (Sharp edge in
   `plugins/soleur/skills/ship/references/red-on-main-quarantine.md`).
2. **A verifier proposed renaming `ARCHIVE_TAG` to `LOG_TAG` to satisfy AC3.** The hook
   sources `inngest-registry-probe.sh`, which declares `readonly LOG_TAG="inngest-registry-probe"`.
   The rename would have aborted the hook at startup with `LOG_TAG: readonly variable`.
   Worse, if the assignment had been dropped instead, every marker row would have carried the
   probe's tag, not its own. Recovery: rejected; the literal tag was used. **Prevention:**
   before accepting a rename into a conventional name in a script that sources others, grep
   each sourced file for `readonly <NAME>`. A lint's preferred spelling can be taken by a
   sourced file.
3. **The first edit to a runbook table cell put raw `|` characters in a markdown table.**
   The cell was the jq filter in the `functions_changed` / `public_functions_changed` row of
   `inngest-server.md`. GFM splits a table row on an unescaped `|`, even inside a code span.
   Recovery: rewritten as `\|`. **Prevention:** escape every `|` inside a table cell as `\|`.
   No lint catches it here: `.markdownlint.json` sets `"MD056": false`. MD056 would (raw `|`
   flagged, `\|` passes); enabling it means fixing 27 existing violations, tracked in #13464.
4. **The CLA workflows' outage (#13445) blocked every merge.** `CLA Assistant` and
   `cla-evidence` hit `startup_failure` on `pull_request_target` from about
   2026-12-03T07:54Z, and `cla-check` and `cla-evidence` are required. Recovery:
   `cla-evidence` ran green on `pull_request_target` again from 2026-12-03T10:00:36Z (on
   #13369's branch at 10:09:31Z). **Prevention:** none in this repo; it is a platform-side
   startup failure, tracked in #13445. When every PR is blocked on the same required check,
   check the same workflow's runs on other branches first, then wait on the tracker instead
   of retrying.
5. **(This session) the handoff brief assumed bot PR #13460 had merged.** It was open.
   Recovery: read its state before relying on it. **Prevention:**
   `hr-before-asserting-github-issue-status` names issues; for a PR, read
   `gh pr view <N> --json state,mergedAt` before treating a handoff's "merged" as fact.
6. **(This session) a write to the scratchpad failed because the directory did not exist yet.**
   Recovery: `mkdir -p`. **Prevention:** one-off. Create the scratchpad directory before the
   first redirect into it.
7. **(This session) `gh issue view --comments --json` failed.** The two flags are mutually
   exclusive. Recovery: `--json comments`. **Prevention:** one-off. Use `--json comments`
   alone.
8. **(This session) the failure-line extraction this learning prescribed was wrong in five
   drafts,** and one draft's "earlier run on #13460" was a log from #13369's own branch.
   Review caught each. Recovery: the script moved to #13483 as a tested script; this
   learning keeps the constraints. **Prevention:** do not carry executable code in a
   learning or skill reference past one review round; when a second round finds a bug in
   it, file it as a tested script and keep the constraints in prose. Fetch any log you cite
   by the run's own id, not from a file at hand.

## Tags

category: workflow-issues
module: inngest archive-stale-apps op (PR #13369); ship CI triage; markdown tables
