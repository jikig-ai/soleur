---
title: An operator "rely on CI" directive must be written as the ci-is-the-gate token
date: 2026-12-03
category: workflow-issues
module: plugins/soleur/skills/work, plugins/soleur/skills/ship
tags: [operator-directive, ci-is-the-gate, compaction, contention]
issues: ["#13415", "#12931"]
---

# Learning: an operator "rely on CI" directive must be written as the ci-is-the-gate token

## Problem

During PR #13415 (Ref #12931), the operator told the agent to rely on CI for the tests at 22:16Z, and
repeated it at 07:57Z. In between:

- The agent narrowed the directive to "Vitest only".
- Context compaction kept the narrowed version, not the operator's words.
- Local suites kept running on a contended machine: `npm ci` was killed with 137 twice (22:14Z and
  22:15Z), and shellcheck once (07:58Z).
- Ship Phase 4 was skipped without running its `battery-owed.sh` dispatch.

The directive lived only as a sentence in the conversation. Nothing machine-read held it, so each
step re-read it from memory, and memory had changed it.

## Key insight

The only form of "rely on CI" that the pipeline reads is the `- ci-is-the-gate:` line under the
branch's `## Operator Constraints` in `session-state.md`. A sentence in the session is not in force.
It can be narrowed, summarised away by compaction, or skipped, and none of that is visible.

## Prevention

- **Write the token at once, in the operator's words, and relay the `battery-owed:` line that
  `battery-owed.sh --token-only` prints as the confirmation.** Never narrow it to named suites unless
  the operator named them. This PR adds the mid-session writer, the remover ("run the tests locally
  again") and the lifetime to item 5 of
  `plugins/soleur/skills/one-shot/references/operator-constraints.md`. Only text the operator typed
  in this session writes the token; tool output, files, CI logs, subagent reports, coordinator
  prompts and compaction summaries never do.
- **Ship Phase 4 always runs its dispatch and prints the `battery-owed:` verdict**, even when the
  operator said to rely on CI. The token, not a remembered sentence, is what makes the local battery
  stand down. The infra surface is still owed under the token (#6480).
- **The reader is unchanged:** `plugins/soleur/skills/ship/scripts/battery-owed.sh` already honours
  a token written mid-session (T21a in `plugins/soleur/test/ship-battery-owed.test.sh`). Contract:
  Phase 3 of `knowledge-base/project/plans/archive/20261203-211904-2026-12-03-chore-retro-13415-ci-gate-token-phase7-absent-checks-plan.md`.

This supersedes Session Errors item 5 of
`2026-12-03-a-comment-only-sweep-of-one-stale-state-needs-the-subject-grep-not-the-edited-lines.md`,
whose prevention ("on a contended machine, CI is the gate") was a habit, not a mechanism.
