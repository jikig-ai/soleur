---
title: "feat: Wave 3B PR 2 — fail-closed ops/customer GitHub App runtime split and customer webhook ingress"
date: 2026-12-17
slug: feat-wave-3b-pr2-customer-app-runtime-split
branch: feat-one-shot-wave-3b-pr2-customer-app-runtime
issue: 13980
pr: 14324
lane: cross-domain
type: feat
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
spec: knowledge-base/project/specs/archive/20261216-192451-feat-wave-3b-ops-security-github-app/spec.md
brainstorm: knowledge-base/project/brainstorms/archive/20261216-192451-2026-12-16-wave-3b-ops-security-github-app-brainstorm.md
adr: ADR-350
---

# feat: Wave 3B PR 2 — fail-closed ops/customer GitHub App runtime split and customer webhook ingress

## Enhancement Summary

**Deepened on:** 2026-12-17
**Sections enhanced:** Overview, Files to Create, Files to Edit, Phases 1, 3, 4, 4b and 5, Production Envelope, Observability, Guard Contract (Guards 1–3), Acceptance Criteria, Test Scenarios, Domain Review (Legal)
**Research agents used:** a verify-the-negative and stale-symbol audit; `security-sentinel`; `learnings-researcher`; `framework-docs-researcher`. Forks were ruled by the CTO agent (D1–D4 in `decision-challenges.md`).

### Key Improvements

1. **A live bind-route identity gap found and routed.** It ships first, as a separate hotfix PR, and is tracked in a private security advisory (D1). This PR keeps the identity → binding → ownership order. Bound-not-owned and unbound get the same 403 body, and the bind routes are rate limited.
2. **Session gate moved to three anchors that actually run on every turn** (D2). These are `agent-runner` session entry, `cc-dispatcher` `dispatchSoleurGoInner` before the warm/cold branch, and `agent-on-spawn-requested` before `messages.create`. The earlier `buildAgentQueryOptions` placement was synchronous, ran after the clone and `syncPull`, and missed warm turns. The LLM-egress census widens beyond `query(`.
3. **The mint gate sits ahead of the `tokenCache` read.** A cached token lives for up to about 55 minutes and would otherwise outlive an unbind.
4. **The binding lookup is hard-wired to the customer JWT, with no `kind` parameter.** An ops-JWT lookup would classify the ops install as bound. A 403 or any other status maps to `unknown` (refused, never cached).
5. **Webhook hardening (D4):**
   - a shared pure `verifyWebhookSignature` and a byte-counted body cap (the current cap counts UTF-16 units);
   - an owner-id pre-filter;
   - refusal when the ops and customer secrets are equal;
   - a Sentry fingerprint for bad signatures;
   - the existing `feature=github-webhook` tag kept, so the founder-ambiguous alert keeps firing.
6. **Census and sentinel corrections:**
   - The writer census includes `disconnect`, and `setup`'s direct update moves onto the helper.
   - The sentinel ignores `null` clears.
   - A reverse `CUSTOMER_FILES` census row was added.
   - The CSRF-exempt list gains the new route.
   - AC15 now checks for the slug build-arg reader repo-wide.

### New Considerations Discovered

- Offboarding takes effect within 10 min per process, or at the redeploy (D3), not "within 60 s".
- Dropped symbols that live prescriptions still depended on were removed: the binding JSON, the Doppler map, the G1 rebind and `app-credentials.ts`. Stale tests T5 and T9 were rewritten. New tests T39–T49 were added.
- **Open question:** GitHub does not document the status code for `GET /app/installations/{id}` on a suspended installation, or whether suspension invalidates tokens already issued. Both readings fail closed under the classification in Phase 4b item 1 (`suspended_at` set → unbound; 403 → unknown), and D3's redeploy ordering does not rely on token invalidation.
- **Gate 4.9 deviation:** the `.pen` wireframe is committed under `knowledge-base/project/specs/.../design/`, not `knowledge-base/product/design/`. The planning phase may write only under `plans/` and `specs/`. Work Phase 0 step 0 moves it.

## Overview

Second slice of Wave 3B under the Segment B epic. PR 1 shipped the least-privilege customer GitHub App manifest, its Terraform-managed webhook secret, Tier-B key custody, the staged bootstrap, and the dual-App drift guard; the customer App now exists and its credentials are provisioned. This slice makes the runtime use it: an explicit, fail-closed choice between the internal ops App and the customer App for every token/JWT mint, a dedicated customer webhook ingress that only acts on installations bound to an approved design partner, rotation enrollment for the customer webhook secret, a GDPR gate pass, and the ADR-350 status flip.

**Prerequisite (deepen ruling D1, CTO agent 2026-12-17).** This PR depends on a separate, expedited hotfix PR off `main`, merged first: the bind routes must require a verified GitHub login before storing an installation. The finding is tracked in a private GitHub security advisory, not in this plan or any public issue, because the repo is public. This PR rebases onto the hotfix and adds only the binding-first layer on top.

## Research Insights

### Premise Validation (Phase 0.6)

- `#13980` (Segment B epic) is OPEN — this PR uses `Ref #13980`, never `Closes`.
- PR 1 `#14274` MERGED 2026-12-17T11:20:03Z (commit `6463814229`); ADR-350 is on `main` with `status: adopting` and its own text names this PR as the flip trigger.
- Draft PR `#14324` is OPEN on this branch. Open PR `#14308` (credential broker) edits `plugins/soleur/test/terraform-target-parity.test.ts` and `apps/web-platform/infra/ci-deploy.sh` — the parity-test edit here stays to the one array literal + one row-count line (rebase-conflict surface).
- Every cited path exists on `origin/main`: `server/github-app.ts` (1647 lines), `server/github/app-client.ts` (144), `app/api/webhooks/github/route.ts` (537), `scripts/key-rotate.sh` (1506), `.github/workflows/key-rotate.yml`, `random_id.customer_github_webhook_secret` + `doppler_secret.customer_github_app_webhook_secret` in `apps/web-platform/infra/github-app.tf`, `KR_OUT_OF_SCOPE_RANDOM_IDS` at `terraform-target-parity.test.ts` (the `const KR_OUT_OF_SCOPE_RANDOM_IDS` line).
- `/api/webhooks/github-customer` does NOT exist (only `github`, `resend-inbound`, `stripe` under `app/api/webhooks/`) — this is a build, not a fix.
- Collision pre-check (`collision-precheck.sh 13980`): no open PR names `#13980`; three foreign `test-all.sh` processes belong to an unrelated worktree (`feat-one-shot-14225-structural-residual-platform-seams`) — reported, not a duplicate of this work.
- The archived brainstorm lives at `knowledge-base/project/brainstorms/archive/20261216-192451-2026-12-16-wave-3b-ops-security-github-app-brainstorm.md` (the un-prefixed path in the brief was archived by PR 1).

### Property List (Phase 0.6b)

- **P1** — A GitHub App JWT or installation token is only ever minted with the credentials of the App the caller explicitly named; a missing credential for that App throws, never borrows the other App's credential.
- **P2** — A token minted for one App can never be served to a caller that named the other App (process-local caches are partitioned by App).
- **P3** — Customer-App webhook deliveries are authenticated with `CUSTOMER_GITHUB_APP_WEBHOOK_SECRET` only, at a route distinct from the ops route; neither route ever tries the other's secret.
- **P4** — A delivery (or a token mint) for a customer-App installation that is not bound to an executed Gate-A design partner causes no DB write and no LLM-bound dispatch.
- **P5** — The customer webhook secret has a rotation path (dispatchable rotation + gated verdicts), and the Terraform/rotation parity guard no longer exempts it.
- **P6** — ADR-350 truthfully reads `accepted` once the runtime split and the customer ingress are live.

### Cut List (Phase 0.6b)

- *Trial-HMAC of both secrets on `/api/webhooks/github`* → P3 → cut (ADR-350 Decision 4 already rejects it; a dedicated route buys the property).
- *New credential reader for customer PEM normalization* → P1 → cut: `server/github/app-private-key.ts` (`normalizeAppPrivateKey`, `readAppId`) already covers it.
- *New env-name-parameterized JWT Octokit for the drift guard* → P1 → cut: `probe-octokit.ts` `createAppJwtOctokit({ appIdEnv, privateKeyEnv })` already exists (PR 1).
- *New dedup table for customer deliveries* → P4 → cut: `processed_github_events(delivery_id PK)` is App-agnostic (delivery GUIDs are globally unique); drop-before-dedup already guarantees unbound drops write nothing.
- *Feature flag around the split* → P1 → cut (ADR-350 Alternatives rejects `FLAG_CUSTOMER_GITHUB_APP`: it retains an ops fallback).

### Key repo paths

- **Credential readers (three, all `GITHUB_APP_*`):** `server/github-app.ts` `getAppId`/`getPrivateKey`/`createAppJwt`/`getAppSlug` (module-global `cachedSlug`, `tokenCache` keyed by `installationTokenCacheKey(installationId, permissions, repositories)` with no App identity); `server/github/app-client.ts` `createGitHubAppClient` (`APP_ID_ENV`/`PRIVATE_KEY_ENV` constants, per-call `new App(...)`); `server/github/probe-octokit.ts` `createProbeOctokit` (hard-reads `GITHUB_APP_*`; ops-only) / `createAppJwtOctokit` (env-name-parameterized, used by the drift guard).
- **Customer callers of `github-app.ts`:** `app/api/repo/{app-info,create,detect-installation,install,repos,setup}/route.ts`, `server/cc-dispatcher.ts`, `server/cc-effective-installation.ts`, `server/egress-chain.ts` (`mintScopedInstallationToken`/`revokeInstallationToken`), `server/git-auth.ts`, `server/github-api.ts`, `server/github-tools.ts`, `server/kb-sync-side-pr.ts` (dynamic import), `server/reachable-installations.ts`, `server/workspace.ts`, `server/session-sync.ts`, `server/workstream/get-workstream-issues.ts` (`getAppSlug` for `[bot]` attribution), `server/inngest/functions/cron-workspace-sync-health.ts`.
- **Customer callers of `app-client.ts`:** `app/api/dashboard/today/[id]/undo/route.ts`, `server/inngest/functions/agent-on-spawn-requested.ts`, `server/workstream/mutate-workstream-issue.ts`.
- **Ops callers:** `server/inngest/functions/_cron-shared.ts` (`mintInstallationToken`), `cron-community-monitor.ts` (`getAppSlug` as PATCH-author gate), `oneshot-gdpr-gate-50d-eval.ts`, `server/watchdog-dispatch-clock.ts`, and every `probe-octokit.ts` consumer (`cron-bug-fixer`, `cron-content-generator`, `cron-kb-template-health`, `cron-oauth-probe`, `cron-stale-deferred-scope-outs`, `cron-github-app-drift-guard`).
- **Installation binding:** `public.workspaces.github_installation_id` (migration `079_workspace_repo_ownership_schema.sql`, column revoked from `authenticated`, read via SECURITY DEFINER `resolve_workspace_installation_id` wrapped by `server/resolve-installation-id.ts`); written by `app/api/repo/install/route.ts` and `app/api/repo/setup/route.ts`. Every existing row holds an OPS-App (`soleur-ai`) installation id — GitHub installation ids are per-App, so a customer-App JWT 404s on them.
- **Install URL:** `app/(auth)/connect-repo/page.tsx` builds `https://github.com/apps/${appSlug}/installations/new` from `/api/repo/app-info` (`getAppSlug`, ops JWT) with a client constant fallback `NEXT_PUBLIC_GITHUB_APP_SLUG ?? "soleur-ai"` (build-time inlined via `Dockerfile` + `reusable-release.yml`).
- **Ops webhook:** `app/api/webhooks/github/route.ts` inlines `readWebhookSecret`, `MAX_WEBHOOK_BODY_BYTES` (1 MiB, measured in UTF-16 units), `verifySignature` (`timingSafeEqual`), `claimDedupRow`/`releaseDedupRow` (ADR-036 drop-before-dedup), founder resolution (`resolveSoloFounderForInstallation`), `isGranted`, and `sendInngestWithRetry`. Drop filters return before any write.
- **No partner/Gate-A concept exists in code or DB** (grep of `design_partner|designPartner|gate_a|partner|CUSTOMER_GITHUB` across `app/ server/ lib/ supabase/`); the only Gate-A source of truth is `knowledge-base/legal/customer-dpa-register.md` (`executed_rows: 0`).
- **Key rotation:** `scripts/key-rotate.sh` `KR_GATE_TABLE` (16 rows) / `KK_COPIES` / `KK_KEYS`, with `github_webhook_secret` special cases (`kk_chk_webhook_ready`, `kk_chk_owner_step`, `owner_step_pending` verdict, `kk_consequence`, `kk_degrade`, `kr_converge_cmd`); `.github/workflows/key-rotate.yml` `key` choice list + `webhook_patch_ready` input; `apps/web-platform/infra/key-rotate-workflow.test.sh` pins (`KEYS`/`ROTATABLE` literals, A-series options JSON, `B14` 16-row count `16|7|9`, `C2.14b` redeploy-key set, `CONSEQ` map); `terraform-target-parity.test.ts` `expect(real.rows.length).toBe(16)`; runbook `knowledge-base/engineering/operations/runbooks/key-rotation.md`.

### Institutional learnings applied

- `integration-issues/2026-12-16-github-app-customer-manifest-public-and-org-conversion.md` — the customer App is `public: true`; access control MUST be the installation-binding allowlist (P4), not GitHub visibility.
- `2026-06-09-cron-containment-retriage-and-token-cache-scope-collision.md` — a cache keyed on too little cross-serves tokens; App identity joins the key (P2).
- `runtime-errors/2026-04-28-module-load-throw-collapses-auth-surface.md` — credential validation stays at call time; no module-scope throw for a missing `CUSTOMER_*` var (one missing var must not 500 every route that imports `github-app.ts`).
- `bug-fixes/2026-12-07-pino-mirror-dedupe-swallows-sentry-fallback-ops.md` — pass `{ name, message }` (not an `Error`) to `reportSilentFallback`; no `log.error({ err })` immediately above it.
- `test-failures/2026-05-20-vitest-unstub-does-not-clear-process-inherited-env-vars.md` — set/delete every `GITHUB_APP_*` and `CUSTOMER_GITHUB_APP_*` key explicitly per test; `doppler run` inherits real values.
- `security-issues/2026-06-04-concierge-403-wrong-installation-and-owner-match-needs-entitlement-gate.md` and `integration-issues/2026-06-18-multi-workspace-per-installation-breaks-founder-resolve-and-ready-clone.md` — one installation maps to many workspaces; binding decisions key on the installation, resolution keys on `(installation_id, repo_url)`.
- `best-practices/2026-07-15-silent-fallback-masked-a-dead-primary-for-14-days.md` — alarm on the refusal path itself (a customer-kind refusal is a Sentry event, not a quiet `null`).
- `2026-06-17-terraform-target-parity-test-guards-only-terraform-data-subset.md` — the KR Guard 5 block is the only parity surface that sees `random_id`; name the enrollment explicitly.

