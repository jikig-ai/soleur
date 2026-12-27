---
title: A fake that ignores argv proves only the last read, and a process clock is not a log-line clock
date: 2026-11-30
category: test-failures
module: cf-lb-overlay, ga-lb-pool-soak
tags: [review, fix-round, fakes, hcl, runbook, time-budget, gh-api]
issue: 12983
pr: 13169
---

# Learning: a fake that ignores argv proves only the last read, and a process clock is not a log-line clock

## Problem

Two fix rounds on the Cloudflare load balancer PR each found defects inside the previous round's fixes.

- The new post-create health poll was tested with a `doppler` fake that returned the same text for any argv. Ten of eleven
  mutants stayed green: wrong account, wrong pool, wrong config, one poll instead of twenty, the bearer in argv.
- A grader needed the Terraform source text because the provider emits the list as wholly unknown. Its block matcher was
  satisfied by a copy of the reviewed block inside `/* */`, so the real block could differ.
- The runbook graded "which host answered" as `sample time - process.uptime()` against the log line `origin-tls: listening`
  with a few seconds of slack. The line is written after the whole boot, so every healthy sample would match nothing and the
  runbook would order the load balancer disabled.
- A job comment said "worst case about 30 minutes" and counted only curl and sleep. Each read also runs `doppler run`, which
  retries on its own, so the job cap could cut the guided red text off.

## Solution

- The fakes now refuse any argv, URL, stdin or missing time bound other than the modelled one, record the refusal, then run
  the real step text. The row also asserts the number of sleeps. 39 mutants across both rounds are red.
- The source pin refuses any block comment or heredoc in the file, and a live second declaration is a Terraform error.
- A sample matches a start when its own start lies 0 to 60 s before the line; overlapping windows are "no measurement".
- Each read is under `timeout`, and the cap is computed from the bounded read.

## Key Insight

A fake is a guard on the caller: make it refuse everything except the call you model, or it only tests the code after the
call. And before comparing two clocks, write down which event each one starts at.

## Session Errors

1. **A fix seat stalled on a lost tool call.** Recovery: stopped it and ran its pending script by hand. **Prevention:** the
   existing liveness sweep; one-off.
2. **The `"web-1"` literal ratchet (419) reddened twice from new fixtures.** Recovery: variables in fixtures. **Prevention:**
   derive names in new fixtures; `web-hosts-generic.test.sh` already catches it.
3. **`gh issue create` was blocked twice by its hook.** Recovery: a literal `--body-file` path and a `Mandated-By:` line.
   **Prevention:** hook-enforced already.
4. **A fake that ignores argv hid ten mutants.** Recovery: strict fakes. **Prevention:** bullet in
   `risk-tier-and-fix-rounds.md`.
5. **A comment decoy satisfied a source pin.** Recovery: refuse comments and heredocs. **Prevention:** covered by the
   comment-stripping rule in the review skill; it was not applied to HCL.
6. **The runbook compared two clocks with different origins.** Recovery: asymmetric window. **Prevention:** this learning.
7. **A runbook named `POST` for a route that exports only `DELETE`.** Recovery: corrected. **Prevention:** grep the route's
   exported verbs before naming one.
8. **An assertion floor was set one too high (536 for 535).** Recovery: read the count the suite prints. **Prevention:** the
   floor check itself caught it; one-off.
9. **`gh api .../actions/jobs/<id>/logs` wrote zero lines and the grep read as "no failures".** gh refuses bytes with terminal
   escapes. Recovery: `--allow-escape-sequences`. **Prevention:** bullet in `ci-run-diagnosis.md`.
10. **Branch CI reds were left untriaged until round 2.** Recovery: compared with main; three suites are red there too (#13170,
    #12787). **Prevention:** read the failing shards right after each push.
