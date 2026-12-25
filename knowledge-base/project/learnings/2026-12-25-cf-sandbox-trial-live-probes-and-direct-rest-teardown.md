---
title: "Arm D Cloudflare Sandbox Live Probes, Direct REST Teardown, and Unconstrained CA Finding"
date: 2026-12-25
category: infrastructure-and-security
module: apps/web-platform/infra/cf-sandbox-trial
issue: "#9859"
epic: "#9842"
pr: "#14666, #14688, #14703"
tags: [cloudflare, containers, durable-objects, wrangler, teardown, credential-broker, arm-d, adr-325]
---

# Learning: Arm D Cloudflare Sandbox Live Probes, Direct REST Teardown, and Unconstrained CA Finding

## Problem

Executing the live `#9859` Arm D synthetic Cloudflare Sandbox trial (`apps/web-platform/infra/cf-sandbox-trial/`) against account `66d4f93f7397f196544e9fe84c3557c2` under strict zero-public-route and least-privilege constraints surfaced four operational and security realities that documentation alone did not reveal:

1. **Zero-public-route invocation:** With `workers_dev: false`, `preview_urls: false`, and zero routes/Zones, a live Worker cannot be reached over public HTTPS.
2. **`wrangler@4.141.0` Durable Object Containers deploy & delete pitfalls:**
   - `containers[0]` rejects `instance_type` and `max_instances` when `scheduling_policy: "durable_object"`.
   - `wrangler@4.141.0 delete` queries `GET /accounts/{id}/storage/kv/namespaces` and fails with `[code: 10000]` on least-privilege no-KV tokens — and leaves DO-managed Container applications orphaned even after deleting the Worker script (`applicationsChecked: 1`).
   - Fresh DO creation can fail transiently in `wrangler@4.141.0 deploy` (`could not finish applying its Durable Object-managed Container application settings`) due to a ~2 s post-upload propagation window or collision with an orphaned Container application.
3. **Cloudflare Containers intercept CA posture:** Live inspection inside two concurrent containers revealed that Cloudflare generates distinct per-container ephemeral CAs (`CN=Cloudflare TLS proxy-everything Intercept CA`), mounts them at `/etc/cloudflare/certs/cloudflare-containers-ca.crt` without updating the Debian system trust store, and omits X509v3 Name Constraints (`hasNameConstraints: false`, `keyUsage: null`).

## Solution

