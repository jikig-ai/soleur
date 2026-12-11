# Tasks: apply the 12 approved keyward slice-B retrospective proposals

Plan: `knowledge-base/project/plans/2026-12-11-chore-apply-keyward-slice-b-retro-ready-guards-and-lane-plan.md`.
Rulings: `decision-challenges.md` (F1-F7). Write each guard's failing rows before its code. Run one
suite per Bash call with a bounded timeout (loaded host); never the whole battery during work.

## Phase 1: Ready guards run from the checkout (P1, P2, P3)

- [x] 1.1 Add failing rows G-E1 (+ prefixed-form row), G-A1 (non-comment lines), G-P1, G-P2 (bounded, env -u SCRIPTS_SHARD/TEST_GROUP), G-B1..B5, G-W1, GM1..GM4 to `plugins/soleur/test/ready-ratchet-lane-fence.test.sh`; add `guards:ready-repo-guards` to the `for bm in` loop, GM3 as its own `mrow`, raise `FLOOR=106` by the rows added.
- [x] 1.2 Create `scripts/ready-repo-scanning-guards.sh` (TOP from `BASH_SOURCE`, `__READY_GUARDS_BEGIN__` table with CI-identical argv, runs all rows, `tree=` in the terminal line, SKIP only when `plugins/soleur/test/` is absent, `--print-rows`).
- [x] 1.3 `ready-run-wait.md`: replace the three `${CLAUDE_PLUGIN_ROOT}` guard lines with the wrapper line; add `ready-repo-guards` markers outside the fence.
- [x] 1.4 `ready-run-wait.md`: append the repo-scanning-suite rule sentence + **Why:** to the "Run the heavy guards by name" bullet; header untouched (F1b).
- [x] 1.5 Add `scripts/ready-repo-scanning-guards.sh` to `AFFECTED_PLUGINS_SOLEUR_TEST_READY_RATCHET_LANE_FENCE_TEST_SH_PATHS`.
- [x] 1.6 Run `ready-ratchet-lane-fence.test.sh`, `ci-head-verdict.test.sh`, `plugin-root-anchoring.test.ts` + `repo-wide-containment.test.ts`.
  - ci-head-verdict.test.sh hit the 590 s local bound under load twice (207 PASS, 0 FAIL at the kill; R11 and W16t PASS); CI owns its full verdict.

## Phase 2: Learning and glossary (P4, P5)

- [x] 2.1 Write the learning `knowledge-base/project/learnings/2026-12-11-a-ready-guard-run-from-the-plugin-root-scanned-the-main-checkout.md` (schema frontmatter, `issue: 13762`, `pr: 13884`).
- [x] 2.2 Add the `**Plugin root**:` glossary entry (pointer format; cite c7ab39d9c4 as the corrective commit).

## Phase 3: Workflow-consumer selection (P6, P7)

- [x] 3.1 Write `scripts/workflow-consumer-suites.test.sh` rows S1..S21 + Guard 2 mutation rows 1-15 (synthesized repos, stub enumerate runner, `WORKFLOW_CONSUMERS_PROBE_TIMEOUT` seam + default pin; probe timeout → exit 124 + `probe-timeout` line, other probe failure → exit 2).
- [x] 3.2 Create `scripts/workflow-consumer-census.tsv` (header `kind<TAB>suite<TAB>why`; `census` rows for the six candidates each confirmed by a work-time read, else an `exclude` row with a reason).
  - Work-time deviation (CTO F4f): the idiom matched 65 registered argv files, not six; all 65 are classified (35 census, 31 exclude), the six heaviest live-tree readers are `cost` excludes, and `--census-check` holds the census within 450 s of measured CI time.
- [x] 3.3 Create `scripts/workflow-consumer-suites.sh` (registry first; `--changed-from <file>` for the lane, `--base` via `changed-paths.sh --match` standalone; enumerate candidates with each probe bounded at 90 s; fixed-string `.github/workflows/<name>` match; scripts-group only; branch-tier exclusion; `--cap` with printed truncation; `running:` line before each dispatch; no time budget; exit 0/1/2).
- [x] 3.4 Register: `run_suite "scripts/workflow-consumer-suites" bash scripts/workflow-consumer-suites.test.sh` inside the `if want_scripts; then … fi` block between two `run_suite` lines (verify with `--enumerate-commands scripts`); shard row; `AFFECTED_SCRIPTS_WORKFLOW_CONSUMER_SUITES_PATHS`.
- [x] 3.5 Lane: add the `workflow-consumers` conditional row (`--changed-from __BRANCH_ALL__ --run --cap 12`), the `__BRANCH_ALL__` placeholder (`printf %q`, empty-base guard), its `conditional_reason` arm; header paragraph.
- [x] 3.6 Lane test: Arm 16 `EXPECTED` `probe:` row; L14 check; new trigger arms (add / scripts-only / delete / main-side-only); kill row (started-file vacuity check, /proc cmdline survivor check, setsid control); S21 space-in-path quoting; branch-A-vs-main-B selection arm + merged-HEAD mutation; kill row (no surviving suite/probe).
- [x] 3.7 `ready-run-wait.md`: workflow-consumer bullet after the kb-consumers bullet.
- [x] 3.7b Add `AFFECTED_SCRIPTS_PRE_PUSH_RATCHET_LANE_PATHS` entries for the selector and census; `scripts/suite-durations.tsv` weight row.
- [x] 3.8 Comment on #13718 (merge-pr/drain-prs lack the member).

