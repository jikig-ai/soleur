---
title: Eight review rounds, and the loop had no total cap
date: 2026-12-03
category: workflow-issues
module: plugins/soleur/skills/review
tags: [review, fix-rounds, budget, tmpfs, semgrep, merge-conflict]
issues: ["#13387", "#13488", "#13458"]
---

# Learning: Eight review rounds, and the loop had no total cap

## Problem

PR #13387 ran eight review rounds and 128 reviewer seats. The operator asked whether anything bounds this. Nothing
did: the review skill caps TARGETED rounds at two, then escalates to the full panel, and after that panel the
targeted counter starts again. `pipeline-tally.sh` enforces caps only when `--max-*` is passed, and one-shot passes
none by default.

The last two rounds were driven mostly by P3s. Round 8's verification had zero P1/P2 from 15 seats; fixing its
P3s would have been a third targeted round and forced another full panel.

## Solution

- Closed the review at zero unresolved P1/P2 and filed the P3s (#13486, #13487, comments on #13456) instead of
  opening round 9.
- Armed caps on the running ledger: `plugins/soleur/scripts/pipeline-tally.sh init --max-fix-rounds 5 --max-seats 150` (merges caps into
  an existing ledger; prints `armed: cap:...`).
- Filed #13488 for default caps and an explicit "a P3-only verification closes the review" rule.

## Key Insight

The review gate's exit condition is `unresolved-P1-P2=0`, not "no findings". A verification round with only P3s
is a pass: file them. Treating P3s as fix-round triggers is what turns the cap-two escalation into a loop, because
every escalated panel finds a fresh crop of P3s on the code the previous round touched.

## Session Errors

1. **semgrep-core SIGKILLed (-9) in the review scan gate.** Stale scratch folders from other sessions held 12 GB on
   the /tmp tmpfs, and tmpfs pages are charged to the `soleur-agents.slice` cgroup, so the slice sat near
   `memory.high`. Recovery: deleted the stale folders (operator-approved), gate passed. **Prevention:** when the
   scan gate refuses with semgrep exit -9, check `df -h /tmp` and
   `systemctl --user show soleur-agents.slice -p MemoryCurrent -p MemoryHigh` before retrying. Delete another
   session's scratch folder only with the operator's approval and after checking no live session owns it.
2. **`rm -rf` on an absolute /tmp path blocked by the harness.** Recovery: the operator-approved delete above.
   **Prevention:** treat the block as a prompt to confirm the target and the approval, not as a spelling to work
   around.
3. **Parallel vitest runs OOM.** Recovery: serialize behind a `flock` with `--maxWorkers=1`. **Prevention:**
   brief every fix unit with one session lock file and the exact command,
   `flock <session-scratchpad>/vitest.lock npx vitest run --maxWorkers=1 <files>` (run from `apps/web-platform`).
4. **The review loop had no total cap (8 rounds, 128 seats).** Recovery: closed at zero P1/P2, filed P3s, armed
   caps. **Prevention:** #13488 (default caps; P3-only verification closes).
5. **A runbook section for a retirement nobody plans drew P2s in rounds 6, 7 and 8.** Recovery: cut to the
   invariant and a pointer to #13458, with the gathered facts moved onto that issue. **Prevention:** the
   2026-11-27 learning (a procedure written for a future PR draws every finding) already states the class fix;
   apply it at the first P2 on such prose, not the third.
6. **Two rulings prescribed behaviour I had not checked.** R8-6 said link to `/` (which redirects a signed-out
   visitor to `/login`, the hop the ruling removed); R8-2's first row expected a hidden-merge deny where the
   joined text has no hidden merge. The fix units caught both. **Prevention:** when writing a ruling that names a
   concrete target (a URL, an expected verdict), run the one command that shows what it does before dispatching.
7. **Round 7 left two repo-reading suites unregistered in `apps/web-platform/test/repo-wide-suites.ts`.** A round-8
   unit's local run of the containment guard caught it. **Prevention:** run
   `apps/web-platform/test/repo-wide-containment.test.ts` whenever a fix adds a
   `join(..., "..", "..")` or a `knowledge-base/` read to an app test.
8. **The PR went DIRTY (conflict with `main`) and stayed so through QA**, which suppresses every
   `pull_request`-triggered check, so the check list showed 5-6 green entries. Recovery: merged `origin/main`,
   resolved, pushed. **Prevention:** read `gh pr view --json mergeStateStatus` after every push, not only at
   review start; a short check list is a mergeability symptom before it is a CI one.
9. **A concurrent PR raised the same `BASELINE_DECLARED_PROBES` to 105.** Recovery: kept both comment entries,
   set 106, ran the suite (179/179). **Prevention:** none needed; the merge conflict is the signal.
10. **The QA runner named two suites at wrong paths** (`completion-floor.test.sh`, `hook-input-contract.test.sh`).
    The real paths are `plugins/soleur/scripts/completion-floor.test.sh` and
    `.claude/hooks/hook-input-contract.test.sh`. Recovery: `git ls-files | grep` before writing the runner. **Prevention:** resolve suite paths from
    `git ls-files`, never from memory.
11. **Forwarded:** the first push of the deepen commit was rejected (retry succeeded); gitleaks timed out on a
    combined add+commit (split the calls); Python replace scripts hit assertion mismatches and a duplicated Guard 6
    block was removed. **Prevention:** one-off; split add and commit when gitleaks is slow.
12. **`gh issue create` and `pgrep -f` hook blocks.** Recovery: literal `--body-file` written in a separate step;
    `pgrep <name>`. **Prevention:** hook-enforced.

## Tags

category: workflow-issues
module: plugins/soleur/skills/review
