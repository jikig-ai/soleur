---
title: "infra(security): TLS peer fan-out on :9443; narrow webhook backend to 127.0.0.1:9000"
type: feat
date: 2026-12-18
slug: feat-webhook-loopback-narrowing
branch: feat-one-shot-14081-webhook-loopback-pr2b
issue: 14081
refs: [14081]
priority: p2-medium
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

## Enhancement Summary

**Deepened on:** 2026-12-18; re-scope finalized in the resumed 2026-12-19 session; **semantic-rebase correction applied on 2026-12-27** (CTO Rulings Item 1 & Item 2, `Ref #14081`)
**Sections enhanced:** 15
**Research agents used:** 26 deepen-plan research/review/design seats (agent-native, DDD, DHH/style, institutional learnings, performance, test design, legacy modification, observability, user impact, platform, Terraform, architecture, ledger migration/data integrity, simplicity, security, deployment verification, pattern recognition, code quality/conventions, framework docs, repository research, infrastructure security, git history, and best practices), the initial domain-review panel, two 2026-12-18 CTO re-scope rulings, and the 2026-12-27 CTO semantic-rebase rulings (Item 1 & Item 2).

### Key Improvements

1. Replaced the unapproved 31-file in-place package with **zero listener/product edits now** and a maximum **11-file listener/records diff later**, after separate prerequisites and fresh operator authorization.
2. Ruled out the in-place deviation, merged prep PR, new manifest collector, new canary/dependency, and workflow automation. Immutable host replacement is the only compliant later delivery path.
3. **2026-12-27 semantic-rebase correction (discharging the PR #14414 CTO follow-up Item 9 sequencing contradiction):** Replaced the superseded pre-replacement `listener merge -> wildcard release -> web-2-first / web-1-last` order with a strict **post-replacement, two-stage immutable loopback delivery sequence** aligned with merged Vehicles #1–#5 on `main` (PR #14575, PR #14565, PR #14592, PR #14684, PR #14743) and PR #14414 `AC14`/`AC15`. Live web-1 immutable replacement MUST finish first on the still-wildcard listener configuration; replacement and loopback narrowing are never combined.
4. Resolved the second-apply, release-ordering, prep-trigger, and dark-launch contradictions; deferred the alert-file edit rather than creating a second production apply.
5. Selected `Ref #14081` with delayed closure and recorded that the operator declined an entry-risk waiver; explicitly bound **AC15 listener-owned runtime verification** and mandatory `#14409` / `#14367` non-overclaim boundaries.
6. Corrected ledger evidence direction/KEX wording and the tmpfs premise; synced the genuine discoverability declaration baseline with `origin/main` (`131 -> 132`) in this planning-only diff.

### New Considerations Discovered

- `apply-web-platform-infra.yml` and `apply-deploy-pipeline-fix.yml` are independent production paths; the shared mutex serializes but does not authorize or order them.
- A new deploy-gating canary must ship non-blocking and pass on a real deploy before it may gate; it cannot be validated by the same apply it gates.
- The existing web-1 replacement path has #6964/LUKS/attachment/boot barriers. A separate compliant replacement design is a prerequisite, not part of the 11-file listener diff.
- The alert `incident_cause` correction is deferred. Closure must not claim every Stage 3 prose record was updated.
- Both deterministic scan copies returned `refuse` with 70 existing-scope finding rows and one high-load unscannable file. No clean SAST claim is made.

# Narrow webhook.service to loopback after the peer TLS cutover

## Overview

**Current status: HOLD — SEMANTIC-REBASE CORRECTED (2026-12-27), PLANNING ONLY.** This planning diff records the operator dispositions, the 2026-12-18 CTO re-scope rulings, and the 2026-12-27 CTO semantic-rebase delivery correction (Item 1 & Item 2); it does not authorize listener implementation, a prep-PR merge, production apply/replace, release dispatch, or issue closure. PR #14408 remains OPEN DRAFT under HOLD (matching PR #14414's planning-HOLD convention). The only current test-metadata edit is the discoverability baseline (`131 -> 132`) required by this plan's genuine credential declaration after syncing with `origin/main`.

All five non-destructive web-1 replacement prerequisite vehicles have now merged to `main`: Vehicle #1 PR #14575 (`8fd0813cb2`, #14419 worktree-root containment), Vehicle #3 PR #14565 (`4e09dd722d`, `web1-freeze-admission-prerequisite`), Vehicle #4 PR #14592 (`4fba183cd3`, `web1-mgmt-failover.yml`), Vehicle #5 PR #14684 (`f791b0b2f9`, `web1-hostkey-capture.yml`), and Vehicle #2 PR #14743 (`7153092b48`, `v3.471.3`, `web1-host-quiesce.yml` + Phase 2.1–2.2 replacement/recovery/stock/LB/observability gates). Live web-1 immutable replacement itself remains on HOLD pending exact-tuple AC2 proof, tested Art. 32 personal-data restore, CFO expense-ledger reconciliation, and verbatim per-command operator authorization.

Once live web-1 immutable replacement completes on the still-wildcard `0.0.0.0:9000` configuration and produces an evidence-complete handoff (PR #14414 `AC14`), and implementation is separately authorized, PR 2b narrows the existing webhook backend to `127.0.0.1:9000` after PR 2a's verified HTTPS `:9443` peer cutover. The later listener/records diff remains strictly capped at **maximum 11 files**, preserves `soleur-wait-ready port 9000 webhook_bound || exit 1`, `DENIED_PORTS = (9000, 9443)`, existing TLS 1.3 `:9443` client transport, and `disclosed_as: "not-publicly-claimed"` (for genuinely new posture claims only; existing public LUKS disclosures are preserved), never touches `apps/web-platform/infra/tunnel.tf`, triggers zero live `apply-web-platform-infra.yml` push applies, and delivers immutably post-replacement rather than via the withdrawn in-place deviation or the superseded listener-first/web-2-first order.

Closure uses `Ref #14081` (never an auto-close keyword for `#14081`); #14081 stays open until every required post-replacement and listener-owned **AC15** runtime verification criterion has fresh green live evidence bound to exact merge/apply/replace/release run IDs and every merge-time holder. Exact runtime socket/private-interface refusal proof remains qualified by `#14409`, the compiled-CA/roster-target boundary by `#14367`, and the deferred alert `incident_cause` prose is explicitly incomplete.

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Research Insights

### Premise Validation

- #14081 is OPEN. PR 1 #14307 merged as `7d800c525ebeb2eac4050f736cc0205080cc2ed9`; PR 2a #14349 merged as `df242a4cd5544e2d27b14c208f89f94ea063a80e` at 2026-12-18T16:31:44Z. On 2026-12-27, PR #14408 was synced with `origin/main` (`d6436717f46593be12a776c3aaaaec4ba381baa5`), which already carries all five completed non-destructive web-1 replacement prerequisites: Vehicle #1 PR #14575 (`8fd0813cb2`), Vehicle #3 PR #14565 (`4e09dd722d`), Vehicle #4 PR #14592 (`4fba183cd3`), Vehicle #5 PR #14684 (`f791b0b2f9`), and Vehicle #2 PR #14743 (`7153092b48`, `v3.471.3`). PR #14397 (`feat-12867-jump-d-flip`) has also merged on `main`, though PR #14408 still never touches `apps/web-platform/infra/tunnel.tf`.
- **2026-12-27 live read-only sanity check (non-mutating baseline, NOT entry authorization for a later merge):** Cloudflare tunnel connector census returned 2 live connectors matching `tunnel-connector-holders.lock` (`2`), each with 4 active QUIC connections at `2026.10.4`; Better Stack 30-minute readback showed `SOLEUR_WEBHOOK_TLS_HEALTH` rows on both `soleur-web-platform` (peer sessions observed from both `10.0.1.70` and `10.0.1.11`, `tls13_ok=1`, `tls12_refused=1`, `self_sessions=4`; note `fetch_rc=93` on `soleur-web-platform` must be evaluated before any live entry) and `soleur-web-2` (`fetch_rc=0`, `tls13_ok=1`, `tls12_refused=1`, `self_sessions=4`). Any later listener implementation still requires a fresh bounded post-replacement holder-specific health/check read at merge time.
- Entry evidence is MEMBER comment `7847718706` on #14081 plus holder-specific evidence for web-2 and bastion. The comment records apply runs `50338978136`/`50338978119`, release run `50339713894`, accepted `via=https:9443`, and healthy rows. Independent Better Stack readback found 34 post-merge web-1 rows containing bastion `10.0.1.70` in `peer_sessions`, first 2026-12-18 16:43:51 UTC and last 21:14:37 UTC.
- **No entry-risk waiver:** PR 2a's required 60-minute pre-merge health window was missed (14:47Z read, 16:31Z merge, 17:06Z post-merge read), and runs `50318735807` and `50355628968` are red. Any later implementation requires green required checks and a fresh bounded holder-specific health/check read.
- Both unit copies still contain `-ip 0.0.0.0`; current clients already use HTTPS `:9443`. Preserve `soleur-wait-ready port 9000 webhook_bound || exit 1`, `DENIED_PORTS = (9000, 9443)`, the existing TLS client transport, and `disclosed_as: "not-publicly-claimed"` (for genuinely new posture claims / the two webhook ledger rows only; existing public LUKS disclosures preserved).
- Baseline ledger census: 28 stores, 33 uniquely named connections, 9 `non_iac_stores`, and no tmpfs entry in `stores[].at_rest` or `non_iac_stores`. The later minimal ledger edit adds no rows and no store kind.
- Existing measured guards include firewall `FLOOR=18`, webhook TLS `FLOOR=193`, `WEB_GZIP_BUDGET=25_900`, `IP_CEIL=292`, and `KEY_CEIL=437`; re-measure all affected values on the later implementation head rather than copying them forward.

### Deepen-Plan Synthesis

- **Delivery blockers:** editing `betterstack-logs-alerts.tf` triggers a second apply and changes an alert outside the proposed three-object set. Infra edits also trigger independent apply and release workflows. A collector/canary prep PR under `apps/web-platform/infra/**` is not side-effect-free.
- **Ordering blockers:** `web-1-swap` does not prove apply-before-release; dispatch, rerun, and bounded re-push are separate paths. Exact-address plan grading is not single-use authorization.
- **Canary blockers:** existing web-2 `try-restart`/`is-active` checks are service-state evidence, not an application canary. A new signed HTTPS status canary or dependency is deploy-gating changes subject to `wg-dark-launch-deploy-gates` and is withdrawn from this scope.
- **Evidence corrections:** run `49059146124` is reverse-direction web-2→web-1 evidence; `50116132731` is forward web-1→web-2 terminator evidence; `50339713894` and comment `7847718706` are authenticated application evidence. None directly measures the forward negotiated KEX group.
- **Guard correction:** the current firewall suite ends with a status test, so an exit-0-on-counted-failure defect is unverified, not an established baseline bug. The later revision must still mutation-test the actual top-level process exit.
- **External semantics:** webhook 2.8.2 defaults `-ip` to `0.0.0.0` and supports systemd/socket-activation alternatives, so argv checks are not runtime socket proof. systemd `Type=simple` activity is not application readiness. Terraform saved plans do not model arbitrary provisioner side effects. stunnel's explicit private-IP `accept` and numeric `connect = 127.0.0.1:9000` remain the intended path.

### Property List and Cut List

- **P1 — loopback lockstep:** both unit copies and `SERVICE_SHA256` change together while readiness remains byte-identical.
- **P2 — independent guard:** semantic bind checks reject wildcard and omitted `-ip` on each copy; parity and digest checks remain independent.
- **P3 — honest minimal records:** only the two existing ledger rows, ADR-346, C4, and named runbooks change; no public overclaim.
- **P4 — compliant delivery:** later implementation uses scoped immutable replacement with stock, connector, image-coherence, and rollback gates.
- **P5 — qualified closure:** exact merge/run evidence is fresh and holder-specific; #14409, #14367, and the alert deferral remain visible.

**Cut:** in-place delivery, alert-file edit, prep PR, manifest collector/tests, new canary/dependency/workflow automation, two new ledger rows, tmpfs store changes, ADR-068/100/114, NFR-026, `inngest-server.md`, `monitor-send-failed-alert.md`, broad historical sweep, prose census, revert-selector framework, and the expanded 20+ argv matrix.

## Problem Statement

PR 2a moved `fan_out_to_peers` and `_peer_fetch` to verified HTTPS on `:9443`, but the webhook backend still binds `0.0.0.0:9000`. PR 2b is the contract phase of the approved expand/contract rollout. The first expanded plan confused a small listener edit with authorization for a new in-place delivery system; the operator rejected that scope, and the CTO ruled that only immutable replacement can comply with the running-host configuration rule.

## Proposed Solution & Delivery Sequencing

1. **Now (Planning & Semantic-Rebase Correction ONLY — PR #14408 stays OPEN DRAFT):** Sync PR #14408 with `origin/main` (`BASELINE_DECLARED_PROBES` `131 -> 132`), encode the CTO Item 1 post-replacement immutable loopback delivery sequence and AC15 runtime verification contract, pass all local pre-ready/ratchet/CLO checks, push, and watch CI to terminal state. Zero edits to `apps/web-platform/infra/**`, `.github/workflows/**`, `tunnel.tf`, `scripts/encryption-posture-ledger.json`, or any of the 11 later listener/records files.
2. **Prerequisite Separation (PR #14414 `AC14` — non-negotiable):** Live web-1 immutable replacement (`W4 -> W5 -> W6` of PR #14414 using merged Vehicles #1–#5: `web1-mgmt-failover.yml`, exact-tuple AC2 proof, `Q1 -> Q2 -> B1 -> Q3 -> B2 -> Q4` via `web1-host-quiesce.yml`, `F` detach + unassigned readback, `R` create + `soleur.identity_attestation.v1`, post-R `web1-hostkey-capture.yml` + 28-web-1/10-web-2 parity, `B3` LB repoint -> fresh apex package -> `B4` weight restore -> deploy-only failback -> `FINAL_RELEASE` -> `B5` exact inventory baseline -> `UNPAUSE`) MUST complete FIRST on the still-wildcard `0.0.0.0:9000` configuration and produce an exact evidence-complete handoff. Never combine web-1 replacement with listener narrowing.
3. **Post-Replacement Rebase & Fresh Entry Gate (AC1):** After the evidence-complete replacement handoff and fresh operator scope approval, rebase the max-11-file listener/records PR onto post-replacement `main` (preserving Vehicle #2's web-1/web-class cloud-init conditional; any textual or semantic conflict is HOLD, never auto-resolved). Re-read live connector holders via `scripts/tunnel-connector-census.sh` (accounting for `#14397` jump-holder state) and fresh Better Stack trailing-16-minute per-holder unions (`via=https:9443` / `SOLEUR_WEBHOOK_TLS_HEALTH`, never summed counts); require green required checks (no entry-risk waiver).
4. **Later Listener/Records Diff (Maximum 11 Files, Not Authorized Now):** Edit only the 11 settled files listed below (no prep PR, no `tunnel.tf`, no `betterstack-logs-alerts.tf`, no `server.tf`, no apply/release workflow edits, no new collector/canary, no new ledger connections).
5. **Post-Replacement Two-Stage Immutable Loopback Delivery (Steps A–E):**
   - **Step A (Trigger-contained merge):** Merge the max-11-file listener/records PR to `main` with `[skip-web-platform-apply]` and `[skip-deploy-fix-apply]` each on its own merge-commit line; verify both push-apply workflows conclude `skipped`.
   - **Step B (Still-wildcard normal release & image coherence):** Run and verify a normal `web-platform-release.yml` release from the exact listener merge SHA to the still-wildcard hosts (`verify-peer-deploy` green over HTTPS `:9443`), then prove `apps/web-platform/infra/scripts/host-image-coherence-preflight.sh` green on that exact released image digest and merge SHA before any destroy.
   - **Step C (One-host-at-a-time immutable delivery — one command at a time, each bound by its own RFC 8785 `soleur.command_manifest.v1` digest, nonreusable evidence bundle, AP-024 read-only preview vs independently credentialed actuation separation, verbatim operator approval, and same-turn terminal watch):**
     - **C1 (`web-2` first):** Prove surviving connector holder via `scripts/tunnel-connector-census.sh` / `bastion-host-replace-gate.sh connector-guard` (`census_unavailable`/`version_unreadable` -> UNKNOWN/HOLD), fresh exact-type/location stock, escrow preflight, and image coherence. Replace `web-2` via `web-host-replace`, record GDPR Art. 5(2) retained root-disk (`keep_disk=true`) / D38 (`#13365`) disposition accountability and DSAR (Art. 15/17/20) / cross-host workspace erasure reconciler (`RECONCILER_OK`) continuity, and prove strict `fresh-host-boot-trail.sh` + post-replace web-2 host-key capture/reviewed pin merge + 10-web-2 parity + LB origin reconcile at weight 0 + full serve-gate / workspace-read / holder-health / `SOLEUR_WEBHOOK_TLS_HEALTH` eligibility BEFORE touching `web-1`.
     - **C2 (`web-1` last via Vehicles #2–#5 `Q -> F(detach) -> R` contract):** Execute the full compliant web-1 sequence from the exact listener merge SHA + coherent digest: pre-Q `web1-mgmt-failover.yml` (`ssh.` -> bastion, `deploy.` -> verified loopback-narrowed web-2, retained proxied apex/fallback -> eligible web-2) -> `Q1` freeze -> `Q2` drain -> `B1` connection-class/zero-unflushed proof -> atomic `Q3` weight apply -> `B2` weight/health readback -> `Q4` via `web1-host-quiesce.yml` (off-host positive controls + actual Hetzner `status="off"` + DSAR/erasure continuity) -> Q4-exit/F-entry proof -> `F` singleton `hcloud_volume_attachment.workspaces_luks` detach + unassigned/protection-intact readback -> `R` pre-create manifest (`new_server_id=null`, graded `hcloud_server.web["web-1"].id`, create-time `hcloud_placement_group.web_spread`, same `hcloud_volume.workspaces_luks`, `automount=false`, `prevent_destroy=true`) -> `R` create + read-only `soleur.identity_attestation.v1` + GDPR Art. 5(2) retained root-disk (`keep_disk=true`) / D38 (`#13365`) disposition accountability -> post-R `web1-hostkey-capture.yml` (non-dial boot -> off-host ECDSA-P256 fingerprint -> `ADMIN_IPS` comparison -> reviewed pin merge with trigger containment -> fresh freeze revalidation -> 28-web-1/10-web-2 parity) -> exact pre/post inventory + mapper/sentinel proof -> `B3` LB origin repoint + readback -> fresh apex-specific package + apex update + readback -> `B4` weight restoration + readback -> separate deploy-only failback to new web-1.
   - **Step D (`FINAL_RELEASE`, `B5`, `UNPAUSE`, and AC15 listener-owned runtime verification):** Run `FINAL_RELEASE` (`web-platform-release.yml` with explicit approved peer target matrix) verifying `verify-peer-deploy` between loopback-narrowed web-1 and web-2 over HTTPS `:9443`. Collect `B5` (restoration/deploy-failback/final-release readbacks, post-restoration web-2 drain to `0` open customer HTTP/WebSocket connections, served SHA, active-LB/fallback/direct censuses, DSAR Art. 15/17/20 export & cross-host erasure reconciler `RECONCILER_OK` continuity verification, per-holder trailing-16-minute Better Stack unions whose entire lookback postdates both hosts' restarts — never summing overlapping counts — and original-plus-release-delta exact inventory), then execute `UNPAUSE` as its own manifest command. Bind **AC15** to exact merge/apply/replace/release run IDs and preserve `#14409`/`#14367` and deferred-alert non-overclaim boundaries.
   - **Step E (Host-scoped rollback R8 & delayed `Ref #14081` closure):** Rollback is host-scoped immutable recovery from the last-known-good coherent post-prerequisite config/image pair (never whole-PR revert), preserving R8 (restore wildcard `0.0.0.0:9000` on every affected host + green post-restoration release before any PR 2a or older cleartext revert). Keep `Ref #14081` open until every required post-replacement and AC15 live-evidence matrix row is green; missing, unrun, or red evidence requires action-required handling.

## Technical Approach

### Architecture

```mermaid
flowchart LR
  C["Peer deploy client"] -->|"verified TLS 1.3 :9443"| S["stunnel4 on each web host"]
  S -->|"127.0.0.1:9000"| W["webhook.service -ip 127.0.0.1"]
  W -->|"existing HMAC verification"| H["deploy-peer / deploy-status handlers"]
```

### Current Planning-Only Diff

- Create `knowledge-base/project/plans/2026-12-18-feat-webhook-loopback-narrowing-plan.md`.
- Create `knowledge-base/project/specs/feat-one-shot-14081-webhook-loopback-pr2b/tasks.md`, `decision-challenges.md`, and `session-state.md`.
- Create `knowledge-base/project/learnings/workflow-issues/2026-12-18-opencode-pr2b-pipeline-recovery-notes.md`.
- Edit `plugins/soleur/test/preflight-discoverability-test.test.ts` only for the CTO-ruled `131 -> 132` baseline (synced against `origin/main` at `131`) and PLACEMENT/TRUTH/NO-SUBSTITUTE comment. No plugin component, manifest, version, README count, or skill description changes.

### Later Listener/Records Diff — Maximum 11 Files, Not Authorized

1. `apps/web-platform/infra/webhook.service`
2. `apps/web-platform/infra/cloud-init.yml`
3. `apps/web-platform/infra/infra-config-install.sh`
4. `apps/web-platform/infra/firewall-9000-deny.test.sh`
5. `apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh`
6. `plugins/soleur/skills/postmerge/references/deploy-status-debugging.md`
7. `knowledge-base/engineering/operations/runbooks/betterstack-log-query.md`
8. `scripts/encryption-posture-ledger.json`
9. `knowledge-base/engineering/architecture/decisions/ADR-346-private-network-tls-termination-for-deploy-webhook.md`
10. `knowledge-base/engineering/architecture/diagrams/model.c4`
11. `knowledge-base/engineering/architecture/diagrams/model.likec4.json` — generated, never hand-edited

Keep `webhook-tls.test.sh` unchanged by preserving the deferred alert text and the runbook's pinned heading/traffic/530 grep anchors. Exclude `betterstack-logs-alerts.tf`, `server.tf`, both apply workflows, the release workflow, collector/tests, additional ADRs/NFR/runbooks, and new ledger connections.

### Implementation Phases

#### Phase 0 — Current Re-scope, Semantic-Rebase Correction, and Planning Gate

- Record the operator's no-waiver, hold-for-re-scope, and `Ref #14081` decisions, the 2026-12-18 CTO re-scope rulings, and the 2026-12-27 CTO semantic-rebase delivery correction (Item 1 & Item 2).
- Sync `plugins/soleur/test/preflight-discoverability-test.test.ts` with `origin/main` (`131 -> 132`) with the required PLACEMENT/TRUTH/NO-SUBSTITUTE comment, run local pre-ready/ratchet/CLO checks on the exact head, push, watch CI to terminal state, and keep PR #14408 OPEN DRAFT under HOLD.
- Do not start listener implementation, touch `apps/web-platform/infra/tunnel.tf` or any live infra file, or create the withdrawn collector/canary/workflow files.

#### Phase 1 — Prerequisites Before Any Later Listener Edit

- **Completed non-destructive code/test prerequisites on `main`:** Vehicle #1 (`#14575`), Vehicle #3 (`#14565`), Vehicle #4 (`#14592`), Vehicle #5 (`#14684`), and Vehicle #2 (`#14743`, `web1-host-quiesce.yml` + Phase 2.1–2.2 replacement/recovery/stock/LB/observability gates).
- **Still required before any later listener edit:**
  1. Completed live web-1 immutable replacement on the still-wildcard `0.0.0.0:9000` configuration with an evidence-complete handoff (PR #14414 `AC14` — including exact-tuple AC2 proof, tested Art. 32 personal-data restore, CFO expense-ledger reconciliation, and full `W4 -> W5 -> W6` verification).
  2. Post-replacement rebase of the max-11-file listener/records PR onto post-replacement `main` (preserving Vehicle #2's web-1/web-class cloud-init conditional; any textual/semantic conflict is HOLD).
  3. Fresh green required checks and bounded post-replacement holder-specific health/check read (`scripts/tunnel-connector-census.sh` + Better Stack trailing-16-minute per-holder unions, accounting for `#14397` jump-holder state).
  4. Exact-SHA released immutable image passing `apps/web-platform/infra/scripts/host-image-coherence-preflight.sh`, trigger containment proof, fresh operator scope approval, mandatory CLO compliance re-review on the listener PR diff, and verbatim per-command authorization for each production command. These prerequisites are not satisfied by this planning diff.

#### Phase 2 — Later RED Guards

- Add the independent semantic bind checker to `firewall-9000-deny.test.sh`, with a header separating HCL-firewall ownership from systemd/YAML bind ownership. Keep parity in `web-host-provisioner-parity.test.sh` and digest lockstep in `infra-config-install.test.sh` independent.
- Add positive controls and wildcard/omitted-`-ip` mutants on each copy, plus harness/final-exit mutants. Execute the actual top-level script process, require nonzero for every negative/vacuity/conservation case and zero for compliant controls, and ensure no pipeline masks status. Re-derive `FLOOR` from the final battery.
- Record expected RED against the current wildcard copies before editing them. Do not claim a reproduced current-head final-exit bug; the existing final status test is preserved and strengthened by process-level mutation proof.

#### Phase 3 — Later Listener and Minimal Records

- Change both unit copies to `-ip 127.0.0.1`, preserve readiness and unrelated directives, then recompute `SERVICE_SHA256` from the final standalone unit.
- Update only the named verify-script/debugging/Better Stack runbook prose while preserving mechanically read anchors and success output.
- Edit only the two existing ledger rows required by Stage 3; append the ADR-346 cutover record; update `model.c4` and regenerate `model.likec4.json`.
- Leave the alert file and its stale `incident_cause` unchanged. Record that deferral in the PR and closure matrix.

#### Phase 4 — Later Post-Replacement Immutable Delivery, AC15 Verification, and Closure

- Execute Steps A–E of Proposed Solution & Delivery Sequencing in exact order ONLY after live web-1 replacement has produced an evidence-complete handoff (PR #14414 `AC14`). Skip markers (`[skip-web-platform-apply]` and `[skip-deploy-fix-apply]`) suppress only the two in-place push applies; they do not order the independent release workflow, so Step B's still-wildcard release and image-coherence preflight must be sequenced explicitly before Step C.
- Enforce one-command-at-a-time execution under RFC 8785 `soleur.command_manifest.v1`, nonreusable evidence bundles (`B1`–`B5`), AP-024 read-only preview vs independently credentialed actuation separation, and separate verbatim authorization + same-turn terminal watch for every real replace/dispatch (C1 `web-2` first with proven surviving connector holder, boot trail, post-replace host-key pin/10-web-2 parity, LB reconcile at weight 0, and full serve-gate eligibility; then C2 `web-1` last via Vehicles #2–#5 `web1-mgmt-failover.yml` -> `Q1`–`Q4` via `web1-host-quiesce.yml` -> `F` detach -> `R` create + `soleur.identity_attestation.v1` -> post-R `web1-hostkey-capture.yml` + 28/10 parity -> `B3` -> apex -> `B4` -> deploy-only failback). No rerun, manual apply, bounded re-push, concurrent host replacement, or second attempt is covered by a prior authorization.
- Run Step D (`FINAL_RELEASE` with explicit approved peer target matrix + `B5` post-restoration web-2 zero-connection drain and exact inventory + `UNPAUSE`) and bind **AC15** listener-owned runtime verification to exact merge/apply/replace/release run IDs, `soleur.identity_attestation.v1` / strict `boot_id` on both hosts, `infra-config` digest/parity lockstep, green `verify-peer-deploy` (`via=https:9443`), and trailing-16-minute per-holder Better Stack unions whose entire lookback postdates both hosts' restarts (never summing overlapping `peer_sessions` counts). Preserve the `#14409`, `#14367`, and deferred-alert non-overclaim boundaries.

## Infrastructure (IaC)

- Later delivery must use cloud-init/Terraform immutable re-provisioning in the existing R2-backed root AFTER live web-1 immutable replacement has already landed on the still-wildcard configuration (PR #14414 `AC14`). The withdrawn option-C in-place deviation and the superseded listener-first/web-2-first sequence are not implementation authority.
- The 11-file listener/records diff adds no Terraform resource, provider, variable, secret, firewall rule, alert, workflow target, or workflow automation, and never touches `apps/web-platform/infra/tunnel.tf`. Vehicles #1–#5 non-destructive web-1 replacement code/tests (`#14575`, `#14565`, `#14592`, `#14684`, `#14743`) are already merged on `main`; live replacement execution remains separately gated.
- On the later listener merge commit, put `[skip-web-platform-apply]` and `[skip-deploy-fix-apply]` each on its own line. Verify both in-place applies conclude `skipped`; explicitly sequence the independent normal release and `host-image-coherence-preflight.sh` check afterward before any destroy.
- Consume the released coherent digest before any destroy. Deliver one host at a time (`web-2` first in C1 only while the connector guard proves another live holder and full post-replace serve-gate/host-key/10-web-2 parity passes, then `web-1` last in C2 through the landed Vehicles #2–#5 `Q -> F(detach) -> R` + `soleur.command_manifest.v1` + `soleur.identity_attestation.v1` + `B1`–`B5` + AP-024 contract).
- Existing replace destroys before create. Fresh target-type/location stock, dependent attachments, connector identity/safety, and named host-scoped rollback are mandatory. Every real replace/dispatch needs separate verbatim per-command authorization and same-turn terminal watch.

## Downtime & Cutover

- The offline-inducing operation is immutable host destroy/create on the production deploy control plane. Evaluate zero downtime first: one-host-at-a-time replacement with a proven surviving connector holder, coherent released image, boot/peer verification, and final release is the required path.
- Residual downtime is not pre-approved. Any residual window requires explicit operator sign-off and a bounded maintenance window before the corresponding command.
- Rollback is host-scoped immutable recovery using the last-known-good released image and parent Terraform configuration. Rehearse both destroy-landed/create-failed and create-succeeded/verification-failed cases before replacement; do not use a whole-PR revert as the rollback mechanism.
- Preserve R8: restore PR 2b's wildcard listener on every affected host and obtain a green post-restoration release before any PR 2a or older cleartext revert.

## Hypotheses

1. **Runtime private-interface refusal — unverified, #14409.** Structural argv checks and port readiness do not prove the effective socket, drop-ins, activation, or alternate listener path.
2. **Public firewall — static evidence only.** The existing HCL/mutation battery covers repository configuration, not live Hetzner firewall/attachment readback or guest nftables.
3. **DNS/routing and TLS — PR 2a evidence exists but is stale for a later merge.** Comment `7847718706` and run `50116132731` support the prior path; fresh holder-specific evidence is mandatory.
4. **Application path — prior evidence exists, changed path unproven.** Run `50339713894` passed `verify-peer-deploy`; later replacement requires a new final release and fresh peer evidence.
5. **Immutable web-1 path — non-destructive prerequisites landed, live replacement still blocking.** Non-destructive Vehicles #1–#5 (`#14575`, `#14565`, `#14592`, `#14684`, `#14743`) are merged on `main`, but live web-1 replacement remains HOLD pending exact-tuple AC2 proof, tested Art. 32 personal-data restore, CFO expense-ledger reconciliation, and verbatim per-command operator authorization. Listener narrowing stays strictly post-replacement (`AC14`).

## Architecture Decision (ADR/C4)

- Later, amend only ADR-346 with the accepted PR 2a/2b cutover record and the immutable-delivery constraint. Do not record the withdrawn in-place deviation as accepted architecture and do not create a new ADR.
- Later, update `model.c4` to preserve exactly three Cloudflare ingress rules while documenting direct web-host peer `POST /hooks/deploy-peer` and `GET /hooks/deploy-status` over verified TLS 1.3 `:9443` to loopback `:9000`. Introduce no self-edge or new element; document the internal host-to-host hop at the existing cluster altitude.
- Regenerate `model.likec4.json` with `bash scripts/regenerate-c4-model.sh`; never hand-edit it. Run the C4 count, freshness, syntax, render, and canonical-mirror checks.

## Non-Goals

- No current listener/product edit, prep-PR merge, in-place apply, production replace/dispatch, or issue closure.
- No alert-file/SQL/roster change; the alert `incident_cause` correction is deferred and must not be described as completed.
- No manifest collector, new canary/dependency, apply/release workflow edit, bounded-re-push change, or revert-selector framework.
- No new `deploy-peer`/`deploy-status` ledger rows, tmpfs store kind, `non_iac_stores` entry, or persistent-store delta.
- No ADR-068/100/114, NFR-026, `inngest-server.md`, `monitor-send-failed-alert.md`, broad historical-record sweep, prose census, or expanded argv grammar project.
- No readiness-helper rewrite or exact runtime socket/private-interface probe; #14409 remains separate. No curl compiled-CA/peer-target change; #14367 remains separate.
- No client transport change, public security/PQ claim, legal-document edit, announcement, plugin version/manifest change, or new model-visible skill.

## Alternative Approaches Considered

| Alternative | Disposition |
|---|---|
| Expanded in-place deviation with manifest and canary | Rejected by operator scope review and CTO re-scope; violates the immutable-running-host rule and dark-launch gate policy. |
| Merged collector/canary prep PR | Rejected; infra paths trigger production apply/release and new gates cannot validate themselves on the same apply. |
| Alert prose edit in the listener PR | Deferred; it triggers a second apply outside the minimal listener scope. |
| Two new peer ledger rows and tmpfs store changes | Rejected; Stage 3 requires two existing-row edits, and tmpfs is already absent from store inventories. |
| Whole-PR git revert as production rollback | Rejected; use host-scoped immutable recovery with the last-known-good image and parent configuration. |
| Immutable one-host-at-a-time replacement | Selected for any later authorized implementation, subject to the unmet web-1/#6964 and evidence prerequisites. |

## User-Brand Impact

- **If this lands broken, the user experiences:** stalled `app.soleur.ai` releases/hotfixes, failed or fail-open deploy-status reads, lost deploy/infra-config control-plane availability, or reduced Cloudflare Tunnel connector/HA capacity during a failed web-host rebuild/replacement.
- **If this leaks, the user's infrastructure control plane is exposed via:** a wildcard/omitted/alternate listener on `10.0.1.0/24`, stale drop-ins or socket activation, or inaccurate records that encourage an unsafe cleartext rollback. Committed argv is not runtime exposure proof.
- **Brand-survival threshold:** `single-user incident`.
- **Threshold decision:** the deploy webhook and peer fan-out form the production release and infra-config control plane; one broken narrowing or replacement can block urgent fixes for every user.
- **CPO sign-off:** prior `APPROVED WITH CONDITIONS` is historical, not authorization for the revised delivery path. Fresh operator scope approval is required after the prerequisites; `soleur:engineering:review:user-impact-reviewer` must run at later review time.

## Observability

```yaml
liveness_signal:
  what: "5-minute SOLEUR_WEBHOOK_TLS_HEALTH row on every roster web host with stunnel :9443 listener, tls13_ok, tls12_refused, certificate hashes, peer_sessions, and self_sessions; it does not measure webhook's exact :9000 bind"
  cadence: "5m; Better Stack evaluates every 300s over a 900s window; health rows also have a trailing journal lookback that closure must account for"
  alert_target: "Existing webhook_tls_probe_silent, webhook_tls_peer_absent, and monitor_send_failed routes"
  configured_in: "apps/web-platform/infra/soleur-webhook-tls-health.timer, soleur-webhook-tls.sh, vector.toml, betterstack-logs-alerts.tf"
error_reporting:
  destination: "L3 Vector journald -> Better Stack Logs; L6 GitHub Actions run logs/::error:: and existing apply/release verdicts; L5 Sentry only for direct events carrying release context"
  fail_loud: "SOLEUR_WEBHOOK_TLS_REFUSED, apply/replace/release failure, missing health rows, image-coherence refusal, or infra-config service_pin rejection"
failure_modes:
  - mode: "wildcard, omitted, divergent, or alternate listener configuration"
    detection: "L6 CI structural and process-exit mutation rows on both unit copies; exact effective runtime socket remains unobserved and tracked in #14409"
    alert_route: "CI required test check and infra-validation failure"
  - mode: "stale SERVICE_SHA256 blocks the corrected unit"
    detection: "L6 test_service_pin_matches_repo_unit and automated image/apply coherence refusal"
    alert_route: "CI and automated apply/replace failure"
  - mode: "health shipping fails on any roster web host"
    detection: "L3 existing N-host webhook_tls_probe_silent missing-host scalar"
    alert_route: "Existing Better Stack alert email/escalation policy"
  - mode: "a watched connector holder is absent while the aggregate alert stays quiet"
    detection: "L3 holder-specific peer_sessions readback for every merge-time holder; aggregate silence is insufficient"
    alert_route: "Existing Better Stack alert plus per-holder readback"
  - mode: "backend application path fails while TLS health remains green"
    detection: "L6 final normal release verify-peer-deploy plus L3 fresh via=https:9443/peer_sessions evidence; health rows alone are insufficient"
    alert_route: "Release verification failure and action-required closure hold"
  - mode: "immutable replace destroys a host but create/boot verification fails"
    detection: "L6 scoped apply/replace run and boot trail plus L3 fresh-host Vector/Better Stack markers"
    alert_route: "Existing apply/replace failure route and rehearsed host-scoped immutable recovery"
  - mode: "unsafe rollback restores cleartext clients before restoring the wildcard listener"
    detection: "L6 post-restoration release verification and ADR/runbook order review"
    alert_route: "Release/apply verification failure; PR 2a/older revert remains blocked"
logs:
  where: "Existing persistent systemd journal and Vector -> Better Stack Logs path plus GitHub Actions run logs; no new manifest artifact store"
  retention: "Existing Better Stack, journald, and GitHub Actions retention; no change"
discoverability_test:
  command: "bash scripts/betterstack-query.sh --since 30m --grep SOLEUR_WEBHOOK_TLS_HEALTH --limit 5"
  expected_output: "SOLEUR_WEBHOOK_TLS_HEALTH"
  credentials_required: "Doppler soleur/prd_terraform Better Stack query credentials — no unauthenticated warehouse or public host-health read surface exists, and a source grep is not live evidence"
```

## Encryption Posture

No new persistent-store delta, connection, recipient, or retention surface is introduced. The withdrawn collector would have created artifact-metadata questions; it is not part of this plan.

Later, edit only the two existing Stage 3 ledger rows. Remove only stale cleartext-peer/wildcard-listener residuals after live narrowing; preserve the primary row's `classical-exception` and the web-2 connector row's `hybrid-mlkem`, existing custody/impersonation/revocation/telemetry disclosures, `disclosed_as: "not-publicly-claimed"`, and #14367/#14409 qualifications. Add no `deploy-peer`/`deploy-status` rows.

Evidence wording must distinguish run `49059146124` (reverse web-2→web-1), run `50116132731` (forward web-1→web-2 terminator), and run `50339713894`/comment `7847718706` (authenticated application behavior). None directly measures forward negotiated KEX. State `classical-exception` from stunnel4/Ubuntu 24.04/OpenSSL 3.0 construction and mark the exact forward negotiated group unmeasured unless direct evidence is later collected; do not write that those runs "show classical X25519."

Tmpfs is already absent from `stores[].at_rest` and `non_iac_stores`. Preserve that absence and the existing tmpfs key-custody/`does_not_defend` prose; do not delete a nonexistent entry or add a volatile store kind.

## Guard Contract

### Guard 1 — Loopback-only webhook bind and public-firewall deny

**Property.** Every standalone and fresh-host webhook unit has exactly one usable `ExecStart` with `-port 9000 -ip 127.0.0.1`; `DENIED_PORTS = (9000, 9443)` and the existing additive-firewall denials remain unchanged.

**Assembly.** The standalone `apps/web-platform/infra/webhook.service` and the `/etc/systemd/system/webhook.service` block in `apps/web-platform/infra/cloud-init.yml` flow independently through the semantic bind checker in `apps/web-platform/infra/firewall-9000-deny.test.sh`. `web-host-provisioner-parity.test.sh` owns cross-copy directive parity; `infra-config-install.test.sh` owns digest lockstep; the existing `check_fw.py` path owns HCL firewall structure. The suite header names these separate parser domains and failure guidance.

**Mutation matrix:**

| Defect or control | Standalone unit expected | Cloud-init mirror expected |
|---|---|---|
| `-ip 0.0.0.0` | RED, top-level process nonzero | RED, top-level process nonzero |
| Omitted `-ip` | RED, top-level process nonzero | RED, top-level process nonzero |
| Positive control: unmodified compliant copy | PASS, process zero | PASS, process zero |
| Empty extraction / broken case counter / deleted final-status propagation | RED — vacuity, conservation, or harness failure is nonzero | RED — vacuity, conservation, or harness failure is nonzero |

**Parser mechanism.** Use a narrow, fail-closed local argv grammar and evaluate every copy independently; do not present it as a general systemd/YAML parser or as proof of runtime socket state. Extract the mirror's webhook `write_files` body non-vacuously. Alternative socket activation, drop-ins, quoting/expansion, and exact private-interface refusal remain #14409 runtime evidence, not hidden assumptions in this guard.

**Anchor.** The standalone unit is canonical only as the byte input to `SERVICE_SHA256`; this does not erase the existing cloud-init source-of-truth comment or the independent mirror/parity consumers. A weakening must move unit, mirror, digest, and independently reviewed expected argv together.

**Threat model.** accidental drift (residuals explicitly accepted and tracked: runtime socket/drop-in/activation divergence in `#14409`; compiled-CA directory boundary in `#14367`; deferred alert `incident_cause` prose in `betterstack-logs-alerts.tf`).

## Scope Check

### Ask Mapping

| # | User ask | Plan item | Status |
|---|---|---|---|
| 1 | Terminator on every web host | Completed by PR 1 #14307 | descoped — justification: already merged; reopening duplicates completed work |
| 2 | Fresh-host terminator bootstrap | Completed by PR 1 #14307 | descoped — justification: already merged and covered by fresh-host activation evidence |
| 3 | Peer clients use verified HTTPS `:9443` | Completed by PR 2a #14349 | descoped — justification: already merged; this plan preserves the transport |
| 4 | N-host `webhook_tls_probe_silent` | Completed by PR 2a #14349 | descoped — justification: already merged; no alert SQL change |
| 5 | Re-scope `peer_sessions` prose | Later files 5–8 | mapped — verify-script/runbook/ledger prose only; alert comments/`incident_cause` deferred by CTO Re-scope Item 1 |
| 6 | Narrow listener, preserve readiness, update firewall deny tests | Later files 1–4 and Guard 1 | mapped |
| 7 | Update both existing ledger rows and remove `:9000` residuals | Later file 8 and AC6 | mapped — exactly two existing rows, no new connections |
| 8 | No public security claim without CPO decision | Non-Goals, Observability, Encryption Posture | mapped |
| 9 | Use the 2026-12-18 #14081 entry comment as entry evidence | Research Insights and AC1 | mapped — fresh green read still required because no waiver was granted |
| 10 | Plan Stage 3 of the archived peer-TLS plan | Entire revised plan | mapped with explicit alert deferral and CTO immutable-delivery constraint; closure cannot claim every Stage 3 prose record changed |

### Plan-Item Provenance

| Plan item | Source | Verdict |
|---|---|---|
| Listener, mirror, digest, firewall guard | Issue #14081 items 6–7 and archived Stage 3 | asked |
| Verify-script/debugging/Better Stack runbook prose | Issue #14081 item 5 and archived Stage 3 | asked |
| Alert-file prose | Archived Stage 3 | descoped — justification: avoids a second production apply under the operator's re-scope hold; deferral is explicit in AC5/AC10 |
| ADR-346 and C4 mirror | Archived Stage 3 | asked |
| Immutable replacement and skip/release sequencing | `hr-prod-host-config-change-immutable-redeploy`, `wg-dark-launch-deploy-gates`, CTO Re-scope Items 2/3/5 | inferred — justification: mandatory compliance with running-host and deploy-gating rules |
| Discoverability `131 -> 132` metadata (originally `122 -> 123`) | G1 corpus measurement and CTO follow-up / semantic-rebase rulings | inferred — justification: the new genuine credential declaration otherwise leaves the planning head red |
| Session-error learning file | `wg-every-session-error-must-produce-either` | inferred — justification: durable record of failed children, invocation errors, and scan refusal |

### Split Assessment

- **Current planning diff:** 2 subsystem roots (`knowledge-base`, `plugins/soleur`), 6 files vs `origin/main` (planning/spec/learning artifacts + `131 -> 132` discoverability metadata).
- **Later listener/records diff:** 4 subsystem roots (`apps/web-platform`, `plugins/soleur`, `scripts`, `knowledge-base`), maximum 11 files, approximately 400 lines including the generated C4 mirror; re-measure on the final head.
- **Recommendation:** push only the current planning diff after targeted G1 passes on the exact head. Do not create a merged prep PR. Keep any later listener/records change in one PR with both in-place apply skip markers; separate immutable-replacement prerequisite engineering requires its own plan, scope, and authorization. No second production apply is authorized.

## Acceptance Criteria

### Current Planning Gate

- [ ] **AC0 — Planning-head integrity:** `BASELINE_DECLARED_PROBES = 132` (synced against `origin/main` at `131`) has the required `131 -> 132` PLACEMENT/TRUTH/NO-SUBSTITUTE comment; targeted G1, pre-ready checks, ratchet lane, and mandatory CLO compliance re-review pass on the exact pushed head; the PR body uses `Ref #14081` (never an auto-close keyword for `#14081`) and includes `## Changelog`; PR #14408 remains OPEN DRAFT under HOLD; no listener/product file, `tunnel.tf`, or production dispatch is included.

### Later Functional Requirements — Not Authorized

- [ ] **AC1 — Fresh post-replacement entry gate:** live web-1 immutable replacement has produced an evidence-complete handoff (`AC14`), the max-11-file listener/records PR is rebased cleanly onto post-replacement `main` (preserving Vehicle #2's cloud-init conditional; any conflict is HOLD), required checks are green, and a fresh bounded holder-specific health/check read (`scripts/tunnel-connector-census.sh` + Better Stack trailing-16-minute per-holder unions, accounting for `#14397` jump-holder state) is green for every merge-time connector holder. No entry-risk waiver is claimed.
- [ ] **AC2 — Loopback lockstep:** both unit copies contain exactly one usable `ExecStart` with `-port 9000 -ip 127.0.0.1`; `soleur-wait-ready port 9000 webhook_bound || exit 1` is byte-identical and no banned service literal is introduced.
- [ ] **AC3 — Delivery digest:** `SERVICE_SHA256` equals the final standalone unit digest and `infra-config-install.test.sh` passes without a hardcoded test-digest edit.
- [ ] **AC4 — Guard proof:** `DENIED_PORTS = (9000, 9443)` is unchanged; compliant controls exit zero; wildcard and omitted `-ip` on each copy and every harness/final-exit mutant exit nonzero for the intended reason; vacuity/conservation cannot pass empty; `FLOOR` equals the measured final battery.
- [ ] **AC5 — Minimal record integrity:** alert SQL/file and `webhook-tls.test.sh` remain unchanged; `apps/web-platform/infra/tunnel.tf` remains untouched; named runbook heading/traffic/530 anchors and verify-script success output remain intact; the PR and closure matrix explicitly state that alert `incident_cause` prose is deferred.
- [ ] **AC6 — Honest minimal ledger:** exactly the two existing Stage 3 rows change and no connection/store row is added; existing PQC classifications and `not-publicly-claimed` (for new posture claims only; existing public LUKS disclosures preserved) remain; custody, impersonation, revocation, telemetry, `#14367`, and `#14409` disclosures remain; run directions and unmeasured forward KEX are stated honestly; tmpfs store absence and residual prose are preserved. Re-measure the baseline count on the implementation head.
- [ ] **AC7 — Architecture records:** ADR-346 and `model.c4` reflect the accepted post-replacement immutable state without recording the withdrawn deviation; `model.likec4.json` is generator-fresh and all C4 checks pass.
- [ ] **AC8 — Post-replacement immutable delivery prerequisites and order (Steps A–D):** live web-1 immutable replacement has already completed on still-wildcard config (`AC14`, never combined with narrowing); both in-place applies conclude `skipped` on the listener merge commit (Step A); the still-wildcard normal release passes `verify-peer-deploy` and the exact-SHA released image passes `host-image-coherence-preflight.sh` before any destroy (Step B); Step C1 replaces `web-2` first with surviving connector proof, fresh stock, escrow preflight, boot trail, post-replace host-key pin/10-web-2 parity, LB reconcile at weight 0, full serve-gate eligibility, and GDPR Art. 5(2) retained root-disk (`keep_disk=true`) / D38 (`#13365`) disposition accountability + DSAR/erasure-reconciler (`RECONCILER_OK`) continuity; Step C2 replaces `web-1` last via Vehicles #2–#5 (`web1-mgmt-failover.yml` -> `Q1`–`Q4` via `web1-host-quiesce.yml` -> `F` detach -> `R` create + `soleur.identity_attestation.v1` + Art. 5(2) retained root-disk / D38 disposition accountability -> post-R `web1-hostkey-capture.yml` + 28/10 parity -> `B3` -> apex -> `B4` -> deploy-only failback), each command bound by its own RFC 8785 `soleur.command_manifest.v1`, nonreusable evidence bundle, AP-024 separation, verbatim operator approval, and same-turn terminal watch.
- [ ] **AC9 — Host-scoped rollback (R8):** destroy-landed/create-failed and create-succeeded/verification-failed recovery cases use host-scoped immutable recovery from the last-known-good coherent post-prerequisite image and parent Terraform configuration; no whole-PR revert is used; wildcard `0.0.0.0:9000` restoration on every affected host and a green post-restoration release precede any PR 2a or older cleartext revert.
- [ ] **AC10 & AC15 — Listener-owned runtime verification and delayed qualified closure:** a per-AC matrix binds fresh live evidence to the exact listener merge SHA, exact apply/replace/release run IDs, `soleur.identity_attestation.v1` / strict `boot_id` on both hosts, `infra-config` digest/parity lockstep, `FINAL_RELEASE` `verify-peer-deploy` (`via=https:9443`), `B5` post-restoration web-2 zero-connection drain + DSAR (Art. 15/17/20) export and cross-host workspace erasure reconciler (`RECONCILER_OK`) continuity + Art. 5(2) retained root-disk (`keep_disk=true`) / D38 (`#13365`) disposition records + exact original-plus-release-delta inventory, `UNPAUSE`, and trailing-16-minute per-holder Better Stack unions whose entire lookback postdates both hosts' restarts (never summing overlapping counts). Static argv + port-9000 readiness + `:9443` peer success do NOT prove effective runtime socket bind / private-interface refusal / absence of drop-ins or socket activation without a separate `#14409` runtime bind probe: `#14409`, `#14367`, and the deferred alert prose remain explicit, and no "residual-removed-live" or public security/PQ/loopback-verified/pinned-CA/universal-encryption claim is made. Keep `Ref #14081` open until every required post-replacement and AC15 row is green.

### Non-Functional Requirements

- [ ] Re-measure byte budgets, literal ceilings, assertion floors, shellcheck, credential-trace checks, and affected-path coverage on the later head; report unrun coverage explicitly.
- [ ] No new recurring vendor spend, persistent artifact store, retention change, public claim, legal-document edit, or plugin version/manifest change.
- [ ] Existing health rows/alerts remain active; exact runtime-bind evidence remains tracked rather than hidden.

### Quality Gates

- [ ] Current: targeted G1 and plan/rule/frontmatter lints pass on the exact planning head before push.
- [ ] Later: all targeted listener, cloud-init, ledger, C4, shell, image-coherence, and documentation suites pass, followed by affected-path and required CI checks.
- [ ] Later: `soleur:engineering:review:user-impact-reviewer` runs during review; no public security claim or legal-document edit occurs.

## Domain Review

**Domains relevant:** engineering, operations, legal, product (CPO sign-off only — UI tier NONE).

### Engineering (CTO)

**Status:** 2026-12-18 re-scope ruled and 2026-12-27 semantic-rebase delivery correction ruled (Item 1 & Item 2); implementation and production HOLD.
**Assessment:** post-replacement two-stage immutable loopback delivery (Steps A–E) reusing merged Vehicles #1–#5 (`#14575`, `#14565`, `#14592`, `#14684`, `#14743`) is the only compliant later path. Replacement and loopback narrowing are never combined (`AC14`). Expanded Items 1 and 4–6 remain withdrawn, Item 2's two-new-row requirement remains rejected, and Item 3 preserves the already-absent tmpfs store entry. The later listener/records maximum remains 11 files; PR #14408 stays OPEN DRAFT under HOLD with `BASELINE_DECLARED_PROBES` synced to `131 -> 132`.

### Operations (COO + Terraform Architect)

**Status:** HOLD pending separate immutable-path prerequisites.
**Assessment:** no collector/canary/workflow automation is authorized. Existing scoped-plan, image-coherence, stock, connector, boot-trail, release, and Better Stack evidence must be bound to exact SHAs/run IDs. The web-1 replacement barriers and destroy-before-create risk require separate engineering and rehearsed recovery.

### Legal (CLO + GDPR Gate)

**Status:** 2026-12-27 CLO internal compliance re-review `CONDITIONAL PASS` (OPEN DRAFT / HOLD — planning-only semantic-rebase correction); all P2/P3 findings addressed inline.
**Assessment:** no new processing purpose, recipient, sub-processor, transfer, payload field, artifact store, or retention change is proposed. Preserve honest residual wording and `disclosed_as: "not-publicly-claimed"` (for genuinely new posture claims / the two webhook ledger rows only; existing public LUKS disclosures preserved); preserve tested Art. 32 restore, GDPR Art. 5(2) retained root-disk (`keep_disk=true`) / D38 (`#13365`) disposition accountability, and DSAR (Art. 15/17/20) + cross-host erasure reconciler (`RECONCILER_OK`) continuity across Step C1/C2/`B5`; fresh mandatory CLO re-review required on the later 11-file listener/records PR diff before merge. No legal-document edit or public claim is authorized.

### Product (CPO)

**Status:** HOLD FOR OPERATOR DISPOSITION OF THE REVISED SCOPE.
**Assessment:** the operator declined an entry-risk waiver and the expanded package, and selected `Ref #14081` with delayed closure. The revised minimal scope still requires fresh green entry evidence, separate immutable-path prerequisites, and explicit later production authorization. No UI file or user-facing flow changes.

### Plan Review Panel

**Status:** deepen-plan and CTO re-scope complete; no implementation review claimed.
**Mechanical findings applied:** second-apply/alert deferral, prep-PR withdrawal, immutable-only post-replacement delivery (Steps A–E), explicit release sequencing, dark-launch compliance, minimal 11-file later scope, two-existing-row ledger correction, tmpfs correction, process-exit mutation contract, Art. 5(2)/D38/DSAR continuity clauses, and `131 -> 132` planning metadata sync.
**Taste dispositions:** independent bind semantics remain in the firewall suite with explicit parser ownership (CTO-ruled); ledger templating/new rows and the historical sweep are rejected; marketing excerpting guardrails remain; no public reuse is authorized.
**Evidence limitation:** both SAST copies returned `refuse`; 70 rows and the high-load unscannable file are recorded in `session-state.md`, not claimed clean or classified without a baseline comparison.

## Test Scenarios

- **TS1 (`unit`):** Given the current wildcard copies, when the later bind checker runs, then each copy fails; after the listener edit, both compliant controls pass with exactly one `-port 9000 -ip 127.0.0.1` argv.
- **TS2 (`unit`):** Given wildcard and omitted `-ip` mutants on each copy plus broken counter/final-exit mutants, when the actual top-level script process runs, then every negative case is nonzero for its intended reason, compliant controls are zero, and no pipeline masks status.
- **TS3 (`integration`):** Given the final unit/mirror/digest, when `infra-config-install.test.sh`, `infra-config-apply.test.sh`, `web-host-provisioner-parity.test.sh`, and its mutation suite run, then digest, directive parity, readiness, and delivery lockstep pass.
- **TS4 (`integration`):** Given the minimal records diff, when `webhook-tls.test.sh`, `verify-tunnel-ingress-origin-infradir.test.sh`, and affected documentation checks run, then deferred alert text and all pinned runbook/success anchors remain unchanged.
- **TS5 (`unit`):** Given the two-existing-row ledger edit, when repo-sweep and mutation lint run, then no row/store is added, baseline names and PQC classifications are retained, tmpfs absence is preserved, and stale residuals/evidence wording are corrected.
- **TS6 (`integration`):** Given the edited `model.c4`, when the generator and count/freshness/syntax/render/mirror checks run, then the generated JSON is fresh and no count or reference drift appears.
- **TS7 (`integration`):** Given the cloud-init/helper edits, when templatefile suites, `cloud-init-user-data-size.test.ts`, and `tests/scripts/test-host-image-coherence-preflight.sh` run, then rendering, measured budgets, and image/apply hash coherence pass.
- **TS8 (`e2e`, `pyramid-justified: only the real scoped immutable replacement and release path can prove boot, connector, peer, and final-release behavior without invoking a real deploy hook`):** Given an authorized merged head, when both in-place applies skip, the still-wildcard release passes, image coherence precedes one-host-at-a-time replacement, and post-replacement/final-release evidence is collected, then every holder and roster host has fresh valid evidence bound to exact run IDs.
- **TS9 (`integration`):** Given synthesized destroy-landed/create-failed and verification-failed fixtures in a hermetic Git environment, when the host-scoped recovery selector/rehearsal runs, then it chooses the last-known-good image/parent configuration and blocks PR 2a/older revert until wildcard restoration and a green release; fixtures are not claimed as live rollback evidence.
- **TS10 (`integration`):** Given the final diff, when affected-path suites and required CI run on the same head, then all selected checks pass; contention or unrun coverage is reported, never called green.

## Success Metrics

- Current planning head: targeted G1 reports 132 intentional declarations (131 on `origin/main` + 1 for this plan) and passes before push; no listener/product diff exists.
- Later guard: every ruled mutant is rejected for its intended reason; this proves detector sensitivity, not zero deployed defects or runtime socket state.
- Later ledger: exactly two existing rows change, with no new connection/store kind and no tmpfs inventory change.
- Closure (`AC10`/`AC15`): every post-replacement and listener-owned AC row has fresh live evidence bound to exact SHAs/run IDs; health rows alone, merge alone, and synthesized fixtures never satisfy closure, and `#14409`/`#14367` + deferred alert prose stay explicit.

## Dependencies & Prerequisites

- PR 1 #14307 and PR 2a #14349 are merged; comment `7847718706` is historical entry evidence, not a waiver for a later merge.
- Non-destructive replacement prerequisite Vehicles #1–#5 are merged on `main`: PR #14575 (`8fd0813cb2`), PR #14565 (`4e09dd722d`), PR #14592 (`4fba183cd3`), PR #14684 (`f791b0b2f9`), and PR #14743 (`7153092b48`, `v3.471.3`). PR #14397 is also merged on `main`, while `apps/web-platform/infra/tunnel.tf` remains untouched here.
- Live web-1 immutable replacement on still-wildcard config (`AC14`), exact-tuple AC2 proof, tested Art. 32 personal-data restore, CFO expense-ledger reconciliation, and an evidence-complete replacement handoff remain mandatory prerequisites before any listener edit.
- `#14409` tracks exact runtime bind/readiness hardening; `#14367` tracks compiled-CA-directory and peer-target trust boundaries. Both qualifications remain visible.
- Fresh operator scope approval, mandatory CLO compliance re-review on the later listener PR diff, and verbatim per-command production authorization are required after all technical prerequisites are met.

## Risk Analysis & Mitigation

1. **Wildcard residual remains during HOLD:** the listener stays exposed on the private network until authorized replacement. Mitigation: keep #14081 open, preserve existing firewall/TLS controls, and do not claim remediation.
2. **Destroy-before-create interruption:** replacement can strand a host. Mitigation: fresh stock, surviving connector proof, coherent image, one-host ordering, and rehearsed host-scoped recovery.
3. **Web-1 replacement barriers:** existing automation refuses the LUKS/attachment/boot path. Mitigation: separate compliant #6964 design before any listener edit.
4. **Trigger/release race:** skip markers do not order the independent release workflow. Mitigation: verify both skips and explicitly sequence release/replace/final-release runs.
5. **Lockstep drift:** unit, mirror, and digest can diverge. Mitigation: independent semantic, parity, and digest checks with process-level mutants.
6. **False runtime assurance:** argv, `is-active`, and port readiness do not prove exact bind or application health. Mitigation: retain #14409 and require final `verify-peer-deploy` plus fresh peer evidence.
7. **Ledger overcorrection:** residual removal can erase accepted risks or overclaim KEX. Mitigation: two-existing-row edit, classification preservation, directional evidence wording, and mutation lint.
8. **Stale deferred records:** alert prose and excluded historical files can remain misleading. Mitigation: name the alert deferral in PR/closure; do not claim a complete records sweep or public security posture.
9. **Evidence staleness/lookback:** post-apply rows can contain pre-apply sessions. Mitigation: exact run/SHA binding, valid lookback windows or session correlation, holder-specific union rather than summed counts.
10. **Authorization scope creep:** planning approval can be misread as production approval. Mitigation: explicit HOLD in plan/tasks/PR and separate per-command authorization for every later replace/dispatch.

## Open Code-Review Overlap

The earlier #14366/#12784 overlaps concerned `betterstack-logs-alerts.tf`, which is now excluded. Earlier collision preflight named #8626, #13557, #14284, and #14360 for shared filenames only; actual edit comparison remains owed before any later merge. No overlap check authorizes implementation.

## References & Research

### Internal References

- Target: #14081; entry comment `7847718706`; runtime follow-up #14409; trust-boundary follow-up #14367.
- Approved source plan: `knowledge-base/project/plans/archive/20261217-122412-2026-12-17-feat-14081-webhook-peer-tls-plan.md` §Stage 3.
- Current rulings: `knowledge-base/project/specs/feat-one-shot-14081-webhook-loopback-pr2b/decision-challenges.md`, especially CTO Re-scope Items 1–8.
- Architecture: ADR-346 and canonical LikeC4 files; ADR-154/#6964 replacement barriers remain independent.

### External References

- [adnanh/webhook 2.8.2 parameters](https://github.com/adnanh/webhook/blob/2.8.2/docs/Webhook-Parameters.md) and [source](https://github.com/adnanh/webhook/blob/2.8.2/webhook.go) — defaults and listener construction; alternate socket activation remains a runtime qualification.
- [Webhook reverse-proxy guidance](https://github.com/adnanh/webhook/blob/2.8.2/README.md#running-behind-a-reverse-proxy) — `ip-whitelist` sees the proxy address and is not a substitute for binding/HMAC.
- [systemd.service ExecStart](https://www.freedesktop.org/software/systemd/man/latest/systemd.service.html#ExecStart=) and [Type=](https://www.freedesktop.org/software/systemd/man/latest/systemd.service.html#Type=) — argv and service-state semantics.
- [stunnel manual](https://www.stunnel.org/manual.html) and [HOWTO](https://www.stunnel.org/howto.html#server-mode-add-tls-to-a-plaintext-service) — explicit `accept` and loopback `connect` pattern.
- [Terraform 1.10 saved-plan apply](https://developer.hashicorp.com/terraform/cli/v1.10.x/commands/apply#saved-plan-mode) and [provisioners](https://developer.hashicorp.com/terraform/language/v1.10.x/resources/provisioners/syntax#provisioners-are-a-last-resort) — saved plans do not prove arbitrary provisioner side effects.

### Related Work

- PR 1 #14307 (`7d800c525e`) — terminator staging and fresh-host activation.
- PR 2a #14349 (`df242a4cd5`) — peer client TLS cutover and N-host alert.
- PR #14414 (`feat-one-shot-14081-web1-immutable-replacement`) — controlling immutable web-1 replacement prerequisite plan (`AC14`, `AC15`, CTO follow-up Item 9).
- Merged non-destructive prerequisite Vehicles #1–#5 on `main`: PR #14575 (`8fd0813cb2`, Vehicle #1), PR #14565 (`4e09dd722d`, Vehicle #3), PR #14592 (`4fba183cd3`, Vehicle #4), PR #14684 (`f791b0b2f9`, Vehicle #5), and PR #14743 (`7153092b48`, `v3.471.3`, Vehicle #2).
- Runs `49059146124`, `50116132731`, and `50339713894` — reverse terminator, forward terminator, and authenticated application evidence respectively; none is direct forward-KEX measurement.
