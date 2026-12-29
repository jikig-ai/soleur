---
title: Parallel fix groups share one byte budget, and sibling PRs share one counter
date: 2026-12-14
category: workflow-issues
module: review fix rounds, sentry IaC root, legal docs, git-data user_data
tags: [fix-round, user-data-budget, merge-conflict, sentry, legal-docs, merge-queue]
issues: [13890, 13975, 14128, 14129, 14156]
---

# Learning: parallel fix groups share one byte budget, and sibling PRs share one counter

## Problem

Three collisions in one session had the same shape: two writers, each correct alone, edited a resource whose total only exists in combination.

1. **Shared user_data byte budget, inside one PR.** Fix round 1 on #14129 ran five parallel fix agents (G1-G5). The git-data user_data render is capped at 32,768 B, and the plan held headroom at `--min-headroom 512`. After K1 it read 536 B. Mid-round, G5 re-measured 456-464 B: G3's edits to `keyward-enroll.sh` and `cloud-init-git-data.yml` had spent about 80 B. Each agent's own suites were green, and the overspend showed only on the combined tree.
2. **Sibling PRs each prepend a "Last Updated" line.** B-3 (#13975) and the TC 2.6.2 realignment (#14128) both prepended a `**Last Updated:**` entry to the same six legal docs (three in `docs/legal/`, three mirrors under `plugins/soleur/docs/pages/legal/`). When #14128 landed, B-3 went DIRTY in the merge queue.
3. **Sibling PRs each add Sentry rules.** B-3 added `git-data-unavailable`, and B-2 added three keyward rules. Both edited the rule count in `apps/web-platform/infra/sentry/README.md` (61→62 vs 61→64) and inserted keys at the same sorted position in `alert-reference.json`. #14129 went CONFLICTING. Because GitHub builds no merge ref for a DIRTY PR, 12 required checks reported nothing; only the CodeQL and CLA checks reported, and both were green.

## Solution

1. **Byte budget.** The lead sent G3 a message to restore at least 524 B. G3 moved `fail_row`'s trailing inline comment (`# class reason status op rc`) onto its own line, which the render strip removes: 28 B back. It also chose the shorter `${rc+143}` / `${5:-none}` forms over its first `on_term` version. Final headroom was 528 B, and 532 B after merging main. G3 also proposed anchoring the reopen class-line regex for about 20 B. It was declined because it would drop headroom below 512, and the reopen rows carry an empty detail, so the change adds nothing.
2. **Last Updated.** Chain both entries, verified rather than picked: this PR's entry first, then a "Previous:" prefix plus main's entry. First check that both sides carry the merge base's line as their tail. Then regenerate `apps/web-platform/lib/legal/legal-doc-shas.ts` and run `check-tc-document-sha.sh` and `lint-legal-mirror-drift-baseline.sh`; both returned rc 0.
3. **Sentry.**
   - **`alert-reference.json`:** do a key-wise three-way merge from the index stages (`git show :1:`, `:2:` and `:3:`). Union the added keys, take the one changed key from the side that changed it, and assert no key was changed or added on both sides. `json.dumps(obj, indent=2, sort_keys=True) + "\n"` round-trips the committed file byte-for-byte, so re-serializing is lossless.
   - **README count:** recompute it from the tree with `grep -c '^resource "sentry_alert"' issue-alerts.tf cron-monitor-alerts.tf` (64 + 1 = 65), never by adding the two sides' deltas in your head.
   - **Frequencies:** compare the merged tree's `frequency_minutes` duplicates against `origin/main`'s own set. The duplicates on 5, 15, 22, 24 and 30 all already exist on main, so the merge introduced none.

## Key Insight

A budget, a counter or a sorted insertion point that several writers edit is one shared resource, even when each writer's diff is small and self-consistent. Nothing local can see it: not a fix agent's suite, not a PR's own CI, not the merge-tree check run before the panel. Measure the total after combining, every time:

- after the fix groups land, on the combined tree;
- after every `git merge origin/main`;
- after every queue eviction.

Recompute the total from the tree, never from the deltas.

## Session Errors

1. **Context7's monthly quota was hit twice during planning (forwarded).** Recovery: read the Hetzner provider docs directly at the locked 1.63.0. **Prevention:** none needed; Context7's own instructions already say to answer without it and disclose what was not checked.
2. **deepen-plan halted on four missing or malformed plan sections (forwarded).** Recovery: added Scope Check subsections, the Task Design schema, Downtime & Cutover and an encryption-ledger row. **Prevention:** already enforced by the deepen-plan gate, which caught all four.
3. **`lint-infra-no-human-steps` flagged three lines (forwarded).** Recovery: reworded them or wrapped them in ignore markers. **Prevention:** already lint-enforced.
4. **technical-ruling-gate rejected a mis-shaped row (forwarded).** Recovery: removed the row; the gate passes on 55 rows. **Prevention:** already gate-enforced.
5. **The unpushed-commits hook blocked `gh` while a trailer or merge commit was unpushed (on both B-2 and B-3).** Recovery: run the secret scan alone, then push, then rerun `gh`. **Prevention:** after any local commit, push before the next `gh` call. The false-positive half is tracked by retro proposal 13916-04 (pending operator).
6. **B-3 went DIRTY in the merge queue after #14128.** Recovery: the Last Updated chaining above. **Prevention:** before arming auto-merge on a PR that touches `docs/legal/`, check `gh pr list --search 'docs/legal in:files'`, or watch the queue for eviction. The resolution is mechanical and covered here.
7. **Production briefly served the old build after `DEPLOY=success`.** Recovery: `deploy-arm.sh served` polled until it returned CONTAINS. **Prevention:** already handled by postmerge Phase 3's served-SHA gate.
8. **Parallel fix group G3 spent the shared user_data headroom mid-round (536→456 B).** Recovery: messaged G3, which moved trailing comments onto their own lines (28 B). **Prevention:** give each fix agent whose files feed a byte-budgeted render an explicit byte allowance, and have it run the budget script before reporting. This was routed to the review skill's fix-round reference.
9. **The background-poll-prefer-monitor hook blocked a backgrounded `gh run view` loop.** Recovery: used the Monitor tool. **Prevention:** already hook-enforced.
10. **`gh issue create` was refused twice.** First, the body file sat in the scratchpad, which the gate cannot read. The heredoc that wrote it was in the same refused command, so the file was never created. Second, the filing had no user-impact line or `meta/machinery` label. Recovery: wrote the body with the Write tool under `.soleur/runs/<run>/` and added `meta/machinery`. **Prevention:** already hook-enforced, and the deny text names the remedy. Write the body file in its own step, never in the same command as the filing.
11. **#14129 went CONFLICTING with B-3 on the Sentry files, and 12 required checks were suppressed.** Recovery: the key-wise merge above. **Prevention:** already in review step 1 (read `mergeable` before reading the check set); re-check it after every sibling merge.
12. **The review scan gate refused `scripts/test-all.sh` with `unscannable-timeout-high-load` at load 36/16.** Recovery: waited for load below 14 and reran once; the gate returned `ok`. **Prevention:** none; the gate's own `next:` line prescribes this.
13. **The apply-sentry-infra `pull_request` run on 2d2794ac9c concluded failure and was not investigated before review closed.** Recovery: carried to ship. **Prevention:** read every red run on the PR head at each review boundary (risk-tier-and-fix-rounds.md already says to read `gh pr checks` before each round).

## Tags

category: workflow-issues
module: review fix rounds; sentry IaC root; legal docs; git-data user_data
