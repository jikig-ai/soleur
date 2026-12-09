---
title: "Tasks: keyward dedicated Cloudflare account (#13799)"
plan: knowledge-base/project/plans/2026-12-09-feat-keyward-dedicated-cloudflare-account-plan.md
branch: feat-one-shot-13799-keyward-dedicated-cf-account
issue: 13799
pr: 13809
lane: cross-domain
---

# Tasks: keyward dedicated Cloudflare account (#13799)

Derived from the post-review plan. Rulings: `decision-challenges.md` (T1-T9, T1b, T2b, F2-F11). Never read `admin-full.key`, `admin-lock.key` or `age-identity.txt`. Operator-typed acts (`deploy`, `window`, `arm`, `ack-recovery`) are never run by an agent.

## Phase 0 - Preconditions (agent; read-only except 0.1 subdomain registration)

- [ ] 0.1 Playwright (persistent profile) on account `ef4cdddb9aae42cb52055c99a4e8b912`: record the workers.dev subdomain (register `soleur-keyward` only if none), members (founder only), no account tokens yet, Workers Paid plan and its renewal date and amount.
- [ ] 0.2 Main account: list `keyward`-named account tokens read-only (id, name, permissions, last used); prove the local deploy token's id via account `tokens/verify`, falling back to `/user/tokens/verify`.
- [ ] 0.2b State check: `aws s3api list-objects-v2 --prefix keyward/` must exit 0 with KeyCount `0`; anything else stops work (STATE_PRESENT or STATE_UNKNOWN).
- [ ] 0.3 Founder user tokens (read-only): record reach and permissions; any with write reach into the keyward account becomes an ADR residual and a narrowing issue.
- [ ] 0.4 Append the founder's email to `~/.config/keyward/custodians` if needed (mode kept 0600).

## Phase 1 - Code (TDD: failing tests first)

