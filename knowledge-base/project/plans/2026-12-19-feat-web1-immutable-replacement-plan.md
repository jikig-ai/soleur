---
title: "feat(infra): plan immutable web-1 replacement prerequisite for webhook loopback narrowing"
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

# Plan immutable web-1 replacement prerequisite for webhook loopback narrowing

## Overview

**Updated 2026-12-20 — controlling correction; PRODUCTION AND IMPLEMENTATION HOLD.** This amendment replaces the earlier direct-command, persistent-dedupe, generic-birth, parallel-recovery-suite, and web-2-first wording. The operator selected the singleton Q → F(detach) → R candidate and descoped the original attachment `for_each` and generic conditional-birth requests. That scope choice is not production authorization.

This plan designs a compliant immutable web-1 replacement prerequisite so a later, independent listener/records change can narrow the webhook without an in-place production edit. It preserves `soleur-wait-ready port 9000 webhook_bound || exit 1`, `DENIED_PORTS = (9000, 9443)`, the existing TLS client transport, the sole-copy LUKS volume and passphrase, and `disclosed_as: "not-publicly-claimed"` for every new posture claim.

Four vehicles remain separate:

1. **#14419:** the complete worktree-root resolver, physical-containment, degradation, ownership, and adversarial-matrix repair.
2. **This replacement prerequisite:** web-1-specific Q/F/R gates, the justified reusable `web1-host-replace.yml`, existing-battery extensions, and documentation. It does not narrow the listener and is not authorized for implementation yet.
3. **Management failover and host-key capture:** separate reviewed prerequisites before Q; neither is folded into this replacement PR.
4. **The later listener/records PR:** the settled maximum-11-file change, started only from an exact evidence-complete replacement handoff.

No apply, detach, destroy, replace, release, dispatch, triggering merge, disposable-cloud rehearsal, recovery command, or production mutation is authorized by this plan. Every later production or cloud-mutating command and triggering merge needs new verbatim approval and a same-turn watch through terminal state. Hetzner, Cloudflare, LB, and DNS mutations must use reviewed Terraform saved plans applied by sanctioned GitHub Actions; guest configuration and boot must use Terraform/cloud-init. Direct guest or vendor argv and primary interactive SSH, `docker exec`, or `journalctl` are not authorized shortcuts.

Guest quiescence, unmount, `cryptsetup close workspaces`, and shutdown require a separately reviewed sanctioned automated workflow with off-host positive controls. Until that channel exists and passes synthesized positive/negative controls, Q4 and production remain HOLD. Synthesized fixtures prove gate logic only.

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Research Insights

### Premise Validation

- #14081, #6964, #14409, #14367, and scoped tooling repair #14419 are OPEN. PR 1 #14307 and PR 2a #14349 are MERGED. Drafts #14408 and #14414 are OPEN. Base is `74482ae721b54d04e3b4f629c430b0e5a0dfd7ae`; rejected tooling head `5dd8c2ca88` was reverted as `e99f77feb71dcc22489c40921b0081fa6bb8dd0a`.
- Collision checks found #14408 and #14397. #14397 is a different jump-holder vehicle touching `tunnel.tf`, jump-holder tests/evidence, `web-hosts-generic.test.sh`, and ADR-327. It is not folded into this plan; holder state must be re-read before any later implementation.
- Fresh historical Hetzner reads: web-1 server `123931471` is `cx33`/`hel1` with stock `available=false`; web-2 server `181190882` is `cpx22`/`hel1` with `available=true`. Web-1 volume `106443278` is attached to `123931471` with `protection.delete=true`; web-2 volume `107059048` is attached to `181190882` with delete protection false. Placement group `soleur-web-spread` ID `1739811` contained only `181190882`; web-1 placement was null. Stock is point-in-time evidence, not reservation or suitability proof.
- Committed holders are `["web-2", "bastion"]`. Scheduled run `50545222131` reported two live, version-ok, PQ-strict connectors. That is connector-specific evidence only, not a fleet or public PQ claim. Bastion client is `a9366575-0891-4b21-9270-7b3601c914ac`; web-2 client is `d2f0c18b-c476-4d94-b26b-96d1a536001a`.
- The corrected Better Stack window ending `2026-12-19 23:55:11` had seven rows. Counts were unioned, not summed. Latest rows were healthy with numeric `self_sessions=4`; this does not prove zero unflushed work or drain readiness.
- Historical LKG image `ghcr.io/jikig-ai/soleur-web-platform@sha256:7a92a7e70b2ae7b25b846ba2c058d087ccdef3ede1f4e20eaf7a9161417f2982`, version `0.468.0`, build SHA `1921819ef80589a824c93931f58918fe2ce57fbf`, was published by run `50364487933` and deploy-verified by `50365193977`. Run `50468646850` is not LKG evidence because release/deploy skipped. The historical parent retains wildcard `0.0.0.0:9000`; neither parent nor LKG is a coherent post-prerequisite recovery pair.
- Community discovery reached 3/3 registries, found no exact overlap, recommended skip all, and installed nothing.

Full evidence and source anchors are in `knowledge-base/project/specs/feat-one-shot-14081-web1-immutable-replacement/research-insights.md`; binding rulings and review dispositions are in `decision-challenges.md`.

### Property List

- **P1 — compliant singleton replacement:** preserve volume `106443278`, its data/passphrase, private NIC, firewall, DNS, LB, tunnel, connector holders, placement dependencies, and web-1-only provisioners; do not generalize attachment birth or conversion.
- **P2 — fail-closed pre-destroy evidence:** fresh exact-type/location stock, exact-SHA image coherence, scoped saved-plan grading, live holder-specific health, management failover, continuous freeze/drain, and zero-unflushed proof are mandatory.
- **P3 — ordered availability and workspace correctness:** Q1 freezes/pauses, Q2 drains with weights unchanged, Q3 proves zero unflushed immediately before one atomic weight apply, and Q4 uses a compliant automated shutdown channel. Weight 0 is not connection draining.
- **P4 — fresh-boot and exact-inventory proof:** bind post-prerequisite merge/config SHA, source and rendered cloud-init/template SHA256, exact app image digest, actual numeric Hetzner image ID before/after create, Terraform/provider pins, new server ID, apply epoch, and `boot_id`; compare exact pre/post inventory before writers or containers start.
- **P5 — host-scoped recovery:** index by `(phase, command_index, last_success_marker, fresh_live_state)`; unknown is always HOLD, never absent-create. Every destructive arm re-enters applicable Q/F/R with a new graded plan and approval.
- **P6 — trigger, manifest, and authorization containment:** one active pre-reviewed command manifest, one mutating command at a time, fresh evidence, no persistent dedupe store, no saved-plan reapply, and separate approval for every mutation and triggering merge.
- **P7 — no-SSH observability:** every new signal needs an existing-reader extension and a synthetic positive control through the actual no-SSH path, including detection and readback; otherwise it is `uncovered=HOLD`.

### Cut List

- **In-place delivery deviation → P1/P6:** cut; immutable replacement is mandatory.
- **Direct guest/vendor argv and interactive host diagnosis → P2/P6/P7:** cut; only reviewed Terraform saved plans through sanctioned GitHub Actions and Terraform/cloud-init guest configuration/boot are compliant channels.
- **Persistent consumed-marker/terminal-record dedupe store → P6:** cut; use a recomputed command-manifest digest plus existing plan binding, `web-1-swap`, attempt-1/refresh-plan/no-reapply controls, and immutable PR/run evidence. These provide replay refusal, not atomic exactly-once execution.
- **Generic `vatt` conversion and birth fan-out → P1:** cut by operator scope; only a web-1-specific recovery create remains as an inferred safety arm while generic birth stays refused.
- **Parallel `tests/scripts/test-web1-replacement-recovery.sh` and generic collectors → P5/P7:** cut; fold recovery cases into existing web-host replace/birth/stock batteries and extend existing gates/readers.
- **Whole-PR git revert or automatic old-IP restoration → P5:** cut; recovery is host-scoped, compatibility-preserving, and freshly authorized.
- **New mutex, release framework, persistent evidence store, or alert-SQL change → P6/P7:** cut; existing mechanisms are reused and unapproved alert SQL remains unchanged.
- **Admin-dir suffix inference or porcelain-only root selection → tooling correctness:** cut; #14419 owns the complete repair separately.
- **Community artifact installation → all properties:** cut; discovery found no exact overlap.

### Research Reconciliation — Spec vs. Codebase

| Earlier claim or assumption | Current reality | Corrected plan response |
|---|---|---|
| Refusal names 22 web-1 provisioners | Current non-comment census is 28 web-1 and 10 web-2 dials | Re-derive at implementation; require fresh evidence for every item before serve; web-2 rows never substitute for web-1 |
| Generic `vatt` can require a web-1 keyed attachment | `local.plaintext_workspaces_hosts` excludes web-1 | Remove generic conversion; retain only the explicit singleton F/R path and a separately gated web-1-specific recovery create |
| Q1 can require `agent_sessions_live=0` | Existing sessions must drain in Q2; Q1 also has fail-open flag reads, a synthetic exemption, invalid-count-to-zero mapping, 30-second cache, and ten-minute last-known fallback | Q1 establishes continuous fail-closed freeze/pause without requiring zero live sessions; Q2 drains; every error/fallback/stale/malformed/exempt/untracked condition is UNKNOWN/HOLD |
| Direct guest/Hetzner/Cloudflare/DNS argv can be allowlisted | Those channels bypass the required sanctioned execution path | Remove direct argv; use reviewed saved plans through GitHub Actions and Terraform/cloud-init; Q4 needs a separate sanctioned automated workflow |
| A persistent consumed marker can prevent semantic double-work | No parallel persistent dedupe store is approved and markers cannot prove atomic exactly-once execution | Recompute `command_manifest_sha256`; uncertain/crash/timeout/lost-runner results are UNKNOWN/HOLD and need a new attempt-1 recovery approval |
| Placement group can remain a no-op while new web-1 joins | `placement_group_id` is create-time and later ignored; `ignore_changes` does not grade create behavior | R grades create-time `placement_group_id = hcloud_placement_group.web_spread.id` resolving to `1739811`; the placement-group resource itself has no action; prove live membership before/after |
| Inventory “not below baseline” is enough | Missing files, changed types/sizes/hashes, and symlink semantics can pass that wording | Require exact pre/post relative paths, entry types, sizes, and SHA-256 hashes for regular files, explicit directory/symlink/other semantics, and sentinel readback before writers/containers |
| Old root disk is destroyed with the server | `server.tf` has `keep_disk = true` | Record retained root-disk ID/state/size/image/attachment/purpose/disposition; deletion or sanitization needs separate review and no secure-erasure claim |
| No `tunnel.tf` edit is required anywhere | Current `jump_holder = "web-1"` and web-1 deploy origin block Q | A separate reviewed management-failover PR must move `ssh.` to bastion and `deploy.` to a rehearsed web-2 origin before Q; failback is later and never automatic |
| Host keys can be captured ad hoc during replacement | Pre-staged non-dial boot, off-host emission, reviewed pins, trigger containment, concluded merge, and fresh freeze revalidation are required | Keep host-key capture/management in a separate prerequisite submanifest; no TOFU or ad-hoc SSH parity delivery |
| Listener cap needs a fresh scope decision | CTO Re-scope Item 4 settled the maximum-11-file cap on 2026-12-18 | Do not reopen the cap; listener starts only from an exact evidence-complete handoff and any textual/semantic rebase conflict is HOLD |

