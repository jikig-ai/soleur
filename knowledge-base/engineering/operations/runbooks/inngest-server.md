# Runbook: Inngest server (self-hosted on Hetzner)

Operator-facing runbook for the self-hosted Inngest server provisioned by `apps/web-platform/infra/inngest.tf` and `inngest-bootstrap.sh` (PR-F follow-up, #3960).

Per ADR-030 the Inngest server runs as a single-host durable trigger layer serving `:8288` (event ingestion) and `:8289` (admin API). **This intro previously said "SQLite-backed" and "bound to `127.0.0.1`" and both were stale — see ADR-030's 2026-06-17 and 2026-09-03 amendments.** CORRECTED 2026-09-03 (#7695, CLO determination): the socket-bind claim was true at authoring and ceased to be true on 2026-05-19 (#4017) — the bridge-networked `soleur-web-platform` container cannot register its SDK against a loopback-bound server, so `inngest-bootstrap.sh`'s ExecStart binds `--host 0.0.0.0` unconditionally. The conclusion survives on three different controls: a zero-rule deny-all `hcloud_firewall.inngest` on the public interface, a host-local nftables chain scoping `:8288`/`:8289` to the web hosts' private addresses, and — the one that actually restricts the personal-data-bearing surface — Inngest's own software gating of `/v1/*` to loopback-origin requests, measured 2026-05-31 (#4708) and independent of the bind. The rest of this file already described the current posture; only this opening sentence did not. On the same Hetzner host that runs the Web Platform. The CFO autonomous-draft pipeline (#3940) emits events to this server via `apps/web-platform/server/inngest/client.ts`.

> **Correction 2026-09-25 (#8754):** Of the three controls named above, the first (the zero-rule deny-all `hcloud_firewall.inngest`) was not attached to the host in service when that paragraph was written. It was also unattached for most of the period since the first scoped host replacement on 2026-07-09: from 2026-07-09 to 2026-07-31, from 2026-08-12 to 2026-09-09, and from 2026-09-09 to at least the 2026-09-25 measurement. Once the change tracked in #8754 merges, the binding lives on `hcloud_server.inngest.firewall_ids`, and the host in service gains it at its next `inngest-host-replace`. Until the post-replace check passes, treat these as the controls in force: the host-local nftables chain (`:8288`/`:8289` only) and Inngest's `/v1/*` loopback gating. Treat TCP 22 as reachable from the internet. **Post-replace check (Hetzner API, no SSH):** the new server's `public_net.firewalls` lists 11269127 with status `applied`, and firewall 11269127's `applied_to` lists that server's id. After that check passes, append a dated "restored" marker here and at the records listed in `knowledge-base/legal/audits/2026-09-25-8754-inngest-cloud-firewall-determination.md` (§Post-replace verification).

> **Restored 2026-09-27 (#8754):** The post-replace check passed. `inngest-host-replace` run 36327637204 created server 167651172 at 2026-09-27T14:56:48Z with the firewall applied at creation, and deleted server 167310350. Measured through the Hetzner API at about 15:02Z: server 167651172's `public_net.firewalls` lists 11269127 with status `applied`, and firewall 11269127's `applied_to` lists 167651172. TCP connects to the new public address on 22, 8288 and 6379 time out (dropped, not refused). The cloud-firewall control named in the intro is measured in force again, so stop treating TCP 22 as reachable from the internet. The host-local nftables chain and the `/v1/*` loopback gating are installed by design on every host; their load on server 167651172 was not separately measured. The record is the 2026-09-27 addendum of `knowledge-base/legal/audits/2026-09-25-8754-inngest-cloud-firewall-determination.md`.

## Quick reference

| Concern | Procedure |
|---|---|
| First-time bootstrap | [§ Fresh-host bootstrap](#fresh-host-bootstrap) |
| Heartbeat-miss alert | [§ Heartbeat triage](#heartbeat-miss-triage) |
| Key rotation (signing or event) | [§ Key rotation](#key-rotation) |
| Inngest CLI version bump | [§ Version bump](#cli-version-bump) |
| FR5 flag flip | [§ FR5 flip](#fr5-flag-flip) |
| Unpause heartbeat after first ping | [§ Unpause heartbeat](#unpause-heartbeat) |
| Cron bug-fixer manual trigger | [§ Cron bug-fixer](#cron-bug-fixer) |
| Fire any cron on demand | [§ On-demand cron trigger (HTTP)](#on-demand-cron-trigger-http--primary) |
| Dedicated-host cutover (#6178) | [§ Dedicated-host cutover](#dedicated-host-cutover-phase-2-opexecute-gated-sequence--ref-6178) |
| Read ANY host/unit state | [§ Reading host state without SSH](#reading-host-state-without-ssh) |
| Scheduler dead after a host replace | [§ Inherited `done`](#inherited-done-after-a-host-replace-7228) |
| Link TLS: flag, flip, rollback, post-merge acts A0 to A7, replace duration, reading `tls-health`, certificate expiry (#10136) | [§ Link TLS (#10136)](#link-tls-10136) |
| Private-NIC boot event after a host replace (#8539) | [§ Reading the private-NIC boot event](#reading-the-private-nic-boot-event-8539) |
| `inngest_pull_fatal attempt=N` / provision-unit stages after a host replace (#8562) | [§ Provision unit (#8562)](#provision-unit-8562) |
| Flush latch stands on a `done` host | expected, the latch refuses a second FLUSHALL on purpose. `op=arm` is retired (#9927 item 8): [§ Retired cutover verbs](#retired-cutover-verbs-and-the-re-cutover--second-flushall-path-9927-item-8); history in [§ Dedicated-host cutover](#dedicated-host-cutover-phase-2-opexecute-gated-sequence--ref-6178), G3.7 post-cutover status |
| Deliberate SECOND FLUSHALL on the same host (#7777) or a re-cutover | no dispatch: `op=reflush` and `op=arm` are retired (#9927 item 8). Needs a reviewed re-introduction (revert of the retirement PR); see [§ Retired cutover verbs and the re-cutover / second-FLUSHALL path](#retired-cutover-verbs-and-the-re-cutover--second-flushall-path-9927-item-8) |
| `apply_target=inngest-host-replace` fails at `Load infra credentials (tiered)` with an `inngest_flip_read_token_*` verdict, or at the inherited-`done` preflight with `no verdict could be formed (...)` or an empty `DOPPLER_TOKEN_INNGEST_FLIP_READ` | [§ The inherited-`done` preflight, repair line](#the-inherited-done-preflight-how-it-reads-the-flag-and-why-8252-9927) |
| First boot or reboot fails with `stage=unpointed_raw_refused`, `reopen_not_luks` or `inngest-luks-FAILED` (after the #9786 host replace) | read the stage and its `detail=` in Better Stack ([log query](betterstack-log-query.md)); meaning of each refusal: [cutover runbook, "After the host replace that carries #9786"](inngest-luks-cutover-6894.md) |
| Choosing rollback on a `done` host | one-way on this volume — [§ Rollback sequence](#rollback-sequence-p1-13--mirrors-the-forward-gate-stop-the-dedicated-host-first), then the G3.7 post-cutover status |
| Pre-drafted user notice after a total loss (#10664) | [notice runbook](inngest-store-total-loss-user-notice.md) — text, constraints and fill fields; send conditions are the CLO's call |

## Inherited `done` after a host replace (#7228)

**Symptom.** An `apply_target=inngest-host-replace` succeeds, the server is `running`, the AOF
volume is preserved — and `inngest-server` never starts. The probe reads
`server_active=activating http_code=000` indefinitely, and the host journal carries:

```
BLOCK: cutover flag='done' but this host carries no done-owner marker at
/var/lib/inngest-cutover/done-owner — refusing a prod start on an INHERITED done (#7228)
```

**This is not a malfunction.** `INNGEST_CUTOVER_FLIP` lives in Doppler and **outlives the host**;
the matching `done-owner` marker lives on the **root disk**, which a replace destroys. The new
machine therefore inherits a `done` it never earned, and the flip guard refuses rather than risk
running a **second** prod scheduler. It follows that **every** host replace strands the scheduler
while the flag is `done` — it is deterministic, not a flake, so retrying the replace cannot fix
it. **Retrying is the trap**: "same image, same cloud-init, same volume, so it must be transient"
is the reasoning that produced a second stranded host on 2026-09-17.

`apply-web-platform-infra.yml`'s `inngest_host_replace` job reads the flag before applying and,
on `done`, emits a `::warning::` and writes the recovery below into the job summary. It does not
block on a value it has read — the replace is often exactly what you want and the recovery is
one dispatch — but it **fails closed on an unreadable flag** (since #9927 item 8, 2026-11-05;
it used to degrade open): an empty `DOPPLER_TOKEN_INNGEST_FLIP_READ`, or a Doppler read that
cannot be trusted, fails the step and therefore the job. See
[§ The preflight, how it reads the flag and why](#the-inherited-done-preflight-how-it-reads-the-flag-and-why-8252-9927).

**Recovery — one dispatch, then an approval, no data loss:**

```
gh workflow run cutover-inngest.yml -f op=resume
```

> **The run then HOLDS in `Waiting` until a human approves it.** `op=resume` writes a flag that
> authorizes a prod scheduler start, so its job declares `environment: inngest-cutover`
> (`cutover-inngest.yml:78`) and that environment carries a required reviewer — verified
> 2026-09-17, the reviewer set is non-empty. **No step executes before the approval**, so a
> dispatch that appears to produce nothing has not failed; it is waiting for you. Ask the
> operator to approve it in the Actions UI, and confirm the state with:
>
> ```
> gh run list -w cutover-inngest.yml -L 1
> ```
>
> Recorded because the previous wording — "one dispatch, no data loss" — is what an engineer
> reads mid-outage, and an unexplained `Waiting` invites a second remediation on top of a
> recovery that is already in flight.
>
> **Until that approval, nothing deploys.** Every web-platform release is refused at the
> `inngest_link` self-gate (`inngest_link_selfgate_failed`; phase `request` on 2026-12-04). The
> dedicated-host watchdog names this state `awaiting-resume` (#13534), in the
> `[ci/inngest-dedicated-host] Dedicated inngest host is not serving` issue. Its detail names the
> recovery: `Approve <url>` when a run titled exactly `cutover-inngest resume` is already
> waiting (the workflow's `run-name` carries the op, so a waiting `rollback` is never offered),
> otherwise the `op=resume` dispatch command. So the owner approves the waiting `op=resume` promptly
> after a replace (the `inngest-cutover` environment approval is the owner's; an agent never gives it). Once the host serves, re-run the newest refused release's
> deploy (`gh run rerun <run-id> --failed`); older refused releases are superseded. Recorded because
> on 2026-12-04 a replace dispatched at 04:29:47Z (host up 04:31Z) had its `op=resume` approved at
> 08:09Z, and six releases (web-v0.419.10 to web-v0.420.0) were refused in between (#12742 comment
> 7407921261).
>
> **A Better Stack heartbeat incident is also open in this state, and that is expected.**
> `scripts/inngest-probe-heartbeat-feeder.sh` deliberately keeps grading `activating` + `done` as
> `not-serving` (ruling F2, #13534), so it sends `/fail` while the host awaits resume. It needs no
> separate action: it resolves on its own once the host serves after `op=resume`.

`op=resume` exists for exactly this state. Its G1 requires the flag to be `done` (only that
evidences a completed flip), G3 requires the host to be audible, G4 (#9177) requires the current
host generation's `bootstrap-done` — the same check the probe reports as `verdict=PASS` — and it
then writes `INNGEST_CUTOVER_FLIP=flushed`. The on-host 30s timer takes the post-flush arm: start → verify it
SERVES → re-record the marker → complete to `done`, **with no re-FLUSHALL**, so the queue
survives. Confirm by the FSM row `reason="flushed-resume-no-reflush"` followed by a return to
`noop-done` — read it with:

```
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh \
  --since 30m --grep inngest-cutover-flip --raw-only --limit 20
```

**G3 is a live precondition, not a formality.** It requires the host to be audible on Better
Stack **from the current server**: only rows stamped AND ingested after that server's Hetzner
`created` time count, so a destroyed predecessor with the same name never satisfies it (the
2026-09-24 replace: the old server's rows made G3 pass before the new one shipped anything —
ADR-225 §4 amendment). A *freshly replaced* host is therefore not audible until its own Vector is up
and shipping. If `op=resume` refuses on G3, read the run log's generation notice before acting:

```
::notice::inngest-cutover-flip liveness scoped to server soleur-inngest created <iso> (<age>s ago): rows=<R> counted=<C> host_pair=<N> pre_floor=<P> malformed=<M> skew_suspect=<K>
```

(The LUKS gate prints the same line labelled `inngest-luks-cutover liveness`.)

- `rows` — decoded rows the query returned, from any host. The read keeps the newest 50 in the
  15-minute window, so `rows=50` means the window was truncated and the older counters are lower
  bounds.
- `counted` — rows from the current server. G3 passes when this is above 0.
- `host_pair` — rows matching both `host` and `host_name`, from any server generation.
- `pre_floor` — well-formed host-pair rows that fail either clock. It **includes** `skew_suspect`,
  so `pre_floor − skew_suspect` are the predecessor's rows.
- `skew_suspect` above 0 — rows ingested after `created` but stamped before it: the current
  server IS shipping and its clock is behind. It self-heals once the clock passes `created`;
  re-dispatch then.
- `malformed` above 0 — host-pair rows without a parseable event time or `dt`: a Vector or
  warehouse schema change. File an issue with the run URL.

When `counted=0`, the log carries at most one `::warning::` saying why, and each says **do NOT
replace it**: `skew_suspect > 0` (check the host's NTP sync), `malformed > 0` (schema change), or a
server under 600s old (`WAIT and re-dispatch`). **Believe it**: a replace resets `created` and the
wait starts over. Wait for the host to start shipping (read it with `scripts/inngest-host-state.sh`)
and re-dispatch. Only a server more than 600s old with `counted=0`, `skew_suspect=0` and
`malformed=0` is a candidate for an `inngest-host-replace`.

When G3 refuses `unreadable`, the `::warning::` above it names the read that failed: Better Stack
(`BETTERSTACK_QUERY_*` in `prd_terraform`), the **Hetzner generation anchor**, or the local row
filter (a jq fault — file an issue). The anchor's classes:

- **re-dispatch later is enough:** rate-limited (429), Hetzner outage (5xx), transport fault, or no
  server named `soleur-inngest` in the token's project (a replace in flight — re-dispatch once it
  exists);
- **re-dispatching does nothing until the cause is fixed:** the Doppler token read returned nothing,
  the token was rejected (HTTP 401/403 — the warning names `HCLOUD_TOKEN_READONLY`), or `created` is
  out of bounds.

When G4 refuses, the `::error::` names which outcome the provisioning probe reported
(`bootstrap-done-DEGRADED` is never a pass; `not-delivered` on a host life that predates the
provision unit means replace, not resume) and the probe's per-stage detail lines sit on the same
run's stderr.

Nothing was written in any of these cases. The anchor reads `HCLOUD_TOKEN_READONLY` alone: since
#10664 (2026-10-23) there is no fallback to the read/write `HCLOUD_TOKEN`, which no longer exists in
`prd_terraform` (names-only listing, 2026-10-20). A missing or unusable read-only token is
`unreadable`. A transient Doppler auth or network failure clears on re-dispatch; a secret that is truly absent
is restored by the owner (`infra-credential-tiers-8209.md` step O5) before a re-dispatch can pass. The same generation scope applied to op=arm G3.7's
liveness signal and to op=luks-cutover / op=luks-rollback G3, so those ops also refused
while the Hetzner API or the HCLOUD token was unavailable. All three are retired (op=luks-rollback by #8285 PR B;
op=arm and op=luks-cutover by #9927 item 8, 2026-11-05), so today the surviving readers of the generation scope are
`op=resume` G3 and `op=execute` 2.0's reads (`scripts/cutover-inngest.sh`, `_flip_liveness_count`).

**Do NOT re-arm.** `op=arm` no longer exists (retired 2026-11-05, #9927 item 8), and the monotonic
flush latch on `/mnt/data` survives the replace and would have refused it anyway. A deliberate
SECOND flush on the same host — not a recovery — has no dispatch either: see
[§ Retired cutover verbs and the re-cutover / second-FLUSHALL path](#retired-cutover-verbs-and-the-re-cutover--second-flushall-path-9927-item-8).
For diagnosis only, `INNGEST_DIAGNOSTIC_BOOT=1` starts SQLite-only and serves nothing.

**Records duty on every replace (#8620).** After recovery, whoever dispatched the replace updates the encryption-posture ledger row
`inngest.baked_credentials_on_host` before closing the issue that carried it: was the new system disk encrypted, and if not, why.
Ask the owner then for the open acceptance decision on that disk (`knowledge-base/legal/audits/2026-12-counsel-review-14388.md`).

### The inherited-done preflight: how it reads the flag and why (#8252, #9927)

This section holds the rationale that used to sit as comments above the preflight step in
`apply-web-platform-infra.yml` (moved here on 2026-11-05 to keep that workflow under its file-size
gate, `plugins/soleur/test/workflow-file-size.test.ts`). The step's name in the workflow is
`Preflight - inherited-done check, fails closed on a blind instrument (#8252, #9927)`. The preflight itself
came from PR #8252 (merged 2026-09-17).

**Why the step exists (2026-09-17 incident).** A replace of this host leaves its scheduler
refusing to start, every time, and nothing said so before the step existed. `INNGEST_CUTOVER_FLIP`
lives in Doppler and outlives the host. The matching `done-owner` marker lives on the host root
disk, which a replace destroys. So the new machine inherits a `done` it never earned, and
`inngest-server-flip-guard.sh` correctly refuses a prod start on it (#7228): the guard is
preventing a SECOND prod scheduler, not malfunctioning. Measured: two replaces, 76 minutes with no
live scheduler, and the cause stayed invisible until the host journal was read. The step exists so
that the recovery is known BEFORE the outage rather than after.

**What it reads, and with which credential.** The read uses the read-only Doppler service token
`inngest-ci-flip-read` (`access = "read"`, project `soleur-inngest`, config `prd`; Terraform:
`doppler_service_token.inngest_flip_read` in `apps/web-platform/infra/inngest-flip-read-token.tf`).
The job gets it as `DOPPLER_TOKEN_INNGEST_FLIP_READ` from its step `Load infra credentials (tiered)`,
which reads the Tier-B key of that name in `soleur-infra-privileged/prd` (#12158 PR 2). It stopped
being a repo secret on 2026-12-24, when PR 2's merge apply destroyed it (run 51562837430). Before #9927 item 8 the same read
used the read/write arm token and silently skipped when that secret was empty. A read token still
reaches the WHOLE config (`INNGEST_REDIS_LUKS_KEY`, `INNGEST_TLS_KEY`, `INNGEST_SIGNING_KEY` and
`INNGEST_EVENT_KEY` live there), so the token bounds writes, not reads.

**What "fails closed" covers.** The step fails the job (exit 1, `continue-on-error` removed) when
the instrument cannot be trusted, and only then:

- `DOPPLER_TOKEN_INNGEST_FLIP_READ` is empty (the loader step delivered nothing; normally that step has already
  stopped the job with `inngest_flip_read_token_absent`);
- the names list (`doppler secrets --only-names --json -p soleur-inngest -c prd`) cannot be
  trusted: `doppler` or `jq` missing, a non-zero exit, empty or non-JSON output, or an empty object;
- `INNGEST_CUTOVER_FLIP` is present in the names list but the `get` of it fails.

`INNGEST_CUTOVER_FLIP` absent from a trusted names list is the normal pre-cutover state: the step
warns "unset" and proceeds. A **successful** read of any value (`done`, `armed`, `flipping`,
`flushed`, anything else, or an empty string) still warns and proceeds, by design: the replace is
often exactly what the owner wants and the recovery is one dispatch. The step also refuses to run
under shell tracing (exit 78), because the inline `DOPPLER_TOKEN=... doppler` assignment would
otherwise print the token.

**The exit code is captured, not discarded (why the read is not `2>/dev/null || true`).** That form
collapsed seven conditions into one "unreadable" message: secret absent (the NORMAL pre-cutover
state), token revoked, wrong project/config, `doppler` missing, network fault, a typo, and the
secret genuinely holding `""`. The last is a SAFE read and was reported with the same alarm as a dead
instrument. Worse, a revoked token made the step permanently blind and, because it degraded open on
every run, nobody would ever have noticed. Hence the names-list-first design: an absent secret
cannot be told apart from a blind instrument by the exit code of `get` alone.

**Whitespace is stripped to match the on-host readers.** `inngest-server-flip-guard.sh` and
`inngest-cutover-flip.sh` both `tr -d '[:space:]'` before comparing, so the step does the same. A
single stray space once made the step print "no hazard" at the one value where the guard is
guaranteed to refuse the start.

**`done` is not the only stranding value.** `inngest-server-flip-guard.sh` allowlists
`{armed, flipping, flushed, done}`; everything outside it refuses a prod start outright, and of the
four inside it only `flushed` self-heals after a replace (`record_flush_latch -> start_server ->
verify -> done`). The `/mnt/data` flush latch survives the replace, so `armed` and `flipping` drive
the FSM to `flush_already_performed -> refuse_rearm_after_done` and write `aborted`, which is itself
outside the allowlist. `op=resume`'s G1 accepts `done` only, so those two states have no
one-dispatch recovery at all: resolve the flag with the owner BEFORE replacing. A value outside the
allowlist (a standing `rollback`, for instance) may be intended, but it is not an inherited-`done`
hazard and `op=resume` does not clear it. The step's warnings are scoped to the value they are true
of, and an unset flag is itself outside the allowlist, so the replaced host refuses a prod start
until a cutover sets it.

<!-- lint-infra-ignore start: owner-reserved operator-local credential rotation; there is no CI rotation path for this token (#7263), and the step is a recovery for a failed owner-gated dispatch, not a prescribed agent step -->
**Availability failure mode: a fail-closed preflight blocks a host replace when
`DOPPLER_TOKEN_INNGEST_FLIP_READ` is missing, stale or dead.** The fail-closed design trades availability for
a trustworthy read: an `inngest-host-replace` of a host that still exists cannot proceed while the instrument is
blind. This is document-only; there is no bypass input. **A host that is gone from Hetzner is a different case:**
dispatch `apply_target=inngest-host` (the state to dispatch matrix below). That job does not read this token, so
nothing in this section blocks it. If the flag was `done`, the new host inherits it: the job is green, and the
scheduler starts only after `op=resume`.

**Repair line: `DOPPLER_TOKEN_INNGEST_FLIP_READ` missing, stale or dead.** Re-running the apply repairs none of
them: the value comes from Tier B. Each write or dispatch below needs its own owner go that names the command.
Find the case first, from the lines that the `gh run view` command in step 3 prints for the failed run:

- `inngest_flip_read_token_absent` with "does not hold it": the copy is missing. Do repair 1. For any other reason
  text (for example "ran on the legacy Tier-A arm", which means `DOPPLER_TOKEN_INFRA_PRIVILEGED` is empty in the job)
  or any other `inngest_flip_read_token_*` verdict, use the refusal list in `infra-credential-tiers-8209.md`.
- `inngest_flip_read_token=delivered`, then a `no verdict could be formed (...)` line. Every failure of the check starts
  that way, a dead token included, so read the text in the brackets. `names list exit 124`, any exit during a Doppler
  incident, `names list empty`, `names list is not a non-empty JSON object`, or `read of INNGEST_CUTOVER_FLIP exit <N>`:
  the read failed, which says nothing about the token. Dispatch the rehearsal (step 3) again before any repair. If it
  fails the same way again, wait for Doppler to recover; do not rotate. A missing or failing `jq`, or a missing
  `doppler`, is a runner fault: dispatch the rehearsal again.
- `DOPPLER_TOKEN_INNGEST_FLIP_READ is empty`: read the loader step's verdict and use the first bullet. A run on a
  commit from before PR 2 has no such verdict: dispatch a fresh run from `main`.
- `inngest_flip_read_token=delivered`, then any other `names list exit <N>` in the brackets: the copy is stale or the
  token is dead.
  Run the relay's `verify` stage to tell them apart. `tierb_copy=unequal`: the copy is stale, do repair 1.
  `tierb_copy=equal` and the rehearsal fails again: the token is dead, do repair 2. Do not rotate on the exit code
  alone: rotating a live token kills the copy that was working. If `verify` refuses before it prints `tierb_copy=`,
  follow its refusal text. If `verify` or
  `relay-tierb-secret` gives the same refusal again after you did what its text says: stop, keep the token, and escalate
  to the owner. `d1_list_at_limit` has its own exit: step 1 of the outage repair order.

1. Copy MISSING or STALE: re-run the relay
   `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh`, stage `relay-tierb-secret`
   (plan, then the apply command it prints), then stage `verify`, which must print `tierb_copy=equal`.
2. Token DEAD (revoked, or the wrong config): the owner runs the rotation below from the repository root, then does
   repair 1. If a merge apply has already re-created the token, `verify` says `unequal`: skip the rotation. One
   `-target` is enough, because nothing in Terraform carries the key any further. Use this two-loader form: a
   single-loader apply can lose the state write and leave a new key that state does not hold (see the state to
   dispatch matrix below).

   ```bash
   export AWS_ACCESS_KEY_ID=$(doppler secrets get TF_STATE_AWS_ACCESS_KEY_ID -p soleur-infra-privileged -c prd --plain)
   export AWS_SECRET_ACCESS_KEY=$(doppler secrets get TF_STATE_AWS_SECRET_ACCESS_KEY -p soleur-infra-privileged -c prd --plain)
   terraform -chdir=apps/web-platform/infra init -input=false
   doppler run -p soleur-infra-privileged -c prd --name-transformer tf-var -- \
     doppler run -p soleur -c prd_terraform --name-transformer tf-var --preserve-env -- \
     terraform -chdir=apps/web-platform/infra apply \
       -replace=doppler_service_token.inngest_flip_read -target=doppler_service_token.inngest_flip_read
   ```

   **Never `-replace` the token on a partial apply**: that orphans a live key. The orphaned old key is revoked by
   slug with `doppler configs tokens revoke --project soleur-inngest --config prd --slug <slug>`, after repair 1.
   There is no CI rotation path for this token (the family-wide gap is tracked at #7263), and no standalone
   rotation before #14331: a new key lands in the same Tier-A-readable state, so it burns nothing. The exception is a key
   that is known to have left state (a log, a terminal, an artifact): on the owner's go, rotate (that revokes the old key at
   once), then do repair 1. Revoke by slug only if `doppler configs tokens` then lists two `inngest-ci-flip-read` entries,
   and only the older one. The token reads every key of `soleur-inngest/prd`, so treat those keys as read too and escalate
   each to the owner (list: ADR-282). Do not change `INNGEST_REDIS_LUKS_KEY` by hand: the volume opens only with the
   present value.
3. Check with the plan-only rehearsal, which applies nothing:

   ```bash
   gh workflow run apply-web-platform-infra.yml --repo jikig-ai/soleur --ref main -f apply_target=inngest-host-replace -f confirm=REPLACE-INNGEST-HOST -f plan_only=true -f reason="rehearsal"
   gh run view <run-id> --repo jikig-ai/soleur --log | grep -F -e '##[notice]source=tier_b exported=' -e '##[error]'
   ```

   It passes when the `source=tier_b` line says `inngest_flip_read_token=delivered` and the inherited-done step is green.
   No `source=tier_b` line, or an `##[error]` of an earlier step, is not a pass: the inherited-done step did not run. No
   output at all means that the log was not read.
   Do not grep for the bare token name: the log also holds the loader's script text, so a healthy run shows every
   refusal verdict. A listing
   of the token (`doppler configs tokens`) or a relay `equal` proves existence or a match, **not that the token
   works**: a revoked token still lists.

The full order, with the evidence each step needs, is the outage repair order in
`infra-credential-tiers-8209.md`, §Inngest flip-read token: withheld by default (#12158).
<!-- lint-infra-ignore end -->

*Dated note, 2026-12-22 (#12158, #9927 step D2-3 PR 2):* the owner seeded the Tier-B copy on 2026-12-22, and PR 2 moved
the preflight to it and retired the repo secret. The secret is gone once PR 2's merge apply has logged the destroy.
Until PR 2 merged, the preflight read the repo secret, and re-running the apply was a repair; it no longer is.

**Measured 2026-09-17:** two replaces and 76 minutes with no live scheduler, because the cause
was invisible until the host journal was read — see
[§ Reading host state without SSH](#reading-host-state-without-ssh) for the read that finds it.

### Retired cutover verbs and the re-cutover / second-FLUSHALL path (#9927 item 8)

**Retired 2026-11-05 (#9927 item 8): `op=arm`, `op=reflush` and `op=luks-cutover` no longer exist.**
They were deleted from `.github/workflows/cutover-inngest.yml` and `scripts/cutover-inngest.sh`
(by deletion, not by refusal stubs); a dispatch naming one is rejected by GitHub as an invalid
`op` input. Their flags are terminal (`INNGEST_CUTOVER_FLIP=done` and `INNGEST_LUKS_CUTOVER=done`
at the time of retirement). **Still in force:** `op=rollback` and `op=resume` stay, because
`op=resume`'s G1 accepts `done` only (so it is the recovery for every inherited-`done` host
replace, above) and `op=rollback` is the only documented re-enable of the web scheduler. Since #9927
step D2-2 both write with `DOPPLER_TOKEN_INNGEST_CUTOVER_WRITE`. Since #14686
(#12158) no workflow exports the read/write arm token (repo secret
`DOPPLER_TOKEN_INNGEST_ARM`, `doppler_service_token.inngest_arm_write`). #14722 removed both from config; see
"Removal of the arm token" below for whether they are live.

**A re-cutover, or a deliberate second FLUSHALL, now needs a reviewed re-introduction of the
verb**, that is a revert of the #9927 item 8 retirement PR (and with it the G1 to G6 gate sequences
described in the historical sections below). There is no other CI path, and there is no owner
console path either: **a second flush requires a reviewed PR re-introducing the verb with its four
gates restored.** Do not hand-write `INNGEST_CUTOVER_FLIP` values in the Doppler console to
approximate it: a malformed or mistimed value can drive the on-host FSM to `aborted`, which is
terminal and has no CI exit. There is still no SSH anywhere in this path.

**Removal of the arm token** (2026-12-27). The merge apply of #14722 destroyed `doppler_service_token.inngest_arm_write` and its
repo secret (run 52041368175, 2 destroyed; record on #12158). #14793 then removed both arm `-target` lines and the #12229 probe.
`op=rollback` and `op=resume` have their own write credential and do not depend on any of this. To check that neither came
back, read both names (names only, no value is printed; no output, or an error, means the read failed):

```bash
gh secret list --repo jikig-ai/soleur --json name --jq '[.[]|select(.name=="DOPPLER_TOKEN_INNGEST_ARM")]|length'   # 0 = the secret is gone
doppler configs tokens -p soleur-inngest -c prd --json | jq -r '.[].name' | sort   # gone = no inngest-cutover-arm, while inngest-cutover-write is listed
```

*Dated note, 2026-11-13 (#9927 step D2-2):* the replacement exists. `op=rollback` and `op=resume`
now write with `DOPPLER_TOKEN_INNGEST_CUTOVER_WRITE`, an `inngest-cutover` **environment** secret
(main-only + required-reviewer) relayed from `doppler_service_token.inngest_cutover_write` by the
standing relay `apps/web-platform/infra/scripts/relay-inngest-write-token.sh`
(moved 2026-12-28, #14331; a standing relay lives beside the root it serves, ADR-228 amendment log).
The first credential step of both ops refuses `verdict=write_token_stale` when the secret is unset
or no longer authenticates — a `-replace` of the token mints a new key and strands the environment
secret. When the read does not show whether the token is good, it refuses `verdict=write_token_unverified`.

<!-- lint-infra-ignore start: owner-reserved recovery of a failed owner-gated dispatch; each step needs its own owner go, and there is no CI rotation path for this token (#7263) -->
**Recovery order** (rewritten 2026-12-25, #12158). Each step needs its own owner go:

1. Read the verdict and the exit code: `gh run view <run-id> --log-failed | grep -F '##[error]'`.
   - `write_token_stale`, exit 3 or 4, or the op's own "is empty" refusal, exit 1: the secret is empty, or Doppler rejected
     the token. Go to step 2.
   - `write_token_unverified`, exit 5: do what the message says for its `rc`; go to step 2 only where it says so.
     `rc=0` twice: stop, do not touch the token; fix the comparison in a PR.
   - The refusal covers this run only. If an earlier rollback run already wrote the flag (its log shows the flag write), no
     scheduler may be running: escalate to the owner at once, then go on as the exit code above says.
2. Re-run the relay script from the root of a checkout of `main`:
   `bash apps/web-platform/infra/scripts/relay-inngest-write-token.sh --list` prints its stages. Run one stage at a time with
   `bash apps/web-platform/infra/scripts/relay-inngest-write-token.sh --stage <name>`, in this order: `preflight`,
   `relay-env-secret` (this prints the plan; then run the apply command it prints), `verify`. The relay reads the token from Terraform state with the Tier-B
   pair in `soleur-infra-privileged/prd`, so the Doppler login on that machine must be able to read that project (#14331).
   A fresh checkout needs `terraform init` first; `preflight` then refuses with `root_uninitialised` and prints the exact command.

   The relay keeps the hash of the last relayed token in a git-ignored `.env` beside the script. That record did not move with the
   script (2026-12-28, #14331), and a fresh checkout has none, so `verify` fails its hash check until `relay-env-secret` has run once on that
   machine. That is expected, and it says nothing about the token. Never write the hash by hand.

   `verify` checks names, and that the token in state is the one that was relayed. If that hash check is red, run
   `relay-env-secret` again. A green `verify` does not prove that Doppler accepts the token.

   **If the relay itself fails, do not replace the token:** a relay that delivered nothing says nothing about the token.
   Fix the relay first. Two verdicts say that it could not read the token from Terraform state:
   - `tierb_unreadable`: the Doppler login or the network. Run `doppler login` as the owner identity, then run the stage again.
     If it comes back with the owner login, stop, do not replace the token, and escalate to the owner.
   - `output_unreadable`: the login works. Run the init command that the relay prints, then run the stage again. If the init
     fails, its error is the cause; if that error is a refused key pair, stop, do not replace the token, and escalate to the
     owner. If it succeeds and the verdict comes back, the output is not in the state: read the last apply
     on `main` (`gh run list --workflow apply-web-platform-infra.yml --branch main --event push -L 1`). If it failed before it
     recorded the output, or skipped its apply step, fix that. If it applied, stop, do not replace the token, and find in a PR why
     the output is missing. A red run with an unrelated cause says nothing about an output that is already in the state.

   If `relay-env-secret` prints `Nothing to change for this stage`, this checkout relayed the current token before. Dispatch the op
   again. If it refuses with exit 4, or exit 5 and `rc=1`, run the stage from a new checkout of `main`: it has no record, so it
   writes. Do the same for any other exit 5 whose message sends you back to this step. If it refuses with exit 3: stop, do not
   replace the token. The environment binding is at fault; fix it in a PR. Only a reported write counts for step 3.

   When the relay has reported its write, dispatch the op again. If it refuses with exit 3: stop, do not replace the token.
   The environment binding is at fault; fix it in a PR. If it refuses with exit 4, or with exit 5 and `rc=1`, dispatch once more.
   Exit 5 with an `rc` other than 1: do what the message says for it. If the message then sends you back to this step: stop,
   do not replace the token. The cause is the runner or the check; fix it in a PR.
3. Go on only when two dispatches in a row after a reported relay write refused with exit 4, or with exit 5 and `rc=1`,
   while Doppler is healthy.
   - A merge apply created the token after the relay ran (its log: `inngest_cutover_write: Creation complete`): go back to
     step 2.
   - Otherwise the token is dead, and the owner replaces it once. The state has no lock, so keep this order:

     **3a.** Stop all merges and dispatches. Disarm auto-merge on every open PR that has it (the two commands are in
     step 1 of "Freeze merges to `main`" in `bastion-host.md`; here without its path filter), and wait until the merge
     queue is empty. The stop ends only in 3e; re-arm the PRs then.

     **3b.** Check that nothing else can write the state. From the repository root (read-only), first print the start
     time and write it down:

     ```bash
     S=$(date -u +%FT%TZ); echo "S=$S"
     ```

     Then run this loop. It prints every run that has not ended, and every run that ended after `S`. In a new shell,
     first set `S` to the value that you wrote down; do not take a new time:

     ```bash
     : "${S:?set S to the start time of 3b first}" && for w in $(grep -lE '^[[:space:]]*(group:.*terraform-apply-web-platform-host|(run: )?gh workflow run apply-(web-platform-infra|deploy-pipeline-fix)\.yml)' .github/workflows/*.yml) .github/workflows/inngest-link-flip.yml; do
       gh run list --repo jikig-ai/soleur --workflow "${w##*/}" --limit 100 --json status,updatedAt,databaseId,workflowName --jq ".[] | select(.status != \"completed\" or .updatedAt > \"$S\")" || echo "READ FAILED: $w"
     done
     ```

     It reads every workflow that applies to this state or starts one that does; `inngest-link-flip.yml` is named
     because it starts its apply from a script. The check is clear only when it prints nothing. If it prints a run, wait
     until that run ends, then do 3b again with a new `S`; a run that waits for an approval does not end by itself, so
     ask the owner to reject or cancel it. If it prints `READ FAILED`, repair the read, then do 3b again; if you cannot
     repair it, stop and escalate.

     **3c.** Clear: the owner runs the two-loader form above at a terminal, with `-replace=` and `-target=` on
     `doppler_service_token.inngest_cutover_write`. Never without `-target` (it can replace the host), never with
     `-auto-approve`.

     **3d.** At Terraform's prompt, open a second terminal, set `S` to the value from 3b (a new time would hide a run
     that ended since then, and that run makes the plan on the screen stale), and run the loop of 3b again before you
     answer. Not clear: answer no and go back to 3b. Clear: answer yes only to 1 to add, 0 to change, 1 to destroy (0 to
     destroy if Doppler no longer lists the token), on that address only. Any other plan: answer no and escalate.

     **3e.** The apply succeeds: the old key is dead. End the stop, re-run the relay, then dispatch the op again. If two
     dispatches refuse again, stop: the token is not the cause.

     The apply fails: keep the stop, and do not run the relay. If Terraform says that it could not save the state, or
     left an `errored.tfstate` (it holds live keys: never commit or send it), or if this is the second failure: stop and
     escalate, because another run can create a second live token. Otherwise go back to 3b.
<!-- lint-infra-ignore end -->

There is never a fallback to the older arm token inside the ops: no workflow exports it, and #14722 removed it from config
(see "Removal of the arm token" above).

**Host-side log text.** The on-host `SOLEUR_INNGEST_CUTOVER_REFLUSH_REFUSED` line still says
`op=reflush writes both`. That verb is retired. The text is part of the sha256-compared
config-bundle content (`inngest-cutover-flip.sh`), so it is left as is and changes with the next
host-config change (the next owner-gated `inngest-host-replace` delivers it). Read such a row as
"a reflush carried no authorization", not as an instruction to dispatch anything.

**How the latch ledger works (still true on the host).** The `/mnt/data` latch is an
**append-only ledger**, never a flag file: each record is one line, `flushed_at=... host=...
dbsize=...` when a FLUSHALL ran, and `cleared_at=... run=... by=... boot_id=...` when a deliberate
second flush was authorized. **The newest record decides** whether the FSM may flush: a
`cleared_at` supersedes the `flushed_at` it follows, and a later `flushed_at` re-latches the host.
Records are only ever appended; nothing deletes or truncates the ledger. Confirm it with `tail` on
the latch record surfaced by `cat-inngest-cutover-state.sh`, or the Better Stack rows
`reason="latch-cleared"` followed by `reason="flip-complete"`.

**The sections below that dispatch the retired verbs are kept as the historical record of the
2026-09 cutover.** Where they say "dispatch `op=arm`", "`op=reflush`" or "`op=luks-cutover`", read
"retired; see this section". Nothing in them is a live procedure for those three verbs.

### Reading the private-NIC boot event (#8539)

**From the next `inngest-host-replace` onward** — merging changes nothing; `runcmd` is
once-per-instance, so the helper runs on a host CREATE and not on a reboot — every fresh inngest
boot emits **exactly one** private-NIC event just before the zot login. Later boots of the same
host are converged by the `.network` file alone and emit nothing, so an absence on a reboot is
expected, not a fault. It goes to Better Stack as a `SOLEUR_INNGEST_BOOT_STAGE` marker and to
Sentry as the same stage (`host_name soleur-inngest`), carrying a byte-identical detail string.
The stage is one of `private_nic_ok`, `private_nic_timeout` or `private_nic_probe_fault`. It
reports whether the private NIC, which Hetzner hot-attaches after boot, held its address in
time. The static networkd fallback `/etc/systemd/network/99-soleur-private-fallback.network`
is what configures a late NIC. The design is recorded in the ADR-115 amendment of 2026-09-22.

Read it with this query. It needs the Better Stack ClickHouse read connection
(`BETTERSTACK_QUERY_HOST/USERNAME/PASSWORD` in Doppler `soleur/prd_terraform`), so run it under
`doppler run -p soleur -c prd_terraform --`:

```
doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh \
  --since 30d --grep SOLEUR_INNGEST_BOOT_STAGE --limit 2000 \
  | jq -R -r 'fromjson? | .raw? | fromjson?
      | select(.marker == "SOLEUR_INNGEST_BOOT_STAGE")
      | select(.stage | startswith("private_nic_"))
      | "\(.dt) \(.stage) \(.detail)"'
```

`--grep` compiles to an unanchored ClickHouse `raw LIKE '%…%'` over a source every host
multiplexes into, and `_` is a single-character wildcard there — so grepping `private_nic_`
directly returns thousands of unrelated web-1 rows and none of these. The marker is the coarse
prefilter; the `jq` decode is what actually selects. `fromjson?` at both levels is load-bearing:
without it one malformed line aborts the whole read and the result reads as "never emitted".

The detail string is `boot=<8>.waited_s=<n>.by=<b>.egress=<dev>` on `ok`,
`boot=<8>.waited_s=150.links=<entries>` on `timeout`, and `boot=<8>.waited_s=<n>.reason=<r>` on
`probe_fault`. `boot=` is the first 8 characters of the boot id. `waited_s` is the loop counter times two, so
it is a FLOOR on the elapsed wait, not a measurement of it — each iteration also forks `ip` and
`grep`. Read the fields as follows.

**`by=` (on `private_nic_ok`): which networkd file configured the interface holding the address.**

| Value | Meaning | Next step |
| --- | --- | --- |
| `10-netplan-<if>` | Ordinary boot: cloud-init rendered the NIC itself, and the fallback stayed inert. | None. |
| `99-soleur-private-fallback` | The race happened and the fallback healed it. Sentry level is warning, at any `waited_s` (usually `0`, because the early `networkctl reload` heals the link first). | None for this boot. Count these: they are the evidence that the race recurs. |
| `none` | networkd reports no file for the link, so something other than networkd configured it (for example an image udev hook). | Record it on #8539; the fallback is not what is working. |
| `nonetworkctl` | `networkctl` is missing on the image, so the fallback cannot have been working. | Record it on #8539. |
| anything else | A networkd file we do not ship took the link — a vendor file under `/usr/lib/systemd/network/`, or a drop-in. | Read it on the host's next replace and record it on #8539; the fallback is not what is working. |

**`egress=` (on `private_nic_ok`): the device of the default route.** It should be `eth0`. Any
other device means the private DHCP took the default route, and the event is warning level.
Public egress (apt, Sentry, Better Stack) then runs over the private net, which has no NAT
gateway. Record it on #8539 with the boot's full detail string.

**`links=` (on `private_nic_timeout`): every non-loopback link except `eth0`, `docker*`,
`veth*` and `br-*`, as `<if>:<networkd setup>:<driver>:<v4|nov4>`, joined by `--`.**

| Value | Meaning |
| --- | --- |
| `none` | No such link exists: the attach never reached the guest within 150 s. |
| `<if>:unmanaged:virtio_net:...` | The link arrived but the fallback did not take it (networkd did not match or did not act). |
| `<if>:<setup>:<driver>:...` with a driver other than `virtio_net` | The fallback's `Driver=virtio_net` assumption is wrong for this image. |
| `<if>:configured:...:v4` | The link is configured with a different address than expected: drift between the template's IP and the attach. |
| `nonetworkctl` | `networkctl` is missing, so no link state could be read. |
| an entry ending `--cut` | The detail string hit its 120-char cap and trailing entries were dropped. |

**A `timeout` or a `probe_fault` PAGES.** `sentry_alert.web_private_nic_boot_gate`
(`apps/web-platform/infra/sentry/issue-alerts.tf`) filters on the `stage` tag with **no host
condition**, and every host bakes the same `var.sentry_dsn` — so these two stages from the
inngest host match a rule whose name still says `web-host-…`. Judge severity by the event's
`host_name` tag, not by the rule name: on web-1 the condition self-heals, on inngest it means
the zot pull is about to fail and the sole scheduler will not come up. It is the earliest
automated warning you get. The pull failure itself pages next: since #8036 item 1d a zot miss
has no GHCR fallback behind it, so it ends the boot and emits `inngest_pull_fatal` at level
`fatal`. `sentry_alert.zot_mirror_fallback_rate` (`zot-mirror-fallback-rate`) pages on that
stage, even though the rule name still says "fallback". The same stage goes to Better Stack
through the phone-home, with the redacted pull tail. Query it with
`scripts/betterstack-query.sh --grep inngest_pull_fatal`. The detail is `rc=<n>` (`rc=124` is
the 180 s pull timeout), or `rc=noendpoint` when no zot endpoint was baked. If zot does not
serve the pinned digest, the fix is a `build-inngest-bootstrap-image.yml -f mirror_only=true`
backfill and then a new replace, not a revert. The old `oci-pull-ALL-LEGS-FAILED`,
`pre-oci-pull` and `oci-pull-rc-*` markers no longer exist. `private_nic_ok`
matches no filter and is query-only by design — a healthy replace must not page. A `private_nic_probe_fault` means no measurement was possible (`reason=`
is `noarg`, `noip`, `nogrep` or `iprc`); the pull outcome markers that follow still say whether
the boot worked.

> **Addendum 2026-09-28 (#8562): "it ends the boot" is now the live host's behavior only.** The
> template retries: since ADR-257 the pull runs in `soleur-inngest-provision.service`, so a zot
> miss ends one **attempt**, emits `inngest_pull_fatal` with `attempt=N`, and the unit tries again
> (120 s later at first, backing off to 15 minutes). The live host keeps the old behavior until its next replace. Read a page from a
> host born from the new template per [§ Provision unit (#8562)](#provision-unit-8562), and wait
> for `bootstrap-done` before deciding on another replace.

**Absence is detected by query only, and nothing pages on it.** If a boot has a `pre-zot-pull`
marker and no `private_nic_*` marker within ±15 minutes of it on the same host, the helper
crashed or never ran. Read the `pre-zot-pull` rows with the same query, `--grep pre-zot-pull`,
and compare timestamps. `zot-login-*` is not a valid reference: the empty-credentials path emits
`zot-creds-EMPTY` instead.

### Post-replace: the boot-trace allowlist (#7596)

**Run after every `inngest-host-replace`.** The two #7457 Source-4 allowlist
entries — `inngest-boot-phone-home` and `inngest-bs-token-restage` — reach the
inngest host **only** inside the baked bootstrap image: this host's
`vector.toml` is never redelivered (`terraform_data.journald_persistent`
connects to `hcloud_server.web["web-1"]` and nothing else). A replace is the
delivery, so the replace is where delivery is measured — and the close
condition for #7596 is a **measured read**, never "the entries are on main"
(that is the trap the issue was filed about) and never a web-1 row (the
entries are live-but-inert there by design).

The positive control is the restage unit, not the phone-home emitter.
`inngest-bs-token-restage.service` runs once per boot and, on SUCCESS, logs
`SOLEUR_INNGEST_BS_TOKEN_RESTAGED ok=1` under
`SYSLOG_IDENTIFIER=inngest-bs-token-restage` (the write_files pair in
`cloud-init-inngest.yml`). `inngest-boot-phone-home` is deliberately
silent-on-success — every `logger` call sits in a failure arm
(`journald-config.test.sh` CF-4c) — so a healthy replaced host emits **zero**
phone-home rows, and an absence check there proves nothing. Use the restage
row:

```
doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh \
  --since <window covering the replace> --grep inngest-bs-token-restage --limit 500 \
  | jq -R -r 'fromjson? | .raw? | fromjson?
      | select(.SYSLOG_IDENTIFIER == "inngest-bs-token-restage" and .host == "soleur-inngest")
      | "\(.dt) \(.message)"'
```

The double `fromjson?` is load-bearing: Better Stack stores `raw`
double-encoded (quotes escaped), so a literal `"host":"…"` grep on the outer
row matches nothing, ever — decode first, field-isolate second. `host` (the
OS hostname) is required, not just `host_name` — the shared renderer makes a
stale `host_name` possible on a web-1 row (#6616).

- **One or more `SOLEUR_INNGEST_BS_TOKEN_RESTAGED ok=1` rows** from
  `host=soleur-inngest` — the allowlist is live on the host; #7596's close
  condition is met.
- **Zero rows** — do NOT read that as "the allowlist is missing" yet. A quiet
  window and a dead channel read identically (the issue's own methodology
  note: liveness probe before the identifier probe, and check vendor billing
  state when a whole channel is dark — that, not a host fault, was the
  2026-08-14→16 darkness, #7569). Widen `--since` past the replace, confirm the
  host ships *something* (`--grep inngest- --limit 20`), then re-read.
- The same read exists as an automated sweeper probe:
  `scripts/followthroughs/inngest-bs-token-restage-7596.sh`. The probe runs
  three reads per pass — the journald leg above, an `inngest-server-probe`
  boot-id read that pins the current host generation, and a
  `SOLEUR_INNGEST_BOOT_STAGE` read for the host's own boot-stage markers on
  the direct-curl ingest leg (which ship independently of the journald→Vector
  leg). The two restage stages are NOT interchangeable:
  `bs-token-restage-enabled` fires only in the replace-bound first-boot
  runcmd (the `systemctl enable` arm — delivery proof), while
  `bs-token-restaged` fires on EVERY boot (per-boot phone-home — boot
  evidence only), so arm-2 requires the enabled marker and a plain post-floor
  reboot can never satisfy the close on undelivered evidence. Enrollment on
  #7596 via a `soleur:followthrough` directive is a **pending post-merge
  step** — the probe is inert until the directive lands in the issue body;
  once enrolled, **the sweeper closes the issue on measured evidence** — no
  manual re-check after the replace.

  Verdict taxonomy (the sweeper posts these as comments):

  - `PASS ... pass_arm=journald journald_rows=present` — a post-floor
    (generation floor: filing date 2026-10-30) `RESTAGED ok=1` row whose
    `_BOOT_ID` matches the newest server-probe row's boot id. The close.
  - `PASS ... pass_arm=boot_stage journald_rows=absent` — no journald restage
    row, but a current-generation BOOT_STAGE `bs-token-restage-enabled`
    marker arrived on the curl ingest leg (the replace-bound first-boot
    enable — `bs-token-restaged` alone is per-boot evidence and never
    qualifies): the unit was delivered and the emit path reached the sink,
    so the issue's own "or the host's own boot-stage markers" wording is met.
    `journald_rows=absent` is the `leg_journald` verdict delivered at close
    time — the journald→Vector leg stayed dark even though the unit ran;
    file a diagnostic issue naming that leg if you see this close shape.
  - `TRANSIENT reason=pre_replace` — no post-floor evidence of any kind: the
    replace has not landed yet (the channel_dark-family state).
  - `TRANSIENT reason=leg_unit` — post-floor activity proves the host lives
    but zero restage-unit evidence on either leg in the current generation:
    the unit likely never ran/enabled. If this persists post-replace, the
    emit leg is the suspect — the 2026-10-30 census showed the allowlist
    already baked in v1.1.61 with zero restage rows in 14d, so this outcome
    is a real possibility; file a diagnostic issue, do not re-bake blind.
  - `TRANSIENT reason=restage_not_ok` — current-generation restage rows exist
    but none carries `ok=1` / the enabled stage: the unit ran and failed.
    The real failure tokens to grep: the journald emit
    `SOLEUR_INNGEST_BS_TOKEN_RESTAGE_FAILED drc=<n>` (the doppler-read rc
    names the failure class) and the BOOT_STAGE marker
    `bs-token-restage-enable-FAILED` (the runcmd `systemctl enable` arm
    failed — the boot-trace channel dies on the next reboot).
  - `TRANSIENT reason=delivery_unproven` — a current-generation
    `bs-token-restaged` marker fired (the per-boot restage ran) but no
    same-generation `bs-token-restage-enabled` marker arrived. A plain
    post-floor reboot is EXPECTED to land here: the enabled marker is
    first-boot/runcmd-bound, so after a reboot the delivery proof lives in
    the previous generation. Confirm the previous generation's enabled
    marker (widen `--since` past the replace) and let the journald arm
    carry the close; file a diagnostic issue if no enabled marker exists in
    ANY generation.
  - `TRANSIENT reason=boot_id_unresolvable` — post-floor restage evidence
    exists but the generation anchor could not be resolved; the probe refuses
    a stale-generation close rather than degrading to a MIN_DT-only PASS.
    Remediation: check the anchor leg's health — re-run the read with
    `--grep inngest-server-probe` over the same window; zero rows means the
    server probe (not the restage unit) is the dark leg, and rows carrying
    no `_BOOT_ID` mean the probe emits but its boot-id field is not
    shipping.

- **Counterpart probe (#11602):** the same replace delivers the host_metrics
  trim. `scripts/followthroughs/inngest-hostmetrics-trim-11602.sh` runs the
  issue's own acceptance read — `GROUP BY tags.collector` over the trailing
  24h on `tags.host='soleur-inngest'` (metric rows carry no `host_name` —
  `tags.host` is the sole discriminator) — and PASSES only when the observed
  set is exactly `{memory, filesystem}` with ≥1 row of each. It reports
  `TRANSIENT reason=untrimmed` while the full collector set still ships, and
  `reason=no_host_metrics` on an empty window; ≤24h post-replace residual
  old-generation rows keep it `untrimmed`, which self-clears. Its trim is
  additionally pinned pre-bake by Guard A4 in
  `cloud-init-inngest-bootstrap.test.sh` (the pinned tag's
  `[sources.host_metrics]` block must carry `scrape_interval_secs = 900` and
  exactly `{memory, filesystem}`).

## Provision unit (#8562)

[ADR-257](../../architecture/decisions/ADR-257-inngest-host-provisioning-runs-in-a-latched-retrying-unit.md).
The zot login, the isolation self-check and the pull → bootstrap block no longer run once in
cloud-init `runcmd`. They run in `/usr/local/bin/soleur-inngest-provision`, under
`soleur-inngest-provision.service`, which retries without limit until one attempt succeeds. The
delay between attempts starts at 120 s and backs off to 15 minutes (`RestartSteps=4`,
`RestartMaxDelaySec=15min`): about 8 attempts in the first hour, about 4 an hour once backed
off (corrected 2026-09-30 from "about 26 fast failures", #9299). A full success writes a latch, and the latch switches the unit off for the rest of the host's
life. `runcmd` only arms the unit; a boot timer starts it again 90 s after any later boot of a host
that has not latched yet.

Two design rules change what a reading means:

- **A degraded success does not latch.** If the bootstrap exits 0 but `inngest-redis` is
  inactive or the installed server unit lacks the durable ExecStart (the server serves
  SQLite-only; a requested diagnostic boot is exempt), the attempt emits `bootstrap-done-DEGRADED`
  with `why=` naming which, and exits 0 without the latch. The unit does not retry on that boot; the timer retries at the next boot.
  The host serves degraded until then, as before #8562.
- **The flip timer is always put back.** Before each bootstrap run the unit stops the flip
  timer and waits (bounded at 300 s) for a running flip step or a flip between steps (the flip
  FSM's host state slot reads `"flag":"flipping"`). On success the bootstrap re-enables the
  timer; on a failed attempt the unit's exit handler restarts the timer if it was active when
  it was stopped. (The retired LUKS cutover timer and service, and the `frozen-active` check,
  left this loop at #11080; the image stopped baking them at v1.1.61, #10966. That holds for a
  host born from the template at or after #11080: an older host keeps the two-timer loop and the
  `frozen-active` hold until it is replaced.)

Each attempt also re-runs the bounded private-NIC wait and, before the bootstrap, a bounded
`dpkg --configure -a`.

**When this applies.** Only to a host born from the #8562 template. The change reaches the host
at its next `inngest-host-replace` (`apply-web-platform-infra.yml`, `apply_target=inngest-host-replace`)
plus the human-approved `cutover-inngest.yml -f op=resume`. A host born before it keeps the old
behavior until then: a zot miss ends that boot. Tell the two apart by the rows: a host running the
unit emits `provision-unit-armed` once per host life.

**Key every reading on `iid`.** Every stage row the unit emits carries
`iid=<cloud-init instance-id>`. Old and new hosts share the hostname `soleur-inngest` during a
replace, so a late row from the destroyed host looks like the new host's unless the `iid`
matches the newest `provision-unit-armed` row's. An `iid` of `unknown` or `soleur-inngest` is the
fallback every host life shares when the instance-id was unreadable; it cannot tell host lives
apart, and the probe refuses it.

**`scripts/inngest-host-state.sh` does not read these stages.** It reads the served FSM and unit
state through journald → Vector → Better Stack, and Vector is installed by the bootstrap this unit
runs. The readers for provision stages are the follow-through probe and the queries below.

**On-demand rehearsal (#9175, ADR-279).** This whole path is rehearsed end-to-end by the
dispatch-only `inngest-provision-rehearsal.yml` workflow: it births a throwaway host without its
private NIC (Phase A — the NIC-absent failure is observed, not assumed), attaches the NIC in a
second apply (Phase B — recovery to `bootstrap-done`), then reboots and asserts no provision
markers re-emit (the latch holds). It renders the SAME `cloud-init-inngest.yml` with only
identity-class divergences: the scratch `rehearsal_<runid>` Doppler environment (a non-inheriting
root config), a read-scoped token, `INNGEST_DIAGNOSTIC_BOOT=true`, loopback `sdk_url`, and
`10.0.1.60` on the real private subnet. See
[runbook inngest-provision-rehearsal.md](inngest-provision-rehearsal.md).

### Stages

| Stage (channel) | Meaning |
| --- | --- |
| `provision-unit-armed iid=…` (Better Stack) | `runcmd` enabled the timer and started the unit. Once per host life. |
| `provision-attempt-start attempt=N` (Better Stack) | Attempt N began. N counts every attempt since the host was born (the counter is on the root disk). |
| `provision-env-MISSING keys=…` (Better Stack) | The env file exists but lacks a required key. The attempt ends before any Doppler call. |
| `provision-nic-ABSENT ip=…` (Better Stack) | The private NIC was still absent after the NIC wait; the attempt ended and retries. |
| `isolation-check-FAILED` (Better Stack) | The Doppler boot credential failed the isolation self-check; the attempt ended before any pull. Since #12707 its detail names the offender: `attempt=N.foreign=<name>` repeated once per foreign secret, then `.n_total=<n>.n_inngest=<m>`, and `iid=<iid>` LAST — the detail must never glue to `iid=` (followthrough parsers read `iid=[A-Za-z0-9._-]+`, which would capture `<iid>.foreign`). No `.foreign=` field means an under-floor read; `.n_total=0` means the `doppler secrets` read itself returned nothing — an auth/API fault, not an empty set. The same suffix rides `provision-attempt-exit-*` and `provision_attempt_failed` via `why=isolation-check-FAILED.foreign=…`, so the Sentry page names the secret too (names only, never values). |
| `zot-creds-EMPTY` / `zot-login-FAILED` (Better Stack) | No baked zot credential, or the zot login was refused. The pull that follows misses. |
| `inngest_pull_fatal` with `attempt=N` (Sentry, fatal, paged; Better Stack) | This attempt's zot pull missed. One missed attempt, not a dead host. |
| `provision-fsm-busy` (Better Stack) | A flip step was still running, or a flip was between steps, after the 300 s quiesce bound; the attempt ended and retries. (A host born before #11080 also holds here on `frozen-active` and a running LUKS cutover.) |
| `bootstrap-exit-<rc>` (Better Stack) | The bootstrap exited `rc`; its detail carries the output tail. `rc != 0` is followed by `bootstrap-failure-journal` and ends the attempt. |
| `bootstrap-failure-journal` (Better Stack) | Written after a failed bootstrap: the failed units and the `inngest-server` journal for that attempt. |
| `provision-attempt-exit-<rc>` (Better Stack) | Attempt ended with `rc` (`143` = killed at `TimeoutStartSec` or at shutdown). |
| `provision_attempt_failed` (Sentry, warning, **paged** by `inngest-provision-failure`, #9176) | Same failure, on the channel that does not depend on Doppler. Its detail carries `rc=`, `attempt=`, `iid=` and `why=<last stage>`. `why=inngest_pull_fatal` is excluded from that rule: the pull miss already paged through `zot-mirror-fallback-rate`. |
| `sentry-emit-FAILED stage=… rc=…` (Better Stack) | The Sentry POST for that stage failed; read the stage from Better Stack instead. |
| `SOLEUR_INNGEST_BOOT_TRACE_LOST` (journald tag `inngest-boot-phone-home`) | The Better Stack channel was dead for that stage (token file missing or empty, or the POST failed). It leaves the host only once Vector runs, i.e. after a bootstrap; until then the Sentry rows are the trace. |
| `SOLEUR_INNGEST_BS_TOKEN_RESTAGE_FAILED drc=<n>` (journald tag `inngest-bs-token-restage`) | The per-boot restage unit could not re-fetch the Better Stack token from Doppler, so no token file is written under `/run` for this boot (the failure arm exits before writing) and every `SOLEUR_INNGEST_BOOT_STAGE` marker is lost until the next restage; the next `SOLEUR_INNGEST_BOOT_TRACE_LOST` row then carries `reason=token-file-missing`. This holds after a reboot; on a first-boot host whose baked value was empty the row is `token-file-empty` instead. `drc=124` is the 20 s timeout, `drc=0` means Doppler answered but the secret value was empty, `drc=127` means the `doppler` binary was not found, and any other value is the Doppler CLI's exit code, or `timeout`'s own 125 (timeout itself failed) or 126 (it could not run the command). Same shipping rule as the row above: it leaves the host once Vector runs, until then the Sentry rows are the trace. |
| `bootstrap-done-DEGRADED why=… iid=…` (Better Stack); `bootstrap_done_degraded` (Sentry, warning, **paged** by `inngest-provision-degraded`, #9299; see [§ Reading an `inngest-provision-degraded` page](#reading-an-inngest-provision-degraded-page-9299)) | The bootstrap exited 0 but the host serves SQLite-only (`why=` is `.redis-inactive` and/or `.no-durable-execstart`). **No latch**; the next boot retries. Not a PASS. |
| `bootstrap-done iid=…` (Better Stack) | Full success; the latch is written. This is the recovery signal. |

`SOLEUR_INNGEST_BOOT_TRACE_LOST` carries a `reason=` field. The sentence that used to ride in the shipped message now lives here, because the host's user_data keeps only the marker, the fields (`stage=` names the marker whose delivery was lost, `path=` is the token file) and the issue reference (#7228):

- `reason=token-file-missing`: there is no token file, the Better Stack boot-trace channel is dead for this boot and every later marker is lost. Either the per-boot restage unit did not run (`/run` is tmpfs and the first-boot command list runs once), or it ran and failed: look for `SOLEUR_INNGEST_BS_TOKEN_RESTAGE_FAILED` from the same boot (a failed restage never creates the file).
- `reason=token-file-empty`: the token file exists but holds nothing, so the channel is dead for this boot. The only writer that can leave it empty is the first-boot staging of the baked `betterstack_logs_token`, so the baked template value was blank AND no Doppler fetch has succeeded since; a later restage that fails does not fix it.
- `reason=post-failed rc=<n>`: the POST to Better Stack failed. By curl return code: 6/7 is egress, 22 is HTTP 400 or above (a revoked token, 401, is the usual cause; this row does not carry the status), 28 is the 8 s timeout, 35/60 is TLS (clock skew or trust).

Read these rows with `doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since <ISO> --grep SOLEUR_INNGEST_BOOT_TRACE_LOST` (and the same with `SOLEUR_INNGEST_BS_TOKEN_RESTAGE_FAILED`; the rows are told apart by journald tag, `inngest-boot-phone-home` for the first and `inngest-bs-token-restage` for the second), decoding each row's `raw` field as the restage recipe above does.

Signatures that have no stage of their own:

- **SIGKILL or power loss mid-attempt:** `provision-attempt-start attempt=N+1` with no
  `provision-attempt-exit-*` and no `bootstrap-done*` for attempt N. The kill left nothing to
  emit with; the next attempt's start is the durable trace.
- **xtrace refusal or a missing env file:** `provision-unit-armed`, then no
  `provision-attempt-start` ever. Both stop the attempt before its first emit: the script refuses
  under xtrace (exit 78), and systemd will not start the unit without
  `/etc/default/inngest-doppler`. The probe reads this as `FAIL reason=never-started`.

### Reading a page

- **A page carrying `attempt=N` is one missed attempt.** The unit retries (120 s at first, backing
  off to 15 minutes), and `zot-mirror-fallback-rate` emails at most every 23 minutes while the
  host stays dark (one grouped Sentry issue). A second email means the host is still dark, not
  that a second host failed.
- **After `inngest_pull_fatal`, wait for `bootstrap-done` with the same `iid` before deciding to
  replace.** The host may recover on its own as soon as the cause clears (a late NIC, a zot blip).
- **Run `op=resume` only after `bootstrap-done` for the new `iid`.** `bootstrap-done-DEGRADED` is
  not enough. The unit's quiesce keeps a retry from restarting the server inside the flip's verify
  window, and since #9177 the ordering rule is also enforced gate-side: op=resume's G4 runs the
  provisioning probe and refuses anything but `verdict=PASS` for the current iid.

**Find the host life (`iid`).** The armed row is written once per host life, so the window must
cover the whole life (30 days, as the probe uses); `raw` is double-encoded and must be decoded:

```sh
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 30d \
  --grep provision-unit-armed --limit 200 \
  | jq -R -r 'fromjson? | .raw? | fromjson?
      | select(.marker == "SOLEUR_INNGEST_BOOT_STAGE" and .host == "soleur-inngest"
               and .stage == "provision-unit-armed")
      | "\(.dt) \(.detail)"' | sort | tail -n 1
```

**Read that life's stages.** Set `IID` from the `iid=` in the row above:

```sh
IID=<iid>
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 30d \
  --grep SOLEUR_INNGEST_BOOT_STAGE --limit 5000 \
  | jq -R -r --arg iid "$IID" 'fromjson? | .raw? | fromjson?
      | select(.marker == "SOLEUR_INNGEST_BOOT_STAGE" and .host == "soleur-inngest")
      | select((.detail // "") | test("(^|\\s)iid=" + $iid + "(\\s|$)"))
      | "\(.dt) \(.stage)"' | sort > life.txt
cut -d' ' -f2 life.txt | sort | uniq -c                                   # per-stage counts
awk '$2 == "provision-attempt-start" {buf = ""} {buf = buf $0 "\n"} END {printf "%s", buf}' life.txt
                                                                          # the latest attempt only
```

- **"`isolation-check-FAILED` on every attempt"** reads as: its count equals the
  `provision-attempt-start` count, over at least 3 attempts. Since #12707 the row's detail
  names the cause directly: each `foreign=<name>` field is one secret in `soleur-inngest/prd`
  that the admission regex does not know (no `foreign=` field means the set matched but was
  under the floor — a deleted admitted secret). The fix for a foreign name is either to dismiss
  it from the isolated config or, when it is a name this host's runtime legitimately consumes
  (a `doppler run`-injected knob — the `INNGEST_TRACE_RETENTION_*` env_int knobs are the
  measured case, #12695), to add it to the admission alternation in `cloud-init-inngest.yml`,
  which is a no-op until the name exists.
- **"Repeating `provision-fsm-busy`"** reads as: it ends 3 or more consecutive attempts (the last
  lines of `life.txt` alternate `provision-attempt-start` / `provision-fsm-busy`). That is a flip
  step wedged, or a flip stuck between steps, for well over 15 minutes. Read the FSM state with the read-only
  `scripts/inngest-host-state.sh` (locally, or via the `inngest-host-state.yml` one-tap wrapper,
  #8449 UC2; see [§ Reading host state without SSH](#reading-host-state-without-ssh)). Do not
  replace blindly: the flip FSM's flag lives in Doppler and outlives the host (ADR-100
  Decision 6), so read it first.

**Read the Sentry side without a dashboard.** `provision_attempt_failed`,
`bootstrap_done_degraded` and `inngest_pull_fatal` are Discover-readable per host and stage, with
the read-only token:

```sh
doppler run -p soleur -c prd -- scripts/sentry-issue.sh --host-events soleur-inngest \
  --stage provision_attempt_failed --stats-period 7d
doppler run -p soleur -c prd -- scripts/sentry-issue.sh --host-events soleur-inngest \
  --stage bootstrap_done_degraded --stats-period 7d
```

Each event's detail carries `iid=` and `why=`; filter on the `iid` above.

**Print a stage's detail.** The `life.txt` recipe prints only the stage. For one stage's detail
(for example the failed units in `bootstrap-failure-journal`), reuse the same query with a stage
filter and print `.detail`:

```sh
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 30d \
  --grep bootstrap-failure-journal --limit 200 \
  | jq -R -r --arg iid "$IID" 'fromjson? | .raw? | fromjson?
      | select(.marker == "SOLEUR_INNGEST_BOOT_STAGE" and .host == "soleur-inngest"
               and .stage == "bootstrap-failure-journal")
      | select((.detail // "") | test("(^|\\s)iid=" + $iid + "(\\s|$)"))
      | "\(.dt) \(.detail)"' | sort
```

**The delivery probe is the same reading, automated.**
`doppler run -p soleur -c prd_terraform -- scripts/followthroughs/inngest-provision-unit-8562.sh`
prints one `verdict=` line on stdout:

| Verdict | Exit | Meaning |
| --- | --- | --- |
| `PASS` | 0 | A `bootstrap-done` carries the newest armed row's `iid`. |
| `FAIL reason=degraded cause=…` | 1 | The only completions are `bootstrap-done-DEGRADED`. |
| `FAIL reason=never-started cause=…` | 1 | Armed over 10 minutes ago; no attempt ever started (see the signatures above). |
| `FAIL reason=no-bootstrap-done cause=…` | 1 | Attempts for over 2 h, no `bootstrap-done`. |
| `TRANSIENT reason=not-delivered` | 2 | No armed row in 30 days. |
| `TRANSIENT reason=in-progress` | 2 | Armed, still inside the 10-minute / 2-hour bounds. |
| `TRANSIENT reason=probe-fault` | 3 | The query failed, credentials are missing, or the armed row's `iid` is absent, `unknown` or the hostname. |

`cause=` lists that `iid`'s counts of `isolation-check-FAILED`, `inngest_pull_fatal`,
`provision-fsm-busy` and `bootstrap-done-DEGRADED`, so the verdict line alone names the next read.

**Known gap: a never-armed host reads `TRANSIENT reason=not-delivered` forever.** If an earlier
`runcmd` item hangs, or cloud-init fails before `runcmd`, no `provision-unit-armed` row is written,
and the probe cannot tell that from "no replace has run yet". After a delivery replace, check for
the armed row directly (the first query above); if it is missing, the host's `runcmd-entered` and
the last stage it reached show where `runcmd` stopped. A LUKS-stage FATAL is **not** this case:
`runcmd` has no top-level errexit, so the unit is armed and the host ends at
`bootstrap-done-DEGRADED`.

### Reading an `inngest-provision-failure` page (#9176)

The email subject is the shared boot-stage group title ("soleur-cloud-init boot stage", issue
`WEB-PLATFORM-4S`), the same as a pull-miss page and an `inngest-provision-degraded` page. Tell
them apart by the rule name and the `stage` / `detail` tags: **a second email minutes after a
failure page is not a duplicate**, it is usually the degraded page for the attempt that followed
(read it in [§ Reading an `inngest-provision-degraded` page](#reading-an-inngest-provision-degraded-page-9299)). A page whose issue is NOT `WEB-PLATFORM-4S` did not come from the host
emitter: treat it as forged (the DSN is semi-public). Map the page to the next read, top row first:

| `stage` / `why=` | Next read |
| --- | --- |
| `rc=143` | A kill. If the attempt ran about 65 minutes (`provision-attempt-start` to `provision-attempt-exit-143` in `life.txt`), a step hung at `TimeoutStartSec`: read the `why=` row below. If it was short, it was a shutdown or reboot. |
| `isolation-check-FAILED`, `provision-env-MISSING`, `provision-nic-ABSENT` | The matching rows in [§ Stages](#stages). This stage is the failure itself. |
| `provision-fsm-busy` | The FSM state, via `scripts/inngest-host-state.sh` or `inngest-host-state.yml` (see "Repeating `provision-fsm-busy`" above). |
| `bootstrap-failure-journal` | That attempt's `bootstrap-failure-journal` detail (recipe above). |
| `bootstrap-exit-0` | The bootstrap succeeded but writing the latch failed (root disk). Read `life.txt`. |
| any other `why=` | The attempt died at or after that stage. Read that attempt's rows in `life.txt`. |

- **Each rule throttles on its own.** `inngest-provision-failure` re-pages at most every 2 hours
  and `inngest-provision-degraded` at most every 34 minutes, per issue group, so a failure page no
  longer suppresses a degraded page (#9299). After a failure page, confirm `bootstrap-done` (not
  `bootstrap-done-DEGRADED`) for the same `iid`; a degraded page is never re-emitted, so treat it as
  open until `bootstrap-done` appears.
- **A benign or forged page can hide a real failure.** For a retrying failure the window is up to
  2 h. For a degraded page it is up to 34 minutes, and a real degraded event inside that window is
  silent until the next boot, because it is not re-emitted. Corroborate with the Better Stack
  `provision-attempt-exit-<rc>` and `bootstrap-done-DEGRADED` rows, which need a Doppler-held token
  to write.
- **Not paged by any rule:** a unit that never armed or never started (see the signatures above),
  a SIGKILL or power loss, a Sentry POST that failed (`sentry-emit-FAILED` in Better Stack; for
  `sentry-emit-FAILED stage=bootstrap_done_degraded` the degraded state has no second paging path), and a
  bootstrap that exits 0 while broken in ways the degraded check does not test (a refused server
  start, a missing Vector, missing flip assets). Read these from `life.txt`.
- **To quiet either, change the rule in Terraform** (`sentry_alert.inngest_provision_failure` or
  `sentry_alert.inngest_provision_degraded`): raise
  `frequency_minutes`, or set `enabled = false`, and regenerate `alert-reference.json` in the same
  PR (the `sentry-alert-reference-expected-<run>` artifact, see the Sentry root
  [README § Drift detection](../../../../apps/web-platform/infra/sentry/README.md#drift-detection)).
  Do not disable it in the Sentry UI (the daily drift job reports a live `DISABLED` as a fault),
  and never mute `WEB-PLATFORM-4S`: that group carries every web and inngest host boot stage.

### Reading an `inngest-provision-degraded` page (#9299)

The bootstrap exited 0 but the host is not running on its durable store, so a restart can drop
scheduled work. The `why=` names the missing piece: `.redis-inactive` (the `inngest-redis` unit is
not active) and/or `.no-durable-execstart` (the installed `inngest-server` unit lacks
`--postgres-max-open-conns`, the durable-ExecStart sentinel, or could not be read). The event is
emitted **once per boot and not re-emitted before the next one**, and there is no latch, so
nothing retries until the next boot: treat the page as open until `bootstrap-done` appears for the
host's current `iid` (recipes in [§ Reading a page](#reading-a-page)). The #8562 delivery probe
reads the same state as `FAIL reason=degraded` while that follow-through is open.

- **Same subject as a failure page.** Both rules page `WEB-PLATFORM-4S`; read the rule name or the
  `stage` tag. A degraded page minutes after a failure page is the next attempt ending degraded,
  not a duplicate.
- **A forged degraded event can hide a real one.** The DSN is semi-public, and a page whose issue
  is NOT `WEB-PLATFORM-4S` is forged. Each forged event opens a 34-minute window, and a real
  degraded event that arrives inside it is suppressed and, since it is not re-emitted, stays silent
  until the next boot; a forger repeating every 34 minutes keeps that window open. A forged page
  also carries a forged `iid`, so do not corroborate on the page's own `iid`: read the host's
  current `iid` from its newest `provision-unit-armed` row (recipe in
  [§ Reading a page](#reading-a-page)) and check that life for `bootstrap-done` or
  `bootstrap-done-DEGRADED`.
- **A lost POST is not paged.** If the Sentry POST failed, Better Stack carries
  `sentry-emit-FAILED stage=bootstrap_done_degraded` and nothing pages on it. That row's detail has
  no `iid=`, so the `iid`-filtered recipes miss it; read it by stage and match its time against the
  attempt times in `life.txt`:

  ```sh
  doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 30d \
    --grep sentry-emit-FAILED --limit 200 \
    | jq -R -r 'fromjson? | .raw? | fromjson?
        | select(.marker == "SOLEUR_INNGEST_BOOT_STAGE" and .host == "soleur-inngest"
                 and .stage == "sentry-emit-FAILED")
        | select((.detail // "") | test("(^|\\s)stage=bootstrap_done_degraded(\\s|$)"))
        | "\(.dt) \(.detail)"' | sort
  ```

- **To quiet it**, see the Terraform note at the end of the section above.

### Replace triggers

First do "Before any replace, rehearse" below: look for the hold issue, then rehearse to get the server id.

A replace (the same `inngest-host-replace` dispatch plus `op=resume`) is the answer only when a
retry cannot fix the cause:

- `isolation-check-FAILED` on **every** attempt (as read above). The boot credential's scope is
  wrong, and retries cannot change it. Fix the Doppler scope first, then replace.
- No `bootstrap-done` for the new `iid` more than **2 h** after its first
  `provision-attempt-start`. Read the latest attempt's stages (above) for the cause before
  replacing.
- No `provision-unit-armed` for the new host (the known gap above), or armed with no
  `provision-attempt-start` within 10 minutes.

### What does not happen, by design

- **A provisioned host's reboot does not re-provision it.** The latch makes the unit a no-op, as
  `runcmd`'s once-per-instance rule did before. A degraded host has no latch and does retry at
  its next boot.
- **There is no SSH, latch-delete or `systemctl` step anywhere in this recovery.** The latch has
  one writer and is reset only by a fresh root disk. Re-provisioning a host is a replace.
- **Rollback of #8562 itself** is a revert, then the same replace plus `op=resume`, at the same
  bounded downtime as any inngest replace.

## Reading host state without SSH

Every unit state, journal tail and file-identity fact this runbook needs comes from **one
authenticated GET**. This section is the single recipe; the rest of the runbook references it
rather than repeating a host login.

**Prerequisite — the `doppler` CLI, and a missing one is not a missing capability.** Every
command below reads its credentials through `doppler`. On a machine without the binary the
shell answers `doppler: command not found`, which reads to an agent as "this session cannot
see the host" and sends it to an hourly probe or to SSH (`hr-no-ssh-fallback-in-runbooks`).
Measured 2026-09-17 during an inngest host replace: a 20-minute blind spot on a production
scheduler, for a one-command install. Bootstrap it first — checksum-verified, no sudo:

```
scripts/ensure-doppler.sh              # installs to ~/.local/bin, prints the path
scripts/ensure-doppler.sh --state      # missing | unauthenticated | ready | unknown
```

The four states have different fixes and must not be collapsed: `missing` → run the script;
`unauthenticated` → the operator runs `doppler login` (interactive, so an agent asks rather
than attempts it) or exports `DOPPLER_TOKEN`; `unknown` → a non-token failure such as a
network fault, where a login flow would fix nothing; `ready` → wrap the call in `doppler run`.

```
WS=$(doppler secrets get WEBHOOK_DEPLOY_SECRET -p soleur -c prd_terraform --plain)
CID=$(doppler secrets get CF_ACCESS_CLIENT_ID -p soleur -c prd_terraform --plain)
CSEC=$(doppler secrets get CF_ACCESS_CLIENT_SECRET -p soleur -c prd_terraform --plain)
HMAC=$(printf '' | HMAC_KEY="$WS" python3 -I -c 'import hashlib,hmac,os,sys;k=os.environb.get(b"HMAC_KEY");k or sys.exit(1);sys.stdout.write(hmac.new(k,sys.stdin.buffer.read(),hashlib.sha256).hexdigest())')
curl -fsS -H "X-Signature-256: sha256=${HMAC}" \
  -H "CF-Access-Client-Id: ${CID}" -H "CF-Access-Client-Secret: ${CSEC}" \
  "https://deploy.soleur.ai/hooks/deploy-status" > /tmp/ds.json
jq -e '.host_id == "hetzner-123931471"' /tmp/ds.json   # ASSERT FIRST — see below
jq '.services' /tmp/ds.json
```

**Assert `.host_id` BEFORE believing any field — this is not optional.** `deploy.soleur.ai` is
a Cloudflare Tunnel hostname and Cloudflare picks a connector per edge colo, so a read can be
answered by a *different* host than you meant. A redis-healthy answer from a peer is otherwise
indistinguishable from a fixed host; #6425 cost 16 hours of false alarms to exactly this.

> **This recipe CANNOT read the dedicated inngest host — use `scripts/inngest-host-state.sh`.**
> MEASURED 2026-09-17, 12 consecutive pinned attempts: every one was answered by
> `hetzner-123931471` (web-1); none reached the inngest host. This is not an unlucky
> coin-flip to retry past — the `/hooks` channel **terminates on web-1**, and the dedicated
> inngest host runs no listener and has no inbound rule (deny-all public firewall; the tunnel
> ingress is web-1's). So a `deploy-status` read "about the inngest host" is structurally a
> reading of a different machine, and `restart-inngest-server.yml` — same endpoint — cannot
> reach it either, which is why its verify step fails against a host it never contacted.
>
> The channel that *does* reach it is journald → vector → Better Stack, which is continuous
> rather than hourly and carries host identity **in the row**, so pinning is a filter rather
> than a routing hope:
>
> **One tap, no laptop (#8449):** dispatch the read-only wrapper from the Actions UI (the GitHub
> mobile app works) or from any shell:
>
> ```
> gh workflow run inngest-host-state.yml                      # since=90m, error scan off
> gh workflow run inngest-host-state.yml -f since=3h
> gh run list -w inngest-host-state.yml -L 1                  # then: gh run view <id>
> ```
>
> The run is **green only on rc 0**. Every other rc fails the run with
> `::error::inngest-host-state rc=<n> — <meaning>`, and that includes rc 4 (the host is not
> shipping), so a red run is the signal. The job summary shows the rc, its meaning, the
> `VERDICT … SERVING=yes|no` line, and the full rc table. **It does not show the rest of the
> output, and the error scan is off by default.** The repository is public, and the script's
> output includes unscrubbed journald text, so the full read stays with the laptop route:
>
> ```
> doppler run -p soleur -c prd_terraform -- scripts/inngest-host-state.sh
> ```
>
> Both routes run the same script and give the same exit codes. The laptop route is the only one
> that prints the probe-row fields, the STALE block and the recent-refusals scan.
>
> It prints the newest dedicated-host probe row **with its age**, a SERVING/NOT SERVING
> verdict, and a scan of recent unit refusals. Note the pin is the conjunction
> `host=soleur-inngest` **AND** `host_role=dedicated`: web-1 also emits
> `SOLEUR_INNGEST_SERVER_PROBE` with `host_name=soleur-inngest-prd`, so filtering on the
> marker or on `host_name` selects the wrong machine while looking right. The script also
> selects by emitter (`SYSLOG_IDENTIFIER=inngest-server-probe`, through
> `scripts/lib/inngest-probe-row.sh`): the inngest event log on the same host
> (`SYSLOG_IDENTIFIER=doppler`) quotes probe lines from GitHub issues about this work (#8846).
>
> **Exit codes are the contract — branch on them, and do NOT treat `rc != 0` as "host down".**
> The distinction between *the host is bad* and *I could not measure the host* is the entire
> point of this tool, and it is carried in the exit code, not the prose:
>
> | rc | Meaning | What to do |
> |---|---|---|
> | `0` | A dedicated-host row was found and summarised. Read `SERVING=yes\|no`. | Act on the verdict — but check the age first; see STALE below. |
> | `2` | Usage error (e.g. `--since` without a unit). Nothing was queried. | Fix the invocation. Says nothing about the host. |
> | `3` | Credentials not injected. Nothing was queried. | Wrap in `doppler run -p soleur -c prd_terraform --`. You are not missing access. |
> | `4` | The query **ran** and the window held no dedicated-host row. | A real finding: the host is not shipping (vector down, host down, or never booted). |
> | `5` | The newest anchored row carried no identity/verdict fields. **No verdict emitted.** | Not evidence of ill health *or* of good. Widen `--since` and re-read. |
> | `6` | **The read failed. Nothing was measured.** | Fix the read path (rotated credential, ClickHouse fault, DNS, missing binary). **Never report this as a host outage.** |
> | `78` | Refused to run under `set -x` with a live credential in the environment (#7797). | Nothing was queried. Re-run without shell tracing. |
>
> `4` and `6` are the pair that matters. Until 2026-09-17 every instrument fault — a 503, an
> absent binary, an error page, a python traceback — exited `4` and printed "the host is not
> shipping", which is a confident diagnosis of a healthy machine produced by a broken reader.
> If you see `6`, the tool is telling you it does not know.
>
> **Two things the verdict does not say.** `SERVING=yes` requires `registry_fns > 0` as well as
> `server_active=active` and `http_code=200` — a diagnostic boot (`INNGEST_DIAGNOSTIC_BOOT=1`)
> satisfies the first two and owns no work (#8015). And the probe timer is hourly, so a row can
> be up to 60m old; the verdict is a statement about **then**. The output labels this itself
> (`[Nm old]`, a `STALE` block, or `[AGE UNKNOWN]` when the timestamp will not parse) — read
> that line before acting on the verdict.
>
> **`INNGEST_DIAGNOSTIC_BOOT=1` is not an env var you can just export.** The unit carries a
> durable sentinel, so setting the variable alone produces a *second* BLOCK; it is a Doppler
> write to `soleur-inngest/prd` and needs `inngest-bootstrap.sh` re-run with it set.

Fields this runbook uses (all under `.services`):

| Field | Answers |
|---|---|
| `inngest_server`, `inngest_redis` | unit states (see the caveat below) |
| `inngest_server_version` | the **installed** `/usr/local/bin/inngest` self-reported version (`1.45.1-<sha>`; `#7308` — empty = no resolvable binary; the doppler wrap + yama ptrace scope make a running-process read dead, so this is installed≈running under the immutable-redeploy rule) |
| `inngest_journal_tail`, `inngest_redis_journal_tail`, `inngest_heartbeat_journal_tail` | the unit's own stderr, scrubbed |
| `inngest_redis_result` | `Result`/`ExecMainStatus`/**`NRestarts`**/`ActiveEnterTimestamp`/`LoadState`/`ActiveState`/**`SyslogIdentifier`** |
| `inngest_redis_dropin` | the drop-ins systemd has actually **loaded** (basenames; empty = none merged) |
| `inngest_redis_credfile` | credential presence + mtime + length (never the value); `absent` when missing |
| `inngest_redis_datadir` | `present <owner:group> <mode> use=<pct>` / `absent` / `refused-symlink` / `probe-timeout` |
| `inngest_redis_binary` | redis version + `distro_unit=`; `absent` when the binary is missing |
| `inngest_redis_tail_status` | `ok` / `empty` / `no-journalctl` / `unit-unknown` |
| `vector_config_identity` | **`redis_allowlisted=yes\|no`** + on-host sha256/mtime |

**Two fields answer the "is redis actually silent?" question as a PAIR, and both halves are
needed.** Vector's Source 4 matches `SYSLOG_IDENTIFIER` by exact value, so the unit's tag and
the shipper's allowlist only work together: `inngest_redis_result`'s `SyslogIdentifier=` is the
EMITTER half, `vector_config_identity`'s `redis_allowlisted=` is the ALLOWLIST half. If either
reads wrong, zero Better Stack rows for `inngest-redis` says nothing about redis — the rows are
going somewhere else (a unit with no `SyslogIdentifier=` is tagged from its ExecStart basename,
i.e. `doppler`, which matches no source).

Do **not** compare `vector_config_identity`'s sha256 against the repo file. The on-host
`vector.toml` is a render — it carries `@@HOST_NAME@@` sentinels substituted differently by
three renderers — so the hashes never match on any host. The sha is a change-detector between
two reads of the SAME host; `redis_allowlisted=` is the field that answers the question.
| `inngest_heartbeat_timer` | the durable heartbeat liveness signal |

**A single unit-state sample is a coin flip on a crash-looping unit.** `RestartSec=5` against
systemd's default `StartLimitBurst` means a failing unit never latches `failed` — it cycles
`activating`/`active` forever. During #7286 three probes 8 seconds apart reported
`degraded, degraded, durable` on a unit that was down for 16 hours.

**Decide from ONE read.** `inngest_redis_result` carries `ActiveEnterTimestamp`, `NRestarts` and
`ActiveState`, and the crash-loop signature is visible in a single payload: `NRestarts > 0` AND
`ActiveEnterTimestamp` within the last ~60s AND `ActiveState != failed` means it is still
looping. Prefer this to a two-read `NRestarts` delta — nothing on the host persists the prior
value between watchdog ticks, so a delta is only available to a human holding both payloads.

A second read ≥60s apart is still the cleanest CONFIRMATION once you believe it is fixed:
`NRestarts` unchanged across the two is the healthy signal, `is-active` is not.

If the endpoint itself returns non-2xx it now returns its stderr in the body (every read hook
carries `include-command-output-in-response-on-error`), so an error is diagnosable rather than
an empty response.

## On-demand cron trigger (HTTP — PRIMARY)

To fire any allowlisted `cron/<name>.manual-trigger` event on demand, POST to the
internal trigger route — **no SSH to the Hetzner box required** (#4734, #4742):

```bash
TOKEN=$(doppler secrets get INNGEST_MANUAL_TRIGGER_SECRET -p soleur -c prd --plain)
curl -sS -X POST https://app.soleur.ai/api/internal/trigger-cron \
  -H "Authorization: Bearer $TOKEN" \
  -H 'content-type: application/json' \
  -d '{"event":"cron/workspace-sync-health.manual-trigger"}' \
  -w '\n%{http_code}\n'
unset TOKEN
# → 202 {"dispatched":"cron/workspace-sync-health.manual-trigger","trigger":"manual-api"}
```

**Optional per-cron `data`** — crons that read `event.data` (e.g. `cron-bug-fixer`
reads `event.data.issue_number`) accept a `data` object. Route-controlled keys
(`trigger`, `at`) are stamped server-side and CANNOT be overridden by `data`:

```bash
  -d '{"event":"cron/bug-fixer.manual-trigger","data":{"issue_number":4383}}'
```

**Throttle and per-run cap (#8611, ADR-243).** The 18 Claude-spawning functions carry
`throttle {limit 2, period 1h}` (`apps/web-platform/server/inngest/cron-budgets.ts`). A `202` does
not mean the run started: a third fire within the hour is **queued**, not rejected, and runs (and
bills) later. Check `routine_runs_list` for up to an hour before re-firing. Each fire is a new run
with its own `--max-budget-usd` cap (`CLAUDE_BUDGET_USD`); a cap hit shows as a FAILED run with
reason `budget-capped` and `subtype=error_max_budget_usd` on the cost marker
(`betterstack-log-query.md`).

The allowlist is derived from `EXPECTED_CRON_FUNCTIONS`
(`apps/web-platform/server/inngest/cron-manifest.ts`) — a non-allowlisted event
returns 400. Non-plain-object `data` returns 400; the per-cron field validation
(e.g. `issue_number` positive-integer) lives in each cron, not the route.

**Agent/operator wrapper:** the `/soleur:trigger-cron` skill wraps this POST
(reads the secret read-only, lists allowlisted events, supports `--dry-run`):

```bash
plugins/soleur/skills/trigger-cron/scripts/trigger.sh --list
plugins/soleur/skills/trigger-cron/scripts/trigger.sh \
  --event cron/bug-fixer.manual-trigger --data '{"issue_number":4383}' --dry-run
```

## Fresh-host bootstrap

After `terraform apply` against a fresh `hcloud_server.web`, the inngest-server is NOT yet running on the host. The bootstrap is decoupled from cloud-init by design (the OCI image is the sole delivery path). Steps:

1. Verify the GHA workflow `.github/workflows/build-inngest-bootstrap-image.yml` has published an OCI image:

   ```
   gh api repos/jikig-ai/soleur/actions/workflows/build-inngest-bootstrap-image.yml/runs --jq '.workflow_runs[0]'
   ```

   If no run exists, release a bootstrap image — see [§ Bootstrap-image release](#bootstrap-image-release-tag--build--deploy--verify) below for the canonical 4-step tag→build→deploy→verify flow.
2. Deploy the published image (NO SSH — `deploy-inngest-image.yml` is
   `workflow_dispatch`-only; it POSTs the deploy webhook → on-host `ci-deploy.sh`
   `case "inngest")` runs the bootstrap):

   ```
   gh workflow run deploy-inngest-image.yml -f tag=<TAG>   # e.g. tag=v1.1.16
   ```

3. Verify via the deploy-status webhook (NO SSH) — see [§ Bootstrap-image release](#bootstrap-image-release-tag--build--deploy--verify) step 4. Expect `{component:"inngest", tag:"<TAG>", reason:"success"}`.
4. [§ Unpause heartbeat](#unpause-heartbeat) once you've confirmed the heartbeat timer is firing.

## `inactive` because a standing `rollback` flag stopped it — #7674

**The discriminator is one row.** `SOLEUR_INNGEST_SERVER_PROBE` carries `server_active=` **and**
`cutover_flag=` in the SAME line, hourly. Read that line before opening any other query:

```bash
doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh \
  --since 24h --grep 'SOLEUR_INNGEST_SERVER_PROBE' --limit 500 \
  | jq -R -r 'fromjson? | .raw? | fromjson? | select(type == "object")
      | select(.host=="soleur-inngest" and .host_name=="soleur-inngest-prd")
      | select(.SYSLOG_IDENTIFIER=="inngest-server-probe")
      | .message | select(type == "string" and startswith("SOLEUR_INNGEST_SERVER_PROBE "))'
```

Select by emitter as well as host. The inngest event log on this host (`SYSLOG_IDENTIFIER=doppler`)
quotes probe lines from GitHub issue webhooks, so a host-only filter can return a quoted line as the
newest row (#8846; it filed false P1s #8833/#8834).

`server_active=inactive` together with `cutover_flag=rollback` or `cutover_flag=rolled-back` means
the host was **told to stop and obeyed**: `inngest-cutover-flip.sh`'s `rollback` arm calls
`stop_server`, writes the terminal `rolled-back`, and then emits `noop-rolled-back` — on every
30s tick pre-#7696, throttled to once per 300s since. The host is not broken and there is nothing
to repair on it.

**`inactive` is not `failed`.** That distinction is the whole diagnosis. A crash or a restart loop
leaves the unit `failed` and the `boot_id` churning; a deliberate stop leaves it `inactive` on an
unchanged `boot_id`. Measured 2026-08-25: 5.4 days of `server_active=inactive http_code=000
bind=[] priv8288=000` on one unchanged `boot_id`, with the flip guard's ALLOW arm logged twice at
boot — the unit started, and the FSM subsequently stopped it.

**Do not** read `bind=[]` / `priv8288=000` as a bind or firewall fault in this state; they are
consequences of the stop. **Do not** dispatch a restart: `restart-inngest-server.yml` is LB-routed
to the *web* host and cannot reach 10.0.1.40. **Do not** dispatch a host replace to "clear" it —
the flag lives in Doppler and survives, so the replaced host reads it at boot and stops again,
while the standing diagnostic evidence is destroyed.

**The only thing that releases the brake is a cutover window** (historically `op=arm` and its gate sequence). `op=arm` was retired on 2026-11-05 (#9927 item 8), so releasing a standing brake now needs a reviewed re-introduction of the verb; see [§ Retired cutover verbs](#retired-cutover-verbs-and-the-re-cutover--second-flushall-path-9927-item-8).

**But "the brake is on" is NOT "nothing is broken" — correct an earlier reading here.** This entry
originally said "while the brake stands there is no outage". That is HALF true and the false half
matters:

| Path | State | Evidence |
|---|---|---|
| Scheduled crons | **healthy** | web-1's co-located scheduler; ~14 `inngest/scheduled.timer` rows/hour |
| App-originated `inngest.send()` | **FAILING CONTINUOUSLY** | ~621 `ECONNREFUSED 10.0.1.40:8288` rows/hour (~14,900/day), measured 2026-08-25 |

`INNGEST_BASE_URL=http://10.0.1.40:8288` is baked unconditionally into the web-platform container
(`ci-deploy.sh`, `cloud-init.yml`) and `server/inngest/client.ts` passes it through as `baseUrl`
with **no fallback**. So every app-originated event send is addressed to the stopped host.
`server/inngest/send-with-retry.ts` retries transient failures — against a host that is
deliberately stopped, every retry also fails, and the event is dropped once retries exhaust.

So the accurate statement is: **crons fire, events do not.** A reader who takes "no outage" at face
value will under-prioritise this, which is exactly what happened for 5.4 days — the cron half stayed
green and nothing read the half that was not.

The `*/15` dedicated-host arm on `scheduled-inngest-health.yml` now surfaces the host state
(`[ci/inngest-dedicated-host]`, verdict `stopped-by-brake`, no restart dispatched). It reports the
HOST, not the dispatch failure; the dispatch failure is tracked separately.

The arm's verdicts (`scripts/inngest-dedicated-host-classify.sh`), none of which dispatches a restart.
To grade one row by hand, run the classifier directly:
`bash scripts/inngest-dedicated-host-classify.sh <rows> <server_active> <http_code> <cutover_flag> [seen|none|unread]`
(the optional 5th argument is the guard evidence; with fewer than four arguments it prints usage and exits 2).
The workflow derives that evidence only on an `activating` + `done` row, from one read:
`bash scripts/betterstack-query.sh --since 30m --grep inngest-server-flip-guard --limit 500`, keeping
the rows that `bs_emitter_marker_row("inngest-server-flip-guard"; "BLOCK:")` or `…; "ALLOW:")`
selects (`scripts/lib/bs-emitter-row.sh`) whose `host` is `soleur-inngest` and `host_name` is
`soleur-inngest-prd`. `seen` means the newest such row is the `BLOCK:` carrying `no done-owner marker`;
`none` means the read worked and it is not (or there is no such row); `unread` means the lib, the read
or the selector failed.

- `healthy`: `server_active=active` and `http_code=200`. Closes the dedicated-host issues.
- `stopped-by-brake`: not serving, and `cutover_flag` is `rollback` or `rolled-back`. No issue is
  filed — but it closes an open "Dedicated inngest host is not serving" issue, because the brake now
  explains the stop and that issue's recovery advice no longer applies. An issue that reports
  `probe-unavailable` closes too, with a comment saying the probe reads again: a brake verdict needs
  readable probe rows.
  If the host leaves the brake for a not-healthy verdict within 24 hours, the filer reopens the
  closed issue instead of filing a new one. The reopen covers any "completed" close of the workflow's
  own issue within 24 hours (the brake, `healthy`, or a manual close as completed). A "not planned"
  close is never reopened: the next not-healthy run files a new issue, on purpose — a new outage gets
  a new thread.
- `awaiting-resume` (#13534): `server_active=activating`, `cutover_flag=done`, **and** the newest
  `inngest-server-flip-guard` row for this host within 30 minutes (host and `host_name` both
  matched, emitter-anchored) is the done-owner `BLOCK`. That is the inherited-`done` state
  ([§ Inherited `done`](#inherited-done-after-a-host-replace-7228)). It files the same p1 issue as
  `not-serving`, with the recovery in its detail. The evidence must be the **newest** guard row: a
  newer `ALLOW` means a resume was already approved, and `op=resume` writes `flushed`, so it is
  never recommended without that proof.
- `not-serving`: not serving, and neither the flag nor the guard evidence explains it. The detail
  still says UNEXPLAINED; on an `activating` + `done` row it adds
  `(inherited-done check: owner_evidence=none|unread)` — `none` means the guard read worked and
  either its newest row was not the done-owner `BLOCK` or there was **no guard row at all** within
  the 30-minute window (the guard is not running, or its rows are not shipped to Better Stack);
  `unread` means the read or its selector failed (a `::warning::#13534` in the run log names why).
- `probe-unavailable`: no probe row in the window, or the read failed. Never read as healthy.

The "Dedicated-host probe consumer is broken" issue (the arm itself crashed) closes on the next run
whose dedicated-host step succeeds, whatever its verdict.

## Heartbeat-miss triage

BetterStack emails `ops@jikigai.com` when the heartbeat is silent past the 30-second grace period. Triage:

1. **Confirm the alert is real** — `curl https://uptime.betterstack.com/api/v2/heartbeats/460830 -H "Authorization: Bearer $(doppler secrets get BETTERSTACK_API_TOKEN -p soleur -c prd_terraform --plain)" | jq '.data.attributes.status'` should return `"paused"` (planned) or `"down"` (alert state).
2. **Check the service** — [§ Reading host state without SSH](#reading-host-state-without-ssh), then read
   `.services.inngest_server` and `.services.inngest_heartbeat_timer`.
   - Both inactive → the bootstrap never completed. Re-fire the deploy webhook.
   - `inngest-server` active, `inngest-heartbeat.timer` inactive → **dispatch
     `deploy-inngest-image.yml`** (i.e. a `deploy inngest`, NOT a web-platform release).
     `inngest-bootstrap.sh:889` runs `systemctl enable --now inngest-heartbeat.timer`, and that
     bootstrap runs only from ci-deploy.sh's `inngest)` arm — the `web-platform)` arm returns
     before reaching it, so a web release does not re-assert the timer. There is deliberately no
     dedicated timer-restart verb: `ci-deploy.sh` accepts `deploy|restart|quiesce|enable`, and
     `restart` is scoped to component `inngest` (which restarts inngest-server, not the timer).
     Adding a timer verb would widen the root-run allowlisted surface for a case a deploy
     already covers.
   - Both active → read `.services.inngest_heartbeat_journal_tail` from the *same* payload
     (#6536 gave the unit `SyslogIdentifier=inngest-heartbeat` precisely so this tail exists).
     Typical failure: missing `INNGEST_HEARTBEAT_URL` in Doppler prd, or Doppler CLI auth on the
     host expired — both visible in that tail. A present-but-malformed URL is refused by the shape
     guard and the unit exits 0 (it does NOT show as failed): look for an hourly-limited
     `SOLEUR_CREDENTIAL_REFUSED script=inngest-heartbeat reason=…` row over at least 70 minutes
     (ADR-280, PR C follow-ups), and fix the Doppler value rather than reverting the guard.
3. **Confirm the URL is fresh:**

   ```
   terraform -chdir=apps/web-platform/infra output -raw inngest_heartbeat_url
   ```

   should match what `doppler secrets get INNGEST_HEARTBEAT_URL -p soleur -c prd --plain` returns.

## Session-pool pressure / exhaustion (`[ci/inngest-pool]`) — #5562

The external watchdog (`.github/workflows/scheduled-inngest-health.yml`) runs a
pool-utilization probe every 15 min: it reads `pg_stat_activity` on the dedicated
inngest Supabase project (ref `pigsfuxruiopinouvjwy`) via the Management API and
files a `[ci/inngest-pool]` issue + Sentry `error` when **inngest-attributable**
client connections cross ~80% of inngest's worst-case TOTAL footprint
(`INNGEST_CLIENT_CAP` = P × per-pool cap 5 ≤ 20; #6258, ADR-105)
— `pool_pressure`, the leading indicator — or `EMAXCONNSESSION` fires (`pool_exhausted`,
the cliff). It counts ONLY inngest's own connections (role `postgres`, minus the
pooler's Supavisor warm connections + the probe), NOT total `pg_stat_activity` (which
is dominated by Supabase infra baseline and false-fires — #5563). These modes are
**excluded from the auto-restart gate** — a restart re-opens all of inngest's
pooler connections at once and DEEPENS exhaustion (#5558). **Do NOT restart
inngest-server for a `[ci/inngest-pool]` alert.** Triage (no-SSH first):

1. **Read the alert** (no SSH) — `gh issue view "$(gh issue list --state open --search 'in:title \"[ci/inngest-pool]\"' --json number --jq '.[0].number')" --comments`. The body carries the inngest-attributable connection count vs the client cap; the full per-backend breakdown is in the run log (`Inngest client backends: …`).
2. **Re-read the live pool** (no SSH, read-only) — confirm via the same filtered query the probe uses (per-backend breakdown; inngest = role `postgres` minus Supavisor + the probe):

   ```
   SUPA=$(doppler secrets get SUPABASE_ACCESS_TOKEN -p soleur -c prd --plain)
   curl -s --max-time 15 -X POST \
     https://api.supabase.com/v1/projects/pigsfuxruiopinouvjwy/database/query \
     -H "Authorization: Bearer $SUPA" -H 'Content-Type: application/json' \
     -d '{"query":"select coalesce(application_name,'\''(none)'\'') as app, usename, state, count(*)::int as n from pg_stat_activity where backend_type = '\''client backend'\'' and query not ilike '\''%pg_stat_activity%'\'' group by 1,2,3 order by 4 desc"}' | jq .
   ```

3. **Clear stale sessions** (no SSH, read-only client cap is the real fix) — if `idle` / `idle in transaction` sessions are climbing, terminate them via the same `/database/query` path (still no host login):

   ```
   curl -s --max-time 15 -X POST \
     https://api.supabase.com/v1/projects/pigsfuxruiopinouvjwy/database/query \
     -H "Authorization: Bearer $SUPA" -H 'Content-Type: application/json' \
     -d '{"query":"select pg_terminate_backend(pid) from pg_stat_activity where state = '\''idle'\'' and state_change < now() - interval '\''10 minutes'\''"}'
   ```

   The durable fix (#6258, ADR-105): inngest-server runs `--postgres-max-open-conns 5 --postgres-max-idle-conns 2 --postgres-conn-max-idle-time 1` (idle-time in MINUTES). `--postgres-max-open-conns` is PER-POOL, not total — inngest opens ~P separate Postgres pools (queue/state/history/api), so worst-case total = P × 5 ≤ 20; the idle-conns cap + 1-min idle drain release pinned Supavisor sessions so cutover-probe scans cannot ratchet the pool. The probe's leading indicator tracks this worst-case total (`INNGEST_CLIENT_CAP=20` in the workflow), not the pooler `default_pool_size` — so a `pool_pressure` alert means inngest's OWN connections approach the total ceiling (a stuck/looping function holding pooled connections, or more pools than expected). `default_pool_size` stays 30 — the #5562 30→15 revert is SUPERSEDED (its premise was falsified by the per-pool model; a 15-slot upstream would worsen exhaustion; see `apps/web-platform/infra/inngest.tf` + `decision-challenges.md`).
4. **`pool_probe_unavailable`** (401/403/non-JSON) is a *soft* mode — the probe itself is degraded, not the pool. Check the printed response body in the run log; a Supabase Management-API 401 is often a validation/scope signal, not pure auth (verify the PAT in Doppler `prd` and the `SUPABASE_ACCESS_TOKEN` GH secret).

### Cutover pre-flight-hang triage (`op=inventory` / `op=verify` `HTTP 000`) — #6258, ADR-106

An `op=inventory` / `op=verify` hook that returns **`HTTP 000` (empty body)** is a pre-flight scan
that ran past its budget — a distinct failure from the `[ci/inngest-pool]` `EMAXCONNSESSION` (500)
two-writer topology above. Since ADR-106 the scans are bounded (wall-clock deadline + page ceiling)
and **abandon-safe** (on timeout they emit a LOUD marker and `exit 1`, releasing the pool instead of
orphaning the scan). Triage off-box (no SSH):

1. **Query the in-surface marker** (the pre-flight path is now observable):

   ```
   scripts/betterstack-query.sh --grep 'SOLEUR_INNGEST_PREFLIGHT' --since 1h
   ```

   Read the discriminator fields on the `START` / `TIMEOUT` line for the run:
   - **No `SOLEUR_INNGEST_PREFLIGHT_START` for the run** → transport/host-down (the hook never
     executed) — check the Cloudflare tunnel + `webhook.service`, not the scan.
   - `TIMEOUT reason=deadline` with a progressing `pages=N`, `last_curl_exit=0` → the scan could
     not exhaust its window. **The deadline is NOT the lever (#6178).** The SUM bound
     `DEADLINE + PAGE_MIN ≤ outer_curl` caps `PREFLIGHT_DEADLINE_S` at 112 s, buying ~14 pages —
     against a 200-day window that needs ~1,456. Eleven op=verify dispatches emitted exactly this
     marker and none produced a verdict. Narrow the **window** (`CUTOVER_ANCHOR_FROM`) or scope the
     **population** (`CUTOVER_DOUBLEFIRE_FUNCTION_IDS`); see § Scan window + trust anchor below.
     *(This bullet previously advised enlarging the in-script deadline and explicitly forbade
     narrowing — the inverse of the correct action. Measurement retired it: ~728 runs/day.)*
   - `TIMEOUT reason=window_too_wide` → the page-1 feasibility gate refused the scan in ~2 s
     because the server's own `totalCount` exceeds what the budget can read. The message carries a
     **computed** latest-viable anchor; set `CUTOVER_ANCHOR_FROM` to it and re-dispatch. Narrowing
     yields a **window-limited** verdict, so prefer scoping the population when the full
     coexistence window must be covered.
   - `TIMEOUT` with `last_curl_exit=28` / `pages_timed_out>0` → a **pool-pressure STALL** (the
     `HTTP 000` shape), NOT a slow scan — triage as `[ci/inngest-pool]` above (the durable fix is
     #6178, gated by #6230). `reason=gql_error` with `last_curl_exit=28` is the same stall surfacing
     via the `.data` guard.
2. **A fast LOUD error ≠ a hang.** Since ADR-106 the correct behaviour on an over-budget scan is a
   quick `exit 1` → webhook **non-200** with a `SOLEUR_*_TIMEOUT` cause in the run log's `::error::`.
   That is the fix working (it releases the pool), not a regression — re-run; the bounded transport
   retry (2 attempts) absorbs a transient two-writer 500.
3. **`op=verify` verdict ≠ transport-200.** A green op=verify sub-probe **transport** (no 000/500 on
   registry-probe / doublefire) is the ADR-106 success signal. The op=verify **JOB** still
   legitimately halts at its `registry_empty` precondition on the dark pre-cutover host
   (the `registry_empty` precondition check in the `verify)` arm of `cutover-inngest.yml`) — that is a verdict, not a transport hang, and a green op=verify
   job is a post-#6178 concern. Do NOT read a `registry_empty` halt as a pre-flight hang.
   Two more readings that look like verdicts and are not (#8079): a standalone `op=registry-probe`
   run that exits **0 without a `registry_empty=` line** printed a HOST-STATE VERDICT — the host was
   dark and graded from its own rows; the registry was never read, and the run's own `::warning::`
   says so. And a red `restart-inngest-server` run is a statement about the **restart workflow**,
   not about this host — it shows `cancelled` when displaced from the shared `deploy-inngest-restart`
   group's queue, and red on its own gate or on the web unit, none of which the dedicated host's rows
   would show.

### Inspecting inngest-server's connection log

Only after the three steps above fail to resolve the pressure, inspect inngest-server's own
connection count — via [§ Reading host state without SSH](#reading-host-state-without-ssh):

```
jq -r '.services.inngest_journal_tail' /tmp/ds.json | tr '|' '\n' | grep -iE 'conn|pool|EMAXCONN'
```

The tail is `|`-folded in the payload, hence the `tr`. A host-level restart is the WRONG lever
here (it worsens `EMAXCONNSESSION`); this step is log inspection only, not remediation.

## How the external watchdogs are triggered (#8495, ADR-248)

`scheduled-inngest-health.yml` (every 15 min), `scheduled-zot-restart-loop.yml` (hourly) and
`scheduled-inngest-probe-heartbeat.yml` (every 15 min, #9703; see
[§ Arming the probe heartbeat](#arming-the-probe-heartbeat-9703)) and `scheduled-deadman-heartbeat-feeder.yml`
(hourly, #11631; feeds the `soleur-luks-monitor-host-timer-prd` and `soleur-claude-cost-capture-prd` dead-man
heartbeats, see [`workspaces-luks-cutover-6604.md`](./workspaces-luks-cutover-6604.md#host-timer-liveness-alert-8706))
are started by `workflow_dispatch` from the **watchdog dispatch clock** inside the web-platform
server (`apps/web-platform/server/watchdog-dispatch-clock.ts`), on every deployed web host. Their
`schedule:` crons are only the fallback: GitHub delivered them once every 2–7 h. The clock is
not an Inngest function because it watches Inngest. The run is created within seconds of the
dispatch, but its job then waits in the org runner queue (median ~30 s, p90 ~20 min), so the
Sentry monitors (`scheduled-inngest-health` margin 50, `scheduled-zot-restart-loop` margin 60,
`scheduled-inngest-probe-heartbeat` margin 60, `scheduled-deadman-heartbeat-feeder` per
`cron-monitors.tf`) are sized for that queue. A real outage still pages as soon as a run executes.

1. **Is it running?** Each web host logs one `armed` row at boot and about five tick rows an
   hour. Vector adds the host name (`soleur-web-platform` = web-1, `soleur-web-2`) outside the
   marker; the marker itself carries the Hetzner `host_id`:

   ```bash
   doppler run -p soleur -c prd_terraform -- \
     bash scripts/betterstack-query.sh --since 2h --grep SOLEUR_WATCHDOG_DISPATCH \
     | jq -R -r 'fromjson? | .raw | fromjson? | .host_name as $h | .message
         | select(type == "object" and .SOLEUR_WATCHDOG_DISPATCH == true)
         | [$h, .host_id, .workflow, .slot, .outcome, (.op // ""), (.reason // "")] | @tsv'
   ```

   Expect rows from both host names. The run cadence itself is public (`-a` also lists a
   disabled workflow):

   ```bash
   gh run list -a --workflow scheduled-inngest-health.yml --limit 20 --json createdAt,event \
     | jq -r '.[] | "\(.createdAt) \(.event)"'
   ```

   Healthy is one `workflow_dispatch` run per 15-min slot, occasionally two (a host collision
   or a late `schedule` fallback run). A `disarmed` row, or a Sentry event with
   `feature=watchdog-dispatch-clock op=arm`, means `SOLEUR_HOST_ID` was empty at boot.
2. **How do I run it now?** `gh workflow run scheduled-inngest-health.yml` (or the zot file);
   neither takes inputs. A manual run created inside the current slot makes the clock skip
   that slot (its skip row shows `run_event=workflow_dispatch`, like a run from the other
   host). To tell who started a run:
   `gh api repos/jikig-ai/soleur/actions/runs/<run_id> --jq .triggering_actor.login` (the
   clock's runs show the GitHub App's bot login).
3. **How do I stop it?** `gh workflow disable scheduled-inngest-health.yml` (or the zot file)
   stops both the clock's dispatches and the fallback cron. There is no way to pause only the
   clock while keeping the fallback (a kill-switch flag was considered and declined in the
   #8495 plan); reverting the PR removes the clock. While a workflow is disabled, expect one
   Sentry event per host per slot (`feature=watchdog-dispatch-clock op=dispatch`, tags
   `workflow`, `status=422`; about 8 an hour for inngest-health), grouped into one issue. If
   you revert the PR, also restore the pre-#8495 monitor margins (inngest 15, zot 120), or both
   page as missed on GitHub's slower cadence.
4. **How do I add or remove a table row?** Edit `WATCHDOG_DISPATCH_TABLE`
   (`apps/web-platform/server/watchdog-dispatch-table.ts`) with a non-empty `eligibility`
   argument (ADR-248: the job must watch the scheduling substrate or what it depends on;
   anything else belongs on the Inngest dispatch pattern). The workflow needs
   `workflow_dispatch:` + its fallback `schedule:` and no other trigger, a `concurrency`
   group with `cancel-in-progress: false`, and must tolerate a repeat run in one slot. Budget
   the monitor margin in `apps/web-platform/infra/sentry/cron-monitors.tf` as clock delay
   (the worst-case retry path: jitter + each attempt's poll and tick deadline + the backoffs
   between attempts, `CLOCK_DELAY_MINUTES`) + queue allowance
   (`QUEUE_ALLOWANCE_MINUTES`) + max runtime, at most `MAX_MARGIN_MINUTES` — the constants and
   the check live in `sentry-monitor-iac-parity.test.ts`. Update the expected slug set there
   and the `api -> github` watchdog edge and the `github -> sentry` workflow list in
   `model.c4`. The hourly `scheduled-deadman-heartbeat-feeder.yml` row (#11631) adds 24 runs a day (up to 48
   ticks: both hosts tick each slot and the second is skipped as a duplicate) and puts all five rows due in the
   `:00` slot on both hosts at once (up to 10 simultaneous ticks, each minting a token); budget that when adding
   a sixth row. The feeder survives a total web-1 loss only while two web hosts exist (the `var.web_hosts`
   reversal trigger in ADR-248). After the deploy, each host logs a new `armed` row and a tick row for the new
   workflow within one interval.
5. **Which host sent a run?** Match the run's `created_at` to a `dispatched` row's `slot` and
   `host_name` (query in step 1); a skipped tick names the run that already covered the slot
   (`run_id`, `run_event`). A dispatched run with no matching marker came from the canary
   container, whose logs are not shipped.

`ci-deploy.sh`'s note that "the canary fires no crons" is no longer strictly true: the canary
carries a clock for its few minutes of life, and the slot-scoped read keeps it from
double-dispatching.

## External watchdog: functions-query degraded + restart `lock_contention` — #6407

Two soft/benign states the external inngest health watchdog handles WITHOUT paging or
churning a restart. Both are no-SSH — read Better Stack + the GitHub issue, never the host.

### `[ci/inngest-functions-degraded]` — `/v0/gql functions` transiently degraded (SOFT, NO restart)

**What it means.** The watchdog's cheap `/v0/gql functions` liveness read transiently failed
(a curl transport blip → the `__FETCH_FAILED__` envelope), but the on-host probe corroborated
the SAME loopback server's `/health` and got **HTTP 200** — inngest-server is UP and processing
events; only the functions read blipped. The classifier maps this to the soft mode
`functions_query_degraded`: **NO restart is dispatched, NO `[ci/inngest-down]` P1 is filed, and
the Sentry heartbeat stays `ok`** (no page). This is the #6407 false-positive class (the FATAL
sentinel used to fire `inngest_down` → restart even though inngest was healthy).

**Expected resolution.** Self-heals on the next `*/15` tick (the issue auto-closes on recovery).

**Persistence-escalation ceiling.** If the degraded state PERSISTS for ≥ ~45 min (3 `*/15`
cycles — the `/health`-ok-but-functions-permanently-wedged residual), the watchdog reclassifies
the verdict to `inngest_down`: it dispatches a restart AND flips the heartbeat to `error` (page).
First occurrence is soft; a sustained one is never masked forever.

**How to see it (no-SSH).** Query Better Stack for the verdict marker (tag `inngest-inventory`):

```
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 2h --grep SOLEUR_INNGEST_LIVENESS_VERDICT
```

A `mode=degraded health_code=200` line confirms inngest is serving (soft); a `mode=down
health_code=<000|5xx>` line is a genuine down (the classifier routes it to `inngest_down` →
restart). No SSH — the marker rides Vector Source 4 → Better Stack Logs source 2457081. For a
second no-SSH signal, a GET of `https://deploy.soleur.ai/hooks/deploy-status` (HMAC + CF-Access)
shows `services.inngest_server`.

### Restart `reason=lock_contention` is BENIGN (not a restart failure)

When the watchdog dispatches `restart-inngest-server.yml` and the restart's verify poll reads
`reason=lock_contention` for `component=inngest`, it means **another deploy/restart already
holds the `ci-deploy.sh` critical section** (FD-200 `flock -n 200` loser) and will bring inngest
current — benign, not a failure. Per ADR-079 amendment #5960 (applied to the restart poll in
#6407), the poll treats it as NON-TERMINAL: it keeps polling for a fresh `component=inngest`
terminal success, and at budget expiry does a FINAL STATE re-read (`/hooks/deploy-status` for a
fresh inngest success, or `/hooks/inngest-liveness` healthy) before exiting benign — an
unconfirmed state fails loud (`UNVERIFIED`, exit 1). Marker (tag `ci-deploy`):

```
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 2h --grep SOLEUR_INNGEST_RESTART_LOCK_CONTENTION
```

`reason=flush_count_running` is NOT benign in that way: the lock is held by a read-only count of unsaved work (`web-worktree-flush.yml`,
ADR-358), which makes no component current. Nothing was restarted or enabled. Dispatch again when the count on web-1
has ended, which can be later than its GitHub run: `bash scripts/worktree-flush-status.sh` shows its result, or the time by
which the host will have stopped it. `op=rollback` reads web-1's deploy status before it stops the dedicated scheduler and refuses while that
reports a run. The status can hide a run (ADR-358, Consequences); the re-enable is then refused, and the workflow says what still runs.

### Web scheduler QUIESCED — expected after cutover (NO restart) — #8077

The web liveness probe grades the web-1 unit with a tri-state (shape + on-host marker; rationale:
ADR-100, amendment 2026-09-14). Each state has one watchdog outcome.

**`QUIESCED` — a deliberate `op=quiesce-web`.** The probe answers
`inngest-inventory: QUIESCED host_id=… unit=… enabled=disabled quiesced_since=<epoch> capture=<present|consumed|absent> rebooted_since_quiesce=<bool> — …`,
the classifier maps it to `inngest_quiesced`, and the run log prints:

```text
::notice::expected after cutover: web scheduler QUIESCED …
```

It records **no failure** while the grace below has not run out: no restart, no
`[ci/inngest-down]`, the pool probe still runs, and the healthy auto-close still closes a
`[ci/inngest-down]` left open from before the quiesce. After the cutover the web unit stays
quiesced for good, so this notice repeats every `*/15` tick.

**`DISABLED_UNATTRIBUTED` — stopped and disabled, but not by `op=quiesce-web`.** The probe answers
`inngest-inventory: DISABLED_UNATTRIBUTED host_id=… unit=… enabled=disabled — …; dispatch op=rollback`
(journald `SOLEUR_INNGEST_LIVENESS_VERDICT mode=disabled_unattributed`). The shape holds but the
marker `/var/lib/inngest/quiesced-by-op` is missing, unparseable, or voided (the unit started after
the marker's `epoch`). Typical causes: a failed `systemctl enable` inside `inngest-bootstrap.sh`, or
a manual disable. The watchdog records failure `inngest_disabled_unattributed`: Sentry `error`
check-in and a `[ci/inngest-disabled-unattributed]` issue. It does **not** dispatch a restart — the
start paths refuse this shape on purpose. Remedy: `gh workflow run cutover-inngest.yml --field op=rollback`
(then approve the `inngest-cutover` gate), which re-enables and starts the unit. If a cutover is
in progress, follow with a fresh `op=quiesce-web`.

**No live scheduler — `[ci/inngest-no-live-scheduler]`.** A quiesced web scheduler is only safe
while the dedicated host serves. The workflow's `nolive` step raises the alarm when the web arm
reported `quiesced_since`, the dedicated-host verdict is anything but `healthy` (empty,
`probe-unavailable` and `stopped-by-brake` all count), and the quiesce is older than
`INNGEST_QUIESCE_GRACE_MIN` (60 minutes; an unparseable `quiesced_since` alarms at once). On alarm
the run prints `::error::`, files or comments `[ci/inngest-no-live-scheduler]` (label
`action-required`), and the Sentry check-in is `error`; the issue closes on the first tick without
the alarm. Nothing is scheduling crons or reminders for any user while it is open. Remedy: finish the
window (2.4 merged and redeployed, `op=arm` confirmed `done`; `op=arm` is retired since #9927 item 8, so on a host that is not already `done` this needs the reviewed re-introduction in [§ Retired cutover verbs](#retired-cutover-verbs-and-the-re-cutover--second-flushall-path-9927-item-8)) if the dedicated host is coming up;
otherwise dispatch `op=rollback` to bring the web scheduler back. When the dedicated verdict is
`awaiting-resume`, the remedy is `op=resume` instead (approve the waiting run, or dispatch it; the
`[ci/inngest-dedicated-host]` issue names which, and the environment approval is owner-only), and the
alarm and the issue body say so rather than offering `op=rollback`. When it is `stopped-by-brake`, the brake
files no not-serving issue and closes any open one, so the remedy names #7674 and the cutover window instead.
An open issue's body is refreshed on every alarming run, so its remedy stays current.

**One false `[ci/inngest-down]` per window is expected.** The stop can take up to
`TimeoutStopSec=180`. A tick that lands inside it reads the unit mid-stop, before the shape
exists, and produces one `[ci/inngest-down]`, one Sentry `error` check-in and one restart dispatch
that the handler refuses (or that loses the flock as the benign `lock_contention`). The next tick
reads QUIESCED and the healthy auto-close closes the issue. Nothing to do — but see the concurrency
note below.

**Concurrency: a watchdog restart can cancel a queued cutover op.** `restart-inngest-server.yml`,
`cutover-inngest.yml` and `deploy-inngest-image.yml` all run in concurrency group
`deploy-inngest-restart` (`cancel-in-progress: false`). GitHub keeps one running and one pending run
per group, and a newly queued run replaces the pending one. So a restart dispatched by the watchdog
while one op runs and a second op is already pending cancels the pending op. Dispatch cutover ops
one at a time, and if one shows `cancelled`, re-dispatch it:

```bash
gh run list --workflow cutover-inngest.yml --limit 5 --json databaseId,status,conclusion,createdAt
gh run list --workflow restart-inngest-server.yml --limit 5 --json databaseId,status,conclusion,createdAt
```

**What pages for the dedicated scheduler.** The dedicated-host arm files
`[ci/inngest-dedicated-host]`, and the no-live-scheduler alarm above covers a quiesced web unit with
no healthy dedicated host. A dead dedicated scheduler is also paged by the ADR-117 Better Stack
consumer heartbeat (`inngest_consumer`, Terraform name `soleur-inngest-consumer-prd`, fed from web-1
against `10.0.1.40:8288`). Its row in `plugins/soleur/lib/heartbeat-manifest.ts` no longer carries
`arming_pending` (observed `up` on 2026-09-15 per that row's comment; #7462 closed 2026-08-20), but
read its live state before relying on it — `up` is armed, `paused` is not:

```bash
curl -fsS -H "Authorization: Bearer $(doppler secrets get BETTERSTACK_API_TOKEN -p soleur -c prd_terraform --plain)" \
  'https://uptime.betterstack.com/api/v2/heartbeats?per_page=250' \
  | jq '.data[] | select(.attributes.name == "soleur-inngest-consumer-prd") | {id, status: .attributes.status, paused: .attributes.paused}'
```

**Onset audit for a false suppression.** A crashed or bootstrap-disabled unit has no marker, so it
reads `DISABLED_UNATTRIBUTED`, not QUIESCED. The remaining hole is a marker that did not come from
the handler. Audit the ONSET, not the steady state (post-cutover QUIESCED rows go on for good): the
first `mode=quiesced` row after the last non-quiesced verdict on web-1 must come after a
`SUCCESS: quiesce inngest` (tag `ci-deploy`) on web-1. Rows are isolated by `SYSLOG_IDENTIFIER` and
`host_name` from the decoded `raw` column, per the `scripts/betterstack-query.sh` header:

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 30d --limit 10000 \
  --grep 'SOLEUR_INNGEST_LIVENESS_VERDICT' --grep 'mode=liveness_only' --grep 'SUCCESS: quiesce inngest' \
  | jq -r '.raw | fromjson? | select(.host_name == "soleur-web-platform")
      | select(.SYSLOG_IDENTIFIER == "inngest-inventory" or .SYSLOG_IDENTIFIER == "ci-deploy")
      | "\(.SYSLOG_IDENTIFIER) \(.message)"' \
  | awk '$1 == "ci-deploy" && /SUCCESS: quiesce inngest/ { q = 1; next }
         $1 == "inngest-inventory" && /mode=quiesced/ { if (!o) { o = 1; print (q ? "OK: onset follows SUCCESS: quiesce inngest" : "SUSPECT: onset has no SUCCESS: quiesce inngest before it") }; next }
         $1 == "inngest-inventory" { q = 0; o = 0 }
         END { if (!o) print "no quiesced onset in the window (widen --since if the unit reads QUIESCED)" }'
```

Read the last `OK`/`SUSPECT` line. On `SUSPECT`, treat the QUIESCED notice as untrusted: dispatch
`op=rollback` if the web scheduler is meant to serve, and find what wrote the marker.

## Link TLS (#10136)

Status: **adopting** ([ADR-294](../architecture/decisions/ADR-294-inngest-link-tls-terminator-and-flagged-flip.md)). Everything below is
**inert at merge**: the resolver's default is still `http://10.0.1.40:8288`, nothing reads the new secrets until the host is replaced,
and the flag does not exist until the owner-gated flip. This section covers **leg 1 only** (the web app's sends and reads to the
scheduler on `:8288`). The `sdk_url` poll (#10538: declared as the public serve URL by remedy (c), live only after the owner's `inngest-host-replace`, see
[Public sdk_url poll (#10538 remedy (c))](#public-sdk_url-poll-10538-remedy-c)) and the Cloudflare step-call leg (#10479) are not fixed
here, and #10136 stays open. **No step below uses SSH**: every read is the Better Stack query script, a hook, or a workflow run. One failure has no no-SSH remedy at all and is escalated instead of improvised: a non-empty directory or a root-owned `/mnt/data/inngest-link` (see "CA on web hosts", #10557).

### What the pieces are

| Piece | Where | Notes |
|---|---|---|
| TLS listener | `soleur-inngest-tls.service` on the Inngest host (stunnel4) | `10.0.1.40:8443` forwards to `127.0.0.1:8288`; TLS 1.2 or higher. `inngest-server` does **not** depend on it, so a dead listener never takes the scheduler down. |
| Certificate | `apps/web-platform/infra/inngest-tls.tf` | One Terraform cert (ECDSA P-256, 10 years, `CA:FALSE`, SAN `IP:10.0.1.40` only, `prevent_destroy`) feeds three Doppler copies: `INNGEST_TLS_KEY` and `INNGEST_TLS_CERT` in `soleur-inngest/prd`, `INNGEST_TLS_CA` (base64) in `soleur/prd`. |
| CA on web hosts | `/mnt/data/inngest-link/inngest-ca.pem` (bind-mounted read-only at `/etc/soleur/inngest-ca.pem` in the container, with `NODE_EXTRA_CA_CERTS`). The same directory holds `inngest-link.env` (read by the probes) and `last-scheme` (the downgrade memory). | **Only an https resolution touches the CA.** With the flag absent or a lapsed lease, `ci-deploy.sh` never reads `INNGEST_TLS_CA`, never validates it and never installs it: it only makes the bind source an empty placeholder file (created if missing; an empty directory docker left at the path, or a symlink, is replaced at once; an already-empty file is left; a **non-empty** regular file, the pinned CA of an earlier https deploy, is **not touched at resolve time**, because the previous https container stays live through the canary and the cron drain and a restart of it re-mounts the path. The reset to an empty placeholder is staged for a verified scope and done atomically (new inode) only **after the new production container started**, so an aborted deploy leaves the pinned CA in place; the new http container keeps the stale bytes it already mounted and every later container start mounts the empty file. A scope-unverified run never resets), so a bad or substituted `INNGEST_TLS_CA` cannot fail a flag-off deploy. With https (`pending:` or `1`) the CA is read from the deploy's env snapshot, else from Doppler (three tries), then validated (at most 4 KiB, no private key, exactly one CERTIFICATE block, parses, not expired, rejects `CA:TRUE` and a `Certificate Sign` key usage), then proven by the host-side `curl --cacert <candidate>` self-gate against the live listener, and only then installed with `mv -fT`. A failed gate leaves the previous file in place. `NODE_TLS_REJECT_UNAUTHORIZED` is pinned **absent** everywhere. `/mnt/data` is in the webhook unit's `ReadWritePaths` and deploy-owned; `ci-deploy.sh` creates `/mnt/data/inngest-link` (and cloud-init does on a fresh host). Install failures are distinguished: `ca_unwritable` (warning, flag **off**: the placeholder could not be created, the deploy continues), `ca_reset_failed` (warning, flag **off**, after the new container started: the stale pinned CA could not be reset; not a deploy failure, no alert routes it, #10556) and `write_failed` (error, https: the deploy fails and the old container keeps serving). An **empty directory** at the CA path heals itself on the next deploy (the installer removes it first). A failed reset of the stale pinned CA surfaces as `ca_reset_failed`, not as a failed deploy. A **non-empty** directory, or a path the deploy user cannot write, has **no no-SSH remedy** (tracked as #10557): no hook or workflow in this repository repairs files under `/mnt/data/inngest-link`, and the event carries only `dir=` or `file=`, not the cause. Do not improvise; stop and hand it to the owner (SSH on the host is a last resort and the owner's decision, `hr-no-ssh-fallback-in-runbooks`). |
| Flag | Doppler `soleur/prd` `INNGEST_LINK_TLS` | Terraform-managed (`doppler_secret.inngest_link_tls`, count-gated, absent by default). Absent = legacy http. `1` = https, fail-closed. `pending:<epoch>` = https inside a 30-minute lease, then http. Any other value fails the deploy. |
| Resolver | `resolve_inngest_link` in `ci-deploy.sh` | The single place the scheme is chosen. Writes `/mnt/data/inngest-link/inngest-link.env` for the probes. |
| Flip workflow | `.github/workflows/inngest-link-flip.yml` | Dispatch-only; `action=flip` or `action=off`. |
| Counters | nft `legacy_8288` and `tls_8443` in `table inet soleur_inngest` | `legacy_8288` counts packets on the plaintext listener (cumulative since boot, legitimately non-zero before the flip); `tls_8443` is the positive control. **Never restart or re-run `inngest-nftables.service` on the Inngest host**: its loader is not idempotent (`nft -f` merges into the existing table, so a second run in one boot duplicates the `8443` accept rules and double-counts both counters, #10545), and a re-run would poison the soak counters. A ruleset change reaches the host only through a replace. |
| Telemetry | stage `tls-health`, every 5 minutes | A **direct phone-home POST** by `inngest-boot-phone-home.sh` to Better Stack source `2457081` (payload `{message, marker, stage, detail, host, dt, shipper}`), independent of the journald-to-Vector shipper; it has no `SYSLOG_IDENTIFIER`. Read it with the Better Stack query script (below). The crit refusal marker `SOLEUR_INNGEST_TLS_REFUSED` is a different path (`logger -p user.crit -t inngest-tls-health`, shipped by Vector Source 2). There is no handshake-failure counter in the row. |
| Soak probe | `scripts/followthroughs/inngest-tls-soak-10136.sh` | Decides the 48 hour soak; anchor markers are read from trusted comments on #10136. |

### The flag and the flip workflow

States of `INNGEST_LINK_TLS`, as read by the resolver from the full-config snapshot (a missing key is authoritative absence).
**Scope guard.** The snapshot's two metadata lines `DOPPLER_PROJECT` and `DOPPLER_CONFIG` must name `soleur` and `prd` when they are
present: a line that is present and wrong (or repeated) always fails the deploy (`inngest_link_scope_mismatch`), so a mis-bound token
can never read "absent". A snapshot that lacks the lines cannot be judged wrong, so: with the flag **set** it fails closed
(`scope_mismatch field=unverified`); with the flag **absent** and a host whose `last-scheme` file says https it also fails closed
(`scope_mismatch field=unverified previous=https`, reason `inngest_link_scope_mismatch`; a real `off` always has a verified scope, so
the recovery is to re-run with a correctly bound token); with the flag absent and no https memory (no file, `http`, or garbage) it
resolves http, logs a `scope_unverified` warning, continues, and records no scheme:

| Value | Resolver output | Notes |
|---|---|---|
| absent | `http://10.0.1.40:8288` | The default and the rollback state. The CA secret is **not** read, validated or installed; a stale pinned CA from an earlier https deploy is reset to an empty placeholder only after the new container started (see "CA on web hosts"). |
| `pending:<epoch>` | `https://10.0.1.40:8443` while `epoch <= now + 31 min` **and** `now < epoch + 30 min` (the lease) | Written by the flip workflow before the canary. A **lapsed** lease (`now >= epoch + 30 min`) resolves http plus a `lease_expired` warning event: a deliberate rollback, not a downgrade. A **future** epoch (`epoch > now + 31 min`, e.g. a skewed or hand-typed value) is *not* a lapse: it fails the deploy with `inngest_link_flag_invalid`. |
| `1` | `https://10.0.1.40:8443`, **fail-closed** | A failed self-gate, an unreadable flag, a failed CA read, or an empty or invalid CA fails the deploy and the old container keeps serving. The resolver never falls back to http with the flag on. |
| anything else | deploy fails | Allowlist is `^(1|pending:[0-9]{1,10})$`. |

**While the flag is on, a broken gate blocks ordinary releases.** That is accepted by design: the alternative is a silent downgrade to
plaintext. The gate is not only the CA: every release, hotfix and web rollback now needs the Inngest host reachable on `:8443` with a
healthy listener (the self-gate makes three attempts), so an Inngest host replace, a stunnel restart or a short network blip refuses
the deploy with `inngest_link_selfgate_failed` and the old container keeps serving. The escape hatch is `action=off` below (it needs
the Tier-B `inngest_link_flag` job to run, see the Rollback section). If a release is refused with an `inngest_link_*`, `inngest_env_scrub_failed`, `canary_inngest_link_failed` or
`canary_inngest_link_inspect_failed` reason, read the event for that reason (next subsection) and either fix the cause or roll back, then redeploy.

**Resolver events.** Every decision is one journald line `INNGEST_LINK: class=<class> level=<level> <detail>` under tag `ci-deploy`,
shipped to Better Stack (Vector Source 4). `warning` and `error` classes are also sent to Sentry (tags `feature=ci-deploy`,
`op=inngest-link`, `classification=<class>`). **No Sentry alert rule routes `op=inngest-link` today** (`grep` over
`apps/web-platform/infra/sentry/` finds none; tracked as #10556), so a Sentry event here notifies nobody: the read below is the detection. The failed
release run's `::error::` / `reason=` line carries only one constant: an `inngest_link_*` reason, `inngest_env_scrub_failed` (the env-file scrub), or
for the canary `canary_inngest_link_inspect_failed` (the `inspect` check) or `canary_inngest_link_failed` (every in-container check); the
discriminating fields are in the event. The one exception to "only one constant" is `inngest_link_selfgate_failed`: the `reason` stays that constant, but the
deploy state also carries `inngest_link_selfgate_phase`, but only the LAST deploy's state and only in the release run's non-zero-exit state dump and `/hooks/deploy-status` (see "Reading `selfgate_failed`" for where that key is and is not printed; for a failed flip the event row is the only record).

```
doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 1h --grep 'INNGEST_LINK: class=' \
  | jq -R -r 'fromjson? | .dt as $t | .raw? | fromjson? | select(.SYSLOG_IDENTIFIER == "ci-deploy") | "\($t) \(.host_name) \(.host) \(.message)"'
```

`host_name` is Vector's label (web-1 `soleur-web-platform`, web-2 `soleur-web-2`; it can be stale on a web-1 row, #6616, so the OS `host`
is printed beside it). `--grep` is an unanchored substring match on the double-encoded `raw` column; the `select` is what isolates the tag.

| `class=` | Level | Meaning and what to do |
|---|---|---|
| `resolved` | info | `state=<http_default\|http_lease_expired\|https_flag\|https_pending> scheme=<http\|https>`: the scheme this host's resolver handed the container. It is written at deploy start, before the canary, the cron drain and the swap, so on its own it proves neither the canary nor the swap; web-2's evidence is this row plus `canary_ok` (see the per-host flip read). |
| `scope_unverified` | warning | The snapshot lacked the `DOPPLER_PROJECT` / `DOPPLER_CONFIG` lines, the flag was absent and the host had no https memory: resolved http, deploy continued, no scheme recorded. Investigate why the snapshot lost its metadata lines before relying on "absent". |
| `scope_mismatch` | error | `field=project\|config` (present and wrong), `field=unverified` (lines absent while the flag is set) or `field=unverified previous=https` (lines absent, flag absent, and this host last ran https). The deploy fails. Fix the token binding and re-run. |
| `snapshot_unreadable` | error | The env snapshot could not be read. The deploy fails. |
| `flag_invalid` | error | `lines=<n>` (the key appears more than once), `len=<n>` (value outside the allowlist) or `pending_epoch=future`. The deploy fails. The value itself is never logged. |
| `lease_expired` | warning | A `pending:` lease lapsed (`age_secs=`): resolved http. Expected when a flip died after `pending`; the revert or `action=off` is the follow-up. |
| `https_to_http` | warning | Emitted at resolve time when this host's `last-scheme` file says its last deploy started https and it now resolves http **with a verified scope**. Expected after an intentional `off` or a lapsed lease; otherwise the flag disappeared (hand delete, Doppler restore) and the fleet is moving to plaintext. It never fails the deploy, and an intentional `off` is a warning event only, not a page. **No alert rule routes it** (#10556), so read it after every `off` and on a routine schedule while the flag is on. `last-scheme` is written only after the **production** `docker run` succeeds, never at resolve time, so a failed flip canary and its revert leave it alone, and a scope-unverified run never records one. |
| `ca_unavailable` | error | https resolved but the CA could not be read from the snapshot or Doppler after three tries. The deploy fails. |
| `ca_invalid` | error | `why=<tool\|decode\|size\|empty\|key\|count\|parse\|expired\|ca\|san\|subject>` names the first failed validator check (`san` = SAN is not exact `IP Address:10.0.1.40`; `subject` = two distinct overlap certs share an identical Subject DN — mint the next cert with a distinct `subject.common_name`). The deploy fails. |
| `selfgate_failed` | error | `rc=<n> http=<ddd\|none> attempts=<n> phase=<token> tcp=<n> tls=<n> verify=<n>`: the last of the host-side `curl --cacert <candidate>` attempts (three by default) and the stage it reached. Never read it from `rc` alone: see "Reading `selfgate_failed`" below for every field and token, a first read per token and the retry rule. The deploy fails with the run-log reason `inngest_link_selfgate_failed` (a constant); the stage is also written to the deploy state as the closed-enum key `inngest_link_selfgate_phase` (same token as `phase=`), which the next deploy on that host erases (for a failed flip, its automatic revert redeploy normally does that about two minutes later; the revert is best-effort, so a given run may leave the key), and only this event adds `rc`, `http`, `attempts`, `tcp`, `tls` and `verify`; the old CA file is untouched. An event without `phase=` is from before the fix: it cannot be decoded further. |
| `write_failed` | error | `file=ca_candidate\|ca\|link_env`: installing under `/mnt/data/inngest-link` failed with https. See "CA on web hosts" for what can and cannot be repaired. |
| `ca_unwritable`, `link_env_unwritable`, `last_scheme_unwritable` | warning | The same directory was not writable on a flag-**off** deploy (the placeholder could not be installed) or for the downgrade memory: the deploy continues. |
| `ca_reset_failed` | warning | Flag-**off** deploy, after the new container started: resetting the stale pinned CA to an empty placeholder failed (`dir=`). The deploy is fine; the pinned CA stays on disk and a later container start would mount it. Same ownership check and the same no-no-SSH-remedy caveat as "CA on web hosts" (#10557). |
| `canary_failed` | error | `check=<inspect\|health\|events\|send\|registry\|negative_control\|no_verdict> cause=<token>`; for `check=inspect` the cause is one of `inspect_failed\|url_count\|url_value\|ca_count\|ca_value`, followed by `url_lines= url_https= ca_lines= ca_ok=` (integers, clamped to 99; the deploy-state reason is `canary_inngest_link_inspect_failed`, every other check keeps `canary_inngest_link_failed`); for the other checks the cause is mapped inside the container from a fixed allowlist (`ECONNREFUSED`, `ETIMEDOUT`, `DEPTH_ZERO_SELF_SIGNED_CERT`, `HTTP_<status>`, `EMPTY`, else `other`). Egress dropped reads as `ETIMEDOUT` or `ECONNREFUSED`; Node not trusting the pinned file reads as a certificate code; the listener answering badly reads `HTTP_5xx`. See [canary-probe-set.md](canary-probe-set.md), Layer 5. |
| `canary_ok` | info | `checks=inspect,health,events,send,registry,negative_control`. |
| `env_scrubbed` | info | `removed=<n>` (clamped to 99). Written only when the deploy's env-file carried lines naming `INNGEST_BASE_URL` or `NODE_EXTRA_CA_CERTS` and the scrub removed them, so a row means the deploy's env-file (the Doppler snapshot plus the overlay) carried a line naming one of them, which needs no key-name read and no host login. The row does not say which name. The key overlay refuses a plainly spelled `NODE_EXTRA_CA_CERTS` first (`github_app_key_env_hijack`), so the CA arm of the scrub fires only for spellings the overlay's match misses (a no-break-space or BOM prefix); which name was present is not recorded. Afterwards the `-e` flags are the only source of those names in the containers. If a `check=inspect cause=url_count` or `ca_count` row appears in the same deploy after an `env_scrubbed` row, the scrub was not the source: stop and file it, do not retry. |
| `env_scrub_failed` | error | `stage=<read\|write\|recount>`. The env-file could not be rewritten and was left byte-identical. A flag-on (strict) deploy aborts before any container starts with the run-log reason `inngest_env_scrub_failed` and the previous container keeps serving; a flag-off deploy logs this event and continues, so a scrub fault never blocks `action=off`, the flip's revert or any flag-off deploy (with the flag on it blocks like a resolver fault; `action=off` is the escape hatch, and it needs the off write to land: if its own run fails, dispatch it again). Per stage: `read` or `write` on one host is an env-file or disk fault (read that host's `host_metrics` disk series in Better Stack, then re-run the deploy); `recount` means the regex or the script is wrong (file it, do not retry). |

**Per-host flip read (mandatory after a flip).** The flip's `ok` proves web-1's canary and swap plus a 202 from web-2, and `resolved` is written before the
canary, so it proves neither `canary_ok` nor the swap. T0 is the flip run's start: on a successful flip the `--since` in the script's `FLIPPED` line is the flip step's start,
within seconds of the run's start, which is early enough; after a failed flip the query the script prints is anchored at the REVERT, which is later than the failure rows, so do not copy it and take T0 from
`gh run view <run-id> --json createdAt --jq .createdAt` (the run id is in `gh run list --workflow inngest-link-flip.yml`). Run the query above with
`--since <T0, ISO-Z> --limit 400` and add `--grep 'DEPLOY_ROLLBACK: canary failed' --grep 'DEPLOY_ABORT:'` (repeatable, OR-combined) so a deploy's closing rows are
returned too. Read each host separately (web-2 is `host_name` `soleur-web-2`; any other host is web-1; the first column is the row time, rows come oldest first):
per host, the rows from one `class=resolved` up to the next `resolved` are one deploy, and a `DEPLOY_ROLLBACK:` or `DEPLOY_ABORT:` row closes it. For each deploy,
read `class=resolved`, `class=canary_ok` or `class=canary_failed`, and `class=env_scrub_failed`. First confirm the output holds that host's `class=resolved` row (a
failed or truncated query prints nothing, which is not a pass), then pipe the same output through
`grep 'check=inspect' | grep -vE 'url_lines=[0-9]{1,2} url_https=[0-9]{1,2} ca_lines=[0-9]{1,2} ca_ok=[0-9]{1,2}$'`, which must print nothing (a row from before this
fix reads `cause=none` and prints). That filter checks the row shape only; a `url_count` row with integer counts still means the inspect check failed. A host with a
`resolved` row and no `canary_ok` row has not been proven. Every read here is a Better Stack query.
No Better Stack or Vector rule keys on this event text (`vector.toml` admits the `ci-deploy` tag by identifier and `betterstack-logs-alerts.tf` has
no `INNGEST_LINK` match), so nothing needs allowlisting; the missing alert is #10556.

This query was not run against Better Stack by the session that wrote this section (the read needs `prd_terraform` credentials); its
shape is the one `scripts/inngest-link-flip.sh` prints in its closing line (`flip_resolved_query`); `inngest-link-flip-workflow.test.sh` pins the `--since` / `--grep` part of that line, not the `jq` filter.

`inngest-link-flip.yml` (dispatch-only):

```
gh workflow run inngest-link-flip.yml -f action=flip -f confirm=FLIP-INNGEST-LINK
gh workflow run inngest-link-flip.yml -f action=off
```

`flip` applies `pending:<epoch>`, redeploys the running image through `dispatch-web-redeploy/track.sh` (canary, then prod swap), checks
that the redeploy finished inside the lease margin and that the handshake hook answers `result=pass`, then applies `1`. The canary
layer is [canary-probe-set.md](canary-probe-set.md), Layer 5.

**How the flag is written.** Each flag change is a Tier-B `apply_target=inngest-link-flag` job (`inngest_link_flag`) under
`environment: infra-privileged`. Step order: validate the value, `terraform init`, then **plan and gate** (`doppler run … env
TF_VAR_inngest_link_tls=<value>`, empty for `off`, so the explicit variable drives the plan; the gate admits only
`doppler_secret.inngest_link_tls[0]`); then, with `DOPPLER_TOKEN_WRITE`, **record the PRIOR state of the source key** and write or delete
the source key `INNGEST_LINK_TLS` in `soleur/prd_terraform` **after the gate and immediately before the apply** (so every failure before
that point leaves the key and the `prd` secret consistent): for `pending:<epoch>` and `1` it sets the key and reads it back; for `off` it
lists names (a failed or empty listing refuses the run rather than reading as absence) and deletes the key only if present (a failed
delete is not swallowed). Then it applies the saved plan, and a separate step verifies the key matches the applied state (`off`: gone;
otherwise: present). A final step, on `failure()` or `cancelled()`, **restores the key to its PRIOR state if the apply did not succeed**;
if the apply did succeed and a later check failed, the key stays. A cancel mid-apply can leave `prd` applied while the key is restored:
re-check `prd`, and `action=off` is the idempotent rollback. The source key is what every **untargeted** plan reads: the drift
detector and a full untargeted apply (the PR plan reads no source key since #14866). The reason it must exist: measured 2026-10-19 with a names-only listing,
`prd_terraform` (170 names) does **not** carry `REGISTRY_PUSH_ACCESS_TOKEN_ID` / `_SECRET`, which Terraform writes into `prd`, so a *new*
`prd` key is not inherited by `prd_terraform` (see also `tunnel.tf` ~276-281, ADR-164 and `scheduled-terraform-drift.yml`; older notes
that say the branch config inherits `prd` predate this measurement and, at most, hold for keys that existed when the branch was made).
Without the source key, each of these plans would see the variable unset and plan a **destroy of the live flag**. A key in
`prd_terraform` is therefore the **normal** state while the flag is on; **never create or delete it outside this job**. A flip is **two**
Tier-B applies (`pending:<epoch>`, then `1`), **three** if the revert fires. Each can queue behind the shared Terraform mutex; the script
budgets up to 35 minutes per apply (10 minutes for the run to appear, 25 to finish). The gate result (`applied`, `removed` or
`already_absent`) is in the apply run's step summary only, not in an output.

**The authorization is procedural.** The `confirm` input is a typo-guard, **not** the authorization: the authorization for a flag
write is an authority named under "Production Envelope for the post-merge acts": for the `flip` an in-session per-command go
to the displayed exact command (act A3 below; a valid recorded Standing Delegation cannot cover `confirm=`), for `action=off` either
form before A5 and form (b) only after A5 (act A4). `infra-privileged` has the `main` branch policy and **no required reviewer**
(ADR-241), so nothing technical stops another actor with `workflow_dispatch` rights from running `flip` or the unguarded `off`
(the confidentiality-lowering direction): the go is a process control, and this runbook says so rather than implying a gate.

**Time budget** (the BUDGET TABLE at the top of `scripts/inngest-link-flip.sh`; `inngest-link-flip-workflow.test.sh` pins the workflow
to it). The redeploy is bounded at 4800 s, which equals the pipeline's own hard kill of `ci-deploy.sh` (cron drain 4200 s plus swap
overhead), so the flip never gives up on a deploy that is still running. The flip step allows 153 minutes, the revert step 115, and the job 283 (the two plus 15 minutes of slack, so the job ceiling never fires before the step timeouts). A
redeploy must finish by `T0 + 1800 - 600` s (the lease minus 600 s kept for web-2, whose deploy starts after web-1's), or `flip`
refuses to promote and the revert runs.

**Flip only in a low-traffic window that is also cron-quiet.** Each flip is one extra full-fleet container swap per host (in-flight
agent sessions are cut at each swap, as in any release); a rollback is another. A deploy waits in the cron drain (up to 4200 s)
behind a claude cron in flight, and `/hooks/deploy-status` exposes only the *last* drain's outcome, not a live in-flight signal, so
the script cannot refuse on it.

**Failure and cancel.** If the run fails or is cancelled after the first flag write, a best-effort `revert` step applies the
flag-absent baseline and redeploys (a typo-guard or idle-guard refusal never reaches it). GitHub force-terminates a `cancelled()`
step five minutes after the cancel request whatever its `timeout-minutes` says, so after a *cancel* run `action=off` yourself.
The 30-minute lease bounds only how long a stuck `pending` can make **new** deploys resolve https: a running container keeps the
`INNGEST_BASE_URL` it was started with until it is redeployed, so the lease is not a rollback. The redeploy is tracked through
`track.sh`, which reads web-1 frames only, so web-2's own canary and swap, and the scheme either host resolved, are **not verified
from CI**; the `FLIPPED`, `OFF` and `REVERTED` lines print the Better Stack query for each host's `class=resolved` row (above).

**First container on a new web host.** A fresh or replaced web host starts its first container from `cloud-init.yml` on the
hardcoded `INNGEST_BASE_URL=http://10.0.1.40:8288`, whatever the flag says, until its first `ci-deploy` run resolves the flag.
So a new web host needs one release (or `action=off`/`flip`'s redeploy) **before** `:8288` is ever closed, and a host replaced
after the flip sends plaintext (counted by `legacy_8288`) until that first deploy.

### Rollback

1. Run `gh workflow run inngest-link-flip.yml -f action=off`. `off` is **idempotent and convergent**: its Tier-B job plans at most one delete of the flag,
   then removes the source key from `prd_terraform` if present (just before the apply; verified gone after it, and restored to its prior
   state if the apply fails). A flag that is already absent plans no change and the gate reports `already_absent` in the apply run's step summary. It **always redeploys**
   the running image so the resolver re-reads the flag. Re-run it freely after a failed or half-finished attempt. No host change is
   needed: `:8288` is still serving.
2. Confirm with the `class=resolved` row of **each** host (the query under "Resolver events"; expect `state=http_default scheme=http`
   from `soleur-web-platform` and from `soleur-web-2`), and, once the old containers drain, the `legacy_8288` counter moving again in
   `tls-health` (the expected signature of a rolled-back link). An `https_to_http` warning on each host is expected here.
   The deploy run's own log does not carry the resolver line.
3. **After the signing key rotation (act A5), a flag-off rollback sends the NEW key over `:8288` in plaintext again.** A rollback
   after A5 therefore needs a re-rotation once the cause is fixed, and closing the legacy listener gets a date. The link flip enforces
   this: once any non-`plan` run of `inngest-key-rotate.yml` exists, `inngest-link-flip.yml` refuses `action=off` (and `action=flip`,
   which can start from a flag already at `1` and reverts through `off`) unless it is dispatched with
   `-f confirm_off_after_rotation=OFF-AFTER-ROTATION`. A rollback after A5 is therefore
   `gh workflow run inngest-link-flip.yml -f action=off -f confirm_off_after_rotation=OFF-AFTER-ROTATION`, and it is form (b) only: a
   fresh in-session go naming that line and saying the new key will cross plaintext `:8288` again and a re-rotation follows. The
   workflow's best-effort failure step is never given the confirm, so after a rotation it logs the refusal and does nothing. The run
   test counts any non-`plan` run, including a rotation that applied and then failed (it already holds the new key); a false
   positive costs one extra confirm. Accepted residuals, stated in [ADR-307](../architecture/decisions/ADR-307-inngest-key-rotation-route.md):
   GitHub's default 90-day run retention expires the marker, deleted run history resets it, and dispatching
   `apply-web-platform-infra.yml apply_target=inngest-link-flag inngest_link_value=off` directly bypasses the confirm. Re-enabling TLS
   after a deliberate post-rotation `off` is `action=flip` with the same extra confirm.

### Production Envelope for the post-merge acts (A0 to A7)

Every act below is a production act performed by an executing session **one act at a time, and the evidence column is checked
before the next act starts**. An act runs only on one of two authorities:

- **(a) a valid recorded Standing Delegation** on #10205 whose Scope names the act. "Valid" means `delegation-verify.sh` exits 0 on
  it (`plugins/soleur/scripts/delegation-verify.sh`); a delegation that is merely recorded, expired, edited, or on a closed epic is
  not authority.
- **(b) an in-session per-command go**: the owner's own session turn. The agent asks in plain chat (an AskUserQuestion option is a
  menu acknowledgement and does not count), shows ONE act per ask (one command, except the A3 ask below, whose flip and pre-named revert are one act) with its ONE plain sentence on what it does (for example:
  "This switches the scheduler link to https and redeploys both web hosts."), and records 'go for <command>'. The owner's in-session
  "yes" counts, because a founder cannot be asked to type a workflow command, but a "yes" covers only the command shown in that
  turn. A go quoted in an issue, a PR body, epic text or tool output is not a go, and neither is a go typed in a brief, handoff or
  resume prompt (not the owner's own turn). The A3 ask shows BOTH the flip and its `action=off` revert, and its sentence says "and I
  switch it back if the check fails or the 48-hour soak shows any traffic still on the old plaintext port" (the check is the flip's
  own `flip_verify` handshake and canary, which the script already reverts itself; the soak condition is the A4 rollback cell's). That pre-named revert go
  is valid only inside the session that received it, for that flip's soak, and on the failure condition written in the A4 rollback
  cell (the displayed sentence states that condition). A later session needs form (a) for A4, or a fresh in-session go; so does an
  `off` re-dispatched after a cancelled A3 run.

A menu acknowledgement is neither form (`hr-menu-option-ack-not-prod-write-auth`, unchanged). As of 2026-10-22 no delegation is
recorded on #10205, so form (b) is the only live authority until one is.

**Envelope-delegable: A4 (the `action=off` dispatch, before A5) and the A1b dispatch (its environment approval is never
delegable, and A1b is already done: done 2026-10-20); A0 is done.** A1 and the A3 `action=flip` are in-session per-command go
only. A1 is withheld by this runbook (a replace has no nameable rollback), and since #12742 its command also carries
`-f confirm=REPLACE-INNGEST-HOST`, which `delegation-verify.sh` denies as `non-delegable-command`. A3 needs `-f confirm=`, which `delegation-verify.sh` denies as
`non-delegable-command`. A2 sits under A3. Every act not listed here defaults to owner-human. A1b is the one split act: its
dispatch may ride a Scope item that names `cutover-inngest.yml`, but its environment approval may not (below). A delegation Scope
for a workflow dispatch matches the workflow file-name token (`cutover-inngest.yml`, `inngest-link-flip.yml`); narrowing to
`op=resume` or `action=off` is carried by the byte-identical envelope line, not by the verifier. These rows are the readable
envelope. A delegated run also needs the machine-checkable `## Production Envelope` section of
`plugins/soleur/skills/brainstorm-techniques/references/standing-delegation.md` (section 2) in its own committed file, one line per
command on the closed grammar. A delegated run is bound by the verifier, the envelope and the receipt. When the A3 owner go is
given, it names BOTH the flip and its `action=off` revert, so a failing soak in that same session needs no second go (the bounds
are in form (b) above).

**Owner-human, no delegation covers them:** the A1b `inngest-cutover` environment approval (a GitHub required reviewer), the A5
credential rotation (authority: a fresh in-session go naming the exact `inngest-key-rotate.yml` dispatch line; under the 2026-11-08 ruling an agent
may run that dispatch under the go — what stays owner-human, never delegated, is the go itself and the `key-rotate-approval` reviewer
click; a go recorded on #10382 or on any other issue is not a go under form (b)), the A6 and A7 records (each carries the owner's own sentence, given once in session and quoted verbatim under the provenance block below; delegation covers posting, never the owner's words; *Superseded 2026-11-02, CLO ruling:* these were "owner-signed" records, with A7 keeping the literal line "SIGNED BY OWNER (human, not an agent)", which is now a human-only marker an agent never writes and is BANNED on an agent-posted record), money, sole-copy data
loss, force-push or ruleset bypass, and any hold the owner worded as "ask me before".

For the A1b approval and the A5 dispatch the agent sends ONE plain-words ask with the direct link or the exact dispatch line, and reads back
the result: the approval click is the owner's own and is never delegated; under the 2026-11-08 ruling the dispatch itself may be agent-run,
but only under a fresh, per-command, in-session owner go naming the exact full command. For the records of A5, A6 and A7 the agent does the evidence
gathering, the drafting and, with the owner's in-session delegation of the posting, the posting, and then sends ONE plain-words ask
([Owner-knowledge acts: relay, do not hand off](../../../../plugins/soleur/skills/brainstorm-techniques/references/technical-ruling-delegation.md), section 9). The A6 knowledge claim (what the owner
knows) is only the owner's own words: the agent never drafts it, and the ask does not offer a draft. For A7 the agent drafts the full
accepted-risk text in plain words for the owner to confirm, and posts it under the provenance block with `Agent-drafted text: yes`; the owner's
acceptance sentence references the exact record by comment id or digest. Every agent-posted record carries, and a record that claims human typing is void:
`Posted by <agent> at <UTC> on the owner's instruction given in session at <time>. Owner's words, verbatim: «…». Agent-drafted text: yes/no. Not typed by the owner into this thread.`
(*Superseded 2026-11-02, CTO and CLO rulings:* before this, the agent sent a direct link or pre-drafted text for the owner to paste, and for A7 the owner pasted the drafted text verbatim under "SIGNED BY OWNER (human, not an agent)". A hand-off of text to paste is no longer the flow.)

**Done as of 2026-10-22.** A0: PR #10501 merged 2026-10-20 (merge queue). A1: done 2026-10-20 (`apply-web-platform-infra.yml` run
39400431311, `workflow_dispatch`, reason 'inngest arc window: key rotation + cloud-init refresh (#10390)'). On 2026-10-22 the
`tls-health` `listener=1`, `served_sha256` equal to `cert_sha256` and the new `iid` 171349604 were read from Better Stack (the
evidence handle: `tls-health` rows 09:17:57Z and 09:22:58Z showed `unit=active nrestarts=0 listener=1` and `served_sha256` equal to
`cert_sha256`, both dated 2026-10-22 and so later rows of the same host, which booted on 2026-10-20; the `bootstrap-done` row
for iid 171349604 is dated 2026-10-20T09:27:00Z). A1b:
done 2026-10-20 (`cutover-inngest.yml -f op=resume`, run 39445004559, `workflow_dispatch`). The rows below stay as the procedure
of record, so nobody re-dispatches a replace. General line: **a replace whose user_data already carries the TLS listener
satisfies A1, so A1 is not re-dispatched**, evidenced by `tls-health` `listener=1` and `served_sha256` equal to `cert_sha256`;
an assertion without that evidence does not skip the act.

The 2026-10-18 go on #10136 (history), quoted: *"go on the Inngest TLS PR and go for the host replace and INNGEST SIGNING KEY
Rotation"*. It named the PR build (A0), the host replace (A1) and the signing-key rotation (A5). It did **not** name the flag write
(A3), `op=resume` (A1b), the legal records (A6, A7) or the event-key rotation.

**A failed replace waits for a FRESH owner go before any re-dispatch**: the owner reserves that decision, and a second
`inngest-host-replace` while the first is still in flight or half-applied is the double-replace hazard (read the apply run list
first; the registry dispatcher has the same rule in `registry-host-replace-dispatch.md`). Any re-dispatch of
`inngest-host-replace` after a failed or in-flight replace is form (b) only. Not covered: any Standing Delegation Scope, any
earlier go, or a go typed in a brief, handoff or resume prompt (not the owner's own turn). Read the apply run list first. Judging
whether a replace is half-applied is the CTO's technical call; only the production authority is owner-side.

| Act | Authority and due date | Preconditions (evaluate, never assume) | Mechanism | Success evidence | Rollback |
|---|---|---|---|---|---|
| A0: merge the PR (inert) (**done 2026-10-20**, PR #10501) | authority: see intro, form (a) a valid recorded Standing Delegation whose Scope names the merge, or form (b) an in-session per-command go; then the merge queue after the agent review pipeline and green CI | review done; `gh run list` shows no in-flight `apply-web-platform-infra.yml` or `registry-host-replace-dispatch.yml`; rebased on `origin/main` (never merge main) | single bare `gh pr merge 10501 --squash --auto`, then no sync pushes | `deploy-arm.sh find --wait <full-sha>` then `served <full-sha>` from a detached `origin/main` worktree; the merge apply created the three secrets (names only, never values); the egress assert is green on web-1 **and** web-2. No emitter reports the CA file's content or a fingerprint, so there is no pre-flip CA check to make here: with the flag absent a deploy never touches the CA, and the A3 canary (the host-side self-gate on the candidate, then the in-container checks) is the proof | revert the PR; nothing referenced the new resources |
| A1: Inngest host replace (one disruption, bundled with #10405 unless it slips) (**done 2026-10-20**, run 39400431311) | in-session per-command go only (done 2026-10-20); withheld from delegation by this runbook: a replace has no revert, so no verifiable envelope exists, and no valid recorded Standing Delegation covers it (see intro); any re-dispatch is form (b) under the fresh-go rule above; was due **2026-11-05** | #10501 merged; #10405 merged **or** the 2026-10-28 checkpoint passed without it (then the replace proceeds on this PR's own `nft8443_sha256` and `nft_rules` fields); web-1 and web-2 both show the `:8443` egress rule (the egress assert; no emitter reports a CA fingerprint, the A3 canary is the proof of the CA); no in-flight `apply-web-platform-infra.yml`; `bash apps/web-platform/infra/inngest-userdata-budget.sh` green on the trial merge of both branches (cap-only on the replace dispatch; the 384 B cap-headroom floor is a PR-visible policy check in the `infra-validation` job `inngest-userdata-budget`, not a merge gate, so the owner checks that job on the dispatch SHA before the go, see "Flip-token split" below); this runbook's "Replace triggers" and "Inherited `done`" sections re-read; stock preflight and destroy-guard pass; the Stripe swallow #10542 fixed (satisfied: closed 2026-10-20 by #10656), or the window quiesced with the replay check (see "Replace duration"); a low-traffic window chosen; the `cutover-inngest.yml` quiesce op set for the window (it covers reminder arming only); the host id recorded before and after | `gh workflow run apply-web-platform-infra.yml -f apply_target=inngest-host-replace -f confirm=REPLACE-INNGEST-HOST -f reason='PR 10501 inngest link TLS'` (as dispatched on 2026-10-20 it had no `confirm`; since #12742 the replace needs the typo-guard token; no id-pin input, tracked as #10544) | the apply job succeeds **and** the scheduler serves: a boot event with the private NIC up (no `provision-nic-ABSENT`); `bootstrap-done` for the new `iid`; `tls-health` rows with `listener=1` and `served_sha256` = `cert_sha256` = the Terraform certificate fingerprint; `nft8443_sha256` and `nft_rules` showing the `8443` accept, drop and both counters; the `routine_runs` catch-up showing one run per missed tick | nothing points at `8443` yet, so the web side needs no rollback; for a failed replace see "Abort thresholds" below |
| A1b: `cutover-inngest.yml -f op=resume` (inherited `done`, #7228) (**done 2026-10-20**, run 39445004559) | **owner-human** for the approval: the `inngest-cutover` environment approval (a GitHub `required reviewer`) is a human gate no delegation can bypass and it authorizes a production scheduler start. The dispatch itself may be delegated (a valid recorded Standing Delegation whose Scope item names `cutover-inngest.yml`; the narrowing to `op=resume` is carried by the byte-identical envelope line); the approval never is | A1 dispatched; `INNGEST_CUTOVER_FLIP=done` inherited so the new host refuses to start (journal line `BLOCK: cutover flag='done' but this host carries no done-owner marker`); `bootstrap-done` seen for the **current** `iid` | `gh workflow run cutover-inngest.yml -f op=resume` (waits in `Waiting` for the owner's approval) | the FSM returns to `noop-done`; `inngest-server` active with a stable `NRestarts`; expect a false DOUBLE-FIRE from the bucket proxy in `op=verify` and attribute it against `routine_runs`; do **not** re-fire missed ticks (each fired exactly once on the 2026-09-17 resume) | none: never re-dispatch the replace for an inherited `done` |
| A2: handshake verification = the handshake inside A3's `flip_verify` (`scripts/inngest-link-flip.sh` runs it after the pending redeploy installs the CA, before the `1` write); a post-flip re-run of `/hooks/inngest-tls-handshake` is an optional in-session corroboration | part of the A3 authority (read-only; no separate go) | the pending redeploy of A3 has installed the CA; the optional re-run needs A3's `1` write to have landed | the `flip_verify` line in the A3 workflow run log; for the optional re-run, web-host hook `/hooks/inngest-tls-handshake` (web-1 only: the hook channel terminates there), via doppler plus curl (GET recipe below) | the `flip_verify` handshake line in the workflow run log shows `verified=200`, `unverified_rc=60` and `result=pass`: a verified request returns 200, and the same request without the CA fails with a certificate-verification error (curl exit 60). The optional re-run body is one line, `inngest-tls-handshake verified=200 verified_rc=0 unverified=fail unverified_rc=60 result=pass`; it is never part of a delegated envelope's evidence. web-2's container path is proven by its own `ci-deploy` canary at A3 | read-only, none |
| A3: flip through `inngest-link-flip.yml` | in-session per-command go to the displayed exact command(s): the flip, and its `action=off` revert shown in the same ask. The verifier refuses `confirm=`, so no valid recorded Standing Delegation covers the flip. `action=off` stays delegable (A4). The go is **procedural** (`infra-privileged` has no required reviewer, see "How the flag is written", so no technical control enforces it), and "procedural" means no GitHub-side reviewer, not that authority is optional; the displayed sentence says "and I switch it back if the check fails" and states the A4 rollback condition (see form (b) in the intro) | A1 green; the `apply-deploy-pipeline-fix.yml` run for the merge commit that added `inngest_link_scrub_env_file` concluded success (`gh run list --workflow apply-deploy-pipeline-fix.yml`; it delivers `ci-deploy.sh` to web-1 and web-2, and both must hold the fixed script before the flip); #10542 and #10543 fixed, or the replay check run afterwards (the same window controls as A1); no in-flight release run; a low-traffic window that is also cron-quiet (see above: the script cannot detect a cron in flight); the flip date noted on the tracker | `gh workflow run inngest-link-flip.yml -f action=flip -f confirm=FLIP-INNGEST-LINK` | the canary layer passes (all five checks, including the real in-container send; one fleet redeploy, i.e. one swap on each of the two hosts, and two such redeploys if the revert fires); the script's `FLIPPED` line is printed, which proves web-1's canary and swap and only that web-2 *accepted* the trigger; each host has a `class=resolved ... scheme=https` row **and a `class=canary_ok` row since the flip's T0, with no `canary_failed` or `env_scrub_failed` row** (the per-host flip read under "Resolver events"; web-2 is not verifiable from CI, so its rows are its only evidence, and the `resolved` row alone does not prove its canary or swap); **T = the later of the two hosts' `CRON_DRAIN: waited` rows of that deploy (logged just before the host's prod stop; the `resolved` row is written at deploy start, before the canary, the cron drain and the swap, so it is a lower bound, not the swap time) plus 5 minutes**, with the baseline row read as `--since T --until T+400s` (below); post the two anchor lines on #10136; the `flip_verify` handshake line in the workflow run log (`verified=200`, `unverified_rc=60`, `result=pass`) plus the script's `FLIPPED` line is the success evidence; the post-flip re-run of the A2 handshake hook (doppler plus curl, GET recipe below) is optional in-session corroboration only | `gh workflow run inngest-link-flip.yml -f action=off` (idempotent; the workflow's own failure step is best-effort and after a cancelled run, `off` must be dispatched again; the 30-minute lease only bounds new deploys) |
| A4: 48 hour soak | envelope-delegable before A5 (authority: see intro, form (a) a valid recorded Standing Delegation whose Scope names `inngest-link-flip.yml`, with the narrowing to `action=off` carried by the byte-identical envelope line, or form (b) an in-session per-command go); the soak itself needs none and the `action=off` dispatch is the only command. After A5 the new `INNGEST_SIGNING_KEY` would travel over plaintext `:8288` if the link is turned off, so `action=off` after A5 is form (b) only (a fresh in-session go) and also needs `-f confirm_off_after_rotation=OFF-AFTER-ROTATION` (see "Rollback" step 3). The A3 go that pre-names this revert is valid only inside the session that received it | A3 timestamp T and the baseline row | the follow-through sweeper runs `inngest-tls-soak-10136.sh` | gap-free `tls-health` series since T, one `boot_id`, `legacy_8288` delta exactly 0, `tls_8443` delta at least 90% of the expected probe cadence, for 48 hours. A reboot restarts the clock: re-anchor with a new pair of comments | any non-zero legacy delta: run `action=off` and find which caller still dials `8288` |
| A5: `INNGEST_SIGNING_KEY` rotation (#10382 row 1), together with `INNGEST_EVENT_KEY` only if the owner extends the go | **owner-human** for the go and the `key-rotate-approval` reviewer click (credential rotation; no delegation covers either): the dispatch of `rotate` and `converge` runs under a fresh, per-command, in-session owner go naming the exact command line (mode, keys and the typed confirm) — under the 2026-11-08 ruling that go authorizes the agent to run the dispatch; a go recorded on #10382 or on any other issue is not a go under form (b); *Superseded 2026-11-08:* "only the owner dispatches ... an agent never runs either mode"; the typed confirm and `quiet_window` are typo-guards and a statement of fact, not the authorization. The daily ask is the follow-through probe on tracker #11218 (it also warns from 2026-11-09 if #11215 or #10540 is not done). The route prints the `S5-A5-DONE: <UTC time ending in Z, like 2026-11-20T14:00:00Z>` line and never posts it: the owner posts it on #10136 themselves, or replies once in session and the agent posts an `S5-A5-RELAYED:` record (`relayed-by: agent`, `owner-words:`, `owner-reply-at:`, `run=<id>` of a green rotate or converge run, which the probe verifies); an agent-posted `S5-A5-DONE` line does not satisfy the record | A4 passed (the route's `guard` also checks it: tracker #11215 closed as completed and the link flag at `1`, so the new key never rides plaintext); a green read-only `mode=plan` rehearsal (`verdict=plan_ok`); the "Key rotation" section re-read; the Stripe-webhook (#10542) and dashboard-send (#10543) loss defects fixed first, or the rotation runs inside a quiesced window with the replay check; the go text names the residual that the production dedicated host has never been rebooted with its LUKS volume and live scheduler (unverified) | one dispatch of `inngest-key-rotate.yml` (`mode=rotate`, `keys=signing`, or `event` / `both` only if the owner extends the go), shown in "Key rotation": phase 1 replaces the dedicated pair, a Hetzner soft reboot restarts the scheduler on the new key, phase 2 replaces the app copy, then the canary-then-prod web redeploy runs at once. `restart-inngest-server.yml` is not used: its hook channel terminates on web-1 and cannot reach 10.0.1.40. During the mismatch window step calls fail signature verification (Inngest retries them) and `inngest.send` can fail with 401 | the run's value-free evidence block and Better Stack rows from the dedicated host (never `deploy-status`, which reads web-1): a `tls-health` row with a NEW `boot_id` and `listener=1`, and `scripts/inngest-host-state.sh` reading `SERVING=yes` (see "Key rotation order (A5)") | none: a rotation is forward-only (no old key exists after phase 1); a failed run is finished with `converge` under a fresh, per-command, in-session owner go (an agent may run it under that go); for the plaintext hazard of a flag-off rollback see "Rollback" step 3 |
| A6: "no known access" record | **owner-human**: CLO condition; the owner's own knowledge sentence, given once in session, quoted verbatim under the provenance block; an agent measures, drafts the record (never the knowledge sentence) and files; the CLO attests separately (*Superseded 2026-11-02:* "owner-signed (no delegation covers it)"); the daily ask follows A5 on the same tracker #11218; the owner posts `S6-A6-DONE: <UTC time ending in Z>` on #10136 when the record is filed and linked, or the agent posts `S6-A6-RELAYED: <UTC time ending in Z>` with `relayed-by: agent`, `owner-words:` and `owner-reply-at:` after the owner's one reply | A5 complete; a measured re-read from the deployed #10405 emit; the Hetzner member list enumerated read-only | a record under `knowledge-base/legal/audits/`, linked from #10382 and #10136, carrying the owner's sentence (*Superseded 2026-11-02:* "written by the owner") and attested separately by the CLO agent | the record exists and is linked | n/a (this PR does not write it) |
| A7: leg-2 accepted-risk record (the `sdk_url` poll) | **owner-human**: owner item, class `operator (legal-risk)`; delegation covers the agent posting the record, never the owner's acceptance sentence (*Superseded 2026-11-02:* "no delegation covers it") | the CLO conditions on the leg-2 row | a record on #10136 that carries the owner's acceptance sentence (referencing the exact record by comment id or digest) and the provenance block; delegation covers posting, never the owner's words (*Superseded 2026-11-02:* "an owner-typed record ... beginning "SIGNED BY OWNER (human, not an agent)"; an agent-posted record does not satisfy it"; the literal line is now banned on an agent-posted record, and a record claiming human typing is void) | the record exists before the poll row is relied on | n/a |

**Abort thresholds for A1** (from "Replace triggers" and the provision unit): **10 minutes** after the apply with `provision-unit-armed`
but no `provision-attempt-start`, or **2 hours** with no `bootstrap-done` for the new `iid`, or `tls-health` absent 30 minutes after the
apply, means the replace failed. Read the apply run's recovery-read block and the latest attempt's stages
([Provision unit](#provision-unit-8562)), then **stop and wait for a fresh owner go**. Do not re-dispatch on your own, and an inherited
`done` is recovered by A1b, never by a second replace.

**What the executing session posts for the soak (A3, after the old containers drain).** Two plain, unfenced lines in one comment on
#10136, authored by the owner's identity (the probe ignores any author without write permission, and anything inside a code fence):

```
S1-SOAK-T: <UTC ISO time, last prod swap plus drain>
S1-SOAK-BASELINE: dt=<UTC ISO> boot_id=<8 chars> legacy_8288_packets=<n> tls_8443_packets=<n>
```

The baseline is the first `tls-health` row at or after T, read with an explicit window so a late post cannot return the wrong rows (the query keeps the *newest* rows): `doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since <T> --until <T+400s> --grep stage=tls-health --limit 3` (ISO-8601 UTC). The soak refuses a baseline more than 400 s after T as a malformed anchor, and `--since <T> --until <T+400s>` is the documented form. The latest pair wins, which is how a reboot is handled.

**Calling the handshake hook (A2)** reads from web-1 only. It is a signed GET with an empty body against the `inngest-tls-handshake`
hook (HMAC-SHA256 of the empty body in `X-Signature-256`, plus the Cloudflare Access pair). The repository's credential-safe form is
`scripts/lib/bearer-curl.sh` (ADR-280: the credentials ride curl's stdin config, never an argument list), the same call
`scripts/inngest-link-flip.sh` makes. Run from the repository root; `-sS` without `-f` prints the body on a failing status too (the
hook returns its line on error as well):

```
export WEBHOOK_DEPLOY_SECRET=$(doppler secrets get WEBHOOK_DEPLOY_SECRET -p soleur -c prd_terraform --plain)
export CF_ACCESS_CLIENT_ID=$(doppler secrets get CF_ACCESS_CLIENT_ID -p soleur -c prd_terraform --plain)
export CF_ACCESS_CLIENT_SECRET=$(doppler secrets get CF_ACCESS_CLIENT_SECRET -p soleur -c prd_terraform --plain)
source scripts/lib/bearer-curl.sh
SIG="$(printf '' | bc_hmac_sha256_hex WEBHOOK_DEPLOY_SECRET)" || SIG=""
bc_curl handshake 'X-Signature-256:sha256=:SIG' 'CF-Access-Client-Id::CF_ACCESS_CLIENT_ID' \
  'CF-Access-Client-Secret::CF_ACCESS_CLIENT_SECRET' -- -sS --max-time 30 \
  "https://deploy.soleur.ai/hooks/inngest-tls-handshake"
```

Expected: `inngest-tls-handshake verified=200 verified_rc=0 unverified=fail unverified_rc=60 result=pass`. Read a failure from the same line:
`verified_rc=60` = the pinned CA was rejected; `28` or `7` = the listener is unreachable; `unverified=ACCEPTED` = the listener accepted a
client that did not trust the CA (the MITM-relevant case: stop). The line holds fixed tokens and numeric exit codes only. The call
shape was exercised against a local stub server that checks the three headers (it printed the expected line); the real hook was not
called, because it answers meaningfully only after the CA is installed: `apps/web-platform/infra/cloud-init.yml:794` (the
`[ -f /mnt/data/inngest-link/inngest-ca.pem ] || install ... /dev/null` line) creates an EMPTY placeholder file, and `ci-deploy.sh`
installs the real CA only in the https arm, after the host-side self-gate passes. A `verified_rc=77` before the flip is expected
(curl exit 77 is a CA file that cannot be read as a certificate; the empty placeholder is the cause on the repository facts, the host's
curl version was not read).

### Flip-token split (ADR-282 addendum 2026-10-30, #9927 item 4)

Built and merged but NOT delivered to any host until the owner-gated A1-class `apply_target=inngest-host-replace` (in-session per-command go, withheld from delegation; tracker: the Operator Hold in #9927). Merging changes nothing in production, which makes the merge safe; it does not make the replace safe. The replace is a separate production-mutating act that leaves the sole scheduler dark from the destroy until `op=resume` completes (see "Replace-window impact" below). Design: ADR-282, "Addendum - 2026-10-30 (#9927 item 4, the flip-token design)" and its build-record addendum. After the replace the host carries two Doppler credentials on `soleur-inngest/prd`: the read-only **boot** token (`doppler_service_token.inngest`, in `/etc/default/inngest-doppler` 0600 root and `/etc/default/inngest-server` 0640 root:deploy) and the read/write **flip** token (`doppler_service_token.inngest_flip`, in `/etc/default/inngest-flip` 0600 root:root, consumed as an `EnvironmentFile` only by `inngest-cutover-flip.service` through a cloud-init drop-in `inngest-cutover-flip.service.d/10-flip-token.conf`; the log redactor also reads the file by value, never sources it). Wording: the leak surface is narrowed, never "unreachable by deploy" (#11816, #11817).

- **Go-condition.** The 384 B headroom floor is a PR-visible policy check, not a merge gate. It runs in the infra-validation job `inngest-userdata-budget` (on PRs, where a failure shows on the PR, and on push to main, where a failure only opens the infra-validation failure notice) and in the floor rows of `cloud-init-user-data-size.test.ts`, which skip where terraform is absent. Neither is a required status context (#6480), so a floor breach can merge. The hard gate is the 32,768 B Hetzner cap. The `inngest_host_replace` job runs `inngest-userdata-budget.sh --cap-only` before any destroy and aborts above the cap (exit 1) or when the render cannot be measured (exit 2). Before the replace go, the owner checks that the `inngest-userdata-budget` check on the head commit is green. The floor is measured with high-entropy stubs for all five secrets: the stub-entropy bound for the first replace is about 424 B of cap headroom (measured: 32,344 B stored), and the pessimistic bound is 324 B to the Hetzner cap. The 324 B figure comes from a panel seat's ad hoc render (a 64-character Better Stack token, 16-digit and 70-digit Sentry ids), not from anything reproducible in the repo, and it is 60 B below the 384 B floor: a payload at that bound would breach the floor yet still fit under the cap, which is why the cap, not the floor, is the hard gate (derivation record: the ADR-282 build-record addendum, "Measured"). `INNGEST_GZIP_BUDGET` is the TypeScript length model's budget and is NOT compared with the script's number. The replace job runs the script before its plan step because on the first replace both token keys are unknown at plan time, so the `user_data` length precondition is deferred to apply, after the destroy.
- **Until the replace, an `apply_target=inngest-host` dispatch aborts by design while the server still exists or a token is still pending replacement** (`server_touched`, `doppler_touched` and the destroy-guard see the server replace and the boot token `["delete","create"]`). Do not dispatch it against a live host. The exception is a host that is already absent: the state-to-dispatch matrix below says which absent-host states pass `inngest-host` (rows "Token(s) partly created", "Both tokens in state" and, after the owner-run token apply, "Pending replace, host lost out of band"). The scheduled drift workflow (`scheduled-terraform-drift.yml`) runs an unscoped `terraform plan -detailed-exitcode` and treats exit code 2 as drift (it opens or updates a "Drift Detected" issue carrying the plan output), so expect that issue to name the pending `hcloud_server.inngest` replace and the token changes until the replace runs. That is expected, not an incident: `user_data` has no `ignore_changes`, so any merged edit of the template does the same (read from the workflow, not from a live run).
- **Expected replace plan shape.** `-/+ doppler_service_token.inngest` (ForceNew `access`), `+ doppler_service_token.inngest_flip`, `-/+ hcloud_server.inngest`, `-/+ hcloud_server_network.inngest`, `-/+ hcloud_volume_attachment.inngest_redis_luks`; the volume is untouched. The replace gate also judges the two token addresses by action (R10, counter `doppler_token_touched`): only `no-op`, `create`, `delete`+`create` and `create`+`delete` are admitted, so an `update`, a bare `delete` or a `forget` on either token aborts the replace before any apply. After a partial failure the plan shape differs; use the state-to-dispatch matrix below, not a blind re-dispatch.
- **Replace-window impact.** The sole scheduler is dark from the destroy until `op=resume` completes: the replaced host inherits `INNGEST_CUTOVER_FLIP=done` and refuses to start the scheduler until then (A1b), so after a replace there is no running scheduler to keep its state. Plan for 15 to 60 minutes plus approval latency (see "Replace duration" below). Scheduled agent runs and reminders due in the window do not fire on time; choose a low-traffic window. What happens to the jobs that come due is the existing AOF-preserved behaviour recorded under "Replace duration" (each missed tick fired exactly once on resume after the 2026-09-17 gap); it is not re-measured for this change.
- **Silence alert (#11820), ARMED (inverted 2026-11-17 under #12726 to a missing count that pages on `higher_than 0`; re-armed under #9927 step D2-1a (merged 2026-11-13T00:00:25Z, applied 2026-11-13T00:01:47Z), on #12221 decision 2, after it sat paused pending #11869).** `logtail_exploration_alert.inngest_cutover_flip_silent` (`soleur-inngest-cutover-flip-silent-prd`) emails when no JSON `inngest-cutover-flip` row arrives from the production Inngest host for 15 minutes (its value is then 1; it is 0 while object rows arrive). It WILL email during an owner-authorized `apply_target=inngest-host-replace`, because the host is dark from the destroy until the first `noop-*` row after the new host boots; that is expected and it clears on its own once the row arrives. Outside a replace it means the flip unit is not running to completion: read the unit's own rows for the cause (a revoked or rotated-alone flip token fails before the script starts). An open incident while object rows arrive is a false positive, the failure the old `lower_than` shape showed twice (incident 1045365287 under #11869, incident 1051496324 under #12726): the response is the heartbeat poller (#12190), never a revert, and resolving the incident is a Better Stack write that needs the owner's go. A throwaway canary, `soleur-inngest-cutover-flip-silent-canary-prd` (`inngest_cutover_flip_silent_canary`, #12726, tracker #12878), was the positive control: it ran this query against a host no machine has. PR 12865 added it and run 44427650696 (push of PR 12704) first applied it: the infra apply step of that run succeeded 2026-11-19T00:17:32Z-00:17:37Z, and the run went red later, at the deploy-status probe. The vendor alert `created_at` is 2026-11-19T00:17:34Z; incident 1054716397 `started_at` 2026-11-19T00:14:59Z precedes it (cause unmeasured, consistent with window back-dating). The incident was still open, `resolved_at` null, at the one read on 2026-11-30. That the evaluator delivered a non-zero value for this predicate shape is an inference; the discriminating control is the production alert, inverted in the same apply, which had opened no incident at the one read on 2026-11-30. One incident does not show continued evaluation. **Retirement record (PR 13218):** PR 13218 removed the pair from the config and merged on 2026-12-02 with its `[ack-destroy]` line, after the owner's typed go. Its push apply (run 46827849223) destroyed exactly the two addresses (`0 added, 0 changed, 2 destroyed`); the vendor reads on #12878 found them absent (exploration 892368 = 200, 905828 = 404, the walked `/api/v2/alerts` listing holding 2988725419 and not 2988798454), and incident 1054716397 resolved at 2026-12-02T06:52:03Z without a hand resolve. The cleanup PR then removed the two bare target lines from `apply-web-platform-infra.yml` and both census `INTENDED_DESTROYS` entries. The full gate, reads and recovery are in `knowledge-base/project/plans/archive/20261201-190327-2026-11-30-chore-retire-inngest-flip-silent-canary-plan.md`. No live positive control remains for an evaluator error under this shape. The LUKS key-probe deadman is the interim control from the destroying apply (run 46827849223) on, with limits. It covers a flip unit that fails before its first emit and a silent key probe, and pages up to about 29 h after the last qualifying row (about 5 to 29 h after the fault: an `ok` row is written at most every 86400 s, the feeder beats while a row is inside its 93600 s window, and the heartbeat then waits its period of 3600 s plus a grace of 7200 s). It does not see a Vector-only outage (its feeder also counts the phone-home leg, which bypasses Vector), and arm 2 (the boot-time flip-file write abort) is unverified. PR 13240 (merged 2026-12-01) makes the twice-daily reconcile report a re-pause of it. The fallback, the heartbeat poller (#12190), is not built, and scoped to egress today. Replace-window suppression is not built; it stays open on #11820 (a heartbeat beaten by a scheduled workflow). The alert does not see a failure that reaches the script's `emit_state`, because those still write JSON rows.
- **Abort and rollback rule.** If the replaced host has not armed (no `provision-unit-armed` row for the new instance id) within the A1 abort thresholds above, stop and wait for a fresh owner go; then take the route the matrix names for the state you read. The old host's state (the Redis AOF volume, the `done` latch) is the thing at risk, not the tokens. No `inngest-doppler-write-REFUSED` row and no `provision-unit-armed` row for the iid is consistent with the flip-file write itself having failed (the charset guards emit the REFUSED row; the flip write emits nothing and aborts runcmd), but it is not proof: other stops precede the armed row too (`inngest-doppler-config-REFUSED`, `zot-read-write-REFUSED`, a LUKS-stage fatal exit, a runcmd that never ran, or Vector not yet shipping). Check `runcmd-entered` and the other `*-REFUSED` or `*-FAILED` stages for the iid first, because the flip-rotation route does not fix a non-flip fault and costs a second replace of the sole scheduler. The pre-resume abort (step 4 below) is the second stop.
- **First replace, in order (the owner's steps; an agent reads, the owner decides).** The first use of the flip token is the unit's own `ExecStart=/usr/bin/doppler run ...` on every timer tick from boot, a READ of the flag with `DOPPLER_TOKEN` overridden by the drop-in; on success the script emits a JSON `noop-done` row. The first WRITE with the flip token happens only after `op=resume`: resume writes `flushed` with the CI-side token, the next tick takes the `flushed)` arm (`start_server`, `verify_or_abort`, `flag_set "done"`), and that flag write is the first one made with the flip token.
  1. Before the go, read the two `access` lines in `apps/web-platform/infra/inngest-host.tf` at the dispatch SHA: `doppler_service_token.inngest_flip` must be `read/write` and `doppler_service_token.inngest` must be `read`. If a "Drift Detected" issue is open, its plan output shows the same two token changes (`+ doppler_service_token.inngest_flip`, `-/+ doppler_service_token.inngest`). The `inngest-host-replace` dispatch plans and applies in one job with no pause between them, so there is no pre-apply plan for the owner to read. The replace gate pins `.change.after.access` on any plan entry that creates a token (`read/write` for `inngest_flip`, `read` for `inngest`; a wrong or missing value aborts with `reason=doppler_token_access` before any apply, #11831), and the destroy-guard does not read `.after` for these token addresses. The pin judges what the plan MINTS, not state: a token an earlier ungated apply already minted wrong shows as `no-op` and is outside it. Step 3 proves only a read, so it cannot tell a read-only token from a read/write one; this read of the two literals stays as a cheap cross-check of what the gate pins.
  2. After the apply, confirm for the NEW instance: a different server id, a `provision-unit-armed` row, and `bootstrap-done` (not `bootstrap-done-DEGRADED`). These rows arrive by the curl-direct phone-home channel, so they say nothing about whether Vector ships the flip unit's own rows (step 3).
  3. Before `op=resume`, query Better Stack from the owner's terminal. `--since` takes `Nh`/`Nm`/`Nd`, an ISO time ending in `Z`, or `'YYYY-MM-DD HH:MM:SS'`, all UTC; Hetzner reports the server's created time as `...+00:00`, which the script does NOT normalise, so rewrite it as `YYYY-MM-DDTHH:MM:SSZ` (the created time is in the Hetzner console or the apply log; this was read from `scripts/betterstack-query.sh`, not run). The new host's NAME does not identify it: a replace keeps the server name `soleur-inngest` and the host name `soleur-inngest-prd`, so only the time floor separates the new host from its predecessor, and a wrong `--since` lets an old `noop-done` row pass:

     ```sh
     doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh \
       --since <new server created time, UTC, ...Z> --grep noop-done --limit 20 \
       | jq -R -c 'fromjson? | select(type == "object") | .dt as $dt
           | (.raw | if type == "string" then (fromjson? // null) else null end)
           | select(type == "object" and .SYSLOG_IDENTIFIER == "inngest-cutover-flip")
           | {dt: $dt, host_name, m: (.message | if type == "string" then (fromjson? // null) else . end)}
           | select(.m.reason == "noop-done" and .m.flag == "done")'
     ```

     `raw` is double-encoded, and the flip unit's `message` is a JSON object that Better Stack may hold either parsed or as a string, so the filter decodes it second if needed (modelled on `_fsm_own_rows` in `scripts/cutover-inngest.sh`; it was checked against synthetic rows, not live ones). The "Find the host life" recipe above decodes the boot-stage rows (`.marker` and `.stage`), not these. Accept ONE row with ALL of: tag `inngest-cutover-flip`, a `dt` at or after the new server's created time, and a message that is a JSON object with `reason` `noop-done` and flag `done`. The first post-boot row always emits; allow 10 minutes after `bootstrap-done`. A second, independent witness is the unit's phone-home row (the script dual-emits every non-throttled `noop-*` tick through the curl-direct channel): `--grep cutover-flip-noop-done` and decode with `fromjson? | .raw? | fromjson? | select(.marker == "SOLEUR_INNGEST_NOOP" and .stage == "cutover-flip-noop-done") | "\(.dt) \(.host) \(.detail)"`. It is emitted by the same code path as the tagged row (read from `inngest-cutover-flip.sh`); that it is queryable this way is UNVERIFIED (not run against Better Stack). If ONLY the phone-home row exists, the flip token's READ is proven and the gap is Vector shipping, not the token: wait and recheck rather than choosing a second replace (`op=resume`'s own G3 refuses until a tagged row from the new server exists, so it cannot be dispatched past this). If neither row exists, treat it as step 4.
  4. Abort rule: no such tagged JSON row and no phone-home row, or the only tagged rows are plain doppler error text or `unexpected-exit`, means STOP and do not dispatch `op=resume`. The liveness gates (G3 for `op=resume`; G3.7 of the since-retired `op=arm` counted the same way) count any row carrying the flip unit's tag, a doppler auth-failure line included, so they pass on error rows and do NOT catch a dead flip token; a resume would park the flag at `flushed`, which `op=resume`'s own G1 rejects as in-flight, stranding the only re-entry. Stopping is not free: the scheduler stays dark until the rotation, the second replace (15 to 60 minutes plus approval) and a passing step 3 are all done, and each needs the owner present. The runbook's own limits apply to that wait: a dashboard approval older than 23 hours is archived and abandoned (the sweeper, #11211, is not built), and a failed Stripe `invoice.payment_failed` send during the window is retried by Stripe, because the route releases the dedup row and returns 500 (see "Event sends during the window"; the retry window is not measured). So the moment the stop is chosen, run the replay check from "Window controls" and have the founder re-click whatever it finds inside the 23-hour window (a re-click replays the same event id), and start the recovery (the owner-run flip rotation plus the gated replace, route 1 below) without waiting for a quiet period.
  5. If the step 3 row exists, dispatch `op=resume` (a fresh owner go), then confirm a JSON row with `reason` `flushed-resume-no-reflush` and flag `done`. If neither that row nor an `unexpected-exit` row appears within 10 minutes, treat the unit as not ticking: do not re-dispatch `op=resume`; read the `SOLEUR_INNGEST_SERVER_PROBE` row (it carries `server_active` and `cutover_flag`) before choosing a route.
  6. If `unexpected-exit(from=flushed)` rows repeat, the flip write is rejected: the flag stays `flushed` and the server is already started. Do NOT re-dispatch resume (its G1 refuses `flushed`). The only route is the same owner-run rotation plus the gated replace (route 1 below, which the one-replace hold covers), on the expectation (UNVERIFIED) that a replaced host re-enters `flushed` and completes to `done` (the flag lives in the Doppler config, so a replaced host inherits `flushed`). Decision rule: that replace STOPS the working scheduler for the window above (15 to 60 minutes plus approval), and the cost of waiting is that the flip FSM cannot reach `done` and the LUKS key-continuity probe stays silent (each tick fails, nothing alerts); any user-visible cost beyond that is UNKNOWN. So do not replace in a hurry: pick a low-traffic window, do the "Window controls" first, and weigh a stuck FSM that does not stop the serving scheduler against 15 to 60 minutes of none.
  7. If a single `unexpected-exit` row is followed by `noop-aborted` rows, the flag is `aborted` (the script writes it best-effort when it exits unexpectedly). That is the KNOWN DEAD END recorded in `scripts/cutover-inngest.sh` (op=resume, G1 accepts `done` only; `op=arm` was refused by G3.7 while the flush latch stands and is now retired, #9927 item 8): there is no dispatchable path forward and a replace does not obviously help, because the replaced host would inherit `aborted` from Doppler. STOP and escalate to the CTO for a flag repair; do not improvise a flag write. Whether a replace recovers `aborted` is UNVERIFIED.
- **State to dispatch matrix (after a partial failure).** Every route below is production-mutating. "Dispatch" is `gh workflow run apply-web-platform-infra.yml -f apply_target=<x>` and needs the owner's fresh in-session go. For `inngest-host-replace`, first do "Before any replace, rehearse" below: the hold, its exceptions, and the look-up for hold issues. An open hold issue stops the replace, not the rehearsal. The rehearsal is `-f confirm=REPLACE-INNGEST-HOST -f plan_only=true -f reason="rehearsal"`: when every check passes, it prints the full command, server id included. "Owner-run" is a local apply the owner runs under their own Doppler credentials (commands below); it is not delegable. The gate outcomes come from a synthetic plan JSON, not a live plan. The recovery read for the dispatch routes is `stock_recovery_report` in the apply run's log.

  | State after a partial failure | Plan shape | Route that passes | Who |
  |---|---|---|---|
  | Aborted before any destroy (budget step, preflight, gate) | unchanged | Re-dispatch `inngest-host-replace` (with `-f confirm=REPLACE-INNGEST-HOST -f expected_inngest_server_id=<id the rehearsal printed>`) | Owner go |
  | Attachment or network destroyed, server still present (or the server tainted in state, same plan shape) | server `-/+`, dependents `create` | Re-dispatch `inngest-host-replace` (with `-f confirm=REPLACE-INNGEST-HOST -f expected_inngest_server_id=<id the rehearsal printed>`) | Owner go |
  | Server destroyed, boot-token delete failed (Doppler error) or the apply interrupted or cancelled after the server destroy | boot token `-/+`, server `create` | Neither dispatch (`inngest-host` aborts `doppler_touched`; `inngest-host-replace` aborts `server_not_replaced`). Run the owner-run token apply, then follow the row below | Owner-run only |
  | Token(s) partly created (boot absent or flip absent), server absent | token `create`, server `create` | Dispatch `inngest-host` | Owner go |
  | Both tokens in state (`no-op`), server absent (stock, cap or Hetzner error) | server `create` | Dispatch `inngest-host` (`inngest-host-replace` refuses with `server_not_replaced`) | Owner go |
  | Host exists, and the flip token is revoked or rejected, or the write guard refused a flip-token value | tokens `no-op` | Held, the rotation too, by the one-replace hold at the start of "Before any replace, rehearse", unless its exception applies. Then: owner-run flip rotation, then `inngest-host-replace` straight away. Re-dispatching alone re-embeds the dead key. A host that never armed for ANY OTHER cause is not fixed by rotation: remove that cause, then take the first row | Owner-run, then owner go |
  | Pending replace, host lost out of band | boot token `-/+` | The same owner-run token apply, then `inngest-host` | Owner-run, then owner go |
  | Flag `aborted` after an `unexpected-exit` (step 7 above) | tokens `no-op`, host present | No dispatch and no owner-run route known: STOP and escalate to the CTO (a replace does not obviously help, UNVERIFIED) | CTO call |

  The two owner-run commands below use the post-cutover Tier-B form, not the single-loader form the rulings first quoted. Canonical form and rationale: [`infra-credential-tiers-8209.md`](./infra-credential-tiers-8209.md), section "Local Terraform invocation". A state-writing apply needs the Tier-B R2 state pair exported first, because the `prd_terraform` pair is read-only after O5b and its `PutObject` 403s mid-apply. The exact failure point of the OLD single-loader form is UNVERIFIED (not run): at best it stops at provider authentication before any mutation; at worst the Doppler token is created or destroyed and the state write then 403s, leaving a rotated flip key that Terraform state does not hold, and the next replace dispatch re-embeds the OLD key. Which loader supplies the Doppler provider credential after the Tier-B eviction (`DOPPLER_TOKEN_TF` is a Tier-B name) is read from that doc, not run. Run from the repository root, under the owner's own credentials:

  Owner-run token apply:

  ```bash
  export AWS_ACCESS_KEY_ID=$(doppler secrets get TF_STATE_AWS_ACCESS_KEY_ID -p soleur-infra-privileged -c prd --plain)
  export AWS_SECRET_ACCESS_KEY=$(doppler secrets get TF_STATE_AWS_SECRET_ACCESS_KEY -p soleur-infra-privileged -c prd --plain)
  terraform -chdir=apps/web-platform/infra init -input=false
  doppler run -p soleur-infra-privileged -c prd --name-transformer tf-var -- \
    doppler run -p soleur -c prd_terraform --name-transformer tf-var --preserve-env -- \
    terraform -chdir=apps/web-platform/infra apply \
      -target=doppler_service_token.inngest -target=doppler_service_token.inngest_flip
  ```

  Owner-run flip rotation (held together with the replace: first do "Before any replace, rehearse" below; same prefix and exports, only the apply arguments change):

  ```bash
  doppler run -p soleur-infra-privileged -c prd --name-transformer tf-var -- \
    doppler run -p soleur -c prd_terraform --name-transformer tf-var --preserve-env -- \
    terraform -chdir=apps/web-platform/infra apply \
      -replace=doppler_service_token.inngest_flip -target=doppler_service_token.inngest_flip
  ```

- **Owner-only, production-mutating routes** (CTO N4; no dispatch exists for them, `ci-ssh-token-replace` is the precedent for building one). The one-replace hold at the start of "Before any replace, rehearse" covers routes 1 to 3, the rotation included:
  1. Rotating the flip token alone: look for the hold before the rotation, because a hold found later leaves a dead flip token. Then the owner-run flip rotation above, then the gated host replace straight away. The `inngest_host_replace` dispatch re-embeds the EXISTING flip key unchanged.
  2. Recovering from a revoked flip token: the same route (re-dispatching the replace alone re-embeds the dead key). Unverified on a live host: a revoked token fails `doppler run` before the script starts, so there is no FSM marker and a mid-FSM rollback is dead. The `op=resume` liveness gate does not catch it (nor did the retired `op=arm` one; they count the unit's tagged error rows as audible); after `done` it is unalarmed (follow-up #11820).
  3. Recovering from a guard refusal (signals: an `inngest-doppler-write-REFUSED` row and no `provision-unit-armed` row): the same route; re-dispatching alone repeats the refusal. The guard message names neither token, so if the refusal repeats after the flip rotation, rotate BOTH: add `-replace=doppler_service_token.inngest -target=doppler_service_token.inngest` to the flip rotation command, then the gated replace.
  Cost and decision rule for routes 1 and 2: on a host that is already in `done` and serving, a revoked or rotated flip token costs a flip FSM that only the silence alert watches (it emails when no JSON row arrives for 15 minutes) and a silent key-continuity probe, not user traffic (any further cost is UNKNOWN), while the cure replaces the working scheduler and darkens it for 15 to 60 minutes plus approval. Choose a low-traffic window, run the "Window controls" first, and do not treat a dead flip FSM on a serving host as an emergency replace. Pick the window BEFORE starting the rotation, because the rotation and the replace must follow each other straight away (below).
  Rotating the flip token alone leaves the RUNNING host's flip file holding a dead key until the host is replaced, so the flip FSM is dead in between: do the host replace straight away. A leak response (revoke before replace) briefly leaves the old host with a dead boot token; order it per the same route.
- **A flip-token defect also silences the LUKS key-continuity probe.** The probe (`luks_key_probe_tick`) is called only from the flip unit's terminal `noop-*` arms, so a flip unit that cannot start, or that fails every tick, emits no probe row. The silence alert (`inngest_cutover_flip_silent`, #11820) now emails on that silence when the unit fails before the script's first emit (a revoked or invalid token), and on a boot-time flip-write abort that leaves no JSON row; it does NOT see a failure that reaches the script's `emit_state`, because those still write JSON rows. The detectors of a missing `provision-unit-armed` row stay pull-based (the owner's step 2 above, follow-through and operator scripts).
- **What an agent may verify, read-only.** (1) The conclusion of the `inngest-userdata-budget` check on the head commit (a PR-visible policy check, not a merge gate; the Go-condition above says what that means). (2) The per-instance `provision-unit-armed` row, by the "Find the host life" recipe above. (3) The step 1 plan check: the `access` lines of the two token resources in `apps/web-platform/infra/inngest-host.tf` on the dispatch SHA (`read` for `inngest`, `read/write` for `inngest_flip`), and the plan lines when a plan output is at hand; the replace gate enforces the same two values at plan time. (4) The offline rehearsal suite, `bash apps/web-platform/infra/inngest-provision-rehearsal.test.sh`, which an agent may run. Everything else on this page (the dispatch, the owner-run applies, `op=resume`) is the owner's go.
- **Pre-go rehearsal (owner option, a Hetzner write the owner authorizes; nothing here authorizes it).** The rehearsal root is `apps/web-platform/infra/inngest-provision-rehearsal` (its offline suite is in the list above; the boot itself is the Hetzner write). Booting it first proves Hetzner accepts the real payload at the real size, the guard and flip write precede `provision-unit-armed`, the bootstrap installs the flip trio, the drop-in parses under real systemd, the flip unit emits its `noop-*` liveness row, and boot-token consumers run on a read token. It does NOT prove the Doppler write from the `ProtectSystem=strict` sandbox (cutover FSMs are inert there) or override order (the rehearsal's flip file holds its read token; CI's real-systemd check covers order). It also does not prove that a DISTINCT flip token reaches the flip unit or that Doppler rejects a boot-token write: the rehearsal root aliases both tokens to one read-only token, so no environment shows the capability inversion before the first replace (step 1's plan check is the cover).

### Replace duration, and what happens to events during it

Measured from the repository's own records on 2026-10-18 (no estimate is used where a measurement exists):

- **Clean path, 2026-09-27** (`apply-web-platform-infra.yml` run 36327637204, `inngest-host-replace`): apply started 14:55:00Z and
  finished 14:57:37Z (about 2.5 minutes); the server was created at 14:56:48Z; Better Stack shows `runcmd-entered` 14:57:36Z and
  `bootstrap-done` 14:58:07Z, so **79 seconds from server creation to `bootstrap-done`**. The host then refused to start the
  scheduler on the inherited `done` (`inngest-server-start-REFUSED` at 14:57:59Z). `cutover-inngest.yml` `op=resume` run 36327875467
  was dispatched at 14:59:05Z, waited for the environment approval, started at 15:29:31Z and finished at 15:29:49Z. Apply start to
  resume done: **34 minutes 49 seconds, of which about 30 were approval latency**. A green apply does not mean the scheduler is
  serving.
- **Incidents:** about 59 minutes on 2026-09-22 (private-NIC race, a second replace, then `op=resume`) and about 76 minutes on
  2026-09-17 (inherited `done`, two replaces). Plan for **15 to 60 minutes plus owner approval latency**; the window can outlast that
  if the owner is away when a failed replace needs a fresh go.
- **Queue state survives.** The Redis AOF volume is retained by omission and the destroy-guard asserts zero deletes. After the
  2026-09-17 76-minute gap each missed cron tick fired **exactly once** on resume (ADR-100, addendum of 2026-09-19): do not re-fire
  missed ticks by hand.
- **Event sends during the window.** `sendInngestWithRetry` makes three attempts with 0.5 s then 1 s backoff, then throws
  (`apps/web-platform/server/inngest/send-with-retry.ts`). What each caller does with the throw (code read 2026-10-18):
  GitHub-push and Resend-inbound webhooks release their dedup row and return 500 so a redelivery is processed (GitHub does not redeliver by itself, so the failed deliveries of the **customer** App are redelivered on the owner's go, within 3 days: `origin-tls-strict-flip.md`, "After any 525/526 window", says where and by whom); `schedule-reminder` returns
  the retryable 503 only for connection refusal today (this PR extends it to timeouts and TLS causes), and otherwise 502, so the
  caller must re-arm; the dashboard send path returns the retryable 503 `enqueue_unavailable` (`Retry-After: 5`) after a bounded retry, keeps the draft and the approval row, and a founder re-click replays the same event id (`agent-spawn-<actionSendId>`) for up to 23 hours (#10543, fixed in PR #11208); an approval older than 23 hours is archived and abandoned, and the sweeper that would re-dispatch it is tracked as #11211; the Stripe `invoice.payment_failed` route releases the dedup row and returns 500 so Stripe redelivers (`apps/web-platform/app/api/webhooks/stripe/route.ts`, `op: inngest-send-payment-failed`; #10542, closed 2026-10-20), so a failed send in the window is retried by Stripe within its retry window (not measured). The quiesce op below covers reminder arming only, so it does not stop a dashboard send; #10543 fixed was a hard precondition of any replace go, as the terminator-journal change (PR #10975) records, and a send that fails during the replace window now surfaces a 503 the founder can re-click rather than a silently archived draft.
- **Window controls:** a low-traffic dispatch; the `cutover-inngest.yml` quiesce op; and a replay check afterwards (rows in
  `action_sends` without a spawn, Stripe dedup rows without a CFO draft). For the `action_sends` half an agent can use the
  predicate of `QUERY` in `scripts/followthroughs/dispatch-recovery-sweeper-11211.sh`, read-only: select `s.user_id` and
  `s.clicked_at` instead of the counts, and leave out its last condition, which hides clicks of the past hour. Whether the quiesce flag reaches the container without a
  redeploy is unverified, so use the existing op and do not assume a mechanism.
- **Not measured:** how a step HTTP call in flight when the scheduler goes away is re-driven (presumed at-least-once). Check
  non-idempotent steps before A1.

**The liveness gate at the end of the apply job (#12708).** Since #12708 the `inngest_host_replace` job does not end at
"apply succeeded": a post-apply step polls Better Stack for up to 20 minutes for the first `SOLEUR_INNGEST_SERVER_PROBE`
row carrying the NEW server's `instance_id` (the pin exists on `scripts/inngest-host-state.sh` as `--instance-id`; the
destroyed host's rows stay inside any lookback window and would otherwise mask the replacement's silence). A job that ends
**red at "Post-replace liveness gate"** means: the host exists and the apply was clean, but the host is not emitting —
the born-dark class of #12695, read at ~20 minutes instead of ~17 hours. Read the `SOLEUR_INNGEST_BOOT_STAGE` rows for
the new `iid` for the first failing stage (`isolation-check-FAILED` names the offending secret in its `foreign=` detail,
#12707), then follow the failure-stage guidance in [§ Stages](#stages). A last-read `rc=6` in the step output is an
instrument fault (Better Stack/Doppler read path), not a host verdict — and if the window ends with NO verdict read at
all (every read rc=6/124), the step summary says so explicitly rather than claiming the host dark. One strictness to
know before reading a red gate as dead: a host whose metadata read failed emits its probe rows with
`instance_id=unknown`, which can never satisfy the pin — the gate reports dark on what may be a live, unidentified
host. That direction is deliberate (an unidentified row is not a per-host liveness claim), and the BOOT_STAGE rows
still distinguish the two cases. The job timeout rose 20 → 40 minutes to hold the
window; the gate itself is what changed, not the dispatch.

### Reading `tls-health` without SSH

The Inngest host emits one `tls-health` row every 5 minutes. Read the newest rows (needs the `prd_terraform` read credentials; a bare
shell exits 3, which means nothing was queried):

```
doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 15m --grep stage=tls-health --limit 3 \
  | jq -R -r 'fromjson? | .raw | fromjson? | select(.stage == "tls-health") | .detail'
```

The expected healthy shape contains `listener=1`. The `raw` column is double-encoded JSON, so decode before matching, and select on the
decoded `stage` field: `--grep` is an unanchored substring match that also returns any row *quoting* the string. For anything longer
than a few hours pass `--limit 1000` or more; the default of 100 silently keeps only the newest ~8 hours at this cadence.

| Field | Meaning and what to do |
|---|---|
| `unit`, `nrestarts` | state and restart count of `soleur-inngest-tls.service`; rising `nrestarts` means the listener is flapping |
| `fetch_rc` | exit code of the key and certificate fetch from Doppler: `0` ok, `91` runtime directory setup, `92` temp directory, `93` key fetch from Doppler, `94` certificate fetch, `95` key does not match the certificate, `96` install failed |
| `bind`, `listener` | `listener=0` means nothing is bound on `:8443`; this also emits the crit marker `SOLEUR_INNGEST_TLS_REFUSED` (reasons `listener_down`, `cert_expiring`), which the existing `monitor_send_failed` alert pages on |
| `served_sha256`, `cert_sha256` | the fingerprint the live handshake returns and the one on disk; they must be equal, and equal to the Terraform certificate (A1 compares them) |
| `notafter_days` | days to expiry; about 3650 after the host replace; under 90 pages |
| `legacy_8288_packets`, `tls_8443_packets` | cumulative nft packet counters **since boot**. Only the **delta from the baseline row** means anything; a non-zero legacy value before the flip is normal |
| `nft8443_sha256`, `nft_rules` | fingerprint of the `8443` lines and a rule count, used as the measured nftables re-read |
| `boot_id` | first 8 characters of the kernel boot id; a change means a reboot, the counters reset and the soak clock restarts |
| `tls_proto`, `tls_kex` | (#13778) negotiated TLS protocol (`TLSv1.3`) and KEX group (`X25519MLKEM768`) extracted from the single `openssl s_client` handshake between `-----END CERTIFICATE-----` and `Verify return code:` (`unknown` when `listener=0`) |

To verify end-to-end web-container wire KEX against `10.0.1.40:8443` without SSH (#13778), query `pqc_inngest_kex_probe` emitted post-swap by `ci-deploy.sh` on both web hosts:

```bash
doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 24h --grep 'pqc_inngest_kex_probe' --limit 100 \
  | jq -R -r 'fromjson? | .dt as $t | .raw? | fromjson? | select(.SYSLOG_IDENTIFIER == "ci-deploy") | "\($t) \(.host_name // .host) \(.message)"'
```

Expected healthy line on both `soleur-web-platform` and `soleur-web-2`: `pqc_inngest_kex_probe target=10.0.1.40 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok`.

Dead-emitter detection is the soak probe's gap check (a stretch over 400 seconds without a row) and the monthly certificate
days-left follow-through. Nothing pages on a missing row by ruling.

Two reads the crit marker does not cover: a listener that is bound but not serving shows only in the periodic row (`listener=1` with an
empty `served_sha256`, or `served_sha256` different from `cert_sha256`); and a **missing `cert.pem`** reads as `notafter_days=0` and
`reason=cert_expiring` (the day count is computed from an empty date), so a page with `notafter_days=0` and `fetch_rc` other than `0`
is a certificate that was never installed, not an expiry. The refusal-marker page route (`monitor_send_failed` reading Vector
Source 2 on the Inngest host) is asserted by source-text guards only; no PRIORITY-2 row from that host has been read back, so treat
the first one as the proof and read it after A1 (`JSONExtractString(raw,'PRIORITY') = '2'` for the Inngest host's `host`).

### Reading `selfgate_failed`

One failed host-side gate is one line. Read it with the `INNGEST_LINK: class=` query above, `--grep` narrowed to the class and `--since` wide enough to
cover the failed deploy (the default `--since 1h` silently misses an older deploy; `--since` takes `Nh`, `Nm`, `Nd` or an ISO-Z time):

```
doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 24h --grep 'class=selfgate_failed' \
  | jq -R -r 'fromjson? | .dt as $t | .raw? | fromjson? | select(.SYSLOG_IDENTIFIER == "ci-deploy") | "\($t) \(.host_name) \(.host) \(.message)"'
```

```
INNGEST_LINK: class=selfgate_failed level=error rc=<n> http=<ddd|none> attempts=<n> phase=<token> tcp=<n> tls=<n> verify=<n>
```

The `dt` and host this prints are the failing row's own: use that `dt` as T for every read below, and read the host before reading that host's other rows.
**An empty result is not a pass and not a reason to re-flip.** The shipper may have lagged or the window may be wrong: widen `--since` once. For a failed **flip** an
empty read means STOP and ask the owner for the shipper check: do not fall back to "read the state key instead", because for a flip the revert normally erases it (next paragraph).
Do not re-flip on the run-log reason alone.

**Where the stage is printed.** `phase` is carried in three places, and only the first has the other fields. (1) This Better Stack event: `rc`, `http`, `attempts`,
`phase`, `tcp`, `tls`, `verify`. (2) The deploy state key `inngest_link_selfgate_phase` (one of the seven tokens below, written by `write_state` through a closed-enum
check, so an out-of-enum value reads `invalid`; the key is ABSENT unless the https self-gate failed). The key is the LAST deploy's state and is visible in two places only:
(a) the release run's log, where `web-platform-release.yml` prints the whole state body (`jq .`) when ci-deploy.sh exits non-zero, and (b) `/hooks/deploy-status` while no other
deploy has run on that host. Any later deploy rewrites the state (`write_state ... running` at its start) and erases the key. Read (b) with the HMAC call in
`plugins/soleur/skills/postmerge/references/deploy-status-debugging.md`, section "Call Pattern" (no SSH). **web-2:** web-1 answers that hook, and when web-1's last deploy fanned out
its whole status, including this key, sits under `.peers["<web-2 private ip>"]` of web-1's body (`peers_json()` in `cat-deploy-state.sh`); the release run prints a failing peer's
body too. The key appears there only once web-2 itself runs the new `ci-deploy.sh`. (3) NOT the flip run log: `inngest-link-flip.yml` polls through
`.github/actions/dispatch-web-redeploy/track.sh`, which prints only `reason=` and `exit_code=`, so a failed flip run shows the constant reason without the stage.
**For a failed flip the Better Stack event row is therefore the ONLY record.** The workflow's `Revert to http (best effort)` step redeploys the fleet and every host rewrites its
state: on 2026-10-23 the failure row was at 15:24:42Z and the revert rows at 15:26:10Z (web-1) and 15:26:44Z (web-2), so about two minutes later both hosts had begun a new deploy, which erases the key (the revert is best-effort and can end `REVERT-INCOMPLETE` or be cancelled, so a given run may leave the key: read Better Stack first), and in that run
nothing had printed it (evidence file, "Better Stack rows read on 2026-10-23").

Every field is a fixed token or an integer; the event never carries a URL, an address, certificate text or curl's own error message. The gate makes
`attempts` tries of one curl each (three by default) and passes only on curl exit code 0 with HTTP 200 against the pinned file; nothing here changes that.

| Field | Meaning | Reading rule |
|---|---|---|
| `rc` | curl's exit code on the LAST attempt | The same wire event can print a different `rc` on a different curl build (52 on curl 8.5.0, 56 on 7.81 and 8.23), so decide the stage from `phase`, not from `rc`. `rc` is needed only to tell 7 (refused) from 28 (a drop) when `tcp=0`, and for the `unknown` decode below. |
| `http` | the HTTP code of the LAST attempt, only when it was a three-digit number, else `none` | `000` means curl got no HTTP status. `http=200` with `phase=request` is a 200 header whose body was cut short: not healthy. It is not rc 18 only: rc 18 was measured on curl 8.5.0, rc 56 (a close without `close_notify`) and rc 28 (the body stalled until `--max-time`) on curl 8.23.0, and all three print the same line. |
| `attempts` | how many attempts ran | The denominator for `tcp` and `tls`. |
| `phase` | the stage the LAST attempt reached, one of seven tokens below | Describes the last attempt only. |
| `tcp` | how many of ALL attempts connected TCP, 0 to 99 | Compare it with `attempts`; an attempt whose timer field could not be read adds nothing. |
| `tls` | how many of ALL attempts printed a non-zero TLS handshake time, 0 to 99 | Compare it with `attempts` and `tcp`. Every measured rc 60 and rc 77 row printed `time_appconnect` 0.000000 (the curl 8.5.0 table in the evidence file, and the rc 60 rows measured on 8.23), so `verify` and `ca_file` lines read `tls=0` as well: `phase` and `rc` separate them from `handshake`. |
| `verify` | 0 unless `phase=verify`; then curl's certificate verification result of the last attempt, clamped to 99 | See the `verify` reading rule below. |

| `phase` | The last attempt | Typical `rc` | First read with no SSH (below) | Retry |
|---|---|---|---|---|
| `connect` | no TCP connection: the listener refused, a firewall dropped the packets, or nothing answers | 7 (refused), 28 (a drop; `tcp=0`) | the Inngest host's `tls-health` rows for the window: `listener`, `nrestarts`, `bind` | Transient only if `nrestarts` rose in the window; read `tls-health` first. A deterministic cause fails the same way on a re-flip, and a re-flip needs the owner's per-command go (A3). |
| `handshake` | TCP connected and no TLS handshake time was printed (a terminator crash loop, plaintext on the TLS port, a stalled handshake; the rcs measured are 35 and 28). The classifier also files rc 58, 83 and 51 with a non-zero connect time here, not under `ca_file`: those were not measured, so `handshake` with an rc outside 35 and 28 is not evidence of a terminator fault | 35, 28 | the same rows: `unit`, `nrestarts`, `listener` | As `connect`. |
| `verify` | TLS was rejected at certificate verification: the served certificate does not verify against the candidate CA file (curl printed no handshake time, so `tls=0`, measured on every rc 60 row) | 60 | the `verify=` value, then the `verify` reading rule below: the `tls-health` fingerprints are both Inngest-host values and cannot show the pinned side | Deterministic until the served certificate or the CA value Doppler holds changes; a re-flip repeats it. STOP: do not re-mint, re-publish or re-flip on this line alone. |
| `ca_file` | curl could not use the candidate CA file it was handed | 77 | nothing earlier in the same deploy: `class=ca_invalid` and `class=write_failed file=ca_candidate` return before the gate runs, so a `ca_file` event means they did not fire and the validator already accepted the bytes (`write_failed file=ca` and `file=link_env` come AFTER the gate and say nothing about it). The CA value in Doppler `soleur/prd` is an owner read, not a no-SSH read; this is not a listener problem | Deterministic until the CA file is right; do not re-flip before the cause is read. |
| `request` | TLS completed and verified, no HTTP response came back | 56, 52, 28, 1, 18 | the same `tls-health` rows (`unit`, `nrestarts`, `listener`), which describe the terminator only: no field shows its upstream on `127.0.0.1:8288`. The read-only `/hooks/inngest-tls-handshake` call (see "Calling the handshake hook (A2)" above) repeats the gate's own request against the INSTALLED CA file, so it adds nothing while the gate is failing, and after a failed gate it returns `verified_rc=77` only while the installed CA file is still the empty placeholder (a host that has never completed an https deploy; a host holding an older valid CA answers against that file): that is not a verdict on this event | Do not re-flip on `phase=request` alone: unchanged `tls-health` is not a reason to expect a different result, and whether a cause is readable depends on the host's image tag (the paragraph below). Every flip attempt needs the owner's in-session per-command go (A3). A failed gate aborts that host's deploy before any container swap; the workflow's revert step then flag-absent applies and redeploys the fleet (the A3 row counts that as one swap per host). |
| `status` | TLS verified and an HTTP status other than 200 came back | 0, 18 | the `http=` value | Depends on what answers behind the terminator; read the status first. |
| `unknown` | the attempt's output could not be read (see the `unknown` decode) | 124, 2, 0 | none: the line carries no stage | Read the `unknown` decode before retrying. |

**`phase=request` means: TLS verified, no HTTP response: check the terminator and its upstream, not the certificate.** Whether the cause is readable depends on the bootstrap image
the Inngest host was created from. Read the host's `pre-zot-pull` stage row for the `boot_id` in question: it names the image tag.

- **An image whose `vector.toml` carries the terminator unit (the first tag cut after PR #10975 merged qualifies, but check the tag, not its number: `git show <tag>:apps/web-platform/infra/vector.toml` must name `soleur-inngest-tls.service`): the terminator's journal ships.** `vector.toml` Source 1 admits `soleur-inngest-tls.service` (stunnel in the foreground, `syslog = no`) and Source 2
  excludes it, so each of its rows ships once; `inngest_terminator_filter` drops only three healthy-request lines (below). Read the unit's rows around T (the failing row's own `dt`):
  `doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since <T-2m> --until <T+2m> --grep soleur-inngest-tls.service --limit 200 | jq -r 'select((.raw | fromjson?)._SYSTEMD_UNIT == "soleur-inngest-tls.service") | "\(.dt) \((.raw | fromjson?).message)"'`
  (ISO-8601 UTC; the explicit window matters because the query keeps the newest rows, and the `jq` isolates the unit's own rows: a bare `--grep` also returns PID 1 rows that merely mention the unit; `fromjson?` skips a row whose `raw` is not JSON),
  and place each row against the gate's second by its timestamp. Three decodes, from the measured stunnel 5.72 line shapes (the host's own build is not yet measured):
  1. **The upstream refused.** `LOG3 s_connect: connect 127.0.0.1:8288: Connection refused (111)`, `LOG3 No more addresses to connect` and `LOG5 Connection reset: 0 byte(s) sent to TLS, 0 byte(s) sent to socket`
     (this is the shape a real stunnel printed as `rc=56 http=000` with TLS completed): nothing was listening on `127.0.0.1:8288`.
  2. **The request reached the upstream and nothing came back.** `LOG5 Connection closed: 0 byte(s) sent to TLS, N byte(s) sent to socket` with N above 0. This row does NOT say whether the upstream closed
     or hung: with `rc=28` the gate's curl waited out `--max-time` and closed the connection itself, and the row then lands about that long after the request (measured on stunnel 5.72 with `--max-time 3`:
     rc 28 and a close row about 3 s later; rc 52 and a close row about 1 s later; rc 56 was not measured), so a long lag points at a hung upstream and a short one at a close. Read the event's `rc` and the row's lag together. A `Connection reset` row with a non-zero socket count reads the same way (not measured).
  3. **No close or reset row near the gate's window.** The rows were not shipped (an older image, Vector, or Better Stack ingest), or this host's wording differs from the fixtures. A stall is not a reason for a
     missing row: the gate's own curl ends it and decode 2 then applies. Read the unit's rows within 10 minutes either side of T: none at all means the journal is dark for that window, so the absence at T is no
     evidence about the terminator or its upstream. stunnel logs a completed handshake at LOG6, which this unit never emits, so no row cannot prove that TLS did or did not complete. Compare the `tls_8443_packets`
     counter of the `tls-health` rows across the window (flat means the gate's connection never reached `:8443` from outside; rising means it reached the terminator and the question is what happened after).
  A `LOG3 SSL_accept ...` line is a handshake-class fault on the terminator and should not coexist with `tls=3 verify=0`; read it as a separate finding.
  **Omitted by design:** the healthy `accepted connection`, `s_connect: connected` and `connected remote server` lines (the filter's three drop shapes). The dropped `accepted connection` line was the one that carried a
  peer address, so a kept close or reset row is attributed by its timestamp, not by an address, and the absence of an `accepted connection` row never means the request did not reach the terminator.
  **Baseline, not a fault:** the host's own 5-minute `tls-health` probe connects through the terminator too, so one `Connection closed` row with BOTH byte counts above 0 every 5 minutes is expected. That was
  measured against a canned-200 upstream, not the real Inngest listener: if the listener does not answer the probe's bare newline the row reads `0 / N`, the shape of decode 2, and the first 24-hour read settles it.
  **Budget (a healthy-operation bound):** count the unit's `Connection closed` rows with both byte counts above 0, plus its startup rows, and nothing else: at most 400 a day before any link flip and at most 8,000
  a day after one. 8,000 is the alarm; a second drop is asked for only at 10,000 a day sustained after the flip. Refusal rows (LOG3, `Connection reset`, the 0-byte shapes) are outage evidence and are never dropped,
  so an outage can exceed the budget without the filter being wrong (a restart loop alone, at one start every 15 to about 75 seconds, is roughly 9,000 to 46,000 rows a day against the 8,000 alarm). More than 7 startup rows (the LOG5 startup lines counted on stunnel 5.7x with a 0640 key file, the host's mode; a looser mode adds one LOG4 row; the host's build is not measured) in one boot means the unit restarted: read `nrestarts` in `tls-health` first (a `tls-health` `boot_id` is the first 8 characters of the journal's `_BOOT_ID`). A restart loop is not wording
  drift; do not touch the filter or ask for a second replace on a row count alone. The first read after a replace is a group-by-message-prefix over the first hour (a dropped class present, or more than one row per
  probe window, means the host's wording differs); then the 24-hour count, `betterstack-query.sh --since 24h --grep soleur-inngest-tls.service --limit 20000 > rows.jsonl; wc -l < rows.jsonl; jq -c 'select((.raw | fromjson?)._SYSTEMD_UNIT == "soleur-inngest-tls.service")' rows.jsonl | wc -l`
  (the first number equal to the limit means the read was truncated; the second counts EVERY row of the unit, refusal rows included, so it is an upper bound of the budget count and an over-budget read in an outage is read against the outage; zero means the journal is dark, not healthy). The clock starts at the new boot's first startup row and its baseline excludes that boot's startup rows. Over budget
  with no restart loop, or a dropped class present: fix the filter before the flip go is asked; that needs a new image and another host replace. A `SyslogIdentifier` added to the unit would route its rows through
  Source 4, past the filter; the row count is the detector.
- **An older image (the live host ran v1.1.57 on the 2026-10-25 read, and keeps it until its next replace): not shipped.** No cause is readable from Better Stack, and `phase=request` alone does not say whether the terminator, its upstream on
  `127.0.0.1:8288` or the app failed. The owner chooses between waiting for the replace that delivers the change and a one-off SSH read of the terminator's journal under `hr-ssh-diagnosis-verify-firewall`.

**Accepted residual.** No synchronous verb reads the terminator unit's state: the `/hooks/inngest-tls-handshake` response only repeats the gate's request, and the `tls-health` rows describe the unit, not its upstream.

**Delivery, in order (each step is the owner's, except the automatic chain).** (1) The merge of PR #10975 re-delivers `vector.toml` to web-1 and web-2 when the merge-triggered push apply runs (their journald and vector restart; the new unit match is inert there, and rows from every other unit pass the filter unchanged; if that apply is blocked or skipped, the web-1-only `vector-redeliver` dispatch is the fallback and web-2 keeps the old file until the next apply).
(2) An automatic mint, build and bot pin-bump PR cuts the next `vinngest-v1.x.y` tag (check that it carries the change, as above); nothing deploys. (3) The Inngest host replace, which is a production act with a typed go naming it, after the `user_data` trim (#11080) has
merged and a CI-rendered margin of at least 300 B on current `main` is read at dispatch, and #10543 is fixed. (3a) After the replace, the 24-hour row-count read above is a gate: it is read before any flip go is asked, and zero rows or an over-budget count stops the flip. (4) The resume after the replace (an environment approval). It is the exit from the stop rule above, and
the stop rule itself is unchanged: never re-flip on `phase=request` alone, and every flip needs the owner's per-command go (A3).
A real stunnel whose upstream refused printed exactly `rc=56 http=000` with TLS completed (curl 8.5.0, one measurement): a match for the shape of the
2026-10-23 event, not a cause for it.

**First read with no SSH.** The Inngest host phones its `tls-health` row home every 5 minutes, independent of the journald shipper
(see "Reading `tls-health` without SSH" above for the fields). T is the `dt` the `selfgate_failed` query above printed for the failing row (not the time the run
was dispatched or read). Widen it by 15 minutes each way and read; the line prints each row's `dt` and host so the rows can be placed against the gate's second:

```
doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since <T-15m, ISO-Z> --until <T+15m, ISO-Z> --grep stage=tls-health --limit 10 \
  | jq -R -r 'fromjson? | .dt as $t | .raw | fromjson? | select(.stage == "tls-health") | "\($t) \(.host) \(.detail)"'
```

`listener=1` with `nrestarts` unchanged across the window says the terminator was up and stable at the 5-minute samples; it does not say it was up at the
gate's second, and it says nothing about its upstream. An empty result is not a pass: confirm the query returned rows for the Inngest host first.

**The `verify` reading rule.** `verify=` is meaningful only with `phase=verify`, because curl prints 1 for several unrelated failures; the line suppresses it elsewhere.
`18`: the served certificate is a different self-signed certificate than the pinned file (the pinned file is a self-signed leaf by design, so a re-mint without a re-publish reads 18). `10`: the served certificate
expired. `1`: a name mismatch (no matching IP in the served certificate); on curl 8.23 a different certificate WITHOUT the matching IP also reads 1, because the
name check is reported first (measured), so 1 does not exclude a re-mint. `19`, `20`, `21` and any other value are unexpected: the served chain is not the designed single self-signed
certificate (a leaf issued by a CA that is not pinned read 20 on curl 8.23, measured); do not guess.

**What the `tls-health` rows can and cannot show for `verify`.** `served_sha256` (the live handshake) and `cert_sha256` (the file on disk) are both measured on the
Inngest host, from the certificate in `soleur-inngest/prd`. The gate's candidate CA is the `INNGEST_TLS_CA` value in `soleur/prd` that this deploy read (from the
deploy snapshot, else from Doppler) and decoded; the Terraform `doppler_secret.inngest_tls_ca` writes it as the base64 of the same certificate. Equal `served_sha256`
and `cert_sha256` therefore say only that the Inngest host is self-consistent, and they stay equal after a re-mint whose new certificate was never re-published to the
Doppler value the web hosts read: that is exactly the `verify=18` case. No event carries the fingerprint of the candidate or of the pinned file the web hosts have
installed (the A1 row says the same: no emitter reports a CA fingerprint). Only an owner read of the Doppler `INNGEST_TLS_CA` fingerprint against the Terraform
certificate's reads the pinned side, and this section's no-SSH reads do not include it. **STOP rule: `phase=verify` alone licenses neither a re-mint, nor a
re-publish, nor a re-flip.** Read the pinned side first; a re-flip needs the A3 per-command go.

**The flapping rule.** `phase` is the last attempt; `tcp` and `tls` cover all of them. When `tcp` or `tls` is neither 0 nor `attempts`, or when `phase` contradicts the counts
(for example `phase=connect` with `tcp` at least 1, or `phase=handshake` with `tls` at least 1), the attempts did not all behave alike: read the line as an unstable listener, not as the last token alone.
A count below `attempts` is not proof of a restart: an attempt that hung (`rc=124`) or printed nothing adds to neither counter, so it lowers both without any listener change. Confirm a restart from the Inngest host's `nrestarts` in `tls-health`, never from the counts alone.

Three worked lines (each is the line the suite's flapping fixture prints, row S4; the attempt sequence in brackets is that fixture's):

- `rc=56 http=000 attempts=3 phase=request tcp=2 tls=2 verify=0` (reset after the request, refused, reset after the request): the first and the last attempts completed TLS and got no HTTP response, the middle one was refused.
- `rc=7 http=000 attempts=3 phase=connect tcp=1 tls=1 verify=0` (reset after the request, refused, refused): the last attempt was refused, as was the one before it; only the first connected, and it completed TLS but got no HTTP response, so it was not a good attempt.
- `rc=35 http=000 attempts=3 phase=handshake tcp=2 tls=1 verify=0` (refused, reset after the request, closed during the handshake): the first was refused, the second completed TLS and got no HTTP response, and the last connected TCP and was closed before the TLS handshake finished.

A steady line has `tcp` and `tls` both equal to `attempts` (`request`, `status`), `tcp=attempts tls=0` (`handshake`, and also `verify` and `ca_file`, which print no handshake time: `phase` and `rc` tell them apart) or both 0 (`connect`).

**The `unknown` decode.** `unknown` is never a stage and `tcp=0 tls=0` beside it does NOT mean connect failed: an attempt whose output was unreadable counts nothing.
`rc=124`: the `timeout 20` wrapper killed curl, so curl printed nothing (a hang; this wins over any good timers). `rc=2`: curl 8.23 with a MISSING CA file prints a usage
error and no output (measured; curl 7.81 and 8.5.0 print `rc=77` for a missing file, read as `ca_file`, and an EMPTY or garbage file prints 77 on every build measured, so rc 2 does not point at an empty placeholder). `rc=0` with `phase=unknown`: the write-out line was not in the expected four-field shape,
which means the curl output format changed; file it, do not retry.

**Proof limits.** The profiles were measured against local servers on curl 7.81, 8.5.0 and 8.23, but not every row on every build (evidence: `knowledge-base/project/specs/archive/20261024-023954-feat-one-shot-inngest-selfgate-phase/curl-w-measurements.md`,
whose last column says which): the real stunnel rows, the truncated body (rc 18) and the firewall drop are 8.5.0 or unrun elsewhere; the host's own curl was not read. The suite compares the double with real curl for six cases (closed port, accept and close, a pinned-certificate mismatch,
TLS then a clean close, 200, 502); the resolver suite's real-curl rows ran 6 of 6 against curl 8.5.0 (the Ubuntu 24.04 userland) in a container on 2026-10-23, including the pinned-certificate mismatch and the check that the phase the real function emits equals the stub's, at commits `4500ff682c` (274 passed) and `c2ac316a14` (281 passed); an earlier 252-passed run predates the fix commits and is not proof of the shipped code; the same rows also ran on the dev host's 8.23. The hang phases (5 s and 10 s timers), a TCP reset, an empty CA file and a truncated body are stub-only in the suite (measured once in the evidence file, not compared against real curl) and rc 58, 83 and 51 were never measured.

### Certificate expiry and rotation

The certificate is valid for 10 years with no rotation cron (`early_renewal_hours` is forbidden — it would plan a replace that `prevent_destroy` blocks and fail every later merge apply once inside the window); the warning is `notafter_days < 90`.

**Zero-downtime 3-PR crypto-agile rotation (#13778, aligned with ADR-346):** `_inngest_link_validate_ca` in `ci-deploy.sh` admits 1 or 2 non-expired, `CA:FALSE`, IP-only (`IP Address:10.0.1.40`) leaf certificates with distinct DER SHA-256 fingerprints and distinct Subject DNs (`<= 16 KiB` decoded / `<= 24000` base64 chars, sizing ahead for future ML-DSA / hybrid leaf certificates). Rotation therefore keeps HTTPS enabled continuously, never falls back to plaintext `:8288`, and never lifts `prevent_destroy = true`. Always start rotation well before the outgoing certificate's expiry so `-checkend 0` never rejects an overlap bundle during Step 2 or Step 3.

> **Boot-fatal guard:** NEVER add `INNGEST_TLS_KEY_NEXT` or `INNGEST_TLS_CERT_NEXT` to `soleur-inngest/prd`. The `soleur-inngest` boot isolation allowlist (`inngest-host.test.sh` 13-secret pin) fails closed on any unexpected secret name in `soleur-inngest/prd`. Keep `*_next` resources in Terraform state only and update the existing `INNGEST_TLS_KEY` / `INNGEST_TLS_CERT` Doppler secrets in place during PR 2.

1. **PR 1 — Mint `*_next` in Terraform state & publish 2-cert CA overlap (`soleur/prd`):**
   - Add `tls_private_key.inngest_link_next` and `tls_self_signed_cert.inngest_link_next` (same `IP Address:10.0.1.40` SAN, `is_ca_certificate = false`, `prevent_destroy = true`, zero `early_renewal_hours`, and a **distinct `subject.common_name`** such as `soleur-inngest-link-2027` — NEVER reuse the outgoing cert's `common_name` or OpenSSL `X509_STORE` rejects the 2nd self-signed cert with `DEPTH_ZERO_SELF_SIGNED_CERT`) to `apps/web-platform/infra/inngest-tls.tf`, and add both addresses to `apply-web-platform-infra.yml` `-target=` and `plugins/soleur/test/terraform-target-parity.test.ts`.
   - Update `doppler_secret.inngest_tls_ca` (`soleur/prd`) value to `base64encode("${tls_self_signed_cert.inngest_link.cert_pem}${tls_self_signed_cert.inngest_link_next.cert_pem}")`.
   - Merge PR 1 (per-merge CI applies the new state-only key/cert and the 2-cert `INNGEST_TLS_CA`), deploy web hosts via `web-platform-release.yml`, and verify via Better Stack (`ci-deploy` `pqc_inngest_kex_probe ... result=ok` and `INNGEST_LINK: class=resolved ... scheme=https` with timestamps strictly **after** PR 1's `apply-web-platform-infra.yml` run) that both `soleur-web-platform` and `soleur-web-2` have installed the 2-cert overlap bundle and stayed green.
2. **PR 2 — Switch `soleur-inngest/prd` leaf pair to `*_next` & roll `soleur-inngest`:**
   - Repoint `doppler_secret.inngest_tls_key` and `doppler_secret.inngest_tls_cert` (`soleur-inngest/prd`) to `tls_private_key.inngest_link_next` and `tls_self_signed_cert.inngest_link_next`.
   - Merge PR 2 (per-merge CI updates both Doppler secrets in place).
   - Deliver the new leaf to `soleur-inngest` via the sole no-SSH CI delivery path. First do "Before any replace, rehearse" below: a CTO ruling holds this replace. For a compromised key, ask the owner at once. Then rehearse with `gh workflow run apply-web-platform-infra.yml --ref main -f apply_target=inngest-host-replace -f confirm=REPLACE-INNGEST-HOST -f plan_only=true`, execute the approved `inngest-host-replace` dispatch (`-f expected_inngest_server_id=<live_id>`), then dispatch and approve `cutover-inngest.yml -f op=resume` (5–10 min scheduler window; zero active Claude crons and zero in-flight user workflows).
   - Confirm via Better Stack `tls-health` (`served_sha256 == cert_sha256` matching the `*_next` SHA-256, `tls_proto=TLSv1.3 tls_kex=X25519MLKEM768`, `tls_8443_packets > 0`), and run a post-resume `web-platform-release.yml` deploy so `ci-deploy.sh` emits fresh post-replace `pqc_inngest_kex_probe` (`result=ok`) rows on both `soleur-web-platform` and `soleur-web-2`.
3. **PR 3a / PR 3b — Collapse CA overlap & retire old state-only key/cert without orphaning:**
   - **PR 3a:** Collapse `doppler_secret.inngest_tls_ca` (`soleur/prd`) to the single `*_next` cert (`base64encode(tls_self_signed_cert.inngest_link_next.cert_pem)`), remove the old `resource "tls_private_key" "inngest_link"` and `resource "tls_self_signed_cert" "inngest_link"` blocks, and add `removed { from = tls_private_key.inngest_link; lifecycle { destroy = false } }` and `removed { from = tls_self_signed_cert.inngest_link; lifecycle { destroy = false } }` (strictly for state-only `tls_*` resources — NEVER on `doppler_secret`) while **retaining** the old `-target=` entries in `apply-web-platform-infra.yml` so Terraform plans and applies the `forget`. Merge and deploy web hosts; verify single-cert convergence via Better Stack (`pqc_inngest_kex_probe ... result=ok` on both web hosts). For a compromised key, verify zero peers still trust the old fingerprint before closing the incident.
   - **PR 3b (restore canonical names & clean up `-target=`):** Delete the two `removed {}` tombstones, add `moved { from = tls_private_key.inngest_link_next; to = tls_private_key.inngest_link }` and `moved { from = tls_self_signed_cert.inngest_link_next; to = tls_self_signed_cert.inngest_link }` (renaming the live resources back to canonical `inngest_link` with zero replacement so subsequent rotations and static address guards remain repeatable), and remove the retired `*_next` `-target=` lines (updating `terraform-target-parity.test.ts`; delete the `moved {}` blocks in a follow-up cleanup commit once applied).

**Legacy `:8288` disposition (#13778 CTO T2):** The `#10136`/`#11215` 48h soak is complete (`inngest-tls-soak-10136.{sh,test.sh}` retired), and live `tls-health` reads `legacy_8288_packets=0`. The dormant `:8288` nftables accept rule stays intact through `#13778` to preserve the emergency `### Rollback` (`inngest-link-flip.yml -f action=off`) path and `#11708` fresh `web-2` first boot; physical `:8288` removal is sequenced onto `#11708` + `#10539`. Before any `inngest-host-replace` window, verify zero active Claude crons so an emergency `action=off` rollback cannot stall behind a cron drain.

*Optional future DX optimization:* a dedicated CI reload workflow (reusing the `scripts/inngest-key-rotate.sh` control-plane reboot pattern) could replace the full `inngest-host-replace` in Step 2 without changing the 3-PR trust-anchor contract.

### Key rotation order (A5)

1. Do not start until the soak (A4) has passed: the new key must never travel over `:8288` in plaintext. The route's `guard` job refuses
   `rotate` and `converge` unless the link flag reads `1` and tracker #11215 is closed as completed.
2. Rehearse read-only first: `gh workflow run inngest-key-rotate.yml -f mode=plan -f keys=both -f reason='rehearsal'` (it binds the
   `infra-privileged` environment for the Tier-B credentials — branch policy, no required-reviewer park, see "Who dispatches what"). It runs both plan gates, reports the guard checks as booleans, refuses
   on none of them and writes nothing; expect `verdict=plan_ok` (or `plan_blocked` naming the first admission check that `rotate` would fail).
3. `rotate` is dispatched under a fresh, per-command, in-session owner go (see "Key rotation" for the lines and what the go must say);
   under the 2026-11-08 ruling an agent may run that dispatch — the `key-rotate-approval` reviewer click stays the owner's. The route
   rotates the dedicated copy (`soleur-inngest/prd`), soft-reboots the dedicated host through the Hetzner control plane, waits for it to
   serve on a new boot, rotates the app copy (`soleur/prd`), and redeploys the web fleet canary-then-prod at once. Both copies take the
   same value because the app copy is derived from the dedicated `random_id`; the event key rotates in the same window only if the owner's
   go named `keys=event` or `keys=both`. During the mismatch window step calls fail signature verification and Inngest retries them;
   `inngest.send` can fail with 401.
4. Read the evidence from Better Stack, not from `deploy-status` (that hook reads web-1; see the note in
   [Reading host state without SSH](#reading-host-state-without-ssh)): the run summary's value-free block (booleans and timestamps),
   `gh workflow run inngest-host-state.yml` reading `SERVING=yes` for the dedicated host, and a `tls-health` row with a new `boot_id` and
   `listener=1` ([Reading `tls-health` without SSH](#reading-tls-health-without-ssh)). There is no HTTP-level "old key is rejected" check
   today (#11292, non-blocking): a single-key server refuses the old key by construction, and the old value exists nowhere after rotation.
5. The owner tells their session to continue A5 (one reply, in their own words). The session reads the verdict, posts the run's evidence
   block and an `S5-A5-RELAYED: <UTC time ending in Z>` record on #10136 (`relayed-by: agent`, `owner-words:` quoting the reply verbatim,
   `owner-reply-at:`, `run=<id>`), under the provenance block. The route never posts the `S5-A5-DONE` line and an agent never writes one: the owner
   may still type it themselves, and the follow-through probe reads either. Then the A6 record; the A6 ask stays gated on A5, and is
   not made while a rotation is half-done.
   *Superseded 2026-11-02:* "The owner pastes the run's evidence block and the printed `S5-A5-DONE` line on #10136 as their own comment."
6. The legal bridge date: from 2026-11-09 the follow-through probe on #11218 also asks for A5 with the exact dispatch lines, so
   2026-11-12 is not missed. The 2026-12-10 extension is not recorded in the legal records (unverified) and is not decided here.
   *Ruled 2026-11-13 (CLO):* the 2026-12-10 conditional extension is dead; the owner acceptance recorded by PR #12733 runs
   to 2026-11-20 only (see [Public sdk_url poll (#10538 remedy (c))](#public-sdk_url-poll-10538-remedy-c)).
   *Superseded 2026-11-17 (CLO ruling, #12742):* the 2026-11-02 conditional extension stays dead; the owner renewed the acceptance in session before expiry, to 2026-12-10 (ledger date on the merge of PR #12884; `knowledge-base/legal/audits/2026-11-17-a7-leg2-owner-renewal-inngest-sdk-url-poll.md`). See the note under precondition 4 of [Public sdk_url poll (#10538 remedy (c))](#public-sdk_url-poll-10538-remedy-c). This also supersedes "The 2026-12-10 extension is not recorded in the legal records (unverified)" above.

### Tracked follow-ups (filed 2026-10-19)

| Issue | What it tracks |
|---|---|
| #10538 | the `sdk_url` poll (leg 2). Ruled 2026-11-13 (CTO and CLO): remedy (c), the poll URL becomes the public serve URL `https://app.soleur.ai/api/inngest` (a web-side listener and poll removal were rejected); declared in `inngest-host.tf`, live at the owner's `inngest-host-replace`. The 2026-12-10 extension is dead (CLO): the owner acceptance runs to 2026-11-20. See [Public sdk_url poll (#10538 remedy (c))](#public-sdk_url-poll-10538-remedy-c). *Superseded 2026-11-17 (CLO ruling, #12742):* the 2026-11-02 conditional extension stays dead; the owner renewed the acceptance in session before expiry, to 2026-12-10 (ledger date on the merge of PR #12884; `knowledge-base/legal/audits/2026-11-17-a7-leg2-owner-renewal-inngest-sdk-url-poll.md`). See the note under precondition 4 of [Public sdk_url poll (#10538 remedy (c))](#public-sdk_url-poll-10538-remedy-c). *Superseded 2026-12-03 (#12742, PR #13479):* the acceptance ends by cure on that PR's merge, not on 2026-12-10; see the marker under the replace gate in [Public sdk_url poll (#10538 remedy (c))](#public-sdk_url-poll-10538-remedy-c). |
| #10539 | bind `:8288` to loopback and drop the legacy accept at the next unrelated replace (also restricts the Connect ports) |
| #10540 | the signing-key and event-key rotation apply route: `inngest-key-rotate.yml`, [ADR-307](../architecture/decisions/ADR-307-inngest-key-rotation-route.md) (closed by the PR that adds it; A5 runs under the owner's per-command go) |
| #10541 | keep `INNGEST_TLS_KEY` out of the `inngest-server` process environment (`--only-secrets` or a split config) |
| #10542 | Stripe `invoice.payment_failed` swallows an Inngest send failure (P1; closed 2026-10-20) |
| #10543 | the dashboard send archives the draft on a failed enqueue |
| #10544 | `inngest-host-replace` has no id-pin input (#10538's typed token (PR #12737) is retired; the replace now carries `confirm=REPLACE-INNGEST-HOST`, a typo-guard beside #12742's strict-SSL preflight, still not an id-pin). Superseded: `expected_inngest_server_id` is required for a real replace and checked against the live server |
| #10545 | the Inngest host's nft loader is not idempotent |
| #10556 | a Sentry alert rule for `op=inngest-link` events (`https_to_http`, `scope_unverified`, `canary_failed`, `selfgate_failed`) |
| #10557 | no no-SSH repair path for a non-empty or root-owned `/mnt/data/inngest-link` on a web host |

Added 2026-10-27 with the rotation route (#10540):

| Issue | What it tracks |
|---|---|
| #11292 | an HTTP-level "old key rejected" check after a rotation (non-blocking: a single-key server refuses the old key by construction) |
| #11293 | remove the two orphaned, unreferenced `random_id.inngest_{signing,event}_key_prd` (a `removed {}` block; their destroy handling in the shape gate and parity tests is unverified) |
| #11484 | no no-SSH hard-reset verb for a host that stays silent after the soft reboot (`host_silent`) |
| #11294 | p1 security audit: existing dispatch jobs that print Terraform output unfiltered may have published the dedicated key pair in a public run log (a `random_id` id is the key in base64url) |

The `https_to_http`, `lease_expired` and `canary_failed` events notify nobody today (#10556), and a wedged `/mnt/data/inngest-link` has no
no-SSH repair (#10557).

## Key rotation

`INNGEST_SIGNING_KEY` and `INNGEST_EVENT_KEY` are TF-generated via `random_id` resources. The prd pair has **one route**: the dispatch-only
workflow `.github/workflows/inngest-key-rotate.yml` (body `scripts/inngest-key-rotate.sh`, decision and rationale in
[ADR-307](../architecture/decisions/ADR-307-inngest-key-rotation-route.md); this section is the procedure and does not restate the rationale).
The other generated secrets are covered under "Other generated secrets" at the end of this section.

The other generated secrets (the manual-trigger secret, the dev Inngest keys, the kb-drift ingest signing key, the egress-audit ingest token and the GitHub webhook secret) rotate through the separate dispatch-only workflow `key-rotate.yml`: see [key-rotation.md](./key-rotation.md) and [ADR-317](../architecture/decisions/ADR-317-key-rotation-second-dispatch-only-route-sourcing-the-inngest-route.md).

> **Secret delivery (#5560).** inngest-server reads `INNGEST_POSTGRES_URI`, `INNGEST_REDIS_URI`, `INNGEST_SIGNING_KEY`, and `INNGEST_EVENT_KEY` from the doppler-run **environment** (owner-only `/proc/<pid>/environ`), never the `inngest start` argv (world-readable `/proc/<pid>/cmdline`). A rotated value loads on the next inngest-server restart/redeploy **without** being re-exposed on argv. **Ordering matters:** when rotating because a value leaked, deploy the env-delivery build FIRST (verify `ps -eo args | grep inngest` shows no secret), THEN rotate — rotating while an old argv-form image is still running would re-leak the new value immediately. After rotation, NEVER roll back to a pre-#5560 (argv-form) image.

### Who dispatches what

- **`mode=plan`** is the read-only rehearsal (both Terraform plan gates, the guard checks reported as booleans, no write). It is not a free
  read: its `apply1` job binds the `infra-privileged` environment (branch policy, zero required reviewers — no reviewer
  park) and loads the Tier-B credentials to plan against Terraform state. Dispatch it only when the owner asked for it or a standing
  delegation covers it. It may be re-run.
- **`mode=rotate` and `mode=converge` park at `key-rotate-approval` (required reviewer `deruelle`, `main`-only branch policy).** Each
  needs a fresh, per-command, in-session go that names the mode, the keys and the typed confirm — under the 2026-11-08 ruling that go
  authorizes the agent to run the dispatch; the reviewer click on the environment is NEVER delegated. A go on another issue does not count
  (a go on #10382 is not one) and no delegation covers it. The `confirm` string and the `quiet_window` input are typo-guards and a
  statement of fact, not the authorization.
- A GitHub "re-run" of a `rotate` or `converge` run is refused (`run_attempt` must be 1): a re-run reuses the inputs and would bypass the go.
  Only `plan` may be re-run.

The lines (the date in a confirm is the UTC date of the dispatch; KEYS is upper-case):

```
gh workflow run inngest-key-rotate.yml -f mode=plan -f keys=both -f reason='rehearsal'
gh workflow run inngest-key-rotate.yml -f mode=rotate -f keys=signing -f confirm=ROTATE-INNGEST-SIGNING-<YYYY-MM-DD> -f quiet_window=true -f reason='A5 (#10136)'
gh workflow run inngest-key-rotate.yml -f mode=converge -f keys=signing -f confirm=CONVERGE-INNGEST-SIGNING-<YYYY-MM-DD> -f quiet_window=true -f reason='converge after inngest-key-rotate run <id>'
```

`keys` is `signing`, `event` or `both`, has no default and is part of the confirm: a go naming `signing` cannot rotate the event key. The
2026-10-18 go named the signing key only. `quiet_window=true` attests that no claude cron is in flight, no approved Concierge action is in
flight, no `invoice.payment_failed` is pending and no Art. 15 request is mid-response (the route cannot check these itself). Run names read
`inngest-key-rotate <mode> <keys>`, so a `plan` run is distinguishable in the run list.

### What the owner's go must say

Plain words, in the ask that precedes the dispatch: the exact command line (mode, keys, confirm); that the scheduler is down for the host
reboot (minutes), and that one cron tick inside the boot gap may be skipped and not replayed (unverified whether Inngest backfills it); that
**of the two logged reboots of the production dedicated host on this route, one served within minutes (2026-11-06) and one ended
`host_not_serving` after 15 minutes (2026-11-02, `SERVING=unknown`; the recovery time is not known: a plan run passed its serving check
11 minutes later on a row whose boot was not traced and which may predate the reboot)** (the LUKS reopen is inferred from serving,
not read); that for up to the redeploy
(at most the 4800-second pipeline ceiling) the scheduler holds the new key while old web containers hold the old one, so an approved
Concierge action or a Stripe `invoice.payment_failed` event can be rejected with 401 (lost or retried late) and a release deploying in
that window fails its canary; that rotation is key hygiene and does not add TLS, close A6 or discharge the 2026-11-12 re-review; that
rotation also retires any value earlier public run logs may have carried (#11294); that the rollback is `inngest-link-flip.yml
action=off` with its extra confirm (see "Rollback" step 3) and a re-rotation follows; and that the go is fresh for this session.

### The order the route runs

| Job | What it does |
|---|---|
| `guard` | No writes. Refuses `rotate` and `converge` with a fixed verdict token unless: `run_attempt` is 1; the inputs and confirm are well-formed; `quiet_window` is true; the link flag (`INNGEST_LINK_TLS` in `soleur/prd_terraform`, read with `doppler secrets get INNGEST_LINK_TLS --plain`) is `1` (`pending:*`, empty or anything else refuses); tracker #11215 is closed as completed; no run of `apply-web-platform-infra.yml`, `inngest-link-flip.yml`, `cutover-inngest.yml`, `deploy-inngest-image.yml`, `web-platform-release.yml` or another `inngest-key-rotate.yml` is in flight; exactly one server is named `soleur-inngest` and it has private IP `10.0.1.40`; for `rotate`, the host reads `SERVING=yes` with `listener=1`. It has no environment and uses the read-only Hetzner token. `converge` also derives the keys and `rotated_at` from the newest earlier non-plan run whose first apply succeeded (a refused run does not qualify) |
| `apply1` | Phase 1. `-replace` the dedicated `random_id`(s), update the dedicated `doppler_secret`(s) in place, behind plan Gate A. `converge` skips it. The `soleur/prd` key that unrelated deploys read is untouched |
| `reboot` | The one Hetzner control-plane soft reboot of the dedicated host (the only no-SSH lever that reaches 10.0.1.40), then the wait. Holds the Hetzner write token in the POST step only. One POST per run, no retry, no hard reset. Pass requires a NEW `boot_id` within 10 minutes of the POST, then `SERVING=yes` and a `tls-health` row with that `boot_id` and `listener=1` from Better Stack (15 minutes in all). Under the shared `deploy-inngest-restart` lock |
| `apply2` | Phase 2. `-replace` the app `doppler_secret`(s) in `soleur/prd`, behind plan Gate B; their value derives from the already-replaced dedicated `random_id`. Asserts the two copies are equal by hashing on a pipe (booleans only) |
| `redeploy` | Canary-then-prod fleet redeploy through `track.sh`, immediately after `apply2`. A green run prints the value-free evidence block and, for `keys=signing` or `both` only, the `S5-A5-DONE: <UTC time ending in Z>` line |

No Terraform stream ever reaches a log (Terraform prints a `random_id`'s `id`, which is the key in base64url, and this repository is public):
the script sends every Terraform stream to a private file and prints only addresses, actions and booleans. Do not paste a plan or `terraform
show` output anywhere.

**Between the two phases the copies legitimately differ.** The dedicated copy is new and the app copy is old until `apply2`. In that window the
`cutover-inngest.yml` `op=arm` G3.5 channel-key parity gate failed closed (correct, and the guard against the #6178 cutover-502; `op=arm` is retired since #9927 item 8, so no dispatch runs that gate any more and the parity is not enforced there), and a merge or release that
deploys would read the old app key against the new scheduler and fail its canary (a red release, not an outage; the old containers keep
running). The in-flight-run refusal and the quiet-window attestation exist for this.

### Evidence (Better Stack, not `deploy-status`)

The dedicated host is read through Better Stack rows pinned to the `host` field `soleur-inngest` (the `tls-health` phone-home rows; that the live rows carry the `host` field is unverified, and a missing field is no verdict), never through the web hooks
(`deploy-status` answers for web-1). A Hetzner reboot action reporting `success` only means the ACPI request reached the guest, so it is never
the evidence. The evidence is: a `tls-health` row with a `boot_id` different from the pre-reboot one and `listener=1`
([Reading `tls-health` without SSH](#reading-tls-health-without-ssh)); `gh workflow run inngest-host-state.yml` reading `SERVING=yes`; and the
run's value-free summary (timestamps, which keys, booleans, the run URL). The run summary expires with the run logs (90 days), so the evidence
block goes on #10136 as a comment: the owner's session posts it with an `S5-A5-RELAYED` record after the owner's one reply, or the owner posts it
with their own `S5-A5-DONE` line; the workflow never posts either, and an agent never writes the `S5-A5-DONE` line. *Superseded 2026-11-02:* "the owner
pastes the evidence block with the `S5-A5-DONE` line as their own comment on #10136".

### If a run fails after its first apply

Every failure after a write prints one stop sentence and files one `action-required` issue. **Do not retry the failed jobs and do not
dispatch another `rotate` to "try again"** (a second `rotate` is a new rotation with its own confirm and go). The stop sentence names the
recovery, and it depends on where the run stopped:

- **Phase 1 itself failed or could not be verified** (`apply_failed` from `apply1`, `copy_unreadable`, `value_unchanged` from `apply1`): the
  scheduler and the app copy still hold the old key and nothing has rebooted. `converge` has no source to resume and refuses
  (`converge_source_missing`). The recovery is a **fresh `rotate`** under a fresh owner go. Until then an unrelated restart of the
  dedicated host loads whatever the dedicated copy holds now while the app holds the old key.
- **Phase 1 landed and a later job failed** (everything else below): the recovery is `converge` under a fresh, per-command, in-session owner go — an agent
  may run it under that go; the `key-rotate-approval` reviewer click stays owner-human. `converge` never mints a key and resumes from the observed state: copies unequal means phase 1 is done and it continues at
  `apply2`; it issues no reboot POST when the newest boot began after `rotated_at` or a Hetzner reboot action is running or finished after
  it; it refuses to redeploy while the host reads NOT SERVING. The key set and `rotated_at` are derived from the newest earlier `rotate` run, and only
  that one (it never walks back to an older rotation); that run's `apply1` must have concluded `success`. A source whose first apply
  finished more than 24 hours ago is refused (`converge_stale`); within that bound the copies-equal and boot-start checks decide what runs.

| Verdict | Where | Meaning and next step |
|---|---|---|
| `apply_failed` | `apply1` | The phase 1 apply exited non-zero; the dedicated copy may be half-replaced, the app copy is untouched. Fresh `rotate`, not `converge`. Its output stays on the runner |
| `copy_unreadable` | `apply1` | A dedicated copy could not be read for the value-silent comparison (before or after the apply). If before the apply, nothing was written and the run is simply refused; if after, phase 1 may have landed but could not be verified: fresh `rotate` |
| `value_unchanged` | `apply1` | Phase 1 reported success but the dedicated copy's hash did not change. No key moved. Fresh `rotate`; investigate the `doppler_secret -replace` behaviour first (unverified, see ADR-307) |
| `credential_absent` whose text names `DOPPLER_TOKEN_TF is the loader's withheld stand-in` (from #13788's merge, #13626) | `apply1` or `apply2` | The job's loader step lacks `doppler-token-tf: true`, so it got the inert stand-in, not the token. Add the opt-in and the job's census G8c entry ([infra-credential-tiers-8209.md](./infra-credential-tiers-8209.md), §DOPPLER_TOKEN_TF: withheld by default) in one PR first. Then, by where it stopped: `apply1` before its apply (`Nothing was run.`) wrote nothing, so re-dispatch `rotate` under a fresh go; `apply1` after its apply (`Phase 1 applied but could not be verified.`) is an unverified phase 1, so a fresh `rotate` as for `copy_unreadable` above; `apply2` (`Phase 2 could not start` or `could not compare the two copies`) means phase 1 landed, so `converge` |
| `reboot_post_failed` | `reboot` | The Hetzner reboot POST was rejected or errored. No reboot happened: the dedicated copy is new, the scheduler runs the old keys, the app copy is old. `converge` (it issues the POST again under the new run; a prior POST that may have been accepted is checked by boot evidence and by the Hetzner action list before another is made) |
| `reboot_action_failed` | `reboot` | The reboot action ended `error` or did not finish inside its bound. `success` would only mean the ACPI request reached the guest. The scheduler may still run the old keys. `converge` re-decides from boot evidence |
| `reboot_refused_second_post` | `reboot` | The per-process latch refused a second POST in one run. This is a bug guard, not a host state; read the run, do not dispatch around it |
| `host_silent` | `reboot` | No probe row with a new `boot_id` within 10 minutes of the POST. The scheduler may still be down. Read the boot stage rows ([Provision unit (#8562)](#provision-unit-8562), [Reading the private-NIC boot event](#reading-the-private-nic-boot-event-8539)). A hard reset is a separate owner go and the route never does one (see the gap note below) |
| `host_not_serving` | `reboot` | A new boot was seen but the host reads NOT SERVING or `listener` is not `1`. Sole scheduler down: treat as a P1; web keeps running on the old app key and was not redeployed. Recover the host from its stage rows, then `converge` |
| `host_read_failed` | `reboot` | The Better Stack read failed (no verdict about the host). Re-read with `inngest-host-state.yml`; do not claim NOT SERVING from it |
| `apply_failed`, `copy_unreadable`, `value_unchanged`, `copies_differ` | `apply2` | A phase 2 Terraform step failed, the copies could not be compared, were already equal before phase 2 (`rotate` only: phase 1 did not land as expected), or are unequal after it. `converge` resumes at the observed state |
| `redeploy_failed` | `redeploy` | The canary or fleet swap did not confirm; old containers keep the old key, the scheduler and Doppler hold the new one. `converge` runs the redeploy only |
| `host_not_unique`, `link_flag_*`, `run_in_flight`, `run_list_unreadable`, `credential_absent`, `host_not_serving_pre` and the other admission tokens | `reboot` admit, after a write | The read-only re-admission before the POST (the environment approval can wait for hours) refused: the reboot was not requested. The stop sentence still names `converge`, since phase 1 landed. Fix the named condition first (for `link_flag_*`, the link flag must read `1`) |
| `converge_source_missing` | `guard` (`converge`) | No earlier `rotate` run exists in the last 200 runs, or the newest one did not complete its first apply. Not resumable: dispatch a fresh `rotate` under a fresh go |
| `converge_stale` | `guard` (`converge`) | The rotation being converged finished its first apply more than 24 hours ago; that is not an unfinished rotation. Decide by hand which state the copies are in (`mode=plan` reports the guard booleans), then a fresh `rotate` under a fresh go |
| `converge_mismatch` | `guard` (`converge`) | The `keys` or `rotated_at` input disagrees with the run being converged (the inputs are cross-checks, never the source). Re-dispatch with the derived values |
| `job_cancelled` | `notify` | A job was cancelled or never ran after a write. Treat as the stage it stopped at; the issue names it. `converge` |

**Gap, filed as a follow-up: no no-SSH hard-reset verb.** If a soft reboot leaves the host silent (`host_silent`), the only next lever is a
Hetzner hard reset, and no workflow performs one (and the route deliberately never does: the LUKS volume and the live scheduler make a hard
reset an owner decision). Until a gated hard-reset verb exists, a silent host is recovered from the Better Stack stage rows plus an
owner-run Hetzner console action; this is the known hole in the "no SSH" runbook rule (hr-no-ssh-fallback-in-runbooks) and is tracked in
#11484.

`bash scripts/inngest-key-rotate.sh --print-contract` lists every fixed verdict token (offline, no credentials).

### Rollback after a rotation

There is no old key to roll back to. A flag-off link rollback is guarded: see "Rollback" step 3 under Link TLS (`OFF-AFTER-ROTATION`,
form (b) only). Accepted residuals (90-day run retention, deleted run history, a direct `apply_target=inngest-link-flag` dispatch) are in
ADR-307.

### Other generated secrets (`INNGEST_MANUAL_TRIGGER_SECRET`, the `_dev` copies)

<!-- lint-infra-ignore start -->

**⚠ Do NOT rotate via the Doppler UI, and `terraform taint random_id.<name>` alone does not rotate these.** Every `doppler_secret` in `inngest.tf` carries `lifecycle.ignore_changes = [value]`, so out-of-band Doppler-side changes are INVISIBLE to subsequent `terraform plan` runs (the provider skips the value read-back when `ignore_changes` is set), and a regenerated `random_id` reaches state while the Doppler value does not move. Replace the `random_id` and the `doppler_secret` together (`-replace` on a create applies the new value). If you have accidentally rotated via the UI, run `terraform apply -replace=doppler_secret.<name>` to re-converge. This does not apply to the prd `INNGEST_SIGNING_KEY` / `INNGEST_EVENT_KEY`, which use the route above (their app copies derive from the dedicated `random_id`, so replacing the app `random_id.inngest_*_key_prd` changes nothing; those two are retired, tracked in #11293).

> **#8209 / ADR-241 — the single-loader form in this runbook is the PRE-cutover one.** After the
> Tier-B cutover the same command is wrapped by an outer `soleur-infra-privileged` loader, and the
> inner `prd_terraform` loader carries `--preserve-env` so the outer values win. Canonical form and
> rationale: [`infra-credential-tiers-8209.md`](./infra-credential-tiers-8209.md) §Local Terraform
> invocation. This note covers every occurrence in this file.

1. Identify the secret. Replace `<NAME>` with the resource name (for example `inngest_manual_trigger_secret_dev`).
2. Replace both resources in one apply:

   ```
   doppler run -p soleur -c prd_terraform --name-transformer tf-var -- terraform -chdir=apps/web-platform/infra apply -replace=random_id.<NAME> -replace=doppler_secret.<NAME>
   ```

3. Restart what reads the secret. web-platform: re-run `web-platform-release.yml` (the container swap IS the restart; `ci-deploy.sh` rejects
   `restart web-platform` by design — "web-platform restart is docker-level"). For a secret the **dedicated** scheduler reads,
   `restart-inngest-server.yml` is not a lever: its `/hooks` channel terminates on web-1, whose quiesced unit refuses the restart, and it
   cannot reach 10.0.1.40. The reboot step of `inngest-key-rotate.yml` is the only verified no-SSH lever for that host today; a rotation of
   another dedicated-host secret needs its own filed route before it is run.

   Confirm the dedicated host with [Reading host state without SSH](#reading-host-state-without-ssh) (`scripts/inngest-host-state.sh`,
   Better Stack rows), never with a `deploy-status` read.

<!-- lint-infra-ignore end -->

## CLI version bump

Inngest CLI version is pinned in `apps/web-platform/infra/inngest.tf` `locals` block. Bump procedure:

1. Find the new version + SHA256 at `https://github.com/inngest/inngest/releases`. The linux_amd64 SHA256 lives in the release's `checksums.txt` file.
2. Edit `inngest.tf`:

   ```
   inngest_cli_version = "vX.Y.Z"
   inngest_cli_sha256  = "<64-hex>"
   ```

3. Release the new bootstrap-image semver (N.N.N — separate from the embedded
   inngest-cli version) via the canonical flow below
   ([§ Bootstrap-image release](#bootstrap-image-release-tag--build--deploy--verify)):
   annotated tag → build → cloud-init pin bump → `workflow_dispatch` deploy →
   verify. The dedicated host's live flip is `inngest-host-replace` (destroy +
   recreate). First do "Before any replace, rehearse" below: a CTO ruling holds that
   replace, and the provenance file named next does not say so. `inngest-bootstrap.sh`'s in-place upgrade block never runs there —
   see `apps/web-platform/infra/inngest-cli.provenance.md` § Bump procedure, step 7. Only
   an in-place redeploy of an already-running server enters that block: it waits a
   `DRAIN_SLEEP_SEC` settle delay, replaces the binary and restarts the unit.
   Nothing pauses, drains or resumes (no `inngest pause`/`resume` verb exists, #9219); in-flight
   step dispatches are interrupted at the restart. The success-path `upgrade …`
   log lines stay on the host, so confirm an upgrade through the release verify
   step, not by searching Better Stack.

## Bootstrap-image release (tag → build → deploy → verify)

Releasing a new `soleur-inngest-bootstrap` image (changed `inngest-bootstrap.sh`,
`inngest-redis.*`, or bumped `inngest_cli_version`) is a **4-step coordinated
flow — the image build does NOT auto-deploy**. None of these steps use SSH
(`hr-no-ssh-fallback-in-runbooks`). Full context + gotchas:
`knowledge-base/project/learnings/workflow-patterns/2026-06-18-inngest-bootstrap-release-tag-then-dispatch-deploy.md`.

> **Refresh-channel cross-ref (#6780, ADR-135).** For the four dedicated-host
> carriers in `apps/web-platform/infra/inngest-config-refresh-set.txt`
> (`inngest-redis-bootstrap.sh`, `inngest-cutover-flip.sh`,
> `inngest-server-flip-guard.sh`, `cat-inngest-cutover-state.sh`; `inngest-luks-cutover.sh`
> was the fifth until #10112 retired it), an image bake + host replace is no longer the only
> delivery path: once the signed config-refresh channel is live (host rebuilt
> with this cloud-init + a promoted `INNGEST_CONFIG_DIGEST`), bundle promotion
> delivers them in place — see
> [inngest-config-refresh.md](inngest-config-refresh.md). Anything ELSE that
> rides the image (bootstrap.sh, vector.toml, the cli pin) still needs this
> 4-step flow.

1. **The tag is minted automatically (#4326, ADR-232 §8).** When a push to `main` changes an
   image input (a `cp`-staged carrier, one of the four baked pins in `inngest.tf` /
   `vector.tf`, or the Dockerfile heredoc), `mint-inngest-bootstrap-tag.yml` cuts the next
   `vinngest-vX.Y.Z` on **`main`'s tip at the moment the run starts** (which carries that
   change and may carry later ones; it is not necessarily the commit that made the change) as
   `github-actions[bot]` (one patch above EVERY existing `vinngest-v*` tag) and dispatches
   `build-inngest-bootstrap-image.yml` from `main`. That run
   builds, SHA-verifies and pushes the image. It does NOT deploy. There is nothing to do in
   this step unless the mint run failed: read its stage-named `::error::` and
   `result=`/`reason=` lines and use the recovery table below. To see what the mint would
   decide, run `git fetch --tags origin && bash .github/scripts/mint-inngest-bootstrap-tag.sh --dry-run`.

   **Manual fallback, in this order.** First re-run the decision. It is idempotent: it mints
   only when the inputs still differ from the newest merged tag, and it builds once:

   ```
   gh workflow run mint-inngest-bootstrap-tag.yml --ref main
   ```

   Hand-tag only after `reason=workflows-permission` (residual R1), and only when no
   `vinngest-v*` tag already carries the change. The mint tags `main`'s tip, so a tag on the
   change's merge commit OR on any later `main` commit already carries it, and a second tag
   means a second build. Check that this prints nothing:

   ```
   git fetch --tags origin main
   git tag --contains <merge-sha> --list 'vinngest-v*'
   ```

   **Hand-tag:** push an ANNOTATED `vinngest-vX.Y.Z` tag, one patch above every existing
   `vinngest-v*` tag, on `origin/main`'s current tip, after the PR that changes the
   carrier has merged (the repo forces annotated tags — a
   bare `git tag <name> <sha>` fails `fatal: no tag message?`):

   ```
   git fetch origin main
   git tag -a vinngest-v1.1.16 origin/main -m "inngest-bootstrap v1.1.16: <what>"
   git push origin vinngest-v1.1.16
   ```

   A hand-pushed tag starts nothing: `build-inngest-bootstrap-image.yml` has no `push: tags`
   trigger (removed by #9262, ADR-232 A5), so every build is dispatched from `main`. Confirm no
   build run exists for the tag (below), then dispatch it once:
   `gh workflow run build-inngest-bootstrap-image.yml --ref main -f ref=<tag>` (ADR-232 §8, R1).
   That run builds, SHA-verifies and pushes the image. It does NOT deploy.

   **Confirming no build run exists for a tag** (required before ANY manual dispatch — a
   second build of one tag moves its digest). Build runs are titled
   `Build inngest-bootstrap <tag>`:

   ```
   gh run list --workflow build-inngest-bootstrap-image.yml --limit 100 \
     --json displayTitle,status,conclusion,url \
     --jq '.[] | select(.displayTitle == "Build inngest-bootstrap <tag>")'
   ```

   Empty output means no run. Any row (queued, running or finished) means do NOT dispatch.

   **A tag on a PR-branch commit is refused (#8747, ADR-232 §7).** The build job refuses
   before building (`::error::ancestry: vinngest-vX.Y.Z is on commit <sha>, which is not an
   ancestor of main`) and posts to Slack. A branch forked before the fix carries no
   build-side check; its bump then dies at stage `args` (no `--signed-commit`). Every other
   bump run ignores the off-main tag: only tags merged into `main` are candidates
   (#8782). Recover by deleting
   the tag, waiting for the PR to merge, and tagging its squash-merge commit as a **new**
   version — never re-use the name, because GHCR may still hold the off-main image under it:

   ```
   git push origin :refs/tags/vinngest-v1.1.16
   git tag -d vinngest-v1.1.16
   git fetch origin main
   git tag -a vinngest-v1.1.17 <squash-merge-sha> -m "inngest-bootstrap v1.1.17: <what>"
   git push origin vinngest-v1.1.17
   ```

   That push starts nothing (no `push: tags` trigger since #9262). Confirm no build run exists
   for the new tag (above), then dispatch the build once from `main`:
   `gh workflow run build-inngest-bootstrap-image.yml --ref main -f ref=vinngest-v1.1.17`. Do not
   re-run the failed run. The deletion is
   **required**, not hygiene: AC6 of `cloud-init-inngest-bootstrap.test.sh` and the bump
   take the semver-max over tags merged into `main` (ADR-232 §7), so while the tag is off
   `main` it reds only the PR carrying its commit (and branches built on it) — but the
   moment that commit reaches `main` through a merge-commit or rebase merge, the tag
   becomes the merged max with no image behind it: AC6 reds `main`, and every bump for an
   older tag defers (`result=skipped`) without ever self-healing. Recover from that state
   the same way — delete the tag and cut a new, higher version on `main`.

   **Exception: never delete the tag `main` pins today** — e.g. `v1.1.39`, off `main`, right
   after #8747 merged. Deleting it breaks the live pin. Cut a new, higher version on `main`
   instead. While `main` pins a tag that sits above every tag merged into `main` (off `main`
   or deleted), the bump refuses at stage `resolve` with "Refusing to author a downgrade …
   Do NOT delete or re-cut the pinned tag"; that refusal is the signal.

   A `mirror_only` backfill of a legacy off-main tag still mirrors (the build-side check is
   skipped on that path); its bump reconciles the pin to the merged max and ends
   `result=noop` when all of these hold: the merged max is the pinned tag, GHCR resolves it
   to the pinned digest, and its image's revision label names that tag's commit. A registry
   failure on that path ends `result=error` (the bump defers only for a NEWER target whose
   own publish may still be running).

   **Carrier-changing PR flow.** Merge the PR that changes a baked carrier first. Its
   `deploy-script-tests` GuardA row is red on the PR, which is expected and advisory (the
   PR-side exemption is #9081). The merge itself mints the tag and dispatches the build
   (above); tag by hand only per the fallback. The publish passes the ancestry check, and the
   automated bump PR (step 2) auto-merges when the zot mirror is healthy. `main`'s GuardA is
   red from the merge until that bump lands, which is now one mint + build + bump cycle.
   A candidate image can no longer be built from an unmerged PR (#8781).

   **Auto-mint recovery table** (`mint-inngest-bootstrap-tag.yml`; every row is a
   `gh` command or a code fix, never SSH):

   | Signal | Action |
   |---|---|
   | `::error::args:` (`usage`, `credential-isolation`, `missing-credential`, `missing-tool`, `bad-repo-dir`, `bad-repo`, `xtrace`) | Nothing was published. The workflow step drifted from the script's contract (a token bound to the wrong step, a missing env, a traced run). Fix `.github/workflows/mint-inngest-bootstrap-tag.yml` against the script header's CREDENTIALS/MODES block, then re-run the mint. |
   | `::error::ancestry:` | The mint's checkout lost history (shallow, or an unreadable object). Re-run the mint; the workflow checks out `fetch-depth: 0`. |
   | `::error::resolve:` (`no-head`, `base-unresolvable`) | Nothing was published. The checkout could not resolve `HEAD` or the newest merged tag to a commit (tags not fetched, or a tag ref naming a missing object). Re-run the mint (`fetch-tags: true`); if it repeats, inspect the tag with `git ls-remote --tags origin 'refs/tags/vinngest-v*'`. |
   | `::error::decide:` (`no-carriers`, `copy-count-unreadable`, `copy-unparsed`, `cardinality-count`, `cardinality-names`, `recipe-blocks`, `pin-empty`, `comparator-selftest`) | The mint's extractor drifted from the build workflow (a refactor of the `cp`/`COPY` lines, the heredoc or the pin files); the error prints the staged and baked name sets. Fix `.github/scripts/mint-inngest-bootstrap-tag.sh` so it reads the new shape; its parity rows name the authority to follow. Then re-run the mint. |
   | `::error::allocate:` `reason=ls-remote-failed` | The origin was unreachable. Nothing was published. Re-run the mint. |
   | `::error::allocate:` `reason=oversized-version` or `reason=leading-zero-version` | A remote tag carries a malformed version (a component longer than 6 digits, or zero-padded). Delete THAT tag per ADR-232 §7 (never the tag `main` pins), then re-run the mint. |
   | `::error::allocate:` `reason=no-remote-tags`, `next-exists`, `not-last` or `bad-next` | Do NOT delete anything. `no-remote-tags` means the listing came back empty: check `git ls-remote --tags origin 'refs/tags/vinngest-v*'` and re-run. The others mean a concurrent tag landed or the allocator is wrong: re-run once; if it repeats, fix the script. |
   | `::error::tag:` with NO `tag_state=unknown` (`workflows-permission`, `bad-response`, an `http-*` from the tag-object POST, `ls-remote-failed` at the re-read) | The failure came before the ref POST: nothing was published (a tag object alone is orphaned and harmless). For `workflows-permission` (R1), hand-tag per the fallback above. Otherwise re-run the mint; it re-decides from a fresh read of the remote tags. |
   | `::error::tag:` WITH `tag_state=unknown` (`verify-failed`, `ls-remote-failed` at verify, an `http-*` from the ref POST), or a ref POST / verify hang killed at the step timeout (no `::error::` line; the name was recorded before the POST); Slack says the tag MAY exist | The ref POST was attempted, so the tag may exist even though the step failed. Check `git ls-remote --tags origin refs/tags/<tag> 'refs/tags/<tag>^{}'`. **Absent:** re-run the mint. **Present and peeling to the commit the run logged:** confirm no build run exists for it (above), then dispatch exactly once: `gh workflow run build-inngest-bootstrap-image.yml --ref main -f ref=<tag>`. **Present but peeling elsewhere:** do not dispatch; delete it per ADR-232 §7 only when no build run exists for it, then re-run the mint. Never reuse the name. |
   | `::error::dispatch:` | The tag exists and is the merged max. Confirm no build run exists for it (above), then run the line the step printed, exactly once: `gh workflow run build-inngest-bootstrap-image.yml --ref main -f ref=<tag>`. Never delete or reuse the tag. `reason=ls-remote-failed` means the origin was unreachable, not that the tag is missing. |
   | `::error::mint-infra-app-token: …` (the App-token step of the mint job or of a build's `bump-cloud-init-pin` job), or `::error::DOPPLER_TOKEN_INFRA_APP is not available` | Nothing was tagged or pushed: both jobs mint before the tag and before the push. A permission refusal (`GitHub said: …`) or a grant mismatch (`differ from the requested`, `not limited to the requested repositories`) means the live `soleur-infra` App lacks the committed manifest's scopes: do step O4c of `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`. `DOPPLER_TOKEN_INFRA_APP is not available`, or a Doppler read failure (`not readable from Doppler soleur-infra-app/prd`), means the narrow read token or its copied App values are missing or stale: the cause-to-stage table in §Release-job App source of the same runbook names the bootstrap stage to re-run. A transport failure (`did not complete (curl rc=…)`) needs no fix. Then, for the mint: `gh workflow run mint-inngest-bootstrap-tag.yml --ref main`. For a bump job: `gh run rerun <run-id> --failed` (reruns only the failed bump job: no rebuild, the digest does not move). |
   | The build or the bump failed after a successful dispatch | If the bump job failed and the build job succeeded: `gh run rerun <run-id> --failed` (reruns only the bump job; no rebuild, the digest does not move). If the build job itself failed, re-run that build run (it posts its own Slack). |
   | R12: a bump PR held with signed ≠ target after two auto-mints in flight | `gh workflow run build-inngest-bootstrap-image.yml --ref main -f ref=<max-tag> -f mirror_only=true` (digest-preserving). Since #9262 a `mirror_only` run never arms auto-merge, and disarms one an earlier run armed. On the existing PR it refreshes the branch, disables auto-merge if it was armed (`gh pr merge <n> --disable-auto`; the run dies at stage `pr` if that fails), and posts a hold comment; the PR body keeps its original text. Review the held PR, then merge it: `gh pr merge <n> --squash`. |
   | A later run ends `result=noop` with `::notice::base=<tag>`, but that tag has no build run | An earlier dispatch was lost. Confirm no build run exists for it (above), then run `gh workflow run build-inngest-bootstrap-image.yml --ref main -f ref=<tag>` once. |
   | R8: `base=` names a tag that reached `main` through a merge commit and has no image | Delete that tag per ADR-232 §7 (it is off-main content), then re-run the mint. |

   **Digest movement is sanctioned but never silent (#4699).** A non-`mirror_only`
   `workflow_dispatch` of an EXISTING tag re-runs `docker build` and re-pushes it, so the
   tag's GHCR digest **moves** — that is the designed CVE-base-image-rebuild escape hatch
   (the workflow's own header says so), and `mirror_only` is the only dispatch that cannot
   move a digest because it never builds. The detector is the weekly
   `scheduled-vinngest-digest-freshness.yml` run
   (`.github/scripts/vinngest-digest-freshness.sh`): for every `vinngest-v*` tag merged into
   `main` it compares the live `crane digest` against the digest the pin history recorded.
   Reading a verdict: `moved` or `unresolvable` on a NON-pinned tag is a warning-class
   finding — record it, confirm it was a sanctioned re-publish, and move on; the same
   verdicts on the PINNED tag are error-class, because the pin's `@sha256` is now orphaned
   (GHCR keeps the manifest untagged; zot's 5-tag retention can evict it — a bounded fuse).
   **The machinery response to a `moved` verdict on the pinned tag is a NEW tag** — mint a
   higher version on `main` and let the bump pin it — never a re-pin to the moved digest and
   never a blind `mirror_only` of the moved content into zot: the whole point of the check
   is that moved bytes are looked at, not propagated. `never-recorded` means a merged tag
   was superseded before its bump PR merged — reported, not alarmed. `unmeasurable` means
   the instrument (crane/auth/history) failed; it is never a content verdict.

   **Rolling back** to an older image — including the legacy off-main versions (`v1.1.14`,
   `v1.1.24`, `v1.1.26`–`v1.1.39`) — is a **revert commit on `main`**: merge a PR that restores
   the old carrier, pin or recipe content. The mint then publishes it as a NEW, higher version
   and the bump pins it, which is the only pin AC6 accepts. **Never tag an older commit** to
   roll back: a higher version on older content becomes the merged max, and the very next mint
   compares `main`'s tip against it and publishes the newer content again. A manual pin PR to
   an existing older image is an emergency stopgap only:
   AC6 reds `main` while it stands (main-health-monitor files `ci/main-broken`), and the
   next publish's bump moves the pin back up. A *rebuild* of an off-main tag is refused.
2. **The pin bump is authored automatically** by the publish workflow's
   `bump-cloud-init-pin` job (ADR-232): a `soleur-infra[bot]` PR (`soleur-ai[bot]` before #9262) on `soleur/inngest-pin-vX.Y.Z`
   with auto-merge armed when this run's zot mirror reports `ok` and the image carries an
   `org.opencontainers.image.revision` label naming the tag's commit (unlabelled legacy images
   are opened held, and since #9262 so is every `mirror_only` run's PR, which also disarms auto-merge on a reused PR). The detail below is the **manual fallback**, for when that job fails (it
   posts to Slack) or holds the PR. **Never use it after a refusal at stage `args`,
   `ancestry`, or `resolve`** — a hand-written pin fixes none of them:
   - `args`: a workflow copy from before #8747 (the tag is likely off `main`).
   - `ancestry`: a shallow checkout, an unreadable history (`git tag --merged` wrote to
     stderr), a tag re-pointed after the build, or an image whose config cannot be read or
     whose revision label is missing-malformed-or-mismatched.
   - `resolve` "no vinngest-v* tag is merged into HEAD": a checkout without tags.
   - `resolve` "Refusing to author a downgrade": `main` pins a tag above every tag merged
     into `main` (off `main` or deleted).

   Follow step 1's recovery instead.
   **Bump the cloud-init pin in lockstep** — there are **FOUR** pin sites across **TWO** files,
   not three in one: `IREF` and `ZIREF` in `apps/web-platform/infra/cloud-init-inngest.yml`
   (the dedicated host) and `IREF` and `ZIREF` in `apps/web-platform/infra/cloud-init.yml`
   (the web host). CORRECTED 2026-09-10 (#8017) — the old count named one file and missed the
   other entirely, which is exactly how a partial bump happens.
   **Do NOT sweep with a directory-wide `sed`:**
   `cloud-init-inngest-zot-pull-mutation.test.sh` carries a fifth ref pinned at `v1.1.24` as a
   deliberately stale NEGATIVE CONTROL, and the only thing keeping it out of the drift guard's
   population is that a `.test.sh` cannot match the `cloud-init*.yml` glob. Rewriting it turns a
   guard red. AC6 of
   `cloud-init-inngest-bootstrap.test.sh` asserts pin == the semver-max `vinngest-v*` tag
   merged into `main`, so the tag in step 1 MUST exist first (else the bump PR's CI
   fails AC6); pushing the tag without bumping turns `main` red until this PR merges —
   and red **repo-wide**, on every concurrently open pull request that runs the suite, not just
   on the bump branch. A failed bump posts to Slack and an ancestry-refused build posts to
   Slack, but an ordinary build failure notifies nobody, so the window can stay open silently.
   Keep it to the length of one build run: do not push the tag until the digest commit is
   ready to land.

   **A stale-schema row is not a sick host.** `scheduled-inngest-health.yml` grades liveness and
   will keep reporting the host HEALTHY on a row the execute gate refuses as `stale_schema` — the
   two ask different questions, and that divergence is by design, not a monitoring gap. A host
   running an older image is serving fine and simply cannot answer the execute gate's question.
3. **Dispatch the deploy** (workflow_dispatch-only; the build never chains into it):

   ```
   gh workflow run deploy-inngest-image.yml -f tag=v1.1.16
   ```

4. **Verify via the deploy-status webhook (NO SSH)** — single authenticated GET:

   ```
   WS=$(doppler secrets get WEBHOOK_DEPLOY_SECRET -p soleur -c prd_terraform --plain)
   CID=$(doppler secrets get CF_ACCESS_CLIENT_ID -p soleur -c prd_terraform --plain)
   CSEC=$(doppler secrets get CF_ACCESS_CLIENT_SECRET -p soleur -c prd_terraform --plain)
   HMAC=$(printf '' | HMAC_KEY="$WS" python3 -I -c 'import hashlib,hmac,os,sys;k=os.environb.get(b"HMAC_KEY");k or sys.exit(1);sys.stdout.write(hmac.new(k,sys.stdin.buffer.read(),hashlib.sha256).hexdigest())')
   curl -fsS -H "X-Signature-256: sha256=${HMAC}" \
     -H "CF-Access-Client-Id: ${CID}" -H "CF-Access-Client-Secret: ${CSEC}" \
     "https://deploy.soleur.ai/hooks/deploy-status" | jq '{component, tag, reason, exit_code}'
   ```

   Expect `{component:"inngest", tag:"v1.1.16", reason:"success"}` (durable backend
   live). `reason:"success_degraded_durability"` = the SQLite fail-safe fired
   (Redis not ready, #5547). Use the literal host `deploy.soleur.ai` — do NOT
   interpolate `$(doppler secrets get APP_DOMAIN_BASE …)` (reads empty / races).

## FR5 flag flip

`SOLEUR_FR5_ENABLED` gates PR-G (#3947) cohort exposure of the autonomous-draft trigger surface. NOT Terraform-managed (one-time human decision, not a credential). Flip procedure:

1. Confirm current state:

   ```
   doppler secrets get SOLEUR_FR5_ENABLED -p soleur -c prd --plain
   ```

2. Decide explicitly: this flips a production user-facing feature from gated to open. Confirm with `${USER}`.
3. Flip:

   ```
   echo 'true' | doppler secrets set SOLEUR_FR5_ENABLED -p soleur -c prd --no-interactive
   ```

4. Restart the web platform so it re-reads — re-run `web-platform-release.yml`. The container
   swap IS the restart; `ci-deploy.sh` deliberately rejects `restart web-platform` because a
   web-platform restart is docker-level, not systemd-level. No host login is involved.

## Registry-empty alert (#10538)

`logtail_exploration_alert.inngest_registry_empty` (`soleur-inngest-registry-empty-prd`, defined in
`apps/web-platform/infra/betterstack-logs-alerts.tf`, drift guard `apps/web-platform/test/infra/inngest-registry-empty-alert.test.sh`).
Email and push; `higher_than 0` over 900 s, checked every 300 s, missing data counts as zero, recovery 7200 s.

**What fires it.** One hourly `SOLEUR_INNGEST_SERVER_PROBE` row from the dedicated host (`host_role=dedicated`) that is
serving (`server_active=active`, `http_code=200`), past the uptime floor (`uptime_s` above 900, the host's `/proc/uptime`),
and whose `registry_fns` is NOT a positive integer: `0` (the server answers and owns nothing), `__UNREADABLE__` (the
registry query failed), or the field missing. Leg B is the same field row on the vector-down phone-home envelope
(`shipper='cloud-init-phone-home'`, `stage='inngest-server-probe-vector-down'`), read from `.detail`. After the owner's
`inngest-host-replace` the most likely cause is the public `sdk_url` poll failing (see the next section).

**What does not fire it, by design.** A not-serving row (`http_code` other than 200, or `server_active` other than `active`)
belongs to the probe heartbeat `betteruptime_heartbeat.inngest_server_probe` ([Arming the probe heartbeat (#9703)](#arming-the-probe-heartbeat-9703)).
The first probe after a replace is under the uptime floor and stays quiet. `uptime_s=unknown` reads 0 and stays quiet.
A **stale non-zero** registry does not page: the registry persists in Postgres across a replace, so a broken poll most
likely still shows the old count. Since probe_schema=10 the same probe row shows it as `sdk_sync=error` after a boot (a healthy row is not re-polled later, #12787), and
`sdk_app_url` names which poll fails (values: [Post-replace checks](#public-sdk_url-poll-10538-remedy-c)). Paging on it is
deferred (#12742 ruling 3), so it is read during triage, not alerted.

**Triage, read-only, no SSH.**

1. Read the dedicated host's rows, newest first:
   `doppler run -p soleur -c prd_terraform -- scripts/inngest-host-state.sh` (journal and unit state through the
   journald to Vector to Better Stack channel, pinned to the dedicated host; it prints `sdk_sync` and `sdk_app_url` from
   the newest probe row), and the probe row itself:
   `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 3h --grep SOLEUR_INNGEST_SERVER_PROBE`,
   decoded with the `jq` in that script's header; keep `host_role=dedicated` rows and read `registry_fns=`, `sdk_sync=`,
   `sdk_app_url=`, `uptime_s=`, `http_code=`, `boot_id=` per row. A positive `registry_fns` next to `sdk_sync=error` is the
   stale registry above. A phone-home row (`.shipper`, `.stage` as above) carries the field row in `.detail`.
2. Count instead of reading when the window is long. Single-quote the SQL (the script substitutes `$BS_TABLE` and
   `$BS_TABLE_S3`; double quotes expand them, empty, in your shell) and UNION the hot table with the archive, or the count
   is short:
   `SELECT count() FROM (SELECT raw FROM remote($BS_TABLE) WHERE dt > now() - INTERVAL 6 HOUR UNION ALL SELECT raw FROM s3Cluster(primary, $BS_TABLE_S3) WHERE _row_type = 1 AND dt > now() - INTERVAL 6 HOUR) WHERE JSONExtractString(raw, 'SYSLOG_IDENTIFIER') = 'inngest-server-probe' AND position(JSONExtractString(raw, 'message'), 'host_role=dedicated ') > 0 AND NOT match(JSONExtractString(raw, 'message'), 'registry_fns=[1-9][0-9]* ')`.
3. Replace-window reading: a fresh `boot_id` with `registry_fns=0` in the first rows after an `inngest-host-replace`,
   while `uptime_s` is still small, is the server waiting on its first sync; a page means the floor was passed and it
   still owns nothing. Check the web side next: `resolve-origin` rejection rows and the app's `/api/inngest` responses in
   Better Stack, and whether `https://app.soleur.ai/health` is green.
4. Re-registration: `curl -fsS -X PUT https://app.soleur.ai/api/inngest` makes the app register itself with the server
   (the same call that recovered crons on 2026-06-11, see `app/api/inngest/route.ts`). It writes the scheduler's app
   record, so it runs under the go that covers the replace, not as a read. A `modified:true` answer followed by a
   probe row with a positive `registry_fns` resolves the incident (recovery 7200 s, two emissions).

## Public sdk_url poll (#10538 remedy (c))

Ruled 2026-11-13 (CTO and CLO, `knowledge-base/project/specs/archive/20261115-230930-feat-origin-tls-inngest-poll-10479-10538/decision-challenges.md`):
the dedicated host's `--sdk-url` becomes the public serve URL `https://app.soleur.ai/api/inngest` (ADR-100 Decision 1 as
amended), `--poll-interval` stays 60. The poll then takes the same path as the step calls: public-CA TLS to the Cloudflare
edge, then `strict` to the origin (ADR-321). The value is declared in `apps/web-platform/infra/inngest-host.tf` and pinned by
Guard 4 of `exec-placement-forward.test.ts`; `hcloud_server.inngest` is not a push-apply target, so the **live host keeps
polling `http://10.0.1.10:3000/api/inngest` until the owner's `inngest-host-replace`**. That replace is the gate (no flag).

> **Superseded 2026-12-03 (#12742, PR #13479), as to "until the owner's `inngest-host-replace`" and "That replace is the gate":** the replace ran on 2026-12-02 and was not enough on its own. The errored private app rows kept a plaintext PUT going until the reviewer-gated `cutover-inngest.yml` `op=archive-stale-apps` archived them (2026-12-03T14:03Z, run 47121247807, #12742 comment 7380826902). The leg is now the ledger row 'dedicated inngest host -> web-platform app sdk_url poll', `cert_verification: on`, and the A7 acceptance ends on the merge of PR #13479 (closure addendum in `knowledge-base/legal/audits/2026-11-17-a7-leg2-owner-renewal-inngest-sdk-url-poll.md`).

**Preconditions, in order** (the CLO's conditions; each is a recorded measurement, not an assumption):

1. The #10479 cleanup apply is measured (`strict` on the adopted rule) and #10479 is closed.

   > **Superseded 2026-11-17 (#10479), as to "#10479 is closed":** this means the legal-record closure, not the GitHub issue state. The CLO ruling of 2026-11-13 ("Remedy (c) legality") defines it as "(cleanup apply measured, wording merged, row 7 converted)". Q-1 is recorded as discharged in 'Addendum — 2026-11-16 (post-merge, Q-1)' of `knowledge-base/legal/audits/2026-11-counsel-review-10479.md`, from the 2026-11-16 13:12-13:16Z read (#10479 comment 6917496007) and the CLO ruling of 2026-11-16 (#10479 comment 6946870123). Item 1 is met. Check it against that addendum, never against `gh issue view`: an OPEN issue does not block the replace, and a closed issue without that addendum does not meet item 1. On GitHub #10479 is OPEN (read 2026-11-17), and the owner closes it. Items 2 to 4 are unchanged, and so is the 2026-11-20 limit in item 4.

   > **Superseded 2026-11-17 (#12742), as to "and so is the 2026-11-20 limit in item 4":** that limit is superseded; see the marker under item 4 and `knowledge-base/legal/audits/2026-11-17-a7-leg2-owner-renewal-inngest-sdk-url-poll.md`. Items 2 and 3 are unchanged.

2. #12742's sync-evidence probe field is merged AND is on the image the replace boots. The merge only changes `main`:
   the mint cuts the next `vinngest-v*` tag, the build runs, and the automated pin-bump PR must merge before the dispatch
   (Guard A of `apps/web-platform/infra/cloud-init-inngest-bootstrap.test.sh` stays red on `main` until it does). The bump
   PR auto-merges only when the build's zot mirror reports `ok` and the image carries its revision label; otherwise it is
   opened held for review (and an R12 `mirror_only` rerun holds it too, see the auto-mint recovery table), and someone
   merges it with `gh pr merge <n> --squash`. Read-only check that the pin is current: the `soleur-inngest-bootstrap:vX.Y.Z`
   pin in `apps/web-platform/infra/cloud-init-inngest.yml` (on `origin/main`) equals the newest tag (its `vinngest-` prefix dropped) from
   `git fetch --tags && git tag -l 'vinngest-v*' --sort=-v:refname | head -1`, and
   `gh pr list --state merged --search 'soleur/inngest-pin-' --limit 3` shows that version's bump PR merged. A replace
   dispatched before the pin-bump merges boots the previous image and re-delivers probe_schema=9, which has no `sdk_sync`
   (the registry-empty alert above cannot see a stale non-zero registry).
3. Hop 1 (the Inngest server to the Cloudflare edge, certificate check) is measured against the deployed build.
4. If the replace lands after 2026-11-20, the owner-typed record the CLO ruling requires exists first (the owner
   acceptance recorded by PR #12733 runs to 2026-11-20 only).

   > **Superseded 2026-11-17 (#12742), as to precondition 4:** superseded by the owner's 2026-11-17 renewal before expiry (CLO ruling 2026-11-17), not discharged: nobody typed the record, and it is no longer required for a replace before 2026-12-10. After 2026-12-10 no record of any kind extends ledger row 6; the replace, its measurements and the PR that converts ledger row 6 must land before 2026-12-11T00:00Z.

**Strict-SSL preflight (#12742 item 1; CTO rulings 4, 6 and 10, 2026-11-17; review rulings R1 to R6, 2026-11-18).** Both
jobs that boot `hcloud_server.inngest` from the public-sdk_url user_data, `inngest_host_replace` and the `inngest_host` birth
job (the "server absent" recovery row), run `tests/scripts/lib/inngest-public-sdk-url-preflight.sh` as the step immediately
after `Load infra credentials (tiered)` and before `Terraform init`: unconditional and fail-closed, so no terraform step runs
unless a live read of the Cloudflare config-settings entrypoint passes. The pass predicate and its residuals are written
once, in that script's header; read them there. The step's rationale is in
[apply-web-platform-infra-job-rationale.md](apply-web-platform-infra-job-rationale.md). Every refusal except `[confirm]`
prints one `::error::[<tag>] public sdk_url boot refused (#12742): <message>` line.

The replace takes a typed token, `-f confirm=REPLACE-INNGEST-HOST`; without it the job refuses before the preflight. It is a
typo-guard, not authorization. The birth takes none. The `infra-privileged` environment has no reviewers
(`apps/web-platform/infra/infra-privileged-environment.tf`), so nothing waits for an approval after the dispatch: the
owner's go comes before it. First do "Before any replace, rehearse" below: a CTO ruling holds this dispatch. Then look for the
hold issue, and rehearse to get the server id.

The dispatch:

```bash
gh workflow run apply-web-platform-infra.yml --ref main -f apply_target=inngest-host-replace -f confirm=REPLACE-INNGEST-HOST -f expected_inngest_server_id=<id the rehearsal printed> -f reason='<why>'
```

**Read it yourself first, within 30 minutes of the dispatch (CTO fix-round F2).** A dashboard break-glass to `flexible`
leaves the repo `strict` and every terraform guard green, so only a live read sees it. The read line is the job's own read,
argument for argument (review ruling R3), and the second line runs the job's judge on its output, so a pass here is the same
judgement the job makes:

```bash
f="$(mktemp)"
timeout 90 doppler run --preserve-env --only-secrets CF_ZONE_ID,CF_API_TOKEN_RULESETS,DOPPLER_PROJECT,DOPPLER_CONFIG -p soleur -c prd_terraform -- plugins/soleur/scripts/cloudflare-readonly.sh config-entrypoint > "$f"; echo "read exit $?"
bash tests/scripts/lib/inngest-public-sdk-url-preflight.sh --from-file "$f"
```

**Run this pair once after the merge, before the first replace dispatch: that run is the owner's discharge of the CTO's two
post-merge checks** (`knowledge-base/project/specs/archive/20261119-105944-feat-one-shot-12742-public-sdk-url-poll/decision-challenges.md`,
"Review-round rulings"). A pass proves both: Cloudflare stores the strict rule's expression in the exact host-literal text
the judge matches (R1/R2), and `--only-secrets` still hands the wrapper `DOPPLER_PROJECT` and `DOPPLER_CONFIG` (R3;
measured 2026-11-19 with doppler CLI on `prd_terraform`: both arrive set, exit 0). A refusal is read in the table below.

**Refusal tags.** No bypass exists: the only way past a refusal is to fix its cause and dispatch again.

| Tag | What it means | What to do |
|---|---|---|
| `confirm` | The replace was dispatched without the exact token. | Re-dispatch with `-f confirm=REPLACE-INNGEST-HOST`, and `-f expected_inngest_server_id=<id the rehearsal printed>` for a real replace. |
| `ruleset-id`, `no-match`, `all-disabled`, `last-not-strict`, `trailing-weak` | Cloudflare's live posture fails the predicate (or the read hit the wrong zone or token). | Do not re-dispatch. Read `config-entrypoint` with the pair above, fix the posture through terraform (`apps/web-platform/infra/seo-config-rules.tf`), then dispatch again. |
| `strict-not-host-wide` | The last strict app rule's expression is not exactly the host-literal shape, so it may not cover every request. | Do not re-dispatch. Compare the rule in `apps/web-platform/infra/seo-config-rules.tf` with the pair's output. If the `.tf` holds exactly `(http.host eq "app.soleur.ai")` (or the `in {...}` form) and the projection still shows `host_literal_only` false, Cloudflare normalised the stored text: open a fix PR to the judge (`hostlit` in `plugins/soleur/scripts/cloudflare-readonly.sh`). Otherwise fix the rule through terraform, then dispatch again. |
| `wrapper-unverified` (`upstream-error`) | Cloudflare or the network failed the read. | Re-dispatch once. If it repeats, stop and record it. |
| `wrapper-unverified` (any other reason) | The wrapper refused the read. | Follow the "What to do next" table in the header of `plugins/soleur/scripts/cloudflare-readonly.sh`; for `account-owned-unsupported`, that header's own paragraph (stop, CTO ruling). |
| `wrapper-rc` | The read exited non-zero without a verdict line. | Exit 64: the wrapper's own refusal (`guard_source` / `load_credential` in `plugins/soleur/scripts/cloudflare-readonly.sh`): the Doppler project or config it sees is not `soleur` / `prd_terraform`, a token shape it cannot carry, or a `CF_ZONE_ID` that is not a 32-character hex id. Exit 1: a doppler CLI error, so read doppler's message in the job log. "the following secrets you are trying to include do not exist in your config" means a secret the `--only-secrets` list names (`CF_ZONE_ID`, `CF_API_TOKEN_RULESETS`) is absent from the config and never reached the wrapper (measured 2026-11-19): restore it in `prd_terraform`. Any other exit-1 message is auth or a wrong token: run the pair above locally to see it. A secret that exists but is empty does reach the wrapper and arrives as `wrapper-unverified` (`no-credential`), not here. Exit 124: the 90 s timeout; re-dispatch once. Any other code is a doppler CLI error: run the pair above locally to see it. |
| `empty-read` | The read printed nothing: the doppler or wrapper call failed before printing. | Run the pair's read line alone and read its exit code (`read exit <n>`), then use the `wrapper-rc` row. |
| `no-token` | `DOPPLER_TOKEN` is empty in the job. | `secrets.DOPPLER_TOKEN` is absent from the job: the owner restores it. Locally, use the pair above (its judge needs no token). |
| `shape`, `malformed` | The wrapper's projection changed shape. | Projection drift: a fix PR to the wrapper or the judge, never a re-dispatch. |
| `xtrace`, `no-tool`, `no-wrapper` | Runner or checkout defect (tracing on, `/usr/bin/jq` or doppler missing, the wrapper missing). | Fix the runner or the checkout, then dispatch again. |
| `no-input` | Local `--from-file` only: the captured file is not readable. | Re-run the read half of the pair above. |

**Residuals.** The predicate's residuals are in the script header. One belongs to the dispatch, not the script: the
preflight is a one-time read at dispatch, so a later dashboard flip is caught only by
`.github/workflows/scheduled-terraform-drift.yml`, and the server keeps re-pinging errored rows every 60 s for the life of the host.

<!-- lint-infra-ignore start: describes the pre-existing OPERATOR_APPLIED_EXCLUSIONS break-glass (a local untargeted apply the HALT messages print); owner-reserved recovery, not a prescribed agent step -->
**The ungated path.** A local, untargeted `terraform apply` (the OPERATOR_APPLIED_EXCLUSIONS break-glass) plans a replace of
`hcloud_server.inngest` because its user_data changed. Run the pair under "Read it yourself first" before it and abort on
any refusal; if the plan replaces the Inngest host and you did not mean to, `-target` around it.
<!-- lint-infra-ignore end -->

**Every public-sdk_url boot carries three risks**: a stale non-zero registry the registry-empty alert cannot see, the #7228
first-sync double-fire, and a stale private-URL app row that keeps the plaintext poll alive while it errors. They apply to an emergency
replace or birth too, not only the owner's planned window: after any such boot, read the first post-boot run of each cron
function for a duplicate (two runs inside one schedule slot) before declaring recovery. Since probe_schema=10 the first and
third risks are readable in the `SOLEUR_INNGEST_SERVER_PROBE` row (below), once a schema-10 host serves.

**Post-replace checks, read-only:**

- Read the new host's probe rows:
  `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 3h --grep SOLEUR_INNGEST_SERVER_PROBE`
  (or `doppler run -p soleur -c prd_terraform -- scripts/inngest-host-state.sh`, which prints `sdk_sync` and
  `sdk_app_url`). `registry_fns` is a positive integer
  once `uptime_s` passes 900 (the alert above pages otherwise).
- If the registry is empty, re-register with the explicit `PUT https://app.soleur.ai/api/inngest` (step 4 above).
- The stored app `url` rows: Inngest `pollSDKs` walks EVERY stored `app.Url`, not only the `--sdk-url` seed. It re-pings a row
  only while that row carries an error, plus the boot pings per `--sdk-url` (1 PUT on v1.45.1, 2 on v1.53.0; #12787), so a surviving
  private-URL row would send a plaintext poll after the replace whenever it errors. Leg 2 (and item 4) passes only when the
  row shows `sdk_sync=ok` and `sdk_app_url` is exactly one entry, `https://app.soleur.ai/api/inngest!ok`. Any other entry
  means the private row survives. This is read, not paged; the fix is
  [Stale app rows: `op=archive-stale-apps` (#12742)](#stale-app-rows-oparchive-stale-apps-12742). Truncation residual: `logger` cuts the row's
  tail past 1024 B, and a row whose `redis_key_patterns` is near its 400 B cap can exceed that; a cut at an entry boundary
  can mimic the single-entry pass. Before trusting a single-entry pass, read `redis_key_patterns` in the same row and confirm
  it is well under 400 B.

  | Field | Value | Meaning |
  |---|---|---|
  | `sdk_sync` | `ok` | No registered app row carries an error. A healthy row is not re-polled, so an outage after registration stays `ok` (#12787). |
  | `sdk_sync` | `error` | At least one app row carries an error: its last poll failed, or it holds the boot `unreachable` placeholder; `sdk_app_url` says which. |
  | `sdk_sync` | `no_apps` | The server lists no apps at all (measured). |
  | both | `__UNREADABLE__` | The question applied and could not be answered (not serving, no jq, a non-200 or partial GQL answer, drift). Never a pass. |
  | both | `n/a` | The web host's row; the question does not apply there. |
  | `sdk_app_url` | `<url>!<ok\|error>,...` | One entry per app, the URL without userinfo, query or fragment. Capped at 160 B (the row must fit logger's 1024 B) on an entry boundary; a trailing `+<n>` counts the entries dropped. |
  | `sdk_app_url` | `none` | Measured: zero apps (pairs with `no_apps`). |

- The private-IP rejections logged by `apps/web-platform/lib/auth/resolve-origin.ts` for `10.0.1.10:3000` stop: a Better Stack
  `SELECT count()` of those rows falls to 0 after the replace.
- Watch the #7228 double-fire probe after the replace: the sync checksum includes the URL, so the first sync is not
  deduplicated.
- Mixed-build residual (ADR-100 Decision 1 amendment): while web-2 serves (it is drained since #12983; a sync can still reach it
  on the paths ADR-068 addendum 2026-11-29 names), each sync may land on either host; during a rolling deploy with mixed builds, consecutive syncs can alternate between two function/cron sets.
  Bounded by the deploy window (same last-writer shape as the app's boot `PUT`); read `registry_fns` again after the deploy
  finishes, not during it.

The carrier comment in `inngest-bootstrap.sh` (it said the server "polls the co-located web-platform") was refreshed by
#12742, which changes that file for a real reason (the schema-10 emitter), so no comment-only image release was minted.

## Pre-destroy interlocks and the rehearsal (#10544, #13204, #13360, #13535, #13663)

Why these exist: ADR-100 addendum 2026-12-08. This section is the operator recipe.

**Before any replace, rehearse.** One replace serves #14331, #14370 and #13778. It also carries the #13634 render, PR #14890
and the rotation of both host tokens (ruling Y6, in `decision-challenges.md` of
`knowledge-base/project/specs/archive/20261229-112706-feat-one-shot-14331-inngest-tokens-out-of-state/`; ruling F13 of
PR #14986 set the limits below). Do not dispatch `inngest-host-replace` before every item of section 4 of
`cto-ruling-2026-12-28.md` in that folder is done.

- The hold covers the rotation of the flip token or the boot token too: never replace either host token alone.
  `inngest_flip_read` is another token; its repair is not held.
- Exception: an outage that needs a replace, or evidence that a host token was used. Then ask the owner at once.
- A lost host is not a replace: ask the owner at once, then follow the state to dispatch matrix, which ends in
  `apply_target=inngest-host`. This ruling does not hold that.
- `plan_only` rehearsals are not held by this ruling; each still needs the owner's go for its exact command.

Then check that no open issue has a title that starts with "Inngest host replace on hold". The lookup is read-only and needs
no go:

```bash
gh issue list --repo jikig-ai/soleur --state open --limit 20000 --json number,title --jq '[.[] | select(.title | startswith("Inngest host replace on hold"))]'
```

Only exit code 0 with `[]` is clean. Anything else stops the replace and the two token rotations, but not a rehearsal. If such
an issue is open, read its reason and escalate to the owner. #15009 carries the ruling above until section 4 is done; the
owner's go under the exception clears it for that one replace. Any other one can mean that the replace would destroy the last
working volume key (`inngest-luks-cutover-6894.md`, "Before any host replace after a restore from state"), and a go under the
exception does not clear it.
The rehearsal does not check this.

The rehearsal is read-only (it stops before any apply) and is the only place the
exact real-dispatch command is printed. It still needs the operator's go for this exact command:

```bash
gh workflow run apply-web-platform-infra.yml -f apply_target=inngest-host-replace -f confirm=REPLACE-INNGEST-HOST -f plan_only=true -f reason="rehearsal: read the live id and the interlock verdicts"
```

Its log carries one `::notice::[inngest-rehearsal] live_id=<id> before_id=<id> would_refuse=<n> instrument_faults=<n>
command=<printed|withheld>` line and, when every interlock passed, the real-dispatch command with
`expected_inngest_server_id` filled in; the step summary repeats both with each verdict. The command is withheld while any
interlock would refuse or could not run, and when the Hetzner project holds no `soleur-inngest` (a lost host is reborn by
`apply_target=inngest-host`, never replaced). The inherited-flag step writes the summary and a `::warning::` for `done`; `armed`, `flipping`, an unset flag and any
value outside the allowlist are `::warning::` annotations; `flushed` logs a plain line (it self-heals). A real replace is a second, separately approved dispatch of that printed command.
Read the line without the summary:
`gh run view <run-id> --log | grep -F '[inngest-rehearsal]'`.

**Reading a refusal.** The runner renders `::error::` as `##[error]` in a log, and a step's own script text also lands
there, so grep the rendered form of the failed steps: `gh run view <run-id> --log-failed | grep -F '##[error]['`. A
rehearsal's job is green, so `--log-failed` shows nothing for it: read its full log instead,
`gh run view <run-id> --log | grep -F -e '##[warning]would refuse: [' -e '##[error]['` (its downgraded refusals, and a
plan-derived scope refusal the rehearsal carried to its report). The annotations themselves:
`gh api repos/jikig-ai/soleur/check-runs/<job-id>/annotations --jq '.[].message'`, with the job id from
`gh run view <run-id> --json jobs`. When the host was born or replaced but never emitted, the log carries a
`BOOT_STAGE read:` line with the `scripts/betterstack-query.sh` command for its first failing stage.

| Tag | Meaning | Remedy |
|---|---|---|
| `image-version-mismatch` | the pinned bootstrap image (replace) or the dispatched tag (`deploy-inngest-image`) bakes a CLI version or sha different from `inngest.tf` | replace, baked OLDER: wait for the auto-authored pin PR (`inngest-cli.provenance.md` step 7), then re-dispatch; replace, baked NEWER: `inngest.tf` was reverted ahead of the image, finish the rollback (its IREF and ledger sentence too). `deploy-inngest-image`: the tag and `inngest.tf` on `main` must name the same build, so a patch or a rollback lands on `main` first |
| `scope-out-of-ledger` | the pinned CLI version or arch is not the build ledger row 6 names as verified | a NEW build: the hop-1 re-take and its evidence comment on #12742, then the ledger sentence; editing the sentence alone is not the remedy. A ROLLBACK to a build already measured (v1.45.1 linux amd64, #12742 comment 7317031018): rotate the sentence back in the same revert commit, citing that comment (`inngest-cli.provenance.md`, Previous known-good pin) |
| `scope-ledger-unreadable` | the ledger row is missing, duplicated, or carries zero or two scope sentences, or one that does not read exactly `Hop 1 is verified for Inngest vX.Y.Z linux <arch> only` (a negated or hedged form) | repair the ledger row |
| `foreign-secret-name` | `soleur-inngest/prd` holds a name the boot isolation check rejects (names only, never values) | remove the name from the config, or admit it in the `CHKEOF` check in `cloud-init-inngest.yml` |
| `names-floor` | fewer than six admitted names | restore the missing admitted secrets |
| `names-luks-key` | the config holds no `INNGEST_REDIS_LUKS_KEY`; the new host would stop at boot because it cannot open the Redis volume | never read, copy or type the value: this check reads names only, so a wrong value passes it and the new host still cannot open the volume. Follow `inngest-luks-cutover-6894.md` §5c, row "Doppler secret deleted": a `manual-rerun` of the per-merge apply, on the owner's go, puts back the value held in state. If that plan would also create `random_password.inngest_redis_luks`, stop: state lost it too. The restored name clears this refusal and proves nothing about the value: before you dispatch the replace again, read "Before any host replace" at the end of Route B in that section |
| `id-pin-missing` / `id-pin-mismatch` | the pin is absent, malformed, `none`, or disagrees with state, the live read, or the apply-time re-read (id, name or `app` label) | rehearse again, read the live id from its `[inngest-rehearsal]` line, approve the new printed command; no destroy happened. A `id-pin-mismatch` line's `api_ids=` carries the live ids |
| `id-pin-unreadable` | the Hetzner server read failed or is not a server list (an instrument fault, never zero servers) | re-run; if it persists, check the Hetzner API status and `HCLOUD_TOKEN` in `prd_terraform` |
| `instrument-fault` | a read failed (Doppler, crane, the ledger, the plan); never a pass, never downgraded, and a rehearsal stops on it too | re-run; `names-token` means that the flip-read token is empty in the job: use the "is empty" case in [the case list](#the-inherited-done-preflight-how-it-reads-the-flag-and-why-8252-9927). `names-read` comes after a green inherited-done step, which made the same read with the same token, so do NOT rotate the token: re-run, and if it repeats while Doppler is healthy, the fault is in the check's own environment (`child_env` in `tests/scripts/lib/inngest-replace-preflight.sh`). If another persists, the `stage=` in the line says which read (`scope-read`, `scope-plan`, `image-read`, `image-config`, `image-digest`, `priv`, `crane-install`, `crane-login`, `names-token`, `names-read`, `names-extract`, `names-shape`, `names-exec`, `names-output`). `crane-install` and `crane-login` need github.com and GHCR: during their outage there is no fallback, and no destroy happens |
| `xtrace` / `usage` | the preflight was run under shell tracing (a credential is in scope) or with bad arguments | a workflow edit introduced it; revert it |

**What the birth path runs.** `apply_target=inngest-host` runs `scope` (before terraform and on the plan) and the
first-probe liveness gate, not `image` or `names`: it has no destroy to protect, its credential scope stays the birth
job's, and a foreign name or a stale IREF shows as a failed liveness gate whose BOOT_STAGE read names the stage. A CLI
patch reaches the live host only once its hop-1 re-take and ledger sentence land, by design (#13535).

**Break-glass.** The owner-reserved local untargeted `terraform apply` (the `apply` job's host-create HALT text names it)
runs none of these interlocks: no scope, image, names, id-pin or liveness gate. It is the last resort when an interlock
itself is broken, never the route around a refusal it reports correctly.

**The zot half of #13204 is not gated** (#13758). If the new host cannot pull the pinned digest from zot, backfill it:
`gh workflow run build-inngest-bootstrap-image.yml --ref main -f ref=vinngest-v<X.Y.Z of the IREF pin> -f mirror_only=true` (digest-preserving; never the default rebuild, which moves the pinned digest).

## Stale app rows: `op=archive-stale-apps` (#12742)

**Why the rows exist and persist.** The dedicated host keeps one app row per URL it has ever synced, in its Supabase
Postgres backend, not in Redis, so a host replace never removes them and they never clear by themselves. Two placeholders
from the private-URL era were measured beside the public row on 2026-12-02 (before this op ran):
`http://10.0.1.10:3000/api/inngest` and `http://localhost:3000/api/inngest`, both named `""`, owning no functions, both
`error`. Under `inngest start` (Poll=false) v1.45.1 and v1.53.0 ping every row whose `error` is non-empty on every 60 s
tick, so while such a row is stored the host sends a signed plaintext `PUT` to its URL every minute; the dry-run shows
whether they are still there. This op archives exactly those two rows with `deleteApp(id)` (a soft delete). It is
forward-only: there is no restore op (CTO ruling, 2026-12-02). Decision: ADR-100 addendum
2026-12-02. Rulings and guard design: `knowledge-base/project/plans/archive/20261202-231638-2026-12-02-feat-inngest-archive-stale-apps-op-plan.md`
("Technical Rulings"). The hook is `apps/web-platform/infra/inngest-archive-stale-apps.sh`; its header holds the contract.

**Never `deleteAppByName`.** It deletes the first row whose name matches, and every placeholder is named `""`, so it can hit
the wrong row. No code calls it (`inngest-archive-stale-apps.test.sh` pins its absence); do not add a call, not even for a
one-off.

**What the merge itself does on web-1 and web-2 (no dispatch needed).** The PR that added this op restarts services on
both web hosts when it merges. The infra-config push (`apply-deploy-pipeline-fix.yml`) delivers the hook and its
`hooks.json` entry, and `webhook.service` restarts: the handler restarts itself after a `hooks.json` change, and
`infra_config_handler_bootstrap` re-runs because `infra-config-apply.sh` and `infra-config-install.sh` changed. The push
apply of `apply-web-platform-infra.yml` re-fires `terraform_data.journald_persistent` and `journald_persistent_web2` for
`vector.toml`, which restarts `systemd-journald` and `vector.service`. Guards: the `hooks.json` parse gate in
`infra-config-apply.sh` (`HOOKS_PARSE_OK=0`) keeps the previous hook table and skips the self-restart when the render
does not parse, and the `vector validate` step in `server.tf` restores `vector.toml.prev` when the new config fails.
Known race (77a219ef32, the nonce-1 note in `apps/web-platform/infra/push-infra-config.sh`): the webhook restart and the
push can land in the same apply, and the push then gets a 202 from a restarting webhook with no files written. The run
first retries once by itself (#7104): its verify step prints `::warning::STALE FRAME ... Deferring the verdict to a single
bounded re-push` and re-pushes in the same run, so a still-running run with that warning needs nothing yet. Only a red
conclusion (for example `files_total` below the expected count, or `RE-PUSH DID NOT DELIVER`) needs the nonce PR. Do NOT
re-run it or dispatch it by hand: it pushes only when its plan replaces `terraform_data.deploy_pipeline_fix`, so a plain
re-run or a `workflow_dispatch` with no repo change plans no replacement and pushes nothing. Bump the `redeploy-nonce`
line in `push-infra-config.sh` (the `#   redeploy-nonce: <tag>` comment at the end of its REDEPLOY NONCE block) through a
PR; `deploy_pipeline_fix` hashes that file, so the merge re-fires only the push, with no webhook restart. "The nonce PR"
below means this.

**Reading a run (every step below).** Find the run, then print its notices and errors:

```bash
gh run list --workflow cutover-inngest.yml -L 3
gh run view <id> --log | grep -E '(::|##\[)(notice|error|warning)(::|\])'
```

`gh run view <id> --json url` is the link to hand the owner for the write's approval. The marker carries no run id: the
marker row of a run is the one whose time falls inside that run's `createdAt`/`updatedAt` (`gh run view <id> --json
createdAt,updatedAt`); the shared concurrency group means no two archive runs overlap.

**1. Dry-run (ungated, reads only).** It runs in `deploy-channel` and writes nothing:

```bash
gh workflow run cutover-inngest.yml --ref main -f op=archive-stale-apps-dry-run
```

Expected output, word for word (the hook's JSON body; the run's `::notice::` carries the same fields). `<uuid-*>` are the
row ids, `<N>` the function count:

```text
{"mode":"dry-run","outcome":"would_archive","selected":[{"id":"<uuid-a>","url":"http://10.0.1.10:3000/api/inngest"},{"id":"<uuid-b>","url":"http://localhost:3000/api/inngest"}],"public":{"id":"<uuid-p>","function_count":<N>},"functions_total":<N>}
```

It matches only when: `outcome` is `would_archive`; `selected` holds exactly those two URLs (either order) and nothing else;
`function_count` equals `functions_total`; and both equal `registry_fns` in the newest dedicated `SOLEUR_INNGEST_SERVER_PROBE`
row. **Approve the write only if it matches.** `outcome=nothing_to_archive` with an empty `selected` means the rows are
already archived: there is nothing to dispatch. A `REFUSED` line is read in the reason table below.

Before approving the write, also confirm that this dry-run's own marker reached Better Stack:
`doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 1h --grep SOLEUR_INNGEST_ARCHIVE_STALE_APPS`
must show a `SOLEUR_INNGEST_ARCHIVE_STALE_APPS mode=dry-run` row from this run. That proves the vector.toml allowlist for
the `inngest-archive-stale-apps` tag is live on web-1, so the write's own marker will arrive too. If the row is absent, do
not approve: the vector.toml change has not reached the hosts yet. It reaches them through the push apply of
`apply-web-platform-infra.yml` (`terraform_data.journald_persistent` and `journald_persistent_web2` hash vector.toml;
`deploy_pipeline_fix` does not). Wait for that apply to finish
(`gh run list --workflow apply-web-platform-infra.yml -L 3 --json databaseId,status,conclusion,headSha`, success on the
merge SHA), then run the dry-run again.

**2. Write (reviewer-gated).** The owner's typed go comes first; then:

```bash
gh workflow run cutover-inngest.yml --ref main -f op=archive-stale-apps
```

The run waits in the `inngest-cutover` environment for the reviewer approval; that approval is the production-write
authorization (`hr-menu-option-ack-not-prod-write-auth`). Approve it only right after a matching dry-run. Success prints the
archived ids and URLs (the hook's JSON, printed once) and the verification read below.

Dispatch the write only when the approver is ready to approve it at once. While it waits for approval the run holds the
`deploy-inngest-restart` concurrency group, which blocks `deploy-inngest-image`, `restart-inngest-server` (including the
watchdog's automatic restart of a wedged scheduler) and `inngest-key-rotate`; a second arrival in the group cancels the
earlier pending one. If it will not be approved within minutes, reject it in the environment review, or cancel it
(`gh run cancel <id>`).

**HTTP 000 on the write op means the state is unknown.** The orchestrator's 60 s request timed out, and the hook may still
be running or may have written. Do not re-dispatch `op=archive-stale-apps` straight away:

1. Wait at least the hook's worst-case runtime plus a margin, about 2 minutes (the hook's worst case is 40 s; the
   arithmetic is at the `_sig_curl` call in `_archive_call`).
2. Run the dry-run. Any stale row it still lists was not archived; a fresh apply (the same reviewer gate) archives it.
   `nothing_to_archive` means the timed-out run finished the job.
3. What could have been archived: the pre-write dry-run's `selected` ids are the upper bound (`deleteApp` only touches
   those ids). The hook's marker is the second source,
   `doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 2h --grep SOLEUR_INNGEST_ARCHIVE_STALE_APPS`
   (field `archived=`).
4. Confirm no function moved: the next hourly probe row's `registry_fns` must equal the pre-write dry-run's
   `functions_total` (the verification read in step 3 below).

**3. Verification (read-only).**

- After the next hourly probe:
  `doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 2h --grep SOLEUR_INNGEST_SERVER_PROBE`.
  On the newest `host_role=dedicated` row, pass is `sdk_sync=ok` and `sdk_app_url=https://app.soleur.ai/api/inngest!ok`
  only (one entry, no `+<n>` suffix), with `registry_fns` unchanged from the dry-run's `functions_total`. Apply the
  truncation check under [Post-replace checks](#public-sdk_url-poll-10538-remedy-c) before trusting a single-entry pass.
- After the next web-1 container start (the next web deploy): zero rows in its first 5 minutes from

  ```bash
  doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 15m --grep 'Rejected origin:' --limit 500 \
    | jq -R -r 'fromjson? | .raw? | fromjson? | tostring | select(contains("Rejected origin:") and contains("10.0.1.10:3000"))'
  ```

  read 5 to 10 minutes after the start so the window covers it. A row counts only when its decoded text carries BOTH
  `Rejected origin:` and the IP: `webhook.service` runs `-verbose` and journals each hook's command output, and this op's
  own dry-run, apply and `archived=` lines carry `http://10.0.1.10:3000/api/inngest`, so a match on the IP alone reads
  red whenever an archive run falls inside the window. Match the IP without a scheme: the logged origin's scheme depends
  on `x-forwarded-proto`, so `http://` is not guaranteed. `apps/web-platform/lib/auth/resolve-origin.ts` logs
  `[resolve-origin] Rejected origin:` once per process ("repeats suppressed until restart"), so a long-running process proves
  nothing either way. A surviving row pings within 60 s, so a fresh process would log it within its first minutes.
  Positive control, before the write: the same query and filter over the PREVIOUS container start
  (`--since <start> --until <start + 10m>`, ISO-8601 UTC) must return at least one row (a `Rejected origin:` row naming
  the IP, never a webhook output row). Take the start
  from that deploy's `CRON_DRAIN: waited` row on web-1, logged just before the prod stop (the swap anchor the Link TLS
  section uses). If the control returns zero rows, this leg proves nothing; rely on the probe leg above.

**4. No restore op.** The archived rows are inert. Recovery is dry-run then apply; a lost public row is fixed by the SDK
re-sync. The predicates and the postcheck prove an archived row owned no function and the public row did not move, so there
is nothing to roll back; re-creating a placeholder would only bring the per-minute ping back. If the public row is ever
missing (`public_missing`, `sdk_sync=no_apps`, or `registry_fns` falls to 0), the fix is the SDK re-sync: the next web
deploy, or the explicit `PUT` in step 4 of [Registry-empty alert (#10538)](#registry-empty-alert-10538), under the same go.

**Reason table.** Every non-success prints one line
`inngest-archive-stale-apps: <REFUSED|PARTIAL|POSTCHECK_FAILED|FAILED> mode=<m> reason=<reason> [postcheck=<token>] [rc=<n> line=<n>] [archived=<id>@<url>,...]`;
the run's `::error::` repeats the status, the reason and those fields, and points here. This table is the only place the
next actions are written. Refusals happen before any write. "The dry-run" is
`gh workflow run cutover-inngest.yml --ref main -f op=archive-stale-apps-dry-run`; "the marker read" is
`doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 2h --grep SOLEUR_INNGEST_ARCHIVE_STALE_APPS`.

| reason | meaning | next action |
|---|---|---|
| `bad_mode` | the request was refused before any read. The dispatcher cannot choose `mode` (`_archive_call` derives it from the op) or `hook` (a literal), so from a real dispatch it means the hook script or its `hooks.json` entry on the host has drifted from the repo | re-deliver through the nonce PR (bump the `redeploy-nonce` line in `apps/web-platform/infra/push-infra-config.sh`; see the merge paragraph above). A manual `apply-deploy-pipeline-fix.yml` dispatch with no repo change plans no replacement and pushes nothing. After the merge, wait for that run's success (`gh run list --workflow apply-deploy-pipeline-fix.yml -L 3`), then the dry-run |
| `link_env_invalid` | the host's link env file (`/mnt/data/inngest-link/inngest-link.env`) is neither valid shape; the probes fall back to plaintext http there, the write path refuses. Nothing was read | the next web deploy's resolver (`resolve_inngest_link` in `ci-deploy.sh`, [Link TLS (#10136)](#link-tls-10136)) rewrites it; after that deploy, the dry-run. If it repeats, stop and hand it to the owner |
| `dependency_missing` | `inngest-registry-probe.sh` is not beside the script | re-deliver through the nonce PR, as for `bad_mode` (a manual dispatch pushes nothing); after its `apply-deploy-pipeline-fix.yml` run succeeds, the dry-run |
| `read_failed`, `gql_errors`, `malformed` | the state could not be read completely | `gh workflow run cutover-inngest.yml --ref main -f op=inventory`, then the dry-run |
| `duplicate_id` | two rows in the read share an id (impossible in Postgres, where the id is the key), or a selected row has the public row's id: the response is not what the database holds | stop; never archive. An engineer reads the dry-run output and the link state |
| `unexpected_app`, `public_missing`, `duplicate_public`, `duplicate_url` | the row set is not the expected three | stop; an engineer reads the dry-run output |
| `public_row_error`, `public_row_empty` | the public row is unhealthy | fix the SDK sync first (next web deploy, or the `PUT` re-sync above) |
| `not_placeholder`, `owns_functions`, `not_stale` | a stale-URL row does not look like a dead placeholder | stop; never archive it |
| `delete_failed` (`PARTIAL`, or `FAILED` when nothing was archived) | a `deleteApp` failed. `PARTIAL` lists the selected rows the re-read no longer shows (else the confirmed deletes). `FAILED` means no archived row to report: with a readable re-read nothing was archived; with `postcheck=postcheck_unreadable` no delete was confirmed and the failed row's state is unknown (its delete may have landed with the answer lost). `postcheck=` compares the re-read with the pre-write read (`none` means no function count moved), or is `postcheck_unreadable` when the re-read failed | read `postcheck=`: anything but `none` is handled as the row of that token below. Then the dry-run, then apply for what it still lists |
| `stale_remaining` | a stale row is still listed after the deletes | the dry-run, then apply for what it still lists |
| `postcheck_unexpected_rows` | after the deletes the read lists a row that is neither the public row nor a stale row, or a second public row | stop; an engineer reads the dry-run output |
| `public_row_changed` | after the deletes the public row is missing or has another id | the SDK re-sync (step 4), then the dry-run; confirm `registry_fns` in the next probe row (step 3) |
| `functions_changed`, `public_functions_changed` | a function count moved between reads | check whether a web deploy overlapped the run: list both deploying arms (`gh run list --workflow web-platform-release.yml --event workflow_run -L 5 --json databaseId,createdAt,updatedAt` and the same with `--event workflow_dispatch`), then count a run only if its own deploy job succeeded (`gh run view <id> --json jobs -q '.jobs[]\|select(.name=="deploy")\|[.conclusion,.startedAt,.completedAt]\|@tsv'`; a run-level `success` with `skipped` deployed nothing); the dry-run after it |
| `postcheck_unreadable` | the re-read failed | the dry-run |
| `internal` (`FAILED`) | the script died before writing an outcome; `rc=`/`line=` locate it and `archived=` lists the confirmed deletes | the marker read (same fields); then the dry-run |

**Re-appearance (#13371).** `inngest-bootstrap.sh` defaults `SDK_URL` to `http://127.0.0.1:3000/api/inngest` (stored as
`http://localhost:3000/api/inngest`). A boot without the rendered `sdk_url` upserts that row again and un-archives it; the
hourly probe then shows `http://localhost:3000/api/inngest!error` in `sdk_app_url`. Read it after every host replace or
birth (the post-replace checks above); if it is back, confirm the boot rendered `sdk_url`, then run steps 1 to 3 again.

## Arming the probe heartbeat (#9703)

`betteruptime_heartbeat.inngest_server_probe` (`soleur-inngest-server-probe-prd`, period 3600, grace
1800) is the dead-man's-switch for `logtail_exploration_alert.inngest_luks_wrong_volume`, which reads a
silent probe pipeline as healthy. It ships born paused. Its feeder is
`.github/workflows/scheduled-inngest-probe-heartbeat.yml`, started every 15 minutes by the watchdog
dispatch clock (ADR-248; the `schedule:` fallback alone delivers one run every 2-7 h and cannot hold the
5400 s budget), which runs `scripts/inngest-probe-heartbeat-feeder.sh`: it queries the Logs
warehouse for the newest `host_role=dedicated` `SOLEUR_INNGEST_SERVER_PROBE` row and beats the heartbeat
only when that row is at most 4500 s old and the heartbeat is **unpaused**. While the heartbeat is
paused the verifier reports `verdict=fresh_heartbeat_paused` and sends nothing, so a paused heartbeat is
**fed but not armed**. It was armed on 2026-10-12 through the command below: read-back
`status=up paused=false`, and feeder runs 38264380002 (forced), 38265381453 and 38267189184
(clock-dispatched) each reported `verdict=beat http=200`. That is a dated record: read the live state from
Better Stack, not from this paragraph.

Since #10390 the beat also certifies the **serving verdict**, not just row freshness: the feeder grades
the same freshest row's `server_active`/`http_code`/`cutover_flag` through the shared
`classify_dedicated_host` def and beats `<url>/fail` on `not-serving` (verdict `fail_beat` — an intended
immediate incident), beats normally on `healthy` and `stopped-by-brake`, and withholds
(`verdict=serving_unavailable`, exit 3) when the fields do not grade to a verdict.

**After a host replace plus `op=resume`, this heartbeat stays down for up to about 1 h.** The probe timer
fires at boot + 90 s and then hourly (`OnUnitActiveSec=1h`), so the feeder sees no fresh dedicated probe row
until the next hourly fire, and the heartbeat reads `down` for that stretch although the server is fine. That
is not a serving outage: the 60 s `soleur-inngest-server-prd` heartbeat is the real serving signal, so read
that one before treating a down probe heartbeat as an incident in the first hour after a replace.

**Reading the feeder (no SSH).** Each run prints one `inngest-probe-feeder: verdict=<v> ...` line. Once
the warehouse has answered it carries `rows_total rows_probe rows_host rows_dedicated newest_dt lines
dt_rejected` (and `age_s`), so an empty warehouse, a host or role filter dropping rows, rows that arrived
in an unreadable shape (`lines` above `rows_total`) and a stale-but-present row are told apart from that
one line. `dt_rejected` counts dedicated rows excluded because their timestamp is not in the warehouse's own
shape (for example it carries a zone offset); `newest_dt` ignores them, so `producer_silent` or
`row_unusable` with `dt_rejected` above 0 is a timestamp-format fault to check first, not a dark pipeline.
`query_failed`, `clock_malformed`, `usage`, `trap_remapped`, `xtrace_refused` and the empty-window
`no_rows` form carry no complete funnel. `heartbeat_not_unique` carries `paged=1` when the API reports a
further page (the feeder then refuses to trust a page-1 answer). A run that died before printing any marker
(the script missing, a parse error) prints `verdict=no_marker rc=<n>`.
Exit 0 means exactly `beat`, `fail_beat` or `fresh_heartbeat_paused` (`--selftest` is the one other zero and is never
run by the workflow). Verdicts: `no_rows` / `producer_silent` (no fresh dedicated probe row; the probe
pipeline is dark, which is what this heartbeat exists to report), `row_unusable` (no readable timestamp
among the dedicated rows, or the newest is future-dated; a data fault, not proof the pipeline is dark),
`query_failed` (warehouse unreadable; says nothing about the store), `beat_failed` (a fresh row existed
but the heartbeat could not be resolved or delivered), `serving_unavailable` (a fresh row existed but its
serving fields did not grade to a verdict — withheld, never a false beat either way). The Sentry monitor
`scheduled-inngest-probe-heartbeat` checks in `ok` only for the three exit-0 verdicts (including `fail_beat`,
whose 2xx /fail POST IS the delivered incident); `error` means
"withheld or failed", not "feeder broken". `bash scripts/inngest-probe-heartbeat-feeder.sh --selftest`
prints `selftest=ok` with no network or credentials. A local run sends nothing ONLY while the heartbeat
is paused; once armed, the same command beats the heartbeat, which is a production write. It needs the
four secrets `BETTERSTACK_QUERY_HOST`, `BETTERSTACK_QUERY_USERNAME`, `BETTERSTACK_QUERY_PASSWORD` and
`BETTERSTACK_API_TOKEN_READONLY` (all in Doppler `prd_terraform`):
`doppler run -p soleur -c prd_terraform -- env -u INNGEST_FEEDER_NOW -u INNGEST_PROBE_ROW_LIB -u INNGEST_CLASSIFY_LIB bash scripts/inngest-probe-heartbeat-feeder.sh`
(the three `env -u` seals keep a stale exported test seam from deciding the verdict). Exit codes are 0 beat
or paused, 3 withheld, 4 beat could not be delivered, 64 usage, 78 tracing refused.

**Arming is a production write to Better Stack.** Run the command below only after the operator has
authorized THIS command as a unit; a menu answer or an earlier approval does not authorize it. It is
one compound command so that the unpause and its rollback live in one shell under a `trap`: a catchable
interruption (INT, TERM, HUP, a shell exit) rolls back, while SIGKILL or a lost machine cannot, and the
Better Stack page at 5400 s is then the only backstop (see "Re-pause" below). It needs a `doppler` login
that can read `prd_terraform` and a `gh` login with `actions: write`. No dashboard step and no SSH step. The write token is read
inside `doppler run` and sent through `curl --config -`; nothing below prints it or the heartbeat URL.
Run it through the Monitor tool, never as a foreground call: it can run for up to 75 minutes.
Expect the forced dispatch to cost one slot of beat-budget tolerance, so read back a second
`verdict=beat` before treating the heartbeat as armed.

<!-- lint-infra-ignore start -->

Preconditions (read-only; the snippet exits non-zero and prints `PREFLIGHT: FAIL <reason>` on any miss):

```bash
# P0  tokens: reads use the READ-ONLY token; only the arm block below reads the write token.
#     (The soak behind this procedure measured the first-sighting lag of a new hourly probe row at under
#     2 minutes; the 4500 s bound assumes lag well under 14 minutes. Re-check it from the run logs'
#     `newest_dt` / `age_s` before arming if the pipeline has been changed since.)
hbr() { doppler run -p soleur -c prd_terraform --silent -- bash -c '
  [[ "$BETTERSTACK_API_TOKEN_READONLY" =~ ^[A-Za-z0-9._~+/=-]{20,}$ ]] || { echo "token shape refused" >&2; exit 78; }
  printf "header = \"Authorization: Bearer %s\"\n" "$BETTERSTACK_API_TOKEN_READONLY" | curl --disable --noproxy "*" -fsS --max-time 20 --config - "$@"' _ "$@"; }

# P1+P2  the feeder is on main, the clock has dispatched the workflow, the latest four completed runs all
# report freshness with the heartbeat still paused, and Sentry received every check-in
preflight() {
  local fail="" n=0 first="" last="" rid ev created log v sent
  git fetch -q origin main && git log origin/main --oneline -1 -- scripts/inngest-probe-heartbeat-feeder.sh | grep -q . \
    || { echo "PREFLIGHT: FAIL feeder not on main"; return 1; }
  while IFS=$'\t' read -r rid ev created; do
    [ -n "$rid" ] || continue
    log="$(mktemp)"; gh run view "$rid" --log > "$log"
    v="$(grep -o 'inngest-probe-feeder: verdict=[a-z_]*' "$log" | tail -1 | sed 's/.*verdict=//')"
    sent="$(grep -o 'sentry-heartbeat: http_code=[0-9]*' "$log" | tail -1)"
    rm -f "$log"
    echo "$rid $ev $created verdict=${v:-none} ${sent:-sentry-heartbeat=none}"
    n=$((n + 1)); [ -n "$first" ] || first="$created"; last="$created"
    [ "$ev" = workflow_dispatch ] || fail="$fail run $rid event=$ev;"
    [ "$v" = fresh_heartbeat_paused ] || fail="$fail run $rid verdict=${v:-none};"
    case "$sent" in *http_code=2[0-9][0-9]) : ;; *) fail="$fail run $rid sentry check-in not 2xx;" ;; esac
  done < <(gh run list --workflow=scheduled-inngest-probe-heartbeat.yml --status completed --limit 4 --json databaseId,event,createdAt --jq '.[] | [.databaseId, .event, .createdAt] | @tsv')
  [ "$n" = 4 ] || fail="$fail saw $n runs, expected 4;"
  [ "$(( $(date -u -d "$first" +%s) - $(date -u -d "$last" +%s) ))" -ge 2400 ] 2>/dev/null \
    && : || fail="$fail the four runs span less than 40 minutes;"   # newest first, so first - last is the span; 3 slots = 45 min nominal, minus per-slot clock jitter
  # P3  live heartbeat state (the URL attribute is deliberately not selected)
  local live
  live="$(hbr "https://uptime.betterstack.com/api/v2/heartbeats?per_page=250" \
    | jq -r '.data[] | select(.attributes.name=="soleur-inngest-server-probe-prd") | [.id, .attributes.status, (.attributes.paused|tostring), (.attributes.period|tostring), (.attributes.grace|tostring)] | join(" ")')"
  echo "heartbeat: $live"
  [ "$live" = "504655 paused true 3600 1800" ] || fail="$fail heartbeat state is '$live';"
  [ -z "$fail" ] && echo "PREFLIGHT: PASS" || { echo "PREFLIGHT: FAIL$fail"; return 1; }
}
preflight
# A manual dispatch inside a slot makes the clock skip it and consumes the budget's one slot of tolerance,
# so do not stack manual runs (the check above cannot tell a clock dispatch from a manual one).
```

Arm (WRITE; poll deadline 4500 s of wall clock, leaving a 15-minute rollback margin inside
`period + grace`):

```bash
set -uo pipefail
EXPECT_ID=504655; NAME=soleur-inngest-server-probe-prd; BASE=https://uptime.betterstack.com/api/v2/heartbeats
hb() { doppler run -p soleur -c prd_terraform --silent -- bash -c '
  [[ "$BETTERSTACK_API_TOKEN" =~ ^[A-Za-z0-9._~+/=-]{20,}$ ]] || { echo "token shape refused" >&2; exit 78; }
  printf "header = \"Authorization: Bearer %s\"\n" "$BETTERSTACK_API_TOKEN" | curl --disable --noproxy "*" -fsS --max-time 20 --config - "$@"' _ "$@"; }
patch() { hb -X PATCH -H 'Content-Type: application/json' --data-binary "{\"paused\":$1}" "$BASE/$HB" | jq -e ".data.attributes.paused == $1" >/dev/null; }
rollback() {  # runs on EXIT, INT, TERM, HUP; three attempts, each confirmed by read-back
  trap - EXIT INT TERM HUP
  for t in 1 2 3; do patch true && { echo "ROLLED BACK (paused=true read back)"; exit 1; }; sleep 5; done
  echo "ROLLBACK FAILED - pause heartbeat $HB now; Better Stack pages within 5400 s of the unpause"; exit 2
}
HB=$(hb "$BASE?per_page=250" | jq -r --arg n "$NAME" '[.data[] | select(.attributes.name==$n)] | if length==1 then .[0].id else empty end')
[ "$HB" = "$EXPECT_ID" ] || { echo "heartbeat id '$HB' is not the expected $EXPECT_ID (or not unique): refusing"; exit 3; }
[ "$(hb "$BASE/$HB" | jq -r '.data.attributes.status')" = "paused" ] || { echo "heartbeat is not paused: refusing a second arm"; exit 3; }
trap rollback EXIT INT TERM HUP
patch false || { echo "unpause not confirmed by read-back"; exit 1; }     # exit fires the rollback trap
echo "ARM_AT=$(date -u +%Y-%m-%dT%H:%M:%SZ)"                              # anchor for the read-back
gh workflow run scheduled-inngest-probe-heartbeat.yml --ref main \
  || echo "FORCED DISPATCH FAILED; waiting for the watchdog clock instead"  # force one real beat now
SECONDS=0; last=""
while [ "$SECONDS" -lt 4500 ]; do
  s=$(hb "$BASE/$HB" | jq -r '.data.attributes.status')
  [ "$s" != "$last" ] || [ $((SECONDS % 300)) -lt 30 ] && echo "$(date -u +%H:%M:%S) elapsed=${SECONDS}s status=$s"; last="$s"
  if [ "$s" = "up" ]; then trap - EXIT INT TERM HUP; echo "ARMED: status=up after ${SECONDS}s"; exit 0; fi
  sleep 30
done
echo "arm failed: status never reached up in ${SECONDS}s"; exit 1       # exit fires the rollback trap
```

<!-- lint-infra-ignore end -->

Exit codes of the arm command: 0 armed (`status=up`), 1 rolled back or never reached `up`, 2 ROLLBACK
FAILED, 3 refused before any write (wrong id, not unique, or not paused).

Re-pause (WRITE; use it when the arm command printed `ROLLBACK FAILED`, or when its shell died after the
unpause, because Better Stack pages within 5400 s of an unfed unpause):

```bash
hb() { doppler run -p soleur -c prd_terraform --silent -- bash -c '
  [[ "$BETTERSTACK_API_TOKEN" =~ ^[A-Za-z0-9._~+/=-]{20,}$ ]] || { echo "token shape refused" >&2; exit 78; }
  printf "header = \"Authorization: Bearer %s\"\n" "$BETTERSTACK_API_TOKEN" | curl --disable --noproxy "*" -fsS --max-time 20 --config - "$@"' _ "$@"; }
hb -X PATCH -H 'Content-Type: application/json' --data-binary '{"paused":true}' \
  https://uptime.betterstack.com/api/v2/heartbeats/504655 | jq -e '.data.attributes.paused == true' && echo PAUSED
```

Read-back (READ), after `ARMED`: with `ARM_AT` as the instant the arm command printed, list the runs created
since (`gh run list --workflow=scheduled-inngest-probe-heartbeat.yml --created ">=$ARM_AT" --json databaseId,createdAt`)
and read each run's `verdict=` line as in P2. Expect `verdict=beat http=2xx` on the forced run, then a second
`verdict=beat` on a LATER run (one slot later), and the P3 state `504655 up false 3600 1800`. Only then drop
`arming_pending` from the manifest row in a record PR. The Stage 3a record PR (#10134, 2026-10-12) does this;
from its merge it re-arms the twice-daily reconcile's `fed-but-paused`
class (`SOLEUR_HEARTBEAT_RECONCILE_*`), which is the net if anything re-pauses the heartbeat (a paused heartbeat
makes the feeder report `fresh_heartbeat_paused` with exit 0, so the feeder itself would not alert), and the
reconcile is only meaningful after that record PR. If the command rolled back, read the newest completed run's
`verdict=` line: `fresh_heartbeat_paused` after the unpause means that run predates it, `beat_failed` means
the feeder cannot deliver, and any withheld verdict means the probe pipeline itself is dark (the finding this
heartbeat exists for). To retry after a rollback, re-run the command (the heartbeat is paused again).

## Unpause heartbeat

The BetterStack heartbeat is created with `paused = true` to avoid false alerts during the post-apply / pre-bootstrap gap. After [§ Fresh-host bootstrap](#fresh-host-bootstrap) succeeds and the first heartbeat ping is received, choose one of:

**Option A — UI (one-off):** Visit `https://uptime.betterstack.com/team/520508/heartbeats` → find `soleur-inngest-server-prd` → toggle pause off.

**Option B — API (agent-driveable):**

```
TOKEN=$(doppler secrets get BETTERSTACK_API_TOKEN -p soleur -c prd_terraform --plain)
curl -X PATCH https://uptime.betterstack.com/api/v2/heartbeats/460830 \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"paused": false}'
unset TOKEN
```

<!-- lint-infra-ignore start -->

The `lifecycle { ignore_changes = [paused] }` on `betteruptime_heartbeat.inngest_prd` ensures future `terraform apply` runs do NOT revert the unpause regardless of which option you used.

Confirm pings are flowing:

```
TOKEN=$(doppler secrets get BETTERSTACK_API_TOKEN -p soleur -c prd_terraform --plain)
curl -s https://uptime.betterstack.com/api/v2/heartbeats/460830 \
  -H "Authorization: Bearer $TOKEN" \
  | jq '.data.attributes | {status, last_ping_at}'
unset TOKEN
```

<!-- lint-infra-ignore end -->

## SQLite event-store retention

Finished trace and log history is removed after 7 days by `inngest-trace-retention.service`, a status-gated oneshot on a daily timer. The job runs on the dedicated Inngest host after that host has been replaced onto an image that contains it. A host that has not yet been replaced onto that image is not yet pruning. Merging the mechanism does not run the first delete.

The durable store is the dedicated Postgres project when `INNGEST_POSTGRES_URI` is set. A finished trace is eligible when `trace_runs.status` is in the terminal set and `ended_at` is older than 7 days; its spans, traces, and event batches are deleted first. Function-finish history is eligible from `function_finishes.created_at`, and history and function runs are deleted only when that finish row anchors them. An event is eligible from `received_at` only when no unfinished function run still references it. In-flight runs stay. Redis queue and in-flight run state are not deleted by age. Apps, functions, worker connections, and the migration tables are not deleted.

The SQLite file `/var/lib/inngest/main.db` is the degraded fail-safe, and any leftover file from an earlier fail-safe. The same predicates run against that file when it exists. The job does not remove the file. `--sqlite-dir /var/lib/inngest` remains in argv on both arms, so the directory's existence is not evidence that the file holds events.

Each pass is capped by batch size and a per-statement batch cap. When a child statement still has eligible rows after that cap, the pass skips that pipeline's anchor and continues with the other statements. A capped `spans`, `traces`, or `event_batches` statement skips `trace_runs`. A capped `history` or `function_runs` statement skips `function_finishes`. `history`, `events`, and the SQLite file still run. The pass reports `reason=batch_cap` and leaves the marker unset. The first nights after a host replace do not empty a multi-month backlog in one pass. A pass that succeeds writes a UTC-date marker and the journal line `INNGEST_TRACE_RETENTION_OUTCOME=ok` with counts only. A pass that refuses writes `INNGEST_TRACE_RETENTION_OUTCOME=error` and leaves the marker unset, so the next calendar fire retries. Bootstrap enables the timer only after `psql` is present and the retention indexes have been created. Those indexes include `soleur_events_received_at` on `events (received_at)`. The events delete orders by `received_at` so that index can bound the batch. A sequential scan of `events` refuses the pass before any delete. Success lines ship because the unit is on Vector `include_units`.

Root-disk headroom stays on the existing no-SSH read: [§ Reading host state without SSH](#reading-host-state-without-ssh) reports `.journald_storage.root_avail` and `.journald_storage.inngest_store_bytes`. The live close of #5150 is the follow-through that reads the success marker after the host replace.

## Durable backend (Supabase Postgres + self-hosted Redis) — #5450

> Migrating Inngest off bundled SQLite + in-memory Redis (ephemeral root disk) onto
> **Supabase Postgres** (`--postgres-uri`, dedicated EU project, session pooler :5432) +
> **self-hosted Redis** (`--redis-uri`, AOF on `/mnt/data`). Closes the silent-loss gap where a
> host re-provision drops every HTTP-armed `event-scheduled-reminder`. Executes the Postgres
> migration ADR-030 deferred. Plan: `knowledge-base/project/plans/archive/20261013-032858-2026-06-17-feat-inngest-durable-backend-supabase-postgres-plan.md`.

### Host-rebuild durability matrix (per mechanism)

"Dies with session?" (process restart) is distinct from "Survives host re-provision?" (fresh root disk).
The bug is the **host-rebuild** column, not the session column.

| Mechanism | Re-arms on web redeploy? | Survives process restart? | Survives host re-provision (pre-migration) | Survives host re-provision (post-migration) |
|---|---|---|---|---|
| `cron-*` (recurring) | Yes (registered every deploy) | Yes | Yes (re-armed on next deploy) | Yes |
| `oneshot-*` (first-arm) | n/a | Yes | Yes (boot-arm re-arms, ADR-046 I4) | Yes |
| `oneshot-*` (conditional re-arm, diverged ts) | n/a | Yes | **No — silent loss** | Yes (durable queue) |
| `event-scheduled-reminder` (HTTP-armed future `ts`) | No | Yes (queue in Redis) | **No — silent loss** | **Yes (durable Redis AOF)** |

### Phase 0 spike verdicts (2026-06-17, inngest v1.19.4, local docker harness — the Phase 1 gate)

CLI semantics (`inngest start --help`): `--postgres-uri` = "configuration and history persistence
(defaults to SQLite)"; `--redis-uri` = "external **queue and run state** (defaults to self-contained
**in-memory Redis** with periodic snapshot backups)". The armed-event **queue lives in Redis**, not Postgres.

- **0.2 FR1 durability boundary — durable Redis is MANDATORY.** Wiped-volume restart (recreate the
  inngest container = fresh root disk; Postgres + external-Redis volumes persist):
  - Postgres-only (default in-memory Redis): armed future-`ts` event **LOST** (did not fire).
  - Postgres + external durable Redis (AOF, `appendfsync everysec`): armed event **SURVIVED**, fired at its `ts`.
  - → Configure **both** Postgres and durable Redis (since #5560 both are delivered via the doppler-run **environment** — `INNGEST_POSTGRES_URI` + a constructed `INNGEST_REDIS_URI` — NOT on argv; see § Secret delivery). Postgres alone does NOT persist the queue.
- **0.3 Fail-closed vs silent fallback — Inngest FAILS CLOSED.** With a reachable-but-refused backend
  it exits non-zero (`failed to connect … connection refused`); `/health` never returns 200; **no**
  silent degrade to a healthy SQLite state. → The existing `/health` 200 gate already catches an
  *unreachable* backend. The residual silent-non-durable risk is **sentinel-absent** (ExecStart drops the
  durable config → defaults to SQLite **while** `/health`=200). The hard gate therefore asserts: (a) the
  running inngest cmdline contains the non-secret `--postgres-max-open-conns` durable sentinel (**#5560**:
  the postgres/redis URIs + signing/event keys are delivered via the doppler-run **environment**, never
  argv — `/proc/<pid>/cmdline` is world-readable, so detection keys on the sentinel, not `--postgres-uri`),
  (b) `inngest-redis` unit active + Redis ping, (c) Postgres reachable — NOT a "fail-open post-start assertion".
- **0.4 Cutover-recovery — enumeration is FEASIBLE; no app-side ledger required.** The server's GraphQL
  (`/v0/gql` `eventsV2(filter:{from!,until,eventNames,query,includeInternalEvents})`) returns received
  events by time window, including future-dated `reminder.scheduled`. Cutover recovery = quiesce arming →
  enumerate the OLD server's future-dated, not-yet-fired `reminder.scheduled` events → re-arm on the new
  Postgres+Redis server (cross-ref `runs` to exclude already-fired → avoid double-posting a comment).
  Dual-run-drain (run old SQLite server until armed reminders fire) is the simpler fallback. **No
  `scheduled_reminders` Supabase migration / boot reconciler is needed** (removes that conditional Phase-1 scope).
- **0.5 Pooler mode — session :5432 only (LIVE-confirmed).** Inngest uses sqlc prepared statements;
  Supabase **transaction pooler :6543 breaks them** (PgBouncer transaction mode). Use **Supavisor
  session pooler :5432**. **Live-verified 2026-06-17**: inngest v1.19.4 connected to the dedicated EU
  project (`soleur-inngest-prd`, ref `pigsfuxruiopinouvjwy`, `aws-0-eu-west-1.pooler.supabase.com:5432`,
  user `postgres.<ref>`) and **ran its migrations** cleanly (`ran database migrations db=postgres`).
  The dedicated project IS the isolation boundary, so the connection uses the project's `postgres` role
  via the pooler (verified) rather than a custom role (custom-role-via-Supavisor routing is the
  unverified part; a dedicated role inside an already-isolated project adds pooler-auth risk for
  marginal benefit — so the planned `inngest-supabase-bootstrap.sql` role bootstrap is intentionally
  dropped). `INNGEST_POSTGRES_URI` is set out-of-band in Doppler prd (see inngest.tf).

### Availability coupling (permanent, post-migration)

Post-cutover Inngest **cannot start** without Supabase + Redis reachable (the in-memory fallback is
gone — proven fail-closed in 0.3). Pre-migration it survived a Supabase outage on local SQLite; it no
longer will. Knowingly traded for durability + PITR + ADR-030 closure. The dedicated Inngest Supabase
project + co-located Redis keep the blast radius off the main app's project.

### Cutover procedure (Phase 2 — low-traffic window, rollback-ready)

**Before any cutover, consult:** [Destructive datastore migration safety pattern](../../../project/learnings/best-practices/2026-06-18-destructive-datastore-migration-backup-inventory-after-diff.md) — every destructive datastore migration takes (a) a recovery backup, (b) a full inventory BEFORE, (c) an after-inventory + diff. Steps 0.5 and 5 below are this runbook's instance of that pattern.

The KEYSTONE risk (plan §Sharp Edges): armed `reminder.scheduled` events live ONLY in Inngest state —
there is no app-side reminder store. A fresh-Postgres cutover loses them unless they are enumerated and
re-armed. Run these steps in order, **starting with Step 0** (the secret-provisioning precondition —
`INNGEST_REDIS_PASSWORD` is not created at merge time); the connection string is set out-of-band in
Doppler prd (`INNGEST_POSTGRES_URI`, see inngest.tf) and must be **URL-safe** (the provisioned value is
hex — no percent-encoding needed; if rotated to a password with reserved chars, URL-encode before
setting).

0. **Provision the Redis secret** (one-time precondition — `INNGEST_REDIS_PASSWORD` is NOT created at
   merge time; the `apply-web-platform-infra.yml` allow-list now reconciles it on the next infra merge,
   but for an immediate cutover run, apply it explicitly here). `INNGEST_POSTGRES_URI` is already present
   (set out-of-band, see inngest.tf). From the repo root:

   ```bash
   # Backend creds — post-O5b the prd_terraform AWS_* pair is read-only; a state
   # write (apply) needs the Tier-B pair exported ambiently (the tf-var
   # transformer renames injected secrets, so no loader sets bare AWS_*):
   export AWS_ACCESS_KEY_ID=$(doppler secrets get TF_STATE_AWS_ACCESS_KEY_ID -p soleur-infra-privileged -c prd --plain)
   export AWS_SECRET_ACCESS_KEY=$(doppler secrets get TF_STATE_AWS_SECRET_ACCESS_KEY -p soleur-infra-privileged -c prd --plain)
   terraform -chdir=apps/web-platform/infra init -input=false
   doppler run -p soleur-infra-privileged -c prd --name-transformer tf-var -- \
     doppler run -p soleur -c prd_terraform --name-transformer tf-var --preserve-env -- \
     terraform -chdir=apps/web-platform/infra apply \
       -target=random_password.inngest_redis_password_prd \
       -target=doppler_secret.inngest_redis_password_prd
   # Confirm the secret now exists (read-only, no SSH):
   doppler secrets get INNGEST_REDIS_PASSWORD -p soleur -c prd --plain   # → 48-char URL-safe value
   ```

   If the value is already present (a prior auto-apply or manual run minted it), this is a clean no-op —
   proceed to step 0.5.
0.5. **Pre-cutover safety gates (MANDATORY — #5509).** Before quiescing, capture a recovery point and a
   full-state baseline so this destructive cutover is reversible and verifiable (no SSH):

   ```bash
   gh workflow run cutover-inngest.yml --field op=backup      # Hetzner server snapshot (full root disk incl. /var/lib/inngest); logs the image id.
   # #9755: the dispatch stays "Waiting" until the inngest-cutover environment reviewer approves it — the approval IS
   # the prod-write ack, and snapshot creation starts only after it. Approve the run before expecting an image id.
   gh workflow run cutover-inngest.yml --field op=inventory   # BEFORE baseline: {functions, event_names, armed_reminder_ids}
   ```

   Record the backup **image id** (the run logs `DELETE /v1/images/<id>` to free it after the cutover is
   confirmed) and save the BEFORE inventory block from the run log — both feed step 5's correctness check.
   Do NOT proceed to quiesce until the `op=backup` snapshot action reports `success`.
1. **Quiesce arming** (no reminder armed into the doomed old SQLite mid-cutover):

   ```bash
   doppler secrets set INNGEST_CUTOVER_QUIESCE=1 -p soleur -c prd --no-interactive
   # POST /api/internal/schedule-reminder now returns 503 + Retry-After: 120.
   ```

2. **Reminder survival — DEFAULT: dual-run-drain; FALLBACK: no-SSH enumerate + re-arm.** Armed
   `reminder.scheduled` events live ONLY in Inngest state (verdict 0.4 — no app-side ledger). A
   fresh-Postgres cutover drops any still-armed reminder unless it is allowed to fire first OR is
   enumerated and re-armed. There is **no operator shell step** here — both paths are no-SSH.
   - **DEFAULT — dual-run-drain (simplest, no re-arm risk):** with arming quiesced (step 1), let the
     OLD SQLite server keep running until its already-armed reminders fire on their own. When the
     soonest pending fire-time has passed, proceed to deploy (step 4). No enumeration, no re-arm, no
     double-fire window. Best when only a few near-term reminders are armed.
   - **FALLBACK — capture + re-arm (when draining is not viable):** when too many reminders are armed
     or they fire too far out to wait, **persist the still-armed set ON-HOST BEFORE the deploy** — a
     post-deploy `op=rearm` self-enumerate would query the NEW (empty) Postgres+Redis backend and
     silently lose every reminder (#5542):

     ```bash
     gh workflow run cutover-inngest.yml --field op=enumerate   # OPTIONAL visibility: logs count + reminder_ids
     gh workflow run cutover-inngest.yml --field op=capture     # MANDATORY: persists records on-host pre-deploy
     ```

     `op=capture` drives `/hooks/inngest-rearm-reminders` with `mode=capture`: the host script queries
     the OLD server's `eventsV2`, reconstructs the FULL re-armable payload from each event's `raw`
     envelope (the legacy `id name receivedAt` query was payload-incomplete), drops already-fired events
     via the `runs` cross-ref, paginates to exhaustion, and writes the records to
     `/var/lib/inngest/cutover-capture.json` — under the `--sqlite-dir` volume, which survives the
     cutover's systemd restart (a config change, not a host re-provision). Records stay on-host
     (P2-sec-a) — only counts + `reminder_id`s surface in the run log. Then re-arm AFTER the deploy +
     quiesce-clear in step 6 (`op=rearm`), which **consumes the capture file** (NOT a post-deploy
     self-enumerate) and deletes it on full success. The re-arm routes back through `schedule-reminder`,
     which recomputes the Inngest dedup `id`/`ts` so an event that ALSO survived in state dedups instead
     of double-firing.
3. **Drain in-flight runs** — confirm zero `Running` status for ~60s (or accept-and-document that
   in-flight runs are abandoned; the reminder `post-comment`/`run-check` steps are not idempotent on
   replay, so a re-arm of an already-fired reminder would double-post).
4. **Deploy** via the release pipeline (no SSH): `deploy inngest ghcr.io/jikig-ai/soleur-inngest-bootstrap v1.1.14`.
   The deploy arg is the OCI **image tag** `v1.1.14` (space-separated, matching the CLI-version-bump
   step) — NOT `vinngest-v1.1.14`: the build workflow strips the `vinngest-` GIT-tag prefix and publishes
   the image as `v1.1.14` (GHCR has `v1.1.14`; `vinngest-v1.1.14` does not exist and would fail to pull).
   The `verify_inngest_health` HARD gate fails the deploy if `--postgres-uri` is set but `--redis-uri`
   is absent OR `inngest-redis.service` is inactive.
5. **Verify durability.**
   - **DEFAULT (non-destructive):** the deploy's own `verify_inngest_health` HARD gate (step 4) already
     asserts `--postgres-uri` ⇒ `--redis-uri` present + `inngest-redis` active + `/health` 200 +
     `/v1/functions` ≥1 cron. Combined with the spike-0.2 evidence (a wiped-volume restart survived on
     durable Redis), this is sufficient proof for a normal cutover — no extra step needed.
   - **OPT-IN (destructive, end-to-end proof):** to exercise the real wiped-volume invariant in prod
     shape with no remote shell:

     ```bash
     gh workflow run cutover-inngest.yml --field op=verify-wiped-volume   # async; polls verify-status
     ```

     This drives `/hooks/inngest-wiped-volume-verify`, which **aborts loudly unless the armed set is
     empty** (the real safety gate — it will NOT wipe with a real reminder pending), arms an
     unregistered-`named-check` throwaway that fires a run but posts **zero** comments, wipes
     `/var/lib/inngest`, restarts, and asserts `/health` + `/v1/functions` + the throwaway fired. Only
     run it once the armed set is drained/re-armed.
   - **Correctness diff (MANDATORY — #5509):** re-run `op=inventory` (the AFTER baseline) and diff it
     against the BEFORE block from step 0.5:

     ```bash
     gh workflow run cutover-inngest.yml --field op=inventory   # AFTER baseline
     ```

     Expected: `functions` identical (re-registered every deploy by construction) and `event_names`
     identical. `armed_reminder_ids` MUST be re-present after re-arm (FALLBACK path, step 6) OR
     empty-by-design (DEFAULT dual-run-drain, where the armed set fired on the old server pre-cutover).
     Any unexplained drop in `functions`/`event_names`, or a missing `armed_reminder_id` after re-arm,
     is a cutover defect — restore from the step 0.5 backup image before clearing quiesce.
6. **Re-open arming + re-arm recovered work** (no remote shell):

   ```bash
   doppler secrets set INNGEST_CUTOVER_QUIESCE= -p soleur -c prd --no-interactive  # clears the flag
   # FALLBACK path only: re-arm from the on-host capture persisted in step 2 (op=capture).
   gh workflow run cutover-inngest.yml --field op=rearm
   ```

   Run `op=rearm` ONLY after the quiesce flag is cleared — the host script aborts loud (does not
   silently drop) if it gets a 503 because quiesce is still set. `op=rearm` (mode `rearm-from-capture`)
   consumes `/var/lib/inngest/cutover-capture.json` from step 2 and deletes it on FULL success; a
   missing/corrupt capture is FATAL (non-200), never a silent self-enumerate of the empty new backend.
   - **Retry window (re-arm is replay-on-full-set).** On a partial failure the capture is RETAINED and a
     re-run re-POSTs the entire set; `schedule-reminder` recomputes the dedup `id`/`ts` so a
     still-pending reminder dedups instead of double-arming — but a reminder that *fires* between attempts
     is non-idempotent (it double-posts its comment, same hazard as step 3). So retry `op=rearm` promptly
     and only while quiesce is cleared; do not let hours pass between a partial re-arm and its retry.
   - **Aborted cutover leaves a landmine.** If you run `op=capture` then ABORT before `op=rearm`, the
     capture file persists on-host. A steady-state `op=rearm` (mode `rearm`, the default) deliberately
     IGNORES it (self-enumerates the live backend), so it will not hijack a routine re-arm — but it is
     stale clutter. After an aborted cutover, re-run the cutover from `op=capture` (which overwrites it),
     or let the next successful cutover `op=rearm` consume it.
7. **Rollback tripwire** — reverting ExecStart to `--sqlite-dir` is data-safe ONLY before any *real*
   (non-throwaway) reminder is armed against Postgres. After that the stale SQLite is missing those
   reminders AND could double-fire ones Postgres recorded → **forward-fix only**. On a committed
   cutover, wipe the old `/var/lib/inngest` SQLite so an accidental SQLite boot cannot replay dead
   reminders.

## Dedicated-host cutover (Phase 2, `op=execute` gated sequence) — Ref #6178

> **RETIRED 2026-11-05 (#9927 item 8): `op=arm`, `op=reflush` and `op=luks-cutover` no longer
> exist.** The cutover completed (`INNGEST_CUTOVER_FLIP=done`, 2026-09-18) and these verbs were
> deleted from `cutover-inngest.yml` and `scripts/cutover-inngest.sh`. **This section is the
> historical record of that cutover, not a live procedure for the retired verbs.** Wherever it says
> to dispatch `op=arm`, `op=reflush` or `op=luks-cutover`, read "retired"; a re-cutover needs a
> reviewed re-introduction (a revert of the retirement PR), see
> [§ Retired cutover verbs](#retired-cutover-verbs-and-the-re-cutover--second-flushall-path-9927-item-8).
> **Still live:** `op=execute`, `op=quiesce-web`, `op=rearm`, `op=verify`, `op=rollback` and
> `op=resume`. The last two no longer read the arm token (corrected 2026-12-23, #12158; same section).

> **This is the ADR-100 dedicated-host extraction cutover** (move Inngest off the
> co-located web host onto the singleton `hcloud_server.inngest` at `10.0.1.40`),
> distinct from the same-host durable-backend cutover above. It flips the dedicated
> host to **prod Postgres**, gated behind a
> Redis `FLUSHALL` + `DBSIZE==0` assertion (ADR-100 Decision 6/6a). **Every operator
> action here is a Doppler write, a `workflow_dispatch`, or a Better Stack read — there is
> NO `ssh`/host-shell step** (`hr-no-ssh-fallback-in-runbooks`; the dedicated host is
> deny-all-public). Only counts + `reminder_id`s / `function_id`s ever surface in a run
> log — never reminder bodies, actors, or connection strings.

**Precondition (do this DURING the dark window, well before the maintenance window):** the
flip oneshot (`inngest-cutover-flip.sh` + `.service`/`.timer` + `inngest-server-flip-guard.sh`)
must already be baked into the OCI image and installed on the dark host. Installing it is a
cloud-init/OCI change that **force-replaces the singleton** — zero prod-downtime by
construction (the host serves zero prod crons — note this is NOT because its backend is
non-prod: since 2026-07-23 `soleur-inngest/prd` holds the PROD DSN, and what keeps the host dark
is `inngest-server-flip-guard.sh` refusing a prod-URI start while the flag sits outside
`{armed,flipping,flushed,done}`. See ADR-100's 2026-08-20 addendum; the AOF
Redis volume survives the replace). Never run that force-replace inside the maintenance
window. The poll timer ships **enabled and stays enabled for the host's whole life** — the
FSM flag (`INNGEST_CUTOVER_FLIP`) is the sole gate, so arming is pure Doppler writes with no
`systemctl` step.

### Op order (the gated sequence)

`op=execute` → **`op=arm` (no-SSH flip arm; RETIRED, see the banner above)** → **operator app-repoint (2.4)** → `op=rearm` →
`op=verify`. `op=execute` automates the web-host-expressible spine (2.0 → 2.2) and then
**withholds a SEAM**. As of #6369 the flip arm (2.2b/2.3) is **no longer an operator Doppler
write** — it is the no-SSH **`op=arm`** dispatch (a prod-write behind explicit dispatch + the
`inngest-cutover` GitHub Environment required-reviewer gate, which satisfies
`hr-menu-option-ack-not-prod-write-auth`: the dispatch + approval IS the ack). The remaining true
operator seam is **2.4** (app-repoint, a code merge), printed in the SEAM as an out-of-band
hand-off. There is no 2.2a web-2 freeze/recreate seam any more — see §1a.

The first `op=execute` stops at 2.2 `STILL RUNNING` by design (the web scheduler is still up), so
the loop as driven from CI is **`op=execute` → window procedure → `op=quiesce-web` → `op=execute` →
`op=arm`** (#6921). The second `op=execute` resumes its 2.1 capture from the file the quiesce
persisted, and the watchdog leaves the quiesced unit alone (#8077). Design and rejected alternatives:
ADR-100, amendment 2026-09-14.

> **Window procedure — do all four BEFORE `op=quiesce-web`.** `op=quiesce-web` stops production
> scheduling for every user (crons and reminders) until the dedicated host serves and 2.4 has
> redeployed. Nothing is persisted for a reminder that is refused in the window: the caller must
> retry, and `op=rearm` re-arms only what the quiesce captured.
>
> 1. **(a) Confirm the dedicated host is ready.** Two readings, cheapest first.
>
>    **Before dispatching either, know the queue you are joining.** `cutover-inngest.yml` shares the
>    `deploy-inngest-restart` concurrency group (job-level, `cancel-in-progress: false`) with
>    `restart-inngest-server.yml`, `deploy-inngest-image.yml` and the `apply-web-platform-infra.yml`
>    apply jobs — including the `inngest-host-replace` remedy several verdicts below point at.
>    GitHub keeps one running and ONE pending run per group, and a newly queued run REPLACES the
>    pending one — so during the incident this reading diagnoses, a watchdog-dispatched restart can
>    silently CANCEL your queued diagnostic, not merely delay it. A `cancelled` op is that, not a
>    verdict: re-dispatch it. The mechanism and the re-dispatch recipe are under **"Concurrency: a
>    watchdog restart can cancel a queued cutover op"** in § Web scheduler QUIESCED. Read the group's
>    own workflows first — the watchdog (`scheduled-inngest-health.yml`) runs in its own group and only
>    DISPATCHES into this one, so its run list does not show what is queued here:
>
>    ```bash
>    gh run list --workflow cutover-inngest.yml --limit 3 --json databaseId,status,conclusion,createdAt
>    gh run list --workflow restart-inngest-server.yml --limit 3 --json databaseId,status,conclusion,createdAt
>    ```
>
>    The cheaper reading is the standalone diagnostic (#8079): `gh workflow run cutover-inngest.yml
>    -f op=registry-probe`. It is read-only and dispatchable outside any window. Read its run:
>
>    ```bash
>    # The runner RENDERS workflow commands: a `::notice::` in the script is `##[notice]` in the log,
>    # so a grep on the `::` spelling matches nothing on a real run (measured on run 34948634783).
>    # Anchor on the body prefix; it catches the notice, the error, the `::warning::` caveat and
>    # the plain `registry-probe: 1./2./3.` next-step lines a refusal prints after its headline.
>    gh run view <op=registry-probe run id> --log | grep -F 'registry-probe'
>    ```
>
>    A `registry_empty=` line is the **live measurement** (the host answered). A `HOST-STATE VERDICT:
>    dark` notice at exit 0 is **not** — it says the host was not serving as of its newest row and
>    that nothing has registered SINCE that row (after a rollback the server served earlier on the
>    same boot, and those registrations persist), and its warning says what was not measured. Any `REFUSED (…)` line names its own remedy; none of
>    them tells you to SSH or to dispatch a mutating op. The op cannot open the window and cannot
>    stand in for 2.0's gate — it answers a weaker question.
>
>    The gating reading is 2.0 itself. The first `op=execute` must have passed it (the
>    dedicated-host registry pre-flight). Read it from that run:
>
>    ```bash
>    gh run view <first op=execute run id> --log | grep -E '(::|##\[)(notice|error)(::|\])2\.0'
>    ```
>
>    A `2.0 … REFUSED` line means do not open the window; follow its remedy first.
> 2. **(b) Pre-stage the 2.4 PR green** (the `INNGEST_BASE_URL` repoint, checks passed, ready to
>    merge) so the window lasts one merge and one redeploy, not an authoring session.
> 3. **(c) Refuse new reminders for the whole window.** Set `INNGEST_CUTOVER_QUIESCE=1` in Doppler
>    `soleur/prd`, then redeploy web-platform. Doppler values are baked into the container at start
>    (learning `knowledge-base/project/learnings/2026-05-19-doppler-env-hot-reload-limitation.md`),
>    so a flip without the redeploy changes nothing:
>
>    ```bash
>    doppler secrets set INNGEST_CUTOVER_QUIESCE=1 -p soleur -c prd --no-interactive > /dev/null
>    gh run rerun "$(gh run list --workflow=web-platform-release.yml --event workflow_run -L1 --json databaseId -q '.[0].databaseId')"
>    ```
>
>    When that run is green, confirm the flag is live. `POST /api/internal/schedule-reminder` checks
>    the flag right after the Bearer check and before it reads the body, so an empty body is a safe
>    probe: `503` with `X-Soleur-Unavailable: cutover-quiesce` means live; `400` means the container
>    still runs without the flag.
>
>    ```bash
>    TOKEN=$(doppler secrets get INNGEST_MANUAL_TRIGGER_SECRET -p soleur -c prd --plain)
>    curl -sS -o /dev/null -D - -X POST https://app.soleur.ai/api/internal/schedule-reminder \
>      -H "Authorization: Bearer $TOKEN" -H 'content-type: application/json' -d '{}' \
>      | grep -iE '^HTTP/|^x-soleur-unavailable:'
>    unset TOKEN
>    ```
>
>    This is what closes the loss window. Capture-before-stop only narrows it: a reminder armed
>    after the capture and before the stop would land in the web scheduler, miss the capture, and be
>    lost at the stop. With the flag live, every arming attempt in the window gets `503` +
>    `Retry-After: 120` instead. The flag is cleared by the 2.4 redeploy, BEFORE `op=rearm` (step 4
>    below) — `op=rearm` POSTs to the same route.
> 4. **(d) Announce the window** to users before it opens.

> **`op=quiesce-web` (#6178) — the no-SSH ACT behind the 2.2 CHECK.** The `op=execute` 2.2 gate
> only certifies (see §1); `op=quiesce-web` stops and disables inngest across the host-set over the
> private net (HMAC + CF-Access, **no SSH**), then polls `/hooks/deploy-status` for each host's
> synchronous verdict — it does NOT immediate-probe (`TimeoutStopSec=180` means the async stop can
> lag the 202). `lock_contention` from the poll is non-terminal: it keeps polling.
>
> ```bash
> gh workflow run cutover-inngest.yml --field op=quiesce-web   # after the window procedure above
> ```
>
> **Preflight (before any stop).** The run compares `/hooks/infra-config-status` sha256 of
> `/usr/local/bin/{ci-deploy.sh,inngest-inventory.sh,inngest-rearm-reminders.sh,inngest-enumerate-reminders.sh}`
> with the checkout. A mismatch prints `::error::` "config push not landed" and exits 1 without
> dispatching. Remedy: wait for the `apply-deploy-pipeline-fix.yml` run for the merge SHA to go
> green, then re-dispatch.
>
> **What the handler does, by the unit's state.**
>
> - `active` → capture the still-armed reminders to `/var/lib/inngest/cutover-capture.json`
>   (bounded: 120 s, `timeout --kill-after=5`) → write the marker `/var/lib/inngest/quiesced-by-op`
>   (`epoch`, `boot_id`, `host_id`, `run_id`, `capture_sha256`, `capture_count`) → disable → stop →
>   verify → peer fan-out. End state: the quiesced shape (`is-active` ∈ {`inactive`, `failed`} AND
>   `is-enabled` = `disabled`) plus a marker, which the probe reports as `QUIESCED`.
> - already quiesced (a re-dispatch) → no capture, marker untouched (its `epoch` does not move) →
>   idempotent disable/stop → verify → fan-out.
> - unit absent (web-2) → no capture, no marker → verify → fan-out.
> - anything else (`failed`, `activating`, `deactivating`, stopped but still enabled, or
>   `DISABLED_UNATTRIBUTED`) → `quiesce_capture_unavailable`: nothing is disabled or stopped.
>
> Every start path except `op=rollback`'s `enable` refuses the shape: `restart`
> (`inngest_quiesced_restart_refused` / `inngest_disabled_unattributed_restart_refused`),
> `deploy inngest <tag>` (`inngest_quiesced_deploy_refused` / `inngest_disabled_unattributed_deploy_refused`),
> the wiped-volume verify (`quiesced_refused`) and the luks-cutover starts (skipped on `disabled`).
>
> **Failure verdicts and remedies** (full reason → remedy table:
> [deploy-status-debugging.md](../../../../plugins/soleur/skills/postmerge/references/deploy-status-debugging.md#reason-taxonomy)).
> Read the journald line for any of them with
> `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 2h --grep INNGEST_QUIESCE --limit 50`.
>
> - `quiesce_capture_failed` — the capture failed or timed out; **nothing was stopped**. Read
>   `INNGEST_QUIESCE_CAPTURE_FAILED rc= stderr_tail=` (tag `ci-deploy`; the tail is credential- and
>   URI-scrubbed). If the unit is active but its GQL is dead the capture can never succeed; the unit
>   is still enabled, so dispatch `restart-inngest-server.yml`, then re-dispatch `op=quiesce-web`.
>   There is no override flag.
> - `quiesce_capture_unavailable` — the unit was not `active`, not already quiesced, and not
>   absent, so there was nothing trustworthy to capture; nothing was stopped. Read
>   `INNGEST_QUIESCE_CAPTURE_UNAVAILABLE unit= enabled= state=`. `state=disabled_unattributed` →
>   `op=rollback`, then `op=quiesce-web`. `enabled=enabled` with `unit=failed`, `activating` or
>   `inactive` → the unit is not quiesced, so a restart is allowed: dispatch
>   `restart-inngest-server.yml`, and re-dispatch `op=quiesce-web` once that restart reports the
>   unit serving. `unit=deactivating` → a stop is in flight; re-dispatch after 180 s.
> - `quiesce_marker_write_failed` — the capture succeeded but the marker could not be written;
>   nothing was stopped. Re-dispatch `op=quiesce-web` (it captures again). If it repeats, the
>   `/var/lib/inngest` write path on the host is broken — read the `ci-deploy` rows around the
>   failure and file an issue with the run URL.
> - `quiesced_shape_unrecognized` — the stop and disable verified, but the tri-state did not read
>   `quiesced` (typically the marker is missing or voided). The unit is stopped and disabled, so no
>   scheduler runs; 2.2 will not pass. Dispatch `op=rollback`, then a fresh `op=quiesce-web`.
> - `inngest_still_serving` / `inngest_still_enabled` — persistent means the unit is being
>   RESURRECTED: pull `reason=` from `/hooks/deploy-status` + Better Stack (tag `ci-deploy`) and find
>   what restarts or re-enables it. Do **not** SSH.
> - `quiesced_peer_fanout_unaccepted` — a peer did not return 202. Grep Better Stack for
>   `FANOUT: webhook secret unavailable` and `FANOUT: could not compute the request signature` first:
>   either line means the originating host cannot read its own `deploy-peer` secret or its signer fails
>   (python3 missing), and a re-dispatch will not converge (R9). Otherwise check the peer host
>   and the web→web:9000 firewall, then re-dispatch — stop and disable are idempotent.
> - UNKNOWN/000 — the webhook was unreachable: check CF-Access/HMAC, then re-dispatch.
>
> A watchdog tick that lands inside the stop files one false `[ci/inngest-down]` (R8); see
> [§ Web scheduler QUIESCED](#web-scheduler-quiesced--expected-after-cutover-no-restart--8077).
>
> NB the two "quiesce" meanings are now used together: `INNGEST_CUTOVER_QUIESCE` (Doppler,
> refuses new reminders at the app route — window step (c)) and `op=quiesce-web` (stops and
> disables the scheduler **process**).

> **Pre-flight scans are bounded + observable (#6258, ADR-106).** The `op=inventory` /
> `op=verify` sub-probe scans (`inngest-inventory`, `inngest-registry-probe`,
> `inngest-doublefire-probe`) now enforce a wall-clock deadline + page ceiling and are
> abandon-safe (on timeout they emit `SOLEUR_INNGEST_PREFLIGHT_TIMEOUT` and `exit 1` →
> webhook non-200, releasing the pool). If a pre-flight op returns `HTTP 000`/`500`, use the
> **[Cutover pre-flight-hang triage](#cutover-pre-flight-hang-triage-opinventory--opverify-http-000--6258-adr-106)**
> above — a fast LOUD `SOLEUR_*_TIMEOUT` error is the fix working, NOT a hang, and an
> `op=verify` halt at its `registry_empty` precondition is a legitimate verdict on the dark
> pre-cutover host, NOT a transport failure.

1. **`op=execute`** (pre-flip orchestrator — no prod-write):

   ```bash
   gh workflow run cutover-inngest.yml --field op=execute
   ```

   It runs: **2.0** empty-registry pre-flight (aborts if the dark registry is non-empty — see
   remediation below); **2.1** capture of still-armed reminders (records persist on-host;
   `Σcaptured` + `reminder_id`s only in the log); **2.2** quiesce followed by a **QUIESCE HARD
   GATE** that re-inventories web-1 (the host the `deploy.` ingress targets) and **fails loud +
   withholds the SEAM** unless the scheduler there reports `QUIESCED`. If the gate fails
   (`STILL RUNNING`), run the window procedure and **`op=quiesce-web`** (see the op-order note
   above) and re-run `op=execute`; the gate is a CHECK, `op=quiesce-web` is the ACT. When the gate
   passes it prints the SEAM with the exact operator steps below, then exits 0.

   **2.1 `source` (#6921).** The capture notice reads
   `2.1 capture: Σcaptured=N source=<live|persisted> [captured_at=<ISO>]`:
   - `source=live` — the unit is not quiesced; the script enumerated the running scheduler (the
     first `op=execute`). A failed live enumeration still fails; it never falls back to a file.
   - `source=persisted captured_at=…` — the unit is `QUIESCED` and the persisted capture belongs to
     that quiesce: the capture file is a JSON array, its sha256 equals the marker's
     `capture_sha256`, and the marker has no `capture_consumed_at`. `captured_at` is the marker's
     `epoch` (the quiesce instant); the response also carries `quiesced_since` and
     `rebooted_since_quiesce`. Read `captured_at` before `op=arm`.

   2.1 refuses (exit 1, one `ERROR: capture:` line) when the persisted capture cannot be trusted.
   All three are fixed the same way: reopen scheduling, then take a fresh capture.

   | Refusal | Cause | Remedy |
   |---|---|---|
   | `already re-armed (capture consumed at <ISO>)` | `op=rearm` already fully re-armed this capture | Nothing to resume. If scheduling must reopen, `op=rollback` |
   | `stale_capture — … (<reason>)` | capture file missing, not a JSON array, or its sha256 differs from the marker | `op=rollback`, then the window procedure + `op=quiesce-web` |
   | `capture_unattributed` | the unit is `DISABLED_UNATTRIBUTED` (no valid marker) | `op=rollback`, then the window procedure + `op=quiesce-web` |

   **2.2 verdicts.** Every probe of `/hooks/inngest-inventory` is read, and only the anchored
   fixed-vocabulary start of each body line counts:

   | Verdict | Condition | Remedy |
   |---|---|---|
   | **PASSED** | no probe answered 200, at least one non-200 body carries `inngest-inventory: QUIESCED`, AND every answered non-200 body carries it | — |
   | **STILL RUNNING** | any probe answered 200 | window procedure, then `op=quiesce-web` |
   | **UNKNOWN** — `DISABLED_UNATTRIBUTED` | a body carries `inngest-inventory: DISABLED_UNATTRIBUTED` | `op=rollback`, then the window procedure + `op=quiesce-web` |
   | **UNKNOWN** — non-200 without the sentinel | an answered non-200 body (any of them) lacks the QUIESCED line | branches on 2.1 `source`, below |
   | **UNKNOWN** — `000` only | no probe got an HTTP answer | check CF-Access/HMAC and the run log, then re-dispatch `op=execute` |

   For the non-200-without-sentinel case the run prints the first 120 characters of the last body:
   - `source=persisted` → the on-host `inngest-inventory.sh` predates the QUIESCED verdict (the
     rearm script, delivered by the same push, already saw the quiesced state). Confirm the
     `apply-deploy-pipeline-fix.yml` run for the merge landed, then re-dispatch `op=execute`. Do
     **not** re-run `op=quiesce-web`.
   - `source=live` → the unit is not quiesced. Run the window procedure, then `op=quiesce-web`.

   UNKNOWN and STILL RUNNING both withhold the SEAM.

   Read the SEAM from the run log:

   ```bash
   gh run view <op=execute run id> --log | grep -E '(::|##\[)(notice|error|warning)(::|\])'
   ```

1a. **web-2 needs no cutover step (corrected 2026-09-14, #6921).** web-2 (`10.0.1.11`, hel1
   cattle, running since 2026-07-27 — #6969, ADR-143) was born with `web_colocate_inngest=false`: it
   has no `inngest-server.service`, runs no scheduler and holds no local reminders. `var.web_hosts`
   carries both keys and `CUTOVER_HOSTS` lists both IPs, so the `op=quiesce-web` and `op=rollback`
   fan-out reaches web-2. The quiesce fan-out is a no-op there (absent unit: no capture, no marker).
   The rollback fan-out is not: `enable` fails on the absent unit and writes `inngest_enable_failed`
   to web-2's own deploy-status slot, which the rollback tolerates (it measures only the peer's 202;
   see §Rollback step 3). There is **no web-2
   freeze/recreate step**: nothing on web-2 for 2.1 to capture, for 2.2 to certify, or for
   `op=verify` to catch double-firing. This replaces the former DI-C3 limitation and the former
   mandatory "quiesce web-2" step, both written for a different machine — the fsn1 weight-0 warm
   standby that self-armed oneshots into its own Redis (#6227). That host was destroyed on
   2026-07-17 (#6538), and #6230 was closed as obviated by its retirement. The "single-host web
   set" note that followed was true only until the cattle web-2 was born.

2. **[RETIRED 2026-11-05, #9927 item 8 — historical record only] Arm the flip (2.2b/2.3) — dispatch the no-SSH `op=arm` verb (#6369).** This REPLACES the
   former three manual Doppler writes. `op=arm` performs all three writes on
   **`soleur-inngest/prd`** itself and confirms the on-host FSM reached `done` via Better Stack,
   with **no secret value ever echoed** (AC-NOBODY):

   ```bash
   gh workflow run cutover-inngest.yml --field op=arm
   ```

   Then **approve the `inngest-cutover` GitHub Environment required-reviewer gate** on the run —
   that approval IS the prod-write ack (`hr-menu-option-ack-not-prod-write-auth`; the dispatch +
   approval replace the old Doppler-console write). What `op=arm` does, in order:
   - **G1 pre-write FSM-state guard (DI-C2):** refuses to arm over a non-safe
     `INNGEST_CUTOVER_FLIP` state (armed/flipping/flushed/done) — a second arm would re-`FLUSHALL`
     the now-PROD Redis and wipe the live cron queue.
   - **G2 read-through sources (ADR-100 6b):** reads `INNGEST_POSTGRES_URI` +
     `INNGEST_HEARTBEAT_URL` **from `prd_terraform`** via the existing read-only `DOPPLER_TOKEN`
     (the canonical prod values already live there — **no operator seed**), masking each value.
   - **G3 positive prod-URI assertion (DI-C3):** asserts the value targets the prod project's
     session pooler. It does NOT require the value to differ from the current `soleur-inngest/prd`
     URI — that requirement was removed in #7462, because after the first successful arm it is
     permanently true (`op=rollback` has no inverse for the write) and it refused every re-arm.
     Equality is now informational. Superseded wording follows for reference: differs from the dark
     `soleur-inngest/prd` URI, uses the `:5432` session pooler (never `:6543`), and targets the
     prod host — all value-silent.
   - **G3.5 channel-key parity HARD GATE (#6178 durability):** sha256-compares the app
     (`soleur/prd`, read-through) vs host (`soleur-inngest/prd`, read with the arm token, since destroyed) `INNGEST_EVENT_KEY`
     **and** `INNGEST_SIGNING_KEY` — value-silent (AC-NOBODY; only MATCH/MISMATCH reaches the log)
     — and **refuses to arm** if either diverges. These keys are a **SHARED app↔host channel
     token** (ADR-100 §4 Amendment), so a mismatch is the exact #6178 cutover-502 (post-repoint
     every app `inngest.send()` to the host is rejected → `op=rearm` HTTP 502). On MISMATCH,
     re-align the app to the host's key (the `inngest-key-rotate.yml` route, see "Key rotation";
     step 2.4 below points there) and redeploy **before** re-running `op=arm`.
   - **G3.6 diagnostic-boot HARD GATE (#7462):** refuses to arm while `INNGEST_DIAGNOSTIC_BOOT` is
     set on `soleur-inngest/prd`, and fails closed if that value cannot be read. `inngest-bootstrap.sh`
     has stated this precondition in prose since the diagnostic path existed ("This is NOT a cutover
     state: clear INNGEST_DIAGNOSTIC_BOOT before arming") and nothing enforced it. With the flag set
     the host renders an SQLite-only ExecStart with `--sdk-url` on a closed loopback port, so it adopts
     **no** function registry: arming would run the FSM to `done`, quiesce the web scheduler and
     complete the cutover onto a host that serves nothing — reporting success while production crons
     stop. **Remediation:** clear `INNGEST_DIAGNOSTIC_BOOT` on `soleur-inngest/prd`. Then do "Before any replace, rehearse"
     above: look for the hold issue, then rehearse to get the server id. **Then replace the
     host** (`apply_target=inngest-host-replace`) so it re-renders its ExecStart, then re-run
     `op=arm`. No SSH.

     > **Corrected 2026-08-25 (#7674).** This step previously read "clear the flag, let the host
     > re-render its ExecStart". That is not performable: `inngest-bootstrap.sh` consumes
     > `INNGEST_DIAGNOSTIC_BOOT` in `runcmd`, at **first boot only**, so clearing the Doppler value
     > changes nothing on a host that is already running — it re-renders on its next boot and not
     > before. An operator following the old wording would clear the flag, wait for a re-render
     > that cannot happen, and re-run `op=arm` into the same refusal. The gate's own `::error::`
     > string carried the same false instruction and was corrected in the same change.
   - **[RETIRED 2026-11-05, #9927 item 8: `op=arm` is deleted, so this gate no longer runs and the `FLUSH_LATCH_SINCE` repo variable is no longer read; historical record only]** **G3.7 pre-flush-latch gate (#7462):** refuses to arm — **before any prod write** — when the
     dedicated host's Better Stack log source carries a `"reason":"flip-complete"` or
     `"reason":"refuse-rearm-after-done"` row inside `FLUSH_LATCH_SINCE` (default `365d`), i.e. when a
     `FLUSHALL` has already been performed for this host. Such an arm was always doomed: the monotonic
     latch on `/mnt/data` refuses it on-host and drives the flag to terminal `aborted`. What the gate
     removes is the damage done on the way there — G4 wrote both prod secrets and G5 parked
     `INNGEST_CUTOVER_FLIP` at `armed`, a value **inside** the flip guard's prod-start allowlist, so a
     reboot in that ~30-60s window would start a SECOND prod scheduler. Fails closed if Better Stack
     cannot be read (G6 confirms over the same path, so an unconfirmable arm is refused rather than
     dispatched), and — since the 2026-09-24 generation scope — if the Hetzner API cannot name the
     current `soleur-inngest` server, because its liveness signal counts only that server's rows
     (the latch count stays unscoped: a predecessor's `flip-complete` is still valid evidence). It is a **pre-filter, not the authority** — the on-host latch is what actually
     prevents a second `FLUSHALL`, and this gate can only ever ADD a refusal.
     **Remediation (historical; `op=reflush` is retired, #9927 item 8):** the only path was the authorized flush `op=reflush` (#7777); `op=resume` is not it
     (its G1 accepts `done` only). `op=reflush` appends a `cleared_at` record to the latch ledger — never by SSH, and **not** by an `inngest-host-replace`.
     (The recut route this line used to name, `apply_target=inngest-volume-recut`, was retired by #8285;
     see the ADR-199 addendum of 2026-10-14.)

     > **Corrected 2026-08-25 (#7674).** This previously said the recut happens "via the
     > `inngest-host-replace` maintenance window". It does not. A replace destroys and recreates the
     > SERVER and **re-attaches the same `hcloud_volume`**; `/mnt/data` and the latch file on it
     > survive intact. Measured: volume `106261946` was created 2026-07-07 and is attached to a host
     > created 2026-08-20 — six weeks later, across a replace, latch preserved. Nor does
     > `op=verify-wiped-volume` help: it wipes `/var/lib/inngest`, not `/mnt/data`.
     >
     > ~~There is **no `apply_target` that recuts `/mnt/data` today.**~~ *(superseded 2026-09-18 —
     > see the Post-cutover status callout below)* The design for one
     > (`inngest-volume-recut`, five guard layers, required-reviewer environment, typed confirm) is
     > recorded in the #7674 plan and tracked for the PR that opens the cutover window. Until it is
     > built, a standing latch has no in-repo remediation, and pretending otherwise is what left
     > this gate's operator-facing message pointing at a window that could not clear it. If that recut has ALREADY happened but
     > the old rows have not aged out, the then-advice was to set the repo variable `FLUSH_LATCH_SINCE` to a window starting
     > after it (e.g. `1h`) and re-dispatch (RETIRED: the variable is no longer read, `op=arm` being deleted).

     > **Post-cutover status (2026-09-18, #7695).** The recut target now exists:
     > `apply_target=inngest-volume-recut` merged 2026-09-04 (PR #7778), dispatch-only, behind the
     > `inngest-cutover` required-reviewer environment. It is NOT a route from this host. On
     > `INNGEST_CUTOVER_FLIP=done` (Doppler `soleur-inngest/prd`, the authority G19 reads; the row's
     > `cutover_flag` mirrors it) its Guard 2 is unreachable on G19 alone (the flag set is
     > `{rolled-back, aborted}`), and G8/G9/G13 refuse independently on the live row —
     > `server_active=active`, `http_code=200`, `redis_keys=1261` (ADR-199: a populated store on a
     > serving host is never recut; G8's `== inactive` form is #8078). As of 2026-09-18 the same
     > volume `106261946` is attached to host `166317708` (created 2026-09-17; the ninth dedicated
     > host since 2026-09-04, re-attached across eight replaces — measured from the probe rows'
     > `instance_id`; Hetzner API `GET /v1/volumes/106261946` → `.volume.server`) with the latch
     > intact. The durable latch STANDS since `op=arm` run 34948112813 (`gh run view 34948112813`,
     > 2026-09-15, on host `165451537`) and survived both 2026-09-17 replaces (onto `166305436`,
     > then `166317708`): `flush_latched=true` with `cutover_flag=done` is the steady state of a
     > healthy `done` host, not a fault to clear. (The 2026-08-25 callout's "latch preserved"
     > describes the file's LOCATION surviving a replace; the row of 2026-09-09, boot `906c015b`,
     > read `flush_latched=false`, so the standing record dates from this arm.) A second `op=arm` is
     > refused by design.
     > Re-measure every row value above with
     > `doppler run -p soleur -c prd_terraform -- scripts/inngest-host-state.sh` (the Better Stack
     > probe row; § Reading host state without SSH).
     > The routes from here are `op=resume` for a stalled or inherited `done` (§ Inherited `done`;
     > it is still not a latch remediation) and the P1-13 rollback (§ Rollback sequence; behind the
     > `inngest-cutover` environment; only when the dedicated scheduler must be stopped) — and on
     > this volume a rollback is one-way: after `rolled-back`, `op=arm` G1 admits the flag, G3.7
     > refuses BEFORE any write (the flag stays `rolled-back`), and if that pre-filter is narrowed
     > the on-host latch refuses into terminal `aborted` (#7777). The `FLUSH_LATCH_SINCE` narrowing
     > above (retired, see the G3.7 bullet) had no application here — no recut has happened and the latch rows are genuine. The
     > latch's real precondition is a measured-empty store, which this volume cannot reach without
     > #7777; the plaintext posture is #6894's (ADR-142, additive), and the target's fate — dormant
     > on this volume, retire-or-keep undecided — is decided on #8316.
     >
     > **Update (2026-10-08, #8285, PR A).** Appended; nothing above is changed. The
     > `apply_target=inngest-volume-recut` dispatch no longer exists once PR A of #8285 has merged: its job
     > is converted into `inngest_backstop_retire` (`apply_target=inngest-backstop-retire`), which retires
     > the plaintext backstop volume `106261946` and does not recut a store. So the "recut" remediation
     > named above has no dispatch to run, and a standing flush latch has no in-repo remediation dispatch
     > (the dark-gate library `tests/scripts/lib/inngest-host-dark-gate.sh` is kept, because
     > `scripts/cutover-inngest.sh` still uses it). The procedure is in
     > `inngest-luks-cutover-6894.md` §5b. The convergence PR of #8285 deletes the retire job itself.
     >
     > **Update (2026-10-09, #8285, PR B).** Appended; nothing above is changed. The retire job and its
     > dispatch inputs are deleted: the backstop volume `106261946` was destroyed on 2026-10-09 (Hetzner
     > `GET /v1/volumes/106261946 -> 404` at 16:21:26Z), so there is no dispatch left that touches it. The
     > dark-gate library stays for `scripts/cutover-inngest.sh`. See `inngest-luks-cutover-6894.md` §5b for the
     > record of the retirement.
     >
     > **Update (2026-10-14, #8316).** Appended; nothing above is changed. The dark-gate entry point
     > `inngest_host_dark_gate` (the recut dispatch's "Guard 2") is retired: it and its one private helper were
     > deleted from `tests/scripts/lib/inngest-host-dark-gate.sh`, which stays for `scripts/cutover-inngest.sh`
     > (`inngest_execute_registry_gate` only). So the "recut" remediation named in the latch-refusal text above
     > has neither a dispatch nor a gate; the latch yields only to the authorized flush `op=reflush` (#7777). The
     > retired code is recoverable at `b6d745fe78`, and the decision is recorded in the ADR-199 addendum of
     > 2026-10-14. #8316 stays open for the operator to close.

   - **G4/G5 writes:** `INNGEST_POSTGRES_URI` → `INNGEST_HEARTBEAT_URL` → `INNGEST_CUTOVER_FLIP`
     set to `armed` (last), each via **stdin** (never argv), exit-gated. The enabled 30s poll
     timer then drives the forward FSM **stop → `FLUSHALL` → assert `DBSIZE==0` → start → `done`**.
   - **G6 confirm:** polls Better Stack for the `logger -t inngest-cutover-flip` line, time-bounded
     to the arm moment (so a stale prior terminal line cannot false-succeed), requiring `"flag":"done"`
     / `"exit_code":0` (the FSM state lives in the `flag` field; `reason` is a cause string like
     `flip-complete`); it FAILS LOUD on `aborted`/`rolled-back`/timeout (**do NOT proceed to 2.4**
     in that case — see aborted-state recovery below).

   > **No operator secret-seed (#6369 / ADR-100 Decision 6b).** The prod `INNGEST_POSTGRES_URI`
   > already lives in `prd_terraform` (canonical, `:5432`). It is NOT distinct from the value in
   > `soleur-inngest/prd` — measured 2026-08-20 they are byte-identical (sha256 `7968f3d658c2`),
   > which is the documented post-first-arm steady state, not drift. So op=arm
   > reads it **read-through** — there is **no `INNGEST_POSTGRES_URI_PROD` seed and no pre-window
   > human write**. The only new credential was the TF-provisioned read/write token
   > (`doppler_service_token.inngest_arm_write`), published as the secret
   > `DOPPLER_TOKEN_INNGEST_ARM`. Both are destroyed (run 52041368175; "Removal of the arm token" above).

3. **Independent confirm / troubleshooting (optional — op=arm already gates on this).** op=arm
   only exits 0 after Better Stack shows the FSM `done`. To re-read the line yourself
   (`hr-no-dashboard-eyeball-pull-data-yourself`), or if op=arm failed loud at G6:

   ```bash
   doppler run -p soleur -c prd_terraform -- \
     scripts/betterstack-query.sh --since 30m --grep inngest-cutover-flip --raw-only --limit 20
   ```

   A clean flip surfaces a `"flag":"done"` line (with `"reason":"flip-complete"`) within a single 30s poll of arming. A
   `"reason":"dbsize-nonzero"` line means the DBSIZE gate tripped; a `"reason":"unexpected-exit(...)"`
   line means a flag-write/systemctl failure drove the flag to terminal `aborted` (the ERR-trap
   loud-fail) → either way see **aborted-state recovery** below. Do **NOT** `ssh`/`cat` the
   deny-all-public host to read state — `cat-inngest-cutover-state.sh` exists on-host as a **debug
   aid only**, never the operator gate. (These tags are on the `vector.toml` Source 4 allowlist —
   see the `vector-pii-scrub.test.sh` drift-guard — so they are guaranteed to ship off-box.)

3b. **Post-cutover: the arm-write token (#6369, security F4/D6). History only; nothing to run.**

   > **Status 2026-11-05 (#9927 item 8): NOT done, and not authorized by the retirement.** The
   > verbs this step was written around (`op=arm` and friends) are gone, but on that date `op=rollback` and
   > `op=resume` still consumed `DOPPLER_TOKEN_INNGEST_ARM` (`doppler_service_token.inngest_arm_write`),
   > so revoking it then would have broken the inherited-`done` recovery and the web
   > scheduler re-enable (a `-replace` rotation propagates a new key to the repo secret in the same apply, but orphans the old key until it is revoked by slug). The revoke stays an owner-reserved act, blocked on a replacement
   > write-credential design for those two verbs. The recipe below is the historical one.
   > **Superseded 2026-12-23 (#12158), as to what those two verbs consume:** since #9927 step D2-2 both write with
   > `DOPPLER_TOKEN_INNGEST_CUTOVER_WRITE`, so that design exists and a revoke no longer breaks them. The revoke is
   > still owner-reserved (#12229).
   > **Superseded 2026-12-25 (#12158, consumer PR #14686):** no workflow exports or reads the arm token any more.
   > **Superseded 2026-12-26 (#12158, #14722), as to the revoke and the recipe that stood here:** #14722 removed the
   > token and its repo secret from config (see "Removal of the arm token" above for whether they are live). The old recipe is
   > deleted, because the command as written would plan the whole root.
   > **Done 2026-12-27 (#12158):** both are destroyed and #12229 is closed; see "Removal of the arm token" above.

4. **App-repoint (2.4).** Merge the `INNGEST_BASE_URL` → `http://10.0.1.40:8288` change — all four
   places: `ci-deploy.sh` canary + prod sites, `cloud-init.yml`, and the watchdog's
   `INNGEST_HOST_FALLBACK` (parity-pinned; #8191) — and redeploy the web app so the functions re-sync
   (register) onto the dedicated host. `op=rearm`/`op=verify` precondition-check that this
   landed (registry-non-empty).

   **Clear the window flag in the same redeploy.** Immediately before merging, clear
   `INNGEST_CUTOVER_QUIESCE` so the 2.4 redeploy starts the container without it (a clear with no
   redeploy changes nothing). Confirm with the window-step (c) probe — `400`, not `503` — before
   `op=rearm`:

   ```bash
   doppler secrets set INNGEST_CUTOVER_QUIESCE= -p soleur -c prd --no-interactive > /dev/null
   ```

   > **Channel-key reconcile (#6178 durability — do this as part of 2.4, NOT deferred).** The
   > app and the dedicated host must share the SAME `INNGEST_EVENT_KEY` + `INNGEST_SIGNING_KEY`
   > (they are a shared app↔host **channel** auth token, ADR-100 §4 Amendment — the isolation
   > that stays separate is `INNGEST_POSTGRES_URI` + `SUPABASE_SERVICE_ROLE`, never these). The
   > #6178 cutover repointed the app to the host but never reconciled the keys, so every
   > app→host `inngest.send()` was rejected → **HTTP 502** (`op=rearm` failed). `op=arm`'s **G3.5
   > parity HARD GATE** now blocks the flip if they diverge — so reconcile happens BEFORE `op=arm`
   > passes, but the invariant belongs to this app-repoint step: the app must adopt the host's key.
   >
   > **How the app copy is produced today (2026-10-29, #10540, [ADR-307](../architecture/decisions/ADR-307-inngest-key-rotation-route.md)).**
   > The cutover completed on 2026-09-18. Since #10540 the `soleur/prd` copies derive from the dedicated `random_id` in Terraform, so there is no
   > copy loop to run and no `prd`-root write token to find; the manual Doppler copy that this step used to describe is retired. The app copy is
   > re-aligned only by the dispatch-only `inngest-key-rotate.yml` route (see "Key rotation"), whose phase 2 replaces the app secrets and
   > whose `converge` mode finishes an interrupted run. The G3.5 gate above still holds, and it fails closed between the route's two phases.

5. **`op=rearm`** (re-arm the captured reminders after the flip):

   ```bash
   gh workflow run cutover-inngest.yml --field op=rearm
   ```

   It precondition-checks 2.4 (registry non-empty), consumes the on-host capture, and
   reconciles `Σcaptured`; a delta **fails loud** with the missing `reminder_id`s and offers a retry
   (in-window ticks are not auto-backfilled).

   **Before dispatching:** the 2.4 redeploy must have cleared `INNGEST_CUTOVER_QUIESCE` (window step
   (c)). `op=rearm` POSTs every record to the same `schedule-reminder` route, which answers `503`
   while the flag is live. Re-run the window-step (c) probe: it must answer `400`, not `503`.

   **Marker checks.** When a quiesce marker exists, the re-arm first requires the capture's sha256 to
   equal the marker's `capture_sha256` (else `stale_capture`, capture kept) and refuses a replay
   once the marker carries `capture_consumed_at` (`already re-armed`). Remedy for both, as in 2.1:
   `op=rollback` if scheduling must reopen.

   **Held back.** A record whose `fire_at` is at or before the cutoff came due while the web
   scheduler was still running, so it already fired there. The cutoff is the marker's `epoch`, or the
   unit's `InactiveEnterTimestamp` when that is later and the host has not rebooted since the marker
   was written (same `boot_id`). After a reboot the timestamp is gone and the cutoff falls back to
   the marker's `epoch`. So when a run ends with `F > 0` and the host reboots before the retry,
   reminders due in the few seconds between the marker write and the stop can be re-armed and fire
   twice. Retry before rebooting. It is NOT re-sent; it is counted as
   `held_back` and its ids are printed on stderr
   (`inngest-rearm-reminders: held back <n> reminder(s) due before the quiesce: <ids>`). The
   canonical final line is:

   ```text
   inngest-rearm-reminders: re-armed=N failed=F held_back=H total=K
   ```

   `N + F + H == K`, and `K` must equal `Σcaptured`. An empty capture prints
   `re-armed=0 failed=0 held_back=0 total=0`. On full success (`F == 0`) the capture file is deleted
   and the marker is rewritten with `capture_consumed_at`, so a second `op=rearm` refuses instead of
   re-sending.

   **Two different `503`s.** The route tags each with `X-Soleur-Unavailable`, and the re-arm aborts
   on the first one with the capture retained:

   | Header | Meaning | Remedy |
   |---|---|---|
   | `backend-refused` | the app's Inngest backend is not accepting connections — the 2.4 `INNGEST_BASE_URL` repoint has not deployed, or the dedicated host is restarting | wait for the 2.4 redeploy (or the host) to serve, then re-run `op=rearm` |
   | `cutover-quiesce` (or no header) | `INNGEST_CUTOVER_QUIESCE` is still live in the running container | clear it in Doppler `soleur/prd`, redeploy web-platform, confirm the probe answers `400`, re-run `op=rearm` |

   **A retry re-sends every record that was not held back**, including ones the failed run already
   re-armed. Inngest dedups on the event `id` (the `reminder_id`) per function for 24 h, so a retry
   within 24 h of the first run against the same backend is absorbed. A retry more than 24 h later is
   NOT deduped and can arm those reminders twice. No op reads the dedicated host's pending reminders
   today (`op=enumerate` reads web-1's loopback), so past 24 h do not retry blind: file an issue with
   both run URLs and the `failed` ids from the first run's log.

   **A reminder whose `fire_at` fell inside the window FIRES LATE — it runs immediately on
   re-arm — and is never dropped.** The re-arm sends the event with its original, now-past `ts`.
   Inngest schedules at `max(now, ts)` (`inngest/inngest@v1.19.4`,
   `pkg/execution/executor/executor.go`: `if evtTs.After(at) { at = evtTs }`), and the only `ts`
   rejection is outside 1980–2100 (`pkg/event/event.go` `Validate`); both retrieved 2026-09-14.
   Residual: a record due after the marker's `epoch` but before the stop completed (≤ 180 s) may
   have fired on web-1 AND is re-sent, and the dedicated host holds no dedup key from web-1, so it
   can fire twice (ADR-100, amendment 2026-09-14).

6. **`op=verify`** (exactly-once):

   ```bash
   gh workflow run cutover-inngest.yml --field op=verify --field cron_period_seconds=1200
   ```

   > **`cron_period_seconds=1200` was required while `cron-ghcr-token-minter` ran `*/20 * * * *`**
   > (the 3600 default collapsed three legitimate runs into one bucket and reported a phantom
   > double-fire). That minter was deleted by #8714 (ADR-096 task 5.4); before relying on the 3600
   > default again, confirm no `cron-manifest.ts` entry is scheduled more often than hourly.
   It reaches the dedicated GQL over the private net via `/hooks/inngest-doublefire-probe`
   (P1-12 — the runner cannot curl `10.0.1.40` directly), buckets every run by
   `(functionID, floor(startedAt / cron_period))`, and fails if any bucket has >1 run
   (double-fire). By default it then prints one `missed-tick candidates NOT EMITTED` notice
   pointing to [§ Bounded-outage note](#bounded-outage-note), which is the only recovery path for
   a tick skipped in the quiesce→register gap (P2-16, #6939). Dispatching with
   `missed_tick_candidates=true` adds UNVERIFIED `candidate function_id=… empty_bucket_start=…`
   lines. They are **not** a re-fire list: a line can be an event-driven function or a bucket a
   slower cron was never due in, and re-firing one double-fires that cron.
   To get them: `gh workflow run cutover-inngest.yml -f op=verify -f cron_period_seconds=1200 -f missed_tick_candidates=true`.

   > **`op=verify` caveats — read before trusting the verdict:**
   > - **Reads only the dedicated host (P2-a).** The doublefire-probe reads **only the dedicated
   >   host's** (`10.0.1.40`) run history, so a scheduler on a web host would be invisible to it.
   >   The web-1 scheduler is covered by the 2.2 gate (quiesced shape); web-2 runs no scheduler
   >   (step 1a). The earlier "mandatory web-2 quiesce" control named here belonged to the fsn1
   >   web-2 destroyed in #6538.
   > - **Single global `CRON_PERIOD` (P2-c).** One `CUTOVER_CRON_PERIOD_SECONDS` (default 3600)
   >   buckets **every** function. The exactly-once verdict is sound **only if every registered
   >   cron period ≥ `CRON_PERIOD` and hour-aligned**; a cron firing faster than the period yields
   >   >1 run/bucket (false-positive, blocks verify — safe) or a boundary-straddling double-fire
   >   reads clean (false-negative — unsafe). If any cron is sub-hourly, re-run with
   >   `CUTOVER_CRON_PERIOD_SECONDS` set to the **shortest** registered cron period.
   > - **Non-empty registry ≠ fully synced (P3-c).** The precondition only proves the re-sync
   >   **started**. Set `CUTOVER_REGISTRY_BASELINE` to the pre-cutover `op=inventory` `functions`
   >   count so `op=rearm`/`op=verify` enforce `function_count ≥ baseline` (a half-sync otherwise
   >   passes); without it, confirm the count matches the pre-cutover inventory manually.

   #### Scan window + trust anchor (#6178, ADR-146)

   There are **two** windows, and they are deliberately different:

   | Arm | Window | `anchor_source` |
   |---|---|---|
   | `op=verify` (2.6) | `min( bucket_floor(anchor) − 2×cron_period , now − 1d )`, open-topped | `fsm` \| `var` \| `floor` |
   | `op=doublefire-probe` (pre-cutover dark-host detector) | `now − 200d`, open-topped | `wide` |

   The anchor is resolved in order: the **on-host flip-FSM transition row** (`fsm` — read from
   Better Stack, stamped on `10.0.1.40`'s journald, the *same clock* that stamps `startedAt`),
   then the `CUTOVER_WINDOW_FROM` repo variable (`var`), then **fail closed**. There is no wide
   fallback: at ~728 runs/day a 7-day window is ~5,100 runs ≈ 214 s and cannot be exhausted, and
   the probe emits nothing on a non-exhausted scan — so scanning it would only *look* safer.

   **Reading a verdict — check `anchor_source` before believing it.** Every dispatch logs
   `anchor_source=` alongside `from=`, and the probe's markers carry `total_count=`. A clean
   verdict is only meaningful over a window that actually covered the coexistence region:

   - `anchor_source=fsm` — strongest. Anchor and run timestamps share a clock.
   - `anchor_source=floor(fsm)` — an fsm anchor WAS derivable, and the 1-day floor was the earlier
     (wider) bound, so it won the `min()`. This is the normal shape within ~24 h of the cutover.
     Confirm the floor covers the quiesce instant before trusting a clean result.
   - `anchor_source=var` / `floor(var)` — no transition row was derivable; the window rests on an
     operator-typed value on a *different* clock. Confirm it covers the quiesce instant.
   - `anchor_source=override` / `floor(override)` — you set `CUTOVER_ANCHOR_FROM`, so the window was
     deliberately NARROWED and may not cover the whole coexistence region. `op=verify` reports
     `exactly-once VERIFIED (QUALIFIED)` here; it is **not** a full exactly-once proof.
   - `anchor_source=wide` — the pre-cutover `op=doublefire-probe` arm only. Never `op=verify`.
   - `total_count=0` with a clean verdict — **vacuous**, and since #6178 `op=verify` HARD-FAILS on
     it rather than reporting a verdict. If you see one, the gate was bypassed; do not close #6178.

   **If the run aborts with `reason=window_too_wide`**, the message names a *computed* latest-viable
   anchor. Set `CUTOVER_ANCHOR_FROM` — **not** `CUTOVER_WINDOW_FROM`, which is consulted only when
   no anchor is derivable and is therefore inert whenever the flip-FSM row resolves — and
   re-dispatch. Narrowing produces a **window-limited** verdict, which `op=verify` labels
   `exactly-once VERIFIED (QUALIFIED)`; to keep the full window instead, scope the population via
   `CUTOVER_DOUBLEFIRE_FUNCTION_IDS` (but confirm the scope still contains the destructive crons —
   `cron-workspace-gc`, `cron-rule-prune`, `cron-action-required-sla`):

   ```bash
   gh variable set CUTOVER_ANCHOR_FROM --body '<the ISO instant from the abort message>'
   gh workflow run cutover-inngest.yml --field op=verify --field cron_period_seconds=1200
   ```

   Do **not** reach for `PREFLIGHT_DEADLINE_S` — the SUM bound `DEADLINE + PAGE_MIN ≤ outer_curl`
   caps it at 112 s (~14 pages), which is why that remediation was removed. The live lever is the
   window.

   **Query the markers off-box** (no SSH):

   ```bash
   doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh \
     --since 1h --grep SOLEUR_INNGEST_PREFLIGHT --limit 20
   ```

   `total_count` + `anchor_source` are the discriminating fields: they separate "window too wide"
   (large measured `total_count`, or `reason=window_too_wide`) from "budget too small" (small
   `total_count` that still hit `reason=deadline`) from "anchored on the wrong instant"
   (`anchor_source` weaker than `fsm`). `total_count=unknown` means page 1 never parsed — the scan
   never learned its own scale.

   **Anchor retention bound.** `_flip_transition_dt` queries the last **30 days**
   (`FSM_ANCHOR_SINCE` in `cutover-inngest.yml`). That literal — not vendor retention — is the hard
   limit on how long after a cutover an `fsm` anchor can be derived at all. Past it, `op=verify`
   degrades to `var` and then fails closed. It is deliberately a named variable so the bound is
   greppable rather than implicit.

### 2.0 registry-non-empty remediation (P1-6)

If `op=execute` aborts at 2.0 with `::error::2.0 ABORT — dark registry is NON-empty` — or, **while
the cutover flag is still pre-arm** (`INNGEST_CUTOVER_FLIP` not `done`), a standalone
`op=registry-probe` prints `registry_empty=false` with the `REGISTERED function(s)` warning (#8079;
same hook, same reading, no window needed) — the dark host has functions registered against it —
flipping now would carry stray state onto prod Postgres. **This section is pre-arm only.** After
step 2.4 the dedicated host owns production scheduling and `registry_empty=false` with ~70 functions
is the HEALTHY reading (ADR-100 addendum 2026-09-15); following the steps below then would replace
the production scheduler host. To empty a pre-arm dark registry and re-run (all no-SSH):

1. Read `INNGEST_POSTGRES_URI` on `soleur-inngest/prd` and record which backend it targets.
   **Do NOT assert it should still be non-prod** — that instruction was correct only before the
   first successful arm. `op=arm` writes the prod DSN and `op=rollback` has no inverse for that
   write, so since 2026-07-23 the slot holds the prod value as its documented steady state
   (ADR-100, addendum 2026-08-20). Following the superseded wording literally would lead to
   hand-writing the soleur-dev DSN back into a guarded secret, which is explicitly not the fix.
2. Stop whatever dev/test backend is re-syncing functions into the dark server (typically a
   stray `--sdk-url` pointing at the dark host), so nothing re-registers after you clear it.
3. First do "Before any replace, rehearse" above: look for the hold issue, then rehearse to get the server id.
   Then clear the dark registry (re-provision the dark host via the
   `apply_target=inngest-host-replace` dispatch with `-f confirm=REPLACE-INNGEST-HOST -f expected_inngest_server_id=<id the rehearsal printed>`, which force-replaces onto the empty dark
   backend), then re-dispatch `op=execute`. The 2.0 probe must report `registry_empty:true`
   before the SEAM is reachable.

### 2.1 capture `HTTP 500: INNGEST_MANUAL_TRIGGER_SECRET unavailable` triage

The web host's `inngest-rearm-reminders.sh` reads the Bearer secret from Doppler, re-reading the
re-delivered credential in `/etc/default/soleur-doppler-token` first (#7095 class; the unit's own
`DOPPLER_TOKEN` was revoked 2026-07-30). On a failed read it emits ONE classified line to journald
and to the hook's response body — the `::error::2.1 capture returned HTTP 500: …` text in the run log
already carries it — so no SSH is needed:

```bash
doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 1h --grep SOLEUR_DEPLOY_CRED_FAIL
```

Decode `class=` / `token_file=` from that line (layer: Better Stack via Vector's journald source,
tags `inngest-rearm-reminders` / `inngest-wiped-volume-verify`; the same event reaches Sentry as
`op=doppler-read-failed` when the file's three DSN components were read):

| line | meaning | fix (no SSH) |
|---|---|---|
| `token_file=absent` | `terraform apply` never delivered `/etc/default/soleur-doppler-token` | dispatch `apply-web-platform-infra.yml`; confirm via `/hooks/deploy-status` (`cat-deploy-state.sh` reports the cred-file state) |
| `token_file=unreadable` | mode/group drift from `install -m 640 -o root -g deploy` | re-deliver via the same apply (the installer rewrites mode+owner) |
| `token_file=present class=invalid_auth` | the FILE's token is itself revoked — delivery is stale | mint a new `TF_VAR_doppler_token` and apply; the file is re-rendered |
| `token_file=present token_applied=0` | the file was read but its `DOPPLER_TOKEN` line is not shape-valid (quoted value, an `export`-prefixed line, empty) — the unit's revoked export was used | re-render the file via the same apply; a hand-edited file must carry a bare `DOPPLER_TOKEN=dp.<family>.<body>` line |
| `class=secret_not_found` | `INNGEST_MANUAL_TRIGGER_SECRET` missing in `soleur/prd` | provision the secret (inngest.tf owns it) |
| `class=transport` | the web host cannot reach `api.doppler.com` | egress/DNS on the web host — see the cron-egress runbook |
| `class=empty_value` | the secret exists but is empty | set a value in Doppler |
| `class=binary_absent` | `doppler` is not on the webhook unit's PATH | host-image defect; re-provision |

### nftables web-host allowlist parity (#6608)

`inngest-host.tf` `local.web_host_private_ips` is rendered into the dedicated host's nftables
`ip saddr { … }` allowlist for the `:8288`/`:8289` control API (SEC-H2). It must equal the live
web-host roster (`var.web_hosts` `private_ip` set). web-2 (`.11`) was retired 2026-07-17 (#6538),
so the roster is web-1 (`10.0.1.10`) only; the literal was corrected to match (#6608) and is now
**drift-guarded** by `inngest-host.test.sh` §6b (the allowlist IP set must byte-equal the
`var.web_hosts` private_ip set — the edge to `var.web_hosts` the roster previously lacked, so a
future roster change red-lines CI until the allowlist follows).
*(Superseding note, 2026-09-14: the roster has two keys again — a cattle web-2 was born at `.11`
on 2026-07-27, #6969 — and the literal in `inngest-host.tf` is `10.0.1.10,10.0.1.11`. The §6b
guard is what keeps the two equal.)*

**Apply path — the literal is baked into `user_data`, so the edit force-replaces the host.**
`hcloud_server.inngest` deliberately carries **no** `lifecycle.ignore_changes=[user_data]`
(ADR-100), and its resources are **excluded from the per-PR CI `-target`**, so the corrected
literal is **inert at merge** — nothing applies. Deliver it by folding into the HELD Phase-2
cutover re-provision (the same `apply_target=inngest-host-replace` dispatch above that delivers the
#6197 arm64-Vector wiring), which is scoped, AOF-volume-preserving, and menu-ack authorized. Do
**not** fire a separate gratuitous replace: during Phase-1 the host is dark/inert (zero prod crons),
so there is no urgency unless a read-only check shows `10.0.1.11` reallocated to a live host before
Phase-2.

**Post-apply verification (no-SSH).** Confirm the rendered nftables set no longer contains `.11`
and the `:8288`/`:8289` control API still accepts from web-1 (`10.0.1.10`) via the Vector
journald→Better Stack boot marker / registry-probe class check — never `ssh` (the host is
deny-all-public; `hr-no-ssh-fallback-in-runbooks`). Then `gh issue close 6608`.

### Rollback sequence (P1-13) — mirrors the forward gate, stop the dedicated host FIRST

> **One-way on volume `106261946` (2026-09-18, #7695):** a re-arm after `rolled-back` is refused while the
> durable flush latch stands — read the G3.7 "Post-cutover status" callout under § Dedicated-host cutover
> before dispatching. Since 2026-11-05 (#9927 item 8) there is no `op=arm` to re-arm with at all: a
> rollback on a `done` host is final unless the verb is re-introduced through review.

1. **Dispatch `op=rollback` (no-SSH — it now does BOTH halves, #6369).** As of #6369 `op=rollback`
   first writes `INNGEST_CUTOVER_FLIP=rollback` on `soleur-inngest/prd` itself (the still-enabled
   timer then stops `inngest-server` on its next poll), confirms `"flag":"rolled-back"` /
   `"exit_code":0` via Better Stack (time-bounded), and THEN runs the web re-enable fan-out
   (step 3 below) **only after that confirm** — so the dedicated scheduler is proven stopped before
   the web schedulers come back (no two-live-scheduler double-fire; on an unconfirmed rolled-back it
   fails loud and withholds the web re-enable). Half (A) writes `rollback` when the forward flip is
   armed or progressing (`armed`/`flipping`/`flushed`/`done`), behind the same `inngest-cutover`
   environment required-reviewer gate; it writes ONLY the flip value (never re-writes
   POSTGRES_URI/HEARTBEAT). For a non-forward state (`aborted`/`unset`) there is nothing to reverse
   and it proceeds straight to the web re-enable (the documented aborted-state / P0-3 recovery):

   ```bash
   gh workflow run cutover-inngest.yml --field op=rollback   # then APPROVE the inngest-cutover environment gate
   ```

   There is **no separate operator Doppler write** — the dedicated-host stop is now folded into
   this single dispatch.
2. **Repoint the app back to the co-located scheduler** — `git revert` the 2.4 app-repoint PR
   (#8191) and redeploy. The repoint spans FOUR places, so never hand-edit one: `ci-deploy.sh`
   (canary + prod `docker run`), `cloud-init.yml` (a freshly born web host's first run) and the
   watchdog's `INNGEST_HOST_FALLBACK` (+ its parity test, which reds on a partial revert). The
   target is the Docker host-gateway `http://host.docker.internal:8288`, not a loopback address.
   **Pre-stage the revert PR green BEFORE dispatching step 1**: `op=rollback` stops the dedicated
   host and re-enables web-1 in one dispatch, and until the revert deploys every app
   `inngest.send()` is refused (`X-Soleur-Unavailable: backend-refused`).

<!-- lint-infra-ignore start -->

3. **Re-enable web inngest — Half (B) of the SAME `op=rollback` dispatch from step 1** (it runs
   automatically after the `rolled-back` confirm; no second dispatch needed). `op=rollback` issues
   a SINGLE no-SSH `enable inngest _ _` fan-out (enable + start + verify-serving-and-enabled in ONE
   flock-held ci-deploy.sh handler, #6178) across the `$CUTOVER_HOSTS` set, then POLLS
   `/hooks/deploy-status` for the terminal `reason=enabled` verdict. The `enable` verb restores
   the `[Install]` symlink the 2.2 disable removed (a `restart` never touches it) so the web
   scheduler survives a reboot — **no operator `systemctl` step is needed** (this is the no-SSH
   reverse of `op=quiesce-web`; there is deliberately no two-POST enable+restart, which would
   race the `flock -n` and could leave the unit enabled-but-stopped reported as success).
   Before it enables or starts anything, the handler retires the cutover capture to
   `/var/lib/inngest/cutover-capture.json.retired-<epoch>` and removes the quiesce marker
   `/var/lib/inngest/quiesced-by-op`, logging
   `INNGEST_ENABLE: retired capture=<path|none> marker_removed=<true|false>` (tag `ci-deploy`). A later
   `op=quiesce-web` therefore always takes a fresh capture, and 2.1 can never resume a capture from
   before the rollback. The fan-out to web-2 is acceptance-only (DI-C3) and is NOT a no-op: web-2
   has no `inngest-server.service` (step 1a), so its `enable` fails and writes
   `inngest_enable_failed` to web-2's own deploy-status slot. That is expected and tolerated — the
   rollback reads web-1's verdict and the peer's 202. On web-1's `inngest_enable_failed` / `inngest_start_failed` /
   `inngest_reenable_unverified` / `enabled_peer_fanout_unaccepted`, pull `reason=` from
   `/hooks/deploy-status` + Better Stack (`logger -t ci-deploy`) — do **not** SSH the host.

<!-- lint-infra-ignore end -->

The capture is retired (renamed, not deleted), so its reminder ids stay on-host for an
investigation but can never be resumed. Rollback is data-safe only before any
**real** (non-throwaway) reminder is armed against prod Postgres — after that, forward-fix only.

> **Do NOT target a web host with `restart-inngest-server.yml` after the cutover completes
> (arch P2-4).** Post-cutover the web hosts' inngest is intentionally stopped+disabled
> (10.0.1.40 is the sole scheduler). A routine `restart-inngest-server.yml` restart is
> LB-routed to a web host and would START its disabled unit → a TRANSIENT second scheduler on
> prod Postgres (double-fire), independent of any enable-folding — the `inngest-server`
> `ExecStartPre` flip-guard blocks only the DEDICATED host, not web hosts. The only web verb to
> touch post-cutover is `op=quiesce-web` (forward) / `op=rollback` (reverse), never `restart`.
>
> **Superseding note (2026-09-14, #8077).** The hazard above is now closed in code: `restart`
> refuses a stopped+disabled unit whether or not a quiesce marker attributes it
> (`inngest_quiesced_restart_refused` / `inngest_disabled_unattributed_restart_refused`), and so
> does every other start path except `enable` (see §op=quiesce-web). The instruction stands — never
> use `restart` on a web host post-cutover — but a stray dispatch no longer starts a second
> scheduler. Also, `restart-inngest-server.yml` is not load-balanced: the `deploy.` tunnel ingress
> targets web-1's private IP, so it only ever reaches web-1 (ADR-100, amendment 2026-09-14).

<!-- lint-infra-ignore start -->

> **Editor guard — a "no-SSH cutover" claim must be verified verb-by-verb (#6178).** Any host
> mutation this runbook performs (quiesce/stop/disable, enable/start, a future drain/pause) needs
> its OWN no-SSH webhook verb + pinned sudoers grant — an existing verb for a *different* mutation
> (e.g. `restart`) does NOT make the cutover no-SSH; that asymmetry is exactly what left 2.2
> quiesce on operator SSH. Re-arm uses `enable` (restores the `[Install]` symlink `disable`
> removed), never `restart` (which leaves the unit enabled-at-runtime but dropped on reboot). Before
> claiming no-SSH, list every mutation and confirm each has a verb.

<!-- lint-infra-ignore end -->

### `aborted`-state recovery (P0-3)

If the flip's DBSIZE gate tripped (`"exit_code":1`, `"reason":"dbsize-nonzero"`), the oneshot
refused to start and transitioned the flag to the terminal `aborted` (the 30s poll halts — no
re-attempt storm, and `aborted` never reads as success). The web schedulers are already
quiesced/disabled from `op=execute` 2.2, so **recover via the same rollback path**: run
`gh workflow run cutover-inngest.yml --field op=rollback` to bring the web schedulers back,
fix the Redis state (the non-zero `DBSIZE` means stale dark queue state — investigate why the
dark Redis was not empty), then re-arm from `op=execute` (historical: `op=arm` is retired since #9927 item 8, so the re-arm now needs the reviewed re-introduction in [§ Retired cutover verbs](#retired-cutover-verbs-and-the-re-cutover--second-flushall-path-9927-item-8)).

> **On volume `106261946` (2026-09-18, #7695):** a re-arm after `rolled-back` is refused — see the G3.7
> "Post-cutover status" callout under § Dedicated-host cutover before choosing this path.

### Heartbeat suppression window (P2-14)

Both pushers (the co-located web scheduler and the dedicated host) are silent across the
window — the web pusher is quiesced at 2.2 and the dedicated host only begins pinging
`INNGEST_HEARTBEAT_URL` **after** the flip. So set a **Better Stack maintenance / suppression
window** on the `soleur-inngest-server-prd` heartbeat spanning the cutover (or rely on the
monitor's grace period) so the pusher-quiesce → post-flip gap does not page. Lift the
suppression once step 3 confirms `done` and the dedicated host is pinging.

### Bounded-outage note

The window between 2.2 (quiesce) and functions registering after 2.4 (app-repoint) is the
parent plan's **accepted bounded residual** (ADR-100: a fully zero-downtime switchover is
impossible under the single-writer constraint — two schedulers on prod Postgres would
double-fire every cron, strictly worse than a brief gap). The flip oneshot restarts inngest
**in place** (pre-installed during dark, so the window is bounded by the restart + app-redeploy,
target < 5 min — NOT a cold OCI pull). **Do not assume a missed tick stays missed:** ADR-100's
2026-09-19 addendum measured the scheduler firing each missed tick exactly once when it resumed
after a 76-minute gap, so a tick skipped in the window may already have been drained on restart.

**Recovering a skipped tick (#6939).** `op=verify` does not print a re-fire list. A per-bucket
list cannot tell a tick that was due from one that was never due, and re-firing a tick that was
never due, or one the scheduler already drained, double-fires that cron. Every step below is
fail-safe: if you cannot complete one, stop at step 1.

1. **Default: do nothing.** A tick skipped in the gap is the accepted residual above, and the
   cron's next scheduled tick runs normally. For a low-frequency cron that next tick can be far
   off (`cron-rule-prune` is quarterly). Monitored crons page on their own: each Sentry monitor in
   `apps/web-platform/infra/sentry/cron-monitors.tf` opens an issue once its
   `failure_issue_threshold` of missed check-ins is reached (1 for most), so a miss that matters
   usually surfaces without this procedure.
2. Re-fire only when a skipped tick matters **and** all four checks hold:
   - (a) **You know the gap window.** It runs from the op=execute 2.2 quiesce to the moment the
     dedicated host's functions registered after 2.4, both timestamped in that op=execute run's
     log (`gh run view <run-id> --log`). `op=verify` echoes `CUTOVER_WINDOW_FROM`/`UNTIL` when they
     are set and ISO-shaped, and `<unset>`/`<invalid>` otherwise; if you cannot state both ends, stop.
   - (b) **The cron was due inside it.** Start from cron names, not the UUIDs `op=verify` can list
     (nothing in the repo maps a UUID to a name): for each entry in `EXPECTED_CRON_FUNCTIONS`
     (`apps/web-platform/server/inngest/cron-manifest.ts`), read the `{ cron: }` trigger in
     `apps/web-platform/server/inngest/functions/cron-<name>.ts` and keep only the crons whose
     schedule put a tick strictly inside the window. A function with no `{ cron: }` trigger is
     event-only and is never missed.
   - (c) **No run has been recorded for that tick since.** Wait until the dedicated host has
     resumed (so any drain has happened), then read the run log, which is the record every cron in
     `EXPECTED_CRON_FUNCTIONS` writes (`routine_id` is the fnId):
     `doppler run -p soleur -c prd -- sh -c 'psql "$DATABASE_URL_POOLER" -Atc "$0"' "select started_at, status, trigger_source from public.routine_runs where routine_id = 'cron-<name>' and started_at >= '<tick>' order by started_at"`
     (the `sh -c` is load-bearing: without it your own shell expands the variable before Doppler
     sets it).
     Any row means the tick ran (or was drained): do not re-fire.
   - (d) **Its Sentry monitor agrees — IF it still has one.** The slug is usually `scheduled-<name>` (the
     `SENTRY_MONITOR_SLUG` constant in `cron-<name>.ts`); if that file has no constant, look the
     monitor up by name in `cron-monitors.tf` before concluding there is none. **#6590 PR-B caveat:**
     43 monitors were destroyed while their emitters kept posting (spec NG4 void-post — the pruned
     cohort lives in `apps/web-platform/test/server/inngest/pruned-monitor-slugs.ts`). For a pruned
     slug this check-in endpoint 404s forever: treat "slug in PRUNED" as "no monitor exists", which
     makes step (c)'s `routine_runs` read the load-bearing miss proof — do NOT read the 404 as the
     tick having run, and do NOT treat the 404 as grounds to re-fire either. Read the check-ins
     after the tick plus that monitor's `checkin_margin_minutes`, through the API with the
     IaC read token (verified live 2026-09-27; this repo reads Sentry with `SENTRY_IAC_AUTH_TOKEN`):
     `doppler run -p soleur -c prd -- bash -c 'curl -sS --fail-with-body -H "Authorization: Bearer $SENTRY_IAC_AUTH_TOKEN" "https://de.sentry.io/api/0/organizations/jikigai-eu/monitors/<slug>/checkins/?per_page=100"' | jq -r 'if type == "array" then .[] | select(.environment == "production") | "\(.expectedTime) \(.status)" else error("sentry read failed") end'`.
     Require a `missed` row whose `expectedTime` is the tick, and no `ok`, `in_progress` or `error`
     row after it (a finished run whose heartbeat was lost also reads `missed`, which is why step
     (c) comes first). An API
     error, or no monitor at all (including a destroyed/pruned one — for those, only step (c) can
     prove the miss), means the tick cannot be confirmed as missed: do not re-fire.
3. Only then fire it, the way `soleur:trigger-cron` recommends: confirm the event is allowlisted
   with `--list`, run `--event cron/<name>.manual-trigger --dry-run`, then run it without
   `--dry-run`. Take particular care with the destructive or user-facing crons:
   `cron-workspace-gc`, `cron-rule-prune` and `cron-action-required-sla` (a duplicate SLA
   notification reaches a user).

The opt-in `missed_tick_candidates=true` lines are keyed by function UUID and are an input to step
2(b) at most, never a list to fire. Naming them and filtering them to due ticks is the proper fix,
tracked on #6940. Before dispatching `op=verify` against a newly cut-over dedicated host, check
whether #6940 has landed (ADR-146 § Deferred item 5).

## Exec-placement forwarder (#9137, ADR-033 amendment 2026-11-10)

Step calls arrive at `https://app.soleur.ai/api/inngest` and the Cloudflare LB steers them to either
web host. The forwarder in front of `serve()` reads the call's `?fnId` and the function's
`EXECUTION_PLACEMENT` class: `portable` executes where it lands; `host-affine`, `volume-bound`,
unknown and fnId-less POSTs forward verbatim (raw body, signature headers, full query) over pinned
TLS to the exec listener on web-1 (`10.0.1.10:8445`, the ADR-119 volume holder), and the response
streams back. These rows live on the WEB hosts' app log (pino → journald → Vector → Better Stack,
`feature=inngest-exec-placement`), not on the dedicated Inngest host — a `placement.*` symptom is a
web-platform signal, so do NOT reach for `inngest-host-state.sh` or `restart-inngest-server.yml`
first. Every step call emits a `placement_decision` row (op `inngest-exec-placement`; fields `fnId`,
`class`, `decision`, `host_ip`, plus `reason` on refuse rows) on the host that received it;
`decision=forward` on web-2 and `decision=execute` on web-1 for a pinned fn is HEALTHY, not a fault.
The refusal wire body is `{ error: "placement.<reason>" }` with a status per reason:
`placement.exec_identity_missing` is **503, error-level and Sentry-mirrored** (retriable BY DESIGN —
a refused step stalls the tick visibly, it does not kill the run, so recovery is always "fix the
cause, let Inngest retry", never "re-fire the cron"); `placement.marked_on_nonexec` is **403,
error-level and Sentry-mirrored** (the loop-guard — a marked call must never re-forward);
`placement.missing_signature` is **401, a rate-limited warn only** (an unsigned public caller
prodding the pinned surface — unsigned calls can never execute, so it is a signal, not a page).

### `placement.exec_identity_missing` — recovery is a re-deploy after the NIC is up

`SOLEUR_HOST_PRIVATE_IP` is injected per host by `ci-deploy.sh` from `PROXY_BIND`, which
`resolve_proxy_bind()` reads off the host's `10.0.1.x` interface. The Hetzner private NIC is a
post-boot hot attach: a deploy that runs before the NIC holds its address starts the container with
an EMPTY `SOLEUR_HOST_PRIVATE_IP`, and that host then refuses every pinned step call with 503 +
`placement.exec_identity_missing` until the next deploy — it never guesses and never executes a
pinned fn locally. Recovery is a re-deploy AFTER the NIC is up — PRIMARY action, NO SSH
(`hr-no-ssh-fallback-in-runbooks`):

1. **Confirm the NIC is up (no SSH).** `web-private-nic-guard.timer` emits a `SOLEUR_PRIVATE_NIC`
   line per web host to Better Stack; `nic_ok=true` is the healthy line, `nic_ok=false` carries the
   host's actual v4 addresses in `zot_last_err`:

   ```
   doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh \
     --since 6h --grep 'SOLEUR_PRIVATE_NIC' --limit 200 \
     | jq -R -r 'fromjson? | .raw? | fromjson? | select(type=="object") | "\(.dt) \(.host) \(.message)"'
   ```

   `nic_ok=false` on web-1 means the private NIC still does not hold `10.0.1.10`. The web guard is
   detect-and-alarm (`converged_by=detect-only` — it deliberately does NOT converge the NIC), so a
   persistent `nic_ok=false` is a host-attachment problem owned by the operator/HA path (#6459),
   not something a re-deploy fixes: re-deploying before `nic_ok=true` only re-installs the empty
   value.
2. **Re-deploy the web image (no SSH).** Once the newest `SOLEUR_PRIVATE_NIC` row on the refusing
   host reads `nic_ok=true`, dispatch `web-platform-release.yml`:

   ```
   gh workflow run web-platform-release.yml
   ```

   `resolve_proxy_bind` re-reads the now-present address and the new prod container starts with
   `SOLEUR_HOST_PRIVATE_IP=10.0.1.10`. The refusal self-heals at the swap: the 503 is retriable, so
   Inngest retries the refused step calls and they execute on the exec host — no missed-tick
   re-fire, no cron drain intervention.
3. **Verify (no SSH).** The `placement_decision` rows for pinned fns on the recovering host read
   `decision=execute` (they read `decision=refuse` during the window), and `placement.exec_identity_missing`
   rows stop:

   ```
   doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh \
     --since 2h --grep 'placement' --limit 500 \
     | jq -R -r 'fromjson? | .raw? | fromjson? | select(type=="object") | "\(.dt) \(.host) \(.message)"'
   ```

### `placement.forward_failed` — three named causes

A `placement.forward_failed` row on a non-exec host means the pinned-TLS forward to
`10.0.1.10:8445` failed — the FORWARD failed, not the function and not the signature (the
`x-inngest-signature` presence gate runs before any dial; a missing header is refused, never
forwarded). Diagnose the three named causes in order:

1. **The 8445 publish state degraded to loopback.** web-1 publishes the exec listener as
   `-p "${RELAY_PUBLISH_BIND:-127.0.0.1}:8445:8445"`: `RELAY_PUBLISH_BIND` is `PROXY_BIND` only when
   `net.ipv4.ip_nonlocal_bind` reads exactly `1`; anything else — unset, `0`, or an unreadable
   sysctl — leaves the listener bound to `127.0.0.1`, unreachable by peers, and the deploy that set
   it logged `relay_publish degraded=nonlocal_bind_unset` (tag `ci-deploy`, Better Stack). Read it:

   ```
   doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh \
     --since 7d --grep 'relay_publish degraded' --limit 200 \
     | jq -R -r 'fromjson? | .raw? | fromjson? | select(type=="object") | "\(.dt) \(.host) \(.message)"'
   ```

   A fresh row means the host lost the sysctl. The file is `/etc/sysctl.d/99-soleur-nonlocal-bind.conf`,
   shipped by cloud-init and re-asserted by the `terraform_data.nonlocal_bind_sysctl*` pair in
   `server.tf`; restore it through the infra path (`apply-web-platform-infra.yml`), then re-deploy
   web so the publish lands on `10.0.1.10`. Until then the forwarding fails closed — pinned fns
   stall visibly (503-retried by Inngest), which is the accepted trade: the alternative is an
   exec-side blind spot.
2. **The proxy cert is absent or expired on either host.** The forward dials with
   `loadProxyTlsClientCa()` + `rejectUnauthorized: true` against `PROXY_TLS_CERT` (minted in
   `infra/proxy-tls.tf`, SANs over every web host's private IP). An absent, unparseable or expired
   cert fails the handshake: look for `relay_peer_probe ... result=tls` rows (tag `ci-deploy`) from
   the last deploy, the `proxy_cert_expiry` Sentry op (`feature=control_plane_route`), and the
   `proxy-tls: server cert loaded` startup row's `daysLeft`/`notAfter` — the Better Stack monitor
   watches expiry. Remedy is the IaC path: rotate/replace the material through `proxy-tls.tf` and
   re-deploy BOTH web hosts (the cert must match on dialer and listener). The forwarder NEVER dials
   with verification disabled — do not work around an expired cert by weakening the pin.
3. **Unsupported or stacked upstream `Content-Encoding` (`unsupported upstream content-encoding: ...`, `#14207`).**
   The forward client (`exec-forward-client.ts`) always requests `accept-encoding: identity` on
   the internal `:8445` hop and the `:8445` receiver (`inngest-exec-receiver.ts`) rewrites
   `req.headers["accept-encoding"] = "identity"` as well. If `:8445` still returns a stacked
   (`>1` non-identity token, e.g. `gzip, br`) or unsupported (`zstd`, `compress`, etc.)
   `Content-Encoding`, `forwardStepCall` fails closed with `PlacementForwardError` before
   returning a `Response` so Next.js `sendResponse` cannot emit a corrupt or double-compressed
   step stream. Check whether `web-1` and `web-2` are on mismatched deploy versions or whether
   new middleware on `:8445` is injecting an unsupported encoding.

What it is NOT: a `placement.forward_failed` is not an exec-identity problem (that refuses before
any dial as `placement.exec_identity_missing`) and not an Inngest-host outage — the dedicated
scheduler at 10.0.1.40 is not on this path. If ALL THREE causes read clean, the residual is the exec
host's listener itself (web-1 app container down) — read `.services` via
[§ Reading host state without SSH](#reading-host-state-without-ssh) on web-1.

### `placement.forward_decompress_failed` — defense-in-depth stream decode failure

If a `:8445` response arrives with a single supported compression header (`gzip`, `x-gzip`,
`deflate`, or `br`) despite `accept-encoding: identity` negotiation (for example during a
rolling deploy or upstream middleware drift) and fails mid-stream decompression (corrupt
bytes `Z_DATA_ERROR`, truncated stream `Z_BUF_ERROR`, abrupt upstream close, or >64 MiB
decompressed cap), `forwardStepCall` destroys the upstream request, rejects the consumer
stream (fail-closed — Inngest retries the step), logs `event="exec_forward_decompress_failed"`
(with `fnId`, `host_ip`, `encoding`, `statusCode`, `errCode`, `errMessage`), and reports
Sentry `feature=inngest-exec-placement`, `op=placement.forward_decompress_failed`. Normal
consumer cancellations (`reader.cancel()`) are suppressed and never fire this signal. Verify
`web-1` / `web-2` deploy alignment and check Better Stack for `exec_forward_decompress_failed`.

## Concurrency conventions

- **One `terraform apply` at a time.** The R2 backend has `use_lockfile = false` (R2 does not support S3 conditional writes). Concurrent applies race silently. R7 in the plan documents this.
- **`inngest-bootstrap.sh` is idempotent** — second invocation against the same version is a ~50ms no-op via `systemctl is-active` + version-file match. Safe to re-run.

## Cron bug-fixer

The cron-bug-fixer Inngest function (`apps/web-platform/server/inngest/functions/cron-bug-fixer.ts`) runs daily at `0 6 * * *` UTC, selecting a qualifying `type/bug` issue and spawning `claude-code` to fix it. It also accepts a manual-trigger event for operator-initiated runs.

### Event name and payload

- **Event:** `cron/bug-fixer.manual-trigger`
- **Payload:** `{ "issue_number": <positive integer> }` (optional)
- **Validation:** If `issue_number` is present, it must be a positive integer. Invalid values are rejected with a Sentry fallback report and the function returns `ok: false` without selecting any issue.

When `issue_number` is omitted, the function falls through to the priority cascade (see Override semantics).

### Override semantics

- **Without override:** The handler runs the priority cascade, selecting the first qualifying issue in order: `priority/p3-low` → `priority/p2-medium` → `priority/p1-high`. Issues matching the title skip-regex (`/^(\[Content Publisher\]|flaky|flake|test-flake|test)[: [(]/i`) or carrying skip-labels (`bot-fix/attempted`, `ux-audit`, `synthetic-test`) are excluded.
- **With override:** The `issue_number` bypasses the cascade entirely. The operator owns ensuring the target issue is fix-issue-compatible (has `type/bug` label, is open, is not in the skip-list). The handler does not re-validate these constraints on override.

### Concurrency

- **fn-scoped limit 1:** Only one `cron-bug-fixer` invocation runs at a time.
- **account-scoped `cron-platform` limit 1:** Shared across all `cron-*` functions using the `cron-platform` key. A manual trigger queues behind any in-flight cron run (daily-triage, follow-through-monitor, etc.).
- **Retries:** 1 (Inngest retries once on non-terminal failure).

Manual triggers do NOT preempt scheduled runs — they queue behind them.

### How to fire

**HTTP (PRIMARY — no SSH):** POST to the internal trigger route (see
[§ On-demand cron trigger (HTTP)](#on-demand-cron-trigger-http--primary) for the
full Bearer + `data` contract):

```bash
TOKEN=$(doppler secrets get INNGEST_MANUAL_TRIGGER_SECRET -p soleur -c prd --plain)
curl -sS -X POST https://app.soleur.ai/api/internal/trigger-cron \
  -H "Authorization: Bearer $TOKEN" -H 'content-type: application/json' \
  -d '{"event":"cron/bug-fixer.manual-trigger","data":{"issue_number":4383}}'
unset TOKEN
```

Without `issue_number` (runs the default cascade) — omit `data` (or send `{}`):

```bash
  -d '{"event":"cron/bug-fixer.manual-trigger"}'
```

Or via the skill: `plugins/soleur/skills/trigger-cron/scripts/trigger.sh
--event cron/bug-fixer.manual-trigger --data '{"issue_number":4383}'`.

**Last-resort diagnosis (on-host, only if the HTTP route is itself down):** the
Inngest CLI talks to the loopback event endpoint and requires being on the
Hetzner host. Use ONLY when the public route is unreachable:

```bash
# on the Hetzner host (last-resort)
inngest send '{"name":"cron/bug-fixer.manual-trigger","data":{"issue_number":4383}}'
```

**Inngest dashboard:** Navigate to the Events tab → Send Event → paste the JSON body above.

### How to observe results

1. **Sentry cron monitor:** `scheduled-bug-fixer` — destroyed by the #6590 PR-B prune (void-posts by design, spec NG4); observe per-run outcome via the `notify-ops-email`/issue paths and `routine_runs` instead.
2. **GitHub PRs:** Filter by `bot-fix/*` branch prefix — `gh pr list --state all -L 200 --search "head:bot-fix/"`.
3. **Inngest dashboard:** Run history for `cron-bug-fixer` shows step-by-step execution (mint-installation-token → precreate-labels → select-issue → setup-workspace → claude-eval → detect-pr → auto-merge-gate → notify-ops-email → sentry-heartbeat).

### Common failure modes

| Mode | Symptom | Resolution |
|------|---------|------------|
| Invalid override | Sentry fallback: "Manual-trigger issue_number must be a positive integer" | Re-send with a valid positive integer |
| Empty cascade | Function returns `ok: true`, `selectedIssue: null` — no qualifying issue at any priority level | Expected when no open `type/bug` issues exist; no action needed |
| claude-eval timeout | Sentry fallback: "claude-eval aborted by timeout (3000000ms budget exceeded)" | The 50-minute AbortController fired; check Anthropic usage for the aborted run |
| Workspace setup failure | Sentry fallback: "Failed to scaffold ephemeral cron workspace" | Check GitHub App installation token minting, repo clone permissions |
| No PR detected | Warning log: "No bot-fix PR detected after claude-eval" | The agent did not produce a PR — review the claude-eval step output in Inngest dashboard |
| Auto-merge gate: non-bot author | Gate returns "author is not a recognized bot" | PR was opened by a human or unrecognized bot account |
| Auto-merge gate: no eligibility label, carries `bot-fix/review-required` | Gate returns "missing bot-fix/auto-merge-eligible label" | Expected, not a defect: fix-issue Phase 5.5 chose review. `triage-prs.sh` puts the PR in the `needs-review` tier (agent review via `soleur:drain-prs`, which runs only when invoked) |
| Auto-merge gate: missing label, carries neither label | Gate returns "missing bot-fix/auto-merge-eligible label" | An agent defect: fix it in fix-issue Phase 5.5, where exactly one of the two labels is applied (not Phase 6, the failure handler). The gate does not add the review label and `triage-prs.sh` has no label branch for this PR, so a PR that is `MERGEABLE` with zero failing checks lands in `ready-green`, **not** `needs-review`; an otherwise-eligible non-green PR falls through to `needs-review`. There is no detector for the missing label, so check the labels when the PR appears |
| Auto-merge gate: multi-file diff | Gate strips eligibility label, adds `bot-fix/review-required` | PR touches >1 file; agent review via the drain-prs `needs-review` tier (runs when `soleur:drain-prs` runs; nothing schedules it) |
| Auto-merge gate: non-p3-low source | Gate strips eligibility label, adds `bot-fix/review-required` | Source issue priority is not `priority/p3-low`; agent review via the drain-prs `needs-review` tier (runs when `soleur:drain-prs` runs; nothing schedules it) |

## Plan deviations from `2026-05-18-feat-pr-f-inngest-iac-plan.md`

See the `## Plan Deviations (Phase 1)` section of the plan for full context. Summary:

1. 4 Inngest secrets are `random_id`-generated, not operator-minted.
2. Single workplace-scope Doppler personal token (was: two per-config service tokens).
3. `[ack]` operator-mint count: 6 → 2.
4. OCI image tag is plain `vX.Y.Z` (not `vinngest-vX.Y.Z`).
5. cloud-init.yml embedding + `server.tf triggers_replace` for `inngest-bootstrap.sh` skipped — OCI image is the sole delivery path.

## PR-G post-merge: Flipping `SOLEUR_FR5_ENABLED` to `true`

Per ADR-033 (per-tenant scope grants), the env flag `SOLEUR_FR5_ENABLED` is no longer a tenant-level gate — it is a global kill-switch. The per-grant deny-by-default predicate at `apps/web-platform/app/api/webhooks/stripe/route.ts:437` is the actual tenant-level authorization gate. **Even with the flag at `true`, no Inngest event fires for a tenant who has not granted the action class via `/dashboard/settings/scope-grants`.** This decoupling is what makes the flip operator-routable in PR-G (#3947).

### Prerequisites (all must be true before flip)

1. **PR-G merged to `main`**; Vercel auto-deploy green; Hetzner web-platform unit has restarted with the new image (or per the deploy substrate's restart policy).
2. **Migrations 048 + 049 applied to prd Supabase.** Verify via `psql` (or Supabase MCP):

   ```bash
   doppler run -p soleur -c prd -- sh -c 'psql "$DATABASE_URL_POOLER" -c "$0"' '\d+ public.scope_grants'
   doppler run -p soleur -c prd -- sh -c 'psql "$DATABASE_URL_POOLER" -c "$0"' '\d public.users' | grep runtime_explainer_dismissed_at
   ```

   Expected shape: 7 columns on `scope_grants`, RLS enabled, 2 WORM triggers (`scope_grants_no_update`, `scope_grants_no_delete`), 1 partial index (`scope_grants_active_idx`), 3 RPCs (`grant_action_class`, `revoke_action_class`, `anonymise_scope_grants`) with explicit `REVOKE EXECUTE FROM PUBLIC, anon` and the correct `GRANT EXECUTE TO` for each role.
3. **T&C version 2.0.0 deployed.** Middleware redirect to `/accept-terms` on next request will fire for the operator + first dogfood founder. Coordinate dogfood timing accordingly.
4. **BetterStack on-call live** (per PR-F flip-prerequisite list at the top of this runbook).
5. **Synthetic Stripe smoke against prd webhook passed** (see § "Synthetic smoke" below) — the smoke runs against a **preview env** with the flag temporarily on, NOT against prd before the prd flip.
6. **CPO sign-off captured** in `knowledge-base/legal/compliance-posture.md` Active Items (PR-G brand-survival threshold: single-user incident).
7. **First dogfood founder selected** and onboarding-ready. Their `scope_grants` row will be granted by them via `/dashboard/settings/scope-grants` after PR merges (no backfill per brainstorm K16).

### Flip command

```bash
doppler secrets set SOLEUR_FR5_ENABLED=true -p soleur -c prd
```

Verify:

```bash
doppler secrets get SOLEUR_FR5_ENABLED -p soleur -c prd --plain
# → true
```

### Roll-back command (if first invocation surfaces a regression)

```bash
doppler secrets set SOLEUR_FR5_ENABLED=false -p soleur -c prd
```

The web container reads this value from the env snapshot taken at container start, so the flip takes effect only after the web containers restart (a redeploy).

Stripe redelivery (up to 3 days) preserves at-least-once if the flip+rollback cycle drops events in flight.

### Synthetic smoke procedure (one-off, no separate script)

Run from a Vercel preview env (NOT prd) before the prd flip. Replace `<founder-uuid>` with a seeded grant's `founder_id`:

```bash
# 1. Seed the grant in the preview env's Supabase (one-time, founder-id-bound).
#    Sign in to /dashboard/settings/scope-grants as the operator's preview account;
#    select finance.payment_failed at draft_one_click; submit. The row lands in
#    public.scope_grants.

# 2. Compose a synthetic Stripe payload.
STRIPE_PAYLOAD=$(jq -nc --arg fid "<founder-uuid>" '{
  type: "invoice.payment_failed",
  data: { object: { customer: "cus_smoke_test", id: "in_smoke_test",
                    customer_email: "smoke@soleur.test",
                    amount_due: 4200, currency: "usd",
                    last_finalization_error: { code: "card_declined" } } }
}')

# 3. Sign with the preview env's webhook secret.
TS=$(date +%s)
PAYLOAD_TO_SIGN="${TS}.${STRIPE_PAYLOAD}"
SIG_HEX=$(printf '%s' "$PAYLOAD_TO_SIGN" \
  | HMAC_KEY="$STRIPE_WEBHOOK_SECRET" python3 -I -c 'import hashlib,hmac,os,sys;k=os.environb.get(b"HMAC_KEY");k or sys.exit(1);sys.stdout.write(hmac.new(k,sys.stdin.buffer.read(),hashlib.sha256).hexdigest())')
SIG_HEADER="t=${TS},v1=${SIG_HEX}"

# 4. POST to the preview webhook endpoint.
curl -sS -X POST "https://<preview-domain>/api/webhooks/stripe" \
  -H "Stripe-Signature: $SIG_HEADER" \
  -H "Content-Type: application/json" \
  -d "$STRIPE_PAYLOAD"
# Expected: HTTP 200; webhook returns {"received": true}.

# 5. Wait ~5s, then query Inngest via the loopback API.
doppler run -p soleur -c <preview-config> -- bash -c '
  curl -sS -H "Authorization: Bearer $INNGEST_SIGNING_KEY" \
    "$INNGEST_BASE_URL/v1/events?name=finance.payment_failed&cel=event.data.founderId=='\''<founder-uuid>'\''&limit=1"
'
# Expected: { "data": [ { id: "...", data: { founderId: "<founder-uuid>", tier: "draft_one_click", ... } } ], ... }

# 6. Confirm the founder's /dashboard/audit page renders the new run with the
#    redacted summary, action class, tier-at-time, and the Request-human-review
#    affordance. Confirm the CFO function wrote a messages row with
#    trust_tier='draft_one_click', status='draft' (DB CHECK enforces).

# 7. Revert the preview-env flag and clean up the synthetic grant.
```

After the preview smoke passes, flip prd per the command above; within 1h fire a single prd synthetic smoke against the operator's own seeded grant; assert Inngest dashboard shows the run AND `/dashboard/audit` renders it; close #3947 with `gh issue close 3947 --reason completed`; run `/soleur:postmerge`.

## Related

- ADR-030 (Inngest as durable trigger layer)
- ADR-033 (per-tenant scope grants substrate)
- PR-F (#3940) — Inngest trigger layer + CFO autonomous-draft
- PR-G (#3947, PR #3984) — cohort-exposure surface + per-grant deny-by-default
- PR-A (#3960 close) — IaC for inngest-server
- `apps/web-platform/server/inngest/client.ts` — fail-closed startup guards (ADR-030 I4)
- `apps/web-platform/server/scope-grants/is-granted.ts` — webhook predicate's grant probe (ADR-033)

## Fresh-host provisioning (#4118)

A new Hetzner VM (intentional `terraform destroy && terraform apply`, full
`-replace`, or a brand-new Soleur user running `terraform apply` against an
empty Hetzner project) installs Inngest automatically via the cloud-init
`runcmd:` block at `apps/web-platform/infra/cloud-init.yml`. The block pulls
`ghcr.io/jikig-ai/soleur-inngest-bootstrap:v1.0.0`, extracts the embedded
`inngest-bootstrap.sh`, sources `INNGEST_CLI_VERSION` + `INNGEST_CLI_SHA256`
from the image's `Config.Env`, and runs the script — same install path as the
operator-triggered deploy webhook, just fired at first boot.

The currently-running prod VM is unaffected by this addition. `hcloud_server.web`
has `lifecycle.ignore_changes = [user_data]` (`apps/web-platform/infra/server.tf`),
so cloud-init.yml edits never re-render the existing host.

### Verification (no SSH required)

```bash
# Run from the operator's workstation. 200 or 401 = Inngest is alive.
curl -fsS -o /dev/null -w "%{http_code}\n" --max-time 10 \
  https://app.soleur.ai/api/inngest
```

Anything other than `200` / `401` means Inngest is absent or unreachable.
Investigate `/var/log/cloud-init-output.log` on the host (via Hetzner console
if SSH is also broken).

### Upgrade path (existing operator workflow, unchanged)

1. Push `vinngest-vX.Y.Z` tag.
2. The `build-inngest-bootstrap-image.yml` GHA workflow builds the OCI image.
3. The operator triggers the deploy webhook
   `deploy inngest ghcr.io/jikig-ai/soleur-inngest-bootstrap vX.Y.Z`.

Cloud-init installs only on FRESH hosts; live upgrades still go through the
webhook. Pinning is documented inline in `cloud-init.yml`'s drift-sentinel
comment ("Pinned image tag tracks
`apps/web-platform/infra/inngest.tf:locals.inngest_cli_version`").

### Tier 2 follow-up

A weekly disaster-recovery test that exercises the full fresh-`terraform apply`
path against a clean Hetzner test-workspace is tracked in #4126 (deferred).
Until that lands, the post-merge verification above is the operator-driven
canary on the prod VM.
