---
title: "Draft CI hid three ratchets, and a generated header cost three merge conflicts"
date: 2026-12-01
category: workflow-issues
tags: [ci, draft-light, ratchets, merge-queue, generated-files, suite-shards]
module: scripts/followthroughs
issue: 12787
pr: 13216
---

# Learning: draft CI hid three ratchets, and a generated header cost three merge conflicts

## Problem

PR #13216 added one probe and its suite. It had a full review panel, two fix rounds, and green draft CI. Draft CI skips
the scripts shards, and the local battery had been refused. The first full run at ready was red on three repo-global
ratchets, all caused by the diff: the grep-q pipe guard (a `jq` stub on PATH), the fixture-relative baseline (a trap's
`rm -rf` above its `mktemp`) and the kb-consumers baseline (one hop into `betterstack-query.sh`).

Afterwards the branch conflicted with main three times, and the merge queue removed it once (`removal=merge_conflict`).
The only conflicting files were `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv`. Each round cost a full
CI cycle.

## Solution

The stub row now breaks the selector through the probe's own lib override, so no new producer pair exists. The two
baselines were regenerated with their documented `--write-baseline`.

For the tables: take main's copies, run `regenerate-shard-manifest.py --incremental --write`, then put main's
`# generated-at=` line back. The diff becomes one row out and one row in, and a sibling's regeneration merges cleanly.

## Key Insight

**A PR that adds a suite should run the repo-global ratchets by name before ready**, because neither draft CI nor the
suite itself reaches them: `.claude/hooks/grep-q-pipe-guard.test.sh`, `plugins/soleur/test/fixture-relative-assert.test.sh`,
`scripts/test-affected-kb-consumers.test.sh`.

**A timestamp in a committed generated file makes every pair of PRs that regenerate it conflict**, whatever rows they
touch. `git merge-tree` over the rows would have been clean.

## Session Errors

1. **Three ratchets found only at ready.** Recovery: one fix commit, two seats, fresh evidence. **Prevention:** run the
   three suites above when a diff adds a `.sh` under `scripts/` or a new registration.
2. **The generated header conflicted three times before it was named.** Recovery: keep main's header. **Prevention:** name
   the recurring file at the second conflict.
3. **`gh` hung for hours under memory pressure (`gh --version` too).** Recovery: a copy of the binary ran at once; the
   original recovered after the pressure passed. **Prevention:** test `gh --version` before reading silence as a CI state.
4. **The archive hook refused an arm call that began with `cd "$VAR"`-style text.** Recovery: re-issued from the worktree
   without `cd`. **Prevention:** run the documented arm block alone in its call.

## Tags

category: workflow-issues
module: scripts/followthroughs
