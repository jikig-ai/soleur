# Runbook — `registry-luks-recut` (encrypt the zot store volume)

**What this does:** destroys the container registry's storage volume and rebuilds it encrypted.

**What you lose:** the store's entire contents, with **no cover while it is empty**. See
[The empty-store window](#the-empty-store-window).

> **Corrected 2026-08-04.** This line previously read *"nothing permanent… that volume is a mirror
> of images that also live in GHCR; it refills automatically. You do lose a window where deploys
> pull from GHCR instead."* **That is false and was the most dangerous sentence in this file** — it
> is the first thing a reader sees, and it told them the destroy was covered. GHCR stopped being
> readable on 2026-07-30 (#7071): the read PAT is revoked (401) and the minter is disabled (403
> DENIED). The images *are* still in GHCR and CI can still read them, but **no host can**, so
> nothing pulls from GHCR during the window. This runbook's ordering windows were accepted
> 2026-07-24, six days before that change, and nothing re-read it afterwards.

**Everything below runs from GitHub Actions. There is no SSH in this runbook.**

---

## What authorizes a recut

**In one sentence:** a recut is authorized only when CI has just proven, *by executing it*, that
every image reference production depends on can be re-materialised into an empty registry from
GHCR — a source that survives the destroy. The full reasoning, the three rejected candidates and
the per-predicate fail-open analysis are in
[ADR-169](../../architecture/decisions/ADR-169-what-authorizes-destroying-the-sole-pull-path.md).

This **replaced** the previous condition rather than repairing it. The old gate authorized a
destroy on "GHCR covers the empty-store window"; #7071 retracted that premise (the host→GHCR read
PAT is revoked and the minter is disabled), and the operand that measured it went permanently dark.
Between 2026-07-30 and #7277 the gate refused unconditionally — it could not be fired at all,
including during the incident it exists to recover from.

### 🚧 The remaining blocker — this dispatch is still not necessarily fireable

