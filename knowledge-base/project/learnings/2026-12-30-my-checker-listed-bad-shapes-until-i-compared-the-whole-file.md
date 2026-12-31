---
title: My checker listed bad shapes until I compared the whole file
date: 2026-12-30
category: test-failures
module: plugins/soleur/test/scheduled-egress-injector-watch.test.sh
issue: 14995
pr: 15034
tags: [workflow-guard, sentry-monitor, mutation-test, runbook]
---

# Learning: my checker listed bad shapes until I compared the whole file

## Problem

A daily workflow writes one word (`finding`, `clear` or `unmeasured`), and a second job turns `clear` into an `ok` check-in on a
Sentry monitor. The only dangerous mistake is a false `ok`, so the test checked the two heartbeat jobs for the shapes I could think of.

The review then wrote four more: a default word written before the script, an `EXIT` trap that writes it afterwards, `BASH_ENV` in the
job, and a second check-in with a fixed `ok`. Each one passed the test. Adding a rule for each would have left the next one open.

## Solution

Compare the parsed workflow with one expected document. Every key that is not in it is an error with its path. Only four things may
change alone: the workflow's name, the commit of a pinned action, comments, and the scanner pin (which has its own check).
One row for each escape stays, and each row names the error it expects.

Two gaps were left even then, and a second review found them:

- PyYAML keeps the last of two equal keys and says nothing, so a wrong first `status:` was invisible. The loader now refuses duplicates.
  It also reads the key `on` as a boolean, so `"on":` next to `on:` looked like two different keys.
- Two older self-tests (`issues: write`, `id-token: write`) only asked "was it rejected?". Their `sed` also cut a header comment in two,
  so the copy was invalid YAML and was rejected for that. They stayed green with the permission rule removed.

## Key Insight

For one small file that the repository owns, ask "is this still the file I approved?", not "does it hold a shape I know is bad?".
And a mutation row that accepts any rejection tests the parser: assert the error by name.

## Session Errors

1. **The runbook said a script "only reads", and the script writes.** I named `sentry-monitors-audit.sh` as a safe way to look at muted
   monitors. Its third gate posts a test release to the live organization. My repair was wrong too: it sent the reader to the log of the apply run,
   and the script writes that section to a report file which the workflow never prints. — Recovery: the runbook links a GET that another
   runbook already uses. — **Prevention:** before a runbook calls a command read-only, grep that script for POST, PUT and DELETE; before it
   names a place to read a line, follow the line from the `echo` to that place.
2. **Two self-tests were red for the wrong reason.** — Recovery: they now assert `permissions.<scope>: not expected`. — **Prevention:**
   every mutation row names its expected error (already in the review skill).
3. **The first checker listed shapes.** — Recovery: whole-document compare. — **Prevention:** the insight above.
4. **The probe's first version departed from two rulings** (a wrong exit code, a message without a next step). — Recovery: sent back
   before the commit. — **Prevention:** compare the state table with the ruling row by row before the suites run.
5. **The scan gate died twice for outside reasons:** once on my own 170 s limit, once refused under load. — Recovery: a 580 s limit and
   the one rerun its message allows. — **Prevention:** give that gate 580 s from the start.
6. **A mutation batch was void** because two runs shared one scratch tree. — Recovery: rerun one at a time. — **Prevention:** one scratch
   tree for each run.
7. **`gh api .../logs` printed nothing** until `--allow-escape-sequences` was added. — Recovery: the flag. — **Prevention:** an empty log
   is a failed read, not an empty log.
8. **A suite that could not run here was red in CI.** A privacy plugin refuses `test-argv-bearer-sweep.sh` on this machine, so I left it to CI. A draft
   skips that shard, so the red came only after "ready": the probe used a shortened marker name, hid the stderr of its `curl`, and was in neither
   manifest. — Recovery: all three fixed. — **Prevention:** read the rules of a suite that cannot run here before leaving it to CI; a new probe with
   a credentialed `curl` needs its full file name as marker, no `2>/dev/null`, and a row in both manifests of that sweep.
9. **Liveness sweeps of the review seats ran with their output hidden**, so they prove nothing. — Recovery: every seat's findings file was
   read. — **Prevention:** do not send a check's output to `/dev/null`.

10. **I posted a closing keyword by accident.** The body said that the probe "closes" the tracker, followed by its number, and GitHub linked it.
   The scanner had printed the line, but the edit ran in the same command. — Recovery: reworded, link read back as empty. — **Prevention:** run
   the scan alone and edit only on empty output.

## Tags

category: test-failures
module: scheduled-egress-injector-watch
