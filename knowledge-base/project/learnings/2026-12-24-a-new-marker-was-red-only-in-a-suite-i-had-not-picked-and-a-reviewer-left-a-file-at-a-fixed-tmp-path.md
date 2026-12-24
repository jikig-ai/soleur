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

1. CI's `test-webplat` job went red after the related suites had passed locally. The change printed a new line, `SOLEUR_CLAUDE_TMP skipped …`, from `worktree-manager.sh`. Every `SOLEUR_*` marker that a plugin script or a `SKILL.md` prints must match `MARKER_RE` in `apps/web-platform/server/git-lock-marker-telemetry.ts`, and `apps/web-platform/test/git-lock-marker-telemetry.test.ts` checks that for the whole repository. That test names no file of the change, so picking suites by file reference missed it.
2. `apps/web-platform/test/git-auth.test.ts` failed locally on unchanged code. The test uses `cwd: "/tmp/x"` and expects no such path. A review agent had written its notes to `/tmp/x`.

## Solution

1. The line was a note for a person, not a signal, so it became plain text without the prefix.
2. The file was moved away, and all 84 tests passed again.

## Prevention

- Before printing a new `SOLEUR_*` line, decide whether the server must recognise it. If yes, add it to `MARKER_RE` in the same commit. If no, do not use the prefix. In both cases run `git-lock-marker-telemetry.test.ts`.
- Every brief for a review agent says: write only below your own `mktemp -d` folder, never to a fixed path such as `/tmp/x`.
- When a test fails on code the change did not touch, look for a leftover file at a path the test hard-codes before suspecting the change.
