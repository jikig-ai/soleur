---
title: A session-hold record gates gh pr merge and ready in the pre-merge hook
status: accepted
date: 2026-12-08
issue: 13614
amends: none
supersedes: none
related_adrs: [ADR-249, ADR-289]
---

# ADR-342: A session-hold record gates `gh pr merge` and `ready` in the pre-merge hook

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
The gate stops an ordinary mistaken merge or ready; the hold record and the transcript are agent-writable files, so a deliberate bypass is out of scope.
Its claim is that, and no more.
The gate's shape was ruled by the CTO agent on the #13709 review (rulings R1 to R5 in the spec's `decision-challenges.md`), after the review panel measured some 25 merge spellings that passed an anchored detector.

- **Store.** `session-state.sh record_hold <branch> <text>` writes one file per branch under `$(git rev-parse --git-common-dir)/soleur-session-state/holds/`, beside the existing lease files and outside the worktree.
  It holds the `Operator-authorizes:` line, the exact branch name and `recorded_at`.
  The write is a same-directory temp file renamed into place and read back whole, so a stale record or a concurrent writer reads as a failure.
  `read_hold` matches the stored branch exactly, `record_hold` refuses a key another branch owns, and outside a repository it refuses rather than writing where no hook reads.
- **Writer.** `soleur:one-shot` records the brief's hold right after it creates the worktree, keyed on the branch it just checked out, passing the line through a quoted heredoc.
- **Scope.** The gate is `.claude/hooks/pre-merge-rebase.sh`, a hook of this repository, registered for the Bash and Monitor tools.
  On a plugin user's repository the record is advisory until the hook is ported to `plugins/soleur/hooks/hooks.json` (follow-up issue).
- **Detection, fail-closed.** On every command, the gate blanks heredoc bodies, removes quotes, backslashes, backticks and `$(`, then matches anywhere: `pr merge`, `pr ready`, a `pulls/<x>/merge` REST path, or the GraphQL `mergePullRequest`, `enablePullRequestAutoMerge`, `enqueuePullRequest` and `markPullRequestReadyForReview` mutations.
  A command that only mentions one is refused too; that cheap refusal is accepted.
  The one exemption is a command that only disarms auto-merge, and a `--help` invocation merges nothing.
- **Which holds apply.** The hook's current branch, and every PR head that resolves through `gh pr view` (a literal number, `#N`, URL or branch).
  A head that cannot be resolved (a `$N`, a GraphQL mutation, a target-less merge after `cd`/`switch`/`checkout`, a `gh` failure) fires the gate whenever any hold exists in the repository.
  A resolvable merge of an unheld PR is not gated by another branch's hold.
- **The go.** The owner's latest message decides: a `user` record with `origin.kind == "human"`, or a `queued_command` attachment with `commandMode == "prompt"` and a human origin (a message typed mid-turn), never a sidechain, meta, compaction summary, notification or subagent hand-back.
  So a stop typed after a go wins.
  It must start with `go` followed by whitespace, `:` or the end, and contain the command exactly as run (trimmed at both ends) as a backtick span, a fenced block, a line, or the text after `go`.
  There is no normalization: a different flag, an added redirection or a bare invocation of a go'd `cd … && cmd` is refused.
- **Refusal.** The reason the agent sees names the cause, the held branch, the record path, the exact command to show the owner, the go grammar, and how a stale hold is cleared.
- **After the go.** A held merge that passes skips the hook's origin/main sync, so the head the owner approved is the head that merges and a go'd `--match-head-commit` stays valid.
- **Planless read.** When `hold-gate-eval.sh` exits 2 because no plan can be read, the agent reads this record and names it as the standing hold (`ship/references/operator-holds.md` section 2).
- **Clear.** `clear_hold` removes the record only when `gh pr view <branch>` reads MERGED or CLOSED for a PR created at or after `recorded_at` (five minutes of clock tolerance), so a reused branch name's earlier PR cannot lift a new hold.
  Postmerge Phase 7 and `worktree-manager.sh cleanup-merged` call it.
- **Sync.** In its standalone loop only, `sync-pr-behind.sh` does not sync a BEHIND, disarmed, all-required-green PR on a merge-queue base while its hold is recorded; `--step`, `--step --fence` and `--queue-wait` are unchanged.

## Considered options

- **Prose-only holds (status quo).** Failed in the session that shipped #13659; a compaction summary paraphrases a hold into a suggestion.
- **Plan-only holds.** No plan exists in a plan-less ship, which is exactly where the hold was lost.
- **ADR-289 Option E (byte-identical execution hook for delegated acts).** Different purpose: it proves a delegate ran the approved bytes, not that the owner approved the act.
- **ADR-249 Option D (hookify-style ack).** An ack an agent can write is not an owner's go.

## Consequences

- A merge hold now survives compaction and a plan-less ship.
- `hr-menu-option-ack-not-prod-write-auth` names the gate as a pre-merge mistake guard instead of saying the rule is not hook-gated.
- **Residual, stated plainly.** This is a seatbelt against the agent's own drift, not hijack resistance.
  An agent can delete the record file or the hook, append to its transcript, or run a merge through a tool this hook does not see.
  A renamed branch leaves its record behind; the cost is a refusal the owner clears with a go or by removing the file.
  A session whose working directory is not in the repository skips the gate.
  Hijack resistance stays with credential custody (ADR-249 option F).

## C4

No C4 element change: no new actor, external system, container or store (the record sits beside the existing lease files in the git common dir), and no change to actor-surface access.
