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

**Deepened on:** 2026-12-18; re-scope finalized in the resumed 2026-12-19 session
**Sections enhanced:** 15
**Research agents used:** 26 deepen-plan research/review/design seats (agent-native, DDD, DHH/style, institutional learnings, performance, test design, legacy modification, observability, user impact, platform, Terraform, architecture, ledger migration/data integrity, simplicity, security, deployment verification, pattern recognition, code quality/conventions, framework docs, repository research, infrastructure security, git history, and best practices), the initial domain-review panel, and two CTO re-scope rulings.

### Key Improvements

1. Replaced the unapproved 31-file in-place package with **zero listener/product edits now** and a maximum **11-file listener/records diff later**, after separate prerequisites and fresh operator authorization.
2. Ruled out the in-place deviation, merged prep PR, new manifest collector, new canary/dependency, and workflow automation. Immutable host replacement is the only compliant later delivery path.
3. Resolved the second-apply, release-ordering, prep-trigger, and dark-launch contradictions; deferred the alert-file edit rather than creating a second production apply.
4. Selected `Ref #14081` with delayed closure and recorded that the operator declined an entry-risk waiver.
5. Corrected ledger evidence direction/KEX wording and the tmpfs premise; added the genuine discoverability declaration's 122→123 metadata update to this planning diff.

### New Considerations Discovered

- `apply-web-platform-infra.yml` and `apply-deploy-pipeline-fix.yml` are independent production paths; the shared mutex serializes but does not authorize or order them.
- A new deploy-gating canary must ship non-blocking and pass on a real deploy before it may gate; it cannot be validated by the same apply it gates.
- The existing web-1 replacement path has #6964/LUKS/attachment/boot barriers. A separate compliant replacement design is a prerequisite, not part of the 11-file listener diff.
- The alert `incident_cause` correction is deferred. Closure must not claim every Stage 3 prose record was updated.
- Both deterministic scan copies returned `refuse` with 70 existing-scope finding rows and one high-load unscannable file. No clean SAST claim is made.

# Narrow webhook.service to loopback after the peer TLS cutover

## Overview

**Current status: HOLD FOR RE-SCOPE.** This planning diff records the operator dispositions and CTO rulings; it does not authorize listener implementation, a prep-PR merge, production apply/replace, release dispatch, or issue closure. The only current test-metadata edit is the discoverability baseline required by this plan's genuine credential declaration.

If implementation is later authorized, PR 2b narrows the existing webhook backend to `127.0.0.1:9000` after PR 2a's verified HTTPS `:9443` peer cutover. The later listener/records diff is capped at 11 files and must use immutable host replacement, not the withdrawn in-place delivery deviation.

Closure uses `Ref #14081`; #14081 stays open until every required post-replacement acceptance criterion has fresh green live evidence. Exact runtime socket/private-interface proof remains qualified by #14409, the compiled-CA/roster-target boundary by #14367, and the deferred alert prose is explicitly incomplete.

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Research Insights

### Premise Validation

- #14081 is OPEN. PR 1 #14307 merged as `7d800c525ebeb2eac4050f736cc0205080cc2ed9`; PR 2a #14349 merged as `df242a4cd5544e2d27b14c208f89f94ea063a80e` at 2026-12-18T16:31:44Z. Branch base was `1921819ef80589a824c93931f58918fe2ce57fbf`; initialization commit `5a90d1b53c7f788c480e9003182261d471701177` is the last pushed SHA.
- Entry evidence is MEMBER comment `7847718706` on #14081 plus holder-specific evidence for web-2 and bastion. The comment records apply runs `50338978136`/`50338978119`, release run `50339713894`, accepted `via=https:9443`, and healthy rows. Independent Better Stack readback found 34 post-merge web-1 rows containing bastion `10.0.1.70` in `peer_sessions`, first 2026-12-18 16:43:51 UTC and last 21:14:37 UTC.
- **No entry-risk waiver:** PR 2a's required 60-minute pre-merge health window was missed (14:47Z read, 16:31Z merge, 17:06Z post-merge read), and runs `50318735807` and `50355628968` are red. Any later implementation requires green required checks and a fresh bounded holder-specific health/check read.
- Both unit copies still contain `-ip 0.0.0.0`; current clients already use HTTPS `:9443`. Preserve `soleur-wait-ready port 9000 webhook_bound || exit 1`, `DENIED_PORTS = (9000, 9443)`, the existing TLS client transport, and `disclosed_as: "not-publicly-claimed"`.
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

