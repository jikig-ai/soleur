# Decision challenges

Full text: [cto-ruling-2026-12-28.md](./cto-ruling-2026-12-28.md); on the review findings (`-r` rows): [cto-ruling-2026-12-28-review.md](./cto-ruling-2026-12-28-review.md).

| Item | Class | Ruling |
|---|---|---|
| Where the 72 h lookback and the replace-guard limits land | technical | Ruled by CTO agent, 2026-12-28: a separate guard PR merged before #12868 step 4 PR 1 - reverting PR 1 must not remove the stronger guard |
| Limit 1, no sent id | technical | Ruled by CTO agent, 2026-12-28: pass only when Hetzner reports the pinned server off, or the live connector started before that server was created; else refuse as IDENTITY UNKNOWN - a plain refusal would block re-birthing a bastion whose connector is dead |
| Limit 2, one connector listed twice | technical | Ruled by CTO agent, 2026-12-28: count distinct ids when all are readable, in both guards - two entries with one id are one connector |
| Limit 3, entry without conns | technical | Ruled by CTO agent, 2026-12-28: refuse as CENSUS UNREADABLE in the guard only, when the live count is 0 or 1 - the shared census classifier stays as it is |
| Limit 4, Sentry row with missing columns | technical | Ruled by CTO agent, 2026-12-28: read as unread with cause columns_missing - an unreadable answer is not proof of no id |
| Limit 5, same-second tie | technical | Ruled by CTO agent, 2026-12-28: compare with ra >= bt and pin a tie row - a tie must refuse |
| Limit 6, 100 or more id sends | technical | Ruled by CTO agent, 2026-12-28: accept and name the restart loop and the power-off remedy in the message - it already refuses |
| Connector metrics, sandbox directives, #14823 | technical | Ruled by CTO agent, 2026-12-28: out of this PR and out of PR 1 - each needs its own design or review |
| Scope of the `off` pass | technical | Ruled by CTO agent, 2026-12-28: exactly `off` passes a bastion target with a server-id pin and one live connector, whatever the holders count and whether the id is known, none or unread; an unreadable census or holders lock still refuses first - an off server runs no connector |
| One connector listed twice with different run_at | technical | Ruled by CTO agent, 2026-12-28: use the latest, and check every entry before taking the maximum - later is the refusing side, and a plain maximum hides an unreadable entry |
| Empty string in a Sentry column | technical | Ruled by CTO agent, 2026-12-28: counts as present; only missing or null gives columns_missing - an empty string alone never leads to a pass |
| Preflight token and its same-second comparison | technical | Ruled by CTO agent, 2026-12-28: rename to `bastion_no_identity_72h` and keep the strict comparison - both outcomes are `bad` |
| The same wording in three workflow files | technical | Ruled by CTO agent, 2026-12-28: leave the files alone and list them on #13918, saying that the census page's 48 h advice can name the wrong host - this PR edits no workflow |
| Evidence before a bastion power-off | technical | Ruled by CTO agent, 2026-12-28: the live connector counts as web-2's only if its run_at or opened_at is earlier than the bastion server's `created`, or its full client_id is in two census runs at least 24 h apart in which the bastion's latest sent id was a different live id; never restart the bastion to obtain it - the plan's first test cannot be met today and its second can accept the bastion's own connector |
| run_at not re-read live before the merge | technical | Ruled by CTO agent, 2026-12-28: enough to merge; the guard also logs every live entry's run_at, so the required `plan_only` run reads it - an absent run_at only refuses |
| `off` on an entry without conns (amends "Scope of the `off` pass") | technical | Ruled by CTO agent, 2026-12-28: for a bastion target conns_missing still reads the server state and exactly `off` passes; an HTTP failure, an unparseable body and an unreadable holders lock still refuse first - otherwise a repeated vendor shape would block every bastion replace |
| No id with one committed holder | technical | Ruled by CTO agent, 2026-12-28: leave the inert pass, name it an accepted residual, and make two distinct live connectors a precondition of the drain replace - a stricter guard would refuse one-holder replaces with only a power-off left |
| A non-array conns counted as live | technical | Ruled by CTO agent, 2026-12-28: the guard's count helper keeps only entries whose conns is an array, before the distinct-id step too; the shared classifier is unchanged - `4`, `"x"` and `{"k":1}` count as live today |
| Boot-verify texts that say to power off at once | technical | Ruled by CTO agent, 2026-12-28: add the web-2 condition to the two boot-verify texts and the runbook sentence, and fix the workflow copies in #12868 PR 1 - the check costs one read, a wrong power-off darkens deploy., ssh. and registry. |
| One server-state argument instead of status and created | taste | Planner, from the simplicity review: one word, `off`, the created epoch or `-` - an unreadable status then also refuses, which is closer to the ruling |
| PEND-1-r, a cut connector still listed | technical | Ruled by CTO agent, 2026-12-28: amended - an entry whose conns are all is_pending_reconnect is neither live nor zero, in the guard only; all pending refuses |
| SEC-2-r / DI-2-r / PAT-5-r, two live entries and an unreadable id | technical | Ruled by CTO agent, 2026-12-28: amended - refuse when fewer than two distinct readable ids serve and one did not read; they may be one connector |
| SEC-1-r / DI-1-r, the sent time is a receipt time | technical | Ruled by CTO agent, 2026-12-28: amended - the live connector must have started more than 120 s before the send; a send in flight across a restart arrives late |
| PAT-3-r, two ids sent in one second | technical | Ruled by CTO agent, 2026-12-28: upheld - no separate code; the 120 s margin refuses either pick |
| UI-3-r, a web host replace beside an entry without conns | technical | Ruled by CTO agent, 2026-12-28: upheld - an accepted false refusal, named in the header and ADR-327 |
| STR-1-r, the hand power-off runs outside the guard | technical | Ruled by CTO agent, 2026-12-28: upheld - an accepted path with written proofs, the owner's go and a deploy dial; the automated power-off runs the guard first |
| AN-1-r / UI-1-r / OBS-1-r, the 90-day list | technical | Ruled by CTO agent, 2026-12-28: amended - one query for the one id plus a control query; a list can be cut at a full page |
| AN-2-r, the power-off and power-on commands | technical | Ruled by CTO agent, 2026-12-28: amended - both are in the runbook under one go; a script would be a new production-write path |
| UI-2-r / AN-3-r, proof after the power-off | technical | Ruled by CTO agent, 2026-12-28: amended - one successful canary-status.yml run dispatched after the power-off reads success; a census listing proves nothing for minutes |
| ARCH-1-r, neither proof can hold | technical | Ruled by CTO agent, 2026-12-28: amended - an owner-accepted power-off trial, with the power-on approved beforehand |
| UI-4-r, run summaries that say to power off now | technical | Ruled by CTO agent, 2026-12-28: amended - the runbook says to ignore them until #12868 PR 1 fixes the workflow texts |
| AN-1-r, the text of the 90-day check (fix round 1: SEC-F1, OBS-F1, AN-F1, PAT-7) | taste | Lead, 2026-12-29: the ruling stands; its command gets `set -o pipefail` and an array check, because a failed read with a JSON error body printed `SHOWN` |
| PEND-1-r, a cut conn inside an entry that serves (fix round 1: STR-F1, DI-4) | taste | Lead, 2026-12-29: the ruling stands (two distinct ids that serve); the filter now drops cut conns inside an entry too, which only refuses more |
