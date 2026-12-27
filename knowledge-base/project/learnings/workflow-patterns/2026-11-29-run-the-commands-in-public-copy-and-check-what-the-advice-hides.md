---
title: Run the commands in public copy, and check what its advice hides
date: 2026-11-29
category: workflow-patterns
module: marketing-distribution
tags: [content, social, fact-check, gh, stderr, review]
related:
  - workflow-issues/2026-11-28-a-cli-hint-on-stderr-switched-off-every-open-arm-of-the-merge-poll.md
---

# Learning: run the commands in public copy, and check what its advice hides

## Problem

PR #13164 drafted a developer PSA from the brief in #13130. The brief was written the same day as the incident, by the
author of the fix, and was still wrong in four places. The hint prints only when gh detects an AI agent. It dates from
2.105.0, not 2.106.0. Five commands print it, not three, and two of them print it after the real output. "Three of four
branches stopped" did not match the poll at the parent of the fix.

The review then found two more defects, and its own fix round added a third:

- "Send stderr to a file and open it only when the command fails" makes a reader discard gh's login warnings, which gh
  2.104.0 to 2.106.0 print to stderr "even when the command succeeds" (`printAuthWarnings`, cli/cli
  `internal/ghcmd/cmd.go`). The word "only" came from the brief, which took it from the fix.
- "Branch" meant an if-branch to us and a git branch to a reader of a post about pull requests.
- The fix round replaced `gh pr view 123` with `gh pr view <open PR>`. Pasted into bash, that is a syntax error.

## Solution

- Every claim in the brief went through the fact-checker before drafting, and the corrections were posted on the issue.
- The advice now says "open it when the command fails", and the long-form post adds "keep or log it on success too".
- The command is runnable again (`bash -n` rc 0), with "on an open PR" in prose beside it.

## Key Insight

Public copy has three surfaces no format check reads: a claim, a command and an advice. Check each with its own tool.
Run a fact-check on the claim even when the brief is ours. Run `bash -n` on every command, again after every edit. For
the advice, ask what else travels on the channel it tells the reader to ignore.

## Session Errors

1. **The brief's four wrong claims were inherited.** Recovery: fact-checker plus a source read of three gh releases.
   **Prevention:** fact-check a brief's claims before drafting, whoever wrote it; our own brief is not a source.
2. **The fix round broke a pasted command.** Recovery: restored a runnable form. **Prevention:** run `bash -n` on each
   command in a social post after every edit; write a placeholder as a runnable value with the caveat in prose.
3. **The advice hid login warnings.** Recovery: dropped "only" and added the success case. **Prevention:** before
   publishing "ignore this stream", grep the tool's source for what else it writes there.
4. **Operator constraints were copied verbatim into committed files in a public repo**, including the existence of a
   private advisory. No content or identifier was disclosed. Recovery: trimmed before the squash. **Prevention:** in
   `session-state.md` and `tasks.md` write only the constraints the work needs, never one about private material.
5. **The promotion control was called with the wrong argument** and printed `false` for an armed file. Recovery: pass
   the raw file. **Prevention:** keep a positive control whose expected value is the opposite of the subject's.
6. **The affected gate outlived the 600 s foreground limit.** Recovery: moved to the background, rc 0.
   **Prevention:** start it in the background.

## Tags

category: workflow-patterns
module: marketing-distribution
