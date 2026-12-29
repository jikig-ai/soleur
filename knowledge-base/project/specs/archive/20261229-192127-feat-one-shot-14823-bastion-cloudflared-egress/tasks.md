---
branch: feat-one-shot-14823-bastion-cloudflared-egress
issue: 14823
lane: cross-domain
plan: knowledge-base/project/plans/2026-12-29-infra-bastion-cloudflared-egress-2026-12-2-plan.md
date: 2026-12-29
---

# Tasks — #14823 (`soleur-bastion` `api.cftunnel.com:443` egress + `cloudflared 2026.12.2`)

## Phase 1 — Bastion Conditional `api.cftunnel.com:443` Egress, Lint, Unit & Rehearsal Coverage

- [x] **1.1 (RED-first tests in `apps/web-platform/infra/bastion.test.sh`):** Add failing expectations covering:
  - [x] **1.1.1** Extended `off_ok` non-egress-script YAML scan forbidding `CF_BOOTSTRAP_HOST|soleur_egress_cf_bootstrap|api\.cftunnel\.com` outside `/usr/local/sbin/bastion-egress.sh` on connector-OFF renders, plus Guard 2 leak mutants.
  - [x] **1.1.2** Row 7 connector-OFF `full.nft` filtering out `soleur_egress_cf_bootstrap` AND connector-ON full-batch `nft -c` (empty baseline + populated `soleur_egress_cf_bootstrap` + syntax mutant) + connector-OFF tampered-env `nft -c` fail-closed test.
  - [x] **1.1.3** 3-line `STREAM`/`DGRAM`/`RAW` multi-IP `getent ahostsv4` stub (`EG_ODD_HOST` loop + `api.cftunnel.com` arm), connector-OFF no-query assertion, connector-ON deduped sorted element set, config syntax/injection/multiplicity rejections (wrong host, empty, duplicate, leading/trailing space, quotes, `export`, trailing `# comment`), optional `SKIP-CF:` + `bad_answer` all-or-nothing cases (NXDOMAIN, instant `exit 124` timeout, private/loopback/link-local/RFC6598/multicast/reserved/leading-zero/`>255`, valid-first-then-poisoned `198.51.100.8 10.0.1.20`), and must-PASS boundary controls (`104.18.0.109`, `100.63.255.255`, `100.128.0.1`, `223.255.255.255`).
  - [x] **1.1.4** Lint mutants in `CN_RED` (`$TPL`) and `egress_row ... sh` / `EG_RED_N` (`$EGRESS_SH`) for wrong UID, cross-UID `@soleur_egress_cf_bootstrap` second rule, wrong port/destination/consumer, above `169.254.169.254 drop`, 0/2 `add set`, static `add element` / inline `elements =`, smuggled `BATCH+="add|insert|replace rule ..."` and `BATCH+="add element ... soleur_egress_allow ..."`, must-PASS `# add rule` comment, and updated H1 / `MIN_CASES`.
- [x] **1.2 (`apps/web-platform/infra/bastion-cloud-init.yml`):**
  - [x] **1.2.1** Append `add set inet soleur_bastion soleur_egress_cf_bootstrap { type ipv4_addr; }` and `add rule inet soleur_bastion output meta skuid cloudflared ip daddr @soleur_egress_cf_bootstrap tcp dport 443 accept comment "soleur-egress: soleur-cloudflared.service"` at the bottom of `%{ if bastion_tunnel_connector ~}` in `/etc/soleur/bastion-nftables.conf` (after `bastion_connector_origin_elems`, preserving `G1_NFT` and `i > md_drop`).
  - [x] **1.2.2** Add column-0 `%{ if bastion_tunnel_connector ~}` block with `CF_BOOTSTRAP_HOST=api.cftunnel.com` in `/etc/soleur/bastion-egress.env`.
  - [x] **1.2.3** Surface the last `^\[bastion-egress\] SKIP-CF:` line (capped, fail-open) in `tunnel_connector_start` failure detail (`:764`).
  - [x] **1.2.4** Bump `/usr/local/sbin/bastion-connector.sh install` call to `2026.12.2` and `a260a36f2ca67f64f71c8cdfda0e1c7a5c8bc32c6da0bb186f4a3e4481a11ac9`.
