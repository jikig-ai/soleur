---
category: infrastructure
tags: [cloudflare, service-token, rotation, terraform]
date: 2026-03-21
---

# Cloudflare Access Service Token Rotation

The `github-actions-deploy` service token in `apps/web-platform/infra/tunnel.tf` authenticates GitHub Actions deploys through the Cloudflare Tunnel. It expires after 8760 hours (~1 year). When expired, deploys fail with HTTP 403 from Cloudflare Access.

## Monitoring

Two layers of monitoring are in place:

1. **Terraform notification policy** (`cloudflare_notification_policy.service_token_expiry`) sends an email alert 7 days before expiry. This is the primary alert. A notification policy covers only its own account's tokens, so the ADR-329 `tunnel` phase recreates it on the Soleur account (#12937).
2. **Inngest function** `event-cf-token-expiry-check` (`apps/web-platform/server/inngest/functions/event-cf-token-expiry-check.ts`) checks the Cloudflare API and creates a GitHub issue when the token is within 30 days of expiry. This is the backup. It lists tokens in Doppler `CF_ACCOUNT_ID`, so it does not see the Soleur-account tokens until that `prd` value moves, which is a recorded decision in Phase 3 step 1 of `cloudflare-account-migration.md`.

## Rotation Procedures

> **#9294 / ADR-241 D10 — the token is no longer a Terraform resource.** `cloudflare_zero_trust_access_service_token.deploy`
> was forgotten from state (`removed { destroy = false }`) so its `client_secret` leaves the Tier-A-readable state, and the
> two root outputs that carried the pair are deleted. The older procedures that edited the resource (`duration`,
> `client_secret_version`) or ran `terraform apply -replace=...service_token.deploy` and piped `terraform output -raw
> access_service_token_client_*` into `gh secret set` NO LONGER APPLY and are removed: re-declaring the resource mints a
> brand-new token whose secret is in no Doppler project, and `-replace` of it is forbidden (tests/scripts/test-deploy-access-token-forget.sh
> pins both). Each step below is OWNER-NAMED: an agent runs a step only after the owner names the exact command; a menu
> answer is not authorization. Full chain and rationale for the holders: the archived plan
> `knowledge-base/project/plans/archive/20261019-163644-2026-10-15-feat-g1-webhook-trio-tier-b-plan.md`, §Owner-named command chain.

Where the pair lives: Doppler `soleur-infra-privileged/prd` and `soleur-deploy-channel/prd` (`CF_ACCESS_CLIENT_ID`,
`CF_ACCESS_CLIENT_SECRET`); the privileged copy is exported to every Tier-B job by the loader (`.github/actions/infra-credentials`).
The token's id (not secret) is the committed constant `local.deploy_service_token_ids` in `apps/web-platform/infra/tunnel.tf`;
the deploy application's policy admits exactly those ids.

**Merging the code does not rotate anything.** A rotation is its own owner-named `--apply` run, never delegated to an agent's
work, review or ship step. Running a rotation also does not retire the four tier-a rows of `tests/scripts/trio-baseline.tsv` for
`cf-access-deploy-token-mint`: those retire only when the script's literal readback and its test stub stop matching (#13805, fuse 2027-01-31).

### Routine rotation: in-place `/rotate` (#9294)

The routine path is Cloudflare's native rotation, driven by `apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh --rotate-secret`.
It calls `POST /accounts/{account_id}/access/service_tokens/{id}/rotate` on the committed token id. Cloudflare keeps the token id and
the client id and issues a new client secret; the previous secret stays accepted until `previous_client_secret_expires_at`. Because the
admitted id does not change, `local.deploy_service_token_ids` and the Access policy do not change and no `[ack-deploy-policy]` PR is
needed. The script's expiry bounds (one hour to thirty days ahead) are its own policy, mirroring the dashboard; a direct API call that
omits the expiry revokes the previous secret at once.

