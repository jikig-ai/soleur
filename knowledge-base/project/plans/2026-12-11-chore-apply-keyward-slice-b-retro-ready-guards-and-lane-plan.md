---
title: "chore: apply the 12 approved keyward slice-B retrospective proposals (ready guards, ratchet lane, unpushed gate)"
type: chore
date: 2026-12-11
slug: chore-apply-keyward-slice-b-retro-ready-guards-and-lane
branch: feat-one-shot-retro-13762-guards-from-worktree
issue: 13762
closes: []
priority: p2
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

## Enhancement Summary

**Deepened on:** 2026-12-11
**Sections enhanced:** 9 (Technical Rulings, Phases 1, 3, 5, 8, Files to Edit, Guard Contract,
Acceptance Criteria, Test Scenarios, Scope Check)
**Agents used:** advisor consult (fable), soleur:engineering:cto (four follow-up rulings),
soleur:engineering:review:architecture-strategist, soleur:engineering:review:code-simplicity-reviewer,
soleur:engineering:review:test-design-reviewer, soleur:engineering:research:learnings-researcher, a
plan-sharp-edges catalogue pass, and a verify-the-negative / post-edit self-audit pass. The fan-out was
kept to these eight because the host is loaded (load 8-27 on 16 cores). No test suite was run.

### Key Improvements

1. **The selector reads the branch's own change list.** Lane members run in the scratch tree after the
   lane merges `origin/main` into it, so the lane now passes the pre-merge `$BRANCH_ALL` list via
   `--changed-from __BRANCH_ALL__`. The selector has no time budget of its own: the lane's
   `COND_TIMEOUT` kill and F3 decide. An enumerate-probe timeout exits 124, so it scores as TIMEOUT,
   not RED.
2. **The census registry covers what the selector cannot match.** It has `census` and `exclude` rows,
   six candidate suites (each confirmed at work time), and a completeness row (S15) using the
   selector's own regex. Census rows run first and the cap never cuts them, since every `ci.yml` edit
   hits the cap (43 suites name it).
3. **The UNMEASURED rule is tightened.** The lane prints `overloaded=yes|no` and the ready doc matches
   that token instead of recomputing load. A budget ABORT after an overloaded TIMEOUT carries
   `retry=load` before ` hint=`, and it shares UNMEASURED's single retry.
4. **The PR is split (CTO S1).** Phase 8 (the unpushed-gate hook) ships as its own PR. This PR,
   #13966, carries proposals 1-11.
5. **Test rows that could not fail were fixed.** Added the G-B5 decoy-cwd row; T-merged-5 now runs
   under an inconclusive trigger; the kill row is rewritten with a vacuity check, a `/proc` cmdline
   survivor check and a `setsid` control; added the `RLF_WRAPPER` seam and the 9.00/16 and
   mixed-TIMEOUT rows.

### New Considerations Discovered

- GNU `timeout` puts itself in its own process group, so nested bounds can outlive the lane's kill.
  The selector must use `timeout --foreground` or reap its children from a TERM trap. The kill row
  settles which.
- Existing fence mutation rows (`mrow 12/20/21`) replace exact strings in the verdict block. Edits
  there must keep those strings or update the rows.
- The PR #13884 commits cited (`c7ab39d9c4`, `cda15c0414`) are not reachable from main, which holds
  the squash `cf166524f6`. Durable artifacts cite the PR and the squash alongside them.
- The shared "Plugin root in this file" header appears in 39 files: 35 verbatim copies and 4
  variants.

## Overview

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).


Apply the twelve operator-approved session-retrospective proposals from the keyward slice-B run
(run id `feat-one-shot-keyward-slice-b-host-enroll-13762-20261210T103040Z`, PR #13884, merged
2026-12-11). They fix one defect class and its neighbours:

1. **False PASS before ready.** Three repo-scanning guards in `ready-run-wait.md` run under
   `${CLAUDE_PLUGIN_ROOT}`, which the loader sets to the *main checkout's* `plugins/soleur`. The
   suites derive `REPO_ROOT` from their own path, so they scanned main and passed a PR they never
   read; the ratchet lane (which runs from the worktree) then went RED.
2. **Workflow edits had no local consumer selection.** Two required shards went red after ready
   because nothing local selected the suites that parse the edited workflows.
3. **A killed lane member was called a branch defect.** A conditional member timed out at load
   21-85 on 16 cores; the verdict block said "fix it on the branch" and the agent had to grep the
   lane for its override variables.
4. **The unpushed-commits hook told the agent to push a merged branch** whose remote ref was gone.
5. Smaller items: the `ci-is-the-gate` SKIPPABLE message named only the lane, review seats left
   background suites running, and the rely-on-CI reply had no scope/capacity guidance.

The issue `#13762` is the keyward slice-B tracker the run served; this plan does **not** close it
(`closes: []`). PR #13966 (draft) is this branch's PR.

## Research Reconciliation — Spec vs. Codebase

| Proposal claim | Reality on this branch | Plan response |
|---|---|---|
| P1: re-anchor the three lines at `$(git rev-parse --show-toplevel)/plugins/soleur/...` | `apps/web-platform/test/plugin-root-anchoring.test.ts` guard 2 (`DYNAMIC_PREFIX_RES`, the `show-toplevel[)`"']*\/+(?:\.\/+)*plugins\/soleur\b` and `$(...)/plugins/soleur` forms) flags exactly that text in plugin markdown, "zero-tolerance, no allowlist" (ADR-179, #7450); the ratchet's ROOT_CD exemption (R5b) covers only a repo-root `scripts/<name>` operand, never `bash plugins/soleur/...` | The literal form would turn CI red. The three suites move behind a **repo-root wrapper** `scripts/ready-repo-scanning-guards.sh` invoked by its top-level path (the accepted shape of the existing `lint-skill-body-budget.py` and trio-census lines). Ruling F1. |
| P1: "check merge-pr/drain-prs mirrors" | Neither carries a copy of the three lines; both point at `ready-run-wait.md` by name (`merge-pr/SKILL.md`, `drain-prs/SKILL.md`) | Nothing to mirror; the fix in `ready-run-wait.md` reaches all three ready sites. |
| P3: "the suite that already reads ready-run-wait.md fences; ci-head-verdict.test.sh is the named consumer" | `ci-head-verdict.test.sh` reads R11/W16t fences; `plugins/soleur/test/ready-ratchet-lane-fence.test.sh` is the suite that extracts marker-delimited blocks verbatim and executes them; the guard fence has no markers today | New guard fence markers, and new rows in `ready-ratchet-lane-fence.test.sh` (ruling F2); R11/W16t selection is unchanged (the guard fence stays indented and contains no `git diff --quiet origin/main...HEAD`, no column-0 `OUT=$(mktemp)`). |
| P6: "until the selector exists, an explicit list is acceptable" | The selector ships in the same PR (P7) | Explicit-list fallback cut. |
| P9: "TIMEOUT counts as red=1" | Confirmed (`scripts/pre-push-ratchet-lane.sh` dispatch block `124|137) mv=TIMEOUT`; `members_red` counts every non-PASS); `ready-ratchet-lane-fence.test.sh` R19 pins "a member that TIMED OUT is classified like a RED one (branch-red line)" | R19 is rewritten to the new contract (intended behaviour change), not deleted. |
| P12: "the hook also blocked load-wait loops 4 times" | The hook gates only merge-triggered commands (`GH_MERGE_SHAPE`, `command_merge_lexed` rc 0/3, or inconclusive raw `gh`+`merge` evidence); a wait loop is blocked only when its text carries merge evidence | Test 3 is written as a merge-shaped wait loop (an `until` loop that ends in `gh pr merge N --squash --auto`) with an unpushed commit on a live remote branch — still DENY. The trigger grammar is untouched (that is pending proposal 13916-04 (a), not applied). |
| P11 item 2 references `review-fanout-load-cap` | That proposal was **rejected** | Item 2 keeps only "state host capacity as a number in the brief"; no wave sizing, no seat cap mechanism. |

## Research Insights

**Premise validation.** #13762 OPEN (keyward slice B tracker), PR #13884 MERGED 2026-12-11T02:33Z,
#13718 OPEN (merge-pr/drain-prs ready sites not wired to the lane), #13456 OPEN (move this hook onto
`lib/gh-merge-anchor.sh`), #13898 OPEN (server-only diff misses infra suites, same class as P6/P7).
Collision pre-check (`collision-precheck.sh 13762`): only PR #13966 (this branch's draft) names the
issue; two foreign `test-all.sh` processes belong to an unrelated worktree
(`feat-credential-broker-pr3b2-11637`) — no scope overlap, but they explain the host load (26.8 on
16 cores at 12:35Z). Open PRs touching the target files: only #13287 (`ready-run-wait.md`,
learnings follow-up) — rebase risk, no semantic overlap. All cited file paths exist on this branch.

**Property List (Phase 0.6b).**

- PR1 — The pre-ready repo-scanning guards verify the checkout being readied: their local verdict
  equals the lane/CI verdict on the same head.
- PR2 — The rule "a suite that derives its root from its own path runs from the checkout under
  test; `${CLAUDE_PLUGIN_ROOT}` names plugin scripts only" is stated where the readying agent reads it
  (skill-enforced, no `AGENTS.rules.md` growth).
- PR3 — An edit that re-anchors a repo-scanning guard at the plugin root, or lets its argv drift
  from the lane member's argv, turns a test red.
- PR4 — The incident and its prevention pointers are a findable learning.
- PR5 — "Plugin root" has one glossary sense, pointing at its definer.
- PR6 — A diff that adds, deletes or edits a file under `.github/workflows/` runs the suites that
  read those workflows before ready.
- PR7 — The workflow→suite mapping is mechanical and fails closed (named reason) when its census
  registry is missing.
- PR8 — The SKIPPABLE (`ci-is-the-gate`) message names every pre-ready obligation that remains.
- PR9 — A lane member killed at its timeout on an overloaded host is reported as unmeasured with a
  named retry remedy, never as a branch defect; ready still happens only on PASS.
- PR10 — Review seats finish in the foreground, bound every suite run, and never run whole-repo
  batteries.
- PR11 — The rely-on-CI reply and the resume brief state the exact scope of "rely on CI" and the
  host's capacity as a number.
- PR12 — The unpushed gate never tells the agent to push a branch whose remote ref is gone, never
  blocks a non-merge command because that fetch failed, and still blocks a real merge with unpushed
  commits on a live branch.

**Cut List (Phase 0.6b).**

- P1's literal `$(git rev-parse --show-toplevel)/plugins/soleur/...` operands → PR1 → replaced by
  the wrapper; the literal form is forbidden by `plugin-root-anchoring.test.ts` guard 2.
- P6's explicit three-suite member list → PR6 → covered by the P7 selector shipping in the same PR.
- P7's optional second consumer ("the battery's affected selection") → PR6 → CI runs the full
  battery at ready; the lane member plus the ready bullet already buy PR6.
- P6's operator alternative (token-sweep registry rows) → PR6 → keys on text, would miss a
  ceiling-arithmetic break; the operator approved the member.
- P10's seat-side hook refusing `run_in_background` → PR10 → the proposal itself marks harness
  support unknown; the shared brief item is the approved mechanism.
- P10's optional one-line mirrors in `test-design-reviewer` / `security-sentinel` agent bodies →
  PR10 → optional; those agents run outside review too, and every review seat already receives the
  base brief whole.
