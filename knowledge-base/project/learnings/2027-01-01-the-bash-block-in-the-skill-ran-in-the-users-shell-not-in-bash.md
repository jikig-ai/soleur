---
title: The bash block in the skill ran in the user's shell, not in bash
date: 2027-01-01
category: integration-issues
module: plugins/soleur/skills/ship
issue: 13693
pr: 15081
tags: [merge-watch, zsh, bash-3.2, macos, word-splitting, mapfile, timeout, guard-window, review]
---

# Learning: the bash block in the skill ran in the user's shell, not in bash

## Problem

The merge watch is a fenced `bash` block in a skill. An agent hands its text to the Monitor or Bash tool, and those tools run the user's own shell. On a Mac that is zsh, or bash 3.2.

The first version of PR 15081 gave every read a time limit through `nt() { $rs_to bash -c '"$@"' nt "$@"; }`, with `rs_to="timeout -k 5 60"`. All 5,387 fixture checks were green, 29 of 29 mutations gave the listed result, and shellcheck was silent. In zsh the same block failed every read and stopped on tick 3, because zsh does not split an unquoted variable: it looked for one command named `timeout -k 5 60`. In bash 3.2 `mapfile` does not exist, so the required checks were lost, queue mode went off, and an armed PR was synced. That is the event the PR was written to prevent.

## Solution

- `lim <seconds> <command>...` takes the binary from a variable that holds one word, and writes the options out.
- `while IFS= read -r` loops replace `mapfile`.
- A source guard refuses `mapfile`, `readarray`, `declare -A`, `local -n` and an unquoted `$rs_to` in both copies.
- Both copies ran in real zsh 5.9, bash 3.2 and bash 5 with stand-in clients, in seven states up to the 90-tick timeout, and gave the same output. The containers `zshusers/zsh:5.9` and `bash:3.2` need nothing installed and take about 20 seconds.

## Key Insight

The fence says `bash`, the suite runs `bash`, and the linter reads `bash`. None of the three is the shell that runs the text. Ask which program executes a prescribed command on the customer's machine, and run it there once before you trust a suite that assumes the answer.

Two seats found this by reading, and both wrote "P3 if the tool always runs bash". Nobody had checked. One container run settled it.

## Session Errors

1. **A guard that was narrower than its name.** The first form of the network-call guard missed `VAR=x git fetch`, `git -C . fetch`, `elif git fetch` and `git remote update`, and its comment said that every child script carries its own limit, which was false for two. **Recovery:** the guard finds a call anywhere in a line, a self-check feeds it nine spellings, and the unlimited children must run under `lim`. **Prevention:** give a source guard a probe file with the spellings it must see, and count the result.
2. **A table that proved `needs:`, not "will fail".** The derivation called every needed job a feeder, also one whose result the required job never reads. **Recovery:** the test also asks whether the owner runs after a failure and reads the result. **Prevention:** compare the printed sentence with what the derivation checks.
3. **Deleting "duplicate" rows lost coverage.** Rows FD2 to FD4 looked like repeats of the lookup suite, but they were the only ones with two required checks. **Recovery:** FD1 now has two. **Prevention:** before deleting a row, name the edit that only it catches.
4. **One edit dropped a probe line while adding another.** The count check caught it. **Prevention:** none needed beyond the count.
5. **Real-shell comparison overwrote its own output.** A counter was raised inside a pipeline's subshell, so four cases wrote one file and three comparisons looked missing. **Recovery:** the case number is an argument. **Prevention:** a comparison must fail on a missing file, as this one did.
6. **Full suites on a machine at load 60 to 120.** Three long runs were started before anybody read the load, although the operator had said to rely on CI. **Recovery:** they were stopped, and only the changed rows ran, on the old and the new tree. The difference of the two counts gave the exact new floor. **Prevention:** read the load first; under a "rely on CI" order run changed rows only.
7. **The session restarted with two seats running.** Both continued from their transcripts. **Prevention:** none; `SendMessage` is the recovery.
8. **A hook refused a combined command** that held no commit but looked like one. **Recovery:** one step per call. **Prevention:** do not pipe a script into `bash -s` in a call that also names git plumbing options.

## Related

- [2026-12-31-many-passages-described-one-export-and-each-review-round-corrected-only-the-one-it-found.md](2026-12-31-many-passages-described-one-export-and-each-review-round-corrected-only-the-one-it-found.md)
- Rule for watches: `plugins/soleur/skills/ship/references/monitor-hygiene.md`

## Tags

category: integration-issues
module: plugins/soleur/skills/ship
