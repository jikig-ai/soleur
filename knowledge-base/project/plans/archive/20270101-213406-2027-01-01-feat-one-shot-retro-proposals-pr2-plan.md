---
title: "feat: implement 11 approved retrospective proposals (PR 2)"
type: feat
date: 2027-01-01
slug: feat-one-shot-retro-proposals-pr2
branch: feat-one-shot-retro-proposals-pr2
brand_survival_threshold: none
---

# Implement 11 Approved Retrospective Proposals (PR 2)

## Enhancement Summary

**Deepened on:** 2027-01-01
**Sections enhanced:** Overview, Research Insights, Proposed Solution (Proposals 1, 2, 4, 5, 6, 7, 8, 9, 10, 11), Guard Contract, Acceptance Criteria, Test Scenarios, and `tasks.md`
**Research agents used:** `soleur:engineering:cto` (T1, T2, T3 rulings), Deepen Plan Guard Parity Reviewer (Pass A — verify-the-negative & test-pin audit), Deepen Plan Scripts and Probes Reviewer (Pass B — verify-the-negative & linter audit)

### Key Improvements
1. **Closed 10 CI-breaking linter/test-pin traps pre-implementation:**
   - **P1 (`arm-check-sites.test.sh` A1):** Removed literal `` `gh pr merge --auto` `` from Proposal 1 prose in `merge-queue-dequeue.md`.
   - **P2 (`pre-push-ratchet-lane.sh` & `preflight-check10-suite-integrity.test.sh`):** Replaced incomplete regex with all 4 exact `SUITES` paths, mandated pure bash `case` (zero `grep `) inside `check10_manifest_reason()` to preserve Arm 26 L27 (`LANE_NG -eq 6`), pinned `MEMBER_FILES` exclusion at line 1148–1157, and avoided `guard-vacuity-floor.test.sh` `FLOOR_OPENER_RE` (`[[ "$cases" -ne 2 ]]` for `--manifest-only`).
   - **P4 (`fullsuite-merge-gate.test.ts`):** Corrected stdout token assertion from `remedy=` to `remedy:` (`common.sh:380-384`), mandated `gitFixtureEnv`/`gitFixture` (`fixture-env-adoption.test.sh`), and corrected manifest floor from `343` to `347` (manifest currently has 346 lines).
   - **P5 (`ci-run-diagnosis.md` & `vitest-related.sh`):** Removed `--token-only` from `ci-run-diagnosis.md` (`T19h` `WANT_CALLERS19` closed set), fixed `vitest-related.sh` relative path depth (`../../scripts/lib/test-contention.sh` *after* `cd "$(dirname "$0")/.."` = `../../../` from script dir), and kept `tc_preamble` at column 0 in `scripts/test-all.sh`.
   - **P6 (`merge-queue-jump.sh`, `merge-queue-jump.test.sh`, `queue-mode.md`):** Omitted literal `knowledge-base/` prefix from executable `die` text (avoiding 3-suite `test-affected-kb-consumers.test.sh` Rows 2/b1 failure), specified default green `rules/branches` + dynamic-SHA `check-runs` stubs for 7 existing tests, enforced `lint-shell-capture-exit.py` (`rc=0; resp="$(...)" || rc=$?`), and avoided `plugin-root-anchoring.test.ts` R2 in `queue-mode.md`.
   - **P7 (`deploy-window-start.sh`, `claude-5-6-watch-14844.sh`):** Banned top-level `set -e` in sourced `deploy-window-start.sh` (protects `claude-5-6-watch-14844.sh:25`), mandated prologue xtrace refusal (`lint-shell-trace-credential-refusal.py:209`), added lowercase SHA normalization (`deploy-arm.sh:74` `is_sha`), added mutual `GH_TOKEN`/vendor secret isolation in `claude-5-6-watch-14844.sh`, and enumerated `claude-5-6-watch-14844.test.sh` updates (`check()`, `:152`, floor `63`).
   - **P9/P10 (`ready-run-wait.md`, `ready-ratchet-lane-fence.test.sh`):** Pinned 2-space indent (`G-W1`), preserved `(cd "$(git rev-parse --show-toplevel)" && ...)` (`DYNAMIC_PREFIX_RES[1]`), and preserved `'ci.y''ml'` split convention in `ready-ratchet-lane-fence.test.sh`.

### New Considerations Discovered
- `scripts/test-all.sh` has column-0 `^tc_preamble` patch anchors in sibling tests (`test-all-killed-classification.test.sh`, `test-all-runtime-ceiling.test.sh`); `tc_high_load_advisory` must be placed on its own line *after* `tc_preamble`.
- `scripts/lint-followthrough-varq-ban.sh` Rule 3 verifies sourced paths against `git ls-files`, so `scripts/lib/deploy-window-start.sh` must be staged (`git add`) before running that lint locally.
- `plugins/soleur/skills/one-shot/references/operator-constraints.md:19` (last sentence of item 5, unpinned by `T21`) still states the token ends at `ship` Phase 6.45 archival; updating that sentence keeps docs aligned with Proposal 5.

## Stack Skills

- `soleur:typescript-node`
- `soleur:nextjs-react` (`stack=nextjs`; `dirs=apps/web-platform`)

## Overview

