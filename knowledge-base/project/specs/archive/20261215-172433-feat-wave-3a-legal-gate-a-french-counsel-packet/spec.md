---
title: "Wave 3A: Legal Gate A & External French-Counsel Review Packet"
date: 2026-12-15
status: draft
epic: 13980
branch: feat-wave-3a-legal-gate-a-french-counsel-packet
lane: cross-domain
brand_survival_threshold: single-user incident
brainstorm: knowledge-base/project/brainstorms/2026-12-15-wave-3a-legal-gate-a-french-counsel-packet-brainstorm.md
---

# Spec: Wave 3A — Legal Gate A & External French-Counsel Review Packet

## Goal

Clear the in-repo half of **Segment B Legal Gate A (`Ref #13980`)** and produce the external French-counsel and French *expert-comptable* review packets (deadline `2027-01-15`) across two sequential PRs (**Wave 3A-1** and **Wave 3A-2**), without touching `TC_VERSION` (`2.6.2`) or admitting any non-Jikigai Design Partner onto production before counsel sign-off and vendor DPA execution.

## User-Brand Impact

- **Artifact:** `soleur.ai/legal/` (`#14130`), `soleur.ai/legal/sub-processors/` (`#4350`), canonical legal notices (`privacy-policy.md`, `data-protection-disclosure.md`), Gate A Design Partner Agreement & Customer DPA drafts, Art. 30 registers, and external expert questionnaires.
- **Vector:** Public legal contradictions (`"local-only tool"`, 404 Better Stack DPA link, omitted Sentry sub-processor) or unvalidated French-law `"operates"` / Art. 1170 / Art. 28 terms causing a customer production/data incident, uncapped French-law liability, or immediate commercial trust collapse.
- **Threshold:** `single-user incident`.

## Functional Requirements

### Wave 3A-1 — Public `/legal/` Trust Fixes & Sub-Processor SSOT (PR 1)

- **FR-1 (Sentry Parity):** Add the missing `Sentry (Functional Software GmbH)` row to `knowledge-base/legal/compliance-posture.md` (`## Vendor DPA Status`, preserving columns 1–5) and update `scripts/encryption-posture-ledger.json` in lockstep so `python3 scripts/lint-encryption-posture.py --repo-sweep` exits 0.
- **FR-2 (Better Stack 404 URL Fix):** Replace broken `https://betterstack.com/legal/dpa` (HTTP 404) with `https://betterstack.com/dpa` across canonical and Eleventy mirror `docs/legal/privacy-policy.md` and `docs/legal/data-protection-disclosure.md`, updating `LEGAL_DOC_SHAS` and `**Last Updated:**` chains in lockstep without claiming `AUTO`/executed status until Jikigai's invoice entity (`#7529`) is verified.
- **FR-3 (Public Sub-Processor Page — `#4350`):** Create canonical `docs/legal/sub-processors.md` and Eleventy mirror `plugins/soleur/docs/pages/legal/sub-processors.md` (`permalink: legal/sub-processors/`) with founder-readable columns (Entity, Purpose/Role, Processing Region, Transfer/DPA Safeguard, Status/Link, Scope) and 30-day advance notice (`legal@jikigai.com`), zero internal hostnames/PR numbers/IaC telemetry, zero Guard 1 banned claims or CaaS terms.
- **FR-4 (Lockstep Legal Gates):** Enrol `"sub-processors"` in `BODY_EQUIVALENCE_DOCS`, add `"sub-processors"` SHA to `apps/web-platform/lib/legal/legal-doc-shas.ts`, bump `EXPECTED_COUNT=10` in `apps/web-platform/scripts/check-tc-document-sha.sh` (+ `legal-doc-shas-guard.test.ts`), and add `sub-processors.md` / `/legal/sub-processors/` rules to `scripts/lib/legal-normalise.sh` `collapse()`.
- **FR-5 (Sub-Processor CI Parity Guard):** Add `scripts/lint-subprocessors-parity.py` + `scripts/lint-subprocessors-parity.test.sh` (registered in `scripts/test-all.sh`) enforcing bidirectional vendor parity with `compliance-posture.md`, no status overclaim on `NOT EXECUTED`/`PENDING` rows, zero internal-artifact leakage (`#\d+`, `PR #`, `ADR-`, `TBD`, `knowledge-base/`), and non-vacuity floors (`>=8` public rows, `>=14` posture rows).
- **FR-6 (`/legal/` Hub Refresh & Wireframe — `#14130`):** Commit desktop + `390px` mobile `.pen` wireframe (`knowledge-base/product/design/legal/wave-3a-legal-hub-and-sub-processors.pen`), update `plugins/soleur/docs/pages/legal.njk` intro copy and 3 stale cards (Privacy Policy, Cookie Policy, Data Protection Disclosure) to Segment B General-register copy, add the 10th `Sub-processors` card (`category-count` = `10`), and group cards cleanly into **Platform & Data Protection (8)** and **Open-Source Contributors (2)**.
- **FR-7 (CLO Attestation & GDPR Gate):** Run `soleur:gdpr-gate` (0 unresolved Critical) and commit internal v1 CLO attestation under `knowledge-base/legal/audits/`.

