---
title: A cast stub hid the new argument, and the cleanup killed its own runner
date: 2026-12-26
category: test-failures
module: apps/web-platform/test/infra/egress-chain
tags: [typescript, stub, as-never, pid-0, process-group, timeout, github-actions, ci-hang]
issue: 14571
pr: 14744
---

# Learning: a cast stub hid the new argument, and the cleanup killed its own runner

## Problem

The `session-rows` job of `egress-chain-measure.yml` ran to its 30-minute limit on every branch from 2026-12-21. The log API
answered 404, so nothing named a row, and it looked like a slow or hung test.

## Root cause

Two defects, and the second one hid the first:

1. #14324 added a first argument to the token mint. The harness stub still read the old positions. It was cast `as never`, so the
   type checker accepted it, and every egress chain failed with `mint-failed`.
2. A chain that did not start has pid 0. One row's cleanup called `process.kill(0, "SIGKILL")`. To the kernel, pid 0 is "my whole
   process group". A GitHub Actions step inherits the runner's group (read from the runner's source, not measured on the runner), so
   the kill also reached the parts that send the log and enforce the step's time limit.

## Solution

- **Make it report first.** `timeout` around the harness gives it a process group of its own, and each row prints a start line. The
  next run was red after 4 s, with rc 137 and the row's name, instead of silent for 30 minutes.
- **Remove the cast.** The stub is now an inline function that the compiler checks against the real mint. The old shape fails `tsc`.
- **Check the pid once, where the chain starts.** A live chain whose processes were not found is an error. One helper does every
  `process.kill` and refuses anything that is not above 1.

## Key Insight

**A cast on a stub turns off the one check that ties the stub to the real function.** The change that broke the harness was correct
and passed the type check. Only the cast kept that check from reaching the stub.

**A job that hits its limit with no log may have killed its own reporter.** A step limit is no defence against that, because the
process that enforces it can be in the group that died. Isolate the process first, then look for a slow row.

Smaller points, measured here:

- One `timeout` cannot end a process that sends SIGSTOP to its own group, because `timeout` is in that group and stops too. A second
  `timeout` around it can. Give the outer one the longer kill delay, or on a TERM it can kill the inner one first.
- A lookup that answers 0 for "not found" passes every test of the form "is it gone?". Refuse it where it is looked up, not in each row.

## Session Errors

1. **The stub drifted behind `as never`.** Recovery: typed stub, no cast. **Prevention:** the constitution rule added with this
   learning; `tsc` in the required `test` check then covers each stub that has no cast. Not applied, proposed only (no guardrail exists
   for the cast itself): a lint rule against `as never` on a function in test files, starting from a baseline of today's uses.
2. **A "not found" pid of 0 was used as a real pid, in a kill and in "is it gone" checks.** Recovery: the checks in `startChain` and
   `signalPid`. **Prevention:** turn a failed lookup into an error at the lookup.
3. **The ratchet lane was cut off by my own shorter `timeout`, and its re-run ended unmeasured at load 64 on 16 cores.** Recovery: one
   run on the final head with the raised limits from the lane's own hint. **Prevention:** do not wrap the lane in a second time limit,
   and use the raised limits from the start when the host is loaded.
4. **Combined shell commands were refused by hooks.** The cases were a push joined to other steps, a full-command-line process search,
   a script piped into `bash` next to unrelated text, and a PR comment holding the word "merge" while commits were unpushed. Recovery:
   one command per call, and long prose written with the Write tool. **Prevention:** already enforced by the hooks; push alone, and
   post the review evidence after the push.
5. **My first review fix added a clause that could never fire, because the only source of a skipped row already failed in CI.** Recovery:
   removed in the next commit. **Prevention:** before adding a guard for a finding, list every place that produces the value it tests.
6. **I told the user that the ratchet lane could be dropped, but the ready gate needs its receipt.** Recovery: corrected in the same
   turn. **Prevention:** read the gate's own list before offering to skip a check.
7. **My reviewer brief named the wrong signal (SIGSTOP instead of SIGKILL) for the old cleanup.** Recovery: compared with the plan and
   corrected. **Prevention:** copy facts into a brief from the plan, not from memory.
8. **One `release-fetch-preflight` run failed on HTTP 503, and `gh api` refused to print a job log without `--allow-escape-sequences`.**
   Recovery: a re-run, and the flag. **Prevention:** none needed; both name their own remedy.

## Related

- `knowledge-base/project/learnings/2026-05-12-pgid-inheritance-and-bash-trap-defer-on-foreground-commands.md`
- `knowledge-base/project/learnings/test-failures/2026-10-07-a-liveness-probe-that-only-ever-answers-gone-needs-live-and-zombie-controls.md`
