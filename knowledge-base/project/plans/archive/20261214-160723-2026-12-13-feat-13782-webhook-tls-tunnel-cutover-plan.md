---
title: "infra(security): TLS-terminate webhook.service:9000 on Hetzner private network (deploy.soleur.ai final hop) — PR 2 contract/cutover"
date: 2026-12-13
slug: feat-13782-webhook-tls-tunnel-cutover
branch: feat-one-shot-13782-webhook-tls-cutover
issue: 13782
closes: 13782
type: feat
priority: p2-medium
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

> Spec lacks valid `lane:` (no `spec.md` in the branch spec dir), so it defaulted to `cross-domain` (TR2 fail-closed).

# PR 2 (Contract / Cutover) for #13782 — deploy.soleur.ai final hop over TLS 1.3

## Enhancement Summary

**Deepened on:** 2026-12-13.

**Sections enhanced:** 9: Research Insights, Files to Edit (item 34 parser spec), Downtime & Cutover (new), Network-Outage Deep-Dive (new), Guard 1 assembly, Risks (3, 7), Sharp Edges, Acceptance Criteria (AC10 note), Open Questions (new).

**Agents and passes used:**
- `soleur:engineering:research:best-practices-researcher`: cloudflared and stunnel source reading.
- A verify-the-negative grep sweep: 23 claims, 0 contradictions.
- The deepen mechanical gates: 4.6, 4.7, 4.8, 4.10, `lint-guard-contract.py` (5 entries, green), 4.12, and 4.13 (no new scheduled surface).
- Live verification of every cited `#N` (19 issues/PRs), both labels, every cited rule id, and the ADR ordinal.

**Scope of this pass:** this plan had already been through three CTO ruling rounds (D1-D16), CPO sign-off, the Phase 4.5 advisor consult, the 15-finding sharp-edges pass and a six-seat plan-review panel. So the deepen pass ran its halt gates in full and a focused research fan-out, not the full every-agent sweep. That disclosure is deliberate, not a silent skip.

### Key Improvements
1. **Source-backed cloudflared behaviour.**
   - `StartOrigins` starts every rule on every config apply, and `LoadOriginCA` errors on a missing or unreadable `caPool`, so **one missing CA file rejects the WHOLE new config and the connector keeps the previous version**.
   - A present file with no valid PEM is accepted and fails per request instead.
   - This upgrades Risk 3 from "believed" to "source-read", and it is exactly the D9 false green that `peer_sessions` closes.
2. **Verified name is the IP literal.** With `originServerName` / `httpHostHeader` empty, Go sets ServerName from the dial host (`10.0.1.10`), verifies only IP SANs, and sends no SNI. This corroborates D1 from source, alongside the CTO's Docker run.
3. **stunnel log shapes, with D12's parser corrected (item 34).**
   - The accept line is `Service [webhook] accepted connection from <peer>`.
   - The close line is `Connection <closed|reset|reset/closed|closed/reset>: N byte(s) sent to TLS, M byte(s) sent to socket`. Older builds say `sent to SSL`.
   - The bracketed `LOG5[<id>]` is a per-instance sequence number that restarts with stunnel.
   - The parser therefore counts bytes in both directions regardless of close status, and resets its id map at a stunnel start line.
4. **New `## Downtime & Cutover` section** (deepen 4.55): the zero-downtime-by-construction argument, per-stage verification and rollback, and the one residual (in-flight requests on the swapped-out proxy).
5. **New Network-Outage Deep-Dive** (deepen 4.5): one line per layer, L3 firewall/routing and L7 TLS/app, each with its verification artifact.

### New Considerations Discovered
- `cloudflared_orchestration_config_version` (a Prometheus gauge, set only after a successful apply) is the per-connector applied-version signal. It lives on the connector's metrics port, which is on-host only today. The Cloudflare API `connections` `config_version` is tunnel-level. Recorded under Open Questions, not adopted: `peer_sessions` already proves the TLS path without new shipping.
- In-flight requests on the old proxy at swap time are not documented in source (`proxyShutdownC` closes after the atomic swap). This is the only residual in the Downtime section.

## Overview

Second half of the two-PR expand-contract rollout for #13782. PR 1 (#14027, merged 2026-12-12) staged a TLS 1.3 terminator on web-1 (`10.0.1.10:9443 -> 127.0.0.1:9000`) and the public trust anchor on web-2, and its Leg 2 converged green in apply run 49059146124. This PR moves the Cloudflare Tunnel `deploy.` ingress onto the verified TLS origin, carries the same trust anchor to the optional bastion connector, arms the dead-man silence alert, tightens the fresh-boot CA fetch to fail-closed, and records the new posture in C4, ADR-346 and the encryption-posture ledger.

## Research Insights

### Premise Validation (Phase 0.6)

**PR 1 state on `main`.** These facts were verified by the parent session and are recorded here as facts. This plan re-runs no production action.

- **Merge:** PR #14027 ("stage private-network TLS 1.3 terminator for deploy webhook", merged 2026-12-12) is on `main` at `7ac9e53f8b8a8764af6e8a111d040f1de248078c`. It shipped in v0.438.5 via deploy-arm run 49038971029.
- **Leg 1:** apply run 49038748556 completed Leg 1. It timed out in a man-db trigger after stunnel4 was configured.
- **Leg 2:** converged green in the later push-triggered apply run **49059146124** (2026-12-13T03:05Z). The run logged:
  - `WEBHOOK_TLS_INSTALL_OK bind=10.0.1.10:9443 fetch_rc=0`
  - `WEBHOOK_TLS_WEB2_VERIFY_OK target=10.0.1.10:9443 legA=403 legB_rc=60 legC_rc=35 tls12_rc=1`
  - "Apply complete! Resources: 2 added, 0 changed, 1 destroyed". `webhook_tls_install` was tainted and replaced.
  - The authorized rerun of 49038748556 was superseded and **not** run.
- **Better Stack readback** (2026-12-13 ~10:22Z):
  - 5/5 rows read `SOLEUR_WEBHOOK_TLS_HEALTH unit=active nrestarts=0 fetch_rc=0 bind=10.0.1.10:9443 listener=1 tls13_ok=1 tls12_refused=1 served_sha256=cert_sha256=38ac4787…427e notafter_days=3649`.
  - There were zero real `SOLEUR_WEBHOOK_TLS_REFUSED` emissions in 24 h. The 24 grep hits were all `SYSLOG_IDENTIFIER=doppler` rows quoting plan text.
- **Ledger evidence ID:** the green Leg 2 run ID for the ledger is **49059146124**.

**Cited issues and PRs**, checked live:

| Ref | State | Note |
|---|---|---|
| #13782 | OPEN | The target. Its asks are quoted in `## Scope Check`. |
| #13780 | OPEN | Parent epic. |
| #13778 | OPEN | stunnel4 ML-KEM. The `pqc_exception` tracker. |
| #13777 | OPEN | Ubuntu 26.04 / OpenSSL 3.5+. |
| #14027 | MERGED | PR 1. |
| #14048 | OPEN | J-b2 jump-holder flip. Touches `tunnel.tf`, `verify-tunnel-ingress-origin-infradir.test.sh`, `web-hosts-generic.test.sh`, `bastion.test.sh`, ADR-114. |
| #14049 | OPEN | J-c drain revert. Touches `tunnel.tf`, `web-hosts-generic.test.sh`, ADR-327. |
| #13944 | OPEN | J-b1 revert. Touches `web-hosts-generic.test.sh`, `jump-dial-probe*`. |

#14048, #14049 and #13944 are a different epic (#12867) and a different scope. Their merge-conflict risk is recorded under Risks.

**Collision pre-check** (`collision-precheck.sh 13782`): exit 10, one hit, PR #14073. That is this branch's own draft (`WIP: feat-one-shot-13782-webhook-tls-cutover`, head `feat-one-shot-13782-webhook-tls-cutover`), not a foreign duplicate. No foreign `proc.sh` rows.

**Cited paths:**
- `apps/web-platform/infra/tunnel.tf:51` still reads `tunnel_origin_deploy = "http://${var.web_hosts["web-1"].private_ip}:9000"`. The deploy `ingress_rule` (`:82-86`) has no `origin_request`.
- The brief's `apps/web-platform/infra/verify-tunnel-ingress-origin.sh` is actually at **`apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh`**. See Research Reconciliation.

**Mechanism vs. the ADR corpus:**
- ADR-346 (`status: adopting`, line 31) enumerates exactly this PR's constraints (a)-(e).
- ADR-114 (origin-relative ingress) is honoured: the new service is still origin-relative to web-1's private IP.
- ADR-218 mandates the inverted missing-host scalar for silence alerts, which D5 adopts.
- No proposed mechanism appears in any ADR's rejected-alternatives list.

**Cloudflare provider schema, verified offline at plan time.** Command: `terraform providers schema -json` against a backend-less scratch root pinned to `cloudflare/cloudflare = 4.52.7` from the local plugin cache. Under `cloudflare_zero_trust_tunnel_cloudflared_config.config.ingress_rule.origin_request`:
- **String attributes:** `ca_pool`, `http_host_header`, `keep_alive_timeout` (default `1m30s`), `connect_timeout`, `tls_timeout`, `origin_server_name` (default `""`).
- **Bool attributes:** `no_tls_verify`, `no_happy_eyeballs`, `http2_origin`.

This discharges ADR-346's PR 2 constraint (a) "verify Cloudflare provider schema" and the T2 dissent.

### Property List and Cut List (Phase 0.6b)

**Property List:**

- **P1 (confidentiality and authenticity on the final hop):** every `deploy.soleur.ai` request proxied by any tunnel connector to web-1 crosses `10.0.1.0/24` over TLS 1.3. The connector verifies the server certificate against the pinned trust anchor `/etc/soleur/webhook-tls-ca.pem` (`no_tls_verify = false`).
- **P2 (no silent drift):** the post-apply gate fails non-zero if the live Cloudflare config for any `deploy.` rule is not the HTTPS `:9443` origin with the pinned `caPool` and verification on, or if `deploy-status` stops answering 200 end-to-end.
- **P3 (connector parity):** every host that can hold a connector has the trust anchor before it serves the `deploy.` route. That means web-1 and web-2 (PR 1), any fresh web host via bootstrap, and the bastion via its cloud-init when it becomes a holder. A host missing it refuses to come up as a connector rather than coming up broken.
- **P4 (silence is loud):** if the 5-minute health emitter on web-1 goes dark, the alert's SQL evaluates to 1 within one 900 s window, without SSH. This is proven by the read-only replay in Phase 0.2 (c). Evaluator delivery (the page reaching email) is inherited from ADR-218 and the existing `egress_gw_probe_silent` precedent; this PR does not measure it.
- **P5 (honest records):** the ledger, ADR-346, and C4 describe the post-cutover system with no PQC or public-claim overclaim. The `:9000` peer fan-out residual is disclosed and tracked.
- **P6 (reversible):** the **partial revert per the Apply path Rollback recipe** restores the `http://...:9000` origin through the Cloudflare API, independent of `deploy.` being reachable. A ready revert branch is pushed with CI green before merge. Never `git revert` the whole squash: that orphans the alert in state and restores the fail-open bootstrap.

**Cut List.** Each entry reads mechanism → property it would buy → what already covers it.

| Mechanism | Property | Covered by |
|---|---|---|
| New `webhook-tls-alert.test.sh` plus its 5 test-registry edits and `infra-validation.yml` wiring (from the archived plan) | P4 test coverage | Extending the already-registered `apps/web-platform/infra/webhook-tls.test.sh` covers it with zero registry churn (D5 ruling). |
| `test -s /etc/soleur/webhook-tls-ca.pem` in `STAGE=assert` (from the archived plan) | P3 | Nothing: it is misplaced. `STAGE=assert` (`soleur-host-bootstrap.sh:236`) runs **before** `STAGE=webhook_tls_ca` (`:878`), so it would fail every boot. Replaced by the CA stage itself: every failure path reaches `exit 1`, and the cert is checked once (`-checkend 86400`) before `install` (D3, as amended by review Q2). |
| A `depends_on` from `cloudflare_zero_trust_tunnel_cloudflared_config.web` to `terraform_data.webhook_tls_ca_web2` | P3 ordering | Leg 2 already converged (run 49059146124). Under `-target`, the edge would drag an SSH provisioner into Leg 1 (D7). |
| Firewall changes for `:9443` | P1 defence in depth | PR 1 already ships `DENIED_PORTS = (9000, 9443)` in `firewall-9000-deny.test.sh:64`. |
| A new heartbeat monitor | P4 | The ADR-218 log-silence alert covers it. A heartbeat would cost an arm-budget slot (archived plan Cut List). |
| A third PR for the ledger flip | P5 | Not needed: CTO T4 (2026-12-12) ruled the flip lands in this PR. |

### Institutional learnings

**`knowledge-base/project/learnings/infrastructure/2026-12-12-webhook-tls-stunnel-cutover-staging-and-guard-traps.md`** (PR 1). The traps that apply here:
- **Idle timeout vs. keep-alive:** `TIMEOUTidle = 180` was raised precisely so it exceeds cloudflared's default 90 s keep-alive. PR 2's `keep_alive_timeout` must stay `< 180`. `"1m30s"` (90 s, D1) holds that.
- **`IP_CEIL` / `KEY_CEIL`:** literal `10.0.1.10` or `"web-1"` written anywhere, comments included, count against `IP_CEIL=292` / `KEY_CEIL=436` in `web-hosts-generic.test.sh`. Write `<web-1 private_ip>` in prose. Changing `:9000` to `:9443` on an existing literal keeps the count.
- **HCL escapes:** `%{http_code}` inside HCL strings must be written `%%{...}`. Run `terraform validate` after editing.
- **`Closes` keyword:** use `Closes #13782` only in this PR's body, deliberately, and verify `closingIssuesReferences` at ship.
- **Shell idioms:** `! grep -q` under `set -e` is unsafe; use an explicit `if`. Copy `assert_fixture_dir` byte-for-byte when a new shell test needs it.

