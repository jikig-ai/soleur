---
feature: Apply four #13441 retrospective proposals (ship pre-ready pointer, disarm-first, kb-literal sharp edge, Phase 7 shard_red)
issue: "#13441"
pr: "#13543"
branch: feat-one-shot-retro-13441-ship-proposals
plan: knowledge-base/project/plans/2026-12-04-chore-apply-13441-retro-ship-proposals-plan.md
lane: cross-domain
status: ready-for-work
---

# Tasks: apply four #13441 retro proposals

Run the budget lint after every ship/SKILL.md edit, in the same Bash call:
`python3 scripts/lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"`.

## Phase 1 — Setup

- [ ] 1.1 Re-measure the baseline: `jq .ceilings.ship plugins/soleur/test/skill-body-budget.json` and
  `wc -c < plugins/soleur/skills/ship/SKILL.md`. Re-read the plan's byte table if other PRs have landed.
- [ ] 1.2 The parent pipeline runs the proposal-queue `decide` calls for the four ids; this task list does not.

## Phase 2 — Core implementation (prose)

### 2.1 Fund the budget (plan Phase 0)

- [ ] 2.1.1 Collapse the `# rc=99 comes only from with_lock` comment in ship `### CI Status Check` to one line.
  Keep "never report contention alone" and leave the code lines untouched.
- [ ] 2.1.2 Shorten the `with_lock <name> <timeout_s>` paragraph. Keep "`--` separator is required" and the rc 99
  directive.
- [ ] 2.1.3 Shorten the Phase 7 "Note: The DIRTY (merge conflict) exit" note.

### 2.2 s1 pre-ready pointer (plan Phase 1)

- [ ] 2.2.1 Fold the `${CLAUDE_PLUGIN_ROOT}/skills/ship/references/ready-run-wait.md#before-gh-pr-ready-the-repo-wide-guards`
  link into the start
  of the "If the PR is a draft" paragraph, saying "as separate Bash calls".

### 2.3 s3 disarm first (plan Phase 2)

- [ ] 2.3.1 Add the step 4 lead-in: before editing any file, read `autoMergeRequest` and run
  `gh pr merge <number> --disable-auto` when it is `true`.
- [ ] 2.3.2 Delete the false "Re-queuing auto-merge is sufficient" note.
- [ ] 2.3.3 Edit `ship/references/cto-ruling-armed-push.md`:
  - drop "push armed or disarm first" and the armed-push re-queue clause;
  - change the load line to "(auto-merge already disarmed)" and "disarm and return" to "return to the operator
    (auto-merge stays off)";
  - keep the pre-push condition and the push bound;
  - re-arm goes through the arm check.
- [ ] 2.3.4 In `review/references/review-evidence-comment.md`:
  - change "before pushing a fix" to "before editing for a fix";
  - add the #13490 reason, cite the merge-queue-ejections learning by its full one-line path, and add "Tracked in
    #13490";
  - change the `--match-head-commit` bullet to "before a later fix".
- [ ] 2.3.5 Comment on #13490 asking that the review-evidence-comment.md clause be removed when it closes.

### 2.4 s6 sharp edge (plan Phase 3)

- [ ] 2.4.1 Replace the `no bare knowledge-base/ literals in test argv` bullet with the corrected one-bullet text.
  It names no exemption words.

## Phase 3 — Testing and the fence (plan Phase 4, test first)

- [ ] 3.1 RED commit in `plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh`:
  - [ ] 3.1.1 Add the QGH modes `staggered` (a cumulative, fixed-order list), `hostile` and `same_tick`, and the
    `MOCK_SHARD_*_FROM` / `MOCK_REQ_FAIL_FROM` knobs. Document them and the order in the mock header.
  - [ ] 3.1.2 Add rows S1, S2 and S3 and a `WANTS` row-set pin. S2 runs under `SCENARIO_SET_E=1` and `LC_ALL=C.UTF-8`.
    Every S row sets `MOCK_RULES=noqueue MOCK_MSS=UNSTABLE SCEN_ROOT="" Q_TAIL="" MOCK_MERGED_AT=8`.
    Tick-anchored patterns go in must-match and bare-name patterns in `ONCE`. S1 pins the exact first line,
    tail included.
  - [ ] 3.1.3 V16: append the bare `shard_red\] check='test'` to its newline-separated `ONCE`, and add a `[1/90]`
    must-match. Add `shard_red` to the must-not patterns of V1 and V2.
  - [ ] 3.1.4 Add three tokens to the both-fence queue-mode list: the marker, the `shard_names=$'\n'` init, and the
    sanitizer literal.
  - [ ] 3.1.5 Run the suite in the background with a 600000 ms timeout. Record the failing count in the commit
    message.
- [ ] 3.2 GREEN in both fences (ship `phase-7-poll-block` and merge-pr §5.2):
  - [ ] 3.2.1 Append `; shard_names=$'\n'` to the init line. After the inner required loop, add the shard_red echo,
    sanitized with `${n//[^A-Za-z0-9 ._\/(),-]/}` + `${n:0:100}` and printed once per name.
  - [ ] 3.2.2 Run the `MOCK_CHECKS=` census and list the affected rows in the commit message.
  - [ ] 3.2.3 Re-run the suite: 0 fail, and the pass count is above 2966.
- [ ] 3.3 ship prose:
  - the `**Required-check failure exit.**` shard_red clause;
  - "React to the final state" says `shard_red` and `queue_wait` lines are not final;
  - the bounded re-arm clause, with a link to monitor-hygiene.md.
- [ ] 3.4 merge-pr prose: add a shard_red sentence after the `required_failed`/`dirty` sentence, and add the S rows
  to the Mirror invariant.

## Phase 4 — Verification and tracking (plan Phase 5)

- [ ] 4.1 AC1 budget: lint OK, and ship is at least 100 B under its ceiling.
- [ ] 4.2 Run these suites: `ci-head-verdict`, `arm-check-sites` and `concurrent-ship`;
  `bun test pr-merge-poll components workflow-fidelity`; `scripts/test-affected-kb-consumers.test.sh`; and
  `tests/scripts/test-trio-baseline-census.sh`.
- [ ] 4.3 Run the AC2-AC5, AC8 and AC9 awk/grep commands from the plan.
- [ ] 4.4 File the tracking issue for the harness.ts Monitor wording. Cite the session schema, say that 90 ticks
  cannot fit in one window, and set the milestone from roadmap.md. Link it in the PR body.
