# Decisions: PR #14729

## Decision Classes

| Item | Class | Ruling |
|------|-------|--------|
| D1. Shape of the race fix and its guard in `infra-config-verify.test.sh` | technical | Ruled by CTO agent, 2026-12-26: one suite-wide private default for `INFRA_CONFIG_STATUS_RESPONSE`, plus a run-time row that reads the path the curl stub receives, floor 57; no per-case exports for I3/I3b and no static count - the default makes the shared path unreachable for every current and future drive, including those that exit before curl, and the row proves it on the real path. Changes the form of the brief's tested patch, not its outcome. |
| D2. Post-mortem scope: the #12867 row only, or the whole file | technical | Ruled by CTO agent, 2026-12-26: set the row to done and also close the file (`status: resolved`, recovery time, window, duration, recovery paragraph) - the file's own criterion is met by the deploy of 2026-12-13T20:08:10Z and a clean 24 h read, and a done row beside `status: ongoing` contradicts itself. |
| D3. Stale clause in ledger row `bastion.baked_credentials_on_host` | technical | Ruled by CTO agent, 2026-12-26: correct the "no client exists until the jump PR" clause together with `tracking_issue` #12867 -> #9421, and make "the connector holder's private address" plural in the same sentence, nothing else in the row - the clause is false since #14397 put the jump on the bastion. |
| D4. When #12867 closes | technical | Ruled by CTO agent, 2026-12-26: do not close #12867 yet; close it by hand once PR #14729 has merged carrying the race fix and the ledger updates, and the next jump-drain-keeper.yml run on main is green for #14398 - both Done-when lines are met live, but the way back reads red and two ledger rows still owe their step 3 update. |
| D5. Merge of PR #14729, which starts the push-run of `apply-web-platform-infra.yml` and a `web-platform-release.yml` release that deploys to web-1 and web-2 | operator (production-mutating) | Authorize the merge of PR #14729 with a typed go naming the exact command. |
