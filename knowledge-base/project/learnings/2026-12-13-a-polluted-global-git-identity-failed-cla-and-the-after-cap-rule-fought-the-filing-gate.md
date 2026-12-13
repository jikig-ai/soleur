---
title: A polluted global git identity failed the CLA check, and the after-cap filing rule fought the filing gate
date: 2026-12-13
category: integration-issues
module: keyward-admin (B-1b), review fix-round cap, cla-check, git identity
tags: [cla, git-config, test-isolation, filter-branch, fix-round-cap, filing-gate, review-cost]
issue: 13889
pr: 13969
---

# Learning: a polluted global git identity failed the CLA check, and the after-cap filing rule fought the filing gate

## Problem

PR #13969 (keyward B-1b: `rotate-admin-keys [--promote]`, ack-recovery hardening, CI ceiling guard rows C10-C15) went through review for a long time:

- one full panel of 14 seats, with 55 findings;
- two fix rounds;
- two escalated panels;
- three capped single seats.

Two things cost the most outside the code itself.

1. **cla-check failed at ship time.** Five commits, made between 16:03 and 17:06 on 2026-12-11, were authored `a <a@b>`. The cause was `~/.config/git/config`. Its `[user]` section read `name = a` / `email = a@b`, and the file's mtime was 16:01:43 that day, two minutes before the first bad commit. Some test, in some worktree, wrote the global XDG git config instead of an isolated `HOME`/`XDG_CONFIG_HOME`. The repo-level `.git/config` identity now overrides it, but the global file is still polluted. A `git grep` of this tree found no writer, so the writer was in another worktree's branch or a since-removed test.
2. **The rules disagreed after the cap.** Once `fix-round-cap.sh` reports `capped`, review says to file P2/P3 findings. The filing gate (ADR-131, `wg-defer-only-after-inline-triage`) refuses any filing whose Fix-Size is 100 lines or fewer across 4 files or fewer. Every post-cap finding was that small. So the rule said "file" and the gate said "fix inline". Fixing inline lands a new commit, which needs another capped seat.

## Solution

- **CLA:** rewrote the authors with `git filter-branch --env-filter` (a@b → the signed identity), plus a `--msg-filter` that maps every 40-hex SHA quoted in commit messages through `map`. The mapping keeps `Reviewed-Commit:` trailers pointing at the rewritten ancestors. Verification:
  - the tree is byte-identical to the pre-rewrite head;
  - every commit has the signed author;
  - every trailer `Reviewed-Commit` is an ancestor of HEAD;
  - `fix-round-cap.sh` reads the same `capped escalations=2` state after the rewrite.

  Then `git push --force-with-lease=<branch>:<old-sha>`, and delete `refs/original`.
- **After the cap:** CTO ruling RV16 settled it. Fix post-cap P3s inline, run one more capped seat, and file the rule conflict itself as meta/machinery (#14015). The last capped seat returned 0 findings, so review converged.

## Key Insight

- A commit-identity defect comes from the environment, not the diff, and nothing local catches it: pre-commit hooks do not check the author against the CLA list. Check `git log --format='%an <%ae>' origin/main..HEAD | sort -u` before the first push of a long-running branch, not at ship.
- When an SHA-carrying trailer scheme (Reviewed-Commit) meets a history rewrite, the message filter must remap SHAs, or every attestation points at an orphan.
- Two gates written in different years can each be locally right and jointly unsatisfiable. File the conflict as one meta issue instead of picking a side silently.

## Session Errors

1. **Wrong prepush-secret-scan path** (`scripts/` instead of `plugins/soleur/skills/ship/scripts/`). Recovery: used the skill path. **Prevention:** one-off. Read the path from ship/SKILL.md, never from memory.
2. **lint-bot-statuses went red:** an ADR-341 human-actor word sat next to a "reboot" line. Recovery: reworded. **Prevention:** covered. The lint caught it in CI; run `lint-infra-no-human-steps` locally after any ADR prose edit.
3. **The filing gate refused post-cap P2/P3 filings** that the after-cap rule mandates. Recovery: fixed inline under RV14/RV16; filed #14015. **Prevention:** file-tracked in #14015 (reconcile the after-cap rule with the Fix-Size threshold).
4. **technical-ruling-gate rejected a `| Challenge |` table header.** Recovery: used `| Item | Class | Ruling |`. **Prevention:** covered by the gate. Copy the header from an existing decision-challenges.md row.
5. **Another session's PreToolUse hook, keyed on a different worktree's branch, blocked Monitor and some heredocs.** Recovery: split commands and waited on agent notifications. **Prevention:** recurring. A hook resolving "current branch" from a shared path instead of the call's cwd misfires across concurrent sessions. Note it in the next hooks PR; not reproduced in isolation here.
6. **Review seats could not run `gh`** (sandboxed network). Recovery: the orchestrator checked PR checks itself. **Prevention:** covered. The review skill already says seats are RS-NET.
7. **The performance seat stalled with no progress for 600 s.** Recovery: resumed with SendMessage; it reported. **Prevention:** covered by seat-liveness.
8. **The post-cap fix agent hit the weekly 429 usage limit** mid-task. Recovery: verified its edits, ran the mutation and suites, committed. **Prevention:** one-off (account limit). Verify a stopped agent's working tree before redoing its work.
9. **The detached affected gate was killed (exit 137)** under host load above 2x cores. Recovery: the ci-is-the-gate token, with CI as the gate. **Prevention:** covered by operator-constraints.md.
10. **cla-check failed: 5 commits authored `a <a@b>`** from a test-polluted `~/.config/git/config`. Recovery: author rewrite with SHA-remapping filter-branch and a force-with-lease push. **Prevention:** recurring. Check the branch's author set before the first push. Any test that runs `git config` must export an isolated `HOME` and `XDG_CONFIG_HOME` (as `git-commit-secret-scan.test.sh` does).
11. **Forwarded from session-state.md:** the infra-no-human-steps hook blocked the first plan write; three `mechanical` Class rows had to be reclassified `taste` for technical-ruling-gate. **Prevention:** covered by the hook and the gate.

## Tags

category: integration-issues
module: keyward-admin, review, cla-check
