# Tasks: ship/review seven retro proposals (+ #13597)

Plan: `knowledge-base/project/plans/2026-12-08-fix-ship-review-seven-retro-proposals-plan.md`.
Rulings: `decision-challenges.md` (D1-D15, E1-E4, F1-F11, R1-R11). Write each failing test before its change.
Send long output to `/var/tmp` files; bound every command with a timeout.

## Phase 1: Setup

- [ ] 1.1 Check preconditions P1 (#13439 carries the pr13586-p3 evidence comment) and P2 (#13718 is OPEN).
- [ ] 1.2 Rebase onto origin/main (ship/SKILL.md was 273944 of 273955 there at deepen time). Then measure the ship/SKILL.md budget (`lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"`, `wc -c`).
- [ ] 1.3 Phase 0 (D3): move the `**Required-set read (#11544).**` paragraph into `ready-run-wait.md`.
  - [ ] 1.3.1 Rebase its link to `../../../scripts/required-set-report.sh`, and change its self-link into "the section … below".
  - [ ] 1.3.2 Leave a pointer of 160 bytes or fewer in SKILL.md; grep plugins, apps, scripts and .claude for pins on the moved phrases; re-measure.

## Phase 2: Core Implementation

- [ ] 2.1 Phase 1: P1 disarm exit and #13597, on both fences (ship `phase-7-poll-block` and the merge-pr §5.2 mirror).
  - [ ] 2.1.0 Fixture plumbing: `MOCK_ARMED_FALSE_AT` for the raw read, `merged`/`closed` GQL modes, a recording `sleep` shadow, a per-row block helper that substitutes `<armed-by-this-run>`, and a Q-row fetch-error knob.
  - [ ] 2.1.1 Fixture rows first: Q14, Q14b, Q14b-errexit, Q14c, Q4d, Q14d (`ASEEN0=1`), Q14f, Q14g, Q14h (MERGED and CLOSED in one row), Q14j, Q14j-unset, Q6i, Q6j. Append them to `WANTQ` and add the parity tokens.
  - [ ] 2.1.2 Add the `ASEEN0="<armed-by-this-run>"` placeholder line and the `aseen` latch (set on qwait and on `$qs` queued/armed reads).
  - [ ] 2.1.3 Capture the raw read as `amr` under the existing guard. Add the confirming `--queue-state` read (with `|| true`) before the `if`-chain, in the case order MERGED/CLOSED → skip, queued/armed → today's path, dequeued → stop, else → `[ship.phase7.disarmed] raw=… queue-state=…`.
  - [ ] 2.1.4 Make `elif [[ "$dq" == skip ]]; then :` the first arm after the qwait branch. Use no `continue`.
  - [ ] 2.1.5 #13597: a fetch-error tick neither adds to nor resets `qidle` or `rs_hold`.
  - [ ] 2.1.6 Prose:
    - queue-mode.md "Disarmed after armed" (the E2 next step and the F5 outage form);
    - the SKILL.md unreadable-answer qualifier;
    - the `ASEEN0` substitution clause;
    - fix step 4 "stop the Phase 7 Monitor (TaskStop), then", plus the `SR_DISARM` pin;
    - the merge-pr pointer.
- [ ] 2.2 Phase 2: B-p2, a batched CI fix push (R2).
  - [ ] 2.2.1 Add a `## One fix push per settled run` section to ci-run-diagnosis.md. It routes in two arms on the terminal line of `monitor-pr-checks.sh … --max-polls 25`.
  - [ ] 2.2.2 Add a pointer of 150 bytes or fewer in ship fix step 4. Add no new `git push` line.
- [ ] 2.3 Phase 3: the P5 registry, preflight and drift test (R3, R4), plus P3 part 3.
  - [ ] 2.3.1 Write the `token-sweep-registry.test.sh` preflight and drift sections first (Guard 3, 12 mutants).
  - [ ] 2.3.2 Create `scripts/token-sweep-registry.tsv` with the columns `id ere scope_ere suite anchor runner` and exactly four seed rows.
  - [ ] 2.3.3 Create `token-sweep-preflight.sh`:
    - the order is usage, then the registry-absent check, then the refs;
    - the hunk path comes from the `diff --git` header;
    - it scans `+` and `-` lines;
    - `run=` is printed last.
  - [ ] 2.3.4 Add the ready-run-wait.md "closed-set token sweeps" guard step, plus a top-of-file sentence about the extractors.
  - [ ] 2.3.5 Add the risk-tier-and-fix-rounds.md item 5 verification-seat prose (no `${CLAUDE_PLUGIN_ROOT}/`, no `gate-or-skip`).
- [ ] 2.4 Phase 4: create `ship/references/rely-on-ci-reply.md` (R11) and link it from the ready-run-wait.md guard header.
- [ ] 2.5 Phase 5: B-p1, a ratchet-lane PASS before ship's ready (R5, R9, R10).
  - [ ] 2.5.1 Write `ready-ratchet-lane-fence.test.sh` first (18 rows).
  - [ ] 2.5.2 Launch block:
    - a state file under `$(git rev-parse --git-dir)/ratchet-ready`;
    - clear this head's files;
    - the headRefOid check;
    - the lane path resolved from the top level;
    - a `setsid` launch with a fallback, and an atomic rc file.
  - [ ] 2.5.3 Wait with a Monitor until the rc file exists or the state is not `launched`.
  - [ ] 2.5.4 Verdict block:
    - read the state first;
    - take the last verdict line, with rc 0;
    - ABORT refuses;
    - a fetch-failed PASS gets `stale-base`;
    - for a RED that main also shows, follow `red-on-main-quarantine.md`.
  - [ ] 2.5.5 Rewrite the ship/SKILL.md Phase 4 ratchet-lane bullet. Add no second `gh pr ready`.
  - [ ] 2.5.6 Add the ADR-242 amendment (R9).
- [ ] 2.6 Phase 6: the P4 CI-red reduced round, in its own commit group (R6, R7).
  - [ ] 2.6.1 Write `ci-red-reduced-eligible.test.sh` first. Its rows:
    - eligible;
    - one row per reason;
    - usage and git-error;
    - sync-merge;
    - second reduced round;
    - two panels;
    - replay twins.
  - [ ] 2.6.2 Create `ci-red-reduced-eligible.sh --head <F>`:
    - anchor on the latest `Reviewed-Coverage: full` commit, else `no-full-panel`;
    - 15 `REASONS` tokens;
    - the fifth `SENSITIVE_PATH_RE` copy.
  - [ ] 2.6.3 Add `emit-review-trailer.sh --mode reduced`: a new accepted value, fix-round only, with an explicit `reduced` exemption in the derive block. Add its test rows.
  - [ ] 2.6.4 Add the risk-tier-and-fix-rounds.md item 4 reduced-round prose (`seats=` lists what ran, and the `coverage=` definition).
  - [ ] 2.6.5 Add the five D5 pins to `review-tier-parity.test.ts`. The pin-2 failure message lists all five regex sites.
  - [ ] 2.6.6 Add the ADR-267 addendum.
- [ ] 2.7 Phase 7: B-p3(b), a format-only self-check of the comment read by the posted id (R1).
  - [ ] 2.7.1 Add a self-check section to `arm-check-sites.test.sh` with 7 rows, including the unpushed-trailer-head and latest-not-posted rows. Add the parse fence's start and end markers first (none exist today).
  - [ ] 2.7.2 Add the parse fence to review-evidence-comment.md `## The comment` (additions only, no Arm-check copy).
- [ ] 2.8 Phase 8: `proposal-queue.sh apply` (approved → applied, runs headless). The verb and the `applied` status are both new; `decide`'s headless refusal stays. Write the test rows first, then update `--help` and the `decide` wording.

## Phase 3: Testing and Registration

- [ ] 3.1 Register the three new suites in `test-affected-paths.sh`, `suite-durations.tsv` and `suite-shard-legs.tsv`. Map the registry, the preflight and every registered suite to `token-sweep-registry.test.sh`.
- [ ] 3.2 Measure the poll fixture's verdict count and set `MIN_VERDICTS` once. Record the fixture's runtime for the PR body.
- [ ] 3.3 Run AC1-AC18 (the plan's Acceptance Criteria), including:
  - the orphan lint and the vacuity floor;
  - the budget lint;
  - changed-path-readers and ci-head-verdict;
  - the plugin-root-anchoring vitest and ship-battery-owed;
  - the ruling gate.
- [ ] 3.4 Dogfood: run `token-sweep-preflight.sh --base origin/main` on this PR (expect plugin-root-anchoring, not ship-battery-owed), and run what it selects.
- [ ] 3.5 PR body:
  - `Closes #13597`;
  - the Guard 3 mutation table;
  - the real-SHA replay verdicts;
  - the fixture runtime;
  - any dropped registry seed.
- [ ] 3.6 Post-merge: run `proposal-queue.sh apply` for Set A (the main checkout's `.soleur/retrospective-proposals`, found through `--git-common-dir`) and Set B (`<git-common-dir>/soleur-session-state/retrospective-proposals`). Report any proposal that is not approved.
