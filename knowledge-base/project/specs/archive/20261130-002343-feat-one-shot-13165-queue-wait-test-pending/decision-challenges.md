# Decision challenges: feat-one-shot-13165-queue-wait-test-pending

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| How long a `no-run` verdict may hold the queue wait (unbounded, bounded, or not at all) | technical | Ruled by CTO agent, 2026-11-29: bounded. `pending-full` holds while it lasts; `no-run` holds for at most `QUEUE_GRACE_TICKS` (5) ticks per poll, counter never reset, so a permanent `no-run` expires at tick 11. Rationale: honours both states the brief names; a cancelled, skipped or startup_failure run is a terminal `no-run`, so an unbounded hold could burn 90 ticks, and there is no battery to cancel. Dissent recorded by the CTO: `pending-full` only is smaller and loses little; flip to it if the byte trim proves infeasible (it is feasible, measured in a prototype) |
| Clear `vstate` at the top of every tick instead of inside the failure scan | technical | Ruled by CTO agent, 2026-11-29: move it. Rationale: a failed read otherwise reuses a stale answer, or is unset under nounset |
| Cut V12c (allowance is per poll) as a mutation nobody writes | technical | Ruled by CTO agent, 2026-11-29: keep V12c - the fixture list in the CTO's no-run ruling names "alternating verdicts do not refill the allowance". Dissent: code-simplicity reviewer |
| overlap vehicle | technical | Ruled by CTO agent, 2026-11-29: #13167 carries #13165 and #13006 is left untouched - #13006 (8d3d881378) has no queue-wait edit, the one shared file (ship/SKILL.md) auto-merges with 0 conflicts at 273756 of 273955 bytes, and the title match is the `review-fix-round: targeted fix-commit round` boilerplate (#13139). Dissent: none. Flips if a new #13006 head edits the phase-7 poll fence; vehicle=this |
