---
title: My reminder retired with its host issue, and my grader was never graded
date: 2026-12-05
category: workflow-issues
module: scripts/followthroughs
tags: [follow-through, mutation-testing, review, notify-only-probe, credential-expiry]
issues: ["#13505", "#13579", "#13199", "#13592", "#13593"]
---

# Learning: a notify-only reminder hosted on another issue, and a mutation grader nobody graded

## Problem

PR #13579 added `scripts/followthroughs/r2-soleur-token-expiry-13505.sh`, a notify-only probe that warns
daily from 2027-02-01 that `CF_API_TOKEN_R2_SOLEUR` expires on 2027-03-02. It always exits 5 and never 0
or 1, so it can never close or reopen its host issue, #13505.

The first version passed 19/19 tests and every lint. The 8-seat review still found 5 P2 defects in it:

1. **The reminder's lifetime was tied to the wrong event.** RETIREMENT said "when #13505 closes, remove
   the label and delete every site". #13505 closes on drift-coverage criteria, which have nothing to do
   with whether the token was re-minted. Closing it early would end the only expiry watcher. The
   sweeper's earliest= gate plus its 14-day closed lookback means that would happen with no signal.
2. **The directive took #13505's only follow-through slot.** The sweeper honours only the first
   directive on an issue.
3. **Nothing tested the `mutate()` grading line itself.** Loosening it to `[ -n "$got" ]` let three
   clauses be deleted while the suite stayed 19/19 green. The pinned-text check killed those mutants for
   the wrong reason, and the loose grader accepted any reason.

Fix round 1 then added a new P2 of its own. It named "revoked (#13199 P3)" as a retirement trigger, but
no source plans that revocation: #13199 P3 only withholds the token from jobs by default. The claim had
the shape "a fix reintroduces the class it fixes", in this case an unmeasured causal claim.

## Solution

