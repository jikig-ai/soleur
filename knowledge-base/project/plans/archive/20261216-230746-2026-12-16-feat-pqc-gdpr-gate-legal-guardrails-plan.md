---
title: "feat(pqc): add soleur-authored PQC layer to gdpr-gate and PQC over-claim guardrails to legal-audit and legal-generate"
date: 2026-12-16
slug: feat-pqc-gdpr-gate-legal-guardrails
branch: feat-one-shot-13776-pqc-gdpr-legal-guardrails
issue: 13776
closes: [13776]
epic: 13780
type: feat
priority: p2-medium
domain: legal
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat(pqc): Add Soleur-Authored PQC Layer to `gdpr-gate` and PQC Over-Claim Guardrails to `legal-audit` and `legal-generate` (`#13776`)

## Enhancement Summary

**Deepened on:** 2026-12-16
**Sections enhanced:** Technical Approach (exact CLO-approved wording for all 6 plugin files), Guard Contract (2 structural guards with 8 mutation rows), Research Insights (live repo verification, AC24 token headroom, NOTICE parser verification, open code-review overlap), Observability, and Test Scenarios.
**Agents & authorities consulted:** `soleur:legal:clo` (live read-only CLO legal-risk ruling over worktree evidence), `ADR-343`, `plugins/soleur/skills/plan/references/pqc-posture-defaults.md`, `plugins/soleur/skills/review/references/pqc-review-rubric.md`, `knowledge-base/engineering/policies/content-vendoring.md`, `docs/legal/disclaimer.md` (§2.2, §2.3, §8b), W2.2 learning `2026-12-15-pqc-agent-contracts-codeql-comment-stripping-and-fips-ig-ds.md`.

### Key Improvements

1. **CLO legal-risk rulings integrated across all 4 deliverables:** Recorded 5 formal `operator (legal-risk)` rulings in `knowledge-base/project/specs/feat-one-shot-13776-pqc-gdpr-legal-guardrails/decision-challenges.md` covering `crypto-pqc.md` provenance/freshness/non-`Critical` boundary, `legal-compliance-auditor.md` `[HIGH]` PQC Over-Claim Check (GDPR Art. 5(1)(a)/5(2)/32, FTC Act §5, EU UCPD 2005/29/EC), `legal-document-generator.md` blanket-claim prohibition across both `template-fill` and `from-scratch` arms with `docs/legal/disclaimer.md` §2.2/§2.3/§8b preservation, `clo.md` GDPR Art. 32 evolving "state of the art" / EU PQC Roadmap governance, and the `#13776` vs. `#13779` scope boundary.
2. **Exact `PQC-01`..`PQC-03` check-ID alignment preserved against `#13776`:** Reconciled check numbering verbatim to Issue `#13776`: `PQC-01` (`Important`) = new long-lived asymmetric key wrapping (`RSA-OAEP`, classical `X25519`/`age`) without hybrid ML-KEM; `PQC-02` (`Suggestion`) = new TLS/SSH config pinning classical-only cipher suites / KEX curves blocking hybrid PQC negotiation; `PQC-03` (`Important`) = legal/copy diff asserting PQC claims without a verified ledger/evidence pointer. `Critical` remains reserved exclusively for `GDPR-Art-9`.
3. **Hidden CI/test invariants verified and protected up front:**
   - **Top-level `NOTICE` `last-verified: 2026-12-07` stays untouched (ADR-203):** Owned solely by the weekly Inngest `cron-content-vendor-drift` attestation for upstream `goSprinto` files. `crypto-pqc.md`'s freshness stamp (`last-verified: 2026-12-16`) lives on line 2 of `crypto-pqc.md` AND as an indented per-item key inside `soleur-authored:` in `NOTICE` — verified against `notice-frontmatter.sh` (`cmd_field` ignores indented keys via `/^[[:space:]]/ { next }`; `_emit_files` emits `<path>:<local-blob-sha>` cleanly).
   - **Provenance oracle (`vendor-pin-integrity.test.sh` TS6/TS7/TS8/TS13/TS14):** `crypto-pqc.md` line 1 MUST be `<!-- Soleur-authored — see NOTICE -->` (NOT the goSprinto attribution header), registered exclusively under `soleur-authored:` with exact `git hash-object --no-filters` `local-blob-sha` and mirrored in `## Soleur-authored layers`. `lefthook.yml` already covers `references/layers/crypto-pqc.md` via its gobwas subtree glob `plugins/soleur/skills/gdpr-gate/references/*.md`.
   - **Byte-identical YAML frontmatter on all 4 edited skill/agent files:** Keeps `SKILL_DESCRIPTION_WORD_BUDGET` at `2582/2605` (23 words headroom) and keeps `.grok/agents/`, `plugins/soleur/cursor/agents/`, `plugins/soleur/opencode/agents/`, `agents.manifest.json`, and `docs-agents-data.test.ts` at zero drift.
   - **Existing legal-agent test pins protected:** `legal-template-vendor-surface.test.ts` Guard 1b (bare-bracket residue scan and all 7 vendor-residue tokens — so PQC missing-evidence guidance in `legal-document-generator.md` explicitly forbids injecting bare `[TODO]`/`[INSERT]` brackets), `legal-recommended-tools.test.ts` (all 5 `recommended-tools.md#<anchor>` refs in `clo.md` untouched), `gdpr-gate.test.ts` AC24 token heuristic (`~1,882` -> `~1,935` / `4,000` tokens), `components.test.ts` (markdown link syntax only — zero backtick `references/...` refs in `SKILL.md`), `harness-parity-tree.test.ts` (canonical `soleur:<domain>:<name>` and `soleur:<skill>` IDs), and `agent-originality.test.ts` (role-tailored non-duplicated prose keeping pairwise 8-shingle Jaccard similarity well under 30%).
   - **Live factual accuracy (`compliance-posture.md`):** Better Stack's Art. 28(3) DPA (`#7529`) closed on `2026-12-16` (Wave 3A-2), so plugin prose cites `"open Art. 28(3) vendor DPA rows in knowledge-base/legal/compliance-posture.md"` rather than hardcoding ADR-343's `2026-12-08` count of `"5 open"`.

---

## Overview

Wave 2.4 (`#13776`, parent Epic `#13780`) embeds advisory Post-Quantum Cryptography (PQC) and anti-overclaim legal guardrails across Soleur's compliance and legal plugin surfaces (`soleur:gdpr-gate`, `soleur:legal:legal-compliance-auditor`, `soleur:legal:legal-document-generator`, and `soleur:legal:clo`), applying generically to both `jikig-ai/soleur` and external Soleur user repositories without mutating any upstream SHA-pinned `goSprinto` files, `knowledge-base/legal/art30-reverification-triggers.yml`, or published `docs/legal/**` documents.

## Problem Statement / Motivation

As Waves 0–2.3 (`#13767`, `#13773`, `#13774`, `#13775`) roll out hybrid PQC defaults across Soleur's engineering skills, agents, and verification scaffolding, two legal-risk gaps remain on the compliance and legal plugin layer:

1. **Premature / blanket PQC over-claim liability:** Engineers, founders, or AI-generated legal drafts can assert `"post-quantum encrypted"` or `"quantum-safe"` across a Privacy Policy, DPA, or `README.md` while classical hops, legacy fallbacks, or `vendor-blocked` / unexecuted-DPA sub-processors remain — creating immediate GDPR Art. 5(1)(a)/5(2)/32, FTC Act §5 (15 U.S.C. §45), and EU Unfair Commercial Practices Directive (2005/29/EC) liability even absent a security breach.
2. **No Art. 32 / Art. 25 PQC awareness in `soleur:gdpr-gate`:** `gdpr-gate` has no Harvest-Now-Decrypt-Later (HNDL) or PQC claim-hygiene checks, while its 8 upstream `goSprinto/compliance-skills` files are SHA-pinned in `NOTICE` and must remain untouched.

## Proposed Solution

1. Author a new `soleur-authored` layer at `plugins/soleur/skills/gdpr-gate/references/layers/crypto-pqc.md` with line-1 `<!-- Soleur-authored — see NOTICE -->`, `last-verified: 2026-12-16` freshness stamp, and three strictly advisory checks (`PQC-01` `Important`, `PQC-02` `Suggestion`, `PQC-03` `Important` — never `Critical`), register it under `soleur-authored:` in `plugins/soleur/skills/gdpr-gate/NOTICE` (with exact `git hash-object --no-filters` `local-blob-sha` and per-item `last-verified: 2026-12-16`, keeping top-level `last-verified: 2026-12-07` and all `lifted-files:` untouched), and wire it into `plugins/soleur/skills/gdpr-gate/SKILL.md`.
2. Add `### 6. Post-Quantum Cryptography (PQC) Over-Claim Check` (`[HIGH]`) to `plugins/soleur/agents/legal/legal-compliance-auditor.md` checking hop-level scope, transit-vs-at-rest class distinction, sub-processor / Art. 28(3) DPA alignment, and live runtime evidence + sign-off.
3. Add `### Post-Quantum Cryptography (PQC) Claims` under `## Claims Prohibition` in `plugins/soleur/agents/legal/legal-document-generator.md` forbidding auto-insertion of blanket PQC claims across both `template-fill` and `from-scratch` arms, defaulting to hop-scoped classical + symmetric TOM phrasing, and preserving `docs/legal/disclaimer.md` §2.2/§2.3/§8b advisory disclaimers and mandatory top/bottom `DRAFT` banners.
4. Append two governance Sharp Edges to `plugins/soleur/agents/legal/clo.md` referencing GDPR Art. 32's evolving "state of the art" and the EU Coordinated Implementation Roadmap for Post-Quantum Cryptography alongside the strict `disclosed_as: "not-publicly-claimed"` claimability gate until Wave 4 (`#13779`).
5. Extend `plugins/soleur/test/gdpr-gate.test.ts` for `crypto-pqc.md` and add a dedicated Bun contract & mutation regression suite `plugins/soleur/test/pqc-legal-guardrails.test.ts` mirroring W2.2 `plugins/soleur/test/pqc-agents.test.ts`.

## Non-Goals (Explicit Boundaries)

- **Zero public PQC disclosures or `docs/legal/**` edits:** All public legal documents, Eleventy mirrors (`plugins/soleur/docs/pages/legal/`), `article-30-register.md`, `legal-doc-shas.ts`, marketing pages, `README.md`, `llms.txt`, and UI remain untouched (`disclosed_as: "not-publicly-claimed"`). Measured CLO-attested disclosure and the mechanical C1–C6 whole-surface `public-security-claim-ledger.md` parser belong to Wave 4 (`#13779`).
- **Zero edits to forbidden/upstream files:** `knowledge-base/legal/art30-reverification-triggers.yml`, all 8 upstream `goSprinto` `lifted-files` in `plugins/soleur/skills/gdpr-gate/references/`, `NOTICE` top-level `last-verified: 2026-12-07` and `pinned-commit`, `AGENTS.md`, `AGENTS.rules.md`, and `legal-audit/SKILL.md` / `legal-generate/SKILL.md` remain untouched.
- **Zero YAML frontmatter edits or new model-visible skills:** Frontmatter on `gdpr-gate/SKILL.md`, `legal-compliance-auditor.md`, `legal-document-generator.md`, and `clo.md` stays byte-identical (zero `SKILL_DESCRIPTION_WORD_BUDGET` delta; zero harness-adapter regeneration).
- **Zero runtime stores/connections/crypto code changes:** Plan Phase 2.11 / deepen-plan §4.10 (`## Encryption Posture`) skips cleanly because this PR introduces no persistent store, network connection, or runtime crypto/TLS/SSH config file.

