---
title: An agent-run procedure that keeps its counts in the conversation forgets them at compaction
module: ship ready path
date: 2026-12-18
problem_type: workflow_issue
component: tooling
root_cause: logic_error
resolution_type: workflow_improvement
category: workflow-issues
tags:
  - ready-path
  - agent-native
  - compaction
  - a8-census
  - epic-11556
issue: "#14319"
---

# An agent-run procedure that keeps its counts in the conversation forgets them at compaction

## Symptoms

The review of PR #14357 found three gaps in `plugins/soleur/skills/ship/references/ready-run-wait.md`. In each one, the ready path's terminal state could only be read from conversation memory:

- **Wait cap (AN-1).** "Cap the retried run at four Monitor waits" had no file behind it. After a compaction, `lane still running` could not be placed against the cap: the agent either waited without bound or drafted too early.
- **Ladder state (AN-2).** "Never run the lane again for this head" was prose only. Any relaunch on the same head deleted `$D/bounds`, the only record that the ladder was spent. Resuming from step 1, a `gh` refusal or a `no verdict line` each restarted the up-to-5.5 h ladder.
- **Fix-round loop (AN-7).** The first fix made the launcher refuse `ladder-spent`. That refusal was never written to `$D/state`, so step 3 reprinted the old verdict with no stop line. The bullets for `no verdict line` and ABORT said "run the steps again", so the agent looped.

The same review found two A8 census escapes in `scripts/lib/gha_if_split.py` `classify()`:

- `always() && ${{ !cancelled() }}` was graded compliant. GitHub reads a value that mixes `${{ }}` with literal text as a string, which is always true.
- `== 'Pull_Request'` was graded out of scope. GitHub compares strings case-insensitively.

It also found that the EXEMPT rationale called two advisory jobs "required aggregators". That framing was carried over from the `ci.yml:test` row.

## Root cause

The procedure's state lived in the conversation, not in the files the agent reads. A rule like "four waits", "one retry" or "never again for this head" is only enforceable if a file under `$D` records it. A step that runs after a compaction then has to read that file back.

## Solution (PR #14357, commits 8735a6f8eb, 29d59937da, 3af25c5f4d)

- The launcher writes `date +%s > "$D/at"`. Step 3's running line now prints `waited=<s>s cap=<3600|7200>s: <next step>`, so the line names the next step and there is no count to keep. A negative elapsed time or a missing `at` means draft.
- The ladder is kept per head. The launcher refuses `refused:ladder-spent` when `$D/state` says `launched head=<this head>` and `$D/bounds` carries a mode (`*:*`). The load-wait block records a timeout as `load-timeout:<budget>`.
- Step 3's `spent()` prints `READY_LANE retry spent: leave the PR a draft` after every non-ok answer on a spent ladder, so no bullet sends the agent back around.
- `classify()` treats any value that holds `${{` but is not exactly one wrapper as a string: in scope, never compliant. `_excludes_pr` lowercases the event name.
- Pinned by fence rows L6, L7, LS1–LS4 and W1–W3, with mutants GU24–GU31, plus census unit rows B-A8-H11 and B-A8-H12.

## Key insight

For any procedure an agent runs across tool calls, ask one question of every cap, counter and "never again" clause: which file holds this, and which step reads it back? Monitor waits cross turn boundaries and compactions. A cap held only in the conversation does nothing after the first compaction. A refusal that the next step cannot see from the state files turns into a loop.

## Session Errors

1. **Context7 monthly quota ran out (planning).** Recovery: read the GitHub Actions docs with web-fetch. **Prevention:** none needed (external quota).
2. **A CTO T12 precondition rested on a false fact.** It assumed `cla-evidence.yml` does not use `pull_request_target`, but it does. Recovery: corrected in `decision-challenges.md`. **Prevention:** the existing inherited-framing gate, which says to run the falsifying grep before a ruling cites a workflow's triggers.
3. **One technical ruling recorded as pending-assumed.** Recovery: it carried no assertion changes. **Prevention:** none needed.
4. **Two planning-subagent compactions, and six in the main session.** Recovery: work continued from on-disk artifacts. **Prevention:** start each later epic item in a fresh session (carried in the resume prompt).
5. **`decompose-check-latency-14041.sh` failed twice before it succeeded** (a timeout, then a transient API error). Recovery: re-ran it. **Prevention:** none needed (transient).
6. **An index edge forced runner-changed.** Recovery: restored the index. **Prevention:** tracked in #14372.
7. **The `gh issue create` hook refused to run without `--milestone`.** Recovery: added the milestone. **Prevention:** already hook-enforced.
8. **The probe pattern `^detect` missed the step named `Detect`.** Recovery: used `^Detect`. **Prevention:** match step names case-exactly from the workflow, or use `grep -i`.
9. **The affected gate returned RC=1 `failed-before-budget` under load 31–47.** The only red was a scratch-residue leaf timeout, and that leaf passed alone (232/232). Recovery: re-ran the leaf alone. **Prevention:** tracked by epic #11556 (#14159 and lane bounds).
10. **A `cd` into the plugin references dir left the worktree.** Recovery: `cd` back. **Prevention:** use absolute paths (an existing harness rule).
11. **`| head -1` made the scan gate's EXIT read 141 (SIGPIPE).** Recovery: redirected to a file and re-ran (rc=0). **Prevention:** never pipe a command whose exit code is the result (an existing work-skill rule).
12. **New fence row L6 failed with `R: unbound variable`** because it lacked `mk_row`. Recovery: added `mk_row l6`. **Prevention:** none needed (caught by the single-row run).
13. **A Bash call that combined `git push` with `gh pr comment` was blocked as a whole by the unpushed-commits hook**, so the evidence file in that call was never written. Recovery: scan and push in one call, then write the file and post the comment in the next. **Prevention:** run the push in its own call, before any `gh pr` action.
14. **The ready path kept its wait caps and ladder state in conversation memory** (AN-1, AN-2, AN-7). Recovery: recorded them under `$D`, as described in this learning. **Prevention:** a plan sharp-edge bullet, routed in this PR.
15. **The EXEMPT rationale called two advisory jobs "required aggregators"** (GH-1, framing inherited from a sibling row). Recovery: rewrote both reasons and the ADR-216 citation. **Prevention:** the existing inherited-framing gate in compound Phase 0.5.
16. **Six auto-compactions in one session.** Recovery: carried a fresh-session recommendation into the resume prompt. **Prevention:** one epic item per session.

## Related

- `knowledge-base/project/learnings/workflow-issues/2026-12-17-a-ratchet-lane-member-bounded-below-its-measured-runtime-is-never-measured.md`
- #14376 (the deferred P3s from this review)
