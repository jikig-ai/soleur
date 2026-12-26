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

**Updated 2026-12-22 — operator governance rulings recorded; NON-DESTRUCTIVE PREREQUISITES AUTHORIZED FOR BUILD, PRODUCTION AND CLOUD MUTATION HOLD.** The operator settled the singleton scope and descoped the original attachment `for_each` and generic conditional-birth requests. Q → F(detach) → R remains only the CTO-ruled/inferred candidate, not an operator-specified or authorized sequence. On 2026-12-22, the operator approved the planning direction and authorized starting implementation of the **non-destructive prerequisite vehicles first** (`web1-freeze-admission-prerequisite`, management failover, host-key automation/containment, and Vehicle #2 code/tests including `web1-host-quiesce.yml` without production dispatch) while keeping all live cloud/production mutations on HOLD, and resolved six reserved governance decisions: server size held undecided until live replacement; €10 not-to-exceed rehearsal cap (max 72h wall-clock, conditioned on expense-ledger reconciliation first); 0 external accounts confirmed (2026-12-22 non-PII check: 23 active, 0 new since Dec 9), tested personal-data restore mandatory (no Art. 32 risk-acceptance waiver), and old root disk retained for separate legal-reviewed cleanup; founder (Jean) assigned sole owner for incident/support/on-call/DSAR-deadline roles with one dedicated GitHub `action-required` issue as the deduplicated destination and bounded Mon–Fri CET drain-window connection refusal authorized for planning; and zero external reuse of operational details or security-posture wording.

This plan designs a compliant immutable web-1 replacement prerequisite so a later, independent listener/records change can narrow the webhook without an in-place production edit. It preserves `soleur-wait-ready port 9000 webhook_bound || exit 1`, `DENIED_PORTS = (9000, 9443)`, the existing TLS client transport, the sole-copy LUKS volume and passphrase, and `disclosed_as: "not-publicly-claimed"` only for genuinely new posture claims. Existing public LUKS disclosures are not rewritten or denied.

Six vehicles remain separate:

1. **#14419 (MERGED 2026-12-23 via PR #14575 at exact merge SHA `8fd0813cb2d7efb374feea54bb087c3a60ef9d2c`, deployed live as `v0.477.1`, `ADR-353`, `#14419` CLOSED):** the complete worktree-root resolver, physical-containment, degradation, ownership, and adversarial-matrix repair.
2. **This replacement prerequisite:** web-1-specific Q/F/R gates, the justified reusable `web1-host-replace.yml`, the separately reviewed Q4 guest-quiescence workflow `web1-host-quiesce.yml`, existing-battery extensions, and documentation. It does not narrow the listener; non-destructive code/test build is authorized by the 2026-12-22 operator direction without any live dispatch or production mutation.
3. **`web1-freeze-admission-prerequisite` (MERGED 2026-12-23 via PR #14565 at exact merge SHA `4e09dd722d3d7679e902dd8a3faa91a9ceb3b159`, tag `web-v0.476.0`):** the separate application vehicle owning fail-closed flag reads, exemption removal, entry-route registration/`finally`, session admission/router/lease census, tests, and observability. Its exact merge SHA `4e09dd722d3d7679e902dd8a3faa91a9ceb3b159` feeds Vehicle #2's replacement identity tuple; it is outside replacement and listener scope.
4. **Management failover (MERGED 2026-12-24 via PR #14592 at exact merge SHA `4fba183cd36639db7d4c0948fab7de264977e089`, tag `v3.465.9`, non-destructive prerequisite; live `workflow_dispatch` HOLD):** the separate reviewed vehicle for `ssh.`, `deploy.`, and the pre-Q healthy retained proxied apex/fallback transition, including strict connector census, RFC 8785 command manifest, saved-plan/readback gates, partial-failure classification, and manual-only `.github/workflows/web1-mgmt-failover.yml`.
5. **Host-key capture (MERGED 2026-12-26 via PR #14684 at exact merge SHA `f791b0b2f9c8ef6913c9c76ccf0cec05ba238e88`, non-destructive prerequisite; live `workflow_dispatch` and pin-PR mutation HOLD):** the separate non-dial automation, off-host ECDSA-P256 fingerprint emission, direct `ADMIN_IPS` comparison, reviewed pin-PR containment with live GitHub API readback, fresh post-merge freeze revalidation, authenticated pinned 28-web-1/10-web-2 parity grading with 5-axis web-2 anti-substitution, `hostkey_verify` manifest isolation, and AP-024 read-only manual workflow `.github/workflows/web1-hostkey-capture.yml`.
6. **The later listener/records PR:** the settled maximum-11-file change. It is presently a **semantic-rebase HOLD** because PR #14408 at `6716f06a19141dc0dfb584cf71a15ce616166a25` still requires listener-first/web-2-first delivery and lacks the subsequent immutable loopback-delivery path. No handoff or automatic rebase is permitted.

No apply, detach, destroy, replace, release, dispatch, triggering merge, disposable-cloud rehearsal, recovery command, implementation, or production mutation is authorized by this plan. Every later production or cloud-mutating command and triggering merge needs new verbatim approval and a same-turn watch through terminal state. Hetzner, Cloudflare, LB, and DNS mutations must use reviewed Terraform saved plans applied by sanctioned GitHub Actions; guest configuration and boot must use Terraform/cloud-init. Direct guest or vendor argv and primary interactive SSH, `docker exec`, or `journalctl` are not authorized shortcuts; only explicitly sanctioned read-only readers are permitted.

Guest quiescence, unmount, `cryptsetup close workspaces`, and shutdown require the separately reviewed sanctioned `web1-host-quiesce.yml` workflow with off-host positive controls. Until that channel exists and passes synthesized positive/negative controls, Q4 and production remain HOLD. Synthesized fixtures prove gate logic only.

**AC2 is presently unmet.** Under the CTO's follow-up ruling, disposable evidence using different physical IDs or any volume other than `106443278` is nonreusable for the production provider-semantics/identity gate and may be retained only as supplemental research. No disposable host may attach or mutate the production volume. If exact-tuple proof cannot be produced through a separately approved compliant channel without production mutation, AC2 fails and Q → F(detach) → R must be rejected rather than using production apply as initial proof. Production remains HOLD until AC2, tested personal-data restore, CFO expense reconciliation, server size selection, and live evidence are complete.

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Research Insights

### Premise Validation

- #14081, #6964, #14409, and #14367 are OPEN; scoped tooling repair #14419 is CLOSED (merged 2026-12-23 via PR #14575 at `8fd0813cb2d7efb374feea54bb087c3a60ef9d2c`, `ADR-353`). PR 1 #14307, PR 2a #14349, Vehicle #3 #14565 (`4e09dd722d3d7679e902dd8a3faa91a9ceb3b159`), Vehicle #1 #14575 (`8fd0813cb2d7efb374feea54bb087c3a60ef9d2c`), Vehicle #4 #14592 (`4fba183cd36639db7d4c0948fab7de264977e089`, non-destructive prerequisite), and Vehicle #5 #14684 (`f791b0b2f9c8ef6913c9c76ccf0cec05ba238e88`, non-destructive host-key prerequisite) are MERGED. Drafts #14408 and #14414 are OPEN. Base is `74482ae721b54d04e3b4f629c430b0e5a0dfd7ae`; rejected tooling head `5dd8c2ca88` was reverted as `e99f77feb71dcc22489c40921b0081fa6bb8dd0a`.
- Collision checks found #14408 and #14397. #14397 is a different jump-holder vehicle touching `tunnel.tf`, jump-holder tests/evidence, `web-hosts-generic.test.sh`, and ADR-327. It is not folded into this plan; holder state must be re-read before any later implementation.
- Fresh historical Hetzner reads (2026-12-19/20, re-checked 2026-12-22): web-1 server `123931471` is `cx33`/`hel1`; web-2 server `181190882` is `cpx22`/`hel1`. Live 2026-12-22 `hel1` net pricing and stock via `stock_preflight`: `cx33` (4 vCPU/8 GB, €8.49/mo net) and `cx43` (8 vCPU/16 GB, €15.99/mo net) are out of stock across EU; `cpx22` (2 vCPU/4 GB, €16.49/mo net) and `cpx32` (4 vCPU/8 GB, €29.99/mo net) are in stock in `hel1`. Per 2026-12-22 operator ruling, server size stays undecided until right before any live replacement. Web-1 volume `106443278` is attached to `123931471` with `protection.delete=true`; web-2 volume `107059048` is attached to `181190882` with delete protection false. Placement group `soleur-web-spread` ID `1739811` contained only `181190882`; web-1 placement was null. Stock is point-in-time evidence, not reservation or suitability proof. Live 2026-12-22 non-PII `auth.users` count: `23` active accounts, `0` created since `2026-12-09T11:14:47Z` (0 external accounts confirmed by operator).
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

- `soleur:typescript-node` — TypeScript is present, and no application TypeScript edit is authorized in this planning diff (`plugins/soleur/test/preflight-discoverability-test.test.ts` carries only the intentional `BASELINE_DECLARED_PROBES` `122 → 123` metadata bump). Future freeze/session/lease work in `web1-freeze-admission-prerequisite` must follow strict project config and existing discriminated-union patterns. The independent TypeScript plan-review seat ran on `d4d7392e33` (after returning `Unknown agent: engineering/review/typescript-reviewer` on the earlier OpenCode `e150f38026` pass), and its P1/P2/P3 contract corrections are applied here.
- `soleur:nextjs-react` — detector reported `stack=nextjs`, `app_dirs=apps/web-platform`, `next_bundled_docs=absent`. No route, component, Server Function, or Client Component is written in this planning diff.
- Go community coverage was checked because `apps/keyward/host/go.mod` exists and no `stack: go` agent matched. Discovery reached 3/3 registries and recommended no installation; the Go module is not part of this diff.

## Problem Statement

PR 2a moved peer clients to verified HTTPS `:9443`, but `webhook.service` still binds `0.0.0.0:9000`. The approved contract phase requires loopback, yet the running-host rule forbids an in-place edit. Web-1 cannot use the existing replacement route because its singleton LUKS attachment is hard-bound to the old server, protected by `prevent_destroy`, outside generic birth, and tied to apex DNS, load-balancer origins, tunnel holders, placement, and 28 current provisioner connections.

A naive override or attach-later sequence can detach the sole-copy volume while writers are active, strand the mapper, retain an old root disk without accountability, or leave users without a healthy origin. The current quiet-window and feature-flag implementations also fail open in ways that cannot prove a continuous freeze. The design therefore requires compliant execution channels, fail-closed evidence, exact identity/inventory/root-disk records, management failover, reviewed host-key pins, and phase-indexed recovery before any destroy.

## Proposed Solution & Delivery Sequencing

Delivery labels below are workstream labels, not recovery phase identifiers. The canonical recovery enum is defined under [Recovery State Machine](#recovery-state-machine).

1. **W0 — planning and evidence HOLD:** finish the corrected plan, review dispositions, signal/failure/ownership matrices, and synthesized test specifications. Phase 0 exit remains HOLD; no implementation or cloud mutation is authorized.
2. **W1 — separate prerequisites after approval:** land the replacement-prerequisite code/tests without dispatch; separately land `web1-freeze-admission-prerequisite`, management failover, and host-key automation/containment. #14419 remains independent.
3. **W2 — synthesized rehearsal only:** after plan approval, extend existing web-host replace/birth/stock/LB/connector batteries for Q/F/R, manifest semantics and replay refusal, crash/timeout/stale approval, duplicate command, partial boundary, and recovery classification. No cloud mutation.
4. **W3 — evidence and authorization checkpoints:** AC2 exact-tuple proof is currently absent and different-ID disposable evidence is nonreusable. Present any exact compliant manifest and evidence bundle for new approval. The cost material is a historical illustration only, not a current quote, suitability decision, or approved cap.
5. **W4 — pre-Q management stabilization:** through separate approved Terraform mutations and readbacks, move `ssh.` to bastion, `deploy.` to rehearsed read-only-eligible web-2, and retained proxied apex/fallback to that same freshly proven healthy web-2. Prove the complete existing serve-gate chain and workspace-read correctness. Land and review only host-key automation/containment before Q; new-web-1 key capture occurs after R.
6. **W5 — web-1 Q → F(detach) → R:** only if every gate, including exact-tuple AC2, is green and each exact manifest digest is separately approved, execute one command at a time through sanctioned workflows with fresh evidence and same-turn terminal watches. Otherwise Q/R remains HOLD and the candidate is rejected for production.
7. **W6 — verification, restoration, and listener HOLD:** after R, bind the read-only identity attestation, execute post-R host-key capture/parity, prove strict read-only eligibility, repoint LB under B3, move apex under a fresh package only after new-web-1 eligibility, restore under B4, fail back only `deploy.` to new web-1, run final release, collect B5, and only then consider unpause. The listener handoff remains a present semantic-rebase HOLD pending its own separately reviewed delivery correction.

## Technical Approach

### Architecture

```mermaid
flowchart LR
  M["W4 separate management stabilization"] --> F0["MGMT_FALLBACK: healthy read-only web-2 apex/fallback proven before Q1"]
  F0 --> E["Exact-tuple AC2 and identity/image/stock/placement/holder/recovery evidence — currently HOLD"]
  E --> Q1["Q1: continuous fail-closed freeze/pause"]
  Q1 --> Q2["Q2: drain write-capable work; weights unchanged"]
  Q2 --> B1["B1: connection-class proof before Q3"]
  B1 --> Q3["Q3: one atomic Terraform weight apply"]
  Q3 --> B2["B2: weight readback; authorizes Q4 only"]
  B2 --> Q4["Q4: sanctioned automated quiescence and actual off"]
  Q4 --> X["Fresh Q4-exit/F-entry proof"]
  X --> F["F: singleton attachment delete only"]
  F --> U["Unassigned readback + R pre-create manifest/approval"]
  U --> R["R: web-1 server/NIC/firewall + same-volume attachment create"]
  R --> I["soleur.identity_attestation.v1 — read-only evidence"]
  I --> HK["Post-R non-dial host-key emission, reviewed pin, revalidation, parity"]
  HK --> D["Strict read-only eligibility, exact inventory, and 28/10 parity"]
  D --> B3["B3: authorizes LB origin repoint only"]
  B3 --> L["LB origin repoint + readback"]
  L --> AP["Fresh apex-specific package after new-web-1 eligibility"]
  AP --> A["Separate apex update to new web-1 + readback"]
  A --> B4["B4: authorizes weight restoration only"]
  B4 --> W["Weight restoration + readback"]
  W --> DF["Separate deploy-only failback to new web-1"]
  DF --> FR["FINAL_RELEASE on new web-1 + exact peer target matrix"]
  FR --> B5["B5: post-release readback and original/release-delta inventory"]
  B5 --> U2["UNPAUSE only after B5"]
  U2 --> N["Listener handoff — present semantic-rebase HOLD"]
  Q4 -. missing compliant channel .-> H["UNKNOWN/HOLD"]
  F -. readback failure .-> H
  R -. partial or uncertain result .-> H
  FR -. release or B5 failure .-> H
  U2 -. partial or uncertain unpause .-> H
```

### Compliant Execution and Command-Manifest Contract

- Hetzner, Cloudflare, LB, and DNS mutations use reviewed Terraform saved plans applied by sanctioned GitHub Actions. Guest configuration/boot uses Terraform/cloud-init. Direct guest/vendor argv and primary interactive SSH, `docker exec`, or `journalctl` are refused; only explicitly sanctioned read-only readers are permitted.
- Q4 guest quiescence, unmount, `cryptsetup close workspaces`, and shutdown require the separately reviewed sanctioned `web1-host-quiesce.yml` workflow with off-host positive controls. No such proven channel exists now; Q4 is HOLD.
- Freeze lasts from Q1 through final release/readback and successful unpause and prohibits every mutation outside the active pre-reviewed manifest. Commands run one at a time with fresh evidence. Deploy-only failback, final release, and unpause are separate manifest commands, not implicit exceptions. The sole additional freeze exception is the pre-staged host-key/parity submanifest; every command in it is separately approved and freshness-gated and permits no ad-hoc dial or parity delivery.
- `command_manifest_sha256` is SHA-256 over the exact canonical bytes of a validated `soleur.command_manifest.v1` object using [RFC 8785 JSON Canonicalization Scheme](https://www.rfc-editor.org/rfc/rfc8785.txt). Validate before canonicalizing: reject duplicate keys at every depth, invalid UTF-8/lone surrogates, non-I-JSON/nonfinite numbers, and unknown fields; sort object keys recursively by UTF-16 code units; preserve array order; emit no whitespace or BOM; use RFC 8785/ECMAScript string and number serialization; encode UTF-8. Physical IDs, digests, and large counters are strings or schema-bounded safe integers, never floats. Required nullable fields are present with `null`; absence is allowed only where the schema explicitly permits it. Cross-implementation vectors cover nested objects, Unicode/astral characters, number edges, array order, null-versus-absent, duplicate keys, and malformed input.
- The manifest covers canonical phase/command index, semantic command schema, redacted argv or saved-plan SHA256, configuration SHA, workflow/rendered-template SHA256, app image digest and actual numeric Hetzner image ID, old/new physical IDs or explicit pre-create nulls, evidence-bundle SHA256/time/validity bound, parent run ID, and prior-run/recovery linkage. Secrets are referenced by name only.
- **Pre-create semantics:** R approval contains the old physical ID, the exact computed reference `hcloud_server.web["web-1"].id` graded from the saved plan rather than operator-entered text, required `new_server_id=null`, and `identity_phase=pre_create`. Null is a schema state, not identity evidence. No approved manifest is edited post-hoc and no new ID is hand-entered.
- **Post-create attestation:** a separate read-only `soleur.identity_attestation.v1` binds actual new server/image IDs, config/merge SHA, source and rendered template SHA256, app digest, actual numeric image ID before/after, Terraform/provider pins, primary render, volume/attachment, retained root disk and Primary IP, apply epoch, `boot_id`, parent manifest digest, and run ID. It is evidence, not mutation authorization. The next command manifest links its digest and actual ID before any later mutation.
- The read-only `preview` job in `web1-host-replace.yml` holds read-only credentials and no apply/dispatch/host-key-write capability; it recomputes and emits the digest and validity bound for verbatim approval. Independently credentialed, shape-graded actuation consumes only exact run ID, verdict, digest, and validity bound, recomputes the manifest, and still requires separate approval. A verdict alone is not authorization. Credential/step mutants prove read-only jobs cannot mutate and actuation refuses wrong-run, stale, malformed, or digest-mismatched verdicts.
- Digest equality is necessary but not sufficient. Every command also passes a semantic allowlist covering workflow identity, ref/SHA, inputs, targets, artifact digest, flag transitions, route state, and readbacks. Readback proves `SHA256(graded plan) == SHA256(applied plan)`; plan-swap, valid-digest-but-unauthorized-command, duplicate-key, and noncanonical-manifest mutants are RED.
- Existing plan binding, `web-1-swap`, attempt-1/refresh-plan/no-reapply controls, and immutable PR/run evidence provide replay refusal, not atomic exactly-once execution. Crash, timeout, lost runner, or uncertain result means `UNKNOWN/HOLD`: no rerun, saved-plan reapply, or later command. Recovery requires a new attempt-1 run, fresh classification/plan/manifest/evidence, and approval linked to the prior run.
- No parallel persistent dedupe store, generic collector, or new persistent evidence store is approved.

### Five Nonreusable Evidence Boundaries

The five ruling boundary names remain unchanged. Every mutation additionally has a unique command-specific bundle ID/digest/timestamp/validity bound; no bundle authorizes two mutations and these packages are not sixth named boundaries.

| Boundary | Required fresh proof | Sole mutation it authorizes |
|---|---|---|
| B1 | Immediately preceding connection-class proof below, compliant freeze, zero fleet-wide writers/unflushed work, and fresh web-2 eligibility | One atomic Q3 Terraform weight apply |
| B2 | Weight readback plus fresh connection-class and holder-specific health census | Q4 compliant quiescence/shutdown only |
| B3 | Strict new-web-1 identity attestation, post-R lease-generation/roster join (`SOLEUR_HOST_ROSTER` `"web-1"` → `"10.0.1.10"` joined to `host_identity` boot source + `boot_id`/new server ID), mapper, exact inventory, provisioner parity, active-LB precedence, healthy retained web-2 fallback, and post-apex census plan | LB origin repoint only |
| B4 | Fresh connection-class proof below, post-R lease-generation/roster join, and new-web-1 read-only eligibility immediately before restoration | Weight restoration only |
| B5 | Restoration/deploy-failback/final-release readbacks, post-restoration web-2 connection drain (`0` open customer HTTP/WebSocket connections on drained web-2), served SHA, active-LB/fallback/direct censuses, holder health, connection-class proof, and original-baseline-plus-pre-approved-release-delta inventory comparison | UNPAUSE only |

Per-command freshness is explicit: Q4 exit/F entry requires fresh actual-off, writer-stop, sync/unmount/cryptclose, mountpoint/mapper-inactive, and volume-protection proof; F exit requires unassigned readback plus R's pre-create manifest/approval; R exit requires the identity attestation. B2 never authorizes F. B3 never authorizes apex: after LB exit, a fresh apex-specific package is required and apex may move to new web-1 only after new-web-1 read-only serve eligibility. Deploy-only failback and final release each require separate packages. B4 authorizes restoration only; B5 follows restoration/final-release readback and authorizes UNPAUSE only.

### Connection-Class Zero Counts and Read-Only Eligibility

Every unclassified, unreadable, or write-capable class counts as write-capable and must be zero fleet-wide at B1, B4, and B5. Only explicitly proven read-only classes may be nonzero on an eligible serving host.

| Class | B1 before Q3 | B4 before restoration | B5 before UNPAUSE |
|---|---|---|---|
| Agent sessions | 0 fleet-wide | 0 fleet-wide | 0 fleet-wide |
| Write leases, active writers, unflushed work | 0 fleet-wide, every generation/host | 0 fleet-wide | 0 fleet-wide, including release-created work |
| Old web-1 customer HTTP/WebSocket/raw-relay/exec/webhook-peer | 0 of every class | Old host absent; any active stale-old-owned row is HOLD | Same |
| New web-1 connections | Not present | Write-capable 0; read-only nonzero only after eligibility proof, otherwise 0 all | Write-capable 0; proven read-only may be nonzero |
| Web-2 customer HTTP/WebSocket | Write-capable 0; proven read-only may continue | Same, freshly re-proven | 0 open customer HTTP/WebSocket connections on drained web-2 (post-restoration drain; traffic-dependent HOLD unless bounded refusal of surviving/new web-2 connections receives reserved maintenance approval) |
| Raw-relay/exec/deploy-peer POST/other write-capable peer channels | 0 fleet-wide | 0 fleet-wide | 0 fleet-wide |
| Proven read-only deploy-status GET | Counted separately; nonzero only on eligible host | Same | Same |

Read-only admission is route/method-specific and, for WebSocket, protocol/frame-specific. Workspace reads must pin to the correct mapper and lease generation with no root-disk fallback. Web-2 eligibility requires the complete existing serve-gate chain: pre-dispatch legal audit, `lb-weight-gate-with-marker.sh`, relay bind probe, per-instance soak, git-data/LUKS prerequisites, deep workspace readiness, holder health, and fresh workspace-read correctness. If eligibility or read-only correctness is not freshly proven, web-2 weight stays 0 and the applicable Q/restoration/UNPAUSE step remains HOLD. Weight 0 is not drain evidence. At B1, old web-1 must reach `0 of every class` while weights remain unchanged (`old web-1 = 1, web-2 = 0`), so continuous read-only customer traffic landing on old web-1 causes a traffic-dependent HOLD unless bounded refusal of new read-only connections receives reserved maintenance approval with communication/recovery planning; likewise, bounded refusal of new or surviving web-2 connections during restoration/B5 drain remains reserved maintenance approval and is not granted here.

Before Q1, the separate management-failover vehicle must move retained proxied apex/fallback to freshly proven read-only web-2 through a separately approved Terraform mutation and readback. That healthy web-2 fallback is preserved through Q4/F/R and B3 LB-origin repoint. After LB exit, the fresh apex package may move apex to new web-1 only after new-web-1 proves read-only serve eligibility; then collect readback, B4, restoration, deploy-only failback, final release, B5, and UNPAUSE. This avoids a destroyed-old-IP fallback window. Inject loss of active-LB precedence during R→apex-readback and apex→restoration. Post-apex active-LB, retained-fallback, and direct-traffic censuses remain mandatory without disabling the LB; any maintenance risk acceptance or communication is additional and reserved, never a substitute for technical proof.

### Evidence and Identity Model

| Surface | Required identity and proof |
|---|---|
| Old web-1 | Server `123931471`, `cx33`/`hel1`; R pins before.id; type/cost/HA remains reserved and current stock is unavailable |
| Web-2 | Server `181190882`, volume `107059048`; read-only failover candidate only after the complete serve-gate chain, fresh workspace-read correctness, holder health, and management-route proof; all objects remain no-op in R |
| Sole-copy volume | `106443278`, delete-protected; F proves unassigned before R; R plans create-only onto this volume and the graded computed reference `hcloud_server.web["web-1"].id` (with `new_server_id=null` in `soleur.command_manifest.v1`, `prevent_destroy=true`, `automount=false`, and no additional detach); actual new server ID is attested post-create in `soleur.identity_attestation.v1` |
| Placement | Create-time `placement_group_id = hcloud_placement_group.web_spread.id` must resolve to `1739811`; placement-group resource has no action; live membership proves old web-1 absent before, web-2 present before/after, new web-1 present afterward, no unexpected members, and capacity/spread |
| Historical configuration/image | Parent `74482ae721b54d04e3b4f629c430b0e5a0dfd7ae` and historical LKG are evidence only, not a coherent recovery pair |
| Required recovery pair | Post-prerequisite config/merge SHA (Vehicle #3 application prerequisite merged via PR #14565 at exact SHA `4e09dd722d3d7679e902dd8a3faa91a9ceb3b159`, tag `web-v0.476.0`; Vehicle #4 non-destructive management-failover prerequisite merged via PR #14592 at exact SHA `4fba183cd36639db7d4c0948fab7de264977e089`, tag `v3.465.9`; remaining prerequisite SHAs still pending), source and rendered cloud-init/template SHA256, exact app image digest, actual numeric Hetzner image ID before/after create, Terraform/provider pins, and web-1 primary existing-mapper render |
| Primary render | Volume `106443278`, `prd_workspaces_luks`, `LUKS_MONITOR_PROFILE=primary`, exact `/dev/mapper/workspaces`, existing web-1 token, and no-format behavior; current `latest` default and standby/web-class render are not proof-coherent |
| Pre-create/post-create identity | R pre-approval uses old ID + graded computed reference + explicit `new_server_id=null`; read-only `soleur.identity_attestation.v1` then binds actual new server/image IDs, apply epoch, exact host name, strict `boot_id`, parent manifest digest, and run ID before any later mutation |
| LUKS/header/Primary-IP identity | Before F, bind current offline header backup to volume/keyslot generation with readback and restore rehearsal through the sanctioned automated channel and record LUKS UUID plus **old** Primary-IP ID/address/attachment/readback; post-create (`IDENTITY_ATTEST`), record **new** Primary-IP ID/address/attachment/readback in `soleur.identity_attestation.v1` (web-1 uses no pre-allocated `hcloud_primary_ip`). A header backup is not a data backup; tested personal-data restore or explicit documented risk acceptance remains a separate production gate |
| Retained root disk and residue | `keep_disk = true` means the old root disk is retained, not destroyed. Record ID, state, size, image, attachment, retention purpose, and disposition, plus historical working copies, conversation-resume records/CLI transcripts, temporary DSAR-export copies, credentials, retention/access impact, and Art. 17 handling. Existing D38 “next replace clears residue” wording cannot be reused. File the Art. 5(2) decommission record before roster retirement; deletion/sanitization needs a separate legal/operator vehicle with no secure-erasure claim |

Every disposable, production, and recovery proof must bind the required post-prerequisite identity tuple. Under the CTO's follow-up ruling, disposable evidence using different physical IDs or any volume other than `106443278` is **nonreusable** for AC2 and may be retained only as supplemental provider research. Matching provider pins alone are insufficient, web-2/disposable evidence cannot be substituted, and no disposable host may attach or mutate production volume `106443278`. If exact-tuple proof cannot be produced without production mutation, AC2 fails and Q → F(detach) → R is rejected rather than using production apply as initial proof. Web-2 host keys, boot IDs, server IDs, inventory hashes, and serve rows are never reusable for web-1.

### Exact Inventory and Persistent-Write-Sink Contract

- Capture the original pre/post inventories before writers or containers start. Regular files must match exact relative path, entry type, size, and SHA-256 hash; directories, symlinks, and other entry types need explicit semantics rather than silent omission. “Inventory not below baseline” is rejected; missing, additional, changed, wrong-type, wrong-size, or wrong-hash entries block serve.
- Require sentinel readback and fail-closed proof that `/dev/mapper/workspaces` backs every persistent write sink before writers/containers start. Census workspace source and generation worktrees, uncommitted `.git/index` state, conversation-resume records and CLI transcripts, DSAR staging/export temp directories and repository-store export sourcing, semantic indexes, container writable layers, checkpoints/markers/logs, `/tmp`, and host swap. Each path is either proven mapper-backed or explicitly classified under another approved posture; synthesized root-disk-fallback/refusal controls and live readback are required per path. An unmounted `/mnt/data` must never fall back to the root disk.
- Before final release, pre-approve a release-delta manifest naming every expected path/type/size/hash/symlink change and the writers/containers it permits. Mapper backing and sentinel proof are required before release starts writers/containers and again at B5. B5 compares actual inventory with the original baseline plus that pre-approved delta; unexpected changes block unpause. A baseline for subsequent listener handoff may be established only after every expected delta is proven and never retroactively legitimizes drift.

### Files to Edit — Future Replacement Prerequisite Only

1. `apps/web-platform/infra/variables.tf` — exact image/profile inputs; remove proof-incoherent `latest` reliance for this arm without changing unrelated defaults.
2. `apps/web-platform/infra/server.tf` — web-1-specific server/NIC/create-time placement/provisioner conditionals and current 28-connection census; preserve `keep_disk = true` and record retained root-disk/residue evidence.
3. `apps/web-platform/infra/cloud-init.yml` — conditional existing-mapper boot, web-1 `prd_workspaces_luks` and primary profile, web-class behavior unchanged; preserve readiness invocation until the separate listener PR.
4. `apps/web-platform/infra/workspaces-luks.tf` — singleton Q/F/R attachment lifecycle and protection handling; volume and key/header/escrow resources remain unchanged.
5. `apps/web-platform/infra/cloudflare-lb.tf` — dedicated reviewed pool transitions and exact old/new origin/weight/health evidence; no alert-SQL edit.
6. `.github/workflows/apply-web-platform-infra.yml` — call the reusable web-1 arm and strict evidence gates without exceeding the file-size ceiling.
7. `.github/workflows/cf-lb-overlay.yml` — reviewed LB transition gates with continuity and fallback evidence.
8. `.github/workflows/web-platform-release.yml` — continuous independent push/workflow_run release exclusion for the entire freeze, explicit final-release target/peer matrix, and host-key pin-merge containment; UI approval alone is insufficient.
9. `tests/scripts/lib/web-host-replace-gate.sh` — exact Q/F/R address/action/attribute allowlists, create-time placement grading, manifest semantics/binding, and recovery classification; no generic `vatt` conversion.
10. `tests/scripts/lib/web-host-birth-gate.sh` — only the web-1-specific absent/create safety arm after complete fresh inventory and Q/F-equivalent proof; generic birth remains refused.
11. `tests/scripts/lib/cf-lb-overlay-gate.sh` — dedicated mode assertions without weakening existing drain/serve shapes.
12. `tests/scripts/lib/stock-preflight-gate.sh` — exact type/location/placement/attachment evidence and recovery reporting reuse.
13. `knowledge-base/engineering/operations/runbooks/web-host-replace.md` — compliant Q/F/R, identity, recovery, and authorization procedure; explicitly supersede the conflicting instructions mapped under Documentation Plan in the future implementation PR.
14. `knowledge-base/engineering/operations/runbooks/betterstack-log-query.md` — current holder-specific verdict and trailing-window union rules; explicitly supersede older holder-verdict guidance in that future PR.
15. Targeted amendments to ADR-148/119/263/327/346 — only after technical review; no legal-document or canonical-ledger edit.
16. Existing tests named in Research Insights — extend `test-web-host-replace-gate.sh`, `test-web-host-birth-gate.sh`, `test-stock-preflight-gate.sh`, `test-bastion-host-replace-gate.sh`, `test-jump-holder-gate.sh`, `tests/scripts/test-cf-lb-overlay-gate.sh`, `scripts/tunnel-connector-census.test.sh` (for the separate management-failover prerequisite), `test-host-image-coherence-preflight.sh`, `resolve-web1-known-good-tag.test.sh`, `fresh-host-boot-trail.test.sh`, provisioner parity/mutation suites, release peer/workflow invariants, `apply-delivery-gap-follower.test.sh`, `test-destroy-guard-counter-web-platform.sh`, `terraform-target-parity.test.ts`, `plugins/soleur/test/workflow-run-deploy-invariants.test.sh`, and `web-host-escrow-preflight-census.test.ts`.
17. Existing planning-metadata test already updated in this PR — `plugins/soleur/test/preflight-discoverability-test.test.ts` (`BASELINE_DECLARED_PROBES` `122 → 123` with PLACEMENT/TRUTH/NO-SUBSTITUTE provenance; counts declarations only and does not prove AC11).

No `tests/scripts/test-web1-replacement-recovery.sh`, generic collector, persistent evidence store, or parallel recovery framework is created. Management failover/`tunnel.tf`, host-key capture values, application freeze/admission source, legal documents, canonical encryption ledger, alert SQL, expense artifacts, roadmap, and listener files are not edited by this replacement prerequisite.

### Files to Create — Future Replacement Prerequisite Only

- `.github/workflows/web1-host-replace.yml` — justified reusable Q/F/R and verification arm with a read-only, credential-limited `preview` job and independently credentialed actuation; the caller is 457,937 bytes, leaving 27,063 bytes to re-arm and 30,063 to ceiling.
- `.github/workflows/web1-host-quiesce.yml` — separately reviewed sanctioned Q4 guest-quiescence workflow inside Vehicle #2 (this replacement prerequisite) with off-host positive controls; until implemented and proven, Q4 remains HOLD.
- Canonical tests for those callees in the existing workflow-test battery — trigger, phase ordering, manifest semantics/canonicalization, digest preview, credential separation, degradation, terminator, and recovery coverage.
- Planning artifacts only in this correction: `session-state.md` and `knowledge-base/project/learnings/workflow-issues/2026-12-19-web1-replacement-planning-recovery.md` updates.

### Separate Prerequisite Vehicles — Not Edited by the Replacement PR

- **`web1-freeze-admission-prerequisite`:** owns `apps/web-platform/server/quiet-window.ts`, `apps/web-platform/lib/feature-flags/server.ts`, `apps/web-platform/server/session-router.ts`, `apps/web-platform/server/worktree-write-lease.ts`, `apps/web-platform/server/ws-handler.ts`, `apps/web-platform/server/auto-sync-trigger.ts`, `apps/web-platform/server/quiet-window-http.ts`, `apps/web-platform/app/api/repo/setup/route.ts` (including tracking the unawaited background `provisionWorkspaceWithRepo` clone through completion and `triggerHeadlessSync`), `apps/web-platform/app/api/repo/create/route.ts`, every entry-route registration/`finally`, session admission/router/lease census, tests, and observability. It replaces bare-boolean `isNewAgentSessionsPaused()` with a discriminated detailed reader mirroring `readRuntimeFlagDetailed`/`readCredentialBrokerFlagDetailed` (`{ status: "authoritative"; paused: boolean } | { status: "unknown"; reason: "no-client" | "fallback" | "stale" | "error" }`), emits quiet-window telemetry at `WARN+` (`level >= 40`) to clear Vector `app_container_warn_filter` rather than silently skipping `emitOnce`, removes fail-open catch/fallback paths (including `auto-sync-trigger.ts`, `worktree-write-lease.ts` `readWorktreeLeaseHolder`, `ws-handler.ts` `resolveSessionRoute`, and `session-router.ts` null-private-IP bypass), censuses `worktree_write_lease` across verified `var.web_hosts` keys (`"web-1"`, `"web-2"`) and fallback `SOLEUR_HOST_ID` values (`"hetzner-<id>"`/`"machine-<hex>"`) joined to `host_identity` boot source + `boot_id`/numeric server ID, and supplies the exact application merge SHA required by the replacement identity tuple.
- **Management failover:** owns the reviewed `tunnel.tf`/DNS-fallback changes, a sanctioned management-failover workflow and submanifest, route-specific old/new state and partial-failure classification, authenticated bastion/web-2 deploy TLS/served-SHA/read-only registry checks, and the pre-Q healthy retained apex/fallback transition. It reuses `scripts/tunnel-connector-census.sh` and `scripts/tunnel-connector-census.test.sh`; `census_unavailable` and `version_unreadable` map to UNKNOWN/HOLD, never healthy. No new collector is created.
- **Host-key capture:** owns non-dial automation, off-host key/fingerprint emission, read-only `ADMIN_IPS` comparison, reviewed pin PR/trigger containment/concluded merge/same-turn watch, fresh freeze revalidation, and authenticated pinned parity through its separate submanifest and credentials. Pre-Q work is automation/containment only; actual new-web-1 capture occurs after R and before any pinned dial/serve.
- **Listener/records:** owns its own separately reviewed plan/delivery correction and maximum-11 files. The current #14408 semantic conflict is not edited or resolved in this replacement correction.

### Implementation Workstreams

#### Workstream A — Corrected Planning and Evidence HOLD

- Record that the operator settled singleton scope while Q/F/R remains CTO-ruled/inferred; mark superseded direct-channel, Q1-agent-zero, persistent-dedupe, generic-birth, parallel-suite, web-2-first, no-tunnel-edit, and stale-fallback language.
- Finalize the signal-by-signal no-SSH reader/positive-control matrix, failure/ownership/evidence matrix, public-evidence minimization register, DSAR/erasure continuity matrix, support-facing holding/abort/unpause matrix, and historical cost illustration as planning artifacts only. Reserved incident roles, destination, messages/cadence, maintenance window, current cost cap, and risk acceptance remain unassigned and HOLD; Phase 0 exit is not satisfied.
- Record that current configuration is not proof-coherent: `variables.tf` defaults `image_name` to `latest`; `cloud-init.yml` uses `LUKS_MONITOR_PROFILE=standby` and `prd_workspaces_luks_web`; the required primary render, exact app/Hetzner image identity, post-prerequisite recovery pair, offline header backup/keyslot binding, and exact-tuple AC2 proof do not exist.
- Record the existing public LUKS disclosure conflict: `docs/legal/privacy-policy.md` and `scripts/encryption-posture-ledger.json` already publicly claim LUKS for the workspace store, including `live_verification: available`. New-claim `not-publicly-claimed` fields must be structurally scoped only to new replacement-arm verification claims. CLO/CMO reconciliation is required before external reuse; no legal-document or canonical-ledger edit is authorized here.

#### Workstream B — Future Prerequisite Implementation After Separate Approval

- Implement only the approved replacement file set and reusable callee/tests. Keep `web1-freeze-admission-prerequisite`, management failover, host-key capture, #14419, expense/roadmap artifacts, and listener/records changes in their own vehicles.
- Grade each Q/F/R/verification saved plan independently by exact address/action/changed attributes and physical IDs, bound by `ci_key_rotation_gate` + `ci_key_rotation_bound` and `bastion_connector_guard_plan`. Apply the versioned manifest schema, semantic command allowlist, read-only preview, independent actuation, and applied-byte equality. No ungraded apply or saved-plan reapply.
- Extend existing batteries for canonicalization vectors, pre-create null/attestation linkage, valid-digest unauthorized commands, plan substitution, duplicate command, crash/timeout/lost runner, stale approval, attempt-1 recovery linkage, partial server/NIC/attachment/firewall failure, continuous independent releases, and every evidence package. Synthesized green proves logic only and cannot close AC2.

#### Workstream C — Pre-Q Management Stabilization and Host-Key Preparation

- Q is blocked until separate reviewed management-plane failover moves `ssh.` to bastion and `deploy.` to rehearsed read-only-eligible web-2 through Terraform, followed by live tunnel readback and authenticated bastion SSH, web-2 deploy TLS/served-SHA, and read-only registry checks. Reuse `scripts/tunnel-connector-census.sh` and its existing test; unreadable census/version evidence is UNKNOWN/HOLD. Jump-holder/origin changes and #14397 collision handling, or the alternative classified management-plane outage with recovery/communication, remain reserved. The CTO selected failover-before-Q and did not authorize the outage alternative.
- Before Q1, the same separate vehicle must move retained proxied apex/fallback to freshly proven healthy read-only web-2 through a separately approved Terraform mutation and readback. Prove the complete existing serve-gate chain and workspace-read correctness; otherwise web-2 weight stays 0 and Q is HOLD. Preserve that healthy fallback through Q4/F/R and B3. Partial `ssh.`/`deploy.`/fallback failover is classified per route with old/new state and safe roll-forward/rollback criteria; Q remains blocked until every route is green.
- Before Q, land and review only non-dial host-key automation, off-host emission, read-only `ADMIN_IPS` comparison, and pin-PR/trigger-containment machinery. After R and before any pinned dial/serve, prove non-dial/no-writer state, then execute new-web-1 non-dial boot → off-host fingerprint emission → comparison → reviewed pin merge with separate approval/concluded merge/same-turn watch → fresh freeze revalidation → authenticated pinned parity. No TOFU or ad-hoc SSH parity delivery. Management failover and host-key capture remain separate vehicles.
- All 28 web-1 and 10 web-2 items require evidence before serve. Every host-key/parity command belongs to the separate freeze-exception submanifest and is separately approved and freshness-gated. Web-2 keys, boot IDs, inventory, and serve rows never substitute for web-1.

#### Workstream D — Web-1 Candidate Q → F(detach) → R

- **Q1 — establish continuous fail-closed freeze/pause:** pause new agent sessions and freeze every writer without requiring `agent_sessions_live=0`. Require `exemptConfigured=false`, positive refusal controls, every entry route registered before its gate and released in `finally`, and `UNKNOWN/HOLD` on any error, fallback, stale/missing/malformed row, exempt pass, or untracked start. Current fail-open flag reads, synthetic exemption, invalid-count-to-zero mapping, 30-second cache, and ten-minute last-known fallback are insufficient and belong to `web1-freeze-admission-prerequisite`.
- **Q2 — drain connections and leases with weights unchanged:** drain existing agent sessions, write-capable connections, live lease ownership, and every connection class on old web-1 (`0 of every class` on old web-1 at B1). Because `describeHostIdentity()` (`host-identity.ts`) keys `worktree_write_lease.host_id` on verified `var.web_hosts` strings (`"web-1"`, `"web-2"`) or fallback `SOLEUR_HOST_ID` (`"hetzner-<id>"`/`"machine-<hex>"`) rather than bare numeric server IDs and `session-router.ts` proxies via `SOLEUR_HOST_ROSTER` (`"web-1"` → `"10.0.1.10"`), census `worktree_write_lease` across verified web-host keys AND fallback `SOLEUR_HOST_ID` values joined to `host_identity` boot source + `boot_id`/numeric server ID and lease generation. Apply the connection-class table exactly; continuous read-only traffic hitting weight-1 old web-1 causes a traffic-dependent HOLD at B1 unless bounded refusal of new read-only connections receives reserved maintenance approval. Weight 0 and elapsed time are not drain proof.
- **Q3 — B1 proof, then one atomic weight apply:** immediately before the reviewed old web-1→0/web-2→1 transition, prove B1 across every generation on both hosts: no dirty status, `.git/index.lock`, `tmp_pack_*`, `gc.pid`, Redis temporary-write artifacts, `backup-pending-*`, `overlay-pending-*`, active writer/lease/session, or replication/pre-push backlog, plus the required connection-class zero counts and fresh web-2 eligibility. `/internal/readyz` is only a floor. Read back weights and collect B2, which authorizes Q4 only.
- **Q4 — compliant shutdown:** only through `web1-host-quiesce.yml` with off-host positive controls, prove clean writer stops, final sync, unmount, `cryptsetup close workspaces`, mountpoint/mapper-inactive readbacks, and fresh actual `status="off"`. ACPI success and the provider's bounded off poll are insufficient. Until this channel exists, Q4 and production are HOLD. Q4 exit/F entry then requires a fresh actual-off/writer-stop/sync/unmount/cryptclose/mapper-inactive/volume-protection package; B2 is not reused for F.
- **F — singleton detach only:** plan only `hcloud_volume_attachment.workspaces_luks: ["delete"]` using `removed { lifecycle { destroy = true } }`; attachment protection is lifted only in that reviewed F configuration. Require old-server-off, volume-exists/delete-protected, and unassigned readbacks before R. Detach-succeeded/readback-failed is UNKNOWN: no R, detach retry, or absent-create. F exit requires unassigned readback plus R's pre-create manifest/approval.
- **R — replacement after unassigned proof:** `shutdown_before_deletion=false`; S is withdrawn. Allowed actions are exactly web-1 server delete/create with before.id `123931471`, web-1 NIC delete/create preserving `10.0.1.10`, LUKS attachment create-only onto volume `106443278` and the graded computed reference `hcloud_server.web["web-1"].id` (with `new_server_id=null` in `soleur.command_manifest.v1`, `prevent_destroy=true`, and `automount=false`; actual new server ID attested post-create in `soleur.identity_attestation.v1`), and fleet firewall attachment update replacing only web-1's ID while preserving web-2 `181190882`. No additional detach or `create_before_destroy`.
- R grades create-time placement group `1739811` and proves live membership/capacity/spread. Web-2 server/NIC/volume/attachment and every key/escrow/tunnel/Better Stack/webhook-TLS object remain no-op. DNS, LB, tunnel, and provisioners are excluded from R. R pre-approval uses old ID + graded computed reference + explicit `new_server_id=null`; R exit requires the read-only identity attestation before any later mutation.
- Effective no-automount must be proven by wire-level request capture and behavior on the exact identity tuple through a separately approved compliant channel because provider v1.63.0 has Optional+Computed `automount`, `GetOk`/`omitempty`, and no Read-back. HCL `automount=false` alone is not proof, and different-ID disposable evidence is nonreusable. Attachment must complete within the existing 300-second wait. If exact-tuple proof cannot be produced, R is rejected.
- Any R partial server/NIC/attachment/firewall failure stops immediately for fresh classification; no saved-plan reapply or automatic second destroy.

#### Workstream E — Verification, Restoration, Final Release, and Listener HOLD

- After R, bind the read-only identity attestation (including new Primary-IP ID/address/attachment/readback) and complete post-R host-key capture/parity before any pinned dial/serve. Keep new web-1 drained until strict boot/mapper/TLS/peer evidence, post-R lease-generation/roster join (`SOLEUR_HOST_ROSTER` `"web-1"` → `"10.0.1.10"` joined to `host_identity` boot source + `boot_id`/new numeric server ID so pre-R `"web-1"` leases cannot proxy new sessions), exact inventory, retained-root-disk/residue record, offline header/keyslot evidence, and all 28/10 provisioner parity items pass. Missing evidence is not ready.
- B3 authorizes LB origin repoint only, with active-LB precedence and the healthy retained web-2 fallback proven without disabling the LB. After LB exit, a fresh apex-specific package may move apex to new web-1 only after new-web-1 read-only serve eligibility; collect apex readback and post-apex active-LB/fallback/direct-traffic censuses. B3 is not reused for apex.
- B4 authorizes weight restoration only after the connection-class zero counts, post-R lease-generation/roster join, and new-web-1 health are freshly proven. After restoration (`web-1=1, web-2=0`), execute post-restoration web-2 connection drain (`0` open customer HTTP/WebSocket connections on drained web-2 before B5/UNPAUSE; traffic-dependent HOLD unless bounded refusal has reserved maintenance approval) and execute a separately approved deploy-only failback (`DEPLOY_FAILBACK`) to new web-1 with its own manifest/evidence/approval; no `ssh.` failback is granted. Require a post-`DEPLOY_FAILBACK` exit readback (live tunnel readback + authenticated new-web-1 deploy TLS/served-SHA check) before `FINAL_RELEASE` starts. Then run `FINAL_RELEASE` only on new web-1 as a separate active-manifest command, classifying every attempted/skipped peer in an exact approved peer target matrix and reading it back; web-2 deploy exceptions and earlier release are rejected.
- Before final release, pre-approve the release-delta manifest and prove mapper backing/sentinels before writers/containers start. B5 follows restoration/deploy-failback/final-release readbacks and requires post-restoration web-2 connection drain (`0` open customer HTTP/WebSocket connections on drained web-2), served SHA, holder health, connection-class zero counts including release-created work, active-LB/fallback/direct censuses, and actual inventory equal to the original baseline plus only the pre-approved deltas. Unexpected path/type/size/hash/symlink changes block UNPAUSE. B5 authorizes UNPAUSE only; any later handoff baseline is established only after expected deltas are proven.
- Never automatically restore the destroyed old IP or fail back `ssh.`. Healthy-target repoint requires a new approved plan and fresh proof. On failure preserve the volume and healthy web-2 fallback where safe, keep freeze/writers stopped, and classify weights/LB/apex/management origin/volume/writer/pause state explicitly; any re-freeze, weight change, release retry, or completed unpause requires a new graded manifest and approval.
- The listener handoff is presently a **semantic-rebase HOLD**. PR #14408 at `6716f06a19141dc0dfb584cf71a15ce616166a25` still requires listener merge → wildcard release → web-2-first/web-1-last replacement, opposite this plan, and lacks the subsequent immutable loopback-delivery path. No replacement handoff or listener action occurs until that vehicle receives a separately reviewed plan/delivery correction preserving the maximum-11 cap, readiness, denied ports, existing TLS transport, disclosures, and listener-owned AC15 runtime verification. No automatic rebase or sibling-worktree edit is permitted.

### Phase-Scoped Plan Allowlist

| Plan | Allowed addresses and actions | Explicitly excluded |
|---|---|---|
| Management stabilization (separate vehicle) | Reviewed Terraform mutations and readbacks for `ssh.`→bastion, `deploy.`→eligible web-2, and pre-Q retained apex/fallback→the same healthy read-only web-2; route-specific partial-failure classification | Any unreviewed holder/origin change, web-2 weight>0 without the complete eligibility chain, direct vendor mutation argv, or Q before every route and fallback is green |
| Q | Q1 fail-closed freeze/pause; Q2 write-capable drain with weights unchanged; B1 then one atomic Q3 weight apply; B2; Q4 only through `web1-host-quiesce.yml` | Direct guest/vendor argv, weight changes before B1, weight-0-only drain proof, server/volume/key/escrow changes, any apply/release/deploy/merge/credential rotation outside the active manifest |
| F | Only `hcloud_volume_attachment.workspaces_luks: ["delete"]` using singleton `removed { lifecycle { destroy = true } }`, then old-off/volume-protected/unassigned readbacks | Server/volume/key/header/escrow changes, any other address, R before unassigned proof, detach retry after uncertain readback, or B2 reuse |
| R | Web-1 server/NIC delete/create; LUKS attachment create-only onto same volume and graded computed reference `hcloud_server.web["web-1"].id` (`new_server_id=null` pre-create, `prevent_destroy=true`, `automount=false`); firewall attachment update; create-time placement `1739811`; pre-create null schema followed by read-only identity attestation | DNS, LB, tunnel, provisioners, web-2 objects, volume/key/escrow changes, additional detach, `create_before_destroy`, second apply, post-hoc manifest edits, or `shutdown_before_deletion=true` |
| Verification/restoration/release | Strict identity/exact inventory/provisioner evidence; post-R host-key submanifest; B3 LB repoint only; fresh apex package after eligibility; B4 restoration only; separate deploy-only failback and final release; B5 then UNPAUSE only | Tunnel secret/config/CNAME/Access changes outside the approved management vehicle, Better Stack/webhook-TLS key or alert-SQL changes, automatic old-IP or `ssh.` restoration, web-2 deploy exception, serve before parity, bundle reuse, or restore/release/unpause before fresh proof |

### Recovery State Machine

Recovery is indexed by `(phase, command_index, last_success_marker, fresh_live_state)`. The canonical phase enum is `MGMT_SSH`, `MGMT_DEPLOY`, `MGMT_FALLBACK`, `HOSTKEY_PREP`, `Q1`, `Q2`, `Q3`, `Q4`, `F`, `R`, `IDENTITY_ATTEST`, `HOSTKEY_CAPTURE`, `VERIFY`, `LB_REPOINT`, `APEX_UPDATE`, `RESTORE`, `DEPLOY_FAILBACK`, `FINAL_RELEASE`, `POST_RELEASE_VERIFY`, `UNPAUSE`, and `LISTENER_HANDOFF`. B1–B5 are evidence bundle identities, not phase identifiers; W0–W6 are delivery workstream labels and are never used in the recovery key. Any failed command terminates the entire dispatch, including later same-phase commands; `always()` jobs may perform read-only classification/notification only and never automatic cleanup. Unknown state is always HOLD and never absent-create.

| Observed state | Classification evidence | Permitted next step |
|---|---|---|
| Absent | Complete fresh live server/volume inventory correlated to apply epoch, not merely a pinned-ID list; volume `106443278` unassigned/delete-protected; no mount/writers; coherent post-prerequisite image/config evidence; Q/F-equivalent proof | Only the web-1-specific recovery create after new attempt-1 classification/plan/manifest/evidence and approval linked to the prior run; generic birth remains refused |
| Tainted | Numeric server ID exists or create returned an ID before later failure; live assignment/mount/writer census captured | No create arm; destructive replacement re-enters applicable Q/F/R with re-pinned physical IDs and a new saved plan |
| F detach-succeeded/readback-failed | Apply evidence suggests detach but fresh assignment/readback is missing or contradictory | UNKNOWN/HOLD: no R, detach retry, or absent-create |
| Destroy-landed/create-failed or R partial server/NIC/attachment/firewall failure | Apply log + fresh complete live inventory classify the actual boundary | Stop entire dispatch; preserve volume/web-2; fresh classification and new graded plan/approval; no saved-plan reapply or automatic second destroy |
| Create-succeeded/verification-failed | New numeric host exists but strict boot/mapper/TLS/peer/health/inventory/provisioner verification failed | Keep drained and preserved; non-destructive fix-forward needs a new graded plan; destructive recovery re-enters applicable Q/F/R |
| Attach-only/fix-forward with unknown assignment or mount state | Assignment, mount, or writer state unreadable/stale | Refuse; unknown is never treated as unassigned or safe |
| Partial management failover (pre-Q) | Per-route old/new state shows only one of `ssh.`, `deploy.`, or retained fallback moved, or authenticated readback failed | Q remains blocked; preserve/classify each route and surviving target; roll-forward or rollback only through a new separately approved management plan, never implicit failback |
| `DEPLOY_FAILBACK` failure or uncertain readback after restoration | Weights are already `web-1=1, web-2=0`, and `deploy.` tunnel/origin readback or authenticated new-web-1 deploy TLS/served-SHA check failed or is uncertain | Block `FINAL_RELEASE`; keep freeze and writers stopped; no automatic weight reversal or retry; classify route state and require a new graded manifest/approval |
| Final-release failure after restoration | Weights, LB/apex state, deploy origin, volume assignment, writer/container state, peer matrix, and per-host/route pause state are freshly recorded | Keep freeze and writers stopped; no automatic weight reversal, release retry, or unpause; fresh classification and a new graded manifest/approval are required |
| B5 failure after final release | Served SHA, holder health, connection classes, active-LB/fallback/direct censuses, and actual-versus-original-plus-release-delta inventory are compared | UNPAUSE is refused; unexpected inventory or write-capable work remains HOLD; recovery requires a new graded plan and must not legitimize drift retroactively |
| Partial or uncertain unpause | Per-host/per-route flag and admission readbacks disagree, are stale, or the command result is uncertain | Do not rerun the uncertain command; classify actual accepted work and keep unaffected routes frozen; re-freeze or complete unpause only through a new approved manifest |
| Healthy-target repoint needed | Old IP destroyed or apex/fallback state classified | New approved plan and fresh proof only; never automatically restore the destroyed old IP |

Failure injection covers management partial failover, Q weight/guest boundaries, F detach/readback mismatch, R server/NIC/attachment/firewall boundaries, create-succeeded/verification-failed, duplicate/crash/stale-approval cases, verification/repoint/DNS/host-key boundaries, final-release/B5 failure, and partial/uncertain unpause. Each case stops before the next command and preserves volume `106443278` and healthy web-2 fallback where safe. Real failure injection belongs only to a separately approved exact-tuple channel; different-ID disposable evidence is supplemental and cannot close AC2.

### Trigger and Authorization Containment

- `[skip-web-platform-apply]` reads tip plus commit messages and only the main apply job; dedicated `web_host_replace` does not inherit it. `[skip-deploy-fix-apply]` reads only the tip and only the main apply job. `web-platform-release.yml` has independent push/workflow_run triggers and no marker reader.
- Enumerate every trigger/live workflow and require concluded success, not merely not-failed. Skip markers do not cover dedicated replace or independent release; `web-1-swap` is mutual exclusion, not ordering or exactly-once proof. Point-in-time concluded-success checks are insufficient during the freeze.
- The approved future vehicle must implement continuous release exclusion across independent push/workflow_run paths and host-key pin merges for the entire Q1→UNPAUSE interval. Test an independent release arriving after a green census and before/during every mutation, especially between final release, B5, and unpause. UI environment approval alone does not satisfy the manifest-digest contract.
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

- **Brand-survival threshold:** `single-user incident`

CPO and user-impact sign-off are withheld. No public security, PQ, loopback, pinned-CA, or universal-encryption claim is authorized.

| Artifact | Affected user and exposure vector | Failure consequence | Required evidence before closure |
|---|---|---|---|
| Quiet-window gates, reporter, session router, lease census | Active workspace users with live agent sessions, customer connections, or write leases | New work starts during freeze, existing work is dropped, or a session routes to the wrong lease owner | `exemptConfigured=false`, discriminated authoritative/unknown flag reads, positive refusal controls, every entry route (including background repo-setup clone) tracked/released, fail-closed `worktree_write_lease` census across verified web-host keys (`"web-1"`, `"web-2"`) and fallback `SOLEUR_HOST_ID` values joined to `host_identity` boot source + `boot_id`/numeric server ID, and connection-class zero counts |
| Sole-copy `/mnt/data` source, generation worktrees, uncommitted `.git/index`, and CLI transcripts on volume `106443278` | A workspace user's only source and uncommitted work | Wrong-volume attachment, format/rekey/passphrase rotation, unopened mapper, absent-create onto an assigned/mounted volume, or root-disk fallback destroys/corrupts the only copy or redirects writes | Same-volume/no-format/no-rekey evidence, F unassigned readback, primary mapper/cipher/keysize/escrow proof, offline header/keyslot binding, sentinel-backed write paths, exact inventory, and tested personal-data restore or explicit documented risk acceptance |
| Web-2 read-only admission and connection-class census | Read-only apex visitors versus users with agent sessions, write leases, raw-relay/exec/deploy-peer POST, or unflushed work | Read-only service is mistaken for workspace correctness, an active writer survives restoration, or bounded connection refusal removes users without approval | Route/method/frame-specific admission, correct mapper/lease generation, complete existing serve-gate chain, separate zero counts for every class at B1/B4/B5, and reserved maintenance approval/communication for any refusal |
| `cloudflare_record.app`, LB pool/origins, retained proxied A-record fallback, and direct origins | Apex visitors using active LB, proxied fallback, or direct routes | Stale old IP, zero healthy origins, or fallback/direct traffic bypasses freeze, pause, lease-owner, or TLS controls | Pre-Q healthy web-2 fallback, active-LB precedence and fallback proof without LB disable, preventive refusal controls for every route, separate origin/apex readbacks, loss-of-precedence injection, and post-apex fallback/direct censuses |
| `ssh.`, `deploy.`, and `registry.` ingress, connector identities/host keys, deploy served `build_sha`, and registry read artifacts | Release operators and users of management routes | Failover or holder/origin flip sends a route to a stale/wrong host, removes the sole usable connector, locks operators out, or produces a green check for the wrong SHA/target | Per-route old/new state and partial-failure classification, wrong-host/stale-holder/unauthenticated/wrong-SHA/registry-failure fixtures, authenticated readbacks before Q and post-`DEPLOY_FAILBACK` exit readback (live tunnel + authenticated new-web-1 deploy TLS/served-SHA) before `FINAL_RELEASE` |
| `webhook.service` `:9000`, stunnel `:9443`, readiness invocation, `DENIED_PORTS`, peer payload, and served SHA | Deploy-webhook peers and users relying on private-network control plane | Stale or semantically conflicted listener handoff leaves wildcard/alternate listener or wrong CA/target while port-only readiness passes, dropping hooks or preserving exposure and enabling false claims | Exact versioned handoff plus listener-owned runtime bind, readiness, denied-port, TLS-peer/target, served-SHA, and holder evidence bound to exact run IDs before AC15 or any public claim |
| Recovery state machine and evidence bundle | Workspace, release, and support users after crash/partial mutation | Absent-create onto an assigned/mounted volume, duplicate mutation, data loss, or prolonged outage | Complete fresh live inventory, canonical phase/command index, last success marker, coherent image/config pair, UNKNOWN/HOLD terminators, and new attempt-1 approval linkage |
| G1 phase-plan/physical-identity/command-manifest guard — second-order surface | Downstream workspace, apex, release, and management users affected when a fail-open guard authorizes a bad mutation | Out-of-scope address/ID/semantic command or post-grade plan substitution causes sole-copy, LB/DNS, or management-plane damage | Semantic allowlist for every command, malformed/empty/duplicate/noncanonical refusal, manifest recomputation, physical ID/placement grading, valid-digest unauthorized-command mutants, and `SHA256(graded plan) == SHA256(applied plan)` readback |
| Retained root disk and exact inventory readers | Workspace users and legal/support owners, including historical working-copy, resume-transcript, and DSAR-export data subjects | Root-disk fallback writes, silent inventory drift, or retained pre-2026-12-07 residue outside LUKS and account-erasure/DSAR handling; D38 “next replace clears residue” is false for `keep_disk=true` | Exact path/type/size/hash comparison, sentinel before writers/containers, root-disk ID/state/size/image/attachment/purpose/disposition and residue/access/retention review, Art. 5(2) decommission record before roster retirement, and separate CLO/CMO/operator disposition; no deletion or secure-erasure claim here |
| User-facing incident/status/holding messages and safe retry/abort/unpause instructions | Workspace, release, and support users after crash or partial mutation | UNKNOWN/HOLD prolongs outage without an owner/deduplicated destination/cadence while users retry writes or releases into an unsafe state and amplify damage | Named incident/support owners, concrete deduplicated destination, approved phase-specific messages/cadence, safe holding/abort/unpause criteria, and synthetic notification readback before production; currently unassigned and HOLD |
| Public plan/PR/evidence excerpts and machine-readable posture rows | Users relying on security/privacy wording | Overbroad loopback, PQ, pinned-CA, encryption, verification, or erasure claims, including attaching `not-publicly-claimed` to an already public LUKS store | Claim-to-evidence matrix and cross-document consistency gate approved by CLO/CMO, field-level minimization review, #14409/#14367 qualifications, and new-claim-only `not-publicly-claimed` scope; no legal/ledger edit here |
| In-flight DSAR export staging/temp files (`repository-store` export sourcing), pending cross-host account-erasure queue/reconciler confirmations, and statutory 1-month response-deadline fallback tracker (`legal@jikigai.com`) | Data subjects with active in-flight GDPR export or account-erasure requests during Q/F/R/failover | Silent drop, duplicate or root-disk-leaked export temp copy, partial-host erasure with stale confirmation, or missed 1-month statutory GDPR response deadline | `DSAR/Erasure Continuity Matrix` controls, `TS5` interruption fixtures, mapper-backed staging, reconciler handoff/pending-retry idempotence, and named `legal@jikigai.com` fallback-deadline ownership gate |

One replacement mistake can interrupt releases for every user or destroy the only workspace copy, so this is not a tooling-only `none` tier.

## Observability

Every new observability signal needs an existing-reader extension and a synthetic positive control through the actual no-SSH path, including detection and readback. Otherwise it is `uncovered=HOLD`. No generic collector, new persistent evidence store, or unapproved alert-SQL change is permitted. The existing `SOLEUR_WEBHOOK_TLS_HEALTH` probe and baseline 123 cover only the existing TLS floor, not these replacement signals.

| Signal | Existing reader to extend | Required synthetic positive control through no-SSH path | Current status |
|---|---|---|---|
| Continuous freeze/pause and refusal | Pino quiet-window reporter (`WARN+`, `level >= 40` to clear Vector `app_container_warn_filter`) → L3 Vector/Better Stack existing query path | Flag error/fallback/stale/malformed/exempt/untracked-start cases must emit UNKNOWN/HOLD and prove refusal/readback | `uncovered=HOLD`; current implementation fails open |
| Sessions/connections/leases and zero unflushed | Existing session/lease reporters and L3 Better Stack field-isolated queries | Every connection class, dirty/pending/active-lease/open-connection, and invalid-count fixture must refuse, never map to zero or read-only | `uncovered=HOLD` |
| Strict boot and new numeric identity/attestation | `fresh-host-boot-trail.sh` strict mode + L5 Sentry/L3 readers + L6 attestation | Predecessor `boot_id`, missing server ID/epoch, null treated as identity, attestation mismatch, and stale rows must block serve and read back refusal | Partial reader exists; new join/control `uncovered=HOLD` |
| Mapper/cipher/escrow/no-format/offline header | Existing LUKS monitor/provisioner rows and L6 workflow readback | Wrong device, `formatted`, mapper inactive, cipher/keysize/escrow/header/keyslot failure fixtures must block writers and emit detection/readback | `uncovered=HOLD` for required primary render and header binding |
| Exact inventory, persistent write sinks, and release delta | Existing boot/provisioner evidence readers and L6 inventory evidence | Missing/additional/changed path/type/size/hash/symlink, root-fallback, and unexpected release-delta fixtures must refuse before writers/containers and at B5 | `uncovered=HOLD` |
| Provisioner/host-key parity | Existing provisioner parity and reviewed pin readers | Missing web-1 item, reused web-2 row, TOFU/ad-hoc dial, stale pin, or dial before concluded pin merge must block serve | `uncovered=HOLD`; all 28/10 evidence absent |
| Q4 quiescence/actual off | Sanctioned `web1-host-quiesce.yml` off-host controls + L6 provider readback | Clean writer stop, sync/unmount/cryptclose, mapper-inactive, and actual provider `status="off"` need off-host detection/readback | Channel absent; Q4 `uncovered=HOLD` |
| Management failover and partial routes | Side-effect-free `scripts/tunnel-connector-census.sh` + existing authenticated workflow readers | Wrong host, stale holder, `census_unavailable`, `version_unreadable`, unauthenticated dial, wrong served SHA, registry failure, and split `ssh.`/`deploy.`/fallback fixtures must hold Q and read back classification | `uncovered=HOLD`; no failover landed |
| Q/F/R recovery and command terminators | L6 workflow logs, saved-plan gates, and immutable run evidence | Duplicate, crash, timeout, lost runner, stale approval, valid-digest unauthorized command, plan swap, partial boundary, and readback mismatch must terminate dispatch and classify UNKNOWN/HOLD | `uncovered=HOLD` |
| Final release/B5/partial unpause | L6 release/peer evidence + existing session/lease/inventory readers | Release failure, unexpected release delta, release-created work, B5 failure, and per-host/route partial or uncertain unpause must refuse unpause and read back state | `uncovered=HOLD` |
| Retained root disk and residue | L6 sanctioned Hetzner readback + legal/decommission evidence readers | Missing ID/state/size/image/attachment/purpose/disposition/residue/Art. 5(2) record must block closure; no secure-erasure inference | `uncovered=HOLD` |
| LB/DNS active precedence and fallback | Existing Cloudflare/LB/apex readbacks and continuity probe | Pre-Q fallback not healthy, stale apex, zero healthy origins, loss of active-LB precedence, fallback/direct traffic, and weight-0-only evidence must refuse the applicable mutation | `uncovered=HOLD` |
| DSAR/erasure continuity | Existing reconciler/export/pending-erasure readers and L6 workflow evidence | Export-temp interruption, cross-host erasure handoff, pending retry, retained working copy, and fallback-deadline fixtures must preserve continuity or HOLD | `uncovered=HOLD`; owners unassigned |
| Webhook TLS runtime qualifications | Existing `SOLEUR_WEBHOOK_TLS_HEALTH` and #14409/#14367 readers | Existing probe remains only a floor; runtime bind and compiled-CA/peer-target controls remain separate | Open qualifications; no universal claim |

```yaml
liveness_signal:
  what: "Existing private-network webhook TLS health rows SOLEUR_WEBHOOK_TLS_HEALTH only; this is not replacement readiness or AC11 evidence"
  cadence: "Existing emitter schedule; trailing 16-minute read for this existing TLS floor only"
  alert_target: "Existing webhook TLS monitors and apply/replace/release failure routes; no alert-SQL change in this correction"
  configured_in: "Existing soleur-webhook-tls.sh, vector.toml, and scripts/betterstack-query.sh; no generic collector"
error_reporting:
  destination: "L6 GitHub Actions logs and immutable run evidence; existing pino/Vector/Better Stack and Sentry readers"
  fail_loud: "UNKNOWN/HOLD on unreadable, stale, malformed, fallback, exempt, untracked, partial, or uncertain evidence"
failure_modes:
  - mode: "Freeze or admission fails open"
    detection: "pino quiet-window reporter (WARN+, level >= 40) → L3 Vector journald/Better Stack plus L6 workflow run log / ::error:: synthetic refusal control"
    alert_route: "Existing action-required route; accountable destination unassigned — HOLD"
  - mode: "Write-capable session, connection, lease, or unflushed work is misclassified as zero/read-only"
    detection: "pino / L3 Vector journald session/lease reporters and field-isolated queries plus L6 workflow run log connection-class fixtures"
    alert_route: "Existing Q/restoration refusal; incident owner unassigned — HOLD"
  - mode: "Q4 guest quiescence, unmount/cryptclose, or actual provider off fails or channel is absent"
    detection: "L6 workflow run log / ::error:: from sanctioned web1-host-quiesce.yml off-host controls and provider status=off readback"
    alert_route: "Q4 HOLD; channel absent and incident owner unassigned"
  - mode: "New host uses predecessor or attestation-mismatched identity"
    detection: "L6 workflow run log fresh-host-boot-trail/attestation plus L5 Sentry release context and L3 Vector journald readiness rows"
    alert_route: "Strict boot refusal; host does not serve"
  - mode: "Wrong mapper, format, escrow/header/keyslot, or root-disk fallback"
    detection: "L3 Vector journald LUKS monitor/provisioner rows plus L6 workflow run log / ::error:: mapper/header/write-sink readback"
    alert_route: "Writers remain stopped; recovery classification required"
  - mode: "Inventory or release delta drifts"
    detection: "L6 workflow run log / ::error:: exact path/type/size/hash/symlink comparison against original plus pre-approved release delta"
    alert_route: "B5 refusal; no unpause or retroactive baseline"
  - mode: "Provisioner or host-key parity is missing, stale, TOFU, or reused from web-2"
    detection: "L6 workflow run log / ::error:: provisioner parity and reviewed pin readback plus L3 Vector journald host-key checks"
    alert_route: "Serve refusal; host remains drained"
  - mode: "Management route fails over partially or to the wrong host/SHA"
    detection: "L6 workflow run log / ::error:: side-effect-free connector census and authenticated route/readback evidence"
    alert_route: "Q HOLD and per-route classification; incident owner unassigned — HOLD"
  - mode: "Recovery command duplicates, crashes, or has uncertain result"
    detection: "L6 workflow run log / ::error::, semantic manifest grading, and immutable run evidence"
    alert_route: "Entire-dispatch terminator and UNKNOWN/HOLD"
  - mode: "Final release or B5 fails, or unpause is partial/uncertain"
    detection: "L6 workflow run log / ::error:: release/peer matrix plus pino / L3 Vector journald session/lease/inventory readers"
    alert_route: "Freeze remains; no release retry or unpause without new approval"
  - mode: "Retained root disk or historical residue is unaccounted"
    detection: "L6 workflow run log / ::error:: retained-disk readback and legal/decommission evidence"
    alert_route: "Closure HOLD; separate CLO/operator disposition required"
  - mode: "LB/DNS fallback is stale or bypasses admission controls"
    detection: "L6 workflow run log / ::error:: Cloudflare/LB/apex readbacks and L3 Vector journald continuity/traffic censuses"
    alert_route: "Applicable mutation refused; no LB disable or old-IP restoration"
  - mode: "DSAR export or erasure continuity is interrupted"
    detection: "pino / L3 Vector journald reconciler/export/pending-erasure rows plus L6 workflow run log / ::error:: interruption fixtures"
    alert_route: "Continuity HOLD; support/deadline owner unassigned"
  - mode: "Public posture wording contradicts canonical disclosures"
    detection: "L6 workflow run log / ::error:: claim-to-evidence and cross-document consistency review"
    alert_route: "External reuse HOLD pending CLO/CMO/operator review"
logs:
  where: "Existing GitHub Actions, Sentry, pino/Vector/Better Stack, and sanctioned provider readback surfaces"
  retention: "Existing retention only; field-level access/retention/deletion review remains required; no new store"
discoverability_test:
  command: "bash scripts/betterstack-query.sh --since 16m --grep SOLEUR_WEBHOOK_TLS_HEALTH --limit 5"
  expected_output: "SOLEUR_WEBHOOK_TLS_HEALTH"
  credentials_required: "Doppler soleur/prd_terraform BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} — Better Stack Logs exposes no unauthenticated read surface, and no public endpoint proves these host-local private-network TLS rows without SSH; a source grep proves only the emitter exists"
```

### Failure, Ownership, and Evidence Matrix

| Boundary/failure | Automated owner | Evidence owner | Accountable incident role | Required result |
|---|---|---|---|---|
| B1/B2 freeze, drain, weight | Sanctioned Q workflow | Existing session/lease/LB readers | Founder (Jean) — assigned 2026-12-22 | Fresh proof/readback or entire dispatch terminates |
| Q4 quiescence/actual off | `web1-host-quiesce.yml` — absent | Off-host positive controls + provider readback | Founder (Jean) — assigned 2026-12-22 | No Q4 until channel and controls exist |
| F detach/readback | Sanctioned F saved-plan workflow | Fresh Hetzner volume/server readback | Founder (Jean) — assigned 2026-12-22 | Unassigned proof or UNKNOWN; no retry/R |
| R partial/uncertain result | Sanctioned R saved-plan workflow | Complete fresh live inventory + identity attestation | Founder (Jean) — assigned 2026-12-22 | Stop dispatch; new attempt-1 classification/plan/approval |
| Management failover/partial routes | Separate sanctioned management workflow | Connector census + authenticated per-route readers | Founder (Jean) — assigned 2026-12-22 | Q blocked until every route and fallback is green |
| B3 origin/apex | Separate sanctioned LB and DNS saved-plan workflows | Active-LB/fallback/apex/served-SHA readers | Founder (Jean) — assigned 2026-12-22 | Separate proof and readback for each mutation; no bundle reuse |
| B4 restore/deploy failback/final release/B5/unpause | Separate manifest commands | Session/lease/release/peer/inventory/holder readers | Founder (Jean) — assigned 2026-12-22 | No implicit failback/release/unpause; fresh evidence each time |
| Host-key/parity | Separate exception submanifest | Off-host fingerprints/reviewed pins/existing parity readers | Founder (Jean) — assigned 2026-12-22 | Separate approval and freshness gate for every command |
| DSAR/erasure continuity | Existing reconcilers/export workflows | Export/temp/pending-erasure/cross-host readers | Founder (Jean) — assigned 2026-12-22 | Continuity proof or HOLD before Q/serve/unpause |
| User communication | No approved automated communication path | Single dedicated GitHub `action-required` issue (dedupe key + update/close lifecycle; approved 2026-12-22) | Founder (Jean) — sole owner for incident commander, technical, support communicator, on-call (assigned 2026-12-22) | Bounded Mon–Fri CET window and drain-window connection refusal authorized for planning; specific message copy/cadence approved before production |
| Public evidence/claims | Read-only claim-review workflow | Field-level minimization and claim-to-evidence matrix | Zero external reuse — operator ruling 2026-12-22 | Strictly internal technical review only; zero public claims or marketing reuse |

### Support-Facing Holding, Abort, and Unpause Matrix

This is a planning matrix, not an approved communication plan. Every message, cadence, destination, and accountable owner remains **unapproved/unassigned — HOLD**.

| Canonical phase | User impact and safe holding state | Abort trigger and required evidence | Message/cadence/owner status |
|---|---|---|---|
| Q1/Q2 | New agent sessions and writers refused; only proven read-only classes may continue on eligible web-2 | Any fail-open read, untracked start, write-capable connection/lease, or stale census → freeze and terminate dispatch | Unapproved — HOLD |
| Q3/Q4 | Weights unchanged until B1; old web-1 drained before compliant shutdown | B1 class failure, web-2 ineligibility, missing quiescence channel, or actual-off/readback failure → UNKNOWN/HOLD | Unapproved — HOLD |
| F/R | Volume preserved; old host off; new host absent/drained; healthy web-2 fallback retained | F readback mismatch, R partial failure, attestation mismatch, or exact-tuple proof absent → no next command | Unapproved — HOLD |
| VERIFY/LB_REPOINT/APEX_UPDATE | New web-1 drained until strict read-only eligibility; healthy web-2 fallback preserved | Missing parity/host key/inventory, loss of active-LB precedence, or apex readback failure → no restoration | Unapproved — HOLD |
| RESTORE/DEPLOY_FAILBACK/FINAL_RELEASE | Restoration only after B4; deploy origin moves only to eligible new web-1; peer matrix explicit | Connection-class failure, failback/readback failure, release failure, or unexpected peer target → freeze; no automatic reversal/retry | Unapproved — HOLD |
| POST_RELEASE_VERIFY/UNPAUSE | Writers remain frozen until B5; only expected release deltas permitted | B5 failure, unexpected inventory/work, or partial/uncertain unpause → no unpause; new approval required | Unapproved — HOLD |
| LISTENER_HANDOFF | No listener action; current semantic-rebase HOLD | #14408 ordering conflict or missing immutable loopback-delivery path → no handoff | Unapproved — HOLD |

### DSAR/Erasure Continuity Matrix

| Flow | Required continuity evidence and synthesized interruption cases | Owner/status |
|---|---|---|
| DSAR export and repository-store sourcing | Export temp cleanup, mapper-backed staging, exact export identity, and safe resume after Q/failover; interrupt export before/during/after temp write and prove no root-disk residue or duplicate export | Support/deadline owner unassigned — HOLD |
| Cross-host erasure and pending retries | Open-erasure draining or continuation, reconciler handoff/startup, pending-retry idempotence, and retained-working-copy census on every host; inject stale confirmation and partial host failure | Support/reconciler owner unassigned — HOLD |
| Retained root disk and historical copies | Residue/access/retention/Art. 17 assessment, Art. 5(2) decommission record before roster retirement, and DSAR continuity for historical working copies/resume transcripts/temp exports | CLO/operator disposition unassigned — HOLD |
| Response-deadline fallback | Approved `legal@jikigai.com` fallback ownership and one-month response-deadline tracking during drained/failover states; synthesize missed automatic path and prove escalation/readback | Founder (Jean) assigned deadline owner (2026-12-22); message/cadence finalized before production |

### Evidence Retention, Redaction, and Crash Consistency

- The repository is public. Saved plans can contain cleartext secrets and must be excluded or redacted; hashing a plan or evidence bundle does not redact its contents. Secrets are referenced by name only in the manifest. Later redaction does not erase public Git history.
- Evidence bundles carry SHA256, timestamp, and validity bound and are linked to exact PR/run IDs. Retention uses existing workflow/Sentry/Better Stack/provider surfaces; no new persistent evidence store or retention change is approved. Per-surface access, retention, and deletion rules remain subject to CLO review.
- Immutable PR/run evidence supports audit and replay refusal but cannot make a crashed or timed-out mutation atomic. Any uncertain result remains UNKNOWN/HOLD until fresh live classification and a new linked attempt-1 approval exist.

**Public-evidence minimization register — current-artifact review is incomplete and external reuse is HOLD.** Retention below is for technical review only, not acceptance for publication or external excerpting.

| Data category | Purpose and current disposition | Required acceptance before external reuse |
|---|---|---|
| Exact server/volume/placement/root-disk/Primary-IP identities | Needed to grade physical identity and recovery; retained in technical artifacts, not claimed minimized | Operator/CLO/CMO field-level necessity and targeting-risk decision |
| Private addresses, connector UUIDs, Sentry event identity, and session counts | Needed for holder-specific evidence; raw values must not be replicated into summaries by default | Aggregate/alias public derivatives and document any intentional exception |
| Doppler/mapper/key-custody and CA/security residuals | Needed to avoid overclaiming; raw attack detail is excerptable | Claim review and restricted evidence path; no launch/community reuse |
| Dependabot IDs/severities and connector-specific PQ wording | Historical/qualifier evidence only; not current fleet posture | Keep scope qualifiers adjacent or omit raw detail from public summaries |
| Saved plans, rendered templates, and evidence bundles | May contain secrets or sensitive topology; excluded/redacted before publication, with secrets named only | Surface-specific access/retention/deletion review; hashing is not redaction |

## Encryption Posture

No new persistent store, connection, recipient, retention surface, or alert-SQL change is introduced by this correction. The existing sole-copy volume and all key/header/escrow resources remain in place; no tmpfs store kind or `non_iac_stores` entry is added.

**Disclosure conflict and claim scope:** the canonical encryption ledger and privacy policy already publicly claim LUKS for the workspace store, and the ledger includes `live_verification: available`. Existing workspace LUKS must not be described as non-public. The required `disclosed_as: "not-publicly-claimed"` below is structurally scoped only to genuinely new replacement-arm verification claims; it is not attached to the existing store's public posture. CLO/CMO reconciliation is required before external reuse. No legal-document or canonical-ledger edit is authorized.

```yaml
at_rest:
  - store: "new web-1 replacement-arm verification claim only (no new store; existing hcloud_volume.workspaces_luks public posture unchanged)"
    mechanism: "luks"
    claim_scope: "new replacement-arm verification only; existing workspace LUKS is publicly disclosed in the privacy policy and canonical ledger"
    pqc_status: "unverified"
    evidence: "Existing public disclosures provide context only; future exact mapper/cipher/inventory proof is required for the new arm; no new universal-encryption claim"
    defends_against: "seized/RMA'd disk and raw volume snapshots while the mapper is closed"
    does_not_defend: "root/host compromise, leaked passphrase or escrow, an unlocked host, detached/unmounted volume, wrong-server attachment, root-disk fallback, retained-root-disk exposure/residue, or forged inventory telemetry"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable for this replacement arm: existing mapper/cipher/exact-inventory proof is a pre-serve gate, not a current claim"
in_transit:
  - connection: "new replacement-arm verification claim for the existing web-host peer deploy-peer and deploy-status TLS client transport to private-IP :9443 terminator; configuration unchanged and later loopback listener separate"
    claim_scope: "new replacement-arm verification only; existing TLS client transport is preserved and no new transport posture is claimed"
    enforced_at: "Existing ci-deploy.sh fan_out_to_peers, cat-deploy-state.sh _peer_fetch, webhook-tls.conf.tmpl, webhook.service"
    tls: "Existing TLS client transport preserved; no new universal-encryption or loopback-verified claim"
    min_tls_version: "1.3"
    cert_verification: "on"
    pqc_kex: "classical-exception"
    pqc_evidence: "stunnel4/Ubuntu 24.04/OpenSSL 3.0 construction; exact forward negotiated group is unmeasured"
    does_not_defend: "compromised host/root or R2 state reader; shared multi-IP-SAN key custody and cross-host impersonation; no per-host revocation; forged telemetry; classical harvest-now-decrypt-later; compiled-CA directory and non-RFC1918 roster targets (#14367); exact deployed socket/private-interface evidence (#14409)"
    disclosed_as: "not-publicly-claimed"
```

### Claim-to-Evidence Consistency Matrix

| Claim surface | Evidence and required wording | External-reuse status |
|---|---|---|
| Existing workspace LUKS mechanism | Privacy policy and canonical ledger already disclose it, with existing `live_verification: available`; describe only that existing public posture and its residuals | CLO/CMO reconciliation required; no edit or broadening here |
| New replacement-arm at-rest verification | Exact primary render, mapper/cipher/keysize/escrow/header/keyslot, and exact inventory are absent; `not-publicly-claimed` applies only to this new verification claim and `live_verification` is unavailable | HOLD until exact-tuple evidence and claim review exist |
| Existing TLS client transport | Configuration is preserved; exact forward negotiated group is unmeasured and #14409/#14367 remain open; no universal-encryption or pinned-CA-only claim | HOLD for external reuse; connector-specific evidence is not fleet evidence |
| Later loopback listener | Separate listener vehicle and listener-owned runtime bind/readiness/denied-port/TLS-peer evidence are mandatory; current #14408 ordering is a semantic-rebase HOLD | No loopback-verified claim or listener action authorized |
| Retained root disk and erasure | `keep_disk=true` retains historical residue; no secure-erasure or “next replace clears residue” claim; Art. 5(2) decommission and Art. 17 review are required | Separate CLO/operator disposition required; deletion/sanitization not authorized |
| PQ and dependency wording | Scheduled connector result is connector-specific only; Dependabot alerts are historical/pre-existing in unchanged lockfiles and not a current fleet claim | Keep qualifiers adjacent or omit raw detail from public summaries |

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

### Guard 1 — Phase plan, physical identity, semantic command, and manifest allowlist

**Property.** Every Q/F/R/verification saved plan and manifest command contains only authorized addresses, actions, changed attributes, physical old/new IDs or explicit pre-create nulls, semantic command inputs, and readbacks, with no volume/key/escrow/web-2 mutation and no ungraded apply, command, or triggering merge. Digest equality is necessary but not sufficient.

**Assembly.** Each saved plan flows independently through `web_host_replace_gate`, `ci_key_rotation_gate` + `ci_key_rotation_bound`, `bastion_connector_guard_plan`, and `stock_preflight_gate`, then binds exact graded bytes before sanctioned GitHub Actions apply. The read-only `preview` job validates `soleur.command_manifest.v1`, applies RFC 8785/JCS plus schema rules, recomputes `command_manifest_sha256`, and emits the digest/validity bound without apply/dispatch/host-key-write credentials. Independent actuation recomputes the digest, enforces the per-command semantic allowlist, and proves `SHA256(graded plan) == SHA256(applied plan)`. R uses old ID + graded computed reference + `new_server_id=null`; read-only `soleur.identity_attestation.v1` binds actual post-create identity before the next command. F's singleton `removed` shape and R's re-declared attachment have distinct digests. Read-only verdict jobs and independently credentialed actuation implement AP-024 while its advisory remains taste.

**Mutation matrix:**

| Mutation | Expected |
|---|---|
| Add web-2 server/NIC/volume change or any DNS/LB/tunnel/provisioner change to R | RED — out-of-scope address |
| Delete/format/rekey volume `106443278`, substitute another volume ID, or attach it to a disposable host | RED — sole-copy identity violation |
| Change web-1 before.id from `123931471`, web-2 ID from `181190882`, or placement resolution from `1739811` | RED — physical identity mismatch |
| Grade placement only from `ignore_changes` or allow the placement-group resource an action | RED — create behavior/live membership unproven |
| Empty/malformed plan/manifest, duplicate key, non-I-JSON number, unknown field, noncanonical encoding, or missing `resource_changes` | RED — fail closed, never vacuous pass |
| Treat pre-create `new_server_id=null` as identity proof, hand-enter a new ID, edit an approved manifest post-hoc, or use attestation as mutation approval | RED — pre/post-create identity violation |
| Compliant first address followed by a second unauthorized attribute/command, or valid digest with unauthorized workflow/ref/input/target/flag/route semantics | RED — every member and semantic command is graded |
| Substitute plan bytes after grading or fail applied-byte equality | RED — post-grade substitution refused |
| Reapply a saved plan or rerun after failed/partial/crash/timeout/lost-runner/uncertain result | RED — UNKNOWN/HOLD; fresh attempt-1 classification/plan/manifest/evidence/approval required |
| Change weights before Q1/Q2/B1, treat weight 0 as drained, reuse B2 for F or B3 for apex, or reuse any bundle across mutations | RED — ordering/freshness violation |
| Use direct guest/vendor argv, interactive SSH, `docker exec`, or `journalctl` as a shortcut, or give a read-only verdict job write credentials | RED — noncompliant execution/diagnosis/credential channel |
| Restore weights without B4, run final release without separate deploy-only failback/approval, or unpause without B5 | RED — restoration/release sequencing violation |
| Allow an independent push/workflow_run release or pin merge during the freeze | RED — continuous trigger-containment violation |

### Guard 2 — Strict identity, exact inventory, retained root disk, and recovery evidence

**Property.** A new host serves only when the pre-create manifest and post-create read-only attestation prove the exact post-prerequisite identity tuple and strict `boot_id`, the existing mapper opened without format, exact inventory matches, retained root disk/residue is accounted for, offline header/keyslot and Primary-IP identity are bound, and every provisioner/parity item passes. Recovery selects only the arm justified by fresh live state.

**Assembly.** Post-prerequisite merge/config SHA, source/rendered cloud-init/template SHA256, exact app image digest, actual numeric Hetzner image ID before/after create, and Terraform/provider pins flow into the manifest and attestation. Apply epoch and actual new numeric ID flow to `fresh-host-boot-trail.sh` strict mode, existing readiness/probe readers, post-R lease-generation/roster join (`SOLEUR_HOST_ROSTER` `"web-1"` → `"10.0.1.10"` joined to `host_identity` boot source + `boot_id`/new server ID), volume/attachment readback, exact inventory comparison, retained-root-disk/residue record, offline header backup/keyslot-generation readback, pre-F old Primary-IP and post-create new Primary-IP identity, and the 28/10 parity census. Recovery classification flows from apply log + complete fresh live server/volume inventory + assignment/mount/writer reads to the existing-battery selector and a new authorized plan.

**Mutation matrix:**

| Mutation | Expected |
|---|---|
| Use predecessor `boot_id`, hostname alone, stale pre-R `"web-1"` lease/roster row, missing actual new numeric server ID, `latest`, standby/web-class render, or null as identity evidence | RED / UNRESOLVED — identity/config not proven |
| Report `formatted`, changed passphrase, wrong volume/mapper, missing LUKS UUID/keyslot/header/Primary-IP binding, or any inventory path/type/size/hash mismatch | RED — host remains drained |
| Accept “inventory not below baseline,” start writers/containers before sentinel readback, or accept unexpected release-delta drift | RED — exact-inventory violation |
| Omit retained root-disk ID/state/size/image/attachment/purpose/disposition/residue/Art. 5(2) record, reuse D38 next-replace-clears wording, or claim secure erasure | RED — accountability/legal evidence missing |
| Classify absent from `.configuration`, hostname, stock, or pinned-ID list alone, or while assignment/mount/writer state is unknown | RED — declaration/stock is not live state |
| Use historical parent/LKG with the new arm without a coherent post-prerequisite pair or byte-compatibility proof | RED — recovery coherence violation |
| Skip Q/F/R for destructive recovery, retry F after uncertain readback, automatically destroy again after verification failure, or rerun uncertain final release/unpause | RED — explicit classification and new authorization required |
| Reuse web-2 host key/boot ID/server ID/inventory/serve row for web-1, or reuse different-ID/disposable provider evidence for AC2 | RED — evidence substitution; supplemental research only |
| Missing provisioner/parity/boot/mapper/inventory/root-disk/header/live API evidence | UNRESOLVED — never healthy, absent, or serve-eligible |

### Guard 3 — Fail-closed freeze, connection classes, management, and connector gate

**Property.** No weight change or destroy occurs until continuous fail-closed freeze/pause, connection-class drain, fleet-wide zero-unflushed proof, reviewed management failover with healthy pre-Q web-2 fallback, and every committed connector holder's fresh identity/health evidence pass.

**Assembly.** Every entry route (including background repo-setup clone) registers before its gate and releases in `finally`; `exemptConfigured=false`, discriminated authoritative/unknown flag reads, and positive refusal controls are mandatory. Every generation on both hosts flows through dirty/pending/lease/replication census (covering verified `var.web_hosts` keys and fallback `SOLEUR_HOST_ID` values joined to `host_identity` boot source + `boot_id`/numeric server ID) and the exact B1/B4/B5 connection-class table (including post-restoration web-2 drain to `0` open customer HTTP/WebSocket connections before B5/UNPAUSE); unclassified/unreadable classes count as write-capable. Cloudflare connections flow through committed lock and holder identity elimination; Better Stack rows flow through exact fractional trailing-16-minute per-holder unions. `scripts/tunnel-connector-census.sh` and its existing test classify holder state, with `census_unavailable` and `version_unreadable` mapped to UNKNOWN/HOLD. Reviewed `ssh.`/`deploy.` failover, authenticated surviving-target checks, and the separate pre-Q healthy retained apex/fallback mutation precede Q. Exact stock/placement/attachment reads and manifest approval flow through the final gate.

**Mutation matrix:**

| Mutation | Expected |
|---|---|
| Require `agent_sessions_live=0` in Q1 instead of draining in Q2 | RED — incorrect phase ordering |
| Flag read error/fallback, synthetic exemption, invalid count mapped to zero/read-only, stale/missing/malformed row, exempt pass, or untracked start | UNKNOWN/HOLD — never allow or treat as zero/read-only |
| Dirty worktree, lock/temp artifact, pending backup/overlay, active write lease/session, write-capable connection, or replication backlog | RED — zero-unflushed/drain not proven |
| Agent session, write lease, active writer, raw-relay/exec/deploy-peer POST, old-web-1 connection at B1, or surviving open customer HTTP/WebSocket connection on drained web-2 at B5 remains | RED — connection-class zero count failed |
| Web-2 weight>0 without complete serve-gate/workspace-read eligibility, or retained fallback targets old/destroyed web-1 before Q | RED — eligibility/fallback prerequisite missing |
| Sole live connector, `census_unavailable`, `version_unreadable`, stale holder ID, holder missing from union, wrong served SHA, or summed overlapping counts | RED / UNRESOLVED — identity/service not proven |
| Q starts before reviewed management failover, healthy pre-Q fallback, and authenticated bastion/web-2 deploy/registry readbacks | RED — management-plane prerequisite missing |
| Stock/placement/attachment read is stale or unavailable | RED — point-in-time proof missing |
| Production command/triggering merge lacks its own verbatim approval and same-turn terminal watch, or an independent release starts during freeze | RED — no mutation/dispatch |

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
| Singleton Q → F(detach) → R candidate | "Refuse a web-1 rebirth outright while the attachment is web-1-bound, and route it through an explicit runbook." | inferred — CTO-ruled candidate, not operator-specified; operator settled the singleton scope |
| Attachment `for_each` and generic conditional birth | Original asks 3 and 4 | descoped — operator scope |
| Web-1-specific recovery create | — | inferred — safety arm only; generic birth remains refused |
| `web1-freeze-admission-prerequisite`, management failover before Q, and host-key capture | — | inferred — CTO rulings; separate prerequisite vehicles |
| Sanctioned `web1-host-quiesce.yml` Q4 workflow | — | inferred — CTO compliant-channel ruling; currently absent and HOLD |
| Fail-closed Q1–Q4, five evidence boundaries, pre-create manifest/attestation, phase/command recovery | — | inferred — CTO rulings and sole-copy/user-impact requirements |
| Existing batteries/readers (including `scripts/tunnel-connector-census.test.sh`) and reusable `web1-host-replace.yml` | — | inferred — simplification ruling and caller byte ceiling |
| Discoverability baseline 122→123 | — | inferred — one genuine credential declaration; declaration count only, not AC11 proof |
| #14419 separate tooling repair | — | inferred — CTO rejected the first override and required a separately scoped P1 vehicle |
| Maximum-11-file listener/records cap | — | CTO Re-scope Item 4, 2026-12-18 — settled; not reopened; present semantic-rebase HOLD on #14408 |

### Split Assessment

- Subsystems touched by the future replacement prerequisite: 5 — `apps/web-platform`, `.github`, `tests`, `knowledge-base`, `plugins/soleur`.
- Recommendation: **split by dependency, not convenience.** Six vehicles remain independent: #14419 tooling repair, replacement prerequisite, `web1-freeze-admission-prerequisite`, management failover, host-key capture, and the later maximum-11-file listener/records PR (presently a semantic-rebase HOLD). Never combine replacement and narrowing.

## Open Code-Review Overlap

- **#2197 (billing/rate-limiter and Sentry breadcrumbs):** acknowledged. This plan does not change those counts or billing/rate-limiter files; re-check before any later count change.
- **#13854 (graded apply and workflow-level keys):** directly applicable. The new callee must have exactly one graded apply line per sanctioned phase, `applyLineViolations` must evaluate every such line, and every host-creating workflow must refuse workflow-level `defaults:` and env keys outside the closed set. Existing parity suites require second-apply and workflow-level-key mutants.
- **#14397 (jump-holder flip):** acknowledged as a different vehicle, not folded in. Re-read its state and live jump holder before any replacement because `tunnel.tf` and `web-hosts-generic.test.sh` may conflict semantically as well as textually.
- **AP-024 architecture advisory:** accepted for operationalization (read-only verification jobs lack actuation credentials; independently credentialed actuation consumes only exact run ID, verdict, digest, and validity bound, recomputes the manifest, and still requires separate approval) while retaining its existing **taste** classification per CTO follow-up Item 8.

## Acceptance Criteria

Deterministic fixture-tested properties (AC0, AC4 logic, AC9 selector logic, AC12/AC13/AC14 local checks) are separated from explicitly labeled, separately approved live/ambient end-to-end gates (AC1 live reads, AC2 exact-tuple proof, AC3 live drain, AC5–AC8 live transitions/identities, AC10–AC11 live runs/readbacks, AC15 listener runtime verification).

### Planning and Evidence

- [ ] **AC0 — Planning-head integrity (`deterministic`):** discoverability baseline is 123 with PLACEMENT/TRUTH/NO-SUBSTITUTE provenance, targeted G1 passes on the exact head, and no production file or command is authorized by the planning diff. Baseline 123 counts declarations only and does not prove AC11.
- [ ] **AC1 — Fresh identity and evidence (`live/ambient`):** old server/volume/web-2/placement IDs, historical parent SHA/LKG digest, current stock, committed holders, per-holder health unions, current offline LUKS header backup bound to volume/keyslot generation, LUKS UUID, and old/new Primary-IP identity are re-read and bound to exact timestamps/run IDs. A coherent post-prerequisite config/image identity tuple is required before host/attachment recovery; empty/stale evidence is unresolved.
- [ ] **AC2 — Provider semantics (`live/ambient` — PRESENTLY UNMET):** under CTO follow-up Item 2, disposable evidence using different physical IDs or any volume other than `106443278` is **nonreusable** for AC2 (supplemental research only), and no disposable host may attach or mutate production volume `106443278`. Only a separately approved compliant exact-tuple proof (without production mutation) can close AC2 for continuous freeze, drain before weights, clean writer stops, fail-closed holder census, sync/unmount/cryptclose, actual off, F detach/unassigned/protection readback, R same-ID reattach within 300 seconds, primary mapper/cipher/keysize/escrow, exact inventory, and wire-level effective no-automount/no format/no automatic mount. Before any rehearsal create, bind a financial approval artifact covering current quote/invoice reconciliation, approved server selection, billable resource-hours, not-to-exceed spend cap (including rounding, tax/FX, snapshots, egress, and failure residue), separate cleanup budget/deadline/owner/evidence, recurring/transient/one-off schedule, CFO sign-off, and reserved spend authorization. If exact-tuple proof cannot be produced without production mutation, AC2 fails and Q → F(detach) → R is rejected rather than using production apply as initial proof.
- [ ] **AC3 — Fail-closed freeze and drained work (`deterministic` logic + `live/ambient` drain):** Q1 does not require agent zero; Q2 drains existing work and every connection class on old web-1 with weights unchanged (traffic-dependent HOLD unless bounded refusal of new read-only connections receives reserved maintenance approval); B1 proves fleet-wide zero unflushed work and the exact B1 connection-class zero counts immediately before one atomic Q3 weight apply. Every error/fallback/stale/missing/malformed/exempt/untracked condition is UNKNOWN/HOLD. Restoration enforces post-restoration web-2 connection drain (`0` open customer HTTP/WebSocket connections on drained web-2 before B5/UNPAUSE), post-R lease-generation/roster join (`SOLEUR_HOST_ROSTER` `"web-1"` → `"10.0.1.10"` joined to `host_identity` boot source + `boot_id`/new numeric server ID across verified web-host keys and fallback `SOLEUR_HOST_ID` values), and the exact B4/B5 connection-class zero counts.

### Plan and Replacement

- [ ] **AC4 — Exact plan and manifest allowlists (`deterministic` logic + `live/ambient` readback):** Q/F/R/verification saved plans independently pass exact address/action/attribute grading with physical IDs and create-time placement `1739811`. `soleur.command_manifest.v1` enforces RFC 8785/JCS + schema rules, pre-create `new_server_id=null` + `soleur.identity_attestation.v1`, read-only `preview` separated from independently credentialed actuation, per-command semantic allowlists (digest equality is necessary, not sufficient), and `SHA256(graded plan) == SHA256(applied plan)` readback. No direct argv, ungraded apply/command, persistent dedupe store, or saved-plan reapply occurs.
- [ ] **AC5 — Sole-copy preservation (`live/ambient`):** volume `106443278`, passphrase, header, and escrow remain unchanged; before F, a current offline header backup tied to volume/keyslot generation passes readback/restore rehearsal through the sanctioned automated channel and LUKS UUID + **old** Primary-IP identity are bound; F explicit detach/unassigned readback precedes R; R plans create-only onto the same volume and graded computed reference `hcloud_server.web["web-1"].id` (`new_server_id=null` pre-create, `prevent_destroy=true`, `automount=false`, no additional detach), and post-create `soleur.identity_attestation.v1` binds the actual new server ID and **new** Primary-IP identity. Effective no-automount/no format/no automatic mount is proven by wire/behavior, not HCL alone. A header backup is not personal-data restore proof.
- [ ] **AC6 — Ordered availability and management correctness (`live/ambient`):** reviewed management failover (`ssh.`→bastion, `deploy.`→rehearsed read-only-eligible web-2) reusing `scripts/tunnel-connector-census.sh` (`census_unavailable`/`version_unreadable`→UNKNOWN/HOLD), authenticated surviving-target checks, and a separate pre-Q healthy retained proxied apex/fallback transition to freshly proven read-only web-2 (complete existing serve-gate chain + workspace-read correctness) precede Q1; that healthy fallback persists through Q4/F/R and B3; every transition keeps at least one healthy origin; active-LB precedence and retained fallback are proven without LB disable; apex moves to new web-1 under a fresh apex-specific package only after new-web-1 read-only eligibility; loss-of-precedence injection and post-apex active-LB/fallback/direct censuses pass; reserved restoration-window connection refusal is not implied.
- [ ] **AC7 — Strict new-instance and exact-inventory proof (`live/ambient`):** read-only `soleur.identity_attestation.v1` binds exact post-prerequisite config/merge SHA, source/rendered template SHA256, app image digest, numeric Hetzner image ID before/after create, provider pins, apply epoch, new server ID, host name, and strict `boot_id` to prove primary existing-mapper render, `luks_arm=opened`, exact mapper/cipher/keysize/escrow, no format, persistent write-sink census (worktrees, transcripts, DSAR temp, indexes, writable layers, checkpoints/logs, `/tmp`, swap), exact pre/post inventory, sentinel before writers/containers, pre-approved release-delta manifest before final release, B5 original-plus-delta exact comparison, same-volume attachment/protection, placement membership/spread, and complete 28/10 parity before serve.
- [ ] **AC8 — Host-key and retained-root-disk safety (`live/ambient`):** pre-Q lands only non-dial automation/containment; post-R/pre-serve executes non-dial boot → off-host fingerprint emission → read-only `ADMIN_IPS` comparison → reviewed pin merge with trigger containment/concluded merge/same-turn watch → fresh freeze revalidation → authenticated pinned parity → serve; no TOFU/ad-hoc parity. Retained old root disk (`keep_disk=true`) is recorded with ID/state/size/image/attachment/purpose/disposition plus historical working-copy/transcript/DSAR-export residue, retention/access/Art. 17 assessment, and Art. 5(2) decommission record before roster retirement; D38 next-replace-clears wording is not reused and no secure-erasure claim is made.

### Recovery and Closure

- [ ] **AC9 — Phase/command recovery state machine (`deterministic` logic + `live/ambient` injection):** canonical phase enum (`MGMT_SSH`..`LISTENER_HANDOFF`) + `(phase, command_index, last_success_marker, fresh_live_state)` classifies absent, tainted, F readback failure, destroy/create partial failure, verification failure, partial management failover, final-release failure after restoration, B5 failure, and partial/uncertain unpause. Any failed command terminates the entire dispatch; `always()` jobs are read-only classification/notification only. Unknown is HOLD, never absent-create. Absent-create requires complete fresh live inventory, unassigned/protected volume, no mount/writers, coherent post-prerequisite evidence, and Q/F-equivalent proof.
- [ ] **AC10 — Trigger, manifest, and authorization containment (`deterministic` + `live/ambient`):** every trigger is enumerated, independent push/workflow_run releases and pin merges are continuously excluded across Q1→UNPAUSE, B2 authorizes Q4 only, B3 authorizes LB repoint only, deploy-only failback precedes `FINAL_RELEASE` as a separate manifest command, B4 authorizes restoration only, B5 authorizes UNPAUSE only, every mutation/triggering merge has new verbatim approval and same-turn terminal watch, and crash/timeout/lost runner/uncertain result requires new attempt-1 recovery linked to the prior run. Skip markers, mutexes, and immutable evidence are not atomic exactly-once claims.
- [ ] **AC11 — Observability and freshness (`deterministic` controls + `live/ambient` readbacks):** every new signal (including management failover, Q4, connection classes, post-release inventory, and DSAR continuity) has an existing-reader extension and synthetic positive control through the actual no-SSH path with detection and readback, otherwise `uncovered=HOLD`; `## Observability` carries required `failure_modes:` layer citations and signal-aligned `liveness_signal`/`credentials_required`; per-holder trailing-16-minute unions are complete, counts are not summed, fractional boundaries include latest rows, and #14409/#14367 qualifications remain visible.
- [ ] **AC12 — Records and qualifications (`deterministic`):** future implementation explicitly supersedes the exact conflicting runbook sections mapped under Documentation Plan (`web-host-replace.md` Step 0 break-glass, UI-only approval, kernel-settle reboot/partial-apply re-dispatch, direct Hetzner API probe; `betterstack-log-query.md` post-cutover single-holder verdict) with dated, scoped notices; ADR amendments match the actual sequence. Existing public-LUKS disclosure conflict, claim-to-evidence consistency gate, and field-level public-evidence minimization register are recorded without legal/ledger edits; deferred alert prose is not claimed complete.
- [ ] **AC13 — Verification coverage (`deterministic`):** mandatory existing-battery set passes on the implementation head — `test-web-host-replace-gate.sh`, `test-web-host-birth-gate.sh`, `test-stock-preflight-gate.sh`, `test-bastion-host-replace-gate.sh`, `test-jump-holder-gate.sh`, `tests/scripts/test-cf-lb-overlay-gate.sh`, `scripts/tunnel-connector-census.test.sh`, `test-host-image-coherence-preflight.sh`, `resolve-web1-known-good-tag.test.sh`, `fresh-host-boot-trail.test.sh`, `apply-delivery-gap-follower.test.sh`, `test-destroy-guard-counter-web-platform.sh`, `terraform-target-parity.test.ts`, `plugins/soleur/test/workflow-run-deploy-invariants.test.sh`, `web-host-escrow-preflight-census.test.ts`, provisioner parity/mutation suites, and new callee workflow tests covering JCS vectors, pre-create null/attestation, valid-digest unauthorized commands, plan-swap, AP-024 credential/step separation, B2/B3 non-reuse, continuous release exclusion, post-R chronology, split failover, partial unpause, DSAR interruption, and #14408 semantic-rebase conflict. Any deferred test requires an explicit, separately approved deferral record rather than blanket unrun wording. No parallel recovery suite, generic collector, mock-green, or synthesized substitute for real proof.
- [ ] **AC14 — Scope separation (`deterministic`):** six vehicles remain independent — #14419, replacement prerequisite, `web1-freeze-admission-prerequisite`, management failover, host-key capture, and later maximum-11-file listener/records PR. PR #14408 is presently a **semantic-rebase HOLD** and cannot receive a handoff until its own separately reviewed delivery correction lands; no combined replacement/narrowing apply or automatic rebase occurs.
- [ ] **AC15 — Delayed qualified closure (`live/ambient`):** `Ref #14081` remains open until every required post-replacement and listener-owned runtime verification has fresh green evidence bound to exact merge/apply/replace/release run IDs and every holder. Listener merge/apply/release/dispatch/triggering merge needs new approvals. Roadmap drift is recorded (#14081 and #6964 are in-flight Phase 4 trust/continuity work absent from `roadmap.md` tables; #14367 is Post-MVP claim-limiting, not promoted into active scope). No public security/PQ/loopback/pinned-CA/universal-encryption claim, legal-document edit, alert-SQL change, or residual-removed-live claim is made without runtime proof and claim review.

### Non-Functional Requirements

- [ ] Caller and new callee remain below workflow byte ceilings; the caller's 27,063-byte re-arm and 30,063-byte ceiling headroom are re-measured after future edits.
- [ ] No new persistent store, connection, recipient, retention surface, alert SQL, legal-document/canonical-ledger edit, or public claim is introduced; existing public-LUKS disclosures and new-claim-only `not-publicly-claimed` fields remain structurally separated and consistent.
- [ ] CPO/user-impact/GDPR review is complete for `single-user incident`, covering active sessions/leases, sole-copy `/mnt/data`, web-2 read-only classes, apex visitors, management routes, webhook listener/peers, recovery, G1 second-order fail-open, retained root-disk residue, incident communications, and public posture claims. Current sign-off is withheld.
- [ ] Before any rehearsal create: CFO reconciles the stale expense ledger and cost model (`$380.74`, `$1,320.59`, and `$1,512.60` are not current validated burn) and binds an operator/CFO-approved financial artifact (current quotes/invoices, server selection, billable hours, NTE cap, cleanup budget/deadline/owner/evidence, and cost schedule).
- [ ] Before production: field-level public-evidence minimization/retention review, DSAR/erasure continuity gates and owners, named incident/support/on-call owners, concrete deduplicated destination, approved maintenance window/messages/cadence, fresh owner-typed web-2 account classification + D31/standing pre-dispatch legal audit, mandatory CLO compliance re-review on every future implementation PR diff before merge and a same-day pre-dispatch CLO compliance re-review of the exact assembled dispatch manifest/evidence package, tested personal-data restore or explicit append-only risk acceptance, retained-root-disk Art. 5(2) decommission + disposition review, server type/cost/HA, and any third LB endpoint are resolved and approved.

### Quality Gates

- [ ] Targeted G1, Guard Contract, technical-ruling, frontmatter, workflow YAML, Terraform format/validation, shell syntax/ShellCheck policy, citation/diff checks, and all mandatory suites in AC13 pass on the exact head. Markdown lint is reported unrun unless a runner becomes available.
- [ ] CTO, Architecture, TypeScript, SpecFlow, user-impact, Observability, and required domain reviews complete on the corrected pushed head; all P1 findings are resolved before any implementation or production command. Mandatory CLO compliance re-review completes on every future implementation PR diff before merge and again on the exact assembled manifest/evidence package immediately before any production dispatch.
- [ ] Every later production/cloud-mutating command and triggering merge is shown verbatim with manifest digest/evidence bundle, receives new explicit approval immediately before execution, and is watched through terminal state in the same turn.

## Domain Review

**Domains relevant:** engineering, operations, legal, product, finance, support, marketing. Sales has no direct pipeline motion; no UI surface is present.

### Engineering (CTO)

**Status:** HOLD — 12-seat review on `e150f380263d66bb2186f1c759bb92c1cc82c0ee` completed; CTO issued 6 mechanical findings plus 9 follow-up technical rulings now applied in this 2026-12-21 revision; new head requires re-review.
**Assessment:** singleton Q → F(detach) → R remains only the CTO-ruled/inferred candidate. Pre-create `new_server_id=null` + `soleur.identity_attestation.v1` with RFC 8785/JCS rules, nonreusable different-ID disposable evidence (AC2 presently unmet), pre-Q healthy web-2 fallback, post-R host-key chronology, single-mutation B2/B3 scope, deploy-only failback before `FINAL_RELEASE`, named `web1-freeze-admission-prerequisite`, `scripts/tunnel-connector-census.sh` reuse, AP-024 operationalization (taste), and PR #14408 semantic-rebase HOLD are binding. Current evidence is insufficient for implementation or production.

### Operations (COO)

**Status:** HOLD on `e150f380` — mechanical corrections applied where planning-only; operational/reserved holds remain open.
**Assessment:** compliant guest-quiescence workflow and off-host controls are absent; management failover is not landed; runbook supersession must enumerate break-glass, direct-vendor-diagnosis, UI-only approval, re-dispatch, and older holder-verdict conflicts in the future PR; expense baseline/renewals (legacy LB `2026-12-21`, Better Stack `2026-12-14`, Sentry `2026-12-16`, Soleur LB `2026-12-18`, Workers Paid `2027-01-09`) need reconciliation; incident roles, maintenance window, on-call ownership, safe holding/abort/unpause criteria, and recovery/communication approach remain unassigned and HOLD.

### Legal (CLO + GDPR Gate)

**Status:** conditional pass on `e150f380` limited to read-only/design/synthesized work; implementation, rehearsal, and production HOLD.
**Assessment:** U1 Art. 32 personal-data restore or append-only controller risk acceptance and U2 fresh owner-typed web-2 account classification + D31/standing pre-dispatch audit remain reserved user-challenges. M1 persistent write-sink census, M2 retained-root-disk D38 conflict + Art. 5(2) decommission record, M3 DSAR/erasure continuity matrix/tests, M4 structural `not-publicly-claimed` scoping, M5 field-level minimization/retention review, T1 recovery/restore terminology normalization, and M6 mandatory implementation-diff/pre-dispatch CLO re-review are now encoded in the plan. No legal-document or canonical-ledger edit is authorized.

### Product (CPO)

**Status:** sign-off WITHHELD on `e150f380`; implementation and production HOLD.
**Assessment:** `single-user incident` is confirmed; settled singleton scope and maximum-11 listener cap are accepted without reopening. Mechanical fixes now address Q/F/R provenance, offline header-backup traceability, Phase 4 roadmap drift (#14081/#6964 in-flight Phase 4, #14367 Post-MVP claim-limiting), and user-impact review state. Residual personal-data risk acceptance, maintenance/communication ownership (preserving Mon–Fri CET boundaries), and technical acceptance evidence remain blockers.

### Finance (CFO)

**Status:** HOLD on `e150f380`.
**Assessment:** historical-price prose disclaimers passed in context (F-01), but financial preconditions must be encoded before any rehearsal create (F-03), standalone cost references standardized (F-02), stale expense rows and derived burn (`$380.74`, `$1,320.59`, `$1,512.60`) swept and reconciled across the full fleet including git-data/web-2/plaintext/renewals (F-04/F-05), and operator/CFO caps, cleanup budget, and server selection approved (F-06/F-07). `cpx22` is not an approved server selection.

### Support (CCO)

**Status:** HOLD on `e150f380`.
**Assessment:** Phase 0 exit remains HOLD (CCO-01). Deduplicated action-required destination (CCO-02), accountable incident/on-call/unpause roles (CCO-03), approved user messages/channels/cadence/maintenance window (CCO-04), executed no-SSH positive controls (CCO-06), and concrete support recovery instructions with escalation/message/next-update times (CCO-07) remain open before production. Planning matrices for support-facing holding/abort/unpause criteria (CCO-05) and exact dated runbook supersession anchors (CCO-08/09) are now encoded.

### Marketing (CMO)

**Status:** HOLD on `e150f380` (limited sign-off granted for corrected non-fix PR title/body and claim direction; HOLD on public-LUKS disambiguation, current-artifact minimization review, and external reuse).
**Assessment:** PR #14414 title/body no longer claim #14419 is fixed, and no completed runtime security claim is made. Structural separation of existing public LUKS posture from new replacement-arm `not-publicly-claimed` claims, the claim-to-evidence matrix, and the public-evidence minimization register are now encoded; field-level operator/CLO/CMO acceptance remains required before external reuse.

### Architecture, Simplicity, Observability, SpecFlow, and User-Impact Review

**Status on `e150f380`:**
- **Code Simplicity:** **SIGN-OFF** on `e150f380` — every retained mechanism maps to an unmet requirement with no simpler compliant substitute; implementation and production remain independently HOLD.
- **Architecture:** **HOLD** — 11 findings (3 user-challenge, 8 mechanical) now addressed by CTO follow-up Items 1–8 and this revision; re-review required on new head.
- **SpecFlow:** **HOLD** — 12 findings (4 critical, 6 high, 2 medium) now addressed by CTO follow-up Items 1–9 and this revision (including PR #14408 semantic-rebase HOLD, post-restoration drain, semantic G1 allowlist, continuous release exclusion, and post-restoration/partial-unpause/split-failover recovery); re-review required.
- **User-Impact:** **HOLD** — pairs present and expanded to 11 rows covering all 9 `e150f380` findings (retained root-disk residue, sole-copy `/mnt/data`, public-LUKS consistency, management routes, webhook listener/peers, web-2 connection classes, fallback/direct preventive controls, incident communications, and G1 fail-open terminology/applied-byte equality); sign-off withheld pending re-review on new head.
- **Observability:** **HOLD** — 3 mechanical P1s now fixed (required `failure_modes:` YAML with layer citations, `liveness_signal` narrowed to existing TLS floor with signal-specific `credentials_required`, and Research P7 rewritten as a requirement); AC11 remains unsatisfied and every new signal remains `uncovered=HOLD`.

### Plan Review Panel

**Status:** 12-seat panel completed on `e150f38026` plus CTO 9-item follow-up rulings, followed by an 8-seat re-review on `d4d7392e33` (CTO, Architecture, SpecFlow, User-Impact, Observability, TypeScript plan-review, CLO/CMO, and CPO/COO/CFO/CCO); all remaining mechanical findings from `d4d7392e33` are now applied in this final planning polish pass.
**Mechanical findings applied:** CTO 9-item follow-ups and `e150f38026` panel findings plus `d4d7392e33` re-review fixes (exact `worktree_write_lease.host_id` / `SOLEUR_HOST_ROSTER` TypeScript contract and four additional fail-open/untracked TS call sites in `web1-freeze-admission-prerequisite`, discriminated detailed flag reader with `WARN+` telemetry, canonical Step 2 `failure_modes:` layer citations + Q4/host-key parity entries, preflight Check 6 `- **Brand-survival threshold:**` bullet + in-flight DSAR row, pre-F old Primary-IP vs post-create new Primary-IP + R computed reference, B5 drained web-2 `0` open customer connections + post-R lease/roster join + `DEPLOY_FAILBACK` exit readback/recovery row + Q2 old-web-1 traffic-dependent HOLD, CLO M6 binding implementation-diff/pre-dispatch gate, unambiguous Vehicle #2 ownership for `web1-host-quiesce.yml`, `.test.sh` filename for `workflow-run-deploy-invariants` + `test-cf-lb-overlay-gate.sh`, and companion-artifact synchronization).
**Taste findings recorded:** AP-024 operationalized while retaining taste classification; CFO standalone cost-disclaimer wording; CLO recovery/restore terminology normalization; CMO external-excerpting minimization; CCO dated runbook supersession framing.
**TypeScript seat:** previously returned `Unknown agent: engineering/review/typescript-reviewer` on OpenCode (`e150f38026`); independent TypeScript plan-review ran on `d4d7392e33` in Antigravity and its P1/P2/P3 contract corrections are applied above.
**Sharp edges:** required 425-line catalogue pass completed on `62aae057b4`; all 33 external URLs returned HTTP 200 and internal `knowledge-base/` Markdown citation check found no broken references. Affected checks rerun green on this head.
**Operator holds:** all implementation, real disposable rehearsal (plus CFO financial approval artifact), production/cloud mutation, recovery, triggering merges, management-outage alternative, restoration-window traffic refusal, server type/cost/HA, third LB endpoint, holder/#14397 changes, Art. 32 personal-data restore risk acceptance, fresh web-2 account classification/D31 counsel review, retained-root-disk deletion/sanitization, incident roles/destination/maintenance communication, and external claim reuse.

## Test Scenarios

### Acceptance Tests (RED phase targets)

- **TS1 (`unit`):** Given an R plan with an extra web-2, DNS, LB, tunnel, or provisioner change, wrong physical ID/placement, empty/malformed `resource_changes`, a second graded apply line, workflow-level keys outside the closed set, or post-grade plan-byte substitution (`SHA256(graded) != SHA256(applied)`), when existing phase/workflow graders run, then each refuses before apply.
- **TS2 (`unit`):** Given Q changing weights before Q1/Q2/B1, Q1 requiring agent zero, F with anything other than singleton attachment `["delete"]` using `removed { lifecycle { destroy = true } }`, R with attachment delete/update/additional detach/`shutdown_before_deletion=true`/missing create-time placement, B2 reused across Q4→F, or B3 reused across LB repoint→apex update, when phase graders run, then each refuses.
- **TS3 (`unit`):** Given volume deletion/format/passphrase rotation, wrong volume/mapper, RFC 8785/JCS cross-implementation edge/duplicate-key/non-I-JSON/unknown-field/null-vs-absent failure, pre-create `new_server_id=null` treated as identity or edited post-hoc, attestation used as approval, valid digest paired with semantically unauthorized command (wrong ref/target/flag/route/ad-hoc dial), read-only verdict job holding write credentials or actuation accepting wrong-run/stale/malformed verdict, direct argv/interactive diagnosis, persistent dedupe, duplicate command, stale approval, or F/R digest reuse, when identity/manifest/channel guards run, then each refuses with the intended reason.
- **TS4 (`integration`):** Given populated synthesized LUKS fixtures with sentinel content, persistent write-sink census paths, and exact inventory hashes, when existing-battery Q/F/R rehearsals run, then fixtures exercise refusal assertions, positive controls, readback shapes, F unassigned/protection, R same-ID reattach, primary mapper/cipher/escrow/offline-header/LUKS-UUID/Primary-IP binding, exact inventory, pre-approved release-delta comparison, and every failure boundary. Synthesized fixtures prove gate logic only; actual off, wire-level automount, no format/mount, and provider timing remain UNVERIFIED and cannot close AC2.

### Regression and Edge-Case Tests

- **TS5 (`integration`):** Given flag error/fallback, exemption, invalid count mapped to zero/read-only, stale/missing/malformed reporter row, exempt pass, untracked start, continuous new read-only connections during Q2/B1, dirty work, pending backup/overlay, active lease/session/connection, replication backlog, or DSAR export-temp/cross-host-erasure/pending-retry/deadline-fallback interruption, when freeze/census/continuity gates run, then they emit UNKNOWN/HOLD or refuse and never map errors to zero or allow root-disk fallback.
- **TS6 (`integration`):** Given sole live connector, `census_unavailable`, `version_unreadable`, stale/missing holder ID, wrong host/served SHA, unauthenticated dial, registry failure, split `ssh.`/`deploy.`/fallback partial failover, holder absent from trailing union, summed counts, or fractional-boundary latest rows, when `scripts/tunnel-connector-census.test.sh` and management/identity gates run, then they refuse/mark UNKNOWN/HOLD and include the exact window.
- **TS7 (`integration`):** Given predecessor `boot_id`, missing server ID/epoch, `latest`/standby render, `formatted`, wrong volume/mapper, inventory path/type/size/hash/symlink drift, missing sentinel/root-disk/residue/Art. 5(2) record, post-R authenticated dial before reviewed pin merge or fresh freeze revalidation, or reused web-2 evidence, when strict boot/attestation/chronology evidence is graded, then the host does not serve.
- **TS8 (`integration`):** Given absent, tainted, F detach/readback mismatch, destroy-landed/create-failed, R partial server/NIC/attachment/firewall failure, crash-after-create-before-readback, verification failure, partial management failover, final-release failure after restoration, B5 failure, per-host/per-route partial or uncertain unpause, or duplicate/crash/timeout/lost-runner/stale-approval fixtures, when existing-battery recovery selectors run, then every failed command terminates the dispatch, unknown remains HOLD, absent-create requires complete fresh live inventory and Q/F-equivalent proof, and every destructive arm re-enters applicable Q/F/R with new linked attempt-1 approval.
- **TS9 (`integration`):** Given unhealthy/ineligible web-2, zero healthy origins, weights changed before B1, pre-Q fallback targeting old web-1, loss of active-LB precedence during R→apex-readback or apex→restoration, premature web-1 serve/apex update, missing parity, long-lived web-2 WebSocket surviving restoration, stale lease proxying a new session after R, live web-2-owned work at B4/B5, failed continuity probe, stale apex, fallback/direct admission bypass, or weight-0-only fallback evidence, when pool/recovery gates run, then they keep new web-1 drained and refuse serve/restore/unpause pending a newly approved healthy-target plan.
- **TS10 (`integration`):** Given every trigger path, an independent push/workflow_run release or pin merge arriving after a green census and before/during any mutation (especially between final release, B5, and unpause), skip markers without concluded success, an `always()` job attempting mutation after failure, or PR #14408's current web-2-first/listener-first ordering presented for handoff, when ordering/terminator/handoff guards run, then they refuse; `always()` jobs perform read-only classification/notification only.
- **TS11 (`integration`):** Given each new observability signal (including management failover, Q4, connection classes, post-release inventory, and DSAR continuity) without an existing-reader extension or synthetic positive control through the actual no-SSH path, when coverage is graded, then it is `uncovered=HOLD`; detection and readback must both fire for covered signals.

### Integration Verification (for later separately approved QA/postmerge)

- **TS12 (`e2e` — `pyramid-justified: only real exact-tuple provider proof can validate Hetzner semantics`):** under CTO follow-up Item 2, disposable evidence using different physical IDs or any volume other than `106443278` is nonreusable for AC2 and may be retained only as supplemental research; no disposable host may attach or mutate `106443278`. Any future separately approved rehearsal also requires the complete CFO/operator financial approval artifact (current quotes/invoices, approved server selection, billable hours, NTE cap, separate cleanup budget/deadline/owner/evidence, cost schedule, and CFO + operator sign-off — the historical illustration in Resource Requirements is not a current quote, suitability decision, or approved cap). No rehearsal is authorized now.
- **TS13 (`e2e` — `pyramid-justified: only separately authorized real Q/F/R execution can verify the production transition after AC2 exact-tuple proof`):** given every prerequisite, pre-Q healthy web-2 fallback, and per-command approval, Q1–Q4/B1/B2, F, and R hold exact plan/manifest allowlists; partial/uncertain results terminate dispatch and require fresh classification.
- **TS14 (`e2e` — `pyramid-justified: only separate real LB/DNS/failback/release mutations and live reader evidence can prove the end state`):** read-only `soleur.identity_attestation.v1`, post-R host-key parity, B3 LB origin repoint, fresh apex-specific update after new-web-1 eligibility, B4 weight restoration, separate deploy-only failback, `FINAL_RELEASE` on new web-1 with pre-approved release-delta manifest and explicit peer target matrix, B5 exact original-plus-delta inventory/served-SHA/connection-class/holder readback, and separate UNPAUSE prove the end state before any listener handoff.
- **TS15 (`e2e` — `pyramid-justified: only listener-owned runtime verification can close the later narrowing`):** after PR #14408 receives its own separately reviewed plan/delivery correction resolving the present semantic-rebase HOLD, readiness, denied ports, existing TLS transport, runtime bind, holder evidence, and records qualify AC15; this replacement plan does not execute or authorize that listener work.

## Success Metrics

- Zero unapproved address/action/attribute/manifest changes; zero direct argv/interactive shortcuts; zero volume format/rekey/new-volume operations; zero production/cloud mutations without new verbatim approval and same-turn terminal watch.
- Zero fail-open freeze conditions; zero unflushed work or write-capable sessions/connections/leases at B1/B4/B5; zero healthy-origin gaps; zero evidence reuse across B1–B5 or per-command bundles; zero web-2→web-1 or different-ID disposable evidence substitution.
- Exact inventory path/type/size/hash/symlink match (original pre/post and original-plus-pre-approved-release-delta at B5), sentinel-backed persistent write sinks, retained-root-disk accountability + Art. 5(2) decommission record, complete 28/10 parity, and reviewed host-key pins.
- Every host/attachment recovery case selects the justified arm from fresh live evidence using the canonical phase enum; unknown remains HOLD; no whole-PR revert, automatic second destroy, old-IP restoration, saved-plan reapply, or stale-apex safety claim.
- Every new signal has existing-reader and positive-control coverage or remains `uncovered=HOLD`; exact-tuple AC2 proof (without production mutation) and listener-owned runtime evidence exist before their respective closure gates.

## Dependencies & Prerequisites

- #14419's independent root-containment repair is not conflated with this infrastructure design and remains unimplemented.
- `web1-freeze-admission-prerequisite`, management failover (including pre-Q healthy retained web-2 fallback), and host-key capture automation/containment are independent prerequisite vehicles, and the separately reviewed `web1-host-quiesce.yml` Q4 workflow (within Vehicle #2) must land and pass its off-host positive controls before Q.
- Q/F/R depends on compliant execution channels, continuous fail-closed freeze/drain, actual off through `web1-host-quiesce.yml`, explicit F/unassigned readback, exact-tuple AC2 proof (presently unmet; different-ID disposable evidence is nonreusable), zero-unflushed work, coherent post-prerequisite recovery evidence, offline header backup/LUKS UUID/Primary-IP binding, exact inventory/root-disk/residue records, management failover, post-R host-key pins, provisioner parity, and split-phase failure-injection rehearsal.
- Server type/cost/HA, jump/tunnel-holder changes and #14397 handling, every irreversible/production/cloud-mutating command, any third LB endpoint, restoration-window traffic refusal, Art. 32 personal-data restore risk acceptance, fresh owner-typed web-2 account classification + D31 counsel review, retained-root-disk deletion/sanitization, incident roles/destination/maintenance communication, CFO-approved rehearsal financial artifact, and external claim reuse remain reserved. CPO/user-impact sign-off is withheld; COO/CCO/CFO/CMO are HOLD; CLO is conditional only for read-only/design/synthesized work.
- Roadmap drift is recorded as in-flight Phase 4 trust/continuity work: #14081 and #6964 are in GitHub Phase 4 but absent from `roadmap.md` tables (review overdue since 2026-12-14); #14367 is Post-MVP claim-limiting and is not promoted into active scope.
- #14409 exact runtime bind/readiness and #14367 compiled-CA/peer-target qualifications remain open and limit closure claims. PR #14408 is presently a semantic-rebase HOLD.
- Current runbooks conflict with the corrected design and require explicit dated supersession only in the future implementation PR; no runbook edit is made in this correction.

## Risk Analysis & Mitigation

1. **Sole-copy data loss:** detach/format/rekey/wrong attachment/root-disk fallback can destroy the only workspace copy. Mitigation: same-volume ID, no format/rotation, offline header backup/keyslot binding, fail-closed mapper backing across every persistent write sink, tested personal-data restore or explicit append-only risk acceptance, exact inventory/sentinel, and drained host until readback.
2. **Provider semantics mismatch:** Q/F/R may not behave as assumed; HCL `automount=false` and ACPI/off polls are insufficient, and different-ID disposable evidence is nonreusable for AC2. Mitigation: exact-tuple wire/behavior proof without production mutation and fail-closed readbacks; if unattainable, reject Q/F/R rather than using production apply as initial proof.
3. **Destroy-before-create stock, placement, or coherent-image failure:** old host is destroyed and create/recovery fails. Mitigation: fresh stock/placement/membership reads, coherent post-prerequisite identity tuple, complete live-inventory host/attachment recovery classification, and new authorized plan.
4. **Active writers/sessions/leases/unflushed work:** replacement destroys uncommitted work, misses DSAR/erasure continuity, or routes to the wrong lease owner. Mitigation: separate `web1-freeze-admission-prerequisite`, fail-closed Q1, Q2 drain with weights unchanged, B1/B4/B5 connection-class zero counts, post-restoration web-2 connection drain, post-R lease-generation/roster join, and DSAR continuity gates.
5. **Management-plane or host-key mistake:** `ssh.`/`deploy.`/registry routes go dark, fail over partially, or reach the wrong host; TOFU/ad-hoc parity bypasses review. Mitigation: separate failover-before-Q reusing `scripts/tunnel-connector-census.sh`, route-specific partial-failure classification, authenticated surviving-target checks, pre-Q automation/containment, post-R off-host fingerprints/reviewed pins/concluded merge/fresh revalidation/authenticated parity, and separate deploy-only failback before final release.
6. **LB/stale-apex/fallback outage:** origin repoint leaves zero healthy origins or apex/fallback targets the destroyed old IP. Mitigation: pre-Q healthy retained web-2 fallback, B3 LB repoint only, fresh apex-specific package only after new-web-1 eligibility, active-LB precedence and fallback proof without LB disable, loss-of-precedence injection, post-apex censuses, and newly approved healthy-target recovery.
7. **False identity/readiness/inventory/provisioner evidence:** predecessor rows, hostname, “not below baseline,” or missing parity make a new host appear ready, or `keep_disk=true` retains unaccounted historical residue. Mitigation: pre-create `new_server_id=null` + read-only `soleur.identity_attestation.v1` + strict `boot_id`, exact path/type/size/hash/symlink inventory + pre-approved release-delta manifest, sentinel before writers, retained-root-disk + Art. 5(2) decommission record, and complete 28/10 parity.
8. **Trigger/release/manifest race, fail-open guard, or crash:** independent workflows or uncertain results duplicate/apply out of order, or a valid digest wraps an unauthorized command/swapped plan. Mitigation: continuous release exclusion across Q1→UNPAUSE, one active manifest/one command at a time, RFC 8785/JCS + semantic allowlist + `SHA256(graded)==SHA256(applied)`, AP-024 credential/step separation, attempt-1/refresh-plan/no-reapply, entire-dispatch terminators, UNKNOWN/HOLD, and new linked recovery approval.
9. **Evidence freshness/window/observability errors:** overlapping/fractional rows or missing positive controls hide sessions/failures. Mitigation: exact fractional windows/per-holder unions, existing-reader extensions, synthetic no-SSH positive controls with detection/readback, required `failure_modes:` layer citations, and `uncovered=HOLD` otherwise.
10. **Scope/claim creep:** tooling fix, application freeze, management failover, host replacement, host keys, and listener narrowing become one risky apply or public overclaim. Mitigation: six separate vehicles, settled listener cap with present #14408 semantic-rebase HOLD, field-level public-repo minimization/claim review, structural existing-public-LUKS disambiguation, and no legal/ledger/alert edits here.

## Resource Requirements

- **Engineering:** future Terraform/workflow/shell/application/test implementation across the separate vehicles, provider-source verification, synthesized existing-battery rehearsals, and corrected-head review. No implementation is authorized now.
- **Infrastructure:** exact-type/location stock and placement capacity for the reserved server selection (`cpx22` is not an approved selection); no new vendor or third LB endpoint is proposed.
- **Evidence:** read-only Hetzner/Cloudflare/Sentry/Better Stack/GitHub Actions channels and the reviewed `ADMIN_IPS` host-key path; no interactive host diagnosis shortcut.
- **Time:** management failover, host-key review, strict boot/verification, maintenance/communication planning (preserving Mon–Fri CET boundaries), and soak are explicit delays, not a same-day failover shortcut. No maintenance window is authorized.
- **Historical cost illustration & 2026-12-22 operator budget cap:** live 2026-12-22 Hetzner `hel1` net rates are `cx33` €8.49/mo (out of stock across EU), `cx43` €15.99/mo (out of stock across EU), `cpx22` €16.49/mo (in stock), and `cpx32` €29.99/mo (in stock). Per the 2026-12-22 operator rulings, **server size remains undecided until right before any live replacement**, and a **€10 not-to-exceed rehearsal spend cap** (max 72h wall-clock, including tax, snapshots, egress, and cleanup) is approved **strictly conditioned on CFO/operations reconciling the stale expense ledger and cost model first** (`$380.74`, `$1,320.59`, and `$1,512.60` are not current validated burn; full fleet/ledger/invoice sweep covering web-2, deleted plaintext volume `105149570`, git-data CPX22/IPv4/volume rows, and period-end renewals). Any cloud rehearsal still requires its own verbatim pre-create approval and remains supplemental research only under CTO follow-up Item 2.

## Future Considerations

- Reuse the verified phase/evidence pattern for later cattle hosts only after separate roster review; web-1's singleton LUKS and holder topology must not be generalized silently.
- Re-evaluate server type/cost/HA and placement spread after measured replacement evidence, without treating `available=true` as reservation.
- Keep #14409 runtime bind/readiness and #14367 compiled-CA/peer-target work independent; any new probe/gate requires its own dark-launch evidence.
- Revisit older Better Stack holder verdict only with a fresh ruling for current topology.
- Failback of `ssh.` to new web-1 and retained-root-disk deletion/sanitization are later separately reviewed transitions, never automatic (`deploy.` failback occurs as a separate manifest command before `FINAL_RELEASE`).

## Documentation Plan

- Future implementation amends ADR-148/119/263/327/346 with the reviewed sequence, preservation, identity, holder, and host/attachment recovery constraints; it must not record Q/F/R as proven before gates pass.
- Future implementation updates `web-host-replace.md` and `betterstack-log-query.md` with dated, scoped supersession notices visible at the old guidance (without lifting web-1 refusal outside the reviewed Q/F/R arm or invalidating valid generic/web-2 instructions), explicitly enumerating:
  - `web-host-replace.md` Step 0 break-glass local route, Actions UI-only approval wording, `"The kernel-settle reboot at birth"` (`:275-283`), and `"If the apply fails partway"` (`:469-498`, including re-dispatch/replace-again/`web-host-create`/direct Hetzner API probe) → supersede for web-1 with sanctioned workflows, verbatim manifest-digest approval, entire-dispatch termination, UNKNOWN/HOLD, canonical `(phase, command_index, last_success_marker, fresh_live_state)` classification, and explicitly named read-only readers.
  - `betterstack-log-query.md` `"The post-cutover holder verdict"` (`:2148-2168`, single-web-host precondition and `REVERT`/reopen-#13782 branch) → supersede for this replacement with exact fractional trailing-16-minute per-holder unions, no summed overlapping counts, and unreadable/stale/malformed evidence → UNKNOWN/HOLD.
- This correction records evidence/errors in `research-insights.md`, `decision-challenges.md`, `tasks.md`, `session-state.md`, and the workflow-issues learning file. No legal document, canonical ledger, alert SQL, application, infrastructure, or workflow file is edited now.

## References & Research

### Internal References

- Issues: #14081, #6964, #14409, #14367, #14419; related jump-holder vehicle #14397.
- Research log: `knowledge-base/project/specs/feat-one-shot-14081-web1-immutable-replacement/research-insights.md`.
- Rulings: `knowledge-base/project/specs/feat-one-shot-14081-web1-immutable-replacement/decision-challenges.md`.
- Architecture: ADR-148, ADR-119, ADR-263, ADR-327, ADR-346, ADR-068, ADR-099, ADR-173.
- Runbooks: `knowledge-base/engineering/operations/runbooks/web-host-replace.md`, `betterstack-log-query.md`, `bastion-host.md`.
- Existing test libraries: `tests/scripts/lib/` web-host replace/birth/stock/LB gates, `scripts/tunnel-connector-census.sh`, and their existing batteries.

### External References

- RFC 8785 JSON Canonicalization Scheme (JCS): [RFC 8785](https://www.rfc-editor.org/rfc/rfc8785.txt).
- Terraform `removed` blocks and `prevent_destroy`: [Terraform resource syntax](https://developer.hashicorp.com/terraform/language/resources/syntax) and [lifecycle meta-arguments](https://developer.hashicorp.com/terraform/language/meta-arguments/lifecycle).
- Hetzner Cloud API and hcloud-go server/volume attachment implementations: [Hetzner Cloud API](https://docs.hetzner.cloud/) and [hcloud-go](https://github.com/hetznercloud/hcloud-go).
- Cloudflare Load Balancing: [Cloudflare Load Balancing documentation](https://developers.cloudflare.com/load-balancing/).
- Better Stack ClickHouse SQL access: [Better Stack logs documentation](https://betterstack.com/docs/logs/).

### Related Work

- PR 1 #14307 and PR 2a #14349 — terminator staging and peer client TLS cutover.
- Sibling draft PR #14408 — independent maximum-11-file listener/records scope, presently a **semantic-rebase HOLD** at `6716f06a19141dc0dfb584cf71a15ce616166a25` due to opposite ordering and missing post-listener immutable loopback delivery; delayed-closure policy preserved.
- Draft PR #14414 — this corrected planning vehicle; title/body do not claim the #14419 tooling fix is complete.
- #14419 — separately scoped worktree-root containment repair.
- Runs `50116132731`, `50339713894`, `50364487933`, `50365193977`, and `50545222131` — historical forward terminator, authenticated application, LKG release/deploy, and connector census evidence respectively; none authorizes new mutation.
