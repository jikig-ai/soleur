# Decisions: iron-proxy re-pin to v0.67.0

Word for word: `rulings/cto-2026-12-30.md` and `rulings/clo-2026-12-30.md`.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Injector deny list | technical | Ruled by CTO agent, 2026-12-30: every row of `apps/web-platform/infra/egress-deny-cidrs.txt` except `127.0.0.0/8` and `::ffff:0:0/96`, in PR 1 - that file is already the single source, and a second list would drift |
| Port race | technical | Ruled by CTO agent, 2026-12-30: draw ports below Linux's own range, ask for all four listeners before a start counts as ready, and allow one retry after a clean injector exit only, in PR 1 - a retry alone hides a badly drawn port. No shared set of ports (second ruling, point E) |
| How to fail one hook call | technical | Ruled by CTO agent, 2026-12-30: a TCP relay in the test harness that spoils one CONNECT, in PR 2 - it leaves forwarder, hook and injector untouched |
| Where memory is judged | technical | Ruled by CTO agent, 2026-12-30: the same load also in `rss-budget`, in PR 1, with a fixed order of fallbacks - the 256 MiB budget is for hook and injector together |
| What goes into PR 1 | technical | Ruled by CTO agent, 2026-12-30: everything that runs on the old binary - rows that ran on both binaries give a real before and after |
| Design of the replay, REFUSED_STREAM and server-name rows | technical | Ruled by CTO agent, 2026-12-30: a second stub without HTTP/2 for the replay row only - the other two can use what exists |
| Cloudflare trial adapter | technical | Ruled by CTO agent, 2026-12-30: leave it - it takes the names from the verdict, which grows with the shared list |
| Where the three holds stand | technical | Ruled by CTO agent, 2026-12-30: in PR 2's own plan, the first commit on its branch; this plan carries the exact lines in a code fence and an empty `## Operator Holds` section - a hold in PR 1's plan would stand against PR 1 forever, for acts that can only follow its merge, and PR 1's archive step would take a second plan file along. The brief asked for them in this plan's section; to go back, move the lines there |
| Fourth hold: ready for review | technical | Ruled by CTO agent, 2026-12-30: marking PR 2 as ready also waits for the owner's typed go - the merge hook refuses it on a held branch anyway |
| PR 2 after PR 1's squash merge | technical | Ruled by CTO agent, 2026-12-30: one rebase before any review, then only merges of main - merging main straight away would conflict in every line both change |
| Simplicity cuts proposed in plan review | technical | Ruled by CTO agent, 2026-12-30: three deny-list addresses instead of 27, no shared port set, no 360-second split; `replay-key-passes` stays - only it proves that the header makes a POST repeat |
| Order and shape of the work | technical | Ruled by CTO agent, 2026-12-30: memory first, "Undo" rewritten in PR 2, `release-fetch-preflight` red until publishing, last measurement on the final head, no BuildKit rotation in the window |
| A refused handshake leaves no record | technical | Ruled by CLO agent, 2026-12-30: no replacement record, new sentence for the next notice version - nothing of the request goes to GitHub, and a record would add data about staff |
| Legal records of PR 1 | technical | Ruled by CLO agent, 2026-12-30: second ruling, three memo markers, one addendum, six pointers, full read before merge - PR 1 adds log fields and completes the header list |
| Legal records and read of PR 2 | technical | Ruled by CLO agent, 2026-12-30: a new audit file, a licence read before the owner is asked, a whole-pull-request read after publishing - the old file is signed for another pin |
| Licence stop list | technical | Ruled by CLO agent, 2026-12-30: copyleft, source-available, non-commercial or unknown licences stop PR 2; the notices file covers both builds |
| Text on the old v0.56.0 copies | technical | Ruled by CLO agent, 2026-12-30: PA-44 (f) takes the owner's decision of 2026-12-30 (#14829) - deletion after the new pin is live and checked, on a go that names the copies |
| Start on a goal, not on a date | operator (schedule) | The runbook names a flag-on **date** as the reason to start; the owner has set a **goal** (2026-12-30) and ordered this work, so it goes ahead. Without a date, the new pin can age and need another re-pin before the flag-on. Default: go ahead, no date needed now (raised by CPO agent) |
| Milestone of #14436 | operator (priority) | It stands in a later milestone than #11637, which it blocks. Default: no change made; CPO agent advises moving it to the phase of #11637 |
| What the agent is told when the injector itself refuses, or a chain is not to be had | taste | Before the first customer flag-on, with evidence from B-2; to be noted on #13946 (CPO agent) |
| A write whose answer is lost | taste | The strip stops the automatic repeat, but the agent sees an error for a write that may have landed, and a second approval could repeat it. Decide on "check GitHub first" wording before the first customer flag-on; to be noted on #13946 (CPO agent) |
