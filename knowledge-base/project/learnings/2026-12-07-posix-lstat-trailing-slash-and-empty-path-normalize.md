---
title: "POSIX lstatSync trailing-slash symlink bypass, empty-string root rewrite, and same-device st_dev test blindness"
date: 2026-12-07
category: security
module: web-platform-server
tags: [luks, readiness, symlink, lstat, cwe-59, mutation-testing, sentry]
related_issues: ["#13365"]
related_prs: ["#13701"]
---

# Learning: POSIX `lstatSync` trailing-slash symlink bypass, empty-string root rewrite, and same-device `st_dev` test blindness

## Problem

During the 10-seat review + fix-round verification of PR `#13701` (`#13365` PR-3b: in-container `/internal/readyz` LUKS enforcement for `WORKTREE_ROOT` and `$HOME/.claude`), three subtle failure classes surfaced:

1. **POSIX `lstatSync` trailing-slash symlink dereference (CWE-59):** Calling `lstatSync("/path/to/symlink/")` dereferences the symlink on Linux and reports `isSymbolicLink() === false` and `isDirectory() === true`. Passing an env path with a trailing `/` bypassed the symlink rejection guard in both device and write checks.
2. **Naive slash-strip fallback rewrites `""` to `"/"`:** Fixing #1 with `p.replace(/\/+$/, "") || "/"` turned an empty string `""` into `"/"`, causing `isDirOnSameDevice("", rootDev)` to stat `"/"` and fail open (`true`) instead of failing closed (`ENOENT` -> `false`).
3. **Same-filesystem `st_dev` test blindness:** Because every Vitest temp dir under `tmpdir()` shares the same `st_dev`, `worktrees_on_luks === false` only ever occurred when a directory was absent or a symlink (where `worktrees_writable` was also `false`). Deleting `worktrees_on_luks` / `transcripts_on_luks` from `luksOk` survived the entire test suite until an injectable `getDev` seam exercised a **writable** directory on a different `st_dev`.

## Solution

1. Guard empty input before stripping trailing slashes in `normalizeDirPath(p)`: `if (!p) return ""; return p.replace(/\/+$/, "") || "/";`, and pin both ``isDirOnSameDevice(`${sym}/`, dev) === false`` and `isDirOnSameDevice("", lstatSync("/").dev) === false`.
2. Add an optional `opts?: { getDev?: (target: string) => number | null }` test seam on `buildReadinessResponse` (mirroring `handleReadyzRequest`'s `build` seam) and assert end-to-end that a real, writable `WORKTREE_ROOT`, `$HOME/.claude`, or `$HOME/.claude/projects` with `st_dev !== workspacesDev` fails closed (`*_on_luks: false`, `*_writable: true`, `ready: false`, and emits `workspaces-luks-drift` with `reason: "worktrees_luks_not_on_luks"`).
3. Always isolate `HOME` and `WORKTREE_ROOT` under `tmpRoot` in `beforeEach` whenever a test exercises a readiness probe that creates `.readyz-probe-*` files, so test runs never touch the host user's real `~/.claude`.

## Key Insight

- **Strip trailing slashes before `lstatSync`, but guard `if (!p) return ""` first** — otherwise `|| "/"` silently turns an empty string into the root filesystem.
- **Same-`tmpdir()` tests cannot prove cross-device `st_dev` checks** — add a thin device-reader seam and test a real, writable directory with a mismatched `st_dev` so `*_on_luks` cannot be deleted without reddening the suite.
