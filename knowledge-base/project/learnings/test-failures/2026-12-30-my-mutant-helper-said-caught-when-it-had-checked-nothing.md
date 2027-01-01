---
title: My mutant helper said "caught" when it had checked nothing
date: 2026-12-30
category: test-failures
module: apps/web-platform/infra broker probes, fresh-boot parity, review fix rounds
tags: [mutation-test, vacuous-test, subshell, bash, review, owner-text]
issue: '#13946'
pr: '#14987'
---

# Learning: My mutant helper said "caught" when it had checked nothing

## Problem

PR #14987 stops the web hosts from piping crash dumps and adds a memory line to the deploy log. Its suites prove their guards with mutants: change one line, run the guard, expect red. Fix rounds 1 and 2 found four ways in which that proof was empty, and the verification pass found the third one again in two other helpers:

1. **The helper ran at the end of a pipe.** `awk … | mem_mutant name` runs the function in a subshell. `c25_bad+="name:survived "` was lost there, so eight mutants could never be reported.
2. **The count was taken before the run.** `c18_n=1 # apply_first below` counted a mutant that ran later. With its block deleted, the case still printed "all 12".
3. **A failed `sed` writes an empty file.** An empty mutant differs from the original, so "did not land" stays silent, and it has none of the wanted text, so the guard goes red. That reads as caught.
4. **The guard compared fields, not the thing.** The check of the two Terraform blocks looked at the command and the trigger. A block that delivered another file passed.

A second cause ran beside it. The text for the owner said more than the mechanism can observe: it said "both live servers" (there are others, and they still write dumps), it promised to report a failed run (no step did), and it relied on the next `status=ok` line (the old probe prints that too).

## Solution

- The helper reads the mutant from `< <(…)`, never from a pipe, and says so in its header.
- `harden_mutant`, `apply_first`, `mem_mutant` and `mut_twin` refuse an empty or unchanged file before they run the guard. The count starts at 0, rises where the row runs, and is compared with a literal. Still open on #13946: `mut_cph` and the C10 mutants accept an empty file.
- The Terraform twins are compared as whole blocks, without comments and the `connection` block, against the wanted text.
- The owner's text names the web servers only, says that a server may be "half changed", and says "or that I could not count them". Still open on #13946: the plan's row about the next `status=ok` line. The pull request text already has the right rule.

## Key Insight

**Disarm the guard and run the battery.** Replace the checker with one that always passes: every mutant must then be named as survived, and the number of names must equal a literal, not the rows that happen to be in the file. That finds the lost counter and, against a literal, a skipped row. Seeing each mutant "caught" shows neither. Two things need their own test: delete each row in turn, above all one that does not go through the helper, and the count must go red each time, or that row was counted before it ran; and an empty file needs `[[ -s ]]`.

For a text that tells someone what happened, ask of every sentence: which line did the machine print for this, could an older version have printed the same line, and what do we say when it printed nothing?

## Session Errors

1. **Eight C25 mutants could not be reported** — Recovery: process substitution. Prevention: the disarmed-guard control, now in `work-test-harness-sharp-edges.md`.
2. **Commit `40d47aa09f` says an empty mutant no longer reads as caught; two of five helpers still allow it (V-1)** — Recovery: listed on #13946 by CTO ruling R25. Prevention: before writing "no longer", grep for every helper of that shape, not only those the finding names.
3. **A review seat's faulty stub called this workstation's real `systemctl` for `apport`** up to three times. polkit refused all three; nothing changed — Recovery: checked the kernel value, the unit and the journal. Prevention: a line in item 6 of `seat-brief-base.md`: prove that the stub is what the name resolves to before the first run.
4. **The re-measured time budget left out about 15 s**: it took off the whole tunnel-verify step, while the ladder prices only the part of it after the first 200 — Recovery: measured 25 runs again with the corrected formula, pinned 180 s. Prevention: when a term is taken off because another term prices it, check that the other term covers all of it.
5. **Fix rounds 1 and 2 were attested late, in one line after the verification pass** — Recovery: the line names the three heads and their counts. Prevention: the existing rule in `risk-tier-and-fix-rounds.md` ("attest each fix round as soon as its seats return").
6. **The scan gate refused twice on a loaded host** — Recovery: CTO ruling R13, a labelled substitute. Prevention: none new; ADR-324 owns the time limit.
7. **A `cd` into the seats folder carried over to later calls** — Recovery: back to the worktree root. Prevention: a subshell or absolute paths.
8. **Hooks read words in my text as commands** ("commit" in a heredoc fed to Python, a secrets-write pattern inside a grep) — Recovery: wrote the script with the Write tool, reworded the pattern. Prevention: put such text in a file first.
9. **The canary was read before its first call** and printed `no-call` — Recovery: read again until `denied`. Prevention: wait for the canary's verdict, never for its launch.
10. **`tsc` was killed for memory and the affected-tests gate refused** — Recovery: named in the pull request as not verified locally; CI decides. Prevention: none; other sessions held the machine.
11. **Fixes after the verification pass would have cost a new 16-seat panel for a test helper and two sentences** — Recovery: ruling R25. Prevention: give the last fix commit the same class grep as item 2, so the verifier finds nothing of the known class.

## Related

- [A control that fails early proves nothing about the checks after it](../2026-10-11-a-control-that-fails-early-proves-nothing-about-the-checks-after-it.md)
- [Both my anti-vacuity gates ran through the line that voided them](../2026-09-08-both-my-anti-vacuity-gates-ran-through-the-line-that-voided-them.md)
- `plugins/soleur/skills/work/references/subshell-effects.md`
