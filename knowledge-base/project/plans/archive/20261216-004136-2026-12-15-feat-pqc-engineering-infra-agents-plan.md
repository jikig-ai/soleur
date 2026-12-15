---
title: "feat(pqc): embed hybrid PQC defaults, HNDL triage, and anti-symmetric-churn rules across Soleur engineering and infra agents"
date: 2026-12-15
slug: feat-pqc-engineering-infra-agents
branch: feat-one-shot-13774-pqc-agents
issue: 13774
closes: [13774]
epic: 13780
type: feat
priority: p2-medium
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat(pqc): Embed Hybrid PQC Defaults, HNDL Triage, and Anti-Symmetric-Churn Rules Across Soleur Engineering and Infra Agents (`#13774`)

## Enhancement Summary

**Deepened on:** 2026-12-15
**Verification performed:**

- **All 5 target agent files audited line-by-line on `origin/main`:** `platform-strategist.md` (109 lines), `terraform-architect.md` (173 lines), `infra-security.md` (152 lines), `security-sentinel.md` (171 lines), and `cto.md` (98 lines). Confirmed exact insertion anchors, existing ADR-140 cross-links, and protected test pins.
- **Hidden CI/test invariants surfaced and resolved up front:**
  1. `plugins/soleur/test/cto-interface-selector.test.sh` enforces PR-time merge-base invariants on `cto.md`: **frontmatter MUST stay byte-identical** and **every existing non-blank body line MUST be preserved verbatim** (`preserved-line-missing`), and `## Interface selector`, `## Rule interface`, and `## Own the epic interface` reject `plugins/soleur/` paths. All `cto.md` edits are therefore strictly additive, zero frontmatter changes, zero `plugins/soleur/` strings in those sections.
  2. **Harness adapter stability (`.grok/agents/`, `plugins/soleur/cursor/agents/`, `plugins/soleur/opencode/agents/`, `agents.manifest.json`):** Verified all three adapter generators (`sync-grok-agent-compat.ts`, `sync-cursor-name-map.ts`, `sync-opencode-adapter.ts`) embed only YAML frontmatter (`name`, `description`, `model`) and delegate to the canonical body via `Read`. Keeping frontmatter byte-identical across all 5 agents delivers updated PQC behavior across every harness with **0 adapter/manifest diffs** and **0 `docs-agents-data.test.ts` regressions**.
  3. **`tests/scripts/argv-bearer-sweep` S7 scans `infra-security.md` directly:** Any Cloudflare API check added to `infra-security.md` MUST use the existing `cf()` stdin-config wrapper — never `curl -H "Authorization: Bearer $TOKEN"`.
  4. **`plugins/soleur/test/harness-parity-tree.test.ts` (NG-P #8317):** Scans all 67 `plugins/soleur/agents/**/*.md` files; every Soleur skill/agent mentioned in body prose MUST use its canonical id (`soleur:plan`, `soleur:deepen-plan`, `soleur:preflight`, `soleur:review`, `soleur:engineering:cto`, `soleur:engineering:infra:terraform-architect`, `soleur:engineering:infra:platform-strategist`, `soleur:engineering:infra:infra-security`, `soleur:engineering:review:security-sentinel`, `soleur:legal:clo`) and zero extra `.md` files may be placed under `plugins/soleur/agents/`.
  5. **`plugins/soleur/test/agent-originality.test.ts`:** 8-word shingle Jaccard similarity across all 67 agents (WARN at 30%, FAIL at 50%; baseline worst pair is 40.81%). Each of the 5 agents receives role-tailored, non-duplicated PQC prose so pairwise similarity stays well below 30%.
  6. **`plugins/soleur/test/provider-skills.test.ts`:** Pins the `soleur:provider-skills` sentence in `terraform-architect.md` §Scope — preserved verbatim.
- **Concrete cryptographic & provider parameters verified against repo SSOT:**
  - LUKS2 pinning: `cryptsetup luksFormat --type luks2 --cipher aes-xts-plain64 --key-size 512 --key-file - "$DEV"` (with `--batch-mode` in non-interactive cloud-init, matching Wave 1.5 `#13772` in `apps/web-platform/infra/{cloud-init-registry.yml,workspaces-cutover.sh}`).
  - Cloudflare Terraform provider: `apps/web-platform/infra/cloudflare-settings.tf` pins `cloudflare/cloudflare` v4.52.7 `cloudflare_zone_settings_override` with `min_tls_version = "1.2"`, `tls_1_3 = "on"`, `zero_rtt = "off"` (preserving classical fallback; plus v5 per-setting `cloudflare_zone_setting` note for external user repos).
  - OpenSSL CLI hybrid KEX probe: `openssl s_client -connect <domain>:443 -servername <domain> -tls1_3 -groups X25519MLKEM768:X25519 </dev/null` requires OpenSSL 3.5+/4.x (local host runs OpenSSL 4.1.1); documented OpenSSL < 3.5 / LibreSSL graceful fallback (`unverified (local OpenSSL < 3.5)`) and pre-`Verify return code: 0 (ok)` parse boundary against OpenSSL 4.x post-handshake application-data spoofing (learning `2026-12-09`).
  - Node 20/22 LTS `ecdhCurve` compatibility trap (W2.1 learning `2026-12-15`): never advise hardcoding bare `ecdhCurve: "X25519MLKEM768"` on Node 20/22 LTS / OpenSSL 3.0; omit `ecdhCurve` or use `"auto"` until OpenSSL 3.5+.
- **CTO binding rulings:** 4 binding technical rulings recorded in `knowledge-base/project/specs/feat-one-shot-13774-pqc-agents/decision-challenges.md` and verified clean against `technical-ruling-gate.sh --branch`.

---

## Overview

Wave 2 item **W2.2** of Umbrella Epic `#13780` (Post-Quantum Cryptography migration, PQC-by-default workflows, and provider compliance tracking; blocked by Wave 0 `#13767`, now **CLOSED** via accepted `ADR-343`, and building directly on W2.1 PR `#14211` / `#13773`).

W2.1 upgraded Soleur's workflow skills (`plan`, `deepen-plan`, `preflight`, `review`, `launch-check`, `deploy`, `dspy-ruby`, `incident`) to hybrid PQC-by-default. However, none of Soleur's 5 core engineering and infrastructure agents currently encode NIST FIPS 203/204/205 (`ML-KEM`, `ML-DSA`, `SLH-DSA`), hybrid TLS 1.3 KEX (`X25519MLKEM768`), hybrid OpenSSH KEX (`mlkem768x25519-sha256` / `sntrup761x25519-sha512@openssh.com`), HNDL threat modeling (Mosca's inequality), 256-bit symmetric Grover safety (anti-churn), or FIPS 140-3 / middlebox interoperability boundaries.

This plan updates all 5 engineering/infra agent definitions in `plugins/soleur/agents/engineering/` and adds a focused Bun regression test suite (`plugins/soleur/test/pqc-agents.test.ts`), strictly honoring Epic `#13780`'s standing constraints:

1. **Zero public PQC claims before live `production-image` measurement + CLO attestation (`#13779`):** keep `disclosed_as: "not-publicly-claimed"` everywhere.
2. **Hybrid-first, zero compatibility breakage:** never drop classical TLS 1.2+ / `X25519` / `curve25519-sha256` fallback until live telemetry proves 0% legacy breakage (except where an accepted closed-loop ADR mandates fail-closed PQ-only).
3. **Budget & adapter discipline:** zero new `AGENTS.md` `hr-*` rules, zero new model-visible skills (`SKILL_DESCRIPTION_WORD_BUDGET` untouched at 2584/2605), zero agent frontmatter edits (preserving byte-identical adapter stubs and `cto-interface-selector.test.sh`), and canonical `soleur:<domain>:<name>` IDs everywhere for `harness-parity-tree.test.ts`.
4. **Strict boundary isolation:** do not mutate `knowledge-base/legal/art30-reverification-triggers.yml` or upstream SHA-pinned `goSprinto` files in `plugins/soleur/skills/gdpr-gate/`.

---

## User-Brand Impact

Carried forward from `knowledge-base/project/brainstorms/archive/20261209-011221-2026-12-08-post-quantum-cryptography-brainstorm.md` (Epic `#13780`, reviewed by CPO/CLO/CTO):

- **If this lands broken, the user experiences:** (1) `soleur:engineering:infra:terraform-architect` generates Hetzner LUKS2 commands without explicit 256-bit effective cipher/key-size flags or Cloudflare configs that omit `tls_1_3 = "on"` / break legacy clients by prematurely forcing `min_tls_version = "1.3"`; (2) `soleur:engineering:review:security-sentinel` either misses HNDL asymmetric-wrapping/KEX gaps or churns compliant AES-256-GCM/SHA-256 code or advises hardcoding `ecdhCurve: "X25519MLKEM768"` on Node 20/22 LTS (crashing startup on OpenSSL 3.0); (3) `soleur:engineering:infra:infra-security` misreports OpenSSL < 3.5 local client errors as server PQC failures or leaks bearer tokens into argv; (4) `soleur:engineering:cto` fails to warn regulated Soleur users about FIPS 140-3 hybrid module boundaries or TLS ClientHello fragmentation on corporate middleboxes.
- **If this leaks, the user's data / workflow is exposed via:** Unprotected HNDL channels/escrow on newly designed infrastructure, premature unmeasured public PQC claims creating GDPR Art. 5 / FTC §5 legal exposure, or `infra-security` audit snippets leaking `CF_API_TOKEN_AUDIT` via `/proc/<pid>/cmdline`.
- **Brand-survival threshold:** `single-user incident` (`requires_cpo_signoff: true` — CPO brainstorm assessment carried forward from Epic `#13780`; `soleur:engineering:review:user-impact-reviewer` will run at `soleur:review` time).
- **Threshold decision (challengeable):** Rated `single-user incident` rather than `none` or `aggregate pattern` because a single misdirected agent recommendation (e.g., dropping classical TLS fallback, wiping a live volume with `luksFormat`, crashing Node 20/22 with an unsupported `ecdhCurve`, or publishing an unmeasured PQC claim) directly breaks or legally exposes a single user's production system.

---

## Target User Impact

- **Soleur users (Segment B founders, small engineering teams, and regulated/enterprise adopters):**
  - Receive consistent, non-jargon-bloated hybrid PQC defaults from day one whenever `soleur:engineering:infra:platform-strategist`, `soleur:engineering:infra:terraform-architect`, `soleur:engineering:infra:infra-security`, `soleur:engineering:review:security-sentinel`, or `soleur:engineering:cto` are invoked — without coupling their repositories to Soleur's internal `scripts/encryption-posture-ledger.json` or Hetzner stack.
  - Protected against wasteful rewrites of already Grover-safe AES-256 / SHA-256 systems, startup crashes on Node 20/22 LTS (`ecdhCurve`), broken legacy webhook/browser clients (classical fallback preserved), and silent FIPS 140-3 / middlebox pitfalls during PQC rollout.
- **Soleur (`jikig-ai/soleur`) engineering & infra workflows:**
  - Closes the alignment gap between W2.1 skills (`soleur:plan`, `soleur:deepen-plan`, `soleur:review`, `soleur:preflight`, `soleur:deploy`) and the 5 specialist agents those skills invoke, ensuring strategy briefs, HCL generation, live Cloudflare/TLS audits, security reviews, and CTO technical rulings speak one unified ADR-343 vocabulary.

---

## Non-Goals

- **Zero public PQC claims:** No edits to `docs/legal/`, `plugins/soleur/docs/pages/legal/`, marketing pages, `README.md`, `llms.txt`, or in-app UI copy (tracked in `#13776` / `#13779`).
- **Zero runtime infrastructure, HCL, or application crypto mutations:** This PR updates plugin agent definitions and adds a plugin test suite only; live infrastructure changes belong to Waves 1 and 3 (`#13768`–`#13772`, `#13778`).
- **Zero `AGENTS.md`, `AGENTS.rules.md`, or model-visible skill changes:** No new `hr-*` rule, no new skill, and no edits to any `SKILL.md` `description:` or body.
- **Zero agent frontmatter or harness-adapter regeneration:** Frontmatter (`name`, `description`, `model`) stays byte-identical on all 5 agents so `.grok/agents/`, `plugins/soleur/cursor/agents/`, `plugins/soleur/opencode/agents/`, and `plugins/soleur/.claude-plugin/agents.manifest.json` need zero changes.
- **Zero mutations to forbidden governance/vendored files:** `knowledge-base/legal/art30-reverification-triggers.yml` and upstream SHA-pinned `goSprinto` files in `plugins/soleur/skills/gdpr-gate/` are untouched.

---

## Stack Skills

- `soleur:typescript-node` (applies to Bun TypeScript regression tests in `plugins/soleur/test/pqc-agents.test.ts`)

---

## Research Insights

### Premise Validation (Phase 0.6)

- **Blocker `#13767` (W0.1 PQC ADR & ledger contract):** Verified **CLOSED** (merged via PR `#13766`). `ADR-343` exists at `knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md` (`status: accepted`). Wave 1 (`#13768`, `#13770`, `#13771`, `#13772`) and Wave 2.1 (`#13773`, PR `#14211`) are all **CLOSED**.
- **Collision pre-check (`collision-precheck.sh 13774`):** Returned `prs=14244 foreign=none`. Verified via `gh pr view 14244` that PR `#14244` is our own draft branch (`headRefName: feat-one-shot-13774-pqc-agents`, `isDraft: true`, `files: []`). Zero foreign collisions.
- **Vocabulary check (`knowledge-base/project/glossary.md`):** Grepped for `pqc|quantum|hndl|encryption|luks` — zero conflicting glossary entries. Canonical terminology is settled by accepted `ADR-343` and W2.1 `plugins/soleur/skills/plan/references/pqc-posture-defaults.md` + `plugins/soleur/skills/review/references/pqc-review-rubric.md`.
- **Target files & live repo constraints verified on `origin/main`:**
  - `plugins/soleur/agents/engineering/infra/platform-strategist.md` (109 lines): §2 `### 2. Encryption Posture — Declared Before HCL Exists` (lines 25–54) already covers ADR-140 at-rest/in-transit posture and links ADR-140 via `../../../../../knowledge-base/engineering/architecture/decisions/ADR-140-encryption-posture-as-a-design-time-default.md`.
  - `plugins/soleur/agents/engineering/infra/terraform-architect.md` (173 lines): `### AWS Requirements` (lines 31–39), `### Hetzner/Cloudflare Encryption Requirements` (lines 40–98), `## Review Protocol` (lines 99–112), `## Scope` (lines 143–154, pinned by `provider-skills.test.ts:3058`). Live repo precedents verified:
    - `apps/web-platform/infra/cloudflare-settings.tf:14-53` (`cloudflare/cloudflare` v4.52.7 `cloudflare_zone_settings_override`: `min_tls_version = "1.2"`, `tls_1_3 = "on"`, `zero_rtt = "off"`, `always_use_https = "off"`).
    - `apps/web-platform/infra/cloud-init-registry.yml:2477` and `apps/web-platform/infra/workspaces-cutover.sh:2632`: `cryptsetup luksFormat --type luks2 --cipher aes-xts-plain64 --key-size 512 --key-file - "$DEV"` (with `--batch-mode` in non-interactive cloud-init).
  - `plugins/soleur/agents/engineering/infra/infra-security.md` (152 lines): `## Audit Protocol` (lines 26–106) with severity list (lines 30–36), MCP checks (lines 38–42), `CF_API_TOKEN_AUDIT` `cf()` block (lines 51–86), and CLI checks (lines 98–104). Tracked in `scripts/lib/test-affected-paths.sh:2180` for `tests/scripts/argv-bearer-sweep` S7 (bearer tokens must stay on `cf()` stdin config, never argv).
  - `plugins/soleur/agents/engineering/review/security-sentinel.md` (171 lines): `## Core Security Scanning Protocol` (lines 11–54), `## Security Requirements Checklist` (lines 55–75), `## Multi-org / Workspace Boundary Checklist (R1–R6)` (lines 106–171). Paired with W2.1 `plugins/soleur/skills/review/references/pqc-review-rubric.md`.
  - `plugins/soleur/agents/engineering/cto.md` (98 lines): `## Interface selector` (lines 13–21), `## Domain Leader Interface` (`### 1. Assess` lines 26–44, `### 2. Recommend` lines 45–54, `### 3. Sharp Edges` lines 55–61), `## Rule interface` (lines 62–76), `## Own the epic interface` (lines 77–98). Guarded by `plugins/soleur/test/cto-interface-selector.test.sh` (frontmatter byte-identical, every existing non-blank body line preserved verbatim, zero `plugins/soleur/` paths inside selector/Rule/Own-the-epic sections) and `plugins/soleur/test/components.test.ts` Class R checks.
- **Adapter & test suite verification:**
  - `bun plugins/soleur/scripts/sync-opencode-adapter.ts --check` -> `opencode-adapter ok`
  - `bun plugins/soleur/scripts/sync-grok-agent-compat.ts --check` -> exit `0`
  - `bun plugins/soleur/scripts/sync-cursor-name-map.ts --check` -> `cursor-name-map ok`
  - `bun test plugins/soleur/test/agent-originality.test.ts` -> 5 pass, 0 fail (baseline max similarity 40.81% on `functional-discovery <-> agent-finder`)
  - `bash plugins/soleur/test/c4-count-parity.test.sh` -> Passed: 13, Failed: 0

### Property List & Cut List (Phase 0.6b — Mechanism Minimality Gate)

**Property List (discrete observable outcomes):**

1. **P1 (`platform-strategist.md` §2):** Strategy briefs produced before HCL exists evaluate HNDL horizon (Mosca's inequality), apply ADR-343 3-class triage (Class A >=256-bit anti-churn, Class B hybrid PQC KEX with classical fallback, Class C crypto-agility), enforce owned vs. `vendor-blocked` exception polarity, and keep `disclosed_as: "not-publicly-claimed"` until live measurement + `soleur:legal:clo` sign-off.
2. **P2 (`terraform-architect.md`):** Generated Hetzner LUKS2 commands explicitly pin `--type luks2 --cipher aes-xts-plain64 --key-size 512` (preserving the `blkid` discriminator guard), Cloudflare/LB configs require `min_tls_version = "1.2"` + `tls_1_3 = "on"` (plus `zero_rtt = "off"` replay awareness, v4 `cloudflare_zone_settings_override` + v5 `cloudflare_zone_setting` note, and TLS 1.3-capable AWS/LB policies without breaking classical fallback), and reviews flag long-lived (10–15yr) classical certs lacking automated rotation.
3. **P3 (`infra-security.md`):** Live CLI audits inspect negotiated TLS 1.3 hybrid PQ KEX via `openssl s_client -connect <domain>:443 -servername <domain> -tls1_3 -groups X25519MLKEM768:X25519 </dev/null` (with OpenSSL < 3.5 graceful fallback and pre-`Verify return code: 0 (ok)` parse boundary), and MCP / `cf()` API audits inspect `min_tls_version`, `tls_1_3`, and `0rtt` without introducing argv bearer tokens.
4. **P4 (`security-sentinel.md`):** Security reviews carry a crisp PQC & crypto-agility checklist flagging classical-only long-lived asymmetric wrapping (`RSA-OAEP`, raw `X25519`, classical `age`), 128-bit symmetric keys on new stores, classical-only KEX pins (while avoiding the Node 20/22 `ecdhCurve` startup-crash trap), unversioned custom crypto envelopes, and premature public PQC claims, while explicitly forbidding churn on already Grover-safe AES-256-GCM / LUKS2 AES-256-XTS / SHA-256.
5. **P5 (`cto.md`):** CTO assessments and rulings codify the hybrid-first mandate (never strip classical TLS/SSH fallback until telemetry proves 0% legacy breakage, except under an accepted closed-loop ADR) and FIPS 140-3 + TLS ClientHello middlebox interoperability checks for Soleur users, using strictly additive lines that preserve every existing `cto.md` line and frontmatter byte-for-byte.
6. **P6 (Test & repo-guard integrity):** `plugins/soleur/test/pqc-agents.test.ts`, `components.test.ts`, `cto-interface-selector.test.sh`, `harness-parity-tree.test.ts`, `agent-originality.test.ts`, `agent-registry.test.ts`, `docs-agents-data.test.ts`, `provider-skills.test.ts`, all 3 adapter `--check` scripts, `plugin-root-anchoring.test.ts`, `argv-bearer-sweep`, and `markdown-lint.sh` all pass cleanly.

**Cut List (mechanisms cut before implementation):**

- Editing agent YAML `description:` frontmatter and regenerating 16+ `.grok/agents/`, `cursor/agents/`, `opencode/agents/`, and `agents.manifest.json` files -> buys zero behavioral improvement (all stubs delegate to the canonical body via `Read`) while violating `cto-interface-selector.test.sh` `frontmatter-differs` -> **cut** (CTO ruling Item 2).
- Adding a separate reference `.md` file under `plugins/soleur/agents/` -> forbidden by `harness-parity-tree.test.ts` (`EXPECTED_SOLEUR_AGENT_COUNT` = 67; "every `.md` under `plugins/soleur/agents/` loads as a Claude subagent; agent-owned reference text belongs in the agent body") -> **cut**.
- Adding a standalone `.test.sh` for agent PQC assertions -> would require 4-file shard/duration/affected-paths manifest churn -> **already covered** by Bun auto-discovery in `plugins/soleur/test/pqc-agents.test.ts` (CTO ruling Item 4).
- Adding a new `AGENTS.md` rule or model-visible PQC skill -> forbidden by Epic `#13780`, `ADR-343` §4, and `SKILL_DESCRIPTION_WORD_BUDGET` -> **cut**.

---

## Architecture Decision (ADR/C4)

- **ADR:** Governed by accepted `ADR-343` (`knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md`, §1–§4) and `ADR-140`. This PR implements W2.2 directly under ADR-343 with zero architectural divergence — no new ADR is required.
- **C4 views:** **No C4 model edit required.** No new actor, external system, container, skill, or agent is added (`EXPECTED_SOLEUR_AGENT_COUNT` stays 67; `bash plugins/soleur/test/c4-count-parity.test.sh` verified `Passed: 13, Failed: 0`).

---

## Open Code-Review Overlap

Queried 200 open `code-review` issues against all 5 target agent file paths (Phase 1.7.5):

- **None** (0 matching open `code-review` issues).

---

## Files to Modify

### Files to Edit

1. `plugins/soleur/agents/engineering/infra/platform-strategist.md` — Extend §2 (`### 2. Encryption Posture — Declared Before HCL Exists`) with HNDL horizon (Mosca's inequality), ADR-343 3-class triage + anti-churn, hybrid PQC KEX defaults preserving classical fallback, crypto-agility, owned vs. `vendor-blocked` polarity, `disclosed_as: "not-publicly-claimed"`, external user-repo boundary, and ADR-343 link. Frontmatter untouched.
2. `plugins/soleur/agents/engineering/infra/terraform-architect.md` — Update `### AWS Requirements`, `### Hetzner/Cloudflare Encryption Requirements`, and `## Review Protocol` to pin `cryptsetup luksFormat --type luks2 --cipher aes-xts-plain64 --key-size 512`, require Cloudflare/LB `min_tls_version` (`"1.2"` floor preserving classical fallback) + `tls_1_3 = "on"` (with `zero_rtt = "off"` note and v4 `cloudflare_zone_settings_override` / v5 `cloudflare_zone_setting` syntax), and flag long-lived (10–15yr) classical certs without automated rotation. Frontmatter and §Scope untouched.
3. `plugins/soleur/agents/engineering/infra/infra-security.md` — Update `## Audit Protocol` (severity rubric, MCP checks, `CF_API_TOKEN_AUDIT` `cf()` API snippet, and CLI checks) to inspect negotiated TLS 1.3 hybrid PQ KEX via `openssl s_client -connect <domain>:443 -servername <domain> -tls1_3 -groups X25519MLKEM768:X25519 </dev/null` (with OpenSSL < 3.5 graceful fallback + pre-`Verify return code: 0 (ok)` parse boundary) and Cloudflare zone `min_tls_version` / `tls_1_3` / `0rtt` settings. Frontmatter untouched; zero argv bearer tokens.
4. `plugins/soleur/agents/engineering/review/security-sentinel.md` — Add a concise `## Post-Quantum Cryptography & Crypto-Agility Checklist` (cross-referencing `pqc-review-rubric.md` and ADR-343) flagging classical-only long-lived asymmetric wrapping (`RSA-OAEP`, raw `X25519`, classical `age`), 128-bit symmetric keys on new stores, classical-only KEX pins (noting the Node 20/22 LTS `ecdhCurve` compatibility trap), unversioned custom crypto envelopes, and premature public PQC claims, while explicitly forbidding churn on already-safe AES-256-GCM / LUKS2 AES-256-XTS / SHA-256. Frontmatter untouched.
5. `plugins/soleur/agents/engineering/cto.md` — Strictly additive bullets under `## Domain Leader Interface` (`### 1. Assess` + `### 3. Sharp Edges`) and one additive bullet at the end of `## Rule interface` codifying the hybrid-first mandate (never strip classical TLS/SSH fallback until telemetry proves 0% legacy breakage, except under an accepted closed-loop ADR), FIPS 140-3 hybrid module boundary & TLS ClientHello MTU/middlebox interoperability checks for Soleur users, anti-symmetric-churn rule, and `soleur:legal:clo` claimability boundary. Frontmatter and every existing body line preserved byte-for-byte; zero `plugins/soleur/` strings in selector/Rule/Own-the-epic sections.

### Files to Create

1. `plugins/soleur/test/pqc-agents.test.ts` — Auto-discovered Bun unit/regression test suite verifying all 5 updated agent bodies against their ADR-343 / `#13774` PQC contracts, anti-churn and classical-fallback invariants, OpenSSL < 3.5 fallback & Node 20/22 `ecdhCurve` compatibility caveats, `infra-security.md` stdin-config bearer safety, and positive/negative mutation self-tests (zero `.github/workflows/` path references, so zero `workflow-consumer-census.tsv` edits needed).

---

## Technical Approach

### Shared Authoring Rules Across All 5 Agents

- **Concise, non-jargon-bloated prose:** Add ~25–45 crisp, actionable lines per agent (total ~220–260 changed lines across 6 files, matching `#13774`'s `Fix-Size: 240 lines / 6 files`).
- **Role-tailored wording (anti-duplication for `agent-originality.test.ts`):** Do NOT copy-paste shared boilerplate blocks across agents; frame each addition in that agent's native operational lens (strategy decision axes vs. HCL/cryptsetup generation vs. live CLI/API probing vs. code-review findings vs. CTO compatibility governance).
- **Canonical component IDs (`harness-parity-tree.test.ts`):** Always write canonical IDs (`soleur:plan`, `soleur:deepen-plan`, `soleur:preflight`, `soleur:review`, `soleur:engineering:cto`, `soleur:engineering:infra:platform-strategist`, `soleur:engineering:infra:terraform-architect`, `soleur:engineering:infra:infra-security`, `soleur:engineering:review:security-sentinel`, `soleur:legal:clo`) — never bare agent leaf names or slash forms.
- **Byte-identical frontmatter:** Do NOT edit lines 1–5 of any of the 5 agent files (keeps `.grok/agents/`, `cursor/agents/`, `opencode/agents/`, `agents.manifest.json`, `docs-agents-data.test.ts`, and `cto-interface-selector.test.sh` 100% green).
- **Markdown hygiene (`scripts/markdown-lint.sh`):** Blank lines around all lists and fenced code blocks (`MD032`, `MD031`), no spaces inside backtick spans (`MD038`).

### Per-Agent Specification

#### 1. `plugins/soleur/agents/engineering/infra/platform-strategist.md` (§2, lines 25–54)

Insert the PQC strategy axis inside `### 2. Encryption Posture — Declared Before HCL Exists` (right before the closing ADR-140 paragraph at line 49, updating line 49–53 to link both ADR-140 and ADR-343 and note the external user-repo boundary):

- **HNDL horizon & three-class triage (before HCL exists):**
  - Apply Mosca's inequality (`data_sensitivity_lifetime + migration_time > CRQC_horizon`): whenever true (or unknown for regulated, customer, or credential payloads), **Class B** asymmetric key exchange and offline escrow MUST default to NIST FIPS 203 hybrid PQC (`TLS 1.3 + X25519MLKEM768`, OpenSSH `mlkem768x25519-sha256` on 9.9+/10.0+ or `sntrup761x25519-sha512@openssh.com` on 9.0+, and `age1pq1...` for offline recovery escrow) while **preserving classical TLS 1.2+ / SSH fallback** for external peers unless an accepted closed-loop ADR mandates PQ-only.
  - **Class A (>=256-bit symmetric & SHA-256):** verify and pin (`AES-256-GCM`, `ChaCha20-Poly1305`, LUKS2 `aes-xts-plain64 --key-size 512`, `SHA-256`) — already Grover-resistant (~128-bit PQ security); **do NOT propose churning compliant Class A stores.**
  - **Class C (signatures & PKI):** non-HNDL for short-lived auth/signing tokens; require **crypto-agility** (versioned envelopes with explicit algorithm IDs and short-lived automated cert rotation) and flag 10+ year archival durability requirements (e.g., legal/CLA timestamps) separately for NIST FIPS 204/205 (`ML-DSA` / `SLH-DSA`) migration planning.
- **Exception polarity & claimability:**
  - Owned `classical-exception` channels require a `pqc_exception` (`<= 90` days + `tracking_issue`); external `vendor-blocked` peers carry concrete `pqc_evidence` and **never** a `pqc_exception`.
  - Default `disclosed_as: "not-publicly-claimed"` everywhere — zero public PQC claims before live `production-image` measurement and `soleur:legal:clo` + human-principal sign-off.
- **Cross-links & boundary:** Link [ADR-343](../../../../../../knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md) alongside ADR-140, and note that `scripts/encryption-posture-ledger.json` applies inside `jikig-ai/soleur` while external Soleur user repositories apply the same strategy axes generically without requiring Soleur's internal ledger.

#### 2. `plugins/soleur/agents/engineering/infra/terraform-architect.md` (lines 31–112)

1. **Under `### AWS Requirements` (lines 31–39):** Add one bullet requiring TLS 1.3-capable load balancer listener security policies (e.g., `ELBSecurityPolicy-TLS13-1-2-PQ-2025-09` where available or `ELBSecurityPolicy-TLS13-1-2-2021-06`, preserving TLS 1.2+ fallback until 0% legacy telemetry) rather than TLS 1.2-only caps.
2. **Under `### Hetzner/Cloudflare Encryption Requirements` (lines 40–98):**
   - **Step 3 of the four-part LUKS apparatus (line 55):** Pin the exact Class A Grover-safe invocation:
     `cryptsetup luksFormat --type luks2 --cipher aes-xts-plain64 --key-size 512 --key-file - "$DEV"` (adding `--batch-mode` in non-interactive cloud-init; 512-bit XTS = 256-bit effective AES-XTS key, ~128-bit PQ security) and reject explicit weak cipher/key-size flags (`aes-cbc-*`, `--key-size 256` for XTS, or `--type luks1`). Preserve the `blkid -o value -s TYPE "$DEV"` guard verbatim.
   - **Add a Cloudflare & Load-Balancer TLS/PQC subsection bullet right after the R2 bullet (after line 91):**
     - Require explicit TLS pinning in Cloudflare Terraform: on `cloudflare/cloudflare` v4 (`cloudflare_zone_settings_override`), set `min_tls_version = "1.2"` (preserving classical fallback for legacy webhooks/clients; never `"1.0"`/`"1.1"`, and do not raise to `"1.3"` unless live telemetry confirms 0% legacy breakage), `tls_1_3 = "on"` (guarantees Cloudflare's automatic hybrid `X25519MLKEM768` KEX cannot drift off), and `zero_rtt = "off"` on POST/webhook zones to prevent 0-RTT replay. On `cloudflare/cloudflare` v5, emit equivalent per-setting `cloudflare_zone_setting` resources (`setting_id = "min_tls_version"`, `"tls_1_3"`, `"0rtt"`).
     - Keep `disclosed_as: "not-publicly-claimed"` on new ledger rows until live measurement + `soleur:legal:clo` attestation. Link [ADR-343](../../../../../../knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md) alongside ADR-140 at line 96.
   - **Long-lived (10–15yr) classical certs:** Add a concrete requirement flagging `tls_self_signed_cert`, `tls_locally_signed_cert`, Cloudflare Origin CA certs, or private PKI with `validity_period_hours` spanning 10–15 years (e.g., `>= 87600` hours) without an automated rotation path (ACME, cert-manager, or Terraform `time_rotating` + `create_before_destroy`) or a tracked crypto-agile rotation plan.
3. **Under `## Review Protocol` (lines 105–107):**
   - **High:** add Cloudflare/LB configs omitting `tls_1_3 = "on"`, setting `min_tls_version` below `"1.2"`, or capping listeners at TLS 1.2; `cryptsetup luksFormat` omitting `--type luks2 --cipher aes-xts-plain64 --key-size 512` or using weak LUKS ciphers/key sizes.
   - **Medium:** add long-lived (10–15yr) classical certificates (`tls_self_signed_cert` / Origin CA / private PKI) lacking an automated rotation path or crypto-agile migration plan.
4. **Preserve `## Scope` (lines 143–154) verbatim** (`provider-skills.test.ts:3058`).

#### 3. `plugins/soleur/agents/engineering/infra/infra-security.md` (lines 26–106)

1. **Under `## Audit Protocol` severity bands (lines 30–36):**
   - **High:** add `min_tls_version` below `"1.2"` (TLS 1.0/1.1 permitted) or `tls_1_3` set to `"off"` (blocks TLS 1.3 and hybrid `X25519MLKEM768` KEX).
   - **Medium:** add classical-only TLS 1.3 KEX negotiation (`X25519`/`P-256` when client offered `X25519MLKEM768`) on an owned edge/origin (HNDL exposure; classify third-party origins honestly as `vendor-blocked` rather than false-alarming), and `0rtt = "on"` on POST/webhook zones where replay safety is unverified.
2. **Under `**MCP checks**` (lines 38–42):** Add `min_tls_version`, `tls_1_3`, and `0rtt` alongside SSL mode, Always Use HTTPS, HSTS, security headers, DNS records, and DNSSEC status.
3. **Under `**API token checks**` (lines 62–64):** Add a targeted read-only TLS/PQC filter using the existing `cf()` stdin-config helper (NEVER passing `$TOKEN` in `curl` argv, keeping `tests/scripts/argv-bearer-sweep` S7 100% green):

   ```bash
   # TLS / Hybrid PQC Zone Settings (expect min_tls_version >= "1.2", tls_1_3 == "on", 0rtt == "off" on webhook zones)
   cf "$BASE/zones/$ZONE_ID/settings" | jq '.result[] | select(.id == "min_tls_version" or .id == "tls_1_3" or .id == "0rtt") | {id, value}'
   ```

4. **Under `**CLI checks**` (lines 98–104):**
   - Add hybrid TLS 1.3 PQ KEX inspection:
     - `openssl s_client -connect <domain>:443 -servername <domain> -tls1_3 -groups X25519MLKEM768:X25519 </dev/null` — inspects negotiated TLS 1.3 group (`Negotiated TLS1.3 group: X25519MLKEM768` or `Server/Peer Temp Key:`).
   - Add two compact operational caveats directly beneath the CLI list:
     - **OpenSSL version check & graceful fallback:** `X25519MLKEM768` requires OpenSSL 3.5+ / 4.x (`openssl version`). On OpenSSL < 3.5 (e.g., OpenSSL 3.0 on Ubuntu 24.04) or macOS LibreSSL, `-groups X25519MLKEM768:X25519` fails locally with an unrecognized group error — do **not** misreport that as a server lacking PQC; fall back to `openssl s_client -connect <domain>:443 -servername <domain> -tls1_3 </dev/null` to verify TLS 1.3 + certificate chain and report PQC KEX as `unverified (local OpenSSL < 3.5)` (or probe via Go >= 1.24/1.25).
     - **Handshake parse boundary:** Parse `Protocol : TLSv1.3` and `Negotiated TLS1.3 group:` strictly **before** the first `Verify return code: 0 (ok)` line so post-handshake server application data on OpenSSL 4.x cannot spoof a hybrid group line. Never claim public PQC posture from a single CLI probe (ADR-343 C1–C6 requires live `production-image` evidence + `soleur:legal:clo` attestation).

#### 4. `plugins/soleur/agents/engineering/review/security-sentinel.md` (lines 55–76)

Add a dedicated `## Post-Quantum Cryptography & Crypto-Agility Checklist` section right after `## Security Requirements Checklist` (before `## Reporting Protocol`, lines 75–76) aligned with `ADR-343` and W2.1's `pqc-review-rubric.md`:

- **Flag (High / Medium — HNDL & weak crypto):**
  - **Classical-only long-lived asymmetric wrapping/encapsulation:** `RSA-OAEP`, static/raw `X25519` ECDH key wrapping, or classical `age` (`age1...`) for long-lived/offline escrow instead of NIST FIPS 203 hybrid `age1pq1...` (ML-KEM-768+X25519 HPKE) or a versioned crypto-agile envelope.
  - **128-bit symmetric keys & weak hashes on new stores/envelopes:** `AES-128-*`, `DES`, `3DES`, `RC4`, and cryptographic `MD5` / auth-KDF-signing `SHA-1` (allow legacy read-only decrypt paths for existing ciphertexts and protocol-mandated non-crypto SHA-1 such as Git object IDs / RFC 4122 UUIDv5 or external protocol HMAC-SHA1 like Twilio/TOTP).
  - **Classical-only KEX pins & TLS 1.3 caps:** `maxVersion: "TLSv1.2"`, hardcoded classical-only `ecdhCurve` lists, or OpenSSH `KexAlgorithms` omitting `mlkem768x25519-sha256` / `sntrup761x25519-sha512@openssh.com` (or stripping them via `-alg1,alg2`). **Node 20/22 LTS compatibility caveat:** never advise hardcoding bare `ecdhCurve: "X25519MLKEM768"` on Node 20/22 LTS (OpenSSL 3.0 throws at startup); recommend omitting `ecdhCurve` or using `"auto"` so OpenSSL 3.0 stays safe while OpenSSL 3.5+ negotiates `X25519MLKEM768`.
  - **Unversioned custom crypto/BYOK envelopes:** any custom key-wrapping or BYOK ciphertext lacking an explicit magic/version + algorithm ID header that enables non-breaking ML-KEM hybrid upgrades.
  - **Dropped classical fallback & premature public PQC claims:** flag removing classical TLS 1.2+ / `X25519` / `curve25519-sha256` fallback on external/user-facing paths without an accepted closed-loop ADR, and block any PR adding public PQC claims to legal docs, trust pages, marketing copy, `README.md`, `llms.txt`, or UI without live `production-image` measurement + `soleur:legal:clo` and human-principal sign-off (`disclosed_as` must remain `"not-publicly-claimed"`).
- **Explicit Anti-Churn Rule (Class A — Do NOT Flag or Rewrite):**
  - Explicitly forbid churning already-compliant `AES-256-GCM`, `ChaCha20-Poly1305`, LUKS2 `aes-xts-plain64 --key-size 512` (256-bit effective XTS key), `SHA-256`, `HKDF-SHA256`, and `HMAC-SHA256`. These already provide ~128-bit post-quantum Grover security with no HNDL exposure; verify and pin rather than rewriting working code.

#### 5. `plugins/soleur/agents/engineering/cto.md` (strictly additive — zero modified existing lines!)

**Invariant guard:** `plugins/soleur/test/cto-interface-selector.test.sh` requires byte-identical frontmatter, every existing non-blank body line preserved verbatim, and zero `plugins/soleur/` strings in `## Interface selector`, `## Rule interface`, or `## Own the epic interface`.

Make **only** these three additive insertions:

1. **Append 2 bullets to `### 1. Assess` (after line 35, before `#### Capability Gaps`):**
   - **Hybrid-first PQC mandate (ADR-343):** Default Class B key exchange and escrow to NIST FIPS 203 hybrids (`TLS 1.3 + X25519MLKEM768`, OpenSSH `mlkem768x25519-sha256` / `sntrup761x25519-sha512@openssh.com`, `age1pq1...`) while **preserving classical TLS 1.2+ / `X25519` / `curve25519-sha256` fallback**. Never authorize stripping classical fallback on external or user-facing paths (browsers, user webhooks, BYOK callers, Terraform Go SSH) until live telemetry proves 0% legacy breakage — the sole exception is a Soleur-controlled closed loop backed by an accepted ADR. Reject churn on already Grover-safe Class A primitives (`AES-256-GCM`, LUKS2 `aes-xts-plain64 --key-size 512`, `SHA-256`).
   - **FIPS 140-3 & middlebox interoperability check (for Soleur users):** Before approving PQC rollout on regulated or enterprise user stacks, assess (1) **FIPS 140-3 module boundary** — hybrid KEX satisfies NIST SP 800-56C Rev. 2 / FIPS 140-3 IG C.G only when at least one approved component (e.g., FIPS-validated ECDH P-256/P-384 or a validated FIPS 203 ML-KEM module, such as `SecP256r1MLKEM768`) runs inside a FIPS-validated boundary; unvalidated PQ libraries or non-FIPS `X25519`-only hybrids can break FedRAMP/FIPS audits; and (2) **TLS ClientHello fragmentation & middlebox intolerance** — `X25519MLKEM768` adds ~1,184 bytes to the TLS 1.3 ClientHello, pushing it past a single ~1,460-byte TCP segment; verify legacy firewalls, corporate proxies, and DPI middleboxes do not reset multi-packet ClientHellos before enforcing hybrid-only, keeping classical fallback and handshake telemetry active during rollout.
2. **Append 1 bullet to `### 3. Sharp Edges` (after line 60, before `## Rule interface`):**
   - Never approve public PQC security claims in legal docs, trust pages, marketing copy, `README.md`, `llms.txt`, or UI from static config or CI-runner probes alone: public PQC claims require live `production-image` measurements satisfying ADR-343 C1–C6 plus `soleur:legal:clo` and human-principal sign-off (`disclosed_as: "not-publicly-claimed"` until then).
3. **Append 1 bullet to `## Rule interface` (after line 75, before `## Own the epic interface`; zero `plugins/soleur/` paths):**
   - **PQC compatibility rulings.** When ruling on a TLS/SSH/crypto fork, uphold the hybrid-first mandate (never drop classical fallback without 0% legacy breakage telemetry or an accepted closed-loop ADR), reject Class A symmetric/SHA-256 churn, check FIPS 140-3 and ClientHello middlebox boundaries for user-facing stacks, and route any public PQC wording to `soleur:legal:clo`.

#### 6. `plugins/soleur/test/pqc-agents.test.ts` (New Bun Regression Test Suite)

Create a focused, fast Bun test suite (auto-discovered by `bun test plugins/soleur/test/`, zero `.github/workflows/` strings so zero `workflow-consumer-census.tsv` churn) that verifies:

1. **Population & non-vacuity floor:** Reads all 5 exact agent files (`platform-strategist.md`, `terraform-architect.md`, `infra-security.md`, `security-sentinel.md`, `cto.md`) via `parseComponent()` and verifies all 5 exist and have non-empty bodies.
2. **Per-agent contract assertions (stripped of HTML comments so commented-out text cannot pass):**
   - `platform-strategist.md`: HNDL / Mosca's inequality, `X25519MLKEM768`, `mlkem768x25519-sha256` + `sntrup761x25519`, `age1pq1`, anti-churn for Class A (`AES-256` / `SHA-256`), owned vs. `vendor-blocked` polarity, `not-publicly-claimed`, and ADR-343 reference.
   - `terraform-architect.md`: exact LUKS2 pin (`--type luks2 --cipher aes-xts-plain64 --key-size 512`), Cloudflare `min_tls_version` (`"1.2"`) + `tls_1_3 = "on"` (v4 `cloudflare_zone_settings_override` + v5 `cloudflare_zone_setting` note), long-lived 10–15yr classical cert rotation check, and preserved `soleur:provider-skills` Scope sentence.
   - `infra-security.md`: `openssl s_client` with `-groups X25519MLKEM768:X25519`, OpenSSL < 3.5 fallback caveat, `Verify return code: 0 (ok)` parse boundary, `min_tls_version` + `tls_1_3` MCP/API checks, and **negative security assertion** confirming zero `curl` lines pass `Authorization: Bearer` in argv (all API calls route through `cf()`).
   - `security-sentinel.md`: flags `RSA-OAEP`, raw `X25519`, classical `age`, 128-bit symmetric keys (`AES-128`), classical-only KEX pins, unversioned custom crypto envelopes, Node 20/22 LTS `ecdhCurve` compatibility caveat, explicit anti-churn ban for `AES-256-GCM` / LUKS2 `aes-xts-plain64` / `SHA-256`, and `not-publicly-claimed` / `soleur:legal:clo` claimability gate.
   - `cto.md`: hybrid-first mandate (preserve classical TLS/SSH fallback until 0% legacy breakage telemetry), FIPS 140-3 module boundary (`SecP256r1MLKEM768` / SP 800-56C / IG C.G), TLS ClientHello MTU/middlebox fragmentation check, anti-churn Class A rule, and `soleur:legal:clo` claimability routing.
3. **Self-test / mutation controls (ADR-193):** Export/invoke the validation helper against mutated in-memory agent bodies (e.g., removing `--key-size 512`, dropping `X25519MLKEM768`, introducing an argv `Authorization: Bearer` `curl` call, or wrapping a required clause inside an HTML comment) and assert every mutant fails with its specific missing contract reason.

---

## Guard Contract

### Guard 1 — Engineering & Infra Agents PQC Contract Suite (`plugins/soleur/test/pqc-agents.test.ts`)

**Property.** Every one of the 5 PQC-governed engineering/infra agent definitions (`platform-strategist.md`, `terraform-architect.md`, `infra-security.md`, `security-sentinel.md`, `cto.md`) carries its live (non-commented) ADR-343 hybrid PQC defaults, HNDL triage, anti-symmetric-churn rule, compatibility caveats, and zero-argv-bearer discipline.

**Assembly.** `plugins/soleur/agents/engineering/{infra/{platform-strategist,terraform-architect,infra-security},review/security-sentinel,cto}.md` -> parsed by `parseComponent()` in `plugins/soleur/test/helpers.ts` -> validated by `evaluatePqcAgentContracts()` in `plugins/soleur/test/pqc-agents.test.ts` (auto-discovered by `bun test plugins/soleur/test/`), alongside repo-wide `components.test.ts`, `cto-interface-selector.test.sh`, `harness-parity-tree.test.ts`, `agent-originality.test.ts`, and `argv-bearer-sweep`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Empty or shrink the target-agent map below 5 agents (dispatch vacuity) | RED (population floor `=== 5` fails) |
| 2 | Delete `--key-size 512` from `terraform-architect.md` or wrap `X25519MLKEM768` in an HTML comment in `platform-strategist.md` | RED (`evaluatePqcAgentContracts()` reports the exact missing contract anchor) |
| 3 | Leave the first 4 agents compliant and delete the FIPS 140-3 / middlebox check from the 5th agent (`cto.md`) | RED (proves checks evaluate all 5 agents, never stop after the first compliant member) |
| 4 | Inject `curl -H "Authorization: Bearer $TOKEN"` into `infra-security.md` | RED (argv-bearer negative assertion fails immediately) |

---

## Observability

```yaml
liveness_signal:
  what: "Agent PQC contract assertions, CTO interface selector invariants, harness parity census, agent originality scorer, and adapter drift checks pass on every PR"
  cadence: "Every pull request via GitHub Actions required `test` and `guards-ruleset` checks"
  alert_target: "PR merge block (required status check failure)"
  configured_in: ".github/workflows/ci.yml (`test`, `guards-ruleset`) and `plugins/soleur/test/pqc-agents.test.ts`"
error_reporting:
  destination: "stderr + non-zero exit codes from Bun (`bun test`), bash (`cto-interface-selector.test.sh`), and adapter sync `--check` scripts"
  fail_loud: "Each failing agent contract test prints the exact agent path and missing/violated PQC invariant; adapter sync scripts print the exact drifted stub path and exit 1"
failure_modes:
  - mode: "Agent body loses an ADR-343 hybrid PQC default, LUKS2 pin, or anti-churn rule"
    detection: "bun test plugins/soleur/test/pqc-agents.test.ts"
    alert_route: "CI `test` required check failure"
  - mode: "Edit to `cto.md` mutates frontmatter or an existing body line"
    detection: "bash plugins/soleur/test/cto-interface-selector.test.sh"
    alert_route: "CI `test` required check failure"
  - mode: "Agent prose introduces a non-canonical skill/agent id or high cross-agent body duplication"
    detection: "bun test plugins/soleur/test/harness-parity-tree.test.ts plugins/soleur/test/agent-originality.test.ts"
    alert_route: "CI `test` required check failure"
  - mode: "Frontmatter drift desyncs Grok, Cursor, or OpenCode adapter stubs"
    detection: "bun plugins/soleur/scripts/sync-opencode-adapter.ts --check && bun plugins/soleur/scripts/sync-cursor-name-map.ts --check && bun plugins/soleur/scripts/sync-grok-agent-compat.ts --check"
    alert_route: "CI `test` required check failure"
logs:
  where: "GitHub Actions job logs (`test`, `guards-ruleset`) and local terminal stdout/stderr"
  retention: "90 days in GitHub Actions logs"
discoverability_test:
  command: "bun plugins/soleur/scripts/sync-opencode-adapter.ts --check"
  expected_output: "opencode-adapter ok"
```

---

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "1. **`infra/platform-strategist.md` (§2 Encryption Posture):** add HNDL horizon & hybrid PQC KEX + crypto-agility decision axis before HCL exists." [issue #13774] | Files to Edit #1 (`platform-strategist.md`), Technical Approach §1, AC1 | mapped |
| 2 | "2. **`infra/terraform-architect.md`:** pin `cryptsetup luksFormat --type luks2 --cipher aes-xts-plain64 --key-size 512`, require Cloudflare/LB `min_tls_version` + `tls_1_3 = \"on\"`, and flag long-lived (10–15yr) classical certs without automated rotation paths." [issue #13774] | Files to Edit #2 (`terraform-architect.md`), Technical Approach §2, AC1 | mapped |
| 3 | "3. **`infra/infra-security.md`:** extend CLI audit checks to inspect negotiated TLS 1.3 hybrid PQ KEX (`openssl s_client -groups X25519MLKEM768:X25519`) and Cloudflare zone `min_tls_version`/`tls_1_3`." [issue #13774] | Files to Edit #3 (`infra-security.md`), Technical Approach §3, AC1 | mapped |
| 4 | "4. **`review/security-sentinel.md`:** add PQC & crypto-agility review checklist — flag classical-only long-lived asymmetric wrapping (RSA-OAEP, raw X25519, classical `age`), 128-bit symmetric keys on new stores, classical-only KEX pins, and unversioned custom crypto envelopes; explicitly forbid churning already-safe AES-256-GCM / LUKS2 AES-256-XTS / SHA-256." [issue #13774] | Files to Edit #4 (`security-sentinel.md`), Technical Approach §4, AC1 | mapped |
| 5 | "5. **`cto.md`:** codify the hybrid-first mandate (never strip classical TLS/SSH fallback until telemetry proves 0% legacy breakage) and FIPS 140-3 / middlebox interoperability check for Soleur users." [issue #13774] | Files to Edit #5 (`cto.md`), Technical Approach §5, AC1 | mapped |
| 6 | "All 5 agent definitions updated with consistent, non-jargon-bloated PQC defaults aligned with the Wave 0 ADR." [issue #13774] | Files to Edit #1–#5, Technical Approach, AC1 | mapped |
| 7 | "`plugins/soleur/test/components.test.ts` and agent-definition tests pass cleanly." [issue #13774] | Files to Create #1 (`pqc-agents.test.ts`), Guard Contract, AC2, AC3 | mapped |
| 8 | "Zero public PQC claims before live production-image measurement + CLO attestation (#13779); keep `disclosed_as: \"not-publicly-claimed\"`." [brief / Epic #13780] | Technical Approach §1–§5, Non-Goals, AC4 | mapped |
| 9 | "Hybrid-first, zero compatibility breakage (do not drop classical TLS 1.2+ / SSH fallback)." [brief / Epic #13780] | Technical Approach §1–§5, AC1, AC4 | mapped |
| 10 | "No new AGENTS.md rule and no new model-visible skill (`SKILL_DESCRIPTION_WORD_BUDGET` headroom is tight; keep agent/skill body budgets healthy; use canonical `soleur:<domain>:<name>` agent IDs in plugin docs for `harness-parity-tree.test.ts`; classify any new test file naming `.github/workflows/` in `scripts/workflow-consumer-census.tsv`)." [brief / Epic #13780] | Shared Authoring Rules, Non-Goals, AC2, AC4 | mapped |
| 11 | "Do not mutate `knowledge-base/legal/art30-reverification-triggers.yml` or upstream SHA-pinned `goSprinto` files in `plugins/soleur/skills/gdpr-gate/`." [brief / Epic #13780] | Non-Goals, AC4 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `plugins/soleur/agents/engineering/infra/platform-strategist.md` | asks 1, 6, 8–10 | asked |
| `plugins/soleur/agents/engineering/infra/terraform-architect.md` | asks 2, 6, 8–10 | asked |
| `plugins/soleur/agents/engineering/infra/infra-security.md` | asks 3, 6, 8–10 | asked |
| `plugins/soleur/agents/engineering/review/security-sentinel.md` | asks 4, 6, 8–10 | asked |
| `plugins/soleur/agents/engineering/cto.md` | asks 5, 6, 8–10 | asked |
| `plugins/soleur/test/pqc-agents.test.ts` | asks 6, 7 (plus `#13774` `Fix-Size: 240 lines / 6 files`) | asked |

### Split Assessment

- Subsystems touched: **1** — `plugins/soleur`
- Planned files: **6** (5 edited, 1 created) | Estimated changed lines: **~250**
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: **single PR** — all 6 files live under `plugins/soleur` and directly implement `#13774` W2.2 well within every split threshold.

---

## Acceptance Criteria

- [ ] **AC1 (All 5 agent definitions updated & ADR-343 aligned):** `platform-strategist.md`, `terraform-architect.md`, `infra-security.md`, `security-sentinel.md`, and `cto.md` each carry their concise, non-jargon-bloated, role-specific ADR-343 PQC defaults, HNDL triage, anti-symmetric-churn rules, compatibility caveats (Node 20/22 `ecdhCurve`, OpenSSL < 3.5 fallback, pre-`Verify return code: 0 (ok)` parse boundary, Cloudflare v4/v5 syntax, FIPS 140-3 & ClientHello MTU/middlebox checks), and `disclosed_as: "not-publicly-claimed"` claimability guard, with byte-identical YAML frontmatter on all 5 files and strictly additive lines on `cto.md`.
- [ ] **AC2 (Plugin component, agent, harness-parity & originality suites pass):** `bun test plugins/soleur/test/components.test.ts plugins/soleur/test/pqc-agents.test.ts plugins/soleur/test/harness-parity-tree.test.ts plugins/soleur/test/agent-originality.test.ts plugins/soleur/test/agent-registry.test.ts plugins/soleur/test/docs-agents-data.test.ts plugins/soleur/test/provider-skills.test.ts` and `bash plugins/soleur/test/cto-interface-selector.test.sh` all pass cleanly (0 failures, 0 new originality warnings >= 30%, 0 non-canonical `soleur:*` IDs).
- [ ] **AC3 (Adapter sync, anchoring, bearer-sweep & markdown lint pass):** `bun plugins/soleur/scripts/sync-opencode-adapter.ts --check`, `bun plugins/soleur/scripts/sync-cursor-name-map.ts --check`, `bun plugins/soleur/scripts/sync-grok-agent-compat.ts --check`, `cd apps/web-platform && npx vitest run test/plugin-root-anchoring.test.ts`, `bash tests/scripts/argv-bearer-sweep/run.sh` (or the affected `argv-bearer-sweep` runner), and `bash scripts/markdown-lint.sh --repo-sweep` all pass cleanly.
- [ ] **AC4 (Epic `#13780` standing constraints verified):** `git diff --name-only origin/main` touches zero forbidden files (`AGENTS.md`, `AGENTS.rules.md`, `SKILL.md` files, `knowledge-base/legal/art30-reverification-triggers.yml`, `plugins/soleur/skills/gdpr-gate/` vendored files, or public legal/marketing pages), `SKILL_DESCRIPTION_WORD_BUDGET` stays unchanged at 2584/2605, and `pqc-agents.test.ts` contains zero `.github/workflows/` references.

---

## Domain Review

**Domains relevant:** Engineering, Legal, Product, Operations, Marketing (carried forward from `knowledge-base/project/brainstorms/archive/20261209-011221-2026-12-08-post-quantum-cryptography-brainstorm.md` `## Domain Assessments` — all 8 domains assessed for Epic `#13780`).

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Carried forward from Epic `#13780` brainstorm + 4 binding technical rulings (2026-12-15) recorded in `decision-challenges.md`: (1) strictly additive edits to `cto.md` preserving frontmatter and every base line for `cto-interface-selector.test.sh`; (2) byte-identical frontmatter across all 5 agents to prevent unnecessary adapter-stub churn; (3) document Cloudflare v4 canonical + v5 equivalent HCL and OpenSSL < 3.5 CLI fallback + OpenSSL 4.x pre-`Verify return code: 0 (ok)` parse boundary; (4) auto-discovered Bun regression test suite at `plugins/soleur/test/pqc-agents.test.ts`.

### Legal (CLO)

**Status:** reviewed
**Assessment:** Carried forward from Epic `#13780` brainstorm: zero public PQC claims before live `production-image` measurement + CLO/human-principal attestation (`#13779`); `disclosed_as: "not-publicly-claimed"` reinforced across all 5 agents; `knowledge-base/legal/art30-reverification-triggers.yml` and vendored `goSprinto` files remain untouched.

### Product / Operations / Marketing (CPO / COO / CMO)

**Status:** reviewed
**Assessment:** Carried forward from Epic `#13780` brainstorm: hybrid-first compatibility (preserving classical TLS 1.2+ / SSH fallback), Node 20/22 `ecdhCurve` safety, OpenSSL < 3.5 fallback, and FIPS 140-3 / middlebox guidance protect external Soleur users from breakage; zero public trust-page or marketing claims in this PR.

### Product/UX Gate

**Tier:** none (zero UI-surface files in `## Files to Modify`; mechanical UI-surface override verified: 0 matches).

---

## Test Scenarios

| # | Layer | Scenario (Given / When / Then) | Command | Expected Outcome |
|---|-------|--------------------------------|---------|------------------|
| T1 | `unit` | Given the 5 updated agent files, when `pqc-agents.test.ts` evaluates every agent's live (comment-stripped) body and runs its 4 mutation self-tests, then all 5 real agents pass and all 4 mutations fail with specific reasons. | `bun test plugins/soleur/test/pqc-agents.test.ts` | PASS (all real-agent assertions green; all 4 mutation self-tests RED as expected) |
| T2 | `unit` | Given `cto.md` has strictly additive PQC lines and byte-identical frontmatter, when `cto-interface-selector.test.sh` compares `cto.md` against `origin/main` and tests all 15+ caller phrases + mutations, then every invariant passes. | `bash plugins/soleur/test/cto-interface-selector.test.sh` | PASS (`frontmatter-differs` clean, `preserved-line-missing` clean, 0 violations) |
| T3 | `unit` | Given all 5 agent bodies use canonical `soleur:<domain>:<name>` IDs and tailored non-duplicated phrasing, when `components.test.ts`, `harness-parity-tree.test.ts`, `agent-originality.test.ts`, `agent-registry.test.ts`, `docs-agents-data.test.ts`, and `provider-skills.test.ts` run, then all suites pass with 0 non-canonical IDs and 0 new originality warnings. | `bun test plugins/soleur/test/components.test.ts plugins/soleur/test/harness-parity-tree.test.ts plugins/soleur/test/agent-originality.test.ts plugins/soleur/test/agent-registry.test.ts plugins/soleur/test/docs-agents-data.test.ts plugins/soleur/test/provider-skills.test.ts` | PASS (`totalWords == 2584 <= 2605`, 0 non-canonical IDs, max similarity unchanged at 40.81%) |
| T4 | `integration` | Given frontmatter is byte-identical across all 5 agents, when all 3 harness adapter drift checks run, then zero stub drift is reported. | `bun plugins/soleur/scripts/sync-opencode-adapter.ts --check && bun plugins/soleur/scripts/sync-cursor-name-map.ts --check && bun plugins/soleur/scripts/sync-grok-agent-compat.ts --check` | PASS (`opencode-adapter ok`, `cursor-name-map ok`, exit 0) |
| T5 | `integration` | Given `infra-security.md` routes all Cloudflare API calls through `cf()` stdin config and no agent adds CWD-relative script execution, when `plugin-root-anchoring.test.ts`, `argv-bearer-sweep`, and `markdown-lint.sh` run, then all pass with 0 violations. | `cd apps/web-platform && npx vitest run test/plugin-root-anchoring.test.ts && cd ../.. && bash scripts/markdown-lint.sh --repo-sweep` | PASS (0 anchoring regressions, 0 markdown lint errors, `argv-bearer-sweep` S7 clean) |
| T6 | `integration` | Given the final PR diff, when checking changed files against Epic `#13780` standing constraints and pushing for CI, then zero forbidden files are touched and required CI checks pass. | `git diff --name-only origin/main` + CI `test` & `guards-ruleset` | PASS (only the 5 agent files + `pqc-agents.test.ts` + archived KB artifacts) |

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
|------|------------|--------|------------|
| Editing an existing line or frontmatter in `cto.md` fails `cto-interface-selector.test.sh` | High if unguarded | Blocks CI | Make `cto.md` edits strictly additive (append new bullets only; never wrap/edit existing lines or frontmatter) and run `bash plugins/soleur/test/cto-interface-selector.test.sh` immediately. |
| Copying identical PQC rubric text across all 5 agents triggers `agent-originality.test.ts` WARN (>=30%) or FAIL (>=50%) | Medium | Blocks CI | Tailor each agent's PQC prose to its distinct operational role and run `bun test plugins/soleur/test/agent-originality.test.ts` immediately. |
| Writing a bare agent leaf name (e.g., `security-sentinel`, `clo`) or slash skill name (`/plan`) in an agent body trips `harness-parity-tree.test.ts` | Medium | Blocks CI | Use canonical `soleur:<domain>:<name>` and `soleur:<skill>` IDs everywhere and run `bun test plugins/soleur/test/harness-parity-tree.test.ts`. |
| Adding a `curl` snippet with `-H "Authorization: Bearer $TOKEN"` to `infra-security.md` trips `tests/scripts/argv-bearer-sweep` S7 | Medium | Blocks CI / secret-leak hazard | Use the existing `cf()` stdin-config wrapper exclusively in `infra-security.md` and assert zero argv bearer lines in `pqc-agents.test.ts`. |
| Advising `ecdhCurve: "X25519MLKEM768"` on Node 20/22 LTS or bare `-groups X25519MLKEM768:X25519` on OpenSSL < 3.5 breaks user environments | Medium | User-facing incident | Explicitly state the Node 20/22 LTS `ecdhCurve` omission/`"auto"` rule in `security-sentinel.md` and the OpenSSL < 3.5 fallback + OpenSSL 4.x pre-`Verify return code: 0 (ok)` parse boundary in `infra-security.md`. |
| Precedent check (Phase 4.4) | — | — | Verified precedents: `apps/web-platform/infra/cloudflare-settings.tf` (v4 `cloudflare_zone_settings_override`), `apps/web-platform/infra/cloud-init-registry.yml:2477` (LUKS2 pin), `scripts/lib/pqc_probe/evaluate.py:125-180` (OpenSSL 4.x parse boundary), `plugins/soleur/skills/plan/references/pqc-posture-defaults.md` and `plugins/soleur/skills/review/references/pqc-review-rubric.md` (W2.1 terminology), and `plugins/soleur/test/preflight-pqc-posture.test.ts` (Bun auto-discovery). |

---

## Sharp Edges

- **`cto.md` merge-base preservation pin:** `cto-interface-selector.test.sh` diffs `cto.md` against `git merge-base origin/main HEAD` on PR branches — even reflowing whitespace on an existing line fails `preserved-line-missing`. Append new bullets only.
- **No `plugins/soleur/` repo-relative strings inside `cto.md` Rule/Own-the-epic/selector sections:** `cto-interface-selector.test.sh:292` explicitly rejects `plugins/soleur/` anywhere inside those three sections.
- **No extra `.md` files under `plugins/soleur/agents/`:** `harness-parity-tree.test.ts` pins `EXPECTED_SOLEUR_AGENT_COUNT` (67) and forbids non-agent markdown files in that tree.
- **No `.github/workflows/` literal in `pqc-agents.test.ts`:** Keeps the new test file out of `scripts/workflow-consumer-census.tsv` scope cleanly.
- **Markdown lint (`MD032` / `MD031`):** Always keep blank lines before and after every bullet list and code fence in all 5 modified agent markdown files.
