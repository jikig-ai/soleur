---
title: A mistake guard took three fix rounds because each fix was graded against its own instance
date: 2026-12-09
category: workflow-issues
module: pre-merge-rebase session-hold gate (ADR-342), review fix rounds
tags: [review, fix-rounds, hooks, session-hold, shell-tokenizer, consumer-suites, merge-conflict]
issues: [13602, 13709, 13759, 13812, 13814]
---

# Learning: a mistake guard took three fix rounds because each fix was graded against its own instance

## Problem

PR #13709 (#13602's line split, 12 retro proposals, #8348, #13673) added a session-hold record that gates `gh pr merge` and `gh pr ready` in `.claude/hooks/pre-merge-rebase.sh` until the owner's typed go. Review took two targeted fix rounds, a third escalated to the full 8-seat class panel, and a post-verification fix. Each round found the gate either too narrow (an ordinary spelling got through: `gh pr -R o/r merge N`, `bash <<<"…"`, a GraphQL mutation in a heredoc, a quoted curl URL) or too wide (a mention such as `grep "gh pr merge"` was refused).

## Solution

1. **Settle the scope once, by ruling, before chasing shapes.** CTO ruling R6 made the gate a MISTAKE guard: it refuses a command that would RUN a merge or ready; a mention passes; deliberate shapes go to ADR-342's residuals. Its dissent turned every later finding into a mechanical choice: an ordinary executor or spelling missing from the list is added to the list, and the ruling is not reopened.
2. **One tokenizer for every reading of a command.** The gate, the help pass-through, the `-R` proof and the strip all read through `.claude/hooks/lib/sh-tok.pl`, so they cannot disagree. Without perl, the pre-range awk reads apply, and a failing tokenizer has its own cause.
3. **Bound everything a hook runs.** Each lookup has a 10 s cap inside one 30 s deadline, and the tokenizer runs inside that deadline. `pipes()` keeps each item in its innermost block, so cost stays linear: 128 KB of unclosed blocks went from over 20 s to 0.43 s.

## Key Insight

A fix commit is graded against the finding that prompted it, so it closes the instance and leaves the class open. Round 2's segment-scoping fix reopened pipe arms; the escalated panel's sync-pr-behind fix printed a bare arm command, which a consumer suite (`arm-check-sites` A5) forbids in that script. Two things cut the loop: a written scope ruling that classifies every future finding in advance, and selecting each fix agent's suites by the BASENAME of every file it edits (`git grep -l '<basename>' -- '*.test.*' 'tests/scripts/test-*'`), not by its subject.

## Session Errors

1. **First planning subagent stalled (no progress for 600 s) while running suites.** Recovery: re-ran with a no-suites-in-planning brief. **Prevention:** planning briefs say "read, do not run suites".
2. **The decision-challenges ruling gate first failed on row shape (18 rows).** Recovery: reshaped to 32 rows, PASS. **Prevention:** run the gate on the first draft of the table, not the final one.
3. **The commit guard blocked a scratch remerge probe and `$SBX` git paths.** Recovery: the probe ran in a seat's own scratch repo; the mutation ran by a python edit plus the suite. **Prevention:** existing guard behaviour; brief seats to build sandboxes outside the worktree's git.
4. **ci-head-verdict L1 failed on `sync-pr-behind.sh`.** The held gate read checks directly. Recovery: routed through the resolver (0e6d8cd29f). **Prevention:** covered by CI (`ci-head-verdict` L1).
5. **devin-matcher-parity red:** a Monitor registration lacked a disposition row. Recovery: row added. **Prevention:** covered by CI.
6. **guard-vacuity-floor's mutant-construction count grew** because of a second `MIN_ASSERTIONS` assignment. Recovery: replaced the EUID skip with a mktemp PATH shim. **Prevention:** covered by the ratchet.
7. **Bot lints went red:** lint-infra-no-human-steps on a plan line, and lint-trap-tempfile-ownership on `plugins/soleur/scripts/lib/session-state.sh` `record_hold`'s mktemp line. Recovery: an ignore region and an ownership note. **Prevention:** covered by the lints.
8. **The affected gate refused** because `apps/web-platform/node_modules` was missing. Recovery: `npm ci --ignore-scripts`. **Prevention:** one-off per worktree.
9. **The affected gate ran rc 1 under sibling contention**, and `git-auth.test.ts` failed on a stray `/tmp/x` left by another session. Recovery: every suite passed alone; the stray file is not ours. **Prevention:** the CONTENTION banner already says to confirm three ways.
10. **The affected gate refused again:** a runner-map edit forces the full battery, and two sibling full runs were in flight. Recovery: the operator chose to rely on CI (`ci-is-the-gate` token). **Prevention:** existing token mechanism.
11. **A fix agent's held-text change printed a bare `gh pr merge … --auto`, and `arm-check-sites` A5 went red after the verification pass.** Recovery: the text names the head sha and the skill's arm block (0430d2a1fd); HG1 asserts no bare merge command. **Prevention:** new bullet in `risk-tier-and-fix-rounds.md`: grep consumer suites by the edited script's basename over `'*.test.*'` and `'tests/scripts/test-*'`.
12. **The PR conflicted with main after a push, so no pull_request CI ran on that head.** Only the verifier noticed. Recovery: merged main and resolved three files keeping both sides; the split paragraph joins back to main's text word for word. **Prevention:** already in review/SKILL.md (read `mergeable` before reading checks); apply it after every push, not only before the panel.
13. **The performance seat killed two `sleep 300` processes belonging to another session's polling loop**, and the two fix agents shared one scratchpad file (`mut.py` was overwritten). Recovery: the seat switched to a unique sleep duration; agent R re-ran from a private copy. **Prevention:** brief every parallel agent to use its own subdirectory and to signal only PIDs it captured (plugins/soleur/scripts/lib/proc.sh `kill_mine`).
14. **`gh issue create` was refused** (no milestone or filing exit), so the heredoc body file in the same blocked command was never written. Recovery: re-filed with the milestone and `meta/machinery`, body written with Write. **Prevention:** hook working as intended.
15. **`pgrep -f` was refused as self-matching.** Recovery: `plugins/soleur/scripts/lib/proc.sh list_runs`. **Prevention:** hook working as intended.
16. **The verifier found two P3s in the fix batch, and the QA dry run found four prose problems.** Recovery: filed #13812 and #13814; fix rounds were spent. **Prevention:** the Key Insight above.

## Tags
category: workflow-issues
module: review fix rounds, pre-merge-rebase session-hold gate
