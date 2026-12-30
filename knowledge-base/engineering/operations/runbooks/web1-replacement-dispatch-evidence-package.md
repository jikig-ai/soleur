---
title: "Pre-Production Compliant Dispatch & Evidence Package — Epic #14081 Web-1 Replacement"
date: 2026-12-27
owner: engineering
status: hold-pending-operator-approval
refs: [14081, 6964, 14409, 14367]
depends_on:
  - knowledge-base/operations/expenses.md
  - knowledge-base/finance/cost-model.md
  - knowledge-base/finance/memos/2026-12-27-web1-replacement-financial-approval.md
---

# Pre-Production Compliant Dispatch & Evidence Package — Epic #14081

> **Status: STRICT PRODUCTION & CLOUD MUTATION HOLD (`Ref #14081`).** This runbook is a **non-mutating pre-production preparation package** assembling the landed prerequisite inventory, live `2026-12-27` read-only baseline snapshot, RFC 8785 `soleur.command_manifest.v1` dispatch contract templates for the sanctioned manual-only workflows, and the remaining blocking gates before any live cloud or production mutation. Zero live `workflow_dispatch`, `terraform apply`, `terraform destroy`, `terraform replace`, disposable rehearsal, or host-key capture is executed or authorized by this document. Every live command requires fresh same-day evidence, same-day CLO compliance re-review of the exact assembled dispatch package, and separate verbatim per-command authorization (`hr-menu-option-ack-not-prod-write-auth`).

---

## 1. Completed Non-Destructive Prerequisites on `main`

All five non-destructive web-1 replacement prerequisite vehicles have landed on `main` (zero production mutations performed), alongside the PR `#14408` semantic-rebase correction (kept OPEN DRAFT under HOLD):

| Vehicle | PR / Merge SHA | Deliverable | Live Dispatch Posture |
|---|---|---|---|
| Vehicle #1 (`#14419`) | PR `#14575` (`8fd0813cb2`) | Worktree root resolver, physical direct-child containment, and adversarial matrix (`ADR-353`) | Complete (tooling on `main`) |
| Vehicle #3 (`web1-freeze-admission-prerequisite`) | PR `#14565` (`4e09dd722d`) | Fail-closed quiet-window freeze/admission gates, lease holder read, and entry-route registration | Complete (app code on `main`) |
| Vehicle #4 (management failover) | PR `#14592` (`4fba183cd3`) | RFC 8785 `scripts/lib/command-manifest.py`, `tests/scripts/lib/web1-mgmt-failover-gate.sh`, `.github/workflows/web1-mgmt-failover.yml` | **HOLD** — `workflow_dispatch` only |
| Vehicle #5 (host-key automation & containment) | PR `#14684` (`f791b0b2f9`) | `tests/scripts/lib/web1-hostkey-gate.sh`, `.github/workflows/web1-hostkey-capture.yml` (`preview` + read-only `verify`) | **HOLD** — `workflow_dispatch` only |
| Vehicle #2 (quiescence & replacement/recovery/observability gates) | PR `#14743` (`7153092b48`, `v3.471.3`) | `.github/workflows/web1-host-quiesce.yml`, `tests/scripts/lib/web1-quiesce-gate.sh`, opt-in `web1_*` Q/F/R/recovery/stock/LB gates | **HOLD** — `workflow_dispatch` only |
| Vehicle #6 (PR 2b listener narrowing plan) | PR `#14408` (OPEN DRAFT, HOLD) | 2026-12-27 semantic-rebase planning correction for post-replacement two-stage immutable loopback delivery + AC15 runtime verification | **HOLD** — post-replacement only (`AC14`) |

---

## 2. Live Read-Only Pre-Dispatch Telemetry Snapshot (2026-12-27)

> **Freshness Warning:** Every read below is a point-in-time non-mutating baseline collected on `2026-12-27`. None of these reads authorizes a live dispatch; every prerequisite probe MUST be re-executed fresh on dispatch day inside the 24-hour manifest validity window.

