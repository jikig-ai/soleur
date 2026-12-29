# Tasks — feat-one-shot-merge-queue-ahead-check

lane: cross-domain

Plan: `knowledge-base/project/plans/2026-12-29-feat-merge-queue-ahead-check-plan.md`
Rulings: `knowledge-base/project/specs/feat-one-shot-merge-queue-ahead-check/decision-challenges.md`

CI is the gate: locally run only the one affected suite, syntax checks and the pre-ready guards (repo-wide block, token sweep, ratchet lane).

## Phase 1 — Test first

- [ ] 1.1 Create `plugins/soleur/scripts/queue-ahead-conflicts.test.sh`: synthesized repositories with a bare origin and `refs/pull/<n>/head`, cleared `GIT_*`, private `TMPDIR`, a stub `gh` that runs the script's own `--jq` over raw JSON and refuses any other call
- [ ] 1.2 Add every mutation row and every must-PASS row of the plan's Guard Contract; see the suite fail for the missing script

## Phase 2 — Script

- [ ] 2.1 Create `plugins/soleur/scripts/queue-ahead-conflicts.sh` with both modes, the verdict table, the reason words and `--help`
- [ ] 2.2 Suite green, `bash -n`, shellcheck through the polite wrapper

## Phase 3 — Replay (local, not committed)

- [ ] 3.1 Run the real script with a stub `gh` for the pairs of acceptance criterion 2; keep the output for the PR body

## Phase 4 — Text

- [ ] 4.1 `merge-queue-dequeue.md`: new section "Conflict with an entry ahead", the "Loaded from" sentence, one clause each in "Recover" steps 1 and 4
- [ ] 4.2 Create `unattended-waits.md` (no plugin-root token, no relative link to a file that carries it)
- [ ] 4.2b `operator-holds.md` section 1: one clause for the `Merge-order hold:` PR comment
- [ ] 4.3 Move the "This complements the PreToolUse hook" paragraph from `ship/SKILL.md` to `queue-mode.md`; fix its link and both uses of "this loop"
- [ ] 4.4 `ship/SKILL.md`: pointer, queued note, hold clause; at most 273905 bytes
- [ ] 4.5 `merge-pr/SKILL.md`: pointer in 5.1, note in 5.2; fences untouched
- [ ] 4.6 `git add` the suite, then `python3 scripts/regenerate-shard-manifest.py --incremental --write`

## Phase 5 — Ready

- [ ] 5.1 Check the acceptance criteria; walk the states listed under Test Scenarios
- [ ] 5.2 Run the pre-ready guards of `ready-run-wait.md`, the ratchet lane included; commit, push, rely on CI
- [ ] 5.3 Write the PR body (replay output, merged PRs without a closing keyword, the two additions to the approved wording)
- [ ] 5.4 Run the new check on PR 14958 before arming and at its first queued line
