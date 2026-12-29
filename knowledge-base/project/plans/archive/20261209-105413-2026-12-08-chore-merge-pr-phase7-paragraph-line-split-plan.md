---
title: "chore(merge-pr): split the Phase 7 paragraph one sentence per line (#13602), and apply 12 approved retro proposals incl. the rename-guard sync-merge fix (#8348)"
date: 2026-12-08
slug: chore-merge-pr-phase7-paragraph-line-split
branch: feat-one-shot-13602-merge-pr-phase7-line-split
issue: 13602
closes: [13602, 8348, 13673]
type: chore
priority: p2
domain: engineering
brand_survival_threshold: aggregate pattern
requires_cpo_signoff: false
pr: 13709
---

# chore(merge-pr): split the Phase 7 paragraph one sentence per line, plus 12 approved retro proposals

## Enhancement Summary

**Deepened on:** 2026-12-08. **Passes:** code-simplicity-reviewer, architecture-strategist, a sharp-edges catalogue pass, the CTO agent (F2', R1-R4, C1, C2), and the deepen-plan gates 4.6-4.13 (all pass; lint-guard-contract rc 0; technical-ruling-gate PASS, 32 rows).

### Key Improvements
1. Session-hold arm (Phase 3.6): looked up by the PR's `headRefName` and placed before the main/master skip (a repo-root session previously bypassed it); normalized equality instead of containment (a prefix of the approved command previously passed); kill-switch-proof writer, key-collision refusal, `clear_hold` only after MERGED, transcript read capped at 4 MiB.
2. rename-guard (Phase 4.1): the replay commit is unreachable in CI, so TS-15 SKIPs uncounted and a synthetic TS-16 carries the regression, shown red on the old guard and green with remerge (CTO F2').
3. Commands that could never fail fixed: the eval gate now runs on a scratch copy (it refuses a candidate equal to the live file), the body-budget lint gets its required `--base`, AC4 uses `git grep` instead of a directory grep, AC1/AC6/AC20 use three-dot diffs and exclude the plan's own long lines.
4. Planless-hold text moves to operator-holds.md section 2's exit-2 row, where a missing plan actually lands (CTO C1).

### New Considerations Discovered
- Remerge does not report a copy of an unmodified file made inside a merge resolution (nor did first-parent); recorded as a known limit with a follow-up issue.
- `sync-pr-behind.sh` has no required-checks read today; the new arm shares `queue_wait_eval`'s rules read and treats an empty required set as not green.

## Overview

One PR (#13709), two scopes.

**(A) #13602.** The paragraph in `plugins/soleur/skills/merge-pr/SKILL.md` that opens with "The state-machine details (`mergeStateStatus` enum coverage" is one 5,766-character source line (line 689 on this branch's base). Git merges by line, so any two PRs that touch any sentence of it conflict (PR #13545 was removed from the merge queue for exactly this). The fix re-flows that one line into one sentence per source line: 15 lines from 14 sentence boundaries, a pure line-break change with no word changes. The ship/SKILL.md sweep is dropped (CTO ruling 2026-12-05).

**(B) 12 retro proposals** the operator approved on 2026-12-08 ("go on the 13 proposals as amended in the same PR as 13602"), with the binding CTO amendments in `knowledge-base/project/specs/feat-one-shot-13602-merge-pr-phase7-line-split/retro-proposals-scope.md`. The amendments override the proposal text wherever they differ. Item 5 fixes #8348 (rename-guard blames a PR for renames a main-sync merge brought in). The 13th proposal (floor-delta lint) and item 4's full-CI-on-draft part are already filed as #13714 and #13715 and are out of scope.

Work order (planning brief): (1) the #13602 split; (2) doc and reference edits; (3) scripts and hooks, RED test first (`cq-write-failing-tests-before`); (4) rename-guard #8348 last, with a security-sentinel review seat. The `hr-menu-option-ack-not-prod-write-auth` body edit is its own commit.

## Research Reconciliation — Spec vs. Codebase

| Spec / proposal claim | Reality (measured 2026-12-08) | Plan response |
|---|---|---|
| "add TS-10" to `scripts/rename-guard.test.sh` (amendment 5, proposal text) | TS-10 already exists (per-rule-allowlisted source row); the suite uses TS-0..TS-13e | New rows are **TS-14** (sync merge brings main's allowlisted rename, exit 0) and **TS-15** (b6e1f412a3 replay). Ruled under F2. |
| Item 8: "one Sharp Edge in `postmerge/SKILL.md`" | postmerge/SKILL.md has no `## Sharp Edges` heading; its closest section is `## Notes` (line ~562) | Add the bullet under `## Notes`, prefixed `**Sharp edge:**`. Ruled under F11 (plan). |
| Item 1: "one-shot and work link to it" | work/SKILL.md has 335 B body headroom; review/SKILL.md 6 B; a delegate-prompt bullet already exists at `work/references/work-subagent-fanout.md:72` | work links from `work-subagent-fanout.md`, not work/SKILL.md; review/SKILL.md is not touched. Ruled under F9. |
| Item 7: go.md is eval-gated | Only the `go-routing` block (`<!-- eval-gate:block:go-routing:start -->`, ~line 593) is gated; the Step 0 preamble (~233-440) is outside it | The eval gate still runs (planning brief); `eval-gate.cjs` prints `{accept:true, reason:"no gated-block change"}` for an edit outside the block, without API spend. The verdict JSON is saved and its path recorded in session-state.md. |
| Item 3: "20-minute AWAITING_CHECKS bound" | `AWAITING_CHECKS` appears nowhere in the plugin today; it is a `MergeQueueEntry.state` value (GraphQL introspection: `baseCommit enqueuedAt enqueuer estimatedTimeToMerge headCommit id jump mergeQueue position pullRequest solo state`) | The `--event merge_group` mode reads `mergeQueueEntry { state headCommit { oid } }`; the 20-minute bound is guidance in queue-mode.md that routes only to the required-set read. |
| Item 10: rule body "never hook-gated" edit | `hr-menu-option-ack-not-prod-write-auth` body is 598 B incl. newline; the per-rule cap is 600 B (`scripts/lint-agents-rule-budget.py`) | The edit must be byte-neutral or shorter; candidate text in Phase 4.6, AC asserts <= 600 B. |
| `rename-guard` reachability "fail closed" | One `git log --diff-merges=<mode>` call scans the whole range; remerge needs git >= 2.36; CI uses `fetch-depth: 0` | Explicit preflight: git version, parent objects present, `git merge-base p1 p2` succeeds, no octopus; any doubt exits 2. Ruled under F2. |

## Research Insights

### Premise Validation

Checked 2026-12-08 with `gh issue view` / `gh pr view` / `collision-precheck.sh`:

- #13602 OPEN; collision pre-check hit only PR #13709 (this PR). #8348 OPEN, no open PR names it; #9028 and #8575 CLOSED (duplicates, as the brief says). #13693 OPEN, **no open PR names it** (collision exit 0): item 3 touches no Phase 7 fence code, so there is no conflicting edit site. #13714 and #13715 OPEN (the filed follow-ups). #13614 and #13659 MERGED (the source runs of the proposals). Draft PR #13709 OPEN, draft.
- Every cited path exists on this branch: `merge-pr/SKILL.md` (744 lines), `review/references/risk-tier-and-fix-rounds.md`, `one-shot/references/operator-constraints.md`, `scripts/required-absent-startup-failure.sh` + test, `ship/references/{queue-mode,merge-queue-dequeue,operator-holds,ci-run-diagnosis}.md`, `apps/web-platform/scripts/rename-guard.sh` + `scripts/rename-guard.test.sh`, `sync-pr-behind.sh` + test, `commands/go.md`, `postmerge/SKILL.md`, `hooks/unkept-promise-hook.sh` + test, `.claude/hooks/pre-merge-rebase.sh` + test, `scripts/deploy-arm.sh` + tests.
- Open PR #13707 (`feat-one-shot-retro-followup-seven-proposals`) is a draft with no committed diff at planning time; re-check its file list before the first push (Phase 0).
- ADR corpus: ADR-289 rejected "Option E: a PreToolUse hook that enforces byte-identical execution"; ADR-249 rejected nonce and hookify-style acks for operator prod-write scripts. Items 10/11 add a transcript-read session-hold check to a PreToolUse hook, a neighbouring mechanism for a different act (PR merge, a seatbelt against the agent's own drift, not hijack resistance). Handled in `## Architecture Decision (ADR/C4)`.

### Property List

1. P-A1: any two PRs that edit different sentences of the Phase 7 handling paragraph merge without a textual conflict.
2. P-A2: the rendered Markdown and every test anchor reading that paragraph are unchanged by the split.
3. P1: every fix or implementation brief carries one verbatim foreground clause, stated in one place.
4. P2: a suite edit that adds or removes assertions is verified by a run that checks the suite's floor before commit, even under "rely on CI".
5. P3: a queued PR whose `merge_group` runs fail at startup is detected by a probe instead of a watch that waits for MERGED forever.
6. P4: the "rely on CI" token's local-run scope is written down once, with its exceptions.
7. P5: rename-guard does not attribute to a PR a rename that a main-sync merge brought in, and still fires on a rename made inside a merge commit (evil merge), and fails closed when it cannot tell.
8. P6: a green PR held only for an operator merge go on a merge-queue repo is not synced on BEHIND.
9. P7: a resumed worktree is lease-protected before the session-start reaper runs, and postmerge holds the lease while it runs.
10. P8: postmerge commands survive the worktree being reaped after MERGED.
11. P9: the unkept-promise hook does not block a CI wait that merely mentions an approved merge, and still blocks a hand-off to the operator.
12. P10: while a session hold on merging exists, `gh pr merge` runs only after the owner's own typed go naming that exact command; the hold survives compaction and plan-less ships.
13. P11: `deploy-arm.sh find` ends immediately on an exact candidate whose deploy was clean-skipped.

### Cut List

- merge-pr Phase 2 "rebase + --force-with-lease while #8348 is open" (proposal no-presync) -> P5 -> cut by amendment 6; #8348 is fixed in this PR, so the workaround is moot.
- Item 8 ledger copy before merge -> run-ledger survival -> already covered by `_relocate_run_ledgers` (amendment 8).
- Item 4 "operator picks the mechanism" + full CI on draft -> P4 -> dropped by amendment 4; tracked as #13715.
- A new glossary entry for the token -> P4 -> `ci-is-the-gate` already exists (amendment 4).
- A second probe script for merge_group -> P3 -> covered by a mode of `required-absent-startup-failure.sh` (amendment 3).
- Item 9 `your (approved|recorded) (go|merge)` exemption -> P9 -> rejected by amendment 9 (it would let a hand-off phrase disarm the arm).
- go.md lease release at go exit -> P7 -> rejected by amendment 7 (the lease must outlive go into postmerge).
- ship/SKILL.md long-line sweep -> P-A1 -> dropped by the 2026-12-05 CTO ruling (171 B headroom).

### Measurements

- Split simulation over the live line (script in the work phase, same rule): 14 boundaries, 15 parts, `' '.join(parts) == line` holds; longest part 1,141 chars (`[ship.phase7.queue_wait]` sentence).
- Static anchor scan: every quoted literal from `ship-phase-7-poll-fixtures`, `arm-check-sites`, `ci-head-verdict`, `admin-merge-ready-wiring`, `concurrent-ship` and `pr-merge-poll.test.ts` that occurs in the paragraph also occurs inside one post-split part (the one reported "span" is a jq expression read as a regex character class, a false positive). The paragraph sits after `<!-- phase-7-poll-block:end -->` (line 665) and before `## Phase 6`, so the 6-line `prose_region()` window above the fence start is unaffected. The static scan cannot see a two-grep same-line pipeline, so the before/after suite runs remain the authority.
- Skill body budget: merge-pr has no ceiling in `plugins/soleur/test/skill-body-budget.json`; the split is byte-neutral anyway (14 spaces become 14 newlines). Headroom: ship 171 B, review 6 B, work 335 B, postmerge 6,740 B, one-shot 12,828 B.
- Rename-guard replay: `BASE_SHA=c6cdcd7e54` (the event's `base.sha` from secret-scan run 47772648758), `HEAD_SHA=b6e1f412a3`. With `--diff-merges=first-parent` the merge commit lists 4 main-origin `C` pairs (the false positive); with `--diff-merges=remerge` it lists none and the PR's own 4 `R100` archive pairs remain (all allowlist-to-allowlist, exempt).
- Suite floors to move with added assertions: `deploy-arm.test.sh` MIN_CASES=79; `unkept-promise-hook.test.sh` MIN_INVOCATIONS=157 / MIN_SUT_RUNS=157; `required-absent-startup-failure.test.sh` MIN_VERDICTS=209; `pre-merge-rebase.test.sh` EXPECTED_CASES=83; `rename-guard.test.sh` EXPECTED_MIN=16; `go-session-gates.test.sh` MIN_ASSERTIONS=239; `sync-pr-behind.test.sh` exact row-count pin (line ~2621).
- AGENTS.rules.md: B_ALWAYS 44,479 / 46,000 (warns >= 44,000); `hr-menu-option-ack-not-prod-write-auth` line 598 B vs 600 B cap.

### Institutional learnings applied

- `2026-12-07-syncing-main-by-merge-reddened-the-rename-guard-and-my-ticked-acs-went-stale.md`: the first-parent scan sees main's files as PR changes; the rebase workaround it describes is superseded here.
- `2026-05-15-pcre-vs-ere-and-pr-range-rename-detection.md`: keep per-commit `git log`, never a range `git diff` (a middle-commit rename collapses into an add).
- `2026-11-03-a-pause-label-the-hook-offers-becomes-a-parking-lot-for-agent-owned-steps.md`: a narrowing of PARKED_RE ships with ALLOW and BLOCK rows; never widen by a phrase list.
- `2026-03-03-pre-merge-rebase-hook-implementation.md` and `2026-03-28-pretooluse-hook-guard-ordering-matters.md`: the new arm must sit after the help and `--disable-auto` pass-throughs and before the sync, and must keep git's stdout out of the hook's JSON.
- `2026-04-19-menu-option-ack-not-authorization-for-prod-writes.md`: a menu pick is not a go; the session-hold match is on the owner's typed text, not on a menu answer.
- `2026-10-05-worktree-lease-heartbeat-touch-has-no-liveness-predicate.md`, `2026-04-21-concurrent-cleanup-merged-wipes-active-worktree.md`: leases are time-boxed reservations keyed by `_safe_worktree_name "$branch"`; pid liveness is not the authority.
- `2026-12-03-absent-required-cla-check-reads-as-idle-queue-wait.md`, `2026-11-09-a-merge-commit-may-never-carry-a-push-run-check-merge-group.md`: query merge_group runs by `event=merge_group` with the full 40-char sha.
- `2026-12-04-the-operator-asked-to-rely-on-ci-and-i-answered-only-in-my-thinking.md`, `test-failures/2026-10-06-a-new-anti-vacuity-floor-joins-the-meta-guard...md`, `2026-09-17-the-watcher-and-the-watched-shared-a-lifetime.md`: items 1, 2, 4.
- `2026-10-06-a-line-anchored-extractor-cannot-see-a-prefixed-assignment.md`: a split can drop a line from an extractor; the before/after suite runs are the check.
- `2026-06-29-eval-gate-target-validity-and-three-map-drift.md`: only the prose between the go-routing markers is the gated decision rule.

### CLAUDE.md / AGENTS conventions in play

`cq-write-failing-tests-before`, `cq-cite-content-anchor-not-line-number`, `cq-assert-anchor-not-bare-token`, `cq-rule-ids-are-immutable`, `cq-agents-md-tier-gate`, `hr-monitor-not-run-in-background-for-polling`, `hr-menu-option-ack-not-prod-write-auth`, `wg-use-closes-n-in-pr-body-not-title-to`, `hr-never-git-stash-in-worktrees`.

## Implementation Phases

Each phase is one or more commits. Phases 2-4 each start with the RED test where the item has a script or hook.

### Phase 0 — Baseline (no edits)

0.1 Re-check open PRs for overlap: `gh pr list --state open -L 100 --json number,files` filtered to this plan's Files to Edit; specifically #13707's file list. Report any hit before editing.
0.2 Record the pre-split baseline of the six #13602 consumers (CTO 2026-12-05): run each once, foreground, with `timeout`, and save the pass/fail counts to `knowledge-base/project/specs/feat-one-shot-13602-merge-pr-phase7-line-split/measurements.md`:
`bash plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh`, `bash plugins/soleur/test/arm-check-sites.test.sh`, `bash plugins/soleur/test/ci-head-verdict.test.sh`, `bash plugins/soleur/test/admin-merge-ready-wiring.test.sh`, `bash plugins/soleur/test/concurrent-ship.test.sh`, `python3 scripts/lint-skill-body-budget.py --base origin/main` (and `bun test plugins/soleur/test/pr-merge-poll.test.ts`, which also reads merge-pr/SKILL.md).

### Phase 1 — #13602: the line split (`plugins/soleur/skills/merge-pr/SKILL.md`)

1.1 Split the one line by a script, not by hand: break at every `. ` outside a code span that is followed by an uppercase letter or a backtick; replace that one space with a newline. Assert in the script that the parts rejoin with single spaces to the original line, that there are exactly 14 breaks, and that no part starts or ends with whitespace. No `;` breaks (ruled 2026-12-08: one sentence per line, not one clause per line).
1.2 Verify: `git diff --word-diff=porcelain plugins/soleur/skills/merge-pr/SKILL.md` shows no `+`/`-` word lines (only `~` line breaks); `git diff --numstat` reads 15 added, 1 deleted.
1.3 Re-run the Phase 0.2 suites; counts must equal the baseline. Any anchor that now spans two lines is fixed in the TEST (anchor narrowed to one sentence), never by rejoining lines.
1.4 Commit: `chore(merge-pr): split the Phase 7 paragraph one sentence per line (#13602)`.

### Phase 2 — Doc and reference edits (items 1, 2, 4, 6-docs, 8, 11, 3-docs)

New prose goes on new source lines (one sentence per line where practical), never appended to an existing multi-kilobyte line: that is the #13602 lesson applied to this PR's own edits.

2.1 **Item 1** — `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`, bullet "**Fix agents obey the same rule as seats: finish in the foreground.**": state the clause once, verbatim in a quoted line: "Run every command in the foreground with `timeout`. Never use Monitor or run_in_background. Do not end your turn until you have each exit code." Every fix or implementation brief carries it verbatim. The lead's deadline is ONE bounded Monitor until-loop (`hr-monitor-not-run-in-background-for-polling`), sized to the sum of the brief's timeouts plus 15 minutes; on expiry read the agent's output and resume it with `SendMessage`.
   - `plugins/soleur/skills/one-shot/SKILL.md` step 3 (work invocation, ~line 239): one sentence linking that bullet for any implementation agent the run spawns (no copy of the clause).
   - `plugins/soleur/skills/work/references/work-subagent-fanout.md` line ~72 bullet: replace the inline sentence with a link to the canonical clause (no copy). work/SKILL.md and review/SKILL.md are not edited.
2.2 **Item 2** — same file, a new bullet directly after "A fix agent's "suite green" covers only the files it was given": "A row-selected run (`DCG_ROWS` or any selected-row mode) never checks a suite's floor. After an edit that adds or removes assertions in a suite with a floor (`MIN_CASES` or similar), run the suite's full run, or its count-only mode where one exists (for example `GUARD_FAST_COUNT=1`), before committing. 'Rely on CI' does not waive this run; the verifier brief names it." Cite #13614.
2.3 **Item 4** — `plugins/soleur/skills/one-shot/references/operator-constraints.md`: a new numbered item after item 4 ("Only the token is machine-read"): once recorded, the token covers every suite CI runs; local runs are limited to (a) the pre-ready guards (approved 13441-o1), (b) count-only floor checks (item 2), (c) syntax checks (`bash -n`, `shellcheck` on changed files, `tsc --noEmit` where already prescribed), and selected rows; a local run that timed out once under the token is not retried. Link #13715 for full CI on draft. No ship/SKILL.md edit; no glossary edit.
2.4 **Item 8** — `plugins/soleur/skills/postmerge/SKILL.md` `## Notes`: one `**Sharp edge:**` bullet: once the PR is MERGED, run every Monitor and every `gh`/`git` command from the repo root (`git rev-parse --git-common-dir`'s parent), never `cd` into the worktree; on `CAUSE=gh_failed` or a vanished cwd, run `git worktree list` before treating it as transient.
2.5 **Item 11** — `plugins/soleur/skills/ship/references/operator-holds.md` section 2, at the exit-2 row and paragraph (Ruled by CTO agent, C1: `hold-gate-eval.sh --plan` exits 2 via die2 when the plan cannot be read, before any section is parsed, so section 3 is never reached; hold-gate-eval.sh is unchanged): when the evaluator exits 2 because no plan file can be read, the agent reads the session-hold record (item 10, Phase 3.6) for the branch; a record is a standing `Operator-authorizes:` hold on merging. Holds are never read from conversation or a compaction summary. The arm step stops, shows the exact `gh pr merge <N> --squash --auto --match-head-commit <sha>`, and waits for a typed go naming it; a post-compaction "continue without asking" never discharges it. Nothing is added to ship/SKILL.md.
2.6 **Item 6 (docs)** — `plugins/soleur/skills/ship/references/queue-mode.md`: a new paragraph after the Queue mode paragraph extending the no-sync rule to "auto-merge armed, OR green and held only for an operator merge go": BEHIND is no reason to push under the queue; check a shared-file overlap locally (`git merge-tree --write-tree origin/main HEAD` plus the affected lint) without pushing.
2.7 **Item 3 (docs)** — `queue-mode.md` and `plugins/soleur/skills/ship/references/merge-queue-dequeue.md`: new lines for the queued-phase watch: its filter also fires on (a) the `--event merge_group` probe printing `state=hit`, (b) the entry in `AWAITING_CHECKS` for more than 20 minutes with no run in progress, read with `gh api graphql -f query='query{repository(owner:"<o>",name:"<r>"){pullRequest(number:<N>){mergeQueueEntry{state enqueuedAt}}}}'` (a failed read counts as unknown, never as not stuck). Either routes ONLY to the required-set read (merge-queue-dequeue.md "The required set first."), then base-branch rerun, then dequeue + one re-arm. It never pushes. An expired watch re-arms with this filter, never the MERGED/dequeue-only one. One sentence notes #13693 is a different bug in the same poll area.
2.8 **Item 5 (docs, with Phase 4)** — `plugins/soleur/skills/ship/references/ci-run-diagnosis.md`: replace the five-step "A `secret-guards` red at the rename guard right after syncing `main` by MERGE" bullet with a short one: the guard scans merge commits with `--diff-merges=remerge` (#8348), so a rename-guard red after a sync merge is a real finding (the merge's own conflict resolution or a PR commit); never the label or trailer. Folds in #13673 (its three P3s live only in the removed steps). Lands in the Phase 4 commit, after the guard change.

### Phase 3 — Scripts and hooks, RED first

Every sub-phase: write the failing rows, run the suite once to see them fail for the stated reason, implement, run the full suite (or its count-only mode) so the floor is checked, move the floor literal by the exact number of assertions added.

3.1 **Item 3** — `plugins/soleur/scripts/required-absent-startup-failure.sh` `--event merge_group` mode (keep the input cleaning, sanitizers and one-line output contract; no second script). Mode reads the entry head via GraphQL `pullRequest.mergeQueueEntry { state headCommit { oid } }`; a PR not in the queue prints `state=none reason=not-queued`; a failed or unparseable GraphQL read prints `state=error reason=entry`, never `none` (CTO F10: a failed read read as "not queued" is the #13693 class); then the same check-runs / status / runs reads on that sha, with (b) counting only `merge_group` runs. Output adds nothing to the marker grammar except the new reason word. RED rows in `plugins/soleur/test/required-absent-startup-failure.test.sh`: a merge_group startup_failure at the entry head with a required context absent -> `state=hit`; the same failure on a `pull_request` run in merge_group mode -> `state=none`; a later merge_group run of the same path -> `none`; a run in flight -> `none reason=run-in-flight`; two workflow paths where the first path's latest merge_group run is green and the second's ended startup_failure -> `hit`; not queued -> `none reason=not-queued`; a failed GraphQL read -> `state=error`. Default mode rows unchanged. Add `not-queued` and `entry` to the `reason=` list in the script's header comment. Raise MIN_VERDICTS by the exact count.
3.2 **Item 6 (script)** — `plugins/soleur/scripts/sync-pr-behind.sh` standalone loop only (not `queue_wait_eval`, not `--step`, not `--queue-wait`). Ruled by CTO agent (F1): a second arm that runs only after the existing armed check misses: OPEN + BEHIND (not UNKNOWN: the loop exits `not_behind` for UNKNOWN before the gate; not DIRTY) + disarmed + base has a `merge_queue` rule + a session-hold record exists for the PR's head branch (the item 10/11 record, read via `read_hold`) + every required context green on the head -> `kind=queue_wait rc=0`, nothing fetched, merged or pushed. `queue_wait_eval` returns `proceed` for a disarmed PR before reading the rules, so pull its rules read (base-path check, retry, timeout) into a helper both callers use, and take the required contexts from that same rules response. "Green" means green count == required count > 0; an empty or unreadable required set syncs as today (add a must-sync row for the empty set). Pin the `--step` / `--queue-wait` golden outputs before the refactor. The record is the only trigger; any unreadable input proceeds as today. Fixture rows in `plugins/soleur/test/sync-pr-behind.test.sh`; update its exact row-count pin. Depends on Phase 3.6's `read_hold`, so 3.6's session-state.sh subcommands land first.
3.3 **Item 7** — `plugins/soleur/commands/go.md` Step 0 preamble bash block: one fixed `bash "${ROOT}/scripts/lib/session-state.sh" acquire_lease "${branch//\//-}" go 240` call immediately BEFORE `worktree-manager.sh cleanup-merged`, guarded so it runs only when `git rev-parse --show-toplevel` is under `/.worktrees/` and a branch is checked out. The key is computed inline (`_safe_worktree_name` lives only in worktree-manager.sh, line 1500); cleanup-merged checks both that key and the worktree basename (worktree-manager.sh ~3854/3856). Ruled by CTO agent (F6): after the call, verify the lease FILE exists (rc 0 is not proof: `acquire_lease` returns 0 and writes nothing when the layer is disabled, git-worktree/SKILL.md ~444-449) and print the existing marker if not, as `SOLEUR_WORKTREE_LEASE_ACQUIRE_FAILED key=<key> site=go reason=file-absent` (the shape of the existing emitters, git-worktree/SKILL.md ~449; the marker pages via git-lock-marker-telemetry.ts); never stop the session. No release at go exit. RED row in `plugins/soleur/test/go-session-gates.test.sh` (copy `scripts/lib/session-state.sh` into `mk_root`; build the fixture under `.../.worktrees/x` with `SOLEUR_SESSION_STATE_ROOT` set, since the guard only runs under `/.worktrees/`; the stub `worktree-manager.sh` prints whether the lease is present when called, which checks the order): a run from a fixture worktree leaves `<name>.lease` under `$(git rev-parse --git-common-dir)/soleur-session-state/leases/` BEFORE the reaper's invocation (order assertion), and a run from a non-worktree path leaves none. The three byte-identical resolver copies are untouched. postmerge: `plugins/soleur/skills/postmerge/SKILL.md` Phase 1 acquires the same key (tag `postmerge`, same existence check); its last commands in Phase 7 are `release_lease` on that same key and `clear_hold` for the branch (the session-hold record ends with the merge). Then run the eval gate (Phase 3.3a).
3.3a **Eval gate for go.md** — before editing go.md, copy it to `$SCRATCH/go.md` and apply the edit to the copy; run `node plugins/soleur/skills/eval-harness/scripts/eval-gate.cjs --check plugins/soleur/commands/go.md`, then the real-run form `--target go-routing --candidate-file $SCRATCH/go.md` (see eval-harness/SKILL.md "Gate mode"; `eval-gate.cjs` refuses a candidate equal to the live file, ~line 228-230); then apply the same edit to go.md; expected `{accept:true, reason:"no gated-block change"}` because the edit is outside the go-routing block. Save the JSON to `knowledge-base/project/specs/feat-one-shot-13602-merge-pr-phase7-line-split/eval-go-verdict.json` and record `eval_verdict_json: <path>` in session-state.md. Any other verdict stops the go.md edit.
<!-- lint-infra-ignore start -->
3.4 **Item 9** — `plugins/soleur/hooks/unkept-promise-hook.sh`. Ruled by CTO agent (F8'): an exemption on the PARKED_RE arm only (never PARKED_GO_RE or PARKED_AUTH_RE), scoped to `PARKED_SENTENCE`, applying only when the first object after `awaiting|waiting (on|for)` is CI | checks | the required checks | a/the (CI) run | workflow | merge queue. The exemption is cancelled when later in the same sentence (a) `(on|for|and)[[:space:]]+(your|the operator|the owner)`, (b) `(and|then|,)[[:space:]]+(your|you)\b`, or (c) `(before|until|once|so)[[:space:]]+(your|you|the operator|the owner)\b` appears. Use bracket classes, not GNU-only flags (the hook runs on macOS). Rows in `plugins/soleur/test/unkept-promise-hook.test.sh`: "Paused: waiting for CI to finish on 7b8b235150 before running your approved merge." ALLOW; "Paused: awaiting your merge." BLOCK; "Paused: waiting for CI, then for your merge." BLOCK; "Paused: waiting for CI and your go." BLOCK; "Paused: waiting for CI before your merge." BLOCK; "Paused: waiting on the merge queue to build the entry." ALLOW; a two-sentence closing (a CI wait sentence, then "Paused: awaiting your merge.") BLOCK; "Paused: waiting for CI, then your go to mark it ready." BLOCK (the PARKED_GO_RE arm is not exempted); existing rows unchanged; MIN_INVOCATIONS / MIN_SUT_RUNS moved by the exact count. Note in the PR body that pending fx-13414-p1 edits the same file later.
<!-- lint-infra-ignore end -->
3.5 **Item 12** — `plugins/soleur/scripts/deploy-arm.sh` evaluate() fast path: also return `arm_line "$n"` when `C_CLASS[n] == exact`, `C_DEPLOY[n] == skipped`, attempt 1, and `C_CREATED[n] >= ci_started_e` (Rule 3's condition). RED rows in `plugins/soleur/test/deploy-arm.test.sh`: exact+skipped on attempt 1 -> `ARM=<id> DEPLOYED_SHA=<sha> MATCH=exact DEPLOY=skipped CI=<c>` exit 0, 4 calls, no `created=` window call (the S1 call-count pattern); the descendant-also-deployed fixture (F7); exact+skipped created BEFORE the CI run's start -> falls through (no early exit); the exact+skipped candidate second in newest-first order after a non-final first candidate -> still final in the fast path. CI attempt 2 with an exact+skipped candidate -> no fast-path exit (the `created=` window call is made; the verdict is whatever today's slow path returns, pinned from a pre-change run). Mutation row in `plugins/soleur/test/deploy-arm-mutations.sh` for the new condition. MIN_CASES moved. Confirm (read-only) the two consumers already map `DEPLOY=skipped`: postmerge/SKILL.md Phase 3 table and `postmerge/references/deploy-watch-and-feature-tweet.md`.
3.6 **Items 10/11 (hook)** — session-hold record + `.claude/hooks/pre-merge-rebase.sh` arm. See F3 ruling for record location, writer, matching and fail-closed rules. Writer: `record_hold` / `clear_hold` / `read_hold` subcommands in `plugins/soleur/scripts/lib/session-state.sh`: add the three to the fixed CLI `case` allowlist (~line 736) and `holds` to `_session_state_init_dirs`. `record_hold` and `read_hold` ignore the `_session_state_disabled` kill switch (a disabled layer must not silently drop a hold, the F6 lease lesson), and `record_hold` verifies the file exists after writing and exits non-zero if not. `record_hold` refuses (non-zero, prints `SOLEUR_SESSION_HOLD_KEY_COLLISION branch=<new> existing=<old>`) when an existing file's `branch=` differs. `clear_hold <branch>` refuses unless `gh pr view <branch> --json state` reads MERGED, so an agent cannot clear its own hold mid-run; the owner removes the file by hand otherwise. Record (CTO F3): `$(git rev-parse --git-common-dir)/soleur-session-state/holds/<branch with / -> ->.hold`, content one `Operator-authorizes: ...` line plus `branch=<full branch>`; the reader compares the stored full `branch=` exactly (`a/b` and `a-b` share a file name). No TTL; cleared by postmerge Phase 7 (`clear_hold`) after MERGED, or by the owner. Transcript read: only the last 4 MiB (as unkept-promise-hook.sh does; Devin's hook timeout is 30 s), text taken from string `content` or from a list of text blocks. Matching (CTO F3): only the LATEST transcript record with `origin.kind == "human"` AND `isSidechain != true` qualifies (the legacy null-origin arm and the `queued_command` arm are dropped: the CTO measured a subagent transcript's first line as `origin=null`, `isSidechain=true`, string content, which the legacy arm would accept); it must match `^go\b` case-insensitively and carry a `gh pr merge ...` span (from `gh pr merge` to the next backtick or end of line) EQUAL to the invocation's after normalizing both sides (drop shell redirections such as `2>&1` and a trailing `#` comment, collapse whitespace). Equality, not containment: containment lets any prefix of the approved command through (`gh pr merge 137` under a go for `gh pr merge 1370 ...`, or the command minus `--match-head-commit`). Fail closed while a record exists: missing/unreadable `transcript_path`, no qualifying message, or a parse error -> deny. Branch resolution: the hold is looked up by the PR's head branch, not the session's: no PR number in the command -> `git branch --show-current` of the target cwd; a PR number -> `gh pr view <N> --json headRefName` (the session's HEAD is not the PR's branch, #8778). If any `holds/*.hold` exists and the head cannot be resolved -> deny. Hook arm sits after the help and `--disable-auto` pass-throughs and BEFORE the main/master skip (~line 205; otherwise a session anchored at the repo root never reaches it), and before review-evidence and the sync. The `gh api -X PUT repos/<o>/<r>/pulls/<N>/merge` spelling the hook already recognizes (pre-merge-rebase.test.sh ~2885) is held the same way. Refusal text exactly: "session hold: ask the owner for a typed go naming this exact command." (stderr only; the hook log line, not the refusal text, names the record file path so the owner can remove a stale record, for example where a harness supplies no `transcript_path`). RED rows in `.claude/hooks/pre-merge-rebase.test.sh` (synthesized transcripts only): hold + no go -> deny; hold + go naming a different PR -> deny; hold + go naming different flags -> deny; hold + exact go -> allow (falls through to the existing gates); hold + the go only in a non-human record (an `isMeta` record, a compaction summary, a task-notification, a subagent-brief-shaped record) -> deny; hold + unreadable/missing transcript -> deny; hold + the exact go in an `isSidechain: true` human-shaped record -> deny; hold + an older human go followed by a newer human message without it -> deny; hold recorded for `a/b` while on branch `a-b` -> no hold applies; hold + a chained `gh pr merge 1 ... && gh pr merge 2 ...` with a go naming only the first -> deny; hold + a go naming `gh pr merge 13` while the command is `gh pr merge 1370 ...` -> deny; hold + a go naming `gh pr merge 1370 --squash --auto --match-head-commit X` while the command is `gh pr merge 137` (prefix) -> deny; the same go while the command is `gh pr merge 1370 --squash` (subset of flags) -> deny; hold + exact go with `2>&1` appended to the command -> allow; session on `main` (repo-root anchor) running `gh pr merge <N>` whose head branch holds a record -> deny; hold present + `gh pr view` failing for the head -> deny; hold + `gh pr merge N --disable-auto; gh api -X PUT repos/o/r/pulls/N/merge` -> deny; hold + content given as a list of text blocks with the exact go -> allow; no hold -> unchanged; `--disable-auto` and `--help` with a hold -> pass through. Parity and headless suites (`pre-merge-rebase-parity.test.sh`, `pre-merge-rebase-headless.test.sh`) re-run. EXPECTED_CASES moved. The proposal's precondition (can a PreToolUse hook read the latest genuine user message) is met by the CTO's F3 measurement: typed prompts carry `origin.kind=human`; a subagent transcript's first line is `origin=null`, `isSidechain=true`.
3.7 **Item 10 (one-shot writer)** — `plugins/soleur/skills/one-shot/SKILL.md`: when the brief carries an `Operator-authorizes:` merge hold, write it with `record_hold` right after the worktree is created, keyed on `git branch --show-current` inside it (not at pipeline start, before the branch exists) (one sentence + the command). Postmerge clears it after MERGED; `worktree-manager.sh cleanup-merged` also calls `clear_hold` for each merged branch it reaps, so a record never outlives its branch.

### Phase 4 — #8348 rename-guard (last; security-sentinel seat)

4.1 RED rows first in `scripts/rename-guard.test.sh`: **TS-14** — base commit; branch `pr` forks; `main` makes a rename that would be a violation if attributed to the PR (outside -> allowlisted path) in its own commit; `pr` commits an unrelated file, then `git merge main`; run the guard with `BASE_SHA` = main's tip (the merge's second parent, as GitHub sends `base.sha`) and `HEAD_SHA` = the merge -> exit 0. Needs a `run_guard` variant taking an explicit base. **TS-15** — the b6e1f412a3 replay (`BASE_SHA=c6cdcd7e5429124fbbde7b93489d6ad8c603bec2`, `HEAD_SHA=b6e1f412a3c88347380336c1a378acb7ec182113`) -> exit 0. Ruled by CTO agent (F2'): b6e1f412a3 is not reachable from origin/main or any remote branch (the PR branch is deleted; actions/checkout fetches branches and tags only), so TS-15 prints SKIP wherever the objects are absent and is not counted toward the floor. **TS-16** (synthetic, counts toward the floor, runs everywhere) reproduces the replay's shape: `main` adds a file at least 5% similar to a file the PR's own commits changed, so the sync merge's first-parent diff shows a `C` pair into an allowlisted path. TS-16 must be run once against today's `--diff-merges=first-parent` guard (RED, the bug reproduced) and once with remerge (GREEN); record both runs, and the real replay output, in measurements.md and the PR body. Fail-closed rows: a fake `git` reporting version 2.35 -> exit 2; an octopus merge in range -> exit 2; a merge whose parent object is missing (shallow fixture) -> exit 2; two merges where only the SECOND has a missing parent -> exit 2. Must-PASS row: a sync merge whose conflict is resolved by taking main's side verbatim -> exit 0. TS-9 unchanged and still exit 1; add a second evil-merge row where the merge also brings a main rename AND renames a secret path in its resolution -> exit 1.
4.2 Implement in `apps/web-platform/scripts/rename-guard.sh`: `--diff-merges=remerge` for the whole log (every merge commit, not only sync merges); a preflight before the log that exits 2 on git < 2.36, an octopus merge in `BASE..HEAD`, a merge parent object missing, or a failing `git merge-base p1 p2`. Update the in-file comment block (the four load-bearing flags) to say why remerge.
4.3 Phase 2.8's ci-run-diagnosis.md replacement lands in this commit.
4.4 Commit `fix(secret-scan): rename-guard scans merge commits with remerge-diff (#8348)`; PR body `Closes #8348`, `Closes #13673`. Review must include `soleur:engineering:review:security-sentinel`.

### Phase 4.6 — `hr-menu-option-ack-not-prod-write-auth` body edit (own commit)

Replace "(never hook-gated)" so the body states that a session-hold record gates `gh pr merge` in the pre-merge hook and only the operator's typed go clears it (a delegation never does); id unchanged (`cq-rule-ids-are-immutable`); line <= 600 B (`python3 scripts/lint-agents-rule-budget.py AGENTS.md AGENTS.rules.md` exit 0). Text ruled by CTO agent (F5), replacing the sentence that begins "Go-ahead = operator's;": "Go-ahead = operator's; or for merge/ready/dispatch/revert-PR only, a Standing Delegation that `delegation-verify.sh` reports valid (exit 0 only) plus CTO Production Envelope, command byte-identical; a session hold (pre-merge hook) needs the operator's typed go." (measured 590 B incl. newline). Commit: `docs(rules): hr-menu-option-ack-not-prod-write-auth: a session hold is hook-gated`.

### Phase 5 — Combined-tree verification and ADR

5.1 Author the ADR (see `## Architecture Decision (ADR/C4)`); derive the ordinal after `git fetch origin` from origin/main and every remote ref (`git for-each-ref --format='%(refname)' refs/remotes | xargs -I{} git ls-tree --name-only {} knowledge-base/engineering/architecture/decisions/`), highest + 1; ship's ADR-Ordinal Collision Gate re-checks at merge.
5.2 Run, foreground with `timeout`, each changed suite once on the combined tree plus the Phase 0.2 set, `bash scripts/guard-vacuity-floor.test.sh` (floors moved), `python3 scripts/lint-skill-body-budget.py --base origin/main`, `python3 scripts/lint-guard-contract.py <this plan>`, `bash plugins/soleur/test/c4-count-parity.test.sh`, and `shellcheck` on every changed shell file. Record counts in measurements.md.

## Files to Edit

- `plugins/soleur/skills/merge-pr/SKILL.md` — Phase 1 split (one line -> 15).
- `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` — items 1, 2.
- `plugins/soleur/skills/one-shot/SKILL.md` — item 1 link; item 10 writer sentence.
- `plugins/soleur/skills/work/references/work-subagent-fanout.md` — item 1 link.
- `plugins/soleur/skills/one-shot/references/operator-constraints.md` — item 4.
- `plugins/soleur/skills/postmerge/SKILL.md` — item 8 bullet; item 7 acquire (Phase 1) and release (Phase 7); item 10 `clear_hold` (Phase 7).
- `plugins/soleur/skills/ship/references/operator-holds.md` — item 11 (section 2, exit-2 row; CTO C1).
- `plugins/soleur/skills/ship/references/queue-mode.md` — items 3, 6.
- `plugins/soleur/skills/ship/references/merge-queue-dequeue.md` — item 3.
- `plugins/soleur/skills/ship/references/ci-run-diagnosis.md` — item 5 follow-on (replaces the stale bullet; folds in #13673).
- `plugins/soleur/scripts/required-absent-startup-failure.sh`, `plugins/soleur/test/required-absent-startup-failure.test.sh` — item 3.
- `plugins/soleur/scripts/sync-pr-behind.sh`, `plugins/soleur/test/sync-pr-behind.test.sh` — item 6.
- `plugins/soleur/commands/go.md`, `plugins/soleur/test/go-session-gates.test.sh` — item 7.
- `plugins/soleur/hooks/unkept-promise-hook.sh`, `plugins/soleur/test/unkept-promise-hook.test.sh` — item 9.
- `plugins/soleur/scripts/lib/session-state.sh` — items 10/11 record writer/reader.
- `plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh` — item 10: `cleanup-merged` calls `clear_hold` for each merged branch it reaps (one line).
- `.claude/hooks/pre-merge-rebase.sh`, `.claude/hooks/pre-merge-rebase.test.sh` — item 10.
- `plugins/soleur/scripts/deploy-arm.sh`, `plugins/soleur/test/deploy-arm.test.sh`, `plugins/soleur/test/deploy-arm-mutations.sh` — item 12.
- `apps/web-platform/scripts/rename-guard.sh`, `scripts/rename-guard.test.sh` — item 5.
- `AGENTS.rules.md` — `hr-menu-option-ack-not-prod-write-auth` body only.
- `knowledge-base/project/specs/feat-one-shot-13602-merge-pr-phase7-line-split/{decision-challenges.md,measurements.md,session-state.md,tasks.md}`.

**Not edited:** `plugins/soleur/skills/ship/SKILL.md` (171 B headroom), `review/SKILL.md` (6 B), `work/SKILL.md` (335 B), the Phase 7 fence code in ship/merge-pr (#13693's area), `queue_wait_eval()`.

## Files to Create

- `knowledge-base/engineering/architecture/decisions/ADR-<N>-session-hold-record-gates-pr-merge-in-the-pre-merge-hook.md`, N = the highest ADR across origin/main and every fetched remote ref, + 1 (CTO C2) at work time (342 at planning; not hard-coded, CTO F4).
- `knowledge-base/project/specs/feat-one-shot-13602-merge-pr-phase7-line-split/measurements.md`, `eval-go-verdict.json`.

## Open Code-Review Overlap

1 open scope-out touches these files: #13673 (three P3s in the rename-guard sync-merge recovery steps of `ship/references/ci-run-diagnosis.md`). **Fold in:** Phase 2.8 removes those steps because #8348's fix makes them obsolete; PR body carries `Closes #13673`.

## Architecture Decision (ADR/C4)

### ADR

New ADR (number = the highest ADR across origin/main and every fetched remote ref, + 1, at work time (CTO C2), 342 at planning; re-verified at ship by the ADR-Ordinal Collision Gate): "A session-hold record gates `gh pr merge` in the pre-merge hook". Decision: a branch-keyed `Operator-authorizes:` record outside the worktree is the single durable carrier of a session merge rule; while it exists, `.claude/hooks/pre-merge-rebase.sh` allows `gh pr merge` only when the owner's latest genuine human message (`origin.kind == "human"`, `isSidechain != true`) starts with `go` and names the exact command; a delegation never satisfies it. Considered: prose-only holds (failed in the session that shipped #13659), plan-only holds (no plan in a plan-less ship), ADR-289 Option E (byte-identical execution hook for delegated acts; different purpose), ADR-249 Option D (hookify-style ack). Residual stated plainly: this is a seatbelt against the agent's own drift, not hijack resistance (an agent can delete the record file or the hook file, or merge through a path the hook does not parse; `clear_hold` itself refuses before MERGED); hijack resistance stays with credential custody (ADR-249 option F).

### C4 views

No C4 element change. Checked against all three files (`model.c4`, `views.c4`, `spec.c4`) at work time: no new external actor (the operator already exists), no new external system (GitHub already modeled), no new container or store (the record lives in the git common dir beside the existing lease files), no actor-surface access change. The work phase confirms with a green `bash plugins/soleur/test/c4-count-parity.test.sh` run; if a model.c4 edge prose names a hook count that moves, update it.

### Sequencing

The ADR lands in this PR with the hook arm; status `accepted`.

## Observability

```yaml
liveness_signal:
  what: required-absent-startup-failure.sh prints one SOLEUR_REQUIRED_ABSENT_STARTUP_FAILURE line per call; deploy-arm.sh prints one ARM= line; the pre-merge hook prints its deny reason; rename-guard prints its ::error:: / notice lines in the secret-guards job log
  cadence: per invocation (Phase 7 poll expiry, postmerge Phase 3, every gh pr merge, every pull_request run of secret-scan)
  alert_target: the calling agent session (marker lines) and the PR's required check secret-guards (rename-guard)
  configured_in: plugins/soleur/scripts/required-absent-startup-failure.sh, plugins/soleur/scripts/deploy-arm.sh, .claude/hooks/pre-merge-rebase.sh, .github/workflows/secret-scan.yml
error_reporting:
  destination: stdout marker lines read by the calling skill; GitHub check run log for rename-guard (exit 2 = cannot tell, a red required check)
  fail_loud: true
failure_modes:
  - mode: rename-guard cannot confirm git version or merge parents
    detection: exit 2 with an ::error:: line naming the cause; secret-guards goes red
    alert_route: PR required check
  - mode: merge_group probe read fails
    detection: state=error reason=<read> on the marker line; the watch falls back to today's behavior
    alert_route: calling Phase 7 session
  - mode: session hold blocks a merge the owner did approve (transcript shape drift)
    detection: the hook's deny text names the session hold; the owner re-types the go or clears the record
    alert_route: operator in-session
  - mode: lease acquire fails in go preamble
    detection: SOLEUR_WORKTREE_LEASE_ACQUIRE_FAILED marker in the session-start output (printed when the lease file is absent after acquire_lease)
    alert_route: calling session
logs:
  where: session transcript (agent-side markers); GitHub Actions logs (rename-guard)
  retention: transcript lifetime; GitHub Actions default 90 days
discoverability_test:
  command: bash plugins/soleur/scripts/required-absent-startup-failure.sh --help
  expected_output: "merge_group"
```

## User-Brand Impact

- **If this lands broken, the user experiences:** a PR that cannot merge (rename-guard exits 2 on every merge commit, or the session-hold arm denies a merge the owner approved), or a queued PR left waiting with no probe firing.
- **If this leaks, the user's data is exposed via:** a rename-guard false negative that lets a credential-shaped file be renamed into an allowlisted path without a red check, which then skips gitleaks on the public repo.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** the rename-guard change narrows the scan only for content reachable from the base branch, every other commit (including each parent's own commits) is still scanned individually and an evil merge still fires (TS-9 and the new resolution row), and the CTO amendment already requires a security-sentinel seat; the session-hold arm only adds refusals. Not `single-user incident` because no path creates a new way for one secret to escape that is not already covered by a per-commit scan. Escalation (CTO R4): if TS-9 or the new evil-merge-resolution row cannot be kept red, the threshold rises to `single-user incident` and `soleur:engineering:review:user-impact-reviewer` is added.

## Guard Contract

### Guard 1 — rename-guard remerge scan (#8348)

**Property.** A rename or copy into an allowlisted path is reported for every commit in `BASE..HEAD` whose own change introduces it, and never for content a merge commit takes unchanged from a parent; when the scan cannot be computed exactly, the guard exits 2.

**Assembly.** One chokepoint: the single `git -c core.quotePath=false log --diff-merges=<mode> --diff-filter=RC --find-renames=5% --find-copies=5% --name-status BASE..HEAD` call in `apps/web-platform/scripts/rename-guard.sh`, plus the new preflight block before it (git version, octopus, parent objects, merge-base). The CI entry is the `rename-guard` step of `.github/workflows/secret-scan.yml` (`pull_request` only; merge_group posts a trust-pass).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Revert `--diff-merges=remerge` to `first-parent` | TS-14 and TS-16 RED (exit 1 where 0 expected) |
| 2 | Change it to `--diff-merges=off` (no diff for merges) | TS-9 and the new evil-merge-resolution row RED |
| 3 | Delete the git-version check | the fake-git-2.35 row RED |
| 4 | Make the parent-object check stop at the first merge (second merge in range has the missing parent) | the two-merge missing-parent row RED |
| 5 | Allow octopus merges through | the octopus row RED |
| 6 | Guard's own dispatch: the preflight loop exits 0 early when the range holds no merge commit, skipping the log scan | TS-1 (no merges, laundering rename) RED |

**Harness rows.** Suite mutation: make `assert_guard` compare against `want_rc` loosely (`-le`) -> the exit-2 rows still distinguish (RED). Must-PASS non-canonical input: a sync merge with a conflict resolved by taking main's side verbatim -> exit 0.

**Known limit (unchanged by this PR).** A copy of an UNMODIFIED file into an allowlisted path made inside a merge resolution is not reported under remerge, and was not under first-parent either: `--find-copies` without `--find-copies-harder` only considers sources modified in the same diff. The architecture reviewer measured this in a scratch repo; the work phase files a follow-up issue for it rather than widening this PR.

### Guard 2 — session-hold merge refusal (items 10/11)

**Property.** While a session-hold record exists for a PR's head branch, no `gh pr merge` (or `gh api ... /pulls/<N>/merge`) for that PR (other than `--disable-auto` / `--help`) passes the pre-merge hook unless the latest `origin.kind == "human"` message starts with `go` and carries that exact command (normalized equality).

**Assembly.** Chokepoint: `.claude/hooks/pre-merge-rebase.sh`, every REAL `gh pr merge` invocation as parsed by `_merge_args()` (a chained second invocation included), placed before the main/master skip; the head branch resolved from the merge target (`headRefName` for a numbered PR); record lookup via `read_hold` (key `${branch//\//-}` in the git common dir) followed by an exact compare of the stored `branch=`; transcript read from the PreToolUse payload's `transcript_path`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Accept a non-human record (drop the `origin.kind == "human"` test) | the subagent-brief / isMeta / compaction-summary rows RED |
| 1b | Drop the `isSidechain != true` test | the sidechain-human-shaped row RED |
| 1c | Match any earlier human go instead of only the latest | the older-go-then-newer-message row RED |
| 2 | Check only the FIRST `gh pr merge` invocation in a chained command (`gh pr merge 1 ... && gh pr merge 2 ...` with a go naming only 1) | the chained-second-invocation row RED |
| 3 | Fail open on a missing transcript | the unreadable-transcript row RED |
| 4 | Match a substring of the command (go names `gh pr merge 13` and the command is `gh pr merge 1370 ...`) | the near-miss PR-number row RED |
| 5 | Guard's own dispatch: record lookup keyed by the unsanitized branch (`feat/x` vs `feat-x`) | the slash-branch row RED |
| 6 | Reader trusts the file name and skips the stored `branch=` compare | the `a/b`-record-on-`a-b` row RED |
| 7 | Look the hold up by the session's current branch instead of the PR's `headRefName` | the session-on-main row RED |
| 8 | Compare by containment instead of normalized equality | the prefix and subset-of-flags rows RED |

**Harness rows.** Suite mutation: a fixture writer that never writes the record -> the hold rows must fail (they assert deny), not pass vacuously. Must-PASS non-canonical input: a go message with extra trailing text and collapsed whitespace differences that the contract permits -> allow.

### Guard 3 — unkept-promise CI-wait exemption (item 9)

**Property.** A parked sentence whose waited-on object is CI/checks/a run/a workflow/the merge queue is not blocked by the PARKED_RE arm, and any parked sentence that waits on the operator still is.

**Assembly.** Chokepoint: the `PARKED_SENTENCE` / `PARKED_SEATLESS` condition in `plugins/soleur/hooks/unkept-promise-hook.sh` (~line 509-516); the exemption applies to the PARKED_RE arm only, never PARKED_GO_RE or PARKED_AUTH_RE.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Exemption tests the whole closing instead of the parked sentence | a two-sentence row (CI wait, then "Paused: awaiting your merge.") RED |
| 2 | Exemption also applied to PARKED_GO_RE | a "waiting for CI, then your go to mark it ready" row RED |
| 3 | Exemption ignores a second waited-on object after the CI object ("waiting for CI, then for your merge") | that row RED |
| 4 | Drop cancel-arm (b) (`and your`) | the "waiting for CI, then your merge." row RED (retargeted per F8'', decision-challenges.md) |
| 5 | Drop cancel-arm (c) (`before your`) | the "waiting for CI before your merge" row RED |
| 6 | Arm (c) also matches `before running your` | the quoted #13614 ALLOW row RED (over-blocking) |

**Harness rows.** Suite mutation: a fixture helper that feeds the hook an empty closing -> every new BLOCK row must go red (the rows assert BLOCK, not "no error"); must-PASS non-canonical: "Paused: waiting on the merge queue to build the entry." -> ALLOW.

### Guard 4 — deploy-arm fast-path skipped final (item 12)

**Property.** On CI attempt 1, an exact candidate created at or after the CI run's start whose deploy was clean-skipped ends `find` with its own ARM line, without the window listing.

**Assembly.** Chokepoint: the fast-path loop in `evaluate()` of `plugins/soleur/scripts/deploy-arm.sh` (~line 344-354); Rule 3 below it is the slow-path twin.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop `C_CREATED >= ci_started_e` from the new condition | the created-before-CI row RED |
| 3 | New condition placed after the loop (only the first candidate checked) | a second-candidate-is-the-skipped-exact row RED |
| 4 | New condition drops the `ci_attempt == 1` guard (moved outside the fast-path `if`) | an attempt-2 exact+skipped row RED (it must reach the slow path: a `created=` window call is made) |

**Harness rows.** Suite mutation: the call counter stub not recording `created=` -> the no-window assertion must still distinguish by call count (4). Must-PASS non-canonical: exact+skipped with `CI=failure` -> final, `CI=failure` carried.

### Guard 5 — merge_group startup-failure probe (item 3)

**Property.** In `--event merge_group` mode the probe reports `hit` only when a required context is absent on the queue entry's head, the latest merge_group run of some workflow path at that head ended startup_failure, and nothing at that head is still running.

**Assembly.** Chokepoint: the event filter in the per-run loop of `required-absent-startup-failure.sh` (~line 95-110) and the head-sha read (headRefOid vs mergeQueueEntry.headCommit.oid), both selected by the one mode switch.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | merge_group mode reads `headRefOid` instead of the entry head | the entry-head row RED |
| 2 | merge_group mode still counts pull_request runs | the pull_request-startup-failure-in-merge_group-mode row RED |
| 3 | Second path: first path's latest run green, second path's latest run startup_failure | RED if the loop stops at the first path |
| 4 | A failed `mergeQueueEntry` read printed as `state=none reason=not-queued` | the GraphQL-failure row RED (must be `state=error`) |

**Harness rows.** Suite mutation: stub `gh` ignores `event` in argv -> the mode rows must fail. Must-PASS non-canonical: default mode (no flag) output byte-identical to today for every existing row.

### Guard 6 — standalone no-sync for a go-held green PR (item 6)

**Property.** The standalone `sync-pr-behind.sh <PR>` loop does not fetch, merge or push for a BEHIND, disarmed, green PR on a merge-queue base while that PR's branch carries a session-hold record.

**Assembly.** Chokepoint: the standalone loop's queue-wait arm in `sync-pr-behind.sh` (the caller of `queue_wait_eval` for the loop), extended with the second arm; `--step`, `--step --fence` and `--queue-wait` callers unchanged.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop the "green" test | a red-required-check + hold row RED (it must sync as today) |
| 2 | Put the new arm into `queue_wait_eval()` | a `--step` row with a hold RED (fence behavior must not change) |
| 3 | Drop the hold-record test | a green disarmed no-hold row RED (it must sync as today) |
| 4 | Second arm evaluated before the armed check (armed + hold) | the armed rows' existing `queue_wait` detail text changes: RED on the golden row |
| 5 | Treat an empty required set as green | the empty-required-set + hold row RED (it must sync as today) |

**Harness rows.** Suite mutation: the git-call log not captured -> the "no fetch/merge/push" assertion must fail. Must-PASS non-canonical: DIRTY + hold -> proceeds as today.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "split the 5.4k-char Phase 7 paragraph ... into one sentence per source line" [brief] | Phase 1 | mapped |
| 2 | "Pure line-break change, no word changes (verify with git diff --word-diff)" [brief] | Phase 1.2 | mapped |
| 3 | "drop the ship/SKILL.md sweep" [brief] | Not edited list | mapped |
| 4 | "ship-phase-7-poll-fixtures, arm-check-sites, ci-head-verdict, admin-merge-ready-wiring, concurrent-ship and the skill body budget lint must pass before and after" [brief] | Phase 0.2, 1.3 | mapped |
| 5 | "every grep anchor must stay within one line after the split" [brief] | Phase 1.3, Measurements | mapped |
| 6 | "The 12 in-PR items of 13 retrospective proposals" [brief] | Phases 2-4.6 (items 1-12) | mapped |
| 7 | "Item 5 fixes #8348 (Closes #8348 ...)" [brief] | Phase 4 | mapped |
| 8 | "Follow-ups already filed as issues #13714 ... and #13715 ..., not in this PR" [brief] | Cut List | descoped — justification: operator brief places them out of this PR |
| 9 | "every `gh pr merge` (including --auto arming) and `gh pr ready` needs the operator's own typed go" [brief] | `## Operator Holds` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Phases 1-4.6 | "go on the 13 proposals as amended in the same PR as 13602" | asked |
| ci-run-diagnosis.md bullet replacement (#13673 fold-in) | — | inferred — justification: the #8348 fix makes the five-step workaround false; leaving it would instruct a rebase for a red that is now real (`cq-ref-removal-sweep-cleanup-closures` class) |
| ADR-<N> | — | inferred — justification: soleur:plan Phase 2.10 (architecture decision is a plan deliverable) and CTO ruling F4: the hook adds a trust mechanism next to ADR-289's rejected Option E |
| one-shot `record_hold` writer sentence | — | inferred — justification: amendment 10 requires the record be "written the moment the owner states the merge rule"; one-shot is where a brief's HOLDS line enters |

### Split Assessment

- Subsystems touched: 5 — `plugins/soleur/`, `apps/web-platform/scripts/`, `scripts/`, `.claude/hooks/`, `AGENTS.rules.md`
- Planned files: ~33 | Estimated changed lines: ~900
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines — exceeded
- Recommendation: single PR — the operator's go names one PR ("in the same PR as 13602"); scope is operator-owned. Commits stay one per item so review can read them separately.

## Operator Holds

- Hold: Operator-authorizes: every `gh pr merge` on PR #13709, including `--auto` arming — stop and show the exact command; run only after the operator's own typed go naming that command.
- Hold: Operator-authorizes: `gh pr ready 13709` — same rule.

## Acceptance Criteria

- AC1 `git diff --word-diff=porcelain origin/main...HEAD -- plugins/soleur/skills/merge-pr/SKILL.md` contains no line starting `+` or `-` other than the `+++`/`---` headers; `git diff --numstat origin/main...HEAD` for that file reads 15 added, 1 deleted.
- AC2 The paragraph's 15 lines rejoined with single spaces equal the original line byte-for-byte (script assertion, output in measurements.md).
- AC3 The Phase 0.2 suites report the same pass counts before and after Phase 1, and all pass on the combined tree.
- AC4 `grep -c 'Run every command in the foreground with `timeout`. Never use Monitor or run_in_background. Do not end your turn until you have each exit code.' plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` prints 1, and `git grep -cF -- '<that clause>' -- plugins/soleur/skills/one-shot plugins/soleur/skills/work` prints nothing and exits 1 (linked, not copied); both files link `risk-tier-and-fix-rounds.md`.
- AC5 risk-tier-and-fix-rounds.md carries the row-selected-run floor bullet adjacent to the "suite green covers only the files it was given" bullet, naming `GUARD_FAST_COUNT=1` as an example.
- AC6 operator-constraints.md names the three exceptions (pre-ready guards, count-only floor checks, syntax checks) and the no-retry rule; `git diff origin/main...HEAD -- plugins/soleur/skills/ship/SKILL.md` is empty.
- AC7 `required-absent-startup-failure.sh --help` names `--event merge_group`; the new rows pass; MIN_VERDICTS raised by exactly the rows added; existing default-mode rows unchanged.
- AC8 rename-guard: TS-9 exit 1, TS-14 exit 0, TS-15 exit 0 (or a printed SKIP when objects are absent, not counted), TS-16 exit 0 with remerge and exit 1 against the pre-change guard (both runs in measurements.md), fake git 2.35 exit 2, octopus exit 2, missing parent exit 2; the real replay run in measurements.md shows exit 0.
- AC9 sync-pr-behind standalone rows per Guard 6 pass; `--step` / `--queue-wait` row outputs unchanged; the exact row-count pin updated.
- AC10 go.md: the lease row in go-session-gates.test.sh passes with the acquire ordered before `cleanup-merged`; the three resolver copies remain byte-identical (the suite's existing pin); `eval-go-verdict.json` exists with `"accept": true`, and session-state.md records its path.
- AC11 postmerge/SKILL.md: Phase 1 acquires and Phase 7 releases the lease and runs `clear_hold`; `## Notes` carries the repo-root Sharp edge bullet.
- AC12 unkept-promise rows per Guard 3 pass; MIN_INVOCATIONS / MIN_SUT_RUNS moved by the exact count.
- AC13 pre-merge-rebase rows per Guard 2 pass in all three hook suites; the refusal text is byte-exact "session hold: ask the owner for a typed go naming this exact command."
- AC14 operator-holds.md section 2 (exit-2 row/paragraph) states the session-hold record is read when the plan cannot be read and that holds are never read from conversation or a compaction summary.
- AC15 deploy-arm rows per Guard 4 pass; the mutation row is KILLED; MIN_CASES moved by the exact count.
- AC16 AGENTS.rules.md: `hr-menu-option-ack-not-prod-write-auth` id unchanged, "never hook-gated" gone, body <= 600 B, `lint-agents-rule-budget.py` exit 0, and the change is in a commit touching only that file.
- AC17 The new ADR (highest across origin/main and every fetched remote ref, + 1) exists with Considered Options naming ADR-289 Option E and ADR-249 Option D and the hijack residual; `c4-count-parity.test.sh` green.
- AC18 ci-run-diagnosis.md no longer contains `git rebase --no-autostash <newest>^2`, `git cherry`, `grep -qxF`, or either "report the red" step of the old bullet (CTO R3: all three #13673 P3s gone); PR body has `Closes #13602`, `Closes #8348`, `Closes #13673`.
- AC19 `python3 scripts/lint-guard-contract.py knowledge-base/project/plans/2026-12-08-chore-merge-pr-phase7-paragraph-line-split-plan.md` exit 0.
- AC20 No new line longer than 1,200 characters is added to any `*.md` file in this diff (`git diff -U0 origin/main...HEAD -- '*.md' ':!knowledge-base/project/plans' ':!knowledge-base/project/specs' | grep '^+[^+]' | awk 'length > 1201'` prints nothing; the plan and spec files are excluded because this plan's own phase lines exceed the limit).

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings 2026-12-05 (split scope) and 2026-12-08 (13 amendments) bind the design; the 2026-12-08 planning forks F1-F10 (F8 superseded by F8') were ruled by the CTO agent and are recorded in decision-challenges.md. Product/UX: NONE (no UI surface; orchestration, hooks, scripts and docs only). Legal, marketing, finance, sales, support, operations: no implications (no data processing, no vendor, no spend, no user-facing copy).

## Test Scenarios

The row lists in Phases 1, 3.1-3.6 and 4.1 are the single source of test scenarios; each Guard's mutation matrix names only rows those lists write, and the ACs point to them. Execution order inside Phase 3: 3.6 (session-state.sh `record_hold`/`read_hold`/`clear_hold` and the hook) lands before 3.2, which reads `read_hold`.

## Sharp Edges

- The split script must skip `. ` inside code spans; the paragraph contains code spans with periods (`ship/SKILL.md`, `${CLAUDE_PLUGIN_ROOT}`), and a naive split breaks inside them.
- Never push a fix for an anchor by rejoining lines: the CTO ruling makes the anchor narrow, not the line long.
- The session-hold arm must not change any existing pre-merge-rebase row: it runs only when a record exists, and the suites' current fixtures write none.
- The rename-guard replay row (TS-15) reads a commit no remote ref contains, so it is absent in every CI checkout: it must print SKIP, never PASS, and never count toward the floor; TS-16 carries the regression protection.
- Raising a floor literal by more or less than the assertions added hides a dropped row; move each floor by the exact count and say the count in the commit message.
- AGENTS.rules.md body edit has 2 bytes of headroom today; measure with `wc -c` on the line before committing.
