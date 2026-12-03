---
title: A job that is red on main is not proof that its failing assertion is pre-existing
date: 2026-12-03
category: workflow-issues
module: inngest archive-stale-apps op (PR #13369); ship CI triage; markdown tables
tags: [ci-triage, pre-existing, red-on-main, readonly, sourced-script, markdown-table, cla-outage]
issues: [12742, 13369, 13445, 13460]
---

# Learning: a job that is red on main is not proof that its failing assertion is pre-existing

## Problem

PR #13369 added `op=archive-stale-apps` (a reviewer-gated hook that archives the two dead
Inngest app rows). It merged as `bb03ea88ad`. It was deployed and verified, and the hook
reached web-1 and web-2 (`apply-deploy-pipeline-fix` run 47117129840, 25/25). Late in
review, three CI reds were reported as pre-existing. This branch had caused all three:

1. `validate-vector-config` failed AC3 (vector-pii-scrub). AC3 builds the expected
   SYSLOG_IDENTIFIER set from `logger -t <literal>` or a `LOG_TAG=` assignment. The new
   marker emitter called `logger -t "$ARCHIVE_TAG"`, which matches neither form, so the new
   `inngest-archive-stale-apps` entry in `vector.toml` had no emitter.
2. `workflow-run-deploy-invariants` G8 failed. The new runbook text in `inngest-server.md`
   listed the web-release runs without naming the deploy arm (`--event workflow_run`).
3. `grep-q-pipe-guard` failed on `scripts/cutover-inngest.sh`. The new fixed-token parse
   piped into `grep -m1`. Under `pipefail`, a match can read as a miss.

Commit 074260dc83 ("close three branch-caused CI reds the panel missed") fixed all three,
one line each. Before that commit, the PR had nearly carried three of its own defects past
review under a "pre-existing" label.

## Solution

- AC3: the emitter uses the literal tag, `logger -t inngest-archive-stale-apps ...`. A
  comment above it explains why the variable can't be used.
- G8: the runbook command now names both deploy arms (`--event workflow_run` and
  `--event workflow_dispatch`).
- grep-q-pipe: the parse reads a herestring (`grep -q '^{' <<<"$own"`), not a pipe.

## Key Insight

"Red on main" is a verdict about a **job**. "Pre-existing" is a claim about an
**assertion**. They differ whenever main is already red in the same job for a different
reason. That happens often: on 2026-12-03, `deploy-script-tests` shards 2/4 and 3/4 were red
on every main run (#13329, #13335). A branch-caused failure inside such a job looks just
like the old one unless the failure lines are compared.

The check costs one command per job. Collect the failure lines from the PR run and from
main's latest run of the same job (`gh run view <id> --log-failed | grep -E 'SOLEUR\|   FAIL|##\[error\]|not ok'`),
and diff them. A line that appears only on the PR is branch-caused. A check main doesn't
run at all (AC3, G8 and grep-q-pipe are path-filtered and only fired on this diff) has no
main baseline, so call it branch-caused until shown otherwise. This session applied the
check to bot PR #13460: its four reds were three tracked main reds (#13329, #13335) and the
PR-only `plan` job, which is tracked in #13461 and fails on every PR. Shard 4/4 was red on
main (GuardA `drifted: vector.toml`) and passes on the PR, which is the effect the pin bump
should have.

## Session Errors

1. **Three CI reds called pre-existing when this branch caused them** (validate-vector-config
   AC3 on `logger -t "$ARCHIVE_TAG"`, the G8 runbook arm, grep-q-pipe-guard on
   `scripts/cutover-inngest.sh`). Recovery: commit 074260dc83 fixed each one in a line.
   **Prevention:** before calling any red pre-existing, diff the failure lines against main's
   latest run of the same job. A path-filtered check with no main run is branch-caused by
   default. Routed as a Sharp Edge in `plugins/soleur/skills/ship/references/red-on-main-quarantine.md`.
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
   the markdownlint library, MD056 flags a raw `|` in a code span and passes `\|`. The corpus
   has 28 violations in 20 files (an upper bound). Enabling MD056 is tracked in #13464.
4. **The `pull_request_target` / CLA outage (#13445) blocked every merge.** All three
   `pull_request_target` workflows hit `startup_failure` from about 2026-12-03T07:54Z, and
   `cla-check` and `cla-evidence` are required. Recovery: `cla-evidence` ran green on
   `pull_request_target` again at 2026-12-03T13:55:42Z. **Prevention:** none in this repo.
   It is a platform-side startup failure, tracked in #13445. When every PR is blocked on the
   same required check, check the same workflow's runs on other branches first, then wait on
   the tracker instead of retrying.
5. **(This session) the handoff brief assumed bot PR #13460 (inngest-bootstrap v1.1.76) had
   merged.** It was open, with auto-merge armed, and BLOCKED on pending required checks.
   Recovery: checked with `gh pr view 13460` before relying on the GuardA clearance.
   **Prevention:** already covered by `hr-before-asserting-github-issue-status`. Read the PR
   state before treating a handoff's "merged" as fact.
6. **(This session) a write to the scratchpad failed because the directory did not exist yet.**
   Recovery: `mkdir -p` first. **Prevention:** one-off. Create the scratchpad directory
   before the first redirect into it.
7. **(This session) `gh issue view --comments --json` failed.** The two flags are mutually
   exclusive. Recovery: not needed for the result. **Prevention:** one-off. Use
   `--json comments` alone.

## Tags

category: workflow-issues
module: ship CI triage, inngest archive-stale-apps op
