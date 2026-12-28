---
title: "feat(pqc): enable TLS 1.3 X25519MLKEM768 on Inngest stunnel4 private link and add crypto-agile rotation plan for long-lived certs"
type: feat
date: 2026-12-28
slug: feat-inngest-stunnel-pqc-cert-rotation
branch: feat-one-shot-13778-inngest-stunnel-pqc
issue: 13778
priority: p2-medium
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
related_prs: [13836, 13910, 13938, 13965, 14484, 14583, 14601, 14869]
---

# feat(pqc): enable TLS 1.3 X25519MLKEM768 on Inngest stunnel4 private link and add crypto-agile rotation plan for long-lived certs

> Note: No branch `spec.md` exists for `feat-one-shot-13778-inngest-stunnel-pqc`. Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-28
**Sections enhanced:** 11 (`Overview`, `Research Insights`, `Hypotheses`, `Implementation Phases 1–6`, `Files to Edit`, `User-Brand Impact`, `Observability`, `Guard Contract`, `Scope Check`, `Acceptance Criteria`, `Dependencies & Risks`)
**Research & review agents used:** `soleur:engineering:review:security-sentinel`, `soleur:engineering:review:observability-coverage-reviewer`, `soleur:engineering:review:user-impact-reviewer`, `Precedent-Diff & Implementation-Realism Research (§4.4/§4.45)`, `Network-Outage Deep-Dive & Test-Registry Audit (§4.5)` (following 6-agent `soleur:plan-review` panel: `typescript-reviewer`, `code-simplicity-reviewer`, `architecture-strategist`, `spec-flow-analyzer`, `cto` DevEx lens, `cpo` strategy lens, plus Phase 4.5 Scoped Advisor).

### Key Improvements

1. **Closed Critical 2nd-Cert `NODE_EXTRA_CA_CERTS` Escalation & SAN Smuggling (`security-sentinel` H1, `user-impact-reviewer` Finding 1):** Upgraded `_inngest_link_validate_ca` from a deny-list to a positive `^[[:space:]]*CA:FALSE$` + exact IP-only SAN allowlist (`IP Address:10.0.1.40`, parameterized for loopback tests) + duplicate DER SHA-256 rejection + NUL-byte/strict alternating PEM checks, blocking X.509v1 CA escalation and external-domain (`DNS:api.anthropic.com`) SAN smuggling in slot #2.
2. **Closed Multi-PEM Smuggling & Probe Parity Gaps (`security-sentinel` H2/M2/M3, `user-impact-reviewer` Finding 3, `observability-coverage-reviewer` P1):** Enforced single-cert `X509Certificate` + `!x.ca` + canonical `x.toString()` in `proxy-tls.ts`, `RELAY_PROBE_JS`, and `PQC_PEER_KEX_JS` (with `NODE_TLS_REJECT_UNAUTHORIZED === "0"` fail-closed guard and `try/catch` around `tls.connect`); switched `logProxyCertExpiryAtStartup()` to `reportSilentFallback(null, ...)` (`#8629` tag preservation) + once-per-boot `log.warn(..., "proxy-tls: cert loaded")` surviving `app_container_warn_filter`; added PR 1 → PR 2 dual-host convergence gate in `proxy-tls-rotation.md`.
3. **Hardened `soleur-inngest-tls` KEX Parsing & `stunnel4` Server Preference (`security-sentinel` H4/M1, `observability-coverage-reviewer` P1):** Added `options = CIPHER_SERVER_PREFERENCE` inside `[inngest]`; bounded `$sc` strictly between `-----END CERTIFICATE-----` and `Verify return code:` (blocking pre-Verify cert-subject CN spoofing), stripped `ECDH,` prefix + `bits` suffix with `head -n 1` + `LC_ALL=C`, and preserved empty `served_sha256=` on `listener=0` (`inngest-host.test.sh:1109`).
4. **Hardened `inngest-stunnel-pqc-13778.sh` & 3-PR Rotation Runbooks (`security-sentinel` H3/H5, `observability-coverage-reviewer` P1):** Eliminated ClickHouse SQL interpolation of inner `.raw.dt` (using outer `.dt` + local epoch comparison), anchored `ci-deploy` `.message` regex against `SSH_ORIGINAL_COMMAND` log spoofing, pinned `^[0-9a-f]{64}$` SHA-256 equality and `skipped=exec_failed` -> `exit 1`, and split runbook PR 3 retirement into PR 3a (`removed { destroy = false }` while retaining `-target=`) → PR 3b (delete tombstone + `-target=`) with a bold boot-fatal warning against adding `*_NEXT` secrets to `soleur-inngest/prd`.
5. **Closed Sibling-Suite & Self-Audit Gaps (`Network-Outage & Registry Audit`, `§4.45 Post-Edit Self-Audit`):** Added `ci-deploy-test-07-relay-hostkey-footer.sh` (`PE-10`), `scripts-shard-manifest.test.sh` (`regenerate-shard-manifest.py`), `test-affected-kb-consumers.test.sh`, and `lint-infra-no-human-steps.py --changed --base origin/main` to `AC-9`; corrected `origin-tls-mint.md` serial -> `fingerprint256`/`notAfter`; fixed stale `ci-deploy.sh:7022` and `Split Assessment` file/root counts (`29` files across `5` roots).

### New Considerations Discovered

- `inngest_terminator_filter` `LOG5` regexes in `vector.toml:685-707` were measured on `stunnel4` 5.72; Phase 5 now includes a read-only Better Stack check confirming healthy `LOG5` lines still drop under Ubuntu 26.04 `stunnel4` 5.76+ so the 8,000 rows/day quota never burns silently.
- Phase 5 pre-flight now also checks for zero active Claude crons before `inngest-host-replace` so an emergency `action=off` rollback cannot stall up to 4200 s behind a running cron drain.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform)

## Overview

Wave 3.2 of Epic `#13780` (Post-Quantum Cryptography Migration). All five Hetzner cattle hosts — including the dedicated Inngest singleton `soleur-inngest` (`10.0.1.40`, server `183063229`, replace run `51981820935`) — are now live on Ubuntu 26.04 LTS with OpenSSL 3.5+ (`#13777` closed via PR `#14869`), and both web-platform app containers (`web-1` and `web-2`) run Node 24.23.0 / OpenSSL 3.5.9 (`#13769` closed via PR `#13836` / `#14484`). However, `soleur-inngest-tls.service` (`stunnel4` on `10.0.1.40:8443 -> 127.0.0.1:8288`) still configures global `sslVersionMin = TLSv1.2` and TLS 1.2 `ciphers = ECDHE+AESGCM:ECDHE+CHACHA20` without `X25519MLKEM768` hybrid key exchange or KEX telemetry, and our long-lived internal/origin TLS certificates (`inngest-tls.tf`, `proxy-tls.tf`, `origin-tls-mint.md`) lack zero-downtime overlap primitives and crypto-agile rotation rehearsals.

Following the established Wave 1 / Wave 3.1 two-PR discipline (ADR-343 C1/C6, Epic `#13780` No Standing Delegation, and CTO Binding Rulings T1–T7):

1. **PR 1 (`Ref #13778`, this branch):**
   - Upgrades `/etc/soleur/inngest-tls.conf` in `apps/web-platform/infra/cloud-init-inngest.yml` to service-level TLS 1.3 (`sslVersionMin = TLSv1.3`, `curves = X25519MLKEM768:X25519:prime256v1`, `ciphersuites = TLS_AES_256_GCM_SHA384:TLS_CHACHA20_POLY1305_SHA256:TLS_AES_128_GCM_SHA256`, `options = NO_TICKET`, `renegotiation = no`), preserving classical TLS 1.3 fallback for `web-1`'s Ubuntu 24.04 OpenSSL 3.0 host-side `curl` probes while prioritizing `X25519MLKEM768` for OpenSSL 3.5+ peers. Does **not** rotate `prevent_destroy` `inngest_link` key/cert.
   - Extends `/usr/local/bin/soleur-inngest-tls` (`tls-health`) to parse `tls_proto` and `tls_kex` from its existing `openssl s_client` call (bounded strictly before `Verify return code:`) while reclaiming redundant blank lines in `cloud-init-inngest.yml` script blocks so `inngest-userdata-budget.sh` holds `headroom >= 400 B` (above the `384 B` floor).
   - Adds a dedicated, bounded, non-blocking post-swap `pqc_inngest_kex_probe` in `apps/web-platform/infra/ci-deploy.sh` (sibling to `pqc_peer_kex_probe`) so `web-1` and `web-2` Node 24 containers directly prove `10.0.1.40:8443` negotiates `TLSv1.3` + `X25519MLKEM768` over the wire.
   - Retires the completed `#10136`/`#11215` soak probe (`scripts/followthroughs/inngest-tls-soak-10136.{sh,test.sh}`) while keeping the `:8288` nftables accept intact through this cutover (preserving `action=off` emergency rollback and `#11708` fresh `web-2` first boot, with physical `:8288` removal sequenced onto `#11708` + `#10539`).
   - Wires real zero-downtime crypto-agile cert-rotation overlap primitives + hermetic rehearsals + updated runbooks for all three long-lived cert families:
     - `inngest-tls.tf` / `ci-deploy.sh` (`_inngest_link_validate_ca` 1–2 cert per-block validation, 16 KiB/24 KiB caps for future ML-DSA certs, ADR-346 3-PR `*_next` procedure in `inngest-server.md` without lifting `prevent_destroy` or falling back to plaintext `:8288`).
     - `proxy-tls.tf` / `proxy-tls.ts` (`PROXY_TLS_CA_ACCEPT_ALSO` multi-anchor support swept across `session-proxy.ts`, `exec-forward-client.ts`, and `ci-deploy.sh` `RELAY_PROBE_JS` + `PQC_PEER_KEX_JS`; `prevent_destroy = true`, remove `early_renewal_hours = 720`, add `ignore_changes = [ip_addresses, dns_names]` + roster `postcondition` in `proxy-tls.tf`; live-TLS-socket rehearsal test).
     - `origin-tls-mint.md` (crypto-agile ML-DSA / hybrid Origin CA readiness checklist, `MC_MIN_DAYS_ISSUED`, `CLOUDFLARE_ORIGIN_CA_ROOTS` `2029-08-15` trigger, `CF_API_TOKEN_ORIGIN_CA` `2027-02-20` renewal trigger, `#12743` AOP coordination, verified `replace=true` rehearsal).
   - Retargets `scripts/encryption-posture-ledger.json` `connections[27]` (`deploy.soleur.ai -> web-1 webhook`) from `#13778` to `#12867` while keeping `connections[5]` (`web -> inngest`) at `classical-exception` / `disclosed_as: "not-publicly-claimed"` until live proof.
   - Ships `scripts/followthroughs/inngest-stunnel-pqc-13778.sh` + `.test.sh` to verify both `soleur-inngest` `tls-health` and web-container `pqc_inngest_kex_probe` post-replace, and appends dated addenda to `ADR-294` and `ADR-118`.
2. **Post-Merge Operator-Authorized Production Acts (No Standing Delegation on Epic `#13780`):**
   - `apply-web-platform-infra.yml` `apply_target=inngest-host-replace` (`plan_only=true` rehearsal → verbatim owner-authorized live replace) → `cutover-inngest.yml -f op=resume` (owner `inngest-cutover` approval) → post-resume web deploy emitting `pqc_inngest_kex_probe`.
3. **PR 2 (`Closes #13778`, follow-up after live probe PASS):**
   - Promotes `connections[5]` in `scripts/encryption-posture-ledger.json` to `min_tls_version: "1.3"`, `pqc_kex: "hybrid-mlkem"`, removes `pqc_exception`, records cited live evidence + classical fallback residual in `does_not_defend` (`disclosed_as: "not-publicly-claimed"`).
   - Discharges `#8620` / `#14388` records duty on `inngest.baked_credentials_on_host` (without extending `expires_on: "2027-03-13"`).
   - Appends dated PA-13 §(g)(14) marker to `knowledge-base/legal/article-30-register.md`.
   - Retires `scripts/followthroughs/inngest-stunnel-pqc-13778.{sh,test.sh}` and closes `#13778`.

## Research Reconciliation — Spec vs. Codebase

| Issue / Spec Claim | Live Codebase & Telemetry Reality (2026-12-28) | Plan Response |
|---|---|---|
| "Blocked by `#13769`, `#13777`" | Both `#13769` (PR `#13836`/`#14484`) and `#13777` (PR `#14869`) are **CLOSED**. `soleur-inngest` (`183063229`, run `51981820935`) is already live on Ubuntu 26.04 / OpenSSL 3.5+. | Blockers are discharged; proceed with Wave 3.2 `#13778`. |
| "`stunnel4` ... links Ubuntu 24.04's OpenSSL 3.0.13" | `soleur-inngest` is now Ubuntu 26.04 / OpenSSL 3.5+, **but `web-1` (`10.0.1.10`) is STILL Ubuntu 24.04 / OpenSSL 3.0.13** (`#12867`/`#6964`). `web-1` host-side `curl` runs `inngest-consumer-probe.sh` (60s heartbeat) and `ci-deploy.sh` `_inngest_link_selfgate` (fail-closed deploy gate) against `10.0.1.40:8443`. | Configure `curves = X25519MLKEM768:X25519:prime256v1` (ML-KEM preferred, classical TLS 1.3 fallback kept so `web-1` host `curl` never breaks deploys or pages Better Stack; CTO T1, CPO-2). |
| "Remove the legacy plaintext `:8288` listener once soak closure completes (`Ref #10136`)" | `#10136` and `#11215` (48h soak) are **CLOSED**, and live Better Stack `tls-health` (`boot_id=e253aab4`) reads `legacy_8288_packets=0`, `tls_8443_packets=109191`. However: (1) `scripts/followthroughs/inngest-tls-soak-10136.{sh,test.sh}` is still unretired in git; (2) `#11708` (`cloud-init.yml:832`) still hardcodes `http://10.0.1.40:8288` on fresh `web-2` boot; (3) `inngest-link-flip.yml action=off` rollback requires `:8288`; (4) `#10539` tracks `inngest-bootstrap.sh:1910` `--host 127.0.0.1` + Connect `50052/50053`. | Retire `inngest-tls-soak-10136.*` in PR 1; keep `:8288` nft accept intact through `#13778` cutover to preserve `action=off` emergency rollback and `#11708` fresh-boot safety; sequence physical `:8288` removal onto `#11708` + `#10539` (CTO T2, CPO-2). |
| "`user_data` headroom" (unmentioned in issue) | `bash apps/web-platform/infra/inngest-userdata-budget.sh --json` measures `stored_bytes=32380 / 32768`, `headroom=388 B` vs `floor=384 B` — **only 4 bytes spare**. | Reuse single `openssl s_client` call in `soleur-inngest-tls`, skip periodic `-tls1_2` probe, and collapse ~104 redundant blank lines in `cloud-init-inngest.yml` script blocks (~76 B gzipped reclaimed) to keep `headroom >= 400 B` (CTO T3). |
| "Document and wire crypto-agile rotation runbooks/checks for `origin-tls-mint.md`, `proxy-tls.tf`, `inngest-tls.tf`" | `ci-deploy.sh:4862` strictly rejects `n_cert != 1` (4 KiB cap) so `inngest-server.md:2337` requires plaintext `:8288` + lifting `prevent_destroy`; `proxy-tls.tf` has `early_renewal_hours = 720` with **no** `prevent_destroy` and `proxy-tls.ts` accepts only 1 CA (`PROXY_TLS_CERT`); `origin-tls-mint.md` already has `replace=true` but lacks ML-DSA readiness notes and `CF_API_TOKEN_ORIGIN_CA` expires `2027-02-20`. | Wire real 2-cert overlap in `ci-deploy.sh` (`n_cert in {1, 2}`, 16 KiB/24 KiB caps, per-block `CA:FALSE`/expiry check) and `PROXY_TLS_CA_ACCEPT_ALSO` in `proxy-tls.ts` (+ all 4 consumers) + `prevent_destroy`/roster `postcondition` (removing `early_renewal_hours`) in `proxy-tls.tf` + hermetic rehearsals + updated runbooks (CTO T5, CPO-4). |
| "Update `scripts/encryption-posture-ledger.json` for `web -> inngest` connection once live-verified" | Two ledger rows currently cite `#13778`: `connections[5]` (`web -> inngest`) and `connections[27]` (`deploy.soleur.ai -> web-1 webhook`, where `web-1` is Ubuntu 24.04). Also, `hcloud_server.inngest` is excluded from per-merge apply (No Standing Delegation), and ADR-343 C1 forbids claiming `hybrid-mlkem` before live wire proof; every `inngest-host-replace` also triggers `#8620` `inngest.baked_credentials_on_host` update. | Two-PR split: PR 1 retargets `connections[27]` to `#12867` and keeps `connections[5]` at `classical-exception` / `not-publicly-claimed`, adding `pqc_inngest_kex_probe` + `inngest-stunnel-pqc-13778.sh`; PR 2 promotes `connections[5]` after live dual-endpoint proof, updates `#8620` `baked_credentials_on_host` (without extending `2027-03-13`), updates PA-13(g)(14), and closes `#13778` (CTO T6/T7, CLO C-CLO-2/3/4/5, CPO-3). |
| Live `tls-health` `fetch_rc=93` & `#10545` nft idempotency | Live Better Stack shows `fetch_rc=93` (`#11081`, `#14882`) while `unit=active listener=1 served_sha256==cert_sha256`. `#10545` tracks nft idempotency. | Kept explicitly out of scope of `#13778` due to 4 B `user_data` margin and `ExecStartPre` boot risk; acknowledged in `## Open Code-Review Overlap` (CTO T4). |

## Research Insights

### Premise Validation (Phase 0.6)

- **GitHub issue state checks (2026-12-28):** `#13778` (`OPEN`), `#13780` (`OPEN`), `#13769` (`CLOSED`, PR `#13836`/`#14484`), `#13777` (`CLOSED`, PR `#14869`), `#10136` (`CLOSED`, PR `#11913`), `#11215` (`CLOSED`), `#12743` (`OPEN`), `#10539` (`OPEN`), `#10545` (`OPEN`), `#11081` (`OPEN`), `#11708` (`OPEN`), `#12887` (`OPEN`), `#14882` (`OPEN`), `#12867` (`OPEN`), `#6964` (`OPEN`), `#13779` (`OPEN`).
- **Collision pre-check (`collision-precheck.sh 13778`):** Returned PR `#14890`, which is this branch's own draft PR (`headRefName: feat-one-shot-13778-inngest-stunnel-pqc`, `isDraft: true`, `title: WIP: feat-one-shot-13778-inngest-stunnel-pqc`). No duplicate PR exists. Foreign `test-all.sh` processes (`410367`, `410546`) belong to an unrelated worktree (`feat-one-shot-14551-claude-5-6-model-swap`).
- **ADR corpus checks:** Verified `ADR-294` (Inngest link TLS terminator and flagged flip), `ADR-343` (PQC triage, C1–C6 claimability, ledger contract), `ADR-346` (Webhook TLS 1.3 terminator & 3-PR Trust-Anchor Rotation precedent), `ADR-118` (Proxy cert SANs), `ADR-321` (Origin TLS), `ADR-100` (Dedicated singleton Inngest host), `ADR-140` (Encryption posture as design-time default). No proposed mechanism sits in any ADR's rejected-alternatives table; `ADR-294` Addendum (2026-10-19) noted `n_cert == 1` had no overlap window, which `#13778` now upgrades via bounded 2-cert non-CA validation aligned with `ADR-346`'s 3-PR rotation pattern.
- **Live read-only telemetry checks (2026-12-28):**
  - `doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --grep 'stage=tls-health' --since 48h --limit 5`: confirmed `soleur-inngest` (`boot_id=e253aab4`, `2026-12-28T16:50:10Z`) is healthy on `:8443` (`unit=active nrestarts=0 fetch_rc=93 bind=10.0.1.40:8443 listener=1 served_sha256=80e241... cert_sha256=80e241... notafter_days=3580 legacy_8288_packets=0 tls_8443_packets=109191 nft_rules=7`).
  - `bash apps/web-platform/infra/inngest-userdata-budget.sh --json`: `raw_bytes=237726`, `stripped_bytes=87408`, `stored_bytes=32380`, `cap=32768`, `headroom=388`, `floor=384`.
  - `bash plugins/soleur/test/c4-count-parity.test.sh`: 13/13 PASS.
  - `scripts/inngest-boot-phone-home.sh` `sed -E` redaction test: verified live against GNU `sed -E` that `tls_proto=TLSv1.3 tls_kex=X25519MLKEM768` survives intact with zero redaction corruption.
- **Stack skill detectors (Phase 1.5):** `detect-nextjs-react.sh` → `stack=nextjs; app_dirs=apps/web-platform; next_bundled_docs=present`; `detect-mastra.sh` → `stack=none`; `detect-ai-chat.mjs` → `AI_CHAT_SCREEN=no reason=no-ai-sdk`; `tsconfig.json` present → `soleur:typescript-node` + `soleur:nextjs-react`. No uncovered third-party stacks (no Flutter/Rust/Elixir/Go/Swift/Kotlin/PHP app roots); `soleur:typescript-node` and `soleur:nextjs-react` conventions applied to `apps/web-platform/server/proxy-tls.ts` edits (named exports, `import type`, `node:` built-ins, TSDoc, ESLint `./node_modules/.bin/eslint` + `./node_modules/.bin/tsc --noEmit`).

### Mechanism Minimality Gate (Phase 0.6b)

**Property List (discrete observable outcomes):**

