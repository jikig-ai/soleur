---
title: A resume path is a second write path and needs every gate the first one has
date: 2026-12-18
category: security-issues
module: r2-cla-evidence-move
tags: [review, worm, provenance, resume, guard-enumeration, ratchet, ci]
related_pr: 14284
related_issues: [13199, 14361]
---

# Learning: a resume path is a second write path and needs every gate the first one has

## Problem

`scripts/r2-cla-evidence-move.sh provenance-seal` writes a provenance pair into a 10-year Object Lock bucket.
The fresh seal runs four gates before any PUT: ledger fetch with an ancestor check on the pin, full
classification with a die on the first hard-abort, the exclusion-manifest comparison, and the excluded-key check.
Its `--resume-from <dir>` branch (meant for "the timestamp was obtained but the PUT failed") PUT the pair from the
directory as given, behind only a FreeTSA token check, and it even REJECTED the gate flags. A FreeTSA token
authenticates nothing: anyone can timestamp any bytes. The #14361 range (per-organisation ledgers) extended that
branch without adding the gates.

Eight adversarial review seats read the classifier, the manifest and the copy path and did not report it. The
structural-enumeration seat found it in one pass, because its brief asked for a MAP of every path that reaches an
R2 PUT and which gates precede each, not for defects.

## Solution

- Resume now requires `--ledger-pin` and `--exclusion-manifest`, fetches and ancestor-checks both pins, classifies
  with a die on the first hard-abort, recomputes the exclusion manifest and requires equality, then REBUILDS the
  JSONL from the same walk with the file's own row constants and byte-compares it before any PUT
  (`build_provenance_jsonl` is shared by both paths). The rebuilt-and-compared form is what makes reordered,
  duplicated or extra rows fail; checking rows one by one would not.
- A source sentinel in the suite (comment-stripped, scoped by function) reds on any new PUT call site outside the
  allowlisted functions, so the next ungated path is caught by construction rather than by a reviewer.
- The resumed `pre_migration_*` values get the same regexes a fresh seal applies (found by the verification seat).

## Key Insight

Recovery, resume, retry and "idempotent re-run" branches are write paths. A guard reviewed on the main path says
nothing about them, and they are the branches nobody exercises until the incident. For any guard whose property is
"no write before X", enumerate every path to the sink (the structural seat's map) and give each one the same gate
sequence through one shared function, then pin the call-site set with a source sentinel.

## Session Errors

1. **Session-start cleanup ran past the 120 s Bash timeout.** Recovery: it moved to background and finished rc 0. Prevention: none needed (one-off under load).
2. **A `cd` into a skill references folder persisted as the working folder.** Recovery: `cd` back to the worktree. Prevention: use absolute paths for reads outside the worktree instead of `cd`.
3. **A backgrounded `gh run watch` was denied by `background-poll-prefer-monitor`.** Recovery: Monitor with a loop that exits on completion. Prevention: already hook-enforced (`hr-monitor-not-run-in-background-for-polling`).
4. **Monitor was blocked while 4 local commits were unpushed.** Recovery: secret scan, push, re-arm. Prevention: already hook-enforced; push before arming any CI watch.
5. **`fix-round-cap.sh --pr` is not an argument.** Recovery: ran it bare. Prevention: read the script usage line before passing flags.
6. **`review-seats-token.sh --check` was given the `seats=` prefix.** Recovery: passed the value only (`ok count=13`). Prevention: extract with `sed -n 's/.*seats=\([^;]*\).*/\1/p'` (the script prints `seats=<v>` with no trailing `;`, and the comment line has one).
7. **The runbook fix agent ended its turn waiting on its own background test, against its brief.** Recovery: it resumed when the test finished. Prevention: already in review's "fix agents obey the same rule as seats: finish in the foreground"; keep the sentence in every fix-agent brief.
8. **A fix agent reported "not pushed" while the remote already held its commit; my push was rejected as a stale ref.** Recovery: `git fetch` and confirm local equals remote. Prevention: after any fix agent returns, compare `git rev-parse HEAD` with the fetched remote head before pushing.
9. **The fix extracted `build_provenance_jsonl "$out_f"` (a path as a positional), and CI shard 3 failed `fixture-relative-assert.test.sh`, whose baseline is row-equality per file.** Recovery: confirmed both callers pass `$SHM_WORK/...`, regenerated with `--write-baseline` in its own commit (7a86446775). Prevention: name `plugins/soleur/test/fixture-relative-assert.test.sh` in the fix agent's verify list whenever the fix edits a `.sh` (routed to review's fix-agent ratchet guidance).
10. **The `pull_request` `test` check is red on a draft by design (draft-light: "full battery owed at ready").** Recovery: `gh workflow run ci.yml --ref <branch>` as the gate (run 50383838558 green). Prevention: covered by `2026-11-11-a-deferred-battery-and-a-draft-light-ci-left-the-repo-wide-guards-for-the-ready-run.md`.
11. **Local suites timed out under load (verification seat's suite; `test-affected-kb-consumers` twice).** Recovery: the dispatched CI run was the gate (operator constraint `ci-is-the-gate`). Prevention: none beyond that constraint.
12. **A re-armed Monitor expired silently because its seed state already held the only failure.** Recovery: one-shot status read, then re-armed with an empty seed. Prevention: seed a re-armed watch from a fresh read, not from memory.
13. **Review P1 SE-1: the resume path skipped every gate.** Recovery: the Solution above. Prevention: the Key Insight; for guard-shaped diffs, always spawn the structural-enumeration seat.
