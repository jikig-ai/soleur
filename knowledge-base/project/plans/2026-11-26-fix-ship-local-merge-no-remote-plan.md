---
title: "fix: ship has no path to finish in a repository with no git remote"
type: fix
date: 2026-11-26
slug: fix-ship-local-merge-no-remote
branch: fix2-ship-local-merge-no-remote
issue: ISSUE_PENDING
closes: ISSUE_PENDING
priority: p2
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# fix: ship has no path to finish in a repository with no git remote

## Overview

In a repository that has no git remote at all, `soleur:ship` cannot complete: the draft-PR
step and the overlap check fail, push and PR creation are impossible, and the run ends on the
feature branch with nothing merged. This plan adds a no-remote path to `ship`: once review has
passed, the feature branch is merged locally into the default branch (headless) or the operator
is asked whether to merge it (interactive), the outcome is stated in one line, and every step
that needs a remote prints a single skip line instead of failing.

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

The issue is not yet filed on GitHub (read-only token in this run); it is referenced as
`ISSUE_PENDING (item 4)` and its text lives in the run's issue-body file.

## Research Reconciliation — Spec vs. Codebase

| Brief / issue claim | Reality (verified) | Plan response |
|---|---|---|
| "ship ... the draft-PR step failed" | `ship` never calls `worktree-manager.sh draft-pr`; only `one-shot` (Step 0c) and `brainstorm` do. With no remote, `create_draft_pr` first makes an empty `chore: initialize <branch>` commit, then the push fails with a warning, then returns 0. | Fix `create_draft_pr` itself (skip line BEFORE the empty commit), so every caller benefits. |
| "the overlap check failed" | `pr-overlap-preflight.sh` exits 2 ("could not check") with no remote; callers retry once and continue with a notice. Not a crash, but not a clean skip either. | Zero remotes → one plain skip line + `SOLEUR_OVERLAP exit=0 prs=none vehicle=none skipped=no-remote`, exit 0 (no PRs can exist, so "clear" is true). |
| "there is no local-merge path" | Confirmed: no script or skill text merges locally; `admin-merge-ready.sh --allow-local-merge` is an unrelated GitHub-merge certification arm. | New script `local-merge-no-remote.sh`. |
| (implicit) ship can simply add a section | `plugins/soleur/test/skill-body-budget.json` caps ship SKILL.md at 273955 bytes; the file is 273886 (69 bytes headroom), and `scripts/lint-skill-body-budget.py` reads the ceiling from the merge base, so a raise cannot ride in this PR. | The procedure lives in a new reference file; SKILL.md gets one short headed section, offset by trimming an unpinned bullet whose full text already lives in `references/register-update-pr-pattern.md`. Net SKILL.md growth ≤ 0. |
| (implicit) only ship's last steps need a remote | ~40 `origin/main` uses across Phases 0-6 (trailer gate, review evidence, learning probe, merge-base, Phase 5.5 gates, secret scan base). Several fail OPEN silently with no `origin/main` (Phase 0 trailer gate, Phase 6.4). | One substitution rule: in no-remote mode every `origin/main` diff base reads as the ref printed by `local-merge-no-remote.sh base`. |
| (implicit) only ship's floor needs fixing | `completion-floor.sh` hard-codes `BASE_REF="origin/main"` for every phase and its `ship` check requires a GitHub PR in `MERGED` state — it always halts with no remote. | Resolve `BASE_REF` once (zero remotes → local default); `ship` floor with zero remotes passes iff the branch tip is an ancestor of the local default branch, else `missing=local-merge`. |
| `soleur:one-shot` runs ship headless | one-shot Step 7 invokes ship WITHOUT `--headless` (ship SKILL.md, Incident-PIR gate note). | The reference uses the plan-skill mode predicate (`HEADLESS_MODE`, no operator attached, `soleur:one-shot` caller, `--headless`) — not `HEADLESS_MODE` alone. |

## Research Insights

**Premise validation (Phase 0.6).** No GitHub issue or PR is cited (issue not yet filed). Cited
paths verified on `origin/main` (1ae2e00ca): `plugins/soleur/skills/ship/SKILL.md`,
`plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh` › `create_draft_pr()`,
`plugins/soleur/skills/ship/scripts/pr-overlap-preflight.sh`. Premise holds; three gaps found
(Research Reconciliation above). No ADR covers ship's termination modes; ADR-099 (git surface
topology) and ADR-015 (decoupled work/ship) are adjacent and not contradicted. Collision
pre-check: no issue number to check. Functional-discovery: no community tool covers
zero-remote detection + headless local merge; one interactive-only local-merge skill exists as
prior art (asks every time, no remote check) — no install.

**Property List (Phase 0.6b).**

- P1 — In a repo with zero remotes, after review passed, headless ship ends with the feature branch merged into the default branch.
- P2 — Interactive ship asks first and honours yes (merged) / no (left unmerged).
- P3 — Ship states which happened in one line.
- P4 — Every remote-only step prints one skip line instead of failing (draft PR, overlap check, push, PR create/edit/labels, mergeability/CI, merge poll, postmerge, release checks).
- P5 — Detection fires only for zero remotes; a repo with remotes takes the existing path.
- P6 — The local merge is safe in every worktree layout: never loses a commit, never writes into a checkout mid-operation, never moves the branch under a concurrent writer.
- P7 — A deterministic test covers both modes in a temporary no-remote repository.

**Cut List.** Mechanisms named in the ask: (1) "ask in interactive mode" → P2, no existing mechanism (kept, AskUserQuestion per ship convention); (2) `git -C <checkout> merge --ff-only` or `update-ref` after verifying fast-forward → P6, no existing helper (kept; both, chosen by layout). Nothing cut. Not invented here: a cleanup-merged fix (see Non-Goals).

**Relevant files (verified).**

- `plugins/soleur/skills/ship/SKILL.md` — `## Headless Mode Detection`, `## Phase 0: Context Detection` (base via `git remote show origin`), `## Phase 1.5: Review Evidence Gate` (Signal 2 = `review(...)`/`review:` subject or `Reviewed-By-Soleur:` trailer on `origin/main..HEAD`), `## Phase 6`, `## Phase 6.45`, `## Semver Label and Changelog`, `## Feature-Tweet Draft`, `## Phase 6.5`, `## Phase 7`, completion-floor line at the end.
- `plugins/soleur/skills/review/scripts/emit-review-trailer.sh` — emits `Reviewed-By-Soleur:` (local commit; works with no remote).
- `plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh` › `create_draft_pr()`, `_porcelain_has_line()` (capture-then-match, never `| grep -q` under pipefail), `cleanup_merged_run` (returns early on fetch failure).
- `plugins/soleur/skills/ship/scripts/pr-overlap-preflight.sh` › `finish()`; `plugins/soleur/skills/ship/references/pr-overlap.md` (machine-line grammar); `plugins/soleur/test/pr-overlap-preflight.test.sh` › `finish_row()` (grammar regex pin).
- `plugins/soleur/scripts/completion-floor.sh` › `check_ship()`, `BASE_REF`.
- `plugins/soleur/test/skill-body-budget.json`, `scripts/lint-skill-body-budget.py` — ship byte ceiling.
- `scripts/test-all.sh` `SUITE_GLOBS` auto-discovers `plugins/soleur/test/*.test.sh`; `scripts/lib/test-affected-paths.sh` must classify a new suite (`scripts/lint-orphan-test-suites.sh` reds UNCLASSIFIED); the file must be `git add`ed.
- `plugins/soleur/test/test-helpers.sh` + `plugins/soleur/test/lib/git-fixture-env.sh` (`git_fixture_env <dir>`, return checked — enforced by `fixture-env-adoption.test.sh`); model suite `plugins/soleur/test/worktree-manager-heal-stale-branch.test.sh`.

**Institutional learnings applied.**

