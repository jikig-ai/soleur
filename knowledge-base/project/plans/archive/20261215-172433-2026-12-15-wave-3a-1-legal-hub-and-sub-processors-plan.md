---
title: "feat(legal): Wave 3A-1 — Public /legal/ Hub Refresh, Canonical Sub-Processor SSOT & Parity Guard"
type: feat
date: 2026-12-15
slug: wave-3a-1-legal-hub-and-sub-processors
branch: feat-wave-3a-legal-gate-a-french-counsel-packet
epic: 13980
closes: [4350, 14130]
related_issues: [13980, 4350, 14130, 7529, 7825, 7465, 13767]
pr: 14226
priority: p1-high
domain: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
brainstorm: knowledge-base/project/brainstorms/2026-12-15-wave-3a-legal-gate-a-french-counsel-packet-brainstorm.md
spec: knowledge-base/project/specs/feat-wave-3a-legal-gate-a-french-counsel-packet/spec.md
---

# feat(legal): Wave 3A-1 — Public `/legal/` Hub Refresh, Canonical Sub-Processor SSOT & Parity Guard

## Enhancement Summary

**Deepened on:** 2026-12-15
**Scope:** Strictly **Wave 3A-1 (PR #14226, FR-1 through FR-7)** — public `/legal/` trust fixes, Sentry parity, Better Stack 404 URL fix, canonical `docs/legal/sub-processors.md` + Eleventy mirror (`Closes #4350`), `scripts/lint-subprocessors-parity.py` CI guard, `/legal/` hub IA refresh + `.pen` wireframe (`Closes #14130`), and CLO v1 attestation. Wave 3A-2 (FR-8 through FR-12: Gate A DPA template cleanup, Design Partner Agreement draft, internal Counsel Brief, Art. 30 P-4 updates, and two outbound expert questionnaires) ships in a dedicated follow-up PR.
**Live files verified directly in worktree:** `knowledge-base/legal/compliance-posture.md`, `scripts/encryption-posture-ledger.json`, `scripts/lib/encryption_posture/guards_providers.py`, `docs/legal/{privacy-policy,data-protection-disclosure}.md`, `plugins/soleur/docs/pages/legal/{privacy-policy,data-protection-disclosure,terms-and-conditions,acceptable-use-policy,disclaimer}.md`, `plugins/soleur/docs/pages/legal.njk`, `apps/web-platform/scripts/check-tc-document-sha.sh`, `apps/web-platform/lib/legal/legal-doc-shas.ts`, `apps/web-platform/test/{legal-doc-shas-guard,legal-doc-consistency}.test.ts`, `scripts/lib/{legal-normalise.sh,legal-normalise.test.sh}`, `scripts/lint-legal-mirror-drift-baseline.sh`, `scripts/lint-legal-scope-block-placement.sh`, `scripts/lint-legal-registers.sh`, `scripts/probe_legal_corpus_truth.py`, `scripts/guard-vacuity-floor.test.sh`, `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, and `plugins/soleur/test/segment-b-positioning-guard.test.ts`.

### Key Subtle Guard Traps Discovered & Resolved Before Coding

1. **MB-P3 `not-in-dpa-table` dodge trap (`scripts/lib/encryption_posture/guards_providers.py`):** `scripts/encryption-posture-ledger.json` ALREADY contains a Tier-1 `providers[]` row for `"provider": "Sentry"` currently holding `"compliance_posture_key": "not-in-dpa-table"` and `"dpa_status": "not-in-dpa-table"`. Adding `Sentry (Functional Software GmbH)` to `compliance-posture.md` (`## Vendor DPA Status`) immediately fires MB-P3 unless `scripts/encryption-posture-ledger.json` is updated in the same commit to link `"compliance_posture_key": "Sentry (Functional Software GmbH)"` and `"dpa_status": "auto"`.
2. **Dual-gate Eleventy mirror hero `<p>` requirement (`legal-normalise.sh` + `legal-doc-consistency.test.ts`):** `normalize_plugin()` strips ONLY `/^[[:space:]]*<p>Effective[^<]*<\/p>[[:space:]]*$/d`, whereas `legal-doc-consistency.test.ts` requires `mirrorHeroDate` to match `/Last Updated\s+([A-Z][a-z]+\s+\d{1,2},\s+\d{4})/`. Therefore `plugins/soleur/docs/pages/legal/sub-processors.md` MUST use `<p>Effective December 15, 2026 | Last Updated December 15, 2026</p>` so BOTH zero-drift `BODY_EQUIVALENCE_DOCS` stripping and `Last Updated` parity pass simultaneously.
3. **Published `.md` link 404 check (`lint-legal-mirror-drift-baseline.sh`):** Canonical `docs/legal/sub-processors.md` links sibling legal docs with `.md` (GitHub-rendered), while mirror `plugins/soleur/docs/pages/legal/sub-processors.md` MUST link `/legal/<slug>/` (zero relative `.md` links on mirrors); `collapse()` in `scripts/lib/legal-normalise.sh` gains the 3 `sub-processors` link rules without moving `FIXTURE_NORMALISED_SHA="a90acb1a46fdf6ed"`.
4. **Live `**Last Updated:**` byte-identity verified on `privacy-policy` & `data-protection-disclosure`:** Both canonical and mirror `**Last Updated:**` lines currently have identical SHA-256 digests (`eeb3c322...` and `55b4231e...`). Prepending an identical paraphrase-only `December 15, 2026` entry on both surfaces (plus updating mirror hero dates to `December 15, 2026`) adds zero drift to `lint-legal-mirror-drift-baseline.sh`.
5. **Guard 1 full `/legal/*` scan (`plugins/soleur/test/segment-b-positioning-guard.test.ts`):** Because `LEGAL_PREFIX` was removed in PR #14128, `/legal/` and `/legal/sub-processors/` are scanned with `claims: true, caasAny: true`. Zero occurrences of `GDPR-compliant`, `SOC 2 Type II`, `ISO 27001 certified`, `PCI-DSS compliant`, `HIPAA compliant`, `secures`, `CaaS`, `Company-as-a-Service`, `fully autonomous`, `24/7`, or unexcused prices next to Soleur/Jikigai/we/our/us are permitted.
6. **Anti-vacuity meta-guard (`scripts/guard-vacuity-floor.test.sh`):** `scripts/lint-subprocessors-parity.test.sh` MUST track call-site `cases`, `passes`, and `fails` and enforce `(( cases < MIN_CASES ))` and `(( passes + fails != cases ))` via direct `echo ... >&2; exit 1` (NEVER via `fail()`), so stubbing `fail()` still exits 1.
7. **Breach-register audit scanner (`scripts/lint-legal-registers.sh`):** Any file under `knowledge-base/legal/audits/` mentioning `Art. 4(12)`, `Art. 33`, or `Art. 34` fails `lint-legal-registers.sh` unless indexed in `breach-register.md` or allowlisted in `lint-legal-registers.sh`. Wave 3A-1 is a transparency/disclosure PR with zero breach fact pattern, so the CLO attestation follows the `2026-12-counsel-review-14087.md` pattern (plain prose `"No personal-data breach occurred"`, omitting `Art. 4(12)`/`Art. 33`/`Art. 34` tokens).
8. **Runner registration-only contract (`scripts/test-all.sh` + `scripts/lib/test-affected-paths.sh`):** Registering `scripts/lint-subprocessors-parity-unit` and `scripts/lint-subprocessors-parity-live` directly below `scripts/lint-legal-registers-live` in `scripts/test-all.sh` plus adding both labels to `ALWAYS_ON_SUITES` in `scripts/lib/test-affected-paths.sh` satisfies `lint-orphan-test-suites.sh` AND preserves `--affected` bounded selection (`registration-only` diff).

## Stack Skills

- `soleur:typescript-node` (Vitest & Bun guards, `legal-doc-shas.ts`)
- `soleur:gdpr-gate` (mandatory privacy/GDPR diff gate)
- `soleur:frontend-design` / `.pen` wireframe discipline (`wg-ui-feature-requires-pen-wireframe` for `legal.njk` + `/legal/sub-processors/`)

## Overview

Wave 3A-1 ships the public trust and sub-processor single-source-of-truth foundation required for **Segment B Legal Gate A (`Ref #13980`)** before Design Partner #1 touches production:

1. Closes the pre-existing **Sentry (`Functional Software GmbH`)** omission in `knowledge-base/legal/compliance-posture.md` (`## Vendor DPA Status`) in lockstep with `scripts/encryption-posture-ledger.json` (`FR-1`).
2. Fixes all 4 live occurrences of the broken **Better Stack DPA URL** (`https://betterstack.com/legal/dpa` -> `https://betterstack.com/dpa`, HTTP 404 vs live DPA) across canonical and Eleventy mirror `privacy-policy.md` and `data-protection-disclosure.md`, repinning `LEGAL_DOC_SHAS` while preserving Better Stack's honest `NOT EXECUTED` / `#7529` status (`FR-2`).
3. Publishes the 10th canonical legal document **`docs/legal/sub-processors.md`** and its Eleventy mirror **`plugins/soleur/docs/pages/legal/sub-processors.md`** served at `https://soleur.ai/legal/sub-processors/` (`Closes #4350`), projecting all 15 `compliance-posture.md` vendors into clean founder-readable columns with a 30-day advance-notice mechanism (`legal@jikigai.com`) and zero internal artifacts (`FR-3`).
4. Enrols `"sub-processors"` across every lockstep legal gate (`LEGAL_DOC_SHAS`, `EXPECTED_COUNT=10`, `BODY_EQUIVALENCE_DOCS`, `scripts/lib/legal-normalise.sh` `collapse()`, `legal-doc-shas-guard.test.ts`, `legal-doc-consistency.test.ts`, `segment-b-positioning-guard.test.ts`) (`FR-4`).
5. Ships **`scripts/lint-subprocessors-parity.py`** + **`scripts/lint-subprocessors-parity.test.sh`** registered in `scripts/test-all.sh` and `scripts/lib/test-affected-paths.sh` enforcing bidirectional vendor coverage, no status overclaim on open DPAs, zero internal-artifact leakage, Buttondown SCC-only honesty, and non-vacuity floors (`FR-5`).
6. Refreshes **`plugins/soleur/docs/pages/legal.njk`** (`Closes #14130`) backed by a committed desktop + `390px` mobile `.pen` wireframe (`knowledge-base/product/design/legal/wave-3a-legal-hub-and-sub-processors.pen`), retiring `"local-only tool"` / `"local-first architecture, no telemetry"` plugin-only copy and restructuring `/legal/` into **Platform & Data Protection (8)** and **Open-Source Contributors (2)** (`FR-6`).
7. Executes `soleur:gdpr-gate` (0 unresolved Critical) and commits the internal v1 CLO attestation under `knowledge-base/legal/audits/` (`FR-7`), leaving `TC_VERSION = "2.6.2"` and `TC_DOCUMENT_SHA` untouched.

## Problem Statement / Motivation

Any Segment B SaaS founder inspecting `https://soleur.ai/legal/` before signing a Design Partner Agreement today encounters four immediate credibility and compliance defects:
- `legal.njk` describes the Data Protection Disclosure as covering `"a local-only tool"` and the Privacy Policy as `"local-first architecture, no telemetry"` (`#14130`), directly contradicting Soleur's hosted AI Engineering Department Web Platform (`app.soleur.ai`).
- No public sub-processor URL exists (`#4350`), forcing manual snapshots instead of an always-current GDPR Art. 28(2) / DPA §6.1 transparency page.
- `privacy-policy.md` §5.14 and `data-protection-disclosure.md` §4.2 link `https://betterstack.com/legal/dpa`, which returns HTTP 404 (live URL is `https://betterstack.com/dpa`).
- `Sentry (Functional Software GmbH)` is disclosed in `privacy-policy.md` §5.10, `data-protection-disclosure.md` §4.2, and `article-30-register.md` Vendor Mapping, and tracked in `scripts/encryption-posture-ledger.json`, yet was omitted from `knowledge-base/legal/compliance-posture.md` (`## Vendor DPA Status`), breaking single-source-of-truth parity.

## Proposed Solution

### 1. Sentry Vendor DPA Parity (`FR-1`)
- **`knowledge-base/legal/compliance-posture.md`:**
  - Append 15th row to `## Vendor DPA Status` (preserving columns 1–5 of all 14 existing rows verbatim):
    - **Vendor:** `Sentry (Functional Software GmbH)`
    - **DPA Status:** `AUTO`
    - **Signed/Verified:** `2026-12-15`
    - **Transfer Mechanism:** `N/A (intra-EU — DE Frankfurt region; SCCs incorporated as belt-and-suspenders)`
    - **Data Region:** `DE (Frankfurt, eu.sentry.io, org jikigai-eu)`
    - **Notes:** Disclosed GDPR Art. 28 error-monitoring and cron-monitor processor (Privacy Policy §5.10, Data Protection Disclosure §4.2, Art. 30 PA-8 / PA-31). Standard EU-region DPA at `https://sentry.io/legal/dpa/` auto-incorporated via Sentry Terms of Service; 90-day rolling retention; `userIdHash` HMAC-SHA256 pseudonymisation (single documented exception: raw workspace ID on unconfirmed repository-store erasure, PA-39); Sentry Logs ingestion disabled. Closes pre-existing omission from this table in lockstep with `scripts/encryption-posture-ledger.json`.
  - Update `## Legal Documents`: add `| Sub-processors | \`docs/legal/sub-processors.md\` | — | 2026-12-15 | Active |`; update `Privacy Policy` and `Data Protection Disclosure` `Last Updated` dates to `2026-12-15`; keep `Terms & Conditions` at `2.6.2` / `2026-12-13` untouched.
  - Update frontmatter `last_updated: 2026-12-15` and prepend a conditioned-on-merge HTML comment at top of file referencing PR `#14226`, `#4350`, `#14130`, `#13980`.
  - Update `## Active Compliance Items` row `#4350` to record canonical `https://soleur.ai/legal/sub-processors/` published on merge of PR `#14226` (status `CLOSED (canonical URL on merge of PR #14226; security.soleur.ai subdomain alias deferred per CTO ruling)`), and add a row to `## Completed Compliance Work`.
- **`scripts/encryption-posture-ledger.json` (`providers[]` -> `"provider": "Sentry"`):**
  - Change `"compliance_posture_key": "not-in-dpa-table"` -> `"Sentry (Functional Software GmbH)"`.
  - Change `"dpa_status": "not-in-dpa-table"` -> `"auto"`.
  - Update `"retrieved_on": "2026-12-15"`, `"verify_by": "2027-06-13"` (within `PROVIDER_STALE_DAYS = 180`), and refresh `notes` to remove `"pre-existing omission from compliance-posture.md Vendor DPA Status table"`.
  - Refresh `"provider": "Google (osv.dev)"` `notes` stale `"13/13"` wording to `"completes Vendor DPA Status table parity"`.

### 2. Better Stack 404 DPA URL Fix (`FR-2`)
- Replace `https://betterstack.com/legal/dpa` -> `https://betterstack.com/dpa` across all 4 live sites:
  1. `docs/legal/privacy-policy.md` (§5.14 `- **DPA:**`)
  2. `plugins/soleur/docs/pages/legal/privacy-policy.md` (§5.14 `- **DPA:**`)
  3. `docs/legal/data-protection-disclosure.md` (§4.2 Better Stack row)
  4. `plugins/soleur/docs/pages/legal/data-protection-disclosure.md` (§4.2 Better Stack row)
- Preserve Better Stack's honest open-DPA language (`no Article 28(3) instrument is executed` / `#7529`) — do NOT claim execution or `AUTO` until Jikigai's invoice contracting entity (`Better Stack, Inc.` US vs `Better Stack s.r.o.` CZ) and `#7825` written EU locality attestation are verified.
- Prepend byte-identical paraphrase-only `December 15, 2026` notes to `**Last Updated:**` in both canonical and mirror `privacy-policy.md` and `data-protection-disclosure.md` (zero Guard 1 banned tokens, zero `probe_legal_corpus_truth.py` forbidden literals, preserving all `REQUIRED` tokens), and update both mirror hero `<p>` dates to `Last Updated December 15, 2026`.
- Recompute exact `sha256sum` values and update `LEGAL_DOC_SHAS["privacy-policy"]` and `LEGAL_DOC_SHAS["data-protection-disclosure"]` in `apps/web-platform/lib/legal/legal-doc-shas.ts`.

### 3. Canonical & Mirror Public Sub-Processor List (`FR-3`, `Closes #4350`)
- Create `docs/legal/sub-processors.md` (canonical frontmatter: `title: "Sub-processors"`, `type: sub-processors`, `jurisdiction: FR, EU`, `generated-date: 2026-12-15`) and `plugins/soleur/docs/pages/legal/sub-processors.md` (Eleventy frontmatter: `title: "Sub-processors"`, `description: "Third-party sub-processors and service providers engaged by Jikigai for the Soleur Web Platform, documentation site, and company operations."`, `layout: base.njk`, `permalink: legal/sub-processors/`).
- Mirror hero uses the proven dual-date line stripped cleanly by `normalize_plugin()` and matched by `legal-doc-consistency.test.ts`:
  ```html
  <section class="page-hero">
    <div class="container">
      <h1>Sub-processors</h1>
      <p>Effective December 15, 2026 | Last Updated December 15, 2026</p>
    </div>
  </section>
  ```
- Body sections (identical heading sequence `##` / `###` on both surfaces, zero drift after `normalize_* | collapse`):
  - Header metadata (`**Soleur -- AI Engineering Department**`, `**Effective Date:** December 15, 2026`, `**Last Updated:** December 15, 2026`).
  - `## 1. Overview and Scope` — clarifies Jikigai SARL (Paris, France) as operator, distinguishes hosted Web Platform (`app.soleur.ai`) and operational surfaces from local Plugin CLI BYOK inference (where users contract directly with their own AI provider), and cross-links Privacy Policy, Data Protection Disclosure, and GDPR Policy (using `.md` in canonical and `/legal/<slug>/` in mirror).
  - `## 2. Web Platform & Infrastructure Sub-processors` (10 rows) and `## 3. Operational, Documentation & Communications Providers` (5 rows) — covering all **15** vendors from `compliance-posture.md` (`## Vendor DPA Status`) with columns:
    `| Sub-processor | Purpose / Role | Processing Region | Transfer Mechanism & Safeguard | DPA Status & Vendor Reference | Scope |`
    - Signed / Auto rows accurately reflect `Signed` (`Hetzner Online GmbH`, `Supabase Inc`) or `Auto-incorporated` (`Cloudflare Inc`, `Anthropic PBC`, `Stripe Inc`, `Resend Inc`, `Sentry (Functional Software GmbH)`, `Bullet Train Limited (Flagsmith)`, `Buttondown LLC`, `Google LLC (osv.dev)`).
    - Open DPA rows NEVER overclaim: `Better Stack s.r.o.` -> `DPA execution open — [Better Stack DPA](https://betterstack.com/dpa)`, `Proton AG` -> `DPA execution open — [Proton Privacy](https://proton.me/legal/privacy)`, `GitHub Inc` -> `Verification pending — [GitHub Customer DPA](https://github.com/customer-terms/customer-data-protection-agreement)`, `Doppler Inc` -> `Verification pending — [Doppler Security](https://www.doppler.com/security)`, `Plausible Analytics (Plausible Insights OÜ)` -> `Verification pending — [Plausible DPA](https://plausible.io/dpa)`.
    - `Buttondown LLC` transfer column explicitly states `EU Standard Contractual Clauses (Module 2 only — not EU-US DPF)`.
    - Zero internal artifacts: no `#\d+` issue/PR numbers, no `ADR-`, no `TBD`/`TODO`, no `knowledge-base/`, no internal hostnames (`soleur-web-2`, `soleur-git-data`, `soleur-registry`, `soleur-inngest`, `10.0.1.*`), no Better Stack source IDs (`2457081`/`2734275`), and zero Guard 1 banned terms (never `SOC 2 Type II`, `GDPR-compliant`, `PCI-DSS compliant`, `secures`, `CaaS`, `Company-as-a-Service`).
  - `## 4. Non-Processor Technical Dependencies` — briefly notes FreeTSA (`freetsa.org`, monthly RFC 3161 SHA-256 manifest hash timestamping; receives zero personal data and is not an Article 28 sub-processor).
  - `## 5. Advance Notice of Sub-processor Changes` — commits to at least **30 days' prior written notice** before authorising a new sub-processor for customer personal data under a Customer DPA, with objection and subscription email path at `<legal@jikigai.com>` (subject `"Sub-processor Notice Subscription"` or `"Sub-processor Objection"`).
  - `## 6. Contact` — Jikigai SARL, 25 rue de Ponthieu, 75008 Paris, France, `<legal@jikigai.com>`.

### 4. Lockstep Legal Gates (`FR-4`)
- `apps/web-platform/lib/legal/legal-doc-shas.ts`: add `"sub-processors"` SHA (plus updated `"privacy-policy"` and `"data-protection-disclosure"` SHAs).
- `apps/web-platform/scripts/check-tc-document-sha.sh`:
  - Bump `EXPECTED_COUNT=9` -> `EXPECTED_COUNT=10` (and update header comments).
  - Update `BODY_EQUIVALENCE_DOCS=("terms-and-conditions" "acceptable-use-policy" "disclaimer" "sub-processors")`.
- `scripts/lib/legal-normalise.sh`: add the 3 `sub-processors` link rules to `collapse()`:
  ```sed
  s|\(sub-processors\.md\)|(LINK_SUBPROCESSORS)|g
  s|\(\./sub-processors\.md\)|(LINK_SUBPROCESSORS)|g
  s|\(/legal/sub-processors/\)|(LINK_SUBPROCESSORS)|g
  ```
- `scripts/lib/legal-normalise.test.sh`: add unit assertions covering `(sub-processors.md)`, `(./sub-processors.md)`, and `(/legal/sub-processors/)` -> `(LINK_SUBPROCESSORS)` without altering `FIXTURE_NORMALISED_SHA`, and bump live-smoke floor `(( checked >= 10 ))`.
- `apps/web-platform/test/legal-doc-shas-guard.test.ts`: update `EXPECTED_COUNT=10` comments and add a test proving mirror drift on `plugins/soleur/docs/pages/legal/sub-processors.md` fails with `sub-processors body drift`.
- `apps/web-platform/test/legal-doc-consistency.test.ts`: bump `DOCS.length` floor to `>= 10`, add `"sub-processors"` to `expect.arrayContaining`, and add a regression test asserting `betterstack.com/legal/dpa` never reappears and `betterstack.com/dpa` survives on both canonical and mirror `privacy-policy` and `data-protection-disclosure`.
- `plugins/soleur/test/segment-b-positioning-guard.test.ts`: bump `derivedLegalPages.length` floor from `>= 10` to `>= 11` (`legal/index.html` + 10 legal docs).

### 5. Sub-Processor CI Parity Guard (`FR-5`)
- Create **`scripts/lint-subprocessors-parity.py`** (executable Python 3 script, CLI flags `--posture`, `--public`, `--mirror`; exit `0` clean, `1` violation, `2` parse/missing-file error):
  - Imports `_parse_md_section_table`, `_classify_dpa_status`, `_vendor_names_match`, `_strip_md_comments_and_fences`, `_split_md_table_row`, `_clean_md_cell` directly from `scripts/lib/encryption_posture/guards_providers.py` (single source of truth for markdown table parsing, vendor name matching, and DPA status classification).
  - Parses all markdown tables in `docs/legal/sub-processors.md`, checking duplicate vendors and minimum column count (`>= 5`).
  - Asserts all 5 invariants:
    1. Non-vacuity floors: `len(posture_rows) >= 14` and `len(public_rows) >= 8`.
    2. Bidirectional parity: every `compliance-posture.md` vendor matches a row in `docs/legal/sub-processors.md`, and every public row matches a vendor in `compliance-posture.md`.
    3. No status overclaim: any posture row classified in `{"not-executed", "pending", "auto-verification-pending"}` MUST NOT carry `signed`, `executed` (outside `not executed`), `auto-incorporated`, `active dpa`, or `in force` in its public status cell, and MUST contain an explicit open/pending cue (`not executed`, `execution open`, `pending`, `verification pending`, or `in progress`).
    4. Zero internal-artifact leakage across BOTH canonical `docs/legal/sub-processors.md` and mirror `plugins/soleur/docs/pages/legal/sub-processors.md` (`#\d+`, `PR\s+#`, `ADR-\d+`, `\bTBD\b`, `\bTODO\b`, `knowledge-base/`, `soleur-web-\d`, `soleur-git-data`, `soleur-registry`, `soleur-inngest`, `10\.0\.1\.`, `2457081`, `2734275`).
    5. Buttondown SCC-only honesty: Buttondown's public row must NOT contain `DPF` or `Data Privacy Framework` (except negated `"not EU-US DPF"` / `"no DPF"`).
  - Prints `SUBPROCESSORS_PARITY_OK posture=<N> public=<M>` on stdout and exits `0`.
- Create **`scripts/lint-subprocessors-parity.test.sh`** (synthesized temp-dir fixtures, >=12 cases covering baseline, live repo, missing vendor, extra vendor, `NOT EXECUTED` overclaim, `PENDING` overclaim, internal-artifact leak on canonical & mirror, Buttondown DPF overclaim, vacuity floor breach, missing file rc=2, malformed table rc=2, duplicate vendor; direct-exit anti-vacuity conservation check compatible with `scripts/guard-vacuity-floor.test.sh`).
- Register in **`scripts/test-all.sh`** (immediately after `scripts/lint-legal-registers-live`) and **`scripts/lib/test-affected-paths.sh`** (`ALWAYS_ON_SUITES`, immediately after `scripts/lint-legal-registers-*`).

### 6. `/legal/` Hub Refresh & `.pen` Wireframe (`FR-6`, `Closes #14130`)
- Commit **`knowledge-base/product/design/legal/wave-3a-legal-hub-and-sub-processors.pen`** containing desktop (`1440px`) and mobile (`390px`) wireframes for:
  - `/legal/` hub: hero + intro + **Platform & Data Protection (8)** 3-col/1-col grid + **Open-Source Contributors (2)** 2-col/1-col grid.
  - `/legal/sub-processors/` page: hero + overview + responsive sub-processor table (horizontal scroll on `390px`) + 30-day advance notice box.
- Update **`plugins/soleur/docs/pages/legal.njk`**:
  - Reuse existing `.category-section`, `.category-header`, `.category-title`, `.category-count`, `.catalog-grid`, `.component-card.community-card-link`, and `.card-dot` classes (zero CSS edits required; zero critical CSS inflation).
  - Replace stale intro and 3 stale cards (`Privacy Policy`, `Cookie Policy`, `Data Protection Disclosure`) with Guard-1-clean Segment B copy covering both the Web Platform (`app.soleur.ai`) and local Plugin CLI.
  - Add the 10th `Sub-processors` card linking `/legal/sub-processors/`.
  - Group into **Platform & Data Protection (`category-count`: `8`)** and **Open-Source Contributors (`category-count`: `2`)**.

### 7. GDPR Gate & CLO Attestation (`FR-7`)
- Run `soleur:gdpr-gate` on the full Wave 3A-1 diff (target: 0 unresolved Critical findings).
- Commit **`knowledge-base/legal/audits/2026-12-counsel-review-wave-3a-1-subprocessors-legal-hub.md`** (internal v1 CLO attestation conditioned on merge of PR #14226, following `2026-12-counsel-review-14087.md` format, clean of `Art. 4(12)`/`Art. 33`/`Art. 34` breach-register triggers so `scripts/lint-legal-registers.sh` passes 0 findings).

## Files to Edit

- `knowledge-base/legal/compliance-posture.md` (add Sentry row in `## Vendor DPA Status`, add `Sub-processors` + date refreshes in `## Legal Documents`, top-of-file PR comment, `#4350` Active/Completed rows)
- `scripts/encryption-posture-ledger.json` (link `Sentry` `providers[]` row to `"Sentry (Functional Software GmbH)"` / `"auto"`, refresh `retrieved_on`/`verify_by`/`notes`)
- `docs/legal/privacy-policy.md` (§5.14 Better Stack DPA URL `betterstack.com/dpa` + `**Last Updated:**` prepend)
- `plugins/soleur/docs/pages/legal/privacy-policy.md` (lockstep mirror edit + hero date `December 15, 2026`)
- `docs/legal/data-protection-disclosure.md` (§4.2 Better Stack DPA URL `betterstack.com/dpa` + `**Last Updated:**` prepend)
- `plugins/soleur/docs/pages/legal/data-protection-disclosure.md` (lockstep mirror edit + hero date `December 15, 2026`)
- `apps/web-platform/lib/legal/legal-doc-shas.ts` (repin `privacy-policy`, `data-protection-disclosure`; add `sub-processors`)
- `apps/web-platform/scripts/check-tc-document-sha.sh` (`EXPECTED_COUNT=10`, add `"sub-processors"` to `BODY_EQUIVALENCE_DOCS`)
- `scripts/lib/legal-normalise.sh` (add 3 `sub-processors` link rules to `collapse()`)
- `scripts/lib/legal-normalise.test.sh` (add `sub-processors` collapse unit check + bump live-smoke floor `>= 10`)
- `apps/web-platform/test/legal-doc-shas-guard.test.ts` (update `EXPECTED_COUNT=10` doc comment + add `sub-processors` mirror-drift test)
- `apps/web-platform/test/legal-doc-consistency.test.ts` (bump `DOCS.length >= 10`, add `"sub-processors"`, add Better Stack 404 regression sentinel)
- `plugins/soleur/docs/pages/legal.njk` (2-section IA `8` + `2`, Segment B intro & 3 rewritten cards, new `Sub-processors` card)
- `plugins/soleur/test/segment-b-positioning-guard.test.ts` (bump `derivedLegalPages.length >= 11`)
- `scripts/test-all.sh` (register `scripts/lint-subprocessors-parity-unit` and `scripts/lint-subprocessors-parity-live`)
- `scripts/lib/test-affected-paths.sh` (add both labels to `ALWAYS_ON_SUITES`)

## Files to Create

- `docs/legal/sub-processors.md` (canonical 10th legal document)
- `plugins/soleur/docs/pages/legal/sub-processors.md` (Eleventy mirror at `/legal/sub-processors/`)
- `scripts/lint-subprocessors-parity.py` (CI sub-processor parity & honesty guard)
- `scripts/lint-subprocessors-parity.test.sh` (mutation battery + anti-vacuity unit suite)
- `knowledge-base/product/design/legal/wave-3a-legal-hub-and-sub-processors.pen` (desktop `1440px` + mobile `390px` wireframe)
- `knowledge-base/legal/audits/2026-12-counsel-review-wave-3a-1-subprocessors-legal-hub.md` (internal v1 CLO attestation)

## Implementation Phases

### Phase 1: Wireframe & Failing Tests First (TDD RED)
- Author `knowledge-base/product/design/legal/wave-3a-legal-hub-and-sub-processors.pen` (desktop `1440px` + mobile `390px` artboards for `/legal/` and `/legal/sub-processors/`).
- Write `scripts/lint-subprocessors-parity.test.sh` (all 12+ mutation/live assertions + direct-exit anti-vacuity floor), add the `sub-processors` collapse unit assertions to `scripts/lib/legal-normalise.test.sh`, add the `sub-processors` body-drift case to `apps/web-platform/test/legal-doc-shas-guard.test.ts`, add the `DOCS >= 10` + Better Stack 404 regression assertions to `apps/web-platform/test/legal-doc-consistency.test.ts`, and bump `derivedLegalPages >= 11` in `plugins/soleur/test/segment-b-positioning-guard.test.ts`.
- Run the targeted suites and confirm RED before editing implementation/legal files.

### Phase 2: Sentry Parity & Better Stack 404 Fix (FR-1 & FR-2)
- Add `Sentry (Functional Software GmbH)` row to `knowledge-base/legal/compliance-posture.md` (`## Vendor DPA Status`) and link `Sentry` in `scripts/encryption-posture-ledger.json` (`compliance_posture_key: "Sentry (Functional Software GmbH)"`, `dpa_status: "auto"`).
- Run `python3 scripts/lint-encryption-posture.py --repo-sweep` and confirm exit 0.
- Fix `https://betterstack.com/legal/dpa` -> `https://betterstack.com/dpa` + lockstep `**Last Updated:**` prepends + mirror hero dates across canonical & mirror `privacy-policy.md` and `data-protection-disclosure.md`.

### Phase 3: Canonical & Mirror Sub-Processors + Lockstep Gates (FR-3 & FR-4)
- Author `docs/legal/sub-processors.md` and `plugins/soleur/docs/pages/legal/sub-processors.md` (0 normalized drift, dual-date mirror hero, `/legal/<slug>/` links on mirror, all 15 vendors, 30-day advance notice, zero internal artifacts, zero Guard 1 banned tokens).
- Extend `scripts/lib/legal-normalise.sh` `collapse()` with the 3 `sub-processors` rules.
- Recompute SHA-256 hashes (`sha256sum docs/legal/{privacy-policy,data-protection-disclosure,sub-processors}.md`), update `apps/web-platform/lib/legal/legal-doc-shas.ts`, bump `EXPECTED_COUNT=10`, and enrol `"sub-processors"` in `BODY_EQUIVALENCE_DOCS` in `apps/web-platform/scripts/check-tc-document-sha.sh`.
- Update `compliance-posture.md` (`last_updated`, top PR comment, `## Legal Documents`, `#4350` Active/Completed rows).

### Phase 4: Parity Linter, `/legal/` Hub Refresh & Runner Wiring (FR-5 & FR-6)
- Implement `scripts/lint-subprocessors-parity.py` reusing `scripts/lib/encryption_posture/guards_providers.py` helpers.
- Register `scripts/lint-subprocessors-parity-unit` and `scripts/lint-subprocessors-parity-live` in `scripts/test-all.sh` and `scripts/lib/test-affected-paths.sh`.
- Update `plugins/soleur/docs/pages/legal.njk` with the 2-section IA (`Platform & Data Protection (8)` + `Open-Source Contributors (2)`), Segment B copy, and the 10th `Sub-processors` card.

### Phase 5: Verification, Visual Check, GDPR Gate & CLO Attestation (FR-7)
- Run every targeted gate and verify exit 0:
  - `python3 scripts/lint-subprocessors-parity.py`
  - `bash scripts/lint-subprocessors-parity.test.sh`
  - `bash scripts/guard-vacuity-floor.test.sh`
  - `python3 scripts/lint-encryption-posture.py --repo-sweep`
  - `bash scripts/lint-encryption-posture.test.sh`
  - `bash apps/web-platform/scripts/check-tc-document-sha.sh`
  - `bash scripts/lib/legal-normalise.test.sh`
  - `bash scripts/lint-legal-mirror-drift-baseline.sh --base origin/main`
  - `bash scripts/lint-legal-scope-block-placement.sh --base origin/main`
  - `bash scripts/probe-legal-corpus-truth.sh`
  - `bash scripts/lint-legal-registers.sh`
  - `bash scripts/lint-orphan-test-suites.sh`
  - `bash scripts/test-all.sh --print-selection`
  - `cd apps/web-platform && npx vitest run test/legal-doc-shas-guard.test.ts test/legal-doc-consistency.test.ts`
  - `bun test plugins/soleur/test/segment-b-positioning-guard.test.ts plugins/soleur/test/seo-aeo-drift-guard.test.ts` (fresh Eleventy build)
- Capture desktop (`1440x900`) and mobile (`390x844`) Playwright screenshots of rendered `/legal/` and `/legal/sub-processors/` from the Eleventy build to verify zero overflow and visual fidelity against the `.pen` wireframe.
- Run `soleur:gdpr-gate` (0 unresolved Critical) and commit `knowledge-base/legal/audits/2026-12-counsel-review-wave-3a-1-subprocessors-legal-hub.md`, then re-run `bash scripts/lint-legal-registers.sh`.

## User-Brand Impact

- **If this lands broken, the user experiences:** A prospective Segment B SaaS founder or their legal counsel inspecting `soleur.ai/legal/` sees contradictory `"local-only tool"` disclosures, a broken 404 Better Stack DPA link, an omitted Sentry sub-processor, an unhonest `Signed`/`Executed` claim on an open vendor DPA (`Better Stack`, `Proton`, `GitHub`, `Doppler`, `Plausible`), or broken links/overflowing tables on `/legal/sub-processors/` — immediately eroding deal trust or creating an Article 13 / Article 28(2) GDPR inaccuracy.
- **If this leaks, the user's [data / workflow / money] is exposed via:** Publishing internal hostnames (`soleur-web-2`, `10.0.1.*`), Better Stack source IDs (`2457081`/`2734275`), or unredacted internal compliance telemetry on `soleur.ai/legal/sub-processors/` would expose operational infrastructure topology to external reconnaissance; overclaiming a `NOT EXECUTED` DPA as executed would misrepresent Jikigai's legal transfer and processing posture to Design Partners.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** A single prospective founder or supervisory-authority check hitting a false DPA execution claim, omitted active processor, or contradictory `"local-only"` disclosure causes immediate commercial/regulatory harm rather than merely degrading aggregate metrics.
- **Sign-off:** `requires_cpo_signoff: true` in frontmatter; CPO reviewed and aligned in brainstorm (`## Domain Review (carry-forward)`); `soleur:engineering:review:user-impact-reviewer` runs at PR review time.

## Domain Review (carry-forward)

**Domains assessed in brainstorm (2026-12-15):** Legal (CLO), Product (CPO), Engineering (CTO), Finance (CFO), Marketing (CMO). `ROADMAP_DRIFT=none`.

- **Legal (CLO):** Audited live `https://betterstack.com/terms` + `https://betterstack.com/dpa` (404 on `/legal/dpa`, entity verification open on `#7529`/`#7825`); flagged missing Sentry row in `compliance-posture.md`; ruled `TC_VERSION = "2.6.2"` stays untouched in Wave 3A (`3.0.0` reserved for Gate B after external counsel review); requires `soleur:gdpr-gate` (0 Critical), honest non-overclaim on `NOT EXECUTED`/`PENDING` rows, Buttondown EU SCCs Module 2 only, and internal v1 CLO attestation at Phase 5.5.
- **Engineering (CTO):** Ruled canonical `https://soleur.ai/legal/sub-processors/` now and deferred `security.soleur.ai` subdomain redirect (`seo-rulesets.tf` 10/10 Cloudflare Free slots full); specified lockstep SHA/mirror/normaliser/parity guard architecture (`EXPECTED_COUNT=10`, `BODY_EQUIVALENCE_DOCS`, `legal-normalise.sh` `collapse()`, `lint-subprocessors-parity.py`, `lint-encryption-posture.py` Sentry lockstep).
- **Product (CPO):** Required retiring `"local-only tool"` / `"local-first architecture, no telemetry"` cards on `legal.njk` (`#14130`), 2-section IA (`Platform & Data Protection (8)` + `Open-Source Contributors (2)`), clean founder-readable projection on `/legal/sub-processors/` (zero raw IaC telemetry/PR numbers), and a desktop + `390px` mobile `.pen` wireframe (`wg-ui-feature-requires-pen-wireframe`).
- **Marketing (CMO):** Drafted Guard-1-clean Segment B General-register copy for `legal.njk` intro and all 3 rewritten cards (`Privacy Policy`, `Cookie Policy`, `Data Protection Disclosure`) plus `Sub-processors` card; confirmed zero CaaS/banned-claim collisions.
- **Finance (CFO):** Confirmed zero recurring spend or vendor tier change in Wave 3A-1 (all vendor billing/VAT/tax questions route to Wave 3A-2's *expert-comptable* questionnaire and parallel operator vendor-execution checks).

## Observability

```yaml
liveness_signal:
  what: "CI parity guard scripts/lint-subprocessors-parity.py (Layer 5 build/CI gate) + check-tc-document-sha.sh + lint-legal-mirror-drift-baseline.sh + segment-b-positioning-guard.test.ts running on every PR and merge-queue commit, plus live soleur.ai Cloudflare Pages HTTP 200 deployment for /legal/ and /legal/sub-processors/"
  cadence: "every PR, merge_group, push to main, and weekly scheduled-terraform-drift.yml encryption-posture sweep"
  alert_target: "GitHub Actions required `test` and `tc-document-sha-guard` status checks + Cloudflare Pages deploy workflow status"
  configured_in: "scripts/test-all.sh, scripts/lib/test-affected-paths.sh, apps/web-platform/scripts/check-tc-document-sha.sh, scripts/lint-subprocessors-parity.py"
error_reporting:
  destination: "GitHub Actions CI step annotations (`::error::` / non-zero exit codes in `test` and `tc-document-sha-guard`) — static Eleventy pages and CI linters have zero runtime Next.js server path"
  fail_loud: "lint-subprocessors-parity.py exits 1 on vendor drift, open-DPA status overclaim, internal-artifact leakage, or vacuity-floor breach, and exits 2 on missing/unparseable files (never vacuous 0); check-tc-document-sha.sh exits 1 on canonical/mirror body drift or stale LEGAL_DOC_SHAS"
failure_modes:
  - mode: "New vendor added to compliance-posture.md without updating docs/legal/sub-processors.md (or vice versa)"
    detection: "Layer 5 CI (`scripts/lint-subprocessors-parity-live` in `scripts/test-all.sh`, ALWAYS_ON_SUITES)"
    alert_route: "Blocks PR and merge_group required `test` check with explicit missing-vendor diagnostic"
  - mode: "Open DPA row (NOT EXECUTED / PENDING / verification pending) misrepresented as Signed/Executed publicly"
    detection: "Layer 5 CI (`scripts/lint-subprocessors-parity.py` status-overclaim check)"
    alert_route: "Blocks PR and merge_group required `test` check naming the offending vendor and cell"
  - mode: "Internal hostname, issue/PR number, ADR ID, or knowledge-base path leaked onto public /legal/sub-processors/"
    detection: "Layer 5 CI (`scripts/lint-subprocessors-parity.py` leakage regex over both canonical and Eleventy mirror)"
    alert_route: "Blocks PR and merge_group required `test` check naming file and matched token"
  - mode: "Canonical docs/legal/sub-processors.md drifts from Eleventy mirror or LEGAL_DOC_SHAS becomes stale"
    detection: "Layer 5 CI (`apps/web-platform/scripts/check-tc-document-sha.sh` BODY_EQUIVALENCE_DOCS + `scripts/lint-legal-mirror-drift-baseline.sh`)"
    alert_route: "Blocks PR and merge_group required `tc-document-sha-guard` and `test` checks"
  - mode: "Banned marketing/compliance claim (e.g., SOC 2 Type II, GDPR-compliant, secures, CaaS) introduced on /legal/ or /legal/sub-processors/"
    detection: "Layer 5 CI (`plugins/soleur/test/segment-b-positioning-guard.test.ts` over built Eleventy HTML)"
    alert_route: "Blocks PR and merge_group required `test` check with exact page and rule ID"
logs:
  where: "GitHub Actions CI run logs for `test` and `tc-document-sha-guard` + Cloudflare Pages build logs (no runtime server logs emitted by static Eleventy pages)"
  retention: "GitHub Actions 90-day log retention + git history for canonical legal documents and CLO audit attestations"
discoverability_test:
  command: python3 scripts/lint-subprocessors-parity.py
  expected_output: "SUBPROCESSORS_PARITY_OK"
```

## Guard Contract

### Guard 1 — Bidirectional Sub-Processor Parity, Non-Overclaim & Leakage Boundary

**Property.** `docs/legal/sub-processors.md` and `plugins/soleur/docs/pages/legal/sub-processors.md` stay in 1:1 vendor parity with `knowledge-base/legal/compliance-posture.md` (`## Vendor DPA Status`), never overclaim execution on open DPAs, never leak internal artifacts, never claim DPF for Buttondown, and stay byte-equivalent after normalization.

**Assembly.** Four coupled chokepoints enforce this property: `scripts/lint-subprocessors-parity.py` (parity, non-overclaim, leakage, vacuity floors), `apps/web-platform/scripts/check-tc-document-sha.sh` (`EXPECTED_COUNT=10`, `BODY_EQUIVALENCE_DOCS`, `LEGAL_DOC_SHAS`), `scripts/lint-encryption-posture.py` (Sentry `providers[]` <-> `compliance-posture.md` parity), and `plugins/soleur/test/segment-b-positioning-guard.test.ts` (built-HTML claims/CaaS scan across all 11 `/legal/` pages).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove `Sentry (Functional Software GmbH)` from `docs/legal/sub-processors.md` | RED (`lint-subprocessors-parity.py` rc=1) |
| 2 | Add an unlisted vendor to `docs/legal/sub-processors.md` not in `compliance-posture.md` | RED (`lint-subprocessors-parity.py` rc=1) |
| 3 | Label `Better Stack s.r.o.` (`NOT EXECUTED`) or `GitHub Inc` (`PENDING`) as `Signed` or `Auto-incorporated` in `docs/legal/sub-processors.md` | RED (`lint-subprocessors-parity.py` rc=1) |
| 4 | Insert `#7529`, `ADR-343`, `knowledge-base/`, `TBD`, or `soleur-web-2` into canonical or mirror `sub-processors.md` | RED (`lint-subprocessors-parity.py` rc=1) |
| 5 | Edit prose in `plugins/soleur/docs/pages/legal/sub-processors.md` without matching edit in `docs/legal/sub-processors.md` | RED (`check-tc-document-sha.sh` `sub-processors body drift`, rc=1) |
| 6 | Leave `Sentry` as `not-in-dpa-table` in `scripts/encryption-posture-ledger.json` after adding `Sentry (Functional Software GmbH)` to `compliance-posture.md` | RED (`lint-encryption-posture.py` MB-P3 dodge guard, rc=1) |
| 7 | Stub `fail()` in `scripts/lint-subprocessors-parity.test.sh` to a no-op | RED (`guard-vacuity-floor.test.sh` conservation check, rc=1) |

## Scope Check

### Ask Mapping

| # | Spec Requirement | Plan Item | Status |
|---|---|---|---|
| 1 | FR-1 (Sentry parity in `compliance-posture.md` + `encryption-posture-ledger.json`) | Proposed Solution §1 / Phase 2 | mapped |
| 2 | FR-2 (Better Stack 404 URL fix across canonical + mirror `privacy-policy.md` & `data-protection-disclosure.md` + `LEGAL_DOC_SHAS`) | Proposed Solution §2 / Phase 2 & 3 | mapped |
| 3 | FR-3 (Canonical + mirror `sub-processors.md` at `/legal/sub-processors/`, `#4350`) | Proposed Solution §3 / Phase 3 | mapped |
| 4 | FR-4 (Lockstep legal gates: `LEGAL_DOC_SHAS`, `EXPECTED_COUNT=10`, `BODY_EQUIVALENCE_DOCS`, `legal-normalise.sh`, tests) | Proposed Solution §4 / Phase 1 & 3 | mapped |
| 5 | FR-5 (`scripts/lint-subprocessors-parity.py` + `.test.sh` + `test-all.sh` registration) | Proposed Solution §5 / Phase 1 & 4 | mapped |
| 6 | FR-6 (`/legal/` hub refresh in `legal.njk` + `.pen` wireframe, `#14130`) | Proposed Solution §6 / Phase 1 & 4 | mapped |
| 7 | FR-7 (`soleur:gdpr-gate` + CLO Phase 5.5 attestation) | Proposed Solution §7 / Phase 5 | mapped |

### Split Assessment

- Wave 3A was already explicitly split per operator decision (2026-12-15) into two clean sequential PRs: **Wave 3A-1 (PR #14226, FR-1..FR-7)** and **Wave 3A-2 (follow-up PR, FR-8..FR-12)**.
- Wave 3A-1 touches 22 files (16 edited, 6 created), cohesive around public `/legal/` surfaces and mechanical parity guards -> **single PR (`#14226`)**.

## Acceptance Criteria

- [ ] **AC1 (FR-1):** `Sentry (Functional Software GmbH)` row exists in `knowledge-base/legal/compliance-posture.md` (`## Vendor DPA Status`, 15 total rows, existing rows' columns 1–5 untouched), `scripts/encryption-posture-ledger.json` links `Sentry` to `"Sentry (Functional Software GmbH)"` / `"auto"`, and `python3 scripts/lint-encryption-posture.py --repo-sweep` exits 0.
- [ ] **AC2 (FR-2):** Zero occurrences of `https://betterstack.com/legal/dpa` remain across `docs/legal/` and `plugins/soleur/docs/pages/legal/`; all 4 live Better Stack DPA links point to `https://betterstack.com/dpa`; Better Stack retains honest `NOT EXECUTED` / `#7529` posture; `LEGAL_DOC_SHAS` and `**Last Updated:**` chains are updated in lockstep; `TC_VERSION` stays `2.6.2`.
- [ ] **AC3 (FR-3):** `docs/legal/sub-processors.md` and `plugins/soleur/docs/pages/legal/sub-processors.md` exist, project all 15 `compliance-posture.md` vendors with honest open-DPA statuses, document 30-day advance notice (`legal@jikigai.com`), leak zero internal artifacts, and pass Guard 1 with zero violations.
- [ ] **AC4 (FR-4):** `apps/web-platform/scripts/check-tc-document-sha.sh` (`EXPECTED_COUNT=10`, `"sub-processors"` in `BODY_EQUIVALENCE_DOCS`), `scripts/lib/legal-normalise.sh` (`collapse()` rules), `scripts/lib/legal-normalise.test.sh`, `apps/web-platform/test/legal-doc-shas-guard.test.ts`, `apps/web-platform/test/legal-doc-consistency.test.ts`, and `scripts/lint-legal-mirror-drift-baseline.sh` all exit 0.
- [ ] **AC5 (FR-5):** `python3 scripts/lint-subprocessors-parity.py` exits 0 printing `SUBPROCESSORS_PARITY_OK`, `bash scripts/lint-subprocessors-parity.test.sh` passes >=12 mutation/live assertions, `bash scripts/guard-vacuity-floor.test.sh` passes, and `bash scripts/lint-orphan-test-suites.sh` confirms both suites are wired into `scripts/test-all.sh` and `scripts/lib/test-affected-paths.sh`.
- [ ] **AC6 (FR-6):** `knowledge-base/product/design/legal/wave-3a-legal-hub-and-sub-processors.pen` (desktop `1440px` + mobile `390px`) is committed; `plugins/soleur/docs/pages/legal.njk` uses the 2-section IA (`Platform & Data Protection (8)` + `Open-Source Contributors (2)`), retires `"local-only tool"` / plugin-only card text, links `/legal/sub-processors/`, and passes `segment-b-positioning-guard.test.ts` (`>= 11` legal pages) + `seo-aeo-drift-guard.test.ts` + desktop/mobile screenshot check.
- [ ] **AC7 (FR-7):** `soleur:gdpr-gate` reports 0 unresolved Critical findings, `knowledge-base/legal/audits/2026-12-counsel-review-wave-3a-1-subprocessors-legal-hub.md` is committed, and `bash scripts/lint-legal-registers.sh` + `bash scripts/probe-legal-corpus-truth.sh` exit 0.

## References

- Brainstorm: [2026-12-15-wave-3a-legal-gate-a-french-counsel-packet-brainstorm.md](../../brainstorms/2026-12-15-wave-3a-legal-gate-a-french-counsel-packet-brainstorm.md)
- Spec: [spec.md](../../specs/feat-wave-3a-legal-gate-a-french-counsel-packet/spec.md)
- Decision challenges: [decision-challenges.md](../../specs/feat-wave-3a-legal-gate-a-french-counsel-packet/decision-challenges.md)
- Issues: Ref #13980, Closes #4350, Closes #14130, Ref #7529, Ref #7825, Ref #7465, Ref #13767
- Draft PR: #14226
