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

Not a fork, settled in the plan: the script tests `clear` with three terms after the `finding` test, not every count field. It gives the ruled state on
every path, because the scan reading is accepted only when all its counts are numbers.