- `2026-03-27-skill-defense-in-depth-gate-pattern.md` / `2026-03-03-headless-mode-skill-bypass-convention.md` — headless bypasses confirmations only; safety checks (review evidence, ancestry, in-progress ops) still run.
- `2026-02-24-extract-command-substitution-into-scripts.md` — logic in a script, not `$()` in SKILL.md.
- `2026-04-13-worktree-manager-origin-main-fallback-stale-ref.md`, ADR-099 — `update-ref` is a bare-layout idiom; gate on the detected layout, never assume one.
- `2026-10-06-a-guard-folded-its-probe-error-into-untracked-and-my-fix-broke-the-bare-root.md` — distinguish rc 1 from rc 128 on every probe.
- `2026-04-03-git-env-var-leak-resolve-git-root-test.md`, `2026-11-05-a-review-seat-simulating-an-inherited-git-dir-wrote-into-the-live-repo-and-the-shared-config.md` — fixtures through `git_fixture_env`.
- `2026-10-21-mktemp-cleanup-armed-late-leaks-every-early-exit.md` — EXIT trap armed right after `mktemp`.
- `2026-06-02-fixture-bare-substring-marker-over-slurp-and-orphan-test-infix.md`, `2026-10-04-a-new-suite-is-invisible-to-repo-ratchets-until-tracked-and-my-fix-moved-the-event-behind-a-hang.md` — `.test.sh` infix, track the file.
- `2026-07-16-a-mutation-battery-only-covers-what-you-mutate.md` + `cq-assert-anchor-not-bare-token` — mutate every refusal arm; anchor SKILL.md pins on syntax.
- `2026-05-12-ship-unpushed-commits-fail-open-class.md` — assert every feature commit lands on the default branch (ancestry), not just "merge exited 0".

**CTO rulings (Ruled by CTO agent — technical forks, not operator questions).**

1. Fast-forward only. If the default branch moved on, first merge the default branch INTO the feature branch inside ship's own worktree (conflicts stay there; abort and report), then fast-forward the default branch. No squash (it would drop the review trailer from history and break the ancestry check), no `--no-ff` in someone else's checkout.
2. Default branch checked out in a non-bare worktree → `git -C <that checkout> merge --ff-only <feature-tip>`; checked out nowhere → `git update-ref refs/heads/<default> <new> <old>` (compare-and-swap). Do NOT refuse merely for dirty tracked files (`--ff-only` already refuses to overwrite); DO refuse when that checkout has a merge, rebase, cherry-pick, revert or bisect in progress, when the default branch is under rebase or bisect in any worktree, or when its registered checkout path is missing.
3. Default branch detection order: `--default-branch`, then the common-dir HEAD only when `core.bare=true`, then `main`, then `master`, then `init.defaultBranch` if that branch exists. Fail closed (one line) when `main` and `master` both exist and nothing earlier decided, when nothing resolves, or when the result is the feature branch itself.
4. The script itself requires review evidence on `<default>..<feature>` (the `Reviewed-By-Soleur:` trailer, or a `review:`/`review(<scope>):` subject). `--allow-unreviewed` exists only for the interactive Phase 1.5 "Skip review" choice and is never passed headless.
5. Leave the feature branch and worktree in place after merging; print the one cleanup command.
6. Overlap: one plain SKIPPED line + `SOLEUR_OVERLAP exit=0 prs=none vehicle=none skipped=no-remote`, exit 0; update the test grammar regex and `pr-overlap.md` in the same change.
7. Scope is zero remotes. A repo that has remotes but none named `origin` must NOT drop into the local path: `detect` reports `no-origin` and ship stops with one plain line.
8. After an interactive decline, the completion floor halts with `missing=local-merge` (truthful: nothing shipped); ship ends with one sentence plus the command to merge later.
9. Record the new termination mode in an ADR.

**Advisor refinement (Phase 4.5 consult, applied).** Ruling 1's sync merge is moved OUT of the
script: `merge` only fast-forwards and refuses when the default branch moved, so what lands on
the default branch is exactly the tree that was reviewed and tested. The reference doc tells the
agent how to sync in its own worktree and re-run Phase 4 tests before retrying (review evidence
stays on the branch; the sync merge adds no new authored change). This is strictly within ruling
1's "fast-forward only, conflicts stay in ship's worktree", and removes the script's only commit
write. Also from the consult: `detect` emits the base once (`base=<ref>`) so later steps read a
value rather than re-applying a prose rule, and `completion-floor.sh` obtains the base from the
ship script's `base` subcommand instead of re-deriving it.

**Conventions.** Constitution: shell scripts `#!/usr/bin/env bash` + `set -euo pipefail`, `[[ ]]`, early arg validation, operator-protection signals on stdout; tests in `test/` siblings with Given/When/Then scenarios. Skill text invokes scripts as `bash "${CLAUDE_PLUGIN_ROOT}/skills/ship/scripts/<name>.sh"` (the CWD-relative form is ratcheted by `apps/web-platform/test/fixtures/plugin-root-skills-ratchet.tsv`).

## Problem Statement / Motivation

A founder working in a purely local repository (no GitHub, no remote) cannot finish the
Soleur lifecycle: ship's tail is entirely PR-shaped, so reviewed work stays on an unmerged
branch and the transcript fills with failing remote-only steps. Several earlier checks also
fail open silently without `origin/main`, so the run looks healthier than it is.

## Proposed Solution

**The Output Contract below is authoritative.** Where an earlier section of this plan (Research
Insights rulings, Sharp-Edges or SpecFlow resolutions) differs, the Output Contract and the
`## Plan Review Consolidation` section win.