**#7277 was necessary but is not sufficient** (and is now closed, by PR #7290). After the D10 gate
authorizes, the recut still runs `stock_preflight_gate`, and the registry server type must be
orderable **in this host's datacenter**, AND RE-MEASURED EVERY TIME — availability moves in both
directions on a days timescale (`cx23` in `hel1-dc2` changed direction twice across twelve days,
once inside 24 hours — series and sources at `zot-registry.tf`, anchor "STOCK REALITY"), so a
reading from a previous dispatch authorizes nothing. **The type this gate probes is `cpx22` as of
#7309 — probe THAT, not `cx23`.** Firing this dispatch is also what converts the repin from
declared to billing: +€14.00/mo (`expenses.md`, the `CPX22 (registry)` row). Measured 2026-08-05: `cx23` was orderable in `nbg1-dc3`
but **not** in `hel1-dc2`, where this host runs (#6460). A recut dispatched while that holds aborts
at the stock gate.

**Re-probe rather than trusting that date.** Stock moves without notice and a revert needs a
*second* successful create, so the reading that matters is the one taken immediately before firing.
Read `locations[].available` from `GET /v1/server_types?name=<type>` (never the mere presence of a location
entry — the type stays supported while availability is zero, which is the whole distinction; the old
`/v1/datacenters` endpoint was removed, HTTP 410); `apps/web-platform/infra/zot-registry.tf` carries the last
recorded probe (taken on the removed `/v1/datacenters`; use the probe command in the header of
`tests/scripts/lib/stock-preflight-gate.sh` instead). The durable fix is #7309.

> ### ⚠️ Do NOT route around it with `registry-region-migrate`
>
> When the stock gate aborts, both the recut's abort text and older revisions of this runbook point
> onward to `registry-region-migrate`. **That dispatch has none of this one's guards**: no typed
> confirm token, no volume id-pin, no live posture probe, and **no D10 authorization gate at all**
> (ADR-096 accepted residual, #6946). It accepts a similar bare-create shape and will get the same
> destroy through unguarded.
>
> Deleting the old blocked-state banner removed what used to stop an operator at line 5, so this
> caveat is stated here deliberately: the banner's removal must not convert a hard stop into a
> signpost toward the unguarded path.

#### And check the `user_data` budget FIRST — this one fails *after* the destroy

The stock gate above is the survivable blocker: it aborts before anything is destroyed. The
`user_data` size cap is **not**. Hetzner rejects a server CREATE whose stored `user_data` exceeds
**32,768 B**, and the recut's create runs *after* its destroy — so an over-cap config strands the
sole pull path with the store already gone.

Run this before dispatching. It needs no credentials and touches nothing, but it **does need
`terraform` on `PATH`** — it measures with terraform's own `templatefile`/`base64gzip`, which is
the method Hetzner measures by (never `gzip -9`, which overstates headroom), and since PR #7300
(merged 2026-08-06) it renders the same `replace(..., local.registry_rationale_strip, "")`
expression `hcloud_server.registry` renders. Both halves matter; see the caution below for what
happened when only the first was true.

```bash
bash apps/web-platform/infra/registry-userdata-budget.sh; echo "exit=$?"
```

Read the **verdict**, not a remembered number. Re-run it; do not trust a figure quoted here or in
an issue, because the payload changes with every `cloud-init-registry.yml` or pin edit.

| Exit | Meaning | Action |
|---|---|---|
| `0` | Under cap | Precondition clear — **provided the run actually measured**; see the SKIP trap below. |
| `1` | Over cap | **Do not dispatch.** Read the `CAUSE:` line the gate prints — it distinguishes a broken strip regex from real payload growth, and they need different fixes. |
| `2` | Unmeasurable, or the render failed a sanity assertion | **Do not dispatch.** Unmeasured. |

`headroom` must be **> 0**, strictly. The gate fails at `stored_bytes -ge cap`, so a headroom of
exactly `0` is a FAILURE — an earlier revision of this section said `≥ 0`.

> **The SKIP trap — the one way this check lies to you.** With `terraform` absent the script prints
> `SKIP — terraform not on PATH` and **exits `0`**. Exit `0` is also what "under cap" looks like, so
> a shell without terraform produces a *clear* precondition having measured nothing at all. Read the
> output, never just `$?`. If you see `SKIP`, the precondition is **UNMEASURED, not cleared** —
> install terraform and re-run before dispatching anything destructive.

> **A superseded measurement, kept as a caution.** This section used to read *"Measured 2026-08-05
> on `main`: 36,404 B stored, −3,636 B headroom — OVER CAP"*, and told the operator that #7299 would
> fix it by extending `registry_rationale_strip`. Both were wrong: the strip
> was **already applied** — the gate was rendering `templatefile(...)` bare, so it measured a payload
> terraform never produces. Re-measured against the real expression the same tree stores roughly
> **9.4 kB, with ~23 kB of headroom**. Deliberately imprecise — `base64gzip` is Go's `compress/gzip`,
> so the exact byte count is terraform-build-dependent (9,404 B and 9,408 B were both measured, on
> different builds, during this change). A figure quoted to the byte is what this section is trying
> to stop being.
>
> **The gate itself was fixed by PR #7300 (merged 2026-08-06).** It now extracts the strip from
> `zot-registry.tf`, applies it, prints an `after strip` figure, and fails closed on a strip it
> cannot parse. So the discriminator that used to be needed here is gone — the numbers above are
> history, not a live caveat.
>
> That is why this section quotes a command and a verdict shape instead of a byte count: the
> hard-coded figure is what told operators the recut "must not be dispatched at all" for days.

This check is deliberately **not** a D10 predicate: D10 authorizes on the *pull path* being
re-materialisable, and a property of the host the destroy replaces cannot gate that destroy without
violating the independence criterion (ADR-169). It is a dispatch precondition, and it lives here.

### What the gate now checks

| | Predicate | On failure |
|---|---|---|
| **A0** | Inventory derived from production's own `/health` version + `build_sha` and committed pins, with zero reads of zot | ABORT |
| **A1** | Every required pin resolves at GHCR | ABORT, classified |
| **A2** | **The restore is rehearsed into a throwaway registry and blob-verified** — this is the pass condition | ABORT |
| **A3** | Non-vacuity floor: the required set is fully resolved | ABORT |
| **A4** | Sink credential graded live at the Cloudflare Access edge | ABORT only on a **measured** dead count |

**Nothing in this gate observes production zot before destroying it, and that is deliberate.** A
draft carried a live write probe ("A5") against prod zot. It was removed by architecture ruling
(ADR-169) because its only distinctive abort arm — an htpasswd credential rejection — fires on a
divergence the recut itself repairs: `/etc/zot/htpasswd` is baked at boot from Doppler, and the
recut replaces the host, re-baking it from the same value in the same apply. A5 would have blocked
the recovery on the condition the recovery cures, and sent you to "rotate `ZOT_PUSH_*`" when the
remedy was the dispatch you were already running.

What still covers each half: the **Cloudflare Access edge** credential survives the destroy and is
graded pre-destroy by A4, which ABORTS on a measured dead count. The **htpasswd** credential does
not survive the destroy, and is exercised post-destroy by `registry_store_restore` against the host
it actually applies to — with a non-retryable exit `5` that routes to the measure-first section
and says not to rotate first (see the restore exit-code table below).

---

## Before ANY destructive step: try the read-only inventory lever FIRST

**Everything below this heading destroys something. This does not.** Before the cold-vehicle
re-verification, before Step 1 and before Step 2, dispatch the inventory lever and read its number.

> **This lever has never executed in production.** Same discipline this runbook already applies
> to the recut itself ("shipped with ZERO live executions") — it applies here too. At the time
> of writing, runner egress to the pinned Better Stack ingest host is **unproven**, and #7339
> is the open follow-through whose sole job is to observe a real marker. So the FIRST dispatch
> is also the first test of the path.
>
> Read the outcome, not just the number. `outcome=partial` or `enumeration_complete=false`
> means the sweep did not finish and `delta_gb` is a LOWER-bounded guess that runs HIGH —
> every truncation path inflates it, which is the direction that makes destroying the store
> look justified. A `delta_gb` under ~3 GB is not distinguishable from zero at all. If the run
> produces no marker, that is a fact about the lever, not evidence about the store.

```
gh workflow run registry-zot-inventory.yml
```

It runs entirely from GitHub Actions, is read-only (`GET`/`HEAD` only, pull-user credentials, no
`docker login`), changes nothing on the host and touches no Terraform. It walks the registry's OCI
API over the existing Cloudflare-Access-gated `registry.` ingress and emits a
`SOLEUR_ZOT_INVENTORY` marker to Better Stack, then reads it back before the run goes green. The
workflow comments the line and its interpretation onto #7339 (the dedicated tracker; #7247 is the incident, which closes and would take the record with it).

**Why this comes first.** The reason an operator reaches for a recut is almost always "the store
is full and the registry is down". This lever answers *what is actually consuming the volume* —
the question `SOLEUR_ZOT_DISK` structurally cannot answer, because it reports `pcent` with **no
per-path breakdown**. A recut destroys the store and rebuilds it encrypted; it does not diagnose
anything, and firing it without the number means destroying the only copy of the evidence.

**How to read the number, and what it does not license:**

- Require `enumeration_complete=true`. An incomplete sweep (`manifest_errors > 0`, a failed
  `tags/list`, an unfollowed `Link` header) produces a large `delta_gb` that is indistinguishable
  from the finding. `enumeration_complete=false` licenses **no** conclusion — re-dispatch.
- `delta_gb` is an **upper bound on unreferenced bytes**, not a measurement of them. Two candidates
  with different remedies are zot's dedupe cache DB and orphaned `.uploads/` staging. The lever
  distinguishes neither. **Assert no cause from it.**
- A `delta_gb` under about **3 GB is not distinguishable from zero** — `pcent` excludes ext4's root
  reserve, which is ~2.95 GB on a 59 GB filesystem.

**What it cannot do.** It cannot reclaim, restart, or change host config. No zot user holds
`delete` (measured), and every write-shaped remedy needs a cloud-init-written config change, i.e. a
host replace — which, until the recut first fired on 2026-08-10 (run 31437037877), was the unfired-recut fatal
(#7287, closed 2026-08-12) this runbook was written inside. So the inventory is not an
alternative to the recut; it is the measurement you must have **before** deciding the recut is the
right destroy. See [ADR-172](../../architecture/decisions/ADR-172-ci-side-observability-emission-and-read-only-registry-inventory.md).

---

## Before the FIRST-EVER fire: cold-vehicle re-verification (REQUIRED)

*First fired 2026-08-10 ([run 31437037877](https://github.com/jikig-ai/soleur/actions/runs/31437037877)); this
section is now the checklist for a future recut.*

This dispatch shipped with **zero live executions**. Its guard *logic* is well covered by tests,
but its *live* surfaces have never run against production. Since #7277 those surfaces are: two
Hetzner API probes, one Better Stack read, **GHCR-read-from-a-runner under `packages: read`**, the
**throwaway-zot rehearsal**, the **`/health` parse**, and — highest-stakes of all, because it runs
*after* the irreversible step — the **post-destroy real restore over the CF Tunnel**. (The Sentry
query that used to be listed here no longer exists.) They would otherwise first execute at the single highest-stakes
moment: an irreversible destroy of the store.

> ### Amendment 2026-08-09 — the throwaway-zot rehearsal has now run live, and it caught something
>
> The paragraph above is retained as the record of the pre-first-fire state. It is no longer
> wholly true: **one of the four cold surfaces has now executed against production.**
>
> A recut was dispatched on 2026-08-09 (Actions run 31333047132) after all five checks below
> passed. It **aborted safely** — `verdict=REFUSED predicate=A2`, `registry_luks_recut` skipped,
> **nothing destroyed**. A0 derived the inventory (`v0.249.4` / `f838839ef11119ac46f4d38ccf926472dee393a8`),
> A1 resolved 4/4 required pins at GHCR, A3 met its floor, A4 was `unmeasured` (non-aborting).
>
> The **throwaway-zot rehearsal** — cold surface #2, whose wall-clock and peak runner disk ADR-169
> recorded as unmeasured — failed on its first live run with restore exit `6`:
>
> ```
> crane: Error: validating children: failed to validate image
> Manifests[1](sha256:0aa3be0e…): validating layers: gzip: invalid header
> ```
>
> The cause was **not** the store. `ghcr.io/jikig-ai/soleur-web-platform` is a buildx OCI index
> whose `manifests[1]` is an attestation manifest (`vnd.docker.reference.type=attestation-manifest`,
> `platform: unknown/unknown`) carrying one `application/vnd.in-toto+json` layer — plain JSON,
> never gzipped. `crane validate` walks index children and tries to gunzip every layer. Validating
> that child digest **directly at GHCR**, a registry the recut never WRITES to (it does read from it, on every entry, via `crane digest` and `crane copy`), reproduced it
> identically, which is what established it as a validator false positive rather than corruption.
>
> **Why this matters beyond the fix.** A2 is the gate's declared PASS condition, so this made the
> dispatch structurally unfireable — during exactly the incident it exists to recover from, and for
> the second time (the first was the `APP_DOMAIN_BASE` read corrected 2026-08-06). And the real
> restore runs the **same engine on the same code path**: without the pre-destroy rehearsal the
> recut would have destroyed the store and only then hit this, stranding production with an empty
> store, no pull path (the host→GHCR edge is dead per the 2026-07-30 amendment), and an
> unclassified exit 6. Rehearse-before-destroy is what caught it — evidence for ADR-169's
> independence criterion, not against it.
>
> Fixed by verifying index blob completeness **per child** (platform children keep
> `crane validate --remote`; attestation children are verified by blob presence via `crane blob`,
> which never decompresses) plus a named `LAYERFORMAT` class so this shape can never again surface
> as an unclassified exit 6. Both suites had **zero** attestation/in-toto/gzip coverage before this
> — the same hermetic-fixture gap this document already records for the app-domain derivation.
>
> **What is now warm, and what is still cold.** Corrected 2026-08-10 — an earlier revision of this
> paragraph listed the two Hetzner probes as cold on the reasoning that "the recut job was
> skipped". That reasoning was wrong: **both Hetzner probes live in the `registry_pull_path_gate`
> job, not in `registry_luks_recut`**, and both reported `success` in run 31333047132's step list.
>
> The paragraph this amends enumerates **six** surface groups. Five of them executed:
>
> | Surface | State | Where it ran |
> |---|---|---|
> | Hetzner volume/posture probe (D4) | **executed** | gate job, step `Resolve recovery posture (D4 live existence probe)` |
> | Hetzner server-type availability probe | **executed** | gate job, step `Pre-rehearsal server-type availability probe` |
> | GHCR-read-from-a-runner under `packages: read` | **executed** | gate job, A1 resolved 4/4 required pins |
> | `/health` parse | **executed** | gate job, A0 derived `version` + `build_sha` |
> | throwaway-zot rehearsal | **executed** | gate job — and it FAILED, which is this amendment |
> | Better Stack heartbeat read | **still cold** | recut job (skipped) |
> | post-destroy real restore over the CF Tunnel | **still cold** | `registry_store_restore` (skipped) |
>
> "Executed" is not "measured": the rehearsal aborted at verification 2, so the two quantities
> ADR-169 records as unmeasured — its wall-clock and peak runner disk — remain unmeasured. The
> in-recut *invocation* of `stock_preflight_gate` is also still cold, even though the Hetzner API
> surface it uses was exercised by the pre-rehearsal probe. Re-run the five checks below before
> the next attempt; five surfaces having executed does not retire the section.

So the five checks below are **required before the first fire**, not advisory. If any fails, fix it
and re-verify. **Do not proceed with a degraded gate** — a gate that cannot fail is worse than no
gate, because it gets read as evidence.

1. **The D10 gate can go BOTH red and green.** The suite leads with the green row — the
   criterion whose absence let an unpassable gate ship — and carries one positive control per
   abort class:

   ```bash
   bash tests/scripts/test-registry-pull-path-health.sh
   bash tests/scripts/test-registry-restore-from-ghcr.sh
   ```

   No Doppler wrapper and no `SENTRY_AUTH_TOKEN`: **the gate no longer reads Sentry at all.** The
   previous version of this check ran the suite under `doppler run -c prd_terraform` and named a
   rotated `SENTRY_AUTH_TOKEN` as the failure mode; both stopped describing the gate at #7277.

   **Also check the gate's LIVE INPUT, not only its logic.** The suites above are hermetic — they
   would stay green against a workflow wired to a source that does not exist, which is exactly
   what shipped. Run the derivation itself and confirm it yields a bare base domain whose
   `/health` answers:

   ```bash
   bash scripts/derive-app-domain-base.sh            # expect: soleur.ai (stdout), resolution line on stderr
   bash scripts/derive-app-domain-base.test.sh       # the derivation's own unit suite
   bash tests/scripts/test-registry-d10-workflow-wiring.sh   # proves the workflow USES it
   curl -s -o /dev/null -w '%{http_code}\n' "https://app.$(bash scripts/derive-app-domain-base.sh)/health"
   ```

   The `curl` must print `200`, and it must be built from the script's own output rather than a
   typed domain — a hand-typed URL tests your typing, not the gate's input.

   **Assert no Terraform override is in play.** The derivation honours `TF_VAR_app_domain_base`
   ahead of the committed default, mirroring Terraform's own precedence. Absent an override the
   committed `variables.tf` value IS what Terraform applied; if one appears, that is the value
   production runs on and the base changes with it:

   ```bash
   [[ -z "${TF_VAR_app_domain_base:-}" ]] && echo "no exported override"   # tier 1 reads the PROCESS ENV
   doppler secrets -p soleur -c prd_terraform --only-names | grep -c APP_DOMAIN_BASE || true   # expect 0
   ```

   The first line is the one that matches this step's heading: the derivation's override tier
   reads `TF_VAR_app_domain_base` from the environment, so a Doppler check alone would pass
   while an exported override silently drove the `curl` above it. Measured 2026-08-06: no
   export, and `APP_DOMAIN_BASE` absent from **all 13** configs. The secret the old gate read
   never existed anywhere.

   **Also assert the host variable has not drifted.** `app_domain` and `app_domain_base` are
   INDEPENDENT Terraform variables, and `app_domain` is the one with a live lever — `APP_DOMAIN`
   IS present in `prd_terraform` (`app.soleur.ai`), so `TF_VAR_app_domain` is injected on every
   apply. A domain move performed the only way it can be performed today would shift production
   while the gate kept measuring the old host:

   ```bash
   doppler secrets get APP_DOMAIN -p soleur -c prd_terraform --plain   # expect app.<derived base>
   ```

   The derivation aborts on a *committed* divergence by itself; this covers the live-override
   half, which it deliberately cannot see (reading Doppler is what this change removed from the
   gate).

2. **Both Hetzner probes return the shape the gate parses.** The read/write `HCLOUD_TOKEN` was
   evicted from `prd_terraform` at ADR-241 O10 — a `doppler secrets get` of it resolves empty.
   These probes are GETs, so the Read-permission `HCLOUD_TOKEN_READONLY` (still in
   `prd_terraform`) is the credential; the read/write name is Tier-B only, delivered to
   workflows through the `infra-credentials` loader on a Tier-B environment (see
   `inngest-server.md` step 0.5 / `infra-credential-tiers-8209.md`).

   ```bash
   HCLOUD_TOKEN=$(doppler secrets get HCLOUD_TOKEN_READONLY -p soleur -c prd_terraform --plain)
   curl -s -H "Authorization: Bearer $HCLOUD_TOKEN" \
     'https://api.hetzner.cloud/v1/volumes?name=soleur-registry-store' | jq '.volumes[0].id'
   curl -s -o /dev/null -w '%{http_code}\n' -H "Authorization: Bearer $HCLOUD_TOKEN" \
     'https://api.hetzner.cloud/v1/servers?name=soleur-registry'
   ```

   An API change here makes the id-pin's provenance step fail *after* you have already typed the
   confirm token.

3. **The heartbeat is still where the poller looks, with the timings it assumes.** Confirm
   `betteruptime_heartbeat.registry_prd` exists in state and that `zot-registry.tf` still declares
   `period = 60` / `grace = 30`. The poller's residual window is derived from those numbers.

4. **Re-read the ordering-window records** in the ADR-096 amendment against the current
   `zot-registry.tf` and `cloud-init-registry.yml`. They were accepted as of 2026-07-24; if either
   file changed since, the accepted windows may no longer be the real ones.

5. **Schedule the fire immediately before a planned release** — see
   [The empty-store window](#the-empty-store-window).

---

## `registry-host-replace` cannot perform a recut (it is the boot-problem lever)

`registry-host-replace` **keeps** the storage volume, so it cannot re-encrypt or empty the store.
Only `registry-luks-recut` replaces the volume: it supplies all three `-replace` targets itself, as
one atomic apply. A hand-rolled `terraform apply -replace` that misses the volume is likewise a host
replace, not a recut.

The boot code refuses any volume that is neither blank nor LUKS — by design, so it can never
silently wipe your data. A replaced host reopens a LUKS volume (the reuse arm), which makes
[`registry-host-replace`](registry-host-replace-dispatch.md) the right tool for an ordinary boot
problem.

**Before dispatching it, read the newest heartbeat row** (the query in
[`registry_store_not_luks` fired: triage](#registry_store_not_luks-fired-triage)). Proceed only if
that row is under an hour old and reads `store_luks=yes` **and** `store_escrow=ok` (or `pending` on
a boot under 2 h old). Any other value — including `fail_key_absent`, `indeterminate`, `stale` or
`none` — or no row in the last hour means stop and use the triage table: a replace alone does not
fix those, and some of its arms end in a replace only after the key is restored.

> **History (dated).** Until the first recut (2026-08-10,
> [run 31437037877](https://github.com/jikig-ai/soleur/actions/runs/31437037877): the
> `registry_luks_recut` job succeeded, and the `registry_store_restore` leg failed on a doppler-token
> defect fixed by PR #7430, commit `4aef468c80`) the volume was plaintext ext4, so a replaced host
> refused it and the registry went dark. From 2026-08-04
> ([run 30926215332](https://github.com/jikig-ai/soleur/actions/runs/30926215332)) to that recut,
> `registry-host-replace` was blocked too: the #6929 LUKS resources were declared but absent from
> Terraform state, so a replace pulled them in and its destroy-guard aborted with `out_of_scope=2`.
> Both levers were unavailable in that window — see #7278 for the missing in-place restart lever.
> Current posture lives in one place: the `hcloud_volume.registry` row of
> `scripts/encryption-posture-ledger.json`.

---

## Step 1 — Get the volume id

One command. (Do **not** look for this in a drift run's logs — it is not there. The drift workflow
captures its plan into a variable, so the `Refreshing state... [id=...]` line never reaches the log.)

```bash
HCLOUD_TOKEN=$(doppler secrets get HCLOUD_TOKEN_READONLY -p soleur -c prd_terraform --plain)
curl -s -H "Authorization: Bearer $HCLOUD_TOKEN" \
  'https://api.hetzner.cloud/v1/volumes?name=soleur-registry-store' | jq -r '.volumes[0].id'
```

The lookup is a GET, so the Read-permission `HCLOUD_TOKEN_READONLY` is sufficient. The read/write
`HCLOUD_TOKEN` was evicted from `prd_terraform` at ADR-241 O10 (a `doppler secrets get` of it
resolves empty) and reaches workflows only through the `infra-credentials` loader on a Tier-B
environment — see `inngest-server.md` step 0.5 / `infra-credential-tiers-8209.md`.

## Step 2 — Fire it

```bash
gh workflow run apply-web-platform-infra.yml \
  -f apply_target=registry-luks-recut \
  -f confirm=RECUT-REGISTRY-LUKS \
  -f expected_registry_store_volume_id=<the id from Step 1> \
  -f reason='encrypt the zot store volume (#6929)'
```

The id you pass is a **safety pin**: the job refuses to run if that address turns out to point at a
different physical volume than the one you named.

---

## If it stops: what each failure means and what to do

The job prints a line of counters before it decides. Find your case here.

| What you see | What it means | What to do |
|---|---|---|
| `requires confirm=RECUT-REGISTRY-LUKS` | Typo, or you used the *workspaces* recut token. | Re-fire with the right token. Nothing happened. |
| `requires expected_registry_store_volume_id` | The id was missing or not a plain number. | Re-run Step 1 and re-fire. Nothing happened. |
| `registry-pull-path-health: A0 ABORT` | Could not derive the restore inventory: `/health` unreachable, unparseable, or missing `version`/`build_sha`. | **Nothing was destroyed.** This names the HTTP read, which is the only thing A0 measures. `/health` is served by already-running containers and survives a zot outage, so it is not a zot symptom — check that `app.<domain>/health` answers. Do **not** go looking for `APP_DOMAIN_BASE` in Doppler: it is not there, in any config, and was never the source. A base-domain problem surfaces as the separate `derive-app-domain-base` error below, not as A0. |
| `::error::derive-app-domain-base[D10-PREPARE]: …` or `[D10-VERDICT]` | The base domain could not be derived from `apps/web-platform/infra/variables.tf` — the file is missing, `variable "app_domain_base"` has no readable `default =`, or the value is malformed (a scheme, a slash, whitespace, no dot, or an `app.` prefix). | **Nothing was destroyed** — the bracketed phase says so. The message names the file and the variable. This is a committed-config problem, not a credential one: no token to rotate, no secret to set. |
| `::error::derive-app-domain-base[registry-bridge]: …` | Same derivation, but from the **refill leg** (`registry_store_restore`), which runs AFTER the destroy. | **The store is already gone.** Do NOT read this as a pre-destroy abort — go to the restore-failure rows below, not the ones above. The same marker also appears in `reusable-release.yml` and the two inngest image builds, which have nothing to do with a recut. |
| `registry-pull-path-health: A1 ABORT` | A required image could not be resolved at GHCR. The message carries the classified cause. | **Nothing was destroyed.** On `NOTFOUND`, note the wording: GHCR returns the same error for *absent* and *not visible to this credential*, so check the job's `packages: read` permission before concluding a tag was deleted. |
| `registry-pull-path-health: A2 ABORT` | The **rehearsed restore failed**, so the pass condition was never established. The message names the restore engine's exit code. | **Nothing was destroyed.** Map the code with the restore table below — the rehearsal exercises the same engine the real restore uses. |
| `registry-pull-path-health: A3 ABORT` | The inventory came in below its declared floor — fewer required images resolved than production depends on. | **Nothing was destroyed.** This is the anti-vacuity guard; the message names which pin was missed. Do not lower the floor to get past it. |
| `registry-pull-path-health: A4 ABORT` | The registry-push Cloudflare Access token is **measured dead**. | **Nothing was destroyed.** This is the one arm where rotation genuinely is the remedy. Rotate the CF Access service token, then re-fire. `unverifiable`/`unmeasured` do **not** abort and are not accusations — do not rotate on those. |
| `volume_provisioned=0` | The plan would **keep** the volume — the exact footgun above. | Do not force it. Re-fire this dispatch (it supplies the `-replace` flags). If it repeats, the resource is missing from state — reconcile before retrying. |
| `volume_id_mismatch=1` | The address points at a **different** volume than you authorized. | **Stop.** Do not re-fire with a different id until you know why state disagrees with reality. |
| `luks_key_touched=1` | The encryption key is not in the isolated Doppler config yet, so Terraform wants to create it. | Run `bash apps/web-platform/infra/scripts/break-glass-apply.sh` (the `OPERATOR_APPLIED_EXCLUSIONS` break-glass route; mechanically refuses protected git-data mutations per ADR-341; read the plan first by `cf-lb-a-record-gaplessness-verify.md`, "Pre-step for any local full-root run") so the key lands, then re-fire. |
| `logs_secret_destroyed=1` | The plan would delete the logging token; the rebuilt host would fail to start without it. | Reconcile the plan. Do not proceed. |
| `out_of_scope=1` (or more) | The plan touches something outside the registry. | **Never widen the allow-set.** This is the only thing protecting the web host and the sole copy of `/mnt/data`. Reconcile the plan. |
| `stock-preflight ABORTED` | The job's closing line now renders the real class itself — `stock-preflight ABORTED (class=<x>)` — with class-specific advice (#9510). `class=stock` — Hetzner reports no capacity for the replacement host right now; `class=config` — the plan names a type or location Hetzner does not list; `class=unreachable` — no 2xx answer (a bare `curl exit` is usually transient, but an `api_error=` of `deprecated_api_endpoint`, `unauthorized` or `forbidden` is not); `class=malformed` — Hetzner answered 2xx in a shape the gate does not accept, which is **not** a shortage; `class=plan` — an abort about the plan itself (unreadable JSON, a create with no address/type/location); `class=mixed` — two creates failed on different classes: read every `::error::` line above it. | **Nothing was destroyed.** For `class=stock`: wait and re-fire. For `class=unreachable`: re-fire **once** if it is a bare curl exit other than 22 or `api_error=rate_limit_exceeded`, otherwise do **not** blind re-fire. For `class=config`, `class=malformed` and `class=plan`: do **not** re-fire — read the `::error::` line and fix the plan, the token or the contract first. If the type is unavailable in this datacenter generally (#6460), see the caveat in [What authorizes a recut](#what-authorizes-a-recut) **before** reaching for `registry-region-migrate` — that dispatch has no confirm token, no id-pin, no posture probe and no D10 gate (#6946). |
| `probe` / `did not report the pinned volume absent` | The job saw a "resume" shaped plan but the volume still exists. | This is a state problem, not a recut. Reconcile with `terraform import` — never let it `create`. |

### If the apply itself fails partway

Re-fire the **same** command, with the **same** confirm token and the **same** id. The job detects a
part-finished recut on its own (it checks Hetzner directly to confirm the old volume is really gone)
and resumes. There is no special flag.

### If it finishes but the registry never comes back

The job waits for the rebuilt registry to check in and fails loudly if it does not. Three causes,
and they need different fixes:

- **The restore failed after the store was destroyed.** *This is the highest-stakes failure mode in
  the design, and it was missing from this list before #7277.* The host may be perfectly healthy
  while the store is empty or partial — a partial store is **worse than an empty one**, because tag
  lookups succeed for some refs and fail for others, so the symptom presents as a confusing
  per-image outage rather than an obvious total one. Look at the `registry_store_restore` job, map
  its exit code in the table below, then follow its row (the engine is resumable and the job itself
  retries only exit 3; exits 1 and 4 are not retryable, exit 5 only after its measure-first reading, and exit 6 is not retried by the job but is safe to re-run by hand — see their rows).

- **It refused the volume.** Recoverable — *after a successful recut* the volume is encrypted, so
  `registry-host-replace` is the right tool for this. (It was **not** available before the first
  recut on 2026-08-10: that dispatch aborted `out_of_scope=2` — see the dated history above.)
- **The disk was never attached in time** (`reason=device-absent`). This one **never self-heals**;
  it needs a full recut.

Tell them apart with:

```bash
doppler run -p soleur -c prd_terraform -- \
  scripts/betterstack-query.sh --since 1h --grep SOLEUR_ZOT_DISK
```

#### Restore exit codes — one operator action each

`scripts/registry-restore-from-ghcr.sh` exits with the codes below. Its own header table lists
exit 1 (input or manifest faults), as do the restore step's annotation and the row below. Codes
consumed as a single boolean would be a contract nobody can act on, so each maps to exactly one
action.
The **rehearsal** (D10 A2) runs the same engine, so the same table reads both.

| Code | Meaning | What to do |
|---|---|---|
| `0` | Every required reference restored **and** blob-verified, signature present. | Nothing. The window is closed. |
| `1` | **Input or manifest fault** — the engine refused its arguments or the pin manifest (floor, entries, zero or duplicated required pairs, an unreadable or unparseable file) **before any network call**. A correct refusal, not an engine defect. | This attempt wrote nothing; the store is unchanged by this step. **Re-running the job fails identically** — it re-downloads the same `registry-restore-pins` artifact. The restore step passes fixed arguments, so check the manifest. The traceable route to an exit 1 here is the resume arm: it skips the rehearsal verdict step, so the engine never ran on this manifest in this run, and the gate's own manifest check only asserts that `.entries` is an array carrying at least the resolved entry count (it does not apply the engine's required-disposition, distinct repo:tag or floor checks). Read the engine's own `::error::` line in the job log (`gh run view <run-id> --log-failed`; no SSH) and fix the cause it names. Do not file it as an engine defect; the one case worth filing is an engine line naming a check the rehearsal gate accepted on the same manifest, because that is the gate and the engine disagreeing. There is no restore-only dispatch; a new `registry-luks-recut` with the NEW volume id (Steps 1 and 2 above) re-derives and re-rehearses the manifest before destroying anything, but that path is unmeasured for this failure. At the rehearsal (D10 A2) the same code aborts with nothing destroyed: re-run the dispatch, and if it recurs read the engine's message. |
| `2` | **Source unavailable** — GHCR could not be read. | Treat the store as unverified: exit 2 can fire after earlier entries were copied (while resolving a later entry's source, or reading a signature). Check the job's `packages: read` permission and GHCR status. **Not** proof the images were deleted: GHCR returns the same error for *absent* and *not visible to this credential*. A message beginning *the crane login command for ghcr.io ... failed locally* means the login COMMAND failed on the runner (e.g. a crane without `--password-stdin`, a missing crane, an unwritable `DOCKER_CONFIG`); it is not a statement about the images. Once the cause is cleared (GHCR readable, `packages: read` granted), re-run the job; the engine is resumable. |
| `3` | **Sink unavailable** — the registry did not accept or serve a request; earlier entries may already be copied, so the store may be partly refilled. **Retryable**, and the job already retries it: a replaced host can outrun the Cloudflare Tunnel's re-convergence. | If it exhausted its retries, confirm the registry host is serving, then re-run the job. |
| `4` | **Verification failed OR the engine could not verify the shape** — a digest mismatched (including the new GHCR↔sink *signature* digest parity check), a blob is missing (including an *attestation* or *signature-bundle* child's blob), a **layer's content does not match its declared mediaType**, a signature is absent, or the engine met an artifact shape it declines to walk (see the ENGINE-CAPABILITY note below). | **Read the message before deploying anything — exit 4 now covers two different situations.** If the message names a digest mismatch, a missing blob or an absent signature, the store contents are not trustworthy: do not deploy. NOT retryable; read the per-entry lines. A digest, blob or signature failure means the copy is landing wrong, not that it was interrupted. A layer-format failure names **two causes the engine cannot tell apart**: the bytes really do disagree with the declared mediaType (corruption), OR the layer is legitimately not gzip (an uncompressed/zstd layer, or a child this engine failed to classify as an attestation) — a validator artifact. The message carries the discriminating command: re-run the identical `crane validate --remote` against `ghcr.io/<repo>@<child-digest>`; if GHCR fails the same way the store is fine. Also reaches exit 4: an index whose child list is empty, a child with no digest, a **nested** index child, an index with no platform child at all, an attestation manifest declaring no blobs, a sink manifest whose `.manifests` is not an array, and a sink manifest that is not JSON. SHAPE failures reproduce identically; capture the per-entry line and file it. At the image read-back and the signature read/copy sites, exit 4 is a measured absence only: a read or copy fault there that the engine cannot classify, or classifies as corruption or layer format, exits **6**, not 4 (see that row). |
| `5` | **Credential unusable** — absent, empty, or **rejected** by the sink. **Not retryable as-is.** | Retrying unchanged only burns the window; re-run only after the measure-first reading below says the credential was not the cause. **Do NOT start by rotating anything** — see "If the sink rejects the credential" immediately below. A message beginning *the crane login command for the sink ... failed locally* means the login COMMAND failed on the runner (e.g. a crane without `--password-stdin`, a missing crane, an unwritable `DOCKER_CONFIG`); read the quoted crane line before rotating anything. |
| `6` | **Could not classify** — a failure shape the engine does not recognise, including a failure to read an image back or to read or copy its signature whose crane error matches no known shape, or whose class (corruption, layer format) those sites treat as unverified rather than absent (the message says `class: …`). | Read the crane stderr in the per-entry line before acting. Do **not** assume the images are absent. A re-run is safe and resumable (crane skips blobs the sink already holds), but the job does not retry 6 itself: after reading the stderr, re-run the job by hand. The store stays unverified until a pass ends in exit 0. An unrecognised crane error is worth filing if it recurs. **This arm has been wrong before**: on 2026-08-09 the first live A2 rehearsal exited 6 on `gzip: invalid header`, a *validator* false positive over a buildx attestation manifest, not a store problem. That shape is now classified, so read the stderr and re-run before drawing any conclusion about the store. For `class: CONTENTMISMATCH` or `class: LAYERFORMAT`, run the discriminating `crane validate --remote` from row 4 against GHCR first. |
| `78` | **Traced invocation only** — the engine was run under `bash -x` (or `SHELLOPTS=xtrace`) with a registry credential in the environment and refused before any network call, so the token never reaches the engine's own trace (a parent shell's trace is outside this guard). | Nothing was written. Remove the trace (`-x`, `SHELLOPTS`, `BASH_ENV`) and re-run. The diagnosis channel is the per-entry `::error::` lines and the quoted crane stderr, not a trace; a trace needs a hand-edited copy with a throwaway token. The apply workflow's restore step and the gate's A2 abort both name 78 as a traced invocation, after the engine's own `[FATAL]` line. |

> #### ENGINE-CAPABILITY refusals inside exit 4 (added #7410)
>
> Exit 4 now carries two populations, and they need opposite responses:
>
> | The message says | What it means | What to do |
> |---|---|---|
> | digest mismatch / missing blob / absent signature / signature digest parity mismatch | The store is genuinely wrong. | **Do not deploy.** |
> | *"is an index nested inside another index"*, *"declares no digest"*, *"is an index with no children"*, *"declares a config but NO layers"*, *"`manifests` field that is not an array"*, *"an unrecognised shape"* | The engine **declines to verify a shape it has never measured**. The store may be perfectly healthy. | Do not deploy either — but the fix is a code change, not a re-copy. Capture the per-entry line and file it against the engine. Re-running reproduces it exactly. |
>
> The distinction matters because the first population motivates destroying and re-restoring, and
> the second motivates neither. Conflating them is how a healthy store gets a second unnecessary
> recut — and it is the same "could not measure" vs "measured, and it is bad" collapse that ADR-169
> forbids in the gate's own verdicts.
>
> **The discriminating command has a blind spot on signature children.** The row above tells you to
> re-run `crane validate --remote ghcr.io/<repo>@<child-digest>` and conclude the store is fine if
> GHCR fails the same way. For a **sigstore bundle child** that command gunzip-fails at GHCR
> *always*, healthy or not — the bundle layer is plain JSON and was never gzipped. The conclusion
> it yields ("a validator artifact, store fine") happens to be correct for the healthy case, but
> the command has no power to detect a genuinely corrupt bundle child, so it is not evidence. For
> a signature child, use `crane blob ghcr.io/<repo>@<blob-digest>` and compare against the sink.

### If the sink rejects the credential (exit `5`, or a bridge `docker login` failure)

**Read this before touching Doppler.** The obvious move — rotate `ZOT_PUSH_*` — is the one that can
make this permanent. `/etc/zot/htpasswd` is baked **once, at boot**, from the Doppler tokens
(`cloud-init-registry.yml` §2g). A rotation therefore leaves the running host authenticating
against a value no client still presents: it makes the rejection permanent, until the
host is replaced again. Hand-editing Doppler does **not** re-bake a
running host — and note the exit-5 message names `soleur/prd` while the host bakes from the
isolated `soleur-registry/prd`.

**This also covers a bridge failure, which is the more likely way you meet this.** The
`cf-tunnel-registry-bridge` step runs BEFORE the restore engine and its `docker login` is the first
thing that authenticates against the rebuilt htpasswd — so an htpasswd divergence usually surfaces
there, as a fail-closed bridge error, not as exit 5. That error deliberately says a
`websocket: bad handshake` does **not** by itself distinguish an edge refusal from an origin that
is down or restarting. It is telling you the truth: do not guess. Measure.

**Measure first — no SSH required.** The host reports the divergence itself:

```bash
doppler run -p soleur -c prd_terraform -- \
  scripts/betterstack-query.sh --since 1h --grep SOLEUR_ZOT_DISK
```

Read `htpasswd_push_matches` on the most recent line:

| value | what it means | what to do |
|---|---|---|
| `true` | The host agrees with Doppler. The rejection is **not** an htpasswd divergence. | **Do not rotate.** Treat it as an edge/availability fault: confirm the registry host is serving, then re-run the restore job (it is resumable). |
| `false` | The bake has diverged from Doppler. | The remedy is a **re-bake, not a rotation**: dispatch `registry-host-replace`. It re-runs the registry cloud-init and **preserves the store volume**, so it costs nothing you have already restored. Then re-run the restore job. |
| `unknown`, or no line at all | The host is not reporting. `unknown` is the DEFAULT here, deliberately — "cannot tell" is never conflated with "does not match". | **Do not rotate on an unmeasured signal.** Establish why the heartbeat is silent first. |

A rotation is correct **only** as a Terraform-mediated change followed by a host replace, so that
the new value and the bake move together. That is a deliberate operation, never a first response to
a red job.

---

## The empty-store window

After the destroy the store is **empty**, and the chained `registry_store_restore` job refills it
automatically in the same run. The window is now **bounded by that job** rather than by the next
release.

> **Corrected 2026-08-04, superseded 2026-08-05 (#7277).** This section once read *"Deploys still
> work — they pull from GHCR."* They do not: since #7071 the host→GHCR edge is dead (read PAT 401,
> minter 403 DENIED), and `model.c4` calls it a DEAD EDGE where *"every traversal ends
> `image_pull_failed`"*. That correction still holds — what changed is that the window now has an
> automatic, fail-loud ending.

What the window costs while it is open:

- **Nothing can pull.** Any host reboot, replacement or new deploy has no registry to pull from.
  There is still no second source; the restore is CI-mediated, not a mirror.
- **Already-running containers keep serving**, so there is no *immediate* user-facing outage. Do
  not over-read that: the fleet is **one restart away** from one — an OOM kill, a Hetzner host
  event, a Docker daemon restart or a kernel update during the window turns it into a hard outage.
- **The window is SILENT.** It is not marked by a `ghcr-fallback` alert: that signal fires only
  inside the *success* branch of a GHCR pull, so with GHCR unreadable it cannot fire at all.
  **Absence of alerts during this window is not evidence of health.** Watch the
  `registry_store_restore` job instead — that is the signal.
- **Rollback narrows.** The restore carries only the **required** pin set, so immediately
  afterwards there is no older image in the store to roll back to, even though `ci-deploy.sh`
  treats rollback to an older image as a supported path. The restore job has no wider-set input;
  a wider set is a separate change. Nothing goes red for this — it degrades on the *success* path.

**How long is it open?** Not measured. The per-pass wall-clock for the full pin set on a
GitHub-hosted runner is an open residual (ADR-169), so the bound is *structural* — an explicit job
timeout plus a resumable engine — not numeric. Do not quote a duration that nobody measured.

### If the restore job fails

Read its `::error::`; it names one operator action per exit code (table above). Then act on that
row: re-run only where it allows (exits 1 and 4 are not retryable; exit 5 only after its measure-first reading; exit 6 is not retried by the job, but a hand re-run is safe once the crane stderr has been read). The engine is resumable by
contract: a second pass over an already-restored target is a clean no-op, so a timed-out restore,
or a partial after exit 2, 3 or 6, is recovered by re-running rather than by repairing state; a
partial after exit 1 or 4 is not, and exit 5's row says when it is. After exit 6 the store stays
unverified until a pass ends in exit 0.

A re-run depends on the `registry-restore-pins` artifact still existing: the rehearsal step uploads it
with a 7-day retention and the restore job downloads it. What the restore does once that artifact
has expired is **unmeasured** (the reading from the workflow is that the download step fails before
any engine call), and this runbook gives no recovery procedure for it. Tracked in #11818.

> **Do NOT reach for `gh workflow run web-platform-release.yml -f bump_type=patch`.** Older
> revisions of this runbook and of the dispatch summary told you to end the window that way. That
> pipeline was measured failing **nine consecutive times** as of 2026-08-05 — its zot-push half is
> precisely what the recut exists to repair — so it is not a working exit.

**Scheduling:** firing immediately before a planned release is still sensible, but it is now a
preference rather than the load-bearing mitigation it used to be.

---

## After it succeeds

The run summary prints the **new volume id**. Record it — any future recut needs it as the safety
pin, and re-deriving it means going back to Step 1.

The new host's first boot writes `/var/lib/zot/.soleur-luks-sentinel` inside the opened LUKS
filesystem (#8408). zot will not start unless that file is present, which is how a reboot with the
mapper still closed fails loudly instead of serving an empty store. The recut moves images at the
registry level (`crane copy`), so the file is never copied. If a store is ever copied at the
filesystem level (`rsync`, `cp -a`), **exclude `.soleur-luks-sentinel`**. A copy that carries it
onto an unencrypted path would pass the gate.

---

## `registry_store_not_luks` fired: triage

The Better Stack alert `soleur-registry-store-not-luks-prd` (#8408) pages when the registry
heartbeat's trusted head (everything before ` zot_last_err=`) lacks `store_luks=yes`, **or** carries <!-- markdownlint-disable-line MD038 -->
a `store_escrow=` token other than `ok` or `pending`. Nothing here needs SSH. Read the newest rows:

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 1h --grep SOLEUR_ZOT_DISK
```

Decode each row per the query script's header, cut it at ` zot_last_err=`, and read `store_luks=`, <!-- markdownlint-disable-line MD038 -->
`luks_open_arm=`, `store_escrow=` and `store_escrow_age_s=` from the part before the cut. Never read
a field from the tail: it is zot's own log text.

**Arm A: `store_luks` is not `yes`.** `luks_open_arm=` says which branch of `registry-luks-open.sh`
ran this boot:

| `luks_open_arm=` | Meaning | Action |
|---|---|---|
| `key_empty` | Doppler returned no `REGISTRY_LUKS_KEY` | Restore the secret in `soleur-registry/prd` from Doppler's history, then replace the host (`registry-host-replace`). zot stays fail-closed until then. |
| `open_failed` | The key did not open the header, or `doppler run` never reached the open | Check `store_escrow=`. `fail_passphrase` there confirms a key/header mismatch: restore the key the header was formatted with, from Doppler's history. |
| `dev_absent` | The volume is not attached | Re-run the infra apply; the attachment is Terraform-owned. |
| `not_luks` | The attached volume has no LUKS header | The store is plaintext or blank. Walk this runbook from **What authorizes a recut**. |
| `none` / `already_open` / `opened` | The open path is not the cause | Read `store_mount_src=` and `store_backing_dev=`. A mount that does not come from `/dev/mapper/registry` means something other than the reopen script mounted `/var/lib/zot`. |

**Arm B: `store_escrow` is not `ok`.** The store is up and on LUKS, and the question is whether the
next reboot can reopen it:

| `store_escrow=` | Meaning | Action |
|---|---|---|
| `fail_passphrase` | The Doppler key no longer opens the header | **Do not reboot or replace the host.** The mapper is open now, and the next reopen will fail. Restore the matching key from Doppler's history before anything restarts the host. |
| `fail_header` | No readable LUKS header on the backing device | Treat as a store integrity incident. Do not reboot; plan a recut (this runbook). |
| `fail_key_absent` | The escrow run had no key in its environment | Same as `key_empty` above, caught before a reboot needed it. |
| `indeterminate` | The test could not run (low memory after three samples, a refused tool, a crash) | Not a verdict. One day of this is noise; two consecutive days means the job is not measuring. Check host memory on the heartbeat (`mem_total_mb`, `zot_anon_mb`). |
| `stale` | The last `ok`/`indeterminate` is older than 26 h | The daily cron (03:19 UTC) is not running or not writing. |
| `none` | No result file, and the host has been up for more than 2 h | The escrow job has never written on this boot. The first-boot run is deferred 15 minutes. |
| `__UNREADABLE__` | The state file is off-vocabulary | Treat as `none`. |

`pending` does **not** page. It means no result exists yet and the host has been up for less than
2 hours (the first-boot run lands about 15 minutes after zot starts). One transient row does not page
either: the rule needs at least 2 matching rows in a 900 s bucket.

---

## Related

**Unblocking this runbook:**

- ~~**#7277**~~ — the D10 gate has no valid PASS condition. **CLOSED by PR #7290**, which is this
  runbook's current merge base. It was necessary but never sufficient: the recut also runs a
  stock-preflight gate, and the stock blocker below has since been CLEARED by the #7309 repin.
- **#7309** — RESOLVED 2026-08-06. `var.registry_server_type` now defaults to `cpx22`.
  The issue's premise (`cx23` unorderable in `hel1-dc2`) was measured FALSE on 2026-08-06; what
  justified the repin is that `cx23` availability there changed direction twice across twelve
  days, once inside 24 hours, while `cpx22`
  held at every probe. The original text, for the record only — none of it is current:
  > `var.registry_server_type` defaults to `cx23`, which is unorderable in `hel1-dc2`,
  > the datacenter this host runs in. Repinning to `cpx22` is the only walkable lever past it
  > (Hetzner inventory is not closable by any issue), and it carries a **+€14.00/mo** cost decision.
  > This is the live blocker.

  (That last sentence had lost its `>` prefix, so it read as a current claim two lines below
  `RESOLVED` — restored into the quote rather than deleted, since the original text is a dated
  record.)

## Addendum — 2026-08-06: two further blockers, both since cleared

Neither was listed above when this runbook said the stock gate was the remaining blocker. Both
were found by verifying preconditions rather than reading them.

- **The D10 gate read a secret that does not exist.** Both arms read `APP_DOMAIN_BASE` from
  Doppler `soleur/prd` with no fallback and failed closed on empty. It is absent from **all 13**
  configs of the `soleur` project. The dispatch therefore aborted at D10 PREPARE *before* it
  could reach its own destroy-guard — unfireable during exactly the incident it exists to
  recover from. Fixed by deriving the base from `apps/web-platform/infra/variables.tf`, the
  causal source (`server.tf` sets the host env var from it).
- **`REGISTRY_LUKS_KEY` was absent from `soleur-registry/prd`.** The #6929 LUKS resources were
  declared in code but never applied, so the destroy-guard aborted with `luks_key_touched=2`.
  **Cleared 2026-08-06** by a targeted apply of `doppler_secret.registry_luks_key` (2 to add, 0
  to change, 0 to destroy — `random_password.registry_luks` came in via the dependency edge).
  Re-planned against live state afterwards, the guard returns **PASS**:
  `out_of_scope=0 logs_secret_destroyed=0 luks_key_touched=0 volume_id_mismatch=0
  server_provisioned=1 volume_provisioned=1 attachment_created=1 nic_created=1 firewall_ok=1`.

Store volume id at that measurement: **106286457** (`volume_id_mismatch=0` confirms the pin).

### The recut is not the only instrument — do not read a fixed gate as an endorsement

This dispatch was built for **encryption-at-rest**, not disk pressure. It is being reached for
because `/var/lib/zot` is full, and that is a different problem from the one it was designed to
solve. Two measurements bear on the choice:

- The store's manifest-referenced content is **~14.78 GB** against ~56 GB used — roughly **41 GB
  unaccounted** (measured by the read-only disk-inventory lever, PR #7343; an incomplete sweep,
  so that is a lower bound). The retained keep-set is therefore *not* what filled the volume.
- GC completes for `soleur-inngest-bootstrap` but **never once** for `soleur-web-platform` in a
  6-hour window, while zot panics in `pkg/scheduler/scheduler.go`. The unaccounted bytes are
  reclaimable garbage that GC cannot finish reclaiming.

So a recut buys a clean slate and does not address why the disk filled. The reversible
alternative — growing `var.registry_volume_size` — is blocked today by a circularity rather than
by physics: the filesystem only grows via `resize2fs` on the next immutable redeploy, a redeploy
replaces the host, and a replaced host meets a still-plaintext ext4 volume and hits the `blkid`
FATAL refuse. *[Annotated 2026-09-22, #8535: this circularity was broken by the recut of 2026-08-10
(run 31437037877); current posture is the ledger's `hcloud_volume.registry` row.]* zot's `accessControl` grants no user `delete`, so nothing can reclaim over the
existing ingress either. Breaking that circularity is what the recut actually buys. Record the
post-recut fill rate before concluding the incident is closed.

- **#7278** — the registry host has no in-place execution lever. **Partially delivered, and read
  the split before relying on it.** What shipped is the **read-only inventory lever**
  (`.github/workflows/registry-zot-inventory.yml`, see
  [Before ANY destructive step](#before-any-destructive-step-try-the-read-only-inventory-lever-first))
  — dispatch it before any destroy. *[Annotated 2026-09-22, #8535: the provisioning event below was
  the recut, which fired 2026-08-10; the write-shaped actions still did not ship.]* What did **not**
  ship, and is BLOCKED ON A PROVISIONING EVENT,
  is every write-shaped action: `restart`, `push-config` and `reclaim`. Do not read "the lever
  exists" as "the host is now reachable" — the earlier revision of this bullet said *"try it first
  once it exists"* about a **restart** lever, and that lever is not what arrived. #7287 declares
  #7278 a **rollback dependency** of this runbook, not merely a prerequisite, and vetoes the recut
  while it is open. A restart-only lever was additionally refuted on the evidence: zot has already
  been restarted 15,640 times into the same 100 %-full volume.
  *[Annotated 2026-09-28, #7377: the write-shaped set is resolved by decision, not built. See
  ADR-172 §"Amendment 2026-09-28": `push-config` ships as a merge to `main` that fires a
  volume-preserving `registry-host-replace`; `restart` and `reclaim` will not be built. The
  inventory lever is also dispatched automatically when the restart-loop alarm opens a new
  non-OOM tracker.]*

**Context:**

- `scripts/registry-pull-path-health.sh` — **the D10 gate quoted above.** This is the file whose
  refusal blocks the runbook; its header carries the full rationale. (Note its header still
  describes the store as "a DISPOSABLE GHCR MIRROR — pulls fall through to GHCR while it
  re-fills", which is the same retracted premise corrected in this document. The refusal it now
  emits is correct; that header comment is not.)
- ADR-096 § *Guest-side LUKS at-rest for the store volume* — the decision, the accepted ordering
  windows, and why there is no key escrow here. Clause (g) records a **broader** debt than #7277
  ("one registry and no fallback"; restoration = a zero-touch-mintable GHCR pull credential, or a
  second mirror) and still reads "no dedicated tracker". #7277 covers only the gate's
  authorization condition — closing it does **not** close clause (g). #6126 is the closer fit for
  the second-mirror arm.
- ADR-096 *Amendment 2026-07-30* — the change (#7071) that retracted this runbook's GHCR-cover
  premise. Read it before trusting any GHCR statement in an older document.
- `tests/scripts/lib/registry-luks-recut-gate.sh` — the **plan destroy-guard** (`volume_provisioned`,
  `out_of_scope`, the id-pin). A different gate from the D10 pull-path one above: this is the guard
  that reads the Terraform plan, and it is not the thing currently blocking the dispatch.
- #7247 — the 22h zot crash-loop where both this runbook and `registry-host-replace` turned out to
  be blocked, which is how the staleness above was found.
- #6946 — accepted residual: `registry-region-migrate` accepts a similar shape with no id-pin.
- `ADR-172` — [CI may emit to the observability warehouse, and may measure the registry's read
  surface](../../architecture/decisions/ADR-172-ci-side-observability-emission-and-read-only-registry-inventory.md).
  The decision behind the inventory lever above: why the registry's **read** surface is
  instrumentable today and its **write** surface is not (no zot user holds `delete` — measured),
  why `delta_gb` is an upper bound rather than a measurement, and why the lever is a **measurement,
  not a gate** — it authorizes nothing, so it does not become the live-zot predicate ADR-169
  deliberately kept out of the D10 gate.
- `scripts/zot-inventory.sh` + `tests/scripts/test-zot-inventory.sh` — the enumerator and its
  tests. Read the exit taxonomy here before interpreting a run: `outcome` is one of
  `ok`/`degraded`/`partial`/`failed`, and only `enumeration_complete=true` licenses a reading of
  `delta_gb`.
