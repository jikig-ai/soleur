# Tasks: stop cancelled PR runs from holding concurrency locks, and fold the five ratchet-lane proposals

Plan: `knowledge-base/project/plans/2026-12-17-ci-stop-cancelled-pr-runs-holding-concurrency-locks-plan.md`
Rulings: `decision-challenges.md` (T1-T14). Issue #14319, epic #11556, draft PR #14357.

## Phase 0: Setup and before-measure

- [x] 0.1 Load `plugins/soleur/skills/ship/references/ci-workflow-authoring.md` (required before workflow edits).
- [x] 0.2 Run the before-decomposition into the session scratchpad: `( set +x; bash scripts/decompose-check-latency-14041.sh --sample 30 --save-fetch <scratch>/decomp-fetch --format markdown > <scratch>/decomp-before.md )`. Record the pull_request rows for `dependency-review`, `skill-security-scan PR gate` and `quality-guards`.
- [x] 0.3 Re-run the census prototype (PyYAML over the ledger's firing set, workflow-level `concurrency:` scope). Confirm 11 in-scope jobs: 1 compliant, 3 to fix, 5 exempt, 2 out of scope by the scope rule. Confirm the `pull_request_target` precondition matches only `cla-evidence.yml`, which has no `always()` job.

## Phase 1: Workflow fix and A8 census (Guard 1)

- [x] 1.1 Lift only `_split_top` and `_wrapped_in_parens` (NOT `on_of`/`triggers`, CTO 2026-12-18: H1 mutant seds `on_of`) from `scripts/probe-merge-group-coverage.sh` into `scripts/lib/gha_if_split.py`, and add `classify(if_str) -> (member, in_scope, complies)`. Import it via the caller's `SCRIPT_DIR` (passed into the stdin heredoc), never the repo root. Add one line to `plugins/soleur/test/required-checks-merge-group-coverage.test.sh` `build_pristine()` that copies the module. Then re-run that test; every existing assertion and mutant must stay GREEN untouched. If anything else is needed, stop and record why; do not copy the splitter.
- [x] 1.2 Add Part A row A8 to `plugins/soleur/test/pr-fanout-ledger.test.sh`:
  - [x] 1.2.1 Enumerator: firing workflows with a top-level `concurrency:` key; call only `classify()` per job `if:`; emit only `CANC\t<file>\t<job>\t<in|out>\t<complies>`.
  - [x] 1.2.2 Scope rule (fail-closed), `pull_request_target` precondition, `EXEMPT` literal (5 keys with reasons), stale rule "for any reason", failure messages.
  - [x] 1.2.3 Anti-vacuity: compliant records contain at least {oracle-index-check, quality-advisory, calibration, validate-vector-config} (superset). Named PASS lines for `vendor-pin-verify.yml` out of scope and `cla-evidence.yml` precondition clear.
  - [x] 1.2.4 A7 floors: extend the `A0_FLOOR` derivation (never the measured count); keep `MIN_CASES=` next to its `if`.
- [x] 1.3 Add Part B child-run mutants (Guard 1 rows 1-5, 7, 8, 10, 12-14; rows 5 and 12 by raw `sed`, row 5 with its landed assertion) and `classify` unit rows in Part B only (6, 11, H2, H3, H5, H6, H7, H9). Run H1 once.
- [x] 1.4 Run the suite on the unedited tree: it must be RED, naming exactly the three jobs. Save the excerpt for the PR body.
- [x] 1.5 Edit the three job `if:` lines (`quality-advisory` plus its comment sentence, `calibration`, `validate-vector-config`).
- [x] 1.6 GREEN: `pr-fanout-ledger.test.sh`, `ci-path-gating.test.sh` (B4a), `lint-umbrella-aggregate.sh`, `ci-parked-hold.test.sh`, `actionlint` on the three workflows. `ci.yml` is unchanged against origin/main.

## Phase 2: Ratchet-lane derived bound and hint (Guards 2 and 3, lane side)

- [x] 2.1 `scripts/pre-push-ratchet-lane.test.sh`: `unset` the three `PREPUSH_LANE_*` bound vars at the top. Extend the arm-27 shim to append `$*`; select each member's line by `-- <member path>$`. One shared fixture (up to 12 members, stub `scripts/test-all.sh` for the label row) covers rows 1, 3-6, 11, 13; separate runs for 7, 9, 10, 12; row 2 with the committed-on-main and untracked-table fixture; row 8 as the exact 7-field TIMEOUT line plus `killed at its 545s timeout`. Add Guard 3 row 5 (three exports) and row 6. Land SUT mutations with the arm-15b splice idiom and record outcomes. All RED first.
- [x] 2.2 `scripts/pre-push-ratchet-lane.sh`:
  - [x] 2.2.1 `MEMBER_TIMEOUT_EXPLICIT=${PREPUSH_LANE_MEMBER_TIMEOUT:+1}` before the default assigns; named default constant.
  - [x] 2.2.2 Store `SUITE_LABEL[$tok]` from `_erest`'s first field in the enumeration loop.
  - [x] 2.2.3 `branch_bound`: `$SCRATCH` table, `measured` rows only, `measured_s` = ms/1000 truncated, exact path then label key (path wins), floor rule for explicit >= default, verbatim below it, ceiling `COND_TIMEOUT`.
  - [x] 2.2.4 Separate `RATCHET_LANE bound …` line; never widen `member_line`. Use the bound at `run_bounded` and `tally_member`.
  - [x] 2.2.5 UNMEASURED hint: default text byte-identical (R35); non-default variant names no `PREPUSH_LANE_` assignment.
  - [x] 2.2.6 Header comment: bound derivation, `bound` line, override rule.
- [x] 2.3 `scripts/lib/test-affected-paths.sh`: one comment in `AFFECTED_SCRIPTS_PRE_PUSH_RATCHET_LANE_PATHS` (no `suite-durations.tsv` edge). `lint-orphan-test-suites.sh` GREEN. (Deviation: the comment lives in the lane header, because any edit to the affected index forces the full local battery via `runner-changed`.)

## Phase 3: Ready-path docs and fence (Guard 3, doc side)

- [x] 3.1 `plugins/soleur/test/ready-ratchet-lane-fence.test.sh`: re-target GU5/GU6, add the load-wait extraction, `RLF_MODE`/`RLF_LOADAVG`/`RLF_CORES` seams (next to `:144`), R32/R33 updates, extended R35, Guard 3 rows 1-4, 7-9 and H1-H3 (load-wait rows: `to=60`, a sleep-stub call log, distinct per-field seams, printed values asserted; `gmrow` literals unique with `count == 1`), and update `FLOOR`. All RED first.
- [x] 3.2 `ready-run-wait.md` step 2 sentence: run the wait fence as written; only step 3 decides.
- [x] 3.3 Launch fence: write `${RATCHET_READY_MODE:+$RATCHET_READY_MODE:}${PREPUSH_LANE_BUDGET:-default}` to `$D/bounds`.
- [x] 3.4 Verdict fence: `default` gives the retry line; a value containing `:` gives the unchanged stop line; any other value gives the `READY_LANE load-wait:` line with full exports.
- [x] 3.5 Load-wait fence (`<!-- ready-ratchet-lane-loadwait:start -->`): 29 polls x 60 s, numeric regex guard then `awk` strict `<` on field 2, non-numeric keeps waiting, `load-ok`/`load-timeout` lines. State the caps and the ~5.5 h worst case.
- [x] 3.6 Rewrite the UNMEASURED bullet; `rely-on-ci-reply.md` item 5. `grep -c 'do not retry again in this session'` prints 0.
- [x] 3.7 Re-check any byte-budget lint on the two references.

## Phase 4: Learnings

- [x] 4.1 Create `knowledge-base/project/learnings/workflow-issues/2026-12-17-a-ratchet-lane-member-bounded-below-its-measured-runtime-is-never-measured.md` (proposal 5 frontmatter and text; Prevention points at the shipped mechanisms).
- [x] 4.2 Add one line to `2026-12-17-process-sub-exit-swallowing-symlink-trailing-slash-and-always-concurrency-lock.md`: step-level `!cancelled()` does not protect a job started through job-level `always()` (cite the two run pairs).

## Phase 5: Architecture records

- [x] 5.1 ADR-242 2026-12-17 amendment via `soleur:architecture`: derived bound and floor rule, hint split, retry sequence, worst case, supersession of "a second UNMEASURED leaves the PR a draft".
- [x] 5.2 ADR-216 2026-12-17 addendum: census scope, stale rule, scope rule, precondition, pointer to the `EXEMPT` literal.
- [x] 5.3 `c4-count-parity.test.sh` GREEN.

## Phase 6: Measurement and ship evidence

- [ ] 6.1 Binding supersession probe (CTO T13): push the fixed head normally, `gh run cancel` run A while `detect` is queued or in progress, push a trivial successor (run B), read both runs' jobs. Pass: A's `detect` cancelled and `quality-advisory` with 0 steps. Record B's lag. Do not edit the PR body during the probe.
- [ ] 6.2 PR body: before rows, 585 s / 618 s baselines, the 5-of-5 negative control, probe run IDs and result, the RED census excerpt, `Closes #14319`, `Ref #11556`.
- [ ] 6.3 Ship ready path: launch the lane only once load5 < nproc; act only on step 3's `READY_LANE` line.
- [ ] 6.4 CI's required `test` is green on the head's `ready_for_review` run.

## Phase 7: Post-merge (agent-run)

- [ ] 7.1 Confirm the merge_group run went green and #14319 closed.
- [ ] 7.2 One progress comment on #11556 (`A4 partial`, `E2 partial`); no body edit, no box ticks.
- [ ] 7.3 Proposal queue: approve (only from an operator-attached session) and `apply` each of the five ids once the PR is MERGED; otherwise they stay `pending-operator` and the summary says so.
- [ ] 7.4 Comment on #14072 that ARCH-E1 is partially folded.