1. **Stage the rotation token safely.** The loader exports every name of `soleur-infra-privileged/prd` to every Tier-B job, and an
   Access Service Tokens Edit token can rotate or delete any service token in the account. So: mint it in Cloudflare with only
   Access: Service Tokens Edit, an `expires_on` about 2 hours out and a client-IP restriction; stage it as `CF_API_TOKEN_ACCESS_ROTATE`
   (or `_NEXT`; both present refuses) in `soleur-infra-privileged/prd` by `read -rs` piped to
   `doppler secrets set CF_API_TOKEN_ACCESS_ROTATE --silent --no-interactive -p soleur-infra-privileged -c prd >/dev/null 2>&1`
   (never argv, never a `!` prefix); dispatch no Tier-B workflow while it is staged. Never stage it in `soleur/prd_terraform`, and
   never export `CF_API_TOKEN` where the script runs (`reason=ambient-token-present`).
2. **Dry run.** Read-only: `cf-access-deploy-token-mint.sh --rotate-secret --expires-at <RFC3339Z>`. It proves both holders carry
   the same pair (`reason=current-pair-skewed` otherwise), reads the live token by its committed id and checks name, `enabled` and
   client id (`reason=token-target-mismatch`), prints the `hazard=one-previous-secret` banner and two `would-write ... names=CF_ACCESS_CLIENT_SECRET`
   lines, and ends `verdict=dry-run`. An expiry under one hour refuses as `reason=expiry-too-soon`.
3. **Rotate.** `Operator-authorizes:` the same command with `--apply`. Before the POST it probes each holder with a same-value write and
   digest readback (`reason=write-probe-failed` stops it with nothing rotated; same-value writes fire nothing, because no Doppler webhook
   exists and the only sync, `soleur/ci`, carries no deploy-channel name, measured 2026-12-09). It then rotates once and writes only
   `CF_ACCESS_CLIENT_SECRET`, holder 1 then holder 2, each digest-verified, and ends `verdict=ok ... written=2`. From the POST to the last
   write it ignores INT, TERM, HUP and QUIT: stop a running `--apply` only with `kill -9` from another terminal. A
   `warn=secret-not-header-safe` line means the new secret was stored but must be canaried before the expiry.
4. **Revoke the rotation token.** Delete it in Cloudflare, delete the staged name, and confirm with a names-only listing of the holder
   that neither `CF_API_TOKEN_ACCESS_ROTATE` nor its `_NEXT` remains.
5. **Probe.** Canary through the deploy path while the overlap is open (a `mode=redeploy` dispatch of `git-data-cutover.yml` is its own
   owner-named command). After the expiry, the old pair must be denied at Access (HTTP 403) and the new pair must deploy.

**One-previous-secret hazard.** Cloudflare keeps one previous secret. Whether a second `/rotate` inside the overlap revokes the original
secret at once is **unverified**; treat it as if it does. So once any holder holds the new secret, converge the holders with the
recipes below instead of re-running, and re-run only when no holder holds it and no deploy is in flight.

### Partial writes

The script prints `verdict=partial ... written=<...> failed=<...> not_attempted=<...> cause=<...>` and the recovery for that cause.

- `written=` non-empty (holder 1 holds the new secret): copy holder 1 to holder 2 with the copy recipe, then run the compare recipe and
  expect `equal`.
- `written=` empty, `cause=write-refused`: nothing holds the new secret, which is probably lost. Re-run the same command when no deploy is
  in flight, and accept the seconds until the next write lands, because the re-run probably revokes the original secret at once.
- `written=` empty, `cause=readback-failed`: holder 1 probably holds the new secret. Compare the holders, canary holder 1's pair, then
  copy holder 1 to holder 2. A re-run refuses as `reason=current-pair-skewed`, by design.
- `written=` empty, `cause=digest-mismatch`: holder 1 holds a wrong value. Restore it from holder 2 (the copy recipe with the two
  `-p` values swapped), then re-run.
- `reason=rotate-failed` or `reason=rotate-response-invalid`: a rotation may have occurred and its secret was not stored; the holders
  still carry the original secret. Re-run under the same conditions as `cause=write-refused`.