### CLAUDE.md / AGENTS conventions in play

`hr-github-app-auth-not-pat`, `cq-silent-fallback-must-mirror-to-sentry`, `hr-gdpr-gate-on-regulated-data-surfaces`, `hr-observability-as-plan-quality-gate`, `hr-type-widening-cross-consumer-grep` / `cq-union-widening-grep-three-patterns` (a required `appKind` param widens every call site), `cq-nextjs-route-files-http-only-exports` (the new `route.ts` exports only `POST`), `cq-write-failing-tests-before`, `cq-test-fixtures-synthesized-only`, client/server import boundary (`apps/web-platform/server/README.md`).

### Technical rulings (CTO agent, 2026-12-17)

All forks are persisted in `knowledge-base/project/specs/feat-one-shot-wave-3b-pr2-customer-app-runtime/decision-challenges.md`. Summary:

- **F1 hard cutover, binding set as the switch.** Every customer caller uses `"customer"` only; no per-row kind column, no RPC change. An unbound installation throws `InstallationNotBoundError` before any token mint. Measured prod (CTO, service-role counts only): 5 workspace rows hold an installation id — 4 on ops installation `122213433` (jikig-ai, dogfood), 1 on an installation whose owner is unverified.
- **F2 split binding record (superseded by S1: the binding is the `DOGFOOD_ACCOUNT_IDS` code constant; no JSON, no Doppler map).** Committed `apps/web-platform/server/github/customer-bindings.json` = gate-a register Record IDs (no GitHub identifiers; empty today) + one `internal-dogfood` entry pinned to jikig-ai account id `145963795`. Gate-a runtime identifiers come from Doppler prd `CUSTOMER_GITHUB_APP_BINDINGS` (`record_id → {installation_id, account_id}`), absent in this PR → empty gate-a set. The account id is only ever read from `GET /app/installations/{id}` (customer JWT), never from a payload.
- **F3 three chokepoints, one predicate (widened to five by G4 and G5 below)** (`assertCustomerInstallationBound`): customer webhook (after HMAC, before any DB access), `POST /api/repo/install` + `POST /api/repo/setup` (before the `github_installation_id` write), and inside every customer-kind installation-token mint.
- **F4 shared webhook handler factory**; customer route = binding gate + the unchanged ADR-036 pipeline, event table limited to the customer App's subscribed events (`issues`, `pull_request`, `push`, `workflow_run`).
- **F5 required leading positional `kind: AppKind`** on every exported credential-reading function; `tokenCache` key and `cachedSlug` partitioned by kind.
- **F6 (superseded by S4: the build arg is deleted and `page.tsx` gets the constant)**: no `page.tsx` edit; build-arg literal `NEXT_PUBLIC_GITHUB_APP_SLUG=soleur-customer`; ops slug fallback literal `"soleur-ai"`; customer slug fallback code constant `"soleur-customer"` with a throw on empty/`"soleur-ai"`.
- **C3 (CPO condition, CTO ruling (a))**: the install route's typed refusal `403 { code: "installation_not_bound", message }` is rendered on the connect page as a truthful, copy-only refusal state instead of the false "No changes were made to your GitHub account" interrupted state, and that ships in THIS PR. It is a UI-surface change, so the BLOCKING Product/UX gate applies: the wireframe is produced at plan Phase 2.5. Because `page.tsx` is now edited anyway, the planner folds in F6a (the `"soleur-ai"` client literal becomes `"soleur-customer"`). This is a mechanical consequence: CTO F6 rejected the `page.tsx` edit only because it tripped the gate.
- **Spec-flow round (G1–G11, CTO agent, 2026-12-17)**, which supersedes the narrower F2/F3 text above where they conflict:
  - **G1:** Reconnect rebinds through the existing re-setup path. When the stored id is unbound, the `detect-installation` stored-id branch falls through to discovery, and `setup` re-resolves the owning customer installation through the gate. No service-role rebind script.
  - **G2:** Add `members: read` to the customer manifest. The live permission edit comes before the jikig-ai install.
  - **G3:** Bind routes check the binding first, through the JWT-only account read. The `verifyInstallationOwnership` mint moves inside its try.
  - **G4:** `detect-installation` is chokepoint 4. `/api/repo/repos` and `/api/repo/create` return the typed code.
  - **G5:** A session-start chokepoint, keyed on the workspace's stored installation id, applies whenever a repo is connected, whether or not a mint happens.
  - **G6:** A gate-a entry requires `account_id`. `installation_id` is optional; if present, it must match. The refusal copy is neutral.
  - **G7:** `next.config.ts` redirects `/dashboard/repos` to `/connect-repo`.
  - **G8:** Add `soleur-customer[bot]` to the `cla.yml` allowlist.
  - **G9:** A typed `repo_create_unavailable`, with no `administration: write`.
  - **G10:** The not-eligible `ReconnectNotice` variant is deferred to the CPO follow-up.
  - **G11:** An ops-route installation-id allowlist, landed as its own commit after the verbatim refactor.

  The chokepoint count is therefore five: customer webhook, bind routes, `detect-installation`, customer mints, and session start.
- **Plan-review round (S1–S11, CTO agent, 2026-12-17)**. Authoritative wherever it conflicts with F2, F4, F6, G1, G6, G7 or G11 above:
  - **S1:** The binding set is the code constant `DOGFOOD_ACCOUNT_IDS = [145963795]`. The Gate-A Doppler path and register check are deferred to an issue that must land before Partner #1.
  - **S2:** The ops route verifies the HMAC, then drops every delivery. The pipeline moves to the customer route. This replaces G11 and the F4 factory.
  - **S3:** G1 is cut. Rebinding is Settings → Disconnect → Connect, and the C1 signal is the typed session and KB-sync refusal copy.
  - **S4:** The customer slug is a code constant, and the build arg is deleted. `appCredentials("customer")` refuses the ops id. The drift probe asserts the slug.
  - **S5:** One merged census, which keeps the `OPS_FILES` check.
  - **S6:** The manifest and live `setup_url` become `/connect-repo`. No redirect.
  - **S7:** No new key array; the existing case arms widen. Credentials live in `app-private-key.ts`.
  - **S8:** Start Fresh is hidden in this PR.
  - **S9:** No widening of the dogfood set.
  - **S10:** The binding cache has three states: bound for 10 min, unbound for ≤ 60 s, unknown never cached.
  - **S11:** One commit per slice. Rotation stays in this PR.
- **F7** agent-runnable `--stage webhook-align` in `scripts/bootstrap-customer-github-app.sh`; the customer rotation's `owner_step_pending` verdict names it.

## Research Reconciliation — Spec vs. Codebase

| Spec / brief claim | Reality | Plan response |
|---|---|---|
| FR5 lists `cc-effective-installation.ts`, `reachable-installations.ts`, `workspace.ts`, etc. as the customer caller set | Research found more: `app/api/repo/{app-info,create,detect-installation,install,repos,setup}`, `session-sync.ts`, `kb-sync-side-pr.ts` (dynamic import), `workstream/get-workstream-issues.ts` + `mutate-workstream-issue.ts` (`getAppSlug` bot attribution), and three `app-client.ts` callers | The authoritative set is whatever the compiler names once `kind` is a required parameter (Phase 2); the plan lists the known set and the compile step is the census |
| FR5: `probe-octokit.ts` consumers listed as ops callers needing a binding | `createProbeOctokit` already reads only `GITHUB_APP_*` and `createAppJwtOctokit` already takes env names (PR 1) | No change to `probe-octokit.ts` (Cut List) |
| ADR-350: "`.github/workflows/key-rotate.yml`" enrollment | `key-rotate.yml` hard-codes the `key` choice list and a `github_webhook_secret`-only `webhook_patch_ready` input; `key-rotate-workflow.test.sh` pins 16 rows / 7 keys / 4 redeploy keys | Enrollment touches the script tables, the workflow choice list, the workflow suite pins, the parity row count, and the runbook table |
| Brief: allowlist scoped to the webhook endpoint | LLM egress happens through agent sessions that mint tokens, not through the webhook; the App is `public: true` so anyone can install it and call `/api/repo/install` | Binding predicate enforced at the webhook, the bind routes, and the mint chokepoints (F3) |
| Brief: "missing customer credentials must error" | `getAppSlug()` falls back to `NEXT_PUBLIC_GITHUB_APP_SLUG ?? "soleur-ai"` and the connect page to the same literal — an ops fallback on the customer install URL | F6 removes every reachable ops fallback on the customer path |
| ADR-350: dogfood not mentioned | Operator's own workspaces are on the ops App installation on jikig-ai | `DOGFOOD_ACCOUNT_IDS = [145963795]` constant (S1) + operator install of `soleur-customer` on `jikig-ai/soleur` before deploy (F1b) |
| C4: GitHub webhook ingress | No `github -> api` webhook edge exists in `model.c4` (grep for `ADR-036`/`processed_github_events` returns nothing) | Add the inbound edge covering both routes (ADR/C4 section) |

## User-Brand Impact

- **If this lands broken, the user experiences:** a founder's connected repository stops syncing, and Concierge agents fail to read or write it (failed PR or issue creation, stalled KB sync), because a customer-kind mint refuses or the wrong App's credential is read. Or a Design Partner is sent to install the privileged `soleur-ai` App through the connect page. Or the operator's own dogfood workspace goes dark between deploy and reconnect, if the jikig-ai install of `soleur-customer` has not happened first.
- **If this leaks, the user's data / workflow is exposed via:** (1) an unbound third party installs the public `soleur-customer` App, and their repository content is cloned and sent to Anthropic by an agent session; or their webhook payload (org login, repo names, issue text) is persisted to `processed_github_events`, logs or Inngest. (2) A customer-kind call silently uses the ops App credential, which holds `administration:write`/`secrets:write`, and can rewrite a partner's Environment protections (ADR-030 Approach A / CLO C3). (3) A token cached for one App is served to the other.
- **Brand-survival threshold:** `single-user incident`
- **Sign-off & review gates:** `requires_cpo_signoff: true`. The CPO is consulted at plan time (see `## Domain Review`). `soleur:engineering:review:user-impact-reviewer` and `soleur:engineering:review:security-sentinel` are mandatory at review. `soleur:gdpr-gate` runs at plan Phase 2.7 and on the diff at work Phase 2 exit (brief item 4).

## Files to Create

The plan-review S-rulings (S1, S2, S4, S7) removed these from the original list: `customer-bindings.json`, `app-credentials.ts`, `github-webhook-handler.ts`, `customer-bindings-register-parity.test.ts` and `release-customer-app-slug-pin.test.ts`.

- `apps/web-platform/server/github/installation-errors.ts`: a leaf module with no imports. It holds `InstallationNotBoundError` (`name`, `code: "installation_not_bound"`) and `isInstallationNotBoundError(err: unknown)`.
- `apps/web-platform/server/github/customer-bindings.ts`:
  - `DOGFOOD_ACCOUNT_IDS = [145963795] as const` (S1);
  - `isCustomerInstallationBound(installationId)` and `assertCustomerInstallationBound(installationId)`, which return or refuse one of three states (S10):
    - `bound`, cached 10 min;
    - `unbound` (404 or `suspended_at`), cached ≤ 60 s;
    - `unknown` (5xx or network), never cached, and refused like unbound;
  - the account id comes only from its own `GET /app/installations/{id}` lookup on `createAppJwt("customer")` (Phase 4b item 1). Importing nothing from `github-app.ts` keeps the module free of import cycles.
- `apps/web-platform/app/api/webhooks/github-customer/route.ts`: exports only `POST`. It carries the existing ops webhook pipeline, MOVED here (S2): bounded read, HMAC with `CUSTOMER_GITHUB_APP_WEBHOOK_SECRET`, header checks, parse, event-table filter, the **binding gate**, then `claimDedupRow`, founder resolution, `isGranted` and `sendInngestWithRetry`. The customer event table (`issues`, `pull_request`, `push`, `workflow_run`) and other helpers live in a non-route module (`cq-nextjs-route-files-http-only-exports`).
- `apps/web-platform/test/server/github/app-credentials.test.ts`: covers `appCredentials` in `app-private-key.ts`.
- `apps/web-platform/test/server/github/customer-bindings.test.ts`: includes the `DOGFOOD_ACCOUNT_IDS` exactly-one-id pin, which carries over the former Guard 3 row 2.
- `apps/web-platform/test/server/webhooks/github-customer-route.test.ts`: the moved pipeline's cases plus the gate cases.
- `apps/web-platform/test/github-app-kind-isolation.test.ts`: the merged census (S5) and the cache-partition cases.
- `apps/web-platform/server/webhooks/verify-signature.ts` and `apps/web-platform/test/server/webhooks/verify-signature.test.ts`: the shared pure HMAC helper and byte-counted body read (D4-x; detail under Files to Edit).
- `apps/web-platform/server/webhooks/github-customer-pipeline.ts` (name indicative): the customer event table and the moved pipeline helpers, outside the route file (Phase 4b item 5).
- `apps/web-platform/test/helpers/mock-github-app.ts`: the typed `mockGithubApp()` helper used by the mock-assertion sweep (Phase 4b item 3).

## Files to Edit

**Runtime split (brief item 1):**

