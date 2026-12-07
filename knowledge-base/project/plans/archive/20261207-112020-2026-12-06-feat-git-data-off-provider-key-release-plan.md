---
title: "git-data: off-provider authenticated key release (keyward) for the LUKS volume"
type: feat
date: 2026-12-06
slug: feat-git-data-off-provider-key-release
branch: feat-git-data-nbde-unlock
issue: 13620
closes: 13620
priority: p3
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# git-data: off-provider authenticated key release (keyward)

## Overview

This plan replaces the git-data host's boot-time unlock path. Today the LUKS passphrase is fetched with a Doppler read token that is baked into `user_data`. Instead, **keyward**, a key-release service on Cloudflare, releases the volume passphrase only to the enrolled host. keyward is a Worker plus SQLite-backed Durable Objects in the EU jurisdiction.

- Every release pages the operator.
- The operator can lock keyward with a signed command, from a laptop or a phone key.
- The break-glass path is a recovery keyslot. The host generates it and age-encrypts it to the operator. The operator acknowledges having a copy offline, checked against a hash.

The CTO agent ruled the design on 2026-12-06 in three passes: the brainstorm, protocol rulings D1–D9, and the v2 re-ruling after plan review (C1–C8). The v2 protocol is deliberately small. Because the passphrase is fixed per `kek_version`, an automatic self-lock could only block a *second* release, which is worth nothing, while every path that self-locks also locks out the real host after harmless events such as a lost response. So keyward **detects** a Hetzner-side clone (every release pages the operator) and refuses replays. Only the operator locks it.

The work ships in three PRs:

- **Slice A (this branch):** the keyward service, its Terraform root, the operator CLI, the ADR and C4, Sentry alerts, an uptime monitor and a deploy watcher. Dark, and deployed *after* merge.
- **Slice B:** the host client, enroll and bind at birth, dual-path reopen (keyward first, Doppler fallback), the primary IPv4, the replace gate, and the app's unavailability message.
- **Slice C:** after a 14-day observation period, removal of the Doppler keyslot, the secret, the token and the `random_password` state, plus the legal text.

Phase 3 (online re-encrypt) is deferred to #13633.

## Research Insights

### Premise Validation

- **Still open:** #13620, #8620, #6167, #13199, #12931, #7992, #13350 and #13365, checked with `gh issue view`. The collision pre-check for #13620 found no open PR.
- **Re-verified against the IaC in the brainstorm:**
  - the token in `user_data` (`cloud-init-git-data.yml:194-201`);
  - `random_password.git_data_luks` in R2 state (`git-data-luks.tf:36`);
  - the token never expires and inherits all of `prd`;
  - a 15-minute refetch by `git-data-luks-reopen.timer`.
- **Stale or wrong premises found:**
  1. The reporter unit does read the key. `git-data-luks-reopen-failure.service` `ExecStart` passes `--only-secrets GIT_DATA_LUKS_KEY`. Slice B drops that read.
  2. Spec FR1 ("KEK never exported"), FR2 (server ID as an authenticator) and FR5 (a ticket in `user_data`) were wrong. They are amended on this branch: deploy custody equals KEK custody, the server ID is dropped, and the ticket is replaced by a signed window.
  3. The web-platform root pins `cloudflare ~> 4.0` (4.52.7) and has no Workers resources. keyward gets its own root on v5.
  4. git-data has no `hcloud_primary_ip`, so its IP changes on every replace. Changing `public_net.ipv4` on an existing server is **not** ForceNew. The hcloud provider hard-powers-off the server to reassign the IP (terraform-architect, hcloud v1.63.0 `Update`). So the change must ride in the same plan as a replace.
  5. The git-data replace job runs under `infra-privileged` with no reviewer. No enrollment secret may ride in `user_data`.
  6. Provider facts, verified against cloudflare v5.30.0:
     - v5 has no `workers_dev`/preview attribute on `cloudflare_workers_script`; they are set via `cloudflare_workers_script_subdomain`.
     - `logtail_source` belongs to `BetterStackHQ/logtail`, and ADR-198 rules it out for ingest tokens until #13341.
     - v5 has no `max_retries`; it has `retries`, `min_backoff`, `max_backoff` and `rps`.
     - Before 5.30.0 the provider re-sent DO migrations on every apply.
  7. Any Pages Function can bind `KeywardDO` and call it with a forged `CF-Connecting-IP`. The IP pin is therefore defence in depth only. The Ed25519 signature checked **inside the DO** is the real gate. Pages:Edit belongs in the custody audit.

### Property List

<!-- lint-infra-ignore start: keyward custody design (ADR-341, CTO D2): these are threat-model properties and the attended-by-design deploy/unlock path, not operator runbook steps -->
- **P1:** Without the host's live cooperation, the volume can be unlocked only by (a) Hetzner and Cloudflare together, (b) Hetzner alone **once, detected and paged**, because `host.key` is on the root disk and Hetzner routes the pinned IP, or (c) the operator's offline recovery material. No secret store or state reader is enough.
- **P2:** The host unlocks unattended on every reboot, and a harmless event never needs the operator.
- **P3:** Every release pages the operator. Replays are refused, and clone evidence (a lower counter, or a valid signature from the wrong IP) is paged.
<!-- lint-infra-ignore end -->
- **P4:** One signed operator command, from a laptop or a phone key, stops all releases. Re-enabling them needs the laptop key.
- **P5:** Losing keyward, the Cloudflare account or the KEK does not lose the data, once the operator has acknowledged the recovery copy.
- **P6:** A change to keyward's deployed code, bindings or exposure is detected within about an hour.
- **P7:** Every failure path is visible in Sentry or Better Stack without SSH.

### Cut List

- `apply-keyward-infra.yml` (CI apply) → P2 convenience. **Cut** (D2): deploy custody equals KEK custody.
- `cron-terraform-drift.ts` coverage of keyward → P6. **Cut**: the hourly watcher (Guard 2) covers P6 sooner.
- `user_data` enrollment ticket (FR5) and server ID as an authenticator (FR2). **Cut** (D4): Hetzner can read and forge both.
- Admin bearer tokens. **Cut** (D3): admin actions are Ed25519-signed.
- `@sentry/cloudflare` and a bundler. **Cut**: a raw envelope `fetch` covers P7.
- **v2 cuts** (C1–C3; both review panels fired, so delete was preferred over fix):
  - Rotating credential, epoch and `/v1/confirm`; heartbeat endpoint and `keyward-heartbeat` timer; the concurrent-boot refusal; the host-request timestamp; the rate limit; **every automatic self-lock**. Each one only stops a second release of a static passphrase, and each produced false locks of the real host (a lost response, a crash between counter persist and send, a curl retry, a fast reboot, boot before NTP, a reboot loop). P3 detection is kept through per-release paging.
