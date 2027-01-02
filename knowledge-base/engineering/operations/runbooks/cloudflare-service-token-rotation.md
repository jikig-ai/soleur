---
category: infrastructure
tags: [cloudflare, service-token, rotation, terraform]
date: 2026-12-09
---

# Cloudflare Access Service Token Rotation

The `github-actions-deploy` service token (its id is the committed constant in `apps/web-platform/infra/tunnel.tf`) authenticates GitHub Actions deploys through the Cloudflare Tunnel. It carries its own expiry (8760 hours, ~1 year, when it was created). When expired, deploys fail with HTTP 403 from Cloudflare Access.

## Monitoring

Two layers of monitoring are designed, but **neither is proven to cover this token today** (the live token is on the Soleur account and was created after the Terraform resource was forgotten, see Key Details). Until the account moves described below land, the 7-day notification and the Inngest check may both be blind to it (unverified), so read `token_expires_at` from the rotation dry run (step 2 and step 4 below) rather than trusting an alert:

1. **Terraform notification policy** (`cloudflare_notification_policy.service_token_expiry`) sends an email alert 7 days before expiry. This is the primary alert. A notification policy covers only its own account's tokens, so the ADR-329 `tunnel` phase recreates it on the Soleur account (the migration that grew out of the zot-mirror incident #12937; see the Soleur-account section below).
2. **Inngest function** `event-cf-token-expiry-check` (`apps/web-platform/server/inngest/functions/event-cf-token-expiry-check.ts`) checks the Cloudflare API and creates a GitHub issue when the token is within 30 days of expiry. This is the backup. It lists tokens in Doppler `CF_ACCOUNT_ID`, so it does not see the Soleur-account tokens until that `prd` value moves, which is a recorded decision in Phase 3 step 1 of `cloudflare-account-migration.md`.

## Rotation Procedures

> **#9294 / ADR-241 D10 — the token is no longer a Terraform resource.** `cloudflare_zero_trust_access_service_token.deploy`
> was forgotten from state (`removed { destroy = false }`) so its `client_secret` leaves the Tier-A-readable state, and the
> two root outputs that carried the pair are deleted. The older procedures that edited the resource (`duration`,
> `client_secret_version`) or ran `terraform apply -replace=...service_token.deploy` and piped `terraform output -raw
> access_service_token_client_*` into `gh secret set` NO LONGER APPLY and are removed: re-declaring the resource mints a
> brand-new token whose secret is in no Doppler project, and `-replace` of it is forbidden (tests/scripts/test-deploy-access-token-forget.sh
> pins both). Each step below is labeled. A step marked **Agent-runnable (read-only)** only reads (no value is printed; Doppler
> reads and one Cloudflare GET) and an agent may run it without being told to. A step marked `Operator-authorizes:` is a production
> write, or needs a TTY: an agent runs it only after the owner names the exact command; a menu answer is not authorization. Full chain and rationale for the holders: the archived plan
> `knowledge-base/project/plans/archive/20261019-163644-2026-10-15-feat-g1-webhook-trio-tier-b-plan.md`, §Owner-named command chain.

Where the pair lives: Doppler `soleur-infra-privileged/prd` and `soleur-deploy-channel/prd` (`CF_ACCESS_CLIENT_ID`,
`CF_ACCESS_CLIENT_SECRET`); the privileged copy is exported to every Tier-B job by the loader (`.github/actions/infra-credentials`).
The token's id (not secret) is the committed constant `local.deploy_service_token_ids` in `apps/web-platform/infra/tunnel.tf`;
the deploy application's policy admits exactly those ids.

**Merging the code does not rotate anything.** A rotation is its own owner-named `--apply` run, never delegated to an agent's
work, review or ship step. Running a rotation also does not retire the four tier-a rows of `tests/scripts/trio-baseline.tsv` for
`cf-access-deploy-token-mint`: those retire only when the script's literal readback and its test stub stop matching (#13805, fuse 2027-01-31).

**One operator at a time.** There is no lock. Two concurrent rotations, or a rotation racing a copy recipe, can leave holder 1 and
holder 2 with different secrets while Cloudflare accepts only the later rotation's secret. Start nothing while another rotation is
running or unresolved.

### Routine rotation: in-place `/rotate` (#9294)

The routine path is Cloudflare's native rotation, driven by `apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh --rotate-secret`.
It calls `POST /accounts/{account_id}/access/service_tokens/{id}/rotate` on the committed token id. Cloudflare keeps the token id and
the client id and issues a new client secret; the previous secret stays accepted until `previous_client_secret_expires_at`. Because the
admitted id does not change, `local.deploy_service_token_ids` and the Access policy do not change and no `[ack-deploy-policy]` PR is
needed. The script's expiry bounds (one hour to thirty days ahead) are its own policy, mirroring the dashboard; a direct API call that
omits the expiry revokes the previous secret at once.

