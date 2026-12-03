---
title: A job that is red on main is not proof that its failing assertion is pre-existing
date: 2026-12-03
category: workflow-issues
module: inngest archive-stale-apps op (PR #13369); ship CI triage; markdown tables
tags: [ci-triage, pre-existing, red-on-main, readonly, sourced-script, markdown-table, cla-outage]
pr: 13369
issues: [12742, 13445, 13464]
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

PR #13369's pre-squash commit 074260dc83 (`review: close three branch-caused CI reds the
panel missed (P2)`) fixed all three, one line each. It is not on main; its fixes reached
main through the squash. On 074260dc83 the CI and Infra Validation runs were cancelled
as superseded; its `validate-vector-config` run (47074378222) passed, which verifies the
AC3 fix. G8 and grep-q-pipe were verified on later runs.

## Solution

- AC3: the emitter uses the literal tag, `logger -t inngest-archive-stale-apps ...`. A
  comment above it explains why the variable can't be used.
- G8: the runbook command names the deploy arm (`--event workflow_run`; a later commit on
  the branch added `--event workflow_dispatch`).
- grep-q-pipe: the parse in `_archive_call` reads a herestring
  (`line=$(grep -m1 -E "$re" <<<"$BODY" || true)`), not `printf ... | grep -m1`.

## Key Insight

"Red on main" is a verdict about a **job**. "Pre-existing" is a claim about an
**assertion**. They differ whenever main is already red in the same job for a different
reason. That happens often: on 2026-12-03, `deploy-script-tests` shards 2/4 and 3/4 were red
on every main run (#13329, #13335). A branch-caused failure inside such a job looks just
like the old one unless the failure lines are compared.

The comparison must be scoped to the one job (a run's `--log-failed` holds every failed
job) and needs the job, step, timestamp and per-run timing columns stripped, or every line
differs. The bare `##[error]Process completed with exit code 1.` line is in every red job
and proves nothing; other `##[error]` lines (inline workflow guards report only through
`::error::`) are kept. Suites here also print self-test control lines (`… EXPECTED …`,
`… discounted below`) in every run; they are not filtered, because a filter on words like
"expected" also deletes real assertions (`FAIL: expected exit 0, got …`), and in a job that
is red on main the control lines appear on both sides and cancel out. The extraction below was
run against the #13369 PR logs (it returns exactly the AC3, G8 and grep-q-pipe lines) and
against `deploy-script-tests` on main run 47117129763:

```bash
fl() {  # fl <run-id> "<check-name>" — this repo's runner/bun/vitest/::error:: shapes
  local log
  log=$(gh run view "$1" --log-failed) || { echo "fl: no logs for run $1" >&2; return 3; }
  printf '%s\n' "$log" | awk -F'\t' -v j="$2" '$1==j' | cut -f3- \
    | sed -E 's/^[^ ]*[0-9]Z //; s/ \([0-9]+ms\).*//; s/ \[[0-9.]+m?s\]$//; s/ [0-9.]+m?s$//' \
    | grep -E '^(SOLEUR\| )?[[:space:]]*(RED  |UNACCOUNTED  |\[FAIL\]|[A-Z-]*FAIL[: -]|not ok)|\(fail\)|❯.* [1-9][0-9]* failed|^##\[error\]' \
    | grep -v '^##\[error\]Process completed with exit code' | sort -u
}
d=$(mktemp -d)
fl <pr-run-id> "<check-name>" > "$d/pr.txt" && fl <main_run> "<check-name>" > "$d/main.txt" \
  && comm -23 "$d/pr.txt" "$d/main.txt" | head -n 200
```

`<main_run>` is the value of `main_run=` in the probe's `SOLEUR_RED_ON_MAIN` marker: the
main run where the job actually concluded. Main's push runs usually skip `test-scripts`
(push-dedupe elides it when the merge-group proof holds: skipped on 47117129757,
47108779244, 46997643497 and 46992760796, but run on 46973371300), and a skipped job has no
lines. A line only on the PR is branch-caused. Count-summary lines (`FAIL: 1 test(s)
failed`) differ whenever the count does, so read past them. If `fl` fails on either run, or
either side has no assertion line, the result is "unverified", never "pre-existing".

None of the three #13369 reds needed this comparison to be caught. All three checks were
green on main: `validate-vector-config` is path-filtered and green on main, and G8 and
grep-q-pipe are `test-scripts (12/12)` suites, whose leg was green on main push run
46973371300, the fifth run in the probe's window. The probe would have said `green-on-main`
for all three. The error was calling them pre-existing without looking at any baseline.

This session applied the comparison to bot PR #13460 at head 7a3ad8b8ea (Infra Validation
run 47117887383). Its four reds were the two `deploy-script-tests` shards tracked in #13329
and #13335 (2/4 and 3/4, same lines as main), their `deploy-script-tests-done` aggregator,
and the PR-only `plan` job tracked in #13461 (in the 5 recent PR runs that ran it, it failed
in 4; the fifth was cancelled). Shard 4/4 is red on main (GuardA `drifted: vector.toml` and
the two pin-match assertions) and passes at that head, which is the effect the pin bump
should have. An earlier run on the PR (08:22Z) still showed GuardA, so compare against the
PR's current head, not the first log at hand.