- [x] **1.3 (`apps/web-platform/infra/bastion-egress.sh`):**
  - [x] **1.3.1** Factor single `resolve_v4()` helper (keeping exact single `| sort -u || true` occurrence for `eg13_mut`).
  - [x] **1.3.2** Harden `bad_answer()` with strict canonical `0..255` non-leading-zero IPv4 regex and exact RFC 6598 + `224–255` ranges (preserving `egress 21`'s 6-space `10.*|127.*|169.254.*` anchor) and use `IFS= read -r ip` in `public_answers()`.
  - [x] **1.3.3** Add comment-stripped whole-line `CF_BOOTSTRAP_HOST=api.cftunnel.com` parser (handling `grep` exit 2, 0=disabled, >1=`die`, exact whole-line match else `die`), optional all-or-nothing lookup logging `[bastion-egress] SKIP-CF: api.cftunnel.com`, real-newline `BATCH+="add element inet soleur_bastion soleur_egress_cf_bootstrap { ${cf_ips} }"` (embedded newline, not `\n`), backward-compatible `OK:` suffix, and concise zero-`CONN_ART` clause on line 25.
- [x] **1.4 (`apps/web-platform/infra/lib/bastion-lint.py`):**
  - [x] **1.4.1** Separate `base_stmts` vs `script_stmts` (bootstrap set/rule accepted ONLY in `base_stmts`).
  - [x] **1.4.2** Dispatch bootstrap rule validation on `"@soleur_egress_cf_bootstrap" in match or CF_USER in sk_names(match, "skuid")`, pinning exact rule shape, consumer comment, `i > md_drop`, and count `== 1` iff `CF_UNIT in files` (`0` when absent).
  - [x] **1.4.3** Whitelist `bastion-nftables.conf` statement prefixes (`flush ruleset`, `add (table|chain|set|rule) inet soleur_bastion`), ban `add|create element` and inline `elements =`, and pin exact `add set` declaration.
  - [x] **1.4.4** Scan comment-stripped `bastion-egress.sh` to ban `insert|create|replace|delete|flush` and `elements =`, assert exact top-level `add (rule|chain|table|set)` parity, pin exact `BATCH+=` forms (`soleur_egress_logs`, `soleur_egress_cf_bootstrap`), allow only canonical `nft (-c )?-f -` pipes, and enforce strict `bastion-egress.env` ON/OFF parity.
- [x] **1.5 (`apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh`):**
  - [x] **1.5.1** Add connector-OFF absence assertions for `soleur_egress_cf_bootstrap` and `CF_BOOTSTRAP_HOST` inside `assert_B1` (not `healthy_rk`).
  - [x] **1.5.2** Add `,permitted;DNS:api.cftunnel.com` to CA `nameConstraints` (`:482`), mint `$WORK/pki-cf/{srv.crt,srv.key}`, start `$WORK/stub.py` on `$PFX.24` (`--add-host "api.cftunnel.com:$PFX.24"`, `$RD/cf` mkdir/chmod, `"$C-cf"` + `"$C-logs"` in `docker rm -f` at `gather()` and `run_wave()`).
  - [x] **1.5.3** Add C1 neighbour liveness checks on `$PFX.24:80` and `:443`, capture `c1setboot` before `bastion-egress-refresh.service` and `c1setrefresh` + 4-row `c1rules` after refresh, hoist `probe()`, add live `setpriv`+`curl` OPEN (`cloudflared` -> `https://api.cftunnel.com/` + `$PFX.24` hit) and CLOSED (`cloudflared` -> `:80` / `$INGEST/brh-probe/cf-ingest`; `root`/`_apt`/`nobody` -> `https://api.cftunnel.com/`) probes, and update `ROW_CASES[B1]`, `ROW_CASES[C1]`, and `MIN_CASES`.
- [x] **1.6** Verify `bash apps/web-platform/infra/bastion.test.sh` (~77 s), `bash apps/web-platform/infra/bastion-connector.test.sh`, `bash apps/web-platform/infra/templatefile-bare-dollar-guard.test.sh`, and `git diff --quiet origin/main...HEAD -- apps/web-platform/infra/bastion.tf`.

## Phase 2 — Repository-Wide `cloudflared` Pin Upgrade (`2026.12.0` -> `2026.12.2`)

- [x] **2.1 (`apps/web-platform/infra/cloudflared.provenance.md`):** Bump `| Pinned version | **2026.12.2** |`, `| Upstream release date | 2026-12-17T17:26:42Z |`, `| Capture date (UTC) | **2026-12-29** |`, `Release tag: **2026.12.2**`, Go `1.27.5 >= 1.24`, both SHA-256 checksums, and URLs; rotate `## Previous known-good pin` to `2026.12.0` (superseded `2026-12-29`); remove `## Holdback: 2026.12.2+ (TUN-11732)`; re-stamp `## Version-scoped claim register`.
- [x] **2.2 (`apps/web-platform/infra/cloud-init.yml`):** Bump `CLOUDFLARED_VERSION="2026.12.2"` and `CLOUDFLARED_SHA256="a260a36f2ca67f64f71c8cdfda0e1c7a5c8bc32c6da0bb186f4a3e4481a11ac9"`.
- [x] **2.3 (Composite actions):** Update `.github/actions/cf-tunnel-ssh-bridge/action.yml` and `.github/actions/cf-tunnel-registry-bridge/action.yml` (`e.g. 2026.12.2` + `2026.12.2 (Go 1.27.5)`).
- [x] **2.4 (12 GitHub workflows):** Bump `2026.12.2` + `758796d8fdea3c095a6899865e50a7a80b99d12d63a6e0e881ac14dcb1da51c2` across `apply-deploy-pipeline-fix.yml`, `apply-web-platform-infra.yml` (both sites, `+0 B`), `build-inngest-bootstrap-image.yml`, `build-inngest-config-bundle.yml`, `git-data-cutover.yml`, `iron-proxy-image-mirror.yml`, `jump-dial-probe.yml`, `registry-zot-inventory.yml`, `reusable-release.yml`, `workspaces-luks-cutover.yml`, `workspaces-luks-verify.yml`, and `scheduled-inngest-health.yml`.
- [x] **2.5 (`apps/web-platform/test/infra/iron-proxy-image-pin.test.ts`):** Update `"cloudflared-version": "2026.12.2"` and `"cloudflared-sha256": "758796d8fdea3c095a6899865e50a7a80b99d12d63a6e0e881ac14dcb1da51c2"`.

## Phase 3 — Architecture Records, Encryption Posture Ledger & Tracked Follow-Up Issues

- [x] **3.1 (`ADR-327`):** Append `2026-12-29` addendum to `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md` (Option A-baseline-rule, `SKIP-CF:` outside `ALLOW='...'`, refresh emptying window, measured post-edit connector-OFF/ON `BUDGET` byte counts, SNI residual, rejected options, T4 replace cross-reference).
- [x] **3.2 (C4 model):** Update `knowledge-base/engineering/architecture/diagrams/model.c4` at both `:562-565` (`bastion` container) and `:1336` (`bastion -> tunnel` edge), then regenerate `knowledge-base/engineering/architecture/diagrams/model.likec4.json` via `bash scripts/regenerate-c4-model.sh`.
- [x] **3.3 (`scripts/encryption-posture-ledger.json`):** Update both `web-2` and `bastion` tunnel connector rows truthfully (committed `2026.12.2` `X25519MLKEM768`-only + `apps/web-platform/infra/bastion-egress.sh` / `soleur_egress_cf_bootstrap` vs live `2026.10.4` hosts until post-merge replace; SNI residual citing `ADR-327` in `does_not_defend`; zero `.md` paths in `enforced_at`; keep `pqc_evidence` intact).
- [x] **3.4 (Follow-up issues):** File two GitHub issues with verified labels (`domain/engineering`, `priority/p2-medium`, `type/chore`; plus `action-required` on T4):
  - [x] **3.4.1** T3 follow-up: `#14931` (`chore(bastion): rehearse and harden soleur-cloudflared.service systemd sandbox directives`)
  - [x] **3.4.2** T4 follow-up: `#14932` (`chore(infra): ordered live replace of soleur-bastion then web-2 onto cloudflared 2026.12.2`)

## Phase 4 — Final Verification

- [x] **4.1** Run pin, PQC, and budget gates:
  - `bash scripts/cloudflared-compliance-probe.sh` (assert `PINS_OK`)
  - `bash apps/web-platform/infra/cloudflared-pin-staleness.test.sh`
  - `bash plugins/soleur/test/cloudflare-pqc-guard.test.sh`
  - `cd apps/web-platform && ./node_modules/.bin/vitest run test/infra/iron-proxy-image-pin.test.ts`
  - `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts plugins/soleur/test/workflow-file-size.test.ts plugins/soleur/test/terraform-target-parity.test.ts`
- [x] **4.2** Run C4 and encryption posture gates:
  - `bash plugins/soleur/test/c4-count-parity.test.sh`
  - `bash plugins/soleur/test/c4-model-freshness.test.sh`
  - `cd apps/web-platform && ./node_modules/.bin/vitest run test/c4-code-syntax.test.ts test/c4-render.test.ts`
  - `python3 scripts/lint-encryption-posture.py && bash scripts/lint-encryption-posture.test.sh`
- [x] **4.3** Run self-grep-safe zero-stale check: `git grep -n -E '2026\.12\.0|55a73f40dfac9bee4a3bde83d8e8ff9364ba35816c4921adca949dc4fb9ba3ef|463f9762f77350d19cccfa2e8a518f7d69465af9532ef68427c6d1f740c5417d' -- apps/ .github/ scripts/ ':!apps/web-platform/infra/cloudflared.provenance.md'` (assert 0 lines).
- [x] **4.4** Run affected gate (`soleur:work` Phase 2 exit) and verify CI's required `test` + bastion boot rehearsal checks on the pushed head.
