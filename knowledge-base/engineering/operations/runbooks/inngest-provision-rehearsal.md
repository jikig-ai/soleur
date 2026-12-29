# Runbook — the inngest provision forced-race rehearsal (#9175)

Boots the **production** `cloud-init-inngest.yml` once on a **throwaway** host, on demand, so
the #8539 private-NIC provisioning race is exercised deliberately instead of being
rediscovered at the next `inngest-host-replace`. Phase A births the host **without** its
private NIC (provisioning must fail in the expected arm), Phase B attaches the NIC
(provisioning must recover to `bootstrap-done`), then a control-plane reboot proves the
latch prevents a second provisioning run.

This is **not** the gate on the production host. The rehearsal *proves* the provision unit's
behavior; it changes nothing about prod. The host is destroyed when the run ends.

## Prerequisite — do not dispatch before this is true

The rehearsal boots the pinned `vinngest-v*` bootstrap image. The `DOPPLER_CONFIG`
parameterization (#9175's other half) reaches a host only after the image pipeline mints a
new `vinngest-v*` tag **and** the pin-bump PR lands. A dispatch before then exercises the
pre-parameterization bytes — `DOPPLER_CONFIG` is ignored, the literal `--config prd` runs —
and Phase A fails against a scratch config that exists but is never read.

Check the pin before dispatching:

```bash
# The rendered pin (image ref in cloud-init) vs. the newest minted tag:
grep -oE 'soleur-inngest-bootstrap:v[0-9.]+' apps/web-platform/infra/cloud-init-inngest.yml | sort -u
git tag --merged origin/main --list 'vinngest-v*' | sort -V | tail -1
```

The two versions must match, and the pinned tag must contain this PR's parameterization
(the post-merge mint).

## Dispatch

```bash
gh workflow run inngest-provision-rehearsal.yml --ref main \
  -f confirm=REHEARSE-INNGEST-PROVISION -f dry_run=true
```

**Pass `--ref main` explicitly** and start with `dry_run=true`: it renders and plans Phase
A, asserts the plan **creates only rehearsal addresses and destroys nothing**
(`scripts/inngest-provision-plan-shape.sh … additive`), and stops. Re-dispatch with
`dry_run=false` to spend a real host (a cpx22 in hel1 — ~€0.03/hr, so a ~90-minute run is
on the order of €0.05 of compute, plus the wall clock).

Two human gates and nothing else: the `web-platform-infra-apply` environment approval on
the dispatch, and your review of the evidence artifact. There is no SSH anywhere in this
route; the rehearsal host is never logged into. The reboot leg is the Hetzner API.

Three scope notes, stated once: **Sentry is deliberately suppressed on the rehearsal host**
(`sentry_dsn=""` — the shared alerts filter on stage only, so the rehearsal's intentional
`private_nic_timeout` would otherwise page as prod; the emit still phones home
`sentry-emit-FAILED` to Better Stack). **"Deny-all firewall" means public ingress** —
Hetzner firewalls don't filter the private interface, so the host has L3 reachability to
prod private services; what stands between it and prod is each service's own auth plus the
scratch token's read-scope (and `web_host_private_ips=127.0.0.1` keeps the rehearsal's own
surface closed). **One transient `soleur-monitor-send-failed-prd` email is expected per live
run (#14638)** — `soleur-inngest-tls-health.timer` (`OnBootSec=2min`) fires while the private
NIC is still absent in Phase A, logging `SOLEUR_INNGEST_TLS_REFUSED reason=listener_down`
(`host=soleur-inngest-rehearsal-<run_id>`, `host_name=soleur-inngest-prd`), which Vector
backfills in Phase B; the alert auto-resolves after `recovery_period = 600` s once Phase B
attaches `10.0.1.60` and `stunnel4` binds `:8443` (see [`monitor-send-failed-alert.md`](./monitor-send-failed-alert.md)).

## Watching the run

```bash
# authless discovery probe — conclusion/id/url/status of the newest dispatch:
bash scripts/inngest-provision-rehearsal-probe.sh
# or follow it live:
gh run list --workflow=inngest-provision-rehearsal.yml --limit 3
gh run watch <run-id>
```

## What a real run does

1. **Phase A (`nic_attached=false`)** — `terraform apply` births
   `soleur-inngest-rehearsal-<run_id>` with the deny-all firewall, one scratch volume (the
   LUKS store — the unused plaintext scratch volume was removed in #10112), the
   scratch Doppler environment `rehearsal_<runid>` (a *non-inheriting* root config in
   project `soleur-inngest` holding the throwaway scratch secrets declared in `rehearsal.tf`,
   including ephemeral `INNGEST_TLS_KEY` and `INNGEST_TLS_CERT`), and **no private NIC**. The
   provision unit arms, its runcmd NIC wait exhausts (`private_nic_timeout`), and the unit
   retries bounded (`provision-attempt-start` … `provision-nic-ABSENT` …
   `provision-attempt-exit-1`).
2. **The phase-A evidence gate** — the workflow polls
   `scripts/followthroughs/inngest-provision-rehearsal-capture.sh --mode phase-a` until it
   sees `provision-unit-armed`, ≥2 `provision-attempt-start`, and a NIC-absent marker for
   the host — and **zero** `bootstrap-done`. The failure is *observed*, then healed; a
   missing observation halts the run (teardown still runs).
3. **Phase B (`nic_attached=true`)** — a second `terraform apply` whose plan the shape
   guard admits only when the delta is exactly `hcloud_server_network.rehearsal[0]`. The
   `99-soleur-private-fallback.network` file converges 10.0.1.60 via DHCP and the unit's
   next retry runs the full zot-login → pull → Doppler-isolation → bootstrap chain to
   `bootstrap-done` (capture `--mode phase-b`; `private_nic_ok` is reported but not
   required — after convergence the nic-wait helper is skipped entirely; expected
   forced-race `Failed to start soleur-inngest-provision.service` rows from Phase-A journal
   backfill or pre-convergence retries are exempted on own-field systemd metadata and logged
   as `info: exempted <N>`, while every other tracked unit — including
   `soleur-inngest-tls.service`, `soleur-inngest-tls-health.service`,
   `soleur-inngest-provision.timer`, `inngest-*`, and `vector.service` — and `post-reboot`
   stay strictly zero-failure, #14638).
4. **Reboot leg** — `POST /v1/servers/<id>/actions/reboot`. Post-reboot evidence (capture
   `--mode post-reboot`) = the `SOLEUR_INNGEST_BS_TOKEN_RESTAGED ok=1` row re-emitted
   (proving the boot ran) **plus zero** provision markers after the reboot boundary — the
   latch held.
5. **Evidence** — `inngest-provision-rehearsal-evidence.env` uploaded as a workflow
   artifact. `terraform destroy` runs in a `needs:`-chained teardown job gated `always()`,
   followed by an in-workflow orphan assertion against the Hetzner API.

## The three artifacts, and what each one rules out

| Artifact | What it establishes |
|---|---|
| **Source-liveness anchor** — any Better Stack row from *any* host in the window | The instrument works. Without it, zero rows from the rehearsal host is ambiguous between "booted dark" and "query/credentials/source broken". A dead anchor reads TRANSIENT, never FAIL. |
| **The stage table for the host** (`provision-unit-armed` → `provision-attempt-start` → `private_nic_*` → `bootstrap-done`) | Each phase's required markers were observed, in order, for this host name inside the phase's timestamp window (`iid` is recorded into the evidence, and the `--since` bounds — applied at each phase's apply — keep a re-run's rows from satisfying an earlier gate). Phase B's predicate is `bootstrap-done` ALONE: it is strictly stronger than `private_nic_ok` (it implies nic_present + zot + isolation + bootstrap all ran), and `private_nic_ok` is unreachable in the happy path because the nic-wait helper runs only when `nic_present` fails. |
| **Post-reboot silence** — zero `provision-*`/`bootstrap-*` rows after the reboot boundary, anchored by a `stage=bs-token-restaged` row on the phone-home channel | The latch and the timer's `OnBootSec` re-entry refusal held — and the anchor rides the SAME channel the provision markers do, so a dead-channel silence cannot read as a PASS. |

## Reading the outcome

The capture **script** is three-state; the workflow converts "deadline expired" into job
failure:

- **PASS (0)** — the phase's markers all observed (or, for post-reboot, the anchor present
  and provision markers absent). Evidence appended.
- **FAIL (1)** — a *violation*: `bootstrap-done` while the NIC was absent (phase A), or any
  provision marker after the reboot boundary (post-reboot). These are the failure classes
  the route exists to find. The run halts; teardown still runs.
- **TRANSIENT (2)** — the instrument is dead, or a required marker hasn't arrived yet. The
  workflow keeps polling inside its deadline.
- **Step timeout** — the poll deadline expired: the expected rows never arrived. That is a
  rehearsal FAIL in substance (the workflow cannot distinguish "slow" from "never"); read
  the Better Stack rows for `soleur-inngest-rehearsal-<run_id>` before re-dispatching.

## After a PASS

"PASS" means the *run* concluded success — the artifact uploads inside `rehearse` while the
`needs:`-chained `teardown` job is still running, and a teardown failure both reds the run
and may mean a paid host is leaking. Check the whole run first:

```bash
bash scripts/inngest-provision-rehearsal-probe.sh        # last_run_conclusion=success?
RUN_ID=<run-id>                                          # from the probe's last_run_id
gh run view "$RUN_ID" --json conclusion --jq .conclusion # must print: success
gh run download "$RUN_ID" -n "inngest-provision-rehearsal-evidence-${RUN_ID}-<attempt>"
```

The file must carry all four lines — `REHEARSAL_PHASE_A_OBSERVED=PASS`,
`REHEARSAL_PHASE_B_RECOVERY=PASS`, `REHEARSAL_POST_REBOOT_LATCH=PASS`, and
`REHEARSAL_COMPLETE=true` (written only by the post-reboot PASS, so a partial file from a
failed run cannot pass as complete). Then attach it to **#9175** — GitHub has no
file-attach API for issues, so paste the env contents fenced:

````bash
RUN_URL="$(gh run view "$RUN_ID" --json url --jq .url)"
gh issue comment 9175 -F- <<EOF
Rehearsal evidence — run ${RUN_URL}:

```text
$(cat inngest-provision-rehearsal-evidence.env)
```
EOF
````

Only then evaluate closing #9175 — it stays open until a real run produces this file, per
ADR-084's single-shot-closure discipline (the PR that shipped this harness says
`Ref #9175`, never `Closes #9175`).

## If teardown reports orphans

The `terraform destroy` in the teardown job acts only on state; a half-run can strand
objects. The teardown job asserts none remain and the `inngest-rehearsal-orphan-sweep` job
in `scheduled-terraform-drift.yml` sweeps the same label twice daily
(`app=soleur-inngest-provision-rehearsal`, plus `rehearsal_*` environments in
`soleur-inngest`). To recover, re-dispatch the recovery arm — the confirm token is still
required (the validate step is unconditional):

```bash
gh workflow run inngest-provision-rehearsal.yml --ref main   -f confirm=REHEARSE-INNGEST-PROVISION -f teardown_only=true
```

If the arm cannot remove a survivor (state forgot it), the filed issue lists the stranded objects read-only, with their
ids. Reclaiming them is a separately authorized action, described next.

### Reclaiming survivors that state forgot (owner-authorized, per command)

The filed issue prints no delete call. An agent session reclaims a survivor only from objects that the issue's
`label_selector` listing (Hetzner) or its name list (Doppler) returned, and runs each write only after the owner's
per-command go-ahead (`hr-menu-option-ack-not-prod-write-auth`): show the exact command and the live-state read
below, wait, and do not treat an earlier go-ahead as covering the next object. No SSH step is involved.

Bounds, stated exactly. The label bound covers Hetzner objects only: `app=soleur-inngest-provision-rehearsal` here
and `app=soleur-rung2-rehearsal` for the rung-2 sweep never select the sole-copy volume, the web-1 volume or any
unlabeled object, and an id outside the listing is out of bounds. Doppler objects carry no label and are bounded by
name: the rung-2 scratch config is `prd_git_data_rehearsal_<run id>` in project `soleur` (environment `prd`), and the
inngest scratch environment is `rehearsal_<run id>` in project `soleur-inngest`. Any other name is out of bounds.

1. Re-run the read-only listing from the issue body. Require HTTP 200 per kind (use `curl -f` and `set -o pipefail`,
   or print the status code): an auth or rate-limit error prints nothing through the `jq` filter and would read as
   "empty".
2. Before each write, read the object (`GET /v1/<kind>/<id>`; the response wraps it, so the fields are
   `volume.labels.app` and so on) and require: `labels.app` equals the expected rehearsal value; for a server or volume,
   `protection.delete` is false (firewalls and ssh keys have no protection object); a volume's `server` is null or a
   listed rehearsal server; a firewall's `applied_to` holds only listed rehearsal servers. Never act on volume 106903269
   or web-1 volume 106443278, whatever the listing shows. Show that output with the command
   (`hr-bulk-delete-per-item-live-infra-role-check`).
3. Delete in dependency order, server first, then its volumes, firewalls, ssh keys: `DELETE /v1/<kind>/<id>`. Detach a
   volume (`POST /v1/volumes/<id>/actions/detach`) only if the read in step 2 shows it attached. If a delete is
   refused (for example `resource_in_use`), stop and report; do not unprotect, relabel or detach by other means.
4. Doppler, rung-2: the Doppler CLI `configs delete` subcommand with `-p soleur`, only on a config named
   `prd_git_data_rehearsal_*` that the issue listed; list configs first and compare the name character for
   character. Never `environments delete` for rung-2 (that removes the production `prd` environment). Doppler,
   inngest: `environments delete` with `-p soleur-inngest`, only on a slug matching `rehearsal_*` that the issue listed.
5. Before a Doppler delete, confirm no rehearsal run is in flight (the config or environment is live while its
   rehearsal workflow runs). A `server(name):` line in the issue that the label listing does not return is a
   name-prefix hit with a different label: report it to the owner instead of acting on it.
6. Verify: re-run the listing; empty output with HTTP 200 for every kind means reclaimed.

A label-scoped reclaim dispatch (so step 3 needs no ad hoc API call) is a candidate follow-up, recorded on #9927.

## Failure table

| Symptom in the run | Meaning | First read |
|---|---|---|
| Phase-A plan refused by plan-shape | A non-rehearsal or non-additive change would be applied | `::error::plan-shape` line names the address |
| Phase-A plan refused naming a `delete` of `hcloud_volume.rehearsal_inngest` | The root's R2 state still holds the scratch volume removed in #10112 (an earlier dispatch stranded it) — the additive guard correctly refuses a delete | the stranded-state note below |
| Phase-B plan refused | The delta is not exactly the NIC attachment — the evidence claim would be false | same |
| `provision-env-MISSING` / `provision-attempt-exit-*` rows in phase A | The expected failure arrived through the wrong arm | Better Stack rows for the host; check `why=` |
| Phase-B times out after the attach | The NIC converged but zot/isolation/bootstrap failed | capture output's last `WAIT:` lines |
| Post-reboot TRANSIENT forever | The restage anchor never re-emitted — the boot ran or it did not; the capture cannot tell | Hetzner console log for the host |
| Orphan assertion fails in teardown | Objects leaked past `terraform destroy` | the printed `kind: name` list |
| Transient `soleur-monitor-send-failed-prd` email during a live run | Expected Phase-A backfill of `SOLEUR_INNGEST_TLS_REFUSED reason=listener_down` (`host=soleur-inngest-rehearsal-<run_id>`, `host_name=soleur-inngest-prd`) before `10.0.1.60` attaches in Phase B (#14638) | confirm `host` matches the active rehearsal host in [`monitor-send-failed-alert.md`](./monitor-send-failed-alert.md) Step 1; auto-resolves after `recovery_period = 600` s |

### Stranded pre-#10112 volume in state

If a dispatch created `hcloud_volume.rehearsal_inngest` before the volume was removed
(#10112) and its teardown never completed, the root's R2 state still holds it: the next
Phase-A plan legitimately proposes a `delete`, which the additive plan-shape refuses as a
non-additive change. Steady state (teardown ran) shows no diff at all. Check the Hetzner API
for a `soleur-inngest-rehearsal-*` volume FIRST — the arm depends on the answer, and the order
is load-bearing:

- **Volume still exists API-side:** destroy it while it is still in state — the
  `teardown_only=true` dispatch above (which destroys everything in state, and needs `terraform
  init` plus the `zot_pull_token` var). `state rm` here would orphan a live, paid volume: state
  is what `destroy` reads, so removing the row first strands the object outside Terraform's
  managed delete path.
- **Volume already absent API-side** (the common case — teardown destroyed the object but not
  the state rows): drop it from state, from the rehearsal root:

```bash
terraform -chdir=apps/web-platform/infra/inngest-provision-rehearsal state rm \
  hcloud_volume.rehearsal_inngest hcloud_volume_attachment.rehearsal_inngest
```

Either way the post-teardown orphan assertion in the next run confirms the result — but run
the API check first, because `state rm` on a live object manufactures exactly the orphan that
assertion exists to catch.