| Read-Only Surface | Automated Probe Source | 2026-12-27 Measured Result | Readiness Classification |
|---|---|---|---|
| Hetzner fleet inventory | Read-only Hetzner `/v1/servers`, `/v1/volumes`, `/v1/primary_ips`, `/v1/placement_groups`, `/v1/images?type=snapshot` | 6 running servers (`web-1` `cx33`, `web-2` `cpx22`, `bastion` `cpx12`, `inngest` `cpx22`, `git-data` `cpx22`, `registry` `cpx22`), 5 attached volumes (120 GB total; `hcloud_volume.workspaces_luks` `delete_protection=true`), 6 assigned IPv4s, 0 snapshots, 1 placement group (`soleur-web-spread`, 1 member: `web-2`) | Baseline verified; `web-1` not yet in `soleur-web-spread` |
| Hetzner `hel1` server stock | Read-only Hetzner `/v1/server_types` `.locations[].available` | `cx33` unavailable (0/3 EU); `cx43` unavailable (0/3 EU); `cpx22` available (`EUR 16.49/mo net`); `cpx32` available (`EUR 29.99/mo net`) | Server size remains **UNDECIDED**; `available=true` is not a reservation |
| Cloudflare Tunnel connector census | Read-only `/cfd_tunnel/<id>/connections` vs `apps/web-platform/infra/tunnel-connector-holders.lock` | `2` live connectors matching `tunnel_connector_holders 2`; 4 active QUIC connections each; all at `client_version=2026.10.4` (`is_pending_reconnect=false`) | Green baseline; re-read fresh via `scripts/tunnel-connector-census.sh` on dispatch day |
| Better Stack webhook TLS health (30m + 16d archive) | `doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 30m --grep SOLEUR_WEBHOOK_TLS_HEALTH --limit 10` + ClickHouse archive union | Both `soleur-web-platform` (`tls13_ok=1`, `tls12_refused=1`, `self_sessions=4`, peer sessions observed from both `10.0.1.70` and `10.0.1.11`) and `soleur-web-2` (`fetch_rc=0`, `tls13_ok=1`, `tls12_refused=1`, `self_sessions=4`) emit healthy rows. **Root cause of `fetch_rc=93` (diagnosed 2026-12-27):** automated OS package maintenance on `2026-12-25` (`06:55:52Z` on `web-1`, `06:58:21Z` on `web-2`) restarted host daemons including `systemd-resolved` (`127.0.0.53:53` connection refused logged at `06:55:55Z`) simultaneously with `soleur-webhook-tls.service`. Because `_doppler_get` in `apps/web-platform/infra/soleur-webhook-tls.sh` has no retry and `RuntimeDirectoryPreserve=restart` kept the valid tmpfs keypair, `die 93` wrote `fetch.rc=93` and exited `0`, latching on both hosts (`318` rows on `web-2` until its `2026-12-26 09:30Z` rebuild reset `fetch_rc=0` using the same single `webhook-tls-web-read` Doppler token; `614+` rows on `web-1`). | **Gate G3 DISCHARGED (CTO Ruling 2026-12-27)** — live `:9443` TLS terminator and shared Doppler token verified healthy; fresh `web-1` boot clears `/run/soleur-webhook-tls/fetch.rc`; retry + `After=systemd-resolved.service` hardening tracked in `#14797` (post-HOLD) |
| Non-PII account count | Read-only `SELECT count(*), count(*) FILTER (WHERE deleted_at IS NULL), max(created_at) FROM auth.users` | `23` total, `23` active, latest `created_at` `2026-11-18T13:25:12Z` (`0` new accounts since 2026-12-09 / 2026-12-22) | `0` new accounts since the `2026-12-02` owner-typed classification (`0` arms-length accounts recorded then); fresh same-day owner-typed classification + D31 audit remain mandatory |
| Latest `main` release & apply runs | `gh run list` on `web-platform-release.yml` (`--event workflow_run`, the arm that deploys), `apply-web-platform-infra.yml`, `apply-deploy-pipeline-fix.yml` | Release `52068613962` (`success`, `d6436717f4`), infra apply `52068351369` (`success`, `d6436717f4`), deploy-fix `51955926202` (`success`, `003294080e`) | Green baseline; re-verify exact merge SHA & coherent image digest on dispatch day |
| Financial baseline | `knowledge-base/finance/memos/2026-12-27-web1-replacement-financial-approval.md` | Reconciled Fixed COGS `$414.59/mo`, R&D `>=$1,039.71/mo`, All-in Floor `>=$1,454.30/mo`; 72h worst-case `cpx32` rehearsal `EUR 3.65` net (`EUR 4.39` incl. 20% VAT) `<= EUR 10.00` NTE | CFO `APPROVED WITH CONDITIONS` (`2026-12-27`, `$0.00` variance); CLO `PASS`; `$0.00` spend authorized until verbatim pre-create approval |

