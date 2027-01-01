# Tasks — `feat-one-shot-15081-01-variable-cd-deny`

Plan: `knowledge-base/project/plans/2027-01-01-feat-15081-01-variable-cd-deny-plan.md`
Decision record: `knowledge-base/project/specs/feat-one-shot-15081-01-variable-cd-deny/decision-challenges.md`
Issue: `Ref #13233` (do NOT close `#13233`)

## Phase 0 — Baseline

- [x] 0.1 Record baseline check counts (`MIN_CASES=1355` hook suite, `MIN_CASES=61` mutation suite) and wall time before edits.

## Phase 1 — RED Tests (`cq-write-failing-tests-before`)

- [x] 1.1 Flip all 26 `unresolved-cd-before-destructive` `L` rows in `plugins/soleur/test/destructive-command-guard-hook.test.sh` from `ask` to `deny` (and update `asks`/`over-ask` wording in their labels).
- [x] 1.2 Update the 4 `rule_row` blocks for `unresolved-cd-before-destructive` and add explicit `jqchk` assertions for `permissionDecision == "deny"`, `systemMessage == permissionDecisionReason`, `This command was NOT run. unresolved-cd-before-destructive: ` prefix, and absence of `is asking you` / `If you are the agent:`.
- [x] 1.3 Add `unresolved-cd precedence:` rows covering rank-2 `recursive-delete-home` (same record and later record), `WALK_FAIL` override (`_PWD_FAIL`), and `BOUND_NOTE` annotation (`SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD=2`).
- [x] 1.4 Add `output fallback:.*unresolved-cd` rows (plain and quote-bearing command under `$JS`) asserting `deny`, `guard-output-fallback`, `unresolved-cd-before-destructive`, `CD_TAIL`, matching `systemMessage`, and absence of `Do not retry` / `asking instead of allowing`.
- [x] 1.5 Add `constants:` `CD_TAIL` ASCII/JSON-safety pin directly below the `DEADLINE_TAIL` constants check.
- [x] 1.6 Add `README_SENT_UNRES_CD` and its `_readme_row` pin in `plugins/soleur/test/destructive-command-guard-hook.test.sh`.
- [x] 1.7 Verify RED against unchanged hook and commit test-only RED commit.

## Phase 2 — GREEN Hook & Mutation Suite

- [x] 2.1 Update `plugins/soleur/hooks/destructive-command-guard.sh`:
  - Keep `note 1 unresolved-cd-before-destructive` at rank 1 in `rule_rm` and `rule_git`.
  - Update §6 decision line to `if (( BEST_RANK == 2 )) || [[ "$BEST_RULE" == unresolved-cd-before-destructive ]]; then emit deny "$REASON"; else emit ask "$REASON"; fi`.
  - Add `elif [[ "$1" == deny && "$fid" == unresolved-cd-before-destructive ]]; then` arm in `emit_fallback` emitting `emit_fixed deny` with `CD_TAIL` (leave `bound-deadline` arm and `_CEN_DENY` untouched).
  - Update header (`WHAT IT DECIDES`, chdir-wrapper prose, `REASONS`) and `decide_walk` comment while keeping pinned header strings within the first 200 lines.
- [x] 2.2 Extend `plugins/soleur/test/destructive-command-guard-mutation.test.sh` with `M10a` (§6 branch), `M10b` (`emit_fallback` `CD_TAIL` arm), and `M10c` (rank-1 -> rank-2 precedence); update `M_IDS`, `UNION_FLOOR`, `mk_t9_tree cut` stub counts, and `MIN_CASES` (`61` -> `70`).
- [x] 2.3 Raise `MIN_CASES` in `plugins/soleur/test/destructive-command-guard-hook.test.sh` to the exact measured full-run check count.
- [x] 2.4 Run full verification:
  - `bash plugins/soleur/test/destructive-command-guard-hook.test.sh`
  - `bash plugins/soleur/test/destructive-command-guard-mutation.test.sh`
  - `bash plugins/soleur/test/shell-argv-parity.test.sh`
  - `bash scripts/verify-agent-security-slice1.test.sh`
  - `shellcheck plugins/soleur/hooks/destructive-command-guard.sh plugins/soleur/test/destructive-command-guard-hook.test.sh plugins/soleur/test/destructive-command-guard-mutation.test.sh`

## Phase 3 — Docs, ADR-277, CPO Sign-Off, and Ship Follow-Through

- [x] 3.1 Update `plugins/soleur/README.md` (`## Destructive-Command Guard`) with the pinned `unresolved-cd-before-destructive` paragraph.
- [x] 3.2 Update `.claude/hooks/README.md` (`destructive-command-guard.sh` row) moving `` `unresolved-cd-before-destructive` `` from `(asks)` to `(deny)`.
- [x] 3.3 Update `knowledge-base/engineering/architecture/decisions/ADR-277-plugin-destructive-command-guard.md` (inline `Amended 2027-01-01` notes on D1 and D3, updated Residuals, and `## Addendum 2027-01-01 — unresolved-cd-before-destructive denies: amends D1 and D3`).
- [x] 3.4 Run `bash scripts/markdown-lint.sh` on edited docs and re-run `bash plugins/soleur/test/destructive-command-guard-hook.test.sh` to confirm README and roster pins are green.
- [x] 3.5 Obtain CPO product sign-off (`soleur:product:cpo`) on the amended ADR-277 and `plugins/soleur/README.md` wording before marking the PR ready; record sign-off in `decision-challenges.md` and ADR-277.
- [ ] 3.6 At ship/post-merge: ensure PR body uses `Ref #13233` (not `Closes #13233`) with label `semver:patch`, passes `technical-ruling-gate.sh`, and posts a status comment on `#13233` naming `unresolved-cd-before-destructive` closed and residual ask classes still open.
