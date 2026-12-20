---
title: "feat(infra): rehearse immutable web-1 replacement for webhook loopback narrowing"
type: feat
date: 2026-12-19
slug: feat-web1-immutable-replacement
branch: feat-one-shot-14081-web1-immutable-replacement
issue: 14081
refs: [6964, 14409, 14367, 14419]
priority: p1-high
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# Rehearse immutable web-1 replacement for webhook loopback narrowing

## Overview

**Status: DESIGN AND SYNTHESIZED REHEARSAL ONLY; PRODUCTION HOLD.** This plan designs a compliant immutable replacement path for web-1 so the later webhook loopback narrowing can ship without an in-place production edit. It preserves the existing sole-copy LUKS volume and passphrase, private NIC, firewall, DNS, load balancer, tunnel, connector holders, released-image coherence, and host-scoped recovery.

Three vehicles remain separate:

1. **#14419:** the complete worktree-root containment repair rejected from the first override.
2. **This prerequisite PR:** web-1-specific replacement gates, reusable workflow, recovery rehearsals, and documentation. It does not narrow the listener.
3. **The later listener/records PR:** the independent maximum-11-file loopback change, rebased onto the replacement result and preserving the web-1/web-class conditional.

No apply, destroy, replace, release, dispatch, triggering merge, recovery command, or disposable-cloud rehearsal is authorized by this plan. Every production or cloud-mutating command requires a separate exact-command approval after its evidence bundle is green. If the provider semantics or populated-LUKS rehearsal cannot be proven on the exact pins, the sequence stops rather than improvising another one. Synthesized fixtures test gate logic only; they are not evidence of Hetzner behavior.

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Research Insights

### Premise Validation

- #14081, #6964, #14409, #14367, and scoped tooling repair #14419 are OPEN. PR 1 #14307 and PR 2a #14349 are MERGED. Drafts #14408 and #14414 are OPEN. Base is `74482ae721b54d04e3b4f629c430b0e5a0dfd7ae`; rejected tooling head `5dd8c2ca88` was reverted as `e99f77feb71dcc22489c40921b0081fa6bb8dd0a`.
- Collision checks found #14408 and #14397. #14397 is a different jump-holder vehicle touching `tunnel.tf`, jump-holder tests/evidence, `web-hosts-generic.test.sh`, and ADR-327. Avoid duplicating that flip and re-read committed and live holders before any replacement.
- Fresh Hetzner reads: web-1 server `123931471` is `cx33`/`hel1` with `available=false`; web-2 server `181190882` is `cpx22`/`hel1` with `available=true`. Web-1 volume `106443278` is attached to `123931471` with `protection.delete=true`; web-2 volume `107059048` is attached to `181190882` with delete protection false. Stock is only a point-in-time indicator.
- Committed holders are `["web-2", "bastion"]`. Cloudflare and scheduled run `50545222131` report two live, version-ok, PQ-strict connectors. Sentry's 2026-12-19T00:17:09Z event on `soleur-bastion` id `181384015` sends `connector_id=a9366575-0891-4b21-9270-7b3601c914ac`; ADR-327 maps that ID to bastion and `d2f0c18b-c476-4d94-b26b-96d1a536001a` to web-2.
- Field-isolated Better Stack SQL over the true trailing 16-minute window ending `2026-12-19 23:55:11` returned seven rows. Web-2 `10.0.1.11` appears at 23:44:03 and 23:54:05 with counts `[1,1]`; bastion `10.0.1.70` appears at 23:49:04 and 23:54:05 with counts `[2,2]`. The union is complete and counts were not summed. Initial bounded queries missed fractional-boundary rows; the final window includes the latest row at 23:55:10.952949.
- LKG image independently verified: `docker buildx imagetools inspect` returned `sha256:7a92a7e70b2ae7b25b846ba2c058d087ccdef3ede1f4e20eaf7a9161417f2982`. Release run `50364487933` published `0.468.0` with build SHA `1921819ef80589a824c93931f58918fe2ce57fbf`; workflow-run `50365193977` logged deploy verification and peer completion. The only parent delta is `knowledge-base/support/community/2026-12-19-digest.md`. Run `50468646850` is not LKG evidence because release and deploy skipped.
- Community discovery reached 3/3 registries for Go and functional overlap. No exact artifact covers the combined workflow; default is skip all. No artifact was installed.

Full evidence, review history, and source anchors are in `knowledge-base/project/specs/feat-one-shot-14081-web1-immutable-replacement/research-insights.md`; binding rulings are in `decision-challenges.md`.

### Property List

- **P1 — compliant web-1 replacement:** preserve the existing LUKS volume/data, apex DNS, tunnel ingress, placement/attachment dependencies, and web-1-only provisioners.
- **P2 — pre-destroy evidence:** no destroy until fresh exact-type/location stock, exact-SHA image coherence, scoped-plan grading, live connector identity/safety, zero unflushed work, and named rollback evidence are green.
- **P3 — ordered availability and workspace correctness:** one host at a time, web-2 before web-1 only while another live connector holder is proven; never concurrent replacement or zero healthy LB origins. Pause new sessions, drain connections and lease ownership, and prove zero unflushed work before changing weights or shutting down; restoration proves zero web-2-owned sessions/leases before repointing or unpausing.
- **P4 — fresh-boot proof:** exact run IDs plus apply epoch, new numeric server ID, and `boot_id` prove the new instance opened the existing mapper without formatting and with inventory not below baseline; every required provisioner delivery or fresh-boot parity item is proven before serve.
- **P5 — host-scoped recovery:** classify by numeric server IDs plus live volume assignment, mount, and writer state, not hostname or declaration alone; distinguish absent versus tainted state and destroy-landed/create-failed from create-succeeded/verification-failed. Every destructive recovery arm re-enters the applicable Q → F(detach) → R gates and uses a coherent post-prerequisite config-SHA/image-digest pair, never the sole-copy volume or whole-PR revert.
- **P6 — trigger and authorization containment:** enumerate every trigger, suppress in-place applies, explicitly sequence independent releases, and require separate exact-command approval for every production command.
- **P7 — no-SSH observability:** workflow logs, strict boot trails, Vector/Better Stack rows, and per-holder readbacks expose every failure mode without interactive host steps.

### Cut List

- **In-place delivery deviation → P1/P6:** cut; `hr-prod-host-config-change-immutable-redeploy` requires immutable replacement.
- **New manifest collector or same-apply canary → P2/P4/P7:** cut; existing scoped-plan, image-coherence, strict boot-trail, release, connector, and Better Stack evidence is reused. New deploy gates require separate dark-launch validation.
- **Whole-PR git revert → P5:** cut; recovery is host-scoped and compatibility-preserving with exact server/volume identity.
- **New mutex or release framework → P6:** cut; existing skip markers and `web-1-swap` remain, with explicit run sequencing.
- **Admin-dir suffix inference or porcelain-only root selection → tooling correctness:** cut; #14419 owns the validated `LOCAL_ROOT`/`SHARED_ROOT` resolver and `soleur.mainworktree` pin instead.
- **Community artifact installation → all properties:** cut; discovery found no exact overlap and recommended skip all.

### Research Reconciliation — Spec vs. Codebase

| Earlier claim or assumption | Current reality | Plan response |
|---|---|---|
| Refusal names 22 web-1 provisioners | Current non-comment census is 28 web-1 and 10 web-2 dials | Re-derive the census at implementation and exclude all from R; sequence delivery independently |
| Generic `vatt` can require web-1 keyed attachment | `local.plaintext_workspaces_hosts` excludes web-1, so that arm is unsatisfiable | Make the requirement topology-conditional: keyed for cattle, singleton LUKS for web-1 |
| Attachment can simply be removed/recreated | Attachment has `prevent_destroy=true`; volume delete protection does not stop detach | Use only the CTO's Q → F(detach) → R candidate after provider and populated-volume proof; otherwise HOLD |
| Latest green workflow run proves a released LKG image | Run `50468646850` skipped release and deploy; the verified historical LKG also predates this prerequisite's cloud-init/server changes | Retain runs `50364487933`/`50365193977` as historical evidence only; require a new coherent post-prerequisite config-SHA/image-digest pair or byte-compatibility proof before recovery |
| Existing absent/tainted runbook is a recovery implementation | It is diagnostic/new-dispatch doctrine; both web-1 routes are refused and no selector exists; hostname/state-only classification can bypass volume and writer safety | Build and rehearse a numeric-ID/live-assignment/mount/writer recovery state machine whose destructive arms re-enter Q → F(detach) → R |
| Skip markers order apply and release | Dedicated replace and independent release are not covered; mutex only serializes | Enumerate every trigger and explicitly sequence each apply/release with concluded success |
| Two live connectors prove holder identity and zero unflushed work | Count does not map identity or workspace cleanliness | Require Sentry identity, per-holder unions, authenticated jump rehearsal, and fleet-wide zero-unflushed census |
| Caller has room for another inline workflow | Caller is 457,937 bytes, leaving 27,063 to re-arm and 30,063 to ceiling | Add reusable `web1-host-replace.yml` and its workflow test instead of enlarging the caller |

## Stack Skills

- `soleur:typescript-node` — `apps/web-platform/tsconfig.json` and `apps/factory-orchestrator/worker/tsconfig.json` are present. `apps/web-platform/server/inflight-checkpoint.ts` is only a reuse candidate for zero-unflushed evidence; no TypeScript edit is currently planned. Existing project scripts and strict config remain authoritative.
- `soleur:nextjs-react` — detector reported `stack=nextjs`, `app_dirs=apps/web-platform`, `next_bundled_docs=absent`; installed versions are Next `~16.4.6` and React `^19.1.0`. No route, component, Server Function, or Client Component is edited, so no Next.js code is written and no bundled-doc claim is made.
- Go community coverage was checked because `apps/keyward/host/go.mod` exists and no `stack: go` agent matched. Discovery reached 3/3 registries and recommended no installation; the Go module is not part of this diff.

## Problem Statement

PR 2a moved peer clients to verified HTTPS `:9443`, but `webhook.service` still binds `0.0.0.0:9000`. The approved contract phase requires loopback, yet the running-host rule forbids an in-place edit. web-1 cannot use the existing replacement route because its singleton LUKS attachment is hard-bound to the old server, protected by `prevent_destroy`, outside the birth fan-out, and tied to apex DNS, load-balancer origins, tunnel holders, and 28 current provisioner connections.

A naive override or attach-later sequence can detach the sole-copy volume while writers are active, strand the mapper, or leave the fleet without a healthy origin. The design therefore has to prove provider semantics, workspace cleanliness, connector identity, exact image/parent coherence, and recovery before any destroy. The first tooling override was rejected for separate-git-dir ambiguity and recursive-deletion risk; it is reverted and tracked separately in #14419.

