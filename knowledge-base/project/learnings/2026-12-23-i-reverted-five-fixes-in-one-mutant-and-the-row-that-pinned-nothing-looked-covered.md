---
title: "I reverted five fixes in one mutant, and the row that pinned nothing looked covered"
date: 2026-12-23
category: test-failures
module: apps/factory-orchestrator/infra
tags: [mutation-testing, time-anchor, terraform-apply, signals, review-rounds]
pr: 14561
issue: 14501
---

# Learning: I reverted five fixes in one mutant, and the row that pinned nothing looked covered

## Problem

`runner-apply.sh` replaces a host, then waits for a heartbeat of the new host before the older read
tokens may be revoked. The time from which a heartbeat counted (`START`) was taken before the token
mint and before the shutdown of the old server. The old server still ran for part of that window, so
its last heartbeat could count as the new host's (AP-027). ADR-352 already said that the check counts
from the apply. Four review passes missed the difference; two seats of the fifth found it.

The fix came with five new test rows. To prove them, one copy of the script had all five edits
reverted, and exactly those five rows went red. In the next panel a seat deleted one line only, the
assignment of `START`, and every row stayed green. The helper that compares times reads the `--since`
values on the output lines that match a text. With `START` empty there is no value on the probe's
line, and another line with its own time satisfied the row.

## Solution

- Take the anchor as the last step before the action that creates the new generation, after the old
  one is confirmed off. A text that asks "is a host alive from now on" gets its own time, taken when
  it is printed.
- Run one mutant per edit, and two kinds of each: the old value, and the line deleted. A batch only
  shows that every row can fail for some reason.
- A helper that skips an empty value reports "all values are good" when the producer is gone. Tie the
  assertion to the line of the consumer under test, and require a value on that line.

The stronger assertion is carried on #14501 (TDE-2), because this PR had reached its review cap. The
script fails safe in that state: the probe refuses an empty time, and nothing is revoked.

## Key Insight

A batch mutant answers "do these rows see this set of changes". It does not answer "is each change
pinned". The two answers differ exactly where a neighbour can satisfy the assertion.

## Session Errors

1. **One mutant for five edits hid a row that did not pin its edit.** Recovery: a review seat ran the single-line deletion; carried on #14501. **Prevention:** routed bullet in `work-test-harness-sharp-edges.md`.
2. **The heartbeat anchor was stamped while the replaced host still ran.** The stamp is older than this PR. Recovery: `8d59332e8e` moved it to right before the apply. **Prevention:** AP-027 states the rule; read every action between the stamp and the apply.
3. **A fix commit moved a test path through an unguarded variable, and a repo-wide ratchet went red.** Recovery: `3135a90316`. **Prevention:** already in the work skill (a file-selected suite set cannot see a repo-global ratchet); run the ratchets after every fix commit, not only the first.
4. **Two general-purpose review seats were briefed as inside the seat guard and stopped at the canary.** Recovery: resumed as `guard-scope: no` with the credential-strip prefix. **Prevention:** already in `seat-brief-base.md`; take the scope from that file.
5. **A new test row failed on correct code because its fixture listed one token, so no revoke check ran.** Recovery: the old token was added. **Prevention:** the fixture holds the state that makes the branch reachable.
6. **Rows that send SIGINT failed when the suite itself started with SIGINT ignored.** Recovery: the suite starts the wrapper with default signals. **Prevention:** a signal test sets the signal dispositions of the process it tests.
7. **`secrets-fetch.sh` reported a complete secret set as missing under load.** Its reader returned at the first match and closed the pipe. Recovery: `83e1f6271e`. **Prevention:** under `pipefail`, a reader fed by a pipe reads to the end of its input.
8. **Heavy suites hit a 570 to 580 s limit at a machine load of 34 to 56.** Recovery: re-run in the background with a 2400 s limit. **Prevention:** a timeout is "unknown", never a verdict (already in the work skill).
9. **The review ledger credited three fixes to the wrong commit.** Recovery: a correction line in the ledger. **Prevention:** take the commit from `git log -S`, not from memory.
10. **Hooks blocked a PR comment while commits were unpushed, and blocked `pgrep -f`, also inside a heredoc.** Recovery: secret scan, push, then comment; `list_runs`; prose through the Write tool. **Prevention:** already hook-enforced.

## Tags

category: test-failures
module: apps/factory-orchestrator/infra
