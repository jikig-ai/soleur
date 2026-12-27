---
title: "feat(infra): cut peer deploy fan-out and deploy-status reads over to TLS 1.3 :9443, N-host webhook_tls_probe_silent (#14081 PR 2a)"
date: 2026-12-17
slug: feat-14081-peer-tls-pr2a-client-cutover
branch: feat-one-shot-14081-peer-tls-pr2a
issue: 14081
closes: none
type: feat
priority: p2-medium
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

# PR 2a of #14081: peer fan-out client cutover to https://<peer>:9443

> The branch spec dir has no `spec.md`, so `lane:` defaulted to `cross-domain` (TR2 fail-closed).
>
> **PR body uses `Ref #14081`, never `Closes #14081`.** PR 2b closes the issue. Draft PR: #14349.

## Enhancement Summary

**Deepened on:** 2026-12-17
**Sections enhanced:** 9. These are Research Insights (new Network-Outage Deep-Dive), Premise Validation, Scope Check (re-emitted to the 4.12 schema), Edit 2, Edit 6, Files to Edit (item 9), Guard 1, Risks and the post-merge ACs.
**Research agents used:**

- A network-outage deep-dive (4.5).
- A verify-the-negative and post-edit self-audit pass (4.45, `standard` tier per ADR-053).
- A Context7 query for Terraform postcondition semantics. It returned a quota error and was not retried.
- These follow the plan-time five-seat review panel and the CTO re-rulings C1-C14.

### Key Improvements

1. **The slot-consumer claim is corrected.** The release step reads `.error`, `.exit_code` and `.tag`, and `scripts/key-rotate.sh` reads error slots by name. `curl_rc` is still additive because no consumer rejects an unknown member.
2. **The T-9795 harness's `logger` was a no-op stub.** The plan now makes it capture, so the `via=https:9443` pin (Guard 1 row 9) can read a log.
3. **The postcondition reach is corrected.** Leg 1 already targets `tls_self_signed_cert.webhook_tls`, so this PR's own apply evaluates the postcondition, and so does the untargeted post-apply drift plan. It is the first `postcondition` in the repo.
4. **The network path is cited layer by layer** (L3 firewall, routing, TLS and application), including the `web-hosts-fanout-parity.test.sh` link from workflow literal to `var.web_hosts` to cert SAN.
5. **The Scope Check is re-emitted to the 4.12 schema.** It has verbatim asks, the descoped token check with its CTO C1 justification, and a split assessment that records why crossing the 5-root threshold still stays one PR.

### New Considerations Discovered

- PR 1's live `:9443` proof ran as root. The `deploy` user's read of the CA is proven only by file modes (`0644` file, `0755` directory). A mistake there surfaces as a fail-fast `ca_missing` on the first post-merge poll, not as a silent break.
- A signed `POST /hooks/deploy-peer` over `:9443` has never run before merge. The post-merge `via=https:9443` and web-2 `peer_sessions` reads are its first proof.
- The pipeline-fix apply depends on the CF Tunnel SSH bridge for web-2 and for web-1's SSH-provisioner dependencies. A bridge unavailability fails closed and is re-dispatched (Risk 8).
- Open question for the work phase: does Terraform evaluate a postcondition at plan time on an `ignore_changes` no-op? Edit 6 carries a scratch-repro step and a CTO-ruled `check`-block fallback.

## Overview

Stage 2 of the #14081 three-PR rollout (parent plan `knowledge-base/project/plans/archive/20261217-122412-2026-12-17-feat-14081-webhook-peer-tls-plan.md`, §"Stage 2 — PR 2a"). PR 1 (#14307, merged 2026-12-17T17:38Z) put a TLS 1.3 terminator on every web host and proved the web-1 to web-2 :9443 path live. This PR delivers four asks:

1. `ci-deploy.sh` `fan_out_to_peers` (POST `/hooks/deploy-peer`) and `cat-deploy-state.sh` `_peer_fetch` (GET `/hooks/deploy-status`) dial `https://<peer>:9443` with `--proto '=https' --proto-redir '=https' --tlsv1.3 --cacert "$ca_file"` instead of `http://<peer>:9000`.
2. Both scripts classify two new failure classes: `ca_missing` (the pinned CA file is absent, unreadable or a symlink) and `tls_error` (curl exit codes for handshake and certificate failures).
3. `web-platform-release.yml` "Verify peer deploy completion" fails fast on a `ca_missing` peer slot, as it already does on `unsigned`.
4. `webhook_tls_probe_silent` counts missing hosts over `length(var.web_hosts)` instead of watching web-1 alone.

Each extra item exists because one of the four asks would otherwise leave something false or unguarded (Item provenance; CTO C1-C14):

- `curl_rc` and `via=https:9443` diagnostics;
- a release-step reason line and a deploy-job warning;
- a cert SAN postcondition;
- reworded `FAILED:` messages;
- an append-only ADR-346 section;
- the discoverability ratchet bump.

`webhook.service` keeps listening on `0.0.0.0:9000` on both hosts until PR 2b, so reverting this PR is one commit with zero downtime.

### PR 1 -> PR 2a entry gate: passed

Evidence comment on #14081 (2026-12-17, posted after the PR 1 merge):

- Apply run 50116132731 (merge 7d800c525e), Leg 2: `WEBHOOK_TLS_INSTALL_OK bind=10.0.1.10:9443 fetch_rc=0`, `WEBHOOK_TLS_INSTALL_WEB2_OK bind=10.0.1.11:9443 fetch_rc=0`, `WEBHOOK_TLS_WEB1_VERIFY_WEB2_OK target=10.0.1.11:9443 legA=403 legB_rc=60 legC_rc=35 tls12_rc=1`.
- Better Stack, `SYSLOG_IDENTIFIER=webhook-tls-health`, 40 min: `soleur-web-2` 2 healthy rows; `soleur-web-platform` 9 healthy rows with `peer_sessions=10.0.1.11:<n>`.
- Deploy-pipeline-fix apply run 50116132696 for the same merge succeeded.

Re-read at plan time (2026-12-17, `doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 20m --grep 'SOLEUR_WEBHOOK_TLS_HEALTH ' --limit 20`): 4 rows from `soleur-web-2` and 4 from `soleur-web-platform`, so the widened alert's value on today's data is `2 - 2 = 0`.

## Research Insights

### Premise Validation (Phase 0.6)

- **#14081:** `OPEN`, milestone "Phase 4: Validate + Scale", labels `priority/p2-medium`, `domain/engineering`, `type/security`. Last comment is the gate evidence above.
- **#14307 (PR 1):** `MERGED` 2026-12-17T17:38:04Z. Its Stage-1 deliverables are on `HEAD` (`server.tf` `webhook_tls_install_web2`, `webhook_tls_verify_web2_from_web1`).
- **Collision pre-check** (`collision-precheck.sh 14081`): exit 10 naming PR #14349 only. That is this branch's own draft PR (head `feat-one-shot-14081-peer-tls-pr2a`), not a duplicate. Foreign processes: none.
- **Cited symbols on `HEAD`:** `ci-deploy.sh:609` `-X POST "http://${peer}:9000/hooks/deploy-peer"`; `cat-deploy-state.sh:847` `"http://${p}:9000/hooks/deploy-status"`; `web-platform-release.yml:2106` `if [ "$PEER_ERROR" = "unsigned" ]`; `betterstack-logs-alerts.tf:1631` `webhook_tls_probe_silent_sql` pinned to `toInt64(1)` and `host_name = 'soleur-web-platform'`. A repo-wide census (`git grep -n ':9000/hooks' -- apps scripts .github plugins ':!*.md'`, tests excluded) finds exactly these two live dialers.
- **The CA is readable by the dialing user:** `/etc/soleur/webhook-tls-ca.pem` is `0644 root:root` on web-1 (`terraform_data.webhook_tls_install`, `server.tf:3608-3610`), web-2 (`webhook_tls_ca_web2` `server.tf:3664-3665`, `webhook_tls_install_web2` `:3779-3781`) and fresh hosts (`soleur-host-bootstrap.sh:1144`). `ci-deploy.sh` and the deploy-status hook run as `deploy` (`webhook.service` `User=deploy`; `ci-deploy-wrapper.sh` execs without switching user). The parent directory `/etc/soleur` is `0755 root:root` (`server.tf`, `soleur-host-bootstrap.sh`), and `ProtectSystem=strict` makes `/etc` read-only, not unreadable. The `deploy` user's read access therefore rests on file modes: no executed check has proved it, because PR 1's verify leg connects as root. If it is wrong, the first post-merge poll fails fast as `ca_missing` (deepen network deep-dive).
- **The exact client command is proven live:** PR 1's Leg A ran `curl --disable --noproxy '*' --max-time 15 --tlsv1.3 --cacert /etc/soleur/webhook-tls-ca.pem ... https://10.0.1.11:9443/hooks/deploy-status` from web-1 and got `403` (unsigned), the response the signed read upgrades to 200. That leg ran as root (`terraform_data.webhook_tls_verify_web2_from_web1` connects with `user = "root"`). A signed `POST /hooks/deploy-peer` over `:9443` is first exercised after merge, by the `via=https:9443` and web-2 `peer_sessions` post-merge reads.
- **No source-IP rule on the hooks:** `hooks.json.tmpl` has no `ip-whitelist`, so the loopback source address stunnel presents to `webhook` changes nothing.
- **ADR corpus:** ADR-346 §"Peer Fan-out Staging (#14081 PR 1, adopting)" already records this PR's scope verbatim. ADR-218 governs the N-host scalar; its 2026-11-05 amendment proved the `greatest(roster - count(DISTINCT host), 0)` shape fires in the evaluator (the egress canary, since retired). ADR-280 governs the stdin `--config` credential channel, which this PR does not touch. No mechanism here sits in a rejected-alternatives list.

### Network-Outage Deep-Dive (deepen 4.5)

The fan-out crosses each layer, from L3 to L7, as follows:

- **L3 firewall:** no `:9443` allow rule exists, and none is needed.
  - `hcloud_firewall.web` (`firewall.tf`) governs the public interface only: 22 from admin IPs, 80/443 from Cloudflare, ICMP. The repo's stated premise (`cloud-init.yml`, the private-net comment) is that `10.0.1.0/24` connects freely.
  - The web hosts carry no host INPUT/OUTPUT nftables filter. `cron-egress-nftables.sh` touches `DOCKER-USER` and its own chains only, and the fan-out curl is host traffic.
  - `webhook.service` has no `IPAddressDeny=`.
  - `firewall-9000-deny.test.sh` guards against `:9000`/`:9443` being opened publicly.
  - Live proof: PR 1's `WEBHOOK_TLS_WEB1_VERIFY_WEB2_OK target=10.0.1.11:9443 legA=403`.
- **L3 routing:** no DNS is involved. The peers are IP literals: `web-platform-release.yml` `WEB_HOST_PRIVATE_IPS` reaches the payload's `peers`, then `hooks.json.tmpl` reaches `SOLEUR_DEPLOY_PEERS`. Both hosts are on one subnet (`network.tf`). `web-hosts-fanout-parity.test.sh` keeps that literal equal to `var.web_hosts`, and Edit 6 keeps `var.web_hosts` inside the cert's IP SANs. That closes the chain from workflow literal to SAN.
- **L7 TLS:**
  - SANs: `webhook-tls.tf` `ip_addresses`, under `ignore_changes`; Edit 6 adds the guard.
  - `sslVersionMin = TLSv1.3`: `webhook-tls.conf.tmpl`; live evidence `tls12_rc=1`, `legC_rc=35`.
  - The CA is `0644`, in a `0755` directory (Premise Validation above); the read as `deploy` is static-only.
- **L7 application:** stunnel `connect = 127.0.0.1:9000`. Both hooks are present with an `X-Signature-256` HMAC rule and no `ip-whitelist`, and they execute as `deploy`. Only an unsigned GET was proven live; the signed POST is proven post-merge.
- **Apply-time SSH dependency:**
  - Delivery of web-1's scripts posts to `deploy.<base>/hooks/infra-config`, which runs through the CF tunnel to web-1's own `:9443` terminator. PR 1's stunnel is therefore already on the delivery path, green in run 50116132696.
  - The same targets also need SSH: the web-1 SSH provisioners that `deploy_pipeline_fix` depends on, and every `deploy_pipeline_fix_web2` provisioner. These ride the CF Tunnel SSH bridge and the bastion `Host jump`.
  - A bridge unavailability fails the apply closed (`forward_down`). web-2 is then left on the old script, which is harmless for transport because web-2 never dials peers. The post-merge AC re-dispatches.

### Property List (Phase 0.6b)

- **P1:** every peer deploy trigger and every peer deploy-status read crosses `10.0.1.0/24` inside TLS 1.3 with the peer certificate verified against the pinned CA; no code path dials a peer over `http://` or on `:9000`.
- **P2:** a missing or unusable CA file on the dialing host is named as such (`ca_missing`) and stops the release gate on first sight; a handshake or certificate failure is named as such (`tls_error`) and is told apart from a dead socket (`unreachable`).
- **P3:** the release gate's verdict on a failed peer read is diagnosable from the run log alone (no SSH).
- **P4:** silence from ANY roster web host's terminator health emitter pages, not only web-1's.
- **P5:** reverting this PR is one commit with zero downtime.