- **Retirement:** retire only once another watcher warns at least 30 days ahead (#13505 criterion 2 /
  #13086), or the token is revoked (none is planned). If #13505 closes first, move the directive and the
  label to a dedicated tracker, in a PR that also changes "#13505" in the message, its pin and the
  header. #13505's body now carries the same note next to the directive, because the person closing an
  issue reads the issue, not the probe header.
- **Re-mint is two steps:** (1) a PR updating every `git grep 2027-03-02 -- scripts apps` copy, then
  (2) an edit of the directive's `earliest=` in the issue body. The comments stop after step 2, not after
  the PR.
- **Grader self-test:** in a subshell, run one mutant killed for the wrong reason and one survivor, and
  require each to print its exact `[FAIL] ...` line. Measured: this catches `[ -n "$got" ]`,
  `[ -z "$got" ] || ...` and a substring-glob grader.
- **Output-filter mutants:**
  - Split the filter into one clause per part, each with its own reason string.
  - Each mutant prints the *minimal* string its clause must catch (`+`, `::`, `<!--`, `@ `), so a
    narrowed regex fails.
  - The length mutant sits exactly on the 3500-byte boundary, and the clause counts bytes (`wc -c`), not
    characters.
- **Launcher parity:**
  - `grep -cxF` must match the sweeper's PATH line exactly once as code. A substring grep was satisfied
    by a `# was: ...` comment.
  - The suite also checks that the launcher still has its `export -- HOME` line.

## Key Insight

- **A reminder's lifetime is the lifetime of the thing it guards, not of the issue it lives on.** The
  runbook already says a check meant to outlive its tracker is not a follow-through probe
  (`followthrough-convention.md`, "a check meant to outlive its tracker"). Hosting such a check on a
  non-dedicated issue hides that mismatch. The retirement trigger must therefore name the replacement
  watcher, and the issue body must warn the closer.
- **The grader is a guard.** `ok()`/`bad()` self-tests and an exact assertion count do not prove that
  `mutate()` can report a failure. Grade the grader with a wrong-reason row and a survivor row.

## Session Errors

1. **Guard-vacuity suite run at a non-existent path** (`plugins/soleur/test/guard-vacuity-floor.test.sh`).
   Recovery: the real path is `scripts/guard-vacuity-floor.test.sh`.
   **Prevention:** `git ls-files '*<name>*'` before invoking a suite named from memory.
2. **`test-all.sh --print-selection` stalled under host contention** and was stopped.
   **Prevention:** run selection previews in the background with a bound, and never block on them.
3. **The local affected gate returned rc 6 (BUDGET_DEFERRED)**, queued behind a sibling worktree. A later
   run was stopped mid-run on the operator's question, and CI was made the gate.
   **Prevention:** recorded as rc 6, never as passed. When the host is contended, run the selected suites
   directly and state that CI is authoritative.
4. **`lint-followthrough-varq-ban.test.sh` and `lint-orphan-test-suites.test.sh` hit rc 124** under load
   (recorded duration about 90 s). Left to CI.
   **Prevention:** treat rc 124 under load as could-not-measure and say so; never count it as a pass.
5. **The review scan gate refused twice**: shellcheck's 30 s per-file cap timed out on the 8,326-line
   `scripts/test-all.sh` at load ~45. It passed after waiting 33 min for load below 14. Same class as
   #13222 (shellcheck-pathological monoliths).
   **Prevention:** check `uptime` before the scan gate. If load is above ~2× the core count, wait in the
   background for it to drop instead of retrying.
6. **`/usr/bin/time` was absent.** Recovery: wall time measured with `date +%s`.
   **Prevention:** one-off; use bash `SECONDS` or `date +%s`.
7. **`rm -rf $B` on a scratch dir was blocked by the protected-path hook.** The hook resolves the
   variable statically, and an empty value means "protected".
   Recovery: `scripts/soleur-sandbox.sh new|rm`.
   **Prevention:** use the sandbox helper for every throwaway tree. Already hook-enforced.
8. **`emit-review-trailer.sh --mode pipeline` was rejected.** Valid values are
   `full|degraded|inline-fallback|sequential-fallback`.
   **Prevention:** "pipeline mode" is the review skill's invocation mode, not a trailer mode. Pass
   `--mode full` when every seat ran.
9. **`gh issue create` was blocked**: missing `--milestone` and no filing exit.
   Recovery: `--milestone "Post-MVP / Later"` and `--label meta/machinery`.
   **Prevention:** already hook-enforced. For deferred machinery findings, include both flags from the
   start.
10. **The net-issue-flow gate blocked `gh pr ready`** (+2 filings, 0 closings, because the brief
    forbade closing #13505). Recovery: the documented `gate-override` with a one-line reason per filing.
    **Prevention:** when a PR's brief forbids closing anything, write the override paragraph into the PR
    body at the moment you file the deferred issues.
11. **The review-evidence comment was not posted on the first attempt.** The command that would have
    written its body file was blocked whole by the net-issue-flow hook, so the file never existed.
    **Prevention:** write files in their own tool call before any command a hook may block.
12. **`regenerate-shard-manifest.py --check` does not exist.** Recovery: ran `--incremental --write` and
    confirmed an empty `git diff`.
    **Prevention:** read `--help` before using a flag from memory.
13. **The first implementation shipped to review with 5 P2s, and fix round 1 added a P2** (an unsupported
    "revoked (#13199 P3)" claim). Recovery: fix round 2, then a verification seat.
    **Prevention:** for every causal claim a fix adds, name the source that proves it before committing.
    Covered by the review skill's "check every claim the diff's prose asserts" rule.
14. **One shell command switched the cwd to the bare repo root.** Recovery: switched back to the
    worktree.
    **Prevention:** absolute worktree paths in every `cd`. Covered by
    `hr-when-in-a-worktree-never-read-from-bare`.
15. **A `grep -c '^\- \[x\]'` printed "stray \ before -".** The count was still correct.
    **Prevention:** one-off; use `grep -c -- '^- \[x\]'`.

## Tags
category: workflow-issues
module: scripts/followthroughs
