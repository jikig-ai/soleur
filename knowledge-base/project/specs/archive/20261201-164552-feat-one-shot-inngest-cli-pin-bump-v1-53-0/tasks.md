# Tasks: inngest CLI pin bump v1.45.1 to v1.53.0

Plan: `knowledge-base/project/plans/archive/20261201-164552-2026-11-29-chore-inngest-cli-pin-bump-v1-53-0-plan.md`

**Merge is frozen (#12931).** Keep #13153 a draft with no auto-merge until the release condition in the plan holds. Never dispatch `inngest-host-replace`.

## Phase 0: Preconditions

- [x] 0.1 Record the red baseline: gate rc=10, one FAIL (age)
- [x] 0.2 Confirm `releases/latest` is v1.53.0; otherwise stop for a CTO re-rule
- [x] 0.3 Confirm the live `cli_version` is 1.45.1; otherwise stop
- [x] 0.4 Post the zot warning on #12742 (v1.1.74 unproven) and name #13153 as queued on #12931

## Phase 1: Rotate and re-pin

- [x] 1.1 Rotate `## Previous known-good pin` to v1.45.1 (first edit)
- [x] 1.2 Re-derive both shas from a fresh `checksums.txt`; `sha256sum -c` both tarballs
- [x] 1.3 Update sidecar current pin and header, `inngest.tf`, `inngest-userdata-budget.sh`, rehearsal root and its test

## Phase 2: Re-spike, both binaries

- [x] 2.1 Build the isolated harness; commands recorded in `references/inngest-cli-respike.md`
- [x] 2.2 Halt rows H1 to H9 (push the pin commit only after they pass)
- [x] 2.3 Record-only rows R1 to R8; spawn the CTO on any duplicate external write

## Phase 3: Re-stamp and document

- [x] 3.1 Re-stamp claims row by row; three retention files together
- [x] 3.2 Sidecar: re-verification table, register, coupling, step 7, inline rollback
- [x] 3.3 Repoint dangling evidence cites; runbook poll sentence
- [x] 3.4 Amend ADR-100 and ADR-251

## Phase 4: Tracker (PR 1) and probe (PR 2, own branch)

- [x] 4.1 PR 1: file the live-flip tracker (no directive yet) and the interlock follow-up
- [x] 4.2 PR 2: write the notify-only version probe and its suite (Guard Contract matrix first)
- [x] 4.3 PR 2: delete the 7463 probe, suite and rows; regenerate the shard manifest
- [x] 4.4 PR 2: `rule-audit.yml` text (FR-8)

## Phase 5: Verify

- [x] 5.1 AC1 to AC15 except the merge-time items; stop at a reviewed draft

## Phase 6: Hold, then merge

- [ ] 6.1 Release condition read on #12931; re-check table run; results in the PR body (AC20, AC21)
- [ ] 6.2 Post the #12742 notice, then make ready and merge
- [ ] 6.3 Post-merge: AC16 to AC19; once PR 2 is also on main, add the follow-through label and directive to the tracker
