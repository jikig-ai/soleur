---
title: "GitHub merge queue HEADGREEN does not combine builds, and Guard-2 allowlist + dynamic-block pins"
date: 2026-12-11
category: ci-workflow
module: merge-queue
tags: [ci, merge-queue, headgreen, allgreen, github-rulesets, terraform-guard, mutation-testing]
issues: [13851, 11556, 12269, 12724]
pr: 14017
---

# Learning: GitHub Merge Queue `HEADGREEN` Semantics and Guard-2 Allowlist + Dynamic-Block Pins

## Problem

1. **False throughput premise on `grouping_strategy=HEADGREEN` (`#13851`):**
   - Issue `#13851` hypothesized that flipping `grouping_strategy` from `ALLGREEN` to `HEADGREEN` (keeping `max_entries_to_build = 1` and `max_entries_to_merge = 3`) would make GitHub build a single combined `merge_group` commit covering up to 3 PRs for 2–3x burst throughput and 1/3 runner minutes.
   - Verifying against GitHub's official Merge Queue documentation ("Managing a merge queue" and REST API rulesets spec) falsified the premise: *"Merge limits do not combine `merge_group` builds."* `max_entries_to_build` caps concurrent `merge_group` webhook dispatches, so at `max_entries_to_build = 1`, `HEADGREEN` delivers 0x throughput and 0% runner-minute reduction. Even at `max_entries_to_build >= 2`, GitHub still builds every concurrent entry and `HEADGREEN` only lets an earlier failing entry merge when a deeper concurrent entry passes.
2. **Latent bypass of single-PR `merge_group` gates + unpinned Guard-2:**
   - While `scripts/merge-queue-cla-verify.sh` and `scripts/ci-oracle-review.sh` (`mg_arm`) enumerate all queue entries (`position <= anchor_pos`), `scripts/ci-parked-hold.sh` and `scripts/ci-kb-archive-gate.sh`'s `kb-archive-exempt` check inspect only `MG_HEAD_REF` (the deepest member).
   - Guard-2 (`_mq_guard2` in `tests/scripts/test-audit-ruleset-bypass.sh`) already sanctioned `max_entries_to_build in {1, 2}` for value-only flips without editing the guard, yet left `grouping_strategy` unpinned — so a parity-preserving `ALLGREEN -> HEADGREEN` edit passed CI green and would silently arm a `parked-hold` / `kb-archive-exempt` bypass as soon as `max_entries_to_build` moved to `2`.
3. **Review-caught structural gaps in the first Guard-2 pin (`PR #14017`):**
   - A single mutation row testing only `ALLGREEN -> HEADGREEN` (`T-mq-1.m16`) did not kill a denylist mutant (`[[ "$gs" == "HEADGREEN" ]]`) or substring mutant (`[[ "$gs" != *ALLGREEN* ]]`).
   - `_mq_guard2`'s multi-block counter (`nblk_tf`) only counted literal `merge_queue {` blocks, while `_mq_surface_uniqueness` permitted any `dynamic "merge_queue"` inside the pinned file `infra/github/ruleset-ci-required.tf`, leaving a same-file `dynamic "merge_queue"` bypass open.
   - `_mq_parse_tf` stripped trailing whitespace after unquoting rather than before, allowing `"ALLGREEN "` to normalize to `ALLGREEN`.

## Solution

1. **Declined `HEADGREEN` (CTO + CLO rulings) and documented primary semantics + re-open criteria** in `ADR-270` Addendum 2026-12-11, `ADR-032` Addendum 2026-12-11, `infra/github/README.md`, and `#` comments in `infra/github/ruleset-ci-required.tf` (keeping `scripts/followthroughs/mq-lever-e-verdict-12269.sh`'s `git log -G` pickaxe anchored on `#12495`).
2. **Hardened Guard-2 (`tests/scripts/test-audit-ruleset-bypass.sh`)** with:
   - `grouping_strategy == "ALLGREEN"` allowlist pin in `_mq_guard2`
   - `T-mq-1.m16` (`ALLGREEN -> HEADGREEN`, anchored HCL sed) + `T-mq-1.m16b` (`ALLGREEN -> ALLGREEN_UNSANCTIONED`, killing both denylist and substring mutants in one row)
   - `dynamic "merge_queue"` counting in `_mq_guard2`'s `nblk_tf` + `T-mq-1.m17` proving a same-file `dynamic "merge_queue"` goes RED
   - Whitespace-before-unquote ordering in `_mq_parse_tf` and `MQ_EXPECTED_OK` bumped `36 -> 39`.

## Prevention / Takeaways

- **Verify platform execution semantics against primary vendor docs before planning config flips.** Do not assume GitHub Merge Queue settings mirror third-party merge queues (Mergify/Graphite/Bors); web-search summaries can also echo your own public GitHub issue back as a source.
- **Pair every single-value allowlist guard with a non-obvious prefix/substring mutation row.** Testing only the obvious alternative enum (`HEADGREEN`) leaves denylist (`== "HEADGREEN"`) and substring (`!= *ALLGREEN*`) mutants alive; a single `ALLGREEN_UNSANCTIONED` row kills both.
- **Keep same-file and cross-file block-counting guards symmetric on HCL `dynamic` blocks.** When a surface-uniqueness check exempts the pinned `.tf` file, the pinned file's own multi-block counter must reject `dynamic "<block>"` just like cross-file scans do.
- **Never leak ephemeral session-only labels into permanent ADRs.** Inline concrete requirements instead of citing undefined subagent labels (`Condition C-1..C-4`).
