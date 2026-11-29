---
title: Remediation text a gate prints is code, and a pin must read the decoded value
date: 2026-11-29
category: workflow-patterns
module: ci-gates
tags: [kb-archive, review, remediation-text, mutation-testing, pins, verification]
related:
  - workflow-patterns/2026-11-29-an-outage-is-not-a-hold-re-read-the-deploy-pin-before-arming-a-merge.md
---

# Learning: remediation text a gate prints is code, and a pin must read the decoded value

## Problem

PR #13143 added a required CI check (`kb-archive`) whose exit code was right from the first review panel on. Four review
passes still found a P2 in the steps it prints, never in the verdict (a verification pass between rows 2 and 3 is left
out: its fix, `0ce3f642b2`, added the `archive/` exclusion that row 4 reports):

| Pass | P2 |
|---|---|
| full panel | the restore command named `origin/main`, which does not clear the check once main moved the file |
| fix round | the steps said "commit" once, at the end; archive-kb reads commits, so it archived the sibling file anyway |
| panel on the fix diff | a renamed sibling file had no correct step, and `git rm` then went green with the old name deleted |
| verification of that fix | an `archive/` exclusion in the printed list hid deletions, so the steps could drop archived files with the gate green |

The first fixes closed the instance. Row 3's fix (`80ea84ee1c`) closed the class: print one command that lists every
change with its status, and one rule per status (`A`: `git rm`; `M`, `T`, `D`: restore from the merge base). The suite
then extracts those commands from the gate's output and runs them on a fixture holding every status. Row 4's fix
(`4b29419ace`) removed the leftover exclusion and added the fixtures that would have caught it.

## Solution

1. Derive the steps from the data the gate already has (`--name-status`), instead of naming file kinds in prose.
2. Extract each printed command in the suite, run it literally, and compare the resulting tree with the base.
3. Pin the block whose widening no fixture set can enumerate (the census and both exempt predicates) as text, and keep
   the fixtures for behaviour.
4. Read decoded values in a pin. `json.dumps` turns a newline into `\` + `n`, so `\bgithub` did not match a token at the
   start of a line of a block scalar. Walk the parsed leaves.
5. Keep regex alternatives disjoint: `(?:'[^']*'|.)*?` backtracks exponentially on an unclosed `${{`; `[^']` does not.

## Key Insight

A gate's failure text is executed, by an agent, on a tree the author did not picture. It needs the same fixtures, mutants
and closed input domain as the verdict. When two rounds in a row find a P2 in the same prose, stop adding cases to the
prose and make it a function of the diff.

## Session Errors

1. **Deploy facts changed while being recorded** (forwarded from the plan phase): a cancelled deploy was re-run to success an hour later. Recovery: corrected with the attempt number. **Prevention:** the sibling learning; re-read in the arming step.
2. **The printed remedy drew a P2 in four passes.** Recovery: status-driven steps. **Prevention:** execute every printed command in the gate's own suite from the first commit, over every `--name-status` letter.
3. **A verifier was told a commit was pushed when the commit hook had blocked it.** Recovery: the verifier checked the remote and said so; committed, then asked it to confirm the sha. **Prevention:** send a verification request in a later call than the push it depends on, with the sha that push printed.
4. **A verified diff hash did not reproduce** because `git diff HEAD` used `diff.mnemonicPrefix` and the commit-to-commit diff did not. Recovery: re-read the commit. **Prevention:** compare trees or blob ids (`git rev-parse <sha>^{tree}`), not diff text.
5. **`completion-floor.sh --phase review` reads only the tip commit**, so emitting the fix-round trailer after the branch trailer failed it. Recovery: re-emitted both with the branch trailer last. **Prevention:** emit the fix-round trailer first.
6. **`cd $VAR` in the same call as `git commit` was denied** by the secret-scan hook. Recovery: separate calls. **Prevention:** covered by the hook's own message.
7. **An ADR list item indented one space broke markdown-lint in CI.** Recovery: fixed. **Prevention:** run `bash scripts/markdown-lint.sh --repo-sweep` before pushing a Markdown edit (hook-covered only where lefthook runs).
8. **A fixture builder with `git rm -rq` tripped the repo-wide rm ratchet.** Recovery: named the files. **Prevention:** run `fixture-relative-assert.test.sh` with every fixture edit.
9. **A review seat's git shim created stray directories in the worktree.** Recovery: the seat removed exactly those and reported it. **Prevention:** shims resolve `/proc/self/fd` inside a sandbox only.
10. **Two repo-wide guards reddened the ready CI run** (a pipe into `grep -q` in the new suite, and a release-run query in the sibling learning that named no arm). Neither had run locally: the affected run degrades to the full battery when the runner's list changes, and it was stopped. Recovery: fixed both and re-ran them. **Prevention:** when the full battery is left to CI, still run the repo-wide sweeps (`.claude/hooks/grep-q-pipe-guard.test.sh` for scripts, `plugins/soleur/test/workflow-run-deploy-invariants.test.sh` for release queries, which also reads learnings under `knowledge-base/`) before marking ready.

Not routed into a skill in this PR: an edit under `plugins/soleur/` starts a production deploy, which this PR must not do.
