# Tasks: Phase A Pre-Transfer Preparation for `jikig-ai` → `soleur-ai` GitHub Org Migration

**Plan:** `knowledge-base/project/plans/2026-12-03-feat-org-migration-soleur-ai-plan.md`
**Spec:** `knowledge-base/project/specs/feat-org-migration-soleur-ai/spec.md`
**Epic:** `#13478` (Phase A sub-issues: `#13469`, `#13470`, `#13471`)
**PR Split:** PR-A1 (`#13469` + provisional `ADR-340`, off `origin/main`), PR-A2 (`#13470`, `semver:patch`, off `origin/main`), PR-A3 (`#13471`, on `feat-org-migration-soleur-ai` / `#13468`)

## Phase 1: PR-A1 — Snapshot/Diff/Hardening Gate & Architecture Decision (`#13469` + provisional `ADR-340`)

- [ ] 1.1 Cut PR-A1 branch cleanly off `origin/main` and run read-only `gh api` preflight against `jikig-ai/soleur` to capture real response envelopes and 404 shapes before writing mock stubs.
- [ ] 1.2 Author `scripts/gh-org-transfer-snapshot.test.sh` (TDD RED, placing owning `EXIT` trap before sourcing helpers per `lint-trap-tempfile-ownership`, fixtures under `mktemp -d` outside repo):
  - [ ] 1.2.1 Capture tests covering all 8 repo surfaces (`repo`, `rulesets`, `environments` with ADR-241 O0 branch policies/reviewers/env-secret names, `repo-secrets`, `repo-vars`, `webhooks` with query-string stripping + `query_sha256`, `pages`, `immutable-releases`) + minimized hashed `org.json`.
  - [ ] 1.2.2 Pagination & error tests covering enveloped-object unpacking (`map(.<key> // []) | add // []`), `length == total_count` mismatch abort, `@uri`-encoded env names, HTTP `404` vs `403`/`500` distinction, portable `chmod 0700` check, and nearest-ancestor `pwd -P` git-working-tree refusal.
  - [ ] 1.2.3 `diff` tests covering `--allow-owner-change`, volatile-field stripping, missing `MANIFEST.json` / asymmetric `org.json` exit `2`, and multi-member drift exit `1`.
  - [ ] 1.2.4 `assert-hardened-org --snapshot <dir> --expected-admins <csv>` tests covering all 6 Art. 32 org invariants and `^  FAIL` mutation battery.
- [ ] 1.3 Implement `scripts/gh-org-transfer-snapshot.sh` (portable Linux/macOS, `umask 077`, zero hardcoded personal usernames, zero Tier-B privileged secret literals) until all tests pass.
- [ ] 1.4 Register a 2-space-indented `run_suite "scripts/gh-org-transfer-snapshot" bash scripts/gh-org-transfer-snapshot.test.sh` line in `scripts/test-all.sh` (`G2-shape` L3025) and verify `bash scripts/test-all.sh --print-selection` reports `registration-only`.
- [ ] 1.5 Re-probe all `origin/*` refs for the next free ADR ordinal (provisional `ADR-340`) and author `knowledge-base/engineering/architecture/decisions/ADR-340-soleur-ai-org-migration-dual-accept-and-redirect-invariants.md` (`Jikigai SARL` legal controller, dual-accept soak invariants, pre- vs post-transfer rollback asymmetry, Art. 32 separation, permanent redirect lock, role/count only with zero personal GitHub handles).
- [ ] 1.6 Run PR-A1 verification (`bash scripts/gh-org-transfer-snapshot.test.sh`, `bash scripts/lint-orphan-test-suites.sh`, `bash tests/scripts/guard-vacuity-floor.test.sh`, `python3 scripts/fixture-scan.py`, `bash tests/scripts/test-infra-privileged-tier-census.sh`, `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main`), review, and ship PR-A1 (`Ref #13469`, `Ref #13478`).

