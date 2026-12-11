---
title: The parser I wrote to catch install drift had its own drift
date: 2026-12-06
category: test-failures
module: main-health-monitor (PAR) parity guard
issues: [12990, 10390]
pr: 13619
tags: [parity-guard, classifier, verbatim-comparison, mutation-testing, rename-guard, credentials-required-baseline]
---

# Learning: the parser I wrote to catch install drift had its own drift

## Problem

The health monitor's `test-bun` leg had been red since 2026-12-02 (#12990). ci.yml's `test-bun` installed
`plugins/soleur/lib/kb-semantic`, and the monitor's copy of that leg did not. The fix was one install step.
The guard meant to stop it recurring, `(PAR)` in `plugins/soleur/test/main-health-monitor-workflow.test.sh`, was
a hand-written classifier. It turned each install into a `working-directory` "site" and marked any shape it
could not parse as `UNPARSEABLE:<step name>`, intended to fail closed.

Six of twelve review seats found false greens in it independently:
- **Name collision.** The UNPARSEABLE marker was keyed on the step NAME, so a monitor step with the same name
  cancelled it, whatever that step actually ran.
- **Only the first line was read.** A second `npm ci` in the same `run:` went unseen, and so did `npm ci --prefix X`
  and `npm --prefix X ci`.
- **Undetected spellings.** `npm clean-install`, `npm install`, a local composite action, and
  `if: false` / `continue-on-error` on the monitor's copy all passed.

## Solution

The CTO agent ruled (Q1) to drop the classifier for a **verbatim comparison**. Every install step in a paired
ci.yml job must appear in the same-named monitor job with the same `(normpath(effective working-directory),
run text)`, or the same `(uses, with)` for a local action. With nothing to parse, the parser-gap class disappears:
`cd X && npm ci`, `--prefix`, flag drift and continuation lines all change the text. Detection may over-match,
because over-detection only ever reds.

**The fix round found more.** The rewrite still had gates no row exercised:
- job-level `if:`
- detection of an install on a line other than the first (row M5b went red because the run TEXT changed, not
  because line 2 was detected)
- read-only legs: the permissions row only counted `issues: write`

A test-design seat found these by **driving code mutants** of the new functions. Each was then pinned by a named
row, and ten mutants were re-driven in memory (each killed by its own row) before the floor moved (189 → 203).

## Key Insight

1. **The best fix for a classifier with gaps is often to stop classifying.** If the property is "B carries what
   A carries", compare A's units to B's verbatim and let over-detection fail red. Each parser rule added to close
   a gap is another place a gap can live.
2. **A mutation row that reds for an incidental reason proves nothing about the gate in its name.** Check that
   each row reds for the reason it names. Do that by mutating the CODE (a gate removed, a loop truncated), not
   only the fixture.
3. **A dry run of the real workflow on the branch finds what the static guard cannot.** Monitor dry run
   47674232826 showed the kb-semantic fix working, and that the leg's only remaining red was a corpus baseline
   (`credentials_required` 108 → 109) that this PR's own plan had moved.

## Session Errors

1. **Forwarded from planning.** `sleep` blocked by the harness; the F6 spec path archived; drift delegation
   expired; `gh run delete-logs` absent; collision pre-check exit 10 from sibling runs.
   **Prevention:** none needed; each was handled in the plan (archived path cited, API DELETE used).
2. **The full local gate was refused (rc=4, two sibling full-gate runs).** It measured nothing.
   **Prevention:** never read a refused gate as a pass. On a contended host, run the narrow block in memory and
   let CI give the verdict.
3. **`pgrep -f` / `pkill -f` were blocked as self-matching (twice).** **Prevention:** already hook-enforced. Use
   `proc.sh list_runs`/`kill_mine`, or TaskStop for harness tasks.
4. **Gitleaks timed out on combined add+commit, and the follow-through script lacked its exec bit.**
   **Prevention:** existing practice. Run `git add` and `git commit` as separate calls; commit follow-through
   scripts as 100755.
5. **Harness bugs in my first mutation code** (`ok()` given two arguments; `_m1` TypeError).
   **Prevention:** run the extracted block in memory once before committing it.
6. **The first (PAR) classifier had false greens** (name collision, first line only, missing spellings).
   **Prevention:** for "B mirrors A" guards, compare units verbatim instead of classifying them (this learning).
7. **The rewrite still had unexercised gates and a crash path.** No row covered job-level gating, line-2
   detection or read-only legs, and `_kb()` raised outside the guarded path.
   **Prevention:** drive code mutants of each new gate, and route every fixture lookup through the
   exception-catching mutation path.
8. **Merging `origin/main` into the PR branch tripped `rename-guard`.** The guard reads a merge commit's
   first-parent diff, so main's own renames read as this PR's. The rule "rebase, never merge" was already in a
   learning, but the review skill's merge-main bullet still said "merge".
   **Prevention:** routed. The review reference now says to sync by rebase plus `--force-with-lease`.
9. **The `credentials_required` baseline went red in test-bun.** PR CI had shown `test-bun` red before the dry
   run, and I read it as the known kb-semantic red without opening the log.
   **Prevention:** the plan skill's sharp edges already prescribe the bump. Open a red leg's log before assuming
   it is the known failure.
10. **`bun test` timed out under machine load (rc=124).** **Prevention:** same as item 2.
11. **A `grep -c` with an empty `$F` read stdin and hung to the 120s timeout.** **Prevention:** quote file
    variables and use `${F:?}` in ad-hoc commands.
12. **`emit-review-trailer --since <panel SHA>` was rejected after the rebase.**
    **Prevention:** after a rebase, map the panel snapshot to its rebased equivalent (same subject). Show with
    `git diff <old> <new> -- <the PR's files>` that the PR's own files are unchanged, then pass the new SHA.
13. **Local suites kept running on a contended machine until the owner asked me to stop.**
    **Prevention:** when the gate reports contention, rely on CI and do only in-memory checks of the changed block.

## Tags

category: test-failures
module: main-health-monitor-workflow.test.sh (PAR)
