---
title: Cutting the Inngest Redis AOF store over to the encrypted volume (#6894 / ADR-142)
audience: operator
related: [6894, 7228, 7695, 8017, 8285, 8294, 8295, 8296, 9703, 9786, 9879, 9927]
---

# Inngest LUKS cutover (#6894)

> **Cutover dispatch retired 2026-10-25 (#10112).** The on-host cutover trio (`inngest-luks-cutover.{sh,service,timer}`) is no longer baked into
> the image, shipped in the signed config-refresh bundle, or pushed to the web hosts, and the dispatcher refused `op=luks-cutover` (G1/G2/G3) until the verb was deleted on 2026-11-05 (#9927 item 8, §5a-2).
> Sections 1-5b are the record of how the cutover ran (2026-09-20); do not follow their dispatch steps. **Section 5c (sole-copy
> protection, key loss, total loss, deliberate unprotect, break-glass and revert) stays in force** and is still the operator procedure those alerts point at. Section 6 below is FSM-dispatch troubleshooting; read it as history. A host provisioned before this
> change still has the trio installed and its timer enabled until the next host replace; the dispatcher stays inert only while the flag is `done`
> and the pointer is set. The dispatcher's `op=luks-cutover` arm and refusal text were deleted on 2026-11-05 (#9927 item 8, §5a-2).
>
> **Dispatch verb deleted 2026-11-05 (#9927 item 8).** That follow-up landed: `op=luks-cutover` is gone from `cutover-inngest.yml`
> and `scripts/cutover-inngest.sh` (by deletion, no refusal stub), so a dispatch naming it is rejected by GitHub as an invalid `op` input.
> See §5a-2. Every `gh workflow run ... -f op=luks-cutover` command below is history.

**What this does.** Moves the dedicated Inngest host's Redis AOF store from the plaintext volume to
the encrypted (LUKS) one, without losing a byte and without SSH. The host freezes its writers, copies
the whole `/mnt/data` mount to the already-attached encrypted volume, proves the copy byte-identical,
swaps the mount, restarts the writers, and verifies. (Before 2026-10-09 a failed verification rolled
itself back by reverse-copying to the plaintext volume; that volume was destroyed, so on this host a failed
post-swap verification is an incident with no automatic rollback — see §5a.)

**[RETIRED 2026-11-05, history only, see 5a-2] One dispatch, nothing else.** There is no SSH step in this document and there is no manual
Doppler write. If you find yourself wanting one, the answer is in §6.

| | |
| --- | --- |
| Forward | none. `op=luks-cutover` was retired by deletion on 2026-11-05 (#9927 item 8, §5a-2); the command that used to sit here no longer exists. |
| Back | none. `op=luks-rollback` was retired by #8285 PR B (§5a): the plaintext volume it copied back to was destroyed on 2026-10-09. |

The forward dispatch holds in **Waiting** until a reviewer approves the `inngest-cutover` environment. That approval
is the prod-write ack; the token that can write the flag is injected only for the ops that need it.

> **The cutover this document describes has run (2026-09-20) and its rollback route is gone (2026-10-09).** Sections 1-4
> are kept as the record of the forward verb, which was itself deleted on 2026-11-05 (§5a-2); §5a says what replaced the rollback and §5b is the record of how the
> plaintext backstop was retired. Where an older sentence below says "roll back", read §5a first.

---

## 1. Before you dispatch (all four are read-only)

1. **The trio is installed and polling.** Its rows are the host's only voice:

   ```
   doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh \
     --since 30m --grep inngest-luks-cutover --limit 20
   ```

   Expect `noop-unset` rows roughly every 300s (the LUKS FSM's `emit_noop` throttles the terminal
   heartbeat; an older copy said 30s, from before that throttle landed). **Zero rows is a finding, not a quiet host** — either
   the host is dark or the cutover trio never installed (`inngest-bootstrap.sh` emits
   `reason=install_missing` on that path). The dispatch refuses on this condition anyway (G3), before
   writing anything. G3 counts only rows from the **current** `soleur-inngest` server (stamped and
   ingested after its Hetzner `created` time), so it also refuses while the Hetzner API or the HCLOUD
   token is unavailable — see `inngest-server.md` §op=resume "G3 is a live precondition" for the
   notice fields and the warning classes.

   Read the liveness from these ROWS, never from `systemctl is-active inngest-luks-cutover.service`:
   a oneshot's healthy steady state is `inactive`, so that reading answers a different question.

2. **The store is where you think it is.**

   ```
   doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh \
     --since 3h --grep SOLEUR_INNGEST_SERVER_PROBE --limit 200 \
     | jq -R -r 'fromjson? | .raw? | fromjson? | select(type == "object")
         | select(.host == "soleur-inngest" and .SYSLOG_IDENTIFIER == "inngest-server-probe")
         | .message | select(type == "string" and startswith("SOLEUR_INNGEST_SERVER_PROBE "))'
   ```

   Read only rows the probe itself emitted (`SYSLOG_IDENTIFIER=inngest-server-probe`). The inngest
   event log on the same host (`SYSLOG_IDENTIFIER=doppler`) quotes probe lines from GitHub issues about
   this work, and a quoted line can be the newest row the `--grep` returns (#8846).

   On the newest `host_role=dedicated` row: `data_mount_devid` is the PLAINTEXT volume's
   `scsi-0HC_Volume_<id>` alias, `redis_active=active`, and `redis_keys` is a number (not
   `__UNREADABLE__`). An unreadable count is not a zero — the FSM refuses on it (`t1-unreadable`).

3. **Note the key count.** The FSM records it (`k_freeze`) and T3 checks the store after the swap
   against it. You want it in your own notes too, for §5.

4. **Pick a window.** Writers are frozen for the copy. Sizing it from the last measurement: the store
   is small (hundreds of keys), so the freeze is seconds, not minutes — but the unit is bounded at
   `TimeoutStartSec=600` and the post-swap verification window is 120s. Plan for a few minutes, and
   see §4 for what a frozen window costs.

---

## 2. Dispatch, then watch the FSM

> **RETIRED 2026-11-05, history only, see 5a-2.** The command below no longer exists; GitHub rejects `op=luks-cutover` as an invalid input.

```
gh workflow run cutover-inngest.yml -f op=luks-cutover
```

Approve the environment gate when it appears. The job then: refuses or writes
`INNGEST_LUKS_CUTOVER=armed`, and polls Better Stack for a terminal flag for up to 900s. You do not
need to watch anything else — but if you want the host's own view:

```
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh \
  --since 20m --grep inngest-luks-cutover --limit 50
```

The flag walks `copying → copied → swapped → done`, and the FSM emits a row at each transition
(`reason=phase-frozen`, `phase-copy-start`, `phase-copy-verified`, `phase-swapped`, then
`cutover-complete`). Each row carries `reason`, `phase`, `k_freeze` and `e_freeze`.

**The dispatch is green only on `done`.** `rolled-back` and `aborted` both exit non-zero and both
name the reason field to read.

---

## 3. What each terminal state means

| Flag | What happened | Where the store is | What to do |
| --- | --- | --- | --- |
| `done` | Cutover complete, verified after the swap | **Encrypted volume** | §5 close-out |
| `rolled-back` | HISTORICAL (pre-2026-10-09 layout): the post-swap verification failed; the host reverse-copied and cleared the pointer. The plaintext volume no longer exists, so a fresh `rolled-back` row on this host is an incident (the on-host rollback refuses with `rollback-no-backstop`) | Not on a plaintext volume | Follow §5a; read `reason=` first |
| `aborted` | A guard refused. Before the swap, writers were resumed BEFORE the flag landed. With the pointer PRESENT it is a post-swap failure whose rollback refused (`rollback-no-backstop`): the swap stayed landed | Before the swap: wherever it was before you dispatched. With the pointer present: the **encrypted volume** | Read `reason=`; with the pointer present follow §5a, otherwise see below |
| `copied` (persisting) | The swap LANDED but its bookkeeping (envfile, fstab, durable pointer) did not finish — a SIGTERM, a Doppler failure on the pointer write, or a refusal inside it. NOT terminal: every 30s tick re-drives the bookkeeping (`reason=repair-forward`) | **Encrypted volume**, serving | Nothing, if the next row is `done`. If `copied` persists across ticks, read the refusal `reason=` beside it — that is the bookkeeping step that keeps failing |
| `aborted` with the pointer PRESENT | HISTORICAL: a ROLLBACK was interrupted (its `reason=` named the step: `rollback-no-backstop`, `t2-*`, `rollback-mapper-still-open`). The verb is retired (§5a), so a fresh row of this shape is an incident, not a rollback | **Encrypted volume**, serving | Do not look for a rollback dispatch: there is none. Read §5a, then §6 |

Refusal reasons, and what each one is telling you:

| `reason=` | Meaning |
| --- | --- |
| `luks-key-absent` / `redis-password-absent` / `volume-ids-unreadable` | The unit's own inputs did not arrive — a Doppler name is missing, or the first-boot stage did not write `/etc/default/inngest-luks-volumes` (as of #11080 the stage never writes that file on a host born from the current template, so on such a host this is the expected answer). Nothing was stopped. **After the host replace that carries #9786 this is the EXPECTED answer to any flagged run** (flag `armed`/`copying`/`copied`/`swapped`/`rollback`): the stage no longer writes the plaintext id the image-baked script reads, the cutover is complete, and at flag `done` the unit is a no-op. Such a refusal writes the terminal flag `aborted`, so do not dispatch a flagged run on a host in that state. |
| `pointer-already-set` | This host is already past the cutover. There is no verb to go back (§5a); nothing to do. |
| `canonical-not-plaintext` / `staging-not-mapper` / `staging-wrong-backing` / `canonical-mapper-open` | The pre-cutover topology is not what the FSM requires. The host is not in the state this dispatch acts on; read the probe row before doing anything. |
| `envfile-key-absent` | `/etc/default/inngest-luks` carries no passphrase, so the boot-reopen unit could not open the store on the next boot. Refused before anything stopped. |
| `t1-unreadable` | Redis could not be read before the freeze. Refused rather than treating "could not measure" as an empty store. |
| `mount-not-quiesced` | A process still holds a file under `/mnt/data` after the freeze. Something writes there that the freeze set does not name — that is a finding worth a line in the freeze set's comment. |
| `t2-listing-differs` / `t2-checksums-differ` / `t2-bytes-differ` / `t2-flip-latch-missing` / `t2-aof-structure` / `t2-unit-active` | The copy is not byte-identical, or a writer came back during the copy window. **Hard abort by design.** The plaintext store is untouched and serving. |
| `copy-dst-*` | The copy refused its own destination (not a mount, same as the source, empty or relative). A bug, not an operational condition — file it. |
| `swap-mount-source` / `swap-wrong-backing` | The swap did not produce the mount it intended; the plaintext store was put back and the writers resumed. |
| `unexpected-exit(...)` / `terminated` | The script died or was killed (a `TimeoutStartSec` kill emits `terminated`). Writers were resumed on the way out. |
| `flip-in-flight` | The flip FSM (`inngest-cutover-flip.service`) is mid-run. It owns the one authorized `FLUSHALL` and restarts the server, so the two must not overlap. Wait for its terminal row, then re-dispatch. |
| `unit-exit` with `service_result=timeout` | systemd killed the unit outright — the script never got to report. The store is wherever the last `phase-*` row says; read those before re-dispatching. |
| `not-root` | Emitted, but NOT through the abort path: the flag is left untouched, so the timer keeps polling. Unreachable under systemd (the unit runs as root). |

---

## 4. The freeze window costs scheduled ticks — close it out

**This is mandatory, not optional.** Inngest is stopped for the copy, and ticks due during that
window are **not backfilled** when it comes back. The window is short, but "short" is not "none", and
a cron that did not fire is invisible unless someone enumerates it.

**The two obvious verbs do not answer this on this host, and it is worth knowing why before you
reach for them.** `op=enumerate` posts to `/hooks/inngest-enumerate-reminders`, and that hook's
handler queries `127.0.0.1:8288` on **whichever host serves the webhook** — which is web-1, because
the dedicated host runs no listener (the measurement ADR-225 and `inngest-server.md` both record).
It would read the wrong machine. `op=verify` anchors its window on the **flip** FSM's transition row
and detects double-fires, which is not what a freeze produces.

So take the window from the LUKS FSM's own rows and re-arm directly:

```
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh \\
  --since 6h --grep inngest-luks-cutover --limit 200
```

The `phase-frozen` row is the freeze start and the `phase-swapped` row is the resume (the `done` row
is up to 120s later, after T3). Anything due inside that window is re-armed the way it was armed —
there is no backfill, and no dispatch that can synthesise one.

*[2026-09-27, #6939:]* before re-firing a **cron** tick from that window, follow
`inngest-server.md` § Bounded-outage note. "No backfill" is not safe to assume for crons: ADR-100's
2026-09-19 addendum measured the scheduler firing each missed tick once on resume, and re-firing a
drained tick double-fires the cron. That procedure's `routine_runs` check tells the two apart.

---

## 5. Close-out after `done`

1. **Confirm from the host's own telemetry**, not from the dispatch's exit code:

   ```
   doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh \
     --since 2h --grep SOLEUR_INNGEST_SERVER_PROBE --limit 200 \
     | jq -R -r 'fromjson? | .raw? | fromjson? | select(type == "object")
         | select(.host == "soleur-inngest" and .SYSLOG_IDENTIFIER == "inngest-server-probe")
         | .message | select(type == "string" and startswith("SOLEUR_INNGEST_SERVER_PROBE "))'
   ```

   Read only rows the probe itself emitted (`SYSLOG_IDENTIFIER=inngest-server-probe`). The inngest
   event log on the same host (`SYSLOG_IDENTIFIER=doppler`) quotes probe lines from GitHub issues about
   this work, and a quoted line can be the newest row the `--grep` returns (#8846).

   On the newest `host_role=dedicated` row, `data_mount_devid` must now be the **encrypted** volume's
   alias, `redis_active=active`, and `redis_keys` at least `k_freeze − e_freeze` (volatile keys may have
   expired; nothing else should have gone).

2. **Arm the wrong-volume alert.** It SHIPPED paused, because before the cutover the plaintext alias
   was the correct value and an armed rule would have paged continuously.

   **CORRECTED 2026-09-20 (#8296).** This step used to prescribe a Doppler write
   (`doppler secrets set INNGEST_LUKS_CUTOVER_COMPLETE … true`) followed by
   `gh workflow run apply-web-platform-infra.yml -f apply_target=main`. Both halves were wrong:
   `main` is not a value the workflow's `apply_target` choice accepts (the dispatch is refused), and
   the arming route is now the DECLARED DEFAULT — `var.inngest_luks_cutover_complete` defaults to
   `true` in `apps/web-platform/infra/variables.tf` since #8296, and the merge of that change is the
   apply that arms it (the two alert resources are in the push-triggered plan's `-target=`
   allowlist, and `variables.tf` is under the workflow's `paths:` trigger).

   **The Doppler secret is therefore an OVERRIDE, not the switch.** There is still no tfvars file in
   this root and no `-var-file` in any workflow except the pull_request plan's inert fixture (#13461); every variable reaches terraform through
   `doppler run --name-transformer tf-var`, so a secret named `INNGEST_LUKS_CUTOVER_COMPLETE` in
   `soleur/prd_terraform` silently wins over the declared default. (**#8209 / ADR-241:** that path
   is the PRE-cutover one. After the Tier-B cutover the loader is nested — an outer
   `soleur-infra-privileged` pass and an inner `prd_terraform` pass carrying `--preserve-env`, so
   the outer values win and a `prd_terraform` override no longer reaches a privileged run. Canonical
   form: [`infra-credential-tiers-8209.md`](./infra-credential-tiers-8209.md) §Local Terraform
   invocation.) Do not set one to arm. If one is
   set to `false` — for a sanctioned re-pause during a rollback to the plaintext backstop (retired, §5a) — the
   drift reconciler will report `logs-alert-paused` twice daily BY DESIGN (it resolves the declared
   default and cannot see the override); that report is the only record the override leaves.
   Re-read it before concluding anything from a plan:

   ```
   doppler secrets get INNGEST_LUKS_CUTOVER_COMPLETE -p soleur -c prd_terraform --plain
   ```

   If the merge apply halted on unrelated drift, re-run it as the ordinary manual rerun with a
   `reason` (that input is required):

   ```
   gh workflow run apply-web-platform-infra.yml -f apply_target=manual-rerun -f reason='arm inngest_luks_wrong_volume after #8296'
   ```

   The two alert resources are already in that plan's `-target=` allowlist. From then on, any probe
   row reporting `/mnt/data` on a volume that is not the encrypted one pages — that is the detector
   for "the store quietly went back to plaintext".

3. **Do the §4 close-out** if you have not already.

4. **Close out the trackers.** #8294 (staging observed) and #8295 (cutover measured) close
   themselves through the daily sweeper once their probes pass — check that they did, rather than
   assuming. #8296 (the encryption-posture ledger flip) is a human decision and does not close
   itself. #8285 is the backstop volume's retirement, expiring 2026-10-22.

   **Superseded 2026-09-21 (#8296), appended rather than edited:** the ledger flip has landed, and
   the sentence above about #8294/#8295 is historical. Neither closed through the sweeper: both were
   closed explicitly, and both follow-through directives were retired on 2026-09-21 (#8294's probe is
   deleted as obsolete; #8295's would have falsely reopened it once its 48h window passed the
   cutover). #8296 is closed explicitly (`gh issue close 8296`) once PR-2 has merged and its
   post-merge steps are read back, never by a sweeper. The one open step is now #8285: destroy
   `hcloud_volume.inngest_redis` by 2026-10-22.
   - **Retired 2026-10-12 (#9703 Stage 3b); the backstop was destroyed 2026-10-09 (#8285 PR B, §5b) and `op=luks-rollback` no longer exists:** the #8285 follow-through probe for
     the ledger-vs-device claim (the `inngest-luks-property-8296` script, its test and every registration) is
     deleted, and its directive was removed from #9703 (and the closed #8285) that day. A silent probe pipeline reads
     as healthy to the wrong-volume alert (`treat_as_zero`); `betteruptime_heartbeat.inngest_server_probe` (armed
     2026-10-12, #9703, arm record in `inngest-server.md` section "Arming the probe heartbeat (#9703)") now carries that
     case, with the twice-daily (06:00 and 18:00 UTC) `heartbeat-live-reconcile` `fed-but-paused` check as the net.
     **What was lost:** the probe's daily cross-read of the ledger claim against the probe row's `data_mount_src`
     (the `/dev/mapper/inngest-redis` mapper path). The wrong-volume alert keys on `data_mount_devid` only, so a
     right volume remounted without the dm-crypt mapper is no longer reported by anything automated. It never
     verified the LUKS cipher either (the ledger's `live_verification` stays `unavailable:`).
   - **After a sanctioned `op=luks-rollback`**, see §5a.

---

## 5a. `op=luks-rollback` is retired: what to do instead

`op=luks-rollback` (a Doppler write of `INNGEST_LUKS_CUTOVER=rollback`, then an on-host reverse copy onto the plaintext
volume) was removed from `cutover-inngest.yml` and `cutover-inngest.sh` by #8285 PR B. The plaintext volume
`hcloud_volume.inngest_redis` (Hetzner id 106261946) was wiped and destroyed on 2026-10-09 (§5b), so a reverse
copy has nowhere to land. The dated history of the verb stays in ADR-142.

**The live LUKS volume `hcloud_volume.inngest_redis_luks` (id 106903269) is now the only copy of the Inngest queue and run
state, and `INNGEST_REDIS_LUKS_KEY` in Doppler `soleur-inngest/prd` is the only opener the host reads; an independent
copy of the passphrase exists in Terraform state.** Losing the volume, or both copies of the passphrase, is data loss with
nothing to restore from. Protection for that (delete protection, edge pins, key-loss posture) was built by
#9879 (PR #9925, ADR-282, accepted 2026-10-15) and is described in §5c. It is a point-in-time flag that a holder of the
read/write Hetzner token can lift: re-read it per §5c before relying on it.

> **Correction 2026-12-22 (#14388):** the host also reads a cached copy of the passphrase, `/etc/default/inngest-luks` on its
> system disk, at every reboot. While that disk survives it is a third copy; a host replace destroys it. If the Doppler and the
> Terraform state copies are both lost, do **not** replace, reboot or stop the host: see "Both copies lost" in §5c.

**Signals that used to mean "the store went back to plaintext" are now incidents, not rollbacks.** The wrong-volume
alert (`logtail_exploration_alert.inngest_luks_wrong_volume`), a probe row whose `data_mount_src` is not
`/dev/mapper/inngest-redis` all mean the store is on a device the ledger does not claim. Nothing here can put it back on a plaintext volume. Treat each as a production incident
(`soleur:incident`): read the newest `host_role=dedicated` `SOLEUR_INNGEST_SERVER_PROBE` row first (§5 step 1's query).

**Signal -> route.** Read the newest `host_role=dedicated` probe row first, then pick the route; the host-replace route is a
production write and needs the operator's per-command go-ahead:

| Signal | What it means now | Route |
| --- | --- | --- |
| Host dark / probe silent, volume intact (ask the owner at once; the hold, its exceptions and the look-up are in "Before any replace, rehearse" in `inngest-server.md`; first read `GET /v1/servers/<id>` with the read-only token, §5b read-backs: the LUKS volume must still be attached, else stop and escalate) | Host or shipper failure, store not implicated | `gh workflow run apply-web-platform-infra.yml -f apply_target=inngest-host-replace -f confirm=REPLACE-INNGEST-HOST -f expected_inngest_server_id=<id the rehearsal printed> -f reason="<why>"` (typo-guard token and strict-SSL preflight, #12742; run the plan-only rehearsal first, without the id the dispatch is refused) (keeps the LUKS volume by omission), then `gh workflow run cutover-inngest.yml -f op=resume` (#7228) |
| `data_mount_src` is not `/dev/mapper/inngest-redis`, or the wrong-volume alert fires | The store is on a device the ledger does not claim | Incident (`soleur:incident`); do NOT replace the host until the probe row says which device is mounted |
| `op=luks-cutover` dispatched again | The verb no longer exists (deleted 2026-11-05, §5a-2): GitHub rejects the dispatch as an invalid `op` input. Before that it was refused on this host (durable pointer set, flag `done`, G1/G2) | Nothing to do |

**Recovery routes that exist:** the host-replace route is the first row of the table above (note #7228: **every**
replace strands the scheduler, whose one-dispatch recovery is `gh workflow run cutover-inngest.yml -f op=resume`).

- A volume that will not open: the key is in Doppler `soleur-inngest/prd` (`INNGEST_REDIS_LUKS_KEY`). There is no SSH
  route; an independent passphrase copy exists in Terraform state (§5c, Route B), otherwise stop and escalate rather than improvise.

**What 5a used to do and why it is gone.** It reverted the ledger row `hcloud_volume.inngest_redis_luks` to
`plaintext-exception`, answered the three `[2026-09-21 AMENDMENT (#8296)` cells of the Article 30 register, re-paused the
wrong-volume alert and amended the C4 model and ADR-142. All of that assumed a plaintext volume to revert to. With the
volume destroyed there is no plaintext exception to record, so none of those steps applies. This heading is kept
(`op=luks-rollback` in the title) so existing links to 5a still resolve.

---

## 5a-2. `op=luks-cutover` is retired: what to do instead (#9927 item 8, 2026-11-05)

`op=luks-cutover` (a Doppler write of `INNGEST_LUKS_CUTOVER=armed` with the arm token, then a poll of the on-host copy FSM through
Better Stack) was deleted from `cutover-inngest.yml` and `scripts/cutover-inngest.sh` as part of #9927 item 8, together with
`op=arm` and `op=reflush`. The cutover it drove ran once (2026-09-20) and `INNGEST_LUKS_CUTOVER` is `done` (read live on
2026-11-05, flag value only). Its dispatch had been inert since PR #10966 (merged 2026-10-26: the on-host trio no longer ships, and G1/G2
refused on a set pointer plus `done`), so nothing operational is lost; what changed is that there is no dispatchable surface and
no arm-token consumer for it any more. The dated history of the verb stays in ADR-142 and in §§1-5b above.

- **What stays in force:** §5c (sole-copy protection, key loss, total loss, deliberate unprotect, break-glass, revert) and the
  `op=resume` recovery for an inherited `done` after a host replace. `DOPPLER_TOKEN_INNGEST_ARM` is
  not revoked by this retirement. `op=rollback` and `op=resume` no longer use it
  (corrected 2026-12-23, #12158). #14722 removed it from config (2026-12-26); for whether it is
  live, see "Removal of the arm token" in `inngest-server.md`.
- **A second LUKS cutover** (for example onto a recreated volume) needs a reviewed re-introduction of the verb: a revert of the
  #9927 item 8 retirement PR, or a new reviewed design. Do not improvise a Doppler write of `INNGEST_LUKS_CUTOVER`; read the
  flag live first, and treat a non-terminal value as an in-flight FSM you must not race.
- **Signals:** a probe row or alert that used to point here for "dispatch `op=luks-cutover` again" is now an incident
  (`soleur:incident`), exactly as §5a says for the rollback signals. Read the newest `host_role=dedicated`
  `SOLEUR_INNGEST_SERVER_PROBE` row first (§5 step 1's query).

This heading is kept so that links to §5a-2 resolve; `op=luks-cutover` stays in the title because that is what a search for the
verb will find.

---

## 5b. Retiring the backstop (#8285): record of what was done

**Status: complete on 2026-10-09.** The plaintext backstop `hcloud_volume.inngest_redis` (Hetzner id **106261946**, ext4,
hel1, 10 GiB) was detached, zeroed and read back, and deleted. Hetzner answered `GET /v1/volumes/106261946 -> 404` at
2026-10-09T16:21:26Z. The dispatch that did it (`apply_target=inngest-backstop-retire`, a four-phase job, dispatched three times, each phase reviewer-gated) and
its gate library were deleted by #8285 PR B; the code is in git history at d7dee46bb0 (PR #9784). Ref #8285, Ref #6894.
The live store on `hcloud_volume.inngest_redis_luks` (id **106903269**) was never touched.

| Phase | Run | Result |
| --- | --- | --- |
| `detach` | <https://github.com/jikig-ai/soleur/actions/runs/37950928039> | success; volume 106261946 `server: null` |
| `wipe` | <https://github.com/jikig-ai/soleur/actions/runs/37955244979> | success; evidence row `result=wiped readback=zero sig_after=none`, then the throwaway server and attachment torn down in the same dispatch |
| `destroy` | <https://github.com/jikig-ai/soleur/actions/runs/37958051426> | success; `Apply complete! 0 added, 0 changed, 1 destroyed`; `server volumes == [106903269]` |

The evidence, how it was graded, its limits and the attestation are in `knowledge-base/legal/audits/inngest-aof-backstop-destruction-record.md`.
**The erasure is logical, guest-side and self-attested**: Hetzner records that a non-live server held the volume between an
attach and a detach, and the host reported the zero and read-back; nothing independent corroborates that the overwrite
happened, and no claim of physical or secure erasure is made.

### Read-backs after `destroy` (read-only; re-runnable)

```
doppler run -p soleur -c prd_terraform --only-secrets HCLOUD_TOKEN_READONLY --no-exit-on-missing-only-secrets -- sh -c '[ -n "$HCLOUD_TOKEN_READONLY" ] || { echo missing-token; exit 3; }; printf "header = \"Authorization: Bearer %s\"\n" "$HCLOUD_TOKEN_READONLY" | curl --disable --noproxy "*" -sS --config - --max-time 30 -o /dev/null -w "%{http_code}\n" https://api.hetzner.cloud/v1/volumes/106261946'   # expect 404
```

Expect `404`. `missing-token` (exit 3) means `HCLOUD_TOKEN_READONLY` is absent from `prd_terraform`: minting it is step
**O5** in `infra-credential-tiers-8209.md`, and the command never falls back to the read/write token. The token goes to
curl as a config on stdin, never on argv. The line is the runbook-6604 retired-volume GET with only the id changed, and
the drift suite pins it (row N3b of `plugins/soleur/test/sole-copy-drift-check.test.sh`). At retirement the host's
attached volumes read `[106903269]` (the `destroy` row above), and the next `host_role=dedicated` probe row still reported
`scsi-0HC_Volume_106903269` with `redis_active=active`. Any output other than `404` is a failure. A `404` alone cannot tell
a deleted volume from a token minted in another Hetzner project (as with `volume-gone` in section 5c), so it counts only
beside the section 5c read-back of 106903269 (step 3 of "Read-back") printing `protected` or `not-protected`: that read
answers 200 only to a token that reads this project. If it prints `volume-gone`, route on the section 5c table instead.

### Rules that stay in force

- After retirement the live LUKS volume is the only copy of the store and `INNGEST_REDIS_LUKS_KEY` in Doppler
  `soleur-inngest/prd` is, with the host's own cached copy (§5a, correction of 2026-12-22), the only opener the host reads; an independent copy of the passphrase exists in Terraform state
  (ADR-142 addendum 2026-10-08; protection is described in §5c and ADR-282 (accepted 2026-10-15)).
- The dead on-host `rollback)` arm in `inngest-luks-cutover.sh`, its FSM comments and fixtures, and the dead
  plaintext-resolver arm in `cloud-init-inngest.yml` leave at the next planned Inngest host replace (#9786).

---

## 5c. Sole-copy protection and key loss

**Status: accepted 2026-10-15 (#10018, ADR-282).** The read-back below returned protected on 2026-10-15 (evidence: ADR-282,
Addendum 2026-10-15). It is a point-in-time check of the delete-protection flag; re-run it after any merge that touches
`apps/web-platform/infra/inngest-redis-luks.tf` (`soleur:postmerge` Phase 5.7 does) and after a sanctioned lift (each step below
says what it expects).

**What is pinned, and what is not.** The volume, the passphrase pair and the two Doppler cascade parents carry
`prevent_destroy`; the volume also carries Hetzner delete protection. The attachment is deliberately NOT pinned, because
the sanctioned host replace replaces it. The pin set, the reasoning, the accepted residuals and the **canonical loss-mode
table (detection and recovery stance per mode)** are in
[ADR-282](../../architecture/decisions/ADR-282-sole-copy-luks-volume-protection-set.md); this section does not restate
them. Protection defends against mistaken deletes (a console click, a wrong id, a pasted recipe); it does not defend
against a holder of the read/write Hetzner token, which can lift it (until the next infra-path merge or `manual-rerun` re-protects).

### Read-back (read-only; run by `soleur:postmerge` Phase 5.7, re-runnable)

Order matters. The merge's own apply delivers the protection, so the read-back is only meaningful after that run ends.

1. **Derive the expected word from the merged HCL; never assume it.** `git fetch origin main`, then read the volume's
   `delete_protection` at the merge commit: `git show <merge-sha>:apps/web-platform/infra/inngest-redis-luks.tf` (the line
   inside `resource "hcloud_volume" "inngest_redis_luks"`). `true` expects `protected`; `false` expects `not-protected`. The
   sanctioned lift PR (break-glass step 1, deliberate unprotect step 1) expects `not-protected` and is NOT a failure. Compare
   and report a mismatch; nothing else follows from it.
2. **Find the merge run and wait for it.**
   `gh run list --workflow apply-web-platform-infra.yml --commit <merge-sha> --json databaseId,status,conclusion`.
   An empty list right after the merge is retried (every 30 seconds, up to 10 minutes), not read as "no run". Watch the run
   id under Monitor (`gh run watch <id>`; never background polling) with the bound and its reasoning stated once, in
   `soleur:postmerge` Phase 5.7 step 2 (`plugins/soleur/skills/postmerge/SKILL.md`). Conclusion `success` is read back. Any other
   conclusion (`cancelled`, `timed_out`, `startup_failure`, `skipped`, `failure`) and "no run within the bound" mean **not
   delivered or superseded**: read back anyway. A merge-SHA run can be `cancelled` by the shared concurrency group when a
   later merge supersedes it and still have delivered the update; the read-back is the arbiter, not the conclusion.
3. **Run the read-back** (read-only; the token goes to curl as a config on stdin; the output is one word):

```
doppler run -p soleur -c prd_terraform --only-secrets HCLOUD_TOKEN_READONLY --no-exit-on-missing-only-secrets -- sh -c '[ -n "$HCLOUD_TOKEN_READONLY" ] || { echo missing-token; exit 3; }; r=$(printf "header = \"Authorization: Bearer %s\"\n" "$HCLOUD_TOKEN_READONLY" | curl --disable --noproxy "*" -sS --config - --max-time 30 -w "\n%{http_code}" https://api.hetzner.cloud/v1/volumes/106903269) || { echo read-failed; exit 2; }; case "$(printf %s "$r" | tail -n 1)" in 200) w=$(printf %s "$r" | sed "\$d" | jq -r "if .volume.protection.delete == true then \"protected\" elif .volume.protection.delete == false then \"not-protected\" else \"read-failed\" end" 2>/dev/null);; 404) w=volume-gone;; *) w=read-failed;; esac; case "$w" in protected) echo protected;; not-protected) echo not-protected; exit 1;; volume-gone) echo volume-gone; exit 4;; *) echo read-failed; exit 2;; esac'
```

4. **Route on the word** (compare with the expected word from step 1):

| Word (exit) | Meaning | Action |
| --- | --- | --- |
| `protected` (0) | delete protection is on | The pass when `protected` was expected; a mismatch when `not-protected` was expected (the lift did not land): report it. |
| `not-protected` (1) | delete protection is off | The pass for a sanctioned lift. Otherwise a red status: recommend the `manual-rerun` dispatch in "Delivery route" (owner go-ahead), never run it unprompted. |
| `volume-gone` (4) | HTTP 404 on the volume | Either the volume no longer exists or `HCLOUD_TOKEN_READONLY` was minted in another Hetzner project: a 404 does not separate the two. First run the read-only server-name listing under `orphan_sweep_project_identity_unproven` ("Triage — the orphan sweeps") in `infra-credential-tiers-8209.md` and compare it with the production server names. Names that do not match mean a wrong-project token (re-mint it, step **O5**), not a loss. Names that match mean the volume is gone: incident (`soleur:incident`); follow "After a total loss". |
| `read-failed` (2) | an HTTP error other than 404 (a 401, say), a network error, a non-JSON body, or a body without the field | The read did not happen; it is not a lifted protection. Fix the read; never dispatch on its account. |
| `missing-token` (3) | `HCLOUD_TOKEN_READONLY` is absent from `prd_terraform` | Minting it is operator step **O5** in `infra-credential-tiers-8209.md` (console-minted, no API). The agent reports `missing-token` and files an issue; it does not fall back to `HCLOUD_TOKEN`. |
| no word printed | the read did not happen (`doppler` missing or unauthenticated, an error before the command ran) | Report it; never dispatch on its account. |

Any word other than the expected one is a red post-merge status.

The wrapper is single-quoted so the variable expands after Doppler sets it, not in the caller's shell. `--only-secrets`
injects only the read-only token, so the read/write `HCLOUD_TOKEN` in the same config never enters the process, and the
command stops rather than falling back to it. `--no-exit-on-missing-only-secrets` makes Doppler run the command when the
token is absent, so `missing-token` is reachable; without it Doppler exits before the command and no word is printed. This
asserts presence of the read-only token; its scope is not verified here. The token never reaches argv (a stdin curl config).
`--disable --noproxy "*"` come first, the same two flags as `scripts/lib/bearer-curl.sh`, so curl reads no `.curlrc` and honours no proxy
variable; `--max-time 30` bounds the request. There is no `-v` and no `set -x`. A JSON string `"true"` reads as
`read-failed`, not as `protected`. This read is a proxy for "Hetzner refuses a delete"; the refusal itself is not
exercised. The current form (`--disable --noproxy "*"` first and `--max-time 30`, #12616) was exercised on 2026-11-11
against a stubbed `doppler` and `curl`, with a fake token and no network. It covered protected, not-protected, HTTP 401,
HTTP 404, network failure, non-JSON, a missing field, a missing token, an empty token and a failing `doppler` (no word).
The one run against the real API, on 2026-10-15 (`protected`, exit 0; ADR-282, Addendum 2026-10-15), was of the earlier
form without those three flags. The current form has not been run against the real API.

**No drift check by log search.** The scheduled drift workflow does not print its plan to the job log (the plan goes to a
file and, when drift is found, to the body or a comment of the open `infra-drift` issue, titled `infra: drift detected in
<stack>`), so a log search would pass vacuously. Drift plans surface as comments on that issue; the read-back is the arbiter. The drift workflow's `sole-copy-protection-check` job (#9927 item 9) is the recurring distinct signal: it compares the live protection flag with the Terraform declaration and files its own issue titled `infra: Inngest store volume delete protection differs from Terraform (...)` when they differ (a sanctioned lift is quiet by design; see ADR-282, Addendum 2026-10-16).

### Delivery route and ordering

- **Merge-apply first, replace second.** The per-merge apply delivers the update. Until it lands, an `inngest-host`
  or `inngest-host-replace` dispatch aborts with `reason=luks_volume_touched`: that is the intended fail-closed behaviour,
  not a defect, and it is not widened. Do not replace the host in that window; land the apply, read back, then replace.
- **If the apply was skipped, failed, cancelled or never ran**, the only delivery route is a `manual-rerun` dispatch of the
  same per-merge job. It is the ungated per-merge apply (no reviewer gate) and it applies the **whole per-merge plan**, not
  only the protection. The agent therefore reports and names the exact command, and waits for the owner's explicit
  per-command go-ahead naming it; a menu answer is not one (`hr-menu-option-ack-not-prod-write-auth`):
  `gh workflow run apply-web-platform-infra.yml --ref main -f apply_target=manual-rerun -f reason='deliver sole-copy protection'`
  (`reason` is a required input). The `inngest-host` dispatch is not a delivery route (its shape gate refuses an update on
  the volume).
- **After any dispatch**, note the newest run id before dispatching, then get the new one with
  `gh run list --workflow apply-web-platform-infra.yml --event workflow_dispatch --limit 1 --json databaseId,status`
  (an empty or unchanged id is stale: retry). Watch it under Monitor (`gh run watch <id>`), bounded as `soleur:postmerge` Phase 5.7 step 2 states,
  then run the read-back. Outcomes: `success` is read back; `cancelled`, `timed_out`, `startup_failure`, `skipped` or no
  run within the bound is **not delivered or superseded**: read back anyway, and if the read says `not-protected`,
  recommend the dispatch again (owner go-ahead).
- **If the per-merge job is wedged by another halt** (`destroy_count`, `host_creates`, the rotation HALT, an apply error),
  both host-replace gates abort and `manual-rerun` runs the same wedged job, so it does not help. The reviewed two-step
  route in "Break-glass" works only if the lift PR also removes the cause of the halt in the same change and does not
  carry `[skip-web-platform-apply]` (a skipped merge applies nothing, so step 1 would never land). If the lift PR cannot
  remove the cause, there is **no route**: the owner resolves the halt first.
- **Never an untargeted apply.** The live host's `user_data` is stale until #9786, so a full-root plan shows a pending
  server replace, and an untargeted apply would replace the server and its attachment with no gate running. Every plan and
  apply for this store is targeted and goes through CI.
- **This overrides the drift issue's generic text.** The scheduled drift filer tells a reader that intentional drift
  means applying locally to update state. For the sole-copy addresses that is wrong: never apply locally, never untargeted,
  and there is no SSH step anywhere on this path (`hr-no-ssh-fallback-in-runbooks`). A drift reason at a sole-copy address
  is read from the plan text for that address and resolved through a reviewed change or the `manual-rerun` route.
- The drift workflow's issue bodies print no `DELETE` recipe (removed by #9927 item 8c). Any reclaim of a rehearsal
  survivor is a separately authorized call and must never be pointed at this volume or its Doppler secret.

### Per-loss-mode owner and procedure

The detection and recovery stance of each mode is in the ADR table. The owner of every mode below is the repository owner
(the founder, who is also the sole CODEOWNER); there is no second on-call. The passphrase has TWO independent copies (the
Doppler secret and the Terraform state value `random_password.inngest_redis_luks.result`); its writers are the arm token,
`DOPPLER_TOKEN_TF` and the host boot token `inngest-boot`. **Superseded 2026-12-22 (#14388), as to "TWO independent copies" and "the host boot token `inngest-boot`":** the running host's system disk holds a
third copy until the host is replaced, and `inngest-boot` has been read-only since 2026-11-11; the current writers are in the
encryption-posture ledger row `hcloud_volume.inngest_redis_luks`. **Superseded 2026-12-26 (#12158), as to the arm token as a
writer:** #14722 removed it from config; for whether it is live, see "Removal of the arm token" in `inngest-server.md`.

| Mode (ADR table row) | Procedure |
| --- | --- |
| Doppler secret deleted | Stop. Deliver a `manual-rerun` of the per-merge apply, with the owner's per-command go-ahead naming it (it applies the whole per-merge plan; "Delivery route") (the create of the Doppler copy alone is legal there and restores the value held in state). Confirm the next drift run shows no pending change at `doppler_secret.inngest_redis_luks_key`. The restored value is the state value, not proven to open the volume: "Before any host replace", at the end of Route B, applies here too. **Added 2026-12-26 (#14722):** while either arm-token item is out of config but not yet destroyed, every `manual-rerun` stops at the destroy guard; use Route B then (state: "Removal of the arm token" in `inngest-server.md`). **Superseded 2026-12-27 (#14793):** both items are destroyed and their `-target` lines are gone; this stop applies only while a PR has put those lines back and the destroy is pending. |
| Doppler secret overwritten | Stop; do not dispatch any apply (a repair is a secret update with `random_password` a no-op, and the per-merge HALT blocks an update of the pair unattended, correctly). Route A: restore the previous value from Doppler version history (plan tier and rollback scope not measured, #9927; never print values or diffs). **Superseded 2026-10-20 (#9927), as to "plan tier and rollback scope not measured":** Route A is **unverified; treat it as unavailable and plan on Route B**. Recorded 2026-10-20: the plan tier is not measurable from the CLI (no plan field); the `soleur-inngest/prd` config log holds 68 entries back to 2026-07-23 (89 days old), which a 3-day activity-log window (documented for the free Developer plan) could not hold; a rollback restores one log entry (a secret add, update or delete), not a whole config (documented, never run); an owner who still chooses Route A reads the entry's age first (it must be inside the 7-day repair horizon stated in the ADR-282 2026-10-22 addendum) and never prints the diff. Route B, when history is unavailable: the Terraform state value is the second, independent copy, so this is NOT total loss; the owner writes it back (below). If the state copy is gone too, follow "Both copies lost" below. **While the Doppler value stays overwritten, every infra-path merge's per-merge apply plans an update of the Doppler copy and halts on the rotation HALT: merge infra PRs with `[skip-web-platform-apply]` until the key is repaired.** |
| Terraform state entry lost | Stop; do not apply. The per-merge HALT blocks a create of `random_password.inngest_redis_luks` (alone or with the Doppler copy); a create of the Doppler copy alone stays legal. **This halt wedges every merge's per-merge apply, so all infra delivery stops, not only the inngest store, until the owner repairs state** (an `import {}` block is not a route that plans as a no-op: it plans the same replacement); until then merging needs `[skip-web-platform-apply]` and applies nothing. Rehearsed offline by `inngest-redis-luks-import-rehearsal.test.sh`: verified on local state with a synthetic value; not run against R2-backed state. Follow "State-loss recovery: owner procedure" directly below the table; result and limits: the ADR-282 addendum of 2026-10-19. The repository owner decides the repair; no agent applies it. |
| Both copies lost | **Added 2026-12-22 (#14388):** stop; dispatch no host replace, and do not reboot or stop the host. The store stays readable while the running host keeps the volume open, whatever the probe says, and that host's system disk may hold the last copy of the passphrase: a `SOLEUR_INNGEST_LUKS_KEY_PROBE` row from the current host with `verdict=ok` says the cached key still opens the volume. A missing, stale or `indeterminate` row says nothing either way. No route to read the key off the host is built or rehearsed; escalate to the owner. It is total loss only once the volume is closed and no copy opens it: then follow "After a total loss" below. |
| LUKS header corrupted | No recovery; the host fails to open the volume. While the running host still holds the volume open the store may still be readable: do not replace, reboot or stop the host; escalate to the owner. Incident (`soleur:incident`); follow "After a total loss" if the data is unreadable. Detection lags to the first Redis failure until the owner delivers the probe-carrying bundle (the probe is merged in #11260 and inert on the host until then, #11266); once delivered, the key-continuity probe (daily while healthy, hourly while not `ok`) pages on a header or keyslot that no longer opens with the held key (see "Key-continuity probe (#9927 item 2)" below; ADR-282 Addendum 2026-10-26 for the limits). |
| Volume deleted despite protection, or project loss | No recovery. Incident; follow "After a total loss". |

**State-loss recovery: owner procedure (owner-run; added 2026-10-19, #9927 item 5; verified on local state with a synthetic value, terraform 1.9.8 and 1.10.5; not run against R2-backed state, and the credential wrapper in step 1 was not exercised).**
The value is a 40-character alphanumeric string. `terraform import` echoes it, a plan can print it, and every state file holds it, so every step is owner-local: in the owner's terminal, never through an agent, a `!` prefix, CI or a recorded session. Run from the repository root. Run steps 1 to 7 in one subshell (`( ... )`) or restore your `umask` in step 7, because `umask 077` otherwise stays in your shell.

1. Prepare.
   - Pause infra merges (`[skip-web-platform-apply]`), because R2 has no lock. Wait until no run is queued or in progress for any workflow that shares the state, because a merge pause does not stop a run already started: `for w in apply-web-platform-infra.yml apply-deploy-pipeline-fix.yml registry-host-replace-dispatch.yml inngest-provision-rehearsal.yml scheduled-terraform-drift.yml; do for s in queued in_progress; do gh run list --workflow "$w" --status "$s"; done; done` must print nothing. (The first four share the `terraform-apply-web-platform-host` concurrency group; the drift run reads the same state.)
   - Match the CI terraform: `terraform version` must print the version CI pins (`TERRAFORM_VERSION` in `.github/workflows/apply-web-platform-infra.yml`, 1.10.5 as read on 2026-10-19). A state written by a newer terraform is refused by an older one, and the rehearsal suite passed on 1.9.8 (local) and on 1.10.5 (CI, 2026-10-19).
   - Credentials: define the per-merge job's wrapper, `tf() { doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- terraform -chdir=apps/web-platform/infra "$@"; }`, and pass the same `-var` flags its `terraform plan` step passes (`ssh_key_path` and the others it names). Every `terraform` command below goes through `tf`. Then `tf init -input=false -lockfile=readonly`. **The wrapper feeds the S3 backend from ambient `AWS_*` only** — the tf-var transformer renames the injected `prd_terraform` pair to `TF_VAR_aws_*`, so the backend reads whatever `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY` the shell already holds. That ambient pair must be the Tier-B read/write pair (`export AWS_*` from `TF_STATE_AWS_*` in `soleur-infra-privileged/prd`, per `infra-credential-tiers-8209.md` §Local Terraform invocation) **for every backend operation (`init`, `plan`, `state pull`, `import`, `state push`) against `soleur-terraform-state` — after `#14331` O3, `prd_terraform`'s Tier-A `AWS_*` pair reads only `soleur-terraform-state-pr-readable` and 403s on `soleur-terraform-state`.** Route B below uses `TF_STATE_AWS_*` from `soleur-infra-privileged/prd` via `--no-fallback --only-secrets`.
   - Work in a private directory on tmpfs, so no copy of the value reaches disk (`shred` means nothing on SSD or copy-on-write storage, and tmpfs is not swapped unless swap is enabled; check `swapon --show` is empty): `umask 077; SD=$(mktemp -d "${XDG_RUNTIME_DIR:-/dev/shm}/inngest-state.XXXXXXXX")`, and confirm `findmnt -no FSTYPE -T "$SD"` prints `tmpfs`.
   - Back up the current state, which does not yet hold the passphrase entry but holds every other secret: `tf state pull > "$SD/backup.json"`. It is for inspection; do not push it back.
2. Read the value without echo into an UNEXPORTED variable from the surviving Doppler copy: `v=$(doppler secrets get INNGEST_REDIS_LUKS_KEY -p soleur-inngest -c prd --plain)`, and stop unless `[[ "$v" =~ ^[A-Za-z0-9]{40}$ ]]`. If the Doppler copy is also lost, this is "Both copies lost", not this procedure. The later digest comparison is circular (the value came from that copy): it checks import integrity only, so no step here checks that the value opens the LUKS header.
3. Import, with a single-command prefix assignment and the flags INSIDE the variable: `unset TF_LOG TF_LOG_CORE TF_LOG_PROVIDER TF_LOG_PATH; TF_CLI_ARGS_import="-input=false random_password.inngest_redis_luks $v" tf import > "$SD/import.out" 2>&1; echo "import rc=$?"`. Never `export v`, and avoid `env VAR=value terraform` (the value sits on a command line until exec replaces it). The capture file contains the value: never read it, and use only the printed status. If the status is not `0`, stop: nothing was written, and the entry is still lost.
4. The state is now imported but not edited, a LIVE RED state once it is in R2: every per-merge apply and drift run is expected to fail on `prevent_destroy` until step 5 is pushed (inferred from the rehearsal; the real workflows were not run). Do steps 4 to 6 in one sitting. Compare digests without printing either value: `tf state pull | jq -j '.resources[] | select(.type == "random_password" and .name == "inngest_redis_luks" and .module == null) | .instances[0].attributes.result' | sha256sum` must equal `printf %s "$v" | sha256sum`. On a mismatch, run `tf state rm random_password.inngest_redis_luks` and stop (back to the lost-entry state; the per-merge halt stays in force). A wrong-length value would also show as a `length` change in a plan (the provider sets `length` from the id).
5. Repair: pull a fresh copy, set `special = false` on exactly one instance with serial plus one, push. Never `-force`:

   ```
   tf state pull > "$SD/cur.json" \
     && [ "$(jq '[.resources[] | select(.type == "random_password" and .name == "inngest_redis_luks" and .module == null)] | length' "$SD/cur.json")" = 1 ] \
     && jq '.serial += 1 | (.resources[] | select(.type == "random_password" and .name == "inngest_redis_luks" and .module == null) | .instances[0].attributes.special) = false' "$SD/cur.json" > "$SD/fixed.json" \
     && tf state push "$SD/fixed.json"
   ```

   If the push is refused, another writer moved the state: discard `fixed.json`, pull again and redo from the pull. Never hand-edit a serial onto a stale document (the push only compares serials, so a stale document with a higher serial would silently overwrite a concurrent writer). If the chain stops for any other reason, run `tf state rm random_password.inngest_redis_luks` and stop.
6. Verify with a targeted plan whose output goes to a file, and read only the exit status: `tf plan -input=false -detailed-exitcode -target=random_password.inngest_redis_luks -target=doppler_secret.inngest_redis_luks_key > "$SD/plan.out" 2>&1; echo "plan rc=$?"`.
   - `0` is "No changes" for those two addresses (a full-root plan can legitimately show other changes, including the backlog of merges made with `[skip-web-platform-apply]`).
   - `1` is an error (credentials, variables, init), not a diff: fix the environment and re-run the plan; do not undo the repair.
   - `2` is a diff: do not apply. Run `tf state rm random_password.inngest_redis_luks` and stop.
   - Do not print `plan.out`: a diff at the Doppler copy would carry plaintext.
7. Clean up: remove `$SD` (it holds the backup, the pulled and edited state, the import output and the plan output), `unset v`, and the local files terraform may have left in `apps/web-platform/infra/` and the repository root: `rm -f apps/web-platform/infra/terraform.tfstate* apps/web-platform/infra/crash.log terraform.tfstate* crash.log` (timestamped `.backup` files are not git-ignored and hold plaintext). Resume merging only after reading the first post-repair per-merge plan, which carries the backlog of `[skip-web-platform-apply]` merges.

Not covered by this recipe: whole-state loss (a lost state object plans creates for everything); loss of BOTH pair members (the Doppler copy would then plan as a create, and whether to import it or accept a same-value create is unverified); R2-backed state (the `tf state` commands against the remote backend, and `state rm` there, were not run).

**Route B: write the state value back to the Doppler secret (owner-run; per-command go-ahead; NOT executed or rehearsed).**
Get the owner's explicit go-ahead for each command (a menu answer is not one). The value travels only through a pipe and a
shell variable inside a subshell: never printed, never on argv, never in a file, and the write only runs when the state
read produced exactly one 40-character alphanumeric value (the passphrase is `length = 40, special = false`).

Preconditions, before the write:

- **Which side is right is not known from drift.** An "update planned" at the Doppler copy says only that Doppler differs
  from state. An owner-run `luksChangeKey` with Doppler updated and state stale would make the STATE value the wrong one.
  If anything suggests a deliberate re-key, stop.
- Read the Doppler audit metadata for who and when, without values: `doppler configs logs -p soleur-inngest -c prd -n 10`
  (never `doppler configs logs get`, which carries plaintext).
- Record a non-secret fingerprint of the current value in the incident notes:
  `printf %s "$(doppler secrets get INNGEST_REDIS_LUKS_KEY -p soleur-inngest -c prd --plain)" | sha256sum | cut -c1-8`.
- **The write is irreversible without Doppler history.** Do not stash the old value under a second secret name in
  `soleur-inngest/prd`: the host's boot isolation self-check there is an exact set, so an extra name boot-bricks the next
  re-provision.

Credentials. The state read loads only the Tier-B R2 state pair from `soleur-infra-privileged/prd` through
`--no-fallback --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY` and maps them to
`AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY` inside the subshell (so other Tier-B secrets such as the Hetzner token are
not injected; after `#14331` O3, `prd_terraform`'s `AWS_*` pair reads only `soleur-terraform-state-pr-readable`). The
write uses the owner's own Doppler login, which must reach both `soleur-infra-privileged/prd` and `soleur-inngest/prd`.
The block unsets `DOPPLER_TOKEN`: an exported token for the wrong project would break the first `doppler run`. Run from
the repository root:

```bash
( set -o pipefail; unset DOPPLER_TOKEN
  v=$(doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY -- sh -c 'export AWS_ACCESS_KEY_ID="${TF_STATE_AWS_ACCESS_KEY_ID:?}" AWS_SECRET_ACCESS_KEY="${TF_STATE_AWS_SECRET_ACCESS_KEY:?}"; unset TF_STATE_AWS_ACCESS_KEY_ID TF_STATE_AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_PROFILE AWS_DEFAULT_PROFILE; terraform -chdir=apps/web-platform/infra init -input=false -lockfile=readonly >/dev/null && terraform -chdir=apps/web-platform/infra state pull' | jq -er '[.resources[] | select(.mode == "managed" and .type == "random_password" and .name == "inngest_redis_luks" and .module == null) | .instances[0].attributes.result] | if length == 1 and (.[0] | type == "string" and test("^[A-Za-z0-9]{40}$")) then .[0] else error("no unique 40-char value") end') \
  && printf %s "$v" | doppler secrets set INNGEST_REDIS_LUKS_KEY -p soleur-inngest -c prd --silent \
  && [ "$(printf %s "$(doppler secrets get INNGEST_REDIS_LUKS_KEY -p soleur-inngest -c prd --plain)" | sha256sum)" = "$(printf %s "$v" | sha256sum)" ] \
  && echo written-and-verified || echo NOT-VERIFIED
  unset v )
```

`written-and-verified` means the value read back from Doppler has the same sha256 as the state value (compared without
printing either). `NOT-VERIFIED` means nothing was written or the compare failed; the old value is untouched unless the
write itself ran. The filter and the pipeline were run offline against synthetic state and stub `doppler` and `terraform`
(prior to the `#14331` Tier-B wrapper swap: a good value is written and verified; a null or absent `result`, empty or non-JSON state, a wrong length, a non-alphanumeric
value, a duplicate resource, a module-only resource, an empty instance list, a failing `terraform init` or `state pull`, and
a failing write all end `NOT-VERIFIED` with the store unchanged). It was not run against the real backend or the real
Doppler CLI. After the write, dispatch nothing: the next drift plan should show no change at
`doppler_secret.inngest_redis_luks_key`.

**Before any host replace after a restore from state** (Route B, or the "Doppler secret deleted" row): stop and escalate to
the owner. The restored value is not proven to open the volume. A reboot reads the copy cached on the host's own disk;
only the first boot of a replaced host reads Doppler. If the state value was the wrong one, both remote copies are now
wrong, and a replace destroys the last working copy. No route that compares the restored value with the host's copy is
built. Two things look like that proof and are not: a clean drift plan compares Doppler with state, which the restore has
just made equal, and a probe row with `verdict=ok` tests only the host's own copy. Do not read the key off the host. If
the old host and its disk are already gone, there is no copy left to protect and this stop does not apply. Record the stop
where a later reader meets it: open an issue titled "Inngest host replace on hold: key restored from state", and close it only
on the owner's decision.

### After a total loss: who tells affected users

The repository owner is the incident owner and sends the user notice as a product notice, using `soleur:incident` to
scaffold the report. **No per-user list is kept app-side**: `schedule-reminder` persists nothing app-side (ADR-282, "What
losing the store costs"). Whether any surviving record identifies whose reminders or runs were in the store is **NOT
established** (partial, see the C1 paragraph below); do not tell anyone "no record survives" or "nothing identifies them". The
default is to treat **all active users** as potentially affected, and that default is a floor, not a ceiling: the event-class table
below lists who it does not cover. Do not state a narrower set.
**Superseded 2026-10-22 (#9927 C1), as to "Whether a surviving source exists ... is open and tracked in #9927":** measured,
evidence class **partial**. A candidate source exists: the Inngest Postgres half is a dedicated Supabase project with 14
tables and estimated ~937k `history`, ~182k `events` and ~1.6M `spans` rows (estimates: they support present, never
absent), and a column capable of holding a user reference (`events.event_user`, by name). That column is Inngest's top-level user field and
this repo's own senders do not set it (they put the founder id inside the event `data`), so neither a non-null count nor an empty
result there can define or bound the affected set. The number of non-null rows was NOT measured and the oldest row was NOT
measured. The default stays in force: treat all active users as potentially
affected, and do not state a narrower set. Narrowing would need an incident-time row-level reconstruction, which was not
tested and is separate processing needing its own owner decision. The ciphertext backup (1b) stays parked, and no second
copy of identifying payloads may be created before an Art. 17 retention and erasure design exists (#10848). No row,
identifier, email, payload, event body or per-user count was selected, printed, logged or stored. Whether any surviving
record identifies WHICH users had armed reminders or in-flight jobs was NOT established. Measured on 2026-10-22 by
three catalog-metadata queries (identity, columns, estimates) through the dedicated read-only Management API endpoint against project
`pigsfuxruiopinouvjwy`; the probe script was removed from the PR once the finding was recorded, so the method lives in the record
(`knowledge-base/project/specs/archive/20261022-221258-feat-one-shot-9927-inngest-luks-items-6-8b-c1/measurements.md`) and in git history, and a "round 2"
would re-add it in its own PR with its own suite (owner-gated).
**Superseded 2026-10-20 (#9927), as to "the default is all active users":** the default stays, but it is not complete. The
code read below shows two groups it does not cover: **users who are not currently active** (a founder with a connected GitHub
installation or an unpaid invoice may be past due or churned yet still have a lost draft card), and **people who are not users
at all** (the sender of an inbound email whose triage event was in flight). The loss horizon is the whole life of the store,
because no copy exists off the volume; in practice the harm is work that was queued or in flight at the moment of loss.
Before sending, assess with counsel whether the loss of availability of personal data held in the store is a
personal-data breach (Art. 4(12), 33 and 34; total loss of availability is not necessarily one, so the step is to assess).
If any limb is a personal-data breach, the 72-hour clock of Art. 33 runs from awareness. The breach register is
`knowledge-base/legal/breach-register.md`. The claim that armed reminders can be re-armed from Postgres is **unconfirmed**
(the enumeration script reads the live store, and the route that arms a reminder persists nothing app-side). With an
empty store, the app's behaviour is that functions re-register and new reminders arm normally; do not tell users their
reminders will be restored. **Restoring an empty store has no automated route:** the recut dispatch is retired (#8285), the
per-merge create HALT refuses a new passphrase, and the inngest-host shape gate refuses the volume and passphrase pair, so
the owner designs the restoration in a reviewed change (#9927). The ready notice text lives in [`inngest-store-total-loss-user-notice.md`](./inngest-store-total-loss-user-notice.md); the constraints in this section bind it (#10664).

#### Which Inngest events carry a user reference (code read, 2026-10-20, #9927 item C1)

Read from the repository only (no production access): the senders, the handlers and the payload FIELD NAMES, never values.
This table is the code-side half of the C1 finding; the measured half is the C1 paragraph above (the Superseded 2026-10-22 block). A `bot-fix/*` name is a GitHub
label, not an Inngest event, and no `vendor/*` event exists (the only vendor-related event is
`cron/content-vendor-drift.manual-trigger`).

| Event family | User reference in the payload | User-visible harm if an armed or in-flight instance is lost | Covered by "all active users"? |
| --- | --- | --- | --- |
| `reminder.scheduled` (`app/api/internal/schedule-reminder`, handler `eventScheduledReminder`) | none (`reminder_id`, `fire_at`, a platform actor, `action`); the `action` can hold operator or agent free text | a scheduled operator comment or registered check never fires | not applicable (operator work) |
| GitHub action-class events: `engineering.pr_review_pending`, `engineering.ci_failed`, `triage.p0p1_issue` (`app/api/webhooks/github-customer`, handler `githubOnEvent`; updated 2026-12-25, Ref `#14420` / ADR-350 — conditioned on merge, void if unmerged: `security.cve_alert` retired from the 2026-10-20 baseline and ingress cut over from `app/api/webhooks/github`) | `founderId`, `installationId`, `deliveryId`; a redacted copy of the webhook body (titles, author logins) | the founder's draft card for that PR, CI failure, or P0/P1 issue is never created; the webhook dedup row is already claimed, so GitHub does not redeliver | yes if the founder is active; no if inactive |
| `platform/workspace.reconcile.requested` | `installationId`, `deliveryId`, repository slug (no user id since schema v3) | a workspace is not synced to its default branch until the next push | partly (identified by installation and repository, not user) |
| `finance.payment_failed` (`app/api/webhooks/stripe`, handler `cfoOnPaymentFailed`) | `founderId`, `customerEmailHash`, `invoiceId` | the founder's payment-failure draft card is never created | yes if active; a past-due founder may not be |
| `agent.spawn.requested` (`app/api/dashboard/today/[id]/send`, handler `agentOnSpawnRequested`) | `founderId`, `messageId`, `actionSendId`, `actionClass`, `sourceRef` | an event lost AFTER Inngest accepted it is never redelivered, so an approved action is never executed and no acknowledgement is posted; an enqueue that was never accepted is replayed by the founder's re-click for 23 hours (#10543) | yes if active |
| `agent.spawn.orphaned` (internal) | the whole original envelope, so `founderId` and `actionSendId` | the failed spawn is never settled and its `action_sends` row stays unfinished | yes if active |
| `email/inbound.received` (`app/api/webhooks/resend-inbound`, handler `email-on-received`) | the sender address, the recipient inbox addresses, provider message ids, a subject | an inbound email is never triaged, including a possible statutory request (a data-subject request); its clock still runs | **no**: the person harmed is an external correspondent, not a user |
| `cron/<name>.manual-trigger` (57 names; `server/routines/run-routine.ts`, `app/api/internal/trigger-cron`) | `actor_id`, `delegating_principal`, `actor_class`, run ids | an operator-requested one-off run is lost; the scheduled run still happens | yes (an operator or user requested it) |
| `oneshot/*.fire`, `cron/action-required-sla.process-issue`, `ship-merge.manual-trigger`, `cf-token-expiry-check.manual-trigger` | none | an operator check or a daily nudge for one issue is skipped | not applicable |

Only `reminder.scheduled` has a re-arm path (`apps/web-platform/infra/inngest-rearm-reminders.sh`). The event store keeps payloads with no automatic
deletion, per a source comment in the GitHub webhook route (not independently verified): the redacted GitHub body and the inbound
email addresses sit in the Postgres history. That is why this section never asks anyone to copy the store, and why the ciphertext
backup (item 1b of #9927) stays parked until an Art. 17 retention and erasure design exists.

**The one group the "all active users" default never reaches, and a step for it.** An inbound email that was in flight when the store
was lost (`email/inbound.received`) harms its external sender, and a statutory request among them keeps its clock running. After a
loss the owner lists the inbound mail received since the last known-good triage from the mail provider's side (counts only; no address
goes into a committed file), triages it by hand, and records the clock in the incident report. Nothing in the user notice covers this group.

### Key-continuity probe (#9927 item 2)

Once delivered (merged in #11260, inert on the host until the owner promotes the bundle, #11266), a read-only probe on the dedicated Inngest host (daily while healthy, hourly while not `ok`) asks cryptsetup whether the key the host holds still opens the LUKS2 header of the volume behind `/mnt/data`. It is a bounded function (`luks_key_probe_tick`) inside `apps/web-platform/infra/inngest-cutover-flip.sh`, so it ships through the signed config bundle ([ADR-135](../../architecture/decisions/ADR-135-pull-based-signed-config-refresh-for-dedicated-inngest-host.md), [`inngest-config-refresh.md`](./inngest-config-refresh.md)) with no `user_data` change and no host replace. The decision, isolation rules and accepted residuals are in the ADR-282 addendum of 2026-10-26; this section does not restate them. A page means the key no longer opens the volume; header backup is the open, legal-gated item (#9927 item 1), and no recovery exists if the header is lost. Every read below needs no host login (`hr-no-ssh-fallback-in-runbooks`).

**The row.** One plain-text line, `SOLEUR_INNGEST_LUKS_KEY_PROBE verdict=<v> rc=<n> at=<literal>`, emitted twice: under SYSLOG_IDENTIFIER `inngest-cutover-flip` (shipped by Vector) and through the curl-direct phone-home (whose message starts with the marker, then `stage=luks-key-probe`, then the detail). It never carries the key, a UUID, a device id, a hash or stderr. Cadence: the first 30-second tick after delivery (no stamp), then every 24 hours after an `ok`, every hour after any other token.

| Token | Meaning | Pages |
| --- | --- | --- |
| `ok` (`rc=0`) | The key held at `/etc/default/inngest-luks` unlocked a keyslot of the header at probe time. | no |
| `fail_passphrase` (`rc=2`, from the `kdf` step) | cryptsetup read the header and no keyslot accepts the held key. | yes |
| `fail_header` (from the `uuid` step) | The device is not readable as LUKS: `luksUUID` and `isLuks` both exited 1 (two independent reads must agree). | yes |
| `fail_key_absent` (`at=key`) | The key file is missing, or has no non-empty `INNGEST_REDIS_LUKS_KEY=` line: the next reboot cannot reopen the store. A key file that exists but cannot be read (a read fault) is `indeterminate at=key`, not this. | yes |
| `indeterminate` | The probe could not measure. The `at=` literal names the step: `key` (the key-file check timed out, could not run or hit a read fault, or an upstream stage of the key pipeline failed so cryptsetup was fed a short key), `died` (the previous run never finished: an OOM kill, a unit stop or an abort, or its final stamp write failed; reported once, and that tick runs no probe, so the next attempt is an hour later; a repeating `died` is a measurement fault to fix and nothing pages on it until the dead-man ships), `mount` (not on a `/dev/mapper/` source), `status` (`cryptsetup status` unusable), `uuid` (a non-1 exit, a timeout or a missing tool), `mem` (not enough free memory for the keyslot's KDF), `shield` (the OOM shield write was refused), `kdf` (a timeout or an exit other than 0 or 2). It is never a verdict about the key. | never on its own |

The KDF bound is 30 s (measured 4.5-5 s on a loaded 16-core box; a wrong key tries every keyslot, 9-12 s with two). `rc=124` is `indeterminate at=kdf`, which never pages. More than about 6 keyslots at about 5 s each can exceed the bound and mask a wrong key as `indeterminate`; the first real `indeterminate at=kdf` row on the host is the signal to revisit it.

**What the probe can and cannot claim.** Can: at probe time, the key held on this host at `/etc/default/inngest-luks` unlocks a keyslot of the LUKS2 header on the device behind the `/mnt/data` mapper; this covers the reboot path (`inngest-luks-open.service`) for that device. Cannot: that the Doppler copy equals the host file (nothing checks that; the 12-hour drift plan compares Doppler with Terraform state, and a host replace reads Doppler); that a header backup exists; that the header survives a future device fault; that the device behind the mapper is the by-id volume the boot unit opens (they coincide by construction while mounted; the probe does not derive the boot unit's device); or that a failed header is recoverable (ADR-282 "No recovery" stands until the legal-gated backup ships). LUKS2 keeps a redundant secondary header, so damage to the primary header alone may not fail the probe. `fail_passphrase` (rc 2) cannot tell a wrong key from damaged keyslot material (the remedy for the latter is a header backup, not a key fix), and until the sandbox rehearsal is recorded it is not proof of a bad key: a permission fault under the unit's sandbox can look the same. A healthy `SOLEUR_INNGEST_SERVER_PROBE` stream shows the volume is currently open and serving, which makes key drift or a probe artifact more likely than a dead volume.

**Key-charset assumption.** The key value is `random_password` with `special = false` (ADR-006 addendum), that is `[A-Za-z0-9]`, so the probe's `sed` extraction and systemd's `EnvironmentFile` parsing (the reboot path) read the same bytes. A value outside that set (an `=`, a trailing space) is outside the assumption; the probe suite pins the observed behaviour. A trailing newline would make the right key fail, which is why the probe strips it.

**Sandbox status.** `sandbox: unverified`. The real `findmnt` and `cryptsetup status` shapes under the unit's `ProtectSystem=strict` and bind-mounted `ReadWritePaths` were NOT measured; `--disable-locks` (now on every cryptsetup call the probe makes, not only the final `luksOpen`) and the `oom_score_adj` write were measured only on a file-backed container at plan time, where no lock is taken at all. Until a rehearsal result is recorded here, the first-row verification below accepts only `verdict=ok`, and an `indeterminate` row with `at=mount`, `at=status` or `at=kdf` is read as "not yet proven", never as delivery.

**Decision table for a page** (no destructive step; every action that writes belongs to the repository owner):

| Page | What it means | Action |
| --- | --- | --- |
| `fail_key_absent` or `fail_passphrase` | The next reboot cannot reopen the store (key absent), or the header or keyslot no longer matches the host key. | STOP. Do not replace, reboot or stop the host until the cause is established: the store may be readable only while this host keeps the volume open, and a replace re-reads Doppler and may not open it. Read the 12-hour drift plan for the Doppler copy. The owner follows the existing "Per-loss-mode owner and procedure" table above (Doppler secret overwritten, state lost, header corrupted). |
| `fail_header` | The device no longer reads as a LUKS volume. | ADR-282 "No recovery". While the running host still holds the volume open the store may still be readable: do not replace, reboot or stop the host; escalate to the owner. Follow "After a total loss" if the data is unreadable, and open an incident with `soleur:incident`. |
| `indeterminate` (no page of its own) | The probe could not measure. | Read the `at=` literal from the rows (query below). A probe that keeps emitting `indeterminate` and never `ok` cannot measure (`mount`, `status`, `mem`, `shield`, `kdf`, or a repeating `died`): fix the measurement; it is not health, and until the dead-man alert ships nothing pages on it. |

A fail page re-runs hourly while the verdict stays non-`ok`. The alert pages within about 5 minutes of the first failing row. The incident resolves on time alone, about 4500 to 4800 s after the last failing row; no later row is needed, so a silent probe also resolves it, and resolution is therefore not evidence of recovery (only a `verdict=ok` row is). A continuously failing probe keeps it open without re-paging. A missed hourly failing row (a dying probe, an `at=died` row and then nothing, or a single `indeterminate` row between two failing ones) leaves a gap longer than the recovery period, so the incident resolves and re-pages once; that is noise, not a missed detection. The arithmetic is recorded once, in the `AUTO-RESOLVE WINDOW` comment above the alert in `apps/web-platform/infra/betterstack-logs-alerts.tf`; this paragraph does not restate it. A deliberate key rotation or header re-encryption (which has no route today: ADR-282, "Key rotation has no route today"; #10382 is an unrelated `INNGEST_SIGNING_KEY` rotation) pages `fail_passphrase` or `fail_header` by design until the host key file and the header agree again, so expect the page and do not read it as a fault. The `at=died` logic assumes systemd runs the flip oneshot serially (a unit is not started again while a run is active), so two probe runs never overlap; that assumption, like the rest of the unit-sandbox behaviour, is unverified until the rehearsal result is recorded.

**The dead-man: planned follow-up, not yet shipped.** Only the paging alert ships with this change. A second, self-arming alert is planned in a follow-up PR: it would arm once the oldest marker row is 26 hours old, count only measured verdicts (`ok` or `fail_*`, so an `indeterminate`-only stream is not health), and need a `query_period` of 2592000. That PR lands only after an owner-authorized create-and-delete probe proves the Better Stack API accepts that value. Until the dead-man alert ships, a silent probe is covered only by the first-row verification on both channels (journald and phone-home) and, for a 30-day outage only, the dark probe below; the dead-man PR is a blocking prerequisite of the bundle promotion (#11266). The dark probe does not relax that prerequisite: the dead-man arms at 26 hours, the probe fires at 30 days (about 28 times wider a blind window on a sole-copy volume), and relaxing the prerequisite is an owner decision (ADR-282 addendum 2026-10-29). Whether a 30-day dead-man can exist at all is unknown: four (check, query) tuples were refused 422 at a `query_period` of 5400 s or more, and 604800 s and 2592000 s were never tried. Its design residuals are recorded in the ADR-282 addendum and on that follow-up, not here as shipped behaviour.

**The dark probe: a conversion trigger, not a dead-man (#11265).** `scripts/followthroughs/inngest-luks-keeper-dark-11265.sh` is a notify-only follow-through probe. Once enrolled in the daily follow-through sweeper (the directive and the `follow-through` label are added to #11265 at ship; until then it does not run), it reads Better Stack read-only through `scripts/betterstack-query.sh` (hot window plus archive, 60 days back, the marker anchored at message position 1, measured rows only: `ok` and `fail_*`, never `indeterminate`). Exit map: 5 (ACTION REQUIRED) when the newest measured row is 30 days old or older; 2 (NOT YET) when the archive-arm canary passes and there are no rows of any kind, or the newest measured row is younger (a NOT YET whose newest measured row is a `fail` says that a resolved page is not recovery); 3 (CANNOT ESTABLISH) when only `indeterminate` rows exist, a read fails, a reader line is not a `{dt, raw}` JSON object, a measured row is dated more than 1 h in the future or at the epoch, or the reader fails its archive-arm canary (the fixed string `reader archive arm not live (no rows 3-24h back; the hot window cannot answer this)`: with zero keeper rows, "no keeper rows" is accepted only after a second, unfiltered read, `--since 24h --until <3 hours ago> --limit 1`, returned a row; only the archive arm holds rows that old, so the canary proves that arm. The canary is skipped when keeper rows exist). The canary can exit 3 on a healthy reader if the archive's ingest lag exceeds 3 hours; that is the safer failure and the offset in the probe is widened to flip it (ADR-282 addendum 2026-10-29). It never closes #11265 and it depends on the sweeper workflow. On a 5, the owner decides how to convert the dead-man; the count-variable form is defined in the ADR-282 addendum of 2026-10-29 (a Terraform variable defaulting to false, flipped by the owner), and what the owner does if the API refuses the window it needs is in that addendum. On a 3 with `measured=0`, fix the measurement (see the `indeterminate` row above). Inert until the owner's bundle delivery produces the first `verdict=ok` row; zero rows after retention expiry reads as "never started".

**Exit 3 from the 11265 dark probe, no host login.** An exit 3 repeats in every daily sweeper comment without failing the run (accepted by the plan); it is a CANNOT ESTABLISH, never a verdict. Read the fixed reason string in the comment. The sweeper binds `BETTERSTACK_QUERY_HOST`, `BETTERSTACK_QUERY_USERNAME` and `BETTERSTACK_QUERY_PASSWORD` from GitHub repository secrets (`scheduled-followthrough-sweeper.yml`; the workflow comment says they mirror Doppler `soleur/prd_terraform`), not from Doppler, so a Doppler check proves only the mirror, not what the sweeper holds (a repository secret that drifted from Doppler is a separate cause). To re-run the probe's own read with the Doppler copy of the credentials (read-only, nothing printed except the exit status): `doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 60d --grep SOLEUR_INNGEST_LUKS_KEY_PROBE --limit 1 >/dev/null; echo "exit=$?"`. The probe reads 60 days WITH the archive arm, so a hot-window-only check (`--no-archive`) does not reproduce it. Reader exit map: 2 = a refused credential shape, host or table identifier; 3 = credentials not injected; 22 = HTTP rejected or a quota applies; 28 = timeout (`--max-time 60`; the 60-day read is one request); 64 = a usage error in the reader's arguments; 78 = the reader refuses to run under xtrace with a credential set; other curl codes (6 name resolution, 7 connect) pass through. The probe wraps any non-zero exit of its main read as `Better Stack read failed (exit N)`. The reason `reader archive arm not live (no rows 3-24h back; the hot window cannot answer this)` is printed when the zero-keeper-row canary read exits non-zero for any reason, or exits 0 with no `{dt, raw}` row 3 to 24 h old: treat the archive arm (or the whole source) as down or lagging by more than 3 hours, not as "the keeper never ran", and check the Better Stack source before reading any NOT YET. For the 11211 dispatch-recovery probe (it reads Sentry and Supabase, not Better Stack), see `betterstack-log-query.md` "Exit 3 from the 11211 dispatch-recovery probe".

**Silences the first-row check cannot see.** Until the dead-man ships, each of these produces no row and no page after day 0: the probe rides the unit's `doppler run`, so a Doppler outage or a revoked or overwritten `DOPPLER_TOKEN` stops the whole tick (no FSM rows either); an unwritable stamp (a full disk) or an unreadable clock makes the probe skip with no row, by design (no KDF on an unmeasurable cadence); a persistent `indeterminate at=mem` on a 4 GB host whose free memory never covers the keyslot's KDF plus 256 MiB; and a run killed mid-way, which now surfaces once as `at=died` on the next attempt.

**Check the pipeline before the host.** A silent probe (no `ok` row where one is due, found by the first-row verification below or, once the dead-man ships, by its page) far more often means the pipeline or the bundle than the volume. Diagnose with no host login, in this order (both commands are read-only; read each result by meaning, since a webhook payload that quotes the marker is not a probe row):

```
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 72h --grep SOLEUR_INNGEST_LUKS_KEY_PROBE --limit 20
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 72h --grep SOLEUR_INFRA_PULL_APPLIED --limit 1
```

1. Do other rows from the host arrive (the `SOLEUR_INFRA_PULL_` rows, the cutover heartbeat)? If not, the Logs pipeline or the host is the problem, not the key.
2. Compare the newest `SOLEUR_INFRA_PULL_APPLIED version=` with the version of the bundle that first carried the probe. A version below the probe-carrying one means a bundle revert or an older bundle: the probe is gone, and a probe-carrying bundle must be promoted again.
3. Only then read the `at=` literals of the last probe rows as the table above says.

<!-- lint-infra-ignore start: describes held production acts and their verification; the PR performs none of them -->
**Delivery: what the merge does by itself, and what the owner holds.**

What the merge does by itself (automation, no operator step):

- `apply-web-platform-infra.yml` creates the paging alert resources (the dead-man alert is not part of this change).
- `apply-deploy-pipeline-fix.yml` fires: `inngest-cutover-flip.sh` is a `triggers_replace` hash input of `terraform_data.deploy_pipeline_fix` and is in that workflow's `paths:`. It pushes the web-host payload (webhook plus the tunnelled SSH bridge) to the web hosts, where the script is an inert file (no flip timer on web). Expect `files_written == files_total` in the run; the ship skill's `DEPLOY_PIPELINE_FIX_TRIGGERS` gate applies; no `[skip-deploy-fix-apply]` marker is used (the web copy must stay in lockstep with the trigger lists).
- `mint-inngest-bootstrap-tag.yml` mints a `vinngest` tag because `inngest-cutover-flip.sh` is a `cp`-staged carrier, and the bot opens a pin-bump PR that edits `cloud-init-inngest.yml`. That bump is routine: merge-apply `-target` lists exclude `hcloud_server.*`, so it shows only as standing drift (#10835, #10768) and replaces nothing. It is a separate PR from the probe's.

What reaches the dedicated host only after the owner acts (held; production-mutating). These are owner-reserved production writes; this section describes them and no agent performs them. A menu answer is not authorization for any of them (`hr-menu-option-ack-not-prod-write-auth`):

1. Pre-promotion checks (read-only, recorded on the tracker): `bash -n` and a `--fixture-seams` smoke run of the script as packed into the built bundle; the sandbox rehearsal result; a review of the member diff since the last promoted bundle (the bundle is built from the default branch, so any other member edit merged since then ships too); an unmerged revert branch restoring the previous script, with `bash -n` and the `--fixture-seams` smoke green on it (a bundle the host will accept can only come from the default branch, so a probe-free bundle cannot exist before the revert merges).
2. Dispatch `build-inngest-config-bundle.yml` from the default branch at a version above the applied one (read it from the newest `SOLEUR_INFRA_PULL_APPLIED version=` row; if that row is absent or past retention, read the drift comparator summary), approved in the `inngest-config-signing` environment. The exact steps are in [`inngest-config-refresh.md`](./inngest-config-refresh.md) "Ship a host-script change".
3. Any bundle built from the default branch after #11260 merged carries the probe, whatever its reason. Do not promote such a bundle until the dead-man alert PR (the follow-up described under "The dead-man" above) has merged and its apply is read back: it is a blocking prerequisite of this step (#11266), because without it a silent probe is covered only by the first-row verification below and, for a 30-day outage only, the dark probe (which does not relax this prerequisite: see "The dead-man" above).
4. Promote the digest (`INNGEST_CONFIG_DIGEST` in `soleur/prd_terraform`, then the targeted apply per `inngest-config-refresh.md` step 3; #9060 automation is still open), only after step 3.
5. Before ANY future host replace, promote a probe-carrying bundle: a replaced host applies the currently promoted bundle over the image-baked script, so a promoted bundle that predates the probe silently drops it.

**First-row verification** (read-only, no host login; also the close condition of the owner-hold tracker):

```
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 2h --grep SOLEUR_INNGEST_LUKS_KEY_PROBE --limit 10 | jq -r '.raw | fromjson | "\(.SYSLOG_IDENTIFIER // .shipper) \(.message)"'
```

Read by meaning (the decode prints `inngest-cutover-flip` for the journald channel and `cloud-init-phone-home` for the phone-home channel): a row from the `inngest-cutover-flip` channel AND a phone-home row, both `verdict=ok rc=0`, within about two minutes of the next applied bundle (the 60-second refresh timer, then the first 30-second tick with no stamp). A webhook payload that quotes the marker, or an `indeterminate` row, does not satisfy it. A `verdict=fail_*` row pages. The first `ok` row is also the delivery proof (`GUARD_REV` is deliberately not bumped).

**Rollback (independent of the probe path):** merge the revert, build a new bundle from the default branch at a higher version (the channel is monotonic, so a rollback is a roll-forward), approve it in the `inngest-config-signing` environment, then promote the digest and run the targeted apply. Latency: hours, and it needs the owner twice (bundle approval, digest promotion). The refresh engine and units are not members, so the rollback path does not run through the probe. Expected side effect: the measured rows stop; once the dead-man follow-up ships it fires about 26 hours later, and until then nothing alerts on the silence. A script that breaks every tick would kill the only no-SSH rollback channel on the dedicated host, which is why the revert branch is kept green in advance.

**Residuals stated, not hidden:** if the bundle is never promoted, the probe stays inert (the owner-hold tracker carries a due date); until the dead-man PR ships a silent probe is covered only by the first-row verification on both channels and, for a 30-day outage only, the dark probe; the bot pin-bump PR is merged or closed per the existing image-release runbook and its standing drift is harmless, but a later host replace from that bumped image also delivers the probe, without the first-row check and without the dead-man (promote a probe-carrying bundle first, step 5, and run the first-row verification after any replace).
<!-- lint-infra-ignore end -->

### Deliberate unprotect (two reviewed changes; no sanctioned erase path)

Lifting protection is two reviewed PRs, in this order, never one:

1. Lift Hetzner delete protection on the volume in its own PR and let the per-merge apply land it. Read back
   `not-protected` (the wrapped command above, expecting the opposite result).
2. Only then remove `prevent_destroy` in a second PR.

Removing `prevent_destroy` alone is the trap: a destroy apply detaches the mounted volume before Hetzner refuses the
delete. Each PR edits the guards it trips (the Guard 1 rows in `inngest-luks-sole-copy.test.sh`, the census rows if any
(G4h and `G4_PROTECTED`), the G2 expected set and the G2e effective-text pin in `terraform-target-parity.test.ts`), so the
weakening is visible in review. **No key-rotation route exists today.** The per-merge rotation HALT cannot be
acknowledged and its text names no automated route, so lifting `prevent_destroy` on the pair is not a rotation procedure; a
leaked-key response is an escalation to the owner, carried by #9927. **No sanctioned erase path exists for this volume
since PR B of #8285** (the wipe and destroy dispatch was deleted), so a whole-volume Art. 17 erasure needs a new,
separately designed and reviewed path; none is built.

### Break-glass: a sanctioned host replace is blocked by the protection (the reviewed two-step route)

That Hetzner allows detach of a delete-protected volume is documented only indirectly; the first sanctioned replace is the
live proof. If a replace is refused for that reason, the data-safe route is the reviewed two-step route, and **it takes
several merge cycles; there is no faster data-safe route**.

Before step 1, look for the hold issue ("Before any replace, rehearse" in `inngest-server.md`). If one is open, stop: step 1
would leave the sole copy unprotected for as long as the hold lasts. If a hold appears after step 1, do step 3 now.

1. A PR sets the volume's delete-protection attribute to false in `inngest-redis-luks.tf` and edits what it trips (the
   Guard 1 rows, the G2e parity-test pin, the census rows, if any). It must also remove the cause of any current halt
   in the same change and must not carry `[skip-web-platform-apply]`, or the per-merge apply never lands it. Before this
   PR merges it opens a dated re-protect follow-through issue (step 3, with its date), because once step 1 lands the
   HCL, the live state and the drift plan all agree on `false` and nothing alerts. The per-merge apply lands it, so live
   state equals the HCL. Read back `not-protected` (the expected word for this PR; not a failure).
2. First do "Before any replace, rehearse" in `inngest-server.md`: look for the hold issue, then rehearse to get the server id.
   Then dispatch `inngest-host-replace` with `-f confirm=REPLACE-INNGEST-HOST -f expected_inngest_server_id=<id the rehearsal printed>` (the volume now plans as a no-op, which both gates accept), then `op=resume` per #7228.
3. A re-protect PR restores the attribute and the guards; the per-merge apply lands it; read back `protected`. **The
   unprotected window is a stated cost of this route**: from step 1's apply until step 3's apply the sole copy is deletable
   by a console click, a wrong id or a pasted recipe, and the dated issue from step 1 is the only forcing function.

**Why a one-call out-of-band lift is not a route.** A single Hetzner `change_protection` call makes the next dispatch plan
show the attribute going from false back to true on the volume, an in-place update; both host-replace gates abort
`luks_volume_touched` on any volume action other than no-op or create, so step 2 is refused by construction. The next
infra-path merge or `manual-rerun` runs the per-merge apply and re-protects. Any out-of-band lift is reverted by that
apply. Do not use one to try to complete a replace.

### Volume recreated: the id-pin bump checklist (added 2026-10-24, Ref #10952)

A recreated volume has a new Hetzner id, and until the pin is bumped the sole-copy probe and BOTH orphan sweeps report the old id as
missing (the sweeps end red with `orphan_sweep_project_identity_unproven` and list nothing; ADR-282 addendum 2026-10-24). The bump PR
merges in the same cycle as the `.tf` change that recreates the volume; the founder, as incident owner, owns it. Regenerate the list
below with `git grep -n 106903269` (do not trust a remembered count); on 2026-10-24 it names these places:

- **Pins enforced by `plugins/soleur/test/sole-copy-drift-check.test.sh` (rows N1 and N1b; a stale one reds the suite):** every
  `readonly VOLUME_ID_PIN=` line in `.github/workflows/scheduled-terraform-drift.yml` (exactly three: the sole-copy probe and the
  two orphan sweeps); the "Hetzner id" text in ADR-282; the postmerge skill's section-5c one-liner
  (`plugins/soleur/skills/postmerge/SKILL.md`); the section-5c one-liner in this runbook; and the `VOL_ID` constant in the suite itself.
- **Pins enforced by `plugins/soleur/test/token-drift-workflow-causes.test.sh` (rows R9; a stale one reds the suite):** the id in the `curl` shim
  and in the grep patterns of the project-identity cases. Change every occurrence in that file in the same edit.
- **Record-only places, updated by hand (nothing compares them):** `scripts/encryption-posture-ledger.json`,
  `knowledge-base/legal/compliance-posture.md`, `inngest-provision-rehearsal.md`, ADR-142, and the dated audit records under
  `knowledge-base/legal/audits/` (historical records keep the id they were written with; add a dated line, do not rewrite them).

**Regenerated 2026-11-10 (#10432).** The list above stays as the 2026-10-24 record. `git grep -n 106903269` on 2026-11-10
changes it in three ways; the `git grep` output stays the source of truth:

- In `.github/workflows/scheduled-terraform-drift.yml` there are now exactly two `readonly VOLUME_ID_PIN=` lines (the two orphan
  sweeps). The sole-copy probe's pin moved to the `volume_id:` of the `inngest` include row of the `sole-copy-protection-check`
  matrix (ADR-282, addendum of 2026-11-10). Row N1 pins that row to ADR-282, and row N1b pins the two sweep copies equal to that row.
- `plugins/soleur/test/sole-copy-drift-check.test.sh` carries the id in more places than one: the `inngest` pair of
  `_ids_of` (which `use_entry inngest` reads into `VOL_ID`), the Python harness's `INNGEST_ID` constant, and test-data
  literals. Change every occurrence in that file in the same edit.
- One more record-only place: a dated live-probe comment in `apps/web-platform/infra/betterstack-logs-alerts.tf` (the
  wrong-volume alert's quiet control, 2026-10-29).

### Revert recipe

Two recipes. The full revert was executed once in a scratch detached worktree (the record is below); the partial recipe is a
procedure and was not rehearsed.

- **Partial (preferred):** keep the protections and revert only a misbehaving guard row or record edit. Never rebase after
  a record names a commit id.
- **Full revert:** in a scratch detached worktree, `git revert --no-commit` the feature commits, then run the suites the
  revert PR must pass. The revert plans the inverse in-place update (protection true to false) through the same per-merge
  path, and it must remove the new suite together with its registrations (the `PROMOTED_FILES` entry in
  `scripts/guard-vacuity-floor.test.sh`, plus the rows in `apps/web-platform/infra/suite-shard-legs.tsv` and
  `apps/web-platform/infra/suite-durations.tsv`) in the same commit, or the orphan census and the vacuity-floor test go red. Lifting protection deliberately is never a revert of only `prevent_destroy`.

Recorded scratch-run output (executed 2026-10-10 in a scratch detached worktree at `40b2aff031`, the branch head at that
time, before the review commits; the three feature commits were reverted with `git revert --no-commit`, 21 files, and the
suites below were run in that tree). The numbers are dated to that head: the census is 342 at the final head, and the other
counts may differ there:

```
git revert --no-commit <records, guards, evidence commits>   rc=0   (21 files, the .tf pins and the new suite and library gone)
guard-vacuity-floor           rc=0  23 passed, 0 failed
lint-orphan-test-suites       rc=0
workspaces-luks               rc=0  61 passed, 0 failed (same count as before the lexer extraction)
infra-privileged-tier-census  rc=0  314 passed, 0 failed (336 with the pins)
inngest-host-replace-gate     rc=0  41 passed, 0 failed
inngest-host-shape-gate       rc=0  76 passed, 0 failed
inngest-redis-luks            rc=0  57 passed, 0 failed
inngest-host                  rc=0  101 passed, 0 failed
lint-encryption-posture       rc=0
Not run in the scratch tree: the bun parity test (no node_modules there); CI covers it.
```

*Note, 2026-10-10 (#9879 review):* the list of registrations to remove in the revert recipe above was corrected after this
scratch run was recorded; the run's output block is unchanged. The registrations this PR actually created are the
`PROMOTED_FILES` entry in `scripts/guard-vacuity-floor.test.sh` and the rows in the two `*.tsv` files. No `test-all.sh` line
and no `BASELINE_DECLARED_PROBES` bump were created.

---

## 6. If something looks stuck

- **The flag is a non-terminal value and nothing is moving.** The unit holds a `flock` and resumes
  from its own state on the next 30s tick. Do not re-dispatch blind: the retired `op=luks-cutover` refused an
  in-flight flag precisely so a second write cannot race the FSM. Read the rows first.
- **No rows at all.** The host is dark or the trio never installed. Neither is fixed by writing the
  flag — the write would park it in a state the next dispatch refuses. First do "Before any replace, rehearse" in
  `inngest-server.md`: look for the hold issue, then rehearse to get the server id. Then the route is `apply_target=inngest-host-replace`
  (and note #7228: **every** replace strands the scheduler, whose one-dispatch recovery is
  `gh workflow run cutover-inngest.yml -f op=resume`).
- **You want to "just look at the host".** There is no SSH on this host by design
  (`hr-no-ssh-fallback-in-runbooks`). Everything the FSM knows, it emits: flag, phase, reason,
  `k_freeze`, `e_freeze`. If a state you needed is not in a row, that is a gap to fix in the emitter,
  not a reason to open a shell.
- **Rolling back later, on purpose.** There is no rollback: `op=luks-rollback` was retired by #8285 PR B and the
  plaintext volume it would have copied back to was destroyed on 2026-10-09 (§5a, §5b).
- **After the host replace that carries #9786 (parked; not yet in force).** The template resolves the one LUKS volume.
  An unpointed boot-reopen of a non-LUKS volume now FAILS `reopen_not_luks` (it used to skip with exit 0), and the
  first-boot stage row for the no-pointer world reads `mode=unpointed` (was `plaintext_canonical`). A blank volume is
  formatted only on a `rehearsal_*` config; on any other config the stage fails with `stage=unpointed_raw_refused`
  (`inngest-luks-FAILED` phone-home carries the same stage), and a brand-new blank `prd` volume has no automated
  bring-up — the written disaster-recovery procedure is the 2026-11-06 section below (#10112, ADR-142 addendum
  2026-11-06). A lost pointer over an INTACT LUKS volume boots (opened and mounted) and is visible only as
  `pointer=absent` on the `stage=resolve` row.

---

## Related

- ADR-142 (+ its 2026-09-18 amendment) — why additive, why a pointer, why a separate flag.
- ADR-199 — the empty-store world, where the destructive recut is lawful instead.
- `knowledge-base/engineering/operations/runbooks/inngest-server.md` — the host itself.
- `betterstack-log-query.md` — the standing alarms over this source, including the wrong-volume alert.

## 2026-10-13 — `reopen_mount`: what a heal row means (#10217)

Since this change, a boot where the LUKS stage lost the volume-attach race is no longer fatal-by-construction. The boot-reopen unit now completes the mount for the arm it verified: a `SOLEUR_INNGEST_LUKS_STAGE`/`inngest-luks-stage` journald row `reopen_mount` after `reopen_ok` (or after the already-open `reopen_noop`, or after `reopen_skip_plaintext` on the ext4 arm) means the reopen wrote the `/mnt/data` (or `/mnt/data-luks`) fstab line and mounted it. Note two `reopen_mount` shapes share one stage name: the progress row (rc=0, fires BEFORE the umount on a wrong-source convergence — the detail string says what it is doing) and the completion row; and `reopen_device_wait` now emits rc=0 PROGRESS rows ("waiting up to 300s", "appeared after Ns") under the same stage name as the old rc=1 FATAL — rc is the discriminator, not the name.

Failure surface: `reopen_fstab` (fstab write/install), `reopen_mount` (umount/mkdir/mount, and the new stacked-mountpoint refusal), `reopen_backing` (an already-open mapper not backed by the arm's verified device — the noop path now refuses this rather than entrenching it), and `reopen_pointer_lost` (empty pointer plus post-cutover evidence — the ext4-skip arm refuses rather than mounting the plaintext backstop). All leave the unit `failed`. **Phone-home scope:** `inngest-luks-reopen-ARM-FAILED` fires only from the first-boot runcmd arm — on boot ≥2 there is no `OnFailure=` reporter, so the detection path is the journald row itself → the hourly probe (`data_mount_devid=__UNREADABLE__` / `redis_active=inactive`) → the wrong-volume alarm. Conversely, the emit signature differs by boot number: on the FIRST boot (`enable --now` arm) a healthy run emits `reopen_noop` and NO `reopen_mount` (the stage already mounted). On boot ≥2 the mapper starts closed and this unit runs `Before=local-fs.target`, so a healthy boot shows `reopen_ok` then a `reopen_mount` completion row — it performs the mount itself (the fstab-generated unit cannot precede it: the mapper device does not exist until this unit's cryptsetup). A boot ≥2 with `reopen_ok` and NO `reopen_mount` is fine iff `/mnt/data` was already mounted from the mapper — the silent fast path.

Incident that motivated it: iid 170091264 (first replace of the day) — `pointer_device_wait` FATAL at the 30 s bound while the attachment took ~80 s; reopen opened the mapper but could not mount; Redis refused (`not a mountpoint`); `bootstrap-done-DEGRADED`; `op=resume` G4 refused; healed only by a second replace (iid 170097260). Both readers now carry a counted 300 s bound (timeout-wrapped probe, one post-loop `udevadm settle`, post-settle re-probe) and the reopen self-heals the mount, so a lost race converges on the same boot — and any later boot heals the 170091264 shape outright.

## 2026-11-06 — blank `prd` volume bring-up: the disaster-recovery procedure (#10112)

The `unpointed_raw_refused` arm formats a blank canonical volume only on a `rehearsal_*` config — the
`case '${inngest_doppler_config}' in rehearsal_*)` allowlist in `cloud-init-inngest.yml` refuses every
other config, and `inngest_doppler_config = "prd"` is a rendered literal (`inngest-host.tf`). So a
brand-new blank production volume — the store intentionally re-created, the sole-copy AOF gone or
deliberately abandoned — has no bring-up path on the shipped template. This is the procedure. **It is
verified statically, not drilled**: every mechanism it names is pinned on main today (the refusal arm,
the pointer resolver, the dispatch target, the emitted stage rows), but no run has ever exercised the
sequence end to end.

**First look for the hold issue** ("Before any replace, rehearse" in `inngest-server.md`). If one is open, stop before the
preconditions, unless the owner's go under the exception in that section clears it for this replace: ask the owner at once.

If a hold appears later:

- Step 3 has not replaced anything (not dispatched, or its run refused before the apply; a run that has not reached its
  apply: cancel it first): restore any lifted protection, then do procedure step 5 (`prd` must not stay admitted to the
  format path), then put `INNGEST_LUKS_ACTIVE_VOLUME_ID` back to its old value if step 1 deleted it.
- The apply of step 3 has started: let it end, never cancel it. If it replaced the host, finish the procedure (steps 4
  to 6) and do not restore the old value: it names a volume that the new host does not have, and the next replacement
  host would refuse it.
- The apply failed part way: stop and escalate, with the row that fits from the "State to dispatch matrix (after a
  partial failure)" in `inngest-server.md`. Do not dispatch while a hold is open that the owner's go does not clear.

### Preconditions

1. **Establish the volume is intentionally blank.** The refusal exists because a blank device is
   otherwise indistinguishable from a damaged header on the sole copy of the AOF — running this
   procedure against a volume that was *not* meant to be blank is the format-the-sole-copy event the
   control was built to prevent. The operator states, in the window PR, why the prior store is gone or
   abandoned.
2. If the blank volume **replaces** `hcloud_volume.inngest_redis_luks` in place, the ADR-282
   protection lift runs first in its own reviewed change(s) — Hetzner `delete_protection` off, let the
   per-merge apply land it, then `prevent_destroy` off in a second PR — the §5c "Deliberate unprotect"
   two-step, never one change and never an out-of-band lift. A *new* volume resource created alongside
   the old one needs no lift — but it renders nothing until `inngest_luks_volume_id`
   (`inngest-host.tf`) is re-pointed at it in the same change; otherwise `$DEV` still resolves the old
   volume and the blank one sits attached-never-read.

### Procedure

1. **Delete `INNGEST_LUKS_ACTIVE_VOLUME_ID` in the `soleur-inngest` `prd` Doppler config.** Note its old value first. A stale or
   foreign pointer refuses at `STAGE=resolve` ("the pointer names volume N, which is not this host's
   volume") — and on boot ≥2 at `reopen_pointer` — *before* the unpointed arm and its format allowlist
   are ever reached. The pointer must be absent for the resolver to take `mode=unpointed` at all.
2. **A reviewed PR widens the allowlist for the window**: `case '${inngest_doppler_config}' in
   rehearsal_*)` → `rehearsal_*|prd)` in `cloud-init-inngest.yml`, and in the SAME diff the literal pins
   that fail closed on an incomplete change — the `_D6_HEAD` pin, the D6-case literal, **T1.16i** (the
   driven config table puts `prd` in the refuse-expectation arm; under the widen it reaches format)
   and **T1.16k** (the `in rehearsal_*) ;; *) echo` glob-agreement pin) in
   `inngest-redis-luks.test.sh`, and the UNP5/UNP5b expectations in
   `inngest-redis-luks-loopback.test.sh` (under the widened glob a `prd` config formats, so UNP5's
   refuse-expectation moves to a config still outside the glob). Every named pin fails closed — an
   unexplained red on widen or revert means the change is incomplete, not that the suite is wrong.
   The PR opens a dated revert follow-through before it merges: once `prd` satisfies the glob,
   nothing alerts if it stays — the follow-through script should assert the literal on main is back
   to `rehearsal_*)`, not only remind.
3. First do "Before any replace, rehearse" in `inngest-server.md`: look for the hold issue, then rehearse to get the server id.
   Then **dispatch `apply_target=inngest-host-replace`** with `-f confirm=REPLACE-INNGEST-HOST -f expected_inngest_server_id=<id the rehearsal printed>` on `apply-web-platform-infra.yml` (the job checks that typo-guard token and runs the strict-SSL preflight in inngest-server.md first; read #12742 first). The host is
   born with the new blank volume attached; `STAGE=resolve` takes `mode=unpointed`, the widened
   allowlist admits `prd`, and the unpointed arm runs its format path.
4. **Verify the stage rows** (Better Stack, `inngest-luks-stage` source): `luks_format` →
   `luks_open_fresh` → `mkfs` → `mount_luks`, never `stage=unpointed_raw_refused`. Redis starts on the
   empty store; then `op=resume` per #7228 — every replace strands the scheduler.
5. **A second reviewed PR reverts the allowlist** and restores the pins — the widen/revert diff-pair
   §5c uses for protection lifts. The suites fail closed on an incomplete revert.
6. **Optionally re-write `INNGEST_LUKS_ACTIVE_VOLUME_ID`** to the new volume id in `prd`, restoring the
   pinned-canonical invariant: the pointer arm is strictly stronger than the unpointed arm — a damaged
   header under a pointer is a refusal, not a blank-reading that depends on the allowlist.

What this deliberately is NOT: no standing flag, no variable, no apply target, no permanent `prd`
blank-format path. A shipped mechanism that formats a blank `prd` volume on demand re-opens the
format-the-sole-copy hole `unpointed_raw_refused` exists to close — the two reviewed PRs and the suite
pins that fail closed on an incomplete revert are the whole control, and that is the cost of the
route.

## 2026-11-06 — the two-copy resolver decision is deliberate (#10112)

`/usr/local/bin/inngest-luks-open.sh` (a `write_files` entry in `cloud-init-inngest.yml`, run by
`inngest-luks-open.service`, started on boot 1 by `enable --now` and on boots ≥2 by its
`WantedBy=multi-user.target` — as `reopen_noop` until boot ≥2) and the first-boot runcmd `STAGE=resolve`
block each carry their own copy of the resolver decision — pointer absent → the one rendered volume;
pointer `== LUKS_ID` → the pointer arm; anything else → refuse. The duplication is **accepted in
writing** (this section is that acceptance; ADR-142 addendum 2026-11-06 records the same disposition),
not an accident awaiting a shared helper. The named asymmetries are deliberate, not drift:

- **The reopen never formats.** A blank unpointed volume there is `reopen_not_luks`, a refusal — only
  the first-boot stage carries a format arm, and only behind the `rehearsal_*` allowlist above.
- **Reporting differs by necessity.** The reopen runs pre-network and reports via `logger`
  (`SOLEUR_INNGEST_LUKS_STAGE` on journald → Vector → Better Stack); the stage tees its detail to
  `$INNGEST_LUKS_DETAIL` for the `inngest-luks-FAILED` phone-home.
- **Pointer refusal granularity differs.** The stage distinguishes a non-numeric pointer first
  (`*[!0-9]*` → its own FATAL, refusing to derive a device path from it); the reopen folds every
  non-matching pointer into the single `reopen_pointer` refusal ("not this host's volume").

The drift bound is mechanical, not aspirational: `inngest-redis-luks-loopback.test.sh` extracts and
executes BOTH copies verbatim on every run — a behavioural divergence reds the suite — and
`inngest-redis-luks.test.sh` pins the arm literals (`_D6_HEAD`, the D6-case line, T1.16j). ADR-142's
2026-10-13 addendum (CTO ruling D5) already chose pinned duplication over a shared helper for the same
two readers' `wait_dev` bound; this is that precedent applied to the resolver decision itself, which
is frozen post-cutover. A future change that flips the fork to a shared `/usr/local/lib/` `write_files`
helper edits `cloud-init-inngest.yml` and must re-run the open-PR overlap check on that file first —
this plan's dated check is not inherited.
