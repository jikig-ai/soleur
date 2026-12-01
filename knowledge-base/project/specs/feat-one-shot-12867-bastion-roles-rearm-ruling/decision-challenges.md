# Decision record: feat-one-shot-12867-bastion-roles-rearm-ruling

Evidence for every row: the Measurement section of
`knowledge-base/project/plans/2026-12-01-infra-web-1-retirement-step-3-bastion-roles-rearm-ruling-plan.md`.

## Decision Classes

| Item | Class | Ruling |
| --- | --- | --- |
| A. What lands now with no dialer | technical | Ruled by CTO agent, 2026-12-01: docs only, an ADR-327 addendum and one #12867 comment; no runbook or code edit - the recovery act does not change, PR 13154 edits the same runbook section, and an infra or workflow change would trigger an apply while main's deploy is red |
| B. Rate of record | technical | Ruled by CTO agent, 2026-12-01: 5 of 174 as a dispatch grades it, stated as an upper bound, with the day-resampled interval 0 to 5.5%; re-read at the first dialer PR (window from 2026-12-01T08:18:31Z, at least 14 days and 50 executions, at most 7 days old at merge) - a dispatch fails on SKIP, two episodes break Wilson's independence, and sensitivity was not observable |
| C. Recovery arm | technical | Ruled by CTO agent, 2026-12-01: keep, no bypass - the real boot uses the same archive, 0 of 116 greens turned red within 30 min, a plain needs with no if cannot be argued around, and the replace route does not depend on the bastion. Reopen on any of: a real recovery or replace blocked over 4 h; a re-read of 10% or more or one episode over 4 h; a dialer PR about to merge without D's fallback; before step 7 if the jump fallback is still web-1 |
| D. Replace downtime | technical | Ruled by CTO agent, 2026-12-01: drain-then-replace, 30 min from the start of the destroy to a boot-verify verdict, dialers on a fallback first; a live second connector on a web host in the connector PR (amends ADR-114 and the connector census) - blue-green costs a second name, address, pin and binding, and every gate assumes one server |
| E. Heartbeat grace | technical | Ruled by CTO agent, 2026-12-01: deferred, no change to #13113; target before the first dialer: period 60, refresh 5 min, max age 900 s, grace 480 s, on the #13157 replace - the pinned refresh < grace order makes a real cut a template edit |
| F. Role-holder shape | technical | Ruled by CTO agent, 2026-12-01: jump_holder (one string) and tunnel_connector_holders (set of one or two), values a web_hosts key or the reserved bastion, through one local map; no code now - the bastion is outside web_hosts, so relaxing the count would lose the one-holder invariant |
| G. Issue disposition | technical | Ruled by CTO agent, 2026-12-01: #12867 stays open (Ref only); two later PRs (jump, then connector and registry) after the ordered list in the addendum - no Done-when item holds |
| H. Merge of each dialer PR, AC13's plan_only, each bastion replace, arming the heartbeat | operator (production-mutating) | Reserved: the owner's typed go naming the exact command, each time; none is requested by this PR |
