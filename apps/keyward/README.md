# keyward

keyward releases the git-data LUKS passphrase to the enrolled host only. It replaces the Doppler read token that used to sit in `user_data`. It is a Cloudflare Worker plus one SQLite-backed Durable Object class (`KeywardDO`) in the EU jurisdiction. Design, threat model and alternatives: [ADR-341](../../knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md).

| Path | What |
|---|---|
| `worker/src/` | Worker and DO. `label-do.js` is the only module that touches the KEK. |
| `worker/test/` | `bun test apps/keyward/worker/` (in-memory DO runtime) |
| `infra/` | Terraform root. Applied **only** through `keyward-admin deploy`. `main.test.sh` holds Guard 3 (no KEK in Terraform). |
| `bin/keyward-admin.ts` | Operator CLI: `keygen`, `window`, `lock`, `arm`, `status`, `ack-recovery`, `preflight`, `deploy`, `smoke` |
| `bin/keyward-custody-audit.sh` | Read-only audit of who can change the Worker |

## Custody

Whoever can deploy the Worker can read every KEK, so **deploy custody is KEK custody**. That is why:

- no CI workflow applies `infra/`, and the deploy token is never stored in Doppler or GitHub;
- the KEK is never a Terraform input, output or state attribute;
- every deploy starts with `keyward-custody-audit.sh`. It flags every account token, member (pending invitations included) or account user group that can edit Workers scripts, mint tokens, edit Pages (a Pages Function can bind `KeywardDO`) or edit zone Workers routes and DNS, other than the deploy token, the short-lived minter and the named custodians. Names match case-insensitively. Exit 1 means a flagged holder; exit 2 means it could not measure (a failed or unparseable listing, a nameless permission group or role, or an allowed token that is missing or carries no custody permission); exit 78 means it refused to run with shell tracing on while holding a token. Any of them stops the deploy. It cannot list a custodian's own user API tokens: custodians are trusted not to mint user tokens with Workers or token permissions, and never to store one in Doppler or GitHub.
- the hourly `cron-keyward-deploy-watch` compares the deployed modules with `main`'s `worker/src/` and pages on any difference.

