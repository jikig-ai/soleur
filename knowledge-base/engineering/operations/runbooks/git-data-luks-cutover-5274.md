# git-data LUKS cutover runbook — #5274 Phase 3 / Sub-PR 3.D / ADR-068

Runbook for the git-data LUKS cutover route. **Since #8211 PR2 the route runs real modes, not only
the proof.** `git-data-cutover.yml` takes `mode=proof|flip|rollback|unfreeze|redeploy|refs_assert` (default proof; the wipe family, `wipe_check|wipe|wipe_finish|snapshot_clear`, runs in its own job):
`proof` is the read-only gate (authenticates to root on git-data through the ADR-220 jump (`local.jump_holder`, the bastion since 2026-12-31), reads
the store state and the fence shape, exits); `flip` runs the full window (proof -> freeze -> flag on ->
same-version webhook redeploy -> per-host `git_data_store=` readback -> unfreeze -> transactional probe
-> the `GIT_DATA_LUKS_CUTOVER_AT` stamp); `rollback` is flag-off plus the same redeploy (it never
repoints a mount — the flag-off readback is the rollback); `unfreeze` clears the freeze sentinel
(own lineage, or a stranded one via the `lineage` input); `redeploy` is the standalone pin-load lever; `refs_assert` (#11431) is the read-only host read of the replicated refs that lets REFS-CONFIRMED be attained ([Reading REFS-CONFIRMED](#reading-refs-confirmed)).
There is no copy or repoint — the store has served the LUKS mapper since boot (ADR-239); the old
plaintext volume is retained read-only until its wipe decision (#6897/#8571). The residue on it ends
when that volume is destroyed by the DL-2 wipe, never mounted to purge in place; the target date and the slip
rule are in ADR-239, amendment 2026-10-09. Four further modes, `wipe_check`, `wipe`, `wipe_finish` and `snapshot_clear` (#10138),
run in a separate job (`wipe`) and retire that volume by detaching it and deleting it at the provider API; they
are owner-named and described in [The wipe](#the-wipe-dl-2-10138--6897).

> **Superseded 2026-10-27 (#11195), as to "when that volume is destroyed by the DL-2 wipe":** the volume was deleted at the provider API on 2026-10-27 by a Terraform destroy, not by the DL-2 wipe; see "Plaintext-volume destroy".

**No SSH in this runbook.** Every read below is a workflow annotation, a Better Stack API read or a
Sentry query. The dispatch itself uses SSH transport off the app host; you never SSH a host to check
whether it worked (`hr-no-ssh-fallback-in-runbooks`).

## Preconditions for the flip (the workflow enforces them — do not book a window early)

The modes exist (PR2). The `flip` dispatch is refused unless all of these hold, except where an item below says the workflow does not enforce it (#8209, the heartbeat re-read, the per-id re-erasure path):

- **#8211 PR2 merged** — the real modes on real mechanisms (freeze model, same-version webhook
  redeploy, flag-off-only `rollback`, `web-1-swap` membership). PR1 (PR #8564, ADR-239) moved the
  store onto the LUKS mapper at boot and shipped the store assertion. See
  [The LUKS-serving render](#the-luks-serving-render-pr1-of-8211).
- **#8209** — evict the repo-secret-reachable credentials from `prd_terraform` (its own ADR).
  **OPEN as of 2026-11-01; the outcome is the owner's and none is recorded here.** The Tier-B eviction
  work (steps O1 to O12) is recorded on #8209 in the comments from
  [2026-09-24](https://github.com/jikig-ai/soleur/issues/8209#issuecomment-5809708177) to
  [2026-10-04](https://github.com/jikig-ai/soleur/issues/8209#issuecomment-5977841012). Of the four evicted
  credentials only `DOPPLER_TOKEN_TF` has a recorded old-value invalidation probe; `HCLOUD_TOKEN`,
  `CF_API_TOKEN_R2` and `TF_STATE_AWS_*` each still need a rotation with that probe (CTO ruling of
  [2026-10-12](https://github.com/jikig-ai/soleur/issues/8209#issuecomment-6121380852)), and no completion
  record exists as of 2026-11-01 (the newest #8209 comment is that ruling). No ruling puts the other open
  #8209 items (#9294, #9295, #9361, #9362, the entrypoint-audit dispatch and the O13 items gated on O12b)
  out of scope for the flip: the owner confirms on #8209 which of them gate it. The item clears only on the
  probe evidence for all three rotations, or on an acceptance the owner writes on #8209 in the owner's own
  words naming the three credentials and the residual; a comment an agent posts through the owner's login
  never counts. The workflow does not enforce this: `precondition_8209_open` reads only that
  `DOPPLER_TOKEN_INFRA_PRIVILEGED` is present, so it is a hard stop held by the owner (RF0 of the
  [real-flip run sheet](#real-flip-run-sheet-8211)).
- **#7226 / #5914** — pin the SSH host keys of web-1 and git-data (ADR-237). Staged; the open items
  are the [host-key pinning post-merge sequence](#host-key-pinning-post-merge-sequence-7226-5914)
  below:
  - [x] #7226 — closed 2026-09-22 by PR #8511; ADR-237 is `accepted` (PR #9036, host-key step 4).
  - [x] Mechanism: PR #8511 (pending merge at the time of writing). The CI bridge, the Terraform
    `connection` blocks and this workflow's two hops are strict; git-data's key is Terraform-minted
    and rotated on every replace; the app's transport pins when a pin is published (since
    PR #9096 it always pins, and an absent pin refuses).
  - [x] Step 1 — every merge-triggered apply is `success` (the `web_1_host_key_probe` ran). Ticked by the owner's
    instruction on 2026-11-04. Read: the eight newest `apply-web-platform-infra.yml` push runs (2026-11-03T00:40Z
    to 2026-11-04T09:12Z, newest `9921efb93d`) all concluded `success`; the `apply` job of the last two ran its
    host-probe heartbeat step green. Older merge-triggered applies were not re-read.
  - [x] Step 2 — rung-2 re-rehearsal, then the evidence-only PR. Done: rehearsal run
    [35914294265](https://github.com/jikig-ai/soleur/actions/runs/35914294265) (2026-09-23, `main`,
    `success`), evidence PR #8655 merged 2026-09-23 (#5914 issuecomment-5803357950).
  - [x] Step 3 — `git-data-host-replace` publishes `GIT_DATA_SSH_HOST_KEY`, and the
    run's inline `pin_load` step loads it (startup line `git_data_pin=present`).
    Done: replace run [36118115758](https://github.com/jikig-ai/soleur/actions/runs/36118115758)
    (2026-09-25); startup line `git_data_pin=present fp=SHA256:4eErmLfOuKM17zzNd+2so+26zojG0tsv9NMVNCuXpCs`
    at 2026-09-25T09:39:39Z (#5914 issuecomment-5830287903); re-read on the serving deploy under
    gate G2 before the step-6 merge (recorded in the PR #9096 body).
  - [x] Step 4 — the strict dry run reads `role=git-data-auth verdict=ok`; then tick this item and flip
    ADR-237 to `accepted` in a docs PR. Done: `git-data-cutover.yml` run
    [36119817656](https://github.com/jikig-ai/soleur/actions/runs/36119817656) (from `main`,
    2026-09-25) read `role=git-data-auth verdict=ok` with both hops pinned. The run exited 5 on
    `verdict=already_cut_over` — git-data serves the LUKS mapper from boot since replace run
    36118115758 — a store probe and not a host key. ADR-237 is `accepted` (addendum 2026-09-27).
    That verdict was retired by #8211 PR2's proof half: the probes now require the mapper.
  - [x] Step 5 — every erasure left pending by the pin window is discharged. Done: #5914
    issuecomment-5865758722 (window 2026-09-22T12:07:01Z to 2026-09-28T07:51:53Z: 0 events, 0 ids;
    proof run 36339208990 reused under the 5.2 rule).
  - [x] Step 6 — the #5914 follow-up PR deletes the app's unpinned fallback arm and closes #5914.
    Done: PR #9096.
  - **Flag-flip precondition (hard):** `GIT_DATA_STORE_ENABLED` is never set until the pin is present
    in `prd`, #5914 is closed, **and** #8211 pages on `git_data_replication_push` pin faults (with the
    store on, a stale pin fails every replication push, and today that failure does not page). The
    flag precheck's `TOFU_ARM present|absent|unknown` line is a reminder read from the dispatched
    source tree, not a control: it says whether that ref still carries the fallback arm, not what the
    running app does. The enforcing control is the app's pin resolver, which throws on an absent pin
    while the store flag is on. Only `TOFU_ARM absent` satisfies the reminder.
    **Since PR #9096 (#5914, host-key step 6):** the resolver throws on an absent pin whatever the
    flag says, and a dispatch from `main` reads `TOFU_ARM absent`, which satisfies the reminder. The
    other conditions stand: the pin present in `prd`, #8572 paging, and #8211's per-id re-erasure
    path, which is built (PR #10905: the ledger and `cron-git-data-erasure-redrive`); the open precondition is its paging rule and monitor
    routing, #10914 (the flip must not happen before that is applied, rehearsal flip excepted per the run sheet's Art. 17 rule; see host-key step 5, "Requests after the
    window").
    **Since #8572:** the paging condition is met once its PR has merged **and** both of its runs
    are green: `apply-sentry-infra.yml` (it creates the `git-data-host-key-pin-fault` rule and adds
    per-event re-paging to `art17-erasure-incomplete`) and `web-platform-release.yml` (it deploys the
    emitter). Check the live rule, not only its name: the rule's `in` set is
    `host_key_mismatch,pin_absent,pin_invalid,ssh_client_absent`, it is enabled, and it emails
    issue owners, falling back to active members. `scripts/sentry-alert-live-fidelity.sh` diffs
    every live rule field by field against the Terraform projection: read the latest
    `scheduled-sentry-alert-drift.yml` (or `apply-sentry-infra.yml`) run for
    `sentry_alert live fidelity: PASS`. Before the flip only its boot arm can fire, so "no `pin_fault` event" never
    counts as healthy: a network attacker can hold every dial before the host-key check, which
    stays unclassified, so the flip check needs positive replication evidence. #8211's per-id
    re-erasure path is built (PR #10905); its paging rule and the routing of its Sentry monitor (#10914) stay a **hard** precondition beside it.
  - [x] **An ssh client in the web-platform image** (PR #9096): the startup line reads
    `git_data_ssh_client=present` on the deployed build
    (`doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 30m --grep git_data_ssh_client=`).
    Read 2026-11-01 after the merge of `78de558634` (the build served at the read, `30fd787978`, contains
    it, per `deploy-arm.sh served`): one `git_data_ssh_client=present` row per host at 11:46:21Z (`soleur-web-platform`) and
    11:47:37Z (`soleur-web-2`), and on every later container start that day, eight rows in all and none reading `absent`. The line fires once per container start, so a
    `--since 30m` read can miss it; use an explicit `--since` that covers the deploy.
    Until PR #9096, `node:22-slim` plus `--no-install-recommends` shipped no `ssh` (git only
    Recommends openssh-client), so every app-side git-data dial failed ENOENT: every Art. 17
    erasure read `unreachable`, and no replication call could run. Required before
    `GIT_DATA_STORE_ENABLED` flips.
- A fresh `git-data-host-replace` plus a `GIT_DATA_LUKS_KEY` rotation before the FIRST flip of any
  kind, so nothing planted during the read-only period survives into it (ADR-220 D6). The first flip
  is the rehearsal and it closes the rotate door, so the real cutover rides that rotate's stamp (see
  the rehearsal section, "D6 and the real flip").
- **The host's own liveness heartbeat is armed and measured (#9438, hard).** The `flip` freezes
  writes on this host, and the finalizer can only report what it can reach, so a host that is dark
  between boots must page BEFORE the flip. Satisfied means all of: `soleur-git-data-host-prd` was
  armed after a measured `up` transition on the CURRENT host (the manifest row's `arming_pending` is
  gone), and a re-read at the flip dispatch shows it `up` with a `state=ok` event under 15 minutes
  old and later than that host's `boot_complete`. A box ticked once goes stale at the next replace,
  so it is RE-READ, never remembered. **ENFORCED since #9943:** the flip's `Flip preconditions`
  step in `git-data-cutover.yml` reads both evidences itself — heartbeat status `up` via the
  betteruptime API and a `state=ok` row newer than the newest `boot_complete` on
  `host_name=soleur-git-data` — and refuses `verdict=liveness_unproven` on absent, stale,
  pre-boot or unreadable evidence, so the by-hand read below is belt-and-suspenders, no longer
  the only control. **Armed 2026-10-12 (#9438, record PR):** the host that
  replace run 38140050880 created (its `boot_complete` was read; the run's own conclusion is `failure`, at
  a post-apply step after "Apply complete") was armed with `--arm-one` (#9980), `outcome=armed`, `status=up`
  within 11 s, id 506836; the pre- and post-arm `--status` reads are on #9438. That is one read at one
  instant, not the flip-time re-read, which is still taken at the flip dispatch and is the binding one. The
  pre-arm soak read (step 6) is not recorded in this PR or on #9438. Procedure and reads:
  [Liveness heartbeat](#liveness-heartbeat-9438). #9943 enforces it in the workflow (`Flip
  preconditions`, `verdict=liveness_unproven`, fail-closed on unreadable reads); the re-read
  below remains the human check around the machine gate.
- **No post-flip rotate route is accepted, in writing (#10175).** The owner has recorded that from the first flip no
  workflow dispatch can rotate the LUKS key until #8571 or the "store measured empty" marker lands, and names the
  [break-glass](#when-a-rotate-is-needed-after-the-flip-10175) as the only route for a key compromise (containment only until #8571).
- **#8101** — remaining: the hooks copy, the post-copy fence readback and the wrappers' mapper
  assertion, carried in #8211 ("Carried from #8101"). The wrapper edit is hash-bound, so it follows
  the [two-PR sequence](git-data-rung2-rehearsal.md#changing-the-payload-the-two-pr-sequence). The
  dry run's fence probe is in place.
- The legal-activation dependencies on the roadmap row for #5274 (Article 30 PA-36, #8101, #8094).

A dispatch on the retired vocabulary (`DRY_RUN`/`ROLLBACK`/`CONFIRM_WIPE`) refuses
`verdict=real_cutover_unreconciled` (exit 5) before any remote call; `MODE` is the real selector.

### The modes

```bash
gh workflow run git-data-cutover.yml --ref main -f mode=<MODE> -f confirm=<TOKEN>
```

| mode | confirm token | what it does |
|---|---|---|
| `proof` | `CUTOVER-GIT-DATA` | the read-only gate below; refuses `flag_already_true` under an on flag. |
| `flip` | `FLIP-GIT-DATA` | preconditions (Tier-B seam, live pin-fault rule, `d6_replace_stale`, no deploy in flight, running image >= emitter floor) -> proof -> freeze -> flag on -> webhook redeploy -> `git_data_store=enabled` per host (web-1 matched under either Better Stack `host_name` spelling — `soleur-web-platform` or the live #6616 mislabel `soleur-inngest-prd`) -> unfreeze -> probe -> `GIT_DATA_LUKS_CUTOVER_AT` stamp. Any failure after a flag write was attempted runs the total-unwind finalizer; a gc-timer-only failure does not (see the Verdict map). |
| `rollback` | `ROLLBACK-GIT-DATA` | flag off + the same redeploy + `git_data_store=disabled` readback + unfreeze. Never touches a mount or volume. |
| `unfreeze` | `UNFREEZE-GIT-DATA` | clears a same-lineage sentinel + restarts `git-data-gc.timer` (exit 6 if the timer will not start). A STRANDED sentinel (its writing run is dead) needs `-f lineage=cutover-<dead run id>`. Foreign or unattributed sentinels refuse. |
| `redeploy` | `REDEPLOY-GIT-DATA` | the standalone pin-load/same-version redeploy lever (no flag or host touch). |
| `refs_assert` | `REFS-ASSERT-GIT-DATA` | the read-only host read of the replicated refs (job `cutover`, store flag OFF: it refuses `flag_already_true` under an on flag). It runs the access gate and the verified-only store probes (a held freeze refuses `cutover_frozen`), then ONE host session that prints counts and at most two commit shas, never a name. Takes no other input. REFS-CONFIRMED is exactly a green run of it, read as in [Reading REFS-CONFIRMED](#reading-refs-confirmed). |
| `wipe_check` | `WIPE-CHECK-GIT-DATA` | the read-only front of the wipe (job `wipe`): the soak precheck in report-only form, the provider reads, the boot-signal read and the one-session host assertion including the host-local counts-only listing (a transient device-mapper snapshot with a RAM copy-on-write file, removed before the run ends; a killed run can leave one, see `snapshot_clear`). No loader, detach or delete call. Takes `volume_id`. Ends `NOT authorization`. |
| `snapshot_clear` | `CLEAR-SNAPSHOT-GIT-DATA` | removes a LEFTOVER throwaway device-mapper snapshot of the plaintext volume (job `wipe`, no Tier-B loader, no provider write): the W4 identity read, the SSH bridge, then the host verb with phase `clear`. It proves the leftover is the one the listing makes (origin = the typed device, non-persistent, a loop-backed COW and any mount under the pinned `/dev/shm/tmp.<id>` directory) and refuses `wipe_snapshot_not_ours` otherwise; with no leftover it answers `snapshot=absent`. It never detaches or deletes a volume. See [A leftover snapshot](#a-leftover-snapshot-snapshot_clear). Owner-gated by the same environment as `wipe`. |
| `wipe` | `WIPE-GIT-DATA` | detaches and then deletes, at the provider API, the plaintext volume the owner names by `volume_id`, after the full evidence front. Owner-named, environment-approved. See [The wipe](#the-wipe-dl-2-10138--6897). |
| `wipe_finish` | `WIPE-FINISH-GIT-DATA` | finishes a wipe that stopped between its detach and its delete; takes `volume_id` and `origin_run` (the original `wipe` run). Makes zero detach calls. |

The wipe family also takes `volume_id` (and `wipe_finish` also `origin_run`), refused for every other mode. The headless `pending_deployments` approval form is never valid for any of the three.

### Downtime and blast radius (read before approving each dispatch)

Per `hr-prod-host-config-change-immutable-redeploy`, every mode states what it takes down. Each figure
names where it was measured; a figure marked *not measured* is an upper bound or a floor, never a
promise.

| mode | what stops serving | for how long | source |
|---|---|---|---|
| `proof` | nothing | n/a | read-only |
| `unfreeze` | nothing | n/a | removes the sentinel and restarts `git-data-gc.timer` (exit 6 if it will not start) |
| `flip` | **web-1's app container restarts** (web-1 is the singleton ingress, ADR-143 D2); the freeze refuses git-data store writes for the window between freeze and unfreeze | the same-version redeploy takes ~75 s as a release deploy job (runs 36970234398 and 36962950359, 2026-10-02: 74 s and 77 s wall time, both hosts). The container's own unavailable window is inside that and is *not measured*: no per-host availability probe exists. The job bounds are 2400 s for the redeploy and 900 s for the finalizer's unwind. | `gh run view <id> --json jobs` on the two runs; `track.sh` bounds |
| `rollback` | the same web-1 container restart, with the flag off; git-data keeps serving | as `flip`, plus the erasure probe that follows | as above |
| `flip` to `rollback` (the flag-on window, #8211) | **no host stops, but the app runs the flag-on path for any user who opens a workspace or starts a session** from the flip's redeploy until the rollback's redeploy has restarted both hosts: a session's working tree is created under `WORKTREE_ROOT` on the web host (in the container's writable layer) and replicated to git-data only at session end. A session killed by a redeploy never replicates, and the rollback's redeploy discards every tree under `WORKTREE_ROOT`, so a session killed or still running at the rollback loses its unreplicated work (it may be the only copy). A user opening an existing workspace in the window can find it missing until the rollback. Delete Account inside the window removes both `/workspaces/<id>` and the `WORKTREE_ROOT/<id>` tree, on the serving host only (see the run sheet's Art. 17 rule) | *not measured*: it is the minutes between the flip's per-host `enabled` readback and the rollback's per-host `disabled` readback, so it includes the rollback's redeploy and the second dispatch's approval wait; the first run records it in the evidence block | `apps/web-platform/server/workspace-resolver.ts` (`getWorkspaceWorktreeRoot`, `isGitDataStoreEnabled`), `apps/web-platform/infra/lib/docker-run-tuple.py` (the mounts), `apps/web-platform/server/git-data-replication.ts` (replication at session end) |
| `redeploy` | the same web-1 container restart; no flag or host change | ~75 s | as above |
| `refs_assert` | nothing | n/a | read-only: the access gate, the store probes and one host session that runs a single read of the refs. It holds the `web-1-swap` group while it runs, so it blocks a deploy for its duration, as `proof` does |
| `wipe_check` | nothing | n/a | no volume or provider state changes: provider API reads, a Better Stack read and one host-side session that creates and removes a transient host-local device-mapper snapshot (mounted read-only; a killed run can leave it, see `snapshot_clear`) |
| `snapshot_clear` | nothing | n/a | removes one LEFTOVER host-local device-mapper snapshot of the plaintext device, its loop device and its RAM copy-on-write file; no volume or provider operation |
| `wipe`, `wipe_finish` | nothing stops: git-data keeps serving from the LUKS volume. The retired plaintext volume (not serving since boot) is detached, then deleted at the provider API; no web restart, no flag write, no freeze. During `wipe` (and `wipe_check`), a transient host-local device-mapper snapshot of the kernel read-only plaintext device (copy-on-write file in RAM) exists on the git-data host and is removed before the run continues | *not measured*: no destructive run has happened; the job bound is 30 min (`timeout-minutes: 30`) | `.github/workflows/git-data-cutover.yml` job `wipe`; [The wipe](#the-wipe-dl-2-10138--6897) |
| `git-data-host-rotate` | **git-data is destroyed and rebuilt**: it serves nothing from the destroy until the new host's `boot_complete`, and every Article 17 erasure is refused and logged in that window (see below) | at least 12 min 15 s: the one recorded replace job ran that long before its boot poll budget expired with no `boot_complete` (run 35979304442, 2026-09-24, a failed boot; the poll step ran 09:09:47 to 09:19:37). A *successful* replace has *not been timed* in this record; record its job duration here after the first rotate. The pin redeploy that follows adds the ~75 s web swap. | `gh run view 35979304442` |

web-2 is a standby outside the ingress rotation (ADR-143 D2), so its swap has no user-visible effect.

**What a user sees while git-data is not serving (rotate) or the freeze is held (flip).** A Delete
Account request is refused by the store wrappers, the account deletion itself still completes, and each
refusal is a logged Art. 17 event (`op:git-data-bare-repo-erasure`). Before the first flip nothing is
lost, because the store is empty. After a flip the claim weakens: the app deliberately does not gate
erasure on the flag, so a re-flip or a freeze stranded after the first window can leave real repositories
behind, and the per-id re-erasure path for a populated store is the durable pending ledger plus the
`cron-git-data-erasure-redrive` cron (#8211, the CPO condition): every non-erased outcome is recorded at
deletion; the cron runs every 15 minutes and retries each row at most once an hour until the host reports
`erased`. It erases only an id whose account is really gone (`git_data_erasure_owner_gone`): a row whose
owner still exists, such as an aborted deletion or a wrong seeded id, is kept, never erased, and warned once
per run as `owner_still_exists`. Ids refused before the ledger was live, or whose ledger write failed, are
swept from Sentry (`op:git-data-bare-repo-erasure`, from the start of the window) and seeded into it with the
cron's manual event (`data.ids` plus `data.requested_at`, the original request time, so the Art. 12(3) clock
is not restarted). The ledger itself is Sentry-visible only through that cron: the oldest pending age of
rows whose owner is gone is gauged every run (a row whose owner still exists is an aborted deletion: it is never
erased and warns separately after 3 days), and at 20 and 28 days the cron raises Sentry **error issues** (`escalation=20d`, `28d`),
which the Sentry alert `git-data-erasure-redrive-escalation` emails (a fleet-wide refusal, `reason=no_erasure_progress`, is
emailed earlier by `git-data-erasure-redrive-no-progress`; #10914). Those two rules are a hard precondition of the real flip:
they count only once `apply-sentry-infra.yml` has applied them, `scripts/sentry-alert-live-fidelity.sh` passes against the live
org, and the forced-event proof below has a named recipient. They cannot see a dead cron (no event, no page): routing the cron's Sentry monitor into `cron_monitor_failure` is the
second PR of the Sentry README's two-PR rule and is also a precondition. That gap covers a dead OR FAILING cron: a heartbeat
`?status=error` and the stage-failure ERROR events match neither rule either.
Reading it without SSH: liveness is the `scheduled-git-data-erasure-redrive` monitor's check-ins (a run that did not complete its
bookkeeping checks in `?status=error`), and the run-complete info event (`op:git-data-erasure-redrive`, message "git-data erasure
re-drive run complete", with `byStatus`, which names the host's refusal reason, such as `unconfigured:pin_absent`) is emitted only
on a run that claimed a row or found one pending (an idle run emits none). Stuck rows show as `reason:no_erasure_progress` (the host refusals' scrubbed details and exit codes ride its extra) and `reason:live_owner_aged`; the age tiers as `escalation:20d|28d`. To seed ids swept
from Sentry, fire the manual event with the `soleur:trigger-cron` skill (`POST /api/internal/trigger-cron`) carrying `data.ids` and
`data.requested_at`. Unmeasured
residuals, for the Art. 30 entry: the manual event's `data.ids` are persisted in Inngest's event store and run
state (the cron's own steps keep ids inside the step and return counts only), and deleted ledger rows may
persist in Supabase backups. The Art. 12(3) one-month clock runs from the request,
not from the re-drive; see #9153 for starting that clock automatically. During a `flip`, the freeze window is bounded by the finalizer: a stranded
sentinel pages through the notify channel below.

**Reading the ledger's age and run counts without SSH (#10914).** A run that claimed a row or found one pending emits one info
event, `git-data erasure re-drive run complete`, carrying `oldestPendingAgeSeconds` (rows whose owner is gone),
`oldestLiveOwnerAgeSeconds`, `claimed`, `erased`, `pending`, `ownerPresent`, `driven` and `byStatus`; none carries an id. An
idle run (nothing claimed, empty ledger: the steady state, and the whole period before the flip) emits none, so an empty answer
means the cron is idle OR dead and says nothing about which: liveness is the `scheduled-git-data-erasure-redrive` monitor's
check-ins, never this read. Read the latest event with its age (an old `ranAt` is the last run that had work):

```bash
SENTRY_ISSUE_RO_TOKEN=$(doppler secrets get SENTRY_ISSUE_RO_TOKEN -p soleur -c prd --plain)
ORG='https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu'
ISSUE=$(curl -fsS -H "Authorization: Bearer ${SENTRY_ISSUE_RO_TOKEN}" \
  "${ORG}/issues/?query=feature%3Acron-git-data-erasure-redrive%20op%3Agit-data-erasure-redrive%20level%3Ainfo&statsPeriod=1h" \
  | jq -r '.[0].id // empty')
[ -n "${ISSUE}" ] || echo 'no run-complete event in the last hour: idle OR dead (check the monitor check-ins for liveness)'
[ -z "${ISSUE}" ] || curl -fsS -H "Authorization: Bearer ${SENTRY_ISSUE_RO_TOKEN}" "${ORG}/issues/${ISSUE}/events/latest/" \
  | jq '{ranAt: .dateCreated, ageOfReadSeconds: (now - (.dateCreated | sub("\\.[0-9]+"; "") | fromdateiso8601) | floor)}
        + ((.context // .extra) | {oldestPendingAgeSeconds, oldestLiveOwnerAgeSeconds, claimed, erased, pending, ownerPresent, driven, byStatus})'
```

`oldestPendingAgeSeconds` at or above 1,728,000 (20 days) is the escalation; 2,419,200 (28 days) is the last warning. The event
does not carry the total row count: `claimed` is capped at 25 per run and a row is claimed at most hourly, so it is a lower
bound, not the depth. A total count needs a gauge in the handler (a follow-up on #10914); this read is unverified against a live
event until the cron has run in production.

**Proving delivery with a forced event (#10914, owner-gated).** `scripts/sentry-alert-live-fidelity.sh` compares rule configuration
only (enabled, detector, frequency, triggers, action filters, live versus `alert-reference.json`); it never fires an event and never
reads `lastTriggered`, so a PASS does not show that anyone is emailed. After `apply-sentry-infra.yml` has applied the two rules, the
OWNER runs this step (it needs the project DSN from Doppler and a human at a mailbox); #10914 does not close without it. No SSH:

1. Send ONE synthetic test event through the Sentry ingest with the project DSN read from Doppler into a shell variable and never
   echoed (no `set -x`, no `echo`, no pasting it into a transcript). Tag it `feature=cron-git-data-erasure-redrive` and
   `escalation=20d`, with a message that DIFFERS from the handler's real tier messages (for example `SYNTHETIC delivery test for
   #10914, safe to resolve`), so the real tier-20d issue group is not pre-seeded and its own first event still fires the rule. Use the
   envelope or store endpoint on the DSN's ingest host (the DSN's public key and project id build the URL; see Sentry's
   "Envelope" / "Store" endpoint docs for the payload shape).
2. Confirm the rule fired: read `lastTriggered` for `git-data-erasure-redrive-escalation` with the Sentry README's existing
   "Read the live route" call (`GET .../organizations/${SENTRY_ORG}/workflows/`, `jq` on the rule's name) and check that it advanced
   past the time of step 1. An unchanged `lastTriggered` means the rule did not match: stop and diagnose before the flip.
3. Confirm a NAMED person received the email, and record who. `issue_owners` with the `ActiveMembers` fallthrough can deliver to
   nobody: when no code owner matches the event and no active member has issue-alert email enabled, `lastTriggered` still advances
   and the mail goes nowhere. The closing condition therefore needs a human to confirm receipt; a rule that fired is not enough.
4. RESOLVE the synthetic issue (never archive it: an archived issue fires no trigger on a later recurrence), then record the
   `lastTriggered` time, the recipient and the issue link on #10914.

### When a cutover run fails (the notify channel)

`git-data-cutover.yml` has a separate `notify-failure` job. It runs when the cutover job fails, is
cancelled or times out, and when a rollback's erasure probe fails even though the rollback itself
succeeded. It opens or updates a `ci/git-data-cutover` issue (the primary channel) and sends the ops
email (secondary, best-effort). The body carries the run URL, the mode and verdict words only.

| verdict in the notification | meaning | next step |
|---|---|---|
| `FREEZE_HELD` | the finalizer could not clear the freeze sentinel (this includes a failed `mode=unfreeze` run, unless it failed only on the gc timer: that is `GC_TIMER_STOPPED`) | the recovery dispatch printed in the body: `mode=unfreeze` with `lineage=cutover-<id of the run that WROTE the sentinel>` (the notifying run's own id only if it froze the store); read the flag state first, and sweep the Art. 17 refusals from the freeze start (the CLO deadline in #9066 applies) |
| `GC_TIMER_STOPPED` | the freeze sentinel is clear and only `git-data-gc.timer` would not start (`gc_timer_restart_failed` in the unfreeze step or finalizer log); the word does not say the rest of the run succeeded, so read any other failing step first (the finalizer may have unwound the flip). Gc stays stopped, so the weekly pack and prune is skipped (one missed run per week is the exposure) | re-dispatch `mode=unfreeze -f confirm=UNFREEZE-GIT-DATA` (no lineage input: the sentinel is already cleared; do not `gh run rerun` the flip for this). A second consecutive failure is a host incident, not a transient |
| `RECOVERY_FAILED` | the unwind did not complete | check the flag in `prd`, both hosts' `git_data_store=` lines and the sentinel before any re-dispatch |
| `PROBE_FAILED` | after a rollback or flip, the probe's store pre-flight refused, or provision, push or remove failed | the probe step log names `residue_left` when a synthetic repo survived (the next boot's store count then refuses, and `mode=proof` shows it as `store_not_empty`); `mode=proof` (read-only) re-verifies the STORE only: no mode re-runs the erasure probe (a second `mode=rollback` exits `nothing_to_rollback`), so a green proof is not evidence that erasure works, and Art. 17 for the window is discharged with the Sentry sweep (query under "Store not empty", step 3). No finalizer cleans the synthetic repository. The probe verifies the store first, so a git-data host that is still booting reads as its store verdict in the probe step log (`old_store_unmounted`, `store_not_on_mapper`, `store_unverified` or `cutover_frozen`) and nothing was pushed or removed; `cutover_frozen` is cleared with `mode=unfreeze` and the lineage of the run that wrote the sentinel (the proof refuses it too); a repositories directory that is missing then surfaces later as `probe_failed reason=provision` |
| `REFS_ASSERT_FAILED` | `mode=refs_assert` read the store and it does not show a replicated branch tip (a FAILED word in the Verdict map rows "Refs assert (FAILED)") | the run writes nothing to the store. Read the word in the failing step's annotation with the `verdict=` grep of [Reading REFS-CONFIRMED](#reading-refs-confirmed); R6, the account deletion and any flip stay blocked; not retried until a new rehearsal |
| `REFS_ASSERT_INCONCLUSIVE` | `mode=refs_assert` could not decide (an INCONCLUSIVE word, or a runner-side refusal before the host read); it is never evidence of non-replication | read the word, then the retry rule in [Reading REFS-CONFIRMED](#reading-refs-confirmed). A run with NO annotation (cancelled, or the reviewer rejected or let the approval expire) is `not read`: the owner re-dispatches |
| `FAILED` (no other word) | the run failed and its finalizer ran; it found no stranded freeze and no partial unwind | read the failing step in the run log; for `mode=proof` nothing on any host changed |
| `STATE UNKNOWN` | no finalizer output exists: the run was cancelled, timed out or lost its runner | read the flag, the sentinel and both hosts before anything else |

The wipe family (`wipe_check`, `wipe`, `wipe_finish`) reports through the same job with its own words, chosen before the generic logic, and no wipe word ever carries the unfreeze remedy: see the failure states S1 to S6 in [The wipe](#the-wipe-dl-2-10138--6897) and the Verdict map.

A failed run whose confirm step rejected the input (a typo in the confirm token, a bad mode) changed nothing and
does not notify. Not covered by the notify job, by platform design: a force-cancel (it skips `always()`), and a
pending run replaced by a newer dispatch in the `git-data-state` group before any job exists (a queued recovery
dispatch can vanish this way). A rollback that finds the flag already off (`nothing_to_rollback`) does not read a
held sentinel (its step says so; `mode=proof` reads it, and the `cutover_frozen` row below gives the lever); the deferred items are tracked in #9439 and #9897. Also open: flip resume arm B never unwinds the flag, and a rollback whose flag-off write landed but whose read-back failed leaves the fleet on the old env (a second `mode=rollback` exits `nothing_to_rollback`; `mode=redeploy` converges the fleet). The notify job is the only failure channel and has no fallback: if
it fails itself (no `RESEND_API_KEY`, an issues API error), the email step records its outcome in the issue, and a
failed `notify-failure` job shows red on the run's own summary, which is then the only signal.

### Quiet window before the flip (#8211, CTO ruling 2026-10-19)

The flip's flag-on window can strand a working tree under `WORKTREE_ROOT` that is a user's only copy, and web-2 has no SSH ingress, so no read can show it there. The control is a runtime kill-switch that refuses NEW agent sessions, plus a counts-only read of live sessions per host. Both ship with the flag `new-sessions-paused` **absent**, which means sessions are allowed; creating and flipping it are production writes and stay owner acts. **No `mode=flip` dispatch is safe until this control is merged, the flag is created and on, and the read-back below passes on both hosts** (the first live flip attempt on 2026-10-19 ran without it).

Owner commands (each needs a TTY and a typed `yes`, run from a worktree that holds the merged change):

```bash
bash plugins/soleur/skills/flag-create/scripts/create.sh new-sessions-paused --flagsmith-only
bash plugins/soleur/skills/flag-set-role/scripts/flip.sh new-sessions-paused prd on
bash plugins/soleur/skills/flag-set-role/scripts/flip.sh new-sessions-paused prd off
```

`flip.sh ... prd on` also writes the Doppler mirror `FLAG_NEW_SESSIONS_PAUSED=1` in `dev` and `prd`, and `off` writes 0, so a container that (re)starts while Flagsmith is unreachable comes up refusing during the window. A container that is already running holds the last value Flagsmith gave it for up to 10 minutes of Flagsmith failure, so a single slow Flagsmith response (the client waits 200 ms) does not re-open the gate. A stale mirror of 1 left after the window would pause the fleet on the next Flagsmith failure, so run the `off` command and confirm the mirror is 0 when the window closes. The window closes at the rollback (R5 reads `disabled` on both hosts), not before: while `GIT_DATA_STORE_ENABLED` is true, do not run `off`. It also closes when a failed run's finalizer reads `disabled` on both hosts, or when a run aborts before the flag write (the flag was never true); `off` is allowed then. If R3 reads INCONCLUSIVE the flag stays on and the pause stays on: stop and take it to the CTO for a ruling, do not improvise a path.

> **Superseded 2026-11-01 (#8211, CTO rulings), as to "while `GIT_DATA_STORE_ENABLED` is true, do not run `off`", for the first real flip only:** RF6 of the [Real-flip run sheet](#real-flip-run-sheet-8211) is the first deliberate exception: after a passed go gate the owner runs `off` with the flag true. A second, narrower exception ends a re-pause (never the first unpause): the `off` is allowed only after a named cause is cleared, a fresh RF2 pair confirms the re-pause is in force, and the owner records the cause in the owner's own typed words. A cause is cleared when a deliberate deploy is finished (green run, both hosts `enabled`, heartbeats alive, `deploy_in_flight` clear, zero data-integrity rows since the deploy; zero rows after a deploy that dropped the exemption is not a replication proof) or when a signal-group cause is followed by a complete fresh go-gate pass (RF5) whose window starts after the cause was cleared (if that pass cannot run, the re-pause stays and the question goes to the CTO). An unknown loss count (RF7) stays unknown after the re-pause ends. A re-pause caused by the data-integrity group never ends by `off` on the owner's call: it ends by rollback or a CTO ruling. Any other `off` with the flag true stays forbidden.

> **Superseded 2026-11-01 (#8211, CTO ruling), as to three sentences above, for the first real flip only:** "The window closes at the rollback (R5 reads `disabled` on both hosts), not before" does not hold for the pause, which ends at RF6 or at the end of a re-pause (the flag-on window itself runs to the rollback or RF9). "`off` is allowed then" (for a failed run's finalizer reading `disabled` on both hosts, or a run that aborts before the flag write) also needs the freeze sentinel clear, because the freeze step runs before the flag write (the read-state rule, case 1 of the [Real-flip run sheet](#real-flip-run-sheet-8211)). "A container that is already running holds the last value Flagsmith gave it for up to 10 minutes of Flagsmith failure" is incomplete: when Flagsmith does not answer the code returns the last value or the baked mirror, so a container baked with mirror 1 refuses a new session whenever Flagsmith does not answer (see RF6).

**What it refuses:** a new or resumed agent session (cc `dispatchSoleurGo` with no live Query, legacy `sendUserMessage` and `startAgentSession`), a first message on a new conversation (before the conversation row is created), `POST /api/repo/setup` and `POST /api/repo/create` (503, `Retry-After: 300`, code `quiet_window`, the connect-repo page shows calm retry copy), and the auto-sync agent. A refused message is **not** persisted and not sent: the user sends it again after the window. While the window is on, starting or resuming another conversation does not abort a legacy session that is already running.

**What it does not cover (the read-back does not either):** sessions started by Inngest functions (`spawnClaudeEval` crons run in ephemeral clones, not under `WORKTREE_ROOT`; `agent-on-spawn-requested` touches no host filesystem), the volume-bound Inngest reconcilers, KB upload/edit/sync and repo disconnect (they act through GitHub and only pull, so they cannot create an only-copy tree), the support route (it goes through `dispatchSoleurGo`, so it IS refused), and a warm turn on a session that is already live. Check the volume-bound Inngest functions are idle before dispatching.

**Read-back before dispatching `mode=flip`** (both hosts, by `host_name`: `soleur-web-platform` is web-1, `soleur-web-2` is web-2). One line per minute per host:

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 10m --grep 'agent_sessions_live=' --limit 400 \
  | jq -r '"\(.dt) \(.raw|fromjson|.host_name) \(.raw|capture("(?<line>agent_sessions_live=[0-9]+ cc_queries=[0-9]+ legacy_sessions=[0-9]+ starting=[0-9]+ new_sessions_paused=[01] refused_since_last=[0-9]+)").line)"' | sort
```

Proceed only when, for EACH host: the newest row is under 2 minutes old (a stopped container emits nothing, so an old green row proves nothing) (the `flip` workflow's own bound is stricter: the newest row per host must be at most 75 s old, one 60 s tick plus 15 s ingest slack, so a row that passes this by-hand reading can still be refused there), and the last two rows at least 90 seconds apart both read `new_sessions_paused=1` and `agent_sessions_live=0`. `agent_sessions_live` is cc queries + legacy sessions + `starting`, where `starting` counts entry calls still in flight (a start that passed the gate but has not registered yet), so it is an upper bound and never reads 0 while a clone is mid-flight. `refused_since_last` is the number of real refusals since the previous row: a non-zero value is the off-box proof that the gates fired.

Treat any row with `new_sessions_paused=0` from the moment of the pre-flip read until after the exit read (`mode=proof`) or the rollback as an **abort**, and read both hosts again immediately before and immediately after the `mode=flip` dispatch. Refusal reaches a host within the 30 s flag cache TTL. A host that emits no row at all is not quiet; it is unread.

> **Superseded 2026-11-01 (#8211, CTO ruling), as to "Treat any row with `new_sessions_paused=0` ... as an **abort**", for the first real flip only:** the criterion ends at RF6. Rows reading `new_sessions_paused=0` after RF6 are the expected state, and rows reading 1 after RF6 can be intermittent Flagsmith timeouts against the mirror baked at the last deploy (see RF6).

> **Superseded 2026-12-02 (#12983, CTO ruling), as to the named causes of the second exception in the first 2026-11-01 note above:** the named causes include the #12983 load-balancer create window (`cf-lb-a-record-gaplessness-verify.md`, "Fresh create on the Soleur account"), which is a re-pause under that exception while `GIT_DATA_STORE_ENABLED` is true. When its step 6 release ran, the cause is cleared by the deploy criteria of that exception (green run, both hosts `enabled`, heartbeats alive, `deploy_in_flight` clear, zero data-integrity rows since the release start). When the create is abandoned before any release, the cause is cleared by a step 3 listing that shows no load balancer (or lists `app.soleur.ai` with `enabled=false`). When the window was opened for a `mode=drain` that re-enables a disabled load balancer (`web-host-replace.md`), the cause is cleared by exit item 8. A data-integrity row inside the window means `off` waits for a CTO ruling. This survives RF9. Surviving RF9 does not lift the RF7 rule "After RF6, before a rollback or any deploy while the flag is true": the step 6 release is such a deploy, so the fresh RF2 re-read and the owner's typed "deploy and accept the loss of N sessions" apply immediately before it. The exit paths are items 1 to 8 listed under step 6 of `cf-lb-a-record-gaplessness-verify.md` (items 1 to 7 of the ruling at <https://github.com/jikig-ai/soleur/issues/12983#issuecomment-7339646144>; item 8 added by CTO ruling 2026-12-02 on PR #13348).

> **Superseded 2027-01-01 (#15006, CTO ruling), as to the named causes of the second exception in the first 2026-11-01 note above:** the named causes include a pause that the owner started to stop the session-start step that loads newer saved work (#15006; `unsaved-copies-at-a-redeploy.md`, "How to stop it"). It is a re-pause under that exception while `GIT_DATA_STORE_ENABLED` is true. When a release that takes the step out or repairs it ran, the cause is cleared by the deploy criteria of that exception (green run, both hosts on that release and `enabled`, heartbeats alive, `deploy_in_flight` clear, zero data-integrity rows since the release start). When nothing is released, the cause is cleared only by a CTO ruling on #15006 that the step did not load the wrong work; until then the pause stays. In both cases the fresh RF2 pair and the cause in the owner's own typed words still apply before `off`. A wrong load is not by itself a data-integrity row; a data-integrity row since the pause began means `off` waits for a CTO ruling. The release is a deploy under "After RF6, before a rollback or any deploy while the flag is true": the fresh RF2 re-read and the owner's typed "deploy and accept the loss of N sessions" apply immediately before the merge that starts it. For this cause N also counts each active tester who says that they would lose changes, or who does not answer; such a tester does not make N unknown. After `off`, confirm that the mirror reads 0; a host deployed during the pause can still refuse a new chat when Flagsmith does not answer, until the next deploy (RF6). This survives RF9.

### Flag-on rehearsal finding: the container egress rule (#8211, 2026-10-24)

With `GIT_DATA_STORE_ENABLED=true` the app container's git fetch over `ssh://git@10.0.1.20/...` hung until its timeout (Better Stack `op=git-data-overlay`, `killed:true`, `signal:SIGTERM`, empty stderr). The CTO's diagnosis (2026-10-24, about 90% confidence, not yet measured): the container egress chain (`SOLEUR-EGRESS`, default drop) admitted nothing for the git-data host, while the host's own `web-git-data-probe` leaves through host OUTPUT, never that chain, and stayed green. The fix adds one accept (`ip daddr 10.0.1.20 tcp dport 22`) and bounds the app's connect (`ConnectTimeout=8`, `ServerAliveInterval=6`, `ServerAliveCountMax=2`), so a blackhole now reads `Connection timed out` inside the budget.

Required after the merge, before the next `mode=flip` dispatch, with no host replace: the rule reaches web-1 through the infra-apply workflow and web-2 through the deploy-pipeline apply workflow (`deploy_pipeline_fix_web2`), both fired by the merge. Treat the flip as blocked until (a) the web-1 apply's SSH stage concluded `success` (not skipped by `ssh_token_gate`: no "SSH stage SKIPPED" ops email) and (b) the post-apply assertion `dedicated-git-data-22-accept` ran on BOTH web-1 and web-2. That assertion proves the rule text is in the live chain ahead of the default drop, not that a container reaches the host; the container-originated probe is the separate flip preflight (PR-E). The measurement is no `killed:true` on `op=git-data-overlay` after the next rehearsal.

### Before the first `flip`: the rollback rehearsal

The first real flip, after this rehearsal, is sequenced in the [Real-flip run sheet](#real-flip-run-sheet-8211).

The first `flip` is not authorized until a flip-then-rollback rehearsal has run once with the erasure
probe passing after the rollback. Its evidence block is recorded below ([Rehearsal 1 record](#rehearsal-1-record-2026-10-24)): mechanics passed, Level 2 NOT exercised, so this condition is NOT yet discharged.
The probe proves the HOST wrapper contract (provision, fenced push and remove with a synthetic id through the
CI root key); it does not exercise the app's own erasure path (`removeGitDataRepo` with its pin and ssh client in
the redeployed web container). That is why Level 2 below is required: the CLO ruled on 2026-10-12 that Level 1
alone does not discharge the #8211 Art. 17 condition, and that Level 1 is never worded "erasure verified".

> **Superseded 2026-10-31 (#8211), as to "this condition is NOT yet discharged":** Rehearsal 2 reached Level 2 with REFS-CONFIRMED and a clear exit read after the account deletion; see [Rehearsal 2 record](#rehearsal-2-record-2026-10-31). The Rehearsal 1 text above is kept as the record of that run.

Ruled by CTO agent, 2026-10-19 (`knowledge-base/project/specs/archive/20261020-094500-feat-git-data-cutover-resume-8211/cto-rulings.md`): this
section is the run sheet; it adds no mode and no dry run. **The rehearsal flip IS a production flip**: `flip`
freezes the store, writes `GIT_DATA_STORE_ENABLED=true` into Doppler `prd`, redeploys both web hosts and writes
`GIT_DATA_LUKS_CUTOVER_AT`. Everything below makes the flag-on window short and its consequences read; it does not
make the window a drill (see the `flip` to `rollback` row of [the blast-radius table](#downtime-and-blast-radius-read-before-approving-each-dispatch)).
Design source, read-only: `knowledge-base/project/specs/archive/20261013-002507-feat-one-shot-git-data-luks-cutover-8211/design-rollback-rehearsal.md`
(sections cited as "the 10-12 design") and `knowledge-base/project/specs/archive/20261019-105503-feat-git-data-cutover-recheck-8211/rehearsal-run-sheet.md`.
Where this section differs from those two, this section and the CTO rulings win; the differences are the dropped `WORKTREE_ROOT`
directory read (R3b), the session-refusal control being required rather than optional, and the window end defined below.

**Authorization.** Every dispatch below is its own owner-named command, with the environment approved by the owner in
the owner's own session. A menu answer, an earlier "go" or the approval of the flip is not authorization for the
rollback or the exit read (`hr-menu-option-ack-not-prod-write-auth`). An agent reads, prepares the record PR and waits:
an agent never approves its own dispatch, and the headless `pending_deployments` form is not used for R1, R4, R6 or R7.
No Standing Delegation covers any step here. `web-platform-infra-apply` allows self-approval (one reviewer,
`prevent_self_review=false`, read 2026-10-19), so the two-key control is procedural (#10343). Dispatch on `main` only.

**Level 2 is an OWNER-RUN sequence.** No script creates the synthetic account, drives its one session, deletes it or reads
back, and none is built (Ruled by CTO agent, 2026-10-19): `POST /api/account/delete` needs the synthetic user's own
authenticated session and a body `confirmEmail` that matches, so a script would hold a standing production credential to
automate a two-step owner action. The owner creates and signs in the Soleur-owned synthetic account (its id is the
repository name; it holds no real personal data and is cited by hash only), runs the one session, and issues the delete
from that account's own session. An agent cannot drive any of these steps and does not propose to. In this section
"synthetic account" always means that account and "credential canary" always means the post-rotation check of the owner chain; the word
"canary" alone is not used.

**Rules that hold for the whole window and after it.**

- **No rotate or credential change inside the flag-on window and never after the flip. No credential canary and no
  `apply-web-platform-infra.yml` dispatch inside the flag-on window. No merge to `main` inside it either.** The bans start at
  the R1 approval. The measured window is the time from the flip's per-host `git_data_store=enabled` readback to the rollback's
  per-host `git_data_store=disabled` readback: the app reads `GIT_DATA_STORE_ENABLED` from the container environment, which a
  redeploy bakes in, so the flag-on path runs until the rollback's redeploy has restarted both hosts, not until the flag-off
  write (and it starts at the flip's redeploy, which precedes its readback). A merge to `main` that touches app or plugin paths
  produces a release whose `workflow_run` deploy restarts the containers and kills live sessions without replicating them; that
  deploy shares the `web-1-swap` concurrency group with the cutover job, so it can delay or displace the pending rollback. A `git-data-host-rotate` dispatch destroys the LUKS volume, which from the flip on may
  hold the only copy of the replicated repositories; the rotate guard refuses it with `store_dirty` once any run executed
  the flag-write step, and the rehearsal flip is such a run once it reaches the flag write, so after R1 no rotate is
  dispatchable (the break-glass is
  [When a rotate is needed after the flip](#when-a-rotate-is-needed-after-the-flip-10175), and it is the one route after the flip, containment only until #8571). The
  credential rotations are the owner's priority call and the rehearsal does not technically depend on them
  (`precondition_8209_open` reads only that `DOPPLER_TOKEN_INFRA_PRIVILEGED` is present), but they, and their credential canaries,
  are done before R1. A credential canary that is an `apply-web-platform-infra.yml` dispatch (the no-op apply of step 2c of `knowledge-base/project/specs/archive/20261019-105503-feat-git-data-cutover-recheck-8211/owner-command-chain.md`, the owner's credential-rotation chain)
  also consumes one slot of the d6 window below; the other canaries do not.
- **D6 and the real flip (Ruled by CTO agent, 2026-10-19).** A fresh `git-data-host-replace` plus a `GIT_DATA_LUKS_KEY` rotation is
  required before the FIRST flip of any kind, and that first flip is the rehearsal. The rehearsal flip executes the flag-write step, so
  the rotate guard refuses every later rotate and the real cutover rides the rotate stamp that preceded the rehearsal (2026-10-14, run
  38583657167), not a rotate "immediately before" it. ADR-220 D6's claim that nothing planted during the read-only period survives into
  the cutover is therefore established only as of that rotate; the real flip is covered for the period since by the rehearsal's R7
  `proof` reading `clear`, the pin fingerprint matching the rotate run's, and the heartbeat, but not by a fresh host. The
  `d6_replace_stale` remedy text that demands a rotate before every flip is stale for the real flip, and the stamp must still be inside
  the 100-run window at both flips.
- **The d6 stamp must still be inside the 100-run window at each flip dispatch.** The flip reads the 100 newest
  `workflow_dispatch` runs of `apply-web-platform-infra.yml` on `main` (`gh run list --workflow apply-web-platform-infra.yml
  --branch main --event workflow_dispatch --limit 100`). If the rotate run has aged out the flip refuses `d6_replace_stale`
  and the rotate guard forbids a new rotate: a deadlock (#10216). Re-read the index at R0 and again before the real flip.
- **The window is held quiet by the session-refusal control, not by a count.** Counts are point-in-time reads, not
  refusal. Under the `single-user incident` threshold a zero count never discharges the window; precondition 1 below names what
  does. The one session permitted inside the window is the synthetic account's, so the control exempts that named account (Ruled by CTO agent, 2026-10-23, #8211; this paragraph is the record). That supersedes the 2026-10-19 premise that only a canary can create a tree in the window: the exempt session creates one by design, and it is the owner's R3 session. Mechanism: the owner sets `QUIET_WINDOW_EXEMPT_USER_ID` in Doppler `prd` to the synthetic account's id (one lowercase UUID). A malformed value (empty, a list, uppercase, padded) exempts nobody, but a well-formed WRONG id exempts whichever account owns it, so **verify the id is the Soleur-owned synthetic account, never a real user, before setting it**. `newAgentSessionsRefused` lets only that exact id through while the pause is on, at the five refusal gates (cc-dispatcher, both agent-runner gates, the ws-handler first-message check, `POST /api/repo/setup` and `/create`) and at the ws-handler supersede-abort skip (the exempt account's in-flight session is aborted by a new conversation like any other, so R3 uses one conversation); auto-sync stays refused for it too. The exemption is per account, not per session: nothing limits it to one session, so "one session" is the owner's discipline, and the account must be a member of no shared workspace and hold no real repository, since the gates key on the caller and not the workspace. The container's environment is fixed at its `docker run`, so only a redeploy changes what a host sees (restarting the same container does not; whether Doppler reaches a running container without one is unverified). The flip's own redeploy does NOT help: R1's pre-reads precede it. So set the variable in Doppler and load it with a separate same-version `mode=redeploy` BEFORE R1, then confirm `exemptConfigured=true` on BOTH hosts (measured 2026-10-23: `false` until that redeploy, `true` on both after). **Unset it before dispatching R4**, so the rollback's redeploy clears it (R7 is a `proof` and redeploys nothing). A hotfix redeploy before R4 would drop the exemption mid-R3 and refuse the account's next message: harmless, and the reason no merge to `main` is allowed in the window. Read-back: the reporter's structured fields carry `exemptConfigured` (a boolean, never the id), read per host with the same query window as the session count, decoded from the row's structured fields (the row's `raw | fromjson | .message` is an object holding `newSessionsPaused`, `agentSessionsLive` and the other pino fields, measured on production rows 2026-10-23; `exemptConfigured` joins them once this build is deployed, so it is absent from every row before that): `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 10m --grep 'agent_sessions_live=' --limit 400 | jq -r '"\(.dt) \(.raw|fromjson|.host_name) exemptConfigured=\(.raw|fromjson|.message.exemptConfigured)"' | sort`. The same freshness rule applies (newest row per host under 2 minutes old). Confirm the variable's NAME exists in `prd` without reading its value, at R0 and again that it is gone before R4: `doppler secrets --only-names --json -p soleur -c prd | jq -e 'has("QUIET_WINDOW_EXEMPT_USER_ID")'`. `exemptConfigured=false` on either host before R1 means the variable did not load (no `mode=redeploy` since it was set) or is malformed, and a malformed non-empty value also raises one Sentry warning `feature:quiet-window op:exempt-config-invalid` (length only). Proof the exempt session ran: a Sentry issue search on `feature:quiet-window op:exempt-pass` with `statsPeriod=24h`, read with `SENTRY_ISSUE_RO_TOKEN` from Doppler `prd` as in [Store not empty](#store-not-empty-store_not_empty) step 3 (an info event, mirrored at most once a minute with a `passes` count that is a lower bound, hashed id; delivery is unmeasured, so an EMPTY result does not prove the session did not run); the exempt pass is not counted in `refused_since_last`, so proof that real users stayed refused is `refused_since_last` above 0 on the reporter line in the window, and proof the exemption is gone is `exemptConfigured=false` after R4 plus a refused retry from the synthetic account. The reporter line itself is unchanged and still reads the global state. The control still FAILS OPEN on an unreadable flag (last value held 10 minutes, the Doppler mirror keeps it on), so the per-host line, not the flag, is the proof.
- **No host is read over SSH by hand** (`hr-no-ssh-fallback-in-runbooks`); web-2 has no SSH ingress, so its log line is its
  only evidence. The only host reads are the workflow's own.
- **Where a working tree lives, and what a redeploy does to it (Ruled by CTO agent, 2026-10-19).** `WORKTREE_ROOT` defaults to
  `/var/lib/soleur/worktrees` and the run tuple mounts only `/mnt/data/workspaces:/workspaces` and the plugins directory, so a tree
  under it sits in the container's writable layer. It is not replicated until session end and is lost with the old container at the
  rollback redeploy: a session killed or still running at the rollback loses its unreplicated work. R0 therefore adds a names-only
  listing of the `prd` Doppler config for `WORKTREE_ROOT` (no value read). Absent: the default above holds. Present: do not dispatch
  R1 until the CTO or the owner has classified where it points. This is a configuration name check, not the tree listing that was ruled
  out.
- **Art. 17 inside the window (Ruled by CLO agent, 2026-10-19; v1 internal attestation, not external counsel).** While the flag is on,
  Delete Account (`deleteWorkspace`) removes both `/workspaces/<id>` and `WORKTREE_ROOT/<id>` on the serving host (#8211). The tree is
  host-local and only the in-process session is aborted, so a tree on the other web host is not reached. A tree the reap could
  not remove, or only moved aside, is reported to Sentry (`op:workspace-tree-erasure`, from Delete Account and from repo disconnect, paged by the
  `art17-workspace-tree-erasure-incomplete` rule; the cascade continues) and is released only when the rollback swap replaces the
  container (storage released, not overwritten, and its absence is not observed); a `removeGitDataRepo` call inside a freeze span
  is refused and logged as an Art. 17 event. The rehearsal flip may run with the
  per-id re-erasure path's paging (#10914) still open ONLY while the built session-refusal control holds, shown by the control's per-host reporter line
  (`new_sessions_paused=1` in the quiet-window build's current draft; the control fails open on an unreadable flag, so the flag alone
  proves nothing) on both hosts before R1 and again immediately before R4. An owner acceptance does not substitute for the control on
  this limb, and without it the rehearsal does not start. Record every refused erasure in the window (Sentry
  `op:git-data-bare-repo-erasure`, hashed ids; resolve the issue after the sweep, never archive it) and the number of account
  deletions in the window, or write "not measured". A request received in the window whose control line, per-host `disabled`
  readback and R7 `clear` all hold is recorded as "received in window, bounded by R4, not observed erased"; any failed read opens a
  `clo-attestation` issue with the Art. 12(3) deadline (one month from the request) in its title and keeps the first real flip
  blocked. The owner's dispatch approval covers the production-flip risk, not an Art. 17 shortfall. After a rehearsal whose R7 read `clear`,
  with the flag off and no store-enabled window since, the emptiness discharge of host-key step 5 remains available until the real
  flip, although "`GIT_DATA_STORE_ENABLED` has never been on" is no longer literally true. This exception covers the rehearsal flip
  only: the per-id re-erasure path stays a hard precondition of the first REAL flip (Ruled by CTO agent, 2026-10-19). It is
  built (the ledger and `cron-git-data-erasure-redrive`, #8211) and its paging rules are declared (#10914; live only once applied and `sentry-alert-live-fidelity.sh` passes). The `deleteWorkspace` that also
  reaps `WORKTREE_ROOT/<id>` is built (#8211).
- **Reading the working-tree erasure signal (#8211).** A Delete Account or repo disconnect whose local reap failed (a root not
  removed, a tree only moved aside, a child killed at its time limit) raises a Sentry event with `op:workspace-tree-erasure` and
  pages through `art17-workspace-tree-erasure-incomplete`. List the issues (same token and org as [Store not empty](#store-not-empty-store_not_empty)
  step 3), then read each issue's events; `extra.failedRoots` (`workspaces`, `worktree`, or `resolver:<root>`), `extra.failureKinds`
  (`moved-aside`, `survived`, `recreated`, `timeout`, `error`) and `extra.errorCodes` say what failed, and no path or raw id is carried:

  ```bash
  SENTRY_ISSUE_RO_TOKEN=$(doppler secrets get SENTRY_ISSUE_RO_TOKEN -p soleur -c prd --plain)
  curl -fsS -H "Authorization: Bearer ${SENTRY_ISSUE_RO_TOKEN}" \
    'https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/issues/?query=op%3Aworkspace-tree-erasure&statsPeriod=14d' \
    | jq -r '.[].id'
  # for each issue id:
  curl -fsS -H "Authorization: Bearer ${SENTRY_ISSUE_RO_TOKEN}" \
    "https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/issues/<issue-id>/events/?full=true" \
    | jq -r '.[] | [.dateCreated, (.tags[]? | select(.key == "feature") | .value), ((.context // .extra) | [.failedRoots, .failureKinds, .errorCodes] | tostring), ((.context // .extra) | .userIdHash // .workspaceIdHash // "no-id-hash")] | @tsv'
  ```

  The id is hashed (`userIdHash` on account-delete, `workspaceIdHash` on disconnect): to find the event for a known id, hash that
  id with `SENTRY_USERID_PEPPER` from Doppler `prd` (HMAC-SHA256, hex) and compare. A hash equal to the literal `pepper_unset`
  means the pepper was missing in the emitting process, so the events cannot be matched to an id. Resolve the issue once a
  container replacement has released the tree (its absence is not observed), never archive it (an archived issue fires no trigger).
**Preconditions for R1.** Every item of "Preconditions for the flip" above holds, except that the per-id re-erasure item is narrowed
for the rehearsal flip by the Art. 17 rule above; the workflow enforces part of them and the owner holds the rest. The `Verify required secrets present` step refuses `flag_write_credential_absent`. The `Flip preconditions`
step refuses `precondition_8209_open`, `pin_fault_paging_absent`, `d6_replace_stale`, `d6_last_rotate_failed`,
`d6_rotate_in_flight`, `d6_run_unreadable`, `deploy_in_flight`, `live_image_stale`, `sandbox_deny_floor`, `pause_not_on` and `pause_unread`. The flip's proof
refuses `store_not_empty`. A flag that already reads `true` is NOT refused by `flip`: it is resume arm B (the write is skipped
and the redeploy runs), so the R0 read that the flag is not `true` is the only control (`flag_already_true` is a `mode=proof` verdict).
The workflow does not enforce the following, so the owner holds them:

1. **A session-refusal control is merged and on from before R1 until after R4, and an active-session read exists.** This is
   required, not optional (Ruled by CTO agent, 2026-10-19), and there is no owner-acceptance alternative: an acceptance would be
   the owner accepting the stranded-user-work risk that the control removes, and that path was ruled out. Neither the control nor
   the read exists in the repository yet (a quiet-window control with a counts-only session read is a separate build; this
   section does not claim it). Until both are merged and the control's flag is created (a production write, the owner's), R1 is
   not dispatchable, and every session-count step below has no source: a missing count means do not dispatch, never proceed.
   With refusal held from before R1 only the synthetic account can create a working tree in the window, which is why no
   `WORKTREE_ROOT` directory read is built or required.
2. **The heartbeat re-read at the flip dispatch** (until #9943 enforces it). Both `soleur-git-data-host-prd` (the binding one)
   and `soleur-git-data-prd` read `up`, and the newest `state=ok` event of `host_name=soleur-git-data` is under 15 minutes old
   and later than its newest `boot_complete`. See [Liveness heartbeat](#liveness-heartbeat-9438).
3. **A dated by-hand read of the other flip preconditions against live data** (d6 index, the two floors against `/health`, no
   release in flight, the pin-fault workflow, the flag absent or `false` and the stamp absent, host ids), taken the day of the dispatch and rerun at
   R0. The last record is `knowledge-base/project/specs/archive/20261020-094500-feat-git-data-cutover-resume-8211/precondition-read-2026-10-19.md`;
   it is a point-in-time read, not a standing fact. `deploy_in_flight` in particular reads `web-platform-release.yml` runs of
   event `workflow_run`: a merge to `main` starts one, so a flip dispatched after a merge refuses until it settles. Read also
   the unchecked boxes of "Preconditions for the flip" above (every merge-triggered apply `success`, the ssh client on the
   deployed build) and state the per-id re-erasure status per the Art. 17 rule above: the 2026-10-19 record did not read them.
4. **`DOPPLER_TOKEN_GIT_DATA_FLAG` is on the `web-platform-infra-apply` environment and its scope is UNVERIFIED** (both a scope too
   narrow to write and one broader than `GIT_DATA_STORE_ENABLED`/`GIT_DATA_LUKS_CUTOVER_AT`). No standalone probe is built (Ruled
   by CTO agent, 2026-10-19): the flip freezes before the flag write and the finalizer unwinds a write that fails (the
   `flag_write_attempted` marker), so a too-narrow scope costs one freeze window and surfaces in the rehearsal, where a failed
   flip is an acceptable outcome. The finalizer's flag-off write uses the same token, so it may itself fail (`RECOVERY_FAILED`,
   flag state unknown): after any failed flip read the flag in `prd` before anything else.

**Sequence.** Kind: R read-only, D owner-named dispatch (production), O owner-run production step, PR repository change.
`gh run view <id> --json jobs` shows step names and conclusions; the readback lines below are log lines, read with
`gh run view <id> --log`.

| Step | Kind | Command | Checks | A refusal or failure looks like |
|---|---|---|---|---|
| R0 | R | Re-run the by-hand precondition reads of item 3, read `/health`, read the flag VALUE (a non-secret boolean, read as a value and not as a name listing, because a name listing returns present for a `false` flag; absent or `false` is acceptable, `true` is NOT acceptable and means resume arm B, `flag_already_true`, and a failed read is `STATE UNKNOWN`; after a rollback the finalizer leaves the flag present and `false`, which is expected) and the stamp (presence; the rollback clears it, `cutover_at=cleared`), list the `prd` config names for `WORKTREE_ROOT`, read the control's reporter line per host and the session count (items 1 and the Art. 17 rule) | heartbeats up and liveness under 15 min; flag absent or `false`, stamp absent; the running version is at or above both floors; d6 index inside the window; no release in flight; the merge queue is empty (GraphQL `mergeQueue` entries read, and releases or applies in flight released or applied first); the control reporter line reads `new_sessions_paused=1` on both hosts (a pass/fail row, not a reading: Rehearsal 2 dispatched R1 with it 0; since #11704 the flip's preconditions step enforces it as well, so read it anyway) | any row differs: do not dispatch R1. A stale heartbeat means the host is dark, not a workflow problem. Heartbeats AND a quiet merge queue are preconditions of the window: merges to `main` inside it are banned, and other sessions refill the queue |
| R1 | D | `gh workflow run git-data-cutover.yml --ref main -f mode=flip -f confirm=FLIP-GIT-DATA`, then the `web-platform-infra-apply` reviewer approves, after the control line (both hosts, which must read `new_sessions_paused=1`) and the session count have been re-read | the `Flip preconditions` step, then the `proof`, freeze, flag write, redeploy of both hosts, per-host `enabled` readback, unfreeze, transactional probe, stamp | `::error title=git-data-cutover preconditions::verdict=<word>` with a `remedy:` line, before any host is touched. A failure after the flag write runs the finalizer (flag off, redeploy, unfreeze, gc restart): the rehearsal is FAILED and no rollback is needed. Follow [When a cutover run fails](#when-a-cutover-run-fails-the-notify-channel), never `gh run rerun` |
| R2 | R | `gh run view <flip id> --json jobs` for the step conclusions, `gh run view <flip id> --log` for the lines | every step `success`; the lines `host web-1: git_data_store=enabled observed` and `host web-2: git_data_store=enabled observed` from the step `Per-host git_data_store= assertion`; the stamp step `success` | a missing host line fails the assertion step and runs the finalizer |
| R3 | O | Before the window the synthetic account needs a VALID Claude credential (a session must be able to complete a turn) and a connected throwaway repository. Level 2 session: the synthetic account runs ONE agent session inside the window and the session ENDS (replication happens at session end; a session still live when R4 redeploys is killed and never replicates) | R3 has two verdicts. SESSION-ENDED: the owner attests the session ran and ended, and zero Sentry events `feature:worktree_lease op:git_data_replication_push` and `op:git-data-overlay` in the window, AND nothing in Better Stack over the window for any of the phrases `git-data replication push failed`, `git-data replication shed` and `ensure-workspace-repo silent fallback` (a hit counts only when the row's `op` is `git-data-overlay`: that default message is shared by the other ensure-workspace-repo ops), each read as `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since '<window start>' --grep '<phrase>'` and each exiting 0 (a failed read prints nothing too: first run the same command with `--grep 'agent_sessions_live='` and require rows). The Better Stack reads are the real check: Error-path reports reach Sentry as `feature=pino-mirror` without their tags (#8629), so the tag query alone reads zero for a failed push, a shed or a failed overlay. A `git-data-overlay-not-descendant` warn row does not change the R3 verdict: read the count in the window, record the reading in the rehearsal record, and do not ignore it (it means the overlay skipped adoption and kept a rescue branch). SESSION-ENDED is INCONCLUSIVE when the attestation is missing or a companion read was unclean or uncontrolled; only SESSION-ENDED lets R4 proceed, with the one exception the "R3 first-session reading" (after the Rehearsal 2 record) names: an INCONCLUSIVE whose only blemish is the expected first-session overlay row. REFS-CONFIRMED is a green `refs_assert` run after R4 and R5 with the flag off ([Reading REFS-CONFIRMED](#reading-refs-confirmed) defines it and the evidence binding). R6, the account deletion, any real flip and any retry beyond the synthetic account require REFS-CONFIRMED. While `GIT_DATA_STORE_ENABLED` is true the new-session pause stays on; the `off` command waits for R5 to read `disabled` on both hosts. A ref listing typed by the owner is never evidence. A repository existing, a `store_not_empty` verdict and a successful provision never count: on 2026-10-27 provisioning succeeded while every fetch and push was refused with `repo path does not resolve`. `proof` refuses while the flag is on, so only `refs_assert`, dispatched after R4 has turned the flag off (it refuses `flag_already_true` while the flag is on), reads the refs. Re-run 2026-10-27 (window 16:27-16:31Z): verdict FAILED — a clean Better Stack `git-data replication push failed` hit on web-1 at 16:30:17Z carried `! [remote rejected] main -> refs/soleur/worktrees/<id>/heads/main (shallow update not allowed)`; no `replication shed`, no overlay-fallback hits. The session ran and ended, but the verdict is not SESSION-ENDED, so R4 stays blocked. The fix reaches the host ONLY through the owner-gated `git-data-host-replace` dispatch — the transport wrapper is cloud-init baked, so merging changes no live host | none headless. The count of live sessions is `0` once it has ended |
| R4 | D | `gh workflow run git-data-cutover.yml --ref main -f mode=rollback -f confirm=ROLLBACK-GIT-DATA`, only after R2 and R3 reads SESSION-ENDED (or the first-session case in the "R3 first-session reading"), with the control line and the session count re-read immediately before | flag off, the same redeploy, per-host `disabled` readback, unfreeze iff the sentinel lineage is this run's, gc restart, transactional probe | `nothing_to_rollback` (exit 0) if the flip already unwound; `PROBE_FAILED` red after the unwind. Record the window: the flip's per-host `enabled` readback times to the rollback's per-host `disabled` readback times |
| R5 | R | `gh run view <rollback id> --json jobs`, then `--log` | `host web-1: git_data_store=disabled observed` and the web-2 line; `unfreeze` success; `Positive replication probe` success with `STORE probe=probe verdict=ok` | a missing `disabled` line means the fleet may be on the old env: `mode=redeploy` converges it |
| R6 | R then D then O | Level 1 reads timed after the rollback redeploy (below); then `refs_assert` immediately after R5 and BEFORE the proof (`gh workflow run git-data-cutover.yml --ref main -f mode=refs_assert -f confirm=REFS-ASSERT-GIT-DATA`; REFS-CONFIRMED means that run is green, see [Reading REFS-CONFIRMED](#reading-refs-confirmed)); then Level 2: `gh workflow run git-data-cutover.yml --ref main -f mode=proof -f confirm=CUTOVER-GIT-DATA` BEFORE the deletion (EXPECTED red, below); then the owner deletes the synthetic account through `POST /api/account/delete` from that account's own session, ONLY after REFS-CONFIRMED (the deletion removes the only artifact that could prove replication) | the Level 1 lines are as below; the proof before the deletion reads `store_not_empty`, which is necessary and NOT sufficient: R6 also requires REFS-CONFIRMED (R3) | a proof before the deletion that reads `clear` means the session never replicated (Level 2 did not run as designed); a `store_not_empty` without REFS-CONFIRMED reads "provisioned, not replicated" and does not pass R6; a Level 1 line missing means the container is not armed |
| R7 | D | the exit read, after the deletion: `gh workflow run git-data-cutover.yml --ref main -f mode=proof -f confirm=CUTOVER-GIT-DATA` | verdict `clear` | `store_not_empty` is the incident ([Store not empty](#store-not-empty-store_not_empty), steps 1 to 4): run the Sentry sweep in step 3 to separate a failed erase of the synthetic account from a real repository, route to the CLO, keep the first real flip blocked, do not replace the host and do not wipe either volume |
| R8 | R then O | read `GIT_DATA_LUKS_CUTOVER_AT` in `prd` (name listing) | the stamp is absent, or the owner records that it was left in place | present: the rollback clears it since #10297 (measured 2026-10-24: rollback log line `cutover_at=cleared`), so a present stamp after a rollback means the clear failed or the stamp predates the fix. The real flip overwrites a stale stamp, but until then a present stamp with the flag off makes `wipe` and `wipe_check` refuse (`flip_chained`, `wipe_precondition_flag_not_true`): delete it as an owner-gated step with a read-back, or investigate the failed clear first |
| R9 | PR | write the evidence block under the latest rehearsal record below | the links resolve | review |

**Ordering for the docker-format key repair (#8211 PR-G): merge first, wait for the release on both hosts, then R0.** The container probe body ships from the workflow checkout, but the app code (`server/git-data-key.ts`, which repairs the key for the real fetch, provision and Art. 17 remove paths) only changes with the released image. A probe pass before the image carrying the repair is served proves the probe's own copy of the transform and nothing about the app. So: merge the key fix to `main` first (merges to `main` are banned inside the window, so it cannot be done later), then wait until `deploy-arm.sh find --wait <merge-sha>` prints `DEPLOY=success` and `deploy-arm.sh served <merge-sha>` prints `CONTAINS`, and read `/health` `build_sha` on BOTH hosts equal to the merge release, and only then start R0. The flip's two release floors (`GIT_DATA_EMITTER_FLOOR`, `GIT_DATA_DENY_FLOOR`) do not pin this repair; a floor that does is a follow-up and is not part of the repair.

**The expected red `proof` before the Level 2 deletion.** After R5 the synthetic repository is on the store by design, so the
`mode=proof` of R6 is EXPECTED to read `probe=store-empty verdict=store_not_empty` (exit 5), and `notify-failure` opens or
updates a `ci/git-data-cutover` issue for it, titled with the word `FAILED` only (it carries no verdict word). That red run is
not the [Store not empty](#store-not-empty-store_not_empty) incident, and the incident route is not opened on it. The verdict
carries no count, so it cannot tell one synthetic repository from several: the discriminator is the second `proof`, after the
deletion. `clear` there shows the repository the app wrote is gone through the app's own path in the redeployed container
(erasure is deliberately not gated on the flag) and that no other repository remains. A repository that exists with no ref in it ("provisioned, not replicated") is also `store_not_empty`: that verdict alone is never replication evidence, and R6 needs REFS-CONFIRMED. `store_not_empty` there IS the incident.
Close the expected issue with a comment naming the planned run immediately after R6 and BEFORE dispatching R7:
`notify-failure` appends to the newest open `ci/git-data-cutover` issue, so an unclosed one would absorb a genuine red R7 as a
comment instead of filing its own.

**Level 1 (always required; shows the container is ARMED and never observes an erasure).** On the redeployed containers
after the rollback, each from a pinned Better Stack read timed AFTER the rollback redeploy finished: `git_data_pin=present
fp=<the fp the replace run printed>`, `git_data_ssh_client=present`, `git_data_store=disabled`; the pin-fault workflow still
enabled and the `art17-erasure-incomplete` rule unchanged (`scripts/sentry-alert-live-fidelity.sh`); zero Sentry events
tagged `op:git-data-bare-repo-erasure` and zero `pin_fault` events between R1 and R7 (the account deletion is in R6). The
agent-side Sentry reads use `SENTRY_ISSUE_RO_TOKEN` from Doppler `prd`, as in [Store not empty](#store-not-empty-store_not_empty) step 3; `SENTRY_ACTIONS_RO_TOKEN` (a repository secret) is for the future collector in CI, and an agent does not use the broader
`SENTRY_AUTH_TOKEN`. Silence from the app is ambiguous between "erased" and "never armed", so an `erasure_outcome` event can
only ever be a failure signal.

**Abort.** Stop and do not proceed to the next step at: `FREEZE_HELD`, `RECOVERY_FAILED`, `PROBE_FAILED` or `STATE UNKNOWN`; a
missing per-host `enabled` or `disabled` line; the exit read `store_not_empty`; a non-zero session count at R0, R1 or R4
(the synthetic session must have ended before R4: the cc query can stay live up to ~15 min (10 min idle threshold plus the 5 min sweep interval in `cc-dispatcher.ts`) after the user's last activity, so end the session and wait for `0` before R4), or no session count at all. A rehearsal whose exit read is `store_not_empty` is
recorded as "mechanics passed, store populated", and the first real flip is blocked until the incident is decided. A rehearsal that reaches R6 without REFS-CONFIRMED (`refs_assert` not run, FAILED or INCONCLUSIVE) stops there, recorded as "mechanics passed, replication unproven": the deletion, R7 and R8 are not run, the synthetic account stays, and, only if the pre-deletion `proof` was dispatched, its expected-red `ci/git-data-cutover` issue is closed with the planned-run comment at the stop point. A red `refs_assert` is never an expected red: its issue is genuine. Nobody
reclaims or erases `WORKTREE_ROOT` without the owner and the CLO: that is the incident's decision, never the rehearsal's.

**Known latent behaviours before the first real flip (store flag on for real users; parked on #8211).** Since #11704 the overlay `reset --hard` of a fresh clone to the store tip is ancestry-gated; mechanism, the rescue branch `soleur-store-tip-<12 hex>` and its retention are in the ADR-068 addendum 2026-10-31. Operator actions: (1) watch the count of `git-data-overlay-not-descendant` (warn level; it is expected after any GitHub-side change, so read the count, not a single row). A non-zero count on a real-user cohort is a flip go/no-go READ for the owner, who decides; it is also the re-evaluation trigger for #11717 (no SSH-free way yet to hand a rescue branch back to a user). (2) Rescue heads grow by one per distinct skipped store tip, including the common store-behind case (not only a true divergence), and no reaper exists yet (tracked in #11725; it must tolerate heads that live workspaces still carry). They are pushed by step 1 of the replication push and persist in the store, and they are excluded from the overlay fetch. The `soleur-store-tip-*` branch-name prefix is RESERVED: a user branch with that name is excluded from the overlay fetch and is pushed as a rescue head. The replication push runs in two steps and the main (step 2) push is NOT atomic: a partial rejection (main landed, some other ref rejected) is reported as `git-data replication push failed` with no success marker, and a pushed local rescue branch is deleted best-effort after step 1 (the store copy stays). A session-end replication can hold the queue slot up to about 240 s (two steps, each with a retry) against the 120 s queue timeout. Residual: the best-effort rescue cannot work when the store tip's object is missing or the overlay fetch failed, so a level-50 `git-data-overlay` row means the store tip may be unreferenced after the next replication; that is a flip go/no-go read for the owner, covered by the #11716 decision (ADR-068 addendum 2026-10-31). (3) The expected first-session info row `git-data-overlay-first-session-miss` is not evidence of "never provisioned"; after any rollback or restore the real detector is `refs_assert`. (4) `MARKERS_PRESENT` means at least one replication in the window (the marker is rate-capped per process), not every user or session; one synthetic account can satisfy it, so go/no-go also needs the per-user R3 read. Still open and characterized: a stale clone that holds the current lease generation can overwrite its own namespace tip (the fence orders by lease generation, not content; accepted residual, #11716). REFS-CONFIRMED shows that refs exist; it mitigates neither. Turning the store flag on for real users needs the recorded owner and CTO decision on both residuals.

**Evidence block (R9 writes it here; rehearsals 1 and 2 are recorded after the template).** Values come from `gh run view` (`--json jobs` or `--log`), a
pinned Better Stack read, the Sentry read token, a Doppler name listing or an owner attestation, and each line says which;
counts and run ids only. The read-only collector that prints it
(`scripts/followthroughs/git-data-rehearsal-evidence.sh`) exists; the REFS-CONFIRMED line is read from the run the owner names with `--refs <run id>` (invocation shape in [Reading REFS-CONFIRMED](#reading-refs-confirmed)).

```text
git-data flip-then-rollback rehearsal (#8211, CPO condition)
flip run:      <url>   dispatched <UTC>   conclusion <...>   stamp step <...>   finalizer ran <yes|no>
rollback run:  <url>   dispatched <UTC>   conclusion <...>   probe step <conclusion>   "STORE probe=probe verdict=ok" <seen|not seen>
window:        flip per-host enabled <UTC> to rollback per-host disabled <UTC> = <n> minutes
per-host:      web-1 git_data_store=enabled <UTC> / disabled <UTC>;  web-2 git_data_store=enabled <UTC> / disabled <UTC>
app path:      level 2 (level 1 alone is recorded as "app-path erasure NOT exercised end to end" and does not discharge the Art. 17 condition);
               startup lines after rollback redeploy: pin <fp>, ssh_client <present>, store <disabled>; Sentry events R1..R7: <n>
               proof before deletion <store_not_empty>, proof after deletion <clear>
exit read:     mode=proof run <url> verdict <clear|store_not_empty>
r3 verdicts:   SESSION-ENDED <yes|INCONCLUSIVE>;  REFS-CONFIRMED <yes: refs_assert run <url>, repos=1 refs=<n> heads=<n>|FAILED <word>|INCONCLUSIVE <word>|not read>  (words and classes: see the Verdict map; a bare yes is invalid and an owner-typed or placeholder yes is `not read`: the assembler's `refs read:` line, from `--refs <run id>`, is the source; R6, the deletion and the real flip need REFS-CONFIRMED)
stamp:         before R1 <absent>, after rollback <value|absent>, after R8 <absent|left in place, owner-accepted>
predecessor:   rotate run <id> apply step <conclusion> d6 marker step <conclusion>; no rotate dispatched since
session ctl:   <control name>; sessions at R0/R1/R4 <n/n/n>; rotate dispatched after R1 <no>
art17:         account deletions in window <n | not measured>; refused erasures in window <n>; control line before R1 / before R4 <...>
not covered:   real-user replication load, web-2 behaviour beyond the log line, any state a flip writes that a rollback
               does not remove (the stamp, until R8), Art. 17 requests refused during the freeze windows (swept per this
               runbook), working trees under WORKTREE_ROOT (not readable: web-2 has no SSH ingress)
```

**What the rehearsal cannot prove.** Behaviour under real replication load; web-2 beyond its log line; that a rollback restores
every user-visible path; Art. 17 completeness for requests that arrived during the freeze windows; that a second flip after a
rehearsal is clean (the `store_not_empty` read is the check, not an assumption); and a session that starts between two count
reads, which only the session-refusal control (not a count) covers. Any user who opens a workspace or starts a session while the
window is open is exposed; the abort criteria bound that exposure and do not remove it.

### Reading REFS-CONFIRMED

**Definition.** REFS-CONFIRMED is a completed `mode=refs_assert` run with conclusion `success`, the log line `STORE probe=refs-assert verdict=ok`, exactly one `REFS-CONFIRMED` line and the anchored `REFS_ASSERT ok repos=1 ...` line in the refs step. It says: the store holds exactly one repository, owned by the `git` account, self-contained (no `objects/info/alternates` or `http-alternates`), with no symlink in it, none of the top-level entries that redirect a read to another repository (`commondir`, `gitdir`, `worktrees`, `modules`, `config.worktree`, `reftable`), and no symbolic ref and no loose ref that is not exactly 40 hex plus a newline under `refs/soleur/worktrees/`, and it has at least one well-formed commit ref under `refs/soleur/worktrees/<id>/heads/` (every ref in that namespace has the shape `refs/soleur/worktrees/<id>/(heads|tags)/<name>`, each `heads/` value is a commit and each `tags/` value is a commit or an annotated tag whose chain of tags ends in a commit: git's `%(*objecttype)` peels the whole chain, so a tag of a tag that ends in a commit passes, and a tag chain that ends in a tree or blob is `refs_bad_sha`). A `shallow` file in the repository is expected and is not refused: every depth-1 workspace push leaves one. The printed line is `REFS_ASSERT ok repos=1 namespaces=<n> refs=<n> heads=<n> shas=<one or two 40-hex commit ids>`: counts and at most two commit ids, never a repository, worktree or branch name. The run writes nothing to the store and runs nothing from the repository's own configuration (the read sets `GIT_NO_LAZY_FETCH=1`, so a `config` that names a promisor remote cannot make it fetch or run a command; a missing tip object is `refs_unreadable`): its one host session makes a transient root-only scratch directory under `/dev/shm` (git's own stderr for the single read, tested for emptiness and never printed) and removes it on exit.

```bash
t0="$(date -u +%Y-%m-%dT%H:%M:%SZ)"   # keep this shell: the lookup below accepts only a run created at or after it
gh workflow run git-data-cutover.yml --ref main -f mode=refs_assert -f confirm=REFS-ASSERT-GIT-DATA
```

**Reading the run (the executable step).** After the owner's dispatch and the reviewer's approval, find the run, watch it to the end and grep its log. A `success` conclusion alone is `not read`: the refs step can be skipped, and then the log carries no line. A run that waits for the reviewer's approval has status `waiting` and is not read yet: stop watching after 30 minutes without a status change, record `not read` and ask the reviewer; do not dispatch a second run on top of it.

```bash
id="$(gh run list --workflow git-data-cutover.yml --event workflow_dispatch --limit 100 --json databaseId,displayTitle,createdAt | jq -r --arg t0 "$t0" '[.[] | select(.displayTitle == "git-data refs_assert" and .createdAt >= $t0)] | sort_by(.createdAt) | last | .databaseId // empty')"
[ -n "$id" ] && [ "$id" != null ] || { echo "no refs_assert run created at or after $t0 yet: wait a few seconds and repeat the lookup (never take an older run)"; false; }
timeout 1800 gh run watch "$id" --exit-status
gh run view "$id" --log | /usr/bin/grep -aE 'probe=refs-assert verdict=|REFS_ASSERT |REFS-CONFIRMED|verdict=|class=|refs-assert: rc='
```

`gh run watch --exit-status` returns non-zero for a red run (and `timeout` returns 124 after the 30 minutes): CONTINUE to the `gh run view` grep anyway, because a red run still has a log, and the verdict word is in it. The raw log shows `##[error]verdict=...`, not the `::error title=` text, so grep `verdict=` and `class=`; a host refusal also leaves `refs-assert: rc=<n> reason=<word>` behind a `probe-stderr:` prefix (for `refs_shape_failed` that line names the reason: `repo_owner`, `repo_alternates`, `repo_redirect`, `repo_symlink`, `ref_symref`, `ref_content`). Read the run as REFS-CONFIRMED only when the grep shows `STORE probe=refs-assert verdict=ok`, one `REFS-CONFIRMED` and one `REFS_ASSERT ok repos=1 ...` line. Arm the watch (the `timeout 1800 gh run watch` line above) in a monitored session, not a sleep loop. Paste the grep output into the evidence block (step summaries are not fetchable): at R6 the REFS-CONFIRMED line is owner-copied from that grep output, because the assembler needs `--exit`, the R7 run, which exists only AFTER the deletion. R7 re-checks the refs run through the assembler (`--flip`, `--rollback` and `--exit` are all required; `--refs` adds the line); run it with its own usage-header wrapper, without which the Better Stack and Sentry fields read `UNREAD` and it exits 3:

```bash
SENTRY_ISSUE_RO_TOKEN="$(doppler secrets get SENTRY_ISSUE_RO_TOKEN -p soleur -c prd --plain)" \
doppler run -p soleur -c prd_terraform --only-secrets BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD \
  --no-exit-on-missing-only-secrets -- scripts/followthroughs/git-data-rehearsal-evidence.sh \
  --flip <id> --rollback <id> --exit <id> --refs <id> [--proof-before <id>] [--rotate <id>] [--level 1|2]
```

The assembler checks the run title, the order against the ROLLBACK run's `createdAt` (not R5's completion: the refs run must be created after the rollback and before the proofs), the step conclusion, exactly one confirmation line and the anchored answer line, and prints counts only; at Level 2 a missing `--refs` reads `UNREAD(refs-run)`. It does not check the commit the run executed (`headSha`): that check stays the owner's, below.

**What it does not say (the residual, stated plainly).** The host does not prove that the one repository is the synthetic account's: the mode takes no account id (a dispatch input is readable by repository readers and stored in the run metadata), and the exempt account id lives only in the web container's environment, which must be unset before R4. Provenance rests on three things: (1) the store was empty at the flip (the R0 proof read `clear`); (2) the quiet window refuses every account but the one exempt account (R3 evidence: `exemptConfigured=true` on both hosts, `refused_since_last>0`, and per-minute `new_sessions_paused=1` rows CONTINUOUS over the whole window: the `op:exempt-pass` event below cannot detect a gap in the pause); (3) R7 is the after-the-fact check: a real user's repository would survive the synthetic account's deletion and R7 would read `store_not_empty`. The detector if the exemption failed open is the R3 `op:exempt-pass` Sentry event, which carries a hashed id: before R6, read that event for the rehearsal window and require no event from any hashed id other than the synthetic account's. A commit id the owner happens to hold is extra corroboration, never a requirement. REFS-CONFIRMED proves the store accepted at least one branch tip into the namespace, not that every branch the session pushed arrived; a branch the push rejected is not detected. The printed commit ids go to a public Actions log (deliberately: low harm, rehearsal store only, the ids name no user), and the pass attests what the git-writable store holds, not authenticity. Narrower residuals: the branch-name check admits `[A-Za-z0-9._/-]`, narrower than git's own, so a branch such as `a+b` is a false refusal (`refs_shape_failed`); a loose ref that is not exactly 40 hex plus a newline (a SHA-256 repository, or a ref file without its newline) is a refusal (`ref_content`), stricter than git's own reader; a symref created between the probe and the read is caught only if it resolves; the redirector list (`commondir`, `gitdir`, `worktrees`, `modules`, `config.worktree`, `reftable`) is a denylist, so an unknown future top-level file is not refused; the repository-local `config` is not inspected; and a redirector created between the probe and the read is not caught (the identity check compares inodes in the same window; the store is idle with the flag off). Four more residuals, stated plainly: the repository-local `config` is read by git as written (only the lazy-fetch route is closed, by `GIT_NO_LAZY_FETCH=1`; its other keys are not inspected); the owner check covers the repository directory only, not every file under it; a `reftable` store reads as `repo_redirect` (the on-disk probe cannot see its refs, so it is refused, not read); and the branch-name charset admits `[A-Za-z0-9._/-]`, so a branch containing `+`, `#` or `@` is a false refusal (`refs_shape_failed`). The static census in the host script's suite catches accidental or plain-spelled additions in dormant paths and fails closed on a construct it cannot classify; it is not a defence against an adversarial author of the script, and for every reachable path the suite's runtime shim rows are the property check (decision row F38). A shallow store (what every depth-1 workspace push leaves) proves the tip commits exist and are commits, not their history or parents; REFS-CONFIRMED never claimed more than receive-pack's own push-time connectivity check. Tree and history completeness are not proven here beyond git receive-pack's own connectivity check at push time. REFS-CONFIRMED is necessary, not sufficient: it does not clear the "Known latent behaviours before the first real flip" block above.

**Evidence binding (all required).**

- Dispatch only after the last synthetic push and after replication has had time to complete (replication is asynchronous). Paste the push time and the run's `createdAt`.
- The run is dispatched after THIS rehearsal's R4 run finished and after R5 read `disabled` on both hosts, with the flag off, and before the account deletion. Wait for the R4 run to finish first.
- Verify the run, not the wording: `gh run view <id> --json conclusion,createdAt,headSha,event,name` must show conclusion `success`, event `workflow_dispatch`, name `git-data refs_assert`, a `headSha` that is a `main` commit containing `refs_assert` (`git merge-base --is-ancestor <headSha> origin/main` exits 0 and `git grep -l refs_assert <headSha> -- .github/workflows/git-data-cutover.yml` prints the workflow), and a `createdAt` later than R5's completion (`gh run view <rollback id> --json updatedAt`) and later than the R4 run's `createdAt`: compare the timestamps, not the run ids. A re-run attempt of an older run id does not count. `queued`, `cancelled`, `skipped` and awaiting-approval all mean `not read`. The assembler reads the run title, the order, the step conclusion, the one confirmation line and the anchored answer line; the `headSha` provenance check above stays the owner's and is recorded in the evidence block. A placeholder or an owner-typed `yes` is stated as `not read`.
- Paste the line `REFS_ASSERT ok repos=1 ...` next to the run URL in the evidence block BEFORE the deletion: logs expire, and the deletion removes the only repository that could prove replication.

**Ordering and queueing.** Dispatch `refs_assert` immediately after R5 and BEFORE the R6 proof. A queued `refs_assert` can displace a pending recovery dispatch in the one-pending `git-data-state` group, so dispatch it only when nothing is queued, running or awaiting approval. Four workflows share the `git-data-state` concurrency group (`git-data-cutover.yml`, `apply-web-platform-infra.yml`, `apply-git-data-root-key.yml`, `git-data-rung2-rehearsal.yml`; each declares it in its `concurrency:` block). `gh run list --status` takes ONE value, so run one query per workflow and status and require every one to print `[]`: `for w in git-data-cutover.yml apply-web-platform-infra.yml apply-git-data-root-key.yml git-data-rung2-rehearsal.yml; do for s in queued in_progress waiting requested pending; do gh run list --workflow "$w" --status "$s" --json databaseId,displayTitle; done; done` (`waiting` is a run awaiting the reviewer's approval). It holds the `web-1-swap` group and blocks deploys while it runs, as `proof` does; a queued `refs_assert` can also take the pending slot of that group and cancel a PENDING deploy (ADR-220), so check the deploy queue too. A dispatch with the flag on is red `flag_already_true`: that is not a verdict on the refs, it counts toward the three red runs, and its issue is closed with a comment before the one further dispatch it allows (after R5 reads `disabled`). A wrong confirm token is refused at the first step (`confirm token mismatch — mode refs_assert requires exactly REFS-ASSERT-GIT-DATA`) and `CUTOVER-GIT-DATA` is refused for this mode. `lineage`, `volume_id` and `origin_run` are refused with it. Merging the change that built this mode changes no live host: the 2026-10-27 shallow-update rejection is fixed only through the owner-gated `git-data-host-replace` dispatch, after which the rehearsal is re-run.

**FAILED and INCONCLUSIVE.** A red run prints `::error title=git-data-cutover refs::verdict=<word> class=<FAILED|INCONCLUSIVE>` and the same line in the step summary, and `notify-failure` files the issue with the word `REFS_ASSERT_FAILED` or `REFS_ASSERT_INCONCLUSIVE`. The words and what to do are in the Verdict map (rows named "Refs assert"). FAILED is a verdict on the refs: it is not retried until a new rehearsal. INCONCLUSIVE means the read could not decide, which is never evidence of non-replication. **One retry rule.** Only `probe_failed` (at most twice) and `refs_unreadable` (at most once) may be re-dispatched: `probe_failed` at most TWICE; `refs_unreadable` at most ONCE (a second identical `refs_unreadable` result stops: the single retry is always spent, because the word is the same for the transient read failure and for the permanent causes, an unparsable `shallow` file and a 201st ref line, and no attempt is made to tell them apart); no run is dispatched after a red run whose word was neither of these two, with the one runner-side carve-out below; and in every case the total of red `refs_assert` runs since the R5 rollback never exceeds THREE. Every red run counts, whatever its word: `flag_already_true` and `cutover_frozen` are red runs too. Count the red runs with `gh run list --workflow git-data-cutover.yml --event workflow_dispatch --limit 100 --json databaseId,displayTitle,status,conclusion,createdAt --jq '[.[] | select(.displayTitle == "git-data refs_assert" and .conclusion == "failure" and .createdAt > "<rollback createdAt>")] | length'`, where `<rollback createdAt>` is `gh run view <rollback id> --json createdAt --jq .createdAt` (a cancelled, skipped, waiting or approval-rejected run has no conclusion `failure` and does not count); read each counted run's word with the `verdict=` grep above. Each re-dispatch is the owner's own command and needs the reviewer's approval again. NOT retryable, because the cause is permanent and a retry repeats it: `refs_repo_not_single`; `refs_shape_failed` (host `rc=27` with every reason: `repo_owner`, `repo_alternates`, `repo_redirect`, `repo_symlink`, `ref_symref`, `ref_content`, an off-shape name, or git printing anything; and `rc=96`); a 201st ref line and an unparsable `shallow` file (both `refs_unreadable`: they stop the retries at once); and every FAILED word. When the cap is reached, or for any of these causes, file ONE `action-required` issue with the single template below (fill `<word>` with the last verdict word, `<ACTION>` with what the owner and the CTO must decide, `<ids>` with the run ids) and route as in [Store not empty](#store-not-empty-store_not_empty) steps 1 to 4 and the CLO. First check for an open issue and, if one exists, comment on it instead of filing a second one; the body is written to a file in a SEPARATE prior Bash call (the filing guardrail reads the file when it checks the command, so a file written in the same call does not exist yet) and the path is a literal absolute one (the guardrail does not expand `$VARIABLES`). Step 1, the dedupe check and the body file:

```bash
gh issue list --label action-required --state open --limit 100 --search "refs_assert <word> in:title"
printf '%s\n' 'ACTION: <ACTION>. Last word: <word>. Runs: <ids>. R6, the deletion and the real flip stay blocked.' '' 'Mandated-By: wg-block-pr-ready-on-undeferred-operator-steps' > /var/tmp/refs-assert-issue.md
```

Step 2, a separate call, the filing:

```bash
gh issue create --label action-required --milestone "Post-MVP / Later" --title "action-required: refs_assert <word>" --body-file /var/tmp/refs-assert-issue.md
```

**No premature dispatch, so no premature re-run.** A run is dispatched only after (1) R3 read SESSION-ENDED with the companion reads clean (or the first-session case in the "R3 first-session reading"), (2) the R4 rollback run completed, and (3) R5 read `disabled` on both hosts; the Evidence binding below already requires the run's `createdAt` to be later than the R4 run's `createdAt` and than R5's completion. Replication is asynchronous, but R4 cannot start until R3 shows no failed push or shed and no overlay row other than the expected first-session one, so a FAILED word from a run that met these conditions is a verdict on the refs and is never retried. No sentence of this runbook lets the owner re-dispatch after `refs_none`, `refs_repo_absent` or any other FAILED word, and the Verdict map says the same. **Runner-side words** (no host was dialed, so they are not a verdict on the refs, and each is still a red run that counts toward the three): `flag_already_true` is the one carve-out, dispatched once more after R5 reads `disabled` (the flag is off by then) and never a second time; `cutover_frozen` after R4 means the unfreeze did not land, takes the existing `FREEZE_HELD` Abort path and is not re-dispatched; `old_store_unmounted`, `store_not_on_mapper`, `store_unverified` and `access_refused` are not re-dispatched either, and each files the one `action-required` issue below. `refs_repo_absent` is FAILED before the deletion and expected after it.

**The dead end after a FAILED stop.** The synthetic account stays, so the next R0 `proof` reads `store_not_empty`. Deleting the account as cleanup is a runbook policy change that touches Art. 17 and the CLO's sequencing; it is not decided here and the next move is a new decision (recorded in PR #11567). The existing exit: every fix to the host reaches it only through the owner-gated `git-data-host-replace` dispatch, which was expected to yield a fresh empty store, and the rehearsal is re-run on it. **Since the flip of 2026-11-05 this is not an exit:** a replace keeps the LUKS volume and its contents.

### Rehearsal 1 record (2026-10-24)

Sources per line: `gh run view` (GH), a Better Stack read (BS), Sentry, a Doppler name listing (DP), owner attestation (OA).
Counts and run ids only; the exempt account is the Soleur-owned throwaway account.

```text
git-data flip-then-rollback rehearsal 1 (#8211, CPO condition)
flip run:      https://github.com/jikig-ai/soleur/actions/runs/40074019006   dispatched 2026-10-24T07:24:40Z   conclusion success   stamp step success   finalizer ran yes (nothing to unwind)   [GH]
               every step success: host-side proof, freeze, flag write, same-version redeploy ("redeploy terminal: reason=ok ... swapped on all peers"),
               per-host assertion, unfreeze, positive replication probe, stamp write
rollback run:  https://github.com/jikig-ai/soleur/actions/runs/40076165647   conclusion success   probe step success   "STORE probe=probe verdict=ok" seen   "nothing_to_unfreeze"   [GH]
window:        flip per-host enabled 2026-10-24T07:29:56Z to rollback per-host disabled 08:02:41Z = about 33 minutes   [GH]
per-host:      web-1 git_data_store=enabled 07:29:56Z (attempt 1) / disabled 08:02:40Z (attempt 2);  web-2 enabled 07:30:58Z (attempt 2) / disabled 08:02:41Z (attempt 1)   [GH]
extra redeploys inside the window: 40075036827 (success, 07:40Z, loads a Doppler WORKTREE_ROOT override)   [GH]
               earlier, before the flip: 40020553589 (dispatched 2026-10-23T20:36:40Z, loads the exemption variable)   [GH]
app path:      level 2 NOT EXERCISED ("app-path erasure NOT exercised end to end"; the Art. 17 condition is NOT discharged)
               - first session ~07:34:46Z failed `EACCES: permission denied, mkdir`: the container user (uid 1001) cannot create the default
                 WORKTREE_ROOT /var/lib/soleur/worktrees (the image never creates it); the user saw "Dashboard router is unavailable"   [BS, Sentry]
               - a Doppler override WORKTREE_ROOT=/home/soleur/worktrees plus a same-version redeploy (CTO ruling 2026-10-24) let the retry start the
                 sandbox; the agent then returned "Not logged in - Please run /login" (the throwaway account's Claude credential is invalid:
                 a separate account repair)   [OA: owner attestation; no Better Stack hit]
               - at 07:44:43Z the container's `git fetch` to the store was killed by SIGTERM with empty stderr (`ensure-workspace-repo
                 op=git-data-overlay`): the container egress firewall (cron-egress-nftables.sh, default-drop SOLEUR-EGRESS chain) admits no
                 10.0.1.20:22 and the app's ssh has no ConnectTimeout (CTO diagnosis, about 90% confidence, 2026-10-24)   [BS]
               - so the exempt session almost certainly did not replicate; the proof before deletion was NOT taken
exit read:     run https://github.com/jikig-ai/soleur/actions/runs/40077030535 (dispatched 2026-10-24T08:10:57Z) verdict clear (store-empty ok, access gate ok)   [GH]
               This is NOT Art. 17 evidence: the synthetic account was never deleted and nothing replicated, so clear here is vacuous;
               Level 2 stays NOT exercised and the first real flip stays BLOCKED
stamp:         before R1: not read in the logs (UNVERIFIED); after the flip present; after the rollback ABSENT (rollback log line `cutover_at=cleared`)   [GH]
               flag false after; WORKTREE_ROOT override unset before the rollback   [DP]
predecessor:   rotate run 38583657167 (d6: 19th newest (index 18, 0-based) of 100 at dispatch); no rotate dispatched since   [GH]
session ctl:   new_sessions_paused=1 on both hosts at every sample (one row per host per minute) from before R1 through 07:59Z;
               agent_sessions_live=0 on both hosts except web-1 =1 from 07:44Z to 07:56Z (the exempt session's cc query);
               exemptConfigured=true on both from 20:38Z on 2026-10-23   [BS]
               the rollback was held until both hosts read 0 (dispatched 07:57:39Z)   [BS]
               the pause flag turned off at 08:00:05Z (web-1) / 08:00:32Z (web-2), BEFORE the rollback's flag write (08:00:59Z) and the per-host
               disabled readbacks (08:02:41Z): the control was off for the last ~2.5 minutes of the window; refused_since_last was 0 in every row,
               so the control never refused anyone; who turned it off is UNCONFIRMED (owner action not established)   [BS] [DP mirror FLAG_NEW_SESSIONS_PAUSED=0]
exemption:     QUIET_WINDOW_EXEMPT_USER_ID was deliberately LEFT SET in Doppler prd after the rollback (the rehearsal is to be re-run);
               exemptConfigured=true was still reported on both hosts afterwards. The runbook step says unset before R4: this run did not, by choice   [DP name listing] [BS]
real users:    no real-user session started in the window: by conversation-row count the only non-exempt conversation after 07:55Z was created
               08:03:27Z (after both hosts read disabled); refused_since_last=0 throughout; NOTE the pause was off 08:00:05Z-08:02:41Z
not covered:   as in the template above, plus everything in the app path lines
verdict:       mechanics passed (flip and rollback clean), Level 2 NOT exercised, two flag-on defects found:
               (1) WORKTREE_ROOT not creatable by the container user; (2) the app container cannot reach the git-data store over SSH
```

The first real flip stays BLOCKED until a second rehearsal reaches Level 2 and a non-vacuous exit read (`mode=proof` after the account deletion) is clear. Fixes in flight: a
container egress rule plus an ssh bound, and a worktree directory plus flip preflights.

> **Superseded 2026-10-31 (#8211), as to "stays BLOCKED until a second rehearsal reaches Level 2":** the second rehearsal reached Level 2 with a clear exit read (see [Rehearsal 2 record](#rehearsal-2-record-2026-10-31)). "Fixes in flight" describes 2026-10-24 and is historical. The first real flip stays gated on the other conditions tracked on #8211.

### Rehearsal 2 record (2026-10-31)

Sources per line: `gh run view` (GH), a Better Stack read (BS), a Doppler name listing or value read of a non-secret (DP), a read-only database count (DB), a Sentry read (Sentry), owner action (OA).
Counts and run ids only; the exempt account was the Soleur-owned throwaway account and is deleted.

```text
git-data flip-then-rollback rehearsal 2 (#8211, CPO condition), Level 2
preceded by:   host replace run https://github.com/jikig-ai/soleur/actions/runs/41180737686 (apply success: 4 added, 2 changed, 4 destroyed, LUKS volume preserved,
               boot_complete with every flag positive, pin_load success, new host key fingerprint SHA256:l0VDidKnlit7JrEJgc0IQMC3ha84UfF8x0gd5cfzbbU), its plan_only rehearsal 41180626456,
               a clear read-only proof 41187005701 afterwards, and a same-version redeploy 41189244424 that loaded the exemption (exemptConfigured=true on both hosts)   [GH] [BS]
flip run:      https://github.com/jikig-ai/soleur/actions/runs/41189609623   dispatched 2026-10-31T09:39:57Z   conclusion success   stamp step success   finalizer ran yes (unwound no)   [GH]
rollback run:  https://github.com/jikig-ai/soleur/actions/runs/41192004705   dispatched 2026-10-31T10:15:26Z   conclusion success   probe step success   "STORE probe=probe verdict=ok" seen   "nothing_to_unfreeze"   [GH]
window:        flip per-host enabled to rollback per-host disabled = 121.1 minutes on both hosts (web-1 09:44:09Z to 11:45:15Z, web-2 09:45:10Z to 11:46:17Z); flag write to flag-off 09:43:29Z to 11:44:36Z = 121.1 minutes
               (the rollback's first job started 11:44:17Z, 89 minutes after its dispatch; the gap is the environment reviewer approval wait, not measured separately)   [GH]
per-host:      web-1 git_data_store=enabled 09:44:09Z (attempt 1) / disabled 11:45:15Z (attempt 1);  web-2 enabled 09:45:10Z (attempt 2) / disabled 11:46:17Z (attempt 2)   [GH]
app path:      level 2; startup lines after rollback flag-off: pin SHA256:l0VDidKnlit7JrEJgc0IQMC3ha84UfF8x0gd5cfzbbU, ssh_client present, store disabled (one row per host); Sentry events R1..R6: 0 (erasure 0, pin_fault 0)   [BS] [Sentry]
               one agent conversation as the exempt account (the agent answered, the turn completed, live sessions back to 0); a second conversation was run as a probe at 10:07:51Z,
               outside the single-conversation discipline, and produced no new overlay row   [OA] [BS]
r3 verdicts:   SESSION-ENDED INCONCLUSIVE by the letter: two `ensure-workspace-repo silent fallback` rows with op git-data-overlay, both with stderr "does not exist (provision it first)" (the account's
               repository was connected before the flip, so no store repository existed at the first session's start; see "R3 first-session reading" below); zero `git-data replication push failed`
               and zero `git-data replication shed` rows; the control read (`agent_sessions_live=`) returned rows   [BS]
               REFS-CONFIRMED yes: refs_assert run https://github.com/jikig-ai/soleur/actions/runs/41200765198 (dispatched 2026-10-31T12:21:51Z, after the rollback and before both proofs),
               repos=1 namespaces=1 refs=1 heads=1; the replicated tip equals the GitHub default-branch tip of the throwaway repository (compared once by hand)   [GH]
               R4 was dispatched on the CTO ruling of 2026-10-31 (roll back and read the store with refs_assert; closing the flag-on window outweighed holding it for a second session)
proof before:  mode=proof run https://github.com/jikig-ai/soleur/actions/runs/41201026823 verdict store_not_empty (expected red; its failure notice landed as a comment on the unrelated open issue #10476)   [GH]
deletion:      the exempt account deleted through the app (Settings, Danger Zone) at about 12:31Z; the users and api_keys rows read empty afterwards; zero Better Stack rows naming erasure or account deletion   [OA] [DB] [BS]
exit read:     mode=proof run https://github.com/jikig-ai/soleur/actions/runs/41201603434   dispatched 2026-10-31T12:33:01Z   conclusion success   verdict clear (store-empty ok)   [GH]
stamp:         before R1 absent; after the rollback absent (rollback log line `cutover_at=cleared`); after R8 absent   [DP] [GH]
exemption:     QUIET_WINDOW_EXEMPT_USER_ID unset before R4, as this runbook says (absent in the prd name listing afterwards)   [DP]
session ctl:   exemptConfigured=true on both hosts from the redeploy 41189244424; the new-sessions pause was turned ON by the owner at about 09:48Z, about 4 to 5 minutes AFTER the flag write (09:43:29Z):
               the control line read new_sessions_paused=0 on both hosts until then, because R1 was dispatched with the pause still off (R0 read it as 0 and did not treat it as a blocker; it is one: see the
               control section above). The abort criterion of that section (`new_sessions_paused=0` between the pre-flip read and the exit read) therefore tripped for those minutes; it is recorded as a finding, not as a pass.
               Turned OFF through the Flagsmith dashboard at about 12:20Z after R5, and the Doppler mirror FLAG_NEW_SESSIONS_PAUSED set to 0 in dev and prd   [BS] [DP] [OA]
               sessions at R0/R1/R4: 0/0/0 on both hosts; merge queue empty before R1 and before R4; no rotate dispatched after R1   [BS] [GH]
real users:    conversations created in the window that still exist: 0 (the exempt account's were deleted with it), so no real-user conversation started in the window; refused_since_last was 0 in every row read   [DB] [BS]
art17:         account deletions in window 0 (the one deletion followed the window, at R6); refused erasures 0   [Sentry]
predecessor:   rotate run 38583657167 (d6 stamp unchanged); no rotate dispatched since   [GH]
not covered:   real-user replication load, web-2 behaviour beyond its log line, a session that starts between two count reads, working trees under WORKTREE_ROOT (web-2 has no SSH ingress);
               info-level app rows never reach Better Stack (zero level-30 rows from any app context in 15 minutes), so a replication success is observable only through refs_assert
verdict:       mechanics passed, Level 2 exercised and non-vacuous: REFS-CONFIRMED before the deletion, store_not_empty before it, the deletion through the app, an exit read clear after it.
               Gaps found: (1) R1 was dispatched with the pause off; (2) replication success has no Better Stack signal; (3) the R3 "zero overlay hits" clause cannot read clean for a first session (all three tracked on #11704)
```

This record meets the condition stated after Rehearsal 1 as worded there: a second rehearsal reached Level 2 with REFS-CONFIRMED and a non-vacuous exit read (`mode=proof` after the account deletion) of `clear`. It does not settle two things, and both stay on #8211 for the first-flip decision: the pause-off abort criterion that tripped for the first minutes (see `session ctl`, tracked on #11704), and any Art. 17 attestation the CLO's rule may require (this PR does not request one). The other conditions for the first real flip are unchanged.

**R3 first-session reading (Ruled by CTO agent, 2026-10-31, #8211).** This reading is the one exception to "only SESSION-ENDED lets R4 proceed" in the R3 row, the R4 row and "No premature dispatch". The earlier ruling that R3 require a `replication push complete` row assumed info rows ship; they do not. In the app, the store repository is created only by the session-end provision that precedes the push (the forced command provisions, `git-receive-pack` does not). Connecting a repository before the window, or inside it, does not provision one. So the first session of an account that has no store repository always logs one or two `ensure-workspace-repo silent fallback` rows with op `git-data-overlay` and stderr `does not exist (provision it first)` from its session-start fetch, and the R3 clause "zero hits" can never read clean for it. Such a row does not disqualify when all of these hold: it belongs to the exempt account only (the row's `userId`), its stderr is exactly that sentence, there is no `replication push failed`, `replication shed` or pin-fault row, and live sessions read 0. Any other overlay stderr keeps R3 INCONCLUSIVE. Positive evidence of replication is REFS-CONFIRMED from `refs_assert` after the rollback: the app's own `git-data replication push complete` row is logged at info level, and info rows do not reach Better Stack (measured 2026-10-31), so R3 cannot require it. While the flag is on, `refs_assert` and `proof` refuse (`flag_already_true`), so the store cannot be read inside the window; an INCONCLUSIVE R3 whose only blemish is this overlay row goes to R4, then `refs_assert`, and the rehearsal is redone only if `refs_assert` does not confirm. **Since #11704, on an image carrying that change** (read `/health` first; the marker below exists only on images from the release that carries it), the expected first-session fetch miss is logged at info as `git-data-overlay-first-session-miss`, so the level-50 `git-data-overlay` clause can read clean for a first session. Positive evidence that a session replicated inside the window is now `bash scripts/followthroughs/git-data-replication-signal.sh --since '<window start>'` reading `MARKERS_PRESENT` (the warn marker `git_data_replication_success=1 transient_retried=<0|1>` is counts-only, no workspace id, repo name or sha); the read is meaningful only while the store flag is on and only for sessions that connected a repository, and `NO_SESSIONS` (exit 4) is not evidence of anything. `refs_assert` after the rollback stays the store-side proof.

### Real-flip run sheet (#8211)

Ruled by CTO agent, 2026-10-31 and 2026-11-01 (#8211); the drain check and the evidence pairing carry the CPO sign-off of 2026-11-01, recorded in the decision table of the Record PR (#11812). This is the order for the first real flip. It adds no mode and no dry run. The [rollback rehearsal](#before-the-first-flip-the-rollback-rehearsal) applies to every row: its **Authorization** paragraph (each dispatch is its own owner-named command in the owner's own session; an agent reads, prepares and waits; no menu answer or earlier go authorizes a step; dispatch on `main` only) and its R0 row. Kinds: R read-only, O owner-run production step, D owner-named dispatch (a compound kind reads left to right). "Go gate" means RF5. "Re-pause" means running the pause `on` command again. "Drain" means waiting until `agent_sessions_live=0` on both hosts.

- **Window bans.** From RF1 until the flag is off again (the rollback's `disabled` readback) or, on the success path where the flag stays on, until RF9: no rotate (a rotate after the flip is never allowed; see [The D6 rotate](#the-d6-rotate-dispatch-before-the-flip)), no `apply-web-platform-infra.yml` dispatch, no manual release dispatch, and no credential change other than the exemption variable that RF3 sets and RF6 unsets. From RF1 to RF6 also no merge to `main`; after RF6 merges follow RF8. The rehearsal's "Rules that hold for the whole window and after it" otherwise apply.
- **The pause is ON from RF1 until RF6.** It is turned off only by RF6 after a passed go gate, by the RF2 abort path while the flip is not in effect, by the rollback sequence's own pause-off step, or by the second exception that ends a re-pause (see the Quiet-window amendment). Rollback happens only on a trigger or at the hold limit (RF7). While the flag is on, `refs_assert` and `proof` refuse (`flag_already_true`), so the go gate reads the replication marker (see "R3 first-session reading" above), not the store.
- **Read the state before any abort, retry or restart.** Read the flag in `prd` (the R0 row's flag read, a non-secret boolean), the freeze sentinel, the stamp `GIT_DATA_LUKS_CUTOVER_AT` (written last by a concluded flip) and both hosts' `git_data_store=` lines (the first step of [When a cutover run fails](#when-a-cutover-run-fails-the-notify-channel)); a failed read of any of them is `STATE UNKNOWN`. With the flag true `proof` and `refs_assert` refuse, so the sentinel is read from the flip run's unfreeze step and the absence of a `FREEZE_HELD` issue, or by a `mode=unfreeze` dispatch with no lineage, which reports `nothing_to_unfreeze` when none is held. Then:
  1. Flag absent or false, both hosts `disabled`, sentinel clear: the flip is not in effect. Retry from RF2 (the pause and the exemption stay on; skip RF3 only if `exemptConfigured=true` is already read on both hosts, because a failed RF3 leaves the variable set in Doppler with the containers not redeployed), or take the RF2 abort path, which ends in pause OFF and needs a green RF2 pair first (after a completed rollback the End-state rule in the RF7 detail applies first).
  2. A held sentinel (whatever the flag says), a failed read, flag true with the stamp absent (the flip did not conclude: a lost run, or a resume), or the flag absent or false with any host not `disabled`: `STATE UNKNOWN`. Keep the pause on and never run `off`. Converge as the failure table says (a held sentinel is cleared first with `mode=unfreeze` and its writer's lineage), then read again; if it cannot be converged, the question goes to the CTO.
  3. Flag true, both hosts `enabled`, sentinel clear, stamp present: the flip is in effect. Before RF6 the pause stays on. If the run ended `GC_TIMER_STOPPED` with nothing else failing, re-dispatch `mode=unfreeze -f confirm=UNFREEZE-GIT-DATA` and continue at RF5 (a second consecutive failure is a host incident, as the failure table says). Anything else is a go-gate read (RF5); rollback (RF7) happens only on a trigger or at the hold limit. After RF6 the RF7 detail applies.

  Flag true, stamp present, with a host not `enabled` is a failed go gate. Before RF6 it is a rollback trigger (after a host event, wait until the host serves first). After RF6 it is a signal-group cause: the RF7 detail applies, and the convergence lever (a redeploy) is a deploy under that rule.
- **Row age.** Every point-in-time read used for a decision is judged by the newest reporter row on each host: it is at most 2 minutes old when used, the same bound as the read-back in "Quiet window before the flip". An environment approval or an owner-typed decision is a use: re-read immediately before it. The heartbeat keeps its own 15-minute event-age bound, and the flip's own preconditions use a stricter 75-second per-host bound inside RF4. A window aggregate such as the replication-signal verdict names its window start instead.
- **A git-data host reboot or replace during RF4 to RF8:** see "The boot reopen failed: `stage:luks_reopen`". Keep or re-apply the pause. RF6, any deploy and any rollback dispatch wait until the host is serving, because a redeploy while the store is absent loses the web hosts' unreplicated trees. Failure rows inside the unserved span are attributed to the host event and counted, not treated as a separate trigger. The first read after the host serves is a fresh go-gate read.

| Step | Kind | Command or read | Checks | A refusal or failure looks like |
|---|---|---|---|---|
| RF0 | R | The hard stops, each read from a linked evidence line (an issue comment URL or a run id), never from memory. **Hold limit:** a duration counted from RF1's pause-on, recorded by the owner before RF1 (a schedule decision; this sheet sets none). Its sizing inputs: the workflow's happy-path budgets of about 84 minutes for the flip and the redeploy it contains (job timeout 120), the 600-second settle before `ZERO_MARKERS_WITH_SESSIONS` can be reached, and the rollback's own approval wait (89 minutes in Rehearsal 2; the record attributes the gap before the rollback's first job to the approval wait). Real users' new sessions stay refused for the hold limit plus the rollback. **#8209:** see the Preconditions bullet; not workflow-enforced. **Per-id re-erasure path:** #10901 and #10905 (both blocked until the CLO disclosure PR lands) merged and deployed, then #10914 (the Sentry paging rules land with PR #11898 and the monitor routing is its second PR) done: the rules applied by `apply-sentry-infra.yml`, `sentry-alert-live-fidelity.sh` PASS, and the forced-event proof under "Proving delivery with a forced event" (a named person confirmed the email); not workflow-enforced. **#9066** (an erasure's workspace id lingering on the store): since #9226 both wrappers open one constant lock file, but legacy per-id `.init.lock` files from earlier erasures remain if any exist, and `.gc-cursor` can still hold an id; closing the second changes a hash-bound payload and is the owner's decision (comment 6082633127 on #9066), and its legal posture is the CLO's (the #9066 issue body records the CLO ruling). The issue's requirement 4 is to fix and purge before the first flip, and the CLO re-rules on the DPD 10.3(b) disclosure when that slips (it has slipped past 2026-10-24): the CLO re-ruling on record is the gate, and the owner's acceptance of the residual is a separate line. Accepting it means an Art. 17 erasure can leave an id on the store with no error signal (a silent shortfall); the CLO classed the gap as not a breach, and the wording must not claim one. A real-user erasure request received during the soak goes to the CLO, because the Art. 12(3) one-month clock runs from the request. **Art. 17 attestation** for a real flip: a CLO call; not workflow-enforced. **Residuals #11716 and #11717:** the recorded owner and CTO decision on both (see "Known latent behaviours before the first real flip"; #11716 has one, #11717 has only its re-evaluation trigger so far). **The one unchecked box** of the Preconditions list (every merge-triggered apply `success`). **D6:** `d6_replace_stale` is refused by the workflow: stop, no rotate is dispatchable after a flag write (the #10175 guard; #10216 tracks its follow-ups), and the agent spawns the CTO. | Every line is recorded before RF1 where it can be. The two owner decisions and the #9066 acceptance may follow RF1 but must be recorded before RF4 (the pause is on for real users while they are open): whether the Rehearsal 2 R1 dispatch with the pause off (about 5 minutes) counts against the first-flip decision, and whether the real flip waits past 2026-11-04 (no longer a hard technical deadline: the plaintext volume was destroyed 2026-10-27). A decision or acceptance counts only as the owner's own typed words, posted by the owner on the issue it concerns (the comment URL is cited here); a comment an agent posts through the owner's login never counts. | Any line open other than those three: do not start RF1. Any of those three open: do not dispatch RF4. |
| RF1 | O | Prepare the synthetic account first, because the pause refuses repository setup for everyone except an exempt id and the exemption loads only at the RF3 redeploy: create the Soleur-owned account (in no shared workspace), add its Claude credential, connect the throwaway repository as in Rehearsal 2, and verify the id is that account's (see "The window is held quiet by the session-refusal control" in [Before the first `flip`](#before-the-first-flip-the-rollback-rehearsal): a well-formed id that belongs to anyone else exempts them). Then, owner, TTY: `bash plugins/soleur/skills/flag-set-role/scripts/flip.sh new-sessions-paused prd on`, which also writes the Doppler mirror `FLAG_NEW_SESSIONS_PAUSED=1`. | The pause is on. | The script needs a TTY and a typed `yes`. |
| RF2 | R | The R0 row and its abort rules apply; this row lists only the real-flip deltas. Two reporter rows per host at least 90 seconds apart reading `new_sessions_paused=1` and `agent_sessions_live=0` (the newest at most 2 minutes old); `QUIET_WINDOW_EXEMPT_USER_ID` absent from the `prd` name listing (on a retry after a failed RF3 or RF4 it is present; skip RF3 only if `exemptConfigured=true` is already read on both hosts); the heartbeat read twice (the 15-minute bound is tight; the heartbeat control waits on #9943); the merge queue empty and `deploy_in_flight` clear. | All rows green. | Any red row means no dispatch. **Abort path** (read-state rule, case 1 only; wait for a green pair, because `off` is never run on an unread state): the owner unsets `QUIET_WINDOW_EXEMPT_USER_ID` if it was set, runs `flip.sh new-sessions-paused prd off`, and confirms the Doppler mirror reads 0. A pair that cannot be made green (a dead reporter reads as unread): the pause stays on and the question goes to the CTO. |
| RF3 | O then D | Exemption setup, owner. Set `QUIET_WINDOW_EXEMPT_USER_ID` in Doppler `prd` to the verified id, then `gh workflow run git-data-cutover.yml --ref main -f mode=redeploy -f confirm=REDEPLOY-GIT-DATA` (a same-version redeploy of both web hosts). | `exemptConfigured=true` on both hosts; then re-read the heartbeat, `deploy_in_flight` and the pause rows, because the redeploy restarts the hosts. | `exemptConfigured` absent or false, or a failed redeploy: apply the read-state rule. |
| RF4 | D | Flip, owner-named: `gh workflow run git-data-cutover.yml --ref main -f mode=flip -f confirm=FLIP-GIT-DATA`, then the `web-platform-infra-apply` environment approval by the owner. The owner's dispatch message cites the RF0 decision URLs. Read both hosts' control line immediately before the owner approves the environment and again after the run starts. | As rehearsal R1 and R2. | Do not approve the environment on a `new_sessions_paused=0` row, a live session or a stale control line (a dead reporter is unread, not zero): reject the approval and take the RF2 abort path (which waits for a green pair). A run that ends red follows the failure table with the read-state rule above. |
| RF5 | R, then the owner decides | Go/no-go: an agent reads, the owner decides. The owner starts the synthetic account's session and ends it, and attests that it ended (the R3 row). Reads: per-host `git_data_store=enabled`; `bash scripts/followthroughs/git-data-replication-signal.sh --since '<stamp>'`, where `<stamp>` is the earlier of the two per-host `enabled` readback times in the flip run log (not the cutover stamp), to the second; zero replication `push failed`, `shed` or pin-fault rows; zero `worktree_lease` errors; zero `op:git-data-bare-repo-erasure` events outside the flip's freeze span (see RF7); the `git-data-overlay-not-descendant` count and any level-50 `git-data-overlay` row, read as "Known latent behaviours before the first real flip" says (a no-go read there means the gate has not passed). | `MARKERS_PRESENT` for each host that has the exemption configured (both), read from the per-host `host_verdict=` lines and not only the final verdict line: the script sets a `NO_SESSIONS` host aside when the other host reads `MARKERS_PRESENT`, which means that host's replication path was never exercised. The owner runs a further synthetic-account session that lands on it; web-2 is outside the ingress rotation (see the Downtime table), so if no session can be landed on a host the gate is unresolved and goes to the CTO. It is presence, not per-user coverage, so the per-user R3 read still applies. Each zero is read with proof its emitter is alive (the marker rate, the reporter rows and both git-data heartbeats in the same window): a zero from a dead emitter is unread, not green. | `PENDING`, `NO_SESSIONS` and `READ_UNCLEAN` are unresolved, never a pass: re-read about every 10 minutes (the `PENDING` threshold). At the hold limit the gate has not passed: the exit is rollback (RF7) with the pause kept on, never pause OFF. The synthetic account's first-session overlay miss is expected and info-level since #11713, on an image that carries it (read `/health` first). |
| RF6 | O | Owner, only after a passed go gate. This is the first deliberate exception to "while `GIT_DATA_STORE_ENABLED` is true, do not run `off`" in "Quiet window before the flip". Unset `QUIET_WINDOW_EXEMPT_USER_ID` in Doppler `prd` (verify only through the name listing), then `bash plugins/soleur/skills/flag-set-role/scripts/flip.sh new-sessions-paused prd off`, and confirm the Doppler mirror reads 0. | On each host the newest reporter row reads 0 and at least one row newer than the `off` command reads 0 (Flagsmith is the live source). Later rows reading 1 are intermittent Flagsmith timeouts against the mirror baked at the last deploy (RF3 or RF4): containers started before RF6 refuse a new session whenever Flagsmith does not answer, until a deploy re-bakes the mirror as 0 (a re-pause writes it back to 1, so a later deploy bakes 1 again until a code fix lands, tracked on the #8211 plan comment). That is a refused session, never a lost tree, and it is not a stuck pause. The unset of the exemption is hygiene for the next deploy: running containers keep the value until then, so `exemptConfigured=true` afterwards is expected and is neither a failure nor a trigger. No redeploy to re-bake: it would lose unreplicated trees. | Repeat the `off` command only if no row newer than it reads 0 within 5 minutes, or the mirror does not read 0; if it still does not, the question goes to the CTO. |
| RF7 | D, only on a trigger or at the hold limit (flag true) | Rollback, owner-named: `gh workflow run git-data-cutover.yml --ref main -f mode=rollback -f confirm=ROLLBACK-GIT-DATA`. The triggers, the response before and after RF6, and the sequence are in "RF7 detail" below. | As rehearsal R5. | The owner is present to approve from the first dispatch: in Rehearsal 2 the window from the flip's `enabled` readback to the rollback's `disabled` readback was 121 minutes, 89 of them, per the record, the rollback's approval wait. |
| RF8 | R | Soak, 7 days: follow "After the real cutover (owned by #8211)" (the soak script, the replication-signal read and the Sentry sweep are listed there). An Art. 17 request received during the soak goes to the CLO (RF0). | Any redeploy while the flag is on has rollback-class loss exposure. | The owner holds merges that touch the release paths (`web-platform-release.yml` fires on `apps/web-platform/**` and `plugins/soleur/**`, except `plugins/soleur/docs/**` and `plugins/soleur/test/**`; `version-bump-and-release.yml` fires on `plugins/soleur/**`, `packages/opencode-plugin/**` and `plugin.json`). A merge that touches `apps/web-platform/infra/**`, `.github/workflows/apply-web-platform-infra.yml` or `tests/scripts/lib/destroy-guard-filter-web-platform.jq` also fires the production apply on push. A knowledge-base-only merge needs no hold. A deliberate deploy re-pauses and drains BEFORE the merge and follows the RF7 rule (the count and the owner's typed words); the re-pause then ends only under the second exception in the Quiet-window amendment. A deploy that happens anyway is a loss event: count and record it under the RF7 rule. There is no lever: this is owner discipline. |
| RF9 | O | Exit, each step owner-authorized: ADR-068 `adopting` to `accepted`; close #6897; delete the synthetic account (the first live Art. 17 erasure with the flag on). | `proof` and `refs_assert` refuse while the flag is on, so the evidence that the deletion worked is: the users and api_keys rows read empty (a read-only database count, as Rehearsal 2 recorded), and zero `art17-erasure-incomplete` and `op:git-data-bare-repo-erasure` events. Do not delete the pinned runs named in [Re-baselining the pinned runs (#10175)](#re-baselining-the-pinned-runs-10175). | Any such event goes to the CLO, and the deletion is not repeated by hand. |

**RF7 detail.**

- **Triggers.** Data-integrity group: any replication `push failed`, `shed` or pin-fault row; any `worktree_lease` error (rows inside a host event's unserved span are excluded, see the host-reboot bullet); any `op:git-data-bare-repo-erasure` event that is not expected (next bullet). Signal group: `ZERO_MARKERS_WITH_SESSIONS` on either host; a failed go gate, including flag true with a host not `enabled`; the hold limit reached with the flag true before RF6 and before a passed go gate (a passed gate beats the limit; with the flag absent or false it is the RF2 abort path; with `STATE UNKNOWN`, converge first).
- **An erasure event inside the freeze span is expected only if it is a refusal.** The pause does not block account deletion, and a removal inside the flip's freeze span is refused (the host wrapper exits 1 and the app records `erasure_outcome=refused`). A `refused` event that the flip run's step times place inside the span is not a trigger: count it with the number of deletions in the span, sweep it, and re-drive it after unfreeze under the Art. 17 rule; the sweep and re-drive finish before RF6, and a repeat refusal after unfreeze is a trigger that goes to the CLO. Any other outcome (`unauthorized`, `unconfigured`, `unreachable`, `host_key_mismatch`, `threw`) is a trigger whenever it happens. A stranded freeze (`FREEZE_HELD`) extends the span until the sentinel clears. An event that cannot be placed inside the span by run-log evidence is a trigger.
- **Not triggers.** `PENDING`, `NO_SESSIONS`, a single `READ_UNCLEAN` (re-read, keep the pause on), the synthetic account's expected first-session overlay miss, `exemptConfigured=true` after RF6, a `new_sessions_paused=0` row after RF6, unrelated Sentry noise, a web-2 log gap alone.
- **Before RF6** (the pause on, no real sessions): any trigger means rollback. Immediately before the owner approves the dispatch, re-read the RF2 pair (both hosts `new_sessions_paused=1` and `agent_sessions_live=0`): the gap before the rollback's first job was 89 minutes in Rehearsal 2, and the pause control fails open on an unreadable flag when the mirror is 0. If the re-read is red (a live session, or a `new_sessions_paused=0` row), do not approve: re-pause, drain, then re-read, and treat any session that ended without replicating by the rule below. A `new_sessions_paused=0` row at any other time before RF6 is a re-pause event, not a rollback trigger by itself: re-pause, drain, re-read; the window for N starts at that row.
- **After RF6: first response.** Re-pause, then confirm with the RF2 pair: two rows per host at least 90 seconds apart, both after the re-pause, reading `new_sessions_paused=1` (a single 1 proves nothing, because a baked mirror also reads 1 on a Flagsmith timeout) and `agent_sessions_live=0`. A re-pause stops new sessions only and does nothing for sessions already live, and the synthetic account stays exempt in running containers until the next deploy.
- **After RF6, before a rollback or any deploy while the flag is true** (a rollback, a forward-fix and any RF8 deploy alike, because each restarts both hosts and discards the unreplicated trees of every session that ended in the window without replicating): `agent_sessions_live=0` on both hosts is necessary and not sufficient. Re-read the RF2 pair immediately before the owner approves. The owner records, in the owner's own typed words, "roll back and accept the loss of N sessions" or "deploy and accept the loss of N sessions".
- **Counting N.** N is counted from the failure rows (`push failed`, `shed`, pin-fault, `worktree_lease`) and is a floor, because a session killed by a crash emits no row: type "at least N". The window starts at the RF6 `off` command (the flag takes up to 30 seconds to reach a host and the reporter writes one row a minute, so the first 0 row is too late) and runs through the re-pause and the drain of the sessions live at that moment; synthetic-account sessions are excluded.
- **Unknown N (after RF6 only; before RF6 there are no real sessions, so the hold limit with `READ_UNCLEAN` or `PENDING` simply means rollback).** The replication marker is presence-only, so N cannot be counted from it: for `ZERO_MARKERS_WITH_SESSIONS`, a failed signal read, `READ_UNCLEAN` and a failed go gate, N is unknown, and an unknown N dominates any counted rows. It stays unknown for the whole soak: ending the re-pause does not clear it, and any later rollback or deploy goes to the CTO. While N is unknown: no deploy, no rollback, and the question goes to the CTO at once; the owner sets the maximum wait for the answer (the sheet sets none).
- **Which triggers roll back.** Rollback after RF6 is for the data-integrity group only; the signal group means re-pause and investigate. An erasure outcome of `unauthorized` or `host_key_mismatch` is a fleet fault that a rollback does not repair: it goes to the CLO with a fix, not to rollback.
- **Ending a re-pause** is governed by the second exception in the Quiet-window amendment. A signal-group cause needs a complete fresh RF5 pass whose window starts after the cause was cleared (`--since` the clearing time, not the flip's readback); if the exemption is gone after a deploy so that pass cannot run, the re-pause stays and the question goes to the CTO. A re-pause caused by the data-integrity group never ends by `off` on the owner's call: it ends by rollback or a CTO ruling. A re-pause writes the Doppler mirror back to 1; how long new sessions stay refused is the owner's schedule decision, which the sheet does not number.
- **Rollback sequence.** Unset the exemption before the dispatch (the rollback redeploy then clears it). Then the rehearsal rows apply: R5 reads `disabled` on both hosts, pause OFF only after that readback, R6 is `refs_assert` only (no deletion), and R8 clears or records the stamp. The backstop in "After the real cutover" applies: do not decommission the LUKS volume until git-data-only writes are reconciled.
- **End state.** After a rollback the store may hold the synthetic account's repository and any real user's replicated repository. The pause is already off after a rollback, so the read-state rule's abort path does not apply. Whether a second flip attempt is accepted is decided by the flip's `proof` (`store_not_empty`); take that question to the CTO, and a second attempt restarts at RF1.

Reads in this sheet go through a workflow annotation, a Better Stack query, a Sentry query, a Doppler name listing, `/health`, a `gh` read or the read-only database count; none reads a host by hand over SSH.

### The D6 rotate (dispatch BEFORE the flip)

**Never dispatch the rotate after the flip, or after any run that executed the flag-write step.** From the first
`flip` the LUKS volume may hold the only copy of the replicated repositories, and a rotate destroys it. The rule for
an operator is: dispatch a rotate only if no run of `git-data-cutover.yml` executed the `Write GIT_DATA_STORE_ENABLED`
step (any conclusion other than skipped, in any attempt). If the guard refuses with `store_dirty`, do not dispatch
again and escalate on #10175 and #8571; with `cutover_in_flight`, wait for that run and re-dispatch once; with
`scan_unreadable`, re-dispatch at most once and then stop and escalate. A flip that was
refused at a precondition, a `mode=proof` run and a rehearsal that never reached the write step leave the store
clean, and the rotate stays allowed. The apply workflow enforces the rule (#10175): the step `Rotate precondition —
store never written (cutover run records)` refuses the rotate once any attempt of any `git-data-cutover.yml` run
executed the flag-write step, whatever that step concluded (a failed or cancelled write may have landed), and a
rollback does not reopen it:
rollback is flag-off only and the data stays on the LUKS volume (ADR-239). There is no bypass input. The rule
reads run records, not the flag and not `GIT_DATA_LUKS_CUTOVER_AT` (a rollback clears the stamp since #10297 and may have left it before, so it decides
nothing). See [When a rotate is needed after the flip](#when-a-rotate-is-needed-after-the-flip-10175).

`d6_replace_stale` requires a completed `git-data-host-rotate` run — a fresh host PLUS a re-minted
`GIT_DATA_LUKS_KEY`, volume and Doppler secret together (the passphrase can only rotate with a fresh
volume). A rotate run counts only when its job succeeded AND it carries the last-step marker
`Rotate completed (d6 marker)` (#10166): runs from before the marker cannot discharge D6, so the rotate
must be dispatched once more after that change merges (a destructive re-rotate: fresh host, re-minted
key). A later plain replace does not invalidate a stamp (it never re-mints the key); the stamp attests that
a rotate job completed, not the key-escrow state. Never re-run a rotate run from the GitHub UI: the gate
reads the latest attempt, so a re-run hides the failed attempt from it (the failed attempt stays visible with
`gh run view <id> --attempt 1`). A re-run that completes as a rotate stamps, but it re-executes the destructive
apply; one refused at the plan gate reads as nothing having happened and lets an older stamp discharge D6.
Dispatch a fresh rotate instead. A rotate run that dies before its precondition step (checkout or credential setup) or is refused at that step never reached the apply, so it reads `skip` like a failed plain replace: the run record carries no dispatch inputs to tell them apart, and an older stamp stays valid because nothing was changed (a ruled trade-off, 2026-10-13: the gate blocks only on an attempt whose apply began). (Two statements here are inferred from the run-record shape and have not been observed on a live run: that a re-run refused at the plan gate reads `skip`, and that an in-progress run which does not list the job yet is treated as in flight.) The gate
reads the 100 newest dispatch runs of the apply workflow (every target counts toward the 100), so a rotate
older than that is not visible to it. Dispatch it off `main`:

```bash
gh workflow run apply-web-platform-infra.yml --ref main   -f apply_target=git-data-host-rotate -f confirm=ROTATE-GIT-DATA -f reason="<why this rotate, with the issue number>"
```

The rotate's `served_repos=0` precondition reads the latest `stage=boot_complete` emit for
`host_name=soleur-git-data` out of Better Stack — pinned to the git-data source
(`t520508_soleur_git_data_prd_logs` UNION'd with the `s3` archive; the emit is once-per-boot, and the
shared inngest source the reader defaults to answers zero rows for this host) — and fails closed when
the store cannot be read empty. That reading is a once-per-boot observation, **not a live proof of
emptiness**: a flipped store takes writes without a reboot and the row still says `served_repos=0`. It
is therefore only a second layer: the step also requires the row to be strictly newer than the single
`soleur-git-data` server's Hetzner `created` time (so a row from a previous host cannot discharge it), and
the first layer is the run-record step above. Both steps run before the rung-2 interlock and every plan step.

| Rotate precondition refusal (step annotation) | Meaning | Action |
|---|---|---|
| `store_dirty` (names a run id) | That run of `git-data-cutover.yml` executed the flag-write step (any attempt, any conclusion). The store may hold the only copy of replicated repositories. | Do not rotate. Read [When a rotate is needed after the flip](#when-a-rotate-is-needed-after-the-flip-10175). There is no bypass input. |
| `cutover_in_flight` (names a run id) | A cutover run is still running. | Re-dispatch after it finishes. |
| `scan_unreadable` | A run record could not be read: an API error, a page or count mismatch, an unknown run status, no job named `cutover` or no flag-write step in a run created after the seam landed (a rename), or `scan_unreadable pinned_run_missing`: a pinned run is no longer listed as completed, so the history cannot be proven complete. A named run id (`scan_unreadable <id>`) with no job steps is an old post-seam run whose step list was stripped (see the re-baseline section). | Fail closed: an unreadable history is not a clean one. Re-dispatch at most once and then stop. For `pinned_run_missing`, see [Re-baselining the pinned runs](#re-baselining-the-pinned-runs-10175). Otherwise compare the step name constant in `scripts/lib/git-data-store-dirty-scan.sh` with `git-data-cutover.yml` (the parity test pins them). The name GitHub records is the YAML-parsed one, truncated at the first space-then-hash (`Write GIT_DATA_STORE_ENABLED (via the`). |
| `stale_boot_complete` | The newest `boot_complete` row is not newer than the current server's creation, so `served_repos=0` describes a previous host. | Wait for the current host's `boot_complete`, or investigate the emit path. |
| `boot_complete_unreadable` | The `boot_complete` time or the server's creation time could not be read (exactly one server named `soleur-git-data` is required; `HCLOUD_TOKEN` must be loaded). | Fail closed; re-dispatch once the read path is verified. |

The scan reads every attempt of every run (a re-run that skips the write step cannot hide the first attempt's
write). Runs created before 2026-09-30T02:18:17Z predate the write step and could not write the flag, so an
absent step there is clean (verified against the recorded runs, not enforced by code). Known residuals, accepted
by the owner as a floor against the accidental dispatch and not a defence against a hostile owner: a flag set
outside the workflow (a hand-run `doppler secrets set`, the Doppler API, a resume arm B load) is invisible to the
scan; a post-pin run record deleted by hand is outside the threat model (repository write access already allows a
dispatch); and the rotate is gated only by the typed token `ROTATE-GIT-DATA`, this guard and the `main`-only branch
policy of the `infra-privileged` environment, which has **no required reviewers**, so no human approval stands in
front of it. A rotate that is refused here has no in-workflow exit (below). A `d6_replace_stale` that fires again
after a flip attempt (the stamped rotate aged out of the 100-run window) is a deadlock the guard cannot resolve by
dispatch; the durable rotate stamp is tracked in #10216.

### Re-baselining the pinned runs (#10175)

The scan proves the history is complete by requiring two post-seam runs to still be listed as `completed` and their
step lists readable (`GDSD_PINNED_RUNS` in `scripts/lib/git-data-store-dirty-scan.sh`: `36685251588` from 2026-09-30
and `37823216637` from 2026-10-08). Run records can be deleted and `total_count` shrinks with them, so without that
proof a deleted flip would read clean. Two measured facts set the horizon (2026-10-13, read-only API): run records
are still listed at 196 days although the artifact-and-log retention setting reads 90 days, so the deletion horizon is
unknown and not relied on; and GitHub strips a job's step list at about 170 days, after which a step-less post-seam
job reads `unreadable`. The scan therefore turns closed by about **2027-03-18** at the latest (170 days after the
oldest pin), earlier if a pin is deleted. It prints a `::warning::` once the oldest pin is more than 120 days old, but
only while a rotate is dispatched, so the real early warning is the tracker #10216 calendar item for **2026-12-01**.
To re-baseline: while the old pins are still listed and readable, run
`GITHUB_REPOSITORY=jikig-ai/soleur bash -c 'source scripts/lib/git-data-store-dirty-scan.sh; git_data_store_dirty_list | git_data_store_dirty_scan'`
and require `store_clean`; then open a PR that sets `GDSD_PINNED_RUNS` to two newer completed runs of
`git-data-cutover.yml` (dispatch a `mode=proof` run if none is newer than the seam), and update the two run ids in
`plugins/soleur/test/terraform-target-parity.test.ts` only if its derived constants moved (they are read from the
library). **If the window is missed** (the guard already reports `pinned_run_missing`), the history can no longer be
proven complete from run records: the only exits are an owner attestation PR (owner and CLO reviewing) that moves the
pins and states, with evidence (the Doppler `GIT_DATA_STORE_ENABLED` value is not `true`, and no `git_data_store=`
readback of `enabled` in Better Stack since the last pin), that no flip happened in the gap; or the live emptiness
proof (#10211). After a flip the scan is dirty for good, so the pins can no longer be moved.

Moving the pins is not enough by itself once any other post-seam run record has lost its step list (about 170 days
after it was created): the scan reads every listed run, so that run reads `scan_unreadable <id>` until its record is
deleted or the owner attests it in the same PR. Plan the re-baseline PR to cover that too; the standing policy for
stripped post-seam records (an age-aware verdict plus the attestation) is tracked in #10216.

**Owner action after the #10175 PR merges:** a "Re-run failed jobs" on a rotate run that predates the guard executes
the OLD workflow, which has no guard. Delete those run records so nothing can be re-run:
`gh run delete 38140050880`, `gh run delete 38383684022`, `gh run delete 38384137515`. None carries the d6 marker, so
no stamp is lost, but the deletion DOES change the flip gate's reading: while run 38384137515 (a failed rotate
attempt) is the newest rotate record, `d6_last_rotate_failed` blocks the flip and an older success cannot override it;
once it and 38140050880 are deleted the gate reads `d6_replace_stale` (no stamped rotate), and a fresh rotate on the
never-flipped store is the next step. Deleting only one of the two failed attempts leaves the other blocking.

### When a rotate is needed after the flip (#10175)

The guard is a floor against the accidental dispatch, not a prohibition on ever rotating.

- **No bypass input.** The workflow offers none and the step carries no `continue-on-error`.
- **A suspected `GIT_DATA_LUKS_KEY` compromise (a Doppler secret exposure included) is an owner-run break-glass,
  not a workflow dispatch.** The volume may hold the only copy of some repositories: work that was never pushed to
  GitHub and is not on a web host is **not** re-seeded from anywhere. A rotate destroys it.
  **Today only containment can be done.** No built route copies the repositories off the volume (copy mode, #8571;
  backups, #14799), and none turns a loaded store back on (`mode=flip` refuses it with `store_not_empty`).

  **Do now:**
  1. Tell the owner and the CLO, and remove the exposed copy (log, paste, message).
  2. **Keep `GIT_DATA_LUKS_KEY` in Doppler as it is**: do not delete or change its value, or its `prd_git_data` config.
     Without it the data cannot be read or copied.
  3. Revoke whoever or whatever leaked the value. The leaked value still opens this volume until the data is re-encrypted,
     so also replace anything exposed with it that can reach the volume: the Hetzner write token first, then root access to
     the host. Leave the host's own boot token alone unless it is the leak: without it the store does not open at the next
     boot.
  4. If someone could be using the key right now, and with the owner's go: first
     [hold web redeploys](#hold-web-redeploys-while-storage-is-down-13891) and check that no release run is in progress,
     because work not yet saved to the store is lost in a redeploy. Then shut the git-data host down cleanly, and detach the
     volume (delete protection does not stop a detach). The data stays on it, and no user can save to the store. No
     dispatch is built for the shutdown or the detach.
  5. Stop, and escalate on #8571 and #10175. Without a verified copy, only the owner can accept the loss, in writing, on
     #10175.

  **What a rotate procedure must satisfy** (to be written with the copy route, #8571):
  - Before the rotate is dispatched, a copy held off this volume is verified complete, with writes off. The PR that lifts the
    `store_dirty` guard replaces it, and the `served_repos=0` check, with a check of that copy. It does not just remove them.
  - Writes to the store are off before the copy starts and stay off until the copy is loaded into the new volume and
    verified. A detach alone does not do that: the store flag stays on, so the app would write to the new blank volume.
  - `mode=rollback` and the rotate each redeploy the web app themselves, and disabling `web-platform-release.yml` does not
    stop that. Drain sessions and get the owner's typed acceptance before each ("RF7 detail").
  - Never empty the store to make a check pass (`served_repos`, `store_not_empty`).
  - A dated re-protect issue is open before any protection comes off (ADR-282, "Deliberate unprotect").
  - The lock comes off first, in its own reviewed PR: `delete_protection = false`, with the owner and the CLO as reviewers
    and a line `[ack-destroy]` in the merge message. That line also accepts any other destroy in the plan, so read the plan.
    If its apply fails, re-run that push run, and only if no later infra merge has applied: `manual-rerun` cannot carry the
    line. An unlock that was refused stays pending, and the next merge that carries the line applies it. Go on only when the
    [read-back](#read-back-the-delete-protection-flag-git-data-volume) says `not-protected`.
  - `prevent_destroy` and the `store_dirty` guard come off in a second reviewed PR, after every other rotate precondition is
    known to pass. One cannot be known beforehand: the job waits for a single-use key window (ADR-341). With the lock still on, the plan would pass, and the apply would detach the volume and then fail the
    delete, possibly after replacing the passphrase.
  - If the rotate deletes the volume and does not create the new one, every per-merge apply halts, the re-protect PR's
    included. That PR then merges with `[skip-web-platform-apply]`, and `git-data-host-create` creates the volume protected.
  - All three guards go back on straight after, also if the rotate is refused, fails or is abandoned. The new volume has a
    new id: look it up by name, `soleur-git-data-luks-store`, and update the read-back command in the same PR.

  Each of those PRs edits the GDV rows of `plugins/soleur/test/terraform-target-parity.test.ts`.
  Containment within hours, re-encryption within days, and Art. 33's 72 hours counted from awareness.
- **Accepted residue.** An erased repository is unlinked, not overwritten (ADR-239), so the ordinary Art. 17
  residue stays until a copy mode (#8571) or the "store measured empty" marker (the follow-up below) lands. That
  acceptance is re-evaluated by **2026-11-12**, the date of the plaintext-volume outer-retention decision; a second
  slip returns to the CLO (ADR-239 Amendment 2026-10-12).
- **Escalate** on issue #10175 (the guard) and issue #8571 (copy mode), and to the owner.

Follow-ups, not built here: the mode-unique "store measured empty" marker step in `git-data-cutover.yml`, which is
the later live proof and the exit from dirty (#10211; blocked on #8571 for a populated store); the pinned-run
re-baseline, the durable rotate stamp and required reviewers on
`infra-privileged` (tracker #10216; its `delete_protection` item is declared in `git-data-luks.tf`, and its
scheduled read-back is still open); #9943 (machine-enforce the
heartbeat flip precondition, merged design, a different workflow); #6975 (a per-host heartbeat suffix so a healthy
web-1 probe cannot mask a dead web-2-to-git-data path, a Terraform fan-out). The web-fed `soleur-git-data-prd`
heartbeat is not a flip precondition, so #6975 does not block the flip: the binding read is the host's own
`soleur-git-data-host-prd`.

### Read back the delete-protection flag (git-data volume)

Read-only: one GET of volume `107140231` (`hcloud_volume.git_data_luks`) with the Hetzner Read-permission token, and one
word of output. Run it after any merge that touches `git-data-luks.tf`, once the push run of
`apply-web-platform-infra.yml` for that merge has ended. A green merge proves nothing about the live volume.

```bash
doppler run -p soleur -c prd_terraform --only-secrets HCLOUD_TOKEN_READONLY --no-exit-on-missing-only-secrets -- sh -c '[ -n "$HCLOUD_TOKEN_READONLY" ] || { echo missing-token; exit 3; }; r=$(printf "header = \"Authorization: Bearer %s\"\n" "$HCLOUD_TOKEN_READONLY" | curl --disable --noproxy "*" -sS --config - --max-time 30 -w "\n%{http_code}" https://api.hetzner.cloud/v1/volumes/107140231) || { echo read-failed; exit 2; }; case "$(printf %s "$r" | tail -n 1)" in 200) w=$(printf %s "$r" | sed "\$d" | jq -r "if .volume.protection.delete == true then \"protected\" elif .volume.protection.delete == false then \"not-protected\" else \"read-failed\" end" 2>/dev/null);; 404) w=volume-gone;; *) w=read-failed;; esac; case "$w" in protected) echo protected;; not-protected) echo not-protected; exit 1;; volume-gone) echo volume-gone; exit 4;; *) echo read-failed; exit 2;; esac'
```

Expected: `protected`. The words mean what the table in
[workspaces-luks-cutover-6604.md](workspaces-luks-cutover-6604.md#read-back-the-delete-protection-flag-read-only-token)
says. On `not-protected` outside a reviewed lift, recommend the owner-approved `apply_target=manual-rerun`; it applies the
whole per-merge plan, so never run it unprompted. No scheduled check reads this volume yet (#10216).

**If you came here from the apply's git-data volume halt**, the word tells you which case you are in. Tell the owner either
way, never dispatch `manual-rerun` (it halts again), and put `[skip-web-platform-apply]` in other infra merges until it is
settled (not in the PR that fixes it):

- `protected` or `not-protected`: the volume exists. If the plan says *create*, Terraform state lost it: re-adopt it with an
  owner-reviewed PR that adds an `import` block for the existing id, and read that plan before merging. If the plan says
  *delete*, *replace*, *forget* or *move*, revert the change that caused it.
- `volume-gone`: follow that row of the linked table. Do not let any route create a new volume before the owner decides; an
  empty volume reads as a healthy store.
- `read-failed`, `missing-token` or nothing: the read did not happen. Decide nothing from it; fix the read first.

## What the read-only dispatch does

`git-data-cutover.yml` (`workflow_dispatch`, input `confirm=CUTOVER-GIT-DATA`, from `main`). One job,
`cutover`, behind the `web-platform-infra-apply` environment approval. The whole run holds the
`git-data-state` concurrency group, so it never overlaps a git-data replace, birth or rehearsal.

1. Confirm token.
2. **Flag precheck** (`git-data-flag-precheck.sh`, the only step holding the `prd` read token). An empty
   token refuses `verdict=flag_token_absent`. A failed read refuses
   `verdict=flag_read_failed reason=<auth_invalid|config_not_found|forbidden|network|scope_mismatch|unknown>`;
   the reason is a fixed word mapped from the CLI's error, which is never printed. `scope_mismatch` means
   the token resolves a config other than `prd`, where a missing flag would read as unset.
   `GIT_DATA_STORE_ENABLED=true` refuses `verdict=flag_already_true`. All exit 5.
   It then prints the informational `TOFU_ARM present|absent|unknown` line (whether the app still
   carries the unpinned fallback arm, #5914) and reads git-data's host-key pin, `GIT_DATA_SSH_HOST_KEY`,
   with the same token. An absent or malformed pin, or a failed read, refuses
   `verdict=git_data_host_key_unavailable reason=<absent|invalid>` (exit 5), or `reason=<word> rc=<n>` when the read itself fails. A valid pin is
   written to `$RUNNER_TEMP/git-data.pin` and only its `SHA256:` fingerprint is printed.
3. **Secrets present.** An empty `DOPPLER_TOKEN_GIT_DATA_ROOT` refuses `verdict=git_data_root_token_absent`.
4. CF tunnel bridge to the jump holder (`local.jump_holder` in `tunnel.tf`: the bastion since 2026-12-31, or web-1).
5. **Key fetch** from the separate Doppler project `soleur-git-data-root`. A failure refuses
   `verdict=git_data_root_key_fetch_failed reason=<rc_nonzero|empty|not_openssh_key>`.
6. `ssh_config` writer (literal jump target, `IdentitiesOnly`, no forwarding). It writes one
   known_hosts file through the bridge's validated `write-known-hosts.sh`: the jump holder from its committed
   pin (`apps/web-platform/infra/bastion-ssh-host-key.pub` or `web-1-ssh-host-key.pub`), `git-data` from the precheck's pin. Both Host
   blocks are strict, each under its own `HostKeyAlias` and algorithm (ED25519 for the
   bastion and git-data, ECDSA-P256 for web-1); git-data is reached through the jump holder's block, so the jump hop is pinned too.
7. **Script.** First a configuration check (`probe=config`, exit 5, nothing dialed or printed): every
   configurable path is a safe literal. Then the access gate (`role=web`, `role=git-data-jump`,
   `role=git-data-auth`; exit 3 on any non-ok, including
   `verdict=host_key_mismatch reason=<changed|unknown|alg>`), then the fail-closed store probes
   (exit 5), in order:
   - `probe=store-mounted`: the store root is mounted on a device (`old_store_unmounted`);
   - `probe=store-on-mapper`: that device is the LUKS mapper `/dev/mapper/git-data`
     (`store_not_on_mapper`; ADR-239 D1 says the render never serves anything else);
   - then ONE ssh session reports two probes, so every fact is read at one instant.
     `probe=store-verified`: the store is still served by that device, the freeze sentinel
     `/mnt/git-data/.cutover-freeze` is absent (read first, so a frozen store reads frozen), the
     mounted filesystem has a UUID, and the bootstrap's marker `/etc/git-data/store-verified` (the
     one every store wrapper requires, ADR-239 D3) holds that UUID on its first line
     (`store_unverified reason=<no_fs_uuid|marker_absent|marker_mismatch>`, or `cutover_frozen`).
     `probe=store-empty`: `repositories/`'s containing mount is the store root, and it holds no
     entry except `.*.init.lock` dotfiles and `lost+found`, the bootstrap's own `_repo_count` rule
     (`store_not_empty`). A `store_unverified` means every wrapper refuses on the host right now;
     `cutover_frozen` means provision, remove, the transport wrapper and pre-receive do. The probes
     read as root while the wrappers run as git, so a permission fault can make the wrappers refuse
     where the proof passes: the proof is never **stricter** than the wrappers, and the git-user
     path is attested by `boot_complete erasure_probe=yes` and the fence probe's `runuser` checks.

   A probe that could not be answered is `probe_failed rc=<n>`; a dangling symlink, a missing
   repositories directory or a second mount over it is `probe_failed`, never a zero count.
   Then the **fence probe** (#8101, exit 5). It checks what a push actually depends on:
   - a real `root:git 750` hooks directory, under a root-owned parent nobody else can write;
   - a real `root:root 755` `pre-receive` that the `git` user can read and execute;
   - the installed transport wrapper pins pushes to that directory on git's command line, and the
     system `core.hooksPath` (includes resolved) names it too;
   - both sit on the store device the first probe accepted.

   It reads `probe=fence-shape verdict=ok`, `verdict=fence_not_intact reason=<word>`, or
   `probe_failed rc=<n>|reason=arg_<name>`. It checks the fence's shape, not which hook is installed.
8. Teardown, always.

Exit 0 means: root authenticated end to end; the store is served by the LUKS mapper, with the
bootstrap's store marker bound to its filesystem; it is not frozen; its repositories directory holds
no entry (lock dotfiles and `lost+found` excepted); and a push would run a root-owned `pre-receive` of the planted shape from that store. It does **not**
determine when encryption at rest became active for the Art. 30 register: that determination is
#8634's, and this dry run leaves it alone. Before PR #8511 a compromised web-1 could forge
that answer (ADR-220 D4). With both hops pinned (ADR-237), web-1 can no longer stand in for
git-data. A pinned key authenticates the host, not the truth of its answer: a compromised git-data
can still answer falsely, which is why the probes stay bounded and fail-closed.

Read the annotations without a dashboard:
`gh api repos/jikig-ai/soleur/check-runs/<job-id>/annotations --jq '.[].message'`, with the job id from
`gh run view <run-id> --json jobs --jq '.jobs[0].databaseId'`.

## Post-merge order (#8189)

Each prod step needs explicit authorization for that step. A menu acknowledgement does not count
(`hr-menu-option-ack-not-prod-write-auth`).

1. **Root-key apply.** Dispatch `apply-git-data-root-key.yml` from `main` with its typed confirm token,
   then approve the environment. The root is additive-only, with no exception: it refuses any plan other
   than a create of exactly its seven addresses or a no-op (`verdict=git_data_root_key_non_additive`,
   which also covers an import or a moved address). Once the fingerprint file is committed, it refuses a
   create of the key itself (`verdict=git_data_root_key_remint_refused`). It prints the key's `SHA256:`
   fingerprint read from Terraform state, and only after that value equals the fingerprint of the
   Hetzner key object's public key (`verdict=git_data_root_key_fingerprint_mismatch` otherwise). Any
   non-success except a run-level cancel emails ops through `notify-root-key-apply`.
2. **Fingerprint PR.** A PR commits the printed value to
   `apps/web-platform/infra/git-data-root-key.fingerprint` and merges.
3. **Replace.** Dispatch `apply-web-platform-infra.yml` from `main` with
   `apply_target=git-data-host-replace`. The replace gate's `git_data_root_key_arm` must pass. This is
   the only way the key reaches the host.
4. **Private-NIC readiness read** (below). It must read `up`.
5. **Dry run.** Dispatch `git-data-cutover.yml` from `main` and approve. It must read
   `role=git-data-auth verdict=ok`, clear the store probes and the fence probe, and exit 0.
   **Done:** first met by run [35119099336](https://github.com/jikig-ai/soleur/actions/runs/35119099336) (2026-09-16, before the fence probe and host-key pinning); met as now worded by run [36339208990](https://github.com/jikig-ai/soleur/actions/runs/36339208990) (2026-09-27, `verdict=clear`, #5914 issuecomment-5859802570).

### Private-NIC readiness read (step 4)

`web-git-data-probe.sh` runs on web-1 every 60 s. On a successful bounded TCP connect to `10.0.1.20:22`
over the private network, it pings the `soleur-git-data-prd` heartbeat (`betteruptime_heartbeat.git_data_prd`
in `git-data.tf`, period 60 s, grace 180 s). A green read proves the fresh host's private NIC is up and
its sshd port answers. It does **not** prove that git transport serves or that the root key was
delivered; the dry run proves that.

Read it no earlier than 4 minutes (period plus grace) after the replace run completed
(`gh run view <run-id> --json conclusion,updatedAt`), so a beat from before the replace cannot account
for `up`:

```bash
curl -fsS -H "Authorization: Bearer $(doppler secrets get BETTERSTACK_API_TOKEN_READONLY --plain -p soleur -c prd_terraform)" \
  'https://uptime.betterstack.com/api/v2/heartbeats?per_page=250' \
  | jq '.data[] | select(.attributes.name == "soleur-git-data-prd") | {id, status: .attributes.status, paused: .attributes.paused}'
```

- `up` — proceed to the dry run.
- `down` — the fresh host's private NIC or sshd is not up. A fresh Hetzner host can boot with its
  private NIC down (learning `2026-07-07-immutable-redeploy.md`). Re-dispatch the replace; the LUKS volume
  is retained.
- `paused` — the heartbeat is not armed, so this read proves nothing. Arming is
  `arm-heartbeats.sh --arm` inside `apply-web-platform-infra.yml`, and it skips an address absent from
  state. Rely on the dry run's `role=git-data-jump` verdict for L3 instead.
- `pending` — Better Stack has not received a first beat since the heartbeat was created or unpaused.
  Treat it like `paused`: it proves nothing either way. Rely on the dry run's `role=git-data-jump`
  verdict.
- **No output** (the command prints nothing and exits 0) — no heartbeat named `soleur-git-data-prd` is
  in the listing. Treat it like `paused`, and rely on the dry run's `role=git-data-jump` verdict. A
  non-zero exit is a failed read, not an answer; read again.

## Host-key pinning post-merge sequence (#7226, #5914)

PR #8511 (ADR-237) pins web-1's host key on every CI path and git-data's on the cutover workflow
and in the app. It publishes no git-data pin by itself: the pin is created by the next
`git-data-host-replace`. Each prod step below needs its own explicit authorization
(`hr-menu-option-ack-not-prod-write-auth`).

1. **Merge.** From this merge on, any merge-triggered `apply-web-platform-infra.yml` run runs
   `terraform_data.web_1_host_key_probe` (a read-only `true` over the strict Terraform path) and must
   end `success`. Read the latest ones; every `conclusion` must be `success`:

   ```bash
   gh run list --workflow apply-web-platform-infra.yml --event push -L 5 --json conclusion,databaseId,createdAt
   ```

   The bash path was proven before merge (AC15): `workspaces-luks-verify.yml` run
   [35636913078](https://github.com/jikig-ai/soleur/actions/runs/35636913078), on branch commit
   `d916e62f1`, concluded `success` over the pinned strict path. Its log shows
   `pinned web-1 ecdsa-sha2-nistp256 SHA256:ARBTzhY4hCGXKwWZ2j9aOc4zZefBYgAxJncoVglvuok` and
   `workspaces-luks re-assert PASSED`.
2. **Rung-2 re-rehearsal, then the evidence-only PR.** Dispatch `git-data-rung2-rehearsal.yml`
   (`REHEARSE-GIT-DATA`, `dry_run=false`, `--ref main`), then land its evidence in an
   evidence-only PR ([two-PR sequence](git-data-rung2-rehearsal.md#changing-the-payload-the-two-pr-sequence);
   PR #8511 is the payload PR and deleted the old evidence file). Until that PR merges, **birth and
   replace refuse, including an emergency replace** — see "The rung-2 emergency-replace gap" below.
   - **HELD until PR #8564 merges** (the operator ruling on DC-2, posted on #5914). PR #8564 changes
     the same hash-bound payload, so a rehearsal dispatched for #8511 alone is voided by that merge.
     One rehearsal after PR #8564 covers both payloads. It must read the values in
     [The LUKS-serving render](#the-luks-serving-render-pr1-of-8211). This lengthens the gap in "The
     rung-2 emergency-replace gap"; that is the accepted price of not paying for two rehearsals.
3. **`git-data-host-replace`.**
   - The replace rotates the host key (`-replace` of `tls_private_key.git_data_host_ssh`),
     `git_data_boot_verify` passes (it includes the cloud-init boot proof that sshd serves exactly the
     Terraform key), and `GIT_DATA_SSH_HOST_KEY` publishes to `prd`.
   - The same apply run (replace, rotate or birth) loads the pin ITSELF: since #8211 PR2 the
     `git-data-pin-redeploy.yml` follower is retired and each git-data job carries an inline
     `pin_load` step that runs after a verified boot poll — it POSTs `/hooks/deploy` and polls
     `/hooks/deploy-status` for the same-version frame (`ok`, `start_ts` newer than the
     pre-dispatch baseline), redeploying the RUNNING image so every web host re-reads `prd` and
     picks up the rotated `GIT_DATA_SSH_HOST_KEY`. Check the apply run's pin_load step:

     ```bash
     gh run view <apply-run-id> --json jobs --jq '.jobs[] | select(.name | test("git.data")) | .steps[] | select(.name | test("pin")) | {name, conclusion}'
     ```

     It must be `success` (skipped is correct only when the boot poll did not pass — a red
     job). Better Stack must then show `git_data_pin=present` with the fingerprint the apply
     run printed (go/no-go below). If `pin_load` failed — webhook unreachable, a degraded
     fan-out, a timeout — the fleet still trusts the OLD pin and every git fetch/push fails
     host-key verification: verify with the same Better Stack check the cutover's per-host
     readback uses, then re-run the load by dispatching `git-data-cutover.yml` with
     `mode=redeploy` (the standalone lever — it runs track.sh without touching the flag or
     the host). Never re-dispatch the replace to get a pin-load.

   - **If the replace failed after the secret published:** re-dispatch the replace. The replace gate
     accepts that plan.
   - **If the replace failed before the new server was created:** state holds the new key, no server,
     and the old host's pin. The replace gate needs a server to delete, so re-dispatch
     `git-data-host-create` instead (see `git-data-birth.md`). The birth gate accepts a pin `update`
     only while the same plan creates `hcloud_server.git_data`.
   - **If only the pin-load failed:** never replace again for it. The pin load is the apply job's
     `pin_load` step (#8211 PR2 — the follower is retired); re-run it with the standalone lever,
     which runs the same track.sh without touching the flag or the host:

     ```bash
     gh workflow run git-data-cutover.yml --ref main -f mode=redeploy -f confirm=REDEPLOY-GIT-DATA
     ```

4. **Strict dry run.** Dispatch `git-data-cutover.yml` from `main`. It must read
   `role=git-data-auth verdict=ok` with both hops pinned. Then tick the #7226 item under Preconditions
   and flip ADR-237 to `accepted` in a docs PR.
   **Done:** run [36119817656](https://github.com/jikig-ai/soleur/actions/runs/36119817656) (2026-09-25) read `role=git-data-auth verdict=ok` with both hops pinned (it exited 5 on `probe=store-not-cut-over verdict=already_cut_over`, a store probe since retired); re-met clean by run [36339208990](https://github.com/jikig-ai/soleur/actions/runs/36339208990) (2026-09-27, `verdict=clear`). ADR-237 `accepted` 2026-09-27 (PR #9036); see Preconditions.
5. **Discharge the erasures left pending.** After the pin is fixed (step 3 GO) and before step 6 or any
   flag flip:
   1. Collect the repository ids from Sentry: every `op:git-data-bare-repo-erasure` event since the
      PR #8511 merge (2026-09-22T12:07:01Z), using the sweep query under "Store not empty" (step 3
      there) with its period widened to cover the merge. Do not filter on `erasure_outcome`: the
      `removeGitDataRepo threw` arm carries no such tag. Read every page: the list call returns a
      `Link: <…>; rel="next"; results="true|false"` header, so capture headers (`curl -D <file>`)
      and follow the cursor until `results="false"`. Run the sweep again just before you write
      the #5914 record; the window ends at that second read. **The ids stay in Sentry.** They go on
      no issue, PR, commit, workflow input or log, and neither does a hash of an id or of the list.
      This repository and its Actions logs are public, and `workspace_id` is `auth.users.id`. The
      record carries counts and Sentry issue ids only. **The agent transcript and the terminal are
      logs too:** never run the "Store not empty" step-3 block as written (its final `jq … @tsv`
      prints one id per line). Write the sweep as an uncommitted script that prints only counts
      and Sentry issue ids, run it as `doppler run -p soleur -c prd -- bash <script>` with
      `set +x`, send `jq`'s stderr to `/dev/null` (a `jq` error echoes the value it failed on),
      read each exit status, and feed ids only into an aggregating `awk` or `sort -u | wc -l`.
      Read the issue list AND each issue's `events/?full=true` with `curl -D` and follow
      `rel="next"`, keeping only events inside the window.

      **Also sweep by message text** (added 2026-09-28 by the first step-5 record, #5914
      issuecomment-5865758722). An Error-path report reaches Sentry as `feature=pino-mirror`
      without its `feature`/`op` tags (#8629), so the tag query alone reads 0 for it whatever
      happened. Until PR #9096 the erasure report used that path, and the `removeGitDataRepo threw`
      arm still does. So over the same window also run the free-text queries `"git-data erasure"`,
      `"refusing unsafe workspace_id"` and `"GIT_DATA_SSH_HOST is unset"` against the organization
      issues endpoint:
      `curl -G -D <hdr> --data-urlencode 'query="git-data erasure"' --data-urlencode start=<window start> --data-urlencode end=<window end> …/organizations/jikigai-eu/issues/`,
      with the same pagination, printing only each issue's `.id` and `.count` (never `.title`: the
      `refusing unsafe workspace_id` title embeds the raw id). De-duplicate hits against the tag
      sweep by issue id. Pair every zero with three positive controls: the token and host list any
      organization issue; the tag syntax (`feature:pino-mirror`) returns issues; free text on a bare
      phrase from an existing issue title returns it. A pre-#9096 Error-path erasure event carries
      its repository id and `detail` in its `category: "pino"` breadcrumb
      (`.entries[] | select(.type=="breadcrumbs") | .data.values[] | select(.category=="pino") | .data.gitDataRepoId`),
      not in `extra`; classify it by its message (`git-data erasure <status>`). Only the
      `removeGitDataRepo threw` arm carries no id; its known throws are pre-dial (see (d)).

      **Sentry is not a complete per-erasure record.** Sentry's default Dedupe integration drops an
      event identical to the previous one from the same process (same message, no stack), so two
      refusals with nothing between them reach Sentry once. The pino line (`log.error`, shipped to
      Better Stack) is written for every refusal and carries `gitDataRepoId` and `detail`. Count
      those lines over the window (`scripts/betterstack-query.sh … --grep git-data-bare-repo-erasure`,
      counts only) and compare with the Sentry event count; a mismatch means ids are missing from
      Sentry and must be read from Better Stack the same counts-only way.
   2. Dispatch `git-data-cutover.yml` from `main`, after the #8211 PR2 proof-half merge and its
      release deploy have concluded (`bash plugins/soleur/scripts/deploy-arm.sh find --wait
      <merge-sha>` prints `DEPLOY=success`, and `deploy-arm.sh served <merge-sha>` prints `CONTAINS`;
      waiting keeps the dry run off a host mid-redeploy).
      An existing `verdict=clear` run from `main` may be reused instead of a new dispatch when its
      head descends from the proof-half merge, that merge's deploy arm ended `DEPLOY=success`
      (`deploy-arm.sh find <full merge sha>`, then the arm run's `updatedAt`) before the run's
      `cutover` **job** started (`gh run view <id> --json jobs`), and no `web-platform-release.yml`
      deploy arm overlapped the job
      (`gh run list --workflow web-platform-release.yml --event workflow_run -L 40 --json databaseId,createdAt,updatedAt,status`
      against the job's `startedAt`/`completedAt`; a queued or in-progress deploy arm counts as
      overlapping). Only the deploy arm (`workflow_run`) redeploys the host; the push arm only
      builds, so it cannot move the host under the job. The wait is about when the job ran, not when it was dispatched (CTO ruling
      2026-09-28; first used by #5914 issuecomment-5865758722). The reuse holds only while
      `GIT_DATA_STORE_ENABLED` has never been on, which (c) re-reads. No per-id erasure
      trigger exists today, and none is needed before the first flag flip: the store cannot hold a
      repository while the flag has never been on.

      The job waits on the `web-platform-infra-apply` environment approval, which hands it
      `DOPPLER_TOKEN_PRD` and the git-data root key. The operator's approval is the single human input.
      An agent may approve only with the operator's explicit consent in the session for this run,
      and only after checking the run is the one it dispatched:
      `gh run view <id> --json path,event,headBranch,headSha,actor` must read
      `.github/workflows/git-data-cutover.yml`, `workflow_dispatch`, `main`, the merge SHA and the
      session's own actor; then read the environment id with
      `gh api repos/jikig-ai/soleur/actions/runs/<id>/pending_deployments` and approve with
      `gh api -X POST repos/jikig-ai/soleur/actions/runs/<id>/pending_deployments -F 'environment_ids[]=<env-id>' -f state=approved -f comment=<why>`.
      A run still unapproved at the end of the session is cancelled (`gh run cancel <id>`), because
      it holds the `git-data-state` group.

      This headless form is for the `cutover` job's modes only. It is never valid for any wipe mode
      (`wipe_check`, `wipe`, `wipe_finish`): see [The wipe](#the-wipe-dl-2-10138--6897).

      **Only a run ending `verdict=clear` discharges the collected ids**, and only with all four of
      these recorded:
      - **(a) The served LUKS store.** The run's `clear`, from a run on `main`: `gh run view <id>
        --json headBranch,headSha,event,conclusion` reads `main`, `workflow_dispatch`, `success`, and
        `git merge-base --is-ancestor <headSha> origin/main` succeeds. The annotations
        (`gh api repos/jikig-ai/soleur/check-runs/<job-id>/annotations --jq '.[] | select(.annotation_level=="notice") | .message'`)
        read the nine notice lines; the flag precheck's `TOFU_ARM present` warning is expected
        until step 6, and the `flag=` precheck line appears only in `gh run view <id> --log`.
        (Since PR #9096 a dispatch from `main` reads `TOFU_ARM absent`; a `present` warning there
        is a finding.)
        `probe=store-empty verdict=ok` means no entry under `repositories/` on the served store when
        the run was made, except `.*.init.lock` dotfiles and `lost+found`.
      - **(b) The retained plaintext volume.** Read the **current** instance's `boot_complete` line
        from Better Stack. It must read all three of `plaintext_volume=present`,
        `plaintext_empty=yes` and `served_repos=0`. `plaintext_empty=yes` alone is not this
        evidence: the bootstrap also emits it with `plaintext_volume=absent` when no plaintext
        volume id was rendered, and then it read nothing. `present` means the bootstrap was given
        the id Terraform renders from `hcloud_volume.git_data` and counted that volume through a
        read-only snapshot. Both counts skip `.*.init.lock` and `lost+found`, so (b) says nothing
        about lock files; (d) covers those. git-data ships to its own Better Stack source, so the
        read names that table; the anchor is the replace run's own `boot-trail anchor` line:

        ```bash
        A=$(gh run view <replace-run-id> --log | sed -nE 's/.*boot-trail anchor: ([0-9]+) .*/\1/p' | head -1)
        doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh \
          --table t520508_soleur_git_data_prd_logs --table-s3 t520508_soleur_git_data_prd_s3 \
          "SELECT dt, raw FROM (SELECT dt, raw FROM remote(\$BS_TABLE) UNION ALL SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1) WHERE dt > fromUnixTimestamp($A) AND JSONExtractString(raw,'stage') = 'boot_complete' AND JSONExtractString(raw,'host_name') = 'soleur-git-data' ORDER BY dt DESC LIMIT 1 FORMAT JSONEachRow" \
          | jq -r '.raw | fromjson | "plaintext_volume=\(.plaintext_volume) plaintext_empty=\(.plaintext_empty) served_repos=\(.served_repos)"'
        ```

        Record it with the replace run that produced the instance (36118115758 unless a later one
        ran), and show that no host was created since: the server's `created` time
        (`doppler run -p soleur -c prd_terraform -- sh -c 'curl --disable --noproxy "*" -sS -H "Authorization: Bearer $HCLOUD_TOKEN" https://api.hetzner.cloud/v1/servers?name=soleur-git-data' | jq -r '.servers[0].created'`)
        falls inside that replace run, and no later `apply-web-platform-infra.yml` dispatch ran a
        `git_data_host_replace` or `git_data_host_create` job to `success`
        (`gh run list --workflow apply-web-platform-infra.yml --event workflow_dispatch --created '>=<replace start>' --json databaseId`,
        then per run `gh run view <id> --json jobs --jq '.jobs[] | select(.name | test("git_data_host_(replace|create)")) | "\(.name) \(.conclusion)"'`).
        The replace run's own poll step already failed the run unless `plaintext_empty=yes`, so a
        `success` there is a second, weaker source. The marker alone is not this evidence: a
        same-instance bootstrap re-run that FATALs before it removes the marker can leave an older
        one in place. The volume has not been mounted by the render since (ADR-239 D2).
      - **(c) The flag was never on, since before either volume existed.** Record the run's flag
        precheck line, then extend "Two reads to record", read 2: page `doppler configs logs` for
        `GIT_DATA_STORE_ENABLED` back past the `created` time of the **older** of
        `hcloud_volume.git_data` and `hcloud_volume.git_data_luks` (read both with the token above:
        `…/v1/volumes?name=soleur-git-data-store` and `…/v1/volumes?name=soleur-git-data-luks-store`,
        `.volumes[0].created`, GET only). The web containers load `--project soleur --config prd`
        only (`ci-deploy.sh`), so `prd` is the config to page; record that. Read the logs after the
        proof run completes. This read is required: the counts see entries, not freed blocks, so a
        repository written and then deleted would be invisible to them, and only the flag's history
        since the volumes were created excludes one.
      - **(d) No lock file for the collected ids.** Once its guards pass, `git-data-remove.sh`
        opens `REPO_ROOT/.<workspace_id>.init.lock` and never removes it. Neither the proof nor the
        bootstrap count sees it, because both skip `.*.init.lock`. The file is 0 bytes, but its name
        is the user's id, so it is personal data on the store. That describes the pre-#9226 wrapper; since
        #9226 the wrapper opens one shared `.init.lock`, which carries no id, and the host was replaced onto
        that payload on 2026-10-08 (per the workflow run and its head commit, not read from the host; ADR-239, amendment 2026-10-09). Files written before then still count
        here. Classify every
        `op:git-data-bare-repo-erasure` event in the window, per id, by its `erasure_outcome` tag
        and `detail`:
        - **host not reached:** `unreachable`, `unauthorized`, `host_key_mismatch`, `unconfigured`
          (including `ssh_client_absent:` since PR #9096), `threw` (since PR #9096 the
          `removeGitDataRepo threw` arm is tagged; its known throws are pre-dial), and events with
          no `erasure_outcome` tag (that arm before PR #9096) — **except** an `unreachable` whose
          `detail` shows the ssh was killed by its 30-second timeout, which may have connected and
          belongs in "lock may exist";
        - **refused before the lock:** `refused`, with a `detail` naming a guard the wrapper runs
          before it opens the lock: missing or unsafe `workspace_id` (empty, dot path, slash, unsafe
          characters), `mountpoint`/`findmnt` unavailable, store not mounted, not served by the
          mapper, store not verified, frozen, repo root not present, repo root not on the store,
          path escapes the repo root, lock path is a symlink;
        - **lock may exist:** any other `refused` detail (for example `could not acquire init lock`
          or `rm -rf failed`), and any detail you do not recognise.

        An id is discharged only if **every** one of its events is in the first two classes. Any
        id with a "lock may exist" event is not discharged here; it follows "If an item cannot be
        read" below. Lock files left by erasures that completed are not this step's to discharge;
        they are tracked in #9066.

      **If an item cannot be read, or an id is in (d)'s "lock may exist" class.** Nothing is
      discharged for the ids it affects; they stay pending. The same day:
      1. Post the record on #5914 using the template, with `outcome:` reading
         `NOT DISCHARGED — <item>: <what was read, and the error or the oldest date reached>`.
         Counts only, no ids.
      2. Open an issue labelled `clo-attestation`, titled
         `git-data Art. 17 discharge blocked (#5914): <item> — earliest Art. 12(3) deadline <date>`.
         Link the record and route it through `soleur:go`. The CLO rules on it and writes the ruling
         to `knowledge-base/legal/audits/`; the operator does not sign it off.
      3. Retry by reads only: (a) by the 5.3 rule; (b), (c) and (d) by re-reading the same source.
         Nothing in this step replaces a read with a write. A host replace to produce a new
         `boot_complete` needs its own authorization and is the CTO's decision.
      4. The CLO rules no later than 7 days before the earliest Art. 12(3) deadline among the
         affected ids. The ruling either discharges on the evidence that was read, with the gap
         stated in a new #5914 record, or extends the deadline under Art. 12(3) by two further
         months. An extension requires telling each affected data subject, with reasons, before
         the first month ends. Their accounts are deleted, so the ruling must name the channel
         that will be used.

      Record on #5914, using this template:

      ```text
      git-data store Art. 17 discharge (#5914, host-key step 5)
      proof run: <run id>  dispatched: <UTC>  head SHA: <sha>  (headBranch main, event workflow_dispatch)
        [reuse: <why an existing run qualifies under the 5.2 reuse rule>]
      notices (9): <the notice-level annotations, each cited by the ##[group]Run step that printed it>
      (a) counted: every entry under repositories/ except .*.init.lock and lost+found
      (b) instance: replace run <id>  boot_complete: <line, showing plaintext_volume=present plaintext_empty=yes served_repos=0>
          server created <UTC>; no replace or create run between that replace and the proof: <gh run list reference>
      (c) flag precheck line: <line>   oldest Doppler log entry reached: <date> (configs: prd)
          volumes created: git_data <UTC>, git_data_luks <UTC>
      Sentry sweep: 2026-09-22T12:07:01Z (the PR #8511 merge) to <time of this record>,
        op:git-data-bare-repo-erasure, not filtered on erasure_outcome, pagination read to the end:
        <n> distinct repository ids in <e> events, Sentry issues <issue ids>
        (the ids are kept only in Sentry extra.gitDataRepoId and are not reproduced here)
        also swept by message text: <the queries>: <n> issues each
        controls: <token/host>, <tag syntax>, <free text>; Better Stack erasure lines: <n> (vs <e> Sentry events)
      (d) per id: <h> host not reached, <r> refused before the lock, <m> lock may exist
      outcome: git-data store (op=git-data-bare-repo-erasure): no repository held for the <n-m> discharged ids
        (no entry under repositories/ on the served store at the proof or on either volume at boot, with
        lock dotfiles and lost+found not counted); nothing to erase
      not discharged: <m> ids, routed to <clo-attestation issue #> | none
      not covered: .<id>.init.lock files left on the served store and on the retained plaintext volume by
        erasures that passed the wrapper's guards, including completed ones (#9066); the user's
        copy in web-1 /workspaces (a separate operation)
        retained-volume limb: ends when the volume is destroyed (DL-2 wipe, #6897), never mounted to purge
        in place; served-store limb: removed only by the freeze-window purge, which has not run; gc cursor
        (.gc-cursor, may still hold the last repo's name, which can be the erased workspace's id, until a gc run
        completes another repo): not covered by either; dates and slip rule: ADR-239,
        amendment 2026-10-09
      earliest request: <date>  Art. 12(3) deadline: <date>
      ```

      Write "no repository held; nothing to erase", never "erased" and never "no data held". The
      user's copy in web-1's `/workspaces` is erased by a separate operation, and this record must
      not read as covering it. It does not cover lock files left by completed erasures (#9066)
      and says nothing about encryption at rest (#8634).

      **Requests after the window.** The window ends when the #5914 record is written. This record
      discharges nothing after that. The proof does not answer a later request: it reads the store
      as root at one moment and does not see how `git-data-remove.sh` runs for the git user. Each
      later request is answered by its own outcome. Only `erased` closes it; account deletion
      reports `erased` by emitting no `op:git-data-bare-repo-erasure` event, and the lock file it
      leaves falls under #9066. Every event after the record is a pending erasure: any
      `erasure_outcome` (`refused`, `unreachable`, `unauthorized`, `unconfigured`,
      `host_key_mismatch`) and the `removeGitDataRepo threw` arm. Follow its verdict-map row. Then,
      while `GIT_DATA_STORE_ENABLED` has never been on, discharge it by running 5.2 again: a fresh
      proof, fresh reads of (b) to (d), and a new record. After the first flip, emptiness is no
      longer evidence, so the flip must not happen until the per-id re-erasure path is live and paging (built in #8211: the ledger and `cron-git-data-erasure-redrive`; its paging rules and monitor routing are #10914; the rehearsal flip is excepted, see the rehearsal run sheet's Art. 17 rule).
   3. Any verdict other than `clear` follows its verdict-map row; only `clear` discharges. After
      the row's remedy, re-dispatch **once**. A repeat of the same verdict opens an incident
      instead of a loop, and step 5 resumes with one re-dispatch after the incident closes. If the
      Art. 12(3) deadline is at risk, escalate to the CLO. A `store_not_empty` read stops here and
      follows "Store not empty": erasing those repositories is the incident's decision.
6. **The #5914 follow-up PR.** It deletes the app's unpinned fallback arm (`TOFU_FALLBACK_OPTS` and the
   `null`-pin path), removes `git-auth.ts` from the no-TOFU guard's allow-list
   (`tests/scripts/test-no-tofu-ssh.sh`), and closes #5914. Gate it on the positive step-3 startup line
   (`git_data_pin=present` on the current deploy), not on the absence of Sentry events. It must merge
   before any `GIT_DATA_STORE_ENABLED` flip.
   **Done:** PR #9096. After it, an absent or malformed pin refuses every git-data dial whatever the
   flag says (an erasure returns `unconfigured` `pin_absent:`), and an armed container booting
   without a pin emits `op=pin_absent_at_startup` (ADR-237, Addendum PR #9096). A step-5 record
   whose `outcome:` reads `NOT DISCHARGED` for some ids does not block this step, provided its
   `clo-attestation` issue is open with the earliest Art. 12(3) deadline in its title and nothing
   claims step 5 discharged everything (CLO ruling 2026-09-28): deleting the arm destroys no
   evidence and leaves the reads-only retry untouched. **Never revert PR #9096** to recover from a
   pin fault: a revert restores the unpinned arm AND its Guard 1 allow-list entry, so CI stays
   green. Republish the pin instead (see the pin-fault row).

Step 3 is **not** ADR-220 D6's fresh replace before the first flip. That replace is still
required (and, after the rehearsal flip, is no longer possible: see the rehearsal section, "D6 and the real flip"); step 3 now also rotates the host key and redeploys the app automatically.

### Deploy-day go/no-go (step 3)

- **GO** requires both:
  - Better Stack shows `git_data_pin=present fp=SHA256:X`, where X is the fingerprint the **source**
    apply run (the replace or birth) printed. The redeploy never reads Terraform state, so it cannot
    print X itself. Read X from that run's log (the same line is in its job summary):

    ```bash
    gh run view <apply-run-id> --log | grep 'git-data host key fingerprint'
    ```

    Then read the startup line. It is logged at warn level because only lines at warn or above reach
    Better Stack. The redeploy can wait up to 75 minutes for its release, so a fixed `30m` window can
    miss the line: start the window at the apply run's start (UTC), and read the newest line after
    the redeploy run's deploy finished:

    ```bash
    doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh \
      --since 'YYYY-MM-DD HH:MM:SS' --grep git_data_pin=
    ```

  - Zero Sentry events tagged `erasure_outcome` between the replace dispatch and that line. The query
    must print nothing; read any issue it lists in full with `scripts/sentry-issue.sh`:

    ```bash
    SENTRY_ISSUE_RO_TOKEN=$(doppler secrets get SENTRY_ISSUE_RO_TOKEN -p soleur -c prd --plain)
    curl -fsS -H "Authorization: Bearer ${SENTRY_ISSUE_RO_TOKEN}" \
      'https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/issues/?query=feature%3Aaccount-delete%20op%3Agit-data-bare-repo-erasure%20has%3Aerasure_outcome&start=<dispatch ISO>&end=<now ISO>' \
      | jq -r '.[] | [.id, .count, .title] | @tsv'
    doppler run -p soleur -c prd -- scripts/sentry-issue.sh --latest-event <issue-id>
    ```

    If there are any, collect the repository ids with the sweep query under "Store not empty" (step
    3) and discharge them in post-merge step 5.
- `git_data_pin=absent` or `git_data_pin=invalid` on the new deploy is **NO-GO**: the same-version
  redeploy did not load the pin. Since #8211 PR2 the loader is the inline `pin_load` step (or the
  standalone lever `git-data-cutover.yml` `mode=redeploy`, which runs the same track.sh without
  touching the flag or the host). Re-run the pin load by dispatching
  `gh workflow run git-data-cutover.yml --ref main -f mode=redeploy -f confirm=REDEPLOY-GIT-DATA`, then read
  again.
- **The first rotation cannot produce `host_key_mismatch`.** Until the redeploy, the app has no pin
  and stays on its fallback arm against the new host. Pin lag matters only from the second rotation
  on, and once the store flag is on it stalls replication pushes and fetches as well as erasures.
  **Since PR #9096 (#5914):** there is no fallback arm. A container without a pin refuses
  (`unconfigured` `pin_absent:`) and emits `op=pin_absent_at_startup`; a rotation's stale-pin window
  is unchanged (`host_key_mismatch` until the apply job's `pin_load` step loads the new pin).
- **A full revert of PR #8511 is never the rollback.** It would restore trust-on-first-use on every
  path. Every fix goes forward.

### Between merge and step 3

- **A dry run refuses at the precheck** with `verdict=git_data_host_key_unavailable reason=absent`
  (exit 5): no pin is published yet. That is expected. Run step 3; do not work around it.
- **Expected drift.** `scheduled-terraform-drift` shows a pending **replace of `hcloud_server.git_data`**
  (its `user_data` now carries the host key) plus creates of `tls_private_key.git_data_host_ssh` and
  `doppler_secret.git_data_ssh_host_key`, until step 3 applies them. Neither address is on any per-PR
  `-target` list, so no routine apply publishes a pin the live host does not carry.
- **Drift is red for this whole window, including the rung-2 gap.** While these three addresses are
  pending, a red drift verdict says nothing about anything else. Read other drift from the plan diff:
  any address other than these three is real drift. Step 3 is the deadline for this blind spot, so
  do not let the window run on.
- **The app logs `git_data_pin=absent`** at every start, and Sentry receives one
  `feature=git_data_host_key_pin op=pin_absent_store_disabled` event per process. Expected until step 3.
  Historical since step 3 (2026-09-25): PR #9096 deleted that event; an armed container without a pin
  now emits `op=pin_absent_at_startup` instead, and every erasure refuses.

### Operator-local applies enforce `host_key`

Every Terraform `connection` block that dials web-1 now sets `host_key = local.web_1_ssh_host_key`, so
an operator-local apply verifies web-1 exactly as CI does. A local apply must also export
`TF_VAR_terraform_version` equal to the workflows' `TERRAFORM_VERSION` (currently `1.10.5`), or it
re-triggers `terraform_data.web_1_host_key_probe`. If an operator-local apply fails at a
provisioner with a host-key error, the committed pin is wrong or web-1 was re-keyed: follow the H4
triage below. Do not edit the pin file to whatever the laptop sees; a re-capture follows the web-1
re-capture section.

### The rung-2 emergency-replace gap

PR #8511 changed the hash-bound git-data payload, so the rung-2 interlock refuses **every** git-data
birth and replace — an emergency one included — from its merge until the step-2 evidence PR lands.
ADR-237 records this as an accepted gap. Keep the window short: schedule the rehearsal right after
merge.

- **The break-glass path inside the gap** is the operator-local apply under the
  `OPERATOR_APPLIED_EXCLUSIONS` contract (ADR-096), with its own explicit authorization. Give it the
  same `-replace` and `-target` set as the gated replace job, so the host key rotates and the secret
  publishes with the host, and export `TF_VAR_terraform_version` as above. An operator-local apply
  runs no `pin_load` step (that arm lives inside the apply job): load the pin afterwards with
  `gh workflow run git-data-cutover.yml --ref main -f mode=redeploy -f confirm=REDEPLOY-GIT-DATA`. Read X from the published pin
  (`doppler secrets get GIT_DATA_SSH_HOST_KEY -p soleur -c prd --plain | ssh-keygen -lf -`), then read
  the startup line as in the go/no-go.
- **The known-good-tag route** under "Break-glass for the rung-2 interlock" is not a substitute. Inside
  the gap the only candidate tag predates PR #8511 (PR #8511 deleted the evidence file, so find it
  with `git log -1 --diff-filter=AM --format=%H -- apps/web-platform/infra/git-data-rung2-boot-evidence.env`;
  a plain `git log -1` returns the deletion): it boots a host with sshd's self-generated keys and
  publishes no pin, so it restores the pre-#8511 state (the app on its fallback arm, dry runs refusing
  `reason=absent`). Once a pin is published, a replace from such a tag leaves the pin not matching the
  host, and every pinned consumer fails `host_key_mismatch reason=changed`. Never use a pre-#8511 tag
  after step 3.

## The LUKS-serving render (PR1 of #8211)

PR #8564 makes the git-data render serve `/mnt/git-data` from the LUKS mapper `/dev/mapper/git-data`
at boot. There is no plaintext/LUKS toggle, no runtime repoint, and no separate cutover run that
moves the device. Why, what it costs, and which gaps are accepted: **ADR-239**. This section is only
what to do.

**The serving change is the ADR-237 step-3 replace.** It is the same `git-data-host-replace` that
publishes the host-key pin — PR #8564 adds no second replace. It runs while `GIT_DATA_STORE_ENABLED`
is off and the store holds no repository, and the fresh host comes up on the mapper.

**The #8511 rung-2 re-rehearsal is held until PR #8564 merges.** PR #8564 changes the hash-bound
payload, so it voids any evidence rehearsed for #8511 alone. Rehearsing #8511 first would buy a
rehearsal that PR #8564's merge immediately invalidates. The hold is posted on #5914; it replaces
"dispatch the rehearsal right after merge" in host-key post-merge step 2. One rehearsal on `main`,
after PR #8564 merges, covers both payloads and serves both ADR-237 post-merge step 2 and PR
#8564's own gate.

The rehearsal must read, in `boot_complete`:

```text
luks_mounted=yes fence_on_mapper=yes erasure_probe=yes plaintext_empty=yes
```

and its reboot arm must read `luks_reopen_ok action=reopened target=/mnt/git-data`. Any other
`target`, or any terminal boolean reading `no`, is a FAIL: see
[the rehearsal runbook](git-data-rung2-rehearsal.md#the-pr-8564-payload-what-the-rehearsal-must-read).

### Two reads to record before dispatching step 3

Both are linked from the replace run's summary. Neither touches a host.

1. **The flag is not `true`.** Dispatch `git-data-cutover.yml` from `main`. Before the replace it
   refuses at the precheck with:

   ```text
   verdict=git_data_host_key_unavailable reason=absent
   ```

   That line is the proof. `git-data-flag-precheck.sh` reads `GIT_DATA_STORE_ENABLED` and refuses
   `flag_already_true` **before** it reads the pin, so reaching the pin refusal means the flag was
   not `true`.

2. **The flag has never been `true`, for the CLO record.** Page back through the config log until
   the oldest entry predates the host's birth (2026-09-14):

   ```bash
   doppler configs logs -p soleur -c prd --page 1 --number 100
   doppler configs logs get <log-id> -p soleur -c prd
   ```

   Open any entry naming `GIT_DATA_STORE_ENABLED`. Record the oldest date the paging reached, so
   the record says how far back the evidence goes rather than implying it is unbounded.

### Boot order on the replace: what is already published when the poll reds

Measured against `apply-web-platform-infra.yml` and `git-data.tf`, not asserted from the plan:

- In job `git_data_host_replace`, the step `Terraform apply (git-data-host -replace)` (id `apply`)
  runs **before** the step `Poll for the git-data boot-completion signal (replace)` (id `poll`).
  `doppler_secret.git_data_ssh_host_key` carries `depends_on = [hcloud_server.git_data]` and is
  written by that apply. **So a red boot poll leaves the new pin already published to `prd`.**
- Since #8211 PR2 the pin-load is the job's own `pin_load` step, gated on the poll's `success`:
  a red boot poll skips it. The fleet then trusts the OLD pin until a redeploy — every web host's
  git fetch/push fails `host_key_mismatch`. This is exactly the failure the follower's
  `pin_published` email used to page on; now the apply run goes red with `pin_load` skipped and the
  published pin pending.
- Recovery is the standalone lever (it re-runs track.sh without touching the flag or the host):

  ```bash
  gh workflow run git-data-cutover.yml --ref main -f mode=redeploy -f confirm=REDEPLOY-GIT-DATA
  ```

### If the fresh host fails a boot check after step 3

> Replace, rotate and create gating: if the git-data host itself is lost, the replace, rotate and create remedies named here refuse (the plaintext-id interlock) until `git_data_volume_id` is blanked in `git-data.tf`, and the rung-2 evidence must be fresh (it holds first, even under `plan_only`); see "If the git-data host is lost (until #11194)" and its Superseded banner in the section "Plaintext-volume destroy (Option B, #8211 / #6897)", and the banner of `git-data-birth.md`.

Applies to `plaintext_unverified`, `plaintext_residue`, `served_store_unverified` (superseding pre-cutover `luks_residue`), `fence_on_mapper=no` and
`erasure_probe=no`.

**Start with a read, never with another replace.** A second replace re-runs the same render against
the same volumes and reproduces the same FATAL, while destroying the host whose boot events are the
evidence.

1. Read the host's boot events. Better Stack carries `stage:bootstrap` with the FATAL reason;
   Sentry carries the same event through the `git_data_boot_fatal` rule:

   ```bash
   doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh \
     --since '<replace dispatch, UTC>' --grep 'FATAL'
   ```

2. Count the Art. 17 refusals opened by the window. No marker was written, so every Delete Account
   since the replace was **refused** — the deletion itself completed and nothing was left behind,
   because the store is empty, but each refusal is an Art. 17 event. Sweep the repository ids with
   the query under [Store not empty](#store-not-empty-store_not_empty) (step 3), widening its period
   to the replace dispatch, reading `extra.gitDataRepoId`, counts only, plus host-key step 5.1's
   message-text sweep for any part of the window before PR #9096.
   > **Superseded 2026-12-02 (#13173), as to "nothing was left behind, because the store is empty":** the store has held repositories since 2026-11-05T14:28:35Z, so a refused erasure leaves the repository in the store until the re-drive; record each such residue under the Art. 17 sweep and re-drive the erasure (ADR-239, Amendment 2026-12-02).
3. **The fix is forward: PR, then rehearsal, then the evidence PR, then the replace.** That is hours
   to days. There is no shortcut, and the decision to hold or proceed is the operator's.
4. **There is no revert to a pre-PR1 tag.** Any tag without PR #8564 must also postdate PR #8511
   (see "The rung-2 emergency-replace gap"), and no rung-2 evidence exists for #8511's template
   alone — so such a tag cannot be birthed or replaced either. A pre-#8511 tag is worse still: it
   publishes no pin, and after step 3 every pinned consumer then fails `host_key_mismatch
   reason=changed`.
5. After the forward fix lands and a green replace reports `boot_complete` with every terminal
   boolean `yes`, **re-drive each swept id** and record each one on the Art. 17 record, so the
   register shows a discharge and not only a refusal.

`plaintext_residue` is the one branch that is not forward-only: the plaintext volume holds something,
it is retained and was only ever mounted read-only, so nothing has been lost. Stop, escalate to the
CLO, bump **#8571** (copy mode), and block the wipe until that decision is taken. Do not wipe either
volume — the contents are the evidence.

### 2026-09-24: the step-3 replace FATALed on a dirty journal (#5274)

Recorded, not edited into the steps above. Run 35979304442 applied cleanly and published the new pin
(`SHA256:WRk5AW6j9IHNpE9KJ3FpVZbDp4I9HerMD84LGP0uB48`); the fresh host FATALed at 09:09:30Z with
`reason=journal … has needs_recovery set` — ADR-239's accepted dirty-journal gap, because the
predecessor was destroyed while the plaintext volume was mounted read-write. Nothing was written.
The Art. 17 sweep over 09:07Z-09:32Z found no `erasure_outcome` issue. The forward fix reads the
volume through a dm snapshot and makes the rung-2 rehearsal reproduce a dirty journal (ADR-239
amendment 2026-09-24).

**The sequence, each dispatch stopping for the operator's explicit per-command go-ahead**
(`hr-menu-option-ack-not-prod-write-auth` — a menu acknowledgement is not write authority):

| # | Dispatch | Precondition | Clean means |
|---|---|---|---|
| G1 | `git-data-rung2-rehearsal.yml` `dry_run=false` (paid) | the fix PR merged | the run concludes `success`, and its evidence lands through an evidence-only PR |
| G2 | `apply-web-platform-infra.yml` `apply_target=git-data-host-replace plan_only=true` | the evidence PR merged **and** `gh issue view 8710 --json state,closedByPullRequestsReferences` shows #8710 closed by a merged PR (otherwise this rehearsal fires a production redeploy again) | the job's destroy-guard (`git_data_host_replace_gate`, `tests/scripts/lib/git-data-host-replace-gate.sh` — the single source for which addresses a replace may touch; neither volume is among them) admits the plan and the run concludes `success`, and no pin-load ran: the run's `pin_load` step is `skipped` (`gh run view <G2 run id> --json jobs --jq '.jobs[] | .steps[] | select(.id == "pin_load") | .conclusion'` — plan-only runs never reach it, and since #8211 PR2 the step is inline: no follower workflow exists to observe). For reference, run 35979304442 planned `6 to add, 1 to change, 4 to destroy` because `tls_private_key.git_data_host_ssh` and `doppler_secret.git_data_ssh_host_key` were not yet in state; with both in state the counts differ, so compare against the gate, never against that line. (Check amended 2026-09-30 by #8211 PR2: the follower is retired — the pin load is the job's own `pin_load` step.) |
| G3 | the same, real (one attempt) | G2 read clean | GO, below |
| G4 | `git-data-cutover.yml` strict dry run | G3's `boot_complete` | `role=git-data-auth verdict=ok` |

Between G1 and the evidence PR, hold every merge that touches a file the evidence hash binds: each
voids the hash and costs another paid G1 (cap: 2 per payload hash). The set is derived, not listed
— `git_data_rung2_bound_files` in `tests/scripts/lib/git-data-birth-readiness-gate.sh` prints it
(17 files on 2026-09-24: `cloud-init-git-data.yml`, the three `modules/git-data-userdata/*.tf`, and
the 13 `file()`-bound payloads, among them `git-data-bootstrap.sh`, the `git-data-gc*`,
`git-data-luks-reopen*` units and scripts, and `git-data-{provision,remove,transport-wrapper,pre-receive-placeholder}.sh`).

**Downtime.** G3 destroys the serving host: git-data serves nothing from the destroy until the new
host's `boot_complete`, and the pin redeploy that follows redeploys the web platform to load the new
fingerprint. Dispatch G3 in a low-traffic window.

**GO for G3 means all three:** Better Stack shows `git_data_pin=present fp=<G3's fingerprint>` from
a pin redeploy caused by **that** replace run (not 35979135707, which the `plan_only` rehearsal
triggered — #8710 — and not 35980551109); zero Sentry `erasure_outcome` events in the window; and G4
reads `role=git-data-auth verdict=ok`. The replace boot must also emit `boot_complete` with
`plaintext_journal=dirty plaintext_empty=yes fence_on_mapper=yes erasure_probe=yes`. A production
`plaintext_journal=clean` is **NO-GO and an incident**: the volume was measured dirty on 2026-09-24,
so a clean journal means something replayed it — a write to the retained volume.

**G3 is capped at one attempt.** A failed G3 leaves the Doppler pin naming a host that serves nothing
(harmless: nothing can use git-data until a boot writes the marker, and the next replace re-pins).
Recovery is a read first, never a second replace.

**Art. 12(3).** Sweep the refused erasures from Sentry over the window **from the start of run
35979304442** (refusals began when the predecessor was destroyed, not at the 09:09:30Z FATAL) to the
G3 marker, querying `op:git-data-bare-repo-erasure` (pre-FATAL refusals may have surfaced through the
`removeGitDataRepo threw` path rather than `erasure_outcome`), and re-drive each id by
**2026-10-24**. Record the count and the Sentry issue ids on #5914, never the ids themselves (host-key step 5.1). If G3 has not reached GO well before then,
escalate to the CLO rather than rushing G3.

### 2026-10-13: the real rotate's first boot lost the volume-attachment race (#10138)

Recorded, not edited into the steps above. `git-data-host-rotate` run 38384137515 applied (7 added,
3 changed, 7 destroyed; measured, apply log, 2026-10-13), and the fresh host's bootstrap then died at
10:37:11Z with `FATAL: plaintext_unverified reason=source — /dev/disk/by-id/scsi-0HC_Volume_106867358
does not resolve to a block device`; the boot poll ended `VERDICT=silent` after its 20 reads
(measured, same log). The attachment timings, and why they overstate guest-side latency, are in
ADR-239's 2026-10-13 amendment; they are not repeated here.

**State left behind.**

- Server 170081857 and LUKS volume 107125716 were created (measured, apply log, 2026-10-13; a
  snapshot, not a current-state read). The old server and old LUKS volume were destroyed (same).
- The rotate's own precondition read `served_repos=0` before it destroyed anything (measured, its
  step log, 2026-10-13). Nothing was read from 170081857 or volume 107125716.
- That 107125716 holds no user repository is **inferred** (the bootstrap exits before any repository
  is created and the store flag is off), 2026-10-13. Whether the rotate's `served_repos=0`
  precondition can read a host that never emitted `boot_complete` is **unverified**: check that
  before the rotate, because it either wedges (see step 4) or reads 0 without having measured.
- The d6 gate reads `d6_last_rotate_failed 38384137515` (measured, the gate's own scan, 2026-10-13);
  only a newer successful rotate carrying the `Rotate completed (d6 marker)` supersedes it.
- No claim is made about the previous key's escrow, passphrase recovery or reopening.

**The fix** (PR #10210): the bootstrap waits 300 s (a lower bound on real time) at the plaintext link and the `luks_open`
heredoc's device wait is 300 counted passes (ADR-239 amendment). After the bound the same named
FATAL fires and the plaintext-empty verification is never skipped. The poll starts after
`terraform apply` returns and apply blocks on both attachments, so a waiting boot adds only its
post-attach tail (up to 56 s in rehearsal 38356246710, measured 2026-10-13 on a boot that did not wait;
that a waiting boot costs no more is inferred from the sequencing).

**Recovery order (forward only; each dispatch needs an explicit go-ahead that names the command).**
A new server is unavoidable: `user_data` is ForceNew and runcmd is once-per-instance, so no existing
path re-runs first boot on 170081857.

1. Merge the fix PR. Editing `git-data-bootstrap.sh` and `cloud-init-git-data.yml` moves the rung-2
   payload hash, so the rotate's interlock refuses until new evidence exists.
2. Rehearsal: `gh workflow run git-data-rung2-rehearsal.yml --ref main -f confirm=REHEARSE-GIT-DATA
   -f dry_run=false` (paid; it now delays both attachments on purpose, see the rehearsal runbook).
3. The evidence-only PR (see that runbook's "After a PASS"); its description states the delay the
   run actually applied, read from the run log. Hold every merge that touches a bound file until it
   lands.
4. If the sibling gate PR for the rotate precondition (#10207) merged as drafted, its
   `stale_boot_complete` refusal needs a `boot_complete` newer than the server's creation, and
   170081857 never emitted one (inferred, 2026-10-13: its bootstrap died at the FATAL before the
   emit, and nothing was read from the host): run a plain replace first
   (`apply_target=git-data-host-replace`, `plan_only=true` before the real one). Otherwise go to 5,
   but only once the rotate's `served_repos` read for 170081857 is confirmed to be a measurement and
   not a default (see "State left behind"): until then run step 4 anyway.
5. The rotate: `apply_target=git-data-host-rotate -f confirm=ROTATE-GIT-DATA`, `plan_only=true`
   first, then the real run. It destroys LUKS volume 107125716 and re-mints the passphrase again.

A plain replace outside step 4 buys no gate benefit. The schedule coupling is tracked on #10138: if
this sequence slips past about 2026-11-05, tell the CLO.

## The wipe (DL-2, #10138 / #6897)

> **Superseded 2026-10-27 (#11195), as to "retires the plaintext rollback volume" and every `wipe_check`, `wipe`, `wipe_finish` and `snapshot_clear` dispatch described in this section:** the volume was deleted by a Terraform destroy on 2026-10-27 and is gone (see "Plaintext-volume destroy"). Do not dispatch these modes against volume 106867358; the section is kept as the record of the reasoning and for the verdict words the Verdict map still uses.

The `wipe` job of `git-data-cutover.yml` retires the plaintext rollback volume (Terraform `hcloud_volume.git_data`, the Hetzner volume named `soleur-git-data-store`) by detaching it and deleting it at the provider API. It has four modes (`wipe_check`, `wipe`, `wipe_finish`, `snapshot_clear`; the table under "The modes" gives their confirm tokens), every one behind the `web-platform-infra-apply` environment, and every one names the volume by its id (`volume_id`). The `cutover` job is skipped for all four.

**What a run can claim.** The only claim any wipe run, step summary, notification, record or this section makes about the end state is that the DEVICE was deleted at the provider API: the DELETE returned 204, the read-back read 404 by id and an empty list by name, and the LUKS volume was still attached to the git-data server. A `wipe_finish` that finds the volume already absent made no delete call and claims less: the volume is absent at the provider API at its read-back, and the delete outcome is in the origin run (its summary says so and names the origin run). Nothing here states that the volume was empty or held no personal data; the host verb reports only pre-detach per-type counts and fixed words (an exit-34 refusal also carries one fixed 0/1 field and two counts [superseded 2026-10-19, from the merge of the change that adds the `hk_` group only: up to three fixed 0/1 fields and four counts, see the note below], see 'Reading the exit-34 line'), and no name read from the volume ever leaves the host. Standing line, the CLO's, which the run summary carries in its own words: this run does not address provider-side snapshot or backup retention of the volume (Art. 30 PA-36(f), not measured), the served store's lock residue, the `.gc-cursor` residue, or any copy held by someone with prior access. The record PR that follows (PR-C) states the end event in the CLO's form: device (Hetzner volume id N) deleted at T by run URL; provider API delete returned 204 and read-back was 404 (for a finish that found the volume absent: absent at the read-back, delete outcome in the origin run). It adds nothing about contents. Run logs, step summaries and notification emails are as public as #6897: they carry ids, counts and fixed verdict words only. In these words `snapshot` always means the transient host-local device-mapper snapshot that the pre-detach read takes (RAM copy-on-write, removed before the run continues), never a provider-side snapshot or backup.

> **Superseded 2026-10-19, as to "an exit-34 refusal also carries one fixed 0/1 field and two counts" above, from the merge of the change that adds the `hk_` fields only:** from that merge, and only when `has_hooks_d=1`, the refusal can also carry four more fixed fields: two counts (`hk_entries`, `hk_nonfile`) and two 0/1 bits (`hk_pr_f`, `hk_pr_small`), so a line can carry up to three fixed 0/1 fields and four counts beyond the five counts. They are digits and 0/1 bits only; no name read from the volume leaves the host, and they say nothing about contents. Shape recorded, refusal stands, content unread. No run has printed them, so they are not measured; run 39136900735 carries the earlier eight-field line, which stays valid. Until that merge the sentence above is accurate as written. This note does not otherwise change the paragraph above.

**Status (2026-10-14).** The mechanism exists (PR #10294, merged 2026-10-15). No `wipe_check`, `wipe`, `wipe_finish` or `snapshot_clear` has been dispatched (newest `git-data-cutover.yml` run 2026-10-08, read 2026-10-15). Anything marked UNVERIFIED below has not run against production. Update (2026-10-18, measured): two `wipe_check` runs have since been dispatched (read-only) and both refused with `wipe_boot_layout_signal_offlist`: run 39081408368, and [run 39136900735](https://github.com/jikig-ai/soleur/actions/runs/39136900735), the first to print the `has_hooks_d`, `lf_entries` and `offlist_n` fields (see 'Reading the exit-34 line'). As of the `gh run list` read on 2026-10-18, no `wipe`, `wipe_finish` or `snapshot_clear` had been dispatched; re-read the run list before relying on this. CLO addendum 2 ([#6897 comment](https://github.com/jikig-ai/soleur/issues/6897#issuecomment-6251181879)) lifted C1 for one further `wipe_check` only; run 39136900735 is that run and spent the lift. It refused at exit 34 before `lock_residue` and `store_root_repos` printed, so neither run printed either field and the closed posting list is unchanged.

> **Superseded 2026-10-22 (#6897), as to the Status paragraph above, for run 39396995702 only:** a third read-only `wipe_check`, [run 39396995702](https://github.com/jikig-ai/soleur/actions/runs/39396995702) (2026-10-20), was dispatched under CLO addendum 3 ([#6897 comment](https://github.com/jikig-ai/soleur/issues/6897#issuecomment-6287262843)) and refused at exit 34 (`wipe_boot_layout_signal_offlist`); refusal stands. This run printed the `hk_` group (see 'Reading the exit-34 line'). `lock_residue` and `store_root_repos` were not printed (exit 34 comes before the host prints them), so no run has printed either and the closed posting list stays as set by PR #10523. The lift in addendum 3 is spent. The run list read on 2026-10-22T08:22Z shows 19 `git-data-cutover.yml` runs, none non-completed, three of mode `wipe_check` and none of mode `wipe`, `wipe_finish` or `snapshot_clear`; re-read the run list before relying on this.

**Status (2026-10-19).** Draft PR #10523 (Ref #10138 and Ref #6897, read 2026-10-19) adds the four `hk_` shape fields to the exit-34 line. The fields exist from the merge of that change and not before; they alter the stderr text of the exit-34 refusal and add four fixed exit-33 refusal words (`hooks_shape_failed`, `hooks_shape_unparseable`, `hooks_pr_failed`, `hooks_pr_unparseable`) that, when a read of `hooks` fails, replace the exit-34 line, under the existing verdict word `wipe_boot_layout_signal_absent`. No run has printed any `hk_` field, so each is not measured. Shape recorded, refusal stands, content unread. The allowlist, the exit-34 code, the verdict map and every gate are unchanged by that change, and it dispatches nothing. From that merge the closed posting list under 'Other results that route to the CLO' is the twelve-field list there (CLO ruling L3, 2026-10-19); the 'closed posting list is unchanged' clause just above describes the 2026-10-18 reading.

**Who names a dispatch.** The owner names each exact command (`hr-menu-option-ack-not-prod-write-auth`) and approves the environment in the owner's own session. The headless `pending_deployments` approval form is NEVER valid for any wipe mode (`wipe`, `wipe_finish`, `wipe_check`, `snapshot_clear`), and an agent never approves its own dispatch: the platform enforces the `main` branch policy but not the separation of dispatching from approving (ADR-241, amendment of 2026-10-07).

### Before naming `mode=wipe`

> Before naming `mode=wipe`, #6897 carries (i) the link to a READY PR-C, (ii) the main-dispatched empty-id rehearsal evidence (PR-R #10296) or a recorded owner acceptance of a longer wedge, and (iii) the dispatch-to-merge bound. The workflow does not check these. An agent does not propose the command until each is verified.

Items the CLO holds before the dispatch (not before the build): sign-off on the wording of the record PR, sight of the host-local device-mapper snapshot procedure (the transient RAM copy-on-write listing on the git-data host, not a provider-side snapshot), the routing of any off-allowlist, non-empty or reboot dead-end result (below), and the Better Stack retention measurement recorded on #6897. Once those hold, the owner naming the command is the trigger; no further CLO approval is needed.

The bound in (iii) is a recorded commitment, not a limit any workflow measures: a working bound of one business day from dispatch to PR-C's merge, written on #6897 before the dispatch. A breach returns to the owner, who records on #6897 whether to extend it; once 2026-11-12 has passed it returns to the CLO (ADR-239, amendment 2026-10-12: a second slip returns to the CLO). No agent extends it.

### Preconditions the workflow enforces (W3), and the ones it does not

The precheck step runs in all four modes. In `wipe_check` it is report-only: it prints the verdict `wipe` would have refused with and exits 0. In `snapshot_clear` it runs as `FLAG_MODE=pin_only`, only to write the git-data host-key pin the bridge's `git-data-pin` input requires; it evaluates no predicate and prints no variant.

**Two variants (ADR-239 Amendment 2026-10-15; takes effect on merge of #10352).** The first line the precheck prints is `wipe_variant=flip_chained|separated|none`, chosen ONLY from two reads, the flag and the stamp, never from an input or an environment value. `flip_chained` (the flag reads `true`, OR the stamp is non-empty, valid or not) is the gate in the numbered list below, unchanged. `separated` (the flag read successfully as exactly `false` or unset, AND no stamp) needs neither a flip nor the 7-day soak; it needs, instead: the run-record scan `git_data_store_dirty_scan` returns `store_clean` (`wipe_separated_store_dirty`), a `boot_complete` row newer than the current server's creation with `served_repos=0` (W5), the typed id attached to the current server (W4), and the on-host read-only count `store_root_repos=0` of the LUKS store root (`wipe_separated_store_root_populated`). A flag value outside `true|false|unset` is `none` and refuses `wipe_precondition_flag_unreadable`; a non-empty stamp that is not a valid timestamp counts as present, so it can never reach `separated`: with the flag `true` it refuses `wipe_precondition_stamp_malformed`, and with the flag `false` the first refusal is `wipe_precondition_flag_not_true`. W7b re-asserts the variant (`wipe_precondition_variant_changed expected=<v> got=<v>`): a variant that differs from the one W3 printed is always a refusal. Do not dispatch `flip`, `proof`, `rollback` or `redeploy` between a `wipe` that detached the volume and its `wipe_finish`: `wipe_finish` re-derives the variant, and a flip run that reached the flag-write step turns the run-record scan to `store_dirty` (or changes the flag), so a detached volume would wait past the 2026-11-12 outer date with no workflow path to delete it. The numbered list below describes `flip_chained`.

1. **The flag reads exactly `true`.** Unset and `off` both refuse `wipe_precondition_flag_not_true`.
2. **The stamp `GIT_DATA_LUKS_CUTOVER_AT` is present** and reads `YYYY-MM-DDTHH:MM:SSZ` as a real date (`wipe_precondition_stamp_absent`). An unreadable stamp is a read failure (`wipe_stamp_read_failed`), not a predicate.
3. **Seven days have passed since the stamp** (`wipe_precondition_soak_not_elapsed`). The floor is the pinned constant `WIPE_SOAK_FLOOR_SECONDS=604800` in `apps/web-platform/infra/git-data-flag-precheck.sh`, assigned unconditionally: no input, environment value or variable lowers it. It is relaxed only by a reviewed diff of that one line, its pin test and this number, together with an ADR-239 amendment and a CLO ruling. No bypass is prepared. The seven days are an engineering rollback-safety floor. They are not a retention period and not a statement of how long the plaintext volume will be kept.
4. **The interim stamp guard.** While the rollback arm's stamp clear (#10297) is unproven against the real token, and for any stamp a rollback left before it, the precheck also reads the last 100 runs of this workflow and refuses when a `git-data rollback` run (any conclusion: a failed rollback may have changed the flag) or a legacy-titled run, dispatched from `main`, was created at or after the stamp (`wipe_precondition_rollback_after_stamp`, `wipe_precondition_legacy_run_after_stamp`); an unclassifiable title, a full list that does not reach back to the stamp, or an unreadable list refuses too. End of life of this guard: delete it only once the rollback arm's stamp clear has been read from a real run (the DELETE permission of `DOPPLER_TOKEN_GIT_DATA_FLAG` on `prd`, #10297).
5. **The flag is read again** just before the credential loader (W7b); a flag that is no longer `true` refuses there.

> **Superseded 2026-10-15 (#6897), as to "the latest flip stamp this runbook allows is 2026-11-04" below:** that date binds the `flip_chained` variant only. The `separated` variant needs no flip and no soak (ADR-239 Amendment 2026-10-15); its schedule is the CTO's: the wipe PR merged by 2026-10-30, `wipe_check` green by 2026-11-02, the owner names the command by 2026-11-02, dispatch target 2026-11-05 and last 2026-11-09 (inferred), the record PR merged by 2026-11-12.

What the workflow does NOT check: the three items under "Before naming `mode=wipe`", the state of PR-C, and whether another git-data run is pending.

Schedule. The outer date is 2026-11-12 (ADR-239). With the 7-day floor, a stamp at or before 2026-11-05T00:00:00Z satisfies the floor at 2026-11-12T00:00:00Z (2026-11-12 minus 604800 s). **The latest flip stamp this runbook allows is 2026-11-04**, one day earlier, which leaves a day for the approval and the run itself. If the flip cannot be stamped by 2026-11-04, tell the CLO.

**Standing rule: never rotate after the flip.** A rotate destroys the LUKS store, which after the flip may hold the only copy of some replicated repositories ([The D6 rotate](#the-d6-rotate-dispatch-before-the-flip); [When a rotate is needed after the flip](#when-a-rotate-is-needed-after-the-flip-10175)).

**Rule for the queue:** do not dispatch while another git-data run is pending (a pending run is replaced by any newer dispatch and a wipe waiting for approval holds the web-1-swap queue: approve or reject promptly). The replacement happens in the workflow-level `git-data-state` group, which keeps one pending run. A rejected or timed-out environment approval pages as `WIPE_STATE_UNKNOWN` (the job never published an output).

### Dispatch strings

> **Superseded 2026-10-27 (#11195), as to "Dispatch strings":** the volume named `soleur-git-data-store` was deleted by a Terraform destroy on 2026-10-27 and is gone; do not dispatch these modes against it (see "Plaintext-volume destroy"). The strings below are kept as the record.

The id is the Hetzner id of the volume named `soleur-git-data-store`, read at the provider API with the read-only token (a read; the id is also the dispatch input, so the run title carries it):

```bash
doppler run -p soleur -c prd_terraform --only-secrets HCLOUD_TOKEN_READONLY -- bash -c '
  printf "header = \"Authorization: Bearer %s\"\n" "$HCLOUD_TOKEN_READONLY" \
    | curl -sS --max-time 20 -K - "https://api.hetzner.cloud/v1/volumes?name=soleur-git-data-store" \
    | jq "[.volumes[] | {id, attached_to: .server, delete_protected: .protection.delete}]"'
```

Exactly one volume must be listed. The volume's own action history is a second read with the same token (no SSH). A detach that the provider accepted shows here while the volume still lists its server, so this read, not the `server` field, says whether anything is running:

```bash
doppler run -p soleur -c prd_terraform --only-secrets HCLOUD_TOKEN_READONLY -- bash -c '
  printf "header = \"Authorization: Bearer %s\"\n" "$HCLOUD_TOKEN_READONLY" \
    | curl -sS --max-time 20 -K - "https://api.hetzner.cloud/v1/volumes/<id>/actions?sort=id:desc&per_page=5" \
    | jq "[.actions[] | {id, command, status, started, finished}]"'
```

`status` reads `running`, `success` or `error`. A `detach_volume` action reading `running` is a detach still in flight. The `actions` line of a `wipe_check` run prints only the count and the latest command word, never the status, so use this read when the question is whether anything is running. Then, one command at a time, each named by the owner:

```bash
gh workflow run git-data-cutover.yml --ref main -f mode=wipe_check -f confirm=WIPE-CHECK-GIT-DATA -f volume_id=<id>
gh workflow run git-data-cutover.yml --ref main -f mode=snapshot_clear -f confirm=CLEAR-SNAPSHOT-GIT-DATA -f volume_id=<id>
gh workflow run git-data-cutover.yml --ref main -f mode=wipe -f confirm=WIPE-GIT-DATA -f volume_id=<id>
gh workflow run git-data-cutover.yml --ref main -f mode=wipe_finish -f confirm=WIPE-FINISH-GIT-DATA -f volume_id=<id> -f origin_run=<id>
```

To find the id of the original `wipe` run when no email carried it (a lost runner, or `WIPE_STATE_UNKNOWN`), list the recent runs and match the title `git-data wipe <volume_id>`: `gh run list --workflow git-data-cutover.yml --json databaseId,displayTitle,createdAt --limit 100`. The run that detached the volume is the one whose `wipe_detach_gate` step concluded `success` (`gh run view <run id> --json jobs` lists the steps). Read a failed step with `gh run view <run id> --log-failed`, never `--log`, which prints the whole job log.

`volume_id` is 1 to 12 digits and valid only for the wipe family; `origin_run` is numeric and valid only for `wipe_finish`. Each is refused for every other mode, and a `lineage` input is refused for the wipe family.

**"Re-run failed jobs" must never be used (nor `gh run rerun`) on a wipe-family run.** A re-run is attempt 2 and is refused by the attempt-1 rule in the first step, silently: no marker is written and no email is sent. Dispatch a new run instead.

Reading a refusal: **a red run with no email means the input was refused** (a typo in the confirm token, a bad id, an `origin_run` on the wrong mode, a re-run). Nothing was called. The first step writes `mode=` last, after every refusal, so a refused input leaves `started` false and the notifier stays quiet.

### Step order, and what each mode does

The order is pinned by the census: identity read, boot-signal read, host assertion, flag re-read, credential loader, detach marker, detach, post-detach host read, provider re-read, delete marker, delete, read-back.

- **`wipe_check`** (confirm `WIPE-CHECK-GIT-DATA`) runs the front only: precheck (report-only), the provider reads (`state`, the identity checks, the volume's action history: count and latest command word), the boot-signal read, the one-session host assertion including the counts-only host-local listing (a transient device-mapper snapshot, RAM copy-on-write, removed before the run ends), and teardown. It calls no loader, no detach and no delete. Its identity line prints the plaintext, LUKS and server ids, so the id to type can be read from the run. It ends with `NOT authorization; W3 would be <variant>/<verdict>; layout listing exercised: counts only`, and prints `elapsed_s` and the days to the 2026-11-12 outer date. Hold the first run that prints the residue counts (the first `wipe_check`, or a first `wipe` that has no prior `wipe_check`) until the DPD §10.3(b) re-ruling (due by 2026-10-24, and it may be made earlier) has landed: a numeric `lock_residue` or `repos` in its run summary (public: this repository is public) is a measurement the published disclosure must be reconciled with first (CLO ruling 2026-10-15, condition C1). Run it first: it is the only way to exercise the checks under the real credentials before the destructive dispatch, and several facts are first measured by it (see "Not proven").

  > **Superseded 2026-10-18, as to "Hold the first run that prints the residue counts" for run 39136900735 only ([run](https://github.com/jikig-ai/soleur/actions/runs/39136900735), CLO addendum 2 on #6897):** addendum 2 lifted C1 for one further `wipe_check`, and that run is run 39136900735; the lift is spent. This note does not otherwise change that hold. Both prior `wipe_check` runs refused at exit 34 and printed neither `lock_residue` nor `store_root_repos`. `repos` did print (`repos=0`) in both exit-34 lines; addendum 2 item 2 lists `repos` for the one further run, and whether run 39081408368's public `repos=0` fell under C1 is the CLO's to say. Any further `wipe_check` needs a new CLO addendum (addendum 2, item 7) and the owner to name the exact command ('Who names a dispatch'). Nothing in this note authorizes dispatching any mode; `wipe`, `wipe_finish` and `snapshot_clear` stay held (addendum 2). The DPD §10.3(b) re-ruling stays due 2026-10-24.
- **`wipe`** (confirm `WIPE-GIT-DATA`) runs the same front (the host-local listing included, as in `wipe_check`; it also reads the volume's action history in W4 and prints the count and the latest command word; unlike the finish it does not refuse on a running action, which is why S2 reads the action status first), then the flag re-read, the Tier-B loader (the only loader call, with only the Tier-B token), the detach marker, one detach (the helper polls the same provider action at most 30 times, never re-sends), the post-detach host read (the mapper still serves, the by-id link is gone), a second provider read of the target, the delete marker, one delete, and the read-back. Git-data keeps serving from the LUKS volume throughout; nothing restarts.
- **`wipe_finish`** (confirm `WIPE-FINISH-GIT-DATA`) finishes a wipe that stopped between its detach and its delete. It makes zero detach calls. It verifies the origin run first (below), then reads the volume: still detached, it requires the action-history evidence below, repeats the post-detach host read, and runs the delete steps; already absent, it loads no credential, makes no delete call and runs only the read-back.

`origin_run` is **always the id of the original `mode=wipe` run** (title exactly `git-data wipe <volume_id>`, on `main`, by `workflow_dispatch`, a run of this workflow by its workflow name (a run title is free text that any workflow on `main` can set), whose `wipe_detach_gate` step concluded `success`), never a `wipe_finish` run's id, also on a second finish. The check accepts the run when that gate concluded `success`, and otherwise when its `wipe_delete_gate` step did. It does not look at the volume's state when it chooses, so for the absent branch the evidence is that the origin run reached one of those two gates: a volume deleted by something else in the meantime passes the same check. That is why the absent branch claims only that the volume is absent at the read-back, with the delete outcome left to the origin run. When the volume is still detached, the finish also reads the volume's provider action history and requires nothing running, no `attach_volume` action started at or after the origin run (`attach_after`, even when a later detach follows it), and the newest attach or detach action to be a successful `detach_volume` started at or after the origin run.

### A leftover snapshot (`snapshot_clear`)

The layout listing of `wipe_check` and `wipe` stacks a throwaway device-mapper snapshot (`git-data-pt-snap`) on the plaintext volume, backed by a loop device on a RAM copy-on-write file under `/dev/shm/tmp.<id>`, and removes it in an exit trap. A trap runs for HUP, INT, TERM and PIPE and for a normal exit; it cannot run for SIGKILL (a host out-of-memory kill, for example), so a killed listing can leave the snapshot, its mount, its loop device and its COW file behind (inferred; not observed). A leftover is safe but blocking: the next `wipe_check` or `wipe` refuses `wipe_snapshot_present` (exit 26) and nothing proceeds.

The way out is `mode=snapshot_clear` (CTO ruling 2026-10-15), dispatched by the owner naming the command (ADR-239 Amendment 2026-10-15), behind the same reviewer-gated environment as `wipe`:

```bash
gh workflow run git-data-cutover.yml --ref main -f mode=snapshot_clear -f confirm=CLEAR-SNAPSHOT-GIT-DATA -f volume_id=<id>
```

It is not called from `wipe_check`, and there is no reboot path (a reboot drops serving and invalidates the boot-row window). It reads the Hetzner identity of the typed volume (W4), then one SSH session runs the host verb's `clear` phase: the typed device is proven not LUKS and not the mapper's backing; the snapshot's origin must be the typed device and it must be non-persistent; its COW must be a loop device whose backing file is in a `/dev/shm/tmp.<id>` directory, and a mount of the snapshot, if any, must be that directory's `mnt`; no process may hold the snapshot open. Only then are the mount, the snapshot (`dmsetup remove --retry git-data-pt-snap`, a literal), the loop device and the COW file removed, in that order, every step attempted. It ends by proving the origin's write counters read `0 0` and its kernel read-only flag reads 1. After a `cleared` answer, run a fresh `wipe_check` before any `wipe`.

Blast radius (from plan A1.7b and the CTO ruling 2026-10-15, not re-measured here): a transient snapshot with a RAM copy-on-write file; the LUKS mapper and the serving path are not touched. With the store flag off the host is not meant to serve user repositories (the boot-time `served_repos=0` row is not a measurement of what is served at the moment of the clear).

### Failure states (S1 to S6)

Every recovery below is owner-authorized, never automatic. The email subject and body carry the notify word, and so does the `ci/git-data-cutover` issue; the notify job writes no step summary. The issue is a COMMENT under the newest open issue with that label, so a wipe word can sit under an older title: read the comments, not only the titles. The failing step's annotation carries the verdict word (titled `git-data-wipe` for the provider and workflow steps, and `git-data-cutover store` or `git-data-cutover access` for the host verb's words). `wipe_check` has its own word, `WIPE_CHECK_FAILED`: no volume or provider state changed, but a killed listing can leave a throwaway snapshot (see "A leftover snapshot" above); read the failing step.

| State | Notify word | Reads as | Recovery |
|---|---|---|---|
| **S1a** no marker, `started` true | `WIPE_REFUSED_BEFORE_ANY_CALL` | this run made no irreversible call; it says nothing about earlier runs | read the failing step (`gh run view <run id> --log-failed`), fix the cause, dispatch a NEW run |
| **S1b** no marker, `started` absent | `WIPE_STATE_UNKNOWN` | the runner was lost, the job timed out or was cancelled, or its environment approval was rejected or expired: UNKNOWN, never "nothing changed" | read the volume at the provider first: the volume read and the action-status read under "Dispatch strings" (or a `wipe_check` dispatch, whose first provider call prints `state plaintext=attached`, `detached` or `absent`). Attached to the git-data server **and no `detach_volume` action reading `running`**: nothing changed, fix the cause and dispatch a new run. A running `detach_volume` action: read again later (S2). Detached: S3, and find the original `wipe` run id as under "Dispatch strings". Absent: S4 or S5 |
| **S2** `phase=detach_attempted` | `DETACH_ATTEMPTED_UNCONFIRMED` | the detach POST may have been sent and accepted (a refusal inside the detach step after the marker reads the same, conservatively); the volume may be attached, detaching or detached | read the volume AND its action status (the two reads under "Dispatch strings"). Attached to the git-data server and no `detach_volume` action reading `running`: nothing changed, dispatch a new `wipe`. A `detach_volume` action reading `running`: the volume may still list its server while the detach completes, so "attached" alone does not mean nothing changed; read again later. A finish refuses `wipe_detach_in_flight` meanwhile; a plain `wipe` does not check it and would send a second detach, so wait for the action to end. Detached: S3 |
| **S3** `phase=detached` | `VOLUME_DETACHED` | the volume is detached and not deleted; the post-detach host read, the provider re-read or the delete marker did not complete. Only a `mode=wipe` run publishes this phase: a `wipe_finish` run never does | the email carries the `wipe_finish` command. In every such email `volume_id` is the digits typed (an input that was not 1 to 12 digits is never copied into the body and reads as the plain word `VOLUME_ID`: replace it). `origin_run` is the email's own run id only in the email of a `mode=wipe` run that detached the volume (the detach, detached and delete words); in any other email it reads as the plain word `ORIGIN_RUN_ID`: replace it by the id of the original `wipe` run. The `VOLUME_ALREADY_DETACHED` email always carries the plain word `ORIGIN_RUN_ID`, even from a `mode=wipe` run, because that run refused and detached nothing: replace it by the id of the wipe run that detached the volume. A plain `mode=wipe` against a detached volume REFUSES, by design (`wipe_volume_already_detached`, notify `VOLUME_ALREADY_DETACHED`, carrying the same command), and a `resume` input is not offered because it would skip the host assertion |
| **S3b** the post-detach host read gave a store verdict (the host verb exited 5 with a word other than `probe_failed`) | `STORE_NOT_SERVING_DO_NOT_FINISH` | after the detach the host verb answered that the git-data host did not read as serving from the encrypted store | **do NOT dispatch `wipe_finish` and do not delete anything.** The wrong volume may have been detached or the store is unhealthy; read the annotation word and the run log, and escalate on #6897 with the CTO. Re-attaching the volume is an owner decision recorded on #6897; no workflow re-attaches it |
| **S3c** the post-detach host read did not answer (`probe_failed` with `rc` 16, 96, 124, 141 or 255, or an argument word, or an access-gate refusal with exit 3) | `VOLUME_DETACHED` from a `mode=wipe` run; `WIPE_REFUSED_BEFORE_ANY_CALL` from a `wipe_finish` run | the volume is detached and the store was not read after the detach; the annotation is not a store verdict. The workflow sets no `refusal` for these (it greps the host verb's output for `verdict=probe_failed`, and an exit 3 is not 5) | S3: the next action is `wipe_finish` with the original `origin_run` (it repeats this read before any delete and stops there if the store does not serve). Do not re-dispatch `wipe` |
| **S4** `phase=delete_attempted` or `delete_sent` | `DELETE_ATTEMPTED_UNCONFIRMED`, `DELETE_SENT_UNCONFIRMED` | the DELETE may have been sent (or returned 204) and the read-back did not confirm | read the volume read-only; do not run detach again. Not listed at the provider (404 by id, nothing by name): dispatch `wipe_finish` with the SAME original `origin_run`. The absent branch makes no delete call; it records the read-back, and its summary says absent, with the delete outcome in the origin run. Listed and detached: dispatch `wipe_finish` (S3). Listed and attached: nothing was deleted, a plain `wipe` re-asserts everything. The email's finish command does not know the annotation word: if the failing step's word is one of S5's, do not run it |
| **S5** the read-back disagrees | `DELETE_SENT_UNCONFIRMED` (the phase is still `delete_sent`; the annotation word tells S5 from S4) | `wipe_readback_name_still_listed` (404 by id but the name still lists a volume: the typed id was not the volume the name resolves to), `wipe_readback_still_exists` (the id still answers), `wipe_readback_luks_missing` or `wipe_readback_luks_detached` (the LUKS volume is not the one attached) | **incident.** Treat as a defect in the identity read, which should have caught it. Open an incident (Breach-triage trigger), escalate to the CTO and the CLO. Never dispatch another delete until the cause is understood, and do not run the email's finish command for these words |
| **S6** `phase=deleted`, then a later failure | `VOLUME_DELETED_TEARDOWN_FAILED` | the provider API read-back confirmed the volume is no longer listed (from this run's own delete, or, for a `wipe_finish` that found it absent, as an observation with no delete call); a step after the read-back failed, or the job was cancelled or timed out after it | nothing to repeat: the read-back is recorded in the run. Confirm with one read-only look at the provider (404 by id). Do NOT re-dispatch: it would refuse at the identity read. For a finish that found the volume absent the delete outcome is in the origin run |

A `wipe_finish` publishes no phase before its delete gate (nothing in a finish writes `detached`), so a finish that fails at the origin check, the identity read, the action-history read, the host read, the loader or the provider re-read reads as S1a (`WIPE_REFUSED_BEFORE_ANY_CALL`), and the volume stays detached; one that fails after its delete gate reads as S4. Dispatch `wipe_finish` again with the SAME original `origin_run`. In an email from a `wipe_finish` run the finish command carries the plain word `ORIGIN_RUN_ID`, not that run's own id: a `wipe_finish` run's id never qualifies as `origin_run`. Only a `mode=wipe` run fills its own id (it is the origin).

**A `mode=rollback` after the detach.** The precheck (W3) runs for `wipe_finish` as well and refuses `wipe_precondition_rollback_after_stamp` for any `git-data rollback` run on `main` created at or after the stamp (once the rollback arm's stamp clear has succeeded, `wipe_finish` re-derives the `separated` variant and refuses `wipe_separated_store_dirty` instead; the outcome is the same). A rollback dispatched once the volume is detached therefore makes every later `wipe_finish` refuse until a new flip and its 7-day soak, so the detached volume then outlives 2026-11-12 with no workflow path to delete it. Before any `mode=rollback` while a volume is detached and not deleted (S2 to S4), the owner records on #6897 that this trade is accepted and routes it to the CTO and the CLO. The guard retires only once the rollback arm's stamp clear has been read from a real run (#10297).

### The wedge

> **Superseded 2026-10-27 (#11195), as to "After the delete and before PR-C merges, Terraform state and HCL still list `hcloud_volume.git_data`":** this section describes the DL-2 wipe path, which was not the path taken. The volume was deleted by a Terraform destroy, and neither the state nor the HCL holds `hcloud_volume.git_data` or its attachment any more (see "Plaintext-volume destroy"). It is kept as the record of the reasoning.

After the delete and before PR-C merges, Terraform state and HCL still list `hcloud_volume.git_data` (and its attachment). Read facts, from `tests/scripts/test-git-data-wipe-wedge.sh`:

- **The drift plan shows a create of `hcloud_volume.git_data`.** `scheduled-terraform-drift.yml` plans the whole root with no `-target` and keeps reporting that create until PR-C merges. It only plans, so the effect is a drift report; it is the second reader of the wedge, and expected.
- **A refreshed-away volume plans a NEW volume id.** The id flows into the rendered `user_data` of `hcloud_server.git_data` (no `ignore_changes`), so an apply that sees the wedge would replace the live git-data host. The two jobs that can plan those addresses, `git_data_host_replace` and `git_data_host_create` in `apply-web-platform-infra.yml`, are gated and refuse (`out_of_scope`); every other apply job is targeted so its plan cannot contain them. The wedge test derives the population from `git ls-files` and is RED if any apply-capable job that can reach the wedge would pass it. The detached-but-not-deleted state (S3) has its own fixture: an attachment create, which an unguarded apply would use to re-attach the plaintext volume to the live host.
- **The cost.** Until PR-C merges, the gates refuse every web-platform apply on main that would plan the git-data host replace or the volume create, security fixes included: a fix to the rendered `user_data` of `hcloud_server.git_data` cannot ship in that window. **The replace lever stays held** for that window; this is why the dispatch-to-merge bound exists. The mitigation is the PR-C readiness precondition under "Before naming `mode=wipe`"; no workflow checks it and the bound is prose only.
- **The control is the gates, not a pause.** The retired workspaces wipe closed its delete-to-PR window by pausing both push-apply workflows and refusing unless both read `disabled_manually` (ADR-119, addendum of 2026-09-28). This wipe pauses nothing and checks no workflow state. The replacement control is the pair of plan-time gates `git_data_host_replace_gate` (job `git_data_host_replace`) and `git_data_host_birth_gate` (job `git_data_host_create`), whose refusal of both fixtures `tests/scripts/test-git-data-wipe-wedge.sh` derives and pins; the targeted apply jobs keep running because their plans cannot contain the wedge addresses.
- **A replace after the flip re-runs first boot against a populated store.** *(Superseded 2026-12-22, Ref #13989: `git-data-bootstrap.sh` now admits a numeric `served_repos >= 0` on an adopted post-flip LUKS volume while failing closed with `FATAL: served_store_unverified` on a missing, non-directory, or unreadable `repositories/`; `git-data-host-rotate`'s `served_repos=0` guard and `git-data-store-dirty-scan.sh` remain intact. `#8571` copy mode remains only for a future populated-store LUKS key/volume rotation.)* Previously, the first boot FATALed closed (`luks_residue`, forward-only): git-data stayed dark with its data intact.
- **The live host still names the deleted id** in its rendered `user_data` until its next replace. `runcmd` runs once per instance, so a reboot does not re-run the bootstrap; a manual bootstrap re-run would FATAL closed (`plaintext_unverified`, no marker).

### The reboot dead end

The host assertion binds the boot-time evidence to the device. After ANY reboot of the git-data host the evidence is stale and nothing refreshes it: the kernel read-only flag reads 0 (`wipe_ro_flag_lost`) and the host booted after the evidence row, or the row lies more than 3600 s after boot (`wipe_boot_generation_mismatch`). No new `boot_complete` row follows (`runcmd` is once per instance) and a replace cannot refresh it (the populated-store first boot refuses), so **no machine path out exists and none is prepared.** The 3600 s boot-to-row window and the H9 instance-id check are first measured by `wipe_check` (it prints `boot_to_row_s`); run it early so a dead end shows while the CLO can still be reached. If a reboot since the row blocks the layout evidence, route to the CLO: the owner records the situation on #6897 and brings an owner-supplied, recorded read (counts only) taken by a procedure the CLO has seen; no agent decides, and no input of `mode=wipe` accepts such a read. The date 2026-11-12 stays the outer bound.

Other results that route to the CLO, not to a retry: `wipe_boot_layout_signal_offlist`, `wipe_plaintext_not_empty`, `wipe_boot_field_plaintext_empty`, `wipe_boot_field_served_repos`. Post the verdict word and the counts on #6897, never a name. For an off-allowlist result (`wipe_boot_layout_signal_offlist`), post the verdict word and, copied verbatim from the `wipe-assert: rc=34` line, only these fixed fields: `top_d`, `top_f`, `top_l`, `top_o`, `repos`, `has_hooks_d` (0 or 1), `lf_entries`, `offlist_n`, `hk_entries`, `hk_nonfile`, `hk_pr_f` (0 or 1), `hk_pr_small` (0 or 1), the four `hk_` fields read only when `has_hooks_d=1`, with "an absent `hk_` group is 'not measured'; never post a 0 in its place". These are counts and 0/1 bits. The four `hk_` fields and this amended list take effect only on the merge of the change that adds them (CLO ruling L3, 2026-10-19); until a run prints the group, every `hk_` field is not measured. Never post, quote, paraphrase, hash or guess a listing name, and never any field outside this list. Policy (CLO ruling, 2026-10-18; in effect since the merge of the 2026-10-18 change (PR #10480)). The owner posts; an agent may read the line and report it to the owner but does not post it to #6897 (the owner posts the verdict word and the closed field list: CLO ruling L-5(i), 2026-10-18).

### Reading the exit-34 line

The host line for `wipe_boot_layout_signal_offlist` (host exit 34) reads `wipe-assert: rc=34 reason=offlist top_d=<n> top_f=<n> top_l=<n> top_o=<n> repos=<n> has_hooks_d=<0|1> lf_entries=<n> offlist_n=<n>`. The last three fields were added by the 2026-10-18 change (PR #10480); a run dispatched before that change prints only the first five counts. The four `hk_` fields below are added by the 2026-10-19 change (PR #10523) and exist only from its merge. Where to read it: in the run log, behind the prefix `[git-data-cutover] probe-stderr:`; the `STORE probe=` line, the annotation and the step summary carry the verdict word only, not these fields. A line that matches neither this grammar nor the group grammar below exactly (an older five-count line, an extra token, a missing field) is posted as the verdict word and the five counts only; it is never partly trusted. Inherited, 2026-10-18 (the five-count fallback and the strict check `line34_ok`); the posting check `line34_grammar_ok` is added by the 2026-10-19 change (PR #10523). Both are functions of `apps/web-platform/infra/git-data-wipe-assert.test.sh`.

Group grammar (CLO ruling L3 and CTO ruling R4, 2026-10-19; appears only from the merge of the 2026-10-19 change, PR #10523; not measured, because no run has printed it). After `offlist_n` the line may carry one optional group of four fields, present if and only if `has_hooks_d=1`: `... offlist_n=<n>( hk_entries=<n> hk_nonfile=<n> hk_pr_f=<0|1> hk_pr_small=<0|1>)?`, where `<n>` is `[0-9]+` (digits only, no other rule). Exactly two grammars are accepted for posting. First, the eight-field line above, for either value of `has_hooks_d`; [run 39136900735](https://github.com/jikig-ai/soleur/actions/runs/39136900735) stays valid under it, and its `hk_` fields read 'not measured'. Second, the same eight fields followed by the four-field group in the order shown, only when `has_hooks_d=1`. Anything else (a partial group, a group with `has_hooks_d=0`, a reordered group, a group that breaks an invariant listed under the field definitions, an extra token) is posted as the verdict word and the five counts only. An absent group is 'not measured', never a 0.

> **Superseded 2026-10-22 (#6897), as to "not measured, because no run has printed it" and "checked only against synthesized lines", for run 39396995702 only:** that run printed the group (printed, 2026-10-20; the line is under 'Measured 2026-10-20' below). A run that prints no group stays 'not measured', never a 0. The synthesized-line wording above otherwise stands.

Literal pattern (policy, 2026-10-19, conditioned on the merge of PR #10523; it is the pattern the suite's `line34_ok` and `line34_grammar_ok` both apply, an extended regular expression, matched against the text after the prefix `[git-data-cutover] probe-stderr:` and its one space; checked only against synthesized lines on 2026-10-19, not against any real run log):

```text
^wipe-assert: rc=34 reason=offlist top_d=[0-9]+ top_f=[0-9]+ top_l=[0-9]+ top_o=[0-9]+ repos=[0-9]+ has_hooks_d=([01]) lf_entries=([0-9]+) offlist_n=([0-9]+)( hk_entries=([0-9]+) hk_nonfile=([0-9]+) hk_pr_f=([01]) hk_pr_small=([01]))?$
```

Decision rule: the line matches the pattern, the group is present if and only if `has_hooks_d=1`, a printed group meets the four invariants listed under the field definitions, and the base conditions of the suite's `l34_base` hold: `offlist_n` is above 0 or `lf_entries` is above 0; `has_hooks_d=1` implies `offlist_n` of at least 1; and `offlist_n` is at most `top_d` + `top_f` + `top_l` + `top_o`. The one exception to the group rule is the already-printed eight-field line with `has_hooks_d=1` and no group, which is the first accepted grammar above (run 39136900735) and not a group fault; it still has to meet the base conditions. A line that fails a base condition is an instrument fault: post the verdict word and the five counts only, and route it to the CTO. To read the line from a run log, take the lines that carry the prefix; the second command removes carriage returns (every one, not only a trailing one), then the job and timestamp text before the prefix, and then applies the pattern, so it prints the line only if the pattern matches. A line the second command prints has passed the pattern and nothing more: it still has to pass this decision rule before it is read. The carriage-return strip is there so that a line ending in CR cannot silently fall to the fallback (the verdict word and the five counts only). It was checked on synthesized LF and CRLF lines on 2026-10-19; the real-bytes check, whether `gh run view --log` lines end in CR, has not been run:

```bash
gh run view <run-id> --log | grep -F '[git-data-cutover] probe-stderr: wipe-assert: rc=34 '
gh run view <run-id> --log | grep -F '[git-data-cutover] probe-stderr: wipe-assert: rc=34 ' | tr -d '\r' | sed 's/^.*\[git-data-cutover\] probe-stderr: //' | grep -E '^wipe-assert: rc=34 reason=offlist top_d=[0-9]+ top_f=[0-9]+ top_l=[0-9]+ top_o=[0-9]+ repos=[0-9]+ has_hooks_d=([01]) lf_entries=([0-9]+) offlist_n=([0-9]+)( hk_entries=([0-9]+) hk_nonfile=([0-9]+) hk_pr_f=([01]) hk_pr_small=([01]))?$'
```

An exit-33 refusal on a volume with a `hooks` directory has a different shape, `wipe-assert: rc=33 reason=<word>`, behind the same prefix. To find one of the four fixed `hooks_` words:

```bash
gh run view <run-id> --log | grep -E '\[git-data-cutover\] probe-stderr: wipe-assert: rc=33 reason=hooks_(shape|pr)_(failed|unparseable)'
```

Any other `rc=33` reason keeps its existing handling (see the symptom table); this paragraph adds nothing for it.

- `has_hooks_d`: 1 if and only if a top-level directory is named exactly `hooks` (case-sensitive; a file or a symbolic link with that name reads 0). Inherited from the script header and the code, 2026-10-18.
- `lf_entries`: the number of entries inside the top-level `lost+found` directory; 0 when it is absent or is not a directory, and 0 for a directory with no entries too (a count at one moment). A `lost+found` that is a file or a symbolic link reads 0 here and counts once in `offlist_n`, so `lf_entries=0` does not mean `lost+found` is a clean directory. Inherited from the script header and the code, 2026-10-18.
- `offlist_n`: the number of top-level entries that fail the path-typed allowlist; entries inside `lost+found` are not counted here. Inherited from the script header and the code, 2026-10-18.

**shape recorded, refusal stands, content unread.** The four `hk_` fields below describe the immediate contents of the top-level `hooks` directory by type and size metadata only, at one moment, in the transient host-local snapshot. They appear only from the merge of the 2026-10-19 change (PR #10523), and only when `has_hooks_d=1`. Each definition is policy (CTO and CLO rulings, 2026-10-19); no run has printed any of them, so every `hk_` field is not measured. No name, size value, owner, mode or content reaches the line: only digits and 0/1 bits leave the host. Beyond the allowlist arms, on the retired volume's host-local device-mapper snapshot, the top-level directory named `hooks` and the regular file named `pre-receive` directly inside it are the two names probed by the `hk_` reads, each a fixed constant; a third name, a list or a configurable name needs a new CLO ruling. The allowlist and the refusal are unchanged, and `hooks` is not accepted.

- `hk_entries`: the number of entries directly inside `hooks`, dotfiles included, not recursive. `0` reads as zero entries directly inside at one moment; it is not an emptiness reading. Policy, 2026-10-19; not measured.
- `hk_nonfile`: how many of those entries are not regular files (a directory, symbolic link, FIFO, socket, device, or another non-regular type such as a door). It is counted from the same listing as `hk_entries`, so it is never above it. A nested directory counts once at depth 1; what is below depth 1 is unread. Policy, 2026-10-19; not measured.
- `hk_pr_f`: `1` if and only if an entry named exactly `pre-receive` (case-sensitive) is a regular file directly inside `hooks`; no link is followed, so a symbolic link, a directory, a FIFO, `Pre-receive` and `pre-receive.bak` all read `0`. The bit speaks to the name and the type only. Policy, 2026-10-19; not measured.
- `hk_pr_small`: `1` if and only if that same `pre-receive` file is at most 4096 bytes (one constant, `WA_HK_PR_MAX`); the size comes from inode metadata, the file is never opened and the size is never printed. `hk_pr_small=1` implies `hk_pr_f=1`. `hk_pr_small=1` holds for any regular file of that name at or under the bound, including a zero-byte file; there is no lower bound. The bound is a coarse plausibility bound, not an identity test. Computed but not printed, 2026-10-19 (git log and the Terraform strip regex, not a run): the six source commits of the `pre-receive` script strip to 1870 to 2784 bytes. By commit date, the sizes Terraform delivered into cloud-init were 997 (the placeholder, unstripped and base64-delivered at first, 2026-06-30 to 2026-07-28), 197 (the stripped placeholder, 2026-07-29 to 2026-09-29) and 2784 (the real script, stripped, from 2026-09-30, commit a96d123938); which of them reached the retired volume is not established; 4096 is above all three. The era of the retired volume's file is not established in the repo, so which delivery, if any, its file came from is not established; an unstripped copy of the real script (raw 6170 to 9325 bytes) reads `hk_pr_small=0` with `hk_pr_f=1`. A change of the value returns to the CLO. Policy, 2026-10-19; not measured.
- Invariants on any printed group: `hk_nonfile` is at most `hk_entries`; `hk_pr_small` is at most `hk_pr_f`; `hk_entries` is at least `hk_nonfile` plus `hk_pr_f`; `hk_pr_f=1` means `hk_entries` is at least 1. A group that breaks one is an instrument fault: post the verdict word and the five counts only, and route it to the CTO.

A failed read of `hooks` never produces a partial line. From the merge of the 2026-10-19 change (PR #10523), the host script refuses at exit 33 with one of four fixed words, `hooks_shape_failed`, `hooks_shape_unparseable`, `hooks_pr_failed` or `hooks_pr_unparseable`, and prints no `hk_` text; the workflow reports exit 33 under its existing verdict word `wipe_boot_layout_signal_absent`; the fixed `hooks_` word is on the probe-stderr line only. Such a refusal replaces the exit-34 line, carries no field to post, and is not an off-allowlist result: no `hk_` or other field is read from that run, route it to the CTO, and a re-dispatch is the owner's to name and still needs the CLO addendum, for any dispatch that runs the listing (`wipe_check` or `wipe`). These words are policy (CTO ruling R5, 2026-10-19); no run has produced one.

The rule: every non-zero exit of the host script in a dispatch that runs the listing (`wipe_check` or `wipe`, before any detach) that is not a matching rc=34 line is a refusal; a non-zero exit after the detach keeps its handling under 'Wipe, host — the session could not be answered', and an exit 0 is outside this rule (it is read neither as a release nor as an explanation, and an exit 0 on a volume that already refused at exit 34 is routed to the CTO). A matching line is one that passes the pattern and the decision rule above. Any other non-zero exit in that phase, whatever its code or word, replaces the exit-34 line: the earlier off-list finding stands, nothing is released, it carries no field to post, no `hk_` or other field is read from that run, and it is routed to the CTO (a word that another row of this runbook routes to the CLO is routed to the CLO as well). The exits named below are examples, including but not limited to them; an exit that is not named here is treated the same way (computed from the host script and the verb, not printed by any run; policy, 2026-10-19, from the merge of PR #10523).

The `hooks` reads add three exits that can replace the exit-34 line: `budget_exceeded` (host exit 16, reported by the workflow as `probe_failed rc=16`, with the fixed reason word on the probe-stderr line); `errors_count_changed_by_listing` (host exit 33, under the same verdict word `wipe_boot_layout_signal_absent`; the filesystem error count is re-read directly after the `hooks` reads); and a transport timeout (`probe_failed rc=124`, the 300 s bound with the listing). These three are not the whole set. Other exits of the host script also replace the exit-34 line, on any volume, some before the entries are listed and some after: exit 33 `errors_count_unreadable`, `snapshot_status_unreadable` or `snapshot_invalid` (verdict word `wipe_boot_layout_signal_absent`); exit 36 `teardown_failed`, `snapshot_ls_failed` or `snapshot_remains` (`wipe_snapshot_teardown_failed`); exit 29 `origin_written_during_listing` (`wipe_device_written`); exit 25 `holders_unreadable_after` or `holders_after` (`wipe_device_has_holders`); exit 30 `ro_flag_lost_after` (`wipe_ro_flag_lost`); exit 16 `awk_failed`, `stat_unreadable_after` or `getro_failed_after` (`probe_failed rc=16`); and a HUP, INT, TERM or PIPE signal to the host script, which exits 16 with no reason word (`probe_failed rc=16`). Each is a refusal: the earlier off-list finding stands, nothing is released, route it to the CTO. Each carries no field to post, and no `hk_` or other field is read from that run. A re-dispatch is the owner's to name, and a new CLO addendum is required before any dispatch that runs the listing (`wipe_check` or `wipe`). The symptom table's rows for these exits keep their handling, except that any wait-and-re-dispatch advice there is subject to that CLO addendum: it is not a standing permission to re-dispatch.

| Fields | Reading the owner may post |
|---|---|
| `has_hooks_d=1 offlist_n=1 lf_entries=0`: the eight-field line without the group (run 39136900735) | the only off-list entry is a directory named `hooks`, the name the bootstrap uses; its owner and contents are unread. This is the reading of that line. It says nothing about `repositories/`: read `repos` separately (above 0 means repositories remain), because exit 34 is reported before the `repositories/` check, and lock residue is not in this line. It is not an emptiness reading and not a basis to widen the allowlist |
| `offlist_n=0 lf_entries>=1` | the refusal came from entries inside `lost+found`; the count only (the entries are unread and may be recovered file fragments; no inference about them) |
| `has_hooks_d=1 offlist_n=1 lf_entries=0 hk_entries=1 hk_nonfile=0 hk_pr_f=1 hk_pr_small=1` (a line with the group; reads only from the merge of the 2026-10-19 change (PR #10523); not measured, no run has printed it) | shape recorded, refusal stands, content unread: at one moment, in the transient host-local snapshot, a regular file named `pre-receive` of at most 4096 bytes is the only entry directly inside the directory named `hooks`; its content is unread. `hk_pr_small=1` supports no inference about identity: any regular file of that name at or under the bound reads the same, including a zero-byte file (there is no lower bound), and content identity (a hash) stays uncovered. This shape is not a condition for any acceptance of `hooks`, is not an emptiness reading, and is not a basis to widen the allowlist; the refusal stands |
| `has_hooks_d=1` with `hk_entries=0` (reads only from the merge of the 2026-10-19 change (PR #10523); not measured) | shape recorded, refusal stands, content unread: zero entries directly inside `hooks` at that moment. A count at one moment, not an emptiness reading of the volume; the directory still refuses |
| `has_hooks_d=1` with `hk_pr_f=1 hk_pr_small=0` (reads only from the merge of the 2026-10-19 change (PR #10523); not measured) | shape recorded, refusal stands, content unread: a regular file named `pre-receive` above 4096 bytes. It refutes only a comment-stripped render of the shipped script; it says nothing else about what the file is, and an unstripped copy of the real script reads the same |
| `has_hooks_d=1 offlist_n>=2` with a group (reads only from the merge of the 2026-10-19 change (PR #10523); not measured) | shape recorded, refusal stands, content unread: the `hk_` fields describe `hooks` alone and say nothing about the other off-list entries, which are unread |
| `has_hooks_d=1` with any other `hk_` values (for example `hk_entries>=2`, `hk_nonfile>=1` or `hk_pr_f=0`) | shape recorded, refusal stands, content unread: post the fields only. With `hk_nonfile>=1` a directory cannot be told from a link, FIFO or socket and depth 2 is unread; with `hk_pr_f=0` or `hk_entries>=2` nothing is known about the names of the other entries |
| any other combination | post the fields only; make no inference about which entries they are (`offlist_n=0 lf_entries=0` cannot occur with exit 34: an instrument fault, route to the CTO) |

Match every applicable row and apply all of their caveats together. Where two readings conflict, the one that leaves more unread and refuses more wins. Every row is read as ending with the refusal standing.

- Measured 2026-10-18 (run 39081408368, read-only; the line as printed before these fields existed): `top_d=3 top_f=0 top_l=0 top_o=0 repos=0`.
- Inherited (2026-10-18, `git-data-bootstrap.sh`): the bootstrap creates a `hooks` directory beside `repositories`.
- Measured 2026-10-18 ([run 39136900735](https://github.com/jikig-ai/soleur/actions/runs/39136900735), read-only, verdict `wipe_boot_layout_signal_offlist`): `wipe-assert: rc=34 reason=offlist top_d=3 top_f=0 top_l=0 top_o=0 repos=0 has_hooks_d=1 lf_entries=0 offlist_n=1`. Read through the table in this section, row `has_hooks_d=1 offlist_n=1 lf_entries=0`: the only off-list entry is a directory named `hooks`; its owner and contents are unread. This is not an emptiness reading, the allowlist is unchanged and the refusal stands. `repos=0` is a count at one moment, in the transient host-local snapshot, of the entries directly under a top-level `repositories` directory (regular files named `.<id>.init.lock` or `.init.lock`, and an empty `lost+found` directory, excluded); it also reads 0 when no such directory is present. It is not a statement that no user repository remains and not an emptiness reading. `lock_residue` and `store_root_repos` are not in the line: exit 34 comes before the host prints them, so this run published neither. Recorded here from the public run log. Not proven: what `hooks` holds.
- Policy (CLO ruling, 2026-10-18): the allowlist is unchanged and the refusal stands. A change to the allowlist needs a CTO ruling, counts-only fixed-vocabulary evidence of what the entry holds, CLO review with a dated addendum, an ADR-239 amendment where the allowlist is part of the recorded gate, and its own CLO ruling for each new output field. The question is tracked on #6897.
- Nothing here dispatches a run or sets a date; a further `wipe_check` needs the owner to name the exact command and a new CLO addendum.
  > **Superseded 2026-10-18, as to "a further `wipe_check` needs the owner to name the exact command and a new CLO addendum" for run 39136900735 only:** the exact command was set out in CLO addendum 2, item 1 ([comment](https://github.com/jikig-ai/soleur/issues/6897#issuecomment-6251181879)), and [run 39136900735](https://github.com/jikig-ai/soleur/actions/runs/39136900735) is that further `wipe_check`; the lift in addendum 2 is spent. The sentence still binds any run after it.
- Measured 2026-10-20 ([run 39396995702](https://github.com/jikig-ai/soleur/actions/runs/39396995702), read-only, verdict `wipe_boot_layout_signal_offlist`, exit 34; printed): `wipe-assert: rc=34 reason=offlist top_d=3 top_f=0 top_l=0 top_o=0 repos=0 has_hooks_d=1 lf_entries=0 offlist_n=1 hk_entries=1 hk_nonfile=0 hk_pr_f=1 hk_pr_small=1`. It was read from the public run log through the decision rule in this section: it passed the literal pattern, the group is present with `has_hooks_d=1`, the four invariants hold, the base conditions hold, and a count of carriage-return bytes in the extracted line gave 0 (computed from the run log, not printed). Reading, at one moment, in the transient host-local device-mapper snapshot: a regular file named `pre-receive` of at most 4096 bytes is the only entry directly inside the directory named `hooks`, at one moment; its content is unread. This is not an emptiness reading, the allowlist is not widened and the refusal stands. `lock_residue` and `store_root_repos` are not in the line, so this run published neither. The same run printed `separated run-record scan: store_dirty 39253824891`, a fact about the workflow's own run records and not a measurement of any volume.
  > **Superseded 2026-10-22 (#6897), as to "a further `wipe_check` needs the owner to name the exact command and a new CLO addendum" for run 39396995702 only:** the exact command was set out in CLO addendum 3, item 1 ([comment](https://github.com/jikig-ai/soleur/issues/6897#issuecomment-6287262843)), and [run 39396995702](https://github.com/jikig-ai/soleur/actions/runs/39396995702) is that further `wipe_check`; the lift in addendum 3 is spent. The sentence binds any run after it.

### Retention of the evidence row

The boot-signal read takes the newest `boot_complete` row of the CURRENT server (strictly newer than the server's creation; another host's row is not evidence). After a flip no newer row can exist, so the row is old by construction. Measured 2026-10-14 (read-only): Better Stack `logs_retention` is 90 days on both sources; the git-data archive is at least 40 days deep and the control archive at least 62. The row the check uses is the CURRENT server's newest `boot_complete` row; a row of a replaced server, such as one dated 2026-10-11, is refused as `wipe_boot_predates_server`. The newest `boot_complete` row for the git-data host read 2026-10-14 14:34Z on 2026-10-14 (it counts only if it belongs to the current server; `wipe_check` is what shows that). At the configured 90 days that row would remain within retention until about 2027-01-12; that is the setting read on 2026-10-14, not a commitment by Better Stack or by us. **A healthy query that returns no row after that date may mean retention was exceeded** (`wipe_boot_absent`, distinct from a failed read, `wipe_boot_unreadable`): route to the CLO.

### Not proven

- The host-local device-mapper snapshot listing (RAM copy-on-write) runs in `mode=wipe_check` and `mode=wipe` (CLO, 2026-10-15: `wipe_check` exercises the layout listing so its first live run is not the destructive one; it creates a transient local snapshot and removes it). It is a port of the bootstrap's tested unit with a loopback test; a failure refuses before the loader and the detach, with nothing changed.
- H9 (the host's instance id equals the Hetzner server id), the H8 baseline (sectors written and discarded both exactly 0, kernel read-only flag 1) and the 3600 s window are first measured by `wipe_check`.
- The provider response shapes of the detach (201 with an action id), the action poll's end states and the DELETE (204) are pinned from the retired `workspaces-luks-cutover.yml` `wipe` job, not seen live; the first destructive run's fail-closed reads are their first live exercise. The read shapes (server and volume lists, the volume's action history) were pinned from a live read-only call on 2026-10-14.
- The epoch bounds are working values: the host-assertion-to-detach bound is 120 s (the Tier-B loader step took 0 to 2 s over 83 recent apply and drift runs, measured 2026-10-14, so the plan's formula lands on its 120 s floor); the re-read-to-delete bound is 60 s.
- `plaintext_empty=yes` at boot and a clean listing are evidence the gate requires; neither is a statement about what the volume held.
- The `hk_` shape fields (2026-10-19): not measured until a run prints them, and none has. From the merge of the 2026-10-19 change (PR #10523), a printed group is a count or a bit at one moment, in the transient host-local snapshot, with content unread. Content identity of `hooks/pre-receive` (a hash) is covered by no field and stays unproven, and that the retired volume's file came from the comment-stripped render of the shipped `pre-receive` script is unverified. What `hooks` holds beyond its shape stays unproven. The allowlist question stays tracked on #6897.
- What GitHub publishes for a job that was cancelled, timed out or lost its runner is not observable offline: the census simulator keeps a killed step's output file and proves only that the phase chain then reads correctly. Whether a marker written in a step that is then cancelled still reaches the notifier is first observed on a real run (cancel one `wipe_check` while it runs before the first `wipe`); an absent output always reads as `WIPE_STATE_UNKNOWN`, never as "nothing changed", so a lost marker degrades to the more conservative word. The same holds for a run cancelled while it waits for the environment approval and for the result GitHub reports for a rejected approval.

### Last-resort diagnosis (the wipe)

SSH-class and for a stuck state only; no step above depends on it. `wipe_snapshot_teardown_failed` means a host-local device-mapper snapshot named `git-data-pt-snap` (copy-on-write file in `/dev/shm`) may still exist over the retired device. Every later run then refuses (`wipe_snapshot_present` or `wipe_device_has_holders`), and nothing can be detached while it stands. Do not clear it by rebooting the host: the reboot is the dead end above. Open an incident with the CTO and have the host-side teardown done in the script's own order (unmount the snapshot, `dmsetup remove --retry git-data-pt-snap`, detach the loop device, remove the COW file), then `wipe_check` shows the device as before.

## Plaintext-volume destroy (Option B, #8211 / #6897)

The retired plaintext Hetzner volume (id 106867358, name `soleur-git-data-store`) was deleted through Terraform on 2026-10-27, instead of by the DL-2 wipe (which cannot conclude; see the wipe section above). The claim limits, the controls and the consequences are in ADR-239 Amendment 2026-10-26, attested by Amendment 2026-10-27 as to items 1-3 and 5-9. This section is the record of the run and of what stays true afterwards; the one-shot workflow, its plan gate and the read-only probe were deleted by #11195, so there is nothing left to dispatch.

**As run (2026-10-27, counts and identifiers only).** The owner dispatched the one-shot destroy workflow on `main` at 09:05:55Z: <https://github.com/jikig-ai/soleur/actions/runs/40478209838> (`validate` and `destroy` both `success`).

- Pre-plan read: `shape=present_attached`; git-data server 170370833; LUKS volume 107140231 on server 170370833.
- Plan: `0 to add, 0 to change, 2 to destroy` (the volume and its attachment); the destroy gate passed, then passed again inside the apply step.
- Apply: `Apply complete! Resources: 0 added, 0 changed, 2 destroyed.` (the volume destruction completed at 09:07:04Z).
- Read-back: `shape=gone`; git-data server and LUKS volume unchanged. An independent read-only Hetzner GET afterwards returned 404 for volume 106867358 and an empty list for the name `soleur-git-data-store`; the LUKS volume was still attached to server 170370833 and the server was `running`.

The claim is limited to "device deleted at the provider API" (ADR-239 Amendment 2026-10-27, item 3). It says nothing about the volume's contents before deletion, lock residue, or what the provider retains after a delete; those stay unmeasured. Provider-side snapshots or copies are not measured here either.

**Drift.** After the destroy the state no longer holds the two retired addresses, so untargeted plans no longer show them. The drift issues titled `infra: drift detected in web-platform` that were open before 2026-10-27 predate the destroy. Close one only if its plan lists exactly those two destroys; the first drift run after the destroy that logs "No drift detected in web-platform" is the check. <!-- lint-infra-ignore start -->*Superseded 2026-10-28 (#11194), as to who closes and when:* the drift workflow only comments, and `scripts/infra-drift-autoclose.sh` skips plans that replace a host, so nothing closes these issues. Close a drift issue by hand after the first drift run that logs "No drift detected in web-platform". The "exactly those two destroys" test applies only to issues opened before the destroy; once the `git_data_volume_id = ""` change (#11449) merges, the drift issue carries the server replace as well and stays open until the dispatch has run and that clean run exists.<!-- lint-infra-ignore end -->

**If the git-data host is lost (until #11194).** Stop and escalate to the owner; the replace, rotate and create routes are disabled and the failure text that says "re-dispatch git-data-host-replace" is void. With the flag on, git push and pull and workspace provisioning fail (they do not corrupt), and the bare-repo part of an account deletion (Art. 17) stays `pending` with a Sentry alert while the one-month clock runs. The literal `git_data_volume_id` names a deleted device: a host rebirth boots into the bootstrap's `plaintext_unverified reason=source` FATAL until the id is set to `""`. A plain reboot is believed safe (the bootstrap runs from cloud-init `runcmd`, once per instance) but that is unverified on the live host. #11194 must end with either `id = ""` or a bootstrap that treats a nonexistent device as absent now that the volume is retired.

<!-- lint-infra-ignore start -->
> **Superseded 2026-10-28 (#11194), as to "the routes are disabled and the failure text is void":** the replace, rotate and create gates no longer demand the retired plaintext addresses (ADR-239 Amendment 2026-10-28), so they no longer disable the routes by themselves. Two things still hold each route. First, the rung-2 rehearsal evidence must be fresh: it has been stale since #11342 changed a bound payload, it holds first, and `plan_only` also holds there. The `rung2-known-good` break-glass route (see "Break-glass for the rung-2 interlock") is NOT usable for the plaintext-free tree: every ref between the last evidence commit (a3d0327c9f) and #11342 either still declares `hcloud_volume.git_data` and passes its `.id` (a plan would re-create the destroyed device) or carries the `"106867358"` literal (edade6cb3e, #11179), and in both the replace gate of that ref still demands the destroyed addresses. Second, each route refuses while `git-data.tf` passes a non-empty `git_data_volume_id` to `module "git_data_userdata"` (the plaintext-id interlock): that literal names the device deleted on 2026-10-27, and a host created from it boots into the bootstrap's `plaintext_unverified reason=source` FATAL. Stop and escalate to the owner. The remedy is the one-hunk change `git_data_volume_id = ""`, merged and followed by a dispatch in one sitting (about 24 hours; the tree and the live host's `user_data` differ in between and `infra: drift detected in web-platform` is filed until the dispatch), with `plan_only=true` run first (the interlock then prints its verdict without blocking and the job stops before any apply) and the result pasted on #11194. The empty-id boot has never run on a real host (#10296); the owner records acceptance on #11194 before the real dispatch. Until then the failure text that says "re-dispatch git-data-host-replace" does not apply. With the flag on, git push and pull and workspace provisioning fail (they do not corrupt), and the bare-repo part of an account deletion (Art. 17) stays `pending` with a Sentry alert while the one-month clock runs. A plain reboot is believed safe (the bootstrap runs from cloud-init `runcmd`, once per instance) but that is unverified on the live host. The owner sequence is the same everywhere (ADR-239 Amendment 2026-10-28 item 6; the banner of `git-data-birth.md`): (1) The owner merges this change. (2) [owner acknowledgement; paid Hetzner host; reviewer approval on the rehearsal's `web-platform-infra-apply` environment, which reads `prevent_self_review: false` with a single reviewer, so the owner can approve their own dispatch] The owner dispatches `gh workflow run git-data-rung2-rehearsal.yml --ref main -f confirm=REHEARSE-GIT-DATA -f dry_run=false` (`dry_run` defaults to `true`, which only plans and uploads no evidence; `teardown_only` is the recovery arm for a failed teardown; a non-`main` ref is refused later as `RUN_NOT_MAIN`). The hash is identical on `main` and on this branch, so it may run before step 1. (3) The capture script (`scripts/followthroughs/git-data-rung2-evidence-capture.sh`) runs inside the rehearsal workflow. On a PASS its run summary prints the next commands: `gh run download <run id> -n git-data-rung2-boot-evidence`, move the file into `apps/web-platform/infra/`, append the `RUNG2_SENTRY_CROSSCHECK_ACK` line first if the summary says ACK REQUIRED, commit the evidence ALONE on a branch (Guard 4 refuses a commit that also touches a hash-bound file), run `git_data_rung2_rehearsal_gate`, and open the evidence PR. The workflow never commits it (`contents: read`); the owner or a reviewer merges that PR. (4) The owner merges the `git_data_volume_id = ""` change (#11449) only when ready to dispatch in the same sitting: from that merge `scheduled-terraform-drift.yml` files `infra: drift detected in web-platform` until the dispatch. (5) A `plan_only=true` dispatch of `git-data-host-replace`, whose result is pasted on #11194. It can reach a verdict only once the rung-2 evidence is fresh (rung-2 holds first, even under `plan_only`), and the interlock then shows PASS after step 4. (6) The owner records acceptance of the unrehearsed empty-id branch as a comment on #11194 (CTO ruling B). It has never booted on a real host (#10296), and a fresh rehearsal does NOT exercise it (`rehearsal.tf` passes a non-empty id). (7) The owner-only real `git-data-host-replace` dispatch: the `reason` input is required, and the job's environment is `infra-privileged`, which has no reviewers and a main-only branch policy, so there is no approval click; the control is the owner's own go-ahead naming the command. (8) Post-dispatch verification; the owner closes the drift issue by hand after the first drift run that logs "No drift detected in web-platform" (the drift workflow only comments, and `scripts/infra-drift-autoclose.sh` skips plans that replace a host) and closes #11194. #11433 comes later and carries its own rehearsal.
<!-- lint-infra-ignore end -->

**Retention and public disclosure (CLO 2026-10-26 and 2026-10-27).** `docs/legal/**` was not edited by the destroy or by the record PR (#11284, Ref #11195): a dispatch is not a deletion, and the public sentence may change only after the verified read-back, which now exists. The DPD section 10.3(b) refresh is a CLO-owned dated item with its own pull request: bound 2026-11-03 (read-back plus 7 days; CLO 2026-10-27), outer limit 2026-11-11, escalation by a comment on #6897. Until it is live the public sentence overstates retention, which is the conservative direction. The ledger row for the device and its `expires_on` were retired by #11195 (ADR-239 Amendment 2026-10-27, item 6); the provider-retention gap they described is unmeasured, not closed.

**After the destroy.** The wipe-family modes of `git-data-cutover.yml` still exist and will see the volume gone; a rollback cannot use the plaintext volume as a target. The record PR (#11284, Ref #11195) deleted the destroy workflow, its gate, probe and tests, restored the counters those moved, retired the ledger row, and appended the run URL and read-back to ADR-239.

## Verdict map

> Replace, rotate and create gating: if the git-data host itself is lost, the replace, rotate and create remedies named here refuse (the plaintext-id interlock) until `git_data_volume_id` is blanked in `git-data.tf`, and the rung-2 evidence must be fresh (it holds first, even under `plan_only`); see "If the git-data host is lost (until #11194)" and its Superseded banner in the section "Plaintext-volume destroy (Option B, #8211 / #6897)", and the banner of `git-data-birth.md`.

| Where you are | What the run reads | What to do |
|---|---|---|
| Before the root-key apply | `verdict=git_data_root_token_absent` | Run post-merge step 1. |
| Root-key apply, a plan that is not a create of its seven addresses or a no-op | `verdict=git_data_root_key_non_additive` | Nothing is applied. A rotation or any other change is a reviewed PR that adds a typed allowlist arm for exactly its addresses (see "Rotation"). |
| Root-key apply after the fingerprint is committed, planning a create of the key | `verdict=git_data_root_key_remint_refused` | Do not re-anchor. The key's state was lost or the key deleted: open an incident (Breach-triage trigger). |
| Root-key apply, the Hetzner key object's public key is not the key in state | `verdict=git_data_root_key_fingerprint_mismatch` | Commit neither value. Open an incident (Breach-triage trigger). |
| Root-key apply, a capture step failed | `verdict=git_data_root_key_fingerprint_unreadable reason=<word>` | Nothing to commit. Re-dispatch once; a repeat is a defect in the step. |
| Root-key apply, the workflow could not read its own checkout | `verdict=git_data_root_key_anchor_unreadable` | Nothing was applied. Re-dispatch from `main`; a repeat is a defect in the workflow. |
| Before the fingerprint PR merged, or the Hetzner key object deleted | the replace or birth gate refuses `verdict=git_data_root_key_not_in_create reason=fingerprint_file_missing` or `reason=data_source_absent` | Dispatch `apply-git-data-root-key.yml` from `main`, commit its printed fingerprint, re-dispatch the replace or birth. |
| The Hetzner key object swapped, duplicated or renamed | the gate refuses `reason=fingerprint`, `reason=key_count` or `reason=name` | **Do not re-anchor.** A key object changed outside Terraform: open an incident (Breach-triage trigger). |
| A created server that does not carry exactly the default and root keys | the gate refuses `reason=server_keys` | A plan-shape defect, not a key problem. Fix the plan in a reviewed PR. |
| Token revoked, or the Doppler secret missing or malformed | `verdict=git_data_root_key_fetch_failed reason=<rc_nonzero\|empty\|not_openssh_key>` | Re-run the root-key apply if the secret is gone; a revoked token is replaced by a reviewed rotation PR. |
| **L3** — the host is down, or its private NIC or sshd is not up | `role=git-data-jump verdict=failed reason=timeout\|no_route\|connect_refused` | Read the private-NIC heartbeat; re-dispatch the replace if `down`. |
| The jump holder's sshd refuses the forward (the bastion: its `PermitOpen` list in `bastion-cloud-init.yml`; web-1: `direct-tcpip` no longer permitted) | `role=git-data-jump verdict=failed reason=forward_refused` | Bastion: stop and take it to the CTO (`bastion-host.md`, "Returning the jump to web-1"). web-1: ADR-220 D1a: the fallback needs its own amendment. |
| **L7** — the key has not been delivered yet (replace not run) | `role=git-data-auth verdict=failed reason=auth_refused` | Run post-merge step 3. |
| **L7** — after a key rotation, until the next replace | `role=git-data-auth verdict=failed reason=auth_refused` | Dispatch the replace. |
| Between the PR #8511 merge and post-merge step 3 | `verdict=git_data_host_key_unavailable reason=absent` (exit 5, precheck) | Expected: no pin is published yet. Run host-key step 3. |
| After step 3, `GIT_DATA_SSH_HOST_KEY` missing from `prd` | `verdict=git_data_host_key_unavailable reason=absent` (exit 5) | The TF-owned secret was deleted outside Terraform. Read `doppler configs logs --project soleur --config prd` for who removed it, then re-dispatch `git-data-host-replace`, which rotates and republishes. An unexplained removal is a Breach-triage trigger. |
| The published pin is not one ED25519 key line | `verdict=git_data_host_key_unavailable reason=invalid` (exit 5) | Terraform only writes a valid key, so the value was edited outside it. Same as the row above: read the config log, re-dispatch the replace, and treat an unexplained edit as a Breach-triage trigger. |
| A replace failed before the new server was created | the replace gate refuses the retry (no server to delete); state holds the new key and the old host's pin | Re-dispatch `git-data-host-create` (`git-data-birth.md`). The birth gate accepts the pin `update` only while the same plan creates `hcloud_server.git_data`. |
| The app, an Art. 17 erasure, pin fault | Sentry `erasure_outcome=unconfigured` with `detail` starting `pin_invalid:` or `pin_absent:` (match with the colon: `pin_absent` prefixes the pre-#9096 word `pin_absent_store_enabled:`, which older events carry); at boot, `op=pin_absent_at_startup` or `op=pin_invalid_at_startup` | The app's pin resolver refused before dialing: the published pin is malformed, or absent (since PR #9096, whatever the store flag says; before it, only while the flag was on). Nothing was erased. Fix the pin (re-dispatch `git-data-host-replace`, or re-load it via `git-data-cutover.yml` `mode=redeploy` if the secret is present but not loaded; for a pre-#9096 `pin_absent_store_enabled` also check the flag, see "Flag already on"), then discharge the ids as in host-key step 5: that sweep is what keeps the login page's "will be completed" promise. Once the sweep is recorded, **resolve** the Sentry issue (never archive or ignore it; see step 3 under "Store not empty"). Since #8572 `art17-erasure-incomplete` also re-pages per event on an unresolved issue, at most one email per issue per 5 minutes (refusals inside that window share one email), so an issue left open no longer swallows the next fault; resolving still marks the sweep done. That 5-minute window is also why a refusal can land unpaged around a resolve: **before** resolving, re-list the issue's events (`issues/<issue-id>/events/?full=true`, as in step 3) and confirm none is newer than the sweep's own listing; **more than 5 minutes after** resolving, run the erasure query of step 3 with `statsPeriod=1h` and treat any issue whose `lastSeen` is after the resolve as a new refusal to sweep. Since PR #9096 each `unconfigured` reason has its own issue (`git-data erasure unconfigured (<reason>): …`, tag `erasure_reason`), so query `feature:account-delete op:git-data-bare-repo-erasure erasure_reason:pin_absent` for the first event (earliest date and a count only). A destroy/recreate of the `GIT_DATA_SSH_HOST_KEY` secret runs no pin-load: load it by hand with `git-data-cutover.yml` `mode=redeploy` (`confirm=REDEPLOY-GIT-DATA`). Boot-time signals: `feature:git_data_host_key_pin op:pin_absent_at_startup` / `op:pin_invalid_at_startup`, `feature:git_data_ssh_client op:ssh_client_absent_at_startup` (since #8572 these page through `git-data-host-key-pin-fault`, keyed on the `pin_fault` tag, once that PR's two runs are green; after resolving one, run the **pin-fault query** in the next row, because a fault that recurs within the rule's 4-hour interval after a resolve does not page again. That query never sees an erasure refusal, which is untagged by design), and the Better Stack lines `git_data_pin=` and `git_data_ssh_client=`. An `unconfigured` with `ssh_client_absent:` means the image has no `ssh`: ship `openssh-client` in the runner stage (PR #9096), then sweep. Count the Art. 12(3) one-month deadline from the first `pin_absent:` event and route such events to a `clo-attestation` issue with that deadline in its title, as step 5 does for `NOT DISCHARGED`. Limit: "discharge as in step 5" works only while `GIT_DATA_STORE_ENABLED` has never been on; after the first flip it depends on #8211's per-id re-erasure path. An `unconfigured` whose `detail` starts `remove_key_absent:` is a different fault: the remove key is missing while git-data is otherwise armed (a partial birth or a half-applied rotation), and the pin is not involved. |
| The app, a replication push, pin fault (#8572) | The `git-data-host-key-pin-fault` email; Sentry `feature:worktree_lease op:git_data_replication_push pin_fault:<reason>`, message `git-data replication push pin fault (<reason>): …` (one issue per reason) | The session-end push was refused or failed on the pinned host key. `pin_absent` / `pin_invalid`: republish the pin (re-dispatch `git-data-host-replace`), or re-load it via `git-data-cutover.yml` `mode=redeploy` if the secret is present but not loaded. `ssh_client_absent`: the image has no `ssh`; ship `openssh-client` in the runner stage. `host_key_mismatch`: read only off the provision dial (`via` = `ssh` in the event; the events API returns it as `.context.via // .extra.via`, and it is not searchable). A git push's stderr is never read for host identity, since a tenant can write host-key text into it (`.git/packed-refs`). The `git-data-cutover.yml` dry-run precheck splits `alg` / `unknown` / `changed` in `_access_reason` without SSH. The match also fires on an absent or unwritable known_hosts file under `StrictHostKeyChecking=yes`, and the tag is advisory: ssh passes the remote's stderr through, so a host that already holds the pinned key can print host-key text, and anyone with the public client DSN can post a tagged event. Corroborate a page against the Better Stack line first (`--grep 'git-data replication push pin fault'`, which carries `pinFault`). **Never re-pin to the key a host presents** (see "Host-key mismatch (H4)"). **Pin-fault query** (issues with a `pin_fault` event in the last 4 h; it must print nothing once fixed): `SENTRY_ISSUE_RO_TOKEN=$(doppler secrets get SENTRY_ISSUE_RO_TOKEN -p soleur -c prd --plain); curl -fsS -H "Authorization: Bearer ${SENTRY_ISSUE_RO_TOKEN}" 'https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/issues/?query=has%3Apin_fault&statsPeriod=4h' \| jq -r '.[] \| [.id, .count, .lastSeen, .title] \| @tsv'`. Verify without SSH, with positive evidence (silence alone never counts, see the flag-flip precondition): `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since '<redeploy time>' --grep 'git_data_pin=present fp='` shows every host loaded the expected fingerprint (a `warn` line, so Vector ships it; the `git-data replication push complete` line is `info` and never reaches Better Stack), a `git-data-cutover.yml` dry run passes the git-data-auth hop with both hops pinned (the step-4 reading above), and the pin-fault query prints nothing after the next session end. Catch-up: the store catches up at each workspace's next session end, which force-pushes every head and tag; commits made in the window exist only on the web host until then, and a web redeploy before that can discard them. The rule re-pages at most every 4 h per issue; run the pin-fault query after resolving. |
| The pin read failed | `verdict=git_data_host_key_unavailable reason=<word> rc=<n>` (exit 5; the same reason words as `flag_read_failed`, e.g. `auth_invalid`, `forbidden`, `network`) | The same token and read as the flag; handle it like `flag_read_failed`. Re-dispatch once; a repeat means the `DOPPLER_TOKEN_PRD` token needs replacing. |
| A committed pin file is malformed | `verdict=ssh_config_refused reason=pin_refused` (the bridge's generator, `write-ssh-config.sh`; the line above it names the alias) | A defect in `apps/web-platform/infra/bastion-ssh-host-key.pub`, `web-1-ssh-host-key.pub` or web-2's on the dispatched ref, or a malformed git-data pin that slipped past the precheck. Fix the pin file in a reviewed PR (bastion: `bastion-host.md`, "Capturing the bastion pin, and a birth"; web-1: "Re-capturing web-1's host key"). |
| **L7 host identity** — a hop presented a key other than its pin | `role=<web\|git-data-jump\|git-data-auth> verdict=host_key_mismatch reason=changed` | Rule out L3 and L7 auth first, then follow "Host-key mismatch (H4)" below. The app's own `pin_fault=host_key_mismatch` (#8572) is read from ssh stderr, which is the same text an absent or unwritable known_hosts file produces under `StrictHostKeyChecking=yes`, so confirm with this precheck before treating it as a changed key. |
| **L7 host identity** — no pin for the alias | `verdict=host_key_mismatch reason=unknown` | A configuration bug (a typo'd `HostKeyAlias` or an empty known_hosts file), not an attack signal. Fix the workflow in a reviewed PR. |
| **L7 host identity** — the host offers no key of the pinned algorithm | `verdict=host_key_mismatch reason=alg` | web-1 must offer ECDSA-P256; the bastion and git-data ED25519. For git-data, the boot proof should have failed the replace first: read its `stage:sshd_config` events. Then follow "Host-key mismatch (H4)". |
| The `prd` read token is empty | `verdict=flag_token_absent` (exit 5) | The `DOPPLER_TOKEN_PRD` repo secret is unset or not passed to this run. Restore it, then re-dispatch. |
| The flag read failed | `verdict=flag_read_failed reason=<word>` (exit 5) | `network`: re-dispatch. `auth_invalid`, `forbidden`, `config_not_found`, `scope_mismatch`: the token behind `DOPPLER_TOKEN_PRD` is revoked, lacks `prd` read, or resolves another config; replace it, then re-dispatch. `unknown`: re-dispatch once, then open an issue. |
| The flag is already on | `verdict=flag_already_true` (exit 5) | **Incident.** See "Flag already on" below. |
| The store root is not mounted on a device | `probe=store-mounted verdict=old_store_unmounted` (exit 5) | Read the host's git-data boot events in Sentry before anything else; both volumes are retained. **Before** the step-3 replace this means the plaintext volume did not mount, and the remedy is to re-dispatch the replace. **After** it, the mapper did not mount, which is a boot FATAL: follow "If the fresh host fails a boot check after step 3" and do not re-dispatch a replace first. |
| **Configuration fault** — an unsafe configured path | `probe=config verdict=probe_failed reason=arg_root\|arg_subdir\|arg_marker\|arg_mapper\|arg_wrapper` (exit 5) | Nothing was dialed and the value was not printed. `OLD_ROOT`, `REPO_SUBDIR`, `STORE_VERIFIED`, `LUKS_MAPPER` or `TRANSPORT_WRAPPER` reached the script with an unsafe value: the workflow sets none of them, so something (a workflow `env:` or a `$GITHUB_ENV` write in an earlier step) injected it. Do not re-dispatch; find and remove the injection in a reviewed PR. |
| **Incident, served device wrong** — the store root is served by something other than the LUKS mapper | `probe=store-on-mapper verdict=store_not_on_mapper` (exit 5) | The ADR-239 render cannot produce this. The wrappers refuse on the same device check, so every erasure is refused: sweep Sentry for the Art. 17 refusals with the query under "Store not empty" (step 3), and escalate to the CLO if an Art. 12(3) deadline is at risk. Read the current instance's boot_complete line and its `stage:bootstrap` events first, then follow "If the fresh host fails a boot check after step 3". Never re-dispatch a replace before that read. |
| **Wrappers refusing now** — the bootstrap's store marker is missing, or the filesystem has no UUID | `probe=store-verified verdict=store_unverified reason=no_fs_uuid\|marker_absent` (exit 5) | Every provision, erasure and push is refusing on the host. Sweep Sentry for the Art. 17 refusals it opened, with the query under "Store not empty" (step 3), then follow "If the fresh host fails a boot check after step 3". `no_fs_uuid`: the mounted filesystem reports no UUID. `marker_absent`: the marker is missing, empty or not a file; a boot FATAL removes it, so read the boot events. |
| **Tampering signal** — the marker names another filesystem | `probe=store-verified verdict=store_unverified reason=marker_mismatch` (exit 5) | Every wrapper refuses. With a matching boot FATAL (a mapper reopened on another volume, a writer defect), route as "Wrappers refusing now". With **no** boot FATAL it is a Breach-triage trigger: open an incident first, and do **not** replace the host until the incident releases it: a replace destroys the host and rewrites the marker, which is the evidence. Host-key step 5 resumes only after the incident closes, by its step-5.3 rule. |
| **Frozen** — the freeze sentinel exists | `probe=store-verified verdict=cutover_frozen` (exit 5) | Since #8211 PR2 the sentinel carries `writer=<lineage> at=<epoch>` provenance and the cutover is its only writer/clearer. A `cutover_frozen` outside a dispatched flip is an incident (from the PROBE step it means the pre-flight found a held sentinel, which the proof refuses too, so clear it with `mode=unfreeze` and the writer's lineage, not `mode=proof`): provision, remove, the transport wrapper and pre-receive all refuse (gc does not read it). The sentinel's `writer=` names the lineage `cutover-<run_id>` — the Actions run that wrote it (a refused freeze log line already prints it; the writer is also recoverable without SSH by finding the flip run whose `freeze` step last ran: `gh run list --workflow git-data-cutover.yml --limit 20`). If that run is dead, dispatch `mode=unfreeze -f lineage=cutover-<dead run id>` — the lineage input names the sentinel to clear. If the run is only FAILED mid-window, `gh run rerun --failed <run-id>` reuses its lineage (resume arm A tolerates the sentinel). Escalate a foreign/unattributed sentinel to the CLO, because the Art. 12(3) clock runs. |
| **Store session could not be answered** — the store-verified stage | `probe=store-verified verdict=probe_failed rc=5\|6\|16\|96` (exit 5) | `rc=5`: `findmnt` could not read the store's source or its filesystem UUID; re-dispatch once, a repeat is an incident. `rc=6`: the store source is not the one the first probe read — it changed or something is mounted over it. That is not transient: open an incident, and discharge nothing until it explains the change. `rc=16`: `head` could not read the marker; re-dispatch once, a repeat is an incident. `rc=96` (the probe's `verified-only` pre-flight): the answer was empty, not a count, or carried extra lines, so nothing was proven; open an incident and discharge nothing. Other `rc` values read as in the last row below. |
| **Store session could not be answered** — the store-empty stage | `probe=store-empty verdict=probe_failed rc=3\|4\|7\|8\|9\|96` (exit 5) | Every store-verified fact held, then the count could not be taken. `rc=3`: `repositories` is a dangling symlink or not a directory. `rc=7`: it is missing (the bootstrap always creates it). `rc=8`: its containing mount is not the store root, so a second mount is hiding what lies under it. `rc=9`: `readlink`/`stat` could not resolve it. `rc=4`: `find` failed. `rc=96`: the count answer was malformed. None of these is transient and an empty store produces none of them: open an incident, and discharge nothing. |
| The store holds repositories | `probe=store-empty verdict=store_not_empty` (exit 5) | **Incident.** See "Store not empty" below. Since #8211 PR2 this counts every entry under `repositories/` (the bootstrap's `_repo_count` rule), not only `*.git`. One exception: the `proof` that [the rehearsal run sheet](#before-the-first-flip-the-rollback-rehearsal) dispatches at R6 BEFORE the Level 2 deletion is expected to read this verdict and is not the incident; the `proof` after the deletion is. |
| A probe could not be answered | `probe=store-mounted verdict=probe_failed rc=<n>`, or any probe's `rc=124\|255\|141` (exit 5) | `rc=124`: the 30 s bound expired; re-dispatch. `rc=255`: ssh transport failed; read the heartbeat, then re-dispatch. `rc=141`: the answer was larger than the cap. `rc=96` from store-mounted: the answer did not match the expected pattern; re-dispatch once, then open an incident. No `rc` from store-on-mapper or store-verified: the first probe left nothing to compare; re-dispatch once. The re-dispatch advice in this row does not apply to the `wipe-assert` probe (the wipe modes): read its `rc` under 'Wipe, host — the session could not be answered', and a re-dispatch of any dispatch that runs the listing (`wipe_check` or `wipe`) needs a new CLO addendum. |
| The pre-receive fence is not intact | `probe=fence-shape verdict=fence_not_intact reason=hooks_dir_absent\|hooks_dir_owner\|hook_absent\|hook_owner\|hooks_parent_writable\|hook_not_runnable_by_git\|hooks_path_mismatch\|transport_pin_mismatch\|hooks_wrong_source` (exit 5) | **Incident first.** A root-owned path or mount changed on git-data (before post-merge host-key step 3, on a host whose SSH key was not yet pinned, #7226). Capture the run's annotations and its `probe-stderr:` lines (`gh run view <run-id> --log`), then open an incident (Breach-triage trigger). Then dispatch `apply-web-platform-infra.yml` with `apply_target=git-data-host-replace`, which re-runs the bootstrap; the pre-cutover replace plus `GIT_DATA_LUKS_KEY` rotation (ADR-220 D6) is still required afterwards on a store that has never been flipped (after a flip the rotate is refused, see the D6 section). The bootstrap FATALs at boot on the ownership, executable and `core.hooksPath` facts; it does not check the device, the parent directory, the wrapper pin or the `git` user's access. The words:<br>`hooks_dir_absent` — the hooks directory is missing or is a symlink. A symlink survives a replace (the volume is retained), so remove it in the incident first.<br>`hooks_dir_owner` — the hooks directory is not `root:git 750`.<br>`hook_absent` — `pre-receive` is missing, a symlink, not a regular file, or not executable.<br>`hook_owner` — `pre-receive` is not `root:root 755`.<br>`hooks_parent_writable` — the hooks directory's parent is not root-owned, or is group/other-writable.<br>`hook_not_runnable_by_git` — the `git` user cannot read and execute `pre-receive` (group membership, an ACL, a denied traversal). Git would skip the hook and accept the push.<br>`hooks_path_mismatch` — the effective system `core.hooksPath` is unset or names another path.<br>`transport_pin_mismatch` — the installed transport wrapper no longer pins pushes to the serving hooks directory.<br>`hooks_wrong_source` — the hooks directory or `pre-receive` is on a different device from the store. |
| The fence probe could not be answered | `probe=fence-shape verdict=probe_failed rc=5\|16` or `reason=arg_root\|arg_source\|arg_serving\|arg_wrapper` (exit 5) | `rc=5`: `findmnt` could not resolve a fence path's device. `rc=16`: an instrument on the host failed; the `probe-stderr:` lines in `gh run view <run-id> --log` name which (`stat`, or `git config` exiting above 1). Re-dispatch once; if it repeats, dispatch `git-data-host-replace`, since an instrument failing on a bootstrapped host is itself drift. `reason=arg_root\|arg_source\|arg_serving\|arg_wrapper`: the probe was called with an empty or unsafe argument. That is a code or configuration fault: do not re-dispatch, fix the caller. Other `rc` values read as in the row above. |
| The app container cannot write its worktree root | `probe=container-probe verdict=worktree_root_not_writable` (exit 5) | **Scope of every `container-probe` row:** the probe runs ONLY on the flip's proof step (the workflow sets `CONTAINER_PROBE=1` there; any other `mode=proof` prints `container probe: skipped` and reads `clear` without it, because the proof after a rollback redeploy must not read a container that may be mid-recreate with its egress path intentionally unused). It covers web-1 ONLY (the roster; web-2 has no SSH ingress): web-2's container egress, env drift and image version are NOT covered, and it reads the container running NOW, before the flip's own redeploy. Read from INSIDE the running app container as uid 1001 (`docker exec -u 1001:1001`, #8211 PR-E): a directory could not be made in `WORKTREE_ROOT` (default `/var/lib/soleur/worktrees`). The image owns that directory since PR-E (its Dockerfile creates it and gives it to 1001). This verdict means the served image predates that fix, or `WORKTREE_ROOT` is overridden in Doppler `prd` to a path the image does not own. Nothing was changed on any host and no flag was written. Deploy the fixed image (or remove the override), wait for the deploy to finish, then re-dispatch. The static twin runs earlier, on the checkout, and only on a flip or a `true` write: the precheck's `WORKTREE_ROOT_WRITABLE present\|absent\|unknown` line, which refuses unless it reads `present`, so a flip reaches this probe only with an image that owns the directory. |
| The app container cannot reach git-data | `probe=container-probe verdict=container_egress_blackhole reason=timeout\|refused` (exit 5) | From inside the app container the transport ssh to the git-data address got no answer (`timeout`) or was refused (`refused`, which includes no route and network unreachable), while web-1's own SSH reaches it: the access gate passed in this same run. This is the container-egress blackhole of the 2026-10-24 flag-on rehearsal: the host's path to git-data is not the container's. The probe asked the transport wrapper for a repository that cannot exist, so it changed nothing on git-data. Fix the egress rules for container-originated traffic to the git-data address in a reviewed PR (the egress firewall arm and its enforce probe), deploy, then re-dispatch. No flag was written. |
| The image does not own the worktree root (static gate, before any host is dialed) | the flag precheck prints `WORKTREE_ROOT_WRITABLE absent` and refuses `verdict=worktree_root_writable_absent` (exit 5), on `mode=flip` | The checked-out `apps/web-platform/Dockerfile` does not, in its final stage and before `USER`, `mkdir -p` the resolver's default worktree root and `chown` it to 1001 afterwards (a comment, a dead `false &&` chain, a later `rm` of the directory or a chown before the mkdir all read as absent). Land the Dockerfile fix on `main`, let the release deploy it, re-dispatch. Nothing was written. |
| The static gate could not read its inputs | `WORKTREE_ROOT_WRITABLE unknown`, `verdict=worktree_root_writable_unknown` (exit 5) | The Dockerfile or `server/worktree-root-default.ts` was unreadable in the checkout, or its `WORKTREE_ROOT_DEFAULT` literal could not be parsed. Never read as absent. A checkout or a refactor fault: fix the code, do not re-dispatch. |
| The flag write was refused for the same reason | `verdict=worktree_root_writable_absent` or `worktree_root_writable_unknown` from the write step (`FLAG_WRITE_VALUE=true`), exit 5 | The `true` write re-checks the static gate (a `false` write, the rollback's, never does). Same remedy as the two rows above; doppler was not called. |
| The container probe could not be answered | `probe=container-probe verdict=probe_failed reason=scratch\|transport_env_absent\|key_shape\|auth_refused\|host_key\|ssh_unrunnable\|ssh_closed\|unclassified\|bad_answer\|arg_body` or `rc=<n>` (exit 5) | `transport_env_absent`: the container's environment lacks one of `GIT_TRANSPORT_SSH_PRIVATE_KEY`, `GIT_DATA_SSH_HOST_KEY`, `GIT_DATA_SSH_HOST` (Doppler `prd`, read when the container was created), or the host is not a dotted address; set them in `prd` and deploy so a new container reads them. `key_shape` (#8211 PR-G): before any dial, the transport key as the container holds it is not a parseable key file (fewer than 3 lines, or `ssh-keygen -y` refuses it; without `ssh-keygen` only the `BEGIN`/`END` lines are checked). Nothing was dialed, so this is NOT a key rotation case. Doppler stores `GIT_TRANSPORT_SSH_PRIVATE_KEY` (and the provision and remove keys) as a multi-line value, but `ci-deploy.sh` loads `prd` with `doppler secrets download --format docker` and `docker --env-file`, which collapses it to one line with literal backslash-n pairs. The probe and the app both repair that form (the probe's POSIX-sh transform and `server/git-data-key.ts` do the same thing: a value with no real newline that contains a literal backslash-n gets each pair replaced by a newline). So `key_shape` after this fix means the value in `prd` has an unparseable shape some other way (truncated, a paste of the wrong secret, an encrypted key, quotes around the value); it is NOT a rotation signal. The three keys are Terraform-owned `doppler_secret` resources (`apps/web-platform/infra/git-data.tf`), so the remedy is to re-apply, or taint and re-apply, the affected `doppler_secret` through the Terraform apply workflow (`apply-web-platform-infra.yml`) and deploy so a new container reads it; never a hand edit of the value in Doppler. Before this fix the same fault read as `auth_refused` (rehearsal-2 flip run 40305860011). `auth_refused`: git-data answered and refused a well-formed transport key; read the host-key and key rotation sections before anything else. `host_key`: the pinned key in `prd` does not verify against what answered; that is the pin-fault path, not an egress fault. `scratch`: the container could not create a scratch directory. `bad_answer`: the body exited 0 without its one-line answer, so nothing counts as proven. `ssh_unrunnable`: `ssh` or `timeout` could not be run in the container (exit 126 or 127), an image fault, not a network one: the served image lost its ssh client. `ssh_closed`: the endpoint closed or reset the connection, so it answered at the TCP level and the egress path is not a blackhole; read the git-data host's sshd and wrapper logs. `unclassified`: the dial failed with text the probe does not classify; re-dispatch once, then open an incident. `rc=1\|125\|126`: `docker exec` itself failed (no such container, or a stopped one); `rc=255\|124`: web-1's SSH or the 90 s bound failed; re-dispatch once. `reason=arg_body`: the probe body is missing beside the script, a packaging fault: do not re-dispatch. |
| A stale invocation asking for a real mode | `verdict=real_cutover_unreconciled` (exit 5) | Nothing to do — the PR1 variable vocabulary (`DRY_RUN`/`ROLLBACK`/`CONFIRM_WIPE`) is superseded by `MODE`. Dispatch `git-data-cutover.yml` with the `mode` input instead. |
| Wrong mode/confirm pair, or a `lineage` input on a non-unfreeze mode | the confirm step exits 1 on `confirm token mismatch` / `lineage is only valid with mode=unfreeze` | `confirm` must equal the mode's token exactly; `lineage` is meaningful only under `mode=unfreeze` (it names a stranded sentinel's writer). |
| Precondition: liveness of the git-data host is not proven | `verdict=liveness_unproven` | One of: the `soleur-git-data-host-prd` heartbeat is not `up` (or its name matched !=1 monitor), the heartbeat read failed, the warehouse read failed, or no `state=ok` liveness row on `host_name=soleur-git-data` is strictly newer than the newest `boot_complete` and under 900s old (verdict basis in the refusal: `no_ok_row`/`no_boot_row`/`bad_age`/`stale`/`pre_boot`). Every unreadable read refuses — a dark host is never a live host. Re-read with the Private-NIC readiness read and `scripts/betterstack-query.sh`; wait for the liveness timer's next emit (10 min) or fix the emit path, then re-dispatch. Nothing was written before this refusal. |
| Precondition: the #8209 Tier-B seam is not seeded | `verdict=precondition_8209_open` | Set `DOPPLER_TOKEN_INFRA_PRIVILEGED` on the environment (ADR-241 R7), then re-dispatch. |
| Precondition: the pin-fault Sentry rule is not live | `verdict=pin_fault_paging_absent` | The read is live (`SENTRY_ACTIONS_RO_TOKEN`, `https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/workflows/1310055/`), not inferred. The remedy line names the cause. `SENTRY_API_HOST is not the pinned org host` means fix that repo secret (nothing was sent). `workflow GET returned HTTP <code>`: 401 or 403 means fix the token, 404 means the workflow id changed (a terraform recreate of the rule gives a new id: update it here and in the workflow), 301 or 000 means the host or the network is wrong. `is not the enabled git-data-host-key-pin-fault rule` means the id, the name or the `enabled` flag differs: enable the rule. |
| Precondition: the new-sessions pause is not on | `verdict=pause_not_on` | The last step of the flip preconditions reads the control's reporter line from Better Stack for both hosts over a 2-minute window and found a row reading `new_sessions_paused=0` (a session could have been admitted). Turn the pause on and read it back (the owner's `flip.sh new-sessions-paused prd on`), wait 2 minutes so every row in the window reads 1, then re-dispatch. Nothing was written before this refusal. |
| Precondition: the new-sessions pause could not be read | `verdict=pause_unread` | No row for a host is under 75 seconds old, a host has no row in the window, a value is not a clean integer, the answer was `truncated` (a full 200-row answer: the read is refused rather than trusted, and is not retried), or the Better Stack read failed. The remedy line names which. A dark reporter reads as unread, never as paused. Re-read the control line by hand (`scripts/betterstack-query.sh`), fix the reporter or the credential, then re-dispatch. Nothing was written before this refusal. |
| Precondition: no completed `git-data-host-rotate` | `verdict=d6_replace_stale` | Only if no run of `git-data-cutover.yml` executed the `Write GIT_DATA_STORE_ENABLED` step (store never flipped): dispatch `apply_target=git-data-host-rotate confirm=ROTATE-GIT-DATA` off `main` ([above](#the-d6-rotate-dispatch-before-the-flip)). Otherwise do NOT dispatch it (the guard refuses and a rotate would destroy the only copy): see [When a rotate is needed after the flip](#when-a-rotate-is-needed-after-the-flip-10175). A plain replace cannot discharge D6 — it re-mints no LUKS key. |
| Precondition: the newest rotate attempt did not complete | `verdict=d6_last_rotate_failed` | The newest `git-data-host-rotate` attempt (the run id is in the remedy line) failed, was cancelled or timed out after its apply began, so host and key state are uncertain, and an older success does not discharge D6. Read it with `gh run view <id> --log-failed` and the sections above, repair, and dispatch a fresh rotate; only a newer successful rotate supersedes it. The block is sticky: its only exits are a newer successful rotate or the failed run aging out of the 100-run window; re-running the failed run is a risky exit, not a safe one (a re-run that completes stamps but re-executes the destructive apply; one refused at the plan gate hides the failure from the gate), and a fresh dispatch refused at its precondition reads `skip` (inferred from the run record shape) and does not supersede it. There is no bypass input and no passphrase-loss recovery path is defined for this host, so a refused re-rotate is read from that run's precondition line, not worked around. |
| Precondition: a replace or rotate run is still going | `verdict=d6_rotate_in_flight` | A `git-data-host-replace`/`-rotate` run (id in the remedy line) is running, queued or waiting for approval, or is a non-complete run that does not list the job yet, so its target cannot be read. Re-dispatch the flip when it completes. Cancel it only if `gh run view <id> --json status` reads `waiting` (a stale approval request); never cancel an `in_progress` run, since cancelling mid-apply can leave the host destroyed. |
| Precondition: run state could not be read | `verdict=d6_run_unreadable` | `gh run list`/`gh run view` failed, returned nothing or an unparseable body, or the stamp library could not be loaded from the checkout. Nothing was concluded; run `gh run view <id> --json jobs` for the id in the remedy line to see why, then re-dispatch the flip. A listed run whose `gh run view` keeps failing strands the flip until a newer successful rotate exists; there is no bypass. |
| Precondition: a web deploy is in flight | `verdict=deploy_in_flight` | Wait for `web-platform-release.yml` to settle; a mid-flip env rebake would be an unattributed cutover. |
| Precondition: running image below the emitter floor | `verdict=live_image_stale` | `/health` reports a release older than `vars.GIT_DATA_EMITTER_FLOOR` — the `git_data_store=` emitter is not live, so a flip could not prove itself. |
| A host never reported the flag's new value | `verdict=deploy_assert_failed` | The `git_data_store=<value>` emit never landed in Better Stack within the poll window — the finalizer has already unwound; reconcile the emit path before re-dispatching. |
| The flag-write seam failed | `verdict=flag_write_credential_absent`, `flag_write_failed`, `flag_write_readback_failed`, `flag_write_value_invalid`, `flag_mode_invalid` (exit 5) | The write seam refused or its read-back disagreed — the flag state is printed in the run's own verdict line; reconcile in `prd` before re-dispatching. `nothing_to_rollback` short-circuits a rollback when the flag is already off. A **rollback** whose flag-off write landed but whose read-back failed leaves the fleet on the old env (the finalizer's rollback arm does not redeploy, and a second `mode=rollback` exits `nothing_to_rollback`): converge it with `mode=redeploy`. A **flip** whose write failed before it landed still runs the unwind (a flag-off write, then a redeploy of both web hosts, with the freeze held until it confirms, so Art. 17 erasures are refused and logged meanwhile). |
| The rollback could not clear the wipe soak anchor (#10297) | `verdict=cutover_at_clear_failed step=<read\|delete\|readback> reason=<auth_invalid\|forbidden\|config_not_found\|network\|unknown\|still_present>` (exit 5, from the `flag_write` step of `mode=rollback`) | The rollback deletes `GIT_DATA_LUKS_CUTOVER_AT` with the same `DOPPLER_TOKEN_GIT_DATA_FLAG` BEFORE it writes the flag off, then reads it back; any failure stops there, so `GIT_DATA_STORE_ENABLED` is still `true`, nothing was redeployed and the fleet is unchanged (a rollback has no freeze step, so the finalizer finds nothing to unwind). Re-dispatching `mode=rollback` is safe. The token's DELETE permission on `prd` is UNVERIFIED, so `step=delete` (`reason=forbidden` or `unknown`) is the expected first sight of a missing permission, and until it is read from a real run a rollback of a STAMPED flip stops here. **Fallback (R8, design-rollback-rehearsal section 6, an owner-gated production write):** the owner deletes `GIT_DATA_LUKS_CUTOVER_AT` in `soleur`/`prd` (Doppler dashboard, or `doppler secrets delete GIT_DATA_LUKS_CUTOVER_AT -p soleur -c prd --yes >/dev/null` with a token that may delete), reads it back absent, then re-dispatches `mode=rollback`. If an urgent rollback cannot wait for that, the owner sets the flag false by hand and dispatches `mode=redeploy`; that leaves the stamp, and with the flag `false` the wipe refuses `wipe_precondition_flag_not_true` (the interim rollback guard does not see a manual flag-off). Owner pre-step before the rehearsal rollback while real sessions can exist: delete `GIT_DATA_LUKS_CUTOVER_AT` by hand and read it back absent (safe while the flag is still `true`: the wipe refuses `wipe_precondition_stamp_absent`), so the rollback takes the `cutover_at=absent` path and cannot be blocked by a missing DELETE; that forgoes measuring the permission, so record `cutover_at=cleared` from a later stamped rollback, or the R8 delete plus re-dispatch, as the evidence. A `reason=network` or `reason=unknown` read failure is re-dispatched, not escalated. The notify email for this run reads "no stranded freeze" and does not carry this verdict word: the verdict is in the run's `::error` annotation. If the clear succeeded and the flag write then failed, the flag is `true` and the stamp is absent: the wipe refuses `wipe_precondition_stamp_absent`, and a re-dispatch proceeds with `cutover_at=absent`. After a successful clear the cleared state (flag `false`, no stamp) selects the wipe `separated` variant, whose barriers are the run-record scan (`wipe_separated_store_dirty`: a flip and a rollback run both executed the flag-write step) and the on-host store-root count `store_root_repos=0`. A rollback that finds the flag already off is `nothing_to_rollback` and clears nothing, so a stamp left by a rollback that ran before this change stays until R8. |
| The redeploy tracker's verdicts | `redeploy_credential_absent`, `redeploy_tool_absent`, `redeploy_tag_unresolved`, `redeploy_status_unreadable`, `redeploy_baseline_unreadable`, `redeploy_dispatch_rejected`, `redeploy_peer_fanout_degraded`, `redeploy_terminal_failure`, `redeploy_timeout` | `track.sh` fails closed: the `/health` tag must resolve, a baseline `start_ts` must exist BEFORE dispatch, `ok_peer_fanout_degraded` means a peer did not swap (mixed fleet — reconcile before proceeding), `redeploy_timeout` is the per-callsite bound. |
| The finalizer's own unwind failed | `verdict=RECOVERY_FAILED` (pages) | A partial unwind — reconcile flag state in `prd`, `git_data_store=` on both hosts, and the sentinel (unfreeze lever above) before ANY re-dispatch. |
| Bridge/key/ssh_config setup refused | `verdict=ssh_config_refused reason=<ci_key_unreadable\|git_data_key_unreadable\|git_data_pin_absent\|out_path_invalid>` (the bridge's generator, which since #12867 J-a writes the one ssh_config both hops use), `verdict=doppler_token_absent`, `verdict=pin_write_failed` | Setup steps failed before any host call; each prints the missing piece. A repeat is a defect in the step, not a transient. |
| The cutover's `MODE` is not a known verb | `verdict=mode_invalid` (exit 5) | A defect or a stale caller; the verbs are `proof\|freeze\|unfreeze\|probe`. |
| A write verb ran without its lineage stamp | `verdict=lineage_absent` (exit 5) | `CUTOVER_LINEAGE` was unset or malformed — the workflow stamps `cutover-<run_id>`; an out-of-band invocation must set it explicitly. |
| Freeze found gc.service mid-run | `probe=freeze-gc-quiesce verdict=gc_active` (exit 5) | The one-shot gc was running; the freeze did not write. Wait for `git-data-gc.service` to finish (it is a timer-driven oneshot) and re-dispatch — never `systemctl stop` the service itself mid-flush. |
| Freeze found a sentinel another run wrote | `probe=freeze verdict=frozen_foreign` (exit 5) | A cutover run from another lineage holds the freeze. The sentinel's `writer=` field names `cutover-<run_id>`; if that run is dead, dispatch `mode=unfreeze -f lineage=cutover-<dead run id>` (the `lineage` input is the declared override — a fresh dispatch otherwise mints its own lineage and can only ever read the sentinel as foreign). If the writing run failed mid-window, `gh run rerun --failed <run-id>` resumes under the SAME lineage. |
| Freeze found an unparseable sentinel | `probe=freeze verdict=frozen_unattributed` (exit 5) | A sentinel with no `writer=/at=` fields is a host incident — nothing provisioned should write it. Do not remove it by hand; open an incident (Breach-triage trigger) and preserve the file as evidence. |
| A legacy lock was held mid-purge | `probe=lock-purge verdict=lock_held` (exit 5) | A provision was in flight past the sentinel check — the freeze sentinel is still written, but a `. <id>.init.lock` remained held. The purge stops rather than racing the writer; re-dispatch the mode once the provision lands, or remove the stale lock after confirming no provision holds it. |
| Unfreeze refuses the sentinel it found | `probe=unfreeze verdict=frozen_foreign` or `probe=unfreeze verdict=frozen_unattributed` (exit 5) | `frozen_foreign`: the writer lineage is not this run's — deliberate; a foreign lineage means another cutover's window. `frozen_unattributed`: the sentinel carried no provenance — a host incident, as in the freeze row. |
| The sentinel exists but cannot be READ | `probe=freeze verdict=frozen_unreadable` or `probe=unfreeze verdict=frozen_unreadable` (exit 5) | The file is present and its read failed — an I/O fault, distinct from `frozen_unattributed` (content present but unparseable). Re-dispatch once; a repeat is a host/filesystem incident on the serving volume. |
| Proof met a sentinel THIS run wrote | the `store-verified` probe reads `verdict=ok reason=resume_same_lineage` (a notice, not a refusal) | Resume arm A — `gh run rerun` on a flip that died after freezing reuses the run id, so the lineage matches and the (already-discharged) proof is skipped. Normal on a resumed flip only; on any other mode it cannot occur (a sentinel's writer is always a `cutover-<run_id>` that ran freeze). |
| Unfreeze found nothing | the `unfreeze` probe reads `verdict=ok reason=nothing_to_unfreeze` (a notice) | Convergent no-op — gc.timer is still restarted; nothing was held. |
| The sentinel could not be cleared | `verdict=FREEZE_HELD` (exit 5, a paging line — not a summary verdict) | The git-data hop (or the rm) failed while the sentinel may still be live: every store verb is refusing. This pages. First retry the clearing lever — re-dispatch `mode=unfreeze` (same lineage if the run is live; `-f lineage=cutover-<id>` when it is dead). A hop that cannot answer at all routes through the `git-data-host-replace` lever only after the incident is open — the sentinel does not survive a replace (the store device is re-created), so a replace is itself a clearing path, gated on served_repos=0. |
| The gc timer would not restart after the sentinel was cleared | `probe=unfreeze-gc-timer verdict=gc_timer_restart_failed rc=<n>` (exit **6**, after one immediate retry; notify word `GC_TIMER_STOPPED`) | The sentinel is already cleared and the store is writable; only gc stays stopped, so the verb fails loudly and nothing is stranded. The cutover is NOT unwound: the unfreeze step goes red, the probe and (in a flip) the stamp still run, the finalizer exports `gc_timer_stopped` and never `freeze_held`, and in a rollback it retries the timer once more. Recovery: re-dispatch `mode=unfreeze -f confirm=UNFREEZE-GIT-DATA` (no lineage input: the sentinel is gone). A **second consecutive** failure is a host incident, not a transient: read the host's events in Better Stack (`gc_timer=unarmed` at boot is a tolerated state that makes this repeat). `rc` 255 or 124 is transport, so the retry may succeed; another value is the unit itself. Separately, a flip whose flag write failed before it landed still runs the unwind (a flag-off write and a redeploy of **both** web hosts, bounded at 900 s; the freeze is held until the redeploy confirms, so Art. 17 erasures are refused and logged meanwhile), because the run marks the attempt before the write and cannot tell a landed write from one that did not; a failed write token then ends in `RECOVERY_FAILED` ("flag state unknown"). |
| The transactional probe could not provision | `probe=probe verdict=probe_failed reason=provision` (exit 5) | The provision wrapper refused or failed on a synthetic id post-flip — the provision path is broken under the real store, or the repositories directory is missing (the probe's store pre-flight does not check it). Read the remove-retry line and the host's provision events; do not re-dispatch the flip. |
| The transactional probe's push was refused | `probe=probe verdict=fenced_push_failed` (exit 5) | The CAS fence rejected a conforming push (valid `lease-gen`/`worktree-id`), or the push path broke. The store is populated but unfenceable — an incident; the probe's cleanup retry already ran. |
| The transactional probe could not finish | `probe=probe verdict=probe_failed reason=<repo_absent_after_provision\|scratch\|ref_not_landed>` (exit 5) | `repo_absent_after_provision`: the wrapper claimed success but no repo exists. `scratch`: the temp scratch setup failed. `ref_not_landed`: the push ran but the ref never landed — the fence accepted bytes the repo does not hold. All are host incidents. |
| The probe's erasure failed, or left the repo | `probe=probe verdict=remove_failed` or `probe=probe verdict=residue_left` (exit 5) | `remove_failed`: the remove wrapper errored mid-probe; the synthetic id may persist. `residue_left`: remove exited 0 but `<id>.git` still exists — the erasure path lies. Both are incidents; the residual id `cutover-probe-<run>` must be removed before the next proof (it trips `store_not_empty`). |
| The fresh host could not verify the retained plaintext volume | Better Stack / Sentry `stage:bootstrap` `FATAL: plaintext_unverified reason=<mount\|source\|journal\|umount\|snapshot>` | Since 2026-09-24 (#5274) the volume is set kernel read-only and read through a throwaway dm snapshot, never mounted itself. `source` = the device is not the plaintext volume (not a block device, LUKS, has holders or no sysfs entry, its device number changed, the snapshot's origin is another device) or the mount is not the snapshot, or `repositories` on the snapshot is not a real directory; `snapshot` = the read-only flag or the snapshot apparatus failed (journal geometry, loop, `dmsetup create`, an invalidated COW, a previous run's snapshot still present, unreadable sector counters); `mount` = the snapshot did not mount or its tree is unreadable; `journal` = the journal did not replay cleanly into the snapshot (still needs recovery, `with errors`, `errors_count` after replay differs from the volume's historical error count, or it moved during the count); `umount` = a transient device could not be torn down. **One `snapshot` FATAL is an incident, not a refusal:** `… was written or discarded (sectors a b -> c d)` means the retained volume's written- or discarded-sector counters moved during the read — open an incident (Breach-triage trigger) and route to the CLO; every other FATAL here wrote nothing. The FATAL detail carries `kernel=<overflow\|jbd2\|ext4-error\|none> cow=<used/total>`. No store marker exists, so every erasure refuses. A repeated journal-class FATAL on the production volume routes to the #8571 wipe decision and the CLO, never to another replace. Follow "If the fresh host fails a boot check after step 3". |
| The retained plaintext volume holds repository entries | `FATAL: plaintext_residue count=<n>` | **Stop.** The data is read-only on a retained volume. Escalate to the CLO, bump #8571 (copy mode) and block the wipe. Do not wipe or replace. See the residue paragraph in "If the fresh host fails a boot check after step 3". |
| The LUKS volume's `repositories/` is missing, not a directory, or unreadable | `FATAL: served_store_unverified rc=<n>` (`rc=2` = missing or not a directory, `rc=1` = unreadable, `rc=0` = non-numeric) | *(Supersedes pre-cutover `FATAL: luks_residue count=<n>` as of 2026-12-22, Ref #13989: post-flip populated LUKS volumes with numeric `served_repos >= 0` are admitted and emitted in `boot_complete`.)* No marker is written and the host serves nothing. Treat as a damaged mount or unexpected filesystem layout: open an incident and route to CTO/CLO before any erasure or wipe. |
| The pre-receive fence did not land on the mapper | `FATAL: fence_on_mapper=no`, and `boot_complete` `fence_on_mapper=no` | The hooks landed under the mountpoint instead of on the serving device, so a push would run an unfenced hook. No marker is written. Forward fix; follow "If the fresh host fails a boot check after step 3". |
| The boot erasure self-probe failed | `FATAL: erasure_probe=no`, and `boot_complete` `erasure_probe=no` | The bootstrap removed the marker before the FATAL, so the Art. 17 path is fail-closed rather than silently broken. Forward fix, and sweep and re-drive the refused ids; follow "If the fresh host fails a boot check after step 3". |
| **Wipe family** — the confirm step refused the input | a red run with NO email; the annotation reads `confirm token mismatch`, `volume_id must be 1 to 12 digits`, `origin_run must be the numeric id`, `origin_run is only valid with mode=wipe_finish`, `lineage is only valid with mode=unfreeze` or `a wipe-family run cannot be re-run` | Nothing was called and `started` stayed false. Fix the input and dispatch a NEW run; never "Re-run failed jobs" ([The wipe](#the-wipe-dl-2-10138--6897)). |
| **Wipe, precheck** — the flag, the stamp or the soak | `wipe_precondition_flag_not_true`, `wipe_precondition_stamp_absent`, `wipe_precondition_stamp_malformed`, `wipe_precondition_flag_unreadable`, `wipe_precondition_variant_changed` (W7b; the line carries `expected=` and `got=`), `wipe_precondition_variant_unreadable` (the precheck printed no `wipe_variant` line), `wipe_separated_store_dirty`, `wipe_separated_cutover_in_flight`, `wipe_separated_scan_unreadable` (the separated variant's run-record scan), `wipe_separated_store_root_populated`, `wipe_separated_store_root_unreadable` (the on-host store-root count), `wipe_precondition_soak_not_elapsed` (the line carries `floor_days` and `elapsed_s`), `wipe_stamp_read_failed` (the same cause words as `flag_read_failed`); in `wipe_check` the same word appears as `would_refuse=<word>` and the run continues | Nothing was called. Wait out the 7-day floor (the pinned constant is relaxed only by an ADR-239 amendment plus a CLO ruling), or fix the flag or the stamp; a read failure is handled like `flag_read_failed`. |
| **Wipe, precheck** — a rollback or legacy run after the stamp | `wipe_precondition_rollback_after_stamp`, `wipe_precondition_legacy_run_after_stamp`, `wipe_precondition_run_title_unparseable`, `wipe_precondition_run_list_unreaching`, `wipe_precondition_run_list_unreadable`, `wipe_runs_bad_args` | The interim stamp guard: a rollback (any conclusion) or a legacy-titled run on `main` after `GIT_DATA_LUKS_CUTOVER_AT` means the stamp no longer proves a soak. Escalate on #6897 and #10297 (the guard retires once the rollback arm's stamp clear is proven against the real token, #10297). `unreaching` and `unreadable`: the run list could not prove the window; re-dispatch once. |
| **Wipe finish** — the origin run does not qualify | `wipe_origin_run_unreadable`, `wipe_origin_run_title_mismatch`, `wipe_origin_run_workflow_mismatch`, `wipe_origin_run_not_main`, `wipe_origin_run_not_dispatch`, `wipe_origin_run_gate_not_success` | `origin_run` must be the original `mode=wipe` run (title exactly `git-data wipe <volume_id>`, a run of this workflow by name, `main`, `workflow_dispatch`, and its step `wipe_detach_gate` concluded `success`, or else its step `wipe_delete_gate` did). A `wipe_finish` run's own id never qualifies. Nothing was called. |
| **Wipe, tokens** — a provider token is missing or unusable | `wipe_readonly_token_absent`, `wipe_readonly_token_unusable`, `wipe_write_token_absent`, `wipe_write_token_unusable` | The read-only token `HCLOUD_TOKEN_READONLY` (from `prd_terraform`) or the Tier-B write token (from the loader) was empty or malformed. There is NO fall-back from one to the other. Nothing was sent; fix the secret and dispatch a new run. |
| **Wipe, identity** — the typed id is not the target | `wipe_volume_id_shape`, `wipe_volume_id_mismatch`, `wipe_target_is_luks`, `wipe_volume_count`, `wipe_luks_count`, `wipe_server_count` | The typed id must be the one volume the API lists under `soleur-git-data-store`, never the LUKS volume, with exactly one `soleur-git-data` server and one LUKS volume. Nothing was sent. `wipe_volume_id_mismatch` and `wipe_target_is_luks` are mistyped or stale ids: re-read the id and `wipe_check` again. Counts other than one are an incident to understand before any dispatch. |
| **Wipe, identity** — the volume is not in the expected place | `wipe_not_attached_to_current_host`, `wipe_volume_already_detached`, `wipe_volume_not_detached`, `wipe_label_mismatch`, `wipe_delete_protected`, `wipe_target_changed` | `wipe_volume_already_detached` (plain `wipe`): the volume is already detached, so this run detached nothing; notify `VOLUME_ALREADY_DETACHED` carries the finish command with the plain word `ORIGIN_RUN_ID` for the id of the wipe run that detached it (S3). `wipe_volume_not_detached` (`wipe_finish`): it is still attached, nothing was detached; a plain `wipe` is the path. `wipe_not_attached_to_current_host`: attached to another server, or the LUKS volume is not on the git-data server: stop. `wipe_label_mismatch`, `wipe_delete_protected`: not the volume this run was built for (a lifted protection is a Terraform change of its own, never lifted here). `wipe_target_changed`: the second provider read disagrees with the first; nothing was deleted. |
| **Wipe, provider reads** — a read could not be answered | `wipe_server_unreadable`, `wipe_luks_unreadable`, `wipe_volume_unreadable`, `wipe_protection_unreadable`, `wipe_actions_unreadable`, `wipe_clock_unreadable` (each prints the HTTP code or `shape`) | The answer was not the pinned shape (or the call failed); fail-closed. Re-dispatch once; a repeat is a defect or a provider incident. |
| **Wipe, finish** — the volume's action history | `wipe_detach_in_flight`, `wipe_detach_not_evidenced` (names `no_detach`, `attach_after`, `status_not_success` or `started_before_origin`) | `in_flight`: a provider action is still running; read again later. `not_evidenced`: the history does not show a successful detach started at or after the origin run, or shows any attach started at or after it (`attach_after`, also for the sequence detach, attach, detach). Nothing was called; record on #6897, the owner decides (a re-attach and re-detach after the origin run is not read as the origin's detach). |
| **Wipe, epoch** — the evidence is too old, or the record is wrong | `wipe_assertion_stale` (names `expired`, `future`, `unstamped`, `w7_unstamped` or `w4_expired`), `wipe_record_absent`, `wipe_record_invalid`, `wipe_record_volume_mismatch` | The host assertion is bounded to the detach and the provider re-read to the delete, and the verdict record is one file in the job's temp dir. A refusal in the marker step (the checks run first) writes nothing and reads as `WIPE_REFUSED_BEFORE_ANY_CALL`. The same bound is checked again inside the detach and the delete step, after their marker: a stale record caught there reads as `DETACH_ATTEMPTED_UNCONFIRMED` or `DELETE_ATTEMPTED_UNCONFIRMED` although nothing was sent (conservative), so read the volume first (S2, S4). Dispatch a new run; if the loader is repeatedly slower than the bound, that is a measurement for the CTO, not a bound to raise inline. |
| **Wipe, boot signal** — the evidence row | `wipe_boot_unreadable`, `wipe_boot_absent`, `wipe_boot_predates_server`, `wipe_boot_field_luks_mounted`, `wipe_boot_field_fence_on_mapper`, `wipe_boot_field_erasure_probe`, `wipe_boot_field_plaintext_empty`, `wipe_boot_field_served_repos`, `wipe_boot_field_plaintext_volume` | `unreadable`: the Better Stack read failed or a row was malformed; re-dispatch once. `absent`: the read answered and no row exists; after about 2027-01-12 (90 days from a row of 2026-10-14) that may mean retention was exceeded: route to the CLO ([Retention](#the-wipe-dl-2-10138--6897)). `predates_server`: the newest row belongs to an older server. `wipe_boot_field_<name>`: that field is not as required; `plaintext_empty` and `served_repos` are a STOP routed to the CLO, never a retry. `erasure_probe` is the boot self-probe of the repository-removal path on a synthetic id; it is not a statement about the retired volume. |
| **Wipe, host** — the store is not what it should be | the host verb refuses with one of the store words that the rows above define (the store root is not on the mapper, the freeze sentinel is held, or the store marker is missing, unbound or mismatched), or `wipe_mapper_read_failed`, `wipe_store_root_unreadable`, `wipe_device_still_attached` | The store words mean what their own rows above say. After the detach, a host verb refusal in that step with exit 5 and a word other than `probe_failed` (these words and the store words above) sets the job output `refusal` to `store_not_serving`, and the notify word is `STORE_NOT_SERVING_DO_NOT_FINISH`: do NOT finish, delete nothing, escalate on #6897 (S3b). `probe_failed` (the read did not answer) and an access refusal (exit 3) set no refusal: see the row "Wipe, host — the session could not be answered" and S3c. |
| **Wipe, host** — the device is not the retired volume | `wipe_device_absent`, `wipe_device_not_block`, `wipe_device_is_luks_backing`, `wipe_device_luks_or_unknown`, `wipe_luks_identity_mismatch` | The by-id device of the typed id is missing, not a block device, the LUKS mapper's backing device, LUKS or of unknown type, or the LUKS volume is not the mapper's backing. **Stop.** Nothing was sent. These are wrong-volume signals: escalate on #6897 before any retry. |
| **Wipe, host** — the device is in use or was written | `wipe_device_mounted`, `wipe_device_has_holders`, `wipe_snapshot_present`, `wipe_device_open`, `wipe_device_active`, `wipe_device_written`, `wipe_ro_flag_lost` | The retired device must be unmounted, held by nothing, with no leftover host-local device-mapper snapshot or open handle, quiescent, never written since enumeration (written and discarded sectors both exactly 0 over 2 s) and kernel read-only. `wipe_ro_flag_lost` after a host reboot is the [reboot dead end](#the-wipe-dl-2-10138--6897): route to the CLO. The `_after` reasons (on the probe-stderr line only: `ro_flag_lost_after`, `holders_after`, `holders_unreadable_after`, `origin_written_during_listing`) are a fault during the listing (this reading does not rule out a reboot): route to the CTO, as under 'Reading the exit-34 line'. Neither reading releases anything: the refusal stands. `wipe_snapshot_present` or `wipe_device_has_holders` after a failed run: see Last-resort diagnosis in the wipe section. `snapshot` in these words always means the transient host-local device-mapper snapshot, never a provider-side snapshot or backup. |
| **Wipe, host** — the instance or the boot generation | `wipe_instance_mismatch`, `wipe_boot_generation_mismatch` | `wipe_instance_mismatch`: the host's instance id is not the Hetzner server id (H9, UNVERIFIED until `wipe_check` has run). `wipe_boot_generation_mismatch`: the host booted after the evidence row (`host_booted_after_row`) or the row is outside the 3600 s boot window (`row_outside_window`): the reboot dead end, route to the CLO. |
| **Wipe, host** — the listing | `wipe_boot_layout_signal_absent`, `wipe_boot_layout_signal_offlist`, `wipe_boot_layout_signal_unparseable`, `wipe_snapshot_teardown_failed`, `wipe_plaintext_not_empty` | The listing (`mode=wipe_check` and `mode=wipe`) reads a host-local read-only device-mapper snapshot (RAM copy-on-write) and reports per-type counts; it could not be taken (`absent`; the same word carries a failed read of the top-level `hooks` directory, from the merge of the 2026-10-19 change (PR #10523), which adds the four `hooks_` words that are on the probe-stderr line only: a failed read of `hooks` after an off-list entry was already seen; refusal stands, route to the CTO, do not treat as clear), found an entry outside the path-typed allowlist (`offlist`: the verdict word and the closed field list of 'Reading the exit-34 line', route to the CLO), could not be parsed (`unparseable`), or found content under `repositories/` (`wipe_plaintext_not_empty`: STOP, route to the CLO, bump #8571). `wipe_snapshot_teardown_failed` outranks every other word: the host-local snapshot may still stand; do not re-dispatch. |
| **Wipe, host** — the session could not be answered | `probe_failed` with `rc=16`, `rc=96`, `rc=124`, `rc=141` or `rc=255`, or an argument word beginning `arg_` | `16`: an input, read or instrument failed on the host (the `wipe-assert:` stderr line names a fixed reason). `96`: the answer did not match the phase's fixed shape. `124`: the bound expired (300 s with the listing, 240 s for `clear`, 90 s otherwise); the local timeout does not signal the remote, so wait about two minutes before re-dispatching, because a still-running listing can leave its host-local snapshot standing (a later run then refuses `wipe_snapshot_present`; see Last-resort diagnosis). `141`: the answer was larger than the cap. `255`: the ssh transport failed. **Before the detach (the pre-detach read): nothing was sent;** re-dispatch once, then escalate. **After the detach: the volume IS detached,** this is S3c (the email reads `VOLUME_DETACHED` from a `mode=wipe` run), and the right action is `wipe_finish` (it repeats the read before any delete), not a plain re-dispatch of `wipe`. A wait-and-re-dispatch or "re-dispatch once" in this row is not a standing permission: a re-dispatch of any dispatch that runs the listing (`wipe_check` or `wipe`) from this row needs a new CLO addendum. |
| **Wipe, loader** — the Tier-B credentials | the loader step is red, or `wipe_loader_not_tier_b` | Raised before the detach marker, so nothing was sent (`WIPE_REFUSED_BEFORE_ANY_CALL`). The loader runs once with only the Tier-B token; a missing token fails closed. Dispatch a new run after fixing the environment secret. |
| **Wipe, detach** — the provider refused or did not confirm | `wipe_detach_rejected` (a 4xx), `wipe_detach_not_confirmed` (the POST outcome, the poll or the final server check was unconfirmed; the poll follows the one accepted action for up to 90 reads or 240 s, whichever ends first, and never sends the POST again) | `rejected`: the provider answered 4xx, read the volume (S2). `not_confirmed`: the detach may have been accepted and the helper never re-sends. The phase is `detach_attempted`: notify `DETACH_ATTEMPTED_UNCONFIRMED` (S2). |
| **Wipe, delete** — the provider refused or did not confirm | `wipe_delete_not_found`, `wipe_delete_rejected`, `wipe_delete_unconfirmed` | `not_found` (404 at the DELETE): the provider API does not list that id (deleted by something else, or the id is wrong); read first (S4, S5). `rejected` (4xx, 423 while attached): not deleted. `unconfirmed`: the DELETE may have taken. The phase is `delete_attempted`: notify `DELETE_ATTEMPTED_UNCONFIRMED` (S4). |
| **Wipe, read-back** — the end event disagrees | `wipe_readback_unreadable`, `wipe_readback_still_exists`, `wipe_readback_name_still_listed`, `wipe_readback_luks_missing`, `wipe_readback_luks_detached` | The read-back needs 404 by id, nothing listed by name and the LUKS volume still the one attached. `unreadable`: re-read read-only (S4). The other four are S5, an incident: never dispatch another delete until the cause is understood. |
| **Wipe, helper** — setup | `wipe_library_missing`, `wipe_scratch_unavailable`, `wipe_usage` | The helper could not load its bearer library or a scratch file, or was called with a wrong verb or option. A defect in the step or the checkout, not a transient. |
| **Wipe, notification** — no marker was written | `WIPE_REFUSED_BEFORE_ANY_CALL`, `WIPE_STATE_UNKNOWN`, `WIPE_CHECK_FAILED` | S1a, S1b and the `wipe_check` failure (no volume or provider state changed; a killed listing may leave a throwaway snapshot, see `snapshot_clear`) ([failure states](#the-wipe-dl-2-10138--6897)). `WIPE_STATE_UNKNOWN` also covers an unrecognised phase value, a rejected or expired environment approval and a lost runner. No wipe word carries the unfreeze remedy. |
| **Wipe, leftover snapshot** — `snapshot_clear` or a `wipe_check` that met a leftover | `wipe_snapshot_not_ours` (the leftover does not match what the listing makes: another origin, a persistent snapshot, a mount or COW outside the pinned directory, or two mounts), `wipe_snapshot_present` (a leftover blocks a `wipe_check` or `wipe`), `wipe_device_open` (a process holds the snapshot open), `wipe_snapshot_teardown_failed` (a removal step failed) | On a refusal of `wipe_snapshot_not_ours` or `wipe_device_open` nothing was removed; after `wipe_snapshot_teardown_failed` some removal steps may have run and the snapshot may still stand (do not re-dispatch `wipe`; dispatch `snapshot_clear` once). `snapshot_clear` answers `absent` when the snapshot name is gone; an orphaned loop device or RAM copy-on-write file left by a run killed between two of its steps is not reported (RAM only; it does not block `wipe_check`). `wipe_snapshot_present` is cleared by an owner-named `snapshot_clear`; `wipe_snapshot_not_ours` is not: escalate to the owner with the run log; this runbook never removes that snapshot. |
| **Wipe, notification** — a marker was written | `DETACH_ATTEMPTED_UNCONFIRMED`, `VOLUME_DETACHED`, `DELETE_ATTEMPTED_UNCONFIRMED`, `DELETE_SENT_UNCONFIRMED`, `VOLUME_DELETED_TEARDOWN_FAILED` | S2, S3, S4 (twice) and S6. The first two and the delete words carry the `wipe_finish` command; its `origin_run` is the original `wipe` run (the plain word `ORIGIN_RUN_ID` in any email but a `mode=wipe` run's, whose own id is the origin). |
| **Wipe, notification** — a `snapshot_clear` run failed | `SNAPSHOT_CLEAR_FAILED` | No volume was detached or deleted. Read the failing step in the run log; a leftover may still be present. |
| **Wipe, notification** — a refusal after the detach, or an already-detached volume | `STORE_NOT_SERVING_DO_NOT_FINISH`, `VOLUME_ALREADY_DETACHED` | S3b: do NOT dispatch `wipe_finish`; escalate. `VOLUME_ALREADY_DETACHED`: this run detached nothing; if a wipe run detached the volume, finish with the command in the email after replacing `ORIGIN_RUN_ID` by that run's id. |
| **Refs assert (FAILED)** — no repository | `refs_repo_absent` | `mode=refs_assert` found zero repositories (`probe=refs-assert verdict=<word>`). FAILED before the account deletion: the synthetic account's repository was never provisioned, or the rollback destroyed it. Expected AFTER the deletion. Not retried (no premature-dispatch exception: see the gate in the FAILED and INCONCLUSIVE section) until a new rehearsal. |
| **Refs assert (FAILED)** — nothing replicated | `refs_none`, `refs_no_branch_tip` | The one repository exists and holds no ref under `refs/soleur/worktrees/` ("provisioned, not replicated"), or only tags there (the 2026-10-27 failure was a rejected push to `heads/main`). FAILED: replication is unproven, R6 and the deletion stay blocked. Not retried (no premature-dispatch exception: see the gate in the FAILED and INCONCLUSIVE section) until a new rehearsal. |
| **Refs assert (FAILED)** — a ref of the wrong type | `refs_bad_sha` | A value that is not 40-hex, a `heads/` object that is not a commit, or a `tags/` object that does not peel to a commit. FAILED. Not retried; read the replication push log for the window. |
| **Refs assert (INCONCLUSIVE)** — more than one repository | `refs_repo_not_single` | Two or more repositories, an entry that is not a real `*.git` directory, or a repositories directory that is a symlink or off the store mount (the log carries `repos=<n>` only). INCONCLUSIVE, not retryable: follow [Store not empty](#store-not-empty-store_not_empty) steps 1 to 4 and route to the CLO. |
| **Refs assert (INCONCLUSIVE)** — the read could not decide | `refs_unreadable`, `refs_shape_failed` | `refs_unreadable`: the single read failed (a missing tip object, or an unparsable `shallow` file) or more than 200 refs. Retry rule in [Reading REFS-CONFIRMED](#reading-refs-confirmed): retried at most once (the single retry is always spent and a second identical result stops: the word is the same for the transient failure and for the permanent causes, an unparsable `shallow` file and a 201st line, and no attempt is made to tell them apart), at most three red runs since the R5 rollback. `refs_shape_failed` (`rc=27` host, `rc=96` answer not the fixed line): a ref name off the allowed shape, git printed anything while reading (a 41-byte loose ref of LF plus 40 hex passes the content probe and is refused here, because git warns about it and skips it), or a repository or ref a push cannot have produced. The host reason is on the `refs-assert: rc=27 reason=` log line (grep `refs-assert: rc=` as in the Reading step): `repo_owner` (not owned by `git`), `repo_alternates`, `repo_redirect` (a top-level `commondir`, `gitdir`, `worktrees`, `modules`, `config.worktree` or `reftable`), `repo_symlink`, `ref_symref` (a symbolic ref under `refs/soleur/worktrees/`, dangling or not), `ref_content` (a loose ref that is not exactly 40 hex plus a newline: a SHA-256 repository, a ref without its newline, or a damaged ref). Never retried: file ONE `action-required` issue with the template in the Reading section, naming the ACTION. |
| **Refs assert, runner side** | `cutover_frozen`, `old_store_unmounted`, `store_not_on_mapper`, `store_unverified`, `flag_already_true`, `access_refused`, `probe_failed` with `rc=124`, `rc=255` or another code | INCONCLUSIVE: no verdict on the refs, the host script was never sent (or never answered). `access_refused` is the access gate refusing before any store probe spoke (its own words, `host_key_mismatch`, `git_data_jump_*`, `git_data_root_key_*` and `ssh_config_*`, are on the `ACCESS` log lines of the same run); a last passing probe with a later failure reads `probe_failed`. `cutover_frozen` after R4: the Abort path (`FREEZE_HELD`). `flag_already_true`: the flag is on; it is a red run that counts toward the three, close its issue with a comment and dispatch once more after R5 reads `disabled` (the one carve-out of the retry rule). `cutover_frozen` and the other runner-side words are red runs that count toward the three and are not re-dispatched (see the gate in the FAILED and INCONCLUSIVE section); only `probe_failed` may be re-dispatched, at most twice, within the same cap. |
| **Refs assert, no annotation** | none | The run was cancelled, or the reviewer rejected the approval or let it expire, or it is still queued: no verdict word was written. Not read. The owner re-dispatches; it counts toward the retry cap only if it ended with conclusion `failure`. |

L3 and L7 are different faults: L3 is reachability (NIC, sshd, host), L7 is authorization (the key).
Read the private-NIC heartbeat before treating an L7 verdict as a key problem.

### Host-key mismatch (H4)

A host-key failure is its own verdict, `host_key_mismatch`, and never a timeout. Triage it only after
the lower layers, in this order:

1. **H1, L3 admission.** The bridge reports `ci_ssh_access_denied` or `ci_ssh_liveness_*`: Cloudflare
   Access or the tunnel, not the pin.
2. **H2, L3 private network.** The git-data hop times out: read the private-NIC heartbeat. A key
   mismatch never produces a timeout.
3. **H3, L7 auth.** `reason=auth_refused` means the wrong CI or root key; the pins do not touch it.
4. **H4, L7 host identity.** Likely causes, in order:
   - **(a) A committed pin was captured wrong:** web-1's (`role=web`), or the jump holder's (the bastion since 2026-12-31), which
     can surface under `role=git-data-auth`, below. Remedy: a re-capture PR (web-1: "Re-capturing web-1's host key"; bastion:
     `bastion-host.md`, "Capturing the bastion pin, and a birth").
   - **(b) git-data was re-keyed outside the gated replace job,** so the published pin is not the key
     the host serves. Remedy: dispatch `git-data-host-replace`, which rotates the key, republishes the
     pin and redeploys the app.
   - **(c) a real impersonation.**

**Role attribution caveat.** The jump hop's `ProxyCommand` ssh shares stderr with the outer ssh, so a
bad key of the jump holder (the bastion since 2026-12-31) can surface as `role=git-data-auth`. The `role=web` probe runs first, and both
known_hosts lines come from one writer, so read the first failing role. The `workspaces-luks-*`
workflows name no verdict: their log shows ssh's raw error output and the run fails.

**Escalation.**

- **Never re-enable trust-on-first-use** on any path, and never edit the pin to whatever the host
  currently presents without the re-capture procedure.
- If neither (a) nor (b) explains the mismatch, treat it as (c): open an incident (`/soleur:incident`)
  and follow [breach-notice triage](../../../legal/recommended-tools.md#breach-notice-triage). The
  72-hour clock starts there.
- If (a) is still unfixed **21 days** after it was found, escalate to the CLO: the daily at-rest
  encryption verdict behind a published Article 32 claim has been failing closed for that long, and
  the claim-decay window is 30 days.

In the app, the same mismatch surfaces as the Art. 17 erasure outcome `erasure_outcome=host_key_mismatch`
(paging through the existing `art17_erasure_incomplete` rule). Its first remedy is (b)'s redeploy half:
the app holds a stale or wrong pin. Load it with the standalone lever —
`gh workflow run git-data-cutover.yml --ref main -f mode=redeploy -f confirm=REDEPLOY-GIT-DATA` —
then re-read the Better Stack `git_data_pin=present` line.

### Store not empty (`store_not_empty`)

The store was assumed empty by construction (ADR-220 D4, #6976): the flag had never been on before the flip of 2026-11-05, so no
repository should exist (after a rehearsal flip that premise no longer holds; see the run sheet's R6 and R7). A non-empty store breaks that assumption. Since ADR-239 the dry run measures
the served LUKS store, so the entries are there; a deleted user's repository may remain on it. The
retained plaintext volume is covered by the boot's `plaintext_empty` count, not by this verdict.

1. Open an incident (`/soleur:incident`) and route it to the CLO for an Art. 33 assessment.
2. **Do not replace the host and do not wipe either volume.** The store's contents are the evidence,
   and the Art. 17 question is about them.
3. Pull the repository ids whose erasure may not have completed from Sentry: every event tagged
   `feature:account-delete op:git-data-bare-repo-erasure` carries the id in `extra.gitDataRepoId`.
   Read that field, not `userId`: `extra.userId` is pseudonymized by policy (ADR-029), so it returns
   `no-user-id` or a hash, never the repository name. Whatever the `erasure_outcome`, **resolve**
   these issues once swept, never archive or ignore them: Sentry fires no trigger on an archived or
   ignored issue, so every later refusal that groups into it would be silent (#8572). For any window reaching back before PR #9096,
   the tag query cannot see Error-path reports (#8629): also run host-key step 5.1's message-text
   sweep. The issue's event listing returns each event in
   full, `extra` included (token and host as in `scripts/sentry-issue.sh`):

   ```bash
   SENTRY_ISSUE_RO_TOKEN=$(doppler secrets get SENTRY_ISSUE_RO_TOKEN -p soleur -c prd --plain)
   curl -fsS -H "Authorization: Bearer ${SENTRY_ISSUE_RO_TOKEN}" \
     'https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/issues/?query=feature%3Aaccount-delete%20op%3Agit-data-bare-repo-erasure&statsPeriod=90d' \
     | jq -r '.[].id'
   # for each issue id:
   curl -fsS -H "Authorization: Bearer ${SENTRY_ISSUE_RO_TOKEN}" \
     "https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/issues/<issue-id>/events/?full=true" \
     | jq -r '.[] | [.dateCreated, (.tags[]? | select(.key == "erasure_outcome") | .value) // "-", (.context.gitDataRepoId // .extra.gitDataRepoId // "no-repo-id")] | @tsv'
   ```

4. Attach the list to the incident. Whether and how each repository is erased is the incident's
   decision, taken with the CLO.

### Flag already on (`flag_already_true`)

`GIT_DATA_STORE_ENABLED=true` in `prd` while the store is still on the plaintext volume means user
repositories may now be written there unencrypted (Article 30 PA-2 (g)(17)).

1. Set the flag off in Doppler `prd`, verify it with a separate read, then redeploy the web container.
   Doppler values are baked into the container at start, so the flag stays on until the redeploy
   (learning `2026-05-19-doppler-env-hot-reload-limitation.md`):

   ```bash
   doppler secrets set GIT_DATA_STORE_ENABLED=false -p soleur -c prd --no-interactive > /dev/null
   doppler secrets get GIT_DATA_STORE_ENABLED -p soleur -c prd --plain   # must print: false
   gh workflow run web-platform-release.yml -f bump_type=patch            # redeploys current main
   ```

2. Open an incident (`/soleur:incident`) and route it to the CLO: find who or what set the flag, and
   treat any repository written while it was on as the "Store not empty" case above.
3. Re-dispatch the dry run only after the release run's deploy has finished; it must clear the flag
   precheck.

## The boot reopen failed: `stage:luks_reopen` (#8210)

A `stage:luks_reopen level:fatal` event means the git-data host booted and
`git-data-luks-reopen.service` could not reopen `/dev/mapper/git-data`. The store is absent
until this is resolved: the fstab line is `nofail`, so the host itself is up and answering on
:22 with nothing mounted. The event carries the phase that failed as `action=`, plus
`result=` / `rc=` / `code=` / `restarts=` read from the unit itself, and the script's stderr as
`detail` (capped at 180 chars by the emitter, after its redaction passes).

**Testers first (#13891).** While the store stays closed, users see an in-chat card and the app pages through
`git-data-unavailable` too. Follow [Outage flow: page to tester message](#outage-flow-page-to-tester-message-13891)
and send the tester message from
[`knowledge-base/support/templates/git-data-unavailable-tester-message.md`](../../../support/templates/git-data-unavailable-tester-message.md)
to the exposed testers; [hold web redeploys](#hold-web-redeploys-while-storage-is-down-13891) until storage is back.

**Key on `action=` first.** The table below has one row per value the script and its reporter can
emit. Every check is off-host — a Doppler CLI read, a Hetzner API read or a Sentry query — because
this host ships no journal and has no SSH fallback.

| `action=` | Probable cause | Off-host check | Lever |
|---|---|---|---|
| `config` | `GIT_DATA_LUKS_DEV` or `GIT_DATA_DOPPLER_CONFIG` absent or malformed in `/etc/default/git-data-doppler` | The rendered payload: `bash apps/web-platform/infra/git-data-userdata-budget.sh /tmp/r.yml >/dev/null && grep -A8 'path: /etc/default/git-data-doppler' /tmp/r.yml` | A payload/tfvars defect — both values are template-rendered. Fix the payload, then `git-data-host-replace`. |
| `key` | `GIT_DATA_LUKS_KEY` was not injected: renamed, deleted, or the token lost the config | `doppler secrets --project soleur --config prd_git_data --only-names` | Re-create the secret under its NAME with the SAME value: `doppler configs logs rollback <log_id> --project soleur --config prd_git_data`, with the id from the `configs logs` read (Doppler logs every rename and delete, so the entry is there). No workflow re-converges it: `doppler_secret.git_data_luks_key` is in the CREATE job's `-target` set only, and `manual-rerun` does not carry it. Never a replace — a replace re-runs first boot, which needs the same key. |
| `device` | The LUKS volume is not attached, or did not appear within 30 s | `doppler run -p soleur -c prd_terraform -- sh -c 'curl --disable --noproxy "*" -sS -H "Authorization: Bearer $HCLOUD_TOKEN" https://api.hetzner.cloud/v1/servers?name=soleur-git-data' \| jq '.servers[0].volumes'` against `git_data_luks_volume_id` in the git-data tfvars | `POST /v1/volumes/{volume_id}/actions/attach` with `{"server": <server_id>}` under the same token (Hetzner re-attaches in place; no Terraform address re-creates `hcloud_volume_attachment.git_data_luks` short of a replace), then the timer's next ladder re-runs the reopen — or replace. |
| `header` | The pinned device is not a LUKS header — wrong volume, or a damaged one | The same volume-id read as `device` | **DO NOT REPLACE.** The birth heredoc formats a blank device, so a replace against a damaged or wrong volume destroys the only copy. This is the ADR-115 second-blocker class; the lever is what ADR-068 names as the durable rehydration source — GitHub, but it holds only what was pushed there (`ensure-workspace-repo.ts`): **this volume may hold the only copy of the rest, and there is no backup** (#14799). Keep the volume; do not recreate or format it, and tell the owner. **No automated rehydration route exists yet** (#8211). The honest state is "store unavailable, unpushed work at risk, do not replace". |
| `open` | `luksOpen` refused the passphrase — a mis-rotation | `doppler configs logs --project soleur --config prd_git_data` (the config audit log: when a secret last changed; `doppler activity` takes no `--project`) for when the secret last changed | **DO NOT REPLACE.** `doppler configs logs rollback <log_id> --project soleur --config prd_git_data` with the id from the logs read — and only if the change was out-of-band: `doppler_secret.git_data_luks_key` is Terraform-managed (`git-data-luks.tf`), so a `-replace=random_password.git_data_luks` rotation re-converges to the NEW value on the next create-path apply. A replace with the wrong passphrase dies at the birth heredoc's `luks_open` and leaves the host dark. |
| `identity` | The mapper is open but backed by a device other than the pin — a stale pin after a volume swap | `GET /v1/servers/{id}` attached volume ids vs the pin | Correct the pin in the payload, then replace. A host-config change is delivered by replace, never in place. |
| `target` | `/etc/fstab` names the mapper zero times or more than once — a bad #8211 cutover | The rendered payload's fstab line, as for `config` | A payload defect. Fix, then replace. |
| `mount` | The mount unit failed. `detail` carries the mount unit's journal tail | Read `detail` | `wrong fs type … bad superblock` is **filesystem damage**: keep the volume and follow the `header` row, NOT a replace. If `detail` reads `result=timeout` with the mount journal EMPTY, read the `luks_reopen_ok` rows first: a forced full e2fsck (`pass=2`) on a large error-flagged volume can exceed `TimeoutStartSec` (430 since B-2) while PID 1's mount completes, and the next attempt then reads `noop` — silently, so the fatal is never contradicted. A unit/payload defect is a payload fix plus a replace. |
| `identity-mount` | The target is mounted from something that is not the mapper | Read `detail` — it names the actual source | Same split as `mount`: damage → keep the volume and follow the `header` row; payload defect → fix and replace. |
| `emit-fallback` | The script was killed while sending the `luks_reopen_fallback` row (unit start timeout); keyward failed and Doppler opened the store, so it is open | Read the `luks_reopen_fallback` row's `fallback_class` / `fallback_reason` (`gh workflow run git-data-host-reboot.yml --ref main -f mode=readback -f kind=reopen -f label=prd`; that run goes red on a newest `luks_reopen_fallback` and prints it). If the kill came mid-send, no fallback row exists and the class cannot be recovered from rows | Treat as the keyward fallback class the row names; with no row the class is lost, and the next reboot's reopen row names it if the fault persists. The restart takes the preopened branch and mounts (D-1) |
| `emit` | The store is OPEN AND MOUNTED — this row is not a store fault. The emitter returned a STRUCTURAL rc (2, or 126/127 = absent/not executable) after a real reopen, for the `luks_reopen_ok` row or (checked here, after the mount, since B-2's D-1) for the `luks_reopen_fallback` row sent at the decision point; a transient rc=1 is tolerated and never reaches here. **This row is DARK by construction**: the reporter ships through the same emitter, so no `action=emit` event can arrive. The unit exits 3 and `RestartPreventExitStatus=3` keeps it `failed` (a retry would take the silent noop branch and erase the fault). | What an agent sees: at birth, `luks_reopen_unit=no` in `boot_complete` (the boolean requires `ActiveState=active`); after a reboot, the ABSENCE of a `luks_reopen_ok` or `luks_reopen_fallback` row where one is due, with no `luks_reopen` fatal either | A payload defect in the emitter, and an urgent one: every LATER failure on this host would be silent too. Fix the payload, then replace. Do NOT touch the volume — the data path is healthy. |
| `unit` | The script never ran: `doppler run` failed, exec failed, or the unit hit its start timeout. Key on `result=` (`exit-code` / `timeout` / `signal` / `start-limit-hit`) and `rc=`; `detail` carries the doppler CLI's own error line | `doppler configs --project soleur` (the config exists) and `doppler configs logs --project soleur --config prd_git_data` (the config audit log: when a secret last changed; `doppler activity` takes no `--project`) (when the token was last used) — both read-only CLI reads needing no host access | A token/config fault is corrected in Doppler; no replace. A `timeout` against a healthy Doppler is a slow boot, which the bounded restarts cover — `restarts=` on the next success row records that it recovered. **An ABSENT `/etc/default/git-data-doppler` lands here, not on `config`:** the unit's `EnvironmentFile=-` makes a missing file a no-op rather than an error, so `DOPPLER_TOKEN` is unset and `doppler run` dies before the script reaches a phase. The off-host check is the same rendered-payload read as the `config` row — a `write_files` entry that failed to render leaves no file at all. |
| `reopened` | Not a failure. The mapper was closed and is now open and mounted — the ordinary post-reboot success | — | None. Emitted at `info` on `luks_reopen_ok` after the mount when keyward opened it or the host is unenrolled (exit 19); a Doppler open after any other keyward outcome is `luks_reopen_fallback` (error, sent at the decision point, B-2). `restarts=` says whether a transient blip was absorbed |
| `mounted` | Not a failure. The mapper was already open and the target was not mounted — a retry after a failed mount job | — | None, unless it repeats: a mapper open with the target unmounted at every boot means the mount unit is failing for another reason |
| `noop` | Not a failure. Open and mounted already — the birth case, where the runcmd heredoc has just done both | — | None; this path emits nothing at all. In a REHEARSAL after a reset it is a FAIL (see below) |

**Success and no-op rows.** `action=reopened` (the mapper was closed and is now open and mounted)
and `action=mounted` (it was open, the target was not mounted) are emitted at `info` on stage
`luks_reopen_ok`, which no stage rule routes — the fatal router has no `level` condition, so
routing the stage would page on every healthy reboot. Since B-2 a `luks_reopen_ok` row means open
AND mounted (it is sent after `identity-mount`, review ruling D-1, ADR-341), and on `label=prd` a row tagged
`kw_warn=1` (swap present, or exit 19 `reason=local_not_enrolled`) pages
`git-data-keyward-hygiene`. `action=noop` (open and mounted already, the birth case) emits
nothing at all. Read the success rows with:

```bash
doppler run -p soleur -c prd -- bash scripts/sentry-issue.sh --host-events soleur-git-data --stage luks_reopen_ok \
  --start 2026-09-18T00:00:00 --end 2026-09-19T00:00:00
```

**In the rehearsal, `noop` and `mounted` after a reset are a FAIL, not a pass.** A mapper cannot
survive a hard power cycle, so the rung-2 reboot arm treats either as the probe or the host
lying. Only `reopened` releases the evidence.

**Event counts, so a repeat does not read as a new fault.** One exhausted restart ladder produces
exactly ONE `luks_reopen` fatal — and that is because `git-data-luks-reopen.service` carries
`RestartMode=direct`, not a default. Measured on systemd 261 at review: under the default
`RestartMode=normal` the unit transits `failed` before EVERY auto-restart and `OnFailure=` fires
on each attempt plus the terminal `start-limit-hit` — six events per ladder, and a transient
Doppler blip that recovered on attempt 2 still paged a fatal on a healthy host. With `direct` the
reporter runs once, at convergence, with `Result=start-limit-hit` and `NRestarts=<n>`.

**A host that stays broken repeats ONCE AN HOUR, not four times, and that is deliberate.** A
`git-data-luks-reopen.timer` tick inside the still-open `StartLimitIntervalSec=1h` window is
refused on an already-`failed` unit and fires NOTHING (`failed → failed` is not a transition;
measured). The first tick at or after the window closes re-runs a full ladder: one fatal, ~6
Doppler calls, then quiet until the next window. So expect roughly 20–24 events a day while the
store stays closed, collapsed by Sentry into one issue (the reporter's message is constant and
the emitter sets no fingerprint, so tags do not split it — which also means different `action=`
values share the issue: read the FIRST event's `action=`). Recovery from a vendor outage is
therefore bounded by that hour, not by the 15-minute tick: a 20-minute outage self-heals at the
first tick after 60 minutes from the ladder's first attempt. An earlier revision of this
paragraph claimed ~96 evenly spaced fatals a day; the timer file records the correction too.

The inherited gc-failure shape can double-emit only when `doppler run` succeeds and the emitter
itself then exits non-zero (its rc 1, a failed POST): the reporter's `|| "$@"` arm re-runs the
emitter once without the Doppler-injected Better Stack token. That is a bounded retry on the
failure path, not a second fault. A reopen that stays broken produces THREE events per weekly gc
tick, one root cause: the reopen's own fatal, gc's unit failure, and gc's mountpoint fatal.

## Liveness heartbeat (#9438)

The git-data host runs its own feeder (`git-data-liveness.timer`, every 60 s). It pings a dedicated
Better Stack heartbeat, `soleur-git-data-host-prd`, only when its own checks pass; the page is the
beat's ABSENCE. It says why it withheld through the existing emitter (`stage=liveness`, level
`info`, message prefix `SOLEUR_GIT_DATA_LIVENESS`), readable without a login to the host.
Decision record: ADR-283.

**What each signal proves.** `soleur-git-data-prd` (fed by the web hosts) proves only that some web
host can open a TCP connection to the port; it stays green while the disk is full or the store is
closed. `soleur-git-data-host-prd` proves host and store health: sshd answers on loopback, the store
is mounted read-write from the LUKS mapper, its root directory lists and one uncached block of the
mapper reads, bytes and inodes are under 90 %, and the LUKS reopen and nftables units are loaded and
have not failed. Neither proves that a
particular git operation or an erasure call succeeds on a healthy host: the erasure path keeps its
own `unreachable` and `erasure_outcome` reporting. The live reconcile
(`bun plugins/soleur/scripts/reconcile-live-heartbeats.ts`) proves only that the monitor EXISTS; that
the feeder is alive is the soak read below.

**The monitor is born paused and armed only after a measured beat (ADR-117).** The merge of the
payload PR creates the paused monitor and its Doppler secret (two production writes by the ordinary
per-merge apply) and nothing else: no host carries the feeder until the owner's replace. Every step
below that writes (the rehearsal dispatch, the replace, the arm) is the owner's per-step
authorization; a menu answer is not authorization.

### Order

1. **Payload PR merges.** From this point until step 3, `main` carries no valid rung-2 evidence (the
   payload PR deletes the voided attestation file), so every git-data birth and replace refuses,
   an emergency replace included. Owner: the owner. Recommended cap: dispatch the rehearsal within
   two working days. The only way through the gap is
   [Break-glass for the rung-2 interlock](#the-rung-2-emergency-replace-gap).
2. **Rehearsal dispatch on `main`** (`--ref main`, `dry_run=false`), see
   [the rung-2 two-PR sequence](git-data-rung2-rehearsal.md#changing-the-payload-the-two-pr-sequence).
3. **Evidence-only PR** (one file, nothing else in the commit).
4. **Pre-replace read (read-only, owner-authorized):** the monitor reads `paused`, and the secret
   exists. The status read is the one used in the private-NIC readiness read above, with this
   monitor's name:
   `curl -fsS -H "Authorization: Bearer $(doppler secrets get BETTERSTACK_API_TOKEN_READONLY --plain -p soleur -c prd_terraform)" 'https://uptime.betterstack.com/api/v2/heartbeats?per_page=250' | jq '.data[] | select(.attributes.name == "soleur-git-data-host-prd") | {id, status: .attributes.status, paused: .attributes.paused}'`.
   (This curl form puts the token in curl's argv. The `--status` command in step 7 reads the same
   fields without that exposure and is the better read; use it for this step too if you can.)
   The secret check never prints the value (`--only-names` prints a bordered table, so the read asks
   for JSON and tests the key):
   `doppler secrets --only-names --json -p soleur -c prd_git_data | jq -e 'has("GIT_DATA_HOST_HEARTBEAT_URL")'`
   (or the payload PR's merge-time apply run read `success`). If the secret is absent the new host
   boots into `url_unavailable` and heals on its next tick once the secret exists, with no second
   replace.
5. **Host replace with key rotation** (ADR-220 D6). This is the replace the cutover already
   requires, so this change adds none. For the first replace the monitor was paused, so it paged nothing.
   Since the 2026-10-12 arm it is live: a later replace pages about 6 minutes in (period 60 s plus grace
   300 s). Do not pause it by hand to avoid that: a paused armed monitor reads as `fed-but-paused` to the
   nightly reconcile. If a replace needs a pause, say so on #9438 and re-arm with `--arm-one` afterwards;
   steps 4 and 7 apply again only if the monitor is found paused.
6. **Pre-arm soak read** (owner-authorized: it uses the Better Stack query token). The host's events
   land in the git-data Better Stack source, NOT the default table the query script reads, so the
   tables are pinned (the same pin the boot-poll read above uses). `$A` is the replace run's
   boot-trail anchor epoch (`boot-trail anchor: <epoch>` in the replace run's log, as in that
   read), which keeps rows from an earlier host out of the window; the `host_name` and `config`
   predicates keep a rehearsal host's rows out too. Each output row starts with its timestamp, so
   the span and the age below are read off it:

   ```bash
   A=$(gh run view <replace-run-id> --log | sed -nE 's/.*boot-trail anchor: ([0-9]+) .*/\1/p' | head -1)
   doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh \
     --table t520508_soleur_git_data_prd_logs --table-s3 t520508_soleur_git_data_prd_s3 \
     "SELECT dt, raw FROM (SELECT dt, raw FROM remote(\$BS_TABLE) UNION ALL SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1) WHERE dt > fromUnixTimestamp($A) AND JSONExtractString(raw,'stage') = 'liveness' AND JSONExtractString(raw,'host_name') = 'soleur-git-data' AND JSONExtractString(raw,'config') = 'prd_git_data' ORDER BY dt FORMAT JSONEachRow" \
     | jq -r '"\(.dt) " + (.raw | fromjson | "\(.state) \(.code) config=\(.config) root_pct=\(.root_pct)")'
   ```

   Required: at least four `<dt> ok ok config=prd_git_data` rows whose first and last `dt` are at
   least 30 minutes apart, and no other state after the first `ok`. An `ok ok:last_good` row is a
   healthy beat sent from the last-tried URL rather than a fresh fetch; the soak is not satisfied
   while it appears. The 30-minute floor is the owner's to
   lengthen, knowing that a longer soak widens the replace-to-flip interval ADR-220 D6 wants short.
   An empty result is not a pass: it means the feeder is not armed or not ticking (see "no events"
   below).
7. **Arm** (owner-authorized): unpause the monitor and require a real `up` transition; roll back to
   paused otherwise. Use `arm-heartbeats.sh --arm-one` (#9980), never a by-hand unpause: a manual
   unpause has no rollback if no beat follows. Run every command below from the repository root in a
   clean shell, and never while an apply is in flight (this monitor is not in the per-merge arm list,
   but nothing serializes the two). The token is read by `doppler run` into the child's environment
   only, and `--only-secrets` limits what `doppler` injects to that one secret. The inner `bash` is
   started with its trace and startup-file variables removed (`env -u SHELLOPTS -u BASH_ENV -u BASHOPTS`)
   and with `--noprofile --norc`, so the variables a caller exported cannot trace the wrapper that
   first binds the token; an exported shell function is not removed by that, which is why this runs in
   a clean shell. The script itself puts the bearer on curl's stdin config and refuses to run under
   `bash -x` (rc 78). Do not wrap any command in `set -x`, and do not fetch a token with
   `doppler secrets get --plain` into a variable.

   Before arming, `--status` must read `paused=true status=paused` (anything else means someone or
   something already changed the monitor: stop and read why). Substitute `<id>` with the DIGITS the
   step-4 read printed, nothing else. Give the arm a caller timeout of at least 300 s (it spends up to
   about 150 s polling, 235 s worst case, plus the name resolution), and give it a books path you will
   still know if the terminal is lost:

   ```bash
   # 1. Read-only state of the one monitor (read scope is enough):
   doppler run --only-secrets BETTERSTACK_API_TOKEN_READONLY -p soleur -c prd_terraform -- \
     env -u SHELLOPTS -u BASH_ENV -u BASHOPTS bash --noprofile --norc -c \
     'BS_TOKEN="$BETTERSTACK_API_TOKEN_READONLY" exec bash apps/web-platform/infra/arm-heartbeats.sh --status soleur-git-data-host-prd'
   # 2. The arm (WRITE scope; --id is the id the step-4 read printed: a pin read in a separate step, so a
   #    changed or transposed monitor shows as a mismatch rather than being armed):
   doppler run --only-secrets BETTERSTACK_API_TOKEN -p soleur -c prd_terraform -- \
     env -u SHELLOPTS -u BASH_ENV -u BASHOPTS bash --noprofile --norc -c \
     'ARMED_UNCONFIRMED="$HOME/.arm-one-books" BS_TOKEN="$BETTERSTACK_API_TOKEN" exec bash apps/web-platform/infra/arm-heartbeats.sh --arm-one soleur-git-data-host-prd --id <id from step 4>'
   ```

   `--status` prints `name= id= paused= status= period= grace=` and exits 0 only when exactly one
   heartbeat carries that exact name. `--arm-one` makes the same exact-name resolution, refuses a
   collision or an `--id` that differs from the resolved id (an empty `--id` refuses too), refuses when
   its fixed 150 s deadline exceeds the monitor's own `period + grace - 40`, refuses a books path that
   is not absent or a readable, writable regular file, writes the monitor's id to the books BEFORE the
   unpause request, then unpauses, polls `status` for `up`, and rolls back to paused if no beat lands.
   Its LAST output line is the verdict, `arm-one-result name= id= outcome= rc=` (`id=none` unless
   exactly one monitor matched). Argument, environment and destination refusals print one `::error::`
   line and no verdict, and nothing was changed. Paste the verdict line, and the `--status` read taken
   AFTER it (which must say `status=up`), on #9438 for the record PR.

   Read the OUTCOME, not only the exit code (`rollback-failed` and `unpause-unknown` are rc 1; an
   `unpause-recovered` is rc 1; `rolled-back` is rc 2):

   | outcome | exit | meaning | next step |
   |---|---|---|---|
   | `armed` | 0 | a real beat landed in this run | read `--status`; it must say `status=up`; paste both on #9438. If the books file is yours and still lists the id, the script says so: remove only that line |
   | `already-up` | 0 | the monitor was already `up`; nothing was unpaused (a stale line for it is removed from the books) | counts toward the soak ONLY if the books file was empty or absent and the pre-arm read said `paused=true`; otherwise an earlier run was interrupted, so read why before recording anything |
   | `live-not-up` | 1 | the monitor is live but `down`, `pending` or otherwise not `up`: NOT armed by this run | re-read `--status` after 60-120 s (`pending` right after an unpause is normal). If it reaches `up`, paste that read as an already-live monitor, not as this run's measurement; if it stays not-`up`, pause it in Better Stack and record it on #9438 |
   | `rolled-back` | 2 | no beat within the deadline; the monitor is back to paused | the soak is not satisfied and the flip stays blocked: read the host's `liveness` events (step 6 query). If the books file still lists the id, the rollback is not recorded as clean: run the recovery below |
   | `failed` | 1 | nothing is left live by this run: a refused collision, pin, ceiling or books path, an unreadable list or monitor, a definite 4xx on the unpause, or every status read failing (rolled back) | read `--status`; it must say `paused=true`. If it does not (a gate read that never answered can hide a live monitor), run the recovery below |
   | `unpause-unknown` | 1 | the unpause request failed ambiguously (5xx or no reply) and could not be settled; its id IS on the books | wait 60-120 s and read `--status`: `paused=true` means remove that id's line (delete the file only if it lists nothing else); anything else means run the recovery below |
   | `unpause-recovered` | 1 | an unpause reply was lost, the monitor went live and was rolled back to paused | read `--status` (it must say `paused=true`); investigate the API error |
   | `rollback-failed` | 1 | the monitor is LIVE and unfed and its re-pause failed; its id is on the books | run the recovery below at once |
   | `refused` | 1 | the run stopped at the token, name resolution, pin or ceiling | nothing was changed |
   | none (rc 78) | 78 | refused to run under xtrace | rerun without `-x` and without `SHELLOPTS` set |

   A harness timeout, Ctrl-C or a closed terminal after the `arm-one books:` line printed is an
   INTERRUPTION, whatever the exit code the harness reports: a timeout counts the name resolution as
   well, and no verdict line follows. Treat it as `unpause-unknown`.

   Recovery. It needs the SAME write-scope token as the arm, and the books path is the one you gave
   (`$HOME/.arm-one-books`), or the one printed on the `arm-one books:` line. Read `--status` FIRST and
   decide before running anything, because the sweep re-pauses every id the file lists:

   - `paused=true`: nothing is live. Remove only that id's line from the books file (delete the file only if it lists nothing else, and only if it is yours and private); do not sweep.
   - `status=up` (a real beat landed before the interruption, or after a failed re-pause: record it as an
     already-live monitor, not as this run's measurement): the monitor is armed. Record the read on
     #9438, remove only that id's line from the books (other ids on a shared file may be live and
     unfed), and do NOT sweep.
   - anything else (live and not up): inspect the file first (a stale id left by an earlier run would be re-paused too), then run the sweep.

   Never run two `--arm-one` at once, and never against a books file another run is using: each rewrites the
   file when it finishes and a concurrent append can be lost.

   ```bash
   doppler run --only-secrets BETTERSTACK_API_TOKEN -p soleur -c prd_terraform -- \
     env -u SHELLOPTS -u BASH_ENV -u BASHOPTS bash --noprofile --norc -c \
     'ARMED_UNCONFIRMED="$HOME/.arm-one-books" BS_TOKEN="$BETTERSTACK_API_TOKEN" exec bash apps/web-platform/infra/arm-heartbeats.sh --sweep'
   ```

   After the sweep read `--status` again. If it still says `paused=false`, re-pause the monitor in
   Better Stack (Heartbeats, the id, Pause) and record the failure on #9438; the flip stays blocked.
   The READONLY token reading `--status` but returning a 403 on `--arm-one` is the expected result of
   passing the wrong secret name. This is the first read of `period` and `grace` from the live list
   endpoint; if either is absent the arm refuses.
8. **Record PR** removes `arming_pending` from the manifest row, ticks the precondition above with
   the run ids and times, refreshes the Better Stack ledger row, and cites one Better Stack incident
   delivered to the Slack channel since ADR-260 (read-only proof that the account route delivers;
   the incident link comes from the Uptime API incidents list, `GET /api/v2/incidents`).
   It touches no hash-bound input, so the step-3 evidence stays valid. It carries `Closes #9438`.
9. **Flip-time re-read** (owner-authorized). At the flip dispatch the precondition is read again:
   the step-4 status read shows `up`, and the step-6 query (with `$A` from the CURRENT host's
   replace run, and `AND dt > now() - INTERVAL 15 MINUTE` added to its WHERE clause so the output is
   bounded) shows at least one `ok` row. No row means the feeder has been silent for 15 minutes.

If the soak fails, a `miss` code on a healthy fresh host is a payload defect: fix forward through
the two-PR sequence (the thresholds are hash-bound). Only the owner can accept a known-benign miss,
by a recorded waiver comment on #9438; an agent never waives. A failed arm rolls the monitor back to
paused and the flip stays blocked.

### Reading an event

Every event carries `state`, `code`, `root_pct` (report-only, never gating) and `config`. A
`state=ok` summary lands every 10 minutes while healthy, which is also the proof the feeder is still
ticking: a healthy feeder and a dead timer both produce no `miss` rows, but only the healthy one
produces `ok` summaries, so a missing summary is evidence a human can read in Better Stack (the
event is unrouted by design: nothing pages on its absence, the heartbeat does). A persistent miss
re-emits at most every 30 minutes, and a changed code re-emits at once. A `miss` code may be a
comma-joined list (`ssh_no_banner,disk_full`): read each element on its own.

| `state` / `code` | Meaning | Action |
|---|---|---|
| `ok` / `ok` | every check passed and the ping was accepted | none |
| `miss` / `ssh_no_banner` | nothing on loopback port 22 answered with an `SSH-` banner within 5 s | the host is up but sshd is not; git-data is excluded from the reboot primitive, so replace is the remedy (see the rung-2 gap section above before dispatching one) |
| `miss` / `store_unmounted` | `/mnt/git-data` is an existing directory but not a mountpoint (`mountpoint` exits 32; the dependent store checks are skipped) | read the reopen section for `stage:luks_reopen` |
| `miss` / `store_not_mapper` | the store is not served from `/dev/mapper/git-data` | treat as a plaintext-serving fault: stop, do not flip |
| `miss` / `store_readonly` | the store is mounted without `rw` (a journal abort or `errors=remount-ro`) | the volume is up and refusing every push and erasure: replace is the remedy; do not flip |
| `miss` / `store_unreadable` | the store root does not list, or one uncached block of the mapper cannot be read (the device read fails behind a present mount) | as `store_readonly` |
| `miss` / `disk_full` | bytes used at or above 90 % | growing the volume is a Terraform change through the normal apply path; reclaim is the weekly gc timer |
| `miss` / `inodes_full` | inodes used at or above 90 % (the binding limit, about 55 to 60 % of bytes) | as above |
| `miss` / `unit_failed:<name>` | the LUKS reopen or the nftables unit is `failed` | a failed unit stays `failed` until its next successful run: about 17 minutes after a transient failure, and up to about 1h15 after an exhausted reopen ladder (the unit's start-limit window refuses timer ticks). The miss is real for that whole time |
| `miss` / `unit_missing:<name>` | the unit does not exist, is masked, errored or has a bad setting (`LoadState` is anything but `loaded`) | payload drift: the host is missing a security unit; replace is the remedy |
| `miss` / `unmeasured:<check>` | a gating measurement could not be read or hung past its 2 s cap (`mountpoint`, `mount_source`, `df_bytes`, `df_inodes`, `units`) | an unreadable instrument withholds the beat and is never read as healthy; if it persists across two `ok`-summary intervals, treat it as a host fault and replace. A process stuck in uninterruptible sleep on a dead device survives the cap, so the tick is ended by the unit timeout and emits nothing: silence plus an absent heartbeat is that case |
| `ping_fail` / `ping_fail` | the checks passed, Better Stack rejected the ping twice | a vendor or egress fault, distinct from a host fault; the URL is kept as a last-tried fallback and the next tick re-reads the secret first |
| `ok` / `ok:last_good` | the ping succeeded from the last-tried URL because the secret fetch returned nothing | run the step-4 secret check: if the secret exists the host cannot reach Doppler (replace if it persists); a rotated secret whose old URL the vendor still accepts feeds the OLD monitor, so delete the old heartbeat when rotating |
| `url_unavailable` / `url_unavailable` | no valid URL in the production config: an absent secret, an empty answer, a malformed value, an unreadable config name, OR a Doppler fetch that failed or timed out with an empty cache | run the step-4 secret check first. Absent: create the secret (the next tick heals). Present: the host cannot reach Doppler, so replace if it persists. The monitor pages once armed |
| `disarmed` / `disarmed` | a non-production config with the secret absent (a rehearsal host) | none: checks still run and report, no ping by design |
| (no events) | no `liveness` rows since the boot-trail anchor | the soak is not satisfied and nothing is "healthy": the feeder never armed, the timer is dead or the emit path is down. Read the arm item's own event with the step-6 query, `stage` changed to `liveness_timer` (a `liveness_timer=unarmed` row), and the web-fed `soleur-git-data-prd` state; if both are fine, replace |
| `liveness_timer=unarmed` | `systemctl enable --now git-data-liveness.timer` failed at first boot (an `info` event on stage `liveness_timer`) | the feeder never ran on this host: replace |

`git-data-gc.service` is deliberately NOT a gating unit: whether a failed weekly maintenance run
should page is a policy decision that stays on #8093.

## Sharp edges

- **A pending approval holds `git-data-state`.** A cutover or root-key apply run waiting for its
  environment approval holds the group. A replace dispatched meanwhile waits while holding
  `terraform-apply-web-platform-host`, which stalls web-platform applies. Approve, reject or cancel the
  pending run before you dispatch a replace.
- **A newer queued run cancels an older pending one (#8167).** GitHub keeps one pending run per
  concurrency group. A run that ends `cancelled` without executing a step was displaced, not refused.
  Re-dispatch it once the group's current holder has finished.
- **A re-run asks for approval again.** The environment sits on the job that reads the key.
- **The reporter's own failure is dark, and that is inherent to a host with no journal off-box.**
  If both of `git-data-luks-reopen-failure.service`'s arms fail (Sentry and Better Stack both
  unreachable from the host), that ladder's fatal is lost; the next hourly ladder re-emits, and a
  later success lands `luks_reopen_ok restarts=<n>`. A host with the store closed AND both sinks
  unreachable is dark until one recovers — as is every other git-data EVENT (gc's mountpoint fatal
  uses the same emitter; the web-side probe checks TCP :22 only). The host's own liveness heartbeat
  is the exception that does not depend on the sinks: it pages on ABSENCE
  ([Liveness heartbeat](#liveness-heartbeat-9438)).

## Rotation

> Replace, rotate and create gating: if the git-data host itself is lost, the replace, rotate and create remedies named here refuse (the plaintext-id interlock) until `git_data_volume_id` is blanked in `git-data.tf`, and the rung-2 evidence must be fresh (it holds first, even under `plan_only`); see "If the git-data host is lost (until #11194)" and its Superseded banner in the section "Plaintext-volume destroy (Option B, #8211 / #6897)", and the banner of `git-data-birth.md`.

The root-key root is additive-only, with no exception and no rotation input. **Any rotation, of the read
token or of the key, is a reviewed PR** that adds a typed allowlist arm naming exactly the addresses it
replaces. A key rotation's PR also lifts `prevent_destroy` on those addresses and accounts for the
re-mint refusal, which blocks a create of the key while the fingerprint file is committed. Then:

1. dispatch `apply-git-data-root-key.yml` from `main`;
2. for the key, a new fingerprint PR commits the printed value;
3. for the key, dispatch `git-data-host-replace`. Until then, dry runs read `reason=auth_refused`.

**git-data's SSH host key rotates on every replace (ADR-237).** The gated replace job re-mints
`tls_private_key.git_data_host_ssh` with the host and republishes `GIT_DATA_SSH_HOST_KEY`; the birth
job mints and publishes it the same way. When that apply run completes with the job and its apply
step both green, the job's `pin_load` step (#8211 PR2 — it replaces the retired
`git-data-pin-redeploy.yml` follower) runs track.sh: a same-version `/hooks/deploy` swap that
makes the running app re-read `prd`, so the new pin loads within minutes, not a release cycle.
No step outside Terraform copies the pin, and no separate rotation input exists. If the pin load
fails (the step goes red), re-run it with
`gh workflow run git-data-cutover.yml --ref main -f mode=redeploy -f confirm=REDEPLOY-GIT-DATA`.
Until it succeeds, erasures page
with `erasure_outcome=host_key_mismatch` from the second rotation on, and with the store on,
replication pushes and fetches fail too.

web-1's host key does not rotate: it is a committed pin, changed only by the re-capture procedure below.

## Re-capturing web-1's host key

web-1 cannot be replaced (the replace gate refuses it until #6931) and ignores cloud-init changes, so
its host key is a committed pin: `apps/web-platform/infra/web-1-ssh-host-key.pub`, `#` header lines
(capture method, UTC date, `SHA256:` fingerprint) and exactly one `ecdsa-sha2-nistp256` key line.
ECDSA-P256 is required because Terraform's SSH client negotiates it (ADR-237). Re-capture only when
web-1's key has legitimately changed (a web-1 rebuild once #6931 lands) or the committed capture was
wrong (H4 cause (a)).

1. From a machine whose egress IP is in `ADMIN_IPS` (if it is not, type `/soleur:admin-ip-refresh` in Claude Code first),
   run `scripts/capture-web-1-host-key.sh <web-1 public IPv4>`. It scans web-1's public port 22
   directly, outside Cloudflare, prints the fingerprint, cross-checks it against your own known_hosts
   entry for that IP if one exists, and writes the pin file with its header. It refuses to run in CI,
   and it refuses when your known_hosts entry differs from the scanned key: investigate that (H4)
   before pinning anything.
2. Open a PR with the new file. The PR body names the capture vantage (the egress IP class, not a
   secret), the UTC date, the fingerprint in the file header, and the cross-check result. The file has
   a CODEOWNERS row, which is advisory only (ADR-237: code-owner review is not enforced on `main`), so
   the reviewer compares the fingerprint independently.
3. Before merge, dispatch `workspaces-luks-verify.yml --ref <branch>`: a strict pass through Cloudflare
   is the second, independent observation of the new key. It must end `success`.
4. After merge, the merge-triggered apply re-runs `terraform_data.web_1_host_key_probe` (its trigger
   hashes the pin) and must end `success`.

Never source a pin from `ssh-keyscan` in a CI path, and never loosen host-key checking to get a run
through.

## Re-capturing web-2's host key (#9151)

web-2 is cattle — replacement legitimately changes its host key, and unlike web-1 there is no
replace gate to wait for. Its pin is `apps/web-platform/infra/web-2-ssh-host-key.pub`, same shape
as web-1's (header lines + exactly one `ecdsa-sha2-nistp256` line). Terraform reads it through
`local.web_2_ssh_host_key`, which every `terraform_data.*_web2` provisioner that dials web-2 uses
as its `host_key` (`git grep -n 'host_key *= *local.web_2_ssh_host_key' apps/web-platform/infra/`);
only `deploy_pipeline_fix_web2` also hashes the file into `triggers_replace`. CI's bastion
forward reads it through `.github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh`.

1. From a machine whose egress IP is in `ADMIN_IPS`, run
   `scripts/capture-web-2-host-key.sh <web-2 public IPv4>` (web-2's public :22 — never through
   Cloudflare, never from CI). It scans directly, fingerprints, cross-checks your known_hosts, and
   rewrites the pin file atomically.
2. Open a PR with the new file; the body names the capture vantage, UTC date, and fingerprint.
3. After merge, the `web-2-ssh-host-key.pub` path entry in `apply-deploy-pipeline-fix.yml`
   auto-fires the apply (the `apps/web-platform/infra/**` glob also fires
   `apply-web-platform-infra.yml`): the bastion forward + `deploy_pipeline_fix_web2` re-dial
   web-2 against the new pin. A green run is the second observation; a host-key failure is a
   re-capture PR or breach triage, never a loosened check (ADR-237).

## What users see

### During a replace

After the replace, also mark git-data's SSH rows in the encryption ledger: [bastion-host.md](bastion-host.md), "The jump-dial probe",
"After a replace of a host the probe dials".

- **Web requests: nothing, only while `GIT_DATA_STORE_ENABLED` is off.** Then provision, replicate and fetch return
  before touching git-data (`apps/web-platform/server/git-data-replication.ts`). The flag has been on in prd since
  2026-11-05, so a replace of the live store is an outage for users: see
  [While the store is unavailable](#while-the-store-is-unavailable-13891).
- **Settings → Delete Account completes**, but each deletion during the window can wait up to the
  30 s `execFile` timeout in `removeGitDataRepo` and logs an Art. 17 erasure-failure Sentry event
  (`feature:account-delete`, `op:git-data-bare-repo-erasure`). No repository exists yet, so nothing is
  left behind. These events are expected for the window, and only for the window: one outside a replace
  window is a real finding.
- The `soleur-git-data-prd` heartbeat reads `down` for the window. Once armed, the host-originated
  `soleur-git-data-host-prd` heartbeat pages about six minutes into a planned replace (period 60 s
  plus grace 300 s): announce the window first. Page, then auto-resolve after the new host's first
  ticks, is the normal shape. An incident still open after the new host's boot plus two ticks is a
  failed replace.

### The blocked-recovery window (from the #8189 merge until the fingerprint PR lands)

Both host-creating gates now call the root-key arm, and the arm refuses without the committed
fingerprint. So from the merge of #8189 until the fingerprint PR merges, **every git-data replace and
birth refuses** with `reason=fingerprint_file_missing` or `reason=data_source_absent`. If the git-data
host fails inside that window, it stays down until post-merge steps 1 and 2 are done.

- Web requests see nothing only while the flag is off; with it on, see
  [While the store is unavailable](#while-the-store-is-unavailable-13891).
- **Delete Account completes**, but each deletion waits up to the 30 s `execFile` timeout and logs an
  Art. 17 erasure-failure event (`op:git-data-bare-repo-erasure`). **Those events are expected in this
  window** while the host is down. No repository exists, so nothing is left behind.
- Keep the window short: run post-merge steps 1 and 2 back to back.

> **Not usable for the plaintext-free tree since #11194** (the last evidence commit predates the destroy; its gates still demand the destroyed addresses and its tree carries the destroyed id). The text below is the original, kept for the record.

**Break-glass for the rung-2 interlock (#8210).** `git_data_host_replace` calls
`git_data_rung2_rehearsal_gate`, which binds the landed evidence to a hash of the cloud-init
template, the render module and every payload it binds — **at the dispatched ref** — and reads
the evidence's commit provenance (so the job checks out with `fetch-depth: 0`; a shallow clone
HOLDs). An emergency replace is therefore refused whenever `main` has drifted since the last
rehearsal, including when the host is already down. The route:

1. Find the candidate: **the last commit that touched the evidence file**,
   `git log -1 --diff-filter=AM --format=%H -- apps/web-platform/infra/git-data-rung2-boot-evidence.env`
   (`--diff-filter=AM` skips a commit that deleted the file, as PR #8511 did), or any
   descendant of it up to the next change of a bound file. (Not the template's own log: those
   commits are where the template CHANGED, and by Guard 4 the evidence for a template always lands
   in a LATER, evidence-only commit — at every SHA that log prints the in-tree evidence is the
   previous one and the gate refuses with STALE EVIDENCE.)
2. `gh workflow run --ref` takes a **branch or tag name**, not a SHA: push a tag at that commit
   (`git tag rung2-known-good-<date> <sha> && git push origin rung2-known-good-<date>`), then
   dispatch `git-data-host-replace` with `--ref rung2-known-good-<date>`.
3. The ref must itself CARRY the interlock and the full-history checkout (i.e. be at or after the
   #8210 merge); a pre-#8210 ref has no interlock in its workflow, so dispatching one would be a
   bypass, which this paragraph does not license.

That ref is not a weaker payload — it is precisely the payload a rehearsal booted and reset. No
PR, no SSH, no gate edit; one tag push. Re-rehearse and land evidence for the newer payload
afterwards; do not carry the tag forward as a standing dispatch source.

**Escape hatch.** If the root-key apply cannot succeed (for example a provider or Doppler failure the
dispatch cannot get past) and a recovery replace is needed, the route is **a reviewed PR** that reverts
the `git_data_root_key_arm` call in both gates (`git-data-host-replace-gate.sh` and
`git-data-host-birth-gate.sh`), together with the suites that pin those calls. A replace after that
merge creates the host without the root key: git transport works, and dry runs read
`reason=auth_refused` until a PR restores the arm and the post-merge order runs. Do not bypass the gate
any other way.

### While the store is unavailable (#13891)

This covers every case where the web app cannot reach the store with `GIT_DATA_STORE_ENABLED=true`: the volume did
not reopen (`stage:luks_reopen` above), the host is down or partitioned, or the store is frozen for a cutover.
Sessions keep working on the web host's local copy; nothing is refused.

- **A stale project.** A conversation whose worktree is not on this web host opens from GitHub, which can be behind
  the user's latest saved work. One whose worktree is here opens as it was left, which can be behind work saved from the
  other host (#15006). In both cases the app writes a host-only `overlay-pending` marker
  (`<WORKTREE_ROOT>/.soleur-markers/<workspace>/`, per user) and the user sees the card **"Latest version not
  loaded"** in the chat after the session starts.
- **Changes not backed up.** A session end whose save fails writes a `backup-pending` marker; the user sees **"Not
  backed up yet"** live, or at the next session start on the same web host.
- **The agent is told.** While a marker holds, both runners append a fixed "Project history notice" to the system
  prompt: never claim the work is saved; for a stale project, never recreate missing files without asking.
- **No overwrite on recovery.** Every save first compares the store with the local tree. A newer or diverged store
  tip is kept on a `soleur-store-tip-<sha12>` branch before the main push (op `git-data-store-tip-rescued`); a check
  that cannot finish skips the push (op `git_data_prepush_check_failed`, under `feature:worktree_lease`).
- **When it clears.** The card goes away at the first session start after a save succeeds. A card after a rescue
  clears one session later; the tester learns how to get the set-aside work back from the 3a message (R2), by asking
  Soleur in chat.
- **Not covered.** Today, the KB browser, scheduled runs and the support chat show no card (#13993). The pre-push
  check still applies to every save. The support chat also gets no agent notice: `cc-dispatcher.ts` appends it only
  when the persona runs the repo lifecycle (`runRepoLifecycle`), and support does not. Marker erasure covers only the
  host that runs it (#13992). A redeploy changes what users see: see
  [Hold web redeploys](#hold-web-redeploys-while-storage-is-down-13891).

### Outage flow: page to tester message (#13891)

Each step reads one named signal; none relies on a signal a later step re-fires.

1. **The page.** Sentry alert `git-data-unavailable` (rule `sentry_alert.git_data_unavailable`, ops
   `git-data-unavailable` and `git-data-store-tip-rescued`, tags `reason`, `phase`, `user_id_hash`) emails the
   operator. `reason` is one of `store_offline`, `store_frozen`, `host_unreachable`, `other`. Three more,
   `copy_behind`, `copy_diverged` and `copy_update_failed`, are about one working copy and not an outage: they have Sentry
   issues of their own, and none of the steps here applies. Go to
   ["A session start that could not load the saved work"](./unsaved-copies-at-a-redeploy.md#a-session-start-that-could-not-load-the-saved-work). If the host-side
   `stage:luks_reopen` fatal also fired, work the table above in parallel. The page's message is static; `reason` and
   `phase` are tags, so for the reasons of an outage each op has ONE Sentry issue: read the reasons from the tag values, not
   from separate issues.

   `reason=other` lumps together a pre-push check failure, a push backlog (a save with more than 1024 differing refs:
   the first 1024 landed, the rest go out on the next save), a membership check that could not answer at session
   start or end (a Supabase blip: the saved work was not loaded, or the save was refused and the backup marker written), a replication queue shed, a refused
   replication, a fresh clone that found more than 256 rescue heads (none fetched), a fresh clone whose rescue-heads
   fetch failed, a session-end save that found more than 256 store-only heads (none fetched), and a deploy or crash
   before a save was pushed (#14696). Read the companion line in Better Stack to tell them apart:

   ```bash
   doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since '<outage start>' --grep 'pre-push store check failed'
   doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since '<outage start>' --grep 'git-data push backlog'
   doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since '<outage start>' --grep 'authorization indeterminate'
   doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since '<outage start>' --grep 'queue_shed'
   doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since '<outage start>' --grep 'store-catch-up'
   doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since '<outage start>' --grep 'replication refused'
   doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since '<outage start>' --grep 'rescue heads over cap'
   doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since '<outage start>' --grep 'rescue heads fetch failed'
   doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since '<outage start>' --grep 'too many store-only heads'
   doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since '<outage start>' --grep 'git-data-shutdown-waiting-saves' --grep 'git-data-mint-retry' --grep 'could not mint a tenant client'
   doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since '<outage start>' --grep 'git_data_push_cut_failed' --grep 'git-data replication push failed'
   doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since '<outage start>' --grep 'git-data-unavailable'
   ```

   **Shallow-store helper pushes and refusals (#15060, ADR-068 addendum 2027-01-01).** A failed push companion row
   (`op: git_data_replication_push`, message `git-data replication push failed`), as well as `git_data_push_backlog`
   and `git_data_prepush_check_failed`, carries two closed fields:
   `carrier` (`none`, `landed_with_cut`, `landed_without_cut`, `failed`) and `refusal` (`missing_objects`,
   `shallow_lock`, `timeout`, `connection`, `other`). A failure with `carrier=landed_with_cut` together with
   `refusal=missing_objects` would disprove the shallow-cut diagnosis and warrants immediate investigation.
   When `op: git_data_push_cut_failed` fires with `reason: store_shallow_locked` in two saves an hour apart,
   together with a failed weekly maintenance run, a stale `shallow.lock` file was left in the store repository
   (automated cleanup is tracked in #15131; do not treat this as a client fault and follow the no-SSH telemetry
   diagnosis first). A leftover helper ref (`refs/soleur/worktrees/<worktreeId>/carry`) stays in the store only
   while some ref of that workspace keeps failing on every save; weekly maintenance keeps its commits for two
   weeks after the ref is deleted. Because an automated DSAR export reads heads only (`fetchWorkspaceForExport` in
   `git-data-client.ts`), an access request handled by e-mail covers the whole store copy and must also include
   any leftover helper ref in the requester's own namespace (CLO ruling L2).

   One damaged workspace can also page, with no storage outage: a tag is there but its commit is missing or unreadable. The
   save first fetches that commit again from the store, and this is normally enough. If the store cannot supply it, the
   local copy is corrupt, or the full download takes longer than 60 s, the fetch fails and the save reports op
   `git_data_replication_push`, for this one workspace only. If the fetch passes and the
   commit is still missing, the line is `pre-push store check failed` with reason `tag_target_missing`. A local annotated
   tag that lost its commit gives reason `local_git_failed` with exit status 128. In all three cases nothing from that
   workspace is saved until the tag is repaired or, after a timeout, a later fetch succeeds, so do not wait for its quiet
   session end before releasing. If the local copy is corrupt, each failed download can leave a `tmp_pack_*` file in the
   workspace, and every save tries again.
   Releasing has a cost for that user: the next session starts from a fresh clone, without the unsaved work and without a
   card that says so. That work stays on disk only in the retained generation. This holds while `WORKTREE_CARRY_UNSAVED` is
   not `true`; with it, see [unsaved-copies-at-a-redeploy.md](./unsaved-copies-at-a-redeploy.md). Read "Hold web redeploys"
   in this file first, note the workspace on the incident, and keep that generation until the work is recovered.

   Six of these can fire while storage is up, so the card stays and the page is sent, but it is not an outage:
   `git-data-shutdown-waiting-saves` with a `count` above 0 at the page's time (the process went down before a save was
   pushed; most never reached storage, but a save can also have been queued behind a slow one or have just failed its push, so
   check the other searches too),
   `git-data push backlog` (the save worked, it was only too large for one pass; Sentry
   `feature:worktree_lease op:git_data_push_backlog`), `authorization indeterminate` (the membership check, not the
   store, failed; Sentry `feature:git-data-authz` with `extra.reason=indeterminate`, `op:fetch-deny` at session
   start and `op:write-deny` at session end; the same check also
   logs `git-data authorization threw` or `could not mint a tenant client` when it threw instead), and `rescue heads over
   cap`, `rescue heads fetch failed` and `too many store-only heads` (the user's tree stays stale). A `git-data-mint-retry`
   line alone is not a failure: the save was still retrying its sign-in token. The `rescue heads over cap` line carries the
   page's `user_id_hash`; drop that tester from the step 2 list (no outage message). For every other line, take
   the `user_id_hash` of the `git-data-unavailable` rows with `reason=other` at the same time (last search;
   `phase=session_start` for `rescue heads fetch failed` and `store-catch-up`, either phase for
   `authorization indeterminate`, `phase=session_end` for the rest). The lines themselves carry
   only a `count`, a workspace hash, a longer `userIdHash` that never equals the step 2 value, or, for
   `store-catch-up`, a step, an error name and git's exit code or signal. The stale-tree pair's
   Sentry events are `feature:git-data-client op:git-data-rescue-heads-fetch` and
   `feature:worktree_lease op:git_data_store_heads_over_cap`. Match those hashes against step 2 and drop the tester
   too, unless storage is also down for them.

   **A `store-catch-up` line counts here only with `step=fetch`.** With `errName=GitDataAuthorizationError` the
   membership check failed, not storage: drop that tester from the step 2 list. With another `errName` and
   `reason=other`, the line does not say what was slow. Send the message only if a second sign shows that storage was
   down at that time: any event with `store_offline`, `store_frozen` or `host_unreachable`, or a heartbeat that is
   not up (first read of step 5). Without such a sign, send no message: the card already tells the tester. For the
   other steps, go to "A session start that could not load the saved work".

2. **Who is exposed.** List the hashed users on the issue, then hash each tester's user id and match:
   `doppler run -p soleur -c prd -- scripts/sentry-issue.sh --tag-values <issue-id> user_id_hash`, then, from
   `apps/web-platform`, `doppler run -p soleur -c prd -- npm run --silent hash-user-id -- --sentry-tag <tester-user-uuid>`.
   No SSH and no database read of tester data.
3. **Message them.** Variant 1 of the tester template within about 30 minutes, to the matched testers only. Variant 2
   at each promised "Next update by".
4. **Whose work was set aside (the set-aside lookup).** Repeat step 2 on the `git-data-store-tip-rescued` issue, if
   one exists. Those testers get pick-list R2 in variant 3a; a tester the lookup ran for and did not list gets R1.
5. **All-clear.** After storage has answered for about 15 minutes and at least one session has ended with no new event
   on the `git-data-unavailable` issue (`scripts/sentry-issue.sh <issue-id>`, read `lastSeen`), send 3a (set-aside
   lookup ran) or 3b (it could not run). "Storage has answered" means both reads below pass:

   ```bash
   # The soleur-git-data-host-prd heartbeat reads up (read scope only):
   doppler run --only-secrets BETTERSTACK_API_TOKEN_READONLY -p soleur -c prd_terraform -- \
     env -u SHELLOPTS -u BASH_ENV -u BASHOPTS bash --noprofile --norc -c \
     'BS_TOKEN="$BETTERSTACK_API_TOKEN_READONLY" exec bash apps/web-platform/infra/arm-heartbeats.sh --status soleur-git-data-host-prd'
   # After a reboot only: a luks_reopen_ok row exists since the outage started:
   doppler run -p soleur -c prd -- bash scripts/sentry-issue.sh --host-events soleur-git-data --stage luks_reopen_ok \
     --start <outage start, e.g. 2026-12-11T09:00:00> --end <now>
   ```

   The first is the [Liveness heartbeat](#liveness-heartbeat-9438) `--status` read; the second is the success-row read
   under the boot-reopen table above.

### Hold web redeploys while storage is down (#13891)

A web redeploy does not keep worktrees or markers. Each deploy mounts a fresh worktree generation: `infra/ci-deploy.sh`
creates a new `prod-<ts>` directory under `WORKTREE_HOST_ROOT=/mnt/data/worktrees`, binds its `worktrees/` onto the
container's `WORKTREE_ROOT` (`/var/lib/soleur/worktrees`), and reaps the previous generation after the swap. The
markers live inside the generation (`<WORKTREE_ROOT>/.soleur-markers/`). So a redeploy:

- **discards** every unmarked tree and every `overlay-pending` card. The user's next session starts from a fresh clone
  with no card;
- **retains on disk** a generation that holds any `backup-pending` marker (or whose marker probe errors), and pages
  `generation_retained_backup_pending`. In a `marked` generation only the marked workspaces and their marker
  directories are kept: every unmarked working copy in it is deleted (`pruned_count`), and erasure tombstones are applied
  to it on every redeploy (CTO R4, CLO M1-M2). A `probe_failed` generation (its marker
  directory cannot be read) keeps every working copy except tombstoned workspaces, and its marker directory, but its
  `<gen>/claude` and every `.dsar-export-*` the reap can list are deleted (CLO G1); an unlistable generation or a
  failed delete leaves the rest of it in place. A failed delete in any generation (EIO, EBUSY) stops further deletion
  in that generation only and keeps it as `delete_failed`; the reap goes on to the other generations. A
  `ws_probe_failed` workspace is kept as if marked.

  `delete_failed_count` counts each of these: a failed delete, in either mode; a generation the reap cannot list
  (`probe_failed`, or a `marked` or `ws_probe_failed` one, CLO H2 C2); in a `probe_failed` generation, a `worktrees` or
  `.soleur-markers` directory that cannot be listed, or that its parent lists but stat cannot see (a symlink or a
  regular file there is not counted); an `.erased` directory that cannot be listed (its generation is kept as
  `probe_failed`, since its tombstones cannot be read); a refused or failed tombstone write-ahead (every generation that
  holds a tombstone is then kept as `probe_failed`); and a failed drop of a carried hash.

  **Carried tombstones.** Before it deletes anything, an except-mode reap copies every tombstone hash it collected into
  the active generation's `<gen>/worktrees/.soleur-markers/.erased/`, because reaping a generation also deletes the
  tombstones it holds. A pass that ends with `delete_failed_count=0` removes the hashes it copied: every tombstoned
  copy is gone. Otherwise the hashes stay in the active generation, so the next redeploy still reaches a tombstoned
  copy this pass could not delete. A pass that does not finish (`reap_rc=`) leaves them there too.

  A page with `mode=single ... retained=<gen>:delete_failed` comes from the cleanup after a canary rollback or a
  `production_start_failed`. Single mode checks no markers, so it means the reap could not delete that new generation,
  not that the generation holds a `backup-pending` marker.

  Level: `warning`; `error` when 3 or more generations are retained, any is retained for a reason other than
  `marked` (`probe_failed`, `ws_probe_failed`, `delete_failed`), `delete_failed_count` > 0, any is older than 30 days
  (`stale_count` > 0; `first-boot` always counts as stale; CLO M3), or the except-mode reap container exits non-zero
  (detail `reap_rc=<rc> retained=unknown`: the pass did not finish).
  The marked trees are the only copy of those users' unsaved changes, and the app cannot reach them: the new container
  mounts only the new generation, so the user sees no card and the agent gets no notice for them.

  **Reading it (no SSH).** `infra/ci-deploy.sh` (`worktrees_luks_emit`) sends it straight to Sentry as the message
  `worktrees LUKS generation_retained_backup_pending` (tags `feature:workspaces-luks`, `op:workspaces-luks-drift`,
  `reason:generation_retained_backup_pending`), so it arrives through the `workspaces-luks-drift` rule as a LUKS-drift
  email; `extra.detail` names `retained_count`, `delete_failed_count` and the retained generations. It groups into the workspaces LUKS drift
  issue: `doppler run -p soleur -c prd -- bash scripts/sentry-issue.sh 135268270 --latest-event`. The same line goes
  to the host journal (`WORKTREES_LUKS: reason=generation_retained_backup_pending level=<level> ... retained_count=<n>`),
  which Better Stack holds:
  `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since '<deploy start>' --grep 'generation_retained_backup_pending'`.
  The [LUKS runbook](workspaces-luks-cutover-6604.md) verdict table points back here.

- `Operator-reserved:` deleting a retained generation. It destroys the only copy of the unsaved changes in it. A
  follow-up (#13997) adds a merge-pipeline workflow that backs up the marked trees of a retained generation;
  until it lands, leave retained generations in place.

The hold keeps the changes reachable by the app until storage is back and they have been saved:

1. At the first page: `gh workflow disable web-platform-release.yml`.
2. Re-enable only after 15 minutes of healthy storage plus one quiet session end (outage flow step 5):
   `gh workflow enable web-platform-release.yml`.
3. A redeploy that cannot wait (a security fix) is the operator's call. Its cost is the list above: every unmarked
   tree and every stale-project card goes, and every marked tree becomes unreachable from the app until the follow-up
   backup runs. Note it on the incident, with the `generation_retained_backup_pending` event if one fired.

## Breach-triage trigger

Open an incident (`/soleur:incident`) and route it to the CLO for an Art. 33 assessment when any of
these is seen:

- a run log or artifact showing root-key material;
- any workflow run, on any branch, that received `DOPPLER_TOKEN_GIT_DATA_ROOT` outside the `cutover`
  job of `git-data-cutover.yml`, including a callee that received it through `secrets: inherit`
  (`reusable-release.yml` receives every repo secret from `web-platform-release.yml` and
  `version-bump-and-release.yml`) and then referenced it;
- an unexplained change to the Hetzner key labelled `soleur-role=git-data-root`, or a create gate
  refusing `reason=fingerprint`, `reason=key_count` or `reason=name`;
- a root-key apply refusing `verdict=git_data_root_key_fingerprint_mismatch` or
  `verdict=git_data_root_key_remint_refused`;
- a dry run refusing `verdict=store_not_empty` or `verdict=flag_already_true` (remedies under the
  verdict map; the rehearsal's planned `proof` before the Level 2 deletion is the one expected
  `store_not_empty`, see the run sheet);
- a dry run refusing `verdict=store_not_on_mapper`, `verdict=cutover_frozen`, or
  `verdict=store_unverified reason=marker_mismatch` with no matching boot FATAL;
- a `git-data-root-key` state object or `soleur-git-data-root` Doppler access that no dispatch explains.
- (keyward B-2, #13890) a git-data reopen or enroll failing `class=tls_cert` (the keyward edge served a
  chain outside the embedded roots), or the daily watcher's chain probe failing on a certificate
  outside the embedded roots: either one can mean an interception of the key-release path;
- (keyward B-2) a `recipient_sha256` mismatch: the window helper refusing because the commit's pinned
  recipient does not match the operator's identity, which can mean R would be escrowed to a key the
  operator does not hold;
- (keyward B-2) any `keyward_unpaired_replace` row (Sentry `git-data-keyward-unpaired`) that the
  operator did not dispatch, or whose `unpaired_reason` does not explain it.

For the keyward triggers, record the incident in `knowledge-base/legal/breach-register.md` through
`/soleur:incident`, run `bun apps/keyward/bin/keyward-admin.ts lock --lock-key --reason "<trigger>"`
first (it stops every release; the Doppler path still opens the volume), and do not open a new window
until the cause is understood.

Before any repository exists, a leaked root key already reaches the host's own Doppler token
(`prd_git_data`, #6167). Once repositories exist, a leak is likely an Art. 33 event (ADR-220 D4).

## Multi-host DNS rewire

Not part of the read-only proof. `cloudflare_record.app` (`dns.tf`) stays single-host until the
ADR-068 Phase-3 GA flip, which also brings the out-of-band second web host into rotation (ADR-143 D2).
That rewire is sequenced by #8211 together with the real cutover; the design constraint stays recorded
in the `dns.tf` header.

## After the real cutover (owned by #8211)

These stay recorded for the rebuild; none applies to the read-only proof.

- **Sequence for the first real flip.** See the [Real-flip run sheet](#real-flip-run-sheet-8211); the items below are the verification and soak it points to.
- **Verification (observability only).** Sentry `feature:control_plane_route level:error` = 0 (after
  confirming healthy placement events exist), `feature:worktree_lease level:error` = 0,
  `feature:git-data-authz cross_tenant:true` = 0 (a `level:warning` tag). Since #8572,
  `feature:worktree_lease level:error` also counts push **pin faults** (`pin_fault:*`), which were
  invisible to it before: the Error-path push report reached Sentry as `feature=pino-mirror`. Every
  **other** push failure (a fence reject, a transport error, a timeout) still arrives that way and
  stays invisible to this query (#8629), so also read Better Stack:
  `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since '<window start>' --grep 'git-data replication push failed'`
  must print nothing. The `soleur-git-data-prd`
  heartbeat reads `up` through the API read above.
- **Backstop: `origin` is a strict subset of git-data.** `replicateToGitData` force-pushes all refs,
  while `syncPush` commits only `knowledge-base/**` and reroutes protected pushes. After any rollback, do
  not decommission the LUKS volume until git-data-only writes are reconciled.
- **Soak follow-through (gates GA close).** ≥7 days with zero fence false-rejects, zero cross-tenant
  denials and zero `control_plane_route` failures, via
  `scripts/followthroughs/phase3-ga-soak-5274.sh` and a `follow-through` tracker
  (`followthrough-convention.md`), whose directive carries `secrets=SENTRY_AUTH_TOKEN`. When it closes,
  ADR-068 moves `adopting` → `accepted`.
- **Replication-signal read (#11704).** During the soak, `scripts/followthroughs/git-data-replication-signal.sh --since '<stamp>'` must read `MARKERS_PRESENT`; only that verdict satisfies the signal before the owner is told the soak passed. It is presence evidence of at least one replication in the window, not per-user coverage (the marker is rate-capped per process and one synthetic account can satisfy it). `ZERO_MARKERS_WITH_SESSIONS` is the alarm (live sessions with no replication-success marker), `NO_SESSIONS` and `READ_UNCLEAN` are unresolved, never a pass. The pause check in the flip preconditions is a precondition-time read, not a lock held across the sequence: the R1 sequence re-reads the control line immediately before and after the dispatch, the finalizer unwinds on failure, and the go gate aborts on any `new_sessions_paused=0` row (accepted gap, ruled by the CTO agent 2026-10-31).

## keyward B-2 handover (#13890)

B-2 wires keyward into the git-data host (ADR-341 amendment 2026-12-14; operating manual:
`apps/keyward/README.md` "Host client (slice B)"). O1 (the recipient commit) and O2 (the merge)
happen on the PR. The steps below are the operator's after merge; each command is printed verbatim
by the step named, and the values in `<…>` come only from that CI output. `window`, `arm` and
`ack-recovery` are keyward custody acts: an agent prints them and never runs them.

<!-- lint-infra-ignore start: operator-typed keyward custody acts (ADR-341, binding brief); an agent prints these and never runs them -->
| # | When | Act | Command |
|---|---|---|---|
| O3 | After the first green scheduled run of `scheduled-keyward-host-watch.yml` | Rung-2 rehearsal | `bun apps/keyward/bin/keyward-window-line.ts --label rehearsal --no-pin`, type the `window` line it prints, then dispatch `git-data-rung2-rehearsal.yml` (`confirm=REHEARSE-GIT-DATA`, `dry_run=false`). At the replace arm the job prints `bun apps/keyward/bin/keyward-window-line.ts --label rehearsal --no-pin`: run it, then type the window line it prints (D-3: the helper derives `--expect-kek` and `--discard-unacked-recovery` from keyward's status). Within 24 h of boot #2's enroll: `pass show keyward/age-identity \| bun apps/keyward/bin/keyward-admin.ts ack-recovery --label rehearsal --expect-r-sha256 <r_sha256> --expect-age-r-sha256 <age_r_sha256>` with the values the rehearsal prints. See `git-data-rung2-rehearsal.md` "keyward on the rehearsal host". |
| O4 | After the rehearsal | Evidence PR | Merge the evidence PR (the rung-2 evidence file and the ledger rows' measured `pqc_evidence`). |
| O5 | After O4, with B-3 deployed and testers given the notice | First prd window and replace | Dispatch `git-data-host-replace`. When its log prints `polling window-open` it also prints the primary IPv4 and `bun apps/keyward/bin/keyward-window-line.ts --label prd --pin-ipv4 <ip> --commit <sha>`. Run that helper, then type the `window` line it prints. The job sees the window and applies. A `plan_only=true` dispatch prints the same IPv4 and helper line in a run that completes without applying. |
| O6 | Inside O5's maintenance slot | Verification reboot | Dispatch `git-data-host-reboot.yml` (`confirm=REBOOT-GIT-DATA`); it reboots through the Hetzner API and waits for `luks_reopen_ok unlock_path=keyward`. |
| O7 | After O5's readback | Acknowledge R | `pass show keyward/age-identity \| bun apps/keyward/bin/keyward-admin.ts ack-recovery --label prd --expect-r-sha256 <r_sha256> --expect-age-r-sha256 <age_r_sha256>`, values only from the replace job's readback printout. |
<!-- lint-infra-ignore end -->

### When the replace refuses

- **`verdict=no_window`.** No `prd` window opened within 20 minutes. Re-dispatch and open the window
  while the job polls. If keyward itself is unreachable and the host must be replaced anyway, the
  only bypass is `unpaired_replace=true` with an `unpaired_reason` that starts with the confirm word
  `UNPAIRED-REPLACE:` followed by why. An override run reads the window once, not for 20 minutes
  (D-7): if you still want the replace paired, open the window before dispatching. Without an open
  window it sends the audit to Sentry (pages `git-data-keyward-unpaired`) and Better Stack first;
  one sink failing writes `::error UNAUDITED` and proceeds, both failing refuse
  `verdict=audit_unsent`. It restarts slice C's 14-day clock, and the new host opens through Doppler
  only.
- **`verdict=asset_missing`.** A pinned asset (the `keyward-host` binary for the active arch or a
  liveness file) is not published or does not match its pin. Re-run the publish workflow for it
  (`keyward-host.yml` on main, or `publish-git-data-assets.yml`) and re-dispatch.
- **`verdict=pin_unreadable`.** The job could not read the primary IPv4 from Hetzner. Fix the read
  (token, API) and re-dispatch; never type an address from anywhere else.
- **`verdict=b3_rule_unreadable`.** The Sentry rule list could not be read (HTTP other than 200, or a
  body that is not an array). On 401 or 403 rotate `SENTRY_ACTIONS_RO_TOKEN`; otherwise wait out the
  Sentry outage, or, if users are locked out now, dispatch with the typed `unpaired_replace` override,
  which bypasses this verdict too (D-2) and sends the audit before apply, tagged `b3_rule=unreadable`. The run then ends
  `verdict=b3_rule_bypassed` (window open, paired enroll) or `verdict=unpaired_override` (no window); the
  audit also carries `window=open|none`. Either verdict pages `git-data-keyward-unpaired` only when Sentry
  takes the audit: in a Sentry outage (the usual cause of this verdict) the audit lands in Better Stack
  only, with `::error UNAUDITED`, and pages no one.
- **`verdict=b3_absent` or `verdict=b3_unverifiable` (the T5 deadlock exits).** The running web image
  lacks B-3's `git-data-availability.ts`, the `git-data-unavailable` rule is missing, disabled or
  listed twice, or the running build could not be verified from `/health` (unreachable, no 40-hex
  `build_sha`, or not on `main`). Nothing bypasses these, by design (PR-C8, kept by D-2): a git-data
  replace without B-3 shows users a broken state instead of the unavailable notice. The exits are on the web side:
  if web was rolled back past B-3, roll web forward (a release that contains B-3) and re-dispatch;
  if the rule is missing or disabled, restore it with `gh workflow run apply-sentry-infra.yml --ref main -f reason="restore git-data-unavailable"`
  (or merge the fix under `apps/web-platform/infra/sentry/`) and re-dispatch; if web itself is down, recover web first. A bypass would be
  an operator risk acceptance recorded in a new ruling, not a flag in this workflow.

### When the host falls back to Doppler

Every keyward failure on the host opens the volume from Doppler in the same boot (phase 1); users see
no outage. On `label=prd`, a failure row (`luks_reopen_fallback`, `keyward_enroll`) pages `git-data-keyward`, throttled
per (rule, issue group): each distinct message is its own Sentry issue, so a repeat of the same class and reason within
`frequency_minutes` (50) does not page again; resolve each open issue once it is handled. A `label=rehearsal` row pages
no keyward rule, and exit 19 (`local_not_enrolled`) is an info row that pages only `git-data-keyward-hygiene` (it is
tagged `kw_warn=1`). Read the row's `fallback_class` and `fallback_reason` and
look them up in the README's exit-code table. A birth enroll failure row (`keyward_enroll`
`mode=birth`, `op=` names the step) leaves the host unenrolled; the repair is a new window plus a
replace, never SSH. A `keyward_enroll` row tagged `mode=reprint` (a reprint fault on a later boot,
or `reason=reprint_enable_failed op=launch` at birth) is not a birth verdict and is no reason to
replace: the readback keeps polling for the birth outcome and prints a `reprint fault` warning.

The info rows (`luks_reopen_ok`, `keyward_enroll_ok`) page only on `label=prd` and only when tagged
`kw_warn=1`, through `git-data-keyward-hygiene`: swap present, `keyslots` at 16 or more (enroll row),
or a reopen that found the host unenrolled (exit 19 `reason=local_not_enrolled`: a failed birth
enroll or an unpaired replace; repair is a window plus a replace). The row's `swap`, `keyslots` or
`reason` tag names which one.

### When `git-data-boot-fatal` names `keyward_host_dl` or `liveness_fetch`

The host is up and serving: both fetch stages are non-blocking and the volume opens from Doppler.
**Do not replace in a hurry.** `keyward_host_dl` means no `keyward-host` binary was installed, so the
host is unenrolled and every later reopen falls back (`luks_reopen_fallback fallback_reason=binary_absent`,
paged). `liveness_fetch` means the liveness timer was never armed, so the
`soleur-git-data-host-prd` heartbeat is blind. Check the asset (`keyward-host.yml` or
`publish-git-data-assets.yml` publish run, and that the prerelease asset matches its pin), fix and
re-publish it, then plan a replace with a `prd` window in a maintenance slot.

### Rollback

- **Before O5 (no host runs the new template).** Revert the code PR. The per-merge apply would then
  plan a destroy of `hcloud_primary_ip.git_data_v4`, which `prevent_destroy` and Hetzner's
  `delete_protection` refuse, so the revert keeps the resource out of the destroy: either keep the
  resource declared and unattached, or add a `removed { from = hcloud_primary_ip.git_data_v4
  lifecycle { destroy = false } }` block and release the address later on purpose. The published
  prereleases stay; they are immutable and harmless.
- **After O5 (the host runs keyward).** A revert changes the template hash, so the rung-2 gate re-holds
  and blocks the replace that would return the host to Doppler-only. Fix forward instead: Doppler
  already opens the volume on every keyward failure, so the host keeps serving while the fix lands.
  A full return to the old template needs a rehearsal of the reverted template and its evidence PR,
  then a replace. The keyslot added at enrollment stays in the LUKS header (add-only; slice C's
  `retire` removes it).
- **Untargeted local applies are out of bounds.** This root is CI-only; no workflow gate can see a
  raw local apply, so none is a rollback path. All printed break-glass full-apply routes invoke
  `apps/web-platform/infra/scripts/break-glass-apply.sh` (#14149, ADR-341 D-9(ii)), which delegates
  credentials through `scripts/lib/doppler-read.sh tfapply` and mechanically refuses any mutation,
  import, or move of the 11 protected git-data resources (`hcloud_server.git_data` via
  `apply_target=git-data-host-replace` only; LUKS volume/attachment/passphrase/network/firewall/boot-token
  and primary IP never mutated in break-glass).
- **Between merge and O4.** The merge changes the template hash, so the rung-2 interlock refuses
  every git-data replace until O4's evidence PR lands (as in "The rung-2 emergency-replace gap").
  If the host is lost in that gap, revert B-2 (as "Before O5" above): the reverted template matches
  the committed rung-2 evidence again, so the replace route opens, on the Doppler-only template.

## References

- Dispatch workflows: `.github/workflows/git-data-cutover.yml`, `.github/workflows/apply-git-data-root-key.yml`
- Script: `apps/web-platform/infra/git-data-cutover.sh`; flag precheck: `apps/web-platform/infra/git-data-flag-precheck.sh`
- The wipe (#10138): `apps/web-platform/infra/git-data-wipe.sh` (provider API half), `apps/web-platform/infra/git-data-wipe-assert.sh` (host half, sent over `MODE=wipe_assert`), `scripts/lib/git-data-wipe-runs.sh`, `scripts/lib/git-data-boot-signal-poll.sh`, `tests/scripts/test-git-data-wipe-wedge.sh`; ADR-239 (DL-2), ADR-241 amendment 2026-10-14
- Root-key Terraform root: `apps/web-platform/infra/git-data-root-key/`
- Create-gate arm: `tests/scripts/lib/git-data-root-key-arm-gate.sh`
- ADR-220 (access and credential), ADR-068 (cutover design), ADR-149 (birth route)
- ADR-237 (SSH host keys are pinned); web-1 pin: `apps/web-platform/infra/web-1-ssh-host-key.pub`; capture: `scripts/capture-web-1-host-key.sh`; known_hosts writer: `.github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh`; redeploy: `.github/actions/dispatch-web-redeploy/track.sh` (inline `pin_load` step in the apply jobs; standalone lever `git-data-cutover.yml` `mode=redeploy`)
- Soak script: `scripts/followthroughs/phase3-ga-soak-5274.sh`
- Convention: `knowledge-base/engineering/operations/runbooks/followthrough-convention.md`
