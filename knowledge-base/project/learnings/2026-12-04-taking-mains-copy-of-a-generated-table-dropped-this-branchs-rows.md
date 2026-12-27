---
title: "Taking main's copy of a generated table during a merge dropped this branch's rows"
date: 2026-12-04
category: workflow-issues
module: test-sharding / merge-conflict resolution
tags: [merge, generated-artifacts, suite-durations, suite-shard-legs, regenerate-shard-manifest]
issue: 13157
pr: 13376
---

# Learning: taking main's copy of a generated table during a merge dropped this branch's rows

## Problem

PR #13376 (Ref #13157) made two changes to the committed infra shard tables:

- it added a new registered suite, `apps/web-platform/infra/bastion-kernel-marker.test.sh`, with one row in
  `apps/web-platform/infra/suite-durations.tsv` (`4000 floor`) and one in `apps/web-platform/infra/suite-shard-legs.tsv`
  (shard 1);
- review round 1 (`b6efbef0ab`) hand-set the weight of an EXISTING row, `bastion.test.sh`, from `4000 floor` to
  `77000 estimate`.

The branch was synced with `origin/main` many times. Merge `8c34ff36da` conflicted on both tables, and the conflict was
resolved by taking main's side of each file. That resolution is silent about what it loses: main's copy cannot hold
this branch's rows, because main has never seen them. The merge committed cleanly, nothing local complained, and both
changes were gone. The fix commit `ae923af275` (its message records CI's `test-all-corpus-weight-budget` flagging an
unmeasured registration) regenerated both tables with
`python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write`. That brought back the
`bastion-kernel-marker.test.sh` rows, identical to the pre-merge ones. It did NOT bring back `bastion.test.sh 77000
estimate`: `--incremental` regenerates rows only for added or removed suites and copies every other row from the input
byte for byte, and the input was main's copy. The `4000 floor` weight then shipped to main in `85af3093c6` and stayed
there until this PR restored the estimate.

## Solution

For a committed generated file, "take main's side" is only the first half of the resolution. The second half is to
re-run the generator over the merged tree, and the check is against the branch's own delta, not against main. There
are six shard tables: `scripts/suite-{durations,shard-legs}{,-heavy}.tsv` and the two `apps/web-platform/infra/`
copies. Only the `suite-shard-legs*.tsv` file of each group prints a `# regen:` header line, and that one command
rewrites the paired durations table too:

```bash
# during `git merge origin/main` and before `git commit`, conflicted or not (rerere may have resolved it silently)
D=apps/web-platform/infra/suite-durations.tsv L=apps/web-platform/infra/suite-shard-legs.tsv
git checkout MERGE_HEAD -- "$D" "$L"        # main's copy, whatever state the merge left
python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write   # light: no --group; heavy: --group heavy
for f in "$D" "$L"; do s="$(git show MERGE_HEAD:"$f" | grep -m1 '^# generated-at=')"; t="$(mktemp)"
  sed "s|^# generated-at=.*|$s|" "$f" > "$t" && cat "$t" > "$f"; rm -f "$t"; done
# the branch's own rows the regeneration did not reproduce; pass = empty output
git diff MERGE_HEAD...HEAD -- "$D" | grep '^+[^+#]' | cut -c2- | grep -vxFf "$D" || true
git diff MERGE_HEAD...HEAD -- "$L" | grep '^+[^+#]' | cut -c2- | cut -f1 | grep -vxFf <(grep -v '^#' "$L" | cut -f1) || true
git add "$D" "$L"
```

Every durations row the first check prints (a hand-set `src=estimate` weight, for one) has to be re-applied by hand.
Replaying merge `8c34ff36da` in a scratch worktree, it printed exactly `bastion.test.sh 77000 estimate`. The
shard-legs table is checked by suite label only, since `--incremental` may put a new suite on a different shard
than the branch did. The 2026-12-01 learning on generated-header conflicts already prescribed take main's
copies, regenerate, and restore main's `# generated-at=` line. In #13376 only the first step ran.

## Key Insight

Picking a side of a generated file is a lossy operation whose loss is exactly the branch's contribution, and nothing at
merge time reports it. Regenerating afterwards recovers only what the generator derives (rows for new suites), not
what the branch typed into the table, so "regenerate, then diff against main" still passes with a row missing. The
check that catches both kinds of loss compares the result with the branch's own delta (`git diff MERGE_HEAD...HEAD`).

Three things made the half-resolution easy:

1. `plugins/soleur/skills/merge-pr/SKILL.md` section 3.2b said `model.likec4.json` was the one known committed
   generated artifact and that every other one is an untracked cache. That was false, and the same claim was repeated
   in merge-pr's transition note, `drain-prs/SKILL.md` §6(b) and `ship/SKILL.md`'s DIRTY-exit bullet. Six shard tables
   are committed and carry a `generator=` header. A merge that checked 3.2b found no rule for them.
2. `resolve-regenerable-conflicts.sh`, which completes and regenerates such merges automatically, only knows
   `model.likec4.json`, so the shard tables fall through to hand resolution every time.
