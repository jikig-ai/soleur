---
title: Off-provider authenticated key release for git-data LUKS (keyward)
status: active
date: 2026-12-06
issue: 13620
amends: none
supersedes: none
related_adrs: [ADR-068, ADR-149, ADR-152, ADR-198, ADR-241, ADR-329]
related_runbooks: []
---

# ADR-341: Off-provider authenticated key release for git-data LUKS (keyward)

Plan: `knowledge-base/project/plans/archive/20261207-112020-2026-12-06-feat-git-data-off-provider-key-release-plan.md` (threat model, CTO rulings D1–D9 and C1–C8, Guards 1–3, alternatives).
Spec: `knowledge-base/project/specs/archive/20261207-112020-feat-git-data-nbde-unlock/spec.md`. Operating manual: `apps/keyward/README.md`.

## Context

The git-data host opens its LUKS volume at boot with a passphrase fetched from Doppler by a read token baked into `user_data`. Hetzner can read `user_data`, so the hosting provider holds both the ciphertext and a path to its key (ADR-198's 2026-09-18 amendment, #8210, accepted that baked read token's reach to `GIT_DATA_LUKS_KEY` by design for the boot-time reopen; the per-source token work was #7772). The goal is a key that Hetzner alone cannot obtain, released automatically to the real host only, with an audit trail and a kill switch.

## Decision

**keyward**, a Cloudflare Worker plus one SQLite-backed Durable Object class in the EU jurisdiction, releases the passphrase:

1. **Passphrase.** `HMAC-SHA256(KEK, "keyward/v1/passphrase|<label>|<kek_version>")`. The KEK is 32 random bytes created inside the label's DO by an operator-opened window. It is never a Terraform input, output or state attribute, and no module but `label-do.js` touches it (Guard 3, `apps/keyward/infra/main.test.sh`).
2. **Host authentication.** Ed25519 signature by the key enrolled in the window, a gap-tolerant strictly increasing counter, and the pinned IPv4. Resending the last accepted request is answered (the passphrase is re-derived, nothing is written) only after the same control and lock checks as a fresh request, and it pages as `release`/`replay`, at most once a minute per label with a repeat count, because a captured request can be resent (an enroll retry is paged the same way). No automatic lock: clone evidence is refused and paged (CTO C1).
3. **Fail closed.** An unreachable control object refuses (503). The audit row and the counter commit in one storage transaction before the passphrase is returned (D9). The control read happens before the label's state is read, and the transaction re-reads that state and aborts (503 `conflict`, retryable) if another request changed it, so concurrent requests cannot move the counter backwards or restore an old host key. A lock stops every release, enrollment and window that reads `_control` after the lock commits.
4. **Operator control.** Ed25519-signed admin envelopes with a nonce and `not_after ≤ 10 min`: a full key, and a lock-only key that can only `lock` (D3, C5). The recovery secret R is held only as age ciphertext to an offline recipient until acknowledged (C3). That recipient is post-quantum (hybrid ML-KEM-768 + X25519, age 1.3+; amendment 2026-12-08 below).
5. **Custody.** Whoever can deploy the Worker can read every KEK. So the root `apps/keyward/infra` is applied only from the operator's machine with a deploy token that is never stored in Doppler or GitHub (D2); a custody audit precedes every deploy (D1); and `cron-keyward-deploy-watch` checks every hour that the deployed modules, the exact binding tuple, workers.dev state, custom domains and invocation-log setting match `main`; that the active deployment is one version at 100%; that the KeywardDO namespace is owned by `keyward`; that no other Worker script or Pages project binds it; and that no zone route covers the keyward hostname. Any deployment created since 65 minutes before the run's scheduled tick pages as `deploy_seen` (consecutive runs overlap however late either starts), attended or not, so a deploy that is reverted within the hour is still seen (Guard 2, C6). A Sentry cron monitor reports a watcher that stops running.
6. **Telemetry.** The DO sends its own Sentry envelopes (allowlisted fields); two `sentry_alert` rules with empty trigger groups page on every release, enrollment, admin action, refusal, clone evidence and watcher finding. A failed send degrades `/health`, which Better Stack watches.

### Implementation decisions taken at work time (#13620)

- **One Durable Object class, `KeywardDO`, not two.** The plan named `KeywardControl` and `KeywardLabel` and also required the binding set to be exactly `{KEYWARD}`. One binding reaches one class, so one class plays both roles by instance name: `_control`, or a label matching `^[a-z0-9][a-z0-9-]{0,31}$` (which cannot spell `_control`). The migration is `new_sqlite_classes = ["KeywardDO"]`.
- **Every signature is verified inside the DO.** Any Pages Function or Worker in the account could bind `KeywardDO` and call it with a forged source IP, so the Worker's routing is not a boundary; the IP pin is defence in depth.
- **`ADMIN_KEYS` shipped as `null`** in `worker/src/config.js` until act 1 (#13670), failing every admin call closed. Act 1 therefore started with a small PR committing the two public keys `keygen` prints; the watcher hashes `main`, so the deploy follows that merge.
- **The deploy uses an explicit minimal environment.** The plan proposed `doppler run --preserve-env`. `keyward-admin deploy` instead reads the five values it needs with `doppler secrets get` (backend credentials, `DOPPLER_TOKEN_TF`, account and zone ids), so a value planted in a Doppler config cannot reach the apply.
- **The watcher token is minted by a short-lived minter** (`cloudflare.minter` provider alias). The long-lived deploy token cannot mint tokens.
- **Zone routes are watched.** A route on the keyward hostname takes precedence over the custom domain and can run other code in front of it, so the watch token also has zone Workers Routes Read (plus account Pages Read for the foreign-binder scan), and its Doppler config carries `KEYWARD_WATCH_CF_ZONE_ID`.
- **Ledger:** one store (`keyward.durable_objects`) and four connections. The fifth planned connection, git-data host → keyward, lands with the host client in slice B.
- **Before act 1** the Better Stack monitor holds one open incident (keyward is not deployed) and the watcher raises `watch_blind cause=config` on every hourly run, because Sentry alerts with an empty trigger group re-notify on each event. Both are true; act 1 follows the merge, and the watcher needs a web-platform deploy after act 1 to read its new Doppler values.

## Alternatives considered

Tang/clevis on Hetzner, Tang across providers, a manual push per boot, Hetzner vTPM, narrowing the Doppler token only, a dedicated Cloudflare account, a CI-applied keyward, the v1 clone-prevention machinery, and a Cloudflare-hosted escrow. Each is rejected with its reason in the plan's "Alternative Approaches Considered" table.

## Consequences

- Hetzner alone can no longer obtain the git-data key once slice C removes the Doppler path. Cloudflare, and anyone who can deploy the keyward script, can; that is the stated residual, bounded by the custody audit and the watcher.
- Every release pages. A boot loop is noisy by design.
- A lost Cloudflare account or KEK is recovered through R (break-glass, README), not through Cloudflare. R is escrowed as base64 of its 32 bytes, checked by paste-back.
- **Residuals, recorded at review (#13620):** an enrollment window does not bind the host key, because the new host creates its key at boot and pre-seeding it through `user_data` would hand it to Hetzner; a script or Pages Function that binds `KeywardDO` and forges the source IP can therefore enroll inside an open window. That is detected, not prevented: the enrollment pages, and the hourly watcher scans every script and Pages project for a binding (configuration, not live state). The refusal throttle is per isolate, so a distributed flood still reaches Sentry at a reduced rate. Guard 3 (`apps/keyward/infra/main.test.sh`) states its own residuals in its header.
- Phase 3 (online re-encryption) is deferred to #13633; the git-data LUKS header backup belongs to #13350.

## Amendment 2026-12-08: post-quantum recovery recipient (act 1, #13670)

The age identity that R is encrypted to is a hybrid ML-KEM-768 + X25519 key, not classic X25519. R's ciphertext can be captured in transit or from storage today and decrypted later, so its confidentiality has to outlast a quantum computer; the hybrid keeps classic X25519's strength if ML-KEM is broken. It was cheap to adopt before the first enrollment and would have needed a re-enrollment afterwards. Consequences: `keygen` requires age 1.3 or newer and accepts only an `age1pq1` recipient; the armored ciphertext of the 32-byte R is 2,360 bytes (classic: 385), so `maxAgeRBytes` rises to 4096 and `maxBodyBytes` to 8192; slice B's host needs age 1.3+ to encrypt R (Ubuntu 24.04's packaged age is older, so slice B ships a pinned binary).

Slice B must also carry these requirements, or the upgrade buys nothing (tracked in #13762):

- **The release client negotiates hybrid post-quantum TLS or fails closed.** `/v1/release` returns the passphrase in plaintext JSON under TLS alone, and a captured classical-TLS response, together with an old copy of the LUKS header (Hetzner holds the disk), stays useful until online re-encryption (#13633): rotating the KEK changes only a keyslot passphrase. The host's client must offer `X25519MLKEM768` with no classical fallback (curl on OpenSSL 3.5+ with `--curves X25519MLKEM768`; Ubuntu 24.04 ships OpenSSL 3.0, which cannot negotiate it, so slice B pins that client as it pins age); the volume's confidentiality against a future quantum attacker rests on that, not on the recipient alone. Boot then depends on Cloudflare continuing to accept that group, and, once slice C removes the Doppler path, the only fallback is break-glass, which spends R (C3); slice B records that failure path, and names where the pinned age and curl come from, how they are verified and who patches their CVEs, since they handle the passphrase and R in plaintext.
- **The recipient nearly fills `user_data`.** It is 1,959 characters (classic: 62), about 1,720 B once gzipped and base64-encoded, and `git-data-userdata-budget.sh` measured 1,964 B of headroom under the 32 KiB cap on 2026-12-08. That leaves about 230–245 B (the budget varies by a few bytes per render) for the enroll unit, the keyward client and the pinned age and curl, which is not enough. Slice B delivers the recipient by another path or makes room first.
- **The recipient never travels through Cloudflare or keyward.** Today a recipient swapped in `user_data` shows up at `ack-recovery`, because the operator's identity cannot decrypt the ciphertext. A recipient fetched from keyward would let whoever can deploy keyward hand the host their own recipient, decrypt R, and re-encrypt it to the operator's real recipient in `status`, passing both the decrypt and the `r_sha256` check. The Custody decision (item 5 above) already concedes that a deployer can read every KEK; what this adds is that R outlives a KEK rotation and a re-deploy, and that `ack-recovery` would pass.

The Ed25519 admin keys stay. A signature protects no confidentiality and every envelope expires within 10 minutes, so nothing captured today becomes useful later. The residual is forward-looking: once a quantum computer can break Ed25519, the committed public full key yields its private half, so the admin keys must move to a post-quantum signature (ML-DSA) before that point, whatever the Workers runtime offers natively by then. Today ML-DSA would add a third-party crypto library to the custody-critical Worker. `keygen` makes the admin keys and the age identity together and refuses to overwrite either, so that migration needs an admin-keys-only rotation (#13762).
