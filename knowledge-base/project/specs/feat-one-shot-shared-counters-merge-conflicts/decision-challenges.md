# Decision challenges: shared counters

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Which exact totals to convert, and whether to split the PR | technical | Ruled by CTO agent, 2026-12-30: convert the bearer sweep, the producer-join pin and the declared-probes baseline in this one PR, nothing else, no split - the last two hold 152 of the 163 near rewrites; the first qualifies because the operator named it. Selection rule: exact total, at least 20 rewrites since 2026-10-01, at least 10 within 24 h of the previous one, not mainly one programme |
| Shape of the three conversions | technical | Ruled by CTO agent, 2026-12-30: section_rows per fragment with a literal section count and all mismatches reported at the verdict; PJ_MULTI as a separate table checked by one sorted comparison; a sorted array of plan keys under the old constant name, old comments frozen - each puts the pin beside what it counts and keeps the removal of one row red |
| PROMOTED_FILES in scripts/guard-vacuity-floor.test.sh | technical | Ruled by CTO agent, 2026-12-30: leave to open issue #13875 - it is a list, not a count, and the issue already specifies the fix; it should be the next PR after this one |
| Keep n, group, generated-from-run(s), generated-at and growth-acked | technical | Ruled by CTO agent, 2026-12-30: keep all - they record provenance, configuration or an acknowledgement, and the simulation shows no header conflict without default-weight-ms |
| Refuse a re-added default-weight-ms line | technical | Ruled by CTO agent, 2026-12-30: the lint refuses it in all six tables - a merge can bring it back. The second half of the ruling, that the generator also drops the line, was reversed by the CTO the same day after plan review: the resolution steps take main's tables first, and the lint names the fix |
| Guard after the read loop in queue-ahead-conflicts.sh, which an empty answer does not reach | technical | Ruled by CTO agent, 2026-12-30: add the row, keep the line, comment its real purpose - it is reached only when bash cannot create the here-string; the PR body says that the row pins the check inside the loop |
| Justification comments above BASELINE_DECLARED_PROBES (about 960 lines) | technical | Ruled by CTO agent, 2026-12-30: keep as frozen history - they record why each declaration is genuine and a sibling test looks for a full plan name there. The simplicity reviewer wanted them deleted. Moving them to a document would be its own PR |
| Agent fan-out in deepen-plan | technical | Not ruled, set by the brief: "do not fan out more agents than the skills require". deepen-plan ran its halt gates and used the two plan-review seats, the CTO and one advisor consult instead of every available agent |
