---
title: "None found" came from a scan that had stopped early, and the fast-path tests had no guard row
date: 2026-12-24
category: performance-issues
tags: [affected-prepass, derive-cache, absence-claims, mutation-testing, measurement, bash]
issue: 13221
pr: 14605
---

# "None found" came from a scan that had stopped early, and the fast-path tests had no guard row

## Problem

The affected pre-pass in `scripts/test-all.sh` worked out file edges in pure bash and used about 280 s of a CI job whose other steps took about 40 s. The change had to make it about three times cheaper and leave every selected suite the same, on bash 5 and on bash 3.2.57.

The speed-up itself went to plan. The mistakes were in what was claimed around it.

## What made it cheaper

- A scalar per name (`_vx_<name>`, `_fx_<key>`) replaces a scan of an array for each variable and each file already read.
- Recording a probe is append-only. The list is checked and deduplicated once, when the record is stored. The old "seen already?" test cost the whole list on every probe, and it also left probes out of a saved slice, so a record could be served after its input had changed.
- A plain string test for a literal goes in front of each costly pattern.
- `printf -v` and array splitting replace forks inside the loops.

Result: 652.0 to 209.5 CPU-seconds for one cold pass on one core (3.11 times), 6.0 times fewer instructions, and a CI ratio of about 1.9 where it was 7.2.

## Key insights

1. **"None found among N" is only as good as the exit status of the scan.** A documented limit said that no realistic ignored path was probed "among 47,067 probes". The scan piped every path into `git check-ignore --stdin`, which stops at the first path that git reads as pathspec magic ("pathspec magic not supported"): `:!x` here, and `:(exclude)x` does the same. Read the exit status; do not filter one spelling. It had printed 25 hits and died. The full scan found 50 plain paths in 38 suites. Two later readers met the same early stop. A ruling had been made on that reason, so it had to be ruled again.
2. **A fast path needs its own row for every spelling behind it.** The Guard Contract listed the new stores and lookups, so the mutation list covered those, 38 of 38. It did not list the cheap string tests in front of the patterns, and a test that is narrower than its pattern drops edges in silence. Review found that no row covered them; even after 16 rows, `$(cd -P "…")`, a spelling that 148 tracked files use (at `28d3d8c79c`), still had none.
3. **A cache key has more inputs than the files you think of.** Reviews found five: a sourced helper lib, arrays and functions exported by the caller, `BASH_COMPAT`, the tools on `PATH`, and a tool that is killed while its output is read. List them by asking of each name the code reads "who can set this?", and state as a limit what is not covered.
4. **Compare like with like when timing.** A fresh process for each slice reads the shared files again and showed 2.7 times for a true 3.1. The CPU has fast and slow cores, so runs must be pinned to the same kind. Count instructions as well: two CI readings of 1.92 and 1.97 could not show a 17% drop in instructions.

## Session Errors

1. **An absence claim taken from a scan that had failed (D24, ADR-242 limit 3).** Recovery: scan again with invalid paths removed and `-z`, then measure the effect with the paths made to appear present. **Prevention:** print the exit status and stderr of a scan next to its count, and plant one known hit at the end of its input.
2. **The cheap string tests had no row in the Guard Contract.** Recovery: rows K1 to K17, one per spelling, with one mutation per string test (nine rows: K1 to K4, K7, K9, K10, K16, K17). **Prevention:** a plan that adds a fast path lists every such test as a guard entry (added to the plan sharp edges).
3. **A review seat of type general-purpose was briefed as being inside the seat guard's scope, printed the canary and stopped.** Recovery: it ran again with `guard-scope: no` and the prefix quoted from the hook. **Prevention:** already in the review reference (the guard keys on `agent_type`); set the scope from the agent type, not from the round.
4. **The panel's scan gate was refused because of load from other sessions.** Recovery: wait for the load to drop and run it once more. **Prevention:** check `uptime` before a gate with a time limit.
5. **A hook blocked a test command because it contained a commit inside a container.** Recovery: the suites did not need the commit, so it was removed. **Prevention:** leave out steps a fixture does not need.
6. **An edited ruling row lost its `Ruled by CTO agent` start, and the ruling gate failed after the commit.** Recovery: put the note at the end of the row. **Prevention:** run the ruling gate before the commit, not after it.
7. **A row that used `declare -p` with no name failed only on bash 3.2.** Recovery: ask for each name. **Prevention:** run a new shell row in the 3.2 container before relying on it.
8. **Starting the ratchet lane, whose selection step was the slow part, preceded three restarts of the machine; the cause was not established.** Recovery: every local run was capped to one core and 1.5 GB, at most two at once. **Prevention:** cap long local runs this way from the start.
9. **From the planning phase: no complete base pass existed (639 of 891 done at the deadline), and several measurements ran longer than a minute.** Recovery: both sides were measured in full later. **Prevention:** mark a table that rests on a partial run as an estimate.

## Tags

category: performance-issues
module: scripts/test-all.sh