This plan implements 11 operator-approved retrospective proposals (batched into cohesive PR 2, draft PR #15123) harvested from recent shipping, review, and deployment incidents across PRs `#14990`, `#14839`, `#14958`, and `#15081`. Each proposal closes a concrete operational failure mode in our skill workflows, pre-ready / pre-push guards, merge-queue jump tooling, follow-through verification windows, or institutional learnings:

1. **14990-01** — Finish every unapproved local step (merge `origin/main`, resolve conflicts, review, checks) before asking to re-queue on a second dequeue (`plugins/soleur/skills/ship/references/merge-queue-dequeue.md`).
2. **14990-03** — Run Check 10 test-name manifest integrity (`--manifest-only`) in the pre-push / ready ratchet lane (`scripts/pre-push-ratchet-lane.sh`, `plugins/soleur/test/preflight-check10-suite-integrity.test.sh`, `scripts/pre-push-ratchet-lane.test.sh`).
3. **14990-07** — Record the institutional learning on truncating a file by opening it for writing before reading it (`knowledge-base/project/learnings/2026-12-31-opening-a-file-for-writing-emptied-it-before-my-script-read-it.md`).
4. **14990-08** — Show both stdout and stderr (first 400 chars) when `--self-check` exits non-zero in `plugins/soleur/test/fullsuite-merge-gate.test.ts`, add a fixture test exercising an unmerged index, and update Check 10 manifest/floors.
5. **14839-08** — Preserve `ci-is-the-gate` across spec archival in `plugins/soleur/skills/ship/scripts/battery-owed.sh`, remind post-ready fix steps in ship references not to run the full local suite under rely-on-CI, and emit a non-blocking stdout high-load advisory in `scripts/test-all.sh` and `apps/web-platform/scripts/vitest-related.sh` via `scripts/lib/test-contention.sh`.
6. **14839-09** — Harden `scripts/merge-queue-jump.sh` to refuse already-queued PRs upfront, surface sanitized GitHub GraphQL error text, refuse when any required check on HEAD is not green, and document jumping-when-joining for urgent fixes in `knowledge-base/engineering/operations/runbooks/merge-queue-jump.md` and `plugins/soleur/skills/ship/references/queue-mode.md`.
7. **14839-10** — Add a fail-closed shared helper `scripts/lib/deploy-window-start.sh` returning `verify-peer-deploy`'s completion epoch for a commit SHA, wire `plugins/soleur/skills/ship/references/followthrough-stub-template.sh`, update the two active `merge + 2700` follow-through scripts (`claude-5-6-watch-14844.sh` via helper + `#14844` `secrets=GH_TOKEN` edit; `anthropic-double-bill-8611.sh` via verified historical epoch `1790205257`), and add unit tests.
8. **14958-02** — Require running the affected link test (`scripts/test-affected-kb-consumers.test.sh` or `apps/web-platform/test/plugin-root-anchoring.test.ts`) locally when a review fix edits a link or path in a markdown file (`plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`).
9. **15081-02** — Add `plugins/soleur/test/harness-parity-tree.test.ts` (component-name census) to the pre-ready `ready-repo-guards` block in `plugins/soleur/skills/ship/references/ready-run-wait.md` and narrow/extend `plugins/soleur/test/ready-ratchet-lane-fence.test.sh`.
10. **15081-03** — Require waiting for the current commit's draft CI run to finish and reading every red job except `test` before marking a PR ready in `plugins/soleur/skills/ship/references/ready-run-wait.md`, pinned in `plugins/soleur/test/ready-ratchet-lane-fence.test.sh`.
11. **15081-04** — Document the `workflow_dispatch` manual CI run workaround for full CI on a draft PR (referencing open issue `#13715`) in `plugins/soleur/skills/one-shot/references/operator-constraints.md` without disturbing `ship-battery-owed.test.sh` `T19h`/`T21` pins.

## Research Insights

### Premise Validation (Phase 0.6)

All external premises, issue states, PR numbers, and target files were verified live against `origin/main` on 2027-01-01:

- **Issue `#13715`:** Verified `OPEN` (`"ci: label-gated full battery on a draft PR when 'rely on CI' is recorded"`). `.github/workflows/ci.yml` already declares `workflow_dispatch:` (line 36) and scopes `draft-light:` to `if: github.event_name == 'pull_request'` (line 312), confirming a manual `gh workflow run ci.yml --ref <branch>` runs the full battery on a draft PR today. `plugins/soleur/scripts/ci-head-verdict.sh:304,309` filters `.event == "pull_request"`, confirming a manual `workflow_dispatch` run does not count as the `ready_for_review` deciding run.
- **Cited PRs:** `#14990`, `#14839`, `#14958`, `#15081`, `#14654`, `#14582`, `#8611` all verified `MERGED`.
- **Open follow-through issues (14839-10):** Live audit of all 52 unique scripts referenced by OPEN `follow-through` issues confirmed **exactly 2** active scripts still compute `+ 2700` (commit time + 45 min):
  - `scripts/followthroughs/claude-5-6-watch-14844.sh:68` (open issue `#14844`, `#14839` merge SHA `e4d0d790a68fef2f451419944a780c4c27070696`, merged `2026-12-29T17:09:55Z`, `deploy-arm.sh find` returns `ARM=52587683786 DEPLOY=success`, `verify-peer-deploy` `completed_at=2026-12-29T19:07:29Z` = `1798571249` — 72 minutes after `merge + 2700`).
  - `scripts/followthroughs/anthropic-double-bill-8611.sh:77` (open issue `#8635`, `#8611` merge SHA `afaec5d6e53f6f32fb1a87c4cd6d191c43a82baa`, merged `2026-09-23T22:21:04Z` — 100 days old; Actions logs purged after 90 days and runs `35930094408`/`35930329576` predate `verify-peer-deploy`; last `deploy` job completed at `2026-09-23T23:14:17Z` = `1790205257`, 8 minutes after `merge + 2700`).
- **Sweeper secret forwarding:** Verified `.github/workflows/scheduled-followthrough-sweeper.yml:45,117` already binds `GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}` in `env:` with `actions: read`, and `scripts/sweep-followthroughs.sh:159-185` forwards only env vars declared in the issue directive's `secrets=` clause (`#14844` currently omits `GH_TOKEN`).
- **Skill byte-ceiling headroom (`plugins/soleur/test/skill-body-budget.json`):** `ship/SKILL.md` is at 273,829 / 273,955 bytes (126 B free; 50 B safety rule leaves 76 B) and `review/SKILL.md` is at 475,826 / 475,921 bytes (95 B free). Therefore **no prose is added to `ship/SKILL.md` or `review/SKILL.md`**; all ship/review guidance lands in reference files (`ci-run-diagnosis.md`, `queue-mode.md`, `merge-queue-dequeue.md`, `ready-run-wait.md`, `risk-tier-and-fix-rounds.md`) which are not byte-budgeted.
- **Guard pins & test invariants verified on `origin/main`:**
  - `scripts/test-all-capacity-signal.test.sh:736-771` (`AC9`) pins `tc_preamble()` output byte-identical to commit `45ea9f7e9`; `:1155-1156` pins `_TC_STUBBED_FNS` set equality against `scripts/test-all.sh:1065-1080`; floor `MIN_CASES=73` (`:1309`).
  - `plugins/soleur/test/ship-battery-owed.test.sh:1617-1631` (`T19h`) asserts 0 matches for `gate-or-skip|--token-only|ci-is-the-gate` in `scripts/test-all.sh` and enforces a CLOSED set `WANT_CALLERS19` over `plugins/soleur/skills` matching `gate-or-skip|--token-only`; `T21` (`:1778-1808`) pins `^5\. ` (`operator-constraints.md:19`) and `'No printed line means it did not take effect.'`; floor `print_results 528` (`:1979`).
  - `plugins/soleur/test/arm-check-sites.test.sh:39,206,303-310` scans BOTH `merge-queue-dequeue.md` (`A1`: rejects any `gh pr merge ... --auto` span without `--match-head-commit "${H:?`) and `scripts/merge-queue-jump.sh` (`A5`: bans `gh pr merge ... --auto` and preserves the exact not-armed `die` line referencing `review-evidence-comment.md#arm-check`).
  - `plugins/soleur/test/ready-ratchet-lane-fence.test.sh:788-799,1092` pins `G-A1` (`! grep -qF 'plugins/soleur/test/' "$R/nc"`), `G-W1` (2-space indent on `ready-repo-guards`), and `FLOOR=223`; uses `'ci.y''ml'` split at `:96` to avoid workflow-consumer false positives.
  - `scripts/pre-push-ratchet-lane.test.sh` Arm 16 (`:2123-2232`) checks `LANE_MEMBERS` bidirectionally against `EXPECTED`; Arm 26 L14 (`:2989-3007`) tests every conditional member skips with `reason=no-trigger`; Arm 26 L27 (`:3030-3052`) pins exact `grep ` count (`LANE_NG -eq 6`) between `pipe_guard_reason()` and `# __MERGE_BLOCK_BEGIN__`; floor `MIN_ASSERTED=386` (`:4850`).
  - `scripts/pre-push-ratchet-lane.sh:1148-1157` (`MEMBER_FILES`, consumed `:1542`) deduplicates branch-tier suites matching `*/*.test.sh` — `check10-manifest` MUST be excluded from `MEMBER_FILES`.
  - `plugins/soleur/test/preflight-check10-suite-integrity.test.sh:33-38,66-68,883` defines `SUITES` (4 files), `MIN_TESTS=449`, `MIN_ASSERTIONS=2446` (runtime bun `expect() calls` count), `MIN_MANIFEST_LINES=342` (actual manifest currently has 346 lines), and `MIN_CHECKS=38`; `scripts/guard-vacuity-floor.test.sh:189,1569` restricts new `if [[ ... -lt ... ]]` floor openers.
  - `scripts/test-all.sh:108` includes `'scripts/lib/*.test.sh'` in `SUITE_GLOBS`, so `scripts/lib/deploy-window-start.test.sh` is automatically discovered and non-orphan.
  - `knowledge-base/INDEX.md` is untracked (`git ls-files` empty); new learning notes do not touch an index file.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List (discrete observable outcomes):**
1. A second dequeue does not ask the operator to re-queue until all unapproved local prep (merge `origin/main`, resolve conflicts, review, checks) is finished and reported cleanly.
2. Editing any of the 4 Check 10 test suites, `check10-test-manifest.txt`, or `preflight-check10-suite-integrity.test.sh` runs Section 1b manifest verification inside the pre-push / ready ratchet lane before push/ready.
3. The write-before-read truncation mistake is captured as a searchable learning linked to section 5 of the existing failure-pattern catalog.
4. When `affected-tests.sh --self-check` exits non-zero, `fullsuite-merge-gate.test.ts` prints the diagnostic reason from combined stdout+stderr (400 chars), proven by an unmerged-index fixture test.
5. `ci-is-the-gate` survives `specs/<branch>/` archival; post-ready fix instructions do not tell agents to re-run the full local suite under rely-on-CI; busy hosts print a visible stdout advisory when starting local test runners.
6. `merge-queue-jump.sh` refuses already-queued PRs and non-green required checks before prompting/mutating, surfaces sanitized GitHub error messages, and runbook/ship docs advise jumping when joining for urgent fixes.
7. Post-deploy follow-through windows start at `verify-peer-deploy`'s verified completion timestamp (failing closed on pending/error), stub template teaches the helper, and active `merge + 2700` probes are updated cleanly without breaking 100-day-old `#8635`.
8. Review fix-round instructions require running the affected link test locally whenever a fix edits a markdown link or path.
9. `harness-parity-tree.test.ts` runs in the pre-ready `ready-repo-guards` block and is pinned against drift.
10. Pre-ready instructions require waiting for the current head's draft CI run to finish and reading every red job except `test`, pinned against drift.
11. `operator-constraints.md` documents the `gh workflow run ci.yml --ref <branch>` manual full-CI option on draft PRs while pointing to open `#13715`.

**Cut List (mechanisms cut before design):**
- *Adding prose directly to `ship/SKILL.md` or `review/SKILL.md`* → property 5/6 → covered by their already-loaded reference files (`ci-run-diagnosis.md`, `queue-mode.md`), avoiding the 50 B skill body-budget ceiling breach (`plugins/soleur/test/skill-body-budget.json`).
- *Wiring `scripts/followthroughs/anthropic-double-bill-8611.sh` (`#8635`) to `deploy-window-start.sh`* → property 7 → cut per CTO ruling T3 after live inspection proved `#8611`'s 100-day-old Actions logs are purged and predated `verify-peer-deploy`; replaced by verified historical constant `1790205257`.
- *Modifying `.github/workflows/scheduled-followthrough-sweeper.yml` to ambiently pass `GH_TOKEN`* → property 7 → cut per CTO ruling T3; workflow already binds `GH_TOKEN` in `env:` and forwards it when declared in an issue's `secrets=` clause.
- *Calling `plugins/soleur/scripts/admin-merge-ready.sh` from `scripts/merge-queue-jump.sh`* → property 6 → cut per CTO ruling T2 because `admin-merge-ready.sh:317` refuses `.github/workflows/` edits (`UNTRUSTED-CI`), which a merge-queue jump must still allow.

### Open Code-Review Overlap (Phase 1.7.5)

Checked `gh issue list --label code-review --state open --limit 200` against all 30 planned files:

- **#14072** (`chore: workflow-consumer selector and lane ready flow, P3 residuals from the PR #13966 escalated review`) — touches `scripts/pre-push-ratchet-lane.sh` and `plugins/soleur/skills/ship/references/ready-run-wait.md`. **Disposition: Acknowledge** — #14072 tracks P3 residuals specific to the workflow-consumer selector; PR 2 makes isolated, orthogonal additions (`check10-manifest` lane member, `harness-parity-tree.test.ts` census line, and draft-run wait bullet). Remains open for its own cleanup cycle.
- **#7942** (`Two mutation batteries in plugins/soleur/test/ are named *.mutation.sh and run in no gate`) — touches `plugins/soleur/test/preflight-check10-suite-integrity.test.sh`. **Disposition: Acknowledge** — #7942 tracks `*.mutation.sh` orphan naming across test gates; PR 2 only adds `--manifest-only` mode and updates Check 10 numeric floors for the new test in `fullsuite-merge-gate.test.ts`. Remains open.
- **#15068** (`docs(infra): five P3 follow-ups on the per-host tunnel verify runbook rows and parity test (#12868 PR 2)`) — touches `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`. **Disposition: Acknowledge** — #15068 tracks infra tunnel runbook P3 items; PR 2 adds only the link-test-on-review-fix rule to `risk-tier-and-fix-rounds.md`. Remains open.

### Technical Rulings Applied

All three technical forks were routed to `soleur:engineering:cto` and persisted in `knowledge-base/project/specs/feat-one-shot-retro-proposals-pr2/decision-challenges.md`:

- **T1 (14839-08 item 3):** `tc_high_load_advisory` in `scripts/lib/test-contention.sh`, default multiplier `1` (`TC_LOAD_WARN_MULT`, shape-asserted), non-blocking stdout line, called from `scripts/test-all.sh` (post-`tc_preamble`, wired in `_TC_STUBBED_FNS` + fallback stubs) and `apps/web-platform/scripts/vitest-related.sh`, skipped in CI/enumerate, avoiding T19h tokens.
- **T2 (14839-09):** `scripts/merge-queue-jump.sh` refuses before confirmation (and re-checks post-confirm on head move) when any required check on HEAD is not green (`FAILED`/`PENDING`/`ABSENT`), refuses upfront on `isInMergeQueue == true` after the A5-pinned not-armed `die`, replaces `inqueue-happy` with `inqueue-refuse`, and surfaces sanitized GraphQL error text (`2>&1`, no `--jq`, `.errors[].message` or raw fallback through `tr '\n' ' ' | LC_ALL=C tr -d '[:cntrl:]' | cut -c1-300`).
- **T3 (14839-10):** `scripts/lib/deploy-window-start.sh` (`deploy_window_start_epoch <40-hex-sha>`) wrapping `deploy-arm.sh find` + `verify-peer-deploy` `completed`+`success` `completed_at` (rc 0/2/3, never guessing); `#14844` wired to helper + live `#14844` issue `secrets=GH_TOKEN` edit before merge; `#8635` pinned to verified `1790205257` with `FT8611_DEPLOY_END_EPOCH` seam; sweeper allowlist unchanged.

## Proposed Solution

### Proposal 1 (14990-01): Finish unapproved steps before asking to re-queue
- **Target:** `plugins/soleur/skills/ship/references/merge-queue-dequeue.md` ("Recover (agent-run, ONE re-enqueue)", step 4, line 27).
- **Change:** Expand step 4 so that before stopping and asking the operator whether to re-queue on a second dequeue (especially `merge_conflict` or a fixable failure), the agent finishes every step that does not require operator approval:
  1. Merge `origin/main` locally and resolve any conflicts (or apply the local fix), commit, and run required local checks / `soleur:review` on the merge or fix.
  2. Push the updated branch head (PR is dequeued, not in the queue, so pushing is safe and allowed) and verify the PR is clean against `main` (`queue-ahead-conflicts.sh` read-only check).
  3. Stop right before re-arming (do not run the arm check or re-arm auto-merge) and report to the operator with: the failing run URL (or for `merge_conflict`, the PR that merged first and the conflicting files), what local prep/review already completed on the new head, and a single crisp question asking whether to re-arm/re-queue. Do not loop or re-arm without operator go-ahead.
- **Linter guard (deepen-plan catch):** NEVER write `gh pr merge ... --auto` in `merge-queue-dequeue.md` prose or backticks — `plugins/soleur/test/arm-check-sites.test.sh:39,206` (`A1`) scans `merge-queue-dequeue.md` and fails any `gh pr merge ... --auto` span lacking `--match-head-commit "${H:?`. Also keep all links to sibling Read-surface references anchored with `${CLAUDE_PLUGIN_ROOT}/skills/ship/references/...` (`plugin-root-anchoring.test.ts` `W4b`).

### Proposal 2 (14990-03): Check 10 test names in the ready ratchet lane
- **Targets:**
  - `plugins/soleur/test/preflight-check10-suite-integrity.test.sh`
  - `scripts/pre-push-ratchet-lane.sh`
  - `scripts/pre-push-ratchet-lane.test.sh`
- **Design:**
  - **In `plugins/soleur/test/preflight-check10-suite-integrity.test.sh`:**
    - Add a top-of-file CLI flag loop accepting `--manifest-only` (rejecting any unrecognized flag with exit `2`).
    - Under `--manifest-only`, execute **only** Section 1b (`:486-556`, manifest vs declared test names across all 4 `SUITES` + `MIN_MANIFEST_LINES` + non-vacuity check) with zero `bun` invocation, finishing in ~1–2 s.
    - **Vacuity-floor guard (`scripts/guard-vacuity-floor.test.sh:189`):** Do NOT add a second `if [[ "$cases" -lt ... ]]` floor opener (triggers `FLOOR_OPENER_RE` against `MAX_CONSTRUCTION_FAILURES=17`). For `--manifest-only`'s early exit after Section 1b, assert `[[ "$cases" -eq 2 ]]` (using `-eq`/`-ne`, not `-lt`) and exit `1` if `fail > 0` or `cases != 2`, else exit `0`. Keep full-run mode's `MIN_CHECKS=38` intact.
  - **In `scripts/pre-push-ratchet-lane.sh`:**
    - Register `check10-manifest|conditional|bash plugins/soleur/test/preflight-check10-suite-integrity.test.sh --manifest-only` inside `# __LANE_MEMBERS_BEGIN__ .. # __LANE_MEMBERS_END__` (`:231-251`).
    - Add `check10_manifest_reason()` using **pure bash `case "$p" in`** over `$BRANCH_ALL` (ZERO `grep ` calls — preserves Arm 26 L27's `LANE_NG -eq 6` pin at `scripts/pre-push-ratchet-lane.test.sh:3030-3052`!), returning `no-merge-base` when `[[ -z "$BASE" ]]` (matching `workflow_reason()` at `:862-870`) and matching ALL 6 Check 10 paths verbatim:
      - `plugins/soleur/test/preflight-discoverability-test.test.ts`
      - `plugins/soleur/test/observability-schema-parity.test.ts`
      - `plugins/soleur/test/fullsuite-merge-gate.test.ts`
      - `plugins/soleur/test/preflight-founder-check.test.ts`
      - `plugins/soleur/test/fixtures/check10-test-manifest.txt`
      - `plugins/soleur/test/preflight-check10-suite-integrity.test.sh`
    - Wire `check10-manifest) check10_manifest_reason; return $? ;;` inside `conditional_reason()` (`:881-889`) so non-triggering diffs emit `verdict=SKIP seconds=0 reason=no-trigger` (Arm 26 L14).
    - **Critical `MEMBER_FILES` dedup exclusion (`scripts/pre-push-ratchet-lane.sh:1148-1157`):** Skip adding `check10-manifest`'s script path to `MEMBER_FILES` (`[[ "$_mname" == check10-manifest ]] && continue`) so editing `plugins/soleur/test/preflight-check10-suite-integrity.test.sh` still runs its full branch-tier suite (never suppressed with `reason=in-member-table` at `:1542`).
  - **In `scripts/pre-push-ratchet-lane.test.sh`:**
    - Register `check10-manifest` in Arm 16's `EXPECTED` table (`:2139-2157`) with `probe:plugins/soleur/test/preflight-check10-suite-integrity.test.sh`.
    - Add rows proving: (a) source parity between `check10_manifest_reason()` and `SUITES` in `preflight-check10-suite-integrity.test.sh` (mirroring Arm 26 L15 at `:3010-3020`); (b) editing any Check 10 suite selects `check10-manifest`; (c) editing an unrelated file skips `check10-manifest` with `reason=no-trigger`; (d) editing `preflight-check10-suite-integrity.test.sh` is NOT suppressed from branch-tier execution by `MEMBER_FILES`; (e) `--manifest-only` fails RED on a planted test-name drift without calling `bun`.
    - Bump `MIN_ASSERTED` (`:4850`, currently `386`) to the exact new assertion count.

### Proposal 3 (14990-07): Institutional learning — opening a file for writing emptied it
- **Target (new file):** `knowledge-base/project/learnings/2026-12-31-opening-a-file-for-writing-emptied-it-before-my-script-read-it.md`
- **Design:**
  - Frontmatter matching repo convention:
    ```yaml
    ---
    title: "Opening a file for writing emptied it before my script read it"
    date: 2026-12-31
    category: workflow-issues
    tags: [python, merge-conflict, scripted-edit]
    pr: 14990
    ---
    ```
  - Concise, plain-English body covering:
    - **Symptom & Root Cause:** A conflict-resolution Python script opened the target file with `open(path, "w")` (same class as shell `cmd > file`) before reading its contents, truncating the file to 0 bytes before any parse/merge step could read it.
    - **Fix / Rule of Thumb:** Read the entire input into memory (or a separate read handle) BEFORE opening any write handle; prefer atomic temp-file + `os.replace` (`mv`) rather than in-place `"w"` truncation; after scripted edits on a tracked file, check `git diff --stat` and file line count before committing.
    - **Related:** Relative link to section 5 (`### 5. The \`>\` in \`cmd > file\` truncates before \`cmd\` runs`, line 93) of [`./2026-09-20-every-instrument-that-answered-instead-of-failing.md`](../2026-09-20-every-instrument-that-answered-instead-of-failing.md#5-the--in-cmd--file-truncates-before-cmd-runs).

### Proposal 4 (14990-08): Self-check failure shows the reason
- **Targets:**
  - `plugins/soleur/test/fullsuite-merge-gate.test.ts`
  - `plugins/soleur/test/fixtures/check10-test-manifest.txt`
  - `plugins/soleur/test/preflight-check10-suite-integrity.test.sh`
- **Design:**
  - Extract a small pure helper `formatSelfCheckExitFailure(status: number | null, stdout: string, stderr: string): string` in `plugins/soleur/test/fullsuite-merge-gate.test.ts` that combines `stdout` and `stderr` (trimmed, joined cleanly) and slices to 400 chars: `` `--self-check exited ${status}: ${combined.slice(0, 400)}` ``.
  - Use `formatSelfCheckExitFailure(r.status, r.stdout ?? "", r.stderr ?? "")` inside the existing test `"the gate script exists and answers --self-check inside its 15s bound"` (`:432-446`, keeping the test name verbatim).
  - Add a new test inside the same `describe("DISPATCH ...")` block: `"--self-check exit failure message includes stdout reason on unmerged index"` that:
    1. Creates an isolated scratch git repo (at least 2 levels below `/`, no `:` in path) using `gitFixtureEnv` / `gitFixture` from `plugins/soleur/test/lib/git-fixture-env.ts` (`:98,162` — **mandatory** per `fixture-env-adoption.test.sh`!) and stages a real unmerged index entry (e.g. a genuine conflicting merge or stage 1/2/3 index entry verified via `git ls-files -u`).
    2. Runs `bash plugins/soleur/scripts/affected-tests.sh --self-check` with `cwd` set to the scratch repo and `env: gitFixtureEnv(dir)`.
    3. Asserts `r.status !== 0` (actually `4`), formats with `formatSelfCheckExitFailure(r.status, r.stdout ?? "", r.stderr ?? "")`, and asserts the formatted message contains **`reason=unmerged-index`** and **`remedy:`** (colon, verified exact output at `plugins/soleur/scripts/lib/affected-tests/common.sh:380-384`; stderr is empty).
  - Add the new test name in `LC_ALL=C` sorted order to `plugins/soleur/test/fixtures/check10-test-manifest.txt` (brings line count from 346 → **347**).
  - Ratchet Check 10 floors in `plugins/soleur/test/preflight-check10-suite-integrity.test.sh:66-68`:
    - `MIN_TESTS`: `449` → `450` (+1)
    - `MIN_MANIFEST_LINES`: `342` → **`347`** (zero-slack match to 347 manifest lines per `:56-65`)
    - `MIN_ASSERTIONS`: `2446` → exact runtime bun `expect() calls` total measured from `bun test` across the 4 `SUITES` (`:253,811-824`).

### Proposal 5 (14839-08): Keep rely-on-CI across plan archival + post-ready guidance + high-load warning
- **Targets:**
  - `plugins/soleur/skills/ship/scripts/battery-owed.sh`
  - `plugins/soleur/test/ship-battery-owed.test.sh`
  - `plugins/soleur/skills/ship/references/ci-run-diagnosis.md`
  - `plugins/soleur/skills/one-shot/references/operator-constraints.md` (item 5 last sentence consistency update)
  - `scripts/lib/test-contention.sh`
  - `scripts/test-all.sh`
  - `scripts/test-all-capacity-signal.test.sh`
  - `apps/web-platform/scripts/vitest-related.sh`
  - `apps/web-platform/test/vitest-related.test.sh`
- **Design:**
  1. **Archived `session-state.md` fallback in `battery-owed.sh` (`:102-106`):**
     - Live `knowledge-base/project/specs/${_br}/session-state.md` always takes precedence: only consult archive when `[[ ! -e "$_ss" && ! -L "$_ss" && ! -L "${_ss%/*}" ]]` (blocking a broken symlinked live dir from falling back to archive).
     - Inspect `${_tp}/knowledge-base/project/specs/archive` (must exist, be a real directory, `! -L`, canonical `pwd -P` equal to expected path).
     - Iterate top-level entries under `specs/archive/`: match basenames where `[[ "$_base" =~ ^[0-9]{8}-[0-9]{6}- ]]` and literal equality `${_base#????????-??????-} == "${_br%%/*}"` (zero regex-metacharacter hazards for branch names containing `.` or `+`; works for BOTH flat `feat-foo` and slash `feat/foo` branches because `archive-kb.sh:154-155,293-305` moves `specs/<first-segment>` to `specs/archive/YYYYMMDD-HHMMSS-<first-segment>`).
     - Construct `_cand="${_arch}/${_base}${_rest}/session-state.md"` (where `_rest` is `/${_br#*/}` if `$_br` contains `/`, else empty), verifying `[[ -f "$_cand" && ! -L "$_cand" ]]` and canonical `$(cd "${_cand%/*}" 2>/dev/null && pwd -P) == "${_cand%/*}"` (catches symlinks on `archive/`, `<ts>-<first>`, any nested subdir, or `session-state.md`).
     - **Cardinality rule (fail-closed):**
       - **Exactly 1** valid archived match → parse through the exact same `## Operator Constraints` / `- ci-is-the-gate:` parser, trust boundary, ASCII/comment-marker sanitizer, and infra-surface checks as the live file, formatting `:349` as `(untrusted text from session-state.md (archived): ${OPERATOR_CI_WORDS})` (preserves the `"untrusted text from session-state.md"` substring pinned at `ship-battery-owed.test.sh:1192,1316`).
       - **0 matches** or **>= 2 matches** → fail closed (no token; fall through to CI-evidence / OWED path).
     - Update the last sentence of `plugins/soleur/skills/one-shot/references/operator-constraints.md:19` (verified unpinned by `T21`) to note that `battery-owed.sh` still honors the token after `ship` Phase 6.45 archives `specs/<branch>/` into a unique `specs/archive/YYYYMMDD-HHMMSS-<branch>/`.
     - **Tests (`plugins/soleur/test/ship-battery-owed.test.sh`):** Add cases for (a) single archived match (flat & slash branch) → `SKIPPABLE`; (b) live present without token + archived with token → live wins (`OWED`); (c) 2 archived matches → ambiguous, fails closed (`OWED`); (d) symlinked archive dir, symlinked timestamp dir, or symlinked `session-state.md`, or broken symlinked live dir → refused (`OWED`); (e) archived token + infra diff → `OWED` (`operator ci-is-the-gate set`). Bump `print_results` floor (`:1979`, currently `528`) to exact new count.
  2. **Post-ready fix rely-on-CI reminder (`plugins/soleur/skills/ship/references/ci-run-diagnosis.md`):**
     - Keep `ship/SKILL.md` untouched (byte-budget ceiling).
     - In `ci-run-diagnosis.md` ("One fix push per settled run", step 3), add a concise rule: when `ci-is-the-gate` is active (checkable with bare `bash "${CLAUDE_PLUGIN_ROOT}/skills/ship/scripts/battery-owed.sh"`, which also reads archived `specs/archive/`), run only the targeted failing suite(s) plus the pre-ready guards before pushing — do NOT run the full local battery. **Linter guard (deepen-plan catch):** Do **NOT** write `--token-only` or `gate-or-skip` in `ci-run-diagnosis.md` (`ship-battery-owed.test.sh:1626-1628` `T19h` `WANT_CALLERS19` is a closed list of files matching `gate-or-skip|--token-only`!), and anchor `battery-owed.sh` with `${CLAUDE_PLUGIN_ROOT}/skills/ship/scripts/battery-owed.sh` (`plugin-root-anchoring.test.ts`).
  3. **High-load stdout advisory (per CTO ruling T1):**
     - In `scripts/lib/test-contention.sh`, add `tc_high_load_advisory()` (never changing `tc_preamble()`):
       - Return 0 silently if `[[ -n "${CI:-}" ]]`.
       - Validate `TC_LOAD_WARN_MULT` via `^[1-9][0-9]*([.][0-9]+)?$`; default to `1` on unset/invalid (safe under `set -euo pipefail`).
       - Reuse `test-contention.sh`'s existing seams (`TC_PROC_ROOT` at `:52`, `TC_NPROC` at `:40`): read field 1 of `${TC_LOADAVG_FILE:-${TC_PROC_ROOT:-/proc}/loadavg}` and cores from `${TC_CORES_OVERRIDE:-${TC_NPROC:-$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null)}}`. If either is non-numeric or `cores < 1`, return 0 silently.
       - Compute via `awk` whether `load1 > cores * mult`. If true, print ONE line to stdout (never stderr, per constitution):
         - When `mult == 1`: `note: host load (<load1>) exceeds core count (<cores>); box is busy -- consider relying on CI instead`
         - Otherwise: `note: host load (<load1>) exceeds <threshold> (<cores> cores x <mult>); box is busy -- consider relying on CI instead`
       - Never emit `gate-or-skip`, `--token-only`, or `ci-is-the-gate` (`T19h`). Always return 0.
     - In `scripts/test-all.sh`:
       - Add `tc_high_load_advisory` to `_TC_STUBBED_FNS` (`:1065`) and fallback stub block (`:1072-1080`: `  tc_high_load_advisory() { return 0; }`).
       - Leave `tc_preamble` untouched at column 0 (`:5109-5123` — pinned by sibling suites), and call `[[ -z "${CI:-}" && "${_ENUMERATE:-0}" -eq 0 ]] && tc_high_load_advisory || true` on its own line immediately after `tc_preamble`.
     - In `apps/web-platform/scripts/vitest-related.sh`:
       - Note `:33` runs `cd "$(dirname "$0")/.." || exit 2` (cwd becomes `apps/web-platform/`). AFTER line 33, opportunistically source `_TC_LIB="../../scripts/lib/test-contention.sh"` (i.e. `../../../scripts/lib/test-contention.sh` relative to script dir) when `[[ -z "${CI:-}" && -f "$_TC_LIB" ]]` and invoke `tc_high_load_advisory` (gracefully skipped in `vitest-related.test.sh`'s standalone sandbox).
     - Add unit tests in `scripts/test-all-capacity-signal.test.sh` (above/below 1x threshold, custom `TC_LOAD_WARN_MULT`, invalid `TC_LOAD_WARN_MULT`, `CI=1` suppression, AC9 unchanged, `_TC_STUBBED_FNS` parity; bump `MIN_CASES` from `73`) and `apps/web-platform/test/vitest-related.test.sh` (advisory emission + sandbox resilience; bump `MIN_ASSERTIONS` from `32`).

### Proposal 6 (14839-09): Queue jump refuses queued PRs, checks required checks, surfaces GitHub errors
- **Targets:**
  - `scripts/merge-queue-jump.sh`
  - `plugins/soleur/test/merge-queue-jump.test.sh`
  - `knowledge-base/engineering/operations/runbooks/merge-queue-jump.md`
  - `plugins/soleur/skills/ship/references/queue-mode.md`
- **Design (per CTO ruling T2 + Pass B linter audit):**
  1. **Preserve A5 & G1 pins verbatim:** Keep `if [[ "$armed" != "true" && "$inq" != "true" ]]; then die "PR #$PR is not in the merge queue and has no auto-merge armed: arm it first through plugins/soleur/skills/review/references/review-evidence-comment.md#arm-check"; fi` untouched, keep `--yes)` case arm (`operator-ack-guard.test.sh:149`), and never write `gh pr merge ... --auto` anywhere in the file (even in comments).
  2. **Upfront & post-confirm `isInMergeQueue == true` refusal:** Immediately after the not-armed check (before prompt/mutation), if `[[ "$inq" == "true" ]]`, `die "PR #$PR is already in the merge queue; GraphQL enqueuePullRequest(jump: true) rejects already-queued PRs — dequeue first per the merge-queue-jump runbook (#manual-dequeue--re-enqueue-only-if-the-mutation-is-rejected)"`. Repeat on `inq2 == "true"` after the post-confirm re-probe.
     - **Linter guard (deepen-plan catch):** Do **NOT** put the literal `knowledge-base/` path prefix on any executable line of `scripts/merge-queue-jump.sh` or `plugins/soleur/test/merge-queue-jump.test.sh` — `scripts/test-affected-kb-consumers.test.sh` Rows 2/b1 scan one hop into `merge-queue-jump.sh` from 3 suites (`merge-queue-jump.test.sh`, `arm-check-sites.test.sh`, `operator-ack-guard.test.sh`) and would fail all 3! Keep the full `knowledge-base/engineering/operations/runbooks/merge-queue-jump.md` path in the top-of-file `#` comment (`:5`), and refer to `the merge-queue-jump runbook (#manual-dequeue--re-enqueue-only-if-the-mutation-is-rejected)` in the `die` string.
  3. **Required status checks pre-check on HEAD:**
     - Add `check_required_checks_green <base> <head_sha>` (note `^check_` matches `lint-shell-capture-exit.py:289` predicate exemption):
       - Fetch `timeout 60 gh api --paginate --slurp "repos/$OWNER/$NAME/rules/branches/$base"` (using `rc=0; rules_out="$(... 2>&1)" || rc=$?` per `lint-shell-capture-exit.py` S3; never pass `--arg*` to `gh` per `lint-gh-argv-arg.py`). Fail closed with sanitized error if API fails or JSON is invalid. Extract `[.[] | .[] | select(.type == "required_status_checks") | .parameters.required_status_checks[] | {context, integration_id}] | unique_by([.context, .integration_id])`; if empty, return 0.
       - Fetch `timeout 60 gh api --paginate --slurp "repos/$OWNER/$NAME/commits/$head_sha/check-runs?per_page=100&filter=all"` (and `commits/$head_sha/status` only when any required check has `integration_id == null`).
       - Classify every required check with `admin-merge-ready.sh:409-466` semantics (matching `name == context` and `head_sha == $sha` and `integration_id == null or app.id == integration_id`, latest attempt via `max_by(.id | tonumber)`, treating `completed` + `success`, or `skipped`/`neutral` only when no sibling in the same check suite failed or is still running, as green; all other states → `FAILED`, `PENDING`, or `ABSENT`). Do NOT apply `UNTRUSTED-CI`.
       - Refuse BEFORE confirmation naming every non-green check (`<context>: <FAILED|PENDING|ABSENT>`). Re-run `check_required_checks_green "$base2" "$head2"` after confirmation whenever `head2 != head` (closing the probe→confirm TOCTOU gap).
  4. **Unsuppress & sanitize GitHub GraphQL errors:**
     - Add `sanitize_err()` piping through `tr '\n' ' ' | LC_ALL=C tr -d '[:cntrl:]' | cut -c1-300` (ending with `return 0` / clean pipeline per `lint-shell-capture-exit.py` S4).
     - Capture `gh api graphql` stdout+stderr together (`rc=0; raw="$(timeout 60 gh api graphql ... 2>&1)" || rc=$?`, omitting `--jq` on the `gh` call) in both `probe()` and the `enqueuePullRequest` mutation.
     - If `rc != 0` OR `jq -e '(.errors // []) | length > 0'` succeeds, extract `[.errors[] | .message // empty] | join("; ")` via `jq` falling back to `$raw`, sanitize via `sanitize_err`, and `die` with the exact sanitized message.
     - On clean JSON, parse `.data.enqueuePullRequest.mergeQueueEntry.position` locally via `jq`.
     - **Credential-lint hygiene:** Never introduce variable names matching `*_TOKEN|*_KEY|*_SECRET|*_PASSWORD|*_PAT` or `${!name}` in `merge-queue-jump.sh` (`lint-shell-trace-credential-refusal.py`).
  5. **Tests (`plugins/soleur/test/merge-queue-jump.test.sh`):**
     - **Update fake `$BIN/gh` (`:51-94`) with default green REST stubs** so all 7 existing tests (`armed-happy`, `merged-in-confirm`, `mutation-fail`, `unattributed`, `probe2-fail`, `expectedHeadOid` pin, `attribution`) don't hit `*) exit 64 ;;`:
       - `api*repos/jikig-ai/soleur/rules/branches/*` → default `--slurp` JSON `[[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"test","integration_id":15368}]}}]]` (overridable via `GH_FIX_RULES`).
       - `api*repos/jikig-ai/soleur/commits/*/check-runs*` → extract `<sha>` dynamically from the URL so both `bbbb...` and `cccc...` in `:139-140` get matching `"head_sha":"<sha>"`, returning default green `--slurp` JSON (overridable via `GH_FIX_CHECKS` / `GH_FIX_CHECKS2`).
       - `api*repos/jikig-ai/soleur/commits/*/status*` → default `[{"statuses":[]}]` (overridable via `GH_FIX_STATUS`).
       - Support `GH_FIX_MUT_OUT` / `GH_FIX_MUT_ERR` on `enqueuePullRequest` failures.
     - Replace `inqueue-happy` (`:115`) with `inqueue-refuse` asserting rc 1, runbook anchor in stderr, and 0 mutation calls.
     - Add `post-confirm-inqueue-refuse`, `checks-green`, `checks-failing`, `checks-pending`, `checks-absent`, `checks-recheck-on-head-move`, and GraphQL `.errors[].message` / raw-stderr / multiline+control-byte+300-char sanitization rows.
  6. **Docs (`knowledge-base/engineering/operations/runbooks/merge-queue-jump.md` & `plugins/soleur/skills/ship/references/queue-mode.md`):**
     - Update `merge-queue-jump.md` preconditions/behavior for upfront already-queued refusal, green-HEAD required checks, and sanitized error surfacing, and add an "Urgent fixes: jump when joining" note.
     - Add the matching "Urgent fixes: jump when joining" note to `plugins/soleur/skills/ship/references/queue-mode.md`. **Linter guard (`plugin-root-anchoring.test.ts` R2):** Never write bare `` `bash scripts/merge-queue-jump.sh` `` or `` `./scripts/merge-queue-jump.sh` `` in code context; write `` `scripts/merge-queue-jump.sh` `` or `bash "$(git rev-parse --show-toplevel)/scripts/merge-queue-jump.sh"`.

### Proposal 7 (14839-10): Shared deploy-end start-time helper & follow-through updates
- **Targets:**
  - `scripts/lib/deploy-window-start.sh` (new)
  - `scripts/lib/deploy-window-start.test.sh` (new; auto-registered via `scripts/lib/*.test.sh` glob at `scripts/test-all.sh:108`)
  - `plugins/soleur/skills/ship/references/followthrough-stub-template.sh`
  - `scripts/followthroughs/claude-5-6-watch-14844.sh` & `scripts/followthroughs/claude-5-6-watch-14844.test.sh`
  - `scripts/followthroughs/anthropic-double-bill-8611.sh` & `scripts/followthroughs/anthropic-double-bill-8611.test.sh`
  - Live GitHub issue `#14844` directive update (`gh issue edit 14844` to add `GH_TOKEN` to `secrets=` before merge — executed by agent in `soleur:work` before PR ready).
- **Design (per CTO ruling T3 + Pass B linter audit):**
  1. **`scripts/lib/deploy-window-start.sh`:**
     - Sourceable library defining `deploy_window_start_epoch <commit-sha>` AND directly executable (`chmod +x`, `#!/usr/bin/env bash`).
     - **CRITICAL — No top-level `set -e`:** `scripts/followthroughs/claude-5-6-watch-14844.sh:25` runs `set -uo pipefail` without `-e` (its `kinds()` helper intentionally tolerates `grep` exit 1). Sourcing a lib with top-level `set -e` would crash clean runs! Put `set -euo pipefail` ONLY inside the `if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then ... fi` CLI block (matching `scripts/lib/trusted-verdict.sh:81`).
     - **Mandatory xtrace refusal prologue (`scripts/lint-shell-trace-credential-refusal.py:209`):** Because the file is executable under `scripts/lib/` and references `GH_TOKEN`, it is IN SCOPE of Rules A/B/C. Place directly at the top (0 commands before it):
       ```bash
       case "$-" in
         *x*)
           if [ -n "${GH_TOKEN:+x}" ]; then
             printf '[FATAL] refusing to trace with GH_TOKEN set (see #7797)\n' >&2
             return 78 2>/dev/null || exit 78
           fi
           ;;
       esac
       ```
       (Uses `${GH_TOKEN:+x}`, `return 78 2>/dev/null || exit 78`, and NEVER calls `gh auth token`.)
     - **Zero tempfiles:** Capture all outputs in local variables (never `mktemp` / `trap ... EXIT`) so caller traps are never overwritten (`lint-trap-tempfile-ownership.py`).
     - **SHA validation & lowercase normalization (`deploy-arm.sh:74`):** Validate `[[ "$sha" =~ ^[0-9a-fA-F]{40}$ ]]` (rc 3 on invalid), then normalize `sha="${sha,,}"` because `deploy-arm.sh:74` `is_sha()` rejects uppercase hex.
     - Check `command -v gh`, `command -v jq`, and `[[ -n "${GH_TOKEN:-}" ]]` (rc 3 if missing).
     - Resolve `DEPLOY_ARM_SH="${DEPLOY_ARM_SH:-$REPO_ROOT/plugins/soleur/scripts/deploy-arm.sh}"` and run `arm_rc=0; arm_out="$(bash "$DEPLOY_ARM_SH" find "$sha" 2>&1)" || arm_rc=$?`:
       - `arm_rc == 4` → diagnostic stderr, return `2` (NOT YET).
       - `arm_rc != 0` OR output lacks `ARM=<digits>` OR lacks `DEPLOY=success` → diagnostic stderr, return `3` (CANNOT ESTABLISH).
     - Query `gh api --paginate --slurp "repos/${GH_REPO:-{owner}/{repo}}/actions/runs/${arm_id}/jobs?per_page=100"` (no `--arg*` on `gh`):
       - Select latest `verify-peer-deploy` job across `[.[] | .jobs[] | select(.name == "verify-peer-deploy")] | max_by(.id | tonumber)`.
       - If missing: query `gh api "repos/${GH_REPO:-{owner}/{repo}}/actions/runs/${arm_id}"` for `.status`; if `.status != "completed"` → return `2`, else return `3`.
       - If `.status != "completed"` → return `2` (note `deploy-arm.sh find` exits 0 once `deploy` finishes even while `verify-peer-deploy` is still running!).
       - If `.conclusion != "success"` → return `3`.
       - Convert `.completed_at` via `jq -r '.completed_at | fromdateiso8601'`, verify integer `> 1700000000`, print epoch to stdout, return `0`. **Never** guess from commit time or fall back to `deploy.completed_at`.
  2. **`scripts/lib/deploy-window-start.test.sh`:**
     - Offline fixture suite with stub `deploy-arm.sh` and stub `gh` covering: happy path (multiple `verify-peer-deploy` attempts picking `max_by(.id | tonumber)`), uppercase SHA normalization, pending (`deploy-arm` rc 4 → rc 2; `verify-peer-deploy` `in_progress` → rc 2; `verify-peer-deploy` absent on running arm → rc 2), failures (`verify-peer-deploy` `failure` → rc 3; absent on completed arm → rc 3; `DEPLOY=failure` → rc 3; invalid SHA → rc 3; missing `GH_TOKEN` → rc 3; malformed/empty `completed_at` → rc 3; `gh api` failure → rc 3), sourced vs direct CLI invocation, xtrace refusal when `GH_TOKEN` is set (rc 78), and anti-vacuity pass-count floor. Keep zero `knowledge-base/` paths on non-comment lines.
  3. **`plugins/soleur/skills/ship/references/followthrough-stub-template.sh`:**
     - Add a commented post-deploy window recipe inside `# Examples:` (preserving the prologue and `# soleur:followthrough-stub v1` sentinel verbatim for `lint-shell-trace-credential-refusal.test.sh:319-330` and `ship-followthrough-directive.test.sh:66-69`) showing `source ../lib/deploy-window-start.sh`, `deploy_window_start_epoch "$MERGE_SHA"`, mapping rc 2 → `exit 2` (`NOT YET`) and any other non-zero → `exit 3` (`CANNOT ESTABLISH`), declaring `secrets=GH_TOKEN`, and noting GitHub Actions' 90-day log-retention limit.
  4. **Active probe #1 — `scripts/followthroughs/claude-5-6-watch-14844.sh` & `.test.sh`:**
     - Resolve `#14839`'s 40-hex SHA and commit epoch (`git log --format='%H %ct %s' HEAD | awk '/\(#14839\)$/ { print $1, $2; exit }'`, keeping `merge_s` ONLY for pre-merge `before`/`recent` baseline queries; preserve exact `"no commit whose subject ends in (#14839)"` error for test `:163`).
     - Derive `floor_s` from `${FT14844_DEPLOY_END_EPOCH:-}` when set (unit-test seam), otherwise require `GH_TOKEN` (else `cannot "GH_TOKEN is not set"`), source `$REPO_ROOT/scripts/lib/deploy-window-start.sh`, and run `deploy_window_start_epoch "$merge_sha"` inside a secret-scrubbed subshell (`unset SENTRY_ACTIONS_RO_TOKEN BETTERSTACK_QUERY_HOST BETTERSTACK_QUERY_USERNAME BETTERSTACK_QUERY_PASSWORD`), mapping rc 2 → `echo "NOT YET: the release is still deploying"; exit 2` and rc != 0 → `cannot "deploy-window-start failed"`. Immediately `unset GH_TOKEN` after resolving `floor_s` (and add `-u GH_TOKEN` in `markers()`), isolating `GH_TOKEN` from both Better Stack and Sentry calls. Remove `floor_s=$((merge_s + 2700))`.
     - Update the directive comment at lines `23-24` (not 21) to include `GH_TOKEN`.
     - Stage `scripts/lib/deploy-window-start.sh` (`git add`) before running `scripts/lint-followthrough-varq-ban.sh` (Rule 3 validates sourced paths against `git ls-files`).
     - Update `scripts/followthroughs/claude-5-6-watch-14844.test.sh`:
       - Pass `FT14844_DEPLOY_END_EPOCH="$(($(date -u +%s) - age * DAY - 60))"` in `check()` (`:97`) while keeping `FT14844_MERGE_EPOCH` for pre-merge baseline assertions.
       - Update `:152` (`"the release is still deploying"`) to pass `FT14844_DEPLOY_END_EPOCH="$(($(date -u +%s) + 60))"` (or test helper rc 2 directly).
       - Assert `[[ -z "${GH_TOKEN:-}" ]]` in both `$SCRATCH/query.sh` and `$SCRATCH/curl`.
       - Add cases clearing `FT14844_DEPLOY_END_EPOCH` against stubbed helper/git SHA covering rc 0 happy path, rc 2 → NOT YET, rc 3 → CANNOT ESTABLISH, and missing `GH_TOKEN` → CANNOT ESTABLISH.
       - Bump anti-vacuity floor `TOTAL -lt 63` (`:240`) by the exact number of new cases.
     - Agent runs `gh issue edit 14844` during `soleur:work` (before PR ready) to add `GH_TOKEN` to `#14844`'s live directive `secrets=` clause.
  5. **Active probe #2 — `scripts/followthroughs/anthropic-double-bill-8611.sh` & `.test.sh`:**
     - Replace `merge_s + 2700` (`:77`) with `readonly DEFAULT_DEPLOY_END_EPOCH=1790205257` (`2026-09-23T23:14:17Z`, overridable via `FT8611_DEPLOY_END_EPOCH`, validated with `numeric` failing closed rc 3 on non-numeric override), documenting runs `35930094408`/`35930329576`, pre-`verify-peer-deploy` history, and the 90-day log purge.
     - Update `scripts/followthroughs/anthropic-double-bill-8611.test.sh` to use `FT8611_DEPLOY_END_EPOCH`, test the default `1790205257` and non-numeric override exit 3, and bump its anti-vacuity floor (`11`).

### Proposal 8 (14958-02): Run the link test on a review fix
- **Target:** `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` (item 5, "One verification pass", right after "Before pushing a fix round, re-run EVERY changed test file...").
- **Change:** Add an explicit requirement: whenever a review fix adds or edits a markdown link or path reference (`[...](../...)` or relative/repo path inside `.md` files), run the affected link/path test locally BEFORE pushing the fix commit:
  - For edits touching `knowledge-base/` paths or `*.test.sh` prose pins: `bash "$(git rev-parse --show-toplevel)/scripts/test-affected-kb-consumers.test.sh"` (always keep `$(git rev-parse --show-toplevel)/` — never bare `bash scripts/...` per `plugin-root-anchoring.test.ts` R2!).
  - For edits under `plugins/soleur/` (skills, references, agents): `(cd apps/web-platform && bunx vitest run test/plugin-root-anchoring.test.ts)`.
  - Cite **Why:** PR `#14958` — a review fix adjusted a markdown link without re-running the link test locally, burning a full CI cycle.
- **Linter guard:** Keep `5. ` prefix intact (`review-tier-parity.test.ts:201-207`), do not touch the `### Constraint-first fix fork` paragraph (`:593-607`), and never introduce `${CLAUDE_PLUGIN_ROOT}/` in `risk-tier-and-fix-rounds.md` (uses `<plugin-root>`).

### Proposal 9 (15081-02): Component-name census before ready
- **Targets:**
  - `plugins/soleur/skills/ship/references/ready-run-wait.md`
  - `plugins/soleur/test/ready-ratchet-lane-fence.test.sh`
- **Design:**
  - In `plugins/soleur/skills/ship/references/ready-run-wait.md`, inside `<!-- ready-repo-guards:start --> ... <!-- ready-repo-guards:end -->` (`:17-25`), add with **exact 2-space indentation** (`G-W1` pin at `ready-ratchet-lane-fence.test.sh:795-799`!):
    ```bash
      (cd "$(git rev-parse --show-toplevel)" && { [ ! -f plugins/soleur/test/harness-parity-tree.test.ts ] || bun test plugins/soleur/test/harness-parity-tree.test.ts; })
    ```
    **Linter guard (`plugin-root-anchoring.test.ts:1806-1810`):** Keep the `(cd "$(git rev-parse --show-toplevel)" && ... bun test plugins/soleur/test/harness-parity-tree.test.ts)` form — NEVER shorten to `bun test "$(git rev-parse --show-toplevel)/plugins/soleur/..."`, which trips `DYNAMIC_PREFIX_RES[1]`!
  - Add a concise explanatory note below the block citing **Why:** PR `#15081`.
  - Update `plugins/soleur/test/ready-ratchet-lane-fence.test.sh`:
    - Narrow `G-A1` (`:788-794`) from `! grep -qF 'plugins/soleur/test/' "$R/nc"` to `! grep -qE 'plugins/soleur/test/[^[:space:]]*\.test\.sh' "$R/nc" && ! grep -qE 'fixture-relative-assert|fixture-env-adoption' "$R/nc"` while preserving the `${CLAUDE_PLUGIN_ROOT}/test/` and `${CLAUDE_PLUGIN_ROOT}/scripts/lint-ratchet.py` bans (`GM1a`/`GM1c`/`GP1`/`GP2` stay intact).
    - Add a dedicated row (`G-A2` + mutation row) pinning the `harness-parity-tree.test.ts` census line with `git rev-parse --show-toplevel` and the `[ ! -f ... ] || bun test ...` absent guard.

### Proposal 10 (15081-03): Read draft CI after it ends
- **Targets:**
  - `plugins/soleur/skills/ship/references/ready-run-wait.md`
  - `plugins/soleur/test/ready-ratchet-lane-fence.test.sh`
- **Design:**
  - In `plugins/soleur/skills/ship/references/ready-run-wait.md:14` ("Before `gh pr ready`: the repo-wide guards", second bullet), strengthen the rule explicitly:
    - Wait for the current commit's draft CI run (`gh run list --commit "$(git rev-parse HEAD)" --workflow ci.yml`) to reach `completed` before running `gh pr ready` — do NOT read an in-progress draft run as clean while jobs are still `queued` or `in_progress`.
    - Once the draft run finishes, inspect EVERY non-passing job on that run other than `test` (`lint-bot-statuses`, `secret-guards`, `typecheck`, etc.) and fix any failure before readying.
    - Cite **Why:** PR `#15081`.
  - In `plugins/soleur/test/ready-ratchet-lane-fence.test.sh`, add a pin row + mutation row asserting the pre-ready section requires waiting for the current commit's draft CI run to complete before reading non-`test` red jobs (using `'ci.y''ml'` split per `:96` if matching `--workflow ci.yml`). Bump `FLOOR` (`:1092`, currently `223`) to the exact new row count.

### Proposal 11 (15081-04): Full CI on a draft by manual run
- **Target:** `plugins/soleur/skills/one-shot/references/operator-constraints.md` (item 4, line 18, right next to `Getting full CI on a draft PR is tracked in #13715.`).
- **Design:**
  - Add a short note on/next to line 18 (leaving `^4\. ` at `:10`, `^5\. ` pinned substrings at `:19`, and `:31` untouched so `ship-battery-owed.test.sh` `T19h`/`T21` stay 100% green, and using zero non-canonical component names so `harness-parity-tree.test.ts` stays green):
    - Note that while automatic label-gated full CI on a draft PR is tracked in `#13715`, when an operator wants full CI on a draft PR today (`.github/workflows/ci.yml` declares `workflow_dispatch` and `draft-light` runs only on `pull_request`), they (or an authorized session) can trigger a manual run via `gh workflow run ci.yml --ref <branch>` — it runs the full battery without marking the PR ready, and does not count as the `ready_for_review` deciding run for `ci-head-verdict.sh` (`ready-run-wait.md`).

## Files to Create

- `knowledge-base/project/learnings/2026-12-31-opening-a-file-for-writing-emptied-it-before-my-script-read-it.md`
- `scripts/lib/deploy-window-start.sh`
- `scripts/lib/deploy-window-start.test.sh`

## Files to Edit

- `plugins/soleur/skills/ship/references/merge-queue-dequeue.md`
- `scripts/pre-push-ratchet-lane.sh`
- `scripts/pre-push-ratchet-lane.test.sh`
- `plugins/soleur/test/preflight-check10-suite-integrity.test.sh`
- `plugins/soleur/test/fullsuite-merge-gate.test.ts`
- `plugins/soleur/test/fixtures/check10-test-manifest.txt`
- `plugins/soleur/skills/ship/scripts/battery-owed.sh`
- `plugins/soleur/test/ship-battery-owed.test.sh`
- `plugins/soleur/skills/ship/references/ci-run-diagnosis.md`
- `scripts/lib/test-contention.sh`
- `scripts/test-all.sh`
- `scripts/test-all-capacity-signal.test.sh`
- `apps/web-platform/scripts/vitest-related.sh`
- `apps/web-platform/test/vitest-related.test.sh`
- `scripts/merge-queue-jump.sh`
- `plugins/soleur/test/merge-queue-jump.test.sh`
- `knowledge-base/engineering/operations/runbooks/merge-queue-jump.md`
- `plugins/soleur/skills/ship/references/queue-mode.md`
- `plugins/soleur/skills/ship/references/followthrough-stub-template.sh`
- `scripts/followthroughs/claude-5-6-watch-14844.sh`
- `scripts/followthroughs/claude-5-6-watch-14844.test.sh`
- `scripts/followthroughs/anthropic-double-bill-8611.sh`
- `scripts/followthroughs/anthropic-double-bill-8611.test.sh`
- `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`
- `plugins/soleur/skills/ship/references/ready-run-wait.md`
- `plugins/soleur/test/ready-ratchet-lane-fence.test.sh`
- `plugins/soleur/skills/one-shot/references/operator-constraints.md`

*(Plus one live GitHub metadata update executed by the agent during `soleur:work` before PR ready: `gh issue edit 14844` adding `GH_TOKEN` to `#14844`'s `secrets=` directive clause.)*

## User-Brand Impact

- **Brand-survival threshold:** `none`
- **User-facing blast radius:** None. All 30 files are internal Soleur plugin references, shell/test tooling, follow-through verification probes, and knowledge-base documentation; zero files match `SENSITIVE_PATH_RE`, zero files modify user-facing web UI, auth, billing, or runtime endpoints.
- **Indirect user benefit:** Prevents broken follow-through windows (`#14844`, `#8635`), prevents accidental merge-queue rebuild storms from invalid jumps, and keeps CI/review gates reliable so fixes ship faster to founders.
- **Threshold decision (challengeable):** `none` is appropriate because no user-facing surface or sensitive runtime path is touched; escalate only if implementation unexpectedly touches any file under `SENSITIVE_PATH_RE`.

## Observability

```yaml
liveness_signal:
  what: "Pre-push ratchet lane member registry includes check10-manifest and all conditional/always members"
  where: "scripts/pre-push-ratchet-lane.sh --print-members stdout (local/CI) and RATCHET_LANE verdict lines"
  cadence: "Every pre-ready / pre-push ratchet lane invocation"
error_reporting:
  channel: "Explicit non-zero exit codes and diagnostic lines on stderr/stdout across battery-owed.sh (OWED/SKIPPABLE), merge-queue-jump.sh (sanitized GraphQL error + required-check status), deploy-window-start.sh (rc 2 NOT YET / rc 3 CANNOT ESTABLISH), and CI check runs"
  dedup_key: "script name + exit reason token (e.g. RATCHET_LANE member=check10-manifest verdict=RED, merge-queue-jump:, CANNOT ESTABLISH:)"
failure_modes:
  - mode: "Check 10 test added/renamed without updating check10-test-manifest.txt"
    detection: "check10-manifest lane member exits non-zero before gh pr ready"
    mitigation: "Update check10-test-manifest.txt and Check 10 floors on the branch before readying"
  - mode: "merge-queue-jump attempted on already-queued PR or PR with non-green required checks"
    detection: "merge-queue-jump.sh exits 1 before confirmation/mutation with explicit reason or sanitized GraphQL error"
    mitigation: "Wait for required checks or follow merge-queue-jump.md manual dequeue + re-enqueue recipe"
  - mode: "Follow-through deploy-end lookup called before verify-peer-deploy finishes or with missing GH_TOKEN / expired 90-day Actions logs"
    detection: "deploy-window-start.sh exits 2 (NOT YET) or 3 (CANNOT ESTABLISH) with diagnostic stderr; sweeper posts verdict on issue without closing"
    mitigation: "Wait for deploy completion, ensure secrets=GH_TOKEN in issue directive, or pin verified deploy-end epoch for >80-day trackers"
logs:
  format: "Plain single-line structured key=value / prefixed diagnostics on stdout/stderr (control bytes stripped, capped at 300-400 chars)"
  pii_scrubbing: "No user PII logged; GraphQL errors stripped of control characters and truncated to 300 chars; xtrace refused when live credentials are set"
discoverability_test:
  command: "bash scripts/pre-push-ratchet-lane.sh --print-members"
  expected_output: "check10-manifest"
```

## Guard Contract

### Guard 1 — Check 10 manifest integrity in the ready ratchet lane (`check10-manifest`)

**Property.** Any diff that touches any of the 4 Check 10 `SUITES`, `check10-test-manifest.txt`, or `preflight-check10-suite-integrity.test.sh` runs Section 1b manifest verification in the pre-push / ready ratchet lane before `gh pr ready`, without suppressing the full branch-tier integrity suite when the integrity test script itself is edited.

**Assembly.** Every Check 10 manifest-bearing file path is routed through `check10_manifest_reason()` (pure bash `case`, zero `grep `) and the `LANE_MEMBERS` array in `scripts/pre-push-ratchet-lane.sh`, dispatched to `plugins/soleur/test/preflight-check10-suite-integrity.test.sh --manifest-only`, cross-checked bidirectionally by Arm 16 + source-parity against `SUITES` in `scripts/pre-push-ratchet-lane.test.sh`, and isolated from `MEMBER_FILES` (`:1148-1157`) branch-tier suppression.

**Threat model.** accidental drift — accepted residual: a newly created `*.test.ts` file outside `SUITES` in `preflight-check10-suite-integrity.test.sh` is not scanned by `--manifest-only` until added to `SUITES` (and the new source-parity row ensures `check10_manifest_reason()` stays synced with `SUITES`).

**Mutation matrix.**

| # | Mutation | Expected guard response |
|---|---|---|
| 1 | Rename or delete a `test("...")` in any of the 4 Check 10 `SUITES` without updating `check10-test-manifest.txt` | RED: `preflight-check10-suite-integrity.test.sh --manifest-only` exits non-zero reporting manifest mismatch |
| 2 | Remove `check10-manifest` from `LANE_MEMBERS` in `scripts/pre-push-ratchet-lane.sh` (or omit one of the 4 `SUITES` from `check10_manifest_reason()`) | RED: `scripts/pre-push-ratchet-lane.test.sh` Arm 16 bidirectional parity or `SUITES` source-parity row fails |
| 3 | Allow `check10-manifest` to populate `MEMBER_FILES` when `preflight-check10-suite-integrity.test.sh` is edited | RED: new `pre-push-ratchet-lane.test.sh` branch-tier non-suppression row fails |
| 4 | Pass an unrecognized flag `--manifest-onli` to `preflight-check10-suite-integrity.test.sh` | RED: script exits 2 instead of silently running full mode or passing vacuously |

### Guard 2 — Pre-ready component-name census and completed draft-CI read (`ready-ratchet-lane-fence.test.sh`)

**Property.** `plugins/soleur/skills/ship/references/ready-run-wait.md` unconditionally prescribes running `plugins/soleur/test/harness-parity-tree.test.ts` from the checked-out worktree inside `ready-repo-guards` (2-space indented, `(cd ... && ...)` form), forbids direct shell repo-scanning suites or `${CLAUDE_PLUGIN_ROOT}/test/` invocations inside that block, and requires waiting for the current commit's draft CI run to complete before reading non-`test` red jobs.

**Assembly.** The fenced `<!-- ready-repo-guards:start --> ... <!-- ready-repo-guards:end -->` block and the pre-ready prose section of `plugins/soleur/skills/ship/references/ready-run-wait.md`, parsed structurally by `plugins/soleur/test/ready-ratchet-lane-fence.test.sh` (narrowed `G-A1`, `G-W1` indent pin, new census pin row, new draft-completion pin row, and bumped `FLOOR`).

**Threat model.** accidental drift — accepted residual: a skill reader ignoring prose instructions at runtime is not statically preventable; the structural fence guarantees the instruction itself cannot silently disappear or drift to `${CLAUDE_PLUGIN_ROOT}`.

**Mutation matrix.**

| # | Mutation | Expected guard response |
|---|---|---|
| 1 | Delete or comment out the `harness-parity-tree.test.ts` line in `ready-repo-guards` | RED: `ready-ratchet-lane-fence.test.sh` census pin row fails |
| 2 | Add a direct `bash plugins/soleur/test/fixture-relative-assert.test.sh` or `${CLAUDE_PLUGIN_ROOT}/test/...` line to `ready-repo-guards` | RED: narrowed `G-A1` row fails |
| 3 | Remove the "wait for the draft CI run to complete" requirement from `ready-run-wait.md` | RED: new draft-completion pin row in `ready-ratchet-lane-fence.test.sh` fails |

### Guard 3 — `battery-owed.sh` archived `session-state.md` fallback and precedence

**Property.** `plugins/soleur/skills/ship/scripts/battery-owed.sh` honors `ci-is-the-gate` from an archived `knowledge-base/project/specs/archive/YYYYMMDD-HHMMSS-<branch>/session-state.md` if and only if no live `specs/<branch>/session-state.md` (or symlinked live dir) exists, exactly one non-symlink archived match exists inside canonical `specs/archive`, and no infra-surface override requires a local run.

**Assembly.** The single state-file resolver function in `plugins/soleur/skills/ship/scripts/battery-owed.sh`, exercised end-to-end by `plugins/soleur/test/ship-battery-owed.test.sh` (with bumped assertion floor) and bounded by `T19h`/`T21` token-scope pins.

**Threat model.** accidental drift and path-traversal/symlink spoofing — accepted residual: an attacker with commit access to `specs/archive/` already controls repository files; symlink and `pwd -P` checks stop accidental or planted escapes outside `specs/archive/`.

**Mutation matrix.**

| # | Mutation | Expected guard response |
|---|---|---|
| 1 | Plant both a live `specs/<branch>/session-state.md` (without token) and an archived copy (with token) | RED if archive wins: test asserts live path takes precedence and returns `OWED` |
| 2 | Plant two timestamped archive directories matching `<branch>` | RED if first/latest is picked silently: test asserts ambiguity fails closed (`OWED`) |
| 3 | Replace the archived directory, live directory, or `session-state.md` with a symlink to a file containing `- ci-is-the-gate:` | RED if symlink is followed: test asserts symlink rejection (`OWED`) |

### Guard 4 — `scripts/merge-queue-jump.sh` pre-confirmation queue, check-status, and error guards

**Property.** `scripts/merge-queue-jump.sh` never prompts or invokes `enqueuePullRequest(jump: true)` when the PR is not armed, is already in the merge queue (`isInMergeQueue == true`), or has any required check on HEAD in `FAILED`, `PENDING`, or `ABSENT` state (checked before confirm and re-checked post-confirm if HEAD moved), and always surfaces sanitized GraphQL error text on failure.

**Assembly.** The pre-confirm and post-confirm probe/check gates plus `sanitize_err()` in `scripts/merge-queue-jump.sh`, verified by offline fake-`gh` fixture scenarios in `plugins/soleur/test/merge-queue-jump.test.sh` and pinned against arm-bypass by `plugins/soleur/test/arm-check-sites.test.sh` `A5`.

**Threat model.** accidental drift and terminal control-byte injection via remote GraphQL error payloads — accepted residual: concurrent enqueue occurring between the post-confirm probe and the GraphQL mutation is caught by GitHub and now surfaced cleanly via the sanitized error message rather than swallowed.

**Mutation matrix.**

| # | Mutation | Expected guard response |
|---|---|---|
| 1 | Invoke jump on an already-queued PR (`isInMergeQueue: true` at probe 1 or probe 2) | RED if mutation runs: `merge-queue-jump.test.sh` asserts rc 1, runbook anchor, and 0 mutation calls |
| 2 | Mark any required check on HEAD as `failure`, `in_progress`, or omit it (`ABSENT`) | RED if jump proceeds: `merge-queue-jump.test.sh` asserts rc 1 naming the non-green check and 0 mutation calls |
| 3 | Return GraphQL `.errors[].message` containing newlines, ESC sequences, and >300 chars | RED if swallowed or unsanitized: `merge-queue-jump.test.sh` asserts single-line sanitized message `<= 300` chars with no control bytes |

### Guard 5 — `scripts/lib/deploy-window-start.sh` fail-closed deploy-end resolution

**Property.** `deploy_window_start_epoch <40-hex-sha>` returns a UTC epoch on stdout (rc 0) only when `deploy-arm.sh find` reports `DEPLOY=success` and that run's latest `verify-peer-deploy` job has `status == "completed"`, `conclusion == "success"`, and a valid `completed_at` timestamp; pending deploys return rc 2 (`NOT YET`) and all failures return rc 3 (`CANNOT ESTABLISH`) with zero fallback to commit time, while refusing xtrace when `GH_TOKEN` is set (rc 78) and never imposing `set -e` on a sourcing caller.

**Assembly.** `scripts/lib/deploy-window-start.sh` (single shared resolver), verified by `scripts/lib/deploy-window-start.test.sh` (auto-discovered via `scripts/lib/*.test.sh` in `scripts/test-all.sh`), scanned by `scripts/lint-shell-trace-credential-refusal.py`, and consumed by `scripts/followthroughs/claude-5-6-watch-14844.sh` (verified by `claude-5-6-watch-14844.test.sh`).

**Threat model.** accidental drift and credential trace leakage — accepted residual: GitHub Actions purges workflow logs after 90 days, causing `deploy-arm.sh find` to fail closed (rc 3) on >90-day commits; documented in `followthrough-stub-template.sh` and handled for 100-day-old `#8635` by pinning verified deploy-end epoch `1790205257`.

**Mutation matrix.**

| # | Mutation | Expected guard response |
|---|---|---|
| 1 | `verify-peer-deploy` job has `conclusion: "failure"` or is absent on a completed release run | RED if epoch returned or rc 2: `deploy-window-start.test.sh` asserts rc 3 and empty stdout |
| 2 | `deploy-arm.sh` exits 4 or `verify-peer-deploy` has `status: "in_progress"` | RED if rc 0 or rc 3: `deploy-window-start.test.sh` asserts rc 2 (`NOT YET`) |
| 3 | `GH_TOKEN` is unset, SHA is malformed (`not-a-sha`), or executed under `bash -x` with `GH_TOKEN` set | RED if fallback runs or leaks: `deploy-window-start.test.sh` asserts rc 3 (missing token / bad SHA) or rc 78 (xtrace refusal) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "14990-01-finish-unapproved-steps-before-asking-to-requeue.md (plugins/soleur/skills/ship/references/merge-queue-dequeue.md)" | Proposal 1 (`merge-queue-dequeue.md`) | mapped |
| 2 | "14990-03-check10-test-names-in-the-ready-lane.md (scripts/pre-push-ratchet-lane.sh + plugins/soleur/test/preflight-check10-suite-integrity.test.sh)" | Proposal 2 (`pre-push-ratchet-lane.sh`, `preflight-check10-suite-integrity.test.sh`, `pre-push-ratchet-lane.test.sh`) | mapped |
| 3 | "14990-07-learning-open-for-writing-emptied-it-before-my-script-read-it.md" | Proposal 3 (`2026-12-31-opening-a-file-for-writing-emptied-it-before-my-script-read-it.md`) | mapped |
| 4 | "14990-08-self-check-failure-shows-the-reason.md (plugins/soleur/test/fullsuite-merge-gate.test.ts + plugins/soleur/test/fixtures/check10-test-manifest.txt)" | Proposal 4 (`fullsuite-merge-gate.test.ts`, `check10-test-manifest.txt`, `preflight-check10-suite-integrity.test.sh` floors) | mapped |
| 5 | "14839-08-rely-on-ci-is-lost-when-the-plan-is-archived.md (plugins/soleur/skills/ship/scripts/battery-owed.sh + tests + ship skill/refs)" | Proposal 5 (`battery-owed.sh`, `ship-battery-owed.test.sh`, `ci-run-diagnosis.md`, `operator-constraints.md` item 5 sync, `test-contention.sh`, `test-all.sh`, `test-all-capacity-signal.test.sh`, `vitest-related.sh`, `vitest-related.test.sh`) | mapped |
| 6 | "14839-09-queue-jump-fails-for-a-queued-pr-and-hides-why.md (scripts/merge-queue-jump.sh + tests + ship/runbook refs)" | Proposal 6 (`merge-queue-jump.sh`, `merge-queue-jump.test.sh`, `merge-queue-jump.md`, `queue-mode.md`) | mapped |
| 7 | "14839-10-follow-through-windows-start-before-the-release.md (shared deploy-end start-time helper + plugins/soleur/skills/ship/references/followthrough-stub-template.sh + active followthrough scripts audit + tests)" | Proposal 7 (`deploy-window-start.sh`, `deploy-window-start.test.sh`, `followthrough-stub-template.sh`, `claude-5-6-watch-14844.sh`/`.test.sh`, `anthropic-double-bill-8611.sh`/`.test.sh`, `#14844` directive update) | mapped |
| 8 | "14958-02-run-the-link-test-on-a-review-fix.md (plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md)" | Proposal 8 (`risk-tier-and-fix-rounds.md`) | mapped |
| 9 | "15081-02-component-name-census-before-ready.md (plugins/soleur/skills/ship/references/ready-run-wait.md + plugins/soleur/test/ready-ratchet-lane-fence.test.sh)" | Proposal 9 (`ready-run-wait.md`, `ready-ratchet-lane-fence.test.sh`) | mapped |
| 10 | "15081-03-read-draft-ci-after-it-ends.md (plugins/soleur/skills/ship/references/ready-run-wait.md + plugins/soleur/test/ready-ratchet-lane-fence.test.sh)" | Proposal 10 (`ready-run-wait.md`, `ready-ratchet-lane-fence.test.sh`) | mapped |
| 11 | "15081-04-full-ci-on-a-draft-by-manual-run.md (plugins/soleur/skills/one-shot/references/operator-constraints.md; note open issue #13715 is verified OPEN)" | Proposal 11 (`operator-constraints.md`) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `plugins/soleur/skills/ship/references/merge-queue-dequeue.md` | ask 1 ("14990-01-finish-unapproved-steps-before-asking-to-requeue.md (plugins/soleur/skills/ship/references/merge-queue-dequeue.md)") | asked |
| `scripts/pre-push-ratchet-lane.sh` | ask 2 ("14990-03-check10-test-names-in-the-ready-lane.md (scripts/pre-push-ratchet-lane.sh + plugins/soleur/test/preflight-check10-suite-integrity.test.sh)") | asked |
| `scripts/pre-push-ratchet-lane.test.sh` | — | inferred — justification: Arm 16 bidirectionally pins `LANE_MEMBERS` against `EXPECTED`; editing `pre-push-ratchet-lane.sh` without updating its parity test fails CI |
| `plugins/soleur/test/preflight-check10-suite-integrity.test.sh` | asks 2, 4 ("14990-03 ... preflight-check10-suite-integrity.test.sh", "14990-08 ... check10-test-manifest.txt") | asked |
| `knowledge-base/project/learnings/2026-12-31-opening-a-file-for-writing-emptied-it-before-my-script-read-it.md` | ask 3 ("14990-07-learning-open-for-writing-emptied-it-before-my-script-read-it.md") | asked |
| `plugins/soleur/test/fullsuite-merge-gate.test.ts` | ask 4 ("14990-08-self-check-failure-shows-the-reason.md (plugins/soleur/test/fullsuite-merge-gate.test.ts + plugins/soleur/test/fixtures/check10-test-manifest.txt)") | asked |
| `plugins/soleur/test/fixtures/check10-test-manifest.txt` | ask 4 | asked |
| `plugins/soleur/skills/ship/scripts/battery-owed.sh` | ask 5 ("14839-08-rely-on-ci-is-lost-when-the-plan-is-archived.md (plugins/soleur/skills/ship/scripts/battery-owed.sh + tests + ship skill/refs)") | asked |
| `plugins/soleur/test/ship-battery-owed.test.sh` | ask 5 | asked |
| `plugins/soleur/skills/ship/references/ci-run-diagnosis.md` | ask 5 ("+ ship skill/refs") | asked |
| `scripts/lib/test-contention.sh` | — | inferred — justification: CTO ruling T1 places the shared `tc_high_load_advisory` helper here so `tc_preamble()` stays AC9 byte-identical while both `test-all.sh` and `vitest-related.sh` share one implementation |
| `scripts/test-all.sh` | ask 5 (proposal 14839-08 item 3 names `scripts/test-all.sh`) | asked |
| `scripts/test-all-capacity-signal.test.sh` | — | inferred — justification: owns AC9 and `_TC_STUBBED_FNS` parity tests for `test-contention.sh` / `test-all.sh`, and tests the new `tc_high_load_advisory` helper |
| `apps/web-platform/scripts/vitest-related.sh` | ask 5 (proposal 14839-08 item 3 names `vitest-related.sh`) | asked |
| `apps/web-platform/test/vitest-related.test.sh` | — | inferred — justification: existing test suite for `vitest-related.sh`; must cover the high-load advisory and sandbox resilience |
| `scripts/merge-queue-jump.sh` | ask 6 ("14839-09-queue-jump-fails-for-a-queued-pr-and-hides-why.md (scripts/merge-queue-jump.sh + tests + ship/runbook refs)") | asked |
| `plugins/soleur/test/merge-queue-jump.test.sh` | ask 6 | asked |
| `knowledge-base/engineering/operations/runbooks/merge-queue-jump.md` | ask 6 | asked |
| `plugins/soleur/skills/ship/references/queue-mode.md` | ask 6 ("+ ship/runbook refs") | asked |
| `scripts/lib/deploy-window-start.sh` | ask 7 ("shared deploy-end start-time helper") | asked |
| `scripts/lib/deploy-window-start.test.sh` | ask 7 ("+ tests") | asked |
| `plugins/soleur/skills/ship/references/followthrough-stub-template.sh` | ask 7 | asked |
| `scripts/followthroughs/claude-5-6-watch-14844.sh` | ask 7 ("+ active followthrough scripts audit") | asked |
| `scripts/followthroughs/claude-5-6-watch-14844.test.sh` | ask 7 ("+ tests") | asked |
| `scripts/followthroughs/anthropic-double-bill-8611.sh` | ask 7 ("+ active followthrough scripts audit") | asked |
| `scripts/followthroughs/anthropic-double-bill-8611.test.sh` | ask 7 ("+ tests") | asked |
| `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` | ask 8 ("14958-02-run-the-link-test-on-a-review-fix.md (plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md)") | asked |
| `plugins/soleur/skills/ship/references/ready-run-wait.md` | asks 9, 10 ("15081-02", "15081-03") | asked |
| `plugins/soleur/test/ready-ratchet-lane-fence.test.sh` | asks 9, 10 | asked |
| `plugins/soleur/skills/one-shot/references/operator-constraints.md` | asks 5, 11 ("15081-04-full-ci-on-a-draft-by-manual-run.md (plugins/soleur/skills/one-shot/references/operator-constraints.md)") | asked |

### Split Assessment

- Subsystems touched: 4 — `apps/web-platform`, `knowledge-base`, `plugins/soleur`, `scripts`
- Planned files: 30 | Estimated changed lines: ~980
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — natural seam would separate (A) skill/reference/Check 10/ready-lane changes (proposals 1, 2, 3, 4, 8, 9, 10, 11) from (B) runtime script/follow-through changes (proposals 5, 6, 7); **retained as single PR 2** because the operator explicitly approved batching these exact 11 retrospective proposals into one cohesive PR (draft PR #15123).

## Acceptance Criteria

- [ ] **AC-1 (14990-01):** `plugins/soleur/skills/ship/references/merge-queue-dequeue.md` Recover step 4 instructs completing all unapproved local work (merging `origin/main`, resolving conflicts/fixes, running checks & `soleur:review`, pushing the dequeued branch, and checking queue-ahead conflicts) before stopping to ask the operator whether to re-arm/re-queue, without introducing any bare `gh pr merge ... --auto` span (`arm-check-sites.test.sh` `A1` passes).
- [ ] **AC-2 (14990-03):** `bash plugins/soleur/test/preflight-check10-suite-integrity.test.sh --manifest-only` runs Section 1b only (no `bun`, no new `FLOOR_OPENER_RE` violation), exits 0 on a clean tree, exits non-zero on a manifest/test-name mismatch, and exits 2 on unknown flags; `bash scripts/pre-push-ratchet-lane.sh --print-members` lists `check10-manifest`; `check10_manifest_reason()` uses pure bash `case` matching all 4 `SUITES` + manifest + integrity script (preserving Arm 26 L27 `LANE_NG -eq 6`); `MEMBER_FILES` excludes `check10-manifest`; `scripts/pre-push-ratchet-lane.test.sh` Arm 16 + Arm 26 + new rows pass with bumped `MIN_ASSERTED`.
- [ ] **AC-3 (14990-07):** `knowledge-base/project/learnings/2026-12-31-opening-a-file-for-writing-emptied-it-before-my-script-read-it.md` exists with valid YAML frontmatter (`date: 2026-12-31`, `category: workflow-issues`, `pr: 14990`), plain-English guidance, and a working relative link to section 5 (`#5-the--in-cmd--file-truncates-before-cmd-runs`) of `./2026-09-20-every-instrument-that-answered-instead-of-failing.md`.
- [ ] **AC-4 (14990-08):** `plugins/soleur/test/fullsuite-merge-gate.test.ts` formats `--self-check` exit failures with combined stdout+stderr (400-char cap), adds a passing unmerged-index fixture test (using `gitFixtureEnv`/`gitFixture`) proving `reason=unmerged-index` and `remedy:` appear in the failure message, adds the new test name in `LC_ALL=C` order to `plugins/soleur/test/fixtures/check10-test-manifest.txt` (347 lines), and ratchets `MIN_TESTS=450`, `MIN_MANIFEST_LINES=347`, and runtime `MIN_ASSERTIONS` in `preflight-check10-suite-integrity.test.sh`.
- [ ] **AC-5 (14839-08):** `battery-owed.sh` reads `ci-is-the-gate` from a single non-symlink archived `specs/archive/YYYYMMDD-HHMMSS-<branch>/session-state.md` only when live `specs/<branch>/session-state.md` (and live dir symlink) is absent (failing closed on 0, >=2, or symlinked matches; live always wins); `ci-run-diagnosis.md` reminds post-ready fixes not to run the full local battery under rely-on-CI without writing `--token-only` (`ship/SKILL.md` untouched, `T19h` `WANT_CALLERS19` green); `operator-constraints.md:19` notes archive persistence; `tc_high_load_advisory` in `scripts/lib/test-contention.sh` is wired into `scripts/test-all.sh` (post-`tc_preamble`, column-0 `tc_preamble` intact, `_TC_STUBBED_FNS` + fallback stub parity, AC9 byte-identical, 0 `T19h` forbidden tokens) and `apps/web-platform/scripts/vitest-related.sh` (`../../scripts/lib/test-contention.sh` after `cd`); `ship-battery-owed.test.sh`, `test-all-capacity-signal.test.sh`, and `vitest-related.test.sh` pass with bumped floors.
- [ ] **AC-6 (14839-09):** `scripts/merge-queue-jump.sh` preserves the A5-pinned not-armed `die` line and `--yes` arm verbatim, refuses upfront (and post-confirm) on `isInMergeQueue == true` referencing the runbook anchor without putting a literal `knowledge-base/` path on an executable line, refuses before confirmation (and post-confirm if HEAD moved) when any required check on HEAD is `FAILED`/`PENDING`/`ABSENT`, surfaces sanitized GraphQL error text (`<= 300` chars, no control bytes, `lint-shell-capture-exit.py` compliant), passes `plugins/soleur/test/merge-queue-jump.test.sh` (with default green stubs + `inqueue-refuse` replacing `inqueue-happy`), `arm-check-sites.test.sh`, and `test-affected-kb-consumers.test.sh`; `merge-queue-jump.md` + `queue-mode.md` document jumping when joining without violating `plugin-root-anchoring.test.ts` R2.
- [ ] **AC-7 (14839-10):** `scripts/lib/deploy-window-start.sh` implements `deploy_window_start_epoch <40-hex-sha>` (lowercase-normalized, no top-level `set -e`, prologue xtrace refusal rc 78, zero tempfiles, rc 0 epoch / rc 2 pending / rc 3 cannot establish, never guessing) and passes `scripts/lib/deploy-window-start.test.sh`; `followthrough-stub-template.sh` documents the helper, `secrets=GH_TOKEN`, and the 90-day Actions log ceiling; `claude-5-6-watch-14844.sh` uses the helper with mutual `GH_TOKEN`/vendor secret isolation (`FT14844_DEPLOY_END_EPOCH` test seam, `#14844` live issue directive updated with `GH_TOKEN` before merge); `anthropic-double-bill-8611.sh` uses verified deploy-end epoch `1790205257` (`FT8611_DEPLOY_END_EPOCH` seam) — both probe test suites pass with bumped floors and `grep -rn '+ 2700' scripts/followthroughs/claude-5-6-watch-14844.sh scripts/followthroughs/anthropic-double-bill-8611.sh` returns 0 hits.
- [ ] **AC-8 (14958-02):** `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` item 5 requires running the affected link/path test locally (with `$(git rev-parse --show-toplevel)/` anchor, no `${CLAUDE_PLUGIN_ROOT}/`) before pushing a review fix that edits markdown links or paths, with `review-tier-parity.test.ts` and `plugin-root-anchoring.test.ts` green.
- [ ] **AC-9 (15081-02 & 15081-03):** `plugins/soleur/skills/ship/references/ready-run-wait.md` runs `plugins/soleur/test/harness-parity-tree.test.ts` inside `ready-repo-guards` (2-space indented, `(cd "$(git rev-parse --show-toplevel)" && ...)` form) and requires waiting for the current commit's draft CI run to complete before reading non-`test` red jobs; `plugins/soleur/test/ready-ratchet-lane-fence.test.sh` passes with narrowed `G-A1`, `G-W1`, new pin/mutation rows (`'ci.y''ml'` split), and bumped `FLOOR`.
- [ ] **AC-10 (15081-04):** `plugins/soleur/skills/one-shot/references/operator-constraints.md` item 4 documents `gh workflow run ci.yml --ref <branch>` as today's manual full-CI option on a draft PR alongside `#13715`, with `ship-battery-owed.test.sh` `T19h`/`T21` and `harness-parity-tree.test.ts` green.
- [ ] **AC-11 (Budget & parity):** `scripts/lint-skill-body-budget.py`, `apps/web-platform/test/plugin-root-anchoring.test.ts`, `plugins/soleur/test/harness-parity-tree.test.ts`, `scripts/lint-orphan-test-suites.sh`, `scripts/lint-shell-trace-credential-refusal.py`, `scripts/lint-shell-capture-exit.py`, `scripts/lint-followthrough-varq-ban.sh`, `scripts/guard-vacuity-floor.test.sh`, and `scripts/test-affected-kb-consumers.test.sh` all pass in CI.

## Domain Review

**Domains relevant:** Engineering only (all 11 items are internal developer/agent workflow, test-guard, and operational-script improvements; zero Product/UI, Legal, Marketing, Finance, Data/Analytics, or Customer-facing surfaces). Three technical forks (`T1`, `T2`, `T3`) were ruled directly by `soleur:engineering:cto` on 2027-01-01 and persisted in `knowledge-base/project/specs/feat-one-shot-retro-proposals-pr2/decision-challenges.md`.

## Test Scenarios

- **unit (`plugins/soleur/test/preflight-check10-suite-integrity.test.sh --manifest-only`):** Runs Section 1b cleanly with no `bun` and `[[ "$cases" -eq 2 ]]` exit check, fails on a planted test-name mismatch, exits 2 on invalid flag.
- **integration (`scripts/pre-push-ratchet-lane.test.sh`):** Arm 16 bidirectional parity includes `check10-manifest`; Arm 26 L14 (`reason=no-trigger`), L27 (`LANE_NG -eq 6`), and `SUITES` source-parity pass; touching any Check 10 suite selects `check10-manifest`; touching `preflight-check10-suite-integrity.test.sh` does NOT suppress the full branch-tier run.
- **unit (`plugins/soleur/test/fullsuite-merge-gate.test.ts`):** `formatSelfCheckExitFailure` combines stdout+stderr capped at 400 chars; unmerged-index fixture test (using `gitFixtureEnv`/`gitFixture`) asserts `reason=unmerged-index` and `remedy:` in formatted failure message.
- **unit (`plugins/soleur/test/ship-battery-owed.test.sh`):** Archived `session-state.md` single match (flat & slash branch) → `SKIPPABLE`; live without token overrides archive → `OWED`; 2 archived matches → ambiguous `OWED`; symlinked archive/live dir/file → refused `OWED`; archived token + infra diff → `OWED` (`operator ci-is-the-gate set`); `T19h` & `T21` pins remain green.
- **unit (`scripts/test-all-capacity-signal.test.sh` & `apps/web-platform/test/vitest-related.test.sh`):** `tc_high_load_advisory` emits stdout line when `load1 > cores * mult`, silent when `<=` or `CI=1`, defaults safely on bad `TC_LOAD_WARN_MULT`, AC9 byte-identity unchanged, `_TC_STUBBED_FNS` parity green, `vitest-related.sh` works both with `../../scripts/lib/test-contention.sh` and in standalone sandbox without it.
- **unit (`plugins/soleur/test/merge-queue-jump.test.sh` & `arm-check-sites.test.sh`):** Default green REST stubs keep all 7 existing scenarios passing; `inqueue-refuse` & `post-confirm-inqueue-refuse` exit 1 with 0 mutations; `checks-green` succeeds; `checks-failing`, `checks-pending`, `checks-absent`, and `checks-recheck-on-head-move` exit 1 with 0 mutations; GraphQL `.errors[].message` and raw stderr fallback surfaced sanitized (single line, no control bytes, `<= 300` chars); A1 (`merge-queue-dequeue.md`) & A5 (`merge-queue-jump.sh`) pass.
- **unit (`scripts/lib/deploy-window-start.test.sh`):** Happy path (picking latest `verify-peer-deploy` by `max_by(.id | tonumber)` + uppercase SHA normalization), pending (`deploy-arm` rc 4 / job `in_progress` / missing on running arm → rc 2), error (`verify-peer-deploy` failed / absent on completed arm / `DEPLOY=failure` / bad SHA / missing `GH_TOKEN` / bad `completed_at` / `gh` failure → rc 3), xtrace refusal with `GH_TOKEN` set (rc 78), direct CLI vs sourced execution without forcing `set -e` on caller.
- **unit (`scripts/followthroughs/claude-5-6-watch-14844.test.sh` & `anthropic-double-bill-8611.test.sh`):** `#14844` probe drives `deploy_window_start_epoch` (rc 0/2/3 + missing `GH_TOKEN` + `FT14844_DEPLOY_END_EPOCH` override + asserts `GH_TOKEN` scrubbed before `query.sh`/`curl`); `#8611` probe uses verified `1790205257` default and fails closed on non-numeric `FT8611_DEPLOY_END_EPOCH`.
- **unit (`plugins/soleur/test/ready-ratchet-lane-fence.test.sh`):** Narrowed `G-A1` still catches shell repo-scanning suites and `${CLAUDE_PLUGIN_ROOT}/test/`, `G-W1` passes on 2-space indent, new census pin catches deletion/commenting of `harness-parity-tree.test.ts`, new draft-CI pin catches removal of completion-wait requirement.