## Stack Skills

- `soleur:typescript-node` — TypeScript is present, but no application TypeScript edit is authorized in this correction. Future freeze/session/lease work must follow strict project config and existing patterns. The independent TypeScript review seat was unavailable: `Unknown agent: engineering/review/typescript-reviewer`; no independent TypeScript-review pass is claimed.
- `soleur:nextjs-react` — detector reported `stack=nextjs`, `app_dirs=apps/web-platform`, `next_bundled_docs=absent`. No route, component, Server Function, or Client Component is written in this planning diff.
- Go community coverage was checked because `apps/keyward/host/go.mod` exists and no `stack: go` agent matched. Discovery reached 3/3 registries and recommended no installation; the Go module is not part of this diff.

## Problem Statement

PR 2a moved peer clients to verified HTTPS `:9443`, but `webhook.service` still binds `0.0.0.0:9000`. The approved contract phase requires loopback, yet the running-host rule forbids an in-place edit. Web-1 cannot use the existing replacement route because its singleton LUKS attachment is hard-bound to the old server, protected by `prevent_destroy`, outside generic birth, and tied to apex DNS, load-balancer origins, tunnel holders, placement, and 28 current provisioner connections.

A naive override or attach-later sequence can detach the sole-copy volume while writers are active, strand the mapper, retain an old root disk without accountability, or leave users without a healthy origin. The current quiet-window and feature-flag implementations also fail open in ways that cannot prove a continuous freeze. The design therefore requires compliant execution channels, fail-closed evidence, exact identity/inventory/root-disk records, management failover, reviewed host-key pins, and phase-indexed recovery before any destroy.

## Proposed Solution & Delivery Sequencing

1. **Phase 0 — planning and evidence HOLD:** finish the corrected plan, review dispositions, signal/failure/ownership matrices, and synthesized test specifications. No implementation or cloud mutation is authorized now.
2. **Phase 1 — separate prerequisites:** after plan approval, land the replacement-prerequisite code/tests without dispatch; separately land reviewed management failover and pre-staged host-key/parity automation. #14419 remains independent.
3. **Phase 2 — synthesized rehearsal only:** after plan approval, extend existing web-host replace/birth/stock/LB batteries for Q/F/R, manifest replay refusal, crash/timeout/stale approval, duplicate command, partial boundary, and recovery classification. No cloud mutation.
4. **Phase 3 — separately approved real proof:** present a costed disposable-rehearsal envelope and exact compliant manifest for new approval. Real disposable Hetzner proof must use the exact identity tuple and attachment semantics; historical or web-2 evidence cannot substitute.
5. **Phase 4 — management and host-key prerequisites:** prove reviewed `ssh.`/`deploy.` failover, live tunnel readback, authenticated bastion and web-2 deploy/registry checks, then pre-staged non-dial host-key emission and reviewed pins. Failback to new web-1 is a later separately approved transition.
6. **Phase 5 — web-1 Q → F(detach) → R:** only after every gate is green and each exact manifest digest is separately approved, execute one command at a time through sanctioned workflows with fresh evidence and same-turn terminal watches.
7. **Phase 6 — verification and separate listener handoff:** prove strict boot/mapper/exact inventory/provisioner parity, then separately approve LB origin repoint and apex content update with their own boundary evidence. Only an exact evidence-complete handoff starts the maximum-11-file listener/records PR.

## Technical Approach

### Architecture

```mermaid
flowchart LR
  M["Separate management failover + host-key prerequisites"] --> E["Fresh identity, image, stock, placement, holder, and recovery evidence"]
  E --> Q1["Q1: continuous fail-closed freeze/pause"]
  Q1 --> Q2["Q2: drain sessions/connections/leases; weights unchanged"]
  Q2 --> B1["Boundary 1: fresh zero-unflushed proof"]
  B1 --> Q3["Q3: one atomic Terraform weight apply"]
  Q3 --> B2["Boundary 2: weight readback"]
  B2 --> Q4["Q4: sanctioned automated quiescence and actual off"]
  Q4 --> F["F: singleton attachment delete only"]
  F --> U["Old off + volume protected + unassigned readback"]
  U --> R["R: web-1 server/NIC/firewall + same-volume attachment create"]
  R --> D["Drained new web-1: strict identity and exact inventory"]
  D --> B3["Boundary 3: proof immediately before LB origin repoint"]
  B3 --> L["Separate LB origin repoint mutation + readback"]
  L --> A["Separate apex content mutation + immediately preceding proof"]
  A --> B4["Boundary 4: proof before weight restoration"]
  B4 --> W["Weight restoration + readback"]
  W --> FR["Separate final-release manifest command"]
  FR --> B5["Boundary 5: restoration/final-release readback"]
  B5 --> U2["Separate unpause manifest command"]
  U2 --> N["Exact handoff to separate listener/records PR"]
  Q4 -. missing compliant channel .-> H["UNKNOWN/HOLD"]
  F -. readback failure .-> H
  R -. partial or uncertain result .-> H
```

### Compliant Execution and Command-Manifest Contract

- Hetzner, Cloudflare, LB, and DNS mutations use reviewed Terraform saved plans applied by sanctioned GitHub Actions. Guest configuration/boot uses Terraform/cloud-init. Direct guest/vendor argv and primary interactive SSH, `docker exec`, or `journalctl` are refused.
- Q4 guest quiescence, unmount, `cryptsetup close workspaces`, and shutdown require a separately reviewed sanctioned automated workflow with off-host positive controls. No such proven channel exists now; Q4 is HOLD.
- Freeze lasts from Q1 through final release/readback and successful unpause. Only commands in the active pre-reviewed manifest may mutate, one at a time with fresh evidence. Final release and unpause are separate manifest commands, not implicit exceptions.
- The sole freeze exception is the pre-staged host-key/parity submanifest. Every command in that submanifest is separately approved and freshness-gated; it does not permit ad-hoc dials or parity delivery.
- `command_manifest_sha256 = SHA256(canonical UTF-8 JSON with sorted keys)` covers phase/command index, redacted argv or saved-plan SHA256, configuration SHA, workflow/rendered-template SHA256, app image digest and Hetzner image ID, old/new physical IDs, evidence-bundle SHA256/time/validity bound, parent run ID, and prior-run/recovery linkage. Secrets are referenced by name only.
- Approval names the manifest digest verbatim and the workflow recomputes it. Existing plan binding, `web-1-swap`, attempt-1/refresh-plan/no-reapply controls, and immutable PR/run evidence provide replay refusal, not atomic exactly-once execution.
- Crash, timeout, lost runner, or uncertain result means `UNKNOWN/HOLD`: no rerun, saved-plan reapply, or later command. Recovery requires a new attempt-1 run, fresh classification/plan/manifest/evidence, and approval linked to the prior run.
- No parallel persistent dedupe store, generic collector, or new persistent evidence store is approved.

### Five Nonreusable Evidence Boundaries

| Boundary | Required fresh proof | Mutation it gates |
|---|---|---|
| B1 | Immediately preceding fleet-wide zero-unflushed, zero open session/connection/lease, compliant freeze, and web-2 eligibility proof | One atomic Q3 Terraform weight apply |
| B2 | Weight readback plus fresh session/lease/connection and holder-specific health census | Q4 compliant quiescence/shutdown and F |
| B3 | Strict new-web-1 identity, mapper, exact inventory, provisioner parity, active-LB precedence, retained proxied A-record fallback, and post-apex census plan | LB origin repoint; apex content update is a separate later mutation with its own immediately preceding proof |
| B4 | Fresh zero web-2-owned sessions/leases/unflushed work and new-web-1 health immediately before restoration | Weight restoration |
| B5 | Restoration and final-release readback, served SHA, active-LB/fallback/direct-traffic censuses, and holder-specific health | Separate unpause command; evidence is not reusable across boundaries |

Active-LB precedence and the retained proxied A-record fallback must both be proven without disabling the LB. Weight 0 alone does not make fallback safe. Fallback and direct traffic belong in post-apex censuses. Web-2 may provide read-only service while refusing new agent sessions, write leases, deploys, and other writers. Any bounded restoration-window refusal of new web-2 connections is reserved maintenance approval with communication/recovery planning, not authorized by the CTO ruling.

### Evidence and Identity Model

| Surface | Required identity and proof |
|---|---|
| Old web-1 | Server `123931471`, `cx33`/`hel1`; R pins before.id; type/cost/HA remains reserved and current stock is unavailable |
| Web-2 | Server `181190882`, volume `107059048`; read-only failover candidate only after fresh holder-specific health and management-route proof; all objects remain no-op in R |
| Sole-copy volume | `106443278`, delete-protected; F proves unassigned before R; R creates only onto this volume and the new server ID with `prevent_destroy=true`, `automount=false`, and no additional detach |
| Placement | Create-time `placement_group_id = hcloud_placement_group.web_spread.id` must resolve to `1739811`; placement-group resource has no action; live membership proves old web-1 absent before, web-2 present before/after, new web-1 present afterward, no unexpected members, and capacity/spread |
| Historical configuration/image | Parent `74482ae721b54d04e3b4f629c430b0e5a0dfd7ae` and historical LKG are evidence only, not a coherent recovery pair |
| Required recovery pair | Post-prerequisite config/merge SHA, source and rendered cloud-init/template SHA256, exact app image digest, actual numeric Hetzner image ID before/after create, Terraform/provider pins, and web-1 primary existing-mapper render |
| Primary render | Volume `106443278`, `prd_workspaces_luks`, `LUKS_MONITOR_PROFILE=primary`, exact `/dev/mapper/workspaces`, existing web-1 token, and no-format behavior; current `latest` default and standby/web-class render are not proof-coherent |
| New identity | Apply epoch + new numeric server ID + exact host name + strict `boot_id`; predecessor rows and hostname alone are insufficient |
| Retained root disk | `keep_disk = true` means the old root disk is retained, not destroyed; record ID, state, size, image, attachment, retention purpose, and disposition; deletion/sanitization needs separate review with no secure-erasure claim |

Every disposable, production, and recovery proof binds the same post-prerequisite identity tuple. Provider semantics are reusable only on the identical identity tuple and attachment semantics. Web-2 host keys, boot IDs, server IDs, inventory hashes, and serve rows are never reusable for web-1.

### Exact Inventory Contract

- Capture pre/post inventories before writers or containers start. Regular files must match exact relative path, entry type, size, and SHA-256 hash; directories, symlinks, and other entry types need explicit semantics rather than silent omission.
- Require sentinel readback and fail-closed proof that `/dev/mapper/workspaces` backs every workspace/worktree write path before writers/containers start. An unmounted `/mnt/data` must never fall back to the root disk.
- “Inventory not below baseline” is rejected. Missing, additional, changed, wrong-type, wrong-size, or wrong-hash entries block serve.

### Files to Edit — Future Replacement Prerequisite Only