---

## 3. Sanctioned Manual-Only Workflow Dispatch Contracts (AP-024 — Synthesized Templates, All HOLD)

All four landed manual-only workflows enforce **AP-024 credential/step separation**:

1. **Stage 1 (`mode=preview`):** Zero `environment:`, zero `secrets.*`, per-run concurrency group. Validates `soleur.command_manifest.v1` via RFC 8785 (JCS) (`scripts/lib/command-manifest.py`) and prints the exact 64-hex `command_manifest_sha256` and `VERDICT=PASS|HOLD`.
2. **Stage 2 (`mode=verify` or `mode=actuate`):** Requires `refs/heads/main`, `run_attempt == 1`, `environment: web-platform-infra-apply`, and the exact verbatim `confirm_manifest_sha256` from Stage 1's `preview` run. Every dispatch requires separate verbatim authorization and same-turn terminal watch.

### 3.1 Vehicle #4 — `.github/workflows/web1-mgmt-failover.yml`

- **Phases:** `MGMT_SSH`, `MGMT_DEPLOY`, `MGMT_FALLBACK` (run one phase per manifest; `MGMT_FALLBACK` additionally binds `eligibility_json` to `evidence_bundle.bundle_sha256`).
- **Command kind:** `terraform_saved_plan_apply`.
- **Canonical targets / inputs:** `cloudflare_zero_trust_tunnel_cloudflared_config.web` for `MGMT_SSH` (`ssh://10.0.1.70:22`) and `MGMT_DEPLOY` (`https://10.0.1.11:9443`, `ca_pool: /etc/soleur/webhook-tls-ca.pem`, `no_tls_verify: false`); `cloudflare_record.app` (`route="fallback"`, `proxied=true`, `record_type="A"`, `target_host="web-2"`, `target_ipv4=<web-2 IPv4>`) for `MGMT_FALLBACK` (note: `cloudflare_load_balancer_pool.web_1[0]` belongs exclusively to `.github/workflows/cf-lb-overlay.yml` phases `Q3`/`LB_REPOINT`/`RESTORE`, never `web1-mgmt-failover.yml`).
- **Dispatch shape (HOLD — synthesized placeholder inputs; never run with placeholders):**

```text
Workflow: .github/workflows/web1-mgmt-failover.yml
Inputs (Stage 1 preview):
  phase: MGMT_SSH | MGMT_DEPLOY | MGMT_FALLBACK
  mode: preview
  manifest_json: <RFC 8785 soleur.command_manifest.v1 JSON graded locally via scripts/lib/command-manifest.py>
  eligibility_json: <required for MGMT_FALLBACK only; SHA-256 bound to evidence_bundle.bundle_sha256>
  reason: "Ref #14081 pre-Q management failover preview (<phase>)"

Inputs (Stage 2 actuate — Tier-B gated, separate verbatim approval required):
  phase: <same phase>
  mode: actuate
  manifest_json: <exact byte-identical manifest JSON from Stage 1>
  confirm_manifest_sha256: <exact 64-hex digest emitted by Stage 1 preview>
  eligibility_json: <exact byte-identical eligibility JSON for MGMT_FALLBACK>
  reason: "Ref #14081 pre-Q management failover actuate (<phase>)"
```

### 3.2 Vehicle #5 — `.github/workflows/web1-hostkey-capture.yml`

