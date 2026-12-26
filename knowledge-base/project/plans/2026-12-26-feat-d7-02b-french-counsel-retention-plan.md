---
title: "feat(legal): D7-02b external French counsel retention pack and expense ledger row"
type: feat
date: 2026-12-26
branch: feat-one-shot-d7-02b-french-counsel-retention
issue: 9853
related_issues: [9773, 14404, 9842, 9851, 9852, 11637, 13946]
closes: []
---

# Plan: `D7-02b` External French Counsel Retention Pack & Expense Ledger Row

Ref `#9853`, `#9773`, `#14404`, `#9842` (do **not** close any of these issues; `#9853` remains open until external French counsel returns a written disposition).

## Overview

On `2026-12-26`, the operator authorized Wave-1 Approach B (`D7-03` + `D7-02b`). During Step 0a.5 collision checking, open non-draft PR `#14755` (`feat-one-shot-9843-s1a-gvisor-canary`, `Closes #9843`, CI green on run `51992809870`, `mergeStateStatus: CLEAN`) was found to have already executed Stage 0 Spike `S1a` locally with Verdict `FAIL` (`8/10`: `S1a-2` `git clone` `5.34x > 4.0x`, `S1a-6` streaming tail `+34.0 ms > 25 ms`), firing `ADR-325` Flip Fact F2 and routing next to `S1b` (`#9863` Kata Containers / Cloud Hypervisor).

Per binding CTO ruling (`2026-12-26`, Option A, `vehicle=14755`) and explicit operator scope confirmation (`2026-12-26`):

1. Keep PR `#14755` as the sole vehicle for `#9843` (`S1a`) and hold `D7-03` Hetzner Cloud `cpx32` spend at `$0.00` pending `#14755` merge and `S1b` (`#9863`) evaluation.
2. Ship **`D7-02b`** now: book the operator-authorized external French counsel budget (`EUR 2,000–5,000` fixed-scope estimate, Bucket 2 non-recurring cash) as `approved-not-billing` in `knowledge-base/operations/expenses.md` and ship a CLO-reviewed, outbound-ready **External French Counsel Retention Pack** (`knowledge-base/legal/audits/2026-12-26-d7-02b-french-counsel-retention-pack.md`) that updates the substrate framing to cover **both** EU Hetzner Stage-1 candidates (`gVisor`/`runsc` under Jikigai's `2026-03-19` Cloud Console AVV OR `Kata Containers`/`Cloud Hypervisor` on Hetzner Robot bare metal conditioned on verifying/executing Hetzner's Robot Art. 28 AVV before any personal data — gate `D7-G1-AVV`), cleanly separates outbound counsel-facing prose from internal repo traceability, and provides a structured disposition intake record for gates `C-1`, `C-2`, `C-7`, `D7-G1-AVV`, and Art. 36.

## User-Brand Impact

- **Artifact:** `D7-02b` external French counsel retention pack (`knowledge-base/legal/audits/2026-12-26-d7-02b-french-counsel-retention-pack.md`) and `knowledge-base/operations/expenses.md` `One-Time` ledger row.
- **Vector:** Transmitting an inaccurate, narrow, or substrate-stale brief to external French counsel — or leaking internal repository metadata, filenames, issue numbers, or financial metrics in an outbound document — could produce an invalid ePrivacy/DPIA opinion (exposing Jikigai SARL to CPCE/Art. 226-15/CNIL enforcement on State-C activation) or breach confidentiality hygiene (`hr-third-party-content-grep-on-undertaking`). Booking an unverified or malformed expense marker could silently break `expenses-verify-by-check.sh` or misstate cash burn.
- **Threshold:** `single-user incident`.

## Premise Validation & Mechanism Minimality

- **Verified Premises (`2026-12-26`):**
  - PR `#14727` merged Wave-0 deliverables (`d7-9773-per-tenant-executor-wbs-v1.0.md`, `d7-01-exact-image-probe-report.md`, `d7-02-counsel-brief-and-dpia-draft.md`, `d7-06-s4-remote-query-split-blueprint.md`).
  - Open PR `#14755` (`Closes #9843`, CI run `51992809870` green, `mergeStateStatus: CLEAN`) already recorded `S1a FAIL`; CTO ruled Option A (`vehicle=14755`); operator confirmed holding `D7-03` at `$0.00` and shipping `D7-02b` now.
  - `collision-precheck.sh 9853` returned `SOLEUR_COLLISION exit=0 prs=none foreign=none`.
  - `scripts/expenses-verify-by-check.sh` currently parses 42/42 markers with `anomalies=0` (32 pre-existing expired rows untouched by this PR).