1. `apps/web-platform/infra/variables.tf` — exact image/profile inputs; remove proof-incoherent `latest` reliance for this arm without changing unrelated defaults.
2. `apps/web-platform/infra/server.tf` — web-1-specific server/NIC/create-time placement/provisioner conditionals and current 28-connection census; preserve `keep_disk = true` and record retained root-disk evidence.
3. `apps/web-platform/infra/cloud-init.yml` — conditional existing-mapper boot, web-1 `prd_workspaces_luks` and primary profile, web-class behavior unchanged; preserve readiness invocation until the separate listener PR.
4. `apps/web-platform/infra/workspaces-luks.tf` — singleton Q/F/R attachment lifecycle and protection handling; volume and key/header/escrow resources remain unchanged.
5. `apps/web-platform/infra/cloudflare-lb.tf` — dedicated reviewed pool transitions and exact old/new origin/weight/health evidence; no alert-SQL edit.
6. `.github/workflows/apply-web-platform-infra.yml` — call the reusable web-1 arm and strict evidence gates without exceeding the file-size ceiling.
7. `.github/workflows/cf-lb-overlay.yml` — reviewed LB transition gates with continuity and fallback evidence.
8. `tests/scripts/lib/web-host-replace-gate.sh` — exact Q/F/R address/action/attribute allowlists, create-time placement grading, manifest binding, and recovery classification; no generic `vatt` conversion.
9. `tests/scripts/lib/web-host-birth-gate.sh` — only the web-1-specific absent/create safety arm after complete fresh inventory and Q/F-equivalent proof; generic birth remains refused.
10. `tests/scripts/lib/cf-lb-overlay-gate.sh` — dedicated mode assertions without weakening existing drain/serve shapes.
11. `tests/scripts/lib/stock-preflight-gate.sh` — exact type/location/placement/attachment evidence and recovery reporting reuse.
12. `knowledge-base/engineering/operations/runbooks/web-host-replace.md` — compliant Q/F/R, identity, recovery, and authorization procedure; explicitly supersede conflicting re-dispatch/replacement wording in the future implementation PR.
13. `knowledge-base/engineering/operations/runbooks/betterstack-log-query.md` — current holder-specific verdict and trailing-window union rules; explicitly supersede older holder-verdict guidance in that future PR.
14. Targeted amendments to ADR-148/119/263/327/346 — only after technical review; no legal-document or canonical-ledger edit.
15. Existing tests named in Research Insights — extend `test-web-host-replace-gate.sh`, `test-web-host-birth-gate.sh`, `test-stock-preflight-gate.sh`, `test-bastion-host-replace-gate.sh`, `test-jump-holder-gate.sh`, `test-host-image-coherence-preflight.sh`, `resolve-web1-known-good-tag.test.sh`, `fresh-host-boot-trail.test.sh`, provisioner parity/mutation suites, release peer/workflow invariants, `apply-delivery-gap-follower.test.sh`, `test-destroy-guard-counter-web-platform.sh`, `terraform-target-parity.test.ts`, `workflow-run-deploy-invariants.test.ts`, and `web-host-escrow-preflight-census.test.ts`.

No `tests/scripts/test-web1-replacement-recovery.sh`, generic collector, persistent evidence store, or parallel recovery framework is created. Management failover/`tunnel.tf`, host-key capture values, legal documents, canonical encryption ledger, alert SQL, and listener files are not edited by this prerequisite.

### Files to Create — Future Replacement Prerequisite Only

- `.github/workflows/web1-host-replace.yml` — justified reusable Q/F/R and verification arm; the caller is 457,937 bytes, leaving 27,063 bytes to re-arm and 30,063 to ceiling.
- A canonical workflow test for that callee in the existing workflow-test battery — trigger, phase ordering, manifest, degradation, terminator, and recovery coverage.
- A separately reviewed sanctioned guest-quiescence workflow and its existing-battery tests — required before Q4; until implemented and proven, Q4 remains HOLD.
- Planning artifacts only in this correction: `session-state.md` and `knowledge-base/project/learnings/workflow-issues/2026-12-19-web1-replacement-planning-recovery.md` updates.
- `plugins/soleur/test/preflight-discoverability-test.test.ts` — planning metadata only; baseline 123 counts declarations and does not prove AC11.

### Implementation Phases

#### Phase 0 — Corrected Planning and Evidence HOLD

- Record the operator singleton decision and controlling CTO ruling; mark superseded direct-channel, Q1-agent-zero, persistent-dedupe, generic-birth, parallel-suite, web-2-first, and no-tunnel-edit language.
- Finalize the signal-by-signal no-SSH reader/positive-control matrix, failure/ownership/evidence matrix, incident roles, maintenance/communication approach, evidence retention/redaction/crash consistency, and costed disposable-rehearsal envelope as planning artifacts only.
- Record that current configuration is not proof-coherent: `variables.tf` defaults `image_name` to `latest`; `cloud-init.yml` uses `LUKS_MONITOR_PROFILE=standby` and `prd_workspaces_luks_web`; the required primary render, exact app/Hetzner image identity, and post-prerequisite recovery pair do not exist.
- Record the existing public LUKS disclosure conflict: `docs/legal/privacy-policy.md` and `scripts/encryption-posture-ledger.json` already publicly claim LUKS for the workspace store, including `live_verification: available`. Broad wording that LUKS is not publicly claimed is therefore inaccurate. CLO/CMO reconciliation is required before external reuse; no legal-document or canonical-ledger edit is authorized here.

#### Phase 1 — Future Prerequisite Implementation After Separate Approval

- Implement only the approved replacement file set and reusable callee/tests. Keep management failover, host-key capture, #14419, and listener/records changes in their own vehicles.
- Grade each Q/F/R/verification saved plan independently by exact address/action/changed attributes and physical IDs, bound by `ci_key_rotation_gate` + `ci_key_rotation_bound` and `bastion_connector_guard_plan`. No ungraded apply or saved-plan reapply.
- Extend existing batteries for manifest digest mismatch, duplicate command, crash/timeout/lost runner, stale approval, attempt-1 recovery linkage, partial server/NIC/attachment/firewall failure, and every evidence boundary. Synthesized green proves logic only.

#### Phase 2 — Management Failover and Host-Key Prerequisites

- Q is blocked until a separately reviewed management-plane failover moves `ssh.` to the bastion and `deploy.` to a rehearsed web-2 origin through Terraform, followed by live tunnel readback and authenticated bastion SSH, web-2 deploy TLS/served-SHA, and read-only registry checks. Jump-holder/origin changes and #14397 collision handling, or the alternative classified management-plane outage with recovery/communication, remain reserved. The CTO selected failover-before-Q and did not authorize the outage alternative. Failback to new web-1 is later, separate, and never automatic.
- Host-key order is pre-staged automation before Q: non-dial boot → off-host key/fingerprint emission → read-only `ADMIN_IPS` comparison → reviewed pin PR with trigger containment → concluded merge → fresh freeze revalidation → authenticated pinned dials/parity → serve. No TOFU or ad-hoc SSH parity delivery.
- All 28 web-1 and 10 web-2 items require evidence before serve. Every host-key/parity command belongs to the sole freeze-exception submanifest and is separately approved and freshness-gated.

#### Phase 3 — Web-1 Candidate Q → F(detach) → R

- **Q1 — establish continuous fail-closed freeze/pause:** pause new sessions and freeze every writer without requiring `agent_sessions_live=0`. Require `exemptConfigured=false`, positive refusal controls, every entry route registered before its gate and released in `finally`, and `UNKNOWN/HOLD` on any error, fallback, stale/missing/malformed row, exempt pass, or untracked start. Current fail-open flag reads, synthetic exemption, invalid-count-to-zero mapping, 30-second cache, and ten-minute last-known fallback are insufficient.
- **Q2 — drain existing work with weights unchanged:** drain existing agent sessions, customer HTTP, open WebSockets, raw-relay/exec/webhook-peer sessions, connections, and live lease ownership. Census by numeric host ID and lease generation because `session-router.ts` proxies to the live lease owner. Weight 0 and elapsed time are not drain proof.
- **Q3 — fresh zero-unflushed proof, then one atomic weight apply:** immediately before the reviewed old web-1→0/web-2→1 transition, prove B1 across every generation on both hosts: no dirty status, `.git/index.lock`, `tmp_pack_*`, `gc.pid`, Redis temporary-write artifacts, `backup-pending-*`, `overlay-pending-*`, active writer/lease/session, or replication/pre-push backlog. `/internal/readyz` is only a floor. Read back weights and collect B2.
- **Q4 — compliant shutdown:** only through the separately reviewed sanctioned automated workflow with off-host positive controls, prove clean writer stops, final sync, unmount, `cryptsetup close workspaces`, mountpoint/mapper-inactive readbacks, and fresh actual `status="off"`. ACPI success and the provider's bounded off poll are insufficient. Until this channel exists, Q4 and production are HOLD.
- **F — singleton detach only:** plan only `hcloud_volume_attachment.workspaces_luks: ["delete"]` using `removed { lifecycle { destroy = true } }`; attachment protection is lifted only in that reviewed F configuration. Require old-server-off, volume-exists/delete-protected, and unassigned readbacks before R. Detach-succeeded/readback-failed is UNKNOWN: no R, detach retry, or absent-create.
- **R — replacement after unassigned proof:** `shutdown_before_deletion=false`; S is withdrawn. Allowed actions are exactly web-1 server delete/create with before.id `123931471`, web-1 NIC delete/create preserving `10.0.1.10`, LUKS attachment create-only onto volume `106443278` and the new server ID with `prevent_destroy=true` and `automount=false`, and fleet firewall attachment update replacing only web-1's ID while preserving web-2 `181190882`. No additional detach or `create_before_destroy`.
- R grades create-time placement group `1739811` and proves live membership/capacity/spread. Web-2 server/NIC/volume/attachment and every key/escrow/tunnel/Better Stack/webhook-TLS object remain no-op. DNS, LB, tunnel, and provisioners are excluded from R.
- Effective no-automount must be proven by wire-level request capture and disposable populated-volume behavior because provider v1.63.0 has Optional+Computed `automount`, `GetOk`/`omitempty`, and no Read-back. HCL `automount=false` alone is not effective-no-automount proof. Attachment must complete within the existing 300-second wait.
- Any R partial server/NIC/attachment/firewall failure stops immediately for fresh classification; no saved-plan reapply or automatic second destroy.

#### Phase 4 — Verification, Repoint, Restoration, and Listener Handoff

- Keep new web-1 drained until strict boot/mapper/TLS/peer evidence, exact inventory, retained-root-disk record, and all 28/10 provisioner parity items pass. Missing evidence is not ready.
- LB origin repoint and apex content update are separate mutations, each with immediately preceding proof and readback. Prove active-LB precedence and retained proxied A-record fallback without disabling the LB; include fallback/direct traffic in post-apex censuses.
- Before weight restoration, collect B4 and re-prove zero web-2-owned sessions/leases/unflushed work. After weight restoration, run final release as a separate manifest command and collect B5 from its readback; unpause is a later separate manifest command and never an implicit exception.
- Never automatically restore the destroyed old IP. Healthy-target repoint requires a new approved plan and fresh proof. On failure preserve the volume, keep web-2 serving where safe and new web-1 drained, and classify any stale-apex outage explicitly.
- The listener PR starts only from an exact evidence-complete replacement handoff. Any textual or semantic rebase conflict is HOLD with no automatic resolution. Listener merge/apply/release/dispatch/triggering merge requires new approvals, and listener-owned runtime verification is mandatory before AC15 closure.