- If a re-run also fails to write, both holders may carry a dead secret: use the [id swap](#fallback-new-token-id-two-pr-swap).

<!-- recipe:rotate-copy-holder1-to-holder2 -->
```bash
(
  set -o pipefail
  v="$(doppler secrets get CF_ACCESS_CLIENT_SECRET --plain --raw -p soleur-infra-privileged -c prd)" || { echo "copy: source unreadable"; exit 1; }
  [ -n "$v" ] || { echo "copy: source empty"; exit 1; }
  printf '%s' "$v" | doppler secrets set CF_ACCESS_CLIENT_SECRET --silent --no-interactive -p soleur-deploy-channel -c prd >/dev/null 2>&1 || { v=""; echo "copy: write failed"; exit 1; }
  v=""
  echo "copy: done"
)
```

<!-- recipe:rotate-compare-holders -->
```bash
(
  set -o pipefail
  a="$(doppler secrets get CF_ACCESS_CLIENT_SECRET --plain --raw -p soleur-infra-privileged -c prd | sha256sum)" || a=unreadable-1
  b="$(doppler secrets get CF_ACCESS_CLIENT_SECRET --plain --raw -p soleur-deploy-channel -c prd | sha256sum)" || b=unreadable-2
  if [ "$a" = "$b" ]; then echo equal; else echo differ; fi
)
```

The copy recipe takes the value through a pipe, never prints it, refuses an empty or unreadable source (a failed read piped into a set
would blank the deploy-channel secret), and discards the setter's output (an un-silenced set prints values). The compare prints only
`equal` or `differ`; `pipefail` keeps two unreadable holders from comparing equal.

### Leaked deploy secret: revoke in place first

For a deploy secret reported as leaked, rotate in place with immediate revocation before considering delete-and-remint. Cloudflare
refuses any future expiry for a token reported as leaked, and an omitted expiry revokes the previous secret at once:

1. Stage the rotation token as in step 1 above.
2. `cf-access-deploy-token-mint.sh --rotate-secret --revoke-previous-now` (dry run; `hazard=revoke-previous-now` banner), then the
   owner-named `--apply`. The POST body is empty, so the leaked secret dies at the POST and deploys fail for the seconds until both
   holder writes land.
3. A re-run is safe in this mode: if `written=` is empty, re-run the same command; if it is non-empty, copy holder 1 to holder 2 with
   the recipe above.
4. Revoke the rotation token, then probe as in step 5 above.

Delete-and-remint is only for when the token id itself must change or Cloudflare rejects the in-place rotation.

### Fallback: new token id (two-PR swap)

Use this only when a NEW token id is wanted (in-place rotation rejected, the token itself compromised beyond its secret, or both holders
dead after a failed re-run).

1. **Mint** a new Access service token in Cloudflare, outside Terraform. Keep its id (a UUID); capture the client id and secret into a
   0600 local file without printing them. Do not write the live Doppler holders yet and do not delete the old token yet: writing the
   holders before the new id is admitted would make consumers use a pair Cloudflare still denies.
2. **PR-A — admit both.** Add the new id to `local.deploy_service_token_ids` (old and new, in one list). The apply changes the policy in
   place, so the merge commit message carries a line containing exactly `[ack-deploy-policy]` (`[ack-destroy]` does not count). The
   web-platform apply's deploy-policy gate (`tests/scripts/lib/deploy-policy-gate.sh`) refuses any other policy change.
3. **Switch the secrets.** Before the first holder write, save the current old pair to a local 0600 file without printing it: Cloudflare
   never re-shows a service-token secret, so the overwrite is the irreversible point and the saved pair is the only rollback path if the
   canary fails. Then update both Tier-B copies (the privileged project and the narrow deploy-channel project) and verify them hash-equal.
   Canary through the deploy path (a `mode=redeploy` dispatch of `git-data-cutover.yml` is its own named command).
4. **PR-B — drop the old id.** Remove the old id from the list, again with `[ack-deploy-policy]`, then delete the old token in Cloudflare.
   Update `DEPLOY_TOKEN_UUID` in the script in the same PR: its test pins it as a member of the committed list.
5. **Probe.** The old pair must now be denied at Access (HTTP 403) and the new pair must deploy.

Standing hazards: never `-replace` or `destroy` the token, and never re-declare it; the deleted outputs may still sit in state after the
targeted apply (the apply job warns when they do — treat the old token as exposed and rotate it first).

## Soleur-account tokens (#12937)

The ADR-329 `tunnel` phase recreates the tunnel's Access gate on the Soleur Cloudflare account that owns the `soleur.ai` zone, at the
existing Terraform addresses; the sequence is in `cloudflare-account-migration.md`, and the gates and detection are in
[ADR-331](../../architecture/decisions/ADR-331-tunnel-and-access-gate-live-in-the-zone-owning-account.md). Ref #12937.

**Deploy pair (minted outside Terraform).** The first mint on the Soleur account used
`apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh` in its default first-mint mode, with `CF_API_TOKEN_ACCESS_MINT` (Access: Service Tokens Edit only).
First-mint mode refuses when a token of the same name exists and writes holders immediately. Later rotations use the same script's `--rotate-secret`
mode (above), which writes only `CF_ACCESS_CLIENT_SECRET` to the two surviving Tier-B copies below. Neither mode may recreate the deleted
`soleur/prd_terraform` or repository-level GitHub Actions copies.

| Copy | Names | How it is checked |
|---|---|---|
| Doppler `soleur-infra-privileged/prd` | `CF_ACCESS_CLIENT_ID`, `CF_ACCESS_CLIENT_SECRET` | sha256 equal to the minted or rotated value (never printed) |
| Doppler `soleur-deploy-channel/prd` | `CF_ACCESS_CLIENT_ID`, `CF_ACCESS_CLIENT_SECRET` | sha256 equal to the minted or rotated value (never printed) |

**`registry_push` (Terraform-managed).** Rotate it by bumping `client_secret_version` on
`cloudflare_zero_trust_access_service_token.registry_push` in a PR. The apply rotates the secret in place, and
`doppler_secret.registry_push_access_token_{id,secret}` carry no `ignore_changes`, so the same apply writes the new pair to Doppler
`soleur/prd`. After the apply, compare the Doppler value's sha256 with the state value's, then run
`doppler run -p soleur -c prd_terraform -- bash scripts/check-cloudflare-token-drift.sh` and expect `REGISTRY_PUSH_ACCESS_TOKEN` LIVE
in every config. Do not rotate it through Cloudflare's `/rotate` endpoint: state keeps the old secret and the next apply writes it back to
Doppler. Do not adopt this token with `import {}`: an imported token reads its secret empty, so the apply would publish an empty
value.

**`ci_ssh` (Terraform-managed).** Rotation stays the `apply_target=ci-ssh-token-replace` dispatch of
`apply-web-platform-infra.yml`. The pair reaches Doppler `soleur/prd_terraform` through
the apply's CI-SSH sync step, which fails when this run creates the token but its outputs are empty.

## Verification

After any rotation method, run the owner-named canary and probe of that procedure. For the deploy pair that is step 5 of the routine
rotation: prove the new pair through the deploy path during the overlap, then prove the old pair is denied after the expiry. A workflow
dispatch is a production action and runs only when the owner names that exact dispatch.

## Key Details

- **Token name:** `github-actions-deploy`
- **Resource:** none (forgotten from Terraform state by #9294; the token itself lives in Cloudflare)
- **Admitted ids:** `local.deploy_service_token_ids` in `apps/web-platform/infra/tunnel.tf`
- **Secrets:** Doppler `soleur-infra-privileged/prd` and `soleur-deploy-channel/prd` `CF_ACCESS_CLIENT_ID` / `CF_ACCESS_CLIENT_SECRET`. The legacy Tier-A `soleur/prd_terraform` and repository-level GitHub Actions copies are deleted and must not be recreated by rotation tooling. A re-created name in `soleur/prd_terraform` is detected (repository-level copies are not): see [Names-only absence check](#names-only-absence-check-13587).
- **Default lifetime:** 8760h (~1 year)
- **Created:** 2026-03-21
- **Expected expiry:** ~2027-03-21
- **Parent issue:** #974; **re-homed by:** #9294
- **Originating PR:** #963 (token); server-side provisioning #971 / #967

## Names-only absence check (#13587)

The job `deploy-channel-absent-check` in `.github/workflows/scheduled-terraform-drift.yml` runs twice daily (06:00 and 18:00 UTC, dispatched by the Inngest cron `cron-terraform-drift`, main only). It runs `scripts/check-deploy-channel-absent-prd-terraform.sh`, which lists the **names only** of `soleur/prd_terraform` (never a value; every listed value must be exactly `{}` or the check refuses to read) and fails if any name is in the deploy-channel family: the stems of the `@stems` record in `tests/scripts/trio-baseline.tsv`, with an optional `TF_VAR_` prefix and any `_SUFFIX` (for example `_NEXT`), in any case.

**Coverage.** A re-created name in `soleur/prd_terraform` is detected; repository-level Actions secret copies are not. Out of scope: prefixed or renamed plants (`OLD_<name>`, `<name>` glued to another word) are not detected: names only, census family (ruling F2).

- **Clean:** the job is green and closes its could-not-read issue. On an open finding issue it adds one "name no longer present" comment, once (not again while that note is the last comment the workflow itself posted there; a human comment does not re-arm it).
- **Finding (`verdict=present`):** a p1 issue under the `infra-drift` label, titled "infra: a deploy-channel credential name is back in the Terraform credential config", naming the matched names and the run. Each later run comments on it, and each such run emails through `notify-ops-email` (fixed text, no names).
- **Could not read:** a p2 issue under `infra-drift` with its own title; its body and every comment carry `Cause: <slug>`, the probe's one error slug. A could-not-read episode emails once (when its issue is created), then stays on the p2 issue.
- If a filer or the clear step fails, an email goes out through `notify-ops-email`. No Sentry check-in covers this job yet (#10430).

**Removal procedure.** Steps 1, 3 and 5 are owner-authorized production writes: an agent prepares them but does not run them. Steps 2 and 4 are read-only toward infrastructure; step 2 is owner-run because it reads a production token.

1. The owner deletes each matched name from `soleur/prd_terraform`, one command per matched name: `doppler secrets delete <NAME> -p soleur -c prd_terraform --yes > /dev/null` (the bare command prints every remaining secret of the config, values included).
2. Owner-run (it reads a production token): confirm by running the committed check locally, never by re-implementing the listing. It needs Linux and bash >= 4 with coreutils `timeout`. Paste a read token for `soleur/prd_terraform` at the silent prompt (never inline on the command line); the subshell keeps the token out of the parent shell: `( read -rs DOPPLER_TOKEN && export DOPPLER_TOKEN && bash scripts/check-deploy-channel-absent-prd-terraform.sh )`. Expect its summary line to read `verdict=clean`.
3. Rotate the planted credential with this runbook's own rotation steps (the Access pair above, or the webhook secret generations below): its value sat in a branch-reachable config, so absence alone is not resolution.
4. The next scheduled drift run must report `verdict=clean`. An agent MAY re-dispatch it instead of waiting. A dispatch is read-only toward infrastructure (plan and list only); a dispatch also files, comments on and closes issues, may send ops email and posts Sentry check-ins, and runs every job of the workflow. To find the dispatched run, record a UTC timestamp first (`since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"`), run `gh workflow run scheduled-terraform-drift.yml --ref main`, then list `gh run list -w scheduled-terraform-drift.yml -b main -e workflow_dispatch -L 5 --json databaseId,createdAt --jq ".[] | select(.createdAt >= \"$since\") | .databaseId"` (repeat until it prints an id) and watch it with `gh run watch <id> --exit-status`. Readout: the `deploy-channel-absent-check` job concluded `success` (`gh run view <run id> --json jobs --jq '.jobs[] | select(.name == "deploy-channel-absent-check") | .conclusion'`), or grep the probe step's log for `verdict=`. A clean run only comments on the finding issue.
5. The owner closes the finding issue after the rotation. Target: within 24 hours of the issue, since the forge-a-deploy path stays open until rotation.

**Retirement.** The job retires when the `@stems` record of `tests/scripts/trio-baseline.tsv` is retired; the procedure (every file and registration to delete) is the RETIREMENT block in the header of `scripts/check-deploy-channel-absent-prd-terraform.sh`.

### Leak response (follow-through exit 5)

The first-run log probe `scripts/followthroughs/deploy-channel-first-run-log-13587.sh` exits 5 when a probe-step log line of a named run is off the closed vocabulary. It prints only `run <id> line <n>` (at most 20, then `and <k> more`), never the line. Treat every named run's log as possibly carrying a value from `soleur/prd_terraform` (the token can read every value of that config). The owner authorizes each step; an agent prepares them.

1. IMMEDIATELY delete each named run's logs, one API call per run: `gh api -X DELETE repos/jikig-ai/soleur/actions/runs/<id>/logs`. The 24 hours is an outer bound, not a target: the logs are public until deleted. If the probe printed `and <k> more`, re-run it after the first deletions to name the remaining runs.
2. Deleting the logs does not resolve the exposure: a public log may already have been read or copied. Every value the token could read is in scope until the off-list line is shown to carry none, and the readable values are ROTATED, not only ticketed. Owner-run, in this order: the deploy webhook HMAC secret (with a `webhook_secret_generation` bump in the same PR, see the section "Webhook HMAC secret" below), then the deploy SSH key, then the Stripe webhook secret, then the R2 state keys, then the rest of the config.
3. Open an incident with `soleur:incident`. Disclosure is decided on the exposure (a value was in a public log), not on whether use of the value was observed.
4. After the logs are deleted the probe can no longer read those runs, so later sweeps exit 3 (CANNOT ESTABLISH). The owner closes the follow-through tracker with a link to the incident.

## Webhook HMAC secret (`WEBHOOK_DEPLOY_SECRET`) — three generations

The deploy webhook signs requests with a separate secret from the Access pair above, and its delivery to the hosts works differently. Since #13382 the delivery triggers in `apps/web-platform/infra/server.tf` hash only credential-free renders and the committed `webhook_secret_generation` literal. **Changing `WEBHOOK_DEPLOY_SECRET` or `WEBHOOK_DEPLOY_SECRET_NEXT` in Doppler on its own changes nothing on the hosts.** Every change to either value needs a `webhook_secret_generation` bump in the same PR, or the apply reports no changes and the hosts keep the old rules.

Never swap the primary in one step. Signers would move to the new value while the hosts still accept only the old one, so every hook would return 403, including the fix-up push to web-1. Rotate in three phases, each one its own PR that bumps the generation by one:

1. **Phase A (stage):** set `WEBHOOK_DEPLOY_SECRET_NEXT` to the new value wherever Terraform and the signers read the webhook secret. Bump the generation. Hosts now accept the old (still signing) or the new value.
2. **Phase B (promote):** set `WEBHOOK_DEPLOY_SECRET` to the new value and `WEBHOOK_DEPLOY_SECRET_NEXT` to the old one. Bump. Signers now use the new value; canary one release.
3. **Phase C (retire):** clear `WEBHOOK_DEPLOY_SECRET_NEXT`. Bump. Hosts accept only the new value. A request signed with the saved old value must now return 403.

From Phase A to Phase C, freeze releases, `apply-deploy-pipeline-fix` runs other than the rotation's own bumps, and fresh web-host creation (a new host bakes the then-current primary from cloud-init). If web-1 updates and web-2 fails during a phase, re-run that phase's apply before starting the next one. The generation literal makes the push idempotent.

## Related: CLA Evidence R2 token rotation

The CLA evidence sidecar uses a separate Doppler config (`prd_cla`) and surfaces an R2 object-write API token to GitHub Actions via `DOPPLER_TOKEN_CLA`. Rotation of that token follows the Cloudflare R2 token rotation procedure (regenerate via Cloudflare dashboard or `terraform apply` against `apps/cla-evidence/infra/`, sync to Doppler `prd_cla`, no GitHub-secret edit required because the workflow reads via Doppler at run-time).

For end-to-end retrieval and inspection of the evidence layer (and the GDPR Art. 17 admin-override + tombstone protocol), see `cla-signature-evidence-retrieval.md`.