## Proposed Solution & Delivery Sequencing

1. **Phase 0 — evidence and design HOLD:** complete the file/dependency census, provider-semantics proof, zero-unflushed census, live holder identity, exact parent/LKG coherence, and synthesized recovery matrix. Current evidence does not satisfy all gates.
2. **Phase 1 — prerequisite implementation without production mutation:** add the web-1-specific gate/target set, reusable workflow, topology-conditional attachment logic, strict boot/identity evidence, recovery selector, documentation, and synthesized tests. No apply or dispatch.
3. **Phase 2 — dark-launch the new LB mode:** ship `replace-web1` non-blocking and observe it passing on at least one real `web-platform-release.yml` push/workflow_run deploy through a report-only observation path; `cf-lb-overlay.yml` is manual-only and is not the observation trigger. This requires its own exact-command approval and must not change weights or DNS during observation.
4. **Phase 3 — disposable provider proof, then web-2 rehearsal:** with separate exact-command approval for each cloud mutation, first run a real disposable Hetzner populated-LUKS rehearsal on the exact Terraform/provider pins with wire capture and mount/format behavior; then replace web-2 first, recapture its host key, reconcile its origin at weight 0, and complete existing serve/soak/runtime-bind and provisioner-parity checks. A synthesized fixture or dissimilar web-2 attachment cannot satisfy the disposable-provider gate. If either cannot complete, web-1 remains HOLD.
5. **Phase 4 — web-1 candidate Q → F(detach) → R:** only after every gate is green and each command is separately approved, execute quiescence, explicit detach with unassigned readback, and replacement with effective no-automount proof. Keep web-2 serving and new web-1 drained until strict evidence passes.
6. **Phase 5 — verification and later listener PR:** prove strict boot/mapper/TLS/peer health and every provisioner delivery/parity item, pause and drain web-2-owned sessions/leases, repoint at weight 0, update apex content only, restore coherent weights only after zero web-2-owned sessions/leases and zero unflushed work are re-proven, then run final release and per-holder readback. Only then rebase the separate listener/records PR onto the result.

## Technical Approach

### Architecture

```mermaid
flowchart LR
  E["Evidence: stock, zero-unflushed, holders, coherent recovery pair"] --> P["Real disposable Hetzner populated-LUKS proof on exact pins"]
  P --> W2["web-2 replacement, serve/soak, and provisioner parity"]
  W2 --> Q["Q: pause sessions, drain connections/leases, zero-unflushed, then weights/off"]
  Q --> F["F: explicit attachment detach + unassigned readback"]
  F --> R["R: web-1 replace + same-volume attachment create"]
  R --> D["Drained new web-1: strict boot, mapper, and provisioner proof"]
  D --> L["Pause/drain web-2 sessions/leases; LB repoint at weight 0 and apex update"]
  L --> V["Re-prove zero web-2 sessions/leases; restore weights and final release"]
  V --> N["Separate listener/records PR"]
  R -. failure .-> H["Keep web-2 serving where safe; new web-1 drained; stale apex is explicit"]
  D -. verification failure .-> H
```

### Evidence and Identity Model

| Surface | Required identity and proof |
|---|---|
| Old web-1 | Server `123931471`, `cx33`/`hel1`; before.id pinned in R; current stock unavailable, so type/cost/HA remains an operator decision |
| Candidate web-2 | Server `181190882`, `cpx22`/`hel1`; current stock available but re-read before use; volume `107059048` untouched |
| Sole-copy volume | `106443278`, attached to old web-1 with delete protection true; same ID reattached to new server, no format, recut, passphrase rotation, or new volume |
| Connectors | Committed `["web-2", "bastion"]`; bastion client `a9366575-0891-4b21-9270-7b3601c914ac`, web-2 client `d2f0c18b-c476-4d94-b26b-96d1a536001a`; fresh census and per-holder trailing-16-minute unions required |
| Historical configuration parent | `74482ae721b54d04e3b4f629c430b0e5a0dfd7ae`, which retains wildcard `0.0.0.0:9000`; it predates this prerequisite and is not by itself a recovery configuration for the new arm |
| Historical LKG image | `ghcr.io/jikig-ai/soleur-web-platform@sha256:7a92a7e70b2ae7b25b846ba2c058d087ccdef3ede1f4e20eaf7a9161417f2982`, version `0.468.0`, build SHA `1921819ef80589a824c93931f58918fe2ce57fbf`; useful evidence for the old parent only, not proof of compatibility with the prerequisite's host-boot changes |
| Required recovery pair | A newly released, exact post-prerequisite config SHA and image digest with run IDs, or a byte-compatibility proof for every changed cloud-init/server/boot input; until one exists, absent/tainted recovery remains HOLD and must not combine the old parent with the new arm |
| New identity | Apply epoch + new numeric server ID + exact host name + strict `boot_id`; predecessor rows and hostname alone are insufficient |

### Files to Edit — Prerequisite Technical Set

1. `apps/web-platform/infra/variables.tf` — wire web-1 primary versus web-class standby profile and holder/type inputs without changing unrelated defaults.
2. `apps/web-platform/infra/server.tf` — web-1-specific server/NIC/attachment/provisioner conditionals and current 28-connection census; no keyed web-1 volume.
3. `apps/web-platform/infra/cloud-init.yml` — conditional existing-mapper boot, web-1 `prd_workspaces_luks` and primary profile, web-class behavior unchanged; preserve readiness invocation until the separate listener PR.
4. `apps/web-platform/infra/workspaces-luks.tf` — Q → F(detach) → R attachment lifecycle and protection handling; volume and all key/header/escrow resources remain unchanged.
5. `apps/web-platform/infra/cloudflare-lb.tf` — dedicated `replace-web1` pool mode and exact old/new origin/weight/health transitions.
6. `.github/workflows/apply-web-platform-infra.yml` — call the reusable web-1 arm and strict evidence gates without exceeding the file-size ceiling.
7. `.github/workflows/cf-lb-overlay.yml` — dark-launch and then enforce the dedicated pool mode with continuity probe.
8. `tests/scripts/lib/web-host-replace-gate.sh` — topology-conditional attachment, exact Q/F/R address/action/attribute allowlists, current provisioner census, and recovery classification.
9. `tests/scripts/lib/web-host-birth-gate.sh` — web-1-specific absent/create arm while generic web-1 birth remains refused.
10. `tests/scripts/lib/cf-lb-overlay-gate.sh` — dedicated mode assertions without weakening existing drain/serve shapes.
11. `tests/scripts/lib/stock-preflight-gate.sh` — exact type/location/placement/attachment evidence and absent/tainted recovery reporting reuse.
12. `knowledge-base/engineering/operations/runbooks/web-host-replace.md` — Q/F/R, web-2-first, strict identity, recovery, and exact-authorization procedure.
13. `knowledge-base/engineering/architecture/decisions/ADR-148-web-host-replacement-is-a-distinct-gated-dispatch.md` — reviewed web-1-specific gate and attachment sequence.
14. `knowledge-base/engineering/architecture/decisions/ADR-119-luks-at-rest-for-the-live-workspaces-volume.md` — sole-copy preservation and mounted readback.
15. `knowledge-base/engineering/architecture/decisions/ADR-263-guest-side-fresh-boot-luks-for-web-hosts.md` — strict generation/server-ID/boot_id evidence and primary profile.
16. `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md` — live identity, zero-unflushed, and holder-order requirements.
17. `knowledge-base/engineering/architecture/decisions/ADR-346-private-network-tls-termination-for-deploy-webhook.md` — replacement-versus-listener sequencing and wildcard-first recovery.
18. `tests/scripts/test-web-host-replace-gate.sh`, `tests/scripts/test-web-host-birth-gate.sh`, `tests/scripts/test-stock-preflight-gate.sh`, `tests/scripts/test-bastion-host-replace-gate.sh`, `tests/scripts/test-jump-holder-gate.sh`, `tests/scripts/test-host-image-coherence-preflight.sh`, `apps/web-platform/infra/resolve-web1-known-good-tag.test.sh`, and `apps/web-platform/infra/fresh-host-boot-trail.test.sh` — extend existing synthesized batteries rather than creating a parallel framework.
19. `plugins/soleur/test/terraform-target-parity.test.ts`, `plugins/soleur/test/workflow-run-deploy-invariants.test.ts`, `plugins/soleur/test/apply-delivery-gap-follower.test.sh`, `plugins/soleur/test/web-host-escrow-preflight-census.test.ts`, and `tests/scripts/test-destroy-guard-counter-web-platform.sh` — target, trigger, ordering, and workflow-level key parity.
20. `knowledge-base/engineering/operations/runbooks/betterstack-log-query.md` — current two-holder verdict and trailing-window union rules; the older exactly-one-non-web-1/no-bastion verdict requires a fresh ruling, not reuse.

No edit is required in `network.tf`, `firewall.tf`, `placement-group.tf`, `dns.tf`, `tunnel.tf`, `workspaces-luks-fresh-boot.tf`, `workspaces-luks-provision.sh`, or `luks-monitor.sh`; their existing dependency and open/profile behavior is reused. New host-key `.pub` files belong to later capture PRs because their values do not yet exist.

### Files to Create

- `.github/workflows/web1-host-replace.yml` — reusable multi-phase Q/F/R and verification arm; required because the caller is 457,937 bytes, leaving 27,063 bytes to re-arm and 30,063 to ceiling.
- `.github/workflows/web1-host-replace.test.sh` or the repository's canonical workflow-test location for the new callee — trigger, phase ordering, allowlist, degradation, and recovery coverage.
- `tests/scripts/test-web1-replacement-recovery.sh` — synthesized absent/tainted, destroy-landed/create-failed, and create-succeeded/verification-failed recovery matrix with outside sentinels.
- `knowledge-base/project/specs/feat-one-shot-14081-web1-immutable-replacement/session-state.md` — run health, evidence, errors, and current HOLD.
- `knowledge-base/project/learnings/workflow-issues/2026-12-19-web1-replacement-planning-recovery.md` — session errors and recovered workarounds, including the rejected override and fractional-window evidence issue.
- `plugins/soleur/test/preflight-discoverability-test.test.ts` — **planning metadata only:** raise `BASELINE_DECLARED_PROBES` from 122 to 123 for this plan's genuine Better Stack credential declaration, with PLACEMENT/TRUTH/NO-SUBSTITUTE comment. This is not part of the later listener/records cap.

### Implementation Phases

#### Phase 0 — Evidence and Design HOLD

