---
title: A new marker was red only in a suite I had not picked, and a reviewer left a file at a fixed /tmp path
date: 2026-12-24
category: workflow-patterns
tags: [markers, telemetry, test-selection, review-agents, tmp]
issue: 14608
pr: 14610
---

# A new marker was red only in a suite I had not picked, and a reviewer left a file at a fixed /tmp path

## Problem

Two failures in the fix for the hosted worktree outage (PR #14610) had nothing to do with the fix itself.

1. CI's `test-webplat` job went red after the related suites had passed locally. An early version of the change (branch commit `9a911ba1fa`) printed a new line, `SOLEUR_CLAUDE_TMP skipped …`, from `worktree-manager.sh`. A `SOLEUR_*` marker that a script below `plugins/soleur/skills/*/scripts/` prints, or that a `SKILL.md` names in a covered domain, must match `MARKER_RE` in `apps/web-platform/server/git-lock-marker-telemetry.ts`, and `apps/web-platform/test/git-lock-marker-telemetry.test.ts` checks that. The test names `worktree-manager.sh` in its comments, so a search of `apps/web-platform/test` for the changed file would have found it. The pick had not searched that folder. The same miss is recorded in [2026-10-07](2026-10-07-a-guard-pr-added-an-unregistered-marker-and-resumed-fix-agents-stalled-on-a-status-line.md).
2. `apps/web-platform/test/git-auth.test.ts` failed locally on unchanged code. The test uses `cwd: "/tmp/x"` and expects no such path. A review agent had written its notes to `/tmp/x`.

## Solution

1. The line was a note for a person, not a signal, so it became plain text without the prefix.
2. The file was moved away, and all 84 tests passed again.

## Prevention

- Before adding a new `SOLEUR_*` marker, decide whether the server must recognise it. If yes, add it to `MARKER_RE` in the same commit. If no, do not use the prefix. In both cases run `git-lock-marker-telemetry.test.ts`.
- When briefing a review agent, add a line that scratch files go below a folder it allocated, never at a fixed path such as `/tmp/x`. The base brief (`plugins/soleur/skills/review/references/seat-brief-base.md`) does not say this, so it has to be added each time.
- When a test fails on code the change did not touch, look for a leftover file at a path the test hard-codes before suspecting the change.

See also: `knowledge-base/project/learnings/test-failures/2026-12-26-a-suite-inherited-the-scripts-fixed-tmp-default-and-raced-its-own-copy.md` (the same fixed-path fault inside one suite).
