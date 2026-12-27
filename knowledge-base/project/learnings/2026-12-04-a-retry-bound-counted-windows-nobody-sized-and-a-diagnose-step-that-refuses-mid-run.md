---
title: A re-arm bound counted windows of unknown length, and "diagnose on early red" pointed at a step that cannot run until the run ends
date: 2026-12-04
category: workflow-issues
module: plugins/soleur/skills/ship/SKILL.md (Phase 7), plugins/soleur/skills/merge-pr/SKILL.md §5.2, plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh
tags: [ship-phase-7, monitor, merge-queue, sanitizer, anti-vacuity, mutation-testing, prose-claims]
issues: [13441, 13543, 13552, 13490, 13202]
---

# Learning: a re-arm bound counted windows of unknown length, and "diagnose on early red" pointed at a step that cannot run until the run ends

## Problem

PR #13543 applied four retrospective proposals from #13441. The largest one adds a non-exiting `[ship.phase7.shard_red]` line to the Phase 7 poll and prose for re-arming a Monitor watch that expires. The 8-seat review found four P2s. None was a code defect. Each was a sentence or a test that looked complete and was not:

1. **"Re-arm … at most 3 windows."** 3 × 30 min = `MAX_POLL_MIN=90` only if every window lasts 30 minutes. Phase 7 never says `timeout_ms`, and the Monitor default is 5 minutes. An agent that armed with the default would report a timeout after about 15 minutes, on a PR whose CI takes 32.
2. **"On shard_red, run fix steps 1-2."** shard_red fires early, while the workflow run is still in progress. Fix step 2 does not work then:
   - `gh run view <run> --log-failed` refuses on an in-progress run, measured on gh 2.106.0 ("run … is still in progress; logs will be available when it is complete").
   - `select(.conclusion == "failure")` skips a run whose conclusion is still empty.