1. `soleur-inngest` (`10.0.1.40:8443`) rejects TLS 1.2 and prioritizes `X25519MLKEM768` on TLS 1.3 while retaining classical `X25519:prime256v1` TLS 1.3 fallback for `web-1` Ubuntu 24.04 host-side `curl` probes.
2. Live telemetry proves without SSH that BOTH `soleur-inngest` (`tls-health`) and the `web-1`/`web-2` Node 24 app containers (`pqc_inngest_kex_probe`) negotiate `TLSv1.3` + `X25519MLKEM768` against `10.0.1.40:8443`, without breaching `inngest`'s 384 B `user_data` floor or polluting Better Stack logs.
3. Finished `#10136`/`#11215` soak probe code is retired while `:8288` rollback and `#11708`/`#10539` preconditions remain intact and documented.
4. All three long-lived internal/origin certificate families (`inngest-tls.tf`, `proxy-tls.tf`, `origin-tls-mint.md`) have documented, rehearsed, zero-downtime crypto-agile rotation procedures that preserve `prevent_destroy` invariants.
5. `scripts/encryption-posture-ledger.json` stays truthful at every commit (no premature `hybrid-mlkem` claim in PR 1; `connections[27]` stale `#13778` pointer fixed in PR 1; `connections[5]` promoted in PR 2 only after live dual-endpoint proof, keeping `disclosed_as: "not-publicly-claimed"`).

**Cut List (mechanisms cut before design/research):**

- *Dedicated new Better Stack uptime monitor / heartbeat for Inngest PQC* → Property 2 → Already covered by existing `tls-health` Better Stack Logs series + `ci-deploy` Vector Source 4 + one-shot follow-through sweeper probe `inngest-stunnel-pqc-13778.sh` (avoids breaching 10/10 uptime monitor / 20-heartbeat `$20/mo` tier cap).
- *Periodic 5-minute `-tls1_2` refusal probe inside `soleur-inngest-tls`* → Property 1/2 → Cut per CTO T3 (generates ~288/day synthetic `SSL_accept` error logs in Better Stack and burns scarce `user_data` headroom; covered by parsed INI guard + one-shot verification).
- *Instrumenting `apps/web-platform/server/inngest/client.ts` hot-path `fetch` dispatcher* → Property 2 → Already covered by the established `ci-deploy.sh` post-swap probe pattern (`pqc_peer_kex_probe` at `ci-deploy.sh:758-842`; CTO T6).
- *New `templatefile()` variable in `inngest-host.tf` / `rehearsal.tf`* → Property 1/2 → Unneeded; zero new template vars avoids rehearsal/budget drift.
- *Rotating `inngest_link` leaf cert for KEX* → Explicitly forbidden by issue `#13778` and unnecessary (TLS 1.3 KEX is independent of ECDSA P-256 leaf auth key).
- *Folding `#10545`, `#11081`, `#14882`, `#11708`, `#10539` into PR 1* → Cut per CTO T2/T4 to protect 384 B `user_data` floor, preserve `action=off` emergency rollback during cutover, and prevent scope bloat.

### Verified File Paths & Institutional Learnings

- `apps/web-platform/infra/cloud-init-inngest.yml` (lines 106–117 nftables, 421–519 `inngest-tls.conf` + `soleur-inngest-tls` + units, 593 `inngest-boot-phone-home.sh` sed redactor).
- `apps/web-platform/infra/inngest-host.test.sh` (lines 879–913 nftables pins, 920–926 13-secret boot allowlist, 928–1129 `inngest-tls` static/behavioural pins, line 1098 `HRE`, line 1184 `INNGEST_HOST_MIN_ASSERTIONS=213`).
- `apps/web-platform/infra/inngest-userdata-budget.sh` (`cap=32768`, `FLOOR_MIN=384`) & `plugins/soleur/test/cloud-init-user-data-size.test.ts:2458-2506`.
- `apps/web-platform/infra/webhook-tls.conf.tmpl:1-23` & `apps/web-platform/infra/webhook-tls.tf:93-108` (service-level TLS 1.3 stunnel4 precedent + `ignore_changes` + `postcondition` pattern).
- `apps/web-platform/infra/ci-deploy.sh` (`RELAY_PROBE_JS` line 677, `PQC_PEER_KEX_JS` line 761, `pqc_peer_kex_probe` line 793, `_inngest_link_validate_ca` line 4849, `_inngest_link_install` line 4890, `_inngest_link_selfgate` line 4960, post-swap `core_dump_posture_probe || true` anchor lines 7008–7010).
- `apps/web-platform/infra/ci-deploy-pqc-probes.test.sh` & `apps/web-platform/infra/inngest-link-resolver.test.sh`.
- `apps/web-platform/server/proxy-tls.ts` (`loadProxyTlsClientCa` line 127, `loadProxyHelloKeys` `ACCEPT_ALSO` precedent lines 172–215, `logProxyCertExpiryAtStartup` line 243) & consumers `apps/web-platform/server/session-proxy.ts:140`, `apps/web-platform/server/inngest/exec-forward-client.ts:346,364`, `apps/web-platform/test/proxy-tls.test.ts`.
- `apps/web-platform/infra/proxy-tls.tf:29-88` & `apps/web-platform/infra/inngest-tls.tf:1-157`.
- `scripts/mint-origin-ca-cert.sh` (`MC_VALIDITY_DAYS=5475`, `MC_MIN_DAYS_ISSUED=5000`), `apps/web-platform/server/origin-tls-kex-state.ts` (`CLOUDFLARE_ORIGIN_CA_ROOTS` expiry `2029-08-15`), `knowledge-base/engineering/operations/runbooks/origin-tls-mint.md`.
- `scripts/followthroughs/inngest-tls-soak-10136.{sh,test.sh}` + 5 registration sites (`scripts/test-all.sh:6939`, `scripts/suite-durations.tsv:567`, `scripts/suite-shard-legs.tsv:569`, `scripts/lib/test-affected-paths.sh:4949`, `scripts/lint-betterstack-emitter-read.sh:154`).
- `scripts/encryption-posture-ledger.json` (`connections[5]`, `connections[27]`, `inngest.baked_credentials_on_host`).
- Key learnings applied: `2026-12-09-pqc-tls-ssh-probe-openssl4-spoofing-and-guard-vacuity.md` (slice `openssl s_client` before `Verify return code:`), `2026-12-12-webhook-tls-stunnel-cutover-staging-and-guard-traps.md` (`ciphersuites`/`curves` inside `[service]`, `prevent_destroy` + `ignore_changes`, `TLS_FIVE` adjacency), `2026-12-01-i-pinned-the-template-source...md` (pin parsed render), `2026-12-14-parallel-fix-groups-share-one-byte-budget...md` (re-measure `inngest-userdata-budget.sh` on combined tree), `2026-10-30-a-needle-the-ingest-transform-rewrites-is-dead...md` (scrub-immune telemetry keys `tls_proto=`/`tls_kex=`/`tls=`/`kex=`), `2026-12-09-node24-trixie-bwrap-stderr-and-betterstack-mode1-stub-blindspot.md` (`betterstack-query.sh` Mode 1 positional SQL + real-script shimmed-curl test case), `2026-10-24-warning-that-names-the-recovery-dispatches-nobody-inngest.md` (deterministic `op=resume` after replace).

### External Documentation Verified (Phase 1.6b)

- **stunnel 5.76+ with OpenSSL 3.5+ (`stunnel.org` docs):** `sslVersionMin = TLSv1.3`, `curves = X25519MLKEM768:X25519:prime256v1`, and `ciphersuites = TLS_AES_256_GCM_SHA384:TLS_CHACHA20_POLY1305_SHA256:TLS_AES_128_GCM_SHA256` belong in the `[service]` section; placing classical curves downstream of `X25519MLKEM768` preserves TLS 1.3 negotiation for OpenSSL 3.0 clients (such as `web-1` Ubuntu 24.04).
- **OpenSSL 3.5+ `s_client` output format:** Prints `Negotiated TLS1.3 group: X25519MLKEM768` for hybrid ML-KEM TLS 1.3 handshakes and `Peer Temp Key:` / `Server Temp Key:` on older/classical OpenSSL builds; slicing output strictly before the first `Verify return code:` line prevents post-handshake application data spoofing.

## Hypotheses

*(Phase 1.4 Network-Outage Hypothesis Checklist — triggered by TLS handshake / KEX / private-link scope per `hr-ssh-diagnosis-verify-firewall`.)*

1. **L3 — Firewall allow-list (`hcloud_firewall.inngest` + `inngest-nftables.sh`):** Verified via live `tls-health` (`2026-12-28T16:50:10Z`, `nft_rules=7`, `tls_8443_packets=109191`, `legacy_8288_packets=0`) and `apps/web-platform/infra/inngest-host.tf` + `cloud-init-inngest.yml:104-121`. Public firewall is deny-all (`0` rules); private `10.0.1.0/24` nftables accepts `:8443`, `:8288`, `:8289` strictly from `{ 10.0.1.10, 10.0.1.11 }` (`local.web_host_private_ips`) and accepts `iif "lo"`. No L3 firewall change is required for `#13778` (CTO T2).
2. **L3 — DNS / routing:** Opt-out verified via live telemetry: `10.0.1.40` is a static private IPv4 address on `hcloud_network.soleur_private` (`10.0.1.0/24`) with zero DNS dependency; `tls_8443_packets=109191` confirms live L3 reachability from `web-1` and `web-2` to `10.0.1.40:8443`.
3. **L7 — TLS / terminator (`soleur-inngest-tls.service` on `10.0.1.40:8443`):** Verified via live `tls-health` (`unit=active listener=1 served_sha256==cert_sha256 notafter_days=3580`) and `cloud-init-inngest.yml:421-436`. Current config sets global `sslVersionMin = TLSv1.2` + TLS 1.2 `ciphers` without `curves = X25519MLKEM768:...` and without TLS 1.3 `ciphersuites` inside `[inngest]`. Risk during upgrade: a PQ-only `curves` setting would break `web-1` Ubuntu 24.04 OpenSSL 3.0 host-side `curl` (`inngest-consumer-probe.sh`, `ci-deploy.sh` self-gate), and misplaced global `ciphersuites` would crash `stunnel4` at boot.
4. **L7 — Application layer (`inngest-server` on `127.0.0.1:8288` & web containers):** Verified via live `tls-health` (`2026-12-28T16:50:10Z boot_id=e253aab4 unit=active nrestarts=0 fetch_rc=93 tls_8443_packets=109191`) and PR `#14484` telemetry (`node=v24.23.0`, `openssl=3.5.9`). `inngest-server` sits behind `stunnel4` on loopback (`connect = 127.0.0.1:8288`) and requires no TLS code change; post-replace `op=resume` clears inherited `INNGEST_CUTOVER_FLIP=done`.

### Network-Outage Deep-Dive (§4.5)

- **L3 — Firewall allow-list:** Verified private-NIC allow-list via live `tls-health` (`2026-12-28T16:50:10Z`, `nft_rules=7`, `tls_8443_packets=109191`, `legacy_8288_packets=0`) + IaC (`inngest-host.tf:622-628`, `cloud-init-inngest.yml:104-121`); `hcloud firewall describe soleur-inngest` not run live (not required for private-NIC `:8443` traffic, which bypasses the deny-all public Hetzner firewall).
- **L3 — DNS / routing:** Verified opt-out — `10.0.1.40` is a static RFC1918 IPv4 on `hcloud_network.soleur_private` (`10.0.1.0/24`) with zero DNS dependency; live `tls_8443_packets=109191` (`boot_id=e253aab4`) confirms L3 reachability from web hosts (private RFC1918 network unreachable externally; telemetry verified via Better Stack per `hr-no-ssh-fallback-in-runbooks`).
- **L7 — TLS / proxy layer:** Verified terminator state via live `tls-health` (`unit=active listener=1 served_sha256==cert_sha256 notafter_days=3580`) + `cloud-init-inngest.yml:421-436`; client-side wire KEX from `web-1`/`web-2` to `10.0.1.40:8443` not verified live yet (private IP, no SSH, pre-PR-1 `tls-health` omits `tls_proto`/`tls_kex` — closed post-replace by `tls-health` + `pqc_inngest_kex_probe` via `inngest-stunnel-pqc-13778.sh`; zero CDN/intermediary on the private link; `origin-tls-mint.md` makes zero runtime HTTPS changes).
- **L7 — Application layer:** Verified via timestamped `tls-health` (`2026-12-28T16:50:10Z boot_id=e253aab4 unit=active nrestarts=0 fetch_rc=93`) + PR `#14484` Node 24.23.0 / OpenSSL 3.5.9 telemetry; `journalctl -u inngest-server` / Vector `soleur-inngest-tls.service` and `inngest-consumer-probe` logs not separately queried (proactive PQC upgrade, no active outage; service liveness corroborated by `unit=active nrestarts=0` + `tls_8443_packets=109191`, and gated post-replace by `inngest-first-probe-gate.sh` + `soleur-inngest-consumer-prd` heartbeat).

## Problem Statement / Motivation

1. **HNDL exposure on private-network user content (ADR-343 Class B):** `web-platform -> soleur-inngest (10.0.1.40:8443)` carries `INNGEST_EVENT_KEY`, hashed `INNGEST_SIGNING_KEY`, user prompts, and agent outputs (PA-13/14). Even though `soleur-inngest` now runs Ubuntu 26.04 / OpenSSL 3.5+ (`#13777`) and web containers run Node 24 / OpenSSL 3.5.9 (`#13769`), `/etc/soleur/inngest-tls.conf` still allows TLS 1.2 classical ECDHE and emits no negotiated protocol/KEX telemetry, keeping ledger row `connections[5]` on a `classical-exception` expiring `2027-03-06`.
2. **Non-crypto-agile long-lived certificate lifecycle (ADR-343 Class C):** Three internal/origin cert families carry 10–15 year validity windows crossing 2030–2035 NIST PQC deprecation deadlines:
   - `inngest-tls.tf` (10y ECDSA P-256, `prevent_destroy = true`): `ci-deploy.sh` enforces `n_cert == 1` (4 KiB cap), forcing rotation to flip back to plaintext `:8288` (`action=off`) and lift `prevent_destroy`.
   - `proxy-tls.tf` (10y ECDSA P-256): has `early_renewal_hours = 720` with no `prevent_destroy` and no dual-CA overlap in `proxy-tls.ts`, guaranteeing a rolling-deploy failure on cert rotation or roster change.
   - `origin-tls-mint.md` (15y Cloudflare Origin CA): already supports `replace=true` overlap rotation, but lacks crypto-agile ML-DSA readiness triggers (`request_type`, `MC_MIN_DAYS_ISSUED`, `CLOUDFLARE_ORIGIN_CA_ROOTS` `2029-08-15`, `CF_API_TOKEN_ORIGIN_CA` `2027-02-20` expiry, `#12743` AOP).
3. **Stale ledger & unretired follow-through:** `scripts/followthroughs/inngest-tls-soak-10136.{sh,test.sh}` remains in git after `#10136`/`#11215` closed, and `connections[27]` (`deploy.soleur.ai -> web-1 webhook`) erroneously cites `#13778` even though `web-1` remains on Ubuntu 24.04.

## Proposed Solution & Technical Approach

### Architecture

```mermaid
flowchart LR
    W1C["web-1 / web-2 Next.js containers\n(Node 24 / OpenSSL 3.5.9)\nNODE_EXTRA_CA_CERTS (1..2 non-CA certs)"] -->|"TLS 1.3 + X25519MLKEM768\n(verified by pqc_inngest_kex_probe)"| ST["soleur-inngest:8443\nstunnel4 (Ubuntu 26.04 / OpenSSL 3.5+)\nsslVersionMin=TLSv1.3\ncurves=X25519MLKEM768:X25519:prime256v1"]
    W1H["web-1 host curl\n(Ubuntu 24.04 / OpenSSL 3.0.13)\ninngest-consumer-probe + selfgate"] -->|"TLS 1.3 + X25519\n(classical fallback preserved)"| ST
    W2H["web-2 host curl\n(Ubuntu 26.04 / OpenSSL 3.5+)"] -->|"TLS 1.3 + X25519MLKEM768"| ST
    ST -->|"127.0.0.1:8288 (loopback)"| INN["inngest-server v1.53.0"]
    TH["soleur-inngest-tls (5m timer)\nopenssl s_client pre-Verify parse"] -->|"tls_proto=TLSv1.3 tls_kex=X25519MLKEM768"| BS["Better Stack Logs\n(source 2457081)"]
    W1C -->|"pqc_inngest_kex_probe\ntls=TLSv1.3 kex=X25519MLKEM768 result=ok"| BS
```

### Implementation Phases

#### Phase 1 (PR 1 — `Ref #13778`): Inngest `stunnel4` TLS 1.3 + `X25519MLKEM768`, `tls-health` Telemetry, & `user_data` Budget

- **1.1 `apps/web-platform/infra/cloud-init-inngest.yml` (`/etc/soleur/inngest-tls.conf`):**
  - Keep global options (`foreground = yes`, `pid =`, `syslog = no`, `setuid = stunnel4`, `setgid = stunnel4`) above `[inngest]`.
  - Remove global `sslVersionMin = TLSv1.2`, `ciphers = ECDHE+AESGCM:ECDHE+CHACHA20`, `options = NO_TICKET`, `renegotiation = no` and place the TLS 1.3 + PQC directives inside `[inngest]` (CTO T1):

    ```ini
    [inngest]
    accept = ${inngest_private_ip}:8443
    connect = 127.0.0.1:8288
    cert = /run/soleur-inngest-tls/cert.pem
    key = /run/soleur-inngest-tls/key.pem
    sslVersionMin = TLSv1.3
    curves = X25519MLKEM768:X25519:prime256v1
    ciphersuites = TLS_AES_256_GCM_SHA384:TLS_CHACHA20_POLY1305_SHA256:TLS_AES_128_GCM_SHA256
    options = NO_TICKET
    options = CIPHER_SERVER_PREFERENCE
    renegotiation = no
    ```

  - Preserve `no debug =` and `no output =` (`scripts/vector-terminator-filter.test.sh:157-160`). Adding `options = CIPHER_SERVER_PREFERENCE` prevents TLS 1.3 clients listing classical first (`X25519:X25519MLKEM768`) from downgrading KEX while preserving classical fallback for OpenSSL 3.0 clients (`web-1` host `curl`).
- **1.2 `apps/web-platform/infra/cloud-init-inngest.yml` (`/usr/local/bin/soleur-inngest-tls`):**
  - Keep the existing `echo |` wire framing (NOT `</dev/null`, which sends 0 bytes and triggers 288/day `0 byte(s) sent to TLS` outage signatures per `inngest-server.md:2269-2276`): `sc=$(echo | timeout 8 openssl s_client -connect ${inngest_private_ip}:8443 2>/dev/null)`.
  - Compute `sv=""; [ -n "$sc" ] && sv=$(printf '%s\n' "$sc" | fp 2>/dev/null)` (suppresses `Could not read certificate from <stdin>` journald noise when `listener=0` while strictly preserving empty `served_sha256=` pinned by `inngest-host.test.sh:1109-1110` and `inngest-server.md:2182`).
  - Slice `$sc` strictly **AFTER `-----END CERTIFICATE-----` AND BEFORE the first `Verify return code:` line** (`hs=$(printf '%s\n' "$sc" | awk '/-----END CERTIFICATE-----/{p=1;next}/Verify return code:/{exit}p')`) so neither pre-Verify cert-subject CN lines (`subject=CN = ...`) nor post-Verify application data can spoof KEX! Extract start-of-line anchored `tls_proto` (`^[[:space:]]*Protocol[[:space:]]*:[[:space:]]*`, falling back to `^New, (TLSv1\.[23])`) and `tls_kex` (`^[[:space:]]*Negotiated TLS1\.3 group:[[:space:]]*` first, else `^[[:space:]]*(Peer|Server) Temp Key:[[:space:]]*`), taking `head -n 1`, stripping leading `ECDH,[[:space:]]*` and trailing `,[[:space:]]*[0-9]+[[:space:]]*bits.*`, and clamping via `LC_ALL=C tr -cd 'A-Za-z0-9._-' | cut -c1-32` (fallback `unknown`).
  - Append `tls_proto=$tp tls_kex=$tk` to the `inngest-boot-phone-home.sh tls-health` detail string (after `boot_id=...` so existing field order stays intact). Keep `SOLEUR_INNGEST_TLS_REFUSED` unchanged (`listener_down`, `cert_expiring`; CTO T3).
- **1.3 `user_data` headroom reclamation (`cloud-init-inngest.yml`):**
  - Collapse redundant blank lines inside `write_files:`/`runcmd:` shell script blocks (preserving YAML structure, multi-line heredocs, and every pinned `#` comment line) and re-measure on the combined edited tree (`CI=1 bash apps/web-platform/infra/inngest-userdata-budget.sh --json` plus `python3 -c 'import yaml; ...'` parse check); confirm `headroom >= 400` (above `FLOOR_MIN=384`) and `plugins/soleur/test/cloud-init-user-data-size.test.ts` stays green. Keep `#13430` tracked for structural KB-scale headroom ahead of `#10539`/`#10545`/`#14882`.
