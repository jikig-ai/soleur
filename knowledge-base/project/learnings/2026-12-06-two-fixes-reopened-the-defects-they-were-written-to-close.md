---
title: "Two fixes reopened the defects they were written to close"
date: 2026-12-06
category: workflow-issues
tags: [review, fix-round, archive-kb, arm-check, git-grep, color, evidence-route, selector]
module: archive-kb
issue: 13543
pr: 13578
---

# Learning: two fixes reopened the defects they were written to close

## Problem

PR #13578 added an evidence route for ship's archive commit: when the arm check refuses because the
latest Review-Evidence head is no longer the PR head, `archive-kb/SKILL.md` reads an evidence line,
runs `archive-commit-check.sh` over the one commit after it, and posts a rebuilt evidence line for the
archive commit. Two fix commits in the review rounds each reintroduced the class they closed:

1. **Selector narrower than the gate (P2, fix round 1).** CTO R6 told the route to read evidence "only
   from OWNER/MEMBER comments". The selector filtered by author FIRST and then took `last`. The arm check
   takes `last` over every author. So a member's older passing line, followed by a newer failing re-review
   whose author reads as COLLABORATOR, bot, or CONTRIBUTOR (a private org member under `GITHUB_TOKEN`,
   #6617), made the route revive the old pass and post a fresh passing line, which the arm check then
   armed on. The re-read before posting used the same filter, so it could not see the newer comment
   either. Two seats (security, code-quality) found it with a jq repro.
2. **Parsed porcelain output without `--no-color` (P1, fix round 2).** The census in gate 6 was ~15x
   slower once it used bounded `-E` patterns, so round 1 added a `git grep -l -z -F` pass to pick
   candidate files and stripped the `<C>:` prefix from each name. Under `color.ui=always`, git colours
   `-l` names even into a pipe (`\e[35m<sha>:path\e[m`), so the strip missed, the `:(top,literal)`
   pathspecs named nothing, the `-E` pass searched no files (rc 1), and a referenced move passed. The
   old single `git grep -q` printed nothing, so colour could not reach it. The suite stayed green because
   `git_fixture_env` sweeps every `GIT_*` variable; the seat proved it by injecting `GIT_CONFIG_*`.

## Solution

1. Select the SAME record the gate reads, then filter it (CTO R7): `[…review-evidence…]|last|if
   OWNER/MEMBER then first line else ""`. A non-member's newer comment now blanks `L` and the checker
   refuses `bad-evidence`. Rows R2b (refuses, nothing posted) and R2c (MEMBER carried).
2. `git grep -l -z --full-name --no-color -F …`, and refuse (`git-error`) any name not shaped
   `<C>:?*`, so an unforeseen output change fails closed rather than empty. Row A16i sets
   `color.ui=always` in the fixture repo's OWN config, which the env sweep cannot remove. Reverting
   `--no-color` alone reds A16i through the shape check (rc 2); reverting both reds it as a pass (rc 0).

## Key Insight

- A carrier that re-posts what a gate reads must pick the gate's record and then narrow; "filter, then
  take the latest" is a different record whenever the newest item fails the filter. The re-read
  must use the same selection, or it is blind to exactly the case it exists for.
- Any script that PARSES git's human-facing output (`grep -l`, `--name-only` from porcelain commands)
  needs `--no-color` (or `-c color.ui=never`) plus a shape check on each parsed line. A hermetic
  fixture env hides the defect; the row must put the config where the sweep cannot reach (repo config).
- A pre-existing red on the head is a finding too: `quality-guards` failed on e6545ca494 (MD046) and
  nobody read it until the round-2 monitor did, because only the verification pass reads checks.

## Session Errors

1. **`gh issue create` refused by hook three times** (variable body path; missing consequence line;
   missing `--milestone` + filing exit). Recovery: re-filed with the required flags (#13583, #13605).
   **Prevention:** hook-enforced already; read a sibling issue's milestone and labels before filing.
2. **Deepen splice failed (scratchpad dir absent).** Recovery: re-run. **Prevention:** one-off.
3. **decision-challenges rows 10-12 failed the ruling gate.** Recovery: CTO ratified as G6.
   **Prevention:** gate-enforced (technical-ruling-gate).
4. **Edited test files while their own suites ran (ci-head-verdict; poll fixtures).** Recovery: stopped
   and re-ran. **Prevention:** existing rule in review/references/risk-tier-and-fix-rounds.md ("Never
   edit a script while a suite is still executing it"); finish edits before launching a suite, or run
   the suite from a scratch copy, as the mutant runs here did.
5. **A stale sync-pr-behind run was stopped and re-run.** **Prevention:** same as 4.
6. **ship/SKILL.md 11 bytes over the AC10 cap.** Recovery: trimmed. **Prevention:** lint-enforced
   (`lint-skill-body-budget.py`).
7. **Stop hook rejected a turn ending on a future action.** **Prevention:** hook-enforced; end a waiting
   turn with "Paused:" or "Blocked:".
8. **`lint-skill-body-budget.py` run without `--base` (rc 2).** **Prevention:** one-off; it needs
   `--base origin/main` (or the merge-base).
9. **Verb-census pin assumed merge-pr had 3 real `gh pr view` reads; one was a comment.** Recovery: one
   CI-local FAIL, pinned per fence (ship 3, merge-pr 2). **Prevention:** one-off; count after the strip.
10. **Local gates timed out (rc 124) at load ~70 from unrelated sessions.** Recovery: re-ran when load
    fell; reported rc 124 as unmeasured, never as pass. **Prevention:** environment; record rc 124 as
    unmeasured.
11. **`test-all.sh --affected` REFUSED (runner-changed full fallback plus a live sibling run).**
    Recovery: the substitute set (every suite covering the diff plus the repo-wide gates).
    **Prevention:** known for PRs that edit `scripts/lib/test-affected-paths.sh`; say so in the PR body.
12. **Backgrounded CI poll blocked by hook.** Recovery: Monitor. **Prevention:** hook-enforced.
13. **CI quality-guards red (MD046) sat unread on e6545ca494.** Recovery: fenced the Usage examples
    (a5cd197845). **Prevention:** routed bullet in risk-tier-and-fix-rounds.md: read `gh pr checks` on
    the head before spawning a fix round's seats.
14. **Two fix commits reintroduced their own class (selector, colour).** Recovery: CTO R7; `--no-color`
    plus shape check. **Prevention:** this learning; the verification and round-2 seats caught both.

## Tags
category: workflow-issues
module: archive-kb
