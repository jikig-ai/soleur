# Tasks: keep local Doppler CLI config files out of git

Plan: `knowledge-base/project/plans/2026-12-02-chore-keep-doppler-cli-config-files-out-of-git-plan.md`
Lane: single-domain · Threshold: none · PR: #13336

Hard constraint for every task: never open, read, cat, grep or print any existing `doppler.json` on
disk (only `ls` / `git check-ignore` on such a path); never run `gitleaks dir .` on the local worktree.

## Phase 1 — RED tests

- [ ] 1.1 `plugins/soleur/test/gitleaks-rules.test.sh` T12 (dir mode, `scan_rules_at` called directly)
  - [ ] 1.1.1 Must-fire, only-this-rule rows: `doppler.json`, `a/b/doppler.json`, `Doppler.json`, `apps/web-platform/test/__synthesized__/doppler.json`, `knowledge-base/project/specs/example/doppler.json` (allowlist-widening failure message on the last two)
  - [ ] 1.1.2 Content-independence row: `cfg/doppler.json` with `{}`
  - [ ] 1.1.3 Must-not-fire rows: `.doppler.yaml`, `doppler.yaml`, `.doppler.json`, `doppler.json.bak`, `notdoppler.json`
  - [ ] 1.1.4 Add `T12` to the `HAVE_GITLEAKS` else-branch skip list
- [ ] 1.2 T12b reduced config-text pin (id once; one `path` key; no regex/keywords/entropy/secretGroup; no `[[rules.allowlists]]`; indent-tolerant)
- [ ] 1.3 T13 `git -C "$REPO_ROOT" -c core.excludesFile=/dev/null check-ignore -v --no-index`
  - [ ] 1.3.1 Must-ignore: rc=0 AND source `^\.gitignore:[0-9]+:` with a non-negated pattern; paths `doppler.json`, `a/b/doppler.json`, `apps/web-platform/doppler.json`, `infra/github/doppler.json`
  - [ ] 1.3.2 Must-NOT: FAIL only if a tracked `.gitignore` is the source; paths `.doppler.yaml`, `doppler.yaml`, `.doppler.json`, `doppler.json.bak`
  - [ ] 1.3.3 rc>1 is always FAIL
- [ ] 1.4 `plugins/soleur/test/gitleaks-merge-commit.test.sh` T9: PR-job log-opts extracted from `secret-scan.yml`; temp repo adds synthesized `cfg/doppler.json`; `report_rules` contains `doppler-cli-config-file`
- [ ] 1.5 Run both suites; confirm the must-fire / must-ignore / T12b / T9 rows are RED

## Phase 2 — GREEN

- [ ] 2.1 Append rule `doppler-cli-config-file` to `.gitleaks.toml` (exact text in plan Phase 2.1; no `paths = [` text in the comment)
- [ ] 2.2 Append `doppler.json` block to `.gitignore`
- [ ] 2.3 Add `.gitignore` edge to `AFFECTED_PLUGINS_SOLEUR_TEST_GITLEAKS_RULES_TEST_SH_PATHS` in `scripts/lib/test-affected-paths.sh` (content-anchor comment)
- [ ] 2.4 Runbook bullet in `knowledge-base/engineering/operations/secret-scanning.md` `## Rule pack`
- [ ] 2.5 Update `gitleaks-rules.test.sh` header (reads `.gitignore`; T12b/T13 binary-free)
- [ ] 2.6 Both suites green on default gitleaks AND on SHA-verified 8.24.2 with `CI=true` (0 skipped)

## Phase 3 — Mutation run

- [ ] 3.1 Guard 1 rows 1-10 + H1, H3 — each RED (or PASS for H3), reverted, `git diff --exit-code` clean
- [ ] 3.2 Guard 2 rows 1-7 + H1, H2 — same discipline
- [ ] 3.3 Record one line per row for the PR body (generic wording)

## Phase 4 — Regression sweep

- [ ] 4.1 `bash scripts/lint-orphan-test-suites.sh`
- [ ] 4.2 `allowlist-diff.sh` for the branch range exits 0
- [ ] 4.3 `gitleaks git --config .gitleaks.toml --log-opts="--no-merges origin/main..HEAD"` → no findings
- [ ] 4.4 AC7: `git ls-files | grep -ciE 'doppler\.json$'` prints `0`