- Re-derive every dependency and the current 28/10 provisioner census; pin old server `123931471`, volume `106443278`, web-2 `181190882`/`107059048`, and historical parent `74482ae721`. Label the historical parent/LKG as pre-prerequisite evidence, and require a new coherent post-prerequisite config-SHA/image-digest pair or byte-compatibility proof before any recovery arm uses the new web-1 logic.
- Use read-only source inspection and synthesized fixtures now to specify Q/F/R gate logic. A real disposable Hetzner populated-LUKS rehearsal is a later, separately approved cloud mutation on the exact Terraform/provider pins, never a synthesized substitute: it must capture the wire request and prove effective no-automount, no format, no automatic mount, clean writer stops, sync/unmount/cryptclose, actual guest `off`, explicit F detach and unassigned readback, R same-ID reattach, exact mapper/cipher/keysize/escrow, identical mounted inventory, and attachment completion within the existing 300-second by-id wait. Include failure injection at every apply boundary; if any proof is missing, stop and return to the CTO rather than improvising.
- Verify the existing offline LUKS header backup is current and tied to the expected volume/keyslot generation; a header backup is not a data backup. Require a tested data recovery/restore path commensurate with the sole-copy risk, or an explicit documented risk acceptance before production. Use `/hetzner/v1/metadata/instance-id` for guest identity, never removed `/latest/...` routes, and require action success plus a fresh resource readback after every mutation. Keep saved plans and evidence redacted because plans can contain cleartext secrets. Track Hetzner's `server`→`assignee` deprecation without hand-rolling a new API shape.
- Specify the fleet-wide zero-unflushed census across every generation on both hosts: no dirty status, no `backup-pending-*` or `overlay-pending-*`, no active write lease/session, and clean replication/pre-push checks with no backlog. `/internal/readyz` is only a floor. Prove fail-closed that `/dev/mapper/workspaces` backs every workspace/worktree write path before any writer, deploy, or container starts; an unmounted `/mnt/data` must never fall back to the root disk.
- Re-read live connector identity and committed lock, perform authenticated jump rehearsal, and compute per-holder trailing-16-minute unions. Re-read #14397 and current jump holder. Require no in-flight deletion/export work and clean cross-host erasure reconciler state before destruction and after recovery.
- Rehearse absent/tainted and both failure classes with synthesized numeric-ID, live-assignment, mount, and writer fixtures plus outside sentinels. Every destructive recovery arm must re-enter the applicable Q → F(detach) → R gates; absent-create requires proven unassigned volume, intact delete protection, and no active writers. No production mutation occurs in this phase.

#### Phase 1 — Prerequisite Implementation and Synthesized Tests

- Implement the minimum file set above and new reusable callee/test. Keep the existing caller below its byte ceiling.
- Grade each Q/F/R/verification plan independently by exact address, action, and changed attributes, bound by `ci_key_rotation_gate` + `ci_key_rotation_bound` and `bastion_connector_guard_plan`. Also grade the exact guest, Hetzner-action, Cloudflare, DNS, and host-key command channels and their readbacks; Terraform `resource_changes` alone cannot authorize those mutations. Bind each phase to its configuration SHA, workflow digest, and saved-plan digest, especially F's singleton `removed { lifecycle { destroy = true } }` shape versus R's re-declared attachment. No ungraded apply, command, or saved-plan re-apply.
- Run every existing suite named in Research Insights plus new recovery, plan-attribute, command-channel, trigger, containment, session/lease-drain, and provisioner-parity cases. Report unrun coverage explicitly; synthesized green never satisfies the real disposable-provider gate.

#### Phase 2 — Dark-Launch LB Mode

- Ship `replace-web1` non-blocking and observe it passing on at least one real `web-platform-release.yml` push/workflow_run deploy through a report-only continuity/health observation path before enforcement. `cf-lb-overlay.yml` is manual-only and is not the real-deploy observation trigger. Existing drain/serve behavior remains unchanged, and observation must not change weights or DNS. Weight 0 stops new pool traffic but does not prove existing connections drained; `session_affinity = "none"` means the documented Endpoint drain workflow is not active.
- Require separate exact-command approval for the observation deploy/triggering merge and for any later enforcement change.

#### Phase 3 — Disposable Provider Proof, then Web-2 Rehearsal

- With separate exact-command approval for every cloud mutation, first complete the real disposable Hetzner populated-LUKS rehearsal on the exact pins, including wire capture and failure injection. Then replace web-2 first using the applicable quiescence/drain and recovery gates, recapture its host key, reconcile its origin at weight 0, and complete the existing serve gate chain, runtime-bind proof, per-instance soak, health checks, and per-connection provisioner delivery/fresh-boot parity census. A synthesized fixture or dissimilar web-2 attachment cannot satisfy the disposable-provider gate.
- Web-2 stock is not serve eligibility. Failure leaves web-1 untouched and HOLD intact.

#### Phase 4 — Web-1 Candidate Q → F(detach) → R

- **Q1 — pause and freeze before any weight change:** maintain a continuous fleet write freeze: no apply, release, deploy, merge, or credential rotation; pause new sessions on both hosts (`new_sessions_paused=1`); stop volume-bound Inngest/reconcilers and deploy/webhook writers; prove the refusal gate fired. Require two fresh Better Stack reporter rows at least 90 seconds apart, newest at most two minutes old, both reading `new_sessions_paused=1` and `agent_sessions_live=0`, with continuous pause evidence.
- **Q2 — drain connections and leases before any weight change:** without changing LB weights yet, drain existing customer HTTP requests, open `wss.clients` WebSockets, raw-relay/exec/webhook-peer sessions, and live worktree lease ownership. Because `session-router.ts` proxies to the live lease owner, census sessions and leases by numeric host ID and lease generation, not by edge weight or hostname. Require zero open customer sessions and zero live write-lease holders on both hosts, with fail-closed readbacks; Cloudflare analytics must show no customer traffic to old web-1 throughout the drain window, excluding health checks. Cover the 300-second HTTP request timeout plus 30-second sweep, 905-second keepalive plus sweep, and 1800-second default WebSocket idle timeout. Elapsed time alone never passes.
- **Q3 — prove zero unflushed, then change weights:** complete the fleet-wide zero-unflushed census across every generation on both hosts, including clean writer stops and no `.git/index.lock`, `tmp_pack_*`, `gc.pid`, or Redis temporary-write artifacts; require the fail-closed `lsof` positive control to succeed with zero foreign holders. Only after that proof may the reviewed LB transition set old web-1→0 and web-2→1, with web-2 healthy and no other pool routing to old web-1. Re-prove zero open sessions/leases after the weight readback.
- **Q4 — clean shutdown:** perform final `sync`, unmount, and `cryptsetup close workspaces`, requiring mountpoint/mapper-inactive readbacks. Then obtain a fresh Hetzner read proving server `123931471` is actually `status="off"`; ACPI success and the provider's bounded off-status poll are insufficient because it warns and deletes anyway after retries. The application's SIGTERM path also force-exits after eight seconds, so guest `off` alone does not prove write atomicity.
- **F — explicit detach:** after Q, plan only `hcloud_volume_attachment.workspaces_luks: ["delete"]` using the singleton `removed` block with `lifecycle { destroy = true }`. The current attachment protection is deliberately lifted only in that reviewed F configuration. Server, volume, keys, and everything else remain no-op. Follow with a live readback proving old server `123931471` still exists and is off, volume `106443278` still exists with delete protection intact, and the volume is unassigned (`server=null` on the pinned provider read model and `assignee=null` where the read surface exposes it). **R is blocked until that unassigned readback passes.** Old-server deletion after Q is not the selected design because it hides the unassigned transition inside R.
- **R — replacement after unassigned proof:** leave `shutdown_before_deletion=false`; S is withdrawn. Re-declare the attachment with `prevent_destroy=true` and `automount=false`, and replace the server in the same saved plan. Allowed actions are exactly:
  - `hcloud_server.web["web-1"]`: `["delete","create"]`, `.change.before.id == "123931471"`; new type only after operator type/cost/HA decision and fresh stock read.
  - `hcloud_server_network.web["web-1"]`: `["delete","create"]`, preserving `10.0.1.10` and shared network/subnet.
  - `hcloud_volume_attachment.workspaces_luks`: `["create"]` only, `volume_id == "106443278"`, new server ID, `prevent_destroy=true`, and `automount=false`.
  - `hcloud_firewall_attachment.web`: `["update"]` only, replacing old web-1 ID with new web-1 ID while preserving web-2 `181190882`; grade every host and live before/after binding.
- Placement group `1739811` remains no-op, but new web-1 must join with capacity/spread proof. Web-2 server/NIC/volume/attachment and all key/escrow/tunnel/Better Stack/webhook-TLS objects remain no-op. F's explicit detach is the only detach; R creates the fresh attachment immediately after the new server in the same apply, with no additional detach and no `create_before_destroy`. Attachment must complete within the existing 300-second by-id wait (`workspaces-luks-provision.sh:297-305`); cloud-init poweroffs if the mapper is not mounted (`cloud-init.yml:583-587`). Effective no-automount/no format/no automatic mount must already have been proven by wire-level request capture and the real disposable populated-volume rehearsal on provider v1.63.0; HCL `automount=false` alone is insufficient because `GetOk`/`omitempty` can omit false and Read does not read it back. If that proof is absent, R is rejected on that pin and no new `assignee` API shape is hand-rolled.

#### Phase 5 — Verification, Repoint, and Later Listener PR

- Keep new web-1 drained until strict boot/mapper/TLS/peer evidence and the per-connection provisioner delivery/fresh-boot parity census for all 28 web-1 and 10 web-2 dials pass. Recapture web-2 then web-1 host keys from `ADMIN_IPS`, with exactly one ECDSA-P256 key, SHA256 fingerprint, new server created-at/run ID, and reviewed pin PR before any pinned dial. No TOFU; missing provisioner parity blocks serve and final release.
- For restoration, pause new sessions and drain web-2-owned connections and lease ownership, then prove zero web-2-owned sessions/leases and zero unflushed work. Repoint new web-1 at weight 0, wait for strict boot and Cloudflare health, and update `cloudflare_record.app` content only. Re-prove zero web-2-owned sessions/leases before restoring coherent web-1 weight 1 / web-2 weight 0 or unpausing new sessions; run the continuity probe, final normal release, and fresh per-holder readback. Only then rebase the independent listener/records PR onto the replacement result, preserving web-1/web-class conditionals and the separate maximum-11-file scope.
- **Abort/stale-apex contract:** the apex A record can continue pointing at the destroyed old IP until the Phase 5 content update, so disabling the LB is not a safe fallback and automatic old-IP restoration is forbidden. Before R, record the live apex target and the exact abort evidence path. On failure, preserve the volume, keep web-2 serving where safe and new web-1 drained, explicitly classify any stale-apex outage, and require a new separately approved recovery/repoint command to a healthy target; never claim that LB disable or a whole-PR revert restores service.

