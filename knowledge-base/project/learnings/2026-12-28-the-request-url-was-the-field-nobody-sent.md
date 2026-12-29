---
title: "The request URL was the field nobody sent"
date: 2026-12-28
category: security-issues
module: worktree-flush
tags:
  - sentry
  - breadcrumbs
  - privacy
  - review
  - local-machine
---

# Learning: the request URL was the field nobody sent

## Problem

The read-only count of unsaved workspace copies (#12870, PR #14870) must not put a workspace id into Sentry. Every call that reports an error was written with that in mind, and 13 review seats checked those calls. The ids still got out: the count asks Supabase who owns a workspace with a GET request, the id is in the query of its URL, and the Sentry SDK keeps the URL of each outgoing request as a breadcrumb. Any later event of the process carries those breadcrumbs.

No line of the diff sends the id. It was found by the CLO agent, which compared the text of the Article 30 register with what the process can send, instead of reading the calls in the diff.

## Solution

- An event processor on Sentry's global scope deletes the breadcrumbs of every event of this process. It is installed before `main` runs.
- The test uses the real SDK with a `beforeSend` that records the event. A mocked SDK has no breadcrumbs, so it could not have failed. The test fails without the processor.
- Traces are a separate way out. By the SDK's source, a client request without a parent span is not sampled, so this process sends none. That was read, not measured.

## Key Insight

A review of what the code sends does not cover what the SDK adds. List the fields that the reporter fills by itself (breadcrumbs, request, spans, server name, local variables), and ask for each which identifier of this process can be in it. An id in a request URL is the usual case.

## Session Errors

1. **13 review seats missed the ids in the breadcrumbs.** Recovery: event processor and a test with the real SDK. **Prevention:** a bullet in `security-sentinel.md` on fields that the SDK adds.
2. **The desktop stopped twice while sessions ran heavy jobs.** The kernel killed one process of another session for lack of memory. The compositor's user service has `OOMPolicy=stop` and all terminals run in its cgroup, so systemd then stopped all of them. Recovery: each heavy job of this session ran in its own `systemd-run --user --scope` with `MemoryMax`, no swap, and a check of free memory before the start. **Prevention:** the same for any job over about 2 GB. The setting itself is the owner's decision.
3. **My local list of CI's lints was copied by hand and lacked 14 of them.** One of the 14 (`lint-shell-capture-exit`) then found a defect in my change. Recovery: ran all of them. **Prevention:** take the list from `.github/workflows/ci.yml` each time.
4. **The scan gate ran at low CPU priority, where its limit of 30 s per file cannot be met.** Recovery: normal priority; under load of 20 to 60 it still refused for three large files, and the CTO ruled on it. **Prevention:** never lower the priority of a job with a time limit of its own. The limit is #13222 and #13681.
5. **The control of the new Sentry test was wrong.** The processor stays on the global scope between tests, so a second event could not show the breadcrumb. Recovery: the control reads the isolation scope instead. **Prevention:** let a control read the state before the thing under test, not after it.
6. **Two `mktemp` calls used a literal `/tmp`, and a search under `set -e` had no guard.** Recovery: `${TMPDIR:-/tmp}` and `|| true`. **Prevention:** both are covered by CI lints (`lint-bot-statuses`, `lint-shell-capture-exit`); see 3.
7. **A mutation suite hit its limit of 25 minutes under load.** It left its scratch folder in the worktree, removed since. **Prevention:** none new; CI runs it on an idle machine.
8. **Helper scripts kept in `/tmp` were lost at the reboot.** Recovery: written again in `.soleur/runs/` of the worktree, which is git-ignored and on disk. **Prevention:** keep there whatever a session of several days needs.

## Tags

category: security-issues
module: worktree-flush
