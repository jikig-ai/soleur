# Tasks: feat-one-shot-9294-rotation-runbook-filter-adr241-addendum

Plan: knowledge-base/project/plans/2026-12-10-fix-rotation-runbook-error-filter-and-adr241-rotate-addendum-plan.md
Issues: closes #13839, #13824 (Ref #9294)

## Phase 1 - RED

- [x] 1.1 Update the R3 pin and its label in the `[runbook prose]` block of apps/web-platform/infra/cf-access-deploy-token-rotate.test.sh to the new full filter (`...|token_expires_at=|::error'`)
- [x] 1.2 Add row R3b after R3: extract the pattern from the section text (recipe proven in the plan's Deepen verification), fail on an empty pattern, run it over a sample log and require the `::error title=` line to be printed (no `printf | grep -q`)
- [x] 1.3 Run the suite; confirm only R3 and R3b are red; keep the output for the PR body

## Phase 2 - GREEN

- [x] 2.1 Append `|::error` to the step-3 filter in knowledge-base/engineering/operations/runbooks/cloudflare-service-token-rotation.md and add one clause saying why
- [x] 2.2 Re-run the suite (all green, row count +1); run mutations 1 and 2 once on a scratch copy and note them

## Phase 3 - ADR-241 addendum

- [x] 3.1 Append the 2026-12-10 (#13824, #9294) entry after the 2026-12-09 entry (routine `--rotate-secret --expires-at <RFC3339Z>`; leaked `--rotate-secret --revoke-previous-now`; id swap = fallback for a new token id only; four tier-a rows not retired by a rotation, fuse 2027-01-31, #13805; merged 2026-12-10 as 990e3745df)
- [x] 3.2 Add one References bullet
- [x] 3.3 Verify: 0 deleted lines in the ADR diff; no line starts with `Re-date:`, `Allow:`, `Reclass:`; `bash tests/scripts/test-trio-baseline-census.sh` passes

## Phase 4 - approved retrospective captures

- [x] 4.1 13751-07: write the proposal body (after its frontmatter) verbatim to the proposal's target_file with the Write tool
- [x] 4.2 13751-08: run soleur:kb-glossary on the proposal; add the ratchet-lane sense of Lane (label the existing sense), Seat, runner-changed (degrade); cite `scripts/test-all.sh --affected`; leave "Registry ratchet" out
- [x] 4.3 `test -f` every path cited in the new glossary entries
- [x] 4.4 File the tracking issue for the held-back "registry ratchet" term (milestone per roadmap)

## Phase 5 - verification and handoff

- [x] 5.1 Run only the touched suites + markdownlint (no full test-all.sh battery; host is loaded)
- [x] 5.2 After committing, recompute PJ_TRIPLES with the command in .claude/hooks/grep-q-pipe-guard.test.sh; compare with 443; re-run after any origin/main merge
- [x] 5.3 `git diff --name-only origin/main...HEAD` matches the AC9 file set; nothing under .claude/worktrees/
- [x] 5.4 Any subagent spawned passes model "sonnet"
- [x] 5.5 (compound step, pipeline-owned, not the work phase) capture the lesson: a pipe-guard count conflict (PJ_TRIPLES) is never ours plus theirs; merging the two most recent branches gave 443, not 442, because one pipe exists only in the merged tree; derive it from the merged tree with the recompute command in grep-q-pipe-guard.test.sh
