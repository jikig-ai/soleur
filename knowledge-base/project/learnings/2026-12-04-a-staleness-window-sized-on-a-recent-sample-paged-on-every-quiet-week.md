---
title: "A staleness window sized on a recent sample would have paged on every quiet week"
date: 2026-12-04
category: integration-issues
tags: [drift-check, staleness-threshold, github-actions, cla, startup_failure, runbook-injection, newest-run-masking]
module: infra/github
issue: 13457
pr: 13526
---

# Learning: a staleness window sized on a recent sample would have paged on every quiet week

## Problem

PR #13526 replaces an admin-scoped Actions-policy probe with a `GITHUB_TOKEN` check of CLA run outcomes
(`scripts/cla-startup-failure-check.sh`). Three design choices made during review each looked sound on the
evidence in hand and were wrong once the right population was measured:

1. **Staleness threshold.** The CTO ruling R2 cut `STALE_DAYS` from 7 to 2 because "the longest gap over 60
   days was 20.74h". The fix-round user-impact seat then counted completed `pull_request_target` runs across
   all of 2026 and found three zero-run gaps of 73h, 96h and 110h. In each one, only bot PRs created with
   `GITHUB_TOKEN` were opened, and those trigger no workflows, so nobody was blocked. At 2 days each gap
   would have filed `priority/p1-high` + `action-required` issues several times. Re-ruled R2': back to 7.
2. **Newest-run-only arm.** R8 caught a `skipped` CLA job by reading only the newest completed run. With
   150-250 `pull_request_target` runs a day, mostly bot and operator PRs, an `if:` that skips only fork PRs
   (the case where an unsigned contributor's PR merges, because a skipped required check counts as passing)
   would be masked by the next bot run within minutes. Re-ruled R8': add a 26h `status=skipped` window read.
   The historical count is 0, so it raises no false pages.
3. **Recovery runbook.** The first fix round told the operator, or an agent following the runbook, to list
   `headBranch`/`displayTitle` of refused runs and paste each into `gh pr list --head <branch>` /
   `--search "<title> in:title"`. Both fields are set by the PR's author. `git check-ref-format` accepts
   `a$(id)` as a branch name, and the same flow names an admin-capable token.

## Solution

- `STALE_DAYS=7`. The `.state` read (a disabled workflow gives drift at once) is the fast detector that made
  shortening the stale window look necessary.
- One more GET per watched workflow: `event=pull_request_target&status=skipped&created=>=<since>`. It shares
  the window read's bounds, created filter, event check and allowlist gate (`window_read <status>`).
- The runbook matches blocked PRs by commit SHA against `gh pr list --state open -L 1000 --json number,headRefOid`, and matches titles as
  jq data (`--slurpfile`, `IN(...)`). No fork-controlled string reaches a shell. Run live, it returned
  exactly the three blocked PRs (#13438, #13428, #12833).

## Key Insight

**A threshold that pages is sized on the longest quiet stretch over the whole history you can read, not on a
recent sample that happens to be busy.** Count the zero-activity gaps directly (`total_count` over date
ranges) before choosing the number, and check what activity in those gaps was: here it was workflow-less
bot PRs, which is "quiet", not "broken". A check that reads only the newest item in a high-traffic stream
sees the dominant actor, not the one at risk. And any runbook step that turns API fields into shell commands
must be checked for who controls those fields.

## Session Errors

1. **`gh issue create` was blocked twice by hooks** (the body file was written in the same command, then it was referenced through a `$VAR` path; the #13550 filing then also lacked `Mandated-By:`). Recovery: write the body file first, use a literal path, add the `Mandated-By:` line. **Prevention:** already hook-enforced. Write the body file in its own call before `gh issue create`.
2. **iac-plan-write-guard blocked the phrase "an operator runs"** in the plan. Recovery: reworded. **Prevention:** already hook-enforced.
3. **The first `git push` was rejected with no reason**; the retry succeeded. **Prevention:** one-off. Read the push log before retrying.
4. **One ruling row was mis-shaped** in decision-challenges.md. Recovery: fixed; technical-ruling-gate passed. **Prevention:** covered by the gate.
5. **actionlint and shellcheck timed out locally** (over 120s, and actionlint over 10 minutes in fix round 2 on a loaded machine). Recovery: shellcheck on the extracted `run:` bodies plus a YAML parse; CI runs actionlint. **Prevention:** covered by CI. On this workflow file, run shellcheck on the extracted step bodies rather than waiting on actionlint.
6. **A row-4 assertion matched gh's stderr text** once diag lines started printing it. Recovery: the assertion targets the JSON body token instead. **Prevention:** one-off. Assert a token that only the channel under test can carry.
7. **CI test-bun failed on an unbounded `gh pr list`** (`findUnlimitedProbes`). Recovery: `-L` on every list probe. **Prevention:** covered by components.test.ts; run it locally before pushing a doc that adds `gh ... list` commands.
8. **deploy-script-tests timed out in `luks-monitor-install.test.sh`**, a suite this PR does not touch. **Prevention:** pre-existing, tracked in #13349.
9. **The fix-round scan gate returned `refuse`**: a sentry-leg unscannable timeout plus SC2016 on intentional single-quoted literals. One disable comment then went in at the wrong indent. Recovery: `# shellcheck disable=SC2016` directly above each literal and the indent corrected; the gate re-ran `ok`. **Prevention:** covered by the scan gate. Shellcheck each touched file locally before the gate.
10. **The STALE_DAYS=2 ruling was sized on a 60-day sample** and reversed after measuring 73h/96h/110h gaps. Recovery: R2' set it back to 7. **Prevention:** before ruling on any page-raising time threshold, measure the longest zero-activity gap over the full readable history, and say in the ruling what the gaps contained (route: plan sharp-edges).
11. **Fix round 1 wrote a runbook that pastes fork-controlled branch names and titles into a shell** (security P2, agent-native P2). Recovery: match by SHA and titles as jq data, plus a warning sentence. **Prevention:** a runbook or Next Steps command built from API fields must name who controls each field; author-controlled fields are passed only as data. The security seat caught this, so the review route already covers it.
12. **The components test hit 5s timeouts** under machine load. Recovery: re-run with `--timeout 120000`, 1612/1612. **Prevention:** one-off load flake.
13. **The R8 newest-run-only design** missed selective skips hidden by bot traffic. Recovery: R8' window read. **Prevention:** for any "newest item" arm over a mixed-actor stream, ask whether the at-risk actor is the minority. If so, use a windowed status read.

## Related

- `knowledge-base/project/learnings/integration-issues/2026-12-03-github-pull-request-target-default-block-is-lifted-repo-wide-by-any-policy.md`
- ADR-032 addenda 2026-12-04 (review round and fix round); `infra/github/README.md#cla-startup-failure-recovery`
- Follow-ups: #13550 (failure/cancelled/action_required arms), #13538 (shared Sentry slug), #13480 (leave `pull_request_target`)