Custodians are listed one per line (member id or email) in `~/.config/keyward/custodians`. A flagged holder is narrowed before the deploy. keyward moved to its dedicated account (`ef4cdddb9aae42cb52055c99a4e8b912`, "Soleur Keyward", founder only) before its first deploy (#13799, ADR-341 amendment 2026-12-09), so the audit runs against that account.

## Files on the operator's machine

Everything lives in `$KEYWARD_HOME` (default `~/.config/keyward`, mode 0700). The CLI refuses any secret file that group or others can read.

| File | Made by | Backup |
|---|---|---|
| `admin-full.key` | `keygen` | password manager |
| `admin-lock.key` | `keygen` | password manager. It can only `lock`, so it can sit on a second device. |
| `age-identity.txt` | `keygen` (post-quantum ML-KEM-768 + X25519; needs age 1.3+) | **offline**, kept apart from the admin keys. Delete the local copy after backing it up. `ack-recovery` reads it from stdin. |
| `state.etag` | `deploy`, after every apply; the ETag is printed first, so record it apart from this machine | none: a lost pin needs `rm -f "$KEYWARD_HOME/state.etag" "$KEYWARD_HOME/state.etag.pending"`, then `--accept-state-etag <etag>` (see below) |
| `state.etag.pending` | `deploy`, when a failed apply changed the state | none: the next deploy refuses until `--accept-state-etag` names exactly this ETag and it is live |
| `custodians` | the operator | none |

**When the pin no longer matches the state and the change is your own** (a re-pin that failed after an apply, a crash, a hand-pushed `errored.tfstate`), there is one recovery, and every refusal and post-apply message that can lead here names it: compare the live ETag the refusal prints with your off-machine record; only if this change is yours, `rm -f "$KEYWARD_HOME/state.etag" "$KEYWARD_HOME/state.etag.pending"` and deploy again with `--accept-state-etag <live ETag>`. If a failed apply left `infra/errored.tfstate` (a state terraform could not upload; it holds secret values), push it first (`terraform state push errored.tfstate` in `infra/`, with deploy's backend credentials), `shred -u` it, then recover as above. The off-machine record is **only** the ETag this machine printed at `== applied; the state is now …` (its re-pin), or a `preflight` line taken before the change whose `state.status` is `pass` and `state.pinned` is `true`. A `preflight` whose state step refused is never a record: it shows the live ETag under suspicion, reported as `state.liveEtag` (never `state.etag`).

## Deploy token lifecycle

The deploy token and the minter are **account-owned** tokens on the dedicated account, minted for one day per deploy and revoked after every attempt, so no write-capable keyward credential stays on disk between deploys.

| Name | Account grants (no zone grant) |
|---|---|
| `keyward-deploy-<yyyymmdd>` | Workers Scripts Write, Account API Tokens Read, Account Settings Read (the custody audit also lists account user groups; if Cloudflare refuses that listing the audit exits 2 and the deploy stops) |
| `keyward-minter-<yyyymmdd>` | Account API Tokens Write (only when the watcher token is created or rotated) |

An agent mints them through the founder's Playwright dashboard session, and the value never enters the page, a tool result or the transcript:

1. `git fetch origin main && test "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" && git diff --quiet origin/main -- apps/keyward/bin`, then `sha256sum -c apps/keyward/bin/keyward-browser.sha256` (the manifest sits beside the scripts, so it only means something on an unmodified `main`), and check that the archived sink `knowledge-base/project/specs/archive/20261127-221105-feat-one-shot-12931-phase5-token-remint/p5-sink.py` hashes to `67d960eb4bbfe73165019f89fbdf0c4ca39b89dcca7333821954fa28d9cbe94a`.
2. `umask 077; mkdir -p "$XDG_RUNTIME_DIR/keyward"; python3 -I <sink> --out "$XDG_RUNTIME_DIR/keyward/deploy-token"` (or `minter-token`); it prints the one-shot `url=`. The tokens live on the runtime tmpfs, never in `$KEYWARD_HOME`: the sink refuses any path inside a git work tree, and a home directory can be one. `deploy` reads the deploy token from `KEYWARD_DEPLOY_TOKEN_FILE="$XDG_RUNTIME_DIR/keyward/deploy-token"` and the minter from `--minter-token-file "$XDG_RUNTIME_DIR/keyward/minter-token"`, and refuses any other path (before reading it) and any value not shaped like a Cloudflare API token.
3. Run `apps/keyward/bin/keyward-mint.js` through `browser_run_code_unsafe` with the name, its exact account group set, the expiry and that URL. It refuses any other account, name, grant set or expiry, posts from Node, reads the policy back and hands the value to the sink; on any failure it deletes what it created. It returns only an id prefix and a status.
4. After the attempt, `deploy` has already unlinked the token files it read (a refusal before the read, such as the git check, leaves them); check they are gone, then `keyward-revoke.js` deletes each token by its id8 and exact name and re-lists. With only `account_id` it lists the remaining `keyward-*` names and id8s without deleting (to recover a lost id8). A pinned legacy mode accepts the main account only for exactly `0fe6ae8e`/`keyward-deploy` and `bfc6ab6d`/`keyward-minter` (CTO ruling D3).

Never paste a token into a `!` command or a chat, and never put one in Doppler.

## Deploy

One operator applies at a time: the R2 backend has no lock file.

1. The public admin keys must be on `main`. `ADMIN_KEYS` in `worker/src/config.js` shipped `null` until act 1 (#13670), which fails every admin call closed. After a `keygen` that replaces the keys, a small PR commits the two public keys `keygen` printed. The watcher hashes `main`, so deploy only after that PR merges.
2. Before minting, an agent may run `bun --no-env-file apps/keyward/bin/keyward-admin.ts preflight` from the repository root. It runs deploy's own checks with no terminal and deletes nothing. It reads no keyward key or token file; its state step reads the state-backend R2 credentials (write-capable) from Doppler `soleur-infra-privileged/prd` with the caller's own Doppler identity (residual: an agent that can run preflight holds a key that can write the state). It prints one JSON line `{preflight,env,git,account,pq,state}`: each check is `{status,reason?}` with status `pass`, `refused`, `unmeasured` or `skipped`, and `state` also carries `pinned`, `etag` and `lastModified`. When the state step refuses, `etag` and `lastModified` stay `null` and the live ETag is reported as `liveEtag` (with `liveLastModified`): it is the ETag being refused, never an off-machine record. The environment check stops everything; git, account and pq stop at the first that does not pass; the state step always runs, so its ETag is reported even when the checkout is behind `main`. The worst verdict wins: exit 1 if any check refused, else 2 if any could not be measured (a missing `curl`, `git` or `doppler` included), else 0.

   Then, from the root of a checkout of `main` with no changed tracked file and nothing changed or ignored under `apps/keyward`:

   ```bash
   KEYWARD_DEPLOY_TOKEN_FILE="$XDG_RUNTIME_DIR/keyward/deploy-token" \
     bun --no-env-file apps/keyward/bin/keyward-admin.ts deploy
   ```

   `deploy` requires `KEYWARD_DEPLOY_TOKEN_FILE` (there is no default path) and removes the token files it read on every exit path.

   `deploy` checks that HEAD is `origin/main` (after a fetch whose exit status is checked) and that the admin keys are committed. It refuses a working directory other than the repo root, any changed tracked file in the checkout (and any tracked file whose index bits hide edits: skip-worktree or assume-unchanged), any `.env*` at the root, any changed or ignored file under `apps/keyward`, and any file in `infra/` ending in `.tfvars` or `.tfvars.json`, deletes `infra/.terraform` so `init` starts clean, and runs Terraform with `TF_CLI_CONFIG_FILE`, `AWS_CONFIG_FILE` and `AWS_SHARED_CREDENTIALS_FILE` set to `/dev/null` and `HOME` set to the private plan directory. These are drift checks: code already running in the process (a `bunfig.toml` preload) is outside what they can catch. It verifies the deploy token, runs the custody audit, builds a **minimal** environment for Terraform (backend credentials, `doppler_token_tf`, the deploy token, and nothing else from Doppler; the account id is the committed constant, which `deploy` checks against Doppler `KEYWARD_CF_ACCOUNT_ID`), and plans into a private 0700 directory outside the repo (removed on exit, Ctrl-C included). Before `init` it refuses unless its own `fetch` and a `curl --curves X25519MLKEM768` handshake to `https://keyward.soleur-keyward.workers.dev` both negotiate the hybrid post-quantum group, and unless the state object is the one it last wrote (`state.etag`; with no pin, there must be no object at `keyward/terraform.tfstate` and none at `env:/<workspace>/keyward/terraform.tfstate`). It refuses a plan that deletes, replaces or forgets the keyward script or changes its DO migrations; the script also carries `prevent_destroy`. Then it shows the plan, asks you to type `deploy keyward`, re-checks that the state is still the one the guard saw, applies (with SIGHUP ignored, so a closed terminal cannot kill Terraform mid-apply), prints the new state ETag and re-pins it, checks the PQ handshake again until `/health` answers 200 and runs `smoke`. `smoke` sends one unsigned status call, which pages one `refusal` by design, checks that `telemetry_failures` did not rise, and prints a JSON summary.

   The plan text proposed `doppler run --preserve-env`. `deploy` reads the values it needs with `doppler secrets get` instead, so a value planted in a Doppler config cannot reach this apply.
   An agent checks whether an apply happened without the operator's relay: `curl -sS -o /dev/null -w '%{http_code}' https://keyward.soleur-keyward.workers.dev/health` answers 404 before the first apply (the workers.dev route does not exist yet) and 200 after it.
3. The web container reads `KEYWARD_WATCH_CF_TOKEN` from Doppler only when web-platform deploys, so after the first deploy (or a watcher-token rotation) the watcher stays `watch_blind cause=config` until the next web-platform deploy. Then fire it instead of waiting for the hour: `soleur:trigger-cron --event cron/keyward-deploy-watch.manual-trigger`. The trigger only answers 202. Every run logs one Better Stack line `keyward_watch_verdict verdict=… trigger=… event_id=…`; read it with `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 2h --grep keyward_watch_verdict` (rows are double-encoded JSON: decode with `jq -r '.raw | fromjson | .message'`), and read the issues in Sentry Discover with `component:keyward`. The first run after any deploy, the operator's own included, pages `deploy_seen` once (every deployment in the last hour pages); after that a clean run logs `verdict=green` and opens no `component=keyward` issue.

### Creating or rotating the watcher token (first deploy; then yearly)

`keyward_watch` (read-only: account Workers Scripts Read and Pages Read on the dedicated account, no zone grant; written to Doppler `prd` as `KEYWARD_WATCH_CF_TOKEN`; the watcher reads the account id from code, so there is no account or zone id key) expires on `watch_token_expires_on`. Creating or rotating it needs a token that can mint tokens. The deploy token cannot, by design. So:

1. Mint `keyward-minter-<yyyymmdd>` as above.
2. `KEYWARD_DEPLOY_TOKEN_FILE="$XDG_RUNTIME_DIR/keyward/deploy-token" bun --no-env-file apps/keyward/bin/keyward-admin.ts deploy --minter-token-file "$XDG_RUNTIME_DIR/keyward/minter-token"`. The custody audit allows it for this run only.
3. Revoke it with `keyward-revoke.js` and `shred -u` the file.

To rotate, raise `watch_token_expires_on` in a PR, merge it, and repeat steps 1 to 3.

## Operating

```bash
A=apps/keyward/bin/keyward-admin.ts
bun $A status                                   # labels, counters, last releases, lock state
bun $A window --label prd --minutes 20 --pin-ipv4 <git-data IPv4>   # attended: type the label
bun $A lock --lock-key --reason "suspected clone"  # stops every release
bun $A arm                                      # full key only; attended: type arm
pass show keyward/age-identity | bun $A ack-recovery --label prd   # needs age 1.3+ (post-quantum identity)
```

Agent-safe: `lock --lock-key`, which runs without a terminal and needs only the lock-only key (it can do nothing but lock), and `preflight`, which reads no keyward key or token file (it does read the write-capable state-backend R2 keys from Doppler as the caller). `status` also runs without a terminal but signs with the full key (CTO D3), so it is operator-only. `window`, `arm`, `ack-recovery` and `deploy` ask for typed input; that only guards against accidents, because the real custody controls are the `admin-full.key`, `deploy-token` and age-identity files, which must stay out of any agent's reach. Every command refuses a `KEYWARD_URL` other than the committed ORIGIN. Exit codes: 0 done, 1 error (after an apply the message starts `applied, `: the Worker is live, re-run `smoke`), 2 `preflight` could not measure, 3 keyward refused (one JSON line `{"error":"refused","status":N,"reason":"..."}` on stderr), 64 bad command line. Only the labels `prd` and `rehearsal` exist; every label but `rehearsal` needs `--pin-ipv4`.

- **Steady-state replace.** Open a `prd` window (`--expect-kek` when the label already has a KEK, which is the normal case after the first enrollment), then run the git-data replace. In slice B the replace job will refuse unless `/v1/window-open?label=prd` is `true`; in slice A nothing consumes that endpoint yet. The new host enrolls inside the window; enrolling consumes the window and pages. Then run `ack-recovery`: it decrypts the new R with the age identity, checks it against the enrolled hash, shows R once as one line of base64 (32 raw bytes, 44 characters), and acknowledges only after you paste it back and its hash matches. Save that base64 line in the password manager. If the label still holds an unacknowledged R, a new enrollment is refused (409 `recovery_unacked`) unless the window was opened with `--discard-unacked-recovery`; `/health` degrades when an R stays unacknowledged for 24 hours.
- **Clone or refusal page.** `lock --lock-key` first, then investigate with `status`. `arm` only when the cause is understood.
- **Break-glass (keyward or KEK lost).** Take R from the password manager (base64: decode it to the 32-byte key file), run a rung-2 replace with R in `user_data` tagged `break-glass`, then open an `expect_kek:false` window (after a fresh deploy if the Cloudflare account was lost) so the host binds new key material. Acknowledge the new R.

## Telemetry

The DO sends Sentry events itself (plain fetch, allowlisted fields only). `release`, `enroll` and `admin` events are warnings; `refusal`, `clone_evidence` and `control_unreachable` are errors. A failed send marks `/health` degraded for an hour, and Better Stack pages on that. Invocation logs are off, so request bodies are never logged.

### Triage

- **Never archive a keyward issue; resolve it.** Every boot pages a `release` issue for `prd`. Archiving that issue silences the clone detector for the Hetzner-alone case.
- **`watch_blind`**: the watcher could not measure, which is never a match. Fix the cause it names, then re-run it with the manual trigger above.
- **`deploy_mismatch`**: what Cloudflare runs is not what `main` says. Lock first (`lock --lock-key`), then compare `status` and the issue's `cause` and `detail`.
- **`/health` degraded**: run `status`. A recovery secret listed in `recovery_pending` for more than 24 hours means an R is still unacknowledged (run `ack-recovery`); a recent `telemetry_failures.last_at` means a Sentry send failed; a label in `recovery_unreachable` means `_control` could not read that label's escrow state; otherwise `_control` was unreachable.
- Until slice C removes the Doppler path, `terraform apply -replace=random_password.git_data_luks` in the web-platform root still destroys access to the git-data volume (ADR-198). keyward does not change that.
