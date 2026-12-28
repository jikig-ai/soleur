# Decision challenges

Full text: [cto-ruling-2026-12-28.md](./cto-ruling-2026-12-28.md).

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