### Phase-Scoped Plan Allowlist

| Plan | Allowed addresses and actions | Explicitly excluded |
|---|---|---|
| Q | Q1 pause/freeze and Q2 connection/lease drain with weights unchanged; Q3 zero-unflushed proof followed only then by the reviewed old web-1→0/web-2→1 transition; Q4 clean unmount/cryptclose and actual guest `off` readbacks. Every guest, Hetzner-action, and Cloudflare command is separately allowlisted and digest-bound | Server/volume/key/escrow changes, any apply/release/deploy/merge/credential rotation during the freeze, weight changes before Q1–Q3 pass, weight-0-only as drain proof, or shutdown before zero open sessions/leases and zero unflushed work are proven |
| F | Only `hcloud_volume_attachment.workspaces_luks: ["delete"]` using the singleton `removed` block with `lifecycle { destroy = true }`, followed by old-server-off, volume-exists/protection-intact, and unassigned readbacks | Server/volume/key/header/escrow changes, any other address or command channel, or R before the unassigned readback passes |
| R | Web-1 server delete/create; web-1 NIC delete/create; LUKS attachment create-only with `prevent_destroy=true` and `automount=false`; firewall attachment update; no additional detach | DNS, LB, tunnel, provisioners, web-2 objects, volume/key/escrow changes, `create_before_destroy`, any second apply, ungraded guest/API commands, or `shutdown_before_deletion=true` |
| Verification/repoint | Strict boot/mapper/provisioner evidence; separately allowlisted host-key capture/pin, apex content-only update, and dedicated LB origin/weight transitions after web-2 session/lease drain | Tunnel secret/config/CNAME/Access changes, Better Stack/webhook-TLS key or alert SQL changes, automatic old-IP restoration, serve before provisioner parity, or weight restore/unpause before zero web-2-owned sessions/leases is re-proven |

### Boot, Key, and Profile Contract

- Web-1 renders volume `106443278`, `WORKSPACES_DOPPLER_CONFIG=prd_workspaces_luks`, the existing web-1 token, and `LUKS_MONITOR_PROFILE=primary`. Web-class retains its keyed volume, `prd_workspaces_luks_web`, web-class token, and `standby`.
- Retire `retired-6604` only on the web-1 path. Require `luks_arm=opened`, `device_type=crypto_LUKS`, `mount_source=/dev/mapper/workspaces`, `escrow=ok`, expected cipher/keysize, and workspace inventory not below the pre-destroy baseline. Never accept `formatted` or a passphrase change.
- Stamp apply epoch before destroy, read the new numeric server ID, and run `fresh-host-boot-trail.sh` with `BOOT_TRAIL_STRICT=1`, exact `BOOT_TRAIL_HOST_NAME=soleur-web-platform`, new `BOOT_TRAIL_HOST_ID`, and epoch. Require `fresh_boot_ready` after the anchor and no fatal.
- Join `boot_id` to Better Stack readiness/probe rows and re-read attachment as new-server-ID + `106443278` with delete protection still true. Readiness rows alone lack server ID; missing strict join or inventory baseline means not ready.

### Recovery State Machine

| Observed state | Classification evidence | Permitted next step |
|---|---|---|
| Absent | Fresh Hetzner numeric-ID read proves old server `123931471` and every replacement ID are absent; `.values` is supporting evidence only. Live readback proves volume `106443278` is unassigned (`server=null`/`assignee=null` where exposed), delete protection is intact, and no mount or active writer exists | Only a non-destructive web-1-specific create arm after Q-equivalent no-writer/no-mount proof and F-equivalent unassigned/protection readback; use the required coherent post-prerequisite config/image pair, same volume, and fresh attachment. Generic web-1 birth remains refused; if the volume is assigned, mounted, or writer-active, this is not absent |
| Tainted | Numeric server ID exists and `.values` contains `status=tainted` or create returned an ID before a later failure; live volume assignment, mount, and writer census is captured | No create arm. Any destructive replace re-enters Q, then F when attached, then R with re-pinned old/new numeric IDs and a new saved plan; never bypass quiescence because state is tainted |
| Destroy-landed/create-failed | Apply log + `.values` + fresh numeric-ID/live volume assignment/mount/writer reads classify the actual boundary; declaration, hostname, and stock alone cannot classify | Stop before the next phase; preserve volume and web-2. Require a new Q/F/R applicability assessment, saved plan, and separate exact-command authorization; no saved-plan re-apply |
| Create-succeeded/verification-failed | New numeric host exists but strict boot/mapper/TLS/peer/health/provisioner verification failed; live assignment/mount/writer state is recorded | Keep drained and preserve evidence; diagnose then explicitly choose fix-forward or a new reviewed Q → F(detach) → R sequence; no automatic second destroy |

Failure injection covers Q weight/guest-action boundaries, F detach and unassigned-readback mismatch, R server-delete/create, NIC, attachment timeout/failure, firewall update, create-succeeded/verification-failed, and verification/repoint/DNS/host-key boundaries. Each case stops before the next phase, preserves volume `106443278` and web-2 service where safe, and proves the recovery selector cannot skip Q/F/R. Synthesized fixtures cover selector logic; real failure injection belongs only to the separately approved disposable rehearsal.

Once the old host is destroyed, its ID/IP and prior running state cannot be automatically restored. Only a new host can be created, and only after every gate and separate exact-command authorization. No automatic volume or whole-PR rollback is permitted. Historical parent `74482ae721` retains wildcard `0.0.0.0:9000`, but it and its historical LKG predate this prerequisite and cannot be combined with the new arm without a new coherent post-prerequisite config-SHA/image-digest pair or byte-compatibility proof. Any recovery image containing loopback narrowing first restores `-ip 0.0.0.0` in `webhook.service`, `cloud-init.yml`, and `infra-config-install.sh`, verifies stunnel `:9443 → 127.0.0.1:9000` and the wildcard webhook, and only then considers PR 2a or older revert while retaining alert/state resources.

### Trigger and Authorization Containment

- `[skip-web-platform-apply]` reads tip plus commit messages and only the main apply job; dedicated `web_host_replace` does not inherit it. `[skip-deploy-fix-apply]` reads only the tip and only the main apply job. `web-platform-release.yml` has independent push/workflow_run triggers and no marker reader.
- Enumerate both apply workflows, web-platform release, LB overlay, and host-replace routes. Require concluded success, not merely “not failed.” `web-1-swap` provides mutual exclusion, not apply-before-release ordering.
- Grade each Q/F/R/verification plan independently by exact address/action/changed attributes with old server `123931471`, volume `106443278`, and web-2 `181190882`/`107059048` pinned physically. Bind graded bytes using `ci_key_rotation_gate` + `ci_key_rotation_bound` and `bastion_connector_guard_plan`; no ungraded apply or saved-plan re-apply.
- Grade every non-Terraform mutation channel separately: exact guest writer-stop/census/sync/unmount/cryptclose/shutdown commands, Hetzner shutdown/action calls, Cloudflare pool/DNS calls, and host-key capture/pin commands each need a reviewed argv allowlist, configuration/workflow/saved-plan digest binding, and fresh readback. `resource_changes` cannot authorize these channels; F's `removed` configuration digest and R's re-declared attachment digest must differ and be independently approved.
- Re-read exact type/location stock plus placement capacity and volume attachment/protection immediately before every destroy. `available=true` is not a reservation or rollback proof.
- Show every production or cloud-mutating command verbatim and obtain separate explicit per-command go-ahead, including each apply, replace, release, dispatch, triggering merge, disposable rehearsal, guest/action/API call, and recovery command. Earlier approvals and menu acknowledgements do not carry over.

## Alternative Approaches Considered

| Alternative | Disposition |
|---|---|
| Reviewed removal of attachment `prevent_destroy` only (option A) | Rejected: dependent detach can precede old-server destroy while writers are active. |
| State forget followed by a later attachment apply (option B as written) | Rejected: `destroy=false` is not a detach and a later attach adds an unbounded unattached/cloud-init race. |
| Forget-based Q → F(detach) → R | Rejected and superseded: it lacked an external clean-shutdown gate and an observable unassigned interval. |
| Q → F(detach) → R | Candidate only, gated by quiescence, actual guest off, explicit detach and unassigned readback, effective no-automount proof, connection-drain evidence, zero-unflushed work, split-phase recovery rehearsal, and exact-command approval; otherwise HOLD. |
| `create_before_destroy` on server/attachment | Rejected: same-name, single-attach, and private-IP conflicts. |
| Porcelain-only or admin-dir suffix root inference | Rejected for tooling and for replacement planning; #14419 requires validated `LOCAL_ROOT`/`SHARED_ROOT` and `soleur.mainworktree` pin. |
| In-place listener edit or whole-PR rollback | Rejected by running-host rule and compatibility requirements; use immutable replacement and wildcard-first host-scoped recovery. |
| New manifest, canary, mutex, or release framework | Rejected; existing saved-plan, strict boot, connector, release, and Better Stack mechanisms are sufficient. New LB mode alone requires dark-launch. |
| Community artifact installation | Rejected by discovery: no exact overlap and default skip all. |

## User-Brand Impact

- **Release operators and app users — `app.soleur.ai` releases/hotfixes:** if replacement or LB ordering fails, urgent fixes and normal releases stall. Exposure vector: destroyed old IP, zero healthy origins, or a green workflow label that did not deploy the intended SHA.
- **Workspace users — `/mnt/data` source and generation worktrees:** if the sole-copy volume is detached, formatted, rekeyed, or left unopened, user source and uncommitted work can be lost or written to the wrong disk. Exposure vector: wrong-volume attachment, passphrase rotation, root-disk writes, or missing mounted inventory.
- **Deploy/status users — `deploy.`, `ssh.`, and `registry.`:** if connector identity or jump handling is wrong, all three management routes can go dark or reach the wrong host. Exposure vector: sole live connector removal, stale identity, or an unreviewed holder flip.
- **Private-network control plane — webhook peer fan-out:** if runtime bind or trust boundaries are misstated, deploy hooks can remain exposed on `10.0.1.0/24` or peers can trust an unintended CA/target. Exposure vector: wildcard/alternate listener, compiled-CA directory, non-RFC1918 roster target, or forged health rows. #14409 and #14367 remain open qualifications.
- **Brand and legal posture — public security/PQ claims:** an overbroad “loopback verified,” “pinned-CA only,” or “PQ secure” statement can mislead users about residual risk. Exposure vector: public excerpting without #14409/#14367 and the deferred alert prose. `disclosed_as: "not-publicly-claimed"` remains mandatory.
- **Brand-survival threshold:** `single-user incident`.
- **Threshold decision (challengeable):** one replacement mistake can interrupt releases for every user or destroy the only workspace copy, so this is not a tooling-only `none` tier.
- **CPO sign-off:** required before `soleur:work`; `soleur:engineering:review:user-impact-reviewer` is required at review time. No public security claim or legal-document edit is authorized.