### Phase-Scoped Plan Allowlist

| Plan | Allowed addresses and actions | Explicitly excluded |
|---|---|---|
| Q | Q1 fail-closed freeze/pause; Q2 drain with weights unchanged; B1 then one atomic Q3 weight apply; B2; Q4 only through the sanctioned automated quiescence workflow | Direct guest/vendor argv, weight changes before B1, weight-0-only drain proof, server/volume/key/escrow changes, any apply/release/deploy/merge/credential rotation outside the active manifest |
| F | Only `hcloud_volume_attachment.workspaces_luks: ["delete"]` using singleton `removed { lifecycle { destroy = true } }`, then old-off/volume-protected/unassigned readbacks | Server/volume/key/header/escrow changes, any other address, R before unassigned proof, detach retry after uncertain readback |
| R | Web-1 server/NIC delete/create; LUKS attachment create-only with same volume/new server/`prevent_destroy=true`/`automount=false`; firewall attachment update; create-time placement `1739811` | DNS, LB, tunnel, provisioners, web-2 objects, volume/key/escrow changes, additional detach, `create_before_destroy`, second apply, `shutdown_before_deletion=true` |
| Verification/repoint | Strict identity/exact inventory/provisioner evidence; separately approved host-key submanifest; separate LB origin and apex content mutations with B3/B4/B5 | Tunnel secret/config/CNAME/Access changes in this arm, Better Stack/webhook-TLS key or alert-SQL changes, automatic old-IP restoration, serve before parity, restore/unpause before fresh proof |

### Recovery State Machine

Recovery is indexed by `(phase, command_index, last_success_marker, fresh_live_state)`. Any failed command terminates the entire dispatch, including later same-phase commands; `always()` jobs may perform read-only classification/notification only. Unknown state is always HOLD and never absent-create.

| Observed state | Classification evidence | Permitted next step |
|---|---|---|
| Absent | Complete fresh live server/volume inventory correlated to apply epoch, not merely a pinned-ID list; volume `106443278` unassigned/delete-protected; no mount/writers; coherent post-prerequisite image/config evidence; Q/F-equivalent proof | Only the web-1-specific recovery create after new attempt-1 classification/plan/manifest/evidence and approval linked to the prior run; generic birth remains refused |
| Tainted | Numeric server ID exists or create returned an ID before later failure; live assignment/mount/writer census captured | No create arm; destructive replacement re-enters applicable Q/F/R with re-pinned physical IDs and a new saved plan |
| F detach-succeeded/readback-failed | Apply evidence suggests detach but fresh assignment/readback is missing or contradictory | UNKNOWN/HOLD: no R, detach retry, or absent-create |
| Destroy-landed/create-failed or R partial server/NIC/attachment/firewall failure | Apply log + fresh complete live inventory classify the actual boundary | Stop entire dispatch; preserve volume/web-2; fresh classification and new graded plan/approval; no saved-plan reapply or automatic second destroy |
| Create-succeeded/verification-failed | New numeric host exists but strict boot/mapper/TLS/peer/health/inventory/provisioner verification failed | Keep drained and preserved; non-destructive fix-forward needs a new graded plan; destructive recovery re-enters applicable Q/F/R |
| Attach-only/fix-forward with unknown assignment or mount state | Assignment, mount, or writer state unreadable/stale | Refuse; unknown is never treated as unassigned or safe |
| Healthy-target repoint needed | Old IP destroyed or stale apex/fallback classified | New approved plan and fresh proof only; never automatically restore the destroyed old IP |

Failure injection covers Q weight/guest boundaries, F detach/readback mismatch, R server/NIC/attachment/firewall boundaries, create-succeeded/verification-failed, duplicate/crash/stale-approval cases, and verification/repoint/DNS/host-key boundaries. Each case stops before the next phase and preserves volume `106443278` and web-2 where safe. Real failure injection belongs only to a separately approved disposable rehearsal.

### Trigger and Authorization Containment

- `[skip-web-platform-apply]` reads tip plus commit messages and only the main apply job; dedicated `web_host_replace` does not inherit it. `[skip-deploy-fix-apply]` reads only the tip and only the main apply job. `web-platform-release.yml` has independent push/workflow_run triggers and no marker reader.
- Enumerate every trigger/live workflow and require concluded success, not merely not-failed. Skip markers do not cover dedicated replace or independent release; `web-1-swap` is mutual exclusion, not ordering or exactly-once proof.
- Re-read exact type/location stock, placement capacity, volume attachment/protection, and holder-specific health immediately before every destroy and at each required boundary.
- Show every later production or cloud-mutating command and triggering merge verbatim with its exact manifest digest and evidence bundle; obtain new explicit approval immediately before execution and watch the run through terminal state in the same turn.

## Alternative Approaches Considered

| Alternative | Disposition |
|---|---|
| Original attachment `for_each` and generic conditional birth | Descoped by operator scope on 2026-12-20; singleton sole-copy identity remains explicit |
| Generic `vatt` topology conversion | Removed; only web-1-specific recovery create remains inferred and gated |
| Reviewed removal of attachment `prevent_destroy` only | Rejected: dependent detach can precede old-server destroy while writers are active |
| State forget followed by later attachment apply | Rejected: `destroy=false` is Forget, not detach |
| S or forget-based corrected B | Withdrawn; `shutdown_before_deletion=false` |
| Q → F(detach) → R | Sole remaining candidate, CTO-ruled/inferred rather than operator-specified; production HOLD until every proof and approval exists |
| Direct guest/vendor argv or interactive SSH/`docker exec`/`journalctl` | Rejected as execution/diagnosis shortcuts; sanctioned workflows and existing no-SSH readers only |
| Persistent dedupe store | Rejected; manifest digest and immutable run evidence give replay refusal, not atomic exactly-once |
| `create_before_destroy` | Rejected: same-name, single-attach, and private-IP conflicts |
| Parallel recovery suite/generic collectors | Rejected by simplification ruling; use existing batteries/readers |
| In-place listener edit or whole-PR rollback | Rejected by running-host rule and compatibility requirements |
| Management-plane outage alternative | Not selected; CTO chose failover-before-Q; outage/recovery/communication remains reserved |
| Community artifact installation | Rejected by discovery: no exact overlap and default skip all |

## User-Brand Impact

**Threshold:** `single-user incident`. CPO and user-impact sign-off are withheld. No public security, PQ, loopback, pinned-CA, or universal-encryption claim is authorized.

| Artifact | Affected user and exposure vector | Failure consequence | Required evidence before closure |
|---|---|---|---|
| Quiet-window gates, reporter, session router, lease census | Active workspace users with live sessions, connections, or write leases | New work starts during freeze, existing work is dropped, or a session routes to the wrong lease owner | `exemptConfigured=false`, positive refusal controls, every entry route tracked/released, fail-closed numeric host/lease-generation drain and zero-unflushed proof |
| `cloudflare_record.app`, LB pool/origins, retained proxied A-record fallback | Apex visitors and release/status users | Stale old IP, zero healthy origins, fallback/direct traffic bypasses expected controls, or management routes go dark | Active-LB precedence and fallback proof without LB disable; separate origin/apex readbacks; post-apex fallback/direct censuses; served SHA and holder health |
| Recovery state machine and evidence bundle | Workspace, release, and support users after crash/partial failure | Absent-create onto an assigned/mounted volume, duplicate mutation, data loss, or prolonged outage | Complete fresh live inventory, phase/command index, last success marker, coherent image/config pair, UNKNOWN/HOLD terminators, new attempt-1 approval linkage |
| G1 phase-plan/physical-identity/command-manifest guard — second-order surface | Downstream workspace, apex, release, and management users affected when a false-positive guard authorizes a bad mutation | Out-of-scope address/ID/digest passes and causes sole-copy, LB/DNS, or management-plane damage | Mutation matrix for every member, malformed/empty input refusal, manifest recomputation, physical ID and placement grading, immutable run evidence |
| Retained root disk and exact inventory readers | Workspace users and legal/support owners | Root-disk fallback writes, silent inventory drift, or unaccounted retained data | Exact path/type/size/hash comparison, sentinel before writers/containers, root-disk ID/state/size/image/attachment/purpose/disposition record |
| Public plan/PR/evidence excerpts | Users relying on security/privacy wording | Overbroad loopback, PQ, pinned-CA, encryption, or erasure claims | Claim review, redaction/minimization, #14409/#14367 qualifications, existing public-LUKS conflict reconciliation; no legal/ledger edit here |

One replacement mistake can interrupt releases for every user or destroy the only workspace copy, so this is not a tooling-only `none` tier.

## Observability

Every new observability signal needs an existing-reader extension and a synthetic positive control through the actual no-SSH path, including detection and readback. Otherwise it is `uncovered=HOLD`. No generic collector, new persistent evidence store, or unapproved alert-SQL change is permitted. The existing `SOLEUR_WEBHOOK_TLS_HEALTH` probe and baseline 123 do not cover these signals.

| Signal | Existing reader to extend | Required synthetic positive control through no-SSH path | Current status |
|---|---|---|---|
| Continuous freeze/pause and refusal | Quiet-window reporter → Vector/Better Stack existing query path | Synthetic flag error/fallback/stale/malformed/exempt/untracked-start cases must emit UNKNOWN/HOLD and prove refusal/readback | `uncovered=HOLD`; current implementation fails open |
| Sessions/connections/leases and zero unflushed | Existing session/lease reporters and Better Stack field-isolated queries | Dirty/pending/active-lease/open-connection and invalid-count fixtures must refuse, never map to zero | `uncovered=HOLD` |
| Strict boot and new numeric identity | `fresh-host-boot-trail.sh` strict mode + existing Sentry/Better Stack readers | Predecessor `boot_id`, missing server ID/epoch, and stale rows must block serve and read back the refusal | Partial reader exists; new join/control `uncovered=HOLD` |
| Mapper/cipher/escrow/no-format | Existing LUKS monitor/provisioner rows and workflow readback | Wrong device, `formatted`, mapper inactive, escrow failure fixtures must block writers and emit detection/readback | `uncovered=HOLD` for required primary render |
| Exact inventory and sentinel | Existing boot/provisioner evidence readers | Missing/additional/changed path/type/size/hash and symlink/other-type fixtures must refuse before writers/containers | `uncovered=HOLD` |
| Provisioner/host-key parity | Existing provisioner parity and reviewed pin readers | Missing web-1 item, reused web-2 row, TOFU/ad-hoc dial, stale pin must block serve | `uncovered=HOLD`; all 28/10 evidence absent |
| Q/F/R recovery and command terminators | Existing workflow logs, saved-plan gates, and immutable run evidence | Duplicate, crash, timeout, lost runner, stale approval, partial boundary, and readback mismatch must terminate dispatch and classify UNKNOWN/HOLD | `uncovered=HOLD` |
| Retained root disk | Existing Hetzner readback through sanctioned workflow evidence | Missing ID/state/size/image/attachment/disposition must block closure; no secure-erasure inference | `uncovered=HOLD` |
| LB/DNS active precedence and fallback | Existing Cloudflare/LB/apex readbacks and continuity probe | Stale apex, zero healthy origins, fallback/direct traffic, and weight-0-only evidence must refuse restoration | `uncovered=HOLD` |
| Webhook TLS runtime qualifications | Existing `SOLEUR_WEBHOOK_TLS_HEALTH` and #14409/#14367 readers | Existing probe remains only a floor; runtime bind and compiled-CA/peer-target controls remain separate | Open qualifications; no universal claim |

