---
title: "Compare each fix of a filter with every earlier version, on generated input"
date: 2026-12-29
category: security-issues
module: apps/web-platform/lib/safety/redaction-allowlist.ts
issue: 14892
tags: [redaction, terminal-codes, review-rounds, generated-input, regex]
---

# Learning: compare each fix of a filter with every earlier version, on generated input

## Problem

gh 2.108.0 changed when it prints terminal codes, and a token behind a colour code was not redacted in the live view of command output. The fix took
six review rounds. Each round closed the finding it was given and opened another: marks that could stand inside a secret, a cut code that took the
first letter of `PGPASSWORD=`, an empty coloured name that hid the whole output, a hidden name whose value on the next line was shown, half a code
at the end of the look-ahead, and a run of digits that cost 3.7 s of CPU.

## Solution

`redactOutputForDisplay` no longer tries to read every code. It reads a line in two ways, with the codes gone and with each code as a boundary, and
hides the line when they differ, when a code is unknown, or when a code may have taken the start of a secret. The line after a hidden one is hidden
too. The comment on the function names what stays open.

From the third round on, fixes were also compared with earlier versions on 150,000 to 250,000 generated inputs: a secret that one of them hid must
stay hidden, outside the named rest. Not every commit records which versions it was compared with. The last review compared the final version with
the original one.

## Key Insight

A finding is one input. A fix that is tested with that input says nothing about the inputs the old code handled by accident. For a filter
(redaction, sanitising, an allowlist) the earlier versions are a free oracle: generate input from the parts that matter (codes, names, values, line
ends, cuts) and fail when a newer version lets through what an older one stopped. Add time as a second check, with one very long input per loop.

The review rules already ask for this comparison (`risk-tier-and-fix-rounds.md`, from PR #14745). It was first done in round three; rounds one and two
had only the finding.

When a filter cannot decide, hiding the line is a smaller rule than one more pattern.

## Session Errors

1. **The first escalated review was not attested before the next fix was committed**, so its trailer could not name the head it read. Recovery:
   the pull request's evidence comment says so. **Prevention:** attest as soon as the last reviewer is back; the next fix commit comes after it.
2. **A reviewer's command hung for two hours and nobody noticed.** Its output file had not changed since. Recovery: stopped it and resumed it with
   its context; it was done in minutes. **Prevention:** run `seat-liveness.sh sweep`, which the review skill
   already asks for, and compare the output file's time with the clock.
3. **The local affected-tests gate did not finish** (`RC=6`, budget). It is not a pass. Recovery: the closest test files were run and CI decides.
   **Prevention:** none needed; the gate says so itself.
4. **A blocked commit did not stop the call beside it.** Recovery: the steps were run again, one at a time. **Prevention:** commit, scan and push
   never go into parallel calls.