**Other learnings:**
- `2026-11-06-an-absence-alert-on-a-zero-filling-evaluator-must-count-the-missing-...md`: count missing hosts floored at 0, alert on `higher_than 0`, and keep `treat_as_zero` so a fully dark window still fires. This is ADR-218.
- `2026-07-17-host-name-create-time-render-drift-web1-mislabel.md`: pin `host_name` from live data, never from a citation. Hence the pre-merge read-only Better Stack readback in D5.
- `2026-07-18-betterstack-followthrough-probe-must-field-isolate-syslog-identifier.md`: match the `SYSLOG_IDENTIFIER` field, never a bare substring. The 24 "doppler" rows quoting plan text are a live instance.
- `2026-03-20-cloudflare-terraform-v4-v5-resource-names.md` and the `tunnel.tf` registry-rule comment: provider v4 duration attributes are Go duration **strings**. A bare integer coerces and silently reads back `0s` (#6357/#6511). This applies to `keep_alive_timeout`.
- `2026-07-17-target-scoped-terraform-apply-makes-resource-deletion-a-silent-noop.md`: nothing in this PR deletes a resource. It is noted so no row is removed in the belief that it gets destroyed.
- `2026-07-06-cloud-init-user-data-cap-bake-bodies-...md`: the rendered `templatefile()` output is the user_data. The bastion connector-on render currently stores 27,256 B against the 32,768 B Hetzner cap (`cloud-init-user-data-size.test.ts` comment above `BASTION_GZIP_BUDGET`). A ~1 KB base64 CA fits, and must be measured.

### Codebase facts the plan relies on

**`tunnel.tf`:**
- The bastion-origins precondition at `:189-191` uses `trimprefix(local.tunnel_origin_deploy, "http://")`. It must change in lockstep to `"https://"`, or every plan that has bastion as a holder fails.
- The comments at `:46-49` and `:79-81` say the rendered config is `http://<web-1>:9000`. They must be updated.

**Verify script and its tests:**
- **Expectation pin:** `apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh:164` hardcodes `"deploy|http://${WEB1_IP}:9000"`, and its failure text at `:275-278` names `:9000`.
- **Shared reader:** `scripts/lib/tunnel-config-read.sh` `tunnel_config_route_services` is shared with `tests/scripts/lib/jump-holder-gate.sh`.
- **Fixture pins** for the `deploy.` shape:
  - `verify-tunnel-ingress-origin-infradir.test.sh:186, 358, 361, 552, 559`
  - `tests/scripts/argv-bearer-sweep/01-controls-stages-2-4-s2a-backup.sh:586`
  - `tunnel-origin-relative-ingress.test.sh:342` (the expression pin)
  - `tunnel-origin-request-types.test.sh` (v4 duration-string shape, registry only)

**Bastion:**
- **Hardcoded `:9000` sites:**
  - `bastion.tf:80` (`"${h.private_ip}:9000"`)
  - `bastion-connector-origins.lock:10` (`10.0.1.10:9000`)
  - `tests/bastion-jump-locals.tftest.hcl:197-198, 315` (lock equality)
  - `bastion-origins-holder-swap.test.sh:143` (a `sed` on the `tunnel_origin_deploy … :9000"` line shape, expecting exactly 1 diff)
  - `bastion-connector.test.sh:55, 115, 119-120` and `bastion.test.sh:2297` (synthetic `10.0.1.12` fixtures)
- **`BASTION_TPL_KEYS`:** `terraform-target-parity.test.ts:12166-12179` has 23 entries, though its comment says 18. It is an exact-set check.
- **Connector gate:** all connector content in `bastion-cloud-init.yml` sits inside `%{ if bastion_tunnel_connector ~}`. With the committed holders (`["web-2"]`) the off-render stays byte-identical. `hcloud_server.bastion` is not targeted by the per-merge apply.

**Bootstrap:**
- `soleur-host-bootstrap.sh` `STAGE=webhook_tls_ca` is at `:878-937`. Only the confirmed secret-404 branch warns; every other failure already exits 1.
- `webhook-tls.test.sh` T3n (`:753-783`) pins that text.
- `soleur-host-bootstrap-observability.test.sh:207-210` pins the `:9000` readiness gate. That gate is correct and stays, because `webhook.service` still binds `:9000`.

**Alerts:**
- ADR-218 precedent: `egress_gw_probe_silent` (`betterstack-logs-alerts.tf:1457-1462` SQL, `:1559-1620` alert).
- There are 23 explorations and 23 alerts today.
- `logs-alert-query-period-ceiling.test.sh:633` has `EXPECT_BLOCKS=23` (exact) and `:955` has `MIN_PASSES=116` (exact).
- `betterstack-alert-structure.test.sh:102-104` floors use `-ge`.
- Existing alerts are `-target`ed in `apply-web-platform-infra.yml:630-649`. The file is 474,352 B against the 488,000 B ceiling.

**Ledger:**
- The deploy row is connection `"deploy.soleur.ai -> web-1 webhook (:9000)"`, at `scripts/encryption-posture-ledger.json:985`.
- `scripts/lib/encryption_posture/sweep.py:253-276`:
  - `classical-exception` requires a `pqc_exception` block whose `expires_on` is at most today + 90 days.
  - `n/a-plaintext-exception` is legal only with `cert_verification: "off"`.
- `gh:run` is **not** a schema token. Run IDs go into the free-text `pqc_evidence`.
- The sibling web-2 row stays `pqc_kex: "hybrid-mlkem"`. Only its `does_not_defend` text changes.

**C4:**
- `model.c4:427-428` (tunnel container description) and `:880` (`tunnel -> hetzner`) say `deploy. → http://10.0.1.10:9000`.
- `model.likec4.json` carries the same text. It is regenerated by `scripts/regenerate-c4-model.sh`.
- `bash plugins/soleur/test/c4-count-parity.test.sh` passes 13/13 at HEAD. This PR changes no counted cardinality: it adds no provisioner, monitor, or workflow.

**Connector CA facts:**
- `ca_pool` is a path **on the connector host**. The provider description reads "Path to the certificate authority (CA) for the certificate of your origin".
- `origin_server_name` is left empty. The connector then verifies the certificate against the service URL's host, an IP, so IP-SAN verification of `<web-1 private_ip>` applies. The PR 1 cert carries every `var.web_hosts` private IP as a SAN.
- **Believed, not verified:** cloudflared loads `caPool` when it starts each origin, and a load failure rejects the whole ingress update on that connector. The plan treats that as the worst case: a connector without the CA degrades every route it serves, not just `deploy.`.

### Related open PRs and issues

- **#14048, #14049, #13944:** merge-conflict surface (see Risks).
- **Open code-review issues on planned files:** #12784 (`betterstack-logs-alerts.tf`) and #13854 (`terraform-target-parity.test.ts`). See `## Open Code-Review Overlap`.

### Stack and community discovery

- **Stack:** `soleur:typescript-node` applies only to the `terraform-target-parity.test.ts` / `cloud-init-user-data-size.test.ts` edits. No Next.js app code is touched.
- **Functional-overlap discovery:** no material community overlap. The closest hit is the already-pinned `cloudflare` provider skill (#14051), which offers generic docs only.
- **External research:** skipped. The vendor surface (provider schema) was verified directly against the pinned binary, and the TLS mechanics were proven live by PR 1.
- **Go-side check:** the CTO agent ran a Go `crypto/x509` check in Docker against a cert of this exact shape (D8).

## Research Reconciliation — Spec vs. Codebase

| Brief / spec claim | Reality | Plan response |
|---|---|---|
| Edit `apps/web-platform/infra/verify-tunnel-ingress-origin.sh` | The file is `apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh`. There is no `verify-tunnel-ingress-origin.test.sh`. The direct test is `apps/web-platform/infra/verify-tunnel-ingress-origin-infradir.test.sh`. | Use the real paths. The shared parser `scripts/lib/tunnel-config-read.sh` gains the new helper (D2). |
| `origin_request` = `ca_pool`, `no_tls_verify = false`, `http_host_header = "deploy.soleur.ai"`, `keep_alive_timeout = "90s"` | The CTO's Go check shows that turning the TLS name into `deploy.soleur.ai` breaks verification against this IP-SAN-only cert. `keep_alive_timeout`'s provider default is spelled `1m30s`. | **Deliberate divergence (D1, CTO-ruled):** `ca_pool`, `no_tls_verify = false`, `connect_timeout = "5s"`, `keep_alive_timeout = "1m30s"`. No `http_host_header` / `origin_server_name`. The verify script asserts both stay absent. |
| Tighten `STAGE=webhook_tls_ca` and add `test -s` in `STAGE=assert` (archived plan) | `STAGE=assert` (`:236`) runs before `STAGE=webhook_tls_ca` (`:878`). | Fail-closed CA stage instead (D3; its post-condition was later deleted, review Q2). |
| Sibling ledger row `"web-2 cloudflared connector -> Cloudflare edge"` with `classical-exception` (one reading of ADR-346 (e)) | That row's TLS is the PQ-strict edge tunnel, `hybrid-mlkem`, measured live. | Only its `does_not_defend` changes. `classical-exception` + `pqc_exception` (#13778) go on the primary row (D6). |
| Record the green Leg 2 as a `gh:run` ID | `gh:run` is not a ledger schema token (`scripts/lib/encryption_posture/constants.py`). | Cite run 49059146124 in the primary row's free-text `pqc_evidence`, in ADR-346 and in the PR body (D6/D7). |
| "PR 2 needs no `.c4` count change" (archived plan) | Confirmed. `c4-count-parity.test.sh` is 13/13 at HEAD, and PR 2 adds no provisioner, monitor or workflow. Only edge and container prose changes. | C4 prose edit, regenerate, re-run parity. |
| Firewall coverage for `:9443` | Already shipped by PR 1 (`firewall-9000-deny.test.sh:64`, `DENIED_PORTS = (9000, 9443)`). | No change. |

## Problem Statement

`apps/web-platform/infra/tunnel.tf` still routes `deploy.${var.app_domain_base}` to `http://<web-1 private_ip>:9000`.

Every request the tunnel connector (web-2, the sole committed holder) proxies for the deploy control plane crosses the shared Hetzner private segment `10.0.1.0/24` in plain HTTP. That includes `/hooks/infra-config`, which carries base64 Doppler `prd` service tokens and rendered `hooks.json` HMAC secrets. HMAC-SHA256 gives integrity, not confidentiality.

PR 1 already proved the replacement path live:
- The TLS 1.3 terminator `<web-1 private_ip>:9443` is up.
- The pinned trust anchor is installed on web-1 and web-2.
- From web-2, the positive leg returned HTTP 403, the CA-withheld leg failed with curl 60, and the TLS 1.2 leg was refused.

What remains: switch the route, make the switch drift-proof, keep every future connector host able to serve it, and tell the truth about the result in the ledger, the ADR and C4.

## Proposed Solution

One atomic PR, applied by the existing per-merge `apply-web-platform-infra.yml`. Leg 1 hits the Cloudflare API, then the post-apply verify step runs. No new workflow, dispatch job or SSH provisioner.

1. **Cutover (`tunnel.tf`):**
   - `local.tunnel_origin_deploy = "https://${var.web_hosts["web-1"].private_ip}:9443"`.
   - The deploy `ingress_rule` gains `origin_request { ca_pool = "/etc/soleur/webhook-tls-ca.pem"; no_tls_verify = false; connect_timeout = "5s"; keep_alive_timeout = "1m30s" }` (D1).
   - The bastion-origins precondition switches to `trimprefix(local.tunnel_origin_deploy, "https://")`.
   - Comments that say the render is `http://…:9000` are updated.
2. **Drift-proof gate (`verify-tunnel-ingress-origin.sh` + `scripts/lib/tunnel-config-read.sh`):**
   - The new helper `tunnel_config_route_origin_request` joins an `originRequest` key over every `deploy.` rule.
   - The verify script asserts:
     - service `== https://${WEB1_IP}:9443`
     - `caPool` exact
     - `noTLSVerify` absent or false
     - `originServerName` / `httpHostHeader` absent or empty
   - The existing end-to-end HTTP 200 on `deploy-status` stays, with failure text naming `:9443` (D2).
3. **Connector parity (bastion, atomic):**
   - `local.bastion_connector_origins` deploy row goes `:9000` → `:9443`, with the lock and tftests updated.
   - A new templatefile var `bastion_webhook_tls_ca_b64` is written `encoding: b64` to `/etc/soleur/webhook-tls-ca.pem` inside the connector block. The off-render stays byte-identical.
   - `bastion-connector.sh probe` refuses to start the connector without a valid CA and a TLS 1.3 verified handshake to every `:9443` origin (D4).
4. **Silence alert:** `logtail_exploration{,_alert}.webhook_tls_probe_silent` implements ADR-218's inverted missing-host scalar.
   - SQL: `greatest(toInt64(1) - toInt64(count(DISTINCT host_name)), 0)` over `SYSLOG_IDENTIFIER = 'webhook-tls-health'` AND `host_name = 'soleur-web-platform'` AND `startsWith(message, 'SOLEUR_WEBHOOK_TLS_HEALTH ')`.
   - Alert: `higher_than 0`, `query_period = 900`, `on_missing_data = "treat_as_zero"`.
   - Plus 2 Leg-1 `-target` lines (D5).
5. **TLS-path discriminator (D9/D12), shipped FIRST as precursor PR 2a (D11):** the web-1 health line gains `peer_sessions=<ip>:<n>,...` (completed TLS sessions per non-self peer) and `self_sessions=<n>` (parser self-check). `terraform_data.webhook_tls_install` gains `reinstall_generation = "1"` (D16). PR 2a merges, applies and reads back green (`self_sessions>0`, baseline `peer_sessions` empty) before PR 2b, the cutover, merges. The post-cutover readback requires every connector-holder IP to appear with n > 0. This closes the false green where a connector keeps the old `:9000` rule while every API-side check passes. See `## Delivery Sequencing`.
6. **Fail-closed fresh boot:** `STAGE=webhook_tls_ca` drops the absent-secret latch, so every failure exits 1 and the EXIT trap sends the fatal Sentry event. The cert is checked once (`-checkend 86400`) before `install` (D3). Review Q2 deleted a planned post-condition after `install`: under `set -e` it could never fail.
7. **Records:**
   - C4 `model.c4` prose plus a regenerated `model.likec4.json`.
   - ADR-346 → `status: accepted`.
   - Ledger primary row renamed and flipped, and sibling row `does_not_defend` rewritten (D6). Both cite the `:9000` peer fan-out follow-up issue (CPO-4).
   - No feature-tweet or public claim (CPO-2).
8. **Follow-up issue (filed by the parent before work starts):** `:9000` peer fan-out TLS migration. `ci-deploy.sh` `deploy-peer` and `cat-deploy-state.sh` `deploy-status` move to `:9443`, then `webhook.service` narrows to `127.0.0.1:9000`. Planning only names it (see Phase 0).

## Delivery Sequencing (CTO D11): PR 2a then PR 2b

The cutover ships as two PRs from this plan. **This branch, `feat-one-shot-13782-webhook-tls-cutover`, carries PR 2b.** PR 2a is cut from `origin/main` on a sibling branch (suggested `feat-13782-webhook-tls-peer-sessions`) during the work phase.

- **Why two PRs:** any edit to `soleur-webhook-tls.sh` changes `webhook_tls_install` `files_hash`. Leg 2 then replaces the resource, and its inline install unconditionally runs `systemctl restart soleur-webhook-tls.service`, which re-runs the Doppler key fetch.
  - Before the cutover that restart is harmless, because only the health probe uses `:9443`.
  - After it, a failed fetch 502s `deploy.` while a `web-platform-release.yml` deploy may be in flight.
- **What only a precursor gives:** a pre-cutover baseline (no connector peers), and proof that the parser works on the host's real stunnel 5.72 output (`self_sessions>0`) before anything depends on it.
- **Rejected alternative (B):** a conditional restart inside the parity-pinned install script, which still gives no baseline.

**PR 2a (Ref #13782, small, low risk):**
- `soleur-webhook-tls.sh`: `peer_sessions` / `self_sessions` (Files to Edit item 33).
- `server.tf` `webhook_tls_install.triggers_replace` gains `reinstall_generation = "1"` (D16).
- `webhook-tls.test.sh` Guard 5 rows.
- The `betterstack-log-query.md` runbook rows: the `reinstall_generation` bump as the no-SSH reinstall path, noting it restarts stunnel, so bump only while `deploy.` is idle.
- **Acceptance:**
  - its merge's apply goes green (Leg 2 `WEBHOOK_TLS_INSTALL_OK`);
  - a raw-SQL readback (AC10's query shape) shows `self_sessions>0` while `tls13_ok=1`;
  - no non-self `peer_sessions` entry (baseline).
- If `self_sessions=0` with `tls13_ok=1` on two consecutive rows (the runbook's rule; a single row is not a verdict), the parser does not match the host's wording, the webhook did not answer, or the read hit its 20000-line cap (see the runbook). Fix a parser fault in PR 2a before PR 2b proceeds.

**PR 2b (this branch, `Closes #13782` per the operator brief, see the user-challenge row):** everything else in this plan. It does NOT edit `soleur-webhook-tls.sh` or `webhook_tls_install`, so its Leg 2 has no `webhook_tls_install` replace. PR 2b rebases on `origin/main` after PR 2a merges.

## Technical Approach

### Architecture

```mermaid
flowchart LR
  GHA["GitHub Actions (release / push-infra-config)"] -->|"HTTPS + CF Access + HMAC"| Edge["Cloudflare edge (deploy.soleur.ai)"]
  Edge -->|"PQ-strict tunnel"| W2["web-2 cloudflared (sole holder)"]
  Edge -.->|"PQ-strict tunnel (only if bastion joins holders)"| B["bastion cloudflared (10.0.1.70)"]
  W2 -->|"BEFORE: http :9000 (removed)"| WH["web-1 webhook.service 0.0.0.0:9000"]
  W2 ==>|"AFTER: TLS 1.3, ca_pool=/etc/soleur/webhook-tls-ca.pem, verify on"| ST["web-1 stunnel4 <web-1 private_ip>:9443"]
  B ==>|"AFTER: same, gated by bastion-connector.sh probe"| ST
  ST -->|"loopback 127.0.0.1:9000"| WH
  ST -->|"5m health -> Vector Source 4 -> Better Stack"| BS["Better Stack: monitor_send_failed (refusals) + webhook_tls_probe_silent (silence, NEW)"]
  Peers["web-1/web-2 peer fan-out (ci-deploy.sh, cat-deploy-state.sh)"] -->|"still http :9000 (residual, follow-up issue)"| WH
```

### Files to Edit

1. `apps/web-platform/infra/tunnel.tf`:
   - `tunnel_origin_deploy` → `https://…:9443`.
   - The deploy `ingress_rule` gains `origin_request` (D1 set).
   - Precondition `trimprefix(…, "https://")` (`:189-191`).
   - Comments at `:46-49`, `:79-81` and the deploy rule's rationale updated. Comments must not add literal `10.0.1.10` or `"web-1"` (`IP_CEIL` / `KEY_CEIL`); write `<web-1 private_ip>`.
2. `scripts/lib/tunnel-config-read.sh`:
   - Add `tunnel_config_route_origin_request <cfg-json> <route> <jq-key>`. It prints the key's value per rule whose hostname starts with `<route>.`, joined by `,`. An absent key renders as the literal `<absent>`, so absence and `false` stay distinguishable (CF API omitempty). Use `(.originRequest // {}) as $o | if ($o|has($k)) then ($o[$k]|tostring) else "<absent>" end`, never `// "<absent>"`, because `//` turns `false` into the fallback. Assert the helper's exit code in the caller. Guard 1 gains rows where an explicit `noTLSVerify:false` prints `false`, and a rule with no `originRequest` prints `<absent>` for all four keys.
   - Document it in the header.
3. `apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh`:
   - `:164` deploy expectation becomes `https://${WEB1_IP}:9443`.
   - New block after the route loop:
     - `caPool` joined must equal exactly `/etc/soleur/webhook-tls-ca.pem` for every deploy rule.
     - `noTLSVerify` joined must contain only `<absent>` / `false`.
     - `originServerName` and `httpHostHeader` must be `<absent>` / empty.
     - Each check prints an `ok:` line or `::error::`, with an `n_tls_checked` non-vacuity floor.
   - Failure text at `:275-278` names `${WEB1_IP}:9443` and the stunnel terminator, and keeps the revert-through-Cloudflare-API recovery line.
4. `apps/web-platform/infra/verify-tunnel-ingress-origin-infradir.test.sh`:
   - The `cfg()` fixture deploy rule becomes `service: "https://\($ip):9443", originRequest: {caPool: "/etc/soleur/webhook-tls-ca.pem"}` (omitempty shape: no `noTLSVerify` key).
   - Update the J1-J4 `ok: live deploy.` expectations.
   - Add the Guard 1 mutation rows (see `## Guard Contract`).
5. `tests/scripts/argv-bearer-sweep/01-controls-stages-2-4-s2a-backup.sh:586`: the `cf_tunnel_cfg.json` deploy rule becomes `https://10.0.1.12:9443` with `originRequest.caPool`. The synthetic web-3 IP stays.
6. `apps/web-platform/infra/tunnel-origin-relative-ingress.test.sh`:
   - AC6 `WANT_ORIGIN[deploy]` becomes `https://${var.web_hosts["web-1"].private_ip}:9443`.
   - Comment "rendered config is unchanged" corrected.
   - The `localhost:9000` mutation stays valid.
7. `apps/web-platform/infra/tunnel-origin-request-types.test.sh`: extend to the deploy rule.
   - `connect_timeout` and `keep_alive_timeout` must be quoted Go durations, never bare integers.
   - `keep_alive_timeout == "1m30s"`.
   - `no_tls_verify = false` and `ca_pool = "/etc/soleur/webhook-tls-ca.pem"` must be present in the deploy rule's `origin_request`.
   - `http_host_header` / `origin_server_name` must be absent from it.
8. `apps/web-platform/infra/bastion.tf`:
   - The `bastion_connector_origins` deploy row (`:80`) becomes `"${h.private_ip}:9443"`.
   - Add templatefile var `bastion_webhook_tls_ca_b64 = local.bastion_tunnel_connector ? base64encode(tls_self_signed_cert.webhook_tls.cert_pem) : ""`.
   - Update the comment at `:68-75` ("The ports are tunnel.tf's literals").
   - The raw-scripts precondition filters by the five bastion script paths only, so the new CA `write_files` entry is unaffected. Confirm with `terraform validate`.
9. `apps/web-platform/infra/bastion-cloud-init.yml`: inside the existing `%{ if bastion_tunnel_connector ~}` write_files block, add `- path: /etc/soleur/webhook-tls-ca.pem` with `encoding: b64`, `content: ${bastion_webhook_tls_ca_b64}`, `owner: root:root`, `permissions: '0644'`. Not `defer: true`, because it must exist before the runcmd `tunnel_origin_probe`.
10. `apps/web-platform/infra/bastion-connector.sh` (`probe`):
    - Before the TCP dials, require `/etc/soleur/webhook-tls-ca.pem`. It must be readable, hold exactly one `BEGIN CERTIFICATE`, contain neither `CA:TRUE` nor `Certificate Sign`, and pass `openssl x509 -checkend 86400`. Otherwise print `why=no_ca` or `why=bad_ca` and exit 1.
    - For each origin row whose port is `9443`, run as the cloudflared uid (`setpriv … timeout 10 openssl s_client -tls1_3 -connect <ip>:9443 -CAfile /etc/soleur/webhook-tls-ca.pem -partial_chain -verify_return_error -verify_ip <ip> </dev/null`). On failure, print `why=tls_unverified <ip>:9443` and exit 1.
    - `-partial_chain` is required (D10). It gives OpenSSL the leaf-in-trust-store semantics Go uses. Corroboration: web-1's live health probe (`soleur-webhook-tls.sh`) already passes `s_client -CAfile <leaf> -verify_ip` on Ubuntu 24.04 OpenSSL 3.0 without the flag (`tls13_ok=1`).
    - Update the usage/contract line.
11. `apps/web-platform/infra/bastion-connector.test.sh`:
    - Fixtures move `:9000` → `:9443` (`:55, :115, :119-120`).
    - Add shimmed-`openssl` rows: CA missing, CA with 2 certs, CA:TRUE, expired, handshake fail, and a second `:9443` origin failing after a compliant first.
    - Add one real-`openssl` case (D10). Synthesize a CA:FALSE P-256 IP-SAN leaf at test time (`cq-test-fixtures-synthesized-only`) and serve it with `openssl s_server -tls1_3` on 127.0.0.1. Verify passes with the right `-verify_ip`, and fails with a wrong IP or a different CA. Use an ephemeral port, wait for the listener with a bounded timeout, and kill `s_server` in an EXIT trap so a loaded host does not flake.
12. `apps/web-platform/infra/bastion-connector-origins.lock:10`: `10.0.1.10:9000` → `10.0.1.10:9443`. The literal count is unchanged. Keep the header note: no bastion replace is needed while bastion is not a holder.
13. `apps/web-platform/infra/bastion-origins-holder-swap.test.sh:143`: the `move()` sed matches the new `https://…:9443"` line shape and still rewrites it to `:9001"` (the existing moved-port value). It still asserts exactly 1 diff line.
14. `apps/web-platform/infra/tests/fixtures/holder-swap/origin-moved.tftest.hcl:22`: `endswith(…, ":9001")` is kept, and only `trimprefix(…, "http://")` becomes `trimprefix(…, "https://")`.
15. `apps/web-platform/infra/tests/bastion-jump-locals.tftest.hcl`:
    - The lock-equality rows (`run "connector_origins_equal_the_lock"` and `run "accept_web2_and_bastion"`) must pass against the new lock.
    - The D1 bastion-holder condition is already exercised by the committed `run "accept_web2_and_bastion"`. It plans `cloudflare_zero_trust_tunnel_cloudflared_config.web` with `tunnel_connector_holders = ["web-2", "bastion"]`. If the precondition kept `trimprefix(…, "http://")`, it would produce `https://10.0.1.10:9443`, which is not in the lock, and that run would red.
    - Verify it is RED before the precondition edit and GREEN after. Add a run only if the RED does not reproduce.
    - The sandbox fixture `tests/fixtures/holder-swap/holder-bastion.tftest.hcl` carries the same run for the jump-on-bastion case.
16. `apps/web-platform/infra/bastion.test.sh`:
    - Template inputs line (`:267`) and the key list (`:413`) gain `bastion_webhook_tls_ca_b64`.
    - Connector-on render asserts the CA entry is present, base64, `0644 root:root`.
    - Off-render byte-identity is preserved.
    - The `:2297` fixture is reviewed.
    - The BUDGET row is re-measured. Connector-on stored is 27,256 B today against the 32,768 B cap, and the CA adds about 1 KB.
17. `plugins/soleur/test/terraform-target-parity.test.ts`:
    - `BASTION_TPL_KEYS` (`:12166-12179`) gains `"bastion_webhook_tls_ca_b64"`, and its stale "18" comment is corrected.
    - The check that covers the 2 new `-target` lines is `ALL managed resources are reachable (#5566)`. It reds only if the lines are missing. There is no logtail allow-list.
18. `plugins/soleur/test/cloud-init-user-data-size.test.ts`:
    - `modeledValue()` renders non-file values as `"x".repeat(n)`, which gzips to almost nothing, so a `SECRET_LENGTHS` entry alone models about 0 B for a high-entropy CA.
    - Add an explicit `modeledValue` branch for `bastion_webhook_tls_ca_b64` that returns a fixed, random-looking base64 fixture of the real CA's length. The precedent is `GITHUB_APP_TOKEN_FIXTURE` (#8609).
    - `BASTION_GZIP_BUDGET = 31_800` is asserted only on the connector-OFF render, which this PR leaves byte-identical. The connector-ON render, where the CA lives, is bounded by `HETZNER_CAP` (32,768) here and by the `bastion.test.sh` BUDGET row and the `bastion.tf` size precondition. Those are the binding limits to re-measure.
19. `apps/web-platform/infra/soleur-host-bootstrap.sh` (the block from `STAGE=webhook_tls_ca; FAILED_FILE=webhook-tls-ca.pem` up to the next `STAGE=`):
    - Delete `WTLS_ABSENT`, the 404 `case` arm and the `elif … _sentry_emit … fail-open` branch, so a failed fetch falls to `exit 1`.
    - No post-condition after `install` (review Q2: it could never fail under `set -e`). The single `-checkend 86400` before `install` stays.
    - Update the stage's header comment, the one that says PR 2 flips absent to fail-closed.
20. `apps/web-platform/infra/webhook-tls.test.sh`:
    - T3n is rewritten. It asserts no `WTLS_ABSENT`, no `fail-open` text, no `Could not find requested secret` arm, `else exit 1` retained, no `elif`, and the `-checkend 86400` before `install -D -m 0644` (review Q2 removed the post-condition rows).
    - New T-rows for the `webhook_tls_probe_silent` exploration and alert (Guard 2 matrix).
    - New T-rows for the bastion CA entry (`encoding: b64` inside the connector block).
    - (PR 2a) New T-rows for the `peer_sessions` / `self_sessions` health fields (Guard 5, D12).
    - Update the anti-vacuity `cases` floor.
21. `apps/web-platform/infra/betterstack-logs-alerts.tf`:
    - New `local.webhook_tls_probe_silent_sql`.
    - New `logtail_exploration.webhook_tls_probe_silent` (`name = "soleur-webhook-tls-probe-silent-prd"`).
    - New `logtail_exploration_alert.webhook_tls_probe_silent` with every `REQUIRED_ATTRS` key (`betterstack-alert-structure.test.sh:96`) and the paid-tier `escalation_target` shape copied from `egress_gw_probe_silent`, `incident_cause` and `metadata { runbook }`.
22. `.github/workflows/apply-web-platform-infra.yml`: add `-target=logtail_exploration.webhook_tls_probe_silent` and `-target=logtail_exploration_alert.webhook_tls_probe_silent` directly after the line `-target=logtail_exploration_alert.relay_peer_probe_failed` (the end of the logtail `-target` block). Use printable ASCII only. Size: 474,352 B + ~110 B, against the 488,000 B ceiling.
23. `apps/web-platform/test/infra/logs-alert-query-period-ceiling.test.sh`: `EXPECT_BLOCKS` 23 → 24 (`:633`) and `MIN_PASSES` re-derived from a measured run (`:955`).
24. `apps/web-platform/infra/betterstack-alert-structure.test.sh`:
    - Bump the `-ge` floors `CENSUS_FLOOR_ALERTS` / `CENSUS_FLOOR_EXPLORATIONS` from 23 to 24 so the ratchet records the new member. Extend the "23 = the 18 permanent alerts, …" comment block to name `webhook_tls_probe_silent` (#13782).
    - Measure whether `GUARD_LIST` grows. If the new alert enumerates as a guard, bump `GUARD_CENSUS_FLOOR` from 19 by the measured delta.
25. `knowledge-base/engineering/operations/runbooks/betterstack-log-query.md`: add a `webhook_tls_probe_silent` row covering what it means, the first read (the latest `SOLEUR_WEBHOOK_TLS_HEALTH` row), and the no-SSH remediation path.
26. `knowledge-base/engineering/architecture/diagrams/model.c4`:
    - The tunnel container description containing `deploy. → http://10.0.1.10:9000`, and the `tunnel -> hetzner` edge whose label starts `deploy. →`, become `deploy. → https://<web-1>:9443 (stunnel4 TLS 1.3, pinned CA, verify on) → webhook :9000 over loopback`.
    - Keep the actor and system set (all already modeled, see ADR/C4).
    - Regenerate `model.likec4.json` via `bash scripts/regenerate-c4-model.sh`.
27. `knowledge-base/engineering/architecture/decisions/ADR-346-private-network-tls-termination-for-deploy-webhook.md`:
    - `status: accepted`.
    - The provisional-ordinal note becomes a PR 2 outcome line: the cutover facts, D1 attribute set, run 49059146124, the alert name and the follow-up issue number.
    - The ordinal is re-verified at ship (ADR-Ordinal Collision Gate).
28. `scripts/encryption-posture-ledger.json`:
    - The primary row is renamed and flipped per D6. Its `does_not_defend` carries the residuals (below) and cites the follow-up issue.
    - The sibling web-2 row's `does_not_defend` is rewritten (CPO-1/CPO-4). It stays `hybrid-mlkem`.
29. `apps/web-platform/infra/web-hosts-generic.test.sh`: edit only if a measured `IP_CEIL` / `KEY_CEIL` delta is non-zero. The target is zero (`:9000` → `:9443` keeps every literal count). Any bump carries a per-site comment.
30. `apps/web-platform/test/infra/betterstack-send-failed-alert-mutation.test.sh`: harness row M17 asserts `s.count(old) == 23` for the line `values = [local.vector_prd_source_id]`, and every exploration carries that line. Change it to `== 24` and add `webhook_tls_probe_silent` to the prose list above it. Before freezing, run `git grep -nE '== ?23\b|=23\b' -- 'apps/web-platform/test/infra' 'apps/web-platform/infra/*.test.sh'` and fold in any other exact-23 pin.
31. `plugins/soleur/test/preflight-discoverability-test.test.ts`: re-derive `BASELINE_DECLARED_PROBES` from a measured run (116 at plan time, so likely 117; the suite prints "Expected N, Received N+1"). This plan's `discoverability_test.credentials_required` adds a declared probe, and the suite walks `knowledge-base/project/plans/` recursively. Add a comment `117 on 2026-12-13 (#13782 PR 2)` in the same PLACEMENT / TRUTH / NO SUBSTITUTE shape as the 115→116 entry.
32. `.github/workflows/apply-web-platform-infra.yml`, the origin-not-serving email: the line reading "web-1's webhook (:9000) did not answer 200" becomes "web-1's TLS terminator <web-1 private_ip>:9443 (stunnel4 -> webhook :9000) did not answer 200". After the cutover, a TLS-verify 502 lands in that cause too. Use printable ASCII and re-measure against the 488,000 B ceiling.
33. `knowledge-base/engineering/architecture/decisions/ADR-343-*.md`: a one-line addendum pointer only (Phase 5.2).
34. **(PR 2a)** `apps/web-platform/infra/soleur-webhook-tls.sh` (health probe, D12):
    - Append `peer_sessions=<ip>:<n>[,<ip>:<n>...]` (or `peer_sessions=none`) and `self_sessions=<n>` to the `SOLEUR_WEBHOOK_TLS_HEALTH` `logger` line, after `notafter_days=`. Existing consumers parse by `key=` tokens, and the `startsWith` anchor is unchanged.
    - **Source:** `journalctl -u soleur-webhook-tls.service --since "-16min" -n 20000 -o cat` (as shipped in PR 2a, CTO round 2). The window spans about three 5-minute periods; the health timer pins `AccuracySec=1s` and the unit `TimeoutStartSec=120`.
    - **Self-session exchange (as shipped):** with `tls13_ok=1`, one malformed request line `X\r\n\r\n` over the verified TLS 1.3 path, under `timeout -k 2 5`. Go net/http answers 400 before any handler runs, so `webhook -verbose` writes no row; bytes flow both ways, so the session counts.
    - **What counts as a session:** the stunnel connection id (the `[<id>]` in `LOG5[<id>]:`) that logged `Service [webhook] accepted connection from <peer>` must also log `Connection <status>: N byte(s) sent to (TLS|SSL), M byte(s) sent to socket` with N > 0 and M > 0, meaning a decrypted request went out and a response came back.
      - `<status>` is any of `closed`, `reset`, `reset/closed` or `closed/reset`, per stunnel `client_run()`. Bytes in both directions, not the close status, prove a decrypted exchange.
      - A connector that rejects the cert never sends application data, so it logs M = 0. These shapes were measured in `vector-terminator-filter.test.toml`.
      - The id is a per-instance sequence number (`logId = sequential`) that restarts with stunnel. Clear the id map at a stunnel startup line, or at a `systemd` `Started` line for the unit inside the window, so ids from before and after a restart are never joined.
    - **Self vs peer:** a peer equal to `$BIND_IP` or loopback counts into `self_sessions`. Every other peer is emitted in `peer_sessions`, with no holder filter in the script: a holder set there would enter `files_hash` and restart stunnel on every holder change. Holder membership is asserted at query time.
    - **Parser self-check:** with `tls13_ok=1`, `self_sessions` must be > 0, because the probe's own exchange produces one. Match the `accepted connection from` and `Connection closed:` substrings only, since the exact wording on the host build is unverified until PR 2a's readback.
    - A `journalctl` failure renders `peer_sessions=err self_sessions=err`, never `none` / `0`.
    - The file is in `webhook_tls_install` `files_hash`, so PR 2a's Leg 2 replaces that resource (pre-cutover, harmless).
35. **(PR 2a)** `apps/web-platform/infra/server.tf` `terraform_data.webhook_tls_install.triggers_replace`: add `reinstall_generation = "1"` (D16). This is a no-SSH, CI-only reinstall lever: a one-line bump PR. Each bump restarts stunnel.
36. **(PR 2b)** `apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh` data plane (D13): after the existing reachability loop passes, `sleep 60`, then require 3 consecutive HTTP 200s about 10 s apart on `deploy-status`. Rewrite the loop comment to say that this proves **liveness after the connector has picked up the new config, not the TLS path**. Only the D12 `peer_sessions` readback proves the TLS path. Add a Guard 1 row: a stubbed curl returning 200 then 502 must red.
37. **(PR 2b)** `.github/workflows/apply-web-platform-infra.yml` (D14):
    - Give the Leg 1 `Terraform apply` step an id (`id: leg1_apply`).
    - Change the `tunnel_verify` step's condition to `if: always() && steps.leg1_apply.outcome != 'skipped' && steps.leg1_apply.outcome != 'cancelled'`.
    - A partial Leg 1 (alert pair rejected after the tunnel config landed) still runs verification, and so do the success-gated steps in between.
    - Pin the condition in the workflow's existing structural test, or in `verify-tunnel-ingress-origin-infradir.test.sh` if that is where the step is pinned. Re-measure the byte ceiling.

### Files to Create

None. Every test addition extends an already-registered suite (D5 Cut).

### Implementation Phases

#### Phase 0: Preconditions (no code)

- **0.1 HARD GATE: the parent files the `:9000` peer fan-out follow-up issue before Phase 1.** Its literal `#N` replaces every "the follow-up issue" in both ledger `does_not_defend` texts, ADR-346, the PR body and the runbook row. The work phase must not start with the number unresolved. Suggested title: "infra(security): TLS for web-host peer deploy fan-out (:9000 deploy-peer / deploy-status) and narrow webhook.service to 127.0.0.1:9000".
  - Body: CTO T5 residual, `ci-deploy.sh` `fan_out_to_peers` + `cat-deploy-state.sh` `_peer_fetch` → `https://<peer>:9443`.
  - Scope, since only web-1 runs the terminator today (`terraform_data.webhook_tls_install` connects to web-1 only):
    - a terminator on every web host (`for_each` over `var.web_hosts`), not only the CA;
    - a fresh-host bootstrap stage that installs the terminator;
    - the silence alert widened from the `soleur-web-platform` pin to an N-host missing-host scalar;
    - `peer_sessions` re-scoped once peer fan-out also arrives on `:9443`, where peers would appear as sessions;
    - then `webhook.service -ip 127.0.0.1`, keeping the `soleur-wait-ready port 9000` gate.
  - Labels `type/security`, `domain/engineering`. Milestone from the roadmap. Ref #13782, #13780.
  - Its number is substituted wherever this plan says "the follow-up issue".
- **0.2 Read-only readback, no production write.** A bare `--grep` also matches `SYSLOG_IDENTIFIER=doppler` rows that quote plan text, so use `scripts/betterstack-query.sh` raw-SQL mode under `doppler run -p soleur -c prd_terraform --`. Use the alert's exact WHERE clause and record each result in `knowledge-base/project/specs/feat-one-shot-13782-webhook-tls-cutover/` for ship to fold in:
  - (a) A split count: `count()`, `countIf(JSONExtractString(raw,'SYSLOG_IDENTIFIER')='webhook-tls-health')`, `groupUniqArray(JSONExtractString(raw,'host_name'))` and `groupUniqArray(JSONType(raw,'message'))`. This confirms the `host_name` value (D5) and whether `message` is a String or an Object; the precedents filter on `JSONType(raw,'message') = 'Object'`, so match whichever is observed.
  - (b) The alert scalar over the last four 900 s windows, expecting 0.
  - (c) The same scalar with an impossible conjunct added, expecting 1.
  - If `host_name` differs, pin the observed value. Quote all three in the PR body.
- **0.3** Re-confirm that #14048, #14049 and #13944 are still open and unmerged. If one merged, rebase first (see Risks).
- **0.4 `:9000` census.** Run `git grep -nE ':9000\b|9000"' -- ':!*.md' ':!knowledge-base/**'` (about 39 files at plan time). Classify every hit as a working step (no persisted file):
  - **must-change** (deploy origin text): tunnel.tf, the verify script, fixtures, the bastion origins and lock, the workflow email line.
  - **must-stay**: peer fan-out in `ci-deploy.sh` / `cat-deploy-state.sh`, `webhook.service` and its readiness gate, stunnel `connect = 127.0.0.1:9000`, and the firewall deny tests.
  - **unclassified**: blocks Phase 2 until resolved.
- **0.5 Fresh web-2 boot failure behaviour (spec-flow G4).** Read the web-host replace job in `apply-web-platform-infra.yml`, plus `fresh-host-boot-trail.sh`. Record in Risk 4:
  - whether the old web-2 is kept until the fresh host's boot trail is green;
  - how a half-booted host recovers (cloud-init does not re-run, so the answer is a re-replace via the workflow);
  - that the host runs without its egress firewall until then.
  - If the old host is NOT kept, file a tracked issue before merge and cite it in Risk 4.
- **0.6 bastion-host-create gate (architecture finding 8).** The new CA var makes `-target=hcloud_server.bastion` pull in `tls_self_signed_cert.webhook_tls` and `tls_private_key.webhook_tls`. Confirm that `bastion-host-create.yml`'s plan gate ignores no-op entries the way `tests/scripts/lib/bastion-host-replace-gate.sh` `out_of_scope` does. If it does not, add a gate test asserting only no-op entries for those two resources.

#### Phase 1: RED — guards first (tests before code)

- 1.1 Extend `verify-tunnel-ingress-origin-infradir.test.sh` with the Guard 1 matrix. It must go RED against the current verify script.
- 1.2 Extend `tunnel-origin-request-types.test.sh` and `tunnel-origin-relative-ingress.test.sh` (RED against the current `tunnel.tf`).
- 1.3 Extend `webhook-tls.test.sh` with the T3n rewrite (Guard 3), the alert rows (Guard 2) and the bastion CA rows (RED).
- 1.4 Extend `bastion-connector.test.sh` with the Guard 4 matrix (RED).

#### Phase 2: GREEN — cutover + gate

- 2.1 `scripts/lib/tunnel-config-read.sh` helper.
- 2.2 `verify-tunnel-ingress-origin.sh` (D2).
- 2.3 `tunnel.tf` (D1 + precondition + comments).
- 2.4 Fixture updates: `argv-bearer-sweep/01`, the infradir `cfg()`, `bastion-origins-holder-swap.test.sh`, `origin-moved.tftest.hcl`.
- 2.5 `terraform validate` in `apps/web-platform/infra/`. Then run `bash apps/web-platform/infra/verify-tunnel-ingress-origin-infradir.test.sh`, `bash apps/web-platform/infra/tunnel-origin-relative-ingress.test.sh`, `bash apps/web-platform/infra/tunnel-origin-request-types.test.sh`, `bash tests/scripts/test-jump-holder-gate.sh`, `bash tests/scripts/test-bastion-host-replace-gate.sh` and `bash tests/scripts/test-argv-bearer-sweep.sh` (the `01-…` file is a sourced fragment, not independently runnable).

#### Phase 3: GREEN — connector parity (bastion, atomic with Phase 2)

- 3.1 `bastion.tf` (origin row, CA var), `bastion-cloud-init.yml` (CA entry), `bastion-connector-origins.lock`.
- 3.2 `bastion-connector.sh` `probe` (D4 a+b).
- 3.3 `bastion.test.sh`, `bastion-connector.test.sh`, `tests/bastion-jump-locals.tftest.hcl` / holder-swap tftests, `terraform-target-parity.test.ts` (`BASTION_TPL_KEYS`), `cloud-init-user-data-size.test.ts`.
- 3.4 Run `bash apps/web-platform/infra/bastion.test.sh`, `bash apps/web-platform/infra/bastion-connector.test.sh` and `bash apps/web-platform/infra/bastion-origins-holder-swap.test.sh`. In `apps/web-platform/infra`, run `terraform test`. Run `bun test plugins/soleur/test/terraform-target-parity.test.ts plugins/soleur/test/cloud-init-user-data-size.test.ts`.

#### Phase 4: GREEN — silence alert + fail-closed boot

- 4.1 `betterstack-logs-alerts.tf` (SQL local, exploration, alert) and the 2 `-target` lines in `apply-web-platform-infra.yml`.
- 4.2 `logs-alert-query-period-ceiling.test.sh` (`EXPECT_BLOCKS`, `MIN_PASSES`), `betterstack-alert-structure.test.sh` floors, `betterstack-log-query.md`.
- 4.3 `soleur-host-bootstrap.sh` `STAGE=webhook_tls_ca` (D3).
- 4.3b PR 2b only: verify-script D13 wait and consecutive-200 change, and workflow D14 `leg1_apply` id and condition.

#### Phase P (precursor PR 2a, before Phase 1 of PR 2b)

- P.1 Branch from `origin/main`. Write Guard 5 RED first, then `peer_sessions` / `self_sessions` GREEN, plus `reinstall_generation = "1"` and the runbook rows.
- P.2 Run `bash apps/web-platform/infra/webhook-tls.test.sh` and `terraform validate`, then ship PR 2a (`Ref #13782`).
- P.3 After merge, confirm the apply is green, then run the raw-SQL readback: `self_sessions>0` with `tls13_ok=1`, and `peer_sessions=none`. Record it in this branch's spec dir. Only then rebase PR 2b on `origin/main`.
- 4.4 Run `bash apps/web-platform/infra/webhook-tls.test.sh`, `bash apps/web-platform/infra/betterstack-alert-structure.test.sh`, `bash apps/web-platform/test/infra/logs-alert-query-period-ceiling.test.sh`, `bash apps/web-platform/test/infra/betterstack-send-failed-alert.test.sh`, `bash apps/web-platform/test/infra/betterstack-send-failed-alert-mutation.test.sh`, `bash apps/web-platform/infra/soleur-host-bootstrap-observability.test.sh` and `bun test plugins/soleur/test/workflow-file-size.test.ts plugins/soleur/test/terraform-target-parity.test.ts`.

#### Phase 5: Records

- 5.1 Edit `model.c4`, run `bash scripts/regenerate-c4-model.sh`, then `bash plugins/soleur/test/c4-count-parity.test.sh` and `cd apps/web-platform && ./node_modules/.bin/vitest run test/c4-canonical-mirror.test.ts` (bun runs no tests under `apps/web-platform`, because its `bunfig.toml` sets `pathIgnorePatterns = ["**"]`).
- 5.2 ADR-346 → `accepted` (D6/D7 facts, run 49059146124, follow-up issue number, rollback recipe). Append a one-line addendum pointer to ADR-343, under the passages describing #13782 as an open plaintext exception, saying the exception was closed by ADR-346. Do not rewrite the historical body.
- 5.3 Ledger (D6, CPO-1, CPO-4). Then run `python3 scripts/lint-encryption-posture.py --repo-sweep`.
- 5.4 Run `bun test plugins/soleur/test/preflight-discoverability-test.test.ts`, then `bash apps/web-platform/infra/web-hosts-generic.test.sh` (expect zero ceiling delta), `python3 scripts/lint-shell-trace-credential-refusal.py --changed --base origin/main` and `python3 scripts/lint-infra-no-human-steps.py`.
- 5.5 **Local vs CI split (host contended, per the brief).**
  - Run locally: the infradir test, `tunnel-origin-*`, `webhook-tls.test.sh`, `bastion-connector.test.sh`, `terraform test -filter=tests/bastion-jump-locals.tftest.hcl`, the two plugin bun files, `betterstack-alert-structure.test.sh` and the ledger lint.
  - Leave to CI: the full `terraform test`, `bastion.test.sh` (2.5k lines, renders templates), `logs-alert-query-period-ceiling.test.sh`, the argv-bearer sweep, and the full bun/vitest shards.
  - The gate is a green CI run on the pushed head.
  - The rollback rehearsal runs only the infradir test and `betterstack-alert-structure.test.sh`.

#### Phase 6: Ship notes (consumed by the ship skill, no operator checklist)

- **PR body:**
  - `Closes #13782`.
  - Quotes run 49059146124 as gating evidence (D7).
  - Names the follow-up issue.
  - States `disclosed_as: not-publicly-claimed`. No feature-tweet and no Release Digest highlight (CPO-2).
- **Do NOT** put `[skip-web-platform-apply]` in the merge commit. The cutover must apply on merge.
- **Post-merge verification is automatic** in the merge's `apply-web-platform-infra.yml` run. Leg 1 is followed by `Verify tunnel ingress origins are live and origin-relative`. The plan's post-merge check reads that step's `ok: live deploy.` / `ok: deploy.<base> answered HTTP 200 on 3 consecutive post-pickup checks (liveness only: ...)` lines, plus a Better Stack readback showing the alert evaluating green (no incident). `soleur:postmerge` reads them.

## Infrastructure (IaC)

### Terraform changes

- **Root:** existing `apps/web-platform/infra/` (R2 backend `soleur-terraform-state`, key `web-platform/terraform.tfstate`).
- **Providers unchanged:** `cloudflare/cloudflare` 4.52.7 (`~> 4.0`), `hashicorp/tls` 4.3.0, `BetterStackHQ/logtail` (existing pin), `hetznercloud/hcloud` 1.63.0.
- **Resources changed or added:**
  - `cloudflare_zero_trust_tunnel_cloudflared_config.web`: in-place update (deploy rule service + `origin_request`).
  - `logtail_exploration.webhook_tls_probe_silent` and `logtail_exploration_alert.webhook_tls_probe_silent`: create.
  - `hcloud_server.bastion`: `user_data` render unchanged while `bastion_tunnel_connector = false` (the committed default). It is not targeted by the per-merge apply.
- **Sensitive variables:** none new. `tls_self_signed_cert.webhook_tls.cert_pem` is public material. No `TF_VAR_*` is minted by an operator (`hr-tf-variable-no-operator-mint-default`).

### Apply path

**(a) Per-merge CI apply.** No host replace is needed.
- Leg 1 updates the tunnel config through the Cloudflare API and creates the alert pair. The verify step runs immediately after.
- PR 2b's Leg 2 replaces nothing for webhook-tls. PR 2b edits neither `soleur-webhook-tls.sh` nor `webhook_tls_install`; both moved to PR 2a (D11). `terraform_data.webhook_tls_ca_web2`'s triggers (`server_id`, `web1_ip`, `ca_sha256`) do not change either.
- PR 2a's Leg 2 does replace `webhook_tls_install` and restarts stunnel. That is harmless pre-cutover: only the health probe uses `:9443`, and a failed Doppler fetch turns Leg 2 red (`WEBHOOK_TLS_INSTALL_NOT_READY … exit 1`).

**Second production mutation on merge:** `web-platform-release.yml` also fires on merge (its `path_filter` is `apps/web-platform/`, and this diff edits files there). Its deploy POSTs through `deploy.<base>`, the route being flipped, before or after Leg 1.
- Either origin serves, so the ordering is not load-bearing.
- The release deploy's outcome is a second data-plane witness. A release-deploy failure after Leg 1 is triaged as Guard 1's 502 row.
- The PR body's first line states that this merge mutates production twice: the infra apply and a release deploy.

**Downtime:** 0 ms expected for the Leg 1 route flip. cloudflared applies a remote config push without restarting, and the new origin has been listening and verified since run 49059146124.

**Blast radius if wrong:**
- `deploy.` returns 502. Releases and `/hooks/infra-config` are blocked.
- `ssh.` and `registry.` keep serving: separate rules and separate origins.
- The revert lands through the Cloudflare API, not through `deploy.`, which is the recovery line already in `verify-tunnel-ingress-origin.sh:279`.

**Rollback (CPO-6), proven structurally:**
- **The recipe is a partial revert.** It reverts the `tunnel.tf` hunk, the verify-script/lib hunks and their fixtures, the bastion origin row and lock, this PR's `why=no_tls_origin` hunk in `bastion-connector.sh` with its test rows, and the ledger/ADR/C4 hunks. It keeps the `webhook_tls_probe_silent` pair and the bootstrap fail-closed in place, and pauses `webhook_tls_peer_absent` (`paused = true`). It keeps that resource and its `-target` lines: deleting them would orphan it, or need `[ack-destroy]`, and an orphaned alert pages forever once no `:9443` sessions exist (review round 2, R2). PR 2a (`peer_sessions`, `reinstall_generation`) is not reverted. The D14 verify gate stays. Because the revert drops D13, it also restores the job timeout and mutex sums, removes the D13 parity term, its tests and the rationale addendum, restores the postmerge watch bound, and flips Guard 2b to expect `paused = true`; the rehearsed branch carries all of these, so use it rather than re-deriving the recipe.
  - Re-landing the cutover sets `paused = false` and returns Guard 2b to expect it (a `git revert` of the revert does both).
  - A full revert would delete the alert under a target-scoped apply. That is a silent no-op that orphans the resource in state.
  - It would also restore the fail-open bootstrap.
- **Rehearsed in the work phase**, and re-cut after review as one commit on the PR head (`revert-13782-cutover-partial`; rehearsal in the spec dir's `work-verification.md` §5.5, the final re-cut's SHA, parent and results in the PR body). It is re-cut whenever the PR head moves. Main squash-merges, so after merge move only that commit with the fetch, tree check, `rebase --onto` and `--force-with-lease` push in the ADR-346 Rollback recipe.
- The recipe is copied into the ADR-346 outcome line.
- **Expected side effect:** merging the revert also fires `web-platform-release.yml`, whose deploy may POST to the broken `deploy.` before the revert's Leg 1 lands. One spurious release failure is expected and is not a second incident. The recovery bound is one apply run (about 10-20 min from revert merge).
- `cloudflare_zero_trust_tunnel_cloudflared_config.web` has no dependency on any SSH resource or on `deploy.` reachability (D7).
- The verify step's non-zero exit is the abort signal, and `notify-apply-failure` emails it.

### Host fan-out

This PR adds or edits no SSH `terraform_data` provisioner. The trust-anchor fan-out per connector-capable host:

| Host | Has `/etc/soleur/webhook-tls-ca.pem` | Class |
|---|---|---|
| web-1 (`soleur-web-platform`) | Yes, via `terraform_data.webhook_tls_install` (PR 1) | `twin` (PR 1). Relevant only if web-1's legacy cloudflared ever runs as a stray. |
| web-2 (sole holder) | Yes, via `terraform_data.webhook_tls_ca_web2` (PR 1, Leg 2 green, run 49059146124) | `twin` (PR 1) |
| Fresh web host | Yes, via `soleur-host-bootstrap.sh` `STAGE=webhook_tls_ca`, now fail-closed (D3), before `cloudflared service install` | `birth-covered` (PR 1 + this PR) |
| bastion (not a holder) | On birth only when it is a holder, via `bastion_webhook_tls_ca_b64` + `probe` gate (D4) | `role-only` today. Holder activation is a `bastion-host-replace`, which births it with the CA. |

### Distinctness / drift safeguards

- `dev != prd`: untouched, no Supabase or dev surface.
- No `depends_on` from the tunnel config to SSH resources (D7).
- The bastion off-render is byte-identical (render test, D4).
- `tls_self_signed_cert.webhook_tls` keeps `prevent_destroy` + `ignore_changes = [ip_addresses]`. The new bastion reference only reads it.
- `scheduled-terraform-drift.yml` sees no new drift. The alert is created by the same merge's apply, and the bastion render is unchanged.

### Vendor-tier reality check

- **Better Stack:** one more `logtail_exploration_alert` on the existing free-tier team email, with the paid-tier `escalation_target` ternary copied from `egress_gw_probe_silent`. `query_period = 900` is the API ceiling.
- **Cloudflare Zero Trust:** `origin_request.ca_pool` / `no_tls_verify` / `connect_timeout` / `keep_alive_timeout` are in provider 4.52.7. Verified by schema dump.

## Architecture Decision (ADR/C4)

### ADR

**Amend ADR-346 to `status: accepted`.** It already records the decision: the stunnel4 sidecar, the isolated Doppler project, and the 2-PR expand-contract.

**Additions:**
- The final `origin_request` set and why no Host/SNI override is used (D1, Go evidence).
- The bastion probe gate (D4).
- The `webhook_tls_probe_silent` alert (D5).
- Run 49059146124 as Stage-1 evidence.
- The follow-up issue for the `:9000` residual.

**No new ADR:** this PR introduces no new decision beyond ADR-346. The ordinal stays provisional until the ADR-Ordinal Collision Gate at ship.

### C4 views

All three model files were read. The model.c4 hits are at `:427-428` and `:880`. `views.c4` / `spec.c4` carry no origin text.

**Enumeration:**

| Category | Elements | Already modeled? |
|---|---|---|
| External human actors | founder/operator (no change), CI as `github` | Yes |
| External systems | `cloudflare` (tunnel edge), `betterstack` (new alert, same edge as the existing `vector -> betterstack` logs path), `doppler` (unchanged in this PR) | Yes |
| Containers / data stores | `platform.infra.tunnel`, `platform.infra.hetzner` (web-1 stunnel4 sidecar is a host daemon inside it, like `soleur-inngest-tls`), `platform.infra.bastion` | Yes |

**Relationship changes:**
- `tunnel -> hetzner`: the deploy route is now TLS 1.3 to `:9443` with a pinned CA.
- Tunnel container description: same change.

**Counts:** no counted cardinality moves. No provisioner, monitor, heartbeat or workflow is added. `c4-count-parity.test.sh` must stay 13/13.

**Change:** a prose edit to the tunnel container description and the `tunnel -> hetzner` edge in `model.c4`, `model.likec4.json` regenerated, then the three C4 tests are run.

### Sequencing

ADR-346 flips to `accepted` in this PR. The live config flips minutes later in Leg 1, and that window is accepted under T4/D6 (`not-publicly-claimed`). There is no later slice: the `:9000` peer fan-out belongs to the follow-up issue, which ADR-346 names as out of scope (T5).

## Observability

```yaml
liveness_signal:
  what: "soleur-webhook-tls-health.timer on web-1 emits SOLEUR_WEBHOOK_TLS_HEALTH every 5m (journald SYSLOG_IDENTIFIER=webhook-tls-health -> Vector Source 4 -> Better Stack Logs); NEW logtail_exploration_alert.webhook_tls_probe_silent pages when web-1 emits zero such rows in a 900s window (ADR-218 inverted missing-host scalar); refusals keep paging via the existing monitor_send_failed"
  cadence: "emitter 5m; webhook_tls_probe_silent check_period 300s / query_period 900s; post-apply verify on every apply-web-platform-infra.yml run"
  alert_target: "Better Stack team email (escalation_target betteruptime_policy.uptime when var.betterstack_paid_tier) for webhook_tls_probe_silent and monitor_send_failed; GitHub Actions ::error:: + notify-apply-failure email for the verify step"
  configured_in: "apps/web-platform/infra/betterstack-logs-alerts.tf (logtail_exploration_alert.webhook_tls_probe_silent, monitor_send_failed); apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh; .github/workflows/apply-web-platform-infra.yml (step Verify tunnel ingress origins are live and origin-relative)"

error_reporting:
  destination: "Better Stack Logs source (Vector prd) for host telemetry; Sentry boot-stage events (soleur-host-bootstrap.sh EXIT trap, level fatal, tags stage=webhook_tls_ca failed_file=webhook-tls-ca.pem) for fresh-boot CA failures; Sentry bastion boot stage tunnel_connector_probe warning (detail why=no_ca|bad_ca|tls_unverified) for bastion; GitHub Actions run log for the cutover"
  fail_loud: "verify-tunnel-ingress-origin.sh exits non-zero with ::error::live deploy. ingress service is ... / ::error::live deploy. originRequest caPool ... / ::error::deploy.<base>/hooks/deploy-status returned HTTP <code> after the ingress pin — the pinned origin <web-1>:9443 is NOT serving"

failure_modes:
  - mode: "Cutover applied but the connector cannot verify the origin (CA missing on the connector, Go verify reject) -> deploy. 502"
    detection: "Layer 6 (synchronous workflow-run log): verify-tunnel-ingress-origin.sh data-plane check gets non-200 from https://deploy.<base>/hooks/deploy-status and prints the :9443 ::error:: line immediately after Leg 1"
    alert_route: "apply-web-platform-infra.yml failure -> notify-apply-failure email; recovery = revert PR (applies via Cloudflare API)"
  - mode: "Connector rejects the remote config and keeps serving the old http://…:9000 rule (webhook.service still binds 0.0.0.0:9000), so the API read-back and deploy-status 200 both pass — false green (D9)"
    detection: "Layer 3 (Vector journald shipper -> Better Stack Logs): SOLEUR_WEBHOOK_TLS_HEALTH peer_sessions=<ip>:<n> counts completed stunnel sessions (bytes both ways) per non-self peer each 5m, shipped by PR 2a; the post-merge AC10 readback requires every connector-holder IP in var.tunnel_connector_holders to appear with n>0 after the post-pickup verify"
    alert_route: "postmerge readback failure -> revert PR (applies via Cloudflare API) and #13782 reopened"
  - mode: "Live Cloudflare config drifts from tunnel.tf (caPool removed, noTLSVerify true, Host/SNI override added, second deploy. rule)"
    detection: "Layer 6 (synchronous workflow-run log): verify-tunnel-ingress-origin.sh tunnel_config_route_origin_request assertions over every deploy. rule on every apply run"
    alert_route: "apply-web-platform-infra.yml failure -> notify-apply-failure email"
  - mode: "Health emitter on web-1 goes silent (timer stopped, Vector stalled, host down)"
    detection: "Layer 3 (Vector journald shipper -> Better Stack Logs): webhook_tls_probe_silent value = 1 - distinct(host_name) over anchored SOLEUR_WEBHOOK_TLS_HEALTH rows from host_name=soleur-web-platform in 900s; treat_as_zero keeps a fully dark window firing"
    alert_route: "logtail_exploration_alert.webhook_tls_probe_silent (Better Stack team email / paid-tier policy)"
  - mode: "Terminator unhealthy (listener down, TLS 1.3 fail, TLS 1.2 accepted, cert mismatch, < 90 days to expiry)"
    detection: "Layer 3 (Vector journald shipper -> Better Stack Logs): SOLEUR_WEBHOOK_TLS_REFUSED user.crit rows (PR 1 emit_refusal)"
    alert_route: "logtail_exploration_alert.monitor_send_failed (existing)"
  - mode: "Fresh web host cannot obtain or validate WEBHOOK_TLS_CA"
    detection: "Layer 2 (Sentry boot-stage event from soleur-host-bootstrap.sh EXIT trap): level fatal, stage=webhook_tls_ca, failed_file=webhook-tls-ca.pem; boot halts before cloudflared install so the host never serves a broken route"
    alert_route: "Sentry boot-stage alerting + web-host-replace workflow fresh-boot trail (fresh-host-boot-trail.sh)"
  - mode: "Bastion becomes a holder without a valid CA or verified :9443 handshake"
    detection: "Layer 2 (Sentry boot-stage event from bastion-cloud-init runcmd): tunnel_connector_probe warning with detail why=no_ca|bad_ca|tls_unverified; soleur-cloudflared.service is left stopped"
    alert_route: "Sentry (bastion boot stage) + scheduled-inngest-health.yml Cloudflare Tunnel connector census (#6425, ADR-114 I1; verified present at plan time) reporting the holder count not met"

logs:
  where: "web-1 journald SYSLOG_IDENTIFIER=webhook-tls-health and stunnel4 ERR/WARN/CRIT -> Vector -> Better Stack Logs; apply-web-platform-infra.yml run logs; Sentry boot-stage events"
  retention: "Better Stack Logs source retention (30d); GitHub Actions logs 90d; web-1 journald persistent (256M cap)"

discoverability_test:
  command: "bash scripts/betterstack-query.sh --since 30m --grep SOLEUR_WEBHOOK_TLS_HEALTH --limit 3"
  expected_output: "SOLEUR_WEBHOOK_TLS_HEALTH"
  credentials_required: "Doppler soleur/prd_terraform BETTERSTACK_QUERY_HOST / BETTERSTACK_QUERY_USERNAME / BETTERSTACK_QUERY_PASSWORD (scripts/betterstack-query.sh) — the terminator lives on private-network web-1 and its liveness is only exported through Vector to Better Stack Logs; no unauthenticated public endpoint exposes it (deploy.soleur.ai itself is CF-Access-gated)"
```

## Encryption Posture

```yaml
at_rest: []   # no new persistent store in PR 2 (Doppler soleur-webhook-tls/prd was ledgered with PR 1's resources; unchanged)
in_transit:
  - connection: "deploy.soleur.ai -> web-1 webhook (stunnel4 :9443 -> :9000)"
    enforced_at: "apps/web-platform/infra/tunnel.tf (deploy ingress_rule: service https://<web-1 private_ip>:9443, origin_request ca_pool=/etc/soleur/webhook-tls-ca.pem, no_tls_verify=false); apps/web-platform/infra/webhook-tls.conf.tmpl (sslVersionMin = TLSv1.3); apps/web-platform/infra/soleur-webhook-tls.service; apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh (live caPool/noTLSVerify read-back); apps/web-platform/infra/hooks.json.tmpl (payload-hmac-sha256)"
    tls: "TLS 1.3 only on the final 10.0.1.0/24 hop (stunnel4 sslVersionMin = TLSv1.3, TLS 1.2 refused — measured legC_rc=35 / tls12_rc=1 in run 49059146124); runner<->CF edge TLS 1.2+; CF edge<->connector PQ-strict TLS 1.3"
    cert_verification: "on"
    does_not_defend: "host root or root-equivalent User=deploy on web-1 (key in tmpfs, token in /etc/default/webhook-tls-doppler); a reader of the R2 Terraform state holding the private key with a 10.0.1.0/24 position; any 10.0.1.0/24 sibling opening TCP to :9443 (no source-IP allowlist; HMAC still gates every route); classical X25519 HNDL on the final hop until Ubuntu 26.04 / OpenSSL 3.5+ (#13777/#13778); cleartext web-host peer deploy fan-out still on :9000 (ci-deploy.sh deploy-peer, cat-deploy-state.sh deploy-status) tracked by the follow-up issue; a compromised connector host (web-2 or bastion) seeing plaintext after TLS termination at cloudflared"
    disclosed_as: "not-publicly-claimed"
# No `exception` block: cert_verification is on and nothing is plaintext on this connection.
# The PQC gap is carried in the ledger as pqc_kex "classical-exception" + pqc_exception {tracking_issue "#13778", expires_on "2027-03-06"} (D6).
```

## Guard Contract

### Sibling ledger row (CPO-1) — drafted text

Row `"web-2 cloudflared connector -> Cloudflare edge"`: `pqc_kex` stays `hybrid-mlkem`, and only `does_not_defend` changes. Its new value is:

> "a compromised connector host (web-2) seeing request plaintext after cloudflared terminates the edge tunnel; the connector->origin hop is now TLS 1.3 to web-1 stunnel4 :9443 with a pinned CA (see row `deploy.soleur.ai -> web-1 webhook (stunnel4 :9443 -> :9000)`), but web-host peer deploy fan-out remains cleartext on :9000 until #N"

`#N` is the Phase 0.1 issue.

### Guard 1 — `deploy-tls-live-readback` (`verify-tunnel-ingress-origin.sh` + `tunnel_config_route_origin_request`)

**Property.** After every apply, every live Cloudflare ingress rule whose hostname starts with `deploy.` has:
- service exactly `https://<web-1 private_ip>:9443`
- `caPool` exactly `/etc/soleur/webhook-tls-ca.pem`
- `noTLSVerify` absent or `false`
- `originServerName` and `httpHostHeader` absent or empty

Otherwise the apply fails.

**Assembly.**
- **Chokepoint:** the single credentialed read `tunnel_config_read` → `$CFG_JSON` (`scripts/lib/tunnel-config-read.sh`). Every rule reaches the guard through `.result.config.ingress[]`, filtered by `startswith("deploy.")` inside the two helpers.
- **Population:** every member of that array. It is not an enumeration of today's single rule: a second `deploy.` rule anywhere in the array is joined into the compared string.
- **Callers:** `verify-tunnel-ingress-origin.sh` is the only consumer of the new `tunnel_config_route_origin_request`. `jump-holder-gate.sh` sources the lib and calls `tunnel_config_read` and `tunnel_config_route_services` (route `ssh`), never the new helper.

**Mutation matrix** (fixtures in `verify-tunnel-ingress-origin-infradir.test.sh`):

| # | Mutation | Expected |
|---|---|---|
| 1 | Deploy rule `service` back to `http://<ip>:9000`, still carrying `originRequest.caPool` | RED (service row) |
| 2 | `originRequest.caPool` removed, or set to `/etc/soleur/other.pem` | RED |
| 3 | `originRequest.noTLSVerify: true` | RED |
| 4 | `originRequest.originServerName: "deploy.soleur.ai"` or `httpHostHeader: "deploy.soleur.ai"` | RED |
| 5 | A compliant first `deploy.` rule plus a second `deploy.soleur.ai` rule without `caPool` (second member) | RED |
| 6 | Guard's own dispatch: the TLS-check block runs zero checks (`n_tls_checked == 0`, e.g. the helper renamed so the loop body is skipped) | RED (non-vacuity floor) |

**Harness rows:**

| # | Edit | Expected |
|---|---|---|
| H1 | Suite edit: the `cfg()` fixture is stubbed to always emit the canonical deploy rule, ignoring its mutation argument | Rows 2-5 must go RED. The harness asserts that each mutated fixture's JSON differs from the canonical one before running it. |
| H2 | Must-PASS non-canonical: `noTLSVerify: false` explicitly present (instead of omitempty), extra unrelated `originRequest.connectTimeout`, rules reordered | PASS |
| H3 | Revert parity is covered by the Apply path rollback rehearsal (scratch-worktree partial revert + battery), not by a test-only env switch in the production script | Rehearsal result recorded in the spec dir |

**Anchor.** The expected `caPool` literal lives in the verify script. The same literal lives independently in `tunnel.tf`, pinned by `tunnel-origin-request-types.test.sh`. A weakening must edit both files and both tests, and the live Cloudflare read-back is outside the commit.

### Guard 2 — `webhook-tls-probe-silent-shape` (`webhook-tls.test.sh`, structural)

**Property.** Exactly one `logtail_exploration` and one `logtail_exploration_alert` named `webhook_tls_probe_silent` exist, and they would fire on silence of web-1's health emitter. That means:
- The SQL counts missing hosts, floored at 0.
- It filters `SYSLOG_IDENTIFIER = 'webhook-tls-health'` AND `host_name = 'soleur-web-platform'` AND an anchored `startsWith(…, 'SOLEUR_WEBHOOK_TLS_HEALTH ')`.
- The alert uses `operator = "higher_than"`, `value = 0`, `query_period = 900`, `on_missing_data = "treat_as_zero"`.
- Both resources are in the Leg-1 `-target` list.

**Assembly.**
- `betterstack-logs-alerts.tf` is parsed comment-stripped, every resource block of the two logtail types, with the SQL resolved through its `local.*` indirection.
- `apply-web-platform-infra.yml` Leg-1 `-target` lines.
- Cross-checked by the existing `betterstack-alert-structure.test.sh` census, which covers `REQUIRED_ATTRS` for every alert.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `operator = "lower_than"` or `on_missing_data = "trigger"` (the ADR-218-banned shape) | RED |
| 2 | Drop the `host_name` conjunct, or drop the `startsWith(…, 'SOLEUR_WEBHOOK_TLS_HEALTH ')` anchor | RED. The anchor's purpose: `soleur-webhook-tls.sh` emits `SOLEUR_WEBHOOK_TLS_REFUSED` under the same `LOG_TAG`, so an unanchored SQL counts a refusal-only window as alive. The fixture is a window holding only `SOLEUR_WEBHOOK_TLS_REFUSED` rows from soleur-web-platform, and it must give value 1. |
| 3 | Remove `greatest(…, 0)` or the `toInt64` casts (unsigned wrap) | RED |
| 4 | Delete the `-target=logtail_exploration_alert.webhook_tls_probe_silent` line | RED |
| 5 | Guard's own dispatch: zero `webhook_tls_probe_silent` blocks found | RED (floor `== 2`) |
| 6 | Second member: a second alert named `webhook_tls_probe_silent_dup` that is compliant, while the first is mutated per row 1 | RED (the check quantifies every matching block) |

**Harness rows:**

| # | Edit | Expected |
|---|---|---|
| H1 | Must-PASS non-canonical: SQL whitespace and line breaks reflowed (the `replace(trimspace(...))` normalizer), attribute order shuffled | PASS |
| H2 | Suite edit: the extractor returns an empty SQL string | The suite reds on its own "SQL non-empty" precondition, not silently passing every `contains` check. |

**Anchor.** The `-target` line lives in a different file (the workflow), and the per-merge apply only creates what is targeted. A mutation that deletes both the resource and its target still reds row 5.

### Guard 3 — `bootstrap-webhook-tls-ca-fail-closed` (`webhook-tls.test.sh` T3n)

**Property.** No fresh web host proceeds past `STAGE=webhook_tls_ca` unless `/etc/soleur/webhook-tls-ca.pem` exists, is non-empty, and passes `checkend`. There is no failure branch that continues without `exit 1`.

**Assembly.**
- The `STAGE=webhook_tls_ca` block of `soleur-host-bootstrap.sh`, from `STAGE=webhook_tls_ca;` to the next `STAGE=`, comment-stripped.
- **Every branch** of its `if/elif/else` chains and every `case` arm. This is the single chokepoint between the CA fetch and `cloudflared service install` (`cloud-init.yml:576` → `:609-610`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Re-introduce an `elif … ; then _sentry_emit …` branch with no `exit 1` | RED |
| 2 | Removed in review (Q2): the post-condition it guarded was deleted | — |
| 3 | Replace `else exit 1` with `else :` | RED |
| 4 | Guard's own dispatch: the stage block is not found (STAGE renamed) | RED |
| 5 | Second member: a second `case` arm added after the first that swallows an error class (`*) WTLS_B64="" ;;` then fall-through to success) | RED |

**Harness rows:**

| # | Edit | Expected |
|---|---|---|
| H1 | Must-PASS non-canonical: extra comment lines and blank lines inside the block, retry count 3 → 4 | PASS |
| H2 | Suite edit: the stage-block regex is made to match an empty string | RED via the "block non-empty / contains `install -D -m 0644`" precondition |

**Anchor.** ADR-346 (b) records fail-closed in a separate reviewed file. The test pins text, and the property is restated in the ADR.

### Guard 5 — `webhook-tls-peer-sessions` (`webhook-tls.test.sh`, D12; ships in PR 2a)

**Property.** A peer IP appears in `peer_sessions` with n > 0 only when one stunnel connection `[id]` both accepted that non-self, non-loopback peer and closed with bytes sent in both directions. `self_sessions` counts the same for self and loopback. Both fields render `err`, never `none` / `0`, on a journal read failure. This is the only signal that tells "the connector moved to :9443" apart from "the connector kept serving the old :9000 rule" (false green, D9).

**Assembly.**
- `soleur-webhook-tls.sh` runs under its real `set` options, so a zero-match `grep -c` or `pipefail` must not abort the health line, nor the `emit_refusal` path that shares the script.
- It runs in a sandbox with `journalctl`, `logger`, `openssl`, `ss` and `systemctl` shimmed. The shimmed `journalctl` prints a synthesized multi-connection fixture with interleaved `[id]`s; the shimmed `logger` captures the emitted line.
- Every connection id in the window is considered.

**Mutation matrix:**

| # | Mutation (fixture or code) | Expected |
|---|---|---|
| 1 | Fixture: only self and loopback peers, all with completed sessions | `peer_sessions=none`, `self_sessions>0` (must-FAIL row for the false green) |
| 2 | Fixture: peer `10.0.1.12` accepted, then `Connection reset: 0 byte(s) sent to TLS, 0 byte(s) sent to socket` (handshake rejected) | not counted; reds if counted on accept alone |
| 2b | Fixture: peer `10.0.1.12` session with bytes both ways but closing as `Connection reset/closed: …` | counted; reds if only the literal `closed` status is matched |
| 2c | Fixture: a stunnel restart line inside the window, with id `[1]` reused before and after (accept from self before, close with bytes after) | not joined across the restart |
| 3 | Code: the self-IP exclusion is removed | Row 1 reds |
| 4 | Shimmed `journalctl` exits non-zero | `err` in both fields (reds if `none` / `0`) |
| 5 | Second member: a completed self session, then two completed `10.0.1.12` sessions and one completed `10.0.1.70` session, interleaved ids | `peer_sessions=10.0.1.12:2,10.0.1.70:1` (reds if only the first id is inspected or ids are mis-correlated) |
| 6 | Guard's own dispatch: the parser matches nothing (wording changed) while `tls13_ok=1` | `self_sessions=0`, and the suite reds on the self-check |

**Harness rows:**

| # | Edit | Expected |
|---|---|---|
| H1 | Must-PASS non-canonical: an extra `Service [webhook] connected remote server from 127.0.0.1` line, IPv6-mapped loopback, and reordered lines within one id | Counted correctly |
| H2 | Suite edit: the `logger` shim captures nothing | Suite reds on its own "captured line non-empty" precondition |

**Anchor.** PR 2a's live `self_sessions>0` readback validates the parser against the host's real stunnel output, outside the commit. The PR 2b post-merge AC10 readback consumes `peer_sessions` live from Better Stack.

### Guard 4 — `bastion-connector-ca-probe`### Guard 4 — `bastion-connector-ca-probe` (`bastion-connector.test.sh`)

**Property.** `bastion-connector.sh probe` exits non-zero, which leaves `soleur-cloudflared.service` stopped, unless the CA file is valid AND every `:9443` origin row in the bastion nft output chain completes a TLS 1.3 handshake verified against that CA.

**Assembly.**
- The origin rows are parsed from `/etc/soleur/bastion-nftables.conf` (the single `skuid cloudflared … tcp dport { … }` rule the probe already reads).
- The CA check runs once.
- The handshake runs per `:9443` row. The loop covers every parsed row, not the first.

**Mutation matrix** (shimmed `openssl` / `setpriv`):

| # | Mutation | Expected |
|---|---|---|
| 1 | CA file absent | RED (`why=no_ca`) |
| 2 | CA file with two certificates, or `CA:TRUE`, or expired (shim `-checkend` rc=1) | RED (`why=bad_ca`) |
| 3 | `s_client` verify fails for the `:9443` origin | RED (`why=tls_unverified`) |
| 4 | Second member: two `:9443` rows, the first verifies and the second fails | RED |
| 5 | Guard's own dispatch: no `:9443` row present while the deploy origin should be one (nft rows parsed empty) | RED (`why=no_origins`, existing) |

**Harness rows:**

| # | Edit | Expected |
|---|---|---|
| H1 | Must-PASS: valid CA, one `:9443` row verifying, plus a `:22` and `:5000` row (TCP only) | PASS (prints `ok`) |
| H2 | Suite edit: the `openssl` shim always exits 0 | Row 3 must still RED, because the shim is driven per-row by a fixture file. The suite asserts the shim saw the expected `-verify_ip <ip>` argv. |

**Anchor.**
- The `:9443` origin set is derived from the same nft rule the connector's egress actually enforces. That rule is rendered from `local.bastion_connector_origins`, which `bastion-connector-origins.lock` and the tftests hold equal.
- A weakening of the probe alone cannot pass Guard 4's per-row assertions.
- The whole path matters only once a bastion holder flip happens, which is a separate reviewed PR.

## Downtime & Cutover

**Offline-inducing operation:** the Leg 1 in-place update of `cloudflare_zero_trust_tunnel_cloudflared_config.web`. It changes the `deploy.` route's origin on the sole serving connector (web-2).
- **Surface affected:** `deploy.soleur.ai`, the deploy control plane used by releases and `push-infra-config`. It does not carry end-user traffic.
- The other ingress rules (`ssh.`, `registry.`, catch-all) are byte-identical in the pushed config.

**Zero-downtime path, the default here, by construction (expand-contract):**
1. **Expand (PR 1, done):** the new origin `<web-1>:9443` was staged live and verified from the connector (run 49059146124: `legA=403`, TLS 1.2 refused, verify-fail on a withheld CA). It has served health probes every 5 min since.
2. **Precursor (PR 2a):** `peer_sessions` / `self_sessions` and `reinstall_generation` ship. PR 2a's only stunnel restart happens while `deploy.` does not use `:9443`, so it has zero user effect.
3. **Contract (PR 2b):** a single remote-config push. cloudflared applies it as an atomic proxy swap (`orchestrator.updateIngress` → `proxy.Store`), with no connector restart and no tunnel reconnect.
   - The old origin `:9000` stays bound throughout. That is deliberate: the T5 follow-up retires it later.
   - At every instant, whichever config the connector holds, its origin is serving.
   - If the push is rejected (e.g. a CA load failure), the connector keeps the old, still-serving config. That is a false-green risk, not an outage, and D12/D13/AC10 cover it.
   - The verify step's waits add up to 125 s, so the apply job's `timeout-minutes` goes from 59 to 61 (review Q7).
4. **Rollback:** the partial revert re-points at `:9000`, which never stopped serving. It applies through the Cloudflare API, independent of `deploy.` reachability.

**Per-stage verification and rollback:**

| Stage | Verification | Rollback |
|---|---|---|
| Phase 0.2 | raw-SQL replay (host pin, scalar 0/1) | n/a (read-only) |
| PR 2a merge | Leg 2 `WEBHOOK_TLS_INSTALL_OK`; `self_sessions>0`, `peer_sessions=none` | revert PR 2a (health field only) |
| PR 2b Leg 1 | verify step: config read-back + post-pickup 3×200 (D13), runs even on a partial Leg 1 (D14) | partial revert per Rollback recipe |
| PR 2b post-merge | AC10a release witness; AC10 `peer_sessions` has every holder IP n>0 | partial revert; #13782 reopened |

**Residual downtime accepted:** none planned. The one undocumented edge is requests already in flight on the swapped-out proxy at the instant of the swap: source closes `proxyShutdownC` after the swap, and in-flight handling was not found.
- **Bound:** at most one in-flight deploy-hook request. The release workflow's `deploy-status` poll loops `STATUS_POLL_MAX_ATTEMPTS`, but whether its initial deploy POST retries is unverified. A dropped POST surfaces as a release failure (AC10a), and re-running the release recovers it.
- **No maintenance window is needed.** Do not merge while a release deploy is mid-flight on `deploy.`. AC10a records the coincident release outcome.
- **Sign-off:** CPO (plan time) under the `single-user incident` threshold.

## Network-Outage Deep-Dive

| Layer | Status | Artifact |
|---|---|---|
| L3 firewall allow-list | verified | Public `:9000`/`:9443` denied (`firewall-9000-deny.test.sh` `DENIED_PORTS = (9000, 9443)`). The connector reaches `<web-1>:9443` over the 10.0.1.0/24 private network (run 49059146124 `legA=403` from web-2). The bastion's nft output rule is contracted to `:9443` in this PR (Guard 4). PR 2a's Leg 2 provisioner reaches web-1 through the same CI apply path that ran green for PR 1's Leg 2. |
| L3 DNS / routing | verified | `deploy.soleur.ai` is a tunnel hostname (CNAME to the tunnel, unchanged). The origin is a private IP literal (no DNS). Private routing was proven by the same run. |
| L7 TLS | verified | stunnel `sslVersionMin = TLSv1.3`; served cert SHA equals the CA SHA (`served_sha256=cert_sha256` in Better Stack rows). Go verifies the IP SAN with no SNI (source plus the CTO's Docker run). `ca_pool` is read once per config apply (`LoadOriginCA`). |
| L7 application | verified | `webhook.service` still binds `0.0.0.0:9000`; stunnel `connect = 127.0.0.1:9000`; every hook is HMAC-gated (`hooks.json.tmpl`). The verify step's `deploy-status` 200 (with HMAC) is the end-to-end proof. |

Gaps to close before implementation: none beyond the plan's Phase 0 / PR 2a readbacks.

## Open Questions

- Should a future PR ship cloudflared's `cloudflared_orchestration_config_version` gauge, or read the API `connections` `config_version`, as a per-connector applied-version signal? It would detect a rejected config directly instead of inferring it from `peer_sessions`. It is not needed for #13782, and is noted for the T5 follow-up issue body.
- The exact peer-address format in stunnel 5.72's `accepted connection from` line (`ip:port` vs other) is unverified. PR 2a's `self_sessions>0` readback settles it before PR 2b depends on it.

## Alternative Approaches Considered

| Option | Decision |
|---|---|
| Brief's `origin_request` (`http_host_header = "deploy.soleur.ai"`, `keep_alive_timeout = "90s"`) | **Rejected (D1, CTO):** a Host/SNI override risks verification failure against the IP-SAN-only cert (Go evidence). `"90s"` vs the provider's `1m30s` spelling risks a perpetual diff. |
| Union of brief + archived attributes (`tls_timeout`, `no_happy_eyeballs`) | **Rejected (D1):** both are no-ops here (10 s default; IPv4 literal). |
| Inline jq in the verify script | **Rejected (D2):** that would be a second parser of the credentialed read (T5 one-parser principle). |
| Keep the 404 discriminator with a Sentry error then `exit 1` | **Rejected (D3):** the EXIT trap already emits a fatal event with `stage`/`failed_file`. |
| Bastion fetches the CA from Doppler at boot | **Rejected:** the bastion holds no Doppler token by design. The templatefile var is public material and keeps the off-render byte-identical. |
| No bastion probe change (c) | **Rejected (D4):** once bastion is a second connector, the post-apply HTTP check hits a random replica (ADR-114). |
| New `webhook-tls-alert.test.sh` | **Rejected (D5):** registry churn for no isolation benefit. |
| Dual `:9000` + `:9443` rows in bastion origins (expand-contract on bastion too) | **Rejected:** bastion is not a holder, so there is nothing to keep serving. Contracting directly keeps the lock honest. |
| A third PR for ledger/ADR | **Rejected (T4).** |
| Migrating peer fan-out in this PR | **Rejected (T5):** it goes to the follow-up issue. |

## Open Code-Review Overlap

Five open code-review issues match planned files:

- **#12784** (anchor `inngest_luks_wrong_volume` needles, `betterstack-logs-alerts.tf`): **Acknowledge.** It is a different alert. The new SQL already anchors both sides (`startsWith(…, 'SOLEUR_WEBHOOK_TLS_HEALTH ')` plus a field-isolated `SYSLOG_IDENTIFIER`).
- **#13854** (pin every graded apply line, `terraform-target-parity.test.ts`): **Acknowledge.** This PR only adds a template key and two `-target` lines. #13854's R1/R2 concern graded `terraform apply … tfplan` lines in host-creating jobs, which this PR does not touch.
- **#8735, #8487, #7942** (`infra-validation.yml`): **Acknowledge.** They matched because the archived plan named `infra-validation.yml`. This plan does not edit it (D5 Cut).

## User-Brand Impact

- **If this lands broken, the user experiences:** a stalled product. `deploy.soleur.ai` returns 502, so web-platform releases, security hotfixes and `/hooks/infra-config` remediation on web-1 are blocked until the revert applies. A user-facing bug on app.soleur.ai stays unpatched for that window.
- **Inngest recovery is blind while `deploy.` is down:** the Inngest watchdog (`scheduled-inngest-health.yml`, its `deploy.soleur.ai/hooks/inngest-liveness` call), its automatic dispatch of `restart-inngest-server.yml`, that restart workflow itself (its `/hooks/deploy`, `/hooks/deploy-status` and `/hooks/inngest-liveness` calls), and the reminder re-arm hook (`scripts/cutover-inngest.sh`, `BASE="https://deploy.soleur.ai/hooks"`, `inngest-rearm-reminders`) all go through `deploy.soleur.ai`. A real Inngest outage during a `deploy.` outage is classed `probe_unavailable` ("liveness probe path unavailable") and is not restarted. Recovery is the same partial revert.
- **If this leaks, the user's data is exposed via:**
  - **Status quo, which this PR closes:** a passive observer on `10.0.1.0/24` reads base64 Doppler `prd` tokens (Supabase service-role, workspace credentials) from plain-HTTP `/hooks/infra-config`.
  - **Regression vector:** a mis-set `no_tls_verify = true` or dropped `ca_pool` would silently restore MITM-ability on that hop while the ledger claims `cert_verification: "on"`. The live read-back (Guard 1) exists so that this cannot happen silently.
- **Brand-survival threshold:** `single-user incident`.
- **Threshold decision (challengeable):** one leaked `prd` token from `/hooks/infra-config` exposes every user's workspace and database credentials on the first breach. That is not an aggregate pattern.
- **Sign-off:** `requires_cpo_signoff: true`. CPO agent (2026-12-13) returned APPROVED WITH CONDITIONS (CPO-4/5/6 folded in; CPO-1/2 satisfied). `soleur:engineering:review:user-impact-reviewer` runs at review time.

**Artifact and vector pairs for review cross-check:**
- **502 on `deploy.`** → Guard 1 data-plane row + revert path.
- **Silent verification-off** → Guard 1 rows 2-5.
- **Fresh web-2 without CA serving a broken route** → Guard 3.
- **Bastion holder without CA** → Guard 4.
- **Dark emitter** → Guard 2.
- **Double container swap when a reset deploy POST is re-run after a lever bump** → runbook "No-SSH reinstall" constraint 4 (read live deploy-status first) + AC6b procedure.
- **PR 2b merging before PR 2a** → a merge-order lock in PR 2b's `webhook-tls.test.sh` fails unless `reinstall_generation` sits in `webhook_tls_install.triggers_replace`, so PR 2b cannot pass CI until it is rebased on a main holding PR 2a.
- **(PR 2a) Merge restarts stunnel** → harmless pre-cutover (deploys use `:9000`); Downtime step 2.
- **(PR 2a) Probe exchange against the production webhook every 5 minutes** → a malformed request line answered 400 before any handler (CTO round 2, Q3), bounded `timeout -k 2 5`.
- **(PR 2a) Health run outliving its timeout** → `TimeoutStartSec=120` covers 40 s of bounded probes plus two unbounded `systemctl` calls (Q4).
- **(PR 2a) `peer_sessions` false positive or negative deciding ship or revert** → AC10's valid-read, traffic and 35-minute rules; `err` never reads as `none`.
- **Post-cutover reinstall ending `WEBHOOK_TLS_INSTALL_NOT_READY`, or red with neither marker after stunnel restarted (a failed post-ready handshake; health rows show `tls13_ok=0`)** → `:9443` stays down and every release fails until fixed, which would block a security hotfix. Recovery: the revert PR restores the `:9000` route through the Cloudflare API alone (Rollback recipe), so deploys resume without the terminator.
- **`webhook_tls_peer_absent` (review Q1, R3) false or missed page** → a false page when no `deploy.` request arrives in the window, or after a holder swap until the new holder's connector serves (the runbook entry: re-read later, never revert on `err` or on no traffic); a missed page while any one of several holders still reaches `:9443` (R3 residual), when the evaluator errors (`treat_as_zero`), or on a forged health row or another process on a holder's IP (ledger `does_not_defend`); paused on a revert, and re-landing must unpause it (ADR-346 Rollback).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | [issue #13782] "Terminate TLS (with verified origin certificate on `cloudflared` ingress `originRequest`, or move `webhook.service` behind an encrypted transport) so `deploy.soleur.ai -> web-1 webhook (:9000)` no longer traverses `10.0.1.0/24` in plain HTTP." | Files to Edit 1-7 (tunnel.tf flip, verify gate), Phase 2 | mapped |
| 2 | [issue #13782] "Update `scripts/encryption-posture-ledger.json` to flip `cert_verification: \"on\"` and remove the plaintext `exception` block." | Files to Edit 28, Phase 5.3 | mapped |
| 3 | [issue #13782] "Re-evaluate before `expires_on: 2027-03-06` or immediately if any non-Jikigai host joins `10.0.1.0/24`." | This PR lands 2026-12-13, ahead of the date; the exception is removed (Files to Edit 28) | mapped |
| 4 | [brief] "Flip apps/web-platform/infra/tunnel.tf deploy.soleur.ai origin to `https://${var.web_hosts[\"web-1\"].private_ip}:9443` with `origin_request` (`ca_pool = \"/etc/soleur/webhook-tls-ca.pem\"`, `no_tls_verify = false`, `http_host_header = \"deploy.soleur.ai\"`, `keep_alive_timeout = \"90s\"`)." | Files to Edit 1 | mapped — with the attribute set adjusted by CTO ruling D1 (Host override dropped, `1m30s` spelling, `connect_timeout` added); see Research Reconciliation |
| 5 | [brief] "Extend apps/web-platform/infra/verify-tunnel-ingress-origin.sh + tests for the new `https://...:9443` + `ca_pool` shape." | Files to Edit 2-5 (real path `infra/scripts/`) | mapped |
| 6 | [brief] "Land bastion.tf / bastion-connector CA delivery & verification atomically." | Files to Edit 8-18, Phase 3 | mapped |
| 7 | [brief] "Add ADR-218 `webhook_tls_probe_silent` deadman alert (`higher_than 0` / `900s`) and tighten soleur-host-bootstrap.sh STAGE=webhook_tls_ca from PR 1 pre-cutover fail-open to strict fail-closed on missing WEBHOOK_TLS_CA." | Files to Edit 19-25, Phase 4 | mapped |
| 8 | [brief] "Update C4 (`model.c4` + `model.likec4.json`), flip ADR-346 to `status: accepted`, update `scripts/encryption-posture-ledger.json` (both `deploy.soleur.ai -> web-1 webhook` with PR 1's green Leg 2 `gh:run` ID 49059146124, `cert_verification: \"on\"`, `min_tls_version: \"1.3\"`, `pqc_kex: \"classical-exception\"` tracking `#13778`, `disclosed_as: \"not-publicly-claimed\"`, AND sibling `\"web-2 cloudflared connector -> Cloudflare edge\"` `does_not_defend` per CPO-1)." | Files to Edit 26-28, Phase 5 | mapped (run ID carried in `pqc_evidence`, since `gh:run` is not a schema token) |
| 9 | [brief] "File the tracked follow-up issue for `:9000` peer fan-out TLS migration (`ci-deploy.sh` / `cat-deploy-state.sh` -> `:9443` + narrowing `webhook.service` to `127.0.0.1:9000`). Do NOT emit a feature-tweet or public security claim (CPO-2). (Planning only names this; the parent files it.)" | Phase 0.1 (named; parent files), Phase 6 PR-body rule | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `tunnel.tf`, `tunnel-origin-request-types.test.sh`, `tunnel-origin-relative-ingress.test.sh` | asks 1, 4 | asked |
| `verify-tunnel-ingress-origin.sh`, `scripts/lib/tunnel-config-read.sh`, `verify-tunnel-ingress-origin-infradir.test.sh`, `argv-bearer-sweep/01-controls-stages-2-4-s2a-backup.sh` | ask 5 | asked |
| `bastion.tf`, `bastion-cloud-init.yml`, `bastion-connector.sh`, `bastion-connector-origins.lock`, bastion tests/tftests, `BASTION_TPL_KEYS`, `cloud-init-user-data-size.test.ts` | ask 6 | asked |
| `betterstack-logs-alerts.tf`, `apply-web-platform-infra.yml` `-target` lines, `logs-alert-query-period-ceiling.test.sh`, `betterstack-alert-structure.test.sh`, `betterstack-log-query.md` | ask 7 ("Add ADR-218 `webhook_tls_probe_silent` deadman alert") | asked |
| `soleur-host-bootstrap.sh`, `webhook-tls.test.sh` | ask 7 ("tighten soleur-host-bootstrap.sh STAGE=webhook_tls_ca ... to strict fail-closed") | asked |
| `model.c4`, `model.likec4.json`, ADR-346, ledger | asks 2, 8 | asked |
| Precondition `trimprefix("https://")` + bastion-holder tftest | — | inferred — justification: without it every plan with bastion as a holder fails (`tunnel.tf:189-191`); CTO D1 condition |
| `origin-moved.tftest.hcl`, `bastion-origins-holder-swap.test.sh` fixture updates | — | inferred — justification: they pin the old `http://…:9000` line shape; CI reds otherwise |
| `web-hosts-generic.test.sh` (only if a delta is measured) | — | inferred — justification: zero-headroom `IP_CEIL`/`KEY_CEIL` ratchet enforced in CI |
| (PR 2a) `soleur-webhook-tls.sh` `peer_sessions` / `self_sessions` + `reinstall_generation` + Guard 5; (PR 2b) verify D13 wait plus consecutive 200s, workflow D14 condition, AC10 TLS-path readback | — | inferred — justification: ask 2 flips the ledger to `cert_verification: "on"`, which is only true if the connector actually traverses :9443. CTO D9/D12/D13/D14 found no existing signal that tells this apart from the still-open :9000 path, and D11 sequences the probe change ahead of the cutover |
| Phase 0.2 Better Stack readback | — | inferred — justification: CTO D5 condition; a wrong `host_name` pin false-pages |

### Split Assessment

- **Subsystems touched:** 6 roots — `apps/web-platform`, `scripts`, `tests`, `plugins/soleur`, `knowledge-base`, `.github`.
- **Planned files:**
  - **PR 2a:** 4 files: `soleur-webhook-tls.sh`, `server.tf` (`reinstall_generation`), `webhook-tls.test.sh` and the runbook.
  - **PR 2b:** about 36 (Files to Edit items 1-33, 36 and 37, plus the generated `model.likec4.json`).
  - Both also get the pipeline-written spec, tasks and session-state files. 0 created.
  - Estimated changed lines: about 120 (PR 2a) and about 650 (PR 2b), mostly test fixtures and mutation rows.
- **Thresholds:** `>= 4` subsystem roots OR `> 25` planned files OR `> 800` estimated lines. PR 2b crosses two of the three.
- **Recommendation: two PRs (CTO D11), with no further split of PR 2b.**
  - **PR 2a** is split out only because editing the health probe forces a stunnel restart that must not happen after the cutover, and because it gives a parser-proven baseline.
  - **PR 2b** stays atomic by construction:
    - The `tunnel.tf` precondition binds `local.bastion_connector_origins` to `local.tunnel_origin_deploy`, so the bastion origin row must move in the same commit.
    - The ledger and ADR flips must describe the same commit that flips the route (D6 condition: one revertable change set).
    - The verify gate must change with the route, or the merge's own apply reds.
    - Only the silence alert and the bootstrap tightening are separable. Splitting them out would leave the cutover without its dead-man (P4), or leave fresh hosts fail-open after the cutover (P3). That is the exact ordering the brief and ADR-346 (b)/(d) put in this PR.

## Acceptance Criteria

### Pre-merge

- [x] **AC1 (cutover shape):**
  - `tunnel.tf` renders the deploy rule as `service = local.tunnel_origin_deploy` with `tunnel_origin_deploy = "https://${var.web_hosts["web-1"].private_ip}:9443"`.
  - It has `origin_request { ca_pool = "/etc/soleur/webhook-tls-ca.pem", no_tls_verify = false, connect_timeout = "5s", keep_alive_timeout = "1m30s" }`, with no `http_host_header` or `origin_server_name`.
  - The bastion precondition uses `trimprefix(local.tunnel_origin_deploy, "https://")`.
  - `terraform validate` passes.
  - `tunnel-origin-request-types.test.sh` and `tunnel-origin-relative-ingress.test.sh` pass.
- [ ] **AC2 (live gate):**
  - `verify-tunnel-ingress-origin.sh` expects `https://${WEB1_IP}:9443` and, via `tunnel_config_route_origin_request` over every `deploy.` rule, asserts `caPool` exact, `noTLSVerify` absent-or-false, and `originServerName` / `httpHostHeader` absent-or-empty.
  - `verify-tunnel-ingress-origin-infradir.test.sh` passes with every Guard 1 row RED on mutation and its must-PASS rows green.
  - `test-jump-holder-gate.sh`, `test-bastion-host-replace-gate.sh` and `tests/scripts/test-argv-bearer-sweep.sh` pass.
- [ ] **AC3 (bastion parity):**
  - `bastion_connector_origins` and `bastion-connector-origins.lock` carry `10.0.1.10:9443` (no `:9000` row).
  - The connector-on render writes `/etc/soleur/webhook-tls-ca.pem` (`encoding: b64`, `0644 root:root`). The off-render is byte-identical to the render at `git merge-base origin/main HEAD`. This is asserted by a `bastion.test.sh` row that renders both the merge-base and HEAD templatefile inputs with the connector off and `cmp`s them.
  - `bastion-connector.sh probe` enforces the Guard 4 matrix.
  - These pass: `bastion.test.sh`, `bastion-connector.test.sh`, `bastion-origins-holder-swap.test.sh`, `terraform test` (incl. a bastion-holder precondition run), `terraform-target-parity.test.ts` (`BASTION_TPL_KEYS`) and `cloud-init-user-data-size.test.ts`.
- [ ] **AC4 (silence alert):**
  - `webhook_tls_probe_silent` exploration and alert exist with the Guard 2 property and appear in the Leg-1 `-target` list.
  - These pass: `webhook-tls.test.sh`, `betterstack-alert-structure.test.sh`, `betterstack-send-failed-alert-mutation.test.sh` (M17 `== 24`), `logs-alert-query-period-ceiling.test.sh` (`EXPECT_BLOCKS=24`), `workflow-file-size.test.ts` and `terraform-target-parity.test.ts`.
  - The Phase 0.2 readback confirming `host_name` is quoted in the PR body.
- [x] **AC5 (fail-closed boot):**
  - `STAGE=webhook_tls_ca` contains no `WTLS_ABSENT`, no fail-open emit and no 404 arm.
  - Every failure path in the stage reaches `exit 1`. The cert is checked once, with `-checkend 86400`, before the `install -D` (no post-condition after it; review Q2).
  - `webhook-tls.test.sh` T3n (Guard 3) and `soleur-host-bootstrap-observability.test.sh` pass.
- [ ] **AC5b (PR 2a precondition, D11/D12):**
  - PR 2a is merged and its apply is green.
  - A raw-SQL readback, recorded in the spec dir, from `host_name=soleur-web-platform`: take rows with `dt >= T + 17 min`, where T is the later of `WEBHOOK_TLS_INSTALL_OK` and `WEBHOOK_TLS_WEB2_VERIFY_OK` in the PR 2a apply log (INSTALL_OK alone when the web-2 marker is absent; CTO round 3). The first 3 consecutive such rows all show `tls13_ok=1`, a numeric `self_sessions>=2` and `peer_sessions=none` (CTO 2026-12-13, round 2).
  - The same window shows no `SYSLOG_IDENTIFIER='webhook'` rows at a 5-minute rhythm, so the probe's malformed request writes no rows (Q3). If such rows do appear, record the row volume as a quota decision in `vector.toml` instead.
  - PR 2b is rebased on a main that contains PR 2a.
- [x] **AC5c (verify strength and partial-Leg-1, D13/D14):**
  - `verify-tunnel-ingress-origin.sh` waits 60 s after the reachability loop and requires 3 consecutive 200s; the 200-then-502 Guard 1 row passes.
  - `tunnel_verify`'s `if:` is `always() && steps.leg1_apply.outcome != 'skipped' && steps.leg1_apply.outcome != 'cancelled'`.
- [x] **AC6 (records):**
  - `model.c4` deploy prose names `https://…:9443` with stunnel4 TLS 1.3 + pinned CA.
  - `model.likec4.json` is regenerated.
  - `c4-count-parity.test.sh` passes 13/13, and `c4-canonical-mirror.test.ts` passes under vitest. It is the test that loads the regenerated `model.likec4.json` via `LikeC4Model.create`.
  - ADR-346 has `status: accepted` with run 49059146124 and the follow-up issue number.
- [x] **AC7 (ledger):**
  - The primary row is renamed to `deploy.soleur.ai -> web-1 webhook (stunnel4 :9443 -> :9000)`.
  - It has `cert_verification: "on"`, `min_tls_version: "1.3"`, `pqc_kex: "classical-exception"`, `pqc_exception.tracking_issue: "#13778"` with `expires_on <= 2027-03-13`, and no `exception` block.
  - `pqc_evidence` cites run 49059146124.
  - `does_not_defend` names the `:9000` peer fan-out residual with the literal follow-up `#N` (CPO-4). `git grep -n 'the follow-up issue' scripts/encryption-posture-ledger.json` returns nothing. `disclosed_as: "not-publicly-claimed"` is set.
  - The sibling web-2 row's `does_not_defend` points at the follow-up issue and its `pqc_kex` is still `hybrid-mlkem`.
  - `python3 scripts/lint-encryption-posture.py --repo-sweep` exits 0.
- [ ] **AC8 (hygiene):**
  - `web-hosts-generic.test.sh` passes (expected zero ceiling delta).
  - `python3 scripts/lint-shell-trace-credential-refusal.py --changed --base origin/main` and `python3 scripts/lint-infra-no-human-steps.py` exit 0.
  - `shellcheck apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh scripts/lib/tunnel-config-read.sh apps/web-platform/infra/bastion-connector.sh apps/web-platform/infra/soleur-host-bootstrap.sh apps/web-platform/infra/soleur-webhook-tls.sh` exits 0.
- [ ] **AC9 (PR body):**
  - `Closes #13782` appears on its own body line, not in the title (operator's brief). The CTO recommends `Ref #13782` plus closing after the AC10 readback instead. That is recorded as a user-challenge in `decision-challenges.md` for the operator to decide at ship; the default is `Closes`.
  - Run 49059146124 is quoted as gating evidence, and the follow-up issue is linked.
  - No `[skip-web-platform-apply]`.
  - No feature-tweet, no public security claim, and no label that routes the PR into changelog or release-announce highlights (CPO-2).
  - The body's first line says that the merge mutates production twice: the infra apply and a `web-platform-release.yml` deploy.

### Post-merge (automatic, read from the merge's `apply-web-platform-infra.yml` run; no SSH, no manual step)

- [ ] **AC5d (no carried-over restart):** PR 2b's `terraform plan` (CI plan output) shows no action on `terraform_data.webhook_tls_install`. If it does (a taint from a failed PR 2a provisioner, or a trigger change since), re-run PR 2a's apply until green before merging PR 2b.
- [x] **AC6b (post-cutover reinstall procedure):** the runbook's `reinstall_generation` section gains the step-by-step post-cutover procedure, meeting the four constraints PR 2a recorded there, plus a sixth that treats a red run with neither marker and `tls13_ok=0` health rows like `NOT_READY` (revert per the Rollback recipe, never a blind re-bump), plus a fifth: the bump's own merge starts a release that nothing serializes with Leg 2, so the procedure either serializes that release's deploy behind Leg 2 or accepts the race explicitly with constraint 4 as the recovery. AC10's span, traffic and holder rules move into the runbook's `peer_sessions` section with it (PR 2a deliberately left them out). Before re-running a failed deploy, it reads the live state with the no-SSH GET in `postmerge/references/deploy-status-debugging.md`.
- [x] **AC6c (ADR-346 amendment):** ADR-346 records D12 (on-host session counting from the local journal, and why it differs from inngest-tls's ship-and-filter approach) and D16 (the `reinstall_generation` lever, retired at web-1 de-pet #6964), alongside its flip to accepted. It also records the PR 2a (#14086) / PR 2b (#14073) split, and that the readback depends on stunnel's per-connection NOTICE lines staying in the local journal (Decision item 4's "dropped at source" covers shipping only; a later `debug = warning` would zero both counts).
- [ ] **AC11 (TLS-path alert, review Q1):** the `webhook_tls_peer_absent` exploration and alert pair exists and is in the Leg 1 `-target` list. Its tests include must-FAIL rows for a missing holder IP and an IP prefix collision.
- [ ] **AC10a (release witness):** `gh run list --workflow web-platform-release.yml --commit <merge-sha> --json conclusion,databaseId` shows `success`. A failure after Leg 1 is triaged as Guard 1's 502 row: run the verify step log read below, then the revert.
- [ ] **AC10:**
  - The verify step prints `ok: live deploy. ingress service == https://<web-1 private_ip>:9443`, the `caPool` / `noTLSVerify` / `originServerName` / `httpHostHeader` `ok:` lines, and `ok: deploy.<base> answered HTTP 200 on 3 consecutive post-pickup checks (liveness only: ...)`.
  - Re-run the Phase 0.2 (b) read-only SQL replay. Expected: the scalar is `0` for the last two 900 s windows. "Not in incident" alone is not evidence, because a stuck-0 evaluator also looks not-firing.
  - Verify-step lines: `gh run view <apply-run-id> --log | grep -cE 'ok: live deploy\. ingress service == https://|ok: deploy\..* answered HTTP 200 on 3 consecutive post-pickup checks'` returns at least 2.
  - **TLS-path proof (D12):** never use a bare `--grep`. Doppler rows quote this plan, which contains literal `peer_sessions=` text. Use `scripts/betterstack-query.sh` raw-SQL mode under `doppler run -p soleur -c prd_terraform --` with:
    - `JSONExtractString(raw,'SYSLOG_IDENTIFIER')='webhook-tls-health'`
    - the `host_name` pin from Phase 0.2
    - `dt > <verify step end timestamp from the run>`
    - extract `peer_sessions=(\S+)`
  - **Precondition:** the committed `var.tunnel_connector_holders` is exactly one web host, not `web-1`, and does not contain `bastion`. Any other holder set needs a fresh AC10 ruling before merge (the edge picks the connector per request, so per-holder traffic cannot be forced).
  - **Rows:** `V < dt <= V + 35 min`, where V is the verify step's end, and `dt > X + 17 min` for the end X of any run that replaced `terraform_data.webhook_tls_ca_web2`.
  - **Valid read:** at least 6 rows, every row with `tls13_ok=1` and a numeric `self_sessions>=1`, and qualifying `deploy.` traffic in the span followed by at least two health rows dated at least 9 minutes after it ended (cloudflared's ~90 s idle keepalive delays the close stunnel logs; the next read can come one period plus a slow run later). Qualifying traffic: the verify step's post-pickup curls; a `scheduled-inngest-health.yml` run whose log shows a request reached a connector, read with the value-anchored grep in the runbook `betterstack-log-query.md` §"`peer_sessions` and `self_sessions`" (a bare phrase matches the step script GitHub echoes into every log; a 000, a 403 or a 530 alone does not count); or a release whose POST-to-last-poll time is 9 minutes or less (a longer reused connection may never close inside one row's window).
  - **PASS:** the private IP of every committed holder appears with n > 0 in at least one row (the union across rows; counts are per-row 16-minute windows and never added).
  - **REVERT:** a valid read in which a holder IP is absent from every row → revert PR (partial, per the Rollback recipe), and #13782 is reopened.
  - **Not a verdict:** a holder set outside the precondition; fewer than 6 rows is the silence path (`webhook_tls_probe_silent` runbook). A row with `self_sessions=0` or `err` makes the read invalid: re-read, never revert. Suspect the parser or journal path only per the runbook's two-consecutive-rows rule (both `tls13_ok=1` and `self_sessions=0`; the 20000-line read cap is a third cause the row cannot show), or on `err`. No `deploy.` traffic in the span: `gh workflow run scheduled-inngest-health.yml` and re-read.
  - If the verify step reds, the remedy is the revert PR (applies through the Cloudflare API).

## Domain Review

**Domains relevant:** Engineering, Product.

### Engineering (CTO)

**Status:** reviewed.
**Assessment:** CTO agent, 2026-12-13, rulings D1-D16 (D9/D10 answered the Phase 4.5 advisor consult; D11-D16 answered the plan-review panel), persisted in `knowledge-base/project/specs/feat-one-shot-13782-webhook-tls-cutover/decision-challenges.md`.
- **Key conditions:** the `trimprefix("https://")` precondition with a bastion-holder tftest; no `depends_on` from the tunnel config to SSH resources; run 49059146124 quoted in the PR body; the ledger change in the same revertable change set.
- **Go evidence:** Go accepts the leaf as its own root and verifies the IP SAN without SNI. It fails when the TLS name is `deploy.soleur.ai`.
- **Prior rulings:** T1-T5 (2026-12-12) are carried forward unchanged.

### Product/UX Gate

**Tier:** none. No UI-surface file is in Files to Edit or Files to Create, so no `.pen` wireframe is required. The CPO participates as the single-user-incident sign-off seat.
**Decision:** reviewed.
**Agents invoked:** `soleur:product:cpo`.
**Skipped specialists:** none.
**Pencil available:** N/A (no UI surface).

#### Findings

CPO: APPROVED WITH CONDITIONS.
- **CPO-1:** the sibling row's `does_not_defend` is rewritten to point at the follow-up issue, not deleted.
- **CPO-2:** no feature-tweet and no Release Digest highlight. Keep `disclosed_as: "not-publicly-claimed"`. Merge promptly.
- **CPO-4:** keep the `:9000` peer fan-out residual in the primary row's `does_not_defend`, citing the follow-up issue.
- **CPO-5:** this plan records CPO-1/2, User-Brand Impact and the follow-up issue.
- **CPO-6:** rollback is confirmed structurally (Apply path), and the verify step is the abort signal.

Marketing, Legal, Finance, Sales, Ops and Support have no implications: no public claim, no new vendor, no cost change. The PR 1 plan verified the legal registers clean (`article-30-register.md` does not claim private-network TLS).

### GDPR / Compliance Gate (plan Phase 2.7)

**This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**

- **Invoked because:** trigger (b), the `single-user incident` threshold. The canonical regulated-path regex matches **0** of the 29 planned files. None sit under `supabase/migrations/`, `lib/auth/`, a server auth file, `app/api/`, or `*.sql`.
- **v1 checks — no findings:**
  - `GDPR-Art-6`, `GDPR-Art-5e`, `GDPR-Art-17`, `GDPR-Art-17-caller` and `GDPR-Art-9`: no schema, column, table or FK change.
  - `GDPR-Chapter-V`: no new vendor, env var or SDK. Better Stack, Cloudflare, Doppler and Hetzner are existing processors.
- **Suggestion (Art. 32(1)(a), data-in-transit T-layer):** this PR is a positive Art. 32 control. It encrypts a private-network hop that carries processor credentials. Keep `disclosed_as: "not-publicly-claimed"`, so no new transparency or Art. 13 statement is implied, and leave `article-30-register.md` unchanged (the PR 1 plan verified it makes no private-network TLS claim).
- **Critical findings:** none, so no escalation flow is needed.

## Test Scenarios

- **T1 (unit, infradir):** given a synthesized Cloudflare config whose deploy rule is `https://10.0.1.12:9443` with `caPool`, verify passes and prints `ok: live deploy. ingress service == https://10.0.1.12:9443` and the TLS `ok:` lines. Each Guard 1 mutation reds with its `::error::` text.
- **T2 (unit, static):** `tunnel-origin-request-types.test.sh` and `tunnel-origin-relative-ingress.test.sh` accept the new `tunnel.tf`. They red on a bare-integer `keep_alive_timeout`, a missing `ca_pool`, `no_tls_verify = true`, or a present `http_host_header`.
- **T3 (tftest):** with `tunnel_connector_holders = ["web-2", "bastion"]`, the tunnel precondition accepts the `https://` origin (the lock holds `10.0.1.10:9443`). `origin-moved` (`:9001`) is refused.
- **T4 (unit):** `bastion-connector.test.sh` covers the Guard 4 matrix plus must-PASS.
- **T5 (render):** the bastion off-render is byte-identical before and after. The connector-on render contains the `webhook-tls-ca.pem` entry and stays under the cap (`bastion.test.sh` BUDGET, `cloud-init-user-data-size.test.ts`).
- **T6 (unit, static):** the `webhook-tls.test.sh` T3n rewrite and the alert rows (Guards 2/3).
- **T7 (unit):** `logs-alert-query-period-ceiling.test.sh` (24 blocks), `betterstack-alert-structure.test.sh`, `betterstack-send-failed-alert.test.sh` all pass.
- **T8 (integration, automatic post-merge, no manual step):** the merge's `apply-web-platform-infra.yml` Leg 1 applies, and the verify step prints `ok: live deploy. ingress service == https://<web-1>:9443`, the `caPool` / `noTLSVerify` `ok:` lines, and `ok: deploy.<base> answered HTTP 200 on 3 consecutive post-pickup checks (liveness only: ...)`. The Phase 0.2 (b)/(c) SQL replay, re-run post-merge, returns 0 on live windows and 1 with the impossible conjunct. every holder IP appears in `peer_sessions` with n > 0 (AC10).
- **Regression:** `soleur-host-bootstrap-observability.test.sh` keeps its `soleur-wait-ready port 9000` assertion, because `webhook.service` still binds `:9000`. `firewall-9000-deny.test.sh` is unchanged and green.

## Risks & Mitigations

1. **Merge conflicts with #14048 / #14049 / #13944** (#12867 jump-holder epic, a different scope):
   - **Overlap:** they edit `tunnel.tf` (`local.jump_holder`, `:41`, which is different lines from `:51`/`:82-86`/`:189`), `verify-tunnel-ingress-origin-infradir.test.sh` (the J-rows that embed the deploy `ok:` line `http://10.0.1.12:9000`), `web-hosts-generic.test.sh` (`IP_CEIL` / `KEY_CEIL` comments and values), `bastion.test.sh`, and `plugins/soleur/test/terraform-target-parity.test.ts` (the `feat-12867-*` branches add about 195 lines there; this PR edits `BASTION_TPL_KEYS`). Do not merge on the same day as #14048: if it lands first, this merge's Leg 2 would be the first SSH apply through the bastion jump.
   - **Mitigation:** rebase on whichever lands first. The J2/J3 rows' `ok: live deploy.` expectation must take this PR's `https://…:9443` text. Ceiling values are re-measured after rebase, never hand-merged.
   - **Interaction:** if #14048 moves the jump holder to bastion, the F15 precondition requires the holder to be web-1 or bastion. That is independent of the deploy origin, so no semantic conflict.
2. **Go/cloudflared verification surprise:** mitigated by the CTO's Go evidence (D8), the post-apply verify, and the partial revert per the Rollback recipe (pre-pushed revert branch), applied through the Cloudflare API.
3. **A `ca_pool` load failure rejects the whole ingress update on a connector without the CA (source-read, deepen pass).** `ingress.StartOrigins` starts every rule and returns on the first error. `tlsconfig.LoadOriginCA` errors on a missing or unreadable path. `updateIngress` does not commit the version on error, so the connector keeps serving the previous config, including the old `:9000` deploy rule. web-2 has the CA (run 49059146124), fresh hosts fail closed before cloudflared (D3), and the bastion is probe-gated (D4). A present-but-garbage PEM is accepted at apply time and fails per request, which D13's post-pickup 502 catches.
4. **Fresh-boot fail-closed raises a Doppler-outage-during-boot cost on EVERY fresh web host, not just web-2:** `STAGE=webhook_tls_ca` runs regardless of connector role. An `exit 1` there skips every later stage for the instance's life: cloudflared install, the webhook binary, the `:9000` readiness gate, the monitors, and the container egress firewall. This is accepted (ADR-346 (b), D3). The 3-try retry bounds it.
   - **Phase 0.5 finding (`phase-0-2-readback.md`, item 0.5):** `hcloud_server.web` has no `create_before_destroy`, and the replace workflow destroys before it creates, so the old web-2 is NOT kept during a replace. A replacement that fails `STAGE=webhook_tls_ca` exits 1 before cloudflared starts. The boot trail records the fatal stage event, and recovery is another web-host replace.
   - **Accepted residual:** a Doppler outage during a web-2 replace leaves the new host with no connector. If no other connector is live, `deploy.`, `ssh.` and `registry.` go dark until a re-replace succeeds. The F8 `connector-guard` refuses to replace the sole live connector, so this needs a replace that runs while no other connector is live. No issue is filed (a deviation from 0.5's instruction): the fail-closed boot is ADR-346 (b)'s requirement (D3), so the cost is accepted, not deferred.
5. **Image bake after a bootstrap edit:** `host_scripts_content_hash` covers `soleur-host-bootstrap.sh`, so a `web-host-replace` must use a release image baked after this merge. This is the standard path for any bootstrap edit (PR 1 precedent), and the release pipeline bakes on merge.
6. **`IP_CEIL` / `KEY_CEIL` zero-headroom ratchets:** the `:9000` → `:9443` edits keep literal counts. New prose uses `<web-1 private_ip>`. `web-hosts-generic.test.sh` is run before push.
7. **ADR-346 ordinal:** settled. `ADR-346-private-network-tls-termination-for-deploy-webhook.md` is on `origin/main` (merged with PR 1), and ADR-347 is a different topic. This PR amends it in place; no new ordinal is needed.
8. **False green while `:9000` stays open (advisor consult, D9):** a connector that rejects the remote config keeps the old plaintext rule, and every pre-merge check still passes. Mitigation: the `peer_sessions` discriminator (Guard 5, shipped and parser-proven in PR 2a), the D13 post-pickup verify, and the mandatory post-merge readback (AC10). The T5 follow-up, narrowing `webhook.service` to `127.0.0.1:9000`, is the long-term control: once it lands, the old path fails closed.
9. **Leg 2 re-install on web-1:** removed from PR 2b by D11. The only restart happens in PR 2a, before the cutover, where it is harmless. Future `reinstall_generation` bumps restart stunnel, so bump only while `deploy.` is idle.
10. **`host_name` pin wrong:** a wrong pin fails loud (the alert fires immediately post-apply), never silent. Phase 0.2's readback prevents it.

## Sharp Edges

- **Empty `## User-Brand Impact` fails deepen-plan.** A plan whose `## User-Brand Impact` section is empty, holds only stub text, or omits the threshold fails `deepen-plan` Phase 4.6. This plan fills it; keep it filled through edits.
- **Never put the hostname into the TLS name.** No `http_host_header` and no `origin_server_name` on the deploy rule. The cert is IP-SAN-only, and Go fails verification when the name is `deploy.soleur.ai` (D1).
- **Duration strings, not integers.** Provider v4 duration attributes are Go duration **strings**. Write `"5s"` and `"1m30s"`; a bare `90` coerces and reads back `0s` (#6357/#6511).
- **Fixtures that embed the deploy origin text break silently.** The infradir `cfg()`, `argv-bearer-sweep/01`, the holder-swap `sed`, and `origin-moved.tftest.hcl` all embed it. Grep `9000` across `apps/web-platform/infra/*.test.sh`, `apps/web-platform/infra/tests/`, `tests/scripts/` and `plugins/soleur/test/` before pushing. The `:9000` hits that must stay (peer fan-out, `webhook.service` readiness, firewall) are listed in Research Insights.
- **`STAGE=assert` runs before the CA stage.** Never add a CA assertion there.
- **Never match only `Connection closed:` in the `peer_sessions` parser.** stunnel emits `closed`, `reset`, `reset/closed` or `closed/reset`, and older builds say `sent to SSL`. Count bytes in both directions, and reset the id map on a stunnel restart.
- **A missing `ca_pool` file silently keeps the OLD config on that connector.** The rejection lives in cloudflared's journal, which is not shipped. Only `peer_sessions` and the post-pickup verify surface it.
- **Re-measure the ceilings after any rebase onto the #12867 PRs.** `IP_CEIL` / `KEY_CEIL` are hard values; do not hand-merge them.

## References

- **Issue and parent:** issue #13782; epic #13780. Related: #13778, #13777, #6441, #12867.
- **PR 1:** #14027. Merge `7ac9e53f8b8a8764af6e8a111d040f1de248078c`. Runs 49038748556 (Leg 1), 49059146124 (Leg 2 green), 49038971029 (deploy-arm v0.438.5).
- **Archived PR 1 plan:** `knowledge-base/project/plans/archive/20261212-155016-2026-12-12-feat-13782-webhook-tls-plan.md`.
- **Prior rulings:** `knowledge-base/project/specs/archive/20261212-155016-feat-one-shot-13782-webhook-tls/decision-challenges.md` (T1-T5).
- **This PR's rulings:** `knowledge-base/project/specs/feat-one-shot-13782-webhook-tls-cutover/decision-challenges.md` (D1-D8, CPO).
- **ADRs:** ADR-346, ADR-114, ADR-218, ADR-140, ADR-343, ADR-231, ADR-294.
- **PR 1 learning:** `knowledge-base/project/learnings/infrastructure/2026-12-12-webhook-tls-stunnel-cutover-staging-and-guard-traps.md`.
