# Decisions: #14680 merge poll and the draft run's red `test` row

## Decision Classes

| Item | Class | Ruling |
|------|-------|--------|
| How the poll learns that the ready run is still in flight: flag, marker field, subcommand or new default order | technical | Ruled by CTO agent, 2026-12-30: opt-in flag `verdict <pr> --ready-run`, amended so that a completed `failure` or `timed_out` ready run with its own red `test` row also beats the green shortcut - one bundle of reads per tick and no other reader changes; without the amendment a later manual green hides a real red for good |
| Limit on consecutive failed verdict reads, and how such a tick counts in the queue wait | technical | Ruled by CTO agent, 2026-12-30: reuse `QUEUE_GRACE_TICKS` (5), count only the scan's reads, and leave the idle count unchanged on such a tick - bounded, delays a real red by at most 5 ticks, and five settled ticks plus one failed read can no longer push a sync |
| Idle count when no red `test` row exists, so the scan never asked | technical | Ruled by CTO agent, 2026-12-30: ask once, only when `test` is a required check, its row reads pass and the tick would otherwise be idle - a failed read there stays an idle tick and does not feed the limit |
| Default resolver stub in the poll fixtures, now that `state=error` holds for five ticks | technical | Ruled by CTO agent, 2026-12-30: the stub must answer something decided, not an error. The CTO named `full-decided`; the plan uses `n/a reason=no-draft-light`, because `full-decided` would start the required-set dwell in default-root rows on `OPEN BLOCKED` |
| The wait's own ask answers `stalled` or `awaiting-approval` and no red `test` row exists | technical | Ruled by CTO agent, 2026-12-30: stop with the same `ready_unarmed` line as the failure scan, from one shared function - a sync would cancel a run that may only be slow, and holding would hide the state until the 90-minute cap |
| Which `test` row of the ready run counts under `--ready-run` | technical | Planner, 2026-12-30, detail of the first ruling, from the flow review: the newest own row, and only `failure` or `timed_out` is red - a red row of an earlier attempt would stop a healthy pull request |
| Also pass the flag in the required-set dwell read (`rs_vo=`), which has the same blind spot but is not named in the issue | operator (scope) | Default: left out, because the PR is scoped to the issue body and its second comment. The CTO recommends adding it (about 12 bytes per fence plus row R2b). If it stays out, a follow-up issue is owed at ship time |
