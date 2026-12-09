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

Plan: `knowledge-base/project/plans/archive/20261209-105413-2026-12-08-chore-merge-pr-phase7-paragraph-line-split-plan.md`.
Spec: `knowledge-base/project/specs/archive/20261209-105413-feat-one-shot-13602-merge-pr-phase7-line-split/`.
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
The gate's shape was ruled by the CTO agent on the #13709 review (rulings R1 to R6 in the spec's `decision-challenges.md`), after the review panel measured some 25 merge spellings that passed an anchored detector.
R6 set the contract and its residuals:

> The gate refuses a command that would run `gh pr merge|ready`, a GraphQL merge, arm, enqueue or ready mutation, or a `pulls/<n>/merge` call against a held PR: the words appear outside quotes, or in a quoted string or heredoc handed to `bash|sh|zsh -c`, `eval`, `xargs`, `watch`, or a `python|node|perl` `-c`/`-e` or heredoc. Quoted text given to any other command is a mention and passes. Out of scope, because the record and transcript are agent-writable and these shapes are deliberate: a quoted subcommand word; a command stored in a variable or a script file and run later; an executor not on that list; the REST branch-merge endpoint `repos/<o>/<r>/merges`; a PR in another repository (holds are per repository); and a go reused after a new push unless the command carries `--match-head-commit`.

Under R6's dissent (a missing ordinary executor is added to the list), fix rounds 2 and 3 added: executors are judged per pipeline, not per command, so an `xargs` in one segment does not turn another segment's quoted text into a run; and a pipeline stage that runs stdin as code (a shell or interpreter, `ruby` included, with no script operand; `xargs` or `parallel` running a shell, an interpreter or `gh`; a bare `parallel`) makes every earlier stage's quoted text a run.
Inline interpreter code that runs stdin lines as data (`perl -ne 'system $_'`) stays out of scope as a deliberate shape.

- **Store.** `session-state.sh record_hold <branch> <text>` writes one file per branch under `$(git rev-parse --git-common-dir)/soleur-session-state/holds/`, beside the existing lease files and outside the worktree.
  It holds the `Operator-authorizes:` line, the exact branch name and `recorded_at`.
  The write is a same-directory temp file renamed into place and read back whole, so a stale record or a concurrent writer reads as a failure.
  `read_hold` matches the stored branch exactly, `record_hold` refuses a key another branch owns, and outside a repository it refuses rather than writing where no hook reads.
- **Writer.** `soleur:one-shot` records the brief's hold right after it creates the worktree, keyed on the branch it just checked out, passing the line through a quoted heredoc.
- **Scope.** The gate is `.claude/hooks/pre-merge-rebase.sh`, a hook of this repository, registered for the Bash and Monitor tools.
  On a plugin user's repository the record is advisory until the hook is ported to `plugins/soleur/hooks/hooks.json` (follow-up #13759).
- **Detection.** On every command, a linear prefilter (`tr -d` of quotes, backslashes and backticks, then `merge`, `ready` or `enqueue`) lets almost every command through at once.
  The rest go to one shell-word tokenizer, `.claude/hooks/lib/sh-tok.pl` (the hook's `_sh_tok`), which joins backslash-newline (a plain newline stays a command separator) and finds candidates on the quote-stripped text: `pr merge`, `pr ready` (gh's `-R`/`--repo <o/r>` may sit between `pr` and the verb), a `pulls/<x>/merge` REST path, or the GraphQL `mergePullRequest`, `enablePullRequestAutoMerge`, `enqueuePullRequest` and `markPullRequestReadyForReview` mutations.
  It then reads the command as shell words to tell a run from a mention, as the contract above says; `$(...)` and backticks are code, also inside double quotes.
  Shell code an executor runs is read like the top level, so the quoted text of its own commands is a mention; interpreter code is not shell, so every quoted string in it is code.
  A `gh api` or `curl` call's quoted words and heredoc request body are read for the REST path and the mutations.
  A word it cannot parse is a run whose head is unknown; so is a tokenizer that outruns the gate's budget, and a tokenizer that exits non-zero is refused with its own cause while a hold exists.
  The same tokenizer gives the selector, the `-R` operand and the help bit to the gate, the hook's help pass-through and its same-repository `-R` check, so the three agree with perl; without perl the pre-tokenizer awk reads apply to the help pass-through, the selector and the `-R` check, and the gate refuses any `pr merge|ready`, `pulls/<n>/merge` or `PullRequest` match while a hold exists.
  A help invocation (`--help` or `-h` as a standalone unquoted word where an operand goes) runs nothing, so the gate lets it through, even when it names a held PR.
  The other exemptions are a command that only disarms auto-merge and a whole-command `gh pr ready --undo [<N>]`; both de-escalate.