```yaml
liveness_signal:
  what: "Strict new-server boot trail joined to existing readiness/probe readers with apply epoch, numeric server ID, boot_id, mapper/cipher/escrow/exact-inventory, and holder-specific unions"
  cadence: "Apply epoch before destroy; strict read after create; fresh evidence at B1-B5; final release and per-holder readback"
  alert_target: "Existing apply/replace/release failure routes and existing webhook TLS monitors; no alert-SQL change in this correction"
  configured_in: "Existing gates/readers extended by the future approved prerequisite; no generic collector"
error_reporting:
  destination: "L6 GitHub Actions logs and immutable run evidence; existing Vector/Better Stack and Sentry readers"
  fail_loud: "UNKNOWN/HOLD on unreadable, stale, malformed, fallback, exempt, untracked, partial, or uncertain evidence"
logs:
  where: "Existing GitHub Actions, Sentry, Vector/Better Stack, and provider readback surfaces"
  retention: "Existing retention only; evidence bundle redaction/minimization/retention review remains required; no new store"
discoverability_test:
  command: "bash scripts/betterstack-query.sh --since 16m --grep SOLEUR_WEBHOOK_TLS_HEALTH --limit 5"
  expected_output: "SOLEUR_WEBHOOK_TLS_HEALTH"
  credentials_required: "Existing Doppler soleur/prd_terraform Better Stack query credentials; source grep is not live evidence"
```

### Failure, Ownership, and Evidence Matrix

| Boundary/failure | Automated owner | Evidence owner | Accountable incident role | Required result |
|---|---|---|---|---|
| B1/B2 freeze, drain, weight | Sanctioned Q workflow | Existing session/lease/LB readers | Unassigned — HOLD | Fresh proof/readback or entire dispatch terminates |
| Q4 quiescence/actual off | Separately reviewed sanctioned workflow — absent | Off-host positive controls + provider readback | Unassigned — HOLD | No Q4 until channel and controls exist |
| F detach/readback | Sanctioned F saved-plan workflow | Fresh Hetzner volume/server readback | Unassigned — HOLD | Unassigned proof or UNKNOWN; no retry/R |
| R partial/uncertain result | Sanctioned R saved-plan workflow | Complete fresh live inventory | Unassigned — HOLD | Stop dispatch; new attempt-1 classification/plan/approval |
| B3 origin/apex | Separate sanctioned LB and DNS saved-plan workflows | Active-LB/fallback/apex/served-SHA readers | Unassigned — HOLD | Separate proof and readback for each mutation |
| B4/B5 restore/release/unpause | Separate manifest commands | Session/lease/release/holder readers | Unassigned — HOLD | No implicit release/unpause; fresh evidence each time |
| Host-key/parity | Pre-staged exception submanifest | Off-host fingerprints/reviewed pins/existing parity readers | Unassigned — HOLD | Separate approval and freshness gate for every command |
| User communication | No approved automated communication path | Support-owned deduplicated action-required destination — absent | Incident commander, technical owner, support communicator, on-call all unassigned — HOLD | Approved messages, update cadence, maintenance window, safe holding/abort/unpause criteria required before production |

### Evidence Retention, Redaction, and Crash Consistency

- The repository is public. Infrastructure identities and residuals require redaction/minimization and claim review before external reuse. Saved plans can contain cleartext secrets and must be redacted; secrets are referenced by name only in the manifest.
- Evidence bundles carry SHA256, timestamp, and validity bound and are linked to exact PR/run IDs. Retention uses existing workflow/Sentry/Better Stack/provider surfaces; no new persistent evidence store or retention change is approved.
- Immutable PR/run evidence supports audit and replay refusal but cannot make a crashed or timed-out mutation atomic. Any uncertain result remains UNKNOWN/HOLD until fresh live classification and a new linked attempt-1 approval exist.

## Encryption Posture

No new persistent store, connection, recipient, retention surface, or alert-SQL change is introduced by this correction. The existing sole-copy volume and all key/header/escrow resources remain in place; no tmpfs store kind or `non_iac_stores` entry is added.

**Disclosure conflict:** the canonical encryption ledger and privacy policy already publicly claim LUKS for the workspace store, and the ledger includes `live_verification: available`. Therefore this plan must not repeat a broad claim that workspace LUKS is not publicly claimed. The required `disclosed_as: "not-publicly-claimed"` below applies only to new plan posture claims; CLO/CMO reconciliation is required before external reuse. No legal-document or canonical-ledger edit is authorized.

```yaml
at_rest:
  - store: "hcloud_volume.workspaces_luks (106443278)"
    mechanism: "luks"
    pqc_status: "unverified"
    evidence: "Existing public disclosures plus future exact mapper/cipher/inventory proof; no new universal-encryption claim"
    defends_against: "seized/RMA'd disk and raw volume snapshots while the mapper is closed"
    does_not_defend: "root/host compromise, leaked passphrase or escrow, an unlocked host, detached/unmounted volume, wrong-server attachment, root-disk fallback, retained-root-disk exposure, or forged inventory telemetry"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable for this replacement arm: existing mapper/cipher/exact-inventory proof is a pre-serve gate, not a current claim"
in_transit:
  - connection: "Existing web-host peer deploy-peer and deploy-status TLS client transport to private-IP :9443 terminator; later loopback listener remains separate"
    enforced_at: "Existing ci-deploy.sh fan_out_to_peers, cat-deploy-state.sh _peer_fetch, webhook-tls.conf.tmpl, webhook.service"
    tls: "Existing TLS client transport preserved; no new universal-encryption or loopback-verified claim"
    min_tls_version: "1.3"
    cert_verification: "on"
    pqc_kex: "classical-exception"
    pqc_evidence: "stunnel4/Ubuntu 24.04/OpenSSL 3.0 construction; exact forward negotiated group is unmeasured"
    does_not_defend: "compromised host/root or R2 state reader; shared multi-IP-SAN key custody and cross-host impersonation; no per-host revocation; forged telemetry; classical harvest-now-decrypt-later; compiled-CA directory and non-RFC1918 roster targets (#14367); exact deployed socket/private-interface evidence (#14409)"
    disclosed_as: "not-publicly-claimed"
```

## Task Design

```yaml
tasks:
  - task: "web1-host-replace"
    trigger: "Reviewed workflow_dispatch with phase/command index and exact command_manifest_sha256; no schedule or push trigger"
    services: "Sanctioned GitHub Actions, reviewed Terraform saved plans, Terraform/cloud-init guest configuration, existing no-SSH evidence readers"
    next: "Nothing automatic; every later phase, final release, unpause, recovery, and triggering merge requires fresh evidence and separate approval"
    human_reentry: "Reserved approval names the manifest digest verbatim; workflow recomputes it; uncertain result is UNKNOWN/HOLD"
    dedupe: "No persistent store; existing plan binding, web-1-swap, attempt-1/refresh-plan/no-reapply controls, and immutable PR/run evidence provide replay refusal only"
    source_dedupe: "not a ticket source"
```

## Guard Contract

### Guard 1 — Phase plan, physical identity, and command-manifest allowlist

**Property.** Every Q/F/R/verification saved plan and manifest command contains only authorized addresses, actions, changed attributes, physical old/new IDs, and readbacks, with no volume/key/escrow/web-2 mutation and no ungraded apply, command, or triggering merge.

**Assembly.** Each saved plan flows independently through `web_host_replace_gate`, `ci_key_rotation_gate` + `ci_key_rotation_bound`, `bastion_connector_guard_plan`, and `stock_preflight_gate`, then binds exact graded bytes before sanctioned GitHub Actions apply. The workflow recomputes `command_manifest_sha256` from canonical UTF-8 JSON with sorted keys and compares it to the verbatim approved digest. F's singleton `removed` shape and R's re-declared attachment have distinct digests. Q/F/R and verification/repoint are separate inputs.

**Mutation matrix:**

| Mutation | Expected |
|---|---|
| Add web-2 server/NIC/volume change or any DNS/LB/tunnel/provisioner change to R | RED — out-of-scope address |
| Delete/format/rekey volume `106443278` or substitute another volume ID | RED — sole-copy identity violation |
| Change web-1 before.id from `123931471`, web-2 ID from `181190882`, or placement resolution from `1739811` | RED — physical identity mismatch |
| Grade placement only from `ignore_changes` or allow the placement-group resource an action | RED — create behavior/live membership unproven |
| Empty/malformed plan/manifest or missing `resource_changes` | RED — fail closed, never vacuous pass |
| Compliant first address followed by a second unauthorized attribute/command | RED — every member is graded |
| Reapply a saved plan or rerun after failed/partial/crash/timeout/lost-runner/uncertain result | RED — UNKNOWN/HOLD; fresh attempt-1 classification/plan/manifest/evidence/approval required |
| Change weights before Q1/Q2/B1, treat weight 0 as drained, or reuse evidence across B1-B5 | RED — ordering/freshness violation |
| Use direct guest/vendor argv, interactive SSH, `docker exec`, or `journalctl` as a shortcut | RED — noncompliant execution/diagnosis channel |
| Restore weights/unpause with web-2-owned sessions/leases live or without B4/B5 | RED — restoration violation |

### Guard 2 — Strict boot, exact inventory, retained root disk, and recovery evidence

**Property.** A new host serves only when the exact post-prerequisite identity tuple and strict `boot_id` prove the existing mapper opened without format, exact inventory matches, retained root disk is accounted for, and every provisioner/parity item passes; recovery selects only the arm justified by fresh live state.

**Assembly.** Post-prerequisite merge/config SHA, source/rendered cloud-init/template SHA256, exact app image digest, actual numeric Hetzner image ID before/after create, and Terraform/provider pins flow into the manifest. Apply epoch and new numeric ID flow to `fresh-host-boot-trail.sh` strict mode, existing readiness/probe readers, volume/attachment readback, exact inventory comparison, retained-root-disk record, and the 28/10 parity census. Recovery classification flows from apply log + complete fresh live server/volume inventory + assignment/mount/writer reads to the existing-battery selector and a new authorized plan.

**Mutation matrix:**

| Mutation | Expected |
|---|---|
| Use predecessor `boot_id`, hostname alone, missing new numeric server ID, `latest`, or standby/web-class render for web-1 | RED / UNRESOLVED — identity/config not proven |
| Report `formatted`, changed passphrase, wrong volume/mapper, or any inventory path/type/size/hash mismatch | RED — host remains drained |
| Accept “inventory not below baseline” or start writers/containers before sentinel readback | RED — exact-inventory violation |
| Omit retained root-disk ID/state/size/image/attachment/purpose/disposition or claim secure erasure | RED — accountability/legal evidence missing |
| Classify absent from `.configuration`, hostname, stock, or pinned-ID list alone, or while assignment/mount/writer state is unknown | RED — declaration/stock is not live state |
| Use historical parent/LKG with the new arm without a coherent post-prerequisite pair or byte-compatibility proof | RED — recovery coherence violation |
| Skip Q/F/R for destructive recovery, retry F after uncertain readback, or automatically destroy again after verification failure | RED — explicit classification and new authorization required |
| Reuse web-2 host key/boot ID/server ID/inventory/serve row for web-1, or reuse provider semantics on a different identity tuple | RED — evidence substitution |
| Missing provisioner/parity/boot/mapper/inventory/root-disk/live API evidence | UNRESOLVED — never healthy, absent, or serve-eligible |