- **Property List:**
  1. Cash budget authorization (`EUR 2,000–5,000` fixed-scope est., `$0.00` billed to date) is tracked in the canonical expense ledger with a valid `verify_by` CFO reconciliation marker and zero schema anomalies.
  2. Founder has one standalone, outbound-ready French counsel brief (Part A) covering `ePrivacy Q-1(1)`–`Q-1(5)` and Art. 35(7)/Art. 36 DPIA review, substrate-neutral across EU Hetzner `runsc` and Kata microVMs, derived directly from verified data flows, and sanitized of internal repo identifiers/paths/metrics.
  3. Internal governance & disposition intake record (Part B, explicitly excluded from outbound send) tracks exact discharge criteria for `C-1`, `C-2`, `C-7`, `Q-1(1)`–`Q-1(5)`, and `D7-03` `$0.00` hold provenance.
  4. Zero frozen Stage-3 legal files, zero `opencode-stage3-wbs-v2.5.md` lines, and zero feature flags are modified.
- **Cut List:**
  - `D7-03` Hetzner `cpx32` Terraform root + canary runbook -> cut per CTO Option A (`vehicle=14755`) & operator scope confirmation; deferred pending `#14755` merge and `S1b` (`#9863`).
  - New runtime code / scripts -> cut (YAGNI: existing `scripts/expenses-verify-by-check.sh`, `redact-sentinel.sh`, and markdownlint cover all mechanical verification).

## Files to Edit / Create

