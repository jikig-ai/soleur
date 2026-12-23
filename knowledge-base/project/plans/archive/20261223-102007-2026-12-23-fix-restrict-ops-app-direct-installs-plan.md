---
title: "fix: Restrict direct installs of the privileged ops App"
type: fix
date: 2026-12-23
slug: fix-restrict-ops-app-direct-installs
branch: feat-one-shot-14428-restrict-ops-app-installs
issue: 14428
closes: 14428
priority: p1-high
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# fix: Restrict direct installs of the privileged ops App

## Enhancement Summary

**Deepened on:** 2026-12-23
**Sections enhanced:** Research Insights, Proposed Solution & Technical Approach (Precedent-Diff Gate + Phase 1–5), Files to Create/Edit, Observability, Guard Contract, Acceptance Criteria, Test Scenarios
**Research & review agents used:** `repo-research-analyst`, `learnings-researcher`, `soleur:engineering:cto`, `soleur:product:cpo`, `soleur:legal:clo` + advisory `soleur:gdpr-gate`, `soleur:product:spec-flow-analyzer`, `soleur:engineering:review:code-simplicity-reviewer`, `soleur:engineering:review:typescript-reviewer`, `soleur:engineering:review:architecture-strategist`, `soleur:engineering:review:security-sentinel` (+ §4.45 verify-the-negative pass), `soleur:engineering:review:observability-coverage-reviewer`, `soleur:engineering:review:test-design-reviewer`

### Key Improvements
1. **Closed 4 compile/CI/authz defects before coding:** Replaced `OPS_ALLOWED_ACCOUNT_IDS.includes(...)` (`TS2345`) with `.some(...)`, added `apps/web-platform/test/github-url.test.ts` `GUARDED_FILES` registration, placed `createAppJwt("ops")` outside the fetch `try/catch` retry loop so `AppCredentialsMissingError` propagates directly, and swept all 7 `isInstallationNotBoundError` sites in `server/github-app.ts` plus latent `AppKind` arms in `checkCallerCanCreateRepoUnder`, `findRepoInstallation`, and `server/reachable-installations.ts`.
2. **Hardened & simplified `scripts/restrict-ops-github-app.sh` (~165–240 LOC saved):** Reused `scripts/lib/bearer-curl.sh` (`bc_curl`, ADR-280) to eliminate temp `$CURL_CFG` files, unified `audit`/`pre-private-check`/`verify-private` behind one `collect_posture()` helper, pinned API/Auth base URLs to exact canonical origins (loopback-only test seam), hardened Python `Link: rel="next"` + Supabase `302 Location` parsing, and dropped duplicate 3-callback HTML scraping from `pre-private-check` (`cron-oauth-probe.ts` already owns it).
3. **Hardened `cron-github-app-drift-guard.ts` & Observability:** Added `null`-element guards, digit-only `x-ratelimit-remaining` + control-char stripping, case-insensitive `Link` matching, `errorCarriesLeak` rethrows on all 3 `probeDriftGuard` catches, truthful Sentry alert routing (`cron-monitor-failure` / `ops-email-delivery-failure`), canonical `hr-observability-layer-citation` tags, and `--connect-timeout 5 --max-time 10` on `discoverability_test.command`.
4. **Enumerated full 20-file test impact & strengthened Guard Contract:** Listed every impacted Vitest suite (including `github-url.test.ts` and `kb-sync-list-pull-requests.test.ts`), added fake-timer guidance for `ops-bindings.test.ts`, pinned exact 4-manifest registration + non-default `floor` ms (`!= 1734`) for `scripts/restrict-ops-github-app.test.sh`, and added must-PASS + `verify-private` + `errorCarriesLeak` mutation rows.

### New Considerations Discovered
- Live `soleur-ai` (`id=3261325`, `client_id=Iv23li9p88M5ZxYv1b7V`) is currently **PUBLIC** (`GET /apps/soleur-ai` HTTP `200`), has external installations alongside `jikig-ai` (`145963795`), and still backs external user GitHub OAuth sign-in (`Supabase Auth` + `/api/auth/github-resolve`). Flipping `soleur-ai` to Private before decoupling OAuth onto `soleur-customer` (`public: true`, `Iv23lifGzTlhd7BKUF8c`) would lock out every external Design Partner.
- Neither live `soleur-ai` nor `soleur-customer` emits `"emails"` in REST `GET /app` `.permissions` — Account email read permission is verified and matched in live `soleur-customer` settings during O1 cutover rather than added to `github-app-customer-manifest.json` `default_permissions`.
- `apps/web-platform/scripts/spike/reproduce-gh-403.ts` is an uncensused local diagnostic spike that iterates ops installations; Phase 1 gates its loop to `OPS_ALLOWED_ACCOUNT_IDS`.

## Overview

