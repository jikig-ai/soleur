# Tasks — feat-one-shot-13922-13917-fix-round-cap-hcl-lexer

Plan: `knowledge-base/project/plans/2026-12-10-feat-fix-round-cap-and-shared-hcl-lexer-plan.md` (the single source; tasks below only order the work). Closes #13922, #13917; descoped items tracked in #13940.

## 1. Half A — escalation cap (#13922)

- [x] 1.1 RED: Guard 2 rows in `plugins/soleur/scripts/pipeline-tally.test.sh` (rows 1-9, H1-H2, incl. `write-budget-marker.sh escalations` refusal).
- [x] 1.2 `pipeline-tally.sh`: `_TALLY_CAP_ONLY`, `--max-escalations`, ratchet, dim refusal, `capped=escalations` stays unreadable (whitelist not widened), `n_esc` eighth positional; `write-budget-marker.sh` refusal; stop-hook comment.
- [x] 1.3 RED: `emit-review-trailer.test.sh` rows (`--mode capped`; `Reviewed-Fix-Panel: escalated` iff `--agents-ran` ≥ 1).
- [x] 1.4 `emit-review-trailer.sh` changes (`capped` in the mode enum, excluded from derivation except 0 → `inline-fallback`; `MODE_REQ` captured before derivation; Panel line beside `$RISK_TIER_LINE`).
- [x] 1.5 RED: `plugins/soleur/skills/review/test/fix-round-cap.test.sh` (Guard 1 rows 1-12, H1-H3, exact `print_results` floor).
- [x] 1.6 `plugins/soleur/skills/review/scripts/fix-round-cap.sh`.
- [x] 1.7 RED: Guard 3 test in `review-tier-parity.test.ts` ("CI-red reduced round parity (D5)" describe).
- [x] 1.8 Prose: `risk-tier-and-fix-rounds.md` items 4-5; `ship/references/ci-run-diagnosis.md`; `one-shot/SKILL.md` (Tally, Step 0d, Step 5); `one-shot/references/retry-budget-ruling.md`; `ship/references/pipeline-tally-render.md`. Do NOT edit `review/SKILL.md`.
- [x] 1.0 Comment on #13488 (ruling F8) — posted at plan time.
- [x] 1.9 ADR-267 addendum 2026-12-10 (`soleur:architecture`); `plan-sharp-edges.md` oracle entry; plan SKILL.md Phase 0.6b clause (≤ 300 bytes); `lint-skill-body-budget.py --base origin/main`; regenerate shard manifests for `fix-round-cap.test.sh`.

## 2. Half B — parity suite readers (#13917), in ruling-G8 slice order

- [x] 2.1 Slice 1: write `equivalence-sweep.ts`; pure move of the lexer core to `plugins/soleur/test/lib/hcl-text.ts`; sweep = 0 diffs; record in `equivalence-sweep.md`.
- [x] 2.2 Slice 2: rename (82 sites → `stripHclComments` / `stripYamlViaHclRules`); per-kind table; sweep = 0.
- [x] 2.3 Slice 3: Guard 4 RED rows; `hclBlockEnd`; route `extractTerraformDataResources`, `tfResourceBody`; sweep.
- [x] 2.4 Slice 4: RED row; `function shellLogicalLines`; route `g2Code`; sweep.
- [x] 2.5 Slice 6: Guard 5 RED rows; blank-text reads in `isSshProvisioned` + bridge `prevent_destroy`; reword PARSER ASSUMPTIONS (3); sweep.
- [x] 2.6 Slice 7: null-body RED row.
- [x] 2.7 Slice 8: Guard 6 RED rows; memo budget; record cache peaks; sweep.
- [x] 2.8 Bump `TEST_FLOOR` in each slice that adds rows (AC9 equality).

## 3. Half C — wording and rows (slice 9)

- [x] 3.1 `ship-battery-refusal-wait.test.sh` F loop over three literals + `print_results` floor; `battery-refusal-wait.md` three triggers; `ship-battery-owed.test.sh` T11 comment.
- [x] 3.2 Row for `hclLexText` passing `hclText = true`; the `word.` heredoc probe (row + fix, or recorded probe).

## 4. Verification

- [ ] 4.1 All Test Scenarios suites green; revert checks recorded; `c4-count-parity.test.sh` 13/0.
- [ ] 4.2 AC1-AC13 checked.
