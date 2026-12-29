---
title: "feat(pqc): automated weekly provider & Soleur TLS/SSH PQC probe, ledger ratchet, and vendor DPA visibility"
type: feat
date: 2026-12-09
slug: feat-pqc-provider-probe
branch: feat-one-shot-13768-pqc-provider-probe
issue: 13768
closes: 13768
priority: p1-high
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat(pqc): automated weekly provider & Soleur TLS/SSH PQC probe, ledger ratchet, and vendor DPA visibility

## Enhancement Summary

**Deepened on:** 2026-12-09
**Sections enhanced:** Overview, Research Insights, Hypotheses (Network-Outage Deep-Dive), Proposed Solution (Phases 1–4), Technical Considerations, Implementation Phases, Acceptance Criteria, Test Scenarios, Sharp Edges
**Research & review agents used:** `repo-research-analyst`, `learnings-researcher`, `soleur:engineering:cto` (Rule interface, 5 rulings), `soleur:legal:clo` + `soleur:gdpr-gate`, `soleur:operations:coo`, `soleur:product:cpo`, `soleur:product:spec-flow-analyzer`, Plan Review Panel (`dhh-rails-reviewer`, `kieran-rails-reviewer`, `code-simplicity-reviewer`, `architecture-strategist`) + Scoped Advisor Consult, Deepen-Plan Realism & Security Panel (Precedent-Diff, Verify-the-Negative, Network-Outage Deep-Dive, Security Sentinel, Test-Design Reviewer).

### Key Improvements
1. **Closed CI runtime & pre-merge blind spots:** Pin Go >= 1.25 (`tls.ConnectionState.CurveID` landed in Go 1.25, not 1.24) via SHA-pinned `actions/setup-go@924ae3a1cded613372ab5595356fb5720e22ba16` (`# v6.5.0, 40-char SHA`), compile & loopback-test `tls_probe.go` mandatorily in PR CI (`CI=true`, checking `PATH` + `/opt/hostedtoolcache/go/1.2[5-9].*/x64/bin/go`), and replace piped `openssl list | grep -qiE` with capture-then-grep to satisfy `.claude/hooks/grep-q-pipe-guard.test.sh` and prevent SIGPIPE rc 141.
2. **Hardened Phase 1 modularization overlay & Phase 4 workflow fail-closed gates:** Keep 0 `# MUTATION-TARGET:` blocks in thin `$SUT`, isolate `PYTHONPATH="$overlay"` with a startup `__file__` resolution assertion, place `pqc_window` **before** `pqc_checkout` (saving 13/14 weekly checkouts and catching checkout failures), raise job `timeout-minutes` to `25` (`> sum(step_caps)=20`), fail-closed `pqc_gate` on crashed `pqc_window`, handle absent `$RUNNER_TEMP/pqc-probe.json` in `pqc_file_regression`, and place `pqc-provider-probe` between `deploy-channel-absent-check` and `rung2-rehearsal-orphan-sweep` with zero `"api.hetzner.cloud"` / `"HCLOUD_TOKEN"` tokens (protecting `token-drift-workflow-causes.test.sh` R7 `LISTERS` and `inngest-provision-rehearsal.test.sh` EOF scan).
3. **Hardened untrusted-remote security & anti-alert-fatigue:** Bound `tls_probe.go` full handshake with `context.WithTimeout` + `tls.Dialer.DialContext`, enforce monotonic wall-clock deadline + packet bounds in `evaluate.py` `SSH_MSG_KEXINIT`, scrub CR/LF + `::` from remote strings before logging, separate `verify_by` from annual `contract_renewal_date` (avoiding weekly spam on monthly vendors), mark `OpenAI` (`procurement_status: "blocked"`) informational-only, fold `ghcr.io`/`github.com:22` into `GitHub` (avoiding Guard 2 `MB-P3` collision), and split AC3 into deterministic hermetic gate vs live-calibration smoke check (`mktemp`).

### New Considerations Discovered
- `token-drift-workflow-causes.test.sh` R7 `LISTERS` rejects any new non-sweep job in `scheduled-terraform-drift.yml` whose YAML leaves (including `#` comments) spell `"api.hetzner.cloud"` or `"HCLOUD_TOKEN_READONLY"`.
- `.claude/hooks/grep-q-pipe-guard.test.sh` scans all tracked `*.sh` files for `| grep -q*`; capability probes must capture stdout before grepping.
- `apps/web-platform/infra/inngest-provision-rehearsal.test.sh` scans from `inngest-rehearsal-orphan-sweep:` to EOF, locking `pqc-provider-probe`'s safe insertion slot strictly between `deploy-channel-absent-check:` and `rung2-rehearsal-orphan-sweep:`.

## Overview

Implement Wave 1 issue `#13768` of Epic `#13780` under `ADR-343`:

