---
title: The merge brought in a reader my census had never seen, and ten seats missed the rows it could not match
date: 2026-12-13
category: workflow-issues
module: scripts/workflow-consumer-suites.sh, ship ready flow, review escalated panel
tags: [census, fail-closed-registry, merge-main, structural-enumeration, pipefail, git-identity, cla]
pr: 13966
issues: [13762, 14072, 14077]
---

# Learning: the merge brought in a reader my census had never seen, and ten seats missed the rows it could not match

## Problem

PR #13966 adds a fail-closed registry, `scripts/workflow-consumer-census.tsv`, plus a selector that refuses any
workflow-reading suite the registry has not classified. During the escalated fix round, four separate things went wrong:

1. **A merge of `origin/main` brought in a new reader.** #13894's `tests/scripts/test-bastion-host-replace-gate.sh`
   globs the live `.github/workflows/`. On the merged tree `--census-check` exited 2 with `census-unclassified`, so
   the PR's own L2 row, and with it the required `test` check, would have gone red. The scan, the panel and the
   lead had all looked at the branch before the merge.
2. **`cla-check` went red.** Seven fix-agent commits were authored `a <a@b>`. The operator's global XDG git config
   (`~/.config/git/config`) had gained `user.name = a` / `user.email = a@b` on the same day. No tracked file writes
   that value (#14077).
3. **Ten adversarial seats missed a P1 that one structural-enumeration seat found.** Four `exclude named-file:` rows
   reach their workflow only through a composed path (`for wf in a.yml` joined to the directory). The selector's
   name match needs the literal `.github/workflows/<name>`, so it never selected those rows, and nothing in the
   lane's output named them.
4. **The first version of the new census rule refused 10 rows instead of 4.** It used
   `grep -v '^#' f | grep -qE …` under `set -o pipefail`. `grep -q` exits on the first match, the upstream grep
   takes SIGPIPE, and the pipeline's 141 negated to "no match". So every file with a hit counted as missing one.

## Solution

1. Classify the new reader. Its 46,993 ms would not fit in the 11 s of budget headroom, so it became an
   `exclude cost:` row. After that, the ready doc's routing rule changed: a selector exit-2 line is always fixed on
   the branch, because the selector reads only this checkout and `workflow-consumers` has no CI check to quarantine.
2. Rewrite the author identity only (`git filter-branch --env-filter` limited to `a@b`). Every tree was checked
   byte-identical (`git log --format=%T` before and after) before the force-push with lease.
3. `--census-check` now refuses a `named-file` row unless EVERY `<name>.yml` its reason names passes the
   selector's own name-match grep on the row's file (comments included, as the name match reads them). A symlink,
   an unreadable file or a reason naming no workflow is refused too (S15n, S15o, mutants M35 and M36). Six rows were
   reclassified as `census` or `exclude cost:`, or had their reason corrected. The first version accepted any
   literal workflow path and comments-excluded; round 2 of the panel showed it passed a row whose file spelled
   `ci.yml` while its generator read `infra-validation.yml`.
4. The per-workflow check uses `grep -q` on the file directly with its rc read (2 = unreadable), never a pipe, so
   no SIGPIPE. (The interim version was one `awk` pass with `END { exit !f }`, for the same reason.)

## Key Insight

A fail-closed registry is a property of the merged tree, not of the branch: every merge of main is a new input to it.
A branch that adds the registry has to re-run the registry check after each `git merge origin/main`, before the
panel, and treat a new `unclassified` line as branch work.

Second insight: when a guard covers a category through ANOTHER mechanism (here, `named-file` is covered only by the
name match), it needs a check that each member can actually reach that mechanism. Adversarial seats read the rows
they are shown; an enumeration seat asks which rows the mechanism can see.

## Session Errors

1. **`cla-check` red: 7 commits authored `a <a@b>` from a polluted global XDG git config.** Recovery: identity-only
   rewrite, trees verified identical, force-push with lease. **Prevention:** #14077 (find the writer; add a local
   identity check on `origin/main..HEAD` before push). The operator's global config still holds the two lines;
   no agent edited it.
2. **`lint-bot-statuses` red: an AFFECTED block declared a file-prefix glob (`glob:scripts/suite-durations*.tsv`).**
   Recovery: `glob:scripts/*suite-durations*.tsv` (the head before the first `*` ends in `/`). **Prevention:** after
   editing `scripts/lib/test-affected-paths.sh`, run `bash scripts/lint-orphan-test-suites.sh` (CI's
   `lint-bot-statuses` covers it).
3. **The PR's census went red after merging main (a reader from #13894).** Recovery: an `exclude cost:` row.
   **Prevention:** re-run `scripts/workflow-consumer-suites.sh --census-check` after every merge of `origin/main`,
   before spawning seats. The ready doc now routes such a line to a branch fix.
4. **The new census rule used `grep -v | grep -q` under pipefail and refused 10 rows instead of 4.** Recovery: one
   `awk` pass. **Prevention:** in a `set -o pipefail` script, never negate a `| grep -q` pipeline. Use `awk` with
   `exit` and an `END` exit code, or capture into a variable (`grep-q-pipe-guard.test.sh` sweeps for the shape).
5. **Lane suite row W5 had been red since fix round 1.** FR1-F1 made a fileless argv `blocked unresolved`, and the
   lane test's stub still printed `true` records. Fix round 1 never re-ran `pre-push-ratchet-lane.test.sh`, even
   though its AFFECTED block lists the selector. Recovery: the stub names a tracked file. **Prevention:** after a
   selector change, run every suite `test-all.sh --print-selection` picks for the changed paths, not only the
   selector's own suite.
6. **S15n was first written with a prefix string, but the `has` helper matches whole lines (`grep -qxF`).**
   Recovery: pin the full line. **Prevention:** read the assertion helper before writing a row against it.
7. **A Python edit inside a Bash heredoc contained its own `<<'PY'` terminator and broke the outer heredoc.**
   Recovery: write the script with the Write tool and run it from a file. **Prevention:** an edit script that
   embeds shell heredocs goes in a file, never inline.
8. **Bash calls ran past their timeouts under load 45-102/16** (the orphan lint at 165 s, census-check at 160 s).
   Recovery: re-run through a Monitor with an rc line. **Prevention:** anything over a minute under load goes
   through a Monitor from the start.
9. **`gh issue create` was blocked: no milestone and no filing exit.** Recovery: `--milestone "Post-MVP / Later"
   --label meta/machinery`. **Prevention:** hook-enforced already.
10. **`pgrep -f` was blocked as self-matching.** Recovery: wait on log content instead. **Prevention:**
    hook-enforced already.
11. **An API usage limit (429) stopped the run mid-round, and the resume brief said three seats had died.** Two had
    in fact finished (their findings files and replies existed), and the third had never been in that panel.
    Recovery: checked the files and spawned only the structural-enumeration seat. **Prevention:** before
    re-spawning a seat on a resume, list `seats/*-<sha7>.md` and its `WROTE` line.

### Triage

| item | recurring? | disposition |
|---|---|---|
| 1 a@b identity | recurring | file-tracked #14077 |
| 2 prefix glob | recurring | covered (CI `lint-bot-statuses`) |
| 3 merge brings unclassified reader | recurring | fix-now-inline: ready-run-wait.md routing (done); route bullet below |
| 4 grep -q pipe | recurring | covered (`grep-q-pipe-guard.test.sh`) |
| 5 W5 not re-run | recurring | covered (affected selection lists it); process |
| 6-11 | one-off | noted |

## Tags

category: workflow-issues
module: scripts/workflow-consumer-suites.sh
