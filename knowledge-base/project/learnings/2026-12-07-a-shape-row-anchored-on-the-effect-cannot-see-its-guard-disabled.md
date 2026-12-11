---
title: A shape row anchored on the effect cannot see its guard disabled
date: 2026-12-07
category: test-failures
module: apps/web-platform (approval vend surfaces, mig 198, approval-guard1 mutation battery)
tags: [mutation-testing, shape-test, census, test-pins, credential-broker]
issue: 11637
---

# Learning: a shape row anchored on the effect cannot see its guard disabled

## Problem

PR-3a (#11637) adds a second AP431 deny check inside `create_vend_approval_request`, after its
INSERT (CTO F55). The 198 shape test that pinned it matched only the effect:
`USING ERRCODE = 'AP431', HINT = to_char(...)`. Mutant G198-ST3 rewrote the guard to
`IF false THEN` and left the RAISE byte-identical, so the shape row stayed green. The mutant died
only because the whole-body pin (`198: the replaced bodies are 180's plus exactly the reviewed
edits`) changed. The battery judge classes that as MISATTRIBUTED, and the run fell to
killed=415 against a floor of 416.

The same review round moved three other counters through set changes:

- A new shared module (`vend-rpc.ts`) had to join the vend-audit file census.
- Two refusal reasons and one code were removed, so the closed `it.each` sets shrank and the
  battery's per-file control floor (42) became stale (the measured count is 40).
- The render-sink string-literal census counted a TypeScript type-position literal
  (`Extract<WSMessage, { type: "approval_request" }>`). I had set its pin to 1 without a run
  that measured it; the real count is 2.

## Solution

- Anchor the shape assertion on the guard and its effect together:
  `IF v_denied_at IS NOT NULL THEN RAISE EXCEPTION '...' USING ERRCODE = 'AP431', HINT = to_char(...)`,
  matched over the `flat()`-normalised body, with a count of 2 (before and after the INSERT).
  Commit `dde731f2ec`. The approval-guard1 battery is now green on CI run 47858827674.
- Add the census entry and the floor change in the same edit as the set change. Take count pins
  from a CI run that measured them, never from reading the code.

## Key Insight

A guard has two parts: the condition and the effect. A shape row that pins only the effect
passes when the condition is made unreachable. That mutant then dies only by accident, through a
broader pin that cannot say why. Pin the condition and the effect as one anchored unit.

A census or floor is a second copy of the set it counts. Change both in the same edit, and take
the number from a run, not from reading.

## Session Errors

1. **The vend RPC body came out with broken indentation after chained string replaces.**
   Recovery: restored from HEAD and fixed the generator (a plain `DENY_Q`).
   **Prevention:** regenerate a SQL body from one generator pass, then diff it against the
   expected body before running the shape test.
2. **The verify/180 assertion expected 10 decide sites; the real count was 9.**
   Recovery: counted and fixed the assertion.
   **Prevention:** derive a site count with `grep -c` on the file being asserted, never from memory.
3. **The vend-audit census was missing `vend-rpc.ts`, and its control floor of 42 was stale (40).**
   Recovery: added the census entry and lowered the floor.
   **Prevention:** when a PR adds a module or shrinks a closed set, grep the tests for the
   census list and the battery FLOOR map in the same edit.
4. **The render-sink card-frame literal pin was set to 1 without a run that measured it; the
   real count is 2.**
   Recovery: set the pin from CI's measured value.
   **Prevention:** only change a count pin from a measured run; type-position literals count.
5. **Mutant G198-ST3 was killed only by the body pin (misattributed), so the battery reported
   killed=415 against a floor of 416.**
   Recovery: anchored the shape row on the guarding IF.
   **Prevention:** a shape assertion for a guard matches the condition and the effect as one unit.
6. **Flake: agent-outer-wrap failed because a random temp-dir name matched /KEY/i.**
   Recovery: filed #13683 and re-ran the job.
   **Prevention:** tracked in #13683.
7. **Flake: cf-token-scope D10 (#13380).**
   Recovery: re-ran the failed jobs; the run went green.
   **Prevention:** tracked in #13380.
8. **A hook blocked a `pgrep -f` call.**
   Recovery: used `pgrep <name>`.
   **Prevention:** already hook-enforced.
9. **The issue-create hook refused `User-Impact: none`.**
   Recovery: used the `meta/machinery` label exit instead.
   **Prevention:** already hook-enforced; for CI-machinery issues, use `meta/machinery`.
10. **The Stop hook rejected a turn that handed off with a resume prompt instead of running QA.**
    Recovery: ran QA, compound and ship in the same session.
    **Prevention:** already hook-enforced; a phase boundary is not a stop unless an operator hold
    or an external wait applies.

## Tags

category: test-failures
module: approval-guard1 mutation battery
