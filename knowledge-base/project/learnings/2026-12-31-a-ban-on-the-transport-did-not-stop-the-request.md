---
title: A ban on the transport did not stop the request, and the switch that did changed an answer
date: 2026-12-31
category: security-issues
module: apps/web-platform/server/host-git.ts
tags: [git, promisor, bundle-uri, lazy-fetch, flaky-test, review]
refs: ["#15052", "#12668", "#14988", "#15053", "#15057"]
---

# Learning: A ban on the transport did not stop the request, and the switch that did changed an answer

## Problem

`push-branch-pinned.test.ts` failed at random, three times in CI. Two of those were in the merge queue, one on another PR (#15038). The server ran `cat-file -e` for an absent commit with `GIT_ALLOW_PROTOCOL=none`. The workspace config named a promisor remote, so git started a fetch child. The child refused the transport and exited, and git sometimes ended with SIGPIPE before it could exit with 128. The caller needs a numeric exit code, so it reported the wrong error.

## Solution

`GIT_NO_LAZY_FETCH=1` on calls that may use no transport, so that git starts no child. Review then found two things that the one-line fix had missed:

1. **The ban was weaker than its comment said.** A fetch reads `fetch.bundleURI` from the repo config and downloads it before the transport check. Whether the ban stops that download depends on curl (measured): with 8.23 it did not, with 8.5 and 8.14 it did. A direct call with an empty protocol list gave error 43 on 8.23 and 8.5, and only 8.23 then went on. An empty `-c fetch.bundleURI=` closes that on every arm.
2. **The variable changed an answer that other code reads.** For a tag in a promisor pack whose commit is missing, `rev-parse` went from exit 128 to exit 1. The save read exit 1 as "not a commit, nothing to rescue" and replaced the store's tag. The save now fetches the tag again with `--refetch`.

## Key Insight

- A setting that forbids a transport says nothing about what git does before it picks one. To claim that a call makes no request, count the requests at a listener.
- When a flag is added to a shared call, list the callers that branch on the exit code and run each on the state that the flag changes.
- "Fail closed" is not finished until someone asks whether the failure ever ends. Here every later save of the workspace would have failed, while the store still held the missing commit.
- A comment that says "closed, measured on version X" ages with the tool. Newer git runs hooks from the config, which the old `core.hooksPath` measurement never covered (#15057).

## Session Errors

1. **A reversed ruling was not recorded.** An earlier review had decided against the variable. The first commit used it without saying so. Recovery: a dated ADR-050 addendum that names what it replaces. **Prevention:** before you add a flag to shared hardening, search the ADR and the archived `decision-challenges.md` files for its name.
2. **A race was treated as a rare flake.** The first red was rerun, the second one ejected the PR from the merge queue. Recovery: #15052 lands first. **Prevention:** when the log shows a race in code on main, land the fix before the rerun.
3. **A control could pass without testing anything.** With an https proxy set in the shell, the listener never saw the request, and the check read that as "an old git". Recovery: the probe asks raw git and throws when the listener is not reached. **Prevention:** a capability probe needs its own proof of life.
4. **A control passed here and failed on its first CI run.** It relied on the ban not stopping the download, which holds for the curl on the author's machine only. A draft PR skips the test shards, so CI showed it only when the PR was marked ready. Recovery: the control allows http by name. **Prevention:** a control must switch off every protection it does not test, also one that seems to have no effect.
5. **The first listener measurements were not valid.** A plain-http listener cannot show anything on an arm that allows only https. Recovery: a TLS listener. **Prevention:** check that the unprotected call reaches the listener before you read a zero.

## Tags

category: security-issues
module: apps/web-platform/server/host-git.ts