- `apps/web-platform/server/github-app.ts` — required leading `kind: AppKind` on `getAppSlug`, `getInstallationAccount`, `verifyInstallationOwnership`, `findInstallationForLogin`, `findInstallationByAccountLogin`, `findRepoOwnerInstallationForUser`, `generateInstallationToken`, `mintScopedInstallationToken`, `checkRepoAccess`, `getDefaultBranchHeadCommitAt`, `listInstallationRepos`, `createRepo`, `createPullRequest`, `findOpenPullRequest`, `listPullRequestsForHead`, `createIssue` (`revokeInstallationToken` is token-authenticated and stays kind-free). `getAppId`/`getPrivateKey` become `appCredentials(kind)`-backed. `appCredentials` and `createAppJwt(kind)` live in the existing `server/github/app-private-key.ts` (S7), with `AppKind` and `APP_SLUG_LITERAL`. `appCredentials("customer")` throws if the customer id equals `GITHUB_APP_ID` (S4). `tokenCache` key → `${kind}:${installationTokenCacheKey(...)}`; `cachedSlug` → `Record<AppKind, string | null>`. Customer-kind mints call `assertCustomerInstallationBound` before the JWT exchange. `getAppSlug("customer")` returns the constant `"soleur-customer"`; `getAppSlug("ops")` falls back to the literal `"soleur-ai"` (S4).
- `apps/web-platform/server/github/app-client.ts` — `createGitHubAppClient(kind, installationId, founderId)` reading `appCredentials(kind)`; customer kind asserts the binding before `getInstallationOctokit`.
- Customer callers → `"customer"`: `app/api/repo/{app-info,create,detect-installation,install,repos,setup}/route.ts`, `app/api/dashboard/today/[id]/undo/route.ts`, `server/cc-dispatcher.ts`, `server/cc-effective-installation.ts`, `server/egress-chain.ts`, `server/git-auth.ts`, `server/github-api.ts`, `server/github-tools.ts`, `server/kb-sync-side-pr.ts`, `server/reachable-installations.ts`, `server/workspace.ts`, `server/session-sync.ts`, `server/workstream/get-workstream-issues.ts`, `server/workstream/mutate-workstream-issue.ts`, `server/inngest/functions/agent-on-spawn-requested.ts`, `server/inngest/functions/cron-workspace-sync-health.ts`.
- Ops callers → `"ops"`: `server/inngest/functions/_cron-shared.ts`, `server/inngest/functions/cron-community-monitor.ts`, `server/inngest/functions/oneshot-gdpr-gate-50d-eval.ts`, `server/watchdog-dispatch-clock.ts`.
- `apps/web-platform/server/workstream/{get,mutate}-workstream-issue*.ts`: drop the `getAppSlug` call, which becomes dead code. Attribution uses `lib/workstream.ts` `isSoleurBotLogin(login)` over the static slug set (G8; spec-flow re-validation 7).
- `apps/web-platform/lib/repo-status.ts`: no change. G1 and C1's banner flip were cut by S3. The CPO C1 user-visible signal is the typed session and KB-sync refusal (G5), whose copy names Settings → Disconnect → Connect.
- `apps/web-platform/app/api/repo/install/route.ts`, `app/api/repo/setup/route.ts`: the check order is identity, then binding, then ownership. Identity: the caller's GitHub login comes from `resolveGithubLogin` (`server/github-login.ts`), the same helper `setup` already uses; no login returns a typed 403 `github_identity_required` before any network call or write, and the connect page routes that code into the existing `github-resolve` OAuth flow. This identity layer lands in the D1 hotfix PR; this PR keeps it and adds the binding layer. Binding: refuse with a typed 403 `installation_not_bound`, one shared message string for both routes, before the `github_installation_id` write, checked through `isCustomerInstallationBound` before ownership verification (G3). A bound installation that then fails ownership returns the same 403 `installation_not_bound` body, so the response never reveals which installation id is bound (D4-i). `install`, `setup` and `detect-installation` take a per-user `SlidingWindowCounter` limit (`server/rate-limiter.ts`, the disconnect route's pattern) (D4-ii).
- `apps/web-platform/server/github-app.ts` `verifyInstallationOwnership`: move the mint inside the try, and map `InstallationNotBoundError` to the typed 403 (G3).
- `apps/web-platform/app/api/repo/detect-installation/route.ts` (G4):
  - Chokepoint 4: check the binding before `writeRepoColsToWorkspace`. Unbound returns `{ installed: false, reason: "installation_not_bound" }` and writes nothing.
- `apps/web-platform/app/api/repo/repos/route.ts`, `app/api/repo/create/route.ts`:
  - Both return the typed `installation_not_bound` code when every reachable installation is unbound (G4).
  - `create` maps GitHub's 403 under kind `customer` to a typed `repo_create_unavailable` with an honest message (G9).
- `apps/web-platform/server/agent-runner.ts` (`startAgentSession`, `sendUserMessage`), `server/cc-dispatcher.ts` (`dispatchSoleurGoInner`), `server/inngest/functions/agent-on-spawn-requested.ts` (`resolve-installation` step): the session gate anchors (Phase 4b item 9, D2).
- `apps/web-platform/server/inngest/functions/github-on-event.ts`, `workspace-reconcile-on-push.ts`: a binding re-check at consumer entry, as a typed skip, because events queued before the cutover or replayed later can outlive an unbind (D4-vi).
- `apps/web-platform/server/workspace-repo-mirror.ts` `writeRepoColsToWorkspace`: the write-boundary sentinel (Phase 4b item 10). It applies to non-null `github_installation_id` values only; `null` clears (Disconnect, setup reap rollback, the S3 recovery path) pass with no lookup. It refuses even when `throwOnError` is unset, because detect-installation writes best-effort.
- `apps/web-platform/app/api/repo/setup/route.ts`: the direct `serviceClient.from("workspaces").update({ repo_url, github_installation_id })` write (around L275-279) moves onto `writeRepoColsToWorkspace`, so the sentinel sees it (deepen audit A17).
- `apps/web-platform/lib/auth/csrf-coverage.test.ts`: add `app/api/webhooks/github-customer/route.ts` to `EXEMPT_ROUTES` beside the ops route (HMAC-authenticated, no cookie session). Without it the every-POST-route CSRF test fails (deepen audit A21).
- `apps/web-platform/test/app-info-route.test.ts`, `test/server/inngest/cron-community-publication.test.ts`, `test/server/inngest/cron-community-monitor-publication-flow.test.ts`, `scripts/verify-required-secrets.test.sh`: drop or re-point their `NEXT_PUBLIC_GITHUB_APP_SLUG` fixtures (S4; deepen audit A23).
- `apps/web-platform/server/inngest/functions/cron-github-app-drift-guard.ts`: the customer probe asserts `slug === "soleur-customer"` (S4).
- `apps/web-platform/server/cc-dispatcher.ts`, plus every other agent entry that mounts a clone (census: `git grep` for `cc-dispatcher` and `agent-on-spawn-requested` callers, recorded in the PR body): a session-start `assertCustomerInstallationBound` on the workspace's stored installation id whenever `repoUrl` is connected. It runs before clone access, whether or not a mint happens. The refusal is typed and shows an honest message (G5).
- `apps/web-platform/lib/workstream.ts` `isSoleurBotLogin`: accept a slug set built from the static literals for both kinds, never from `getAppSlug()` (G8).
- `apps/web-platform/infra/github-app-customer-manifest.json`: `setup_url` becomes `https://${app_domain}/connect-repo` (S6). The live App's Setup URL is changed and read back in the G2a Playwright pass. No `next.config` redirect.
- `apps/web-platform/infra/github-app-customer-manifest.json` and `test/github-app-manifest-parity.test.ts`: add `members: read` (G2).
- `.github/workflows/cla.yml`: allowlist `soleur-customer[bot]` (bot user id 370316886, re-verified at Phase 0) (G8).
- Existing tests whose env or call signatures change (the compiler names them): `test/github-app-*.test.ts`, `test/github-api.test.ts`, `test/install-route.test.ts`, `test/app-info-route.test.ts`, `test/kb-sync-list-pull-requests.test.ts`, `test/workspace-delete-reap.test.ts`, `test/workspace-reap-guard.test.ts`, `test/server/github/app-client.test.ts`, `test/server/webhooks/github-route.test.ts`, `test/github-webhook-founder-attribution.test.ts`, `test/server/webhooks/webhook-push-dispatch.test.ts`, and the ~41 `vi.mock("@/server/github-app"…)` suites whose mocked call assertions gain the `kind` argument.

**Customer ingress (brief item 2):**

- `apps/web-platform/app/api/webhooks/github/route.ts` (S2, replaces G11 and the F4 factory): verify the HMAC with `GITHUB_APP_WEBHOOK_SECRET` through the shared `verifyWebhookSignature` helper, return 401 on failure (500 if the secret is unset), then return `200 { received: true }` and drop every delivery. No DB access and no Inngest send. `github-route.test.ts` is rewritten to this contract. Its pipeline cases move to `github-customer-route.test.ts`, together with an ops test that pins the remaining Sentry tags for the signature failure. Bad-signature `captureMessage` calls on both routes carry a fixed fingerprint so unauthenticated traffic collapses into one Sentry issue (D4-ix).
- `apps/web-platform/server/webhooks/verify-signature.ts` (new, pure): `verifyWebhookSignature(rawBody: Buffer, header: string | null, secret: string): boolean` (`sha256=` prefix, HMAC-SHA256 hex, length check, `timingSafeEqual`) plus `readBoundedBody(request, maxBytes)`: reject on `Content-Length` above the cap, then a byte-counted read. The current cap compares `rawBody.length` (UTF-16 units), not bytes. Both routes use it. It takes a secret value, never an env name, and makes no routing decision, so it is not the cut F4 factory (D4-x).

**Rotation enrollment (brief item 3):**

- `plugins/soleur/test/terraform-target-parity.test.ts` — remove `"customer_github_webhook_secret"` (and its trailing comment clause) from `KR_OUT_OF_SCOPE_RANDOM_IDS`; `expect(real.rows.length).toBe(16)` → `18`. Nothing else (rebase surface with `#14308`).
- `scripts/key-rotate.sh` — `KR_GATE_TABLE` +2 rows (`A|customer_github_webhook_secret|random_id.customer_github_webhook_secret|replace|delete,create`, `B|customer_github_webhook_secret|doppler_secret.customer_github_app_webhook_secret|target|update` — the doppler_secret has no `ignore_changes`, so Guard 5 derives `target|update`), `KK_COPIES` +1, `KK_KEYS` +1. The `github_webhook_secret` case arms (`kk_chk_webhook_ready`, the `kk_chk_owner_step` title regex, `kr_converge_cmd`, `kk_consequence`, `kk_degrade`) widen to `github_webhook_secret|customer_github_webhook_secret`. There is no new array (S7; a new array would also need `KK_SYMBOL_ARRAYS`). The `kk_redeploy_verdict` owner-step arm stays separate per key, because its text differs. The customer owner-step text names `bash scripts/bootstrap-customer-github-app.sh --stage webhook-align` plus "redeliver failed deliveries". Header comment key count updated.
- `.github/workflows/key-rotate.yml` — `key` options +`customer_github_webhook_secret`; `webhook_patch_ready` description covers both webhook keys.
- `apps/web-platform/infra/key-rotate-workflow.test.sh` — `KEYS`/`ROTATABLE` literals, A-series options JSON, `B14` (`16|7|9` → `18|8|10`), `C2.14b` redeploy set (4 → 5), `CONSEQ` map, and customer twins of `C2.16`/`C2.17`/`C6.10`/`C6.11`/`C7.9`.
- `scripts/bootstrap-customer-github-app.sh` + `scripts/bootstrap-customer-github-app.test.sh` — `--stage webhook-align` (preflight → PEM from `soleur-github-app/prd` and secret from `soleur/prd` into 0600 tmpfs, no argv secrets → existing `PATCH /app/hook/config` with bounded 401 retry → shred; idempotent and repeatable).
- `apps/web-platform/infra/github-app.tf` — comment-only update on `doppler_secret.customer_github_app_webhook_secret` (rotation is now `key-rotate.yml`).
- `knowledge-base/engineering/operations/runbooks/key-rotation.md` — customer key row in the per-key table, the order list, and the verdict table.

**Slug build-arg removal (S4, which supersedes F6 and F6b):**

- Delete the `NEXT_PUBLIC_GITHUB_APP_SLUG` build arg: the `Dockerfile` ARG, the `.github/workflows/reusable-release.yml` build-arg line, the `apps/web-platform/scripts/verify-required-secrets.sh` entry, and its test assertions.
- `server/github-app.ts` `getAppSlug`: no env read.
- `app/(auth)/connect-repo/page.tsx` `DEFAULT_GITHUB_APP_SLUG` becomes the plain literal `"soleur-customer"`.

**Connect-page refusal state (CPO C3, CTO ruling (a) — UI surface, BLOCKING Product/UX gate):**

- `apps/web-platform/app/(auth)/connect-repo/page.tsx`:
  - In the `/api/repo/install` failure branch (`if (!installRes.ok) { setState("interrupted"); … }`), parse the body. On `403` + `code === "installation_not_bound"`, set the server `message` and route to the not-bound refusal state. Every other failure keeps `"interrupted"`.
  - The slug becomes a plain literal (S4).
  - Hide Start Fresh in `page.tsx` and `components/connect-repo/choose-state.tsx` (S8). The customer App lacks `administration: write`, so creating a repo always fails.
- `apps/web-platform/components/connect-repo/failed-state.tsx` (or a sibling `not-bound-state.tsx` if `failed-state.tsx` cannot take the variant without structural change): a copy-only refusal variant per the wireframe. It says repo connection is currently limited to Soleur design partners, that the Soleur Customer App was installed on the user's GitHub account and how to remove it (link to `https://github.com/settings/installations`), and links to `https://soleur.ai/pricing/#apply`. The uninstall step is neutral per G6. There is no "Resume on GitHub".
- `apps/web-platform/components/connect-repo/types.ts`: the new state value, if one is added.
- Wireframe: produced at plan time under the specs directory because the orchestrator limited planning writes there. Work Phase 0 moved it to `knowledge-base/product/design/onboarding/connect-repo-installation-not-bound/connect-repo-installation-not-bound.pen`, including its screenshots and implementation brief.
- Tests: `apps/web-platform/test/connect-repo-not-bound-state.test.tsx`. A 403 `installation_not_bound` renders the refusal copy and has no "Resume on GitHub". Other non-ok statuses still render the interrupted state.

**ADR / runbook / C4 (brief item 4):**

- `knowledge-base/engineering/architecture/decisions/ADR-350-dual-github-app-ops-vs-customer-repos.md` — `status: accepted`, plus a dated amendment recording F1–F7 (binding set, five chokepoints, hard cutover, slug literals, webhook-align).
- `knowledge-base/engineering/architecture/diagrams/model.c4` (+ regenerated `model.likec4.json`) — `api -> github` dual-App clause `adopting` → `accepted` + binding gate; new inbound `github -> api` webhook-ingress edge.
- `knowledge-base/engineering/operations/runbooks/segment-b-takeover-offboarding.md`:
  - Binding a Gate-A partner requires the deferred Gate-A binding path (S1 follow-up issue), so the runbook states that and links the issue.
  - Offboarding: an agent-run `PUT /app/installations/{id}/suspended` with the customer JWT. It takes effect within 10 min per process (S10 bound TTL), or at the redeploy step, whichever comes first. The clone is reaped only after the redeploy health check, because the redeploy drops every per-process cache and every warm query (D3).
  - `--stage resolve-binding <installation_id>` resolves `account.id`.

## Open Code-Review Overlap

