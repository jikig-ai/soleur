# Decision challenges: 13 light and 2 heavy test legs (#14955)

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Do this change on its own, not inside #14478 | technical | Ruled by CTO agent, 2026-12-26: separate change (recorded in the body of #14955). |
| Price source for the new packing | technical | Ruled by CTO agent, 2026-12-31: pack from the committed durations tables and send the generator's durations output to scratch, so only the two legs tables change. An in-place rewrite would re-stamp prices nobody measured and drop their run list and growth ack; a fresh re-price would mix the effect of the split with the effect of new prices. |
| Heavy job bound with two suites on the battery's leg | technical | Ruled by CTO agent, 2026-12-31: keep 60 (ci.yml), 65 and 85 (monitor). Battery's declared 41.67 min + highest measured partner `run-all` 7.65 min + setup 5 min = 54.3 min, under 60. The comment must say that the old x1.2 rounding no longer holds. Lowering the declared budget and refusing the split were both rejected. |
| Leg counts in the generator suite's monitor fixture | technical | Ruled by CTO agent, 2026-12-31: derive both counts from `ci.yml` with the suite's own awk, passed as arguments. The mutation anchors ROW5, ROW5B and ROW5D stay literal. |
| Mutation row M9 (empty heavy table) at two heavy legs | technical | Ruled by CTO agent, 2026-12-31: new fixture, the committed heavy table with every leg set to 1, still RED, bound to `enumerate child exited 2`. An empty table starves a leg only through the hashes at n=3. Flipping the row to GREEN and adding an extra row were both rejected. `DECLARED_TOTAL` stays 42. |
| ADR-240 amendment | technical | Ruled by CTO agent, 2026-12-31: none. The leg count is a parameter. Make the one ADR sentence that names `n=3` count-free; counts and measurements go in the runbook. |
| The battery's 41.67 min budget is about 12 times its present CI time | technical | Ruled by CTO agent, 2026-12-31: re-measure it locally under load in a separate change, not in this PR - recorded by the CTO as a dissent on the present number; the bound itself stays. |
| Review dissent: M9 can never print `enumerate child exited 2`, because `enumerate_leg` returned grep's 1 | technical | Ruled by CTO agent, 2026-12-31: the M9 ruling is upheld. `enumerate_leg` returns the runner's own status first, and the signature is `enumerate child exited 2 — a dead child`. The heavy fixed-K messages no longer say "non-canonical". |
| Review dissent: 7.65 min is not the highest time ever measured for a battery partner | technical | Ruled by CTO agent, 2026-12-31: bounds 60, 65 and 85 stay. `ci.yml` names the suite, the 12 queue runs and "one partner", leaves out older and slower records, and says what to do with two partners. The monitor and the runbook point at `ci.yml`. |
| Older coverage gaps in the shard guards (structural seat) | technical | Ruled by CTO agent, 2026-12-31: one tracking issue, no guard work in this PR. Each entry gives its anchor and the one-line edit that slips through; an entry is done when a mutation row goes red. |