### Guard 3 — Fail-closed freeze, workspace, management, and connector gate

**Property.** No weight change or destroy occurs until continuous fail-closed freeze/pause, drained sessions/connections/leases, fleet-wide zero-unflushed proof, reviewed management failover, and every committed connector holder's fresh identity/health evidence pass.

**Assembly.** Every entry route registers before its gate and releases in `finally`; `exemptConfigured=false` and positive refusal controls are mandatory. Every generation on both hosts flows through dirty/pending/lease/replication census. Cloudflare connections flow through committed lock and holder identity elimination; Better Stack rows flow through exact fractional trailing-16-minute per-holder unions. Reviewed `ssh.`/`deploy.` failover and authenticated surviving-target checks precede Q. Exact stock/placement/attachment reads and manifest approval flow through the final gate.

**Mutation matrix:**

| Mutation | Expected |
|---|---|
| Require `agent_sessions_live=0` in Q1 instead of draining in Q2 | RED — incorrect phase ordering |
| Flag read error/fallback, synthetic exemption, invalid count mapped to zero, stale/missing/malformed row, exempt pass, or untracked start | UNKNOWN/HOLD — never allow or treat as zero |
| Dirty worktree, lock/temp artifact, pending backup/overlay, active write lease/session, open connection, or replication backlog | RED — zero-unflushed/drain not proven |
| Sole live connector, unreadable/stale holder ID, holder missing from union, or summed overlapping counts | RED / UNRESOLVED — identity/service not proven |
| Q starts before reviewed management failover and authenticated bastion/web-2 deploy/registry readbacks | RED — management-plane prerequisite missing |
| Stock/placement/attachment read is stale or unavailable | RED — point-in-time proof missing |
| Production command/triggering merge lacks its own verbatim approval and same-turn terminal watch | RED — no mutation/dispatch |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Then narrow `webhook.service` to `-ip 127.0.0.1` (keeping the `soleur-wait-ready port 9000` readiness gate) and update the firewall deny tests." | Separate later listener/records PR, not this prerequisite | mapped — deliberately sequenced after exact replacement evidence; no listener edit here |
| 2 | "A web-1 REbirth strands it." | Problem Statement, singleton Q → F(detach) → R candidate, target allowlist, boot/recovery contracts | mapped |
| 3 | "Make the attachment `for_each` over the host that currently owns `/workspaces`, so it moves with a rebirth instead of dangling." | Alternative considered; explicit singleton identity | descoped — operator scope |
| 4 | "Add it to the birth fan-out conditionally — only when `web_host_key == web-1`." | Generic birth remains refused; only inferred web-1-specific recovery create safety arm | descoped — operator scope |
| 5 | "Refuse a web-1 rebirth outright while the attachment is web-1-bound, and route it through an explicit runbook." | Current refusal retained until compliant Q/F/R proof and reviewed runbook exist | mapped |
| 6 | "Let's plan and replace the server then if it's needed" | Entire phased plan and exact-manifest authorization checkpoints | mapped — planning authorized; implementation and every production command still need separate approval |
| 7 | Preserve readiness, existing TLS client transport, `DENIED_PORTS = (9000, 9443)`, and `disclosed_as: "not-publicly-claimed"` | Boot contract, later listener PR, Encryption Posture, Non-Goals | mapped |
| 8 | Do not make public security/PQ claims, edit legal documents, change alert SQL, or authorize a second production apply | Non-Goals, Observability, Encryption Posture, authorization gates | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Immutable web-1 replacement and LUKS preservation | "A web-1 REbirth strands it." and "Let's plan and replace the server then if it's needed" | asked |
| Singleton Q → F(detach) → R candidate | "Refuse a web-1 rebirth outright while the attachment is web-1-bound, and route it through an explicit runbook." | inferred — CTO-ruled candidate, not operator-specified; operator selected the singleton scope |
| Attachment `for_each` and generic conditional birth | Original asks 3 and 4 | descoped — operator scope |
| Web-1-specific recovery create | — | inferred — safety arm only; generic birth remains refused |
| Management failover before Q and pre-staged host-key order | — | inferred — CTO ruling; separate prerequisite vehicles |
| Fail-closed Q1–Q4, five evidence boundaries, manifest identity, phase/command recovery | — | inferred — CTO ruling and sole-copy/user-impact requirements |
| Existing batteries/readers and reusable `web1-host-replace.yml` | — | inferred — simplification ruling and caller byte ceiling |
| Discoverability baseline 122→123 | — | inferred — one genuine credential declaration; declaration count only, not AC11 proof |
| #14419 separate tooling repair | — | inferred — CTO rejected the first override and required a separately scoped P1 vehicle |
| Maximum-11-file listener/records cap | — | CTO Re-scope Item 4, 2026-12-18 — settled; not reopened |

### Split Assessment

- Subsystems touched by the future prerequisite: 5 — `apps/web-platform`, `.github`, `tests`, `knowledge-base`, `plugins/soleur`.
- Recommendation: **split by dependency, not convenience.** #14419 tooling repair, replacement prerequisite, management failover, host-key capture, and maximum-11-file listener/records PR remain independent. Never combine replacement and narrowing.

## Open Code-Review Overlap

- **#2197 (billing/rate-limiter and Sentry breadcrumbs):** acknowledged. This plan does not change those counts or billing/rate-limiter files; re-check before any later count change.
- **#13854 (graded apply and workflow-level keys):** directly applicable. The new callee must have exactly one graded apply line per sanctioned phase, `applyLineViolations` must evaluate every such line, and every host-creating workflow must refuse workflow-level `defaults:` and env keys outside the closed set. Existing parity suites require second-apply and workflow-level-key mutants.
- **#14397 (jump-holder flip):** acknowledged as a different vehicle, not folded in. Re-read its state and live jump holder before any replacement because `tunnel.tf` and `web-hosts-generic.test.sh` may conflict semantically as well as textually.
- **AP-024 architecture advisory:** taste item — keep read-only verification separate from LB/DNS/host-key actuation and their credentials/steps.

## Acceptance Criteria

### Planning and Evidence

- [ ] **AC0 — Planning-head integrity:** discoverability baseline is 123 with PLACEMENT/TRUTH/NO-SUBSTITUTE provenance, targeted G1 passes on the exact head, and no production file or command is authorized by the planning diff. Baseline 123 counts declarations only and does not prove AC11.
- [ ] **AC1 — Fresh identity and evidence:** old server/volume/web-2/placement IDs, historical parent SHA/LKG digest, current stock, committed holders, and per-holder health unions are re-read and bound to exact timestamps/run IDs. A coherent post-prerequisite config/image identity tuple is required before recovery; empty/stale evidence is unresolved.
- [ ] **AC2 — Provider semantics:** a real, separately approved disposable Hetzner populated-LUKS rehearsal on the exact identity tuple proves continuous freeze, drain before weights, clean writer stops, fail-closed holder census, sync/unmount/cryptclose, actual off, F detach/unassigned/protection readback, R same-ID reattach within 300 seconds, primary mapper/cipher/keysize/escrow, exact inventory, and wire-level effective no-automount/no format/no automatic mount. Synthesized fixtures and web-2's dissimilar attachment cannot satisfy this gate. Failure rejects Q/F/R; no alternative is improvised.
- [ ] **AC3 — Fail-closed freeze and drained work:** Q1 does not require agent zero; Q2 drains existing sessions/connections/leases with weights unchanged; B1 proves fleet-wide zero unflushed immediately before one atomic Q3 weight apply. Every error/fallback/stale/missing/malformed/exempt/untracked condition is UNKNOWN/HOLD. Restoration re-proves zero web-2-owned work at B4/B5.

### Plan and Replacement

- [ ] **AC4 — Exact plan and manifest allowlists:** Q/F/R/verification saved plans independently pass exact address/action/attribute grading with physical IDs and create-time placement `1739811`. The workflow recomputes the approved canonical manifest digest. No direct argv, ungraded apply/command, persistent dedupe store, or saved-plan reapply occurs.
- [ ] **AC5 — Sole-copy preservation:** volume `106443278`, passphrase, header, and escrow remain unchanged; F explicit detach/unassigned readback precedes R; R creates only onto the same volume/new server with `prevent_destroy=true`, `automount=false`, and no additional detach. Effective no-automount/no format/no automatic mount is proven by wire/behavior, not HCL alone.
- [ ] **AC6 — Ordered availability and management correctness:** reviewed management failover and authenticated surviving-target checks precede Q; web-2 read-only service refuses new sessions/write leases/deploys/writers; every transition keeps at least one healthy origin; active-LB precedence and retained proxied A-record fallback are proven without LB disable; reserved restoration-window connection refusal is not implied.
- [ ] **AC7 — Strict new-instance and exact-inventory proof:** exact post-prerequisite config/merge SHA, source/rendered template SHA256, app image digest, numeric Hetzner image ID before/after create, provider pins, apply epoch, new server ID, host name, and `boot_id` prove primary existing-mapper render, `luks_arm=opened`, exact mapper/cipher/keysize/escrow, no format, exact pre/post inventory, sentinel before writers/containers, same-volume attachment/protection, placement membership/spread, and complete 28/10 parity before serve.
- [ ] **AC8 — Host-key and retained-root-disk safety:** pre-staged non-dial boot, off-host key/fingerprint emission, read-only `ADMIN_IPS` comparison, reviewed pin PR with trigger containment, concluded merge, fresh freeze revalidation, authenticated pinned dials/parity, then serve; no TOFU/ad-hoc parity. Old root disk retention is recorded with ID/state/size/image/attachment/purpose/disposition and no secure-erasure claim.

### Recovery and Closure

