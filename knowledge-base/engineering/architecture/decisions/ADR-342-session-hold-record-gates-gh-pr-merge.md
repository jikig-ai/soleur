---
title: A session-hold record gates gh pr merge in the pre-merge hook
status: accepted
date: 2026-12-08
issue: 13614
amends: none
supersedes: none
related_adrs: [ADR-249, ADR-289]
---

# ADR-342: A session-hold record gates `gh pr merge` in the pre-merge hook

Plan: `knowledge-base/project/plans/2026-12-08-chore-merge-pr-phase7-paragraph-line-split-plan.md`.
Spec: `knowledge-base/project/specs/feat-one-shot-13602-merge-pr-phase7-line-split/`.
Source: the approved #13614 retrospective proposals `retro-13659-session-hold-hook` and `retro-13659-planless-hold`.

## Context

An operator can start a session with a merge hold: "every `gh pr merge` and `gh pr ready` needs my own typed go naming the exact command".
Until now that hold lived only in prose: the brief, the plan's `Operator-authorizes:` line, and the conversation.
The session that shipped #13659 lost it twice.
After a context compaction the summary carried the hold as a sentence, and the agent treated "continue without asking" as clearing it.
A plan-less ship has no plan for `hold-gate-eval.sh` to read, so its evaluator exits 2 before it sees any hold.
`AGENTS.rules.md` `hr-menu-option-ack-not-prod-write-auth` said the rule was "never hook-gated", which was true and was the gap.

## Decision

A branch-keyed record is the one durable carrier of a session merge hold.

- **Store.** `session-state.sh record_hold <branch> <text>` writes one file per branch under `$(git rev-parse --git-common-dir)/soleur-session-state/holds/`, beside the existing lease files and outside the worktree.
  It holds the `Operator-authorizes:` line and the exact branch name.
  `read_hold` matches the stored branch exactly, and `record_hold` refuses a key that another branch already owns.
- **Writer.** `soleur:one-shot` records the brief's hold right after it creates the worktree, keyed on the branch it just checked out.
- **Gate.** While a record exists for the PR's `headRefName`, `.claude/hooks/pre-merge-rebase.sh` denies `gh pr merge` (including `--auto` and the REST merge `PUT`).
  It allows the command only when the owner's latest genuine human message starts with `go` and names that exact command, compared after normalizing whitespace.
  A genuine human message is a transcript user record with `origin.kind == "human"`, not a sidechain, not meta and not a compaction summary.
  A delegation, a task notification or a summary never satisfies it.
- **Planless read.** When `hold-gate-eval.sh` exits 2 because no plan can be read, the agent reads this record and names it as the standing hold (`ship/references/operator-holds.md` section 2).
- **Clear.** `clear_hold` removes the record only after `gh pr view` reports the PR MERGED; postmerge Phase 7 and `worktree-manager.sh cleanup-merged` call it.
- **Sync.** `sync-pr-behind.sh` does not sync a BEHIND, disarmed, all-required-green PR on a merge-queue base while its hold is recorded, since a merge go is the only thing it is waiting for.

## Considered options

- **Prose-only holds (status quo).** Failed in the session that shipped #13659; a compaction summary paraphrases a hold into a suggestion.
- **Plan-only holds.** No plan exists in a plan-less ship, which is exactly where the hold was lost.
- **ADR-289 Option E (byte-identical execution hook for delegated acts).** Different purpose: it proves a delegate ran the approved bytes, not that the owner approved the act.
- **ADR-249 Option D (hookify-style ack).** An ack an agent can write is not an owner's go.

## Consequences

- A merge hold now survives compaction and a plan-less ship.
- `hr-menu-option-ack-not-prod-write-auth` names the gate instead of saying it is not hook-gated.
- **Residual, stated plainly.** This is a seatbelt against the agent's own drift, not hijack resistance.
  An agent can delete the record file or the hook, or merge through a path the hook does not parse.
  Hijack resistance stays with credential custody (ADR-249 option F).

## C4

No C4 element change: no new actor, external system, container or store (the record sits beside the existing lease files in the git common dir), and no change to actor-surface access.