## Observability

```yaml
liveness_signal:
  what: "Strict new-server boot trail joined to Better Stack readiness/probe rows with apply epoch, numeric server ID, boot_id, luks_arm=opened, mapper/cipher/escrow/inventory, and per-holder peer_sessions unions"
  cadence: "Apply epoch before destroy; strict boot read after create; health rows every 5m with trailing 16-minute union; final release and per-holder readback"
  alert_target: "Existing apply/replace/release failure routes, webhook_tls_probe_silent, webhook_tls_peer_absent, and monitor_send_failed"
  configured_in: "apps/web-platform/infra/scripts/fresh-host-boot-trail.sh, soleur-webhook-tls.sh, vector.toml, betterstack-logs-alerts.tf, .github/workflows/web1-host-replace.yml"
error_reporting:
  destination: "L6 GitHub Actions logs/::error:: and saved evidence; L3 Vector journald to Better Stack; L5 Sentry boot trail and bastion-identity events with release/server context"
  fail_loud: "SOLEUR_WORKTREE_ROOT_UNRESOLVED, stock-preflight ABORT, fresh_boot_fatal/timeout, luks_arm != opened, mapper/inventory regression, connector identity unreadable, holder union incomplete, or apply/replace/release failure"
failure_modes:
  - mode: "quiescence, actual-off, explicit-detach, unassigned-readback, or effective no-automount evidence is wrong or missing"
    detection: "L6 pinned-provider source proof and off-production populated-LUKS rehearsal; missing proof is HOLD, not a warning"
    alert_route: "Design gate and exact-command refusal"
  - mode: "destroy starts with dirty work, pending backup/overlay, or active write lease"
    detection: "L6 fleet-wide zero-unflushed census across every generation on both hosts; read failures are unresolved"
    alert_route: "Pre-destroy refusal and action-required record"
  - mode: "saved plan contains an unapproved address, action, attribute, or physical ID"
    detection: "L6 independent Q/F/R plan grading with ci_key_rotation_bound and bastion_connector_guard_plan"
    alert_route: "Plan refusal before apply"
  - mode: "volume is formatted, rekeyed, detached too long, or attached to the wrong server"
    detection: "L3 mapper/mount/inventory rows plus L6 Hetzner volume/attachment readback with same volume ID and delete protection"
    alert_route: "Host remains drained; recovery state machine and action-required record"
  - mode: "new host reports ready using predecessor boot evidence"
    detection: "L6 apply epoch + new numeric server ID + strict boot_id join; L3 readiness/probe rows joined to that identity"
    alert_route: "Strict boot refusal; host does not serve"
  - mode: "connector count is healthy but holder identity or session evidence is stale/missing"
    detection: "L6 Cloudflare census + L5 bastion Sentry client ID + L3 per-holder trailing-16-minute unions; origin_ip is not identity"
    alert_route: "Identity unresolved; replacement HOLD"
  - mode: "LB has zero healthy origins or new web-1 serves before strict proof"
    detection: "L6 dedicated replace-web1 mode transitions and continuity probe; L3 Cloudflare origin health"
    alert_route: "Keep web-2 serving and new web-1 drained"
  - mode: "recovery uses declaration, stock, or a whole-PR revert instead of applied/live state"
    detection: "L6 .values + apply log + live Hetzner classification and new saved-plan authorization"
    alert_route: "Recovery refusal and exact-command hold"
  - mode: "health rows overlap or fractional boundaries hide the latest holder session"
    detection: "L3 field-isolated SQL with exact fractional start/end and per-holder union, never summed counts"
    alert_route: "Evidence inconclusive; closure HOLD"
logs:
  where: "GitHub Actions run logs, strict boot-trail Sentry events, systemd journal through existing Vector to Better Stack, and Hetzner/Cloudflare readbacks"
  retention: "Existing workflow, Sentry, journald, and Better Stack retention; no new manifest artifact store or retention change"
discoverability_test:
  command: "bash scripts/betterstack-query.sh --since 16m --grep SOLEUR_WEBHOOK_TLS_HEALTH --limit 5"
  expected_output: "SOLEUR_WEBHOOK_TLS_HEALTH"
  credentials_required: "Doppler soleur/prd_terraform Better Stack query credentials — no unauthenticated warehouse or public host-health read surface exists, and a source grep is not live evidence"
```

## Encryption Posture

No new persistent store, connection, recipient, or retention surface is introduced. The existing sole-copy volume and all key/header/escrow resources remain in place; no tmpfs store kind or `non_iac_stores` entry is added.

```yaml
at_rest:
  - store: "hcloud_volume.workspaces_luks (106443278)"
    mechanism: "luks"
    pqc_status: "unverified"
    evidence: "ADR-119 and ADR-263 plus live volume/attachment readback; cipher/keysize and mounted inventory must be measured before R"
    defends_against: "seized/RMA'd disk and raw volume snapshots while the mapper is closed"
    does_not_defend: "root/host compromise, leaked passphrase or escrow, an unlocked host, detached/unmounted volume, wrong-server attachment, or forged inventory telemetry"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable: existing mapper/cipher/inventory proof is a pre-R gate, not a current claim"
in_transit:
  - connection: "web host peer deploy-peer and deploy-status to stunnel private-IP :9443, then loopback 127.0.0.1:9000"
    enforced_at: "apps/web-platform/infra/ci-deploy.sh fan_out_to_peers, cat-deploy-state.sh _peer_fetch, webhook-tls.conf.tmpl, webhook.service"
    tls: "TLS 1.3 to each peer's private-IP :9443 terminator, then loopback; classical exception remains tracked by #13778"
    min_tls_version: "1.3"
    cert_verification: "on"
    pqc_kex: "classical-exception"
    pqc_evidence: "stunnel4/Ubuntu 24.04/OpenSSL 3.0 construction; exact forward negotiated group is unmeasured and is not inferred from application runs"
    pqc_exception:
      justification: "Ubuntu 24.04 OpenSSL 3.0 has no ML-KEM group for this private deploy control-plane hop"
      tracking_issue: "#13778"
      reevaluate_when: "stunnel4 links an OpenSSL with X25519MLKEM768 (Ubuntu 26.04 / OpenSSL 3.5+, #13777), or expiry is reached"
      expires_on: "2027-03-06"
    does_not_defend: "compromised host/root or R2 state reader; shared multi-IP-SAN key custody and cross-host impersonation; no per-host revocation; forged N-host telemetry; classical harvest-now-decrypt-later; curl compiled-CA directory and non-RFC1918 roster targets (#14367); exact deployed socket/private-interface evidence (#14409)"
    disclosed_as: "not-publicly-claimed"
```

## Task Design

```yaml
tasks:
  - task: "web1-host-replace"
    trigger: "Manual workflow_dispatch with a reviewed phase input (Q, F(detach), R, or verification) and exact saved-plan digest; no schedule or push trigger"
    services: "Hetzner server/NIC/volume/attachment reads and writes, Terraform R2 state, Cloudflare LB/DNS/tunnel reads and reviewed repoint writes, GitHub Actions logs, Sentry boot trail, Better Stack health rows"
    next: "Nothing automatic. Later verification/repoint and listener PRs require new reviewed dispatches and separate exact-command approvals"
    human_reentry: "Operator can stop after any phase. Resume only with a new saved plan, fresh evidence, and separate exact-command approval; failed verification keeps the host drained"
    dedupe: "Single-use authorization record keyed by parent SHA, phase, old/new server IDs, and saved-plan digest; consumed marker plus phase terminal record prevents semantic double-work beyond concurrency grouping"
    source_dedupe: "not a ticket source"
```

## Guard Contract

### Guard 1 — Phase plan and physical identity allowlist

**Property.** Every Q/F/R/verification plan and every guest/Hetzner-action/Cloudflare/DNS/host-key command contains only the authorized addresses, actions, changed attributes, physical old/new IDs, and readbacks, with no volume/key/escrow/web-2 mutation and no ungraded apply or command.

**Assembly.** Each saved plan flows independently through `web_host_replace_gate`, `ci_key_rotation_gate` + `ci_key_rotation_bound`, `bastion_connector_guard_plan`, and `stock_preflight_gate`, then binds the exact graded bytes before apply. Non-Terraform channels flow through a separate exact-argv/readback allowlist bound to the same configuration SHA, workflow digest, and phase saved-plan digest; F's singleton `removed` shape and R's re-declared attachment are distinct reviewed inputs. Q/F/R and later verification/repoint plans are separate inputs, not one permissive root plan.

**Mutation matrix:**

| Mutation | Expected |
|---|---|
| Add web-2 server/NIC/volume change or any DNS/LB/tunnel/provisioner change to R | RED — out-of-scope address |
| Delete/format/rekey volume `106443278` or substitute another volume ID | RED — sole-copy identity violation |
| Change web-1 before.id from `123931471` or web-2 ID from `181190882` | RED — physical identity mismatch |
| Empty/malformed plan or missing `resource_changes` | RED — fail closed, never vacuous pass |
| Compliant first address followed by a second unauthorized web-1 attribute | RED — every member is graded, not first-only |
| Re-apply a saved plan after a failed/partial apply | RED — fresh plan and authorization required |
| Change weights before Q1 pause/Q2 connection-and-lease drain/Q3 zero-unflushed proof, or treat weight 0 as drained | RED — ordering and workspace-correctness violation |
| Execute an unlisted guest, Hetzner-action, Cloudflare, DNS, or host-key command, or reuse F's digest for R | RED — non-Terraform channel or phase-binding violation |
| Restore weights/unpause with web-2-owned sessions or leases still live | RED — restoration drain violation |

### Guard 2 — Strict boot, mapper, and recovery evidence

**Property.** A new host serves only when apply epoch + new server ID + strict `boot_id` prove the existing mapper opened without format, inventory is not below baseline, and every required provisioner delivery/fresh-boot parity item passes; recovery selects only the arm justified by numeric IDs and live volume/mount/writer state, with destructive arms re-entering Q/F/R.

**Assembly.** Hetzner apply output and new numeric ID flow to `fresh-host-boot-trail.sh` strict mode, then to Better Stack readiness/probe rows, volume/attachment readback, and the 28-web-1/10-web-2 provisioner parity census. Recovery classification flows from `.values` + apply log + fresh numeric-ID/live assignment/mount/writer API reads to the web-1-specific create/Q/F/R/fix-forward selector and a new authorized saved plan; absent-create additionally requires unassigned volume, intact protection, and no active writers, and uses only a coherent post-prerequisite config/image pair.