- **1.4 `apps/web-platform/infra/inngest-host.test.sh`:**
  - Replace the TLS 1.2 literal check at line 937 with parsed INI section assertions (proving `[inngest]` contains `sslVersionMin = TLSv1.3`, `curves = X25519MLKEM768:X25519:prime256v1`, `ciphersuites = ...`, `options = NO_TICKET`, `options = CIPHER_SERVER_PREFERENCE`, `renegotiation = no`, and `__global__` contains none of them, and `TLSv1.2` / `ciphers =` are absent; conditional `stunnel4` check only if OpenSSL >= 3.5).
  - Update `HRE` at line 1098 to assert `tls_proto=... tls_kex=...` and add behavioural tests covering: OpenSSL 3.5 `Negotiated TLS1.3 group: X25519MLKEM768`, OpenSSL 3.0/3.2 `Peer Temp Key: X25519, 253 bits` AND `Peer Temp Key: ECDH, prime256v1, 256 bits` (-> `tls_kex=prime256v1`), pre-Verify cert-subject CN spoofing (`subject=CN = Negotiated TLS1.3 group: X25519MLKEM768` before `Peer Temp Key: X25519, 253 bits` -> `tls_kex=X25519`), post-`Verify return code:` spoofing rejected, timeout/empty output -> `listener=0 served_sha256=` (empty value) + `tls_proto=unknown tls_kex=unknown`, and `inngest-boot-phone-home.sh` sed redaction non-interference. Update `INNGEST_HOST_MIN_ASSERTIONS` floor (`line 1184`) upward.

#### Phase 2 (PR 1): Web-Container Wire KEX Probe & Legacy Soak Retirement

- **2.1 `apps/web-platform/infra/ci-deploy.sh` (`PQC_INNGEST_KEX_JS` & `pqc_inngest_kex_probe`):**
  - Add `readonly PQC_INNGEST_KEX_JS='...'` and `pqc_inngest_kex_probe()` adjacent to `pqc_peer_kex_probe` (`ci-deploy.sh:758-842`, CTO T6):
    - Only dials when `INNGEST_BASE_URL_RESOLVED` is `https://10.0.1.40:8443` (otherwise logs `pqc_inngest_kex_probe skipped=http_mode` and returns 0).
    - Runs `timeout 8 docker exec soleur-web-platform node -e "$PQC_INNGEST_KEX_JS" 2>/dev/null`, which verifies `process.env.NODE_TLS_REJECT_UNAUTHORIZED !== "0"` and `process.env.NODE_EXTRA_CA_CERTS === "/etc/soleur/inngest-ca.pem"`, reads `ca = fs.readFileSync(caPath, "utf8").trim()` inside `try/catch` and rejects unless `ca.includes("-----BEGIN CERTIFICATE-----")` (never passing `ca: ""` which falls back to system roots), dials `10.0.1.40:8443` inside `try/catch` with `{ host: "10.0.1.40", port: 8443, ca, rejectUnauthorized: true, minVersion: "TLSv1.3" }` and an internal 3000ms `setTimeout(() => { try{sock.destroy();}catch{} fin("none none error"); }, 3000)` + `process.exit(0)`, extracts `sock.getProtocol()` and `sock.getEphemeralKeyInfo().name`, and prints `TLSv1.3 <kex> ok` (or `none none error`).
    - Rejects multi-line stdout (`[[ "$out" != *$'\n'* ]]`) and parses with `read -r p_tls p_kex p_res p_extra` (mirroring `pqc_peer_kex_probe` at `ci-deploy.sh:809`; any multi-line output, non-empty `p_extra`, or malformed token logs `pqc_inngest_kex_probe target=10.0.1.40 port=8443 skipped=exec_failed` per ADR-323), otherwise emits `logger -t "$LOG_TAG" "pqc_inngest_kex_probe target=10.0.1.40 port=8443 tls=$v_tls kex=$v_kex result=$v_res"`.
    - Invoked **once** post-swap immediately after `core_dump_posture_probe || true` and before `echo "Deploy succeeded"` (`ci-deploy.sh:7008-7010`, independent of `fan_out_to_peers` and `resolve_relay_peers`, preserving `ci-deploy-pqc-probes.test.sh` Case 9 ordering `rpp_call < rt_call < done_line < fanout_line < pk_first` and running cleanly on both primary and peer-received deploys). Test a 2-cert `/etc/soleur/inngest-ca.pem` bundle and `NODE_TLS_REJECT_UNAUTHORIZED=0` refusal in `ci-deploy-pqc-probes.test.sh`.
- **2.2 Retire finished `#10136`/`#11215` soak probe (CTO T2):**
  - Delete `scripts/followthroughs/inngest-tls-soak-10136.sh` and `scripts/followthroughs/inngest-tls-soak-10136.test.sh`.
  - Remove their entries from `scripts/test-all.sh:6939`, `scripts/suite-durations.tsv:567`, `scripts/suite-shard-legs.tsv:569`, `scripts/lib/test-affected-paths.sh:4949`, and `scripts/lint-betterstack-emitter-read.sh:154` (delete-only on `lint-betterstack-emitter-read.sh`; no new `ALLOW` entry needed for `inngest-stunnel-pqc-13778.sh` since its `SYSLOG_IDENTIFIER='ci-deploy'` query already classifies `OK-EMITTER`).

#### Phase 3 (PR 1): Crypto-Agile Zero-Downtime Certificate Rotation Primitives & Rehearsals (CTO T5)

