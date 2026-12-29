# Decisions: split the ci-deploy test suite (#13062)

Every technical fork found while planning, with its ruling. No row waits for the operator.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| P1: keep or retire the name `ci-deploy.test.sh` | technical | Ruled by CTO agent, 2026-12-29: keep it as suite 1 and as the family index - the grep-q guard maps every numbered fragment to that owner, and about 16 comments in the deploy trigger file `ci-deploy.sh` name it, so retiring it would force edits to both. New entrypoints define no command stub, or they would create new guard triples. |
| P2a: how many suites | technical | Ruled by CTO agent, 2026-12-29: eight suites, with row 7.13 in both Guard 7 suites (family total 893) - fragment 03 and Guard 7 each risk 180 s when left whole, and merging the small suites saves only a few lines while using up the margin. |
| P2b: move rows into new fragments, or select sections with a variable | technical | Ruled by CTO agent, 2026-12-29: move the rows verbatim, no selector variable - a selector can skip rows silently and would put conditionals around test cases. |
| P3: shared footer and shared helpers | technical | Ruled by CTO agent, 2026-12-29: move the three helpers and `GCFG_AUTH_CANARY` into fragment 01 and use one footer fragment - the footer aborts when `CI_DEPLOY_EXPECTED_ROWS` is unset and prints a sleep-cap failure before the count check, so the cause is not hidden behind a count mismatch. |
| P3b: structure check | technical | Ruled by CTO agent, 2026-12-29: one uncounted fatal check in the footer that every numbered fragment is on a real `source` line of at least one `ci-deploy*.test.sh`; no "exactly one" and no 893 sum check - per-suite counts cannot see a fragment that nobody sources, while double sourcing already breaks an exact count. |
| P3c: floor or equality | technical | Ruled by CTO agent, 2026-12-29: exact equality per suite, with the root skip only in the relay-hostkey suite - today's `-lt` floor has already hidden drift ("2 rows arrived since 834"). |
| P4: evidence bar for a part's duration | technical | Ruled by CTO agent, 2026-12-29: at most 180 s as the worst of at least three CI runs of the final split, plus one `main-health-monitor.yml` dry run on the branch where every part finishes inside 360 s - a part over the bar is cut again at a section heading and never gets a bound entry. |
| P5: prices of the eight rows | technical | Ruled by CTO agent, 2026-12-29: no full repack; seed the eight rows as `estimate` with the CI medians and leave the legs as the generator placed them - a full regen re-prices unrelated suites and conflicts most with PR 14866, while the 4000 ms floor would be a false weight that no watch reports. The next full infra regen is tracked on #11679. |
| P6: order with PR 14866 | technical | Ruled by CTO agent, 2026-12-29: whichever PR is second takes main's two infra tables whole and re-runs the generator steps; if PR 14866 is queued first, this PR waits - hand-merging generated tables is the known failure. |