**Mutation matrix:**

| Mutation | Expected |
|---|---|
| Use predecessor `boot_id`, hostname alone, or missing new numeric server ID | RED / UNRESOLVED — identity not proven |
| Report `formatted`, changed passphrase, wrong volume ID, or inventory below baseline | RED — host remains drained |
| Classify absent from `.configuration`, hostname, or stock alone, or while volume assignment/mount/writer state is unknown | RED — declaration/stock is not applied/live state |
| Use historical parent `74482ae721`/LKG with the new prerequisite arm without a new coherent pair or byte-compatibility proof | RED — recovery configuration/image coherence violation |
| Skip Q/F/R for a tainted or destructive recovery arm, or automatically destroy again after verification failure | RED — explicit quiescence, diagnosis, and new authorization required |
| Missing provisioner delivery/parity evidence or missing/unreadable boot, mapper, or live API evidence | UNRESOLVED — never treated as healthy, absent, or serve-eligible |

### Guard 3 — Pre-destroy workspace and connector gate

**Property.** No destroy occurs until fleet-wide work is zero-unflushed and every committed connector holder is live, identified, and recently serving, with exact stock and authorization evidence.

**Assembly.** Every generation on both hosts flows through dirty/pending/lease/replication census; Cloudflare connections flow through committed lock and Sentry identity elimination; Better Stack rows flow through exact fractional trailing-16-minute per-holder unions; exact type/location/placement/attachment reads and command authorization flow through the final pre-destroy gate.

**Mutation matrix:**

| Mutation | Expected |
|---|---|
| Dirty worktree, `backup-pending-*`, `overlay-pending-*`, active write lease, or replication backlog | RED — zero-unflushed not proven |
| Sole live connector, unreadable/stale bastion ID, or holder missing from union | RED / UNRESOLVED — identity or service not proven |
| Sum overlapping `peer_sessions` counts or omit fractional-boundary latest row | RED — invalid evidence assembly |
| Stock/placement/attachment read is stale or unavailable | RED — point-in-time proof missing |
| Production command lacks its own exact-command approval | RED — no destroy/dispatch |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Then narrow `webhook.service` to `-ip 127.0.0.1` (keeping the `soleur-wait-ready port 9000` readiness gate) and update the firewall deny tests." | Separate later listener/records PR, not this prerequisite | mapped — deliberately sequenced after replacement evidence; no listener edit here |
| 2 | "A web-1 REbirth strands it." | Problem Statement, Q → F(detach) → R candidate, target allowlist, boot/recovery contracts | mapped |
| 3 | "Make the attachment `for_each` over the host that currently owns `/workspaces`, so it moves with a rebirth instead of dangling." | Alternative considered; Q → F(detach) → R keeps singleton identity explicit rather than generalizing the attachment | descoped — justification: singleton sole-copy volume requires explicit same-ID reattachment, not a broad for_each redesign |
| 4 | "Add it to the birth fan-out conditionally — only when `web_host_key == web-1`." | Phase-scoped target set and topology-conditional `vatt` | mapped — only reviewed web-1-specific create/replace arms; generic birth remains refused |
| 5 | "Refuse a web-1 rebirth outright while the attachment is web-1-bound, and route it through an explicit runbook." | Current refusal retained until Q → F(detach) → R proof and reviewed runbook exist | mapped |
| 6 | "Let's plan and replace the server then if it's needed" | Entire phased plan and exact-command authorization checkpoints | mapped — planning authorized; each production command still needs separate approval |
| 7 | Preserve readiness, existing TLS client transport, `DENIED_PORTS = (9000, 9443)`, and `disclosed_as: "not-publicly-claimed"` | Boot contract, later listener PR, Encryption Posture, Non-Goals | mapped |
| 8 | Do not make public security/PQ claims, edit legal documents, change alert SQL, or authorize a second production apply | Non-Goals, Observability, Encryption Posture, authorization gates | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Immutable web-1 replacement and LUKS preservation | "A web-1 REbirth strands it." and "Let's plan and replace the server then if it's needed" | asked |
| Q → F(detach) → R candidate | "Refuse a web-1 rebirth outright while the attachment is web-1-bound, and route it through an explicit runbook." | asked — candidate remains gated by quiescence, actual-off, unassigned-readback, effective no-automount, connection-drain, and populated-volume proof |
| Web-2-first LB failover and strict boot identity | — | inferred — justification: `wg-dark-launch-deploy-gates`, destroy-before-create risk, and the need to keep one healthy origin |
| Zero-unflushed and live identity gates | — | inferred — justification: ADR-327 and the sole-copy data-preservation requirement |
| New reusable workflow and recovery suite | — | inferred — justification: caller byte ceiling and missing absent/tainted plus verification-failed coverage |
| Discoverability baseline 122→123 | — | inferred — justification: this plan adds one genuine credential declaration and G1 recursively counts it |
| #14419 separate tooling repair | — | inferred — justification: CTO rejected the first override and required a separately scoped P1 vehicle |

### Split Assessment

- Subsystems touched: 5 — `apps/web-platform`, `.github`, `tests`, `knowledge-base`, `plugins/soleur`.
- Prerequisite technical files: 20 edited + 3 created, plus planning/research artifacts and targeted test amendments; estimated changed lines: >800 including workflow and adversarial fixtures.
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines — all three are approached or exceeded.
- Recommendation: **split by dependency, not by convenience.** #14419 tooling repair remains independent; this replacement-prerequisite PR lands first; host-key capture PRs follow as values exist; the maximum-11-file listener/records PR rebases last. Do not combine host replacement and loopback narrowing or create a merged prep apply.

## Open Code-Review Overlap

- **#2197 (billing/rate-limiter and Sentry breadcrumbs):** acknowledged. Its optional CI concern is `count`/`for_each` in `apps/web-platform/infra/server.tf` interacting with singleton in-memory throttles. This plan does not change those counts or the billing/rate-limiter files, so the billing work is not folded in. Re-check before any later count change.
- **#13854 (graded apply and workflow-level keys):** directly applicable. The new callee must have exactly one graded apply line, `applyLineViolations` must evaluate every such line, and every host-creating workflow must refuse workflow-level `defaults:` and env keys outside the closed set. `web-host-escrow-preflight-census.test.ts` and `terraform-target-parity.test.ts` are included in the edit/test set, with second-apply and workflow-level-key mutants in TS1.
- **#14397 (jump-holder flip):** acknowledged as a different vehicle, not folded in. Re-read its state and the live jump holder before any replacement because `tunnel.tf` and `web-hosts-generic.test.sh` may conflict semantically as well as textually.

## Acceptance Criteria

### Planning and Evidence

- [ ] **AC0 — Planning-head integrity:** the discoverability baseline is 123 with this plan's PLACEMENT/TRUTH/NO-SUBSTITUTE comment, targeted G1 passes on the exact head, and no production file or command is authorized by the planning diff.
- [ ] **AC1 — Fresh identity and evidence:** old server/volume/web-2 IDs, historical parent SHA/LKG digest, current stock, committed holders, Sentry client ID, and per-holder health unions are re-read and bound to exact timestamps/run IDs. A new coherent post-prerequisite config-SHA/image-digest pair or byte-compatibility proof is required before recovery; empty or stale evidence is unresolved, not healthy.
- [ ] **AC2 — Provider semantics:** a real, separately approved disposable Hetzner populated-LUKS rehearsal on the exact Terraform/provider pins proves continuous write freeze, connection and lease drain before weight changes, clean writer stops and interrupted-write assertions, fail-closed `lsof`, successful sync/unmount/cryptclose, actual guest `off`, explicit F detach and unassigned/protection readback, R same-ID reattach within the 300-second wait, `luks_arm=opened`, exact mapper backing device, expected cipher/keysize and escrow, and identical mounted inventory. Wire-level request capture and disposable-volume behavior must also prove effective no-automount/no format/no automatic mount on provider v1.63.0 despite HCL `automount = false`; synthesized fixtures and web-2's dissimilar attachment cannot satisfy this gate. Failure means Q → F(detach) → R is rejected and no alternative is improvised.
- [ ] **AC3 — Zero unflushed and drained:** fleet-wide census across every generation on both hosts proves no dirty status, pending backup/overlay, active write lease/session, open customer connection, or replication/pre-push backlog before weight changes or shutdown; restoration re-proves zero web-2-owned sessions/leases before repoint/unpause. `/internal/readyz`, elapsed time, and weight 0 alone are insufficient.

### Plan and Replacement

- [ ] **AC4 — Exact plan and command allowlists:** Q, F(detach), R, and verification plans independently pass exact address/action/attribute grading with old server `123931471`, volume `106443278`, and web-2 `181190882`/`107059048` pinned physically. Guest, Hetzner-action, Cloudflare, DNS, and host-key commands independently pass exact argv/readback grading bound to configuration/workflow/saved-plan digests; F and R cannot share a phase digest. Each workflow has exactly one graded apply line, and every host-creating workflow refuses workflow-level `defaults:` and env keys outside the closed set required by #13854. No ungraded apply, command, or saved-plan re-apply occurs.
- [ ] **AC5 — Sole-copy preservation:** volume `106443278`, passphrase, header, and escrow remain unchanged; F's explicit detach and unassigned readback precede R, and R creates the attachment only onto the same volume and new server ID with `prevent_destroy=true` and `automount=false`. No format, recut, rotation, new volume, additional detach in R, or unproven automount behavior occurs.
- [ ] **AC6 — Ordered availability and workspace correctness:** the real disposable-provider proof and web-2 populated-volume replacement, host-key recapture, origin reconciliation, serve/soak/runtime-bind checks, and provisioner parity complete before web-1 changes. Q pauses/drains sessions and leases and proves zero unflushed before weights change; dedicated LB mode is observed non-blocking on a real `web-platform-release.yml` deploy before enforcement, every transition keeps at least one healthy origin, and restoration proves zero web-2-owned sessions/leases before repoint/unpause.
- [ ] **AC7 — Strict new-instance proof:** apply epoch + new numeric server ID + exact host name + strict `boot_id` join proves `fresh_boot_ready`, `luks_arm=opened`, `device_type=crypto_LUKS`, `mount_source=/dev/mapper/workspaces`, `escrow=ok`, expected cipher/keysize, inventory not below baseline, same-volume attachment with delete protection intact, and complete 28-web-1/10-web-2 provisioner delivery/fresh-boot parity before serve.
- [ ] **AC8 — Host-key safety:** web-2 then web-1 keys are recaptured from `ADMIN_IPS` with exactly one ECDSA-P256 key, SHA256 fingerprint, new server created-at/run ID, and reviewed pin PR before any pinned dial. No TOFU or dropped `host_key` occurs.