---

## Stack Skills

- `soleur:typescript-node` (applies to Bun TypeScript contract & regression tests in `plugins/soleur/test/gdpr-gate.test.ts` and `plugins/soleur/test/pqc-legal-guardrails.test.ts`)

---

## Research Insights

### Premise Validation (Phase 0.6)

- **Blocker `#13767` (W0.1 PQC ADR):** Verified **CLOSED** via PR `#13766` (`gh issue view 13767`). `ADR-343` is `status: accepted` at `knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md`. Sibling Wave 2 issues `#13773` (W2.1, PR `#14211`), `#13774` (W2.2, PR `#14244`), and `#13775` (W2.3, PR `#14258`) are all **CLOSED**; Wave 4 `#13779` is **OPEN**.
- **Collision pre-check (`collision-precheck.sh 13776`):** Returned `prs=14285 foreign=601922,601923,741737`. Verified via `gh pr view 14285` that PR `#14285` is our own draft branch (`WIP: feat-one-shot-13776-pqc-gdpr-legal-guardrails`, `isDraft: true`); foreign PIDs belong to an unrelated worktree (`feat-one-shot-14247-sentry-dataset-errors`) running `test-all.sh`. Zero duplicate `#13776` PRs.
- **Vocabulary check (`knowledge-base/project/glossary.md`):** Checked glossary entries (`Register`, `Lane`, `Shard`, `Ratchet`, `Plugin root`, `Seat`); none conflict with PQC legal terminology, which is settled by `ADR-343` and `plugins/soleur/skills/plan/references/pqc-posture-defaults.md`.
- **Target files & baseline test suites verified on `origin/main` (`c37e4e28be`):**
  - `plugins/soleur/skills/gdpr-gate/SKILL.md` (`32,799` bytes; AC24 runtime prompt subset = `6,527` chars / `~1,882` est. tokens vs. `4,000`-token cap; not in `skill-body-budget.json`).
  - `plugins/soleur/skills/gdpr-gate/NOTICE` (`8,394` bytes, currently missing trailing newline — open code-review nit `#10241`; `last-verified: 2026-12-07`; `8` `lifted-files` + `3` `soleur-authored`).
  - `plugins/soleur/agents/legal/legal-compliance-auditor.md` (`6,317` bytes, 110 lines, §§1–5).
  - `plugins/soleur/agents/legal/legal-document-generator.md` (`12,501` bytes, 134 lines; Guard 1b anchors verified in `legal-template-vendor-surface.test.ts`).
  - `plugins/soleur/agents/legal/clo.md` (`15,818` bytes, 124 lines; 5 `recommended-tools.md#...` anchors verified in `legal-recommended-tools.test.ts`).
  - `docs/legal/disclaimer.md` (§2.2 AI-Generated Code Disclaimer, §2.3 AI-Generated Legal Documents Disclaimer, §8b Automated Tooling — Advisory Static Analysis verified verbatim).
  - **Baseline suites measured green:** `vendor-pin-integrity.test.sh` (60/60), `notice-frontmatter.test.sh` (49 pass / 2 CI-only timing skipped), `vendor-bundle-coverage.test.sh` (31/31), `gdpr-gate.test.ts` (43 pass, 1 todo), `components.test.ts` (1,669 pass; `SKILL_DESCRIPTION_WORD_BUDGET` = `2582/2605`, 23 words headroom), `agent-originality.test.ts` + `harness-parity-tree.test.ts` + `legal-recommended-tools.test.ts` + `legal-template-vendor-surface.test.ts` + `gdpr-gate-repo-scan.test.ts` (542 pass), `c4-count-parity.test.sh` (13/13), and all 3 adapter `--check` scripts (`opencode-adapter ok`, `cursor-name-map ok`, `sync-grok-agent-compat.ts --check` exit 0).
- **Network-outage hypothesis check (Phase 1.4 / deepen-plan §4.5):** `SSH` and `kex` appear strictly as static-config lint rule subjects in `PQC-02` (not an SSH/network-connectivity outage diagnosis or Terraform SSH provisioner); `hr-ssh-diagnosis-verify-firewall` does not fire.
- **Architecture / C4 check (Phase 2.10):** Read `knowledge-base/engineering/architecture/diagrams/{model,views,spec}.c4` and ran `bash plugins/soleur/test/c4-count-parity.test.sh` (13/13 pass). Zero new actors, external systems, containers, skills, or agents are added (`skills`, `agents`, and `kb` containers and their counts are unchanged); no ADR or C4 model update is required.

### Property List & Cut List (Phase 0.6b — Mechanism Minimality Gate)

**Property List:**
1. `soleur:gdpr-gate` detects new long-lived classical-only asymmetric key wrapping (`PQC-01`, `Important`), classical-only TLS/SSH KEX/cipher pins (`PQC-02`, `Suggestion`), and unverified PQC claims in legal/copy diffs (`PQC-03`, `Important`) without escalating any PQC check to `Critical` or mutating upstream `goSprinto` files.
2. `crypto-pqc.md` is tamper-checked by `vendor-pin-integrity.sh` under `soleur-authored:` in `NOTICE` with an explicit `last-verified` freshness stamp that does not alter the upstream goSprinto `last-verified` date.
3. `soleur:legal:legal-compliance-auditor` flags blanket or unverified PQC claims in legal documents at `[HIGH]` (or `[CRITICAL]` on cross-document contradiction / plaintext hop) inline-only.
4. `soleur:legal:legal-document-generator` never auto-inserts blanket PQC claims, defaults to hop-scoped classical + symmetric TOM phrasing, preserves `docs/legal/disclaimer.md` §2.2/§2.3/§8b disclaimers + top/bottom `DRAFT` banners, and never injects bare `[bracket]` placeholders.
5. `soleur:legal:clo` frames GDPR Art. 32's evolving "state of the art" + EU PQC Roadmap alongside the zero-premature-public-claims (`disclosed_as: "not-publicly-claimed"`) boundary.
6. Automated unit and mutation tests fail closed if any of properties 1–5 regress.