1. **Phase 1 — Modularize `scripts/lint-encryption-posture.py`** (currently 4,830 lines, past `ADR-343`'s 3,000-line single-file threshold and host `semgrep-core 1.188.0` AST crash boundary) into a thin CLI entrypoint (~150 lines) backed by 7 focused modules under `scripts/lib/encryption_posture/`, while preserving every name-keyed reader, test harness, mutation target, and 1-hop KB-literal invariant named in `ADR-343` Section 5.
2. **Phase 2 — Extend `scripts/encryption-posture-ledger.{schema.,}json` additively (`schema_version: 1`)** to populate all Tier-1 (13 including blocked `OpenAI`, with `ghcr.io`/`github.com:22` folded into `GitHub` and `api.svix.com` folded into `Resend`) and Tier-2 (11, including `Google (osv.dev)` for 13/13 `## Vendor DPA Status` parity) `providers[]` rows, optional top-level `soleur_endpoints[]` (`soleur.ai`, `app.soleur.ai`, and `keyward.soleur.ai` as `not-yet-deployed`), and an `asymmetric_primitives[]` entry tracking Resend's three RSA-1024 DKIM TXT keys (`apps/web-platform/infra/dns.tf`).
3. **Phase 3 — Ship deterministic zero-secret live TLS/SSH PQC probe (`scripts/probe-pqc-compliance.sh`)** with a dual TLS 1.3 `X25519MLKEM768` backend (local `openssl s_client` capability-checked, else zero-dep Go >= 1.25 stdlib `scripts/lib/pqc_probe/tls_probe.go`, else fail-closed `probe-error` exit 2), a pure Python stdlib `SSH_MSG_KEXINIT` parser (`scripts/lib/pqc_probe/evaluate.py`), monotonic ratchet classification, and hermetic unit/fixture/workflow tests (`plugins/soleur/test/pqc-provider-probe.test.sh`).
4. **Phase 4 — Wire weekly unprivileged zero-secret probing, digest visibility, and procurement/DPA gates:** add an unprivileged `pqc-provider-probe` job (zero `secrets.*`, zero `environment:`, `$0` Sentry seat, optional `workflow_dispatch.inputs.force_pqc_probe` + Monday morning UTC gate) to `.github/workflows/scheduled-terraform-drift.yml`; surface ONLY expired `verify_by` and `<60d` annual renewals of non-compliant active Tier-1 vendors in `plugins/soleur/skills/operator-digest/SKILL.md` §2; add Tier-1 PQC intake + 60d pre-renewal gates to `plugins/soleur/agents/operations/{ops-research,ops-provisioner}.md`; and add a parser-safe `### Post-Quantum Cryptography (PQC) Provider Posture` pointer subsection after `## Vendor DPA Status` in `knowledge-base/legal/compliance-posture.md`.

## Research Insights

### Premise Validation (Phase 0.6)

- **Blocker & Epic state (verified via `gh issue view`):** Blocker `#13767` is `CLOSED` (merged via PR `#13766`), `ADR-343` is `accepted` on `origin/main`, Epic `#13780` is `OPEN`, and all cited ref issues (`#6923`, `#7529`, `#7845`, `#7670`, `#7995`) are `OPEN`.
- **Collision pre-check (`collision-precheck.sh 13768`):** PR `#13804` is this branch's own WIP draft PR (`feat-one-shot-13768-pqc-provider-probe`); two running `test-all.sh` PIDs belong to unrelated sibling worktrees.
- **Modularization trigger (`wc -l`):** `scripts/lint-encryption-posture.py` is 4,830 lines (past `ADR-343`'s 3,000-line trigger); `scripts/encryption-posture-ledger.json` is 1,163 lines (26 stores, 23 connections, 7 asymmetric primitives, 13 providers). Baseline `python3 scripts/lint-encryption-posture.py --repo-sweep` exits 0 (`26 stores, 23 connections, 0 unledgered, 0 failing checks -> PASS`).
- **Live TLS/SSH empirical measurements (2026-12-09, OpenSSL 4.1.1 + Python 3.15.2, no local `go`):**
  - **Negotiating TLS 1.3 `X25519MLKEM768`:** `soleur.ai`, `app.soleur.ai`, `api.anthropic.com`, `api.openai.com`, `api.x.ai`, `api.devin.ai` (Cognition), `api.cloudflare.com`, `api.hetzner.cloud`, `api.doppler.com`, `sentry.io`, `eu.sentry.io`, `o450.ingest.de.sentry.io`, `in.logs.betterstack.com`, `uptime.betterstack.com`, `api.resend.com`, `api.svix.com`, `api.supabase.com`, `plausible.io`, `api.buttondown.com`, `mail.proton.me`, `domains.squarespace.com`, `registry.npmjs.org`, `registry-1.docker.io`, `fulcio.sigstore.dev`, `rekor.sigstore.dev`, `api.osv.dev`.
  - **Classical `X25519` TLS 1.3 only:** `api.github.com`, `api.stripe.com`, `edge.api.flagsmith.com`, `freetsa.org`, `ghcr.io`, `ubuntu.com`, `security.ubuntu.com`, `archive.ubuntu.com`.
  - **NXDOMAIN / not-yet-deployed:** `keyward.soleur.ai` (NXDOMAIN; `expenses.md` `approved-not-billing`, `#13620`/`#13762`) and `jikigai.com` (NXDOMAIN; Cloudflare zone absent, `#7995`; Squarespace live control plane `domains.squarespace.com` negotiates `X25519MLKEM768`).
  - **SSH KEX (`SSH_MSG_KEXINIT` via pure Python stdlib):** `github.com:22` live-advertises `mlkem768x25519-sha256` and `sntrup761x25519-sha512@openssh.com`. All Soleur Hetzner host TCP/22 ports (`apps/web-platform/infra/firewall.tf`, `grok-dogfood.tf`) restrict ingress to `var.admin_ips` and are unreachable from unprivileged GHA runners (host-side `sshd` KEX pinning is Wave 1.4 `#13771`).
  - **Runner environment:** Local host runs OpenSSL 4.1.1 (no `go`); GitHub `ubuntu-24.04` ships OpenSSL 3.0.13 (no ML-KEM-768) and OpenSSH 9.6p1 (no `mlkem768x25519-sha256`), while `.github/workflows/diagnose-inngest-verify.yml` already SHA-pins `actions/setup-go@924ae3a1cded613372ab5595356fb5720e22ba16 # v6.5.0` and Go >= 1.25 provides `tls.X25519MLKEM768` + `tls.ConnectionState.CurveID` natively in stdlib.
- **Resend RSA-1024 DKIM:** Confirmed 3 RSA-1024 DKIM TXT records in `apps/web-platform/infra/dns.tf` (`dkim_resend`, `dkim_resend_send`, `dkim_resend_inbound`).
- **C4 baseline:** `bash plugins/soleur/test/c4-count-parity.test.sh` passes 13/13; all existing platform vendors are modeled in `model.c4`/`views.c4`, and adding a zero-secret, zero-Sentry-heartbeat job to `scheduled-terraform-drift.yml` leaves `C1`–`C9` unchanged.
- **Skill description & body budgets:** `SKILL_DESCRIPTION_WORD_BUDGET` is 2566/2587 (1 word effective headroom after 20-word reserve); `operator-digest/SKILL.md` frontmatter `description:` is untouched (0 words spent) and is not in `skill-body-budget.json`.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**
1. `scripts/lint-encryption-posture.py` stays below `ADR-343`'s 3,000-line threshold and host `semgrep-core` crash boundary while preserving every Layer A check, test, mutation target, and CLI entrypoint contract.
2. Every Tier-1 and Tier-2 provider plus Soleur public endpoints are recorded in `scripts/encryption-posture-ledger.json` with exact DPA parity against `compliance-posture.md`, `verify_by` dates, Resend RSA-1024 DKIM tracking, and additive `schema_version: 1` validation.
3. A zero-secret, deterministic live probe (`scripts/probe-pqc-compliance.sh`) measures TLS 1.3 `X25519MLKEM768` and SSH `SSH_MSG_KEXINIT` hybrid KEX on both local dev hosts and `ubuntu-24.04` CI runners, failing closed when neither TLS backend supports ML-KEM-768 or an endpoint times out.
4. Weekly unattended execution rides `.github/workflows/scheduled-terraform-drift.yml` with zero secrets, zero new bare GHA crons, and `$0` Sentry monitor seats, enforcing a monotonic ratchet (regression/`probe-error` → `action-required` P1 + red job; provider upgrade → `type/chore` engineering issue; clean → auto-close standing alert; zero noisy weekly green issues).
5. Expired `verify_by` entries and `<60d` annual renewals of non-compliant Tier-1 vendors surface in `soleur:operator-digest`, procurement/renewal gates live in `ops-research.md`/`ops-provisioner.md`, and `compliance-posture.md` links to `providers[]`.

**Cut List (mechanisms rejected before design):**
- Separate `scripts/lint-pqc-posture.py` or new CI job → covered by modularizing `scripts/lint-encryption-posture.py` + `scripts/lib/encryption_posture/` on the existing `encryption-posture` check (`ADR-343`).
- New `.github/workflows/scheduled-pqc-probe.yml` or GHA `schedule:` trigger → covered by riding `.github/workflows/scheduled-terraform-drift.yml` (`ADR-033`, Inngest-dispatched).
- New Sentry cron monitor (`sentry-heartbeat`) or `RESEND_API_KEY` (`notify-ops-email`) → covered by zero-secret `action-required` issue filing + `operator-digest` §4 + `cron-action-required-sla` escalation (0 secrets, `$0` Sentry seats).
- External `ssh` binary dependency for SSH KEX probing → covered by pure Python stdlib `socket`+`struct` `SSH_MSG_KEXINIT` parser (identical across OpenSSH 9.6p1 and 10.6p2).
- `knowledge-base/legal/art30-reverification-triggers.yml` mutation or any `docs/legal/` public PQC claim → explicitly forbidden by `ADR-343` Sections 2 & 5.
- New model-visible skill or `AGENTS.md` rule → explicitly forbidden by `ADR-343` (`SKILL_DESCRIPTION_WORD_BUDGET` headroom is 1 word).

### Key Codebase & Harness Constraints (`ADR-343` Section 5 + Workflow Audit)

- **`scripts/lint-encryption-posture.test.sh`:** `SUT_EXEC` compiles `$SUT` into `$TMPDIR_TEST/sut-bytecode/lint-encryption-posture.pyc` (relocating `__file__` and `sys.path[0]`); 3 `importlib.util.spec_from_file_location` sites import 29 exact symbols (`ASYM_ALLOWED_KEYS`, `ASYM_CLASS_VALUES`, `ASYM_PQC_STATUS_VALUES`, `AT_REST_ALLOWED_KEYS`, `AT_REST_PQC_STATUS_VALUES`, `CERT_VERIFICATION_VALUES`, `CONNECTION_ALLOWED_KEYS`, `EXCEPTION_ALLOWED_KEYS`, `IN_TRANSIT_ALLOWED_KEYS`, `LEGAL_CANONICAL_PREFIX`, `LEGAL_MIRROR_PREFIX`, `MIN_TLS_VERSION_VALUES`, `PQC_KEX_VALUES`, `PROVIDER_ALLOWED_KEYS`, `PROVIDER_DPA_STATUS_VALUES`, `PROVIDER_TIER_VALUES`, `STORE_ALLOWED_KEYS`, `STORE_CLASS_KIND_ENUM`, `STORE_KIND_ENUM`, `_ENFORCED_AT_PATH_RE`, `_LEGAL_CORPUS_EXTS`, `_TRAILING_PATH_PUNCT`, `_extract_luksformat_invocations`, `_is_test_file`, `check_legal_corpus_unlinked_pqc`, `find_infra_files`, `hcl_views`, `read_text`, `run_sweep`); 38 `# MUTATION-TARGET:` blocks + `G1-7` `sed` + `G1-7a` `.index("\ndef ", 1)` slice + `G2-6` `EXCEPTION_MAX_DAYS = 90` mutation require a clean `*.py`-only per-mutant overlay (`PYTHONDONTWRITEBYTECODE=1`) and conditional `sys.path` bootstrap; H1 hermeticity grep must widen to `$SUT` + `scripts/lib/encryption_posture/*.py`.
- **`plugins/soleur/test/fixture-relative-assert.baseline.txt`:** Pins `scripts/lint-encryption-posture.test.sh` at exact equality `1` — every file op added to `lint-encryption-posture.test.sh` or any new `*.sh` script must use provably absolute `$TMPDIR_TEST/...` / `$SCRIPT_DIR/...` paths (`0` new hits).
- **`scripts/test-affected-kb-consumers.test.sh` & `.baseline.txt`:** 1-hop scanner only; keep the L12-13 `knowledge-base/project/plans` docstring and the two KB path constants (`knowledge-base/legal/compliance-posture.md`, `knowledge-base/operations/expenses.md`) in `scripts/lint-encryption-posture.py`. Never embed literal production repo paths in synthetic test fixtures (learning `2026-12-08-encryption-posture-bind-mount-luks-and-one-hop-fixture-paths.md`).
- **`plugins/soleur/test/ci-test-aggregator-diagnosis.test.sh`:** Pins exact `run: python3 scripts/lint-encryption-posture.py --repo-sweep` verbatim in `.github/workflows/ci.yml`.
- **`scripts/lib/test-affected-paths.sh`:** Add `"scripts/lib/encryption_posture/"` (trailing slash) to `AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS`; add `AFFECTED_PLUGINS_SOLEUR_TEST_PQC_PROVIDER_PROBE_TEST_SH_PATHS` plus `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv` rows for `plugins/soleur/test/pqc-provider-probe.test.sh`.
- **`apps/web-platform/test/fixtures/plugin-root-skills-ratchet.tsv`:** Keep `scripts/lint-encryption-posture.py` path unchanged and add zero new CWD-relative `python3 scripts/...` calls in `plugins/soleur/skills/**/*.md`.
- **`.github/workflows/scheduled-terraform-drift.yml` test invariants:** Top-level keys subset of `{name,on,concurrency,permissions,env,jobs}`; exact `on:` keys `{"workflow_dispatch"}`; exact `concurrency` and workflow-level `env`; zero Hetzner/Doppler write verbs anywhere (`token-drift-workflow-causes.test.sh` R1/R2); `pqc_*`-namespaced step IDs to avoid cross-job step-ID extraction collisions; `always()` in `if:` on every `gh issue` step + non-empty non-numeric close predicate (`alarm-issue-filing-guard.test.sh`); fail-closed `gh` dedupe checks (`lint-gh-dedupe-shape.py`); no `--arg` in `gh --jq` (`lint-gh-argv-arg.py`); `rc=0; cmd || rc=$?` (`lint-workflow-errexit-capture.py`); `${{ }}` via `env:` only; 40-hex SHA-pinned actions; `persist-credentials: false`; `--milestone "Post-MVP / Later"` with retry fallback (`guardrails:require-milestone`).
- **`plugins/soleur/skills/operator-digest/SKILL.md`:** Keep frontmatter `description:` unchanged; keep 6 sections and single-line adjacency assertions (`never.{0,40}quieter`, `suppress.{0,80}(anchor|ambiguous)`, `only.{0,60}active`) intact; explicitly add `scripts/encryption-posture-ledger.json` (`providers[]` only) to L1 path scope (uses existing `Read` tool in `operator-digest.workflow.yml`, zero `--allowedTools` churn).
- **`plugins/soleur/agents/operations/{ops-research,ops-provisioner}.md`:** Body-only edits (no frontmatter edits -> no harness stub sync needed); canonical `soleur:*` IDs only (`harness-parity-tree.test.ts`); preserve `ops-provisioner.md` Playwright snapshot redaction block verbatim.

### CTO Binding Technical Rulings (2026-12-09)

1. **TLS/SSH probe engine:** Ruled by CTO agent, 2026-12-09: Dual-backend TLS 1.3 probe in `scripts/probe-pqc-compliance.sh` (prefer `openssl s_client` when capability check confirms `X25519MLKEM768`, else zero-dep Go >= 1.25 stdlib `scripts/lib/pqc_probe/tls_probe.go` via SHA-pinned `actions/setup-go@924ae3a1cded613372ab5595356fb5720e22ba16`, else fail-closed `verdict=probe-error` exit 2) + pure Python stdlib `SSH_MSG_KEXINIT` parser - eliminates local-dev Go dependency and CI OpenSSL 3.0.13 blindness while guaranteeing zero silent misclassification. Dissent: dual TLS backends require thin JSON-contract parity tests for both adapters. (Refined via SpecFlow #11: Go >= 1.25 required for `tls.ConnectionState.CurveID`.)
2. **Weekly cadence gate on `scheduled-terraform-drift.yml`:** Ruled by CTO agent, 2026-12-09: Optional `workflow_dispatch.inputs.force_pqc_probe` (`boolean`, default `false`) + Monday morning UTC gate (`$(date -u +%u) == 1 && 10#$(date -u +%H) < 12`) exiting 0 with `verdict=skipped-window` on non-probe dispatches - preserves `cron-terraform-drift.test.ts` `.toEqual` dispatch payload, `deploy-channel-absent-check.test.sh` `on_keys == {"workflow_dispatch"}`, and enables on-demand manual runs. Dissent: a >6h Monday 06:00 UTC outage defers auto-run by a week; mitigated by manual `force_pqc_probe=true`.
3. **Zero-secret alerting contract:** Ruled by CTO agent, 2026-12-09: Strictly zero `secrets.*`, zero `environment:`, zero `notify-ops-email`, zero `sentry-heartbeat` in `pqc-provider-probe`; alert via `action-required` + `priority/p1-high` issue + red job on regression/`probe-error`, `type/chore` + `domain/engineering` issue + green job on provider upgrade, auto-close ONLY on explicit `verdict == "clean"` or `verdict == "upgrade"` (0 regressions & 0 probe errors) - honors `#13768`'s zero-secret/`$0`-Sentry-seat constraint and routes directly into `operator-digest` §4 and `cron-action-required-sla`. Dissent: no immediate Resend email on Monday regression; acceptable for weekly HNDL posture drift.
4. **Not-yet-deployed & firewalled endpoints:** Ruled by CTO agent, 2026-12-09: Model `probe_status` (`active` | `not-yet-deployed`) on `soleur_endpoints[]` (`keyward.soleur.ai` tracked as `not-yet-deployed` with `#13620`, firing a ratchet notice if DNS starts resolving); probe `domains.squarespace.com` for Squarespace (noting `jikigai.com` NXDOMAIN `#7995`); probe `github.com:22` for SSH while documenting Soleur Hetzner TCP/22 is `admin_ips`-firewalled and verified host-side in `#13771` - prevents permanent red alert fatigue while preserving full honesty. Dissent: `domains.squarespace.com` probes registrar control-plane TLS until `jikigai.com` DNS returns.
5. **Phase 1 modularization & Wave 1 schema shape:** Ruled by CTO agent, 2026-12-09: Split `scripts/lint-encryption-posture.py` into 7 focused modules under `scripts/lib/encryption_posture/` (`constants.py`, `infra.py`, `luks.py`, `guards_pqc.py`, `guards_providers.py`, `schema.py`, `sweep.py`, each <1,000 lines), keep thin CLI entrypoint (~150 lines) with conditional `sys.path` bootstrap + 3 KB literals + 29 re-exported symbols, update `lint-encryption-posture.test.sh` (`PYTHONPATH`, `*.py`-only multi-file mutation overlay, widened H1 grep, `fixture-relative-assert == 1`), add `"scripts/lib/encryption_posture/"` to `test-affected-paths.sh`, and extend `providers[]` + optional top-level `soleur_endpoints[]` additively on `schema_version: 1` (`additionalProperties: false`) - satisfies `ADR-343` Section 5 and prevents repeated refactor churn across Waves 1–4. Dissent: adds ~50 lines of test-harness overlay plumbing in Phase 1.

### Functional Overlap Check (Phase 1.5b) & External Research Decision (Phase 1.6)

- **Functional Overlap Check:** Zero existing plugin skill or repo script performs live TLS 1.3 `X25519MLKEM768` / SSH `SSH_MSG_KEXINIT` provider probing or monotonic ledger ratcheting.
- **External Research Decision:** Strong local context (`ADR-343`, PR `#13766`, existing `scheduled-terraform-drift.yml` sidecar jobs) plus live empirical TLS/SSH probing and GitHub `ubuntu-24.04` runner verification already completed; no additional external best-practices fan-out needed.

## Research Reconciliation — Spec vs. Codebase

| Spec / Issue Claim (`#13768`) | Measured Codebase / Live Reality (2026-12-09) | Plan Response |
|---|---|---|
| Probe `scripts/probe-pqc-compliance.sh` via "Go or OpenSSL 3.5+" | Local host has OpenSSL 4.1.1 + Python 3.15 and NO `go`; GitHub `ubuntu-24.04` ships OpenSSL 3.0.13 (no ML-KEM-768) and OpenSSH 9.6p1 (no `mlkem768x25519-sha256`), while Go 1.25+ stdlib has `tls.X25519MLKEM768` + `tls.ConnectionState.CurveID` (Go 1.24 lacked `ConnectionState.CurveID`). | Dual TLS backend (capability-checked `openssl s_client` → Go >= 1.25 stdlib `tls_probe.go` via SHA-pinned `actions/setup-go` `go-version: '1.25'` → fail-closed `probe-error` exit 2) + pure Python stdlib `SSH_MSG_KEXINIT` parser (CTO Ruling 1 + SpecFlow #11). |
| Probe `keyward.soleur.ai` and `jikigai.com` live | Both `keyward.soleur.ai` (`approved-not-billing`, `#13620`) and `jikigai.com` (absent Cloudflare zone, `#7995`) are `NXDOMAIN` today; `domains.squarespace.com` is live with `X25519MLKEM768`. | Model `keyward.soleur.ai` in `soleur_endpoints[]` with `probe_status: "not-yet-deployed"` (`#13620`, auto-notifies if DNS resolves); probe `domains.squarespace.com` for Squarespace with `#7995` documented in `notes` (CTO Ruling 4). |
| Probe "SSH KEX on `github.com` & Soleur endpoints" from unprivileged CI runner | `github.com:22` is publicly reachable (`mlkem768x25519-sha256` live), but ALL Soleur Hetzner SSH ports (`firewall.tf`, `grok-dogfood.tf`) restrict TCP/22 to `var.admin_ips`, unreachable from unprivileged GHA runners. | Probe `github.com:22` via pure Python `SSH_MSG_KEXINIT` in CI; record honestly in ledger/probe that Soleur host TCP/22 is `admin_ips`-firewalled and verified host-side in Wave 1.4 (`#13771`) (CTO Ruling 4). |
| Tier-2 list includes separate `GitHub Actions/GHCR` row alongside Tier-1 `GitHub` | Empirically verified `_vendor_names_match("GitHub Actions/GHCR", "GitHub Inc") == True`: a separate Tier-2 row ALWAYS fails Guard 2 `MB-P3` (and splits one legal entity with one `PENDING` DPA). | Fold `ghcr.io` (TLS) and `github.com:22` (SSH) into the single Tier-1 `GitHub` row; fold `api.svix.com` into `Resend`'s `tls_endpoints[]`; add `Google (osv.dev)` (`api.osv.dev`, `AUTO`) as Tier-2 for 13/13 `## Vendor DPA Status` parity (CLO §1.3). |
| Surface upcoming (`<60d`) renewals of non-compliant Tier-1 vendors in `operator-digest` | Live `expenses.md` audit (COO) shows 0/3 non-compliant Tier-1 vendors (`GitHub`, `Stripe`, `Flagsmith`) have future annual renewals (all are monthly/PAYG or carry stale past dates); naive `<60d` matching on monthly cycles would spam every week forever. | Separate `verify_by` (≤180d review date on all Tier-1 rows) from optional `contract_renewal_date` (annual/multi-year commitments only). `operator-digest` §2 triggers ONLY on expired `verify_by` OR future annual `contract_renewal_date < 60d` for non-compliant active Tier-1 vendors (excluding `blocked` `OpenAI` and monthly/stale rows). |
| Add a pointer column/subsection in `knowledge-base/legal/compliance-posture.md` | `_parse_md_section_table` scans until the first `^#{1,6}[ \t]` and rejects any `|` line outside the single table; editing all 13 published-referenced Art. 28(3) rows risks parser/audit-trail churn. | Add a dedicated `### Post-Quantum Cryptography (PQC) Provider Posture` subsection immediately AFTER the `## Vendor DPA Status` table (before `## Vendored Code Provenance`), leaving all 13 DPA rows untouched (CLO §1.2). |
| Layer A `verify_by` validation | `ADR-343` §3 forbids chronic merge freezes on `vendor-blocked` rows (`retrieved_on` already owns the 180-day FAIL + 14-day warning clock). | Layer A validates `verify_by` syntactically via `iso_date()` and emits an advisory `::warning::` (exit 0, never `FAIL:`) when expired; `operator-digest` §2 and `probe-pqc-compliance.sh` surface expired entries operationally (SpecFlow #10). |

## Hypotheses

Triggered by `SSH` in the feature description (Plan Phase 1.4 & Deepen-Plan Phase 4.5, `hr-ssh-diagnosis-verify-firewall`; telemetry emitted). Layers verified in L3→L7 order before designing the SSH probe scope:

1. **L3 — Firewall allow-list (`verified`):** Inspected all 6 Hetzner firewall definitions on `origin/main`: `apps/web-platform/infra/firewall.tf` (lines 5–13) and `apps/web-platform/infra/grok-dogfood.tf` (lines 39–47) restrict inbound TCP/22 strictly to `for_each = var.admin_ips` (`source_ips = [rule.value]`), and the remaining 4 firewalls (`bastion.tf` lines 188–195, `git-data.tf` lines 552–558, `inngest-host.tf` lines 625–631, `zot-registry.tf` lines 722–728) allow zero public inbound TCP/22 rules at all. Opt-out of live `hcloud firewall describe`: static IaC proves unprivileged GitHub-hosted runner IPs are never admitted on TCP/22; host-side `sshd` KEX pinning remains Wave 1.4 (`#13771`).
2. **L3 — DNS / routing (`verified`):** Ran `getent hosts` on 2026-12-09: `soleur.ai` (`2a06:98c1:3121::2`) and `app.soleur.ai` (`2a06:98c1:3120::2`) resolve to Cloudflare edge; `keyward.soleur.ai` and `jikigai.com` return `NXDOMAIN`; `domains.squarespace.com` resolves (`198.185.159.180`) and is reachable on TCP/443; `github.com` is reachable on TCP/22. Opt-out of `traceroute`/`mtr`: live TCP/443 and TCP/22 handshakes succeeded immediately afterward from the same host.
3. **L7 — TLS / proxy layer (`verified`):** Ran live `openssl s_client -groups X25519MLKEM768:X25519:secp256r1` across all 34 candidate provider and Soleur endpoints on 2026-12-09 (results recorded in `## Research Insights`). Confirmed 26 endpoints negotiate `TLSv1.3` / `X25519MLKEM768` and 8 negotiate classical `X25519` (`TLSv1.3`).
4. **L7 — Application / SSH KEX layer (`verified`):** Ran pure Python stdlib `SSH_MSG_KEXINIT` capture against `github.com:22` on 2026-12-09: banner `SSH-2.0-5704f3cd`, `msg_code=20`, server advertises `mlkem768x25519-sha256` and `sntrup761x25519-sha512@openssh.com` (opt-out of host `journalctl`: external GitHub endpoint has no Soleur host journal, and Soleur hosts were already ruled unreachable at L3 above).

### Network-Outage Deep-Dive (Deepen-Plan Phase 4.5)

| Layer (L3→L7) | Verification Artifact / Opt-Out Basis | Status |
|---|---|---|
| L3 Firewall allow-list | `firewall.tf:5-13`, `grok-dogfood.tf:39-47`, `bastion.tf:188-195`, `git-data.tf:552-558`, `inngest-host.tf:625-631`, `zot-registry.tf:722-728` (zero public TCP/22) | Verified |
| L3 DNS / routing | `getent hosts` 2026-12-09 + immediate TCP/443 & TCP/22 handshakes (`traceroute`/`mtr` opted out with handshake evidence) | Verified |
| L7 TLS / proxy | Live `openssl s_client` across 34 endpoints on 2026-12-09 (26 hybrid `X25519MLKEM768`, 8 classical `X25519`, 2 `NXDOMAIN`) | Verified |
| L7 Application / SSH | Live Python `SSH_MSG_KEXINIT` on `github.com:22` (`mlkem768x25519-sha256`); host `journalctl` opted out (external endpoint / L3-blocked hosts) | Verified |

## Problem Statement / Motivation

Wave 0 (`#13767`, `ADR-343`) established Soleur's PQC cryptographic triage, Layer A anti-overclaim guards, and a trimmed 13-row `providers[]` table in `scripts/encryption-posture-ledger.json`, but left three gaps:

1. `scripts/lint-encryption-posture.py` grew to 4,830 lines — breaching `ADR-343`'s 3,000-line modularization trigger and crashing host `semgrep-core 1.188.0` (`-11`) on its single-file AST.
2. No automated probe verifies live TLS 1.3 `X25519MLKEM768` or SSH hybrid KEX across Soleur's public endpoints and Tier-1/Tier-2 providers, so a provider or Cloudflare edge downgrade would go undetected and provider upgrades would never ratchet the ledger upward.
3. Procurement (`ops-research`, `ops-provisioner`), comprehension (`operator-digest`), and legal (`compliance-posture.md`) surfaces lack structured `verify_by` / renewal visibility linked to `providers[]` while keeping open Art. 28(3) DPA gaps unmasked.

## Proposed Solution

### Phase 1: Modularize `scripts/lint-encryption-posture.py` into `scripts/lib/encryption_posture/`

Split the 4,830-line monolith into 7 focused stdlib-only modules (each `< 1,000` lines), leaving `scripts/lint-encryption-posture.py` as a ~150-line thin CLI entrypoint:

| File | Responsibility | Target Lines |
|---|---|---|
| `scripts/lint-encryption-posture.py` | Thin CLI entrypoint (`main`, `load_json`), conditional `sys.path` bootstrap (`if importlib.util.find_spec("encryption_posture") is None:`), L12-13 `knowledge-base/project/plans` docstring + `COMPLIANCE_POSTURE_REL` / `EXPENSES_REL` constants (1-hop KB visibility), re-exports all 29 test-imported symbols + Wave 1 constants | ~150 |
| `scripts/lib/encryption_posture/__init__.py` | Package init exporting public API | ~40 |
| `scripts/lib/encryption_posture/constants.py` | Enums, regexes (`TRACKING_ISSUE_RE`, `DATE_RE`, `LIVE_VERIFICATION_RE`, `RESOURCE_RE`), `EXCEPTION_MAX_DAYS = 90`, `EXPIRY_WARN_DAYS = 14`, `PROVIDER_STALE_DAYS = 180`, `STALE_ATTESTATION_DAYS = 365`, `LEGAL_CANONICAL_PREFIX`, `LEGAL_MIRROR_PREFIX`, `iso_date()` | ~200 |
| `scripts/lib/encryption_posture/infra.py` | `.tf`/infra scanning, HCL/JS/line comment strippers (`hcl_views`, `js_comment_view`, `_enforcement_view`), `_resolve_confined_path`, `check_resource_partition`, `check_redis_client_dependency`, `check_positive_work_floor`, `check_live_coverage_floor` | ~650 |
| `scripts/lib/encryption_posture/luks.py` | Guard 4 (LUKS weak cipher/key-size parser + `check_luks_cipher_flags`), R1 volume/attachment/mapper/key-chain checks, `check_bind_mounted_luks_row`, `check_luks_row` | ~950 |
| `scripts/lib/encryption_posture/guards_pqc.py` | `does_not_defend_check`, `check_retrieved_on_age`, `check_provider_managed`, `check_exception_block`, `resolve_disclosed_as`, `check_disclosed_as_resolves`, Guard 1 (`check_pqc_overclaim`, `check_legal_corpus_unlinked_pqc`), Guard 3 (`check_enforced_at_paths`, `check_app_layer_envelope`) | ~850 |
| `scripts/lib/encryption_posture/guards_providers.py` | Guard 2 (`_parse_md_section_table`, `_classify_dpa_status`, `_vendor_names_match`, `check_providers`) accepting `compliance_posture_rel` and `expenses_rel` from entrypoint + Wave 1 `verify_by` / `contract_renewal_date` / `tls_endpoints` / `ssh_endpoints` / `soleur_endpoints` validation | ~600 |
| `scripts/lib/encryption_posture/schema.py` | `REQUIRED_TOP`, `OPTIONAL_TOP`, `*_ALLOWED_KEYS`, `_validate_exception`, `_validate_store`, `_validate_connection`, `_validate_asymmetric_primitive`, `_validate_provider`, `_validate_soleur_endpoint`, `validate_ledger` | ~600 |
| `scripts/lib/encryption_posture/sweep.py` | `check_asymmetric_primitives`, `check_disclosed_as_not_encrypted`, `check_at_rest` (followed by `check_connection` so `G1-7a`'s `.index("\ndef ", 1)` never hits EOF), `check_pqc_completeness`, `print_parity_table`, `run_sweep`, `check_templates` | ~550 |

**Test harness upgrades in `scripts/lint-encryption-posture.test.sh`:**
- Export `PYTHONPATH="$SCRIPT_DIR/lib${PYTHONPATH:+:$PYTHONPATH}"` before invoking `"$SUT_EXEC"`.
- Keep **zero** `# MUTATION-TARGET:` blocks inside thin `"$SUT"` (every mutation target lives in `scripts/lib/encryption_posture/*.py`). Upgrade `run_mutation`, `run_mutation_inverse`, and `run_mutation_sed` to a shared overlay helper (`_make_mutated_overlay`) that copies only `*.py` files (never `__pycache__`) from `"$SCRIPT_DIR/lib/encryption_posture"` into `"$TMPDIR_TEST/mut_overlay_<key>/encryption_posture"`, locates the single matching `.py` file inside the overlay (asserting exact match count `1`), mutates + `py_compile`s it, and invokes `PYTHONPATH="$TMPDIR_TEST/mut_overlay_<key>" PYTHONDONTWRITEBYTECODE=1 python3 "$SUT_EXEC" ...` (isolated `PYTHONPATH` with **no** `:$SCRIPT_DIR/lib` suffix). Add a startup assertion proving `PYTHONPATH="$overlay" python3 -c 'import encryption_posture; ...'` resolves `encryption_posture.__file__` inside `$overlay` (so `$SUT`'s conditional `sys.path` bootstrap can never shadow a mutant).
- Point `G1-7a` at `"$SCRIPT_DIR/lib/encryption_posture/sweep.py"`.
- Widen H1 hermeticity grep to `"$SUT"` + `"$SCRIPT_DIR/lib/encryption_posture/"*.py` with an explicit module-count floor (`>= 7`).
- Keep `fixture-relative-assert.baseline.txt` count at exact `1` (every new path op uses absolute `$TMPDIR_TEST/...` / `$SCRIPT_DIR/...`).
- Add `"scripts/lib/encryption_posture/"` to `AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS` in `scripts/lib/test-affected-paths.sh`.

### Phase 2: Additive Wave 1 Schema & Full Provider / Endpoint Ledger Population

Extend `scripts/encryption-posture-ledger.schema.json` additively (`schema_version: 1`, `additionalProperties: false`, all new fields optional in schema so pre-existing minimal fixtures stay green, completeness enforced on real repo ledger in `check_pqc_completeness` and `PQC-PARITY`):

- **New optional fields on `definitions.provider`:**
  - `procurement_status`: enum `["active", "blocked", "probe-only"]` (distinguishes active Tier-1 vendors, blocked `OpenAI` — probed informational-only with zero P1 `action-required` paging — and Tier-2 probe-only providers).
  - `tls_endpoints`: array of `{ host, port (default 443), expected_kex_group: "X25519MLKEM768" | "classical" }` (minItems 1 when present; supports multi-endpoint providers like `GitHub` [`api.github.com`, `ghcr.io`], `Resend` [`api.resend.com`, `api.svix.com`], `Better Stack` [`in.logs.betterstack.com`, `uptime.betterstack.com`], `Sentry` [`sentry.io`, `eu.sentry.io`, `o450.ingest.de.sentry.io`], `Sigstore` [`fulcio.sigstore.dev`, `rekor.sigstore.dev`], `Canonical` [`archive.ubuntu.com`, `security.ubuntu.com`]).
  - `ssh_endpoints`: optional array of `{ host, port (default 22), expected_kex_group: "mlkem768x25519-sha256" | "sntrup761x25519-sha512@openssh.com" | "classical" }` (populated on `GitHub` with `github.com:22`, `expected_kex_group: "mlkem768x25519-sha256"`).
  - `expected_kex_group`: provider-level summary enum `["X25519MLKEM768", "classical", "mixed"]` (cross-checked by Layer A against `tls_endpoints[].expected_kex_group` — fail-closed if summary claims `X25519MLKEM768` while any active TLS endpoint is `classical`!).
  - `at_rest_pqc_status`: enum `["symmetric-256-grover-safe", "hybrid-pqc", "classical-only", "unverified", "n/a-no-stored-data"]`.
  - `signing_pqc_status`: enum `["hybrid-pqc", "classical-only", "rsa-1024-upgrade-tracked", "vendor-blocked", "n/a-no-signing"]`.
  - `roadmap_url`: optional `https://...` URL (or `"none-published"`).
  - `target_date`: optional ISO `YYYY-MM-DD`, quarter string `YYYY-Q[1-4]`, year `YYYY`, or `"unannounced"`.
  - `verify_by`: ISO `YYYY-MM-DD` review expiry (validated via `iso_date()`; Layer A emits advisory `::warning::` when expired — never blocks CI merges per `ADR-343` §3).
  - `contract_renewal_date`: optional ISO `YYYY-MM-DD` populated ONLY for annual/multi-year commitments (e.g., `Proton AG` `2027-04-28`, `Cloudflare` domain `2028-02-16`, `Plausible` `2027-03-28`, `Squarespace` `2027-08-22`; omitted for monthly/PAYG/free-tier so `operator-digest` §2 never spams monthly invoices).
  - Extend `check_pqc_completeness` with an all-or-nothing sibling rule for `providers[]` Wave 1 fields (mirroring `stores`/`connections`), and update `PQC-PARITY` in `scripts/lint-encryption-posture.test.sh` to pin `providers >= 24`, `asymmetric_primitives >= 8`, `soleur_endpoints >= 3`, and all new Wave 1 enum/allowed-key sets.
- **New optional top-level `soleur_endpoints[]` (`definitions.soleur_endpoint`):**
  - `soleur.ai` (`port: 443`, `protocol: "tls"`, `expected_kex_group: "X25519MLKEM768"`, `probe_status: "active"`).
  - `app.soleur.ai` (`port: 443`, `protocol: "tls"`, `expected_kex_group: "X25519MLKEM768"`, `probe_status: "active"`).
  - `keyward.soleur.ai` (`port: 443`, `protocol: "tls"`, `expected_kex_group: "X25519MLKEM768"`, `probe_status: "not-yet-deployed"`, `tracking_issue: "#13620"`).
  - Honest note in `soleur_endpoints` / `connections[]`: Soleur Hetzner host TCP/22 ports are restricted to `var.admin_ips` (`firewall.tf`) and cannot be probed by unprivileged GHA runners; host-side `sshd` KEX pinning is verified in `#13771`.
- **Full `providers[]` roster (24 rows — 13 Tier-1 + 11 Tier-2):**
  - **Tier-1 (13):** `Cloudflare`, `Hetzner`, `Supabase`, `Doppler`, `GitHub` (includes `api.github.com`, `ghcr.io`, `github.com:22`), `Anthropic`, `OpenAI` (`procurement_status: "blocked"`, `compliance_posture_key: "not-in-dpa-table"`, `dpa_status: "not-in-dpa-table"`, `expenses_provider: "not-in-expenses"`), `Stripe`, `Resend` (includes `api.resend.com` + `api.svix.com`, `signing_pqc_status: "rsa-1024-upgrade-tracked"`), `Proton AG`, `Sentry` (`not-in-dpa-table`), `Better Stack` (`in.logs.betterstack.com`, `uptime.betterstack.com`), `Flagsmith`.
  - **Tier-2 (11):** `xAI`, `Cognition` (`api.devin.ai`), `Plausible`, `Buttondown`, `Squarespace` (`domains.squarespace.com`, `expenses_provider: "Squarespace Domains II LLC"`, noting `jikigai.com` NXDOMAIN `#7995`), `FreeTSA`, `Sigstore` (`fulcio.sigstore.dev`, `rekor.sigstore.dev`), `npm` (`registry.npmjs.org`), `Docker Hub` (`registry-1.docker.io`), `Canonical` (`archive.ubuntu.com`, `security.ubuntu.com`), `Google (osv.dev)` (`api.osv.dev`, `compliance_posture_key: "Google LLC (osv.dev)"`, `dpa_status: "auto"` — achieving 13/13 `## Vendor DPA Status` parity).
- **New `asymmetric_primitives[]` row:** `resend.dkim_rsa1024` (`class: "class-c-signature-pki"`, `algorithm: "RSA-1024 DKIM TXT signing keys (3 selectors: soleur.ai, send.soleur.ai, inbound.soleur.ai)"`, `pqc_status: "vendor-blocked"`, `enforced_at: "apps/web-platform/infra/dns.tf (dkim_resend, dkim_resend_send, dkim_resend_inbound)"`, `disclosed_as: "not-publicly-claimed"`, `tracking_issue: "#13768"`).

### Phase 3: Deterministic Zero-Secret Probe (`scripts/probe-pqc-compliance.sh` + `scripts/lib/pqc_probe/`)

Three cohesive, small, stdlib-only components:
1. **`scripts/probe-pqc-compliance.sh`** (`#!/usr/bin/env bash`, `set -euo pipefail`, `trap` cleanup of `mktemp -d` workdir on `EXIT`):
   - CLI: `--ledger <path>` (default `scripts/encryption-posture-ledger.json`), `--json-out <path>`, `--backend auto|openssl|go|fixture`, `--fixture-file <path>` (hermetic test input), `--concurrency <N>` (default `6`, integer validated `1..32`), `--timeout <sec>` (default `10`, integer validated `1..120`), `--check-backend` (fast `<1s` local capability check without network calls). Guard `$# -ge 2` on value-taking flags under `set -u` and reject unknown flags with exit `2`.
   - Backend auto-selection (**zero piped `grep -q`** to satisfy `.claude/hooks/grep-q-pipe-guard.test.sh` and prevent SIGPIPE rc 141):
     1. Capture `kem_out="$(openssl list -kem-algorithms 2>/dev/null || true)"` and test `grep -qiE 'MLKEM768|X25519MLKEM768' <<<"$kem_out"` → `backend=openssl`.
     2. Else locate `go` (`command -v go` or newest `/opt/hostedtoolcache/go/1.2[5-9].*/x64/bin/go`) and compile `GOWORK=off "$GO_BIN" build -o "$TMPDIR/tls_probe" "$SCRIPT_DIR/lib/pqc_probe/tls_probe.go"` once at startup (verifying Go >= 1.25 `tls.ConnectionState.CurveID` at compile time) → `backend=go`.
     3. Else → emit structured JSON `{ "verdict": "probe-error", "reason": "no_pqc_tls_backend", ... }` to `--json-out` and stdout, exit `2` (fail-closed — never silently probe with classical-only OpenSSL 3.0.13).
2. **`scripts/lib/pqc_probe/tls_probe.go`** (~85 lines, Go >= 1.25 stdlib `context`, `crypto/tls`, `net`, `encoding/json`, `strconv`, zero third-party deps):
   - Validates `host` (reject control chars, whitespace, leading `-`) and `1 <= port <= 65535`.
   - Dials via `ctx, cancel := context.WithTimeout(context.Background(), dur)` and `(&tls.Dialer{NetDialer: &net.Dialer{Timeout: dur}, Config: &tls.Config{MinVersion: tls.VersionTLS13, ServerName: host, InsecureSkipVerify: false, CurvePreferences: []tls.CurveID{tls.X25519MLKEM768, tls.X25519, tls.CurveP256}}}).DialContext(ctx, "tcp", net.JoinHostPort(host, strconv.Itoa(port)))` so the **entire TLS handshake** is bounded by `dur`.
   - Checks `st.Version == tls.VersionTLS13` and `st.CurveID != 0`; maps `tls.X25519MLKEM768` (`0x11ec`) → `"X25519MLKEM768"`, known classical curves (`X25519`, `CurveP256`, `CurveP384`, `CurveP521`) → `"classical"` (recording exact `raw_group`), and any unknown `CurveID` or dial/TLS/cert/timeout error → `"error"` (fail-closed, never defaulting unknown groups to `"classical"`).
   - **Pre-merge verification (M1):** `plugins/soleur/test/pqc-provider-probe.test.sh` compiles `tls_probe.go` with `GOWORK=off` and executes a local loopback TLS 1.3 `X25519MLKEM768` + classical + TLS 1.2 rejection test (`scripts/lib/pqc_probe/tls_probe_test.go` via `go test`) **mandatorily when `CI == "true"`** (fail-closed if Go >= 1.25 is absent on CI runners), while running live OpenSSL 4.1.1 + fixture tests locally when `go` is absent.
3. **`scripts/lib/pqc_probe/evaluate.py`** (~350 lines, Python stdlib `concurrent.futures`, `json`, `re`, `socket`, `struct`, `subprocess`, `time`):
   - Validates hostnames (rejects leading `-` or whitespace/control chars before constructing `openssl s_client` argv).
   - Executes TLS probes (via `openssl s_client </dev/null -tls1_3 -groups X25519MLKEM768:X25519:P-256 -servername <host> -verify_hostname <host> -verify_return_error` — requiring `returncode == 0`, `Verify return code: 0 (ok)`, `TLSv1.3`, and a recognized group line, else failing closed as `probe-error` `unparseable_openssl_output` — OR compiled `tls_probe` binary, producing identical normalized JSON, bounded via Python `subprocess.run(..., timeout=...)` so local runs never depend on GNU `timeout` on macOS) and SSH probes (pure Python stdlib `SSH_MSG_KEXINIT`: sends `b"SSH-2.0-soleur_pqc_probe\r\n"`, enforces a monotonic overall `deadline = time.monotonic() + timeout` across bounded pre-banner scan ≤32 lines / 4 KiB and `recv_exact()`, bounds-checks `2 <= packet_length <= 65536`, `padding_length < packet_length - 1`, `payload[0] == 20`, `len(payload) >= 21`, and `21 + kex_len <= len(payload)`) with bounded concurrency (`6`), up to 2 retries on `probe-error` (2s/4s backoff), and 1 confirmation retry on unexpected `regression`.
   - **Untrusted-remote sanitization:** Scrubs every remote-derived field (`banner`, `raw_group`, `error`, `kex_algorithms`, `host`) by replacing `[\x00-\x1f\x7f\u2028\u2029]` with spaces, neutralizing `::` → `: :`, and truncating to ≤200 chars before emitting JSON or stdout lines (blocking GitHub Actions workflow-command/annotation injection).
   - **`procurement_status == "blocked"` handling (M5):** Endpoints of `blocked` providers (`OpenAI`) are probed and recorded in the JSON report as `informational` (never incrementing `regression_count` or paging P1 `action-required` for an unused vendor).
   - For `probe_status == "not-yet-deployed"`: runs `socket.getaddrinfo(host, port)`: `EAI_NONAME`/`EAI_NODATA` → `not-yet-deployed-confirmed` (`ok`); `EAI_AGAIN`/timeout → `probe-error`; resolved IP → full TLS probe + `newly_live=true`.
   - **Monotonic ratchet evaluation (strict precedence):**
     - TLS: expected `X25519MLKEM768` + observed `classical` → `regression`; expected `classical` + observed `X25519MLKEM768` → `upgrade`.
     - SSH: strict monotonic hierarchy `mlkem768x25519-sha256` > `sntrup761x25519-sha512@openssh.com` > `classical` (any downward move → `regression`; any upward move → `upgrade`).
     - Any non-zero error/timeout/TLS1.2-only/cert-failure/unparseable output → `probe-error` (never `classical`, never `clean`).
     - Anti-vacuity floor: if `targets_probed == 0` (empty ledger / broken filter) → `verdict = "probe-error"`, exit `2`.
     - Composite verdict precedence: `regression` (exit `1`) > `probe-error` (exit `2`) > `upgrade` (exit `0`, `has_upgrade=true`) > `clean` (exit `0`). Independent counts (`regression_count`, `probe_error_count`, `upgrade_count`, `newly_live_count`, `expired_verify_by_count`) always emitted so mixed regression+upgrade runs never drop upgrades.

### Phase 4: Unprivileged Weekly Job, Digest Visibility & Procurement/DPA Gates

1. **`.github/workflows/scheduled-terraform-drift.yml`:**
   - Add optional `workflow_dispatch.inputs.force_pqc_probe` (`type: boolean`, `default: false`, `required: false`) under existing `on: workflow_dispatch:` (preserves `on_keys == {"workflow_dispatch"}` and Inngest input-less dispatch).
   - Add unprivileged job `pqc-provider-probe` **positioned immediately after `deploy-channel-absent-check:` and immediately before `rung2-rehearsal-orphan-sweep:`** (preserving `apps/web-platform/infra/inngest-provision-rehearsal.test.sh` `SWEEP_JOB` EOF scan of `inngest-rehearsal-orphan-sweep:` and keeping `orphan-sweeps-checkin:` at EOF; **never** mention `"api.hetzner.cloud"` or `"HCLOUD_TOKEN_READONLY"` anywhere in this job's YAML or `#` comments so `token-drift-workflow-causes.test.sh` R7 `LISTERS` stays green; `if: github.ref == 'refs/heads/main'`, `runs-on: ubuntu-24.04`, `timeout-minutes: 25` strictly greater than step-timeout sum `1 + 2 + 3 + 7 + 2 + 2 + 2 + 1 = 20`, NO `environment:`, ZERO `secrets.*`, explicit `permissions: { contents: read, issues: write }`):
     - `pqc_window` (**runs FIRST**, `timeout-minutes: 1`): checks `FORCE_PQC_PROBE` (via `env:`) or Monday morning UTC (`$(date -u +%u) == 1 && 10#$(date -u +%H) < 12`), writes `should_run=true|false` and `verdict=skipped-window` (when false) to `$GITHUB_OUTPUT` (saves 13/14 weekly checkouts AND guarantees checkout failures on Monday/forced runs still fire `pqc_file_regression`).
     - `pqc_checkout` (`if: steps.pqc_window.outputs.should_run == 'true'`, `timeout-minutes: 2`): `actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5` (`# v4.3.1, 40-char SHA`) with `persist-credentials: false`.
     - `pqc_setup_go` (`if: steps.pqc_window.outputs.should_run == 'true'`, `timeout-minutes: 3`): `actions/setup-go@924ae3a1cded613372ab5595356fb5720e22ba16` (`# v6.5.0, 40-char SHA`) with `go-version: '1.25'` and `cache: false`.
     - `pqc_probe` (`if: ${{ !cancelled() && steps.pqc_window.outputs.should_run == 'true' && steps.pqc_checkout.outcome == 'success' && steps.pqc_setup_go.outcome == 'success' }}`, `timeout-minutes: 7`): runs `rc=0; timeout 360 bash scripts/probe-pqc-compliance.sh --json-out "$RUNNER_TEMP/pqc-probe.json" || rc=$?`, parses JSON safely (clamping missing/corrupt JSON to `verdict=probe-error`, `has_upgrade=false`), writes ONLY closed-vocabulary/numeric keys (`verdict`, `has_upgrade`, integer counts) to `$GITHUB_OUTPUT`, prints structured summary line `pqc-provider-probe verdict: ...`, exits `0`.
     - `pqc_file_regression` (`if: always() && (steps.pqc_window.outcome != 'success' || (steps.pqc_window.outputs.should_run == 'true' && steps.pqc_probe.outputs.verdict != 'clean' && steps.pqc_probe.outputs.verdict != 'upgrade' && steps.pqc_probe.outputs.verdict != 'skipped-window'))`, `timeout-minutes: 2`): handles missing/empty `$RUNNER_TEMP/pqc-probe.json` gracefully (emitting diagnostic body citing `pqc_window`/`pqc_checkout`/`pqc_setup_go`/`pqc_probe` outcomes), uses `lint-gh-dedupe-shape.py`-compliant `list_status=0; OPEN=$(gh issue list ...) || list_status=$?` with `# dedupe: fail-closed decline duplicate on API error`, exact-title + bot-author match, opens/updates single standing issue `"pqc-provider-probe: TLS/SSH post-quantum posture regression or probe failure"` with labels `infra-drift,action-required,priority/p1-high` (re-adding `action-required` if stripped) and `--milestone "Post-MVP / Later"` (with retry fallback).
     - `pqc_file_upgrade` (`if: always() && steps.pqc_window.outputs.should_run == 'true' && steps.pqc_probe.outcome == 'success' && steps.pqc_probe.outputs.has_upgrade == 'true'`, `timeout-minutes: 2`): fail-closed `gh issue list` dedupe (`# dedupe: fail-closed decline duplicate on API error`), opens/updates single standing chore issue `"chore(pqc): ratchet encryption-posture ledger for newly PQC-capable endpoints"` with labels `type/chore,domain/engineering` (NO `action-required`) and `--milestone "Post-MVP / Later"`.
     - `pqc_clear` (`if: always() && steps.pqc_window.outputs.should_run == 'true' && steps.pqc_probe.outcome == 'success' && (steps.pqc_probe.outputs.verdict == 'clean' || steps.pqc_probe.outputs.verdict == 'upgrade')`, `timeout-minutes: 2`): `# dedupe: benign close skips safely on API error`, closes standing bot-authored regression/probe-error issue (never human-authored, never on `skipped-window` or empty output) with a clear comment.
     - `pqc_gate` (`if: always()`, `timeout-minutes: 1`): exits `0` on skip **only** when `steps.pqc_window.outcome == 'success' && steps.pqc_window.outputs.should_run == 'false'` (fail-closed exit `1` on crashed `pqc_window` / empty `should_run`); when `should_run == 'true'` and `verdict` is `clean` or `upgrade`, exits `1` if any filer/clear step failed, else `0`; exits `1` for any other verdict (including `regression`, `probe-error`, empty).
2. **`plugins/soleur/skills/operator-digest/SKILL.md`:**
   - Update intro line ("reads six sources") and L1 path scope ("Read ONLY the six named sources below") to explicitly name `scripts/encryption-posture-ledger.json` (`providers[]` only, read-only via `Read`) under §2 so L1 has zero self-contradiction (while keeping the 6 digest sections intact).
   - Add a **Vendor security & renewal reviews** block inside `### 2. Money & vendors`: read `scripts/encryption-posture-ledger.json` (`providers[]` fields `provider`, `tier`, `procurement_status`, `expected_kex_group`, `verify_by`, `contract_renewal_date`, `target_date` ONLY — never `notes`) and surface ONLY active Tier-1 vendors where `today >= verify_by` OR (`contract_renewal_date` is a future annual date within `<60d` AND `expected_kex_group != "X25519MLKEM768"` AND no published ≤2027 target). Explicitly exclude monthly/PAYG cycles, stale past dates, Tier-2, and `blocked` (`OpenAI`). Zero output when zero rows trigger; plain chief-of-staff prose (zero crypto jargon, zero file paths, zero `Notes` echo, cap 3 + `+N more`); explicit ⚠️ read-failure warning on error/malformed JSON. Leave `description:` untouched.
3. **`plugins/soleur/agents/operations/ops-research.md` & `ops-provisioner.md`:**
   - Add `scripts/encryption-posture-ledger.json` to `## Data Files`.
   - `ops-research.md`: require Tier-1 intake comparison tables to include live `Hybrid PQ TLS` probe (`scripts/probe-pqc-compliance.sh`), `Published ≤2027 Roadmap`, and `DPA Status` (stating PQC TLS never substitutes for Art. 28(3) DPA / Chapter V review); require ≤180d `verify_by` accepted-risk ceiling for non-PQC Tier-1 recommendations; add 60-day pre-renewal alternatives check for annual Tier-1 commitments (or ≤180d `verify_by` review for monthly/PAYG Tier-1) lacking hybrid PQ TLS and a ≤2027 roadmap (preserving the stop rule when no viable alternative exists).
   - `ops-provisioner.md`: add Pre-Signup Tier-1 PQC Gate (probe + roadmap check; pause via `AskUserQuestion` for explicit operator accepted-risk sign-off with ≤180d `verify_by` if classical-only; note Art. 28(3) DPA/Chapter V orthogonality); in `## Verify + Record`, require recording billing cadence (monthly vs annual + actual renewal date) in `expenses.md` and updating `providers[]` in `scripts/encryption-posture-ledger.json`. Preserve Playwright redaction block verbatim.
4. **`knowledge-base/legal/compliance-posture.md`:**
   - Append a `### Post-Quantum Cryptography (PQC) Provider Posture` subsection immediately AFTER the `## Vendor DPA Status` table (before `## Vendored Code Provenance`), pointing to `scripts/encryption-posture-ledger.json` (`providers[]`) and stating clearly that `## Vendor DPA Status` remains canonical for Art. 28(3) DPA compliance, a green PQC probe never masks an open DPA (`NOT EXECUTED`/`PENDING`/`AUTO (verification pending)`), and presence of `blocked` or Tier-2 probe entries in `providers[]` does not establish a processor relationship.

## Technical Considerations

- **Architecture impacts:** Pure internal control-plane modularization + additive Wave 1 ledger fields + zero-secret weekly probe sidecar riding the existing `scheduled-terraform-drift.yml` substrate (`ADR-033`, `ADR-140`, `ADR-141`, `ADR-343`). Zero production runtime code (`apps/web-platform/`) modified.
- **Performance implications:** Modularizing `lint-encryption-posture.py` adds ~5ms Python import overhead while keeping per-file AST sizes `< 1,000` lines (fixing host `semgrep-core` crashes). Live probe runs 6 concurrent workers across ~27 active endpoints (~15–30s typical, <360s hard cap).
- **Security considerations:** Zero secrets in `pqc-provider-probe`; `persist-credentials: false`; TLS probe enforces full certificate + hostname verification (`-verify_hostname`, `-verify_return_error`, Go `InsecureSkipVerify: false`); SSH probe reads only server-advertised `SSH_MSG_KEXINIT` with strict packet-size bounds (`<= 65536` bytes) and never authenticates; all `${{ }}` values passed via `env:`; all GHA actions pinned to 40-hex SHAs; `lint-encryption-posture.py` and `scripts/lib/encryption_posture/*.py` remain 100% hermetic/offline (enforced by widened H1 grep).
- **NFR impacts (`knowledge-base/engineering/architecture/nfr-register.md`):** Improves NFR-002/NFR-003 (automated weekly transit cryptography posture visibility across external dependencies without adding Sentry monitor seats or host agents) while preserving NFR-001 logging hygiene (no credentials/PII logged).
- **AI-era review callouts:** Closer `soleur:review` pass warranted on (1) `scripts/lib/pqc_probe/evaluate.py` (`SSH_MSG_KEXINIT` binary packet framing/bounds and OpenSSL stdout parsing), (2) `scripts/lib/pqc_probe/tls_probe.go` (Go 1.25 `CurveID` mapping and strict cert/TLS 1.3 checks), (3) `scripts/lint-encryption-posture.test.sh` multi-file mutation overlay (ensuring zero silent false-greens from stale `.pyc` or missed targets), and (4) `.github/workflows/scheduled-terraform-drift.yml` `pqc-provider-probe` step `if:` predicates (`alarm-issue-filing-guard.test.sh` + `lint-gh-dedupe-shape.py`).

### Precedent-Diff & Implementation-Realism Summary (Deepen-Plan Phases 4.4 & 4.45)

| Precedent Dimension | `deploy-channel-absent-check` / `sole-copy-protection-check` | `pqc-provider-probe` (This Plan) | Basis |
|---|---|---|---|
| Placement & trigger | `workflow_dispatch` (Inngest `cron-terraform-drift.ts`), `if: github.ref == 'refs/heads/main'` | Same; placed immediately after `deploy-channel-absent-check` and before `rung2-rehearsal-orphan-sweep` | Obeys `ADR-033`; preserves `inngest-provision-rehearsal.test.sh` EOF scan |
| Privilege / secrets | No `environment:`; uses `DOPPLER_TOKEN` + `RESEND_API_KEY` | No `environment:`; **zero `secrets.*`** (default `GITHUB_TOKEN` only; zero `notify-ops-email`, zero `sentry-heartbeat`) | `#13768` zero-secret / `$0` Sentry seat; escalates via `operator-digest` §4 + `cron-action-required-sla` |
| Timeout & failure hygiene | `timeout-minutes: 20 > sum(step_caps)`; `always()` filers + bot-author close + terminal `gate` | `timeout-minutes: 25 > sum(step_caps)=20`; `pqc_window` first; fail-closed `pqc_gate` + `pqc_file_regression` | Prevents job cancellation or crashed `pqc_window`/`pqc_checkout` from exiting green |

**Verify-the-Negative Audit (Phase 4.45):** Confirmed directly against codebase: `test-infra-privileged-tier-census.sh` (non-Tier-B clean), `docs/legal/` (0 edits), `c4-count-parity.test.sh` (`C1`–`C9` unchanged), `components.test.ts` (0 description-budget words spent), `inngest-provision-rehearsal.test.sh` (unaffected by pre-`rung2` slot), `token-drift-workflow-causes.test.sh` R7 `LISTERS` (clean provided zero `"api.hetzner.cloud"` / `"HCLOUD_TOKEN_READONLY"` tokens appear in `pqc-provider-probe`), and `.claude/hooks/grep-q-pipe-guard.test.sh` (contradiction caught and fixed: zero piped `| grep -q*` in `scripts/probe-pqc-compliance.sh`).

## Implementation Phases

### Phase 1: Modularize `scripts/lint-encryption-posture.py` (ADR-343 Section 5 Prerequisite)
- Create `scripts/lib/encryption_posture/{__init__,constants,infra,luks,guards_pqc,guards_providers,schema,sweep}.py` (every file `< 1,000` lines, stdlib-only).
- Slim `scripts/lint-encryption-posture.py` to thin CLI entrypoint with conditional `sys.path` bootstrap, L12-13 docstring + 2 KB path constants, and all 29 re-exported symbols.
- Update `scripts/lint-encryption-posture.test.sh` (`PYTHONPATH`, `*.py`-only `_make_mutated_overlay` across all 38 `# MUTATION-TARGET:` blocks + `G1-7`/`G1-7a`/`G2-6`, widened H1 hermeticity grep with module-count floor `>= 7`, `fixture-relative-assert` count exact `1`).
- Add `"scripts/lib/encryption_posture/"` to `scripts/lib/test-affected-paths.sh`.
- Differential verification: confirm `python3 scripts/lint-encryption-posture.py --repo-sweep` produces byte-identical summary counts (`26 stores, 23 connections, 0 unledgered, 0 failing checks -> PASS`) and all 356+ existing assertions + `test-affected-kb-consumers.test.sh` + `fixture-relative-assert.test.sh` + `ci-test-aggregator-diagnosis.test.sh` pass.

### Phase 2: Additive Wave 1 Schema & Full Ledger Population
- Extend `scripts/encryption-posture-ledger.schema.json` additively with optional Wave 1 `provider` fields and optional top-level `soleur_endpoints[]` (`schema_version: 1`, `additionalProperties: false`).
- Extend `scripts/lib/encryption_posture/{constants,schema,guards_providers,sweep}.py` with Wave 1 schema validation, `expected_kex_group` vs `tls_endpoints[]` consistency guard (`MB-P8`), `verify_by` calendar validation + advisory expiry warning (`MB-P9`), `soleur_endpoints[]` validation (`MB-P10`), and `PQC-PARITY` schema-constant pinning.
- Populate all 24 `providers[]` rows (13 Tier-1 + 11 Tier-2), `soleur_endpoints[]` (3 rows), and `asymmetric_primitives[]` (`resend.dkim_rsa1024`) in `scripts/encryption-posture-ledger.json`.
- Add unit + mutation tests in `scripts/lint-encryption-posture.test.sh` (updating `MIN_CASES` from live green run).

### Phase 3: Zero-Secret Dual-Backend TLS/SSH Probe & Hermetic Test Suite
- Create `scripts/lib/pqc_probe/tls_probe.go` and `scripts/lib/pqc_probe/tls_probe_test.go` (Go >= 1.25 stdlib TLS 1.3 `X25519MLKEM768` prober with `context.WithTimeout` + `tls.Dialer.DialContext` and loopback TLS 1.3 unit test).
- Create `scripts/lib/pqc_probe/evaluate.py` (OpenSSL + Go TLS adapter, pure Python stdlib `SSH_MSG_KEXINIT` parser with monotonic deadline + packet bounds, untrusted-remote CR/LF+`::` sanitizer, DNS `not-yet-deployed` transition detector, `blocked` informational handling, retry/timeout bounds, monotonic ratchet evaluator, anti-vacuity `targets_probed == 0` fail-closed check).
- Create `scripts/probe-pqc-compliance.sh` (capture-then-grep capability check — zero `| grep -q*`, `--check-backend`, `--fixture-file`, `--json-out`, `$# -ge 2` CLI guards, `EXIT` cleanup trap, fail-closed exit 2 on missing PQC TLS backend).
- Create `plugins/soleur/test/pqc-provider-probe.test.sh` covering: regression (TLS & SSH `mlkem -> sntrup` and `mlkem -> classical`), upgrade ratchet (TLS & SSH), simultaneous regression + upgrade, `blocked` informational non-paging, timeout/TLS1.2/cert-error/unparseable-OpenSSL fail-closed, hostile/malformed SSH packets + CR/LF/`::` injection scrubbing, `not-yet-deployed` NXDOMAIN vs newly-live transition, anti-vacuity 0-target fail-closed, missing-backend fail-closed, mandatory `CI=true` Go >= 1.25 `GOWORK=off` build + `tls_probe_test.go` loopback test, and `scheduled-terraform-drift.yml` static/mutation checks (incl. R7 `LISTERS` `"api.hetzner.cloud"` ban, `pqc_window` before `pqc_checkout`, `job.timeout-minutes > sum(steps)`). Register in `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, and `scripts/suite-shard-legs.tsv`.

### Phase 4: Weekly Unprivileged Workflow Job, Digest, Ops Agents & Compliance Pointer
- Add optional `workflow_dispatch.inputs.force_pqc_probe` and unprivileged zero-secret `pqc-provider-probe` job (`pqc_*` step IDs) to `.github/workflows/scheduled-terraform-drift.yml`.
- Update `plugins/soleur/skills/operator-digest/SKILL.md` (L1 allowlist + §2 vendor security/renewal block + read-failure warning; frontmatter `description:` untouched).
- Update `plugins/soleur/agents/operations/ops-research.md` and `plugins/soleur/agents/operations/ops-provisioner.md` (body-only edits: Tier-1 intake PQC probe + ≤180d `verify_by`, 60d annual renewal alternatives check, Art. 28(3) DPA orthogonality).
- Add `### Post-Quantum Cryptography (PQC) Provider Posture` subsection after `## Vendor DPA Status` table in `knowledge-base/legal/compliance-posture.md`.
- Run all affected test suites and workflow linters (`lint-encryption-posture.test.sh`, `pqc-provider-probe.test.sh`, `operator-digest-skill.test.sh`, `operator-digest-workflow.test.sh`, `deploy-channel-absent-check.test.sh`, `sole-copy-drift-check.test.sh`, `token-drift-workflow-causes.test.sh`, `terraform-drift-step-order.test.sh`, `alarm-issue-filing-guard.test.sh`, `test-affected-kb-consumers.test.sh`, `fixture-relative-assert.test.sh`, `ci-test-aggregator-diagnosis.test.sh`, `c4-count-parity.test.sh`, `tests/scripts/test-infra-privileged-tier-census.sh`, `.claude/hooks/grep-q-pipe-guard.test.sh`, `lint-workflow-step-env-refs.py`, `lint-workflow-issue-write-scope.py`, `lint-workflow-errexit-capture.py`, `lint-gh-argv-arg.py`, `lint-gh-dedupe-shape.py`, `components.test.ts`, `harness-parity-tree.test.ts`, `plugin-root-anchoring.test.ts`, `cron-terraform-drift.test.ts`). Post-merge verification: trigger manual workflow run `gh workflow run scheduled-terraform-drift.yml -f force_pqc_probe=true` on `main` (per learning `2026-11-05` — never trust branch-dispatch skip-masking).

## Files to Create

- `scripts/lib/encryption_posture/__init__.py`
- `scripts/lib/encryption_posture/constants.py`
- `scripts/lib/encryption_posture/infra.py`
- `scripts/lib/encryption_posture/luks.py`
- `scripts/lib/encryption_posture/guards_pqc.py`
- `scripts/lib/encryption_posture/guards_providers.py`
- `scripts/lib/encryption_posture/schema.py`
- `scripts/lib/encryption_posture/sweep.py`
- `scripts/lib/pqc_probe/tls_probe.go`
- `scripts/lib/pqc_probe/tls_probe_test.go`
- `scripts/lib/pqc_probe/evaluate.py`
- `scripts/probe-pqc-compliance.sh`
- `plugins/soleur/test/pqc-provider-probe.test.sh`

## Files to Edit

- `scripts/lint-encryption-posture.py`
- `scripts/lint-encryption-posture.test.sh`
- `scripts/encryption-posture-ledger.schema.json`
- `scripts/encryption-posture-ledger.json`
- `scripts/lib/test-affected-paths.sh`
- `scripts/suite-durations.tsv`
- `scripts/suite-shard-legs.tsv`
- `.github/workflows/scheduled-terraform-drift.yml`
- `plugins/soleur/skills/operator-digest/SKILL.md`
- `plugins/soleur/agents/operations/ops-research.md`
- `plugins/soleur/agents/operations/ops-provisioner.md`
- `knowledge-base/legal/compliance-posture.md`

## Open Code-Review Overlap

None — queried `gh issue list --label code-review --state open --limit 200` against all 11 planned edit targets on 2026-12-09 with zero matches.

## User-Brand Impact

- **If this lands broken, the user experiences:** Undetected TLS 1.3 post-quantum downgrade on `app.soleur.ai`, `soleur.ai`, or a Tier-1 sub-processor (false-green probe masking a classical downgrade), OR a green PQC status row masking an unexecuted Art. 28(3) vendor DPA (`Better Stack`, `Proton AG`, `GitHub`, `Doppler`, `Sentry`), OR broken `encryption-posture` CI enforcement after modularization.
- **If this leaks, the user's data / workflow is exposed via:** Harvest-Now-Decrypt-Later (HNDL) passive capture of downgraded classical TLS key-exchange traffic carrying user code, prompts, BYOK secrets, or billing data, OR premature/false vendor-security assurance to a founder or arms-length customer.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Carried forward unconditionally from the Epic `#13780` brainstorm and `ADR-343`: although the weekly probe holds zero secrets and touches no UI surface, the ledger and probe are Soleur's sole automated truth source for transit PQC and vendor DPA parity across customer-data-bearing sub-processors, so a single false-green assurance or undetected transit downgrade creates a single-user-incident trust failure.

CPO Plan-Time Sign-Off (`requires_cpo_signoff: true`) granted during Phase 2.5 (see `## Domain Review`). `soleur:engineering:review:user-impact-reviewer` is required at PR review time.

## Observability

```yaml
liveness_signal:
  what: "Weekly pqc-provider-probe job execution and structured verdict line (`pqc-provider-probe verdict:`) inside `.github/workflows/scheduled-terraform-drift.yml`, plus Layer A `encryption-posture` CI sweep (`encryption-posture: ... -> PASS`) on every PR/merge"
  cadence: "Weekly (Monday 06:00 UTC dispatch window via Inngest cron-terraform-drift.ts) + on-demand via `force_pqc_probe=true`; Layer A on every PR/merge-queue run"
  alert_target: "Standing idempotent GitHub issue (`infra-drift,action-required,priority/p1-high`) harvested weekly by `soleur:operator-digest` §4 and escalated at 60d by Inngest `cron-action-required-sla` (zero secrets, $0 Sentry seats)"
  configured_in: ".github/workflows/scheduled-terraform-drift.yml (job `pqc-provider-probe`), .github/workflows/ci.yml (job `encryption-posture`), apps/web-platform/server/inngest/functions/cron-terraform-drift.ts"

error_reporting:
  destination: "GitHub Actions job status + standing `action-required` issue on `jikig-ai/soleur` (zero-secret / $0 Sentry monitor seat by ADR-343 & #13768 design; Sentry is deliberately omitted from this unprivileged job)"
  fail_loud: "Non-zero exit from `pqc_gate` + stdout `pqc-provider-probe verdict: regression|probe-error` + idempotent `action-required` P1 issue naming every regressed/errored endpoint and root-cause class (`backend_missing`, `dns_timeout`, `tls_handshake_error`, `tls_version_downgrade`, `cert_verify_error`, `kex_downgrade`, `ssh_kexinit_error`)"

failure_modes:
  - mode: "TLS/SSH PQC regression on an active Soleur or provider endpoint (e.g. X25519MLKEM768 -> X25519, or mlkem768x25519-sha256 -> sntrup/classical)"
    detection: "In-surface worker probe (`scripts/probe-pqc-compliance.sh` -> `evaluate.py`) emits structured JSON `verdict=regression`, `regression_count>=1`, per-endpoint `{host, expected, observed, backend, cause}` to stdout & `$RUNNER_TEMP/pqc-probe.json` (layer: GHA runner probe + GitHub Actions logs)"
    alert_route: "`pqc_file_regression` opens/updates standing `action-required` + `priority/p1-high` issue and `pqc_gate` fails the job -> harvested by `operator-digest` §4 and `cron-action-required-sla`"
  - mode: "Runner crypto backend unavailable (OpenSSL < 3.5 AND Go < 1.25 / build error) or endpoint timeout / DNS failure / cert verification error / probe crash before `$GITHUB_OUTPUT`"
    detection: "In-surface backend capability check (`--check-backend`) or `evaluate.py` emits `verdict=probe-error` with discriminating `reason` (`no_pqc_tls_backend`, `timeout`, `dns_error`, `cert_error`, `targets_probed_zero`), OR empty `steps.pqc_probe.outputs.verdict` caught by `pqc_file_regression` complement predicate (layer: GHA runner probe + GitHub Actions workflow outputs)"
    alert_route: "`pqc_file_regression` files/updates `action-required` + `priority/p1-high` issue and `pqc_gate` fails the job (auto-close `pqc_clear` is blocked)"
  - mode: "Provider upgrades from classical to X25519MLKEM768, or `not-yet-deployed` endpoint (`keyward.soleur.ai`) begins resolving in DNS"
    detection: "In-surface `evaluate.py` sets `has_upgrade=true`, `upgrade_count`/`newly_live_count>=1` with per-endpoint observed group (layer: GHA runner probe + GitHub Actions logs)"
    alert_route: "`pqc_file_upgrade` opens/updates single idempotent `type/chore,domain/engineering` issue (job stays green; zero `action-required` noise)"
  - mode: "Layer A modularization drops a check or breaks schema/DPA parity"
    detection: "Hermetic `python3 scripts/lint-encryption-posture.py --repo-sweep` + `scripts/lint-encryption-posture.test.sh` 38+ mutation battery in `.github/workflows/ci.yml` `encryption-posture` required check (layer: GitHub CI required check)"
    alert_route: "Red required check blocks PR merge"

logs:
  where: "GitHub Actions workflow run logs for `.github/workflows/scheduled-terraform-drift.yml` (`pqc-provider-probe` job stdout summary + per-endpoint JSON summary) and `.github/workflows/ci.yml` (`encryption-posture` job)"
  retention: "90 days (GitHub Actions default repository log retention); standing regression/upgrade history persists indefinitely on the deduped GitHub issue timeline"

discoverability_test:
  command: "bash scripts/probe-pqc-compliance.sh --check-backend && python3 scripts/lint-encryption-posture.py --repo-sweep"
  expected_output: "-> PASS"
```

*Observability layers cited (`hr-observability-layer-citation`):* GitHub Actions workflow logs & job status (`scheduled-terraform-drift.yml`, `ci.yml`), GitHub Issues (`action-required` standing tracker harvested by `operator-digest` §4 and `cron-action-required-sla`), and local hermetic CLI stdout (`probe-pqc-compliance.sh --check-backend`, `lint-encryption-posture.py --repo-sweep`). No Better Stack Logs or Sentry monitor seat is used on the zero-secret `pqc-provider-probe` job by design.

## Encryption Posture

No new persistent data store (volume, bucket, database, cache, queue, or log sink) is introduced. The new unprivileged probe job initiates read-only outbound TLS/SSH handshakes from GitHub-hosted runners to public endpoints (carrying zero credentials and zero personal data):

```yaml
at_rest: []
in_transit:
  - connection: "GitHub Actions runner (pqc-provider-probe) -> ledgered public provider & Soleur TLS 1.3 endpoints (:443)"
    enforced_at: "scripts/lib/pqc_probe/tls_probe.go (MinVersion: tls.VersionTLS13, InsecureSkipVerify: false) and scripts/lib/pqc_probe/evaluate.py (openssl s_client -tls1_3 -verify_hostname -verify_return_error)"
    tls: "TLS 1.3 with X25519MLKEM768 preferred + X25519/P-256 fallback for measurement"
    cert_verification: on
    does_not_defend: "compromised system CA root on GitHub Actions runner or a passive observer seeing public SNI hostnames during the unauthenticated handshake (zero secrets or user data are transmitted)"
    disclosed_as: not-publicly-claimed
  - connection: "GitHub Actions runner (pqc-provider-probe) -> github.com SSH (:22) KEXINIT banner read"
    enforced_at: "scripts/lib/pqc_probe/evaluate.py (probe_ssh_kex: reads cleartext SSH_MSG_KEXINIT packet type 20 only and closes socket before key exchange or authentication)"
    tls: "SSH-2.0 pre-KEX banner & SSH_MSG_KEXINIT capability read only (no session, no auth, no payload)"
    cert_verification: on
    does_not_defend: "an on-path MITM tampering with github.com's unauthenticated cleartext SSH_MSG_KEXINIT advertisement to cause a false regression alert; no credentials or data are ever sent"
    disclosed_as: not-publicly-claimed
```

## Task Design

```yaml
tasks:
  - task: pqc-provider-probe
    trigger: "workflow_dispatch of .github/workflows/scheduled-terraform-drift.yml (dispatched twice daily by Inngest cron-terraform-drift.ts, gated inside the job to Monday <12:00 UTC or explicit manual input force_pqc_probe=true)"
    services: "Reads scripts/encryption-posture-ledger.json from git checkout; opens read-only unauthenticated TLS (:443) and SSH KEXINIT (:22) connections to public provider and Soleur endpoints; reads/writes GitHub Issues on jikig-ai/soleur via default GITHUB_TOKEN (zero secrets)"
    next: "nothing (terminal monitor — opens/updates/closes standing GitHub issues harvested downstream by operator-digest §4 and cron-action-required-sla)"
    human_reentry: "Dispatch immediately on demand via `gh workflow run scheduled-terraform-drift.yml -f force_pqc_probe=true`, edit expected_kex_group/probe_status in scripts/encryption-posture-ledger.json via PR to ratchet or pause an endpoint, or cancel an in-flight run via `gh run cancel`"
    dedupe: "Exact-title + bot-author (`github-actions` / `github-actions[bot]` / `app/github-actions`) fail-closed `gh issue list` precheck before create/comment/close (separate single standing issue for regression/probe-error vs upgrade ratchet); workflow concurrency group `terraform-drift` only serializes runs and is not relied upon for issue dedupe"
    source_dedupe: "not a ticket source"
```

## Architecture Decision (ADR/C4)

### ADR
Executes accepted `ADR-343` (`knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md`) without reversal or divergence: implements Section 5's mandated modularization of `scripts/lint-encryption-posture.py` into `scripts/lib/encryption_posture/` and Wave 1's additive `providers[]` + zero-secret weekly probe contract. No new ADR or ADR amendment is required.

### C4 views
**No C4 model edit required** — verified by reading all three files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) AND running `bash plugins/soleur/test/c4-count-parity.test.sh` (live green: `Passed: 13, Failed: 0`):
- **External human actors checked:** Founder/operator (`founder`) — already modeled; no new human actor or access-boundary change.
- **External systems / vendors checked:** `github`, `cloudflare`, `doppler`, `anthropic`, `stripe`, `plausible`, `resend`, `ghcr`, `dockerHub`, `betterstack`, `sentry`, `flagsmith`, `sigstore`, `npmRegistry`, `devin`, `publicInternet` — all already modeled in `model.c4` and included in `views.c4`; outbound unauthenticated TLS/SSH handshake probes from GitHub Actions runners introduce no new runtime container, data store, or credentialed service integration.
- **Containers / data stores checked:** `platform.plugin.kb`, `platform.plugin.agents`, `platform.plugin.skills` — `scripts/encryption-posture-ledger.json` is a committed repo file (ADR-141 & ADR-343 precedent).
- **Derived cardinality parity (`c4-count-parity.test.sh`):** Because `pqc-provider-probe` rides `.github/workflows/scheduled-terraform-drift.yml` with zero `sentry-heartbeat` steps and zero `notify-ops-email` steps, all 9 pinned counts (`C1=20`, `C2=14`, `C3=6`, `C4=29`, `C5=15`, `C6=14`, `C7=14`, `C8=70`, `C9=14`) stay exact.

## Guard Contract

### Guard 1 — Modularized Layer A Encryption & PQC Posture Gate (`scripts/lint-encryption-posture.py` + `scripts/lib/encryption_posture/`)

**Property.** Every ledgered store, connection, asymmetric primitive, provider, and Soleur endpoint passes schema, DPA/expenses parity, PQC anti-overclaim, `enforced_at`, LUKS cipher, and `expected_kex_group`-vs-`tls_endpoints` consistency checks hermetically offline without silent weakening across module boundaries.

**Assembly.** Thin CLI entrypoint `scripts/lint-encryption-posture.py` (`main()` → `run_sweep()`) dispatching through `scripts/lib/encryption_posture/{constants,infra,luks,guards_pqc,guards_providers,schema,sweep}.py`; invoked verbatim by `.github/workflows/ci.yml` (`encryption-posture` job) and `plugins/soleur/skills/preflight/SKILL.md`; tested via `scripts/lint-encryption-posture.test.sh` (including widened H1 hermeticity grep across entrypoint + all `scripts/lib/encryption_posture/*.py` and multi-file mutation overlay).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete the `MB-P8` `expected_kex_group`-vs-`tls_endpoints` consistency check in `scripts/lib/encryption_posture/guards_providers.py` so a provider can claim `expected_kex_group: "X25519MLKEM768"` while carrying a `"classical"` TLS endpoint | RED |
| 2 | Short-circuit `run_sweep` / `check_providers` dispatch so 0 providers or 0 modules are checked (or empty `providers: []` / `soleur_endpoints: []` exits 0) | RED |
| 3 | Add a second non-compliant provider row (stale `retrieved_on`, mismatched `dpa_status`, or invalid `verify_by` date) after a first compliant provider row | RED |
| 4 | Insert a `urllib.request` / `socket.` network call into `scripts/lib/encryption_posture/guards_providers.py` (testing widened H1 hermeticity across submodules) | RED |

### Guard 2 — Zero-Secret Live PQC Probe Monotonic Ratchet (`scripts/probe-pqc-compliance.sh` + `scripts/lib/pqc_probe/`)

**Property.** Every active TLS/SSH endpoint in `scripts/encryption-posture-ledger.json` is probed with a verified ML-KEM-768-capable client (or fails closed `probe-error`), any downward KEX transition emits `verdict=regression` (exit 1), any upward KEX transition or newly-live `not-yet-deployed` endpoint emits `has_upgrade=true`, and zero-target or backend-absent runs fail closed (exit 2).

**Assembly.** Entrypoint `scripts/probe-pqc-compliance.sh` (backend capability detection → Go build / OpenSSL selection) → `scripts/lib/pqc_probe/tls_probe.go` + `scripts/lib/pqc_probe/evaluate.py` (single evaluator chokepoint reading `providers[].{tls_endpoints,ssh_endpoints}` and `soleur_endpoints[]`); tested hermetically by `plugins/soleur/test/pqc-provider-probe.test.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Downgrade an active endpoint's observed group from `X25519MLKEM768` to `classical` (TLS) or `mlkem768x25519-sha256` to `sntrup761x25519-sha512@openssh.com` (SSH) in fixture input | RED |
| 2 | Feed a ledger with 0 probeable endpoints (`targets_probed == 0`) OR run with both OpenSSL ML-KEM and Go absent (testing dispatch anti-vacuity and backend fail-closed) | RED |
| 3 | Supply a compliant first endpoint (`X25519MLKEM768`) followed by a second regressed or timed-out endpoint (ensuring no early-break after first clean sample) | RED |
| 4 | Supply a mixed fixture containing BOTH a regressed endpoint AND an upgraded endpoint (ensuring `verdict=regression`, exit 1, AND `has_upgrade=true` are preserved together) | RED |

### Guard 3 — Unprivileged Workflow Alerting, Dedupe & Auto-Close Safety (`.github/workflows/scheduled-terraform-drift.yml` job `pqc-provider-probe`)

**Property.** The `pqc-provider-probe` job carries zero `secrets.*`, zero `environment:`, and zero Sentry/Resend credentials, opens/updates a single bot-deduped `action-required` issue on any regression, `probe-error`, or crashed/empty probe output, and auto-closes that issue ONLY on explicit `verdict == 'clean'` or `verdict == 'upgrade'` (never on `skipped-window` or empty output).

**Assembly.** `.github/workflows/scheduled-terraform-drift.yml` job `pqc-provider-probe` (`pqc_window`, `pqc_setup_go`, `pqc_probe`, `pqc_file_regression`, `pqc_file_upgrade`, `pqc_clear`, `pqc_gate`); statically and mutation-verified by `plugins/soleur/test/pqc-provider-probe.test.sh`, `scripts/alarm-issue-filing-guard.test.sh`, `scripts/lint-gh-dedupe-shape.py`, `plugins/soleur/test/deploy-channel-absent-check.test.sh`, and `plugins/soleur/test/sole-copy-drift-check.test.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Inject a `secrets.*` reference or `environment: infra-privileged` into job `pqc-provider-probe` | RED |
| 2 | Remove `steps.pqc_probe.outcome == 'success'` or allow `skipped-window` / empty string `''` to satisfy `pqc_clear`'s `if:` condition | RED |
| 3 | Add a second `gh issue` step in `pqc-provider-probe` lacking `always()` or `--milestone`, or replace fail-closed `gh issue list` capture with `|| true` | RED |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[brief] Per ADR-343 modularization trigger (>3,000 lines; scripts/lint-encryption-posture.py is currently ~4,830 lines), include modularizing scripts/lint-encryption-posture.py into scripts/lib/encryption_posture/ as Phase 1 before adding Wave 1 probe fields/checks, while auditing every name-keyed reader and harness constraint named in ADR-343 Section 5." | Phase 1 (`scripts/lint-encryption-posture.py`, `scripts/lib/encryption_posture/*.py`, `scripts/lint-encryption-posture.test.sh`, `scripts/lib/test-affected-paths.sh`) | mapped |
| 2 | "[issue #13768] Populate `providers[]` in `scripts/encryption-posture-ledger.json`: Tier-1 (12 core + OpenAI) ... Tier-2 (TLS probe only, no vendor outreach) ... Each row carries: `compliance_posture_key`, `dpa_status` ... `tls_endpoints[]`, `expected_kex_group`, `at_rest_pqc_status`, `signing_pqc_status`, `roadmap_url`, `target_date`, `retrieved_on` (≤180d staleness cap), and `verify_by` renewal date." | Phase 2 (`scripts/encryption-posture-ledger.schema.json`, `scripts/encryption-posture-ledger.json`, `scripts/lib/encryption_posture/{schema,guards_providers,sweep}.py`) | mapped |
| 3 | "[issue #13768] Record Resend's current RSA-1024 DKIM TXT keys (`apps/web-platform/infra/dns.tf`) as a tracked vendor-upgradable finding." | Phase 2 (`asymmetric_primitives[]` `resend.dkim_rsa1024` + `Resend` `providers[]` `signing_pqc_status: "rsa-1024-upgrade-tracked"`) | mapped |
| 4 | "[issue #13768] Deterministic Zero-Secret Live Probe (`scripts/probe-pqc-compliance.sh` / Go or OpenSSL 3.5+): Probes negotiated TLS 1.3 group (`X25519MLKEM768` vs classical) against every ledgered provider endpoint + `soleur.ai` / `app.soleur.ai` / `keyward.soleur.ai` + SSH KEX on `github.com` & Soleur endpoints. Monotonic Ratchet & Drift-Only Alerting" | Phase 3 (`scripts/probe-pqc-compliance.sh`, `scripts/lib/pqc_probe/{tls_probe.go,evaluate.py}`, `plugins/soleur/test/pqc-provider-probe.test.sh`) — with Spec Reconciliation on `keyward.soleur.ai` NXDOMAIN and firewalled Soleur SSH | mapped |
| 5 | "[issue #13768] Run weekly as an unprivileged, zero-secret job riding `.github/workflows/scheduled-terraform-drift.yml` (already Inngest-dispatched, `$0` Sentry seat — no new bare GHA cron)." | Phase 4 (`.github/workflows/scheduled-terraform-drift.yml` job `pqc-provider-probe` + `workflow_dispatch.inputs.force_pqc_probe`) | mapped |
| 6 | "[issue #13768] Surface ONLY expired `verify_by` entries and upcoming (<60d) renewals of non-compliant Tier-1 vendors in `soleur:operator-digest`." | Phase 4 (`plugins/soleur/skills/operator-digest/SKILL.md` L1 + §2) | mapped |
| 7 | "[issue #13768] Update `plugins/soleur/agents/operations/{ops-research,ops-provisioner}.md` to require a PQC TLS probe + roadmap check on new Tier-1 intake (non-PQC requires ≤180d accepted-risk expiry) and a 60d pre-renewal alternatives check when a Tier-1 vendor has neither hybrid PQ TLS nor a published 2027 roadmap." | Phase 4 (`plugins/soleur/agents/operations/ops-research.md`, `plugins/soleur/agents/operations/ops-provisioner.md`) | mapped |
| 8 | "[issue #13768] Add a pointer column/subsection in `knowledge-base/legal/compliance-posture.md` linking to `scripts/encryption-posture-ledger.json` `providers[]`." | Phase 4 (`knowledge-base/legal/compliance-posture.md` `### Post-Quantum Cryptography (PQC) Provider Posture` subsection after `## Vendor DPA Status`) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `scripts/lint-encryption-posture.py` + `scripts/lib/encryption_posture/{__init__,constants,infra,luks,guards_pqc,guards_providers,schema,sweep}.py` | Ask 1: "include modularizing scripts/lint-encryption-posture.py into scripts/lib/encryption_posture/ as Phase 1 before adding Wave 1 probe fields/checks" | asked |
| `scripts/lint-encryption-posture.test.sh` + `scripts/lib/test-affected-paths.sh` | Ask 1: "auditing every name-keyed reader and harness constraint named in ADR-343 Section 5" | asked |
| `scripts/encryption-posture-ledger.schema.json` + `scripts/encryption-posture-ledger.json` (`providers[]`, `soleur_endpoints[]`, `resend.dkim_rsa1024`) | Asks 2–3: "Populate `providers[]` in `scripts/encryption-posture-ledger.json`" / "Record Resend's current RSA-1024 DKIM TXT keys (`apps/web-platform/infra/dns.tf`)" | asked |
| `scripts/probe-pqc-compliance.sh` + `scripts/lib/pqc_probe/{tls_probe.go,tls_probe_test.go,evaluate.py}` | Ask 4: "Deterministic Zero-Secret Live Probe (`scripts/probe-pqc-compliance.sh` / Go or OpenSSL 3.5+)" | asked |
| `plugins/soleur/test/pqc-provider-probe.test.sh` | Ask 4 / AC: "`scripts/probe-pqc-compliance.sh` passes locally and in CI with unit/fixture tests for regression, upgrade-ratchet, and timeout fail-closed behavior" | asked |
| `scripts/suite-durations.tsv` + `scripts/suite-shard-legs.tsv` | — | inferred — justification: mandatory shard-packing registration for any new test suite under `plugins/soleur/test/*.test.sh` (`scripts/test-all.sh` parity gate fails without both rows) |
| `.github/workflows/scheduled-terraform-drift.yml` (`pqc-provider-probe` job + `force_pqc_probe` input) | Ask 5: "Run weekly as an unprivileged, zero-secret job riding `.github/workflows/scheduled-terraform-drift.yml`" | asked |
| `plugins/soleur/skills/operator-digest/SKILL.md` | Ask 6: "Surface ONLY expired `verify_by` entries and upcoming (<60d) renewals of non-compliant Tier-1 vendors in `soleur:operator-digest`" | asked |
| `plugins/soleur/agents/operations/{ops-research,ops-provisioner}.md` | Ask 7: "Update `plugins/soleur/agents/operations/{ops-research,ops-provisioner}.md`" | asked |
| `knowledge-base/legal/compliance-posture.md` | Ask 8: "Add a pointer column/subsection in `knowledge-base/legal/compliance-posture.md` linking to `scripts/encryption-posture-ledger.json` `providers[]`" | asked |

### Split Assessment

- Subsystems touched: 4 — `.github`, `knowledge-base`, `plugins/soleur`, `scripts`
- Planned files: 25 (13 created, 12 edited) | Estimated changed lines: ~2,250 (primarily pure code-move in Phase 1 modularization of 4,830 lines across 8 files + ~1,050 net new lines for Wave 1 probe/ledger/workflow/tests)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — **PR-1 (`Phase 1` pure modularization of `scripts/lint-encryption-posture.py` into `scripts/lib/encryption_posture/` + harness updates) vs. PR-2 (`Phases 2–4` Wave 1 ledger, probe, workflow, digest, ops agents, compliance pointer)**; **retained as a single PR here** because the operator brief explicitly directs `#13768` to include Phase 1 modularization ahead of Wave 1 fields/checks on branch `feat-one-shot-13768-pqc-provider-probe` (one-shot single-PR pipeline closing `#13768`), and Phase 1 is committed first inside the branch as a behavior-preserving checkpoint before Phases 2–4 build on it.

## Acceptance Criteria

- [ ] **AC1 (Phase 1 Modularization & Harness Parity):** `scripts/lint-encryption-posture.py` is `< 250` lines, every module under `scripts/lib/encryption_posture/*.py` is `< 1,000` lines, `python3 scripts/lint-encryption-posture.py --repo-sweep` exits 0, `bash scripts/lint-encryption-posture.test.sh` passes with all 38+ existing mutation targets + new Wave 1 targets + widened H1 hermeticity check green, `bash scripts/test-affected-kb-consumers.test.sh` passes, `bash plugins/soleur/test/fixture-relative-assert.test.sh` passes (`lint-encryption-posture.test.sh` exact `1`, new `.sh` files `0`), and `bash plugins/soleur/test/ci-test-aggregator-diagnosis.test.sh` passes (`scripts/lint-encryption-posture.py`, `scripts/lib/encryption_posture/*.py`, `scripts/lint-encryption-posture.test.sh`, `scripts/lib/test-affected-paths.sh`).
- [ ] **AC2 (Full Tier-1/Tier-2 Ledger, DPA Parity & Resend DKIM):** `scripts/encryption-posture-ledger.schema.json` (`schema_version: 1`, `additionalProperties: false`) and `scripts/encryption-posture-ledger.json` carry all 13 Tier-1 providers (including `OpenAI` `blocked`, `GitHub` with `ghcr.io`+`github.com:22`, `Resend` with `api.svix.com`), all 11 Tier-2 providers (including `Google (osv.dev)` for 13/13 `## Vendor DPA Status` parity and `Squarespace` probing `domains.squarespace.com`), `soleur_endpoints[]` (`soleur.ai`, `app.soleur.ai`, `keyward.soleur.ai` `not-yet-deployed`), and `asymmetric_primitives[]` `resend.dkim_rsa1024` (`apps/web-platform/infra/dns.tf`); `PQC-PARITY` (`providers >= 24`, `asymmetric_primitives >= 8`, `soleur_endpoints >= 3`, all Wave 1 enums/keys) and `MB-P8`/`MB-P9`/`MB-P10` pass (`scripts/encryption-posture-ledger.{schema.,}json`, `scripts/lib/encryption_posture/{constants,schema,guards_providers,sweep}.py`, `scripts/lint-encryption-posture.test.sh`).
- [ ] **AC3a (Deterministic Hermetic Probe & CI Go 1.25 Verification):** `bash scripts/probe-pqc-compliance.sh --check-backend` passes AND `bash plugins/soleur/test/pqc-provider-probe.test.sh` passes all hermetic unit/fixture tests for TLS/SSH regression, upgrade ratchet, mixed regression+upgrade, `blocked` informational non-paging, timeout/TLS1.2/cert-error/unparseable-OpenSSL fail-closed, hostile SSH packet bounds + CR/LF/`::` scrubbing, `not-yet-deployed` NXDOMAIN vs newly-live transition, 0-target anti-vacuity fail-closed, missing-backend fail-closed, mandatory `CI=true` Go >= 1.25 `GOWORK=off` build + `tls_probe_test.go` loopback TLS 1.3 test, and `.claude/hooks/grep-q-pipe-guard.test.sh` (`scripts/probe-pqc-compliance.sh`, `scripts/lib/pqc_probe/{tls_probe.go,tls_probe_test.go,evaluate.py}`, `plugins/soleur/test/pqc-provider-probe.test.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-{durations,shard-legs}.tsv`).
- [ ] **AC3b (Live Calibration Smoke Check):** Running `out=$(mktemp) && bash scripts/probe-pqc-compliance.sh --json-out "$out"; rc=$?; rm -f "$out"` against the committed ledger completes with `0` `probe-error` entries (reconciling any genuine live provider upgrade discovered before merge into `scripts/encryption-posture-ledger.json`).
- [ ] **AC4 (Unprivileged Zero-Secret Weekly Workflow Job):** `.github/workflows/scheduled-terraform-drift.yml` carries optional `workflow_dispatch.inputs.force_pqc_probe` and unprivileged `pqc-provider-probe` job placed between `deploy-channel-absent-check:` and `rung2-rehearsal-orphan-sweep:` (`pqc_*` step IDs, `pqc_window` before `pqc_checkout`, `timeout-minutes: 25 > sum(step_caps)=20`, zero `secrets.*`, zero `environment:`, zero `sentry-heartbeat`, zero `notify-ops-email`, zero `"api.hetzner.cloud"` / `"HCLOUD_TOKEN"` tokens, `persist-credentials: false`, 40-char SHA-pinned actions, fail-closed `pqc_file_regression` handling absent JSON, independent `pqc_file_upgrade`, explicit `clean`/`upgrade`-only `pqc_clear`, fail-closed `always()` `pqc_gate`); all workflow tests and linters (`deploy-channel-absent-check.test.sh`, `sole-copy-drift-check.test.sh`, `token-drift-workflow-causes.test.sh`, `terraform-drift-step-order.test.sh`, `alarm-issue-filing-guard.test.sh`, `test-infra-privileged-tier-census.sh`, `lint-gh-dedupe-shape.py`, `lint-workflow-{step-env-refs,issue-write-scope,errexit-capture}.py`, `lint-gh-argv-arg.py`, `c4-count-parity.test.sh`, `cron-terraform-drift.test.ts`) pass. Post-merge verification runs `gh workflow run scheduled-terraform-drift.yml -f force_pqc_probe=true` on `main`.
- [ ] **AC5 (Digest, Ops Agents & Compliance Pointer):** `plugins/soleur/skills/operator-digest/SKILL.md` surfaces ONLY expired `verify_by` and `<60d` future annual renewals of non-compliant active Tier-1 vendors in §2 with explicit L1 allowlist, L2/Register compliance, and ⚠️ read-failure warning (frontmatter `description:` unchanged; `components.test.ts` + `operator-digest-skill.test.sh` + `operator-digest-workflow.test.sh` pass); `plugins/soleur/agents/operations/{ops-research,ops-provisioner}.md` enforce Tier-1 PQC TLS probe + ≤180d `verify_by` + 60d pre-renewal alternatives check + Art. 28(3) DPA orthogonality (`harness-parity-tree.test.ts` passes); `knowledge-base/legal/compliance-posture.md` adds the `### Post-Quantum Cryptography (PQC) Provider Posture` subsection after `## Vendor DPA Status` with zero edits to `docs/legal/*`, `plugins/soleur/docs/pages/legal/*`, `article-30-register.md`, or `art30-reverification-triggers.yml`.

## Domain Review

**Domains relevant:** Engineering, Legal, Operations, Product

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Issued 5 binding technical rulings (recorded in `## Research Insights` and `decision-challenges.md`): dual-backend TLS 1.3 probe (capability-checked OpenSSL → Go >= 1.25 stdlib `tls_probe.go` → fail-closed `probe-error` exit 2) + pure Python `SSH_MSG_KEXINIT`; optional `force_pqc_probe` input + Monday `<12:00` UTC window on `scheduled-terraform-drift.yml`; strictly zero-secret alerting via `action-required` P1 + `operator-digest` §4 + `cron-action-required-sla`; `not-yet-deployed` status on `keyward.soleur.ai`, `domains.squarespace.com` for Squarespace, and `github.com:22` SSH with honest firewall note on Soleur hosts; 7-module `scripts/lib/encryption_posture/` split preserving all `ADR-343` Section 5 invariants.

### Legal (CLO)

**Status:** reviewed
**Assessment:** Confirmed zero edits required or permitted to `docs/legal/*`, `plugins/soleur/docs/pages/legal/*`, `article-30-register.md`, or `art30-reverification-triggers.yml` (`ADR-343` §2 C1–C6 & §5). Caught two P1 defects before design: (1) `_vendor_names_match("GitHub Actions/GHCR", "GitHub Inc") == True` would break Guard 2 `MB-P3` and split one legal entity → fold `ghcr.io`/`github.com:22` into the single Tier-1 `GitHub` row; (2) place the `compliance-posture.md` pointer as a `### Post-Quantum Cryptography (PQC) Provider Posture` subsection AFTER the `## Vendor DPA Status` table (never a 7th column or `|`-containing paragraph inside `## Vendor DPA Status`). Recommended adding `Google (osv.dev)` (`AUTO`, `api.osv.dev`) for 13/13 DPA table parity, keeping `Sentry` honestly at `not-in-dpa-table`, and stating Art. 28(3) DPA orthogonality in `ops-research.md`/`ops-provisioner.md`.
**`soleur:gdpr-gate` (Plan Phase 2.7 trigger (b)):** Ran advisory v1 checklist (`0 Critical`, `0 Important`, `2 Suggestion` notes folded into `ops-research.md`/`ops-provisioner.md` and `operator-digest/SKILL.md` L1/L2). Disclaimer: *This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.*

### Operations (COO)

**Status:** reviewed
**Assessment:** Net `$0/mo` spend (`$0` Sentry seats). Audited `knowledge-base/operations/expenses.md` live and caught an alert-fatigue trap: 0/3 non-compliant Tier-1 vendors (`GitHub`, `Stripe`, `Flagsmith`) have future annual renewal dates (all are monthly/PAYG or carry stale past dates). Mandated separating `verify_by` (≤180d review expiry) from optional `contract_renewal_date` (annual/multi-year commitments only), excluding monthly/stale/Tier-2/`blocked` rows from `operator-digest` §2, banning crypto jargon in digest prose, and preserving the stop rule in `ops-research.md` when no viable alternative exists.

### Product (CPO)

**Status:** reviewed (Plan-Time Sign-Off **APPROVED** for `brand_survival_threshold: single-user incident`, `requires_cpo_signoff: true`)
**Assessment:** Confirmed alignment with Roadmap Theme T2 (Secure Before Beta) and **Product/UX Gate tier: `NONE`** (zero user-facing UI surfaces touched; `Pencil available: N/A (no UI surface)`). Approved `single-user incident` plan-time gate with four founder-protection constraints: zero premature public "quantum-safe" claims (`disclosed_as: not-publicly-claimed`), zero crypto jargon in `operator-digest` §2, calm scheduled check-in framing for irreplaceable Tier-1 vendors (GitHub/Stripe), and clear separation between PQC transit status and open Art. 28(3) DPA execution.

## Test Scenarios

- **[integration — differential, Phase 1]** Given the pre-split `scripts/lint-encryption-posture.py` and the modularized `scripts/lint-encryption-posture.py` + `scripts/lib/encryption_posture/*.py`, when `python3 scripts/lint-encryption-posture.py --repo-sweep` and `bash scripts/lint-encryption-posture.test.sh` execute on the same repo and synthesized fixture corpus, then outputs, exit codes, and all 38+ mutation-kill verdicts match identically (`differential-migration-testing.md`).
- **[unit, Phase 1]** Given a synthetic submodule mutation injecting `socket.` into `scripts/lib/encryption_posture/guards_providers.py`, when the widened H1 hermeticity test runs, then H1 fails loudly.
- **[unit, Phase 2]** Given a provider row declaring `expected_kex_group: "X25519MLKEM768"` while one of its active `tls_endpoints[]` declares `"classical"`, when `lint-encryption-posture.py` validates the ledger, then `MB-P8` fails with an explicit consistency error; and given an expired `verify_by` date (`< today`), Layer A emits `::warning::` on stdout and exits `0` (no merge freeze).
- **[unit, Phase 3]** Given fixture observations where an active TLS endpoint expecting `X25519MLKEM768` returns `classical`, OR an SSH endpoint expecting `mlkem768x25519-sha256` drops to `sntrup761x25519-sha512@openssh.com`, when `scripts/probe-pqc-compliance.sh --backend fixture --fixture-file ...` runs, then it exits `1` with `verdict=regression` and lists the exact endpoint and expected/observed KEX.
- **[unit, Phase 3]** Given fixture observations where a `classical` endpoint upgrades to `X25519MLKEM768` AND simultaneously another active endpoint regresses from `X25519MLKEM768` to `classical`, when the evaluator runs, then `verdict=regression` (exit `1`), `regression_count=1`, `upgrade_count=1`, and `has_upgrade=true` are all emitted together.
- **[unit, Phase 3]** Given fixture observations with a timeout, TLS 1.2-only server, cert-verification failure, 0 probe targets, or neither OpenSSL ML-KEM nor Go >= 1.25 available, when `scripts/probe-pqc-compliance.sh` runs, then it fails closed with `verdict=probe-error` and exit `2` (never `classical`, never `clean`).
- **[unit, Phase 3]** Given a `not-yet-deployed` endpoint (`keyward.soleur.ai`), when DNS returns `EAI_NONAME`/`EAI_NODATA`, then status is `not-yet-deployed-confirmed` (`clean`); when DNS resolves to an IP and negotiates `X25519MLKEM768`, then `newly_live_count=1` and `has_upgrade=true` fire an upgrade ratchet.
- **[integration, Phase 3]** Given live network access on the local dev host (OpenSSL 4.1.1), when `out=$(mktemp) && bash scripts/probe-pqc-compliance.sh --json-out "$out"` runs against the committed ledger, then it probes all active TLS + `github.com:22` SSH targets with `0` `probe-error`s, records `keyward.soleur.ai` as `not-yet-deployed-confirmed`, and cleans up `"$out"`.
- **[unit, Phase 3 — CI Go 1.25]** Given `CI=true` on `ubuntu-24.04` with Go >= 1.25, when `GOWORK=off go test ./scripts/lib/pqc_probe/...` runs against a local loopback `crypto/tls` server offering `X25519MLKEM768`, classical `X25519`, TLS 1.2-only, and invalid-cert arms, then `tls_probe.go` classifies each arm identically to the OpenSSL adapter and fails closed on TLS 1.2 / invalid cert / handshake timeout.
- **[unit, Phase 3 — Security]** Given hostile SSH packets (`packet_length > 65536`, `padding_length >= packet_length - 1`, truncated KEXINIT, CR/LF + `::error::` in server banner) or OpenSSL stdout missing a group line, when `evaluate.py` runs, then each fails closed as `probe-error` and all emitted output fields are scrubbed of control chars and `::`.
- **[unit, Phase 4]** Given `.github/workflows/scheduled-terraform-drift.yml`, when `plugins/soleur/test/pqc-provider-probe.test.sh` mutates `pqc-provider-probe` (injecting `secrets.*`, adding `"api.hetzner.cloud"` in a comment, placing `pqc_checkout` before `pqc_window`, shrinking `job.timeout-minutes` below step sum, removing `outcome == 'success'` from `pqc_clear`, allowing `skipped-window` or crashed `pqc_window` to exit green, or stripping `always()`), then each static guard drives RED; and on the real workflow, all workflow parity suites and linters pass.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6.
- `tls.ConnectionState.CurveID` was introduced in **Go 1.25** (not Go 1.24); pin `go-version: '1.25'` on `actions/setup-go` and compile `tls_probe.go` once per run so a version mismatch fails closed at build time.
- Never copy `__pycache__` into the Phase 1 mutant overlay, and keep `check_connection` after `check_at_rest` in `sweep.py` so `G1-7a`'s `.index("\ndef ", 1)` never raises `ValueError`.
- Never embed literal production repo paths (`apps/web-platform/infra/...`) inside synthetic test fixture generators (`test-affected-kb-consumers.test.sh` 1-hop leak).
- Never validate `.github/workflows/scheduled-terraform-drift.yml` edits via branch dispatch (skip-masked per learning `2026-11-05`); verify on `main` post-merge via `gh workflow run scheduled-terraform-drift.yml -f force_pqc_probe=true`.

## Alternative Approaches Considered

| Approach | Why Rejected |
|---|---|
| Go-only TLS probe (no OpenSSL backend) | Fails on local developer machines without `go` installed (verified absent on current host). |
| OpenSSL-only TLS probe (download/compile OpenSSL 3.5+ in CI) | `ubuntu-24.04` ships OpenSSL 3.0.13; compiling or downloading OpenSSL binaries in CI adds latency and supply-chain risk compared to stdlib Go 1.25 via already-pinned `actions/setup-go`. |
| Separate Tier-2 `GitHub Actions/GHCR` provider row | Empirically fails Guard 2 `MB-P3` (`_vendor_names_match("GitHub Actions/GHCR", "GitHub Inc") == True`) and fragments one legal entity's `PENDING` DPA. |
| New 7th column on `compliance-posture.md` `## Vendor DPA Status` table | Touches all 13 audit-trailed Art. 28(3) rows referenced by published legal docs and duplicates SSOT; a `###` subsection after the table is outside `_parse_md_section_table`'s scan window. |
| Add `RESEND_API_KEY` (`notify-ops-email`) or `sentry-heartbeat` to `pqc-provider-probe` | Violates `#13768`'s zero-secret and `$0`-Sentry-seat constraints and breaks `c4-count-parity.test.sh` (`C1`–`C6`). |

## References

- Issue: `#13768` (Parent Epic `#13780`, Wave 0 `#13767` / PR `#13766`)
- Architecture Decision: `knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md`
- Related Issues: `#6923`, `#7529`, `#7845`, `#7670`, `#7995`, `#13620`, `#13762`, `#13771`
- Archived Brainstorm: `knowledge-base/project/brainstorms/archive/20261209-011221-2026-12-08-post-quantum-cryptography-brainstorm.md`
- Learnings:
  - `knowledge-base/project/learnings/2026-12-08-pqc-anti-overclaim-guards-pre-shlex-fd-stripping-and-adjacent-wrap.md`
  - `knowledge-base/project/learnings/2026-12-08-encryption-posture-bind-mount-luks-and-one-hop-fixture-paths.md`
  - `knowledge-base/project/learnings/2026-11-20-a-detector-step-whose-failure-keys-on-the-wrong-output-reports-ok.md`
  - `knowledge-base/project/learnings/2026-11-05-a-branch-dispatch-of-the-workflow-you-edited-is-skip-masked-and-a-tokenised-allowlist-is-split-on-spaces.md`
