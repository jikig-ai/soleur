# Tasks: feat-one-shot-r13707-retro-proposals

Plan: `knowledge-base/project/plans/2026-12-09-fix-hooks-ship-review-r13707-retro-proposals-plan.md`.
One PR (#13813), one commit per phase, tests RED on origin/main before code. Never put the pkill/pgrep
`-f` spelling in a Bash command until Phase 3 lands: write fixtures with the Write/Edit tools.

## Phase 1: Setup

- [ ] 1.1 `git fetch origin main`; confirm no other worktree's `test-all.sh` is running before any suite run.
- [ ] 1.2 Record baselines: `wc -c` of ship, review, postmerge SKILL.md; current pins (`EXPECTED_CASES=83`, `=49`,
  `MIN_ASSERTIONS=139`, `passes -eq 169`, `passes -eq 20`, `MIN_VERDICTS=3603`).

## Phase 2: Core Implementation

- [ ] 2.1 P3+P4 (one commit): redaction-gate cause and `apply` result line
  - [ ] 2.1.1 RED rows AP1b, GQ1-GQ5 in `proposal-queue.test.sh` (GQ3: rc 127 -> fixed string, canary absent;
    GQ4: rc 2, 400-char ESC line -> <= 300 chars, no control byte); `ap_queue` setup `apply` stdout to /dev/null.
  - [ ] 2.1.2 RED missing-engine row in `retrospective-redact.test.sh` (path + `SOLEUR_REDACT_ENGINE_PATH`).
  - [ ] 2.1.3 `retrospective-redact.sh` missing-engine line names the path and the env var.
  - [ ] 2.1.4 `proposal-queue.sh` `scrub_file`: D2 (forward only rc 2, one CTRL_RE line cut to 300; fixed strings otherwise).
  - [ ] 2.1.5 `apply` prints `applied <id> pr=<N>`; usage header updated. Bump both final pins.
- [ ] 2.2 P1: merge-gate refusals name the bare disarm
  - [ ] 2.2.1 RED rows (a), (b), (c') in `pre-merge-rebase.test.sh` (`t_d3_disarm_hint`) and
    `ship-unpushed-commits-gate.test.sh` (`t18_disarm_hint`), asserting the FULL verbatim sentence; bump `EXPECTED_CASES`.
  - [ ] 2.2.2 `merge_disarm_hint` in `lib/incidents.sh` below `merge_disarm_only` (herestring `grep -qF`).
  - [ ] 2.2.3 Wire both deny sites with `hint="$(merge_disarm_hint "$CMD" 2>/dev/null || true)"`.
  - [ ] 2.2.4 Run `incidents.test.sh`.
- [ ] 2.3 P2 (its own commit): pkill `-f` arm sink allowlist
  - [ ] 2.3.1 RED rows F1-F17 (herestrings only; keep the `grep-q-pipe-guard` pin at `= | 4`); bump `MIN_ASSERTIONS`.
  - [ ] 2.3.2 Guard-local `_pk_heredoc_prose_only` implementing D1 conditions (1)-(6); fail closed on any error;
    reuse `readonly_arm`'s lazy-source line; do not edit `strip_heredocs`.
  - [ ] 2.3.3 Append the bracket-hint paragraph to the `-f` reason; update the header (accepted-gap note, pins-move-together list).
- [ ] 2.4 P5: shard_red echo names the disarm
  - [ ] 2.4.1 RED: S1 literal row and `sr_bad=` shape regex in `ship-phase-7-poll-fixtures.test.sh`; census stays `1 gh pr merge`;
    the recording gh stub logs zero `pr merge` calls for a shard_red tick.
  - [ ] 2.4.2 `ts=` split + new verbatim tail in ship/SKILL.md and merge-pr/SKILL.md (single quotes, no backticks).
  - [ ] 2.4.3 Trim >= 135 bytes of ship prose (pointer sentence first); list each cut in the commit body; aim <= 273,905.
- [ ] 2.5 P6: bounded seat and fix-agent replies
  - [ ] 2.5.1 Reply-contract bullet in `risk-tier-and-fix-rounds.md`; rewrite the `/var/tmp/review-` bullet to the run-dir path; D3a gap note.
  - [ ] 2.5.2 review/SKILL.md: "a scratchpad file" -> "its seat file" (net <= 0 bytes).
  - [ ] 2.5.3 File a follow-up issue for an enforced seat contract (script-printed brief); cite it in the reference.
- [ ] 2.6 P7: postmerge Phase 5.85
  - [ ] 2.6.1 New phase before 5.9: diff-first plan lookup, heading match, step definition, allowlist, placeholder skip,
    detached merge-commit worktree with trap, per-step lines, failures to `blocking_failures`, deferral resume line, scope note.
  - [ ] 2.6.2 One Phase 7 summary line `Plan agent-run post-merge steps: ...`.
- [ ] 2.7 P8: the learning
  - [ ] 2.7.1 File the `13751-06` (phase-sliced skill bodies) tracking issue after a duplicate check.
  - [ ] 2.7.2 Create the learning at the proposal's `target_file` path, linking that issue and saying it records, not fixes.

## Phase 3: Testing

- [ ] 3.1 Run every touched suite by name under `timeout`, rc quoted (Phase 8 list in the plan).
- [ ] 3.2 `python3 scripts/lint-skill-body-budget.py`; `git diff --quiet origin/main...HEAD -- plugins/soleur/test/skill-body-budget.json`.
- [ ] 3.3 `python3 scripts/lint-guard-contract.py <plan>` reports 3 entries.
- [ ] 3.4 Affected-test selection once; never a full gate while another worktree's run is live.
- [ ] 3.5 If #13709 merges first: rebase, re-run poll fixtures and the budget lint.

## Phase 4: Post-merge (agent-run)

- [ ] 4.1 Run the plan's `### Post-merge (agent-run, no operator step)` block exactly once (postmerge 5.85, or by hand
  with `<N>` substituted) from a detached worktree of the merge commit; confirm all 8 `r13707-` ids show `applied`.
