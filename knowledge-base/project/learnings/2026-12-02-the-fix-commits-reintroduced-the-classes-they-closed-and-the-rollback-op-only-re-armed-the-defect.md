---
title: The fix commits reintroduced the classes they closed, and the rollback op only re-armed the defect
date: 2026-12-02
category: workflow-issues
module: inngest archive-stale-apps op (cutover-inngest.yml, inngest-archive-stale-apps.sh)
tags: [review, fix-round, exit-trap, runbook, pipefail, rollback, version-pin, shellcheck]
issues: [12742, 13369, 13153, 13407, 13412, 13413, 13222]
---

# Learning: the fix commits reintroduced the classes they closed, and the rollback op only re-armed the defect

## Problem

PR #13369 adds a reviewer-gated op that soft-deletes two dead Inngest app rows. The review surfaced five things the
plan and runbook do not already record:

1. **A sibling PR merged mid-review and turned the version pins into an unmeasured claim.** #13153 (CLI pin
   v1.45.1 -> v1.53.0) merged after the panel started. The new hook's header said `Schema pinned: inngest v1.45.1`
   and its fixtures were captured on v1.45.1. Re-stamping the string to v1.53.0 would have passed the staleness
   suite while claiming a check nobody ran.
2. **The rollback op existed only to undo a change whose undo restores the defect.** The design pass found that
   `op=archive-stale-apps-restore` could not fix any harm the archive can cause (a lost public row is fixed by the
   SDK re-sync, not by restore), and its only effect was to bring back the per-minute plaintext PUT the PR exists to
   stop. About 260 lines, a workflow input and five REASONS tokens were deleted on a CTO ruling.
3. **The fix commits reintroduced the defect classes they set out to close.** Two cases, each caught only by a
   fix-round verifier that read the fix range as its own change:
   - Fix round 1 replaced a pure-bash `DELETED_IDS+=(...)` with a jq-built `DELETED_JSON`. jq inside the path that
     feeds the EXIT trap can fail, leaving `archived=` empty in the failure line and the marker, exactly when the
     runbook sends the operator to that field.
   - Fix round 1 wrote a runbook remedy, "re-dispatch apply-deploy-pipeline-fix to re-deliver the hook". A manual
     dispatch with no repo change plans no `deploy_pipeline_fix` replacement, so it goes green and pushes nothing.
     The same round's merge-race paragraph, ten lines away, already said the real lever is a `redeploy-nonce` bump.
4. **A reason-table check read present tokens as absent.** `grep -E '^\|' "$RUNBOOK" | grep -qF "$t"` under
   `set -o pipefail`: `grep -q` exits on the first match, the writer takes SIGPIPE, and the pipeline's status is
   non-zero. Four tokens that were in the table failed as missing after a main merge grew the runbook.
5. **The review scan gate cannot finish shellcheck on the 5k-line workflow suite on a contended host** (killed at
   the 30 s bound and again at 240 s). No CI job shellchecks that file either, so the gap is real, not local.
   Tracked as #13222; this PR ran with the operator's explicit skip and reported the receipt as `refuse`.

## Solution

1. Replayed the hook's GraphQL literals against `inngest/inngest:v1.53.0` in a local container (two placeholder
   `--sdk-url` values, no production endpoint) and diffed every response against the v1.45.1 capture: identical
   except a validation error's column number. Only then moved the headers to v1.53.0, and added the hook to the
   staleness suite's `required_claim_locations` so a reworded header cannot examine zero claims and pass.
2. Made the op forward-only (dry-run then apply; apply is idempotent and ends in `nothing_to_archive`). Recorded the
   amended ruling append-only in `decision-challenges.md`, and filed #13407 to delete the op after its one job.
3. Kept the archived list in a pure-bash string appended immediately after each confirmed delete; `_on_exit` calls
   no jq, and a mutant replacing the JSON build with `false` must still print `archived=<id>@<url>`. Re-pointed the
   two runbook rows at the nonce PR and stated that a manual dispatch pushes nothing.
4. Read the runbook section into a variable once, scoped to this op's section with `awk`, then `grep -F ... >/dev/null`
   on a `printf` of it; made the check two-way (no extra tokens in the table).
5. Disclosed the unscanned file in the PR, the session state and every seat brief instead of rounding `refuse` to clean.

## Key Insight

