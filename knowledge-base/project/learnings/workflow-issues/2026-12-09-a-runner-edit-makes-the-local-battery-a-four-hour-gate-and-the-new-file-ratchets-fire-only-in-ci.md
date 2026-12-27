---
title: A runner edit makes the local battery a four-hour gate, and the new-file registry ratchets then fire only in CI
date: 2026-12-09
category: workflow-issues
module: scripts/lib/test-affected-paths.sh, scripts/pre-push-ratchet-lane.sh, plugins/soleur/skills/ship
tags: [battery, ratchet-lane, registry-ratchets, runner-changed, merge-conflicts, review-evidence, semgrep]
related_pr: 13751
related_issues: [13794, 13795, 13796, 13707]
---

# Learning: a runner edit makes the local battery a four-hour gate, and the new-file registry ratchets then fire only in CI

## Problem

PR #13751 (inngest pre-destroy interlocks, 31 files) took 12 CI cycles and about 4.8 hours from ready to merge (23:12Z to about 04:01Z). The cycles trace to six causes:

1. Four repo-global registries need a row when a PR adds a test or lib file: the corpus weight budget (`suite-durations.tsv` plus `suite-shard-legs.tsv`), the P1b fixture-relative baseline, the PRODUCER_JOIN table with `PJ_TRIPLES` in `grep-q-pipe-guard.test.sh`, and the fixture-env-adoption ceiling. A file-selected suite run cannot see them.
2. The PR also appended two path strings to an edge array in `scripts/lib/test-affected-paths.sh`. Any non-registration hunk in that file makes the affected-tests gate announce a FULL run of about 255 minutes. On a loaded host it was killed (rc=137) after 331 suites, before reaching the P1b and pipe-guard suites. The one registry that did run (weight budget) reddened locally, after the push.
3. The ratchet lane, which does cover weight and P1b, was not yet a ready-gate. #13707 made it one and reached the branch only through the third main merge, after ready.
4. Three DIRTY merges on hot registries: a markdown bullet list, a JSON ledger row, and a single-line 9.7 KB regex alternation (`PROMOTED_FILES`). Each restarted CI (36 to 55 minutes).
5. Two CI-only reds with no local reproduction: a CodeQL `js/incomplete-sanitization` finding on a hand-escaped regex, and a `tsc` TS2769 error on a spawn env in a test file.
6. Two reds on optional or flaky suites: `argv-bearer-sweep` copy 7 (#13795), and `luks-monitor-install.test.sh` hitting its 360 s bound twice on CI, 100 s locally, committed weight 234 s (#13796).

Separately, process friction: the Review-Evidence `seats=` list was typed from memory and re-posted; semgrep segfaulted at the host's 16 MiB stack and the workaround was rediscovered 3.5 hours later after a compaction dropped it (#13794); several hook blocks cost a call each (below).

## Root cause

- A guard that compares against a repo-global registry is blind to any partial run, and a partial run is all a loaded host can finish. The FULL fallback exists so a runner edit cannot silently narrow coverage, but a pure append of a path can only widen it.
- "Skippable local gate" and "gate that cannot finish" look the same to the ship skill: both end in "defer to CI".
- Hot registries that every PR in an area touches are laid out so independent additions collide.

## Solution / prevention (all pending-operator)

- Proposal 01: treat a pure append to an edge array as bounded; decline to launch a FULL battery whose estimate exceeds the budget; after a killed battery, name the unrun ratchets.
- Proposal 02: a lane member for pipe-guard (conditional on new files) and a lane test that reports all three new-file ratchets in one run.
- Proposal 03: a semgrep health probe that scans; the gate raises the stack and names `-11`.
- Proposal 04: `seats=` printed by a command and validated against the seat registry.
- Proposal 05: one-entry-per-line `PROMOTED_FILES`; lane run after hand-resolving DIRTY.
- Candidate hard rule (needs the operator and the rule-id process): when a PR adds a test or lib file, the author runs the ratchet lane (or the three named ratchets) before the first push of that file, not after CI.
- Candidate workflow gate: a battery log that ends with `reason=failed-before-budget` counts as "ran nothing" for the registry ratchets, whatever the PR body says about partial coverage.

## Hook and tooling frictions seen (none needs a rule on one observation)

- The words "doppler secrets set" inside a Python heredoc string (a row explanation) were blocked by `.claude/hooks/doppler-secrets-delete-redirect.sh`, which greps the whole command text with no command-position anchor and no heredoc stripping (transcript line 12832). The git-stash guard in `.claude/hooks/guardrails.sh` does strip heredocs and anchor; the doppler hook could reuse that scan helper. The same defect class hit the forensics run that wrote this note: a heredoc that merely quoted the process-grep flag was blocked by the matching hook. Two independent instances now exist, so a test in the hook's own suite is justified (see Test additions below).
- `git stash list` appended to a scan command was blocked (line 10888). The call served no purpose; the block is the intended behavior.
- A process-grep with the full-command flag was blocked (line 9689); the block message names the supported helper.
- A `gh pr merge` line with a trailing pipe was blocked because the gate cannot prove which head merges (line 11867); the message names the supported shape.
- `gh issue create` needed a milestone plus a filing exit; the first filing was refused twice (lines 6552, 6563) and a later one once (line 11248). The compaction summaries then carried the rule forward.

## Test additions (proposal)

- `.claude/hooks/doppler-secrets-delete-redirect.test.sh` (or the existing guardrails test file): a case where the forbidden words appear only inside a heredoc body or a quoted string must pass; a case where the command is really invoked without the output redirect must still be denied.

## Session errors (for wg-every-session-error-must-produce-either)

1. Battery killed (137): proposals 01 and 02.
2. Evidence seat list from memory: proposal 04.
3. Semgrep -11: proposal 03.
4. Three DIRTY merges: proposal 05.
5. CI-only CodeQL and tsc reds: no proposal; one observation each, already fixed in the PR (commits 8669f3d26e and 1e62a2bf70).
6. Flake and bound timeout: filed (#13795, #13796). A later ratio check between a suite's committed weight and its per-suite bound is possible (234 s against a 360 s default is 65 percent; the runner's own comment asks for a bound of at least 1.5 times the worst observed).

Tag: pending-operator.

## Correction (2026-12-10, review of #13876)

The text above is the operator-approved proposal, kept as written. Two timings in the Problem section are
wrong when checked against git and the PR timeline:

- The PR's only `ready_for_review` event is 00:23:28Z, so ready to merge (04:00:41Z) took about 3.6 hours.
  23:12Z is the start of the push-and-CI cycle; from there to merge is the 4.8 hours.
- #13707 (463493f644) reached the branch through its last main merge, 9a6a715ac6 (02:55Z), which is the
  fourth main merge after ready, not the third.
