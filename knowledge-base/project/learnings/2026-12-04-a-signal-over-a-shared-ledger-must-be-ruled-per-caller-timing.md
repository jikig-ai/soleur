---
title: A signal over a shared ledger must be ruled per caller timing, and a combined fetch makes FETCH_HEAD the first ref
date: 2026-12-04
category: workflow-patterns
module: session-retrospective-compound, ship merge-queue-dequeue
tags: [triage, run-health, live-run, merge-tree, fetch-head, skill-prose-dry-run, review]
issue: 13494
pr: 13545
---

# Learning: rule a new signal against every caller's moment, and fetch one ref per FETCH_HEAD

## Problem

PR #13545 added `run_health_unsealed` to `triage-session.sh`: fire when the run-health ledger is present and not sealed. The plan's CTO ruling handled the stop hook, which runs on every turn end against an in-flight ledger, by adding `--live-run`. It told the retrospective skill "never pass `--live-run` here", reasoning about abandoned ledgers.

Two review seats (agent-native, structural enumeration) independently found a third caller timing nobody had ruled on. `ship` step 3.95 runs the retrospective *before cleanup*, and under `one-shot` that is step 7, while one-shot seals its ledger only on its return path. The signal therefore fired `WARRANTS_DEEP_ANALYSIS: true` on every one-shot run that reached ship, which buys a paid deep forensic pass per run on a false premise. The branch's own ledger showed it live (`sealed=false, phases=0d,1-2,3,4`).

Separately, a review fix to the dequeue recipe wrote `git fetch -q origin main "pull/$N/head" && git merge-tree --write-tree origin/main FETCH_HEAD`. A fetch of two refs writes both into `FETCH_HEAD`, and `FETCH_HEAD` resolves to the **first** line: main. The check compared main with itself and could never report a conflict. Eleven review seats had already passed; the QA skill-prose dry run (an agent executing the text) caught it by observing that both refs resolved to `8301f2a5`.

## Solution

- `ship` 3.95 passes `--live-run`; the retrospective forwards it only when its caller passed it (`${LIVE_RUN:+--live-run}` in the command block); a hand-run retro never does. Pinned by test row W1.
- `--live-run` is pinned to suppress exactly one signal (row L3 compares the two signal sets), so the flag cannot silently widen.
- The dequeue recipe fetches the PR head on its own: `git fetch -q origin main && git fetch -q origin "pull/$N/head" && git merge-tree --write-tree --name-only origin/main FETCH_HEAD; echo rc=$?`, with each rc's action stated.

## Key Insight

A signal computed over an artifact with a lifecycle (unsealed → sealed) is only correct per *caller moment*. Ruling it means listing every caller **and where in the artifact's lifecycle each one runs**, not only which caller motivated it. The grep that finds callers (`git grep triage-session.sh`) does not find the indirect one: ship invokes the *skill* that invokes the script.

`FETCH_HEAD` after a multi-ref fetch is the first ref fetched. Any recipe that reads `FETCH_HEAD` must fetch exactly the ref it then reads.

Reading prose does not test it. The skill-prose dry run is the only gate that executes the commands a skill tells an agent to run, and it found six unfollowable sentences after a full panel.

## Session Errors

1. **Plan-time ruling missed an indirect caller's timing (ship 3.95 → retro → triage).** Recovery: CTO review ruling D1, fix A. **Prevention:** plan-sharp-edges bullet (routed this session): when a change adds a signal or gate over an artifact with a lifecycle, list every caller, including callers of the skill that calls the script, and the lifecycle state at each.
2. **A review fix introduced a vacuous merge-tree check (two-ref fetch, FETCH_HEAD = main).** Recovery: QA dry run, commit a1102a21d8. **Prevention:** keep the QA skill-prose dry run mandatory after review fixes that touch runnable prose; this learning documents the FETCH_HEAD rule.
3. **Shared `.git/config` carries `core.hooksPath=/dev/null`, so no lefthook hook ran in this worktree (ratchet lane, gitleaks, markdown-lint).** Recovery: ran each linter and the lane by hand. **Prevention:** evidence and a session-start check proposal added to #12908.
4. **Hand-run ratchet lane went RED 2 on environmental members (`$HOME` is a git repo, scratch root under `$HOME/.cache`).** Recovery: both suites green off-HOME (71/71, 114/114); re-ran the lane with `SOLEUR_SCRATCH_ROOT=/var/tmp/...`. **Prevention:** tracked in #10233 (comment with evidence).
5. **Affected gate returned rc 6 (budget-deferred behind a sibling worktree).** Recovery: recorded as not-a-pass; CI is the gate. **Prevention:** existing queue design; no new rule.
6. **A review seat left a 216 KB probe file (`scripts/.h1probe.*.sh`) in the live worktree.** Recovery: deleted before staging, verified untracked. **Prevention:** the seat brief already forbids live-tree writes; stage by explicit path, never `-A` (existing rule).
7. **Forwarded: `plan-sharp-edges.md` too large to Read.** Recovery: delegated to an agent. **Prevention:** read by offset/limit; one-off.
8. **Forwarded: the brief named `triage-session.test.sh`, which does not exist.** Recovery: CTO ruling to extend `proposal-queue.test.sh`. **Prevention:** verify named test paths at plan time (existing plan check).
9. **Forwarded: deepen agent scratch repos could not be deleted (hook block).** Recovery: left in the session scratchpad. **Prevention:** one-off.
10. **Forwarded: decision-challenges.md rows had the wrong shape (technical-ruling-gate exit 1, then 0).** Recovery: parent fixed the rows. **Prevention:** the gate caught it; no new rule.
11. **Ran `lint-skill-body-budget.py` without `--base` and `git stash list` (hook-blocked).** Recovery: re-ran with `--base origin/main`; used `git show`. **Prevention:** one-off; the hook enforces the stash rule.
12. **Python edit scripts failed asserts (literal U+2028 in a fixture, a duplicated template line, an f-string `${...}` collision).** Recovery: re-anchored the edits. **Prevention:** one-off; the assert-count-1 pattern did its job.
13. **Eight automatic context compactions.** Recovery: continued from summaries, re-reading named files. **Prevention:** the resume prompt recommends a fresh session.
14. **One early commit carried a leaked test identity (`t <t@t>`), so the required `cla-check` went red.** Recovery: `git filter-branch --env-filter` re-authored it (tree byte-identical), then a lease-guarded force-push. **Prevention:** the `cla-signed-author-gate.sh` hook already refuses this, but no hook ran (finding 3, `core.hooksPath=/dev/null`, #12908); a test fixture's `git config user.*` must never reach the live repo (`gitFixtureEnv`, plugins/soleur/AGENTS.md).
15. **The ratchet lane's `test-affected-kb-consumers` hit its 902 s timeout at load average 44; its later rows failed only because the timed-out member's scratch was removed.** Recovery: re-ran the suite alone at load 8, 32/32. **Prevention:** none new; contention is the known lock-queue class (#10233 family). Read the first failed row's rc (143) before reading later rows.
16. **Review fixes landed after a verification pass twice, each forcing an escalated class panel (8 extra seats).** Recovery: ran both panels; the second found only P3s. **Prevention:** when a verifier reports only P3s against prose the round just wrote, batch every P3 into one commit before the verification pass, not after it.
17. **A shell command included `git stash list` and was hook-blocked.** Recovery: dropped it. **Prevention:** one-off; the hook enforces the rule.