### Recovery and Closure

- [ ] **AC9 — Recovery state machine:** absent, tainted, destroy-landed/create-failed, and create-succeeded/verification-failed are classified from `.values` + apply log + fresh numeric-ID/live volume-assignment/mount/writer reads. Absent-create requires unassigned volume, intact protection, no active writers, and a coherent post-prerequisite config/image pair; every destructive arm re-enters applicable Q/F/R gates. Failure injection covers every apply/command boundary and stops before the next phase; no automatic second destroy, old-host restoration, volume rollback, or whole-PR revert occurs.
- [ ] **AC10 — Trigger and authorization containment:** every trigger is enumerated, in-place applies are suppressed where applicable, independent releases are explicitly sequenced to concluded success, and every production command has separate exact-command approval. Skip markers and mutexes are not treated as ordering or authorization.
- [ ] **AC11 — Observability and freshness:** strict boot and per-holder trailing-16-minute unions are complete, counts are not summed, fractional boundaries include the latest row, and missing/unreadable evidence remains inconclusive. Exact runtime bind and compiled-CA/roster-target qualifications remain visible in #14409/#14367.
- [ ] **AC12 — Records and qualifications:** ADR-148/119/263/327/346 and `web-host-replace.md`/`betterstack-log-query.md` describe the actual sequence and recovery. The older exactly-one-non-web-1/no-bastion verdict is not reused without a fresh ruling; deferred alert prose is not claimed complete.
- [ ] **AC13 — Verification coverage:** every existing suite named in Research Insights plus new plan-attribute, command-channel, recovery, failure-injection, session/lease-drain, provisioner-parity, trigger, containment, and dark-launch cases passes or is explicitly reported unrun. No mock-green or synthesized claim substitutes for the real disposable-provider proof or required real-deploy observation.
- [ ] **AC14 — Scope separation:** #14419, this prerequisite, host-key capture PRs, and the later maximum-11-file listener/records PR remain separate. The listener PR rebases onto the replacement result and preserves web-1/web-class conditionals; no combined replacement/narrowing apply occurs.
- [ ] **AC15 — Delayed qualified closure:** `Ref #14081` remains open until every required post-replacement AC has fresh green evidence bound to exact merge/apply/replace/release run IDs and every holder. No public security/PQ claim, legal-document edit, alert SQL change, or residual-removed-live claim is made without runtime proof.

### Non-Functional Requirements

- [ ] Caller and new callee remain below workflow byte ceilings; the caller's 27,063-byte re-arm and 30,063-byte ceiling headroom are re-measured after edits.
- [ ] No new persistent store, connection, recipient, retention surface, alert SQL, or public claim is introduced; existing encryption disclosures and `not-publicly-claimed` remain accurate.
- [ ] CPO/user-impact/GDPR review is complete for the `single-user incident` threshold, including sole-copy data and management-route impact.

### Quality Gates

- [ ] Targeted G1, Guard Contract, technical-ruling, frontmatter, workflow YAML, Terraform format/validation, shell syntax/ShellCheck policy, and all targeted existing/new suites pass on the exact head.
- [ ] `soleur:engineering:review:user-impact-reviewer` and required domain reviews complete; all P1 findings are resolved before any production command.
- [ ] Every production command is shown verbatim with its evidence bundle and receives separate explicit approval immediately before execution.

## Domain Review

**Domains relevant:** engineering, operations, legal, product, finance, support, marketing. Sales has no direct pipeline motion; no UI surface is present.

### Engineering (CTO)

**Status:** HOLD — design refinement only; Q → F(detach) → R addendum and 2026-12-20 review recorded
**Assessment:** the forget-based sequence is withdrawn. Q → F(detach) → R remains only a candidate, not an evidence-backed production plan. The latest review requires numeric-ID/live-volume/mount/writer recovery classification with every destructive arm re-entering Q/F/R; session pause and connection/lease drain plus zero-unflushed proof before weight changes; real disposable Hetzner proof on the exact pins; exact non-Terraform command allowlists and phase digests; a coherent post-prerequisite recovery pair; complete provisioner parity; and explicit stale-apex/dark-launch behavior. Current evidence is insufficient for implementation readiness or production.

### Operations (COO)

**Status:** pending domain review
**Assessment:** to be completed with the domain panel.

### Legal (CLO + GDPR Gate)

**Status:** conditional pass for read-only design, implementation, and synthesized rehearsal only; production HOLD
**Assessment:** no legal-document edit or new processor is proposed. Before production, require Art. 32-commensurate tested data recovery/restore or explicit risk acceptance; fail-closed proof that `/dev/mapper/workspaces` backs every write path; host-destruction accountability records without secure-erasure claims; fresh web-2 traffic/owner classification and any required counsel review; evidence redaction/retention review; DSAR/erasure continuity; and final-diff/pre-dispatch compliance review. No public security/PQ claim is authorized and `disclosed_as: "not-publicly-claimed"` remains mandatory.

### Product (CPO)

**Status:** sign-off WITHHELD pending evidence; production HOLD
**Assessment:** `single-user incident` is confirmed as the appropriate threshold, but AC0–AC15 are not green and sole-copy recoverability, SpecFlow/user-impact review, maintenance/communication approach, and required legal/support reviews remain open. Read-only research and synthesized rehearsal may continue; this is not sign-off for `soleur:work` or production. Product/UX tier is NONE because no page, component, or user-facing flow changes; SpecFlow is still required for workflow changes.

### Finance (CFO)

**Status:** pending operator decision
**Assessment:** server type, price, and HA shape are reserved for the operator. `cpx22` is only the measured stock candidate, not an approved selection.

### Support (CCO)

**Status:** pending domain review
**Assessment:** to be completed with the domain panel, focusing on no-SSH runbooks, actionable failure evidence, and operator recovery guidance.

### Marketing (CMO)

**Status:** pending domain review
**Assessment:** to be completed with the domain panel. No launch motion or public security/PQ claim is authorized; qualified wording must retain #14409/#14367 and deferred-alert context.

### Plan Review Panel

**Status:** pending
**Agents invoked:** to be recorded after the panel completes.
**Mechanical findings applied:** to be recorded after the panel completes.
**Taste findings recorded:** to be recorded after the panel completes.
**Operator holds:** real disposable-provider semantics/populated-LUKS rehearsal, zero-unflushed and session/lease census, coherent post-prerequisite recovery pair, data-recovery risk acceptance, maintenance/communication approach, server type/cost/HA, holder changes/#14397 collision, every production or cloud-mutating command, and CPO/user-impact/GDPR review. CPO sign-off is withheld; CLO conditional pass is limited to read-only/design/synthesized work.

## Test Scenarios

### Acceptance Tests (RED phase targets)

- **TS1 (`unit`):** Given an R plan with an extra web-2, DNS, LB, tunnel, or provisioner change, when the phase grader runs, then it refuses before apply; Given empty/malformed `resource_changes`, then it fails closed rather than reporting zero checked as success; Given a second graded apply line or workflow-level `defaults.run.shell`/env key outside the #13854 closed set in the new callee, then the workflow parity suite refuses it.
- **TS2 (`unit`):** Given Q changing weights before Q1 pause/Q2 connection-and-lease drain/Q3 zero-unflushed proof, when the phase grader runs, then it refuses; Given F with anything other than the singleton attachment `["delete"]` using `removed { lifecycle { destroy = true } }` or any server/volume/key change, then it refuses; Given R with attachment delete/update, an additional detach, or `shutdown_before_deletion=true` instead of create-only with `shutdown_before_deletion=false`, then it refuses.
- **TS3 (`unit`):** Given volume deletion/format/passphrase rotation, wrong volume ID, old server ID mismatch, an unlisted guest/Hetzner-action/Cloudflare/DNS/host-key argv, or F/R phase-digest reuse, when identity and command-channel guards run, then each refuses with the intended physical-identity, channel, or phase-binding reason.
- **TS4 (`integration`):** Given a populated synthesized LUKS fixture with sentinel content and inventory hashes, when the synthesized Q → F(detach) → R gate rehearsal runs, then the fixtures exercise clean-writer/refusal assertions, positive-control `lsof`, sync/unmount/cryptclose readback shapes, F unassigned/protection readback, R same-ID reattach, mapper/cipher/escrow/inventory comparisons, and every failure-injection boundary. This proves selector and guard logic only: actual guest `off`, wire-level effective no-automount, no format/no automatic mount, and real provider timing remain UNVERIFIED until the separately approved disposable Hetzner rehearsal passes, and production remains HOLD.

### Regression and Edge-Case Tests

- **TS5 (`integration`):** Given dirty work, pending backup/overlay, active lease, or replication backlog on either host, when the pre-destroy census runs, then it refuses; Given an unreadable census, then it reports UNRESOLVED rather than zero unflushed.
- **TS6 (`integration`):** Given sole live connector, stale/missing bastion ID, holder absent from the trailing union, or summed overlapping counts, when identity/evidence gates run, then they refuse or mark inconclusive; Given fractional-boundary latest rows, then the exact window includes them.
- **TS7 (`integration`):** Given predecessor `boot_id`, missing new server ID, `formatted`, wrong volume, inventory regression, or missing strict rows, when strict boot evidence is graded, then the host does not serve.
- **TS8 (`integration`):** Given absent, tainted, destroy-landed/create-failed, and verification-failed fixtures with numeric IDs and live volume/mount/writer states, when the recovery selector runs, then absent-create requires unassigned volume/intact protection/no writers/coherent post-prerequisite pair and every destructive arm re-enters applicable Q/F/R with a new authorized plan; Given declaration-only, hostname-only, stock-only, assigned-volume, mounted-volume, active-writer, or historical-LKG-only evidence, then it refuses classification. Failure injection at Q/F/R/verification boundaries stops before the next phase and preserves the volume and web-2 where safe.
- **TS9 (`integration`):** Given new LB mode with web-2 unhealthy, zero healthy origins, weights changed before drain/zero-unflushed proof, premature web-1 serve, missing provisioner parity, live web-2-owned sessions/leases during restoration, failed continuity probe, or stale apex after old-IP destruction, when the pool/recovery gates run, then they keep new web-1 drained, refuse serve/restore/unpause, and require an explicitly approved healthy-target recovery rather than claiming LB disable is a safe fallback; existing drain/serve mutants remain red.
- **TS10 (`integration`):** Given every trigger path and a release that starts before required apply evidence, when ordering guards run, then they refuse; Given skip markers without concluded success, then they do not count as delivery or authorization.

