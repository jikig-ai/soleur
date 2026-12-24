# Decision Challenges — feat-one-shot-14278-parity-suite-timeout

## Decision Classes

| Item | Class | Ruling |
|------|-------|--------|
| How to bring the parity mutation suite well inside 720 s: cheaper rows, a split, or parallel rows | technical | Ruled by CTO agent, 2026-12-24: cheaper rows only (a line filter in `written_by()` and one recursive copy in `restore()`) - it removes the cost with no row, anchor or floor touched; a split adds registry and floor churn for margin not yet needed, and parallel rows compete for the same 4 vCPUs. Dissent: the 1.9x gain was measured on a dev host. |
| Also speed up Guard 2's two scanners (3 lines) | technical | Ruled by CTO agent, 2026-12-24: leave it out - it saves 3-14% of a row, and `blank_heredocs` is documented as fail-open. |
| Tighten the 720 s bound or change the 319000 ms weight row in this PR | technical | Ruled by CTO agent, 2026-12-24: leave both - tightening before CI samples exist could recreate the failure, and the manifest generator re-weights from measured runs. |
| CI acceptance bar | technical | Ruled by CTO agent, 2026-12-24: PASS at 360 s or less on the first completed leg 1/4 run, with no reruns for a better number - if it passes but is slower, merge anyway, keep #14278 open and split next. |
