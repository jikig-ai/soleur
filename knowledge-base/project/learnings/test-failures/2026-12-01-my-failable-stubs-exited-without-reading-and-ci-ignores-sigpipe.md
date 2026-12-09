---
title: "My failable stubs exited without reading their input, and CI ignores SIGPIPE"
date: 2026-12-01
category: test-failures
module: scripts/followthroughs
tags: [followthrough, notify-only, test-harness, sigpipe, mutation-testing, stubs]
issues: ["#9172", "#13308"]
---

# Learning: my failable stubs exited without reading their input, and CI ignores SIGPIPE

## Problem

PR #13308 made the #9172 follow-through probe notify-only:
- It exits 5 when a trigger fires, 2 when neither fires, 3 when it cannot establish a result, and 78
  under xtrace.
- It never exits 0, because the sweeper closes the tracker on exit 0.

Its suite needed three review rounds. Two of them came from the same root:

1. **Each fix judged part of the evidence.** The first fix checked the exit code but not the stdout
   line, checked a prefix but not the cause, and counted `trap` only when it started a line. Eleven
   probe mutations and three verdict clauses had no row that failed.
2. **The second fix added a CI flake.** I added pass-through stubs for `ls`, `sort`, `sed` and `comm`
   that can be told to fail. They exited 2 *without reading their stdin*. When SIGPIPE is ignored
   (GitHub Actions job steps run that way), the writer upstream gets EPIPE and prints
   `couldn't flush stdout: Broken pipe` on stderr. That tripped the empty-stderr clause in 9 of 30 runs.
   With default signal handling it never showed up: 0 of 15.

## Solution

- A failing stub drains its piped stdin (`[ -p /dev/stdin ] && cat >/dev/null`) and any `/dev/fd/*`
  operands, then prints a realistic error on stderr.
- The suite runs every probe with SIGPIPE ignored: `(trap '' PIPE; exec env -i ... "$p")`. A negative
  control reads `SigIgn` from `/proc/self/status` and refuses to continue if the setting did not reach
  the child.
- The probe discards stderr for each stage and checks each stage under pipefail with its own
  `cannot "<cause>"`. A tool failure is CANNOT ESTABLISH with exactly one stdout line, and the tracker
  comment carries nothing else.
- The judge checks the **full** stdout line and the line count. Case S pins the shebang and the five
  opening code lines verbatim, counts every `trap` word, and rejects exec/kill. The per-case
  judge checks that `gh` is called exactly once.
- 68 rows. Every reviewer survivor was shown red on a sandbox copy against a green control.

## Key Insight

**A stub that exits early is a reader that exits early.** It must drain its input exactly as a real
early-exiting reader must, or the environment's SIGPIPE disposition decides the verdict. Run the
suite under the runner's disposition (ignored), not the developer shell's (default).

Second: when a mutant goes red only because *another* row's sed stopped matching ("did not land"),
nothing catches it. Add a case that observes the behaviour directly (here T9e, which fails only the
count's `grep -c .`).

## Session Errors

1. **The brief's premise was stale:** it said "update the matching test row", but no suite existed
   for this probe.
   - Recovery: the CTO ruled a new fail-first suite.
   - **Prevention:** in planning, `ls` the probe's `.test.sh` before accepting "update the test row".
2. **`review-scan-gate.sh` read `files=0`** because the path list went to stdin.
   - Recovery: passed the paths as arguments.
   - **Prevention:** the gate takes paths as argv. Treat `files=0` on a non-empty range as a misuse,
     never as clean.
3. **I looked for `technical-ruling-gate.sh` in the wrong skill directory.**
   - Recovery: it is in `skills/ship/scripts/`.
   - **Prevention:** `git ls-files '*technical-ruling-gate.sh'` before invoking it.
4. **Earlier-phase misfires:**
   - a decision filed under the wrong class;
   - a stray note file;
   - SC2015/SC2016 in the suite;
   - the affected-tests gate returned rc 6 and was deferred to CI;
   - a leaked `h1probe` file, reported on #12340.
   - Recovery: each was fixed or reported where it happened.
   - **Prevention:** shellcheck the new suite before the first commit; write scratch files only
     under the scratchpad.
5. **The review fixes brought back the class they were fixing** (partial-evidence verdicts), and the
   second fix added the SIGPIPE flake.
   - Recovery: fix round 1 plus a verification pass.
   - **Prevention:** the review skill's "a fix commit is the least-audited surface" rule. For harness
     stubs, the drain-before-fail rule in `followthrough-convention.md`.
6. **My mutation control edited `set -uo pipefail`**, a line that also appears in the pinned PROLOGUE
   heredoc. The control went red and voided that batch.
   - Recovery: re-ran the batch with a control that appends a comment line at the end of the file.
   - **Prevention:** a control appends a comment line and never seds existing text.
7. **A hook blocked `rm -rf "$SP"`:** it resolves the path statically and saw it as empty.
   - Recovery: used a fresh `mktemp -d` directory instead.
   - **Prevention:** allocate a new directory per batch rather than clearing one.
8. **The count-stage mutation was caught only by a row that failed to apply its sed edit.**
   - Recovery: added case T9e and row M25.
   - **Prevention:** count a mutant as killed only when a *case* fails on it.
9. **The foreground lint batch passed 600 s** and was moved to the background.
   - Recovery: waited for the completion notification.
   - **Prevention:** start multi-suite lint batches with `run_in_background` from the outset.

### Post-review errors (after the panel, before merge)

10. **The local battery was refused, and only CI ran the guard that caught the defect.**
    `grep-q-pipe-guard.test.sh` is not among the suites the scoped lints select, so the shim
    pairs the suite built in a loop were first flagged in CI.
    - **Prevention:** when the local battery is refused, run the guard suites that match the
      diff's shape by name (here `grep-q-pipe-guard.test.sh` for any new pipe or shim), not only
      the suites the scoped lints select.
11. **The text "stub <verb>" in the guard file added false triples.** The guard file's own words
    matched the shape being counted.
    - **Prevention:** keep the guard file's comments free of the literal shape it counts.
12. **Apostrophes break `PRODUCER_JOIN` rows.**
    - **Prevention:** keep `PRODUCER_JOIN` row text free of `'`.
13. **`ci_cycles` was counted twice.** The poll's auto-sync push already increments it.
    - **Prevention:** never increment `ci_cycles` by hand after a push the poll's auto-sync made.
14. **A guard blocks `gh pr merge` with a piped suffix.**
    - **Prevention:** run `gh pr merge` without a pipe and read its exit code directly.

## Tags
category: test-failures
module: scripts/followthroughs
