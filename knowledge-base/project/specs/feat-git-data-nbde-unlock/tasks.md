---
feature: git-data off-provider key release (keyward), slice A
issue: "#13620"
pr: "#13622"
branch: feat-git-data-nbde-unlock
plan: knowledge-base/project/plans/2026-12-06-feat-git-data-off-provider-key-release-plan.md
spec: knowledge-base/project/specs/feat-git-data-nbde-unlock/spec.md
lane: cross-domain
status: ready-for-work
---

# Tasks: keyward, slice A (dark; deploy is post-merge)

Slices B and C ship in later PRs. Tracking issues: #13620 (open until slice C) and #13633 (phase 3).

## Phase 0: Verify before writing

- [ ] 0.1 Context7: cloudflare provider v5.30 `workers_script` attributes: `main_module`, `files`, `bindings` (DO namespace), `migrations.new_sqlite_classes`, `observability.logs.invocation_logs`; `workers_script_subdomain`; `workers_custom_domain.previews_enabled`; `account_token` plus `account_api_token_permission_groups_list`.
- [ ] 0.2 Cloudflare API: find the endpoint that returns script content and the one that returns settings and bindings. Record whether the content endpoint returns the module bytes byte-identical to what was uploaded.
- [ ] 0.3 Cloudflare API: the account-scoped token verify endpoint, and the endpoints that list account members and roles.
- [ ] 0.4 Dependency age: cloudflare 5.30.0 was released 2026-12-04. Wait until 2026-12-11, or record an exception in the PR body.

## Phase 1: Worker (TDD: write the tests first)

- [ ] 1.1 `apps/keyward/worker/package.json`: test script only, no dependencies.
- [ ] 1.2 `test/fixtures/canonical.json` and `test/crypto.test.js`: canonical bytes, Ed25519 verify, HMAC passphrase derivation (D6).
- [ ] 1.3 `test/policy.test.js`: the refusal table, idempotent replay, an unsigned request that mutates nothing, `control_unreachable` fails closed, window rules (`expect_kek`, nonce, expiry, prd window requires `pinned_ipv4`), enroll reset.
- [ ] 1.4 `test/label-do.test.js` and `test/control-do.test.js`, on an in-memory storage fake: the transaction fails closed; audit before return; `age_r` stored at enroll and deleted on `ack-recovery`; `ack-recovery` rejects a wrong hash; the lock-only key can lock but cannot arm; the global lock refuses every label.
- [ ] 1.5 `test/telemetry.test.js`: no passphrase, KEK, R or `age_r` in any payload; a failed send increments `telemetry_failures`; `/health` reports degraded.
- [ ] 1.6 `test/static.test.js`: exactly one call site for `derivePassphrase`; only `/v1/release` returns derived bytes.
- [ ] 1.7 Implement `src/{crypto,policy,control-do,label-do,telemetry,config,index}.js` until the tests pass. Then check that Guard 1 mutations 1–8 each turn a test red.

## Phase 2: Terraform root

- [ ] 2.1 `apps/keyward/infra/main.tf`: R2 backend (key `keyward/terraform.tfstate`), `cloudflare ~> 5.30` (default provider plus a `cloudflare.minter` alias), `doppler`, and the retry budget.
- [ ] 2.2 `worker.tf`: the script, the subdomain (disabled), and the custom domain with previews off.
- [ ] 2.3 `tokens.tf`: `cloudflare_account_token.keyward_watch` (through the minter alias, with `expires_on`) and `doppler_secret.keyward_watch_cf_token`.
- [ ] 2.4 `variables.tf` and `outputs.tf`. No output carries a secret.
- [ ] 2.5 `main.test.sh`: `terraform validate` plus Guard 3, rows 1–5.

## Phase 3: Operator tooling

- [ ] 3.1 `apps/keyward/bin/keyward-admin.ts`: `keygen`, `window`, `lock` (with `--lock-key`), `arm`, `status`, `ack-recovery`, `deploy`. Refuse key files readable by group or others; refuse non-https URLs.
- [ ] 3.2 `apps/keyward/bin/keyward-custody-audit.sh`: tokens plus members and roles. Flag Workers Scripts:Edit, API Tokens:Edit, Pages:Edit and zone Workers Routes/DNS edit. Exit non-zero on any flag.
- [ ] 3.3 `apps/keyward/README.md`: deploy-token lifecycle, `deploy`, one operator at a time, break-glass, steady-state replace.

## Phase 4: Watcher and observability (web-platform)

- [ ] 4.1 `server/inngest/_keyward-module-hash.ts` and `test/server/inngest/cron-keyward-deploy-watch.test.ts`: Guard 2 rows 1–6, written first.
- [ ] 4.2 `server/inngest/functions/cron-keyward-deploy-watch.ts`. Register it in `app/api/inngest/route.ts`, `cron-manifest.ts`, `execution-placement.ts` and `routine-metadata.ts` (`manualTrigger: "allowed"`).
- [ ] 4.3 `infra/uptime-alerts.tf`: `betteruptime_monitor.keyward_health`.
- [ ] 4.4 `infra/sentry/issue-alerts.tf`: `keyward_release` and `keyward_refusal_or_watch`.

## Phase 5: CI, ledger, docs

- [ ] 5.1 `scripts/test-all.sh` and `.github/workflows/ci.yml`: register the keyward bun suite and `infra/main.test.sh`. Check the lockfile gate.
- [ ] 5.2 `scripts/encryption-posture-ledger.json`: 1 store and 5 connections. `lint-encryption-posture.py` must be green.
- [ ] 5.3 ADR-341 and the C4 edits to `model.c4` and `views.c4`.
- [ ] 5.4 `knowledge-base/operations/expenses.md`: Workers Free and Durable Objects at $0 (Paid $5/month pre-approved).
- [ ] 5.5 Comment on #13350: git-data LUKS header backup belongs to the backup work (CTO C3).
- [ ] 5.6 Re-check the ADR ordinal against a freshly fetched `origin/main` before merge.

## Post-merge: act 1 (attended; the operator's typed go)

- [ ] 6.1 Confirm the merged alerts, monitor and watcher are applied and deployed.
- [ ] 6.2 Run `keyward-admin keygen` for the full key, the lock-only key and the age identity, and confirm the backups (age identity offline, kept separate).
- [ ] 6.3 Mint a short-lived minter token, run `keyward-admin deploy`, then revoke the minter token.
- [ ] 6.4 Smoke test: `/health` returns ok, including from a Hetzner IP; an unsigned admin call returns 401; `status` returns empty; `lock --lock-key` then `arm` round-trips.
- [ ] 6.5 The watcher's next run is green. If any of 6.1–6.5 cannot run (headless session), file an `action-required` issue with a `Gate:` line instead.
