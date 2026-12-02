---
title: "chore: keep local Doppler CLI config files out of git"
date: 2026-12-02
slug: chore-keep-doppler-cli-config-files-out-of-git
branch: feat-one-shot-doppler-json-guard
issue: none
closes: none
pr: 13336
type: chore
lane: single-domain
domain: engineering
brand_survival_threshold: none
---

# chore: keep local Doppler CLI config files out of git

## Overview

Generic repository hardening: keep local Doppler CLI config files (any path whose basename is
`doppler.json`) out of git. Three layers:

1. **`.gitignore`** — a `doppler.json` entry so a plain `git add` / `git add -A` never stages one, at
   any depth.
2. **`.gitleaks.toml`** — a path-only rule (`path = '''…'''`, no `regex`) that flags any committed
   path whose basename is `doppler.json` (case-insensitive), regardless of contents. Every scan
   surface reads this one config, so the rule reaches the local pre-commit hook, lefthook, the ship
   pre-push scan and all CI secret-scan modes with no wiring change.
3. **Tests** — fixtures synthesized at runtime proving the rule fires (directory mode and the
   merge-blocking git diff mode), does not over-match, cannot be silenced by an allowlist, and that
   the ignore entry matches (and only matches) the intended paths.

PR: #13336 (draft). No issue. Public text (PR title/body, commits, code comments) describes this only
as generic hardening: "keep local Doppler CLI config files out of git".

## Research Reconciliation — Spec vs. Codebase

| Brief claim | Reality | Plan response |
|---|---|---|
| "a synthesized test fixture … keep the fixture from being blocked by the new gitignore entry (force-add or name it so it is still tracked …)" | The repo's gitleaks harness (`plugins/soleur/test/gitleaks-rules.test.sh`) synthesizes every fixture at runtime; its `scan_rules_at <rel-path> <content>` helper writes exactly one file at a chosen relative path in a fresh temp scan root. A tracked file whose path ends in `doppler.json` would be flagged by the full-tree and full-history CI scans unless allowlisted. | Fixture is synthesized at runtime (CTO ruling F1). Nothing tracked ends in `doppler.json`, so no force-add and **no gitleaks allowlist** is needed — the brief's "allowlist only if needed" condition resolves to "not needed", and the rule comment says so. |
| "path-only rule … flags any committed path ending in doppler.json" | Measured on gitleaks 8.24.2 (CI pin, SHA-verified) and 8.30.1: a path-only rule fires with `Match = "file detected: <path>"`, but **never on a 0-byte file** (no content fragment). A rename-only commit has no added lines, so diff-mode scans do not see it; the full-tree scan does. | Accepted and documented in the rule comment (CTO rulings F4 + rename note). No test pins the gap. |
| "ending in doppler.json" | A bare suffix regex would also flag `x-doppler.json` / `.doppler.json`. | Basename-exact, case-insensitive: `(?i)(?:^\|/)doppler\.json$` (CTO rulings F2, G3). |

## Research Insights

### Premise Validation

