---
title: A runbook grep over a CI log matches the step script GitHub echoes, and a fix that names a log line must be checked against the source
date: 2026-12-14
category: engineering
module: betterstack-log-query runbook / webhook-tls.test.sh / review fix rounds
tags: [runbook, github-actions, grep, review, capped-fix-round, revert-branch]
issues: ["#13782", "#14073"]
---

# Learning: a runbook grep over a CI log matches the echoed step script

## Problem

The `webhook_tls_peer_absent` runbook told the operator to prove that a `scheduled-inngest-health.yml` run reached a
connector with `gh run view <id> --log | grep -m1 -E 'Inngest healthy on attempt|liveness 200 but|/health=200|…'`.
GitHub Actions prints each step's whole `run:` script at the top of its log, and every one of those phrases is a
literal inside that script. The grep matched every run, including runs where every request got a Cloudflare 530 and no
connector took anything. The triage step "no traffic, never revert" therefore never fired, so an operator could revert
on a window with no traffic. Two review seats found it by parsing the workflow with PyYAML and grepping the `run:` body.

The round-5 fix rewrote the alternatives to need expanded values (`attempt [0-9]/3: …`). It also named the 530-only case
as `attempt [0-9]/3: liveness hook HTTP 530`, which the watchdog never prints: a 530 has no FATAL sentinel, so it is
classified `probe_unavailable` and logs `liveness probe path unavailable (HTTP 530, …`. The fix also dropped a
`\(HTTP 50[0-9]` alternative that had been safe. The capped verification seat caught both by expanding the workflow's
`echo`/`last_detail` lines by hand.

## Solution

- Every alternative requires a value the script source cannot contain: `attempt [0-9]/3: …`, `functions=[0-9]`,
  `QUIESCED since ([0-9]|unknown)`, `\(HTTP 50[0-9]`.
- The test reads the pattern from the runbook (never a copy) and asserts:
  - 0 matches over the workflow file;
  - a match on each synthesized result line a run that sent a request prints (healthy, inngest_down, cold start,
    degraded, QUIESCED, 502);
  - no match on the 530, 000 and 403 lines.
- The 530-only remedy has its own read-from-runbook grep, tested against the workflow's real 530 line, a 502, and the
  source.
- Revert-branch SHAs moved out of the tree into the PR body. A record in the tree that names the head's SHA moves the
  head it names, and the round-4 records had claimed a re-cut that had not happened yet.

## Key Insight

Two checks, one per direction:

- **A grep over a CI log is also a grep over the CI script.** Anchor every alternative on an expanded value, and test
  it for 0 matches over the workflow source.
- **A fix that names a log line is a claim about the producer.** Derive the line from the producer's `echo` or
  `printf` (with variables filled in), and add a must-match row. Memory of the shape is not enough.

Under a capped round, a one-seat verification costs about 150k tokens. Wording-only P3s after a capped round go to
tasks.md, not to another seat.

## Session Errors

1. **A PreToolUse hook blocked a Bash call while commits were unpushed.** Recovery: ran the prepush scan, pushed, and
   retried. **Prevention:** already covered (2026-12-13 learning, item 2). Push in a call of its own before anything
   else.
2. **A nested heredoc's inner `PY` terminator closed the outer `<<'PY'`.** Recovery: distinct delimiters
   (`PYEOF`, `ROWEOF`). **Prevention:** never reuse a heredoc delimiter at two nesting levels. Name the outer one
   `PYEOF` by default.
3. **The pre-push ratchet lane aborted three times** with `budget-exceeded` from 900 s member timeouts at load 14-21.
   The killed member's log showed cascading `No such file` FAILs. Recovery: ran each member alone (kb-consumers 32/32
   in 605 s). **Prevention:** read a timed-out member's log as NOT a verdict and rerun it alone. Tracked as a comment
   on #11166.
4. **The grep-q-pipe-guard comment text "rows stub doppler" made the guard see a self-stub.** Recovery: reworded it.
   **Prevention:** in that test file, never write `stub <verb>` in a comment. Say "replace … with a double".
5. **`workflow-consumer-suites.sh --changed-from origin/main` failed with `changed-list-unreadable`.** Recovery: used
   `--base origin/main`. **Prevention:** `--changed-from` takes a file. Noted on #11166.
6. **terraform-target-parity M15d timed out at bun's 5 s default under load.** Recovery: `--timeout 60000`.
   **Prevention:** pass `--timeout 60000` to that 960 KB suite on a loaded host.
7. **Records claimed the revert branch was "re-cut on the final head after round 4" when it was not.** Recovery: the
   records now describe the rehearsal, the SHA lives in the PR body, and tasks.md 6.1 makes the re-cut a blocking
   pre-ready step. **Prevention:** write delivery claims only after the act. Keep any SHA that names the head out of the
   tree.
8. **The round-5 fix named `liveness hook HTTP 530`, a line the watchdog never prints.** Recovery: round 6 points at
   the real line, with a test row. **Prevention:** derive every log-line claim from the producer source, and pin it
   with a must-match row against an expanded copy of that line.
9. **Round 5 dropped a safe alternative (`\(HTTP 50[0-9]`).** Recovery: restored in round 6. **Prevention:** when
   rewriting a pattern, keep each existing alternative that already scores 0 on the source unless a finding names it.
10. **A sed adding "superseded … 61 and 67" broke grammar where the sentence wrapped** ("addendum …; 61 and 67 of
    `file`"). Recovery: a python multi-line regex. **Prevention:** edit wrapped prose with a multi-line regex, then
    read every changed line back.
11. **Changing the verify script's re-bake command broke infradir T1c, which pins its text.** Recovery: updated the pin.
    **Prevention:** after editing an `::error::` line, grep the tests for its old text. The suite run caught it.
12. **A round-4 exempt row in grep-q-pipe-guard left a kb-consumers baseline row stale** (b1). Recovery: regenerated
    the baseline (one row). **Prevention:** after editing that guard's PRODUCER_JOIN rows, run
    test-affected-kb-consumers.
13. **A trailer commit was emitted after an unverified fix commit**, so its range covered round 6 before round 6 was
    verified. Recovery: round 6 got its own seat and trailer. **Prevention:** emit a round's trailer before committing
    the next round's fixes.
14. **17 automatic compactions in one session.** Recovery: none mid-pipeline. **Prevention:** start a fresh session at
    the next phase boundary (resume prompt).

## Tags
category: engineering
module: betterstack-log-query runbook / review fix rounds