- **Phases:** `HOSTKEY_PREP` (pre-Q containment check) and `HOSTKEY_CAPTURE` (post-R/pre-serve non-dial off-host ECDSA-P256 fingerprint, `ADMIN_IPS` comparison, reviewed pin-PR single-file containment on `apps/web-platform/infra/web-1-ssh-host-key.pub`, fresh freeze revalidation, 28-web-1/10-web-2 parity, and 5-axis web-2 anti-substitution).
- **Command kind:** `hostkey_verify` (`--expected-kind hostkey_verify`).
- **Modes:** `preview` (credential-free offline grade) and `verify` (reviewer-gated read-only GitHub API verification; zero Terraform, zero SSH dial/TOFU, zero write credentials).
- **Dispatch shape (HOLD — synthesized placeholder inputs):**

```text
Workflow: .github/workflows/web1-hostkey-capture.yml
Inputs (Stage 1 preview / Stage 2 verify):
  phase: HOSTKEY_PREP | HOSTKEY_CAPTURE
  mode: preview | verify
  manifest_json: <RFC 8785 soleur.command_manifest.v1 JSON with command.kind="hostkey_verify">
  confirm_manifest_sha256: <empty on preview; exact 64-hex digest from Stage 1 on verify>
  attestation_json: <required for HOSTKEY_CAPTURE: read-only soleur.identity_attestation.v1 JSON>
  evidence_json: <host-key chronology, containment, and 28/10 parity evidence JSON>
  web2_identity_json: <required for HOSTKEY_CAPTURE: web-2 anti-substitution reference JSON>
  reason: "Ref #14081 host-key containment verification (<phase>)"
```

### 3.3 Vehicle #2 — `.github/workflows/web1-host-quiesce.yml`

- **Phase:** `Q4` (`command.kind="host_quiesce"`, `--expected-kind host_quiesce`).
- **Modes:** `preview` (credential-free offline grade of Q1–Q4 quiescence, `B1`–`B5` boundaries, exact inventory, write-sink census, DSAR continuity, and Phase 2.2 observability) and `verify` (reviewer-gated read-only GitHub API freeze-containment verification with `per_page=100` unfiltered release/apply checks and strict `total_count` truncation checks; zero Terraform, zero SSH, zero write credentials).
- **Live guest-shutdown actuation:** Remains **HOLD** — `web1-host-quiesce.yml` is strictly read-only verification in Vehicle #2.
- **Dispatch shape (HOLD — synthesized placeholder inputs):**

```text
Workflow: .github/workflows/web1-host-quiesce.yml
Inputs (Stage 1 preview / Stage 2 verify):
  mode: preview | verify
  manifest_json: <RFC 8785 soleur.command_manifest.v1 JSON with phase="Q4", command.kind="host_quiesce">
  confirm_manifest_sha256: <empty on preview; exact 64-hex digest from Stage 1 on verify>
  b2_evidence_json: <B2 boundary evidence JSON bound to command.inputs.b2_bundle_sha256>
  quiesce_evidence_json: <Q1-Q4 quiescence, inventory, write-sink, DSAR, and Phase 2.2 observability JSON>
  reason: "Ref #14081 Q4 quiescence and freeze-containment verification"
```

### 3.4 Gate G4 PR-2 — `.github/workflows/web1-host-replace.yml`

- **Phases:** `F`, `R`, `IDENTITY_ATTEST`, `VERIFY`, `APEX_UPDATE`, `DEPLOY_FAILBACK`, `FINAL_RELEASE`, `POST_RELEASE_VERIFY`, `UNPAUSE` (`LISTENER_HANDOFF` stays explicitly fail-closed until post-replacement Gate G7 / PR `#14408`).
- **Gate modes:** `standard` (runs `web1_replace_gate_phase_f` for `F`, `web1_replace_gate_phase_r` for `R`, and strict attestation/plan/evidence verification for post-create phases), `absent_create_recovery` (Phase `R` only, runs `web1_birth_gate_recovery_absent_create`), and `recovery_classify` (runs `web1_recovery_classify`).
- **Modes:** `preview` (credential-free offline grade; zero `environment:`, zero `secrets.*`) and `verify` (reviewer-gated `environment: web-platform-infra-apply` with strictly read-only `contents/pull-requests/actions: read`, zero `secrets.*`, zero Terraform, zero SSH/TOFU, G8 arm-named `per_page=100` release/apply freeze-containment checks via `web1_quiesce_verify_live_freeze_containment`, phase re-gate, and `if: always()` scratch shredding).
- **Live actuation & live `HCLOUD_TOKEN` stock preflight:** Remain **HOLD** — `web1-host-replace.yml` in Gate G4 PR-2 is strictly read-only verification. Live Tier-B actuation requires a separate authorized vehicle after Gate G1 Layer 2, Gate G2, Gate G5, and Gate G6 are discharged (Gate G3 discharged via PR `#14798`).
- **Dispatch shape (HOLD — synthesized placeholder inputs):**

