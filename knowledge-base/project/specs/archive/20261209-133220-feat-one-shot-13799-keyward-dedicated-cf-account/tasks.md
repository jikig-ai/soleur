---
title: "Tasks: keyward dedicated Cloudflare account (#13799)"
plan: knowledge-base/project/plans/2026-12-09-feat-keyward-dedicated-cloudflare-account-plan.md
branch: feat-one-shot-13799-keyward-dedicated-cf-account
issue: 13799
pr: 13809
lane: cross-domain
---

# Tasks: keyward dedicated Cloudflare account (#13799)

Derived from the post-review, post-deepen plan. Rulings: `decision-challenges.md` (T1-T9, T1b, T2b, F2-F11, S1-S7, review D1-D8). Never read `admin-full.key`, `admin-lock.key` or `age-identity.txt`. Operator-typed acts (`deploy`, `window`, `arm`, `ack-recovery`) are never run by an agent.

## Phase 0 - Preconditions (agent; read-only except 0.1 subdomain registration)

- [x] 0.1 Playwright (persistent profile) on account `ef4cdddb9aae42cb52055c99a4e8b912`: record the workers.dev subdomain (register `soleur-keyward` only if none), members (founder only), no account tokens yet, Workers Paid plan and its renewal date and amount.
- [x] 0.2 Main account: list `keyward`-named account tokens read-only (id, name, permissions, last used); prove the local deploy token's id via account `tokens/verify`, falling back to `/user/tokens/verify`.
- [x] 0.2b State check: `aws s3api list-objects-v2 --query 'length(Contents || `[]`)'` for `--prefix keyward/` and `--prefix env:/` must each exit 0 and print `0`; anything else stops work (STATE_PRESENT or STATE_UNKNOWN).
- [x] 0.3 Founder user tokens and authorized OAuth apps (read-only): record reach and permissions; the Global API Key is a standing residual; any with write reach into the keyward account becomes an ADR residual and a narrowing issue.
- [x] 0.4 Append the founder's email to `~/.config/keyward/custodians` if needed (mode kept 0600).

## Phase 1 - Code (TDD: failing tests first)

