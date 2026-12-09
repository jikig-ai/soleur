---
title: A language reviewer that runs the project's linter executes the change it reviews
date: 2026-11-27
category: security-issues
module: review agents (plugins/soleur/agents/engineering/review/typescript-reviewer.md)
tags: [review, agents, typescript, eslint, supply-chain, tooling]
issues: []
---

# A language reviewer that runs the project's linter executes the change it reviews

## Problem

The first draft of `soleur:engineering:review:typescript-reviewer` told the seat to run "read-only
checks" — `tsc --noEmit`, `eslint .`, `prettier . --check`, `biome ci .` — when dependencies were
installed. Review checks out the PR, so every one of those runs code the PR controls:
`eslint.config.mjs` and Prettier plugins are plain JavaScript, and a PR can commit
`node_modules/.bin/tsc` itself. "Read-only" described what the tools write, not what they execute.
No earlier review agent ran project tooling, so nothing in the repo flagged the new shape.

Two sibling traps in the same draft: the seat read the project's conventions (`tsconfig`,
`AGENTS.md`) from the PR head, so a change could relax its own rubric; and the skill's command table
used bare `npx tsc`, which with no local TypeScript silently installs the unrelated `tsc` package in a
non-TTY shell (measured: `npx --no-install tsc` refuses with "npx canceled due to missing packages").

## Solution

The reviewer runs no project tooling; it reads conventions from the base branch
(`git show origin/main:<path>`) and takes type-check/lint verdicts from CI results. The skill's
commands use `npx --no-install <bin>`, and its Biome install adds `typescript` and `@types/node`.

## Key Insight

For any review seat, ask what the instruction EXECUTES, not what it writes: a linter's config is
code from the change under review. Verdicts about the change should come from CI, which runs in a
sandbox the PR cannot reach into the reviewer's credentials from.

## Session Errors

1. **Concurrent-subagent cap hit three times** (shared machine, ten parallel items) — Recovery:
   retried later or did the seat's checks inline. Prevention: batch spawns at ≤2 when siblings run.
2. **New agent not spawnable in its own PR's review** (`Agent type … not found`: the session loads
   the plugin from the main checkout) — Recovery: ran it as `general-purpose` reading its definition
   file. Prevention: dogfood a branch-new agent that way by default.
3. **A bare agent leaf (`typescript-reviewer`) in review prose failed `harness-parity-tree`** twice —
   Recovery: wrote the registry id. Prevention: run `harness-parity-tree.test.ts` after any prose
   edit that names an agent.
4. **Python file rewrite dropped the test file's exec bit** (100755 → 100644) — Recovery:
   `git update-index --chmod=+x`. Prevention: check `git diff --summary` for mode changes before commit.
