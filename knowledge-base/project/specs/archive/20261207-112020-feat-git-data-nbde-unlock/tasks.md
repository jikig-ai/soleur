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

- [x] 0.1 Context7: cloudflare provider v5.30 `workers_script` attributes: `main_module`, `files`, `bindings` (DO namespace), `migrations.new_sqlite_classes`, `observability.logs.invocation_logs`; `workers_script_subdomain`; `workers_custom_domain.previews_enabled`; `account_token` plus `account_api_token_permission_groups_list`.
- [x] 0.2 Cloudflare API: find the endpoint that returns script content and the one that returns settings and bindings. Record whether the content endpoint returns the module bytes byte-identical to what was uploaded.
- [x] 0.3 Cloudflare API: the account-scoped token verify endpoint, and the endpoints that list account members and roles.
- [x] 0.4 Dependency age: cloudflare 5.30.0 was released 2026-12-04. Wait until 2026-12-11, or record an exception in the PR body.

### Phase 0 findings (2026-12-06)

- **0.1** Verified with `terraform providers schema -json` against a scratch install pinned to `cloudflare = 5.30.0` (Context7 has no per-version schema). `cloudflare_workers_script`: `main_module`, `content_file`/`content_sha256`, `files = map({content_file|content_base64, content_type})`, `bindings[].{type,name,class_name}`, `migrations.{new_tag,new_sqlite_classes}`, `observability.{enabled, logs.{enabled, invocation_logs}}` (both `logs` fields are **required**). `cloudflare_workers_script_subdomain.{enabled,previews_enabled}`. `cloudflare_workers_custom_domain.previews_enabled`. `cloudflare_account_token.policies[].{effect, permission_groups[].id, resources}` where `resources` is a JSON **string**; `expires_on` optional; `value` sensitive. Data source `cloudflare_account_api_token_permission_groups_list(account_id, name, scope)` → `result[].{id,name,scopes}`. Provider: `retries`, `min_backoff`, `max_backoff`, `rps`.
- **0.2** Content: `GET /accounts/{a}/workers/scripts/{s}/content/v2` (multipart for module Workers). Settings and bindings: `GET .../scripts/{s}/settings`. Subdomain: `GET .../scripts/{s}/subdomain` → `{enabled, previews_enabled}`. Custom domains: `GET /accounts/{a}/workers/domains?service={s}`. Byte-identity of the returned modules **cannot be measured before the first deploy** (there is nothing deployed). The watcher therefore fails loud: a normalized body reads as `deploy_mismatch`, never as a match. Act 1 step 6.5 (the watcher's next run is green) is the measurement.
- **0.3** Token verify: `GET /accounts/{a}/tokens/verify`. Account tokens: `GET /accounts/{a}/tokens`; user tokens: `GET /user/tokens`. Members: `GET /accounts/{a}/members` (roles and policies inline); roles: `GET /accounts/{a}/roles`.
- **0.4** cloudflare 5.30.0 shipped 2026-12-04, so the 7-day dependency-age floor is met on 2026-12-11. Exception recorded for the PR body: 5.30.0 is the first release that stops re-sending DO migrations on every apply; nothing applies this root before act 1 (post-merge, attended), so no 5.30.0 code runs against production before 2026-12-11 unless the operator chooses to.
- **Plan inconsistency resolved:** the plan names two DO classes (`KeywardControl`, `KeywardLabel`) but requires exactly one binding (`{KEYWARD}`). One binding reaches one class, so keyward ships **one** class, `KeywardDO`, playing two roles by instance name (`_control`, or a label matching `^[a-z0-9][a-z0-9-]{0,31}$`, which cannot spell `_control`). Recorded in ADR-341.

## Phase 1: Worker (TDD: write the tests first)

- [x] 1.1 `apps/keyward/worker/package.json`: test script only, no dependencies.
- [x] 1.2 `test/fixtures/canonical.json` and `test/crypto.test.js`: canonical bytes, Ed25519 verify, HMAC passphrase derivation (D6).
- [x] 1.3 `test/policy.test.js`: the refusal table, idempotent replay, an unsigned request that mutates nothing, `control_unreachable` fails closed, window rules (`expect_kek`, nonce, expiry, prd window requires `pinned_ipv4`), enroll reset.
- [x] 1.4 `test/label-do.test.js` and `test/control-do.test.js`, on an in-memory storage fake: the transaction fails closed; audit before return; `age_r` stored at enroll and deleted on `ack-recovery`; `ack-recovery` rejects a wrong hash; the lock-only key can lock but cannot arm; the global lock refuses every label.
- [x] 1.5 `test/telemetry.test.js`: no passphrase, KEK, R or `age_r` in any payload; a failed send increments `telemetry_failures`; `/health` reports degraded.
- [x] 1.6 `test/static.test.js`: exactly one call site for `derivePassphrase`; only `/v1/release` returns derived bytes.
- [x] 1.7 Implement `src/{crypto,policy,control-do,label-do,telemetry,config,index}.js` until the tests pass. Then check that Guard 1 mutations 1–8 each turn a test red.

## Phase 2: Terraform root

- [x] 2.1 `apps/keyward/infra/main.tf`: R2 backend (key `keyward/terraform.tfstate`), `cloudflare ~> 5.30` (default provider plus a `cloudflare.minter` alias), `doppler`, and the retry budget.
- [x] 2.2 `worker.tf`: the script, the subdomain (disabled), and the custom domain with previews off.
- [x] 2.3 `tokens.tf`: `cloudflare_account_token.keyward_watch` (through the minter alias, with `expires_on`) and `doppler_secret.keyward_watch_cf_token`.
- [x] 2.4 `variables.tf` and `outputs.tf`. No output carries a secret.
- [x] 2.5 `main.test.sh`: `terraform validate` plus Guard 3, rows 1–5.

## Phase 3: Operator tooling

- [x] 3.1 `apps/keyward/bin/keyward-admin.ts`: `keygen`, `window`, `lock` (with `--lock-key`), `arm`, `status`, `ack-recovery`, `deploy`. Refuse key files readable by group or others; refuse non-https URLs.
- [x] 3.2 `apps/keyward/bin/keyward-custody-audit.sh`: tokens plus members and roles. Flag Workers Scripts:Edit, API Tokens:Edit, Pages:Edit and zone Workers Routes/DNS edit. Exit non-zero on any flag.
- [x] 3.3 `apps/keyward/README.md`: deploy-token lifecycle, `deploy`, one operator at a time, break-glass, steady-state replace.

## Phase 4: Watcher and observability (web-platform)

- [x] 4.1 `server/inngest/_keyward-module-hash.ts` and `test/server/inngest/cron-keyward-deploy-watch.test.ts`: Guard 2 rows 1–6, written first.
- [x] 4.2 `server/inngest/functions/cron-keyward-deploy-watch.ts`. Register it in `app/api/inngest/route.ts`, `cron-manifest.ts`, `execution-placement.ts` and `routine-metadata.ts` (`manualTrigger: "allowed"`).
- [x] 4.3 `infra/uptime-alerts.tf`: `betteruptime_monitor.keyward_health`.
- [x] 4.4 `infra/sentry/issue-alerts.tf`: `keyward_release` and `keyward_refusal_or_watch`.

## Phase 5: CI, ledger, docs

- [x] 5.1 `scripts/test-all.sh`: register the keyward bun suite and the custody-audit suite (ci.yml runs test-all; no ci.yml edit was needed). `infra/main.test.sh` runs from `infra-validation.yml`, whose paths include `apps/keyward/worker/**`. Check the lockfile gate.
- [x] 5.2 `scripts/encryption-posture-ledger.json`: 1 store and 4 connections (the git-data host → keyward connection lands with slice B). `lint-encryption-posture.py` must be green.
- [x] 5.3 ADR-341 and the C4 edits to `model.c4` (the existing views already include the new elements; `views.c4` needed no edit).
- [x] 5.4 `knowledge-base/operations/expenses.md`: Workers Free and Durable Objects at $0 (Paid $5/month pre-approved).
- [x] 5.5 Comment on #13350: git-data LUKS header backup belongs to the backup work (CTO C3).
- [x] 5.6 Re-check the ADR ordinal against a freshly fetched `origin/main` before merge.  Re-checked 2026-12-06: origin/main tops out at ADR-340. Ship re-checks again.

## Post-merge: act 1 (attended; the operator's typed go)

- [ ] 6.1 Confirm the merged alerts, monitor and watcher are applied and deployed.
- [ ] 6.2 Run `keyward-admin keygen` for the full key, the lock-only key and the age identity, and confirm the backups (age identity offline, kept separate).
- [ ] 6.3 Mint a short-lived minter token, run `keyward-admin deploy`, then revoke the minter token.
- [ ] 6.4 Smoke test: `/health` returns ok, including from a Hetzner IP; an unsigned admin call returns 401; `status` returns empty; `lock --lock-key` then `arm` round-trips.
- [ ] 6.4b Trigger a web-platform deploy so the container reads the new `KEYWARD_WATCH_CF_*` Doppler values (they are read only at deploy time).
- [ ] 6.4c First deploy shows whether cloudflare 5.30 plans a `migrations` diff on every apply; if it does, `deploy` refuses every run (fail closed) and the migration check needs adjusting. Likewise, the custody audit exits 2 (fail closed) if Cloudflare's account user-groups listing carries no `policies` array; both shapes are unverified until the first live run.
- [ ] 6.4d After the first apply of `apps/web-platform/infra/sentry`, a follow-up PR moves `cron_keyward_deploy_watch` from the unrouted map into `cron_monitor_failure`'s `monitor_ids` and regenerates `alert-reference.json`.
- [ ] 6.5 The watcher's next run is green (fire it with `soleur:trigger-cron --event cron/keyward-deploy-watch.manual-trigger`). If any of 6.1–6.5 cannot run (headless session), file an `action-required` issue with a `Gate:` line instead.
