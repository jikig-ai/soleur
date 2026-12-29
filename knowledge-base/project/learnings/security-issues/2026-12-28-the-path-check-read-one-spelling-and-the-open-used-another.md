---
title: "The path check read one spelling of the path, and the open used another"
date: 2026-12-28
category: security-issues
module: web-platform
tags: [path-traversal, control-characters, symlink, check-then-use]
related_issues: [14551]
related_prs: [14839]
---

# Learning: check the exact string that is opened

## Problem

A leader run checked that its document path lies inside the workspace, then removed control characters from the path, then read the file.
The check and the read saw two different strings. The first fix added a second check after the strip, but on a value joined earlier. A
reviewer passed it with a real symlink in the test workspace.

## Solution

Strip first, join second, and then check, read and show that one value. The test creates a real symlink on disk and fails without the
check.

## Key Insight

A path check is about one string. Every change of the string after the check (strip, decode, join, normalise) makes the check about
something else. Move our own changes before the check; do not add a second check. When an outside program changes the string itself, check
every form that it can open: `isPathInWorkspace` does so for the trim in the CLI. A test with only `..` spellings misses the paths that go
through a link: put a real symlink in the fixture.

## Session Errors

1. **The first fix repaired the instance and could still be passed.** Recovery: one value for all three uses. **Prevention:** after a fix to
   a path check, list each later use of the path and name the variable it reads (added to the security review checklist).

## Tags

category: security-issues
module: web-platform