1. **Now:** land only the planning artifacts and the 122→123 discoverability metadata update after targeted G1 passes on the exact head. Keep PR #14408 draft.
2. **Before any listener edit:** obtain fresh green entry evidence, a separate compliant web-1 immutable-replacement design resolving the #6964 barriers, scoped web-2/web-1 replacement plans with attachments/stock/connector safety/tested rollback, a released coherent image for the exact apply SHA, trigger containment, fresh operator scope approval, and explicit per-command production authorization.
3. **Later listener/records diff:** maximum 11 files listed below; no prep PR and no alert/workflow/server/manifest edits.
4. **Later delivery:** merge with both in-place apply skip markers on their own merge-commit lines; run and verify a normal release to the still-wildcard hosts; prove image coherence; replace one host at a time (web-2 first only while another live connector holder is proven, web-1 last through the new compliant path); verify boot/peer evidence; run a final normal release and fresh holder-specific readback.
5. **Closure:** keep `Ref #14081` and close only after the per-AC live-evidence matrix is green. Missing, unrun, or red evidence keeps the issue open and requires action-required handling.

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
- Edit `plugins/soleur/test/preflight-discoverability-test.test.ts` only for the CTO-ruled 122→123 baseline and PLACEMENT/TRUTH/NO-SUBSTITUTE comment. No plugin component, manifest, version, README count, or skill description changes.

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

#### Phase 0 — Current Re-scope and Planning Gate

- Record the operator's no-waiver, hold-for-re-scope, and `Ref #14081` decisions and the CTO's immutable-replacement ruling.
- Land the discoverability baseline/comment with this plan and run targeted G1 on the exact head before pushing.
- Do not start listener implementation or create the withdrawn collector/canary/workflow files.

#### Phase 1 — Prerequisites Before Any Later Listener Edit

- Obtain green required checks and a fresh bounded health/check read for every current connector holder.
- Produce a separate compliant web-1 replacement design resolving #6964, LUKS/attachment, apex-DNS, pinned-provisioner, and unopened-mapper boot barriers; scope web-2 and web-1 plans with dependent attachments, fresh target-type/location stock, connector safety, and named tested rollback.
- Require a released immutable image passing `apps/web-platform/infra/scripts/host-image-coherence-preflight.sh` for the exact apply SHA.
- Prove trigger containment and obtain fresh operator scope approval plus explicit authorization for each production command. These prerequisites are not satisfied by this planning diff.

#### Phase 2 — Later RED Guards

- Add the independent semantic bind checker to `firewall-9000-deny.test.sh`, with a header separating HCL-firewall ownership from systemd/YAML bind ownership. Keep parity in `web-host-provisioner-parity.test.sh` and digest lockstep in `infra-config-install.test.sh` independent.
- Add positive controls and wildcard/omitted-`-ip` mutants on each copy, plus harness/final-exit mutants. Execute the actual top-level script process, require nonzero for every negative/vacuity/conservation case and zero for compliant controls, and ensure no pipeline masks status. Re-derive `FLOOR` from the final battery.
- Record expected RED against the current wildcard copies before editing them. Do not claim a reproduced current-head final-exit bug; the existing final status test is preserved and strengthened by process-level mutation proof.

#### Phase 3 — Later Listener and Minimal Records

- Change both unit copies to `-ip 127.0.0.1`, preserve readiness and unrelated directives, then recompute `SERVICE_SHA256` from the final standalone unit.
- Update only the named verify-script/debugging/Better Stack runbook prose while preserving mechanically read anchors and success output.
- Edit only the two existing ledger rows required by Stage 3; append the ADR-346 cutover record; update `model.c4` and regenerate `model.likec4.json`.
- Leave the alert file and its stale `incident_cause` unchanged. Record that deferral in the PR and closure matrix.

#### Phase 4 — Later Immutable Delivery and Closure

- Use the exact order in Proposed Solution item 4. Skip markers suppress only the two in-place push applies; they do not order the independent release workflow, so run sequencing must be explicit.
- Require separate explicit authorization for every real replace/dispatch. No rerun, manual apply, bounded re-push, concurrent host replacement, or second attempt is covered by the same authorization.
- Bind closure evidence to the exact merge SHA and apply/replace/release run IDs. Health rows have a trailing lookback: require session-level correlation or a valid window whose entire lookback postdates the applicable restart; never sum overlapping `peer_sessions` counts.

## Infrastructure (IaC)