- P11 item 2's wave sizing (`review-fanout-load-cap`) → rejected proposal; only the capacity
  number in the brief stays.

**Value-proposition measurement (Phase 0.6c).** The saving the proposals claim is measured in the
source transcript, not asserted: one red lane cycle `seconds=455` (P1), two wasted lane runs
`seconds=1009` and `seconds=1846` (P9), one full CI cycle plus two fix commits and a 36-minute seat
(`duration_ms` 2171889) (P6/P10). Consumer suite costs from `scripts/suite-durations.tsv` (ms):
`pr-fanout-ledger.test.sh` 40244, `main-health-monitor-workflow.test.sh` 7773,
`diagnose-inngest-verify-workflow.test.sh` 173, `fixture-relative-assert.test.sh` 24802,
`fixture-env-adoption.test.sh` 12101, `scripts/lint-ratchet-ruff-live` 3251.

**Relevant files (content anchors).**

- `plugins/soleur/skills/ship/references/ready-run-wait.md` — header "**Plugin root in this
  file:**"; "## Before `gh pr ready`: the repo-wide guards" first indented fence (the three
  `${CLAUDE_PLUGIN_ROOT}` lines); "### Last guard: the ratchet lane must print PASS" step 3
  `<!-- ready-ratchet-lane-verdict:start -->` block (`READY_LANE branch-red member=`) and the bullet
  list after it.
- `scripts/pre-push-ratchet-lane.sh` — `COND_TIMEOUT="${PREPUSH_LANE_CONDITIONAL_TIMEOUT:-900}"`,
  `LANE_BUDGET="${PREPUSH_LANE_BUDGET:-1800}"`, `# __LANE_MEMBERS_BEGIN__` table (16 rows: 14 fast, 2
  conditional), `conditional_reason()` case arms, `# __DISPATCH_BLOCK_BEGIN__` `124|137) mv=TIMEOUT`
  (member-table loop and branch-tier loop), terminal `verdict_out` chain, header "RECEIPT." and
  "TEST SEAMS." paragraphs.
- `scripts/pre-push-ratchet-lane.test.sh` — Arm 16 `EXPECTED` heredoc (`name|tier|argv|src:spec`,
  src ∈ `ci|suite|glob|probe`; argv may not contain `|` or `"`), reverse parity, L14 (every shipped
  conditional name prints `reason=no-trigger` on an empty diff and never `unknown-member-trigger`),
  the member-timeout arm (`PREPUSH_LANE_MEMBER_TIMEOUT=2`) and arm 15c (rc 137 → TIMEOUT → RED),
  `MIN_ASSERTED=190`.
- `plugins/soleur/test/ready-ratchet-lane-fence.test.sh` — extracts the five marker blocks
  verbatim; R19 (TIMEOUT → branch-red).
- `plugins/soleur/test/ci-head-verdict.test.sh` — `row_R11` (first column-0 fence starting
  `OUT=$(mktemp)`), `row_W16t` (first indented fence containing `git diff --quiet origin/main...HEAD`).
- `plugins/soleur/skills/ship/scripts/battery-owed.sh` — the `skippable "operator declared CI the
  gate ..."` call; `plugins/soleur/test/ship-battery-owed.test.sh` T19b-lane asserts the substring
  `repo-wide ratchet lane is still owed before ready` (keep it).
- `plugins/soleur/skills/review/references/seat-brief-base.md` — numbered items 1-5;
  `plugins/soleur/skills/review/test/seat-brief-base.test.sh` `PINS=(...)`, `NUM_ITEMS=5`, mutation
  rows `M-item4`.
- `plugins/soleur/skills/ship/references/rely-on-ci-reply.md` — items 1-4 and the **Why:** line.
- `.claude/hooks/ship-unpushed-commits-gate.sh` — header "Fail-closed conditions", the
  `if ! git -C "$WORK_DIR" fetch --no-tags origin "$CURRENT_BRANCH"` arm and its `_deny_json`
  ("cannot verify unpushed commits against a stale tracking ref"); `MERGE_TRIGGERED` assignment
  chain. Test: `.claude/hooks/ship-unpushed-commits-gate.test.sh` (glob-registered; T9 =
  unreachable-URL fetch failure → DENY, asserts `*"git fetch"*`).
- `plugins/soleur/scripts/changed-paths.sh` — the converted changed-path reader (`-z`,
  `--no-renames`, `--ignore-submodules=none`, `--match` rc 0 / 42 / 2). Any new `--name-only` /
  `--name-status` reader under `scripts/` is in the `cpr-name-only` token sweep and the
  `changed-path-readers.test.sh` sentinel census; reuse the helper instead.
- `plugins/soleur/test/pr-fanout-ledger.test.sh` — glob-all census over `.github/workflows/`
  (`WF_DIR`, override `PR_FANOUT_WORKFLOWS_DIR`). `plugins/soleur/test/main-health-monitor-workflow.test.sh`
  — named-file reader (`WF=.../main-health-monitor.yml`, also names `infra-validation.yml`, `ci.yml`).
- `scripts/token-sweep-registry.tsv` — `w4-plugin-root` (ERE `CLAUDE_PLUGIN_ROOT|...`, scope
  `plugins/soleur/**/*.md`) selects `plugin-root-anchoring.test.ts` for this diff;
  `t19h-gate-or-skip` (`ci-is-the-gate`, scope incl. `plugins/soleur/skills`) selects
  `ship-battery-owed.test.sh` if a changed line names the token.
