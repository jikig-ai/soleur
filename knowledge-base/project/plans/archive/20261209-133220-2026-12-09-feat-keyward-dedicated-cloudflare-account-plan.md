---
title: "keyward: move to the dedicated Cloudflare account before its first deploy"
date: 2026-12-09
slug: feat-keyward-dedicated-cloudflare-account
branch: feat-one-shot-13799-keyward-dedicated-cf-account
issue: 13799
closes: 13799
refs: [13762, 13780, 13779, 13620]
type: feat
priority: p1
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# keyward: move to the dedicated Cloudflare account before its first deploy

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-09
**Sections enhanced:** 11 (Phase 0, Phase 1.3, Phase 1.4, Phase 2.1, Phase 2.6, Phase 3, Alternatives, Encryption Posture, Guard Contract, User-Brand Impact, Operator Holds)
**Agents used:** a verify-the-negative and post-edit self-audit sweep, `soleur:engineering:review:security-sentinel`, `soleur:engineering:review:user-impact-reviewer`, `soleur:engineering:research:best-practices-researcher`, and a third batched `soleur:engineering:cto` ruling (S1-S7). The full every-agent fan-out was not run: this plan had already been through a seven-seat plan review and two CTO ruling batches the same day.

### Key Improvements

1. Token capture moves to the reviewed #12931 pattern: a Node-side `page.request` POST into a sha-pinned one-shot sink, so a token value never enters the page, a tool result or the transcript (S1, Guard 5).
2. No write-capable keyward credential stays on disk: the deploy token and the minter are minted per deploy with a 1-day expiry and revoked after every attempt (S7). This PR mints only a read-only rehearsal token.
3. `deploy()` refuses Terraform state it did not write, via an ETag pin (S6, Guard 6).
4. The PQ pre-flight refuses proxies and extra CAs, and matches `kex=`, `tls=` and `h=` exactly.
5. Phase 0.2b counts objects instead of trusting `KeyCount`, and covers the `env:/` prefix.

### New Considerations Discovered

- The repo's Playwright proxy refuses `outputDir`, so the earlier `filename` capture would have written into the server's default output directory.
- `main.test.sh` refuses any local outside `LOCALS_EXACT`, so `local.cf_account_id` must be pinned there.
- The slot-0 Playwright profile's Cloudflare session reaches the keyward account while one user belongs to both accounts (S2 residual; U4 is the operator's choice).
- An ORIGIN binding stops cross-hostname replay only; same-host replay after a DO state loss is bounded by `not_after` (S4).

## Overview

keyward (ADR-341) has not been deployed yet. This plan moves its Worker, its deploy path, its watcher token, its custody audit and its uptime monitor from the main Soleur Cloudflare account to a dedicated account that holds nothing else, served on that account's workers.dev hostname. It also settles the post-quantum signature question for the admin and host keys and records the post-quantum TLS client requirement for the host's release call.

## Research Insights

### Premise Validation (Phase 0.6)