- **3.1 `inngest-tls` 2-cert CA overlap (`apps/web-platform/infra/ci-deploy.sh:4849-4965` & `inngest-link-resolver.test.sh`):**
  - Widen and harden `_inngest_link_validate_ca` (closing X.509v1 CA escalation & 2nd-cert external-domain SAN smuggling in `NODE_EXTRA_CA_CERTS`):
    - Raise caps from `6000` b64 / `4096` decoded bytes to `24000` b64 / `16384` decoded bytes (accommodates 2 future ML-DSA/hybrid PEM certs) and reject NUL bytes in decoded `$raw`.
    - Preserve surrounding-prose stripping (`awk` extracting only `-----BEGIN CERTIFICATE-----`…`-----END CERTIFICATE-----` blocks so existing MUST-PASS fixtures `row_H2_noncanonical_passes` and `row_D1_link_env_not_derived_from_text` continue passing), while strictly enforcing `n_begin == n_end && n_begin == n_cert && n_cert in {1, 2}` with strictly alternating `BEGIN`/`END` pairs (rejecting nested `BEGIN`, stray `END`, unclosed EOF), rejecting any `PRIVATE KEY`, `TRUSTED CERTIFICATE`, or non-cert `-----BEGIN` / `-----END` header (`_IL_WHY=parse`/`key`/`count`).
    - Run `x509="$(timeout 10 openssl x509 -in "$f" -noout -checkend 0 -ext basicConstraints,keyUsage,subjectAltName 2>/dev/null)" || true` (never `-text`) on **EVERY** certificate individually:
      1. Reject if parse/expiry fails (`parse`/`expired`).
      2. **Positive `CA:FALSE` allow-list:** reject (`_IL_WHY=ca`) if `grep -qiE 'CA:TRUE|Certificate Sign|keyCertSign' <<< "$x509"` **OR** if `CA:FALSE` is NOT explicitly present (`! grep -qE '^[[:space:]]*CA:FALSE$' <<< "$x509"`), closing X.509v1 / extensionless / Netscape `sslCA` bypasses.
      3. **Strict IP-only SAN allow-list:** extract the `X509v3 Subject Alternative Name:` value and require exact match `^[[:space:]]*IP Address:<expected-ip>$` (where `<expected-ip>` is derived from `INNGEST_LINK_HTTPS_URL`'s host IP, defaulting to `10.0.1.40`, so `127.0.0.1` loopback H6/H9 tests pass cleanly) with **zero** `DNS:`, `URI:`, `email:`, wildcard, or foreign IP SANs (closing 2nd-cert `DNS:api.anthropic.com` smuggling into `NODE_EXTRA_CA_CERTS`).
      4. When `n_cert == 2`, reject duplicate DER SHA-256 fingerprints (`_IL_WHY=count`, preventing silent `OLD+OLD` overlap misconfiguration).
    - Re-emit each validated cert canonically (`openssl x509 -in "$f"`) into `_IL_CERT`. Also harden `_inngest_link_install` (`[[ ! -L "$(dirname "$2")" ]] || return 1`, L1) and `_inngest_link_selfgate` (`--proto '=https' --proto-redir '=https'`, L2). Note in `inngest-server.md` that the 3-PR rotation schedule retires the outgoing cert well before expiry so `-checkend 0` never blocks emergency deploys during Step 2/3.
  - Update `apps/web-platform/infra/inngest-link-resolver.test.sh` for 1-cert pass, 2-cert overlap pass (flipping `row_C_two` / `M10d-second-certificate-allowed` to 3-cert reject `count` + 2nd-cert-corrupt mutations), bumping `v-oversize.pem` (>16 KiB) and `row_C_huge_base64` (>24000 b64), updating `$BIN/curl` stub to inspect every cert block in `$cacert`, negative tests for 2nd-cert-is-CA (`ca`), 2nd-cert X.509v1 / omitted-`basicConstraints` (`ca`), 2nd-cert `CA:FALSE` with `SAN: DNS:api.anthropic.com` (`ca`/`san`), duplicate `OLD+OLD` (`count`), non-alternating `BEGIN`/`END` (`parse`), 2nd-cert-expired (`expired`), 2nd-cert-garbage (`parse`), bumping `MIN_ROWS` to the exact new row count, plus a **hermetic 3-step zero-downtime rotation rehearsal** (ephemeral synthesized ECDSA P-256 + P-384 keypairs on loopback ephemeral port `0`, proving: Step 1 `{OLD, NEXT}` passes `_inngest_link_validate_ca` + `curl --cacert` + Node `NODE_EXTRA_CA_CERTS` against `OLD`; Step 2 server swaps to `NEXT` while client still trusts `{OLD, NEXT}` with zero errors; Step 3 `{NEXT}` single-cert cleanup passes; plus static check that `inngest-tls.tf` retains `prevent_destroy = true` and zero `early_renewal_hours`).
- **3.2 `proxy-tls` multi-anchor overlap & `prevent_destroy` hardening (`apps/web-platform/server/proxy-tls.ts`, consumers, `apps/web-platform/infra/proxy-tls.tf`):**
  - `apps/web-platform/server/proxy-tls.ts`:
    - Widen `loadProxyTlsClientCa()` to return fresh mutable `string[] | null` (directly assignable to Node `SecureContextOptions["ca"]` under strict `tsc --noEmit` with zero casts; reading `PROXY_TLS_CERT` primary + optional `PROXY_TLS_CA_ACCEPT_ALSO`, normalized via `normalizeProxyPem`). Fail closed: if primary `PROXY_TLS_CERT` is absent/empty, return `null` even when `PROXY_TLS_CA_ACCEPT_ALSO` is set (and suppress `accept-also-active`/`equals-primary` warnings when primary is absent, matching `loadProxyHelloKeys` at `proxy-tls.ts:213`).
    - **Single-cert validation & canonicalization on `PROXY_TLS_CA_ACCEPT_ALSO` (blocks multi-PEM smuggling & CA-capable cert injection):** require `(also.match(/-----BEGIN CERTIFICATE-----/g)?.length ?? 0) === 1`, `(also.match(/-----BEGIN /g)?.length ?? 0) === 1`, `!also.includes("PRIVATE KEY")`, parse `const x = new X509Certificate(also)`, verify `x.ca === false`, and push **`x.toString()`** (canonical single PEM, never the raw env string). If invalid/multi-PEM/CA, drop ONLY `also` (preserving primary `PROXY_TLS_CERT`) and emit a process-scoped one-time `reportSilentFallback(null, { feature: "control_plane_route", op: "loadProxyTlsClientCa.accept-also-ignored", message: "..." })`. Also emit once-per-process `warnSilentFallback(null, ...)` inside `loadProxyTlsClientCa()` behind the same module-level once-latch (`__resetProxyTlsClientCaWarnForTests()` seam) for `op: "loadProxyTlsClientCa.accept-also-active"` / `"loadProxyTlsClientCa.accept-also-equals-primary"` so any worker calling `loadProxyTlsClientCa()` without startup logging still surfaces active 2-anchor mode (PEM values themselves remain uncached so `vi.stubEnv` tests work unchanged). Export with TSDoc; never expose key bytes.
    - Update `logProxyCertExpiryAtStartup()` (runs once at boot) to inspect normalized `PROXY_TLS_CERT` (`slot: "primary"`) and, when non-empty, normalized `PROXY_TLS_CA_ACCEPT_ALSO` (`slot: "accept_also"`) independently using `continue` (no early `return`), passing **`null` (never `new Error(...)`)** to all four `reportSilentFallback` calls (`#8629` prevents pino-mirror tag stripping) with 4 pairwise-distinct static `message` strings (`feature: "control_plane_route"`, `op: "proxy_cert_expiry"`, `extra: { slot, notAfter? }`). Promote the once-per-boot configured cert-loaded log line to **`log.warn({ slot, notAfter: notAfter.toISOString(), daysLeft, fingerprint256 }, "proxy-tls: cert loaded")`** (mirroring `origin-tls.ts:488-496` so it survives `vector.toml` `app_container_warn_filter` `level_int >= 40` and gives `proxy-tls-rotation.md` a no-SSH Better Stack convergence proof; keep `log.info` for the unconfigured single-host/dev branch).
  - Sweep ALL consumers & test suites (`hr-type-widening-cross-consumer-grep`):
    - `apps/web-platform/server/session-proxy.ts:135-171` (widen `dial` option `ca` to `string | string[]`, pass `ca` array to `WebSocket` / `https.Agent`).
    - `apps/web-platform/server/inngest/exec-forward-client.ts:346,364` (widen `ExecForwardDeps.ca` to `string | readonly string[] | null` normalizing internally so existing 20+ `exec-forward-transport.test.ts` call sites keep passing unchanged, and guard `Array.isArray(ca) && ca.length === 0` to fail closed with `PlacementForwardError`).
    - `apps/web-platform/test/session-proxy.test.ts:145,155` and `apps/web-platform/test/proxy-listener-status.test.ts:355,379` (update `ca` type/matchers for `string[]`).
    - `apps/web-platform/infra/ci-deploy.sh:680` (`RELAY_PROBE_JS`) & `ci-deploy.sh:765` (`PQC_PEER_KEX_JS`): build `ca` array from `PROXY_TLS_CERT` + optional `PROXY_TLS_CA_ACCEPT_ALSO` with post-expansion `.trim()`, explicit `if (!primary)` / `if (!ca.length)` guard (avoiding `![] === false`), fail-closed `if (process.env.NODE_TLS_REJECT_UNAUTHORIZED === "0")`, identical single-cert `X509Certificate` + `!x.ca` + `x.toString()` check on `also` inside `try/catch`, and `try/catch` wrapping `RELAY_PROBE_JS`'s `tls.connect` (so malformed `also` never crashes `RELAY_PROBE_JS` or degrades `wrr_peer_judge`). Verify shared parity in `ci-deploy-pqc-probes.test.sh` (including malformed `also` with valid primary -> `ok`, multi-PEM `also` rejected, unset `PROXY_TLS_CERT`, `\r\n`, `\n`, duplicate, live loopback TLS 1.3 overlap) AND keep `apps/web-platform/infra/ci-deploy-test-07-relay-hostkey-footer.sh` (`PE-10`, empty `PROXY_TLS_CERT=""` -> `"tls"`) green!
  - `apps/web-platform/infra/proxy-tls.tf:29-62`:
    - Add `lifecycle { prevent_destroy = true }` to `tls_private_key.proxy_server`.
    - Add explicit `is_ca_certificate = false` (matches `hashicorp/tls 4.3.0` default; 0-change no-op) and remove `early_renewal_hours = 720` from `tls_self_signed_cert.proxy_server` (empirically verified 2026-12-28 against pinned `hashicorp/tls 4.3.0`: `~ early_renewal_hours = 720 -> 0`, `Plan: 0 to add, 1 to change, 0 to destroy` — safe in-place update, zero collision with `prevent_destroy = true`) and add:

      ```hcl
      lifecycle {
        prevent_destroy = true
        ignore_changes  = [ip_addresses, dns_names]
        postcondition {
          condition = (
            alltrue([for h in values(var.web_hosts) : contains(self.ip_addresses, h.private_ip)]) &&
            alltrue([for k in keys(var.web_hosts) : contains(self.dns_names, k)]) &&
            contains(self.dns_names, "localhost")
          )
          error_message = "var.web_hosts IP or DNS SANs drifted from proxy_server cert; rotate via 3-PR _next procedure (knowledge-base/engineering/operations/runbooks/proxy-tls-rotation.md) before adding/renaming hosts."
        }
      }
      ```

      *(Preserves exact 2-space indent on `ip_addresses = ...` and exact 4-space alignment on `dns_names    = ...` pinned verbatim by `web-hosts-generic.test.sh:359`! Also update `proxy-tls.tf` header comment and `tests/scripts/test-destroy-guard-counter-web-platform.sh:815` `T47c` comment to match the superseded `#12167` rule.)*
  - `apps/web-platform/test/proxy-tls.test.ts` + `apps/web-platform/infra/ci-deploy-pqc-probes.test.sh`:
    - Add unit tests (including `logProxyCertExpiryAtStartup` asserting `err === null` + 4 pairwise-distinct static messages + `log.warn` cert-loaded level, primary-absent `null`, multi-PEM / `CA:true` / malformed `ACCEPT_ALSO` fail-safe drop, and `__resetProxyTlsClientCaWarnForTests`) + **live-loopback TLS 1.3 rehearsal** (binding ephemeral port `0` on `127.0.0.1`) proving 3-step zero-downtime rotation (`Step 1` server=`OLD`, client=`[OLD, NEXT]` → `Step 2` server=`NEXT`, client=`[NEXT, OLD]` & mixed rolling peer `[OLD, NEXT]` → `Step 3` server=`NEXT`, client=`[NEXT]`), plus `RELAY_PROBE_JS`, `PQC_PEER_KEX_JS`, and `PQC_INNGEST_KEX_JS` tests (avoiding literal `web-1` / `10.0.1.10` in new non-markdown files/tests to respect `web-hosts-generic.test.sh` `IP_CEIL=292` / `KEY_CEIL=437`).
- **3.3 Runbooks, ADR Addenda, & Ledger Cleanup:**
  - `knowledge-base/engineering/operations/runbooks/inngest-server.md`:
    - Update `§ Reading tls-health without SSH` table with `tls_proto` and `tls_kex` + `pqc_inngest_kex_probe` Better Stack query.
    - Replace `§ Certificate expiry and rotation` (`action=off` + lift `prevent_destroy`) with the ADR-346-aligned 3-PR zero-downtime `*_next` rotation procedure:
      - **PR 1:** Mint `*_next` in Terraform state ONLY (**bold boot-fatal warning: NEVER add `INNGEST_TLS_KEY_NEXT` / `INNGEST_TLS_CERT_NEXT` to `soleur-inngest/prd`**, which trips `inngest-host.test.sh:920-926`'s 13-secret boot allowlist), add `*_next` to `apply-web-platform-infra.yml` `-target=` & `terraform-target-parity.test.ts`, append the public cert to `doppler_secret.inngest_tls_ca` (`soleur/prd`, 2-cert overlap), deploy web hosts, verify convergence.
      - **PR 2:** Update `doppler_secret.inngest_tls_key` / `inngest_tls_cert` in place to `*_next`, run the sole no-SSH CI delivery path `apply_target=inngest-host-replace` + `cutover-inngest.yml -f op=resume` (5–10 min scheduler window; keep human-actor tokens off lines adjacent to `-target...apply` per `lint-infra-no-human-steps.py`).
      - **PR 3a / 3b (retirement without orphaning state keys):** PR 3a collapses `INNGEST_TLS_CA` to single cert and adds `removed { from = ...; lifecycle { destroy = false } }` (strictly for state-only `tls_private_key`/`tls_self_signed_cert`, NEVER `doppler_secret`) while **retaining** the old `-target=` lines in `apply-web-platform-infra.yml` so Terraform actually plans and applies the `forget`; PR 3b deletes the `removed {}` tombstone and old `-target=` lines. (For a compromised key, confirm zero peers trust the old cert.)
      - **Explicitly preserve** the separate `### Rollback` (`:8288` `action=off`) section until `#11708` + `#10539` close.
  - `knowledge-base/engineering/operations/runbooks/proxy-tls-rotation.md` (single canonical home for `proxy-tls.tf` 3-PR zero-downtime rotation, linked from `proxy-tls.tf` `postcondition` and cross-linked from `origin-tls-mint.md`):
    - **PR 1:** Mint `proxy_server_next[0]`, add `-target=` / `terraform-target-parity.test.ts`, set `doppler_secret.proxy_tls_ca_accept_also` to `NEXT`, rolling deploy. **Mandatory PR 1 → PR 2 dual-host convergence gate:** query Better Stack to confirm BOTH `soleur-web-platform` and `soleur-web-2` logged `proxy-tls: cert loaded` (`slot="accept_also"`), `loadProxyTlsClientCa.accept-also-active`, and `relay_peer_probe result=ok` before merging PR 2 (prevents half-converged infinite `4014` WebSocket reconnect loop).
    - **PR 2:** Swap `PROXY_TLS_KEY` + `PROXY_TLS_CERT` to `NEXT` **and simultaneously swap `PROXY_TLS_CA_ACCEPT_ALSO` from `NEXT` to `OLD`** before rolling web deploy so mixed peers stay mutually trusted mid-rollout; verify `proxy-tls: cert loaded` (`slot="primary"` new `fingerprint256`) + `relay_peer_probe result=ok` on both hosts.
    - **PR 3a / 3b:** PR 3a removes `doppler_secret.proxy_tls_ca_accept_also` (requires `[ack-destroy]`) and adds `removed { from = ...[0]; lifecycle { destroy = false } }` for state-only `tls_*` while **retaining** old `-target=` entries so `forget` applies cleanly; PR 3b deletes the `removed {}` tombstones and old `-target=` entries.
    - **No-SSH `## Verification & Triage` section** (`hr-no-ssh-fallback-in-runbooks`): leads with Better Stack queries (`proxy-tls: cert loaded`, `loadProxyTlsClientCa.accept-also-active`, `relay_peer_probe`, `pqc_peer_kex_probe`) + Sentry `feature:control_plane_route` (no SSH outside a last-resort subsection).
  - `knowledge-base/engineering/operations/runbooks/origin-tls-mint.md`:
    - Add `## Crypto-Agile PQC Rotation Readiness (ADR-343 / #13778)` documenting: `replace=true` zero-downtime overlap workflow (citing `plugins/soleur/test/mint-origin-ca-cert.test.sh` as offline rehearsal proof + no-SSH Better Stack verification on `"origin-tls: listening (Cloudflare strict-mode origin), certificate loaded"` comparing `fingerprint256` and `notAfter` across BOTH `soleur-web-platform` and `soleur-web-2` before revoking old `cert_id`), future ML-DSA/hybrid Origin CA parameters (`request_type`, `MC_MIN_DAYS_ISSUED` in `scripts/mint-origin-ca-cert.sh`), `CLOUDFLARE_ORIGIN_CA_ROOTS` `2029-08-15` expiry rotation trigger in `apps/web-platform/server/origin-tls-kex-state.ts`, `CF_API_TOKEN_ORIGIN_CA` `2027-02-20` renewal trigger, `#12743` Authenticated Origin Pulls coordination (2-CA client-cert bundle requirement if AOP is enabled), and a 1-line cross-link to `proxy-tls-rotation.md`.
  - `knowledge-base/engineering/architecture/decisions/ADR-294-inngest-link-tls-terminator-and-flagged-flip.md`: append dated addendum recording TLS 1.3 + `X25519MLKEM768` (with `X25519:prime256v1` fallback + `CIPHER_SERVER_PREFERENCE`), 2-cert positive `CA:FALSE` + IP-SAN overlap validation, and `:8288` disposition (`#11708` + `#10539`).
  - `knowledge-base/engineering/architecture/decisions/ADR-118-proxy-cert-sans-track-the-cluster-roster.md`: append dated addendum explicitly **superseding** the `#12167` automatic SAN-replace clause with `prevent_destroy = true`, `is_ca_certificate = false`, removal of `early_renewal_hours = 720`, `ignore_changes = [ip_addresses, dns_names]` + IP+DNS roster `postcondition` in `proxy-tls.tf`, and `PROXY_TLS_CA_ACCEPT_ALSO` 3-PR zero-downtime rotation.
  - `scripts/encryption-posture-ledger.json`: retarget `connections[27]` (`deploy.soleur.ai -> web-1 webhook`) from `#13778` to `#12867` (CTO T7). Keep `connections[5]` at `classical-exception` / `disclosed_as: "not-publicly-claimed"` in PR 1 (CLO C-CLO-2).

#### Phase 4 (PR 1): Live-Verification Follow-Through Probe (Phase 2.9.1)

- Create `scripts/followthroughs/inngest-stunnel-pqc-13778.sh` + `scripts/followthroughs/inngest-stunnel-pqc-13778.test.sh` (avoiding literal `web-1` / `10.0.1.10` to stay within `web-hosts-generic.test.sh` `IP_CEIL`/`KEY_CEIL`, and avoiding literal `knowledge-base/...` paths on executable lines to stay clean under `test-affected-kb-consumers.test.sh`):
  - Places `#7797` xtrace refusal (`case "$-" in *x*) ... exit 78 ;; esac` + `[[ "${SHELLOPTS:-}" == *xtrace* ]]`) as the **first executable command** immediately after `set -uo pipefail` (`lint-shell-trace-credential-refusal.py` Rule A).
  - Uses `scripts/betterstack-query.sh` Mode 1 positional ClickHouse SQL (`FORMAT JSONEachRow`, substring-first `position(raw, ...)` pushdown, **mandatory `remote($BS_TABLE) UNION ALL s3Cluster(primary, $BS_TABLE_S3)` with `_row_type = 1` on the S3 arm** so the daily sweeper is never blind past the ~40-minute hot buffer, static `dt >= now() - INTERVAL 30 DAY` + `ORDER BY dt DESC LIMIT 2000` with zero SQL interpolation of Query 1 values to eliminate ClickHouse SQL injection; exits `3 CANNOT ESTABLISH` if either query hits `LIMIT 2000`; real-script shimmed-`curl` unit test per learning `2026-12-09` asserting both `$BS_TABLE` and `$BS_TABLE_S3`).
  - **Causal AP-027 run-anchor grading (prevents pre-replace opportunistic OpenSSL 3.5 ML-KEM false-PASS and `SSH_ORIGINAL_COMMAND` log spoofing with zero extra credentials):**
    1. Query 1 (`soleur-inngest` `tls-health`, with `# CHECK-ISO-MARKER`, `# CHECK-ISO-STAGE`, `# CHECK-ISO-SHIPPER`, `# CHECK-ISO-HOST`, `.message | startswith("SOLEUR_INNGEST_BOOT_STAGE stage=tls-health ")`): select rows carrying `tls_proto=` and `boot_id` matching `^[0-9a-f]{8}$` (`!= "e253aab4"`). If 0 rows exist → exit `2` (`NOT YET: awaiting post-replace soleur-inngest tls-health`). Select the latest `boot_id` (`B_new`), read `t_new_boot_epoch` strictly from the outer ClickHouse `.dt` column (never `.raw.dt`) as `min(outer_dt_epoch)` for `B_new`, and grade the **latest** row of `B_new`: require `unit=active`, `listener=1`, `served_sha256` and `cert_sha256` both matching `^[0-9a-f]{64}$` and equal, `tls_proto=TLSv1.3`, `tls_kex=X25519MLKEM768`, `tls_8443_packets > 0` (wrong `tls_proto`/`tls_kex` → exit `1 FAIL`).
    2. Query 2 (`SYSLOG_IDENTIFIER='ci-deploy'`): filter locally by outer ClickHouse `outer_dt_epoch >= t_new_boot_epoch` and anchor decoded `.message` strictly over the whole line (`^pqc_inngest_kex_probe target=10\.0\.1\.40 port=8443 tls=(TLSv1\.[23]|none) kex=([A-Za-z0-9._-]{1,32}) result=(ok|error)$` or `^pqc_inngest_kex_probe target=10\.0\.1\.40 port=8443 skipped=(http_mode|exec_failed)$`, blocking `SSH_ORIGINAL_COMMAND` log spoofing) for BOTH `soleur-web-platform` and `soleur-web-2` (`(.host_name // .host)`), grading the **latest** row per host: both present & `tls=TLSv1.3 kex=X25519MLKEM768 result=ok` → exit `0` (`PASS`); any latest post-`t_new_boot` row showing wrong `tls`/`kex`, `result=error`, or `skipped=exec_failed` → exit `1` (`FAIL`); either host missing or `skipped=http_mode` → exit `2` (`NOT YET`, explicitly naming which of the 3 signals is missing).
  - **Exit semantics (`scripts/sweep-followthroughs.sh` contract):** `0` = `PASS` (sweeper posts `### Sweeper run: PASS` and closes the follow-through tracker issue, signaling readiness for PR 2 ledger flip), `2` = `NOT YET` (sweeper posts `TRANSIENT` and leaves open — pre-replace or awaiting web deploy), `1` = `FAIL` (sweeper posts `FAIL` and leaves open — post-replace row shows classical KEX, `result=error`, or `skipped=exec_failed`), `3` = `CANNOT ESTABLISH` (sweeper posts `TRANSIENT` and leaves open — missing creds/tools/query fault/limit saturation).
  - Register in `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh` (`AFFECTED_SCRIPTS_BETTERSTACK_EMITTER_READ_PATHS`), and atomically regenerate `scripts/suite-durations.tsv` + `scripts/suite-shard-legs.tsv` via `python3 scripts/regenerate-shard-manifest.py --incremental --write`. Do **not** add to `scripts/guard-vacuity-floor.test.sh` `PROMOTED_FILES` (`COVERED_DIRS='^(scripts/|...)'` at `:246` already auto-covers it, and `:1319` forbids `PROMOTED_FILES` entries matching `COVERED_DIRS`) and do **not** add an `ALLOW` entry to `scripts/lint-betterstack-emitter-read.sh` (`SYSLOG_IDENTIFIER='ci-deploy'` auto-passes `OK-EMITTER`; `inngest-tls-soak-10136.sh` is deleted only, with `# CHECK-ISO-*` self-mutation tests covering Query 1 in `.test.sh`). Also bump `BASELINE_DECLARED_PROBES` (`131` → `132`) in `plugins/soleur/test/preflight-discoverability-test.test.ts` with a `PLACEMENT`/`TRUTH`/`NO SUBSTITUTE` justification comment because this plan's `## Observability` block legitimately declares `credentials_required`.

#### Phase 5 (Post-Merge, Operator-Authorized Production Acts — No Standing Delegation)

1. Pre-flight: verify `CI=1 bash apps/web-platform/infra/inngest-userdata-budget.sh --json` green on `main`, `apply-deploy-pipeline-fix.yml` succeeded on PR 1 merge (so updated `ci-deploy.sh` is installed on both web hosts), zero open replace-hold issues, zero in-flight `web-platform-release.yml` runs, zero active in-flight user workflows, **zero active Claude crons** (so an emergency `action=off` cannot stall up to 4200 s behind a cron drain; pause PR merges touching `apps/web-platform/**` for the 5–10 min window), and run read-only `apply_target=inngest-host-replace -f confirm=REPLACE-INNGEST-HOST -f plan_only=true` (verifying `hel1` `cpx22` live stock, zero destroy/replace on `hcloud_volume.inngest_redis_luks`, all interlocks `ok`, and `live_id`).
2. Operator gives verbatim per-command authorization for live `inngest-host-replace` (`-f expected_inngest_server_id=<live_id>`) during a low-traffic, cron-quiet window with operator on standby (CPO-1).
3. After G3/G4 `bootstrap-done` passes and `tls-health` shows `listener=1 tls_proto=TLSv1.3 tls_kex=X25519MLKEM768` on the new `boot_id`, operator authorizes and approves `cutover-inngest.yml -f op=resume` in `inngest-cutover` and confirms `flushed-resume-no-reflush -> noop-done`.
4. Confirm `web-1` Ubuntu 24.04 `inngest-consumer-probe` recovers and stays green (`soleur-inngest-consumer-prd` heartbeat up), run a 1-line read-only Better Stack `_SYSTEMD_UNIT == "soleur-inngest-tls.service"` check (`inngest-server.md:2284`) confirming `inngest_terminator_filter` still drops healthy `LOG5` lines under Ubuntu 26.04 `stunnel4` 5.76+, and run a post-resume web release deploy (`web-platform-release.yml`, emitting post-`t_new_boot` `pqc_inngest_kex_probe` rows on both `soleur-web-platform` and `soleur-web-2`).
5. Run `doppler run -p soleur -c prd_terraform -- bash scripts/followthroughs/inngest-stunnel-pqc-13778.sh` → expect `PASS`.

#### Phase 6 (PR 2 — `Closes #13778`, After Live Probe PASS)

- Promote `connections[5]` in `scripts/encryption-posture-ledger.json` to `min_tls_version: "1.3"`, `pqc_kex: "hybrid-mlkem"`, remove `pqc_exception`, record live replace run ID + server ID + `tls-health` & `pqc_inngest_kex_probe` timestamps, and disclose classical TLS 1.3 fallback (`web-1` host `curl`), ECDSA P-256 leaf cert, and retained `:8288` (`#11708`/`#10539`) in `does_not_defend` while keeping `disclosed_as: "not-publicly-claimed"`.
- Update `inngest.baked_credentials_on_host` (`#8620` / `#14388` records duty) with new server ID + replace run ID without extending `expires_on: "2027-03-13"`.
- Append dated `[Updated ... (#13778)]` marker to `knowledge-base/legal/article-30-register.md` PA-13 §(g)(14) (CLO C-CLO-5).
- Retire `scripts/followthroughs/inngest-stunnel-pqc-13778.{sh,test.sh}` and its 4 registry entries (`scripts/test-all.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`, `scripts/lib/test-affected-paths.sh`; note `BASELINE_DECLARED_PROBES` in `plugins/soleur/test/preflight-discoverability-test.test.ts` remains `132` because this plan's archived/retained `## Observability` block keeps `credentials_required`), and open PR 2 with `Closes #13778`.

### Attack Surface Enumeration (Security Changes)

1. **`10.0.1.40:8443` (`stunnel4` terminator):** Checked by PR 1 (`sslVersionMin = TLSv1.3`, `curves = X25519MLKEM768:X25519:prime256v1`, `ciphersuites` inside `[inngest]`). Residual: classical TLS 1.3 fallback (`X25519`/`prime256v1`) while `web-1` stays on Ubuntu 24.04 (`#12867`/`#6964`).
2. **`10.0.1.40:8288` (legacy plaintext listener):** Retained through `#13778` cutover (CTO T2) for `action=off` rollback and `#11708` fresh `web-2` boot; counted every 5m (`legacy_8288_packets=0` live); physical closure tracked in `#11708` + `#10539`.
3. **`/mnt/data/inngest-link/inngest-ca.pem` (`NODE_EXTRA_CA_CERTS`):** Widened from 1 to 1–2 certs in `ci-deploy.sh`; every cert block individually checked for `!CA:TRUE`, no `Certificate Sign`, valid parse, non-expired, no `PRIVATE KEY`, cap `<= 16384 B` decoded (`<= 24000` b64).
4. **`PROXY_TLS_CERT` + `PROXY_TLS_CA_ACCEPT_ALSO` (`:8443`/`:8445`):** Additive client trust anchor only; never used as server signing key; startup logs + Sentry mirror on expired/unparseable cert + warn event whenever overlap slot is active.
5. **`inngest-boot-phone-home.sh` (direct POST bypassing Vector PII scrub):** New `tls_proto=` and `tls_kex=` tokens are strictly closed-charset (`[A-Za-z0-9._-]`, <=32 chars) sliced strictly before `Verify return code:`; zero raw `s_client` dumps, zero PEMs, zero secrets (CLO C-CLO-6).

### NFR Impacts (`knowledge-base/engineering/architecture/nfr-register.md`)

- **NFR-026 (Encryption In-Transit):** Strengthens `web -> inngest (10.0.1.40:8443)` from TLS 1.2 classical ECDHE to TLS 1.3 `X25519MLKEM768` hybrid KEX (register status unchanged in PR 1; updated only after live proof in PR 2).
- **NFR-027 (Encryption At-Rest):** Preserved untouched (`hcloud_volume.inngest_redis_luks` `prevent_destroy` + `delete_protection` intact; `#8620` root-disk records duty discharged in PR 2).

## Files to Edit

- `apps/web-platform/infra/cloud-init-inngest.yml` (stunnel4 TLS 1.3 + `curves` + `ciphersuites` inside `[inngest]`, `soleur-inngest-tls` `tls_proto`/`tls_kex` pre-Verify parsing, blank-line reclamation for `user_data` budget)
- `apps/web-platform/infra/inngest-host.test.sh` (parsed INI `[inngest]` assertions, updated `HRE` + KEX/spoof/redaction tests, bumped `INNGEST_HOST_MIN_ASSERTIONS`)
- `apps/web-platform/infra/ci-deploy.sh` (`PQC_INNGEST_KEX_JS` + `pqc_inngest_kex_probe` post-swap call; `_inngest_link_validate_ca` 1–2 cert per-block validation + 16 KiB/24 KiB caps; `RELAY_PROBE_JS` + `PQC_PEER_KEX_JS` `PROXY_TLS_CA_ACCEPT_ALSO` support)
- `apps/web-platform/infra/ci-deploy-pqc-probes.test.sh` (`PQC_INNGEST_KEX_JS` + `pqc_inngest_kex_probe` + `PROXY_TLS_CA_ACCEPT_ALSO` overlap tests)
- `apps/web-platform/infra/inngest-link-resolver.test.sh` (1–2 cert overlap validation tests, per-block CA/expiry/count rejections, hermetic 3-step `inngest-tls` rotation rehearsal)
- `apps/web-platform/server/proxy-tls.ts` (`PROXY_TLS_CA_ACCEPT_ALSO` multi-anchor `loadProxyTlsClientCa(): string[] | null` with primary-absent fail-closed + malformed-overlap fail-safe drop, multi-slot `logProxyCertExpiryAtStartup()`, `warnSilentFallback`)
- `apps/web-platform/server/session-proxy.ts` (`dial` `ca: string | string[]` consumer update)
- `apps/web-platform/server/inngest/exec-forward-client.ts` (`ExecForwardDeps.ca` widened to `string | readonly string[] | null`, empty-array fail-closed guard)
- `apps/web-platform/test/proxy-tls.test.ts` (`PROXY_TLS_CA_ACCEPT_ALSO` tests + `logProxyCertExpiryAtStartup` tests + live-loopback TLS 1.3 3-step zero-downtime rotation rehearsal on port `0`)
- `apps/web-platform/test/session-proxy.test.ts` (update `dial` `ca` type & matcher for `string[]`)
- `apps/web-platform/test/proxy-listener-status.test.ts` (update `pinnedHandshake` `ca` parameter for `string | string[]`)
- `apps/web-platform/infra/proxy-tls.tf` (`prevent_destroy = true` on key & cert, remove `early_renewal_hours = 720`, add `ignore_changes = [ip_addresses, dns_names]` + IP+DNS roster `postcondition` pointing to `proxy-tls-rotation.md`)
- `tests/scripts/test-destroy-guard-counter-web-platform.sh` (update `T47c` comment referencing superseded `#12167` SAN-replace rule)
- `scripts/encryption-posture-ledger.json` (PR 1: retarget `connections[27]` `tracking_issue` from `#13778` to `#12867` only; keep `connections[5]` at `classical-exception`)
- `knowledge-base/engineering/operations/runbooks/inngest-server.md` (`tls-health` new fields + `pqc_inngest_kex_probe` query + 3-PR zero-downtime `*_next` rotation procedure + preserved emergency `:8288` `action=off` rollback + `:8288` disposition)
- `knowledge-base/engineering/operations/runbooks/origin-tls-mint.md` (crypto-agile ML-DSA readiness, `MC_MIN_DAYS_ISSUED`, `CLOUDFLARE_ORIGIN_CA_ROOTS` `2029-08-15`, `CF_API_TOKEN_ORIGIN_CA` `2027-02-20`, `#12743` AOP notes, 1-line cross-link to `proxy-tls-rotation.md`)
- `knowledge-base/engineering/architecture/decisions/ADR-294-inngest-link-tls-terminator-and-flagged-flip.md` (dated addendum for TLS 1.3 + `X25519MLKEM768` + 2-cert CA overlap + `:8288` disposition)
- `knowledge-base/engineering/architecture/decisions/ADR-118-proxy-cert-sans-track-the-cluster-roster.md` (dated addendum superseding `#12167` SAN-replace clause with `prevent_destroy` + `PROXY_TLS_CA_ACCEPT_ALSO`)
- `scripts/test-all.sh` (retire `inngest-tls-soak-10136`, register `inngest-stunnel-pqc-13778`)
- `scripts/suite-durations.tsv` (swap `inngest-tls-soak-10136` -> `inngest-stunnel-pqc-13778`)
- `scripts/suite-shard-legs.tsv` (swap `inngest-tls-soak-10136` -> `inngest-stunnel-pqc-13778`)
- `scripts/lib/test-affected-paths.sh` (swap `inngest-tls-soak-10136` -> `inngest-stunnel-pqc-13778`)
- `scripts/lint-betterstack-emitter-read.sh` (delete retired `inngest-tls-soak-10136.sh` allowlist entry only)
- `plugins/soleur/test/preflight-discoverability-test.test.ts` (bump `BASELINE_DECLARED_PROBES` `131` → `132` with `PLACEMENT`/`TRUTH`/`NO SUBSTITUTE` comment for this plan's `discoverability_test.credentials_required` declaration)

## Files to Create

- `scripts/followthroughs/inngest-stunnel-pqc-13778.sh` (live dual-endpoint Better Stack probe verifying `soleur-inngest` `tls-health` + post-`t_new_boot` `soleur-web-platform`/`soleur-web-2` `pqc_inngest_kex_probe` across hot+S3 tables)
- `scripts/followthroughs/inngest-stunnel-pqc-13778.test.sh` (offline unit + mutation + shimmed-curl real-`betterstack-query.sh` suite for the follow-through probe)
- `knowledge-base/engineering/operations/runbooks/proxy-tls-rotation.md` (canonical 3-PR zero-downtime `PROXY_TLS_CA_ACCEPT_ALSO` rotation runbook linked from `proxy-tls.tf` `postcondition`)

## Files to Delete

- `scripts/followthroughs/inngest-tls-soak-10136.sh` (retired per its own header after `#10136` and `#11215` closed; CTO T2)
- `scripts/followthroughs/inngest-tls-soak-10136.test.sh` (paired test for retired soak probe)

## Open Code-Review Overlap

Checked open `code-review` issues (`gh issue list --label code-review --state open --limit 200`) and related open infra issues against every planned file:

- **`#14367`** (*pinned-CA curl calls: neutralise curl's compiled-in CA directory with an empty `--capath`*, touches `ci-deploy.sh`): **Acknowledge** — orthogonal fleet-wide curl `--capath` hardening across webhook/inngest/bastion callers; stays open for its own focused PR.
- **`#10243`** (*review: nft comment correction on PR 8945*, touches `cloud-init-inngest.yml`): **Acknowledge** — cosmetic nft comment edit; `inngest-nftables.sh` is untouched in `#13778` (CTO T2/T4).
- **`#3053`** (*review: empty-mount window during ci-deploy seed*, touches `ci-deploy.sh`): **Acknowledge** — unrelated volume-seed mount ordering; separate cycle.
- **`#10545`** (*Inngest host nft loader is not idempotent*, touches `cloud-init-inngest.yml`): **Acknowledge** — ruled out of scope by CTO T4 to protect 384 B `user_data` headroom; paired with `#10539`.
- **`#11081` & `#14882`** (*Inngest terminator `fetch_rc=93` / single unretried Doppler read*, touches `cloud-init-inngest.yml`): **Acknowledge** — ruled out of scope by CTO T4 due to 4 B `user_data` margin and `ExecStartPre` boot-surface risk; `#14882` tracks its own dedicated follow-through.
- **`#11708` & `#10539`** (*web-2 first-boot `:8288` & loopback `:8288` bind + Connect `50052/50053`*): **Acknowledge** — ruled out of scope by CTO T2; sequenced cleanly after `#13778` TLS 1.3 ML-KEM cutover so `action=off` emergency rollback and fresh `web-2` boot stay unbroken.
- **`#12743`** (*close port 80 / evaluate Authenticated Origin Pulls*): **Acknowledge** — cross-referenced in `origin-tls-mint.md` crypto-agile rotation readiness checklist; implementation stays in `#12743`.
- **`#13430`** (*move `infra-config-install.sh` out of the inngest payload*): **Acknowledge** — tracks structural KB-scale `user_data` headroom reclamation on `cloud-init-inngest.yml`, prerequisite before `#10539`/`#10545`/`#14882` add bytes to `cloud-init-inngest.yml`.

## Downtime & Cutover

*(Deepen-plan Phase 4.55 Zero-Downtime-First Gate — triggered by singleton `hcloud_server.inngest` `-replace`.)*

1. **Exact offline-inducing operation & affected surface:** Live delivery of `apps/web-platform/infra/cloud-init-inngest.yml` to `soleur-inngest` (`10.0.1.40`) via `apply-web-platform-infra.yml` `apply_target=inngest-host-replace` (`-replace=hcloud_server.inngest`, `-target=hcloud_server_network.inngest`, `-target=hcloud_volume_attachment.inngest_redis_luks`). Affects the self-hosted Inngest singleton scheduler and blocks `web-platform` releases at `ci-deploy.sh`'s `inngest_link` self-gate while `:8443` / `inngest-server` is stopped. Existing running web-platform containers continue serving end-user HTTP/WebSocket traffic throughout.
2. **Zero-downtime path evaluation:**
   - **PR 1 merge itself is 0 ms downtime:** `hcloud_server.inngest` is excluded from the per-merge `-target=` list; `ci-deploy.sh` and `proxy-tls.ts` ship on normal rolling web deploys with zero interruption (note `web-platform-release.yml` runs in a separate concurrency group from `apply-deploy-pipeline-fix.yml`, so the authoritative post-replace `pqc_inngest_kex_probe` rows come from the post-resume web deploy), and `proxy-tls.tf` lifecycle additions (`prevent_destroy`, `ignore_changes`, `postcondition`, removing `early_renewal_hours = 720`) produce a verified **in-place update (`Plan: 0 to add, 1 to change, 0 to destroy`, empirically checked 2026-12-28 against pinned `hashicorp/tls 4.3.0`)** with 0 ms downtime.
   - **Why active-active blue-green replacement is forbidden for `soleur-inngest`:** Per `ADR-100`, OSS Inngest v1.x is strictly single-writer against Postgres + sole-copy LUKS Redis AOF volume (`hcloud_volume.inngest_redis_luks`, attachable to at most one Hetzner server at a time); two live Inngest instances double-fire every cron, and in-place SSH edits are forbidden by `hr-prod-host-config-change-immutable-redeploy`.
   - **Residual bounded maintenance window (accepted with CPO-1 sign-off):** ~5–10 minutes end-to-end (destroy → create → Ubuntu 26.04 boot + LUKS reopen + zot bootstrap ~3–8 min → operator pre-staged `inngest-cutover` approval of `cutover-inngest.yml -f op=resume` + 30 s flip timer). Scheduled during a low-traffic, cron-quiet window with the operator on standby (CPO-1).
3. **Per-stage verification & rollback:**
   - **Pre-destroy:** `inngest-userdata-budget.sh` green (`>= 384 B` headroom), zero open replace-hold issues, `plan_only=true` rehearsal green (`hel1` `cpx22` stock available + `live_id` pinned + zero out-of-scope changes).
   - **Post-create, pre-resume:** `inngest-first-probe-gate.sh replace` passes + Better Stack `tls-health` confirms `listener=1 tls_proto=TLSv1.3 tls_kex=X25519MLKEM768` on the new `boot_id`.
   - **Post-resume:** `cutover-inngest.yml -f op=resume` reaches `flushed-resume-no-reflush` → `noop-done`; `soleur-inngest-consumer-prd` heartbeat stays up (proving `web-1` Ubuntu 24.04 classical TLS 1.3 fallback works); web release emits `pqc_inngest_kex_probe ... tls=TLSv1.3 kex=X25519MLKEM768 result=ok` on both `web-1` and `web-2`.
   - **Rollback:** Complete 4-step emergency recovery chain if `:8443` fails or breaks `web-1`: (1) run `inngest-link-flip.yml -f action=off -f confirm_off_after_rotation=OFF-AFTER-ROTATION` (explicit owner go; `:8288` stays open per CTO T2; note `action=off` runs a canary-then-prod fleet redeploy via `track.sh` that drains behind any in-flight cron up to 4200 s, and sets `FLIP_LEGAL_DUTY` requiring same-day Art. 30 PA-13(g)(14) / `2026-12-counsel-review-12742.md` correction if left standing on HTTP); (2) revert PR 1 and run `inngest-host-replace` + `cutover-inngest.yml -f op=resume`; (3) re-enable TLS with `inngest-link-flip.yml -f action=flip -f confirm=FLIP-INNGEST-LINK -f confirm_off_after_rotation=OFF-AFTER-ROTATION`; (4) run `inngest-key-rotate.yml` because rotated Inngest keys traversed plaintext `:8288` during the rollback window (`inngest-link-flip.yml:35`). If create fails post-destroy (DC stock race), `apply_target=inngest-host` (birth) recreates the host on the preserved LUKS volume.

## Infrastructure (IaC)

*(Plan Phase 2.8 — produced with `soleur:engineering:infra:terraform-architect`.)*

### Terraform changes

- **Modified files in `apps/web-platform/infra/`:**
  - `apps/web-platform/infra/cloud-init-inngest.yml` (template rendered by `inngest-host.tf` and `inngest-provision-rehearsal/rehearsal.tf`; zero new `templatefile()` variables).
  - `apps/web-platform/infra/proxy-tls.tf` (adds `lifecycle { prevent_destroy = true }` to `tls_private_key.proxy_server` and `tls_self_signed_cert.proxy_server`, removes `early_renewal_hours = 720`, adds `ignore_changes = [ip_addresses, dns_names]` + roster `postcondition` matching `webhook-tls.tf:93-108` — zero resource recreation on plan/apply).
  - `apps/web-platform/infra/inngest-tls.tf` (**unchanged** — `prevent_destroy = true` on `tls_private_key.inngest_link` and `tls_self_signed_cert.inngest_link` strictly preserved; zero cert rotation).
  - `apps/web-platform/infra/inngest-host.tf` (**unchanged** — already pins `image = "ubuntu-26.04"` and `server_type = var.inngest_server_type`, default `cpx22`).
- **Pinned providers (`apps/web-platform/infra/.terraform.lock.hcl`, Terraform `1.10.5` in CI):** `hetznercloud/hcloud` `1.63.0`, `hashicorp/tls` `4.3.0` (supports RSA/ECDSA/ED25519 only; no ML-DSA yet — PQ KEX is a TLS 1.3 handshake property independent of leaf cert algorithm), `dopplerhq/doppler` `1.21.2`, `hashicorp/random` `3.9.0`, `betterstackhq/better-uptime` `0.20.17`, `betterstackhq/logtail` `11.2.0`, `cloudflare/cloudflare` `4.52.7`, `integrations/github` `6.12.1`, `supabase/supabase` `1.11.0`.
- **Sensitive variables:** Zero new `TF_VAR_*` or Doppler secrets (`hr-tf-variable-no-operator-mint-default` preserved).

### Apply path

- **Does merging PR 1 alone mutate production? (Explicit `on.push.paths` census across `.github/workflows/*.yml`):**
  - **Does NOT touch `soleur-inngest`:** `apply-web-platform-infra.yml` fires on `apps/web-platform/infra/**` push, runs a 0-recreate meta-argument plan on `proxy-tls.tf` (`prevent_destroy`, `ignore_changes`, `postcondition`, remove `early_renewal_hours`), and explicitly excludes `hcloud_server.inngest` from its per-merge `-target=` allow-list. `build-inngest-bootstrap-image.yml` is `workflow_dispatch`-only (does not fire on push).
  - **DOES deploy web-host code & deploy helper on merge:** `apply-deploy-pipeline-fix.yml` fires on `apps/web-platform/infra/ci-deploy.sh` push and atomically installs updated `ci-deploy.sh` (`pqc_inngest_kex_probe`, 1–2 cert CA validator, `PROXY_TLS_CA_ACCEPT_ALSO`) on `web-1` and `web-2` (zero downtime); `web-platform-release.yml` fires on `apps/web-platform/**` push and performs a standard rolling container deploy of `proxy-tls.ts` / `session-proxy.ts` / `exec-forward-client.ts` (zero downtime, `PROXY_TLS_CA_ACCEPT_ALSO` unset = byte-identical trust set). Make this exact two-part statement the first line of the PR 1 body.
- **Live delivery to `soleur-inngest`:** Immutable re-provision (`hr-prod-host-config-change-immutable-redeploy`) via operator-authorized `workflow_dispatch` `apply_target=inngest-host-replace` (`plan_only=true` rehearsal first, then live apply with `expected_inngest_server_id=<live_id>`), followed by `cutover-inngest.yml -f op=resume`. Blast radius and bounded 5–10 min scheduler downtime documented in `## Downtime & Cutover`.

### Host fan-out

- **Zero new SSH `terraform_data` provisioners.** `soleur-inngest` is strictly cloud-init-only with deny-all public firewall (`hcloud_firewall.inngest`).
- **Fleet sibling classification:** `soleur-inngest` (`10.0.1.40`) is in scope via immutable replace; `web-1`/`web-2` receive `ci-deploy.sh` (`pqc_inngest_kex_probe` + 2-cert CA validator + `PROXY_TLS_CA_ACCEPT_ALSO`) and `proxy-tls.ts` through existing deploy flows (their `:9443` webhook terminators are already TLS 1.3 under ADR-346; `web-1` remains Ubuntu 24.04 under `#12867`); `soleur-git-data`, `soleur-registry`, and `soleur-bastion` are out of scope.

### Distinctness / drift safeguards

- `prevent_destroy = true` preserved on `inngest-tls.tf`, `inngest-redis-luks.tf`, `doppler_project.inngest`, `doppler_environment.inngest_prd`, and newly added to `proxy-tls.tf` (with `early_renewal_hours` removed so it never deadlocks per-merge applies).
- `inngest-host.tf` keeps zero references to `inngest-tls.tf` resources (pinned by `terraform-target-parity.test.ts`), keeps `ignore_changes = [ssh_keys]` only (no `ignore_changes = [user_data]`), and keeps `inngest-provision-rehearsal/rehearsal.tf` variable parity (zero new `templatefile()` vars).
- Remote R2 state (`soleur-terraform-state`, key `web-platform/terraform.tfstate`, `use_lockfile = false`) remains serialized by `terraform-apply-web-platform-host` + `deploy-inngest-restart` concurrency groups.

### Vendor-tier reality check

- Zero new vendors, zero new paid tiers, zero new Better Stack uptime monitors or heartbeats (`var.betterstack_paid_tier = false`, preserving 10/10 uptime monitor and 18–19/20 heartbeat headroom — `$0.00/mo` recurring spend delta; ~$0.03 transient Hetzner partial hour during replace; verify current Hetzner `cpx22` pricing at Hetzner's pricing page before budget decisions). Existing `logtail_exploration_alert.monitor_send_failed` already covers `SOLEUR_INNGEST_TLS_REFUSED`.

## Architecture Decision (ADR/C4)

*(Plan Phase 2.10 — `wg-architecture-decision-is-a-plan-deliverable`.)*

### ADR

- **Amend `ADR-294`** (`knowledge-base/engineering/architecture/decisions/ADR-294-inngest-link-tls-terminator-and-flagged-flip.md`): append a dated addendum (`2026-12-28`, `#13778`) recording: (a) service-level TLS 1.3 + `curves = X25519MLKEM768:X25519:prime256v1` in `/etc/soleur/inngest-tls.conf` (with classical fallback while `web-1` stays on Ubuntu 24.04), (b) supersession of the 2026-10-19 single-cert CA clause by bounded 1–2 non-CA leaf validation in `ci-deploy.sh` enabling 3-PR zero-downtime `*_next` rotation without plaintext `:8288` fallback or lifting `prevent_destroy`, and (c) `:8288` retention until `#11708` + `#10539` close.
- **Amend `ADR-118`** (`knowledge-base/engineering/architecture/decisions/ADR-118-proxy-cert-sans-track-the-cluster-roster.md`): append a dated addendum (`2026-12-28`, `#13778`) recording `prevent_destroy = true`, removal of `early_renewal_hours = 720`, `ignore_changes = [ip_addresses, dns_names]` + roster `postcondition` in `proxy-tls.tf`, and `PROXY_TLS_CA_ACCEPT_ALSO` for zero-downtime 3-PR rotation.

### C4 views

- **No C4 `.c4` model edit required** — verified by reading all three model files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) AND running `bash plugins/soleur/test/c4-count-parity.test.sh` (13/13 PASS):
  - **External human actors checked:** `founder`, `emailSender`, `betaContact`, `contributor`, `publicReader`, `supportUser` — none added or changed.
  - **External systems/vendors checked:** `cloudflare`, `doppler`, `betterstack`, `sentry`, `github`, `hetzner` — none added or changed.
  - **Containers/data stores checked:** `platform.infra.inngest`, `platform.infra.inngestRedis`, `platform.infra.inngestPostgres`, `platform.infra.hetzner`, `platform.webapp.api` — all already modeled; no new container, workflow, cron monitor, or heartbeat count changes (`c4-count-parity.test.sh` 13/13 PASS).
  - **Actor↔surface access relationships checked:** Zero change to access boundaries; protocol upgrade (`TLS 1.2 -> TLS 1.3 + X25519MLKEM768`) stays within the existing `hetzner -> inngest` private-network TLS terminator edge.

### Sequencing

- Both ADR addenda land in PR 1 clearly conditioned on the live `inngest-host-replace` + wire KEX proof (`status` on `ADR-294` stays unchanged until PR 2 confirms live proof).

## User-Brand Impact

- **If this lands broken, the user experiences:**
  - *Broken `stunnel4` config or missing classical TLS 1.3 fallback for `web-1`:* `web-1` host-side `ci-deploy.sh` self-gate fails closed (`inngest_link_selfgate_failed`), blocking all production releases/hotfixes, and `soleur-inngest-consumer-prd` heartbeat alerts red within 4 minutes; if `stunnel4` fails to start on `soleur-inngest`, background crons, scheduled reminders, and approved async actions fail (`503` / dropped events after retry exhaustion).
  - *Stretched `inngest-host-replace` → `op=resume` window or stalled rollback:* Scheduled crons, reminders, AND interactive `inngest.send` enqueues fail during the 5–10 min window (including non-idempotent flows such as `#10543` dashboard sends archiving a draft on failed enqueue), and web releases block until `op=resume` completes; if emergency `inngest-link-flip.yml action=off` is triggered while a Claude cron is active, the fleet redeploy can stall up to 4200 s (70 min) behind the cron drain (mitigated by Phase 5's zero-active-Claude-cron pre-flight check).
  - *Botched `PROXY_TLS_CA_ACCEPT_ALSO` parity or half-converged PR 1 → PR 2 rotation:* A malformed `ACCEPT_ALSO` crashing `RELAY_PROBE_JS` degrades `wrr_peer_judge` peer routing, and advancing PR 2 before both web hosts converge on PR 1 puts cross-host WebSocket users into an infinite `4014` reconnect loop (`session-proxy.ts:144`) and breaks `:8445` forwarded Inngest steps (`PlacementForwardError`) — mitigated by single-cert `X509Certificate` validation + `try/catch` in `RELAY_PROBE_JS`/`PQC_PEER_KEX_JS` and the mandatory PR 1 → PR 2 dual-host Better Stack convergence gate in `proxy-tls-rotation.md`.
- **If this leaks, the user's data / workflow is exposed via:**
  - *Weakened `NODE_EXTRA_CA_CERTS` 2-cert validation (BYOK key owner):* An X.509v1 / extensionless CA-capable cert OR a `CA:FALSE` leaf cert bearing an external-domain SAN (`DNS:api.anthropic.com`, `api.openai.com`, `api.github.com`) admitted into slot #2 of `inngest-ca.pem` would make the entire Next.js container trust an attacker leaf for outbound LLM/OAuth calls carrying decrypted user BYOK keys — mitigated by positive `^[[:space:]]*CA:FALSE$` + exact IP-only SAN (`IP Address:10.0.1.40`) + duplicate-fingerprint rejection on every cert block in `_inngest_link_validate_ca`.
  - *Silent KEX downgrade or plaintext `:8288` fallback (prompt-transit user):* An unverified classical downgrade on `10.0.1.40:8443` would leave user prompts and agent outputs HNDL-exposed while the ledger claims `hybrid-mlkem` (mitigated by Two-PR split + causal `inngest-stunnel-pqc-13778.sh`); invoking emergency `action=off` rollback (or `#11708` fresh `web-2` first boot) sends prompts, outputs, `INNGEST_EVENT_KEY`, and hashed `INNGEST_SIGNING_KEY` over plaintext `:8288` on `10.0.1.0/24` and triggers `FLIP_LEGAL_DUTY` + mandatory post-recovery `inngest-key-rotate.yml`.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Private-network TLS to Inngest carries user prompts, agent outputs, and `INNGEST_EVENT_KEY`/`INNGEST_SIGNING_KEY`, and `NODE_EXTRA_CA_CERTS` governs outbound container TLS trust; a single misconfiguration breaks deploys/scheduling or compromises confidentiality for an active founder.
- **CPO Sign-Off:** `APPROVED WITH CONDITIONS` (`CPO-1` through `CPO-5`, recorded in `## Domain Review`; `requires_cpo_signoff: true` in frontmatter; `soleur:engineering:review:user-impact-reviewer` required at review time).

## Observability

```yaml
liveness_signal:
  what: "soleur-inngest tls-health direct phone-home (unit=active, listener=1, tls_proto=TLSv1.3, tls_kex=X25519MLKEM768) + soleur-inngest-consumer-prd Better Stack heartbeat + post-swap web-host ci-deploy pqc_inngest_kex_probe (target=10.0.1.40 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok)"
  cadence: "5m for soleur-inngest-tls-health.timer; 60s for inngest-consumer-probe.timer; per-deploy for pqc_inngest_kex_probe; daily sweeper for scripts/followthroughs/inngest-stunnel-pqc-13778.sh"
  alert_target: "Better Stack Logs alert logtail_exploration_alert.monitor_send_failed (SOLEUR_INNGEST_TLS_REFUSED PRIORITY=2 -> Your team email) + Better Stack heartbeat soleur-inngest-consumer-prd (email/push) + GitHub issue sweeper"
  configured_in: "apps/web-platform/infra/cloud-init-inngest.yml, apps/web-platform/infra/betterstack-logs-alerts.tf, apps/web-platform/infra/inngest.tf, apps/web-platform/infra/ci-deploy.sh, scripts/followthroughs/inngest-stunnel-pqc-13778.sh"

error_reporting:
  destination: "Better Stack Logs source 2457081 (direct phone-home + Vector journald + Vector app_container_warn_filter) and Sentry web-platform via SENTRY_DSN (reportSilentFallback / warnSilentFallback in apps/web-platform/server/proxy-tls.ts, tagged with release context)"
  fail_loud: "SOLEUR_INNGEST_TLS_REFUSED reason=listener_down|cert_expiring (user.crit, inngest-tls-health); ci-deploy.sh inngest_link_ca_invalid / inngest_link_selfgate_failed (aborts deploy); pqc_inngest_kex_probe result=error|skipped=exec_failed; proxy-tls Sentry ops: proxy_cert_expiry (err=null, 4 distinct per-slot static messages), loadProxyTlsClientCa.accept-also-ignored, loadProxyTlsClientCa.accept-also-active, loadProxyTlsClientCa.accept-also-equals-primary; once-per-boot log.warn proxy-tls: cert loaded"

failure_modes:
  - mode: "stunnel4 fails to start on soleur-inngest after replace (bad inngest-tls.conf directive)"
    detection: "vector journald + direct phone-home (soleur-inngest-tls-health.timer emits listener=0 + user.crit SOLEUR_INNGEST_TLS_REFUSED reason=listener_down) and external synthetic inngest-heartbeat (soleur-inngest-consumer-prd misses 3x60s pings)"
    alert_route: "logtail_exploration_alert.monitor_send_failed (vector / Better Stack Logs) + betteruptime_heartbeat.inngest_consumer -> operator email/push"
  - mode: "web-1 Ubuntu 24.04 host curl fails TLS 1.3 handshake against 10.0.1.40:8443"
    detection: "inngest-heartbeat (inngest-consumer-probe.sh suppresses ping on soleur-inngest-consumer-prd) and workflow run log / webhook response (ci-deploy.sh emits INNGEST_LINK class=selfgate_failed phase=handshake and aborts deploy)"
    alert_route: "betteruptime_heartbeat.inngest_consumer + web-platform-release.yml workflow run log red run"
  - mode: "10.0.1.40:8443 silently downgrades to classical X25519 for Node 24 web containers (or pqc_inngest_kex_probe fails exec)"
    detection: "vector journald (ci-deploy.sh pqc_inngest_kex_probe logs kex!=X25519MLKEM768 or skipped=exec_failed) + direct phone-home (soleur-inngest tls-health reports tls_kex!=X25519MLKEM768), graded by workflow run log (scripts/followthroughs/inngest-stunnel-pqc-13778.sh exits 1 FAIL and blocks PR 2 ledger promotion)"
    alert_route: "scheduled-followthrough-sweeper.yml workflow run log comment on follow-through tracker issue"
  - mode: "Invalid, CA:TRUE, X.509v1, foreign-SAN, or expired second certificate injected during 2-cert CA overlap rotation"
    detection: "workflow run log / webhook response (ci-deploy.sh _inngest_link_validate_ca aborts deploy with inngest_link_ca_invalid why=ca|san|expired|count|size before touching /mnt/data/inngest-link/inngest-ca.pem) and pino -> Sentry mirror + release context (proxy-tls.ts logProxyCertExpiryAtStartup calls reportSilentFallback(null, ...) on expired/unparseable primary or PROXY_TLS_CA_ACCEPT_ALSO)"
    alert_route: "web-platform-release.yml workflow run log red run + Sentry web-platform unrouted issue stream (no dedicated sentry_alert rule for control_plane_route; pino ERROR/WARN also ships via vector app_container_warn_filter to Better Stack Logs source 2457081)"
  - mode: "Malformed/multi-PEM PROXY_TLS_CA_ACCEPT_ALSO dropped fail-safe at runtime, or stale forgotten PROXY_TLS_CA_ACCEPT_ALSO left set after rotation"
    detection: "pino -> Sentry mirror + release context + vector app_container_warn_filter (loadProxyTlsClientCa emits once-per-process reportSilentFallback(null, op=loadProxyTlsClientCa.accept-also-ignored) or warnSilentFallback(null, op=loadProxyTlsClientCa.accept-also-active|accept-also-equals-primary); logProxyCertExpiryAtStartup emits log.warn proxy-tls: cert loaded)"
    alert_route: "Sentry web-platform unrouted issue stream (feature=control_plane_route, tagged with release) + Better Stack Logs source 2457081 via vector app_container_warn_filter (checked by proxy-tls-rotation.md convergence gate)"

logs:
  where: "Better Stack Logs source 2457081 (shipper='cloud-init-phone-home' stage='tls-health'; SYSLOG_IDENTIFIER='ci-deploy' pqc_inngest_kex_probe; SYSLOG_IDENTIFIER='inngest-tls-health' PRIORITY='2'; Vector Source 1 soleur-inngest-tls.service) + Sentry web-platform"
  retention: "90 days in Better Stack Logs (EU eu-central-1a); 90 days in Sentry"

discoverability_test:
  command: bash scripts/followthroughs/inngest-stunnel-pqc-13778.sh
  expected_output: "PASS"
  credentials_required: "BETTERSTACK_QUERY_HOST, BETTERSTACK_QUERY_USERNAME, BETTERSTACK_QUERY_PASSWORD (Doppler soleur/prd_terraform) — queries live Better Stack ClickHouse tables for soleur-inngest tls-health (tls_proto=TLSv1.3 tls_kex=X25519MLKEM768) and web-1/web-2 ci-deploy pqc_inngest_kex_probe rows; no unauthenticated endpoint exposes private-network 10.0.1.40:8443 TLS KEX telemetry"
```

### Follow-Through Enrollment (Phase 2.9.1)

- **Verification script:** `scripts/followthroughs/inngest-stunnel-pqc-13778.sh` (paired with `scripts/followthroughs/inngest-stunnel-pqc-13778.test.sh`).
- **Tracker issue (filed post-merge on PR 1 ship, label `follow-through`, `domain/engineering`, `type/security`, `priority/p2-medium`):** carries directive:
  `<!-- soleur:followthrough script=scripts/followthroughs/inngest-stunnel-pqc-13778.sh earliest=<replace-date> secrets=BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD -->`
- **Secrets wiring:** `BETTERSTACK_QUERY_HOST`, `BETTERSTACK_QUERY_USERNAME`, and `BETTERSTACK_QUERY_PASSWORD` are already wired in `.github/workflows/scheduled-followthrough-sweeper.yml` (zero workflow secret additions needed).

## Encryption Posture

```yaml
at_rest:
  - store: hcloud_volume.inngest_redis_luks
    mechanism: luks
    evidence: "apps/web-platform/infra/inngest-redis-luks.tf + apps/web-platform/infra/cloud-init-inngest.yml (cryptsetup luksOpen -> /dev/mapper/inngest-redis -> /mnt/data; untouched by #13778)"
    defends_against: "a seized or RMA'd Hetzner block volume or raw volume snapshot exposing queued Inngest AOF job payloads"
    does_not_defend: "a compromised live inngest host with the unlocked mapper, root-disk baked credentials (inngest.baked_credentials_on_host tracked #8620/#14388), or R2 Terraform state holding INNGEST_REDIS_LUKS_KEY"
    disclosed_as: not-publicly-claimed
    live_verification: available
in_transit:
  - connection: "web-platform app (web hosts) -> dedicated inngest host (10.0.1.40:8443; leg 1)"
    enforced_at: "apps/web-platform/infra/cloud-init-inngest.yml (/etc/soleur/inngest-tls.conf sslVersionMin=TLSv1.3 curves=X25519MLKEM768:X25519:prime256v1); apps/web-platform/infra/inngest-tls.tf; apps/web-platform/infra/ci-deploy.sh (resolve_inngest_link + _inngest_link_validate_ca + pqc_inngest_kex_probe)"
    tls: "TLS 1.3 (stunnel4 + OpenSSL 3.5+ on soleur-inngest; X25519MLKEM768 preferred for Node 24 OpenSSL 3.5.9 web containers; classical X25519:prime256v1 TLS 1.3 fallback for web-1 Ubuntu 24.04 host curl). PR 1 keeps ledger row connections[5] at classical-exception until live replace + dual-endpoint wire proof; PR 2 promotes to 1.3 / hybrid-mlkem."
    cert_verification: on
    does_not_defend: "classical TLS 1.3 fallback for web-1 Ubuntu 24.04 host-side curl until web-1 retirement (#12867/#6964); classical ECDSA P-256 leaf cert identity under a future CRQC (ADR-343 Class C); dormant legacy :8288 accept retained until #11708 and #10539 close; compromised endpoint or leaked INNGEST_TLS_KEY from R2 state or soleur-inngest/prd; future simultaneous break of ML-KEM-768 and X25519"
    disclosed_as: not-publicly-claimed
  - connection: "web hosts <-> web hosts session-router proxy (:8443) and inngest-exec-receiver (:8445)"
    enforced_at: "apps/web-platform/server/proxy-tls.ts (INTERNAL_TLS_MIN_VERSION TLSv1.3 + loadProxyTlsClientCa with optional PROXY_TLS_CA_ACCEPT_ALSO); apps/web-platform/server/session-proxy.ts; apps/web-platform/server/inngest/exec-forward-client.ts; apps/web-platform/infra/proxy-tls.tf (prevent_destroy + roster postcondition)"
    tls: "TLS 1.3 with X25519MLKEM768 (already promoted to hybrid-mlkem in PR #14484; #13778 adds zero-downtime PROXY_TLS_CA_ACCEPT_ALSO overlap + prevent_destroy without downgrading TLS or KEX)"
    cert_verification: on
    does_not_defend: "classical ECDSA P-256 shared leaf cert identity under a future CRQC; compromised web host holding PROXY_TLS_KEY; temporary 2-anchor trust window while PROXY_TLS_CA_ACCEPT_ALSO is explicitly set during a rotation"
    disclosed_as: not-publicly-claimed
  - connection: "Cloudflare edge -> web hosts origin (app.soleur.ai :3443)"
    enforced_at: "apps/web-platform/server/origin-tls.ts; scripts/mint-origin-ca-cert.sh; knowledge-base/engineering/operations/runbooks/origin-tls-mint.md"
    tls: "TLS 1.2+ with TLS 1.3 X25519MLKEM768 preferred (Cloudflare Origin CA 15y ECC P-256; #13778 updates crypto-agile rotation runbook only, zero runtime protocol change)"
    cert_verification: on
    does_not_defend: "Cloudflare edge TLS termination; legacy TLS 1.2 fallback; classical ECC P-256 Origin CA signatures until Cloudflare ships ML-DSA Origin CA; unverified client certs until #12743 Authenticated Origin Pulls"
    disclosed_as: not-publicly-claimed
```

## Guard Contract

*(Plan Phase 2.12 — verified via `python3 scripts/lint-guard-contract.py`.)*

### Guard 1 — Inngest `stunnel4` TLS 1.3 / `X25519MLKEM768` INI & `tls-health` KEX Guard (`apps/web-platform/infra/inngest-host.test.sh`)

**Property.** `/etc/soleur/inngest-tls.conf` rendered from `apps/web-platform/infra/cloud-init-inngest.yml` enforces TLS 1.3 with `X25519MLKEM768` prioritized ahead of classical TLS 1.3 fallback inside the `[inngest]` service section, and `/usr/local/bin/soleur-inngest-tls` extracts `tls_proto` and `tls_kex` exclusively from pre-`Verify return code:` handshake lines without redaction corruption.

**Assembly.** Every stunnel directive flows through the single `write_files` entry `/etc/soleur/inngest-tls.conf` in `apps/web-platform/infra/cloud-init-inngest.yml`, parsed by section (`__global__` vs `[inngest]`) via the INI parser in `apps/web-platform/infra/inngest-host.test.sh` (and rendered through `inngest-userdata-budget.sh` + `cloud-init-user-data-size.test.ts`); every `tls-health` telemetry token flows through `/usr/local/bin/soleur-inngest-tls` and `inngest-boot-phone-home.sh` in the same file, exercised in the sandboxed harness of `inngest-host.test.sh` and bounded by `INNGEST_HOST_MIN_ASSERTIONS`.

**Threat model.** accidental drift — protects against misplaced global `stunnel4` directives, dropped `X25519MLKEM768` or classical fallback curves, and post-`Verify return code:` spoofed KEX parsing; accepted residual: conditional `stunnel4` binary validation only runs on hosts with OpenSSL >= 3.5 (live Ubuntu 26.04 boot + `tls-health` probe close the residual on host replace).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Move `ciphersuites = ...` or `curves = ...` out of `[inngest]` into `__global__` (above `[inngest]`) in `cloud-init-inngest.yml` | RED |
| 2 | Remove `X25519MLKEM768` from `curves` OR drop classical fallback `:X25519` (breaking `web-1` Ubuntu 24.04) OR restore `sslVersionMin = TLSv1.2` | RED |
| 3 | Inject a spoofed `Negotiated TLS1.3 group: X25519MLKEM768` line AFTER `Verify return code: 0 (ok)` OR inside `subject=CN = ...` BEFORE `-----END CERTIFICATE-----` in an OpenSSL classical (`Peer Temp Key: X25519, 253 bits`) `s_client` stub output (precondition passes: handshake succeeds; property fails: spoofed KEX accepted) | RED |
| 4 | Add a second `curves = X25519` directive after the compliant first `curves = X25519MLKEM768:X25519:prime256v1` line inside `[inngest]` | RED |
| 5 | Dispatch/vacuity: break the `tls_entry /etc/soleur/inngest-tls.conf` extractor so it returns empty string (0 directives checked) | RED |
| 6 | Harness mutation: remove `INNGEST_HOST_MIN_ASSERTIONS` check or lower case counter below floor in `inngest-host.test.sh` | RED |
| 7 | Must-PASS non-canonical: OpenSSL 3.2 `s_client` stub emitting `Protocol  : TLSv1.3` + `Peer Temp Key: X25519, 253 bits` (valid classical fallback shape) with `inngest-boot-phone-home.sh` redactor applied | PASS |

### Guard 2 — Inngest 1–2 Cert CA Validator & Post-Swap `pqc_inngest_kex_probe` Guard (`apps/web-platform/infra/inngest-link-resolver.test.sh` & `apps/web-platform/infra/ci-deploy-pqc-probes.test.sh`)

**Property.** `_inngest_link_validate_ca` in `apps/web-platform/infra/ci-deploy.sh` admits only 1 or 2 non-expired, non-CA leaf certificates within size bounds and rejects any bundle where ANY certificate (first or second) violates parse, expiry, `CA:FALSE`, or `Certificate Sign`, while `pqc_inngest_kex_probe` emits only closed-grammar KEX tokens against `10.0.1.40:8443` with `rejectUnauthorized: true`.

**Assembly.** All Inngest CA installations flow through the single chokepoint `_inngest_link_validate_ca` inside `resolve_inngest_link` (`apps/web-platform/infra/ci-deploy.sh:4849`), and all post-swap web-container Inngest KEX probes flow through `pqc_inngest_kex_probe` / `PQC_INNGEST_KEX_JS` (`ci-deploy.sh`, invoked once right after `core_dump_posture_probe || true` at `ci-deploy.sh:7008-7010`). Tested via `inngest-link-resolver.test.sh` and `ci-deploy-pqc-probes.test.sh` with call-site assertion counters and floors.

**Threat model.** deliberate evasion — `_inngest_link_validate_ca` guards `NODE_EXTRA_CA_CERTS` (container-wide outbound trust) against a smuggled `CA:TRUE`, X.509v1/extensionless, external-domain-SAN (`DNS:api.anthropic.com`), duplicate, expired, or oversized 2nd cert block during rotation, and `pqc_inngest_kex_probe` refuses unverified certificates, `NODE_TLS_REJECT_UNAUTHORIZED=0`, empty CA fallback, or TLS 1.2 downgrades; accepted residual: `pqc_inngest_kex_probe` runs per deploy (non-blocking) rather than on a 5-minute timer, mitigated by 5-minute `soleur-inngest` `tls-health` and `inngest-stunnel-pqc-13778.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Feed a 2-cert bundle where cert #1 is a valid non-CA leaf (`IP Address:10.0.1.40`) and cert #2 has `basicConstraints = CA:TRUE`, `keyUsage = keyCertSign`, OR is an X.509v1 / extensionless cert omitting `CA:FALSE` (second-member mutation; precondition passes: valid cert #1, `n_cert == 2`) | RED |
| 2 | Feed a 2-cert bundle where cert #1 is valid (`IP Address:10.0.1.40`) and cert #2 is an unexpired `CA:FALSE` leaf bearing `SAN: DNS:api.anthropic.com` (or duplicate `OLD+OLD`, or expired cert #2) | RED |
| 3 | Feed a 3-cert bundle of valid non-CA leaf certs (`n_cert == 3`) | RED |
| 4 | Change `rejectUnauthorized: true` to `false`, drop `NODE_TLS_REJECT_UNAUTHORIZED === "0"` refusal, or remove `minVersion:"TLSv1.3"` in `PQC_INNGEST_KEX_JS` | RED |
| 5 | Dispatch/vacuity: empty `PQC_INNGEST_KEX_JS` extraction or bypass `_inngest_link_validate_ca` loop so 0 certs are validated | RED |
| 6 | Harness mutation: comment out the `_IL_WHY=ca` assertion on the 2nd-cert-is-CA case in `inngest-link-resolver.test.sh` (drops below exact `MIN_ROWS` floor) | RED |
| 7 | Must-PASS non-canonical: 2-cert PEM bundle containing one ECDSA P-256 leaf and one ECDSA P-384 leaf (different key algorithms simulating crypto-agile swap), both `CA:FALSE`, unexpired, `IP Address:10.0.1.40`, with leading non-PEM comment prose | PASS |

### Guard 3 — `proxy-tls` Multi-Anchor Overlap & Terraform `prevent_destroy` / Roster Postcondition Guard (`apps/web-platform/test/proxy-tls.test.ts` & `apps/web-platform/infra/ci-deploy-pqc-probes.test.sh`)

**Property.** `loadProxyTlsClientCa()` trusts both `PROXY_TLS_CERT` and optional `PROXY_TLS_CA_ACCEPT_ALSO` across all four consumers (`session-proxy.ts`, `exec-forward-client.ts`, `RELAY_PROBE_JS`, `PQC_PEER_KEX_JS`) with `rejectUnauthorized: true` and `TLSv1.3`, reports expiry across every loaded cert, and `apps/web-platform/infra/proxy-tls.tf` prevents accidental cert destruction or silent SAN drift on roster additions.

**Assembly.** Client trust loading flows through `loadProxyTlsClientCa()` in `apps/web-platform/server/proxy-tls.ts` (consumed by `session-proxy.ts:140` and `exec-forward-client.ts:346,364`) and the container probe scripts `RELAY_PROBE_JS` / `PQC_PEER_KEX_JS` in `apps/web-platform/infra/ci-deploy.sh`; Terraform lifecycle invariants live in `apps/web-platform/infra/proxy-tls.tf` (`tls_private_key.proxy_server`, `tls_self_signed_cert.proxy_server`) checked by `proxy-tls.test.ts` / `terraform-target-parity.test.ts` / `web-hosts-generic.test.sh`.

**Threat model.** accidental drift — prevents a single-CA regression across the 4 consumers during rotation, silent expiry of the overlap anchor, or accidental Terraform cert destruction (`early_renewal_hours` / roster SAN drift); accepted residual: temporary 2-anchor trust window while `PROXY_TLS_CA_ACCEPT_ALSO` is explicitly configured during active rotation (surfaced by `warnSilentFallback`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop `PROXY_TLS_CA_ACCEPT_ALSO` from `loadProxyTlsClientCa()` or from `RELAY_PROBE_JS` / `PQC_PEER_KEX_JS` | RED |
| 2 | Provide a valid `PROXY_TLS_CERT` and a multi-PEM (`validCert + rogueCA`), `CA:true`, or EXPIRED `PROXY_TLS_CA_ACCEPT_ALSO` (second-member mutation; precondition passes: primary cert valid) and check `loadProxyTlsClientCa()` / `logProxyCertExpiryAtStartup()` (`err === null`) | RED |
| 3 | Re-add `early_renewal_hours = 720` or remove `prevent_destroy = true` or remove the `postcondition` block in `apps/web-platform/infra/proxy-tls.tf` | RED |
| 4 | Dispatch/vacuity: return `[]` or `null` from `loadProxyTlsClientCa()` when both env vars are set | RED |
| 5 | Harness mutation: drop the live TLS 1.3 handshake assertion in `proxy-tls.test.ts` 3-step rotation rehearsal | RED |
| 6 | Must-PASS non-canonical: Step 2 mixed-fleet rehearsal where server presents `NEXT` (ECDSA P-384) while client loads `PROXY_TLS_CERT=OLD` (ECDSA P-256) + `PROXY_TLS_CA_ACCEPT_ALSO=NEXT` (with `\n`-escaped Docker env-file formatting) | PASS |

### Guard 4 — Live Dual-Endpoint KEX Follow-Through Probe (`scripts/followthroughs/inngest-stunnel-pqc-13778.sh` & `.test.sh`)

**Property.** `scripts/followthroughs/inngest-stunnel-pqc-13778.sh` exits `0` (`PASS`) if and only if post-replace Better Stack rows prove BOTH `soleur-inngest` `tls-health` (`unit=active`, `listener=1`, `served_sha256==cert_sha256`, `tls_proto=TLSv1.3`, `tls_kex=X25519MLKEM768`, `tls_8443_packets>0`) AND web-container `pqc_inngest_kex_probe` (`tls=TLSv1.3`, `kex=X25519MLKEM768`, `result=ok`) on both `soleur-web-platform` and `soleur-web-2`.

**Assembly.** Single follow-through script `scripts/followthroughs/inngest-stunnel-pqc-13778.sh` invoking `scripts/betterstack-query.sh` Mode 1 SQL (`remote($BS_TABLE) UNION ALL s3Cluster(primary, $BS_TABLE_S3)`) against Better Stack source `2457081` with causal `t_new_boot` anchoring, tested by `scripts/followthroughs/inngest-stunnel-pqc-13778.test.sh` (auto-covered by `scripts/guard-vacuity-floor.test.sh` `COVERED_DIRS`, registered in `scripts/test-all.sh`, and `OK-EMITTER` via `SYSLOG_IDENTIFIER='ci-deploy'` in `scripts/lint-betterstack-emitter-read.sh`).

**Threat model.** deliberate evasion — prevents premature ledger promotion (`connections[5]` -> `hybrid-mlkem`) via foreign/spoofed log lines, pre-replace rows, or single-host partial passes; accepted residual: depends on Better Stack ClickHouse query availability (`exit 3 CANNOT ESTABLISH` fails closed, never closes tracker).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `soleur-inngest` `tls-health` shows `tls_kex=X25519MLKEM768` AND `web-1` `pqc_inngest_kex_probe` shows `X25519MLKEM768`, while `web-2` `pqc_inngest_kex_probe` shows `kex=X25519` (second-member failure) | RED (exit 1 `FAIL`) |
| 2 | Foreign journald row quoting `stage=tls-health tls_proto=TLSv1.3 tls_kex=X25519MLKEM768` without `shipper="cloud-init-phone-home"` / `marker="SOLEUR_INNGEST_BOOT_STAGE"`, OR a `SYSLOG_IDENTIFIER=ci-deploy` `SSH_ORIGINAL_COMMAND:` row quoting `pqc_inngest_kex_probe ... result=ok` mid-line (precondition passes: substring matches; property fails: spoofed emitter / unanchored message) | RED (exit 2 `NOT YET`) |
| 3 | Delete any `# CHECK-*` isolation/predicate line in `inngest-stunnel-pqc-13778.sh` (self-mutation battery inside `.test.sh`) | RED |
| 4 | Dispatch/vacuity: empty Better Stack result set (0 rows) or query rc != 0 | RED (exit 2 `NOT YET`, never exit 0) |
| 5 | Harness mutation: drop the shimmed-`curl` real-`scripts/betterstack-query.sh` invocation case or lower `MIN_CASES` | RED |
| 6 | Must-PASS non-canonical: valid post-replace `tls-health` row carrying `fetch_rc=93` (known pre-existing `#11081`) alongside `unit=active listener=1 served_sha256==cert_sha256 tls_proto=TLSv1.3 tls_kex=X25519MLKEM768` plus green `pqc_inngest_kex_probe` on both `soleur-web-platform` and `soleur-web-2` | PASS (exit 0) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #13778] Once `inngest` runs Ubuntu 26.04 / OpenSSL 3.5+ (W3.1), update `/etc/soleur/inngest-tls.conf` to require TLS 1.3 with `X25519MLKEM768` hybrid KEX and confirm via `tls-health` telemetry (do NOT rotate `prevent_destroy` `inngest_link` leaf cert solely for KEX)." | Phase 1 (1.1–1.4), Phase 2.1 (`pqc_inngest_kex_probe`), Phase 4 (`inngest-stunnel-pqc-13778.sh`), `cloud-init-inngest.yml`, `inngest-host.test.sh` | mapped |
| 2 | "[issue #13778] Remove the legacy plaintext `:8288` listener once soak closure completes (`Ref #10136`)." | Phase 2.2 (retire `inngest-tls-soak-10136.*`) + documented disposition in `inngest-server.md` / `ADR-294` | descoped — justification: CTO Ruling T2 (2026-12-28) retains the `:8288` nft accept rule through `#13778` cutover because `inngest-link-flip.yml action=off` is the sole zero-replace rollback during the TLS 1.3 ML-KEM host replace, `#11708` (`cloud-init.yml:832`) still hardcodes `:8288` on fresh `web-2` first boot, and `#10539` tracks the `inngest-bootstrap.sh` `--host 127.0.0.1` rebuild + Connect `50052/50053`; PR 1 retires the completed `#10136`/`#11215` soak probe and sequences physical `:8288` closure onto `#11708` + `#10539`. |
| 3 | "[issue #13778] Document and wire crypto-agile rotation runbooks/checks for the 10–15yr certs (`origin-tls-mint.md`, `proxy-tls.tf`, `inngest-tls.tf`) so switching to ML-DSA / hybrid certs is a zero-downtime routine when Cloudflare Origin CA / Terraform `tls` provider support ships (`Ref #12743` for Authenticated Origin Pulls)." | Phase 3 (3.1–3.3): `ci-deploy.sh` 1–2 cert CA overlap + rehearsal, `proxy-tls.ts` `PROXY_TLS_CA_ACCEPT_ALSO` + consumers + `proxy-tls.tf` `prevent_destroy`/postcondition + live TLS rehearsal, `origin-tls-mint.md` + `inngest-server.md` runbooks | mapped |
| 4 | "[issue #13778] Update `scripts/encryption-posture-ledger.json` for `web -> inngest` connection once live-verified." | Phase 3.3 (PR 1 retargets `connections[27]`, keeps `connections[5]` honest at `classical-exception`) + Phase 4 (`inngest-stunnel-pqc-13778.sh`) + Phase 5 (operator-authorized live replace/probe) + Phase 6 (PR 2 promotes `connections[5]` to `1.3` / `hybrid-mlkem` after live proof) | mapped |
| 5 | "[issue #13778 AC1] Live probe confirms `web -> inngest (10.0.1.40:8443)` negotiates TLS 1.3 `X25519MLKEM768`." | Phase 1.2 (`tls-health`), Phase 2.1 (`pqc_inngest_kex_probe`), Phase 4 (`inngest-stunnel-pqc-13778.sh`), Phase 5 (live replace + web deploy) | mapped |
| 6 | "[issue #13778 AC2] Crypto-agile rotation procedure documented and tested in rehearsal for internal certs without violating `prevent_destroy` invariants." | Phase 3.1 (`inngest-link-resolver.test.sh` 3-step rehearsal), Phase 3.2 (`proxy-tls.test.ts` live TLS 3-step rehearsal + `proxy-tls.tf` `prevent_destroy`), Phase 3.3 (`origin-tls-mint.md`, `inngest-server.md`, `mint-origin-ca-cert.test.sh`) | mapped |
| 7 | "[issue #13778 AC3] `scripts/encryption-posture-ledger.json` updated." | Phase 3.3 (PR 1 `connections[27]` hygiene) + Phase 6 (PR 2 `connections[5]` promotion + `#8620` `inngest.baked_credentials_on_host`) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/infra/cloud-init-inngest.yml` (`inngest-tls.conf` + `soleur-inngest-tls` + blank-line trim) | asks 1, 5 | asked |
| `apps/web-platform/infra/inngest-host.test.sh` | asks 1, 5 | inferred — justification: pins `/etc/soleur/inngest-tls.conf` lines (`:937`) and `tls-health` `HRE` (`:1094`); PR 1 cannot pass CI without updating these assertions and adding KEX/spoof regression coverage. |
| `apps/web-platform/infra/ci-deploy.sh` (`pqc_inngest_kex_probe` + `_inngest_link_validate_ca` 1–2 cert overlap + `PROXY_TLS_CA_ACCEPT_ALSO`) | asks 3, 5, 6 | asked |
| `apps/web-platform/infra/ci-deploy-pqc-probes.test.sh` & `apps/web-platform/infra/inngest-link-resolver.test.sh` | asks 3, 5, 6 | inferred — justification: tests and guards `ci-deploy.sh` probe scripts and `_inngest_link_validate_ca` (plus hosts the hermetic 3-step `inngest-tls` rotation rehearsal required by AC2). |
| `apps/web-platform/server/proxy-tls.ts`, `session-proxy.ts`, `exec-forward-client.ts`, `proxy-tls.test.ts`, `session-proxy.test.ts`, `proxy-listener-status.test.ts`, `proxy-tls.tf`, `test-destroy-guard-counter-web-platform.sh` | asks 3, 6 | asked (with consumer test/comment updates inferred — justification: `hr-type-widening-cross-consumer-grep` + `ADR-118` `#12167` supersession require updating every consumer type/assertion and `T47c` comment in the same PR) |
| `knowledge-base/engineering/operations/runbooks/inngest-server.md`, `proxy-tls-rotation.md`, & `origin-tls-mint.md` | asks 1, 3, 6 | asked |
| `ADR-294` & `ADR-118` addenda | — | inferred — justification: `wg-architecture-decision-is-a-plan-deliverable` (plan Phase 2.10) requires amending governing ADRs in the same PR when changing `inngest-tls.conf` TLS 1.3/KEX, `inngest-ca.pem` 1->2 cert invariant, and `proxy-tls.tf` `prevent_destroy`. |
| `scripts/encryption-posture-ledger.json` (`connections[27]` retarget in PR 1; `connections[5]` promotion in PR 2) | asks 4, 7 | asked (with `connections[27]` retargeting inferred — justification: CTO T7 & CLO C-CLO-4 prevent leaving a stale `#13778` exception pointer on `web-1` webhook stunnel when `#13778` closes). |
| `scripts/followthroughs/inngest-stunnel-pqc-13778.{sh,test.sh}` + 4 test registry files + `preflight-discoverability-test.test.ts` (`BASELINE_DECLARED_PROBES`) | asks 4, 5 | inferred — justification: Epic `#13780` No Standing Delegation + ADR-343 C1 forbid claiming `hybrid-mlkem` before live operator-authorized `inngest-host-replace`; plan Phase 2.9.1 mandates an automated follow-through probe + registry wiring for post-replace verification, and `BASELINE_DECLARED_PROBES` ratchets every plan declaring `credentials_required`. |
| Delete `scripts/followthroughs/inngest-tls-soak-10136.{sh,test.sh}` + registry cleanup | ask 2 | asked (soak closure retirement per CTO T2). |

### Split Assessment

- Subsystems touched: 5 — `apps/web-platform`, `scripts`, `knowledge-base`, `tests`, `plugins`
- Planned files: 29 (24 edited + 3 created + 2 deleted in PR 1) | Estimated changed lines: ~780 lines
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — **PR 1 (`Ref #13778`, this branch: infra/code/telemetry/rotation/rehearsal/runbook/follow-through probe)** → **Operator-authorized live `inngest-host-replace` + `op=resume` + web deploy** → **PR 2 (`Closes #13778`: live-verified `connections[5]` ledger promotion + `#8620` root-disk record + PA-13(g)(14) marker + probe retirement)**. (Split is mandated by Epic `#13780` No Standing Delegation + ADR-343 C1 anti-overclaim boundary; the 4 extra PR 1 files above 25 and the 2 extra roots `tests/` + `plugins/` are tightly coupled mandatory test/ratchet/comment updates — `session-proxy.test.ts`, `proxy-listener-status.test.ts`, `test-destroy-guard-counter-web-platform.sh` `T47c` comment, `preflight-discoverability-test.test.ts` `BASELINE_DECLARED_PROBES` ratchet — plus canonical `proxy-tls-rotation.md` that cannot land cleanly in a separate PR without breaking CI on PR 1.)

## Acceptance Criteria

### Functional Requirements (PR 1 — `Ref #13778`)

- [ ] **AC-1 (`cloud-init-inngest.yml` stunnel4 config):** `/etc/soleur/inngest-tls.conf` sets `sslVersionMin = TLSv1.3`, `curves = X25519MLKEM768:X25519:prime256v1`, `ciphersuites = TLS_AES_256_GCM_SHA384:TLS_CHACHA20_POLY1305_SHA256:TLS_AES_128_GCM_SHA256`, `options = NO_TICKET`, `options = CIPHER_SERVER_PREFERENCE`, and `renegotiation = no` inside `[inngest]`, removes global `TLSv1.2` and `ciphers = ...`, preserves `connect = 127.0.0.1:8288` and `no debug =`/`output =`, and makes zero edits to `apps/web-platform/infra/inngest-tls.tf` (`prevent_destroy = true` intact).
- [ ] **AC-2 (`tls-health` KEX telemetry & `user_data` budget):** `/usr/local/bin/soleur-inngest-tls` keeps `echo |` framing, preserves empty `served_sha256=` on `listener=0`, extracts `tls_proto` and `tls_kex` from its existing single `openssl s_client` call strictly between `-----END CERTIFICATE-----` and `Verify return code:`, emits `tls_proto=<val> tls_kex=<val>` on `tls-health` without tripping `inngest-boot-phone-home.sh`'s redactor, and `CI=1 bash apps/web-platform/infra/inngest-userdata-budget.sh --json` exits `0` with `headroom >= 400` (`>= 384 B` floor, `< 32768 B` cap).
- [ ] **AC-3 (Web-container wire KEX probe):** `apps/web-platform/infra/ci-deploy.sh` adds bounded, non-blocking `pqc_inngest_kex_probe` (`PQC_INNGEST_KEX_JS`) invoked once right after `core_dump_posture_probe || true`, pinning `NODE_EXTRA_CA_CERTS === "/etc/soleur/inngest-ca.pem"`, refusing `NODE_TLS_REJECT_UNAUTHORIZED=0` and empty CA, dialing `10.0.1.40:8443` with `rejectUnauthorized: true` + `minVersion: "TLSv1.3"` + 3000ms internal timeout, and logging closed-grammar `pqc_inngest_kex_probe target=10.0.1.40 port=8443 tls=<...> kex=<...> result=<ok|error>` (or `skipped=http_mode`/`skipped=exec_failed`).
- [ ] **AC-4 (Legacy `:8288` soak retirement & disposition):** `scripts/followthroughs/inngest-tls-soak-10136.{sh,test.sh}` and its 5 registry/allowlist entries are deleted; `:8288` nftables accept stays intact through `#13778` cutover with `#11708` + `#10539` preconditions and the emergency `:8288` `action=off` rollback command explicitly preserved in `inngest-server.md` and `ADR-294`.
- [ ] **AC-5 (`inngest-tls` 2-cert overlap & rehearsal):** `_inngest_link_validate_ca` in `ci-deploy.sh` validates 1–2 certificates individually (caps `16384`/`24000` B, NUL-byte reject, strict alternating `BEGIN`/`END CERTIFICATE`, each checked for parse, `-checkend 0`, positive `^[[:space:]]*CA:FALSE$`, no `CA:TRUE`/`Certificate Sign`/`keyCertSign`, exact IP-only SAN `IP Address:<expected-ip>`, distinct DER SHA-256 fingerprints when `n_cert == 2`, canonical `openssl x509` re-emission), `_inngest_link_install` refuses symlinked parent dir, `_inngest_link_selfgate` sets `--proto '=https' --proto-redir '=https'`, and `inngest-link-resolver.test.sh` passes a hermetic 3-step zero-downtime rotation rehearsal without touching `prevent_destroy`.
- [ ] **AC-6 (`proxy-tls` overlap, `prevent_destroy`, & rehearsal):** `proxy-tls.ts` supports optional `PROXY_TLS_CA_ACCEPT_ALSO` (single-cert `X509Certificate` + `!x.ca` + canonical `x.toString()`, primary-absent fail-closed, malformed-overlap fail-safe drop) across `session-proxy.ts`, `exec-forward-client.ts`, and `ci-deploy.sh` (`RELAY_PROBE_JS`, `PQC_PEER_KEX_JS` with identical single-cert `X509Certificate` check + `try/catch` + `NODE_TLS_REJECT_UNAUTHORIZED=0` refusal), `logProxyCertExpiryAtStartup()` checks both slots with `reportSilentFallback(null, ...)` (4 distinct static messages) and once-per-boot `log.warn(..., "proxy-tls: cert loaded")`; `proxy-tls.tf` adds `prevent_destroy = true`, explicit `is_ca_certificate = false`, removes `early_renewal_hours = 720`, and adds `ignore_changes = [ip_addresses, dns_names]` + IP+DNS+localhost roster `postcondition`; `proxy-tls.test.ts` passes a live-loopback TLS 1.3 3-step zero-downtime rotation rehearsal on port `0`.
- [ ] **AC-7 (Runbooks, ADRs, & PR 1 Ledger Hygiene):** `inngest-server.md` (3-PR `*_next` rotation with boot-fatal `soleur-inngest/prd` warning + PR 3a/3b `removed { destroy = false }` + preserved emergency `action=off`), `proxy-tls-rotation.md` (canonical 3-PR `PROXY_TLS_CA_ACCEPT_ALSO` swap + PR 1->PR 2 dual-host convergence gate + no-SSH triage section, linked from `proxy-tls.tf`), `origin-tls-mint.md` (including `MC_MIN_DAYS_ISSUED`, `CLOUDFLARE_ORIGIN_CA_ROOTS` `2029-08-15`, `CF_API_TOKEN_ORIGIN_CA` `2027-02-20`, `#12743` AOP, `mint-origin-ca-cert.test.sh` proof, no-SSH Better Stack `fingerprint256`/`notAfter` check before revoke), `ADR-294`, and `ADR-118` (superseding `#12167` SAN-replace) are updated; `scripts/encryption-posture-ledger.json` retargets `connections[27]` to `#12867` while keeping `connections[5]` at `classical-exception` and `disclosed_as: "not-publicly-claimed"`, with zero edits under `docs/legal/` or `plugins/soleur/docs/pages/legal/`.
- [ ] **AC-8 (Follow-through probe):** `scripts/followthroughs/inngest-stunnel-pqc-13778.sh` + `.test.sh` implement `#7797` xtrace refusal first, causal `t_new_boot` anchoring via outer `.dt` (zero SQL interpolation), `remote($BS_TABLE) UNION ALL s3Cluster(primary, $BS_TABLE_S3)` (`_row_type = 1`), anchored `ci-deploy` `.message` regex, `^[0-9a-f]{64}$` SHA-256 equality, `skipped=exec_failed` -> `exit 1`, and `LIMIT 2000` saturation -> `exit 3`, pass all unit/mutation/real-`betterstack-query.sh` checks, and are wired into `test-all.sh`, `suite-durations.tsv` + `suite-shard-legs.tsv` (via `regenerate-shard-manifest.py`), and `test-affected-paths.sh` (with `inngest-tls-soak-10136.sh` removed from `lint-betterstack-emitter-read.sh` and `BASELINE_DECLARED_PROBES` bumped `131` -> `132` in `preflight-discoverability-test.test.ts`).

### Non-Functional Requirements & Quality Gates (PR 1)

- [ ] **AC-9 (Offline Verification Battery):** All affected suites pass locally:
  - `bash apps/web-platform/infra/inngest-host.test.sh`
  - `CI=1 bash apps/web-platform/infra/inngest-userdata-budget.sh --json`
  - `bash apps/web-platform/infra/inngest-link-resolver.test.sh`
  - `bash apps/web-platform/infra/ci-deploy-pqc-probes.test.sh`
  - `bash apps/web-platform/infra/ci-deploy-test-07-relay-hostkey-footer.sh`
  - `bash scripts/followthroughs/inngest-stunnel-pqc-13778.test.sh`
  - `bash scripts/vector-terminator-filter.test.sh`
  - `bash scripts/lint-betterstack-emitter-read.sh && bash scripts/lint-betterstack-emitter-read.test.sh`
  - `bash plugins/soleur/test/mint-origin-ca-cert.test.sh`
  - `bash plugins/soleur/test/scripts-shard-manifest.test.sh`
  - `bash scripts/test-affected-kb-consumers.test.sh`
  - `bash apps/web-platform/infra/web-hosts-generic.test.sh`
  - `bash apps/web-platform/infra/inngest-nic-wait.test.sh && bash apps/web-platform/infra/inngest-boot-emitter.test.sh && bash apps/web-platform/infra/inngest-provision-rehearsal.test.sh && bash apps/web-platform/infra/doppler-no-fallback.test.sh`
  - `bash tests/scripts/test-destroy-guard-counter-web-platform.sh`
  - `python3 scripts/lint-encryption-posture.py && bash scripts/lint-encryption-posture.test.sh`
  - `python3 scripts/lint-shell-trace-credential-refusal.py --changed --base origin/main`
  - `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main`
  - `bash scripts/guard-vacuity-floor.test.sh`
  - `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts plugins/soleur/test/terraform-target-parity.test.ts plugins/soleur/test/preflight-discoverability-test.test.ts`
  - `cd apps/web-platform && ./node_modules/.bin/vitest run test/proxy-tls.test.ts test/session-proxy.test.ts test/proxy-listener-status.test.ts test/server/inngest/exec-forward-transport.test.ts && ./node_modules/.bin/tsc --noEmit && ./node_modules/.bin/eslint server/proxy-tls.ts server/session-proxy.ts server/inngest/exec-forward-client.ts test/proxy-tls.test.ts test/session-proxy.test.ts test/proxy-listener-status.test.ts`
  - `bash plugins/soleur/test/c4-count-parity.test.sh`
  - `bash scripts/lint-orphan-test-suites.sh`
- [ ] **AC-10 (PR 1 Legal / Non-Disclosure Freeze):** `git diff --quiet origin/main...HEAD -- docs/legal/ plugins/soleur/docs/pages/legal/` exits `0`; `soleur:review` (including `user-impact-reviewer` and `security-sentinel`) passes with zero blocking findings.

### Post-Merge Live Verification & PR 2 Closure Criteria (`Closes #13778`)

- [ ] **AC-11 (Live Replace & Continuity — Operator-Authorized):** After confirming zero in-flight `web-platform-release.yml` deploys, zero active in-flight user workflows, `plan_only=true` rehearsal green with zero destroy/replace on `hcloud_volume.inngest_redis_luks`, and verbatim operator go, `inngest-host-replace` + `cutover-inngest.yml -f op=resume` (`flushed-resume-no-reflush -> noop-done`) succeed; `web-1` Ubuntu 24.04 `soleur-inngest-consumer-prd` heartbeat and `ci-deploy.sh` self-gate recover and stay green post-resume; `scripts/followthroughs/inngest-stunnel-pqc-13778.sh` exits `0` (`PASS`), confirming both `soleur-inngest` `tls-health` (`tls_proto=TLSv1.3 tls_kex=X25519MLKEM768` on new `boot_id != e253aab4`) and post-`t_new_boot` `soleur-web-platform`/`soleur-web-2` `pqc_inngest_kex_probe` (`tls=TLSv1.3 kex=X25519MLKEM768 result=ok`) — noting TLS 1.2 refusal is enforced by `[inngest]` `sslVersionMin = TLSv1.3` (Guard 1 parsed INI + `unit=active`, since periodic `-tls1_2` probing was cut per CTO T3).
- [ ] **AC-12 (PR 2 Ledger Promotion & Closure):** PR 2 promotes `connections[5]` in `scripts/encryption-posture-ledger.json` to `min_tls_version: "1.3"`, `pqc_kex: "hybrid-mlkem"`, removes `pqc_exception`, records cited live evidence + classical fallback residual in `does_not_defend` (`disclosed_as: "not-publicly-claimed"`), discharges `#8620` `inngest.baked_credentials_on_host` (without extending `2027-03-13`), appends dated PA-13 §(g)(14) marker to `article-30-register.md`, retires `inngest-stunnel-pqc-13778.{sh,test.sh}` plus its 4 registry entries (`test-all.sh`, `suite-durations.tsv`, `suite-shard-legs.tsv`, `test-affected-paths.sh`; `BASELINE_DECLARED_PROBES` stays `132`), and closes `#13778`.

## Domain Review

**Domains relevant:** Engineering (CTO), Legal (CLO), Product (CPO), Operations (COO)

### Engineering (CTO)

**Status:** reviewed (Binding Technical Rulings T1–T7 recorded in `knowledge-base/project/specs/feat-one-shot-13778-inngest-stunnel-pqc/decision-challenges.md`)
**Assessment:** Ruled on all 7 technical forks (T1 `[inngest]` TLS 1.3 + `X25519MLKEM768:X25519:prime256v1` with parsed INI assertions; T2 Option C retire soak probe now, retain `:8288` accept until `#11708`+`#10539`; T3 single `s_client` pre-Verify parse + blank-line budget reclamation `>= 400 B` headroom, skip periodic `-tls1_2` probe; T4 keep `#10545`/`#11081`/`#14882` out of scope; T5 Option A real 2-cert `ci-deploy.sh` overlap + `PROXY_TLS_CA_ACCEPT_ALSO` across all 4 consumers + `proxy-tls.tf` `prevent_destroy`/postcondition + hermetic rehearsals + `origin-tls-mint.md` readiness; T6 Two-PR split + post-swap `pqc_inngest_kex_probe` dual-endpoint proof; T7 retarget `connections[27]` to `#12867` in PR 1).

### Legal (CLO)

**Status:** reviewed (`PROCEED WITH CONDITIONS`, C-CLO-1 through C-CLO-7)
**Assessment:** Net GDPR Art. 32(1)(a)/(b) strengthening on existing EU-hosted Hetzner private network with zero new processing activities, sub-processors, or Chapter V transfers. Conditions enforced in plan: C-CLO-1 zero `docs/legal/*` edits and `disclosed_as: "not-publicly-claimed"`; C-CLO-2 two-PR split keeping `connections[5]` at `classical-exception` until live wire proof + honest `does_not_defend` residuals; C-CLO-3 `#8620`/`#14388` `inngest.baked_credentials_on_host` update in PR 2 without extending `2027-03-13`; C-CLO-4 retarget sibling `connections[27]` off `#13778`; C-CLO-5 append-only PA-13 §(g)(14) update in PR 2; C-CLO-6 closed-enum non-PII `tls-health` tokens only (phone-home bypasses Vector PII scrub); C-CLO-7 <=2 non-CA leaf certs with synthesized rehearsal keys only.

### Operations (COO)

**Status:** reviewed
**Assessment:** `$0.00/mo` incremental recurring spend (transient replace ~$0.03 partial Hetzner hour). Hard billing guardrail enforced: zero new Better Stack uptime monitors or heartbeats (respects 10/10 uptime and 18–19/20 heartbeat caps). Requires attended back-to-back `inngest-host-replace` + `cutover-inngest.yml -f op=resume` window with live `hel1` `cpx22` stock check, `#8620` post-replace records duty in PR 2, and documenting `CF_API_TOKEN_ORIGIN_CA` `2027-02-20` expiry in `origin-tls-mint.md`.

### Product/UX Gate

**Tier:** none (zero user-facing UI/page/component surface; `.pen` wireframe gate not triggered)
**Decision:** reviewed — **CPO Sign-Off (`single-user incident` threshold): `APPROVED WITH CONDITIONS` (CPO-1 through CPO-5)**
**Agents invoked:** `soleur:product:cpo`, `soleur:product:spec-flow-analyzer`
**Skipped specialists:** none (`soleur:product:design:ux-design-lead` N/A — no UI surface)
**Pencil available:** N/A (no UI surface)

#### Findings

- **CPO-1:** Bounded low-traffic replace window with operator on standby to approve `inngest-cutover` `op=resume`; preserve sole-copy LUKS volume + no-reflush invariant.
- **CPO-2:** Prove `web-1` Ubuntu 24.04 classical TLS 1.3 continuity (`inngest-consumer-probe` + `ci-deploy.sh` self-gate) and document `:8288` retention/recovery posture.
- **CPO-3:** Require live proof that Node 24 app containers negotiate `X25519MLKEM768` (`pqc_inngest_kex_probe`) before promoting ledger to `hybrid-mlkem`, recording `web-1` host-curl classical fallback honestly.
- **CPO-4:** Rehearse zero-downtime cert rotation against real pinning/validation and `prevent_destroy` constraints.
- **CPO-5:** Maintain `disclosed_as: "not-publicly-claimed"`, zero public claims, zero UI changes, strict Wave 3.2 scope.

### GDPR Gate (Plan Phase 2.7 — Advisory, Triggered by `brand_survival_threshold: single-user incident`)

**This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**

- **Canonical regulated-data path regex check:** 0 planned files match `^(apps/web-platform/supabase/migrations/|apps/web-platform/lib/auth/|apps/web-platform/server/.*auth.*\.(ts|tsx|js)|apps/web-platform/app/api/.*\.(ts|tsx)$|.*\.sql$)`.
- **5 mandatory v1 checks (`GDPR-Art-6`, `GDPR-Art-5e`, `GDPR-Art-17`, `GDPR-Art-17-caller`, `GDPR-Chapter-V`, `GDPR-Art-9`):** Zero Critical (Art. 9) findings; zero new PII columns, tables, FKs, or non-EEA vendors.
- **Data-in-transit / Art. 32 check (`T-01`..`T-06`):** Net security strengthening (TLS 1.3 + `X25519MLKEM768` hybrid KEX on EU private-network scheduler link + zero-downtime cert rotation without plaintext `:8288` fallback). Advisory safeguard verified: `tls-health` new tokens (`tls_proto`, `tls_kex`) are closed-enum non-PII metadata (no payloads/headers/PEMs on the direct Better Stack phone-home channel), and `docs/legal/**` remains untouched pending Wave 4 `#13779`.

## Post-Merge Operator Sequence (Phase 6 — carried to PR 2)

No pre-merge holds apply to PR 1 (zero live cloud/host mutations on merge; only in-place `proxy-tls.tf` `720 -> 0` + `apply-deploy-pipeline-fix.yml`). The three live acts below can only run AFTER PR 1 merges to `main` (per `operator-holds.md` §1, post-merge dispatches are carried to PR 2 rather than recorded as pre-merge holds on PR 1) and require explicit verbatim per-command operator authorization (No Standing Delegation on Epic `#13780`):

1. Live `inngest-host-replace` dispatch (`gh workflow run apply-web-platform-infra.yml --ref main -f apply_target=inngest-host-replace -f confirm=REPLACE-INNGEST-HOST -f expected_inngest_server_id=<live_id> -f reason="Wave 3.2 #13778: enable stunnel4 TLS 1.3 X25519MLKEM768 and KEX telemetry"`) after `plan_only=true` rehearsal succeeds (`confirm=` non-delegable).
2. Live `cutover-inngest.yml -f op=resume` dispatch + human approval in `inngest-cutover` environment immediately after new `soleur-inngest` passes G3/G4 `bootstrap-done` (CPO-1).
3. Post-resume web-platform release deploy (`gh workflow run web-platform-release.yml --ref main -f bump_type=patch`, or ride the next operator-authorized release) once `op=resume` completes so both `soleur-web-platform` and `soleur-web-2` emit post-`t_new_boot` `pqc_inngest_kex_probe` rows. (Zero production PQC benefit is live until these post-merge acts complete.)

## Test Scenarios

### Acceptance Tests (RED Phase Targets)

- **T-S1 (`unit`, `inngest-host.test.sh`):** Given rendered `/etc/soleur/inngest-tls.conf`, when parsed by INI section, then `[inngest]` contains `sslVersionMin = TLSv1.3`, `curves = X25519MLKEM768:X25519:prime256v1`, `ciphersuites = TLS_AES_256_GCM_SHA384:TLS_CHACHA20_POLY1305_SHA256:TLS_AES_128_GCM_SHA256`, `options = NO_TICKET`, `renegotiation = no`, and `__global__` contains none of those directives and zero `TLSv1.2` / `ciphers =` lines.
- **T-S2 (`unit`, `inngest-host.test.sh`):** Given sandboxed `/usr/local/bin/soleur-inngest-tls` with a stub `openssl s_client` emitting `Protocol  : TLSv1.3` and `Negotiated TLS1.3 group: X25519MLKEM768` before `Verify return code: 0 (ok)`, when health mode runs and passes through `inngest-boot-phone-home.sh`'s `sed -E` redactor, then `tls-health` carries `tls_proto=TLSv1.3 tls_kex=X25519MLKEM768` intact.
- **T-S3 (`integration`, `ci-deploy-pqc-probes.test.sh`):** Given a local Node `tls.createServer` listening with `minVersion: "TLSv1.3"` and an ephemeral ECDSA P-256 cert, when `PQC_INNGEST_KEX_JS` runs with `NODE_EXTRA_CA_CERTS` set to that cert, then stdout prints `TLSv1.3 X25519MLKEM768 ok` (on OpenSSL 3.5+ Node) and fails (`none none error`) against a TLS 1.2-only server or untrusted cert.
- **T-S4 (`integration`, `inngest-link-resolver.test.sh`):** Given synthesized ephemeral `OLD` (ECDSA P-256) and `NEXT` (ECDSA P-384) non-CA leaf certs, when running the 3-step rotation rehearsal (`{OLD, NEXT}` bundle against `OLD` server -> `{OLD, NEXT}` against `NEXT` server -> `{NEXT}` single cert against `NEXT` server), then `_inngest_link_validate_ca`, `curl --cacert`, and Node `NODE_EXTRA_CA_CERTS` all pass every step with zero errors while `inngest-tls.tf` retains `prevent_destroy = true`.
- **T-S5 (`integration`, `proxy-tls.test.ts`):** Given synthesized ephemeral `OLD` (ECDSA P-256) and `NEXT` (ECDSA P-384) certs and real loopback `https.createServer` instances, when running Step 1 (`PROXY_TLS_CERT=OLD`, `PROXY_TLS_CA_ACCEPT_ALSO=NEXT`), Step 2 mixed rolling peers (`web-1` serving `NEXT` with `ACCEPT_ALSO=OLD`, `web-2` serving `OLD` with `ACCEPT_ALSO=NEXT`), and Step 3 (`PROXY_TLS_CERT=NEXT`, `ACCEPT_ALSO` unset), then every TLS 1.3 peer connection succeeds in both directions.
- **T-S6 (`unit`, `inngest-stunnel-pqc-13778.test.sh`):** Given synthetic Better Stack ClickHouse JSONEachRow fixtures (including at least one invocation of the real `scripts/betterstack-query.sh` with shimmed `curl`), when both `soleur-inngest` `tls-health` and `web-1` + `web-2` `pqc_inngest_kex_probe` show `TLSv1.3` + `X25519MLKEM768`, then script exits `0` (`PASS`); when any host shows `X25519` or `result=error`, exits `1` (`FAIL`); when rows are absent or pre-replace or from a spoofed emitter, exits `2` (`NOT YET`).

### Regression & Edge Cases

- **T-R1 (`unit`, `inngest-host.test.sh`):** Post-`Verify return code:` spoofing — stub `openssl s_client` emits `Peer Temp Key: X25519, 253 bits`, then `Verify return code: 0 (ok)`, then spoofed `Negotiated TLS1.3 group: X25519MLKEM768` in app data; parser MUST emit `tls_kex=X25519` (never the spoofed line).
- **T-R2 (`unit`, `inngest-host.test.sh`):** Timeout/empty `openssl s_client` output emits `tls_proto=unknown tls_kex=unknown` (never blank tokens that shift field parsers).
- **T-R3 (`unit`, `inngest-link-resolver.test.sh`):** 2-cert bundle where cert #2 is `CA:TRUE` -> `_IL_WHY=ca`; cert #2 expired -> `_IL_WHY=expired`; 3-cert bundle -> `_IL_WHY=count`; oversize `>16384 B` decoded -> `_IL_WHY=size`.
- **T-R4 (`unit`, `proxy-tls.test.ts`):** `PROXY_TLS_CA_ACCEPT_ALSO` expired -> `logProxyCertExpiryAtStartup()` invokes `reportSilentFallback`; `PROXY_TLS_CA_ACCEPT_ALSO` equals `PROXY_TLS_CERT` -> emits `warnSilentFallback` (`accept-also-equals-primary`); `PROXY_TLS_CA_ACCEPT_ALSO` valid distinct -> emits `warnSilentFallback` (`accept-also-active`); `ci-deploy-pqc-probes.test.sh` confirms `RELAY_PROBE_JS` and `PQC_PEER_KEX_JS` accept a peer presenting `PROXY_TLS_CA_ACCEPT_ALSO`.
- **T-R5 (`unit`, `cloud-init-user-data-size.test.ts` & `inngest-userdata-budget.sh`):** Rendered `cloud-init-inngest.yml` stays `<= 32368 B` (`headroom >= 400 B`, well above `384 B` floor and `32768 B` cap).

## Alternative Approaches Considered

| Alternative | Why Rejected |
|---|---|
| `curves = X25519MLKEM768` only (no classical fallback) | Immediately breaks `web-1` Ubuntu 24.04 OpenSSL 3.0 host-side `curl` in `inngest-consumer-probe.sh` (pages Better Stack in 4 min) and `ci-deploy.sh` self-gate (blocks all production deploys) until `web-1` leaves Ubuntu 24.04 (`#12867`/`#6964`) (CTO T1, CPO-2). |
| Drop `:8288` in `inngest-nftables.sh` inside `#13778` PR 1 | Removes the sole zero-replace emergency rollback (`inngest-link-flip.yml action=off`) during the TLS 1.3 + ML-KEM replace, breaks fresh `web-2` first boot (`#11708`), and still leaves `inngest start` bound to `0.0.0.0:8288` (`#10539`) (CTO T2). |
| Rely on `soleur-inngest` `tls-health` self-probe alone for AC1 | Only tests `soleur-inngest` OpenSSL against itself, not the actual `web-1`/`web-2` Node 24 container -> `10.0.1.40:8443` wire hop (CTO T6, CPO-3). |
| Runbook-only cert rotation without wiring 2-cert overlap in `ci-deploy.sh` / `proxy-tls.ts` | Leaves documented zero-downtime rotation procedures structurally unexecutable in production because `ci-deploy.sh` rejects `n_cert == 2` and `proxy-tls.ts` accepts only 1 CA (CTO T5, CPO-4). |
| Fold `#10545` + `#11081` + `#14882` into `#13778` | Risks breaching the 384 B `user_data` headroom floor (4 B current margin) and widens the fail-closed `ExecStartPre` boot surface during the TLS 1.3 ML-KEM cutover (CTO T4). |

## Dependencies & Risks

- **Dependencies:** `#13769` (CLOSED), `#13777` (CLOSED), `#10136` / `#11215` (CLOSED). Post-merge live verification depends on operator authorization for `inngest-host-replace` + `cutover-inngest.yml -f op=resume` (Epic `#13780` No Standing Delegation).
- **Risks & Mitigations:**
  1. *`stunnel4` directive rejection on Ubuntu 26.04:* Mitigated by placing TLS 1.3 directives inside `[inngest]` (proven in `webhook-tls.conf.tmpl`), parsed INI tests in `inngest-host.test.sh`, and retaining `inngest-link-flip.yml action=off` as zero-replace emergency rollback.
  2. *`user_data` 384 B floor breach:* Mitigated by single-`s_client` reuse, skipping periodic `-tls1_2` probe, collapsing ~104 redundant blank lines in `cloud-init-inngest.yml` script blocks, and verifying `inngest-userdata-budget.sh --json` (`>= 400 B` headroom) after every edit.
  3. *Hetzner `hel1` `cpx22` stock shortage during `-replace`:* Mitigated by mandatory `plan_only=true` `stock_preflight_gate` immediately before live replace and `apply_target=inngest-host` birth recovery path on preserved `prevent_destroy` LUKS volume.
  4. *`proxy-tls.tf` `prevent_destroy` + `early_renewal_hours` deadlock:* Mitigated by removing `early_renewal_hours = 720` in the same commit as adding `prevent_destroy = true`, plus `ignore_changes = [ip_addresses, dns_names]` and roster `postcondition` (matching `webhook-tls.tf:93-108`).
  5. *`CF_API_TOKEN_ORIGIN_CA` expiry (`2027-02-20`) & `CLOUDFLARE_ORIGIN_CA_ROOTS` expiry (`2029-08-15`):* Documented explicitly in `origin-tls-mint.md` as renewal triggers so rotation tooling never silently breaks.
  6. *`vector.toml` `inngest_terminator_filter` `LOG5` wording drift on Ubuntu 26.04 `stunnel4` 5.76+:* Verified via a read-only post-replace Better Stack `_SYSTEMD_UNIT == "soleur-inngest-tls.service"` check in Phase 5 before closing.

### Precedent-Diff Gate (§4.4)

| Surface | Repo Precedent | Deliberate Divergence & Rationale |
|---|---|---|
| `/etc/soleur/inngest-tls.conf` | `apps/web-platform/infra/webhook-tls.conf.tmpl:1-23` | Keeps `syslog = no` (Vector Source 1 `inngest_terminator_filter`, `vector-terminator-filter.test.sh:150-160`), adds `[inngest]` `curves = X25519MLKEM768:X25519:prime256v1` + `options = CIPHER_SERVER_PREFERENCE` (Ubuntu 26.04 / OpenSSL 3.5+ with `web-1` Ubuntu 24.04 fallback), omits `TIMEOUT*` overrides to protect `user_data` budget. |
| `apps/web-platform/infra/proxy-tls.tf` | `apps/web-platform/infra/webhook-tls.tf:59-108` | Matches `prevent_destroy = true`, `is_ca_certificate = false`, and no `early_renewal_hours`; widens `ignore_changes` + `postcondition` to cover both `ip_addresses` and `dns_names` (`keys(var.web_hosts)` + `"localhost"`) while keeping `count = var.host_proxy_tls_enabled ? 1 : 0` and exact `:48-49` lines pinned by `web-hosts-generic.test.sh:359`. |
| `PROXY_TLS_CA_ACCEPT_ALSO` (`proxy-tls.ts`) | `PROXY_HELLO_HMAC_KEY_ACCEPT_ALSO` (`apps/web-platform/server/proxy-tls.ts:172-215`) | Uncached public-cert read (NOT deleted from `process.env`, since `ci-deploy.sh` probes read container env and `vi.stubEnv` tests swap certs), returns fresh mutable `string[] \| null` with single-cert `X509Certificate` + `!x.ca` + canonical `x.toString()`, keeps once-latch `reportSilentFallback`/`warnSilentFallback` + `__resetProxyTlsClientCaWarnForTests()`, and emits `log.warn` cert-loaded line surviving `app_container_warn_filter`. |
| `pqc_inngest_kex_probe` (`ci-deploy.sh`) | `pqc_peer_kex_probe` (`apps/web-platform/infra/ci-deploy.sh:758-842`) | Dials singleton `10.0.1.40:8443` pinned to `/etc/soleur/inngest-ca.pem` (independent of `SOLEUR_HOST_ROSTER`), invoked once right after `core_dump_posture_probe \|\| true` (`ci-deploy.sh:7008-7010`) instead of twice across `fan_out_to_peers` branches, uses `target=` instead of `peer=`. |
| `inngest-stunnel-pqc-13778.sh` | `scripts/followthroughs/inngest-tls-soak-10136.sh` & `scripts/betterstack-query.sh:490-511` | Uses Mode 1 SQL with explicit `remote($BS_TABLE) UNION ALL s3Cluster(primary, $BS_TABLE_S3)` (`_row_type = 1`) and causal AP-027 `t_new_boot` anchor derived from outer `.dt` (zero `GH_TOKEN`, zero SQL interpolation); auto-classifies `OK-EMITTER` via `SYSLOG_IDENTIFIER='ci-deploy'` (`lint-betterstack-emitter-read.sh:222-227`) while retaining `# CHECK-ISO-*` self-mutation tests for Query 1. |

## References

- Issue `#13778`, Parent Epic `#13780`
- Related issues: `#13769` (CLOSED), `#13777` (CLOSED), `#10136` (CLOSED), `#11215` (CLOSED), `#12743`, `#10539`, `#11708`, `#10545`, `#11081`, `#14882`, `#12867`, `#6964`, `#8620`, `#14388`, `#13779`
- ADRs: `ADR-100`, `ADR-118`, `ADR-140`, `ADR-294`, `ADR-321`, `ADR-343`, `ADR-346`
- Decisions record: `knowledge-base/project/specs/feat-one-shot-13778-inngest-stunnel-pqc/decision-challenges.md`