## Phase 2: PR-A2 — Standalone CLI Redirect Safety (`#13470`, `semver:patch`)

- [ ] 2.1 Cut PR-A2 branch cleanly off `origin/main` (2 files only — zero KB/ADR files).
- [ ] 2.2 Add failing unit tests to `plugins/soleur/test/plugin-version.test.sh` proving 301 redirect resolution, argv order (`-q` first, `-L`, `--proto =https`, `--proto-redir =https`, `--max-redirs 5`), curl exit `47` (max-redirs) and curl exit `1` (unsupported protocol) safe handling (`REL=unknown`, `REL_REASON=compare-failed`, `FAIL_FRESH_S=3600`), updating exact `MIN_CASES`/`MIN_RUNS`.
- [ ] 2.3 Patch `plugins/soleur/scripts/plugin-version.sh:compute_relation` (`L443`) to pass `-q -fsSL --proto =https --proto-redir =https --max-redirs 5 --compressed -m "$FETCH_TIMEOUT"`.
- [ ] 2.4 Verify `bash plugins/soleur/test/plugin-version.test.sh` passes, review, and ship PR-A2 with `semver:patch` (`Ref #13470`, `Ref #13478`; note merge fires both `version-bump-and-release.yml` and `web-platform-release.yml`).

## Phase 3: PR-A3 — Dual-Accept Infra, Web Runtime & Guardrails (`#13471` on `feat-org-migration-soleur-ai` / `#13468`)

- [ ] 3.1 Dual-accept web-host Cosign & image allowlist (`ci-deploy.sh` + 4 sibling gates):
  - [ ] 3.1.1 Update `apps/web-platform/infra/ci-deploy-test-01-bootstrap-and-mocks.sh` (add separate `MOCK_COSIGN_SAN_REPO` knob independent of `MOCK_COSIGN_WF_REPO` preserving non-vacuous `sigfork` `7.b2`; dynamic `RepoDigests` org matching).
  - [ ] 3.1.2 Update `apps/web-platform/infra/ci-deploy-test-02-core-deploy-canary.sh` (`T-1a-6` defines `COSIGN_WORKFLOW_REPOSITORIES`).
  - [ ] 3.1.3 Update `apps/web-platform/infra/ci-deploy-test-06-ghcr-retirement-key-overlay.sh` (`7.b1`–`7.b4` exact 2-repo pin, exact 2-org `ALLOWED_IMAGE_ORGS` pin + 3rd-org mutant, positive `soleur-ai/soleur` case, `sigfork` RED).
  - [ ] 3.1.4 Update `tests/scripts/test-infra-privileged-tier-census.sh` (`G6s` direct literal `COSIGN_WORKFLOW_REPOSITORIES` match + loop-enclosure & zero-reassignment check + fixture + `g6s-repository-value` & 3rd-repo mutants).
  - [ ] 3.1.5 Update `apps/web-platform/infra/ci-deploy.sh`: dual-org main-only `COSIGN_IDENTITY_REGEXP`, `COSIGN_WORKFLOW_REPOSITORIES=("jikig-ai/soleur" "soleur-ai/soleur")` loop around single `docker run` with `_pull_retried=0` + exact `grep -qiF 'expected GitHub Workflow Repository' "$err"` fallthrough, `expected GitHub Workflow` checked before `no matching signatures` for Sentry classification, and single-valued `ALLOWED_IMAGES` paired with `ALLOWED_IMAGE_ORGS=("jikig-ai" "soleur-ai")` using `#ghcr.io/*/`.
  - [ ] 3.1.6 Verify `ci-deploy.test.sh`, `ci-deploy-wrapper.test.sh`, `web-zot-consumer-probe.test.sh` (T7), `check-deploy-script-parity.test.sh`, and `test-infra-privileged-tier-census.sh` all pass.
