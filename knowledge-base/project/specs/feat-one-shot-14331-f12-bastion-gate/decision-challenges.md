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
