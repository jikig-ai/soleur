---
title: A review seat's harness stubbed only terraform and reached the host's prd Doppler
date: 2026-12-09
category: security-issues
module: plugins/soleur/hooks/review-seat-guard.sh (ADR-339), the session's loaded plugin root, tests/scripts/lib/jump-holder-gate.sh (live-read path), review seat briefs
tags: [review, seat, doppler, credential, stub, plugin-root, hooks, seat-guard, canary, J-a, "#12867"]
issue: "#12867"
pr: "#13684"
---

# Learning: a terraform-only stub let a review seat reach prd Doppler, because the seat guard was not loaded

## Problem

In fix round 4 of the J-a run (`run_id feat-one-shot-12867-jump-a-20261207T160016Z`, PR #13684), the security seat
built its own mutant harness. It stubbed `terraform` and drove the gate library down its live-read branch. That branch
reads an API token from the Doppler `prd_terraform` config. With no `doppler` stub on PATH, the host's real `doppler`
CLI ran a `secrets get` for that token. The seat reports that the value stayed in a local variable and was not printed or
written, and that it cannot tell whether the read succeeded. The brief said "No SSH, no doppler"; the prohibition did not
stop an indirect call.

The secret is named here by its config only (`prd_terraform`). No value appears in this file, and none should be added.

## Root cause

The ADR-339 credential-strip guard (`plugins/soleur/hooks/review-seat-guard.sh`) would have denied every one of that
seat's unprefixed Bash calls, including the one that reached `doppler`. It was not registered in the session.

Measured on 2026-12-10:

- This machine loads the plugin from the main checkout: `~/.claude/plugins/known_marketplaces.json` names `soleur` as a
  `directory` source at the main checkout, and every skill's base directory in the session resolved there.
- The main checkout's reflog shows HEAD detached at `bb03ea88ad` from 2026-12-03 14:56 +0100 until a `pull --ff-only` at
  2026-12-10 11:26 +0100.
- The guard and its `hooks/hooks.json` registration landed in `6997bac492` (#13391, 2026-12-04T03:12:00Z).
  `git merge-base --is-ancestor 6997bac492 bb03ea88ad` is false, and
  `git show bb03ea88ad:plugins/soleur/hooks/hooks.json | grep -c review-seat-guard` prints `0`.

So the J-a run's seats ran with no credential-strip guard registered. Claude Code registers plugin hooks when the
session loads the plugin; a later pull reaches a running session only through `/reload-plugins` or a new session. The
terraform-only stub was the trigger; a stale plugin root was the cause.

## Solution

This PR makes "a review seat would run without the guard" loud, whatever the cause (a stale root, a root pulled after
session start, the kill switch, or a harness that sends no `agent_type`):

- `plugins/soleur/skills/review/scripts/seat-guard-preflight.sh` checks, before any seat spawn batch, that the loaded
  root's `hooks/hooks.json` registers `review-seat-guard.sh` as a Bash `PreToolUse` hook, that the script is present,
  and that the root registers every `(event, script)` pair `origin/main` registers. It prints `SEAT_GUARD_INACTIVE` and
  exits 1 otherwise. In this repository the lead runs `origin/main`'s copy, never the worktree copy.
- The preflight reads files, so it cannot see a root pulled after session start. The run-time check is the canary
  probe: one in-scope seat runs an unprefixed `echo SEAT_GUARD_CANARY` first, and
  `seat-stop-classify.sh --canary` reads its transcript (never its reply). Only `CANARY denied` lets the panel spawn;
  every panel seat repeats the canary as a backstop (`references/seat-brief-base.md`, item 1).
- On either signal the review aborts with `REVIEW verdict=aborted reason=seat-guard-inactive` and tells the operator to
  run `/reload-plugins`.
- After an abort, seat transcripts are read only through `seat-stop-classify.sh --cred-reach`, which prints tool-use
  ids, verbs and path classes it observed, or `not-observed bash-calls=<n>` when it saw none, never command text or
  results: a transcript like this one can hold the secret value. It never prints a clearance: a static read cannot prove
  a command read-only, so `not-observed` means reach cannot be excluded.

Honest scope: nothing in this PR protects a session whose loaded plugin root is OLDER than this PR, because that root
has neither the preflight nor the skill text that runs it. Detection starts at this commit.

## Key Insight

A guard you did not check is running is a guard you do not have. "Stub the CLI you think the code calls" is a
denylist, and this repo has measured that denylists miss indirect calls; the guard was the control that did not depend
on the seat's memory, and nothing checked it was loaded.

## Prevention

The condition itself, a plugin root left behind `origin/main`, is not prevented here. The follow-up is the
plugin-root freshness gate (the `go-plugin-root-freshness-gate` and `r13808-plugin-root-lag-in-run-health`
proposals), tracked by the issue this PR files for it.

## Session Errors

1. A prd secret read by a review seat (J-a fix round 4, security seat). **Prevention:** the seat-guard preflight and
   canary probe above; the credential-reach procedure in the review skill's `risk-tier-and-fix-rounds.md` §Briefing.
