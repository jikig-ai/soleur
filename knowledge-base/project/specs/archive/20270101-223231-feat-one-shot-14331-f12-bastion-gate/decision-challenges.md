# Decisions: F12 gate PR (Ref #14331)

The design itself is settled by `cto-ruling-f12-2026-12-31.md`. These rows cover what was left open.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Which start of a connector listed twice counts for a web target | technical | Ruled by CTO agent, 2027-01-01: the earliest; an unread start or id refuses - one process has one start, so this adds no false refusal, while the latest can hide a contradiction |
| A separate 90-day contradiction read, or the 72 h page already read | technical | Ruled by CTO agent, 2027-01-01: the separate helper - leaving the live id out keeps its own sends from filling the page, every row is scanned, and two scripts parse the 72 h reader's output |
| The stale read count in `apps/web-platform/infra/kernel-currency.test.sh` | technical | Ruled by CTO agent, 2027-01-01: do not touch it here - both jobs still fit, and editing it would start a production apply; numbers go in the gate's header and the PR body, the fix on PR C's list |
| Case 1's refusal text, and the exit after a forged event | technical | Ruled by CTO agent, 2027-01-01: its own text, naming no host to replace; the exit is two live connectors, otherwise the owner - the existing text advises a web-2 replace that could pass and darken the tunnel |
| One forged event for a bastion server that never sent an id passes a web-2 replace (not named in the ruling of 2026-12-31) | technical | Ruled by CTO agent, 2027-01-01: close it here - refuse when the live connector started before the current bastion server was created, strict, no margin; a DSN holder can forge neither time, and the server document is already read |
| A live start at or after the census | technical | Ruled by CTO agent, 2027-01-01: unread, with its own cause word - it would put the cut-off behind every send; a re-dispatch clears it |
| The bastion's `SOLE LIVE CONNECTOR` text, which names a web-2 replace | technical | Ruled by CTO agent, 2027-01-01: add the condition before the command, and run the age check there too - in the residual the advised replace would pass |
| Sibling texts outside the named files | technical | Ruled by CTO agent, 2027-01-01: `bastion-boot-verify.sh` and `web-host-replace.md` gain one sentence here, because they say the opposite of the new refusal; `ID_TXT` in `scheduled-inngest-health.yml` goes to #14331 |
| The residual's wording in ADR-327 | technical | Ruled by CTO agent, 2027-01-01: stated per route, accepted until 2027-03-13, owner `deruelle`; it extends the list of 2026-12-31 and ADR-327 says so |
| A new PASS for a bastion target whose live connector is older than the pinned server | technical | Ruled by CTO agent, 2027-01-01: not here - it is sound but widens a pass; record it on #14331 |
| Review A: the web route when Hetzner reports the bastion server `off` | technical | Ruled by CTO agent, 2027-01-01: refuse as `IDENTITY CONTRADICTED` - an off server runs no connector, and one forged event would otherwise pass a web-2 replace; a missing status is unread, any other status keeps the age check |
| Review B (dissent on case 1's exit): an `IDENTITY CONTRADICTED` that repeats | technical | Ruled by CTO agent, 2027-01-01: amended - the refusal stays, for up to 90 days on either route; the runbook says that no act clears it, which states pass without an event, and which facts go to the owner |
| Review C: the web route's `SOLE LIVE CONNECTOR` text | technical | Ruled by CTO agent, 2027-01-01: put the condition before the command, in the guard and in the runbook row - in the residual the advised replace would pass |
| Review D (dissent on "a live start at or after the census") | technical | Ruled by CTO agent, 2027-01-01: amended - it covers a web host replace only; a bastion replace refuses in that state anyway, so it gets no check of its own |
| Review E: another id sent at or after the census | technical | Ruled by CTO agent, 2027-01-01: unread, `cause=sent_after_census` - the same event already reads that way one read earlier, and a re-dispatch clears it |
| Review F: rule 1 after a genuine bastion restart | technical | Ruled by CTO agent, 2027-01-01: its own cause sentence - the next daily send, within 25 h, clears it |
| Review G: a flood of events, and how far `SHOWN` can be trusted | technical | Ruled by CTO agent, 2027-01-01: amended - the ADR names the quota case; the runbook prefers proof 1 and names proof 2's weakness in the go request |
| Review: the web `IDENTITY UNKNOWN` text advises the real bastion replace after any passing rehearsal | technical | Ruled by CTO agent, 2027-01-01: fix here - only when the rehearsal passed on a fact that no event can forge |
| Review: the rule 1 and rule 2 refusals do not print the connector's start | technical | Ruled by CTO agent, 2027-01-01: not here, record it on #14331 - the runbook's list of facts covers it for now |
