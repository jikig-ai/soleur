# Tasks: Restrict direct installs of the privileged ops App (#14428)

**Plan:** `knowledge-base/project/plans/2026-12-23-fix-restrict-ops-app-direct-installs-plan.md`
**Branch:** `feat-one-shot-14428-restrict-ops-app-installs`
**Issue:** `#14428` (Ref `#13980`)
**Lane:** `cross-domain`
**Stack Skills:** `soleur:typescript-node`, `soleur:nextjs-react`

---

## Phase 1: Runtime Ops-App Installation Allowlist Guard (TDD)

- [x] 1.1 Write failing unit tests in `apps/web-platform/test/server/github/ops-bindings.test.ts` (using fake timers `vi.useFakeTimers()`) covering T1–T3: `145963795` allow + 10m cache, external `999999999` / suspended / mismatched top-level `id` refusal (`OpsInstallationNotAllowedError` with `.code === "ops_installation_not_allowed"`, 60s cache, neutral `reportSilentFallback` with zero `installationId`), bounded 2-retry on 401/5xx/network, immediate `AppCredentialsMissingError` propagation (no retry), uncached `"unknown"`, and state-keyed dedup reset on `"allowed"`.
- [x] 1.2 Extend `apps/web-platform/server/github/installation-errors.ts` with `OpsInstallationNotAllowedError` (`code = "ops_installation_not_allowed" as const`, static neutral message), `isOpsInstallationNotAllowedError`, and shared `isInstallationBindingRefusalError`.
- [x] 1.3 Create `apps/web-platform/server/github/ops-bindings.ts` exporting `OPS_ALLOWED_ACCOUNT_IDS = [145963795] as const`, `OpsBindingState`, `isAllowedOpsInstallationAccount` (using `.some(...)`), `isOpsInstallationAllowed`, `assertOpsInstallationAllowed`, and `_resetOpsBindingStateForTesting`, reusing `isRetryable`/`delay`/`MAX_RETRIES` from `../github-retry`, `githubEgressUrl(..., "github-app")`, `redirect: "manual"`, `createAppJwt("ops")` outside fetch `try/catch`, and neutral `{ state, reason }` telemetry.
- [x] 1.4 Wire exhaustive `AppKind` ops guards into `apps/web-platform/server/github-app.ts` (`assertInstallationKindAllowed`, `awaitWithSignal`, `installationEligible`, `findInstallationForLoginDetailed` with zero `ineligiblePersonalId` fallback for ops, `verifyInstallationOwnership`, `checkCallerCanCreateRepoUnder`, `findRepoInstallation`, `generateInstallationToken` before `tokenCache.get`, `mintScopedInstallationToken`, and all 7 `isInstallationBindingRefusalError` sites), `apps/web-platform/server/reachable-installations.ts` (ops arm + 4 catch sites), `apps/web-platform/server/github/app-client.ts` (`createGitHubAppClient`), `apps/web-platform/server/github/probe-octokit.ts` (`createProbeOctokit` inline `id` + `account.id` + `suspended_at` check), and `apps/web-platform/scripts/spike/reproduce-gh-403.ts` (gate loop to `145963795`).
- [x] 1.5 Register `server/github/ops-bindings.ts` in `apps/web-platform/test/github-url.test.ts` (`GUARDED_FILES`) and `apps/web-platform/test/github-app-kind-isolation.test.ts` (`RAW_JWT_OR_CREDS_CALLERS`), add `T10b` (all 4 ops mint chokepoints), and update impacted ops-mint unit tests (`probe-octokit-retry.test.ts`, `app-client.test.ts`, `github-app-*.test.ts`, `kb-sync-list-pull-requests.test.ts`). Verify all touched Vitest suites pass via `./node_modules/.bin/vitest run`.

## Phase 2: Unsuppressible Ops Posture Checks & OAuth Decoupling in Drift-Guard (TDD)

- [x] 2.1 Write failing unit tests in `apps/web-platform/test/server/inngest/cron-github-app-drift-guard.test.ts` covering T6–T9: `ops_slug_mismatch`, `ops_external_installation` (multi-member `[145963795, 999999999]`, neutrality, `null`-element handling, immunity to `MANIFEST_DRIFT_SUPPRESS_UNTIL`, priority over app-level `permission_unexpected_grant`), `ops_app_public` (`200`), `ops_visibility_probe_failed` (`403`/`302`/network + control-char stripping), `errorCarriesLeak` across all 3 `probeDriftGuard` catches, `#8726` step-replay compatibility via `runLikeInngest`, and customer `missing_expected_client_id` / `client_id_mismatch`.
- [x] 2.2 Update `apps/web-platform/server/inngest/functions/cron-github-app-drift-guard.ts`: reorder `probeDriftGuard()` so `ops_slug_mismatch`, single-fetch `GET /app/installations` + neutral `ops_external_installation` + case-insensitive `Link` truncation check, and unauthenticated `GET /apps/soleur-ai` (`githubEgressUrl`, `User-Agent`, `redirect: "manual"`, drained body) run before `readSuppression()` and manifest diff; add `errorCarriesLeak` rethrows to all 3 `probeDriftGuard` catches; filter per-installation manifest diff to `isAllowedOpsInstallationAccount`; move `OAUTH_PROBE_GITHUB_CLIENT_ID` checks to `probeCustomerDriftGuard()`. Verify `cron-github-app-drift-guard.test.ts` passes.

