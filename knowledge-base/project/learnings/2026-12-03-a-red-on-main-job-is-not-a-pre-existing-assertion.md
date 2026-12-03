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
main through the squash. The CI run on 074260dc83 itself was superseded before it
completed, so the fixes were verified at the code level and on later runs.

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

The comparison needs the failure lines with the job, step, timestamp and per-run timing
columns stripped, or every line differs. The bare `##[error]Process completed with exit
code 1.` line is in every red job and proves nothing. This extraction was checked against
the #13369 PR logs (it returns the AC3, G8 and grep-q-pipe lines) and against main run
47117129763:

```bash
fl() { gh run view "$1" --log-failed | cut -f3- \
  | sed -E 's/^[^ ]*[0-9]Z //; s/ \([0-9]+ms\).*//' \
  | grep -E '^(SOLEUR\| )?[[:space:]]*(RED  |\[FAIL\]|[A-Z-]*FAIL[: -]|not ok)|\(fail\)|❯.* [1-9][0-9]* failed' \
  | sort -u; }
fl <pr-run-id> > pr.txt; fl <main_run-id> > main.txt
comm -23 pr.txt main.txt | head -n 200
```

Use the `main_run=<id>` the red-on-main probe printed: it is the main run where the job
actually concluded. Main's latest push run often skips the job (push-dedupe skips
`test-scripts` when the merge queue already passed the SHA), and a skipped job has no
lines. A line only on the PR is branch-caused. Count-summary lines (`FAIL: 1 test(s)
failed`) differ whenever the count does, so read past them. No assertion line on either
side is no evidence, not "pre-existing".

None of the three #13369 reds needed this comparison to be caught. `validate-vector-config`
is path-filtered and green on main, so the probe would have said `green-on-main`. G8 and
grep-q-pipe are `test-scripts` suites that main's push runs skip; their latest baseline was
the green merge-queue run 47103714956. The error was calling them pre-existing without
looking at any baseline.

This session applied the comparison to bot PR #13460. Its four reds were the two
`deploy-script-tests` shards tracked in #13329 and #13335, their `deploy-script-tests-done`
aggregator, and the PR-only `plan` job tracked in #13461 (it failed on 4 of the 5 recent PR
runs checked; the fifth was cancelled). Shard 4/4 was red on main (GuardA `drifted:
vector.toml`) and passes on the PR, which is the effect the pin bump should have.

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
   `cla-evidence` ran green again at 2026-12-03T13:55:42Z. **Prevention:** none in this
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
   `##[error]` and `not ok`, and the #13369 failures print `FAIL:` and `[FAIL]`; nothing in
   the repo prints `not ok`. Review caught it. **Prevention:** run any extraction a learning
   or skill prescribes against the real failing logs it claims to cover before writing it
   down.

## Tags

category: workflow-issues
module: ship CI triage, inngest archive-stale-apps op