Restrict direct external installations of the privileged internal ops GitHub App (`soleur-ai`, App ID `3261325`) while preserving internal operations workflows and external user GitHub authentication, keeping the least-privilege customer GitHub App (`soleur-customer`, App ID `6267529`) binding intact with zero cross-App credential fallback, and keeping all public repository artifacts strictly neutral.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; next_bundled_docs=present)

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues & PRs verified live:** `#14428` (`OPEN`, milestone `Phase 4: Validate + Scale`, labels `domain/engineering`, `priority/p1-high`, `type/security`) and `#13980` (`OPEN`). Sibling Wave 3B issues checked: `#14422`, `#14425`, `#14429` are `CLOSED`; `#14426`, `#14427`, `#14430` are `OPEN`. Collision pre-check (`collision-precheck.sh 14428`) found only draft PR `#14576`, which is this branch (`feat-one-shot-14428-restrict-ops-app-installs`).
- **ADR corpus verified:** `knowledge-base/engineering/architecture/decisions/ADR-350-dual-github-app-ops-vs-customer-repos.md` (including `Amendment 2026-12-17` and `Amendment 2026-12-21`) governs the strict 2-App boundary (`ops` vs `customer`) and explicitly rejects adding a 3rd GitHub App.
- **Live read-only probes of `soleur-ai` (2026-12-23):**
  1. **Visibility:** `apps/web-platform/infra/github-app-manifest.json` declares `"public": false`, but live `soleur-ai` (`id=3261325`, owner `jikig-ai`) is **currently PUBLIC ("Any account")**: unauthenticated `GET https://api.github.com/apps/soleur-ai` returned HTTP `200` (private Apps return HTTP `404`), and `https://github.com/apps/soleur-ai/installations/new` returned `302` to login. Authenticated `GET /app` (ops App JWT) returns keys `['client_id', 'created_at', 'description', 'events', 'external_url', 'html_url', 'id', 'installations_count', 'name', 'node_id', 'owner', 'permissions', 'slug', 'updated_at']` — GitHub's `GET /app` response carries **no `public` boolean field**, so unauthenticated `GET /apps/soleur-ai` (`404` vs `200`) is the only REST visibility probe.
  2. **Installation scope:** Authenticated `GET /app/installations?per_page=100` (not paginated) confirmed the owning org (`jikig-ai`, account ID `145963795`) installation is present AND external (non-`jikig-ai`) installations currently exist. Per GitHub documentation, a public App cannot be switched to Private ("Only on this account") until all external installations are removed (`DELETE /app/installations/{installation_id}` via App JWT returns `204`).
  3. **Critical OAuth coupling discovered:** Live `GET https://api.soleur.ai/auth/v1/authorize?provider=github` returns HTTP `302` with `Location: https://github.com/login/oauth/authorize?client_id=Iv23li9p88M5ZxYv1b7V&redirect_uri=https%3A%2F%2Fapi.soleur.ai%2Fauth%2Fv1%2Fcallback...`, and Doppler `soleur/prd` sets both `GITHUB_CLIENT_ID` and `OAUTH_PROBE_GITHUB_CLIENT_ID` to `Iv23li9p88M5ZxYv1b7V` (`soleur-ai`'s `client_id`). Per GitHub documentation, when an org-owned App is switched to Private ("Only on this account"), **only members of the owning organization can authorize it**. Flipping `soleur-ai` to Private before migrating user OAuth off `soleur-ai` would lock every external user and Design Partner out of GitHub sign-in and `/api/auth/github-resolve`.
  4. **Live App permissions verified:** Public `GET /apps/soleur-ai` and `GET /apps/soleur-customer` show neither App emits an `"emails"` key in REST `.permissions` (user/account permissions are configured in GitHub App settings under **Account permissions -> Email addresses: Read-only** and are not mirrored in `GET /app` `.permissions`). Therefore `"emails"` must NOT be added to `github-app-customer-manifest.json` `default_permissions` (which would cause `permission_drift` on `GET /app`); instead, O1 cutover matches `soleur-ai`'s Account email permission on `soleur-customer` and verifies a live private-email GitHub login before switching `soleur-ai` to Private.
  5. **Browser/UI automation check (`hr-never-label-any-step-as-manual-without`):** Playwright `browser_navigate` + `browser_snapshot` against `https://github.com/organizations/jikig-ai/settings/apps/soleur-ai/advanced` landed on GitHub's **Confirm access (sudo mode)** 2FA/passkey verification gate (`playwright-attempt: navigated https://github.com/organizations/jikig-ai/settings/apps/soleur-ai/advanced; reached GitHub sudo-mode 2FA/passkey verification gate; credential/2FA entry is operator-only and GitHub exposes no REST API for App visibility or callback URLs`). Conversely, Supabase Auth GitHub provider updates ARE automatable via `SUPABASE_ACCESS_TOKEN` + `PATCH https://api.supabase.com/v1/projects/ifsccnjhymdmidffkzhl/config/auth` in `apps/web-platform/supabase/scripts/configure-auth.sh`.

### Property List & Cut List (Phase 0.6b)

**Property List (discrete observable outcomes):**
- **P1 (Live visibility & OAuth coupling verified read-only):** Live `soleur-ai` visibility, external-install presence, and OAuth `client_id` coupling are verified empirically without assuming manifest truth.
- **P2 (Runtime fail-closed ops isolation):** Every ops token minter (`generateInstallationToken("ops", ...)`, `mintScopedInstallationToken("ops", ...)`, `createGitHubAppClient("ops", ...)`, `createProbeOctokit`) and ops discovery/ownership/reachability helper (`installationEligible`, `findInstallationForLoginDetailed`, `verifyInstallationOwnership`, `checkCallerCanCreateRepoUnder`, `findRepoInstallation`, `resolveOwningInstallationForRepoDetailed`) refuses any installation outside `OPS_ALLOWED_ACCOUNT_IDS = [145963795]`, strictly disjoint from `DOGFOOD_ACCOUNT_IDS` and with zero cross-App fallback.
- **P3 (Continuous unsuppressible drift detection):** `cron-github-app-drift-guard.ts` continuously detects ops external installations (`ops_external_installation`, neutral detail, before per-install manifest diff so external IDs never leak into public issues), ops public visibility (`ops_app_public` / `ops_visibility_probe_failed` via unauthenticated `GET /apps/soleur-ai`), and `ops_slug_mismatch`, immune to `MANIFEST_DRIFT_SUPPRESS_UNTIL`.
- **P4 (Zero-downtime OAuth decoupling onto `soleur-customer`):** User OAuth (`Supabase Auth GitHub provider`, `/api/auth/github-resolve`, `OAUTH_PROBE_GITHUB_CLIENT_ID`) is prepared to move cleanly onto `soleur-customer` (`public: true`, `Iv23lifGzTlhd7BKUF8c`, least-privilege): 3 canonical `callback_urls` moved to `github-app-customer-manifest.json`, `OAUTH_PROBE_GITHUB_CLIENT_ID` drift check moved to `probeCustomerDriftGuard`, `cron-oauth-probe.ts` triage copy updated, and `--github-oauth-only` mode added to `apps/web-platform/supabase/scripts/configure-auth.sh`.
- **P5 (Safe staged live cutover & verification):** Dedicated Tier-B `scripts/restrict-ops-github-app.sh` provides `--stage audit`, `--stage prune-external [--apply]` (refusing any deletion of `145963795`), `--stage pre-private-check` (fail-closed gate proving OAuth is decoupled and external installs are gone before Make-private), and `--stage verify-private` (proving `GET /apps/soleur-ai` === `404`, owning org installed, zero external installs, OAuth decoupled).
- **P6 (Strict neutrality & unchanged boundaries):** Zero historical binding counts, private binding identifiers, or non-public repo names in committed files, PR text, runtime telemetry, script stdout/stderr, or drift-guard issue bodies; `DOGFOOD_ACCOUNT_IDS`, `docs/legal/*`, `knowledge-base/legal/*`, and `P-4` remain untouched.

**Cut List (mechanisms cut before design / during deepen pass):**
- *New 3rd dedicated GitHub OAuth App* -> P4 -> cut: `soleur-customer` (`public: true`, `Iv23...`) already exists under ADR-350's 2-App budget, satisfies `verify-required-secrets.sh`'s `^Iv23[A-Za-z0-9]{16}$` validator, and is already audited via App-JWT `GET /app`.
- *Env-flag gating (`OPS_APP_PRIVATE_ENFORCED`) or dual-accept `OAUTH_PROBE_GITHUB_CLIENT_ID` transition logic in `cron-github-app-drift-guard.ts`* -> P3/P4 -> cut: CTO T3 ruled always-on unsuppressible posture checks and clean move of `OAUTH_PROBE_GITHUB_CLIENT_ID` to `probeCustomerDriftGuard` so no follow-up flag-retirement PR is needed.
- *Adding `"emails": "read"` to `github-app-customer-manifest.json` `default_permissions`* -> P4 -> cut: live `GET /apps/soleur-ai` and `GET /apps/soleur-customer` confirm GitHub does not emit account-level `emails` in REST `.permissions`; adding it to the manifest would cause false `permission_drift` failures in `cron-github-app-drift-guard.ts`.
- *Tmpfs `$CURL_CFG` file and split bash/Python authenticated transport in `scripts/restrict-ops-github-app.sh`* -> P5 -> cut during deepen pass: `scripts/lib/bearer-curl.sh` (`bc_curl`, ADR-280) already delivers Bearer headers via stdin `--config -` with 13 `env -u` scrubs and zero temp config file.
- *Duplicate 3-callback GitHub authorize HTML scraper inside `scripts/restrict-ops-github-app.sh --stage pre-private-check`* -> P4/P5 -> cut during deepen pass: `cron-oauth-probe.ts` + `oauth-probe-sentinels.ts` already own the 3-callback HTML body-grep + E2E check and are mandated green in O1 step 2 and CPO Condition #1; removing the duplicate scraper also eliminates redirect-following HTTP client complexity in the Tier-B script.
- *Adding new C4 elements/edges* -> architecture documentation -> cut: `api -> github`, `github -> api`, and `auth -> supabase` already model the topology; only the `ADR-350` prose on `model.c4` (`api -> github` edge) + `model.likec4.json` regeneration is needed.
- *New webhook-drop route changes on `/api/webhooks/github`* -> P2 -> cut: `apps/web-platform/app/api/webhooks/github/route.ts` already verifies HMAC and drops every ops delivery without payload parsing, DB, or Inngest work.
- *Extending `scripts/bootstrap-customer-github-app.sh` with ops stages* -> P5 -> cut: CTO T4 ruled a dedicated `scripts/restrict-ops-github-app.sh` to preserve ADR-350 ops/customer credential-plane isolation.

### Relevant Codebase Files & Symbols

- **Ops mint & Octokit callers (`apps/web-platform/`):**
  - `generateInstallationToken("ops", ...)`: `server/inngest/functions/_cron-shared.ts › mintInstallationToken()`, `server/inngest/functions/oneshot-gdpr-gate-50d-eval.ts › oneshotGdprGate50dEvalHandler()`, `server/watchdog-dispatch-clock.ts › makeDefaultMint()`.
  - `mintScopedInstallationToken("ops", ...)` / `createGitHubAppClient("ops", ...)`: 0 production callers (`server/github-app.ts` and `server/github/app-client.ts` still expose `"ops"` arm and enforce `assertOpsInstallationAllowed`).
  - `getAppSlug("ops")`: `server/inngest/functions/cron-community-monitor.ts › cronCommunityMonitorHandler()`.
  - `createProbeOctokit`: `server/github/probe-octokit.ts` (**9** callers under `server/inngest/functions/*`: `_cron-shared.ts`, `cron-bug-fixer.ts`, `cron-community-monitor.ts`, `cron-content-generator.ts`, `cron-github-app-drift-guard.ts`, `cron-kb-template-health.ts`, `cron-oauth-probe.ts`, `cron-stale-deferred-scope-outs.ts`, `oneshot-gdpr-gate-50d-eval.ts`); already fetches `GET /repos/{PROBE_ISSUE_OWNER}/{PROBE_ISSUE_REPO}/installation` returning `id`, `account.id`, and `suspended_at`.
  - `createAppJwtOctokit`: `server/github/probe-octokit.ts`, `server/inngest/functions/cron-github-app-drift-guard.ts`, `server/watchdog-dispatch-clock.ts` (the 10th entry in `PROBE_OCTOKIT_CALLERS`).
  - Local diagnostic spike: `apps/web-platform/scripts/spike/reproduce-gh-403.ts` (uncensused by `github-app-kind-isolation.test.ts`; gated to `145963795` in Phase 1).
- **OAuth & probe consumers:**
  - `apps/web-platform/app/api/auth/github-resolve/route.ts` & `callback/route.ts` (`GITHUB_CLIENT_ID`, `GITHUB_CLIENT_SECRET`; revokes access token after `GET /user`).
  - `apps/web-platform/supabase/scripts/configure-auth.sh` (`configure_provider "github"`, stdin-bearer `mgmt_curl`, `PROJECT_REF` pin to `ifsccnjhymdmidffkzhl|mlwiodleouzwniehynfz`).
  - `apps/web-platform/server/inngest/functions/cron-oauth-probe.ts › buildIssueBody()` (currently hardcodes `soleur-ai` / `Iv23li9p88M5ZxYv1b7V`).
  - `apps/web-platform/scripts/verify-required-secrets.sh` (`GITHUB_CLIENT_ID_RE='^Iv23[A-Za-z0-9]{16}$'`, matches `soleur-customer` `Iv23lifGzTlhd7BKUF8c`).
- **Drift guard, egress/isolation censuses & tests:**
  - `apps/web-platform/server/inngest/functions/cron-github-app-drift-guard.ts` (`probeDriftGuard`, `probeCustomerDriftGuard`, `cronGithubAppDriftGuardHandler`, `readDriftCheck`, `assertNoLeak`, `errorCarriesLeak`, `readSuppression`).
  - `apps/web-platform/test/github-url.test.ts` (`GUARDED_FILES` requires `["server/github/ops-bindings.ts", 1]`; keep `cron-github-app-drift-guard.ts` in `MINT_BUT_OTHER_LANE_FILES`).
  - `apps/web-platform/test/github-app-kind-isolation.test.ts` (`RAW_JWT_OR_CREDS_CALLERS` requires `"server/github/ops-bindings.ts"`).
  - `scripts/lib/bearer-curl.sh` (`bc_curl`, ADR-280).
- **Test registration surfaces for top-level `scripts/*.test.sh`:**
  - `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh` (checked by `scripts/lint-orphan-test-suites.sh`), `scripts/suite-shard-legs.tsv`, `scripts/suite-durations.tsv` (checked by `plugins/soleur/test/scripts-shard-totality.test.sh`; default weight `1734` — use honest non-default `floor` ms, e.g. measured or `1740`).
- **Next.js / React versions (`apps/web-platform/package.json`):** `next: ~16.4.6`, `react: ^19.1.0`; App Router (`apps/web-platform/app/`); zero UI routes, pages, or Client Components are created or modified.

### Institutional Learnings Applied

- `2026-05-04-github-app-callback-url-three-entries.md`: All 3 canonical callback URLs (including canonical `*.supabase.co/auth/v1/callback`) must migrate together to `soleur-customer`; authorize probes must body-grep because both valid and invalid `redirect_uri` return HTTP `200`.
- `2026-12-16-github-app-customer-manifest-public-and-org-conversion.md`: Ops App uses `"public": false`; Customer App stays `"public": true` with fail-closed application binding.
- `2026-05-28-github-app-jwt-exp-at-600s-ceiling-causes-intermittent-401.md` & `2026-05-05-workflow-jwt-mint-silent-failure-traps.md`: App-JWT uses `iat = now - 60`, `exp = now + 540`, `b64url` stripping `=\n`, stdin Bearer header (`bc_curl`), bounded 401-only retry.
- `2026-09-24-changing-a-step-return-shape-strands-in-flight-runs-and-a-boundary-redaction-blinds-the-detector.md` & `2026-09-24-a-thrown-error-loses-its-status-at-the-inngest-step-boundary-so-return-the-verdict.md`: Preserve `step.run` return shapes for in-flight replay compatibility; classify all errors and leaks (`errorCarriesLeak`) inside the step while live.
- `2026-08-06-my-compliance-pr-breached-its-own-undertaking-and-every-gate-was-green.md` & `2026-09-23-a-correction-pr-carried-its-retired-wording-in-its-own-commit-body.md`: Keep committed diffs, issue bodies, script stdout/stderr, and commit messages strictly neutral.
- `2026-12-21-null-repo-binding-bypass-and-review-round-hardening.md`: Pass plain `{ name, message }` to `reportSilentFallback` without preceding `logger.error({ err })`; pre-filter source text in census tests.
- `2026-06-15-api-403-triggers-browser-not-operator-only.md`: Playwright probe completed before classifying GitHub sudo-mode 2FA UI steps as operator-only; Supabase Auth OAuth update automated via `SUPABASE_ACCESS_TOKEN`.

### External Documentation Verified

- GitHub Docs — *Making a GitHub App public or private* (verified 2026-12-23): private org-owned Apps restrict both installation and user authorization strictly to owning-org members; no REST API exists to toggle visibility; public Apps cannot be made private while installed on external accounts.
- GitHub REST API — `GET /apps/{app_slug}` returns `404` unauthenticated for private Apps and `200` for public Apps; `GET /app` (JWT) omits `public`; `DELETE /app/installations/{installation_id}` (JWT) uninstalls an installation (`204 No Content`).

### Related Issues & PRs

- `#14428` (target issue, `OPEN`), `#13980` (Segment B ICP & MVP epic, `OPEN`), `#14422` (PR `#14517`, `CLOSED`), `#14318` (open ops drift-guard issue), `#14487` (open customer drift-guard issue), Draft PR `#14576` (this branch).

## Problem Statement

Live read-only verification on `2026-12-23` established three facts:
1. Although `apps/web-platform/infra/github-app-manifest.json` declares `"public": false`, live `soleur-ai` (`id=3261325`, holding `administration: write`, `secrets: write`, `pages: write`) is publicly installable (`GET https://api.github.com/apps/soleur-ai` returns HTTP `200` unauthenticated) and currently holds external non-owning-org installations alongside `jikig-ai` (`145963795`).
2. Runtime ops token minters (`server/github-app.ts`, `server/github/app-client.ts`, `server/github/probe-octokit.ts`) and `cron-github-app-drift-guard.ts` currently perform zero account-ownership or visibility enforcement on `kind === "ops"`.
3. Live user GitHub OAuth sign-in (`https://api.soleur.ai/auth/v1/authorize?provider=github` and `/api/auth/github-resolve`) still uses `soleur-ai`'s `client_id` (`Iv23li9p88M5ZxYv1b7V`). Switching `soleur-ai` to Private before decoupling user OAuth onto least-privilege `soleur-customer` (`public: true`, `Iv23lifGzTlhd7BKUF8c`) would block every non-`jikig-ai` founder from signing in via GitHub.

## Proposed Solution & Technical Approach

All five technical forks were ruled by the CTO agent (`decision-challenges.md` T1–T5), legal boundaries confirmed by CLO (`L1`–`L2`), and worst-user-outcome conditions approved by CPO (`APPROVED WITH CONDITIONS`).

### Attack Surface Enumeration

Every path that can install, discover, mint tokens for, or observe the privileged ops GitHub App (`soleur-ai`):
1. **Direct external installation on GitHub (`https://github.com/apps/soleur-ai/installations/new`):** Currently open because `soleur-ai` is Public. Mitigated at platform layer by live cutover O1 (OAuth migration onto `soleur-customer` -> external install prune via `scripts/restrict-ops-github-app.sh --stage prune-external --apply` -> `--stage pre-private-check` -> GitHub sudo-mode **Make private** -> `--stage verify-private`), and continuously monitored by unsuppressible `ops_app_public` and `ops_external_installation` drift-guard checks.
2. **Ops installation-token minting (`server/github-app.ts › generateInstallationToken("ops", ...)`, `mintScopedInstallationToken("ops", ...)`, `server/github/app-client.ts › createGitHubAppClient("ops", ...)`, `server/github/probe-octokit.ts › createProbeOctokit()`):** Currently unguarded on `kind === "ops"`. Mitigated immediately on deploy by `assertOpsInstallationAllowed(installationId)` (`OPS_ALLOWED_ACCOUNT_IDS = [145963795]`, suspended installations refused, strict `parsed.data.id === installationId` pin) executed BEFORE any `tokenCache` read or `/access_tokens` POST, plus inline `id` + `account.id` + `suspended_at` validation inside `createProbeOctokit()`.
3. **Ops installation discovery, reachability & ownership verification (`server/github-app.ts › installationEligible()`, `findInstallationForLoginDetailed()`, `verifyInstallationOwnership()`, `checkCallerCanCreateRepoUnder()`, `findRepoInstallation()`, `server/reachable-installations.ts › resolveOwningInstallationForRepoDetailed()`):** Mitigated by enforcing `isAllowedOpsInstallationAccount` + `suspended_at == null` across all six helpers, disabling `ineligiblePersonalId` fallback for `kind === "ops"`, and using shared `isInstallationBindingRefusalError(err)` across every catch block.
4. **Local diagnostic spike (`apps/web-platform/scripts/spike/reproduce-gh-403.ts`):** Uncensused script iterating `/app/installations`; gated to `145963795` in Phase 1.
5. **Ops webhook ingress (`app/api/webhooks/github/route.ts`):** Already verifies `GITHUB_APP_WEBHOOK_SECRET` HMAC-SHA256 and drops every delivery with zero payload parsing, DB writes, or Inngest dispatch. Checked and retained as-is (safe).
6. **Customer App binding & credential isolation (`server/github/app-private-key.ts`, `server/github/customer-bindings.ts`, `app/api/webhooks/github-customer/route.ts`):** Untouched (`DOGFOOD_ACCOUNT_IDS` unchanged; `OPS_ALLOWED_ACCOUNT_IDS` isolated in `server/github/ops-bindings.ts`; zero cross-App credential fallback).
7. **Public-repo disclosure surface (`cron-github-app-drift-guard.ts` issue bodies, `scripts/restrict-ops-github-app.sh` stdout/stderr, `ops-bindings.ts` telemetry, committed files):** Mitigated by running `ops_external_installation` BEFORE per-installation manifest diff (so external `installation_id`s never reach `routeDiffResult`), restricting per-installation diff strictly to allowed ops accounts, omitting `installationId` from `ops-bindings.ts` Sentry `extra` and `OpsInstallationNotAllowedError.message`, emitting strictly static neutral prose and boolean/enum status lines (zero counts, zero external IDs/logins/repo names), and preserving `assertNoLeak` + `errorCarriesLeak` across all `probeDriftGuard` catch paths.
8. **External user OAuth availability during restriction (`Supabase Auth`, `/api/auth/github-resolve`, `cron-oauth-probe.ts`):** Mitigated by migrating user OAuth onto `soleur-customer` (`public: true`) with all 3 canonical callback URLs and matching Account email permission, automated Supabase PATCH via `configure-auth.sh --github-oauth-only`, live `cron-oauth-probe` verification, and fail-closed `scripts/restrict-ops-github-app.sh --stage pre-private-check` before **Make private**.

### Precedent-Diff Gate (§4.4): `server/github/customer-bindings.ts` vs Planned `server/github/ops-bindings.ts`

| Dimension | Precedent (`server/github/customer-bindings.ts`) | Planned (`server/github/ops-bindings.ts`) | Disposition |
|---|---|---|---|
| Allowlist constant | `DOGFOOD_ACCOUNT_IDS = [145963795] as const` + Gate-A split-record `committed ∩ doppler` | `OPS_ALLOWED_ACCOUNT_IDS = [145963795] as const` (static, strictly disjoint, zero env/JSON merge) | Intentional (ADR-350 / `#14428`: owning-org only) |
| Account predicate | `DOGFOOD_ACCOUNT_IDS.some((id) => id === accountId)` | `Number.isSafeInteger(accountId) && accountId > 0 && OPS_ALLOWED_ACCOUNT_IDS.some((id) => id === accountId)` | Parity (avoids `TS2345` on `readonly [145963795].includes`) |
| State union & TTLs | `"bound" \| "unbound" \| "unknown"`; 10m / 60s / uncached; sync `inFlight.set` + identity-checked `.delete` | `OpsBindingState = "allowed" \| "disallowed" \| "unknown"`; `ALLOWED_TTL_MS = 10m` / `DISALLOWED_TTL_MS = 60s` / uncached; same `inFlight` coalescing | Parity (exported type + TSDoc) |
| `createAppJwt` vs `try/catch` | `createAppJwt("customer")` outside fetch `try/catch` (propagates `AppCredentialsMissingError`) | `createAppJwt("ops")` **outside** fetch `try/catch` inside retry loop (never retried or swallowed) | Parity (preserves missing-env fail-loud) |
| Transient retry | Single 5s attempt (0 retries) | Up to `MAX_RETRIES` (2) via `../github-retry` (`isRetryable`, `delay`, `OPS_BINDING_RETRY_BASE_MS = 500` -> `500ms`/`1000ms`, 16.5s worst-case bound) on `401` (fresh JWT), `5xx`, or retryable network error; fresh `AbortSignal.timeout(5_000)` per attempt; body drained (`// review: swallowed`); `404` -> `"disallowed"` (no retry); `403`/`3xx`/`429` -> `"unknown"` (no retry) | Intentional (protects hourly ops crons from transient 401/5xx) |
| Egress pin & census | `githubEgressUrl(..., "github-app")`, `redirect: "manual"`, in `github-url.test.ts` (`GUARDED_FILES`) + `github-app-kind-isolation.test.ts` (`RAW_JWT_OR_CREDS_CALLERS`) | Identical egress pin + registered in BOTH `github-url.test.ts` (`["server/github/ops-bindings.ts", 1]`) AND `github-app-kind-isolation.test.ts` | Parity |
| Error & telemetry neutrality | `InstallationNotBoundError(id)` & `extra: { installationId, state }` | `OpsInstallationNotAllowedError` (`code = "ops_installation_not_allowed"`, static neutral message) & internal `classifyOpsInstallation` returning `{ state, reason }`; `reportSilentFallback` `tags`/`extra: { state, reason }` strictly **omitting** `installationId` | Intentional (CLO L2 neutrality) |
| Telemetry dedup | Process-lifetime `Set<number>` | State-keyed `Set<string>` (`${installationId}:${state}`), clearing `:unknown` & `:disallowed` on `"allowed"` | Intentional (prevents transient unknown from blinding future disallowed alert) |

### Implementation Phases

#### Phase 1: Runtime Ops-App Installation Allowlist Guard (T2 + Deepen Findings)
1. **Extend `apps/web-platform/server/github/installation-errors.ts`:**
   - Add `OpsInstallationNotAllowedError` (`readonly code = "ops_installation_not_allowed" as const`, static neutral message `"Ops GitHub App installation is not allowed"`, zero IDs/logins), `isOpsInstallationNotAllowedError(err)`, and shared `isInstallationBindingRefusalError(err)` returning `isInstallationNotBoundError(err) || isOpsInstallationNotAllowedError(err)`.
2. **Create `apps/web-platform/server/github/ops-bindings.ts`:**
   - Export `OPS_ALLOWED_ACCOUNT_IDS = [145963795] as const` (strictly disjoint from `DOGFOOD_ACCOUNT_IDS`; inline comment cross-referencing `server/github/soleur-repo-owner.ts › getSoleurRepoOwner()` / ADR-340 noting any `SOLEUR_REPO_OWNER` flip requires updating `OPS_ALLOWED_ACCOUNT_IDS` first).
   - Export `type OpsBindingState = "allowed" | "disallowed" | "unknown"`, `isAllowedOpsInstallationAccount(accountId: number): boolean` (`Number.isSafeInteger(accountId) && accountId > 0 && OPS_ALLOWED_ACCOUNT_IDS.some((id) => id === accountId)`), `isOpsInstallationAllowed(installationId: number): Promise<OpsBindingState>`, `assertOpsInstallationAllowed(installationId: number): Promise<void>`, and `_resetOpsBindingStateForTesting()`.
   - Implement internal `classifyOpsInstallation(installationId)` returning `Promise<{ state: OpsBindingState; reason: OpsBindingReason }>` using strict Zod `safePositiveInt` (`id` and `account.id`, `parsed.data.id === installationId`, `account !== null`, `suspended_at: z.string().nullable().optional()`), `githubEgressUrl(\`https://api.github.com/app/installations/${installationId}\`, "github-app")`, `redirect: "manual"`, `ALLOWED_TTL_MS = 10 * 60 * 1000`, `DISALLOWED_TTL_MS = 60 * 1000`, uncached `"unknown"`, synchronous `inFlight.set` before `await`, `createAppJwt("ops")` **outside** the fetch `try/catch` inside the retry loop (`MAX_RETRIES`, `isRetryable`, `delay` imported from `../github-retry`; `OPS_BINDING_RETRY_BASE_MS = 500`, 16.5s worst-case bound documented inline; fresh `AbortSignal.timeout(5_000)` per attempt; body drained with `// review: swallowed`).
   - State-keyed dedup `Set<string>` (`${installationId}:${state}`), deleting `:unknown` and `:disallowed` on `"allowed"`; emit plain `{ name, message }` via `reportSilentFallback` (`feature: "github-app"`, `op: "ops-installation-binding"`, `tags: { state, reason }`, `extra: { state, reason }` — strictly omitting `installationId` and zero preceding `logger.error({ err })`).
3. **Wire all ops chokepoints & helpers (exhaustive `switch (kind)` on `AppKind`):**
   - `apps/web-platform/server/github-app.ts`:
     - Add local exhaustive helper `assertInstallationKindAllowed(kind: AppKind, installationId: number): Promise<void>` (`"customer"` -> `assertCustomerInstallationBound`, `"ops"` -> `assertOpsInstallationAllowed`, `default: never`) and shared `awaitWithSignal(promise, signal)` (preserving `promise.catch(() => {})` + `removeEventListener` in `finally`).
     - `installationEligible()`: exhaustive `switch (kind)`; `"ops"` requires `typeof accountId === "number" && isAllowedOpsInstallationAccount(accountId) && installation.suspended_at == null`.
     - `findInstallationForLoginDetailed()`: exhaustive `switch (kind)`; `"ops"` checks `isAllowedOpsInstallationAccount(data.account.id) && data.suspended_at == null` and NEVER sets `ineligiblePersonalId`.
     - `verifyInstallationOwnership()`: call `await assertInstallationKindAllowed(kind, installationId)` upfront; switch **all 7** `isInstallationNotBoundError(err)` checks across `github-app.ts` (`verifyInstallationOwnership` ×2, `checkCallerRepoWriteAccess` ×2, `checkCallerCanCreateRepoUnder` ×2, `checkRepoAccess` ×1) to `isInstallationBindingRefusalError(err)`.
     - `checkCallerCanCreateRepoUnder()`: call `if (kind === "ops") await assertOpsInstallationAllowed(installationId);` upfront before the `account.type === "User"` early return.
     - `findRepoInstallation()`: parse `account.id` (`z.int().positive()`) in `RepoInstallationLookupSchema` and treat disallowed/suspended `"ops"` installations as `{ status: "not-found" }`.
     - `generateInstallationToken()`: race `assertInstallationKindAllowed(kind, installationId)` via `awaitWithSignal` BEFORE `tokenCache.get(cacheKey)`.
     - `mintScopedInstallationToken()`: call `await assertInstallationKindAllowed(kind, installationId)` BEFORE `/access_tokens` POST.
   - `apps/web-platform/server/reachable-installations.ts`: add `"ops"` arm calling `assertOpsInstallationAllowed(lookup.installationId)` in `resolveOwningInstallationForRepoDetailed()` and switch all 4 `isInstallationNotBoundError` checks to `isInstallationBindingRefusalError`.
   - `apps/web-platform/server/github/app-client.ts › createGitHubAppClient()`: exhaustive `switch (kind)` calling `assertCustomerInstallationBound` / `assertOpsInstallationAllowed` BEFORE `appCredentials(kind)` / `app.getInstallationOctokit(installationId)`.
   - `apps/web-platform/server/github/probe-octokit.ts › createProbeOctokit()`: validate `Number.isSafeInteger(installation?.id) && installation.id > 0 && typeof installation.account?.id === "number" && isAllowedOpsInstallationAccount(installation.account.id) && installation.suspended_at == null` inline BEFORE `app.getInstallationOctokit(installation.id)`; throw `OpsInstallationNotAllowedError` (non-401, non-retryable -> aborts on attempt 1).
   - `apps/web-platform/scripts/spike/reproduce-gh-403.ts`: gate its installation loop strictly to `account?.id === 145963795`.
4. **Update censuses & ops-mint unit tests:**
   - Add `["server/github/ops-bindings.ts", 1]` to `GUARDED_FILES` in `apps/web-platform/test/github-url.test.ts` (keep `cron-github-app-drift-guard.ts` in `MINT_BUT_OTHER_LANE_FILES`).
   - Add `"server/github/ops-bindings.ts"` to `RAW_JWT_OR_CREDS_CALLERS` in `apps/web-platform/test/github-app-kind-isolation.test.ts`, reset `_resetOpsBindingStateForTesting()`, update the 3-call -> 4-call token-cache isolation test, and add `T10b` covering all 4 ops mint chokepoints (`expect(opsMints).toHaveLength(4)`).
   - Create `apps/web-platform/test/server/github/ops-bindings.test.ts` using fake timers (`vi.useFakeTimers()`) for 500ms/1000ms retry backoff and 60s/10m TTLs (zero real sleeps).
   - Update all impacted existing ops-mint unit test suites (keeping real unmocked `ops-bindings.ts` in `ops-bindings.test.ts`, `github-app-kind-isolation.test.ts`, `github-app-verify-installation-ownership.test.ts`, `github-app-find-installation.test.ts`, `probe-octokit-retry.test.ts`, and `app-client.test.ts`; updating fixtures across the remaining legacy suites including `kb-sync-list-pull-requests.test.ts`).

#### Phase 2: Unsuppressible Ops Posture Checks & OAuth Client-ID Decoupling in Drift-Guard (T3 + CLO L2 + Deepen Findings)
1. **Update `apps/web-platform/server/inngest/functions/cron-github-app-drift-guard.ts`:**
   - **Update `probeDriftGuard()` precedence (first-failure-wins, preserving `{ result: DriftResult; leakDetected: boolean }` step shape for `#8726`):**
     1. Env guards: `missing_app_id`, `app_id_not_numeric`, `missing_private_key` (remove `missing_expected_client_id` from ops).
     2. `GET /app` (App JWT, with `if (err instanceof LeakDetectedError || errorCarriesLeak(err)) throw err;` in `catch`) -> `github_app_401`, `github_api_http`, `github_api_network`, `github_api_invalid_json`, `github_api_missing_fields` (requires `actualId`), `app_id_mismatch` (`ci/auth-broken`).
     3. `ops_slug_mismatch` (`ci/auth-broken`, unsuppressible): require `appData.slug === APP_SLUG_LITERAL.ops`; sanitize & bound (`<= 64` chars, control chars stripped) `actualSlug` in `failureDetail`.
     4. Single `GET /app/installations?per_page=100` (with `errorCarriesLeak` rethrow in `catch`) -> `installation_api_http`, `installation_list_shape_unparseable` (non-array).
     5. **`ops_external_installation` (`ci/auth-broken`, unsuppressible, runs BEFORE `installation_list_truncated`, BEFORE `readSuppression`, and BEFORE any manifest diff):** scan ALL elements first — guard `typeof install === "object" && install !== null`; track malformed items separately so an external install (`account.id` valid integer && `!isAllowedOpsInstallationAccount(account.id)`) always escalates to `ops_external_installation` (`ci/auth-broken`) ahead of a malformed sibling (`installation_list_shape_unparseable`, `ci/guard-broken`). Emit static neutral `failureDetail` (`"Privileged ops GitHub App has one or more installations outside the owning ops account; run scripts/restrict-ops-github-app.sh --stage audit and prune external installations."`) — zero IDs/logins/counts.
     6. `installation_list_truncated` (`ci/guard-broken`, matching `Link` `next` relation case-insensitively: `/(?:^|;)\s*rel\s*=\s*(?:"[^"]*\bnext\b[^"]*"|next(?:\s*;|\s*$))/i`).
     7. **Unauthenticated visibility probe (unsuppressible):** `withGithubRetry(() => fetch(githubEgressUrl(\`https://api.github.com/apps/${APP_SLUG_LITERAL.ops}\`, "cron-github-app-drift-guard"), { method: "GET", redirect: "manual", headers: { Accept: "application/vnd.github+json", "X-GitHub-Api-Version": "2022-11-28", "User-Agent": "soleur-drift-guard/1.0" }, signal: AbortSignal.timeout(10_000) }))` (instantiate `AbortSignal.timeout` inside retry callback; `errorCarriesLeak` rethrow in `catch`; drain body via `await res.body?.cancel().catch(() => { /* review: swallowed */ })` on every status; document inline that `withGithubRetry` retries thrown network errors and shares the 60 req/hr unauth IP budget):
        - `404` -> private (pass).
        - `200` -> `makeFailure("ops_app_public", "Ops GitHub App visibility probe returned HTTP 200 (public); expected HTTP 404 (private).", "ci/auth-broken")`.
        - Any other status or network error -> `makeFailure("ops_visibility_probe_failed", ..., "ci/guard-broken")` (numeric status + digit-only `/^\d+$/` `x-ratelimit-remaining` or `"unknown"`, or `redactedError(err)` with `/[\x00-\x1f\x7f\u2028\u2029]/g` stripped; never response body).
     8. `readSuppression(new Date())` + `assertNoLeak("suppress-warning", ...)`: if `suppress.active || !manifestPath`, return `EMPTY_RESULT` (suppressing ONLY manifest permission/event diffs).
     9. Manifest load/parse (`manifest_unparseable`) -> App-level `diffGithubAppManifest` -> per-installation `diffGithubAppManifest` filtered explicitly to `isAllowedOpsInstallationAccount(install.account.id)` (defense-in-depth per CLO L2).
   - **Move `OAUTH_PROBE_GITHUB_CLIENT_ID` verification to `probeCustomerDriftGuard()`:**
     - After customer App ID/private-key env guards (unprovisioned dev/staging still returns `status: "unprovisioned"` cleanly), require trimmed `OAUTH_PROBE_GITHUB_CLIENT_ID` (`missing_expected_client_id` -> `ci/guard-broken`).
     - In customer `GET /app` checks (adding `client_id?: string` to `appData`), require non-empty `actualId` AND `actualClientId` (`github_api_missing_fields` -> `ci/guard-broken`), then assert `actualClientId === expectedClientId` (`client_id_mismatch` -> `ci/auth-broken`, unsuppressible).
2. **Update `apps/web-platform/test/server/inngest/cron-github-app-drift-guard.test.ts`:**
   - Update `healthyAppResponse` (`slug: "soleur-ai"`), `healthyInstallationsResponse` (`account: { id: 145963795, login: "jikig-ai", type: "Organization" }`), inline `GET /app` overrides, customer fixtures (`healthyCustomerApp.client_id`), and default `fetch` mock (`404` on `/apps/soleur-ai`, `200` otherwise).
   - Add unit tests for `ops_slug_mismatch`, `ops_external_installation` (neutrality + multi-member `[145963795, 999999999]` + `null`-element handling + immunity to `MANIFEST_DRIFT_SUPPRESS_UNTIL` + priority over `#14318`-shaped app-level drift), `ops_app_public` (`200`), `ops_visibility_probe_failed` (`403`/`302`/network + control-char stripping), `probeDriftGuard` `errorCarriesLeak` catch handling on all 3 catch blocks, `#8726` step-replay backward compatibility via `runLikeInngest`, and customer `missing_expected_client_id` / `client_id_mismatch`.

#### Phase 3: OAuth Manifests, Probe Copy & `configure-auth.sh --github-oauth-only` (T1 + Deepen Findings)
1. **Update committed manifests & parity tests:**
   - `apps/web-platform/infra/github-app-customer-manifest.json`: add `"callback_urls"` containing the 3 canonical URLs (`https://app.soleur.ai/api/auth/github-resolve/callback`, `https://api.soleur.ai/auth/v1/callback`, `https://ifsccnjhymdmidffkzhl.supabase.co/auth/v1/callback`).
   - `apps/web-platform/infra/github-app-manifest.json`: set `"callback_urls": []` (verified safe for `/internal/github-app-init/page.tsx`). Keep `"public": false`.
   - `apps/web-platform/test/github-app-manifest-parity.test.ts`: assert ops manifest has `callback_urls` empty (`[]`) and `public === false`; assert customer manifest has exact 3 canonical `callback_urls` and `public === true`.
   - `apps/web-platform/test/oauth-probe-contract.test.ts`: update comments referencing `soleur-ai` to reference `soleur-customer` (`Iv23lifGzTlhd7BKUF8c`).
2. **Update `apps/web-platform/server/inngest/functions/cron-oauth-probe.ts › buildIssueBody()` & `cron-oauth-probe.test.ts`:**
   - Import `APP_SLUG_LITERAL` from `@/server/github/app-private-key`, validate `(process.env.OAUTH_PROBE_GITHUB_CLIENT_ID ?? "").trim()` against `/^Iv23[A-Za-z0-9]{16}$/` (fallback `"Iv23lifGzTlhd7BKUF8c"`), and reference `soleur-customer` / `https://github.com/organizations/jikig-ai/settings/apps/soleur-customer` instead of hardcoding `soleur-ai` / `Iv23li9p88M5ZxYv1b7V`. Update `cron-oauth-probe.test.ts` fixture and add assertions proving `buildIssueBody` names `soleur-customer` and never `soleur-ai`.
3. **Add `--github-oauth-only` mode to `apps/web-platform/supabase/scripts/configure-auth.sh`:**
   - Parse CLI args strictly (`--github-oauth-only`; unknown flag exits `2`); mirror `SHELLOPTS == *xtrace*` alongside `$-` (`exit 78`).
   - Preserve existing `PROJECT_REF` pin (`ifsccnjhymdmidffkzhl|mlwiodleouzwniehynfz`), stdin-bearer `mgmt_curl`, and `0600` `BODY_FILE` with `EXIT` cleanup.
   - Validate HTTP status with `[[ "$code" =~ ^[0-9]{3}$ ]] && (( 10#$code >= 200 && 10#$code < 300 ))` inside `configure_provider`.
   - In `--github-oauth-only` mode: skip `RESEND_API_KEY`, email templates, main config PATCH, and Google/Apple/Azure providers; require `GITHUB_CLIENT_ID` matching `^Iv23[A-Za-z0-9]{16}$` and non-empty `GITHUB_CLIENT_SECRET`; call `configure_provider "github"` and **exit `1`** on non-2xx emitting HTTP status + byte length only (never echoing raw `$body` to stderr per `#8054`). Default mode retains `configure_provider ... || true` so existing tests stay green.
   - Extend `apps/web-platform/test/configure-auth-argv.test.ts` with `--github-oauth-only` tests (success without `RESEND_API_KEY`, non-2xx hard fail with zero raw body leak, missing/invalid creds hard fail, secret off argv, unknown flag exit `2`).

#### Phase 4: Dedicated Tier-B Staged Script `scripts/restrict-ops-github-app.sh` + Tests (T4 + CLO L2 + Deepen Findings)
1. **Create `scripts/restrict-ops-github-app.sh` (`chmod +x`):**
   - `set -euo pipefail` + top-of-file xtrace refusal (`$-` and `SHELLOPTS`, `exit 78`) **above** sourcing `scripts/lib/bearer-curl.sh` (ADR-280 `bc_curl`, zero temp `$CURL_CFG`, inherits 13 `env -u` scrubs and blocks `-L`/`-v`/`-K`).
   - RAM tmpfs workdir (`/dev/shm`, `XDG_RUNTIME_DIR`, or test seam `RESTRICT_OPS_TMPFS_DIR`), `umask 077`, `0700` dir, assert `[[ ! -L "$WORK_DIR" ]]`, stream `doppler secrets get GITHUB_APP_PRIVATE_KEY --plain -p soleur-github-app -c prd > "$PEM_FILE"` directly (reject `EVICTED_SEE_ADR_241` or missing `-----BEGIN`), normalize escaped `\n`/`\r` via `python3 -I` using `os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)`, shred with `shopt -s nullglob dotglob` + `shred -u -z -n 1` on `EXIT`/`INT`/`TERM`.
   - **Strict canonical origin pinning (Security Sentinel #1):** When `RESTRICT_OPS_ALLOW_INSECURE_API_BASE` is unset / `!= 1`, pin `RESTRICT_OPS_GITHUB_API_BASE` strictly to `https://api.github.com` and `RESTRICT_OPS_AUTH_URL` strictly to `https://api.soleur.ai/auth/v1/authorize?provider=github`. When `RESTRICT_OPS_ALLOW_INSECURE_API_BASE=1`, permit ONLY loopback overrides (`http://127.0.0.1:<port>` or `http://localhost:<port>`).
   - **Separate unauthenticated curl helper (Security Sentinel #2):** Never pass `bc_curl` / JWT to `GET /apps/soleur-ai` or `api.soleur.ai/auth/v1/authorize?provider=github`; run both via `curl --disable --noproxy '*' --silent --show-error --connect-timeout 10 --max-time 30 --max-redirs 0` (never `-f`, never `-L`).
   - **Single authenticated `gh_api()` helper:** Mints RS256 App-JWT (`iat = now - 60`, `exp = now + 540`) via `python3 -I` + `openssl dgst -sha256 -sign`, passes Bearer via `bc_curl` stdin `--config -`, with bounded 401-only retry (fresh JWT per retry).
   - Hardcoded `OPS_ALLOWED_ACCOUNT_ID = 145963795` (never env-overridable).
   - Verifies `GET /app` returns `200`, `id == int(GITHUB_APP_ID)`, `slug == "soleur-ai"` before any list or delete.
   - **Hardened Python pagination & validation:** Paginates `GET /app/installations?per_page=100` parsing `Link` case-insensitively (`\r\n` stripped); rejects userinfo, fragment, backslash, control chars (`< 0x20` / `0x7f`), literal/`%2e` dot-segments, and enforces exact `(scheme, hostname, port)` + `path == base_path.rstrip("/") + "/app/installations"`, cycle detection, `MAX_PAGES=20`; validates `isinstance(v, int) and not isinstance(v, bool)` for `id` and `account.id`.
   - **Single shared `collect_posture()` helper** backing all three read-only stages (`audit`, `pre-private-check`, `verify-private`), checking:
     - Unauth `GET /apps/soleur-ai` -> `visibility=private` (`404`) | `visibility=public` (`200`) | fail closed on other status.
     - Paginated `GET /app/installations` -> `owning_org_installed=true|false`, `external_installations_present=true|false`.
     - `GET /repos/jikig-ai/soleur/installation` -> `soleur_repo_installed=true|false` (`200` with `account.id == 145963795`).
     - Unauth `GET $RESTRICT_OPS_AUTH_URL` (`302`, case-insensitive single `Location` header) parsed via `urllib.parse`: verify `https://github.com/login/oauth/authorize` origin+path (or pinned test base), exact single `client_id` param matching `^Iv23[A-Za-z0-9]{16}$`, and `client_id != ops_client_id` -> `oauth_decoupled_from_ops=true|false`.
     - Doppler `soleur/prd` `GITHUB_CLIENT_ID` and `OAUTH_PROBE_GITHUB_CLIENT_ID` both equal that decoupled `client_id` (and `!= ops_client_id`) -> `doppler_oauth_decoupled_from_ops=true|false`.
   - **Four stages:**
     - `--stage audit` (read-only): prints strictly neutral `key=value` tokens (`visibility=...`, `owning_org_installed=...`, `soleur_repo_installed=...`, `external_installations_present=...`, `oauth_decoupled_from_ops=...`, `doppler_oauth_decoupled_from_ops=...`).
     - `--stage prune-external [--apply]` (dry-run by default; `--apply` rejected on any other stage with `exit 2`): fails closed unless `owning_org_installed=true`; double-guards before every `DELETE /app/installations/{id}` that `id not in owning_ids` and `account.id != 145963795`; requires HTTP `204` (bounded 401 retry); re-reads paginated `/app/installations` post-prune asserting `owning_org_installed=true` and `external_installations_present=false`; prints advisory reminder if `oauth_decoupled_from_ops=false`; emits zero external IDs, logins, or counts.
     - `--stage pre-private-check` (read-only fail-closed gate): exits `0` ONLY when `owning_org_installed=true`, `soleur_repo_installed=true`, `external_installations_present=false`, `oauth_decoupled_from_ops=true`, and `doppler_oauth_decoupled_from_ops=true` (relying on `cron-oauth-probe` in O1 step 2 + CPO Condition #1 for the 3-callback HTML body-grep).
     - `--stage verify-private` (read-only fail-closed gate): exits `0` ONLY when `visibility=private`, `owning_org_installed=true`, `soleur_repo_installed=true`, `external_installations_present=false`, `oauth_decoupled_from_ops=true`, and `doppler_oauth_decoupled_from_ops=true`.
2. **Create `scripts/restrict-ops-github-app.test.sh` & register in all 4 manifests:**
   - Hermetic local Python HTTP mock server (PID/pgid reaped on `EXIT`/`INT`/`TERM` with `wait`) that asserts **absence** of `Authorization` header on `GET /apps/soleur-ai` and `api.soleur.ai/auth/v1/authorize`, and **presence** of valid `Bearer` JWT on `/app`, `/app/installations*`, and `/repos/jikig-ai/soleur/installation` (failing with HTTP `400` otherwise).
   - Register `scripts/restrict-ops-github-app` in `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh` (`AFFECTED_SCRIPTS_RESTRICT_OPS_GITHUB_APP_PATHS` including `"scripts/lib/test-affected-paths.sh"`), `scripts/suite-shard-legs.tsv`, and `scripts/suite-durations.tsv` (honest non-default `floor` ms `!= 1734`, matching `1740` or measured runtime); verify with BOTH `bash scripts/lint-orphan-test-suites.sh` AND `bash plugins/soleur/test/scripts-shard-totality.test.sh`.

#### Phase 5: ADR-350 Amendment, C4 Update & Runbooks (T5)
1. **Amend `knowledge-base/engineering/architecture/decisions/ADR-350-dual-github-app-ops-vs-customer-repos.md`:**
   - Append `## Amendment 2026-12-23 (#14428 — Ops App Visibility Restriction & User OAuth Decoupling)` documenting T1–T5 and CLO L1–L2, explicitly stating that it records intended runtime/posture at PR merge and does not assert live cutover holds (O1) are complete.
2. **Update `knowledge-base/engineering/architecture/diagrams/model.c4` + regenerate `model.likec4.json`:**
   - Update only the `ADR-350` sentence on the existing `api -> github` edge to record ops `OPS_ALLOWED_ACCOUNT_IDS` runtime pinning, unsuppressible ops visibility/external-install drift checks, and user OAuth decoupling onto `soleur-customer`. Regenerate `model.likec4.json` via `scripts/regenerate-c4-model.sh` and verify `c4-code-syntax.test.ts`, `c4-render.test.ts`, `c4-canonical-mirror.test.ts`, and `plugins/soleur/test/c4-count-parity.test.sh`.
3. **Update runbooks (no-SSH primary probes per `hr-no-ssh-fallback-in-runbooks`):**
   - `knowledge-base/engineering/operations/runbooks/github-app-drift.md`: document `ops_slug_mismatch`, `ops_external_installation`, `ops_app_public`, `ops_visibility_probe_failed`, and the move of `OAUTH_PROBE_GITHUB_CLIENT_ID` validation to `probeCustomerDriftGuard`.
   - `knowledge-base/engineering/operations/runbooks/github-app-callback-audit.md`: update canonical OAuth App reference from `soleur-ai` to `soleur-customer` (`Iv23lifGzTlhd7BKUF8c`) and document the zero-downtime O1 cutover sequence (`soleur-customer` settings -> `configure-auth.sh --github-oauth-only` -> container restart -> `cron-oauth-probe` + private-email login check -> `restrict-ops-github-app.sh --stage prune-external --apply` -> `--stage pre-private-check` -> Make private -> `--stage verify-private`).
   - `knowledge-base/engineering/operations/runbooks/github-app-provisioning.md`: cross-reference `scripts/restrict-ops-github-app.sh` and note ops App `callback_urls: []` post-OAuth decoupling.

### Files to Create

- `apps/web-platform/server/github/ops-bindings.ts`
- `apps/web-platform/test/server/github/ops-bindings.test.ts`
- `scripts/restrict-ops-github-app.sh`
- `scripts/restrict-ops-github-app.test.sh`

### Files to Edit

- `apps/web-platform/server/github/installation-errors.ts`
- `apps/web-platform/server/github-app.ts`
- `apps/web-platform/server/reachable-installations.ts`
- `apps/web-platform/server/github/app-client.ts`
- `apps/web-platform/server/github/probe-octokit.ts`
- `apps/web-platform/scripts/spike/reproduce-gh-403.ts`
- `apps/web-platform/server/inngest/functions/cron-github-app-drift-guard.ts`
- `apps/web-platform/server/inngest/functions/cron-oauth-probe.ts`
- `apps/web-platform/infra/github-app-manifest.json`
- `apps/web-platform/infra/github-app-customer-manifest.json`
- `apps/web-platform/supabase/scripts/configure-auth.sh`
- `apps/web-platform/test/configure-auth-argv.test.ts`
- `apps/web-platform/test/github-url.test.ts`
- `apps/web-platform/test/github-app-kind-isolation.test.ts`
- `apps/web-platform/test/github-app-manifest-parity.test.ts`
- `apps/web-platform/test/oauth-probe-contract.test.ts`
- `apps/web-platform/test/server/inngest/cron-github-app-drift-guard.test.ts`
- `apps/web-platform/test/server/inngest/cron-oauth-probe.test.ts`
- `apps/web-platform/test/server/github/probe-octokit-retry.test.ts`
- `apps/web-platform/test/server/github/app-client.test.ts`
- `apps/web-platform/test/github-app-token-hardening.test.ts`
- `apps/web-platform/test/github-app-token-scope.test.ts`
- `apps/web-platform/test/github-app-scoped-mint.test.ts`
- `apps/web-platform/test/github-app-mint-observability.test.ts`
- `apps/web-platform/test/github-app-create-repo.test.ts`
- `apps/web-platform/test/github-app-pr.test.ts`
- `apps/web-platform/test/github-app-default-branch-commit.test.ts`
- `apps/web-platform/test/github-app-find-installation.test.ts`
- `apps/web-platform/test/github-app-find-installation-by-account.test.ts`
- `apps/web-platform/test/github-app-repo-owner-installation.test.ts`
- `apps/web-platform/test/github-app-verify-installation-ownership.test.ts`
- `apps/web-platform/test/github-app-repo-authz.test.ts`
- `apps/web-platform/test/kb-sync-list-pull-requests.test.ts`
- `scripts/test-all.sh`
- `scripts/lib/test-affected-paths.sh`
- `scripts/suite-shard-legs.tsv`
- `scripts/suite-durations.tsv`
- `knowledge-base/engineering/architecture/decisions/ADR-350-dual-github-app-ops-vs-customer-repos.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json`
- `knowledge-base/engineering/operations/runbooks/github-app-drift.md`
- `knowledge-base/engineering/operations/runbooks/github-app-callback-audit.md`
- `knowledge-base/engineering/operations/runbooks/github-app-provisioning.md`

### Open Code-Review Overlap

None (verified via `gh issue list --label code-review --state open` across all planned file paths on 2026-12-23).

## Alternative Approaches Considered

- **Option B — 3rd dedicated public GitHub OAuth App (rejected, CTO T1):** Adds a third App/secret lifecycle violating ADR-350's 2-App boundary, breaks `verify-required-secrets.sh`'s `^Iv23[A-Za-z0-9]{16}$` regex (`Ov23...`), and cannot be monitored via App-JWT `GET /app`.
- **Option C — Defer OAuth decoupling and leave `soleur-ai` public (rejected, CTO T1):** Fails `#14428`'s primary security goal.
- **Helpers-only ops filtering without mint chokepoint guards (rejected, CTO T2):** Leaves `generateInstallationToken("ops", ...)`, `mintScopedInstallationToken("ops", ...)`, `createGitHubAppClient("ops", ...)`, and `createProbeOctokit()` unguarded against direct installation-ID injection.
- **Env-flag gating or dual-accept transition for drift guard (rejected, CTO T3):** Defaults blind, hides open cutover holds, and creates follow-up flag-retirement debt.
- **Extending `scripts/bootstrap-customer-github-app.sh` with ops stages (rejected, CTO T4):** Mixes privileged ops PEM handling and `DELETE /app/installations/{id}` into the 1,271-line customer script.

## Architecture Decision (ADR/C4)

### ADR

- **Amend `knowledge-base/engineering/architecture/decisions/ADR-350-dual-github-app-ops-vs-customer-repos.md`** (in-scope Phase 5 deliverable; no new ADR ordinal needed per CTO T5) with `## Amendment 2026-12-23 (#14428 — Ops App Visibility Restriction & User OAuth Decoupling)` covering T1–T5 and CLO L1–L2 without asserting live cutover holds are complete.

### C4 views

Read all three C4 source files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) and ran `bash plugins/soleur/test/c4-count-parity.test.sh` (13/13 passed):
- **External human actors checked:** `founder` (already modeled), `publicReader` (already modeled; drift-guard neutral-detail invariant ensures zero third-party disclosure), `betaContact` (already modeled).
- **External systems/vendors checked:** `github` (already modeled; same vendor for both `soleur-ai` and `soleur-customer` OAuth), `doppler` (already modeled), `sentry` / `resend` (already modeled).
- **Containers/stores checked:** `platform.webapp.api`, `platform.webapp.auth`, `platform.infra.supabase` (all already modeled; zero new stores or tables).
- **Access relationships checked:** `api -> github`, `github -> api`, `auth -> supabase` (all already modeled; zero new edges or nodes).
- **Required C4 edit (Phase 5):** Update the `ADR-350` sentence on the existing `api -> github` edge in `model.c4` and regenerate `model.likec4.json` via `scripts/regenerate-c4-model.sh`, verifying `c4-code-syntax.test.ts`, `c4-render.test.ts`, `c4-canonical-mirror.test.ts`, and `plugins/soleur/test/c4-count-parity.test.sh`.

### Sequencing

The ADR-350 amendment and C4 prose update ship in this PR as the accepted target architecture, explicitly distinguishing merged code/posture guards from the post-deploy live cutover holds (O1).

## User-Brand Impact

- **If this lands broken, the user experiences:** Either (a) external Design Partners and GitHub-login users are locked out of "Continue with GitHub" (`Supabase Auth`) and `/api/auth/github-resolve` if `soleur-ai` is switched to Private before OAuth moves to `soleur-customer` or if `soleur-customer` lacks matching Account email permission, OR (b) internal ops automation (`cron-bug-fixer`, `cron-oauth-probe`, `cron-github-app-drift-guard`, `watchdog-dispatch-clock`) stops minting tokens on `jikig-ai/soleur` if `assertOpsInstallationAllowed` misfires on transient GitHub 401/5xx responses.
- **If this leaks, the user's data / workflow is exposed via:** (a) A direct external installation of the privileged `soleur-ai` App (`administration: write`, `secrets: write`, `pages: write`) bypassing the least-privilege customer App binding gate on a partner repository, OR (b) public GitHub drift-guard issues or CLI output leaking third-party external installation IDs, account identifiers, historical binding counts, or non-public repository names into the public `jikig-ai/soleur` repository.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** A single partner repository exposed to privileged `administration:write`/`secrets:write` permissions, a single founder locked out of GitHub sign-in, or a single third-party binding identifier published in the public repo directly breaches Soleur's Segment B trust promise (`ADR-350` / CLO C3); CPO sign-off (`APPROVED WITH CONDITIONS`) is recorded in `## Domain Review` and `soleur:engineering:review:user-impact-reviewer` runs at review time.

## Observability

```yaml
liveness_signal:
  what: "Sentry monitor scheduled-github-app-drift-guard hourly check-in (probing ops slug, external-install allowlist, unauthenticated GET /apps/soleur-ai 404 visibility, and customer OAUTH_PROBE_GITHUB_CLIENT_ID) plus Sentry monitor scheduled-oauth-probe"
  cadence: "hourly (0 * * * *) plus on-demand manual trigger via cron/github-app-drift-guard.manual-trigger"
  alert_target: "Sentry cron-monitor-failure (ActiveMembers) + ops-email-delivery-failure alerts + GitHub [ci/auth-broken]/[ci/guard-broken] tracking issues on jikig-ai/soleur + Resend email to ops@jikigai.com"
  configured_in: "apps/web-platform/server/inngest/functions/cron-github-app-drift-guard.ts, apps/web-platform/infra/sentry/cron-monitors.tf, and apps/web-platform/infra/sentry/cron-monitor-alerts.tf"

error_reporting:
  destination: "Sentry web-platform via reportSilentFallback (SENTRY_DSN) + GitHub issues via createProbeOctokit + Resend ops email"
  fail_loud: "Ops mint refusals throw OpsInstallationNotAllowedError (code=ops_installation_not_allowed) and emit reportSilentFallback (feature=github-app, op=ops-installation-binding); drift-guard emits ci/auth-broken on ops_external_installation, ops_app_public, ops_slug_mismatch, and customer client_id_mismatch, and ci/guard-broken on ops_visibility_probe_failed and missing_expected_client_id, plus Sentry monitor status=error"

failure_modes:
  - mode: "Ops GitHub App becomes publicly installable (unauthenticated GET /apps/soleur-ai returns HTTP 200)"
    detection: "Layer 1 (sentry-correlation) + Sentry monitor scheduled-github-app-drift-guard + Layer 2 (pino): cron-github-app-drift-guard.ts probeDriftGuard unauthenticated visibility probe"
    alert_route: "Sentry cron-monitor-failure + GitHub [ci/auth-broken] issue + ops@jikigai.com Resend email"
  - mode: "Ops GitHub App acquires an installation outside OPS_ALLOWED_ACCOUNT_IDS (145963795)"
    detection: "Layer 1 (sentry-correlation) + Sentry monitor scheduled-github-app-drift-guard + Layer 2 (pino) + Layer 3 (vector): probeDriftGuard GET /app/installations scan (unsuppressible, pre-manifest-diff, neutral detail) AND runtime assertOpsInstallationAllowed refusal"
    alert_route: "Sentry cron-monitor-failure + GitHub [ci/auth-broken] issue + ops@jikigai.com Resend email; runtime refusals recorded as unrouted queryable Sentry Issue (feature=github-app op=ops-installation-binding)"
  - mode: "Unauthenticated GET /apps/soleur-ai visibility probe rate-limited or network-failed (non-200/404)"
    detection: "Layer 1 (sentry-correlation) + Sentry monitor scheduled-github-app-drift-guard + Layer 2 (pino): probeDriftGuard ops_visibility_probe_failed branch"
    alert_route: "Sentry cron-monitor-failure + GitHub [ci/guard-broken] issue + ops@jikigai.com Resend email"
  - mode: "OAuth client_id diverges from soleur-customer, is unset, or callback URLs break during/after cutover"
    detection: "Layer 1 (sentry-correlation) + Sentry monitor scheduled-github-app-drift-guard + Sentry monitor scheduled-oauth-probe + Layer 2 (pino): probeCustomerDriftGuard client_id_mismatch/missing_expected_client_id AND cron-oauth-probe.ts 3-callback + Supabase E2E probes"
    alert_route: "Sentry cron-monitor-failure + GitHub [ci/auth-broken]/[ci/guard-broken] issue + ops@jikigai.com Resend email"
  - mode: "Transient GitHub 401/5xx during ops installation allowlist verification"
    detection: "Layer 2 (pino -> Sentry reportSilentFallback op=ops-installation-binding) + Layer 3 (vector -> Better Stack): server/github/ops-bindings.ts bounded 2-retry loop with state-keyed dedup"
    alert_route: "Sentry Issue (unrouted; queryable via feature=github-app op=ops-installation-binding) + Better Stack log stream; sustained ops-App auth outages page via Sentry cron-monitor-failure on scheduled-github-app-drift-guard"

logs:
  where: "Layer 2 pino JSON stdout from web-platform & Inngest workers shipped via Layer 3 vector to Better Stack; Sentry monitor check-in timelines and Sentry Issues"
  retention: "Better Stack log retention + Sentry 90-day issue/check-in retention"

discoverability_test:
  command: curl -sS --connect-timeout 5 --max-time 10 -o /dev/null -w '%{http_code}\n' -H 'Accept: application/vnd.github+json' -H 'User-Agent: soleur-probe/1.0' https://api.github.com/apps/soleur-ai
  expected_output: "404 or 200"
```

## Guard Contract

### Guard 1 — Runtime Ops Installation Account Allowlist

**Property.** No code path using `appKind: "ops"` may mint an installation token, construct an ops installation Octokit, or discover/verify an ops installation for any GitHub account outside `OPS_ALLOWED_ACCOUNT_IDS = [145963795]` or for any suspended installation.

**Assembly.** Every ops token/Octokit mint and reachability helper flows through the closed chokepoint set pinned by `apps/web-platform/test/github-app-kind-isolation.test.ts` (`ACCESS_TOKENS_FILES`, `OCTOKIT_MINT_FILES`, `RAW_JWT_OR_CREDS_CALLERS`) and `apps/web-platform/test/github-url.test.ts` (`GUARDED_FILES`): `server/github-app.ts` (`generateInstallationToken`, `mintScopedInstallationToken`, `installationEligible`, `findInstallationForLoginDetailed`, `verifyInstallationOwnership`, `checkCallerCanCreateRepoUnder`, `findRepoInstallation`), `server/reachable-installations.ts` (`resolveOwningInstallationForRepoDetailed`), `server/github/app-client.ts` (`createGitHubAppClient`), and `server/github/probe-octokit.ts` (`createProbeOctokit`), all delegating to `server/github/ops-bindings.ts` (`OPS_ALLOWED_ACCOUNT_IDS`, `isAllowedOpsInstallationAccount`, `assertOpsInstallationAllowed`) with zero fallback to `DOGFOOD_ACCOUNT_IDS` or `kind: "customer"`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove `assertInstallationKindAllowed` / `assertOpsInstallationAllowed` from `generateInstallationToken("ops", ...)` or move it after `tokenCache.get(cacheKey)` | RED (`ops-bindings.test.ts` + `github-app-kind-isolation.test.ts` T10b cached-token expiry & direct-mint refusal) |
| 2 | Remove `assertOpsInstallationAllowed` from a second mint chokepoint (`mintScopedInstallationToken("ops", ...)`, `createGitHubAppClient("ops", ...)`, or `createProbeOctokit()`) while leaving `generateInstallationToken` guarded | RED (`github-app-kind-isolation.test.ts` T10b iterates all 4 ops mint entry points and asserts `length === 4`) |
| 3 | Return `true` unconditionally in `installationEligible("ops", ...)` or restore `ineligiblePersonalId` fallback for `kind === "ops"` in `findInstallationForLoginDetailed` | RED (`ops-bindings.test.ts` + T5 reject external account `999999999` after a compliant `145963795` check) |
| 4 | Delete the `ops` test assertions or make `ops-bindings.test.ts` assert `fail === 0` with zero mint calls executed | RED (explicit `expect(opsMints).toHaveLength(4)` + positive must-PASS test for `145963795` non-suspended installation proving valid ops mints succeed) |
| 5 | Drop the `suspended_at != null` check or `parsed.data.id !== installationId` pin in `ops-bindings.ts` / `probe-octokit.ts`, or revert `isInstallationBindingRefusalError` to `isInstallationNotBoundError` in `verifyInstallationOwnership` | RED (`ops-bindings.test.ts` asserts `OpsInstallationNotAllowedError` with `.code === "ops_installation_not_allowed"` before any `/access_tokens` POST, and T5 asserts 403 rather than 502) |

### Guard 2 — Unsuppressible Dual-App Posture Drift Guard

**Property.** Every hourly run of `cron-github-app-drift-guard` fails loud (`ci/auth-broken` / `ci/guard-broken`) whenever `soleur-ai` has any installation outside `OPS_ALLOWED_ACCOUNT_IDS`, is publicly reachable (`GET /apps/soleur-ai` HTTP `200`) or unverifiable (`ops_visibility_probe_failed`), or drifts in slug — immune to `MANIFEST_DRIFT_SUPPRESS_UNTIL` and without leaking any external installation ID, account ID, login, or count — AND whenever a provisioned `soleur-customer` App diverges from `OAUTH_PROBE_GITHUB_CLIENT_ID` (`missing_expected_client_id` / `client_id_mismatch`), while classifying any thrown secret leak via `errorCarriesLeak`.

**Assembly.** `apps/web-platform/server/inngest/functions/cron-github-app-drift-guard.ts › probeDriftGuard()` executes `ops_slug_mismatch`, single-fetch `GET /app/installations` + `ops_external_installation`, and unauthenticated `GET /apps/soleur-ai` visibility check (`ops_app_public` / `ops_visibility_probe_failed`) strictly BEFORE `readSuppression()` and BEFORE both App-level and per-installation `diffGithubAppManifest()`, with `errorCarriesLeak` rethrows on all 3 catch blocks and `assertNoLeak` on every outbound issue/email string; `probeCustomerDriftGuard()` owns `OAUTH_PROBE_GITHUB_CLIENT_ID` (`missing_expected_client_id`, `client_id_mismatch`) before manifest diff.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Move `ops_external_installation` or `ops_app_public` below `if (suppress.active) return EMPTY_RESULT` or below app-level `diffGithubAppManifest` | RED (`cron-github-app-drift-guard.test.ts` runs active `MANIFEST_DRIFT_SUPPRESS_UNTIL` + app-level `permission_unexpected_grant` alongside external install / HTTP 200 visibility and asserts `ops_external_installation` / `ops_app_public` wins) |
| 2 | Place a compliant `145963795` installation first and an external `999999999` installation second in `GET /app/installations` while changing loop to stop at first element | RED (`cron-github-app-drift-guard.test.ts` multi-member fixture `[145963795, 999999999]` asserts `ops_external_installation` fires) |
| 3 | Interpolate external `install.id`, `install.account.id`, `install.account.login`, or array length into `ops_external_installation` `failureDetail` | RED (`cron-github-app-drift-guard.test.ts` neutrality assertion verifies synthetic external ID/login/count substrings are absent from issue body, comment, and Resend payload) |
| 4 | Make default `fetch` mock return `200` for `/apps/soleur-ai` or map non-`200`/`404` status (`403`/`302`) to `EMPTY_RESULT` | RED (must-PASS healthy test explicitly asserts unauthenticated `GET /apps/soleur-ai` returned `404`; `200` fails `ops_app_public`; `403`/`302`/network fails `ops_visibility_probe_failed`) |
| 5 | Remove `OAUTH_PROBE_GITHUB_CLIENT_ID` check from `probeCustomerDriftGuard` | RED (`cron-github-app-drift-guard.test.ts` asserts `missing_expected_client_id` and `client_id_mismatch` on customer target) |
| 6 | Drop `errorCarriesLeak(err)` rethrow from `probeDriftGuard`'s `GET /app`, `GET /app/installations`, or visibility-probe `catch` block | RED (T8 asserts a thrown error carrying a synthetic JWT routes to `leak_tripwire_fired` / `security/leak-suspected` across the Inngest step boundary) |

### Guard 3 — Ops Restriction & Pre-Private Script Gate

**Property.** `scripts/restrict-ops-github-app.sh` never deletes the owning organization (`145963795`) installation, never exits `0` from `pre-private-check` while OAuth still points at `soleur-ai` or external installs remain, never exits `0` from `verify-private` while `soleur-ai` is publicly reachable (`200`) or unverifiable, succeeds (`exit 0`) on compliant fixtures across all four stages, and never emits secrets, external IDs, logins, or counts.

**Assembly.** `scripts/restrict-ops-github-app.sh` (self-contained Tier-B script with xtrace refusal, `scripts/lib/bearer-curl.sh` `bc_curl` authenticated transport, separate unauthenticated `--max-redirs 0` curl helper, RAM tmpfs `0600` PEM + `nullglob dotglob` shred trap, canonical origin pinning, `GET /app` identity pre-check, hardened Python `Link: rel="next"` pagination + strict non-boolean integer `account.id` parsing, double-guarded `145963795` refusal before every `DELETE`, and shared `collect_posture()` backing `audit`/`pre-private-check`/`verify-private`), verified by `scripts/restrict-ops-github-app.test.sh` registered across `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-shard-legs.tsv`, and `scripts/suite-durations.tsv`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove the `acct_id != 145963795` guard before `DELETE /app/installations/{id}` | RED (`scripts/restrict-ops-github-app.test.sh` asserts mock server received zero `DELETE` for owning-org install ID and exited non-zero when owning org is absent) |
| 2 | Skip live Supabase `Location` origin/path + `client_id` check or Doppler `GITHUB_CLIENT_ID` check in `--stage pre-private-check` | RED (`restrict-ops-github-app.test.sh` feeds `client_id == ops_client_id` or wrong `Location` host in Supabase redirect OR Doppler and asserts non-zero exit) |
| 3 | Return two pages of `GET /app/installations` with `145963795` on page 1 and an external installation on page 2 while dropping `Link: rel="next"` pagination | RED (`restrict-ops-github-app.test.sh` multi-page fixture asserts page-2 external installation is detected and pruned) |
| 4 | Echo an external account ID, login, or external count in stdout/stderr | RED (`restrict-ops-github-app.test.sh` greps captured stdout+stderr against synthetic sentinel ID/login/count and fails on match) |
| 5 | Drop `scripts/restrict-ops-github-app.test.sh` from `scripts/test-all.sh`/`scripts/lib/test-affected-paths.sh` OR drop it from `scripts/suite-shard-legs.tsv`/`scripts/suite-durations.tsv` | RED (`bash scripts/lint-orphan-test-suites.sh` AND `bash plugins/soleur/test/scripts-shard-totality.test.sh` fail CI) |
| 6 | Weaken `--stage verify-private` to accept HTTP `200`/`403` on `GET /apps/soleur-ai` OR make script exit `1` unconditionally | RED (`restrict-ops-github-app.test.sh` rejects `200`/`403` on `verify-private` AND executes must-PASS controls asserting exit `0` for `audit`, `prune-external --apply`, `pre-private-check`, and `verify-private` on compliant fixtures) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #14428] First read the live App visibility flag" | Phase 0.6 live read-only probe (`GET /app` + unauth `GET /apps/soleur-ai` -> 200 PUBLIC, external installs present, OAuth coupled to `Iv23li9p88M5ZxYv1b7V`) + Phase 4 `scripts/restrict-ops-github-app.sh --stage audit` | mapped |
| 2 | "[issue #14428] then restrict direct installs while preserving the internal ops workflows." | Phase 1 runtime `OPS_ALLOWED_ACCOUNT_IDS = [145963795]` guard with bounded retry (preserving all ops crons/probes), Phase 2 unsuppressible `ops_external_installation` & `ops_app_public` drift checks, Phase 3 zero-downtime OAuth decoupling onto `soleur-customer` (`configure-auth.sh --github-oauth-only` + manifest + probe copy), Phase 4 `scripts/restrict-ops-github-app.sh` (`prune-external`, `pre-private-check`, `verify-private`), Phase 5 ADR-350/C4/runbooks | mapped |
| 3 | "[issue #14428] Do not weaken the customer App binding or introduce a cross-App credential fallback." | Phase 1 strictly disjoint `server/github/ops-bindings.ts` + zero edits to `customer-bindings.ts` / `app-private-key.ts` / `github-customer/route.ts` + `github-app-kind-isolation.test.ts` census | mapped |
| 4 | "[brief] Keep public PRs, issues, and committed files neutral: never write historical binding counts, private binding identifiers, or non-public repo names into public text." | Phase 1 neutral `ops-bindings.ts` telemetry, Phase 2 neutral static `ops_external_installation` detail pre-manifest-diff, Phase 4 boolean/enum-only stdout/stderr, neutrality unit tests, and neutral plan/ADR/PR prose | mapped |
| 5 | "[brief] Do not widen DOGFOOD_ACCOUNT_IDS." | `DOGFOOD_ACCOUNT_IDS` untouched in `server/github/customer-bindings.ts` (asserted in AC3) | mapped |
| 6 | "[brief] Leave docs/legal/*, knowledge-base/legal/*, and P-4 untouched." | Zero edits under `docs/legal/` or `knowledge-base/legal/` (confirmed by CLO L1 and asserted in NFR-Legal) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/server/github/ops-bindings.ts`, `installation-errors.ts`, chokepoint wiring (`github-app.ts`, `reachable-installations.ts`, `app-client.ts`, `probe-octokit.ts`, `reproduce-gh-403.ts`), and census/test updates | asks 2–3 | asked |
| `apps/web-platform/server/inngest/functions/cron-github-app-drift-guard.ts` (`ops_external_installation`, `ops_app_public`, `ops_visibility_probe_failed`, `ops_slug_mismatch`, `OAUTH_PROBE_GITHUB_CLIENT_ID` move) | asks 1–4 | asked |
| `apps/web-platform/infra/github-app-manifest.json`, `github-app-customer-manifest.json`, `cron-oauth-probe.ts`, `configure-auth.sh --github-oauth-only` | "restrict direct installs while preserving the internal ops workflows" (live probe proved `soleur-ai` backs external GitHub OAuth; flipping `soleur-ai` private without OAuth decoupling locks out external users) | inferred — justification: mandatory safety dependency proven by live `api.soleur.ai/auth/v1/authorize?provider=github` probe (`client_id=Iv23li9p88M5ZxYv1b7V`) and GitHub's private-App org-only authorization rule (CTO T1). |
| `scripts/restrict-ops-github-app.sh` + `scripts/restrict-ops-github-app.test.sh` + 4-manifest test registration | asks 1–2, 4 | asked |
| `ADR-350-dual-github-app-ops-vs-customer-repos.md` amendment, `model.c4` + `model.likec4.json`, runbooks (`github-app-drift.md`, `github-app-callback-audit.md`, `github-app-provisioning.md`) | — | inferred — justification: required by `plan` Phase 2.10 (`wg-architecture-decision-is-a-plan-deliverable`) and CTO T5 so recorded architecture and drift/callback runbooks stay true after dual-App OAuth/ops-restriction changes. |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform`, `scripts`, `knowledge-base`
- Planned files: 47 (4 created, 43 edited: 12 production/script/manifest files, 20 Vitest test files updated for ops-binding mock/census parity, 4 test-runner manifests, 7 ADR/C4/runbook files) | Estimated changed lines: ~760 (excluding regenerated `model.likec4.json`)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — file count exceeds 25 solely because 20 existing Vitest suites need mechanical fixture/census alignment when `assertOpsInstallationAllowed` is wired into `github-app.ts` / `app-client.ts` / `probe-octokit.ts` (splitting would break CI between PRs); production logic stays under 800 lines across 3 subsystems and must land atomically so runtime guards, drift guard, manifests, and cutover script stay synchronized.

## Domain Review

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

**Domains relevant:** Engineering (CTO), Product (CPO), Legal (CLO)

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Issued binding technical rulings T1–T5 (persisted in `decision-challenges.md`): Option A zero-downtime OAuth decoupling onto `soleur-customer` with `configure-auth.sh --github-oauth-only` (T1); fail-closed runtime `OPS_ALLOWED_ACCOUNT_IDS = [145963795]` in `server/github/ops-bindings.ts` across all ops mint/discovery chokepoints (T2); always-on unsuppressible `ops_external_installation`, `ops_app_public`, `ops_visibility_probe_failed`, and `ops_slug_mismatch` in `probeDriftGuard` + moving `OAUTH_PROBE_GITHUB_CLIENT_ID` to `probeCustomerDriftGuard` (T3); dedicated Tier-B `scripts/restrict-ops-github-app.sh` (T4); `ADR-350` `Amendment 2026-12-23 (#14428)` + `model.c4` prose update + `model.likec4.json` regen (T5).

### Product (CPO)

**Status:** reviewed (`APPROVED WITH CONDITIONS` for `requires_cpo_signoff: true`)
**Assessment:** Confirmed `single-user incident` framing and zero UI/roadmap scope impact. Conditions for live O1 cutover: (1) do not click **Make private** until `soleur-customer` OAuth is live + `cron-oauth-probe` green + `restrict-ops-github-app.sh --stage pre-private-check` exits `0`; (2) spot-check the live `Soleur Customer` OAuth consent screen before Make-private; (3) do not rename `soleur-customer` during this security cutover (optional non-blocking copy polish for its description later). Product/UX Gate UI tier: `NONE` (zero UI files in `Files to Create` / `Files to Edit`).

### Legal (CLO) & Advisory `soleur:gdpr-gate`

**Status:** reviewed (`CLEAR TO PROCEED`, 0 `GDPR-Art-9` Critical findings)
**Assessment:** Confirmed CLO Ruling L1 (`docs/legal/*`, `knowledge-base/legal/*`, `LEGAL_DOC_SHAS`, `TC_VERSION`, and `P-4` legitimately remain untouched; moving user OAuth between two `jikig-ai`-owned Apps on GitHub Inc introduces zero new sub-processors, tables, or PII fields, and materially strengthens Art. 5 & Art. 32). Enforced CLO Ruling L2 neutrality invariants across drift-guard issue text, `scripts/restrict-ops-github-app.sh` stdout/stderr, and runtime telemetry. Advisory `soleur:gdpr-gate` disclaimer recorded: *This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.* Corpus freshness verified (`2026-12-07`, 16 days <= 30d).

## Acceptance Criteria

### Functional Requirements

- [ ] **AC1 — Live visibility & OAuth coupling verified read-only:** `scripts/restrict-ops-github-app.sh --stage audit` reads live `GET /app`, paginated `GET /app/installations`, `GET /repos/jikig-ai/soleur/installation`, unauthenticated `GET /apps/soleur-ai`, and live `api.soleur.ai/auth/v1/authorize?provider=github`, printing strictly neutral boolean/enum tokens (`visibility=...`, `owning_org_installed=...`, `soleur_repo_installed=...`, `external_installations_present=...`, `oauth_decoupled_from_ops=...`, `doppler_oauth_decoupled_from_ops=...`). *(Impl: `scripts/restrict-ops-github-app.sh › collect_posture`)*
- [ ] **AC2 — Runtime fail-closed ops allowlist on all ops chokepoints:** `apps/web-platform/server/github/ops-bindings.ts` exports `OPS_ALLOWED_ACCOUNT_IDS = [145963795] as const`, `OpsBindingState`, `isAllowedOpsInstallationAccount` (using `.some(...)`), `isOpsInstallationAllowed` (bounded 2-retry via `../github-retry`, `createAppJwt("ops")` outside fetch `try/catch`, 10m allowed TTL, 60s disallowed TTL, uncached `"unknown"`, state-keyed Sentry dedup with `installationId` omitted from `extra`), and `assertOpsInstallationAllowed` (throwing `OpsInstallationNotAllowedError` with `.code === "ops_installation_not_allowed"`). Every ops mint (`generateInstallationToken("ops", ...)` before `tokenCache.get`, `mintScopedInstallationToken("ops", ...)`, `createGitHubAppClient("ops", ...)`, `createProbeOctokit()`), ops helper (`installationEligible`, `findInstallationForLoginDetailed` with zero `ineligiblePersonalId` fallback for ops, `verifyInstallationOwnership`, `checkCallerCanCreateRepoUnder`, `findRepoInstallation`, `resolveOwningInstallationForRepoDetailed`), and `reproduce-gh-403.ts` refuses disallowed or suspended installations without breaking `145963795` ops workflows. *(Impl: `server/github/ops-bindings.ts`, `server/github/installation-errors.ts`, `server/github-app.ts`, `server/reachable-installations.ts`, `server/github/app-client.ts`, `server/github/probe-octokit.ts`, `scripts/spike/reproduce-gh-403.ts`)*
- [ ] **AC3 — Customer binding & `DOGFOOD_ACCOUNT_IDS` untouched, zero cross-App fallback:** `git diff origin/main -- apps/web-platform/server/github/customer-bindings.ts apps/web-platform/server/github/app-private-key.ts apps/web-platform/app/api/webhooks/github-customer/route.ts` is empty; `apps/web-platform/test/github-app-kind-isolation.test.ts` (`RAW_JWT_OR_CREDS_CALLERS`) and `apps/web-platform/test/github-url.test.ts` (`GUARDED_FILES`) both pass with `server/github/ops-bindings.ts` registered. *(Impl: `test/github-app-kind-isolation.test.ts`, `test/github-url.test.ts`)*
- [ ] **AC4 — Unsuppressible ops posture drift checks & OAuth `client_id` decoupling in drift guard:** `cron-github-app-drift-guard.ts › probeDriftGuard()` enforces `ops_slug_mismatch`, single-fetch `GET /app/installations` + `ops_external_installation` (neutral detail, pre-suppression, pre-manifest-diff, `null`-element safe, case-insensitive `Link` check), and unauthenticated `GET /apps/soleur-ai` visibility check (`404` ok, `200` -> `ops_app_public` `ci/auth-broken`, other -> `ops_visibility_probe_failed` `ci/guard-broken` with digit-only rate-limit header & control-char strip, pre-suppression), preserves `step.run` replay compatibility and `errorCarriesLeak` across all 3 catch blocks, and `probeCustomerDriftGuard()` owns `OAUTH_PROBE_GITHUB_CLIENT_ID` (`missing_expected_client_id`, `client_id_mismatch`). *(Impl: `server/inngest/functions/cron-github-app-drift-guard.ts`)*
- [ ] **AC5 — Zero-downtime OAuth cutover readiness:** `github-app-customer-manifest.json` carries the 3 canonical `callback_urls`; `github-app-manifest.json` carries `"callback_urls": []` and `"public": false`; `github-app-manifest-parity.test.ts` locks both; `cron-oauth-probe.ts › buildIssueBody()` references `soleur-customer` and validated `OAUTH_PROBE_GITHUB_CLIENT_ID`; `apps/web-platform/supabase/scripts/configure-auth.sh --github-oauth-only` patches only GitHub OAuth via `SUPABASE_ACCESS_TOKEN` without requiring `RESEND_API_KEY` or email templates, fails hard (`exit 1`) on non-2xx (status + byte length only, no raw error body) or missing/invalid GitHub credentials, and preserves default-mode behavior. *(Impl: `infra/github-app-*.json`, `server/inngest/functions/cron-oauth-probe.ts`, `supabase/scripts/configure-auth.sh`)*
- [ ] **AC6 — Safe staged restriction & verification script:** `scripts/restrict-ops-github-app.sh` uses `scripts/lib/bearer-curl.sh` (`bc_curl`), strict canonical origin pinning (loopback-only test seam), separate unauthenticated `--max-redirs 0` curl helper, and shared `collect_posture()` to implement `--stage audit`, `--stage prune-external [--apply]` (dry-run default, hard refusal to delete `145963795`, HTTP `204` verification, post-prune readback), `--stage pre-private-check` (fail-closed on owning org, external installs, live Supabase `Location` origin+path + single `client_id`, and Doppler `GITHUB_CLIENT_ID`/`OAUTH_PROBE_GITHUB_CLIENT_ID`), and `--stage verify-private` (`GET /apps/soleur-ai` `404` + all pre-private checks). Registered in all 4 manifests (`scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-shard-legs.tsv`, `scripts/suite-durations.tsv` with non-default `floor` ms `!= 1734`). *(Impl: `scripts/restrict-ops-github-app.sh`, `scripts/restrict-ops-github-app.test.sh`)*
- [ ] **AC7 — Architecture & runbooks synchronized:** `ADR-350` carries `Amendment 2026-12-23 (#14428)` (distinguishing merged guards from live O1 holds); `model.c4` (`api -> github` edge) + regenerated `model.likec4.json` pass C4 syntax, render, canonical-mirror, and count-parity tests; `github-app-drift.md`, `github-app-callback-audit.md`, and `github-app-provisioning.md` document the new modes, `soleur-customer` OAuth ownership, and `scripts/restrict-ops-github-app.sh`. *(Impl: `ADR-350`, `model.c4`, `model.likec4.json`, runbooks)*

### Non-Functional Requirements

- [ ] **NFR-Security & Neutrality:** Zero historical external-installation counts, zero third-party account IDs/logins, zero non-public repo names, and zero secret material in committed files, commit messages, PR body, runtime telemetry, drift-guard issue/email bodies, or script stdout/stderr (checked via diff grep excluding only public constants `145963795`, `3261325`, `6267529`, `Iv23li9p88M5ZxYv1b7V`, `Iv23lifGzTlhd7BKUF8c`, `ifsccnjhymdmidffkzhl`).
- [ ] **NFR-Legal Boundaries:** `git diff origin/main -- docs/legal knowledge-base/legal` is empty (`P-4` untouched).
- [ ] **NFR-Register Assessment (`knowledge-base/engineering/architecture/nfr-register.md`):** Touches `API Routes` (`api`) and `Auth Module` (`auth`) security & observability; preserves `NFR-001` structured Pino/Sentry logging and `NFR-003` Sentry monitor check-ins without adding unbounded latency (cached 10-min ops binding TTL, ~6 req/hr).

### Quality Gates

- [ ] **Vitest suites green (`apps/web-platform`):** `ops-bindings.test.ts`, `github-url.test.ts`, `github-app-kind-isolation.test.ts`, `github-app-manifest-parity.test.ts`, `oauth-probe-contract.test.ts`, `configure-auth-argv.test.ts`, `cron-github-app-drift-guard.test.ts`, `cron-oauth-probe.test.ts`, `probe-octokit-retry.test.ts`, `app-client.test.ts`, all 13 updated `github-app-*.test.ts` + `kb-sync-list-pull-requests.test.ts`, and C4 tests (`c4-code-syntax.test.ts`, `c4-render.test.ts`, `c4-canonical-mirror.test.ts`).
- [ ] **Shell & repo-gate suites green:** `bash scripts/restrict-ops-github-app.test.sh`, `bash scripts/lint-orphan-test-suites.sh`, `bash plugins/soleur/test/scripts-shard-totality.test.sh`, `bash plugins/soleur/test/c4-count-parity.test.sh`, `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main`, `python3 scripts/lint-guard-contract.py <plan-file>`, and `npm run typecheck && npm run lint` in `apps/web-platform`.
- [ ] **Post-merge live cutover tracking (O1):** Because live GitHub App settings (`soleur-customer` callbacks + client secret, `soleur-ai` Make-private under sudo-mode 2FA) and live production mutations (`Doppler soleur/prd` OAuth values, `configure-auth.sh --github-oauth-only`, `scripts/restrict-ops-github-app.sh --stage prune-external --apply`) require explicit production-mutation authorization + 2FA entry, `soleur:ship` tracks O1 via an open `action-required` / `follow-through` issue with `Tracks #NNNN` in the PR body and a committed verification follow-through referencing `scripts/restrict-ops-github-app.sh --stage verify-private`.

## Test Scenarios

### Unit Tests (`unit`)

- **T1 (`unit` — `ops-bindings.test.ts`, fake timers):** Given an ops installation owned by `145963795` with `suspended_at: null`, when `assertOpsInstallationAllowed` is called, then it resolves, caches `"allowed"` for 10 min, and makes zero second HTTP calls within the TTL.
- **T2 (`unit` — `ops-bindings.test.ts`, fake timers):** Given an ops installation owned by synthetic external account `999999999`, OR `145963795` with `suspended_at != null`, OR top-level `id !== installationId`, when `assertOpsInstallationAllowed` is called, then it throws `OpsInstallationNotAllowedError` with `.code === "ops_installation_not_allowed"`, caches `"disallowed"` for 60s, and emits neutral `reportSilentFallback` (`tags`/`extra` containing `{ state, reason }` only, zero `installationId`/logins).
- **T3 (`unit` — `ops-bindings.test.ts`, fake timers):** Given transient HTTP `401` then `200` (or `503` then `200`, or network error then `200`), when `assertOpsInstallationAllowed` runs, then it retries (`500ms`/`1000ms` via fake timers) with a fresh App JWT and succeeds; given missing `GITHUB_APP_ID`/`GITHUB_APP_PRIVATE_KEY`, `AppCredentialsMissingError` throws immediately without retry; given 3 consecutive transient failures, it throws `OpsInstallationNotAllowedError` (`"unknown"`), does NOT cache `"unknown"`, and clears state-keyed dedup on subsequent `"allowed"`.
- **T4 (`unit` — `github-app-kind-isolation.test.ts` + `github-url.test.ts`):** Given synthetic unbound/external installation IDs across all 4 ops mint paths (`generateInstallationToken("ops", ...)`, `mintScopedInstallationToken("ops", ...)`, `createGitHubAppClient("ops", ...)`, `createProbeOctokit()`), when each runs, then all 4 reject with `OpsInstallationNotAllowedError` before any `/access_tokens` POST, cached ops tokens are refused once the 10-min binding TTL expires, and both census suites pass with `server/github/ops-bindings.ts` registered.
- **T5 (`unit` — `github-app-verify-installation-ownership.test.ts`, `github-app-find-installation.test.ts`, `github-app-repo-authz.test.ts`):** Given `kind: "ops"` and an external personal/org installation, `verifyInstallationOwnership("ops", ...)` returns `{ verified: false, status: 403 }` (never 502), `findInstallationForLoginDetailed("ops", ...)` returns `{ installationId: null, degraded: false }` (never returning `ineligiblePersonalId`), `checkCallerCanCreateRepoUnder("ops", ...)` refuses personal external installs, and `findRepoInstallation("ops", ...)` returns `not-found`.
- **T6 (`unit` — `cron-github-app-drift-guard.test.ts`):** Given ops `GET /app/installations` returning `[145963795, 999999999]` (with synthetic external login `"ext-org-sentinel"` and install ID `777777`) AND active `MANIFEST_DRIFT_SUPPRESS_UNTIL` AND app-level `permission_unexpected_grant`, when `cronGithubAppDriftGuardHandler` runs, then it fails with `failureMode: "ops_external_installation"`, `failureLabel: "ci/auth-broken"`, and neither issue body nor Resend email contains `777777`, `999999999`, `"ext-org-sentinel"`, or any installation count; a `null` element returns `installation_list_shape_unparseable` without crashing.
- **T7 (`unit` — `cron-github-app-drift-guard.test.ts`):** Given ops `GET /app` returning a mismatched slug (with active `MANIFEST_DRIFT_SUPPRESS_UNTIL`), it fails with `ops_slug_mismatch` (`ci/auth-broken`); given owning-org-only installations and unauthenticated `GET /apps/soleur-ai` returning `200` (with active `MANIFEST_DRIFT_SUPPRESS_UNTIL`), it fails with `ops_app_public` (`ci/auth-broken`); returning `403` or `302` or network error fails with `ops_visibility_probe_failed` (`ci/guard-broken`, control-char sanitized); returning `404` passes.
- **T8 (`unit` — `cron-github-app-drift-guard.test.ts`):** Given `probeDriftGuard` throwing an error whose `.cause` or `.request.headers.authorization` contains a synthetic JWT (across `GET /app`, `GET /app/installations`, or visibility probe catches), when `cronGithubAppDriftGuardHandler` runs through `runLikeInngest`, then it routes to `leak_tripwire_fired` (`security/leak-suspected`), and pre-change memoized `DriftResult` payloads still replay cleanly.
- **T9 (`unit` — `cron-github-app-drift-guard.test.ts`):** Given provisioned customer App with missing or mismatched `OAUTH_PROBE_GITHUB_CLIENT_ID`, when `cronGithubAppDriftGuardHandler` runs, then `probeCustomerDriftGuard` emits `missing_expected_client_id` (`ci/guard-broken`) or `client_id_mismatch` (`ci/auth-broken`), while unprovisioned customer App still skips cleanly.
- **T10 (`unit` — `github-app-manifest-parity.test.ts` & `cron-oauth-probe.test.ts`):** Given both manifests, ops has `public: false` and `callback_urls: []`, customer has `public: true` and exact 3 canonical `callback_urls`, and `cron-oauth-probe` callback drift issue bodies reference `soleur-customer` and active `OAUTH_PROBE_GITHUB_CLIENT_ID` (never `soleur-ai`).
- **T11 (`unit` — `configure-auth-argv.test.ts`):** Given `--github-oauth-only`, `configure-auth.sh` succeeds without `RESEND_API_KEY` or templates (issuing exactly 1 GitHub provider PATCH with secret off argv), exits `1` on HTTP `500` (printing status + byte length only, zero raw error body) or missing/invalid `GITHUB_CLIENT_ID`/`GITHUB_CLIENT_SECRET`, exits `2` on unknown flag, and keeps default-mode warning exit `0` unchanged.

### Integration Tests (`integration`)

- **T12 (`integration` — `scripts/restrict-ops-github-app.test.sh`):** Against a local synthesized loopback Python HTTP mock server (reaped on `EXIT`/`INT`/`TERM` with `wait`, asserting **absence** of `Authorization` on `GET /apps/soleur-ai` and `api.soleur.ai/auth/v1/authorize`, and **presence** of valid Bearer JWT on authenticated routes), verify:
  - `--stage audit` prints all 6 exact neutral `key=value` tokens (`visibility=`, `owning_org_installed=`, `soleur_repo_installed=`, `external_installations_present=`, `oauth_decoupled_from_ops=`, `doppler_oauth_decoupled_from_ops=`) across public/private, external-present/absent, and OAuth-coupled/decoupled permutations with zero external IDs/logins/counts in stdout/stderr.
  - `--stage prune-external` dry-runs without issuing `DELETE`; `--stage prune-external --apply` paginates `Link: rel="next"`, deletes external installs (expecting `204`), NEVER deletes `145963795`, fails closed on missing owning org, malformed `bool`/null `account.id`, off-origin/userinfo/dot-segment `Link` URL, non-loopback test-seam URL, or non-204 delete, and re-verifies post-prune state.
  - `--stage pre-private-check` exits non-zero whenever external installs exist, `soleur_repo_installed=false`, Supabase `Location` has wrong host/path or `ops_client_id`, or Doppler `GITHUB_CLIENT_ID`/`OAUTH_PROBE_GITHUB_CLIENT_ID` mismatch; exits `0` on compliant fixtures (must-PASS control).
  - `--stage verify-private` exits non-zero when `GET /apps/soleur-ai` returns `200` or `403`, and exits `0` only on `404` + owning org installed + `soleur_repo_installed=true` + zero external installs + OAuth decoupled (must-PASS control).
  - Xtrace refusal (`bash -x`) exits `78`; `--apply` on non-prune stage exits `2`; tmpfs PEM files are shredded on exit.
- **T13 (`integration` — repo guards):** `bash scripts/lint-orphan-test-suites.sh`, `bash plugins/soleur/test/scripts-shard-totality.test.sh`, `bash plugins/soleur/test/c4-count-parity.test.sh`, and `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main` all exit `0`.

## Non-Goals & Follow-Throughs

- **Non-Goals:** Widening `DOGFOOD_ACCOUNT_IDS`; editing `docs/legal/*`, `knowledge-base/legal/*`, or `P-4`; adding a 3rd GitHub App; renaming `soleur-customer` (optional description copy polish noted by CPO as a separate non-blocking hygiene item); enrolling customer private-key rotation (`#14426`) or ops webhook-align rotation (`#14427`).
- **Live Cutover Hold (O1, tracked post-merge via `action-required` / `follow-through` issue):**
  1. In `soleur-customer` App settings (GitHub sudo-mode 2FA), add the 3 canonical callback URLs, match `soleur-ai`'s Account email read permission, and generate a client secret; spot-check the `Soleur Customer` authorize screen (CPO condition #2).
  2. Update Doppler `soleur/prd` (`GITHUB_CLIENT_ID`, `GITHUB_CLIENT_SECRET`, `OAUTH_PROBE_GITHUB_CLIENT_ID`), run `apps/web-platform/supabase/scripts/configure-auth.sh --github-oauth-only`, restart/redeploy `soleur-web-platform`, trigger `cron-oauth-probe`, and verify a live private-email GitHub login.
  3. Authorize `scripts/restrict-ops-github-app.sh --stage prune-external --apply`, then run `--stage pre-private-check` (must exit `0`; CPO condition #1).
  4. In `soleur-ai` Advanced settings (GitHub sudo-mode 2FA), select **Make private** ("Only on this account"), then run `scripts/restrict-ops-github-app.sh --stage verify-private` and trigger `cron-github-app-drift-guard` + `cron-oauth-probe`.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only `TBD`/`TODO`/placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6.
- `apps/web-platform/bunfig.toml` ignores tests; always run Vitest via `./node_modules/.bin/vitest run ...` in `apps/web-platform`, never `bun test`.
- `apps/web-platform/test/github-app-kind-isolation.test.ts` (`RAW_JWT_OR_CREDS_CALLERS`) and `apps/web-platform/test/github-url.test.ts` (`GUARDED_FILES`) enforce exact-set censuses; `server/github/ops-bindings.ts` must be registered in both.
- `scripts/suite-durations.tsv` rejects default weight `1734` for subprocess-spawning `*.test.sh` suites; commit an honest non-default `floor` ms (e.g., measured runtime or `1740`) and verify with `plugins/soleur/test/scripts-shard-totality.test.sh`.
- Keep all commit messages, PR body, issue bodies, telemetry `extra`, and script output strictly neutral — squash-merge preserves branch commit bodies on `main`.
