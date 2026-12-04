---
title: A stacked branch after its base squash-merges needs the replay tree, not a hand-resolved merge
date: 2026-12-04
category: workflow-issues
module: infra/bastion, review, git-worktree
tags: [stacked-pr, squash-merge, review-trailer, fix-round, terraform-precondition, cloud-init]
issues: ["#13414", "#13376", "#12867"]
pr: "#13500"
---

# Learning: a stacked branch after its base squash-merges

## Problem

PR #13500 (issue #13414) moved three bastion scripts from base64 to raw `content: |` slots in a
Terraform-templated cloud-init, stacked on PR #13376's branch. Three things went wrong around the
stack, plus one class of review finding:

1. **Updating after the base squash-merged.** The plan said "rebase onto main". A plain rebase
   replays the base's ~46 individual commits on top of their squash. The fix brief switched to
   `git merge origin/main`, which the CTO agent then measured (synthetic squash + `git merge-tree`)
   to conflict in 8 bastion files: 10 of our 14 changed files were also base files.
2. **Review evidence.** `emit-review-trailer.sh` skipped, saying the branch "already carries a
   Reviewed-By-Soleur trailer": the base's own review trailers sat in `origin/main..HEAD` because
   the base was squash-merged while this branch held its individual commits.
3. **Fix rounds found sibling shapes.** Round 1 banned non-identifier keys in the bastion.tf
   templatefile map; round 2 found `host_name = ..., ("bastion_egress${"_sh"}") = ...` on one line
   (Terraform lets a later computed duplicate key win silently). Every textual layer judged a COPY
   of the input map (the suites render their own maps; the TS parity test greps HCL lines).

## Solution

1. **The CTO-ruled update recipe** (no force-push, no hand resolution):
   - `PRE=$(git rev-parse HEAD)`; `UP=$(git merge-base $PRE <base PR headRefOid>)`
     (`refs/pull/N/head` survives branch deletion).
   - `T=$(git merge-tree --write-tree --merge-base=$UP origin/main $PRE)` must exit 0.
   - `git merge origin/main`; resolve every conflicting file by `git checkout $T -- <file>`.
   - Before push: `git diff --name-only origin/main HEAD` equals `git diff --name-only $UP $PRE`,
     and `git diff origin/main HEAD | git patch-id --stable` equals `git diff $UP $PRE | git patch-id --stable`.
   Measured on #13500: 16 conflicts, HEAD tree == T, 14 files, patch-ids equal.
2. **Supersede inherited trailers by hand**: an empty commit whose body names the superseded
   commits and why, and whose final paragraph is trailers only (`Reviewed-By-Soleur`,
   `Reviewed-Commit`, `Reviewed-Risk-Tier`, `Reviewed-Coverage`); verify with
   `git interpret-trailers --parse`.
3. **Class fix: make the real engine the judge on production inputs.** A `lifecycle.precondition`
   on `hcloud_server.bastion` checks `local.bastion_user_data_plain` (the real render): exactly one
   `write_files` entry per script, key set exactly `{path, content, owner, permissions}`, and
   `content == file(...)`, wrapped `nonsensitive(alltrue([... try(..., false)]))` with a path-only
   message. A scratch probe confirmed an unknown-at-plan render defers the check rather than failing
   the plan. The textual layers stay as cheap pins, and the suite lifts the precondition text and
   evaluates it over its own render (true on real, false on base64 and on `source:`) so it cannot
   silently become `true`.

## Key Insight

When two textual layers keep missing sibling shapes of "the production input differs from what we
checked", the defect is that no layer evaluates the production input. Move the authoritative check
onto the one path production bytes take (here, every bastion plan) and keep the text pins as a
cheap required-at-merge layer with stated residuals. Separately: a squash-merged base leaves its
commits in a stacked branch's `origin/main..HEAD`, which poisons any range-scoped check (review
trailers, conflict resolution); compute against the merge-base with the base's final head.

## Session Errors

1. **Process-wait loop blocked by the self-match hook** (forwarded). Recovery: Monitor. **Prevention:** wait on rc files, never `pgrep -f`.
2. **A Monitor wait script exited early** (forwarded). Recovery: re-armed. **Prevention:** a Monitor's until-condition tests `-s` on the rc file.
3. **terraform-architect first report empty** (forwarded). Recovery: re-asked. **Prevention:** state "your final message is the deliverable" in the spawn prompt.
4. **deepen-plan ran 4 targeted checks instead of every agent** (forwarded). Recovery: recorded. **Prevention:** none needed; the plan had a 4-seat review.
5. **A Bash heredoc containing "pgrep -f" was blocked by the PreToolUse hook.** Recovery: reworded. **Prevention:** keep hook-matched literals out of command text, including prose in heredocs.
6. **technical-ruling-gate rejected class labels** (`mechanical`, `taste`, bare `operator`). Recovery: `operator (<category>)` plus CTO rulings. **Prevention:** write the class field in the gate's vocabulary at plan time.
7. **`test-all.sh --affected` degraded to the full ~254-minute battery** because the diff edits `scripts/lib/test-affected-paths.sh` (an index-shape change). Recovery: stopped it, ran the targeted suites. **Prevention:** expect FULL when the affected index changes; run targeted suites and let CI own the battery.
8. **The base branch moved twice mid-work.** Recovery: merged it in each time. **Prevention:** `git fetch` and diff the base tip before every push on a stacked branch.
9. **The round-1 fix brief prescribed a plain `git merge origin/main` for after the squash**, which conflicts in 8 files. Recovery: the CTO replay-tree recipe above. **Prevention:** measure the update with `git merge-tree` on a synthetic squash before prescribing it.
10. **Round-1 fixes introduced sibling shapes**, a comma-shaped computed key and a whitespace-only first line regression. Recovery: the class fix. **Prevention:** existing fix-round rule (rule the contract at the second sibling round).
11. **The CTO agent ended on an interim status line.** Recovery: resumed with SendMessage. **Prevention:** "do not stop on an interim status" in the spawn prompt.
12. **`rm -rf "$D"` with `D` assigned in the same command was refused** as a protected location (the hook reads the unexpanded text). Recovery: `mktemp -d` for a fresh directory. **Prevention:** never `rm -rf` a variable assigned in the same call; use a fresh `mktemp -d`.
13. **The local battery used the wrong path for the cadence suite** (rc 127). Recovery: re-ran at `scripts/followthroughs/`. **Prevention:** `git ls-files | grep` each suite path before writing a runner.
14. **`emit-review-trailer.sh` skipped on the base's squashed trailers.** Recovery: a hand superseding trailer. **Prevention:** routed to review/references/review-evidence-comment.md.
15. **A fix agent wrote a literal U+202A bidi character** inside a regex range. Recovery: escapes, with equivalence proven over U+0000..U+2FFFF. **Prevention:** existing rule (build such lines from ASCII escapes; `grep -nP` for raw separators and bidi controls).
16. **A brief's `ls | grep ruling` pointed at the wrong script** (`retry-budget-ruling.sh`, not the technical-ruling gate). Recovery: the agent found `ship/scripts/technical-ruling-gate.sh`. **Prevention:** name gate scripts by full path in briefs.
17. **Measured size figures went stale** when a fix round grew the template comment; comments are part of the render. Recovery: re-measured last. **Prevention:** re-measure published figures after the final edit, never mid-round.
