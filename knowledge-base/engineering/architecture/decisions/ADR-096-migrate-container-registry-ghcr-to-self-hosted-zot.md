# ADR-096: Migrate the container registry off GHCR to a self-hosted zot (Hetzner, volume-backed)

- **Status:** Accepted (2026-10-02, #8714 step 5.6; see "Amendment 2026-10-02 (#8714)")
- **Date:** 2026-07-07
- **Issue:** [#6122](https://github.com/jikig-ai/soleur/issues/6122)
- **Supersedes:** [ADR-088](./ADR-088-control-plane-installation-token-minter-for-private-ghcr-reads.md) (the GHCR App installation-token minter — GHCR refuses App tokens for `docker pull`, confirmed platform limitation)
- **Lineage:** [ADR-068](./ADR-068-multi-host-workspaces-shared-git-data-lease-coordinator.md) (dedicated-host + private-network precedent this mirrors) · [ADR-087](./ADR-087-cosign-deploy-verify-host-net-ephemeral-verifier-over-private-ghcr.md) (cosign keyless sign + offline verify, preserved unchanged) · [ADR-052](./ADR-052-container-egress-firewall-docker-user-allowlist.md) (restricted-egress firewall the registry must live within)

## Status

**Accepted** (2026-10-02, #8714 step 5.6; see "Amendment 2026-10-02 (#8714)" at the end). The text
below is the record of how it got there. It is kept as written apart from this label and the closing
sentence, so its "Adopting" wording is as of 2026-09-24. Every "stays **Adopting**" and "5.6 flips it"
line in the amendments below, and every "live proof" gate they name, is superseded by the 2026-10-02
amendment (which also records that the #9275 live proof did not run).

As of 2026-09-24: zot had served production pulls since
**2026-07-17T19:51:49Z** and had been the **sole** pull path since about 2026-07-29, when the GHCR
read PAT was revoked outside any repo change (amendments 2026-07-30 and 2026-09-22; cutover record
in `runbooks/zot-registry-revert.md` § "Cutover record (#6122)"). That holds for **rolling
deploys**. A **fresh web boot failed** on 2026-09-23 (web-2 booted dark at `stage=pull`, #8651).
The fix, PR #8660, merged at 2026-09-24T03:22:41Z. The web-2 replace that followed (run
35951886838) booted zot-served (`stage=app_zot`, `ghcr_login=fail`, `fresh_boot_ready`), so #8651's
follow-through passed; the sweeper closes #8651 after 2026-09-25. Retirement was partial then (every
item below has since completed; see the 2026-10-02 amendment):

- **5.3a** (the `ci-deploy.sh` GHCR read path) is done (2026-09-23, #8036 item 1c; see "Amendment
  2026-09-23 (#8036 item 1c)" under §Cold-boot-dependency statement).
- **5.3b** is narrowed by the operator's `DECISION: B3` (2026-09-24): CI keeps pushing to GHCR as
  ADR-169's restore source, so "stop GHCR push" is no longer a retirement step. Two parts were
  left: 5.3b-i (remove the fresh-boot GHCR branches) and 5.3b-iii (re-scope, then remove, the GHCR
  egress allow). See "Amendment 2026-09-24 (#6122)".
- **5.3b-i is done at template level** (2026-09-24, #8036 item 1d; see "Amendment 2026-09-24 (#8036
  item 1d)"). No fresh-boot template or baked host script presents a GHCR credential or pulls a
  private GHCR package. It is true of the hosts once the post-merge `inngest-host-replace` and
  web-2 `web-host-replace` boot from the new templates. The operator released 5.3b-i from the soak
  on the no-reachable-success-arm ground (#6122, 2026-09-24). **5.3b-iii remained** then (completed
  2026-09-28 to 2026-09-30; see the last bullet).
- **The #6122 soak is re-armed and enrolled** (operator, #6122, 2026-09-24): `START` is
  2026-09-24T03:22:41Z (the #8660 merge), with a 7-day minimum, and the sweeper grades it on #6122
  from 2026-10-01T03:22:41Z. Its PASS authorizes 5.6 (once 5.3b-iii and 5.4 are also done) and
  #6129 (WARN→ENFORCE), per `DECISION: B3`. #6500 closed as completed on 2026-09-24.
- **5.5 is done** (2026-09-24). The PAT's owner, `GHCR_READ_USER`, is the operator's own
  org-admin account (measured: it equals the operator's GitHub login), not a machine account as
  `variables.tf` and the 2026-07-30 correction describe it. On 2026-09-24 that account listed no
  classic and no fine-grained personal access token, and the Doppler value returns 401. It is not
  rotated, by design: 5.3b-i (#8036 item 1d) removed the last host boot sites that read
  `GHCR_READ_TOKEN`, and B3 intends no host to read GHCR. The revoked value stays in Doppler
  `soleur/prd` until 5.4.
- **5.3b-iii is done at template level** (2026-09-28, #8714): the cosign verifier pulls from gcr.io
  (part 1), and the registry host boots zot from a pinned release asset with ghcr.io denied
  (part 2). See the two "Amendment 2026-09-28 (#8714 step 5.3b-iii, …)" sections. 5.4 is done
  (#9071). The web hosts deny ghcr.io as well (2026-09-30, #9169; see "Amendment 2026-09-30
  (#9169)"). The bridge-network carve (2026-10-01, #9275; see "Amendment 2026-10-01 (#9275)") is
  merged but **not delivered to any running host**: the apply workflow that delivers it was disabled
  before the merge (see "Amendment 2026-10-02 (#8714)"). So 5.3b-iii is complete at template level.
  Still open: the host-level `docker.pkg.github.com` hosts-file line (#9390), the `ghcr_blocked=0`
  regression alert (#9391) and delivery of the carve to running hosts (#9393).

This ADR flipped to **accepted** (task 5.6) on 2026-10-02, once 5.3b-iii (template level; delivery
tracked in #9393) and 5.4 were complete (5.3b-i was already done).

## Amendment 2026-07-30 — the CI mirror is release-blocking for web-platform

*No new ordinal is claimed; this amends ADR-096 in place. Trigger: the v0.244.1 incident
(#7071) — a release that built, pushed and published green, then died `image_pull_failed`
and left production undeployable for ~5h.*

**(a) The falsified premise.** `## Decision` states the CI mirror is "explicitly
non-blocking … a mirror failure degrades zot **redundancy**, never the release/build
verdict". That is sound **only while GHCR is a working fallback**, and it is not:

| Probe | Result |
|---|---|
| `GET api.github.com/user` with `GHCR_READ_TOKEN` | **401** — the classic PAT is revoked |
| Mint a GHCR registry pull token | **403 `{"errors":[{"code":"DENIED"}]}`** |
| `GHCR_MINTER_DISABLED` | **`true`** |

GHCR still *receives* every image (dual-push is live) but nothing can *read* it back.
Receiving is not serving. zot is therefore not redundant — it is the **sole pull path**,
and a mirror miss is a release that cannot deploy.

**(b) The change.** For **web-platform**, the mirror step drops `continue-on-error`, its
`degraded()` exits non-zero, and it carries a **positive post-copy assertion**: read the
tag back with `crane digest` and require it to equal the digest this build pushed. The
assertion lives *inside* the mirror step rather than in a sibling, because on the very
incident it targets `degraded()` exits before `install_crane` — a sibling step would find
no crane and no zot login, and would have reported "CI regression, not a registry problem".

**(c) Rejected: restore a GHCR pull credential and keep warn-only.** Rejected
**structurally**, not as a preference — the distinction matters, because a preference is
reversible by the next reader who disagrees. ADR-088 arm-b established that a GitHub App
installation token can `docker login` to GHCR but is **DENIED** `docker pull` of a private
repo-linked package. There is consequently **no zero-touch GHCR pull credential that can
exist** — only a **user-account** PAT, which is what was just revoked and is not an
acceptable production dependency.

**Corrected 2026-07-30:** this clause originally said "a classic PAT tied to a *human*
account". That is wrong on the repo's own facts, and the error mattered because it
inflated the claim: `variables.tf` describes `GHCR_READ_TOKEN` as a *fine-grained*
read:packages PAT **on a machine account**, and this PR's own ADR-088 edit calls it the
"machine-account PAT". So the revoked credential was already non-personal in the
machine-vs-human sense. (**Superseded 2026-09-24:** measured, `GHCR_READ_USER` is the operator's own
org-admin account, so the credential WAS personal; the `variables.tf` "machine account" wording was
never checked. See "Amendment 2026-09-24 (#6122)".) What is actually structural is narrower: no GHCR pull credential
can be minted **without a browser** — a fine-grained PAT has no creation API, and the App
installation token is DENIED the pull (ADR-088 arm-b). Read (d)(1) below against that
narrower claim: "a non-personal credential works" was already satisfied, so the open bar
is zero-touch *minting*, not non-personal *ownership*. (ADR-088 is itself internally
inconsistent on classic-vs-fine-grained — line 22 says classic, line 58 says
fine-grained; `variables.tf` is the provisioning source of truth and says fine-grained.
Not resolved here, because the revoked token can no longer be inspected.)

**(d) Relaxation condition (testable, not a matter of taste).** Revert the mirror to
non-blocking when **either** holds, verified by probe rather than by assertion:

1. A **non-personal** GHCR pull credential works: minting a registry pull token returns
   200 and `docker pull` of a private repo-linked package succeeds with it. (This requires
   a GitHub platform change, given (c).)
2. A **second mirror** exists that hosts can pull from independently of zot.

Until one of those is demonstrated, the four-axis mitigation in the Cold-boot-dependency
statement has **two** surviving axes — one *detection* (the loud no-SSH fallback signal)
and one *recoverability* (durability = reproducibility). **Neither is availability.**
Both struck axes were availability-shaped, and both pointed at the **same** dead GHCR
fall-through — so they fail together, not independently, and the "four *independent* axes"
framing was counting one premise twice. Axis 1 ("Automatic degrade") was the only axis that
kept a zot outage off the boot path *without operator intervention*; axis 3 ("Instant
revert") was the manual lever to the same destination. Clause (e) below strikes both in
place, and the §Cold-boot head's "mitigated on four independent axes" is corrected there too.

**(e) The ADR's own dead escape hatches.** Two bullets in this document recommended the
now-broken GHCR fall-through as mitigation — Cold-boot-dependency axis 1 ("a zot outage
degrades latency, not availability") and "Instant revert". Both are struck through in
place above. Leaving them would have been the sharper failure: they are the two things a
reader reaches for *during* an outage, when there is no time to notice they are stale.

**(f) What the gate does NOT prove.** It asserts the manifest is in zot **and readable by
the PUSH credential over the CF Tunnel**. It does **not** prove the host can pull. The
host uses a different transport (private NIC, no tunnel, no CF Access) and a different
credential (`ZOT_PULL_*`), so these remain uncovered: the private-net
10.0.1.10→10.0.1.30:5000 path being down; `ZOT_PULL_*` going stale (the same
rotation-staleness class, one credential over); and zot `accessControl` granting push-read
but not pull-read. `web-zot-consumer-probe.sh` is the correct non-redundant complement and
**must not be retired** on the strength of this gate. Recorded here so the amendment does
not claim more than the mechanism supports.

**(g) This is a mitigation, not a resolution — open architectural debt.** Fail-closed makes
a single-pull-path architecture *safe*, not *redundant*. The debt is: **production has one
registry and no fallback.** Restoration paths are a zero-touch-mintable GHCR pull
credential or a second mirror (see (d)).

**This debt has NO dedicated tracker (corrected 2026-07-30).** This clause originally said
"tracked with #6031 / #6023". Both were **CLOSED as NOT_PLANNED on 2026-07-06** — and
#6023 ("WARN→ENFORCE flip for cosign image-verify") never covered a pull credential at
all. So the sentence recorded untracked debt as tracked, which is the precise failure
clause (g) exists to prevent: a future reader would have followed two closed links and
concluded the debt was owned. The live umbrella is **#6122** (the migration epic), which
does not enumerate either restoration path as a deliverable. Treat "one registry, no
fallback" as an **unowned constraint** until something is filed for it.

**Partial ownership as of 2026-08-04 — the clause still stands.** Two trackers now exist,
and neither closes this debt:

- **#7277** — the recut's D10 gate has no valid PASS condition. Scope is the *authorization
  condition for destroying the store*, which is narrower than restoration. Closing it makes
  the recut fireable again; it does **not** give production a fallback.
- **#7278** — the registry host has no in-place restart lever. Reduces how often the
  no-fallback constraint gets exercised; does not remove it.
  *(2026-09-28, #7377: still true, now by decision. ADR-172's amendment of 2026-09-28 records
  `push-config` as the merge-to-replace path and `restart` / `reclaim` as not built.)*

Neither restoration path named above (a zero-touch-mintable GHCR pull credential, or a
second mirror) is owned by either. The closest fit for the second-mirror arm is **#6126**
(zot HA + read-replicas), raised `p3-low → p2-medium` on 2026-08-04 after a 22h crash-loop
(#7247) blocked six releases with **both** recovery levers unavailable. It is still not a
commitment to build one.

So: "one registry, no fallback" remains an **unowned constraint**. Do not read the presence
of #7277/#7278 as ownership — that substitution is exactly the failure this clause was
rewritten to prevent.

Stated explicitly so a future reader inherits "one registry, no fallback" as a
**constraint we are living under**, not as a decision we made and endorsed.

**(h) Scope.** This amendment governs **web-platform's** mirror only. The inngest image's
mirror stays non-blocking, and `cloud-init-inngest.yml` hard-pins a `ghcr.io` ref with no
zot path at all — so after this change the fail-closed invariant holds for one of the two
platform images. `build-inngest-bootstrap-image.yml` additionally still carries the live
#6416 defect (its mirror is gated `if: steps.zot_bridge.outcome == 'success'`, so a bridge
failure *skips* it, leaving `mirror_status` unset and its Slack line inert). Tracked
separately; deliberately not fixed here, because making that bridge gate stricter without
first fixing the skip would make that path *more* silent, not less.

## Context

Hetzner hosts must `docker pull` the private platform images (`soleur-web-platform`,
`soleur-inngest-bootstrap`) at boot and on every rolling deploy, using a **zero-touch,
control-plane-minted credential** (no human PAT on the pull path). The chosen mechanism —
ADR-088's Inngest minter issuing a GitHub App installation token — is **infeasible**: GHCR does
not accept App installation tokens for `docker pull` (GitHub platform limitation, community
discussion #171423, no ETA; verified in #6073). The only GHCR credentials that pull are a user
**classic PAT** (browser-only creation → not machine-automatable) and the Actions
**`GITHUB_TOKEN`** (workflow-scoped, absent at host boot). GHCR therefore *structurally cannot*
deliver a zero-touch machine identity. The system currently runs on an interim classic PAT with
the minter disabled — the exact fragility this migration removes.

## Decision

Stand up **zot** (the CNCF OCI-native registry) on a **dedicated Hetzner host** (`cax11`, ARM64),
**volume-backed** local-fs storage, on the existing private network (`10.0.1.30:5000`), behind
the deny-all-public firewall — mirroring the **git-data** dedicated-host model (ADR-068), NOT a
managed registry. Then:

1. **Push (Phase 2):** CI dual-pushes both images GHCR → zot. The web image is `crane copy`d
   runner-side (digest-preserving) after the GHCR push; the inngest image is `docker tag`+push.
   The zot digest is cosign-signed (same digest, same keyless identity). CI reaches the
   private-net registry over a **Cloudflare Tunnel + Access** bridge on the existing web tunnel
   (no public port opens; no cloudflared on the registry host) — see the CTO's second ruling.
2. **Pull (Phase 3):** every pull site prefers zot, **dark-launch gated** — it attempts zot only
   when `ZOT_REGISTRY_URL` is configured AND a `/v2/` probe answers AND the pull login succeeds,
   else it falls straight through to the unchanged private-GHCR path. Image ref + docker auth +
   cosign `.sig` target move **atomically** (whichever registry serves the pull, verify and run
   follow it). zot is plain-HTTP on the private net, so a zot-pulled digest needs
   `insecure-registries` (Edge A) + cosign `--allow-insecure-registry` (Edge B); cosign
   digest-pinning is the integrity guard, not TLS.

   > **Interim-GHCR pull-recovery contract (normative, #6400).** On the interim GHCR
   > pull path (live as break-glass until the Phase-5 GHCR retirement), **`docker login`
   > success is NOT proof of `docker pull` capability.** A credential that logs in but
   > cannot pull — a GitHub App installation token (the exact ADR-088 limitation), or
   > any login/pull capability split (a rotated/revoked baked snapshot that still
   > login-succeeds) — makes login-outcome-gated recovery a **false gate**: the login
   > passes, recovery is skipped, and the pull denies. The host therefore MUST re-fetch
   > the `prd` GHCR credential, `docker login` again, and **retry the pull once on a
   > `docker pull` auth-denial**, not only on a login **failure**. Implemented at the
   > pull site (`ci-deploy.sh` `_ghcr_pull_or_recover`), fail-open (a recovery miss leaves
   > the unchanged `image_pull_failed` terminal state), retry exactly once. This contract
   > retires with the GHCR pull path at Phase 5.
   >
   > **RETIRED 2026-09-23 (#8036 item 1c).** It did retire, at 5.3a rather than Phase 5.
   > `_ghcr_pull_or_recover` no longer exists: the auth-denial recovery leg is deleted along with
   > the credential re-fetch it depended on, and what remains is
   > `_pull_with_transient_retry <ref> <perr>` — the transient co-tenant described immediately
   > below, which survives because it is registry-agnostic and now serves zot.
   >
   > **Transient-retry co-tenant (#6525).** The same gate — renamed
   > `_pull_with_transient_retry` by #8036 1c, which removed its auth leg — also
   > absorbs a **transient/network** first-attempt pull failure (timeout, connection reset,
   > EOF, no-such-host, registry 5xx) with a bounded capped backoff
   > (`PULL_TRANSIENT_RETRY_SLEEPS`, default 2 retries, ≤6 s/leg), emitting
   > `recovery_stage=transient_recovered` on a save and `transient_exhausted` on a
   > fail-closed exhaustion. It is a sibling of the auth recovery above — same one-level
   > retry, same fail-open both-registries semantics — and **retires together with it at
   > Phase 5** (the retirement structurally subsumes both by deleting the GHCR pull leg).
3. **cosign (Phase 4):** unchanged trust anchor — same pinned cosign SHA, same offline
   `trusted_root.json`, same GitHub-Actions-OIDC identity regexp. Registry-agnostic (Phase-0
   proved a read-only user fetches a zot-stored `.sig` and gc does not reap it).
4. **Cutover (Phase 5):** dual-push → validate zot pull E2E → flip (dark) → soak → retire GHCR
   push + egress + the interim PAT. ~~GHCR stays break-glass warm through the entire soak.~~
   **FALSE as of 2026-07-30:** the PAT was revoked out-of-band, mid-soak, before the Phase-5
   retirement step that was supposed to revoke it deliberately. GHCR has not been break-glass
   warm since. The two §Decision bullets above ((2) Pull and this one) are retained as the
   ORIGINAL design record — they describe what was designed, not what is live.

### Registry-choice alternatives (7)

| # | Option | Verdict | Why |
|---|--------|---------|-----|
| 1 | GHCR App installation-token minter (ADR-088) | **Rejected** | GHCR refuses App tokens for `docker pull` — the whole premise is impossible. |
| 2 | GHCR user classic PAT (make it permanent) | **Rejected** | Browser-only creation, no machine rotation → not zero-touch; this is the fragility we are escaping (TR5 exposed PAT). |
| 3 | GHCR Actions `GITHUB_TOKEN` | **Rejected** | Workflow-scoped only; unavailable at host boot/deploy, which is exactly the pull path that needs a credential. |
| 4 | **Self-hosted zot, dedicated Hetzner host, volume-backed (CHOSEN)** | **Chosen** | OCI-native single binary; control-plane-minted htpasswd/JWT cred; lives inside the restricted-egress private net (G4); mirrors git-data (ADR-068); Phase-0 proved read-only ACL + cosign gc-safety + `crane` backfill. |
| 5 | Self-hosted zot with Cloudflare R2 / S3 backend | **Deferred** | FR1's original intent; local-fs won for v1 — durability = CI-reproducibility (images rebuildable, backfill re-runnable), and an R2 spike + host-side S3 creds expand blast radius for no v1 benefit. Revisit at scale (NG3). |
| 6 | Managed registry (Docker Hub / ECR / GCP AR / Quay) | **Rejected** | Introduces a new external vendor + public egress dependency (violates ADR-052), still leaves a machine-credential-delivery problem, and adds recurring cost + a new outage surface on the boot path. |
| 7 | Harbor (or other heavyweight self-hosted registry) | **Rejected** | Multi-service (DB, Redis, job service) — far heavier to run + patch than zot's single binary for a 2-image fleet; zot is OCI-native and cosign-gc-safe as proven in Phase 0. |

### Cold-boot-dependency statement

zot becomes a **boot-path dependency**: a fresh host (or a rolling deploy) that must pull an
image now depends on zot being reachable. This is a deliberately-accepted SPOF, ~~mitigated on four
independent axes so it never silently gates a host~~ — **as of the 2026-07-30 amendment, TWO of
the four axes are struck and neither survivor provides availability**, so a zot outage DOES gate a
host. Read the amendment before relying on any bullet below:

- **Automatic degrade:** ~~the dark-launch gate falls through to the still-dual-pushed GHCR path on
  any zot miss (probe fail / login fail / pull fail) — a zot outage degrades latency, not
  availability, for the entire soak + break-glass period.~~
  **RETRACTED 2026-07-30 (see the amendment below).** The fall-through code still runs, but its
  destination no longer serves: GHCR's read PAT is revoked (401) and the minter is disabled (403
  `DENIED`). A zot outage now degrades **availability**, not latency. This axis is gone, which is
  why the CI mirror had to become blocking — of the four axes listed here, this was the only one
  that kept a zot outage off the boot path *without operator intervention*. "Instant revert" below
  was the manual lever, and it pointed at the same dead destination, so the two were never
  independent.
- **Loud, no-SSH signal:** every fallback emits a Sentry `registry:"ghcr-fallback"` /
  `stage:"inngest_ghcr_fallback"` event (the fallback-rate alarm pages on the first one).
  **Superseded 2026-09-24 (#8036 1c + 1d):** there is no GHCR fallback left to signal. 1c removed
  `registry:"ghcr-fallback"`; 1d renamed the inngest arm to `stage:"inngest_pull_fatal"` (fatal, a
  terminal boot, not a fallback). See Amendment 2026-09-24 (#8036 item 1d).
  **Correction (#6285):** zot liveness was assigned here to a `betteruptime_heartbeat.registry_prd`
  push beat "that pages if zot stops beating — before it can gate a boot (TR3)". **That layer did
  not exist:** `ZOT_HEARTBEAT_URL` (`zot-registry.tf`, the `doppler_secret.zot_heartbeat_url_prd`
  definition) had **zero consumers** repo-wide — no pinger cron was ever written — and the resource
  ships `paused = true`. Live evidence: 31 `zot-gate-degraded (probe_unreachable)` events over the 4
  days to 2026-07-15, none of which paged anything. Until the pinger shipped,
  `sentry_issue_alert.zot_mirror_fallback_rate` was the **only** zot-liveness coverage — which is why
  its threshold being unreachable (#6285) mattered. (`paused` is under `ignore_changes`, so the live
  pause state is not verifiable from the repo.)

  **Feeder shipped (#6537, 2026-07-16 — [ADR-117](./ADR-117-executable-heartbeat-arming.md)):** the
  layer now exists, but **not** as the web-host probe cron assumed above. It is an **on-host** systemd
  timer shipped in the registry's own cloud-init (`zot-liveness-heartbeat.timer`), pinging only while
  zot answers on the host's **private IP** — never loopback, because zot binds `0.0.0.0` and a
  loopback probe answers on a host holding no private NIC (#6400's blindness). It bakes the URL via
  `templatefile`, so `ZOT_HEARTBEAT_URL` still has zero consumers by design; that secret is reserved
  for the off-host probe. (Superseded: #6438 B3 dropped the reservation, the off-host role went to
  `web_zot_consumer`, and #8754's per-merge apply deletes the orphaned secret from Doppler prd.)

  > **Superseded 2026-09-24:** `registry_prd` is armed. Better Stack reads `status=up paused=false`
  > (re-measured 2026-09-24); `zot-registry.tf`'s comment dates the arming to 2026-07-16. The paragraph
  > below is the pre-arming record and stays as written.

  **NOT YET ARMED as of this edit.** The feeder reaches the host only on a fresh boot (cloud-init is
  per-instance), so `registry_prd` stays **paused** until #6537's post-merge phase reprovisions the
  host, measures a real beat, and *then* unpauses via a one-time API PATCH — never before (#6210).
  Until that lands, zot liveness coverage is **unchanged** from the paragraph above. This sentence is
  deliberately in the future tense: writing "is armed" before the beat is measured would be the same
  species of false arming claim that #6537 exists to correct — and no static check would catch it
  (the guard reads source `paused`, which `ignore_changes` decouples from live).

  Two scoping corrections to the note above, both of which read as coverage and are not:
  `registry_disk_prd` pings on `df` alone, so it alarms **host** death by absence but stays green
  with zot dead; and the **consumer-perspective** probe (can a client reach zot over the private
  net?) is still unbuilt — it remains #6438 §1. The on-host beat closes "zot dead, host alive", and
  nothing more.
  - *CI push side (#6274):* ~~the CI dual-push mirror step is **explicitly non-blocking**
    (`continue-on-error: true` + an `exit 0` inner shell + a bounded retry to self-heal a transient
    CF-tunnel reset) — a mirror failure degrades zot redundancy, never the release/build verdict~~
    **AMENDED 2026-07-30 for web-platform: the mirror step is now RELEASE-BLOCKING.** The
    non-blocking design was correct on its own reasoning — it rested on GHCR redundancy — and that
    premise is false. See the amendment below. The bounded retry survives unchanged.
    **The signal description that followed this sentence is also amended, not merely
    orphaned by the strike above it** (striking a claim's head and leaving its tail is how
    a retraction turns into a new false statement): for `reusable-release.yml` the
    annotation is now `::error::`, not `::warning::`, and the Slack ⚠️ line is reachable
    ONLY on an operator override — the Slack step carries an implicit `success()`, so on a
    blocked release it does not run at all. **AMENDED 2026-10-09 (#7256):** a separate
    failure-gated step, "Post to Slack (release BLOCKED)", now announces a blocked release
    once a draft exists (a failure before `Create GitHub Release`, a cancel or a timeout
    stays email-only). For `build-inngest-bootstrap-image.yml` the
    original text still holds, since clause (h) scopes that workflow out.
    **The blanket "the rest of this bullet is unaffected and remains current" sentence that
    stood here has been REMOVED (2026-07-30, same-day correction).** It recertified ~110
    lines as current on the strength of having checked two of them — the orphaned-tail
    defect this very paragraph warns about, committed one sentence later. Nothing replaces
    it: individual items below carry their own dated markers where they are false, and this
    bullet makes no claim about the ones that do not. (An earlier draft of this correction
    replaced the blanket sentence with a four-item INDEX of what was marked — and three of
    those markers did not exist while the fourth described a phrase found nowhere in the
    repo. A hand-maintained index of corrections is a second thing to keep true, and it was
    already false on the day it was written. Same defect, one layer up.)
    Original wording, retained for the alarm detail:
    A persistent miss is loud via a CI-level
    degraded signal: `mirror_status=degraded` → `::warning::` + step summary (both workflows) + a
    ⚠️ line on the Slack release message (`reusable-release.yml`; #6278 added the same ⚠️ to
    `build-inngest-bootstrap-image.yml`). The *live* fallback-rate Sentry alarm the bullet above
    references is now **provisioned in #6278** — `sentry_issue_alert.zot_mirror_fallback_rate`
    (`issue-alerts.tf`), an `event_frequency` count > 0/1h (fire-on-first) over `filter_match="any"`
    across the four runtime signals (`registry:{ghcr-fallback,zot-gate-degraded}`,
    `stage:{inngest_ghcr_fallback,app_ghcr_fallback}`). **Its threshold shipped as > 3/1h and could
    never fire** — the count is per Sentry issue-group, `registry_pull_event` mints a fresh group per
    deploy (the tag is in the message), so the per-group count is bounded by fleet size, not a rate;
    #6285 corrected it to 0, the only fleet-independent setting (see the resource comment). Parity:
    `zot-soak-6122.sh` FAILs on ≥1 event across the **same five signals** this alarm matches, pinned
    by `sentry-zot-mirror-fallback-alert-op-contract.test.ts`. **This parity claim was FALSE from
    #6278 until #6435:** the soak queried only `registry:"ghcr-fallback"` and
    `stage:"inngest_ghcr_fallback"` — `registry:"zot-gate-degraded"` and `stage:"app_ghcr_fallback"`
    were counted by nothing, so an intermittently-degraded fleet could PASS the soak. Corrected there;
    recorded rather than silently edited, because the earlier text asserted the coverage it lacked.
    **Scope of the corrected claim — do NOT restate this as "the gate matches the alarm" and stop:**
    window/threshold parity is **not** pinned (the alarm is a 1h-rolling per-issue-group count; the
    soak is a flat count over `START..now`); the soak's FAIL set covers **five of the seven KNOWN** ways
    the fleet can end up GHCR-served. ⚠ *Known*, not total — the count went **6 → 7 by discovery inside
    #6462** (nobody had looked at the dedicated inngest host until then), which is direct evidence the
    enumeration is **not closed**. Treat 7 as a lower bound and the ratio as *what we can currently see*,
    never *what exists*. For the same reason "machine-enforced" (below) means enforced against **accident**
    — a deliberate close of #6500 with the code still GHCR-only is caught by the soak's code-corroboration
    conjunct, but nothing defends against an 8th path nobody has found.

    **Amended by #6462 — read the RATIO, not the delta.** #6462 added `stage:"app_ghcr_served"` (a
    5th FAIL signal, covering the fresh-boot `/v2/` probe-miss path that previously emitted nothing)
    and `stage:"app_zot"` (the missing **denominator** — a liveness beacon that makes "0 fallbacks"
    distinguishable from "no fresh boot happened"). It also **surfaced a seventh path**. So coverage
    moved **4-of-6 → 5-of-7**: the numerator and the denominator both rose, and the count of
    known-uncovered paths is **unchanged at 2**. This is deliberately NOT restated as "COVERED" —
    the passage above records that this ADR already asserted coverage it lacked once, and a reader
    must be able to see the residual count without inferring it from "+1 signal".

    The two remaining uncovered paths:
    - **Sentry-dark** (#6437) — `ci-deploy.sh` returns early before every `zot_gate_degraded_event`
      call site when doppler / `DOPPLER_TOKEN` / `ZOT_REGISTRY_URL` is absent: the fleet emits
      nothing at all. Caught ONLY by the soak's insufficient-sample arm, which is why that arm must
      keep `exit 1`.
    - **The dedicated inngest host** (#6500, surfaced by #6462) — a **live** host
      (`hcloud_server.inngest` is unconditional, `inngest-host.tf:181`) whose
      `cloud-init-inngest.yml:337` hard-pins a `ghcr.io` ref with no zot path, no `/v2/` probe and
      no fallback, and whose pull is **fail-closed** (`:349`). It reports via
      `inngest-boot-phone-home.sh` to Better Stack, not the Sentry `stage:` schema, so every query
      in the soak is structurally blind to it (**superseded 2026-09-21 (#6500)**: the template now
      reports on the Sentry `stage:` schema — the running host only after an `inngest-host-replace` — see "Amendment 2026-09-21 (#6500)"). **Task 5.3 revokes the PAT ⇒ its next fresh boot
      401s ⇒ the host never comes up.** Unlike #6437 this residual is **machine-enforced, not
      merely disclosed**: the soak's blocker arm reads #6500's state via `gh` and refuses `exit 0`
      while it is OPEN. Closing #6500 is therefore an **authorization act** — see the pinned note
      on that issue.

    The soak remains **necessary but not sufficient** to authorize 5.3–5.5, and this ADR stays
    **Adopting**.

    *Debt recorded and TRACKED (#6510):* the **Sentry plane is unmodelled in C4**
    (`hetzner -> sentry`, `webapp -> sentry`). The edge is already true on `main` — `_emit` has
    POSTed from the boot path for the `on_err` fatals (`stage:"pull"`, `stage:"ghcr_login"`), and
    #6462 adds a 5th call site on that same emitter rather than a new edge — so this is
    pre-existing debt, not #6462's. It should be modelled **whole** in a docs-only PR; shipping
    `sentry` with a single inbound edge would assert a falsehood (that the webapp does not report
    to Sentry) where silence asserts nothing.

    ⚠ **FALSE as of 2026-07-30 (#7071) — this page CANNOT fire, and the outcome is worse than
    a page.** `app_ghcr_served` is emitted only AFTER a successful GHCR pull, and the GHCR read
    credential is revoked (401) with the minter disabled (403 DENIED). So a web-host recreate
    that misses the `/v2/` probe does not fire this alert and does not fall back — it retries a
    revoked credential and the host dies at `stage=pull`, which matches no alert rule at all.
    Telling an operator to expect (and ignore) a page that cannot arrive is worse than saying
    nothing. Retained struck, because it was relied on:
    ~~*Expected pages between merge and cutover:* a web-host recreate that misses the `/v2/` probe
    now fires `zot_mirror_fallback_rate` via `app_ghcr_served`. That is **expected** and shares a
    root cause with #6416 / #6288 — do not investigate it separately.~~ ⚠ But do **not** mute the
    `app_ghcr_served` issue to quiet it: unlike `ghcr-fallback` (which regroups per deploy, so a
    mute self-expires) it is stable-grouped on a static message, so a mute is permanent and would
    blind the dominant GHCR-served path — the exact hole #6462 closes. See the mute-safety
    carve-out in `issue-alerts.tf`.
    ⚠ **The soak is also not yet ENROLLED, and #6435 did not enroll it.** `sweep-followthroughs.sh`
    enumerates `--label follow-through --state open` and reads a `soleur:followthrough` directive from
    the issue body; #6122 carries neither, and no issue references `zot-soak-6122.sh`, so the sweeper
    never invokes it. (It was additionally committed mode 100644 — a latent second defect, fixed in
    #6435 and now class-guarded by `scripts/followthrough-exec-bit.test.sh`.) This is deliberate: the
    cutover had not happened when this was written, 2026-07-15 (it happened 2026-07-17; see "Amendment 2026-09-22
    (#6122)"), `registry:"zot"` = 0 events/30d then, and the soak's `START` was an unpinned
    placeholder, so enrolling early would emit a daily TRANSIENT that never converges. **Enrolling the
    soak — label + directive + a pinned `START` — is a precondition of Phase 5 that 5.3 must not
    proceed without.** Until then the gate's verdict is not merely insufficient; it is absent.

    > **Superseded 2026-09-23 (#8036 item 1c):** 5.3 split. 5.3a went ahead with the soak NOT
    > enrolled, on the narrower "no reachable success arm" ground in "Amendment 2026-09-23 (#8036 item
    > 1c)" below. The precondition above now applies to 5.3b only.

    ⚠ **The `ci-deploy.sh:NNN` citations in the paragraph below have ROTTED (marked 2026-07-30,
    #7071) — do not follow them.** Spot-checked: `:790/799/807`, `:857` and `:707,776-777` now
    land on unrelated text. The real emit sites are name-anchored, which is what this ADR itself
    requires 15 lines further on (`cq-cite-content-anchor-not-line-number`) and what
    `ci-deploy.sh` already did for itself after `#6447`: grep `zot_gate_degraded_event` and
    `registry_pull_event` rather than any line number. Left in place rather than renumbered,
    because renumbering re-creates the same rot on the next edit.

    **Window — opens at task 1.8, for 3 of the 4 signals:**
    `zot-gate-degraded` fires precisely where `ZOT_ACTIVE` stays 0 (probe_unreachable /
    creds_absent / login_failed, `ci-deploy.sh:790/799/807`), and the two cloud-init fresh-boot
    signals gate on `ZURL` + a `/v2/` probe with **no** `ZOT_ACTIVE` at all (`ZOT_ACTIVE` does not
    occur in `cloud-init.yml`) — so all three go live as soon as `ZOT_REGISTRY_URL` is set in
    Doppler `prd`, *before* the flip. Only `registry:ghcr-fallback` (`ci-deploy.sh:857`) requires
    `ZOT_ACTIVE=1`. Note the 1.8→1.9 window (URL set, creds not yet backfilled) therefore pages on
    `app_ghcr_fallback` as well as `zot-gate-degraded`. Each signal is additionally gated on the
    emitting host having Doppler + `DOPPLER_TOKEN` + a resolved `SENTRY_*` prefetch
    (`ci-deploy.sh:707,776-777`); a host missing either is Sentry-dark and reports only via
    `logger -t ci-deploy` → Better Stack (#6437).
    > **Amendment reference (#6512, 2026-07-17):** `ci-deploy.sh`'s `pull_image_with_fallback` grew a
    > THIRD, last-resort tier below the zot→GHCR chain: on both-registries-fail for a same-version
    > `web` reload it reuses the RUNNING container's local image (emitting `registry:"local-cache"`,
    > watched by a DEDICATED `local_cache_reload_rate` alert — NOT folded into
    > `zot_mirror_fallback_rate`, so the §5.3 retirement gate below is unaffected). A future §5.3
    > editor should note the third tier exists but touches only the local-store rescue, not the GHCR
    > push/pull path this task retires. See ADR-079 `(#6512)` amendment.
    **Closes:** task 5.3 deletes the pull-site
    fallback **branches** — three of them across two files, not one: the `ZOT_ACTIVE` branch in
    `ci-deploy.sh` (emits `registry:"ghcr-fallback"`), plus the two fresh-boot branches in
    `cloud-init.yml` (emitting `app_ghcr_fallback` and `inngest_ghcr_fallback`) — darkening those
    three signals. Anchored on emit names, not line numbers: this enumeration is the claim 5.3
    acts on, and a line-number citation into `cloud-init.yml` rots on the next insertion above it
    (#6447 is that failure in the wild). `zot-gate-degraded`
    survives 5.3 (gate-emitted). **Do NOT retire the alarm at 5.3 — narrow its `filters_v2` to the
    surviving signal(s);** retiring it blinds `zot-gate-degraded`. Two post-cutover boot-gating
    shapes the degraded signal must remain loud for: a **missing** copy (crane-copy failure) AND a
    **present-but-unsigned** copy (cosign-sign succeeded-copy-then-failed-sign) — the latter is NOT a
    clean miss, since the pull side would pull the present zot copy and *bypass* the atomic GHCR
    fallback, then hard-fail signature verify. During soak `ZOT_ACTIVE=0`, so both are latent and the
    pre-flip zot-entry-gate/soak-gate catch them (**superseded:** the cutover set `ZOT_ACTIVE=1` on
    2026-07-17, so both shapes are live, not latent); the mirror step's cosign-failure path emits a
    re-sign-specific remediation (a bare `crane copy` backfill does not re-sign).

    > **Amendment 2026-09-23 (#8036 item 1c): 5.3 SPLITS INTO 5.3a AND 5.3b, AND 5.3a IS DONE.**
    >
    > - **5.3a — the `ci-deploy.sh` rolling-deploy branch. DELIVERED 2026-09-23.** The
    >   `ZOT_ACTIVE` GHCR fallback branch, the `ZOT_ACTIVE=0` GHCR tail, the prelude
    >   `docker login ghcr.io`, its Doppler re-fetch/relogin helper and the auth-denied leg of the
    >   pull helper are all deleted; the deploy config's revoked `ghcr.io` entry is swept on every
    >   deploy. `registry:"ghcr-fallback"` has no emit site. The alarm was NARROWED to its other
    >   four conditions, exactly as the paragraph below instructs, and `zot-soak-6122.sh`'s
    >   matching `FAIL_QUERIES` entry and cardinality floor moved with it.
    > - **5.3b — the two `cloud-init.yml` fresh-boot branches, and the GHCR push + egress allow.
    >   NOT DONE.** Untouched by 1c and still gated by this task's conditions. `app_ghcr_fallback`
    >   and `inngest_ghcr_fallback` still emit; CI still dual-pushes, which ADR-169's restore path
    >   depends on.
    >   (**Superseded 2026-09-24 (#8036 item 1d):** the fresh-boot branches are deleted (5.3b-i),
    >   `app_ghcr_fallback` is retired and `inngest_ghcr_fallback` is renamed `inngest_pull_fatal`
    >   (fatal); the alarm and the soak narrowed to two conditions. See "Amendment 2026-09-24 (#8036 item 1d)".)
    >
    > **THE SOAK'S VERDICT IS A RECORDED FAIL ON LIVE OPERANDS, AND 5.3a PROCEEDED ANYWAY — on a
    > narrower ground than "the gate passed", which it did not.** An earlier framing of this
    > amendment said the soak was stuck on a dark operand; that is wrong and worth correcting in
    > place rather than quietly. The soak's FAIL is real and its other operands are live. What
    > authorizes 5.3a is not a passing gate but a measured property of the ONE branch being
    > deleted: it has **no reachable success arm**. `registry_pull_event ghcr-fallback` fires only
    > after a *successful* GHCR pull, and the credential that pull needs has been revoked since
    > 2026-07-29 (`GET api.github.com/user` → 401; token mint → DENIED), with
    > `GHCR_MINTER_DISABLED=true` so no replacement can be minted. Control: the same registry
    > served the *public* Sigstore verifier image at HTTP 200 anonymously on the same day it
    > answered DENIED to the authenticated request — so the denial is the credential, not the
    > registry. Deleting a branch that cannot succeed removes no capability, which is why this is
    > a PARTIAL 5.3 rather than a waiver of the gate. 5.3b, which WOULD remove capability
    > (stopping the GHCR push breaks ADR-169's restore), remains blocked by the soak.
    > (**Superseded 2026-09-24:** `DECISION: B3` dropped "stop GHCR push" from 5.3b, so ADR-169's
    > restore is kept; see "Amendment 2026-09-24 (#6122)".)
    >
    > **The soak is not enrolled in the sweeper** (see the 2026-09-22 amendment): with the current
    > `START` its verdict is fixed at FAIL, so a daily run adds no information. The
    > `FAIL_QUERIES`/floor edit that rode 5.3a is therefore source hygiene plus the op-contract
    > test's correctness, not a live alarm repair. Said plainly so nobody reads the edit as
    > evidence the soak now passes.
    >
    > **Alternative considered and rejected: wait for the soak.** It would leave the fleet
    > presenting a revoked credential twice per deploy indefinitely (89 occurrences/week,
    > measured), and — measured on 2026-09-22 — that presentation is what made GHCR refuse the
    > PUBLIC cosign verifier image, so `IMAGE_VERIFY` reported `cosign_absent` 89 times out of 89.
    > Waiting preserves a dead code path at the cost of a live signature-verification outage.

- **Instant revert:** ~~unset `ZOT_REGISTRY_URL` in Doppler `prd` → all sites revert to GHCR-primary
  with no deploy, no SSH (`zot-registry-revert.md`).~~
  **RETRACTED 2026-07-30 (see the amendment below).** The flag flip still works mechanically; what
  it reverts *to* does not. Running it during a zot outage moves every host onto a registry that
  cannot authenticate, converting a degraded pull path into no pull path. `zot-registry-revert.md`
  now opens with a stop banner and a "what to do instead" section. This escape hatch returns the
  moment the relaxation condition below is met.
- **Durability = reproducibility:** zot's content is 100% rebuildable (CI re-pushes) + re-backfillable
  (`crane copy` GHCR→zot); a lost volume is a re-run, not data loss — which is why a host-side
  snapshot cron (1.5) was deferred rather than expanding the host's blast radius with an hcloud token.

<!-- lint-infra-ignore start -->
### Apply path (binding — see `apply-path-cto-ruling.md`)

The registry host follows the **ADR-068 git-data model**: all 24 new resources (18 host-stack + 6
CF-Tunnel ingress) are **operator-applied** via `OPERATOR_APPLIED_EXCLUSIONS` + the 12h drift
detector — **zero** added to the per-PR CI `-target=` list. An unattended per-PR apply must not
provision a production host / mint a push credential for a host that does not yet exist
(`hr-fresh-host-provisioning-reachable-from-terraform-apply`). Two load-bearing conditions: (1) the
registry host is **cloud-init-only** (an SSH-provisioned `terraform_data` would hit the first
parity guard); (2) no zot cred is a `github_actions_secret` (CI reads `ZOT_PUSH_*` from Doppler at
runtime). The **one** exception is `terraform_data.registry_insecure_config` — the running-host
`insecure-registries` SSH delivery — which, being SSH-provisioned, **must** be in the CI `-target`
list + the terraform-target-parity SSH set (condition #1 the other way).

<!-- lint-infra-ignore end -->

## Consequences

- **Positive:** a genuine zero-touch machine identity on the pull path (G1); the interim exposed
  PAT is retired (TR5, after soak); GHCR removed from the boot critical path once soak completes;
  cosign chain preserved end-to-end (G3); registry lives inside the restricted-egress net (G4);
  zero-downtime dark-launch cutover with no credential gap (G5).
- **Negative / residual:** a new dedicated host to run + patch (~€4/mo); a boot-path dependency
  (mitigated above); a plain-HTTP-on-private-net registry (integrity via cosign digest-pinning,
  not TLS); local-fs (single-datacenter) durability until an R2/snapshot revisit (NG3).
- **Retirement (post-soak):** remove the pull-site GHCR fallback branch (5.3a — **done
  2026-09-23, #8036 1c**, on the narrower no-reachable-success-arm ground recorded in the task
  5.3 amendment; not a soak pass); remove the fresh-boot GHCR branches and the re-scoped GHCR egress
  allow (5.3b, still gated; **5.3b-i, the fresh-boot branches, done 2026-09-24 by #8036 1d** on
  the same no-reachable-success-arm ground, released from the soak by the operator); retire `cron-ghcr-token-minter.ts` + `ghcr-*-credential.tf` + the
  `GHCR_MINTER_DISABLED` gate (5.4); then rotate + revoke the exposed PAT (5.5). **Amended
  2026-09-24:** "stop GHCR push" was part of 5.3b until the operator's `DECISION: B3` dropped it;
  see the amendment of that date.
- **Host sizing + region (factual, #6288):** `cax11`(planned, arm64)→`cx23`(live nbg1, provisioned
  during an Ampere+cx stock outage, #6122)→**`cx33`(4 vCPU / 8 GB, `hel1`, #6288)**→`cx23`(4 GB, #6497/#6463, 2026-07-16, after telemetry showed the 8 GB was never needed)→**`cpx22`(2 vCPU / 4 GB, #7309, 2026-08-06 — stock volatility; see the amendment at the end of this ADR)**. The 4 GB cx23
  restart-looped zot ~4/min OOM-ing during the boot scan of the ~35 GB store (disk-independent —
  disk sat at 58–63%, not ENOSPC). #6288 first targeted **`cx32`, which is not a real Hetzner
  type** — that phantom `registry-host-replace` destroyed the nbg1 host then failed `server type
  cx32 not found` (GHCR-masked). Resolution: **migrate nbg1→hel1** (the store volume is ForceNew on
  location → destroyed + recreated fresh; the 35 GB store is a disposable GHCR mirror that re-fills
  from GHCR) and use **`cx33`** — the real 8 GB CX-Intel type, offered in hel1 (€8.49/mo) but NOT
  nbg1, where the cheapest 8 GB is cpx32 ~€35/mo (~6×). Applied via the guarded
  `registry-region-migrate` dispatch (its `registry_region_migrate_gate` permits the registry's OWN
  store-volume replace but forbids any out-of-scope destroy + preserves the logs-token secret). cx33
  adopts the **ADR-062** container `--memory`/`--memory-swap` cap (7168m), now enforceable on 8 GB.
  NOTE the cap already equals host RAM minus the ~1 GB OS reserve, so — unlike ADR-062's web host
  where `PROD_MEMORY_CAP` is a *tunable* with headroom to raise on OOM — here the cap is a *ceiling*:
  a working-set overrun's only remediation is a bigger host (cx43/16 GB), not a higher cap. OOM
  confirmation keys on the MONOTONIC `memory.events oom_kill` container-cgroup counter
  (`zot_oom_kills`, survives the 4/min point-sampling race) + `exit_code=137` + the journald
  `oom_kills_5m` backstop — not the page-cache-confounded host `mem_used` nor a point-sampled anon
  gauge. Applied via the guarded `registry-host-replace` dispatch (server_type is `ForceNew` — but see the 2026-08-06 amendment: that is UNMEASURED and the repo contradicts itself on it, routed to #7287; the
  60 GB store volume is preserved + re-attached). ~~The GHCR atomic fallback masks the brief replace outage.~~
  **RETRACTED 2026-07-30 — the replace outage is now USER-VISIBLE.** There is no GHCR fallback
  to mask it: the read PAT is revoked (401) and the minter is disabled (403 DENIED). Any pull
  during the replace window now fails outright. The store volume is still preserved, so this is
  an availability cost for the duration, not data loss — but it is no longer masked, and it must
  not be scheduled as though it were invisible.

### Credential isolation (amendment 2026-07-07, #6122)

The registry host's boot credential is scoped to a **dedicated Doppler project `soleur-registry`**
whose own `prd` root config holds ONLY `ZOT_PULL_TOKEN` + `ZOT_PUSH_TOKEN` — **not** a `prd` branch
config. (**Superseded:** #6244 and #6895 later admitted `BETTERSTACK_LOGS_TOKEN` and
`REGISTRY_LUKS_KEY` by name. Re-measured 2026-09-24, the config holds exactly those 4, matching the
boot self-check in `cloud-init-registry.yml`.) The original design placed the host token in a `prd_registry` **branch config under the
`prd` environment** and claimed it isolated the host. That claim was **structurally impossible**:
in Doppler, every config within an environment resolves that environment's ROOT config as its base,
so a token scoped to a `prd` branch config reads the full `prd` secret set — empirically verified to
return all 116 secrets including `SUPABASE_SERVICE_ROLE_KEY`. Provisioning as-designed would have
handed a new CF-tunnel-reachable private-net host read access to every production secret.

True isolation requires a boundary that does not share the `prd` root. A **separate project** was
chosen over a standalone `registry` **environment** because the `soleur` project is at the
4-environment tier cap (dev/prd/ci/cli) — a 5th environment needs a Doppler Team-plan upgrade,
whereas project creation is unrestricted at the current tier. `doppler_project.registry` is
TF-created in the operator's full apply (`var.doppler_token_tf` is workplace-scoped); fallback is a
one-time operator-created project. Verified by a boot-time self-assertion (cloud-init refuses to
launch unless its own shipped token resolves exactly 2 non-`DOPPLER_*` secrets, both `ZOT_*`) plus a
provisioning-gate scoped-token count/identity assert. The identical branch-config non-isolation
affects `prd_git_data`, `prd_kb_drift_walker`, and `prd_cla` (a **live** over-read) — audited
separately in **#6167**; status stays **Adopting**.

### Reprovisioning path + alert recipient (amendment 2026-07-08)

Two gaps surfaced when the 2026-07-08 zot capacity-management merge (`storage.retention` pruning +
10→30 GB volume grow + `betteruptime_heartbeat.registry_disk_prd`) created a disk-full heartbeat in
Better Stack but the registry **host was never redeployed** with the cloud-init that installs the
`zot-disk-heartbeat.sh` self-ping cron — so the heartbeat never pinged, Better Stack alerted on the
absence (`soleur-registry-disk-prd | Missed heartbeat`), and the same missing redeploy left the disk
mitigations un-live. Both are structural, not one-off:

- **Reprovisioning / apply-path.** The per-PR CI path bridges over SSH to the *existing* web host and
  cannot provision a fresh host; the registry resources stay `OPERATOR_APPLIED_EXCLUSIONS` (the
  binding apply-path ruling above is **unchanged**). The registry host now has a sanctioned
  **dispatch-only `registry-host-replace`** path (`apply_target=registry-host-replace` in
  `apply-web-platform-infra.yml`), mirroring ADR-100's `inngest-host-replace`: a scoped
  `terraform apply -replace='hcloud_server.registry'` over a **5-target** set (server +
  `hcloud_server_network.registry` + `hcloud_volume_attachment.registry` +
  `hcloud_firewall_attachment.registry` + `hcloud_volume.registry`) to re-run cloud-init + apply any
  pending storage-volume resize **without SSH**. *(Grew to a **6-target** set — the isolated
  `doppler_secret.registry_betterstack_logs_token` — under the #6240/#6244 amendment below.)* *(Grew to a **6-target** set — + `doppler_secret.registry_betterstack_logs_token` —
  in the #6240/#6244 amendment below.)* A sourced destroy-guard
  (`tests/scripts/lib/registry-host-replace-gate.sh`, no `[ack-destroy]` bypass —
  `hr-menu-option-ack-not-prod-write-auth`) PRESERVES the zot OCI store volume (size-update-only,
  never delete/forget/replace) and positively asserts the new host re-attaches to its private NIC +
  deny-all firewall. It is a **larger, stricter** gate than inngest's (5-member allow-set vs 3;
  positive NIC/firewall assertions; the storage volume in-scope so its size update rides in — the
  4-target scope would have aborted the very fix). The dispatch job is stripped from the per-merge
  parity coverage anchor (`stripDispatchJobs`).
- **Alert recipient (free-tier IaC path).** Recipients were not managed in Terraform at all, so only
  the account owner was emailed and the incident stayed unacknowledged.
  `betteruptime_team_member.ops` (email `ops@jikigai.com`, `role = "responder"`,
  `team_name = "Your team"`) is now the IaC-managed recipient in `uptime-alerts.tf`, auto-applied
  per-merge via `-target=betteruptime_team_member.ops`. It authenticates via the existing global
  `var.betterstack_api_token` (no new variable). Escalation `betteruptime_policy` stays paid-gated
  (`var.betterstack_paid_tier`, unchanged). The member is **inert until ops@ accepts the one-time
  invite** (its own inbox); if free-tier non-owner routing proves owner-only the documented fallback
  is a `betteruptime_outgoing_webhook` forward or a Responder-tier upgrade (expense-gated, out of
  scope). Status stays **Adopting**.

  *2026-11-16: the free-tier premise above did not hold: `role = "responder"` consumed a billed
  Responder license (the 2026-11-14 invoice bills 2 at $34; see `expenses.md`). The operator then
  made ops@ the org Admin in the vendor UI. Terraform cannot manage an Admin (the provider manages
  non-admin members only), so `betteruptime_team_member.ops` is forgotten
  (`removed { destroy = false }`). The kept `-target` triggers the forget on the merge's apply and
  is inert afterwards. Recipient membership is vendor-UI state again; Slack (ADR-260) and the
  incident mirror (ADR-298) do not depend on it.*

### Disk-full root cause + blind-host observability (amendment 2026-07-08, #6240/#6244)

The 2026-07-08 17:20 UTC `registry-host-replace` (fresh host, PRESERVED 30 GB volume) did **not**
fix the crane 500-on-blob-upload; the disk heartbeat still never pinged. A disk-full condition that
survives a fresh host on a preserved volume is a **filesystem**, not a host, fault: the on-boot
`resize2fs` was wrapped in `|| true`, so it **silently failed** and the ext4 fs on `/var/lib/zot`
never grew to fill the 30 GB block device — it filled, zot 500'd every push with `ENOSPC`, and the
absence-based heartbeat (pings only while `<85%`) never fired. The prior post-mortem read the Hetzner
volume API ("~30 GB") as "not full", but that API reports the **block-device** size, never the
**filesystem** size, and there was no `df` observability to tell them apart. Three coupled remedies:

- **Boot isolation-guard cardinality 2 → 3.** The `cloud-init-registry.yml` self-check now admits a
  third secret **`BETTERSTACK_LOGS_TOKEN`** by name (asserting `n_total == 3 && n_admitted == 3` over
  the exact set `{ZOT_PULL_TOKEN, ZOT_PUSH_TOKEN, BETTERSTACK_LOGS_TOKEN}`), mirroring the ADR-100
  `cloud-init-inngest.yml` precedent. Deleting the logs token post-cutover FATALs the bootstrap (loud
  fail > silent observability blind spot); the check keys on the NAME, so value rotation is safe. The
  token is provisioned by `doppler_secret.registry_betterstack_logs_token` (isolated `soleur-registry/prd`,
  exact mirror of `inngest-betterstack-token.tf`, value from the no-default `var.betterstack_logs_token`)
  and **MUST ride the SAME `registry-host-replace` dispatch** as the host replace — so the dispatch
  `-target` set + the destroy-guard allow-set both grew 5 → 6 to include it (a 2-secret config now
  FATALs the boot, a worse outage — the ordering is load-bearing).

- **Blind-host disk observability (#6244).** The deny-all-ingress, no-SSH registry host now
  self-reports its disk state as ONE structured **`SOLEUR_ZOT_DISK`** event
  (`pcent`, `fs_size_gb`, `block_size_gb`, `resize_ok`, `zot_restarts`, `ping_rc`) to the **existing**
  Better Stack Logs source **2457081** ("isolated" was never accurate and is corrected here: the web hosts and the Inngest node ship to the same source, and from #7440/ADR-184 so does the registry host's zot-log shipper — rows are told apart only by a per-host discriminator) (reused via the same token + region-bound ingest URL
  `s2457081.eu-fsn-3` that `vector.toml` ships to — no new source), queryable via
  `scripts/betterstack-query.sh --grep SOLEUR_ZOT_DISK` with NO SSH. The `#6244`-suggested
  journald-`logger` interim was rejected (journald needs SSH to read — `hr-no-ssh-fallback-in-runbooks`).
  The event's fields discriminate all three competing root causes in one line: fs-not-grown
  (`resize_ok=false` OR `fs_size_gb ≪ block_size_gb`), gc-too-slow (`resize_ok=true`, `fs≈28 GiB`,
  `pcent≥85`), and zot-mid-write-crash (`pcent<85`, `fs≈28 GiB`, `zot_restarts>0`). Delivered by folding
  the report into `zot-disk-heartbeat.sh` under a `doppler run --project soleur-registry --config prd`
  cron wrapper (token injected at run time, never baked into user_data). This adds the
  `zotRegistry → betterstack` edge in `model.c4`.

- **resize2fs fail-loud + gc/retention remediation (#6240).** The resize path drops `|| true`
  (silent-swallow), waits for the volume device node (attach race), re-ensures `e2fsprogs` (the
  cloud-init `packages:` stage is non-fatal), asserts the ext4-on-raw-device (no-partition) invariant,
  and captures `df` before/after + the resize2fs exit code into `/var/lib/zot/.resize-result` for the
  reporter to ship. A genuine resize failure is LOUD in telemetry (`resize_ok=false`) but does NOT
  wedge the boot — zot still launches on the existing fs so the host stays reachable to self-report
  (fail-loud, not fail-dark). `config.json` gc/retention tightened `gcInterval` 24h → 1h and
  `retention.delay` 24h → 2h (keep-set + `gcDelay` unchanged) so a filling store reclaims within ~1h;
  no on-boot gc trigger is issued (zot v2.1.2 exposes no sanctioned on-demand gc endpoint —
  `hr-verify-repo-capability-claim`). Status stays **Adopting**.

- **Capacity-vs-retention recurrence (2026-07-09, #6247).** The #6240 fix tightened gc/retention
  **timing** but deliberately left the keep-**set** unchanged. A recurrence followed: `SOLEUR_ZOT_DISK`
  showed the 30 GB ext4 fs **genuinely full** (`pcent=100`, `resize_ok=true`,
  `fs_size_gb=30=block_size_gb`, `zot_restarts` climbing) — NOT a resize regression, but the exact
  telemetry-gated *grow-the-volume* contingency #6244 pre-registered as #6247. Root cause: the
  `storage.retention` keep-set (`latest` + **unbounded** `sha256-.*` sig referrers + **10** `v*` + **10**
  commit-sha, **per repo across 2 platform-image repos**, each image ~1.5–2 GB) legitimately **exceeded
  30 GB**, and gc cannot reclaim a blob the policy says to KEEP. Resolution — **both levers, one PR, one
  `registry-host-replace` dispatch**: (1) grow `var.registry_volume_size` **30 → 60 GB** (Hetzner
  in-place volume resize preserving data; the fail-loud `resize2fs` grows the ext4 on the next boot);
  (2) tighten the keep-set — `mostRecentlyPushedCount` **10 → 5** for `v*` and commit-sha, and **bound
  the previously-absolute "ALWAYS keep every `sha256-*`" rule** at `mostRecentlyPushedCount` **50**.
  The `sha256-.*` bound revises the prior invariant and is coupled to deploy-time `cosign verify`
  (ADR-087): `mostRecentlyPushedCount` is push-ORDER heuristic and can evict out of order under the
  backfill/re-sign path above, and GHCR does NOT rescue a zot-pruned sig on a **kept** image (atomic-move
  fetches the `.sig` from whichever registry serves the pull). 50 sits far above the true keep
  requirement (~12–18 sig-tags/repo) so it never prunes a kept image's sig at current scale; blast
  radius today is WARN-mode (`ci-deploy.sh`), becoming blocking at the WARN→ENFORCE flip (#6129). No
  gate/workflow change: the `registry-host-replace` destroy-guard already permits a volume `["update"]`.
  Status stays **Adopting**.

### Durable restart-loop recurrence alarm (amendment 2026-07-10, #6291)

The #6244 `SOLEUR_ZOT_DISK` self-report closed the *disk*-observability gap, but nothing stood
watch on it continuously once #6288's one-shot soak follow-through
(`zot-restart-plateau-6288.sh`) auto-closes. The disk-absence heartbeat `soleur-registry-disk-prd`
pings **only while `/var/lib/zot < 85%`**, so a **disk-independent** OOM restart-loop (the #6288
failure mode — zot OOM-restart-looping ~4/min during the boot scan of the ~35 GB store) leaves the
heartbeat **GREEN** throughout. A durable, continuous recurrence alarm now closes that liveness gap:

- **Mechanism = an in-repo GitHub-Actions scheduled-cron poller**
  (`.github/workflows/scheduled-zot-restart-loop.yml`, `*/30 * * * *` (now `0 * * * *` plus the web dispatch clock, ADR-248)) that reads the
  `SOLEUR_ZOT_DISK` stream from Better Stack Logs source 2457081 via `betterstack-query.sh`
  (ClickHouse SQL), evaluates three firing conditions in `scripts/zot-restart-loop-alarm.sh`
  (scoped to the newest `boot_id`: `exit_code=137` seen, OR `zot_restarts` climbs across ≥3
  consecutive events, OR `oom_kills_5m > 0`), and routes a fire to a deduped **`action-required`**
  `[ci/zot-restart-loop]` GitHub issue carrying the decoded cause (host/kernel OOM vs cgroup-cap
  contained vs non-OOM `zot_last_err`). On recovery it auto-closes. A distinct
  `[ci/zot-telemetry-silent]` issue fires if the token-gated reporter goes dark while the
  token-free disk heartbeat + Sentry monitor stay GREEN (the GREEN-while-broken blind spot, one
  layer up). Its own liveness is a Sentry cron monitor (`sentry_cron_monitor.zot_restart_loop_alarm`,
  slug `scheduled-zot-restart-loop`) so a *dark* alarm also alerts. The trusted-region parse
  (strip the free-text `zot_last_err` tail before any key=value parse; scope to the newest
  `boot_id`; filter `-1` inspect-miss sentinels) is extracted into one sourced helper
  (`scripts/lib/zot-telemetry-parse.sh`) that BOTH the alarm and the #6288 soak probe consume — one
  home for the spoof-resistance invariant.

#### Pattern: Better Stack log-content alarms

**A recurring, reusable precedent** (grep-findable here + cross-linked from
`knowledge-base/engineering/operations/runbooks/betterstack-log-query.md`): a **log-*content*
recurrence alarm over a Better Stack Logs source is an in-repo GH-Actions cron poller** (query via
`betterstack-query.sh` → decode/threshold in a `scripts/` checker → deduped `action-required`
GitHub issue → Sentry self-liveness heartbeat), **NOT** a native Better Stack alert. This alarm
(#6291) and the `scheduled-followthrough-sweeper.yml` soak probes both recur this shape. The
`BetterStackHQ/better-uptime` Terraform provider has **no** log-alert resource (only
`betteruptime_monitor`/`_heartbeat`/`_policy`; the sibling `logtail` provider does — see the
2026-09-13 amendment below), and even the programmatic **Telemetry v2 SQL-alert
API** (which *does* exist — see §Alternatives) is rejected for this signal class because: (1) the
stateful consecutive-climb condition + newest-`boot_id` scoping are not faithfully expressible as a
single `{{time}}`-bucketed threshold; (2) the operator surface must be a digest-visible GitHub
`action-required` issue, not an ops@ email; (3) it is not a first-class TF resource, so it would
split the decode source-of-truth off from the reporter's decode semantics. Choose the GH-cron poller
for future log-content alarms unless a signal is a pure stateless per-bucket count with an
email-acceptable surface.

### Native Logs alerts via the `logtail` provider (amendment 2026-09-13, #8097 / ADR-218)

The provider-gap sentence above is amended, not deleted: the `better-uptime` provider still has no
log-alert resource, but the sibling `BetterStackHQ/logtail` provider **does** —
`logtail_exploration_alert`, first used by [ADR-218](ADR-218-native-better-stack-logs-alerts-are-terraform-managed-via-the-logtail-provider.md)
for `soleur-monitor-send-failed-prd` (#8097), the exception case this paragraph already named: a
pure stateless per-bucket count with an email-acceptable surface. The poller pattern remains the
default for the stateful, newest-scoped signal class described here; ADR-218 records the
routing contract, the `treat_as_zero` rationale and the opt-in policy for further PRIORITY-2
classes. Rejection (2) above is reconciled there too: for a signal whose point is independence
from Sentry/Resend/GitHub, email is the surface.

### Reprovisioning path + alert recipient — restart-loop alarm cross-ref (amendment 2026-07-10, #6291)

The restart-loop alarm is fully automated post-merge: `apply-sentry-infra.yml` auto-applies the new
`sentry_cron_monitor` on merge, and the workflow schedule fires the first run — no operator step.

### Guest-side LUKS at-rest for the store volume (amendment 2026-07-24, #6895)

`hcloud_volume.registry` was a **plaintext ext4** block volume (ADR-140 recorded it as a
`plaintext-exception` row in the encryption-posture ledger). It now carries **guest-side LUKS**,
mirroring the `git_data_luks` apparatus (there is no hcloud `encrypted` volume attribute — ADR-140):
the volume is a **raw** device (no `format`), cryptsetup luksFormats/luksOpens it in the guest at
cloud-init (`cloud-init-registry.yml`) unlocked by `REGISTRY_LUKS_KEY`, a `random_password` published
to the isolated `soleur-registry/prd` Doppler config and read at boot via the existing scoped service
token (no new token). The store mounts from `/dev/mapper/registry` at `/var/lib/zot`; a boot-time
oneshot (`registry-luks-open.service`) reopens the mapper after a reboot (the host self-`reboot`s via
the private-NIC guard). The ledger row flips `plaintext-exception → luks`. This is **defense-in-depth
on a disposable mirror** — the store holds only OCI blobs + cosign signatures (our own images)
and carries no user/repo data. ~~re-fills from GHCR~~

**THE "DISPOSABLE" PREMISE NO LONGER HOLDS (2026-07-30).** The store's disposability rested
entirely on "re-fills from GHCR". GHCR is no longer readable, so an emptied store re-fills only
from a **fresh CI dual-push**, and until one lands there is NO registry any host can pull from.
The blobs are still reproducible, which is why this is a recoverability property and not a
data-loss one — but "disposable" invited treating the destroy as free, and it is not. Read every
recut/replace step below as taking production's only pull path offline until CI re-pushes.

<!-- lint-infra-ignore start -->
<!-- Deferred-orchestrator prose: this describes a SANCTIONED, gated operator recut that runs OUTSIDE
     any per-PR apply (the guarded `registry-luks-recut` dispatch), not a human-run step prescribed
     inside a runbook this PR executes. Grandfathered per the lint's own escape hatch; the
     fully-automated vehicle is that guarded dispatch, which has now SHIPPED. -->

**Recut vehicle (the operator step, OUTSIDE the landing PR).** Encrypting the *live* volume is a
destroy+recreate: a scoped **`terraform apply -replace` of the volume + its attachment + the host,
all three together** (a fresh raw volume ⇒ cloud-init luksFormats it ⇒ zot re-fills ~~from GHCR~~
**from the next CI dual-push — NOT from GHCR, which is no longer readable. Between the recut and
that push there is no registry production can pull from.**).

**SHIPPED (amendment 2026-07-25).** The vehicle is now the guarded, typed-confirm
`registry-luks-recut` `workflow_dispatch` in `apply-web-platform-infra.yml`, mirroring
`workspaces-luks-recut`/`registry-region-migrate`. It supplies all three `-replace` flags itself, so
the "forgot one" failure mode is no longer reachable by hand. Fences in order: typed
`confirm=RECUT-REGISTRY-LUKS` + a numeric id-pin, the pre-destroy pull-path health gate, the sourced
`registry_luks_recut_gate` (with a live Hetzner existence probe admitting its resume arm),
`stock_preflight_gate`, a **pre**-apply web-1/workspaces zero-touch assert, then the apply, then a
heartbeat-**transition** liveness poll. Operator runbook:
`knowledge-base/engineering/operations/runbooks/registry-luks-recut-6929.md`.

**COLD VEHICLE — mandatory pre-first-fire re-verification.** The dispatch shipped with **zero live
executions**: no recut was scheduled when it merged, so its live-API surfaces (the two Hetzner
probes, ~~the Sentry pull-path query~~, the Better Stack heartbeat read) first meet production at the
single highest-stakes moment — an irreversible destroy of the store.

> **AMENDED 2026-08-05 (#7277).** The Sentry pull-path query is struck because **that surface no
> longer exists**: the D10 gate reads no Sentry signal at all. Leaving it listed would name a live
> surface that is gone, and the cold-vehicle checklist would then be re-verifying nothing.
>
> The change does not shrink the cold surface — it **replaces and widens** it. Four new live
> surfaces first meet production at the same high-stakes moment and are equally cold:
>
> 1. **GHCR-read-from-CI under `packages: read`** — never exercised from a runner. A workstation
>    probe does not establish runner capability (different principal, different scopes). Its
>    failure mode is a safe abort, not an unsafe pass: an insufficiently-scoped token yields
>    `MANIFEST_UNKNOWN` → `NOTFOUND` → abort.
> 2. **The throwaway-zot rehearsal** — starting a pinned zot in the runner, generating an
>    htpasswd, and restoring the full pin set into it. Wall-clock and peak runner disk for the
>    full set are **unmeasured** (Phase 0.4 residual).
> 3. **The `/health` parse** — `version` + `build_sha` from `APP_DOMAIN_BASE`.
> 4. **The post-destroy real restore** into a fresh prod zot over the CF Tunnel — the highest-
>    stakes of the four, because it runs *after* the irreversible step.
>
> The runbook's cold-vehicle section is rewritten around these. The guard *logic* is not cold
(≈22 synthesized gate fixtures including the exact `registry-host-replace` footgun case, a tested
heartbeat poller, and cross-gate divergence + allow-set⇄`-target` parity tests), but the live surface
is. **Before the first-ever fire, all five checks in the runbook's "Cold-vehicle re-verification"
section are REQUIRED**, not advisory: re-run the pull-path positive control; hand-dry-run both
Hetzner probes; re-confirm the heartbeat id and its `period + grace` from tfstate; re-read the
ordering-window records below against current `zot-registry.tf` / `cloud-init-registry.yml`; and fire
immediately before a planned release so the empty-store paging window is bounded. If a probe cannot
be shown to work, fix it and re-verify — do **not** proceed with a degraded gate. A gate that cannot
fail is worse than no gate, because it is read as evidence.

**AMENDED 2026-08-05 (#7277) — the authorization condition below was REPLACED, not repaired.**
ADR-169 supersedes the authorization condition this section records. In one sentence: *a recut is
authorized only when CI has just proven, by executing it, that every image reference production
depends on can be re-materialised into an empty registry from GHCR.* The old condition ("GHCR
covers the empty-store window") could not be repaired because #7071 retracted its premise and its
most direct operand went permanently dark; the new one never claims the window is covered, only
that it is **ended** by a restore that has just succeeded in rehearsal and is then executed for
real by a chained job. The governing rule it introduces — *a gate on an irreversible destroy may
not depend on the component whose failure motivates it* — is in ADR-169. The paragraph immediately
below is retained as the historical record of the superseded design.

~~**Pull-path health gate reads SENTRY, not Better Stack (measured).**~~ The gate was specified against
`betterstack-query.sh --grep ghcr-fallback`. That query can never return a row: `registry_pull_event`
emits to the Sentry store API and to **web**-host journald, while Better Stack's only ingested source
here is the **inngest** vector feed. Measured, not inferred — `--since 720h` greps for both
`ghcr-fallback` and `registry_pull_event` returned zero rows while an ungrepped query over the same
window returned rows normally. The gate now queries Sentry with the same tags
`scripts/followthroughs/zot-soak-6122.sh` already uses.

**Accepted residual — the weaker sibling (#6946).** `registry_region_migrate_gate` accepts the same
bare-create shape with **no** confirm token, **no** id-pin and **no** live probe. An operator whose
`registry-luks-recut` dispatch ABORTs can fire `registry-region-migrate` and get the same creates
through unguarded. Mirroring the id-pin onto that second shipped dispatch was deliberately **not**
done inside this change (it would alter a second dispatch's contract); tracked separately.

**FOOTGUN — do NOT use `registry-host-replace` for the recut.** That existing dispatch **preserves**
the volume, so it boots cloud-init against the still-**plaintext** ext4 volume, which hits the D1/B
`blkid TYPE` discriminator's **else → FATAL refuse** arm (a plaintext volume must be recut, never
silently wiped) and **darks the registry**. Forgetting the `-replace` on the volume has the same
effect. The refuse is the *safe* failure (it never mounts plaintext / never certifies a false-green
posture), but it takes zot down — the only correct first apply is the three-way recut on a fresh volume.

~~**Escrow deliberately omitted.** Unlike `workspaces_luks` (#6649 R2 LUKS-header escrow), there is **no**
header escrow and **no** dedicated at-rest monitor here: passphrase loss ⇒ recreate + re-fill from
GHCR, so escrow buys nothing for a disposable, born-fresh store (matches `git_data_luks`).~~ Rotation is
therefore a volume **recut**, not a bare host replace (`random_password.registry_luks` is deliberately
absent from the host's `replace_triggered_by`, or cloud-init would luksOpen the old-key volume with the
new key and FATAL).

> **STRUCK 2026-08-05 (#7277) — and deliberately NOT repaired.** The struck sentences rest on
> *"passphrase loss ⇒ recreate + re-fill from GHCR"*, which is the same premise #7071 retracted and
> which this section already marks as retracted elsewhere. It had never been marked here, so the
> escrow-omission argument was still standing on it.
>
> **Why the conclusion is not repaired in this PR.** ADR-169 makes "re-fill from GHCR" a *tested
> capability for CI* rather than a retracted premise, which looks like it repairs the argument. It
> does not, yet: at the time of writing that capability has **never once succeeded against
> production** — only against a throwaway registry in a runner. Rebuilding an authorising premise
> on an untested capability is precisely the defect #7277 exists to fix, so doing it here would
> repeat it one paragraph away from where it is named.
>
> The escrow-omission conclusion may therefore still be correct, but it currently stands on
> whatever independent ground it has, not on this reasoning. **Repair is contingent on the first
> successful real restore against production** (the chained `registry_store_restore` job). Record
> that run here when it happens.
>
> Note also what the recut now costs that this paragraph did not price: the restore carries only
> the `required` pin set, so a recut leaves no older image in the store to roll back to until a
> wider restore is run.
<!-- lint-infra-ignore end -->

## Alternatives Considered

The 7 registry-choice options are tabled above. The **apply-path** alternatives (per-PR `-target`
the whole stack; a `workflow_dispatch` warm-standby job; split-cred two-writer choreography) were
routed to the CTO agent and rejected in `apply-path-cto-ruling.md` §"Rejected alternatives"; the
**push-ingress** alternatives (public `/v2/` endpoint; cloudflared on the registry host) were
rejected in the CTO's second ruling in favour of the CF-Tunnel-on-the-web-tunnel bridge.

For the **restart-loop recurrence alarm (#6291)**, the **Better Stack Telemetry v2 SQL-alert API**
was evaluated and rejected *on merits* (not on absence — the endpoints exist):
`POST /api/v2/dashboards/{id}/charts/{cid}/alerts` and `.../explorations/{id}/alerts`, with
`check_period` as the recurring schedule (docs `betterstack.com/docs/logs/api/…`). It can faithfully
express the stateless conditions (`countIf(exit_code=137) > 0`, `oom_kills_5m > 0`) as
`{{time}}`-bucketed thresholds, but it **cannot** faithfully express the stateful `zot_restarts`
consecutive-climb scoped to the *newest* `boot_id` (a `max-min>tol` approximation false-fires on a
single legitimate restart, and `{{time}}`-bucketing loses the newest-`boot_id` discriminator the
hostname-reusing immutable replace requires). It is also **not** a first-class TF resource (provider
gap confirmed) — it would be a REST-provisioned resource whose state lives in Better Stack, needing
a bootstrap + drift handling, with its decode SQL divorced from the reporter's decode semantics; and
its notify surface (ops@ email on the free tier) is weaker than a deduped, digest-visible
`action-required` GitHub issue for a non-technical operator. The **dashboard** manual-config path was
rejected outright (not version-controlled/testable; `hr-exhaust-all-automated-options-before`). See
the `scheduled-zot-restart-loop.yml` gate-override header for the ADR-033-anchored GH-cron-vs-Inngest
substrate rationale.

## Amendment 2026-08-05 (#7282) — Pin freshness: the sole pull path needs a freshness owner

The 2026-07-30 amendment made zot the **sole pull path** with no fallback. That raised the
stakes on a property this ADR never assigned an owner to: **what keeps zot's own binary
current?**

Nothing did. The pin sat at **v2.1.2 (2025-01-17)** — 18 releases and ~18 months behind —
because the only freshness mechanism was a prose comment in `zot-registry.tf` telling a
human to run `crane digest`. Two upstream panic fixes on the cosign-signature path this
deployment exercises on every release (project-zot #4204, #4213, both shipping in v2.1.19)
were sitting unadopted.

> **STATE AT MERGE — the pin is STAGED, not applied.** Past tense above describes the repo,
> not production. `zot-registry.tf` resources are `OPERATOR_APPLIED_EXCLUSIONS`, so merging
> this is inert by construction: **the live registry still runs v2.1.2, and both panic fixes
> remain unadopted in production**, until the `registry-host-replace` apply fires. That apply
> is blocked on #7278 and #6929. Tracked in #7287.
>
> **CORRECTED 2026-08-06 — two items struck from that list.** It read "#7277 (the recut gate has
> no valid PASS condition), #7278, #6929, and Hetzner `cx23` stock."
>
> - **#7277** — closed by PR #7290 (2026-08-05); the recut gate has a PASS condition.
> - **Hetzner `cx23` stock (#7309)** — listed because `cx23` measured unorderable in `hel1-dc2`
>   on 2026-08-04. On 2026-08-06 it measured **orderable** there, and `var.registry_server_type`
>   was repinned to `cpx22`, orderable at every recorded probe. Stock does not gate this apply.
>   The volatility that motivated the repin is real (see the 2026-08-06 addendum); it is a
>   reason to pin a stable type, not a standing blocker.
>
> **CORRECTED 2026-08-06 (#7299): the byte cap was never a blocker and is struck from that
> list.** It read "#7280 (the rendered `user_data` is over Hetzner's 32,768 B cap)". The
> measurement behind that was wrong, not the payload: `registry-userdata-budget.sh` rendered
> `templatefile(...)` without the `replace(..., local.registry_rationale_strip, "")` that
> `zot-registry.tf` applies, so it measured 36,404 B for a payload Hetzner never receives. The
> stored artifact is **9,408 B against the 32,768 B cap — 23,360 B of headroom**. #7280 shipped
> the strip and closed the real breach; the reading did not move because the script was never
> taught to apply it. This paragraph stays true if the apply never fires — which is the point of writing
> it: ADR-096 is what a reader consults to learn what the registry actually runs.

**Decision.** Digest-pinning stays — it is the integrity guarantee and is not in question.
What changes is that the pin now has a **named freshness owner** and a **named enforcement
gate**, and neither is a human remembering.

| Role | Mechanism |
|---|---|
| Detection — "upstream moved" | Poll step on `.github/workflows/rule-audit.yml` (cron 1st + 15th) comparing the pinned version against `repos/project-zot/zot/releases/latest`; files **one** idempotent `zot-pin-drift` issue. **Since #7544 that step and that issue also carry a SECOND, unrelated pin** — the git-data rung-1 rehearsal's `UBUNTU_BASE` in `apps/web-platform/infra/git-data-runcmd-rehearsal.test.sh`, compared against the live `ubuntu:24.04` manifest-list digest. The label and issue are therefore no longer zot-only; read the body for which pin is implicated. |
| Detection — "the analysis went stale" | `MAX_AGE_DAYS=90` age gate against the committed sidecar's capture date, on the same cron |
| Enforcement | `apps/web-platform/infra/zot-image-staleness.test.sh`, registered in `infra-validation.yml`; 12 offline assertions, blocks the PR |
| Analysis of record | `apps/web-platform/infra/zot-image.provenance.md` — config-compat table, non-adoption decisions, version-scoped claim register, rollback target, and a `## Bump procedure` |

**Both detection conditions are required, and they fail differently.** The poll catches
"we are behind" within ~15 days but goes silent if it breaks (revoked token, API shape
change, upstream rename) — and silence reads as health. The age gate needs no network and
reddens off the sidecar's own recorded date, so it still fires when the poll is dead. The
age gate alone is what #7282 already was: a fresh-looking pin 18 releases behind.

**Nothing auto-writes the pin.** The cadence files an issue; a human opens the real PR,
which is then CI-gated and CLA-checked. This is deliberate — an automated write path onto
the sole pull path's binary is the failure mode the gate exists to prevent, not a
convenience to add later.

### `renovate.json5` was removed, and why that is not a regression

The obvious mechanism — Renovate's `customManagers` — was the first draft's choice and was
**wrong on a measurement**: Renovate has **never run against this repository**. Zero
Renovate-authored PRs in its entire history; no Dependency Dashboard issue (which
`config:recommended` creates at onboarding). `renovate.json5` configured a GitHub App that
was never installed.

Had that shipped, the cadence would have been **100% inert and silently so** — and the
draft's own acceptance criterion (`npx renovate --platform=local --dry-run=lookup`) would
have **passed**, because a local dry run proves a regex parses, not that any bot executes
it in production. That is the "guard that tested the one case that cannot happen" shape,
reproduced at plan level inside the plan meant to prevent it.

The file was deleted rather than kept, because it was not inert-but-harmless: it made a
repo-wide supply-chain gap read as covered. The GitHub Actions SHA pins and Dockerfile
base-image digests it advertised managing (`helpers:pinGitHubActionDigests`,
`docker:pinDigests`) have **never rotated**. Deleting it does not create that gap; it stops
hiding it. It is tracked separately as a generalization follow-up.

**If Renovate is ever adopted here, `default:automergeDigest` must be neutralised first.**
Inherited from `config:recommended` via the `extends` chain, it would make the App's *first*
production responsibility an automerged, unreviewed digest write onto the sole pull path's
binary.

### Rollback

Recorded because it existed nowhere before: revert both locals to the sidecar's
`## Previous known-good pin`, merge (inert by `OPERATOR_APPLIED_EXCLUSIONS`), re-fire
`registry-host-replace`. **This works because cloud-init pulls zot from the PUBLIC upstream
registry, never from our own zot** — so a dark zot does not block its own replacement. That
bootstrap paradox is now modeled explicitly (`zotRegistry -> projectZot` in `model.c4`).

Constraints on the revert — all three, because the recovery leg is a second CREATE and is
subject to every gate the forward leg is:

1. **Stock.** `stock_preflight_gate` is ABORTing today. If capacity blocked the apply for
   weeks, a same-day revert may be un-orderable. **Firing the apply is one-way with no
   capacity reservation**, and that must be accepted before it is fired.
2. **~~The byte cap.~~ RETRACTED 2026-08-06 (#7299) — this constraint does not exist.** It read
   "the rendered `user_data` is over Hetzner's hard 32,768 B cap, so the revert strands the
   registry for the same arithmetic reason the forward leg does." That was a phantom: the
   budget script measured the render WITHOUT the comment strip `zot-registry.tf` applies, so it
   reported 36,404 B for a payload no host is given. Measured on the fixed script, the stored
   `user_data` is **9,408 B — 23,360 B under cap**. The byte cap constrains neither the forward
   leg nor the revert. Left in place, struck rather than deleted, because this is a ROLLBACK
   procedure: an operator reading it mid-incident would otherwise conclude a revert is
   unavailable, which is precisely the cost a wrong measurement imposes.
3. **#7277.** The recut gate has no valid PASS condition, and it sits on the same path — it
   is the blocker the plan lists first, and it was also missing here.

## Amendment 2026-08-06 (#7309) — registry host repinned `cx23` → `cpx22` (stock volatility)

The decision record lives here rather than in ADR-143 because **the registry is this ADR's element**, by the same rule ADR-143 states for git-data ("the decision record lives in ADR-068 … because git-data is ADR-068's element, not this ADR's"). ADR-143 carries only a supersede pointer.

### Decision

`var.registry_server_type` defaults to **`cpx22`** (2 vCPU AMD x86, 4 GB, ~€19.49/mo net) instead of `cx23` (~€5.49/mo net).

Same 2c/4g shape, so nothing derived moves: `local.registry_arch` stays `amd64`, `local.zot_image` stays the `zot-linux-amd64` repository, and `local.registry_memory_cap_mb` stays 3072m. Verified rather than assumed — the stripped `user_data` render is byte-identical to the pre-change tree (23,677 B both sides), and the stored artifact measures 9,408 B against the 32,768 B Hetzner cap.

### Ground — and what it is NOT

**Not unorderability.** #7309's title says `cx23` is unorderable in `hel1-dc2`. Probed live 2026-08-06 from `.server_types.available`, it is **orderable there**. That claim is false and is not restated in this tree.

The ground is the *shape* of the availability column. `cx23` in `hel1-dc2`:

| probe | source | `cx23` | `cpx22` |
|---|---|---|---|
| 2026-07-15 | #6457 cap-headroom probe | ✓ | ✓ |
| 2026-07-25 | ADR-143 "Live stock probe" table | ✓ | ✓ |
| 2026-07-26 | #6966 | ✗ | ✓ |
| 2026-08-04 | #7280 | ✗ | ✓ |
| 2026-08-06 | #7309 | ✓ | ✓ |

**Two direction changes across twelve days, the first inside twenty-four hours** — "in stock" on 07-25 to orderable in 0 of 3 EU DCs on 07-26 — with no `deprecation` block on any of them. `cpx22` held at every probe.

A `registry_server_type` change is a host **replace**: `user_data` is ForceNew and `hcloud_server.registry` deliberately carries no `lifecycle.ignore_changes`, so the apply destroys the host and then creates one, with no capacity reservation in front of the create. A failed create is not recoverable by rollback — the revert is a **second** create against the same supply, with the sole pull path already dark (ADR-169). Pinning that path to a type whose availability moved twice in a fortnight is the risk this repin removes. Availability is not a property of a server type; a dated ✓ is not a capacity reservation.

The live series and its sources are single-sourced at `zot-registry.tf`, anchor `STOCK REALITY`.

### Cost

+€14.00/mo, +€168/yr, **3.55×** on this host. Operator accepted explicitly before the change was authorized. Recorded in `knowledge-base/operations/expenses.md` as declared-vs-billing: a new `approved-not-billing` `CPX22 (registry)` row with the active `CX23 (registry)` row left at 5.93/`active`. Billing does not move until the host-replace; pre-dating that flip is the defect #6453 corrected. Product COGS shift is `+$15.12 / $223.39 = +6.77%` with no `ceil(burn / price)` boundary crossed at $49 or $48, so `cost-model.md`'s subtotals are unchanged.

**The revert path is itself a cost decision, recorded here rather than only in a Terraform
comment.** If 4 GB proves wrong, the 8 GB options are `cx33` (~€8.49/mo net) and `cpx32`
(~€35.49/mo net). `cx33` was ✗ in `hel1-dc2` on 2026-07-26 **and** on 2026-08-06, so `cpx32` — ✓ at
every recorded probe — is the standing option, at **6.5× the pre-repin registry cost** and larger
than the change this amendment exists to record. That is contingent, not committed: re-probe
`hel1-dc2` before choosing, and take `cx33` on a fresh ✓. Recorded because a registry type change
is a cost decision, which is the whole premise of this amendment — the *next* one should not live
only in a variable's comment.

### What this does NOT do

**It schedules no apply.** Merging fires the per-PR `terraform apply`, but its `-target` set does not include `hcloud_server.registry` or anything depending on it, so that apply cannot reach this host. The untargeted 12h drift plan will now report the pending replace with a `server_type` diff as well as `user_data`, and never applies it. The real replace stays behind the guarded, menu-acked `registry-host-replace` / `registry-luks-recut` dispatch.

It also does not make the replace *safe*. The live volume is still plaintext ext4, so a fresh host boots into `cloud-init-registry.yml`'s `refusing-non-luks-device` FATAL and comes up dark. *[Superseded 2026-08-10: the recut fired (run 31437037877); current posture is the ledger's `hcloud_volume.registry` row.]* That is #6929's recut. The repin improves the odds the Hetzner CREATE call succeeds; that is one step, not authorization.

**Q1 — whether `server_type` is ForceNew or an in-place resize — is deliberately unmeasured.** The repo contradicts itself (this ADR vs `variables.tf` and the destroy-guard's `reboot_updates` counter), and a `terraform plan` would be confounded by the already-pending replace: it returns `["delete","create"]` regardless, which would have manufactured a false "ForceNew confirmed" into an ADR a future one-way recreate would cite. Routed to #7287.

### Consequence for #6460

`cx33` was probed the same day: **✗ in `hel1-dc2`**, ✓ in `nbg1-dc3` and `fsn1-dc14`. web-1 and `soleur-grok-dogfood` both run in `hel1`, so their DR gap is unchanged — a fleet-wide reading says "cx33 is available" and answers the wrong question. Whatever periodic audit #6460 builds must sample **repeatedly and per datacenter**; a single fleet-wide probe would have certified any of the contradictory answers in the table above.

## Amendment 2026-08-06 — the cold-vehicle checklist verified logic, never its live inputs

Cold-vehicle item 3 names the `/health` parse — "`version` + `build_sha` from
`APP_DOMAIN_BASE`". That is the right *surface*, and it passes: curling the host and parsing
both fields works today. The defect was never in this item's wording.

What the checklist never verified is the **input that addresses** that surface. The D10 gate
resolved it by reading a Doppler secret named `APP_DOMAIN_BASE` which **exists in NO config of
the `soleur` project** — measured across all 13 — so the gate aborted before the parse item 3
describes could ever run. (The "confirm it in Doppler" instruction lived in the *runbook*'s
troubleshooting row, not here; an earlier draft of this amendment attributed the runbook's
error to this ADR.) Nothing noticed because every other checklist item exercises gate *logic*,
which is hermetic and stays green regardless of whether the workflow's live inputs resolve.

The real provenance chain runs the other way:

```
apps/web-platform/infra/variables.tf : variable "app_domain_base" (default = "soleur.ai")
  └─ server.tf : APP_DOMAIN_BASE = var.app_domain_base   ← the host env var
  └─ tunnel.tf : registry.${var.app_domain_base}          ← the ingress the recut replaces
```

`APP_DOMAIN_BASE` is a **derived copy** of the Terraform variable, published to the host. Reading
Doppler for it could at best have re-read a copy of the causal source; in fact it read nothing.

**The repo already knew.** `.github/actions/cf-tunnel-registry-bridge/action.yml` carried the
comment *"APP_DOMAIN_BASE is not in prd"* while the D10 step body asserted *"APP_DOMAIN_BASE is a
DOPPLER SECRET"*. Two comments in the same dispatch's chain contradicted each other and the
correct one sat in the leg that actually pushes images. The knowledge was present and unlinked —
which is the reusable lesson here, not the secret name.

Cold-vehicle item 3 is EXTENDED — not superseded; it remains a live cold surface and the
runbook still lists it — by the live-input check now beside it: run the derivation,
build the `/health` URL **from its output**, and assert a `200`. A hand-typed URL tests your
typing, not the gate's input.

## Amendment 2026-08-13 (#7462/#7516) — the inngest cold-boot pull site is migrated, by BAKE not Doppler

This ADR named `cloud-init-inngest.yml` as the last unmigrated pull site in three places
(§Amendment 2026-07-30 (h), the Phase-3 residuals list, and the Phase-5 blocker note) and
predicted the failure precisely: *"Task 5.3 revokes the PAT ⇒ its next fresh boot 401s ⇒ the
host never comes up."*

**The prediction came true early.** The credential stopped working ahead of the deliberate
Phase-5 retirement it was scheduled for, so the host has been dark — nothing binds `:8288`,
and every app-originated dispatch fails (#7228). The pull site is now migrated.

### The mechanism DIVERGES from every other pull site, and the divergence is forced

Everywhere else in the fleet, zot config is read **from Doppler at boot**
(`doppler secrets get ZOT_REGISTRY_URL --project soleur --config prd`). On this host that is
structurally unavailable, for two independent reasons — and the second is the one that makes
this an architectural fact rather than a preference:

1. This host's Doppler token is scoped to project `soleur-inngest`, so keys in project
   `soleur` are unreadable from it.
2. **Adding the keys to `soleur-inngest/prd` would require widening the fail-closed check**
   — "cannot work" (an earlier draft's wording) is too strong: the admitted-name regex is a code
   artifact in the same file, and its own comment records that `BETTERSTACK_LOGS_TOKEN` was
   admitted on exactly the "a name this host's runtime consumes" argument. What makes the bake
   the right call is the measured cold-boot fact the web host records — Doppler answers EMPTY at
   the boot instant — with the isolation check as the second reason. This host runs a fail-**closed**
   boot isolation self-check asserting every visible non-`DOPPLER_` secret is a known inngest
   name (`n_total == n_inngest`). Three new keys make that assertion false → `FATAL` → no
   Vector, no inngest-server, no boot at all. This is exactly what #6500's title records:
   *"adding ZOT_* trips the 5/5 boot-isolation floor."*

So the config is **baked into `user_data` as terraform template vars**
(`zot_registry_endpoint`, `zot_pull_user`, `zot_pull_token`), joining the `ghcr_read_*` and
`betterstack_logs_token` bakes this host already carries for the same stated reason: cold boot
must not depend on Doppler answering at the boot instant. A future reader comparing the two
cloud-inits would otherwise read the divergence as an oversight; it is a consequence of the
credential-isolation decision recorded in the 2026-07-07 amendment above.

Recorded because it is the second load-bearing consequence of that isolation decision: the
first was that deleting `BETTERSTACK_LOGS_TOKEN` post-cutover FATALs the bootstrap; this is
that same fail-closed floor forbidding the fleet's standard zot-enrollment path.

### What this does and does NOT do

**Does:** arms a zot-primary path IN SOURCE — the running host still carries the old
`user_data` until the gated `apply_target=inngest-host-replace` dispatch, so nothing below is
true of the live host at merge. It carries the `@sha256` digest unchanged onto both
legs (`crane copy` is digest-preserving, so one digest resolves on both registries — verified
live on 2026-08-13 by run `31681702541`, whose `crane validate --remote` PASS proves the
**blobs** are present, not merely the manifest); allowlists zot as an insecure registry in the
docker daemon config; authenticates before the pull; and reports `inngest_zot` /
`inngest_ghcr_fallback` / a per-leg total-failure marker.

**Does NOT:**

- **Close #6500.** That issue is an *authorization act* gating Phase 5.3–5.5, and the soak's
  blocker arm reads its state via `gh`. The code landing is necessary, not sufficient: the
  host must actually be delivered and observed pulling from zot. Delivery is the gated
  `apply_target=inngest-host-replace` dispatch, out of scope for #7516.
- **Close the soak's structural blindness to this host.** The Phase-3 residuals list above
  records that this host reports to Better Stack, not the Sentry `stage:` schema, so *"every
  query in the soak is structurally blind to it."* **That remains true after this change.**
  The new markers use stage names identical to the web host's, so one Better Stack query
  covers both — but the soak's `[freshboot]='stage:"inngest_ghcr_fallback"'` entry is a
  **Sentry** query, and this host has zero `soleur-boot-emit` occurrences (that emitter ships
  with the web host's host-script bundle). Routing these markers to Sentry would be a new
  channel and was deliberately cut. Whoever authorizes 5.3–5.5 must therefore treat the soak's
  inngest-freshboot count as covering the **web** host only, and read this host's fallback rate
  from Better Stack separately. This is a live gap, not a resolved one.
  > **Superseded 2026-09-21 (#6500):** the cut was a #7516 scope decision, not a design
  > objection, and the next amendment routes these markers to Sentry — in the template; the gap
  > stays live on the running host until an `inngest-host-replace` builds one from it. See
  > "Amendment 2026-09-21 (#6500)" below.
- **Retire the GHCR leg** — but "retained as break-glass" would be false, and an earlier draft
  of this amendment said exactly that. AP-016 **LAPSED 2026-07-30 (#7071)**: the interim read PAT
  is REVOKED, so the GHCR leg cannot authenticate and returns a guaranteed 401. It is retained as
  the structure a restored credential would slot into, at the cost of one failing pull per boot.
  **The consequence for whoever authorises 5.3–5.5 is the inverse of what "break-glass" implies:
  after this change the dedicated host's boot depends ENTIRELY on zot reachability** — a zot miss
  does not degrade to GHCR, it fails the boot — **and on the freshness of a baked credential that
  has no refresh channel** (rotation requires an `inngest-host-replace`; ADR-135's signed
  config-refresh channel covers host scripts, not `user_data`). Restoring a GHCR pull leg remains
  open debt, per AP-016.

## Amendment 2026-09-21 (#6500) — the inngest pull outcome reaches the Sentry `stage:` schema, by BAKE

- **What changed.** `cloud-init-inngest.yml` now delivers a host-local `/usr/local/bin/soleur-boot-emit`
  (the web emitter's event shape, `host_name:"soleur-inngest"`) and calls it from both zot-leg
  outcome arms (`inngest_zot` info, `inngest_ghcr_fallback` warning), in the foreground with
  `|| true`. The Better Stack phone-home is kept as a second, independently-credentialed channel.
  **Superseded 2026-09-24 (#8036 item 1d):** the miss arm now emits `inngest_pull_fatal` at
  fatal and ends the boot; there is no GHCR fallback pull behind it.
- **By bake, not Doppler** — the same reason as the 2026-08-13 amendment. The DSN is the existing
  `var.sentry_dsn` root variable (already baked into web-1 and git-data), written to
  `/etc/default/soleur-sentry-dsn` (0600) and read with `sed`, never sourced. Adding a name to
  `soleur-inngest/prd` would make the boot fatal, because that project is checked by exact
  name-set equality.
- **The soak.** `zot-soak-6122.sh` gains a host-pinned denominator
  (`stage:"inngest_zot" host_name:"soleur-inngest"`, FAIL on 0) and a syntax-anchored
  corroboration that both call sites exist. `[freshboot]` stays bare.
- **New coupling.** `var.sentry_dsn` is baked into the `user_data` of three roots, and only the web
  hosts carry `ignore_changes = [user_data]`: rotating `SENTRY_DSN` in `prd_terraform` now leaves
  `hcloud_server.inngest` (this amendment), `hcloud_server.git_data` (pre-existing,
  `git-data.tf` ignores only `ssh_keys`) and the rung2 rehearsal host pending a replace. Nothing
  automated plans those servers, so the practical effect is that the `inngest-host` dispatch aborts
  on `server_touched` until an `inngest-host-replace` window, and an operator-local full apply
  would replace the scheduler. Rotate the DSN only together with those windows.
- **Guards.** A second `lifecycle.precondition` on `hcloud_server.inngest` refuses a malformed DSN
  (a trailing newline makes the whole cloud-config unparseable, so the replacement would boot with
  none of its configuration). The `inngest-host-replace` job WARNS, and proceeds, on an empty or
  unreadable `SENTRY_DSN` before it plans. It does not refuse, because that job is also the recovery
  route after a failed `inngest-volume-recut`, and the boot does not need the DSN.
- **Delivery hazard.** Every replace of this host inherits the `INNGEST_CUTOVER_FLIP` stranding
  hazard: check the flag first, per `runbooks/inngest-server.md` § "Inherited `done` after a host
  replace (#7228)".
- **What it does NOT do.** It does not close #6500 and does not authorize 5.3–5.5. It takes
  effect only after an `inngest-host-replace` dispatch in an ADR-100 window, and a Sentry event
  is forgeable with the public DSN, so the Better Stack marker must corroborate it before anyone
  posts `RESULT: PASS`.

## Amendment 2026-09-21 (#8408) — zot's launch is fail-closed on every start

zot's launch moves from fail-open (serve whatever `/var/lib/zot` holds) to **fail-closed on every
container start**. It is an explicit trade of availability for integrity on the sole pull path. The first-boot
`findmnt … /dev/mapper/registry` gate ran once. Docker's restart policy after a reboot and the NIC
guard's `docker restart zot` bypassed it, so a reboot with the mapper still closed served the empty
root-disk directory. zot now bind-mounts `/var/lib/zot/.soleur-luks-sentinel` with `--mount`, which
refuses a missing source (`-v` would create one), and the sentinel lives only inside the opened LUKS
filesystem. The recovery is the NIC guard's new arm, which starts zot within one 5-minute tick once the store
is mounted, and only when the container exists, is neither running nor restarting, and the sentinel
is a regular file rather than a symlink. So once the mapper is open, fail-closed downtime is at most
one tick. While the mapper cannot open (a wrong or missing key, a detached volume), the downtime is
**unbounded**: zot stays down until that is fixed. That is the intended trade, and it is never a
silent empty-store serve. The gate proves the failure mode is absent. It is not an adversary
control: a root copy of the store that carried the sentinel would pass it. The same change adds a
daily escrow re-test (`store_escrow=` on SOLEUR_ZOT_DISK) and the `registry_store_not_luks` alert.
This otherwise implements the LUKS decision above (#6895 D2); no topology changes.

**Status: CODE-DECLARED.** The template reaches the registry host only on a replace (ForceNew
`user_data`). Until the next replace boots it, none of this amendment has run on a host; the
first boot's `luks_open_arm=` and `store_escrow=` rows are the evidence that it has.
**Delivered 2026-09-22** on boot 5639cc07 (registry-host-replace run 35672138112):
`store_probe_rc=cs0.bk0`, `store_luks=yes`, and `store_escrow=ok` first observed at 00:50:02Z (#8408).

## Amendment 2026-09-22 (#6122) — the cutover happened on 2026-07-17 and was never recorded; the backfilled soak FAILs

**The cutover happened.** Sentry's earliest zot-served web pull
(`feature:supply-chain op:image-pull registry:"zot" image:"web"`) is **2026-07-17T19:51:49Z**, and
nothing earlier is in the 90-day retention. Since then there have been 392 such pulls. Nobody
recorded the flip: the revert runbook had no cutover UTC, `zot-soak-6122.sh` kept
`START=<POST_CUTOVER_UTC>`, and this ADR's status passage still read "the cutover has not
happened". GHCR then stopped working around 2026-07-29 (PAT revoked out-of-band, minter
disabled; #7071), so zot has been the sole pull path since then, without the soak that was meant
to authorize that state.

**What changed.** `START` is pinned to **2026-07-17T19:45:00Z**, a few minutes before the first
zot pull. A test in `zot-soak-6122.test.sh` fails on any default later than
2026-07-17T19:51:49Z. The cutover record lives in `runbooks/zot-registry-revert.md` § "Cutover
record (#6122)".

**Backfilled verdict: FAIL, six fallbacks.** Run over the pinned window on 2026-09-22:

- 2026-07-17, two `zot-gate-degraded` (flip day);
- 2026-07-26 and 07-27, three `app_ghcr_served` (web fresh boots served by GHCR);
- 2026-09-22 07:01:49Z, one `inngest_ghcr_fallback` (#8539, NIC race on an inngest replace).

The window was otherwise clean for eight weeks, 2026-07-27 to 2026-09-22.

**This does not authorize 5.3–5.5, and no one may move `START` later to make it pass.**
A late `START` is the false-PASS route the script header names. Two further facts bear on any
future verdict:

- **The web fresh-boot path via zot has never been observed.** `stage:"app_zot"` has 0 events,
  because no web host has been freshly booted since 2026-07-27. Only rolling deploys have been
  served by zot.
- **#8539 is open.** A fresh inngest boot can lose its private-NIC race, and with GHCR dead
  that strands the scheduler.

Re-arming the soak with a new window after the causes are fixed is an operator decision
recorded on #6122. It is not a parameter change. **The soak is not enrolled** in the sweeper:
with this `START`, its verdict is fixed at FAIL, so a daily run adds no information.

> **Superseded 2026-09-24 (#8036 item 1d):** the operator made that decision on #6122 (comment
> 5811202876). The soak is re-armed at a new `START`, 2026-09-24T03:22:41Z (the #8660 merge), and
> enrolled on #6122. This is a new window, not the old `START` moved later: the FAIL verdict above
> stays the record of the 2026-07-17 window. See "Amendment 2026-09-24 (#8036 item 1d)".

## Amendment 2026-09-23 (#8651) — the web cold-boot pull site is migrated, by BAKE

**State at merge: armed in source, not yet observed on a host (`adopting`).** Merging changes no
host (`hcloud_server.web` ignores `user_data`). The observed claim is appended when a
`web-host-replace` of web-2 boots zot-served. `scripts/followthroughs/web-fresh-boot-zot-8651.sh`
owns the closure of issue 8651 and grades only that replace job's own log, never a Sentry event:
the web-platform DSN is public, so a Sentry event alone is forgeable.

### What was wrong — and a correction to three earlier statements

The web seed pull in `cloud-init.yml` chose zot only if `doppler secrets get ZOT_REGISTRY_URL`
returned a value and a 3-second `/v2/` probe then answered. The Doppler read never returned a
value. Every Doppler call above the terminal block's `set -a; . /etc/default/webhook-deploy; set +a`
ran with no `DOPPLER_TOKEN` in its environment. Either the token file had not been sourced in that
shell at all (the read that decided the ref), or it had been sourced with a bare `.` inside a
subshell, which assigns without exporting (#6985). Every call was tokenless (reproduced:
`Doppler Error: you must provide a token`), its error was swallowed, and the ref stayed on GHCR
**before the probe was evaluated at all**. Sentry over 90 days: 0 `app_zot`, 0 `app_ghcr_fallback`,
3 `app_ghcr_served`. Once the GHCR read PAT was revoked (AP-016), every fresh web boot was dark. The
replace of web-2 in run 35912244388 failed at `stage=pull` with
`ghcr_login_fail: … denied | pull_err: … unauthorized`.

This corrects three dated statements above. They are left as written; this entry supersedes them:

- 2026-08-13: "the measured cold-boot fact the web host records — Doppler answers EMPTY at the
  boot instant". What the web host recorded was its own tokenless call. It says nothing about
  Doppler's availability. The inngest bake still stands on its other grounds: no Doppler network
  dependency at cold boot, and the fail-closed isolation check.
- 2026-08-13: "Everywhere else in the fleet, zot config is read from Doppler at boot". After this
  change no `cloud-init.yml` runcmd site reads zot config from Doppler. `soleur-host-bootstrap.sh`
  still carries a tokenless `ZOT_REGISTRY_URL` read that the bake supersedes. It is dead code, left
  in place because any host-script edit breaks the replace job's coherence preflight against
  web-1's running image. (**Superseded 2026-09-24 (#8036 item 1d):** deleted, with the GHCR login
  in the same subshell. The preflight passes once web-1 runs the release built from that merge.)
  Only the **deploy path** (`ci-deploy.sh`, under the webhook unit's
  exported environment) reads zot config from Doppler with a token.
- 2026-09-22: "`stage:"app_zot"` has 0 events, because no web host has been freshly booted since
  2026-07-27". The zero had a second cause: no fresh web boot *could* reach zot. The replace on
  2026-09-23 is that case.

The issue body and the soak blocker commit attribute the dark boot to "the 3-second probe
losing". The code and the telemetry say otherwise. The soak's `WEB_BLOCKER` arm is not edited:
its gate (issue 8651 CLOSED as COMPLETED) is correct whatever the mechanism.

### Decision

- **Bake, like inngest.** The endpoint is the compile-time `local.registry_endpoint`, which was
  already in `user_data` as the `insecure-registries` entry. The pull credential is
  `local.zot_pull_user` plus `random_password.zot_pull.result`, read from the in-root resource
  rather than a new root variable (see the whole-apply hazard in `inngest-host.tf`). There is no
  Doppler read on the resolution path and no probe. The bounded, retried, timeout-wrapped pull
  is the probe. The zot pull runs only after a successful zot login, since zot allows no
  anonymous access, and a timed-out attempt stops the retries.
- **Zot-first only for digest-pinned GHCR refs.** Only a `ghcr.io/…@sha256:` ref is rewritten
  to zot. A digest pin is the integrity guarantee on a plain-HTTP link (ledger row "web hosts
  -> zot registry", exception #6897). Any other ref, including a tag, is **never sent to zot**
  and records `cause=unpinned`. It then takes the login-gated GHCR leg (TLS). While AP-016 holds,
  that leg fails at login and the boot fails loud. With a restored GHCR credential it would be
  served by GHCR over TLS, and the `unpinned` cause is still recorded in the success detail.
  (**Superseded 2026-09-24 (#8036 item 1d):** there is no GHCR leg; a tag-only ref fails the boot
  at `stage=pull` with `cause=unpinned`. A restored credential would change nothing.)
  Every dispatch path pins `@sha256` (`host-image-coherence-preflight.sh`).
- **The GHCR leg fails closed at login.** A GHCR pull is attempted only after the baked GHCR
  login succeeds. A dead credential therefore surfaces as `ghcr=[login=fail,pull=not-attempted]`
  (or `login=empty` when the bake is blank) in the fatal detail, not as a 401 at pull. This closes
  the fail-open-login / fail-closed-pull asymmetry #6500 documented. The leg itself stays: its
  retirement remains #8036 1d and 5.3 here, and the #6285 tripwire comment is kept.
  (**Superseded 2026-09-24 (#8036 item 1d):** the leg and the `ghcr=[…]` detail field are
  deleted; the #6285 tripwire has fired.) **Web fresh
  boot now depends entirely on zot reachability** while AP-016 holds. That is the consequence the
  inngest amendment states, now true of every fresh-boot site in the fleet.
- **The private NIC is converged, then waited for** (#6438, the web half of the #8539 race; CTO
  ruling). Web hosts attach the private network through a separate `hcloud_server_network.web`,
  exactly like inngest, and ADR-115 records that waiting alone does not configure a hot-attached
  NIC that networkd left `unmanaged`. `write_files` ships the inngest
  `99-soleur-private-fallback.network` byte-for-byte, and runcmd runs `networkctl reload` early.
  If the reload fails it emits `private_nic_probe_fault` (detail `gate=reload`), a stage the existing alert already routes.
  Then a counter-bounded, fail-open 75 × 2 s wait reports `private_nic_timeout` /
  `private_nic_probe_fault` (routed by `web_private_nic_boot_gate`; detail `gate=seed`) and
  nothing on ready. Its outcome rides the detail as `nic=<outcome>:<s>`. The baked `soleur-wait-nic`
  ships inside the image this pull fetches, so it cannot run first. ADR-123's amendment records
  why a create-time file on a not-yet-serving host is not the live-origin self-convergence that
  ADR-123 forbids.
- **Failures name both legs, fixed fields first.** `_emit` caps `detail` at 200 characters, so
  the fixed fields come before any free text:
  `nic=<o>:<s> zot=[login=,n=,cause=auth|unreach|manifest|timeout|unpinned|other] ghcr=[login=,pull=] pull_err: <redacted tail>`.
  Tails are redacted before the cut. The per-leg wording matches the inngest
  `oci-pull-ALL-LEGS-FAILED` marker. The same `zot=[…]` fields ride the `app_ghcr_fallback`
  detail and the success detail (`zot_login=… ghcr_login=… nic=… zot=[…]`), so a GHCR-served boot
  still says why zot missed. `_emit` and the `bootcmd` beacon gain a `host_name` tag, since run
  35912244388's events printed `host=?`.
  **Superseded 2026-09-24 (#8036 item 1d):** `ghcr=[…]`, `ghcr_login=`, `app_ghcr_fallback` and
  `oci-pull-ALL-LEGS-FAILED` no longer exist. The fatal detail is `nic=… zot=[login,n,cause] pull_err: …`
  and the success detail `zot_login=… nic=… zot=[…]`.
- **`_emit`'s Doppler DSN fallback is deleted.** It could spawn doppler whenever the baked DSN
  was empty but could never return a value (tokenless, per the above).
- **No `doppler` invocation remains in `cloud-init.yml` runcmd above the terminal exporting
  source.** `cloud-init-web-zot-seed.test.sh` pins this with a census: 11 call sites at the
  branch point, 0 after.

### What this does NOT do

(**Superseded 2026-09-24:** #8036 item 1d retired the GHCR leg and edited the host-script; see
"Amendment 2026-09-24 (#8036 item 1d)".) It does not retire the GHCR leg (#8036 1d / 5.3), change any host-script (that would break the
replace job's coherence preflight against web-1's running image), deliver the networkd file to
web-1 through the SSH provisioners (that would be the live-origin change ADR-123 forbids), or
rotate any credential. `random_password.zot_pull` is create-time in `user_data`, so rotating it
strands fresh boots of hosts created before the rotation. This is the same as inngest.

It also narrows one soak signal, recorded for the operator rather than changed here. With GHCR
dead, a fresh-boot zot miss now emits only the `stage=pull` fatal, not `app_ghcr_fallback`.
`zot-soak-6122.sh`'s `FAIL_QUERIES` does not count that fatal (DC-3 in
`knowledge-base/project/specs/archive/20260924-005225-feat-one-shot-8651-web-host-zot-primary-boot/decision-challenges.md`;
tracked on #6122).
(**Superseded 2026-09-24 (#8036 item 1d):** the soak gained a separate FAIL arm on web
`stage:"pull" level:fatal`, outside `FAIL_QUERIES`, so the alarm and soak parity is unchanged.)

## Amendment 2026-09-24 (#6122) — 5.3b narrowed by operator `DECISION: B3`; 5.5 revoke observed

**Decision (operator, recorded on #6122).** GHCR stays as a **CI-only restore source**. CI keeps
pushing every release to GHCR and reads it back with its own `GITHUB_TOKEN`, not a PAT. ADR-169 is
unchanged: its restore gate (predicates A1/A2, `scripts/registry-restore-from-ghcr.sh`) keeps
reading GHCR, which still meets its independence criterion because GHCR is not prod zot.

**Why this and not the alternatives.** The migration existed because hosts could not pull GHCR
with a credential Soleur can mint (ADR-088's App-token dead end). B3 keeps that outcome: once 5.3b's
remaining parts and #8036 item 1d land, no host holds a GHCR credential or reads a private GHCR
package. Stopping the push would have deleted ADR-169's only restore source (the deadlock posted
to #6122), and every alternative that removes it needs new infrastructure first:

- **A** (a second registry, #6126): several PRs and a second host.
- **B1** (an OCI export in R2): a bucket, a CI step and a re-sourced restore engine, plus the
  no-default-variable credential trap.
- **B2** (a volume snapshot): a snapshot job and a redesigned restore engine, and it weakens
  ADR-169's independence criterion.

A, B1 and B2 also each need the release build re-plumbed, because buildx pushes to GHCR and `crane
copy` fills zot from there.

**What changes in the retirement plan.**

- **5.3b** drops "stop GHCR push". What remains:
  - 5.3b-i: remove the fresh-boot GHCR branches. Waits on the #6122 soak and is sequenced after
    #8651 closes. It overlaps #8036 item 1d, which also owns the dedicated inngest host's GHCR
    login and fallback pull in `cloud-init-inngest.yml` (recorded on #8036). The 5.3a "no reachable
    success arm" ground may also apply to this arm; whether it releases 5.3b-i from the soak is the
    operator's call.
    (**Superseded 2026-09-24:** the operator released it on that ground, and #8036 item 1d did it.
    See "Amendment 2026-09-24 (#8036 item 1d)".)
  - 5.3b-iii: remove the GHCR egress allow. Needs re-scoping first: the cosign verifier and zot's
    own image still pull anonymously from ghcr.io, and a cut would fail verification open
    (`IMAGE_VERIFY_MODE` defaults to `warn`).
- **5.5 is done.** The PAT's owner is the account in `GHCR_READ_USER`. Measured on 2026-09-24,
  that is the operator's own org-admin GitHub account. This **corrects the 2026-07-30
  correction** above, which called the credential a PAT "on a machine account" by quoting the
  `variables.tf` description; that description was never measured. On 2026-09-24 the operator's
  account listed no classic and no fine-grained personal access token, so no PAT minted on it is
  live, and the value in `GHCR_READ_TOKEN` returns 401 (amendment 2026-07-30). The PAT is **not
  rotated**, deliberately: a new PAT written to Doppler would be picked up again by the fresh-boot
  sites that still read `GHCR_READ_TOKEN` until 5.3b-i and #8036 item 1d remove them, and B3
  intends no host to read GHCR. The stale `variables.tf` description goes with those variables in
  5.4. (**Superseded 2026-09-24 (#8036 item 1d):** those fresh-boot sites are removed. The
  `variables.tf` descriptions were corrected in the same change; the variables still go in 5.4.)
- **5.4** and **5.6** are unchanged.

**What this does NOT decide.** Option A (#6126) stays open as a separate availability question.
Clause (g), "production has one registry and no fallback", is still true, and a second registry is
the only option that addresses it. It is not a 5.3b unblocker any more.

**Residual risk accepted with B3.** ADR-169's A1 depends on GHCR never pruning a pinned version,
and on GitHub continuing to let the Actions token read private repo-linked packages. A1 depended on
both before this decision; B3 makes that dependency permanent rather than transitional. GHCR also
remains a supply-chain publish surface, so "off GHCR" means off GHCR for pulls, not for publishing.

That surface is also a **write path into production** through the restore. Several workflows hold
`packages: write` on GHCR, and `scripts/registry-restore-from-ghcr.sh` copies each image and checks
that its signature exists, but does not run `cosign verify`. Hosts verify at pull in
`IMAGE_VERIFY_MODE=warn` by default (`ci-deploy.sh`), so an image altered on GHCR and then restored
would deploy with a warning. B3 keeps GHCR as a restore input for good, which makes the
WARN→ENFORCE flip for cosign verification (#6129) the mitigation this decision depends on. #6129
stays gated behind the soak, as before.

## Amendment 2026-09-24 (#8036 item 1d) — 5.3b-i: no host presents a GHCR credential at boot

*No new ordinal is claimed; this amends ADR-096 in place. Change: #8036 item 1d, this PR (#8708).*

**State at merge: true of the templates, not yet of the hosts.** Merging replaces no host.
`hcloud_server.web` ignores `user_data`, and `hcloud_server.inngest` is outside the per-merge
apply. The claim below is true of the **templates** at merge. It becomes true of the **hosts** once
the post-merge replaces run: `inngest-host-replace` (in an ADR-100 window, then
`cutover-inngest.yml op=resume`), then a `web-host-replace` of web-2. The operator authorized both
on #6122 (comment 5811202876). They have not run as of this amendment. Their run URLs are recorded
on #8036 and #6122 when they complete, not here. web-1 is never replaced by this change. It keeps
its first-boot `user_data` for its lifetime, but it never re-runs cloud-init.

### Decision

- **Deleted, on both fresh-boot templates and in the baked bootstrap script:**
  - `cloud-init.yml` (web): the GHCR credential bake (`/etc/default/soleur-ghcr-read`), the seed
    block's `ghcr_login` and its GHCR pull arm, the `app_ghcr_fallback`/`app_ghcr_served` emits,
    the gated colocated-inngest GHCR fallback, and the three `|| echo '${image_name}'` fallbacks
    to the GHCR ref.
  - `soleur-host-bootstrap.sh`: the whole `STAGE=ghcr_login` subshell. That covers both its GHCR
    login and its zot login, which duplicated the seed block's baked login and read its inputs
    through tokenless Doppler calls (the #6985 class).
  - `cloud-init-inngest.yml`: the GHCR credential bake, the `docker login ghcr.io` item, and the
    GHCR fallback pull after a zot miss.
  - `server.tf`, `inngest-host.tf`: the `ghcr_read_user`/`ghcr_read_token` `templatefile()`
    arguments. No fresh-boot template passes the GHCR credential. (Hosts born earlier keep the
    revoked value until replaced: web-1 for its lifetime, web-2 and the inngest host until the
    Phase 7 replaces.)
- **Ground: no reachable success arm.** This is the ground that authorized 5.3a ("Amendment
  2026-09-23 (#8036 item 1c)"). The GHCR read PAT has been revoked since 2026-07-29, and the minter
  is disabled. The post-#8660 web-2 replace (run 35951886838) recorded `ghcr_login=fail` on a boot
  that zot served (`stage=app_zot`, `fresh_boot_ready`). Deleting an arm that cannot succeed removes
  no capability. The operator released 5.3b-i from the soak on this ground (#6122, comment
  5811202876, 2026-09-24). **This is not a soak pass.**
- **zot is the sole boot-time read path, and a miss is terminal and paged.**
  - Web: the existing `stage=pull` fatal, paged by `web_terminal_boot_fatal`. That rule's trigger
    value moves from 1 to 0 in this change. The seed fatal has its own issue group, and the
    comparison is a strict `>`. So the single dark-boot event of #8651 (2026-09-23, one event in 30
    days) could not page under `value = 1`.
  - Inngest: a new stage, `inngest_pull_fatal`, at level **fatal**. It is emitted on both
    channels (Sentry `soleur-boot-emit` and the Better Stack phone-home), then the pull item exits
    non-zero.
- **Fresh-boot images are digest-pinned (integrity), not verified at boot.** Only a
  `ghcr.io/…@sha256:` ref is rewritten to zot. A tag-only ref is never sent to plain-HTTP zot and
  fails the boot as `cause=unpinned`. The `@sha256` pin is the integrity guarantee on the
  plain-HTTP private link (ledger row "web hosts -> zot registry", exception #6897). Cosign
  signature verification happens on the deploy path, not at fresh boot.

### Signals

- `app_ghcr_fallback` and `app_ghcr_served`: **retired**. No code emits them.
- `inngest_ghcr_fallback`: **renamed `inngest_pull_fatal`** and raised from warning to fatal. There
  is no fallback, so the old name described something that does not exist. The new name shares no
  prefix with `inngest_zot`, because Better Stack greps are substring matches, and a failed boot
  must not count as a zot-served one there.
- `zot-mirror-fallback-rate` is narrowed from 4 conditions to 2: `registry=zot-gate-degraded` and
  `stage=inngest_pull_fatal`. The rule keeps its name so the `alert-reference.json` keys stay
  stable. Its second condition is a terminal boot, not a fallback.
- `web-host-terminal-boot-fatal`: trigger value 1 → 0 (above).

### The soak is re-armed and enrolled

The operator decided on #6122 (comment 5811202876): `START` = **2026-09-24T03:22:41Z**, the merge of
#8660, with a 7-day minimum. The soak is enrolled on #6122 with `earliest=2026-10-01T03:22:41Z`. The
re-arm was chosen **because** the backfilled window could not pass: it holds six fallbacks, each on
a path fixed since. Its `START` is the merge of the last of those fixes. This is a new window, not
the old `START` moved later. The 2026-09-22 FAIL stays the record of the 2026-07-17 window.

The FAIL set is now `{zot-gate-degraded, inngest_pull_fatal}`, and its floor is 2. A separate arm,
outside `FAIL_QUERIES`, FAILs on any web `stage:"pull" level:fatal` in the window. Keeping it
outside keeps the alarm and soak parity. #8651 closes before the soak's earliest date, so this arm
is the gate's web boot-path check. Per `DECISION: B3`, a PASS authorizes 5.6 (once 5.3b-iii and
5.4 are also done) and #6129 (WARN→ENFORCE). Sentry evidence is forgeable with the public DSN, so a
PASS must be corroborated on Better Stack.

### Why the `IREF=ghcr.io/…` literal stays

Each inngest pull site keeps `IREF=ghcr.io/jikig-ai/soleur-inngest-bootstrap:vX.Y.Z@sha256:…`.
It is a **pin carrier**: it is never a `docker pull` or `docker create` argument. Two consumers
depend on it:

- `.github/scripts/bump-inngest-bootstrap-pin.sh` rewrites the pins in both templates atomically,
  and it refuses unless each template holds **exactly 2** well-formed
  `soleur-inngest-bootstrap` refs (the `IREF` and `ZIREF` literals).
- The AC6/AC6b pin-drift guard in `cloud-init-inngest-bootstrap.test.sh` matches
  `soleur-inngest-bootstrap:vX.Y.Z`.

Deleting the literal would break the bump bot and disarm the guard. A GHCR-shaped string that is
never pulled is data, not a leg. The residual-zero census allows `ghcr.io` on a code line only as
this assignment and as the web seed block's `case "$IMAGE_REF" in ghcr.io/*@sha256:*)` rewrite
pattern. **Do not "finish the job" by deleting it.** 5.4 does not touch either template, so it
implies no second inngest replace.

### What this does NOT do

- **CI's GHCR push and read are unchanged** (`DECISION: B3`; ADR-169's restore source). "No host
  presents a GHCR credential at boot" is scoped to host boot code.
- **The anonymous `ghcr.io` pulls and the GHCR egress allow are unchanged.** The cosign verifier
  image (every deploy) and zot's own image still pull anonymously from `ghcr.io`. Both, and the
  egress allow, are 5.3b-iii.
- **`var.ghcr_read_*`, `doppler_secret.ghcr_read_*` and the minter remain until 5.4.** One residual
  follows from that. `GHCR_READ_TOKEN` stays in Doppler `soleur/prd`, and `ci-deploy.sh` downloads
  that config (`doppler secrets download … --config prd`) into the app container's env. The value is
  revoked, so the residual is a dead string. But re-enabling the minter before 5.4 would put a live
  PAT back there. 5.4 closes it.
- **web-1 keeps its first-boot copies, all of the revoked value:** `/etc/default/soleur-ghcr-read`,
  `/var/lib/cloud/instance/user-data.txt`, the Hetzner metadata userdata endpoint, and
  `/root/.docker/config.json` (the root `ghcr.io` auths entry, which `ci-deploy.sh`'s marker reports
  as `root_ghcr_auth=inline`). No running-host channel can remove them without SSH. They go when
  web-1 is next replaced.
- **It does not delete the fresh-boot trail's `app_ghcr_*` stages** (`fresh-host-boot-trail.sh`).
  #8651's probe grades that script's output until #8651 closes, so its format must not move first.
  They are now a tripwire that cannot fire.

### Addendum — 2026-09-28 (#8562): for inngest, a zot miss ends the attempt, not the boot

*A dated note on this amendment; the text above is not edited.* The Decision bullet "Inngest: a
new stage, `inngest_pull_fatal`, at level **fatal** … then the pull item exits non-zero" is
narrowed **in the template** by
[ADR-257](./ADR-257-inngest-host-provisioning-runs-in-a-latched-retrying-unit.md):

- The inngest pull no longer runs in a `runcmd` item. It runs in
  `/usr/local/bin/soleur-inngest-provision`, under `soleur-inngest-provision.service`
  (`Restart=on-failure`, `StartLimitIntervalSec=0`, a `RestartSec=120` delay that backs off to
  15 minutes). A zot miss still emits `inngest_pull_fatal` at fatal on both channels, now with
  `attempt=N`, and still fails; what it ends is the **attempt**. The unit retries until one
  attempt succeeds and writes its latch.
- zot stays the sole boot-time read path, and there is still no GHCR fallback behind the miss.
  The `IREF`/`ZIREF` pin-carrier literals and their count of exactly 2 are unchanged.
- `zot-mirror-fallback-rate` is unchanged. Because every missed attempt is a new event, a host
  that stays dark now pages at the rule's 23-minute throttle instead of once.
- **The live inngest host keeps the old behavior until its next replace.** `hcloud_server.inngest`
  takes the new template only through `inngest-host-replace` plus `op=resume` (ADR-100,
  replace-only delivery). Until then a zot miss on a fresh boot of the current host would still
  end that boot. The web half of this amendment is untouched.

## Amendment 2026-09-27 (#8714) — 5.4: the GHCR token minter and the host-side GHCR credential plumbing are retired

### Decision

Delete what 5.3b-i left behind with no reader:

- `cron-ghcr-token-minter` (the Inngest function, disabled since July behind
  `GHCR_MINTER_DISABLED=true`), its test, its route/manifest/metadata entries, and the
  `ghcr-minter-live-6031` follow-through probe (its tracker closed 2026-07-06; its Sentry monitor
  was already gone).
- `ghcr-minter-doppler-token.tf`: `doppler_service_token.ghcr_minter` (a **read/write** `soleur/prd`
  token) and `doppler_secret.ghcr_minter_doppler_token` (`GHCR_MINTER_DOPPLER_TOKEN`).
- `ghcr-read-credential.tf`: `doppler_secret.ghcr_read_user` / `.ghcr_read_token`
  (`GHCR_READ_USER` / the revoked `GHCR_READ_TOKEN`), and `var.ghcr_read_*`.

The per-merge apply destroys the four Doppler objects through the bare `-target` lines kept in
`apply-web-platform-infra.yml` for that merge (the #9062 precedent), acknowledged with
`[ack-destroy]`. With the keys gone from `soleur/prd`, the next `ci-deploy.sh` download no longer
puts them in the app container env, which closes the residual the 5.3b-i bullet "remain until 5.4"
recorded.

### What this does NOT do

- **It does not remove the four `-target` lines.** They plan the deletes; once applied they plan
  nothing, and #9080 removes them (with the parity describe and the census `INTENDED_DESTROYS`
  entries that pin them).
- **Non-Terraform residue stays (#9080):** `GHCR_MINTER_DISABLED` in Doppler `soleur/prd`, the
  `prd_ghcr` branch config, `prd_terraform`'s own `GHCR_READ_*` entries if they outlive the root
  delete, and the App manifest's `packages: read` grant (a manifest-only removal reads as
  `permission_unexpected_grant` to the drift guard while the live App still has it).
- **`GHCR_MINTER_DISABLED` is load-bearing until no rollback-eligible image carries the minter.**
  Every image built before this change still reads it; a canary rollback, `op=rollback` or a revert
  that brings one back without the flag runs the minter, which pages `GHCR_MINTER_DOPPLER_TOKEN not
  set` every 20 minutes because that token is destroyed here.
- **A revert restores code, not credentials.** Re-adding `var.ghcr_read_*` (no default) after the
  destroy fails every plan of this root if `prd_terraform` no longer carries the values, and
  re-creates a read/write `prd` service token if it does. Roll back app code only.
- **The #6178 soak probe keeps the minter in its population** (`RETIRED_IDS` in
  `scripts/followthroughs/inngest-soak-6178.sh`): its in-window runs are still scanned, and its
  absence from the registry is not read as `registry_drift`.
- **5.3b-iii and 5.6 are unchanged** (the anonymous `ghcr.io` pulls, the egress allow, and this
  ADR's status flip).

## Amendment 2026-09-28 (#8714 step 5.3b-iii, part 1) — the cosign verifier leaves ghcr.io

This supersedes the cosign half of the 2026-09-24 amendment's "The anonymous `ghcr.io` pulls … are
unchanged" bullet. The zot half is part 2 (PR 2b of the same step).

- **What moved.** `ci-deploy.sh` `COSIGN_IMAGE` now names
  `gcr.io/projectsigstore/cosign@sha256:57c0e93a829ae213ab4273b5bd31bc24812043183040882d7cc215a12b5a6870`.
  That is the Sigstore project's own registry, at the **same manifest digest** as the former
  `ghcr.io/sigstore/cosign/cosign` ref. Measured 2026-09-28: an anonymous pull under the exact
  `COSIGN_ANON_CONFIG` (#8036 1a) ran `v3.1.1`, and both refs resolved to one local image ID. The
  digest pin, not the registry, is the trust anchor, so no verification semantics change.
- **Why this is not Alternatives row 6.** Row 6 rejects a managed registry for **our own images**.
  This is a third-party verifier image fetched from its publisher, byte-identical and
  digest-pinned. No Soleur image moves, and no credential is involved.
- **The new dependency, stated plainly.** gcr.io becomes a per-deploy dependency of every web host,
  anonymous and free. It sees the hosts' public IPs (it is Google infrastructure), and it is the
  domain of Google's deprecated Container Registry product. If it stops serving this image, or
  rate-limits it, every deploy logs `IMAGE_VERIFY_FAIL result=cosign_absent`. In `warn` mode that
  deploy proceeds unverified, exactly as a ghcr.io outage did before. The classifier now reads
  docker's measured pull-error shape for that case. The digest repeats twice, so the old
  `tail -c 400` read missed it. The WARN→ENFORCE flip (#6129) inherits this dependency. Before
  flipping, confirm Sigstore still publishes this digest here, or re-source it.
- **C4.** The last `hetzner -> ghcr` edge is deleted and re-targeted as `hetzner -> sigstore` (an
  image-distribution edge; verify stays offline). The zot boot image's `zotRegistry -> projectZot`
  edge is unchanged until part 2.
- **Also shipped here.** The mirror that part 2 consumes: `zot-image-oci-archive.sh` and
  `.github/workflows/zot-image-mirror.yml`. They publish the exact upstream zot blobs as the
  immutable prerelease `zot-image-<version>-<D12>`. No host reads it yet.

## Amendment 2026-09-28 (#8714 step 5.3b-iii, part 2) — the registry host boots zot from a pinned release asset; ghcr.io is denied there

This completes the 2026-09-24 amendment's "The anonymous `ghcr.io` pulls … are unchanged" bullet
for the zot half. The cosign half moved in part 1 (the amendment above).

- **What the host boots.** `cloud-init-registry.yml` no longer runs `'${zot_image}'` from ghcr.io.
  `zot-image-fetch.sh` downloads the prerelease asset `zot-image-<version>-<D12>` /
  `zot-linux-amd64-<version>.oci.tar` that part 1 publishes. It runs from its own runcmd entry under
  `env -i`, because runcmd is one `/bin/sh` script and earlier entries export the Doppler service
  token into it. It then:
  1. refuses unless the tarball's sha256 is `T` (`zot_mirror_asset_sha256_amd64`);
  2. refuses unless the tarball's manifest blob hashes to `D` (the digest in the upstream pin
     `zot_image_amd64`) and names `C` (`zot_config_digest_amd64`) as its config. This makes `C` a
     consequence of `D` on the host itself, not a second free literal;
  3. runs `docker load` (bounded by a timeout) with its stdout sent to stderr;
  4. refuses unless the loaded image ID is `sha256:<C>` (the classic image store) or `sha256:<D>`
     (the containerd store).

  zot runs **by that verified ID**, never by a registry reference. Each outcome records a verdict and
  an exit code, which the heartbeat ships as `zot_image_fetch` / `zot_image_fetch_rc`. The verdict table
  and recovery live in `runbooks/registry-host-replace-dispatch.md` § "zot boot image (#8714)".
  `zot_image_digest` still reports D's first 12 hex, now mapped from the running ID.
- **Why the bytes are upstream's.** The asset carries upstream D's manifest and blobs byte for
  byte, so docker verifies layer content against `C`/`D` on load. `T` is anchored outside the
  commit, twice: on every PR touching this path, the `rehearse` job in `zot-image-mirror.yml` rebuilds
  the archive from upstream D and requires it to equal `T`, then boots the rendered fetch against the
  real asset under the classic store, the containerd store and Ubuntu's own `docker.io`; and the host
  itself refuses a `C` that D's manifest does not name. The trust root is still project-zot at D, as
  before. What is new is GitHub's availability of one asset. Preflight P6 guards it on every route that
  creates a registry host (ADR-169 amendment 2026-09-28), and rule-audit probes it on its cron. A
  published release is immutable, so a deleted one cannot be re-created under its tag; the recovery is
  to revert the pin.
- **The ghcr.io deny.** The first runcmd entry sinkholes `ghcr.io` and
  `pkg-containers.githubusercontent.com` to `0.0.0.0`/`::` in `/etc/hosts`, and in cloud-init's
  hosts template when present. This is a name-resolution deny, not a firewall rule. The heartbeat
  reports `ghcr_blocked` (1 when ghcr.io resolves only to the sinkhole). So `state_status=running`
  together with `ghcr_blocked=1` is a live proof that the host booted and serves without ghcr.io.
- **"The GHCR egress allow" had no object.** #8714 names removing a GHCR egress allow. Measured
  2026-09-28: no hcloud firewall in this root has an `out` rule (5 rules, all `in`), and the
  web-host container egress allowlist (`cron-egress-allowlist*.txt`) names no GHCR host. Host
  egress is open, so there was no allow to remove. The step becomes an enforced, observed deny on
  the one host whose boot needed ghcr.io. Web hosts still resolve ghcr.io. Nothing on them pulls
  from it any more (cosign moved in part 1; app images come from zot), and a web-host deny is a
  tracked follow-up. The C4 edge `zotRegistry -> projectZot` becomes `zotRegistry -> github`
  (the asset fetch) plus `github -> projectZot` (the mirror workflow's build).

  > **Superseded 2026-09-30 (#9169):** the web hosts now deny ghcr.io too (see "Amendment
  > 2026-09-30 (#9169)"). The container-allowlist sentence above is true by NAME only: the CIDR
  > half (`cron-egress-allowlist-cidr.txt`) admits `140.82.112.0/20` and `185.199.108.0/22`,
  > which contain ghcr.io and pkg-containers.githubusercontent.com, so bridge-network containers
  > can reach GHCR (#9275).
  >
  > **Superseded 2026-10-01 (#9275):** the CIDR half is carved: the Packages frontends in
  > `/meta` `.packages` are removed from the generated file, so bridge containers on web-1
  > (after the post-merge apply) and on fresh hosts cannot reach GHCR; a running web-2 keeps the
  > old list until its next replace (#9393). See "Amendment 2026-10-01 (#9275)".
- **amd64 only.** A precondition on `hcloud_server.registry` refuses an arm64 `registry_server_type`,
  because no arm64 asset is mirrored. `zot_image_arm64` stays as the upstream record.
- **Status.** 5.3b-iii is complete at template level once this merges. The live proof is the first
  post-replace `SOLEUR_ZOT_DISK` row with a new `boot_id`, `zot_image_fetch=ok` and
  `ghcr_blocked=1`. The ADR stays **Adopting**; 5.6 flips it.

## Amendment 2026-09-29 (#9097) — the soak's inngest exercise evidence is the dedicated host's boot beacon, not a deploy pull

`zot-soak-6122.sh` arm (b) used to require `MIN_SAMPLE` zot-served deploy pulls per image,
including `registry:"zot" image:"inngest"`. The sole emitter of that event is `ci-deploy.sh
deploy inngest`, sent only by a manual `deploy-inngest-image.yml` dispatch to the co-located web
scheduler — quiesced since the 2026-09-15 dedicated-host cutover. The arm could only ever read 0,
so the soak could never PASS even on a healthy fleet.

Arm (b) is now two-legged: `MIN_SAMPLE` zot-served **web** deploy pulls (unchanged — the rolling
deploy still emits `image:"web"`), AND `>= 1` dedicated-host `stage:"inngest_zot"
host_name:"soleur-inngest"` boot event in the window (the already-fetched `INNGEST_ZOT`
denominator count). The inngest floor is hardcoded at 1 — the dedicated host pulls zot only at
boot, once per host-replace, so a per-image pull count or a `MIN_SAMPLE` floor would recreate the
unreachable arm. Vacuity is unchanged: a zero-evidence window still fails at the
`no-inngest-freshboot-evidence` denominator and again at arm (b), never exits 0, never reads
TRANSIENT.

This changes what evidence arm (b) samples, not what the soak authorizes: a PASS still requires
zero watched events, zero retired-name events, both blocker issues closed-as-completed, and —
before acting on it — the Better Stack corroboration named on the PASS line. 5.6's gate and the
#6129 flip are unaffected.

## Amendment 2026-09-30 (#9169) — the web hosts deny ghcr.io

The registry host's deny (part 2 above) now covers both web hosts, with the same text and the same
`ghcr_blocked` semantics.

- **Three copies, one text.** The registry's runcmd entry (copy R) is copied byte for byte into
  `cloud-init.yml` as runcmd[1], right after the #6090 trap arm (copy A: fresh and replaced
  hosts), and into `server.tf` `local.ghcr_deny_sh` (copy B: the running hosts).
  `web-ghcr-deny.test.sh` asserts all three are identical on both `web_tunnel_connector` render
  arms, and the G1 census admits the deny line only as part of a whole entry equal to it.
- **Delivery route: an in-place Terraform re-provision, not a replace.** web-1 cannot be replaced:
  ADR-148 refuses it by name (§"web-1 is refused by name"), and a `-replace` also destroys first
  on a server type with no guaranteed stock. web-1 gets the deny from
  `terraform_data.zot_consumer_probe_install` (`apply-web-platform-infra.yml`); web-2 from
  `terraform_data.deploy_pipeline_fix_web2` (`apply-deploy-pipeline-fix.yml`). web-2 could be
  replaced under ADR-148, and a replace would add one thing: a live boot proof of copy A. It was
  declined because copy A is proven offline by `web-ghcr-deny.test.sh` and a replace adds a
  destroy-first host cycle; copy A's first live boot is the next web-host replace. Both resources hash the deny and its assertion in `triggers_replace` and
  run them in a separate, last, secret-free `remote-exec` block: a sensitive value in a
  provisioner's config hides its output, and a failed run leaves its script in `/root`. The web-1
  route retires with active-active Phase 5 (ADR-143); copy A is the end state.
- **Apply-time proof.** `local.ghcr_deny_assert_sh` requires both names to resolve, and only to
  `0.0.0.0` / `::`. Otherwise it prints `FATAL: … (#9169). Route back: …` and fails the apply. An
  unresolvable name fails it too.
- **Per-release field, not a heartbeat.** No periodic web heartbeat reaches both running hosts.
  `ci-deploy.sh` is the one host script `apply-deploy-pipeline-fix.yml` delivers to both hosts
  (web-1 through the `deploy_pipeline_fix` webhook push, web-2 through `deploy_pipeline_fix_web2`;
  on web-1 the marker and the deny therefore arrive through different workflows), so it logs
  `GHCR_DENY ghcr_blocked=<1|0|unknown>` after `DEPLOY_SCRIPT_SHA` on every invocation. The
  classifier matches the registry's, probes `ghcr.io` only, and fails open (`timeout 5`). The
  evidence is as old as the last release. `pkg-containers.githubusercontent.com` is proven at
  apply time only.
- **Scope.** Host processes and host-network containers are covered: dockerd pulls, and the cosign
  verifier, which runs `--network host` and so reads the host's `/etc/hosts`. Bridge-network
  containers (the app, agent sandboxes) are NOT covered: they resolve through DNS, and the container
  CIDR allowlist admits GitHub's frontend ranges. The `docker.pkg.github.com` alias is not denied
  either, because adding it means editing `cloud-init-registry.yml`, which forces a registry-host
  replace. Both are #9275. This is an accident guard on name resolution, not an egress control:
  an IP literal, a client that bypasses NSS (DoH, `dig @…`), a `--network host` container created
  before the deny, or a root edit of `/etc/hosts` all get past it. Two narrower gaps are accepted
  as well: the idempotency grep keys on the `0.0.0.0` line only, so a hand-deleted `::` line is not
  restored (changing that means editing copy R); and a `hcloud server rebuild` re-runs the host's
  creation-time `user_data` without re-firing either route. Nothing alerts on a later
  `ghcr_blocked=0`; that regression check is tracked with #9275.

  > **Superseded 2026-10-01 (#9275):** the regression check is not part of #9275 (its issue body
  > has no such item) and it concerns the hosts-file deny, a different layer from the bridge gap.
  > It is #9391. The bridge-layer gap named in the "Scope" sentence above is closed by the
  > carve (see "Amendment 2026-10-01 (#9275)").
- **Loopback.** A connect to `0.0.0.0` or `::` reaches the local host on Linux, just as
  `127.0.0.1` would: HTTPS on :443 fails fast (a connect was refused in 0 ms, measured with `curl`
  on 2026-09-30), while plain HTTP on :80 reaches the web host's own app. No registry client talks
  plain HTTP to ghcr.io, because ghcr.io is not in dockerd's `insecure-registries`. `127.0.0.1` is
  still avoided, because dockerd treats every `127.0.0.0/8` registry as insecure by default and
  would then accept a plain-HTTP answer; `0.0.0.0` is outside that range, and it keeps registry
  parity.
- **Live proof.** Green post-merge runs of both apply workflows, then the first release after them
  logs `GHCR_DENY ghcr_blocked=1` from `soleur-web-platform` and `soleur-web-2` next to
  `IMAGE_VERIFY: ok`. The ADR stays **Adopting**; 5.6 flips it.

## Amendment 2026-09-30 (#6129) — cosign verification is ENFORCE by default

The #6122 zot soak passed. The operator accepted the verdict on 2026-09-30, about 6.5 days into
the 7-day window, and #6122 closed as completed. So the soak-gated fast-follow ships:
`ci-deploy.sh` now defaults to `IMAGE_VERIFY_MODE=enforce`, and `warn` is an explicit override
only. #6129 listed three conditions, all measured on the flip date:

- **Clean verification over the soak.** Better Stack shows 0 `IMAGE_VERIFY_FAIL` rows (including
  `cosign_absent`) against 263 `IMAGE_VERIFY: ok` rows across both web hosts over 7 days.
- **Trusted-root staleness gate green.** `cosign-trusted-root-staleness.test.sh` passes 3/3;
  capture age is 88 days, within the 150-day limit.
- **No manually maintained credential.** The interim GHCR read PAT is revoked (AP-016 lapsed
  2026-07-30, #7071).

Under enforce, any verify failure keeps the old container running and fails the deploy. That
includes `cosign_absent`, where the pinned verifier image can't be pulled from gcr.io. The
§"Amendment 2026-09-24 (#6122)" note that B3's GHCR restore input depends on #6129 is now satisfied
**for the web-platform image**: an app image altered on GHCR and restored is refused, not deployed
with a warning (ADR-169 amendment of the same date). Two paths are not covered, and both are
unchanged by this flip:

- `ci-deploy.sh`'s `inngest)` arm calls `verify_image_signature` zero times. Its identity pattern
  admits only `reusable-release.yml`, and the inngest bootstrap image is signed by
  `build-inngest-bootstrap-image.yml`. The arm refuses to run while the web scheduler is
  quiesced, which is the steady state.
- The dedicated inngest host's boot pins the bootstrap image by digest (integrity) but verifies no
  signature. `cloud-init-inngest.yml` records this state (#6617, #7410).

The fresh-boot path runs no cosign verify either, because there is no old container to fall back
to there. `soleur-host-bootstrap-observability.test.sh` AC1 pins that.

Two more consequences of the flip:

- **Break-glass is a reviewed revert.** No setting on the hosts can downgrade to warn without SSH,
  which is deliberate: a Doppler-settable downgrade would let a Doppler writer switch off the
  control that guards against a tampered registry.
- **Resilience.** `ci-deploy.sh` retries a daemon-side verifier-image pull failure once, the
  transient gcr.io class. An unknown `IMAGE_VERIFY_MODE` value fails closed to enforce.

## Amendment 2026-10-01 (#9275) — bridge containers on web-1 (after the post-merge apply) and fresh hosts can no longer dial GitHub's Packages frontends; a running web-2 keeps the old list until its next replace (#9393)

This closes the two gaps the 2026-09-30 (#9169) amendment left under "Scope", for the bridge layer, on
web-1 after the post-merge apply and on fresh hosts; a running web-2 keeps the old list until its next
replace (#9393).
It supersedes the sentence in the 2026-09-28 part 2 amendment's "Superseded" note that bridge-network
containers can reach GHCR. The evidence below is measured 2026-10-01, either recorded in the plan
(`knowledge-base/project/plans/archive/20261003-215900-2026-10-01-infra-deny-ghcr-from-bridge-containers-plan.md`) or
re-derived when this amendment was written (stated per row). It is a dated measurement, not a
constant: `/meta` rotates, so tests assert structure and the set-difference relation, never the counts.

### Decision

- **The Packages frontends are carved out of the generated container-egress allow list, in the
  generator, on web-1 after the post-merge apply and on fresh hosts (a running web-2 keeps the old
  list until its next replace, #9393).** `gen-github-egress-cidr.sh` still builds the `(.git+.api)` IPv4 union from
  `api.github.com/meta`, then removes every address of the `.packages` list that is not also an exact
  member of `.git`, `.web` or `.api`. Each carved prefix is recorded in the committed
  `cron-egress-allowlist-cidr.txt` as a header line `# Excluded (GitHub Packages frontends): <cidr>`.
  The loader, the nft rule order, the DOCKER-USER jump, the set types and the systemd units are
  unchanged: this is a data change. The by-name allow rule still precedes the CIDR rule, so a host in
  `cron-egress-allowlist.txt` wins by construction. A missing or empty CIDR file fails toward a
  narrower allow list (the loader builds an empty set). A **stale** file does not: it keeps whatever
  the last delivered carve admitted, and staleness is detected by the probe (`file_sha256` and
  `in_allow_cidr` on a loss), not prevented by construction.
- **The carve covers both names with one change.** The same frontend IPs serve `ghcr.io` and
  `docker.pkg.github.com`, so the `docker.pkg.github.com` alias is denied at the bridge layer by the
  same carve. The host-level hosts-file line for that alias is a registry-host byte change and waits
  for the next registry-host replace (#9390). `cloud-init-registry.yml` is not touched by this change.
- **`185.199.108.0/22` is kept** (operator-visible deviation DC-1 in the plan's
  `decision-challenges.md`). See the scoping table.
- **A recurring in-container probe, not a boot-time poweroff, is the control.** The resolver tick
  (`cron-egress-resolve.sh`) runs one probe per name, about every 5 minutes, from inside the app
  container. It reports a connection as `op=ghcr_deny_lost`. A due probe that cannot decide, is skipped by the
  30 s tick-budget gate or finds the container absent is counted per name, and the twelfth consecutive
  one, about an hour, is `op=ghcr_deny_probe_blind`, re-emitted hourly while it lasts. Both ride the existing `sentry_alert.egress_blocked` rule (its
  `op` filter is widened by two values; no new rule, no new monitor). The apply-time assertion in
  `cron-egress-postapply-assert.sh` is the T0 proof: exact `nft get element` per carved address plus
  one live probe, which is three-state: a proven drop (`rc=28` with a zero connect time) passes, a connect
  fails the apply (`ASSERT-FAILED: ghcr-frontend-reachable <ip>`), and anything else is a loud
  `WARNING: ghcr-frontend-inconclusive (rc=<rc>)` with the apply continuing, because the `nft get element`
  checks are the hard gate. A hardening leak must not power off a serving host, so the boot-time
  `cron-egress-enforce-probe.sh` is not extended. The decode table and the repair ladder live in
  `knowledge-base/engineering/operations/runbooks/cron-egress-blocked.md` § "GHCR carve (#9275)".
- **Why a generator carve and not a deny set.** A separate deny set, rule and loader parser would
  buy what a data subtraction buys and add a fail-open-on-bootstrap surface (the loader is
  fail-open by ADR-052). The CTO review replaced it with the carve.

### Scoping — what a bridge container legitimately needs from GitHub address space

| Question | Evidence (2026-10-01) | Conclusion |
|---|---|---|
| Does our code dial GHCR or `*.githubusercontent.com`? | The plan's static census, a `git grep` for the host names `githubusercontent`, `codeload`, `objects.github`, `release-assets`, `pkg.github.com` and `ghcr.io`, over `apps/web-platform` (excluding infra and tests) returned 0 hits; over `plugins/soleur` (excluding tests and `*.md`) one hit, an OIDC issuer string in `provision-doppler.sh`, not a dial. The Dockerfile installs `git`, `curl`, `jq`, `gh` and no `git-lfs`. | No. |
| What does the sandbox list? | `GITHUB_EGRESS_DOMAINS` in `server/agent-runner-sandbox-config.ts` is exactly `github.com` and `api.github.com`; `cron-egress-allowlist.txt` names exactly those two for GitHub. | Bridge containers need those two hosts and the Azure `/32` pool `api.github.com` rotates into (incident 5516336). |
| Can a prefix cut separate GHCR from github.com? | Re-derived: from this runner `github.com` resolved to 140.82.121.3, `api.github.com` to .6, `codeload.github.com` to .9, `ghcr.io` and `docker.pkg.github.com` to .33, all inside `140.82.112.0/20`. | No. The carve has to be per address. |
| Which frontends serve which names? | Re-derived with `curl --resolve`: 140.82.121.33 and .34 answer `ghcr.io` (HTTP 301) and `docker.pkg.github.com` (200) and fail verification for `github.com` (000); 140.82.121.3 answers `github.com` (200) and neither Packages name (000). The plan measured the same split on 140.82.112.34 and 140.82.113.33. A re-check on 2026-10-01 against **all eight `/32` holes** (`140.82.{112,113,114,121}.{33,34}`) returned `000` for `github.com` and for `api.github.com` and `301` for `ghcr.io` on every one. **`192.30.255.164/31` is different:** both of its addresses (.164, .165) returned `000` for all three names, `ghcr.io` included, so it is carved on `/meta`'s word alone (its `.packages` entry), not on a measurement that it serves Packages. At that re-check `ghcr.io` and `docker.pkg.github.com` resolved to .34 (not .33; `github.com` to .4, `api.github.com` to .6, `codeload.github.com` to .10): the answer rotates inside each pool, so none of this is a constant. | An IP-level carve is safe for the eight `/32` holes, where the measurement shows they do not serve `github.com` or `api.github.com`, and one carve covers both Packages names. The `/31` rests on `/meta` alone; the by-name allow set (which pins whatever `github.com` and `api.github.com` resolve to) and the generator's DNS guard are what protect GitHub itself. |
| How many prefixes and addresses are carved? | Re-derived against live `/meta`: 78 allow ranges in; `.packages` minus exact `.git`/`.web`/`.api` members leaves 28 holes, 9 of them inside an allow prefix (`140.82.{112,113,114,121}.{33,34}/32`, eight `/32`, and `192.30.255.164/31`); the carve yields 122 prefixes out. The other 19 holes are Azure `/32`s already outside the allow list. | Nine effective hole prefixes covering ten addresses (8 x `/32` plus one `/31`). github.com, api.github.com, codeload, 140.82.112.3, 192.30.255.112 and 185.199.108.154 stay admitted; the ten carved addresses are denied. |
| Is `185.199.108.0/22` unneeded? | Plan evidence: it also fronts `raw.githubusercontent.com` (185.199.108.154 answered both `pkg-containers.githubusercontent.com` and `raw.githubusercontent.com`, a shared frontend) and Pages; no runtime evidence exists, and `pkg-containers` is a blob CDN that is useless without a ghcr.io token. | Retained. Narrowing needs a runtime census first (DC-1). |

### Residuals (accepted)

- `pkg-containers.githubusercontent.com` (185.199.108-111.154) stays reachable, for the reason in the last
  table row.
- A bridge container can still dial a Packages frontend IP that `/meta` does not list. The probe finds
  DNS-visible drift, and `ghcr_deny_lost.extra.remote_ip` names the address. Carving it needs a
  **generator change in a PR**: there is no extra-hole list or override (holes come only from `/meta`
  `.packages`), so the change adds a reviewed, explicit way for the generator to treat that address as
  a hole, under its existing `github.com` / `api.github.com` DNS guard, with a test.
- **Exact-member exception.** `20.217.135.1/32` is listed in `.packages` and also in `.git` and `.web`,
  so the generator deliberately does not carve it (carving it would cut GitHub). Re-checked
  2026-10-01 with `curl --resolve`: it answers `github.com` and `api.github.com` (400) and not
  `ghcr.io` or `docker.pkg.github.com` (000). It is not denied; it is detect-only through the probe,
  and only if DNS ever points a probed name at it.
- **Sibling Packages names are unprobed.** The probe covers `ghcr.io` and `docker.pkg.github.com`. The
  other Packages names (npm, maven, nuget, rubygems and `containers.pkg.github.com`) share the same
  frontends, so the carve denies them, but nothing probes them.
- **Not every network is governed.** `DOCKER-USER` governs the default bridge. Containers on other
  Docker networks, and `--network host` containers, are outside it. The canary shares `docker0` with the
  app, but the probe checks only the `soleur-web-platform` container. Established flows survive until
  they end: the loader flushes and reloads the set, and a connection already admitted is not cut.
- **By-name allow wins by order** (the plan's Cut List decision). A hostname in
  `cron-egress-allowlist.txt` that resolves into a carved address stays admitted, because the by-name
  rule precedes the CIDR rule. The runtime probe is the only detector, and it sees only what
  `ghcr.io` and `docker.pkg.github.com` answer; `ghcr_deny_lost.extra.in_allow_name` says when the
  by-name set admitted the connection.
- The probe reserves source ports 49100-49199 inside the ephemeral range. A drop from that range to a
  carved frontend on 443 is not counted by `egress_blocked`. The sampler filter is the conjunction of
  that source range, destination port 443, TCP and a destination inside a `# Excluded` prefix, taken
  from the first `SPT`/`DPT`/`DST` token of the line; it never suppresses a line carrying an inner
  `[SRC=` header and counts every line if the filter itself fails. Any other drop stays counted. The
  blind spot is real: about 100 of about 28,000 default ephemeral ports (32768-60999, about 0.35%) of
  legitimate dials to a carved `/32` are hidden from the count, and a compromised container can pick a
  port in that range to hide dials to the carved frontends only. ADR-052's amendment of this date
  records why this is a narrow, explicit exception and not the suppression it rejects.
- **A running web-2 keeps the old allow list and the old resolver, with no probe, until its next
  replace** (DC-3). `terraform_data.cron_egress_firewall` is pinned to web-1 and
  `deploy_pipeline_fix_web2` carries no cron-egress artifact; fresh hosts get the change through the
  baked scripts. Tracked in #9393. Until then GHCR stays reachable from web-2's bridge containers.
- DoH or IP-literal exfiltration to other GitHub-hosted surfaces (any repo, any gist) is the
  pre-existing `github.com` allowance and is out of scope. Host processes and `--network host`
  containers are not governed by DOCKER-USER; their deny is the hosts-file mechanism (#9169).
- The in-container probe runs the container's own `curl`, so it is not a trust anchor against a
  root-compromised container, which can forge a `held` verdict. It detects configuration drift. Its
  output is treated as untrusted by the host script, which caps it before parsing. A non-root process
  can also bind the reserved source ports first, which makes the verdict inconclusive (a
  `ghcr_deny_probe_blind` after about an hour).
- The daily refresh opens a direct-merge PR with no review, so the runtime probe, not CI, is the
  control against a bad regeneration. The generator also dies, rather than writing, when `github.com`
  or `api.github.com` resolves into a carved range (`ghcr-carve-would-cut-github`) and when no
  effective Packages hole remains (`ghcr-carve-no-effective-holes`, also an oversized `.packages`
  list of more than 512 IPv4 entries). Either freezes the refresh and leaves the stale carved file
  serving; the die reaches Sentry as the handler's `reportSilentFallback` event
  (`feature=cron-github-cidr-refresh`, `op=handler-top-level`) and the monitor's error check-in.

### Corrections to the 2026-09-30 (#9169) amendment

- "Nothing alerts on a later `ghcr_blocked=0`; that regression check is tracked with #9275." The
  #9275 issue body contains no such item, and it concerns the hosts-file deny, a different layer from
  the bridge gap. It is its own issue, #9391 (DC-2). The alert this change adds covers the bridge deny.
- The "Scope" bullet's two gaps map as follows: bridge-network containers are covered by the carve and
  the alias is covered at the bridge layer; the host-level alias line is #9390.

### Follow-ups

- #9390: the host-level `docker.pkg.github.com` hosts-file line, at the next registry-host replace.
- #9391: the Better Stack alert on `ghcr_blocked=0`.
- #9392: `op=enforcement_missing` has 297 events since 2026-06-11 (about 2.7 a day on average, about
  15 a day in the week to 2026-10-01, per the issue) and is routed by no Sentry rule. It is
  deliberately not added to the widened filter: it is a different failure (the enforcement self-heal)
  and widening an alert filter for an unexamined recurring event is a separate decision. (It would not
  page daily: the rule emails once per unresolved issue group.)
- #9393: deliver the carved firewall artifacts to a running web-2.
- #8714 keeps tracking the remaining retirement step 5.6.

### Status

5.3b-iii is complete at the bridge layer for web-1 (after the post-merge apply) and fresh hosts when
this merges; a running web-2 keeps the old list until its next replace (#9393), the delivery residual
above. No C4 statement is falsified: `webapp -> github` and `engine -> github` stay true, and no
`webapp -> ghcr` edge exists or is needed. The ADR stays **Adopting**; 5.6 flips it. Live proof is the
green post-merge `apply-web-platform-infra.yml` run, whose post-apply assertion checks every carved
address, followed by 24 hours with neither a `ghcr_deny_lost` nor a `ghcr_deny_probe_blind` event in
Sentry (no loss and no blindness). The apply assertion is the positive control. The
`cron-egress-resolve` check-in proves only that the tick ran, not that the probe decided, so a green
check-in alone is not the proof: probe silence converges to `ghcr_deny_probe_blind`. The apply run is
live proof only if its provisioner ran (`terraform_data.cron_egress_firewall` is keyed on a hash of its
delivered files plus the server id; this PR changes hashed files, so the post-merge push applies it).

> **Superseded 2026-10-02 (#8714):** the ADR is Accepted, and the live proof named above did not run
> (the apply workflow was disabled before the merge). That gate was waived, not met; carve delivery is
> tracked in #9393. The hosts-file deny of ghcr.io on the web hosts has its own evidence: both hosts
> logged `GHCR_DENY ghcr_blocked=1` on 2026-09-30 (rows on #9169).

## Amendment 2026-10-02 (#8714) — 5.6: ADR-096 is Accepted

*No new ordinal is claimed; this amends ADR-096 in place.*

**Decision.** Status flips from Adopting to **Accepted**. #8714 step 5.6's own criteria are met:

- The #6122 soak passed and #6122 closed (2026-09-30).
- 5.3b-i, 5.3b-iii and 5.4 are merged (#8036 item 1d, #9147/#9264, #9071).
- The soak's Sentry evidence was corroborated on Better Stack, as 5.6 required. A query run on
  2026-10-02 (`betterstack-query.sh --since 7d --grep 'inngest_zot'`) returned one host beacon,
  `stage=inngest_zot bootstrap image served by zot ep=10.0.1.30:5000`. Its other matches were this
  issue's and the runbooks' own prose echoed into the log, which carry the marker with a redacted or
  absent `ep=` value.
  The soak's three beacon rows are recorded on #6122. That proves one zot-served bootstrap pull per
  window on the dedicated host. It is availability evidence, not an absence-of-fallback proof, and it is
  not a signature check (see "Provenance" below). The sturdier web-path corroboration is the 263
  `IMAGE_VERIFY: ok` rows against 0 `IMAGE_VERIFY_FAIL` over seven days recorded in the 2026-09-30
  (#6129) amendment. The operator accepted the soak about 6.5 days into its 7-day window (#6122), as
  that amendment records.
- Every host-side GHCR pull is gone. The hosts-file deny covers `ghcr.io` on both web hosts and the
  registry host. It does not cover the `docker.pkg.github.com` alias (#9390), and bridge-container
  egress to GHCR is **not** denied yet (see below).

**5.3b-iii does not wait on #9275.** #9275 was recorded as a residual of #9169 (bridge-network containers
and the `docker.pkg.github.com` alias), not as a line of the 5.3b-iii checklist, whose remaining items were
web-2 cosign (#9151) and the web-host deny (#9169). The bridge carve merged as PR #9385.

**What Accepted does and does not claim.** It records that the migration is complete and zot is the sole pull
path. It does not claim the #9275 carve is live: the post-merge `apply-web-platform-infra.yml` run that the
2026-10-01 amendment names as live proof did not happen, because that workflow was disabled (state
`disabled_manually`, 2026-10-01T21:30Z) before the merge, so the carved allow list and resolver have not
been delivered to web-1. The 24-hour live-proof gate that amendment set is therefore **waived** at
acceptance, not met. Until delivery, the `ghcr_deny_lost` and `ghcr_deny_probe_blind` alerts are silent
on web-1 because the probe does not run there, so silence is not evidence of the deny. That delivery, and
the residuals below, are tracked outside this ADR and do not reopen it:

- #9390: the host-level `docker.pkg.github.com` hosts-file line.
- #9391: the Better Stack alert on `ghcr_blocked=0`.
- #9392: `op=enforcement_missing` is unrouted.
- #9393: delivery of the carved firewall artifacts to hosts that are already running (web-2, and web-1 until
  the apply workflow runs). Its scope was widened to web-1 and to the disabled apply workflow in a comment
  on 2026-10-02.

**Provenance.** Accepted does not mean signature-verified end to end. Cosign ENFORCE covers the web
rolling-deploy path only. The inngest bootstrap and fresh boots are pinned by digest (integrity, not
authenticity); see "Fresh-boot images are digest-pinned (integrity), not verified at boot" earlier in
this ADR.

## Amendment 2026-10-03 (#9393) — how the carved firewall artifacts reach hosts that are already running

The "What Accepted does and does not claim" list above names #9393 as delivery to hosts that are already
running. Decided 2026-10-03, with no new Terraform delivery code:

- **web-2** is delivered by rebirth only (#9372, ADR-263), never by a plain replace: ADR-263's discriminate
  step refuses the live plaintext web-2 volume, and a plain replace would power the host off. A reborn host
  boots from the baked image, whose host scripts carry the carve, so the rebirth is the delivery event. Its
  `image_tag` must be built from a commit that already carries the 2026-10-03 resolver and loader changes
  (`cron-egress-resolve.sh`, `cron-egress-nftables.sh`: baked host scripts whose content hash moves).
  > **Superseded 2026-10-12 (#9372), in part:** the rebirth ran on 2026-10-06 and its workflow is retired; web-2's volume is
  > LUKS-formatted, so the plain-replace refusal described here no longer applies (ADR-263 addendum 2026-10-12).
- **web-1** is delivered by the first run of `apply-web-platform-infra.yml` (the only workflow whose
  `-target` list names `terraform_data.cron_egress_firewall`): that resource hashes the carve file, the resolver
  and the post-apply assertion, so a green run whose SSH apply step actually ran (it can green-skip, #7539) is
  the proof. `apply-deploy-pipeline-fix.yml` does not target it.
- **Re-enabling the apply workflows** is not decided here. It is a production-write authorization with no
  safe subset: it restores push-apply of every merged infra change, and the first apply after the pause
  carries all of them. It is the operator's approval, requested with a recommendation to enable after a
  read-only look at what would be applied.
- This **supersedes** the "until its next replace" wording for web-2 in the 2026-10-01 amendment (above): web-2 is
  never delivered by a plain replace.
- #9393 stays open with two readable close conditions (an apply run after the change whose provisioner
  executed green, and the #9372 rebirth run) and a dated re-evaluation on 2026-10-17. #9390 and #9391 are
  tracked in their issues; read their state there rather than from this list.

## Amendment 2026-10-08 (#9390) — the hosts-file deny names three hosts

The host-process hosts-file deny (the registry's runcmd entry, its byte copies in `cloud-init.yml` and in
`server.tf` `local.ghcr_deny_sh`, and the apply-time assertion `local.ghcr_deny_assert_sh`) now names
`ghcr.io`, `pkg-containers.githubusercontent.com` and `docker.pkg.github.com`, in that order. The mechanism is
unchanged: one `0.0.0.0` line and one `::` line per name, idempotent, written to `/etc/hosts` and to cloud-init's
hosts template. This closes the open item that the 2026-10-01 and 2026-10-02 amendments recorded
as #9390 (the `docker.pkg.github.com` hosts-file line); their statements that the deny covers two
names describe the state before this date and are left as written.

- **Delivery to the registry** is the registry-host replace that follows the merge: the entry is part of
  `user_data`, so the host receives it only at birth. Delivery to the running web hosts is not part of it. The merge carries the two kill-switch lines,
  so the push applies do not re-run `zot_consumer_probe_install` (web-1) and `deploy_pipeline_fix_web2` (web-2);
  the new `local.ghcr_deny_sh` reaches them with the next apply that includes those resources, and a fresh or
  reborn web host gets it from `cloud-init.yml` at birth.
- **What proves it.** `ghcr_blocked` in the registry heartbeat probes `ghcr.io` only, so no per-name telemetry
  exists for the third name. The proof is `zot-image-fetch.test.sh` R10 (the rendered entry executed against a
  re-rooted hosts file) and `web-ghcr-deny.test.sh` (byte parity of all copies on both `web_tunnel_connector`
  arms, and the assertion's per-name behaviour).

## Amendment 2026-10-16 (#7521) — the restart-loop workflow also hosts a standing fill-rate leg

The `soleur-registry-disk-prd` heartbeat stops pinging at 85 percent, which is the incident itself and not a
leading indicator, and the one probe that measured the store's fill rate (`scripts/followthroughs/zot-fill-rate-7341.sh`,
the #7341 follow-through) ran only while that tracker was open: its PASS closed #7341 on 2026-08-14 and nothing
has run it since. `.github/workflows/scheduled-zot-restart-loop.yml` therefore carries four steps after its Sentry
check-in that run that script in place, on that workflow's own trigger (its logic is unchanged apart from a bounded `pcent` parse and a `future_dated_newest_sample` gate, each of which can only turn a crash or a forgery into exit 2) (the poller pattern of the
[#6291 amendment of 2026-07-10](#durable-restart-loop-recurrence-alarm-amendment-2026-07-10-6291), its direct
precedent; the same secrets and issue-filing idiom as the restart-loop alarm). The real cadence is the web hosts'
watchdog dispatch clock (ADR-248): one run per hourly slot, dispatched by whichever web host fires first; collisions
and the cron fallback add extras. A projected breach surfaces as a deduped `action-required` `[ci/zot-fill-rate]`
issue while the store is still well below 85 percent; a PASS closes the breach issue only after 6 hours with no new
FAIL comment. Relates to ADR-248 (the trigger; the workflow is already a dispatch-table row, so its eligibility rule is
met by the existing row and the leg adds none), `ADR-033-inngest-cron-functions-invoke-claude-code-via-child-process-spawn.md`
(its anti-circularity corollary: the verifier runs on a GitHub runner, never on the registry host it watches) and
ADR-218 (see the rejected alternatives below).

- **Independent of the zot exit code and the Sentry status.** The leg follows the private-NIC stream's precedent: its
  verdict is not folded into the checker's exit code, and the Sentry `status:` expression still reads only
  `steps.alarm.*`. Nothing in Sentry covers the fill leg's own liveness (accepted residual).
- **A red run of this workflow can also mean a broken fill probe**, not only a restart loop, and it does not by itself
  mean a store state. The probe classifies by exit code AND a single column-0 header line; any disagreement, an exit
  code outside the contract, or a precondition exit that prints no header is `UNEVALUATED`, the probe step fails
  itself, and a deduped `[ci/zot-fill-rate]` probe-defect issue is filed. The probe pre-writes that same verdict as its
  first action, so a 3-minute step timeout also files it. A JOB-level timeout (8 minutes) or a cancellation files
  nothing, only a red run, because every filing step is gated on `!cancelled()`. The pre-write relies on the runner
  processing `GITHUB_OUTPUT` after the step ends (the `actions/runner` ActionRunner `finally` block, verified from the
  runner source by two review seats and not by a live drill). A fill-leg-only `TRANSIENT` whose cause is outside a
  closed benign set files the same issue unless the zot leg already files the shared fault (alarm exit 2, 3 or 4: the
  Sentry error, the PRODUCER_SILENT issue, the INGEST_DARK issue); the benign causes (a young boot, a reclaim, a stale
  newest sample, too few samples) file nothing. The next PASS or FAIL run closes the probe-defect issue at once; a
  TRANSIENT run leaves it open.
- **FAIL comments are not throttled.** Each FAIL run comments on the open breach issue, so a sustained FAIL comments
  once per run of the cadence above. That is the CTO ruling of 2026-10-16, carried as a row of the plan's Decision
  Record: decline the throttle, because comment volume is the whole cost and the benefit is that the breach close's
  age test keeps meaning "no FAIL for 6 hours".
- **Accepted coupling.** The fill leg shares job `alarm` with `dispatch-inventory` (which `needs: alarm`) and its
  8 minute job timeout. The CTO ruling V1a plus the review ordering kept the leg in the job rather than splitting it:
  the steps sit after the Sentry check-in, the probe has a 3 minute step timeout, and a fill-side hang can delay the
  inventory dispatch but never the check-in nor its status. Reasons against a second job: the job timeout is 8
  minutes, the filing steps have no timeout of their own, a cancelled run is non-covering for the dispatch clock, and
  a new job would queue behind the org runner queue (p90 about 20 minutes, ADR-248).
- **Accepted trades.** (i) The probe-defect issue closes on a single PASS, so a probe that flaps between a defect and
  PASS re-files a new issue number per flap (the breach issue keeps its 6 hour age test). (ii) Suppressing a
  `TRANSIENT` on alarm exit 2 depends on the Sentry monitor being live: exit 2 files no GitHub issue by design, so a
  disabled monitor leaves that `TRANSIENT` unreported. (iii) While the zot leg keeps exiting 3 or 4 (its own
  PRODUCER_SILENT or INGEST_DARK issue is being filed), a fill-only `TRANSIENT` stays quiet. (iv) A job-level timeout files nothing, as above.
- **Alternatives rejected** (CTO ruling, 2026-10-16): moving the script (two of its path references sit under
  `apps/web-platform/infra/**`, which would fire a production apply); folding the slope into
  `zot-restart-loop-alarm.sh` (a 3 hour window cannot hold a 72 hour slope, and it would duplicate the parse); a Better
  Stack logtail alert (ADR-218 Decision 1 keeps this poller pattern as the default for "stateful / newest-scoped
  signals and for signals whose surface must be a digest-visible GitHub issue", and this signal is both; the
  script-side guards, the last-wipe segmentation and `MIN_SPAN_HOURS`, cannot be copied into SQL without forking the
  decode); a new scheduled workflow (the watchdog-dispatch-table, Sentry monitor and parity-test registration for
  nothing the existing workflow lacks).
- **Known seam.** The script returns `TRANSIENT` for the first 24 hours of any new boot, so after a reclaim or a host
  replace this leg is dark for about 25 hours while the store refills from empty; the heartbeat is the only cover
  meanwhile. The breach issue's close therefore lands about 25 hours after the store recovers. Tracked in #10464,
  not hoisted here.
- **What pins it.** `scripts/zot-fill-rate-standing-wiring.test.sh` parses the workflow and executes the probe and
  filing bodies; `scripts/alarm-issue-filing-guard.test.sh` and `watchdog-workflow-idempotence.test.ts` are the
  independent witnesses for the filing steps' conditions and lookup lines.

> **Superseded 2026-12-07 (#10464, #10462, #10463), in part.** Three bullets above no longer describe the leg; the
> text above is kept as the 2026-10-16 record.
>
> - **Known seam: resolved (#10464).** A level FAIL is now checked before the span gate: when both the trailing-12 and
>   the trailing-3 medians are at or over 85 percent, the probe FAILs from the trailing hour alone. On a boot younger
>   than 24 hours, a store whose trailing-12 median is at or over 85 but whose trailing-3 median is under it still
>   reads `TRANSIENT`, and the slope verdict still needs 24 hours. After a reclaim or a host replace, a store back over
>   the line FAILs again once the trailing-12 median crosses it, about half an hour (6 samples) after it did. The
>   heartbeat itself stops pinging at 85 percent first, so the early warning is still the heartbeat's and the
>   slope's; this leg no longer goes blind for the day after. On a boot older than 24 hours the level check after the
>   span gate stays median-only, by ruling, so a just-emptied store FAILs for about 30 minutes (beat 1 at the
>   pre-span check, beats 2 to 6 at the post-span one). The FAIL detail ends `_level_check=pre_span` or
>   `_level_check=post_span`. The close condition is unchanged: below the line the
>   probe reads `TRANSIENT` (young boot) or `PASS` (beats 7 to 11 after an in-boot reclaim on an older boot, where the
>   fit still spans the drop), and the breach issue closes only after the workflow's 6-hour hysteresis.
> - **2026-10-16 parenthetical: superseded.** "unchanged apart from a bounded pcent parse and a future_dated gate" no
>   longer holds: the parse moved into the shared lib (#10463) and the level check moved ahead of the span gate.
> - **Moving the script: superseded (#10462).** The probe is renamed in place to
>   `scripts/followthroughs/zot-fill-rate-probe.sh` (test: `zot-fill-rate-probe.test.sh`, suite id
>   `scripts/zot-fill-rate-probe`) and stays under `scripts/followthroughs/`, where the exec-bit and sweep suites glob
>   it. The two path references under `apps/web-platform/infra/**` are a `.md` and a `.test.sh` that no user_data
>   renders; the push-apply they fire is routine and is expected to plan no diff (checked after merge, AC9). The header token is now `zot-fill-rate:`
>   (was `zot-fill-rate[#7341]:`), changed in the probe and the workflow's header reads in one commit.
> - **What pins it: plus one suite (#10463).** The probe no longer carries a private copy of the trusted-region parse.
>   It sources `zot_samples_json` from `scripts/lib/zot-telemetry-parse.sh`, pinned by
>   `scripts/lib/zot-telemetry-parse.test.sh`. A lib that fails to load or a call that fails exits with no header
>   line, so the workflow files the probe-defect issue rather than a suppressible `TRANSIENT`.

## Amendment 2026-10-28 (#11424) — the ghcr hosts-file deny gains a documented, name-scoped break-glass exception; the datacenter-first doctrine is recorded

*No new ordinal is claimed; this amends ADR-096 in place. Status stays **Accepted** — this is an
extension of the boundary, not a reversal of it.*

**The boundary being excepted.** The hosts-file ghcr deny (#9169, extended to three names by #9390)
is an **accident guard on name resolution**, in its own amendment's words: it sinkholes `ghcr.io`,
`pkg-containers.githubusercontent.com` and `docker.pkg.github.com` to `0.0.0.0`/`::` so that no host
code path can *accidentally* re-traverse the deleted GHCR pull leg. It is not an egress control and
was never claimed as one — an IP literal, a client that bypasses NSS, or a deliberate per-command
resolver override all get past it.

**The sanctioned exception.** `soleur:registry-breakglass-mirror` is the documented, name-scoped
exception to that guard — a manual operator/agent-invoked procedure, not a standing code path, not
a host service and not a credential, that pulls OCI manifests and blobs from GHCR on a private-net
datacenter host during the exact window it exists for (the CF-tunnel bridge down, so
`registry-restore-from-ghcr.sh` cannot run):

- **Name-scoped bypass.** Per-command `curl --resolve <name>:443:<ip>` supplies the real address
  for exactly the names it names, for exactly that process. `/etc/hosts` is not edited, the deny
  stays in force afterward, and there is zero persistent config change. TLS verification stays on:
  `--resolve` changes only the dial address, so SNI, the handshake and certificate verification all
  still target `ghcr.io`, and `-k`/`--insecure` is forbidden on the pull leg.
- **Credential.** GHCR read is an operator-supplied `read:packages` PAT presented at invocation,
  never read from Doppler — the repo's `GHCR_READ_TOKEN` is revoked by design (§5.5, `DECISION: B3`)
  and nothing re-provisions it. No standing credential is created.
- **Integrity.** Every pulled byte is digest-pinned — manifests and blobs are fetched and verified
  at their sha256 — so integrity is anchored at the digest, not at the registry, the same anchor the
  zot pull path already uses.
- **Write leg.** The assembled OCI layout is pushed to zot at `10.0.1.30:5000` with `crane push`
  over the private layer-2 network — the same plain-HTTP transport the standing
  `hetzner -> zotRegistry` pull edge already uses. `crane validate --remote` reads the pushed set
  back and the cosign signature is mirrored (ADR-087); an unverified or missing ref exits non-zero.

**Datacenter-first doctrine.** Recorded as doctrine, learned the expensive way during the 2026-10-28
O2 recovery: **pull where the bandwidth is; never push blobs through a forwarded registry
connection.** Streaming ~1.1–2.4 GB over the operator's residential uplink failed repeatedly
(~250 KiB–1.5 MB/s, HTTP/2 PROTOCOL_ERROR drops, ~1 h+); the datacenter-side fetch on web-1
finished in ~3 minutes. The write direction is the asymmetric one: zot PATCH uploads die mid-stream
over `ssh -L` and registries do not resume upload sessions, so blobs are never uploaded through a
forwarded or residential connection — pull datacenter-side, push over the private net.

**Scope discipline.** This sanctions the manual procedure only. It does not restore a GHCR pull
credential to any host, does not reintroduce a code path, and does not soften the deny's apply-time
assertion. The C4 model records it in the `ghcr` node description, the #8036 deletion comment and
the `hetzner -> zotRegistry` pull edge's description rather than as an edge, because model edges
depict standing relationships and a break-glass procedure is not one (CTO ruling D3, 2026-10-28).
