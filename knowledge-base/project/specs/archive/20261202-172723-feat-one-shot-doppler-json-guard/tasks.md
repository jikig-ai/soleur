# Tasks: keep local Doppler CLI config files out of git

Plan: `knowledge-base/project/plans/2026-12-02-chore-keep-doppler-cli-config-files-out-of-git-plan.md`
Lane: single-domain · Threshold: none · PR: #13336

Hard constraint for every task: never open, read, cat, grep or print any existing `doppler.json` on
disk (only `ls` / `git check-ignore` on such a path); never run `gitleaks dir .` on the local worktree.

## Phase 1 — RED tests

- [x] 1.1 `plugins/soleur/test/gitleaks-rules.test.sh` T12 (dir mode, `scan_rules_at` called directly)
  - [x] 1.1.1 Must-fire, only-this-rule rows: `doppler.json`, `a/b/doppler.json`, `Doppler.json`, `apps/web-platform/test/__synthesized__/doppler.json`, `knowledge-base/project/specs/example/doppler.json` (allowlist-widening failure message on the last two)
  - [x] 1.1.2 Content-independence rows: `cfg/doppler.json` with `{}`; `bin/doppler.json` with NUL-containing synthesized content; archive-anchor row `a!doppler.json`
  - [x] 1.1.3 Must-not-fire rows: `.doppler.yaml`, `doppler.yaml`, `.doppler.json`, `doppler.json.bak`, `notdoppler.json`, `dopplerXjson`
  - [x] 1.1.3a `scan_rules_at` sets `SCAN_OK=1` only when the report parses as a JSON array; every must-not row requires `SCAN_OK=1`
  - [x] 1.1.4 Add `T12` to the `HAVE_GITLEAKS` else-branch skip list
- [x] 1.2 T12b reduced config-text pin (id once; one `path` key; no regex/keywords/entropy/secretGroup; no `[[rules.allowlists]]`; indent-tolerant; zero `:doppler-cli-local-file:` lines in `.gitleaksignore`)
- [x] 1.3 T13 `git -C "$REPO_ROOT" -c core.excludesFile=/dev/null check-ignore -v --no-index`
  - [x] 1.3.0 Split output on the tab (`src`/`got`); compare `got == $p` by string equality, never interpolate `$p` into a regex
  - [x] 1.3.1 Must-ignore: rc=0 AND `got == $p` AND `src` matches `^\.gitignore:[0-9]+:[^!]`; paths `doppler.json`, `a/b/doppler.json`, `apps/web-platform/doppler.json`, `infra/github/doppler.json`
  - [x] 1.3.1a Nested-ignore sweep: one must-ignore row per `git ls-files -- '*/.gitignore'` directory; FAIL if the list is empty
  - [x] 1.3.2 Must-NOT: FAIL only if a tracked `.gitignore` is the source; paths `.doppler.yaml`, `doppler.yaml`, `.doppler.json`, `doppler.json.bak`, `dopplerXjson`
  - [x] 1.3.3 rc>1 is always FAIL
- [x] 1.4 `plugins/soleur/test/gitleaks-merge-commit.test.sh` T9: PR-job log-opts extracted from `secret-scan.yml` (FAIL if empty, if `${BASE_SHA}`/`${HEAD_SHA}` literals are missing, or if any `${` survives substitution); temp repo adds synthesized `cfg/doppler.json`; `report_rules` contains `doppler-cli-local-file`
- [x] 1.5 Run both suites; confirm the must-fire / must-ignore / T12b / T9 rows are RED

## Phase 2 — GREEN

- [x] 2.1 Append rule `doppler-cli-local-file` (path `(?i)(?:^|[/!])doppler\.(?:json|env)$`, tags `["config-file", "doppler"]`) to `.gitleaks.toml` (exact text in plan Phase 2.1; no `paths = [` text in the comment)
- [x] 2.2 Append the `doppler.json` and `doppler.env` block to `.gitignore`
- [x] 2.3 Add `.gitignore`, `.gitleaksignore` and every nested `.gitignore` (CTO amendment 4) to `AFFECTED_PLUGINS_SOLEUR_TEST_GITLEAKS_RULES_TEST_SH_PATHS` in `scripts/lib/test-affected-paths.sh` (content-anchor comment)
- [x] 2.4 Runbook bullet in `knowledge-base/engineering/operations/secret-scanning.md` `## Rule pack` (with the known-limits sentence)
- [x] 2.5 Update `gitleaks-rules.test.sh` header (reads `.gitignore`; T12b/T13 binary-free)
- [x] 2.6 Both suites green on default gitleaks AND on SHA-verified 8.24.2 with `CI=true` (0 skipped)

## Phase 3 — Mutation run

- [x] 3.0 After Phase 2: `SBX=$(bash scripts/soleur-sandbox.sh new doppler-guard-mutations)`; instrument control (both suites exit 0 unmutated in `$SBX`); never mutate the live tree; `bash scripts/soleur-sandbox.sh rm "$SBX"` at the end
- [x] 3.1 Guard 1 rows 1-12 + H1, H2, H3 — each applied in `$SBX`, landing proven, caught only on rc=1 with the named FAIL line (rc>=2 = instrument failure), PASS for H3, restored from control
- [x] 3.2 Guard 2 rows 1-8 (incl. 4b) + H1, H2 — same discipline
- [x] 3.3 Record one line per row for the PR body (generic wording)

## Phase 4 — Regression sweep

- [x] 4.1 `bash scripts/lint-orphan-test-suites.sh`
- [x] 4.2 `allowlist-diff.sh` for the branch range exits 0
- [x] 4.3 `gitleaks git --config .gitleaks.toml --log-opts="--no-merges origin/main..HEAD"` → no findings
- [x] 4.4 AC7: `git ls-files | grep -ciE 'doppler\.json$'` prints `0`
- [x] 4.5 At ship: file the generic-hardening follow-up issue for a name-only `BASE..HEAD` range check in `secret-scan.yml` (CTO R2); reference it in the PR body — filed as #13356

- [x] CTO amendments 1-3 and 5 (see plan § CTO Amendments): H2 kept, Guard 2 H1 survivor demo, byte-writing NUL helper, T12b remedy text
