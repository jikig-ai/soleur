---
title: I edited the script my live run was still reading, and the secret binder trusted the code it had just sourced
date: 2026-12-21
category: workflow-issues
module: scripts/jump-flip-preflight.sh
tags: [preflight, census, bash, credential-hygiene, review, live-run]
issues: [12867]
pr: 14495
---

# Learning: I edited the script my live run was still reading

## Problem

PR #14495 taught `scripts/jump-flip-preflight.sh` `it_connector_census()` a two-connector branch for the committed
holders {bastion, web-2}. Three things went wrong on the way to merge.

1. **The live run was invalidated by my own edits.** A read-only live preflight (`doppler run … --act jb2-merge`) ran
   in the background for a long time. Meanwhile I applied review fixes to the same file with a Python rewrite. Bash
   reads a script incrementally, so the running process read the new bytes at a shifted offset and died with
   `line 1690: syntax error near unexpected token ';'` (RC=2). Separately, `main` had moved, and the census line read
   `unverified … main's tip is not in the local clone`. Neither result says anything about the code under review.
2. **The secret binder trusted foreign code.** `_census_sent_id` turned allexport off, sourced the guard lib, re-checked
   only xtrace, then bound the Sentry token as a plain assignment. If the lib had turned on allexport (`set -a`) or
   marked the name with `export`, the "never exported" assignment would have been exported to every child process
   the reader started. Two review seats found this independently (security S1, code-quality CQ-1).
3. **The new branch's correctness rested on one untested wire.** The two-holder branch never sees the committed
   count. It is correct only because the caller dispatches it on `lock_n == 2`. The structural-enumeration seat named
   the one-line edit `lock_n` → `n` that would print `ok` for committed {web-2} with two live connectors. No row
   covered it.

## Solution

- Re-run the live preflight only after the fixes are committed, with `git fetch origin main` first, and edit nothing
  in `scripts/` while it runs.
- In the reader subshell: `case $- in *x*|*a*) exit 78 ;; esac` after `source`, then bind the token and
  `export -n SENTRY_ACTIONS_RO_TOKEN`. Give rc 78 its own `unverified` line so it is not reported as `cause=unknown`.
  Rows R6 (a lib running `set -a`) and R7 (a lib running `export SENTRY_ACTIONS_RO_TOKEN`, with a reader child that
  prints `LEAK` if it sees the name) were red on the previous head.
- Row R1 (committed {web-2}, two live connectors, readable bastion identity → the n=1 `bad`) kills the dispatch
  mutation. This was measured with a mini-suite against a scratch copy carrying the mutation.

## Key Insight

A script under a long-lived run is a file the run is still reading. Treat "edit the SUT" and "a live run of the SUT
is in flight" as mutually exclusive, the same way two writers on one git index are. A subshell that binds a secret
after `source`-ing code it does not own must re-check every shell option that changes what an assignment does
(`x` and `a`), and must clear the export attribute on the name itself: `set +a` before the `source` does not survive
the `source`.

## Session Errors

1. **A hand-written Sentry GET in the planning subagent printed connector ids** (already public in the 2026-12-17
   #12867 comment; the token was never printed). — Recovery: disclosed in the plan. — **Prevention:** probe through
   the repo's reader (`_bhrg_cg_sent_id`) instead of an ad-hoc curl.
2. **`gh issue create` was blocked twice by a hook** (tmp body path, missing label). — Recovery: fixed the path and
   label. — **Prevention:** write issue bodies to the scratchpad and pass `--label` on the first call.
3. **Ruling-gate shape fixes were applied by the parent** (a parenthetical before the colon, mechanical rows
   reclassed as taste, a literal pipe in a regex cell). — Recovery: fixed in the parent. — **Prevention:** run the
   ruling-gate lint on `decision-challenges.md` before handing back.
4. **Earlier live-dispatch friction:** record-arm was run from the wrong worktree; Better Stack needed Doppler;
   `timeout` killed the preflight; `bash -x` exited 78; the push hook blocked the run while commits were unpushed; rc3
   needed J-e based on J-d. — Recovery: each fixed in session. — **Prevention:** run the preflight in the background
   with no `-x`, after push and fetch, from the PR's own worktree.
5. **The live run was invalidated by editing the SUT mid-run** (RC=2, syntax error at line 1690). — Recovery:
   committed the fixes, then re-ran with no edits. — **Prevention:** never edit a script while a background run of
   it is in flight; commit first and run from the committed tree.
6. **`main`'s tip was not in the local clone** (`connector_census` unverified). — Recovery: `git fetch origin main`,
   then re-run. — **Prevention:** fetch immediately before every live preflight run.
7. **A plain `bash -n` reported a false syntax error**, because `shopt -s extglob` runs only at runtime. —
   Recovery: `bash -O extglob -n`. — **Prevention:** syntax-check extglob scripts with `-O extglob`.
8. **`test-all.sh --print-selection --affected` exceeded a 300 s timeout.** — Recovery: selected the side suites
   with `git grep -l` over the changed paths, all rc 0. — **Prevention:** when the preview is slow, grep the changed
   paths across `*.test.sh` and `plugins/soleur/test/*` and run those suites.
9. **`seat-liveness.sh sweep` reported `crash` for 13 completed seats** (no heartbeats were armed). — Recovery:
   `sweep --seat <s> --exited true --stop-class completed`, then `decide` read `reviewed_coverage=full`. —
   **Prevention:** sweep a seat that returned its `WROTE` line as completed (routed to review/references/risk-tier-and-fix-rounds.md).

## Tags

category: workflow-issues
module: scripts/jump-flip-preflight.sh
