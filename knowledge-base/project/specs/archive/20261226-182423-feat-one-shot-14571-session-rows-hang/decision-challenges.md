# Decision challenges: feat-one-shot-14571-session-rows-hang

## Decision Classes

| Item | Class | Ruling |
| --- | --- | --- |
| A. Regression guard for the drifted stub | technical | Ruled by CTO agent, 2026-12-26: typed stub under the required tsc check, no new vitest, plus one pid-checked signal helper at all three sites - tsc blocks the drift that caused this, and the helper removes the group kill that hid it |
| B. Deadline shape (revised the same day; the tarball row limit was withdrawn) | technical | Ruled by CTO agent, 2026-12-26: one outer `timeout -k 10 480`, a start line per row, step limit 12 minutes and job limit 30 minutes, no change to any inner row limit, and rc plus harness-only seconds printed with one fixed annotation text that is true for every rc - the outer deadline bounds and names any stall, and the 240 s edit could not deliver the guarantee given as its reason |
| C. Workflow `paths:` | technical | Ruled by CTO agent, 2026-12-26: add approval/canonical.ts and approval/tools.ts, not github-app.ts - the rows execute the first two, while the mint is stubbed and type-checked |
| D. Evidence commit | technical | Ruled by CTO agent, 2026-12-26: push commit A without the process-group print and let its run complete first - the before/after run settles the question that matters, and the print would not change the fix |
| B-r. Review dissent from B: `timeout` cannot bound a SIGSTOP sent to its own group | technical | Ruled by CTO agent, 2026-12-26: amended - keep 480 s and nest a second `timeout` (500 s) around it; two nested deadlines bound a hung or self-stopped harness, and the start line names the row, if one was running |
| E. A session run cut short leaves its chain directory in /dev/shm, and Ctrl-C does not reach the harness | technical | Ruled by CTO agent, 2026-12-26: document both limits in the header of measure.test.sh, no new mechanism - nothing exported ends all live chains, the reaper would kill a local server's chains, and the leftovers are 0700 and 0600 on tmpfs |
| overlap vehicle | technical | Ruled by CTO agent, 2026-12-26: #14744 carries the session-rows repair and #14745 drops its byte-identical copy by merging main after #14744 lands - #14744 exists only for this repair, closes #14571 and is green, while #14745 is a larger draft that already says it waits; vehicle=this |