A fix round is a new diff with its own defect surface, and it is written fastest and reviewed least. The two
regressions here were not new kinds of bug; each was the exact class the round was fixing, in the round's own lines.
A verifier seat scoped to `fix-base..HEAD`, told which findings the round claims to close and asked to name the test
that reds on revert, caught both on the first pass. Separately: an undo path deserves the same "what does this
actually change" question as the write. When the only state the undo can restore is the defect, the reversible design
is the one without it.

## Session Errors

1. **Shellcheck timed out / was OOM-killed on `cutover-inngest-workflow.test.sh`, so the scan gate refused twice.**
   Recovery: operator authorized skipping that one file; receipt quoted as `refuse` everywhere. Prevention: #13222
   (split the file or bound it); seats must quote the receipt verbatim rather than infer clean.
2. **The background shellcheck retry was reaped for low system memory.** Recovery: did not restart it unasked;
   reported and asked. Prevention: one-off host contention; none.
3. **The ruling-implementer subagent was stopped mid-edit when the Claude Code process exited.** Recovery: inspected
   the worktree (one uncommitted file), resumed the same agent with the state described. Prevention: brief
   implementers to commit per coherent unit so an interruption loses less (done for later rounds).
4. **The branch became conflicting mid-review when #13153 merged.** Recovery: merged main, resolved two files,
   re-measured the pin claim on v1.53.0. Prevention: already covered by review's merge-tree precheck; re-run it
   before each fix-round push (done).
5. **The runbook reason-table assertion SIGPIPE'd under pipefail and reported 4 present tokens absent.** Recovery:
   read into a variable, scope to the section, `grep >/dev/null`. Prevention: never `| grep -q` under pipefail in a
   suite; already a known class in `work-test-harness-sharp-edges.md`.
6. **Fix round 1 put jq on the path that feeds the EXIT trap, losing the archived ids on failure.** Recovery: pure
   bash list plus mutants. Prevention: route-to-definition bullet in `work-test-harness-sharp-edges.md` (an EXIT trap
   and everything that feeds it uses no fallible external).
7. **Fix round 1 wrote a runbook remedy (manual re-dispatch) that pushes nothing.** Recovery: point at the
   `redeploy-nonce` PR. Prevention: same bullet: before writing a remedy command, read what the workflow keys its
   action on; a dispatch with no input change is a no-op for a trigger-hash resource.
8. **`pgrep -f` blocked by the self-match hook.** Recovery: `proc.sh list_runs`. Prevention: already hook-enforced.
9. **`gh issue create` blocked three times (missing `--milestone`, missing filing exit, `follow-through` without a
   directive; then `$B` not resolvable in `--body-file`).** Recovery: literal path, `Mandated-By:` line, dropped the
   label. Prevention: already hook-enforced; write the body file with the mandate line before the first attempt.
10. **The privacy hook refused a command naming `tests/scripts/argv-bearer-sweep/05-s4-through-guard2-row12.sh`**
    (also forwarded from the plan phase). Recovery: covered it through the umbrella `test-argv-bearer-sweep.sh`.
    Prevention: one-off per file; invoke that file only through the umbrella runner.
11. **`lint-skill-body-budget.py` run without `--base` exited 2.** Recovery: ran it as CI does. Prevention: read the
    CI invocation first (`grep` the workflow) — the existing work-skill rule.
12. **The git-history review seat wrote no report file** (its own system rules forbid report files). Recovery: the
    orchestrator transcribed its final message to `seat-git-history.md`. Prevention: ask that seat type for findings
    in the final message only.
13. **Forwarded from the plan phase:** privacy hook on the 05 sweep file (see 10); a decision-challenges class failed
    `technical-ruling-gate` (fixed to operator); a probe command carried a doppler prefix rejected by preflight
    Check 10; the Guard 2 Assembly label failed `lint-guard-contract`. All recovered in that phase. Prevention: none new.
14. **Forwarded from work: the trio census flipped `scripts/cutover-inngest.sh` to tier-a because a notice line quoted
    `doppler run`.** Recovery: reworded the notice. Prevention: the fix-round briefs now carry the rule; the census
    itself is the guard and it fired.
15. **Forwarded from work: `git stash list` blocked by the worktree stash hook.** Recovery: removed it. Prevention:
    already hook-enforced.

## Related

- `knowledge-base/engineering/operations/runbooks/inngest-server.md`, section "Stale app rows: `op=archive-stale-apps` (#12742)"
- `knowledge-base/project/specs/archive/20261202-231638-feat-12742-ledger-c4/decision-challenges.md` ("Review rulings")
- Commit `77a219ef32` (the webhook restart/push race precedent); #13413 (make the push wait for the files)
