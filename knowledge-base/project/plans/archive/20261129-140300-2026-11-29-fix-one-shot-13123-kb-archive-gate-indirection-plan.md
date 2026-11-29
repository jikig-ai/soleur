---
title: "fix(ci): enforce KB archival as a kb-archive member step of the required guards-ruleset umbrella"
date: 2026-11-29
type: fix
slug: fix-one-shot-13123-kb-archive-gate-indirection
branch: feat-one-shot-13123-kb-archive-gate-indirection
issue: 13123
closes: 13123
priority: p3
domain: engineering
lane: single-domain
brand_survival_threshold: none
---

# fix(ci): enforce KB archival as a `kb-archive` member step of `guards-ruleset`

## Enhancement Summary

**Deepened on:** 2026-11-29
**Agents:** architecture-strategist, security-sentinel, code-simplicity-reviewer, then one CTO ruling on six literal-text points (A to F, all accepted; rows in `decision-challenges.md`).

### Key improvements

1. The ruled `git diff` line gains `--ignore-submodules=none`: without it `plugins/soleur/test/changed-path-readers.test.sh` reds (its exemption table is in a forbidden path), and a `.gitmodules` `ignore = all` hides a gitlink.
2. The PR base is `refs/remotes/origin/main`: a tag named `origin/main` otherwise makes the census compare the head with itself. `merge_group` fails when base equals head.
3. Four mutation rows could not go red as first written (main-ahead rows appear as `D`; the newline row fails either way; the mixed row depends on sort order). They are rewritten, and the parity rows assert WHY each side denied.
4. Two registration surfaces were missing: `scripts/test-affected-kb-consumers.test.sh` and the gate script's own `fixture-relative-assert` row.
5. Prototype wiring additionally passes `scripts/ci-push-dedupe.test.sh` (226/0).

## Overview

The PreToolUse hook `.claude/hooks/ship-kb-archive-gate.sh` is a text matcher. A merge spelled
through indirection (`bash -c`, `gh api .../merge`, an alias) reaches GitHub without it. The CTO
ruling for #13123 (option 2b, binding, recorded in the branch's `cto-ruling.md`) moves enforcement to
a place no spelling can avoid: a member step of the already-required `guards-ruleset` check.

This PR ships one ~100-line bash gate, its suite, one CI step, the registration rows, an ADR-032
addendum, and one learning about merging on a stale deploy-pin premise. No ruleset, Terraform or
production change.

## Research Insights