- [x] 1.1 `config.js`: `CF_ACCOUNT_ID`, `WORKERS_SUBDOMAIN`, `ORIGIN` as one full string literal; test `ORIGIN` equals the built form.
- [x] 1.2 Terraform root `apps/keyward/infra`
  - [x] 1.2.1 `variables.tf`: drop `cf_zone_id` and `cf_account_id`; add `local.cf_account_id`; replace every `var.cf_account_id`.
  - [x] 1.2.2 `worker.tf`: workers.dev `enabled = true`, `previews_enabled = false`; delete the custom domain; rewrite comments.
  - [x] 1.2.3 `tokens.tf`: drop `workers_routes_read`, the zone policy and its `precondition` entry (no new grant); delete `doppler_secret.keyward_watch_cf_zone_id` and `doppler_secret.keyward_watch_cf_account_id`.
  - [x] 1.2.4 `main.tf`: comments only (provider names the dedicated account; backend stays on the legacy endpoint until #13199 P4).
  - [x] 1.2.5 `main.test.sh`: drop both variables from `VARIABLES`; pin `cf_account_id` in `LOCALS_EXACT`; retarget the mutation-14 `var.cf_account_id` fixture; remove `cloudflare_workers_custom_domain` from `RESOURCE_TYPES`; neutral host in mutation rows 15 and 26; new mutation rows; update `EXPECTED_OK` and the comment in `scripts/guard-vacuity-floor.test.sh`.
- [x] 1.3 `keyward-admin.ts` (exported helpers with injected deps)
  - [x] 1.3.1 `baseUrl()` default `ORIGIN`; `deploy`/`smoke` refuse a `KEYWARD_URL` that differs from `ORIGIN`.
  - [x] 1.3.2 `resolveDeployAccount(get)`: `KEYWARD_CF_ACCOUNT_ID` must equal `CF_ACCOUNT_ID`; drop the `CF_ACCOUNT_ID`/`CF_ZONE_ID` reads and both `TF_VAR`s.
  - [x] 1.3.3 `pqPreflight(fetchFn, runFn, env)` before `terraform init` and first in `smoke()`: refuse proxy/extra-CA env vars; trace lines `kex=X25519MLKEM768`, `tls=TLSv1.3`, `h=<ORIGIN host>`; curl `--disable --noproxy '*' --curves X25519MLKEM768 --max-time 10` handshake.
  - [x] 1.3.3a `stateGuard`: before `terraform init`, absent state (both prefixes) without a pin, or live ETag equal to `~/.config/keyward/state.etag`; re-pin after every apply; `--accept-state-etag` override.
  - [x] 1.3.4 `pqPostApply(runFn, sleep)`: 12 tries 5 s apart for 200 (6 before review), else "applied, smoke failed: re-run keyward-admin smoke".
  - [x] 1.3.5 HELP and comments drop the zone grant.
- [x] 1.4 Signed bytes: `crypto.js` `canonical()` emits `["keyward/v2", ORIGIN, "ed25519", ...]`; passphrase domain stays `keyward/v1`; no other worker source changes.
  - [x] 1.4.1 Regenerate `canonical.json` cases with `sha256sum`/`openssl` after 0.1 (commands in the PR body).
  - [x] 1.4.2 Control-do test: a request addressed to another host, signed over `ORIGIN`, verifies; a signature over another origin fails.
- [x] 1.5 Watcher `cron-keyward-deploy-watch.ts`: `KEYWARD_EXPECTED.account`/`workersSubdomain`/`hostname`; every read uses the constant; config gate needs only the token; `enabled === true`; any custom domain mismatches; account-subdomain read only if 3.1a returns 200; delete `readZone` and `routeCoversHost`.
- [x] 1.6 Tests: watcher fixtures import the constant; scoping prefix `/accounts/{account}/` only; Guard 1-4 mutation and harness rows; parity tests (monitor URL, account id local) and the Guard 1 census test.
- [x] 1.7 Web-platform infra: `uptime-alerts.tf` URL; new `keyward-account.tf` `doppler_secret.keyward_cf_account_id`; `-target` line in `apply-web-platform-infra.yml` (checked by `terraform-target-parity.test.ts`).

## Phase 2 - Records

- [x] 2.1 ADR-341 Amendment 2026-12-09 via `soleur:architecture` (T1-T7, T1b, F2-F7, residuals incl. T2a, T3 state custody, ORIGIN lockstep, Doppler tripwire).
- [x] 2.2 C4: `cloudflare` description (three accounts), `founder -> cloudflare`, `api -> cloudflare`, comment near `model.c4:907`; regenerate `model.likec4.json`; run the C4 tests and `c4-count-parity.test.sh`.
- [x] 2.3 `apps/keyward/README.md`: token permissions (no zone grant), watcher token line, past-tense custody sentence, mint procedure.
- [x] 2.4 Ledger: operator-machine row `pqc_kex: "hybrid-mlkem"` with the 2026-12-09 evidence (fallback `classical-exception`; the fallback fired: the lint requires min TLS 1.3 for `hybrid-mlkem` and the edge accepts TLS 1.2, so the row is `classical-exception`, F7-note); watcher row; envelopes row; `lint-encryption-posture.py --repo-sweep`.
- [x] 2.5 `expenses.md` keyward row (Workers Paid, $5, active, renewal, lapse alert owner); account-migration runbook table.
- [x] 2.6 Issues: comments on #13779 (trigger, list-shape test) and #13762 (`host_suite` before first enrollment); watch-token expiry reminder; founder-token narrowing issue as a blocker of #13762 (if any).

## Phase 3 - Mint body and rehearsal (agent; no write-capable token minted in this PR)

- [x] 3.0 Never call the Playwright network, console, snapshot or screenshot tools on a Cloudflare token page.
- [x] 3.1 `apps/keyward/bin/keyward-mint.js` modeled on `p5-mint.js`: pinned account, three name shapes with exact group sets, expiry now+1h..now+1d (cap lowered from 2 days by CTO ruling D6), same-name refusal, Node-side `page.request` POST, policy read-back, sink hand-off (`maxRedirects: 0`), re-list/DELETE/re-list cleanup, returns only `id8` and status.
- [x] 3.2 `apps/keyward/bin/keyward-revoke.js` modeled on `p5-revoke.js` (delete by id, re-list).
- [x] 3.3 `apps/keyward/bin/keyward-browser.sha256`; check archived `p5-sink.py` against `67d960eb…94a` and run it in place.
- [x] 3.4 `tests/scripts/test-keyward-mint-browser.sh` (stub page refusing in-page writes; Guard 5 rows); register in `scripts/test-all.sh`.
- [x] 3.5 Rehearsal: strict registration check; mint `keyward-rehearsal-<yyyymmdd>` (Workers Scripts Read, 1 day) via `browser_run_code_unsafe` into the sink; `tokens/verify` status only; F3 subdomain read (200 keep, 403 drop); revoke by id; re-list clean; shred.
- [x] 3.6 Roll on doubt: any token-shaped tool result revokes at once.

## Phase 4 - Verification (ACs)

- [ ] 4.1 AC1-AC2 greps at the PR head; AC4 `terraform validate` and `main.test.sh`; AC9 test runs; AC10 lints; `lint-guard-contract.py` on the plan.
- [ ] 4.2 AC11 mint suite and pins; AC12 rehearsal post-condition; AC13 PR body (production-change first line, refs, #13712 note, holds); AC14 issues; `lint-guard-contract.py` (6 guards).
- [ ] 4.3 Review at the single-user-incident tier (incl. user-impact-reviewer, security-sentinel); NFR register assessment.

## Post-merge (one follow-through issue, operator-bootstrap protocol)

- [ ] 5.0 `apply-web-platform-infra.yml` green on the merge commit.
- [ ] 5.0a Operator types its own go naming `0fe6ae8e` (`keyward-deploy`) and `bfc6ab6d` (`keyward-minter`); agent revokes both on the main account with `keyward-revoke.js` legacy mode and re-lists; `{matches:0}` from legacy mode counts as revoked; then deletes `~/.config/keyward/deploy-token` with `shred -u`, never reading it (D3).
- [ ] 5.1 Agent runs `bun --no-env-file apps/keyward/bin/keyward-admin.ts preflight` from the root of a clean detached checkout of `origin/main` (`git worktree add --detach <tmp> origin/main`, removed after), never its feature worktree; checks include D8's cwd and `.env*` check; the state step always runs unless the env check refuses, and nothing is deleted; JSON `{preflight,env,git,account,pq,state}` (`state` = `{status,pinned,etag,lastModified,reason?}`; on a state refusal the live ETag is `liveEtag`, not `etag`); exit 0 continues, 1 refused or 2 could-not-measure (worst wins) stops before any mint; the JSON line goes into the follow-through issue (D7, E2; write-capable state credentials residual #13822).
- [ ] 5.2 Operator types one go naming six acts: mint `keyward-deploy-<date>`, mint `keyward-minter-<date>` (each `expires_on` now+6h) into `$XDG_RUNTIME_DIR/keyward/{deploy,minter}-token`; revoke both; `gh workflow run web-platform-release.yml -f bump_type=patch`; the trigger-cron fire (D5, D6).
- [ ] 5.3 Operator types `KEYWARD_DEPLOY_TOKEN_FILE="$XDG_RUNTIME_DIR/keyward/deploy-token" bun --no-env-file apps/keyward/bin/keyward-admin.ts deploy --minter-token-file "$XDG_RUNTIME_DIR/keyward/minter-token"` and confirms `deploy keyward`; token paths other than exactly `$XDG_RUNTIME_DIR/keyward/{deploy,minter}-token` are refused before read; a refusal before the token read (e.g. main moved) leaves both files, and the operator may `git pull` and re-run with the same tokens within the 6h; state recovery: compare live ETag with the off-machine record (only the ETag printed at the last re-pin, "== applied; the state is now …", or a pre-change `preflight` with `state.status` `pass` and `state.pinned` true), `rm -f "$KEYWARD_HOME/state.etag" "$KEYWARD_HOME/state.etag.pending"`, `--accept-state-etag E` (errored.tfstate: push, delete, accept); agent re-runs `preflight` and posts the state ETag, `lastModified` and time only when `state.status` is `pass` with `state.pinned` true, else "not measured" (D2, D8, E1).
- [ ] 5.4 Agent checks whether a token file remains; a remaining file is deleted unread (`rm -f`, never `cat`), and the agent revokes both by id8 with `keyward-revoke.js` anyway after every attempt; re-list shows no `keyward-*` entry before the first successful apply, afterwards exactly one, `keyward-deploy-watch (read-only)`; a partial apply is retried as a new attempt (D6).
- [ ] 5.5 Only when the live Worker passed smoke (in `deploy`, `/health` 200, or a re-run `keyward-admin smoke`), the apply finished or the plan showed no changes, and 5.4's revoke is done; otherwise skipped (the sequence stops after 5.4): agent runs the release run (watched to green), then `soleur:trigger-cron`; green = a `keyward_watch_verdict verdict=green` line after the trigger, read with `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 2h --grep keyward_watch_verdict`, and no Sentry `component:keyward` `deploy_mismatch`/`watch_blind` event after it; no line = not measured.
- [ ] 5.6 Operator: signed `status`, then `lock`/`arm` round trip (act-1 6.4-6.5).
- [ ] 5.7 T7b narrow founder user tokens (none found in Phase 0.3); billing contact, renewal alert owner and 2FA recovery recorded (all block the first `prd` window).
