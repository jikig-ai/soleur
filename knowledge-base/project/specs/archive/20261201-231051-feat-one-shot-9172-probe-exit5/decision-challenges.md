# Decision Challenges — feat-one-shot-9172-probe-exit5

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Brief said "update the matching test row", but no test references `archive-kb-staged-rename-9136.sh`: create a suite, record a one-off run only, or add a contract-grep | technical | Ruled by CTO agent, 2026-12-01: create a small new fixture suite `scripts/followthroughs/archive-kb-staged-rename-9136.test.sh` (written RED first), registered in `scripts/test-all.sh` plus both shard tsvs - the flipped bit decides close-versus-notify, nothing else would catch a silent return to `exit 0`, and the notify-only convention requires the never-0/never-1 invariant to be asserted in the probe's own suite; a bare `exit 0` grep is a bare-token assertion (cq-assert-anchor-not-bare-token). |
| Scope of the header rewrite (only the two literals vs the whole exit-semantics block, and the `1 = FAIL (unused here)` line) | technical | Ruled by CTO agent, 2026-12-01: rewrite the whole block to 5 = ACTION REQUIRED, 2 = NOT YET (the sweeper's word for 2), 78 = xtrace refusal, plus an explicit never-0/never-1 line; drop the `1 = FAIL` line; reword the trigger lines so firing no longer implies closure - the header is the probe's contract and must match the sweeper's vocabulary. |
| Touch `reaper-archive-stranded-spec-9113.sh` (the #9172 sub-item) | technical | Ruled by CTO agent, 2026-12-01: no - its `exit 0` on a count change is a deliberate one-shot baseline tracker for a different issue; re-enrollment is a later decision, and this change already strengthens the interim watch. |
| Edit the #9172 `soleur:followthrough` directive (add the `scripts/followthroughs/` prefix) | operator (production-mutating) | Out of scope for this PR per the brief; follows after merge and needs the owner's typed go. |

Plan review (DHH, Kieran, code-simplicity; 2026-12-01): every finding was an eng-panel Mechanical item and was applied to the plan (anchored AC greps, fixed suite label, sweeper-style `env -i` run with a stub-resolution pre-check, cases trimmed to T1/T2/T4-T7, mutation rows M1/M2/M4-M6 executed during RED/GREEN, trimmed sweeper table and retirement text). No Taste or User-Challenge items.

PR review (2026-12-01): the plan-review line above records the plan-time battery. The suite now runs
the case and mutation rows named in its `EXPECTED_RAN` (68 after the verification pass) on every run (plan §Review Amendments).
