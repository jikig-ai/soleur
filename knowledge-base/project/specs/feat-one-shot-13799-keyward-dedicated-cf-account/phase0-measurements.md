# Phase 0 measurements (2026-12-09)

Read-only, through the founder's dashboard session (Playwright, in-page `/api/v4` reads returning only the fields below; no token value was read).

## 0.1 Dedicated account `ef4cdddb9aae42cb52055c99a4e8b912`

- Name `Soleur Keyward`, type `standard`, account-level 2FA enforcement `false`.
- workers.dev subdomain: `soleur-keyward` (already registered; nothing was written). ORIGIN = `https://keyward.soleur-keyward.workers.dev`.
- Members: one, `jean@soleur.ai`, Super Administrator.
- Account API tokens: none. Worker scripts: none.
- Subscriptions: Workers Paid, 5 USD monthly, state Paid, current period ends 2027-01-09 (plus two zero-priced bundled plans).

## 0.2 Main account `66d4f93f7397f196544e9fe84c3557c2` keyward tokens

| id | name | grants | expires | last used |
|---|---|---|---|---|
| `0fe6ae8ea4e5753c859eb2b1520ac5fc` | keyward-deploy | zone Workers Routes Write; account API Tokens Read, Workers Scripts Write, Account Settings Read | 2027-03-08 | 2026-12-09 |
| `bfc6ab6dcf3b2cb537315b0466bb562a` | keyward-minter | account API Tokens Write | 2026-12-09T20:30Z | 2026-12-08 |

The local `~/.config/keyward/deploy-token` verifies as `0fe6ae8ea4e5753c859eb2b1520ac5fc` (account `tokens/verify`, status active). Both ids are the T7a revoke set.

## 0.2b State

`soleur-terraform-state` on the legacy R2 endpoint: prefixes `keyward/` and `env:/` list 0 objects each (exit 0, not truncated); a control list of the bucket root returns 5 objects. The `aws` CLI is not installed on the operator machine, so the probe used Bun's built-in `S3Client`; `stateGuard` uses the same client.

## 0.3 Founder user tokens

Ten user tokens; every one is scoped to the main account or to one zone. None has "All accounts" reach and none reaches the keyward account, so T7b has nothing to narrow and no narrowing issue is filed. The Global API Key and dashboard sessions remain the standing residual (ADR amendment).

## 0.4 Custodians

`~/.config/keyward/custodians` already lists `jean@soleur.ai`; unchanged.

## 3.5 Rehearsal (2026-12-09)

- `keyward-mint.js` (pinned) minted `keyward-rehearsal-20261209` (Workers Scripts Read, expiring 2026-12-10T08:41:23Z) through `browser_run_code_unsafe`; the tool result was `{"status":200,"contentType":"application/json","success":true,"id8":"68a4a2cb"}` and nothing else. The sink wrote the value 0600.
- The sink first refused `~/.config/keyward/rehearsal-token` with `out-in-git`: the operator's home directory is a git work tree. Per-deploy tokens therefore go to `$XDG_RUNTIME_DIR/keyward/` (tmpfs, 0700), and `deploy` reads the deploy token from `KEYWARD_DEPLOY_TOKEN_FILE`.
- `tokens/verify` on the dedicated account: id8 `68a4a2cb`, active.
- F3: with Workers Scripts Read only, `GET /accounts/{id}/workers/subdomain` answered 200 `success:true`, so the watcher's `account_subdomain` check stays (`CHECK_ACCOUNT_SUBDOMAIN = true`). `workers/scripts` 200; `pages/projects` 403 (expected: no Pages Read on this token).
- `keyward-revoke.js` deleted it: `{"status":200,"success":true,"remaining":[]}`. `tokens/verify` then answered 401, and the file was removed with `shred -u`.

## PQ evidence (addendum, 2026-12-09, PR #13809 review)

Collected here because the PQ measurements were recorded in other files, not in this one. The raw command output of these probes was not kept; each line below names where it is recorded.

- `openssl s_client -groups X25519MLKEM768` (OpenSSL 4.1.1) to `workers.dev` and to `keyward.soleur-keyward.workers.dev`: `Negotiated TLS1.3 group: X25519MLKEM768`, certificate verified. Source: the plan, "Measurements taken in this session".
- `curl --curves X25519MLKEM768 https://keyward.soleur-keyward.workers.dev/health`: `error code: 1042`, HTTP 404 (no Worker yet). `curl --curves X25519` (a classical group) also connected, so the edge accepts classical clients. Source: the plan, same section.
- `GET https://keyward.soleur-keyward.workers.dev/cdn-cgi/trace` returned `kex=X25519MLKEM768` and `tls=TLSv1.3` from Bun 1.4.5 `fetch` and from curl 8.23 / OpenSSL 4.1.1 with `--curves X25519MLKEM768`. Source: the ledger row's `pqc_evidence` (`scripts/encryption-posture-ledger.json`, connection `operator machine -> keyward.soleur-keyward.workers.dev`) and the ADR-341 amendment's PQ paragraph. The `h=` line and the full trace body: not recorded.
- The same edge answered a request made with `--tls-max 1.2`, so the server floor is TLS 1.2. Source: the same `pqc_evidence`. The exact command line, the negotiated cipher and the HTTP status of that request: not recorded. This measurement is why F7's fallback fired (`classical-exception`, decision-challenges F7-note).
- Account-subdomain read: with Workers Scripts Read only, `GET /accounts/{id}/workers/subdomain` answered 200 `success:true` (section 3.5 above). Because it measured 200, the watcher's `CHECK_ACCOUNT_SUBDOMAIN` flag, which existed only to switch the read off on a 403, was removed along with its skipped test, and the watcher reads the account subdomain on every run.
