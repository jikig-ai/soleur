---
feature: Implement the approved J-a retrospective proposals as one bundle
issue: "#12867 (Ref only; this PR closes no issue)"
pr: "#13883"
branch: feat-one-shot-ja-retro-proposals-bundle
plan: knowledge-base/project/plans/2026-12-10-chore-ja-retro-proposals-bundle-plan.md
status: ready-for-work
---

# Tasks: J-a retrospective proposals bundle

Each phase is one commit. Tests go RED before the fix (`cq-write-failing-tests-before`). Do not edit
`scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/pre-push-ratchet-lane.sh`,
`tests/scripts/lib/jump-holder-gate.sh`, `AGENTS.rules.md`, or any SKILL.md `description:` line.

## Phase 1 - Prod-write defer gate denies a subagent (ja-wf-02, ja-te-01)

- [x] 1.1 Add rows S1-S11, S6b-S6d, S11b and the widened-pattern rows (with must-NOT-match controls) to
  `.claude/hooks/prod-write-defer-gate.test.sh`; raise its anti-vacuity floor; see them RED.
- [x] 1.2 Add the subagent arm to `.claude/hooks/prod-write-defer-gate.sh` BEFORE the bypass block (local `jq` read of
  `agent_id` that fails closed, empty string is top-level, `OPACK_DECIDED=1`, reason with no other-spelling advice,
  `deny_subagent` / `would_deny_subagent` incident kinds).
- [x] 1.2b Widen the terraform (options before `apply`) and doppler (`--config=prd`, `DOPPLER_CONFIG=` prefix,
  `secrets upload`) TARGETS patterns.
- [x] 1.3 Add both kinds to the documented list in `.claude/hooks/lib/incidents.sh`; one sentence in `.claude/hooks/README.md`.
- [x] 1.4 Apply each Guard 1 mutation once and confirm its row goes RED.

## Phase 2 - Seat guard liveness (ja-lc-02, ja-sk-01, ja-te-04 part B)

- [x] 2.1 Write `plugins/soleur/skills/review/test/seat-guard-preflight.test.sh` (rows P1-P7 plus harness rows); RED.
- [x] 2.2 Write `plugins/soleur/skills/review/scripts/seat-guard-preflight.sh` (`--loaded-root`, reference from
  `git show origin/main:plugins/soleur/hooks/hooks.json` where any failure means `reference=none`, basename
  comparison, kill switch, `no-jq`, `no-loaded-root`, `loaded=` on every line). The lead runs origin/main's copy via
  `git show … | bash -s` in this repo (remote URL check), the loaded copy elsewhere, never the worktree copy.
- [x] 2.3 Write `plugins/soleur/skills/review/references/seat-brief-base.md` and
  `plugins/soleur/skills/review/test/seat-brief-base.test.sh` (whole-line pins, canary exception clause).
- [x] 2.4 Write the learning `knowledge-base/project/learnings/2026-12-09-a-terraform-only-stub-let-a-review-seat-reach-prd-doppler.md`
  (measured stale-root cause; honest scope; secret named by NAME only).
- [x] 2.5 Apply each Guard 2 and Guard 3 mutation once; confirm RED.

## Phase 3 - Seat-stop classifier (ja-nc-01, ja-sk-03, ja-wf-03 item 3)

- [x] 3.1 Capture the real record shapes from a local `subagents/agent-*.jsonl` (completed, end_turn, hook deny; the
  context-exhausted shape only if one exists); record the CLI version.
- [x] 3.2 Write `plugins/soleur/skills/review/test/seat-stop-classify.test.sh` (one fixture per class incl.
  `hook-deferred`, unrecognised shape, precedence, last-line `WROTE`, symlink, missing file, `--canary` rows incl. a
  lying reply, `--cred-reach` rows, the planted-secret row); RED.
- [x] 3.3 Write `plugins/soleur/skills/review/scripts/seat-stop-classify.sh` (classes, `--canary`, `--cred-reach`; all
  `jq` stderr to `/dev/null`).
- [x] 3.4 Add `sweep --stop-class <enum>` with `stop_class` / `stop_class_count` to `plugins/soleur/scripts/seat-liveness.sh`;
  rows in `plugins/soleur/test/seat-liveness.test.sh`.

## Phase 4 - Fix-round reference (ja-sk-02, ja-wf-01, fix-round-class-ledger, ja-og-01, ja-sk-06, ja-og-02, ja-sk-01)

- [x] 4.1 Edit item 4 of `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`: the one-line ledger
  format, the SIBLING rewrite, the residual rule, the escalation option order, NARROWS.
- [x] 4.2 Edit §Briefing: template pointer, the #9448 bullet (lead's next step), the classifier action list, the
  credential-reach bullet with concrete triggers.
- [x] 4.3 Run `bun test plugins/soleur/test/review-tier-parity.test.ts` and the other suites that pin this file.

## Phase 5 - Learnings (ja-lc-03 / ja-og-01 content, ja-lc-01, ja-lc-04)