- Later delivery must use cloud-init/Terraform immutable re-provisioning in the existing R2-backed root. The withdrawn option-C in-place deviation is not implementation authority.
- The 11-file listener/records diff adds no Terraform resource, provider, variable, secret, firewall rule, alert, workflow target, or workflow automation. Any compliant web-1 replacement-path engineering is a separate prerequisite plan/PR and is not authorized here.
- On the later listener merge commit, put `[skip-web-platform-apply]` and `[skip-deploy-fix-apply]` each on its own line. Verify both in-place applies skip; explicitly sequence the independent normal release afterward.
- Consume the released coherent digest before any destroy. Replace one host at a time; web-2 first only while the connector guard proves another live holder, then web-1 last through the separate compliant #6964 path.
- Existing replace destroys before create. Fresh target-type/location stock, dependent attachments, connector identity/safety, and named rollback are mandatory. Every real replace/dispatch needs separate explicit per-command authorization.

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
5. **Immutable web-1 path — unverified and currently blocking.** Existing replacement refuses the documented web-1 barriers; no compliant rehearsed path exists in this plan yet.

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
| Discoverability 122→123 metadata | G1 corpus measurement and CTO follow-up ruling | inferred — justification: the new genuine credential declaration otherwise leaves the planning head red |
| Session-error learning file | `wg-every-session-error-must-produce-either` | inferred — justification: durable record of failed children, invocation errors, and scan refusal |

### Split Assessment

- **Current planning diff:** 2 subsystem roots (`knowledge-base`, `plugins/soleur`), 6 files, 639 insertions and 1 deletion in the staged planning diff.
- **Later listener/records diff:** 4 subsystem roots (`apps/web-platform`, `plugins/soleur`, `scripts`, `knowledge-base`), maximum 11 files, approximately 400 lines including the generated C4 mirror; re-measure on the final head.
- **Recommendation:** push only the current planning diff after targeted G1 passes on the exact head. Do not create a merged prep PR. Keep any later listener/records change in one PR with both in-place apply skip markers; separate immutable-replacement prerequisite engineering requires its own plan, scope, and authorization. No second production apply is authorized.

## Acceptance Criteria

### Current Planning Gate

- [ ] **AC0 — Planning-head integrity:** `BASELINE_DECLARED_PROBES = 123` has the required 122→123 PLACEMENT/TRUTH/NO-SUBSTITUTE comment; targeted G1 passes on the exact pushed head; the PR body uses `Ref #14081` and includes `## Changelog`; no listener/product file or production dispatch is included.

### Later Functional Requirements — Not Authorized

- [ ] **AC1 — Fresh entry gate:** required checks and a fresh bounded health/check read are green for every current connector holder; the holder set and holder-specific evidence are re-read at merge time. No entry-risk waiver is claimed.
- [ ] **AC2 — Loopback lockstep:** both unit copies contain exactly one usable `ExecStart` with `-port 9000 -ip 127.0.0.1`; `soleur-wait-ready port 9000 webhook_bound || exit 1` is byte-identical and no banned service literal is introduced.
- [ ] **AC3 — Delivery digest:** `SERVICE_SHA256` equals the final standalone unit digest and `infra-config-install.test.sh` passes without a hardcoded test-digest edit.
- [ ] **AC4 — Guard proof:** `DENIED_PORTS = (9000, 9443)` is unchanged; compliant controls exit zero; wildcard and omitted `-ip` on each copy and every harness/final-exit mutant exit nonzero for the intended reason; vacuity/conservation cannot pass empty; `FLOOR` equals the measured final battery.
- [ ] **AC5 — Minimal record integrity:** alert SQL/file and `webhook-tls.test.sh` remain unchanged; named runbook heading/traffic/530 anchors and verify-script success output remain intact; the PR and closure matrix explicitly state that alert `incident_cause` prose is deferred.
- [ ] **AC6 — Honest minimal ledger:** exactly the two existing Stage 3 rows change and no connection/store row is added; existing PQC classifications and `not-publicly-claimed` remain; custody, impersonation, revocation, telemetry, #14367, and #14409 disclosures remain; run directions and unmeasured forward KEX are stated honestly; tmpfs store absence and residual prose are preserved. Re-measure the baseline count on the implementation head.
- [ ] **AC7 — Architecture records:** ADR-346 and `model.c4` reflect the accepted state without recording the withdrawn deviation; `model.likec4.json` is generator-fresh and all C4 checks pass.
- [ ] **AC8 — Immutable delivery prerequisites and order:** a separate compliant web-1/#6964 path and scoped web-2/web-1 plans exist with attachments, fresh stock, connector safety, and tested rollback; both in-place applies skip on the merge commit; the normal release to still-wildcard hosts passes `verify-peer-deploy`; the exact-SHA released image passes coherence before destroy; web-2 then web-1 replace one at a time with explicit per-command authorization; post-replacement boot/peer evidence and a final normal release are green.
- [ ] **AC9 — Host-scoped rollback:** destroy-landed/create-failed and create-succeeded/verification-failed recovery cases are rehearsed with the last-known-good released image and parent Terraform configuration; no whole-PR revert is used; wildcard restoration on every affected host and a green post-restoration release precede any PR 2a/older revert.
- [ ] **AC10 — Qualified delayed closure:** a per-AC matrix binds fresh evidence to exact merge SHA and apply/replace/release run IDs, including post-replacement boot/peer evidence, final release, every merge-time holder's `via=https:9443`/`peer_sessions`, and valid post-restart health rows for every roster host. Lookback windows postdate the applicable restart or sessions are correlated; overlapping counts are never summed. #14409, #14367, and the alert deferral remain explicit; no residual-removed-live claim is made without runtime evidence. Close `Ref #14081` only when every required row is green.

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

