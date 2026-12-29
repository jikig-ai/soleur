---
title: An injected grep filter set the default for every file it did not match
date: 2026-11-30
category: logic-errors
module: grep-rewrite hook
tags: [grep, hooks, argv, mutation-testing, test-design, env]
issues: ["#13172", "#13186"]
---

# Learning: an injected grep filter set the default for every file it did not match

## Problem

`.claude/hooks/grep-rewrite.sh` put `--exclude=.env` before the caller's arguments. Every caller
`--include=GLOB` then did nothing, with no message. The hook's own comment said "last match wins",
which is true only for a file that some pattern matches.

## Solution

GNU grep decides a file that matches **no** pattern from the **first** `--include`/`--exclude`. First an
exclude: it is searched. First an include: it is not. The hook now scans the arguments, and when the first
filter the caller passes is an include it injects `--include=.env --exclude=.env`. The caller's arguments
are not edited, so `--` keeps its meaning.

## Key Insight

1. Injecting a filter in front of someone else's filters sets the default for everything neither of them
   names. Test an injected option with the caller's own option of the same family present, not alone.
2. A hand-written option scan is wrong in two directions, and each needs its own rows: an option whose
   separate value is not skipped (`--file`, `--label`, `--exclude-dir`, `--group-separator` were missed on
   the first version) and a flag that swallows the argument after it. A fuzz that does not draw the pair
   reports clean: the first fuzz run missed `--file`, which the review panel then found.
3. Listing only the options whose value can be **any string** is enough, and shorter, because grep rejects a
   filter-like value for the rest. That is a claim per version: GNU grep 2.5.4 accepts any `-X` value.

## Session Errors

1. **A wrong flag on a relaunch** (`gate-or-skip.sh --token-only`): refused with `bad-usage`. Recovery: ran it
   bare. **Prevention:** copy the first launch's command instead of rebuilding it from memory.
2. **The affected gate was killed twice on an overloaded box** (load 60 to 110) and ended
   `budget-deferred`. Recovery: CI is the authoritative gate. **Prevention:** none needed; rc 6 is defined for this.
3. **A killed suite left `scripts/.h1probe.*.sh` in the worktree.** Recovery: removed after reading it.
   **Prevention:** the fix #12340 prefers (its race) also covers this; read `git status --short` after any killed gate, before `git add`.
4. **The review floor failed after a fix round**: `completion-floor.sh` reads trailers from the last commit only,
   and the fix-round trailer commit follows the `Reviewed-Coverage` one. Recovery: the next commit carried an
   `Attestation:` line naming both. **Prevention:** tracked by #13202.
5. **Three mutants crashed and were scored as killed.** Their sandbox directory names held `=`, and the suite runs
   `env VAR=… "$HOOK"`, so `env` read the hook path as an assignment. Recovery: renamed and rerun; all red.
   **Prevention:** routed to `work-scratch-sandboxes.md`.
6. **Hook blocks**: a `ps | awk` pipeline that matches itself, and one call that mixed `cd $tmp` with
   `git commit`. Recovery: `list_runs`, and the commit in its own call. **Prevention:** already hook-enforced.
7. **`cd` into the main checkout** moved the shell out of the worktree. Recovery: absolute paths.
   **Prevention:** read files by absolute path instead of changing directory.
8. **Three new rows had wrong expectations on first run** (shell quoting, `-l` with `-c`, a pattern that
   matched). Recovery: fixed from the observed list after checking native grep. **Prevention:** run the row's argv
   against native grep before writing the expected list.

## Tags

category: logic-errors
module: grep-rewrite hook
