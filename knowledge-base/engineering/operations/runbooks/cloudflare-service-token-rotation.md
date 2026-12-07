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
> pins both). Rotation is the two-PR sequence below. Each step is OWNER-NAMED: an agent runs a step only after the owner names
> the exact command; a menu answer is not authorization. Full chain and rationale: the archived plan
> `knowledge-base/project/plans/archive/20261019-163644-2026-10-15-feat-g1-webhook-trio-tier-b-plan.md`, §Owner-named command chain.

Where the pair lives: Doppler `soleur-infra-privileged/prd` (`CF_ACCESS_CLIENT_ID`, `CF_ACCESS_CLIENT_SECRET`), exported to every Tier-B job
by the loader (`.github/actions/infra-credentials`). The token's id (not secret) is the committed constant
`local.deploy_service_token_ids` in `apps/web-platform/infra/tunnel.tf`; the deploy application's policy admits exactly those ids.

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
5. **Probe.** The old pair must now be denied at Access (HTTP 403) and the new pair must deploy.

Standing hazards: never `-replace` or `destroy` the token, and never re-declare it; the deleted outputs may still sit in state after the
targeted apply (the apply job warns when they do — treat the old token as exposed and rotate it first).

## Soleur-account tokens (#12937)

The ADR-329 `tunnel` phase recreates the tunnel's Access gate on the Soleur Cloudflare account that owns the `soleur.ai` zone, at the
existing Terraform addresses; the sequence is in `cloudflare-account-migration.md`, and the gates and detection are in
[ADR-331](../../architecture/decisions/ADR-331-tunnel-and-access-gate-live-in-the-zone-owning-account.md). Ref #12937.

**Deploy pair (minted outside Terraform).** The first mint on the Soleur account used
`apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh`, with `CF_API_TOKEN_ACCESS_MINT` (Access: Service Tokens Edit only). That helper is first-mint-only:
it refuses when a token of the same name exists and writes holders immediately, so it must NOT be used for later overlap rotations. Later rotations follow the
two-PR procedure above: mint and capture the new pair without writing holders, admit its id, save the old pair, then write exactly the two surviving Tier-B copies below.
The first-mint helper must never recreate the deleted `soleur/prd_terraform` or repository-level GitHub Actions copies.

| Copy | Names | How it is checked |
|---|---|---|
| Doppler `soleur-infra-privileged/prd` | `CF_ACCESS_CLIENT_ID`, `CF_ACCESS_CLIENT_SECRET` | sha256 equal to the minted value (never printed) |
| Doppler `soleur-deploy-channel/prd` | `CF_ACCESS_CLIENT_ID`, `CF_ACCESS_CLIENT_SECRET` | sha256 equal to the minted value (never printed) |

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

After any rotation method, trigger a test deploy:

```bash
gh workflow run web-platform-release.yml
```

Confirm the deploy step completes with HTTP 200 (not 403).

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