```text
Workflow: .github/workflows/web1-host-replace.yml
Inputs (Stage 1 preview / Stage 2 verify):
  phase: F | R | IDENTITY_ATTEST | VERIFY | APEX_UPDATE | DEPLOY_FAILBACK | FINAL_RELEASE | POST_RELEASE_VERIFY | UNPAUSE
  gate_mode: standard | absent_create_recovery | recovery_classify
  mode: preview | verify
  manifest_json: <RFC 8785 soleur.command_manifest.v1 JSON targeting .github/workflows/web1-host-replace.yml>
  confirm_manifest_sha256: <empty on preview; exact 64-hex digest from Stage 1 on verify>
  plan_json: <required for F/R/APEX_UPDATE/DEPLOY_FAILBACK in standard/absent_create_recovery; SHA-256 bound to saved_plan_sha256>
  evidence_json: <phase evidence JSON bound to evidence_bundle.bundle_sha256; carries freeze_started_at>
  attestation_json: <required for post_create phases; read-only soleur.identity_attestation.v1 JSON>
  gate_input_json: <q4_exit for F, f_unassigned for R, recovery_evidence for absent_create_recovery, or recovery_input for recovery_classify>
  reason: "Ref #14081 replacement gate verification (<phase>/<gate_mode>)"
```

### 3.5 Gate G1 Layer 2 — `.github/workflows/web1-luks-rehearsal.yml` (`infra/web1-luks-rehearsal/`)

- **Scope & Isolation:** Standalone disposable Hetzner LUKS2 rehearsal Terraform root at `infra/web1-luks-rehearsal/` (disjoint R2 state key `web1-luks-rehearsal/terraform.tfstate`, `.pr-plan-skip`, lockfile-pinned `hetznercloud/hcloud` `1.63.0` matching production verbatim). Zero `apps/web-platform/infra/**` or `apply-web-platform-infra.yml` edits, zero production private network (`10.0.1.0/24`), zero `doppler_config` under `soleur/prd`, zero SSH, and zero references to `hcloud_volume.workspaces_luks`.
- **Financial & Wall-Clock Guardrails:** Enforces the CFO-approved (`2026-12-27`) `EUR 10.00` NTE VAT-inclusive cap and `72h` hard ceiling (`cpx22` or `cpx32` in `hel1` only) in Terraform `validation`/`check`/`lifecycle.precondition` blocks and workflow input validation. Merging the harness authorizes `$0.00` spend and zero live dispatches.
- **Modes (AP-024):**
  - `mode=preview`: zero `environment:`, zero `secrets.*`; grades inputs, NTE ceiling, `main.test.sh`, `terraform fmt -check`, `terraform validate`, and `terraform test` (`VERDICT=PASS|HOLD`).
  - `mode=rehearse`: reviewer-gated `environment: web-platform-infra-apply`, `refs/heads/main`, `run_attempt == 1`, `confirm == "REHEARSE-WEB1-LUKS"`, fail-closed `scripts/web1-luks-rehearsal-plan-shape.sh` on all three saved JSON plans (`seed`, `detach`, `adopt`), off-box Better Stack ClickHouse verification of all five Layer 2 invariants (no automount, `crypto_LUKS` preserved, byte-identical LUKS2 UUID & header SHA-256, `<300s` attach, primary-mapper sentinel readback), redacted artifact upload, and `if: always()` `teardown` + read-only Hetzner zero-orphan readback.
  - `mode=teardown_only`: recovery destroy + read-only Hetzner zero-orphan readback.