- [ ] **AC9 — Phase/command recovery state machine:** `(phase, command_index, last_success_marker, fresh_live_state)` classifies absent, tainted, F readback failure, destroy/create partial failure, and verification failure. Any failed command terminates the entire dispatch; `always()` jobs are read-only classification/notification only. Unknown is HOLD, never absent-create. Absent-create requires complete fresh live inventory, unassigned/protected volume, no mount/writers, coherent post-prerequisite evidence, and Q/F-equivalent proof.
- [ ] **AC10 — Trigger, manifest, and authorization containment:** every trigger is enumerated, independent releases are explicitly sequenced to concluded success, every mutation/triggering merge has new verbatim approval and same-turn terminal watch, and crash/timeout/lost runner/uncertain result requires new attempt-1 recovery linked to the prior run. Skip markers, mutexes, and immutable evidence are not atomic exactly-once claims.
- [ ] **AC11 — Observability and freshness:** every new signal has an existing-reader extension and synthetic positive control through the actual no-SSH path with detection/readback, otherwise `uncovered=HOLD`; per-holder trailing-16-minute unions are complete, counts are not summed, fractional boundaries include latest rows, and #14409/#14367 qualifications remain visible.
- [ ] **AC12 — Records and qualifications:** future implementation explicitly supersedes conflicting `web-host-replace.md` re-dispatch/replacement and `betterstack-log-query.md` older holder-verdict guidance; ADR amendments match the actual sequence. Existing public-LUKS disclosure conflict is recorded without legal/ledger edits; deferred alert prose is not claimed complete.
- [ ] **AC13 — Verification coverage:** existing web-host replace/birth/stock/LB batteries plus new plan-attribute, manifest, duplicate/crash/stale-approval, partial-boundary, recovery, failure-injection, session/lease-drain, exact-inventory, root-disk, provisioner-parity, trigger, and containment cases pass or are explicitly unrun. No parallel recovery suite, generic collector, mock-green, or synthesized substitute for real proof.
- [ ] **AC14 — Scope separation:** #14419, replacement prerequisite, management failover, host-key capture, and later maximum-11-file listener/records PR remain separate. Listener starts only from exact evidence-complete handoff; any textual/semantic rebase conflict is HOLD with no automatic resolution; no combined replacement/narrowing apply occurs.
- [ ] **AC15 — Delayed qualified closure:** `Ref #14081` remains open until every required post-replacement and listener-owned runtime verification has fresh green evidence bound to exact merge/apply/replace/release run IDs and every holder. Listener merge/apply/release/dispatch/triggering merge needs new approvals. No public security/PQ/loopback/pinned-CA/universal-encryption claim, legal-document edit, alert-SQL change, or residual-removed-live claim is made without runtime proof and claim review.

### Non-Functional Requirements

- [ ] Caller and new callee remain below workflow byte ceilings; the caller's 27,063-byte re-arm and 30,063-byte ceiling headroom are re-measured after future edits.
- [ ] No new persistent store, connection, recipient, retention surface, alert SQL, legal-document/canonical-ledger edit, or public claim is introduced; existing disclosures and required `not-publicly-claimed` fields remain accurately scoped.
- [ ] CPO/user-impact/GDPR review is complete for `single-user incident`, including active sessions/leases, apex visitors, recovery, and G1 second-order surfaces. Current sign-off is withheld.
- [ ] Evidence retention/redaction/crash consistency, incident roles, maintenance/communication/on-call ownership, tested data recovery/restore or explicit risk acceptance, server type/cost/HA, any third LB endpoint, and current costed rehearsal cap are approved before production.

### Quality Gates

- [ ] Targeted G1, Guard Contract, technical-ruling, frontmatter, workflow YAML, Terraform format/validation, shell syntax/ShellCheck policy, citation/diff checks, and all targeted existing/new suites pass on the exact head. Markdown lint is reported unrun unless a runner becomes available.
- [ ] CTO, SpecFlow, user-impact, and required domain reviews complete on the corrected pushed head; all P1 findings are resolved before any implementation or production command. Unavailable TypeScript seat is recorded exactly, not claimed as reviewed.
- [ ] Every later production/cloud-mutating command and triggering merge is shown verbatim with manifest digest/evidence bundle, receives new explicit approval immediately before execution, and is watched through terminal state in the same turn.

## Domain Review

**Domains relevant:** engineering, operations, legal, product, finance, support, marketing. Sales has no direct pipeline motion; no UI surface is present.

### Engineering (CTO)

**Status:** HOLD — controlling 12-item conflict ruling received; corrected head requires re-review.
**Assessment:** singleton Q → F(detach) → R remains only a candidate. Compliant execution channels, fail-closed Q1–Q4, five boundaries, manifest identity without persistent dedupe, phase/command recovery, exact identity/inventory/root-disk evidence, management failover, host-key ordering, existing batteries/readers, signal coverage, and listener handoff are mandatory. Current evidence is insufficient for implementation or production.

### Operations (COO)

**Status:** HOLD.
**Assessment:** compliant guest-quiescence channel and off-host controls are absent; management failover is not landed; current runbooks contain conflicting re-dispatch/replacement and older holder-verdict guidance; incident roles, maintenance window, on-call ownership, safe holding/abort/unpause criteria, and recovery/communication approach remain unresolved.

### Legal (CLO + GDPR Gate)

**Status:** conditional pass limited to read-only/design/synthesized work; implementation and production HOLD.
**Assessment:** before production require Art. 32-commensurate tested data recovery/restore or explicit risk acceptance; fail-closed mapper backing for every write path; old/new ID/run accountability including retained root disk versus preserved volume; no secure-erasure claim; fresh web-2 traffic/owner classification and any required counsel review; evidence redaction/minimization/retention review; DSAR/erasure continuity; and final-diff/pre-dispatch compliance review. Existing public-LUKS disclosures require reconciliation before external reuse. No legal-document or canonical-ledger edit is authorized.

### Product (CPO)

**Status:** sign-off WITHHELD; production and implementation HOLD.
**Assessment:** `single-user incident` is correct, but AC0–AC15 are unchecked; sole-copy recoverability, user-impact artifact/vector pairs, maintenance/communication approach, and legal/support reviews remain open. Read-only research, design, and synthesized work may continue only within existing approvals; this is not sign-off for implementation or production.

### Finance (CFO)

**Status:** HOLD.
**Assessment:** no approved rehearsal resource-hours/spend cap/cleanup budget or reconciled current expense baseline exists. Historical invoice-unverified rates and the illustrative disposable estimate are not current quotes or suitability evidence. Server selection and recurring/one-off costs remain unapproved; existing cost records are stale.

### Support (CCO)

**Status:** HOLD.
**Assessment:** no concrete deduplicated action-required destination, incident commander/owners, approved user messages/update cadence, or phase-specific safe holding/abort/unpause criteria exists. Runbooks require explicit supersession in the future implementation PR; no-SSH actionable evidence remains incomplete.

### Marketing (CMO)

**Status:** HOLD.
**Assessment:** draft PR title/body requires correction; public-repository evidence needs redaction/minimization and claim review; existing public-LUKS wording conflicts with broad `not-publicly-claimed` phrasing. No launch motion or new public security/PQ/loopback/pinned-CA/universal-encryption claim is authorized.

### SpecFlow and User-Impact Review

**Status:** reviews received on `62aae057b4`; corrections required and sign-off withheld on the corrected head.
**Assessment:** add and re-review active-session/lease, apex-visitor, recovery, and G1 second-order artifact/vector pairs. Workflow changes require SpecFlow even though Product/UX tier is NONE.

### Plan Review Panel

**Status:** earlier architecture, simplification, SpecFlow, user-impact, COO, CFO, CCO, CMO, CPO/CLO/CTO reviews recorded on `62aae057b4`; corrected-head re-review required.
**Mechanical findings applied:** singleton scope, compliant channels, Q1–Q4, five boundaries, manifest/no-persistent-store, phase/command recovery, exact identity/inventory/root disk, management failover, host-key order, existing batteries/readers, signal coverage, listener handoff, settled cap, and lint corrections.
**Taste findings recorded:** AP-024 separates read-only verification from LB/DNS/host-key actuation and their credentials/steps.
**Unavailable seat:** `Unknown agent: engineering/review/typescript-reviewer`.
**Sharp edges:** required 425-line catalogue pass completed on the prior head; all 33 external URLs returned HTTP 200 and internal `knowledge-base/` Markdown citation check found no broken references. Re-run affected checks on the corrected head.
**Operator holds:** all implementation, real disposable rehearsal, production/cloud mutation, recovery, triggering merges, management-outage alternative, restoration-window traffic refusal, server type/cost/HA, third LB endpoint, holder/#14397 changes, retained-root-disk deletion/sanitization, and external claim reuse.

## Test Scenarios

### Acceptance Tests (RED phase targets)

- **TS1 (`unit`):** Given an R plan with an extra web-2, DNS, LB, tunnel, or provisioner change, wrong physical ID/placement, empty/malformed `resource_changes`, a second graded apply line, or workflow-level keys outside the closed set, when existing phase/workflow graders run, then each refuses before apply.
- **TS2 (`unit`):** Given Q changing weights before Q1/Q2/B1, Q1 requiring agent zero, F with anything other than singleton attachment `["delete"]` using `removed { lifecycle { destroy = true } }`, or R with attachment delete/update/additional detach/`shutdown_before_deletion=true`/missing create-time placement, when phase graders run, then each refuses.
- **TS3 (`unit`):** Given volume deletion/format/passphrase rotation, wrong volume/mapper, manifest digest mismatch, direct argv/interactive diagnosis, persistent dedupe, duplicate command, stale approval, or F/R digest reuse, when identity/manifest/channel guards run, then each refuses with the intended reason.
- **TS4 (`integration`):** Given populated synthesized LUKS fixtures with sentinel content and exact inventory hashes, when existing-battery Q/F/R rehearsals run, then fixtures exercise refusal assertions, positive controls, readback shapes, F unassigned/protection, R same-ID reattach, primary mapper/cipher/escrow, exact inventory, and every failure boundary. Actual off, wire-level automount, no format/mount, and provider timing remain UNVERIFIED until separately approved disposable proof.

### Regression and Edge-Case Tests

- **TS5 (`integration`):** Given flag error/fallback, exemption, invalid count, stale/missing/malformed reporter row, exempt pass, untracked start, dirty work, pending backup/overlay, active lease/session/connection, or replication backlog, when freeze/census gates run, then they emit UNKNOWN/HOLD or refuse and never map errors to zero.
- **TS6 (`integration`):** Given sole live connector, stale/missing holder ID, holder absent from trailing union, summed counts, or fractional-boundary latest rows, when identity/evidence gates run, then they refuse/mark inconclusive and include the exact window.
- **TS7 (`integration`):** Given predecessor `boot_id`, missing server ID/epoch, `latest`/standby render, `formatted`, wrong volume/mapper, inventory path/type/size/hash drift, missing sentinel/root-disk record, or reused web-2 evidence, when strict boot evidence is graded, then the host does not serve.
- **TS8 (`integration`):** Given absent, tainted, F detach/readback mismatch, destroy-landed/create-failed, R partial server/NIC/attachment/firewall failure, verification failure, duplicate/crash/timeout/lost-runner/stale-approval fixtures, when existing-battery recovery selectors run, then every failed command terminates the dispatch, unknown remains HOLD, absent-create requires complete fresh live inventory and Q/F-equivalent proof, and every destructive arm re-enters applicable Q/F/R with new linked attempt-1 approval.
- **TS9 (`integration`):** Given unhealthy web-2, zero healthy origins, weights changed before B1, premature web-1 serve, missing parity, live web-2-owned work during restoration, failed continuity probe, stale apex, fallback/direct traffic, or weight-0-only fallback evidence, when pool/recovery gates run, then they keep new web-1 drained and refuse serve/restore/unpause pending a newly approved healthy-target plan.
- **TS10 (`integration`):** Given every trigger path, a release starting before required apply evidence, skip markers without concluded success, or an `always()` job attempting mutation after failure, when ordering/terminator guards run, then they refuse; `always()` jobs perform read-only classification/notification only.
- **TS11 (`integration`):** Given each new observability signal without an existing-reader extension or synthetic positive control through the actual no-SSH path, when coverage is graded, then it is `uncovered=HOLD`; detection and readback must both fire for covered signals.