### Wave 3A-2 — Gate A Counsel Packet, Drafts & Outbound Expert Questionnaires (PR 2)

- **FR-8 (Customer DPA Template Cleanup):** Fix all 6 factual defects in `knowledge-base/legal/data-processing-agreement-template.md` (Segment B dual-mode Anthropic primary + BYOK exception; Buttondown US/SCCs-M2-only; Hetzner `hel1` LUKS + `#8624`; Better Stack alignment; remove inline draft/superseded markers; align §12 liability cap) while preserving `status: draft-pending-counsel-review`, `not_yet_executed: true`, and passing `scripts/check-tom4-rls-posture.sh`.
- **FR-9 (Segment B Design Partner Agreement Draft):** Author `knowledge-base/legal/segment-b-design-partner-agreement-draft.md` (marked `DRAFT — DO NOT SEND`) containing a 1-page plain-language Founder Summary, bilateral Design Partner Agreement (*obligation de moyens*, 100% direct founder-owned 3P infra accounts, regulated-data warranty + indemnity, non-certification disclaimer, Mon–Fri CET business-hours boundaries, founder IP ownership, monthly hard cap with absorbed minor in-flight overrun), and Access & Service Boundaries Schedule.
- **FR-10 (Internal Wave 3A Counsel Brief):** Author `knowledge-base/legal/audits/2026-12-wave-3a-counsel-brief.md` compiling CTO-verified data flows, CMO's 3-choice `"operates"` matrix (`#14090` O1 Option B vs 29-char Fallback A `"ships, monitors and maintains"` vs Fallback B `"ships, fixes and maintains"`, plus `"We operate the agentic software factory"` H2 and 11-file + 2-banner sync blast radius), CFO's 5 commercial/tax blocks, and CLO's standing arms-length triggers (`#7670`, `kb-semantic-search`, `web-2`/git-data D31, PA-38, PA-40).
- **FR-11 (Registers Readiness):** Append-only updates to `knowledge-base/legal/article-30-register.md` and `knowledge-base/legal/article-30-2-register.md` (reserving Design Partner processing record `P-4`), plus DPA execution register readiness (0 signed rows, passing `lint-legal-registers.sh` and `tenant-dpa-register-guard.sh`).
- **FR-12 (Two Outbound Expert Questionnaires):** Generate two role-only questionnaires via `soleur:questionnaire-generate` under `knowledge-base/project/questionnaires/` (`status: draft`, `needed_by: 2027-01-15`, passing `lint-questionnaire-identity.sh` and `redact-sentinel.sh`):
  1. French commercial & data-protection counsel (hero `"operates"` / Art. 1170, Design Partner Agreement + ToS v3, Customer DPA / Anthropic ZDR / Chapter V).
  2. French *expert-comptable* / tax advisor (EU B2B VAT reverse-charge, B2B-only entity gate, CGI Art. 267-II-2° *débours*, US economic nexus, monthly credit allowance classification, Readiness Assessment *prestation d'audit* vs *acompte*).

## Non-Goals (Deferred Out of Wave 3A)

- `security.soleur.ai` Cloudflare DNS/Bulk Redirect & Better Stack monitor (deferred to post-Gate-A infra PR).
- `TC_VERSION = "3.0.0"` self-serve ToS v3 publication (Gate B, after external counsel returns).
- Least-privilege customer GitHub App, Takeover/Offboarding runbook, and 4-person ops upgrades (Wave 3B).
- MFA AAL2, real-time credit/cap ledger + kill switch, pre-LLM redaction, and off-hot-path WORM audit log (Wave 3C).