- **Supplemental Research Boundary & Pre-F Parity:** Different-ID disposable evidence is supplemental provider research ONLY (nonreusable for exact-tuple production AC2) and must be paired with the offline pre-F read-only volume metadata parity grader (`tests/scripts/lib/web1-luks-rehearsal-gate.sh` `web1_luks_rehearsal_grade_pref_volume_parity`).
- **Dispatch shape (HOLD — requires separate verbatim per-command operator authorization):**

```text
Workflow: .github/workflows/web1-luks-rehearsal.yml
Inputs (Stage 1 preview — credential-free offline grade):
  mode: preview
  server_type: cpx22 | cpx32
  max_hours: "4"
  reason: "Ref #14081 Gate G1 Layer 2 disposable LUKS rehearsal preview"

Inputs (Stage 2 rehearse — CFO EUR 10.00 NTE / 72h cap; verbatim operator go required):
  mode: rehearse
  confirm: REHEARSE-WEB1-LUKS
  server_type: cpx22 | cpx32
  max_hours: "4"
  reason: "Ref #14081 Gate G1 Layer 2 disposable LUKS rehearsal"

Inputs (Recovery teardown_only):
  mode: teardown_only
  confirm: REHEARSE-WEB1-LUKS
  server_type: cpx22
  max_hours: "4"
  reason: "Ref #14081 Gate G1 Layer 2 disposable LUKS rehearsal teardown"
```

---

## 4. Remaining Blocking Gates Before Any Live Cloud or Production Mutation

Every item below remains **OPEN / HOLD** and MUST be resolved before requesting verbatim per-command authorization for any live mutation:

| # | Blocking Gate | Owner | Current Status | Discharge Requirement |
|---|---|---|---|---|
| G1 | **AC2 two-layer provider proof** (`hcloud_volume_attachment.workspaces_luks` `automount=false` wire + live server-side proof) | Engineering (CTO) + Operator (G5) | **PARTIAL — LAYER 1 VERIFIED / LAYER 2 HARNESS LANDED (EXECUTION HOLD)** | Per CTO Ruling 2026-12-27 Item 2 and 2026-12-28 Items 1–2, AC2 requires two mandatory non-production-mutating layers: **(1) Layer 1 COMPLETE:** deterministic lockfile-pinned `hetznercloud/hcloud` `v1.63.0` loopback `HCLOUD_ENDPOINT` wire-capture proof (`scripts/web1-ac2-hcloud-wire-proof.py`, pure-Python unit/mutation suite `tests/scripts/test-web1-ac2-wire-proof.sh`, and Terraform-equipped live capture suite `tests/scripts/live-web1-ac2-wire-proof.sh` in `infra-validation.yml`) confirming `automount=false` emits `{"server":<id>}` with `"automount"` omitted, negative mutant `automount=true` emits `{"server":<id>,"automount":true}`, and attachment destroy emits `POST /actions/detach` with zero volume deletes; **(2) Layer 2 HARNESS LANDED / EXECUTION HOLD (under G5):** non-mutating disposable Hetzner LUKS rehearsal Terraform root (`infra/web1-luks-rehearsal/`), manual-only AP-024 workflow (`.github/workflows/web1-luks-rehearsal.yml`), fail-closed plan-shape guard (`scripts/web1-luks-rehearsal-plan-shape.sh`), and pre-F read-only volume metadata parity verifier (`tests/scripts/lib/web1-luks-rehearsal-gate.sh`) landed at `$0.00` spend; live `mode=rehearse` dispatch under the CFO-approved (`EUR 10.00` NTE / 72h cap) remains strictly HOLD pending separate verbatim per-command operator authorization and Gate G6 same-day CLO review |
| G2 | **Tested GDPR Art. 32 personal-data restore** | Operations / Founder | **HOLD** | Mandatory tested restore evidence before live replacement (zero risk-acceptance waiver per 2026-12-22 operator ruling); pre-dispatch no-SSH four-arm procedure and offline fail-closed verifier defined in `knowledge-base/engineering/operations/runbooks/web1-g2-personal-data-restore-drill.md` and `tests/scripts/lib/web1-g2-restore-evidence-gate.sh` (execution remains HOLD pending verbatim operator authorization, verifier `VERDICT=PASS`, and Gate G6 same-day CLO review) |
| G3 | **`soleur-web-platform` `fetch_rc=93` investigation** | Engineering (CTO) | **DISCHARGED (2026-12-27)** | Root-caused via read-only ClickHouse + Doppler checks as a `2026-12-25` transient `systemd-resolved` restart latch on a verified-healthy `:9443` terminator using the valid shared `webhook-tls-web-read` token; CTO Ruling Item 1 discharged G3 (fresh `web-1` boot clears `/run/soleur-webhook-tls/fetch.rc`) and deferred `_doppler_get` retry + `After=systemd-resolved.service` hardening to `#14797` so `apply-web-platform-infra.yml` does not fire during HOLD |
| G4 | **Replacement gate verification workflow & live actuation** (`web1-host-replace.yml` + Q4/R live actuation) | Engineering (CTO) | **READ-ONLY VERIFICATION LANDED / LIVE ACTUATION HOLD** | Per CTO Ruling 2026-12-27 Item 3, PR-1 (`#14798`) landed AC2 Layer 1 wire proof + G3 discharge, and PR-2 landed manual-only AP-024 `.github/workflows/web1-host-replace.yml` (`preview` + read-only `verify`, zero `secrets.*`, read-only verification only) and remaining replacement-lifecycle manifest allowlists (`APEX_UPDATE`, `DEPLOY_FAILBACK`, `FINAL_RELEASE`, `UNPAUSE`; `LISTENER_HANDOFF` remains fail-closed). Live Tier-B actuation + live `HCLOUD_TOKEN` stock preflight remain HOLD until G1 Layer 2, G2, G5, and G6 are discharged |
| G5 | **Operator-reserved governance & money decisions** | Operator (Founder) | **HOLD** | (a) Replacement server size selection immediately before live replacement (`cx33`/`cx43` currently out of stock in `hel1`; `cpx22`/`cpx32` available, neither approved); (b) bounded Mon–Fri CET maintenance window + support user message copy & cadence; (c) verbatim per-command authorization immediately before each live dispatch or disposable rehearsal create |
| G6 | **Same-day pre-dispatch CLO & legal gates** | Legal (`soleur:legal:clo`) | **ARMED** | Fresh same-day owner-typed account classification + D31/standing pre-dispatch legal audit, GDPR Art. 5(2) retained root-disk (`keep_disk=true`) / D38 (`#13365`) accountability, and same-day CLO compliance re-review of the exact live assembled dispatch manifest & evidence package |
| G7 | **Post-replacement PR `#14408` handoff (`AC14` / `AC15`)** | Engineering (CTO) + CLO | **HOLD** | Only AFTER live web-1 replacement completes on still-wildcard `0.0.0.0:9000` config and produces an evidence-complete handoff: rebase PR `#14408` (max-11-file cap, `#14409`/`#14367` mandatory, deferred alert prose disclosed, zero `tunnel.tf` edits) and execute post-replacement Steps A–E + AC15 runtime verification before closing `Ref #14081` |

---

## 5. Public-Repo Hygiene & Compliance Invariants

- **Zero literal production Hetzner numeric server/volume IDs, zero PII/personal emails, zero credentials/tokens, and zero raw saved-plan bytes** appear in this runbook (consistent with `jikig-ai/soleur` public visibility, PR `#14743` LC-02, and the 2026-12-22 zero-external-reuse ruling).
- **No external security posture claims:** Existing public LUKS disclosures in `docs/legal/*` and `scripts/encryption-posture-ledger.json` are untouched; `disclosed_as: "not-publicly-claimed"` remains enforced for genuinely new posture claims; `#14409` (runtime loopback bind/private-interface refusal) and `#14367` (compiled-CA directory boundary) remain mandatory qualifications.
- **No SSH fallback:** Every telemetry probe in §2 uses sanctioned read-only APIs or no-SSH wrappers; zero interactive `ssh`, `docker exec`, `journalctl`, or manual Terraform commands are prescribed.
