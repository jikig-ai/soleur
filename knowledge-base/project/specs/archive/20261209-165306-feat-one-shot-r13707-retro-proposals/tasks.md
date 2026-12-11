# Tasks: feat-one-shot-r13707-retro-proposals

Plan: `knowledge-base/project/plans/2026-12-09-fix-hooks-ship-review-r13707-retro-proposals-plan.md` (deepened 2026-12-09).
One PR (#13813), one commit per task group 2.1-2.7 (2.3 touches only the pkill guard and its suite), tests RED on
origin/main before code. Never put the pkill/pgrep `-f` spelling in a Bash command (not even in a grep pattern or a
`--rationale`): write fixtures with the Write/Edit tools and use `-[f]` in searches.

## Phase 1: Setup

- [x] 1.1 `git fetch origin main`; confirm no other worktree's `test-all.sh` is running before any suite run.
- [x] 1.2 Record baselines: `wc -c` of ship, review, postmerge SKILL.md; current pins (`EXPECTED_CASES=83`, `=49`,
  `MIN_ASSERTIONS=139`, `passes -eq 169`, `passes -eq 20`, `MIN_VERDICTS=3603`).

## Phase 2: Core Implementation

- [x] 2.1 P3+P4 (one commit): redaction-gate cause and `apply` result line
  - [x] 2.1.1 RED rows AP1b, GQ1-GQ6 in `proposal-queue.test.sh` (rc == 1 asserted; GQ1 also the engine path;
    GQ3 rc 127 -> exact fixed string; GQ4 exact `(rc=2): ` line with ESC/C1/bidi inside the first 300 chars, canary
    first line, trailing blank line; GQ6 non-UTF-8 stderr); `ap_queue` setup `apply` stdout to /dev/null.
  - [x] 2.1.2 RED missing-engine row in `retrospective-redact.test.sh` (path + `SOLEUR_REDACT_ENGINE_PATH`).
  - [x] 2.1.3 `retrospective-redact.sh` missing-engine line names the path and the env var.
  - [x] 2.1.4 `proposal-queue.sh` `scrub_file`: D2 (forward only rc 2, last non-empty line, CTRL_RE widened to C1 and
    bidi, cut to 300, `errors="replace"`; fixed strings otherwise).
  - [x] 2.1.5 `apply` prints `applied <id> pr=<N>`; usage header updated. Bump both final pins.
- [x] 2.2 P1: merge-gate refusals name the bare disarm
  - [x] 2.2.1 RED: one new case function per suite (`t_d3_disarm_hint`, `t18_disarm_hint`) looping rows (a), (b)
    `--squash --auto`, (c') `$PR`, asserting the FULL verbatim sentence; `EXPECTED_CASES` 83 -> 84, 49 -> 50.
  - [x] 2.2.2 `merge_disarm_hint` in `lib/incidents.sh` below `merge_disarm_only` (herestring `grep -qF`).
  - [x] 2.2.3 Wire both deny sites with `hint="$(merge_disarm_hint "$CMD" 2>/dev/null || true)"`.
  - [x] 2.2.4 Run `incidents.test.sh`.
- [x] 2.3 P2 (its own commit): pkill `-f` arm closed shape list (D1-amend)
  - [x] 2.3.1 RED rows F1-F20 incl. F6b, F12a-f, F18a-f, F19a-e (herestrings only; keep the `grep-q-pipe-guard`
    pin at `= | 4`); set `MIN_ASSERTIONS` to the exact new total.
  - [x] 2.3.2 Self-contained guard-local `_pk_heredoc_prose_only` implementing conditions (1)-(5) with its own
    first-exact-terminator matcher; fail closed on error or time overrun; do not call or edit `strip_heredocs`.
  - [x] 2.3.3 Append the bracket-hint paragraph to the `-f` reason; header: threat model line, pins-move-together list.
- [x] 2.4 P5: shard_red echo names the disarm
  - [x] 2.4.1 RED: S1 literal row and `sr_bad=` shape regex; census stays `1 gh pr merge`; add a call recorder to
    S1's gh stub (none exists today) and assert zero `pr merge` calls, no `UNEXPECTED gh call`, and at least one
    `pr checks` call (positive control); replace the S-prose pin on the rewritten sentence; raise `MIN_VERDICTS`.
  - [x] 2.4.2 `ts=` split + new verbatim tail (merge-queue sentence kept) in ship/SKILL.md and merge-pr/SKILL.md
    (single quotes, no backticks).
  - [x] 2.4.3 Trim >= 135 bytes of ship prose (pointer sentence first); list each cut in the commit body; aim <= 273,905.
- [x] 2.5 P6: bounded seat and fix-agent replies
  - [x] 2.5.1 Reply-contract bullet in `risk-tier-and-fix-rounds.md`; rewrite the `/var/tmp/review-` bullet to the
    run-dir path; D3a gap note.
  - [x] 2.5.2 review/SKILL.md: "a scratchpad file" -> "its seat file" (net <= 0 bytes).
  - [x] 2.5.3 File a follow-up issue for an enforced seat contract (script-printed brief); cite it in the reference.
- [x] 2.6 P7: postmerge Phase 5.85 (D5, D5-amend, D5-script)
  - [x] 2.6.1 RED suite `postmerge/test/plan-agent-steps.test.sh` PS1-PS15 on synthesized fixtures.
  - [x] 2.6.2 `postmerge/scripts/plan-agent-steps.sh --merge-sha --pr --list`: diff-first lookup via
    `changed-paths.sh` (or the three-flag diff form), steps, `<N>`/`<MAIN_ROOT>` substitution, placeholder,
    metachar, flag, allowlist, `git ls-tree` mode, `# postmerge-safe` marker; executes nothing; fails closed.
  - [x] 2.6.3 Add `# postmerge-safe` to `proposal-queue.sh` (the only marked script).
  - [x] 2.6.4 postmerge/SKILL.md Phase 5.85 (detached worktree + trap, run the classifier, `classifier-error`,
    execute `run` lines byte-identical, report, deferral resume line, scope note) and the Phase 7 summary line.
  - [x] 2.6.5 Register the suite in `scripts/lib/test-affected-paths.sh` and `scripts/suite-durations.tsv`.
- [x] 2.7 P8: the learning
  - [x] 2.7.1 File the `13751-06` (phase-sliced skill bodies) tracking issue after a duplicate check.
  - [x] 2.7.2 Create the learning at the proposal's `target_file` path, linking that issue and saying it records,
    not fixes.

## Phase 3: Testing

- [ ] 3.1 Run every touched suite by name under `timeout`, rc quoted (plan Phase 8 list, incl. `plan-agent-steps`
  and `changed-path-readers`).
- [x] 3.2 `python3 scripts/lint-skill-body-budget.py`; `git diff --quiet origin/main...HEAD -- plugins/soleur/test/skill-body-budget.json`.
- [x] 3.3 `python3 scripts/lint-guard-contract.py <plan>` reports 4 entries.
- [ ] 3.4 Affected-test selection once; never a full gate while another worktree's run is live.
- [ ] 3.5 If #13709 merges first: rebase, re-run poll fixtures and the budget lint.

## Phase 4: Post-merge (agent-run)

- [ ] 4.1 Run the plan's `### Post-merge (agent-run, no operator step)` block exactly once (postmerge 5.85, or by
  hand with `<N>` and `<MAIN_ROOT>` substituted) from a detached worktree of the merge commit; confirm all 8
  `r13707-` ids show `applied`.
