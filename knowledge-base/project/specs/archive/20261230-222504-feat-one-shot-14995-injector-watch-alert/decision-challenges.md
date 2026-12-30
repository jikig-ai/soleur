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

## Left by the reviews for the second pull request

The second panel (10 seats, 8ecb62c134) found no P1 and no P2. The round cap is reached, so these P3s are listed here and not fixed:

1. The probe closes the tracker on the newest `ok` without reading its age or whether the monitor is muted. Reading both changes the ruling "probe with
   both monitors routed", and it matters only once the second route exists.
2. The workflow checker's `normal()` strips every Unicode space, so a line that starts with U+00A0 and then `#` is a comment to it and a command to bash.
   Strip spaces and tabs only, and add a row. It takes a deliberate edit of the workflow.
3. The probe's RETIREMENT list lacks the two manifests and the exact count of the credentialed-curl sweep.
4. Last row of the runbook's table: when `http_code=202` is missing every day, nothing sends the reader to what the heartbeat job printed.
5. The mute check uses `$SENTRY_API_TOKEN` and names no Doppler config. Without the token it fails loudly.