### Integration Verification (for `soleur:qa` / postmerge)

- **TS11 (`e2e` — `pyramid-justified: only a real non-blocking web-platform-release.yml deploy can validate the new LB mode before it gates`):** Given the dark-launched `replace-web1` report-only observation path on one real push/workflow_run deploy, when continuity and health probes run without weight or DNS changes, then the mode is observed passing before any enforcement change; no production replace is implied by this scenario alone, and manual `cf-lb-overlay.yml` dispatch is not the observation trigger.
- **TS12 (`e2e` — `pyramid-justified: only real disposable Hetzner and web-2 replacements can prove provider behavior and populated-volume failover`):** Given separate exact-command approval for each cloud mutation and fresh stock/identity/image evidence, when a disposable populated-LUKS rehearsal on the exact pins first proves wire-level effective no-automount/no format/no automatic mount, actual off, F detach/unassigned readback, R reattach, and failure boundaries, then web-2 is replaced with host-key, origin, strict boot, runtime bind, per-instance soak, health, and provisioner-parity checks before web-1 is considered; synthesized fixtures and web-2 alone cannot satisfy the disposable-provider gate.
- **TS13 (`e2e` — `pyramid-justified: only the separately authorized real Q → F(detach) → R execution can verify the production transition after disposable proof`):** Given the disposable-provider proof and every pre-destroy gate green plus separate approval for each command, when Q → F(detach) → R executes, then Q1–Q4 ordering and exact plan/command allowlists hold, F detach and unassigned readback precede R, new attachment is create-only onto `106443278` within the 300-second wait with the already-proven effective no-automount behavior, and strict new-instance plus provisioner evidence passes before repoint; this scenario verifies execution and is not the initial proof of provider semantics.
- **TS14 (`e2e` — `pyramid-justified: only final release and live holder/session/lease readback can prove the replacement end state`):** Given strict new web-1 and provisioner-parity evidence, when web-2-owned sessions/leases are drained, repoint/final release completes, and zero web-2-owned sessions/leases is re-proven before weight restoration/unpause, then apex content, coherent weights, served build SHA, per-holder unions, and final health are green before the separate listener PR begins.

## Success Metrics

- Zero unapproved address/action/attribute/argv changes in every Q/F/R/verification plan and command channel; zero volume format/rekey/new-volume operations; zero production or cloud-mutating commands without separate exact-command approval.
- Zero unflushed work, open customer sessions, or live write-lease holders across every generation on both hosts before weight changes or destroy; zero healthy-origin gaps during LB transitions; zero predecessor identity evidence accepted for a new host; zero web-2-owned sessions/leases before restoration/unpause.
- Both committed holders have fresh identity and trailing-union evidence; no summed overlapping counts and no fractional-boundary omissions.
- Every recovery case selects the justified arm from numeric/live evidence with a coherent post-prerequisite config/image pair and re-enters applicable Q/F/R gates; no whole-PR revert, automatic second destroy, old-IP restoration, or stale-apex safety claim.
- All targeted existing/new suites pass or are explicitly reported unrun; real disposable-provider proof and new LB mode's observed non-blocking real-deploy evidence exist before their respective production gates.

## Dependencies & Prerequisites

- #14419's independent root-containment repair is not a prerequisite for the infrastructure design but must not be conflated with it.
- Q → F(detach) → R depends on continuous quiescence and connection/lease-drain proof before weight changes, actual guest off, explicit detach and unassigned readback, real disposable-Hetzner effective no-automount proof on the exact pins, zero-unflushed work, coherent post-prerequisite recovery configuration/image evidence, provisioner parity, and split-phase failure-injection rehearsal. If any cannot be produced, production remains HOLD and no alternative sequence is improvised.
- Server type/cost/HA, any jump/tunnel-holder change and #14397 collision handling, every irreversible/production/cloud-mutating command (including disposable rehearsal), any third LB endpoint, data-recovery risk acceptance, maintenance/communication approach, and CPO/user-impact/GDPR review are operator-reserved decisions. CPO sign-off is currently withheld; CLO conditional pass covers read-only/design/synthesized work only.
- #14409 exact runtime bind/readiness and #14367 compiled-CA/peer-target qualifications remain open and limit closure claims.
- New host-key `.pub` values do not exist yet and belong to later capture PRs, not this prerequisite.

## Risk Analysis & Mitigation

1. **Sole-copy data loss:** detach/format/rekey/wrong attachment or root-disk fallback can destroy the only workspace copy. Mitigation: same-volume ID, no format/rotation, fail-closed mapper backing proof for every write path, tested data recovery/restore or explicit risk acceptance, strict mapper/inventory proof, and drained host until readback.
2. **Provider semantics mismatch:** Q → F(detach) → R may not behave as assumed, and weight 0 may be mistaken for connection draining. Mitigation: exact-pin real disposable Hetzner populated rehearsal with wire capture, actual-off and unassigned readbacks, effective no-automount/no-format/no-automatic-mount behavior, and fail-closed connection/lease census before any production command; synthesized evidence cannot close this risk.
3. **Destroy-before-create stock, placement, or coherent-image failure:** old host is destroyed and new create/recovery fails. Mitigation: immediate exact type/location/placement/attachment reads, a new coherent post-prerequisite config-SHA/image-digest pair or byte-compatibility proof, numeric/live absent/tainted recovery, and new authorized plan.
4. **Active writers, sessions, leases, or unflushed work:** replacement destroys uncommitted work or routes a session to the wrong lease owner. Mitigation: pause new sessions, drain connections and lease ownership, prove fleet-wide zero-unflushed before weights change, use numeric host/lease-generation census, and re-prove zero web-2-owned sessions/leases before restoration/unpause.
5. **Connector or jump-holder mistake:** management routes go dark or reach the wrong host. Mitigation: fresh Sentry identity, live census, per-holder unions, #14397 re-read, and authenticated dial rehearsal.
6. **LB or stale-apex outage:** origin repoint leaves zero healthy origins, or apex still targets the destroyed old IP. Mitigation: web-2 first, dedicated mode, weight-0 repoint, health wait, continuity probe, dark-launch observation, explicit stale-apex classification, and separately approved healthy-target recovery; LB disable is not a fallback.
7. **False identity/readiness or provisioner evidence:** predecessor rows, hostname, or missing delivery parity make a new host appear ready. Mitigation: apply epoch + new numeric ID + strict `boot_id` join, inventory baseline, and complete 28/10 provisioner delivery/fresh-boot parity census before serve.
8. **Trigger/release/command-channel race:** independent workflows or ungraded guest/API commands apply or release out of order. Mitigation: enumerate every trigger and mutation channel, bind exact argv/plans to phase digests, explicitly sequence concluded success, and require per-command approval.
9. **Evidence freshness/window errors:** overlapping or fractional-boundary rows hide or double-count sessions. Mitigation: exact fractional window and per-holder union, never sums; inconclusive remains HOLD.
10. **Scope creep:** tooling fix, host replacement, and listener narrowing become one risky apply. Mitigation: separate #14419, prerequisite, host-key capture, and listener/records vehicles with dependency-ordered merges.

## Resource Requirements

- Engineering: Terraform/workflow and shell test implementation, provider-source verification, populated-LUKS rehearsal, and plan review.
- Infrastructure: exact-type/location stock and placement capacity for web-2 first and the operator-selected web-1 type; no new vendor or third LB endpoint is proposed.
- Evidence: read-only Hetzner/Cloudflare/Sentry/Better Stack/GitHub Actions channels and an `ADMIN_IPS` vantage for host-key capture.
- Time: web-2 replacement and soak plus strict web-1 boot/verification are explicit delays, not a same-day failover shortcut. No maintenance window is authorized by this plan.

## Future Considerations

- Reuse the verified phase/evidence pattern for later cattle hosts only after a separate roster review; web-1's singleton LUKS and holder topology must not be generalized silently.
- Re-evaluate server type/cost/HA and placement spread after measured replacement evidence, without treating `available=true` as a reservation.
- Keep #14409 runtime bind/readiness and #14367 compiled-CA/peer-target work independent; any new probe or gate requires its own dark-launch evidence.
- Revisit the older Better Stack holder verdict only with a fresh ruling for the current two-holder topology.

## Documentation Plan

- Amend ADR-148/119/263/327/346 with the reviewed sequence, preservation, identity, holder, and rollback constraints; do not record Q → F(detach) → R as proven before its gates pass.
- Update `web-host-replace.md` with Q/F/R, web-2-first, strict identity, recovery, and exact-authorization steps; update `betterstack-log-query.md` with current holder union rules and the need for a fresh verdict ruling.
- Record evidence and errors in `research-insights.md`, `decision-challenges.md`, `session-state.md`, and the workflow-issues learning file. Archive planning artifacts only at ship time, not before review.

## References & Research

### Internal References

- Issues: #14081, #6964, #14409, #14367, #14419; related jump-holder vehicle #14397 and cleanup prior art #13943.
- Research log: `knowledge-base/project/specs/feat-one-shot-14081-web1-immutable-replacement/research-insights.md`.
- Rulings: `knowledge-base/project/specs/feat-one-shot-14081-web1-immutable-replacement/decision-challenges.md`.
- Architecture: ADR-148, ADR-119, ADR-263, ADR-327, ADR-346, ADR-068, ADR-099, ADR-173.
- Runbooks: `knowledge-base/engineering/operations/runbooks/web-host-replace.md`, `betterstack-log-query.md`, `bastion-host.md`.

### External References

- Terraform `removed` blocks and `prevent_destroy`: [Terraform resource syntax](https://developer.hashicorp.com/terraform/language/resources/syntax) and [lifecycle meta-arguments](https://developer.hashicorp.com/terraform/language/meta-arguments/lifecycle).
- Hetzner Cloud API and hcloud-go server/volume attachment implementations: [Hetzner Cloud API](https://docs.hetzner.cloud/) and [hcloud-go](https://github.com/hetznercloud/hcloud-go).
- Cloudflare Load Balancing: [Cloudflare Load Balancing documentation](https://developers.cloudflare.com/load-balancing/).
- Better Stack ClickHouse SQL access: [Better Stack logs documentation](https://betterstack.com/docs/logs/).

### Related Work

- PR 1 #14307 and PR 2a #14349 — terminator staging and peer client TLS cutover.
- Sibling PR 2b planning #14408 — independent listener/records scope and delayed-closure policy.
- #14419 — separately scoped worktree-root containment repair.
- Runs `50116132731`, `50339713894`, `50364487933`, `50365193977`, and `50545222131` — forward terminator, authenticated application, LKG release/deploy, and current connector census evidence respectively.
