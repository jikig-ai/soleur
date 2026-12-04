---
title: A smaller margin makes the timer keys the model never read load-bearing
date: 2026-12-04
category: test-failures
module: apps/web-platform/infra (bastion.test.sh hb_render_ok, uptime-alerts.tf heartbeat)
tags: [interval-order, heartbeat, mutation-testing, boundary-rows, rollback-order]
issues: ["#12867", "#13540", "#13554"]
---

# Learning: a smaller margin makes the timer keys the model never read load-bearing

## Problem

PR #13540 lowered the `soleur-bastion-prd` heartbeat grace from 1200 s to 480 s. The test's interval-order assertion
models the egress refresh as `OnUnitActiveSec` plus a constant 60 s of systemd timer slack
(`refresh + SLACK < grace`). At grace 1200 that left 840 s of margin; at 480 it leaves 120 s.

The test-design seat proved in a sandbox that adding `AccuracySec=3min` to the refresh timer (in the template and the
test's own unit pin together) kept the whole suite green, while the real worst case became 300 + 180 = 480, not below
grace. `RandomizedDelaySec=` had the same gap. The model read one timer key; every other key the timer could carry was
an input nobody checked. At 840 s of margin no plausible value mattered. At 120 s, three minutes of slack broke the
property.

A second gap: the new boundary row pinned the threshold only from below (grace 360 must fail). A stricter predicate
(`SLACK = 119`, or `+ 119`) survived with rc=0, so the threshold was only known to sit somewhere in 360..480.

## Solution

- **Close the set of inputs the model reads.** `hb_render_ok` now asserts the refresh timer's `[Timer]` keys are
  exactly `Unit`, `OnBootSec`, `OnUnitActiveSec`; that `OnBootSec` is at most one refresh; and that the beat timer is
  exactly `OnBootSec=<period>`, `OnUnitActiveSec=<period>`, `AccuracySec=1s` against the Terraform period.
- **Reach assertions an exact-text pin shadows.** A template edit alone is caught by the exact unit-text pin before the
  new assertions run, so it proves nothing about them. Each `hbr_pin` row applies the SAME edit to the template and to
  a `declare -f` copy of `hb_render_ok` (whose heredoc carries the pin), then runs the copy. Only the new assertions
  can then catch it. `declare -f` prints the heredoc verbatim and carries any mutation of the running function, which a
  `sed` range over the file does not guarantee.
- **Pin a threshold from both sides.** Grace 360 must fail; grace 361 must pass. SLACK 59 turns the 360 row green;
  SLACK 61 turns the 361 row red. The same pair for the boot delay: `OnBootSec=5min` passes, `6min` fails.
- **Name the order no check holds.** The rollback direction (template back to a 15-minute refresh) is covered in
  halves: `bastion.test.sh` reds the tree but runs in `infra-validation`, which is not a required check; the bastion
  gates refuse a plan that changes the heartbeat but see nothing when the tree left grace alone. The roll-forward
  direction (cut grace for a faster template) has no check at all: the merge apply lowers the live grace at once, the
  host keeps its old refresh until the replace. The runbook now says the cut must land after the replace.

Each new assertion was deleted in a sandbox and its rows went red; the floor moved 271 -> 278 exactly.

## Key Insight

When a change shrinks a safety margin, re-read the model the test uses to prove the margin and list every input the
real system has that the model does not read. Inputs that were harmless at the old margin become the attack surface
at the new one. Pin the model's input set closed, and pin every threshold from above as well as below.

## Session Errors

1. **Wrong path for `fix-round-seats.sh`** (`plugins/soleur/scripts/`). Recovery: found it under
   `plugins/soleur/skills/review/scripts/`. **Prevention:** copy the path from `risk-tier-and-fix-rounds.md` step 2,
   which names it as `<plugin-root>/skills/review/scripts/fix-round-seats.sh`.
2. **`test-all.sh --print-selection` ran too long; `pkill -f` was hook-blocked.** Recovery: TaskStop. **Prevention:**
   stop background tasks with TaskStop, never `pkill -f`.
3. **The lead's first mutation batch timed out (rc=124) on the control and one mutant** because C4, vitest and parity
   suites ran at the same time. Recovery: re-ran both alone (71 s and 63 s). **Prevention:** start a mutation batch only
   when `/proc/pressure/memory` reads `full avg60` below 5 and no other suite of this worktree is running (Error 11),
   and treat rc=124 as no verdict.
4. **A Python edit script raised `TypeError` (`%` on a function) before writing.** Recovery: re-ran with a string
   template. **Prevention:** none needed; the edit helper wrote nothing on failure.
5. **`gh issue create` hook-blocked twice** (body file written in the same command; no consequence line).
   Recovery: wrote the body with the Write tool, added `Mandated-By: wg-when-deferring-a-capability-create-a`.
   **Prevention:** write the body file first with the Write tool and give it a `User-Impact`/`Mandated-By` line or the
   `meta/machinery` label before filing.
6. **The commit hook's simulated-index gitleaks scan timed out on a combined `git add && git commit`.** Recovery:
   split into two calls. **Prevention:** stage and commit in separate Bash calls.
7. **Fix commit 96e4fb8553 added SC1090** on the new `source` of the function copy. Recovery: fb93926214 added a
   `# shellcheck source=/dev/null` directive. **Prevention:** diff shellcheck findings against the panel SHA before
   pushing a fix that adds a `source`.
8. **Fix commit 96e4fb8553 wrote "as #13540 did"** about this PR's own unmerged merge. Recovery: "as #13540 does"
   (5d8ee60433). **Prevention:** grep the diff for the PR's own number and read each hit's tense before pushing; see
   `2026-09-15-my-legal-record-said-the-change-had-landed-inside-the-pr-that-lands-it.md`.
9. **Fix commit 96e4fb8553 named the test's own path `tf` and copied the function with a `sed` range.** Recovery:
   `declare -f` in 5d8ee60433 removed both. **Prevention:** before pushing a fix that copies a
   function, grep the fix diff for `sed -n '/^name()/,/^}/'`-style range copies and replace them with `declare -f`.
10. **The test-design seat's M8 run was stopped by low memory.** Recovery: none needed; both grace rows had already
    reported "NOT caught". **Prevention:** none (one-off machine load).
11. **The lead's `test-all.sh --affected` run died with RC=137 after only the Bun version warning,** while the seven
    review agents were running, and again (RC=137) with them finished: `/proc/pressure/memory` read full avg300=50
    with seven other Claude sessions resident, and systemd-oomd killed the run. Recovery: every changed suite was run
    in full and in mutant mode by hand; CI's `infra-validation` and `test` jobs are the gate. **Prevention:** read
    `/proc/pressure/memory` before starting the affected gate; on sustained pressure, record it INFRA-BLOCKED and rely
    on CI rather than retrying.

12. **The plan's `credentials_required` declaration moved a repo-wide ratchet** (`preflight-discoverability-test.test.ts`
    G1, `BASELINE_DECLARED_PROBES` 106 -> 107) and no selected suite referenced the plan, so it surfaced only in the
    ship battery. Recovery: confirmed the declaration is genuine (a live grace has no unauthenticated read) and raised
    the baseline with its PLACEMENT/TRUTH/NO SUBSTITUTE note. This is the third miss of a rule that
    `plan-sharp-edges.md` already states twice (the two `BASELINE_DECLARED_PROBES` bullets, #8654 and #8651). Prose did
    not fire: the plan phase wrote the declaration without the bump, and the affected battery that selects G1 was
    killed by memory pressure during work (Error 11). **Prevention:** at work exit, run
    `git diff origin/main...HEAD -- knowledge-base/project/plans | grep -q '^+ *credentials_required:' && ! git diff --name-only origin/main...HEAD | grep -q preflight-discoverability-test && echo BUMP-BASELINE-MISSING`
    and treat any output as a red.
13. **A suite wrote the fixture `globals.css` into this worktree's working tree and index** during the memory-starved
    ship battery, which ended before its repo-write boundary re-read. Recovery: `git restore --source=HEAD --staged
    --worktree`, evidence added to #7919. **Prevention:** after any local battery that ends without its boundary
    re-read, run `comm -23 <(git status --short | awk '{print $NF}' | sort) <(git diff --name-only "$(git merge-base origin/main HEAD)" | sort)`
    and treat every path it prints as an escaped write.

## Tags

category: test-failures
module: apps/web-platform/infra