1. `knowledge-base/operations/expenses.md` — bump `last_updated: 2026-12-26`; append `D7-02b` `approved-not-billing` row to `## One-Time` with `Amount: 0.00`, `Category: legal`, `Date: 2026-12-26`, and a valid `<!-- estimate verify_by=2027-02-28 owner=cfo source="..." -->` marker.
2. `knowledge-base/legal/audits/2026-12-26-d7-02b-french-counsel-retention-pack.md` — new CLO-reviewed retention pack with:
   - **Part A (Outbound Counsel Brief — Ready to Send Externally):** Plain-language legal brief & data-flow schedule for qualified French *avocat* (Paris Bar, GDPR/ePrivacy/*droit du travail*), substrate-neutral across both EU Hetzner Stage-1 isolation candidates (`gVisor`/`runsc` or `Kata Containers`/`Cloud Hypervisor`), zero internal repo paths/issue numbers/WBS codes/agent names/burn metrics, mandatory AI-draft non-advice disclaimer and no-recipient-warranty clause.
   - **Part B (Internal Governance, Gate-Discharge Checklist & Disposition Intake — Strip Before External Send):** Traceability matrix linking `Q-1(1)`–`Q-1(5)` to `#9853` gates `C-1`, `C-2`, `C-7`, `PA-38`, `PA-43`, `B-1`–`B-11`, `D7-13`, `D7-16`, `W32`, CTO `D7-03` `$0.00` hold record, and structured intake fields for counsel's signed disposition and final invoice.
3. `knowledge-base/project/specs/feat-one-shot-d7-02b-french-counsel-retention/{decision-challenges.md,tasks.md,session-state.md}` — pipeline decision & tracking records (archived before merge per `wg-kb-artifacts-archived-in-pr`).

## Non-Negotiable Guardrails (Zero-Diff Invariants)

- **Zero edits** to frozen Stage-3 legal files: `docs/legal/terms-and-conditions.md`, `docs/legal/sub-processors.md`, `docs/legal/gdpr-policy.md`, `docs/legal/privacy-policy.md`, `docs/legal/acceptable-use-policy.md`, `plugins/soleur/docs/pages/legal/*`, `knowledge-base/legal/article-30*-register.md`, `knowledge-base/legal/customer-dpa-register.md`, `knowledge-base/legal/compliance-posture.md`, `knowledge-base/legal/data-processing-agreement-template.md`, `TC_VERSION = "2.6.2"`.
- **Zero edits** to `knowledge-base/engineering/operations/references/opencode-stage3-wbs-v2.5.md`.
- **Zero spend incurred** (`$0.00` billed; `approved-not-billing` ledger reservation only); zero infra provisioned; zero flag flips (`FLAG_OPENCODE_OPENROUTER_BYOK=0`, `FLAG_OPENCODE_ENGINE=0`, `FLAG_CREDENTIAL_BROKER=0`); `#14417` unenrolled; `#14416` untouched post-`2027-01-10`.
- **Ref-only linking:** PR body uses `Ref #9853`, `Ref #9773`, `Ref #14404`, `Ref #9842` (zero auto-close keywords).

## Acceptance Criteria

*(Deepened with CLO legal-posture ruling `L-D7-02b-1` through `L-D7-02b-5`, `2026-12-26`: Part A must qualify Hetzner Robot bare-metal AVV coverage as unverified and required prior to any personal data on Candidate 2 — tracked as `D7-G1-AVV` in Part B — must name `systemd-journald` `Storage=persistent` / `SystemMaxUse=1G` before Vector filtering, must maintain strict bi-directional Data-Flow Table <-> `Q-1(1)`–`Q-1(5)` noun parity, and must condition all references to PR `#14755` as open/unmerged.)*

1. `knowledge-base/operations/expenses.md` contains the `D7-02b` `approved-not-billing` row in `## One-Time` with `Amount: 0.00` and a valid `verify_by=2027-02-28` CFO estimate marker; `bash scripts/expenses-verify-by-check.sh` parses 43/43 markers with `anomalies=0` and no increase in expired count (`expired=32`); `bash scripts/expenses-verify-by-check.test.sh` exits 0.
2. `knowledge-base/legal/audits/2026-12-26-d7-02b-french-counsel-retention-pack.md` exists, passes CLO legal-posture review (every claim in `Q-1(1)`–`Q-1(5)` and summary sections derived directly from its own data-flow table), and explicitly covers both EU Hetzner Stage-1 sandbox candidates (`gVisor`/`runsc` under Jikigai's `2026-03-19` Cloud Console AVV and `Kata Containers`/`Cloud Hypervisor` conditioned on verifying/executing Hetzner's Robot Art. 28 AVV before personal data — gate `D7-G1-AVV`).
3. Part A (outbound counsel brief) contains zero internal repo identifiers (`#[0-9]{4,5}`, `knowledge-base/`, `apps/web-platform/`, `docs/legal/`, `D7-0`, `W32`, `S1a`, `S1b`, `soleur:`, `PA-38`, `PA-43`, `B-11`, `C-3`, `SOLEUR_`, `iron-proxy` internal paths) and passes `redact-sentinel.sh` cleanly with zero secrets/PII leaks.
4. `git diff --name-only origin/main...HEAD` confirms zero edits to all frozen Stage-3 legal files, `opencode-stage3-wbs-v2.5.md`, and application runtime code.
5. `markdownlint` passes on all added/modified markdown files and `technical-ruling-gate.sh --branch` exits 0.

## Test Scenarios

1. **Expense Ledger Schema & Regression:** Run `bash scripts/expenses-verify-by-check.sh` (assert `candidates=43 parsed_ok=43 expired=32 anomalies=0`) and `bash scripts/expenses-verify-by-check.test.sh` (exit 0).
2. **Outbound Counsel Brief Hygiene & Redaction:** Extract Part A (between `<!-- outbound-brief:start -->` and `<!-- outbound-brief:end -->`) and verify: (a) `redact-sentinel.sh` exits 0, (b) regex hygiene check finds zero internal repo paths, issue/PR numbers, WBS/gate codes, or internal skill/agent names.
3. **Frozen-File Invariance:** Run `git diff --name-only origin/main...HEAD` and assert zero overlap with frozen Stage-3 legal files, `opencode-stage3-wbs-v2.5.md`, or `apps/`.
4. **Markdownlint & Technical-Ruling Gate:** Run `npx markdownlint-cli2` (or repo markdownlint command) on changed `.md` files and `bash "${CLAUDE_PLUGIN_ROOT}/skills/ship/scripts/technical-ruling-gate.sh" --branch` (exit 0).