1. **`plugins/soleur/skills/ship/scripts/local-merge-no-remote.sh`** (new). Two subcommands:
   - `detect` → exactly one line (see Output Contract); exit 0; exit 2 with one `local-merge-no-remote: <reason>` line when not inside a git repository or git fails (ship treats exit 2 as a stop, never as `present`).
   - `merge (--headless | --answer yes|no)` → fast-forwards the default branch to the current branch's tip, or declines, or refuses. Never commits, never fetches from a remote, never pushes. Check order (all before the write): arguments → inside a repo → zero remotes → current branch (not detached, not the default) → default branch resolved → `--answer no` (declined) → feature tip already contained in the default (`already merged`; a zero-commit branch is `nothing to merge`) → own worktree has no tracked changes and no operation in progress → default branch not moved (`is-ancestor` rc 1 → exit 4; rc ≥ 2 → git error, exit 3) → review evidence → write → verify the default tip equals the feature tip.
   - Write, chosen by layout (ADR-099): the default branch is checked out in a working tree → `git -C <that tree> merge --ff-only --no-autostash <feature-tip>` after checking that tree has no merge / cherry-pick / revert / sequencer / rebase / bisect in progress; checked out nowhere (bare root, or the main checkout parked on another branch) → `git fetch . refs/heads/<feature>:refs/heads/<default>` (git itself refuses a non-fast-forward, rc 1, and refuses a branch checked out — or being rebased or bisected — in any worktree, rc 128; both verified on git 2.47.3 by fixtures). Because that refusal is only proven on the git version the fixtures ran on, the fetch path refuses on a git older than 2.47 (`Next: upgrade git, or check out <default> in a worktree and run merge again`) — CTO ruling 2 condition; evidence that would lower the floor is the same fixtures passing on an older git. Both run with `GIT_DIR`, `GIT_WORK_TREE` and `GIT_INDEX_FILE` unset and their output captured (the user's own hooks still run; their output never reaches the outcome line).
   - Default branch: the common-dir HEAD when the shared config file says `core.bare=true`; else `main` or `master` when exactly one exists; when both exist, `init.defaultBranch` if it names one of them; otherwise fail closed.
   - Review evidence: Phase 1.5 Signal 2, exactly as `.claude/hooks/pre-merge-rebase.sh` spells it — a `Reviewed-By-Soleur:` trailer, or a subject matching `^(refactor: add code review findings|review(\([^)]*\))?: )` — on `refs/heads/<default>..HEAD`. No override flag: an unreviewed branch stays unmerged.
2. **`plugins/soleur/skills/ship/references/no-remote-local-merge.md`** (new). Entry (`detect` first, before the Phase 0 trailer gate), the base rule (`refs/heads/<name>` replaces `origin/main`), the per-phase table with every skip label and the per-script rows, the mode predicate, the interactive question (concrete wording below), the outcome table with each next step, the one-round sync rule, the layouts, and the floor rule. The agent prints skip lines itself from the table (no subcommand).
3. **`plugins/soleur/skills/ship/SKILL.md`** — one new headed section `## No-Remote Local Merge` placed directly before `## Phase 0: Context Detection`, 3 short lines: run `detect` first; on `SHIP_REMOTE=none` follow the reference (linked) for every later phase; exit 2 → stop. Byte offset: shorten the `Register / policy update PRs` bullet under `## Important Rules` to its trigger condition plus the link (its full text already lives in `references/register-update-pr-pattern.md`). Net file growth ≤ 0 bytes, measured.
4. **`worktree-manager.sh` › `create_draft_pr()`** — with zero remotes print `SKIPPED (no git remote): draft PR` and return 0 before `gh pr list` (its first remote touch) and before the empty commit.
5. **`pr-overlap-preflight.sh`** — after argument parsing, guarded by `command -v git` and a `git remote` call that succeeded with empty output: print one plain line and `SOLEUR_OVERLAP exit=0 prs=none vehicle=none skipped=no-remote` with a dedicated `printf` (not `finish()`, which can add a second line and echoes `--vehicle`), exit 0. `pr-overlap.md` documents the optional token; the overlap suite's grammar regex accepts it, its fixtures gain a configured `origin`, and it gains a zero-remote row.
6. **`completion-floor.sh`** — with zero remotes, resolve the base once from the ship script's `detect` (path resolved from the floor script's own directory before `cd "$ROOT"`): `base=<name>` → `BASE_REF=refs/heads/<name>` for every phase (so the work-phase commit-count check and the plan/qa/review diffs read the local default instead of a nonexistent `origin/main` — CTO condition 1(i)); `base=unresolved` or exit 2 → `status=fail missing=base-unresolved`, exit 2, never a fallback to `origin/main`. `check_ship()` with zero remotes: current branch == default → `missing=local-merge`; tracked changes uncommitted → `missing=uncommitted-changes` (CTO condition 1(ii)); `git merge-base --is-ancestor HEAD refs/heads/<default>` rc 0 → pass, rc 1 → `missing=local-merge`, other → `missing=git-error`. With remotes: unchanged (`origin/main`, `pr-merged`). `completion-floors.ts` gets the `local-merge` check id.
7. **ADR** (provisional ordinal ADR-331, re-verified across all `origin/*` refs at ship).
8. **Tests** — `plugins/soleur/test/ship-local-merge-no-remote.test.sh` (new), classified in `scripts/lib/test-affected-paths.sh`; the overlap suite edits in item 5.

### Output Contract

All lines ASCII (hyphen, never an em dash). `<sha7>` is the first 7 hex digits.

| Command | Situation | Exit | Output (exact) |
|---|---|---|---|
| `detect` | zero remotes, default resolved | 0 | `SHIP_REMOTE=none base=<name>` |
| `detect` | zero remotes, default undecidable | 0 | `SHIP_REMOTE=none base=unresolved` |
| `detect` | at least one remote | 0 | `SHIP_REMOTE=present` |
| `detect` / `merge` | not a repo, git failed, bad arguments | 2 | `local-merge-no-remote: <reason>` |
| `merge` | merged | 0 | `LOCAL-MERGE: merged <feature> into <default> (<old7>..<new7>, fast-forward). Undo: <cmd>. Cleanup when done: <cmd>` |
| `merge` | already contained | 0 | `LOCAL-MERGE: already merged - <default> already contains <feature>.` |
| `merge --answer no` | declined | 0 | `LOCAL-MERGE: declined - <feature> left unmerged; <default> unchanged at <sha7>. To merge later: <cmd>` |
| `merge` | default moved (self-healable) | 4 | `LOCAL-MERGE: not merged - <default> has moved since <feature> branched. Next: <sync step>` |
| `merge` | any other refusal | 3 | `LOCAL-MERGE: not merged - <plain reason>. Next: <one action>` |
| `draft-pr` | zero remotes | 0 | `SKIPPED (no git remote): draft PR` |
| overlap preflight | zero remotes | 0 | `There is no remote here, so no other open work can overlap with this change.` then `SOLEUR_OVERLAP exit=0 prs=none vehicle=none skipped=no-remote` |
| `completion-floor.sh --phase ship` | zero remotes | 0/1/2 | `SOLEUR_FLOOR_GATE phase=ship status=pass missing=` / `status=fail missing=local-merge` / `missing=base-unresolved` / `missing=git-error` |
| ship (agent) | each remote-only step | — | `SKIPPED (no git remote): <label>` |

Undo is layout-aware: checked-out layout `git -C <checkout> reset --keep <old>`; not-checked-out
layout `git update-ref refs/heads/<default> <old> <new>` (compare-and-swap). Cleanup is
`git worktree remove <abs-path>` and `git branch -d <feature>`, to run from outside the feature
worktree. Every refusal names one `Next:` action; refusals: not on a branch; on the default branch;
remote present (should not happen after `detect`); default undecidable (`Next: git config
init.defaultBranch <name>`); nothing to merge; uncommitted changes (`Next: commit them`); operation
in progress in this worktree or the default checkout (`Next: finish or abort it in <path>`);
default checked out at a missing path (`Next: git worktree prune`); no review evidence
(`Next: run review`); git refused the fast-forward, e.g. local changes in the default checkout
would be overwritten or the branch is busy in another worktree (`Next: <git's first line>`);
default moved during the write (`Next: run merge again`).

### Interactive question (exact wording lives in the reference)

"Review passed. This repository has no git remote, so there is no pull request. Merge the
<N> commit(s) on <feature> into <default> on this machine? It is a fast-forward and can be
undone with one command." Options: **Merge into <default>** / **Leave on <feature>**.

## Technical Considerations

- **Architecture impacts.** A second ship termination mode (no PR, no CI, no GitHub merge record). Review evidence becomes the only pre-merge gate in that mode, hence the script-enforced review check (CTO ruling 4). ADR records it.
- **Layout safety (ADR-099).** The script reads `git worktree list --porcelain` by capture-then-parse (no early-exit pipe), finds the worktree whose `branch` is `refs/heads/<default>`; a `bare` entry has no branch. In-progress detection reads each worktree's gitdir (`MERGE_HEAD`, `CHERRY_PICK_HEAD`, `REVERT_HEAD`, `rebase-merge/`, `rebase-apply/`, `BISECT_LOG`) and `rebase-*/head-name` / `BISECT_START` for the default branch across all worktrees.
- **Concurrency.** `git fetch . <src>:<dst>` and `merge --ff-only` both update only as a fast-forward and refuse on a moved or busy tip. Ancestry is re-verified immediately before the write.
- **Performance.** A handful of local git calls; no network.
- **Security.** No network, no credentials, no `eval`; branch names pass through `git check-ref-format --branch` before use; all git calls use `--` separators where applicable.
- **NFR.** None of the registered NFRs is affected beyond reliability of the CLI workflow.
- **Byte budget.** Measured: ship SKILL.md 273886 / ceiling 273955. Verify with `python3 scripts/lint-skill-body-budget.py` after the edit.

### Attack Surface Enumeration

Not a security fix. The one boundary is "what can move the user's default branch": the
`merge` subcommand's two write sites (`git -C <checkout> merge --ff-only --no-autostash`, `git fetch . <feature>:<default>`).
Both are covered by the Guard Contract below. The script itself never commits.

## Sharp-Edges Pass Resolutions (Phase 6.5)

The catalogue pass (run in a fresh-context subagent to protect this run's context budget; all
five chunks read) found 16 items. Resolutions:

1. **Overlap suite fixtures have zero remotes** → fixture fix listed under Files to Edit (add a configured `origin` in `repo_base()` and `REPO_B`); plus a must-pass zero-remote row.
2. **Sync-merge wording residue / changed `detect` line** → swept (Proposed Solution, Guard 1, AC1/AC4, scenarios, observability). CTO re-ruled fork 1 on the refinement (below), so no reversal row is owed.
3. **`SOLEUR_*` marker registration** (`apps/web-platform/server/git-lock-marker-telemetry.ts` `MARKER_RE`, drift guard walks `skills/*/scripts/*.sh` for `echo "SOLEUR_`/`printf 'SOLEUR_`) → the `detect` line is named `SHIP_REMOTE=` (no `SOLEUR_` prefix), so it joins no telemetry contract. `SOLEUR_OVERLAP` is already matched by `SOLEUR_OVERLAP\b.*`; the optional ` skipped=no-remote` token needs no regex change. The MIRRORED-NOT-PAGED grammar comment in that web-platform file is left as is (comment-only, would pull the web-platform shard into this PR's gate); recorded as a decision.
4. **Floor SSoT + ADR coverage** → `completion-floors.ts` added to Files to Edit; the ADR cites ADR-330 (completion floors), ADR-173 (bareness from the config file), ADR-127 (review trailer is a boolean, not a tree binding) and ADR-183 (full battery at ship) besides ADR-099/ADR-015.
5. **Forgeable review evidence** → accepted ADR-127's limit (the same boolean every review gate in the repo reads), stated in the threshold reasoning; the reference forbids the agent from writing review commits or trailers by hand to satisfy `merge`. The `no-origin` stop line names rename/add only — never removing a remote.
6. **Floor can pass on nothing** → positive-proof record (CTO ruling 10 below): `merge` writes `<absolute-git-dir>/soleur-local-merge` (feature, default, old, new) via temp file + rename, only after a successful write; the ship floor with zero remotes passes only when the record's feature == current branch, default == resolved base, old is an ancestor of new, new == HEAD, and HEAD is an ancestor of the default tip; on the default branch itself → `missing=local-merge`; `is-ancestor` rc 128 → `missing=git-error`.
7. **No CI exists** → in no-remote mode Phase 4 runs the full battery (`--full`), the exit-42 "CI is the gate" path is forbidden, and the pre-push secret scan runs locally with `--base refs/heads/<name>` (not skipped — a remote may be added later). Each script that reads `origin/main` itself gets a reference row (verified at work time).
8. **Undecidable output** → `detect` exit 2 + one `local-merge-no-remote:` line when git fails, and ship treats that as a stop (never as `present`); `base=unresolved`; floor `missing=base-unresolved` exit 2.
9. **Undo must be safe in the state it is printed** → bare/parked layout: `git update-ref refs/heads/<d> <old> <new>` (compare-and-swap); checked-out layout: `git -C <checkout> reset --keep <old>`.
10. **ADR ordinal** → ADR-331 free across all 170 `origin/*` refs at plan time; re-probe all `origin/*` refs at ship.
11. **Byte budget arithmetic** → measured at work time: bytes added by the section (with markdown links) vs bytes trimmed; target net ≤ −50 so a sibling edit keeps headroom.
12. **Test mechanics** → owning EXIT trap set before `source test-helpers.sh`; SKILL.md pins anchor on the instruction clause (the `detect` invocation line and the reference link), not only the heading.
13. **Learning paths** → written in full.
14. **Whole-line pins** → tests pin the entire `detect` line including `base=`, with a `base=master` case.
15. **Server runner** (`apps/web-platform/server/inngest/functions/event-ship-merge.ts` runs ship `--headless` in a cloned workspace that always has `origin`) → `detect` prints `SHIP_REMOTE=present` there and the normal path continues; whatever its Bash allowlist does to ship's existing commands applies equally to this one. No change.
16. **Portability** → the script uses bash 3.2-compatible features only (no `mapfile`, associative arrays, `readlink -f`, `stat -c`, `${x,,}`); external tools: `git` (≥ 2.31 for `--path-format`), `cat`, `mv`, `mktemp`.

**CTO follow-up rulings (Ruled by CTO agent).**

10. Fork 1 refinement adopted: the script only fast-forwards and refuses `default-moved`; any sync conflict ends with `git merge --abort` and a stop (interactive resolution → fresh review run); after the 2-round cap stop with one plain line; a clean automatic sync needs a test re-run but no new review (no hand-written content; the trailer commits stay in `<default>..HEAD`).
11. Floor positive-proof record adopted with the three checks listed in item 6 above; written only after the write succeeds, atomically. It proves the run happened, not tamper-resistance — acceptable for a local floor.

## SpecFlow Findings and Resolutions

SpecFlow (Phase 3) found 9 P1 / 9 P2 / 6 P3 gaps. Resolutions folded into the design:

- **Refusal tokens.** Every refusal line is `LOCAL-MERGE: not merged (<token>) - <reason>` with a stable token (`remote-present`, `no-origin`, `detached`, `feature-is-default`, `base-unresolved`, `default-moved`, `no-review-evidence`, `worktree-dirty`, `worktree-busy`, `default-busy`, `checkout-missing`, `checkout-busy`, `ff-refused`, `raced`, `git-error`). The reference maps each token to its next step and its headless action (only `default-moved` is self-healable; every other token stops ship with that one line).
- **Already merged.** If the feature tip is already contained in the default branch, `merge` prints `LOCAL-MERGE: already merged - <default> already contains <feature>` and exits 0 — checked before review evidence, so a re-run never refuses for the wrong reason.
- **Check order** (all before any write): arguments (`--allow-unreviewed` only with `--answer yes`, else exit 2) → repo → remote count → current branch (not detached, ≠ default) → default resolution → `--answer no` (declined) → already merged → own worktree mid-operation / dirty tracked files → `default-moved` → review evidence → default branch busy anywhere (rebase/bisect) → its checkout missing / mid-operation → re-verify compare value → write → verify the default tip == feature tip after the write.
- **One line, hook-safe.** `git -C <checkout> merge --ff-only` output (and the user's own `post-merge` hook output) is captured, never printed; the call runs with `GIT_DIR`, `GIT_WORK_TREE` and `GIT_INDEX_FILE` unset. The user's hooks still run (it is their repository).
- **`detect` contract.** `SHIP_REMOTE=none base=<name>` or `SHIP_REMOTE=none base=unresolved`; `present` / `no-origin` carry no base. The reference spells the base as `refs/heads/<name>` in every git range (a file named `main` would make `main..HEAD` ambiguous).
- **Where it runs in ship** (reference §Order): `detect` runs FIRST in Phase 0, before the trailer-parse gate (whose `origin/main..HEAD` loop otherwise passes vacuously). Then Phases 1-5.5 with the local base; Phase 1.5's `git fetch origin main` is a skipped step and the local base counts as fresh (including the `Reviewed-Coverage` read); Phase 6.4/6/6.5/7, Semver, Feature-Tweet, postmerge each print one skip line; Phase 6.45 overlap prints its skip, KB archival runs and **commits locally**; then `merge`; then the outcome; then the floor. No commit after `merge`.
- **Sync loop (default moved).** At most 2 rounds. Each round: `git merge --no-edit refs/heads/<default>` in ship's own worktree; on conflict, headless → `git merge --abort` and stop with one line; interactive → the operator may resolve, after which review must run again (new trailer) because the resolution is unreviewed; then re-run Phase 4 tests with the local base (red → fix → review → merge, never straight to merge).
- **Scripts that read `origin/main` themselves** — one reference row each, verified at work time: `battery-owed.sh`, `ship-pir-action-items-gate.sh --branch`, `hold-gate-eval.sh`, `net-issue-flow.sh`, `affected-tests.sh`, `prepush-secret-scan.sh`, `technical-ruling-gate.sh`: pass the local base where a flag exists, else name the step as skipped (or the exit code that means "not applicable").
- **Floor after decline/refusal.** `missing=local-merge` after a decline or a non-`default-moved` refusal halts with NO retry (the generic "one retry" would override the operator's no). After `no-origin`, ship stops before the floor.
- **Floor details.** `completion-floor.sh` resolves the ship script relative to its own directory before `cd "$ROOT"`; `base` failure → `status=fail missing=base-unresolved` (exit 2), never a fallback to `origin/main`; `is-ancestor` rc 1 vs rc 128 distinguished (128 → `missing=git-error`).
- **draft-pr arm placement.** Before `gh pr list` (the first remote touch), not just before the empty commit; the suite asserts exactly one output line and zero `gh` calls.
- **`no-origin` next step.** The stop line names `git remote rename <name> origin` / `git remote add origin <url>`.
- **Skip-review choice.** `--allow-unreviewed` is passed only when the operator chose Phase 1.5 "Skip review" in this same session; the reference says so; never headless.
- **Base mismatch with `emit-review-trailer.sh`** (it tries `origin/main origin/master main master`): documented; `merge` reads evidence on its own resolved range, so an ambiguous repo is refused before evidence is read.
- **Mode predicate.** Unclear whether an operator is attached → headless rule (never wait on an unanswerable question).
- **Undo + cleanup.** The cleanup line carries absolute paths and separate commands, run from outside the feature worktree, plus the undo `git update-ref refs/heads/<default> <old> <new>`.
- **Extra test rows:** non-bare repo with the main worktree on another branch (update-ref path); registered checkout path missing; rebase/bisect of the default branch in another worktree; already merged; `--headless --allow-unreviewed` → exit 2; default moved in the **bare** layout (Guard 1 row 1 must use the bare fixture — `update-ref` checks only the old value, not ancestry); dirty feature worktree.

## Plan Review Consolidation

Panel: DHH, Kieran, code-simplicity (eng) + CTO (named, devex lens). Threshold `none` → 3-seat
eng panel plus the relevance-gated CTO seat. All findings below are **Mechanical** (technical, one
right answer, or a technical ruling delegated to the CTO agent — never an operator question);
none drops operator-requested scope, adds a dependency or cost, or touches data irreversibly, so
`decision-challenges.md` gets no Taste/User-Challenge rows.

Applied:

- **One output contract** (all four seats): the `### Output Contract` table under Proposed Solution; ASCII only.
- **Cut `skip`, `base`, `--default-branch`, `--allow-unreviewed`, `no-origin`, the 15 refusal tokens and the floor record** (DHH, simplicity; CTO re-ruled the record, the flag and the default order). Refusals are now one plain `not merged - <reason>. Next: <action>` line; the only behavioural branch is `default-moved`, which gets its own exit code (4). `detect` reports `none | present` (a repo with any remote keeps today's path — exactly the brief's scope).
- **`git fetch . refs/heads/<feature>:refs/heads/<default>` replaces `update-ref` + the cross-worktree rebase/bisect probe** (simplicity; CTO ruling 13 below; verified in temp repos).
- **`--no-autostash`** on the checked-out fast-forward (Kieran P1: `merge.autoStash=true` could re-apply the user's dirty changes with conflict markers). Test row added.
- **rc 1 vs rc ≥ 2** on every probe (`is-ancestor`, `git log`, `git status`) (Kieran P2).
- **Zero-commit branch → `nothing to merge`; strictly-contained → `already merged`** (Kieran P2).
- **Base spelled `refs/heads/<name>`** everywhere, including the floor (Kieran P2).
- **Overlap arm uses its own `printf`, guarded by `command -v git` and a successful `git remote`** (Kieran P2).
- **Review evidence = full Phase 1.5 Signal 2 set**, the regex copied from `.claude/hooks/pre-merge-rebase.sh`, with a parity assertion in the suite (DHH, Kieran).
- **`sequencer/`** added to the in-progress list (Kieran P3).
- **Next step inside every refusal line; decline ends with the human outcome last** (CTO devex P1); the reference says the floor's `missing=local-merge` after a decline is the expected, truthful halt — no retry, no merge to satisfy it.
- **Concrete interactive question** with commit count, fast-forward and one-command undo (CTO devex P2).
- **Sync after `default-moved`: one round, conflict → `git merge --abort` and stop in both modes, then re-run Phase 4 tests and run `merge` once more** (DHH, simplicity, CTO devex; within CTO ruling 10). Interactive conflict resolution is not offered (a git conflict is not an operator question).
- **Per-script rows decided now** (DHH, CTO devex): see the reference table in Proposed Solution item 2 / §Script rows below.
- **Register bullet keeps its trigger condition** when shortened (CTO devex).
- **`detect` line is not repeated to the operator on the normal path** (CTO devex).
- **Test rows added:** dirty tracked file that the fast-forward would change (refused, file untouched), `merge.autoStash=true` variant, bisect and rebase of the default branch in another worktree (fetch refuses), parked main worktree, zero-commit branch, review-regex parity.

Declined (with reason):

- **Collapse `--headless` / `--answer yes` into one plain `merge`** (simplicity): kept, because the brief's done-when names "both modes (interactive answer path and headless)" as test inputs; it costs one `case` arm.
- **Force the full battery (`--full`)** (sharp-edges): dropped in favour of the simpler rule "the exit-42 *CI is the gate* path is not available" (simplicity) — Phase 4 runs as it would locally, and nothing may defer to a CI that does not exist.
- **Run the pre-push secret scan locally** (sharp-edges): skipped with a line instead (simplicity) — it guards publication and nothing is published; when a remote is added later, the normal path's scan runs before the first push.
- **`origin/main` count ratchet in the suite** (CTO devex): declined — a sibling branch in this run also edits ship SKILL.md, so a count pin would red on unrelated merges; the reference's base rule is generic and the per-script rows cover the scripts.
- **Roll-up of skip lines** (CTO devex, optional): declined — the ask is one line per step.
- **Newline-safe porcelain parsing via `-z`** (Kieran P3): needs git 2.36; paths with newlines are accepted as a limitation in a code comment (a path with a newline cannot be a default-branch checkout the script mis-moves: an unparsed checkout makes `git fetch` refuse it as checked out).
- **Out of scope for this PR** (simplicity): changing plan/work/review/qa floors beyond the base resolution the CTO required.

**CTO re-rulings (Ruled by CTO agent, 2026-11-26).**

12. Floor record cut, on two conditions: (i) the work-phase floor resolves its base the same way (so a zero-commit branch is caught at work), (ii) the zero-remote ship floor also requires a clean tracked tree; rc ≥ 2 → `git-error`, never pass.
13. `git fetch . refs/heads/<feature>:refs/heads/<default>` adopted for the not-checked-out layout (refusal verified for checked-out, rebase and bisect on git 2.47.3); the fetch path refuses on git older than the oldest version a fixture has proven (2.47 today); keep `merge --ff-only --no-autostash` + the in-progress list for the checked-out layout; rc 1 → default-moved, rc 128 → refused.
14. Default branch: common-dir HEAD only when `core.bare=true`; else exactly one of `main`/`master`; both → `init.defaultBranch` if it names one; else fail closed (`Next: git config init.defaultBranch <name>`); refuse when it equals the current branch. No flag.

### Script rows (no-remote mode)

| Script ship runs | No-remote handling |
|---|---|
| `affected-tests.sh` (Phase 4) | pass `--base refs/heads/<name>`; exit 42 ("CI is the gate") is not available — run the suites |
| `battery-owed.sh` (Phase 4) | its verdict is `undecidable` without `origin/main`; treat as owed (run the suites) |
| `ship-pir-action-items-gate.sh --branch` | `--branch` needs `origin/main`; run it in path mode on each PIR the branch adds (`git diff --name-only refs/heads/<name>...HEAD`) |
| `technical-ruling-gate.sh --branch` | runs unchanged (reads local files) |
| `net-issue-flow.sh` | skip: `net-issue-flow gate` (it counts GitHub issues) |
| `hold-gate-eval.sh` (only when the plan has `## Operator Holds`) | its `git fetch origin` fails → any non-zero exit means the hold stands → do not merge |
| `prepush-secret-scan.sh` | skip: `pre-push secret scan` |
| ADR-ordinal gate (`git fetch origin main`) | skip: `ADR ordinal check` |
| `completion-floor.sh` | its own zero-remote arm (item 6) |

## User-Brand Impact

- **If this lands broken, the user experiences:** ship either refuses to merge a reviewed branch in their local repository (work stays on the branch, as today) or — the worse case — fast-forwards their local default branch to a commit they did not intend, which they can undo with the printed compare-and-swap undo (`git update-ref refs/heads/<default> <old> <new>`, or `git -C <checkout> reset --keep <old>` where the default branch is checked out).
- **If this leaks, the user's workflow is exposed via:** nothing leaves the machine — the path runs only when the repository has no remote, makes no network call and publishes nothing.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** local-only, fast-forward-only, compare-and-swap writes and a printed undo make every failure reversible by the user in one command, with no data egress.

`threshold: none, reason: the change only moves a local branch ref in a repository with no remote, via fast-forward or compare-and-swap, and never touches credentials, payments or regulated data.`

## Observability

```yaml
liveness_signal:
  what: "stdout outcome lines from plugins/soleur/skills/ship/scripts/local-merge-no-remote.sh (SHIP_REMOTE=…, LOCAL-MERGE: …, SKIPPED (no git remote): …)"
  cadence: "per ship run in a repository with no remote"
  alert_target: "the operator's session transcript (the script runs on the user's own CLI; observability layer 7)"
  configured_in: "plugins/soleur/skills/ship/scripts/local-merge-no-remote.sh"

error_reporting:
  destination: "stdout of the session (constitution: operator-protection signals go to stdout); no Sentry on the self-hosted CLI surface"
  fail_loud: "LOCAL-MERGE: not merged — <reason> (exit 3) / exit 2 with a plain usage line"

failure_modes:
  - mode: "no review evidence on the branch"
    detection: "merge refuses with LOCAL-MERGE: not merged — no review evidence (exit 3)"
    alert_route: "session transcript; ship reports it in its final line"
  - mode: "default branch moved since the feature branched"
    detection: "merge refuses (exit 3) naming the sync-then-retest next step; both branches unchanged"
    alert_route: "session transcript"
  - mode: "default branch checkout mid-operation, missing, or under rebase/bisect"
    detection: "merge refuses (exit 3) naming the checkout"
    alert_route: "session transcript"
  - mode: "default branch cannot be determined"
    detection: "base/merge print one plain line and exit 2/3"
    alert_route: "session transcript"
  - mode: "remotes exist but none is origin"
    detection: "detect prints SHIP_REMOTE=present for any remote; ship keeps its normal path (unchanged behaviour)"
    alert_route: "session transcript"

logs:
  where: "the Claude Code session transcript (stdout of each Bash call)"
  retention: "the session transcript's retention on the operator's machine"

discoverability_test:
  command: bash plugins/soleur/skills/ship/scripts/local-merge-no-remote.sh detect
  expected_output: "SHIP_REMOTE="
```

## Architecture Decision (ADR/C4)

### ADR

Create ADR-331 (provisional — re-verify the next free ordinal against `origin/main` at ship;
sweep this plan + tasks for the old number on renumber) via `soleur:architecture`:
"`soleur:ship` finishes with a local fast-forward merge when the repository has no git remote".
Records CTO rulings 1-8 and the rejected alternatives (squash, `--no-ff` in the default
checkout, operator-only "manual merge" message, a record file as floor proof, treating any remote as no-remote).

### C4 views

No C4 change. Checked all three model files: the relevant edge `engine -> github "Git
operations and CI"` stays true where a remote exists; the new mode adds no external actor
(the founder already exists as an actor), no external system (it removes GitHub from the
path rather than adding one), no container or data store, and no access-relationship change.
Backed by a green `bash plugins/soleur/test/c4-count-parity.test.sh` run at work time.

### Sequencing

ADR is authored in this PR, status `active`.

## Guard Contract

### Guard 1 — local-merge safety predicate

**Property.** `local-merge-no-remote.sh merge` moves the default branch only when the repository has zero remotes, the branch carries review evidence on `refs/heads/<default>..HEAD`, the default branch's previous tip is an ancestor of the feature tip, and no checkout of the default branch is mid-operation — otherwise both branches are unchanged and exactly one `LOCAL-MERGE: not merged - …` line is printed.

**Assembly.** One chokepoint: the `merge` subcommand. Its two write sites are (a) `git -C <default-checkout> merge --ff-only --no-autostash <feature-tip>` and (b) `git fetch . refs/heads/<feature>:refs/heads/<default>`; the script makes no commit. Every precondition (remote count, review evidence, ancestry, in-progress state of the target checkout) is evaluated before (a)/(b); (b) additionally inherits git's own checked-out / rebasing / bisecting refusal and its fast-forward-only refspec rule. No other code path writes the default branch on the no-remote path.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete the ancestry pre-check | RED (default-moved row: exit must be 4 with the sync `Next:`; without the pre-check the fetch refuses with rc 1 and the line/exit differ) |
| 2 | Make `merge` return 0 without writing (own dispatch) | RED (headless and `--answer yes` rows assert the default tip equals the feature tip) |
| 3 | Check review evidence only for the trailer form | RED (row whose only evidence is a `review(scope):` subject on a middle commit) |
| 4 | Remove the target-checkout in-progress check | RED (row with `MERGE_HEAD` in the default checkout) |
| 5 | Always use the fetch write (ignore the checked-out layout) | RED (non-bare row: git refuses "checked out at", exit 3, while the row expects a merge whose files appear in the checkout) |
| 6 | Always use `git -C <checkout>` (second member: bare layout after a compliant non-bare first) | RED (bare-root row: there is no checkout) |
| 7 | Drop the zero-remote precondition | RED (row with a remote added asserts refusal and unchanged tip) |
| 8 | `--answer no` falls through to merge | RED (decline row asserts unchanged tip) |
| 9 | Drop `--no-autostash` | RED (`merge.autoStash=true` row: the overlapping dirty file must be untouched and the merge refused) |
| 10 | Treat `is-ancestor` rc ≥ 2 as "moved" | RED (corrupt-ref row expects the git-error refusal, exit 3, not exit 4) |

**Harness rows.** H1: replace `assert_eq` with `return 0` → `print_results <floor>` reds (anti-vacuity floor from a green run). H2 (must-PASS, non-canonical): default branch named `master`; a dirty-but-untouched tracked file in the default checkout — both must merge (CTO ruling 2).

**Anchor.** No stored value; the property is checked against live refs in fixtures. The review regex is pinned for parity against `.claude/hooks/pre-merge-rebase.sh` (a second, independently maintained copy).

### Guard 2 — remote-only entry points skip in one line

**Property.** With zero remotes, each remote-only entry point (`worktree-manager.sh draft-pr`, `pr-overlap-preflight.sh`) emits exactly its documented output, exits 0, and makes no commit and no `gh` call; `completion-floor.sh --phase ship` passes only for a branch contained in the local default branch with a clean tracked tree.

**Assembly.** Two early zero-remote arms placed before the first side effect (`create_draft_pr()` before `gh pr list`; overlap before the `gh`/`jq` probes) and one arm in `completion-floor.sh` (base resolution + `check_ship()`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Move the draft-pr arm after `gh pr list` / the empty commit | RED (row asserts exactly one output line, zero `gh` calls, commit count unchanged) |
| 2 | Overlap arm placed after the `gh` probe (own dispatch reaches `gh`) | RED (the recording `gh` stub must log zero calls) |
| 3 | Floor passes on ancestry alone (second member: a branch with an uncommitted tracked change after a clean merged one) | RED (dirty row must print `missing=uncommitted-changes`) |
| 4 | Floor treats the default branch itself as merged | RED (row run on `main` must print `missing=local-merge`) |

**Harness rows.** H1: the suite's `print_results` floor. H2 (must-PASS): a repository WITH a remote keeps the old overlap path (no skip token) — covered by the existing overlap suite once its fixtures carry a configured `origin`.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "interactive mode: ask whether to merge locally into the default branch" | reference §Interactive; script `--answer yes\|no` | mapped |
| 2 | "headless mode: merge locally" | reference §Headless; script `--headless` | mapped |
| 3 | "Either way, say which happened." | `LOCAL-MERGE: merged …` / `LOCAL-MERGE: declined …` lines | mapped |
| 4 | "Steps that need a remote (draft PR via worktree-manager `draft-pr`, overlap check, push, PR polling, etc.) skip with one line instead of failing." | reference skip table (agent-printed `SKIPPED (no git remote): <label>`); draft-pr, overlap, floor arms 
| 5 | "Detect 'no remote' robustly (no remotes at all ... keep scope to zero remotes)" | `detect` (`none`/`present`) | mapped |
| 6 | "merging locally into the default branch when the default branch is checked out in another worktree/bare root must be done safely ... decide, record why" | `merge` layout arms; CTO rulings 1-2; ADR | mapped |
| 7 | "a deterministic test covers both modes (interactive answer path and headless) in a temporary repository with no remote, asserting the merge happened (or was declined) and the one-line skips" | `plugins/soleur/test/ship-local-merge-no-remote.test.sh` | mapped |
| 8 | "Keep edits to `ship` SKILL.md in clearly headed sections" | `## No-Remote Local Merge` section | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `local-merge-no-remote.sh` | asks 1-6 | asked |
| `references/no-remote-local-merge.md` | asks 1-4 | asked |
| ship SKILL.md section | ask 8 | asked |
| `worktree-manager.sh` draft-pr arm | ask 4 ("draft PR via worktree-manager `draft-pr`") | asked |
| `pr-overlap-preflight.sh` arm + `pr-overlap.md` + overlap test regex | ask 4 ("overlap check") | asked |
| `completion-floor.sh` base + ship arm | ask 4 ("PR polling, etc.") | asked |
| `completion-floors.ts` `local-merge` id | — | inferred — justification: enforcement contract — the TS file is the declared SSoT the bash verifier mirrors; check ids must match |
| `detect` `base=` value + reference base rule | — | inferred — justification: without it the earlier phases read a nonexistent `origin/main` and several gates fail open silently (Research Reconciliation), so "review has passed" cannot be checked |
| ship SKILL.md byte offset (Important Rules bullet trim) | — | inferred — justification: enforcement contract — `lint-skill-body-budget.py` fails any growth past the merge-base ceiling (69 bytes headroom) |
| ADR-331 | ask 6 ("decide, record why") | asked |
| `scripts/lib/test-affected-paths.sh` classification | — | inferred — justification: `lint-orphan-test-suites.sh` reds an unclassified suite |
| `ship-local-merge-no-remote.test.sh` | ask 7 | asked |

### Split Assessment

- Subsystems touched: 3 — `plugins/soleur`, `scripts`, `knowledge-base`
- Planned files: 13 | Estimated changed lines: ~720
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Files to Create

- `plugins/soleur/skills/ship/scripts/local-merge-no-remote.sh`
- `plugins/soleur/skills/ship/references/no-remote-local-merge.md`
- `plugins/soleur/test/ship-local-merge-no-remote.test.sh`
- `knowledge-base/engineering/architecture/decisions/ADR-331-ship-local-merge-when-no-remote.md` (ordinal provisional)

## Files to Edit

- `plugins/soleur/skills/ship/SKILL.md` — new `## No-Remote Local Merge` section; shorten the `Register / policy update PRs` bullet (byte offset).
- `plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh` — `create_draft_pr()` zero-remote arm.
- `plugins/soleur/skills/ship/scripts/pr-overlap-preflight.sh` — zero-remote arm.
- `plugins/soleur/skills/ship/references/pr-overlap.md` — machine-line grammar + no-remote sentence.
- `plugins/soleur/test/pr-overlap-preflight.test.sh` — grammar regex accepts ` skipped=no-remote`; a new zero-remote row (exit 0, the skip token, zero `gh` calls, jargon-free human line). **Fixture fix required:** every existing fixture repo (`repo_base()` and `REPO_B`) is built with `git init` + a hand-written `refs/remotes/origin/main` and NO configured remote, so the new zero-remote arm would short-circuit every existing row. Add `git remote add origin https://example.invalid/example-org/example-repo.git` in `repo_base()` and for `REPO_B` so those rows keep testing what they test ("a remote exists; the starting point is or is not fetched"). The script runs no `git fetch`, so the placeholder URL is never contacted.
- `plugins/soleur/scripts/completion-floor.sh` — `BASE_REF` resolution + `check_ship()` zero-remote arm.
- `plugins/soleur/lib/completion-floors.ts` — add the `local-merge` check id to the `ship` floor (the file header says the bash verifier mirrors it and check ids must match).
- ~~`scripts/lib/test-affected-paths.sh` — classify the new suite.~~ Dropped at implementation: a glob-registered suite has no `run_suite` line to bind (INDEX-UNBOUND); the suite is selected through derived edges.
- Added at review (see Review Reconciliation): `plugins/soleur/skills/review/scripts/emit-review-trailer.sh`, `plugins/soleur/skills/archive-kb/scripts/archive-kb.sh`, `plugins/soleur/skills/one-shot/SKILL.md` (Step 8), `worktree-manager.sh` `cleanup_merged_worktrees`.
- `knowledge-base/engineering/architecture/decisions/` index/README if the ADR corpus keeps one (verify at work time).

## Review Reconciliation (2026-11-30)

The review panel (11 seats) changed these parts of the contract above; where they disagree, this
section and the script header win.

- **Zero-commit branch** prints `already merged` (exit 0), not `nothing to merge`: nothing is left
  unshipped. The already-merged check now runs BEFORE `--answer no`, so a declined answer on a merged
  branch does not print a false `declined` line.
- **Write target is the checked SHA** (`git fetch . <sha>:refs/heads/<default>`; `git -C <checkout>
  merge --ff-only <sha>`), never the branch name re-read later. Feature and bare-HEAD names are read
  as full refs (`--short` returns `heads/x` when a tag `x` exists).
- **Checked-out layout** now proves the registered directory is the default's checkout in THIS
  repository (common dir, toplevel, HEAD) and refuses a prunable entry and a default checked out more
  than once; the worktree list is read with `--porcelain -z` (git 2.36 floor, refused with a version
  line below it). Guard 1 row 10 (corrupt ref, rc ≥ 2) has no fixture; it is reached only by a
  corrupt repository.
- **Environment:** `git rev-parse --local-env-vars` plus `GIT_NAMESPACE` are unset once at the top.
- **Printed commands** shell-quote every path and name; the undo checks the state it reverts.
- **Base resolution:** `init.defaultBranch` also applies when neither main nor master exists (the
  setting the refusal tells the user to make); a default named `unresolved` is refused (sentinel
  collision); a legacy `.git/remotes`/`.git/branches` file counts as a remote. Settled decision 4 is
  amended accordingly (ruled inline by the lead, 2026-11-30: the code was right, the ruling text was
  incomplete).
- **Floor:** only plan, work, qa and ship fail closed on an undecidable base; `detect-failed` is a
  separate token; a failing `git status` is `git-error`.
- **Out-of-script fixes:** `emit-review-trailer.sh` and `archive-kb.sh` take the zero-remote base from
  `detect`; `cleanup-merged` skips its main-checkout update with zero remotes; one-shot Step 8 allows
  DONE on a `LOCAL-MERGE: merged`/`already merged` line plus a passing floor.
- Portability item 16: git ≥ 2.36 (`--porcelain -z`), ≥ 2.47 for the checked-out-nowhere write.

## Open Code-Review Overlap

None. Checked at plan time (REST `repos/jikig-ai/soleur/issues?labels=code-review&state=open`,
96 open items, bodies searched for every planned path; `gh issue list` itself returned 401 in this
sandbox, so the REST list was used): no open scope-out names any file in Files to Create/Edit.

## Non-Goals

- `cleanup-merged` support for no-remote repos (it returns early on fetch failure). The local path leaves the branch and worktree in place and prints the cleanup command (CTO ruling 5); a separate fix would need its own design for `[gone]`-less detection. Documented here, no issue filed (no concrete trigger yet).
- Repos that have remotes but no `origin` (e.g. only `upstream`): unchanged — `detect` prints `present` and ship keeps its normal path (CTO re-ruling 14 / plan review).
- A configured-but-unreachable remote, or a read-only token: unchanged (explicitly out of scope per the brief).
- Rewriting the ~40 `origin/main` sites in SKILL.md; the substitution rule in the reference covers them for this mode.

## Acceptance Criteria

- [ ] AC1 — `detect` prints exactly `SHIP_REMOTE=none base=<name>` (zero remotes; `base=master` in a master-only repo), `SHIP_REMOTE=none base=unresolved` (main and master, no `init.defaultBranch`), `SHIP_REMOTE=present` (any remote); exit 0; exit 2 outside a repository.
- [ ] AC2 — `merge --headless` with review evidence fast-forwards the default branch to the feature tip and prints the one merged line (non-bare layout: default checked out in another worktree, files move; bare layout and parked main worktree: default checked out nowhere).
- [ ] AC3 — `merge --answer yes` behaves as AC2; `merge --answer no` leaves the default branch unchanged and prints the one declined line.
- [ ] AC4 — Every refusal prints exactly one `LOCAL-MERGE: not merged - … Next: …` line, exits 3 (4 for default-moved), and leaves both tips unchanged: no review evidence, default moved, checkout mid-operation, default rebased or bisected in another worktree, dirty overlapping file (with and without `merge.autoStash`), remote present, detached HEAD, on the default branch, ambiguous default, own tracked changes (a zero-commit branch is `already merged`, see Review Reconciliation).
- [ ] AC5 — A re-run after a merge prints `LOCAL-MERGE: already merged - …` and exits 0.
- [ ] AC6 — `worktree-manager.sh draft-pr` in a zero-remote repo prints exactly `SKIPPED (no git remote): draft PR`, makes no commit, makes no `gh` call, exits 0.
- [ ] AC7 — `pr-overlap-preflight.sh` in a zero-remote repo prints the one plain line + `SOLEUR_OVERLAP exit=0 prs=none vehicle=none skipped=no-remote`, exits 0, makes no `gh` call; the existing overlap suite stays green with its fixtures carrying a configured `origin`.
- [ ] AC8 — `completion-floor.sh --phase ship` with zero remotes: pass after a merge; `missing=local-merge` before a merge, after a decline, and on the default branch itself; `missing=uncommitted-changes` with tracked changes; `missing=base-unresolved` (exit 2) when the base is undecidable; the work phase reads `refs/heads/<name>` as its base.
- [ ] AC9 — ship SKILL.md has exactly one `## No-Remote Local Merge` heading whose body runs `local-merge-no-remote.sh" detect` and links `./references/no-remote-local-merge.md`; the file stays within its `skill-body-budget.json` ceiling (net growth ≤ 0 bytes, measured).
- [ ] AC10 — The reference carries the interactive question, the headless rule, the outcome table with each next step, the one-round sync rule, a skip row for draft PR, overlap check, push, pull request and merge poll, and the script rows.
- [ ] AC11 — `bash plugins/soleur/test/ship-local-merge-no-remote.test.sh` passes with an anti-vacuity floor; `bash plugins/soleur/test/pr-overlap-preflight.test.sh` passes; `bash plugins/soleur/scripts/completion-floor.test.sh` passes; the default affected gate (`bash scripts/test-all.sh`) is green or each failure is proven pre-existing on `main`.
- [ ] AC12 — ADR created; `bash plugins/soleur/test/c4-count-parity.test.sh` green.

## Test Scenarios

All `unit`/`integration` (shell, temp repositories, no network, a recording `gh` stub). File:
`plugins/soleur/test/ship-local-merge-no-remote.test.sh`.

- `detect`: zero remotes → `SHIP_REMOTE=none base=main` (whole line); master-only → `base=master`; main+master → `base=unresolved`; main+master+`init.defaultBranch=main` → `base=main`; any remote → `present`; outside a repo → exit 2.
- Headless, non-bare (main checked out in the main worktree): main == feature tip; the main checkout has the feature file; one merged line plus nothing else.
- Interactive yes: merged. Interactive no: main unchanged; exactly the declined line.
- Bare root with main checked out nowhere: merged via fetch. Parked main worktree (main checkout on another branch): merged via fetch.
- Default moved (bare layout): exit 4, the sync `Next:`, both tips unchanged; after `git merge --no-edit refs/heads/main` in the feature worktree, merged and the moved commit kept.
- No review evidence: exit 3, unchanged. Evidence only as `review(scope):` on a middle commit: merged. Review regex parity with `.claude/hooks/pre-merge-rebase.sh`.
- `MERGE_HEAD` in the main checkout: refused. Dirty but untouched tracked file there: merged, file kept. Dirty tracked file the fast-forward would change: refused, file untouched; same with `merge.autoStash=true`.
- Main under rebase / under bisect in another worktree: refused (git's check).
- Remote present: refused. Detached HEAD: refused. On main: refused. Zero-commit branch: `already merged`, exit 0. Own uncommitted tracked change: refused.
- Re-run after merge: `already merged`, exit 0.
- `draft-pr` zero remotes: exactly the skip line, no commit, zero `gh` calls.
- Overlap zero remotes: the two lines, exit 0, zero `gh` calls (also as a row in the overlap suite).
- Floor: pass after merge; `missing=local-merge` before / after decline / on main; `missing=uncommitted-changes`; `missing=base-unresolved` exit 2.
- Wiring: one SKILL.md heading; the section's detect line and reference link; reference rows for draft PR, overlap check, push, pull request, merge poll; the interactive and headless rule lines.
- Regression for the issue: a zero-remote repo where draft-pr and the overlap check previously failed now prints one skip line each, and headless ship's merge lands.

## Success Metrics

A no-remote ship run ends with one `LOCAL-MERGE:` line and only `SKIPPED (no git remote):` lines for remote steps; no failure output from remote-only steps.

## Dependencies & Risks

- **Byte budget collision with the sibling item that also edits ship SKILL.md.** Both branches must stay within the merge-base ceiling; this branch is net ≤ 0 so it does not consume the sibling's headroom. Coordinator merges.
- **ADR ordinal collision** with sibling PRs — provisional, re-verified at ship.
- **Agents applying the substitution rule unevenly** — mitigated by `detect` printing the exact base once and the per-script rows.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO agent (ruled): fast-forward-only with sync merge in ship's own worktree; layout-gated ff-merge vs fast-forward-only `git fetch .` (re-ruled after plan review); refuse on in-progress operations, not on dirty files; script-enforced review evidence; zero-remote scope with a `no-origin` stop; completion floor must resolve its base locally; overlap grammar update in the same change; record an ADR. Medium risks flagged: uneven application of the `origin/main` substitution (mitigated by `base`), overlap grammar pin, rebase/bisect on the default branch (handled).

Product/UX Gate: not applicable — no UI surface (Files lists contain no UI-surface paths); tier NONE.

## References & Research

- Prior art (community, not installed): an interactive-only "finish a development branch" skill offering merge-locally / PR / keep / discard.
- ADR-099 (git surface topology), ADR-015 (decoupled work/ship).
- Learnings listed under Research Insights.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6.
- Ship SKILL.md has 69 bytes of headroom: measure with `wc -c` and the budget lint after every edit to it.
- `git rev-parse --is-bare-repository` is false inside a worktree of a bare repo — read `core.bare` from the common dir.
- Never `git worktree list --porcelain | grep -q` under `pipefail` — capture first.