### Cut List

| Mechanism | Property | Already covered by |
|---|---|---|
| New deploy-status `reason` values for fan-out TLS failures (e.g. `ok_peer_fanout_ca_missing`) | P2 | The `ca_missing` peer slot written by `cat-deploy-state.sh` on the same host reads the same CA path and already reaches the release gate (CTO F1). The fan-out side logs the class. |
| A token check in `fan_out_to_peers` (the parent plan's "IPv4 token check") or a second one in `write_state` | P1 | The token sits inside one `https://` argv element, so it cannot become a curl option. A host outside the cert's IP SANs fails verification before the signature header is sent. `cat-deploy-state.sh`'s existing `^[0-9.]+$` check (digits-and-dots, not a dotted-quad check) turns the token into a `bad_peer` slot that fails closed at budget. CTO C1 reversed F3. |
| Per-peer last-slot-error tracking in the release step | P3 | Every poll already echoes `slot error=` / `unresolved (exit_code=)`. The budget arm adds one line naming web-1's `.reason` instead (CTO C2). |
| An N-resolver and a synthetic N=3 evaluation in `g2.py` | P4 | Terraform resolves `${length(var.web_hosts)}`, not g2.py. The literal assertion kills a hard-coded `toInt64(2)` (CTO C3). |
| A terminal rule for persistent `tls_error`, or a two-poll debounce on `ca_missing` | P2 | `curl_rc` in every poll line names the cause, and the Edit 6 postcondition blocks the main way rc 60 persists. A false `ca_missing` costs a re-run, not production (CTO C8). |
| A canary alert pair for the widened `webhook_tls_probe_silent` | P4 | The egress canary already proved this exact scalar shape against the evaluator (ADR-218 2026-11-05 amendment and its retirement amendment). |
| Encryption-posture ledger rewrite | P1 records | Moved to PR 2b with the listener narrowing (CTO F4, R8). The ledger over-discloses for one PR cycle and never overclaims. |
| `--connect-timeout` or a raised `--max-time` on peer reads | P1 | A TLS 1.3 handshake over the private LAN costs milliseconds; `--max-time 3` (reads) and `--max-time 30` (fan-out) stay. Test-04's quiesce-deadline arithmetic extracts the fan-out `--max-time` by shape. |

### Codebase facts and baselines (measured 2026-12-17)

- `ci-deploy.sh` 7,210 lines, `set -euo pipefail`; `fan_out_to_peers` at lines 567-622 is the single chokepoint for every peer trigger: the deploy arm (`ok_peer_fanout_degraded`), the `quiesce <component>` and `enable <component>` actions dispatched by `scripts/cutover-inngest.sh` (`quiesced_peer_fanout_unaccepted`, `enabled_peer_fanout_unaccepted`) and `restart vector` (`vector_peer_fanout_unaccepted`) all call it. `scripts/key-rotate.sh` and `scripts/cutover-inngest.sh` read those reasons.
- `cat-deploy-state.sh` 983 lines, `set -euo pipefail`; `peers_json` lines 818-906; `_peer_fetch` 842-862.
- `web-platform-release.yml` 208,975 B (gate `WORKFLOW_FILE_GATE_BYTES = 490_000` in `plugins/soleur/test/workflow-file-size.test.ts`).
- `cat-deploy-state.test.sh` `MIN_ASSERTIONS=167`; `webhook-tls.test.sh` `FLOOR=176`; `web-platform-release-peer-gate.test.sh` self-test `rows_run -eq 7`.
- Delivery: both scripts are hashed triggers of `terraform_data.deploy_pipeline_fix` and `deploy_pipeline_fix_web2` (`server.tf:2450-2453`, `:2648-2651`); `apply-deploy-pipeline-fix.yml` runs on push to main for either path and checks `.ci_deploy_sha256` parity afterwards (`:790`). No `SERVICE_SHA256` pin covers them, so no `webhook.service` restart and no #6313 nonce-1 race.
- The merge itself starts a release: `web-platform-release.yml` triggers on push to main for `apps/web-platform/**`.
- `variables.tf` `web_hosts` default has two keys (`web-1` 10.0.1.10, `web-2` 10.0.1.11); no `TF_VAR_web_hosts` or `*.tfvars` override exists.
- `c4-count-parity.test.sh`: 0 failed (run at plan time).

### Institutional learnings applied

- `2026-10-19-the-fan-out-proved-acceptance-and-the-release-gate-read-only-web-1.md`: transport-class slot errors poll; `unsigned` is terminal. `ca_missing` joins the terminal class because it is a host-config defect that cannot heal inside the poll budget.
- `2026-11-06-an-absence-alert-on-a-zero-filling-evaluator-must-count-the-missing-and-the-fix-narrowed-its-own-input.md`: count missing roster hosts, keep `treat_as_zero`, keep `higher_than 0`.
- `test-failures/2026-10-29-curl-mock-confused-proxy-targets.md` and `test-failures/2026-09-02-my-fake-curl-put-the-seam-above-everything-the-vendor-validates.md`: the peer curl mocks must parse `https://` URLs and the new flags, and record argv so a revert to `http://` reds the suite.
- `test-failures/2026-06-03-new-sudo-command-in-mocked-deploy-test-needs-passthrough-mock.md`: a new precondition in `ci-deploy.sh` breaks every mocked row that reaches it; here every fan-out row needs a CA fixture.
- `security-issues/2026-10-06-one-credentialed-curl-was-uneditable-alone-and-invisible-to-the-lint-and-the-pin-broke-the-harness.md`: run `python3 scripts/lint-shell-trace-credential-refusal.py --changed --base origin/main`; keep `--disable --noproxy '*'` first.
- `2026-12-12-webhook-tls-stunnel-cutover-staging-and-guard-traps.md`: alert drift guards anchor on `-target=` strings; do not rename alert resources.
- `best-practices/2026-07-18-deploy-script-tests-at-budget-timeout-and-infra-pr-ci-gotchas.md`: the deploy-script-tests job runs near its 8-minute budget; add rows, not suites.
- `2026-10-09-a-revert-recipe-dry-run-must-run-every-gate-and-no-openssl-flag-reads-an-hmac-key-from-stdin.md`: the rollback recipe is only proven by a dry run through every gate.

### Related

- Parent epic #13780; tunnel cutover #13782 (closed by #14073); ADR-346; ADR-218; ADR-068 (fan-out); ADR-280.
- Prior rulings R5, R6, R8 (carried), F1-F6 (plan time) and C1-C14 (after plan review; these supersede F2, F3, F4, F5, F6 and R6 where they conflict): `knowledge-base/project/specs/archive/20261218-104957-feat-one-shot-14081-peer-tls-pr2a/decision-challenges.md`.

## Research Reconciliation — Spec vs. Codebase

| Claim (parent plan Stage 2 / ARGUMENTS) | Codebase reality | Plan response |
|---|---|---|
| "add `ca_missing` / `tls_error` taxonomy" in both scripts | `fan_out_to_peers` writes no slot; it returns 0/1 and the caller writes one of three `*_peer_fanout_*` reasons read by 6+ consumers. | Classes go into the `FANOUT:` log line only; the slot taxonomy lives in `cat-deploy-state.sh` (CTO F1). |
| "add IPv4 token check in `ci-deploy.sh` matching `cat-deploy-state.sh`" | The token cannot reach curl's option position. Certificate pinning stops a non-peer before the signature is sent, and `cat-deploy-state.sh` already names the token as `bad_peer`. | Not built (CTO C1 reversed F3; Cut List). `write_state` and its comment are unchanged. |
| "widen `webhook_tls_probe_silent`" | `webhook_tls_peer_absent`'s `incident_cause` says "If webhook_tls_probe_silent fires too, the health rows are missing" — true only while probe_silent watches web-1 alone. | Reword that sentence and its comment to "web-1's health rows" (CTO F4). |
| `g2.py` checks the scalar | It string-matches `toInt64(1)` and evaluates with a hard-coded roster of one; three `_G2M` rows edit text this PR removes. | Rewrite per CTO F5 as amended by C3. |
| The runbook, debugging doc and ADR-346 are PR 2b work (R8) | All three describe behaviour this PR changes: the single-host alert meaning, `http://<ip>:9000` reads, the slot vocabulary, and ADR-346 D5's `toInt64(1)`. | The paragraphs this PR falsifies change in 2a, and ADR-346 gets an append-only section (CTO F4, amended by C9). The ledger, the ADR status flip and C4 stay in 2b. |

## Open Code-Review Overlap

Checked `gh issue list --label code-review --state open --limit 200` against every file below:

- **#12784** (`infra(alerts): anchor inngest_luks_wrong_volume needles on both sides`), names `betterstack-logs-alerts.tf`. **Acknowledge:** a different alert block; this PR edits only the two webhook_tls blocks.
- **#3220** (`ci: postmerge verification of trigger-bearing migrations in prd`), names `web-platform-release.yml`. **Acknowledge:** migration postmerge checks, unrelated to the peer-verify step.

No other matches.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "switch ci-deploy.sh fan\_out\_to\_peers and cat-deploy-state.sh \_peer\_fetch to https://<peer>:9443 with TLS 1.3 + --cacert" | Edits 1 and 2; Files to Edit 1, 2, 7-10; Guard 1 | mapped |
| 2 | "add ca_missing/tls_error classification" | Edits 1 and 2; Files to Edit 1, 2, 9, 10, 15; Guard 2 | mapped |
| 3 | "the web-platform-release.yml fast-fail" | Edit 3; Files to Edit 3, 11; Guard 3 | mapped |
| 4 | "widen webhook_tls_probe_silent to N hosts" | Edit 4; Files to Edit 4, 12, 14; Guard 4 | mapped |
| 5 | "per Stage 2 of knowledge-base/project/plans/archive/20261217-122412-2026-12-17-feat-14081-webhook-peer-tls-plan.md" (Stage 2 bullet 1 includes the "IPv4 token check in `ci-deploy.sh`") | — | descoped — justification: CTO C1 reversed F3. The token cannot reach curl's option position, certificate pinning stops a non-peer before the signature is sent, and `cat-deploy-state.sh` already reports the token as `bad_peer` (Cut List). |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Files to Edit 1-2 (`ci-deploy.sh`, `cat-deploy-state.sh`) URL, flags, CA precheck | asks 1-2 | asked |
| Files to Edit 3 (`web-platform-release.yml`) terminal `ca_missing` arm | ask 3 | asked |
| Files to Edit 4 (`betterstack-logs-alerts.tf`) N-host probe_silent SQL | ask 4 | asked |
| Files to Edit 7-12 (test suites) | asks 1-4 | asked |
| Budget-exhausted line naming web-1's `.reason`; deploy-job `::warning::` on `ok_peer_fanout_degraded` (Edit 3) | — | inferred — justification: CTO C2. Ask 3's fast-fail covers only terminal classes, so a fan-out that never reached the peer still fails 80 min later as a bare timeout unless the run log names the reason (property P3). |
| `curl_rc` slot member; 200 with rc treated as `not_json` (Edit 2) | — | inferred — justification: CTO C4. Ask 2's classes are diagnosable from the run log only if the rc travels with the slot. On `HEAD` a truncated 200 yields an empty slot (P3). |
| `via=https:9443` on the FANOUT accepted line (Edit 1) | — | inferred — justification: CTO C7. It is the only signal that distinguishes the new transport from the old one for the PR 2a→2b entry gate. |
| Self-only no-op before the CA check (Edit 1) | — | inferred — justification: CTO C12. Ask 1's CA precheck would otherwise break the function header's documented no-op contract. |
| HTTP-code/rc split in the fan-out classifier (Edit 1) | — | inferred — justification: CTO C14. Ask 2's classification cannot be computed on `HEAD`'s `202000`-style code. |
| Files to Edit 5 (`webhook-tls.tf` SAN postcondition, Edit 6) | — | inferred — justification: CTO C6. Ask 1 makes the cert carry deploy traffic, and `ignore_changes = [ip_addresses]` hides a missing SAN that would turn every release into a budget-length `tls_error`. |
| Files to Edit 1 and 6 (`FAILED:` / `::error::` message rewording) | — | inferred — justification: CTO C13. Ask 2 adds the TLS/CA failure class, and these operator messages name only "unreachable/rejected". |
| Files to Edit 13 (`BASELINE_DECLARED_PROBES` 121 -> 122) | — | inferred — justification: CTO C10, enforcement contract. This plan's `credentials_required` makes the G1 ratchet red without it. |
| Files to Edit 14-15 (runbook, `deploy-status-debugging.md`) | — | inferred — justification: CTO F4. Asks 2 and 4 falsify the slot vocabulary and the single-host alert meaning these docs describe. |
| Files to Edit 16 (ADR-346 append-only section) | — | inferred — justification: CTO C9. Asks 1 and 4 make ADR-346's D5 bullet and its ":9000" consequence false at merge. |
| `webhook_tls_peer_absent` `incident_cause` sentence reword (Edit 4) | — | inferred — justification: CTO F4. Ask 4's widening falsifies its "the health rows are missing" sentence. |

### Split Assessment

- Subsystems touched: 5. `apps/web-platform` (2 scripts, 2 `.tf`, 6 test files), `.github` (1 workflow), `scripts` (1 script), `plugins/soleur` (1 test, 1 doc) and `knowledge-base` (1 runbook, 1 ADR).
- Planned files: 16. Estimated changed lines: ~690. Per file: tests ~440 (test-06 ~150, `cat-deploy-state.test.sh` ~150, `webhook-tls.test.sh` ~80, peer-gate ~40, test-01/02 ~20), scripts ~115, workflow ~30, `.tf` ~40, docs ~60, message rewordings ~8, ratchet ~8.
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines. This plan crosses the subsystem-root threshold (5).
- Recommendation: single PR. The split was considered and declined: this is already the middle slice of a ruled 3-PR split (R8), and its value is one zero-downtime revert unit (P5).
  - The `scripts`, `plugins/soleur` and `knowledge-base` roots carry only text that this same diff falsifies (message rewordings, the slot vocabulary, ADR-346 D5) and one ratchet that this plan's own frontmatter turns red. Split off, they would land false or red.
  - Separating the alert (ask 4) from the client cutover (ask 1) would leave either a web-2 terminator that no alert watches while it carries deploy traffic, or an alert widened before the traffic exists.

## Technical Approach

### Edit 1: `apps/web-platform/infra/ci-deploy.sh` `fan_out_to_peers`

The function runs in this order (CTO F2 as amended by C12):

1. Dormant exit.
2. Compute the non-self peer set; return 0 if it is empty.
3. Check the CA.
4. Read the secret and sign.
5. Dial each peer.

The header promises that a list naming only this host is a no-op. On `HEAD` the secret read already breaks that promise; checking the peer set first restores it. There is no IPv4 token check (CTO C1 reversed F3; see the Cut List).

```bash
fan_out_to_peers() {
  local peers_csv="${SOLEUR_DEPLOY_PEERS:-}"
  [[ -n "$peers_csv" ]] || return 0

  local self_ips peer _peer_arr
  local -a _targets=()
  self_ips=" $(ip -4 -o addr show 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | tr '\n' ' ') "
  IFS=',' read -ra _peer_arr <<< "$peers_csv"
  for peer in "${_peer_arr[@]}"; do
    peer="${peer//[[:space:]]/}"
    [[ -n "$peer" ]] || continue
    [[ "$self_ips" == *" $peer "* ]] && continue # never forward to self
    _targets+=("$peer")
  done
  [[ "${#_targets[@]}" -gt 0 ]] || return 0   # self-only / blank list: no-op, as the header promises

  # #14081 PR 2a: peers are dialed over TLS 1.3 against the pinned webhook CA. Checked once, before the
  # secret is read, so a run that cannot send never loads the HMAC key.
  local ca_file="${SOLEUR_WEBHOOK_TLS_CA_FILE:-/etc/soleur/webhook-tls-ca.pem}"
  if [[ ! -f "$ca_file" || ! -r "$ca_file" || -L "$ca_file" ]]; then
    logger -t "$LOG_TAG" "FANOUT: webhook TLS CA unavailable ($ca_file) — cannot forward to peers"
    return 1
  fi
  ... (hooks_file, secret, payload, sig: unchanged)
  local rc=0 code crc cls
  for peer in "${_targets[@]}"; do
    crc=0
    code=$(curl --disable --noproxy '*' -s -o /dev/null -w '%{http_code}' --max-time 30 \
      --proto '=https' --proto-redir '=https' --tlsv1.3 --cacert "$ca_file" \
      -X POST "https://${peer}:9443/hooks/deploy-peer" \
      -H "Content-Type: application/json" \
      --config - \
      --data-binary "$payload" \
      < <(printf 'header = "X-Signature-256: sha256=%s"\n' "$sig") 2>/dev/null) || crc=$?
    [[ "$code" =~ ^[0-9]{3}$ ]] || code="000"
    if [[ "$code" == "202" ]]; then
      # The status line is the peer's verdict: a 202 is accepted even if curl then failed (rc 28/56).
      logger -t "$LOG_TAG" "FANOUT: peer $peer accepted deploy (HTTP $code) via=https:9443"
      continue
    fi
    if [[ "$code" != "000" ]]; then
      cls=http
    else
      case "$crc" in
        35|51|58|59|60|66|77|83|90|91) cls=tls_error ;;
        *) cls=unreachable ;;
      esac
    fi
    logger -t "$LOG_TAG" "FANOUT: peer $peer NOT accepted (HTTP $code curl_rc=$crc class=$cls) — deploy-status will surface per-host state"
    rc=1
  done
  return "$rc"
}
```

Notes for the implementer:

- `--disable` stays the FIRST curl argument (curl reads it only there; test-06 T-9795-1 asserts the argv line starts `--disable --noproxy *` followed by a space). The `--config -` stdin channel and the `--data-binary "$payload"` argv shape are unchanged (T-9795-1/2, lint Rule E).
- `--max-time 30` stays as a literal on its own token: test-04's quiesce-deadline row (~line 1307) extracts it by shape. No comment inside the `fan_out_to_peers` body may contain the string `--max-time` (test-04's `QDG_FANOUT_COUNT` counts it).
- Test fixtures use `10.9.9.x` only. Add no `10.0.1.x` or `"web-1"` literal to any test file (the IP and key ratchets sit at `IP_CEIL 292` and `KEY_CEIL 437`).
- The HTTP code and the curl rc are captured separately (CTO C14). On `HEAD`, `|| echo "000"` appended a second `000` to curl's own `-w` output, so a 202 followed by a curl error read `202000` and a connect failure read `000000`. The class is `http` whenever a status line arrived, so a 502 with rc 56 logs `class=http`, not `unreachable`.
- `via=https:9443` at the end of the accepted line (CTO C7) is the only post-merge signal that tells the new script from the old one: the line and a green verify-peer-deploy are otherwise identical under both. No consumer matches the accepted line's tail (`git grep -n 'accepted deploy'`).
- `ca_missing` is not a per-peer class here: the precheck returns before the loop. Do not add a case arm for it.
- A malformed `SOLEUR_DEPLOY_PEERS` token now reaches curl inside one `"https://${peer}:9443/..."` argv element. It cannot become a curl option. Its handshake fails certificate verification (the leaf's IP SANs name only the roster hosts), so the signature header is never sent. It logs as `class=tls_error` or `class=unreachable` with the token in the line (CTO C1 dissent, accepted). `cat-deploy-state.sh` still reports it as a `bad_peer` slot.
- Update the function's header comment: `https://<peer>:9443` instead of `http://`, the CA precheck, and the self-only no-op now checked before any secret read. Leave the `write_state` comment at ~line 1159 ("THE FILTER IS THE SAME ONE fan_out_to_peers applies") as is. The self filter still uses the same probe and member test, so test-02's `assert_self_filter_parity` (~line 796) stays green.
- Reword the three operator-facing `FAILED: <action> — a peer fan-out was NOT accepted (unreachable/rejected)` messages (restart vector, quiesce, enable). Their parenthetical becomes "(unreachable, TLS/CA or HMAC-rejected — see FANOUT: peer lines for class=)". Make the same edit to the two `scripts/cutover-inngest.sh` `::error::` messages that read "(unreachable/HMAC-rejected" (the `2.2 quiesce` arm and the `rollback` enable arm). Keep each message's "Do NOT SSH the host." (CTO C13). None of these strings is pinned by a test; run `git grep` before editing to confirm.

### Edit 2: `apps/web-platform/infra/cat-deploy-state.sh` `peers_json` / `_peer_fetch`

- Once, right after the empty-`peers_csv` return and BEFORE the `hooks.json` secret read (CTO F2; C12 amends only the fan-out order): `local ca_file="${SOLEUR_WEBHOOK_TLS_CA_FILE:-/etc/soleur/webhook-tls-ca.pem}" ca_ok=1; [[ -f "$ca_file" && -r "$ca_file" && ! -L "$ca_file" ]] || ca_ok=0`. Wrap the existing secret/`jq`/HMAC block in `if [[ "$ca_ok" -eq 1 ]]; then ... fi`, so a host that cannot dial never loads the key and never starts `python3`. (On `HEAD` the secret and signature are computed before the loop, so gating only the per-token chain would not honour F2. Review finding, architecture and simplicity.)
- Per-token precedence: `bad_peer` (unchanged), then `elif [[ "$ca_ok" -eq 0 ]]; then slot='{"error":"ca_missing"}'`, then `unsigned` (unchanged), then fetch. No curl runs for a `ca_missing` slot.
- `_peer_fetch`:

```bash
  _peer_fetch() {
    local p="$1" resp code body s crc=0
    resp=$(curl --disable --noproxy '*' -s -w $'\n%{http_code}' --max-time 3 \
      --max-filesize 1048576 \
      --proto '=https' --proto-redir '=https' --tlsv1.3 --cacert "$ca_file" \
      --config - \
      "https://${p}:9443/hooks/deploy-status" \
      < <(printf 'header = "X-Signature-256: sha256=%s"\n' "$sig") 2>/dev/null) || crc=$?
    code="${resp##*$'\n'}"
    body="${resp%$'\n'*}"
    [[ "$code" =~ ^[0-9]{3}$ ]] || code="000"
    if [[ "$crc" -ne 0 ]]; then
      # rc first (CTO C4): the body of a failed transfer is never trusted, even after a 200 status line.
      case "$code" in
        200) s="{\"error\":\"not_json\",\"curl_rc\":$crc}" ;;
        000)
          case "$crc" in
            35|51|58|59|60|66|77|83|90|91) s="{\"error\":\"tls_error\",\"curl_rc\":$crc}" ;;
            *) s="{\"error\":\"unreachable\",\"curl_rc\":$crc}" ;;
          esac ;;
        *) s="{\"error\":\"http_$code\",\"curl_rc\":$crc}" ;;
      esac
    elif [[ "$code" == "200" ]]; then
      s=$(printf '%s' "$body" | jq -c 'if type=="object" then . else error end' 2>/dev/null) || s=""
      [[ -n "$s" ]] || s='{"error":"not_json"}'   # jq prints nothing on an empty body and still exits 0
    else
      s="{\"error\":\"http_$code\"}"
    fi
    printf '%s' "$s"
  }
```

- `_peer_fetch` runs backgrounded inside `peers_json`, so `ca_file` must be a variable of `peers_json` visible to the nested function (bash dynamic scope) — declare it in `peers_json`, not inside `_peer_fetch`.
- Rewrite the header comment (lines ~802-817): `https://<peer>:9443/hooks/deploy-status`, TLS 1.3 verified against the pinned CA, error vocabulary `unreachable | tls_error | ca_missing | http_<code> | not_json | unsigned | bad_peer`, and the additive `curl_rc` member on every slot a failed curl produced.
- The rc set is R6's verbatim, and identical in both scripts (a literal-parity test row pins this). rc 56 (receive failure, also a mid-response reset) and rc 7/28/6 stay `unreachable`. rc 28 is not reclassified by connect or handshake timing: both classes are polled the same way, and `curl_rc` carries the diagnosis (CTO C4c).
- `curl_rc` is additive (CTO C4a). The release step reads `.error`, `.exit_code` and `.tag` from a slot (`web-platform-release.yml`, the `PEER_ERROR`/`PEER_EXIT`/`PEER_TAG` reads). `scripts/key-rotate.sh` reads `.peers[ip]` members by name and prints an error slot's `error` word. The peer suites pin `.error` and `.exit_code`. No consumer rejects an unknown member. A `200` with a non-zero rc (for example 63, over `--max-filesize`, or 28/56 mid-body) becomes `not_json` with `curl_rc`, which is polled. On `HEAD` it could yield an empty slot that read as `unreachable` or a missing key.

### Edit 3: `.github/workflows/web-platform-release.yml` "Verify peer deploy completion" (and the deploy job)

- Replace `if [ "$PEER_ERROR" = "unsigned" ]; then` with `case "$PEER_ERROR" in unsigned|ca_missing) ... ::error:: ... exit 1 ;; esac` (CTO F6). Keep the `::error::peer $PEER_IP deploy failed (reason=$PEER_ERROR)` text: the peer-gate `fail-open` row anchors on `::error::peer`. Persistent `tls_error` stays polled (CTO C8). A single `ca_missing` poll is terminal, as `unsigned` already is.
- Keep the poll loop as it is: there is no per-peer tracking of the last error (CTO C2 amended F6). Each attempt already echoes `slot error=` or `unresolved (exit_code=)`, so the run log names the class on every poll.
- On each parseable poll, save web-1's top-level `.reason` in one shell variable (`LAST_REASON`), stripped to the same `[A-Za-z0-9._ -]` alphabet as `PEER_ERROR`. In the budget-exhausted `else` arm, before the per-peer lines, print one more line: `::error::web-1 deploy reason at budget: ${LAST_REASON:-none}`. When `LAST_REASON` is `ok_peer_fanout_degraded`, the line ends "— fan-out was not accepted; no retry occurs this run; see FANOUT: lines". Keep the per-peer "did not report completion" lines unchanged (the peer-gate `budget-arm-neutered` row pins them).
- Deploy job (CTO C2c): in the status poll's `case "$EXIT_CODE" in 0)` arm, inside `if [ "$TAG" = "v$VERSION" ]` and before `exit 0`, emit `::warning::peer fan-out degraded on web-1 (reason=ok_peer_fanout_degraded) — verify-peer-deploy will poll its full budget; see FANOUT: lines` when `$REASON` is `ok_peer_fanout_degraded`. This is a warning only and changes no step outcome. Compare with `=`; the value is not echoed unfiltered.
- Update the two comments that list the slot vocabulary (~lines 2078-2080, 2098-2105). They should name `ca_missing` (terminal), `tls_error` and `bad_peer` (transport-class), and `curl_rc` (diagnostic only, never read).
- Measure the file after the edit: the size gate is `WORKFLOW_FILE_GATE_BYTES = 490_000`, and the file is ~209 KB today.

### Edit 4: `apps/web-platform/infra/betterstack-logs-alerts.tf`

- `webhook_tls_probe_silent_sql` (CTO R5):

```sql
SELECT toDateTime({{end_time}}) AS time, greatest(toInt64(${length(var.web_hosts)}) - toInt64(count(DISTINCT JSONExtractString(raw, 'host_name'))), 0) AS value
FROM {{source}}
WHERE dt BETWEEN {{start_time}} AND {{end_time}}
  AND JSONExtractString(raw, 'SYSLOG_IDENTIFIER') = 'webhook-tls-health'
  AND startsWith(JSONExtractString(raw, 'message'), 'SOLEUR_WEBHOOK_TLS_HEALTH ')
```

- Rewrite the comment block above it: a roster of `length(var.web_hosts)`, and the distinct-count residual named the same way as egress_gw's. Also rewrite the alert's own comment and its `incident_cause`, which becomes "Value = roster web hosts that shipped no SOLEUR_WEBHOOK_TLS_HEALTH row in 15+ min (1 = one silent, ${length(var.web_hosts)} = all silent). ...". The `incident_cause` uses the same interpolation form as egress_gw's.
- `webhook_tls_peer_absent`: change only two things. In `incident_cause`, the sentence "If webhook_tls_probe_silent fires too, the health rows are missing, not the peers." becomes "If webhook_tls_probe_silent fires too and web-1 (soleur-web-platform) is among the silent hosts, web-1's health rows are missing, not the peers." Change the comment "(webhook_tls_probe_silent fires alongside it then)" to say the same. Its SQL, filters, `host_name` pin and windows do not change (CTO R4 stays in force).
- No resource is renamed, added or removed. The Leg-1 `-target` lines in `apply-web-platform-infra.yml` already cover both resources. The merge's apply therefore shows exactly three in-place updates:
  - `logtail_exploration.webhook_tls_probe_silent`, its `sql_query`;
  - the probe_silent alert, its `incident_cause`;
  - the peer_absent alert, its `incident_cause`.

### Edit 5: documentation (CTO F4 as amended by C9)

- `knowledge-base/engineering/operations/runbooks/betterstack-log-query.md` §`webhook_tls_probe_silent` (~lines 53-70):
  - "What it means" becomes "one or more web hosts in `var.web_hosts` shipped no row".
  - The first read is the pinned raw SQL with `host_name` added to the selected columns. The alert itself no longer filters on `host_name`, so this names the silent host directly.
  - A silent web-2 has its own no-SSH remediation lever: `reinstall_generation` on `terraform_data.webhook_tls_install_web2`.
  - The closing sentence "The `:9000` peer fan-out residual is #14081" becomes "Peer fan-out uses `:9443` since #14081 PR 2a; the `0.0.0.0:9000` listener residual closes in PR 2b."
  - Add one line: adding a web host to `var.web_hosts` first needs the ADR-346 trust-anchor rotation, and the cert postcondition (Edit 6) refuses the plan otherwise.
- `plugins/soleur/skills/postmerge/references/deploy-status-debugging.md`:
  - The `.peers` section URL becomes `GET https://<ip>:9443/hooks/deploy-status`, with TLS 1.3 and `--cacert /etc/soleur/webhook-tls-ca.pem`.
  - Add to the slot list and the error-slot vocabulary:
    - `ca_missing`: terminal. The dialing host's CA file is missing. The fix is redelivering the CA through `terraform_data.webhook_tls_install`'s `reinstall_generation`, never SSH.
    - `tls_error`: transport-class, a handshake or certificate failure, polled.
    - `curl_rc`: diagnostic member.
  - Update all four fan-out reason rows: `ok_peer_fanout_degraded`, `quiesced_peer_fanout_unaccepted`, `enabled_peer_fanout_unaccepted` and `vector_peer_fanout_unaccepted`.
    - Add `FANOUT: webhook TLS CA unavailable` and the `class=` field of `FANOUT: peer ... NOT accepted` to their grep lists.
    - Replace "the `:9000` firewall is private-only" and "the web→web:9000 firewall" with the `:9443` terminator. Its health signal is that host's `SOLEUR_WEBHOOK_TLS_HEALTH`.
- `knowledge-base/engineering/architecture/decisions/ADR-346-private-network-tls-termination-for-deploy-webhook.md` (CTO C9):
  - Append a new section after §"Peer Fan-out Staging (#14081 PR 1, adopting)": `## Peer Fan-out Client Cutover (#14081 PR 2a)`. It says three things:
    - `fan_out_to_peers` and `_peer_fetch` dial `https://<peer>:9443` with `--tlsv1.3 --cacert` and the pinned CA, and the `ca_missing`/`tls_error` slot classes exist.
    - The D5 silence scalar is N-host (`${length(var.web_hosts)}`, with no `host_name` pin).
    - `webhook.service` keeps `0.0.0.0:9000` until PR 2b.
  - Mark the D5 bullet (`toInt64(1)`, `host_name = 'soleur-web-platform'`) and the §Consequences "traffic remains on `:9000`" statement as superseded, using an inline "(superseded by §Peer Fan-out Client Cutover)" suffix. Do not rewrite those lines.
  - The ADR status flip stays in PR 2b.
  - Sweep: `grep -nE 'toInt64\(1\)|remains on .:9000' ADR-346-*.md`. Every hit must carry the superseded suffix.

Untouched in this PR (PR 2b): `scripts/encryption-posture-ledger.json`, `model.c4` / `model.likec4.json`, `webhook.service`, `cloud-init.yml`, `infra-config-install.sh`, `firewall-9000-deny.test.sh`, `verify-tunnel-ingress-origin.sh`.

### Edit 6: `apps/web-platform/infra/webhook-tls.tf` cert SAN postcondition (CTO C6)

Add this to `tls_self_signed_cert.webhook_tls`'s existing `lifecycle` block:

```hcl
    postcondition {
      condition     = alltrue([for h in values(var.web_hosts) : contains(self.ip_addresses, h.private_ip)])
      error_message = "A var.web_hosts private_ip is missing from the webhook TLS cert's IP SANs (ignore_changes = [ip_addresses] hides the drift). Every peer dial to that host would fail verification (curl rc 60, tls_error). Rotate the trust anchor per ADR-346 \"Trust-anchor rotation\" before adding the host."
    }
```

- Today the condition holds: PR 1's verify legs for both roster IPs were green. The plan diff for this block is therefore empty and needs no apply.
- Amend the `ignore_changes` comment: retiring web-1 still plans cleanly, but adding web-3 is now refused at plan time until the rotation.
- Where it is evaluated: `apply-web-platform-infra.yml` Leg 1 already lists `-target=tls_self_signed_cert.webhook_tls`, so this PR's own Leg 1 evaluates it. A failure there would also block the three Better Stack in-place updates, which is the intended fail-closed order. The untargeted "Post-apply full-root drift plan" in `apply-deploy-pipeline-fix.yml` runs over the same root and evaluates it too.
- Precedent (4.4): this is the first `postcondition` in the repo. Its shape follows the root's `precondition` blocks (`bastion.tf`, `zot-registry.tf`, `cloudflare-lb.tf`, `workspaces-luks.tf`): a `condition` and an `error_message`, with a comment stating why. A `precondition` cannot reference `self`, which is why this one is a postcondition.
- **Open question for the work phase:** nobody has yet checked whether Terraform evaluates a postcondition at plan time on a no-op resource whose only differing attribute is in `ignore_changes`. Context7 was unavailable at deepen time (quota), and the hook blocked a scratch `terraform_data` repro in this planning session. Phase 3 runs the repro in a scratch directory with local state only: a `terraform_data` with `ignore_changes = [input]` and the same postcondition shape, a plan with an extra list element, then a `-target` of a sibling. If plan time does not evaluate it, replace the postcondition with a `check` block plus the static test row, and record that as a CTO-ruled fallback.
- Add a static row to `webhook-tls.test.sh`: the cert's `lifecycle` block contains a `postcondition` whose `condition` references `var.web_hosts` and `self.ip_addresses`. Mutation: delete the postcondition, and the row goes red.

### Edit 7: `plugins/soleur/test/preflight-discoverability-test.test.ts` (CTO C10)

- `BASELINE_DECLARED_PROBES` goes from 121 to 122. This plan's `discoverability_test` declares `credentials_required`, and the G1 count includes plans on the branch, so the ratchet is red without this edit.
- Add a comment beside the bump with three parts:
  - PLACEMENT: this plan's path.
  - TRUTH: the probe reads `SOLEUR_WEBHOOK_TLS_HEALTH`, a timer-driven row present in every 30-minute window.
  - NO SUBSTITUTE: `FANOUT: peer` is deploy-driven and would be flaky in a fixed window.

## Files to Edit

1. `apps/web-platform/infra/ci-deploy.sh`: Edit 1. This covers `fan_out_to_peers`, its header comment and the three `FAILED:` fan-out messages.
2. `apps/web-platform/infra/cat-deploy-state.sh`: Edit 2.
3. `.github/workflows/web-platform-release.yml`: Edit 3.
4. `apps/web-platform/infra/betterstack-logs-alerts.tf`: Edit 4.
5. `apps/web-platform/infra/webhook-tls.tf`: Edit 6, the cert SAN postcondition.
6. `scripts/cutover-inngest.sh`: Edit 1's last note, the two `::error::` message rewordings (CTO C13).
7. `apps/web-platform/infra/ci-deploy-test-01-bootstrap-and-mocks.sh`:
   - The curl mock's `*":9000/hooks/deploy-peer"*` arm becomes `*"https://"*":9443/hooks/deploy-peer"*`, and the arm appends its argv to `${MOCK_CURL_PEER_LOG:-/dev/null}`.
   - Export a synthesized CA fixture `SOLEUR_WEBHOOK_TLS_CA_FILE` in the shared bootstrap: a non-empty PEM-shaped text file under the suite's temp dir, never a real certificate. Every full-run row that sets `SOLEUR_DEPLOY_PEERS` then passes the precheck.
   - No rc knob in this mock: test-06's extracted-function harness pins the TLS-failure classes (simplicity review P2-3).
8. `apps/web-platform/infra/ci-deploy-test-02-core-deploy-canary.sh`:
   - The first `assert_fanout_peers_state` row ("reason ok on a 202 accept") also asserts `.reason == "ok"`. A missing CA fixture yields reason `ok_peer_fanout_degraded` with `fanout_peers` still written, so without this the row would pass silently.
   - `ci-deploy-test-04-replica-restart-pull-policy.sh`'s two `restart vector` rows (~446, ~460) inherit the test-01 fixture and need no edit. Confirm they stay green.
9. `apps/web-platform/infra/ci-deploy-test-06-ghcr-retirement-key-overlay.sh`:
   - Every extracted-function harness exports `SOLEUR_WEBHOOK_TLS_CA_FILE` to a fixture: T-9795 (~1916-1950), `fo99_run` (~1954-2017), `FO99_E` (~2105-2122) and T-9294 (~2132-2180).
   - The new log-line rows run in the harness's capturing-`logger` stub mode (the `fo99_run` shape), never against the real `logger`.
   - The T-9795 harness's `logger() { :; }` stub becomes a capturing stub (append to `$d/log`, the `fo99_run` shape), so the log pins below have something to read. T-9795-1 keeps its `wc -l == 1` argv-line condition.
   - T-9795-1's argv assertion changes to `-X POST https://10.9.9.9:9443/hooks/deploy-peer` plus `--proto =https`, `--proto-redir =https`, `--tlsv1.3` and `--cacert <fixture>`. It also adds `! grep -qE -- '(^| )(-k|--insecure)( |$)'` and `! grep -qF ':9000'`, and pins `accepted deploy (HTTP 202) via=https:9443` in the captured log.
   - New rows:
     - (a) CA absent: rc 1, zero curl lines, the `webhook TLS CA unavailable` log line, and the secret was never read. Use a hooks.json path that does not exist; the function must not reach the "webhook secret unavailable" line.
     - (b) CA is a symlink: same as (a).
     - (c) CA path is a directory: same as (a).
     - (d) CA file is `chmod 000`: same as (a). Skip this row when the suite runs as root, which can read any mode.
     - (e) Self-only no-op (CTO C12): `SOLEUR_DEPLOY_PEERS` names only the stubbed self IP, and both the CA and hooks.json are absent. Expect rc 0, no log line and no curl.
     - (f) Table-driven over every rc in the `tls_error` set (35 51 58 59 60 66 77 83 90 91) and the `unreachable` controls (56 28 7 6). The stub prints `000` and exits with the rc; expect `class=<expected> curl_rc=<rc>`.
     - (g) HTTP and rc combinations (CTO C14): `403` with rc 0 gives `class=http`; `502` with rc 56 gives `class=http curl_rc=56`; `202` with rc 28 gives the accepted line, and the function returns 0 for that peer.
     - (h) Census: `git grep -cE '^[^#]*"https://\$\{peer\}:9443/hooks/deploy-peer"' apps/web-platform/infra/ci-deploy.sh` is exactly 1, and `git grep -nE '^[^#]*:9000/hooks' apps/web-platform/infra/ci-deploy.sh` prints nothing.
10. `apps/web-platform/infra/cat-deploy-state.test.sh`:
    - `create_peer_curl_mock` captures `https://*` instead of `http://*` (strip the scheme, then everything from the first `:`). It keeps its existing per-peer `<ip>.status` and `<ip>.body` files and adds an `<ip>.rc` file. `<ip>.rc` sets the exit code for both the `000` path (default 7, as today) and the body-plus-code path (default 0). It records ARGV and CFG as today.
    - Export `SOLEUR_WEBHOOK_TLS_CA_FILE` to a fixture immediately after `create_peer_curl_mock`, so every existing peers run passes the precheck, including the decoy-secret row.
    - The CA-absent and CA-symlink rows point the variable at a non-existent path or a symlink rather than unsetting it. Unset falls back to the real `/etc/soleur/` path, which a developer machine may or may not have.
    - New fixtures and rows:
      - Table-driven over the same ten `tls_error` rcs and four `unreachable` controls as test-06. Two peers carry `tls_error` rcs, so a first-member-only arm goes red. Each slot also carries `"curl_rc":<rc>`.
      - `200` with rc 63 gives `{"error":"not_json","curl_rc":63}` (CTO C4b).
      - The existing `000`/rc 7 peer stays `unreachable`, now with `curl_rc`.
      - Literal parity: extract the `35|51|...` case pattern from the non-comment lines of both `ci-deploy.sh` and `cat-deploy-state.sh`, and assert the two strings are identical.
      - CA absent: `python3` is never invoked (a PATH-shim `python3` that records any call stays silent).
      - Census, as test-06 (h), for `"https://\$\{p\}:9443/hooks/deploy-status"`.
      - Every ARGV record carries `https://<ip>:9443/hooks/deploy-status`, `--proto =https`, `--tlsv1.3` and `--cacert <fixture>`, and none carries `http://` or `:9000`.
      - CA path absent: every slot is `ca_missing`, the curl log is empty, and the hook exits 0. CA symlink: same.
      - Precedence: a `bad_peer` token with the CA absent stays `bad_peer`. CA absent AND hooks.json absent gives `ca_missing` (it takes precedence over `unsigned`).
    - Raise `MIN_ASSERTIONS` to the measured green total, never below today's 167, and restate the arithmetic in its comment.
11. `apps/web-platform/infra/web-platform-release-peer-gate.test.sh`:
    - Pin the terminal arm against the extracted step. Awk-extract the case-arm patterns of the single `case "$PEER_ERROR" in` block from non-comment lines (not an awk line range), and assert the terminal arm's pattern set is exactly `{unsigned, ca_missing}`, so `tls_error` cannot join it.
    - Pin `web-1 deploy reason at budget` in the budget-exhausted arm.
    - Pin the deploy job's `::warning::peer fan-out degraded on web-1` through the existing job-level `assert_job` helper.
    - New self-test rows. Each is a `prg_row` with an ERE-escaped sed (`prg_row` runs `sed -E -i`) and a named fourth want-arg:
      - `ca_missing-dropped`: `s/unsigned\|ca_missing\)/unsigned)/`, red.
      - `tls_error-made-terminal`: `s/unsigned\|ca_missing\)/unsigned|ca_missing|tls_error)/`, red.
      - `budget-reason-dropped`: `s/web-1 deploy reason at budget/web-1 reason/`, red.
      - `degraded-warning-dropped`: `s/::warning::peer fan-out degraded/::notice::peer fan-out degraded/`, red.
    - Update the `rows_run` count from 7 to 11.
12. `apps/web-platform/infra/webhook-tls.test.sh`:
    - Rewrite Guard 2 per CTO F5 as amended by C3 (Guard 4 below).
    - Add the Edit 6 postcondition row.
    - Update the Guard 2 header comment and the FLOOR comment arithmetic.
    - Set `FLOOR` to the measured count, never below today's 176.
13. `plugins/soleur/test/preflight-discoverability-test.test.ts`: Edit 7.
14. `knowledge-base/engineering/operations/runbooks/betterstack-log-query.md`: Edit 5.
15. `plugins/soleur/skills/postmerge/references/deploy-status-debugging.md`: Edit 5.
16. `knowledge-base/engineering/architecture/decisions/ADR-346-private-network-tls-termination-for-deploy-webhook.md`: Edit 5, an append-only section (CTO C9).

## Files to Create

None.

## Implementation Phases

- **Phase 1 — RED first (`cq-write-failing-tests-before`).** Land test edits 7-12 (Files to Edit) against the unmodified scripts, workflow, alert and cert. Confirm each new row is red for its named reason: an `http` URL present, no `--cacert`, no `ca_missing`/`tls_error` slot, no `curl_rc`, `202000`, no `via=`, no terminal `ca_missing` arm, no budget reason line, the `toInt64(1)` scalar, no postcondition. Row (e) of test-06 is red on `HEAD` because `HEAD` reads the secret before filtering self: a self-only list with an absent hooks.json returns 1.
- **Phase 2 — Scripts.** Edit 1 (including the `cutover-inngest.sh` messages) and Edit 2. Run `bash -n` and `shellcheck` on both, `bash apps/web-platform/infra/cat-deploy-state.test.sh`, the affected `ci-deploy-test-0{1,4,6}*.sh` rows through the `ci-deploy.test.sh` entry point, and `python3 scripts/lint-shell-trace-credential-refusal.py --changed --base origin/main`, and `shellcheck scripts/cutover-inngest.sh`.
- **Phase 3 — Workflow, alert, cert and probe ratchet.** Edits 3, 4, 6 and 7. Run `bash apps/web-platform/infra/web-platform-release-peer-gate.test.sh`, `bash apps/web-platform/infra/webhook-tls.test.sh`, `bash apps/web-platform/infra/betterstack-alert-structure.test.sh`, `terraform -chdir=apps/web-platform/infra validate` (init with `-backend=false`), `bun test plugins/soleur/test/workflow-file-size.test.ts plugins/soleur/test/preflight-discoverability-test.test.ts`, and `actionlint` on the workflow. Run a non-targeted `terraform plan` (through the repo's existing plan wrapper, read-only) only if credentials are already in the session; otherwise the CI plan on the PR shows the postcondition evaluating clean.
- **Phase 4 — Docs, mutation proof, rollback dry run.** Edit 5 (runbook, debugging doc, ADR-346 section, and the superseded-suffix sweep). Apply each Guard 1 and Guard 2 mutation row below in a scratch copy and record the red output in `knowledge-base/project/specs/archive/20261218-104957-feat-one-shot-14081-peer-tls-pr2a/mutation-evidence.md` (Guards 3 and 4 carry theirs in-suite). Dry-run the rollback over the whole branch, not its last commit: on a scratch branch, `git diff origin/main...HEAD | git apply -R`, run every suite above, confirm green, discard. Run `python3 scripts/lint-encryption-posture.py --repo-sweep` and `bash plugins/soleur/test/c4-count-parity.test.sh`. Confirm `gh pr view 14349 --json closingIssuesReferences` is `[]`.

## Downtime & Cutover

- **Zero downtime.** No service restarts:
  - Neither script is a systemd unit.
  - `webhook.service` and `infra-config-install.sh` are untouched.
  - `apply-deploy-pipeline-fix.yml` copies the two scripts to both hosts.
  - `apply-web-platform-infra.yml` Leg 1 makes three in-place Better Stack updates: one exploration's `sql_query` and two alerts' `incident_cause`.
  - The Edit 6 postcondition changes no resource.
- **Ordering.** The merge starts three runs, and their order matters in two ways:
  - The release runs unordered against the two applies, as `apply-deploy-pipeline-fix.yml` itself notes. The two applies serialize on the concurrency group `terraform-apply-web-platform-host`.
  - A pending pipeline-fix run can be cancelled by a later push to main.

  Transport is safe in any order:
  - A release that runs the old scripts dials `:9000`, which stays open.
  - A release that runs the new scripts dials `:9443`, live since PR 1.
  - A mixed state (web-1 new, web-2 old) is harmless. web-2 never fans out (`deploy-peer` does not pass `SOLEUR_DEPLOY_PEERS`) and never reads peers (a peer has no `fanout_peers`).

  The risk is not transport. It is the pre-existing in-place overwrite: the pipeline-fix `file` provisioner rewrites web-2's `/usr/local/bin/ci-deploy.sh` while web-2 may be executing it for this merge's own deploy (CTO C5, tracked separately; see Risks). The post-merge checks below re-dispatch the release when the apply overlapped it.
- **Alert transition.** On apply the exploration reads `2 - 2 = 0` on today's data (plan-time readback above). A web-2 rebirth that keeps the host dark for over 15 min will now page; `egress_gw_probe_silent` already pages in the same window, so this adds no new class of page.
- **Rollback (CPO-5):** `git revert` of the squash-merge commit. It undoes the whole PR, because the squash merge is a single commit; the pre-merge dry run reverts the whole branch diff to match.
  - It restores `http://<peer>:9000` in both scripts (the listener is still `0.0.0.0:9000`), the `unsigned`-only terminal arm, the one-host SQL, the old messages and docs, and removes the postcondition and the ADR section.
  - The revert's own push runs the same two applies plus a release. That release may race the pipeline-fix apply exactly as the merge did. Once `apply-deploy-pipeline-fix.yml` for the revert SHA is green with parity, re-dispatch `web-platform-release.yml` if the revert's release started before it.
  - Zero destroys.
  - **If `git revert` conflicts (review UIR-4)**, for example because later commits touched the 7,000-line `ci-deploy.sh`: revert by file list instead. Restore only the client transport from the pre-merge commit: the `_peer_fetch` / `peers_json` hunks of `apps/web-platform/infra/cat-deploy-state.sh` and the `fan_out_to_peers` hunk of `apps/web-platform/infra/ci-deploy.sh` (`git checkout <squash-sha>^ -- <file>` for a file no later commit touched, hand-applied otherwise). Leave the postcondition, the alert SQL, the release workflow and the docs in place: the old scripts never write `ca_missing` or `tls_error`, so the new terminal arm stays inert. `:9000` is still bound, so the old transport works as soon as `apply-deploy-pipeline-fix.yml` delivers the scripts.
  - Estimated time to restore (not measured), either path: about 30 to 60 min, made of the revert PR's CI, the merge's `apply-deploy-pipeline-fix.yml` run with parity, and one re-dispatched release. Until the apply is green, the revert's own release can still dial `:9443` and fail.
  - PR 2b must not merge until PR 2a has been live through at least one green release (entry gate below), so a revert of 2a never strands a narrowed listener.

## Architecture Decision (ADR/C4)

### ADR

No new ADR. ADR-346 gets an append-only section, `## Peer Fan-out Client Cutover (#14081 PR 2a)` (Edit 5, CTO C9). Its D5 bullet (`toInt64(1)`, the `host_name` pin) and the §Consequences ":9000" statement become false at this merge, and an ADR must never state something false. Those lines get an inline superseded suffix and are not rewritten. PR 2b still flips the status to `accepted` (R8). The new slot classes are an implementation detail of ADR-068 constraint (c)'s peer verification, not a new decision. The cert postcondition enforces ADR-346's existing "Trust-anchor rotation" rule and adds no decision.

### C4 views

No C4 change in this PR. Checked against `model.c4`, `views.c4` and `spec.c4` for every element this PR touches: the external system Better Stack (already modelled, alert counts unchanged at 25: no alert added or removed), the containers web-1 and web-2 (`hetzner`), the private-net peer fan-out relationship (`model.c4:952` says only "/hooks/deploy still fans out to peers over the private net (ADR-068 Option B)", with no protocol or port claim to falsify), and the GitHub Actions release workflow (no new edge). `views.c4` and `spec.c4` contain no webhook, stunnel or `:9443` element. `c4-count-parity.test.sh` was green at plan time and is re-run in Phase 4. PR 2b updates `model.c4` with the listener narrowing.

## User-Brand Impact

- **If this lands broken, the user experiences:** a release of `app.soleur.ai` reaches web-1 but leaves web-2 on the previous build, and the release run goes red at "Verify peer deploy completion". A hotfix then reaches some of the user's requests and not others, and is reported as failed. Worse, a `ca_missing` false positive would fail every release on the first poll. No end-user or workspace data travels these hooks: they carry deploy triggers and deploy-status bodies only.
- **Split-version window (review UIR-1, CTO D3, 2026-12-18):** a degraded fan-out (web-1 deployed, web-2 never accepted the trigger) now fails the release run about 30–90 s after web-1 reports `ok_peer_fanout_degraded` (6 consecutive parseable polls with no peer at `exit_code=-1`; each poll is a `curl --max-time 10` read plus a 5 s sleep), not after the full 80-minute poll budget. The early stop can be a false red (PERF-6, 2026-12-18): a fan-out whose curl timed out after the POST was sent is classed `unreachable`, yet the peer may be deploying; if web-1's reads of that peer's status also fail (slot `error=unreachable`), no `exit_code=-1` is seen and the stop fires. It fails closed, and a re-run clears it. web-2 keeps serving the previous build until the cause is fixed and the release is re-dispatched.
- **True-positive `ca_missing` recovery (review UIR-2):** every release fails on its first poll until web-1's CA file is back, and there is no `:9000` fallback by design. Recovery is agent-runnable and needs no SSH: bump `reinstall_generation` on `terraform_data.webhook_tls_install` in `apps/web-platform/infra/server.tf` in a one-line PR. The merge's Leg 2 apply reinstalls the CA; then re-dispatch `web-platform-release.yml` (recipe: `plugins/soleur/skills/postmerge/references/deploy-status-debugging.md`, the `ca_missing` remedy). Estimated time to restore (not measured): about 30 to 60 min, made of the PR's CI, the merge's apply and one release.
- **Inngest verbs share the transport (review UIR-5, scope-out):** `scripts/cutover-inngest.sh`'s `op=quiesce-web` / `op=rollback` (via the `quiesce` / `enable` arms of `ci-deploy.sh`) ride the same `fan_out_to_peers` `:9443` path, so a `ca_missing` or `tls_error` on web-1 makes them exit 1 (`quiesced_peer_fanout_unaccepted`, `enabled_peer_fanout_unaccepted`) even when the local step succeeded. This is out of scope for user impact: web-2 runs no `inngest-server`, so no scheduled user work can be double-fired or missed. The operator reruns the op after the same CA or terminator fix.
- **If this leaks, the user's deploy workflow is exposed via:** a peer client that silently accepted an unverified certificate (`-k`, a dropped `--cacert`, or a `--proto` gap allowing `http://`) would let any `10.0.1.0/24` sibling impersonate a web host and receive HMAC-signed deploy triggers and deploy-status bodies (which carry host state and the deployed tag).
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** carried from the parent plan and ADR-346 (`brand_survival_threshold: single-user incident`): `deploy.` and the peer fan-out are the sole release path for every Segment B design partner, so one broken cutover blocks urgent fixes for all of them. CPO sign-off for the whole 3-PR rollout was given at plan time on 2026-12-17 (`APPROVED WITH CONDITIONS`, CPO-1 to CPO-6, parent plan §"Domain Review"); this plan meets CPO-3 (scope), CPO-5 (rollback recipe above) and CPO-6 (`soleur:engineering:review:user-impact-reviewer` at review time). CPO-1 (ledger honesty) binds PR 2b's ledger edit. CPO-2 (no public claim until the listener narrows) is a standing invariant across all three PRs. This PR makes no public claim, edits no ledger, and its ADR-346 section states that `:9000` stays open.

## Observability

```yaml
liveness_signal:
  what: "SOLEUR_WEBHOOK_TLS_HEALTH row from every host in var.web_hosts (soleur-web-platform, soleur-web-2), emitted by soleur-webhook-tls-health.timer; after this PR web-2's row carries peer_sessions=10.0.1.10:<n> after each release fan-out"
  cadence: "every 5 min per host; webhook_tls_probe_silent evaluates every 300 s over a 900 s window"
  alert_target: "Better Stack Logs alert soleur-webhook-tls-probe-silent-prd (email; paid-tier escalation policy when betterstack_paid_tier)"
  configured_in: "apps/web-platform/infra/betterstack-logs-alerts.tf (webhook_tls_probe_silent_sql, logtail_exploration_alert.webhook_tls_probe_silent)"

error_reporting:
  destination: "GitHub Actions web-platform-release.yml run log (::error:: annotations on the verify-peer-deploy job) and Better Stack Logs (ci-deploy syslog tag FANOUT: lines via Vector)"
  fail_loud: "a ca_missing peer slot fails the release job on first sight with '::error::web-1 cannot verify peer <ip> (reason=ca_missing) — web-1's CA file ... Lever: bump reinstall_generation on terraform_data.webhook_tls_install (web-1)' (before fix round 2, 2026-12-18: '::error::peer <ip> deploy failed (reason=ca_missing)'); every poll echoes each unresolved peer's 'slot error=<err>'; at budget the job prints '::error::web-1 deploy reason at budget: <reason>' then '::error::peer <ip> did not report completion ...'; the deploy job warns '::warning::peer fan-out degraded on web-1' as soon as web-1 reports ok_peer_fanout_degraded; fan-out failures log 'FANOUT: peer <ip> NOT accepted (HTTP <code> curl_rc=<rc> class=<tls_error|unreachable|http>)' or 'FANOUT: webhook TLS CA unavailable (<path>)'; error slots carry curl_rc"

failure_modes:
  - mode: "web-1's /etc/soleur/webhook-tls-ca.pem missing, unreadable or a symlink"
    detection: "cat-deploy-state.sh writes {\"error\":\"ca_missing\"} for every peer slot; ci-deploy.sh logs 'FANOUT: webhook TLS CA unavailable' and the deploy reason is ok_peer_fanout_degraded"
    alert_route: "web-platform-release.yml verify-peer-deploy job fails on the first poll (GitHub Actions failure notification)"
  - mode: "web-2 terminator presents a certificate the pinned CA does not verify, or refuses TLS 1.3 (curl rc 35/60/...)"
    detection: "peer slot {\"error\":\"tls_error\"}; FANOUT line class=tls_error curl_rc=<rc>; web-2's own SOLEUR_WEBHOOK_TLS_REFUSED row if its terminator self-check fails"
    alert_route: "verify-peer-deploy polls (each poll line shows slot error=tls_error). A SAN or certificate miss also degrades the fan-out, so the step usually stops early: about 30–90 s after web-1 reports ok_peer_fanout_degraded, once 6 consecutive polls see no accepted peer at exit_code=-1 ('the peers cannot converge this run'). Otherwise it fails at budget or DEADLINE_S. Better Stack monitor_send_failed for a terminator refusal"
  - mode: "web-2 terminator down or unreachable while the host is up (connection refused or timeout)"
    detection: "peer slot {\"error\":\"unreachable\"}; FANOUT class=unreachable (curl rc 7 or 28); web-2's health rows keep coming every 5 min with listener=0 tls13_ok=0, plus a user.crit SOLEUR_WEBHOOK_TLS_REFUSED row (review O-1, 2026-12-18: the earlier 'health rows stop' was wrong for this case)"
    alert_route: "verify-peer-deploy fails (about 30–90 s after web-1 reports ok_peer_fanout_degraded, see the last entry); Better Stack monitor_send_failed pages on the REFUSED row. webhook_tls_probe_silent stays at 0 here, because the health rows keep arriving"
  - mode: "web-2 host or its health timer dark (no rows at all)"
    detection: "web-2's SOLEUR_WEBHOOK_TLS_HEALTH rows stop; peer slot unreachable if a release runs"
    alert_route: "webhook_tls_probe_silent pages (value 1) once web-2 is silent 15+ min"
  - mode: "any web host's health timer, Vector Source 4 or journal stops shipping rows"
    detection: "webhook_tls_probe_silent value = number of silent roster hosts (> 0)"
    alert_route: "Better Stack email soleur-webhook-tls-probe-silent-prd"
  - mode: "a payload-derived SOLEUR_DEPLOY_PEERS token that is not digits-and-dots"
    detection: "FANOUT: peer <token> NOT accepted (... class=tls_error|unreachable); cat-deploy-state bad_peer slot"
    alert_route: "deploy job ::warning:: (ok_peer_fanout_degraded); verify-peer-deploy fails at budget with poll lines showing slot error=bad_peer if the token is an expected peer"
  - mode: "a host added to var.web_hosts whose private_ip is not in the webhook TLS cert's IP SANs (ignore_changes hides the drift)"
    detection: "tls_self_signed_cert.webhook_tls postcondition fails the plan (Edit 6)"
    alert_route: "the apply-web-platform-infra.yml / drift-detection plan run fails red before any host change"
  - mode: "web-1's fan-out was not accepted while its own deploy succeeded (ok_peer_fanout_degraded)"
    detection: "FANOUT: peer <ip> NOT accepted ... class=<c>; deploy-status reason ok_peer_fanout_degraded"
    alert_route: "deploy job ::warning:: immediately; verify-peer-deploy fails with '::error::web-1 deploy reason at budget: ok_peer_fanout_degraded — fan-out was not accepted; no retry occurs this run; see FANOUT: lines (Better Stack, tag ci-deploy)'. Since review D3 (2026-12-18) it no longer waits out the 4800 s (80 min) budget: when web-1 reports ok_peer_fanout_degraded and no unresolved peer is at exit_code=-1 for 6 consecutive parseable polls (each a curl --max-time 10 read plus a 5 s sleep, about 30–90 s), it breaks to the budget arm and exits 1"

logs:
  where: "Better Stack Logs source 2457081 via Vector (SYSLOG_IDENTIFIER ci-deploy for FANOUT lines, webhook-tls-health for health rows); GitHub Actions run logs for web-platform-release.yml"
  retention: "Better Stack Logs plan retention (hot ~40 min window plus archive); GitHub Actions log retention 90 days"

discoverability_test:
  command: "bash scripts/betterstack-query.sh --since 30m --grep SOLEUR_WEBHOOK_TLS_HEALTH --limit 5"
  expected_output: "SOLEUR_WEBHOOK_TLS_HEALTH"
  credentials_required: "Doppler soleur/prd_terraform BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} — the health rows come from private-network hosts and Better Stack Logs has no unauthenticated read path; deploy-status itself needs the webhook HMAC plus Cloudflare Access"
```

## Encryption Posture

```yaml
at_rest:
  - store: "none introduced or changed (this PR edits two client scripts, one workflow step and one Better Stack exploration's SQL)"
    mechanism: "not-applicable:no-store"
    evidence: "Files to Edit list above: no Terraform store resource, migration, volume, bucket or cache"
    defends_against: "not-applicable: no data at rest is added"
    does_not_defend: "the existing tmpfs keypair and /etc/default/webhook-tls-doppler exposures recorded in the parent plan and the deploy.soleur.ai ledger row, which this PR does not change"
    disclosed_as: "not-publicly-claimed"
    live_verification: "not-applicable:no-store"

in_transit:
  - connection: "web-1 ci-deploy.sh fan_out_to_peers -> peer web host :9443 (stunnel4) -> 127.0.0.1:9000 /hooks/deploy-peer"
    enforced_at: "apps/web-platform/infra/ci-deploy.sh fan_out_to_peers (curl --proto '=https' --proto-redir '=https' --tlsv1.3 --cacert \"$ca_file\", CA precheck before the secret read)"
    tls: "TLS 1.3 minimum (client --tlsv1.3, server sslVersionMin = TLSv1.3)"
    cert_verification: "on"
    does_not_defend: "a host root or root-equivalent User=deploy on any web host (the shared multi-IP-SAN keypair lets one compromised web host impersonate another's :9443); a reader of the R2 Terraform state holding the private key plus a 10.0.1.0/24 position; classical X25519 key exchange until #13777/#13778; the 0.0.0.0:9000 plaintext listener that stays open on every web host until PR 2b, reachable by any 10.0.1.0/24 sibling (HMAC still gates every hook)"
    disclosed_as: "not-publicly-claimed"
  - connection: "web-1 cat-deploy-state.sh peers_json/_peer_fetch -> peer web host :9443 (stunnel4) -> 127.0.0.1:9000 /hooks/deploy-status"
    enforced_at: "apps/web-platform/infra/cat-deploy-state.sh _peer_fetch (same flag set; ca_missing precheck in peers_json)"
    tls: "TLS 1.3 minimum"
    cert_verification: "on"
    does_not_defend: "same as the fan-out connection; additionally the deploy-status body is readable by any web host root, which holds the same HMAC secret"
    disclosed_as: "not-publicly-claimed"
```

The ledger row for `deploy.soleur.ai -> web-1 webhook` (`scripts/encryption-posture-ledger.json` ~line 1067) and the connector row (~line 778) keep their "fan-out still cleartext on :9000" text until PR 2b (CTO F4): they over-disclose for one PR cycle and never overclaim.

## Guard Contract

### Guard 1 — Peer clients dial only verified TLS 1.3 :9443 (test-06 T-9795, cat-deploy-state.test.sh peers rows)

**Property.** Every curl that targets a peer's `/hooks/deploy-peer` or `/hooks/deploy-status` uses `https://<peer>:9443`, carries `--proto '=https' --proto-redir '=https' --tlsv1.3 --cacert <ca_file>`, never carries `-k`/`--insecure`, and is never issued when the CA precheck fails.

**Assembly.** The chokepoints are the two functions every peer dial flows through: `fan_out_to_peers` in `ci-deploy.sh` (called by the deploy arm, the `quiesce`/`enable` actions and `restart vector`) and `_peer_fetch` in `cat-deploy-state.sh` (called only by `peers_json`). Both suites EXECUTE the function and assert on the recorded curl argv, not on source text. A census row in each script's own suite (test-06 row (h) for `ci-deploy.sh`, the `cat-deploy-state.test.sh` census row for `cat-deploy-state.sh`) catches a second dial site added outside the chokepoint: on non-comment lines, `git grep -nE '^[^#]*:9000/hooks'` prints nothing and `git grep -cE '^[^#]*"https://\$\{(peer|p)\}:9443/hooks/deploy-(peer|status)"'` is exactly 1.

**Mutation matrix:**

| # | Mutation (scratch copy) | Expected |
|---|---|---|
| 1 | Delete `--cacert "$ca_file"` from `fan_out_to_peers` | RED: T-9795-1 argv lacks `--cacert` |
| 2 | Add `-k` to `_peer_fetch` | RED: peers ARGV row finds `-k` |
| 3 | Revert `_peer_fetch` URL to `http://${p}:9000/...` | RED: ARGV `https://<ip>:9443` row and the census row |
| 4 | Second member: add a second, plaintext `curl ... "http://${peer}:9000/hooks/deploy-status"` after the compliant fan-out curl in `ci-deploy.sh` | RED: census row (two dial sites; a `:9000/hooks` hit) |
| 5 | Dispatch: rename `fan_out_to_peers` so the awk extraction yields an empty `fn.sh` | RED: T-9795-1's `-s fn.sh` and one-argv-line conditions |
| 6 | Move the CA precheck after the secret read | RED: the CA-absent row's "secret never read" condition (the absent hooks.json would log "webhook secret unavailable") |
| 7 | In `peers_json`, move the CA check below the secret/HMAC block | RED: the CA-absent row's `python3` PATH-shim records a call |
| 8 | Move the CA precheck above the self-filter (F2's original order) | RED: test-06 row (e), self-only list with the CA absent returns 1 |
| 9 | Drop the `via=https:9443` suffix from the accepted line | RED: T-9795-1's captured-log pin |

**Harness rows.** (a) Make `create_peer_curl_mock` ignore the URL (always answer from `10.9.9.1`'s fixtures) — the per-peer slot rows must go red, proving the mock reads the scheme and host. (b) Must-PASS: the unmodified tree, where T-9795-1 and the per-peer ok slot rows are green.

**Anchor.** No stored value: the guard compares executed argv to literals in the test file. Weakening needs the same diff to edit the script and the test, which review sees.

### Guard 2 — Slot taxonomy (cat-deploy-state.test.sh)

**Property.** For each fan-out peer token, the slot is exactly one of: the peer's JSON (200 + object), `bad_peer` (non-`^[0-9.]+$` token), `ca_missing` (CA precheck failed; no curl), `unsigned` (no signature), then, for a fetched peer, rc first: a non-zero rc gives `not_json` (status 200), `tls_error` (code 000 and rc in R6's set), `unreachable` (any other code-000 failure) or `http_<code>`, each with `curl_rc`; rc 0 gives the peer's JSON, `not_json` or `http_<code>`.

**Assembly.** `peers_json`'s single per-token `if/elif` chain and `_peer_fetch`'s rc-first `case` are the only producers of slot errors; the parallel and serial paths both call `_peer_fetch`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Map rc 60 to `unreachable` (drop it from the tls_error set) | RED: rc=60 fixture slot |
| 2 | Delete the `ca_missing` precheck | RED: CA-absent run yields curl calls and non-`ca_missing` slots |
| 3 | Swap the `ca_missing` and `unsigned` arms | RED: CA-absent + hooks-absent row expects `ca_missing` |
| 4 | Second member: the `tls_error` case matches only the first peer (e.g. a `[[ $p == 10.9.9.6 ]]` guard) | RED: the second `tls_error`-rc peer still expects `tls_error` |
| 5 | Dispatch: `peers_json` returns `{}` early | RED: existing per-peer rows and the `MIN_ASSERTIONS` floor |
| 6 | Drop rc 91 from one script's `tls_error` list only | RED: the literal-parity row |
| 7 | Check the code before the rc (`200` branch first) | RED: the 200+rc63 row expects `not_json` with `curl_rc` |
| 8 | Drop `curl_rc` from the `tls_error` slot | RED: table rows expect `"curl_rc":<rc>` |

**Harness rows.** (a) The mock exits 0 instead of the fixture rc — the `tls_error` rows must go red. (b) Must-PASS: the unmodified tree, where the ok, `http_403`, `not_json` and `bad_peer` slots keep their values.

**Anchor.** `MIN_ASSERTIONS` is a stored floor; its comment restates the arithmetic per row added, so a deleted row needs a visible floor edit.

### Guard 3 — Release gate fast-fails `ca_missing`, polls `tls_error` (web-platform-release-peer-gate.test.sh)

**Property.** In "Verify peer deploy completion", a slot error of `unsigned` or `ca_missing` ends the step red on first sight. Every other slot error keeps polling. At budget, the step names web-1's last deploy reason before the per-peer "did not report completion" lines. The deploy job warns as soon as web-1 reports `ok_peer_fanout_degraded`.

**Assembly.** The extracted step block (the suite's existing step-name extraction) and its single terminal `case` on `$PEER_ERROR`, whose arm patterns are awk-extracted from non-comment lines. The deploy-job warning is pinned through the existing job-level `assert_job`.

**Mutation matrix:** (in-suite `prg_row` rows)

| # | Mutation | Expected |
|---|---|---|
| 1 | `s/unsigned\|ca_missing\)/unsigned)/` (ERE, as `prg_row` runs `sed -E`) | RED (`ca_missing-dropped`) |
| 2 | `s/unsigned\|ca_missing\)/unsigned\|ca_missing\|tls_error)/` | RED (`tls_error-made-terminal`) |
| 3 | `s/web-1 deploy reason at budget/web-1 reason/` | RED (`budget-reason-dropped`) |
| 4 | `s/::warning::peer fan-out degraded/::notice::peer fan-out degraded/` | RED (`degraded-warning-dropped`) |
| 5 | Existing `fail-open` (`::error::peer` -> `::warning::peer`) still reds with the new arm | RED |

**Harness rows.** The suite's `rows_run` count (raised 7 -> 11) fails if a row is deleted. The existing `unpinned-text` green row stays the must-PASS input.

**Anchor.** `rows_run -eq 11` is a stored count paired with named rows (set identity), not a bare floor.

### Guard 4 — N-host `webhook_tls_probe_silent` (webhook-tls.test.sh Guard 2 / g2.py)

**Property.** Every `logtail_exploration*` block named `webhook_tls_probe_silent*` reads `greatest(toInt64(${length(var.web_hosts)}) - toInt64(count(DISTINCT host_name)), 0)`. It filters rows by `SYSLOG_IDENTIFIER = <soleur-webhook-tls.sh LOG_TAG>` and `startsWith(message, <health marker>)`, with no `host_name` conjunct, so its value is 0 only when every roster host emitted. Each alert keeps `higher_than 0`, `treat_as_zero`, 300/900 s and its Leg-1 `-target` lines.

**Assembly.** `g2.py` quantifies over every matching block, as today (CTO F5 as amended by C3). For each block it:

- asserts the literal `toInt64(${length(var.web_hosts)})` in the scalar;
- negative-asserts any `host_name') = '` conjunct;
- evaluates the parsed WHERE conjuncts on synthesized rows at N=2: {web-1, web-2} -> 0, {web-1} -> 1, {web-2} -> 1, {} -> 2, refusal-only -> 2.

There is no N resolver. Terraform resolves the interpolation, and the literal assertion pins that it is used.

**Mutation matrix:** (in-suite `_G2M` rows)

| # | Mutation | Expected |
|---|---|---|
| 1 | `m2a`: re-add `AND JSONExtractString(raw, 'host_name') = 'soleur-web-platform'` | RED (negative assert; the healthy two-host window reads 1) |
| 2 | `m1c`: re-pin `toInt64(1)` | RED (literal assert; the web-2-only window reads 0) |
| 3 | `m2c`: drop the `SYSLOG_IDENTIFIER` conjunct | RED (doppler-quoting rows count) |
| 4 | `m3a` / `m3b` retargeted: drop `greatest(..., 0)` / the `toInt64` casts on the new scalar | RED |
| 5 | Existing `m1a`, `m1b`, `m4`, `m5`, `mh2`, row 6 (compliant duplicate after a mutated first alert) | RED (second member stays covered) |
| 6 | Hard-code `toInt64(2)` | RED at the literal assert |
| 7 | Delete the Edit 6 `postcondition` from `tls_self_signed_cert.webhook_tls` | RED (static postcondition row) |

**Harness rows.** (a) A `_G2M` row whose SQL keeps the literal but drops `count(DISTINCT` must go red, so the evaluation cannot pass on the literal alone. (b) Must-PASS: the existing H1 (SQL reflowed, attributes shuffled).

**Anchor.** No stored value beyond `FLOOR`. The literal is compared to a string in the test, and `FLOOR`'s comment restates the arithmetic per row added.

## Acceptance Criteria

### Pre-merge

- [x] On non-comment lines, `git grep -nE '^[^#]*:9000/hooks' -- apps/web-platform/infra/ci-deploy.sh apps/web-platform/infra/cat-deploy-state.sh` prints nothing.
- [x] `fan_out_to_peers` and `_peer_fetch` each carry `--proto '=https' --proto-redir '=https' --tlsv1.3 --cacert "$ca_file"` and `https://${...}:9443/hooks/deploy-{peer,status}`. Guard 1 rows are green in test-06 and `cat-deploy-state.test.sh`.
- [x] CA precheck behaves as specified:
  - An absent, symlinked, directory or mode-000 CA makes fan-out return 1 before the secret read and log `FANOUT: webhook TLS CA unavailable`.
  - A self-only list returns 0 before any check (C12).
  - With the CA absent, every peer slot is `ca_missing`, there are zero curl calls, and `python3` is never invoked.
- [x] `tls_error` for rc 35/51/58/59/60/66/77/83/90/91 with code 000, and `unreachable` for other 000s. Both scripts' rc lists are literally identical (parity row). Error slots carry `curl_rc`, and 200 with rc 63 gives `not_json` (Guard 2).
- [x] Fan-out classifier: 202 with rc 28 counts as accepted, 502 with rc 56 gives `class=http`, and the accepted line ends `via=https:9443` (C14, C7).
- [x] `write_state` and its comment are unchanged (`git diff origin/main...HEAD -- apps/web-platform/infra/ci-deploy.sh` touches no line inside `write_state`), and test-02's `assert_self_filter_parity` plus the new `.reason == "ok"` row are green.
- [x] `web-platform-release.yml` behaves as specified:
  - The terminal arm patterns are exactly `{unsigned, ca_missing}`.
  - The budget arm prints `web-1 deploy reason at budget`.
  - The deploy job carries `::warning::peer fan-out degraded on web-1`.
  - `web-platform-release-peer-gate.test.sh` is green with `rows_run -eq 11`.
  - `actionlint` is clean.
  - **Amended 2026-12-18 (ship advisor):** the self-test now pins `rows_run -eq 23` (rows added in review fix round 1), and `actionlint` reports no finding beyond the four `SC2034 SIG appears unused` warnings `origin/main` already has. Verified by CI `deploy-script-tests` (1/4..4/4, which glob every `apps/web-platform/infra/*.test.sh`) green on 52e73d74dc.
- [x] The `webhook_tls_probe_silent_sql` heredoc body equals Edit 4's block after whitespace normalization. Compare `awk '/webhook_tls_probe_silent_sql = <<-SQL/{f=1;next} f&&/^ *SQL$/{exit} f' apps/web-platform/infra/betterstack-logs-alerts.tf | tr -s '[:space:]' ' '` with the plan block passed through the same `tr`.
  - **Amended 2026-12-18 (CTO D5):** the live block adds `AND JSONExtractString(raw, 'host_name') IN (${local.webhook_tls_roster_in})` to Edit 4's text (roster scope, which also excludes empty names); the rest matches Edit 4 after whitespace normalization.
- [x] Alert-suite gates are green:
  - `webhook-tls.test.sh` is green at the new measured `FLOOR` (>= 176), including the postcondition row.
  - `betterstack-alert-structure.test.sh` is green.
  - The alert count is unchanged.
- [x] `webhook_tls_peer_absent`'s SQL is unchanged: the diff of its block shows only the `incident_cause` sentence and one comment line.
- [ ] `tls_self_signed_cert.webhook_tls` carries the Edit 6 postcondition. `terraform validate` is clean, and the PR's CI plan evaluates the postcondition clean with no resource change for the cert.
- [x] `BASELINE_DECLARED_PROBES` is 122, and `bun test plugins/soleur/test/preflight-discoverability-test.test.ts plugins/soleur/test/workflow-file-size.test.ts` is green.
- [x] Every suite is green locally, and CI's required checks are green on the pushed head:
  - `cat-deploy-state.test.sh` (`MIN_ASSERTIONS` >= 167);
  - `ci-deploy.test.sh`, all `ci-deploy-test-0*` parts;
  - `web-platform-release-peer-gate.test.sh`;
  - `webhook-tls.test.sh`;
  - `betterstack-alert-structure.test.sh`;
  - `web-hosts-generic.test.sh` (`IP_CEIL` and `KEY_CEIL` unchanged).
  - Verified by CI `deploy-script-tests` (1/4..4/4, which glob every `apps/web-platform/infra/*.test.sh`) green on 52e73d74dc; `FLOOR=193`, `MIN_ASSERTIONS=207`. The local affected battery is the blocking infra gate (#6480) and is recorded in the PR Test plan.
- [x] Lint and gate checks are clean:
  - `shellcheck` on `ci-deploy.sh`, `cat-deploy-state.sh` and `scripts/cutover-inngest.sh`;
  - `python3 scripts/lint-shell-trace-credential-refusal.py --changed --base origin/main`;
  - `python3 scripts/lint-encryption-posture.py --repo-sweep` (PASS);
  - `bash plugins/soleur/test/c4-count-parity.test.sh`.
  - **Amended 2026-12-18:** `shellcheck` on the three scripts reports exactly the findings it reports on their `origin/main` copies (no new finding); the other three are clean.
- [x] The three `ci-deploy.sh` `FAILED:` fan-out messages and the two `cutover-inngest.sh` `::error::` messages name TLS/CA and point at `FANOUT: peer` lines. Each `cutover-inngest.sh` message keeps "Do NOT SSH the host."
- [x] ADR-346 has the appended `## Peer Fan-out Client Cutover (#14081 PR 2a)` section. Every hit of `grep -nE 'toInt64\(1\)|remains on .:9000' knowledge-base/engineering/architecture/decisions/ADR-346-*.md` carries the superseded suffix, and the ADR status is unchanged.
- [x] Files that stay PR 2b's are untouched: `git diff --quiet origin/main...HEAD -- scripts/encryption-posture-ledger.json knowledge-base/engineering/architecture/diagrams/ apps/web-platform/infra/cloud-init.yml apps/web-platform/infra/infra-config-install.sh apps/web-platform/infra/firewall-9000-deny.test.sh` exits 0.
- [x] Every Guard 1 and Guard 2 mutation row is recorded red, from scratch copies, in `knowledge-base/project/specs/archive/20261218-104957-feat-one-shot-14081-peer-tls-pr2a/mutation-evidence.md`. The rollback dry run is recorded there too (whole-branch `git apply -R` on a scratch branch, all suites green). **Amended 2026-12-18 (ship advisor):** the evidence is split across `mutation-evidence-ws-a.md`, `-ws-b.md` and `-ws-d.md`; the rollback dry run (`mutation-evidence-ws-a.md`, "Rollback dry run") shows the reverted tree is byte-identical to the merge base, which CI measured green, in place of a separate all-suites run.
- [x] `soleur:engineering:review:user-impact-reviewer` ran in review (CPO-6), and each of its findings is fixed or answered in the PR.
- [x] Within 60 minutes before merge (CPO-4), `doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 20m --grep 'SOLEUR_WEBHOOK_TLS_HEALTH ' --limit 20` shows rows from both `soleur-web-platform` and `soleur-web-2`. Otherwise the widened alert would page on merge. Verified 2026-12-18 ~12:50 UTC on head 716cb650: 8 rows each from `soleur-web-platform` (10.0.1.10:9443) and `soleur-web-2` (10.0.1.11:9443), `unit=active fetch_rc=0 listener=1 tls13_ok=1 tls12_refused=1`, one served cert fingerprint.
- [x] `gh pr view 14349 --json closingIssuesReferences` is `[]`, and the PR body says `Ref #14081`.

### Post-merge (automated reads, no SSH)

`<sha>` is the squash-merge commit. Every dispatch below is followed by a `gh run watch <id> --exit-status` (hr-dispatch-async-must-arm-watch).

- [ ] **Pipeline-fix apply:** `gh run list --workflow apply-deploy-pipeline-fix.yml --commit <sha> --json databaseId,status,conclusion,updatedAt --limit 5` shows a `success` run.
  - Its "Verify deploy-script parity (web-1 status arm)" step passed. This checks web-1 only, which is the host that runs both changed client paths.
  - Its "Post-apply full-root drift plan" step evaluated the cert postcondition clean.
  - If no successful run exists for `<sha>` (cancelled by a later push, or failed, including a CF Tunnel SSH bridge `forward_down`), re-dispatch with `gh workflow run apply-deploy-pipeline-fix.yml --ref main` and watch it. If a later commit already shipped a green run, use that run.
- [ ] **Infra apply:** `gh run list --workflow apply-web-platform-infra.yml --commit <sha> --json databaseId,conclusion --limit 5` is green.
  - `gh run view <id> --log | grep -E 'will be updated in-place|Plan:' | head -20` shows exactly three in-place updates among the webhook_tls resources: the exploration's `sql_query` and two alerts' `incident_cause`. There are no creates or destroys.
  - The exploration's `sql_query` read back through the Better Stack API matches Edit 4 after whitespace normalization.
- [ ] **First release after the apply:** let `T` be the `updatedAt` of the pipeline-fix run. `gh run list --workflow web-platform-release.yml --json databaseId,createdAt,conclusion --limit 10` gives the first run with `createdAt >= T`.
  - Its `verify-peer-deploy` is green, and its log has no `ca_missing`, `tls_error` or `::warning::peer fan-out degraded`.
  - If the merge's own release started before `T` (it raced the apply; CTO C5) and no later release starts within 30 min of `T`, dispatch `gh workflow run web-platform-release.yml --ref main` and watch it. That redeploys the tag the merge already released.
- [ ] **Better Stack readback** after that release, through `doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh`:
  - `--since 60m --grep 'via=https:9443' --limit 5` returns a `FANOUT: peer 10.0.1.11 accepted deploy (HTTP 202) via=https:9443` line from `soleur-web-platform`. This proves the new `ci-deploy.sh`.
  - Within 16 min of that line, `--grep 'SOLEUR_WEBHOOK_TLS_HEALTH ' --since 20m` returns a `soleur-web-2` row carrying `peer_sessions=10.0.1.10:<n>` with n >= 1. This proves both peer paths cross `:9443`.
- [ ] **Alert state:** 30 min after the infra apply, `soleur-webhook-tls-probe-silent-prd` has no open incident. Read it through the Better Stack API, as `scripts/followthroughs/egress-gw-probe-silent-12180.sh` does for its alert.

### PR 2a -> PR 2b entry gate

All post-merge items above are green and recorded as a comment on #14081, with run ids and row timestamps, before PR 2b's plan is executed.

## Test Scenarios

- Fan-out happy path: 202 from `https://10.9.9.9:9443/hooks/deploy-peer`, the signature on stdin, `--cacert <fixture>` in argv, and the accepted line ending `via=https:9443`.
- Fan-out with the CA absent, symlinked, a directory or mode 000: rc 1, no curl, no secret read, `webhook TLS CA unavailable`.
- Fan-out with a self-only list and no CA or hooks.json: rc 0 and silent.
- Fan-out to a TLS-failing peer (stub rc 60): rc 1, `class=tls_error curl_rc=60`. Every rc in the set and the four `unreachable` controls are table-driven. The restart-vector arm gives `vector_peer_fanout_unaccepted`.
- Fan-out: 202 with rc 28 is accepted; 502 with rc 56 gives `class=http`.
- Peers merge, mixed set (ok, a failing verdict, rc 7, every `tls_error` rc, 403, non-JSON, 200 with rc 63, a bad token): each slot is as Guard 2 specifies, with `curl_rc` on curl-produced errors.
- Peers merge with the CA absent: every slot is `ca_missing`, the hook exits 0, `.exit_code` is preserved, and `python3` is never run.
- Release gate: a `ca_missing` slot goes red on the first poll. A `tls_error` slot keeps polling, and the budget arm then prints web-1's reason and the per-peer lines.
- Alert at N=2: rows {web-1, web-2} give 0; {web-1} gives 1; {web-2} gives 1; {} gives 2; refusal-only gives 2.
- Cert: a `var.web_hosts` entry whose IP is not in the cert's SANs fails the postcondition. This is covered by the static row and by the plan-time behaviour in Terraform's docs; no live mutation is run.

## Domain Review

**Domains relevant:** engineering, product (sign-off carried; UI tier NONE)

### Engineering

**Status:** reviewed
**Assessment:** All rulings live in `knowledge-base/project/specs/archive/20261218-104957-feat-one-shot-14081-peer-tls-pr2a/decision-challenges.md`:

- R5, R6 and R8, carried from the parent plan.
- F1-F6, ruled at plan time on 2026-12-17.
- C1-C14, ruled after plan review on 2026-12-17.

C1 reversed F3 (no token check). C2 amended F6 (budget reason line plus deploy warning, no per-peer tracking). C3 reversed F5's resolver. C9 amended F4 (ADR-346 append-only section). C11 amended R6 (seam name `SOLEUR_WEBHOOK_TLS_CA_FILE`). C12 amended F2's order (self filter first).

### Product

**Status:** reviewed (carried)
**Assessment:** CPO sign-off for the 3-PR rollout (CPO-1 to CPO-6, 2026-12-17) covers this slice. The plan-review CPO seat's conditions are applied:

- CPO-2 is a standing invariant across all three PRs.
- CPO-4 is a pre-merge health re-read.
- CPO-5 is the rollback re-dispatch.
- CPO-6 is the user-impact-reviewer AC.

There is no user-facing surface, no UI file and no public claim. Product/UX Gate tier: NONE (no `.tsx`, page or layout file).

Legal (GDPR gate) did not fire: no schema, migration, auth flow, API route or regulated-data surface, no new processing activity and no new distribution surface. The infrastructure routing gate did not fire: no new infrastructure. The Terraform changes are in-place Better Stack text updates and a `postcondition` on an existing resource, which changes no resource.

## Risks & Mitigations

1. **Every mocked fan-out row breaks on the new precheck.** Mitigation: the CA fixture is exported in test-01's shared bootstrap, in each extracted-function harness, and right after `create_peer_curl_mock`. Before Phase 2, run `git grep -n 'SOLEUR_DEPLOY_PEERS=' apps/web-platform/infra/ci-deploy-test-0*.sh` and give every hit a fixture in scope. Test-02's `.reason == "ok"` row catches a fixture that is silently missing.
2. **A `ca_missing` false positive fails every release.** The precheck tests `-f`, `-r` and `! -L` on a file that three independent paths install with mode `0644`. rc 77 (a CA that curl cannot load) is deliberately `tls_error`, not terminal (R6). A CA reinstall's unlink-then-create gap is microseconds against a 5-second poll (CTO C8); a false fail costs a re-run.
3. **A persistent `tls_error` (for example a wrong CA after a rotation step) burns the full poll budget.** Accepted (CTO F6 and C8 dissent). Every poll line shows `slot error=tls_error` and the slot's `curl_rc`, so the run log names the cause. The Edit 6 postcondition closes the main way rc 60 would persist.
4. **A web-3 added to `var.web_hosts` without a cert rotation.** `ignore_changes = [ip_addresses]` would hide the missing SAN, and every dial to web-3 would fail with rc 60. Mitigation: the Edit 6 postcondition refuses the plan, and the runbook names the rotation. Leg 1 targets the cert and the post-apply drift plan is untargeted, so both evaluate the postcondition. Plan-time evaluation on an `ignore_changes` no-op is the Edit 6 open question.
5. **The widened alert pages when a web-2 rebirth keeps the host dark for over 15 min.** `egress_gw_probe_silent` already pages in the same window, and the runbook paragraph documents it. CPO-4's pre-merge re-read stops a merge into an already-silent host.
6. **Mixed-script window during delivery.** Harmless for transport: web-2 never dials peers, and `:9000` stays open.
7. **The pipeline-fix apply overwrites `ci-deploy.sh` in place while a deploy runs it** (a pre-existing hazard, CTO C5). Tracked in #14352 (stage-and-rename under the deploy lock). Bound: web-1 keeps serving, and verify-peer-deploy fails closed. The post-merge AC re-dispatches the release when the apply overlapped it.
8. **The CF Tunnel SSH bridge is down during the pipeline-fix apply.** The bridge carries web-2 delivery and web-1's SSH-provisioner dependencies, so its unavailability fails the apply closed. web-1 may keep the old scripts, so the release dials `:9000`, which is still open. web-2 keeps the old script, which it never uses to dial. The post-merge AC re-dispatches the apply. No transport break is possible in this PR.
9. **A workflow parse error in an edited step.** Phase 3 runs `actionlint` plus the peer-gate suite. Both edits stay plain bash.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. This one is filled; keep it filled through edits.
- Do not write `Closes #14081` anywhere in the PR body or commits: PR 2b closes it.
- `--disable` must stay the first curl argument in both scripts, and the signature must stay on stdin `--config -` (lint Rule E).
- `ca_file` lives in `peers_json`'s scope so the backgrounded `_peer_fetch` sees it. `peers_json` gates the secret/HMAC block on `ca_ok`, not only the per-token chain.
- The env seam is `SOLEUR_WEBHOOK_TLS_CA_FILE` (a path). `WEBHOOK_TLS_CA` is the Doppler secret holding PEM content; do not conflate them (CTO C11).
- Do not rename `webhook_tls_probe_silent*` resources: the `-target` lines and five drift guards anchor on those names.
- No comment inside `fan_out_to_peers` may contain `--max-time` (test-04 counts it), and no test fixture may add a `10.0.1.x` or `"web-1"` literal (`IP_CEIL`/`KEY_CEIL` ratchets).
- The fan-out classifier is status-line first (`202` wins over a non-zero rc). `_peer_fetch` is rc first (a body from a failed transfer is never trusted). The difference is deliberate (CTO C14 vs C4).
- The encryption-posture ledger and the ADR-346 status flip stay in PR 2b. A reviewer suggesting a ledger edit here should be pointed at CTO F4. ADR-346 gets only the append-only section and superseded suffixes (C9).