- [ ] 3.2 Dual-accept inngest-host `IDENTITY_REGEXP` (`cloud-init-inngest.yml`):
  - [ ] 3.2.1 Add positive (`jikig-ai/soleur`, `soleur-ai/soleur` on `refs/heads/main`) and negative (`evil-jikig-ai/soleur`, `jikig-ai-evil/soleur`, `@refs/tags/v1.0.0`) regex-evaluation assertions to `apps/web-platform/infra/inngest-config-refresh.test.sh`.
  - [ ] 3.2.2 Widen `IDENTITY_REGEXP` at `apps/web-platform/infra/cloud-init-inngest.yml:1917` to `(jikig-ai|soleur-ai)` and apply minimal non-pinned whitespace/prose trimming only (zero variable renames; outside S1–S10 anchors) reclaiming `>= 64 B` stored headroom.
  - [ ] 3.2.3 Verify `bash apps/web-platform/infra/inngest-userdata-budget.sh` (`headroom >= 448 B`), `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts` (`>= 64 B` under `32_300`), `bash apps/web-platform/infra/inngest-config-refresh.test.sh`, and `git diff --quiet origin/main...HEAD -- apps/web-platform/infra/cloud-init-registry.yml apps/web-platform/infra/zot-registry.tf`.
- [ ] 3.3 Web-platform runtime dual-org bridge (`apps/web-platform/server/`):
  - [ ] 3.3.1 Create pure 4-line leaf helper `apps/web-platform/server/github/soleur-repo-owner.ts` (`getSoleurRepoOwner()`, documenting container-restart semantics matching `KB_TEMPLATE_OWNER`).
  - [ ] 3.3.2 Update all 8 server files (`_cron-shared.ts`, `probe-octokit.ts`, `cron-oauth-probe.ts` [L487 `owner` only; keep L455 App URL on `jikig-ai` until Wave 2 `#13474`], `oneshot-gdpr-gate-50d-eval.ts`, `workspace-reconcile-on-push.ts`, `webhook-draft-ci-run.ts`, `_cron-claude-eval-substrate.ts`, `cron-roadmap-review.ts`) and `apps/web-platform/.env.example`.
  - [ ] 3.3.3 Add `apps/web-platform/test/server/webhook-draft-ci-run.test.ts` and update paired Vitest suites (`cron-shared.test.ts`, `cron-oauth-probe.test.ts`, `cron-roadmap-review.test.ts`, `oneshot-gdpr-gate-50d-eval.test.ts`, `workspace-reconcile-on-push.test.ts`, `cron-claude-eval-substrate.test.ts`, `probe-octokit-retry.test.ts`, using `vi.resetModules()` for constant exports).
  - [ ] 3.3.4 Create `scripts/followthroughs/soleur-repo-owner-13473.sh` with `CREDENTIAL POSTURE` + `RETIREMENT: #13477` headers (sweeper-reachable signal or explicit notify-only contract) and verify `bash scripts/lint-followthrough-varq-ban.sh`.
  - [ ] 3.3.5 Run `cd apps/web-platform && ./node_modules/.bin/tsc --noEmit` and `./node_modules/.bin/vitest run` across all modified suites + `execution-placement.test.ts` + `cron-substrate-imports.test.ts`.
- [ ] 3.4 Local guardrails dual-org support (`.claude/hooks/guardrails.sh`):
  - [ ] 3.4.1 Add lowercase `soleur-ai`, mixed-case `Soleur-ai`, and external-org test cases to `.claude/hooks/guardrails.test.sh`.
  - [ ] 3.4.2 Update `.claude/hooks/guardrails.sh:786` to accept both `jikig-ai` and `soleur-ai`, and verify `bash .claude/hooks/guardrails.test.sh`.
- [ ] 3.5 Run `soleur:gdpr-gate`, `soleur:review` (incl. `user-impact-reviewer`), archive KB artifacts once PR-A1/A2/A3 are complete (`archive-kb.sh`), and ship PR-A3 (`Ref #13471`, `Ref #13478`), enrolling the dedicated `follow-through` issue for `soleur-repo-owner-13473.sh` in `soleur:ship` Phase 7 Step 3.5.

