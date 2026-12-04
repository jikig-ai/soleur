---
title: "fix: retro of #13415 batch — 11 approved proposals plus triage Exit-code colon (#13494)"
date: 2026-12-04
slug: fix-retro-13415-batch-proposals-and-13494
branch: feat-one-shot-retro-13415-batch-proposals-13494
issue: 13494
closes: 13494
type: fix
lane: cross-domain
priority: p3
domain: engineering
brand_survival_threshold: none
---

# fix: retro of #13415 batch — 11 approved proposals plus #13494

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-04
**Sections enhanced:** 6 (Phases 1-5 test designs, Guard Contract 1/3/4, Acceptance Criteria, Research Reconciliation, Files to Edit, Sharp Edges)
**Agents used:** an implementation-realism / verify-the-negative pass (general-purpose; read the cited code and built scratch repos to test the fixtures) and `soleur:engineering:review:test-design-reviewer`. Deepen gates 4.6-4.13 ran: all pass (4.9, 4.10 and 4.13 do not trigger; `lint-guard-contract.py` green; one unfenced Scope Check). The full all-agents fan-out was not run: the plan had already been through five plan-review seats and a sharp-edges pass, and the two seats above target what those could not check (does each test work against the real code).

### Key Improvements

1. T2's control could never pass: a one-sided stamp change merges clean. It now stamps both branches with distinct literals and requires exit 1 with `CONFLICT` (verified in a scratch repo).
2. T1a's durations sentinel could not exist: an incremental run writes no durations header. The base is now built by a full regen, with a different sentinel per file.
3. The postmerge stub is now query-aware and argv-strict, and R3 was added. Without that, the hardcoded-label mutant passed R1 and R2. Titles are sanitized by codepoint in a separate `jq`, so the result does not depend on the jq version.
4. Merge-pr mirror "parity" was a false claim (the test checks tokens). The new phrases join its token list, and the test file is added to Files to Edit.

### New Considerations Discovered

- A full `git archive HEAD` seed costs about 70 s per lane-test run. The seed is now scoped to about 81 MB, with a control row proving the subset is wide enough.
- The stop hook takes its project root from `resolve-git-root.sh`, not from `CLAUDE_PROJECT_DIR`. S1 now clears the operator's `SOLEUR_RETROSPECTIVE_*` env, and S1b covers the auto-pick path.
- L1, E1 and the doc pin could each pass for the wrong reason. They now check for a positive line, use neutral stderr text and anchored greps, and run under `env -u RETROSPECTIVE_TOOL_FAILURE_THRESHOLD`.
- `sync-pr-behind.sh` prints "a push would dequeue it" at runtime. It is outside AC6's three files and is already listed in #13547.

## Overview

One PR, at the operator's request, lands eleven operator-approved retrospective proposals from the PR #13467 session (run `feat-one-shot-retro-13415-ci-gate-token-phase7-absent-checks-20261203T141458Z`) and closes #13494. The work falls into five small batches, each a doc edit plus the script and test it names:

