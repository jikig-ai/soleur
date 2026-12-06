# keyward

keyward releases the git-data LUKS passphrase to the enrolled host only. It replaces the Doppler read token that used to sit in `user_data`. It is a Cloudflare Worker plus one SQLite-backed Durable Object class (`KeywardDO`) in the EU jurisdiction. Design, threat model and alternatives: [ADR-341](../../knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md).

| Path | What |
|---|---|
| `worker/src/` | Worker and DO. `label-do.js` is the only module that touches the KEK. |
| `worker/test/` | `bun test apps/keyward/worker/` (in-memory DO runtime) |
| `infra/` | Terraform root. Applied **only** through `keyward-admin deploy`. `main.test.sh` holds Guard 3 (no KEK in Terraform). |
| `bin/keyward-admin.ts` | Operator CLI: `keygen`, `window`, `lock`, `arm`, `status`, `ack-recovery`, `deploy`, `smoke` |
| `bin/keyward-custody-audit.sh` | Read-only audit of who can change the Worker |

## Custody

Whoever can deploy the Worker can read every KEK, so **deploy custody is KEK custody**. That is why:

- no CI workflow applies `infra/`, and the deploy token is never stored in Doppler or GitHub;
- the KEK is never a Terraform input, output or state attribute;
- every deploy starts with `keyward-custody-audit.sh`. It flags every account token or member that can edit Workers scripts, mint tokens, edit Pages (a Pages Function can bind `KeywardDO`) or edit zone Workers routes and DNS, other than the deploy token, the short-lived minter and the named custodians. Exit 1 means a flagged holder; exit 2 means it could not measure. Either one stops the deploy.
- the hourly `cron-keyward-deploy-watch` compares the deployed modules with `main`'s `worker/src/` and pages on any difference.

Custodians are listed one per line (member id or email) in `~/.config/keyward/custodians`. A flagged holder is narrowed before the deploy. If that is impossible, keyward moves to a dedicated account, which is an operator decision.

## Files on the operator's machine

Everything lives in `$KEYWARD_HOME` (default `~/.config/keyward`, mode 0700). The CLI refuses any secret file that group or others can read.

| File | Made by | Backup |
|---|---|---|
| `admin-full.key` | `keygen` | password manager |
| `admin-lock.key` | `keygen` | password manager. It can only `lock`, so it can sit on a second device. |
| `age-identity.txt` | `keygen` | **offline**, kept apart from the admin keys. Delete the local copy after backing it up. `ack-recovery` reads it from stdin. |
| `deploy-token` | the operator, in the dashboard | none: a lost token is re-minted |
| `custodians` | the operator | none |

## Deploy token lifecycle

1. In the Cloudflare dashboard (Soleur account), create a token named `keyward-deploy` with exactly:
   - Account: Workers Scripts Edit, Account API Tokens Read, Account Settings Read (for the custody audit);
   - Zone `soleur.ai`: Workers Routes Edit.
   - Expiry: 90 days.
2. Save it with `umask 077; $EDITOR ~/.config/keyward/deploy-token`. Never paste it into a `!` command or a chat, and never put it in Doppler.
3. When it expires or is lost, create a new one and overwrite the file. Nothing else changes.

## Deploy

One operator applies at a time: the R2 backend has no lock file.

1. The public admin keys must be on `main`. `ADMIN_KEYS` in `worker/src/config.js` ships `null`, which fails every admin call closed. After the first `keygen`, a small PR commits the two public keys `keygen` printed. The watcher hashes `main`, so deploy only after that PR merges.
2. From a checkout of `main` with no local changes under `apps/keyward`:

   ```bash
   bun apps/keyward/bin/keyward-admin.ts deploy
   ```

   `deploy` checks that HEAD is `origin/main` and that the admin keys are committed. It verifies the deploy token, runs the custody audit, builds a **minimal** environment for Terraform (backend credentials, `doppler_token_tf`, the account and zone ids, the deploy token, and nothing else from Doppler), plans, shows the plan, asks you to type `deploy keyward`, applies, deletes the plan file and runs `smoke`.

   The plan text proposed `doppler run --preserve-env`. `deploy` reads the five values it needs with `doppler secrets get` instead, so a value planted in a Doppler config cannot reach this apply.
3. The watcher's next hourly run must be green.

### Creating or rotating the watcher token (first deploy; then yearly)

`keyward_watch` (Workers Scripts Read, written to Doppler `prd` as `KEYWARD_WATCH_CF_TOKEN`) expires on `watch_token_expires_on`. Creating or rotating it needs a token that can mint tokens. The deploy token cannot, by design. So:

1. Create a short-lived token (1 day) with Account API Tokens Edit, and save it with mode 0600.
2. `bun apps/keyward/bin/keyward-admin.ts deploy --minter-token-file <path>`. The custody audit allows it for this run only.
3. Revoke the minter token in the dashboard, then delete the file.

To rotate, raise `watch_token_expires_on` in a PR, merge it, and repeat steps 1 to 3.

## Operating

```bash
A=apps/keyward/bin/keyward-admin.ts
bun $A status                                   # labels, counters, last releases, lock state
bun $A window --label prd --minutes 20 --pin-ipv4 <git-data IPv4>   # before a git-data replace
bun $A lock --lock-key --reason "suspected clone"  # stops every release
bun $A arm                                      # full key only
pass show keyward/age-identity | bun $A ack-recovery --label prd
```

- **Steady-state replace.** Open a `prd` window (`--expect-kek` when the label already has a KEK, which is the normal case after the first enrollment), then run the git-data replace. The replace job refuses unless `/v1/window-open?label=prd` is `true`. The new host enrolls inside the window; enrolling consumes the window and pages. Then run `ack-recovery`: it decrypts the new R with the age identity, checks it against the enrolled hash, shows R once and acknowledges after you type `saved`.
- **Clone or refusal page.** `lock --lock-key` first, then investigate with `status`. `arm` only when the cause is understood.
- **Break-glass (keyward or KEK lost).** Take R from the password manager, run a rung-2 replace with R in `user_data` tagged `break-glass`, then open an `expect_kek:false` window (after a fresh deploy if the Cloudflare account was lost) so the host binds new key material. Acknowledge the new R.

## Telemetry

The DO sends Sentry events itself (plain fetch, allowlisted fields only). `release`, `enroll` and `admin` events are warnings; `refusal`, `clone_evidence` and `control_unreachable` are errors. A failed send marks `/health` degraded for an hour, and Better Stack pages on that. Invocation logs are off, so request bodies are never logged.