3. `--incremental` is described as regenerating the tables, which reads as "rebuilds everything"; it rebuilds only
   added and removed suites.

## Session Errors

1. **Plan phase: two text-anchored edits missed.** Recovery: re-read and re-ran. **Prevention:** already covered by
   `hr-always-read-a-file-before-editing-it`.
2. **Plan phase: a hook blocked an unredirected Doppler bulk-upload command in plan text.** Recovery: plan requires
   `/dev/null` plus a names-only confirmation. **Prevention:** hook-enforced already.
3. **Plan phase: the issue-filing hook refused `gh issue create` twice** before the third filed #13383. **Prevention:**
   one-off; the hook worked as designed.
4. **Plan phase: PAT-token check false positive on `var.bastion_betterstack_logs_token`** (noted on #8127).
   **Prevention:** tracked on #8127.
5. **Merge `8c34ff36da` took main's copy of both infra shard tables and dropped this branch's rows, two of them.**
   Recovery: `ae923af275` regenerated the new suite's rows; the hand-set `bastion.test.sh 77000 estimate` row stayed
   lost on main until this PR restored it. **Prevention:** merge-pr 3.2b now covers the shard tables, the
   `generated-at` restore and the check against the branch's own delta; extending
   `resolve-regenerable-conflicts.sh` to them is #13533.
6. **The merge queue removed #13376 on `guard-vacuity-floor`** (48 floor-bearing deferred suites against the ratchet of
   47). Recovery: `d0b185a76c` promoted the new suite with a literal `MIN_CASES` bound. **Prevention:** covered; the
   ratchet is the guard, and it fired before merge.
7. **CI turned red on two round-4 rows and on a `read_pair` name collision** (`bbc1c4e451`, `f005e5217f`).
   **Prevention:** one-off; CI caught both.
8. **A review trailer did not parse and had to be restated** (`eabfabcb19`). **Prevention:** one-off.
9. **This session (2026-12-04): task 5.4's dispatch precondition failed.** A plan_only rehearsal (run 47294328811;
   plan_only and pin 178730068 read from its log, not its jobs list) had already passed at `85af3093c6`, and a second dispatch (run 47296484060) sat queued behind a
   repo-wide runner backlog. Its jobs show the bastion-host-replace route (`bastion_host_replace /
   bastion-boot-rehearsal` queued, every other route skipped); whether it is plan_only or a real apply cannot be read
   from the jobs. Nothing was dispatched from this session. **Prevention:** the 5.4 check ("no
   `apply-web-platform-infra.yml` run queued or in progress") did its job; read the run's jobs, not only its status,
   to learn whether it is the same route.
10. **This session: `worktree-manager.sh create` passed the 120 s Bash timeout and moved to the background.**
    **Prevention:** one-off; run it with `run_in_background` when the tree needs hydration.
11. **This session: the first draft of this learning and of the 3.2b fix counted four shard tables (there are six),
    said each table's header prints a `# regen:` command (only the shard-legs tables do), dropped the `generated-at`
    restore, said the rows "came back identical" (one did not), and left the false claim standing in three sibling
    skills.** Recovery: the review panel measured each claim and this PR corrects them. **Prevention:** enumerate a
    class from the tree (`git ls-files | xargs grep -l 'generator='`), not from the incident that surfaced it; check
    "identical to pre-merge" with a whole-file diff against the merge's first parent; grep the corrected sentence
    across `plugins/` before calling it fixed.
12. **This session: Session Error 9 first named run 47296484060's route without reading its jobs.** Recovery: a review
    seat read `gh run view --json jobs` and the claim held. **Prevention:** the error's own Prevention line; cite the
    jobs when naming a run's route.
13. **This session: the first 3.2b fix wrote a `scripts/`-prefixed path in backticks, which
    `plugins/soleur/test/components.test.ts` ("No backtick file references in skills") rejects; it was committed
    without running that suite.** Recovery: reworded, suite green. **Prevention:** run
    `bun test plugins/soleur/test/components.test.ts` after any SKILL.md edit, before committing.
14. **This session: the review fix still missed a fourth copy of the false claim
    (`ship/references/settle-then-admin-merge.md`), and its 3.2b check would have flagged the branch's own
    `generated-at` line on every run.** Recovery: a fix-round panel found both; the recipe was replayed against
    `8c34ff36da` before being written down. **Prevention:** grep the claim's subject (`model.likec4.json`) across
    `plugins/`, not the corrected files only; run a prescribed check against the real incident before shipping it.
15. **This session: the first replay of the recipe reported no conflicted files, and I did not ask why.** The
    checkout has `rerere.enabled=true`, which replayed a recorded take-main resolution so the shard tables merged
    silently; a recipe keyed on "conflicted" would never have run. A fix-round seat found it. Whether rerere also
    resolved `8c34ff36da` is not recorded. **Prevention:** the recipe now runs whenever the branch's own delta
    touches the tables, conflicted or not; treat an empty conflict list in a merge you expected to conflict as a
    finding.

## Tags

category: workflow-issues
module: test-sharding / merge-conflict resolution