No external premises cited (no `#N` issue; PR #13336 is this branch's draft, state OPEN).
`git ls-files` and `git log --all --name-only` both show **zero** paths matching `doppler\.json$`
(case-insensitive), so the new rule cannot redden the existing full-tree or full-history CI scans.
`git check-ignore -v --no-index some/dir/doppler.json` currently returns rc=1 (not ignored) — the
RED state the ignore arm starts from. The repo tracks a root `.doppler.yaml` (Doppler project setup
file), which must stay tracked and unflagged.

### Property List

- P1: A plain `git add` of any file whose basename is `doppler.json`, at any depth, stages nothing
  (the repo `.gitignore` ignores it).
- P2: If such a path is committed anyway (`git add -f`, or a tool that bypasses ignores), every
  gitleaks scan surface that sees its content reports a finding, independent of the content.
- P3: Neither layer touches unrelated names (`.doppler.yaml`, `doppler.yaml`, `.doppler.json`,
  `doppler.json.bak`, `notdoppler.json`).
- P4: The guarantee is pinned by tests that go RED on each plausible weakening (rule deleted,
  anchors dropped, content-gating added, allowlisted, ignore entry removed/narrowed/negated).

### Cut List

- Tracked fixture file (force-added or `.fixture`-named) → P4 → already covered by the runtime
  synthesis helper `scan_rules_at`; cut.
- Per-rule gitleaks allowlist for the fixture → no property needs it once the fixture is runtime-only;
  cut.
- New standalone test file → P4 → the existing `gitleaks-rules.test.sh` / `gitleaks-merge-commit.test.sh`
  suites already carry the harness, CI wiring, pinned binary and skip contract; cut (no new
  `suite-shard-legs.tsv` / `suite-durations.tsv` registration).
- New CI workflow / hook wiring → P2 → every scan surface already reads `.gitleaks.toml`; cut.
- `--pre-commit --staged` test row → P2 → the merge-blocking floor is the CI PR-diff scan, which the
  range row covers; the staged hook is documented in `secret-scan.yml` as fast feedback only; cut
  (CTO ruling G1).
- Exact path-literal pin in T12b → P4 → the behavioural rows catch every regex weakening; the
  literal only blocks equivalent rewrites; cut (CTO ruling G2).

### Scan surfaces reached by the rule (assembly, verified)

All read the repo `.gitleaks.toml`:

- `.github/workflows/secret-scan.yml` — "Scan (PR diff)" (`gitleaks git --log-opts="--no-merges ${BASE_SHA}..${HEAD_SHA}"`,
  merge-blocking), merge_group diff, push `--no-merges HEAD`, advisory/weekly `-m --all`, and
  `gitleaks dir .` full-tree on pull_request / merge_group / push / schedule.
- `lefthook.yml` `gitleaks-staged` — `gitleaks git --pre-commit --staged`.
- `.claude/hooks/git-commit-secret-scan.sh` — staged scan of the simulated index, plus a
  `gitleaks detect --no-git` re-scan of no-diff paths.
- `plugins/soleur/skills/ship/scripts/prepush-secret-scan.sh` — pre-push range scan.

### Interactions checked

- **Top-level `[allowlist]`** (`.gitleaks.toml`, block headed "Top-level allowlist — historical-triage
  paths") silences ALL rules on its paths; none of its patterns can match a path ending
  `doppler.json` (all are `.md`, `.test.(sh|ts)`, `.env.example`, or exact non-JSON files). Its global
  `regexes` entry matches a secret value, and a path-only finding has no secret. Measured: the rule
  appended to the full repo config still fires on 8.24.2.
- **Per-rule allowlists** on the other custom rules: of the directories they list, only
  `apps/web-platform/test/__synthesized__/.*` would already cover a `.json` file; the
  `test/fixtures` and plans/specs entries are `.md`-only. The T12 rows at those directories guard
  against a future widening that copies such an allowlist onto (or globally over) this rule.
- **`apps/web-platform/scripts/parse-gitleaks-allowlists.mjs`** (consumed by `allowlist-diff.sh` and
  `rename-guard.sh` in `secret-scan.yml`) matches `/paths\s*=\s*\[/` only. The new rule uses the
  singular `path = '''…'''` key and adds no allowlist, so `allowlist-diff` sees no widening. Do not
  write the literal text `paths = [` in the new rule's comment.
- **`.gitleaksignore`** has no Doppler-related fingerprint entries.
- **Smoke matrix** (`secret-scan.yml` `smoke-relevance`): `.gitleaks.toml` and `.gitignore` are
  subject paths, so the ten smoke cases run on this PR; none creates a `doppler.json`.
- **Nested `.gitignore` files** (7 under `apps/` and `infra/`) contain no `!` negations today; a nested
  `doppler.json` under them resolves to the root entry.
- **`git check-ignore -v` semantics** (Kieran, measured): with `-v`, a path matched by a `!` negation
  ALSO exits 0 and prints the negating pattern (e.g. `sub/.gitignore:1:!doppler.json<TAB>sub/doppler.json`).
  An rc-only oracle under `-v` reads a negation as "ignored". `.git/info/exclude` is per-clone and is
  NOT disabled by `-c core.excludesFile=/dev/null`, so must-NOT rows must tolerate a non-repo source.
- **`fixture-env-adoption.test.sh`** ratchets only MUTATING bare-git spawns in `plugins/soleur/test`;
  `git check-ignore` is on its READ allowlist. Precedent: `plugins/soleur/test/kb-caches-untracked.test.sh`
  (bare `git -C "$REPO_ROOT" check-ignore`, rc 0/1/>1 branching). The repo's git-env policy is abort,
  not scrub (`plugins/soleur/test/lib/git-fixture-env.sh`), so no `env -u` (CTO ruling G4).
- **`scripts/lib/test-affected-paths.sh`** maps `.gitleaks.toml` → `gitleaks-rules.test.sh` only;
  `.gitignore` must be added to `AFFECTED_PLUGINS_SOLEUR_TEST_GITLEAKS_RULES_TEST_SH_PATHS`.
- **`gitleaks-merge-commit.test.sh`** already sources `test-helpers.sh` (tripwire), builds temp repos
  with `gl_run git …`, reads shipped `--log-opts` out of `secret-scan.yml` with awk (arm T3), and
  uses report-based RuleID oracles (`report_rules`), never the exit code alone.

### Institutional learnings applied

- `knowledge-base/project/learnings/best-practices/2026-07-11-gitleaks-shared-non-test-helper-not-in-test-allowlist-and-scans-whole-diff-range.md`
  — CI scans the diff range, not just the tree; hence the git-mode row.
- `knowledge-base/project/learnings/best-practices/2026-04-19-design-screenshot-gitignore-unignore-direct-children-only.md`
  — test new ignore entries with `git check-ignore -v`, including a nested path.
- `knowledge-base/project/learnings/2026-07-27-a-check-that-cannot-report-is-indistinguishable-from-one-that-passed.md`
  and `knowledge-base/project/learnings/2026-07-19-a-self-graded-mutation-battery-went-vacuous-twice-in-one-pr-and-the-two-producer-count-that-fixed-it.md`
  — every must-not-fire row needs a must-fire positive control on the same harness.
- `knowledge-base/project/learnings/2026-08-09-my-tests-pinned-a-constant-by-indexing-it-and-my-mutants-read-as-survivors.md`
  — assert against literal expected values (rule id), not values read back from the config.
- `knowledge-base/project/learnings/best-practices/2026-07-17-derive-replicated-literal-and-nonvacuous-drift-guard.md`
  — config-text pins are block-scoped to the rule's own block (existing T8–T11b idiom).

### Conventions

- `cq-test-fixtures-synthesized-only`: fixture content is a neutral synthesized JSON object with no
  credential-shaped value and none of the generic-rule keywords (`key`, `token`, `secret`, `auth`,
  `api`, `password`).
- `cq-cite-content-anchor-not-line-number`: new comments cite content anchors, not line numbers.
- `.gitleaks.toml` is locked to v8.24.2 syntax; CI pins 8.24.2 by SHA. Local default binary is 8.30.1
  — run the suites against the CI-pinned 8.24.2 before pushing.
- Hard constraint for every phase: never open, read, cat, grep or print any existing `doppler.json`
  on disk; only `ls` / `git check-ignore` on such a path. Do **not** run `gitleaks dir .` against the
  local worktree (it reads every file, including untracked ones); scan only temp scan roots, or git
  objects via a range scan.

## Files to Edit

- `.gitignore` — append at the end:
  `# Local Doppler CLI config files (any directory) — keep out of git.` then `doppler.json`.
- `.gitleaks.toml` — append rule `doppler-cli-config-file` after the last `[[rules]]` block (exact text
  in Phase 2).
- `plugins/soleur/test/gitleaks-rules.test.sh` — header comment (name `.gitignore` as a read input and
  list T12b/T13 among the binary-free arms); arms T12 (dir-mode behaviour), T12b (reduced config-text
  pin), T13 (ignore entry via `git check-ignore`); add `T12` to the per-arm skip list in the
  `HAVE_GITLEAKS` else-branch.
- `plugins/soleur/test/gitleaks-merge-commit.test.sh` — new arm T9: a separate temp repo whose second
  commit adds a synthesized `cfg/doppler.json`; the PR-job `--log-opts` read from `secret-scan.yml`
  must report RuleID `doppler-cli-config-file`.
- `scripts/lib/test-affected-paths.sh` — add
  `".gitignore"  # real read: T13 git check-ignore against the root .gitignore` to
  `AFFECTED_PLUGINS_SOLEUR_TEST_GITLEAKS_RULES_TEST_SH_PATHS`.
- `knowledge-base/engineering/operations/secret-scanning.md` — under `## Rule pack`, one bullet:
  **Doppler CLI config file** — path-only rule `doppler-cli-config-file` flags any committed path
  whose basename is `doppler.json` (case-insensitive), regardless of contents; no allowlist. If it
  fires: `git rm --cached <path>` (the file is git-ignored). 0-byte files are not flagged; rename-only
  commits are caught by the full-tree scan.

## Files to Create

None.

## Open Code-Review Overlap

1 open scope-out mentions a planned file: #3321 (review: add CODEOWNERS coverage for
`knowledge-base/project/learnings/` subtree) — names `.gitleaks.toml` only as context.
**Acknowledge:** different concern (CODEOWNERS for learnings); no file in this plan changes it.

## Implementation Phases

### Phase 1 — RED tests first (`cq-write-failing-tests-before`)

1. **T12** in `gitleaks-rules.test.sh`, inside the `HAVE_GITLEAKS == 1` block after T11, using
   `scan_rules_at` (direct invocation, reads `SCAN_RULES`; never `$(scan_rules_at …)`):
   - Fixture content (synthesized, neutral, non-empty): `{"synthesized_fixture": true, "purpose": "path-only rule test"}`.
   - **Must fire, and ONLY this rule fires** (`[[ "$SCAN_RULES" == "doppler-cli-config-file" ]]`):
     `doppler.json`, `a/b/doppler.json`, `Doppler.json`,
     `apps/web-platform/test/__synthesized__/doppler.json`,
     `knowledge-base/project/specs/example/doppler.json`.
     The last two rows' FAIL message reads: "an allowlist now covers this path; scope the widening so
     it excludes doppler.json".
   - **Content independence (must fire):** `cfg/doppler.json` with different content `{}`.
   - **Must not fire** (`doppler-cli-config-file` absent from `SCAN_RULES`):
     `.doppler.yaml`, `doppler.yaml`, `.doppler.json`, `doppler.json.bak`, `notdoppler.json`.
2. **T12b** (config-text, binary-free; CTO ruling G2): block-scoped awk from
   `^id = "doppler-cli-config-file"` to the next `^\[\[rules\]\]` (or EOF). Assert: the id appears
   exactly once in the whole file; the block has exactly one line matching
   `^[[:space:]]*path[[:space:]]*=`; zero lines matching
   `^[[:space:]]*(regex|keywords|entropy|secretGroup)[[:space:]]*=`; zero lines matching
   `^[[:space:]]*\[\[rules\.allowlists\]\]`. (Indent-tolerant: the repo indents allowlist sub-tables.)
3. **T13** (binary-free; CTO ruling G4 + Kieran P1-1/P1-2): for each path run
   `out=$(git -C "$REPO_ROOT" -c core.excludesFile=/dev/null check-ignore -v --no-index -- "$p")`,
   capturing rc; rc>1 is always FAIL ("the oracle could not answer").
   - **Must ignore** — PASS only when rc=0 AND `out` matches `^\.gitignore:[0-9]+:[^!][^<TAB>]*<TAB><p>$` (`<TAB>` = a literal tab)
     (root `.gitignore`, any line number, a NON-negated pattern; a `!` pattern also exits 0 under
     `-v`): `doppler.json`, `a/b/doppler.json`, `apps/web-platform/doppler.json`,
     `infra/github/doppler.json` (the last two sit under nested `.gitignore` files).
   - **Must NOT be ignored by the repo** — FAIL only when rc=0 AND the source matches
     `^(.*/)?\.gitignore:` (a tracked repo ignore file); rc=1, or rc=0 from a per-clone source
     (`.git/info/exclude`), is PASS: `.doppler.yaml`, `doppler.yaml`, `.doppler.json`,
     `doppler.json.bak`.
4. **T9** in `gitleaks-merge-commit.test.sh` (CTO ruling G1; Kieran P2-8): extract the PR-job
   log-opts from `secret-scan.yml` the way T3 does (awk from `name: Scan (PR diff)` to the first
   `log-opts=` line); FAIL if extraction is empty. Build a separate temp repo (`$TMP/doppler-repo`)
   with the suite's `gl_run git init/config/add/commit` pattern: commit 1 a neutral `conf.txt`,
   commit 2 adds `cfg/doppler.json` (neutral synthesized content). Substitute `${BASE_SHA}`/`${HEAD_SHA}`
   with the two commit SHAs, scan with `--report-format json`, and assert `report_rules` contains
   `doppler-cli-config-file` (RuleID oracle, never rc alone). `_skip_arm` when gitleaks is unrunnable.
5. Run both suites: T12 must-fire rows, T12b, T13 must-ignore rows and T9 RED; must-not rows green.

### Phase 2 — GREEN

1. Append to `.gitleaks.toml` (after the last `[[rules]]` block):

   ```toml
   # ---------------------------------------------------------------------------
   # 15. Local Doppler CLI config file (path-only). Keeps local Doppler CLI config
   #     files out of git: flags any committed path whose basename is doppler.json,
   #     any directory, any case, regardless of contents. Deliberately wider than
   #     the .gitignore entry (which is case-sensitive on Linux); this is the backstop.
   #     No regex/keywords (never content-gated) and no allowlist: the tests
   #     synthesize their fixture at runtime. Limits: a 0-byte file is not flagged,
   #     and a rename-only commit is caught by the full-tree scan, not diff scans.
   # ---------------------------------------------------------------------------
   [[rules]]
   id = "doppler-cli-config-file"
   description = "Local Doppler CLI config file (doppler.json): unstage with git rm --cached <path>; it is git-ignored"
   path = '''(?i)(?:^|/)doppler\.json$'''
   tags = ["doppler", "config-file"]
   ```

2. Append the `.gitignore` block (Files to Edit).
3. Add the `.gitignore` edge to `test-affected-paths.sh`; add the runbook bullet; update the
   `gitleaks-rules.test.sh` header.
4. Re-run both suites with the default binary AND with the CI-pinned 8.24.2 (download + SHA-verify
   into a scratch dir, prepend to `PATH`): all arms green, `0 arm(s) skipped` under `CI=true`.

### Phase 3 — Mutation run (CTO ruling G5: execute every row, do not just declare it)

Apply each Guard Contract row as a temporary edit, run the owning suite, confirm the named
assertion goes RED (or the PASS row passes), revert, and confirm `git diff --exit-code` on the
mutated file before the next row. Use a restore trap so a mutation cannot leak into a commit.
Re-confirm Guard 1 row 7 (keywords) on 8.24.2. Record a one-line result per row in the PR body
(generic wording).

### Phase 4 — Regression sweep

- `bash plugins/soleur/test/gitleaks-rules.test.sh` and
  `bash plugins/soleur/test/gitleaks-merge-commit.test.sh` on 8.24.2.
- `bash scripts/lint-orphan-test-suites.sh` (the affected-path edit keeps the census classified).
- `BASE_SHA=$(git merge-base origin/main HEAD) HEAD_SHA=$(git rev-parse HEAD) bash apps/web-platform/scripts/allowlist-diff.sh`
  → exit 0 (no allowlist widening).
- `gitleaks git --config .gitleaks.toml --log-opts="--no-merges origin/main..HEAD"` (git objects of the
  branch's own commits, not the untracked tree) → no findings.

## Guard Contract

### Guard 1 — gitleaks path-only rule `doppler-cli-config-file`

**Property.** Every path whose basename is `doppler.json` (any case, any depth) that a gitleaks scan
reads produces a `doppler-cli-config-file` finding, independent of the file's content and of any
allowlist.

**Assembly.** One chokepoint: the rule block in `.gitleaks.toml`, read by every scan surface listed in
Research Insights (CI `secret-scan.yml` PR-diff / history / `dir .`; lefthook `gitleaks-staged`;
`.claude/hooks/git-commit-secret-scan.sh`; ship `prepush-secret-scan.sh`). Suppressors that can
reach it: the top-level `[allowlist]` (paths + global regexes), any `[[rules.allowlists]]` under the
rule, `.gitleaksignore` fingerprints, and a `regex`/`keywords`/`entropy`/`secretGroup` key that would
make it content-gated. Scan modes with distinct fragment construction: `dir` (whole file) and `git`
(added lines of a diff).

**Mutation matrix.**

| # | Mutation (to `.gitleaks.toml` unless stated) | Must go RED |
|---|---|---|
| 1 | Delete the rule block | T12 must-fire rows, T12b, T9 |
| 2 | Drop `(?i)` | T12 `Doppler.json` row |
| 3 | Drop the `(?:^\|/)` prefix anchor | T12 `.doppler.json` / `notdoppler.json` must-not rows |
| 4 | Drop the `$` anchor | T12 `doppler.json.bak` must-not row |
| 5 | Narrow to root only (`^doppler\.json$`) — compliant first member, broken second | T12 `a/b/doppler.json` row |
| 6 | Add `regex = '''dp\.(?:pt\|st)\.[A-Za-z0-9]+'''` (content-gating) | T12 must-fire rows (neutral content); T12b |
| 7 | Add `keywords = ["doppler"]` (measured on 8.24.2: suppresses the neutral fixture) | T12 must-fire rows; T12b |
| 8 | Add an indented `[[rules.allowlists]]` with `__synthesized__/.*` under the rule | T12 `__synthesized__` row; T12b |
| 9 | Widen the top-level `[allowlist]` with `'''knowledge-base/.*'''` | T12 `knowledge-base/project/specs/example/doppler.json` row |
| 10 | Own dispatch: gitleaks unrunnable (`PATH` without it) under `CI=true` | Suite exits 1 via the existing fail-on-skip epilogue |

**Harness rows.**

| # | Mutation to the SUITE | Must go RED / PASS |
|---|---|---|
| H1 | `scan_rules_at` writes to a fixed `fixture.txt` instead of `$rel` | RED: every T12 must-fire row |
| H3 | Must-PASS non-canonical input: `cfg/doppler.json` with different content `{}` | PASS (fires) — content independence, not fixture coincidence |

**Anchor.** The stored value is the rule text; one diff can edit both the rule and the tests.
Outside-the-commit anchor: `/.gitleaks.toml` is a CODEOWNERS entry (second-reviewer approval), and
the T12/T9 rows exercise the real binary on real paths rather than reading stored text, so a
weakening must also defeat must-fire rows at already-allowlist-adjacent paths.

### Guard 2 — `.gitignore` entry `doppler.json`

**Property.** `git check-ignore` reports every path whose basename is `doppler.json` at any depth as
ignored by a non-negated pattern in the root `.gitignore`, and no tracked repo ignore file ignores an
unrelated Doppler file name.

**Assembly.** The root `.gitignore` plus the 7 nested `.gitignore` files (any could add a `!`
negation that outranks the root line); `.git/info/exclude` and `core.excludesFile` are per-clone —
the latter neutralised by `-c core.excludesFile=/dev/null`, the former tolerated in must-NOT rows and
excluded from must-ignore rows by the root-source assertion.

**Mutation matrix.**

| # | Mutation | Must go RED |
|---|---|---|
| 1 | Delete the `doppler.json` line | T13 must-ignore rows |
| 2 | Change to `/doppler.json` (root only) — compliant first member, broken second | T13 `a/b/doppler.json` and nested-dir rows |
| 3 | Append `!doppler.json` to the root `.gitignore` | T13 must-ignore source assertion (`[^!]` pattern field) — rc stays 0 under `-v` |
| 4 | Add `!doppler.json` to `apps/web-platform/.gitignore` | T13 `apps/web-platform/doppler.json` row (source is not the root file) |
| 5 | Replace with `*.json` | T13 `.doppler.json` must-NOT row |
| 6 | Widen to `doppler.json*` or `*doppler*` | T13 `doppler.json.bak` / `.doppler.yaml` must-NOT rows |
| 7 | Own dispatch: `check-ignore` errors (rc>1, e.g. `REPO_ROOT` pointed at a non-repo dir) | T13 records FAIL, never PASS |

**Harness rows.**

| # | Mutation to the SUITE | Must go RED / PASS |
|---|---|---|
| H1 | Branch on rc only (drop the source assertion) | RED is lost for row 3 — the source assertion is load-bearing; verified by applying row 3 with H1 and seeing the suite stay green, then restoring |
| H2 | Must-PASS non-canonical input: `infra/github/doppler.json` (under a nested `.gitignore`) | PASS — resolves to the root entry |

**Anchor.** CODEOWNERS catch-all review; the T13 rows query git itself rather than reading
`.gitignore` text, so the result is independent of the stored line.

## Observability

```yaml
liveness_signal:
  what: "the gitleaks-rules and gitleaks-merge-commit suites (CI test shard, gitleaks 8.24.2) and the secret-scan workflow's PR-diff and full-tree scans"
  cadence: "every pull_request, merge_group and push to main; weekly scheduled full-history scan"
  alert_target: "red required check on the PR / main (secret-scan and CI test jobs)"
  configured_in: ".github/workflows/secret-scan.yml, .github/workflows/ci.yml"
error_reporting:
  destination: "GitHub Actions check status and job log (finding lists RuleID doppler-cli-config-file and the file path)"
  fail_loud: "yes — gitleaks --exit-code 1 fails the job; the suites exit 1 on any failed or (under CI=true) skipped arm"
failure_modes:
  - mode: "rule silently weakened or allowlisted"
    detection: "T12 / T12b / T9 go red in the CI test shard"
    alert_route: "red PR check"
  - mode: "ignore entry removed, narrowed or negated"
    detection: "T13 goes red in the CI test shard"
    alert_route: "red PR check"
  - mode: "gitleaks binary unrunnable on the CI runner"
    detection: "fail-on-skip epilogue exits 1 under CI=true"
    alert_route: "red PR check"
logs:
  where: "GitHub Actions run logs for secret-scan and CI test jobs"
  retention: "GitHub Actions default log retention for the repository"
discoverability_test:
  command: "git check-ignore -v --no-index probe/doppler.json"
  expected_output: ".gitignore:"
```

## User-Brand Impact

- **If this lands broken, the user experiences:** a developer's commit or PR blocked by a
  false-positive `doppler-cli-config-file` finding on an unrelated file name (over-match), or — if
  under-matching — no change from today's posture (nothing stops a local Doppler CLI config file
  being staged).
- **If this leaks, the user's data / workflow / money is exposed via:** the change adds no data path
  or credential handling; it only adds an ignore entry and a detection rule. The exposure it guards
  against (a local CLI config file reaching a public repo) is unchanged if the guard fails.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** detection/ignore-only change on non-sensitive paths (no
  path matches the preflight `SENSITIVE_PATH_RE`); a broken guard degrades to the current posture
  rather than creating a new exposure, so `single-user incident` does not apply.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "a .gitignore entry for doppler.json (any directory)" | Files to Edit `.gitignore`; Phase 2.2; Guard 2 | mapped |
| 2 | "a path-only rule in .gitleaks.toml that flags any committed path ending in doppler.json regardless of contents" | Phase 2.1; Guard 1 | mapped |
| 3 | "a synthesized test fixture plus a test proving the gitleaks rule fires on such a path and the gitignore entry matches it" | Phase 1 (T12, T12b, T13, T9) | mapped |
| 4 | "the fixture content must be synthesized and contain no real or real-shaped secret" | Phase 1.1 fixture content; Conventions | mapped |
| 5 | "keep the fixture from being blocked by the new gitignore entry (force-add or name it so it is still tracked, and allowlist it in gitleaks only if needed, explained in a comment)" | Research Reconciliation row 1; rule comment states no allowlist is needed and why | mapped |
| 6 | "NEVER open, read, cat, grep or print any existing doppler.json on disk" | Conventions hard constraint; Sharp Edges | mapped |
| 7 | "Public-text rule … describe this ONLY as generic hardening" | Overview; rule comment and description wording; AC9 | mapped |
| 8 | "No production apply, no workflow dispatch, no credential change." | No workflow/infra/Doppler files in scope; AC10 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `.gitignore` entry | "a .gitignore entry for doppler.json (any directory)" | asked |
| Path-only gitleaks rule | "a path-only rule in .gitleaks.toml" | asked |
| T12 / T12b / T13 arms | "a test proving the gitleaks rule fires on such a path and the gitignore entry matches it" | asked |
| T9 git-mode arm in `gitleaks-merge-commit.test.sh` | — | inferred — justification: the PR-diff scan is the merge-blocking mode; CTO rulings F3/G1 |
| `test-affected-paths.sh` `.gitignore` edge | — | inferred — justification: the suite now reads `.gitignore`; without the edge the affected-test gate skips it on a `.gitignore`-only diff |
| Runbook bullet in `secret-scanning.md` | — | inferred — justification: the runbook's `## Rule pack` enumerates rule categories and is where a blocked contributor looks; one line keeps it truthful |

### Split Assessment

- Subsystems touched: 3 — repo config (`.gitignore`, `.gitleaks.toml`), `plugins/soleur/test`, `scripts/lib` + one runbook line
- Planned files: 6 | Estimated changed lines: ~220
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- AC1: `git -c core.excludesFile=/dev/null check-ignore -v --no-index -- a/b/doppler.json` exits 0 and
  prints a line matching `^\.gitignore:[0-9]+:doppler\.json<TAB>a/b/doppler\.json$`.
- AC2: the same command on `.doppler.yaml` and `doppler.json.bak` does not report a tracked
  `.gitignore` as the source (rc=1 on a clone with an empty `.git/info/exclude`).
- AC3: `.gitleaks.toml` contains exactly one `id = "doppler-cli-config-file"` block; that block has a
  `path` key whose value is `(?i)(?:^|/)doppler\.json$` and no `regex`, `keywords`, `entropy`,
  `secretGroup` or `[[rules.allowlists]]`.
- AC4: `CI=true bash plugins/soleur/test/gitleaks-rules.test.sh` exits 0 with T12, T12b, T13 passing
  and `0 arm(s) skipped`, with the CI-pinned gitleaks 8.24.2 first on `PATH`.
- AC5: `CI=true bash plugins/soleur/test/gitleaks-merge-commit.test.sh` exits 0 with T9 passing on 8.24.2.
- AC6: every Guard Contract RED row went RED and every PASS row (Guard 1 H3, Guard 2 H2) passed when
  applied once (Phase 3); results recorded in the PR body.
- AC7: `git ls-files | grep -ciE 'doppler\.json$'` prints `0` (no tracked fixture; no force-add).
- AC8: no `[[rules.allowlists]]` was added anywhere and `allowlist-diff.sh` exits 0 for the branch range.
- AC9: PR title, PR body, commit messages and code comments describe the change only as keeping local
  Doppler CLI config files out of git (generic hardening).
- AC10: the diff touches only the files in `## Files to Edit` plus this plan and the files under
  `knowledge-base/project/specs/feat-one-shot-doppler-json-guard/`; no workflow, infra or Doppler
  config files.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO agent ruled the technical forks (fixture form, regex/ignore scope, test placement
and modes, empty-file gap) and the plan-review conflicts (git-mode row kept as range-only, reduced
T12b, `(?i)` kept and documented, root-source non-negated assertion, every mutation row executed).
All recorded in `knowledge-base/project/specs/feat-one-shot-doppler-json-guard/decision-challenges.md`.

No Product/UX surface (no UI files), no regulated-data surface (GDPR gate skipped: no schema, auth,
API or data-movement change), no new infrastructure (IaC gate skipped), no architectural decision
(ADR/C4 gate skipped: a new rule inside the existing secret-scan floor is not a new substrate or
trust boundary), no persistent store or connection (encryption gate skipped), no new autonomous task
surface (task-design gate skipped).

## Test Scenarios

| # | Scenario | Expected |
|---|---|---|
| S1 | dir scan, `doppler.json` at root, neutral synthesized content | only `doppler-cli-config-file` fires |
| S2 | dir scan, `a/b/doppler.json` | fires |
| S3 | dir scan, `Doppler.json` | fires |
| S4 | dir scan under `__synthesized__` and kb specs dirs | fires |
| S5 | dir scan, `.doppler.yaml`, `doppler.yaml`, `.doppler.json`, `doppler.json.bak`, `notdoppler.json` | does not fire |
| S6 | dir scan, `cfg/doppler.json` with content `{}` | fires |
| S7 | git range scan with the PR-job log-opts; commit adds `cfg/doppler.json` | report holds RuleID `doppler-cli-config-file` |
| S8 | `check-ignore -v` on root, nested, under nested-`.gitignore` dirs | ignored by a non-negated root `.gitignore` pattern |
| S9 | `check-ignore -v` on `.doppler.yaml`, `doppler.yaml`, `.doppler.json`, `doppler.json.bak` | no tracked `.gitignore` is the source |
| S10 | config-text check on the rule block | `path` present; no `regex`/`keywords`/`entropy`/`secretGroup`/allowlist |

## Sharp Edges

- Never open/read/print any existing `doppler.json` on disk; never run `gitleaks dir .` on the local
  worktree (it reads untracked files). Scan only the temp roots the suites create, or git objects via
  a range scan.
- `scan_rules_at` must be invoked directly (it returns via the `SCAN_RULES` global); command
  substitution runs it in a subshell and makes rows pass off sibling fixtures.
- An empty (0-byte) fixture never fires — keep fixture content non-empty.
- Fixture content must not contain generic-rule keywords (`key`, `token`, `secret`, `auth`, `api`)
  followed by `:`/`=`, or the T12 equality assertion will see a second rule.
- `git check-ignore -v` exits 0 for a `!`-negated match too; never treat rc=0 alone as "ignored".
- Do not write the literal text `paths = [` inside the new rule's comment — the allowlist parser keys
  on it.
- Local gitleaks is 8.30.1; CI is 8.24.2. Run both suites against 8.24.2 before pushing.
- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold will fail `deepen-plan` Phase 4.6.
