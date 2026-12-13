---
title: A preflight that reads tokens from logs must anchor them, and a scan receipt must come from a fresh root
date: 2026-12-10
category: security-issues
module: jump-flip-preflight
tags: [review, sast, semgrep, preflight, log-parsing, test-fakes, worktree]
related_pr: 13763
related_issues: [12867, 13241, 13681, 13904, 13943]
---

# Learning: a preflight that reads tokens from logs must anchor them, and a scan receipt must come from a fresh root

## Problem

PR #13763 (J-b1 of #12867) adds `scripts/jump-flip-preflight.sh`, which decides whether the
jump-holder flip may proceed by reading GitHub run logs, check runs and evidence files. Two
separate problems surfaced while getting it through review.

1. **The review scan gate could not produce a trustworthy receipt.** semgrep-core exited `-11`
   on every file; after that, one unparseable custom rule (#13241) zeroed the whole custom
   config; after that was fixed (#13888), the plugin-root copy of the gate still refused with
   `rules=0` because the shared root checkout was detached at a commit before #13888 (#13904);
   and `scripts/test-all.sh` timed out as unscannable under host load (#13681).
2. **The review panel found two classes in the preflight itself** (findings ledger, 37 items,
   CTO rulings D1–D10):
   - R1: the preflight matched verdict tokens in logs with unanchored regexes, so a commit
     message, dispatch reason or ssh stderr echoed into the same log could forge a PASS. It
     also picked "the newest run" in ways that skipped a newer red or verdict-less run, and
     trusted a hand-typed `JB_ARM_RUN` line.
   - R2: the test fakes could not see what the code selected on. The `gh` stub dropped the
     `created=` query, no fixture put the newest run anywhere but last, and the self-test did
     not cover `eq`/`ok`, so neutering them left 291 rows green.

## Solution

- semgrep `-11`: semgrep-core (OCaml 5) cannot spawn domain threads when the soft stack limit
  is finite and the hard limit is unlimited. The gate already raises the soft limit; no
  reinstall was needed.
- The bad rule was fixed in its own PR (#13888), not waived a fourth time inside J-b1.
- The stale root: the plugin-root receipt was replaced by a copy of the gate taken from a
  detached `origin/main` scratch worktree, and every fix round reran both copies on that
  round's path list, holding if they ever differed. The shared root checkout was not advanced.
- R1 (D2, D5, D8, D10 and the anchoring fixes): every log-token parser is anchored to
  `^<timestamp> <producer grammar>`, step-scoped where possible; run selection reads the
  newest run and refuses when it is red or carries no verdict; the arm line is re-derived from
  the run (`--record-arm`) and must match byte for byte; evidence and workflow files are read
  from `main`'s tip via `git archive`, not from the branch.
- R2: the `gh` stub records the full query, fixtures place the newest run first and in the
  middle, boundary rows cover the 7-day and window edges, and mutants of each comparison
  (byte equality, C2-from-main, lock-from-main, every-window key check) each turn the suite red.

## Key Insight

A gate that reads a verdict out of a log is only as strong as the anchor on the token. If the
same log carries operator- or author-controlled text, an unanchored `grep PASS` is a forgery
surface, and a test suite whose fakes ignore the selector cannot notice. Write the mutant first:
if neutering the comparison leaves the suite green, the suite is not testing the gate.

A scan receipt is evidence about the scanner's bytes as much as about the code. When the
scanner comes from a shared checkout, prove that checkout is current, or run a second copy from
a fresh `origin/main` worktree and require both to agree.

## Session Errors

1. **semgrep-core exited -11 on every file** — Recovery: measured the stack-limit cause; the
   gate already raises the soft limit. — **Prevention:** covered by the gate's ulimit step; read
   `ulimit -Ss`/`-Hs` before suspecting the install.
2. **One unparseable custom rule zeroed the whole custom config (#13241)** — Recovery: split the
   rule in its own PR (#13888). — **Prevention:** fixed upstream; a rule change should be
   test-parsed alone before it lands.
3. **`scripts/test-all.sh` unscannable under high load (#13681)** — Recovery: CTO ruling to
   proceed with `bash -n` as a compensating check and both receipts on the remaining paths. —
   **Prevention:** tracked in #13681.
4. **Plugin-root receipt refused with `rules=0` because the shared root was stale (#13904)** —
   Recovery: trusted copy from a detached `origin/main` scratch worktree. — **Prevention:**
   tracked in #13904 (refuse or refresh a stale plugin root before seats spawn).
5. **Guard 2 RED hidden by draft-light CI (F16)** — Recovery: fixed in 5d1a153e1c. —
   **Prevention:** already captured in
   `2026-11-11-a-deferred-battery-and-a-draft-light-ci-left-the-repo-wide-guards-for-the-ready-run.md`;
   the preflight now refuses a draft PR outright (D3).
6. **User-impact seat ran after the fix round on a `single-user incident` plan** — Recovery:
   its P2/P3 doc findings fixed in 1f5f1f9f8b before the trailer. — **Prevention:** spawn
   `user-impact-reviewer` in the first fan-out whenever the plan's threshold is
   `single-user incident`, even when the owner asks for a small fan-out; the 7/7 trailer gate
   already blocks shipping without it.
7. **Unanchored log-token parsers (R1)** — Recovery: anchored every parser (D2, D5, D8, D10). —
   **Prevention:** this learning; mutation rows in the preflight suite.
8. **Test fakes blind to selectors (R2)** — Recovery: stub records full query; newest-not-last
   fixtures; mutants. — **Prevention:** for a gate that selects on a query parameter, assert the
   stub received it.
9. **`cleanup-merged` tried `git checkout main` inside this feature worktree at session start** —
   Recovery: none needed; it failed because a sibling worktree held `main`, and the branch was
   verified unchanged (`444d120d86`). — **Prevention:** filed #13943 (skip the checkout + pull
   when `GIT_ROOT` is a linked worktree).
10. **`git cat-file -e origin/main:<plan>` exited 128** — Recovery: expected; the plan is not on
    `main` yet, so Step 1.5 does not read it. — **Prevention:** none (one-off, correct result).

## Tags
category: security-issues
module: jump-flip-preflight
