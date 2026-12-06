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

Plan: `knowledge-base/project/plans/2026-12-06-feat-git-data-off-provider-key-release-plan.md` (threat model, CTO rulings D1–D9 and C1–C8, Guards 1–3, alternatives).
Spec: `knowledge-base/project/specs/feat-git-data-nbde-unlock/spec.md`. Operating manual: `apps/keyward/README.md`.

## Context

The git-data host opens its LUKS volume at boot with a passphrase fetched from Doppler by a read token baked into `user_data`. Hetzner can read `user_data`, so the hosting provider holds both the ciphertext and a path to its key (ADR-198 accepted the baked ingest token on a write-only-ceiling test that this token fails; tracked in #8620). The goal is a key that Hetzner alone cannot obtain, released automatically to the real host only, with an audit trail and a kill switch.

## Decision

**keyward**, a Cloudflare Worker plus one SQLite-backed Durable Object class in the EU jurisdiction, releases the passphrase:

1. **Passphrase.** `HMAC-SHA256(KEK, "keyward/v1/passphrase|<label>|<kek_version>")`. The KEK is 32 random bytes created inside the label's DO by an operator-opened window. It is never a Terraform input, output or state attribute, and no module but `label-do.js` touches it (Guard 3, `apps/keyward/infra/main.test.sh`).
2. **Host authentication.** Ed25519 signature by the key enrolled in the window, a gap-tolerant strictly increasing counter (only the last accepted request replays idempotently), and the pinned IPv4. No automatic lock: clone evidence is refused and paged (CTO C1).
3. **Fail closed.** An unreachable control object refuses (503). The audit row, the counter and the cached response commit in one storage transaction before the passphrase is returned (D9).
4. **Operator control.** Ed25519-signed admin envelopes with a nonce and `not_after ≤ 10 min`: a full key, and a lock-only key that can only `lock` (D3, C5). The recovery secret R is held only as age ciphertext to an offline recipient until acknowledged (C3).
5. **Custody.** Whoever can deploy the Worker can read every KEK. So the root `apps/keyward/infra` is applied only from the operator's machine with a deploy token that is never stored in Doppler or GitHub (D2); a custody audit precedes every deploy (D1); and `cron-keyward-deploy-watch` checks every hour that the deployed modules, bindings, workers.dev state, custom domains and invocation-log setting match `main` (Guard 2, C6).
6. **Telemetry.** The DO sends its own Sentry envelopes (allowlisted fields); two `sentry_alert` rules with empty trigger groups page on every release, enrollment, admin action, refusal, clone evidence and watcher finding. A failed send degrades `/health`, which Better Stack watches.

### Implementation decisions taken at work time (#13620)

- **One Durable Object class, `KeywardDO`, not two.** The plan named `KeywardControl` and `KeywardLabel` and also required the binding set to be exactly `{KEYWARD}`. One binding reaches one class, so one class plays both roles by instance name: `_control`, or a label matching `^[a-z0-9][a-z0-9-]{0,31}$` (which cannot spell `_control`). The migration is `new_sqlite_classes = ["KeywardDO"]`.
- **Every signature is verified inside the DO.** Any Pages Function or Worker in the account could bind `KeywardDO` and call it with a forged source IP, so the Worker's routing is not a boundary; the IP pin is defence in depth.
- **`ADMIN_KEYS` ship as `null`** in `worker/src/config.js`, failing every admin call closed. Act 1 therefore starts with a small PR committing the two public keys `keygen` prints; the watcher hashes `main`, so the deploy follows that merge.
- **The deploy uses an explicit minimal environment.** The plan proposed `doppler run --preserve-env`. `keyward-admin deploy` instead reads the five values it needs with `doppler secrets get` (backend credentials, `DOPPLER_TOKEN_TF`, account and zone ids), so a value planted in a Doppler config cannot reach the apply.
- **The watcher token is minted by a short-lived minter** (`cloudflare.minter` provider alias). The long-lived deploy token cannot mint tokens.
- **Not watched: zone-level Workers routes.** The watcher's token is account-scoped (Workers Scripts Read). A zone route would only add an entry hostname to the same hashed code.
- **Ledger:** one store (`keyward.durable_objects`) and four connections. The fifth planned connection, git-data host → keyward, lands with the host client in slice B.
- **Before act 1** the watcher reports `watch_blind` and the health monitor reports down every hour. Both are true; act 1 follows the merge.

## Alternatives considered

Tang/clevis on Hetzner, Tang across providers, a manual push per boot, Hetzner vTPM, narrowing the Doppler token only, a dedicated Cloudflare account, a CI-applied keyward, the v1 clone-prevention machinery, and a Cloudflare-hosted escrow. Each is rejected with its reason in the plan's "Alternative Approaches Considered" table.

## Consequences

- Hetzner alone can no longer obtain the git-data key once slice C removes the Doppler path. Cloudflare, and anyone who can deploy the keyward script, can; that is the stated residual, bounded by the custody audit and the watcher.
- Every release pages. A boot loop is noisy by design.
- A lost Cloudflare account or KEK is recovered through R (break-glass, README), not through Cloudflare.
- Phase 3 (online re-encryption) is deferred to #13633; the git-data LUKS header backup belongs to #13350.
