---
title: The legal read had a scope, and my ops text fell outside it
date: 2026-12-04
category: workflow-issues
module: legal-docs / inngest-link-flip
tags: [legal, clo, review-coverage, worktree, append-only-records]
issue: 12742
pr: 13531
---

# Learning: the legal read had a scope, and my ops text fell outside it

## Problem

PR #13531 narrowed the published Privacy Policy s11 and DPD 8.1(c) sentence about traffic between
the web servers and the job scheduler. Every legal span came from `clo-drafts.py`, `clo-check.py`
applied it, and the CLO agent's read was bound to a sha256 of the diff over the legal paths. Three
things went wrong around that discipline, not inside it:

1. **The first review panel ran 4 of 9 required seats.** A "verbatim-plan deviation" was used to
   shrink the panel. The Review-Evidence gate needs `coverage=full`, so the missing five seats ran
   anyway. Two of them found real P2s. The user-impact seat found that the automatic revert after a
   failed flip also clears `INNGEST_LINK_TLS`. The architecture and agent-native seats found that
   the fix for it had put legal-duty prose into an ops script.
2. **Legal prose landed outside the read.** After the CLO's re-read, I added a `FLIP_LEGAL_DUTY`
   sentence to `scripts/inngest-link-flip.sh` and a header block to the workflow. Both said which
   documents to correct and which routes create the duty. Neither file is in the hashed scope, so
   the masked-diff rule would have signed off on legal claims the CLO never read. Those claims also
   contradicted the Art 30 marker the CLO had read, which names only `action=off` and deletion of
   the Doppler secret.
3. **The REVERT-INCOMPLETE line contradicted itself.** It printed "the fleet may still be dialling
   https" and "LEGAL: plain HTTP is now the normal state" in the same line.

## Solution

- The ops text is now a **pointer**. It says the flag is cleared and points to Art 30 PA-13 (g)(14)
  and the counsel record. It states that a correction is owed and where; it does not restate which documents or routes.
- The pointer prints only when the flag was actually cleared (`off_ok=1` on REVERT-INCOMPLETE). It
  also goes into the step summary, and the run emits `legal_duty=1`.
- Tests B16h/B16i/B17d/B17e pin all of this, and the mutations on the gate and on the OFF line are
  caught by B17e and B16h.
- Detection at the deploy layer (failed `off`, a direct Doppler delete, a lapsed lease) went to
  #10556 as added scope, because it needs `issues: write` and an alert route.
- `clo-check.py` now rejects unknown arguments. It refuses a `--date` that is not today's UTC date
  on `--apply` and `--verify-applied` (unless `--allow-past-date` is passed), refuses to overwrite target files with uncommitted edits, and
  fails `--verify-applied` when a replaced span survives. A `SPAN COUNT` drift exits 3 with the
  CTO-T3 instructions.

## Key Insight

A hash-bound legal read covers a **path set**, not a **topic**. Any obligation-shaped sentence
in a file outside that path set is unread legal text, whenever it was written. The masked-diff rule cannot
see it, because the rule is defined over the same path set. The cheapest fix is structural: ops
files point to the legal record and never restate the record.

The second insight is about panel size. Reviewing a small diff with a small panel saves seats on
the code you wrote first. It spends them on the code you write in response to the findings.

## Session Errors

1. **`clo-check.py` first run timed out** on the 930 KB Art 30 register (forwarded from plan). Recovery: rewrote note stripping; 0.4 s. **Prevention:** profile one-off scripts on the largest target file before wiring them into a plan.
2. **First drafts replaced the Last Updated and hero dates as fixed strings** (forwarded). Recovery: insert after the anchor, and match hero dates with a regex. **Prevention:** when a sibling PR edits the same line, anchor-insert and never fixed-string-replace.
3. **The PA-13 marker claimed a v1.53.0 hop-1 measurement the ledger did not record** (forwarded; plan review P1). Recovery: CLO ruling R1(c), point to the ledger row. **Prevention:** a register marker cites the measuring record, never restates a measurement.
4. **The Observability section of the deepened plan was a "Skipped" stub** (forwarded). Recovery: wrote the full five-field section. **Prevention:** already gated by deepen-plan Phase 4.7.
5. **`gh issue create` was blocked twice by hooks** (`$B` as the body path; no user-visible consequence). Recovery: an absolute body-file path, and `--label meta/machinery`. **Prevention:** already hook-enforced.
6. **The local full gate was killed under machine contention.** Recovery: the operator chose `ci-is-the-gate`, recorded in session-state. **Prevention:** none needed; the decision is recorded.
7. **A stray `>>` appended `PANEL_SHA=…` to the worktree's `.git` gitfile** and broke git. Recovery: restored the single `gitdir:` line. **Prevention:** review SKILL.md points to `risk-tier-and-fix-rounds.md` step 1, which names the PANEL_SHA file under `$(git rev-parse --git-dir)` and forbids redirecting into `.git` (routed in this PR).
8. **The `--verify-applied` hardening read a stale loop variable** (`_old` was unpacked, but `old` was checked) and reported a false OLD SPAN SURVIVES. Recovery: fixed it and mutation-tested by re-inserting a span. **Prevention:** mutation-test every new check (existing rule); the mutation is what proved the fix.
9. **The first review panel ran 4 of 9 required seats.** Recovery: ran the other five, and two found P2s. **Prevention:** already skill-enforced. The Review-Evidence `coverage=full` requirement caught it, so never shrink a panel by deviation.
10. **I added legal-duty prose to ops files after the CLO read, outside its hashed scope.** Recovery: replaced it with a pointer. **Prevention:** review-evidence-comment.md's domain-ruling list now treats obligation prose in ops files as legal text (routed in this PR).
11. **Staging and committing in one call hit the gitleaks simulated-index timeout.** Recovery: `git add`, then `git commit` in a separate call. **Prevention:** already hook-enforced, and the hook's message gives the repair.
12. **Both key-rotate suites timed out at 600 s locally, so they were never measured.** Recovery: reported as unmeasured, and CI's `test` check is the gate. **Prevention:** covered by `ci-is-the-gate`; never report a timeout as a pass.
13. **The edit broke the C-final mutation row's anchor** (`FLIP_VERDICT=reverted` gained a suffix). Recovery: moved the new assignment to its own line. **Prevention:** the suite's matched-nothing check caught it; keep anchored lines byte-stable.
14. **A vitest run used a wrong test path, so only 2 of the 3 files ran.** Recovery: re-ran with the `git ls-files` path. **Prevention:** compare `Test Files N` against the number of files you named.
15. **A head-sync check raced the push** and gave a false mismatch. Recovery: re-read the PR head. **Prevention:** read the PR head after the push has propagated, not in the same call.

## Tags

category: workflow-issues
module: legal-docs / inngest-link-flip
