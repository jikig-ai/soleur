# Decision record: merge watch reads and queue state

The operator approved the five proposals as written on 2026-12-31. The forks below are about how to build them.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| T1 where the new logic lives | technical | Ruled by CTO agent, 2026-12-31: one rules read in one function inside the fence, the feeder lookup and its sentence in a plugin script, bytes from fence comments and two prose paragraphs, never a higher ceiling; moving the whole loop into a script is not in this PR and gets an issue - the move removes the real cost of two copies but needs its own ADR and would bury five behaviour fixes |
| T2 how many unanswered rules reads end the poll | technical | Ruled by CTO agent, 2026-12-31: 10 consecutive unanswered reads, counted on every tick whose state read is OPEN; fetch-error ticks neither count nor reset - while unread the failure scan is blind, and a limit near 30 would never fire inside a 30-minute watch |
| T3 hold the sync only when armed, or always | technical | Ruled by CTO agent, 2026-12-31: always, also for a BEHIND derived from DIRTY; `behind_no_sync` stays immediate; ADR-270 gets an addendum - an armed read adds a second answer that can fail, and the cost is at most 10 ticks without a queue |
| T4 a 403 with the plan-limit text | technical | Ruled by CTO agent, 2026-12-31: it is an answered "no rules", matched on stdout by status 403 and a message from `Upgrade to GitHub ` to `to enable this feature.`; every other 403, 404 or 429 is unanswered - the answer never changes on a retry, so those customers would lose auto-sync for good |
| T5 where the feeder table lives and what it claims | technical | Ruled by CTO agent, 2026-12-31: data in `scripts/required-check-feeders.txt`, lookup in the plugin script, `may` for `detect-changes`, `will` for the others, `continue-on-error` jobs left out, test fails on missing and stale rows - a table shipped in the plugin would make false claims in a customer repository that also has a required `test` |
| T6 when to read the queue state | technical | Ruled by CTO agent, 2026-12-31: whenever queue mode is on and the armed read is exactly `false`; `queued` waits, `dequeued` stops also when never seen armed, MERGED or CLOSED skips the tick, and the fence touches the seen-queued marker - `--queue-state` deletes the marker when it reports a dequeue, so falling through could push to a removed PR |
| T7 a killed `gh pr checks` read | technical | Ruled by CTO agent, 2026-12-31: a no-op that never feeds the three-in-a-row stop, and in the queue wait rc 124 or 137 leaves the idle count unchanged - six hung reads would otherwise expire the wait and push to an armed PR |
| T8 limit and output of the queue-ahead call | technical | Ruled by CTO agent, 2026-12-31: `timeout -k 5 120`, once per poll at the first `[ship.phase7.queued]` line, an alive line first, at most 20 lines of 300 characters, no final line means `state=unknown` - the script's real network bound is about 117 s |
| T9 tags on the new status lines | technical | Ruled by CTO agent, 2026-12-31: start, mode and first-miss lines are plain text without `[ship.phase7.`; the named stop and the queue-ahead result keep the tag - a tagged status line wakes Grok with nothing to act on |