## Phase 3: OAuth Manifests, Probe Copy & `configure-auth.sh --github-oauth-only` (TDD)

- [x] 3.1 Update `apps/web-platform/test/github-app-manifest-parity.test.ts`, `apps/web-platform/test/oauth-probe-contract.test.ts`, `apps/web-platform/test/server/inngest/cron-oauth-probe.test.ts`, and `apps/web-platform/test/configure-auth-argv.test.ts` with failing tests for T10–T11.
- [x] 3.2 Update `apps/web-platform/infra/github-app-customer-manifest.json` (add 3 canonical `callback_urls`) and `apps/web-platform/infra/github-app-manifest.json` (`"callback_urls": []`, keep `"public": false`).
- [x] 3.3 Update `apps/web-platform/server/inngest/functions/cron-oauth-probe.ts › buildIssueBody()` to reference `APP_SLUG_LITERAL.customer` (`soleur-customer`) and validated `OAUTH_PROBE_GITHUB_CLIENT_ID` (fallback `Iv23lifGzTlhd7BKUF8c`).
- [x] 3.4 Add `--github-oauth-only` mode to `apps/web-platform/supabase/scripts/configure-auth.sh` (skip `RESEND_API_KEY`/templates/main PATCH/other providers, require valid `GITHUB_CLIENT_ID` + `GITHUB_CLIENT_SECRET`, hard-fail `exit 1` on non-2xx emitting status + byte length only, mirror `SHELLOPTS == *xtrace*`, validate numeric `$code` in `configure_provider`, preserve default-mode behavior). Verify all Phase 3 tests pass.

## Phase 4: Staged Restriction & Verification Script `scripts/restrict-ops-github-app.sh` (TDD)

- [x] 4.1 Write failing hermetic integration tests in `scripts/restrict-ops-github-app.test.sh` covering T12 (local loopback Python mock HTTP server reaped on `EXIT`/`INT`/`TERM` asserting header isolation, all 6 `audit` tokens, neutrality, dry-run vs `--apply`, pagination + Link SSRF/cycle/page-cap checks, hard refusal on `145963795`, `pre-private-check`, `verify-private`, must-PASS controls, xtrace `exit 78`, `--apply` misuse `exit 2`, tmpfs shred cleanup).
- [x] 4.2 Create executable `scripts/restrict-ops-github-app.sh` sourcing `scripts/lib/bearer-curl.sh` (`bc_curl`), strict canonical origin pinning (loopback-only test seam), separate unauthenticated `--max-redirs 0` curl helper, RAM tmpfs `0600` PEM (`soleur-github-app/prd`) + `nullglob dotglob` shred trap, `collect_posture()`, and all 4 stages (`audit`, `prune-external [--apply]`, `pre-private-check`, `verify-private`).
- [x] 4.3 Register `scripts/restrict-ops-github-app` in `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh` (`AFFECTED_SCRIPTS_RESTRICT_OPS_GITHUB_APP_PATHS` including `"scripts/lib/test-affected-paths.sh"`), `scripts/suite-shard-legs.tsv`, and `scripts/suite-durations.tsv` (honest non-default `floor` ms `!= 1734`). Verify `bash scripts/restrict-ops-github-app.test.sh`, `bash scripts/lint-orphan-test-suites.sh`, and `bash plugins/soleur/test/scripts-shard-totality.test.sh` pass.

## Phase 5: ADR-350 Amendment, C4 Update & Runbooks

- [x] 5.1 Append `## Amendment 2026-12-23 (#14428 — Ops App Visibility Restriction & User OAuth Decoupling)` to `knowledge-base/engineering/architecture/decisions/ADR-350-dual-github-app-ops-vs-customer-repos.md` (explicitly distinguishing merged guards from post-deploy O1 cutover holds).
- [x] 5.2 Update the `ADR-350` sentence on the existing `api -> github` edge in `knowledge-base/engineering/architecture/diagrams/model.c4`, regenerate `model.likec4.json` via `scripts/regenerate-c4-model.sh`, and verify `c4-code-syntax.test.ts`, `c4-render.test.ts`, `c4-canonical-mirror.test.ts`, and `plugins/soleur/test/c4-count-parity.test.sh`.
- [x] 5.3 Update `knowledge-base/engineering/operations/runbooks/github-app-drift.md`, `github-app-callback-audit.md`, and `github-app-provisioning.md` (no-SSH primary probes, new drift modes, `soleur-customer` OAuth ownership, O1 cutover sequence, `scripts/restrict-ops-github-app.sh`).

## Phase 6: Final Verification & Boundary Checks

- [x] 6.1 Run affected Vitest suites, `npm run typecheck && npm run lint` in `apps/web-platform`, shell tests, `lint-orphan-test-suites.sh`, `scripts-shard-totality.test.sh`, `c4-count-parity.test.sh`, `lint-infra-no-human-steps.py --changed --base origin/main`, and `soleur:gdpr-gate` work-exit check.
- [x] 6.2 Verify strict boundaries: `git diff origin/main -- docs/legal knowledge-base/legal apps/web-platform/server/github/customer-bindings.ts apps/web-platform/server/github/app-private-key.ts apps/web-platform/app/api/webhooks/github-customer/route.ts` is empty, and grep diff + commit messages for neutrality (zero historical binding counts, private IDs, or non-public repo names).
- [ ] 6.3 Ensure CI's required `test` check is green on the pushed head and track O1 live cutover via an open `action-required` / `follow-through` issue during `soleur:ship`.