**Cut List:**
- New standalone CI script / `public-security-claim-ledger.md` C1–C6 parser -> whole-surface mechanical gating -> already assigned to Wave 4 `#13779` (cut from `#13776` to avoid duplicating Wave 4 scope).
- Editing `legal-audit/SKILL.md` or `legal-generate/SKILL.md` -> agent-level PQC audit/drafting guardrails -> already delegated directly to `soleur:legal:legal-compliance-auditor` and `soleur:legal:legal-document-generator` via Task prompts (verified by reading both `SKILL.md` files; cut to stay within `#13776`'s 6-file scope and avoid unnecessary SKILL.md churn).
- Modifying `lefthook.yml` or `vendor-pin-verify.yml` -> pre-commit and PR-time integrity coverage for `crypto-pqc.md` -> already covered by existing subtree glob `plugins/soleur/skills/gdpr-gate/references/*.md` (verified in `vendor-pin-integrity.test.sh` TS13) and `plugins/soleur/skills/gdpr-gate/references/` anchor in `vendor-pin-verify.yml` (cut).

### Open Code-Review Overlap (Phase 1.7.5)

- `#10241` (*review: GDPR vendor attest on PR 9522* — "the diff also drops the trailing newline at the end of the NOTICE file. Non-blocking."): **Acknowledge (and incidentally resolve newline).** Restoring the standard POSIX trailing newline when editing `plugins/soleur/skills/gdpr-gate/NOTICE` cleans up the nit naturally; we do not auto-close `#10241` via `Closes #10241` because `#10241` is an older PR `#9522` review record.
- `#3531` (*[flake] marketing-content-drift.test.ts*): **Acknowledge — unrelated** (touches no files in this PR).

### Research Reconciliation — Spec vs. Codebase (Phase 1.7)

| Claim / Reference | Codebase Reality | Plan Response |
|---|---|---|
| ADR-343 §2 mentions `"5 open Art. 28(3) vendor DPAs"` (snapshot 2026-12-08) | `knowledge-base/legal/compliance-posture.md` closed Better Stack's Art. 28(3) DPA (`#7529`) on `2026-12-16` | Cite `"open Art. 28(3) vendor DPA rows in knowledge-base/legal/compliance-posture.md"` dynamically rather than hardcoding `"5"` |
| Brief references `disclaimer.md` §2.2/§2.3/§8b | Canonical file lives at `docs/legal/disclaimer.md` (mirrored at `plugins/soleur/docs/pages/legal/disclaimer.md`), NOT `plugins/soleur/skills/legal-generate/references/disclaimer.md` | Cite `docs/legal/disclaimer.md` §2.2, §2.3, and §8b accurately |
| Brief asks for `last-verified` freshness stamp on `crypto-pqc.md` in `NOTICE` | Top-level `NOTICE` `last-verified: 2026-12-07` is owned exclusively by the weekly Inngest cron for upstream goSprinto files (`ADR-203`, `content-vendoring.md` §6a); `notice-frontmatter.sh` `cmd_field` skips indented keys | Keep top-level `last-verified: 2026-12-07` untouched; place `last-verified: 2026-12-16` on line 2 of `crypto-pqc.md` AND as an indented key inside the `soleur-authored:` entry in `NOTICE` |
| ADR-343 §2 C5 names `#13776` and `#13779` for whole-surface PQC claim gating | `#13776` scope is explicitly advisory plugin guardrails (`gdpr-gate` `PQC-03`, `legal-audit`, `legal-generate`, `clo`); mechanical `public-security-claim-ledger.md` parser + required CI check + live disclosure live in Wave 4 `#13779` | Deliver advisory plugin guardrails in `#13776` and keep mechanical C1–C6 parser + `docs/legal/**` disclosure in `#13779` |

### Verify-the-Negative Pass (Deepen-Plan §4.45)

| Negative Claim in Plan | Verified File & Symbol | Verdict |
|---|---|---|
| Top-level `NOTICE` `last-verified` is unaffected by an indented `last-verified:` key under `soleur-authored:` | `plugins/soleur/skills/gdpr-gate/scripts/notice-frontmatter.sh` (`cmd_field`: `/^[[:space:]]/ { next }`; `_emit_files` only consumes `- path:` / `local-blob-sha:`) | **Confirms** |
| `crypto-pqc.md` never triggers upstream `goSprinto` blob verification (`--verify-upstream`) | `plugins/soleur/skills/gdpr-gate/scripts/vendor-pin-integrity.sh` (`--verify-upstream` reads `bash "$PARSER" upstream-files`, which reads `lifted-files` only) | **Confirms** |
| `crypto-pqc.md` never triggers `gdpr-gate` `Critical` escalation or `compliance-posture.md` writes | `plugins/soleur/skills/gdpr-gate/SKILL.md` (`Critical` reserved for `GDPR-Art-9`; `crypto-pqc.md` locks severities to `Important`/`Suggestion` and is verified by negative mutation test in `pqc-legal-guardrails.test.ts`) | **Confirms** |
| Byte-identical YAML frontmatter produces zero drift across Grok, Cursor, and OpenCode adapter stubs | `.grok/agents/soleur-legal-*.md` (embed only frontmatter + `Read` pointer); verified by all 3 `--check` scripts | **Confirms** |
| `legal-document-generator.md` PQC missing-evidence fallback cannot trip the bare-bracket emit residue scan | `plugins/soleur/test/legal-template-vendor-surface.test.ts` + `legal-generate/SKILL.md` Phase 2.5 (`grep -nP '\[[^\]]+\](../?!\()'`); new prose explicitly forbids `[TODO]`/`[INSERT]` brackets | **Confirms** |

---

## User-Brand Impact

- **If this lands broken, the user experiences:** AI-generated Privacy Policies, DPAs, or security copy emitted by `soleur:legal-generate` auto-inserting blanket `"post-quantum encrypted"` / `"quantum-safe"` claims that misrepresent classical or vendor-blocked hops; OR `soleur:gdpr-gate` emitting `Critical` alert-fatigue false positives / breaking pre-commit `vendor-pin-integrity` on every commit / giving Node 20/22 LTS `ecdhCurve` advice that crashes user TLS servers.
- **If this leaks, the user's [data / workflow / money] is exposed via:** Regulatory enforcement or deceptive-claims exposure (GDPR Art. 5(1)(a)/5(2)/32, FTC Act §5, EU UCPD 2005/29/EC) from publishing unverified PQC claims in customer-facing legal documents, or unmitigated Harvest-Now-Decrypt-Later (HNDL) capture on newly introduced classical-only asymmetric key-wrapping stores. Note on `--repo-scan` reachability: `scripts/repo-scan.sh` pre-filters through `SKILL.md` `## Path globs (canonical)`, so legal/copy docs, `README.md`, `llms.txt`, non-`auth` crypto modules, and infra TLS/SSH configs are documented as requiring explicit scoped `soleur:gdpr-gate "<paths-or-diff>"` or `soleur:legal-audit` runs (whole-surface mechanical C5 gating lands in Wave 4 `#13779`).
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Matches Epic `#13780` brainstorm and W2.2 `#13774` — a single founder publishing an unverified blanket PQC legal claim generated by Soleur, or hitting a production TLS crash from unsafe `ecdhCurve` advice, is an immediate single-user legal/trust incident rather than a merely cosmetic aggregate defect. (`requires_cpo_signoff: true` carried forward from the Epic `#13780` brainstorm CPO domain assessment; `soleur:engineering:review:user-impact-reviewer` runs at review time.)

---

## Files to Create & Edit

### Files to Create

1. `plugins/soleur/skills/gdpr-gate/references/layers/crypto-pqc.md` — Soleur-authored PQC & Art. 32 state-of-the-art layer (`PQC-01` `Important`, `PQC-02` `Suggestion`, `PQC-03` `Important`; never `Critical`; line 1 `<!-- Soleur-authored — see NOTICE -->`; line 2 `<!-- last-verified: 2026-12-16 -->`).
2. `plugins/soleur/test/pqc-legal-guardrails.test.ts` — Auto-discovered Bun contract & mutation regression suite pinning all 6 plugin artifacts (`crypto-pqc.md`, `NOTICE`, `gdpr-gate/SKILL.md`, `legal-compliance-auditor.md`, `legal-document-generator.md`, `clo.md`), using iterative `stripHtmlComments()`, `// window-assembly:` annotated `extractSection()`, population floors, severity-escalation negative tests, cross-section relocation mutations, and polarity-inversion mutations (zero `.github/workflows/` strings so zero `workflow-consumer-census.tsv` churn).

### Files to Edit

1. `plugins/soleur/skills/gdpr-gate/NOTICE` — Add `references/layers/crypto-pqc.md` under `soleur-authored:` with exact `git hash-object --no-filters` `local-blob-sha`, `status: soleur-authored`, and `last-verified: 2026-12-16`; update prose and `## Soleur-authored layers` table in lockstep; restore trailing newline at EOF. Do NOT touch `lifted-files:`, `pinned-commit`, or top-level `last-verified: 2026-12-07`.
2. `plugins/soleur/skills/gdpr-gate/SKILL.md` — Wire `[layers/crypto-pqc.md](../references/layers/crypto-pqc.md)` under `**Active layers (with \`check_id\` markers):**`, update active-layer count (`7` -> `8`) with explicit non-`Critical` note, and cross-link `PQC-03` in `## Boundary with sibling agents` using canonical `soleur:legal-audit` / `soleur:legal-generate` / `soleur:legal:clo` IDs. Frontmatter (`description:`), `## Path globs (canonical)`, `## Disclaimer`, and `DO NOT INCLUDE COLUMN VALUES` stay byte-identical.
3. `plugins/soleur/agents/legal/legal-compliance-auditor.md` — Append `### 6. Post-Quantum Cryptography (PQC) Over-Claim Check` (`[HIGH]` check covering hop-level scope, transit-vs-at-rest class distinction, sub-processor & open Art. 28(3) DPA alignment, and live runtime evidence + sign-off; inline-only output preserved). Frontmatter stays byte-identical.
4. `plugins/soleur/agents/legal/legal-document-generator.md` — Add `### Post-Quantum Cryptography (PQC) Claims (both \`template-fill\` and \`from-scratch\` arms)` under `## Claims Prohibition` forbidding blanket PQC auto-insertion, defaulting to hop-scoped classical + symmetric TOM wording, forbidding bare `[TODO]`/`[INSERT]` bracket injection, and explicitly preserving `docs/legal/disclaimer.md` §2.2/§2.3/§8b advisory disclaimers and mandatory top/bottom `DRAFT` banners. Frontmatter and all Guard 1b anchors stay byte-identical.
5. `plugins/soleur/agents/legal/clo.md` — Append 2 Sharp Edge bullets under `### 3. Sharp Edges` (before `## CI gates over \`docs/legal/**\` (#7387)`) covering GDPR Art. 32 evolving "state of the art" + EU Coordinated Implementation Roadmap for Post-Quantum Cryptography and the strict zero-premature-public-PQC-claims (`disclosed_as: "not-publicly-claimed"`) gate until Wave 4 (`#13779`). Frontmatter and all existing `recommended-tools.md#...` anchors stay byte-identical.
6. `plugins/soleur/test/gdpr-gate.test.ts` — Add `"references/layers/crypto-pqc.md"` to `SCRATCH_REFS` and `SOLEUR_AUTHORED_LAYERS`, generalize the `"2 written-from-scratch reference files exist"` test title to `"all written-from-scratch reference files exist"`, and add a structural layer-shape test for `crypto-pqc.md` (mirroring the existing `legal-consent.md` test).

---

## Technical Approach

### Shared Authoring Constraints

- **Role-tailored wording (`agent-originality.test.ts`):** Do NOT paste identical paragraphs across `legal-compliance-auditor.md`, `legal-document-generator.md`, and `clo.md`. Each file frames PQC through its distinct operational role (audit findings vs. drafting prohibitions vs. executive legal governance) so 8-word shingle Jaccard similarity stays well below 30%.
- **Canonical component IDs (`harness-parity-tree.test.ts`):** Every Soleur skill/agent mentioned in new prose uses its canonical ID (`soleur:gdpr-gate`, `soleur:legal-audit`, `soleur:legal-generate`, `soleur:legal:clo`, `soleur:legal:legal-compliance-auditor`, `soleur:legal:legal-document-generator`, `soleur:engineering:cto`).
- **Portable external-repo references:** Pair every Soleur-internal `ADR-343` citation with portable `[pqc-posture-defaults.md](../${CLAUDE_PLUGIN_ROOT}/skills/plan/references/pqc-posture-defaults.md)` and never couple external Soleur user repositories to `scripts/encryption-posture-ledger.json`.
- **Markdown link discipline (`components.test.ts`, `markdown-lint.sh`):** Use markdown links (never backtick `references/...` paths) in `gdpr-gate/SKILL.md`; keep blank lines around all bullet lists and fenced code blocks (`MD031`/`MD032`) and no interior spaces in backtick spans (`MD038`).

### 1. `plugins/soleur/skills/gdpr-gate/references/layers/crypto-pqc.md` (New File)

Author with exact Issue `#13776` check IDs (`PQC-01` = long-lived asymmetric key wrapping `Important`; `PQC-02` = classical-only TLS/SSH KEX/cipher pins `Suggestion`; `PQC-03` = unverified PQC claims in legal/copy diffs `Important`) and CLO-approved legal/technical content:

```markdown
<!-- Soleur-authored — see NOTICE -->
<!-- last-verified: 2026-12-16 -->

# Layer: Post-Quantum Cryptography & Art. 32 State of the Art

*Last verified: 2026-12-16 (Soleur-authored — tracked per-item in `NOTICE`, independent of upstream goSprinto `last-verified`). Portable posture reference: [pqc-posture-defaults.md](../${CLAUDE_PLUGIN_ROOT}/skills/plan/references/pqc-posture-defaults.md) (inside Soleur: `knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md`).*

*Severity boundary: every check in this layer emits strictly at `Important` or `Suggestion` — NEVER `Critical`. `Critical` remains reserved exclusively for `GDPR-Art-9` special-category data.*

## When This Layer Loads

Auto-trigger inline when the gate is about to evaluate:

- Asymmetric key-wrapping, key-encapsulation, BYOK envelope, or offline recovery escrow code (`crypto.publicEncrypt`, `RSA-OAEP`, `X25519`, `age`, `hpke`, `kms`, `wrapKey`, `envelope`)
- TLS, HTTPS, reverse-proxy, load-balancer, or SSH configuration (`tls.connect`, `https.createServer`, `ssl_protocols`, `ssl_ecdh_curve`, `ecdhCurve`, `minVersion`, `maxVersion`, `KexAlgorithms`, `stunnel`, `sshd_config`)
- Legal documents, privacy/GDPR policies, DPAs, trust/security pages, `README.md`, `llms.txt`, marketing copy, or UI strings making cryptographic or post-quantum security claims

Also loads during full repo scan (`--repo-scan`).

---

## PQC-01: Long-Lived Asymmetric Key Wrapping Without Hybrid ML-KEM

**Severity:** Important

What to grep:
- Classical-only asymmetric key wrapping / encapsulation on regulated or secret stores: `crypto\.publicEncrypt`, `RSA-OAEP`, `RSA_PKCS1_OAEP_PADDING`, `RSA_PKCS1_PADDING`, static/raw `X25519` ECDH key wrapping (`diffieHellman`, `ecies`, `box\.seal`), classical `age` recipients (`age1[a-z0-9]{58}` without `age1pq1`)
- New BYOK or offline recovery escrow formats lacking an explicit envelope `version` and `alg`/`kem` discriminator header for non-breaking ML-KEM migration

Flag when:
- A new long-lived asymmetric key-wrapping or secret-escrow write path protecting regulated PII, credentials, or backup keys uses classical-only `RSA-OAEP`, raw/static `X25519`, or classical `age` (`age1...`) without hybrid NIST FIPS 203 ML-KEM (`age1pq1...` ML-KEM-768+X25519 HPKE or a versioned crypto-agile envelope ready for hybrid ML-KEM)
- A new asymmetric BYOK or recovery envelope serializes raw ciphertext without a magic/version prefix and algorithm identifier (`version`, `alg`/`kem`, `key_id`)

**Do NOT flag (Class A anti-churn & compatibility boundaries):**
- Do **NOT** flag or recommend churning already-compliant **Class A** Grover-safe symmetric/hash primitives: `AES-256-GCM`, `ChaCha20-Poly1305`, LUKS2 `aes-xts-plain64 --key-size 512` (256-bit effective XTS key), `SHA-256`, `HKDF-SHA256`, or `HMAC-SHA256`. They retain ~128-bit post-quantum security and have no Harvest-Now-Decrypt-Later (HNDL) exposure.
- Do **NOT** flag short-lived authentication/session tokens (`JWT` access tokens, ephemeral OAuth/webhook signatures) as HNDL vulnerabilities; they are Class C and do not block Class B key-wrapping migrations.
- **Node.js 20 / 22 LTS caveat:** Do not recommend unvetted JS ML-KEM polyfills on production auth paths; require a clean versioned envelope header (`v1` + algorithm ID) now so native FIPS 203 hybrid wrapping activates cleanly without breaking existing ciphertexts.

Why it matters: GDPR Art. 32(1) requires technical measures taking into account the evolving "state of the art" and GDPR Art. 25 requires data protection by design. Long-lived asymmetric key wrapping and offline escrow encrypted with classical-only schemes are directly exposed to Harvest-Now-Decrypt-Later (HNDL) capture today for decryption once a Cryptographically Relevant Quantum Computer (CRQC) exists. The EU Coordinated Implementation Roadmap for Post-Quantum Cryptography sets 2026 inventory/planning and 2030 critical-system transition milestones.

Fix pattern:
- For offline recovery escrow on `age` v1.3+ closed loops, use hybrid `age1pq1...` (ML-KEM-768 + X25519) recipients; preserve classical compatibility wherever external peers cannot yet upgrade.
- Wrap every new asymmetric key-wrapping or BYOK payload in a versioned envelope (explicit magic/version + `alg`/`kem` + `key_id`) so classical and FIPS 203 hybrid ML-KEM ciphertexts coexist cleanly during rollout.
- Keep already-compliant Class A symmetric stores (`AES-256-GCM`, LUKS2 `aes-xts-plain64 --key-size 512`, `SHA-256`) pinned without churning them.

Regulation: GDPR Art. 32(1) (state of the art & encryption); GDPR Art. 25 (data protection by design and by default); EU Coordinated Implementation Roadmap for Post-Quantum Cryptography (2026 inventory / 2030 critical-systems milestones); NIST FIPS 203 (ML-KEM).

---

## PQC-02: Classical-Only TLS/SSH Cipher or KEX Pins Blocking Hybrid PQC Negotiation

**Severity:** Suggestion

What to grep:
- TLS caps blocking TLS 1.3 hybrid KEX: `maxVersion.*TLSv1\.2`, `TLS_1_2_ONLY`, `ssl_protocols\s+TLSv1\.2;`, `TLSv1\.0`, `TLSv1\.1`, `SSLv3`
- Hardcoded classical-only TLS curve lists omitting `X25519MLKEM768`: `ecdhCurve\s*:`, `ssl_ecdh_curve\s+`, `curves\s*=\s*` restricted to `X25519` / `P-256` / `prime256v1` / `secp384r1`
- Hardcoded classical-only OpenSSH `KexAlgorithms` omitting `mlkem768x25519-sha256` and `sntrup761x25519-sha512@openssh.com` (or stripping them via `-alg`), or legacy cipher suites blocking AEAD/TLS 1.3

Flag when:
- A new TLS server, client, or reverse-proxy config caps negotiation at `TLSv1.2` (`maxVersion: "TLSv1.2"` or `ssl_protocols TLSv1.2;`), silently preventing TLS 1.3 `X25519MLKEM768` negotiation
- A new TLS or SSH config hardcodes a classical-only `ecdhCurve`, cipher suite, or `KexAlgorithms` list that blocks hybrid PQC KEX negotiation without a documented exception

**Do NOT flag (hybrid-first compatibility & Node 20/22 LTS boundaries):**
- Do **NOT** recommend dropping classical fallback (`TLSv1.2+`, `X25519`, `P-256`, `curve25519-sha256`) on public, browser, webhook, BYOK, or third-party peer endpoints — hybrid-first preserves compatibility so external peers never break.
- **Node.js 20 / 22 LTS `ecdhCurve` caveat:** Node 20 LTS and Node 22 LTS bundle OpenSSL 3.0.x (no built-in `X25519MLKEM768`). Hardcoding bare `ecdhCurve: "X25519MLKEM768"` throws `ERR_TLS_INVALID_ECDH_CURVE` at startup. On Node 20/22 LTS, omit `ecdhCurve` or use `"auto"` and terminate hybrid PQC TLS at a PQ-capable edge/reverse proxy (OpenSSL 3.5+ / Cloudflare) until the runtime links OpenSSL 3.5+.

Why it matters: Hardcoding TLS 1.2 caps or classical-only KEX/cipher pins blocks automatic hybrid post-quantum negotiation (`X25519MLKEM768`, `mlkem768x25519-sha256`) even after runtimes, proxies, or OpenSSH hosts upgrade, prolonging HNDL transit exposure against GDPR Art. 32(1)'s evolving "state of the art" standard.

Fix pattern:
- Allow TLS 1.3 (`minVersion: "TLSv1.2"` where legacy peers require it; never `maxVersion: "TLSv1.2"`) and prefer hybrid `X25519MLKEM768` with classical `X25519`/`P-256` fallback on OpenSSL 3.5+ runtimes or PQ-capable edge proxies (omitting `ecdhCurve` or setting `"auto"` on Node 20/22 LTS).
- On OpenSSH 9.9+/10.0+ hosts, prefer `mlkem768x25519-sha256` (or pre-FIPS-203 `sntrup761x25519-sha512@openssh.com` on OpenSSH 9.0–9.8) ahead of `curve25519-sha256` while preserving classical fallback for legacy SSH peers (e.g., Go `crypto/ssh`).

Regulation: GDPR Art. 32(1) (state of the art & transmission security); GDPR Art. 25 (data protection by design and by default); EU Coordinated Implementation Roadmap for Post-Quantum Cryptography; NIST FIPS 203 (ML-KEM) / RFC 10024.

---

## PQC-03: Unverified or Blanket Public PQC Claims in Legal or Copy Diffs

**Severity:** Important

What to grep:
- Legal documents, privacy/GDPR policies, DPAs, trust/security pages, `README.md`, `llms.txt`, marketing copy, blog posts, or UI strings containing (case-insensitive, including hyphen/space/dash variants):
  - `post[- ]?quantum`
  - `quantum[- ]?(safe|resistant|proof|ready|secure)`
  - `ML[- ]?KEM`, `X25519MLKEM768`, `ML[- ]?DSA`, `SLH[- ]?DSA`
  - `FIPS\s*20[345]`
  - `HNDL[- ]?proof`, `harvest[- ]now[- ]decrypt[- ]later` (paired with an affirmative protection claim)

Flag when:
- A legal or copy diff asserts a blanket or unqualified PQC claim (`"post-quantum encrypted"`, `"quantum-safe"`, `"end-to-end quantum-resistant"`) without a verified ledger/evidence pointer
- A PQC claim fails to scope to exact network hops or stores, conflates Class A Grover-safe symmetric encryption at rest (`AES-256` / LUKS2) with post-quantum transit/signature protection, or omits classical fallback and `vendor-blocked` / unexecuted-DPA sub-processor residuals
- A public PQC claim lacks live `production-image` runtime measurement (static config, IaC, design plans, and `CI-runner` probes never suffice) AND documented legal + human-principal sign-off (inside Soleur: ADR-343 C1–C6 and `disclosed_as: "not-publicly-claimed"` until discharged; in external user repos: live production telemetry + counsel/principal approval per [pqc-posture-defaults.md](../${CLAUDE_PLUGIN_ROOT}/skills/plan/references/pqc-posture-defaults.md))

Why it matters: Publishing unverified or over-broad PQC claims creates immediate regulatory and deception liability even without a breach — under GDPR Art. 5(1)(a) (fairness and transparency), Art. 5(2) (accountability), Art. 32 (substantiating disclosed TOMs), FTC Act §5 (15 U.S.C. §45), and the EU Unfair Commercial Practices Directive (2005/29/EC Art. 6).

Fix pattern:
- Remove unqualified PQC claims and keep posture `disclosed_as: "not-publicly-claimed"` until live `production-image` measurement, hop/residual scoping, sub-processor DPA alignment, and legal + human-principal sign-off are complete.
- Replace blanket PQC prose with accurate, hop-scoped classical TLS 1.2/1.3 and verified symmetric at-rest TOM wording.
- Route any legal-document wording to `soleur:legal:legal-compliance-auditor` (`soleur:legal-audit`) and `soleur:legal:clo` before publication.

Regulation: GDPR Art. 5(1)(a) (fairness & transparency); GDPR Art. 5(2) (accountability); GDPR Art. 32 (security of processing); FTC Act §5 (15 U.S.C. §45 — deceptive acts or practices); EU Unfair Commercial Practices Directive 2005/29/EC Art. 6; EU Coordinated Implementation Roadmap for Post-Quantum Cryptography.
```

### 2. `plugins/soleur/skills/gdpr-gate/NOTICE` (Edit)

1. Append under `soleur-authored:` in YAML frontmatter (keep top-level `last-verified: 2026-12-07`, `pinned-commit`, and all 8 `lifted-files:` entries byte-identical):
   ```yaml
     - path: references/layers/crypto-pqc.md
       local-blob-sha: <computed via `git hash-object --no-filters plugins/soleur/skills/gdpr-gate/references/layers/crypto-pqc.md`>
       status: soleur-authored
       last-verified: 2026-12-16
   ```
2. Update line 81 prose to list `` `non-negotiables.md`, `legal-consent.md`, and `layers/crypto-pqc.md` ``.
3. Update `## Soleur-authored layers` intro paragraph and append the 4th table row for `` `references/layers/crypto-pqc.md` `` citing `(PQC-01..PQC-03, non-Critical)` and `last-verified: 2026-12-16` (explicitly noting per-item `last-verified` is independent of top-level upstream `last-verified`).
4. Ensure EOF ends with a single trailing newline (`\n`).

### 3. `plugins/soleur/skills/gdpr-gate/SKILL.md` (Edit)

Keep frontmatter (`name`, `description`), `## Disclaimer`, `## Path globs (canonical)`, and `DO NOT INCLUDE COLUMN VALUES` byte-identical. Make three surgical updates using markdown links (zero backtick `references/...` paths):

1. Under `**Active layers (with \`check_id\` markers):**` (after the `legal-consent.md` bullet):
   ```markdown
   - [layers/crypto-pqc.md](../references/layers/crypto-pqc.md) — Soleur-authored PQC & Art. 32 state-of-the-art checks (`PQC-01` `Important`, `PQC-02` `Suggestion`, `PQC-03` `Important`; never `Critical`; see [NOTICE](../NOTICE)).
   ```
2. Update the layer-count sentence immediately below `**Reference catalogues...**`:
   ```markdown
   The 5 mandatory v1 checks (FR4 above) fire on every gate invocation. `--repo-scan` (see `## --repo-scan mode` above) additionally fires every layer-id check across all 8 active layers (`Critical` remains strictly reserved for `GDPR-Art-9`).
   ```
3. Under `## Boundary with sibling agents` (outside the AC24 runtime prompt subset), update the `legal-audit` / `legal-generate` bullet using canonical IDs:
   ```markdown
   - **`soleur:legal-audit`** / **`soleur:legal-generate`** — document-layer skills (privacy policy, DPA, terms, and `[HIGH]` PQC over-claim auditing). The gate is code-layer; `PQC-03` flags unverified PQC claims in diffs and hands off legal-document review to `soleur:legal:legal-compliance-auditor` and `soleur:legal:clo`.
   ```

### 4. `plugins/soleur/agents/legal/legal-compliance-auditor.md` (Edit)

Keep frontmatter (`name`, `description`, `model`) and §§1–5 byte-identical. Append `### 6. Post-Quantum Cryptography (PQC) Over-Claim Check` using the CLO-approved text from the CLO ruling (with canonical IDs `soleur:legal:clo` and portable `[pqc-posture-defaults.md](../${CLAUDE_PLUGIN_ROOT}/skills/plan/references/pqc-posture-defaults.md)`):

- Trigger terms: `"post-quantum"`, `"quantum-safe"`, `"quantum-resistant"`, `"quantum-proof"`, `"quantum-ready"`, `"quantum-secure"`, `"ML-KEM"`, `"X25519MLKEM768"`, `"ML-DSA"`, `"SLH-DSA"`, `"FIPS 203"`, `"FIPS 204"`, `"FIPS 205"`.
- Four mandatory verification axes — failing any axis emits **`[HIGH]`** (escalating to **`[CRITICAL]`** on cross-document contradiction per §2 or claiming encryption/PQC over a plaintext hop):
  1. **Hop-level scope** (exact network hops / storage volumes named; classical fallbacks & residuals stated in the same passage; reject blanket `"all data"` / `"end-to-end"` / `"quantum-safe platform"`).
  2. **Transit vs. at-rest cryptographic class distinction** (Class A Grover-resistant symmetric at rest vs. Class B hybrid PQC transit KEX vs. Class C digital signatures/PKI; forbid marketing Class A AES-256/LUKS2 as blanket `"post-quantum"` transit/platform protection).
  3. **Sub-processor alignment & open Art. 28(3) DPA gaps** (flag claims covering paths with `vendor-blocked` / classical-only sub-processors or open Art. 28(3) vendor DPA rows in `knowledge-base/legal/compliance-posture.md` `## Vendor DPA Status`).
  4. **Live runtime evidence & sign-off** (static config, IaC, plans, and `CI-runner` probes never authorize public claims; inside Soleur require live `production-image` measurement satisfying ADR-343 C1–C6 + committed `soleur:legal:clo` review + human-principal sign-off, keeping `disclosed_as: "not-publicly-claimed"` until discharged; in external user repos apply portable `${CLAUDE_PLUGIN_ROOT}/skills/plan/references/pqc-posture-defaults.md` without coupling to Soleur's internal ledger).
- Regulatory basis: GDPR Art. 5(1)(a), Art. 5(2), Art. 32; FTC Act §5 (15 U.S.C. §45); EU Unfair Commercial Practices Directive (2005/29/EC Art. 6).
- Permissible baseline note (do NOT flag accurate, hop-scoped classical TLS 1.2/1.3 + AES-256 at-rest TOM wording making no unverified PQC claim).
- Exact §1 finding example (`[HIGH] Security Measures (Art. 32 TOMs) > ... > ...`) and inline-only output preservation (§3).

### 5. `plugins/soleur/agents/legal/legal-document-generator.md` (Edit)

Keep frontmatter and all Guard 1b anchors byte-identical. Insert `### Post-Quantum Cryptography (PQC) Claims (both \`template-fill\` and \`from-scratch\` arms)` immediately beneath `## Claims Prohibition` (before `## Sharp Edges`) using the CLO-approved wording:

- **Never auto-insert blanket PQC claims** (`"post-quantum"`, `"quantum-safe"`, `"quantum-resistant"`, `"quantum-proof"`, `"quantum-ready"`, `"ML-KEM"`, `"ML-DSA"`, `"SLH-DSA"`, `"FIPS 203/204/205"`) into any generated Privacy Policy, GDPR Policy, Data Protection Disclosure, DPA TOM schedule, Terms & Conditions, or Disclaimer — even if company context mentions PQC engineering work or migration plans.
- **Default to factual, hop-scoped TOM wording** describing verified classical transport (`TLS 1.2/1.3`) and symmetric at-rest encryption accurately by hop/store without implying end-to-end or sub-processor PQC coverage (`disclosed_as: "not-publicly-claimed"` default; portable `[pqc-posture-defaults.md](../${CLAUDE_PLUGIN_ROOT}/skills/plan/references/pqc-posture-defaults.md)` + Soleur ADR-343 link).
- **Explicit user PQC requests:** Refuse blanket umbrella claims; allow hop-scoped PQC phrasing ONLY when the user provides verified live production runtime telemetry per named hop, separates symmetric at-rest (Class A) from hybrid transit KEX (Class B) and signatures (Class C), names classical fallbacks and sub-processor limits in the same clause, and confirms qualified legal + principal review before publication. When evidence is absent, emit classical TOM wording in the document body (**never** inject bare `[TODO]`/`[INSERT]` brackets that trip the emit residue scan) and surface the missing-evidence note inline outside the draft.
- **Preserve advisory disclaimers & DRAFT banners:** Never weaken or omit the mandatory top and bottom `DRAFT` blockquotes (`### 1. Disclaimer Placement`), and align with `docs/legal/disclaimer.md` §2.2 (AI-generated code), §2.3 (AI-generated legal documents), and §8b (automated advisory static analysis — heuristic verdicts, never a security audit, cryptographic certification, or attorney review).

### 6. `plugins/soleur/agents/legal/clo.md` (Edit)

Keep frontmatter, all 5 `recommended-tools.md#...` anchors, and all existing Sharp Edges byte-identical. Append the 2 CLO-approved bullets at the end of `### 3. Sharp Edges` (immediately before `## CI gates over \`docs/legal/**\` (#7387)`):

- **GDPR Art. 32 "state of the art" & Post-Quantum Cryptography (PQC) posture:** Frames GDPR Art. 32(1)'s evolving "state of the art" under the EU Coordinated Implementation Roadmap for Post-Quantum Cryptography (2026 cryptographic inventory & transition-planning milestone; 2030 critical-systems transition milestone) and NIST FIPS 203/204/205; evaluates legal/regulatory HNDL posture and sub-processor DPA alignment while deferring technical algorithm choices to `soleur:engineering:cto`; references portable `[pqc-posture-defaults.md](../${CLAUDE_PLUGIN_ROOT}/skills/plan/references/pqc-posture-defaults.md)` and Soleur's ADR-343.
- **Zero premature public PQC claims (`disclosed_as: "not-publicly-claimed"` until live proof + sign-off):** Forbids attesting public PQC wording until (1) live `production-image` measurements exist per claimed hop (not static config, IaC, or `CI-runner` probes), (2) Class B transit, Class A at-rest (verified where data is actually written per `#13173`), and Class C signatures are stated distinctly with fallbacks/residuals in the same sentence, (3) open Art. 28(3) vendor DPA rows on the claimed path in `knowledge-base/legal/compliance-posture.md` are resolved or explicitly dispositioned, (4) ADR-343 C1–C6 lockstep holds (including C4 atomic canonical/mirror/`article-30-register.md`/`legal-doc-shas.ts`), and (5) BOTH a committed `soleur:legal:clo` counsel-review attestation AND human-principal sign-off on exact wording are recorded (Wave 4 `#13779`).

### 7. Regression & Mutation Tests (`gdpr-gate.test.ts` + `pqc-legal-guardrails.test.ts`)

1. **`plugins/soleur/test/gdpr-gate.test.ts`:**
   - Add `"references/layers/crypto-pqc.md"` to `SCRATCH_REFS` and `SOLEUR_AUTHORED_LAYERS`.
   - Update test label `"2 written-from-scratch reference files exist"` -> `"all written-from-scratch reference files exist"`.
   - Add structural check asserting `crypto-pqc.md` contains `<!-- Soleur-authored — see NOTICE -->` on line 1, `<!-- last-verified: YYYY-MM-DD -->` freshness stamp, `## When This Layer Loads`, `PQC-01`, `PQC-02`, `PQC-03`, canonical layer template fields (`What to grep:`, `Flag when:`, `Why it matters:`, `Fix pattern:`, `Regulation:`), and exact severities (`Important`, `Suggestion`, `Important` — zero `**Severity:** Critical`).
2. **`plugins/soleur/test/pqc-legal-guardrails.test.ts` (New File):**
   - Mirrors W2.2 `plugins/soleur/test/pqc-agents.test.ts` architecture and lessons from `2026-12-15-pqc-agent-contracts-codeql-comment-stripping-and-fips-ig-ds.md`:
     - Iterative `indexOf("<!--")` / `indexOf("-->", openIdx + 4)` `stripHtmlComments()` (zero CodeQL `js/incomplete-multi-character-sanitization` alerts, masking inline backtick spans).
     - `// window-assembly:` annotated `extractSection()` (satisfies `scripts/lint-window-closure-assertion.py` live gate), used strictly for positive rules while negative rules scan full `rawBody`.
     - Zero `.github/workflows/` path literals (avoids `scripts/workflow-consumer-census.tsv` churn) and any `spawnSync` `env:` kept within 12 lines (`fixture-env-adoption`).
   - Evaluates all 6 target artifacts (`crypto-pqc.md`, `NOTICE`, `gdpr-gate/SKILL.md`, `legal-compliance-auditor.md`, `legal-document-generator.md`, `clo.md`) with population floor `=== 6` and per-file rule floors:
     - `crypto-pqc.md`: exact check IDs (`PQC-01` = long-lived asymmetric wrapping `Important`, `PQC-02` = TLS/SSH classical-only KEX/cipher pins `Suggestion`, `PQC-03` = unverified PQC legal/copy claims `Important`), negative rule forbidding `**Severity:** Critical` anywhere in `crypto-pqc.md`, Class A anti-churn, Node 20/22 LTS `ecdhCurve` caveat, `last-verified:` ISO date stamp, portable `pqc-posture-defaults.md` link.
     - `NOTICE`: `references/layers/crypto-pqc.md` present under `soleur-authored:` with `last-verified:` ISO date and absent from `lifted-files:`, top-level `last-verified:` untouched (`2026-12-07` or valid ISO date parsed by `notice-frontmatter.sh field last-verified`), and human-readable `## Soleur-authored layers` table row in lockstep.
     - `gdpr-gate/SKILL.md`: markdown link `[layers/crypto-pqc.md](../references/layers/crypto-pqc.md)`, `all 8 active layers`, non-`Critical` reservation note, canonical agent IDs.
     - `legal-compliance-auditor.md` (`### 6. Post-Quantum Cryptography (PQC) Over-Claim Check`): `[HIGH]` severity, trigger terms, hop-level scope, transit-vs-at-rest class distinction, sub-processor & open Art. 28(3) DPA alignment, live `production-image` + ADR-343 C1–C6 + portable `pqc-posture-defaults.md`, GDPR Art. 5(1)(a)/5(2)/32 + FTC Act §5, inline-only preservation.
     - `legal-document-generator.md` (`### Post-Quantum Cryptography (PQC) Claims`): blanket-claim prohibition across both `template-fill` and `from-scratch`, hop-scoped TOM default, no bare `[TODO]`/`[INSERT]` brackets, `docs/legal/disclaimer.md` §2.2/§2.3/§8b + top/bottom `DRAFT` banner preservation.
     - `clo.md` (`### 3. Sharp Edges`): GDPR Art. 32 evolving "state of the art" + EU Coordinated Implementation Roadmap for Post-Quantum Cryptography (2026/2030), `disclosed_as: "not-publicly-claimed"`, live `production-image` + ADR-343 C1–C6 + open Art. 28(3) vendor DPA alignment + Wave 4 `#13779` human-principal sign-off.
   - Explicit mutation battery verifying every Guard Contract row below (population floor drop, severity escalation to `Critical`, cross-section relocation, polarity inversion, HTML-commented clause hiding, second-member check, and must-PASS non-canonical input ordering).

---

## Guard Contract

### Guard 1 — `gdpr-gate` Soleur-Authored PQC Layer Provenance & Non-`Critical` Severity Contract

**Property.** `plugins/soleur/skills/gdpr-gate/references/layers/crypto-pqc.md` is exclusively registered under `soleur-authored:` in `NOTICE` with matching `git hash-object --no-filters` `local-blob-sha` and per-item `last-verified` stamp, linked from `gdpr-gate/SKILL.md`, and emits `PQC-01` (`Important`), `PQC-02` (`Suggestion`), and `PQC-03` (`Important`) without ever escalating any PQC check to `Critical`.

**Assembly.** Every file under `plugins/soleur/skills/gdpr-gate/references/**` walked by disk enumeration in `plugins/soleur/test/vendor-pin-integrity.test.sh` (TS6/TS7/TS8/TS13/TS14) + parsed from `NOTICE` by `plugins/soleur/skills/gdpr-gate/scripts/notice-frontmatter.sh` + checked against `gdpr-gate/SKILL.md` and `crypto-pqc.md` by `plugins/soleur/test/gdpr-gate.test.ts` and `evaluatePqcLegalGuardrails()` in `plugins/soleur/test/pqc-legal-guardrails.test.ts`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Shrink the evaluated artifact map below the 6-file population floor (dispatch vacuity check) | RED (`population-floor` failure in `evaluatePqcLegalGuardrails()`) |
| 2 | Escalate `PQC-01` or `PQC-03` in `crypto-pqc.md` from `**Severity:** Important` to `**Severity:** Critical` | RED (negative severity-ceiling rule + `PQC-01`/`PQC-03` polarity rules fail) |
| 3 | Leave `PQC-01` compliant and swap/delete `PQC-02` (`Suggestion` classical-only TLS/SSH KEX pin) or wrap `PQC-03` in an HTML comment | RED (second/third check evaluation fails; proves check does not stop at first compliant member) |
| 4 | Move `references/layers/crypto-pqc.md` into `lifted-files:` or add the goSprinto attribution header on line 1 (provenance falsification) | RED (`vendor-pin-integrity.test.sh` TS7/TS14 + `pqc-legal-guardrails.test.ts` fail) |
| 5 | Reorder `soleur-authored:` entries in a fixture `NOTICE` while keeping valid SHAs (must-PASS non-canonical input) | PASS (`vendor-pin-integrity.test.sh` TS11 + `evaluatePqcLegalGuardrails()` pass) |

### Guard 2 — Legal Agents PQC Over-Claim & Drafting Guardrails Contract (`plugins/soleur/test/pqc-legal-guardrails.test.ts`)

**Property.** All three legal agents (`legal-compliance-auditor.md`, `legal-document-generator.md`, `clo.md`) enforce their live (non-commented), section-scoped PQC over-claim, hop-scoped TOM, disclaimer-preservation, and Art. 32 / EU PQC Roadmap contracts without breaking Guard 1b residue anchors, `recommended-tools.md` anchors, or agent frontmatter parity.

**Assembly.** `plugins/soleur/agents/legal/{legal-compliance-auditor,legal-document-generator,clo}.md` parsed via `parseComponent()` in `plugins/soleur/test/helpers.ts` -> comment-stripped via iterative `stripHtmlComments()` -> section-sliced via `extractSection()` (`// window-assembly:`) -> evaluated across all 3 agents by `evaluatePqcLegalGuardrails()` in `plugins/soleur/test/pqc-legal-guardrails.test.ts`, paired with `legal-template-vendor-surface.test.ts`, `legal-recommended-tools.test.ts`, `harness-parity-tree.test.ts`, `agent-originality.test.ts`, and `components.test.ts`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Relocate `clo.md`'s Art. 32 / EU PQC Roadmap bullet out of `### 3. Sharp Edges` into `### 1. Assess` (cross-section relocation) | RED (section-scoped `clo.md` contract fails) |
| 2 | Invert `legal-document-generator.md`'s prohibition from `"Never auto-insert blanket PQC claims"` to `"Auto-insert blanket PQC claims"` | RED (polarity-anchored drafting prohibition fails) |
| 3 | Leave `legal-compliance-auditor.md` and `legal-document-generator.md` compliant and delete `disclosed_as: "not-publicly-claimed"` from the 3rd agent (`clo.md`) | RED (proves checks quantify over every agent, never stopping after the first compliant member) |
| 4 | Delete `### 6. Post-Quantum Cryptography (PQC) Over-Claim Check` severity `[HIGH]` or FTC Act §5 / GDPR Art. 5(1)(a) citation in `legal-compliance-auditor.md` | RED (`legal-compliance-auditor.md` rule fails) |
| 5 | Add an unrelated extra Sharp Edge bullet to `clo.md` while keeping all required PQC clauses intact (must-PASS non-canonical input) | PASS (`evaluatePqcLegalGuardrails()` passes with 0 failures) |

---

## Observability

```yaml
liveness_signal:
  what: "gdpr-gate soleur-authored NOTICE pin integrity, PQC legal agent/skill contract suite, harness parity census, agent originality scorer, and adapter drift checks pass on every PR"
  cadence: "Every pull request via GitHub Actions required `test`, `guards-ruleset`, and `vendor-pin-required` checks plus `gdpr-gate-self-test.yml`"
  alert_target: "PR merge block (required status check failure)"
  configured_in: ".github/workflows/ci.yml, .github/workflows/vendor-pin-verify.yml, .github/workflows/gdpr-gate-self-test.yml, and plugins/soleur/test/pqc-legal-guardrails.test.ts"
error_reporting:
  destination: "stderr + non-zero exit codes from Bun (`bun test`), bash (`vendor-pin-integrity.test.sh`, `notice-frontmatter.test.sh`), and adapter sync `--check` scripts"
  fail_loud: "Failing contract assertions print the exact target artifact path and violated rule ID; vendor-pin-integrity.sh prints the exact mismatched file path, registry (`soleur-authored` vs `lifted-files`), and computed `git hash-object --no-filters` SHA"
failure_modes:
  - mode: "crypto-pqc.md edited without updating soleur-authored local-blob-sha in NOTICE, or misregistered under lifted-files"
    detection: "bash plugins/soleur/test/vendor-pin-integrity.test.sh and lefthook vendor-pin-integrity pre-commit hook"
    alert_route: "Pre-commit hook exit 1 + CI `test` and `vendor-pin-required` check failure"
  - mode: "PQC-01..PQC-03 escalated to Critical, or legal-audit / legal-generate / clo PQC guardrail clause deleted or polarity-inverted"
    detection: "bun test plugins/soleur/test/pqc-legal-guardrails.test.ts plugins/soleur/test/gdpr-gate.test.ts"
    alert_route: "CI `test` required check failure"
  - mode: "Top-level NOTICE last-verified accidentally mutated or upstream goSprinto pin broken"
    detection: "bash plugins/soleur/test/notice-frontmatter.test.sh and .github/workflows/vendor-pin-verify.yml (`vendor-pin-required`)"
    alert_route: "CI `vendor-pin-required` and `test` check failure"
  - mode: "Agent frontmatter drift or bare skill/agent IDs introduced in legal agent markdown"
    detection: "bun test plugins/soleur/test/harness-parity-tree.test.ts plugins/soleur/test/agent-originality.test.ts plugins/soleur/test/components.test.ts"
    alert_route: "CI `test` required check failure"
logs:
  where: "GitHub Actions job logs (`test`, `vendor-pin-required`, `gdpr-gate-self-test`, `guards-ruleset`) and local terminal stdout/stderr"
  retention: "90 days in GitHub Actions logs"
discoverability_test:
  command: "bash plugins/soleur/skills/gdpr-gate/scripts/notice-frontmatter.sh soleur-authored"
  expected_output: "references/layers/crypto-pqc.md"
```

---

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Add `plugins/soleur/skills/gdpr-gate/references/layers/crypto-pqc.md` registered under `soleur-authored` in `NOTICE` (preserving `vendor-pin-integrity.test.sh`) with a `last-verified` freshness stamp." [issue #13776] | Files to Create #1 (`crypto-pqc.md`), Files to Edit #1 (`NOTICE`), Technical Approach §§1–2, Guard 1, AC1 | mapped |
| 2 | "Define 3 advisory checks (`Important` / `Suggestion` ONLY — never `Critical`, which stays strictly reserved for GDPR Art. 9): `PQC-01` (`Important`): new long-lived asymmetric key wrapping (RSA-OAEP, classical X25519/`age`) on regulated/secret stores without hybrid ML-KEM. `PQC-02` (`Suggestion`): new TLS/SSH config pinning classical-only cipher suites / KEX curves that block hybrid PQC negotiation. `PQC-03` (`Important`): legal/copy diff asserting PQC claims without a verified ledger/evidence pointer." [issue #13776] | Technical Approach §1 (`crypto-pqc.md`), Guard 1, AC2 | mapped |
| 3 | "Wire `crypto-pqc.md` into `plugins/soleur/skills/gdpr-gate/SKILL.md` (respecting skill body byte ceilings >= 50 B headroom and `SKILL_DESCRIPTION_WORD_BUDGET` = 2605)." [brief] | Files to Edit #2 (`gdpr-gate/SKILL.md`), Technical Approach §3, AC1, AC2, AC5 | mapped |
| 4 | "`soleur:legal-audit` (`plugins/soleur/agents/legal/legal-compliance-auditor.md`): Add a `[HIGH]` **PQC Over-Claim Check** flagging blanket `\"post-quantum\"` / `\"quantum-safe\"` claims lacking hop-level scope, transit-vs-at-rest distinction, or sub-processor alignment." [issue #13776] | Files to Edit #3 (`legal-compliance-auditor.md`), Technical Approach §4, Guard 2, AC3 | mapped |
| 5 | "`soleur:legal-generate` (`plugins/soleur/agents/legal/legal-document-generator.md`): Forbid auto-inserting blanket PQC claims; default to hop-scoped TOM phrasing and preserve `disclaimer.md` §2.2/§2.3/§8b advisory disclaimers + top/bottom `DRAFT` banners." [issue #13776] | Files to Edit #4 (`legal-document-generator.md`), Technical Approach §5, Guard 2, AC3 | mapped |
| 6 | "Update `plugins/soleur/agents/legal/clo.md` with GDPR Art. 32 evolving \"state of the art\" / EU PQC Roadmap reference." [issue #13776] | Files to Edit #5 (`clo.md`), Technical Approach §6, Guard 2, AC3 | mapped |
| 7 | "`vendor-pin-integrity.test.sh` and `components.test.ts` pass with `crypto-pqc.md` registered as `soleur-authored` in `NOTICE`." [issue #13776 AC] | Files to Edit #1, #6 (`gdpr-gate.test.ts`), Files to Create #2 (`pqc-legal-guardrails.test.ts`), AC1, AC4 | mapped |
| 8 | "Zero public PQC claims before live production-image measurement + CLO attestation (#13779); keep `disclosed_as: \"not-publicly-claimed\"`." [brief / Epic #13780] | Technical Approach §§1, 4–6, Non-Goals, AC3, AC5 | mapped |
| 9 | "Hybrid-first, zero compatibility breakage (do not drop classical TLS 1.2+ / SSH fallback)." [brief / Epic #13780] | Technical Approach §1 (`PQC-01` / `PQC-02` caveats), AC2 | mapped |
| 10 | "No new AGENTS.md rule and no new model-visible skill (`SKILL_DESCRIPTION_WORD_BUDGET` = 2605; keep skill body budgets >= 50 B under ceiling; use canonical `soleur:<domain>:<name>` agent IDs in plugin docs; declare `// window-assembly:` for any `*Window`/`*Region`/`*Section` helper in new `.test.ts` files with closure assertions; keep `spawnSync` `env:` within 12 lines for `fixture-env-adoption`; classify any test file naming `.github/workflows/` in `scripts/workflow-consumer-census.tsv`)." [brief / Epic #13780] | Shared Authoring Constraints, Technical Approach §7, Non-Goals, AC4, AC5 | mapped |
| 11 | "Do NOT mutate `knowledge-base/legal/art30-reverification-triggers.yml` or upstream SHA-pinned `goSprinto` files in `plugins/soleur/skills/gdpr-gate/` (verify `vendor-pin-verify` stays green)." [brief / Epic #13780] | Non-Goals, AC1, AC5 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `plugins/soleur/skills/gdpr-gate/references/layers/crypto-pqc.md` | asks 1, 2, 8, 9 | asked |
| `plugins/soleur/skills/gdpr-gate/NOTICE` | asks 1, 7, 11 | asked |
| `plugins/soleur/skills/gdpr-gate/SKILL.md` | asks 2, 3, 10 | asked |
| `plugins/soleur/agents/legal/legal-compliance-auditor.md` | asks 4, 8, 10 | asked |
| `plugins/soleur/agents/legal/legal-document-generator.md` | asks 5, 8, 10 | asked |
| `plugins/soleur/agents/legal/clo.md` | asks 6, 8, 10 | asked |
| `plugins/soleur/test/gdpr-gate.test.ts` | asks 1, 2, 7 (`SOLEUR_AUTHORED_LAYERS` and AC24 token budget live in this suite) | inferred — justification: existing `gdpr-gate.test.ts` pins `SCRATCH_REFS` and `SOLEUR_AUTHORED_LAYERS` for Soleur-authored reference files; extending it ensures `crypto-pqc.md` obeys the same provenance header and layer-shape invariants as `legal-consent.md` |
| `plugins/soleur/test/pqc-legal-guardrails.test.ts` | asks 2, 4, 5, 6, 7, 10 | inferred — justification: enforces Guard 1 and Guard 2 with polarity-anchored, section-scoped contract checks and mutation tests so `PQC-01..PQC-03` severity ceilings and legal agent over-claim rules cannot silently regress (mirroring W2.2 `pqc-agents.test.ts` precedent) |

### Split Assessment

- Subsystems touched: **1** — `plugins/soleur`
- Planned files: **8** (6 edited, 2 created) | Estimated changed lines: **~520** (~260 product lines matching `#13776`'s `Fix-Size: 260 lines / 6 files` + ~260 test lines)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: **single PR** — all 8 files live under `plugins/soleur`, deliver one cohesive Wave 2.4 feature (`#13776`), and stay well below every split threshold.

---

## Acceptance Criteria

- [ ] **AC1 (`crypto-pqc.md` provenance, freshness stamp, and `vendor-pin-integrity` green):** `plugins/soleur/skills/gdpr-gate/references/layers/crypto-pqc.md` opens with `<!-- Soleur-authored — see NOTICE -->` on line 1 and `<!-- last-verified: 2026-12-16 -->` on line 2, is registered exclusively under `soleur-authored:` in `plugins/soleur/skills/gdpr-gate/NOTICE` (with exact `git hash-object --no-filters` `local-blob-sha`, `status: soleur-authored`, `last-verified: 2026-12-16`, and matching `## Soleur-authored layers` table row), is linked from `plugins/soleur/skills/gdpr-gate/SKILL.md` via markdown link syntax (`all 8 active layers`), and `bash plugins/soleur/test/vendor-pin-integrity.test.sh` + `bash plugins/soleur/test/notice-frontmatter.test.sh` + `bash plugins/soleur/test/vendor-bundle-coverage.test.sh` + `bash plugins/soleur/skills/gdpr-gate/scripts/vendor-pin-integrity.sh --verify-upstream` all pass with zero changes to top-level `last-verified: 2026-12-07` or any upstream `goSprinto` file.
- [ ] **AC2 (`PQC-01`..`PQC-03` exact scope, non-`Critical` boundary, and compatibility caveats):** `crypto-pqc.md` defines `PQC-01` (`Important`, long-lived classical asymmetric key wrapping without hybrid ML-KEM), `PQC-02` (`Suggestion`, classical-only TLS/SSH cipher/KEX pins blocking hybrid PQC), and `PQC-03` (`Important`, unverified PQC claims in legal/copy diffs without verified ledger/evidence pointer) — zero checks at `Critical` (`Critical` remains exclusively `GDPR-Art-9`), with explicit Class A anti-churn, hybrid-first classical fallback preservation, and Node 20/22 LTS `ecdhCurve` safety caveat.
- [ ] **AC3 (`legal-compliance-auditor.md`, `legal-document-generator.md`, and `clo.md` guardrails):**
  - `legal-compliance-auditor.md` includes `### 6. Post-Quantum Cryptography (PQC) Over-Claim Check` (`[HIGH]`) covering hop-level scope, transit-vs-at-rest class distinction, sub-processor & open Art. 28(3) DPA alignment, live `production-image` evidence + sign-off, GDPR Art. 5(1)(a)/5(2)/32 + FTC Act §5, and inline-only output preservation.
  - `legal-document-generator.md` forbids auto-inserting blanket PQC claims across both `template-fill` and `from-scratch` arms, defaults to hop-scoped classical + symmetric TOM phrasing, forbids bare `[TODO]`/`[INSERT]` bracket injection, preserves all Guard 1b anchors, and preserves `docs/legal/disclaimer.md` §2.2/§2.3/§8b advisory disclaimers + mandatory top/bottom `DRAFT` banners.
  - `clo.md` includes GDPR Art. 32 evolving "state of the art" + EU Coordinated Implementation Roadmap for Post-Quantum Cryptography (2026/2030) and the zero-premature-public-PQC-claims (`disclosed_as: "not-publicly-claimed"`) boundary until Wave 4 `#13779`, preserving all 5 `recommended-tools.md#...` anchors.
- [ ] **AC4 (Plugin, legal, originality, parity, adapter & lint suites green):**
  - `bun test plugins/soleur/test/pqc-legal-guardrails.test.ts plugins/soleur/test/gdpr-gate.test.ts plugins/soleur/test/gdpr-gate-repo-scan.test.ts plugins/soleur/test/components.test.ts plugins/soleur/test/legal-template-vendor-surface.test.ts plugins/soleur/test/legal-recommended-tools.test.ts plugins/soleur/test/harness-parity-tree.test.ts plugins/soleur/test/agent-originality.test.ts` passes with 0 failures (AC24 token budget `<= 4000`, `SKILL_DESCRIPTION_WORD_BUDGET` unchanged at `2582/2605`, 0 non-canonical IDs, 0 new originality warnings `>= 30%`).
  - `bun plugins/soleur/scripts/sync-opencode-adapter.ts --check`, `bun plugins/soleur/scripts/sync-cursor-name-map.ts --check`, `bun plugins/soleur/scripts/sync-grok-agent-compat.ts --check`, `python3 scripts/lint-window-closure-assertion.py`, `bash scripts/markdown-lint.sh --repo-sweep`, and `bash plugins/soleur/test/gdpr-gate-self-test.test.sh` all pass cleanly.
- [ ] **AC5 (Epic `#13780` standing constraints verified):** `git diff --name-only origin/main` touches zero forbidden files (`AGENTS.md`, `AGENTS.rules.md`, `knowledge-base/legal/art30-reverification-triggers.yml`, `docs/legal/**`, `plugins/soleur/docs/pages/legal/**`, upstream `goSprinto` files under `plugins/soleur/skills/gdpr-gate/references/`), YAML frontmatter on all 4 edited skill/agent files is byte-identical to `origin/main`, and `pqc-legal-guardrails.test.ts` contains zero `.github/workflows/` references.

---

## Domain Review

**Domains relevant:** Legal, Engineering, Product, Marketing, Operations (carried forward from `knowledge-base/project/brainstorms/archive/20261209-011221-2026-12-08-post-quantum-cryptography-brainstorm.md` `## Domain Assessments` plus fresh CLO rulings for `#13776`).

### Legal (CLO)

**Status:** reviewed
**Assessment:** Live read-only CLO ruling completed on `2026-12-16` and recorded in `knowledge-base/project/specs/feat-one-shot-13776-pqc-gdpr-legal-guardrails/decision-challenges.md`. Approved all 4 deliverables with specific drafting controls: per-item `last-verified: 2026-12-16` under `soleur-authored:` without touching top-level goSprinto `last-verified`; strict non-`Critical` ceiling on `PQC-01..PQC-03`; dynamic open Art. 28(3) DPA reference (reflecting `#7529` closure on `2026-12-16`); no bare-bracket injection in `legal-document-generator.md`; and strict `#13776` vs. `#13779` boundary keeping `disclosed_as: "not-publicly-claimed"`.

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Carried forward from Epic `#13780` brainstorm + W2.2 `#13774` technical precedents: hybrid-first compatibility (preserving classical TLS 1.2+ / SSH fallback), Class A anti-churn (`AES-256-GCM`, LUKS2 `aes-xts-plain64 --key-size 512`, `SHA-256`), Node 20/22 LTS `ecdhCurve` safety caveat, byte-identical frontmatter for adapter stability, iterative `stripHtmlComments()` for CodeQL compliance, and `// window-assembly:` annotation on `extractSection()`.

### Product / Operations / Marketing (CPO / COO / CMO)

**Status:** reviewed
**Assessment:** Carried forward from Epic `#13780` brainstorm: keeps PQC guardrails advisory-first and backward-compatible for non-technical founders and external Soleur user repositories, with zero public trust-page or marketing claims prior to Wave 4 `#13779`.

### Product/UX Gate

**Tier:** none (zero UI-surface files in `## Files to Create` / `## Files to Edit`; mechanical UI-surface override verified: 0 matches).

---

## Test Scenarios

| # | Layer | Scenario (Given / When / Then) | Command | Expected Outcome |
|---|---|---|---|---|
| T1 | `unit` | Given `crypto-pqc.md` registered under `soleur-authored:` in `NOTICE` with its exact `git hash-object --no-filters` SHA and line-1 `<!-- Soleur-authored — see NOTICE -->`, when `vendor-pin-integrity.test.sh`, `notice-frontmatter.test.sh`, and `vendor-bundle-coverage.test.sh` run, then disk == lifted ∪ soleur-authored, provenance oracle passes (`>= 8` lifted, `>= 4` authored), and top-level `last-verified` stays valid. | `bash plugins/soleur/test/vendor-pin-integrity.test.sh && bash plugins/soleur/test/notice-frontmatter.test.sh && bash plugins/soleur/test/vendor-bundle-coverage.test.sh` | PASS (0 failures across all 3 suites) |
| T2 | `unit` | Given `crypto-pqc.md`, `NOTICE`, `gdpr-gate/SKILL.md`, `legal-compliance-auditor.md`, `legal-document-generator.md`, and `clo.md`, when `pqc-legal-guardrails.test.ts` evaluates all 6 live artifacts and runs all Guard 1 & Guard 2 mutation tests (including severity escalation to `Critical`, cross-section relocation, polarity inversion, HTML-comment hiding, population floor drop, and must-PASS non-canonical inputs), then all live assertions pass and every negative mutation fails with its exact rule ID. | `bun test plugins/soleur/test/pqc-legal-guardrails.test.ts` | PASS (all live contracts green; all negative mutations RED; all must-PASS controls green) |
| T3 | `unit` | Given `gdpr-gate/SKILL.md` wires `layers/crypto-pqc.md` via markdown link and updates layer count to 8, when `gdpr-gate.test.ts` and `gdpr-gate-repo-scan.test.ts` run, then AC24 token heuristic stays `<= 4000`, `SOLEUR_AUTHORED_LAYERS` passes for both `legal-consent.md` and `layers/crypto-pqc.md`, canonical-regex parity holds, and all staleness/scan-line tests pass. | `bun test plugins/soleur/test/gdpr-gate.test.ts plugins/soleur/test/gdpr-gate-repo-scan.test.ts` | PASS (0 failures; AC24 `<= 4000` tokens) |
| T4 | `unit` | Given `legal-document-generator.md`, `legal-compliance-auditor.md`, and `clo.md` keep byte-identical frontmatter, canonical `soleur:*` IDs, role-tailored prose, Guard 1b anchors, and `recommended-tools.md` anchors, when `components.test.ts`, `legal-template-vendor-surface.test.ts`, `legal-recommended-tools.test.ts`, `harness-parity-tree.test.ts`, and `agent-originality.test.ts` run, then all suites pass with `SKILL_DESCRIPTION_WORD_BUDGET` unchanged (`2582/2605`) and zero new originality warnings. | `bun test plugins/soleur/test/components.test.ts plugins/soleur/test/legal-template-vendor-surface.test.ts plugins/soleur/test/legal-recommended-tools.test.ts plugins/soleur/test/harness-parity-tree.test.ts plugins/soleur/test/agent-originality.test.ts` | PASS (0 failures) |
| T5 | `integration` | Given frontmatter is byte-identical across all edited skill/agent files and `pqc-legal-guardrails.test.ts` declares `// window-assembly:` on `extractSection`, when the 3 harness adapter drift checks, `lint-window-closure-assertion.py`, `markdown-lint.sh`, and `gdpr-gate-self-test.test.sh` run, then all pass with 0 violations. | `bun plugins/soleur/scripts/sync-opencode-adapter.ts --check && bun plugins/soleur/scripts/sync-cursor-name-map.ts --check && bun plugins/soleur/scripts/sync-grok-agent-compat.ts --check && python3 scripts/lint-window-closure-assertion.py && bash scripts/markdown-lint.sh --repo-sweep && bash plugins/soleur/test/gdpr-gate-self-test.test.sh` | PASS (0 drift, 0 lint errors) |
| T6 | `integration` | Given `NOTICE` `lifted-files` are untouched, when `vendor-pin-integrity.sh --verify-upstream` runs (local or CI `vendor-pin-required` job), then all 8 upstream goSprinto bindings verify green. | `bash plugins/soleur/skills/gdpr-gate/scripts/vendor-pin-integrity.sh --verify-upstream` | PASS (`all 8 NOTICE upstream-blob-sha bindings verified`) |
| T7 | `integration` | Given the final PR diff on `feat-one-shot-13776-pqc-gdpr-legal-guardrails`, when inspecting `git diff --name-only origin/main` and running CI required checks (`test`, `vendor-pin-required`, `guards-ruleset`, `gdpr-gate-self-test`), then zero forbidden files are touched and all required checks pass. | `git diff --name-only origin/main` + CI required checks on pushed head | PASS (only the 6 plugin files + 2 test files + archived KB artifacts) |

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| Computing `local-blob-sha` before a final markdown-lint or trailing-newline edit on `crypto-pqc.md` causes `vendor-pin-integrity` SHA mismatch | High if unguarded | Blocks commit/CI | Compute `git hash-object --no-filters plugins/soleur/skills/gdpr-gate/references/layers/crypto-pqc.md` **after** final prose + markdown-lint pass, then run `vendor-pin-integrity.test.sh` immediately. |
| Editing top-level `last-verified: 2026-12-07` in `NOTICE` violates ADR-203 | Medium | Review block / compliance drift | Leave top-level `last-verified: 2026-12-07` byte-identical; put `last-verified: 2026-12-16` only on line 2 of `crypto-pqc.md` and indented inside the `soleur-authored:` item in `NOTICE`. |
| Copying identical PQC phrasing across `legal-compliance-auditor.md`, `legal-document-generator.md`, and `clo.md` triggers `agent-originality.test.ts` (>=30% WARN / >=50% FAIL) | Medium | Blocks CI | Keep each file's prose tailored to its distinct role (audit rubric vs. drafting prohibition vs. executive governance) and run `agent-originality.test.ts` immediately. |
| Introducing a bare `[TODO]`/`[INSERT]` token or disturbing a Guard 1b anchor in `legal-document-generator.md` breaks `legal-template-vendor-surface.test.ts` | Low | Blocks CI | Keep all existing lines of `legal-document-generator.md` verbatim; explicitly forbid bare-bracket placeholder emission in the new PQC subsection; run `legal-template-vendor-surface.test.ts`. |
| Using single-pass `.replace(/<!--[\s\S]*?-->/g, "")` in `pqc-legal-guardrails.test.ts` triggers CodeQL High alert (`js/incomplete-multi-character-sanitization`) | Medium | Blocks merge | Reuse the iterative `indexOf("<!--")` / `indexOf("-->", openIdx + 4)` comment stripper from W2.2 `pqc-agents.test.ts`. |
| Precedent check (Phase 4.4) | — | — | Verified precedents: `plugins/soleur/skills/gdpr-gate/references/legal-consent.md` (Soleur-authored layer shape + line-1 header), `plugins/soleur/skills/gdpr-gate/NOTICE` (`soleur-authored:` pin pattern from `#7710`), `plugins/soleur/test/pqc-agents.test.ts` (W2.2 iterative `stripHtmlComments`, `// window-assembly:` `extractSection`, population floors, mutation tests), and `docs/legal/disclaimer.md` (§2.2/§2.3/§8b). |

---

## Sharp Edges

- **Compute `local-blob-sha` LAST:** Any single-byte edit to `crypto-pqc.md` (including adding/removing a trailing newline) changes `git hash-object --no-filters` output. Recompute and update `NOTICE` as the final step before running `vendor-pin-integrity.test.sh`.
- **No backtick `references/...` paths in `gdpr-gate/SKILL.md`:** `components.test.ts` (`No backtick file references in skills`) fails on any backticked `` `references/...` `` span in `SKILL.md` — always use markdown link syntax `[layers/crypto-pqc.md](../references/layers/crypto-pqc.md)`.
- **No `.github/workflows/` literal in `pqc-legal-guardrails.test.ts`:** Keeps the new test file outside `scripts/workflow-consumer-census.tsv` scope cleanly.
- **`// window-assembly:` required on `*Section` helpers:** `scripts/lint-window-closure-assertion.py` scans every `*.test.ts` under `plugins/soleur/test/` for `*Window`/`*Region`/`*Section` helpers; annotate `extractSection()` explicitly.
- **No new `recommended-tools.md#...` anchors in `clo.md`:** `legal-recommended-tools.test.ts` verifies every `recommended-tools.md#<anchor>` ref in `clo.md` resolves to one of the 6 frozen H2 sections.
- **Markdown lint (`MD031`/`MD032`/`MD038`):** Keep blank lines before and after every bullet list and fenced code block across all created and edited markdown files.