- **#13799** OPEN, `type/chore`. The founder decision the issue asks for is answered in the brief: option 1, account `ef4cdddb9aae42cb52055c99a4e8b912` exists and is on Workers Paid, hostname = that account's workers.dev. Not re-asked.
- **#13762** OPEN (slice B requirements). Item 1 (PQ TLS fail-closed client) and item 6 (ML-DSA admin keys) are touched here; items 2-5 and 7 belong to slice B. It stays open: **Ref #13762**, not Closes.
- **#13780** OPEN (PQC epic). Signatures are its Class C (non-HNDL, Wave 4, #13779 "Keyward v2 signature agility"). **Ref #13780.**
- **#13670** OPEN (act 1), **#13712** OPEN (Better Stack incident `DNS lookup failure` on `keyward.soleur.ai`): context only. #13712 auto-resolves when the monitor turns green after the first deploy.
- **#13620** OPEN: Ref only.
- **#13199** OPEN (move the R2 state buckets off the legacy account). The archived ADR-341 plan's alternatives row reads `Dedicated Cloudflare account | Loses the soleur.ai custom domain and collides with #13199.` The collision is the Terraform backend: `apps/keyward/infra/main.tf` stores state in `soleur-terraform-state` on the legacy account's R2 endpoint, admitted to the shrink-only ratchet by a CTO ruling (`plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts`, LIVE and P1_BASELINE entries plus `CAPS.roots: 10`, "moves with #13199 P4"). keyward has never been applied, so no state object exists yet.
- **"The host release URL"** does not exist in code: the slice-B host client (`apps/web-platform/infra/keyward-client.sh` in the archived plan) was never built. The archived plan names the URL only in prose (`POST https://keyward.soleur.ai/v1/...`). The plan response is a single committed constant plus the ADR text, not an edit to a host script.
- **Collision pre-check** (`collision-precheck.sh 13799|13762|13199`): the only open PR naming #13799 is this one (#13809). The foreign rows are `test-all.sh` runs in unrelated worktrees.
- **Doppler (names only, read 2026-12-09):** `soleur/prd_terraform` holds `CF_ACCOUNT_ID`, `CF_ZONE_ID`, `CF_R2_ACCOUNT_ID` (+ `_PREV`); no `KEYWARD_*` key exists yet anywhere (the `KEYWARD_WATCH_CF_TOKEN` key is written by this root's first apply; the old account and zone watch keys are cut). `apps/web-platform/infra` already manages `doppler_secret` resources in `prd_terraform` (`web-arm-write-token.tf`, `ci-ssh-key.tf`), applied by `apply-web-platform-infra.yml`'s `-target` list.
- **Admin keys are already committed** (`apps/keyward/worker/src/config.js` `ADMIN_KEYS`, Ed25519 SPKI from act-1 keygen). Any change to the key scheme is an operator round trip before the first deploy.

### Measurements taken in this session (2026-12-09)

- `openssl s_client -groups X25519MLKEM768` (OpenSSL 4.1.1) to `workers.dev` and to `keyward.soleur-keyward.workers.dev`: `Negotiated TLS1.3 group: X25519MLKEM768`, certificate verified. `*.soleur-keyward.workers.dev` resolves (a registered account subdomain); unregistered names do not resolve. **Whether `soleur-keyward` is the dedicated account's subdomain is unverified**: Phase 1 reads it from `GET /accounts/{id}/workers/subdomain`.
- `curl --curves X25519MLKEM768 https://keyward.soleur-keyward.workers.dev/health` returns `error code: 1042` / HTTP 404 (no Worker yet). `curl --curves X25519` also connects: the edge accepts classical clients, so fail-closed can only be a client property.
- Bun 1.4.5 `crypto.subtle`: ML-DSA-65 generateKey/sign/verify with `context` works; SPKI 1,974 B, PKCS#8 (seed form) 54 B, signature 3,309 B. Node 26.14 likewise.

### External documentation

- Workers Web Crypto supports ML-DSA-44/65/87 and ML-KEM-768/1024 behind the `webcrypto_modern_algorithms` compatibility flag, published 2026-10-01; JWK (`AKP`) is the only documented format; "The API is based on a draft, and we want feedback from library authors before treating it as stable" ([changelog](https://developers.cloudflare.com/changelog/post/2026-09-28-webcrypto-modern-algorithms/), [blog](https://blog.cloudflare.com/workers-ml-kem-ml-dsa-support/)). Ed25519 needs no flag.
- `@noble/post-quantum` 0.7.1: "has not been independently audited yet"; no constant-time claim.
- `request.cf` exposes `tlsVersion`, `tlsCipher`, `tlsClientHelloLength`, `tlsClientExtensionsSha1(Le)`, `tlsClientCiphersSha1`, `tlsClientRandom`, `tlsClientAuth`: **no key-exchange group**, so the Worker cannot refuse a non-PQ request; Cloudflare offers no server-side "PQ only" switch ([request docs](https://developers.cloudflare.com/workers/runtime-apis/request/), [PQ docs](https://developers.cloudflare.com/ssl/post-quantum-cryptography/)).
- `curl --curves <list>` replaces OpenSSL's default group list; a list of only `X25519MLKEM768` has no fallback and the handshake aborts if the server lacks the group ([curl manpage](https://curl.se/docs/manpage.html)). Ubuntu 26.04 ships OpenSSL 3.5.6; Ubuntu 24.04 ships 3.0 (cannot negotiate it).
- Account workers.dev subdomain: `GET/PUT /accounts/{id}/workers/subdomain` (`result.subdomain`); no Terraform resource exists ([API](https://developers.cloudflare.com/api/resources/workers/subresources/subdomains/)). `cloudflare_workers_script_subdomain { enabled, previews_enabled }` controls the script's workers.dev route; disabling workers.dev does not disable version or deployment URLs ([workers.dev](https://developers.cloudflare.com/workers/configuration/routing/workers-dev/)).
- Account-owned tokens: dashboard Manage account → Account API tokens; expiry and IP filters supported; verified at `/accounts/{id}/tokens/verify`; value shown once ([account-owned tokens](https://developers.cloudflare.com/fundamentals/api/get-started/account-owned-tokens/)).

### Repository facts the plan acts on

- `apps/keyward/bin/keyward-admin.ts`: `baseUrl()` default `https://keyward.soleur.ai` (untested default); `deploy()` reads `CF_ACCOUNT_ID`/`CF_ZONE_ID` from `soleur/prd_terraform` and passes `TF_VAR_cf_zone_id`; the custody audit gets `CF_ACCOUNT_ID` from the same read; `smoke()` checks `/health`, one unsigned 401, telemetry count.
- `apps/keyward/infra/worker.tf`: `cloudflare_workers_script_subdomain` `enabled = false`, `cloudflare_workers_custom_domain` on `var.cf_zone_id` / `keyward.soleur.ai`. `tokens.tf`: watch token has a zone-scoped `Workers Routes Read` policy on `var.cf_zone_id`, writes `KEYWARD_WATCH_CF_ZONE_ID`. `variables.tf`: `cf_zone_id` with a 32-hex validation.
- `apps/keyward/infra/main.test.sh` (Guard 3) holds closed sets (`RESOURCE_TYPES`, `VARIABLES`, `PROVIDERS`, `DATA_TYPES`); removing a resource or variable keeps it green, adding one requires an allowlist entry. It does not read the backend or token policies.
- `apps/web-platform/server/inngest/functions/cron-keyward-deploy-watch.ts`: `KEYWARD_EXPECTED.hostname = "keyward.soleur.ai"`; `deploy_mismatch cause=workers_dev` when workers.dev OR previews is on; custom domains must equal the hostname; `readZone` lists `zones/{zone}/workers/routes`; the config gate blinds every run unless `KEYWARD_WATCH_CF_ZONE_ID` is 32-hex. Its test file has a parity test that parses `worker.tf` and requires the custom-domain resource.
- `apps/keyward/bin/keyward-custody-audit.sh` is account-generic (account enters only through `CF_ACCOUNT_ID`); it lists account tokens, members and user groups, not user tokens (declared residual).
- `apps/web-platform/infra/uptime-alerts.tf` `betteruptime_monitor.keyward_health` `url = "https://keyward.soleur.ai/health"`; applied by `apply-web-platform-infra.yml` on merge (its `-target` list includes it). `control-do.test.js` pins its `required_keyword` only.
- `scripts/encryption-posture-ledger.json`: connection `operator machine -> keyward.soleur.ai` with `pqc_evidence` "unmeasured until Wave 1 live probe (#13768)"; the watcher connection's `does_not_defend` names the soleur.ai zone read.
- `knowledge-base/engineering/architecture/diagrams/model.c4`: no keyward element; edges `founder -> cloudflare` and `api -> cloudflare` describe keyward; the `cloudflare` element's description starts "TWO ACCOUNTS, ONE VENDOR, ONE DPA" (false after a third account; `model.likec4.json` is generated from it).
- `scripts/check-cloudflare-token-drift.sh` enumerates `CF_API_TOKEN*` Doppler keys only; the keyward tokens are local files, so it is unaffected.
- `knowledge-base/operations/expenses.md` already carries a keyward row (`Cloudflare Workers + Durable Objects (keyward) | ... | 0.00 | approved-not-billing`) that says it runs on the Soleur account.

### Institutional learnings applied

- The #12931 Phase 5 mint (runbook `knowledge-base/engineering/operations/runbooks/cloudflare-old-login-token-remint.md` §5; bodies `p5-mint.js`, `p5-revoke.js`, `p5-sink.py` in `knowledge-base/project/specs/archive/20261127-221105-feat-one-shot-12931-phase5-token-remint/`), with `integration-issues/2026-11-28-cloudflare-dashboard-edge-refuses-in-page-writes.md` and `security-issues/run-code-has-no-fetch-and-a-scoped-opt-out-moves-the-risk-to-server-choice-20261128.md`: the token POST runs Node-side through `page.request`, the value goes to a one-shot 127.0.0.1 sink that writes a 0600 file, the body runs only through `browser_run_code_unsafe` on the strict repo registration, and the tool result carries only an id prefix and a status (CTO S1). `2026-05-19-playwright-click-navigate-auto-snapshot-leaks-modal-tokens.md`: never snapshot a token panel.
- `2026-12-08-keyward-custody-audit-empty-listing-and-name-drift.md`: empty listings answer `total_pages: 0`; newer Workers groups end in `Admin`/`Editor`; run the audit against the new account before any enrollment.
- `security-issues/2026-12-06-key-custody-is-every-copy-not-the-disk.md`: list every copy of each credential (local file, Playwright output dir, state, Doppler).
- `2026-12-07-keyward-review-every-fix-round-found-the-class-one-layer-out.md`: name the property and check every path that reaches it (here: every consumer of the hostname and of the account id).
- `2026-05-12-playwright-mcp-isolated-flag-wipes-oauth-sessions.md`: the mint needs a persistent browser profile.

### Functional overlap

Community registries hold nothing that moves a key-release Worker between accounts; nearest neighbours are generic Cloudflare Workers skills and a generic PQ code migrator. Build in-house.

### Property List (Phase 0.6b)

- P1. No member, account token or user group of the main Soleur Cloudflare account can deploy, bind or route the keyward Worker.
- P2. `ORIGIN`, the dedicated account's workers.dev URL, reaches the keyward script; its workers.dev route is on, previews are off and it has zero custom domains. (Version and deployment URLs exist regardless, so "exactly one hostname" is not claimed; signatures bind `ORIGIN`, so another hostname changes no authorization result.)
- P3. `deploy` and the custody audit target the dedicated account through a keyward-specific setting, never the main account's `CF_ACCOUNT_ID`/`CF_ZONE_ID`.
- P4. The hourly watcher measures the dedicated account and reads the new intended shape as a match, so it neither blinds nor pages on every run.
- P5. The Better Stack monitor watches the new `/health` URL.
- P6. No token value enters the transcript, Doppler, GitHub or a world-readable file.
- P7. The PQ-signature question for the admin and host keys has a recorded, evidence-backed ruling.
- P8. The release client's PQ-TLS fail-closed requirement is stated against the new hostname, and an executable check shows that hostname negotiates the group.
- P9. ADR-341, the README, the ledger and the C4 model describe the system as it will run.

### Cut List (Phase 0.6b)

- Store the new deploy and minter tokens in Doppler → P6 → already covered by the ADR-341 D2 local-file path (now `$XDG_RUNTIME_DIR/keyward/{deploy,minter}-token` on tmpfs, read through `KEYWARD_DEPLOY_TOKEN_FILE` and `--minter-token-file`; phase0 3.5 and CTO ruling D6); Doppler storage would put every Doppler reader back into deploy custody (CTO ruling T2).
- A keyward zone id Doppler key → no property: the dedicated account has no zone.
- A custom domain or a CNAME from soleur.ai → P2 → the operator named no domain; workers.dev covers it.
- A Worker-side refusal of non-PQ TLS → P8 → impossible: `request.cf` carries no key-exchange group.
- Editing "the host release URL" in a host script → P8/P9 → no such script exists (slice B); a committed constant plus the ADR text covers it.
- A watcher zones read plus an account-wide Zone Read grant → P2 → cut at plan review (CTO F2): a zone cannot reroute `ORIGIN` on workers.dev, signatures bind `ORIGIN`, adding a zone needs account write that the custody audit lists, and the read could not tell "no zones" from "no grant".
- A `SUITES` registry, per-role `ADMIN_KEYS` lists and `host_suite` → P7 → cut at plan review (CTO F1): only the signed bytes that the slice B client mirrors are costly after enrollment; the rest costs the same in the ML-DSA PR and in slice B.
- A watcher account id read from Doppler (`KEYWARD_WATCH_CF_ACCOUNT_ID`) → P4 → cut (CTO F4): the watcher queries the committed constant, so there is no input to swap.
- A `curl --version` parser in `smoke()` → P8 → cut (CTO F6): `curl --curves X25519MLKEM768` already fails closed, and the CLI's own `fetch` of `/cdn-cgi/trace` measures the real client.

## Research Reconciliation — Spec vs. Codebase

| Claim (issue #13799 / brief) | Reality on `main` | Plan response |
|---|---|---|
| "Update ... the host release URL" | No host client exists; slice B was never built. The URL appears only in the archived plan's prose. | Add one committed origin constant (`ORIGIN` in `apps/keyward/worker/src/config.js`) that the CLI, the monitor parity test and slice B read; state it in the ADR. |
| "keyward-specific Doppler keys instead of prd_terraform's CF_ACCOUNT_ID and CF_ZONE_ID" | `deploy()` reads both from `soleur/prd_terraform` (`keyward-admin.ts` `dopplerGet(... "CF_ACCOUNT_ID")`, `"CF_ZONE_ID"`). | One key, `KEYWARD_CF_ACCOUNT_ID`, written by Terraform (`apps/web-platform/infra`); no zone key, the account has no zone. `deploy()` refuses when it differs from the committed constant (T4); the watcher uses the constant directly (T4 as amended, F4). |
| "the watch token's account and zone scopes in tokens.tf" | Zone-scoped `Workers Routes Read` on `var.cf_zone_id`. | Drop the zone policy and the zone variable; the watch token keeps its account-scoped reads and gains no grant (T5 as amended, F2). |
| "Update the custody audit target" | The audit script is account-generic; the target comes only from `deploy()`'s `CF_ACCOUNT_ID` read. | The script is unchanged; `deploy()` passes the pinned dedicated account id. |
| "Check the collision with #13199" | keyward state is on the legacy R2 endpoint by a 2026-12-07 CTO ruling; it moves with #13199 P4. | Keep state where it is (T3); the ADR amendment records it. |
| "Decide on PQ signatures now ... check native Workers support first" | Workers supports ML-DSA only behind a draft-API compatibility flag; admin keys already committed as Ed25519. | Bind a fixed suite name and the committed `ORIGIN` into the signed bytes now (`keyward/v2`), Ed25519 at first deploy, dated ML-DSA trigger (T1, T1b). |
| "New deploy and minter tokens must be minted on the new account" | The README prescribes account-owned tokens with explicit permission lists; the current ones live on the main account. | Agent mints via Playwright into 0600 files (T2, T2a); deploy token permissions shrink (no zone grant). |

## Problem Statement

keyward is the service that will hand the git-data host its LUKS passphrase. Whoever can deploy its Worker can read every key-encryption key (ADR-341 Decision 5). On the main Soleur Cloudflare account that set is the founder, the deploy token and a short-lived minter, plus every future member, token or user group of the busiest account Soleur runs. The founder chose to remove all of that from the deploy path by giving keyward an account of its own before the first deploy, when the move costs nothing: no state, no Durable Object, no KEK and no enrolled host exists yet.

The code assumes the main account everywhere: the Doppler reads in `deploy()`, the `soleur.ai` zone in `worker.tf` and `tokens.tf`, the custom domain the watcher expects, the monitor URL, and the ADR text. Moving the account without moving each of these leaves keyward undeployable, a watcher that pages every hour, or an ADR that describes a system that does not exist.

## Proposed Solution

Retarget every account- and hostname-bound surface to the dedicated account and its workers.dev URL, with the account id pinned in code and cross-checked against a keyward-specific Doppler key; adapt the watcher to the zone-less shape; bind a fixed suite name and the committed origin into the signed request bytes so the bytes the host client will mirror need no later break; gate the deploy on the CLI's measured PQ key exchange, before and after the apply; mint the new account's tokens through Playwright into the operator's 0600 files; and amend ADR-341.

### Implementation Phases

#### Phase 0 - Preconditions (agent; read-only except the subdomain registration in 0.1)

1. Playwright with the persistent profile (never `--isolated`): open the dedicated account (`https://dash.cloudflare.com/ef4cdddb9aae42cb52055c99a4e8b912`). Record from the page, never a token value:
   - the account's workers.dev subdomain (Workers & Pages overview). Expected `soleur-keyward` from the DNS evidence above; the recorded value is authoritative. If none is registered, register `soleur-keyward` there (the only write in this phase; it creates no credential). Provider 5.30 has no resource for the account subdomain (only the per-script `cloudflare_workers_script_subdomain`; checked by the terraform-architect review and the docs research), so this one-time account setting stays outside Terraform; the watcher's `account_subdomain` check is its drift guard if Phase 3.5 shows the watch token's grants can read it (CTO F3).
   - Members: exactly one, the founder. Account API tokens: none yet. Plan: Workers Paid, with its renewal date and amount from Billing (Phase 2.5 writes them to `expenses.md`).
2. Main account, read-only (Playwright): list account API tokens whose name contains `keyward`; record id, name, permissions, last-used. Then prove the id of the current local deploy token before it is replaced:

   ```bash
   # prints only the token id and status; the value never reaches stdout.
   # --disable first: a ~/.curlrc with verbose/trace would otherwise dump the Authorization header.
   curl --disable -sS --max-time 20 -H @<(printf 'Authorization: Bearer %s\n' "$(cat ~/.config/keyward/deploy-token)") \
     "https://api.cloudflare.com/client/v4/accounts/$(doppler secrets get CF_ACCOUNT_ID -p soleur -c prd_terraform --plain)/tokens/verify" \
     | jq -c '{id: .result.id, status: .result.status}'
   ```

   If the account endpoint does not return `active` (the old token may be a user token), repeat against `https://api.cloudflare.com/client/v4/user/tokens/verify`. If the file is absent, record "no local main-account deploy token" and skip.
2b. Confirm the root was never applied, so removing the custom domain and moving the provider account cannot meet existing state (a state entry for `cloudflare_workers_script.keyward` on the main account would force a replace that `prevent_destroy` refuses). Read-only, with the backend credentials `deploy()` already uses (CTO F8):

   ```bash
   AWS_ACCESS_KEY_ID=$(doppler secrets get TF_STATE_AWS_ACCESS_KEY_ID -p soleur-infra-privileged -c prd --plain) \
   AWS_SECRET_ACCESS_KEY=$(doppler secrets get TF_STATE_AWS_SECRET_ACCESS_KEY -p soleur-infra-privileged -c prd --plain) \
   aws s3api list-objects-v2 --bucket soleur-terraform-state --prefix keyward/ \
     --endpoint-url https://4d5ba6f096b2686fbdd404167dd4e125.r2.cloudflarestorage.com --region auto \
     --query 'length(Contents || `[]`)' --output text
   ```

   Run it for `--prefix keyward/` and for `--prefix env:/` (where Terraform keeps non-default workspaces). Accept "absent" only when both commands exit 0 and print `0` (counting `Contents` rather than reading `KeyCount`, whose presence in R2's ListObjectsV2 response is not documented). Any key present (`STATE_PRESENT`), a non-zero exit or an unparsable answer (`STATE_UNKNOWN`: 403, DNS failure, expired key) stops the work phase: the plan's no-migration premise is unproven and the CTO rules on the state before anything else.
3. The founder's user API tokens (My Profile → API Tokens) and authorized OAuth apps (for example `wrangler login` grants and MCP connectors), read-only: record name, account scope ("All accounts" or listed accounts) and permission summary for each. The Global API Key cannot be narrowed, only rolled; it is recorded as a standing residual rather than a T7b item. Any token whose reach includes the keyward account with Workers Scripts, API Tokens, Pages, Zone or DNS write, and the Global API Key, becomes a residual row in the ADR amendment and one narrowing issue (T7).
4. Read `~/.config/keyward/custodians` (member ids or emails, not a secret). If it lists only main-account member ids, append the founder's email so the custody audit recognizes the sole member of the new account (one line, mode kept 0600).

#### Phase 1 - Code (TDD: failing tests first)

1. **Account and hostname constants.** `apps/keyward/worker/src/config.js`: add `CF_ACCOUNT_ID = "ef4cdddb9aae42cb52055c99a4e8b912"`, `WORKERS_SUBDOMAIN = "<value recorded in Phase 0>"` and `ORIGIN = "https://keyward.<that value>.workers.dev"`, written out as one full string literal (not a concatenation), so the watcher parity test's regex and a shell client can read it; a worker test asserts `ORIGIN === "https://keyward." + WORKERS_SUBDOMAIN + ".workers.dev"`. All public values; the comment says the release client (slice B) must use `ORIGIN` and no other host.
2. **Terraform root** (`apps/keyward/infra`):
   - `variables.tf`: drop `cf_zone_id` and `cf_account_id`; add `locals { cf_account_id = "ef4cdddb9aae42cb52055c99a4e8b912" }` with a comment naming the dedicated account and T4 (CTO F5: a local cannot be overridden by a caller). Every `var.cf_account_id` reference in the root becomes `local.cf_account_id`.
   - `worker.tf`: `cloudflare_workers_script_subdomain.keyward` `enabled = true`, `previews_enabled = false`; delete `cloudflare_workers_custom_domain.keyward`; rewrite the comments (workers.dev is now the only way in; previews stay off because a preview URL can run an undeployed version that binds `KeywardDO`).
   - `tokens.tf`: drop the `workers_routes_read` data source, the zone policy and its entry in the Read-only `precondition` `concat()`, so the watch token keeps only its account-scoped reads and gains no grant (CTO F2); delete `doppler_secret.keyward_watch_cf_zone_id` and `doppler_secret.keyward_watch_cf_account_id` (the watcher no longer reads an account id, CTO F4); header comment lists the remaining reads.
   - `main.tf`: comments only. The provider comment loses "zone Workers Routes:Edit" and names the dedicated account; a new comment says the backend stays on the legacy endpoint until #13199 P4 (T3). The backend block is byte-identical.
   - `main.test.sh`: drop `cf_zone_id` and `cf_account_id` from `VARIABLES`; add `cf_account_id` to `LOCALS_EXACT` with its pinned literal (`locals` is already in `BLOCK_KINDS`, but any local name outside `LOCALS_EXACT` is refused); retarget the mutation-14 fixture string that contains `var.cf_account_id` to `local.cf_account_id`; remove `cloudflare_workers_custom_domain` from `RESOURCE_TYPES`, so re-adding a custom domain fails Guard 3's closed set; update the `main.test.sh` row-count comment; add a mutation row for each removal; rewrite the URLs in existing mutation rows 15 and 26 (`https://keyward.soleur.ai/...`) to a neutral host such as `https://example.invalid`; update `EXPECTED_OK` (and the comment in `scripts/guard-vacuity-floor.test.sh` that quotes it).
3. **Operator CLI** (`apps/keyward/bin/keyward-admin.ts`). New logic lives in exported pure helpers with injected `get`/`run`/`fetch`/`sleep`, because `deploy()` and `smoke()` are not exported and `dopplerGet`/`run()` call `spawnSync` directly; the tests drive the helpers.
   - `baseUrl()` default becomes `ORIGIN` imported from `config.js`. `deploy` and `smoke` refuse when `KEYWARD_URL` is set and differs from `ORIGIN`, so the PQ claim covers the host that was smoke-tested.
   - `resolveDeployAccount(get)`: reads `KEYWARD_CF_ACCOUNT_ID` from `soleur/prd_terraform` and refuses unless it equals `CF_ACCOUNT_ID` from `config.js` (a tripwire: the deploy uses the pinned constant either way). `deploy()` drops the `CF_ACCOUNT_ID`/`CF_ZONE_ID` reads and `TF_VAR_cf_zone_id`/`TF_VAR_cf_account_id`, and passes the pinned id to `cfVerify` and the custody audit. The environment stays minimal.
   - `pqPreflight(fetchFn, runFn, env)` (CTO F6), run by `deploy()` before `terraform init` and by `smoke()` first: refuse first when any of the names in `PQ_REFUSED_ENV` is set (upper or lower case), or when Bun was started with debugger or preload flags (`--inspect*`, `-r`/`--require`, `--preload`), because an intercepting proxy, extra CA, TLS override, request trace, debugger, preload or other Doppler identity would make the trace describe the wrong connection or see the tokens; (1) the CLI's own `fetch` of `${origin}/cdn-cgi/trace` must contain the exact line `kex=X25519MLKEM768`, the line `tls=TLSv1.3`, and `h=` equal to the `ORIGIN` host; (2) `curl --disable --noproxy '*' --proto '=https' --curves X25519MLKEM768 --max-time 10 -sS -o /dev/null -w '%{http_code}' ${origin}/health` must exit 0 (a completed handshake; any HTTP code, since the route answers 404 before the first deploy). No `curl --version` parse.
   - `pqPostApply(runFn, sleep, env)`, run by `deploy()` after the apply: the same curl against `ORIGIN`, up to 12 tries 5 s apart, must return 200 (raised from 6 tries at review). A failure there throws "applied, smoke failed: re-run keyward-admin smoke", not a deploy failure message, because the Worker is live.
   - `stateGuard(...)` (CTO S6), run by `deploy()` just before `terraform init`: with no pin file `$KEYWARD_HOME/state.etag` (default `~/.config/keyward`, 0600), `list-objects-v2` on `keyward/` and `env:/` must exit 0 with zero objects; with a pin file, the live ETag of `keyward/terraform.tfstate` must equal the pin, else refuse. `deploy()` re-pins after every `terraform apply`, successful or not, so a mismatch means someone else wrote the state. A lost pin file (new machine) needs a typed `--accept-state-etag <etag>`.
   - Every failure is an `AdminError` (exit 1) with a distinct message; there is no separate exit code.
   - HELP and the deploy-token comments drop the zone grant.
   - `adminRequest()` signs the new canonical bytes (Phase 1.4).
4. **Signed format: suite and origin in the bytes** (T1, T1b as ruled by CTO F1; `apps/keyward/worker/src/`):
   - `crypto.js`: `canonical()` emits `["keyward/v2", ORIGIN, "ed25519", method, path, label, counterOrNonce, bodySha256]`. `ORIGIN` is imported from `config.js` and never taken from `request.url`; the suite is a fixed constant the verifier supplies and never reads from the request. Its callers' arguments do not change. The signing prefix moves to `keyward/v2`; the passphrase domain stays `keyward/v1/passphrase|...` (D6 unchanged, no KEK exists either way). Binding `ORIGIN` stops a request captured against one hostname or account from being replayed on another (CTO S4). On the same hostname, replay after a loss of Durable Object state is bounded by the admin `not_after` (at most 600 s, `policy.js`), and host releases additionally need an enrolled meta with a persisted counter.
   - Unchanged on purpose: `verifySignature`, `adminRole` (full then lock), `adminKeysCommitted`, `ADMIN_KEYS` in `config.js`, `label-do.js` (including the 200-character `host_pub` cap), `policy.js`, `control-do.js`. The suite registry, per-role key lists and `host_suite` were cut (F1); slice B's enroll carries `host_suite` before the first enrollment (comment on #13762, Phase 2.6).
   - `test/fixtures/canonical.json`: regenerate the `canonical` cases with the new prefix, `ORIGIN` and the suite, computing expected values with `sha256sum`/`openssl` (the fixture's stated discipline), not with `crypto.js`; passphrase cases unchanged. Generate them only after Phase 0.1 has recorded the subdomain, because `ORIGIN` is inside the bytes.
   - A control-do test sends a request addressed to a different host, signed over `ORIGIN`, and expects it to verify, so the Worker is shown to read `ORIGIN` from config rather than from the request.
5. **Watcher** (`apps/web-platform/server/inngest/functions/cron-keyward-deploy-watch.ts`, T4/T5 as amended by CTO F2-F4):
   - `KEYWARD_EXPECTED` gains `account: "ef4cdddb9aae42cb52055c99a4e8b912"`, `workersSubdomain`, and `hostname = keyward.<subdomain>.workers.dev`. Every Cloudflare read uses `KEYWARD_EXPECTED.account`; `KEYWARD_WATCH_CF_ACCOUNT_ID` and `KEYWARD_WATCH_CF_ZONE_ID` are no longer read, and the config gate requires only `KEYWARD_WATCH_CF_TOKEN`. A token scoped to another account gets 403 on the real one and lands in the existing `watch_blind` catch-all.
   - workers.dev: mismatch when `enabled` is not `true` or `previews_enabled` is not `false` (`cause=workers_dev`). `readDeployed` changes `subdomainEnabled: sub.enabled !== false` to `sub.enabled === true`: the old reading was safe only while "off" was expected, and now a missing or non-boolean field must count as a mismatch. `previewsEnabled` keeps `sub.previews_enabled !== false`.
   - custom domains: any entry is `deploy_mismatch cause=domains`.
   - account subdomain (kept only if Phase 3.5's Workers-Scripts-Read-only rehearsal token gets 200 from it, CTO F3): `GET /accounts/{id}/workers/subdomain`, `result.subdomain` must equal `workersSubdomain` (`cause=account_subdomain`; unreadable → `watch_blind cause=cf_account_subdomain`). It catches a re-registration of the old subdomain by someone else, whose `/health` Better Stack would see as green. On a 403 the read is dropped and nothing is added to the watch token.
   - no zones read.
   - delete `readZone` and `routeCoversHost` (and its test table) once nothing calls them.
   - header comment and the credentials paragraph rewritten.
6. **Test updates**: `cron-keyward-deploy-watch.test.ts`: fixtures import `KEYWARD_EXPECTED.account` instead of the synthetic `ACCOUNT = "0123…"` literal; the scoping test's allowed prefix becomes `/accounts/{KEYWARD_EXPECTED.account}/` only (no `/zones/` read remains); inverted workers.dev rows; zero-domain row; account-subdomain rows (if kept); config rows; a row setting `KEYWARD_WATCH_CF_ACCOUNT_ID` to another id that asserts every fetched URL still uses the constant; parity test reads `worker.tf` for `enabled = true`/`previews_enabled = false`, the absence of `cloudflare_workers_custom_domain`, and `config.js` for the subdomain, account and origin. `apps/keyward/worker/test/*.test.js`: BASE from `ORIGIN`; the new canonical; the different-host control-do test; the CLI default equals `ORIGIN`; `resolveDeployAccount`, `pqPreflight` and `pqPostApply` rows (Guard 4); a parity test that `uptime-alerts.tf` `keyward_health.url == ORIGIN + "/health"`; a parity test that the keyward root's `local.cf_account_id` equals `config.js` `CF_ACCOUNT_ID`; the Guard 1 census test. `keyward-custody-audit.test.sh` unchanged.
7. **Web-platform infra**:
   - `apps/web-platform/infra/uptime-alerts.tf`: `url = "https://keyward.<subdomain>.workers.dev/health"`; comment names the dedicated account.
   - new `apps/web-platform/infra/keyward-account.tf`: `doppler_secret.keyward_cf_account_id` (`project = "soleur"`, `config = "prd_terraform"`, `name = "KEYWARD_CF_ACCOUNT_ID"`, `value = "ef4cdddb9aae42cb52055c99a4e8b912"`), with a header comment (not a secret; T4 cross-check; written here because the keyward root cannot write its own input).
   - `.github/workflows/apply-web-platform-infra.yml`: add `-target=doppler_secret.keyward_cf_account_id` beside `betteruptime_monitor.keyward_health`. `plugins/soleur/test/terraform-target-parity.test.ts` fails CI on a web-platform resource with no `-target=` line, so it checks this edit; nothing else mirrors the list (`scheduled-terraform-drift.yml` plans the full root). CI's Doppler `tf-var` name transformer will also export an unused `TF_VAR_keyward_cf_account_id` into web-platform plans, which Terraform ignores.

#### Phase 2 - Records

1. **ADR-341 amendment 2026-12-09** (via `soleur:architecture`; frontmatter unchanged except `related_adrs` gains ADR-343): dedicated account `ef4cdddb...` (Workers Paid, sole member the founder); what it removes (every main-account member, token and user group) and what it does not (Cloudflare itself; the founder's user tokens with "All accounts" reach and the Global API Key, listed from Phase 0.3; state on the legacy R2 bucket until #13199 P4, T3); workers.dev hostname and the zero-custom-domain watch (T5 as amended: no zones read, because signatures bind `ORIGIN` and adding a zone needs account write the custody audit lists); DNS for `*.workers.dev` is Cloudflare's zone, so the rerouting question reduces to Cloudflare itself; the PQ-signature ruling and its trigger (T1), and the signed bytes now carrying the suite name and `ORIGIN` (T1b), with the consequence that renaming the account subdomain or adding a custom domain later needs the Worker and the host client released in lockstep (CPO); `KEYWARD_CF_ACCOUNT_ID` described as a tripwire, not a source of truth (T4); the release client requirement restated against `ORIGIN` with the 2026-12-09 measurements (curl/OpenSSL 4.1.1 and Bun 1.4.5 `fetch` both negotiate `kex=X25519MLKEM768` per `/cdn-cgi/trace`), the pre- and post-apply PQ gates, and the residual that admin calls are not forced to PQ per call (T6); the agent-minted token path (T2a, S1: Node-side `page.request` POST into a one-shot 127.0.0.1 sink, value never in the page, a tool result or the transcript) and per-deploy 1-day deploy and minter tokens revoked after every attempt, so no write-capable keyward credential stays on disk between deploys (S7); the residual that the slot-0 Playwright profile's Cloudflare dashboard session reaches the keyward account while one Cloudflare user belongs to both accounts (S2); the state ETag pin in `deploy()` (S6); the state-custody residual (T3): state stays on the legacy account's R2 bucket (`4d5ba6f…`), which is neither the main nor the keyward account, so whoever can write that bucket and every holder of `TF_STATE_AWS_*` can influence an attended apply, the custody audit sees none of them, and #13199 P4 must move this state without an apply; the Alternatives sentence updated (a dedicated account, rejected in the original plan, is now adopted).
2. **C4** (`knowledge-base/engineering/architecture/diagrams/model.c4`): the `cloudflare` element description ("TWO ACCOUNTS" → three accounts, naming the keyward account as holding only the keyward Worker); edge `founder -> cloudflare` (deploys keyward on its dedicated account with an attended token); edge `api -> cloudflare` (watcher reads the dedicated account: workers.dev state, zero custom domains, account subdomain if kept); the keyward comment near `model.c4:907` ("on the Soleur Cloudflare…"); regenerate `model.likec4.json`; run `apps/web-platform/test/c4-code-syntax.test.ts`, `c4-render.test.ts` and `plugins/soleur/test/c4-count-parity.test.sh`.
3. **README** (`apps/keyward/README.md`): deploy token on the dedicated account with Workers Scripts Edit, Account API Tokens Read, Account Settings Read (no zone grant), 1-day, minted per deploy with `keyward-mint.js` and revoked after the attempt; watcher token line (Workers Scripts Read, Pages Read; no zone or account id key); the custody paragraph's "moves to a dedicated account" sentence becomes past tense; the token-mint procedure names `keyward-mint.js`, `keyward-revoke.js`, the pinned sink and the file targets.
4. **Ledger** (`scripts/encryption-posture-ledger.json`): connection `operator machine -> keyward.<subdomain>.workers.dev` moves from `pqc_kex: "vendor-blocked"` to `"hybrid-mlkem"` (CTO F7); its `pqc_evidence` cites the 2026-12-09 `/cdn-cgi/trace` measurement (`kex=X25519MLKEM768` from Bun 1.4.5 `fetch` and from curl/OpenSSL 4.1.1) and the pre-apply re-check; its `does_not_defend` adds that admin calls are not forced per call, that a runtime upgrade dropping the group is caught only at the next deploy, and that the check covers neither Terraform's connection to `api.cloudflare.com` (which carries the deploy token and the script) nor the slice B host release call; `disclosed_as` stays `not-publicly-claimed` (ADR-343 anti-overclaim). If the lint's overclaim check refuses `hybrid-mlkem`, use `classical-exception` with a `pqc_exception` tied to #13762. **Outcome (2026-12-09): the fallback fired.** The lint requires `min_tls_version` 1.3 for `hybrid-mlkem`, and the edge answered a `--tls-max 1.2` request, so `min_tls_version` stays 1.2 and the row is `classical-exception` (decision-challenges F7 note, ADR-341 amendment PQ paragraph). The watcher connection's `does_not_defend` drops the soleur.ai zone read; the `keyward.ed25519_envelopes` row's `enforced_at` and notes cite `canonical()` (suite and `ORIGIN` bound) and the T1 trigger. Run `python3 scripts/lint-encryption-posture.py --repo-sweep`.
5. **Expenses** (`knowledge-base/operations/expenses.md`): rewrite the existing keyward row as `Cloudflare Workers Paid (keyward account) | Cloudflare | hosting | 5.00 | active | <renewal read from the account's billing page in Phase 0.1>` with notes naming the third account and the alert owner for a lapsed renewal (Durable Objects stop if Workers Paid lapses) (COO). `knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md`: add the keyward account to its account table.
6. **Issues** (work phase, `gh`):
   - comment on #13779 with the T1 trigger, the suite and `ORIGIN` now in the signed bytes, and that the ML-DSA PR adds the per-role key list together with an at-most-2-entries, distinct-suites test and a rollover window (CTO F11);
   - comment on #13762 that items 1 and 6 are partly addressed here and what remains, and that slice B's enroll must carry `host_suite` before the first enrollment (CTO F1);
   - if Phase 0.3 found founder user tokens with reach into the keyward account, file one narrowing issue that blocks #13762's first enrollment (linked as a blocker, not only milestoned; CPO condition);
   - file one reminder issue dated 14 days before the watch token's `2027-12-01` expiry (the deploy token is per deploy, so F10's reminder is withdrawn by S7), so an expired watch token does not page `watch_blind` hourly;
   - at ship time, file the one post-merge follow-through issue carrying the Operator Holds sequence under the `soleur:operator-bootstrap` stage protocol (CTO F9).

#### Phase 3 - Mint body and rehearsal (agent; values never in the transcript; T2, T2b, CTO S1, S7)

Done after Phase 1 is green. No write-capable token is minted in this PR: the deploy token and the minter are minted per deploy in the post-merge sitting (S7).

0. For the rest of the session, never call `browser_network_requests`, `browser_network_request`, `browser_console_messages`, `browser_snapshot` or `browser_take_screenshot` on a Cloudflare token page.
1. `apps/keyward/bin/keyward-mint.js`, modeled on `p5-mint.js` (which cannot be reused: it requires zone groups, Read-only groups, a `cf_api_token_*` name and a 30-day expiry). Refusals before any POST: owner must be the account and the account id the committed constant; name must match `^keyward-(rehearsal|deploy|minter)-\d{8}$`, each name with its exact account permission-group set and no zone (`rehearsal`: Workers Scripts Read; `deploy`: Workers Scripts Edit, Account API Tokens Read, Account Settings Read; `minter`: Account API Tokens Edit); `expires_on` between now+1h and now+1d (CTO ruling D6 lowered the cap from 2 days; Step 2 mints with now+6h); permission groups resolved by name; a token with the same name already present refuses. Then a Node-side `page.request` POST with the dashboard atok, a policy read-back, the hand-off to the sink with `maxRedirects: 0`, and on every failure path a re-list, DELETE and re-list. It returns only `id8` and a status.
2. `apps/keyward/bin/keyward-revoke.js`, modeled on `p5-revoke.js`: delete by id8 plus exact name, then re-list and return the remaining `keyward-*` names and id prefixes; list-only mode with `account_id` alone; pinned legacy mode for the two main-account tokens (review addendum, CTO ruling D3).
3. `apps/keyward/bin/keyward-browser.sha256` pins both bodies; the sink is the archived `p5-sink.py`, run in place after `sha256sum` equals its pin `67d960eb4bbfe73165019f89fbdf0c4ca39b89dcca7333821954fa28d9cbe94a` (never copied).
4. `tests/scripts/test-keyward-mint-browser.sh`, modeled on `tests/scripts/test-cf-old-login-token-remint-browser.sh`: a stub page that refuses in-page writes; rows for each refusal in step 1, the cleanup path, the sink hand-off and the return shape; registered in `scripts/test-all.sh`.
5. Rehearsal (T2b): `claude mcp get playwright` shows the strict repo registration with no opt-out flag; `umask 077`; start the sink writing `~/.config/keyward/rehearsal-token` (0600); run `keyward-mint.js` for `keyward-rehearsal-<yyyymmdd>` (1 day) only through `mcp__playwright__browser_run_code_unsafe`; confirm the tool result holds only `id8` and a status; `tokens/verify` with the file in a header (curl `--disable` first, status only); the F3 read `GET /accounts/ef4cdddb9aae42cb52055c99a4e8b912/workers/subdomain`, printing only `{success, status}` (200 keeps the watcher's `account_subdomain` check, 403 drops it); `keyward-revoke.js` by the exact id; the re-list shows no `keyward-*` token; `shred -u` the file.
6. Roll on doubt: if any tool result holds anything token-shaped, or the body threw after the POST, the rehearsal token is revoked at once and the body is fixed before any further run.

## Files to Edit

- `apps/keyward/infra/variables.tf`
- `apps/keyward/infra/worker.tf`
- `apps/keyward/infra/tokens.tf`
- `apps/keyward/infra/main.tf` (comment only)
- `apps/keyward/infra/main.test.sh`
- `apps/keyward/bin/keyward-admin.ts`
- `apps/keyward/worker/src/config.js`
- `apps/keyward/worker/src/crypto.js` (`canonical()` only)
- `apps/keyward/worker/test/fixtures/canonical.json`
- `apps/keyward/worker/test/crypto.test.js`, `admin-cli.test.js`, `control-do.test.js`, `helpers.js`, `static.test.js`, and `label-do.test.js` only if its signed fixtures go through the new canonical
- `scripts/guard-vacuity-floor.test.sh` (comment quoting `EXPECTED_OK`)
- `scripts/test-all.sh` (register the mint browser suite)
- `apps/keyward/README.md`
- `apps/web-platform/server/inngest/functions/cron-keyward-deploy-watch.ts`
- `apps/web-platform/test/server/inngest/cron-keyward-deploy-watch.test.ts`
- `apps/web-platform/infra/uptime-alerts.tf`
- `.github/workflows/apply-web-platform-infra.yml`
- `scripts/encryption-posture-ledger.json`
- `knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`, `model.likec4.json`
- `knowledge-base/operations/expenses.md`
- `knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md`

## Files to Create

- `apps/web-platform/infra/keyward-account.tf`
- `apps/keyward/bin/keyward-mint.js`, `apps/keyward/bin/keyward-revoke.js`, `apps/keyward/bin/keyward-browser.sha256`
- `tests/scripts/test-keyward-mint-browser.sh`

Unchanged on purpose: `apps/keyward/worker/src/{control-do,label-do,policy}.js` and `ADMIN_KEYS` (CTO F1), `apps/keyward/bin/keyward-custody-audit.sh` (account-generic), `plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts` (T3), `apps/keyward/infra/main.tf` backend block, `scripts/check-cloudflare-token-drift.sh` (does not enumerate keyward tokens).

## Alternative Approaches Considered

| Alternative | Why not |
|---|---|
| A `SUITES` registry, per-role admin key lists and `host_suite` now | Cut at plan review (CTO F1): they cost the same in the ML-DSA PR and in slice B, and nothing is enrolled; only the suite name and `ORIGIN` go into the bytes now. |
| Hybrid Ed25519+ML-DSA-65 admin keys before the first deploy | Native ML-DSA in Workers is a flagged draft API with unverified spki import; Worker tests cannot exercise workerd; a failed verify would lock out admin control. Dated trigger in #13779 instead (T1). |
| `@noble/post-quantum` in the Worker | Not independently audited; the Worker has no dependencies by design. Native is preferred when the trigger fires. |
| Tokens in Doppler | Breaks ADR-341 D2; every Doppler reader becomes a KEK custodian (T2). |
| State in an R2 bucket on the keyward account | A third operator-held secret and R2 on the custody account, for state that holds no KEK (T3). |
| Keep the zone-route check, or replace it with a zero-zones read | No zone exists; a route can only match a zone the account owns. A zones read was planned and cut at review (CTO F2): it needed a new Zone Read grant, could not tell "no zones" from "no grant", and signatures bind `ORIGIN` anyway. |
| Dedicated domain with its zone in the new account, or a CNAME from soleur.ai | The operator named no domain; a zone adds DNS surface and cost. workers.dev is the brief's default. |
| Force PQ TLS on the CLI's admin calls | Admin traffic carries no long-lived secret; recorded as a residual (T6). |
| Mint a 90-day deploy token now, or the minter now | A 90-day Workers Scripts Edit token on disk is the largest standing credential for a service that deploys a few times a year; both tokens are minted per deploy with a 1-day expiry and revoked after the attempt (CTO S7). |
| Scrape the token from the dashboard panel with `browser_evaluate` + `filename`, or encrypt it in-page with RSA-OAEP | The repo proxy refuses `outputDir`, so `filename` lands in the server's default output directory; both render the value in the page. The reviewed #12931 Node-side POST + sink pattern keeps it out of the page entirely (CTO S1). |
| A dedicated Playwright profile for keyward minting | While one Cloudflare user belongs to both accounts, a second profile removes no session; it becomes mandatory only if the operator gives the keyward account its own user (CTO S2, U4). |

## Infrastructure (IaC)

<!-- iac-routing-ack: plan-phase-2-8-reviewed -->
<!-- lint-infra-ignore start: keyward custody design (ADR-341 D2): the attended deploy is operator-reserved by design and kept off CI on purpose; this paragraph records the exception, it prescribes no agent step -->
Phase 2.8 reviewed with `soleur:engineering:infra:terraform-architect`. The only non-Terraform acts are the ones ADR-341 D2 keeps off CI on purpose: the attended `keyward-admin deploy` (an operator-typed `terraform apply` of `apps/keyward/infra`) and the operator-minted deploy and minter tokens (the documented `hr-tf-variable-no-operator-mint-default` exception in `apps/keyward/infra/variables.tf`). The one new Doppler key is a `doppler_secret` resource.
<!-- lint-infra-ignore end -->

### Terraform changes

- `apps/keyward/infra` (existing root, cloudflare `~> 5.30`, doppler `~> 1.21`, unchanged pins): `variables.tf` (`local.cf_account_id` replaces both variables), `worker.tf` (workers.dev on, custom domain removed), `tokens.tf` (zone policy removed, no new grant; the zone and account-id Doppler secrets removed). Sensitive variables unchanged: `TF_VAR_keyward_cf_deploy_token` and `TF_VAR_keyward_cf_minter_token` from the operator's 0600 files (the documented `hr-tf-variable-no-operator-mint-default` exception, CTO D2), `TF_VAR_doppler_token_tf` from Doppler `soleur-infra-privileged/prd`.
- `apps/web-platform/infra` (existing root): new `doppler_secret.keyward_cf_account_id` in `keyward-account.tf`; `betteruptime_monitor.keyward_health` URL. Both applied by `apply-web-platform-infra.yml` on merge through its `-target` list.

### Apply path

- `apps/web-platform/infra`: CI apply on merge (existing workflow); no host is touched, no downtime. The monitor stays down (404 from workers.dev) until the first deploy, which is true.
- `apps/keyward/infra`: first apply only through `keyward-admin deploy`, attended, typed by the operator (ADR-341 D2, C6). Cloud-init and host replacement do not apply.

### Host fan-out

None: no `terraform_data` SSH provisioner and no host is touched.

### Distinctness / drift safeguards

- The account id is a `local` in the keyward root, a literal in `config.js`, a literal in the watcher and the Doppler value; parity tests and a census test tie them (Guard 1).
- The dedicated account differs from the main account by construction (different literal); `deploy()` refuses a Doppler value that differs from the constant.
- State: `soleur-terraform-state` on the legacy R2 endpoint, key `keyward/terraform.tfstate`; state will carry the watcher token value (sensitive) and no KEK (Guard 3 in `main.test.sh` is unchanged). No `lifecycle.ignore_changes` is added.

### Vendor-tier reality check

Durable Objects with SQLite need Workers Paid, which the dedicated account already has (founder, 2026-12-09); Phase 0.1 re-reads the plan on the account page. Better Stack's monitor already exists on the paid tier gate (`var.betterstack_paid_tier`), unchanged.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-341 (`## Amendment 2026-12-09: dedicated Cloudflare account, workers.dev, suite and origin in the signed bytes`), content listed in Phase 2.1. No new ADR: the decision extends ADR-341's custody design and reverses one row of its alternatives table, which is an amendment. ADR-343 (PQC triage) is cited for the signature class.

### C4 views

Read `model.c4`, `views.c4` and `spec.c4` in full at work time. Known impact (from the research read): the `cloudflare` external system's description ("TWO ACCOUNTS") becomes false and must name the third account; the `founder -> cloudflare` and `api -> cloudflare` edges describing keyward change (dedicated account, workers.dev, zero custom domains). External actors and systems checked: founder (operator, already modeled), Cloudflare (already modeled, one element for all accounts, kept that way), Better Stack (already modeled; its monitor target changes host but not the relationship), the git-data host (slice B edge, not added until slice B builds it). No new element; no `views.c4` include change. Run the C4 tests and `plugins/soleur/test/c4-count-parity.test.sh` after the edit.

### Sequencing

The amendment describes the target state after the operator's first deploy; it is written in this PR, not deferred.

## Observability

```yaml
liveness_signal:
  what: Better Stack keyword monitor betteruptime_monitor.keyward_health on https://keyward.<subdomain>.workers.dev/health requiring "status":"ok"; Sentry cron monitor cron-keyward-deploy-watch check-in each hour
  cadence: 180s (monitor); hourly at minute 23 (watcher)
  alert_target: operator email via Better Stack; Sentry alert keyward-refusal-or-watch (component=keyward)
  configured_in: apps/web-platform/infra/uptime-alerts.tf; apps/web-platform/infra/sentry/cron-monitors.tf; apps/web-platform/server/inngest/functions/cron-keyward-deploy-watch.ts
error_reporting:
  destination: Sentry project soleur-web-platform (watcher via reportSilentFallback and captured findings; the keyward DO sends its own envelopes to the DSN in apps/keyward/worker/src/config.js)
  fail_loud: watcher raises deploy_mismatch with cause workers_dev, domains or (if kept after Phase 3.5) account_subdomain, and watch_blind with cause config, the read catch-all or (if kept) cf_account_subdomain; keyward-admin deploy refuses before the apply when the CLI's fetch does not negotiate X25519MLKEM768 or the curl handshake fails, and reports "applied, smoke failed" when the post-apply check does not reach 200
failure_modes:
  - mode: workers.dev route disabled or previews enabled on the keyward script
    detection: watcher reads GET accounts/{id}/workers/scripts/keyward/subdomain hourly
    alert_route: Sentry deploy_mismatch cause=workers_dev -> keyward-refusal-or-watch email
  - mode: account workers.dev subdomain changed (the host's release URL moves); watcher arm only if kept after Phase 3.5
    detection: watcher compares GET accounts/{id}/workers/subdomain result.subdomain with the committed constant; Better Stack monitor goes down
    alert_route: Sentry deploy_mismatch cause=account_subdomain; Better Stack email
  - mode: watch token swapped for one scoped to another account, or the subdomain read refused
    detection: every read uses the committed account id, so a foreign token gets 403
    alert_route: Sentry watch_blind (read catch-all or cause=cf_account_subdomain)
  - mode: keyward hostname or the CLI runtime stops negotiating X25519MLKEM768
    detection: pqPreflight (CLI fetch of /cdn-cgi/trace, curl --curves handshake) before every apply; pqPostApply after it
    alert_route: deploy refuses on the operator's terminal
logs:
  where: Sentry issues tagged component=keyward; the keyward_watch_verdict line in Better Stack (scripts/betterstack-query.sh --grep keyward_watch_verdict; no SSH); Workers Logs on the dedicated account (invocation logs off)
  retention: Sentry plan retention (90 days); Inngest run history; Workers Logs default retention
discoverability_test:
  command: curl -sS --max-time 10 -o /dev/null -w '%{http_code}\n' --curves X25519MLKEM768 https://keyward.soleur-keyward.workers.dev/health
  expected_output: "404"
```

The probe proves the hostname negotiates the hybrid group (curl offers no other group) and that the edge answers. It needs a curl linked against OpenSSL 3.5 or newer (the 2026-12-09 measurement used OpenSSL 4.1.1); an older curl prints a handshake error instead, which says nothing about the hostname. Before the first deploy it prints `404` (Cloudflare error 1042, no Worker); after the deploy it prints `200`, and the ship-time expectation is updated in the post-deploy follow-through. Work Phase 1.1 replaces `soleur-keyward` in this command with the subdomain recorded in Phase 0.1 if they differ.

## Encryption Posture

```yaml
at_rest:
  - store: keyward.durable_objects (KeywardDO namespace, dedicated account ef4cdddb9aae42cb52055c99a4e8b912)
    mechanism: provider-managed:Cloudflare-Durable-Objects-LUKS-AES-256
    evidence: existing ledger store row keyward.durable_objects in scripts/encryption-posture-ledger.json (unchanged attestation; only the account changes)
    defends_against: a seized or decommissioned Cloudflare storage disk
    does_not_defend: anyone who can deploy code to the keyward script on the dedicated account (deploy custody is KEK custody); Cloudflare itself; the founder's user tokens with all-accounts reach and the Global API Key (residual, ADR-341 amendment 2026-12-09)
    disclosed_as: not-publicly-claimed
    live_verification: unavailable:Cloudflare does not expose Durable Object storage encryption state
in_transit:
  - connection: operator machine -> keyward.<subdomain>.workers.dev
    enforced_at: apps/keyward/bin/keyward-admin.ts assertHttps(), pqPreflight() and pqPostApply()
    tls: TLS 1.2+ at the Cloudflare edge (it answered a --tls-max 1.2 request); hybrid X25519MLKEM768 negotiated by default by the CLI's Bun 1.4.5 fetch and by curl/OpenSSL 4.1.1 (kex=X25519MLKEM768 from /cdn-cgi/trace, measured 2026-12-09); every deploy re-checks it before the apply; ordinary admin calls are not forced per call; ledger pqc_kex classical-exception (the F7 fallback: the lint requires min TLS 1.3 for hybrid-mlkem)
    cert_verification: on
    does_not_defend: a classical-only admin call recorded today and broken later (admin payloads carry no passphrase; R travels age-encrypted to a PQ recipient); Cloudflare's edge, which terminates TLS
    disclosed_as: not-publicly-claimed
  - connection: Inngest cron-keyward-deploy-watch -> api.cloudflare.com (dedicated account)
    enforced_at: apps/web-platform/server/inngest/functions/cron-keyward-deploy-watch.ts CF_API
    tls: TLS 1.2+ (Node fetch default)
    cert_verification: on
    does_not_defend: a leaked KEYWARD_WATCH_CF_TOKEN, which reads Workers scripts and Pages projects of the keyward account (no secret among them)
    disclosed_as: not-publicly-claimed
```

No exception block: no plaintext store and no verification-off connection.

## Guard Contract

### Guard 1 — one dedicated account id everywhere

**Property.** Every surface that names the Cloudflare account keyward deploys to, is audited on, or is watched on names the same dedicated account id, and none names the main account.

**Assembly.** The literal in `apps/keyward/worker/src/config.js` (`CF_ACCOUNT_ID`) is the chokepoint. Members that must match it: `local.cf_account_id` in `apps/keyward/infra/variables.tf`; `deploy()`'s Doppler tripwire (`resolveDeployAccount`, `KEYWARD_CF_ACCOUNT_ID`); `apps/web-platform/infra/keyward-account.tf` value; `KEYWARD_EXPECTED.account` in the watcher, which every watcher read uses. Two chokepoints exist (repo literals, checked by parity and census tests; the runtime Doppler value, checked by `deploy()`), and the guard covers both.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | change `local.cf_account_id` in `variables.tf` to another 32-hex id | parity test RED |
| 2 | change `KEYWARD_EXPECTED.account` only | watcher parity test RED |
| 3 | change `keyward-account.tf`'s value only | parity test RED |
| 4 | `resolveDeployAccount` stops comparing the Doppler value (comparison removed) | admin-cli test with a mismatching stubbed `get` RED |
| 5 | the watcher builds its URLs from an env account id instead of `KEYWARD_EXPECTED.account` | watcher test with `KEYWARD_WATCH_CF_ACCOUNT_ID` set to another id RED: it asserts every fetched URL carries the constant |
| 6 | parity test reads a file that no longer contains the pattern (regex returns undefined) | RED: the test asserts the extracted value is defined before comparing |
| 7 | add `dopplerGet("soleur", "prd_terraform", "CF_ACCOUNT_ID")` (or any other 32-hex id literal) to `keyward-admin.ts` | census test RED: it scans `apps/keyward/bin`, `apps/keyward/worker/src`, `apps/keyward/infra/*.tf` and the watcher for `[0-9a-f]{32}` literals and `CF_ACCOUNT_ID` reads, and requires the hits to equal a reviewed allowlist (the dedicated id at each pinned site, the legacy state endpoint's `4d5ba6f…` in `main.tf`/`keyward-admin.ts`) |

Harness rows: (H1, must-PASS) `variables.tf` with the pinned local on a re-indented line and a trailing comment still passes, so the extractor is not keyed on one exact spelling; (H2, must-RED) replacing the parity helper's extractor with one that returns the expected constant unconditionally makes mutation 1 pass, so the suite carries one row that feeds the extractor a fixture string holding a different id and asserts it returns that id.

### Guard 2 — ORIGIN reaches keyward: workers.dev on, previews off, no custom domain

**Property.** `ORIGIN` reaches the keyward script: its workers.dev route is on, previews are off, and it has zero custom domains.

**Assembly.** Declared in `apps/keyward/infra/worker.tf` (subdomain resource, absence of a custom-domain resource) and Guard 3's `RESOURCE_TYPES` closed set in `main.test.sh`; observed live by the watcher's reads (script subdomain, domains, and the account subdomain if Phase 3.5 keeps it); `ORIGIN` consumed by `keyward-admin.ts`, `uptime-alerts.tf` and the watcher's `KEYWARD_EXPECTED.hostname`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | world fixture: `subdomain.enabled = false` | watcher test RED unless `deploy_mismatch cause=workers_dev` |
| 2 | world fixture: `previews_enabled = true` | RED unless `cause=workers_dev` |
| 3 | world fixture: one custom domain, then a second after it | RED unless `cause=domains` for both |
| 4 | world fixture: account subdomain differs (if the read is kept) | RED unless `cause=account_subdomain` |
| 5 | add `resource "cloudflare_workers_custom_domain"` back to `worker.tf` | `main.test.sh` RED (type not in closed set) and parity test RED |
| 6 | `uptime-alerts.tf` URL keeps the old host | parity test RED |
| 7 | world fixture: subdomain response omits `enabled` | RED unless `cause=workers_dev` (`enabled === true` is required, not `!== false`) |

Harness rows: (H1, must-PASS) the green world with Cloudflare echoing extra unknown fields on the subdomain and domains responses still returns `ok: true`; (H2, must-RED) a world builder that silently drops the domains override (fixture never wired) is caught by row 3's assertion that the domains URL was fetched.

### Guard 3 — every signature covers the suite name and the committed ORIGIN

**Property.** An admin or host signature verifies only over bytes that carry `keyward/v2`, the committed `ORIGIN` and the suite `ed25519`; a signature over any other origin, suite or prefix fails, and the Worker never takes the origin from the request.

**Assembly.** `crypto.js` `canonical()` (the one chokepoint: `control-do.js` `authorizeAdmin`, `label-do.js` enroll and release, and the CLI signer `keyward-admin.ts` `adminRequest` all build bytes through it); `ORIGIN` in `config.js`; the canonical fixture that slice B mirrors.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `canonical()` drops the suite field | fixture test RED (bytes differ from the externally computed values) |
| 2 | `canonical()` drops `ORIGIN` | fixture test RED, and the control-do test of a signature over another origin RED (it must be refused) |
| 3 | `canonical()` takes the origin from `request.url` instead of `config.js` | control-do test RED: a request addressed to another host, signed over `ORIGIN`, must verify |
| 4 | signing prefix left at `keyward/v1` | fixture test RED |
| 5 | passphrase domain moved to `keyward/v2/passphrase` | passphrase fixture cases RED |

Harness rows: (H1, must-PASS) a valid Ed25519 admin envelope signed by `keyward-admin.ts` `adminRequest` verifies in `authorizeAdmin` end to end (CLI and DO share `canonical()`); (H2, must-RED) the fixture test computes expected bytes from the fixture file, not from `crypto.js`, so swapping the fixture's expected strings for `canonical()` output is caught by a test asserting each expected value's SHA-256 equals the value recorded from `sha256sum`.

### Guard 4 — the deploy applies only after the PQ key exchange is measured

**Property.** `keyward-admin deploy` reaches `terraform init` only after the CLI's own `fetch` of `${ORIGIN}/cdn-cgi/trace` shows `kex=X25519MLKEM768` and a curl handshake offering only that group completes; it reports success only after a post-apply curl offering only that group gets 200; `deploy` and `smoke` refuse a `KEYWARD_URL` that differs from `ORIGIN`.

**Assembly.** `pqPreflight` and `pqPostApply` in `keyward-admin.ts` (exported, with injected `fetch`/`run`/`sleep`); `deploy()` and `smoke()` call them; `baseUrl()`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | remove `--curves X25519MLKEM768` from the curl argv | admin-cli test asserting the exact argv RED |
| 2 | treat a curl exit 35 (handshake failure) as a pass | test with a stubbed `run` exiting 35 RED |
| 3 | trace body says `kex=X25519` | RED unless `pqPreflight` throws before any `terraform` call is recorded |
| 4 | `deploy()` calls `pqPreflight` after `terraform apply` | RED: the recorded call order has the probe before `terraform init` |
| 5 | `KEYWARD_URL` set to another host | RED unless `deploy` and `smoke` refuse |
| 6 | `pqPostApply` accepts a 404 | RED unless it retries and then throws "applied, smoke failed" |

Harness rows: (H1, must-PASS) a trace body with extra lines around `kex=X25519MLKEM768` passes, so the check reads a line and not the whole body; (H2, must-RED) a stub that exits 0 without recording its argv would let row 1 pass, so every probe test asserts the stub saw exactly one handshake invocation per attempt.

### Guard 5 — the mint body creates only the three keyward token shapes on the dedicated account

**Property.** `keyward-mint.js` POSTs only an account-owned token on `ef4cdddb9aae42cb52055c99a4e8b912` whose name, permission-group set and expiry match one of the three declared shapes; the value reaches only the sink; on any failure after the POST the token is deleted.

**Assembly.** One argument-validation function in `keyward-mint.js` that every POST goes through, holding the shape table (name pattern → exact group set); the Node-side `page.request` POST; the sink hand-off; the cleanup path; the sha pin in `keyward-browser.sha256`; the stub-page suite `tests/scripts/test-keyward-mint-browser.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | account id taken from an argument instead of the constant | suite row with another account id RED (must refuse before any POST) |
| 2 | `deploy` shape gains a zone resource or an extra group | suite row RED (exact set required) |
| 3 | expiry bound widened to 30 days | suite row with `expires_on` now+3d RED |
| 4 | the POST moved into the page (`page.evaluate(fetch…)`) | suite RED: the stub page refuses in-page writes |
| 5 | cleanup skipped when the sink hand-off fails | suite row RED: the stub re-list still shows the token |
| 6 | the body edited without updating `keyward-browser.sha256` | pin check RED |

Harness rows: (H1, must-PASS) a valid `keyward-rehearsal-<date>` request against the stub returns only `id8` and a status; (H2, must-RED) a stub that accepts in-page writes would let row 4 pass, so the suite first asserts the stub refuses an in-page write.

### Guard 6 — deploy refuses state it did not write

**Property.** `keyward-admin deploy` reaches `terraform init` only when the keyward state is absent (first deploy, no pin) or its live ETag equals the pin `deploy()` wrote after its last apply.

**Assembly.** `stateGuard` in `keyward-admin.ts` (exported, injected `run`/`readPin`), called by `deploy()` before `terraform init`; the re-pin after every apply; the `--accept-state-etag` override.

**Review amendment (CTO rulings D1, D2, 2026-12-09).** `applyWithRepin` takes the pin `stateGuard` re-reads right before the apply and refuses if the live ETag moved after the typed confirm. After a failed apply it keeps the pin when the live ETag still equals it; otherwise it writes `state.etag.pending` (0600), keeps the old pin and refuses; when terraform never started it writes neither. `--accept-state-etag E` with a pin present is accepted only if E equals the pending file and the live ETag. The ETag (with the S3 `lastModified` when Bun returns it) is printed at every re-pin and in every refusal, and the agent records it in the follow-through issue (Operator Holds Step 3), so the override is checked against a record kept off the machine. A signal during `applyWithRepin` is deferred until the re-pin is written.

**Fix-round amendment (CTO rulings E1, E2, 2026-12-09).** After a successful apply the live ETag is re-read up to 3 times with backoff and printed before the pin is written; every post-apply message starts with "applied, ". The one recovery path: compare the live ETag with the off-machine record, `rm ~/.config/keyward/state.etag`, then `--accept-state-etag E`; a failed apply that leaves `infra/errored.tfstate` is recovered by pushing it, deleting it, then accepting. `preflight` always runs the read-only state step (unless the env check refuses) and deletes nothing; it reads the write-capable state-backend R2 credentials from Doppler `soleur-infra-privileged/prd` with the caller's identity, a residual tracked in #13822.

**Fix-round-3 note (2026-12-09).** The recovery command above is now `rm -f "$KEYWARD_HOME/state.etag" "$KEYWARD_HOME/state.etag.pending"` then `--accept-state-etag E`, and the off-machine record is only the ETag printed at the last re-pin ("== applied; the state is now …") or a `preflight` line with `state.status` `pass` and `state.pinned` true taken before the change.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | no pin and one object under `keyward/` | RED unless refused |
| 2 | no pin and one object under `env:/` | RED unless refused |
| 3 | pin present and live ETag differs | RED unless refused |
| 4 | the list command exits non-zero | RED unless refused (never read as absent) |
| 5 | `deploy()` skips the re-pin after a failed apply | RED: the next run must see the pin match |

Harness rows: (H1, must-PASS) pin equal to the live ETag passes; (H2, must-RED) a stubbed `run` that ignores its argv would let rows 1-2 pass, so each row asserts the prefix the stub was called with.

## Open Code-Review Overlap

2 open code-review issues name a planned file (`.github/workflows/apply-web-platform-infra.yml`): #13737 (coherence-gate gaps from #13708) and #7098 (`set` without `-e` in `run:` bodies). **Acknowledge** both: this plan adds one `-target` line and touches neither concern. No open code-review issue names any other planned path.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing today (keyward serves no host yet). After slice B: every customer loses access to their git repositories when the host's release call is refused at boot (a canonical whose suite or `ORIGIN` differs between the Worker and the host client, for example after a subdomain rename released to only one side, or admin control locked out by a verify failure) until the founder uses break-glass. The same outage follows if the dedicated account lapses or locks: Workers Paid unpaid, the account suspended, or the sole login's 2FA lost (the final `window` hold requires billing contact, renewal alert owner and 2FA recovery recorded). Every redeploy, including a hotfix during such an outage, needs a Playwright mint sitting for the per-deploy tokens (S7); the rehearsed `keyward-mint.js` keeps that to one call per token. A broken watcher pages every hour and trains the founder to ignore keyward pages.
- **If this leaks, the user's data is exposed via:** the git-data volume holds every customer's repositories and one passphrase opens all of it, so one breach exposes every customer, not one. Paths: a deploy credential for the dedicated account (it can read every KEK once hosts enroll; a KEK plus a copy of the LUKS header opens the volume); after the move the holders able to deploy are the founder, the per-deploy 1-day deploy token and minter (revoked after every attempt), the slot-0 Playwright profile's Cloudflare dashboard session (S2 residual), the founder's user tokens with all-accounts reach plus the Global API Key (Phase 0.3 lists them), and the old local deploy token if Phase 0.2 finds it is a user token (revoked in Step 0.5, before any mint); a token value reaching the agent transcript (closed by the Node-side POST into the sink, S1; AC11, AC12); anyone holding `TF_STATE_AWS_*` or write access to the legacy R2 bucket, who can tamper with the state an attended apply reads (T3 residual); a watcher that is blind (a foreign or expired watch token), which hides a malicious deploy until the `watch_blind` page is acted on.
- **Subdomain takeover:** if the `soleur-keyward` subdomain were ever released and re-registered by someone else, Better Stack would see their `/health` as green. The watcher's `account_subdomain` check covers it only if Phase 3.5 gets 200; on 403 the plan accepts the gap because a re-registration requires the dedicated account to give up the name first (an account-write act the custody audit lists), and the host client refuses a release signed for no enrolled key, so an impostor can deny service but cannot obtain a KEK.
- **Minter residual (review, 2026-12-09):** a minter read from tmpfs between its mint (Step 2) and its revoke (Step 4) can mint long-lived tokens on the keyward account, and nothing watches that account's token list between deploys. Bounded by the minter's 1-day expiry cap (Step 2 mints for 6 hours), `deploy()` deleting both files once it has read them, Step 4's revoke of both ids after every attempt (when `deploy` refuses before reading the tokens, for example because main moved, the files stay on tmpfs until the operator re-runs Step 3 or Step 4 removes them unread), and the S2 session residual: a same-user compromise of the operator machine already reaches the dashboard.
- **Exposure today:** none. Nothing is deployed and no KEK exists; exposure starts at the first host enrollment (slice B).
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** one leaked or misused deploy credential exposes every customer's git data on the host, which is the single-user-incident class ADR-341 was written for; `aggregate pattern` would understate it.

Conditions carried from the CPO sign-off (each recorded where it binds):

- The Better Stack incident #13712 stays open until the first deploy; the PR body says so, so the red monitor is expected rather than ignored.
- No git-data host enrolls (no `window` on `prd`) until the deploy, `smoke` and a green watcher run have all passed (Operator Holds).
- Narrowing the founder's all-accounts user tokens (T7b) is a blocking condition on the first enrollment, not a roadmap item: the narrowing issue Phase 2.6 files is linked as a blocker of #13762's first enrollment, the `window --label prd` hold names it, and the ADR amendment states it.
- Renaming the account subdomain or adding a custom domain later needs the Worker and the host client released together, because `ORIGIN` is in the signed bytes (ADR amendment).
- No public copy claims end-to-end post-quantum protection for keyward: admin calls are not forced onto PQ TLS (T6), and the go-live privacy wording must not say Cloudflare cannot reach the data.

`soleur:engineering:review:user-impact-reviewer` runs at review time. CPO plan-time sign-off is recorded in the Domain Review.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "move keyward to the dedicated Cloudflare account ef4cdddb9aae42cb52055c99a4e8b912 ... before its first deploy" [brief] | Phase 1.1, 1.2, 1.3; Guard 1 | mapped |
| 2 | "Hostname: the new account's workers.dev hostname, unless the operator names a domain." [brief] | Phase 0.1, 1.1, 1.2 (`worker.tf`), 1.7; Guard 2 | mapped |
| 3 | "keyward-specific Doppler keys instead of prd_terraform's CF_ACCOUNT_ID and CF_ZONE_ID." [brief] | Phase 1.3 (`resolveDeployAccount`), 1.7 (`keyward-account.tf`), T4 | mapped |
| 4 | "Update: apps/keyward/infra (worker.tf, tokens.tf), keyward-admin.ts deploy, the custody audit target, the uptime-alerts.tf monitor URL, the host release URL. Amend ADR-341." [brief] | Phase 1.2, 1.3, 1.7, 1.1 (`ORIGIN`), 2.1 | mapped |
| 5 | "Decide on PQ signatures now (hybrid Ed25519+ML-DSA for the admin and host keys; check native Workers support first)" [brief] | T1, T1b; Phase 1.4; Guard 3; Phase 2.6 (#13779 trigger) | mapped |
| 6 | "fold in #13762's PQ-TLS fail-closed client requirement. Epic #13780." [brief] | T6; Phase 1.3 (`pqPreflight`, `pqPostApply`), 2.1, 2.4; Guard 4 | mapped |
| 7 | "New deploy and minter tokens must be minted on the new account ... via Playwright, with values never entering the transcript." [brief] | Phase 3 (mint body, rehearsal), Operator Holds Step 2 (deploy token and minter per deploy), T2/T2a, S1, S7 | mapped |
| 8 | "#13670 and #13712 are context only. #13620 gets Ref only." [brief] | AC13 (PR body refs) | mapped |
| 9 | "Never read admin-full.key, admin-lock.key or age-identity.txt." [brief] | Sharp Edges; NFR; no step reads them | mapped |
| 10 | "No secrets via ! or chat." [brief] | Phase 3 (Node-side POST into the sink; only id8 and status in tool results) | mapped |
| 11 | "deploy, window, arm and ack-recovery are typed by the operator." [brief] | Operator Holds | mapped |
| 12 | "After it ships: the operator runs keyward-admin deploy, then 6.4–6.5 from the act-1 tasks.md." [brief] | Operator Holds | mapped |
| 13 | "Check the collision with #13199 that the plan names." [issue #13799] | T3; Research Insights | mapped |
| 14 | "The Better Stack monitor URL in apps/web-platform/infra/uptime-alerts.tf." [issue #13799] | Phase 1.7 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `apps/keyward/infra/{variables,worker,tokens}.tf`, `main.test.sh` | asks 1-4 | asked |
| `apps/keyward/bin/keyward-admin.ts` (deploy, baseUrl, smoke) | asks 3, 4, 6 | asked |
| `apps/keyward/worker/src/config.js` (`CF_ACCOUNT_ID`, `ORIGIN`) | asks 1, 4 ("the host release URL") | asked |
| `crypto.js` `canonical()` suite field, `canonical.json` | ask 5 | asked |
| `ORIGIN` inside the signed bytes | — | inferred — justification: CTO F1, a captured admin request must not replay against a later deployment whose Durable Object counters restarted; free only before the first deploy |
| `cron-keyward-deploy-watch.ts` and its test | — | inferred — justification: the watcher hard-codes the custom domain and a zone id; without the change every hourly run pages (P4) and Guard 2 has no live arm |
| `apps/web-platform/infra/uptime-alerts.tf` | ask 14 | asked |
| `apps/web-platform/infra/keyward-account.tf`, `apply-web-platform-infra.yml` target | ask 3 | asked (the Doppler key is written through Terraform per `hr-all-infrastructure-provisioning-servers`) |
| `ADR-341` amendment | ask 4 ("Amend ADR-341") | asked |
| `model.c4`, `model.likec4.json` | — | inferred — justification: plan Phase 2.10 makes the C4 update a deliverable of an architecture change; "TWO ACCOUNTS" becomes false |
| `scripts/encryption-posture-ledger.json` | — | inferred — justification: the ledger names the old hostname; `lint-encryption-posture.py` and ADR-140 require the posture to match the code |
| `apps/keyward/README.md` | — | inferred — justification: the operating manual prescribes the token permissions and the zone grant this PR removes |
| `knowledge-base/operations/expenses.md`, `cloudflare-account-migration.md` runbook | — | inferred — justification: COO assessment; the keyward expense row says the Soleur account and $0 |
| Phase 0.1, 0.2, 0.2b measurements (subdomain, members, billing, main-account tokens, state absent) | ask 7 ("the current ones belong to the main account"), ask 13 | asked |
| Phase 0.3 founder user tokens | — | inferred — justification: P1 is only honest if the founder's all-accounts user tokens are listed; the CPO made narrowing them a blocking condition |
| `custodians` file line | — | inferred — justification: the custody audit flags the sole member of the new account unless listed; without it the first deploy stops at exit 1 |

### Split Assessment

- Subsystems touched: 5 — `apps/keyward`, `apps/web-platform`, `.github`, `scripts`, `knowledge-base`
- Planned files: 25 | Estimated changed lines: ~650 (tests dominate; down from ~900 after the plan-review cuts)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — justification: the thresholds trip, but the seams are not independently shippable. The watcher change without the Terraform change pages every hour (and the reverse); the signed-bytes change must land before the first deploy, which is the whole reason to make it now (a separate PR for it is recorded as a User-Challenge in `decision-challenges.md`, default: one PR); and all of it must land before one attended first deploy, which the brief sequences after "it ships". A split would put a half-moved keyward on `main` between merges. `.github` and `scripts` are one line each; `knowledge-base` is records.

## Acceptance Criteria

### Functional Requirements

- [ ] AC1 At the PR head, `git grep -n 'keyward\.soleur\.ai' -- apps scripts .github ':!*.test.*' ':!**/test/**' ':!apps/keyward/infra/main.test.sh'` prints nothing (plans, specs and archived docs are outside those paths; test fixtures that assert the old host is refused are excluded on purpose).
- [ ] AC2 At the PR head, `git grep -nE 'CF_ZONE_ID|cf_zone_id|KEYWARD_WATCH_CF_ZONE_ID' -- apps/keyward/bin apps/keyward/worker/src 'apps/keyward/infra/*.tf' apps/web-platform/server/inngest/functions/cron-keyward-deploy-watch.ts` prints nothing (the `main.test.sh` mutation row that re-adds `cf_zone_id` is test text and is out of scope).
- [ ] AC3 `resolveDeployAccount` reads `KEYWARD_CF_ACCOUNT_ID` and refuses a value different from `config.js` `CF_ACCOUNT_ID` (admin-cli test with a stubbed `get`, both arms); `deploy()` passes no `TF_VAR_cf_account_id` or `TF_VAR_cf_zone_id`.
- [ ] AC4 `terraform -chdir=apps/keyward/infra init -backend=false && terraform -chdir=apps/keyward/infra validate` passes; `bash apps/keyward/infra/main.test.sh` passes with the new `EXPECTED_OK`. No plan is run (no credential in CI by design).
- [ ] AC5 Watcher tests: green world (workers.dev on, previews off, zero domains, matching account subdomain if kept) returns `ok: true` with no finding; each Guard 2 row raises its cause; no code path reads `/zones/` and every fetched URL carries `KEYWARD_EXPECTED.account`.
- [ ] AC6 Parity: `config.js` `CF_ACCOUNT_ID` == `local.cf_account_id` == `keyward-account.tf` value == `KEYWARD_EXPECTED.account`, and the Guard 1 census allowlist holds; `ORIGIN` == the CLI default == `uptime-alerts.tf` URL minus `/health` == `https://` + `KEYWARD_EXPECTED.hostname`.
- [ ] AC7 Signed bytes: Guard 3 rows pass; `canonical.json` cases carry `keyward/v2`, `ORIGIN` (from the Phase 0.1 subdomain) and `ed25519`, with expected values produced by `sha256sum`/`openssl` (commands recorded in the PR body); `control-do.js`, `label-do.js`, `policy.js` and `ADMIN_KEYS` are unchanged.
- [ ] AC8 PQ gates: Guard 4 rows pass. The live probes are not part of CI; they run inside the operator's first deploy and the pre-mint gate.
- [ ] AC9 `cd apps/keyward/worker && bun test`, `cd apps/web-platform && ./node_modules/.bin/vitest run test/server/inngest/cron-keyward-deploy-watch.test.ts`, and `bash scripts/test-all.sh --affected` against the merge base recorded in the PR body all pass.
- [ ] AC10 ADR-341 carries `## Amendment 2026-12-09` covering T1-T7, T1b and the residuals; the ledger's operator-machine row reads `pqc_kex: "hybrid-mlkem"` (or `classical-exception` with a `pqc_exception` if the lint refuses it; the lint refused it, so it reads `classical-exception`); the C4 tests and `plugins/soleur/test/c4-count-parity.test.sh` pass; `python3 scripts/lint-encryption-posture.py --repo-sweep` passes (the CI form).
- [ ] AC11 Mint body: `tests/scripts/test-keyward-mint-browser.sh` passes (every Guard 5 row); `keyward-browser.sha256` matches both bodies; `p5-sink.py` matches its pin.
- [ ] AC12 Rehearsal post-condition (Phase 3.5): the `keyward-revoke.js` re-list shows no `keyward-*` token on the dedicated account; `~/.config/keyward/rehearsal-token` does not exist; every mint tool result recorded in the session holds only an id prefix and a status; the F3 answer (200 or 403) is recorded in the PR body and Phase 1.5 matches it.
- [ ] AC13 PR body: first line "Merging this changes production: it writes Doppler `prd_terraform` `KEYWARD_CF_ACCOUNT_ID`, repoints `betteruptime_monitor.keyward_health` at the new hostname (it answers 404 until the first deploy), and `web-platform-release.yml` redeploys the watcher, which reports `watch_blind cause=config` hourly until the first deploy writes the watch token"; `Closes #13799`; `Ref #13762`, `Ref #13780`, `Ref #13779`, `Ref #13620`; context links #13670, #13712 (stays open; a 404 incident on the new URL is expected until the first deploy), #13199; the Operator Holds below.
- [ ] AC14 Issues filed or commented per Phase 2.6: #13779 and #13762 comments, the watch-token expiry reminder, the founder-token narrowing issue linked as a blocker of #13762 (if Phase 0.3 found any). The post-merge follow-through issue is filed at ship time.

### Non-Functional Requirements

- [ ] The Worker keeps zero dependencies (`apps/keyward/worker/package.json` unchanged).
- [ ] The agent opens no file under `$KEYWARD_HOME` other than `deploy-token` (Phase 0.2 verify only), `custodians` and the transient `rehearsal-token` (Phase 3.5, as a header source, never printed); `admin-full.key`, `admin-lock.key` and `age-identity.txt` are never read.
- [ ] NFR register assessment: `soleur:architecture assess` against `knowledge-base/engineering/architecture/nfr-register.md`, findings recorded in the PR.

### Quality Gates

- [ ] Review panel at the single-user-incident tier, including `soleur:engineering:review:user-impact-reviewer` and `soleur:engineering:review:security-sentinel`.
- [ ] `python3 scripts/lint-guard-contract.py <this plan>` passes.

## Domain Review

**Domains relevant:** Engineering, Operations, Legal, Product

### Engineering

**Status:** reviewed
**Assessment:** Seven technical rulings by the CTO (T1-T7 in `decision-challenges.md`), amended at plan review by a second batch (F1-F11, T1b, T2b; T5a withdrawn): Ed25519 at first deploy with the suite name and `ORIGIN` bound into the signed bytes and a dated ML-DSA trigger; tokens in local 0600 files; state stays on the legacy R2 bucket with #13199; account id pinned as a Terraform local and in code, with a Doppler tripwire in `deploy()`; zone-less watcher on the committed account id with no zones read; PQ key exchange measured from the CLI's own runtime before every apply and checked again after it; read-only measurement of main-account and user tokens with operator-authorized revokes; one ordered post-merge sequence. A third batch at deepen-plan (S1, S2, S4, S6, S7) moved the mint to the #12931 sink pattern, made the deploy token per-deploy, and added the state ETag pin. Phase 2.8 IaC review by `soleur:engineering:infra:terraform-architect`.

### Operations

**Status:** reviewed
**Assessment:** Rewrite the existing keyward expense row (it says Soleur account, $0, approved-not-billing) as Workers Paid on the keyward account, $5/month, active, renewal read from that account's billing page; add the third account to the Cloudflare account-migration runbook's table; the deploy token is minted per deploy with a 1-day expiry (CTO S7), so no expiry tracking is needed for it; the watch token's expiry gets a reminder issue; point the new account's billing at the ops address and record which login owns the account and its 2FA recovery. The cost-model line for keyward is the CFO's follow-up.

### Legal

**Status:** reviewed
**Assessment:** CLO: no record change in this PR (same processor, terms, DPA, transfer mechanism and locations; nothing deployed); gdpr-gate not triggered. The change that first stores KEKs adds this dated note to the Cloudflare rows of `compliance-posture.md` and the Art. 30 register, and amends the Privacy Policy passphrase sentence: "[Added <date> (#<go-live PR>, ADR-341), effective on the merge of PR #<N>: a further role, custody of the key-encryption keys from which the git-data host's LUKS passphrase is derived, held in a Durable Object with EU jurisdiction on a dedicated Cloudflare account ("Soleur Keyward", Jikigai, sole member the founder, #13799). The Worker receives no customer content. Same processor, same Self-Serve terms, DPA and transfer mechanism: no new recipient, sub-processor, location or transfer.]"

### Product/UX Gate

**Tier:** none (no user-facing surface; no UI file in the file lists)
**Decision:** reviewed. CPO plan-time sign-off for the single-user-incident threshold: approved on re-review, 2026-12-09, after its first read found the sections still being written; its conditions are in `## User-Brand Impact` and `## Operator Holds`. Plan-review named panel (2026-12-09): approve with conditions; its condition on the zero-zones check is moot after F2, its token-narrowing condition is applied (blocker of #13762), and its remaining findings are Taste rows in `decision-challenges.md`.
**Agents invoked:** soleur:product:cpo
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface)

## Test Scenarios

1. Watcher green world (dedicated account shape) → `{ok: true}`, no Sentry event, cron check-in ok.
2. Each Guard 2 mutation → exactly one finding with the named cause.
3. Watcher with `KEYWARD_WATCH_CF_ACCOUNT_ID` set to the main account id → every fetched URL still carries the committed account; `KEYWARD_WATCH_CF_TOKEN` unset → `watch_blind cause=config`; a read answering 403 → `watch_blind`.
4. `resolveDeployAccount` with `KEYWARD_CF_ACCOUNT_ID` = the main account id → refuses before any token verify or audit.
5. Admin envelope signed by the CLI verifies in the DO; the same signature over bytes with another origin or suite fails; a request addressed to another host but signed over `ORIGIN` verifies.
6. `pqPreflight`: trace with `kex=X25519MLKEM768` and curl exit 0 (HTTP 404) → pass; trace with `kex=X25519` → refuse before `terraform init`; curl exit 35 → refuse.
7. `pqPostApply`: 404 then 200 within 12 tries → pass; 404 twelve times → "applied, smoke failed" (6 tries before review).
8. `deploy`/`smoke` with `KEYWARD_URL` set to another host → refuse.
9. `main.test.sh`: re-adding `cloudflare_workers_custom_domain` → RED; re-adding `cf_zone_id` → RED.
10. Parity and census tests (Guard 1, AC6) on the committed tree → green; each single-file id change → RED.

## Operator Holds

One ordered sequence (CTO F9), carried by ONE post-merge follow-through issue filed at ship time under the `soleur:operator-bootstrap` stage protocol. A step starts only when the one before it is done.

- Hold: Step 0. After merge, `apply-web-platform-infra.yml` applies `doppler_secret.keyward_cf_account_id` and the monitor URL (CI, no operator act). The sequence continues only when that run is green on the merge commit, not on the merge alone.
  Gate: pr-merged 13809
- Hold: Step 0.5. Operator-authorizes, with its own typed go naming `0fe6ae8e` (`keyward-deploy`) and `bfc6ab6d` (`keyward-minter`) on the main account `66d4f93f7397f196544e9fe84c3557c2` (T7a, moved here by CTO ruling D3): the agent revokes both with `keyward-revoke.js` in its pinned legacy mode, which accepts the main account only with exactly those two id8/name pairs and lists, matches one, checks the name, deletes and re-lists. An id already absent from the re-list counts as revoked, and so does a legacy-mode result of `{matches:0}` (legacy mode has no list-only re-list; the minter expires 2026-12-09T20:30Z). Then the agent deletes `~/.config/keyward/deploy-token` with `shred -u`, never reading it. No step after this one waits on a main-account token.
- Hold: Step 1. Pre-mint gate the agent runs, read-only: from a clean checkout at `origin/main`, never its own feature worktree (for example `git fetch origin main && git worktree add --detach "$T" origin/main`, then `cd "$T"` and run from its root, then `git worktree remove "$T"`), the agent runs `bun --no-env-file apps/keyward/bin/keyward-admin.ts preflight` (no terminal, key or token file). It runs the checks `deploy` runs before any apply (D8's cwd-is-repo-root and no-`.env*` check, tfvars check, `gitPreflight`, `resolveDeployAccount`, `pqPreflight`, read-only `stateGuard`) and deletes nothing. The state step always runs unless the env check refuses (CTO ruling E2). It prints one JSON line `{preflight,env,git,account,pq,state}`, where `preflight` is the overall verdict and `state` is `{status,pinned,etag,lastModified,reason?}` (when the state step refuses, the live ETag is reported as `liveEtag`, not `etag`); exit 0 pass, 1 refused, 2 could not measure, worst wins. It reads the state-backend R2 credentials (write-capable) from Doppler `soleur-infra-privileged/prd` with the caller's own Doppler identity (residual; read-only token #13822). Any non-zero exit stops before a minter exists, and the JSON line goes into the follow-through issue as is (it carries no secret). The git verdict is about the checkout it ran in; Step 3's `deploy` checks the operator's checkout again.
- Hold: Step 2. Operator-authorizes, with ONE typed go naming all six acts (CTO ruling D5): (1) mint `keyward-deploy-<date>` and (2) mint `keyward-minter-<date>`, each with `expires_on` now+6h (the mint body refuses more than one day), with `keyward-mint.js` into the pinned sink, which writes `$XDG_RUNTIME_DIR/keyward/deploy-token` and `$XDG_RUNTIME_DIR/keyward/minter-token` (tmpfs, 0600; never `~/.config/keyward`, which sits in a git work tree, phase0 3.5); (3) revoke the deploy token and (4) revoke the minter by id8 at the end of the attempt (Step 4); (5) `gh workflow run web-platform-release.yml -f bump_type=patch`, with a watch on that run; (6) fire `cron-keyward-deploy-watch` with `soleur:trigger-cron`. A go that does not name all six authorizes none of them. The custody audit and `stateGuard` run inside `deploy()`.
- Hold: Step 3. Operator-reserved: type `KEYWARD_DEPLOY_TOKEN_FILE="$XDG_RUNTIME_DIR/keyward/deploy-token" bun --no-env-file apps/keyward/bin/keyward-admin.ts deploy --minter-token-file "$XDG_RUNTIME_DIR/keyward/minter-token"` and confirm with `deploy keyward` (act-1 task 6.3; never run by an agent). `KEYWARD_DEPLOY_TOKEN_FILE` is required (no `$KEYWARD_HOME` fallback), and the token files must be exactly `$XDG_RUNTIME_DIR/keyward/deploy-token` and `$XDG_RUNTIME_DIR/keyward/minter-token`: any other path is refused before it is read. `deploy` deletes a token file only once it has read it. If `deploy` refuses before reading the tokens (cwd, `.env*`, tfvars, or git, for example because `origin/main` moved after the mint), both files stay in place, and the operator may `git pull` and re-run this step with the same tokens, inside the same go and the 6-hour expiry. `deploy` prints the state ETag at each re-pin and in every `stateGuard` refusal. Every post-apply message starts with "applied, ": the Worker is live, so "applied, smoke failed" is re-run with `keyward-admin smoke`, not `deploy`. State recovery (CTO ruling E1): when `deploy` reports that someone else wrote the state or the re-pin failed, compare the live ETag it prints with the off-machine record (only the ETag printed at the last re-pin, "== applied; the state is now …", or a `preflight` line with `state.status` `pass` and `state.pinned` true taken before the change), then `rm -f "$KEYWARD_HOME/state.etag" "$KEYWARD_HOME/state.etag.pending"` and re-run with `--accept-state-etag E`; when a failed apply leaves `apps/keyward/infra/errored.tfstate`, push it to the backend, delete it (it holds secrets), then accept. After the attempt the agent re-runs Step 1's `preflight` and posts `state.etag`, `state.lastModified` and the time to the follow-through issue only when `state.status` is `pass` and `state.pinned` is true (the state is pinned); otherwise it posts "not measured" with the status and reason. That post is the off-machine ETag record a later `--accept-state-etag` is checked against (CTO ruling D2).
- Hold: Step 4. At the end of every attempt, including a refusal before the apply, the agent checks whether either token file remains (`test -e`, names only). A remaining file is deleted unread with `rm -f` (never `cat` or any other read), and the agent revokes the deploy token and the minter by id8 with `keyward-revoke.js` anyway: the revoke never waits on the file check, and tokens are never carried across attempts (a Step 3 re-run inside the same go is the same attempt). If an id8 is lost, the body's list-only mode (no id8) returns the remaining `keyward-*` names and id8s. The re-list is correct when it shows no `keyward-*` entry before the first successful apply (the watch token exists only after it), and afterwards exactly one, the watch token `keyward-deploy-watch (read-only)`. A partial apply is retried as a new attempt (Step 1 again, a new typed go, fresh tokens), and the attempt is done only when `terraform plan` shows no changes.
- Hold: Step 5. Precondition: the live Worker passed smoke (in `deploy`, where `pqPostApply` saw `/health` answer 200, or in a re-run `keyward-admin smoke`), the apply finished or the plan showed no changes, and Step 4's revoke is done; otherwise acts 5 and 6 are not run, and the sequence goes to Step 4 and stops. The agent runs acts 5 and 6 of Step 2's go, in that order: the web-platform release run must finish green, so the watcher reads the new `KEYWARD_WATCH_CF_TOKEN`, and only then is the watcher fired. The verdict is read without SSH and never from Inngest run output. Read 1, Better Stack: `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 2h --grep keyward_watch_verdict | jq -r '.dt + " " + (.raw | fromjson | .message | tostring)'`, keeping the line whose `dt` is after the trigger; its message text reads `keyward_watch_verdict verdict=… trigger=… main_sha=… event_id=… events=…`, and the manual fire shows `trigger=cron/keyward-deploy-watch.manual-trigger`. Read 2, Sentry Discover: `component:keyward` events (`deploy_mismatch`, `watch_blind`) after the trigger time. Green means a `verdict=green` line and no such Sentry event (`deploy_seen` is allowed). No verdict line after the trigger is "not measured", never green. Read before any later merge touches `apps/keyward/worker/src`.
- Hold: Step 6. Operator-reserved: a signed read-only `status` first, then the `lock --lock-key`/`arm` round trip (act-1 tasks 6.4 to 6.5), with `window`, `arm` and `ack-recovery` typed by the operator. If `status` fails, stop: the fix is a code change and a redeploy, never a `lock` first.
- Hold: Step 7. Operator-authorizes: narrow or revoke the founder user tokens recorded in the PR body (T7b), if Phase 0.3 found any (it found none on 2026-12-09, so this step closes on that record). This blocks the first `prd` enrollment window (linked as a blocker of #13762).
- Hold: Operator-reserved: no `window --label prd` before Steps 3 to 6 have passed, Steps 0.5 and 7 are done, and the keyward account's billing contact, renewal alert owner and login 2FA recovery are recorded (a lapsed or locked account refuses every boot-time release).

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6.
- Never read `admin-full.key`, `admin-lock.key` or `age-identity.txt`; `ls -la` on `$KEYWARD_HOME` lists names and modes only.
- Token values never touch the page: `keyward-mint.js` POSTs Node-side with `page.request` (the dashboard edge refuses in-page writes) and hands the value to the sink. `browser_run_code_unsafe` has no `fetch`; a body that tries one fails. Run it only on the strict repo registration (`claude mcp get playwright`, no opt-out flag).
- The sink is the archived `p5-sink.py`, run in place after its sha256 check; a copy would escape the pin.
- `keyward-admin.ts` `readSecretFile` refuses a symlink and any group/other bit: write with `umask 077` and `mv -f` from the same directory.
- The account subdomain recorded in Phase 0.1 is load-bearing in five places (`config.js`, the watcher, `uptime-alerts.tf`, the canonical fixture, the observability probe). `ORIGIN` is inside the signed bytes, so a later subdomain rename or custom domain needs the Worker and the host client released together, or every boot-time release is refused.
- Whether `/cdn-cgi/trace` is still served on `ORIGIN` after the Worker is deployed is unverified; that is why the post-apply gate uses curl `--curves` against `/health`, and the pre-mint gate runs before the deploy.
- The rehearsal token (Phase 3.5) carries Workers Scripts Read only, the same grant as the watch token, so its answer on the account-subdomain read is the watcher's answer.
- The `keyward/v2` signing prefix is not the passphrase domain: keep `keyward/v1/passphrase|...` so D6 and the passphrase fixture cases stay valid.
- Main-account token ids come from the read-only listing and the verify call; a revoke matched by name alone is refused (T7).
- If the old local deploy token turns out to be a user token, the account-scoped verify returns an error; retry against `/user/tokens/verify` before recording "unknown".

## References

- Issues: #13799 (closes), #13762, #13780, #13779, #13620, #13670, #13712, #13199, #13768, #13783, #13633
- ADR-341, ADR-343, ADR-140; archived plan `knowledge-base/project/plans/archive/20261207-112020-2026-12-06-feat-git-data-off-provider-key-release-plan.md`
- Decision record: `knowledge-base/project/specs/feat-one-shot-13799-keyward-dedicated-cf-account/decision-challenges.md`
