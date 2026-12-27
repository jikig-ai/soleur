# Tasks: fix relay --stage by a relative path (#14383)

Plan: `knowledge-base/project/plans/archive/20261218-161106-2026-12-18-fix-relay-relative-path-stage-dispatch-plan.md`

Never run the relay script outside its fixture suite (no live Doppler, gh or Terraform; no `--apply`).

## Phase 1 - Setup

- [x] 1.1 Confirm the baseline: `bash apps/web-platform/infra/scripts/relay-inngest-flip-read-token.test.sh` ends `104 passed, 0 failed` (measured 63 s on 2026-12-18).
- [x] 1.2 (#14358 still OPEN at ship, 2026-12-18: no rebase needed.) If PR #14358 has merged, rebase first (it edits the doppler stub's `secrets download` argv in the same test file).

## Phase 2 - Core Implementation

- [x] 2.1 RED: add row w.19 at the end of the `[write stage]` section of `relay-inngest-flip-read-token.test.sh` (after w.18, before `awk_failing_on`), exactly as in plan Step 1, with `MIN_CASES` still 104.
- [x] 2.2 Run the suite against the unfixed script; confirm `FAIL w.19` and `SOLEUR_BOOTSTRAP_UNKNOWN_STAGE stage=relay-tierb-secret` in its output (AC3). Record it for the PR body.
- [x] 2.3 Bump `MIN_CASES=104` to `MIN_CASES=105` and update only the numbers in its `# Measured:` comment.
- [x] 2.4 GREEN: in `dispatch_stage()` of `relay-inngest-flip-read-token.sh`, replace `"${BASH_SOURCE[0]}"` with `"$SCRIPT_PATH"` at all four sites (class lookup, unknown-stage `soleur_op_list`, impact read, rollback read). Touch nothing else.
- [x] 2.5 Review fix (PR #14396): the four reads use `"$SCRIPT_REAL"` (the file the digest hashes), and row st.5r pins the unknown-stage list read by a relative path; `MIN_CASES=106`. See the plan's review addendum.

## Phase 3 - Testing

- [x] 3.1 Suite ends `106 passed, 0 failed`, exit 0 (AC4; 105 before the review fix added st.5r).
- [x] 3.2 AC1: the `dispatch_stage` awk range has 0 `BASH_SOURCE` and 4 `"$SCRIPT_REAL"` (`"$SCRIPT_PATH"` before the review fix); AC2: `grep -c BASH_SOURCE` on the script prints 6, and the merge-base diff shows four changed lines, all in `dispatch_stage()`.
- [x] 3.3 AC5: `bash scripts/guard-vacuity-floor.test.sh` passes.
- [x] 3.4 AC7: shellcheck on both files shows no finding absent from the merge-base copies.
- [ ] 3.5 CI's required `test` check on the pushed head.

## Phase 4 - Ship follow-through

- [x] 4.1 (Filed #14402.) File the tracking issue for the operator-bootstrap template hardening (plan Non-Goals) and link it in the PR body.
- [ ] 4.2 Post-merge: comment on #12158 that the relative-path workaround is no longer needed and the earlier plan digest is void, and asking the owner to re-run the `relay-tierb-secret` plan line themselves and use the digest it prints. The agent runs no relay command: even plan mode reads prd Doppler and the Terraform token output.