## Session Errors

1. **Three branch-caused CI reds were called pre-existing.** See Problem and Key Insight.
   **Prevention:** before calling any red pre-existing, compare the stripped failure lines
   against the probe's `main_run`. Routed as a Sharp Edge in
   `plugins/soleur/skills/ship/references/red-on-main-quarantine.md`.
2. **A verifier proposed renaming `ARCHIVE_TAG` to `LOG_TAG` to satisfy AC3.** The hook
   sources `inngest-registry-probe.sh`, which declares `readonly LOG_TAG="inngest-registry-probe"`.
   The rename would have aborted the hook at startup with `LOG_TAG: readonly variable`.
   Worse, if the assignment had been dropped instead, every marker row would have carried the
   probe's tag, not its own. Recovery: rejected. The literal tag was used, and a comment above
   `_marker()` records why. **Prevention:** before accepting a rename into a conventional
   name in a script that sources others, grep each sourced file for `readonly <NAME>`. A
   lint's preferred spelling can be taken by a sourced file.
3. **The first edit to a runbook table cell put raw `|` characters in a markdown table.**
   The cell was the jq filter in the `functions_changed` / `public_functions_changed` row of
   `inngest-server.md`. GFM splits a table row on an unescaped `|`, even inside a code span.
   Recovery: rewritten as `\|`. **Prevention:** escape every `|` inside a table cell as `\|`.
   No lint catches it here, because `.markdownlint.json` sets `"MD056": false`. Measured with
   the markdownlint library, MD056 flags a raw `|` in a code span and passes `\|`. Across the
   paths `.markdownlintignore` leaves in scope, MD056 reports 27 violations in 19 files.
   Enabling it is tracked in #13464.
4. **The CLA workflows' outage (#13445) blocked every merge.** `CLA Assistant` and
   `cla-evidence` hit `startup_failure` on `pull_request_target` from about
   2026-12-03T07:54Z, and `cla-check` and `cla-evidence` are required. Recovery:
   `cla-evidence` ran green on `pull_request_target` again from 2026-12-03T10:00:36Z (on
   #13369's branch at 10:09:31Z). **Prevention:** none in this
   repo; it is a platform-side startup failure, tracked in #13445. When every PR is blocked
   on the same required check, check the same workflow's runs on other branches first, then
   wait on the tracker instead of retrying.
5. **(This session) the handoff brief assumed bot PR #13460 had merged.** It was open and
   BLOCKED on pending required checks. **Prevention:** `hr-before-asserting-github-issue-status`
   names issues; for a PR, read `gh pr view <N> --json state,mergedAt` before treating a
   handoff's "merged" as fact.
6. **(This session) a write to the scratchpad failed because the directory did not exist yet.**
   **Prevention:** one-off. Create the scratchpad directory before the first redirect into it.
7. **(This session) `gh issue view --comments --json` failed.** The two flags are mutually
   exclusive. **Prevention:** one-off. Use `--json comments` alone.
8. **(This session) the first draft of this learning prescribed a failure-line grep that
   missed all three failures it was written about.** It matched only `SOLEUR|   FAIL`,
   `##[error]` and `not ok`, and the #13369 failures print `FAIL:` and `[FAIL]`; no suite
   here emits a TAP `not ok <n>` line. The second draft fixed that but read the whole run
   (mixing jobs), dropped every `##[error]` line, and kept bun/vitest timings; the third
   filtered self-test lines on "expected", which also deleted real assertions. Review caught
   each. **Prevention:** run any extraction a learning or skill prescribes against the real
   failing logs it claims to cover, one job at a time, before writing it down; keep the
   skill's rule format-free and the repo-specific command in the learning.

## Tags

category: workflow-issues
module: ship CI triage, inngest archive-stale-apps op