## Phase 4: SKIPPABLE scope (P8)

- [x] 4.1 Add T19b-obligations to `ship-battery-owed.test.sh` (bare + `--token-only`).
- [x] 4.2 Extend the SKIPPABLE message in `battery-owed.sh` (keep the T19b-lane sentence verbatim); update the header comment.

## Phase 5: TIMEOUT is not branch-red (P9)

- [x] 5.1 Lane test: pin `PREPUSH_LANE_LOADAVG_FILE` and `PREPUSH_LANE_CORES` low on the existing timeout arm and arm 15c; add Guard 3 arms (9.00/16 RED, 16.00/16 RED, cores unreadable RED, mixed-TIMEOUT RED, sentinel present in retained log).
- [x] 5.2 Lane: load/cores seams, `load=<x>/<n> overloaded=yes|no` on TIMEOUT lines (both loops; helpers above `conditional_reason()`), no log tail for killed members, `UNMEASURED` exit 3, `retry=load` on a budget ABORT after an overloaded TIMEOUT, precedence, RECEIPT/exit docs.
- [x] 5.3 `ready-run-wait.md` verdict block: UNMEASURED arm + retry line; ABORT arm retry line only for `reason=budget-exceeded` + `retry=load` (one retry total); RED-arm `unmeasured member=` for overloaded TIMEOUT lines; bullet list names the three override variables.
- [x] 5.4 `ready-ratchet-lane-fence.test.sh`: `RLF_WRAPPER` seam; keep `mrow 12/20/21` target strings or update them; `overloaded=no` → branch-red row; keep R19; add UNMEASURED, mixed, ABORT `retry=load` / no-retry rows and a mutation dropping the `retry=load` condition.
- [x] 5.5 `lefthook.yml` and `scripts/hooks/pre-push` comments.

## Phase 6: Seat run discipline (P10)

- [x] 6.1 `seat-brief-base.test.sh`: four pins, `NUM_ITEMS=6`, item-6 deletion and duplicate-line mutation rows.
- [x] 6.2 `seat-brief-base.md`: append item 6 **Run discipline.**

## Phase 7: Rely-on-CI guidance (P11)

- [x] 7.1 `rely-on-ci-reply.md`: items 5 (load wait) and 6 (briefs you write); extend **Why:**.

## Phase 8: Unpushed gate after merge (P12) — PR B (CTO S1)

- [ ] 8.0 Cut a new branch + worktree from `origin/main` (e.g. `feat-one-shot-retro-13762-unpushed-gate-ref-gone`); its PR body lists proposal 12 only; no dependency on PR #13966.

- [ ] 8.1 `ship-unpushed-commits-gate.test.sh`: T-merged-1..5, T-merged-2a/b/c (one per inconclusive arm), T-live-3 (cwd explicit); ls-remote shim accepts only the modeled argv (64 otherwise); T9 kept.
- [ ] 8.2 Hook: set `MERGE_TRIGGER_CLASS=inconclusive` at the three inconclusive sites only (lexer rc 3, stdin-shell, rc-2 raw mention); unset = definite; `ls-remote` classification (capture `LS_RC=$?` immediately) in the fetch-failure arm only; header lists.

## Phase 9: Architecture record and consumer sweep

- [x] 9.1 ADR-242 `## Amendment — 2026-12-11` + `amended_by:` entry.
- [ ] 9.2 Commit, then run the consumer sweep in the plan's `## Test Scenarios` (orphan lint, shard drift, affected-derive, corpus weight, token sweeps, fixture scanners, grep-q-pipe-guard, changed-path-readers, hook-input-contract, adr ordinal guard, c4-count-parity).
  - Swept locally (see the PR); not complete: test-affected-kb-consumers and ci-head-verdict hit the 590 s local bound, and gate-or-skip refused (rc 4, runner-changed: full battery). CI owns those verdicts.