1. **Stage the rotation token safely.** `Operator-authorizes:` and the one step an agent cannot automate: the dashboard mint is
   interactive and the value is entered with `read -rs`, which needs a TTY (an agent's Bash tool has none, and the only non-TTY
   alternatives put the value in argv or a `!` prefix, both forbidden). The loader exports every name of `soleur-infra-privileged/prd` to every Tier-B job, and an
   Access Service Tokens Edit token can rotate or delete any service token in the account. So: mint it in Cloudflare with only
   Access: Service Tokens Edit, an `expires_on` about 2 hours out and a client-IP restriction derived as below; stage it as `CF_API_TOKEN_ACCESS_ROTATE`
   (or `_NEXT`; both present refuses as `reason=rotate-token-ambiguous`, neither or an unreadable one as `reason=rotate-token-missing`) in `soleur-infra-privileged/prd` by `read -rs` piped to
   `doppler secrets set CF_API_TOKEN_ACCESS_ROTATE --silent --no-interactive -p soleur-infra-privileged -c prd >/dev/null 2>&1`
   (never argv, never a `!` prefix); dispatch no Tier-B workflow while it is staged. Never stage it in `soleur/prd_terraform`, and
   never export `CF_API_TOKEN` where the script runs (`reason=ambient-token-present`).

   **Client-IP restriction (#13971).** Allow the addresses `api.cloudflare.com` itself sees for the host that will run the script,
   not what `https://1.1.1.1/cdn-cgi/trace` reports: they can differ (measured 2026-12-11: `1.1.1.1` showed one IPv4 egress,
   `api.cloudflare.com` another, and curl's default route was IPv6). **Agent-runnable (read-only)**, two unauthenticated GETs that
   print an address and no secret: `curl -4 -s https://api.cloudflare.com/cdn-cgi/trace` and `curl -6 -s https://api.cloudflare.com/cdn-cgi/trace`.
   Allow the `ip=` value of each: the IPv4 address as it is, the IPv6 address as its `/64`. If a command fails at once because the host has no
   route in that family (curl exit 7, `Network is unreachable`) there is nothing to allow for it; retry a timeout before concluding
   that. A `/64` admits every host in it, which the token's short expiry bounds. `tokens/verify` does not enforce the IP filter (#13971), so a `success:true` there
   does not prove the filter admits this host. The step-2 dry run is the real check: `reason=token-read-unreadable` with `http=401`
   (or `403`) right after staging most likely means an IP-filter mismatch (re-derive both addresses, mint again with the corrected filter,
   restage).
2. **Dry run.** **Agent-runnable (read-only)** once step 1 is done: `cf-access-deploy-token-mint.sh --rotate-secret --expires-at <RFC3339Z>`.
   It proves both holders carry the same pair (`reason=current-pair-skewed` otherwise), reads the live token by its committed id and
   checks name, `enabled` and that its client id equals the holders' (`reason=token-target-mismatch`; it cannot compare the secret,
   which Cloudflare never returns), prints the `hazard=one-previous-secret` banner, the line `token_expires_at=<value|unknown>`
   (the token's own expiry from that GET; **write the value down**, step 4 compares it) and two `would-write ... names=CF_ACCESS_CLIENT_SECRET`
   lines, and ends `verdict=dry-run`. Every refusal it can print is in the table after step 6.
3. **Rotate.** `Operator-authorizes:` the same command with `--apply` (a production write). Record the `--expires-at` value on #9294
   before running it: steps 6 and 7 read it from there. Before the POST it prints
   `token_expires_at=` again, then probes each holder with a same-value write and digest readback (`reason=write-probe-failed` stops it
   with nothing rotated, see Partial writes; same-value writes are believed to fire nothing: an API listing on 2026-12-09 found no Doppler webhook and the only sync,
   `soleur/ci`, carries no deploy-channel name, but that listing had no positive control (it could not have shown a webhook it cannot see), so treat it as unproven). It then rotates once and writes only `CF_ACCESS_CLIENT_SECRET`,
   holder 1 then holder 2, each digest-verified, and ends `verdict=ok ... written=2`. A holder write that fails fast is retried once (same value,
   idempotent) before the failure is classified; a write or readback killed by the 25 s post-POST timeout is classified `cause=write-timeout` at once and never retried (it may have landed). From the POST to the last write it ignores INT, TERM, HUP, QUIT and PIPE, and its
   post-POST output cannot abort it if stdout is a closed pipe, so the holder writes still run: stop a running `--apply` only with
   `kill -9` from another terminal. A `warn=secret-not-header-safe` line means the new secret was stored but must be canaried before
   the expiry.

   When an agent runs the owner-named `--apply`, run it DETACHED and never under a Bash-tool timeout (a harness timeout would orphan a
   rotation whose verdict is then never seen). Start it in a fresh directory with its output in a log file, never into `head` or any
   reader that can close early; each Bash call is a fresh shell, so carry the printed log path to the next call. The script prints no
   secret, so the log is safe to read:

   ```bash
   d="$(mktemp -d)"
   setsid nohup bash apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh --rotate-secret --expires-at <RFC3339Z> --apply >"$d/apply.log" 2>&1 &
   echo "log=$d/apply.log"
   ```

   Then wait for a `verdict=` line in that log (short repeated checks or the harness's Monitor; the run is detached, so a tool timeout
   cannot kill it) and read the filtered view (`::error` keeps the script's `::error title=...::` lines, which carry a
   refusal's explanation and the recovery step after a failed write):

   ```bash
   grep -E 'verdict=|cause=|occurred=|warn=|note=|hazard=|token_expires_at=|::error' "$d/apply.log"
   ```

   Worst case to a verdict is about 14 minutes (810 s): two names listings and four pair reads at the 60 s bound (360 s), two probe
   set-and-readback pairs at 60 s each (240 s), the Cloudflare GET and POST at 30 s each (60 s), then after the POST per holder one
   fast-failed set, a retried set and a readback at the 25 s bound (150 s); the rotation-token read is not bounded by the script.
   Do not conclude "no verdict" before then.

   If the session dies or the run is killed before a `verdict=` line is printed, use the no-verdict branch under Partial writes.
4. **Check the token's own expiry, and refresh it if it is near.** Run this right after step 3 and before step 5: the rotation token is
   short-lived (about 2 hours) and the refresh needs it. **Agent-runnable (read-only)** for the check: re-run the step-2 dry run and
   compare its `token_expires_at=` with the value written down before step 3. Whether `/rotate` renews the token's `expires_at` is
   **unverified** until the first rotation measures it: record both values on #9294. If `token_expires_at` is `unknown` or within 60 days
   of today, refresh it: per Cloudflare's docs, refreshing resets the expiry to now plus the token's configured duration and leaves the
   client id and secret alone
   (<https://developers.cloudflare.com/cloudflare-one/access-controls/service-credentials/service-tokens/>). The script has no refresh
   mode. `Operator-authorizes:` this recipe (a production write); it reads the staged rotation token into a variable, hands it to curl on
   stdin as a `--config -` header (never argv), discards the response body and prints only the HTTP status:

   ```bash
   (
     set +x
     set -o pipefail
     t="$(timeout 60 doppler secrets get CF_API_TOKEN_ACCESS_ROTATE --plain --raw -p soleur-infra-privileged -c prd 2>/dev/null)" || { echo "refresh: token unreadable (use CF_API_TOKEN_ACCESS_ROTATE_NEXT if that is the staged name)"; exit 1; }
     [ -n "$t" ] || { echo "refresh: token empty"; exit 1; }
     printf 'header = "Authorization: Bearer %s"\n' "$t" | curl -sS --max-time 30 --config - -X POST -H 'Accept: application/json' -o /dev/null -w 'refresh: http=%{http_code}\n' \
       "https://api.cloudflare.com/client/v4/accounts/66d4f93f7397f196544e9fe84c3557c2/access/service_tokens/1755f023-7f9b-456b-90ca-97ce27d3420e/refresh" || echo "refresh: curl failed"
     t=""
   )
   ```

   Expect `refresh: http=200`, then re-run the step-2 dry run and confirm `token_expires_at=` moved. Whether the rotation token's scope
   (Access: Service Tokens Edit) covers `/refresh` is **unverified**, as is the exact request shape (no body is sent): on a 403 or 400,
   stop and report it on #9294 rather than guessing.
5. **Revoke the rotation token.** `Operator-authorizes:` deleting it in Cloudflare and deleting the staged name
   (`timeout 60 doppler secrets delete CF_API_TOKEN_ACCESS_ROTATE -p soleur-infra-privileged -c prd --yes > /dev/null`; repeat for
   `_NEXT` if that was the staged name). Then confirm, **Agent-runnable (read-only)**, with a names-only listing that prints one word and
   never a value:

   ```bash
   (
     set -o pipefail
     names="$(timeout 60 doppler secrets --only-names --json -p soleur-infra-privileged -c prd 2>/dev/null | jq -r 'keys[]')" || { echo unreadable; exit 1; }
     if grep -qE '^CF_API_TOKEN_ACCESS_ROTATE(_NEXT)?$' <<<"$names"; then echo present; else echo absent; fi
   )
   ```

   Expect `absent`. Also confirm in Cloudflare that the rotation token itself is gone or expired (its `expires_on` was about two
   hours out, so it dies on its own if this step is missed).
6. **Canary and probe.** `Operator-authorizes:` each dispatch (a workflow dispatch is a production action), while the overlap is open.
   Two canaries, because the two holders have different consumers:
   - Holder 1 (`soleur-infra-privileged`): the same-version redeploy,
     `gh workflow run git-data-cutover.yml --ref main -f mode=redeploy -f confirm=REDEPLOY-GIT-DATA` (reviewer-gated; the environment
     reviewer approves it).
   - Holder 2 (`soleur-deploy-channel`, the path of the release, restart and health workflows): the read-only
     `gh workflow run canary-status.yml --ref main`. It loads `soleur-deploy-channel`, makes one authenticated GET through Access and fails
     on any non-200, so its conclusion is the signal.

   For either, find the dispatched run as in the removal procedure below (record a UTC timestamp, `gh run list -w <workflow> -b main -e workflow_dispatch -L 5 --json databaseId,createdAt`)
   and watch it with `gh run watch <id> --exit-status`; both print no value. After the expiry the new pair must keep deploying.

   **Evidence that the old Access pair is denied.** The procedure does not retain the old secret, so a direct "old pair gets HTTP 403"
   probe exists only if the owner chose to keep it in a 0600 file. When it was not retained, the accepted evidence is all three of:
   Cloudflare's `previous_client_secret_expires_at` has passed (read it from the `--expires-at` value passed to the step-3 `--apply`,
   recorded on #9294 at step 3: after step 5 revokes the rotation token there is no read path); both post-expiry canaries (step 7) pass,
   the `git-data-cutover.yml` redeploy for holder `soleur-infra-privileged` and `canary-status.yml` for holder `soleur-deploy-channel`;
   and the step-5 check shows the rotation token absent. Label this **vendor-attested, not independently probed**: Cloudflare was told to
   expire the old secret at that time, and nothing here sent it. **The client id counts as rotated.** `/rotate` keeps the token id and the client id by
   design and rotates only the client secret, so for the epic #9294 acceptance "all three are rotated" the client id counts as rotated.
   Flip condition: a finding that the client id itself leaked as a secret. The recourse is then `--revoke-previous-now` (the
   leaked-secret procedure) or, when the id must change, the [id swap](#fallback-new-token-id-two-pr-swap).
7. **Post-expiry canary.** `Operator-authorizes:` each dispatch, once the `--expires-at` time has passed: canary both holders again (the
   two dispatches of step 6). The old secret is dead by then, so a pass proves the new pair alone deploys through both consumer paths.
   A pass of both, together with the three items of step 6, is the vendor-attested evidence recorded on #9294.

**Other refusals (nothing rotated).** Each prints `verdict=refuse reason=<slug>` and exits 1 before the rotate POST, so nothing changed
and the command can be fixed and re-run.

| `reason=` | Meaning and fix |
|---|---|
| `missing-tool` | `doppler`, `jq`, `curl`, `sha256sum`, `date` or `timeout` is not installed; install it. |
| `ambient-token-present` | `CF_API_TOKEN` is exported; unset it (only the staged Doppler token may be used). |
| `missing-gnu-date` | `--expires-at` mode only: this `date` has no GNU `-d`; run on a GNU host. `--revoke-previous-now` never calls `date`. |
| `expiry-invalid` | `--expires-at` is not a real UTC RFC3339 timestamp like `2027-01-15T09:00:00Z`. |
| `expiry-too-soon` | `--expires-at` under one hour ahead (the script's own policy). For a leaked secret use `--revoke-previous-now`. |
| `expiry-too-late` | `--expires-at` more than thirty days ahead (the script's own policy, not a Cloudflare limit). |
| `holders-unreadable` | The names listing of a holder failed (`holder=` names it); check the Doppler login, then re-run. |
| `rotate-token-missing` / `rotate-token-ambiguous` | The rotation token is not staged, unreadable, or both `CF_API_TOKEN_ACCESS_ROTATE` and `_NEXT` exist; redo step 1. |
| `current-pair-unreadable` | A holder's current pair is unreadable or not header-safe; fix the holder, then re-run. |
| `current-pair-skewed` | The holders differ. Run the compare recipe, canary the pair that works, then converge with a copy recipe (below). Never re-run to fix it. |
| `token-read-unreadable` | The rotation token could not read the deploy token (expired, deleted, wrong scope or IP); restage it. Right after staging, `http=401` (or `403`) most likely means the token's client-IP filter does not admit this host: re-derive it from `api.cloudflare.com/cdn-cgi/trace` over both `-4` and `-6` (step 1). `tokens/verify` cannot show this. |
| `token-target-mismatch` | The live token is not the committed id, is renamed, has a different client id, or (in `--expires-at` mode only) is disabled. In `--revoke-previous-now` mode a disabled token is accepted and the run prints `note=token-disabled`. |
| `write-probe-failed` | The pre-POST same-value write to a holder failed (`holder=` and `cause=` name it). Nothing rotated; see Partial writes for the cause. |

**One-previous-secret hazard.** Cloudflare keeps one previous secret. Whether a second `/rotate` inside the overlap revokes the original
secret at once is **unverified**; treat it as if it does. So once any holder holds the new secret, converge the holders with the
recipes below instead of re-running, and re-run only when no holder holds it and no deploy is in flight. Under
`--revoke-previous-now` the original is already revoked, so the hazard does not apply there and a re-run is safe.

### Partial writes

The script prints `verdict=partial ... action=rotate-secret ... written=<...> failed=<...> not_attempted=<...> cause=<...>` and the
recovery for that cause. The compare recipe below is **Agent-runnable (read-only)**; the copy and restore recipes are
`Operator-authorizes:` production writes. Never pipe an `--apply` run into a reader that can close early (see step 3).

- `written=` non-empty (holder 1 holds the new secret): copy holder 1 to holder 2 with the copy recipe, then run the compare recipe and
  expect `equal`.
- `written=` empty, `cause=write-refused` (a holder `set` failed outright, after its one retry): nothing holds the new secret, which is
  probably lost. Re-run the same command when no deploy is in flight, and accept the seconds until the next write lands, because in
  `--expires-at` mode the re-run probably revokes the original secret at once (in `--revoke-previous-now` mode it is already revoked and
  the re-run is safe).
- `written=` empty, `cause=write-timeout` (the `set` or its readback hit the 25 s post-POST kill; it is not retried): the write may have
  landed. Run the compare recipe before anything else and do not re-run; run the compare twice and act only if it repeats. `differ`
  means holder 1 holds the new secret: canary it, then copy holder 1 to holder 2. `equal` means both holders agree, so the write did not
  land and the new secret is lost (the verdict says the rotation happened): take the `cause=write-refused` path. `unreadable`: fix the
  read and compare again.
- `written=` empty, `cause=readback-failed`: holder 1 probably holds the new secret. Run the compare recipe twice and act only if it
  repeats. `differ`: canary holder 1's pair, then copy holder 1 to holder 2 (a re-run refuses as `reason=current-pair-skewed`, by
  design). `equal`: both holders agree, so the write never landed and the new secret is lost: take the `cause=write-refused` path and
  re-run. `unreadable`: fix the read and compare again.
- `written=` empty, `cause=digest-mismatch`: holder 1 holds a value other than the one written, or the readback was stale. In
  `--revoke-previous-now` mode canary holder 1: if it passes it holds the new secret (the old one is revoked), so copy holder 1 to
  holder 2; if it fails, restore holder 1 from holder 2 with the restore recipe, then re-run. In `--expires-at` mode a canary cannot tell
  the old secret from the new one during the overlap, so do not trust it: restore holder 1 from holder 2 with the restore recipe, then
  re-run (the second rotation revokes the original at once, so deploys get a brief 403 until both holders are written: the hazard above).
- `reason=write-probe-failed` (nothing rotated, before the POST), with `holder=` naming the probed holder: for `cause=write-refused` or
  `cause=write-timeout` fix write access and re-run (the probe writes the same value, so nothing changed). For `cause=readback-failed` or
  `cause=digest-mismatch` that holder may now hold a wrong value: restore it from the other holder (holder 1 from holder 2 with the
  restore recipe, holder 2 from holder 1 with the copy recipe) and run the compare recipe until it prints `equal`; re-running before then
  loops on `reason=current-pair-skewed`.
- `reason=rotate-failed` or `reason=rotate-response-invalid` after the POST carry `occurred=maybe` (the rotation may have happened and
  its secret was not stored) or, for a multi-line or control-character secret, `occurred=yes` (it did happen). The holders still carry the
  original secret, so the compare recipe prints `equal`. Re-run under the same conditions as `cause=write-refused`.
- **No verdict at all** (the process was killed with `kill -9` or the OOM killer, or the session was lost after `--apply` started):
  nothing was printed to tell the cases apart, so run the compare recipe twice and act only if it repeats. `differ`: holder 1 holds the
  newer write (the write order is fixed: holder 1 first). In `--revoke-previous-now` mode canary holder 1's pair, then copy holder 1 to
  holder 2; in `--expires-at` mode copy holder 1 to holder 2 (a canary proves nothing during the overlap). `equal` means only that the
  holders agree, not that the secret is lost (the rotation may never have happened). In `--revoke-previous-now` mode canary the pair
  first: if it passes, you are done; if it fails, re-run the same command (safe). In `--expires-at` mode a canary cannot distinguish old
  from new during the overlap, so re-run (safe either way; a second rotation revokes the original at once, so deploys get a brief 403
  until both holders are written, or take the fallback below). `unreadable`: fix the read and compare again.
- If a re-run also fails to write, both holders may carry a dead secret: use the [id swap](#fallback-new-token-id-two-pr-swap).

<!-- recipe:rotate-copy-holder1-to-holder2 -->
```bash
(
  set +x
  set -o pipefail
  v="$(timeout 60 doppler secrets get CF_ACCESS_CLIENT_SECRET --plain --raw -p soleur-infra-privileged -c prd 2>/dev/null)" || { echo "copy: source unreadable"; exit 1; }
  [ -n "$v" ] || { echo "copy: source empty"; exit 1; }
  printf '%s' "$v" | timeout 60 doppler secrets set CF_ACCESS_CLIENT_SECRET --silent --no-interactive -p soleur-deploy-channel -c prd >/dev/null 2>&1 || { v=""; echo "copy: write failed"; exit 1; }
  v=""
  echo "copy: done"
)
```

<!-- recipe:rotate-restore-holder2-to-holder1 -->
```bash
(
  set +x
  set -o pipefail
  v="$(timeout 60 doppler secrets get CF_ACCESS_CLIENT_SECRET --plain --raw -p soleur-deploy-channel -c prd 2>/dev/null)" || { echo "restore: source unreadable"; exit 1; }
  [ -n "$v" ] || { echo "restore: source empty"; exit 1; }
  printf '%s' "$v" | timeout 60 doppler secrets set CF_ACCESS_CLIENT_SECRET --silent --no-interactive -p soleur-infra-privileged -c prd >/dev/null 2>&1 || { v=""; echo "restore: write failed"; exit 1; }
  v=""
  echo "restore: done"
)
```

<!-- recipe:rotate-compare-holders -->
```bash
(
  set -o pipefail
  e=e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  # sha256 of zero bytes
  n=01ba4719c80b6fe911b091a7c05124b64eeece964e09c058ef8f9805daca546b  # sha256 of one newline
  a="$(timeout 60 doppler secrets get CF_ACCESS_CLIENT_SECRET --plain --raw -p soleur-infra-privileged -c prd 2>/dev/null | sha256sum | cut -d' ' -f1)" || a=unreadable-1
  b="$(timeout 60 doppler secrets get CF_ACCESS_CLIENT_SECRET --plain --raw -p soleur-deploy-channel -c prd 2>/dev/null | sha256sum | cut -d' ' -f1)" || b=unreadable-2
  if { [ "$a" = "$e" ] || [ "$a" = "$n" ]; } && { [ "$b" = "$e" ] || [ "$b" = "$n" ]; }; then echo unreadable
  elif [ "$a" = unreadable-1 ] || [ "$b" = unreadable-2 ]; then echo unreadable
  elif [ "$a" = "$b" ]; then echo equal
  else echo differ
  fi
)
```

The copy and restore recipes start with `set +x` (a traced shell would print the value), take the value through a pipe, never print it,
refuse an empty or unreadable source (a failed read piped into a set would blank the target), discard the setter's output (an
un-silenced set prints values), and run every Doppler call under `timeout 60`. Use the restore recipe only to put holder 2's value back
into holder 1; it is the copy recipe with the two projects swapped, shipped as its own block so nothing is edited by hand. The compare
prints only `equal`, `differ` or `unreadable`: two holders that both read empty print `unreadable`, never `equal`, and `pipefail`
keeps a failed read from hashing as an empty value, so a failed read of EITHER holder prints `unreadable` (never `differ`). A transient
read failure looks the same, so run the compare twice and act on the answer only if it repeats. `equal` proves only that the holders
agree: not that the value works and not that the secret is lost. Canary before trusting it.

### Leaked deploy secret: revoke in place first

For a deploy secret reported as leaked, rotate in place with immediate revocation before considering delete-and-remint. Cloudflare's
docs say that for a leaked token "the previous secret must expire immediately. You cannot use a rotation grace period", and that an
omitted `previous_client_secret_expires_at` revokes the previous secret at once
(<https://developers.cloudflare.com/cloudflare-one/access-controls/service-credentials/service-tokens/>, "Rotate service token secrets"
and "Recover a leaked service token"). Whether the API refuses a future expiry for such a token with an error is **unverified**; this
procedure never sends one.

Cloudflare's docs say "A token reported as leaked cannot be re-enabled until you rotate its secret" and "Rotation does not
automatically re-enable a disabled token" (the same page; re-enabling before the rotation returns `409`), and that Cloudflare emails
when a secret-scanning partner reports a leaked token. That a report disables the token is therefore inferred, not stated: treat it as
unverified, and read `note=token-disabled` and the dry run's refusal instead of assuming. The script's `--revoke-previous-now`
accepts a target with `enabled=false` (an absent `enabled` counts as enabled) and prints `note=token-disabled`; `--expires-at` mode
still refuses it as `reason=token-target-mismatch`. A disabled token keeps every deploy failing until it is re-enabled (not for seconds),
and the canary below fails until then. Re-enabling is an `Operator-authorizes:` production write after the rotation: use the token's
page under Service Tokens in Cloudflare Zero Trust (the dashboard; the menu path is unverified); the API shape for re-enabling is
unverified, so do not guess a field. The script has no mode for it.

1. Stage the rotation token as in routine step 1 above (`Operator-authorizes:`).
2. **Agent-runnable (read-only):** `cf-access-deploy-token-mint.sh --rotate-secret --revoke-previous-now` (dry run;
   `hazard=revoke-previous-now` banner). Then `Operator-authorizes:` the same command with `--apply`, run detached as in routine step 3
   above. The POST body is an empty JSON object `{}`, so the leaked secret dies at the POST and deploys fail until both holder writes
   land (holder 1 first, so the release path on holder 2 stays down until its write or the copy recipe), and for as long as the token
   stays disabled.
3. A re-run is safe in this mode, but not blindly: follow the Partial writes bullet for the printed `cause=`. In short, with `written=`
   empty and `cause=write-refused` re-run the same command; with `cause=write-timeout`, `readback-failed` or `digest-mismatch` run the
   compare recipe and canary holder 1 first; with `written=` non-empty copy holder 1 to holder 2 with the copy recipe.
4. If the step-2 log printed `note=token-disabled`, re-enable the token (above). Then do routine step 4 (check, and if due refresh, the
   token's own expiry), routine step 5 (revoke the rotation token) and routine step 6 (canary both holders). There is no post-expiry canary here:
   `--revoke-previous-now` has no overlap.

Delete-and-remint is only for when the token id itself must change or Cloudflare rejects the in-place rotation.

### Fallback: new token id (two-PR swap)

Use this only when a NEW token id is wanted (in-place rotation rejected, the token itself compromised beyond its secret, or both holders
dead after a failed re-run).

1. **Mint** a new Access service token in Cloudflare, outside Terraform. **No tooling covers this today:** the script's first-mint mode
   refuses as `reason=token-exists` while any token named `github-actions-deploy` exists, and it writes the holders immediately, so it
   cannot be used here, and no other script mints a second token under a new name. The owner mints it by hand in the Cloudflare
   dashboard (a TTY-bound, owner-run step) or builds the tooling first. While two tokens exist, the Inngest expiry check picks the
   first token of that name it lists, so give the interim token a distinct name or accept that ambiguity. Keep its id (a UUID); capture
   the client id and secret into a 0600 local file without printing them. Do not write the live Doppler holders yet and do not delete the old token yet: writing the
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

**`ci_ssh` (evicted from Terraform state, #10582).** Out-of-band `/rotate` into single-holder Tier-B Doppler `soleur-ssh-bridge/prd`; see [`ci_ssh` Service Token (`--target ci-ssh`, #10582)](#ci_ssh-service-token---target-ci-ssh-10582) below. The legacy `apply_target=ci-ssh-token-replace` workflow arm and `sync-ci-ssh-access-token.sh` are retired.

## Factory runner token (`soleur-factory-runner-staging`, #14326)

ADR-352's factory runner adds a third Soleur-account service token. It is **built, not provisioned**: the token exists
only from the runner's A1 stage
(`knowledge-base/engineering/operations/runbooks/adr-344-factory-runner-tunnel-cutover.md` §3.2).

- **Resource:** `cloudflare_zero_trust_access_service_token.factory_runner[0]` in
  `apps/factory-orchestrator/infra/runner-access.tf` (Terraform-managed, `duration = "8760h"`,
  `create_before_destroy`). The Access policy `factory_runner` includes only this token, and it is never
  `any_valid_service_token` (`main.test.sh` refuses that).
- **Holders:** Doppler `soleur/dev_factory_staging` `FACTORY_RUNNER_ACCESS_CLIENT_ID` and
  `FACTORY_RUNNER_ACCESS_CLIENT_SECRET`, written by the same apply (`doppler_secret.runner_worker_access_client_*`).
  They are read by `runner-access-jwt-probe.sh`, the `--target runner` smoke and the runner DR drill, and from #14327
  on by the staging Worker's runner bindings. The runner host never holds this token. Its origin-side check validates
  the Access JWT that the edge mints, not the token.
- **Expiry monitoring:** `cloudflare_notification_policy.service_token_expiry` (`alert_type =
  "expiring_service_token_alert"`) in `apps/web-platform/infra/tunnel.tf` sits on the Soleur account and is
  account-wide there, so it covers this token as well. No policy was added in the factory root. The gate is the
  cutover runbook §2.2 item 5 read, and after A1 the token's `expires_at` must be more than 30 days out.
- **Rotation (#14450):** in place, through the Guard 1 set `token-rotation` of `runner-apply.sh`. The procedure is
  below. It is **unproven live**: it was tested only against a local stand-in of both APIs, until the rehearsal between A1
  and A2 (cutover runbook §3) has passed.

### Rotate the factory runner token

`runner_apply` is the function of §3.0 of the [cutover runbook](adr-344-factory-runner-tunnel-cutover.md). Each command
block includes its definition and runs from the root of the apply checkout; run an `--apply` in the background.

**1. Which change you need.**

- **A renewal near the expiry** is `POST /accounts/{account_id}/access/service_tokens/{token_id}/refresh`. It keeps the
  secret, moves `expires_at` and plans no change.
- **A rotation** replaces the secret. It is not proven to move `expires_at`.
- **An expired token:** refresh it, then rotate it. **A disabled token:** rotate it, then enable it through the API (the
  request for that is unverified). Refresh and enable each run under their own authorization hold.
- Never remove `client_secret_version` and `previous_client_secret_expires_at` while the token exists, and never lower an
  applied version: both plan a new rotation. After a teardown, the PR that creates the token again starts without them.

**2. The PR.** First run `runner_apply steady` and apply what it lists, under its own authorization hold: the owner names
that exact `--apply` command. From Apply B on, until the mode is committed, pass `--dispatch-mode hetzner_tunnel` on both
runs; without it the plan moves dispatch back to the sink. Stop if the list holds a row that you do not expect. Skip this
for a repair or a leak, because `steady` can refuse then.

In `runner-access.tf`, set both attributes in one commit, as literals (the provider refuses one without the other):

- `client_secret_version`: the next integer. The token starts at 1 without the attribute, so the first bump is 2.
- `previous_client_secret_expires_at`: a UTC time such as `"2027-03-01T12:00:00Z"`, until which the old secret also works.
  The overlap covers the merge, the apply and the restart of each holder. It may not cover a repair: a second bump may end
  the original secret at once (unverified, see "One-previous-secret hazard" above), so treat the holders as failing until
  the repair is applied. A repair bump may end the old secret at once with a time in the past.

A merged bump that is not applied blocks every other set, so apply it next. A bump that was never applied may be reverted;
the next one then uses a higher version.

**3. Apply and verify.** Confirm that the committed expiry is still ahead (not for a leak or the rehearsal). Then:

```bash
runner_apply token-rotation
runner_apply token-rotation --apply '<path printed by the plan>'
```

Authorization hold: the `--apply` command above replaces a live credential. The agent runs it only after the owner names
this exact command in the session.

- Do not run `--preflight` for it: that creates a disposable tunnel and project and tests nothing of a token write.
- From Apply B on, until the mode is committed, pass `--dispatch-mode hetzner_tunnel` on both runs.
- Guard 1 admits exactly two updates, the token and `doppler_secret.runner_worker_access_client_secret[0]`, only with a
  version that rises, and only when no other attribute of the two changes. It names an attribute that does. If `name` or
  `duration` was changed outside Terraform, restore it first.
- Success is `secret=changed` in the output and `exit=0` as the last line of the run's result file (§3.0 of the cutover
  runbook says where it is). Terraform reports success also when the API keeps the old secret, so the script compares the
  secret in the state with the one in the reviewed plan. It prints only the word, never a value. It also refuses a token
  that is disabled or expired.
- At stage `access` there is no hostname, so that is the only check. From A3 on, also run `runner-access-jwt-probe.sh`.

**4. A leaked secret.** Close the source first. Always call `/rotate`. The answer holds the new secret, so the command
discards it and prints only the status, which must be `200`. The first command prints the `<token_id>` for the second:

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets CF_FACTORY_API_TOKEN -- bash -c 'printf "Authorization: Bearer %s\n" "$CF_FACTORY_API_TOKEN"' \
  | curl --disable --noproxy '*' -fsS --proto '=https' --max-time 30 -H @- \
      "https://api.cloudflare.com/client/v4/accounts/66d4f93f7397f196544e9fe84c3557c2/access/service_tokens?per_page=100" \
  | jq -r '.result[] | select(.name == "soleur-factory-runner-staging") | .id'
doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets CF_FACTORY_API_TOKEN -- bash -c 'printf "Authorization: Bearer %s\nContent-Type: application/json\n" "$CF_FACTORY_API_TOKEN"' \
  | curl --disable --noproxy '*' -sS --proto '=https' --max-time 30 -o /dev/null -w '%{http_code}\n' -H @- -X POST --data '{}' \
      "https://api.cloudflare.com/client/v4/accounts/66d4f93f7397f196544e9fe84c3557c2/access/service_tokens/<token_id>/rotate"
```

Authorization hold: the `/rotate` command above ends a live credential. The agent runs it only after the owner names this
exact command, with the token id, in the session.

- Cloudflare documents that the old secret then ends at once. This is unproven live here. After a timeout or a 5xx, call it
  once more. After any other result, treat the old secret as live.
- Then merge and apply a PR that raises the version by **2**, with an expiry in the past. It is not documented whether the
  endpoint moves the version counter of the API. The holders fail until that apply.
- If the leak came from the state, a saved plan or `dev_factory_staging`, `FACTORY_RUNNER_DISPATCH_HMAC_SECRET` and
  `CALLBACK_HMAC_SECRET` leaked too. Apply the bump above first. Then, at `tunnel_up`, merge a PR that raises
  `runner_secret_generation` and apply `callback-rotation` under its own hold, from Apply B on with
  `--dispatch-mode hetzner_tunnel` on both runs until the mode is committed: it replaces both secrets and the host.
- At `access` or `host` no set rotates them. `FACTORY_RUNNER_DISPATCH_HMAC_SECRET` has no host copy or Worker binding yet:
  record it as leaked, go on to `tunnel_up`, and rotate there before Apply B. `CALLBACK_HMAC_SECRET` is live in the Worker
  until then.
- Do not use §7.2 of the cutover runbook for this: its step 3 deletes the token. The other secrets of that source are not
  covered here, and the leak is not contained while they are live: `FACTORY_DISPATCH_HMAC_SECRET` (Worker and sink) and
  `PRIVACY_HMAC_SECRET` (Worker) among them. Record them on #14327.
- Access sessions that were already issued can last 15 more minutes (`session_duration`). Revoke the tokens of the
  application, or wait, before the leak counts as contained.
- Do not delete the token: no set admits the create that would follow.
- Outside a leak, never call `/rotate`: the state and the Doppler holders would keep the old secret.

**5. When it does not end with `secret=changed` and `exit=0`.** The first row that fits counts.

| What you see | What to do |
|---|---|
| `secret=changed`, then `exit=130` or `exit=143` | the rotation is complete and checked, and a signal ended the run after it: do not bump again |
| a refusal of this run in the output (except `another run already used this plan` and `errored.tfstate`, which report an earlier run: use the next row), or a result file of this run that has an `exit=` line but no `apply of set token-rotation started` line | nothing was applied: fix the cause, plan again and apply the same version |
| a killed run, no `exit=` line, no result file and no refusal in the output (a reboot or a logout removes the file), or `secret=unreadable` | the token may have been rotated: follow "A killed run" in §3.0 of the cutover runbook, then bump again |
| a 4xx answer on the token | nothing was rotated: fix the cause, then apply the same version |
| the apply failed for another reason, or the reason was lost with the output | bump again in a new PR and apply the same set. Until then every other set is refused, the two host rollbacks included |
| `secret=unchanged`, and an earlier apply of this version was attempted, or a rotation has printed `secret=changed` before, or `/rotate` was called and this is the first bump after it | bump again |
| `secret=unchanged` on the first clean apply, or `secret=absent` | do not bump again: the API may not return the new secret at all. The stored pair works until the committed expiry; after a past expiry it may already be dead. Build a set that replaces the token (ADR-352, addendum 2026-12-26) |
| `secret=changed`, but the token is not live | the secret is new: do not rotate again. Read `enabled` and `expires_at` of the token through the API. Refresh an expired token or enable a disabled one (part 1). If both are good there, only the state lacks them: record that on the issue of the rotation |

**`CF_API_TOKEN_DNS_EDIT` has a second consumer (#14326).** The factory root manages its one DNS record,
`cloudflare_dns_record.factory_runner[0]` (`factory-runner-staging.soleur.ai`), through a `cloudflare.dns` provider
alias. That alias reads `CF_API_TOKEN_DNS_EDIT` from `soleur/prd_terraform` into process memory at plan time, through
the outer Doppler run of `apps/factory-orchestrator/infra/scripts/runner-apply.sh`. No copy is stored. A rotation
of that token needs no factory-root change. Revoking the old value before the new one is in `soleur/prd_terraform`
breaks every factory-root plan at the `host` or `tunnel_up` stage (a guard refuses an empty token there). After a
rotation, `runner-apply.sh --preflight <stage>` proves the new value against the zone's DNS records.

## Verification

After any rotation method, run the owner-named canary and probe of that procedure. For the deploy pair that is step 6 of the routine
rotation: prove the new pair through both holders' consumer paths (`git-data-cutover.yml` for holder 1, `canary-status.yml` for holder 2)
during the overlap, then check the token's own expiry (step 4) and prove the new pair still deploys after the old secret's expiry. A workflow
dispatch is a production action and runs only when the owner names that exact dispatch.

## Key Details

- **Token name:** `github-actions-deploy`
- **Resource:** none (forgotten from Terraform state by #9294; the token itself lives in Cloudflare)
- **Admitted ids:** `local.deploy_service_token_ids` in `apps/web-platform/infra/tunnel.tf`
- **Secrets:** Doppler `soleur-infra-privileged/prd` and `soleur-deploy-channel/prd` `CF_ACCESS_CLIENT_ID` / `CF_ACCESS_CLIENT_SECRET`. The legacy Tier-A `soleur/prd_terraform` and repository-level GitHub Actions copies are deleted and must not be recreated by rotation tooling. A re-created name in `soleur/prd_terraform` is detected (repository-level copies are not): see [Names-only absence check](#names-only-absence-check-13587).
- **Default lifetime:** 8760h (~1 year) as minted by the script (`TOKEN_DURATION`)
- **Created / expiry of the live token:** not recorded here. The committed id first appears in `tunnel.tf` on 2026-11-28 (#12958), so it is
  newer than the legacy token (created 2026-03-21, expiry ~2027-03-21, which no longer governs deploys). Read the live value with the
  rotation dry run's `token_expires_at=` line; do not trust a date written here.
- **Monitoring of this token:** unproven (see Monitoring); the rotation dry run is the reliable read.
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
2. Deleting the logs does not resolve the exposure: a public log may already have been read or copied. Every value the token could read is in scope until the off-list line is shown to carry none, and the readable values are ROTATED, not only ticketed. Owner-run, in this order: the deploy webhook HMAC secret (with a `webhook_secret_generation` bump in the same PR, see the section "Webhook HMAC secret" below; the hosts keep accepting the leaked value as `_NEXT` until Phase C, so for a leak run Phases A to C back to back and treat Phase C as the revocation), then the deploy SSH key, then the Stripe webhook secret, then the R2 state keys, then the rest of the config.
3. Open an incident with `soleur:incident`. Disclosure is decided on the exposure (a value was in a public log), not on whether use of the value was observed.
4. After the logs are deleted the probe can no longer read those runs, so later sweeps exit 3 (CANNOT ESTABLISH). The owner closes the follow-through tracker with a link to the incident.

## Webhook HMAC secret (`WEBHOOK_DEPLOY_SECRET`) — three generations

The deploy webhook signs requests with a separate secret from the Access pair above, and its delivery to the hosts works differently. Since #13382 the delivery triggers in `apps/web-platform/infra/server.tf` hash only credential-free renders and the committed `webhook_secret_generation` literal. **Changing `WEBHOOK_DEPLOY_SECRET` or `WEBHOOK_DEPLOY_SECRET_NEXT` in Doppler on its own changes nothing on the hosts.** Every change to either value needs a `webhook_secret_generation` bump in the same PR, or the apply reports no changes and the hosts keep the old rules.

Never swap the primary in one step. Signers would move to the new value while the hosts still accept only the old one, so every hook would return 403, including the fix-up push to web-1. Rotate in three phases after a Phase 0, each phase one PR that bumps the generation by one (`"0"` to `"1"` to `"2"` to `"3"`). Phase A needs no render change (only the one-line generation bump): the dual-secret render and the generation literal are already on `main`.

**Where each name lives.** Both values are 32 to 128 characters of `[A-Za-z0-9._~+/=-]` (`openssl rand -hex 32` gives 64) and `_NEXT` must differ from the primary; `server.tf` fails an apply that breaks either rule, without printing the value.

| Name | Doppler config | Read by |
|---|---|---|
| `WEBHOOK_DEPLOY_SECRET` (primary) | `soleur-deploy-channel/prd` and `soleur-infra-privileged/prd` | signers: the narrow-loader workflows (`canary-status`, the release) read `soleur-deploy-channel/prd`, the Tier-B workflows (`git-data-cutover`, `apply-deploy-pipeline-fix`) read `soleur-infra-privileged/prd`; Terraform reads it as `TF_VAR_webhook_deploy_secret` |
| `WEBHOOK_DEPLOY_SECRET_NEXT` | `soleur-infra-privileged/prd` only | Terraform only: the infra-credentials loader exports it as `TF_VAR_webhook_deploy_secret_next`. Nothing in `soleur-deploy-channel` reads it. Never write it to `soleur/prd_terraform` (the [names-only absence check](#names-only-absence-check-13587) flags it there) or any other `soleur/*` config (not checked). |

**Readers check, before Phase 0.** **Agent-runnable (read-only):** a signer the table does not list would stay on the old value and fail once Phase C retires it. Run the [names-only absence check](#names-only-absence-check-13587), and `git grep -n 'secrets\.WEBHOOK_DEPLOY_SECRET' origin/main -- .github` must print nothing (every workflow loads the value through the narrow loader from `soleur-deploy-channel/prd`; no repository-level GitHub secret holds it). Any other hit is a reader to move before Phase 0.

**Labels.** `Operator-authorizes:` marks every Doppler write, every merge of a generation-bump PR and every workflow dispatch: an agent runs it only after the owner's typed go names the exact command (a menu answer is not authorization). **Agent-runnable (read-only)** marks reads and probes. The two local file acts (Phase 0's copy and the final delete) are labelled `Operator-authorizes:` too. No value is ever printed or put on a command line.

<!-- lint-infra-ignore start: deferred-orchestrator prose. Every act these paragraphs name is run by an agent on the owner's typed go (Operator-authorizes:); the owner authorizes, never performs, an infra step. No SSH, no hand-run terraform. -->

**Freeze, Phase 0 to Phase C.** No merge to `main` that touches `apps/web-platform/infra/**`, the `apply-deploy-pipeline-fix` path list or any release-triggering path, other than the rotation's own bump PRs, and no web-host creation or replace (a new host bakes the then-current primary from cloud-init and never receives `_NEXT`). Releases and the two apply workflows fire on every such push, so the freeze is a merge freeze. Before merging a generation-bump PR confirm no `web-platform-release`, `apply-web-platform-infra` or `apply-deploy-pipeline-fix` run is in progress or queued (`gh run list -w <workflow> -s in_progress`, then `-s queued`): the two apply workflows share the concurrency group `terraform-apply-web-platform-host` and GitHub keeps one pending run per group, so a second queued push cancels the first (a release runs in its own per-commit group). A release that lands before generation 3 is HMAC-safe (hosts accept both keys) but delays delivery; wait for it to finish. Never put `[skip-deploy-fix-apply]` in a bump PR's commits or body. Announce the freeze on #9294 at Phase 0 and lift it after Phase C. One operator at a time, and not alongside an Access-pair rotation.

**Phase 0 (retain).** `Operator-authorizes:` (it copies the live primary to a local file; it is not a Doppler write, but it persists a production signing key, so an agent runs it only on the owner's go). Before the first Doppler write, keep the old primary: the Phase C probe needs it. The file `webhook-old` lives in a 0700 directory under `~/.local/state`, outside every worktree and surviving reboots (never `/tmp`), and its sha256 goes to a second 0600 file beside it, `webhook-old.sha256`. The recipe refuses a symlinked or foreign directory, a directory inside a git work tree (or one git cannot classify), an existing file (a second run after Phase B would replace the old value with the new one), a rotation already started (`_NEXT` present) and two primaries that differ, creates both files exclusively, and reads the key back before it writes the fingerprint. The directory `~/.local/state/soleur-rotation-9294` is spelled out in every block and in the delete command; to use another, change every occurrence in this section (there is no override variable).

**The fingerprint stays local** (Ruled by CTO agent, 2026-12-11). The old primary's generation is not recorded anywhere, so its entropy is unknown and a public sha256 of it could be brute-forced offline. Post on #9294 only the sentence "old primary retained, fingerprint kept locally" and the deadline by which both files are deleted. Post a full sha256 on the epic only for a value known to be machine-generated random of at least 32 bytes (as Phase A's `openssl rand -hex 32` value is); otherwise keep it local. The key file is a live signing key in plaintext until it is deleted, and a backup or sync tool that copies `~/.local/state` copies it too: exclude the directory from backups for the duration. If the rotation is abandoned before Phase C, `Operator-authorizes:` delete both files with `shred -u` and say so on #9294, but only while the state block below prints `old` for both primaries: once W=1 has run, the retained file can be the only copy of the old value, so finish Phase B (or use the hand rollback) before deleting anything; `shred` is best effort on copy-on-write filesystems and SSDs, and the key stays live until a later rotation retires it.

<!-- lint-infra-ignore end -->

```bash
(
  set +x
  set -o pipefail
  umask 077
  d="$HOME/.local/state/soleur-rotation-9294"   # to use another directory, change every occurrence of this path in the section
  mkdir -p "$d" || { echo "retain: directory not creatable"; exit 1; }
  { [ ! -L "$d" ] && [ -O "$d" ]; } || { echo "retain: $d is a symlink or not yours"; exit 1; }
  case "$(realpath "$d")" in "$(realpath "$HOME")"/*) ;; *) echo "retain: $d resolves outside your home directory (a symlinked parent)"; exit 1 ;; esac
  chmod 700 "$d" || { echo "retain: chmod failed"; exit 1; }
  g="$(LC_ALL=C env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_CEILING_DIRECTORIES -u GIT_DISCOVERY_ACROSS_FILESYSTEM git -C "$d" rev-parse --is-inside-work-tree 2>&1)"
  case "$g" in *"not a git repository"*) ;; *) echo "retain: $d is inside a git work tree, or git could not tell; choose a directory outside every worktree"; exit 1 ;; esac
  for x in webhook-old webhook-old.sha256; do
    { [ ! -e "$d/$x" ] && [ ! -L "$d/$x" ]; } || { echo "retain: $d/$x already exists; refusing to overwrite what may be the only copy of the old value"; exit 1; }
  done
  names="$(timeout 60 doppler secrets --only-names --json -p soleur-infra-privileged -c prd 2>/dev/null | jq -r 'keys[]')" || { echo "retain: names unreadable"; exit 1; }
  ! grep -qx WEBHOOK_DEPLOY_SECRET_NEXT <<<"$names" || { echo "retain: WEBHOOK_DEPLOY_SECRET_NEXT exists, so a rotation has started; do not run Phase 0 now"; exit 1; }
  v="$(timeout 60 doppler secrets get WEBHOOK_DEPLOY_SECRET --plain --raw -p soleur-deploy-channel -c prd 2>/dev/null)" || { echo "retain: deploy-channel primary unreadable"; exit 1; }
  p="$(timeout 60 doppler secrets get WEBHOOK_DEPLOY_SECRET --plain --raw -p soleur-infra-privileged -c prd 2>/dev/null)" || { v=""; echo "retain: infra-privileged primary unreadable"; exit 1; }
  { [ -n "$v" ] && [ "$v" = "$p" ]; } || { v=""; p=""; echo "retain: the two primaries are empty or differ; resolve that before Phase 0"; exit 1; }
  p=""
  h="$(printf '%s' "$v" | sha256sum | cut -d' ' -f1)"
  ( set -o noclobber; printf '%s' "$v" >"$d/webhook-old" ) || { v=""; rm -f "$d/webhook-old"; echo "retain: write failed"; exit 1; }
  v=""
  [ "$(sha256sum <"$d/webhook-old" | cut -d' ' -f1)" = "$h" ] || { rm -f "$d/webhook-old"; echo "retain: read-back mismatch"; exit 1; }
  ( set -o noclobber; printf '%s\n' "$h" >"$d/webhook-old.sha256" ) || { rm -f "$d/webhook-old" "$d/webhook-old.sha256"; echo "retain: fingerprint write failed"; exit 1; }
  h=""
  echo "retain: done (key and fingerprint kept locally in $d)"
)
```

**Phase A (stage).** Hosts accept the old primary or the new value; signers still use the old one.

1. `Operator-authorizes:` write the new value to `WEBHOOK_DEPLOY_SECRET_NEXT` in `soleur-infra-privileged/prd` only. The recipe refuses when Phase 0 has not left both retained files, and when `_NEXT` already exists (a re-run would replace a value the hosts may already hold, or clobber the old value that W=3 parks there). The value is generated and piped on stdin (never argv; `printf '%s'` keeps a trailing newline out of the stored value, which the shape gate would reject):

```bash
(
  set +x
  set -o pipefail
  d="$HOME/.local/state/soleur-rotation-9294"
  { [ -s "$d/webhook-old" ] && [ -s "$d/webhook-old.sha256" ]; } || { echo "stage: no retained key in $d; run Phase 0 first (once _NEXT exists, Phase 0 refuses)"; exit 1; }
  names="$(timeout 60 doppler secrets --only-names --json -p soleur-infra-privileged -c prd 2>/dev/null | jq -r 'keys[]')" || { echo "stage: names unreadable"; exit 1; }
  ! grep -qx WEBHOOK_DEPLOY_SECRET_NEXT <<<"$names" || { echo "stage: WEBHOOK_DEPLOY_SECRET_NEXT already exists; refusing to overwrite it (this rotation's own value: continue at step 2; otherwise see Resume by observed state)"; exit 1; }
  v="$(openssl rand -hex 32)" && [ "${#v}" -eq 64 ] || { echo "stage: could not generate a value"; exit 1; }
  printf '%s' "$v" | timeout 60 doppler secrets set WEBHOOK_DEPLOY_SECRET_NEXT --silent --no-interactive -p soleur-infra-privileged -c prd >/dev/null 2>&1 || { v=""; echo "stage: write failed"; exit 1; }
  v=""
  echo "stage: done"
)
```

2. `Operator-authorizes:` the PR that changes `webhook_secret_generation = "0"` to `"1"` in `apps/web-platform/infra/server.tf` (one line) and its merge. The merge triggers `apply-web-platform-infra` and `apply-deploy-pipeline-fix` (`server.tf` is in its `paths:`).
3. Both hosts must report delivered. **Agent-runnable (read-only):** find the push-triggered run (`gh run list -w apply-deploy-pipeline-fix.yml -b main -e push -L 5 --json databaseId,headSha,createdAt,conclusion`), confirm its `headSha` is the merge commit of the generation-bump PR (`gh pr view <n> --json mergeCommit --jq .mergeCommit.oid`; a run for any other commit is not evidence) and that it concluded `success`, then list the delivery lines from the repository root (they print resource names, never values; an unreplaced run-id placeholder makes `gh` fail and the block say so; it ends with `delivered=<n>/3`). Wait for the run to be `completed` first (`gh run watch <id> --exit-status`). "Delivered" means each of the three resources has a `Creation complete` line in a successful run: web-1 is `deploy_pipeline_fix` and `infra_config_handler_bootstrap`, web-2 is `deploy_pipeline_fix_web2`. Take the union across the push run for the merge commit and any later re-dispatch (a re-dispatch after a partial failure only replaces what the failed run left tainted, and its `headSha` is whatever `main` is then); record which run id supplied each line. Three different states look alike and are not: an apply job `skipped` (the kill switch), a run still queued, and no push run at all for the merge SHA after about 5 minutes. Only the first and the last call for `Operator-authorizes:` a `workflow_dispatch` of `apply-deploy-pipeline-fix.yml` on `main`; a queued run is waited for. A web-1-updated, web-2-failed run is re-dispatched the same way before the next phase; the generation literal makes the push idempotent.

```bash
(
  set -o pipefail
  id="<the run id of the push-triggered apply-deploy-pipeline-fix run>"
  log="$(gh run view "$id" --log)" || { echo "delivery: run log unreadable (check the run id)"; exit 1; }
  got="$(grep -oE 'terraform_data\.(deploy_pipeline_fix_web2|deploy_pipeline_fix|infra_config_handler_bootstrap): Creation complete' <<<"$log" | sort -u)"
  [ -z "$got" ] || printf '%s\n' "$got"
  echo "delivered=$(grep -c 'Creation complete' <<<"$got")/3 in run $id"
)
```

4. **Agent-runnable (read-only):** the probe below with `P=A`. Expect `new_key_http=200 old_key_http=200` (the new key is `_NEXT`, the old key is the live primary).

**Phase B (promote).** Signers move to the new value; hosts still accept both.

**Gate (hard stop).** Run no W write unless the Phase A delivery check printed three lines for the merge commit of the generation-"1" PR and the Phase A probe printed `probe: as expected` (`new_key_http=200 old_key_http=200`). W=1 moves the signers to the new value, so with hosts that do not yet accept `_NEXT` every signed request, including the push that would fix it, returns 403.

1. **Agent-runnable (read-only):** before any write, compare the local fingerprint (`webhook-old.sha256`) with the retained key file and the live primary (both read into variables, never printed). Expect `equal`. `differ` means the primary changed since Phase 0, or any W has already run (see Resume by observed state): do not continue until the table below names the state.

```bash
(
  set +x
  set -o pipefail
  d="$HOME/.local/state/soleur-rotation-9294"
  want="$(cat "$d/webhook-old.sha256" 2>/dev/null)"
  a="$(cat "$d/webhook-old" 2>/dev/null)"
  b="$(timeout 60 doppler secrets get WEBHOOK_DEPLOY_SECRET --plain --raw -p soleur-deploy-channel -c prd 2>/dev/null)" || b=""
  if [ -z "$want" ] || [ -z "$a" ] || [ -z "$b" ]; then a=""; b=""; echo unreadable; exit 1; fi
  ha="$(printf '%s' "$a" | sha256sum | cut -d' ' -f1)"
  hb="$(printf '%s' "$b" | sha256sum | cut -d' ' -f1)"
  a=""; b=""
  if [ "$ha" = "$want" ] && [ "$hb" = "$want" ]; then echo equal; else echo differ; exit 1; fi
)
```

2. `Operator-authorizes:` three writes, each its own owner-named command, in this order (set `W` to 1, then 2, then 3 in the block). The owner's go must quote the `W=<n>` line and its write; a go that names only "Phase B" or "the promote block" authorizes nothing. W=1 sets the primary in `soleur-deploy-channel/prd` to the new value (read from `_NEXT`); W=2 sets the primary in `soleur-infra-privileged/prd` to the same value; W=3 sets `WEBHOOK_DEPLOY_SECRET_NEXT` in `soleur-infra-privileged/prd` to the old value (from the retained file), and only there. The new value stays in `_NEXT` until W=3 and the old one stays in the retained file, so neither exists only in memory. The block refuses W=2 and W=3 until the deploy-channel primary has moved off the old value, refuses W=3 unless both primaries and `_NEXT` are the same new value (so W=3 cannot re-stage the old value after Phase C), and refuses W=1 or W=2 after W=3. Run W=3 immediately after W=2: between them `_NEXT` equals the primary in `soleur-infra-privileged/prd`, and `server.tf` rejects any plan or apply in that gap. Open the generation-"2" PR only after W=3.

```bash
(
  set +x
  set -o pipefail
  W=1   # run this block three times, W=1 then W=2 then W=3, each as its own owner-named command
  f="$HOME/.local/state/soleur-rotation-9294/webhook-old"
  dget() { timeout 60 doppler secrets get "$1" --plain --raw -p "$2" -c prd 2>/dev/null; }
  old="$(cat "$f" 2>/dev/null)"
  [ -n "$old" ] || { echo "promote: retained old value unreadable or empty"; exit 1; }
  [ "$(printf '%s' "$old" | sha256sum | cut -d' ' -f1)" = "$(cat "$f.sha256" 2>/dev/null)" ] || { old=""; echo "promote: the retained key does not match its fingerprint"; exit 1; }
  case "$W" in
    1) dp=soleur-deploy-channel dn=WEBHOOK_DEPLOY_SECRET ;;
    2) dp=soleur-infra-privileged dn=WEBHOOK_DEPLOY_SECRET ;;
    3) dp=soleur-infra-privileged dn=WEBHOOK_DEPLOY_SECRET_NEXT ;;
    *) echo "promote: W must be 1, 2 or 3"; exit 1 ;;
  esac
  if [ "$W" != 1 ]; then
    # W=2 and W=3 need W=1 done: the deploy-channel primary must already differ from the old value.
    cur="$(dget WEBHOOK_DEPLOY_SECRET soleur-deploy-channel)" || { old=""; echo "promote: deploy-channel primary unreadable"; exit 1; }
    { [ -n "$cur" ] && [ "$cur" != "$old" ]; } || { old=""; cur=""; echo "promote: the deploy-channel primary is still the old value (or unreadable); run W=1 first"; exit 1; }
  fi
  if [ "$W" = 3 ]; then
    # W=3 parks the OLD value in NEXT: both primaries must already be the same new value.
    ip="$(dget WEBHOOK_DEPLOY_SECRET soleur-infra-privileged)" || { old=""; cur=""; echo "promote: infra-privileged primary unreadable"; exit 1; }
    { [ -n "$ip" ] && [ "$ip" = "$cur" ]; } || { old=""; cur=""; ip=""; echo "promote: W=2 has not run, or the two primaries differ"; exit 1; }
    nx="$(dget WEBHOOK_DEPLOY_SECRET_NEXT soleur-infra-privileged)" || nx=""
    [ "$nx" = "$cur" ] || { old=""; cur=""; ip=""; nx=""; echo "promote: NEXT is not the new primary (absent after Phase C, or W=3 already ran); refusing W=3"; exit 1; }
    nx=""
    cur=""; ip=""; v="$old"
  else
    v="$(dget WEBHOOK_DEPLOY_SECRET_NEXT soleur-infra-privileged)" || { old=""; cur=""; echo "promote: NEXT unreadable"; exit 1; }
    { [ -n "$v" ] && [ "$v" != "$old" ]; } || { v=""; old=""; cur=""; echo "promote: NEXT is empty, or already the old value (W=3 has run: do not repeat W=1 or W=2)"; exit 1; }
  fi
  old=""; cur=""
  printf '%s' "$v" | timeout 60 doppler secrets set "$dn" --silent --no-interactive -p "$dp" -c prd >/dev/null 2>&1 || { v=""; echo "promote: write $W failed"; exit 1; }
  v=""
  echo "promote: write $W done"
)
```

3. `Operator-authorizes:` the PR that changes the generation to `"2"` and its merge; then repeat the Phase A delivery check (three lines).
4. `Operator-authorizes:` `gh workflow run canary-status.yml --ref main` once, and `gh run watch <id> --exit-status` it (find the run as in the removal procedure above). It signs with the new primary through Access and fails on any non-200.
5. `Operator-authorizes:` one release (the owner names it). It deploys web-1 and fans out to web-2, so it exercises both hosts with the new primary; read the release's own `Verify peer deploy completion` step. This is the only release the freeze allows.

**Resume by observed state.** Read the state before acting after any interruption with the state block below (it prints how the three names compare with the retained value, never a value); do not re-run Phase B step 1 once any W has run (it prints `differ` from then on, by design).

| Observed state | Meaning | Action |
|---|---|---|
| `_NEXT` present, both primaries still the old value | Phase A written, bump not yet applied | Continue at Phase A step 2 |
| deploy-channel primary new, infra-privileged primary old | W=1 done | Run W=2, then W=3 at once |
| both primaries new and equal to `_NEXT` | W=2 done, W=3 not yet | Run W=3 now: until then `server.tf` rejects every plan and apply (and the scheduled drift run) |
| `_NEXT` equals the retained old value, primaries new | Phase B writes done | Continue at Phase B step 3 |
| `retained: absent` after W=2 | old value unrecoverable locally | `Operator-authorizes:` deleting `_NEXT` restores plans (hosts keep accepting both until the next render); whether Doppler's change history still holds the old value is unverified |

**Agent-runnable (read-only):** the state block. Each name prints `old` (equals the retained value), `dc` (equals the deploy-channel primary but not the old value), `other` or `none` (absent or unreadable).

```bash
(
  set +x
  set -o pipefail
  d="$HOME/.local/state/soleur-rotation-9294"
  dget() { timeout 60 doppler secrets get "$1" --plain --raw -p "$2" -c prd 2>/dev/null; }
  hx() { if [ -n "$1" ]; then printf '%s' "$1" | sha256sum | cut -d' ' -f1; else echo none; fi; }
  o="$(hx "$(cat "$d/webhook-old" 2>/dev/null)")"
  a="$(hx "$(dget WEBHOOK_DEPLOY_SECRET soleur-deploy-channel)")"
  b="$(hx "$(dget WEBHOOK_DEPLOY_SECRET soleur-infra-privileged)")"
  n="$(hx "$(dget WEBHOOK_DEPLOY_SECRET_NEXT soleur-infra-privileged)")"
  cls() { if [ "$1" = none ]; then echo none; elif [ "$1" = "$o" ]; then echo old; elif [ "$1" = "$a" ]; then echo dc; else echo other; fi; }
  [ "$o" = none ] && echo "retained: absent" || echo "retained: present"
  echo "deploy-channel primary: $(cls "$a")"
  echo "infra-privileged primary: $(cls "$b")"
  echo "_NEXT: $(cls "$n")"
)
```

Until Phase C lands the old value is still accepted (as `_NEXT`). The recipes above only move forward, so a bad Phase B is investigated, not undone with them. If signers must return to the old value by hand (`Operator-authorizes:` every write and the bump merge; values through files or stdin as in the recipes above, never argv): read the new value from a primary first, write the old value to both primaries and the new value to `_NEXT` in `soleur-infra-privileged/prd` (so `_NEXT` differs from the primary), bump the generation to the next unused integer (never reuse one) and run the delivery check. The same hand rollback stays valid after Phase C as long as the retained file still exists (any probe row other than the pass row keeps it): the next unused generation is then `"4"`. Once the pass row has shredded the file, no copy of the old value is left: go forward, not back.

**Phase C (retire).** Hosts accept only the new value.

1. `Operator-authorizes:` delete `_NEXT`, only after the state block prints `_NEXT: old` and `dc` for both primaries (W=3 done) and the Phase B step-3 delivery check printed three lines; the one exception is the `retained: absent` row of the resume table, where the state block cannot print `old`: `timeout 60 doppler secrets delete WEBHOOK_DEPLOY_SECRET_NEXT -p soleur-infra-privileged -c prd --yes >/dev/null 2>&1` (the bare command prints every remaining secret of the config).
2. **Agent-runnable (read-only):** confirm it is gone from both projects; expect `absent` for both.

```bash
(
  set -o pipefail
  for p in soleur-infra-privileged soleur-deploy-channel; do
    names="$(timeout 60 doppler secrets --only-names --json -p "$p" -c prd 2>/dev/null | jq -r 'keys[]')" || { echo "$p: unreadable"; continue; }
    if grep -qx WEBHOOK_DEPLOY_SECRET_NEXT <<<"$names"; then echo "$p: present"; else echo "$p: absent"; fi
  done
)
```

3. `Operator-authorizes:` the PR that changes the generation to `"3"` and its merge; then the delivery check (three lines).
4. **Agent-runnable (read-only):** the probe below with `P=C`: the new-key positive control must print `200` and the old key (from the retained file) must print `403`.
5. **Agent-runnable (read-only):** read the probe result:

| Outcome | Meaning | Action |
|---|---|---|
| new 200, old 403 (`as expected`) | Pass, once the step-3 delivery check printed all three lines (web-2's only evidence) | `Operator-authorizes:` delete both retained files (local only, it destroys the only copy of the old value: `shred -u "$HOME/.local/state/soleur-rotation-9294/webhook-old" "$HOME/.local/state/soleur-rotation-9294/webhook-old.sha256"; rmdir "$HOME/.local/state/soleur-rotation-9294"`), lift the freeze, record the result on #9294 |
| new 200, old 200 | Old key still accepted | Keep the files and the freeze. Re-run the delivery check, confirm `_NEXT` is absent, `Operator-authorizes:` re-dispatch; never lift the freeze. If it does not clear within one working day, post the state and a new deadline on #9294 |
| new 403 (any old) | New key rejected | Treat as an outage: keep the files, check the Access pair first, then use the hand rollback above |
| random key not 403, or the second new-key request not 200 | No verdict: the hook may not be enforcing the signature, or a request failed transiently | Keep the files and the freeze; re-run the probe; never read it as a pass (in Phase A it blocks W=1, in Phase C it keeps the files) |
| `unsigned` or `curl-failed` | No verdict | Read the marker the probe printed, fix, re-run |
| new 200, old 500 or any other code | A render lost the `or` arm (limit 3 below) | Keep the files and the freeze; read the rendered hook before anything else |

**The probe.** One signed, empty-body `GET` of the `deploy-status` hook (the hook accepts `GET` only; the HMAC covers the empty body) using the current Access pair from `soleur-deploy-channel/prd`. The key is read into a variable from Doppler or from the retained file, and the signature and the pair reach curl on its stdin config (`scripts/lib/bearer-curl.sh`, ADR-280): nothing is on argv and only the HTTP status is printed. The library is loaded from `origin/main`, not the working tree, so that a modified working-tree copy cannot run in a shell that goes on to load the Access pair and both keys; run it from any checkout of this repository. It is agent-runnable because it writes nothing, but it does read the live Access pair and both keys into its own subshell and sends authenticated requests to production.

```bash
(
  set +x
  set -o pipefail
  P=    # set to A after the Phase A apply (expect old=200 new=200) or C after the Phase C apply (expect old=403 new=200)
  git fetch -q origin main || { echo "probe: fetch of origin/main failed"; exit 1; }
  lib="$(git show origin/main:scripts/lib/bearer-curl.sh)" || { echo "probe: library not readable from origin/main"; exit 1; }
  source /dev/stdin <<<"$lib" || { echo "probe: library not loadable"; exit 1; }
  dget() { timeout 60 doppler secrets get "$1" --plain --raw -p "$2" -c prd 2>/dev/null; }
  CF_ACCESS_CLIENT_ID="$(dget CF_ACCESS_CLIENT_ID soleur-deploy-channel)" && CF_ACCESS_CLIENT_SECRET="$(dget CF_ACCESS_CLIENT_SECRET soleur-deploy-channel)" || { echo "probe: access pair unreadable"; exit 1; }
  case "$P" in
    A) OLD_KEY="$(dget WEBHOOK_DEPLOY_SECRET soleur-deploy-channel)"; NEW_KEY="$(dget WEBHOOK_DEPLOY_SECRET_NEXT soleur-infra-privileged)" ;;
    C) OLD_KEY="$(cat "$HOME/.local/state/soleur-rotation-9294/webhook-old" 2>/dev/null)"; NEW_KEY="$(dget WEBHOOK_DEPLOY_SECRET soleur-deploy-channel)" ;;
    *) echo "probe: P must be A or C"; exit 1 ;;
  esac
  [ -n "$OLD_KEY" ] && [ -n "$NEW_KEY" ] && [ "$OLD_KEY" != "$NEW_KEY" ] || { echo "probe: a key is unreadable or both keys are equal"; exit 1; }
  if [ "$P" = C ]; then [ "$(printf '%s' "$OLD_KEY" | sha256sum | cut -d' ' -f1)" = "$(cat "$HOME/.local/state/soleur-rotation-9294/webhook-old.sha256" 2>/dev/null)" ] || { echo "probe: the retained key does not match its fingerprint (any wrong key gets 403, so no verdict)"; exit 1; }; fi
  status() { # <key variable NAME>: one signed empty-body GET of the deploy-status hook; prints only the HTTP status
    local SIG CODE
    SIG="$(printf '' | bc_hmac_sha256_hex "$1")" || SIG=""
    [[ "$SIG" =~ ^[0-9a-f]{64}$ ]] || { echo unsigned; return 0; }
    CODE="$(bc_curl webhook-probe 'X-Signature-256:sha256=:SIG' 'CF-Access-Client-Id::CF_ACCESS_CLIENT_ID' 'CF-Access-Client-Secret::CF_ACCESS_CLIENT_SECRET' -- \
      -sS --max-time 20 -o /dev/null -w '%{http_code}' -X GET https://deploy.soleur.ai/hooks/deploy-status)" || CODE=curl-failed
    echo "$CODE"
  }
  RAND_KEY="$(openssl rand -hex 32)" || { echo "probe: openssl unavailable"; exit 1; }
  n="$(status NEW_KEY)"; o="$(status OLD_KEY)"; n2="$(status NEW_KEY)"; r="$(status RAND_KEY)"
  echo "probe: phase=$P new_key_http=$n old_key_http=$o new_key_again_http=$n2 random_key_http=$r"
  if [ "$P" = A ]; then want_old=200; else want_old=403; fi
  if [ "$n" = 200 ] && [ "$n2" = 200 ] && [ "$r" = 403 ] && [ "$o" = "$want_old" ]; then echo "probe: as expected"; else echo "probe: NOT as expected (unsigned or curl-failed is no verdict: read the marker above; a 403 on the new key means the Access pair or the new key is wrong, so an old-key 403 proves nothing)"; fi
)
```

Three limits to state with the result. (1) `deploy.soleur.ai` is pinned to web-1's private address (`tunnel.tf`), so the probe proves web-1 only; web-2's acceptance of the new key is evidenced by the Phase B release's peer verify, and its rejection of the old key rests on its generation-3 `deploy_pipeline_fix_web2` delivery line alone, **not independently probed**. (2) Cloudflare Access also answers 403 for a bad Access pair, so an old-key 403 counts only when the new-key control printed 200 both before and after it in the same run, and a random key's 403 shows the hook checks the signature at all. (3) 403 for a bad signature holds because every hook keeps the HMAC arm inside an `or` with `trigger-signature-soft-failures` (the comment on `local.hooks_json` in `server.tf`): webhook v2.8.2 turns a top-level mismatch into a 500, so a 500 means a render left the `or`.

## `ci_ssh` Service Token (`--target ci-ssh`, #10582)

`cloudflare_zero_trust_access_service_token.ci_ssh` was evicted from Tier-A-readable Terraform state in #10582 G1b PR-C (`removed { destroy = false }`; `ci_ssh_token_replace` and `sync-ci-ssh-access-token.sh` retired). Its committed UUID (`local.ci_ssh_service_token_ids` in `apps/web-platform/infra/tunnel.tf`, `CI_SSH_TOKEN_UUID` in `cf-access-deploy-token-mint.sh`) is `72661962-376e-4f77-8b9a-5205d6bab3f4`.

- **Single holder:** `soleur-ssh-bridge/prd` (`CI_SSH_ACCESS_TOKEN_ID`, `CI_SSH_ACCESS_TOKEN_SECRET`). No copy exists in `soleur/prd_terraform` after O-SSH-2 (continuously verified by `scheduled-terraform-drift.yml::deploy-channel-absent-check` once PR-D widens `tests/scripts/trio-baseline.tsv`). Because `ci_ssh` has only one Doppler holder, the dual-holder `Partial writes` copy/restore/compare recipes above do not apply; if a `--apply` write fails after the Cloudflare POST, re-run `--target ci-ssh --rotate-secret --expires-at <RFC3339Z> --apply` once write access is fixed.
- **Routine rotation (detached `setsid nohup`, same steps 1–5 as `deploy` above):**
  1. Derive IPv4 + IPv6 `/64` egress via `api.cloudflare.com/cdn-cgi/trace`, mint a short-lived `Access: Service Tokens Edit` token, and stage it into `soleur-infra-privileged/prd` as `CF_API_TOKEN_ACCESS_ROTATE` via `read -rs` (no concurrent Tier-B dispatches).
  2. Dry run (**agent-runnable, read-only**):

     ```bash
     bash apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh --target ci-ssh --rotate-secret --expires-at <RFC3339Z>
     ```

  3. Apply (`Operator-authorizes:`, detached):

     ```bash
     d="$(mktemp -d)"
     setsid nohup bash apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh --target ci-ssh --rotate-secret --expires-at <RFC3339Z> --apply >"$d/apply.log" 2>&1 &
     echo "log=$d/apply.log"
     ```

  4. Refresh expiry if `token_expires_at` is `unknown` or within 60 days: `POST /accounts/{account_id}/access/service_tokens/72661962-376e-4f77-8b9a-5205d6bab3f4/refresh`.
  5. Revoke `CF_API_TOKEN_ACCESS_ROTATE` in Cloudflare and delete it from `soleur-infra-privileged/prd`.
  6. Canary on `main`: dispatch `jump-dial-probe.yml` and `workspaces-luks-verify.yml` and confirm both pass green reading from `soleur-ssh-bridge/prd`.
- **CI SSH ED25519 keypair rotation:** see [ci-ssh-key-rotation.md](ci-ssh-key-rotation.md).

## Related: CLA Evidence R2 token rotation

The CLA evidence sidecar uses a separate Doppler config (`prd_cla`) and surfaces an R2 object-write API token to GitHub Actions via `DOPPLER_TOKEN_CLA`. Rotation of that token follows the Cloudflare R2 token rotation procedure (regenerate via Cloudflare dashboard or `terraform apply` against `apps/cla-evidence/infra/`, sync to Doppler `prd_cla`, no GitHub-secret edit required because the workflow reads via Doppler at run-time).

For end-to-end retrieval and inspection of the evidence layer (and the GDPR Art. 17 admin-override + tombstone protocol), see `cla-signature-evidence-retrieval.md`.
