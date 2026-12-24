# Decision Challenges - feat-one-shot-13330-scratch-residue-flake

## Decision Classes

| Item | Class | Ruling |
|------|-------|--------|
| Fix form: guard only, polling only, or both | technical | Ruled by CTO agent, 2026-12-24: both; `bounded_wait` polls and the `[[ ]]` owner guard is the first command of `cleanup` - polling leaves no forked process to signal, and the guard protects `$BASE` from any later fork. Dissent: `kill -KILL` on the watchdog is smaller, but it orphans a `sleep` of up to 15 s. |
| Regression rows and the case floor | technical | Ruled by CTO agent, 2026-12-24: keep all four rows, add none, set `FULL_CASES` to 236 - the row that reads the guard's form is needed because the behavioural row cannot tell `[ ]` from `[[ ]]`. |
| Evidence bar for closing #13330 | technical | Ruled by CTO agent, 2026-12-24: the old-against-new stress job on the runner is the gate (old loses at least once, new loses 0 in at least 300 calls); 50 matrix runs support it; an unexplained red, a `No record` line or a vanished `$BASE` blocks the merge - the reap that cannot leak carries the closure. Dissent: ten parallel jobs are not literally consecutive, so the PR says so. |
| Evidence bar, tightened after the plan review | technical | Ruled by CTO agent, 2026-12-24: accepted both; the stress result counts only if the new calls would have shown at least 5 old-code losses, and a leaf's own rc=1 blocks the merge unless its log tail shows why - at 5 expected losses, seeing 0 by chance is about 0.7%. |
| Sibling suites: fix here or file one issue | technical | Ruled by CTO agent, 2026-12-24: fix both here by changing the watchdog kill to KILL, and file no issue - both also trap TERM, so the guard would leave false timeouts, and an issue with no observed failure does not pass the deferral gate. Dissent: this widens the diff by two words in two files. |
| The 2026-12-14 and 2026-12-18 comments on #13330 | technical | Ruled by CTO agent, 2026-12-24: both out of scope, no label split, no new issue unless one recurs - neither shares this cause, and the row already prints rc and created. Dissent: the rc=1 failure of `sh-grep-rewrite` in CI is still unexplained. |