- Registration: `plugins/soleur/test/*.test.sh`, `plugins/soleur/skills/*/test/*.test.sh`,
  `.claude/hooks/*.test.sh` and `scripts/lib/*.test.sh` are glob-discovered by `scripts/test-all.sh`
  (`SUITE_GLOBS`); top-level `scripts/*.test.sh` need an explicit `run_suite` line inside the
  `want_scripts` block, a `scripts/suite-shard-legs.tsv` row (regenerate with
  `scripts/regenerate-shard-manifest.py`) and an `AFFECTED_<LABEL>_PATHS` block per the
  registration-only rule in `scripts/lib/test-affected-paths.sh` (header "HOW TO ADD A
  CLASSIFICATION" and the REGISTRATION-ONLY paragraph). The orphan lint
  (`scripts/lint-orphan-test-suites.sh`) reads `git ls-files '*.test.sh'`, so a new suite must be
  committed before the lint can see it.
- `ADR-242` records the lane's receipt contract (exit codes, verdict enum) in its 2026-10-01 (#9400)
  and 2026-12-08 (#13707) amendments — a new verdict state is an amendment (Phase 2.10).
- Skill body budget: only ten lifecycle `SKILL.md` files are budgeted
  (`plugins/soleur/test/skill-body-budget.json`); none of the files this plan edits is. `ship/SKILL.md`
  has 82 bytes headroom and is **not** edited.

**Institutional learnings applied.**

- `knowledge-base/project/learnings/best-practices/2026-07-08-plugin-root-migration-ac-grep-scope-and-anchor-preservation.md`
  — the `show-toplevel` fallback for a *plugin* script is the attack vector (ADR-179): the wrapper
  must never call a plugin script through `${CLAUDE_PLUGIN_ROOT}`-substitutes; it names only the
  plugin-tree paths CI itself runs by relative argv.
- `knowledge-base/project/learnings/2026-12-10-a-census-over-the-server-tree-stayed-red-through-every-review-round-because-no-local-gate-selected-it.md`
  — a path-selected gate covers suites near the change, not suites that read the changed tree
  (the P6/P7 class).
- `knowledge-base/project/learnings/2026-11-11-a-deferred-battery-and-a-draft-light-ci-left-the-repo-wide-guards-for-the-ready-run.md`
  — the origin of the repo-wide guard list.
- `knowledge-base/project/learnings/2026-12-04-the-operator-asked-to-rely-on-ci-and-i-answered-only-in-my-thinking.md`
  and `2026-12-03-operator-ci-directive-must-be-written-as-token.md` — rely-on-CI reply contract.
- `knowledge-base/project/learnings/test-failures/2026-12-10-ratchet-lane-pr-gated-enumerate-and-sharded-live-parity.md`
  — lane parity probes must unset `SCRIPTS_SHARD`/`TEST_GROUP`.
- `knowledge-base/project/learnings/test-failures/2026-06-12-hook-test-passes-on-worktree-fails-on-main-cwd.md`
  — pass `cwd` explicitly in hook tests.
- `knowledge-base/project/learnings/2026-10-04-a-new-suite-is-invisible-to-repo-ratchets-until-tracked-and-my-fix-moved-the-event-behind-a-hang.md`
  — commit new suites before running repo ratchets.

**CLAUDE.md conventions.** Work only inside the worktree; never `git stash`; bound every command's
output; synthesized fixtures only (`cq-test-fixtures-synthesized-only`); content anchors, not line
numbers (`cq-cite-content-anchor-not-line-number`); no `AGENTS.rules.md` growth (the always-loaded
corpus was at `B_ALWAYS=44482` against a 46000-byte ratchet in the source run).

## Technical Rulings

Every fork was ruled by the CTO agent on 2026-12-11; rows are persisted in
`knowledge-base/project/specs/feat-one-shot-retro-13762-guards-from-worktree/decision-challenges.md`.

- **F1** — wrapper `scripts/ready-repo-scanning-guards.sh`, called by its top-level path; the
  "plugin root governs plugin scripts, not repo suites" clause goes in the **guard bullet**, not the
  shared header (35 verbatim copies plus 4 variants across 39 files —
  `git grep -l '^\*\*Plugin root in this file:\*\*' -- plugins/soleur | wc -l` — would drift). This narrows proposal 1's header placement only.
- **F2** — the parity/behaviour rows extend `plugins/soleur/test/ready-ratchet-lane-fence.test.sh`
  (marker block `ready-repo-guards`); no new suite.
- **F3** — terminal verdict `UNMEASURED`, **exit 3**; overloaded = load1 **>** cores at the timeout;
  a TIMEOUT at load ≤ cores, or with load/cores unreadable, stays RED (R19 kept for that case); one
  rule for fast, conditional and branch tiers; one retry with
  `PREPUSH_LANE_MEMBER_TIMEOUT=600 PREPUSH_LANE_CONDITIONAL_TIMEOUT=1800 PREPUSH_LANE_BUDGET=3600`;
  a second UNMEASURED leaves the PR a draft.
- **F4** — selector enumerates candidates through `scripts/test-all.sh --enumerate-commands`
  (`SOLEUR_TEST_FORCE_ALL=1`, the lane's own probe), matches the fixed string
  `.github/workflows/<basename>`, adds the census registry rows, runs `scripts`-group selections
  only (others SKIP `needs-deps` / `rows-split`), caps at 12 with a printed `truncated` line,
  excludes branch-touched suites (the branch tier owns them), fails closed (exit 2). Lane row [Amended at review, F4'' (decision-challenges.md): the branch-tier skip was removed; a branch-touched consumer is selected and run, S18 pins it.]
  classified `probe:`. Trigger on the branch diff only. The ready bullet describes the member; it
  does not run the selector a second time. A comment on #13718 records that merge-pr/drain-prs do
  not get it yet.
- **F4a'/F4b'/F3a** (follow-up, after a scoped advisor consult) — the lane feeds the selector its
  pre-merge branch list (`--changed-from __BRANCH_ALL__`, `printf %q`-quoted) because members run in
  the merged scratch; the selector has **no** time budget (the lane's `COND_TIMEOUT` kill decides,
  via F3) and bounds each enumerate probe at 90 s; a budget ABORT preceded by an overloaded TIMEOUT
  carries `retry=load` before `hint=`, sharing UNMEASURED's single retry. These supersede F4's
  `--base __BASE__ ... --budget 840` row.
- **F4b''/F4d/F4e/S1** (final batch) — enumerate-probe timeout exits 124, other probe failures exit 2;
  census registry gains `exclude` rows and the six confirmed candidates with completeness row S15;
  census rows run first and are never capped; Phase 8 splits into its own PR.
- **F4b** — the selector's suite is `scripts/workflow-consumer-suites.test.sh`, registered by an
  explicit `run_suite` line + shard row + AFFECTED block.
- **F5** — `GIT_TERMINAL_PROMPT=0 timeout 20 git ls-remote --exit-code origin refs/heads/<branch>`
  (full refname, never `--heads <branch>`); rc 2 + inconclusive trigger → allow with a note; rc 2 +
  definite merge → deny with no `git push`, naming the fresh-worktree recovery; any other rc →
  today's deny.
- **F6** — numbered item 6 **Run discipline.** appended, pinned, `NUM_ITEMS=6`.
- **F7** — admit "Plugin root"; cite `c7ab39d9c4` as the *corrective* commit and `cda15c0414` as the
  head the false PASS cleared (verified: PR #13884 `ready_for_review` at 23:23:59Z came after
  `c7ab39d9c4` at 22:41:59Z, so the lane — not CI — caught it). Both are PR #13884 branch commits, not reachable from
  main (squash-merged as `cf166524f6`); durable artifacts cite the PR and the squash beside them.

## Implementation Phases

Write each guard's failing rows (Guard Contract matrices below) before the code they test
(`cq-write-failing-tests-before`). Commit new suites before running the orphan lint.

### Phase 1 — Ready guards run from the checkout (P1, P2, P3)

1. **Wrapper `scripts/ready-repo-scanning-guards.sh`** (new, executable). Finds its top from
   `BASH_SOURCE` (`TOP="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"`), never from `git rev-parse`;
   `cd "$TOP"`; runs a fixed table between `# __READY_GUARDS_BEGIN__` / `# __READY_GUARDS_END__`,
   argv byte-equal to CI's registration:
   - `fixture-relative-assert|bash plugins/soleur/test/fixture-relative-assert.test.sh`
   - `fixture-env-adoption|bash plugins/soleur/test/fixture-env-adoption.test.sh`
   - `lint-ratchet-ruff|python3 plugins/soleur/scripts/lint-ratchet.py ruff --check`
     (`run_suite "scripts/lint-ratchet-ruff-live"` in `scripts/test-all.sh`)

   Runs all three (never stops at the first red), stdin `< /dev/null`, one line each:
   `READY_REPO_GUARD name=<n> verdict=PASS|RED rc=<rc>`; terminal
   `READY_REPO_GUARDS verdict=PASS|RED ran=<k> tree=<TOP>` (printing the tree it scanned is the
   learning's "make the check print the tree it read"); exit 1 if any row is red; `ran=0` with a
   non-empty table is exit 2 (vacuity). When `plugins/soleur/test/` is absent it prints
   `READY_REPO_GUARDS verdict=SKIP reason=absent tree=<TOP>` and exits 0 — the only SKIP.
   `--print-rows` prints the table and exits without running anything. It runs
   `plugins/soleur/test/*.test.sh` and `plugins/soleur/scripts/lint-ratchet.py` from the checkout by
   CI's own relative argv — the only plugin-tree paths it names, pinned by G-P1 — and never a script
   the loader supplies through `${CLAUDE_PLUGIN_ROOT}` (ADR-179; learning
   `best-practices/2026-07-08-plugin-root-migration-ac-grep-scope-and-anchor-preservation.md`).
   No `producer | grep -q` (grep-q-pipe-guard sweeps every extension).
2. **`ready-run-wait.md`, guard fence.** Replace the three `${CLAUDE_PLUGIN_ROOT}` lines with
   `bash "$(git rev-parse --show-toplevel)/scripts/ready-repo-scanning-guards.sh"`, keeping the other
   four lines and the fence's indentation. Put `<!-- ready-repo-guards:start -->` /
   `<!-- ready-repo-guards:end -->` on their own lines immediately outside the fence, at the
   bullet's indentation. Do not add `OUT=$(mktemp)` or `git diff --quiet origin/main...HEAD` to it.
3. **`ready-run-wait.md`, the bullet "Run the heavy guards by name from the repo root"** — keep the
   bullet's opening words (other suites quote bullet titles, e.g. `terraform-drift-step-order.test.sh`
   T8) and append the skill-enforced rule (P2): "A suite or lint that derives its repository root
   from its own location verifies whichever tree it sits in, so the wrapper line runs it from the
   worktree being readied, by its path under `git rev-parse --show-toplevel`. That form tests the
   checked-out code on purpose and is not a plugin root: never use it to reach a script the
   loader supplies (`${CLAUDE_PLUGIN_ROOT}/scripts/…`), and never repoint `${CLAUDE_PLUGIN_ROOT}` at the worktree to run a repository
   suite. A PASS from the plugin root's copy says nothing about the PR. In a repo without the
   wrapper, this guard does not apply." **Why:** PR #13884 — 63/63 PASS from the main checkout's
   copy, then the lane went RED (`seconds=455`) on the same head.
4. **Header untouched** (F1b). The bullet sentence above carries the clarification.
5. **`plugins/soleur/test/ready-ratchet-lane-fence.test.sh`** — new rows (Guard 1 matrix):
   - `G-E1` extraction: the `ready-repo-guards` block extracts non-empty (FAIL, never SKIP, when
     missing). Must-PASS non-canonical row: a prefixed form (`READY_X=1 bash "$(git rev-parse
     --show-toplevel)/scripts/ready-repo-scanning-guards.sh"`) is still extracted and anchored
     (learning `2026-10-06-a-line-anchored-extractor-cannot-see-a-prefixed-assignment.md`).
   - `G-A1` anchor: among the block's **non-comment** lines, the only one naming
     `ready-repo-scanning-guards.sh` (content anchor) is the top-level form — a comment carrying the
     canonical spelling must not satisfy it (learning
     `test-failures/2026-09-19-every-guard-i-shipped-pinned-spelling-not-the-executed-program.md`;
     behaviour stays with G-B1); no block line names `${CLAUDE_PLUGIN_ROOT}/test/` or
     `${CLAUDE_PLUGIN_ROOT}/scripts/lint-ratchet.py`.
   - `G-P1`/`G-P2` call the real `test-all.sh --enumerate-commands` and `--print-members` bounded
     (`timeout 120`) under `env -u SCRIPTS_SHARD -u TEST_GROUP`; a timeout is FAIL, never SKIP.
   - `G-P1` CI parity: each wrapper row's argv (`--print-rows`) equals a `SUITE_COMMAND` record of
     `SOLEUR_TEST_FORCE_ALL=1 bash scripts/test-all.sh --enumerate-commands <group>` (with
     `SCRIPTS_SHARD` / `TEST_GROUP` unset — learning `2026-12-10-ratchet-lane-pr-gated-enumerate-and-sharded-live-parity.md`).
   - `G-P2` lane parity: for every wrapper row whose name is a lane member
     (`bash scripts/pre-push-ratchet-lane.sh --print-members`), argv equal byte-for-byte (today:
     `fixture-relative-assert`).
   - `G-B1` behaviour: synthesized scratch repo (hooks path = only `pre-commit`, discovery ceiling,
     pinned identity) holding a copy of the wrapper and stub suites at the three paths that print
     `SCANNED=<their resolved repo root>`; `CLAUDE_PLUGIN_ROOT` points at a decoy tree whose look-alike
     stubs print `SCANNED=DECOY`. Run the extracted wrapper line (only `PR_NUMBER`-style
     substitution, as the suite already does) from the scratch repo: three `SCANNED=<scratch>` lines,
     zero `DECOY`.
   - `G-B2` absent tree → `verdict=SKIP reason=absent`, rc 0. `G-B3` the red stub in **position 1** →
     rc 1, rows 2 and 3 still ran (second-member row). `G-B4` a non-empty table that parses to zero
     rows → rc 2 (`ran=0`). `G-B5` run the scratch wrapper by absolute path with cwd set to a
     separate decoy git repo → three `SCANNED=<scratch>` lines (the only row that reds a wrapper
     deriving TOP from the caller's cwd).
   - `G-W1` R11/W16t non-interference: the marker block is indented, contains no
     `git diff --quiet origin/main...HEAD`, and its first body line is not `OUT=$(mktemp)`.
   - New `RLF_WRAPPER` seam (default `scripts/ready-repo-scanning-guards.sh`) read by G-P1, G-P2 and
     G-B*, so wrapper mutations (GM2, GM4, Guard 1 rows 3-6) run on a copy exactly as doc mutations
     run on an `RLF_DOC` copy; `AFFECTED_PLUGINS_SOLEUR_TEST_READY_RATCHET_LANE_FENCE_TEST_SH_PATHS`
     also gains `scripts/pre-push-ratchet-lane.sh` (G-P2 reads `--print-members`).
   - Mutation rows on doc/wrapper copies (`RLF_DOC=<mutant>` / `RLF_WRAPPER=<mutant>`):
     `GM1` restore `bash "${CLAUDE_PLUGIN_ROOT}/test/fixture-relative-assert.test.sh"` → `G-A1` and
     `G-B1` red; `GM2` change the wrapper's fixture-relative-assert argv → `G-P2` red; `GM3` delete the
     markers → `G-E1` red; `GM4` make the wrapper stop after the first row → `G-B3` red.
   - Accounting: add `guards:ready-repo-guards` to the `for bm in …` marker-extraction loop; GM3 is
     its own `mrow` replacing `<!-- ready-repo-guards:` (the existing `mrow 6` strips only the
     `ready-ratchet-lane-` prefix and cannot delete these markers); raise `FLOOR=106` by exactly the
     number of rows added and update the driver header's row-count arithmetic comment.
   - Add `scripts/ready-repo-scanning-guards.sh` to
     `AFFECTED_PLUGINS_SOLEUR_TEST_READY_RATCHET_LANE_FENCE_TEST_SH_PATHS` in
     `scripts/lib/test-affected-paths.sh`.

### Phase 2 — Learning and glossary (P4, P5)

6. **Learning** `knowledge-base/project/learnings/2026-12-11-a-ready-guard-run-from-the-plugin-root-scanned-the-main-checkout.md`
   from the proposal outline. Frontmatter per `plugins/soleur/skills/compound-capture/schema.yaml`
   (`module`, `date`, `problem_type`, `component`, `symptoms`, `root_cause`, `resolution_type`,
   `severity`, `tags`) plus `issue: 13762`, `pr: 13884`. Prevention names this PR's three mechanisms
   (wrapper + fence rows, `workflow-consumers` member, `UNMEASURED` verdict). Key insight: "A PASS is
   only evidence about the tree the check read."
7. **Glossary entry `**Plugin root**:`** in `knowledge-base/project/glossary.md`, pointer format per
   `plugins/soleur/skills/kb-glossary/references/glossary-format.md`: the body names the definer
   (`plugins/soleur/skills/ship/references/ready-run-wait.md` header "Plugin root in this file", and
   the repository-suite sentence of its "Run the heavy guards" bullet; ADR-179); in the Soleur repo it
   is the main checkout's `plugins/soleur`. `_Avoid_:` calling `<worktree>/plugins/soleur` the plugin
   root, and repointing the root at it to run a repository suite (corrective branch commit `c7ab39d9c4` of PR #13884 — unreachable from main, which carries
   the squash `cf166524f6`; cite both so the pointer survives branch GC,
   PR #13884). Insert near the other machinery entries; do not restate the definition.

### Phase 3 — Workflow-consumer selection (P6, P7)

8. **Census registry `scripts/workflow-consumer-census.tsv`** (new; CTO F4d): header
   `kind<TAB>suite<TAB>why`; row kinds `census` (reads the whole `.github/workflows/` tree) and
   `exclude` (matches the directory-read idiom but is not a consumer; empty reason = red). Seed
   `census` rows, each only after a work-time read confirms it reads the directory (grep hits are
   not proof): `plugins/soleur/test/pr-fanout-ledger.test.sh` (WF_DIR),
   `merge-effect-class-parity.test.sh` (MEC_WORKFLOWS_DIR), `ci-path-gating.test.sh` (A5),
   `required-checks-merge-group-coverage.test.sh` (MGC_WORKFLOWS_DIR),
   `scripts/actions-event-policy.test.sh`, `lint-bot-synthetic-completeness.test.sh` (locate each with
   `git ls-files '*<name>'`); a candidate the read disproves becomes an `exclude` row with its reason.
9. **Selector `scripts/workflow-consumer-suites.sh`** (new):
   `workflow-consumer-suites.sh (--base <ref> | --changed-from <file>) [--run] [--cap N]`
   (F4a/F4b': the lane passes `--changed-from`, standalone use passes `--base`; there is no
   selector-side budget).
   1. Registry first: absent, unreadable or header-less → `WORKFLOW_CONSUMERS blocked reason=registry-missing`,
      exit 2, no `selected=` line. A row naming an untracked path → `status=missing`, exit 2.
   2. Changed workflows. **`--changed-from <file>`** (the lane): read the lane's own branch-side
      list (`$BRANCH_ALL`, already NUL-safe, deletions and both rename sides included) and keep lines
      under `.github/workflows/`; an unreadable file → `blocked reason=changed-list-unreadable`, exit 2.
      This is required because lane members run in the scratch tree AFTER the lane merged
      `origin/main` into it, so a re-diff against scratch `HEAD` (the merge commit) would also list
      every workflow main changed since the fork — main's consumers would eat the cap and main-red
      suites would be blamed on the branch. **`--base <ref>`** (standalone): `bash
      plugins/soleur/scripts/changed-paths.sh --match '^\.github/workflows/' <base> HEAD` (rc 0 matches;
      42 none; any other rc → `blocked reason=diff-failed`, exit 2); the `--changed-from` list is
      read newline-delimited. No match on either path →
      `WORKFLOW_CONSUMERS selected=0`, exit 0. No new `--name-only`/`--name-status` site (that would
      enter the `cpr-name-only` census).
   3. Candidates: `SUITE_COMMAND` records of `SOLEUR_TEST_FORCE_ALL=1 bash scripts/test-all.sh --enumerate-commands <group>`
      for each group, parsed without unquoted expansion; each probe bounded at
      `WORKFLOW_CONSUMERS_PROBE_TIMEOUT` (default 90 s, the lane's own probe bound; a pin row asserts
      the default) and run with `timeout --foreground` so a lane kill reaches it. A probe ending rc
      124/137 prints `WORKFLOW_CONSUMERS probe-timeout group=<g> bound=<n>s`, runs nothing (no partial
      selection) and exits **124**, so the lane scores TIMEOUT and F3's load rule decides (CTO F4b'');
      any other probe failure, or a probe printing no `SUITE_COMMAND` records →
      `blocked reason=enumerate-failed`, exit 2. `SOLEUR_TEST_FORCE_ALL=1` is set inline on the probe
      command only, never exported to the `--run` suites. A candidate is selected when its suite file contains the fixed string
      `.github/workflows/<basename>` for a changed workflow (`grep -F`, reading a file, never
      `producer | grep -q`), or when it is a census row.
   4. Exclude suites the branch diff touches (`reason=branch-tier`, read from the same changed list). Non-`scripts` groups print [Amended at review, F4'' (decision-challenges.md): the branch-tier skip was removed; a branch-touched consumer is selected and run, S18 pins it.]
      `WORKFLOW_CONSUMERS suite=<p> verdict=SKIP reason=needs-deps`; `--rows`-split batteries
      `reason=rows-split`.
   5. Output, token-sweep shape: `WORKFLOW_CONSUMERS suite=<path> workflow=<basename>|census run=<argv>`
      then `WORKFLOW_CONSUMERS selected=<n>`. Ordering (CTO F4e): census rows first and never cut by
      the cap; name-matched suites fill the remaining cap in enumerate order (if census rows alone
      reach the cap, the cap applies only to name-matched suites); a suite that is both runs once, as
      census. Past `--cap` print `WORKFLOW_CONSUMERS truncated cap=<N> remaining=<n>` (not red;
      visible). 43 tracked suites name `.github/workflows/ci.yml`, so a `ci.yml` edit always truncates.
      Census suites are uncapped and can still reach the lane's kill bound — that is a TIMEOUT for F3.
   5b. The directory-read idiom regex (`WORKFLOWS_DIR`, `\.github/workflows/\*`, `\.github/workflows"`)
      is defined once in the selector and exported via `--print-idiom` for S15; any probe exit other
      than its documented codes (e.g. 127/128 from a missing binary) is exit 2 with a named reason,
      never `selected=0` (learning `2026-07-30-every-green-signal-i-had-certified-a-gate-with-six-fail-open-paths.md`).
   6. `--run`: print `WORKFLOW_CONSUMERS running: <suite>` before each dispatch (a log cut by the
      lane's kill then names the suite in flight), run each `run=` from the repo top with
      `< /dev/null`, `WORKFLOW_CONSUMERS red: <run>` per failure; exit 0 all passed or nothing
      selected, 1 a selected suite red, 2 fail-closed. No selector budget: the lane's
      `COND_TIMEOUT` kill scores TIMEOUT, so F3 decides RED vs UNMEASURED and the F3 retry's raised
      bound actually reaches it (a selector budget below `COND_TIMEOUT` would PASS on a prefix — the
      false-PASS class this PR removes).
10. **Lane member** in `scripts/pre-push-ratchet-lane.sh`:
    `"workflow-consumers|conditional|bash scripts/workflow-consumer-suites.sh --changed-from __BRANCH_ALL__ --run --cap 12"`
    (no `|` or `"` in argv). New placeholder `__BRANCH_ALL__`, expanded in the same step as
    `__BASE__` to `$(printf %q "$BRANCH_ALL")` (the path comes from `mktemp` and the argv goes
    through `bash -c`); a copy of the empty-`$BASE` guard gives `SKIP reason=no-merge-base` for it.
    `$BRANCH_ALL` is newline-delimited (the lane converts NUL to newline) and computed before the
    in-scratch merge. Documented in the member-table comment.
    `conditional_reason` gains a `workflow-consumers)` arm before the kb fallback: no merge base →
    rc 1 with `no-merge-base` (the cause stays visible, as for kb-consumers); fires
    `workflow-moved:<first path>` when a `$BRANCH_ALL` line starts with `.github/workflows/`
    (branch side only; deletions and both sides of a rename are in `$BRANCH_ALL`); else rc 1. The
    header "CONDITIONAL MEMBERS" paragraph gains the trigger, the cap, and the blind spots
    (main-side workflow moves; non-`scripts` consumers; suites that read a workflow through a
    composed path). **Lane test**: Arm 16 `EXPECTED` row
    `workflow-consumers|conditional|bash scripts/workflow-consumer-suites.sh --changed-from __BRANCH_ALL__ --run --cap 12|probe:scripts/workflow-consumer-suites.sh`;
    L14 must print `reason=no-trigger` for it on an empty diff; new arms: a branch adding
    `.github/workflows/x.yml` fires with `trigger=workflow-moved:.github/workflows/x.yml`; a
    `scripts/`-only diff SKIPs `reason=no-trigger`; a deleted workflow fires; a main-side-only
    workflow move does not fire; **the branch edits workflow A while main edits workflow B → only
    A's consumers are selected** (the merged-scratch row the synthesized selector rows cannot see),
    with a mutation that feeds the selector the merged-HEAD diff instead and must go red; and a
    **kill row** (two variants: (a) a selected stub suite in flight, (b) a hanging enumerate-probe
    stub with `WORKFLOW_CONSUMERS_PROBE_TIMEOUT=60`), `PREPUSH_LANE_CONDITIONAL_TIMEOUT=5`. Each stub
    writes its own PID and its `sleep 300 &` child's PID to `$FD/started.<n>`, then `wait`s, with a
    unique token (`$TESTROOT`) in argv. The row first asserts the started file exists (absent → FAIL
    as vacuous: on a loaded host the bound can expire before dispatch), then polls up to 5 s until
    no recorded PID is a survivor — a survivor is a PID whose `/proc/<pid>/cmdline` still exists AND
    contains the token (PID-reuse safe; never a command-line pattern search, which self-matches the
    invoking shell). It also asserts the member line reads `verdict=TIMEOUT` and the retained log
    holds `WORKFLOW_CONSUMERS running: <stub>`. Expected outcome stated up front: GNU `timeout` puts
    itself in its own process group, so the selector must run each suite and probe with
    `timeout --foreground` (or reap its children from a TERM trap) — whichever the row proves.
    Instrument control: a stub that `setsid`s its child must turn the row RED. The suite's EXIT trap
    kills every recorded PID. The selector suite gets an honest `scripts/suite-durations.tsv` row under
    `scripts/workflow-consumer-suites`. If an
    idle-host measurement shows twelve `scripts`-group selections do not fit in 900 s, lower the
    cap; never reintroduce a selector budget.
11. **Selector suite `scripts/workflow-consumer-suites.test.sh`** (new) registered with
    `run_suite "scripts/workflow-consumer-suites" bash scripts/workflow-consumer-suites.test.sh` **inside**
    the `if want_scripts; then … fi` block, between two existing `run_suite` lines (the file's tail is
    an epilogue where `run_suite` is dead code — learning `2026-11-09-testall-run-suite-registration-window.md`;
    verify with `bash scripts/test-all.sh --enumerate-commands scripts` before regenerating the
    shard manifest) — the `want_scripts` block of `scripts/test-all.sh`, a `scripts/suite-shard-legs.tsv` row, and its
    `AFFECTED_SCRIPTS_WORKFLOW_CONSUMER_SUITES_PATHS` block (registration-only runner diff, ADR-242
    decision 20). Synthesized scratch repos only; `test-all.sh --enumerate-commands` is stubbed by a
    fixture runner printing `SUITE_COMMAND` records. Rows in Guard 2's matrix (S1-S21 and mutation rows 1-15).
12. **`ready-run-wait.md` bullet** after the `test-affected-kb-consumers` bullet: "When the diff
    adds, deletes or edits a file under `.github/workflows/`, the suites that read those workflows
    run before ready: the lane's `workflow-consumers` member selects them (suites naming the changed
    workflow by its `.github/workflows/<name>` path, plus the whole-tree censuses in
    `scripts/workflow-consumer-census.tsv`). `ci-is-the-gate` defers the battery, not these; a
    `truncated` or `needs-deps` line names suites CI will run first. merge-pr's and drain-prs's ready
    paths do not run the lane yet (#13718). **Why:** PR #13884 — shards `test-scripts (2/12)` and
    `(10/12)` went red after ready on the PR's own workflow edits."
13. **#13718 comment** (work phase, `gh issue comment`): the lane now selects workflow consumers;
    merge-pr/drain-prs ready sites still lack it.

### Phase 4 — SKIPPABLE scope (P8)

14. **`battery-owed.sh`**, the `skippable "operator declared CI the gate ..."` message: keep the four
    substrings T19b-lane pins verbatim (`repo-wide ratchet lane is still owed before ready`,
    `ready only on verdict=PASS`, `the one without member=`, `run bash scripts/pre-push-ratchet-lane.sh from the repo root`)
    and leave the CI-evidence SKIPPABLE (`all ... required contexts present and green`) unchanged —
    the T19b-lane control (on T19a's tree) asserts it names no lane, and a fully green CI run owes nothing more. Append: "also
    owed before ready, and not deferred by this token: the repo-wide guards of ready-run-wait.md (the
    repo-scanning guards wrapper, the vitest pair, the trio census, the skill-body budget), the
    closed-set token sweeps, test-affected-kb-consumers when a suite file changed, and the
    workflow-consumer suites when the diff touches .github/workflows/ (the lane's workflow-consumers
    member)". Update the header exit-table comment for 42. **`ship-battery-owed.test.sh`**: row
    `T19b-obligations` (bare and `--token-only` runs, mirroring T19b-lane) asserting each obligation
    phrase appears exactly once in the SKIPPABLE line. [Amended at review: FR1-F4, V-7 and TD-E2 replaced the
    quoted text above with the shipped wording in `battery-owed.sh`, and the row now pins the whole SKIPPABLE line
    byte-exact (`LINE19`), with mutants for an appended `, unless` clause and a clause inserted after the operator's words.]

### Phase 5 — TIMEOUT is not branch-red (P9)

15. **Lane** `scripts/pre-push-ratchet-lane.sh`:
    - Seams documented under "TEST SEAMS.": `PREPUSH_LANE_LOADAVG_FILE` (default `/proc/loadavg`)
      and `PREPUSH_LANE_CORES` (default `getconf _NPROCESSORS_ONLN`, then `nproc`), read with the
      read-only `_read_load1` shape of `plugins/soleur/skills/review/scripts/review-scan-gate.sh`;
      either unreadable → `load=unknown/<n>` (or `<x>/unknown`), counted as not overloaded. The new
      load and core-count helpers are defined **above** `conditional_reason()` (the lane test's
      reorder arm splices the marked blocks and requires every helper they call to precede them).
    - Both dispatch loops: on `124|137` append `load=<1m>/<cores> overloaded=yes|no` to the member
      line (the lane owns the threshold; the ready doc matches the token and never recomputes it); print
      `    (killed at its <n>s timeout; its output is not a verdict — log retained)` instead of the
      `tail -5`; still `retain_log`. Track `members_timeout_overloaded` (load1 > cores, compared as
      decimals, e.g. `awk`).
    - When at least one TIMEOUT was sampled at load above cores before a budget stop, the
      `ABORT ... reason=budget-exceeded` line carries a machine field `retry=load` placed **before**
      ` hint=` (the ready block strips from ` hint=` onward before parsing, so a signal inside the
      hint would be invisible). A budget ABORT with no overloaded TIMEOUT carries no `retry` field
      (F3a).
    - Terminal precedence: budget ABORT → `RED dispatch=nothing-ran` → RED (any RED member, or any
      TIMEOUT not overloaded) → `UNMEASURED` (every non-PASS member is an overloaded TIMEOUT) → PASS.
      UNMEASURED line:
      `RATCHET_LANE verdict=UNMEASURED members=<n> timeout=<k> seconds=<s> merge=<m> hint='host overloaded at the timeout: re-launch once with PREPUSH_LANE_MEMBER_TIMEOUT=600 PREPUSH_LANE_CONDITIONAL_TIMEOUT=1800 PREPUSH_LANE_BUDGET=3600'`,
      **exit 3**. Header "RECEIPT." enum and the exit table (`0 pass · 1 member red · 2 infra abort / merge conflict · 3 unmeasured`).
    - `lefthook.yml` `ratchet-lane` comment's verdict list gains UNMEASURED; `scripts/hooks/pre-push`
      comment notes exit 3 blocks the push too.
    - **Lane test**: pin `PREPUSH_LANE_LOADAVG_FILE` to a low-load fixture on the existing
      member-timeout arm and arm 15c (they must stay RED on a loaded host); new arms per Guard 3.
16. **`ready-run-wait.md` verdict block** (`<!-- ready-ratchet-lane-verdict:start -->`): new case
    `"RATCHET_LANE verdict=UNMEASURED"*)` → `READY_LANE refuse: <V>` plus
    `READY_LANE retry: re-run the launch block once with export PREPUSH_LANE_MEMBER_TIMEOUT=600 PREPUSH_LANE_CONDITIONAL_TIMEOUT=1800 PREPUSH_LANE_BUDGET=3600 in the same Bash call; a second UNMEASURED leaves the PR a draft: say so in chat and wait for load to fall`;
    no verdict file. In the RED arm, the member loop reads each `verdict=TIMEOUT` line's
    `overloaded=` token: `overloaded=yes` → `READY_LANE unmeasured member=<m> load=<x>/<n>: not measured; the retry line above applies`
    (never branch-red); `overloaded=no` or no token → today's branch-red / red-on-main lines (fence
    row: `load=16.00/16 overloaded=no` → branch-red). Keep the exact strings existing fence mutation
    rows replace — `mrow 12` (`"RATCHET_LANE verdict=ABORT"*) echo "READY_LANE refuse: lane ABORT`),
    `mrow 20` (`grep -qwF -- "$M"`), `mrow 21` (`verdict=(RED|TIMEOUT)( .*)?$`) — or update those rows
    in the same commit (else they FAIL "mutation did not land").
    The ABORT arm prints the same fixed retry line only for `reason=budget-exceeded` with
    `retry=load` — the command text is written in ready-run-wait.md, never echoed from lane output.
    One retry in total across `ABORT retry=load` and UNMEASURED; after it the PR stays a draft.
    Fence rows: one per arm (UNMEASURED; ABORT with `retry=load`; ABORT without it prints no retry
    line) plus a mutation dropping the `retry=load` condition.
    The bullet list after step 4 gains the UNMEASURED and `unmeasured member=` lines and names all
    three override variables (no agent greps the lane for them). The launcher is unchanged
    (`bash "$1"` inherits the exported overrides). `ok head=` is still written only for PASS.
    **`ready-ratchet-lane-fence.test.sh`**: R19 kept (TIMEOUT without `load=` → branch-red); new
    rows per Guard 3.

### Phase 6 — Seat run discipline (P10)

17. **`seat-brief-base.md`**: append item 6 **Run discipline.** with four whole lines:
    - "Never start background shell work, and never end a turn while your own background work runs."
    - "Run each suite in one foreground Bash call with a timeout of at most 300000 ms; a suite that does not finish is `UNVERIFIED: <suite> (timeout under load=<1m>/<cores>)` in your Not verified: list, never waited on."
    - "Run only the suites your question names; the battery, group or affected runs and ratchet-lane members belong to the lead, which runs each once per head."
    - "Write the final reply only after the findings file exists."
    **`seat-brief-base.test.sh`**: four new `PINS` rows (anchor = opening words), `NUM_ITEMS=6`, a
    mutation row deleting item 6 (reds cardinality and its pins), a row duplicating one run line
    (anchor count 2).

### Phase 7 — Rely-on-CI guidance (P11)

18. **`rely-on-ci-reply.md`**: item 5 **During a load wait.** — stop waiting at once, re-run the
    waiting gate once (the single retry ready-run-wait.md's verdict block already prescribes; not a
    second rule), disclose a repeat, and say which local checks remain and why CI cannot
    stand in for them (the draft run does not run them). Item 6 **Briefs you write.** — in a resume
    or kickoff brief, write "rely on CI" as its scope ("CI is the gate for the full battery only; the
    pre-ready checks, the ratchet lane and the workflow-consumer suites still run") and, on a
    constrained host, state capacity as a number (load average and core count, or free memory), not
    a throttle. Quoted operator text keeps the file's no-path/no-suite/no-millisecond rule. Extend
    **Why:** with PR #13884.

### Phase 8 — Unpushed gate after merge (P12) — ships as its own PR (CTO S1)

Phase 8 shares no file with Phases 1-7/9 and loosens a merge gate, so it ships in a **separate PR**
from a branch cut from `origin/main` at work time (e.g. `feat-one-shot-retro-13762-unpushed-gate-ref-gone`,
in its own worktree). Each PR body lists the approved proposals it carries (this PR: 1-11; the hook
PR: 12); neither waits on the other. #13456 will later rewrite the same hook, so the small PR keeps
the conflict surface small.

19. **`.claude/hooks/ship-unpushed-commits-gate.sh`**: set `MERGE_TRIGGER_CLASS=inconclusive`
    beside `MERGE_TRIGGERED=1` at lexer rc 3, the stdin-shell arm and the rc-2 raw-mention arm only;
    unset means `definite` (the `GH_MERGE_SHAPE` grep and `command_merge_lexed` rc 0). In the fetch-failure
    arm only, run `GIT_TERMINAL_PROMPT=0 timeout 20 git -C "$WORK_DIR" ls-remote --exit-code origin "refs/heads/$CURRENT_BRANCH"`
    (no `timeout` binary → run unbounded, as the fetch already is):
    - Capture `LS_RC=$?` on the line right after `ls-remote` (learning
      `2026-11-16-my-forget-pin-checked-labels-while-the-provider-deletes-by-email.md`); rc 2 is
      "no matching ref", 124 / 128 are read failures and take today's deny.
    - rc 2 + `inconclusive` → exit 0 with a stderr note
      `[ship-unpushed-commits-gate] origin/<b> is gone (PR merged or branch deleted); not a merge — allowed`.
    - rc 2 + `definite` → `emit_incident` + deny: "BLOCKED: origin/<b> no longer exists (the PR merged
      or its branch was deleted), so there is nothing to merge from this branch and pushing would
      recreate it. Run post-merge steps from a fresh worktree on origin/main
      (`git fetch origin main && git worktree add --detach <dir> origin/main`)."
    - any other rc → today's deny, unchanged.
    Header "Fail-open conditions" / "Fail-closed conditions" lists updated; trigger grammar untouched
    (13916-04 (a)/(c) stay pending; #13456 unaffected).
    **`ship-unpushed-commits-gate.test.sh`** rows per Guard 4; `cwd` passed explicitly.

### Phase 9 — Architecture record and consumer sweep

20. **ADR-242 `## Amendment — 2026-12-11`** + `amended_by:` entry: `workflow-consumers` conditional
    member (selector, census registry, cap, branch-side changed list, fail-closed); the `UNMEASURED` verdict, exit 3,
    load rule and single retry; ready still requires PASS; the required `test` context stays the
    merge gate. The ready-guard wrapper is not part of the lane's receipt contract and is not
    recorded here (the learning and the ready bullet carry it; ADR-179 unchanged). No new ADR, no
    ordinal claimed.
21. Run the consumer sweep in `## Test Scenarios`; `plugins/soleur/test/c4-count-parity.test.sh`
    backs the "no C4 impact" conclusion.

## Files to Create

- `scripts/ready-repo-scanning-guards.sh`
- `scripts/workflow-consumer-suites.sh`
- `scripts/workflow-consumer-census.tsv`
- `scripts/workflow-consumer-suites.test.sh`
- `knowledge-base/project/learnings/2026-12-11-a-ready-guard-run-from-the-plugin-root-scanned-the-main-checkout.md`

## Files to Edit

- `plugins/soleur/skills/ship/references/ready-run-wait.md`
- `plugins/soleur/skills/ship/references/rely-on-ci-reply.md`
- `plugins/soleur/skills/ship/scripts/battery-owed.sh`
- `plugins/soleur/test/ship-battery-owed.test.sh`
- `plugins/soleur/skills/review/references/seat-brief-base.md`
- `plugins/soleur/skills/review/test/seat-brief-base.test.sh`
- `plugins/soleur/test/ready-ratchet-lane-fence.test.sh`
- `scripts/pre-push-ratchet-lane.sh`
- `scripts/pre-push-ratchet-lane.test.sh`
- `scripts/test-all.sh` (one `run_suite` line only)
- `scripts/suite-shard-legs.tsv` (one row)
- `scripts/suite-durations.tsv` (one honest weight row for `scripts/workflow-consumer-suites`)
- `scripts/lib/test-affected-paths.sh` (three declarations: the fence block gains the wrapper;
  `AFFECTED_SCRIPTS_PRE_PUSH_RATCHET_LANE_PATHS` gains `scripts/workflow-consumer-suites.sh` and
  `scripts/workflow-consumer-census.tsv` — its comment says it lists every member argv's file; the new
  `AFFECTED_SCRIPTS_WORKFLOW_CONSUMER_SUITES_PATHS` lists the selector, the census, its own test,
  `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh` and `plugins/soleur/scripts/changed-paths.sh`)
- `lefthook.yml` (comment only)
- `scripts/hooks/pre-push` (comment only)
- `.claude/hooks/ship-unpushed-commits-gate.sh` (**PR B**, Phase 8)
- `.claude/hooks/ship-unpushed-commits-gate.test.sh` (**PR B**, Phase 8)
- `knowledge-base/project/glossary.md`
- `knowledge-base/engineering/architecture/decisions/ADR-242-the-local-gate-defaults-to-affected-suites-and-always-on-ratchets.md`

Not edited: `plugins/soleur/skills/ship/SKILL.md` (82 bytes of body-budget headroom),
`AGENTS.rules.md`, any `SKILL.md` `description:` (no budget check needed), `merge-pr` / `drain-prs`.

## Open Code-Review Overlap

1 open scope-out touches these files: #7942 (two `*.mutation.sh` batteries in `plugins/soleur/test/`
run in no gate) names `scripts/test-all.sh`.

- **Acknowledge:** this plan adds one `run_suite` registration line; #7942 is about unregistered
  mutation batteries, a different concern. It stays open.

## Alternative Approaches Considered

| Alternative | Why not |
|---|---|
| P1 literal `$(git rev-parse --show-toplevel)/plugins/soleur/...` operands | Forbidden by `plugin-root-anchoring.test.ts` guard 2 (zero tolerance, ADR-179); CI red. |
| Exempt test-suite paths in `plugin-root-anchoring.test.ts` | Weakens a zero-tolerance guard that protects the operator's credential surface, to save one wrapper file. |
| Drop the three fence lines; make them lane members | Lane is ship-only (#13718); ruff inside the lane's `env -i` scratch is unverified; lengthens a lane that already times out under load. |
| Header clause in "Plugin root in this file" | The header is copied into 39 files (35 verbatim); one edited copy drifts (F1b). |
| A new suite for the anchor parity rows | Duplicates `ready-ratchet-lane-fence.test.sh`'s marker extraction; needs its own registration (F2). |
| `git ls-files` enumeration in the selector | Gives paths without CI's argv; breaks the lane parity rule (F4). |
| Bare-basename matching | `ci.yml` substrings (`myci.yml`) and prose mentions over-select; fixed `.github/workflows/<name>` string (F4). |
| Token-sweep registry rows for workflow consumers (P6 alternative) | Keys on literal text; misses a ceiling-arithmetic break with no new token. |
| UNMEASURED on exit 1 | Reads a load artifact as a branch defect (F3). |
| Allow a definite `gh pr merge` when the remote ref is gone | Looser, and contradicts 13916-04's own verification line (F5). |
| Seat hook refusing `run_in_background` (P10 note) | Harness support unverified; outside the approved diff. |
| Wave sizing for review fan-out (P11 item 2) | That is `review-fanout-load-cap`, rejected by the operator. |

Deferrals: none new — #13718 (merge-pr/drain-prs lane wiring) and 13916-04 (trigger narrowing) are
already tracked; no new tracking issue is needed.

## User-Brand Impact

- **If this lands broken, the user experiences:** the operator's ship run readies a PR on a false
  local PASS or refuses ready on a healthy head (a wrapper that scans the wrong tree, a selector that
  fails closed on every workflow diff, an UNMEASURED that never clears), costing extra CI cycles and
  lane runs; a broken hook arm could block a legitimate merge or, worst case, let `gh pr merge` run
  with unpushed commits.
- **If this leaks, the user's workflow is exposed via:** no new data path. The wrapper runs only
  repository test suites already run before ready; no credential, token or user data is read or
  written; `git ls-remote` reads one public ref name.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** internal developer tooling for this repository's own
  ship pipeline; the merge gate (the required `test` context) is unchanged, so no defect here can
  ship user-facing code that CI did not test.

## Observability

```yaml
liveness_signal:
  what: "the lane receipt lines RATCHET_LANE member=workflow-consumers ... and RATCHET_LANE verdict=PASS|RED|UNMEASURED|ABORT|MERGE_CONFLICT; READY_REPO_GUARDS verdict= from the wrapper; WORKFLOW_CONSUMERS selected= from the selector"
  cadence: "per push (lefthook pre-push) and per ship ready"
  alert_target: "the agent's ship session (READY_LANE refuse lines) and the operator's push output"
  configured_in: "scripts/pre-push-ratchet-lane.sh (verdict_out), scripts/workflow-consumer-suites.sh, scripts/ready-repo-scanning-guards.sh"
error_reporting:
  destination: "stdout receipt lines; non-PASS member logs retained under .git/ratchet-lane/; hook denials via emit_incident (wg-ship-push-before-merge)"
  fail_loud: "RATCHET_LANE verdict=UNMEASURED / RED, WORKFLOW_CONSUMERS blocked reason=<r>, READY_REPO_GUARDS verdict=RED, BLOCKED: origin/<b> no longer exists"
failure_modes:
  - mode: "selector registry missing or enumerate failed"
    detection: "WORKFLOW_CONSUMERS blocked reason=registry-missing|enumerate-failed, exit 2, lane member RED"
    alert_route: "READY_LANE branch-red member=workflow-consumers in the ship session"
  - mode: "lane member killed on an overloaded host"
    detection: "member line verdict=TIMEOUT load=<x>/<n>, terminal verdict=UNMEASURED exit 3"
    alert_route: "READY_LANE refuse + READY_LANE retry line"
  - mode: "repo-scanning guard scanned the wrong tree"
    detection: "READY_REPO_GUARDS ... tree=<path> names the scanned tree; fence rows G-B1/G-A1 red in CI"
    alert_route: "ready-ratchet-lane-fence.test.sh in the scripts shard"
  - mode: "hook allows a read-only command after merge"
    detection: "stderr note origin/<b> is gone ... allowed"
    alert_route: "agent session transcript"
logs:
  where: "lane stdout and $(git rev-parse --absolute-git-dir)/ratchet-ready/out; retained member logs in .git/ratchet-lane/; hook incidents in the incidents ledger"
  retention: "until the next lane run overwrites ratchet-ready/out; retained logs until pruned"
discoverability_test:
  command: bash scripts/workflow-consumer-suites.sh --base HEAD
  expected_output: "selected=0"
```

## Architecture Decision (ADR/C4)

### ADR

Amend **ADR-242** (`## Amendment — 2026-12-11`, `amended_by:` entry): the lane's receipt contract
gains the `workflow-consumers` conditional member and the `UNMEASURED` verdict (exit 3). This is an
extension of a recorded contract, so it is a deliverable of this plan, not a follow-up. ADR-179 is
unchanged: the wrapper keeps plugin paths on `${CLAUDE_PLUGIN_ROOT}` and runs only repository suites
from the checkout top level, the same code root as the existing `"$ROOT/scripts/…"` form.

### C4 views

No C4 impact, checked against all three of `model.c4`, `views.c4`, `spec.c4`: (a) external human
actors — none new (the founder/agent running ship is already modeled); (b) external systems — the
hook's `git ls-remote` reaches the GitHub remote already modeled (`github`); no new vendor; (c)
containers/data stores — the Claude Code hooks container ("Guards tool calls", model.c4) keeps its
description; the lane and selector are developer tooling, not modeled containers; (d) access
relationships — none change. Backed by a green `plugins/soleur/test/c4-count-parity.test.sh` at work
time.

### Sequencing

Lands in one PR; the ADR amendment describes the shipped state.

## Guard Contract

### Guard 1 — repo-scanning ready guards read the checkout being readied

**Property.** Every repo-scanning suite named in the `ready-run-wait.md` guard fence runs from the
worktree top level with the argv CI and the lane run, never from `${CLAUDE_PLUGIN_ROOT}`.

**Assembly.** The chokepoint is one marker block (`ready-repo-guards`) in `ready-run-wait.md`
holding one wrapper invocation, and the wrapper's `__READY_GUARDS_BEGIN__` table; parity sources are
`test-all.sh --enumerate-commands` and `pre-push-ratchet-lane.sh --print-members`. Second injection
site to watch: any other fence line in the doc that names `plugins/soleur/test/` (G-A1 scans the
whole block, not one line).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Restore `bash "${CLAUDE_PLUGIN_ROOT}/test/fixture-relative-assert.test.sh"` in the block | RED (G-A1, G-B1 sees DECOY) |
| 2 | Delete the markers (the guard's own dispatch: extraction returns nothing) | RED (G-E1, never SKIP) |
| 3 | Wrapper stops after a compliant first row (second member never runs) | RED (G-B3: three rows expected) |
| 4 | Change the wrapper's fixture-relative-assert argv (`--quick` appended) | RED (G-P1, G-P2) |
| 5 | Wrapper derives TOP from `git rev-parse` in the caller's cwd | RED (G-B5: cwd is a decoy repo) |
| 6 | Empty the wrapper table | RED (G-B4 rc 2) |

**Harness rows.** Suite edit: make the decoy stubs print the scratch path → G-B1 must RED (the
behaviour row cannot pass on a harness that never distinguishes trees). Must-PASS non-canonical:
the wrapper line with extra whitespace and a trailing comment still passes G-A1.

**Anchor.** The parity references live outside the wrapper: `scripts/test-all.sh` registrations and
the lane table, each separately reviewed; one diff editing wrapper argv and both sources at once is
visible in review.

### Guard 2 — workflow-consumer selector

**Property.** A diff that adds, deletes or edits a file under `.github/workflows/` selects every
registered suite whose file names that workflow's `.github/workflows/<basename>` path plus every
census row; any failure to compute that set is exit 2 (or 124 when the enumerate probe timed
out, so the lane scores TIMEOUT), never `selected=0`.

**Assembly.** Chokepoints: two changed-set readers — `--changed-from <file>` (the lane, the
pre-merge `$BRANCH_ALL`) and `changed-paths.sh --match` (standalone `--base`) — the enumerate probe
(the only candidate source), `workflow-consumer-census.tsv` (the only census source), and the lane's
`conditional_reason` `workflow-consumers)` arm (the only trigger).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete the registry | RED (S4: exit 2, no `selected=` line) |
| 2 | Make the enumerate fail / emit nothing (own dispatch: 0 candidates) | RED (S7: exit 2, `enumerate-failed`, never `selected=0`) |
| 3 | Two suites name the changed workflow; selector keeps only the first | RED (S8 expects both) |
| 4 | Bad `--base` (git failure) | RED (S6: exit 2, `diff-failed`) |
| 5 | Workflow deleted on the branch | RED if not selected (S5) |
| 6 | Rename a workflow out of `.github/workflows/` | RED if not selected (S9) |
| 7 | Registry row naming an untracked file | RED (S10 `status=missing`) |
| 8 | Lane arm removed (member falls to `unknown-member-trigger`) | RED (L14) |
| 9 | Lane feeds the selector the merged-scratch HEAD diff (branch edits A, main edits B) | RED (lane arm: only A's consumers expected) |
| 10 | Selector exits 0 after 1 s with suites still selected (self-imposed budget) | RED (kill row: the member must score TIMEOUT, not PASS) |
| 11 | Enumerate probe hangs past `WORKFLOW_CONSUMERS_PROBE_TIMEOUT=2` | exit 124 + `probe-timeout` line, nothing run; mutation mapping it to exit 2 → RED |
| 12 | `--changed-from` file unreadable | RED (exit 2, `changed-list-unreadable`, never `selected=0`) |
| 13 | Census rows sorted after name-matched suites under the cap | RED (S12: the census row must survive cap 1) |
| 14 | A new suite globs `.github/workflows/` and is in neither row kind | RED (S15 `census-unclassified`) |
| 15 | Delete one seeded census row / add an `exclude` row with an empty reason | RED (S15) |

Other rows: S1 new `pull_request` workflow selects the census stub; S2 step added to
`main-health-monitor.yml` selects the stub naming it; S3 no workflow change → `selected=0`, exit 0;
S11 `myci.yml` / prose-only `ci.yml` mention not selected; S12 one census row plus two name-matched
suites at cap 1 → the census row and one name-matched suite run, `truncated cap=1 remaining=1`, exit 0
when the run passes (mutation: sort census last → red); S13 a non-`scripts` candidate prints
`reason=needs-deps`; S14 `--run` with one red stub exits 1 and names it; S15 census completeness —
every suite `--enumerate-commands` reports in **any** group that matches the selector's own
`--print-idiom` regex is a `census` or `exclude` row, else red `census-unclassified <suite>`
(mutations: a fixture suite globbing the directory → red; delete one seeded row → red; an `exclude`
row with an empty reason → red); S16 an enumerate stub exiting 127 → exit 2 with a named reason; S17 `--changed-from` unreadable →
`changed-list-unreadable`, exit 2; S18 a suite the branch diff touches → `reason=branch-tier`, not [Amended at review, F4'' (decision-challenges.md): the branch-tier skip was removed; a branch-touched consumer is selected and run, S18 pins it.]
run; S19 a `--rows`-split candidate → `reason=rows-split`; S20 a registry with no header →
`registry-missing`; S21 `__BRANCH_ALL__` expansion with a space in `TESTROOT` (proves the `printf %q`
quoting, lane suite).

**Harness rows.** Suite edit: the fixture enumerate stub prints zero records → row 2 must still be
RED (proves the suite would see a vacuous selector). Must-PASS non-canonical: a workflow named with
a `.yaml` extension and a census row with trailing whitespace both select.

**Anchor.** The census registry is a checked-in file reviewed like code; a `>= 1` row floor plus the
seed row's identity (`pr-fanout-ledger.test.sh`) is asserted, so deleting the seed and adding any
other row still reds.

### Guard 3 — lane UNMEASURED verdict

**Property.** A lane whose only non-PASS members are TIMEOUTs sampled at load1 > cores ends
`verdict=UNMEASURED` exit 3; any other non-PASS ends RED or ABORT; nothing but PASS writes a ready
receipt.

**Assembly.** Two dispatch loops (member table and branch tier) both map `124|137` → TIMEOUT; one
terminal verdict chain; one verdict block in `ready-run-wait.md` (UNMEASURED arm and the RED arm's
member loop). All three sites are covered.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop the load check (every TIMEOUT → UNMEASURED) | RED (arm: TIMEOUT at load 1.00/16 must be `verdict=RED`) |
| 2 | Apply the rule in the member loop only (branch tier still RED) | RED (arm: overloaded branch-tier TIMEOUT → UNMEASURED) |
| 3 | One overloaded TIMEOUT plus a RED member (second member after a compliant first) | RED expected, UNMEASURED is the defect |
| 4 | Unreadable loadavg read as overloaded | RED (arm: `load=unknown` → RED) |
| 5 | UNMEASURED exits 0 or 1 | RED (exit 3 asserted) |
| 6 | Verdict block writes `ok head=` on UNMEASURED | RED (fence row: no verdict file) |
| 7 | Verdict block prints branch-red for an overloaded TIMEOUT member | RED (fence row expects `unmeasured member=`) |
| 8 | Killed member's log tail still printed | RED (arm: the stub's sentinel output absent) |
| 9 | Budget ABORT after an overloaded TIMEOUT without `retry=load` (or with it inside `hint=`) | RED (arm + fence row: ABORT arm prints the retry line) |
| 10 | Budget ABORT with no overloaded TIMEOUT carries `retry=load` | RED (arm: no `retry` field, no retry line) |

Existing arms keep a pinned low-load fixture so they stay RED on a loaded host. Fence rows: R19
kept (TIMEOUT without `load=` → branch-red); new UNMEASURED → refuse + retry line + no verdict file;
mixed RED + overloaded TIMEOUT → one branch-red and one unmeasured line.

**Harness rows.** Suite edit: point the loadavg fixture at the live `/proc/loadavg` → the
deterministic rows must be flagged (each row asserts the `load=` value it pinned). Must-PASS
non-canonical: load `16.00/16` (equal, not greater) stays RED; load `9.00/16` stays RED (a string
comparison would call it overloaded); `PREPUSH_LANE_CORES` unreadable → `<x>/unknown` → RED. Every
overloaded arm pins **both** `PREPUSH_LANE_LOADAVG_FILE` and `PREPUSH_LANE_CORES`. Mixed-TIMEOUT row:
two TIMEOUT members, the first stub rewrites the loadavg fixture low before sleeping, so one samples
high and one low → RED (kills the "UNMEASURED if any TIMEOUT was overloaded" mutant). Mutation 8's
positive half: the sentinel IS present in the retained log.

**Anchor.** Thresholds and seams live in the lane script and its test only; the ready doc reads the
member line's `load=` field rather than recomputing.

### Guard 4 — unpushed gate after the remote branch is gone

**Property.** When `git fetch origin <b>` fails because `refs/heads/<b>` is absent on a reachable
origin, the hook never tells the agent to push; it allows inconclusive merge evidence and denies a
definite merge with the origin/main recovery; every other fetch failure keeps today's deny.

**Assembly.** One fetch-failure arm in `ship-unpushed-commits-gate.sh`; `MERGE_TRIGGER_CLASS=inconclusive` is set
only at the three inconclusive `MERGE_TRIGGERED=1` sites (lexer rc 3, stdin-shell, rc-2 raw mention);
unset reads as `definite` (the grep arm and lexer rc 0), so a trigger site added later without a
class lands on the fail-closed side.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Ref-gone + definite `gh pr merge 5 --squash --auto` | DENY without `git push`, naming `origin/main` (T-merged-1) |
| 2 | `ls-remote` shimmed to rc 128 in the ref-gone scenario (own dispatch of the new arm); the shim accepts only `--exit-code origin refs/heads/<b>` and returns 64 for any other argv | DENY, today's text (T-merged-4) |
| 3 | Ref-gone + inconclusive read-only command | ALLOW, no `permissionDecision` (T-merged-2) |
| 4 | Live branch, one unpushed commit, merge-shaped wait loop | DENY `local commit(s) not pushed` (T-live-3) |
| 5 | Unreachable URL (existing T9) | DENY citing `git fetch` |
| 6b | Ref-gone + each inconclusive arm separately (lexer rc 3, stdin-shell, rc-2 raw mention) | ALLOW, one row per arm (T-merged-2a/b/c) |
| 6 | `--heads <b>` instead of the full refname with a sibling `refs/heads/x/<b>` present, under an **inconclusive** trigger | ALLOW expected (ref gone); the suffix-matching mutant reads the sibling, gets rc 0 and DENYs — and its output names `git push` (T-merged-5) |

**Harness rows.** Suite edit: create the ref-gone fixture without deleting the remote branch → T-merged-2
must fail (proves the fixture really removes the ref). Must-PASS non-canonical: a branch name with
`/` (`feat/x`) in the ref-gone allow case.

**Anchor.** The deny text is asserted by substring absence (`git push`) and presence (`origin/main`)
in the suite; the hook's `_deny_json` remains the one deny builder.

### Guard 5 — seat brief run discipline pins

**Property.** Every seat brief carries item 6's four run-discipline lines whole and exactly once.

**Assembly.** `seat-brief-base.md` `## Brief`; `seat-brief-base.test.sh` `PINS` and `NUM_ITEMS`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete item 6 | RED (items cardinality + pins) |
| 2 | Set `NUM_ITEMS=5` while item 6 exists (own dispatch) | RED (`bad items`) |
| 3 | Duplicate the 300000 ms line with an edited second copy | RED (anchor count 2) |

**Harness rows.** The suite's existing `mutant` helper runs each row on a copy; a row reports the
helper's own output so a no-op mutant is visible.

**Anchor.** Not applicable (no stored value).

### Guard 6 — SKIPPABLE names every pre-ready obligation

**Property.** The `ci-is-the-gate` SKIPPABLE line names the lane, the repo-wide guards, the token
sweeps, `test-affected-kb-consumers` and the workflow-consumer suites, each exactly once.
[Amended at review (FR1-F4, V-7, TD-E2): the line is pinned whole and byte-exact, not phrase by phrase only.]

**Assembly.** One `skippable` call in `battery-owed.sh`; the `--token-only` and bare paths both
reach it (T19b-lane already runs both).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop the workflow-consumer phrase | RED |
| 2 | Run only the bare path assertion (own dispatch: `--token-only` path unasserted) | RED (row runs both) |
| 3 | Duplicate one obligation phrase | RED (exactly once) |

**Harness rows.** Must-PASS: the existing T19b-lane substring still matches.

**Anchor.** Not applicable.

## Domain Review

**Domains relevant:** none

No cross-domain implications detected — infrastructure/tooling change (ship pipeline scripts,
review brief, a hook, and their tests). No UI surface: no file matches the UI-surface terms.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "ready-guards-run-from-worktree-toplevel" | Phase 1 items 1-4 | mapped (header clause moved to bullet, F1b) |
| 2 | "rule-repo-scanning-suites-run-from-checkout (skill-enforced sentence in ready-run-wait.md; NO AGENTS.rules.md growth)" | Phase 1 item 3 | mapped |
| 3 | "ready-guards-anchor-parity-test" | Phase 1 item 5, Guard 1 | mapped |
| 4 | "learning-plugin-root-guard-scanned-main-checkout (new learning file)" | Phase 2 item 6 | mapped |
| 5 | "glossary-plugin-root" | Phase 2 item 7 | mapped |
| 6 | "ratchet-lane-workflow-consumer-member" | Phase 3 items 10, 12 | mapped |
| 7 | "workflow-consumer-suite-selector" | Phase 3 items 8, 9, 11; Guard 2 | mapped |
| 8 | "rule-ci-is-the-gate-scope (battery-owed.sh SKIPPABLE message lists every remaining pre-ready obligation including workflow consumers)" | Phase 4 item 14; Guard 6 | mapped |
| 9 | "ratchet-lane-timeout-is-not-branch-red" | Phase 5 items 15-16; Guard 3 | mapped |
| 10 | "seat-brief-foreground-only (review/references/seat-brief-base.md \"Run discipline\" block)" | Phase 6 item 17; Guard 5 | mapped |
| 11 | "operator-resume-brief-capacity-and-ci-scope (ship/references/rely-on-ci-reply.md guidance lines)" | Phase 7 item 18 | mapped (wave sizing descoped — justification: rejected proposal) |
| 12 | "unpushed-gate-after-merge-test" | Phase 8 item 19; Guard 4 | mapped |
| 13 | "look at the pending proposal 13916-04 ... avoid contradicting it" | F5; Phase 8 | mapped |
| 14 | "Every changed suite/registry must stay consistent with existing registration ratchets" | Phase 1 item 5, Phase 3 items 10-11, Test Scenarios §Consumer sweep | mapped |
| 15 | "When a workflow or test registration changes, identify the consumer suites to run." | Test Scenarios §Consumer sweep | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Wrapper script | "anchor fixture-relative-assert.test.sh, fixture-env-adoption.test.sh, lint-ratchet.py at `$(git rev-parse --show-toplevel)/plugins/soleur/...`" | asked (form adjusted by F1) |
| Fence rows in ready-ratchet-lane-fence.test.sh | "test pinning the guard-fence argv for repo-scanning suites to top-level anchoring and to the ratchet lane member argv" | asked |
| `test-all.sh` / shard / affected registrations | "Every changed suite/registry must stay consistent with existing registration ratchets" | asked |
| ADR-242 amendment | — | inferred — justification: plan Phase 2.10, the lane receipt contract lives in ADR-242 |
| `lefthook.yml` / `scripts/hooks/pre-push` comments | — | inferred — justification: they enumerate the verdict set the plan extends |
| #13718 comment | — | inferred — justification: CTO F4c, records the gap the member widens |

### Split Assessment

- Subsystems touched: 4 — `plugins/soleur/`, `scripts/`, `.claude/hooks/`, `knowledge-base/`
- Planned files: 23 | Estimated changed lines: ~900
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split now (Ruled by CTO agent, 2026-12-11) — two PRs. PR A (this branch, #13966):
  Phases 1-7 and 9, proposals 1-11. PR B (new branch from `origin/main`): Phase 8, proposal 12 —
  it shares no file with PR A, loosens a merge gate (reviewed and reverted on its own) and overlaps
  open #13456. Same run, same approved scope; no ordering dependency.

## Acceptance Criteria

<!-- founder-stated check: see plan-founder-check.md -->

- [x] `ready-run-wait.md`'s `ready-repo-guards` block names no repo-scanning suite under
      `${CLAUDE_PLUGIN_ROOT}` and invokes `scripts/ready-repo-scanning-guards.sh` by its top-level path;
      `ready-ratchet-lane-fence.test.sh` rows G-E1, G-A1, G-P1, G-P2, G-B1-B4, G-W1 and GM1-GM4 pass
      (mutations red).
- [x] The guard bullet carries the repo-scanning-suite rule sentence; `AGENTS.rules.md` is
      unchanged (`git diff --quiet origin/main...HEAD -- AGENTS.rules.md`) and the shared header line
      is untouched (`git diff -U0 origin/main...HEAD -- plugins/soleur/skills/ship/references/ready-run-wait.md | grep -c '^[-+]\*\*Plugin root in this file'`
      prints `0`).
- [ ] `ci-head-verdict.test.sh` R11 and W16t still select their original fences (suite green).
- [x] `(cd apps/web-platform && bunx vitest run test/plugin-root-anchoring.test.ts test/repo-wide-containment.test.ts)` green
      (the w4 token sweep selects the first).
- [x] Learning file exists with schema frontmatter; glossary has one `**Plugin root**:` entry in
      pointer format.
- [x] `scripts/workflow-consumer-suites.test.sh` green, every Guard 2 row; the lane's
      `--print-members` shows `workflow-consumers|conditional|...`; `pre-push-ratchet-lane.test.sh` Arm
      16, L14 and the new arms green.
- [x] `battery-owed.sh`'s SKIPPABLE line names every obligation once; `ship-battery-owed.test.sh`
      T19b-lane and T19b-obligations green.
- [x] Lane: overloaded-only TIMEOUT → `verdict=UNMEASURED` exit 3; low-load TIMEOUT → RED; the
      verdict block refuses UNMEASURED with the retry line naming `PREPUSH_LANE_MEMBER_TIMEOUT`,
      `PREPUSH_LANE_CONDITIONAL_TIMEOUT` and `PREPUSH_LANE_BUDGET`; R19 still green.
- [x] `seat-brief-base.md` item 6 present; `seat-brief-base.test.sh` green with `NUM_ITEMS=6`.
- [x] `rely-on-ci-reply.md` items 5-6 present; no suite name, path or millisecond figure in quoted
      operator text.
- [ ] (PR B) `ship-unpushed-commits-gate.test.sh` green including T9 and T-merged-1..5, T-live-3; PR B's
      diff touches only the two hook files (`git diff --name-only origin/main...HEAD`), and PR A's diff
      touches neither.
- [x] ADR-242 amendment + `amended_by:` entry; `adr-frontmatter-ordinal-guard.test.ts` green.
- [x] Orphan-suite lint, shard-manifest drift, affected-derive census and corpus-weight budget green
      for the new registration (Test Scenarios §Consumer sweep).
- [x] Rejected proposals not implemented: no seat wave cap, no fix-round slim entry
      (`git diff --quiet origin/main...HEAD -- plugins/soleur/skills/review/SKILL.md plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`).

## Test Scenarios

Run every suite with a bounded Bash timeout on this loaded host; one suite per call, never the
whole battery during work.

**Own suites:** `plugins/soleur/test/ready-ratchet-lane-fence.test.sh`,
`scripts/workflow-consumer-suites.test.sh`, `scripts/pre-push-ratchet-lane.test.sh`,
`plugins/soleur/test/ship-battery-owed.test.sh`,
`plugins/soleur/skills/review/test/seat-brief-base.test.sh`,
`.claude/hooks/ship-unpushed-commits-gate.test.sh` (PR B, with `.claude/hooks/hook-input-contract.test.sh`).

**Consumer sweep (registrations and docs this diff moves):**

- `ready-run-wait.md` readers: `plugins/soleur/test/ci-head-verdict.test.sh`,
  `plugins/soleur/test/token-sweep-registry.test.sh`,
  `plugins/soleur/test/terraform-drift-step-order.test.sh`,
  `plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh`,
  `plugins/soleur/scripts/required-set-report.test.sh`,
  `plugins/soleur/skills/archive-kb/test/archive-kb-partial-run.test.sh`,
  `plugins/soleur/skills/compound/test/route-budget-fit.test.sh`.
- Token sweeps the diff owes: the ready token-sweep block (w4-plugin-root →
  `apps/web-platform/test/plugin-root-anchoring.test.ts`; t19h → `ship-battery-owed.test.sh` if a
  changed line names `ci-is-the-gate`).
- New files: `.claude/hooks/grep-q-pipe-guard.test.sh` (sweeps every extension),
  `plugins/soleur/test/fixture-relative-assert.test.sh`, `fixture-dir-operand-assert.test.sh`,
  `fixture-cd-containment.test.sh`, `fixture-env-adoption.test.sh` (new suites add fixture sites;
  baseline only if a new site is intended), `plugins/soleur/test/changed-path-readers.test.sh`
  (the selector is a new changed-path reader through the helper),
  `scripts/plugin-root-anchor-debt.sh`.
- Registration: `bash scripts/lint-orphan-test-suites.sh` (after committing the new suite),
  `scripts/test-affected-derive.test.sh`, `scripts/always-on-ledger.test.sh`,
  `scripts/test-all-corpus-weight-budget.test.sh`, `python3 scripts/regenerate-shard-manifest.py`
  drift check, `scripts/test-affected-kb-consumers.test.sh` (a suite file was added).
- Lane parity: `bash scripts/pre-push-ratchet-lane.sh --print-members`; the full lane once on the
  final head (ship's ready path).
- Hooks: `.claude/hooks/hook-input-contract.test.sh`; (PR B) `plugins/soleur/test/ship-prepush-secret-scan.test.sh`
  (greps `_deny_json '"BLOCKED: " + $n` — the new deny text must not collide with that shape),
  `plugins/soleur/test/repo-hook-launchers.test.ts`, `.claude/hooks/ship-kb-archive-gate.test.sh` T40.
- `lefthook.yml` / `scripts/hooks/pre-push` readers (comment edits): `git-env-list-parity.test.sh`,
  `lefthook-bun-test-merge-skip.test.sh`, `lefthook-typecheck-heap.test.sh`,
  `plugins/soleur/test/token-sweep-registry.test.sh` (locate each with `git ls-files '*<name>'`).
- ADR: `plugins/soleur/test/adr-frontmatter-ordinal-guard.test.ts`; C4:
  `plugins/soleur/test/c4-count-parity.test.sh`.
- Workflow consumers: none — this diff edits no `.github/workflows/` file.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- Do not write `$(git rev-parse --show-toplevel)/plugins/soleur` or `$VAR/plugins/soleur` anywhere in
  plugin markdown (guard 2 is zero tolerance); the wrapper path is under `scripts/`.
- The guard fence's markers must sit outside the fence; a marker inside it would be executed text.
- The lane's existing timeout arms read live load unless pinned — pin them before adding the
  load rule, or the suite flakes on a loaded host (the exact environment of the source incident).
- `--heads <branch>` in `ls-remote` suffix-matches; use the full `refs/heads/<branch>` pattern.
- New `scripts/*.test.sh` registration edits `scripts/test-all.sh` and
  `scripts/lib/test-affected-paths.sh`; keep the runner hunk registration-only (one `run_suite`
  line) or the PR's affected gate degrades to full.
