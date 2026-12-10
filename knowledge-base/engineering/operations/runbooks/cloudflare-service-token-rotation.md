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
   Access: Service Tokens Edit, an `expires_on` about 2 hours out and a client-IP restriction; stage it as `CF_API_TOKEN_ACCESS_ROTATE`
   (or `_NEXT`; both present refuses as `reason=rotate-token-ambiguous`, neither or an unreadable one as `reason=rotate-token-missing`) in `soleur-infra-privileged/prd` by `read -rs` piped to
   `doppler secrets set CF_API_TOKEN_ACCESS_ROTATE --silent --no-interactive -p soleur-infra-privileged -c prd >/dev/null 2>&1`
   (never argv, never a `!` prefix); dispatch no Tier-B workflow while it is staged. Never stage it in `soleur/prd_terraform`, and
   never export `CF_API_TOKEN` where the script runs (`reason=ambient-token-present`).
2. **Dry run.** **Agent-runnable (read-only)** once step 1 is done: `cf-access-deploy-token-mint.sh --rotate-secret --expires-at <RFC3339Z>`.
   It proves both holders carry the same pair (`reason=current-pair-skewed` otherwise), reads the live token by its committed id and
   checks name, `enabled` and that its client id equals the holders' (`reason=token-target-mismatch`; it cannot compare the secret,
   which Cloudflare never returns), prints the `hazard=one-previous-secret` banner, the line `token_expires_at=<value|unknown>`
   (the token's own expiry from that GET; **write the value down**, step 4 compares it) and two `would-write ... names=CF_ACCESS_CLIENT_SECRET`
   lines, and ends `verdict=dry-run`. Every refusal it can print is in the table after step 6.
3. **Rotate.** `Operator-authorizes:` the same command with `--apply` (a production write). Before the POST it prints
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
   and watch it with `gh run watch <id> --exit-status`; both print no value. After the expiry the new pair must keep deploying. The
   procedure does not retain the old secret, so "the old pair is denied (HTTP 403)" can be proven only if the owner chose to keep it in
   a 0600 file; otherwise the proof is that Cloudflare's `previous_client_secret_expires_at` has passed and the canaries above still
   pass.
7. **Post-expiry canary.** `Operator-authorizes:` each dispatch, once the `--expires-at` time has passed: canary both holders again (the
   two dispatches of step 6). The old secret is dead by then, so a pass proves the new pair alone deploys through both consumer paths.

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
| `token-read-unreadable` | The rotation token could not read the deploy token (expired, deleted, wrong scope or IP); restage it. |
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

**`ci_ssh` (Terraform-managed).** Rotation stays the `apply_target=ci-ssh-token-replace` dispatch of
`apply-web-platform-infra.yml`. The pair reaches Doppler `soleur/prd_terraform` through
the apply's CI-SSH sync step, which fails when this run creates the token but its outputs are empty.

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
