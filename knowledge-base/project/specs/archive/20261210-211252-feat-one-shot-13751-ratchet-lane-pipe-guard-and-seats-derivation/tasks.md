# Tasks: ratchet-lane pipe-guard member and review seats= derivation

Plan: `knowledge-base/project/plans/2026-12-10-feat-ratchet-lane-pipe-guard-member-and-review-seats-derivation-plan.md`
Branch: `feat-one-shot-13751-ratchet-lane-pipe-guard-and-seats-derivation` (Ref #9294). CI is the gate; run only the
cheap targeted suites named in 4.1.

## Phase 1: Setup

- 1.1 Read the plan's Guard Contract mutation matrices; write each mutation as a test row BEFORE the code it guards (rows first, red, then code).
- 1.2 Record the pre-change `PJ_TRIPLES` derivation (`PJ_ALL="$(git ls-files)"; . <(sed -n '/^# PJ-DERIVE-BEGIN/,/^# PJ-DERIVE-END/p' .claude/hooks/grep-q-pipe-guard.test.sh); pj_join_pairs | LC_ALL=C sort -u | wc -l`) as the baseline to compare at the end.

## Phase 2: Workstream B core (registry owner first, the lane work reuses nothing from it)

- 2.1 `plugins/soleur/skills/review/test/fix-round-seats.test.sh` (raise `FIXSEATS_MIN_ASSERTIONS` in lockstep): add rows R1-R4 (`--print-registry` equals the `SEAT_REGISTRY` literal; `--resolve-seat` leaf, dimension key, `soleur:..:leaf` id, unknown, forged token never echoed) and G1-G9 (generator and `--check`).
- 2.2 `plugins/soleur/skills/review/scripts/fix-round-seats.sh`: add `--print-registry` and `--resolve-seat <tok>`; keep the existing `--files` contract and exit codes.
- 2.3 Create `plugins/soleur/skills/review/scripts/review-seats-token.sh`: generate mode (`--seats`, `--fix-round-seats`, `--agents-ran`; no `--artifact-dir`, dropped in the design pass) and `--check <value> [--expect-count <n>]`; pure bash, no pipe into git/gh, sanitized token output.
- 2.4 `plugins/soleur/skills/review/references/review-evidence-comment.md`: rewrite the `seats=` template sentence to paste the command's output; document the `+ fix rounds (...)` clause; extend the format-parse fence (seats extract, `${CLAUDE_PLUGIN_ROOT}` resolution, single `git log` trailer read, `--check`, `seat-count=` disclosure); change the arm-check capture to `{40}` and the remedy prose.
- 2.5 `plugins/soleur/test/arm-check-sites.test.sh`: `{40}` in CANON_FENCE and CANON_BODY; stub git answers the one trailer `log` call; harness exports `CLAUDE_PLUGIN_ROOT`; `sc_line` uses generator output; add the SC16-SC26 id family (with letter variants) and TW1/TW1b; raise `MIN_CASES` to the green-run count and update its breakdown comment.

## Phase 3: Workstream A (lane member)

- 3.1 `scripts/pre-push-ratchet-lane.test.sh`: add the EXPECTED parity row; Arm 1 `--print-members` assertion; Arm 26 trigger rows (L1-L11, then review additions L13-L22: dispatch registration, deleted suite, unanchored helper shapes, near misses, NUL and `-diff` suites, documented blind spots; stub members through the seam under the production member names), then the real RED row L12 (141 MB seed via `git archive HEAD -- . ':(exclude)knowledge-base'`, probe suite stubbing doppler, member argv read from `$LANE_TABLE`); set `MIN_ASSERTED` to the exact dynamic count of the green run (derivation written above the literal).
- 3.2 `scripts/pre-push-ratchet-lane.sh`: add the `LANE_MEMBERS` row; make `conditional_reason` take the member name and add the pipe-guard predicate (added suites; deleted suite-shaped paths; added stub-definition lines of modified suites, read `--text --no-ext-diff --no-textconv --literal-pathspecs`; file-operand reads); call `conditional_reason "$name"` in the dispatch block; update the header comment.

## Phase 4: Verification (targeted, cheap only)

- 4.1 Run: `bash plugins/soleur/skills/review/test/fix-round-seats.test.sh`, `bash plugins/soleur/test/arm-check-sites.test.sh`, `bash scripts/plugin-root-anchor-debt.sh`, `bash scripts/test-all-corpus-weight-budget.test.sh`. Do NOT run the lane suite, the pipe-guard suite or the full battery locally (CI gate; memory-contended host); do not wrap the lane in an outer `timeout`.
- 4.2 Confirm `grep -n '7,40'` finds nothing in the reference and the arm-check-sites copies; confirm `PJ_TRIPLES` derivation count equals the 1.2 baseline.
- 4.3 Commit, push, wait for CI; on a red ratchet read the retained log, fix in one commit.

## Post-merge

- 5.1 `proposal-queue.sh apply` records ids `13751-02-test-ratchet-lane-new-file-members` and `13751-04-skill-review-evidence-seats-derivation` (not part of the diff).

## Review addendum (2026-12-10)

No task above is ticked: this file carries no checkboxes, and the lane suite, the guard suite and the seats suites are CI-verified, not run locally. Locally verified for the lane edits: `bash -n`, `shellcheck -S warning` (only the four pre-existing SC1090 warnings on `source "$FENV"` in the untouched arm 25/26 seed helpers), `--print-members` (16 rows), and hand probes of the real lane script in a throwaway fixture.