<!-- lint-infra-ignore start: keyward custody design (ADR-341, CTO D2): these are threat-model properties and the attended-by-design deploy/unlock path, not operator runbook steps -->
  - The R2 escrow bucket, `/v1/escrow`, `escrow-get` and `recovery-import`. An escrow on Cloudflare cannot satisfy P5 if the Cloudflare account is lost. age(R) is about 250 bytes and lives in the DO until the operator acknowledges an offline copy. Header backup belongs with git-data backup (#13350).
<!-- lint-infra-ignore end -->
  - The Better Stack sink and its provider. Sentry pages, and a silent Sentry is caught by `telemetry_failures` → `/health` degraded.
  - The committed `DEPLOYED_SHA256`. The watcher computes the expected hash from `main` at runtime.
- Phase 3 online re-encrypt → **deferred** to #13633, blocked on #13350.

### CTO rulings (binding; supersessions dated)

| # | Ruling | Status |
|---|---|---|
| D1 | Separate root `apps/keyward/infra`, R2 backend, cloudflare **v5**, Soleur account, `keyward.soleur.ai`, workers.dev and previews off. A **custody audit** before every deploy covers every token *and account member/role* that holds, or can mint, Workers Scripts:Edit; it also covers Pages:Edit and zone Workers Routes/DNS edit. Anything other than the attended deploy token gets narrowed, or the deploy waits; if that cannot be done, a dedicated account (operator decision). | Stands; members audit added 2026-12-06 (C6) and Pages added (IaC review) |
| D2 | keyward Terraform is applied only from the operator's machine, attended. The deploy token is never stored in Doppler or GitHub. CI holds a read-only token. | Stands |
| D3 | Admin messages are signed over `{action, label, nonce, not_after ≤ 10 min}`, with nonces stored and replays refused. The admin key is separate from the age identity. | Stands; a lock-only second key added 2026-12-06 (C5) |
| D4 | Operator-signed enrollment window. | **Amended 2026-12-06 (C2, C4):** a single `expect_kek: bool` replaces `replace`/`new_kek`. The prd window carries `pinned_ipv4`, stored in DO state, never as a binding. |
| D5 | Timestamp ±120 s, counter, rotating credential, self-lock on clone evidence, rate limit. | **Superseded 2026-12-06 (C1):** host auth is the signature plus a gap-tolerant strictly increasing counter (idempotent replay of the *last* accepted counter only) plus the pinned IPv4. There is no automatic lock, no timestamp, no credential and no rate limit. Clone evidence is refused and paged. |
| D6 | Passphrase = HMAC-SHA256(KEK, `keyward/v1/passphrase\|<label>\|<kek_version>`). KEKs are created only by an explicit window. | Stands (`kek_version` = 1; rotation deferred until needed) |
| D7 | R killed and re-escrowed after `recovery-import`; header re-escrow. | **Superseded 2026-12-06 (C3):** `recovery-import` and the header escrow are removed. "Kill R after any exposure" now applies to break-glass, which carries R in `user_data`. |
| D8 | The slices stand. Phase 3 is filed (#13633). Class R read of R2 state versioning before slice C. | Stands |
| D9 | Audit row written before the passphrase is returned (fail closed). Telemetry via `ctx.waitUntil`. `telemetry_failures` → `/health`. A `sentry_alert` pages. | Stands (Better Stack sink dropped, C3) |
| C6 | Act 1 runs **post-merge**. The watcher's expected hash is computed from `main` at runtime through the GitHub App. A `keyward-admin deploy` wrapper. | New |
| C7 | `git_data_host_replace` refuses unless `GET /v1/window-open?label=prd` returns `true` (a boolean only, prd only). | New |
| C8 | Suites registered in `scripts/test-all.sh` and `ci.yml`. The cron is registered in all four Inngest registries. Crash tests are added to Guard 1. | New |

### Implementation facts

- **Durable Objects:**
  - SQLite DOs run on Workers Free. $5/month Paid is pre-approved if ever needed.
  - `env.KEYWARD.jurisdiction("eu").idFromName(name)` pins compute and storage to the EU. The DO ID is logged outside the jurisdiction.
  - Cloudflare-managed at-rest encryption, with no customer key.
- **Web Crypto:**
  - Ed25519 sign and verify, HMAC and HKDF are supported.
  - A `CryptoKey` cannot be persisted, so the KEK is stored as raw bytes and imported non-extractable on each request.
  - Use SPKI/JWK for public keys.
- **Terraform (cloudflare v5.30.0, terraform-architect):**
  - Pin `~> 5.30`. 5.30.0 shipped 2026-12-04, so the repo's ≥7-day dependency age rule is met from 2026-12-11. Work before that date records an exception in the PR.
  - DO binding: `{ type = "durable_object_namespace", name, class_name }`; migrations: `{ new_tag, new_sqlite_classes }`.
  - Multi-file Worker: `main_module`, `content_file` with `content_sha256`, plus `files = { … content_type = "application/javascript+module" }` (5.25 or later).
  - `cloudflare_workers_script_subdomain { enabled = false, previews_enabled = false }`, and `previews_enabled = false` on the custom domain.
  - The watcher token is `cloudflare_account_token` with the permission group from `data.cloudflare_account_api_token_permission_groups_list` (URL-encoded `Workers%20Scripts%20Read`) and an `expires_on`. It is minted through a separate provider alias `cloudflare.minter`, whose short-lived token holds Account API Tokens:Write and is revoked after the create, so the long-lived deploy token is **not** a token-minter.
- **hcloud v1.63.0:**
  - `hcloud_primary_ip { type = "ipv4", location = var.location, auto_delete = false, delete_protection = true }`. Use `location`, not `datacenter`, which Hetzner dropped on 2026-07-01.
  - The IP is bound to one location, so relocating the host means a new IP and a new prd window.
- **cryptsetup 2.7 and age 1.1.1:**
  - `luksAddKey --key-file=<existing> --new-keyfile=-` with `printf %s`.
  - `luksRemoveKey` removes the slot that matches a given passphrase, which is used to remove the Doppler slot without a slot map.
  - `--test-passphrase --key-slot N` probes a slot without activating the volume.
  - age X25519 recipient; post-quantum is a later upgrade.
- **Learnings applied:**
  - the default-errno bucket (never branch to a destructive step on a non-zero probe);
  - escrow suite stubbed (argon2id needs the OOM shield and the real `systemd-run`);
  - systemd claims (measure on a transient unit);
  - existence assertion (cloud-final has no `$HOME`; assert after create);
  - base64gzip (user_data budget);
  - cloudflare v4/v5 (validate early);
  - tfplan fixture redaction;
  - volume monitor (verify the data path).

## Problem Statement

The key to every customer repository on git-data can be recovered from four places, none of which need the running host:

- `user_data`, which the Hetzner metadata endpoint serves;
- the root disk;
- Terraform state on R2;
- Doppler, through a read token that never expires and reads all of `prd`.

So Hetzner, an order served on Hetzner, anyone who can read the state, or anyone who compromises Doppler can unlock the volume. Tang/clevis closes only the disk path. Tang has no client authentication, every possible tang host is on Hetzner, and Hetzner has no vTPM, Secure Boot or instance identity.

## Proposed Solution

### Protocol (v2)

**Request format.** Every request is `POST https://keyward.soleur.ai/v1/...` with a JSON body and a `sig` header. The signature is base64 Ed25519 over these canonical bytes:

```
keyward/v1\n<METHOD>\n<PATH>\n<label>\n<counter_or_nonce>\n<sha256_hex(body)>
```

Canonicalization is defined once, in `crypto.js`. `keyward-admin.ts` imports it, and the shell client mirrors it, with a cross-language fixture checking that the two agree.

**State.**

- **`_control` DO** (`jurisdiction("eu").idFromName("_control")`):
  - `global_lock: {at, by_key, reason} | null`;
  - `labels: [..]`, the registry;
  - `used_nonces`, pruned by TTL;
  - `telemetry_failures: {count, last_at}`.
- **Label DO** (`idFromName(label)`):
  - `kek` (32 bytes) and `kek_version`;
  - `host_pub`;
  - `pinned_ipv4`, null for the rehearsal label;
  - `last_counter`, `last_body_sha`, `last_response`, kept for idempotent replay;
  - `recovery: {age_ciphertext, r_sha256, acked_at}`;
  - `window: {not_after, expect_kek, pinned_ipv4, nonce} | null`;
  - `release_log`, a ring of 64 entries.

**Compiled config.** `apps/keyward/worker/src/config.js` holds the admin public keys (full and lock-only) and the Sentry DSN. It is a module, not a binding, so it falls under the watcher's content hash. The only binding is the DO namespace (C2).

**Release check order.** A request with no signature, or a signature that does not verify, **mutates no state**. This order is Guard 1's chokepoint.

1. Body size and shape.
2. Load the label DO.
3. Verify the signature against `host_pub`. Failure → 401 and an alert on repeats.
4. IPv4 pin. A mismatch → refuse with `reason=ip`, paged as `clone_evidence`, no lock.
5. Counter:
   - equal to `last_counter` with the same body hash → return `last_response` (idempotent replay);
   - lower, or equal with a different body → refuse with `reason=counter`, paged as `clone_evidence`;
   - higher (gaps allowed) → continue.
6. Read `_control.global_lock`. If `_control` is unreachable, **fail closed** with `reason=control_unreachable`; the host retries.
7. Write the audit row, `last_counter` and `last_response` in **one** storage transaction (D9), then return `{passphrase}`. A failed write returns no passphrase.

**Host endpoints.**

1. **`/v1/enroll`** — body `{label, host_pub, counter: 0, age_r, r_sha256, boot_id}`.
   - Accepted only within an open window, from `window.pinned_ipv4` (prd), and signed by `host_pub` itself.
   - `expect_kek:false` requires that no KEK exists and creates one; `expect_kek:true` requires an existing KEK.
   - Resets `host_pub`, `last_*` and the counter, and stores `recovery` with `acked_at = null`, all inside the window's transaction.
   - Consumes the window and pages the operator.
   - Requests signed by the replaced key are then refused and alerted, but never lock anything.
2. **`/v1/release`** — body `{label, counter, boot_id}`, checked in the order above.

**Admin endpoints.** All are operator-signed with a nonce and `not_after` (D3), and all page the operator.

| Endpoint | What it does | Key |
|---|---|---|
| `window` | Opens an enrollment window: `expect_kek`, `pinned_ipv4`, `not_after ≤ 30 min` | full key |
| `lock` | Sets the global lock | full **or lock-only** key |
| `arm` | Clears the global lock | full key only |
| `status` | Redacted state per label: has-KEK, host key fingerprint, last counter, recovery acknowledged or not, `age_r` (returned only while unacknowledged), last 10 releases; plus the global lock and `telemetry_failures` | full key |
| `ack-recovery` | Accepts `{r_sha256}` after the CLI has decrypted `age_r` locally and checked the hash. Sets `acked_at` and deletes `age_ciphertext` from the DO | full key |

**Public endpoints.**

- `GET /health` returns `{"status":"ok"}`, or `"degraded"` when `_control.telemetry_failures` holds a failure from the last hour.
- `GET /v1/window-open?label=prd` returns `{"open": true|false}` and nothing else (C7).

**Telemetry.** Sentry envelopes are sent through `ctx.waitUntil` with `tags.component=keyward`:

- **Warning:** `event=release` (paged), and `event=enroll` / `event=admin`.
- **Error:** `event=refusal` (with its reason), `event=clone_evidence`, `event=control_unreachable`.

A failed send increments `_control.telemetry_failures`. Workers Logs is on, with `invocation_logs = false` so request bodies are never logged.

### Host side (slice B)

1. **Birth — `keyward-enroll.service`.** A oneshot, ordered after `luks_open`, which still uses Doppler in phase 1. It:
   1. probes before every write, so it is idempotent;
   2. generates `/var/lib/keyward/host.key` (Ed25519, 0600) if it is absent;
   3. generates R (32 bytes from `/dev/urandom`), computes `age -r <recipient>` and `sha256(R)`, and keeps them in tmpfs;
   4. calls `enroll`. While no window is open it retries until a bounded deadline (window expiry plus 30 min, then a Sentry error with `reason=no_window`);
   5. calls `release` to get P;
   6. adds P only if no slot already opens with P, and adds R only if no slot opens with R. Each is checked with `--test-passphrase --key-slot` for every active slot;
   7. verifies P and R each open a slot, then removes any other slot that is neither P, R nor the Doppler key. These are prior R slots, killed only after the new R is verified;
   8. emits `keyward_bind_ok`, then wipes P and R from tmpfs.

   `age_r` reaches keyward **before** `luksAddKey R`, so R is never in a keyslot without an escrowed copy.
2. **Reopen.** `git-data-luks-reopen.sh` fetches a key **only when the mapper is closed**.
   - **Client.** `keyward-client release` serializes with `flock` on `/var/lib/keyward/counter`. It increments the counter and fsyncs **before** sending, and it never re-signs a retry: a retry resends the same signed body, which is what makes idempotent replay apply.
   - **Retries.** Non-terminal failures (unreachable, 5xx, `control_unreachable`) are retried with capped backoff, without limit. Terminal refusals (`locked`, `counter`, `ip`) are not retried.
   - **Fallback.** In phase 1 only, keyward failure falls back to Doppler.
   - **Telemetry.** Emits `unlock_path=keyward|doppler` and the reason.
   - **Ordering.** Not ordered after time sync, because v2 has no timestamp.
3. **Reporter unit.** It stops reading `GIT_DATA_LUKS_KEY`, so the passphrase only ever lives inside the reopen process.
4. **Replace gate (C7).** The `git_data_host_replace` job refuses unless `window-open?label=prd` is true, and the rung-2 rehearsal waits for the rehearsal window. Both are operator-attended, because only the operator can open windows.
5. **App unavailability message (CPO condition).** When git-data is unavailable, the web app shows a "temporarily unavailable — the operator has been alerted" state, not a generic error. It needs a `.pen` wireframe first (`wg-ui-feature-requires-pen-wireframe`) and a ready-to-send tester message template.

### Break-glass (keyward or KEK lost)

1. The operator takes R from the password manager. R is stored as one line of standard base64 of the 32 raw bytes (work-time decision, #13620: `ack-recovery` prints it that way and acknowledges only after the operator pastes it back and its hash matches); it is decoded to a 32-byte key file before use.
2. A one-shot rung-2 replace runs with `user_data` carrying R, tagged `break-glass`. The reopen opens the volume with R.
3. A fresh `expect_kek:false` window opens. On Cloudflare loss, that means a new keyward deploy first.
4. The host binds a new P and a new R and kills the old R slot, which Hetzner saw in `user_data`. The operator then acknowledges the new R.

The slice-B rehearsal runs this end to end, using an age identity **restored from the password manager**, and opens the rehearsal volume with the **saved base64 R decoded to `--key-file`**, not with a fresh decryption of `age_r`.

### Slice C (removal)

**Gates (CPO and CTO):** all of the following must hold.

- At least 14 days on the dual path with zero false refusals.
- At least 3 reboots that unlocked via `unlock_path=keyward`.
- `ack-recovery` done for prd.
- The break-glass rehearsal passed.
- The R2 state-versioning Class R read is done.

**Acts.** Each one is `Operator-authorizes:`. They ship as a one-shot unit through the replace route, with no SSH:

1. `luksRemoveKey` with the Doppler passphrase, which kills the Doppler slot, then a read-back emit that only P and R remain.
2. Delete `GIT_DATA_LUKS_KEY` and the git-data Doppler service token.
3. `terraform state rm random_password.git_data_luks`, then remove the resource.
4. Drop the Doppler fallback and the env file.
5. Update the legal and privacy text per volume (CLO), and close #6167 if it is resolved.

## Technical Approach

### Architecture

```
git-data (Hetzner, primary IPv4) ──TLS──▶ keyward.soleur.ai (CF Worker, config.js compiled in)
   keyward-client (sh+openssl+curl, flock counter)  ├─ _control DO (global lock, registry, nonces, telemetry_failures)
   keyward-enroll.service / reopen.sh               └─ label DO ×N (KEK, host_pub, counter, age(R) until acked)
operator laptop ──signed admin──▶ (full key)         ─▶ Sentry envelope (component=keyward)
operator phone/HW key ──signed lock──▶ (lock-only)
Inngest cron-keyward-deploy-watch ──CF read token──▶ CF script content + settings
                                  ──GitHub App────▶ apps/keyward/worker/src @ main  ⇒ expected hash
```

### Implementation Phases

#### Slice A — keyward service, dark (this PR; deploy is post-merge)

1. **ADR-341** (provisional ordinal; re-check against `origin/main` before merge): "Off-provider authenticated key release for git-data LUKS". It records:
   - the tang rejection and the adversary matrix;
   - that deploy custody equals KEK custody;
   - **detect, not prevent**: Hetzner alone gets one paged release;
   - why there is no automatic lock (a static P);
   - that the age identity is stored offline, separately from the admin key, with the admin keys on the operator's laptop plus a password manager, and the lock-only key on a phone or hardware key;
   - the break-glass procedure;
   - the steady-state replace procedure (a window is required);
   - the phase 3 deferral to #13633.

   **C4:** add the `keyward` system with edges from git-data, the operator, Sentry, the Inngest watcher, the CF API and GitHub.
2. **Worker** (`apps/keyward/worker/src/`, ES modules, no dependencies):
   - `index.js`: routing, size caps, IP;
   - `control-do.js`;
   - `label-do.js`: the transaction and audit-before-return;
   - `policy.js`: pure;
   - `crypto.js`;
   - `telemetry.js`;
   - `config.js`.

   Tests run under `bun test` with an in-memory storage fake.
3. **Terraform root** `apps/keyward/infra/`:
   - backend, `cloudflare ~> 5.30` (default alias plus `cloudflare.minter`), and `retries`/`min_backoff`/`max_backoff` carried over;
   - `cloudflare_workers_script.keyward` (multi-file, DO binding only, the migration, observability with `invocation_logs = false`);
   - `cloudflare_workers_script_subdomain` (disabled);
   - `cloudflare_workers_custom_domain` (`previews_enabled = false`);
   - `cloudflare_account_token.keyward_watch` via `cloudflare.minter`, with `expires_on` 365 days out and the rotation noted in the README;
   - `doppler_secret.keyward_watch_cf_token` in `prd`;
   - `main.test.sh` (validate plus Guard 3).
4. **Operator CLI** `apps/keyward/bin/keyward-admin.ts` (bun, imports `crypto.js`):
   - **Key and safety handling.** Key paths come from env and default to `~/.config/keyward/`. The CLI refuses key files that are group- or world-readable. It never prints secrets.
   - **Commands:**
     - `keygen`
     - `window`
     - `lock` (accepts `--lock-key`)
     - `arm`
     - `status`
     - `ack-recovery`: decrypts `age_r` with the age identity piped from the password manager, checks `r_sha256`, prints R once as base64 (32 raw bytes), and acknowledges only after the operator pastes it back and its hash matches (work-time change, #13620).
     - `deploy`:
       1. custody audit;
       2. verify the deploy token is the token in use (account-scoped verify endpoint, to be checked at work time);
       3. `doppler run -c prd_terraform --preserve-env` for backend and doppler credentials;
       4. the deploy token read from `~/.config/keyward/deploy-token` into `KEYWARD_CF_DEPLOY_TOKEN`, a name absent from Doppler, which the provider reads explicitly;
       5. `terraform plan -out`, redacted show, `apply <planfile>`;
       6. smoke test.

       Only one operator may apply at a time, because the R2 backend has no lockfile.
5. **Custody audit** `apps/keyward/bin/keyward-custody-audit.sh`. Read-only. It covers account and user API tokens with their permission groups, plus account members and roles. It flags Workers Scripts:Edit, API Tokens:Edit, Pages:Edit and zone Workers Routes/DNS edit held by anything other than the named deploy token. Exit code is non-zero on any flag.
6. **Observability (CI-applied roots):**
   - `betteruptime_monitor.keyward_health` in `uptime-alerts.tf`;
   - `sentry_alert.keyward_release` (pages on `component=keyward` plus `event=release|enroll|admin`) and `sentry_alert.keyward_refusal_or_watch` (`event=refusal|clone_evidence|control_unreachable|deploy_mismatch|watch_blind`) in `sentry/issue-alerts.tf`.
7. **Deploy watcher** `cron-keyward-deploy-watch` (Inngest, hourly):
   - Fetches the deployed script content and settings with the read-only token, and computes `H(deployed) = sha256 over sorted (module name, sha256(bytes))`.
   - Fetches `apps/keyward/worker/src/*` at `main` HEAD through the GitHub App and computes the same hash.
   - Asserts four things: the hashes match; the binding set is exactly `{KEYWARD: durable_object_namespace}`; the workers.dev subdomain is disabled; the custom domain is the only route.
   - Raises one Sentry error per failure, tagged `component=keyward`, `event=deploy_mismatch|watch_blind`, with a fingerprint per cause. There is no cross-run state.
   - Between a merge and the attended apply, the expected mismatch groups into one issue, which the apply resolves.
   - Registered in `app/api/inngest/route.ts`, `server/inngest/cron-manifest.ts`, `execution-placement.ts` and `routine-metadata.ts` (`manualTrigger: "allowed"`).
   - **Verify at work time** that the content API returns module bytes identical to the uploaded files. If not, hash the API's normalized form on both sides.
8. **CI registration:** add `apps/keyward/worker` (bun) and `apps/keyward/infra/main.test.sh` to `scripts/test-all.sh` and `ci.yml`. Check the lockfile gate against a dependency-free `package.json`.
9. **Ledger, spec and expenses:**
   - `encryption-posture-ledger.json`: 1 store and 5 connections;
   - spec amendments, already made;
   - `expenses.md`: Workers Free and DO at $0 (Paid $5/month pre-approved), plus the primary IPv4 line for slice B.
10. **#13350 comment:** git-data's LUKS header backup now belongs to the backup work.

**Post-merge, act 1** (attended; needs the operator's typed go). Precondition: the merged alerts, monitor and watcher are applied and deployed.

1. `keyward-admin keygen` (full key, lock-only key, age identity), with the backups confirmed by the operator.
2. Mint the short-lived minter token and run `keyward-admin deploy`, then revoke the minter.
3. Smoke test:
   - `curl -s https://keyward.soleur.ai/health` returns ok;
   - the same check passes from a Hetzner IP (WAF/bot check);
   - an unsigned admin call returns 401;
   - a signed `status` shows no labels;
   - `lock --lock-key` then `arm` round-trips.
4. Confirm the watcher's next run is green.

A headless session files an `action-required` issue instead of performing act 1.

#### Slice B — host client, dual path, gate, unavailability message (next PR, Ref #13620)

**Files:**

- `apps/web-platform/infra/keyward-client.sh` (+ `.test.sh`, with crash tests: a kill between fsync and send, a retry with the same counter, concurrent flock, a lost response) and `keyward-enroll.service`.
- Edits:
  - `cloud-init-git-data.yml`: install, recipient, enroll unit, `user_data` budget check;
  - `git-data.tf`: `hcloud_primary_ip.git_data_v4` plus `public_net.ipv4`;
  - `git-data-luks-reopen.{sh,service}`;
  - `git-data-luks-reopen-failure.service`: no key read;
  - `git-data-luks-reopen.test.sh` (U17, S12) and `git-data-luks.test.sh`.
- A test asserting the `public_net` edit appears only in a plan that also replaces `hcloud_server.git_data`, never `-target` alone.
- Workflow: the `git_data_host_replace` window gate, and the rung-2 rehearsal attended-window step.
- Sentry stage filters, the ledger key-chain step, the app unavailability state plus its `.pen` wireframe, and the tester template.

**Acts** (each needs the operator's typed go):

1. **Rung-2 rehearsal.**
   - enroll, bind, reboot, `unlock_path=keyward`;
   - an idempotent re-run of enroll;
   - break-glass end to end, with the age identity restored from the password manager;
   - measure the replace-to-enroll latency against the 30-minute window.
2. **Primary IP.** Create it through the CI `-target` allow-list (no server change).
3. **prd window** (`expect_kek:false`, `pinned_ipv4`), then the git-data replace.
4. **Verification reboot.**
5. **`ack-recovery` for prd.**

**Slice B revert path** (documented in the runbook): `state rm`, then delete the primary IP (delete protection off first).

#### Slice C — removal (final PR, Closes #13620)

As in Proposed Solution.

## Alternative Approaches Considered

| Approach | Why rejected |
|---|---|
| Tang/clevis on the Hetzner network (the issue's proposal) | No client authentication, and every tang host is on Hetzner. |
| Tang 2-of-n across providers (the CLO's preference) | The internet-facing node is either open or allowlisted by IP, and Hetzner controls the host IP. No audit trail and no kill switch. |
| Push the key by hand after each boot | Leaves the store offline until the founder acts (CPO). Kept only as break-glass, through R. |
| Hetzner vTPM or Secure Boot | Not offered. |
| Narrow the Doppler token only (#6167) | Does not fix custody. Superseded by slice C. |
| Dedicated Cloudflare account | Loses the `soleur.ai` custom domain and collides with #13199. Fallback if the custody audit fails. |
| CI-applied keyward | D2. |
| v1 clone-prevention machinery (credential, heartbeat, rate limit, auto-lock) | C1. It only blocks a second release of a static P, and it false-locks the real host. |
| Cloudflare-hosted escrow plus `recovery-import` | C3. It cannot satisfy P5 if the Cloudflare account is lost. |

## User-Brand Impact

<!-- lint-infra-ignore start: keyward custody design (ADR-341, CTO D2): these are threat-model properties and the attended-by-design deploy/unlock path, not operator runbook steps -->
- **If this lands broken, the user experiences:** git-data fails to unlock after a reboot or replace. Every session, clone and push fails closed, and the app shows a "temporarily unavailable, operator alerted" message (slice B). This lasts until keyward recovers, since non-terminal failures are retried indefinitely, or until the operator acts: an arm, a window, or break-glass. In slice B the Doppler fallback bounds the unavailability; after slice C, R is the bound.
<!-- lint-infra-ignore end -->
- **If this leaks, the user's data is exposed via:**
  - a keyward deploy (any credential that can edit the Worker or mint a token that can, or a Pages Function binding the DO, which still needs the host signature) reading the KEK, combined with a Hetzner-side copy of the volume;
  - Hetzner alone, once, paged;
  - the offline age identity combined with `age_r` (while it is unacknowledged, in the DO) and a volume copy;
  - before slice C, today's four custody points.
- **Brand-survival threshold:** `single-user incident`.
- **Threshold decision (challengeable):** one exposed repository is one customer's whole codebase. With two alpha testers, a single breach ends the brand.

Artifact and vector pairs:

| Artifact | Vector |
|---|---|
| `git-data-luks-reopen.service` unlock path | unavailability; sessions fail closed |
| The keyward Worker's deploy custody | KEK exfiltration, which exposes every repository |
| The label DO's `age_r` while unacknowledged, plus the operator's age identity | offline unlock of every repository |
| `hcloud_server.git_data.user_data` | the Doppler token until slice C; R during a break-glass until its slot is killed |
| R2 Terraform state | `random_password`, plus old state versions until #13633 |
| The web app's git-data-unavailable state | a misleading or alarming message (the copy is reviewed in slice B) |

## Observability

```yaml
liveness_signal:
  what: "Better Stack uptime monitor betteruptime_monitor.keyward_health on https://keyward.soleur.ai/health (keyword status ok); host side (slice B): keyward-enroll.service and reopen outcomes emitted via git-data-emit"
  cadence: "180s monitor; per reopen and per enroll on the host"
  alert_target: "Better Stack on-call (operator email) for the monitor; Sentry issue alerts (paging) for keyward events"
  configured_in: "apps/web-platform/infra/uptime-alerts.tf; apps/web-platform/infra/sentry/issue-alerts.tf; apps/keyward/worker/src/telemetry.js"

error_reporting:
  destination: "Sentry web-platform project; DSN compiled into apps/keyward/worker/src/config.js; tag component=keyward"
  fail_loud: "every release = Sentry warning event=release paged by sentry_alert.keyward_release; every refusal / clone_evidence / control_unreachable / deploy_mismatch / watch_blind = Sentry error paged by sentry_alert.keyward_refusal_or_watch; /health returns status degraded when a telemetry send failed in the last hour; host emits unlock_path=doppler with the keyward reason"

failure_modes:
  - mode: "keyward unreachable or 5xx"
    detection: "uptime monitor on /health; host emits unlock_path=doppler reason=unreachable (slice B)"
    alert_route: "Better Stack on-call; Sentry"
  - mode: "release from a clone (lower counter or valid signature from the wrong IP)"
    detection: "policy.js refusal emits event=clone_evidence"
    alert_route: "sentry_alert.keyward_refusal_or_watch pages the operator, who runs keyward-admin lock"
  - mode: "a successful release the operator did not expect (Hetzner-alone clone)"
    detection: "every release emits event=release with boot_id and source IP"
    alert_route: "sentry_alert.keyward_release pages the operator"
  - mode: "keyward code, bindings or exposure changed outside the attended apply"
    detection: "cron-keyward-deploy-watch hash/binding/subdomain/route mismatch"
    alert_route: "sentry_alert.keyward_refusal_or_watch (event=deploy_mismatch)"
  - mode: "watcher cannot read Cloudflare or GitHub"
    detection: "cron-keyward-deploy-watch emits event=watch_blind on every failing run"
    alert_route: "sentry_alert.keyward_refusal_or_watch"
  - mode: "Sentry ingest down (releases would go unpaged)"
    detection: "telemetry_failures in _control makes /health degraded"
    alert_route: "uptime monitor keyword miss pages Better Stack on-call"
  - mode: "_control DO unreachable"
    detection: "release fails closed with event=control_unreachable; host retries"
    alert_route: "Sentry"

logs:
  where: "Workers Logs (observability on, invocation_logs off); Sentry; DO release_log ring (64 entries, via keyward-admin status); host journal plus git-data-emit to Better Stack (slice B)"
  retention: "Workers Logs 7 days; Sentry per plan; DO ring until overwritten"

discoverability_test:
  command: "curl -s https://keyward.soleur.ai/health"
  expected_output: "\"status\":\"ok\""
```

## Encryption Posture

```yaml
at_rest:
  - store: cloudflare_workers_script.keyward / KeywardControl + KeywardLabel DOs (SQLite storage, jurisdiction eu)
    mechanism: "provider-managed:Cloudflare Durable Objects data security"
    evidence: "Cloudflare Durable Objects data security — https://developers.cloudflare.com/durable-objects/reference/data-security/ — retrieved_on 2026-12-06; the recovery secret R is held only as age (X25519) ciphertext to the operator recipient, deleted on ack-recovery (apps/keyward/worker/src/label-do.js)"
    defends_against: "a seized or retired Cloudflare disk holding DO storage; a reader of DO storage alone learns R only with the operator's offline age identity"
    does_not_defend: "anyone who can deploy code to the keyward script (it can read the KEK); Cloudflare itself; a stolen full admin key (can open windows and arm, cannot read the KEK)"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable:Cloudflare exposes no at-rest attestation API for DO storage"
in_transit:
  - connection: "git-data host -> keyward.soleur.ai"
    enforced_at: "apps/web-platform/infra/keyward-client.sh (slice B): curl --proto =https --tlsv1.2 -4, default CA verification"
    tls: "HTTPS, TLS >= 1.2"
    cert_verification: on
    does_not_defend: "Cloudflare terminating TLS (it sees the passphrase in plaintext at the edge)"
    disclosed_as: not-publicly-claimed
  - connection: "operator machine -> keyward.soleur.ai"
    enforced_at: "apps/keyward/bin/keyward-admin.ts: fetch to an https:// URL, refuses non-https"
    tls: "HTTPS, TLS >= 1.2"
    cert_verification: on
    does_not_defend: "a compromised operator machine"
    disclosed_as: not-publicly-claimed
  - connection: "keyward Worker -> Sentry ingest"
    enforced_at: "apps/keyward/worker/src/telemetry.js: fetch to the https:// DSN host only"
    tls: "HTTPS, TLS >= 1.2"
    cert_verification: on
    does_not_defend: "Sentry itself; payloads carry no passphrase, KEK, R or age ciphertext (Guard 1 mutation 5)"
    disclosed_as: not-publicly-claimed
  - connection: "Inngest cron-keyward-deploy-watch -> api.cloudflare.com"
    enforced_at: "apps/web-platform/server/inngest/functions/cron-keyward-deploy-watch.ts: fetch to https://api.cloudflare.com"
    tls: "HTTPS, TLS >= 1.2"
    cert_verification: on
    does_not_defend: "a leaked read-only token (it can read script code, which holds no secret)"
    disclosed_as: not-publicly-claimed
  - connection: "Inngest cron-keyward-deploy-watch -> api.github.com"
    enforced_at: "apps/web-platform/server/inngest/functions/cron-keyward-deploy-watch.ts: GitHub App client over https"
    tls: "HTTPS, TLS >= 1.2"
    cert_verification: on
    does_not_defend: "a compromise of main itself (the expected hash follows main; review gates main)"
    disclosed_as: not-publicly-claimed
```

## Task Design

```yaml
tasks:
  - task: cron-keyward-deploy-watch
    trigger: "Inngest cron, hourly (0 * * * *)"
    services: "reads Cloudflare Workers script content and settings (read-only token KEYWARD_WATCH_CF_TOKEN from Doppler prd) and apps/keyward/worker/src at main HEAD via the GitHub App; writes Sentry only"
    next: "nothing (Sentry alert pages the operator)"
    human_reentry: "operator re-runs via soleur:trigger-cron (manualTrigger allowed in routine-metadata.ts) after an attended apply; disabling = remove the registration from the four Inngest registries"
    dedupe: "Sentry fingerprint per cause (keyward-deploy-mismatch:<deployed_hash>, keyward-watch-blind:<source>) groups repeats into one issue; the verdict is a pure function of (deployed state, main HEAD), so a rerun re-derives it with no stored state"
    source_dedupe: "not a ticket source"
```

## Guard Contract

### Guard 1 — keyward release policy

**Property.** keyward returns a passphrase only when all of these hold:

- the request is signed by the enrolled host key and comes from the pinned IPv4 (prd);
- its counter is higher than the last accepted one, or is an exact replay of the last accepted request, which gets the cached response;
- `_control` was readable and not locked;
- the audit row, together with the new counter, has been durably written in one transaction.

An unauthenticated request mutates no state.

**Assembly.** Every route that can reach `derivePassphrase()`.

- The sole chokepoint is `policy.decideRelease()` in `apps/keyward/worker/src/policy.js`, called only from `label-do.js` `release()`.
- A static test asserts that `derivePassphrase` has exactly one call site, and that no route other than `/v1/release` returns KEK-derived bytes.
- Canonicalization lives in `crypto.js` `canonical()`. It is shared with `keyward-admin.ts` and mirrored in `keyward-client.sh` through `fixtures/canonical.json`.
- The client-side counter discipline (flock, fsync before send, never re-sign) lives in `keyward-client.sh` in slice B. It carries the crash tests named in C8.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Accept a counter equal to `last_counter` with a different body hash | RED (replay test) |
| 2 | `decideRelease` returns `allow` before evaluating any check (dispatch short-circuit) | RED (all-refusal table: every refusal case must refuse) |
| 3 | After a compliant `/v1/release`, add a second route `/v1/release2` that calls `derivePassphrase` directly | RED (single-call-site static test) |
| 4 | Reorder the fields in `canonical()` without updating the shell fixture | RED (cross-language fixture) |
| 5 | Include `passphrase` or `age_r` in the telemetry payload | RED (redaction test) |
| 6 | Return the passphrase when the transaction throws | RED (audit-before-return test) |
| 7 | Update `last_counter` before signature verification | RED (an unsigned request with a high counter leaves state unchanged) |
| 8 | Treat an unreachable `_control` as unlocked | RED (fail-closed test) |

### Guard 2 — deploy watcher

**Property.** Within one hourly run, a Sentry error is raised if any of these drifts from what `main` implies:

- the deployed keyward script's module hash;
- its binding set;
- its workers.dev exposure;
- its routes.

**Assembly.** The deployed state comes from two Cloudflare endpoints: script content, and script settings with the subdomain. The expected state comes from one source, `apps/keyward/worker/src/*` at `main` HEAD. Both sides go through one hash function, `keywardModuleHash()`, in a shared helper the test imports.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | The deployed module bytes differ from `main` | RED (Sentry `deploy_mismatch`) |
| 2 | Content returns zero modules, or the GitHub fetch returns zero files, and the function still reports ok | RED (empty on either side is `watch_blind`, never a match) |
| 3 | Module 1 matches and module 2 is altered | RED (hash over every module, sorted) |
| 4 | A second binding (`plain_text ADMIN_PUBKEY`) is added after the DO binding | RED (the binding set must be exactly one) |
| 5 | The workers.dev subdomain is enabled | RED |
| 6 | Any fetch fails | RED (Sentry `watch_blind` every run) |

### Guard 3 — KEK custody sentinel (IaC and code)

**Property.** The KEK and passphrases exist only inside label-DO storage and the release response:

- No Terraform input, output, binding or state attribute in `apps/keyward/infra` carries them.
- No Worker module other than `label-do.js` touches `kek`.
- Every DO ID is derived through `.jurisdiction("eu")`.

**Assembly.** The sentinel scans:

- every `variable`, `output`, `bindings` entry and `random_*` resource across all `*.tf` files under `apps/keyward/infra`, recursively;
- every `apps/keyward/worker/src/*.js` file for `kek` access and for `idFromName(` / `newUniqueId(` not preceded by `.jurisdiction("eu")`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `random_password "kek"` in a new `extra.tf` | RED |
| 2 | After the compliant DO binding, add a `secret_text` binding named `KEK` | RED (every binding is scanned) |
| 3 | The sentinel scans zero `.tf` files or zero `.js` files (path typo) and exits 0 | RED (floor: ≥ 1 of each) |
| 4 | `index.js` reads `storage.get("kek")` | RED |
| 5 | `control-do.js` calls `env.KEYWARD_LABEL.idFromName(x)` without `.jurisdiction("eu")` | RED |

## Infrastructure (IaC)

**New root: `apps/keyward/infra/`**

- **Backend:** R2 `soleur-terraform-state`, key `keyward/terraform.tfstate`, copied from `apps/web-platform/infra/main.tf`. `use_lockfile = false`, so only one operator may apply at a time; the README says so.
- **Providers:**
  - `cloudflare ~> 5.30`: the default alias reads `KEYWARD_CF_DEPLOY_TOKEN` via `api_token = var...`, which is passed from the local file by `keyward-admin deploy`. A `cloudflare.minter` alias takes a short-lived token used only to create or rotate `keyward_watch`.
  - `doppler`: writes `KEYWARD_WATCH_CF_TOKEN` to `prd`.
  - No Better Stack provider.
- **Resources:**
  - `cloudflare_workers_script.keyward`: `main_module = "index.js"`, `files` for the other modules, the DO binding, `migrations = { new_tag = "v1", new_sqlite_classes = ["KeywardControl", "KeywardLabel"] }`, and `observability = { enabled = true, logs = { invocation_logs = false } }`;
  - `cloudflare_workers_script_subdomain.keyward` (`enabled = false`, `previews_enabled = false`);
  - `cloudflare_workers_custom_domain.keyward` (`previews_enabled = false`);
  - `cloudflare_account_token.keyward_watch` (provider `cloudflare.minter`; Workers Scripts:Read on the account; `expires_on`);
  - `doppler_secret.keyward_watch_cf_token`.
- **What state holds:** the read-only CF token. **No** KEK, passphrase or ingest token (Guard 3).
- **Applying it:** attended only, through `keyward-admin deploy` (D2, C6). No CI workflow exists. The deploy token is never echoed, never committed and never pasted through `!`.
- **Deploy token lifecycle (README):**
  - the operator creates it once in the dashboard with exact permission groups: Workers Scripts:Edit, Workers Routes/Custom Domains:Edit on the zone, and DO;
  - it expires after 90 days;
  - a lost token is simply re-minted, with no backup;
  - the custody audit names it as the only allowed holder.

**Slice B, existing web-platform root:**

- `hcloud_primary_ip.git_data_v4`: `type = "ipv4"`, `location = var.location`, `auto_delete = false`, `delete_protection = true`, `lifecycle { prevent_destroy = true }`. It is created first through the CI `-target` allow-list.
- `hcloud_server.git_data.public_net { ipv4 = hcloud_primary_ip.git_data_v4.id }` lands **only** with the user_data change that replaces the host. A test asserts this, since an in-place change hard-powers-off prod git-data.
- After the replace, a private-NIC check runs (learning 2026-07-07).
- The primary IP's cost goes in `expenses.md`.

**Review:** terraform-architect reviewed this section (15 findings applied, cloudflare v5.30.0 and hcloud v1.63.0).

## Domain Review

- **Engineering (CTO):** brainstorm ruling, D1–D9, then the v2 re-ruling C1–C8, which supersedes D5 and D7 and amends D4. All binding.
- **Product (CPO):** *sign-off with conditions*. Here is how v2 handles each condition:
  1. **No false locks:** met. There is no automatic lock.
  2. **Crash tests:** Guard 1, plus the slice B client tests.
  3. **14-day observation period before slice C:** a slice C gate.
  4. **Self-clearing refusals retried:** the client retries non-terminal failures without limit.
  5. **Rate-limit unavailability:** no longer applies, because there is no rate limit.
  6. **Replace refuses without a window:** C7.
  7. **App unavailability message and tester template:** slice B.
- **Legal (CLO):**
  - Art. 34(3)(a) counts only after slice C.
  - Claims are made per volume, with no overclaim.
  - The `compliance-posture.md` `GIT_DATA_LUKS_KEY` row is fixed in slice C.
  - The DOs are in the EU jurisdiction.
- **GDPR gate:** keyward stores no personal data. It holds the KEK, host public keys, a server IPv4, counters and age ciphertext. Telemetry carries the label, event, reason, boot_id and server IP, with no repository path or user ID. Cloudflare is already a processor. `soleur:gdpr-gate` runs on the diff (lefthook) at work and at ship.
- **Marketing, Sales, Support:**
  - Support: the tester unavailability template (slice B).
  - Marketing: none.
  - Sales: none.
- **Finance and Operations:** the `expenses.md` lines.

## Open Code-Review Overlap

102 open `code-review` issues were checked against the planned files:

- **#11825** matches `issue-alerts.tf`. **Acknowledged:** it is unrelated to the new alert rows.
- **#7098** matches `apply-web-platform-infra.yml` and the rung-2 rehearsal (slice B). **Acknowledged:** new `run:` bodies use `set -euo pipefail`.

## Dependencies & Risks

| Risk | Mitigation |
|---|---|
| The custody audit finds a CI-held credential that can edit Workers, mint tokens or edit Pages | Narrow the credential. Otherwise move to a dedicated account, which needs its own domain (about $10/yr, beyond the $5/mo approval). That is an operator decision at act 1. |
| A Pages Function binds `KeywardDO` and forges the IP | The host signature, verified inside the DO, still gates every release. Pages:Edit is in the audit. |
| Hetzner alone (root disk plus routing) gets one release | Accepted and paged, and recorded in the ADR. The operator locks on any unexpected release. |
| Cloudflare sees P at its TLS edge and controls the DOs | Inherent to G4. Recorded in the ADR and the ledger. |
| A lower counter after a root-disk snapshot restore | The release is refused and the operator is paged. Re-enroll through a window, which is correct but is an unavailability window (CTO dissent C1). |
| The operator's laptop is lost | The admin keys are backed up in the password manager and the age identity is stored offline separately. A phone lock-only key still covers P4. |
| An expected watcher mismatch fires between merge and attended apply | It groups into one Sentry issue, and the apply resolves it (C6). |
| cloudflare 5.30.0 is younger than 7 days before 2026-12-11 | Wait, or record a dependency-age exception in the PR. |
| An in-place `public_net` change powers off prod | The slice B plan-shape test enforces that it only lands together with a replace. |
| argon2id probes run out of memory during bind | The OOM shield with the real `systemd-run` invocation, proven in the rehearsal. |
| Old R2 state versions still hold `random_password` | The Class R read before slice C; if found, #13633 becomes required. |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Research & brainstorm on a stronger and more secure  design for 13620" [brief] | Brainstorm doc, ADR-341, slices A–C | mapped |
| 2 | "a seized disk cannot be opened off-network" [issue #13620 title] | P1; slices B+C (keyward slot, Doppler slot removed) | mapped |
| 3 | "Plan it, $5/mo is fine (Recommended)" [brief] | This plan; `expenses.md` line (Workers Free, Paid pre-approved) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| keyward Worker + DOs + TF root (slice A) | asks 1–2 | asked |
| Operator CLI `keyward-admin.ts` (incl. `deploy`, lock-only key) | — | inferred — justification: the kill switch, windows and recovery acknowledgement (P4, P5, D3, D4) have no other signed control path; `deploy` is the only safe form of the attended apply under a non-interactive shell |
| Custody audit script | — | inferred — justification: CTO D1 safety gate; deploy custody equals KEK custody |
| Deploy watcher Inngest cron | — | inferred — justification: P6 enforcement contract (CTO missed-fork ruling, C6); without it a malicious deploy is invisible |
| Sentry alerts + uptime monitor | — | inferred — justification: `hr-observability-as-plan-quality-gate`; releases must page (P3) |
| CI registration edits | — | inferred — justification: `ci.yml` fails an unregistered `*.test.sh`; without registration Guards 1 and 3 never run |
| Encryption ledger rows | — | inferred — justification: `lint-encryption-posture.py` fails a new store without rows |
| Spec amendments | asks 1–2 | asked |
| ADR-341 + C4 edits | ask 1 | asked |
| `expenses.md` lines | ask 3 | asked |
| Slice B host client, enroll unit, primary IP, replace gate | ask 2 | asked |
| Slice B app unavailability message + tester template | — | inferred — justification: CPO sign-off condition 5 (`requires_cpo_signoff: true`) |
| Slice C removal | ask 2 | asked |
| Phase 3 issue #13633; #13350 comment | — | inferred — justification: `wg-when-deferring-a-capability-create-a`; CTO D8, C3 |

### Split Assessment

- **Subsystems touched (slice A):** 4: `apps/keyward`, `apps/web-platform` (infra alerts, Inngest), `scripts/` (test-all), `knowledge-base/`; plus `.github/workflows/ci.yml`.
- **Size (slice A):** about 32 planned files and about 1,100 changed lines (v2 cuts removed about 35%).
- **Thresholds:** ≥ 4 subsystem roots, OR > 25 planned files, OR > 800 estimated lines.
- **Recommendation: split, already applied.** The work ships as three PRs (A, B, C) plus the deferred #13633.
  - Slice A stays one PR: the watcher and alerts must be live before act 1 (post-merge), and `knowledge-base/` is docs only.
  - If slice A exceeds 1,800 lines at work time, the watcher and its alert move to an A2 PR that merges before act 1.

## Files to Create (slice A)

- `apps/keyward/README.md`: what keyward is; deploy-token lifecycle; `keyward-admin deploy`; one operator at a time; break-glass; steady-state replace.
- `apps/keyward/worker/src/{index,control-do,label-do,policy,crypto,telemetry,config}.js`
- `apps/keyward/worker/test/{policy,crypto,label-do,control-do,telemetry,static}.test.js`, `apps/keyward/worker/test/fixtures/canonical.json`
- `apps/keyward/worker/package.json` (test script only; no dependencies)
- `apps/keyward/infra/{main,variables,worker,tokens,outputs}.tf`, `apps/keyward/infra/main.test.sh` (Guard 3)
- `apps/keyward/bin/keyward-admin.ts`, `apps/keyward/bin/keyward-custody-audit.sh`
- `apps/web-platform/server/inngest/functions/cron-keyward-deploy-watch.ts`, `apps/web-platform/server/inngest/_keyward-module-hash.ts`
- `apps/web-platform/test/server/inngest/cron-keyward-deploy-watch.test.ts`
- `knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md`

## Files to Edit (slice A)

- `apps/web-platform/app/api/inngest/route.ts`, `apps/web-platform/server/inngest/cron-manifest.ts`, `apps/web-platform/server/inngest/execution-placement.ts`, `apps/web-platform/server/inngest/routine-metadata.ts`: register the watcher.
- `apps/web-platform/infra/uptime-alerts.tf`: `betteruptime_monitor.keyward_health`.
- `apps/web-platform/infra/sentry/issue-alerts.tf`: `keyward_release`, `keyward_refusal_or_watch`.
- `scripts/test-all.sh`, `.github/workflows/ci.yml`: register the keyward suites.
- `scripts/encryption-posture-ledger.json`: 1 store, 5 connections.
- `knowledge-base/engineering/architecture/diagrams/{model,views}.c4`
- `knowledge-base/project/specs/feat-git-data-nbde-unlock/spec.md`: done for FR1, FR2, FR5 and FR8; extend FR2, FR3 and FR6 to v2.
- `knowledge-base/operations/expenses.md`

## Acceptance Criteria

Founder-stated check: none was captured. This run continued after a context compaction under an instruction to ask nothing further, so it was treated as headless (`plan-founder-check.md`).

### Functional Requirements

- [ ] `bun test` in `apps/keyward/worker` passes, covering:
  - the refusal table: no signature, a bad signature, wrong IP (→ `clone_evidence`), lower counter (→ `clone_evidence`), equal counter with a different body, locked, `_control` unreachable, no KEK, no host key;
  - an idempotent replay returning the cached response;
  - an unsigned request mutating nothing;
  - the transaction-failure test;
  - window rules (`expect_kek` both ways, nonce replay, expiry, the prd window without `pinned_ipv4` refused);
  - enroll reset semantics;
  - lock-only key: `lock` succeeds, `arm` is refused;
  - `ack-recovery` with a wrong hash refused;
  - `age_r` deleted after acknowledgement;
  - `window-open` returning a boolean only.
- [ ] The cross-language canonical fixture passes in JS (the shell side lands in slice B).
- [ ] `apps/keyward/infra/main.test.sh` passes: `terraform validate` plus Guard 3, including the jurisdiction check.
- [ ] `cron-keyward-deploy-watch.test.ts` passes every Guard 2 row.
- [ ] Both keyward suites run in CI: visible in the `ci.yml` job log of this PR.

### Non-Functional Requirements

- [ ] No KEK, passphrase, R or age ciphertext appears in Terraform state, logs or telemetry (Guards 1 and 3; `invocation_logs = false`).
- [ ] Every DO ID is under `jurisdiction("eu")` (Guard 3, row 5).
- [ ] `/health` and `window-open` reveal nothing beyond their single field.
- [ ] The NFR register assessment has been run (`soleur:architecture assess`).

### Quality Gates

- [ ] The ADR-341 ordinal is re-checked against a freshly fetched `origin/main` before merge.
- [ ] `lint-encryption-posture.py` and `lint-guard-contract.py` are green.
- [ ] The review includes security-sentinel, user-impact-reviewer and observability-coverage-reviewer.
- [ ] CPO sign-off conditions are mapped (Domain Review) and the conditions due in slice B and C are carried into those PRs.
- [ ] Post-merge act 1 is completed with its smoke tests, or an `action-required` issue is filed for it with a `Gate:` line.

## Test Scenarios

### Acceptance Tests (RED phase targets)

- `unit`: Given `last_counter` = 5 with body hash h, when a correctly signed release arrives with counter 5 and hash h, then the cached response is returned and the audit ring is unchanged.
- `unit`: Given `last_counter` = 5, when a correctly signed release arrives with counter 4, then it is refused with `clone_evidence`, nothing is locked, and the state is unchanged.
- `unit`: Given an unsigned request with counter 99, when it is processed, then `last_counter` is still 5.
- `unit`: Given `_control` throws on read, when a valid release arrives, then no passphrase is returned and the reason is `control_unreachable`.
- `unit`: Given an open window with `expect_kek:true` and no KEK, when enroll is called, then it is refused.
- `unit`: Given the lock-only key, when it signs `arm`, then it is refused; when it signs `lock`, the global lock is set and every label refuses.
- `unit`: Given the transaction throws, when release runs, then the response contains no passphrase.
- `unit`: Given a deployed hash equal to the main hash but with a second binding, when the watcher runs, then `deploy_mismatch` is raised.
- `integration` (post-merge act 1): Given keyward is deployed, when `keyward-admin status` runs, then it returns a verified empty state; `lock --lock-key` followed by `arm` round-trips.
- **Slice B, `integration`:**
  - rung-2 enroll, bind, reboot → `unlock_path=keyward`;
  - re-running enroll adds no extra slots;
  - break-glass with the age identity restored from the password manager;
  - the client crash tests.

### Edge Cases

- An escrow ciphertext larger than 1 KiB in enroll → 413.
- An IPv6 source on the prd label → refused with `reason=ip` (`clone_evidence`).
- `/health` while `_control` is unreachable → `degraded`.
- The window expires mid-replace → the enroll unit raises a Sentry error with `reason=no_window`; the operator reopens the window and the unit's next retry enrolls.

## Success Metrics

- After slice B, every git-data reopen reports `unlock_path=keyward` (Better Stack, by stage) over the 14-day observation period, with zero false refusals.
- After slice C, the git-data key chain in the encryption ledger is exactly keyward plus R. No unlock credential remains in `user_data`, state or Doppler.

## References & Research

- Brainstorm: `knowledge-base/project/brainstorms/2026-12-06-git-data-off-provider-key-release-brainstorm.md`
- Spec: `knowledge-base/project/specs/feat-git-data-nbde-unlock/spec.md`
- Learning: `knowledge-base/project/learnings/security-issues/2026-12-06-key-custody-is-every-copy-not-the-disk.md`
- ADRs: ADR-115, ADR-119, ADR-198, ADR-239, ADR-263, ADR-329, ADR-331
- Issues: #13620, #13633, #13350, #13341, #6167, #8620, #13199, #12931, #7992, #13365
- Cloudflare provider v5.30.0 docs: `workers_script`, `workers_script_subdomain`, `workers_custom_domain`, `account_token`, CHANGELOG
- hcloud v1.63.0: `primary_ip`, server Update path
- Cloudflare DO data location and security, Web Crypto; cryptsetup luksAddKey, luksRemoveKey, open; the age README
