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

This plan replaces the boot-time unlock path of the git-data host. Today a Doppler read token baked into `user_data` fetches the LUKS passphrase. The replacement is **keyward**, a key-release service on Cloudflare: a Worker plus one SQLite-backed Durable Object per volume label, pinned to the EU jurisdiction. keyward releases the volume passphrase only to the enrolled host. Every release raises an alert and counts against a rate limit, and the operator can lock keyward with a signed command. The break-glass path is a recovery keyslot that the host generates and age-encrypts to the operator; that ciphertext is escrowed alongside a LUKS header backup.

The CTO agent ruled the design in two passes on 2026-12-06: first in the brainstorm, then in the protocol rulings D1–D9 under Research Insights. The work ships in three PRs:

- **Slice A (this branch):** the keyward service, its Terraform root, the operator CLI, an ADR and the C4 update, alerts, and a deploy watcher. Nothing calls keyward yet.
- **Slice B:** the host client, enrollment and keyslot binding at birth, a dual-path reopen (keyward first, Doppler as fallback), a heartbeat, and a stable primary IPv4.
- **Slice C:** deletion of the Doppler keyslot, the secret, the token and the `random_password` state, plus the legal text.

Phase 3, the online re-encrypt, is deferred to #13633 and blocked on a verified backup (#13350).

## Research Insights

### Premise Validation

- **Still open:** #13620, #8620, #6167, #13199, #12931, #7992, #13350 and #13365 (checked with `gh issue view`). The collision pre-check for #13620 found no open PR.
- **Re-verified against the IaC in the brainstorm:**
  - the Doppler token is baked into `user_data` (`cloud-init-git-data.yml:194-201`);
  - `random_password.git_data_luks` lives in R2 state (`git-data-luks.tf:36`);
  - the token never expires and inherits all of `prd`;
  - the key is refetched every 15 minutes, because `git-data-luks-reopen.timer` sets `OnUnitActiveSec=15min`.
- **Stale or wrong premises:**
  1. The brainstorm assumed the reporter unit *might* read the key. It does: the `git-data-luks-reopen-failure.service` `ExecStart` passes `--only-secrets GIT_DATA_LUKS_KEY`, so its redactor sees the key. Slice B must drop that read.
  2. Three spec requirements are wrong. FR2 (server ID as an authenticator) and FR5 (a ticket in `user_data`) are replaced by CTO ruling D4. FR1 ("KEK never exported") is corrected: anyone who can deploy code to the script can read the KEK, so deploy custody equals KEK custody. The spec is amended on this branch.
  3. The web-platform root pins `cloudflare ~> 4.0` (locked at 4.52.7), and the repo has no Workers resource anywhere. keyward therefore gets its own root on provider v5. That also keeps keyward's state, plan and deploy credentials away from the root CI applies.
  4. git-data has public IPv4 and IPv6 but **no** `hcloud_primary_ip`, so its IP changes on every replace. Slice B adds a stable primary IPv4.
  5. The git-data replace runs under `infra-privileged`, which has **no reviewer** (`apply-web-platform-infra.yml`, job `git_data_host_replace`). So no enrollment secret may be carried in `user_data` or in the replace job.

### Property List

- **P1** — Without the host's live cooperation, the volume can be unlocked only by (a) Hetzner and Cloudflare together, or (b) the operator's offline recovery material. No single provider, secret store or state reader is enough.
- **P2** — The host unlocks unattended on every reboot.
- **P3** — Every release pages the operator. Abnormal patterns (clone, replay, burst) are refused, or detected within about 60 s.
- **P4** — One signed operator command stops all releases. Nothing re-enables them without the operator's key.
- **P5** — Losing keyward, the Cloudflare account or the KEK does not lose the data.
- **P6** — A change to keyward's deployed code is detected within about an hour, because deploy custody equals KEK custody.
- **P7** — Every failure path is visible in Sentry or Better Stack without SSH.

### Cut List

- **`apply-keyward-infra.yml` (CI apply workflow; P2 convenience): cut by CTO D2.** A CI-held deploy token would bring back the "Doppler/GitHub compromise = L" column of the adversary matrix. The operator's machine applies it, attended.
- **Adding the keyward root to `cron-terraform-drift.ts` (P6): cut.** The hourly deploy watcher (Guard 2) already covers P6, faster than the twice-daily drift run, and drift would need a credential able to plan.
- **Single-use enrollment ticket in `user_data` (spec FR5; P1 enrollment): cut by CTO D4.** Hetzner can read `user_data`, and the replace job has no reviewer. An operator-signed window plus IPv4 pinning replaces it.
- **Server ID as an authenticator (spec FR2): cut.** Hetzner can forge the server ID. The source-IPv4 pin covers every attacker except Hetzner.
- **Admin bearer tokens: cut by CTO D3.** Every admin act is an Ed25519 signature by a key that lives only on the operator's machine.
- **`@sentry/cloudflare` SDK and a bundler (P7): cut.** Two raw `fetch` POSTs cover P7, keep the Worker dependency-free, and keep its code hash reproducible for Guard 2.
- **A Durable Object alarm for stale-heartbeat detection (P3): cut.** The existing git-data liveness heartbeat already detects a down host, and clone detection runs on the heartbeat request path.
- **Phase 3 online re-encrypt (P1 against *old copies*): deferred** to #13633, blocked on #13350.

### CTO protocol rulings (binding, 2026-12-06)