1. **Private zero-public-route probe harness (PR #14666):** Spawned an ephemeral loopback-only (`127.0.0.1`) `wrangler dev` proxy configured with `services: [{ binding: "TRIAL", service: "soleur-cf-sandbox-trial", remote: true }]` inside `worker/src/run-probes.mjs` to reach the private Worker without exposing any public endpoint.
2. **Direct Cloudflare REST teardown + pre-create cleanup + bounded deploy retry (PR #14688):**
   - Implemented `teardownTrialResources` (`node worker/src/inventory.mjs --teardown`) to delete the Worker via `DELETE /accounts/{id}/workers/scripts/{prefix}?force=true` (zero KV probe), delete matching trial Container applications via `DELETE /accounts/{id}/containers/applications/{app.id}` (deadline-bounded `409`/`429`/`5xx` retry), tolerate async-delete `404` TOCTOU on `/instances-v2`, and fail closed until `activeCount === 0 && applicationsChecked === 0`.
   - Invoked `--teardown` before fresh `when = create` in `main.tf` and wrapped `wrangler deploy` in a 3-attempt bounded retry strictly matching the normalized propagation error via `node` (avoiding `pipefail` + `grep -q` SIGPIPE / `SC2337`).
3. **Live measurement & verified clean teardown:** Probe run `51817699246` measured the core Arm D synthetic probes and `workerd` `node:zlib` parity (recording unmeasured gaps honestly in `cf-trial-results.md`); teardown run `51847163688` confirmed `Destroy complete! Resources: 1 destroyed.` and `applicationsChecked: 0, activeCount: 0`.

## Key Insight

- **Never rely on `wrangler delete` for least-privilege Container teardowns.** It probes `/storage/kv/namespaces` (breaking no-KV tokens) and leaves DO-managed Container applications orphaned. Always delete the Worker (`?force=true`), explicitly delete matching `/containers/applications/{id}`, and assert both `applicationsChecked === 0` and `activeCount === 0`.
- **Cloudflare's ephemeral intercept CA satisfies per-sandbox uniqueness (unlike E2B's per-node CA), but NOT RFC 5280 Name Constraints (`hasNameConstraints: false`)**, and requires explicit per-client CA configuration (`curl --cacert`, `git -c http.sslCAInfo=...`, `NODE_EXTRA_CA_CERTS`, `SSL_CERT_FILE`; `CURL_CA_BUNDLE` and `GIT_SSL_CAINFO` remain unmeasured).
- **In `bash -euo pipefail`, never pipe `tr ... | grep -q` on potentially large logs** — early exit on match triggers SIGPIPE (`141`) and fails ShellCheck `SC2337`. Use `node` or non-pipe redirection (`<<<`).

## Session Errors

1. **`wrangler@4.141.0` rejected `instance_type`/`max_instances` in `containers[0]` (`run 51600141150`)** — Durable Object-scheduled containers in Wrangler 4.141.0 forbid those fields in `wrangler.jsonc`.
   **Prevention:** Validate Wrangler schema against the exact pinned CLI version early and enforce runtime caps structurally (DO slot pool) alongside config validation.
2. **Legacy R2 state credentials from `soleur/prd_terraform` returned HTTP 403 `AccessDenied` on `PutObject` (`run 51600141150`)** — Active R2 Terraform state RW keys live in Doppler `soleur-infra-privileged/prd` (`TF_STATE_AWS_ACCESS_KEY_ID`/`SECRET_ACCESS_KEY`), not `soleur/prd_terraform`.
   **Prevention:** Always source Soleur R2 Terraform backend keys from `soleur-infra-privileged/prd` (`TF_STATE_AWS_*`).
3. **`dry_run: true` ran `terraform plan` after `terraform init -backend=false` and failed with `Backend initialization required`** — `terraform plan` requires a backend when `backend "s3"` is declared.
   **Prevention:** Keep credential-free `dry_run: true` jobs strictly on `terraform validate`, `terraform test`, and offline spend-guard assertions.
4. **`wrangler@4.141.0 delete` failed with `[code: 10000]` on `/storage/kv/namespaces` and left Container apps orphaned (`runs 51692203171` and `51772590894`)** — Least-privilege token intentionally excluded KV permissions.
   **Prevention:** Use direct Cloudflare REST teardown (`DELETE /workers/scripts/{name}?force=true` → `DELETE /containers/applications/{app.id}` → `instances-v2` verification) and statically guard `main.tf` + workflows against `wrangler ... delete`.
5. **`wrangler@4.141.0 deploy` failed transiently applying DO-managed Container settings (`run 51772590894`)** — Fresh DO creation hit Wrangler 4.141.0's ~2 s post-upload propagation window / stale Container app state.
   **Prevention:** Run orphan teardown prior to fresh `when = create` and wrap `wrangler deploy` in a bounded retry strictly on the normalized propagation error.
6. **Initial `main.tf` retry check used `tr '\r\n' '  ' < "$DEPLOY_LOG" | grep -qiE ...` and `main.test.sh` used `sed ... | grep -qiE ...` (`SC2337` / `SC2016`)** — Caught by review panel and dual `review-scan-gate.sh`.
   **Prevention:** Never pipe into `grep -q` under `set -euo pipefail`; use `node` for multiline/ANSI-stripped matching and `<<<"$VAR"` for ShellCheck-clean guards.
7. **`gh api --hostname trial-probe.internal /echo` hit `/api/v3/echo` and required `GH_ENTERPRISE_TOKEN` (caught during PR #14666 review)** — GitHub CLI treats non-`github.com` hostnames as GitHub Enterprise Server.
   **Prevention:** Support `/api/v3/*` and set `GH_ENTERPRISE_TOKEN` in any synthetic `gh api --hostname` probe harness.
8. **Attempted `git show` / `read_file` against the root checkout `/data/git-repositories/jikig-ai/soleur` when it sat on an older detached HEAD** — Files from newly merged PRs were absent until fetched and checked out into a dedicated `origin/main` worktree.
   **Prevention:** Always inspect `origin/main` via `git fetch origin main` + `git show origin/main:...` or create a fresh worktree from `origin/main` before editing.