- [x] 5.1 `## Amendment — 2026-12-10` in the 2026-12-08 sweep learning.
- [x] 5.2 `## Recurrence — 2026-12-09` in the 2026-10-19 hook-deferred learning and the 2026-10-12 conflicted-PR learning.

## Phase 6 - Skill text under the byte budget (ja-og-02, ja-nc-03 links, ja-sk-04, ja-wf-04, ja-sk-05)

- [x] 6.1 Measure `python3 scripts/lint-skill-body-budget.py` before any SKILL.md edit.
- [x] 6.2 review SKILL.md: filing passage to pointer; EMPTY bullet to SK-03 pointer; preflight + probe + abort sentence
  on the credential-strip bullet; OG-02 bullet with triggers. Net delta at most 0 (target -100 or better).
- [x] 6.3 Write `plugins/soleur/skills/review/references/issue-filing-checklist.md`; link it from work and ship SKILL.md.
- [x] 6.4 work SKILL.md Phase 2 step 9: the `git ls-files -u` sentence and the CI-owned-task sentence; trim in the same diff.
- [x] 6.5 plan SKILL.md "Save Tasks to Knowledge Base": the no-bare-battery task sentence.
- [x] 6.6 `plugins/soleur/skills/one-shot/references/operator-constraints.md` item 5 and item 3's phrase test; run
  `bash plugins/soleur/test/ship-battery-owed.test.sh` (T21).
- [x] 6.7 Re-measure: every grown SKILL.md keeps at least 50 bytes free.

## Phase 7 - Unmerged-index refusal at the affected gate (ja-te-03, ja-sk-04)

- [x] 7.1 Rows U1-U5, U2b (unresolved modify/delete), U3 (garbage `.git/index`) plus harness rows in
  `plugins/soleur/scripts/affected-tests.test.sh`; RED. The check sits after `cd "$REPO_ROOT"`.
- [x] 7.2 Inline check in `plugins/soleur/scripts/affected-tests.sh`; remedy arms in
  `plugins/soleur/scripts/lib/affected-tests/common.sh`; reasons in `affected-gate-contract.md`.
- [x] 7.3 Apply each Guard 4 mutation once; confirm RED.

## Phase 8 - Filing dry-run (ja-nc-03)

- [x] 8.1 Write `.claude/hooks/lib/filing-dry-run.test.sh` (Guard 6 rows, `gh` sentinel stub); RED.
- [x] 8.2 Write `.claude/hooks/lib/filing-dry-run.sh` (`issue create …` argv; exactly `guardrails.sh`,
  `follow-through-directive-gate.sh`, `background-poll-prefer-monitor.sh`, run directly; stub PATH, temp
  `GH_CONFIG_DIR`, empty tokens; one-statement refusal; worst-wins; temp incidents ledger; drift test on the list).
- [x] 8.3 Append the readable-location sentence to the `guardrails.sh` body-file refusal; one row in `guardrails.test.sh`.

## Phase 9 - run-health post-seal resume (ja-wf-03, ja-te-02)

- [x] 9.1 Rows (1)-(6) in `plugins/soleur/scripts/run-health-emit.test.sh`; RED.
- [x] 9.2 `resumes[]` and `unclosed_phases` in `plugins/soleur/scripts/run-health-emit.sh`; schema doc sentence.
- [x] 9.3 `run_health_resumed_after_seal` signal and `resealed=` detail in `triage-session.sh`; rows in `proposal-queue.test.sh`.

## Phase 10 - Glossary (ja-gl-01, ja-gl-02, 13751-08)

- [x] 10.1 Read `glossary-format.md`; add the pointer entries: fix round, run-time plan binding, Lane second sense,
  Seat, runner-changed (degrade).

## Phase 11 - Gate-suite hermeticity row (ja-te-04 part A)

- [x] 11.1 Re-check the connector branch's file list; add the one `command -v` resolution row to
  `tests/scripts/test-jump-holder-gate.sh`; `MIN_CASES` 279 to 280.

## Phase 12 - Final checks

- [x] 12.1 `python3 scripts/lint-guard-contract.py` on the plan; `shellcheck` on every new or edited `.sh`.
- [x] 12.2 Run each touched suite directly, then the affected gate once: (owner 2026-12-10: affected gate moved to CI at ready, machine contended)
  `bash plugins/soleur/scripts/gate-or-skip.sh`. CI's required `test` check on the pushed head owns the full battery.
- [x] 12.3 `bash scripts/pre-push-ratchet-lane.sh` on the final head; quote its verdict line in the PR body. (owner 2026-12-10: not run locally; CI at ready)
- [x] 12.4 File the four tracking issues (plugin-root freshness gate; `test-all.sh --affected` refusal after #13763;
  `operator-stage-approval.sh` subagent deny; the text gate's `git push` / Write-tool-script residuals) using the new
  checklist and dry-run.
- [x] 12.5 Update the draft PR #13883 body: `Ref #12867`, per-id table, rulings table, tracking issues, the
  bare-`test-all.sh` residual sentence. Keep the PR draft.
