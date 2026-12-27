---
title: "A gate that trusts a log reader must ask what the reader leaves out"
date: 2026-12-26
category: logic-errors
module: jump-flip-preflight
tags: [preflight, false-ok, log-reader, better-stack, test-fixtures, mutation-testing, github-api]
related_issues: [14586, 12867]
related_prs: [14766]
---

# Learning: A gate that trusts a log reader must ask what the reader leaves out

## Problem

`scripts/jump-flip-preflight.sh` decides from logs whether the jump may move to the bastion. A wrong `ok` is the
harmful result. PR #14766 narrowed `it_dr2` to one boot of the bastion. That change, and then its fix, each left a
way to read `ok` that no test showed. Reviewers found all three:

1. The read started at the first recorded arm run, so jump use between the boot and that run was never looked at.
2. `scripts/bastion-jump-log-read.sh`, called without `--until`, leaves out a start line newer than every other
   line. For up to an hour after a reboot the old boot read as the live one.
3. The reader's verdict line says how far the log is proven (`until=`). The gate ignored it, so a log that stopped
   during the arm run still read `ok`.

## Solution

- Read from one second after the live boot's start line, and look separately at the lines up to it (a boot can post
  lines before its start line).
- Pass an end past now when the question is "which boot is live".
- Refuse as `unverified` when the proven end is before the last arm run's end, before any other verdict is given.

## Key Insight

A script that calls a reader inherits what the reader does not print. Before writing the check, list three things:

- **what the reader drops** and under which arguments (here: a newest start line, only without an end);
- **every field of its verdict line**, each either used or named in the header as not used;
- **the edges of the window**: what can happen before its start, after its end, and while the log is still arriving.

A test stub hides all three, because it prints what the author expected. Make the stub differ on the argument the
gate depends on (here it answers without the newest start line unless the end is past the suite's clock).

## Session Errors

1. **Three wrong-`ok` paths in one function, the second and third found only after the first was fixed.** — Recovery:
   two fix rounds and a verification pass. — **Prevention:** make the three lists above before the first edit.
2. **New test rows edited a fixture file that did not exist, and one row passed for the wrong reason.** The fixture
   name turns `T` and `Z` into `_`. — Recovery: one helper (`jl()`) builds the name; the row also asserts the
   evidence text. — **Prevention:** build a fixture path with one helper, and assert the evidence next to the result.
3. **A mutant looked like a survivor because it ran against a row that replaces the fixture it depends on.** —
   Recovery: ran it against a row with the base fixture; two rows went red. — **Prevention:** before calling a mutant
   a survivor, check that the aimed row reaches the mutated line.
4. **A push gate refused commands that did not merge anything.** `.claude/hooks/ship-unpushed-commits-gate.sh` treats
   shell text it cannot parse as a possible merge while commits are unpushed. — Recovery: ran the steps apart. —
   **Prevention:** after a commit, run the secret scan alone, then `git push` alone, then everything else.
5. **`scripts/guard-vacuity-floor.test.sh` timed out twice, and the full preflight suite was stopped after ten
   minutes, on a loaded machine.** Neither is a pass. — Recovery: ran the affected sections apart; CI runs both in
   full. — **Prevention:** on a contended machine run sections, and read the full result from CI on the ready PR.
6. **The log reader answered `no-verdict reason=query-failed`** because it ran without its credentials. — Recovery:
   ran it under `doppler run -p soleur -c prd_terraform`. — **Prevention:** the command is in the header of
   `scripts/jump-flip-preflight.sh`; use it from there.
7. **A baseline assertion count was looked for in CI logs and not found.** — Recovery: the floor (752) was read from
   the test file; the printed total is checked on the ready PR. — **Prevention:** heavy shards do not run on a draft
   PR, so read totals only after it is marked ready.

## Routing

The insight belongs in the plan skill's sharp edges as one line: "When a gate reads another script's verdict, list
what that script leaves out, every verdict field, and the window's edges." It is not applied in PR #14766: a change
under `plugins/` starts a plugin release, which this run was not cleared to do.