### Integration Verification (for later separately approved QA/postmerge)

- **TS12 (`e2e` — `pyramid-justified: only real disposable Hetzner can prove provider behavior on the exact identity tuple`):** after new verbatim approval and a costed envelope, a disposable populated-LUKS rehearsal proves wire-level effective no-automount/no format/no automatic mount, actual off, F/R behavior, 300-second attachment timing, exact identity/inventory/root-disk evidence, and boundary failure injection. No rehearsal is authorized now.
- **TS13 (`e2e` — `pyramid-justified: only separately authorized real Q/F/R execution can verify the production transition after disposable proof`):** given every prerequisite and per-command approval, Q1–Q4/B1/B2, F, and R hold exact plan/manifest allowlists; partial/uncertain results terminate dispatch and require fresh classification.
- **TS14 (`e2e` — `pyramid-justified: only separate real LB/DNS/release mutations and live reader evidence can prove the end state`):** B3 origin repoint, separate apex update, B4 weight restoration, separate final release, B5 readback, and separate unpause preserve active-LB/fallback/direct-traffic evidence, served SHA, exact inventory, and holder health before listener handoff.
- **TS15 (`e2e` — `pyramid-justified: only listener-owned runtime verification can close the later narrowing`):** after a new separately approved listener vehicle, readiness, denied ports, existing TLS transport, runtime bind, holder evidence, and records qualify AC15; this replacement plan does not execute or authorize that listener work.

## Success Metrics

- Zero unapproved address/action/attribute/manifest changes; zero direct argv/interactive shortcuts; zero volume format/rekey/new-volume operations; zero production/cloud mutations without new verbatim approval and same-turn terminal watch.
- Zero fail-open freeze conditions; zero unflushed work/open sessions/connections/live write leases at required boundaries; zero healthy-origin gaps; zero evidence reuse across B1–B5 or web-2→web-1 identity substitution.
- Exact inventory path/type/size/hash match and retained-root-disk accountability before serve/closure; complete 28/10 parity and reviewed host-key pins.
- Every recovery case selects the justified arm from fresh live evidence; unknown remains HOLD; no whole-PR revert, automatic second destroy, old-IP restoration, saved-plan reapply, or stale-apex safety claim.
- Every new signal has existing-reader and positive-control coverage or remains `uncovered=HOLD`; real disposable proof and listener-owned runtime evidence exist before their respective closure gates.

## Dependencies & Prerequisites

- #14419's independent root-containment repair is not conflated with this infrastructure design and remains unimplemented.
- Q/F/R depends on compliant execution channels, continuous fail-closed freeze/drain, actual off through a sanctioned workflow, explicit F/unassigned readback, real disposable effective-no-automount proof on the exact identity tuple, zero-unflushed work, coherent post-prerequisite recovery evidence, exact inventory/root-disk records, management failover, host-key pins, provisioner parity, and split-phase failure-injection rehearsal.
- Server type/cost/HA, jump/tunnel-holder changes and #14397 handling, every irreversible/production/cloud-mutating command, any third LB endpoint, restoration-window traffic refusal, data-recovery risk acceptance, retained-root-disk deletion/sanitization, maintenance/communication approach, and external claim reuse remain reserved. CPO/user-impact sign-off is withheld; COO/CCO/CFO/CMO are HOLD; CLO is conditional only for read-only/design/synthesized work.
- #14409 exact runtime bind/readiness and #14367 compiled-CA/peer-target qualifications remain open and limit closure claims.
- Current runbooks conflict with the corrected design and require explicit supersession only in the future implementation PR; no runbook edit is made in this correction.

## Risk Analysis & Mitigation

1. **Sole-copy data loss:** detach/format/rekey/wrong attachment/root-disk fallback can destroy the only workspace copy. Mitigation: same-volume ID, no format/rotation, fail-closed mapper backing, tested restore or explicit risk acceptance, exact inventory/sentinel, and drained host until readback.
2. **Provider semantics mismatch:** Q/F/R may not behave as assumed; HCL `automount=false` and ACPI/off polls are insufficient. Mitigation: exact-tuple disposable wire/behavior proof and fail-closed readbacks; synthesized evidence cannot close this risk.
3. **Destroy-before-create stock, placement, or coherent-image failure:** old host is destroyed and create/recovery fails. Mitigation: fresh stock/placement/membership reads, coherent post-prerequisite identity tuple, complete live-inventory recovery classification, and new authorized plan.
4. **Active writers/sessions/leases/unflushed work:** replacement destroys uncommitted work or routes to the wrong lease owner. Mitigation: fail-closed Q1, Q2 drain with weights unchanged, B1 immediately before one atomic weight apply, numeric host/lease-generation census, and B4/B5 restoration proof.
5. **Management-plane or host-key mistake:** `ssh.`/`deploy.`/registry routes go dark or reach the wrong host; TOFU/ad-hoc parity bypasses review. Mitigation: separate failover-before-Q, authenticated surviving-target checks, pre-staged off-host fingerprints/reviewed pins/concluded merge/fresh revalidation.
6. **LB/stale-apex/fallback outage:** origin repoint leaves zero healthy origins or apex/fallback targets the destroyed old IP. Mitigation: separate origin/apex mutations with B3 proof/readback, active-LB precedence and retained proxied fallback proof without LB disable, post-apex censuses, and newly approved healthy-target recovery.
7. **False identity/readiness/inventory/provisioner evidence:** predecessor rows, hostname, “not below baseline,” or missing parity make a new host appear ready. Mitigation: exact identity tuple + strict `boot_id`, exact path/type/size/hash inventory, sentinel before writers, retained-root-disk record, and complete 28/10 parity.
8. **Trigger/release/manifest race or crash:** independent workflows or uncertain results duplicate/apply out of order. Mitigation: enumerate triggers, one active manifest/one command at a time, digest recomputation, attempt-1/refresh-plan/no-reapply, entire-dispatch terminators, UNKNOWN/HOLD, and new linked recovery approval.
9. **Evidence freshness/window/observability errors:** overlapping/fractional rows or missing positive controls hide sessions/failures. Mitigation: exact fractional windows/per-holder unions, existing-reader extensions, synthetic no-SSH positive controls with detection/readback, and `uncovered=HOLD` otherwise.
10. **Scope/claim creep:** tooling fix, management failover, host replacement, host keys, and listener narrowing become one risky apply or public overclaim. Mitigation: separate vehicles, settled listener cap, public-repo redaction/claim review, existing public-LUKS conflict reconciliation, and no legal/ledger/alert edits here.

## Resource Requirements

- **Engineering:** future Terraform/workflow/shell/test implementation, provider-source verification, synthesized existing-battery rehearsals, and corrected-head review. No implementation is authorized now.
- **Infrastructure:** exact-type/location stock and placement capacity for the reserved server selection; no new vendor or third LB endpoint is proposed.
- **Evidence:** read-only Hetzner/Cloudflare/Sentry/Better Stack/GitHub Actions channels and the reviewed `ADMIN_IPS` host-key path; no interactive host diagnosis shortcut.
- **Time:** management failover, host-key review, strict boot/verification, maintenance/communication planning, and soak are explicit delays, not a same-day failover shortcut. No maintenance window is authorized.
- **Costed disposable-rehearsal envelope — planning illustration only:** historical invoice-unverified ledger rates put `cx33` at €8.49/~$9.17 monthly and `cpx22` at €19.49/~$21.05 monthly, a +€11/~$11.88 monthly delta despite half CPU/RAM. An illustrative disposable `cpx22`+IPv4+20 GiB estimate was €21.134/~$22.83 monthly, about $0.031/hour, $0.75/24 h, or $2.25/72 h using 730 hours, excluding tax, snapshots, egress, and cleanup residue. These are not current quotes or suitability evidence. CFO must reconcile current ledger/invoices and approve resource hours, spend cap, and cleanup budget before any rehearsal; no cap is approved now.

## Future Considerations

- Reuse the verified phase/evidence pattern for later cattle hosts only after separate roster review; web-1's singleton LUKS and holder topology must not be generalized silently.
- Re-evaluate server type/cost/HA and placement spread after measured replacement evidence, without treating `available=true` as reservation.
- Keep #14409 runtime bind/readiness and #14367 compiled-CA/peer-target work independent; any new probe/gate requires its own dark-launch evidence.
- Revisit older Better Stack holder verdict only with a fresh ruling for current topology.
- Failback of management routes to new web-1 and retained-root-disk disposition are later separately reviewed transitions, never automatic.

## Documentation Plan

- Future implementation amends ADR-148/119/263/327/346 with the reviewed sequence, preservation, identity, holder, and recovery constraints; it must not record Q/F/R as proven before gates pass.
- Future implementation updates `web-host-replace.md` and `betterstack-log-query.md`, explicitly superseding conflicting re-dispatch/replacement and older holder-verdict guidance.
- This correction records evidence/errors in `research-insights.md`, `decision-challenges.md`, `tasks.md`, `session-state.md`, and the workflow-issues learning file. No legal document, canonical ledger, alert SQL, application, infrastructure, or workflow file is edited now.

## References & Research

### Internal References

- Issues: #14081, #6964, #14409, #14367, #14419; related jump-holder vehicle #14397.
- Research log: `knowledge-base/project/specs/feat-one-shot-14081-web1-immutable-replacement/research-insights.md`.
- Rulings: `knowledge-base/project/specs/feat-one-shot-14081-web1-immutable-replacement/decision-challenges.md`.
- Architecture: ADR-148, ADR-119, ADR-263, ADR-327, ADR-346, ADR-068, ADR-099, ADR-173.
- Runbooks: `knowledge-base/engineering/operations/runbooks/web-host-replace.md`, `betterstack-log-query.md`, `bastion-host.md`.
- Existing test libraries: `tests/scripts/lib/` web-host replace/birth/stock/LB gates and their existing batteries.

### External References

- Terraform `removed` blocks and `prevent_destroy`: [Terraform resource syntax](https://developer.hashicorp.com/terraform/language/resources/syntax) and [lifecycle meta-arguments](https://developer.hashicorp.com/terraform/language/meta-arguments/lifecycle).
- Hetzner Cloud API and hcloud-go server/volume attachment implementations: [Hetzner Cloud API](https://docs.hetzner.cloud/) and [hcloud-go](https://github.com/hetznercloud/hcloud-go).
- Cloudflare Load Balancing: [Cloudflare Load Balancing documentation](https://developers.cloudflare.com/load-balancing/).
- Better Stack ClickHouse SQL access: [Better Stack logs documentation](https://betterstack.com/docs/logs/).

### Related Work

- PR 1 #14307 and PR 2a #14349 — terminator staging and peer client TLS cutover.
- Sibling draft PR #14408 — independent maximum-11-file listener/records scope and delayed-closure policy.
- Draft PR #14414 — this corrected planning vehicle; title/body must not claim the #14419 tooling fix is complete.
- #14419 — separately scoped worktree-root containment repair.
- Runs `50116132731`, `50339713894`, `50364487933`, `50365193977`, and `50545222131` — historical forward terminator, authenticated application, LKG release/deploy, and connector census evidence respectively; none authorizes new mutation.