**Premise Validation (measured 2026-11-29 00:2xZ).** #13123 OPEN. #12686 OPEN (Phase 5.8 is vacuous).
#9142 OPEN. PR #13143 is the only open PR naming #13123 (collision pre-check). Every cited file exists
on this branch. The design was ruled against the ADR corpus (ADR-032, ADR-139, ADR-270), and the
`parked-hold` member (#12396) is the shipped precedent for the same shape.

**Ruling claims re-measured and held:**

- Ruleset 14145388: SQUASH, ALLGREEN, `max_entries_to_build: 1`, `guards-ruleset` required and pinned to 15368.
- Phase 5.8 compares the merge with itself: 0 rows for 72e4e62c82, cdef227328, 805f7671b6, which land
  2, 1 and 2 live rows against their first parents.
- The wiring was prototyped in a scratch clone (job `permissions:`, step after `cve-safe-status`, member
  row before `lockfile-sync`): `lint-umbrella-aggregate.sh` OK (5 umbrella jobs),
  `required-checks-merge-group-coverage` 73/0, `required-checks-canonical-parity` all passed,
  `bot-synthetic-unreachability` 9/0.
- `lint-umbrella-aggregate.sh` rule (h) accepts the ruled `if:` (parenthesised event atoms) and its
  job-key allow-list already contains `permissions`.
- `DEFAULT` checkout of the job is `fetch-depth: 0`, so `origin/main`, the PR head (second parent of the
  merge ref) and `merge_group.base_sha` are all local. The gate performs no fetch.

**Factual contradictions and additions (see Research Reconciliation below).**

**Precedent to copy:** `scripts/ci-parked-hold.sh` and `scripts/ci-parked-hold.test.sh` (stubbed `gh`,
`env -i` runner, live label read with `.number` binding, one bounded retry, refusal 78 under `set -x`,
parsed-YAML wiring pins, per-mutant probes).

**Learnings applied:** assert the wiring and not only the helper
(`2026-09-20-every-guard-pinned-the-artifact-and-none-pinned-the-wire.md`); pin the executed program,
not the spelling (`2026-09-19-every-guard-i-shipped-pinned-spelling-not-the-executed-program.md`); a
merge commit may carry only a `merge_group` run
(`workflow-patterns/2026-11-09-a-merge-commit-may-never-carry-a-push-run-check-merge-group.md`); a red
required check can still merge by admin
(`workflow-patterns/2026-11-11-a-red-required-check-can-still-merge-enumerate-every-red-before-un-redding.md`).

**Property List.**

1. No `merge_group` build and no non-draft `pull_request` run can be green on `guards-ruleset` while its diff against its
   merge base lands an A/M/T path under the three KB roots outside the exempt set, unless the PR
   carries the live label `kb-archive-exempt`.
2. The verdict does not depend on how the merge command is spelled.
3. Drafts stay workable: a draft reports the count and passes.
4. An unreadable input fails; it is never read as clean.
5. The CI predicate and the hook predicate agree on every tested commit.

**Cut List.** Client deny-list (cut by the ruling). Shared lib between hook and CI (constraint 9: copy
plus differential parity test). Phase 5.8 repair (owned by #12686). New required context, ruleset or
Terraform write, synthetic-check change (an existing umbrella already carries the context). A gate
self-test member step (the suite is registered in `test-all.sh`, which the required `test` context runs).

**Research decision:** strong local context and a binding ruling, so external research, community
discovery and the functional-overlap registry search are skipped. Scoped advisor consult skipped for the same reason.

## Research Reconciliation: Ruling and Brief vs. Codebase

| Claim | Reality (measured) | Plan response |
|---|---|---|
| Brief: run 46202944974 was cancelled after `migrate`; deploy never ran | True of attempt 1 (run_started 23:43:14Z, updated 23:51:59Z; `deploy` and `verify-migrations` cancelled at 23:51:51Z without doing work). Attempt 2 was re-run at 2026-11-29T00:19:09Z, triggering actor `deruelle`; `deploy`, `live-verify` and `verify-peer-deploy` succeeded by 00:21:30Z, run concluded success at 00:22:27Z. `verify-migrations` was skipped on attempt 2 | Learning states both attempts and re-reads before writing |
| Brief: `app.soleur.ai/health` serves 43234154a2 v0.415.0 on 2026-11-29 | True earlier; at 00:25Z it serves 7d736b7e59, v0.415.1 | Learning dates each reading; it must not print the earlier one as current |
| Brief: PR merged 22:05:28Z, issue closed 22:05:30Z | PR #13132 `mergedAt` 22:05:26Z; issue #12937 `closedAt` 22:05:28Z (timeline `closed` event 22:05:30Z); release push run 46194870075 created 22:05:28Z, `release / release` failed, run updated 22:11:09Z | Learning uses the API fields by name |
| Brief: next push release 46202756114 (23:40:50Z) succeeded | Holds (success, updated 23:47:45Z) | used as given |
| Ruling 1: hook header has "the two Phase 5.8 is the backstop claims" | Three sentences in two comment blocks: `postmerge Phase 5.8 is the` / `backstop that catches the landed result`; `postmerge Phase 5.8 is the net`; `Phase 5.8` / `catches the landed result` | Edit all three |
| Ruling: "The 13 still-live files are not in this diff" | 99 tracked files are live under the three roots today; 13 is the recent-leak subset | None of the 99 is touched; the census is diff-scoped so they do not redden later PRs unless modified |
| Ruling 1 file list | The `guards-ruleset` comment block in `ci.yml` also says every member step is `if: !cancelled()`, "no event gating is needed or allowed here" and "every member here is unconditional" | Edit those comment sentences in the same step, otherwise the file contradicts the new member |
| Ruling 1 "nothing under `plugins/soleur/`" | `plugins/soleur/test/fixture-relative-assert.baseline.txt` is a row-by-row baseline over every tracked `*.sh`; a new suite that adds a row would force an edit there | The suite AND the gate must add ZERO rows (in the gate, bind the temp file directly from `mktemp`): guard every fixture path with the byte-equal `assert_fixture_dir` and use absolute `mktemp -d` operands |
| Not in ruling | `.github/workflows/ci.yml`, `scripts/test-all.sh` and `scripts/lib/test-affected-paths.sh` are in `scripts/ci-oracle-surface.txt`, so `oracle-review-required` applies | Passes by the author arm (PR author `deruelle`); verify on the PR, no extra work |
| Ruling 4: `git diff -z --no-renames --name-only --diff-filter=AMT` | Reds `changed-path-readers.test.sh` ("1 unlisted") and misses a gitlink under `.gitmodules` `ignore = all` | CTO ruling A: add `--ignore-submodules=none`. The hook lacks the flag, so that row is CI-only and the hook's hole is a stated residual |
| Ruling 4: `merge-base(origin/main, head)` | A tag `origin/main` (fetched at depth 0) shadows the remote ref | CTO ruling B: `refs/remotes/origin/main`, CI-only decoy-tag row |
| Ruling 9: "branch behind a main that gained live rows (pass)" | Correct as a must-pass, but it cannot kill the tip-instead-of-merge-base mutant (the rows read as `D`, which AMT drops) | Keep it; add a row where main modified and archived a pre-existing live file |
| Not in ruling | `scripts/test-affected-kb-consumers.test.sh` flags a suite with KB literals whose edge set omits them | Build KB fixture paths from a variable; a residual goes in `scripts/test-affected-kb-consumers.baseline.txt` (outside `plugins/`) |
| Not in ruling | `scripts/guard-vacuity-floor.test.sh` covers `scripts/`, so a suite floor must be scannable and must FIRE | Literal `-lt` floor reported by `printf` and `exit 1` inside the `if` |

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing on a user surface. Maintainers see a required check that wrongly blocks or wrongly passes a merge.
- **If this leaks, the user's data is exposed via:** no vector. The step reads a public PR's labels with a job token limited to `contents: read` and `pull-requests: read`, and prints sanitized repository paths.
- **Brand-survival threshold:** none
- **Threshold decision (challengeable):** repository-internal CI hygiene on a public repo; no user data, money or workflow is reachable from the diff.
- `threshold: none, reason: the diff touches only CI wiring, repository scripts and knowledge-base text, with no user-facing runtime path.`

## Files to Create

- `scripts/ci-kb-archive-gate.sh`
- `scripts/ci-kb-archive-gate.test.sh`
- `knowledge-base/project/learnings/workflow-patterns/2026-11-29-an-outage-is-not-a-hold-re-read-the-deploy-pin-before-arming-a-merge.md`

## Files to Edit

- `.github/workflows/ci.yml` — job `guards-ruleset`: `permissions:`, the step, the `member` row, and the header/job comment lists and the three now-false comment sentences.
- `scripts/required-checks.txt` — comments only, `guards-ruleset` member list and disposition. No context line changes.
- `scripts/test-all.sh` — one `run_suite "scripts/ci-kb-archive-gate"` row directly after the `scripts/ci-parked-hold` row.
- `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv` — via `python3 scripts/regenerate-shard-manifest.py --incremental --write`, never by hand.
- `scripts/lib/test-affected-paths.sh` — `AFFECTED_SCRIPTS_CI_KB_ARCHIVE_GATE_PATHS`.
- `scripts/test-affected-kb-consumers.baseline.txt` — only if a KB literal cannot be avoided.
- `.github/CODEOWNERS` — two rows beside the `ci-parked-hold` rows (routing text only).
- `.claude/hooks/ship-kb-archive-gate.sh` — comments only.
- `knowledge-base/engineering/architecture/decisions/ADR-032-github-branch-protection-as-iac.md` — addendum.

## Files to Delete

- `scripts/followthroughs/kb-archive-gate-indirection-13112.sh` (no other file references it).

## Implementation Phases

### Phase 1: RED — the suite first (`scripts/ci-kb-archive-gate.test.sh`)

Skeleton from `ci-parked-hold.test.sh`: private-PATH `gh` stub that accepts only
`api repos/jikig-ai/soleur/pulls/<N>` and logs every call; `env -i` runner; synthesized git fixtures
under an absolute `mktemp -d`, each path guarded by the byte-equal `assert_fixture_dir`; every `git`
spawn runs with the `GIT_*` location variables unset, `GIT_CONFIG_GLOBAL=/dev/null` and
`GIT_CONFIG_SYSTEM=/dev/null`. Verdict counters move only in `ok`/`bad`; a `PASS+FAIL == TOTAL` check
and a literal floor end the file. The shared setup (bare origin, work clone) is built once and each
row branches from it, to keep the suite under roughly 30 s.

Groups:

- **A. Census and parity.** For each row, commit once and run the CI script FIRST (`merge_group` arm, valid `head_ref`, `gh` stub answering
  "no label", `MG_BASE_SHA` pinned per row), then the real hook (`gh pr merge --squash` payload on a pushed, hook-legal feature branch,
  `SOLEUR_SKIP_KB_ARCHIVE_GATE` unset, incident root and session-state root redirected as in `ship-kb-archive-gate.test.sh`).
  Assert the expected verdict of each AND deny iff exit 1, and the REASON: a fail row needs the hook text `lands KB artifacts at live paths`
  and the CI live-rows message; a pass row needs rc 0, empty hook stderr and `no live KB rows`. Rows: live spec, live plan,
  live brainstorm, depth-1 `specs/x.md`, M of an already-live sibling, T, R live to archive (pass), R archive to live (fail), R non-KB to
  live (fail), nested `specs/<d>/archive/x` (fail), `specs/.gitkeep` (pass), D-only (pass), learnings and engineering (pass),
  archive-only (pass), newline and non-ASCII LIVE paths (fail), newline and non-ASCII ARCHIVE paths (pass), branch behind a main that gained
  live rows (pass), branch behind a main that MODIFIED and ARCHIVED a pre-existing live file (pass), and one mixed row
  whose archived path sorts before its live path (`plans/archive/a`, then `plans/z.md`; fail). Any row that moves `main` gets its own origin and clone.
- **A2. CI-only rows** (the hook differs by ruling): added gitlink with `.gitmodules` `ignore = all` (fail); tag named `origin/main` at
  the PR head (fail). `pull_request` arm: the two behind-main rows; checked-out HEAD on clean main with a live `PR_HEAD_SHA` (fail), and the same decoy for `MG_HEAD_SHA`.
- **B. Event arms.** `pull_request` non-draft enforces; `PR_DRAFT` literal `true` with rows exits 0 with a notice carrying
  the count; `draft` empty, `TRUE`, `1` or `false` enforces; `merge_group` ignores draft; push and
  `workflow_dispatch` no-op with zero `gh` calls; a subdirectory cwd gives the same verdict. `BASE == HEAD` on `merge_group` fails, on `pull_request` passes.
- **C. Fail closed.** Empty, short, uppercase and unknown sha; missing `refs/remotes/origin/main`; unrelated histories (no merge base);
  `git diff` rc != 0 (a `git` shim that fails only the `diff`); `rev-parse --show-toplevel` or `cd` failing; `mktemp` failing; an unreadable
  census file after a good diff; malformed REPO, PR_NUMBER or head_ref when rows exist. Each asserts non-zero AND its own fixed message.
- **D. Label arms** (rows exist): present, absent, near-miss (`kb-archive-exempt-x`, `KB-archive-exempt`,
  `x-kb-archive-exempt`), API failure twice, fail then succeed (retry), wrong-PR body, labels not an array,
  zero-padded number, `merge_group` `head_ref` parse (regex parity-pinned to `ci-parked-hold.sh`). Zero `gh` calls on a clean head.
- **E. Output.** Max 10 rows plus a "+N more" count, 80 chars; rows are plain fixed-prefix lines and no path text is in an
  `::error::` or `::warning::` payload (count only). Paths containing `%0A`, `::error::`, `##[`, `###[`, control bytes and non-ASCII are neutralised.
  The label text differs per event and each is asserted. `set -x` with a live `GH_TOKEN` exits 78 and prints no token.
- **F. Wiring from a PyYAML parse.** Step keys exactly `id,if,name,env,run`; `if`, `run` and each `env` value equal the
  ruled strings (`GH_TOKEN` exactly `${{ github.token }}`); job permissions exactly `{contents: read, pull-requests: read}`; `GH_TOKEN` in
  no other step or job/workflow env of the umbrella; the step is the next one after `cve-safe-status`; the member row
  equals its exact line; no job-level `if:`; the path parsed from `run:` exists and is the file the suite executes. Mutated copies:
  `|| failed=1` dropped, `continue-on-error` added, scope narrowed, `if` narrowed to `pull_request`, `PR_DRAFT`
  or `MG_BASE_SHA` mapped from another expression, member row deleted, step moved before `cve-safe-status`. Each must be rejected with its named reason,
  and the unmutated copy must pass first.
- **G. Documentary indirection**, exactly two: `bash -c 'gh pr merge 7 --squash'` and
  `gh api -X PUT repos/o/r/pulls/7/merge`. On a live-row head the hook exits 0 with no deny and the CI script exits 1; a direct `gh pr merge --squash` deny is the positive control.
- **H. Script mutants**, one targeted probe per row of the Guard Contract matrix below.

Run it and record the RED (script absent).

### Phase 2: GREEN — `scripts/ci-kb-archive-gate.sh`

`set -uo pipefail`, then the trace refusal (exit 78), then:

1. Inputs, all env: `EVENT_NAME`, `REPO`, `PR_NUMBER`, `PR_DRAFT`, `PR_HEAD_SHA`, `MG_HEAD_SHA`, `MG_BASE_SHA`,
   `MG_HEAD_REF`, `GH_TOKEN`, `KB_ARCHIVE_RETRY_SLEEP` (default 2; the suite sets 0).
2. Any event but the two: print one line, exit 0.
3. `git rev-parse --show-toplevel` then `cd`, each rc checked, so the pathspecs are root-relative whatever the cwd.
   Resolve HEAD and the base ref: `pull_request` uses `PR_HEAD_SHA` and `refs/remotes/origin/main`; `merge_group` uses
   `MG_HEAD_SHA` and `MG_BASE_SHA`. Shas must match `^[0-9a-f]{40}$` and `git cat-file -e <sha>^{commit}`.
   `BASE=$(git merge-base <ref> <head>)`, non-empty or fail. On `merge_group` only, `BASE == HEAD` fails.
4. `git diff -z --no-renames --ignore-submodules=none --name-only --diff-filter=AMT "$BASE" "$HEAD" -- <three roots, no trailing slash>`
   into a file bound directly from `mktemp` (rc checked), diff rc checked, the read redirect checked (a failed redirect must not read as zero rows),
   read with `read -r -d ''`, exempt cases from constraint 4.
5. Zero rows: print `kb-archive: no live KB rows`, exit 0, no `gh` call.
6. Draft arm (`pull_request` and `PR_DRAFT` exactly `true`): `::notice::` with the count, exit 0.
7. Hatch: validate REPO and the PR number (or parse the queue ref with the `ci-parked-hold.sh` regex), one
   `gh api repos/$REPO/pulls/N` with one bounded retry, body must name the same number and carry a label array, exact
   name compare. Present: exit 0 per the exempt-pass text below. Absent or unreadable: fail with distinct messages.
8. Failure text: `::error::` with fixed text and a count, then the sanitized rows as plain fixed-prefix lines; `bash plugins/soleur/skills/archive-kb/scripts/archive-kb.sh` from the
   branch; manual `git mv` into the root's own archive for names the slug does not match; revert an edit to a sibling's
   live spec; the label. `pull_request`: "label, then re-run the failed job" (`ci.yml` has no `labeled` trigger). `merge_group`: "add the label `kb-archive-exempt`, then re-queue the PR".

Exempt pass: `::warning::` with a count only, rows on plain lines (CTO ruling F). Row sanitizer under `LC_ALL=C`: `%` and every byte outside 0x20-0x7E to `?`,
then `##[` to `#-[` until none is left (precedent `plugins/soleur/scripts/plugin-delivery-canary.sh`), then 80 chars, 10 rows. Output-only, so it cannot change a verdict.

### Phase 3: Wiring and registration

1. `ci.yml`: job `permissions: {contents: read, pull-requests: read}` on `guards-ruleset`; the step
   immediately after `cve-safe-status`; the member row
   `member kb-archive 'pull_request,merge_group' 'kb-archive' '${{ steps.kb-archive.conclusion }}' '${{ steps.kb-archive.outcome }}' || failed=1`
   after the `cve-safe-status` row; header member list; comment sentences. The step's `env:` maps each
   input from `github.event...` expressions; nothing is interpolated in `run:`.
2. `required-checks.txt` comment: `kb-archive: CONTENT-SCOPED, UNREACHABLE` with ALLOWED_PATHS
   {weakness-digest.md} disjoint from the three roots, plus the #6049 re-derivation note.
3. `test-all.sh`, affected-paths array (edge set = the files the suite opens: both new files, the hook,
   `.claude/hooks/lib/`, `ci.yml`, `ci-parked-hold.sh`, `merge-queue-cla-verify.sh` if the regex parity
   pin reads it, this file), shard manifest via the generator, CODEOWNERS.
4. Hook comment edits: the three Phase 5.8 sentences now name the `kb-archive` member step of `guards-ruleset` as the server-side control, plus one
   line that `SOLEUR_SKIP_KB_ARCHIVE_GATE=1` does not bypass CI, plus the residuals. `bash -n` and the existing suite prove no code
   change; `git diff -U0` on the hook shows only comment lines.
5. Delete the follow-through probe.
6. `bash scripts/lint-orphan-test-suites.sh` green.

### Phase 4: ADR-032 addendum

`## Addendum 2026-11-29 (#13123)`: decision (ruled by CTO agent, 2026-11-29), hosting reason, evaluation, the
conditional-member note, the residuals listed below, the assumption on `max_entries_to_build`, and that no ruleset,
Terraform, canonical-JSON or synthetic list changed.

### Phase 5: Learning

Write `an-outage-is-not-a-hold-...md` (frontmatter as siblings: title, date, category, tags, related). Content:

- **What happened.** #13136 (7d736b7e59) merged 2026-11-28T23:40:48Z on the premise "prod is pinned". The push release run 46202756114
  succeeded and started run 46202944974. Attempt 1 was cancelled after `migrate` succeeded (migrations 187 and 188 applied, both
  additive; `verify-migrations` and `deploy` cancelled before starting). Attempt 2 (see the reconciliation table) later completed the deploy.
- **Why the premise was stale.** The "pin" was the outage issue #12937 (zot mirror bridge), never an enforced hold. It closed
  at 22:05:28Z through another PR's closing keyword (PR #13132, merged 22:05:26Z), while the release run created at that same
  second (46194870075) still failed. The next push release succeeded, so the outage lifted between 22:11:09Z and 23:47:45Z with no announcement.
- **The diff was in scope.** `apps/web-platform/test/cla-evidence/concurrency-group.test.ts`, `apps/web-platform/test/repo-wide-suites.ts`,
  and two `plugins/soleur/skills/` files match `RELEASE_PATH_FILTER` (the filter excludes only `plugins/soleur/docs/` and `plugins/soleur/test/`).
- **Lesson and check.** Right before arming a merge, re-read four facts: the pin issue's state, the newest push release run's conclusion,
  the live `build_sha`, and whether the diff matches `RELEASE_PATH_FILTER`. An issue state alone proves neither direction: it was
  closed while releases still failed. An outage is not a hold; a hold is an enforced mechanism, so name the mechanism or assume the merge deploys.
- Re-read every run and health value with a timestamp at write time. Name no security advisory.

### Phase 6: Verification and exit

Run the suites in the Acceptance Criteria, then review, QA and ship. At ship: archive this branch's own plan and spec dir
(`archive-kb.sh`; the plan filename contains the slug) BEFORE marking the PR ready, so the PR's own first enforced run is green; create
the label; confirm the diff matches no `RELEASE_PATH_FILTER` path; land through the merge queue.

## Infrastructure (IaC)

Skipped: no server, secret, vendor, ruleset or runtime process is introduced. The `kb-archive-exempt` label is repository
metadata created by the shipping agent (`gh label create`), no Terraform root owns labels.

## Observability

```yaml
liveness_signal:
  what: "PASS  kb-archive row in the guards-ruleset aggregate log of every merge_group run"
  cadence: "per PR push and per merge_group build"
  alert_target: "the required check itself (red blocks the merge)"
  configured_in: ".github/workflows/ci.yml job guards-ruleset"
error_reporting:
  destination: "GitHub Actions annotations on the required check"
  fail_loud: "::error::kb-archive: <fixed message> and a non-zero step"
failure_modes:
  - mode: "live KB rows on a non-draft PR or in the queue"
    detection: "member row FAIL kb-archive, rows listed"
    alert_route: "PR author via the red required check"
  - mode: "git or GitHub API input unreadable"
    detection: "distinct fixed ::error:: text, exit 1"
    alert_route: "PR author via the red required check"
  - mode: "member unwired or neutralised"
    detection: "suite section F and lint-umbrella-aggregate.sh in the required test context"
    alert_route: "PR author via the red required check"
logs:
  where: "GitHub Actions job log of guards-ruleset"
  retention: "GitHub default log retention"
discoverability_test:
  command: grep -c "member kb-archive 'pull_request,merge_group'" .github/workflows/ci.yml
  expected_output: "1"
```

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-032 by addendum only (Phase 4). No new ordinal.

### C4 views

No C4 impact. Checked `model.c4`, `views.c4` and `spec.c4` for the ruleset, merge queue and guards vocabulary: no element models
required contexts or umbrella members. External actors (PR author, operator), external systems (GitHub) and access relations are
unchanged and already modeled. No workflow file is added, so derived counts do not move; `plugins/soleur/test/c4-count-parity.test.sh` is the check.

### Sequencing

The addendum is true at merge.

## Guard Contract

### Guard 1 — kb-archive census

**Property.** No `merge_group` build and no non-draft `pull_request` run of `guards-ruleset` is green while its head lands, relative to its merge base, an added, modified or type-changed path under the three KB roots outside the exempt set, unless its PR carries the live label `kb-archive-exempt`.

**Assembly.** One chokepoint: the NUL-delimited output of a single `git diff` between the resolved base and head, filtered by one `case`. Two inputs reach it (the `pull_request` and `merge_group` resolvers) and three exits leave it clean (zero rows, draft, label). `--no-renames` makes every rename an A row, so destination paths cannot be reached any other way.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete one root from the pathspec | RED (row for that root) |
| 2 | Widen the exemption to `*/archive/*` | RED (nested archive row) |
| 3 | Drop `--no-renames` while keeping `AMT` (rename detection on) | RED (R archive to live row) |
| 4 | Drop `M` or `T` from the filter | RED (sibling-edit row, type-change row) |
| 5 | Stop at the first path read | RED (`plans/archive/a` then `plans/z.md`) |
| 6 | Use the main tip (`pull_request`) or `MG_BASE_SHA` directly (`merge_group`) instead of the merge base | RED (must-pass row where main modified and archived a live file) |
| 7 | Drop `-z`; or keep `-z` and read by line | RED (newline archive must-pass row; ordinary live row, which yields no record) |
| 8 | Ignore the diff rc, the `mktemp` rc or the read-redirect failure | RED (group C rows) |
| 9 | Accept any non-empty `PR_DRAFT`, or honour draft on `merge_group` | RED (B rows) |
| 10 | Own dispatch: unconditional `exit 0` after event check, or `merge_group` treated as a no-op event | RED (every expected-fail A row) |
| 11 | Label compare by substring or case-fold; skip the `.number` binding; treat API failure as label present | RED (D rows) |
| 12 | Reorder: read the label before the census | RED (zero-call row on a clean head) |
| 13 | Short `origin/main` ref; drop `--ignore-submodules=none`; drop the `BASE == HEAD` arm | RED (A2 and B rows) |

**Harness rows.** RED: make `bad()` record a pass (instrument self-test fails); make the hook arm of the parity helper return a constant (fails on the first opposite-verdict row); empty the row table (floor fires). Must-PASS and non-canonical: archive-only, D-only, `.gitkeep`, learnings plus engineering, a branch behind main, an R live to archive.

**Anchor.** Not a stored-value guard. The parity rows read the live hook, so one edit to either predicate alone reds.

### Guard 2 — wiring

**Property.** On every `pull_request` and `merge_group` run, the `kb-archive` step runs the script and its failure fails the `guards-ruleset` job.

**Assembly.** The parsed `guards-ruleset` job: its step list, the step's `if`/`run`/`env`/keys, the aggregate's member row, the job's `permissions` and the absence of a job `if:`. `lint-umbrella-aggregate.sh` owns the generic rules; section F owns the member-specific ones.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop `\|\| failed=1` from the member row | RED |
| 2 | Add `continue-on-error: true` to the step | RED |
| 3 | Delete the member row (own dispatch: a step no verdict reads) | RED |
| 4 | Narrow scope or `if:` to `pull_request` | RED |
| 5 | Add a second step running the script with `GH_TOKEN` after the compliant first | RED |
| 6 | Move the step before `cve-safe-status` (reorder) | RED |
| 7 | Map `MG_BASE_SHA` or `PR_HEAD_SHA` from a different expression | RED |

**Harness rows.** RED: the checker returns success without parsing (the unmutated-copy-first rule plus row 1 catches it). Must-PASS: a copy with an unrelated extra member step.

## Residuals (stated in the ADR addendum and, in short form, the hook header)

1. A ruleset bypass actor using raw `--admin` or the UI.
2. A PR that edits the check itself, an earlier member step's program, or `umbrella-member.sh` (for example through `GITHUB_ENV` and `BASH_ENV`): CODEOWNERS routing only. `admin-merge-ready.sh` refuses edits under `.github/workflows/` and `.github/actions/`, not `scripts/`.
3. A label added after the `merge_group` build ran (dequeue and requeue), and a label removed after an exempt build. The label is not bound to a sha: live rows pushed after labelling stay exempt.
4. If `max_entries_to_build` is raised, whether a later entry's base excludes an exempt earlier entry is unverified.
5. A draft run's green persists for the seconds between "ready" and the `ready_for_review` run, and a re-run of a draft run replays `draft: true`; the `merge_group` build enforces in both cases, an admin merge in that window does not.
6. A pull request whose base is not `main` is compared with `origin/main`, so it inherits its parent branch's live rows (fail closed, as in the hook).
7. `kb-archive-exempt` can be applied by any identity with triage access; the exempt pass prints a warning and the rows.
8. A `workflow_dispatch` run on the PR head posts a newer `guards-ruleset` with `kb-archive` SKIP, and `admin-merge-ready.sh` takes the newest check-run id. The queue still enforces.
9. The hook lacks `--ignore-submodules=none` and uses the short `origin/main` ref; its code is unchanged by ruling, and the CI step covers both.

## Open Code-Review Overlap

- #7942 (names `scripts/test-all.sh`): Acknowledge. It concerns `*.mutation.sh` batteries in `plugins/soleur/test/`, outside this diff's allowed paths.
- #8881 (names `suite-shard-legs.tsv`): Acknowledge. A shard-rebalance review record; this PR only adds one incremental row.
- #3321 (names CODEOWNERS): Acknowledge. Learnings coverage is a separate ownership decision.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Implement #13123 per the BINDING CTO ruling" [brief] | Phases 1 to 4 | mapped |
| 2 | "Move KB-archive enforcement to a required CI check on the PR." [issue #13123] | Phases 2 and 3 | mapped |
| 3 | "verify its concrete claims against the files and flag only factual contradictions" [brief] | Research Reconciliation | mapped |
| 4 | "Also in this PR capture one learning (write it in the work phase, plan it now)" [brief] | Phase 5 | mapped |
| 5 | "no production writes; the diff must stay outside apps/web-platform/ and plugins/soleur/" [brief] | AC 11 and 12 | mapped |
| 6 | "do not touch the approval-queue flag; no edits under docs/ or legal docs; do not move the main ref" [brief] | AC 11 | mapped |
| 7 | "Extend the client hook with a deny-list" [issue #13123] | none | descoped — justification: rejected by the binding ruling |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Gate script, suite, `ci.yml` step and row | asks 1 and 2; "a `kb-archive` member step of the existing required `guards-ruleset` umbrella in .github/workflows/ci.yml" | asked |
| Registration files, CODEOWNERS, required-checks comment, hook comments, ADR-032 addendum, probe deletion | ask 1 (ruling constraint 1 lists each) | asked |
| `ci.yml` comment corrections | ask 3 | inferred — justification: the job header states no member is event-gated, which the ruled member makes false |
| `--ignore-submodules=none`, full base ref, self-compare arm, output rules | ask 3 | inferred — justification: CTO rulings A to F, 2026-11-29; a required suite reds without the first |
| Learning file | ask 4 | asked |

### Split Assessment

- Subsystems touched: 4 — `scripts`, `.github`, `.claude`, `knowledge-base`
- Planned files: 12 | Estimated changed lines: about 1000 (about 100 gate, about 600 suite, the rest registration, ADR and learning)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the ruling fixes one gate, its suite and its wiring as one change; a split would merge a step with no suite or a suite with no step, and the learning is one file the brief requires in this PR.

## Domain Review

**Domains relevant:** Engineering (covered by the recorded CTO ruling)

### Engineering

**Status:** reviewed
**Assessment:** CTO ruling 2026-11-29, option 2b, binding. No other domain has implications: CI and repository text only. Product/UX: no UI-surface file. GDPR gate: no regulated-data surface.

## Acceptance Criteria

### Pre-merge

- [ ] AC1: `bash scripts/ci-kb-archive-gate.test.sh` exits 0, all groups A to H ran, with a literal floor within 5 of the real count, and it was RED before Phase 2.
- [ ] AC2: every Guard Contract matrix row is named in the suite output and was observed RED on its mutant, with a green unmutated control first.
- [ ] AC3: every group A row reports the hook verdict and the CI verdict as equal.
- [ ] AC4: `bash scripts/lint-umbrella-aggregate.sh`, and `plugins/soleur/test/` suites `required-checks-merge-group-coverage`, `required-checks-canonical-parity`, `bot-synthetic-unreachability`, `c4-count-parity`, `fixture-relative-assert`, `fixture-dir-operand-assert`, `changed-path-readers`, plus `.claude/hooks/ship-kb-archive-gate.test.sh`, `scripts/ci-push-dedupe.test.sh`, `scripts/guard-vacuity-floor.test.sh`, `scripts/ci-parked-hold.test.sh`, `scripts/test-affected-kb-consumers.test.sh` exit 0, with no baseline edit under `plugins/`.
- [ ] AC5: `bash scripts/lint-orphan-test-suites.sh` exits 0 the label `scripts/ci-kb-archive-gate` is in both TSVs, and the dry run `python3 scripts/regenerate-shard-manifest.py --incremental` reports 0 new.
- [ ] AC6: `git diff -U0 $(git merge-base origin/main HEAD) -- .claude/hooks/ship-kb-archive-gate.sh` has only lines beginning `+#` or `-#` (plus diff headers), and after joining comment lines (`sed 's/^# *//' | tr '\n' ' '`) `grep -cE 'Phase 5\.8 is the (backstop|net)|Phase 5\.8 catches the landed result'` prints 0.
- [ ] AC7: `grep -vE '^#|^$' scripts/required-checks.txt` is byte-identical to the merge base's.
- [ ] AC8: `python3 scripts/lint-shell-trace-credential-refusal.py scripts/ci-kb-archive-gate.sh scripts/ci-kb-archive-gate.test.sh` and `shellcheck` on both are clean.
- [ ] AC9: `test ! -e scripts/followthroughs/kb-archive-gate-indirection-13112.sh` succeeds.
- [ ] AC10: the learning exists, carries all four re-read facts, dates each reading. Added lines, commit messages and the PR body carry no advisory identifier (`grep -ciE 'GHSA-[0-9a-z]{4}-|CVE-[0-9]{4}-'` prints 0 on the branch's added lines) and no description of one.
- [ ] AC11: `git diff --name-only $(git merge-base origin/main HEAD)...HEAD` matches none of `apps/web-platform/`, `plugins/soleur/`, `docs/`, `infra/`, or the canonical JSON files.
- [ ] AC12: right before arming the merge, the four re-read facts from the learning are read and recorded, and the diff matches no `RELEASE_PATH_FILTER` path.
- [ ] AC13: own plan and spec dir archived before the PR is marked ready; on the non-draft PR the `guards-ruleset` log prints `PASS  kb-archive`.
- [ ] AC14: PR body has `Closes #13123` and `## Changelog`; the `kb-archive-exempt` label exists.

### Post-merge (agent-run, read-only except issue hygiene)

- [ ] AC15: the first later `merge_group` run prints `PASS  kb-archive` in the aggregate.
- [ ] AC16: `follow-through` label removed from #13123; a comment left on #12686 (stays open); #9142 untouched.

## Test Scenarios

Unit: groups B to E and H. Integration (real git, real hook): groups A, A2, G. Structural: F. No e2e.

- Given a live spec row on a non-draft PR head, when the gate runs, then exit 1 with sanitized rows and the fix text.
- Given the same head on a draft, when it runs, then exit 0 with a notice carrying the count.
- Given the same head in the queue with `kb-archive-exempt` live, when it runs, then exit 0 with a warning and rows.
- Given a clean head, when it runs, then exit 0 with zero `gh` calls.
- Given `bash -c 'gh pr merge 7 --squash'` on a live-row head, when the hook runs it emits no deny, and the CI gate exits 1.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty or omits the threshold fails deepen-plan Phase 4.6.
- The label hatch only takes effect on a re-run, because `ci.yml` has no `labeled` trigger. Do not add one (it re-runs the whole suite on every label event).
- `merge_group` runs judge the candidate's own copy of the script; that is residual 2, not a bug to fix here.
- Use content anchors, never line numbers, for the three hook comment edits.
- Do not run `cleanup-merged`, `git fetch origin main:main` or `update-ref`; the suite must build its own remotes.