**Status:** re-scope ruled; implementation HOLD.
**Assessment:** immutable replacement is the only compliant later path. Expanded Items 1 and 4–6 are withdrawn as implementation authority, Item 2's two-new-row requirement is rejected, and Item 3 is corrected to preserve the already-absent tmpfs store entry. The later listener/records maximum is 11 files; the current planning metadata baseline is separate.

### Operations (COO + Terraform Architect)

**Status:** HOLD pending separate immutable-path prerequisites.
**Assessment:** no collector/canary/workflow automation is authorized. Existing scoped-plan, image-coherence, stock, connector, boot-trail, release, and Better Stack evidence must be bound to exact SHAs/run IDs. The web-1 replacement barriers and destroy-before-create risk require separate engineering and rehearsed recovery.

### Legal (CLO + GDPR Gate)

**Status:** conditional advisory pass for the reduced scope.
**Assessment:** no new processing purpose, recipient, sub-processor, transfer, payload field, artifact store, or retention change is proposed. Preserve honest residual wording and `not-publicly-claimed`; no legal-document edit or public claim is authorized.

### Product (CPO)

**Status:** HOLD FOR OPERATOR DISPOSITION OF THE REVISED SCOPE.
**Assessment:** the operator declined an entry-risk waiver and the expanded package, and selected `Ref #14081` with delayed closure. The revised minimal scope still requires fresh green entry evidence, separate immutable-path prerequisites, and explicit later production authorization. No UI file or user-facing flow changes.

### Plan Review Panel

**Status:** deepen-plan and CTO re-scope complete; no implementation review claimed.
**Mechanical findings applied:** second-apply/alert deferral, prep-PR withdrawal, immutable-only delivery, explicit release sequencing, dark-launch compliance, minimal 11-file later scope, two-existing-row ledger correction, tmpfs correction, process-exit mutation contract, and 122→123 planning metadata.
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

- Current planning head: targeted G1 reports 123 intentional declarations and passes before push; no listener/product diff exists.
- Later guard: every ruled mutant is rejected for its intended reason; this proves detector sensitivity, not zero deployed defects or runtime socket state.
- Later ledger: exactly two existing rows change, with no new connection/store kind and no tmpfs inventory change.
- Closure: every AC row has fresh live evidence bound to exact SHAs/run IDs; health rows alone, merge alone, and synthesized fixtures never satisfy closure.

## Dependencies & Prerequisites

- PR 1 #14307 and PR 2a #14349 are merged; comment `7847718706` is historical entry evidence, not a waiver for a later merge.
- #14409 tracks exact runtime bind/readiness hardening; #14367 tracks compiled-CA-directory and peer-target trust boundaries. Both qualifications remain visible.
- A separate compliant web-1 immutable-replacement design resolving #6964 and its LUKS/attachment/boot barriers is a prerequisite and is not authorized by this plan.
- Fresh operator scope approval and explicit per-command production authorization are required after all technical prerequisites are met.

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
- Runs `49059146124`, `50116132731`, and `50339713894` — reverse terminator, forward terminator, and authenticated application evidence respectively; none is direct forward-KEX measurement.