- **Which holds apply.** The session's current branch whenever the command has a run, a target-less merge's branch (the session's, or `git -C <dir> branch --show-current` after a literal `cd <dir>`), and every PR head that resolves through `gh pr view` (a literal number, `#N`, URL or branch).
  A head that cannot be resolved (a `$N`, a number fed through `xargs` or a substitution, a GraphQL mutation, a target-less merge after `git switch|checkout`, a `gh` failure) fires the gate whenever any hold exists in the repository.
  A resolvable merge of an unheld PR is not gated by another branch's hold, unless the session's own branch is held.
  Lookups run one at a time, skip repeats, and stop once the verdict is known; the whole gate has one 30 s budget, and running out of it refuses.
  From a working directory outside any repository, holds are looked up in the repository the hook belongs to and in any literal `cd` target.
- **The go.** The owner's latest message decides: a `user` record with `origin.kind == "human"`, or a `queued_command` attachment with `commandMode == "prompt"` and a human origin (a message typed mid-turn), never a sidechain, meta, compaction summary, notification or subagent hand-back.
  So a stop typed after a go wins.
  It must be `go` (optionally followed by `,`, `.`, `!` or `:`, which a backtick may follow directly) and then only the command exactly as run (trimmed at both ends): bare, as one backtick span, or as one fenced block.
  A go that says anything else, such as "go fix the lint; do NOT run `<cmd>`", or that quotes two commands, is not a go.
  There is no normalization: a different flag, an added redirection or a bare invocation of a go'd `cd … && cmd` is refused.
- **Refusal.** The reason the agent sees names the cause, the held branch, the record path, the go grammar, and how a stale hold is cleared (absolute paths to the session-state CLI).
  It shows the whole command in a fenced block, with `--match-head-commit <headRefOid>` added when the command is one trailing merge (before a trailing `# comment`; one bounded `gh pr view` when the held head was found locally), so the go approves one head; a command over 4000 characters is "too long to authorize; run the merge as its own command", with a long body moved into `--body-file <path>`.
  It tells the agent to end its turn with exactly `Paused: session hold, waiting for your go on <command>.` (for a multi-line command: "on the fenced command above."), the stop the unkept-promise Stop hook accepts.
  A head that cannot be resolved lists the holds found and the self-serve fix: a literal PR number, or a target-less merge from the PR's own checkout.
  A command held only through the session's own branch says so: any merge or ready run from that branch needs the go.
  An unreadable record (`read_hold` rc 2) is refused before the transcript is read: "a go cannot lift this; the owner repairs or removes <record>", ending on `Paused: session hold, waiting for the owner to repair or remove <record>.`
- **After the go.** A held merge that passes skips the hook's origin/main sync, so the head the owner approved is the head that merges and a go'd `--match-head-commit` stays valid.
  If GitHub then rejects it as not up to date on a base with no merge queue, the agent syncs, pushes, and shows the owner the new command with the new `--match-head-commit`.
- **Planless read.** When `hold-gate-eval.sh` exits 2 because no plan can be read, the agent reads this record and names it as the standing hold (`ship/references/operator-holds.md` section 2).
- **Clear.** `clear_hold` removes the record only when `gh pr view <branch>` reads MERGED with `mergedAt` at or after `recorded_at`, or CLOSED with `closedAt` at or after `recorded_at` and the head branch gone from the remote (a closed PR can be reopened), with no clock tolerance, so a reused branch name's earlier PR cannot lift a new hold.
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
  The shapes named in the contract's out-of-scope list pass.
  Hijack resistance stays with credential custody (ADR-249 option F).

## C4

No C4 element change: no new actor, external system, container or store (the record sits beside the existing lease files in the git common dir), and no change to actor-surface access.