3. **`MIN_VERDICTS=2966` left below the new total (3051).** With `s_both` reduced to a no-op, the suite reported 2975/0 and exited 0.
4. **Hostile fixture names were all lowercase, with no shell metacharacters.** Three kinds of change to the allowlist passed the full suite: dropping `A-Z`, keeping `$;|&<>*?`, and keeping `\`/`$`. Truncating before sanitizing also passed.

There was also a false reason. The disarm rule cited #13490 as "gates refuse a disarm on a **dirty** tree". #13484 had already let a disarm through the dirty-tree check, and the two #13490 gates whose verdict can change at CI-fix time (auto-close-scan and CLA) refuse because an **unpushed fix commit** exists. The same false word went into a comment on the issue.

## Solution

- Bound the re-arm by elapsed time: "arm with `timeout_ms: 1800000`; re-arm until 90 min after the first arm, then it is the timeout exit". This holds whatever each window's real length turns out to be.
- On shard_red, run fix step 1 (`gh pr checks` works mid-run) once per poll. Run step 2 only after the run ends. Edit nothing, and treat logs as data.
- Raise the floor to the measured green total (3063) in the same commit that adds the rows.
- Add to S2: one name made of shell metacharacters, one uppercase name, and a 150-character name that starts with control bytes. Add a `dup`/`dup<SOH>` pair whose cleaned forms collide, so the 14-line count pins the dedup key to the cleaned name.
- Scope the step-4 disarm to 4a ("Before 4a edits any file"). Path 4b edits nothing, and an unconditional disarm left it unarmed with no re-arm step.

## Key Insight

A bound stated as a COUNT of some unit is only as good as the unit's size. When nothing in the instruction sets that size, state the bound in the quantity you actually mean (elapsed time).

Likewise, an instruction that fires EARLY must be checked against the state the system is in at that moment. "Diagnose" pointed at a recipe written for a finished run.

Both were found by asking "what does the agent's tool do at this moment?" Reading the prose did not find them.

For sanitizer tests, the fixture must include at least one character from every class the allowlist KEEPS, and at least one from every class it STRIPS. Otherwise drift in either direction passes. A fixture that only exercises "bad characters are removed" never checks that good ones survive.

## Session Errors

1. **`sleep 60` blocked by hook (forwarded).** Recovery: waited on notifications. **Prevention:** already hook-enforced; use Monitor/notifications.
2. **Fixture baseline run moved to background (forwarded).** Recovery: read its rc file. **Prevention:** one-off; run long suites detached with an rc file.
3. **Two plan AC greps wrong (case, escaping); a python edit script syntax error (forwarded).** Recovery: corrected and re-ran from a file. **Prevention:** run every AC command once before ticking it (qa Notes already require this).
4. **Ship body 78 B over budget after GREEN.** Recovery: shortened the new prose and two unpinned passages. **Prevention:** covered by `lint-skill-body-budget.py`; run it in the same call as each ship edit (tasks.md header already says so).
5. **`gh issue create` blocked: variable body path, then missing consequence label.** Recovery: absolute `--body-file`, its own Bash call, `--label meta/machinery`. **Prevention:** hook-enforced as designed.
6. **`git commit` blocked when given a variable repo path or run inside `bash -c`.** Recovery: literal `cd <worktree> && git commit`. **Prevention:** hook-enforced as designed.
7. **Process-match by full command line blocked by hook** (also fires on that text inside a heredoc body, which blocked the first write of this file). Recovery: read rc files instead; wrote this file with the Write tool. **Prevention:** hook-enforced; never write the blocked flag spelling into a shell command, even as data.
8. **Push rejected after rebase.** Recovery: confirmed the remote-only commits were rebased copies, then pushed with `--force-with-lease=<branch>:<old sha>`. **Prevention:** one-off.
9. **`test-all.sh --print-selection` killed with rc 137 (host load about 95).** Recovery: ran the three covering lints directly; the affected gate re-runs at ship. **Prevention:** run the affected gate when the host is quieter; never read a 137 as a verdict.
10. **AC9 grep printed 0 because the Bash tool decodes `\u`-style escapes.** Recovery: re-ran from a heredoc script and got 1. **Prevention:** put any pattern that contains backslash escapes in a file.
11. **Three wrong prose claims:** the 3-window count, steps 1-2 mid-run, and the "dirty tree" reason in the doc and in the #13490 comment. Recovery: rewrote all three (above) and PATCHed the issue comment. **Prevention:** for every bound, name its unit's size. For every "on event X, run step N", check that step N's commands work in X's state. For every cited issue, quote its body, not its title. (The first two are routed to a plan-sharp-edges bullet; the third is recorded here only.)
12. **`MIN_VERDICTS` left at 2966 after adding 85 verdicts.** Recovery: ratcheted to 3063. **Prevention:** the work skill already says to raise a floor in the same edit that adds the rows. This session added the rows in the RED commit, before the GREEN total existed, so add a GREEN-commit task: "ratchet the floor to the measured green total".
13. **Hostile names covered only one direction of allowlist drift.** Recovery: added uppercase, metacharacter and collision names. **Prevention:** routed to work-test-harness-sharp-edges.md (keep-class and strip-class fixtures).
14. **A fix-round edit reintroduced the timing bug it was fixing.** "Re-run the disarm check before each later push" lands after the fix commit exists, which is exactly the state #13490's gates refuse. Recovery: changed it to "before editing for each later fix". **Prevention:** grade a fix commit against the same defect class as the finding it closes (review/SKILL.md already says this; it held only because the fix round ran).
15. **completion-floor `--phase review` reported `missing=attestation-trailers` at the fix-round trailer commit.** Recovery: the `Reviewed-Coverage: full 8/8` trailer is one commit back; disclosed on #13202, and no trailer was hand-written. **Prevention:** tracked in #13202 (fourth occurrence).

## Tags
category: workflow-issues
module: ship Phase 7 poll
