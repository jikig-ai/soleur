---
title: My sleep stub was never executable and the suite stayed green
date: 2026-11-30
category: test-failures
tags: [bash, test-stub, path-lookup, call-log, mutation-testing, review]
module: tests/scripts
component: testing_framework
problem_type: test_failure
resolution_type: code_fix
severity: medium
synced_to: [work]
---

# Learning: my sleep stub was never executable and the suite stayed green

## Problem

PR #13168 (#13127) moved the bastion not-ready alert to a new `action-required` issue per run. Three review rounds then found defects in the test instruments, not in the library:

1. The fake `gh` sent a kill signal to its parent to prove that the filing is recorded before the edits. The repo's ancestor-signal scan refuses a signal to a parent, so a suite the diff never named went red.
2. A PATH stub for `sleep` was written but left out of the `chmod +x` line. Bash skips a non-executable file on PATH, so the real `sleep` ran. The row passed either way and the suite took 75 s instead of 19 s.
3. Predicates read the call log by verb (`^issue edit`, `^issue create`). A `gh issue close` after the edits, or a second create after a failed one, left every row green.

## Solution

1. The stub copies the output files when the first edit starts, and the row asserts on that copy. No signal.
2. `chmod +x` covers the stub, and the harness refuses to run unless `type -P sleep` resolves to it.
3. The filed-and-edited and failed-create predicates count every line of the call log (4 and 1), so an extra call on the shared filing path is red. `filed()` still counts only creates.

## Key Insight

A stub that is not reached and a stub that works can produce the same verdict. Each new stub needs one check that the code under test resolves it, and each call-log predicate should bound the whole log, not the verbs it expects.

## Session Errors

- **The sleep stub was not executable.** Recovery: one word on the `chmod` line. **Prevention:** assert `type -P <name>` equals the stub path before the first run (added to the suite and to the work skill's test-harness reference).
- **A parent signal in a fake CLI.** Recovery: snapshot the files instead. **Prevention:** existing guardrail (`scan-ancestor-signal-helpers.py`, run in CI); run it with `--baseline` after adding a signal to a test file.
- **Call-log predicates filtered by verb.** Recovery: count all lines. **Prevention:** same reference bullet.
- **New RED controls placed ahead of the control a suite mutant expects to fire first.** Recovery: moved beside their siblings. **Prevention:** add a control next to the others on the same surface.
- **A dated ADR sentence was re-worded in place, against ruling R4.** Recovery: restored. **Prevention:** the append-only rule already covers it.
- **The panel brief was missing when two seats started, because a hook blocked the call that wrote it.** Recovery: wrote it with the Write tool. **Prevention:** write the brief in its own call and check it exists before spawning seats.
- **A self-matching process search was blocked by a hook; two wrong script paths; one 590 s timeout under host load.** Recovery: `ps` with a bracketed pattern, `git ls-files`, a detached run with an rc file. **Prevention:** one-off.
- **Forwarded from planning: the gitleaks hook timed out on a combined add and commit, and one push was rejected with no reason.** Recovery: split calls, retry. **Prevention:** one-off.

## Tags

category: test-failures
module: tests/scripts