## Phase 4: Post-Merge Operational Execution & Phase-B Unblock Gates (`#13469`, `#13470`, `#13471`)

- [ ] 4.1 **Parallel Fast Track 1 (PR-A2 → `#13470`):** Verify PR-A2 CLI release, run live throwaway-repo 301 redirect verification across Claude Code, Codex, Devin CLI, and Devin Cloud (`git-manager.devin.ai`) inspecting actual delivered on-disk files and `git ls-remote` 301s, record evidence on `#13470`, and publish a jargon-free pre-transfer re-install notice (+ direct alpha tester #1 outreach) if any harness fails 301.
- [ ] 4.2 **Parallel Fast Track 2 (PR-A1 → `#13469`):** Execute target org readiness via `gh api` + Playwright MCP (`automation-status: UNVERIFIED` before Playwright attempt):
  - [ ] 4.2.1 Rename `Soleur-ai` → `soleur-ai` and update live org profile metadata (`name: Soleur`, `description: The Company-as-a-Service Platform`, `blog: https://soleur.ai`, `twitter_username: soleur_ai`, Solar Forge avatar).
  - [ ] 4.2.2 Convert 8 non-admin members to free public Outside Collaborators on `soleur-benchmark`, harden org security (`default_repository_permission: none`, `members_can_create_repositories: false`, selected-repo org secrets, `two_factor_requirement_enabled: true`), upgrade `soleur-ai` to GitHub Team (2 seats, Code Quality OFF, cancel $10/mo Copilot, verify GitHub Customer Agreement/DPA under `Jikigai SARL`).
  - [ ] 4.2.3 Exempt `soleur` + `soleur-marketplace` in `soleur-ai/.github/.github/workflows/org-cla-guard.yml`, publish `soleur-ai/.github/profile/README.md` (brand-guide guardrails), pre-install the 6 required GitHub Apps scoped to `selected` repos where supported (dropping `entire` and `boxes-dev`) and record/probe all new `installation_id`s.
  - [ ] 4.2.4 Run `gh-org-transfer-snapshot.sh assert-hardened-org --snapshot <dir> --expected-admins agafox,deruelle` on `soleur-ai`, capture baseline snapshots of `jikig-ai/soleur` and `jikig-ai/soleur-marketplace` (`<= 30d` post-cutover shred ceiling), and schedule `compliance-posture.md` GitHub DPA update (`PENDING → AUTO` + `soleur-ai` scope) with CLO before Wave 1.
- [ ] 4.3 **Live-Host Track (PR-A3 → `#13471`):**
  - [ ] 4.3.1 Confirm `gh run list --workflow=apply-deploy-pipeline-fix.yml --commit "$PR_A3_MERGE_SHA"` succeeds on both `web-1` and `web-2` (`exit_code == 0 && files_failed == 0 && files_written == files_total`).
  - [ ] 4.3.2 Verify read-only Doppler `prd` has `WORKSPACE_RECONCILE_IGNORE_REPOS` either unset or updated to `"jikig-ai/soleur,soleur-ai/soleur"`.
  - [ ] 4.3.3 Dispatch `apply-web-platform-infra.yml` (`apply_target=inngest-host-replace`, `confirm=REPLACE-INNGEST-HOST`, `environment: infra-privileged`), run mandatory `#7228` `gh workflow run cutover-inngest.yml -f op=resume` (+ `inngest-cutover` approval), and verify `#12742` `sdk_url` and Better Stack Logs phone-home (`timestamp >= replace_dispatch_utc`).
- [ ] 4.4 Record retention/retirement notes in `#13477` (`gh-org-transfer-snapshot.sh`, `soleur-repo-owner.ts`, and `cloud-init-inngest.yml` post-soak alternation reclamation) and unblock `#13472` (Cutover PR).
