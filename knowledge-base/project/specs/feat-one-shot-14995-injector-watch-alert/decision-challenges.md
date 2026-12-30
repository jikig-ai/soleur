# Decisions (#14995)

All rulings below: Ruled by CTO agent, 2026-12-30.

| Item | Class | Ruling |
|---|---|---|
| Route the daily watch now; new monitor unrouted | technical | Ruled by CTO agent, 2026-12-30: route `scheduled_egress_injector_watch` in this PR and declare the findings monitor unrouted. The second PR lands only after the apply and a scheduled `ok` check-in of the new monitor (no incident, not muted) - the projection refuses an id that does not exist at plan time, and a route added while a monitor is red never fires for that failure |
| What the findings monitor reports | technical | Ruled by CTO agent, 2026-12-30: `finding` is `cve_fixable_critical > 0` or `ghsa_open_count > 0`. `ok` only for a measured clean result; `error` for a finding and for anything unmeasured - an unmeasured `ok` would email nobody when the first monitor is already red |
| Existing monitor's rule | technical | Ruled by CTO agent, 2026-12-30: keep `ok` only if the whole watch job succeeded; the design note in #14436 is superseded - fixable high findings, a public package and an overdue review have no other email |
| Mechanism | technical | Ruled by CTO agent, 2026-12-30: the script writes one word to GITHUB_OUTPUT and to its summary line; a separate job `findings-heartbeat` posts `ok` only for `clear` - an empty value then reads `error`, and a second scan could disagree with the first |
| Names | technical | Ruled by CTO agent, 2026-12-30: slug `scheduled-egress-injector-findings`, label `scheduled_egress_injector_findings` - matches the sibling; schedule and thresholds are the same |
| Tracking the second PR | technical | Ruled by CTO agent, 2026-12-30: widen the probe to need both monitors, keep #14995 open, use #14995 in the unrouted map - #13946 has no probe, so the second PR could stall there |
| Repeat email while red | technical | Ruled by CTO agent, 2026-12-30: ships without it while the flag is off; it becomes a condition before the flag goes on - one that stays red emails only once |
| Probe when the watch monitor is found unrouted again | technical | Ruled by CTO agent, 2026-12-30: exit 5 (ACTION REQUIRED), checked before any token check or network read; exit 3 stays for both places or neither - the state is known and a person must act |
| Record of the new monitor's kind | technical | Ruled by CTO agent, 2026-12-30: dated ADR-031 amendment in this PR. A seat may carry a state only when the state has its own response deadline, another monitor's standing red would hide it, and no other channel emails it - without the record the next prune would rightly remove it |
| Body of #14995 | technical | Ruled by CTO agent, 2026-12-30: do not edit it here; put the exact new text (`secrets=SENTRY_ACTIONS_RO_TOKEN`, both monitors in "Done when") in the PR for whoever merges - the sweeper closes only on exit 0, which needs both routes, so no false close |
| Review: probe with both monitors routed | technical | Ruled by CTO agent, 2026-12-30: amends the probe rulings above: with both routed the probe also reads the newest findings check-in; `ok` = 0, `error`/`missed`/`timeout` = 5, anything else, no check-in or no token = 3 - the file proves the route is there, not that it could fire |
| Review: a sweep started by hand on a branch | technical | Ruled by CTO agent, 2026-12-30: force a dry run off main in both jobs of scheduled-followthrough-sweeper.yml, not `ref: main` - authors dry-run the sweeper on their branch, and a forgotten input would close a tracker |
| Review: third criterion of the ADR-031 amendment | technical | Ruled by CTO agent, 2026-12-30: "no alert route other than that monitor's own reports it"; GitHub's failed-run notice does not count - it goes to one account and does not tell a finding from any other red |
| Review: a critical finding without a fix | technical | Ruled by CTO agent, 2026-12-30: behaviour unchanged here; before the flag goes on it also turns the findings monitor red, together with repeat emails - until a standing red emails again, a red of weeks would hide a critical finding with a fix |

Not a fork, settled in the plan: the script tests `clear` with three terms after the `finding` test, not every count field. It gives the ruled state on
every path, because the scan reading is accepted only when all its counts are numbers.

## Left by the last review for the second pull request (all P3)

The panel over all fixes (10 seats, a714316977) found no P1 and no P2. The second pull request changes the same runbook passages and the probe, so it takes these:

1. The mute check in "When to stop reading" links a GET for another monitor: name the monitor's own slug and the filter that reads its environments.
2. Once the findings monitor is routed, "When to stop reading" has no rule for a red on the watch monitor alone: keep the `status=ok` rule for it.
3. The probe closes the tracker on the newest `ok` without reading its age or whether the monitor is muted.
4. The probe's NOT YET message for a red, unrouted findings monitor names no action.
5. The last row of the runbook's table has no action for a run without `http_code=202`.
6. The flag-on column asks for a new pin for a critical finding that has no fix.
7. A watcher run that hits its time limit is cancelled, and `--log-failed` may print nothing for it: name `--log` too (older than this change).
8. The workflow checker splits lines at U+2028 and bash does not; only a deliberate edit can use it (older than this change).
9. Two counts in comments are old: "15 cases" in the watch suite's header is 16, and the plan's Guard 1 matrix says "whole-job".