- [ ] 1.1 `config.js`: `CF_ACCOUNT_ID`, `WORKERS_SUBDOMAIN`, `ORIGIN` as one full string literal; test `ORIGIN` equals the built form.
- [ ] 1.2 Terraform root `apps/keyward/infra`
  - [ ] 1.2.1 `variables.tf`: drop `cf_zone_id` and `cf_account_id`; add `local.cf_account_id`; replace every `var.cf_account_id`.
  - [ ] 1.2.2 `worker.tf`: workers.dev `enabled = true`, `previews_enabled = false`; delete the custom domain; rewrite comments.
  - [ ] 1.2.3 `tokens.tf`: drop `workers_routes_read` and the zone policy (no new grant); delete `doppler_secret.keyward_watch_cf_zone_id` and `doppler_secret.keyward_watch_cf_account_id`.
  - [ ] 1.2.4 `main.tf`: comments only (provider names the dedicated account; backend stays on the legacy endpoint until #13199 P4).
  - [ ] 1.2.5 `main.test.sh`: drop both variables from `VARIABLES`; remove `cloudflare_workers_custom_domain` from `RESOURCE_TYPES`; neutral host in mutation rows 15 and 26; new mutation rows; update `EXPECTED_OK` and the comment in `scripts/guard-vacuity-floor.test.sh`.
- [ ] 1.3 `keyward-admin.ts` (exported helpers with injected deps)
  - [ ] 1.3.1 `baseUrl()` default `ORIGIN`; `deploy`/`smoke` refuse a `KEYWARD_URL` that differs from `ORIGIN`.
  - [ ] 1.3.2 `resolveDeployAccount(get)`: `KEYWARD_CF_ACCOUNT_ID` must equal `CF_ACCOUNT_ID`; drop the `CF_ACCOUNT_ID`/`CF_ZONE_ID` reads and both `TF_VAR`s.
  - [ ] 1.3.3 `pqPreflight(fetch, run, origin)` before `terraform init` and first in `smoke()`: trace `kex=X25519MLKEM768`, curl `--curves X25519MLKEM768 --max-time 10` handshake.
  - [ ] 1.3.4 `pqPostApply(run, origin, sleep)`: 6 tries 5 s apart for 200, else "applied, smoke failed: re-run keyward-admin smoke".
  - [ ] 1.3.5 HELP and comments drop the zone grant.
- [ ] 1.4 Signed bytes: `crypto.js` `canonical()` emits `["keyward/v2", ORIGIN, "ed25519", ...]`; passphrase domain stays `keyward/v1`; no other worker source changes.
  - [ ] 1.4.1 Regenerate `canonical.json` cases with `sha256sum`/`openssl` after 0.1 (commands in the PR body).
  - [ ] 1.4.2 Control-do test: a request addressed to another host, signed over `ORIGIN`, verifies; a signature over another origin fails.
- [ ] 1.5 Watcher `cron-keyward-deploy-watch.ts`: `KEYWARD_EXPECTED.account`/`workersSubdomain`/`hostname`; every read uses the constant; config gate needs only the token; `enabled === true`; any custom domain mismatches; account-subdomain read only if 3.1a returns 200; delete `readZone` and `routeCoversHost`.
- [ ] 1.6 Tests: watcher fixtures import the constant; scoping prefix `/accounts/{account}/` only; Guard 1-4 mutation and harness rows; parity tests (monitor URL, account id local) and the Guard 1 census test.
- [ ] 1.7 Web-platform infra: `uptime-alerts.tf` URL; new `keyward-account.tf` `doppler_secret.keyward_cf_account_id`; `-target` line in `apply-web-platform-infra.yml` (checked by `terraform-target-parity.test.ts`).

## Phase 2 - Records

- [ ] 2.1 ADR-341 Amendment 2026-12-09 via `soleur:architecture` (T1-T7, T1b, F2-F7, residuals incl. T2a, T3 state custody, ORIGIN lockstep, Doppler tripwire).
- [ ] 2.2 C4: `cloudflare` description (three accounts), `founder -> cloudflare`, `api -> cloudflare`, comment near `model.c4:907`; regenerate `model.likec4.json`; run the C4 tests and `c4-count-parity.test.sh`.
- [ ] 2.3 `apps/keyward/README.md`: token permissions (no zone grant), watcher token line, past-tense custody sentence, mint procedure.
- [ ] 2.4 Ledger: operator-machine row `pqc_kex: "hybrid-mlkem"` with the 2026-12-09 evidence (fallback `classical-exception`); watcher row; envelopes row; `lint-encryption-posture.py --repo-sweep`.
- [ ] 2.5 `expenses.md` keyward row (Workers Paid, $5, active, renewal, lapse alert owner); account-migration runbook table.
- [ ] 2.6 Issues: comments on #13779 (trigger, list-shape test) and #13762 (`host_suite` before first enrollment); deploy-token expiry reminder; founder-token narrowing issue as a blocker of #13762 (if any).

## Phase 3 - Deploy token mint (agent, Playwright; value never in the transcript)

- [ ] 3.0 Never call the Playwright network or console tools for the rest of the session.
- [ ] 3.1 `umask 077`; 0700 capture dir and marker; record file names; move an unprovable old token to `deploy-token.main-account`.
- [ ] 3.1a Rehearsal token (Workers Scripts Read, 1 day): verify a clean tool result, the landing path and one-pass capture; measure `GET /accounts/{id}/workers/subdomain` (200 keep, 403 cut); shred and delete.
- [ ] 3.2 Fill `keyward-deploy` (Workers Scripts Edit, Account API Tokens Read, Account Settings Read; 90 days; no zone).
- [ ] 3.3 One `browser_evaluate` with `filename`: Create, capture, dismiss; `jq -r` into `deploy-token.new`, `chmod 600`, `mv -f`, shred.
- [ ] 3.4 Verify active without printing; id and expiry in the PR body; token list by API shows exactly `keyward-deploy`.
- [ ] 3.4a Roll on doubt if the tool result is not clean.
- [ ] 3.5 Remove the capture dir; check modes and leftover file names.

## Phase 4 - Verification (ACs)

- [ ] 4.1 AC1-AC2 greps at the PR head; AC4 `terraform validate` and `main.test.sh`; AC9 test runs; AC10 lints; `lint-guard-contract.py` on the plan.
- [ ] 4.2 AC11-AC12 mint post-conditions; AC13 PR body (production-change first line, refs, #13712 note, holds, token id and expiry); AC14 issues.
- [ ] 4.3 Review at the single-user-incident tier (incl. user-impact-reviewer, security-sentinel); NFR register assessment.

## Post-merge (one follow-through issue, operator-bootstrap protocol)

- [ ] 5.0 `apply-web-platform-infra.yml` green on the merge commit.
- [ ] 5.1 Agent pre-mint gate (Doppler key, custody audit, `pqPreflight`, `gitPreflight`).
- [ ] 5.2 Operator types one go; agent mints the minter (1 day).
- [ ] 5.3 Operator types `deploy` and confirms `deploy keyward`.
- [ ] 5.4 Agent revokes the minter after every attempt; token list clean; a partial apply is retried as a new attempt.
- [ ] 5.5 Agent runs the web-platform redeploy and `soleur:trigger-cron`; green = no `deploy_mismatch`, no `watch_blind`.
- [ ] 5.6 Operator: signed `status`, then `lock`/`arm` round trip (act-1 6.4-6.5).
- [ ] 5.7 T7a revoke main-account keyward tokens; T7b narrow founder user tokens (blocks the first `prd` window).
