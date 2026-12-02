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

## Enhancement Summary

**Deepened on:** 2026-12-02
**Sections enhanced:** Research Insights, Implementation Phases (1, 3), Guard Contract, Acceptance Criteria, Sharp Edges
**Agents used:** soleur:engineering:review:security-sentinel, soleur:engineering:review:test-design-reviewer, a verify-the-negative grep pass (standard tier), plus the earlier plan-review panel (DHH, Kieran, code-simplicity, CTO devex) and CTO rulings G1–G5

### Key Improvements

1. Phase 3 mutations run in a sandbox copy (`scripts/soleur-sandbox.sh`), never in the live tree, with an instrument control first and rc=1-only counting.
2. T12 must-not rows can no longer pass on a scan that never ran (`SCAN_OK` report-validity guard + harness row H2 with a missing config).
3. T13 compares the `check-ignore -v` path field by string equality after a tab split (no unescaped `$p` inside a regex).
4. New must-not row `dopplerXjson` + Guard 1 row 11 (unescaped `.`) close the one regex weakening no row caught.
5. T9 asserts the extracted PR-job log-opts carry `${BASE_SHA}`/`${HEAD_SHA}` before substitution and none after, so a workflow rewrite cannot be misread as a rule failure.
6. T12b also pins that `.gitleaksignore` holds no `:doppler-cli-local-file:` line (measured on 8.24.2: a SHA-less fingerprint silences the rule in both modes).
7. Rule anchor widened to `(?:^|[/!])` (CTO R1) so archive members match once the scan opens archives; must-fire rows `a!doppler.json` and NUL-content `bin/doppler.json` measured firing on 8.24.2.
8. T13 sweeps every tracked nested `.gitignore` directory, not two fixed ones.
9. Diff-mode limits (rename/mode-only, binary-treated content, add-then-remove within a PR, 0-byte) are documented in the rule comment and runbook; a name-only range check in `secret-scan.yml` is deferred to a follow-up issue filed at ship (CTO R2; AC10 bars workflow edits here).

### New Considerations Discovered

- The ship pre-push scan reads the BASE commit's `.gitleaks.toml` (`git show "$BASE_SHA:.gitleaks.toml"`), so it carries the new rule only after merge — by design (a branch cannot weaken its own scan).
- Per-rule allowlist entries `__goldens__/.*` and `reports/mutation/.*` would also cover a `.json` path; the rule carries no allowlist, so they do not reach it.
- `.gitleaksignore`: a fingerprint without a commit SHA silences one path in every commit (measured on 8.24.2); T12b pins that the file holds no `:doppler-cli-local-file:` line.

## CTO Amendments (2026-12-02, binding; supersede conflicting text below)

1. Guard 1 H2 = the deepen-added `CONFIG=/nonexistent` row (RED via `SCAN_OK=0`); it stays in the matrix and Phase 3. Only the original H2 (no defined RED) was cut.
2. Phase 3: Guard 2 H1 (applied with Guard 2 row 3) is a must-exit-0 survivor demonstration, listed with Guard 1 H3 and Guard 2 H2; never scored as a missed catch.
3. The NUL-content `bin/doppler.json` row writes its file through a byte-writing helper variant (`printf 'synth\0fixture' > "$root/bin/doppler.json"`) that keeps the one-file self-check; `scan_rules_at` cannot carry a NUL.
4. `scripts/lib/test-affected-paths.sh`: add `.gitignore`, `.gitleaksignore` and every nested `.gitignore` (`git ls-files -- '*/.gitignore'`) as literal entries in `AFFECTED_PLUGINS_SOLEUR_TEST_GITLEAKS_RULES_TEST_SH_PATHS`.
5. T12b's `.gitleaksignore` FAIL message carries the remedy "remove the file from history; never fingerprint this rule".
6. (2026-12-02, review fix rounds 1-2) The rule id is renamed `doppler-cli-config-file` -> `doppler-cli-local-file` and widened to `doppler.env`: `path = '''(?i)(?:^|[/!])doppler\.(?:json|env)$'''`, tags `["config-file", "doppler"]`; the root `.gitignore` gains `doppler.env`. Tests redesigned: T12b is a python3 `tomllib` check (exact key set; every global allowlist `paths` entry compiled with `re.ASCII`, warnings as errors, POSIX classes refused) plus a `.gitleaksignore` parser mirroring gitleaks (CR strip, trim, `#` only at the trimmed start); new T12c plants both files in every tracked directory of a temp tree and has gitleaks judge them in one scan; T13 is a derived `git check-ignore` probe over every tracked directory, its must-not arm also fails on the source:line that decides the root probes, and a static scan fails any tracked `.gitignore` line negating a doppler entry; T9b (add then `git rm` within the PR range) joins T9. Verdict floors sit in one end-of-suite block (printf to stderr + exit 1) with a literal T12 minimum. Text below that quotes the old id or the json-only pattern is superseded by this item.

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
| "ending in doppler.json" | A bare suffix regex would also flag `x-doppler.json` / `.doppler.json`. | Basename-exact, case-insensitive: `(?i)(?:^\|[/!])doppler\.json$` (CTO rulings F2, G3, R1). |