| # | Batch | Proposal ids |
|---|-------|--------------|
| 1 | Incremental shard regen keeps the `# generated-at=` line | `wf-shard-manifest-incremental-keeps-header`, `t-shard-manifest-header-stable` |
| 2 | The ci-is-the-gate token never waives the ratchet lane; two new lane members | `wf-ci-token-keeps-ratchet-lane`, `t-ratchet-lane-members`, `t-battery-owed-token-names-lane` |
| 3 | A push to a queued PR is refused; recipe for a queued PR projected to conflict | `sk-queued-push-is-refused-not-dequeued`, `sk-queue-projected-conflict-recipe` |
| 4 | Postmerge P3.5 reads the whole `ci/inngest-*` label family | `sk-postmerge-inngest-label-family`, `t-postmerge-inngest-family` |
| 5 | Triage flags an unsealed ledger; `tool_failure` matches `Exit code N` (#13494) | `sk-retro-refuses-unsealed-ledger`, `t-triage-unsealed-ledger`, #13494 |

Out of scope, by the operator's instruction: `nc-review-fix-round-thin-entry`, `nc-learnings-by-touched-path-preready`, `sk-phase7-queue-heartbeat-cadence`, `wf-archive-before-final-evidence`, and the Phase 7 `startup_failure` sync-path issue. The main checkout's uncommitted `.mcp.json` is not touched.

Draft PR: #13545. The technical forks were ruled by the CTO agent on 2026-12-04 (`knowledge-base/project/specs/feat-one-shot-retro-13415-batch-proposals-13494/decision-challenges.md`). Deferred follow-ups: #13547 (the other "a push dequeues it" sites), #13548 (branch-scope the stop hook's ON_STOP ledger auto-pick).

[Updated 2026-12-04] Revised after plan review (DHH, Kieran, code-simplicity, CTO devex) and a sharp-edges pass: T2 rebuilt without a timing-dependent mutant; a no-delta row; the postmerge read is one search call; the title strip stays out of `tr -d`; `--live-run` keeps the stop hook from firing on in-flight ledgers; the `Exit code` regex is line-anchored; widened absence greps plus presence checks; the dequeue recipe disables auto-merge first.

## Research Reconciliation — Spec vs. Codebase

| Proposal / brief claim | Reality on the tree | Plan response |
|---|---|---|
| Triage tests go in `plugins/soleur/skills/session-retrospective-compound/test/triage-session.test.sh` | No such file. Every `triage-session.sh` test (Cases 1-8, T1-T19h, T18a-T18j) lives in `.../test/proposal-queue.test.sh`, whose header names `triage-session.sh (#12575)`; the stop-hook rows (Cases 19-21) are there too. It ends with an exact pin `[[ "$passes" -eq 76 ]]` | Extend `proposal-queue.test.sh` (insert before its `echo "passes=$passes fails=$fails"` line) and move the pin (CTO Item 4) |
| `t-postmerge-inngest-family` target: `plugins/soleur/test` (a directory); "no postmerge suite exists yet" | Correct: no postmerge suite exists. The read is an inline fenced block in `postmerge/SKILL.md` | New script `plugins/soleur/skills/postmerge/scripts/inngest-open-incidents.sh` and new suite `plugins/soleur/test/postmerge-inngest-family.test.sh` (CTO Item 5) |
| `t-ratchet-lane-members`: add plugin-root-anchoring "if the proposal's condition holds (needs vitest; operator decides)" | The lane is deps-free (scratch worktree, no vitest). `conditional_reason()` is wired only to kb-consumers. `ship/references/ready-run-wait.md` §"Before `gh pr ready`: the repo-wide guards" already runs `bunx vitest run ... test/plugin-root-anchoring.test.ts` before ready, and says a rely-on-CI instruction does not defer that list | Condition does not hold: plugin-root-anchoring stays out of the lane (CTO Item 2). ready-run-wait.md is the covering gate |
| "GitHub refuses a push to a queued PR; it does not dequeue it" | Two observations of refusal (learning `2026-10-29-a-queued-prs-branch-cannot-be-pushed-to-wait-for-the-dequeue.md`, GH006; the 2026-12-03 session, `protected branch hook declined`). One counter-observation: `merge-queue-dequeue.md` cites #9477 (2026-10-05), a push followed by a `reason=manual` removal | State the ruled sentence: refused (GH006); an earlier push (#9477) removed it with `reason=manual`; either way never push, dequeue first (CTO Item 3a) |
| Verification: zero `push dequeues` / `would dequeue` in `merge-queue-dequeue.md` and `ship/SKILL.md` | `ship/SKILL.md` carries the claim in two Phase 7 fence echo strings and the "Auto-sync on BEHIND" prose; `merge-pr/SKILL.md` mirrors both echoes (the `ship-phase-7-poll-fixtures.test.sh` mirror check compares fingerprint tokens, not these parentheticals) and repeats one in its §5.2 prose. The doc says it four ways (`push removes the entry`, `push dequeued it`, `push removes it from the queue again`, `A push dequeues it`). About 30 more sites elsewhere, including `sync-pr-behind.sh`'s runtime messages | Fix ship, merge-pr (echoes and prose), and the dequeue doc; add the new phrases to the mirror token list; widen the absence grep to every phrasing and add presence checks; the rest is #13547 (CTO Item 3b) |
| `ship/SKILL.md` edits are cheap | `ship/SKILL.md` is 273794 bytes against a 273955-byte ceiling (`plugins/soleur/test/skill-body-budget.json`, merge-base anchored): 161 bytes of headroom. `postmerge/SKILL.md` is 47507 of 48000 (493 bytes) | Every ship edit shrinks the text. The postmerge read moves into a script, which shrinks that file too |
| `tool_failure` fix is a regex change | Making the colon optional raises the firing rate (measured below). The issue asks to re-check `>= 2` | Colon optional, line-anchored, default threshold 3 (CTO Item 1). Existing rows whose property is the counting unit pin `--tool-failure-threshold 2` explicitly |
| Triage "flag an unsealed ledger" | The stop hook (`plugins/soleur/hooks/stop-hook.sh`, `maybe_trigger_retrospective`) runs triage on every Stop event with a run dir from `SOLEUR_RETROSPECTIVE_RUN_DIR` or the opt-in ON_STOP auto-pick; mid-run that ledger is legitimately unsealed. 14 of 16 local ledgers (all worktrees, 2026-12-04) are unsealed | New `--live-run` flag suppresses only `run_health_unsealed`; the stop hook always passes it (CTO Item 7). The skill path (one-shot seals first; a standalone retro passes its run dir) is unaffected |

## Research Insights

**Premise Validation.** #13494 is OPEN (`gh issue view 13494`: labels `type/bug`, `priority/p3-low`, `meta/machinery`). The parent already ran the collision probes for #13494 (clean) and confirmed no open PR overlaps these target files. Every target file exists on the branch except the two the reconciliation table maps. The eleven proposal bodies were read from the scratchpad copies; their queue status is `approved` (decided 2026-12-04). `dequeuePullRequest` verified by GraphQL introspection: `DequeuePullRequestInput { id: ID!  # "The ID of the pull request to be dequeued", clientMutationId }`, payload `{ clientMutationId, mergeQueueEntry }`. GitHub issue search treats comma-separated `label:` values as OR (verified live: `label:"ci/inngest-down","ci/inngest-dedicated-host"` over all states returned 113 issues = 88 + 25, the per-label totals).

**Property List.**

1. Two PRs that each add a different, non-adjacent suite and run `regenerate-shard-manifest.py --incremental --write` from the same base merge without a conflict in either table (absent a new `--allow-growth` ack, whose digest line is per-PR by design).
2. A full `--runs`/`--timings-dir` regen still stamps a fresh `# generated-at=`.
3. An operator who set the ci-is-the-gate token is told, by the gate's own SKIPPABLE line, that the repo-wide ratchet lane is still owed before ready.
4. The pre-push ratchet lane runs the two cheap repo-wide ratchets that went red at ready on #13467 and #13216 (corpus-weight budget, context-sanitize drift sentinel).
5. An agent with a queued PR knows a push is refused, and has a sanctioned recipe when the queued PR is projected to conflict with main.
6. Postmerge P3.5 surfaces an open issue carrying any `ci/inngest-*` label, and says so when it could not read them.
7. A postmerge selfgate failure that an open, matching incident predates is classified pre-existing before the PR is investigated, without hiding a regression the PR caused.
8. Triage reports a ledger that is unsealed, or stops after phase `1-2`, as a signal rather than reading it as clean, except from the per-turn stop hook.
9. `tool_failure` counts Claude Code's `Exit code N` (no colon) failures, at a calibrated threshold, with the before/after firing rate recorded.

**Cut List.**

- plugin-root-anchoring as a conditional lane member → property 4 → already covered by `ship/references/ready-run-wait.md` (pre-ready repo-wide guards list, not deferred by a rely-on-CI instruction).
- A new `triage-session.test.sh` file → properties 8, 9 → `proposal-queue.test.sh` is already the triage suite.
- A synthesized-corpus "firing rate" test row → property 9's "before and after" → a synthesized corpus only proves the fixture; the measured survey is the record, and fixture rows pin behaviour (CTO Item 1).
- Per-label `gh issue list` loop, its dedupe and per-label failure arm → property 6 → one `label:"a","b",...` OR search returns each issue once.
- A restamping mutant copy as T2's control → property 1 → literal, distinct stamps written into both branches prove the fixture can see a header conflict (a one-sided change merges clean).
- A second copy of the `dequeuePullRequest` command in the runbook → property 5 → the runbook links to the one in `merge-queue-dequeue.md`.
- Sweeping every "push dequeues" site → property 5 → out of the approved scope; tracked in #13547.
- Branch-scoping the stop hook's ON_STOP auto-pick → property 8 → not needed once `--live-run` suppresses the new signal there; tracked in #13548.

**Measured firing rate (#13494 "a row measures the firing rate before and after").** Count-only local survey, 2026-12-04: last 30 days of top-level Claude Code transcripts on the operator's machine, last 2 MiB of each (the script's default tail), per-`tool_result` counting as in `triage-session.sh`. No transcript content was printed or stored. Scripts: `/tmp/claude-1000/s/430598154799/scratchpad/survey/tf_survey.py` and `tf_survey_anchored.py` (scratch, not committed). With the line-anchored pattern below, 505 sessions had tool results (median 11 per session):

| Threshold | Old pattern (`^Exit code:` required) | New pattern (colon optional, line-anchored) | New, excluding exit code 1 |
|---|---|---|---|
| >= 2 | 14 (2.8%) | 40 (7.9%) | 25 |
| >= 3 | 7 (1.4%) | 18 (3.6%) | 10 |
| >= 5 | 3 | 6 | 3 |
| >= 8 | 0 | 0 | 0 |

The unanchored colon-optional pattern measured the same within one session (489 sessions: 40 at >= 2, 17 at >= 3). Ruled by CTO agent, 2026-12-04: colon optional, default threshold 3 (near the old calibrated rate), exit code 1 still counts (bun, vitest, pytest report real failures as 1). Dissent recorded: a hand-labelled sample of the sessions that fire at 2 but not at 3 could flip this. This table goes into the PR body.

**Relevant files (verified on the branch).**

- `scripts/regenerate-shard-manifest.py`: `write_durations_delta()` rewrites the `# generated-at=` header to now; `render()` always stamps `datetime.now()` (second resolution, `%Y-%m-%dT%H:%M:%SZ`); the `if args.incremental:` branch of `main()` always re-renders the manifest on `--write` and rewrites the durations table only when `dur_add or dur_drop or dur_out != dur_src or growth_ack`. `write_durations_delta()` also writes `# growth-acked=<digest>` on `--allow-growth`. Committed tables: `scripts/suite-shard-legs.tsv` + `scripts/suite-durations.tsv` (light), the `-heavy` pair (`--group heavy`), and `apps/web-platform/infra/` pair (`--group infra`); each manifest's own `# regen:` header line names its command.
- `plugins/soleur/test/regenerate-shard-manifest.test.sh`: fixtures Q/R/S/T/V/W/Y cover `--incremental`; anti-vacuity floor `MIN_CASES=169`.
- `plugins/soleur/skills/one-shot/references/operator-constraints.md` item 4 ("Only the token is machine-read").
- `plugins/soleur/skills/ship/scripts/battery-owed.sh`: the token arm's `skippable "operator declared CI the gate ... Record in the PR Test plan: local battery NOT executed per operator constraint; operator declared CI test the gate"`; `plugins/soleur/test/ship-battery-owed.test.sh` T19b pins substrings of it; ends `print_results 473`.
- `scripts/pre-push-ratchet-lane.sh`: `LANE_MEMBERS` between `__LANE_MEMBERS_BEGIN__`/`__LANE_MEMBERS_END__`; runs on every push via `lefthook.yml` `ratchet-lane` (priority 7). `scripts/pre-push-ratchet-lane.test.sh` Arm 16 parity: an `EXPECTED` heredoc (`name|tier|argv|source`) checked both ways plus a registration anchor (`suite:` → `run_suite "<label>" <argv>` in `scripts/test-all.sh`; `glob:` → `--print-suite-globs`); floor `MIN_ASSERTED=99`; its only trap is `rm -rf "$TESTROOT"`.
- New lane members: `scripts/test-all-corpus-weight-budget.test.sh` (`run_suite "scripts/test-all-corpus-weight-budget" bash scripts/test-all-corpus-weight-budget.test.sh`; ~1.6-2.7 s) and `.claude/hooks/lib/context-sanitize.test.sh` (glob `.claude/hooks/lib/*.test.sh`; ~0.3 s). The drift sentinel greps `tr -d ('\\0|'[:cntrl:])` under `.claude/hooks/` and `plugins/soleur/` (grep -r) and fails `undispositioned strip site: <f>`.
- `plugins/soleur/skills/ship/references/merge-queue-dequeue.md` and `knowledge-base/engineering/operations/runbooks/merge-queue-jump.md` §"Manual dequeue + re-enqueue" (names `dequeuePullRequest`, no command; says a removed PR with auto-merge armed re-queues ~2-3.5 min later). The only measured removal reasons in the repo are `failed_checks` and `manual`.
- `plugins/soleur/skills/postmerge/SKILL.md` §"Inngest liveness awareness (#6374)": `gh issue list --label ci/inngest-down -s open -L 100 ...`. Real `gh label list --search ci/inngest- --limit 200 --json name --jq '.[].name'` output (2026-12-04, one name per line, 16 names): the eight `ci/inngest-*` labels (`down`, `rls`, `dedicated-host`, `restart-exhausted`, `probe-unavailable`, `pool-probe`, `gate-witness`, `no-live-scheduler`) plus `ci/guard-broken`, `inngest-pin-drift`, `ci/main-broken`, `bot-fix/verified`, `domain/engineering`, `ci/auth-broken`, `bot-fix/reverted`, `ci/realtime-broken`. `gh issue list --json number` prints `[]` with rc 0 when nothing matches. The repo has ~1000 open issues.
- `plugins/soleur/skills/postmerge/references/deploy-status-debugging.md`: the `inngest_link_selfgate_failed` row.
- `plugins/soleur/skills/session-retrospective-compound/scripts/triage-session.sh`: `TOOL_FAILURE_THRESHOLD="${RETROSPECTIVE_TOOL_FAILURE_THRESHOLD:-2}"`; `tf_patterns` first entry `r"(?m)^Exit code:[ \t]*[1-9][0-9]*\b"`; `tool_results` is per-entry on Claude JSONL and `[tr_text]` (match count) on the whole-text fallback; the `if isinstance(rh, dict):` block; `--discover` clean fixture `sealed:true, phases:[]`.
- `plugins/soleur/hooks/stop-hook.sh` `maybe_trigger_retrospective`: builds `triage_args` and calls the triage script by its plugin-relative path.
- Signal documentation: `session-retrospective-compound/SKILL.md` "Two-tier trigger" bullet ("five calibrated signals") and Phase 1 step 1 ("Locate the newest sealed ..."); `plugins/soleur/agents/engineering/research/session-retrospective-analyst.md` §"Calibrated Warrant Thresholds" table; one-shot run dirs are `.soleur/runs/<branch>-<utc>` (`one-shot/references/run-health-schema.md`).

**Institutional learnings applied.**

- `2026-12-01-draft-ci-hid-three-ratchets-and-a-generated-header-cost-three-merge-conflicts.md`: the generated-at line caused every table conflict on #13216; the manual workaround was "put main's `# generated-at=` line back". Batch 1 automates it.
- `2026-11-15-byte-identical-row-is-not-a-clean-hunk-and-push-runs-carry-no-timings.md`: prove a clean merge with `git merge-tree`, never infer it from matching rows.
- `workflow-issues/generated-tsv-conflicts-resolve-semantically-20261116.md`: resolve table conflicts by class (take main's tables, regenerate), not hunk by hunk.
- `2026-10-18-ratchet-guards-must-pin-the-scan-population-and-their-own-registrations.md` and `2026-11-09-testall-run-suite-registration-window.md`: a new suite needs a durations `floor` row; check `bash scripts/test-all.sh --enumerate`.
- `2026-10-29-a-queued-prs-branch-cannot-be-pushed-to-wait-for-the-dequeue.md`; `workflow-patterns/2026-10-07-merge-queue-silent-ejection-re-enqueue.md` (one re-enqueue, never a loop).
- `2026-12-03-a-per-item-count-fix-must-keep-the-fallback-arms-unit.md`: a `tool_failure` regex change reaches both arms; run RED against the pre-fix SUT restored in the tree, never a relocated copy.
- `2026-07-20-a-red-test-got-more-dangerous-while-the-suite-pass-count-improved.md`: T19d goes vacuous under threshold 3 unless it pins its threshold.
- `2026-12-03-operator-ci-directive-must-be-written-as-token.md`, `2026-11-07-a-waived-gate-step-took-a-sibling-steps-skip-optimization-with-it.md`: the token waives the battery; name what assumed the battery ran.
- `2026-11-20-run-health-emit-must-seal-with-a-real-call.md`: an unsealed ledger is a real, recurring state.

**Conventions.** Shell suites accumulate then exit with a floor; fixtures are synthesized only (`cq-test-fixtures-synthesized-only`); a test that spawns `git` uses a constructed env (`plugins/soleur/AGENTS.md` §Test Fixture Conventions; shell prelude `test/test-helpers.sh`); SKILL.md `scripts/` files are linked as `[name](./scripts/name)`; lifecycle SKILL.md bodies are byte-ceilinged against the merge base (leave >= 50 bytes, per `ready-run-wait.md`); a new raw `tr -d '\0…'`/`'[:cntrl:]'` under `plugins/soleur/` needs a context-sanitize disposition row.

**External research.** None: strong local context; one GraphQL mutation and the search OR semantics verified live.

## Open Code-Review Overlap

None. `gh issue list --label code-review --state open` (101 issues) was searched for every path in Files to Edit and Files to Create; no body names any of them.

## Implementation Phases

Each batch is independent. Within a batch, write the failing test first (`cq-write-failing-tests-before`), watch it fail against the unchanged script restored in the tree, then make the change.

### Phase 1 — Incremental shard regen keeps `# generated-at=`

1.1 **Test first** (`plugins/soleur/test/regenerate-shard-manifest.test.sh`, a new fixture block after fixture R). Fixture base: build the incumbent manifest and durations pair with a FULL regen (the suite's `gen <timings> <registered> <manifest> --write` helper, Fixture A's shape), which writes `<manifest>.durations.tsv` through `render_durations` with a header. An incremental run cannot build this base: `write_durations_delta()` only rewrites header lines that already exist, and the incremental fixtures (Q/R) carry no durations header. Then set the manifest's line to `# generated-at=2001-01-01T00:00:00Z` and the durations table's to `# generated-at=2002-02-02T00:00:00Z` (distinct sentinels, so a mutant that copies one file's stamp into the other is caught), with at least 6 incumbent rows. Incremental runs pass `--durations <manifest>.durations.tsv`.

- **T1a:** precondition, each file carries its own sentinel line before the run. Register one new suite (`--registered-file`), run `--incremental --write`. Each file's `# generated-at=` line equals its own sentinel byte for byte, and the new label's row is present in both (the run did change something).
- **T1b:** a second incremental add on the same fixture (another new label) still leaves each line equal to its sentinel.
- **T1c:** a full regen (`--timings-dir <fixture timings> --write`, the existing full-regen fixture shape) over a sentinel-stamped manifest writes a `# generated-at=` that is not the sentinel and matches `^# generated-at=[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$`.
- **T1d (must-PASS, non-canonical):** an incumbent manifest with no `# generated-at=` line: `--incremental --write` exits 0 and the manifest has exactly one `# generated-at=` line, matching the T1c stamp regex (so `# generated-at=None` fails).
- **T1e (no delta):** `--incremental --write` on the T1b result with the same registered set: `cmp` shows both files byte-identical to their pre-run bytes.
- **T2:** a throwaway git repo (constructed env, discovery ceiling, pinned identity) whose base commit holds the fixture pair. Branch A registers a label that sorts after at least 2 unchanged rows below the header; branch B one that sorts near the bottom (non-adjacent rows in both tables). Each runs `--incremental --write` and commits. `git merge-tree --write-tree A B` exits 0 and prints no `CONFLICT`. Control: a one-sided stamp change merges cleanly (git takes the changed side), so the control must change BOTH sides. On a copy of branch A set the `# generated-at=` line in both tables to `# generated-at=2004-04-04T00:00:00Z`, on a copy of branch B to `# generated-at=2005-05-05T00:00:00Z`, and commit each; precondition, both control stamps differ from the base and from each other; `git merge-tree --write-tree A-control B-control` exits 1 and reports `CONFLICT` naming each table (the fixture can see a header divergence). An exit of 2 or more is a broken instrument and fails the row, never a pass. (Verified in a scratch repo during deepen: one side changed → no conflict; both sides changed → `CONFLICT`.)
- Raise `MIN_CASES` by the number of new `check` calls.

1.2 **Change** `scripts/regenerate-shard-manifest.py`:

- `write_durations_delta()`: keep any existing `# generated-at=` header line byte for byte (the header comprehension keeps `h` for that key). Keep the `# default-weight-ms=` refresh and the growth-ack stamp. Rewrite the docstring sentence: an incremental run measures nothing, so the last measured stamp is the honest one; only a full `--runs`/`--timings-dir` regen restamps.
- `render()`: add a keyword `generated_at=None`; `None` keeps today's `datetime.now()` stamp. Full-regen call sites do not pass it.
- Incremental branch of `main()`: `read_generated_at(manifest_path)` (new, single-purpose: the value of the first `# generated-at=` header line before the first data row, `None` if the file is absent or has none), read before the write, passed to `render(..., generated_at=...)`.
- Module docstring §INCREMENTAL REGEN: one sentence that incremental mode keeps both `# generated-at=` lines.
- Do not change `GENERATOR_VERSION` unless an existing test or lint requires it (`git grep -n GENERATOR_VERSION`).

1.3 Run `bash plugins/soleur/test/regenerate-shard-manifest.test.sh` and `bash plugins/soleur/test/scripts-shard-manifest.test.sh` (header keys exist).

### Phase 2 — ci-is-the-gate token and the ratchet lane

2.1 **Test first** (`plugins/soleur/test/ship-battery-owed.test.sh`, next to T19b):

- **T19b-lane:** on the token fixture `W19b2` with `--token-only`, `reason_args ... "repo-wide ratchet lane is still owed before ready"` and `reason_args ... "ready only on verdict=PASS"` (both halves of the instruction are pinned).
- **T19b-lane control:** the CI-evidence SKIPPABLE (the T19a control tree, no token, bare run) does not name the ratchet lane (`assert_lacks`).
- Move `print_results 473` to the new count.

2.2 **Change** `plugins/soleur/skills/ship/scripts/battery-owed.sh`: extend the token arm's existing single "Record in the PR Test plan:" clause, keeping every substring T19b pins: `...; operator declared CI test the gate. The repo-wide ratchet lane is still owed before ready: quote the RATCHET_LANE verdict= line from the push of the head you ready (run scripts/pre-push-ratchet-lane.sh by hand only if that push skipped hooks), and ready only on verdict=PASS`. Name the lane in the SKIPPABLE line of the exit-contract comment.

2.3 **Change** `plugins/soleur/skills/one-shot/references/operator-constraints.md` item 4: one sentence: the token never waives `scripts/pre-push-ratchet-lane.sh`; the token's SKIPPABLE line says what to record before `gh pr ready`.

2.4 **Test first** (`scripts/pre-push-ratchet-lane.test.sh`):

- Arm 16 `EXPECTED` gains two rows:
  - `test-all-corpus-weight-budget|fast|bash scripts/test-all-corpus-weight-budget.test.sh|suite:scripts/test-all-corpus-weight-budget`
  - `context-sanitize|fast|bash .claude/hooks/lib/context-sanitize.test.sh|glob:.claude/hooks/lib/`
- New arm, "new members go red on their defect" (the proposal's acceptance; kept at the operator's approved scope, see decision-challenges.md): a throwaway repo under `$TESTROOT` seeded from a SCOPED `git archive HEAD -- scripts plugins/soleur .claude apps/web-platform/infra apps/web-platform/scripts apps/cla-evidence` and committed with the constructed git env (no `git worktree add`, so nothing outlives `rm -rf "$TESTROOT"`). The commit is required: corpus-weight's infra enumerate resolves `HEAD` and exits 2 without it. Both members find their root from their own script path, so a run from the seeded repo checks the seeded tree (verified during deepen). For each new member, take its argv from the SHIPPED table by name (never restated) and run it from that repo's root:
  - control: on the seeded repo both exit 0. This row also proves the scoped seed is wide enough: if it fails, widen the pathspec list, never drop the row;
  - corpus-weight: an added, committed `plugins/soleur/test/zz-lane-probe-unweighted.test.sh` with no durations row → non-zero AND output names `zz-lane-probe-unweighted` (so an unrelated failure in the seed cannot pass the row);
  - context-sanitize: an added `plugins/soleur/scripts/zz-lane-probe-strip.sh` containing `tr -d '\0'` → non-zero, output names `undispositioned strip site: plugins/soleur/scripts/zz-lane-probe-strip.sh`. The probe must NOT end in `.test.sh`: the sentinel skips `*.test.sh` files;
  - each defect row first asserts its probe file exists (so a removed injection cannot pass as green).
  - Cost: a full `git archive HEAD` is ~520 MB / 24k files (~50 s extract + ~19 s stage measured during deepen); the scoped seed is ~81 MB (~1.4 s + ~3 s). Re-measure the suite and update its `scripts/suite-durations.tsv` weight row in the same commit.
- Raise `MIN_ASSERTED` by the new count.

2.5 **Change** `scripts/pre-push-ratchet-lane.sh`: add the two rows to `LANE_MEMBERS` (fast tier) and name both in the header's member-family sentence. plugin-root-anchoring is not added (CTO Item 2).

2.6 Run `bash scripts/pre-push-ratchet-lane.test.sh`, `bash plugins/soleur/test/ship-battery-owed.test.sh`, and read the two new `RATCHET_LANE member=` lines from the next push's lane output.

### Phase 3 — Merge-queue push wording and the projected-conflict recipe

3.1 `plugins/soleur/skills/ship/references/merge-queue-dequeue.md`:

- Advisory-job paragraph: replace "the push removes the entry with `reason=manual` and costs a full re-queue (#9477 ...)" with: a push to a queued PR is refused (GH006); an earlier push (#9477) removed it with `reason=manual`. Either way, do not push.
- The `not_queued` gloss: drop "or a push dequeued it and it re-enqueues itself once green"; keep "not queued yet (including a PR you just re-armed)".
- Step 2: "a push removes it from the queue again (`reason=manual`, a full re-queue)" → "a push is refused while it is queued (dequeue first, below)".
- Closing line: "Never `gh pr update-branch`, push, or `--admin` a PR that is IN the queue. A push is refused (GH006); an earlier one (#9477) removed it with `reason=manual`. Either way never push a queued PR: dequeue first (below). `--admin` skips ...".
- New section `## Queued and projected to conflict with main`:
  1. Read-only check: `git fetch origin main` then `git merge-tree --write-tree origin/main HEAD`; conflicts listed means the queued PR will fail.
  2. Default, dequeue it yourself: stop this session's Phase 7 Monitor (`TaskStop`) and any `monitor-pr-checks.sh` on the PR (the removal event reads as a real dequeue to every watcher; runbook §"Manual dequeue + re-enqueue"); `gh pr merge <N> --disable-auto` and confirm `gh pr view <N> --json autoMergeRequest --jq .autoMergeRequest` prints `null` (an armed PR re-queues itself 2-3.5 minutes after removal, before a fix can land); then

     ```bash
     N=<pr-number>; ID=$(gh pr view "$N" --json id --jq .id) && gh api graphql -f query='mutation($id:ID!){dequeuePullRequest(input:{id:$id}){clientMutationId}}' -f id="$ID"
     ```

     <!-- verified: 2026-12-04 source: GitHub GraphQL introspection of DequeuePullRequestInput (id: "The ID of the pull request to be dequeued") -->

     Only when a watcher on the PR cannot be stopped from this session (another session's Monitor): leave it queued and let its `merge_group` build fail (GitHub removes it with `removal=<reason>`), then follow "Recover" above.
  3. `git merge origin/main`. For each conflicted shard table (`scripts/suite-*.tsv`, `apps/web-platform/infra/suite-*.tsv`): `git checkout --theirs -- <path>` (main's copy), regenerate with the command in that manifest's own `# regen:` header line (`--group heavy` for the `-heavy` pair, `--group infra` for `apps/web-platform/infra/`), then `git add`. Other generated files per their generator's doc. Commit, push, run `soleur:review` on a hand-resolved merge, re-arm through step 3's arm check, re-run the Phase 7 poll.
  4. This counts as the one allowed re-enqueue (step 4): a second dequeue of the same PR is reported, not looped.

3.2 `knowledge-base/engineering/operations/runbooks/merge-queue-jump.md` §"Manual dequeue + re-enqueue": one sentence linking to `plugins/soleur/skills/ship/references/merge-queue-dequeue.md` §"Queued and projected to conflict with main" for the command and the disable-auto step (one copy of the command).

3.3 `plugins/soleur/skills/ship/SKILL.md` (net bytes must go down):

- Phase 7 fence, `[ship.phase7.queued]` echo: `(a push would dequeue it)` → `(a push is refused)`.
- Phase 7 fence, `[ship.phase7.queue_wait]` echo: `(a push restarts CI and dequeues a queued PR)` → `(a push restarts CI; a queued PR refuses it)`.
- "Auto-sync on BEHIND" prose: `in the merge queue, a push would dequeue it` → `in the merge queue, a push is refused`.

3.4 `plugins/soleur/skills/merge-pr/SKILL.md` §5.2: the same two echo edits, byte-identical to ship, and the prose sentence after the fence (`(a push restarts CI and dequeues a queued PR)` → `(a push restarts CI; a queued PR refuses it)`). `ship-phase-7-poll-fixtures.test.sh`'s mirror check compares fingerprint tokens (tag names such as `[ship.phase7.queued]`, the strip, the admin hatch), not the echo parentheticals, so editing ship alone would stay green: add `(a push is refused)` and `a queued PR refuses it` to that test's mirror token list (test first: it goes RED on merge-pr until 3.4 lands).

3.5 Run `bash plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh` and `python3 scripts/lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"`.

### Phase 4 — Postmerge P3.5 reads the whole `ci/inngest-*` family

4.1 **Test first**, new suite `plugins/soleur/test/postmerge-inngest-family.test.sh` (accumulate-then-exit, `pass`/`fail` counters, floor on rows run). A stub `gh` first on PATH logs its argv and serves fixtures; it does not apply `--jq` itself. `label list` → one name per line (the post-`--jq` shape). `issue list` runs WITHOUT `--jq` (the script pipes it to a separate `jq`), so the stub returns a JSON array (`[]` for none), rc 0. The stub is query-aware and strict: it parses the `label:"a","b",...` list out of `--search` and returns only the fixture issues carrying at least one of those labels; it accepts only the exact argument shapes 4.2 prescribes (`label list --search ci/inngest- --limit 200 --json name --jq '.[].name'`; `issue list -s open -L 100 --search <q> --json number,title,createdAt,labels`), and any other argv exits 64 and appends to a refusal log every row asserts is empty. Without query-awareness a hardcoded-label mutant still prints every fixture issue.

- **R1 (approved case):** the label fixture is the real 16-name capture above; the search returns one open issue #9001 labelled only `ci/inngest-dedicated-host`. Output names `#9001` and `ci/inngest-dedicated-host`; exit 0.
- **R1b (no hardcoded list):** the label fixture adds `ci/inngest-zz-fixture`; the search query in the call log includes it, and its issue prints.
- **R2 (second member):** #9002 (`ci/inngest-down`) and #9003 (`ci/inngest-no-live-scheduler`) both print.
- **R3 (once each):** #9004 carries both `ci/inngest-down` and `ci/inngest-rls`; exactly one output line names `#9004`, and the call log shows exactly one `issue list` call (catches a per-label loop).
- **R4 (exact prefix):** the search query names none of `ci/guard-broken`, `inngest-pin-drift`, `ci/main-broken`, nor a fixture label `ci/inngest` (no dash).
- **R5 (no incidents, must-PASS):** the search returns `[]`: no output, exit 0; the call log shows both calls ran and the label fixture served at least one family label.
- **R6 (label list fails):** stub `label list` exits 1 → one line `could not read ci/inngest-* incidents (label list failed)`, exit 0.
- **R6b (zero family labels):** label list exits 0 with no `ci/inngest-` name → `could not read ci/inngest-* incidents (no family labels found)`, exit 0.
- **R7 (search fails):** stub `issue list` exits 1 → `could not read ci/inngest-* incidents (issue search failed)`, exit 0.
- **R9 (hostile title):** a title holding `\n#9999 forged`, `\r`, ESC, U+2028 and U+2029 prints as exactly one line for #9001, no line starts with `#9999`, and the output contains none of the byte sequences `0a` inside the line, `0d`, `1b`, `e2 80 a8`, `e2 80 a9` (checked with `od -An -tx1`; `wc -l` and `grep` do not treat U+2028/U+2029 as line breaks, so a line count alone misses them).

4.2 **Create** `plugins/soleur/skills/postmerge/scripts/inngest-open-incidents.sh`:

- `set -uo pipefail`; no arguments (`--help` prints usage, unknown argument exits 2).
- Step 1: `gh label list --search ci/inngest- --limit 200 --json name --jq '.[].name'`; keep only names starting `ci/inngest-` (the search is fuzzy). Failure → `could not read ... (label list failed)`; none kept → `(no family labels found)`; both exit 0.
- Step 2: one `gh issue list -s open -L 100 --search 'label:"<l1>","<l2>",...' --json number,title,createdAt,labels` (comma means OR; each issue once; `-s open` still applies with `--search`, verified live), with no `--jq`, piped to a separate `jq`. Failure of either → `(issue search failed)`, exit 0.
- Output: one advisory line per issue in its final form, sanitized inside that `jq` program by codepoint, not regex, so it does not depend on the jq version's string-escape handling (CI runners' jq may predate the local 1.8.2): `def clean: explode | map(if . < 32 or . == 127 or . == 133 or . == 8232 or . == 8233 then 32 else . end) | implode;` applied to the title and each label name; `.number` printed via `tostring` only after `type == "number"`. No `tr -d`, so the context-sanitize sentinel has no new site. Line shape: `ADVISORY: open inngest incident #<n> [<family labels>] <title> (opened <createdAt>) — armed reminders and scheduled crons may not be firing; do not assume scheduled work ran.`
- Exit 0 always (advisory), except a usage error (2).

4.3 **Edit** `plugins/soleur/skills/postmerge/SKILL.md` §"Inngest liveness awareness": replace the two-line `gh issue list --label ci/inngest-down ...` block with `bash "${CLAUDE_PLUGIN_ROOT}/skills/postmerge/scripts/inngest-open-incidents.sh"`, link `[scripts/inngest-open-incidents.sh](./scripts/inngest-open-incidents.sh)`, say it covers every `ci/inngest-*` label (for example `ci/inngest-dedicated-host`), and that its lines (an advisory or a `could not read` line) are relayed verbatim into the Phase 7 report. The SKILL.md must end at least 50 bytes under its ceiling.

4.4 Register the new suite: it auto-registers through `SUITE_GLOBS` (`plugins/soleur/test/*.test.sh`). After Phase 1 lands, run `python3 scripts/regenerate-shard-manifest.py --incremental --write`, confirm with `bash scripts/test-all.sh --enumerate | grep postmerge-inngest-family`, then `bash scripts/test-all-corpus-weight-budget.test.sh`.

4.5 **Edit** `plugins/soleur/skills/postmerge/references/deploy-status-debugging.md`, `inngest_link_selfgate_failed` row, first step of the action cell: when the P3.5 read lists an open `ci/inngest-*` incident created before the merge whose label or title names the Inngest link or its host (for example `ci/inngest-dedicated-host`, `ci/inngest-gate-witness`), AND `gh pr diff <N> --name-only` touches nothing under `apps/web-platform/infra/` and no path containing `inngest`, classify the failure as pre-existing and comment on that incident with the run URL once (skip if a comment already names that run URL; in Cloud Mode only after the session acknowledgement); otherwise investigate the PR.

### Phase 5 — Triage: unsealed ledger, `--live-run`, and `Exit code N` (#13494)

5.1 **Test first** (`plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh`, new rows inserted before its `echo "passes=$passes fails=$fails"` line; synthesized fixtures only):

- **U1:** a ledger written by the real `plugins/soleur/scripts/run-health-emit.sh` (`--run-dir <tmp> --phase 0d`, then `--phase 1-2`, no `--seal`), so the `phase` key and the `sealed` shape track the real writer → `SIGNALS_MATCHED` has `run_health_unsealed`; `WARRANTS_DEEP_ANALYSIS: true`. The other U rows may be hand-written JSON in the same shape.
- **U2:** `sealed:true`, status `completed`, phases only `0d`,`1-2` → `run_health_unsealed`.
- **U3 (must not fire):** `sealed:true`, phases `0d`,`1-2`,`3`,`8`.
- **U4 (must not fire):** `sealed:true`, `phases:[]` (the `--discover` clean shape).
- **U5 (must not fire):** a test-fix-loop shaped ledger, `sealed:true`, phase `0`.
- **U6:** ledger without a `sealed` key → `run_health_unsealed`.
- **U7 (must not fire):** no ledger (transcript only).
- **L1:** U1's ledger with `--live-run` → rc 0 and a positive `WARRANTS_DEEP_ANALYSIS: false` line (before the fix triage rejects the unknown flag with rc 2 and prints nothing, which an "absence of true" check would wrongly pass).
- **L2:** U1's ledger plus `errors:[{...}]` with `--live-run` → `run_health_non_clean` still fires, `run_health_unsealed` does not.
- **S1 (stop hook):** the real `plugins/soleur/hooks/stop-hook.sh` with `SOLEUR_RETROSPECTIVE_RUN_DIR` = U1's run dir, `SOLEUR_RETROSPECTIVE_BLOCK_ON_STOP=1`, a clean transcript, run under `env -u SOLEUR_RETROSPECTIVE_ON_STOP -u SOLEUR_DISABLE_RETROSPECTIVE_STOP_HOOK` (reuse the Case 19/20 harness; the hook resolves its project root via `resolve-git-root.sh`, not `CLAUDE_PROJECT_DIR`) → no `WARRANTS_DEEP_ANALYSIS=true` on stderr and no block JSON on stdout. Control: the L2 ledger (errors) → the block JSON appears (the hook still reports real signals).
- **S1b (auto-pick path):** the same, but with `SOLEUR_RETROSPECTIVE_ON_STOP=1`, no `SOLEUR_RETROSPECTIVE_RUN_DIR`, and U1's ledger under the harness repo's `.soleur/runs/<dir>/` → no block JSON (catches a hook that adds `--live-run` only on the env-var path).
- **E1:** three Claude `tool_result` records whose content is `Exit code 2\n<stderr text>` (no colon) → `tool_failure` under the default. The stderr text matches no other `tf_patterns` entry (no `[FAIL]`, `permission`, `deny`), so the row is RED before the fix. E1, E2, E6, E7 and Case 5 run under `env -u RETROSPECTIVE_TOOL_FAILURE_THRESHOLD`.
- **E2:** two such records → no `tool_failure` under the default; with `--tool-failure-threshold 2` → fires.
- **E6 (fallback arm):** a plain-text transcript with three `Exit code 1` lines → `tool_failure` and `TRANSCRIPT_FORMAT: unrecognized`.
- **E7 (must not fire):** a plain-text transcript with three prose lines `Exit code 1 means the command failed` → no `tool_failure`.
- **Doc pin (extends Case 8):** anchored, never a bare token: the analyst agent's `` `tool_failure` `` table row contains `>= 3` and `RETROSPECTIVE_TOOL_FAILURE_THRESHOLD=3`; `SKILL.md` contains the phrase `tool_failure >= 3`; both contain `run_health_unsealed` and the word `six` in the signal-count sentence; neither contains `THRESHOLD=2` nor `tool_failure >= 2`.
- **Existing rows:** Case 5, T17, T19h and T19d pin a counting unit, not the threshold: pass `--tool-failure-threshold 2` to each; T19d gains a control that the same input fires at `--tool-failure-threshold 1`. Update Case 5's label to name the explicit threshold.
- Move the `[[ "$passes" -eq 76 ]]` pin to the new count.

5.2 **Change** `plugins/soleur/skills/session-retrospective-compound/scripts/triage-session.sh`:

- `TOOL_FAILURE_THRESHOLD="${RETROSPECTIVE_TOOL_FAILURE_THRESHOLD:-3}"`.
- `tf_patterns[0]`: `r"(?m)^Exit code(?::[ \t]*|[ \t]+)[1-9][0-9]*[ \t]*$"`, with a comment: Claude Code's Bash result starts `Exit code N` on its own line, no colon (#13494); the line anchor keeps prose such as "Exit code 1 means ..." out of the whole-text fallback.
- New flag `--live-run` (parsed like `--discover`; passed into the python block): suppresses only `run_health_unsealed`. Usage line and header comment updated.
- Module constant `PLAN_ONLY_PHASES = {"0d", "1-2"}` with a comment naming `one-shot` (`run-health-schema.md`) as the writer of those ids.
- Inside `if isinstance(rh, dict):`: `phase_ids` from `p.get("phase")` on dict rows of a list `phases`; unless `--live-run`, fire `run_health_unsealed` when `rh.get("sealed") is not True`, or when `phase_ids` is non-empty and a subset of `PLAN_ONLY_PHASES`. Detail: `sealed=<value>, phases=<sorted ids or none>`.
- `--discover` stays green.

5.3 **Edit** `plugins/soleur/hooks/stop-hook.sh` `maybe_trigger_retrospective`: always append `--live-run` to `triage_args`, with a one-line comment (the hook runs on every turn end and cannot tell an in-flight ledger from an abandoned one).

5.4 **Edit** `plugins/soleur/skills/session-retrospective-compound/SKILL.md`:

- "Two-tier trigger" bullet: six signals, adding `run_health_unsealed`; `tool_failure >= 3`.
- Phase 1 step 1, in order: a `--run-dir` from the caller wins; else the last `run_health_dir:` line in `knowledge-base/project/specs/<branch>/session-state.md`, if it resolves to a directory under `.soleur/runs/` that is not a symlink; else the newest `.soleur/runs/<branch>-<YYYYMMDDTHHMMSSZ>/run_health.json` whose suffix after `<branch>-` is exactly that stamp shape (so `feat-x` never picks `feat-x-2-<stamp>`); else no `--run-dir`. Never another branch's ledger. Do not skip a ledger because it is unsealed: triage reports it as `run_health_unsealed`. Do not pass `--live-run` here.

5.5 **Edit** `plugins/soleur/agents/engineering/research/session-retrospective-analyst.md` §"Calibrated Warrant Thresholds": "five" → "six"; `tool_failure` row `>= 3`, names `Exit code N` with or without a colon on its own line, `RETROSPECTIVE_TOOL_FAILURE_THRESHOLD=3`; new `run_health_unsealed` row (`sealed` not true, or phases only `0d`/`1-2`; suppressed by `--live-run` from the stop hook; rationale: the ledger under-reports, so a clean-looking ledger is not evidence of a clean session). Keep every string Case 8 greps.

5.6 Run `bash plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh` and `bash plugins/soleur/skills/session-retrospective-compound/scripts/triage-session.sh --discover` (expect `ok`).

### Phase 6 — Ship notes

6.1 PR body: `Closes #13494`; the eleven proposal ids; the firing-rate table; `Ref #13547`, `Ref #13548`. Changelog section; `semver:patch`.

6.2 Before ready, per batch 2's own rule: quote the `RATCHET_LANE verdict=` line from the push of the head being readied in the Test plan, and run the `ready-run-wait.md` repo-wide guards list.

## Files to Edit

- `scripts/regenerate-shard-manifest.py`
- `plugins/soleur/test/regenerate-shard-manifest.test.sh`
- `plugins/soleur/skills/one-shot/references/operator-constraints.md`
- `plugins/soleur/skills/ship/scripts/battery-owed.sh`
- `plugins/soleur/test/ship-battery-owed.test.sh`
- `scripts/pre-push-ratchet-lane.sh`
- `scripts/pre-push-ratchet-lane.test.sh`
- `plugins/soleur/skills/ship/references/merge-queue-dequeue.md`
- `plugins/soleur/skills/ship/SKILL.md` (three strings, net shrink)
- `plugins/soleur/skills/merge-pr/SKILL.md` (two mirror echoes and one prose string)
- `plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh` (add the two new phrases to the mirror token list)
- `knowledge-base/engineering/operations/runbooks/merge-queue-jump.md` (one link sentence)
- `plugins/soleur/skills/postmerge/SKILL.md`
- `plugins/soleur/skills/postmerge/references/deploy-status-debugging.md`
- `plugins/soleur/skills/session-retrospective-compound/scripts/triage-session.sh`
- `plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh`
- `plugins/soleur/skills/session-retrospective-compound/SKILL.md`
- `plugins/soleur/agents/engineering/research/session-retrospective-analyst.md`
- `plugins/soleur/hooks/stop-hook.sh` (append `--live-run`)
- `scripts/suite-shard-legs.tsv`, `scripts/suite-durations.tsv` (generated: one row each for the new postmerge suite, via `--incremental --write`)

## Files to Create

- `plugins/soleur/skills/postmerge/scripts/inngest-open-incidents.sh`
- `plugins/soleur/test/postmerge-inngest-family.test.sh`

## User-Brand Impact

**If this lands broken, the user experiences:** a Soleur operator's pipeline misbehaves on its own machinery: a shard table merge conflict comes back, a postmerge report stays silent about an open Inngest incident, the stop hook nags on every turn end, or the retrospective skips a session that needed analysis. No product surface or customer data is involved.

**If this leaks, the user's workflow is exposed via:** nothing new. The postmerge script reads issue titles the `gh` CLI already reads and prints them after stripping control and line-separator characters. The firing-rate survey printed counts only and is not committed.

**Brand-survival threshold:** none

- threshold: none, reason: every edited file is internal workflow tooling (plugin skills, a plugin hook, repo scripts, tests, one runbook) with no user data, auth, payment or infrastructure surface, and none matches the preflight sensitive-path regex.

## Observability

```yaml
liveness_signal:
  what: "triage-session.sh --discover prints ok; the postmerge script prints one ADVISORY line per open ci/inngest-* incident or one could-not-read line; the pre-push lane prints one RATCHET_LANE member= line per member"
  cadence: "every retrospective run, every postmerge run, every git push"
  alert_target: "the operator's session transcript and the PR Test plan (local CLI tooling, observability layer 7)"
  configured_in: "plugins/soleur/skills/session-retrospective-compound/scripts/triage-session.sh, plugins/soleur/skills/postmerge/scripts/inngest-open-incidents.sh, scripts/pre-push-ratchet-lane.sh"
error_reporting:
  destination: "stdout/stderr of the invoking session; the postmerge lines go into the Phase 7 report"
  fail_loud: "the postmerge script prints 'could not read ci/inngest-* incidents (<cause>)' instead of falling silent; the lane prints verdict=RED with the member name"
failure_modes:
  - mode: "gh label list or issue search fails, or finds no family label, in postmerge P3.5"
    detection: "the could-not-read line (suite rows R6, R6b, R7)"
    alert_route: "relayed as an advisory in the postmerge report"
  - mode: "an incremental regen restamps generated-at again"
    detection: "regenerate-shard-manifest.test.sh T1a/T1b go red in CI"
    alert_route: "the required test check on the PR"
  - mode: "triage reads an unsealed ledger as clean, or the stop hook fires on an in-flight one"
    detection: "proposal-queue.test.sh U1/U2/S1 go red in CI"
    alert_route: "the required test check on the PR"
logs:
  where: "the session transcript; lane logs for non-PASS members are retained under the repo's git common dir (ratchet-lane/)"
  retention: "session lifetime; retained lane logs until the operator deletes them"
discoverability_test:
  command: "bash plugins/soleur/skills/session-retrospective-compound/scripts/triage-session.sh --discover"
  expected_output: "ok"
```

## Guard Contract

### Guard 1 — incremental regen keeps the generated-at line

**Property.** An `--incremental --write` never changes the `# generated-at=` line of the manifest or the durations table it writes, so two incremental adds of non-adjacent suites from one base merge clean (absent a new `--allow-growth` ack), while a full regen still restamps.

**Assembly.** The two header writers in `scripts/regenerate-shard-manifest.py`: `render()` (shared by the full and incremental paths, so the stamp is a parameter only the incremental branch passes) and `write_durations_delta()` (incremental-only). The chokepoint is the `if args.incremental:` branch of `main()`; the light, heavy and infra groups differ only in the file paths that branch resolves, so they share both writers.

**Mutation matrix.**

| Mutation | Expected | Notes |
|---|---|---|
| `write_durations_delta()` restamps `# generated-at=` again | RED: T1a durations row | the original defect |
| The incremental branch stops passing `generated_at` to `render()` | RED: T1a manifest row | second writer, second member |
| The full path also keeps the incumbent stamp | RED: T1c | the property's other half |
| The kept stamp is read from the wrong key (e.g. `# generated-from-run=`) | RED: T1a | identifier set |
| Restamp only on a run with no delta | RED: T1e | the no-delta window |
| A second incremental run restamps (stamp kept only on the first) | RED: T1b | a check that stops at the first run |
| One file's stamp is written into the other | RED: T1a (distinct per-file sentinels) | cross-file copy |

**Harness rows.** Suite edits that must go RED: T1a's precondition asserts the sentinel line exists before the run, so a fixture without it fails rather than comparing two absent lines; T2's control (distinct literal stamps on both branches) must exit 1 with `CONFLICT`, and an exit of 2 or more fails the row, so a merge fixture blind to header changes, or a broken merge-tree call, fails. Must-PASS non-canonical input: T1d, an incumbent without a `# generated-at=` line, gets exactly one well-formed stamp and exits 0.

**Anchor.** No stored value is compared: every row compares the fixture's own pre-run bytes with its post-run bytes.

### Guard 2 — pre-push ratchet lane members

**Property.** Every push runs the corpus-weight budget and the context-sanitize drift sentinel on the merged branch+main tree, each with the argv its registration runs, and each goes red on its own defect class.

**Assembly.** `LANE_MEMBERS` between the `__LANE_MEMBERS_BEGIN__`/`__LANE_MEMBERS_END__` markers is the only dispatch source (`--print-members` and the dispatch loop both read it); `scripts/pre-push-ratchet-lane.test.sh` Arm 16 `EXPECTED` is its two-way parity table; the registration anchors are the `run_suite "scripts/test-all-corpus-weight-budget" ...` line in `scripts/test-all.sh` and the `.claude/hooks/lib/*.test.sh` SUITE_GLOB.

**Mutation matrix.**

| Mutation | Expected | Notes |
|---|---|---|
| Delete the corpus-weight row from `LANE_MEMBERS` | RED: parity "expected member missing" | |
| Delete only the context-sanitize row (corpus-weight kept) | RED: parity | second member after a compliant first |
| Change a member argv (e.g. `sh` for `bash`, or another path) | RED: parity mismatch and registration anchor | |
| The lane test's table extraction returns nothing (markers renamed) | RED: "member table extracted non-empty" floor and `MIN_ASSERTED` | the guard's own dispatch |
| Unweighted registration in the seeded repo | RED: corpus-weight member exits non-zero | defect class 1 |
| Undispositioned `tr -d '\0'` site in the seeded repo | RED: context-sanitize exits non-zero naming the site | defect class 2 |

**Harness rows.** Suite edit that must go RED: each defect row asserts its probe file exists before reading the verdict, so a removed injection fails instead of passing on the clean tree. Must-PASS non-canonical input: the seeded-repo control passes both members.

**Anchor.** The argv is anchored outside the lane file: `scripts/test-all.sh` (run_suite line) and `--print-suite-globs`. A diff editing both the lane row and the registration still passes parity, which is accepted: the registration is what CI runs, so the two move together by design.

### Guard 3 — postmerge `ci/inngest-*` family read

**Property.** P3.5 prints every open issue carrying any label that starts with `ci/inngest-`, once each, as one sanitized line, and prints a could-not-read line instead of nothing when a read fails or finds no family label.

**Assembly.** `plugins/soleur/skills/postmerge/scripts/inngest-open-incidents.sh`: the label listing, the exact-prefix filter, the single OR search, the in-jq sanitizer; and its one invocation in `postmerge/SKILL.md` §"Inngest liveness awareness".

**Mutation matrix.**

| Mutation | Expected | Notes |
|---|---|---|
| Hardcode `ci/inngest-down` (the old read) | RED: R1 | the original defect |
| Hardcode today's eight labels instead of listing | RED: R1b | no-list shortcut |
| Drop the exact `startswith` filter | RED: R4 | identifier set |
| Search only the first family label | RED: R2 (query-aware stub) | second member |
| Loop one search per label | RED: R3 | duplicate line, extra call |
| Drop `-s open` or a limit flag | RED: strict-argv refusal log | |
| Swallow a label-listing failure | RED: R6 | silent fail-open |
| Treat zero family labels as "no incidents" | RED: R6b | the empty read |
| Swallow a search failure | RED: R7 | |
| Drop the sanitizer | RED: R9 | forged line |
| Script exits 0 before calling gh | RED: R5 call-log assertion | the guard's own dispatch |

**Harness rows.** Suite edits that must go RED: if the stub `gh` is not first on PATH, R5's call-log assertion fails rather than letting an empty output pass; a stub that ignored the query would let R1/R2 pass under a hardcoded-label mutant, so the stub filters fixture issues by the `label:` list it receives, and its refusal log must be empty on every row. Must-PASS non-canonical input: R5, no open incidents, prints nothing and exits 0.

**Anchor.** No stored value: the stub fixtures are the suite's own inputs, with R1's label list copied from a live capture.

### Guard 4 — triage signals

**Property.** Triage fires `run_health_unsealed` exactly when a ledger is present, `--live-run` is absent, and the ledger is unsealed or holds only phases `0d`/`1-2`; the stop hook always passes `--live-run`; and `tool_failure` counts a failing tool result whose line is `Exit code N` with or without a colon, at a default threshold of 3 that the env var and flag still override.

**Assembly.** `triage-session.sh`: the bash default `TOOL_FAILURE_THRESHOLD`, the `--tool-failure-threshold` flag and env var, the `--live-run` flag; the first `tf_patterns` entry, which both counting arms apply; `PLAN_ONLY_PHASES` and the `if isinstance(rh, dict):` block. Consumers: `plugins/soleur/hooks/stop-hook.sh` (every Stop, with `--live-run`), retro `SKILL.md` Phase 1 (without it), the analyst agent's table and SKILL.md (restate the contract; pinned by the doc-pin row).

**Mutation matrix.**

| Mutation | Expected | Notes |
|---|---|---|
| Restore the required colon | RED: E1, E6 | #13494 |
| Drop the line-end anchor | RED: E7 | prose in the fallback arm |
| Default threshold back to 2 | RED: E2 | the calibration |
| Drop the `sealed` test | RED: U1, U6 | |
| Drop the phase-subset test | RED: U2 | second arm after a compliant first |
| Fire the subset test on an empty phase list | RED: U4 and `--discover` | |
| Fire on any ledger with `0d` (not only a subset) | RED: U3 | |
| `--live-run` ignored | RED: L1 | |
| `--live-run` also suppresses `run_health_non_clean` | RED: L2 | over-broad flag |
| Stop hook stops passing `--live-run` | RED: S1 | consumer |
| Stop hook passes `--live-run` only on the env-var path | RED: S1b | second run-dir source |
| Analyst table left at `>= 2` | RED: doc pin | restated contract |

**Harness rows.** Suite edit that must go RED: T19d would pass vacuously under threshold 3, so it pins `--tool-failure-threshold 2` and gains a control that the same input fires at threshold 1; S1's control (the errors ledger) must produce the block JSON, so a stop hook that never blocks cannot pass S1. Must-PASS non-canonical inputs: U5 (a test-fix-loop ledger, phase `0`) and T17's colon form.

**Anchor.** The threshold default is a literal in `triage-session.sh`; the doc-pin row greps the two restatements against it.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** Internal workflow tooling only. The CTO agent ruled seven technical forks (threshold, lane membership, push wording and sweep scope, test location, postmerge seam and failure behaviour, the unsealed predicate, the stop-hook `--live-run` flag and branch-scoped ledger lookup) and reviewed the plan for operator experience; rulings are in `decision-challenges.md`. No architecture decision: no ADR or C4 change (the edits refine existing gates; they add no substrate, trust boundary or ownership move, and no ADR's Decision is reversed).

No product, legal, marketing, finance, sales, operations or support implications: the change ships no user-facing surface.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "scripts/regenerate-shard-manifest.py --incremental must keep the existing `# generated-at=` header line so that two incremental adds merge clean" [brief] | Phase 1.2 | mapped |
| 2 | "Test: plugins/soleur/test/regenerate-shard-manifest.test.sh" [brief] | Phase 1.1 (T1a-e, T2) | mapped |
| 3 | "wf-ci-token-keeps-ratchet-lane (plugins/soleur/skills/one-shot/references/operator-constraints.md)" [brief] | Phase 2.3, 2.2 | mapped |
| 4 | "t-ratchet-lane-members (scripts/pre-push-ratchet-lane.sh: add corpus-weight and context-sanitize, plus plugin-root-anchoring if the proposal's condition holds)" [brief] | Phase 2.4, 2.5; plugin-root-anchoring not added | mapped (condition does not hold, CTO Item 2) |
| 5 | "t-battery-owed-token-names-lane (plugins/soleur/test/ship-battery-owed.test.sh: under the token, the SKIPPABLE message names the ratchet lane as owed)" [brief] | Phase 2.1 | mapped |
| 6 | "GitHub refuses a push to a queued PR; it does not dequeue it." [brief] | Phase 3.1, 3.3, 3.4 | mapped |
| 7 | "Add the sanctioned recipe for a queued PR projected to conflict with main." [brief] | Phase 3.1 new section, 3.2 | mapped |
| 8 | "Postmerge P3.5 reads the whole ci/inngest-* label family (e.g. ci/inngest-dedicated-host), not only ci/inngest-down. Add a test." [brief] | Phase 4.1-4.5 | mapped |
| 9 | "sk-retro-refuses-unsealed-ledger + t-triage-unsealed-ledger (flag an unsealed or partial run-health ledger)" [brief] | Phase 5.1-5.5 (U1-U7, L1-L2, S1) | mapped |
| 10 | "#13494 (tool_failure misses 'Exit code N' without a colon" [brief] | Phase 5.1-5.2 (E1, E2, E6, E7) | mapped |
| 11 | "A row measures the firing rate before and after the change on a synthesized corpus." [issue #13494] | Research Insights firing-rate table + PR body | mapped (measured on the real local corpus, counts only; fixture rows pin behaviour, CTO Item 1) |
| 12 | "The `>= 2` threshold is re-checked." [issue #13494] | Phase 5.2 default 3 | mapped |
| 13 | "PR body: Closes #13494, and list the 11 proposal ids." [brief] | Phase 6.1 | mapped |
| 14 | "leave out the larger pending proposals ... and the Phase 7 startup_failure sync-path issue" [brief] | Overview, out-of-scope list | mapped |
| 15 | "Do not touch the main checkout's uncommitted .mcp.json." [brief] | no item touches it | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Phase 1 | "must keep the existing `# generated-at=` header line" | asked |
| Phase 2 | "The ci-is-the-gate token stands down the test battery but never the repo-wide ratchet lane" | asked |
| Phase 2.4 defect arm | (proposal `t-ratchet-lane-members`) "goes red on an unweighted registration or an undispositioned strip site" | asked |
| Phase 3.1-3.4 | "GitHub refuses a push to a queued PR; it does not dequeue it." | asked |
| Phase 3.2 runbook link | — | inferred — justification: the new recipe relies on the runbook's manual-dequeue section; a link keeps one copy of the command |
| Phase 3.4 merge-pr mirror | — | inferred — justification: the ship Phase 7 fence is mirrored in merge-pr §5.2 and the two must say the same thing; the mirror test checks tokens, so 3.4 also adds the new phrases to its token list |
| Phase 4 script + suite | "Add a test." | asked (the script is the seam the test needs, CTO Item 5) |
| Phase 4.5 selfgate row | "reads the whole ci/inngest-* label family" | asked (the proposal's target names the selfgate row) |
| Phase 5 unsealed signal | "flag an unsealed or partial run-health ledger" | asked |
| Phase 5 `--live-run` + stop-hook edit | — | inferred — justification: without it the new signal fires on every turn end through the stop hook (14 of 16 local ledgers unsealed), CTO Item 7 |
| Phase 5 threshold 3 | "The `>= 2` threshold is re-checked." | asked |
| Phase 5.5 analyst table | — | inferred — justification: the agent table restates the signal contract the script changes |
| #13547, #13548 tracking issues | — | inferred — justification: deferred follow-ups need trackers (`wg-when-deferring-a-capability-create-a`) |

### Split Assessment

- Subsystems touched: 6 — `scripts/`, `plugins/soleur/skills/`, `plugins/soleur/test/`, `plugins/soleur/agents/`, `plugins/soleur/hooks/`, `knowledge-base/engineering/operations/runbooks/`
- Planned files: 23 (21 to edit including the two generated tables, 2 to create) | Estimated changed lines: ~700
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the subsystem threshold trips, but the operator explicitly asked for one PR covering all eleven proposals and #13494 (scope is operator-owned); the five batches are independent, so review can take them one at a time.

## Acceptance Criteria

- [ ] AC1: `bash plugins/soleur/test/regenerate-shard-manifest.test.sh` passes, including T1a-T1e and T2; with the pre-fix `scripts/regenerate-shard-manifest.py` restored in the tree (`git show HEAD:scripts/regenerate-shard-manifest.py > scripts/regenerate-shard-manifest.py`, run, `git restore --source=HEAD scripts/regenerate-shard-manifest.py`), T1a and T1b fail.
- [ ] AC2: T2's main merge exits 0 with no `CONFLICT`, and its two-sided literal-stamp control exits 1 with `CONFLICT` for both tables.
- [ ] AC3: `bash plugins/soleur/test/ship-battery-owed.test.sh` passes; under the token, `--token-only` prints `repo-wide ratchet lane is still owed before ready`; the CI-evidence SKIPPABLE does not.
- [ ] AC4: `operator-constraints.md` item 4 says the token never waives `scripts/pre-push-ratchet-lane.sh`.
- [ ] AC5: `bash scripts/pre-push-ratchet-lane.sh --print-members` lists `test-all-corpus-weight-budget` and `context-sanitize` as `fast`, and not plugin-root-anchoring; `bash scripts/pre-push-ratchet-lane.test.sh` passes, including the two defect rows and the control.
- [ ] AC6: `grep -n -i 'push dequeues\|would dequeue\|dequeues a queued\|push dequeued\|push removes' plugins/soleur/skills/ship/SKILL.md plugins/soleur/skills/ship/references/merge-queue-dequeue.md plugins/soleur/skills/merge-pr/SKILL.md` prints nothing; and each of these prints at least one line: `grep -c 'a push is refused' plugins/soleur/skills/ship/SKILL.md plugins/soleur/skills/merge-pr/SKILL.md`, `grep -c 'a queued PR refuses it' plugins/soleur/skills/ship/SKILL.md plugins/soleur/skills/merge-pr/SKILL.md`, `grep -n '^## Queued and projected to conflict with main' plugins/soleur/skills/ship/references/merge-queue-dequeue.md`, `grep -n 'dequeuePullRequest(input' plugins/soleur/skills/ship/references/merge-queue-dequeue.md`, `grep -n -- '--disable-auto' plugins/soleur/skills/ship/references/merge-queue-dequeue.md`.
- [ ] AC7: `python3 scripts/lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"` passes with at least 50 bytes left under the ceiling for `ship` and `postmerge`; `ship/SKILL.md` is smaller than on the merge base.
- [ ] AC8: `bash plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh` passes with `(a push is refused)` and `a queued PR refuses it` in its mirror token list; with only ship edited (merge-pr restored), it fails.
- [ ] AC9: `bash plugins/soleur/test/postmerge-inngest-family.test.sh` passes R1-R9 (including R3) with an empty stub refusal log; with the script edited in the tree to read only `ci/inngest-down` (then `git restore`), R1 and R1b fail.
- [ ] AC10: `postmerge/SKILL.md` calls `inngest-open-incidents.sh` through a `[scripts/inngest-open-incidents.sh](./scripts/inngest-open-incidents.sh)` link and no longer contains `gh issue list --label ci/inngest-down`.
- [ ] AC11: `deploy-status-debugging.md`'s `inngest_link_selfgate_failed` row starts its action with the pre-existing-incident check, scoped to a matching incident and a diff that touches no infra or inngest path.
- [ ] AC12: The new suite has one row in `scripts/suite-shard-legs.tsv` and `scripts/suite-durations.tsv`; `git diff "$(git merge-base origin/main HEAD)" -- scripts/suite-shard-legs.tsv scripts/suite-durations.tsv | grep -c '^[-+]# generated-at='` prints 0; `bash scripts/test-all-corpus-weight-budget.test.sh` and `bash .claude/hooks/lib/context-sanitize.test.sh` pass.
- [ ] AC13: `bash plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh` passes with the pin moved; U1-U7, L1-L2, S1, E1, E2, E6, E7 and the doc pin are present; with the pre-fix `triage-session.sh` restored in the tree, U1, U2, U6, E1 and E2 fail.
- [ ] AC14: `bash plugins/soleur/skills/session-retrospective-compound/scripts/triage-session.sh --discover` prints `ok`.
- [ ] AC15: `grep -n -- '--live-run' plugins/soleur/hooks/stop-hook.sh` prints the `triage_args` line.
- [ ] AC16: `session-retrospective-compound/SKILL.md` and the analyst agent name six signals, `run_health_unsealed`, and `tool_failure >= 3`; Phase 1 step 1 no longer says "newest sealed" and names the `run_health_dir:` line and the strict `<branch>-<stamp>` match.
- [ ] AC17: `bun test plugins/soleur/test/components.test.ts` passes (frontmatter, reference and script links).
- [ ] AC18: The PR body carries `Closes #13494`, the eleven proposal ids, the firing-rate table, `Ref #13547` and `Ref #13548`.

## Test Scenarios

| Scenario | Command | Expected |
|---|---|---|
| Header stays put | `bash plugins/soleur/test/regenerate-shard-manifest.test.sh` | all checks pass, T2 merge clean, control conflicts |
| Token names the lane | `bash plugins/soleur/test/ship-battery-owed.test.sh` | 0 failed |
| Lane members | `bash scripts/pre-push-ratchet-lane.sh --print-members` | both new names, tier `fast` |
| Lane parity and defects | `bash scripts/pre-push-ratchet-lane.test.sh` | 0 failed, `ASSERTED >= MIN_ASSERTED` |
| Dequeue wording | AC6 greps | absence empty, presence non-empty |
| Phase 7 mirror | `bash plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh` | pass |
| Inngest family | `bash plugins/soleur/test/postmerge-inngest-family.test.sh` | R1-R9 pass |
| Triage and stop hook | `bash plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh` | pin matches, 0 fails |
| Budgets | `python3 scripts/lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"` | pass |

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. This one declares `none` with a reason.
- `ship/SKILL.md` has 161 bytes of headroom. Every ship edit must shrink it; measure with the lint against the merge base after each edit.
- The threshold change makes T19d pass for the wrong reason unless it pins `--tool-failure-threshold 2`; the same goes for Case 5, T17 and T19h.
- Run each RED step against the pre-fix script restored in the tree, never a relocated copy: several suites resolve fixtures relative to their own directory.
- The `# generated-at=` stamp has one-second resolution: never build a test whose verdict depends on two runs producing different stamps.
- Phase 4.4 runs `--incremental --write` on the real tables: run it after Phase 1's change and check AC12.
- Any `git` the tests spawn uses the constructed-env pattern the suite already uses, or the tripwire aborts with rc 97. The lane arm uses a `git archive` seed, not `git worktree add`, so nothing survives the suite's `rm -rf "$TESTROOT"` trap.
- `gh label list --search` is fuzzy (it returns `ci/guard-broken`, `inngest-pin-drift`, ...); the exact prefix filter is in the script.
- Issue titles are untrusted: sanitize inside jq, not with `tr -d` (a raw `tr -d '\0…'`/`'[:cntrl:]'` under `plugins/soleur/` reds the context-sanitize sentinel this PR adds to the lane).
- The stop hook runs on every turn end: anything it passes to triage must not turn an in-flight run into a signal (`--live-run`).
- A one-sided change to a header line merges clean; a merge-conflict control must change both sides, to distinct values.
- A stub `gh` that ignores its query proves nothing about which labels were asked for: filter fixture issues by the `--search` label list and refuse any argv the script should not send.
- `wc -l` and `grep` do not treat U+2028/U+2029 as line breaks: assert their bytes (`e2 80 a8`, `e2 80 a9`) are absent.
- A RED check written as "absence of `true`" passes when the script rejects an unknown flag and prints nothing: assert a positive `false` line and rc 0.