- `#2246` (kb polish; suggests moving `parseOwnerRepo` into `server/github-app.ts`): **Acknowledge.** It is a different concern, and folding it in widens a security-critical diff.
- `#3414` (Playwright E2E smoke for `/api/repo/create`): **Acknowledge.** The route changes signature only; E2E coverage belongs to its own PR.
- `#3243` (decompose `cc-dispatcher.ts`): **Acknowledge.** The one-line kind argument does not affect the decomposition.
- `#13854` (graded apply-line pins in other workflows; names `terraform-target-parity.test.ts`): **Acknowledge.** The edit here is two lines, in a different block (the parity test's own Guard 5 block; plan Guard 4).
- `#14135`, `#9188`, `#3739`, `#3351`, `#3564`, `#2961`, `#3242`: matched on shared path fragments only and are unrelated. **Acknowledge.**

## Implementation Phases

### Phase 0: Preconditions (read-only, before any code)

0. Move the plan-time wireframe into the design tree (completed 2026-12-18): `knowledge-base/product/design/onboarding/connect-repo-installation-not-bound/` now holds the `.pen`, its screenshots, and `implementation-brief.md`. `tasks.md` references the new path.
1. Classify the one prod workspace on an unverified installation (CPO C2 / decision row F1a). Mint an **ops** App JWT locally from Doppler (`doppler run -p soleur-github-app -c prd`), read-only. Call `GET /app/installations/<id>`. Record only `account.type` and whether `account.id == 145963795` in the PR body. Do not paste logins into the public PR. If the owner is not jikig-ai and not the operator, the F1a row escalates to the operator: notify the owner, or accept the loss of access, before merge.
2. Re-verify that the live `soleur-customer` App's events still equal `issues, pull_request, push, workflow_run` (`gh api apps/soleur-customer --jq .events`), so the customer event table (F4) matches.
3. Confirm that `soleur-customer` is installed on jikig-ai with selected repositories including `jikig-ai/soleur` (`gh api --paginate orgs/jikig-ai/installations --jq '.installations[] | select(.app_slug=="soleur-customer") | .repository_selection'`). If it is not installed, the F1b operator item stays open and blocks PR-ready.
4. In the G2a Playwright pass, before the install consent, save the live customer App's permissions with `members: read` and its Setup URL as `https://app.soleur.ai/connect-repo` (S6). Read both back: `gh api apps/soleur-customer --jq .permissions.members`, and the Setup URL from the settings page.
5. Do a service-role read of `id`, `repo_url` and workspace kind for the rows on ops installation `122213433`. Assert that the customer installation's repository selection covers every `repo_url`. Keep counts and repo names out of the public PR. Record any `repo_url` shared by two rows: `repo-connect-guard.ts` can return a 409 for the second connect, on any path. Also do a read-only check that none of these workspaces has held (unpublished) files. Disconnect deletes the workspace directory (`disconnect/route.ts`), and after the cutover held files can no longer be published (S3).
6. If step 1 finds the unknown installation belongs to the operator's personal account, it still gets Disconnect. `DOGFOOD_ACCOUNT_IDS` is not widened here (S9); widening needs its own PR.
7. Confirm that `soleur-customer[bot]` has user id `370316886` (`gh api users/soleur-customer%5Bbot%5D --jq .id`) before the CLA allowlist edit (G8).

### Phase 1: Failing tests first (`cq-write-failing-tests-before`)

Write the RED suites listed under `## Test Scenarios` before any production edit:

- `app-credentials.test.ts`
- `github-app-kind-isolation.test.ts`
- `customer-bindings.test.ts`
- `github-customer-route.test.ts`
- the session-gate census and refusal-message cases (G5, S3)
- the rewritten `github-route.test.ts` (ops verify-and-drop, S2)
- the `install`, `setup` and `detect-installation` refusal cases, binding checked first (G3, G4)
- the writer census and `writeRepoColsToWorkspace` sentinel cases (Phase 4b item 10)
- the mock-assertion sweep over the `github-app` mock suites (Phase 4b item 3)
- `connect-repo-not-bound-state.test.tsx` (C3)
- the bootstrap `webhook-align` and `resolve-binding` cases
- the key-rotate suite rows

Each Guard Contract mutation row gets its fixture here.

### Phase 2: `appKind` runtime split (brief item 1)

1. In the existing `server/github/app-private-key.ts`, add `AppKind`, `APP_SLUG_LITERAL`, `appCredentials(kind)` and `createAppJwt(kind)` (S7). Rewire `github-app.ts` private `getAppId`/`getPrivateKey` and `app-client.ts` to use them. `appCredentials("customer")` refuses an id equal to `GITHUB_APP_ID` (S4).
2. Add the required `kind` to every exported credential-reading function (list in `## Files to Edit`). Run `cd apps/web-platform && ./node_modules/.bin/tsc --noEmit` and treat its error list as the authoritative call-site census (`hr-type-widening-cross-consumer-grep`). Also grep all three patterns (`cq-union-widening-grep-three-patterns`): static imports, dynamic `import("…/github-app")` (`kb-sync-side-pr.ts`), and `vi.mock` factories. Then run the mock-assertion sweep (Phase 4b item 3).
3. Partition `tokenCache` by kind. `getAppSlug("customer")` returns the constant; `getAppSlug("ops")` keeps its `GET /app` read with the `"soleur-ai"` literal fallback, and its `cachedSlug` stays ops-only. Remove the `NEXT_PUBLIC_GITHUB_APP_SLUG` build arg and its checks (S4).
4. Sweep the callers to `"customer"` or `"ops"` per `## Files to Edit`. Bot attribution moves to `lib/workstream.ts` `isSoleurBotLogin(login)` over both static slugs (G8).

### Phase 3: Binding gate and chokepoints (brief item 2, part 1)

1. Create `installation-errors.ts` and `customer-bindings.ts`, with `DOGFOOD_ACCOUNT_IDS = [145963795] as const` (S1). The account id is read only from the module's own customer-JWT `GET /app/installations/{id}` lookup (Phase 4b item 1), which returns `{ account, suspendedAt }`, zod-parsed. The cache has three states (S10). The JWT-only path is ungated, so there is no recursion into the mint gate. The Gate-A partner path (Doppler map plus register check) is deferred to a follow-up issue, which must land before Partner #1 (S1).
2. Customer-kind mint gate: `generateInstallationToken`, `mintScopedInstallationToken` and `createGitHubAppClient` call `assertCustomerInstallationBound` first. A refusal throws `InstallationNotBoundError`, mirrored via `reportSilentFallback` with `{ name, message }` and debounced to once per installation per bundle-process (learning 2026-12-07).
3. Bind routes: `install`/`setup` check the binding FIRST (G3), then refuse before the DB write with a 403 `{ code: "installation_not_bound" }`. `verifyInstallationOwnership` moves its mint inside the try, and `VerifyResult` carries `code`. The connect page renders that code on the copy-only refusal state (C3), not on `"interrupted"`.
4. Session gate (G5, Phase 4b item 9, D2). The degrade branch was confirmed at plan time in two places: `cc-dispatcher.ts` treats a mint failure as non-fatal and skips the mint for `sandboxWrite === "none"` or broker-on, and `agent-runner.ts` `startAgentSession` starts the SDK on the clone without a token for the agent itself. An async `assertWorkspaceBound` runs at three anchors (item 9). The refusal is a `RepoNotReadyError` subclass with `reason: "installation_not_bound"`. Its message reads: "This project's GitHub connection isn't enabled for Soleur. Open Settings, choose Disconnect, then connect the repository again." That is the C1 signal (S3).
5. `detect-installation` chokepoint 4 (G4). `repos` and `create` return the typed codes (G4; G9 server-side only). `page.tsx` checks the code first for every source (Phase 4b item 15). Hide Start Fresh (S8).
6. The write-boundary sentinel in `writeRepoColsToWorkspace`, covering `cron-workspace-sync-health.ts` (Phase 4b item 10).
7. Customer manifest: `members: read` (G2) and `setup_url` `/connect-repo` (S6), plus the parity pins. The `cla.yml` allowlist (G8).
8. Make `session-sync.ts`, `cron-workspace-sync-health.ts` and `workspace-reconcile-on-push.ts` treat `InstallationNotBoundError` as a typed skip: one breadcrumb per workspace, no per-tick Sentry error. Make KB sync surface the S3 message.

### Phase 4: Webhook routes (brief item 2, part 2; S2)

1. Create `/api/webhooks/github-customer`. MOVE the existing ops pipeline there, in this order:
   - bounded read
   - HMAC with `CUSTOMER_GITHUB_APP_WEBHOOK_SECRET` only
   - missing-header checks
   - JSON parse
   - event-table filter (`issues`, `pull_request`, `push`, `workflow_run`; anything else is acknowledged and dropped pre-DB)
   - `installation.id` extract
   - **binding gate**
   - `createServiceClient()` and every existing step after it

   The dedup crash window is unchanged from ADR-036: `claimDedupRow` inserts first, a dispatch failure deletes the row (`releaseDedupRow`, failure tolerated), and a process crash between claim and dispatch loses that one delivery (GitHub does not redeliver a 2xx). Unbound deliveries never reach the claim.

   Before the binding gate, a cheap pre-filter drops deliveries whose `repository.owner.id` (or `installation.account.id` when `repository` is absent) is not in `DOGFOOD_ACCOUNT_IDS`, with no GitHub call; the positive decision still needs the lookup (D4-iv). The route returns 500 and reports to Sentry when `CUSTOMER_GITHUB_APP_WEBHOOK_SECRET` equals `GITHUB_APP_WEBHOOK_SECRET` (D4-v). Sentry tags keep `feature: "github-webhook"` and add `appKind: "customer"`, so the existing founder-ambiguous alert in `infra/sentry/issue-alerts.tf` keeps firing with no Terraform edit (D4-xi).

   Unbound deliveries return `200 { received: true }`. Their log line carries only `{ deliveryId, githubEvent, installationId, reason }`: no account login, no repository name, no body excerpt.
2. Reduce `/api/webhooks/github` (ops) to: HMAC verify with `GITHUB_APP_WEBHOOK_SECRET` (401 on failure), then `200` and drop, with no DB and no Inngest. Rewrite `github-route.test.ts` to this contract. Move its pipeline cases to the customer route suite, as the moved code's oracle. Commit this before the gate is added, so the move is reviewable on its own.
3. File the follow-up issue: dogfood loses the ops-only `repository_advisory` and `secret_scanning_alert` routines, which the customer manifest does not subscribe to (S2 dissent).

### Phase 4b: Plan-review hardening (mechanical findings, auto-applied 2026-12-17)

These come from the plan-review panel (typescript-reviewer, architecture-strategist, spec-flow-analyzer, ux-design-lead, CPO and CTO-devex). Each item names where it is implemented. Contested items were routed to the CTO; see the S-rows in `decision-challenges.md`.

**Typing and module structure** (typescript-reviewer):

1. **Installation read (D4-vii).** The lookup lives inside `customer-bindings.ts`, signed with `createAppJwt("customer")`, with no `kind` parameter: an ops-JWT lookup of the ops installation would return account `145963795` and classify it as bound. It calls `GET /app/installations/{id}` and parses `{ account: { id, login, type }, suspended_at }` with a `zod/v4` schema. Classification: 200 with `suspended_at == null` and `account.id ∈ DOGFOOD_ACCOUNT_IDS` → bound; 200 with `suspended_at` set, or 404, or a zod failure, or `account == null` → unbound; 5xx, network, 403 or any other status → unknown (refused, never cached; S10). Customer-kind `findOrgInstallationForUser` and `findInstallationByAccountLogin` filter the `GET /app/installations` listing by `account.id ∈ DOGFOOD_ACCOUNT_IDS` and `suspended_at == null` before any mint (D4-iii).
2. **No import cycle.**
   - Put `InstallationNotBoundError` (with `name` and `code: "installation_not_bound"`) and the guard `isInstallationNotBoundError(err: unknown)` in a leaf module, `server/github/installation-errors.ts`, that imports nothing. Every catch site uses the guard, not `instanceof` across a mocked module.
   - `createAppJwt(kind)` lives in `app-private-key.ts` (S7), so `customer-bindings.ts` imports nothing from `github-app.ts`.
3. **Mock-assertion sweep** (Phase 2 step 2 addition). Grep the 52 `vi.mock("@/server/github-app"…)` suites for:
   - `not.toHaveBeenCalledWith(`
   - `mock.calls[n][0]`
   - `mockImplementation(async (id|installationId`

   Rewrite each match to include the kind argument. Example: `test/cc-dispatcher-real-factory.test.ts`, whose `not.toHaveBeenCalledWith(STORED, expect.anything())` becomes vacuous otherwise. Add a typed `mockGithubApp()` helper in `test/helpers/` built on `vi.mocked(realFn)`, so `tsc` checks mock signatures.
4. **Lazy zod parsing in `customer-bindings.ts`.** Only the `GET /app/installations/{id}` response is parsed, inside `getInstallation`. The JSON and Doppler parsing was removed with S1.
5. **Route modules.** The customer event table and pipeline helpers live in a non-route module, because route files export only `POST` (`cq-nextjs-route-files-http-only-exports`).
6. **Pin what the rewritten ops suite cannot.** A new ops test pins the Sentry tags on the remaining signature-failure path (`feature: "github-webhook"`, `op`). The moved pipeline's Sentry tags and log strings are pinned in the customer suite.
7. **Typed refusal through verification.** `VerifyResult` in `server/github-app.ts` gains `code?: "installation_not_bound"`. Its catch branches on `isInstallationNotBoundError` before the generic 502.
8. **Wording.** The debounce runs once per bundle per process: `next build` and `build:server` each hold their own caches. `egress-chain.ts` maps the refusal to `SpawnFailure("mint-failed")`; this is acceptable because the session gate runs first, and the PR body notes it.

**Chokepoint completeness** (architecture-strategist, spec-flow):

9. **Session gate placement (G5, D2, CTO agent 2026-12-17).** The gate is NOT in `buildAgentQueryOptions` (synchronous, and it runs after `ensureWorkspaceDirExists`, the clone and `syncPull`) and NOT in the shared workspace-path resolvers (`/api/repo/status`, `/api/vision`, the attachment pipeline and the KB document resolver must keep working for unbound workspaces). It is an async `assertWorkspaceBound(workspace)` at three anchors:
   - `server/agent-runner.ts` `startAgentSession` and `sendUserMessage`, before `ensureWorkspaceDirExists`;
   - `server/cc-dispatcher.ts` `dispatchSoleurGoInner`, before the warm/cold branch, so it covers the warm `reprovisionWorkspaceOnDispatch` (which can clone and mint), the cold reprovision and the factory. Warm turns never re-invoke the factory (`soleur-go-runner.ts`, `queryReused`), which is why a factory-level gate is not enough. On a warm-turn refusal it calls `closeConversation(conversationId, …)`;
   - `server/inngest/functions/agent-on-spawn-requested.ts`, inside the `resolve-installation` step, before its `messages.create` call on GitHub-sourced content (refusal mapped to `github_installation_unauthorized`).
   - `repo_url` set with a null `github_installation_id` refuses with the same typed refusal. The support persona (`runRepoLifecycle: false`, no workspace repo) is exempt.
   - The refusal is a `RepoNotReadyError` subclass with `reason: "installation_not_bound"` and an honest message, so existing client handling shows it.
   - LLM-egress census: every match of `query(|sdkQuery(|\.messages\.create(|\.messages\.stream(` and every `cwd:` passed to the codex and opencode launchers, scoped to `apps/web-platform/server/` (non-test), must sit in a file whose path crosses a gated anchor, or appear on an explicit file allowlist (`pdf-chapter-router.ts`: no `cwd`, no tools). Floor on scanned files.
10. **Write-boundary sentinel.** `writeRepoColsToWorkspace` (`server/workspace-repo-mirror.ts`) enforces the binding whenever its patch contains a non-null `github_installation_id` (a `null` clear passes without a lookup) (`hr-write-boundary-sentinel-sweep-all-write-sites`). That covers a write site the plan missed: `cron-workspace-sync-health.ts` writes `decision.installId`. Census test: the set of callers that write `github_installation_id` equals exactly {install, setup, disconnect, detect-installation, `cron-workspace-sync-health`}.
11. **Mint-path census** (replaces Guard 2 row 5's literal "exactly 3"). Census every occurrence of the env-name string literals (`"CUSTOMER_GITHUB_APP_ID"`, `"CUSTOMER_GITHUB_APP_PRIVATE_KEY"` and the ops pair), plus `access_tokens` and `getInstallationOctokit`, against a file allowlist. This catches `probe-octokit.ts` `createAppJwtOctokit` called with `CUSTOMER_*` names, and `app-client.ts` reading `process.env[APP_ID_ENV]` through a constant.
12. **Kind-substitution refusal.** `appCredentials("customer")` throws when the customer App id equals `GITHUB_APP_ID`, at call time. `cron-github-app-drift-guard.ts` asserts `slug === "soleur-customer"` for the customer kind. This closes the `CUSTOMER_GITHUB_APP_ID=$GITHUB_APP_ID` repair noted in Sharp Edges.
13. **Push-reconcile typed skip.** Add `workspace-reconcile-on-push.ts` to Phase 3 step 8's typed-skip list.
14. **Filter before the lookup.** In the customer route, filter on the event table BEFORE the binding gate, so out-of-table deliveries cost no `GET /app/installations` call (S10 dropped eviction on delivery).

**Flow and copy** (ux-design-lead, CPO, spec-flow; the copy-term items are in decision rows C3b and C3d):

15. **Check the typed code first.** `page.tsx` checks it before the status branches in `handleCreateSubmit`, `handleConnectExisting`, the install POST, the setup POST and the mount auto-detect. Otherwise a not-bound result falls through to `github_redirect` and loops. T22 becomes a table over all five sources. It asserts that `soleur_create_project`, `soleur_create_flow` and `pendingCreate` are cleared and `stepTimerRef` is cancelled.
16. **Copy in the client.** The refusal copy is a client constant chosen by `code`. Server `message` is for logs only, because detect returns 200 `{ installed: false, reason }` with no message.
17. **Mixed installation sets.** When the user has other bound installations with repos, the setup-POST refusal offers "Choose a different repository" instead of the account-level statement.
18. **A way out.** The refusal screen gets a third, text-link action, "Continue to dashboard", which calls `handleSkip`.
19. **Start Fresh is hidden** in `page.tsx` and `choose-state.tsx` (S8). The server still returns typed `repo_create_unavailable` (T36), and there is no UI branch for it.
20. **Wireframe sync.** Work Phase 0 step 0 also updates Frame A in the `.pen` to the final copy, so design and code agree.

**Operations:**

21. **Resolve a binding.** `scripts/bootstrap-customer-github-app.sh --stage resolve-binding <installation_id>` mints the customer JWT, calls `GET /app/installations/{id}`, and prints `account.id`, `account.type` and `suspended_at` with no secrets. It also checks the JSON record id and Doppler entry together. The runbook bind step names it. (Spec-flow 5 and CTO-devex 4.)
22. **Unbind order (D3).** The runbook's offboarding starts with an agent-run `PUT /app/installations/{id}/suspended` using the customer JWT. It takes effect within 10 min per process (S10 bound TTL), or at the redeploy, whichever comes first, through the `suspended_at` → unbound rule. The clone is reaped only after the redeploy health check. If an offboarding ever skips the redeploy, add an agent-runnable "end sessions for workspace" step at that point.
23. **Post-deploy check.** A service-role count of workspace rows still on ops installation `122213433` must reach zero after the dogfood Disconnect and Connect (CPO 7). Run it in `soleur:postmerge`, as AC21.
24. **Touched-suite list.** Phase 7 derives it as `git diff --name-only origin/main -- 'apps/web-platform/test/**'` plus the step-3 grep set.
25. **Census failure messages.** Each census failure prints the exact allowlist line to add, or the kind to pass. The census suites live under `apps/web-platform/test/`, so the path-based affected-test selection picks them up whenever a `server/`, `app/` or `lib/` file changes; the local command is `cd apps/web-platform && ./node_modules/.bin/vitest run test/github-app-kind-isolation.test.ts test/server/github/customer-bindings.test.ts`.
26. **Commit sequencing (S11).** One commit per slice, each passing its own tests, in this order:
    1. the `appKind` split;
    2. the binding gate and chokepoints, including the write sentinel and session gate;
    3. the webhook routes (ops reduced to verify-and-drop, pipeline moved to the customer route);
    4. rotation enrollment;
    5. the connect-page states;
    6. ADR, C4, runbook and legal docs.

    Rotation stays in this PR.
27. **ADR text.** The ADR-350 amendment edits the customer permission list itself, adding `members: read`; a note alone is not enough.

### Phase 5: Rotation enrollment (brief item 3)

1. Edit `terraform-target-parity.test.ts`: drop the exemption and change the row count from 16 to 18.
2. Make the `key-rotate.sh` table edits, the widened `case` arms (S7) and the verdict-text edits, the `key-rotate.yml` option edit, and the `key-rotate-workflow.test.sh` pin edits.
3. Add `--stage webhook-align` to `scripts/bootstrap-customer-github-app.sh`, with its test cases:
   - zero secrets on argv or stdout
   - tmpfs shredded on success and on error
   - bounded 401 retry
   - refuses when either Doppler read fails

   Also add `--stage resolve-binding <installation_id>` (Phase 4b item 21), covered by T30.
4. Update the runbook `key-rotation.md` table, order list and verdict rows, plus the `github-app.tf` comment.

### Phase 6: ADR, C4, runbook, gates (brief item 4)

1. ADR-350: set `status: accepted`, update the status note, and add `## Amendment 2026-12-17 (Wave 3B PR 2)`. It records:
   - F1–F7, C3, G2–G9 and S1–S11 (G1 and G11 were superseded by S3 and S2);
   - the dogfood binding (`DOGFOOD_ACCOUNT_IDS`), with the Gate-A partner path deferred (S1 issue);
   - the chokepoints;
   - the customer App gaining `members: read`, by editing its permission list (G2);
   - `setup_url` `/connect-repo` (S6);
   - the ops route reduced to verify-and-drop (S2);
   - the customer App cannot create repositories, so Start Fresh is hidden (G9, S8);
   - the slug is a code constant (S4).
2. C4 (`soleur:architecture` conventions):
   - Read all three `.c4` files in full.
   - Update the `api -> github` dual-App clause.
   - Add the inbound `github -> api` webhook edge plus its `views.c4` include if it is not already rendered.
   - Run `bash scripts/regenerate-c4-model.sh`, `npx vitest run test/c4-code-syntax.test.ts test/c4-render.test.ts`, and `bash plugins/soleur/test/c4-count-parity.test.sh`.
3. Runbook `segment-b-takeover-offboarding.md`: add the bind and unbind steps. Run `python3 scripts/lint-infra-no-human-steps.py`.
4. Run `soleur:gdpr-gate` on the diff at work Phase 2 exit (brief item 4) and record the output in the PR body.
5. File the follow-up issues, each with a milestone and `Ref #13980`:
   - the Gate-A binding path (Doppler map plus register check), which must land before Partner #1 (S1)
   - dogfood's lost ops-only `repository_advisory` and `secret_scanning_alert` routines (S2 dissent)
   - ops `github_webhook_secret` webhook-align parity (F7 dissent)
   - the CPO follow-ups: eligibility before the GitHub redirect, a not-eligible `ReconnectNotice` variant plus a KB-sync `error_class` (G10), and the Partner #1 binding onboarding procedure, if the runbook step does not already cover it
   - restrict direct-URL installs of the `soleur-ai` App (spec-flow gap 18; the repo manifest says `public: false`, so first read the live flag with `gh api apps/soleur-ai --jq .public`)
   - a connect-funnel event and pre-redirect eligibility check (CPO-5)
   - redelivery automation for deliveries dropped during the cutover (CTO-devex-5)
   - customer App private-key rotation enrollment (CTO-devex-6)
6. Full-diff GDPR adjudication (2026-12-20): assert the STORED installation binding in `resolveEffectiveInstallationId` before every account/owner probe and outside the fail-soft catch, with an unbound-stored/bound-owner regression test. Replace ordinary duplicated account fixtures with synthesized IDs or `DOGFOOD_ACCOUNT_IDS[0]` references while preserving the required production pin. Record the CTO S14 cache/telemetry residuals without changing S10/S12 or compliant webhook drop fields; add malformed-`unbound` expiry, cross-key independence, owner-pre-filter canary, and route-level 429 wiring evidence for detect/install/setup/create.

### Phase 7: Verification and ship

Affected gates only. Never run a bare `test-all.sh`.

- `cd apps/web-platform && npx vitest run` on the touched suites
- `cd apps/web-platform && ./node_modules/.bin/tsc --noEmit`
- `bash apps/web-platform/infra/key-rotate-workflow.test.sh`
- `bash scripts/bootstrap-customer-github-app.test.sh`
- `bun test plugins/soleur/test/terraform-target-parity.test.ts` (a `bun:test` suite)
- the C4 suites
- `python3 scripts/lint-infra-no-human-steps.py`

After those pass, CI's required `test` check runs on the pushed head. Review must include `user-impact-reviewer`, `security-sentinel`, `observability-coverage-reviewer` and `test-design-reviewer`.

## Production Envelope (deploy order)

1. **Before merge (F1b + G2a / CPO C4, two GitHub consent screens, in order):**
   - (a) In the `soleur-customer` App settings, add Organization `members: read`, set the Setup URL to `https://app.soleur.ai/connect-repo` (S6), and save. There is no REST API for App settings edits.
   - (b) Install `soleur-customer` on jikig-ai and select every dogfood `repo_url`, which Phase 0 step 5 enumerates (at minimum `jikig-ai/soleur`). No API creates an org installation.

   An agent drives Playwright up to each save or consent click. Both block PR-ready.
2. **Merge, then automatic deploy.** No Terraform apply or Doppler write is required. The binding set is the code constant `DOGFOOD_ACCOUNT_IDS` (S1).
3. **After deploy (S3):** a dogfood workspace still holds ops installation `122213433`, so agent sessions and KB sync refuse it. They show: "Open Settings, choose Disconnect, then connect the repository again." The workspace owner disconnects. Phase 0 step 5 has already confirmed there are no held files. The owner then connects again through the gated install/setup routes, which bind the customer installation. Team members cannot do this; the owner does.
4. **Verify:** the discoverability probe (below) returns `401` for an unsigned POST. A dogfood KB sync succeeds, and Better Stack shows `Minted installation token` with the customer `appId`.
5. **Rollback:** a revert fails closed but leaves dogfood dark. After the revert, rows already rebound hold customer installation ids. The reverted code mints them with ops credentials and gets a 404, and the revert also removes `/api/webhooks/github-customer`. Every dogfood workspace then needs Disconnect and Connect again, so prefer a forward fix. Record this in the PR body.

## Infrastructure (IaC)

### Terraform changes

None functional. There is a comment-only edit on `doppler_secret.customer_github_app_webhook_secret` in `apps/web-platform/infra/github-app.tf`. `random_id.customer_github_webhook_secret` and its `doppler_secret` already exist (PR 1). No `-target=` additions are needed.

### Apply path

No apply. Rotation of the webhook secret becomes dispatchable through `key-rotate.yml` (targeted `-replace` → fleet redeploy → `owner_step_pending` naming `--stage webhook-align`).

### Host fan-out

None. There are no `terraform_data` provisioners.

### Distinctness / drift safeguards

- The deferred Gate-A binding map (S1 issue), when it arrives, is deliberately **not** Terraform-managed. A Terraform variable or state would put partner identifiers in Tier-A-readable `terraform.tfstate` (ADR-241 R8 class). This PR adds no binding env at all.
- `CUSTOMER_GITHUB_APP_ID`/`_PRIVATE_KEY` custody is unchanged (PR 1, Guard 6).

### Vendor-tier reality check

GitHub Apps have no tier gate. Doppler secret count +0 in this PR.

## Encryption Posture

```yaml
at_rest:
  - store: "Doppler soleur/prd CUSTOMER_GITHUB_APP_WEBHOOK_SECRET; Doppler soleur-github-app/prd CUSTOMER_GITHUB_APP_PRIVATE_KEY (both pre-existing, PR 1)"
    mechanism: "Doppler-managed secret store (unchanged); webhook-align tmpfs copy is 0600 and shredded on EXIT"
    evidence: "scripts/bootstrap-customer-github-app.sh tmpfs + trap; ADR-241 D10 Tier-B project"
    defends_against: "secret disclosure via disk remnants of the align stage"
    does_not_defend: "a compromised Doppler read token for soleur/prd (webhook secret) — ADR-241 R8 residual #9277"
    disclosed_as: "not-publicly-claimed"
    live_verification: "bash scripts/bootstrap-customer-github-app.test.sh (tmpfs shred + zero-stdout cases)"
in_transit:
  - connection: "web app -> api.github.com with the customer App JWT / installation tokens (new identity on an existing connection class)"
    tls: "TLS 1.2+ via Node fetch/undici to api.github.com (egress pinned by githubEgressUrl)"
    cert_verification: on
    does_not_defend: "a compromised customer PEM (mitigated by Tier-B custody + drift guard)"
    disclosed_as: "not-publicly-claimed"
  - connection: "GitHub -> https://app.soleur.ai/api/webhooks/github-customer (new ingress route on the existing Cloudflare-fronted origin)"
    tls: "Cloudflare edge TLS to origin (same as /api/webhooks/github)"
    cert_verification: on
    does_not_defend: "payload authenticity — that is the HMAC-SHA256 check with CUSTOMER_GITHUB_APP_WEBHOOK_SECRET, not TLS"
    disclosed_as: "not-publicly-claimed"
```

## Observability

```yaml
liveness_signal:
  what: "GitHub webhook deliveries to /api/webhooks/github-customer answered 2xx (GET /app/hook/deliveries on the customer App) plus pino log lines github-customer-webhook {received|drop reason=unbound|signature-failed}"
  cadence: "per delivery (event-driven); drift guard hourly for the App definition"
  alert_target: "Sentry (signature failure, secret unset, InstallationNotBoundError mint refusals) + Better Stack Logs"
  configured_in: "apps/web-platform/app/api/webhooks/github-customer/route.ts; apps/web-platform/server/github/customer-bindings.ts"
error_reporting:
  destination: "Sentry via Sentry.captureMessage (secret unset / signature) and reportSilentFallback (mint refusal, ops slug fallback) — feature tag github-webhook with appKind=customer (D4-xi) / github-app"
  fail_loud: true
failure_modes:
  - mode: "CUSTOMER_GITHUB_APP_WEBHOOK_SECRET absent in the container"
    detection: "customer route secret read -> 500 + Sentry captureMessage op=secret appKind=customer (route layer)"
    alert_route: "Sentry issue"
  - mode: "Signature mismatch (rotation window before webhook-align, or forged delivery)"
    detection: "verifySignature false -> 401 + Sentry op=signature appKind=customer (route layer)"
    alert_route: "Sentry issue; key-rotate owner_step_pending issue names webhook-align"
  - mode: "Customer-kind mint refused for an unbound installation (stale ops id, unbound third party)"
    detection: "InstallationNotBoundError -> reportSilentFallback op=customer-installation-not-bound, debounced per installation (server layer)"
    alert_route: "Sentry issue; typed session/KB-sync refusal in product naming Settings -> Disconnect -> Connect (S3)"
  - mode: "Customer credentials missing (CUSTOMER_GITHUB_APP_ID/PRIVATE_KEY) — e.g. Tier-B overlay failure"
    detection: "AppCredentialsMissingError at call time -> reportSilentFallback op=app-credentials-missing kind=customer (server layer); never reads GITHUB_APP_*"
    alert_route: "Sentry issue + drift guard ci/guard-broken half-provisioned issue"
  - mode: "Bindings env malformed"
    detection: "getInstallation zod parse failure or account null -> classified unbound + reportSilentFallback op=installation-parse (customer-bindings.ts)"
    alert_route: "Sentry issue"
  - mode: "Unbound third-party deliveries"
    detection: "log.info drop reason=unbound with numeric installationId only (route layer)"
    alert_route: "Better Stack Logs (no page; expected traffic)"
logs:
  where: "Better Stack Logs (vector -> pino JSON from the web container); Sentry for errors"
  retention: "Better Stack plan retention (90 days); Sentry 90 days"
discoverability_test:
  command: "curl -s -o /dev/null -w '%{http_code}' -X POST https://app.soleur.ai/api/webhooks/github-customer"
  expected_output: "401"
```

## Architecture Decision (ADR/C4)

### ADR

- **Amend ADR-350** (no new ordinal, so the ordinal-collision gate does not apply):
  - Flip `status: adopting` to `accepted` and rewrite the status note.
  - Add `## Amendment 2026-12-17 (Wave 3B PR 2)`. It records: the dogfood binding constant, with the Gate-A partner path deferred (S1); the enforcement chokepoints; the ops route reduced to verify-and-drop (S2); the hard cutover (no per-row kind), the slug literals, `webhook-align`, and the connect-page refusal state.
- Add to `## Alternatives Considered`:
  - per-workspace `github_app_kind` column: rejected, because it is a lasting privileged path and needs a migration plus an RPC change
  - webhook-only allowlist: rejected, because LLM egress happens through token mints
  - committing partner account ids: rejected, because the repo is public
  - Supabase bindings table: rejected, because it is an unreviewed write surface

### C4 views

The work phase must READ `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}` in full. Enumeration done at plan time:

- **External human actors:**
  - `founder` ("Founder / Operator") already covers both the operator and a Design Partner's founder, who uses the same app surface.
  - An unbound third party who installs the public App is not a relationship we keep, because their deliveries are dropped before persistence.
  - The other actors (`betaContact`, `emailSender`, `publicReader`, `supportUser`, `contributor`) are unaffected.
  - No new actor.
- **External systems:**
  - `github` (modeled) carries both Apps.
  - `doppler` (modeled): no change in this PR (S1).
  - No new vendor.
- **Containers / stores:**
  - `api` (modeled).
  - `processed_github_events` and `workspaces` get no schema change, and are written only for bound deliveries and binds.
  - No new store.
- **Relationships that change:**
  - (1) The `api -> github` edge in `model.c4` (the "Workstream tab … Dual-App separation (ADR-350, adopting)" text) moves to `accepted` and gains "customer calls refuse installations outside the binding set".
  - (2) **Missing today:** an inbound `github -> api` webhook edge. A grep for `ADR-036` / `processed_github_events` in `model.c4` returns nothing. Add it for `/api/webhooks/github-customer` (customer, binding-gated, HMAC-verified, drop-before-dedup). Describe `/api/webhooks/github` (ops) as verify-and-drop (S2). Add a `views.c4` include if `api` and `github` are not already co-rendered.
- **Cardinality phrases:** edge text must not move any count phrase that `c4-count-parity` gates. Evidence is a green run of `bash plugins/soleur/test/c4-count-parity.test.sh`, then `c4-code-syntax.test.ts` and `c4-render.test.ts`.

### Sequencing

The ADR flips to `accepted` in this PR because both flip conditions ADR-350 names ship here: fail-closed `appKind` routing and `/api/webhooks/github-customer`. Binding Partner #1 is a later runbook action, not an architecture change.

## Guard Contract

### Guard 1 — App credential isolation (no cross-App fallback)

**Property.** Every App JWT and installation token is signed with the credentials of exactly the `AppKind` the caller passed. A missing credential for that kind throws; it never reads the other kind's env.

**Assembly.** The chokepoint is `appCredentials(kind)` in `server/github/app-private-key.ts` (S7). Every reader of the four env names goes through it, except `probe-octokit.ts` (`createProbeOctokit` hard-reads `GITHUB_APP_*`, ops-only; `createAppJwtOctokit` takes env names) and `cron-github-app-drift-guard.ts` (reads `CUSTOMER_GITHUB_APP_*` directly to probe both Apps). `app-client.ts` drops its `APP_ID_ENV`/`PRIVATE_KEY_ENV` constants and calls `appCredentials`. The census scope is `apps/web-platform/{app,server,lib}` (non-test); out-of-tree readers (`scripts/github-app-key-probe.mjs`, `scripts/spike/reproduce-gh-403.ts`, `scripts/probe-github-app-mint.sh`, `.github/workflows/board-status-sync.yml`) are ops-only operator tooling and outside the scope by construction. Consumers: `github-app.ts` (`createAppJwt` → every JWT/mint/slug path) and `app-client.ts` (`createGitHubAppClient`). A source-scan census asserts that the set of non-test files reading `process.env.(GITHUB_APP_ID|GITHUB_APP_PRIVATE_KEY|CUSTOMER_GITHUB_APP_ID|CUSTOMER_GITHUB_APP_PRIVATE_KEY)` (comments stripped; bracket-access `process.env["…"]` included) equals `{app-credentials.ts, probe-octokit.ts, cron-github-app-drift-guard.ts}`.

**Mutation matrix.**

| # | Mutation | Must go RED |
|---|---|---|
| 1 | `appCredentials("customer")` falls back to `GITHUB_APP_ID` when `CUSTOMER_GITHUB_APP_ID` is unset | `app-credentials.test.ts` "customer missing → throws, never reads ops" |
| 2 | `appCredentials("ops")` falls back to `CUSTOMER_*` (reverse direction) | `app-credentials.test.ts` reverse case |
| 3 | `tokenCache` key drops the kind prefix (same installation id minted for both kinds) | `github-app-kind-isolation.test.ts` "ops-cached token never served to customer" |
| 4 | A new file references `"GITHUB_APP_PRIVATE_KEY"` or `"CUSTOMER_GITHUB_APP_ID"` (literal, constant, or `process.env[NAME]`), calls `/access_tokens`, or calls `createAppJwtOctokit(` or `getInstallationOctokit(` outside the allowlist (second member) | merged census (S5): set equality per token class, against a file allowlist |
| 5 | The census scans 0 files (wrong root/glob, so the guard dispatches on nothing) | census floor: scanned-file count ≥ 200, and each token class's matched set is non-empty |
| 6 | `appCredentials("customer")` is given an id equal to `GITHUB_APP_ID` (the natural repair `CUSTOMER_GITHUB_APP_ID=$GITHUB_APP_ID`) | `app-credentials.test.ts`: throws (S4) |
| 7 | A caller on a customer-repo path is flipped to `"ops"` to get past `InstallationNotBoundError` | `OPS_FILES` set equality: the set of files passing a literal `"ops"` kind equals the allowlist (drift guard, ops crons) (S5) |
| 8 | An ops cron or ops-only helper is flipped to `\"customer\"`, or a `\"customer\"` call site sits on a path that has no binding (reverse census) | `CUSTOMER_FILES` set equality: the set of files passing a literal `\"customer\"` kind equals the allowlist of customer-repo paths (T42) |

**Harness rows.** (H1) Suite edit: turn the per-test `delete process.env.CUSTOMER_GITHUB_APP_ID` into a no-op. Row 1's case must then go RED under `doppler run`, because `vi.unstubAllEnvs` does not clear inherited env (learning 2026-05-20). The suite also asserts the var is absent at case start. (H2) Must-PASS non-canonical: both kinds provisioned with DIFFERENT synthesized PEMs. Each JWT's `iss` equals its own kind's id.

**Anchor.** The env names are fixed outside this diff by PR 1's Tier-B overlay (`ci-deploy.sh` `# >>> github-app-key-overlay >>>`) and by Guard 6 of `tests/scripts/test-infra-privileged-tier-census.sh`, both unchanged here. The customer slug is fixed by the live App and re-read hourly by the drift probe, which now asserts `slug === "soleur-customer"` (S4).

### Guard 2 — Binding gate (zero persistence, zero dispatch, zero mint, zero LLM session for unbound)

**Property.** For a customer-App installation outside the binding set, no code path writes to the DB (`processed_github_events`, `workspaces`), dispatches an Inngest event, or mints an installation token.

**Assembly.** The predicate `assertCustomerInstallationBound` is enforced at these structural entries:

- (a) the customer webhook, before `createServiceClient()`;
- (b) the `install` and `setup` routes, binding checked first (G3);
- (c) every customer-kind mint in the census mint set, with the gate ahead of the `tokenCache` read so a token cached while bound is never served after the installation turns unbound;
- (d) `detect-installation` (G4);
- (e) the session anchors: `agent-runner` session entry, `cc-dispatcher` `dispatchSoleurGoInner` before the warm/cold branch, and `agent-on-spawn-requested` before `messages.create` (G5, D2, Phase 4b item 9);
- (e2) the Inngest consumers `github-on-event` and `workspace-reconcile-on-push`, as a typed skip (D4-vi);
- (f) the `writeRepoColsToWorkspace` write sentinel (Phase 4b item 10).

Censuses enforce completeness:

- the merged mint census (Guard 1 row 4);
- the `query(`-with-workspace-`cwd` census (item 9);
- the `github_installation_id` writer census (item 10).

The ops route writes nothing at all (S2).

**Mutation matrix.**

| # | Mutation | Must go RED |
|---|---|---|
| 1 | Customer route moves the binding gate after `claimDedupRow` | `github-customer-route.test.ts` "unbound: zero supabase calls" (spies on `createServiceClient` and `.from`) |
| 2 | Gate removed from `mintScopedInstallationToken` while kept on `generateInstallationToken` (second member) | `customer-bindings.test.ts` per-mint table: each of the 3 mints refuses unbound |
| 3 | Gate trusts `body.installation.account.id` instead of `GET /app/installations/{id}` | route test: forged payload account id `145963795`, mocked GET returns another account → drop |
| 4 | A lookup error, 404 or `suspended_at` is treated as bound (fail-open), or a 5xx is cached as unbound | `customer-bindings.test.ts`: 404/suspended → unbound, cached ≤ 60 s; 500/network → `unknown`, refused and never cached; bound cached 10 min (S10) |
| 5 | The per-mint table iterates 0 rows (the guard dispatches on nothing) | the table equals the merged census's mint set (not a literal 3), and each row's predicate spy recorded one call |
| 6 | Install route performs the `workspaces` update, then refuses (ORDER) | `install-route.test.ts` asserts the update spy has 0 calls at the moment the 403 is built (spy checked inside the refusal path via call-order recording, not by final DB state) |
| 7 | A session starts or continues on an unbound workspace via `cc-dispatcher` (any arm, warm or cold), `agent-runner.ts` `startAgentSession` / `sendUserMessage`, or `agent-on-spawn-requested`; or the gate runs after `ensureWorkspaceDirExists` (ORDER); or a null installation id with `repo_url` set passes | session-gate table over all entry arms (T25, T38, T45–T47): no SDK `query` and no `messages.create`, typed `installation_not_bound` refusal carrying the S3 message, `ensureWorkspaceDirExists` and `syncPull` spies 0 calls, warm query closed |
| 8 | `detect-installation` writes the unbound id, then returns `installed:false` (ORDER) | `detect-installation` route test: the workspace-update spy has 0 calls when the response is built |
| 9 | A new `github_installation_id` write site bypasses `writeRepoColsToWorkspace` (as `setup`'s direct update does today), or `cron-workspace-sync-health` writes an unbound id, or the sentinel refuses a `null` clear | writer census set equality over {install, setup, disconnect, detect-installation, cron-workspace-sync-health}; sentinel unit tests on the cron path and on a `null` clear |
| 10 | A bind route runs `verifyInstallationOwnership` before the binding check, so an unbound org install yields a 500 (G3) | install-route test with an org-account unbound fixture → 403 `installation_not_bound`, not 500 |
| 11 | The mint gate is moved below the `tokenCache` read | T44: a token cached while bound is not served after the installation flips to unbound |

**Harness rows.** (H1) Suite edit: the supabase mock's `.from` is not wired to the spy. A meta-assertion requires ≥ 1 recorded call on the BOUND fixture, so a dead spy turns row 1 RED, not green. (H2) Must-PASS non-canonical: a bound dogfood `push` with extra unknown payload fields and a mixed-case `repository.full_name` dispatches exactly one event.

**Anchor.** Account id `145963795` is the only member of the `DOGFOOD_ACCOUNT_IDS` code constant, pinned exactly by Guard 3. Adding a binding needs a reviewed PR and a redeploy (S1).

### Guard 3 — Dogfood binding pin (S1, which replaces the register-parity guard)

**Property.** The committed binding set is exactly `DOGFOOD_ACCOUNT_IDS = [145963795]`, so no partner account id ever reaches the public repo.

**Assembly.** `customer-bindings.ts` is the only binding source.

**Mutation matrix.**

| # | Mutation | Must go RED |
|---|---|---|
| 1 | A second account id appended after the compliant first | `customer-bindings.test.ts` exact-equality pin |
| 2 | The constant is replaced by an env or file read | `customer-bindings.ts` source scan: no `process.env` and no `fs`/JSON import in the module (T33 second assertion) |
| 3 | The pin test asserts membership only (`toContain`), so the guard dispatches on nothing | the pin uses `toEqual([145963795])` |

**Anchor.** The jikig-ai org id is public GitHub data. The deferred Gate-A path (S1 issue) brings its own guard.

### Guard 4 — Key-rotate enrollment (parity Guard 5, edited)

**Property.** Every `random_id` in the web-platform HCL has a key-rotate disposition or an explicit out-of-scope listing, and `customer_github_webhook_secret` is now rotatable, not exempt.

**Assembly.** The existing `keyRotateViolations` over `KR_GATE_TABLE` / `KK_COPIES` / HCL (logic unchanged), plus `key-rotate-workflow.test.sh` pins.

**Mutation matrix.**

| # | Mutation | Must go RED |
|---|---|---|
| 1 | Customer rows absent from `KR_GATE_TABLE` with the exemption removed | `undisposed-random_id:customer_github_webhook_secret` |
| 2 | Rows present, `KK_COPIES` entry missing | `copies-count:customer_github_webhook_secret` |
| 3 | `key-rotate.yml` option added, `KK_KEYS` not | workflow suite A-series options pin |
| 4 | Customer `owner_step_pending` text omits `--stage webhook-align` | new C6.10-twin row |
| 5 | Customer key added to `KK_NO_REDEPLOY_KEYS` (prd key would skip redeploy) | existing B40-series invariant (prd key in the no-redeploy set refuses) |

**Harness rows.** (H1) The existing parser-floor row (`< 10 resources`) remains the vacuity row. (H2) The existing must-PASS fixture with unrelated resources plus a prose mention stays green.

**Anchor.** The HCL resource set in `github-app.tf` (PR 1, reviewed) is the independent side. The table cannot drop a resource the HCL declares.

## Scope Check

### Ask Mapping

| Brief ask | Plan items |
|---|---|
| 1. Fail-closed `appKind` runtime split, no silent fallback either way | Phase 2; `appCredentials` in `app-private-key.ts`; required `kind` positional; kind-partitioned `tokenCache`; customer slug constant and build-arg removal (S4); Guard 1 |
| 2. `/api/webhooks/github-customer` verifying `CUSTOMER_GITHUB_APP_WEBHOOK_SECRET` with a fail-closed binding allowlist: zero persistence and zero LLM egress for unbound | Phases 3, 4 and 4b; the pipeline moved to the customer route, with the ops route reduced to verify-and-drop (S2); `customer-bindings.ts` (`DOGFOOD_ACCOUNT_IDS`, S1); five chokepoints (webhook, bind routes, `detect-installation`, customer mints, session start); `cc-dispatcher` refuse; Guards 2 and 3. Note: "zero LLM egress" cannot be met at the webhook alone, because agent sessions reach repo content via token mints. That is why the gate also sits on the mints (CTO F2). |
| 3. Drop the parity exemption; enroll the secret in `key-rotate.sh` | Phase 5; parity test row count 16→18; `KR_GATE_TABLE`/`KK_*`; `key-rotate.yml`; workflow test pins; `--stage webhook-align`; Guard 4 |
| 4. `soleur:gdpr-gate` on the diff; ADR-350 `adopting`→`accepted` | Phase 6 steps 1 and 4; plan-time gate run below; ADR amendment + C4 edges |

### Plan-Item Provenance

| Item | Provenance |
|---|---|
| Install/setup route refusal (chokepoint b) | inferred, from ask 2: a bind route that writes an unbound installation id is DB persistence for an unbound installation, and then feeds the mint path |
| Customer-mint gate (chokepoint c) | inferred, from ask 2 ("zero LLM egress"); CTO F2 |
| Session/KB-sync refusal copy naming Settings → Disconnect → Connect (C1, S3) | inferred, from ask 1: a hard cutover without a user-visible signal strands dogfood workspaces silently (CPO C1) |
| Connect-page refusal state + F6a literal (C3) | inferred, from ask 2: a refusal the user cannot read is a dead end; CTO ruling (a) |
| `--stage webhook-align` | inferred, from ask 3: rotation enrollment without an agent-runnable GitHub-side re-align leaves a manual step (`hr-never-label-any-step-as-manual-without`); CTO F7 |
| C4 inbound webhook edge | inferred, from ask 4: flipping the ADR to `accepted` requires the model to show the edge the ADR governs |
| Runbook bind/unbind steps | inferred, from ask 2: the allowlist has no documented way to add an entry otherwise |

### Split Assessment

The diff crosses the file-count threshold (about 40 files with tests). Single PR, recorded as decision row "Split assessment" (operator scope, pending-assumed). Reasons:

- Asks 1 and 2 are not separable safely. An `appKind` split without the binding gate would let any public installer of `soleur-customer` mint tokens. A gate without the split has no customer kind to gate.
- Ask 3 depends on ask 2's route existing: rotating a secret that no route verifies is a no-op.
- Ask 4 flips the ADR only when both flip conditions ship.

Splitting would land an intermediate state that is either fail-open or meaningless.

## Acceptance Criteria

Pre-merge (all checked in CI or by the named command):

- [ ] AC1 (ask 1): `appCredentials("customer")` throws when `CUSTOMER_GITHUB_APP_ID` or `CUSTOMER_GITHUB_APP_PRIVATE_KEY` is unset, even when the `GITHUB_APP_*` pair is set, and the reverse holds. Evidence: `app-credentials.test.ts` green, Guard 1 rows 1–2.
- [ ] AC2 (ask 1): every exported credential-reading function in `github-app.ts` and `app-client.ts` takes a required leading `kind: AppKind`, and `cd apps/web-platform && ./node_modules/.bin/tsc --noEmit` is clean. The source-scan census of env readers equals the three-file set (Guard 1 row 4).
- [ ] AC3 (ask 1): `tokenCache` and `cachedSlug` are partitioned by kind (Guard 1 row 3). `getAppSlug("customer")` returns the constant `"soleur-customer"` (T5).
- [ ] AC4 (ask 2): `POST /api/webhooks/github-customer` returns 401 for a bad or missing signature computed with any secret other than `CUSTOMER_GITHUB_APP_WEBHOOK_SECRET`. That includes a body signed with the ops `GITHUB_APP_WEBHOOK_SECRET`.
- [ ] AC5 (ask 2): for an unbound installation, the customer route returns `200 { received: true }` with zero `createServiceClient()` calls, zero Inngest sends and no payload content in logs (Guard 2 rows 1, 3, 4).
- [ ] AC6 (ask 2): every customer-kind mint in the census mint set refuses an unbound installation with `InstallationNotBoundError` (Guard 2 rows 2, 5). `agent-runner` and `cc-dispatcher` refuse the session (Guard 2 row 7).
- [ ] AC7 (ask 2): `/api/repo/install` and `/api/repo/setup` return `403 { code: "installation_not_bound" }` before any `workspaces` write (Guard 2 row 6).
- [ ] AC8 (C3): the connect page renders the not-bound refusal copy on a 403 `installation_not_bound`, with no "Resume on GitHub". Other failures still render the interrupted state. The wireframe `.pen` is committed under `knowledge-base/product/design/onboarding/` and referenced in `tasks.md`.
- [ ] AC9 (C1, S3): an agent session or KB sync on an unbound workspace refuses with `reason: "installation_not_bound"`, and the message names Settings → Disconnect → Connect. A test asserts that this text reaches the client.
- [ ] AC10 (Guard 3): `DOGFOOD_ACCOUNT_IDS` equals exactly `[145963795]`, and no binding env name is read (S1).
- [ ] AC11 (ask 3): `random_id.customer_github_webhook_secret` is absent from `KR_OUT_OF_SCOPE_RANDOM_IDS`. `bun test plugins/soleur/test/terraform-target-parity.test.ts` is green with `rows.length` 18. `bash apps/web-platform/infra/key-rotate-workflow.test.sh` is green with the updated pins.
- [ ] AC12 (ask 3): `scripts/bootstrap-customer-github-app.sh --stage webhook-align` exists, and `bash scripts/bootstrap-customer-github-app.test.sh` covers no secrets on argv or stdout, tmpfs cleanup and the refusal paths.
- [ ] AC13 (ask 4): ADR-350 frontmatter reads `status: accepted` with the dated amendment. The C4 suites (`c4-count-parity`, `c4-code-syntax`, `c4-render`) are green.
- [ ] AC14 (ask 4): `soleur:gdpr-gate` ran on the diff at work Phase 2 exit, and its output is in the PR body.
- [ ] AC15 (S4): `git grep -n NEXT_PUBLIC_GITHUB_APP_SLUG -- apps .github scripts` returns only the absence-asserting test (`cron-community-publication.test.ts`) (T39). `getAppSlug("customer")` returns `"soleur-customer"` with no network call. `appCredentials("customer")` throws when the customer id equals `GITHUB_APP_ID`. The drift probe asserts the customer slug.
- [ ] AC16 (S2): the ops route returns 401 on a bad signature, and 200 with zero DB and Inngest calls on a good one. The moved pipeline cases pass in `github-customer-route.test.ts`.
- [ ] AC17 (operator, blocks PR-ready per `wg-block-pr-ready-on-undeferred-operator-steps`): the live `soleur-customer` has `members: read` and Setup URL `/connect-repo` (G2a, S6), and is installed on jikig-ai covering every dogfood `repo_url`. Verified by Phase 0 steps 3–5; decision rows F1b and G2a.
- [ ] AC18 (CPO C2): the one unverified prod workspace is classified (`account.type` and dogfood or not), and the result is recorded in the PR body without logins.
- [ ] AC18b (G2, S6): `github-app-customer-manifest.json` includes `members: read` and `setup_url` `/connect-repo`, and the parity test pins both.
- [ ] AC18c (G4/G5): Guard 2 rows 7–10 and the `query(`, writer and mint censuses are green.
- [ ] AC18f (G8): the `cla.yml` allowlist includes `soleur-customer[bot]`. `isSoleurBotLogin` recognizes both bot logins even when `getAppSlug` fails (T35).
- [ ] AC18g (G9, S8): a GitHub 403 on customer-kind `createRepo` returns typed `repo_create_unavailable` (T36). Start Fresh is not rendered in `choose-state.tsx` or `page.tsx`.
- [ ] AC18h (S10): binding-cache tri-state behavior per Guard 2 row 4 (T11).
- [ ] AC18i (D1): the identity hotfix PR is merged to `main` before this PR is marked ready, and this branch is rebased onto it; T46 stays green here.
- [ ] AC18j (D2): the session gate runs at the three anchors, including warm `cc-dispatcher` turns and `agent-on-spawn-requested` before `messages.create`; the widened LLM-egress census is green (T25, T38, T45).
- [x] AC18k (D4-i, D4-ii): a bound-but-not-owned and an unbound installation return byte-identical 403 bodies; the three bind routes are rate limited (T47).
- [x] AC18l (full-diff GDPR adjudication): direct Workstream effective-installation resolution asserts the STORED binding before account/owner probes; unbound STORED + bound OWNER refuses with no fallback. Ordinary fixtures use synthesized IDs or the production constant by reference, owner-pre-filter drops have sensitive-canary proof, and detect/install/setup/create each prove sixth-request 429 wiring before DB/GitHub work.
- [ ] AC18l (D4-v, D4-x): both webhook routes use `verifyWebhookSignature` and the byte-counted body cap; equal ops and customer webhook secrets make the customer route return 500 (T48).
- [ ] AC18m (P1-2): the customer mint gate runs before the `tokenCache` read (Guard 2 row 11, T44).
- [ ] AC18n: `csrf-coverage.test.ts` exempts the customer webhook route, and the route is reachable through `middleware.ts` without a session (T43).

Post-merge (verified by `soleur:postmerge`):

- [ ] AC19: an unsigned `curl -X POST https://app.soleur.ai/api/webhooks/github-customer` returns `401`.
- [ ] AC20: after the dogfood Disconnect and Connect, Better Stack shows `Minted installation token` with the customer `appId` for jikig-ai's installation, and a dogfood KB sync succeeds.
- [ ] AC21: a service-role count of workspace rows still holding ops installation `122213433` is zero after the dogfood Disconnect and Connect (Phase 4b item 23).

## Domain Review

**Domains relevant:** Engineering, Legal, Product, Operations

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings F1–F7 and C3 (2026-12-17), all recorded in `decision-challenges.md`. Key points:

- hard cutover with no per-row kind column;
- a dogfood binding constant, with the Gate-A partner path deferred (S1);
- the account id is read only from `GET /app/installations/{id}`;
- five chokepoints, including the session-start and `detect-installation` additions (G4, G5);
- the ops pipeline moved to the customer route, with the ops route reduced to verify-and-drop (S2);
- a required positional `kind`;
- slug literals in place of the GH secret;
- agent-runnable `webhook-align`.

The CTO verified live state read-only: the App metadata, that `soleur-customer` is not installed on jikig-ai, 5 prod workspace rows with an installation id (4 on ops installation 122213433), that the repo is public, and the org id.

### Legal

**Status:** reviewed (carry-forward)
**Assessment:** Carried forward from the brainstorm's CLO assessment, and the plan-time `soleur:gdpr-gate` run below. ADR-030 Approach A / CLO C3 requires that the customer surface never holds `administration:write`/`secrets:write`; Guard 1 enforces this mechanically. Gate-A requires an executed register row before any partner binding. In this PR the binding set is the dogfood constant only (S1), pinned by Guard 3; the register check moves to the deferred Gate-A binding issue. Executing Partner #1's Agreement and DPA is out of scope.

### Operations

**Status:** reviewed (carry-forward)
**Assessment:** Carried forward from the brainstorm and PR 1's runbook (`segment-b-takeover-offboarding.md`). This PR changes no IaC and writes no Doppler value. The one consent-gated step is GitHub's interactive install screen for `soleur-customer` on jikig-ai (F1b), which blocks PR-ready. Rotation of the customer webhook secret becomes agent-runnable end to end via `key-rotate.sh` and `--stage webhook-align`.

### Product/UX Gate

**Tier:** blocking (mechanical UI-surface override: `app/(auth)/connect-repo/page.tsx` and `components/connect-repo/*.tsx` in `## Files to Edit`)
**Decision:** reviewed
**Agents invoked:** soleur:product:cpo, soleur:product:spec-flow-analyzer, soleur:product:design:ux-design-lead
**Skipped specialists:** none
**Pencil available:** yes (`connect-repo-installation-not-bound.pen`, 20,568 bytes, 2 frames, staged)

#### Findings

The CPO signed off with conditions:

- **C1:** a user-visible signal for workspaces whose mints are refused. The CTO ruled (S3) that the banner flip be cut, because without a rebind it would hide Disconnect. The signal is the typed session and KB-sync refusal naming Settings → Disconnect → Connect (Phase 3 step 4, AC9). The not-eligible banner variant is the G10 follow-up.
- **C2:** classify the unknown workspace's owner before merge. Phase 0 step 1 and AC18.
- **C3:** truthful typed refusal on the connect page. CTO ruling (a), Phase 3 step 3, AC8.
- **C4:** install `soleur-customer` on jikig-ai before deploy, then rebind the 4 dogfood workspaces via Disconnect and Connect (S3). Production Envelope step 1 and AC17.

**Product consequence, stated plainly:** with open signup and zero executed Gate-A partners, this PR closes GitHub repo connection to everyone except jikig-ai dogfood. New signups who try to connect a repo see the refusal state. This is the intended Approach A posture (ADR-350, roadmap T2: white-glove Gate-A onboarding). Decision row C3a records it as operator scope, pending-assumed: proceed.

CPO follow-ups, to be filed in work Phase 6:

- an eligibility check before the GitHub redirect, so a non-partner never installs the App;
- a not-eligible `ReconnectNotice` variant;
- Partner #1 binding onboarding, if the runbook step does not cover it.

#### Wireframe

Headless pipeline arm: no review pause. Wireframes are ready for async review at `knowledge-base/product/design/onboarding/connect-repo-installation-not-bound/`. Work Phase 0 moved them there and regenerated the PNG exports.

Two frames:

- **Frame A, the new refusal.** A copy-only `FailedState` variant: same 512px column, XCircle icon and "What you can do" card.
  - Headline: "Repo connection isn't available for your account yet".
  - The server message goes in the body slot.
  - Three numbered steps: the App is still installed and how to uninstall it; apply to become a design partner; already a partner, email `hello@soleur.ai`.
  - Gold button "Apply to be a design partner". Outlined button "Remove app on GitHub", linking to `https://github.com/settings/installations` in a new tab.
  - No "Resume on GitHub" and no "Try Again".
- **Frame B.** The existing interrupted state, unchanged, for the comparison.

Implementation consequences from the wireframe:

1. `FailedState` hardcodes its outlined "GitHub Status Page" button. Add an optional `secondaryCta` field to the copy object; when it is absent, today's button stays. Also add a `link` primary action next to retry, reinstall, choose and switch. These are data changes, not structural ones.
2. Render the server message in the body slot. Do NOT pass it as `errorMessage`, which would also show the "Error details (for support)" block and repeat the body.
3. The apply form lives on the marketing site, at `https://soleur.ai/pricing/#apply`: the `apply-section` in `plugins/soleur/docs/pages/pricing.njk`. `https://soleur.ai/apply/` returns 404, so the button must use the absolute pricing anchor.
4. Copy term: decision row C3b ("design partner" vs. the brand guide's public "Beta Tester").
<!-- lint-infra-ignore start: end-user UI copy for the refusal screen; prescribes no infrastructure step -->
5. **Final copy (C3b, C3d; overrides the wireframe's wording).** The term is "Beta Tester". Steps: (1) Apply as a Beta Tester. (2) Already accepted: keep the app installed, and reply to your onboarding email or write to `hello@soleur.ai`. (3) Not applying: remove the app, as an inline link to `https://github.com/settings/installations`. Primary button: "Apply as a Beta Tester". Third action: "Continue to dashboard" text link. An accepted partner must never be told only to uninstall (G6).
<!-- lint-infra-ignore end -->
6. Every `installation_not_bound` source routes to this one screen, with one shared message string: install POST, setup POST, detect at mount, Connect existing, and Start Fresh (G4).

## GDPR Gate (plan-time, Phase 2.7)

**This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**

Scope: this plan. Regulated-path matches among the planned files:

- `app/api/webhooks/github-customer/route.ts` (new)
- `app/api/webhooks/github/route.ts`
- `app/api/repo/install/route.ts`
- `app/api/repo/setup/route.ts`

No migration, no `.sql` and no new column, so `GDPR-Art-6`, `GDPR-Art-5e`, `GDPR-Art-17`, `GDPR-Art-17-caller` and `GDPR-Art-9` do not fire. Corpus is 10 days stale, under the 30-day banner threshold.

### `GDPR-Chapter-V` — GitHub DPA row scope covers operator installations only

**Severity:** Important
**Article:** GDPR Art. 28(3), Art. 44–46
**Location:** plan section `## Files to Create` (customer webhook route, `customer-bindings.ts`); `knowledge-base/legal/compliance-posture.md` Vendor DPAs, row "GitHub Inc"
**Pattern matched:** new ingress of a non-EEA vendor's payloads (`/api/webhooks/github-customer`) with the vendor row at status `PENDING`. Its scope text reads "Sub-processor for operator GitHub App installations".
**Why this matters:** after this PR, GitHub delivers Design Partner (customer) repository events and serves customer installation tokens. The vendor is not new, but the data subjects are: the partner's contributors (commit author emails, issue bodies). The register row describes only operator installations and is still `PENDING`.
**What to do:** at work Phase 6, widen the row's scope cell to name customer-App installations (`soleur-customer`, gated by the Gate-A binding set), and keep the status truthful. Binding a partner stays blocked on Gate A, which already requires an executed DPA. Route through `soleur:legal:clo` if the row's status needs to change.

### `AP` (Suggestion) — log minimisation on dropped deliveries

**Severity:** Suggestion
**Article:** Art. 5(1)(c), Art. 25
**Location:** Phase 4 step 2
**Pattern matched:** webhook drop path logging
**Why this matters:** an unbound installer's org login and repo names are personal or confidential data of a party we have no agreement with.
**What to do:** already prescribed. The drop log carries only `{ deliveryId, githubEvent, installationId, reason }`. Guard 2 row 3's route test should also assert that the logger spy received no `account`/`repository` keys.

### `DL` (Suggestion) — Doppler binding map holds partner account identifiers

**Severity:** Suggestion
**Article:** Art. 5(1)(e), Art. 30
**Location:** the deferred Gate-A binding map (S1 follow-up; not in this PR)
**Pattern matched:** new identifier store
**Why this matters:** a GitHub `User`-type account id identifies a natural person. The map must be pruned on offboarding.
**What to do:** carried to the S1 follow-up issue. Its unbind step must prune the entry. This PR commits only the public jikig-ai org id.

`gdpr-gate: path scan complete — 4 examined, 4 matched` (counts of planned regulated paths).

## Test Scenarios

| # | Suite | Scenario | Expect |
|---|---|---|---|
| T1 | `app-credentials.test.ts` | customer env unset, ops env set | throws; never reads `GITHUB_APP_*` |
| T2 | `app-credentials.test.ts` | ops env unset, customer set | throws |
| T3 | `app-credentials.test.ts` | both set, different synthesized PEMs | each JWT `iss` equals its own id |
| T4 | `github-app-kind-isolation.test.ts` | same installation id minted under both kinds | two distinct cache entries; ops token never returned for customer |
| T5 | `github-app-kind-isolation.test.ts` | `getAppSlug("customer")` with a fetch spy | `"soleur-customer"`; fetch spy 0 calls |
| T6 | `github-app-kind-isolation.test.ts` | source-scan census | reader set equals the three files; scanned ≥ 200 files |
| T7 | `customer-bindings.test.ts` | dogfood account `145963795` | bound |
| T8 | `customer-bindings.test.ts` | lookup 404 / 500 / network error / `suspended_at` | unbound |
| T9 | `customer-bindings.test.ts` | the lookup's JWT | `iss` equals `CUSTOMER_GITHUB_APP_ID`; an ops-JWT lookup is impossible by construction (no `kind` parameter) |
| T10 | `customer-bindings.test.ts` | each mint in the merged census's mint set, unbound | `InstallationNotBoundError`; table equals the census set |
| T11 | `customer-bindings.test.ts` | 404 / suspended then bound; 500 then bound | unbound cached ≤ 60 s; `unknown` never cached; bound cached 10 min |
| T14 | `github-customer-route.test.ts` | ops-secret signature | 401 |
| T15 | `github-customer-route.test.ts` | valid signature, unbound | 200; zero `createServiceClient`/`.from`/Inngest calls; log has no account or repo keys |
| T16 | `github-customer-route.test.ts` | forged payload account id `145963795`, GET returns another account | dropped |
| T17 | `github-customer-route.test.ts` | bound dogfood `push` with extra fields | exactly one dispatch |
| T18 | `github-customer-route.test.ts` | bound, event `installation_repositories` (not in table) | acknowledged, dropped pre-DB |
| T19 | `github-route.test.ts` (rewritten, S2) | good signature / bad signature | 200 with zero DB and Inngest calls / 401 |
| T20 | `install-route.test.ts` | unbound installation | 403 `installation_not_bound`; update spy 0 calls at refusal |
| T21 | `setup-route.test.ts` | unbound installation | 403 before the write |
| T22 | `connect-repo-not-bound-state.test.tsx` | `installation_not_bound` from each of the five sources | the refusal copy (C3b/C3d) with the apply link and the Continue-to-dashboard link; no "Resume on GitHub"; session-storage keys cleared |
| T23 | `connect-repo-not-bound-state.test.tsx` | install POST returns 500 | interrupted state unchanged |
| T25 | `agent-runner` session-gate table | unbound workspace on `startAgentSession` and `sendUserMessage`; `repo_url` set with a null installation id | no SDK `query`; typed refusal carrying the S3 message; `ensureWorkspaceDirExists` and `syncPull` not called |
| T26 | `session-sync` / `cron-workspace-sync-health` tests | unbound workspace | typed skip; one breadcrumb; no per-tick Sentry error |
| T28 | `terraform-target-parity.test.ts` | exemption removed, rows added | green; mutation rows from Guard 4 go RED |
| T29 | `key-rotate-workflow.test.sh` | updated pins (B14, C2.14b, options) | green |
| T30 | `bootstrap-customer-github-app.test.sh` | `--stage webhook-align` | no secret on argv or stdout; tmpfs shredded on success and error; bounded 401 retry; refusal when a Doppler read fails |
| T33 | `customer-bindings.test.ts` | `DOGFOOD_ACCOUNT_IDS` pin; module source scan | `toEqual([145963795])`; the module source has no `process.env` and no `fs`/JSON import |
| T35 | `workstream` attribution test | `soleur-ai[bot]` and `soleur-customer[bot]` fixtures, `getAppSlug` throwing | both recognized as Soleur bot |
| T36 | `create-route.test.ts` | customer-kind `createRepo` gets a GitHub 403 | typed `repo_create_unavailable` with an honest message |
| T37 | `writeRepoColsToWorkspace` sentinel test | `cron-workspace-sync-health` path with an unbound id | refused; no write |
| T39 | repo-wide grep test (or AC15 command) | `NEXT_PUBLIC_GITHUB_APP_SLUG` | only the absence-asserting test matches |
| T40 | `detect-installation` route test | unbound reachable installation | workspace-update spy 0 calls when the response is built (Guard 2 row 8) |
| T41 | `install-route.test.ts` | org-account unbound fixture | 403 `installation_not_bound`, not 500 (Guard 2 row 10) |
| T42 | `github-app-kind-isolation.test.ts` | `OPS_FILES` and `CUSTOMER_FILES` set equality | each equals its allowlist (Guard 1 rows 7 and 8) |
| T43 | middleware-level route test | unsigned, cookie-less POST to `/api/webhooks/github-customer` through `middleware.ts` | reaches the handler (401), never a 307 to `/login`; the route is covered by the existing `/api/webhooks` entry in `lib/routes.ts` `PUBLIC_PATHS` |
| T44 | `github-app-kind-isolation.test.ts` | a token cached while bound, then the installation flips to unbound | the cached token is not served; `InstallationNotBoundError` |
| T38 | `cc-dispatcher` test table | unbound workspace across the `sandboxWrite==="none"`, broker-on, null-effective-id, normal and warm (`queryReused`) arms; support persona | no spawn and no `pushUserMessage` in any gated arm; warm query closed via `closeConversation`; no `reprovisionWorkspaceOnDispatch` call; support persona not gated |
| T45 | `agent-on-spawn-requested` test | unbound workspace | `messages.create` spy 0 calls; `github_installation_unauthorized` |
| T46 | `install-route.test.ts` (hotfix rows, kept) | email-only caller with no `github_username`; email-only caller with a resolved `github_username` | 403 `github_identity_required` and no write; ownership check runs |
| T47 | `install-route.test.ts` / `setup-route.test.ts` | bound installation failing ownership; unbound installation | identical 403 `installation_not_bound` bodies (D4-i); rate limit returns 429 past the window (D4-ii) |
| T48 | `verify-signature.test.ts` and both route tests | 1 MiB of 3-byte characters; `Content-Length` above the cap; equal ops and customer secrets | 413 before HMAC; 413; customer route 500 plus Sentry (D4-v, D4-x) |
| T49 | `github-on-event` / `workspace-reconcile-on-push` tests | event for an unbound installation | typed skip; no DB write (D4-vi) |

## Sharp Edges

- **User-Brand Impact is filled, and the threshold is `single-user incident`.** `requires_cpo_signoff: true`; the CPO signed off with conditions C1–C4. Review must include `user-impact-reviewer`.
- **Deploy-ordering hazard.** If the PR merges before `soleur-customer` is installed on jikig-ai (F1b), every dogfood KB sync and Concierge session refuses until that install and a Disconnect/Connect. AC17 blocks PR-ready on it.
- **Stale ops installation ids.** After deploy, the 4 dogfood rows still hold ops installation `122213433` until Disconnect and Connect. The ops route drops every delivery (S2), so nothing is dispatched for them. Sessions and KB sync refuse with the S3 copy.
- **Session degrade risk.** Any path that starts an Agent SDK session on an on-disk clone without a mint (the `cc-dispatcher` non-fatal mint, the `sandboxWrite==="none"`/broker-on arms, `agent-runner.ts` `startAgentSession`) can send repo content to the LLM. The gate sits at the workspace-path resolver, and the `query(` census pins it (T25).
- **`vi.unstubAllEnvs` does not clear inherited env under `doppler run`.** Credential-isolation tests must delete the variable and assert its absence at case start (Guard 1 H1).
- **Binding takes effect only on redeploy.** The binding set is a code constant (S1), so partner onboarding waits for the deferred Gate-A path. The ≤ 60 s unbound TTL exists only to limit GitHub API calls from unbound installers.
- **#14308 rebase overlap.** It also edits `terraform-target-parity.test.ts`. Keep this PR's edit to the exemption line plus the row count, and rebase on whichever lands second.
- **Public repo.** Only the jikig-ai org id is committed. Partner identifiers will live in prd Doppler once the deferred Gate-A path exists.
- **Fail-closed repairs must also be refused** (`plan-sharp-edges.md`, #7453). The one-line repairs a stuck agent would type, and what refuses each:
  - flip a call site to `"ops"`: refused by Guard 1 row 7, the `OPS_FILES` census;
  - add an account id to `DOGFOOD_ACCOUNT_IDS`: refused by Guard 3 row 1;
  - read bindings from an env var: refused by Guard 3 row 2;
  - export `CUSTOMER_GITHUB_APP_ID=$GITHUB_APP_ID`: refused at call time by `appCredentials("customer")` (Guard 1 row 6, S4). The drift probe's slug assertion is the second detector.
- **Legal sweep for the ADR status flip** (`plan-sharp-edges.md`, #9094). Checked at plan time: `knowledge-base/legal/` has no future-tense or NOT-YET-ACTIVE claim about the dual-App mechanism. `segment-b-design-partner-agreement-draft.md` already describes a "scoped GitHub App installation", which matches the customer App. The work phase re-runs `grep -rn -i 'github app' knowledge-base/legal/` after the ADR edit.
- **Typecheck command.** Use `cd apps/web-platform && ./node_modules/.bin/tsc --noEmit`. The root has no npm workspaces, so the `npm run -w` form aborts.
- **Sibling dogfood rows on one repo.** `repo-connect-guard.ts` can return a 409 for the second workspace connecting the same `repo_url`, on any path (S3). Phase 0 step 5 records shared rows.
- **Wireframe location.** The `.pen` was produced under the specs directory because of the planning-phase write constraint. Work Phase 0 step 0 moves it into `knowledge-base/product/design/onboarding/`. Do not leave it under specs, or the archive step will bury it.