## Research Insights

### Premise Validation

No external premises cited (no `#N` issue; PR #13336 is this branch's draft, state OPEN).
`git ls-files` and `git log --all --name-only` both show **zero** paths matching `doppler\.(?:json|env)$`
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
- **`.gitleaksignore`** has no Doppler-related fingerprint entries (one comment line mentions a
  synthetic token row; no fingerprint). A fingerprint without a commit SHA silences one path in every
  commit (measured on 8.24.2), so T12b pins that the file holds no `:doppler-cli-local-file:` line.
- **Ship pre-push scan** (`prepush-secret-scan.sh`) scans with the BASE commit's committed config
  (`git show "$BASE_SHA:.gitleaks.toml"`), so it gains the new rule only after merge — intentional:
  a branch cannot weaken the config its own pre-push scan uses.
- **Per-rule allowlists on other rules**: besides `__synthesized__/.*`, the `__goldens__/.*` and
  `reports/mutation/.*` entries would also cover a `.json` path. The new rule has no allowlist, so
  none applies to it; T12b pins that.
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
- `.gitleaks.toml` — append rule `doppler-cli-local-file` after the last `[[rules]]` block (exact text
  in Phase 2).
- `plugins/soleur/test/gitleaks-rules.test.sh` — header comment (name `.gitignore` as a read input and
  list T12b/T13 among the binary-free arms); arms T12 (dir-mode behaviour), T12b (reduced config-text
  pin), T13 (ignore entry via `git check-ignore`); add `T12` to the per-arm skip list in the
  `HAVE_GITLEAKS` else-branch.
- `plugins/soleur/test/gitleaks-merge-commit.test.sh` — new arm T9: a separate temp repo whose second
  commit adds a synthesized `cfg/doppler.json`; the PR-job `--log-opts` read from `secret-scan.yml`
  must report RuleID `doppler-cli-local-file`.
- `scripts/lib/test-affected-paths.sh` — add
  `".gitignore"  # real read: T13 git check-ignore against the root .gitignore` to
  `AFFECTED_PLUGINS_SOLEUR_TEST_GITLEAKS_RULES_TEST_SH_PATHS`.
- `knowledge-base/engineering/operations/secret-scanning.md` — under `## Rule pack`, one bullet:
  **Doppler CLI config file** — path-only rule `doppler-cli-local-file` flags any committed path
  whose basename is `doppler.json` (case-insensitive), regardless of contents; no allowlist. If it
  fires: `git rm --cached <path>` (the file is git-ignored). Known limits: 0-byte files are never
  flagged; diff-mode scans (PR diff, merge queue, push, history) miss a rename-only or mode-only
  change and content git treats as binary (`-diff`/`binary` attribute, NUL bytes) — the full-tree
  `gitleaks dir .` scan catches those; a file added and removed within one PR is not seen by any
  merge-blocking scan (follow-up issue); archive members are matched only once the scan opens
  archives; a committed symlink is flagged by diff scans only; a submodule entry carries no file.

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
   - **Must fire, and ONLY this rule fires** (`[[ "$SCAN_RULES" == "doppler-cli-local-file" ]]`):
     `doppler.json`, `a/b/doppler.json`, `Doppler.json`,
     `apps/web-platform/test/__synthesized__/doppler.json`,
     `knowledge-base/project/specs/example/doppler.json`.
     The last two rows' FAIL message reads: "an allowlist now covers this path; scope the widening so
     it excludes doppler.json".
   - **Content independence (must fire):** `cfg/doppler.json` with different content `{}`, and
     `bin/doppler.json` with synthesized content containing a NUL byte (`printf 'synth\0fixture'`;
     deepen, security P1-2 / CTO R2: pins the dir-mode backstop for content diff scans treat as binary).
   - **Archive-member anchor (must fire, CTO R1):** a synthesized file literally named
     `a!doppler.json` — exercises the `[/!]` branch on the pinned 8.24.2.
   - **Must not fire** (`doppler-cli-local-file` absent from `SCAN_RULES` AND `SCAN_OK=1`):
     `.doppler.yaml`, `doppler.yaml`, `.doppler.json`, `doppler.json.bak`, `notdoppler.json`,
     `dopplerXjson` (catches an unescaped `.` in the path regex).
   - **Scan-validity guard (deepen, test-design P1):** `scan_rules_at` also sets a global `SCAN_OK=1`
     only when `jq -e 'type=="array"' "$report"` succeeds (else `SCAN_OK=0`). Every must-not row
     requires `SCAN_OK=1`, so a missing/unparseable report (scan never ran) is FAIL, not a vacuous
     pass. Existing arms are unaffected (they do not read `SCAN_OK`).
2. **T12b** (config-text, binary-free; CTO ruling G2): block-scoped awk from
   `^id = "doppler-cli-local-file"` to the next `^\[\[rules\]\]` (or EOF). Assert: the id appears
   exactly once in the whole file; the block has exactly one line matching
   `^[[:space:]]*path[[:space:]]*=`; zero lines matching
   `^[[:space:]]*(regex|keywords|entropy|secretGroup)[[:space:]]*=`; zero lines matching
   `^[[:space:]]*\[\[rules\.allowlists\]\]`. (Indent-tolerant: the repo indents allowlist sub-tables.)
   Also assert the repo `.gitleaksignore` has zero lines containing `:doppler-cli-local-file:`
   (deepen, security P1-1: measured on 8.24.2, a SHA-less fingerprint such as
   `<path>:doppler-cli-local-file:0` silences the rule in git mode and `…:1` in dir mode, and the
   temp-root scans never read the repo ignore file).
3. **T13** (binary-free; CTO ruling G4 + Kieran P1-1/P1-2): for each path run
   `out=$(git -C "$REPO_ROOT" -c core.excludesFile=/dev/null check-ignore -v --no-index -- "$p")`,
   capturing rc; rc>1 is always FAIL ("the oracle could not answer").
   - Split the output on the tab, never interpolate `$p` into a regex (its `.` would match any
     character): `src="${out%%$'\t'*}"`, `got="${out#*$'\t'}"`; `src` is `<source>:<line>:<pattern>`.
   - **Nested-ignore sweep (deepen, security P2-4):** besides the fixed rows below, derive one
     must-ignore row per tracked nested ignore file: for each `f` from
     `git -C "$REPO_ROOT" ls-files -- '*/.gitignore'`, check `"$(dirname "$f")/doppler.json"`
     with the same assertion; FAIL if the derived list is empty (the sweep must not pass vacuously).
   - **Must ignore** — PASS only when rc=0 AND `[[ "$got" == "$p" ]]` AND
     `[[ "$src" =~ ^\.gitignore:[0-9]+:[^!] ]]` (root `.gitignore`, any line number, a NON-negated
     pattern; a `!` pattern also exits 0 under `-v`): `doppler.json`, `a/b/doppler.json`,
     `apps/web-platform/doppler.json`, `infra/github/doppler.json` (the last two sit under nested
     `.gitignore` files). Measured on synthetic lines: `.gitignore:190:doppler.json` passes;
     `.gitignore:191:!doppler.json` and `apps/web-platform/.gitignore:3:!doppler.json` fail.
   - **Must NOT be ignored by the repo** — FAIL only when rc=0 AND `src` matches
     `^(.*/)?\.gitignore:` (a tracked repo ignore file); rc=1, or rc=0 from a per-clone source
     (`.git/info/exclude`), is PASS: `.doppler.yaml`, `doppler.yaml`, `.doppler.json`,
     `doppler.json.bak`, `dopplerXjson`.
4. **T9** in `gitleaks-merge-commit.test.sh` (CTO ruling G1; Kieran P2-8): extract the PR-job
   log-opts from `secret-scan.yml` the way T3 does (awk from `name: Scan (PR diff)` to the first
   `log-opts=` line); FAIL if extraction is empty, or if it does not contain both literals
   `${BASE_SHA}` and `${HEAD_SHA}`, and FAIL again if any `${` survives substitution — so a workflow
   rewrite reports as a harness error, never as a rule failure. Build a separate temp repo (`$TMP/doppler-repo`)
   with the suite's `gl_run git init/config/add/commit` pattern: commit 1 a neutral `conf.txt`,
   commit 2 adds `cfg/doppler.json` (neutral synthesized content). Substitute `${BASE_SHA}`/`${HEAD_SHA}`
   with the two commit SHAs, scan with `--report-format json`, and assert `report_rules` contains
   `doppler-cli-local-file` (RuleID oracle, never rc alone). `_skip_arm` when gitleaks is unrunnable.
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
   #     synthesize their fixture at runtime. The [/!] anchor also matches an
   #     archive member (reported as a.tar!doppler.json) once the scan opens
   #     archives (newer gitleaks with --max-archive-depth). Limits: a 0-byte file
   #     is never flagged; diff scans miss a rename-only or mode-only change and
   #     content git treats as binary, which the full-tree scan catches.
   # ---------------------------------------------------------------------------
   [[rules]]
   id = "doppler-cli-local-file"
   description = "Local Doppler CLI file (config or downloaded secrets) committed. Unstage with git rm --cached (lowercase names are git-ignored). If already pushed, remove it from history and treat its contents as exposed."
   path = '''(?i)(?:^|[/!])doppler\.(?:json|env)$'''
   tags = ["config-file", "doppler"]
   ```

2. Append the `.gitignore` block (Files to Edit).
3. Add the `.gitignore` edge to `test-affected-paths.sh`; add the runbook bullet; update the
   `gitleaks-rules.test.sh` header.
4. Re-run both suites with the default binary AND with the CI-pinned 8.24.2 (download + SHA-verify
   into a scratch dir, prepend to `PATH`): all arms green, `0 arm(s) skipped` under `CI=true`.

### Phase 3 — Mutation run (CTO ruling G5: execute every row, do not just declare it)

Run the matrix in a sandbox copy, never the live tree (deepen, test-design P0):

1. AFTER Phase 2 has landed the ignore entry (the sandbox copy uses
   `git ls-files --cached --others --exclude-standard`, so an ignored file is never copied):
   `SBX=$(bash scripts/soleur-sandbox.sh new doppler-guard-mutations)`. Remove it with
   `bash scripts/soleur-sandbox.sh rm "$SBX"` when done. Never run `gitleaks dir` over `$SBX`.
2. **Instrument control:** run both suites inside `$SBX` unmutated; they must exit 0. If not, stop —
   the instrument is broken, not the guard.
3. For each Guard Contract row: apply the edit inside `$SBX`, prove it landed where intended (for
   `.gitleaks.toml` rows, the awk-extracted `doppler-cli-local-file` block differs from the
   control; for `.gitignore` rows, the target line differs), run the owning suite, and count the
   row as caught ONLY when the suite exits 1 with the named assertion's FAIL line printed (rc >= 2
   is an instrument failure, not a catch). PASS rows (Guard 1 H3, Guard 2 H2) must exit 0. Restore
   the file from the control copy before the next row.
4. Re-confirm Guard 1 row 7 (keywords) on 8.24.2. Record a one-line result per row in the PR body
   (generic wording).

### Phase 4 — Regression sweep

- `bash plugins/soleur/test/gitleaks-rules.test.sh` and
  `bash plugins/soleur/test/gitleaks-merge-commit.test.sh` on 8.24.2.
- `bash scripts/lint-orphan-test-suites.sh` (the affected-path edit keeps the census classified).
- `BASE_SHA=$(git merge-base origin/main HEAD) HEAD_SHA=$(git rev-parse HEAD) bash apps/web-platform/scripts/allowlist-diff.sh`
  → exit 0 (no allowlist widening).
- `gitleaks git --config .gitleaks.toml --log-opts="--no-merges origin/main..HEAD"` (git objects of the
  branch's own commits, not the untracked tree) → no findings.
- At ship (CTO R2, `wg-when-deferring-a-capability-create-a`): file one follow-up issue, generic
  hardening wording only, for a name-only `BASE..HEAD` range check in `secret-scan.yml`
  (`git log --no-merges --name-only --format=`), closing the add-then-remove-within-a-PR and 0-byte
  gaps; reference it from the PR body.

## Guard Contract

### Guard 1 — gitleaks path-only rule `doppler-cli-local-file`

**Property.** Every path whose basename is `doppler.json` (any case, any depth) that a gitleaks scan
reads produces a `doppler-cli-local-file` finding, independent of the file's content, with no
allowlist or `.gitleaksignore` entry naming the rule.

**Assembly.** One chokepoint: the rule block in `.gitleaks.toml`, read by every scan surface listed in
Research Insights (CI `secret-scan.yml` PR-diff / history / `dir .`; lefthook `gitleaks-staged`;
`.claude/hooks/git-commit-secret-scan.sh`; ship `prepush-secret-scan.sh`). Suppressors that can
reach it: the top-level `[allowlist]` (paths + global regexes), any `[[rules.allowlists]]` under the
rule, `.gitleaksignore` fingerprints (a SHA-less one silences one path in every commit; T12b pins none
names this rule), and a `regex`/`keywords`/`entropy`/`secretGroup` key that would
make it content-gated. Scan modes with distinct fragment construction: `dir` (whole file) and `git`
(added lines of a diff).

**Mutation matrix.**

| # | Mutation (to `.gitleaks.toml` unless stated) | Must go RED |
|---|---|---|
| 1 | Delete the rule block | T12 must-fire rows, T12b, T9 |
| 2 | Drop `(?i)` | T12 `Doppler.json` row |
| 3 | Drop the `(?:^\|[/!])` prefix anchor | T12 `.doppler.json` / `notdoppler.json` must-not rows |
| 4 | Drop the `$` anchor | T12 `doppler.json.bak` must-not row |
| 5 | Narrow to root only (`^doppler\.json$`) — compliant first member, broken second | T12 `a/b/doppler.json` row |
| 6 | Add `regex = '''dp\.(?:pt\|st)\.[A-Za-z0-9]+'''` (content-gating) | T12 must-fire rows (neutral content); T12b |
| 7 | Add `keywords = ["doppler"]` (measured on 8.24.2: suppresses the neutral fixture) | T12 must-fire rows; T12b |
| 8 | Add an indented `[[rules.allowlists]]` with `__synthesized__/.*` under the rule | T12 `__synthesized__` row; T12b |
| 9 | Widen the top-level `[allowlist]` with `'''knowledge-base/.*'''` | T12 `knowledge-base/project/specs/example/doppler.json` row |
| 10 | Own dispatch: gitleaks unrunnable (`PATH` without it) under `CI=true` | Suite exits 1 via the existing fail-on-skip epilogue |
| 11 | Unescape the dot (`doppler.json$` in the regex) | T12 `dopplerXjson` must-not row |
| 12 | Append `cfg/doppler.json:doppler-cli-local-file:0` to `.gitleaksignore` | T12b `.gitleaksignore` assertion |

**Harness rows.**

| # | Mutation to the SUITE | Must go RED / PASS |
|---|---|---|
| H1 | `scan_rules_at` writes to a fixed `fixture.txt` instead of `$rel` | RED: every T12 must-fire row |
| H2 | `CONFIG=/nonexistent` (scan never produces a report) | RED: every T12 must-not row via `SCAN_OK=0` — proves must-not rows cannot pass vacuously |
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
| 4b | Add `!doppler.json` to a nested `.gitignore` not named in the fixed rows | T13 nested-ignore sweep row for that directory |
| 5 | Replace with `*.json` | T13 `.doppler.json` must-NOT row |
| 6 | Widen to `doppler.json*` or `*doppler*` | T13 `doppler.json.bak` / `.doppler.yaml` must-NOT rows |
| 7 | Own dispatch: `check-ignore` errors (rc>1, e.g. `REPO_ROOT` pointed at a non-repo dir) | T13 records FAIL, never PASS |
| 8 | Replace with `doppler?json` | T13 `dopplerXjson` must-NOT row |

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
  destination: "GitHub Actions check status and job log (finding lists RuleID doppler-cli-local-file and the file path)"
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
  false-positive `doppler-cli-local-file` finding on an unrelated file name (over-match), or — if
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
  prints a line matching `^\.gitignore:[0-9]+:doppler\.json<TAB>a/b/doppler\.json$` (and likewise
  `a/b/doppler.env` with `doppler\.env`).
- AC2: the same command on `.doppler.yaml` and `doppler.json.bak` does not report a tracked
  `.gitignore` as the source (rc=1 on a clone with an empty `.git/info/exclude`).
- AC3: `.gitleaks.toml` contains exactly one `id = "doppler-cli-local-file"` block; that block has a
  `path` key whose value is `(?i)(?:^|[/!])doppler\.(?:json|env)$` and no `regex`, `keywords`, `entropy`,
  `secretGroup` or `[[rules.allowlists]]`.
- AC4: `CI=true bash plugins/soleur/test/gitleaks-rules.test.sh` exits 0 with T12, T12c, T12b, T13 passing
  and `0 arm(s) skipped`, with the CI-pinned gitleaks 8.24.2 first on `PATH`.
- AC5: `CI=true bash plugins/soleur/test/gitleaks-merge-commit.test.sh` exits 0 with T9 passing on 8.24.2.
- AC6: every Guard Contract RED row went RED and every PASS row (Guard 1 H3, Guard 2 H2) passed when
  applied once inside a `scripts/soleur-sandbox.sh` copy after an unmutated instrument-control run
  exited 0 (Phase 3); a row counts as caught only on rc=1 with the named FAIL line; results recorded
  in the PR body.
- AC7: `git ls-files | grep -ciE 'doppler\.(json|env)$'` prints `0` (no tracked fixture; no force-add).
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
| S1 | dir scan, `doppler.json` at root, neutral synthesized content | only `doppler-cli-local-file` fires |
| S2 | dir scan, `a/b/doppler.json` | fires |
| S3 | dir scan, `Doppler.json` | fires |
| S4 | dir scan under `__synthesized__` and kb specs dirs | fires |
| S5 | dir scan, `.doppler.yaml`, `doppler.yaml`, `.doppler.json`, `doppler.json.bak`, `notdoppler.json` | does not fire |
| S6 | dir scan, `cfg/doppler.json` with content `{}` | fires |
| S7 | git range scan with the PR-job log-opts; commit adds `cfg/doppler.json` | report holds RuleID `doppler-cli-local-file` |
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
