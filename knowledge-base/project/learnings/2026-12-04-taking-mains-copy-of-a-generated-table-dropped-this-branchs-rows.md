---
title: "Taking main's copy of a generated table during a merge dropped this branch's rows"
date: 2026-12-04
category: workflow-issues
module: test-sharding / merge-conflict resolution
tags: [merge, generated-artifacts, suite-durations, suite-shard-legs, regenerate-shard-manifest]
issues: ["#13157", "#13376"]
---

# Learning: taking main's copy of a generated table during a merge dropped this branch's rows

## Problem

PR #13376 (Ref #13157) added a new registered suite, `apps/web-platform/infra/bastion-kernel-marker.test.sh`, and
with it one row in each of two committed generated tables: `apps/web-platform/infra/suite-durations.tsv` (a `4000 floor`
weight) and `apps/web-platform/infra/suite-shard-legs.tsv` (shard 1).

The branch was synced with `origin/main` many times. Merge `8c34ff36da` conflicted on both tables, and the conflict was
resolved by taking main's side of each file. That resolution is silent about what it loses: main's copy cannot hold
this branch's rows, because main has never seen the suite. The merge committed cleanly, nothing local complained, and
the two rows were gone. CI's `test-all-corpus-weight-budget` then flagged an unmeasured registration. The fix commit
`ae923af275` regenerated both tables with
`python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write`, and the rows came back identical to
the branch's pre-merge ones.

## Solution

For a committed generated file, "take main's side" is only the first half of the resolution. The second half is to
re-run the generator over the merged tree. For the four shard manifests (`scripts/suite-durations.tsv`,
`scripts/suite-shard-legs.tsv` and the two `apps/web-platform/infra/` copies) the generator and its flags are printed in
each file's own `# regen:` header line:

```bash
git checkout --theirs apps/web-platform/infra/suite-durations.tsv apps/web-platform/infra/suite-shard-legs.tsv
python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write   # root tables: drop --group infra
# then confirm the branch's own rows survived, before committing the merge:
git diff origin/main -- apps/web-platform/infra/suite-*.tsv   # must show this branch's added rows, nothing else
```

The 2026-12-01 learning on generated-header conflicts already prescribed this recipe (take main's copies, regenerate,
restore main's `# generated-at=` line). In #13376 the first step ran and the second did not.

## Key Insight

Picking a side of a generated file is a lossy operation whose loss is exactly the branch's contribution, and nothing at
merge time reports it. Two things made the half-resolution easy:

1. `plugins/soleur/skills/merge-pr/SKILL.md` section 3.2b said `model.likec4.json` was the one known committed generated
   artifact and that every other one is an untracked cache. That is false: four shard manifests are committed and carry
   a `generator=` header. A merge that checked 3.2b found no rule for them.
2. `resolve-regenerable-conflicts.sh`, which completes and regenerates such merges automatically, only knows
   `model.likec4.json`, so the shard tables fall through to hand resolution every time.

The check that works without knowing the file is the post-merge diff against the base: for any file whose header names a
generator, `git diff origin/main -- <file>` after the merge must still show the branch's own rows.

## Session Errors

1. **Plan phase: two text-anchored edits missed.** Recovery: re-read and re-ran. **Prevention:** already covered by
   `hr-always-read-a-file-before-editing-it`.
2. **Plan phase: a hook blocked an unredirected Doppler bulk-upload command in plan text.** Recovery: plan requires
   `/dev/null` plus a names-only confirmation. **Prevention:** hook-enforced already.
3. **Plan phase: the issue-filing hook refused `gh issue create` twice** before the third filed #13383. **Prevention:**
   one-off; the hook worked as designed.
4. **Plan phase: PAT-token check false positive on `var.bastion_betterstack_logs_token`** (noted on #8127).
   **Prevention:** tracked on #8127.
5. **Merge `8c34ff36da` took main's copy of both infra shard tables and dropped this branch's rows.** Recovery:
   `ae923af275` regenerated them. **Prevention:** merge-pr 3.2b now lists the shard manifests with their regen command;
   extending `resolve-regenerable-conflicts.sh` to them is #13533.
6. **The merge queue removed #13376 on `guard-vacuity-floor`** (48 floor-bearing deferred suites against the ratchet of
   47). Recovery: `d0b185a76c` promoted the new suite with a literal `MIN_CASES` bound. **Prevention:** covered; the
   ratchet is the guard, and it fired before merge.
7. **CI turned red on two round-4 rows and on a `read_pair` name collision** (`bbc1c4e451`, `f005e5217f`).
   **Prevention:** one-off; CI caught both.
8. **A review trailer did not parse and had to be restated** (`eabfabcb19`). **Prevention:** one-off.
9. **This session (2026-12-04): task 5.4's dispatch precondition failed.** A plan_only rehearsal (run 47294328811,
   pin 178730068) had already passed at `85af3093c6`, and a second bastion-host-replace dispatch (run 47296484060) sat
   queued behind a repo-wide runner backlog. Nothing was dispatched from this session. **Prevention:** the 5.4 check
   ("no `apply-web-platform-infra.yml` run queued or in progress") did its job; read the run's jobs, not only its
   status, to learn whether it is the same route.
10. **This session: `worktree-manager.sh create` passed the 120 s Bash timeout and moved to the background.**
    **Prevention:** one-off; run it with `run_in_background` when the tree needs hydration.

## Tags

category: workflow-issues
module: test-sharding / merge-conflict resolution