| # | Ruling |
|---|---|
| D1 | Separate root `apps/keyward/infra` with an R2 backend, cloudflare provider **v5**, the Soleur Cloudflare account and the custom domain `keyward.soleur.ai`. `workers_dev` and preview URLs are off. Before the deploy act, a **custody audit** lists every token or member that holds Workers Scripts:Edit, *or can mint a token that does*. Every such credential except the attended deploy token is narrowed first, or the deploy waits. If the audit cannot be completed, keyward moves to a dedicated Cloudflare account (the operator decides at deploy time; see Risks). |
| D2 | keyward's Terraform is applied **only** from the operator's machine, attended. The deploy token is never stored in Doppler or GitHub. CI holds a read-only token for the watcher. |
| D3 | Every admin message is signed over `{action, label, nonce, not_after ≤ 10 min}`. The DO stores used nonces and refuses replays. The admin Ed25519 key is separate from the age identity. |
| D4 | Enrollment is an operator-signed window `{label, not_after ≤ 30 min, replace, new_kek, nonce}`. `replace:true` requires an existing KEK. `new_kek:true` requires that no KEK exists. The prd label is pinned to the source IPv4 of a new `hcloud_primary_ip` (`auto_delete=false` plus `prevent_destroy`), and the client forces `-4`. The rehearsal label holds no customer data and is not IP-pinned. |
| D5 | Every host-signed request carries a timestamp within ±120 s and a strictly increasing counter, so replays are refused. The rotating credential is **clone detection, not a second factor**, because it sits on the same disk as the host key. Keyward self-locks (re-arm needs the operator) only on clone evidence: a stale credential, an epoch mismatch, or a counter going backwards. Exceeding the rate limit (6 releases per 24 h per label) returns a timed refusal and an alert, never a self-lock. |
| D6 | Passphrase = HMAC-SHA256(KEK, `keyward/v1/passphrase\|<label>\|<kek_version>`). `kek_version` is independent of the credential epoch. A KEK is created only by a window carrying `new_kek`, never as a side effect of a release. |
| D7 | After any `recovery-import`, the R slot is killed and a fresh R is escrowed, because R has passed through Cloudflare in plaintext. Slice C re-escrows the header after the Doppler slot is killed, and deletes the slice-B header copy. The ADR names where the age identity is stored. The offline `--test-passphrase` syntax is proven in the rehearsal. |
| D8 | The slices stand. Phase 3 is filed now (#13633). Before slice C, a Class R read checks whether the R2 state bucket keeps versions. If old state versions exist, phase 3 becomes required. |
| D9 | The release audit row is written to the DO **before** the passphrase is returned. If that write fails, the release fails closed. Telemetry goes out via `ctx.waitUntil`. Failed sends are counted in the DO and surface through `/health`, which the uptime monitor reads. A `sentry_alert` pages on keyward events. |

### Implementation facts gathered

- **Durable Objects:**
  - SQLite-backed Durable Objects are available on Workers Free (Workers pricing and DO limits pages). The operator's approval of $5/month covers a later move to Paid; slice A expects no spend.
  - `env.KEYWARD.jurisdiction("eu").idFromName(label)` pins compute and storage to the EU. The object ID itself is logged outside the jurisdiction (DO data-location page).
  - Cloudflare encrypts DO data at rest with keys it manages. There is no customer-held key (DO data-security page).
- **Web Crypto in Workers:**
  - Ed25519 sign and verify, HMAC and HKDF are supported.
  - A `CryptoKey` cannot be persisted, so the KEK is stored as raw bytes and imported as non-extractable on each request.
  - Import host public keys as SPKI or JWK; raw import is unverified.
- **Terraform cloudflare v5:**
  - `cloudflare_workers_script` takes `bindings` (`secret_text`, `plain_text`, DO namespace, R2 bucket), `migrations = { new_tag, new_sqlite_classes = [...] }` and `observability`. `cloudflare_workers_custom_domain` attaches the hostname.
  - **To verify with Context7 at work time (CTO D1):** the exact DO binding attribute names, and whether v5 `migrations` supports SQLite classes.
  - No `cloudflare_notification_policy` alert type covers Worker script changes, hence the watcher.
- **cryptsetup and age:**
  - cryptsetup is 2.7.0 on Ubuntu 24.04; the man pages read were for 2.9.0-git.
  - Add a key with `luksAddKey --key-file=<existing> --new-keyfile=-`, fed with `printf %s` (never `echo`).
  - `luksKillSlot` needs a remaining passphrase. Back up the header with `luksHeaderBackup --header-backup-file`.
  - `--test-passphrase` checks a passphrase without activating. Its use against a header image is unverified and is proven in the rehearsal.
  - age 1.1.1 is in noble universe. Post-quantum recipients are unverified on 1.1.1, so use X25519 and record PQ as a later upgrade.
- **Learnings applied:**
  - `2026-08-04-…default-errno-bucket…`: never take a destructive branch on a non-zero probe.
  - `2026-09-21-…escrow-suite-stubbed…`: the argon2id `--test-passphrase` needs the OOM shield and the real `systemd-run` invocation.
  - `2026-09-19-…systemd-claims…`: measure unit semantics on a transient unit.
  - `2026-07-26-…existence-assertion…`: cloud-final has no `$HOME`, and assertions go after the file is created.
  - `2026-11-17-…boot-armed-heartbeat…`: a heartbeat and its replace route ship in the same PR (slice B).
  - `2026-07-03-base64gzip…`: check the user_data budget with `git-data-userdata-budget.sh`.
  - `2026-03-20-cloudflare-terraform-v4-v5…`: check the provider version and run `terraform validate` early.
  - `2026-05-25-tfplan-fixture-redaction…`: redact any captured plan.
  - `2026-12-02-…volume-monitor-proved-the-volume…`: verify the data path, not the volume.

## Problem Statement

The key that unlocks every customer repository on git-data can be recovered from four places without the running host:

- `user_data`, which Hetzner stores and serves back through its metadata endpoint;
- the root disk;
- Terraform state on R2;
- Doppler, through a read token that never expires and reads all of `prd`.

So Hetzner (or an order served on Hetzner), anyone who can read the state, or a Doppler compromise can unlock the volume. The issue proposed tang/clevis, which closes only the disk path. Tang has no client authentication, and every host it could run on is on the same Hetzner network, which offers no vTPM, no Secure Boot and no instance identity.

## Proposed Solution

### Protocol

All requests are `POST https://keyward.soleur.ai/v1/...` with a JSON body and a `sig` header. The signature is a base64 Ed25519 signature over these canonical bytes:

```
keyward/v1\n<METHOD>\n<PATH>\n<label>\n<ts>\n<counter_or_nonce>\n<sha256_hex(body)>
```

Canonicalization lives in one module, `crypto.js`. The operator CLI imports it. The host client reimplements it, and a cross-language fixture test checks that the two agree (Guard 1, mutation 4).

**DO state, one object per label** (`idFromName(label)` under `jurisdiction("eu")`):

- `kek` (32 bytes) and `kek_version`;
- `host_pub` (SPKI);
- `pinned_ipv4`, or `null` for the rehearsal label;
- `counter`: the highest counter accepted so far;
- `cred`: `{current_hash, current_epoch, prev_hash, confirmed}`;
- `last_hb`: `{boot_id, epoch, at}`;
- `locked`: `{at, reason}`;
- `window`: `{not_after, replace, new_kek, nonce}`;
- `release_log`: a 64-entry ring;
- `used_nonces`, pruned by TTL;
- `telemetry_failures`.

**Host endpoints:**

1. **`/v1/enroll`** `{label, host_pub, boot_id}`.
   - Accepted only while a window is open, only from the pinned IP for the prd label, and only if `host_pub` signs the request itself.
   - If the window carries `new_kek`, the KEK is created. The window is then consumed.
   - Response: `{cred, epoch: 1, kek_version}`.
   - A second enroll without a fresh window is refused and alerted.
2. **`/v1/release`** `{label, ts, counter, cred, boot_id}`. Checks run in order, and the first failing check decides:
   1. `locked` → refuse.
   2. Bad signature, IP, timestamp or counter → refuse. A counter going backwards also self-locks.
   3. `cred` is neither the current credential nor the previous one while unconfirmed → stale → self-lock and alert.
   4. A heartbeat from a *different* `boot_id` within the last 90 s → retryable refusal. It alerts only if the refusals persist for 5 minutes.
   5. Rate limit reached → timed refusal and alert.

   On success, keyward rotates `cred`: it returns the new credential and keeps the old one as `prev` until it is confirmed. It **writes the audit row first**, then derives the passphrase and returns `{passphrase, next_cred, epoch}`.
3. **`/v1/confirm`** `{label, ts, counter, epoch}`: marks the new credential as confirmed and drops `prev`.
4. **`/v1/heartbeat`** `{label, ts, counter, boot_id, epoch}`, sent every 60 s. An epoch mismatch self-locks and alerts, so a clone holding a stale credential is caught within one heartbeat.
5. **`/v1/escrow`** `{label, kind: header|recovery, sha256}` plus a body of at most 16 MiB. Must be host-signed, and is accepted only within 30 minutes of a release. Writes `escrow/<label>/<kek_version>/<kind>/<ts>` to R2.

**Admin endpoints** are operator-signed (D3) and every call is alerted:

- `/v1/admin/window`;
- `/v1/admin/lock`;
- `/v1/admin/arm` (re-arm after a lock);
- `/v1/admin/status`: redacted, with no KEK and no credentials;
- `/v1/admin/escrow-get`;
- `/v1/admin/recovery-import`.

**Public:** `GET /health` returns `{"status":"ok"}`, or `"degraded"` if `telemetry_failures` is above zero for the last hour. It never reveals lock state or labels.

### Host side (slice B)

1. **At birth**, a new cloud-init stage `gitdata_keyward_enroll` runs after `luks_open`, which still uses Doppler in phase 1. It:
   1. generates `/var/lib/keyward/host.key` (Ed25519, mode 0600, on the root disk);
   2. enrolls, forcing curl to IPv4;
   3. gets the passphrase P from `release` and adds it to a keyslot with `luksAddKey`, using the open Doppler passphrase as the existing key;
   4. generates the recovery secret R from 32 bytes of `/dev/urandom` and adds it to a keyslot with `luksAddKey`;
   5. encrypts R with `age -r <operator recipient>`, takes a `luksHeaderBackup`, and calls `escrow` once for each;
   6. wipes R and P from tmpfs, records the keyslot numbers in `/var/lib/keyward/slots`, and emits them.
2. **Reopen.** `git-data-luks-reopen.sh` fetches a key **only when the mapper is closed**:
   1. It first tries `keyward-client release`. The passphrase goes to stdout and is piped into `cryptsetup --key-file=-`; then the client calls `confirm`.
   2. In phase 1 only, any keyward failure falls back to Doppler.
   3. It emits `unlock_path=keyward|doppler` and the failure class.
3. **Heartbeat.** `keyward-heartbeat.timer` (`OnBootSec=60`, `OnUnitActiveSec=60`) runs `keyward-client heartbeat`. Failures are emitted through `git-data-emit`, rate-limited.
4. **Reporter unit.** It stops reading `GIT_DATA_LUKS_KEY`. The passphrase exists only inside the reopen process, and the client never writes it to disk or logs.

### Slice C (removal)

**Gates:**

- at least 3 `unlock_path=keyward` reboots in prd;
- a passed break-glass rehearsal on the rung-2 scratch volume;
- the operator's offline test of R against the escrowed header;
- the R2 state-versioning Class R read.

**Acts**, each `Operator-authorizes:`:

1. `luksKillSlot` the Doppler slot by its recorded number, with P as the remaining key.
2. Re-escrow the header and delete the slice-B header copy.
3. Delete `GIT_DATA_LUKS_KEY` and the git-data Doppler service token.
4. `terraform state rm random_password.git_data_luks`, then remove the resource.
5. Drop the Doppler fallback and the env file from cloud-init.

Update the legal and privacy text per volume (CLO).

## Technical Approach

### Architecture

```
git-data (Hetzner, primary IPv4) ──TLS──▶ keyward.soleur.ai (CF Worker)
   keyward-client (sh+openssl+curl)          │
   reopen.sh / heartbeat.timer               ├─ KeywardDO (SQLite, jurisdiction eu, one per label)
                                             ├─ R2 keyward-escrow (header backups, age(R))
operator machine ──signed admin──▶           ├─▶ Sentry envelope (warning/error, tag component=keyward)
   keyward-admin (bun), admin key, age id    └─▶ Better Stack ingest
Inngest cron-keyward-deploy-watch ──read-only CF token──▶ CF API script content ≟ DEPLOYED_SHA256
```

### Implementation Phases

#### Slice A — keyward service, dark (this PR)

Goal: deploy keyward and prove it works while nothing calls it. Production act 1 (the attended deploy) happens in this PR, before ship.

1. **ADR and C4.** ADR-341 (provisional ordinal: re-check it against `origin/main` before merge), "Off-provider authenticated key release for git-data LUKS". It records:
   - the rejection of tang/clevis and the adversary matrix;
   - that deploy custody equals KEK custody;
   - that the credential is clone detection only;
   - the live-clone residual;
   - where the age identity and the admin key live: the operator's machine plus a password manager, never Doppler, GitHub or Cloudflare;
   - that phase 3 is deferred to #13633.

   The C4 model gets a `keyward` system (Cloudflare) and these edges: git-data→keyward, operator→keyward, keyward→R2, keyward→Sentry/Better Stack, and Inngest→CF API.
2. **Worker** (`apps/keyward/worker/src/`, plain ES modules, no dependencies):
   - `crypto.js`;
   - `policy.js`: pure; takes state and a request and returns a decision plus the new state;
   - `keyward-do.js`: storage I/O and the audit-before-return rule;
   - `telemetry.js`;
   - `index.js`: routing, the client IP from `CF-Connecting-IP`, and body-size caps.

   Unit tests run under `bun test` against an in-memory storage fake.
3. **Terraform root** `apps/keyward/infra/`:
   - R2 backend (key `keyward/terraform.tfstate`) and provider v5.
   - `cloudflare_workers_script` with the DO binding, the `new_sqlite_classes` migration and the R2 binding.
     - `plain_text` vars: the admin public key, the Sentry DSN, and the labels with their pinned IPs.
     - `secret_text`: the Better Stack ingest token, minted by the provider.
   - `cloudflare_workers_custom_domain`.
   - `cloudflare_r2_bucket.keyward_escrow` (EU), with a lifecycle that keeps escrow objects.
   - The watcher's read-only token: Workers Scripts:Read only, written to Doppler `prd` as `KEYWARD_WATCH_CF_TOKEN`.
   - `main.test.sh`: validate plus static asserts (Guard 3).
4. **Operator CLI** `apps/keyward/bin/keyward-admin.ts` (bun; imports `crypto.js`). Commands: `keygen`, `window`, `lock`, `arm`, `status`, `escrow-get`, `recovery-import`. The private key path comes from `KEYWARD_ADMIN_KEY` and defaults to `~/.config/keyward/admin.key` (mode 0600). The CLI refuses to run if the key file is readable by group or others.
5. **Custody audit** `apps/keyward/bin/keyward-custody-audit.sh`. Read-only. It lists account and user API tokens with their permission groups. It exits non-zero if any token other than the named deploy token holds Workers Scripts:Edit or API Tokens:Edit. It runs before act 1, and its output is attached to the PR, redacted to names and scopes.
6. **Observability wiring**, in the roots CI applies (which hold no KEK custody):
   - `betteruptime_monitor.keyward_health` in `uptime-alerts.tf`;
   - `sentry_alert.keyward_release` (pages on `component=keyward`, `event=release`) and `sentry_alert.keyward_refusal_or_lock`, both in `sentry/issue-alerts.tf`.
7. **Deploy watcher.** The Inngest function `cron-keyward-deploy-watch` runs hourly. It fetches the deployed script content with the read-only token, hashes it, and compares the hash with `apps/keyward/DEPLOYED_SHA256`. A mismatch, or a fetch failure for more than 3 runs, raises a Sentry error. The hash file is written by the attended apply procedure described in the README.
8. **Ledger, spec and expenses:**
   - `scripts/encryption-posture-ledger.json`: the store rows and connections below;
   - `spec.md`: the FR1, FR2, FR5 and FR8 amendments;
   - `knowledge-base/operations/expenses.md`: a $0 line for Workers Free plus DO, noting that Paid ($5/month) is pre-approved.
9. **Act 1** (attended; requires the operator's typed go):
   1. Run the custody audit.
   2. Run `terraform apply` locally, with the deploy token read from the operator's local secret file. Never echo it, and never pass it via a `!` paste.
   3. Commit `DEPLOYED_SHA256`.
   4. Smoke-test: `/health` returns ok; an unsigned admin call gets 401; a signed `status` call shows no labels.
   5. Confirm the watcher's first run is green.

Success: keyward is live and dark, every alert and monitor is armed, and Guards 1–3 are green.

#### Slice B — host client and dark-launch dual path (next PR, Ref #13620)

**New files:**

- `apps/web-platform/infra/keyward-client.sh` and its `.test.sh`;
- `keyward-heartbeat.service` and `keyward-heartbeat.timer`.

**Edits:**

- `cloud-init-git-data.yml`: the new stage `gitdata_keyward_enroll`, the operator's age recipient, and the client install.
- `git-data.tf`: `hcloud_primary_ip.git_data_v4` and `public_net.ipv4`.
- `git-data-luks-reopen.sh` and `git-data-luks-reopen.service`.
- `git-data-luks-reopen-failure.service`: stop reading the key.
- `git-data-luks-reopen.test.sh` (update U17 and S12) and `git-data-luks.test.sh`.
- The rung-2 rehearsal: a scratch label, not IP-pinned.
- Sentry stage filters for the new stage.
- The encryption ledger: a new key-chain step.

**Acts**, each needing the operator's typed go:

1. **Rung-2 rehearsal.**
   - Enroll, bind and reboot, then confirm `unlock_path=keyward`.
   - Break-glass drill: `lock` → the reopen falls back → `recovery-import` → fresh bind → kill R → re-escrow R.
   - Prove `--test-passphrase` against the header image under the OOM shield.
2. **Prd cutover.** Open a prd window (`replace:false, new_kek:true`), then replace the git-data host.
3. **Verification reboot.**

The heartbeat and its replace route stay in this one PR (learning 2026-11-17).

#### Slice C — removal (final PR, Closes #13620)

The gates and acts listed under Proposed Solution, plus:

- `compliance-posture.md`: key custody per volume;
- the privacy-policy text the CLO approves;
- closing #6167 if the token is gone.

## Alternative Approaches Considered

| Approach | Why rejected |
|---|---|
| Tang/clevis on the Hetzner private network (the issue's proposal) | No client authentication, and every tang host sits on Hetzner, so Hetzner never loses. Rejected in the brainstorm (CTO). |
| Tang 2-of-n across providers (the CLO's preference) | An internet-facing tang is either open or allowlisted by IP, and Hetzner controls the host's IP. It has no audit trail and no kill switch. The CTO overrode it. |
| Pushing the key by hand after each boot | Strongest custody, but the store stays offline until the founder acts (CPO). Kept only as break-glass, through R. |
| Hetzner vTPM or Secure Boot attestation | Hetzner Cloud offers neither. |
| Narrowing the Doppler token alone (#6167) | Fixes the "reads all of prd" problem but not custody. Superseded by slice C. |
| A dedicated Cloudflare account for keyward | Strictest isolation, but it loses the `soleur.ai` custom domain and collides with the #13199 account move. Kept as the fallback if the custody audit fails. |
| CI-applied keyward | Rejected by D2: deploy custody equals KEK custody. |

## User-Brand Impact

- **If this lands broken, the user experiences:** git-data cannot unlock after a reboot or replace. Every session, clone and push fails closed with a "store unavailable" error in the app until keyward is fixed or the operator uses R. In slice B the Doppler fallback limits this. After slice C, R is the only fallback.
- **If this leaks, the user's data is exposed via:**
  - a keyward deploy reading the KEK, combined with a copy of the volume taken on the Hetzner side. A deploy here means any credential that can edit the Worker, or mint a token that can;
  - a stolen operator machine (admin key plus age identity) combined with a copy of the volume;
  - before slice C, any of today's four custody points.
- **Brand-survival threshold:** `single-user incident`.
- **Threshold decision (challengeable):** one exposed repository is one customer's entire codebase. With a two-tester alpha, a single breach ends the brand; `aggregate pattern` would under-weight that.

Each user-facing artifact and its exposure vector:

- `git-data-luks-reopen.service` unlock path → an unlock outage, so sessions fail closed;
- keyward Worker deploy custody → KEK exfiltration, exposing every repository;
- the escrow bucket plus the operator's age identity → an offline unlock, exposing every repository;
- `hcloud_server.git_data.user_data` → the Doppler token, until slice C;
- R2 Terraform state → `random_password`, plus its old versions until #13633.

## Observability

```yaml
liveness_signal:
  what: "Better Stack uptime monitor betteruptime_monitor.keyward_health on https://keyward.soleur.ai/health (keyword status ok); host side (slice B): keyward-heartbeat.timer failures emitted via git-data-emit"
  cadence: "180s monitor; 60s host heartbeat"
  alert_target: "Better Stack on-call (operator email) for the monitor; Sentry issue alert for heartbeat failures"
  configured_in: "apps/web-platform/infra/uptime-alerts.tf; apps/keyward/worker/src/telemetry.js; apps/web-platform/infra/keyward-heartbeat.timer (slice B)"

error_reporting:
  destination: "Sentry web-platform project (DSN as plain_text binding SENTRY_DSN in apps/keyward/infra/worker.tf), tag component=keyward; Better Stack log source keyward (provider-minted token, secret_text binding)"
  fail_loud: "every release = Sentry warning event=release (paged by sentry_alert.keyward_release); every refusal/lock/replay = Sentry error event=refusal|lock; /health returns status degraded when telemetry sends fail; host emits unlock_path=doppler with the keyward failure class"

failure_modes:
  - mode: "keyward unreachable or 5xx"
    detection: "uptime monitor on /health; host emits unlock_path=doppler reason=unreachable (slice B)"
    alert_route: "Better Stack on-call; Sentry"
  - mode: "release from a clone (stale credential, epoch mismatch, counter rollback)"
    detection: "policy self-lock in keyward-do.js emits event=lock reason=clone_evidence"
    alert_route: "sentry_alert.keyward_refusal_or_lock pages the operator"
  - mode: "keyward code changed outside the attended apply"
    detection: "cron-keyward-deploy-watch hash mismatch vs apps/keyward/DEPLOYED_SHA256"
    alert_route: "Sentry error, paged by sentry_alert.keyward_refusal_or_lock (component=keyward)"
  - mode: "telemetry sink down (releases would go unalerted)"
    detection: "telemetry_failures counter in the DO surfaces as /health degraded"
    alert_route: "uptime monitor keyword miss pages Better Stack on-call"
  - mode: "rate limit hit (reboot loop)"
    detection: "policy timed refusal emits event=refusal reason=rate_limit"
    alert_route: "Sentry issue alert"

logs:
  where: "Workers Logs (observability enabled in worker.tf); Better Stack source keyward; DO release_log ring (64 entries, readable via keyward-admin status); host journal plus git-data-emit to Better Stack (slice B)"
  retention: "Workers Logs 7 days; Better Stack per plan retention; DO ring until overwritten"

discoverability_test:
  command: "curl -s https://keyward.soleur.ai/health"
  expected_output: "\"status\":\"ok\""
```

## Encryption Posture

```yaml
at_rest:
  - store: cloudflare_workers_script.keyward / KeywardDO (SQLite storage, jurisdiction eu)
    mechanism: "provider-managed:Cloudflare Durable Objects data security"
    evidence: "Cloudflare Durable Objects data security — https://developers.cloudflare.com/durable-objects/reference/data-security/ — retrieved_on 2026-12-06"
    defends_against: "a seized or retired Cloudflare disk holding DO storage"
    does_not_defend: "anyone who can deploy code to the keyward script (it can read the KEK); Cloudflare itself; a stolen operator admin key (lock/arm/window, but not the KEK)"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable:Cloudflare exposes no at-rest attestation API for DO storage"
  - store: cloudflare_r2_bucket.keyward_escrow
    mechanism: "provider-managed:Cloudflare R2 encryption at rest"
    evidence: "Cloudflare R2 data security — https://developers.cloudflare.com/r2/reference/data-security/ — retrieved_on 2026-12-06; the recovery secret R is additionally age-encrypted (X25519) to the operator recipient before upload (apps/web-platform/infra/keyward-client.sh, slice B)"
    defends_against: "a seized Cloudflare disk; a reader of the bucket alone learns no passphrase (R is age-encrypted; the header holds only encrypted keyslots)"
    does_not_defend: "the operator age identity plus this bucket plus a copy of the volume; an old header copy plus an old passphrase until #13633"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable:R2 exposes no at-rest attestation API"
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
  - connection: "keyward Worker -> Sentry ingest / Better Stack ingest"
    enforced_at: "apps/keyward/worker/src/telemetry.js: fetch to https:// endpoints only"
    tls: "HTTPS, TLS >= 1.2"
    cert_verification: on
    does_not_defend: "the sinks themselves; payloads carry no passphrase, KEK or credential (Guard 1 mutation 5)"
    disclosed_as: not-publicly-claimed
  - connection: "Inngest cron-keyward-deploy-watch -> api.cloudflare.com"
    enforced_at: "apps/web-platform/server/inngest/functions/cron-keyward-deploy-watch.ts: fetch to https://api.cloudflare.com"
    tls: "HTTPS, TLS >= 1.2"
    cert_verification: on
    does_not_defend: "a leaked read-only token (it can read the script code, which holds no secret)"
    disclosed_as: not-publicly-claimed
```

## Task Design

```yaml
tasks:
  - task: cron-keyward-deploy-watch
    trigger: "Inngest cron, hourly (0 * * * *)"
    services: "reads Cloudflare Workers script-content API (read-only token KEYWARD_WATCH_CF_TOKEN from Doppler prd) and apps/keyward/DEPLOYED_SHA256 (bundled at build); writes Sentry only"
    next: "nothing (Sentry alert pages the operator)"
    human_reentry: "operator re-runs via soleur:trigger-cron (allowlisted event) after an attended apply; disabling = remove the registration in app/api/inngest/route.ts"
    dedupe: "Sentry fingerprint keyward-deploy-mismatch:<deployed_sha> groups repeats into one issue; mismatch is a pure function of (deployed hash, expected hash), so a rerun re-derives the same verdict"
    source_dedupe: "not a ticket source"
  - task: keyward-heartbeat (slice B)
    trigger: "systemd keyward-heartbeat.timer, OnBootSec=60 OnUnitActiveSec=60 on git-data"
    services: "reads /var/lib/keyward/{host.key,state}; writes POST /v1/heartbeat; failures via git-data-emit to Sentry/Better Stack"
    next: "nothing (keyward self-locks on clone evidence and alerts)"
    human_reentry: "keyward-admin lock stops releases from the operator machine at once; removing the timer ships through the immutable git-data replace route"
    dedupe: "server-side strictly increasing counter rejects a duplicate or replayed heartbeat; emit is rate-limited by git-data-emit's existing per-stage limiter"
    source_dedupe: "not a ticket source"
```

## Guard Contract

### Guard 1 — keyward release policy

**Property.** keyward returns a passphrase only when every one of these holds:

- the request is signed by the enrolled host key and comes from the pinned IPv4 (prd);
- the timestamp is fresh and the counter is higher than any accepted before;
- the credential is the current one, or the previous one while still unconfirmed;
- keyward is unlocked and the request is under the rate limit;
- the audit row has been durably written.

**Assembly.** Every route that can reach `derivePassphrase()`.

- The only chokepoint is `policy.decideRelease()` in `apps/keyward/worker/src/policy.js`, called only from `release()` in `keyward-do.js`.
- A static test asserts that `derivePassphrase` has exactly one call site, and that `recovery-import` and `escrow-get` never return KEK-derived bytes.
- Canonicalization is `canonical()` in `crypto.js`. `keyward-admin.ts` shares it, and `keyward-client.sh` mirrors it through a cross-language fixture.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop the counter-monotonic check in `decideRelease` | RED (replay test) |
| 2 | `decideRelease` returns `allow` before evaluating any check (a dispatch short-circuit) | RED (all-refusal table: 9 refusal cases must each refuse) |
| 3 | After a compliant first route, add a second route (`/v1/release2`) that calls `derivePassphrase` directly | RED (single-call-site static test) |
| 4 | Reorder the fields in `canonical()` without updating the shell fixture | RED (cross-language fixture) |
| 5 | Include `passphrase` in the telemetry payload | RED (telemetry redaction test) |
| 6 | Return the passphrase when the audit write throws | RED (audit-before-return test) |

### Guard 2 — deploy watcher

**Property.** If the content hash of the deployed keyward script differs from the committed `DEPLOYED_SHA256`, a Sentry error is raised within one hourly run.

**Assembly.** The deployed content of the `keyward` script on the account, across all modules. The single chokepoint is the Cloudflare script-content endpoint. The only source of the expected value is `apps/keyward/DEPLOYED_SHA256`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | The fetch returns content whose hash differs from the expected value | RED (Sentry error captured) |
| 2 | The fetch returns an empty body or zero modules and the function still reports "ok" | RED (an empty body or zero modules is an error, never a match) |
| 3 | In a multi-module response, module 1 matches and module 2 was altered | RED (the hash covers every module, in order) |
| 4 | Three consecutive fetch failures | RED (Sentry error event=watch_blind) |

### Guard 3 — KEK custody sentinel (IaC)

**Property.** No Terraform input, output, binding or state attribute in `apps/keyward/infra` carries the KEK or a passphrase. The KEK exists only in DO storage.

**Assembly.** The sentinel scans:

- every `variable`, `output`, `secret_text` and `plain_text` binding, and `random_*` resource in every `*.tf` file under `apps/keyward/infra`, recursively;
- every write of `kek` in `apps/keyward/worker/src/*.js` outside `keyward-do.js`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `random_password "kek"` in a new `extra.tf` | RED |
| 2 | After a compliant `BETTERSTACK_TOKEN` binding, add a `secret_text` binding named `KEK` | RED (every binding is scanned, not only the first) |
| 3 | The sentinel scans zero `.tf` files (path typo) and exits 0 | RED (floor: at least 4 files scanned) |
| 4 | `index.js` reads `storage.get("kek")` | RED |

## Infrastructure (IaC)

**New root `apps/keyward/infra/`:**

- **Backend:** R2, bucket `soleur-terraform-state`, key `keyward/terraform.tfstate`, copied from `apps/web-platform/infra/main.tf` (`hr-every-new-terraform-root-must-include-an`).
- **Providers:**
  - `cloudflare/cloudflare ~> 5.x`. Pin the exact minor after a Context7 check, and run `terraform validate` first (learning 2026-03-20). Carry the retry budget over; v5 calls it `max_retries`.
  - `betteruptime`, for the log source and its provider-minted token (`hr-tf-variable-no-operator-mint-default`).
  - `doppler`, to write the watcher's read-only token to `prd`.
- **Resources:**
  - `cloudflare_workers_script.keyward`: modules from `../worker/src`, the DO class `KeywardDO` through `migrations.new_sqlite_classes`, the bindings, `observability.enabled = true`, and `workers_dev` and preview disabled;
  - `cloudflare_workers_custom_domain.keyward`;
  - `cloudflare_r2_bucket.keyward_escrow` (EU), with `prevent_destroy`;
  - the watcher's read-only token;
  - `logtail_source.keyward`;
  - `doppler_secret.keyward_watch_token`.
- **What state holds:** the Better Stack ingest token and the read-only CF token. **No** KEK and no passphrase (Guard 3).
- **Apply:** attended, from the operator's machine (D2); there is no CI workflow.
  - The deploy token is read from a local file (`~/.config/keyward/deploy-token`, mode 0600) into `CLOUDFLARE_API_TOKEN` inside the apply command. It is never echoed, never committed and never pasted via `!`.
  - The backend R2 credentials and the Doppler and Better Stack provider tokens come from `doppler run -c prd_terraform`. That is acceptable because none of them can deploy Worker code.

**Slice B, in the existing web-platform root:**

- Add `hcloud_primary_ip.git_data_v4` (`auto_delete = false`, `prevent_destroy`) and `hcloud_server.git_data.public_net { ipv4 = … }`.
- These ride the user_data ForceNew replace via `git-data-host-replace`, followed by a check of the private NIC (learning 2026-07-07).
- Add the primary IP's cost to `expenses.md`.

**Review:** `soleur:engineering:infra:terraform-architect` reviews this section at plan-review.

## Domain Review

- **Engineering (CTO):** ruled for keyward, then made binding rulings D1–D9. Carried forward from the brainstorm.
- **Product (CPO):** two alpha testers are exposed today. A few hours of automatic outage is acceptable; "offline until the founder wakes" is not, so benign causes never trigger a self-lock (D5). `requires_cpo_signoff: true`; sign-off is requested at plan-review.
- **Legal (CLO):**
  - Art. 34(3)(a) applies only after slice C.
  - Published claims are split per volume and must not overclaim.
  - `compliance-posture.md` gets its `GIT_DATA_LUKS_KEY` row corrected in slice C.
  - The DO and the escrow bucket use the EU jurisdiction.
- **GDPR gate:** keyward stores no personal data.
  - Its state is the KEK, a host public key, a server IPv4, credential hashes and timestamps.
  - Telemetry carries label, event, reason, boot_id and epoch, with no repository path and no user ID.
  - Cloudflare is already a processor (`compliance-posture.md`).
  - `soleur:gdpr-gate` runs on the diff at work and at ship (lefthook).
- **Marketing, Sales, Finance, Support, Operations:** no impact beyond the `expenses.md` line (Finance and Operations).

## Open Code-Review Overlap

The planned files were checked against 102 open `code-review` issues:

- **#11825** matches `issue-alerts.tf` (hardening a monitor-name parse guard). **Acknowledge:** it is unrelated to the new alert rows and touches no shared code.
- **#7098** matches `apply-web-platform-infra.yml` and the `git-data-rung2-rehearsal` files (slice B; a `set -e` audit). **Acknowledge:** slice B only edits rehearsal inputs, and new `run:` bodies use `set -euo pipefail` explicitly.

No other issue overlaps.

## Dependencies & Risks

| Risk | Mitigation |
|---|---|
| The custody audit finds CI-held credentials that can edit Workers, or mint a token that can, on the Soleur account | Narrow them first. If they cannot be narrowed, fall back to a dedicated CF account. That account needs its own zone or domain (about $10/yr, outside the $5/mo approval), so the operator decides at act 1. |
| The v5 `migrations` or DO binding attribute names differ from the docs | Check with Context7 and run `terraform validate` before writing `worker.tf`. |
| A live clone boots while the real host is down, and its first release succeeds | Accepted residual, recorded in the ADR. The next heartbeat's epoch mismatch self-locks keyward and pages the operator. |
| Cloudflare sees the passphrase in plaintext (TLS terminates at its edge) and controls the DO | Inherent to G4 ("needs a second provider"). Recorded in the ADR and in the ledger's `does_not_defend`. |
| The operator machine is lost (admin key and age identity) | Both are backed up in the password manager. The admin key can lock keyward but cannot read the KEK. The age identity plus the escrow bucket plus a copy of the volume is a full unlock, and the ADR says so. |
| The argon2id `--test-passphrase` runs out of memory | Use the existing OOM shield with the real `systemd-run` invocation, proven in the rehearsal (learning 2026-09-21). |
| Old state versions on R2 still hold `random_password` | A Class R read runs before slice C. If old versions exist, #13633 becomes required. |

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
| keyward Worker + DO + TF root (slice A) | asks 1–2 | asked |
| Operator CLI `keyward-admin.ts` | — | inferred — justification: the kill switch and enrollment windows (P4, D3, D4) have no other signed control path |
| Custody audit script | — | inferred — justification: CTO D1 safety gate; deploy custody equals KEK custody |
| Deploy watcher Inngest cron | — | inferred — justification: P6 enforcement contract (CTO missed-fork ruling); without it a malicious deploy stays invisible for 12 h |
| Sentry alerts + uptime monitor | — | inferred — justification: `hr-observability-as-plan-quality-gate`; releases must page (P3) |
| Encryption ledger rows | — | inferred — justification: the ledger lint (`lint-encryption-posture.py`) fails a new store that has no rows |
| Spec amendments | asks 1–2 | asked |
| ADR-341 + C4 edits | ask 1 | asked |
| `expenses.md` line | ask 3 | asked |
| Slice B host client, heartbeat, primary IP | ask 2 | asked |
| Slice C removal | ask 2 | asked |
| Phase 3 issue #13633 | — | inferred — justification: `wg-when-deferring-a-capability-create-a`; CTO D8 |

### Split Assessment

- Subsystems touched (slice A): 4: `apps/keyward`, `apps/web-platform` (infra alerts and Inngest), `scripts/`, `knowledge-base/`.
- Planned files (slice A): ~30. Estimated changed lines: ~1,400.
- Thresholds: ≥ 4 subsystem roots, OR > 25 planned files, OR > 800 estimated lines.
- Recommendation: **split, already applied.** The feature is three PRs (A, B, C) plus the deferred #13633.
  - Slice A stays one PR because act 1 (the deploy) must not happen unless its alerts and watcher are armed in the same change, and `knowledge-base/` is docs-only.
  - If slice A grows past 1,800 lines during work, move the watcher and its alert into an A2 PR that merges **before** act 1.

## Files to Create (slice A)

- `apps/keyward/README.md`: what keyward is; the attended apply procedure (custody audit, then apply, then write `DEPLOYED_SHA256`); break-glass.
- `apps/keyward/worker/src/{index,keyward-do,policy,crypto,telemetry}.js`
- `apps/keyward/worker/test/{policy,crypto,keyward-do,telemetry,static}.test.js`, plus `apps/keyward/worker/test/fixtures/canonical.json`
- `apps/keyward/worker/package.json`: test script only, no runtime dependencies.
- `apps/keyward/infra/{main,variables,worker,escrow,tokens,observability,outputs}.tf`, plus `apps/keyward/infra/main.test.sh` (Guard 3)
- `apps/keyward/bin/keyward-admin.ts` and `apps/keyward/bin/keyward-custody-audit.sh`
- `apps/keyward/DEPLOYED_SHA256`
- `apps/web-platform/server/inngest/functions/cron-keyward-deploy-watch.ts`
- `apps/web-platform/test/server/inngest/cron-keyward-deploy-watch.test.ts`
- `knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md`

## Files to Edit (slice A)

- `apps/web-platform/app/api/inngest/route.ts`: register the watcher.
- `apps/web-platform/infra/uptime-alerts.tf`: add `betteruptime_monitor.keyward_health`.
- `apps/web-platform/infra/sentry/issue-alerts.tf`: add `keyward_release` and `keyward_refusal_or_lock`.
- `scripts/encryption-posture-ledger.json`: 2 stores and 4 connections.
- `knowledge-base/engineering/architecture/diagrams/{model,views}.c4`
- `knowledge-base/project/specs/feat-git-data-nbde-unlock/spec.md`: FR1, FR2, FR5, FR8.
- `knowledge-base/operations/expenses.md`

## Acceptance Criteria

Founder-stated check: none was captured. This run continued after a context compaction, under an instruction to ask nothing further, so it was treated as headless per `plan-founder-check.md`.

### Functional Requirements

- [ ] `bun test` in `apps/keyward/worker` passes. The suite covers:
  - the 9-case refusal table;
  - a replay;
  - a counter rollback, which locks;
  - a stale credential, which locks;
  - a heartbeat epoch mismatch, which locks;
  - the concurrent-boot refusal;
  - the rate limit, which gives a timed refusal and no lock;
  - audit-before-return;
  - the window rules: `replace` needs a KEK, `new_kek` needs none, a replayed nonce is refused.
- [ ] The cross-language canonical fixture passes in JS. The shell side is added in slice B.
- [ ] `apps/keyward/infra/main.test.sh` passes: `terraform validate` plus Guard 3.
- [ ] `cron-keyward-deploy-watch.test.ts` passes every Guard 2 mutation row.
- [ ] Act 1 is done:
  - the custody audit output (redacted) is in the PR;
  - `curl -s https://keyward.soleur.ai/health` prints `"status":"ok"`;
  - an unsigned `POST /v1/admin/status` returns 401;
  - a signed `keyward-admin status` shows zero labels;
  - the first watcher run is green.

### Non-Functional Requirements

- [ ] No KEK, passphrase or credential appears in Terraform state, logs or telemetry (Guards 1 and 3).
- [ ] The DO and the escrow bucket are in the EU jurisdiction.
- [ ] `/health` reveals no lock state, labels or counters.
- [ ] The NFR register assessment has been run (`soleur:architecture assess`).

### Quality Gates

- [ ] The ADR-341 ordinal has been re-checked against a freshly fetched `origin/main` before merge.
- [ ] `lint-encryption-posture.py` and `lint-guard-contract.py` are green.
- [ ] The review includes security-sentinel, user-impact-reviewer and observability-coverage-reviewer.
- [ ] CPO sign-off is recorded.

## Test Scenarios

### Acceptance Tests (RED phase targets)

- `unit`: Given an enrolled label with counter 5, when a correctly signed release arrives with counter 5, then it is refused and the label locks (counter rollback).
- `unit`: Given an open window with `new_kek:false, replace:true` and no KEK, when enroll is called, then it is refused.
- `unit`: Given a release that rotated the credential to epoch 3 but was never confirmed:
  - when a release presents the epoch-2 credential, it is accepted (the previous credential, still unconfirmed);
  - when a release presents epoch 1, it is refused and the label locks.
- `unit`: Given a heartbeat from boot A 30 s ago, when a release arrives from boot B, then it is refused as retryable and nothing locks.
- `unit`: Given 6 releases within 24 h, when a 7th arrives, then it gets a timed refusal and an alert, and `locked` stays unset.
- `unit`: Given the audit write throws, when release is called, then the response contains no passphrase.
- `unit`: Given a locked label, when a signed `arm` arrives with an already-used nonce, then it is refused.
- `integration`: Given keyward is deployed (act 1), when `keyward-admin status` runs, then it returns an empty state with a verified signature.
- Slice B, `integration`: the rung-2 rehearsal covers enroll, bind and reboot with `unlock_path=keyward`; the break-glass drill; and an offline `--test-passphrase` on the header image.

### Edge Cases

- Host clock skew above 120 s → refused on timestamp and emitted with `reason=ts_skew`; the reopen falls back to Doppler (slice B).
- An escrow body above 16 MiB → 413.
- An IPv6 source on the prd label → refused with `reason=ip`.
- `/health` while the DO is unreachable → `degraded`, not `ok`.

## Success Metrics

- After slice B, 100% of git-data reopens report `unlock_path=keyward` (Better Stack query by stage), with zero Doppler fallbacks across 3 reboots.
- After slice C, the encryption ledger's git-data key chain lists exactly keyward and R. No unlock credential remains in user_data, Terraform state or Doppler.

## References & Research

- Brainstorm: `knowledge-base/project/brainstorms/2026-12-06-git-data-off-provider-key-release-brainstorm.md`
- Spec: `knowledge-base/project/specs/feat-git-data-nbde-unlock/spec.md`
- Learning: `knowledge-base/project/learnings/security-issues/2026-12-06-key-custody-is-every-copy-not-the-disk.md`
- ADRs: ADR-115, ADR-119, ADR-198, ADR-239, ADR-263, ADR-329, ADR-331
- Issues: #13620, #13633 (phase 3), #13350, #6167, #8620, #13199, #12931, #7992, #13365
- Cloudflare docs: DO data location, data security, limits; Web Crypto; Terraform `workers_script` and `workers_custom_domain` (URLs in Research Insights)
- cryptsetup man pages: luksAddKey, luksKillSlot, reencrypt, open; the age README
