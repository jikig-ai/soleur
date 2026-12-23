# Decision challenges: Claude Code CLI 2.1.354 and Agent SDK 0.3.354

Rulings F1 to F10 and G1 to G8 are in `knowledge-base/project/specs/archive/20261222-221819-feat-one-shot-claude-5-6-models/decision-challenges.md` and stand.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| H1 deploy gate (1b.9) | technical | Ruled by CTO agent, 2026-12-23: the code ships disarmed by a committed constant and logs what it would do; a one-line follow-up under #10548 arms it - this keeps the soak, and a gate that reads its own ledger would disarm itself when it fires. |
| H2 settings precedence (1b.1) | technical | Ruled by CTO agent, 2026-12-23: the lead runs it as a configuration-precedence regression test with harmless markers; a refusal by the tooling is not a "no"; "no" needs three readings per arm and a positive control in the same run; both pins run, only the new one decides this merge. |
| H3 order | technical | Ruled by CTO agent, 2026-12-23: 1b.1 first, then develop against packages unpacked outside the repository; pins, lockfiles and new-pin assertions are one commit. ("Unit of revert" is replaced by J6.) |
| H4 lockfile proof | technical | Ruled by CTO agent, 2026-12-23: one-off output in the PR body, no new check - the required `lockfile-sync` step already regenerates with the floor on. |
| H5 test dispatcher | technical | Ruled by CTO agent, 2026-12-23: off `PATH`, CI-only admin file, target from one variable, exit 97 without it, a miss log checked once per workflow, never on a developer machine - on `PATH` it would break every test that calls `bwrap` by name. Flips to a target file if 1b.3 finds a user command without the variable. **Withdrawn by J1.** |
| H6 binary scanners | technical | Ruled by CTO agent, 2026-12-23: keep the Bun floor, the `apply-seccomp` census and the helper-selection lines; delete the others, each in the same commit as its behavioural replacement; probe once per distinct hash after resolving both packages. |
| H7 tracking the arming PR | technical | Ruled by CTO agent, 2026-12-23: no new issue; edit the body of #10548 and its script text to two steps (arm `shim_bypassed`, later promote all failures). |
| H8 network-cache re-measure | technical | Ruled by CTO agent, 2026-12-23: wait for the floor and run the script, with its release-age floor unmodified, after 2026-12-24 18:19:03 UTC; rehearse on 0.3.353 today - the waiver covers only the lockfiles, and the alternatives change a supply-chain control on the day it blocks us. |
| npm 3-day floor for the two lockfiles | operator (schedule) | Waived once by the operator on 2026-12-23 for claude-code 2.1.354 and claude-agent-sdk 0.3.354 with their platform packages. |
| Merge before 2026-12-24 18:19 UTC | operator (schedule) | Not possible under the waiver as given. Default taken: do everything else now and merge after that time. It changes only if the operator also waives the floor for the network-cache re-measurement of these two versions; the script then gets a tested mode that installs from the committed lockfiles. |
| Bypass is paged, not blocked, until the soak ends (not before 2026-12-26 02:14 UTC) | operator (schedule) | Follows from the operator's decision to keep the soak condition on 1b.9. |
| J1 test wrapper instead of a dispatcher | technical | Ruled by CTO agent, 2026-12-23: a fixed wrapper that logs and always runs the production shim; one closed, logged and pinned switch for the single unshimmed control arm - every harness has the same target, and the dispatcher broke on a call without its variable and on parallel test files. |
| J2 network-cache evidence | technical | Ruled by CTO agent, 2026-12-23: in-sandbox evidence alone, no recorder, with a system-`bwrap` control on both sides - it separated the two cases in a probe and is what production uses. |
| J3 suites on a workstation | technical | Ruled by CTO agent, 2026-12-23: a small local runner in a private namespace; the evidence for "green on the old pins" is a dispatched `ci.yml` run, because a draft pull request skips that job. |
| J4 capture | technical | Ruled by CTO agent, 2026-12-23: a new fixture file, two recorders and a web-access parameter; the production fixture stays unchanged; any `--args` fails the capture - a refusal cannot miss a mount. Flips if 0.3.354 uses `--args`. |
| J5 gate log and page text | technical | Ruled by CTO agent, 2026-12-23: two fields on the existing smoke row, and page text that is true in both states now - arming stays a one-line change. |
| J6 rollback | technical | Ruled by CTO agent, 2026-12-23: revert the whole squash commit, rehearsed before merge with its own `sdk-bump-verified:` line - its result is the tree `main` already ran. Flips if a session written by 0.3.354 does not resume on 0.3.321. |
| J7 split into two PRs | technical | Ruled by CTO agent, 2026-12-23: stay with one PR - a split adds a review round and a release, and the soak ends no earlier. The advisor consult recommended the split. If the pins get stuck, landing the guards alone is the operator's decision. |
| J8 order | technical | Ruled by CTO agent, 2026-12-23: 1b.1, then the stub commit, then groups B to F in parallel, with 1b.3 first in B. |
| J9 1b.1 result table | technical | Ruled by CTO agent, 2026-12-23: the order of the groups never changes with the old-pin result. |
| Attended merge window | operator (schedule) | CPO condition: the merge waits until the owner confirms 4 hours with email and a terminal, because the gate is disarmed and both alerts are email only. Recorded under "Operator Holds" in the plan. If the merge slips past the soak, ask the CTO whether the gate can be armed for this deploy. |
| Pause text without "a few minutes" | taste | CPO condition, applied: "Soleur is not starting new sessions right now. Your existing work is safe, but this message was not sent. Please try again later." It is also shown during ordinary short maintenance. |
| Earlier compaction point, if one return to a long chat costs more than half of the $2 session cap | taste | Open until 1b.4 has measured it; the CPO decides before merge. |
