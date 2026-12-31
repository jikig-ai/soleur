---
title: "chore(pqc): ratchet encryption-posture ledger for Stripe/Canonical and record 2026-12-31 Cloudflare TLS re-evaluation"
type: chore
date: 2026-12-31
slug: chore-pqc-ledger-ratchet-and-cf-tls-reeval
branch: feat-one-shot-14848-14964-pqc-ledger-ratchet
lane: single-domain
issue: 14848
closes: 14848
related_issues: [14964, 13780, 14081, 14967]
brand_survival_threshold: none
---

# chore(pqc): ratchet encryption-posture ledger for Stripe/Canonical and record 2026-12-31 Cloudflare TLS re-evaluation

## Enhancement Summary

**Deepened on:** 2026-12-31
**Sections enhanced:** Research Insights, Proposed Solution, Acceptance Criteria, Test Scenarios, Dependencies & Risks
**Verification sources:** `scripts/lint-encryption-posture.py`, `scripts/lib/encryption_posture/{constants,schema,sweep,guards_pqc,guards_providers}.py`, `scripts/pqc-public-claim-guard.test.sh`, `plugins/soleur/test/pqc-provider-probe.test.sh`, `scripts/lint-encryption-posture.test.sh`, `apps/web-platform/test/seo-config-rules.test.ts`, `apps/web-platform/infra/inngest-replace-preflight.test.sh`, `apps/web-platform/infra/web-hosts-generic.test.sh`, `apps/web-platform/infra/cloudflare-settings.tf`, `ADR-343`, and CTO Rulings T1–T3.

### Key Improvements

1. Verified exact Layer A date-cap and parity invariants (`EXCEPTION_MAX_DAYS = 90` -> `2026-12-31 + 90d = 2027-03-31`; `PROVIDER_STALE_DAYS = 180` -> `2026-12-31 + 180d = 2027-06-29`; `MB-P8` provider-level vs. `tls_endpoints[]` parity; `MB-P2` `hybrid-mlkem` requires `min_tls_version` in `{"1.3", "ssh-2"}`).
2. Verified all downstream ledger consumers (`seo-config-rules.test.ts` rollback-coupling and SDK POLL ROW guards, `inngest-replace-preflight.test.sh` Guard 1 scope sentence on `connections[6].in_transit.does_not_defend`, `web-hosts-generic.test.sh` `IP_CEIL=292` ceiling, and `pqc-public-claim-guard.test.sh` two-part C1 projection) plus 1-space JSON indentation preservation in `scripts/encryption-posture-ledger.json`.
3. Incorporated binding CTO Rulings T1–T3 (persisted in `knowledge-base/project/specs/feat-one-shot-14848-14964-pqc-ledger-ratchet/decision-challenges.md`), including scoping `providers[3].notes` to the `#14964` TLS/PQC review without discharging open `soleur:legal:clo` Cloudflare DPA items (`Soleur Keyward`, `PA-42`) and keeping `Stripe` / `Canonical` `retrieved_on` / `verify_by` anchored at `2026-12-09` / `2027-06-07`.

## Overview

This scoped ledger-only PR updates five rows in `scripts/encryption-posture-ledger.json` based on live 2026-12-31 measurements:

1. **Monotonic PQC provider ratchet (`Closes #14848`):** Ratchet `providers[2]` (`Stripe`: `api.stripe.com:443`) and `providers[23]` (`Canonical`: `archive.ubuntu.com:443`, `security.ubuntu.com:443`) from `classical` to `X25519MLKEM768` at both endpoint and provider levels per Layer A `MB-P8`, while keeping `connections[18]` (`bastion -> Ubuntu apt mirrors`) at `vendor-blocked` under ADR-343 anti-overclaim.
2. **2026-12-31 Cloudflare edge TLS & Inngest `sdk_url` re-evaluation (`Ref #14964`, `Ref #13780`):** Record the read-only Cloudflare GraphQL analytics + `ssl-mode` evidence showing live HTTP 200 TLSv1.2 traffic and unpinned Inngest v1.53.0 hop-1 client KEX, roll `connections[6]` and `connections[7]` `pqc_exception.expires_on` from `2027-03-06` to `2027-03-31` (exact 90-day ADR-140 R3 cap from `2026-12-31`), refresh `pqc_evidence`, and refresh `providers[3]` (`Cloudflare`) `retrieved_on` (`2026-12-31`), `verify_by` (`2027-06-29`), and `notes`. Keep `#14964` OPEN (`Ref #14964`, never `Closes #14964`).

**Hard scope boundaries:** Zero edits to `apps/web-platform/infra/**` (respecting the `#14081` production hold; `cloudflare-settings.tf` remains `min_tls_version = "1.2"`), zero edits to `docs/legal/**`, Eleventy legal mirrors, or `knowledge-base/legal/public-security-claim-ledger.md` (respecting the `#14967` C1 two-PR split).

## Files to Edit

- `scripts/encryption-posture-ledger.json` — ratchet `providers[2]` (`Stripe`) and `providers[23]` (`Canonical`) to `X25519MLKEM768` + notes; roll `connections[6]` & `connections[7]` `pqc_exception.expires_on` (`2027-03-31`) + `pqc_evidence`; refresh `providers[3]` (`Cloudflare`) `retrieved_on` (`2026-12-31`), `verify_by` (`2027-06-29`), and `notes`. Preserve existing 1-space JSON indentation so the diff stays surgical (~30 changed lines).

## Files to Create

- None (product/code files). Planning/spec artifacts live only under `knowledge-base/project/plans/` and `knowledge-base/project/specs/feat-one-shot-14848-14964-pqc-ledger-ratchet/`.

## Stack Skills

- `soleur:typescript-node` (repo carries `tsconfig.json`; this PR edits JSON only)
- `soleur:nextjs-react` (`stack=nextjs; app_dirs=apps/web-platform`; no files under `apps/web-platform/**` are edited by this PR)

## Research Insights

### Premise Validation (Phase 0.6)

All cited issues, PRs, files, and collision checks were verified live on `2026-12-31`:

- `#14848` (`OPEN`): `chore(pqc): ratchet encryption-posture ledger for newly PQC-capable endpoints` (auto-created by `pqc-provider-probe`, run `52235995830`).
- `#14964` (`OPEN`): `chore(pqc): re-evaluate Cloudflare edge min_tls_version 1.2 and Inngest sdk_url classical-exception` (tracks `connections[6]`, `connections[7]`, `providers[3]`).
- `#13780` (`OPEN`): PQC migration epic.
- `#14081` (`OPEN`): production hold on `apps/web-platform/infra/**` (peer deploy fan-out TLS).
- `#14967` (`OPEN`): C3 human-principal sign-off and atomic C4 publication of PQC disclosures in `docs/legal/*`.
- PR `#15083` (`OPEN`, draft): this branch's draft PR (`WIP: feat-one-shot-14848-14964-pqc-ledger-ratchet`).
- `collision-precheck.sh 14848` and `collision-precheck.sh 14964`: only matching open PR is `#15083` itself; two foreign `test-all.sh` PIDs belong to unrelated worktree `feat-12868-deploy-hostnames-pr2`.
- `apps/web-platform/infra/cloudflare-settings.tf` confirmed at HEAD: `min_tls_version = "1.2"`, `tls_1_3 = "on"`, `zero_rtt = "off"`.
- Baseline `python3 scripts/lint-encryption-posture.py --repo-sweep --today 2026-12-31`: `encryption-posture: 32 stores, 37 connections, 0 unledgered, 0 failing checks -> PASS`.
- ADR corpus check: `ADR-140` and `ADR-343` (including Wave 4 addendum, 2026-12-29) explicitly govern the 90-day `pqc_exception` cap, `vendor-blocked` polarity, hybrid-first fallback, and C1 two-PR split; no proposed edit conflicts with any rejected alternative.

### Mechanism Minimality (Phase 0.6b)

**Property List:**

1. `scripts/encryption-posture-ledger.json` records `X25519MLKEM768` on `Stripe` (`api.stripe.com:443`) and `Canonical` (`archive.ubuntu.com:443`, `security.ubuntu.com:443`) at both endpoint and provider levels so `scripts/probe-pqc-compliance.sh` transitions from `verdict=upgrade` (`upgrades=3`) to `verdict=clean` (`upgrades=0`) and protects against future classical regression.
2. `connections[18]` (`bastion -> Ubuntu apt mirrors`) remains `vendor-blocked` (`min_tls_version: "1.2"`) so bastion `apt`/GnuTLS client KEX is never overclaimed from server-side OpenSSL probes.
3. `connections[6]` and `connections[7]` record the `2026-12-31` Cloudflare GraphQL + `ssl-mode` + Inngest v1.53.0 re-evaluation and roll `pqc_exception.expires_on` to `2027-03-31` (90 days from `2026-12-31`), keeping `#14964` open and `apps/web-platform/infra/cloudflare-settings.tf` untouched.
4. `providers[3]` (`Cloudflare`) refreshes `retrieved_on` (`2026-12-31`), `verify_by` (`2027-06-29`), and `notes` (scoped to the `#14964` TLS/PQC re-evaluation without claiming a fresh DPA audit).
5. Zero edits touch `apps/web-platform/infra/**`, `docs/legal/**`, Eleventy legal mirrors, or `knowledge-base/legal/public-security-claim-ledger.md`.

**Cut List:** None — zero new scripts, guards, workflows, or schema fields are proposed; all properties are enforced by existing Layer A (`scripts/lint-encryption-posture.py`), `scripts/probe-pqc-compliance.sh`, and `scripts/pqc-public-claim-guard.test.sh`.

### Verified Ledger & Guard Invariants (Deepen Pass)

- **Layer A date boundaries (`scripts/lib/encryption_posture/constants.py`, `guards_pqc.py`, `guards_providers.py`):**
  - `EXCEPTION_MAX_DAYS = 90`, checked via strict `days_left > EXCEPTION_MAX_DAYS` (`guards_pqc.py` `MB-15`). On `2026-12-31`, `(2027-03-31 - 2026-12-31).days == 90`, which passes on `2026-12-31` and on every subsequent UTC day through `2027-03-31` (`2027-01-01` -> 89d).
  - `PROVIDER_STALE_DAYS = 180`, checked via strict `(vb_h_date - ret_h_date).days > PROVIDER_STALE_DAYS` (`guards_providers.py` `MB-P8`) and `age < 0` future-date rejection (`guards_pqc.py` `check_retrieved_on_age`). On `2026-12-31` UTC, `retrieved_on: "2026-12-31"` has `age == 0` and `(2027-06-29 - 2026-12-31).days == 180` -> PASS.
- **Layer A `MB-P8` provider/endpoint parity (`guards_providers.py`):** `expected_kex_group` at the provider level MUST equal the set-derived value from `tls_endpoints[*].expected_kex_group` (`"X25519MLKEM768"` when all endpoints are `"X25519MLKEM768"`). Updating only endpoint-level or only provider-level fails `MB-P8`.
- **Layer A `MB-P2` connection polarity (`sweep.py`):**
  - `pqc_kex: "classical-exception"` (`connections[6]`, `connections[7]`) requires `pqc_exception` with all 4 keys (`justification`, `tracking_issue`, `reevaluate_when`, `expires_on`).
  - `pqc_kex: "vendor-blocked"` (`connections[18]`) MUST NOT carry `pqc_exception` and MUST carry `pqc_evidence` (`>= 8` chars); flipping to `hybrid-mlkem` would also fail `MB-P2` because `min_tls_version` is `"1.2"`.
- **Two-part C1 anti-self-certification (`scripts/pqc-public-claim-guard.test.sh`):** Editing `expected_kex_group` and `pqc_evidence` changes the claimability projection (`posture_upgraded = True`), so C1 verifies zero new/changed PQC claims across all 43 `SURFACES`, structural `apps/web-platform/{app,public}`, and CPO-3 skill/agent metadata. Because this PR touches zero public surfaces and zero `disclosed_as` fields, C1 passes cleanly.
- **Downstream ledger-reading tests (verified in source):**
  - `apps/web-platform/test/seo-config-rules.test.ts` (`rollback coupling` + `SDK POLL ROW guard`): asserts `connections[7].in_transit.disclosed_as === "docs/legal/privacy-policy.md:Encryption in transit"` (exactly 1 row), `cert_verification === "on"`, `connections[6]` label prefix `dedicated inngest host -> web-platform app sdk_url poll`, `exception === undefined`, and `connections[6].in_transit.does_not_defend` matching `verified for Inngest v1.53.0 linux amd64 only`. None of those fields are edited.
  - `apps/web-platform/infra/inngest-replace-preflight.test.sh` (`Guard 1 - scope`): reads `connections[6].in_transit.does_not_defend` for the single `verified for Inngest v1.53.0 linux amd64 only` sentence. Untouched.
  - `apps/web-platform/infra/web-hosts-generic.test.sh`: enforces `IP_CEIL=292` on web-1 private IP literals (`10.0.1.10`) across the repo. New prose added to `scripts/encryption-posture-ledger.json` MUST NOT include private IP literals.
- **JSON formatting convention:** `scripts/encryption-posture-ledger.json` uses **1-space indentation** (`json.dumps(..., indent=1)` or surgical line edits). Do NOT reformat the file with 2-space indent, which would create a ~1,900-line noise diff.
- **CTO Rulings (2026-12-31):**
  - `T1`: Ruled by CTO agent, 2026-12-31: keep `cloudflare-settings.tf` untouched (`min_tls_version = "1.2"`), roll `connections[6]` & `connections[7]` `expires_on` to `2027-03-31` with refreshed `pqc_evidence`, refresh `providers[3]` `retrieved_on` (`2026-12-31`) / `verify_by` (`2027-06-29`) / `notes` (explicitly scoping the refresh to `#14964` TLS/PQC, not open CLO Cloudflare DPA items), and keep `#14964` OPEN.
  - `T2`: Ruled by CTO agent, 2026-12-31: keep `connections[18]` at `pqc_kex: "vendor-blocked"` (`min_tls_version: "1.2"`) while ratcheting `providers[23]` (`Canonical`) endpoints + provider-level `expected_kex_group` to `"X25519MLKEM768"` and documenting the server-vs-bastion-client distinction in `providers[23].notes`.
  - `T3`: Ruled by CTO agent, 2026-12-31: keep `providers[2]` (`Stripe`) and `providers[23]` (`Canonical`) `retrieved_on` (`2026-12-09`) and `verify_by` (`2027-06-07`) unchanged (updating only `tls_endpoints[*].expected_kex_group`, top-level `expected_kex_group`, and `notes`) so TLS-only probes never extend `MB-P4b`'s 180-day DPA freshness clock without a DPA review.

## Open Code-Review Overlap

None — `gh issue list --label code-review --state open` returned 0 open issues referencing `scripts/encryption-posture-ledger.json`.

## Proposed Solution

Apply five surgical, 1-space-indented edits inside `scripts/encryption-posture-ledger.json` (preserving all other keys and rows verbatim):

1. **`providers[2]` (`Stripe`):**
   - `tls_endpoints[0].expected_kex_group`: `"classical"` -> `"X25519MLKEM768"` (`api.stripe.com:443`).
   - `expected_kex_group`: `"classical"` -> `"X25519MLKEM768"` (MB-P8 parity).
   - Keep `retrieved_on: "2026-12-09"` and `verify_by: "2027-06-07"` unchanged (CTO Ruling T3).
   - `notes`: replace stale `"api.stripe.com currently negotiates classical X25519 TLS 1.3"` with `"api.stripe.com live-measured X25519MLKEM768 TLS 1.3 on 2026-12-31 via scripts/probe-pqc-compliance.sh (#14848)"`.
2. **`providers[23]` (`Canonical`):**
   - `tls_endpoints[0].expected_kex_group` (`archive.ubuntu.com:443`): `"classical"` -> `"X25519MLKEM768"`.
   - `tls_endpoints[1].expected_kex_group` (`security.ubuntu.com:443`): `"classical"` -> `"X25519MLKEM768"`.
   - `expected_kex_group`: `"classical"` -> `"X25519MLKEM768"` (MB-P8 parity).
   - Keep `retrieved_on: "2026-12-09"` and `verify_by: "2027-06-07"` unchanged (CTO Ruling T3).
   - `notes`: record `2026-12-31` live `scripts/probe-pqc-compliance.sh` measurement of `X25519MLKEM768` on `archive.ubuntu.com:443` and `security.ubuntu.com:443` (`#14848`), and note that `connections[18]` (`bastion -> Ubuntu apt mirrors`) stays `vendor-blocked` pending live bastion `apt` (GnuTLS) client KEX measurement (ADR-343 anti-overclaim, CTO Ruling T2).
3. **`connections[6]` (`dedicated inngest host -> web-platform app sdk_url poll`):**
   - `in_transit.pqc_evidence`: append the `2026-12-31` read-only `#14964` re-evaluation (Cloudflare GraphQL analytics 8-day window `2026-12-24..2026-12-31`: 487,889 TLSv1.3 / 99.93% vs 348 TLSv1.2 / 0.07%, trailing 24h TLSv1.2 HTTP 200 on `app.soleur.ai` (60), `soleur.ai` (26), `deploy.soleur.ai` (1); live `cloudflare-readonly.sh ssl-mode = strict`; Inngest CLI `v1.53.0` hop-1 client KEX not enforced PQ-only; `cloudflare-settings.tf` kept untouched under `#14081` prod hold).
   - `in_transit.pqc_exception.expires_on`: `"2027-03-06"` -> `"2027-03-31"` (exact 90-day ADR-140 R3 cap from `2026-12-31`). Keep `tracking_issue: "#14964"`.
   - Do NOT modify `connection`, `enforced_at`, `tls`, `cert_verification`, `does_not_defend`, or `disclosed_as`.
4. **`connections[7]` (`Cloudflare edge -> web hosts origin for app.soleur.ai`):**
   - `in_transit.pqc_evidence`: append the same `2026-12-31` read-only `#14964` re-evaluation evidence (8-day GraphQL 487,889 TLSv1.3 / 99.93% vs 348 TLSv1.2 / 0.07%; trailing 24h TLSv1.2 HTTP 200 on `app.soleur.ai` (60), `soleur.ai` (26), `deploy.soleur.ai` (1); live `ssl-mode = strict`; `cloudflare-settings.tf` untouched during `#14081` hold to prevent breaking live TLSv1.2 clients).
   - `in_transit.pqc_exception.expires_on`: `"2027-03-06"` -> `"2027-03-31"`. Keep `tracking_issue: "#14964"`.
   - Do NOT modify `connection`, `enforced_at`, `tls`, `cert_verification`, `does_not_defend`, or `disclosed_as` (`"docs/legal/privacy-policy.md:Encryption in transit"` stays verbatim).
5. **`providers[3]` (`Cloudflare`):**
   - `retrieved_on`: `"2026-12-09"` -> `"2026-12-31"`.
   - `verify_by`: `"2027-06-07"` -> `"2027-06-29"` (180 days from `2026-12-31`).
   - `notes`: append the `2026-12-31` `#14964` read-only re-evaluation summary (487,889 TLSv1.3 / 99.93% vs 348 TLSv1.2 / 0.07% over `2026-12-24..2026-12-31`; trailing 24h TLSv1.2 HTTP 200 on `app.soleur.ai` (60), `soleur.ai` (26), `deploy.soleur.ai` (1); `ssl-mode = strict`; `min_tls_version = "1.2"` retained and `connections[6]`/`connections[7]` renewed to `2027-03-31`; explicitly note this `2026-12-31` refresh covers the `#14964` TLS/PQC review and does not discharge open `soleur:legal:clo` Cloudflare DPA verifications for `Soleur Keyward` or `PA-42`).
   - Keep `tracking_issue: "#14964"` and all other fields (`dpa_status`, `compliance_posture_key`, `tls_endpoints`, `expected_kex_group`, `contract_renewal_date`) untouched.
6. **Explicitly untouched:**
   - `connections[18]` (`bastion -> Ubuntu apt mirrors`) stays `pqc_kex: "vendor-blocked"`, `min_tls_version: "1.2"`.
   - `apps/web-platform/infra/**` (including `cloudflare-settings.tf`), `docs/legal/**`, `plugins/soleur/docs/pages/legal/**`, and `knowledge-base/legal/public-security-claim-ledger.md` have zero diff.
   - PR body uses `Closes #14848`, `Ref #14964`, `Ref #13780` (never `Closes #14964`).

## User-Brand Impact

- **If this lands broken, the user experiences:** No direct runtime outage (internal CI ledger metadata only); a malformed ledger edit is caught at PR time by `scripts/lint-encryption-posture.py`, while an inaccurate ratchet would only trigger internal weekly probe alerts or stale exception tracking. Keeping `cloudflare-settings.tf` at `min_tls_version = "1.2"` explicitly prevents breaking live HTTP 200 TLSv1.2 clients on `app.soleur.ai`, `soleur.ai`, and `deploy.soleur.ai`.
- **If this leaks, the user's data / workflow is exposed via:** No user data, credentials, or PII are contained in `scripts/encryption-posture-ledger.json`, which is already tracked in this public repository; zero public security claims are added or changed (`disclosed_as` untouched; `#14967` C1 two-PR split preserved).
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** This PR edits only internal CI ledger JSON metadata with zero runtime, infrastructure, credential, or legal-disclosure changes, whereas the underlying `min_tls_version = "1.2"` retention decision protects against a `single-user incident` on live TLSv1.2 clients by keeping production infrastructure untouched.
- `threshold: none, reason: Only scripts/encryption-posture-ledger.json metadata is modified; apps/web-platform/infra/** and docs/legal/** remain untouched.`

## Observability

```yaml
liveness_signal:
  what: "Layer A encryption-posture sweep (scripts/lint-encryption-posture.py --repo-sweep) in CI required test check + weekly zero-secret pqc-provider-probe job"
  cadence: "per-PR on CI + weekly Sunday 07:00 UTC schedule"
  alert_target: "CI required check merge block + auto-created GitHub issue on regression/upgrade (pqc-provider-probe)"
  configured_in: ".github/workflows/ci.yml (encryption-posture) and .github/workflows/scheduled-terraform-drift.yml (pqc-provider-probe)"

error_reporting:
  destination: "CI check stderr FAIL lines + GitHub Actions workflow annotations (::warning:: 14d advance expiry notice) + pqc-provider-probe GitHub issues"
  fail_loud: "Non-zero exit (1) with explicit FAIL: <row> -> <remediation> line on schema error, MB-P8 mismatch, or expired/over-horizon (>90d) pqc_exception; exit 1/2 in probe-pqc-compliance.sh on TLS KEX regression or probe error"

failure_modes:
  - mode: "Stripe or Canonical TLS endpoint regresses from X25519MLKEM768 back to classical"
    detection: "Weekly scripts/probe-pqc-compliance.sh returns exit 1 verdict=regression"
    alert_route: "scheduled-terraform-drift.yml pqc_file_regression step opens/updates GitHub tracking issue"
  - mode: "connections[6] or connections[7] pqc_exception approaches or passes 2027-03-31"
    detection: "scripts/lint-encryption-posture.py emits 14-day ::warning:: on 2027-03-17 and hard FAIL (exit 1) after 2027-03-31"
    alert_route: "CI encryption-posture required check blocks merges until renewed or closed"
  - mode: "Same-PR public PQC claim paired with ledger upgrade (C1 violation)"
    detection: "scripts/pqc-public-claim-guard.test.sh fails closed with C1-SELF-CERT"
    alert_route: "CI guards-ruleset required check blocks merge"

logs:
  where: "GitHub Actions job logs (ci.yml encryption-posture / guards-ruleset; scheduled-terraform-drift.yml pqc-provider-probe)"
  retention: "GitHub Actions default 90-day workflow log retention + persistent GitHub issues"

discoverability_test:
  command: python3 scripts/lint-encryption-posture.py --repo-sweep
  expected_output: "PASS"
```

## Encryption Posture

> Plan-level posture summary only: in `scripts/encryption-posture-ledger.json`, `Proposed Solution §3–§6` and `AC2`–`AC3` govern the exact surgical edits (preserving `justification`, `reevaluate_when`, `does_not_defend`, `disclosed_as`, and `connections[18]` verbatim).

```yaml
at_rest: []
in_transit:
  - connection: "dedicated inngest host -> web-platform app sdk_url poll (https://app.soleur.ai/api/inngest; leg 2 of the app<->scheduler channel, split from the single pre-flip row)"
    enforced_at: "apps/web-platform/infra/inngest-host.tf (sdk_url = https://app.soleur.ai/api/inngest); apps/web-platform/infra/cloudflare-settings.tf (min_tls_version = \"1.2\", tls_1_3 = \"on\", zero_rtt = \"off\")"
    tls: "HTTPS TLS 1.2+ at Cloudflare edge (tls_1_3=on, X25519MLKEM768 hybrid KEX preferred) with Cloudflare strict Origin CA verification on hop 2"
    min_tls_version: "1.2"
    cert_verification: "on"
    pqc_kex: "classical-exception"
    pqc_evidence: "2026-12-31 read-only #14964 re-evaluation: Cloudflare GraphQL 8-day window (2026-12-24..2026-12-31) 487,889 TLSv1.3 (99.93%) vs 348 TLSv1.2 (0.07%), trailing 24h TLSv1.2 HTTP 200 on app.soleur.ai (60), soleur.ai (26), deploy.soleur.ai (1); cloudflare-readonly.sh ssl-mode=strict; Inngest CLI v1.53.0 hop-1 client KEX not enforced PQ-only; cloudflare-settings.tf untouched during #14081 hold"
    pqc_exception:
      justification: "Zone min_tls_version remains 1.2 to avoid breaking live TLSv1.2 HTTP 200 clients and Inngest CLI v1.53.0 hop-1 client KEX is not enforced PQ-only; Cloudflare edge TLS 1.3 X25519MLKEM768 remains active and live-probed."
      tracking_issue: "#14964"
      reevaluate_when: "Follow-up #14964 classifies TLSv1.2 callers and verifies zero legitimate TLSv1.2 breakage plus Inngest hop-1 PQ readiness after #14081 hold lifts, or expires_on is reached"
      expires_on: "2027-03-31"
    does_not_defend: "Cloudflare edge TLS termination, unmeasured Inngest CLI versions or trust-store overrides, classical TLS 1.2 fallback on external clients, or a compromised endpoint on either side"
    disclosed_as: "not-publicly-claimed"
  - connection: "Cloudflare edge -> web hosts origin for app.soleur.ai (public internet; also the Inngest step-call leg, serve host https://app.soleur.ai, #9139)"
    enforced_at: "apps/web-platform/infra/cloudflare-settings.tf (min_tls_version = \"1.2\", tls_1_3 = \"on\", zero_rtt = \"off\"); apps/web-platform/infra/seo-config-rules.tf (ssl = strict); apps/web-platform/server/origin-tls.ts (ORIGIN_TLS_REQUIRED)"
    tls: "HTTPS TLS 1.2+ at Cloudflare edge (tls_1_3=on, X25519MLKEM768 hybrid KEX preferred) and Cloudflare strict TLS to web host Origin CA on hop 2"
    min_tls_version: "1.2"
    cert_verification: "on"
    pqc_kex: "classical-exception"
    pqc_evidence: "2026-12-31 read-only #14964 re-evaluation: Cloudflare GraphQL 8-day window (2026-12-24..2026-12-31) 487,889 TLSv1.3 (99.93%) vs 348 TLSv1.2 (0.07%), trailing 24h TLSv1.2 HTTP 200 on app.soleur.ai (60), soleur.ai (26), deploy.soleur.ai (1); cloudflare-readonly.sh ssl-mode=strict; cloudflare-settings.tf untouched during #14081 hold"
    pqc_exception:
      justification: "Zone min_tls_version remains 1.2 to preserve compatibility for live TLSv1.2 clients and webhooks alongside TLS 1.3 X25519MLKEM768; Cloudflare Free/Pro does not expose a PQ-only edge toggle."
      tracking_issue: "#14964"
      reevaluate_when: "Follow-up #14964 evaluates strict TLS 1.3 / edge PQ controls after #14081 hold lifts and TLSv1.2 caller triage completes, or expires_on is reached"
      expires_on: "2027-03-31"
    does_not_defend: "Cloudflare edge TLS termination, open origin port 80 behind Cloudflare IP allowlist without Authenticated Origin Pulls (#12743), classical TLS 1.2 fallback, or a compromised endpoint"
    disclosed_as: "docs/legal/privacy-policy.md:Encryption in transit"
  - connection: "bastion -> Ubuntu apt mirrors (archive.ubuntu.com, security.ubuntu.com)"
    enforced_at: "apps/web-platform/infra/bastion-cloud-init.yml write_files /etc/apt/sources.list.d/ubuntu.sources (https URIs) and apps/web-platform/infra/bastion-egress.sh allowlist (tcp/443 only)"
    tls: "https / TLS 1.2+; package integrity by apt's signed InRelease"
    min_tls_version: "1.2"
    cert_verification: "on"
    pqc_kex: "vendor-blocked"
    pqc_evidence: "Ubuntu archive and security apt mirror servers live-probed X25519MLKEM768 in providers[23] on 2026-12-31, but bastion apt (GnuTLS) client PQ KEX has not been live-measured on host (ADR-343 anti-overclaim, tracked #13768)"
    does_not_defend: "a compromised mirror serving packages signed by a compromised Ubuntu archive key, or classical TLS 1.2/1.3 negotiation from bastion apt client"
    disclosed_as: "not-publicly-claimed"
```

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[brief / #14848] Ratchet scripts/encryption-posture-ledger.json for newly PQC-capable provider endpoints (Closes #14848)" | Proposed Solution §1–§2 (`providers[2]` Stripe + `providers[23]` Canonical `tls_endpoints[*].expected_kex_group` and top-level `expected_kex_group` -> `X25519MLKEM768`) | mapped |
| 2 | "[brief] Note: connections[18] (bastion -> Ubuntu apt mirrors) stays vendor-blocked because bastion's apt (GnuTLS) client PQ KEX has not been live-measured (ADR-343 anti-overclaim)." | Proposed Solution §6 & CTO Ruling T2 (`connections[18]` kept `vendor-blocked`) | mapped |
| 3 | "[brief / #14964] record the 2026-12-31 read-only re-evaluation of Cloudflare edge min_tls_version=1.2 and Inngest sdk_url classical-exception (Ref #14964, Ref #13780)" | Proposed Solution §3–§5 (`connections[6]`, `connections[7]` `pqc_evidence` + `expires_on: "2027-03-31"`; `providers[3]` `retrieved_on: "2026-12-31"`, `verify_by: "2027-06-29"`, `notes`; keep `#14964` OPEN) | mapped |
| 4 | "[brief] Zero edits to apps/web-platform/infra/** (keep cloudflare-settings.tf untouched during the #14081 production hold)" | Overview, Files to Edit, AC6 | mapped |
| 5 | "[brief] zero edits to docs/legal/** or knowledge-base/legal/public-security-claim-ledger.md (respecting the #14967 C1 two-PR split)" | Overview, Files to Edit, AC7 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `scripts/encryption-posture-ledger.json` (`providers[2]` Stripe, `providers[23]` Canonical) | "Ratchet scripts/encryption-posture-ledger.json for newly PQC-capable provider endpoints (Closes #14848)" (asks 1–2) | asked |
| `scripts/encryption-posture-ledger.json` (`connections[6]`, `connections[7]`, `providers[3]` Cloudflare) | "record the 2026-12-31 read-only re-evaluation of Cloudflare edge min_tls_version=1.2 and Inngest sdk_url classical-exception (Ref #14964, Ref #13780)" (ask 3) | asked |
| `providers[3].notes` scoping clause (TLS/PQC review does not discharge open CLO Cloudflare DPA items) | — | inferred — justification: CTO Ruling T1/T3 anti-overclaim safeguard preventing `retrieved_on: "2026-12-31"` from misrepresenting open `Soleur Keyward`/`PA-42` DPA status in `compliance-posture.md` |
| Preservation of `Stripe`/`Canonical` `retrieved_on` (`2026-12-09`) and `verify_by` (`2027-06-07`) | — | inferred — justification: CTO Ruling T3 prevents automated TLS-only ratchets from extending `MB-P4b`'s 180-day DPA freshness clock without a DPA audit |

### Split Assessment

- Subsystems touched: 1 — `scripts` (plus `knowledge-base` planning/spec docs)
- Planned files: 1 product file (`scripts/encryption-posture-ledger.json`) | Estimated changed lines: ~30
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] **AC1 (`#14848` Stripe ratchet):** In `scripts/encryption-posture-ledger.json`, `providers[2]` (`Stripe`) sets `tls_endpoints[0].expected_kex_group = "X25519MLKEM768"` and top-level `expected_kex_group = "X25519MLKEM768"`, keeps `retrieved_on = "2026-12-09"` and `verify_by = "2027-06-07"` unchanged (CTO Ruling T3), and updates `notes` to reflect the `2026-12-31` live `X25519MLKEM768` measurement (removing the stale `"currently negotiates classical X25519"` phrase).
- [ ] **AC2 (`#14848` Canonical ratchet + anti-overclaim):** In `scripts/encryption-posture-ledger.json`, `providers[23]` (`Canonical`) sets `archive.ubuntu.com:443`, `security.ubuntu.com:443`, and top-level `expected_kex_group` to `"X25519MLKEM768"`, keeps `retrieved_on = "2026-12-09"` and `verify_by = "2027-06-07"` unchanged (CTO Ruling T3), updates `notes` with the `2026-12-31` measurement and bastion client caveat, and leaves `connections[18]` (`bastion -> Ubuntu apt mirrors`) at `pqc_kex = "vendor-blocked"` and `min_tls_version = "1.2"` (CTO Ruling T2).
- [ ] **AC3 (`#14964` `connections[6]` & `connections[7]` renewal):** In `scripts/encryption-posture-ledger.json`, both `connections[6]` (`dedicated inngest host -> web-platform app sdk_url poll`) and `connections[7]` (`Cloudflare edge -> web hosts origin for app.soleur.ai`) roll `in_transit.pqc_exception.expires_on` from `"2027-03-06"` to `"2027-03-31"` (exact 90-day ADR-140 R3 cap from `2026-12-31`), keep `tracking_issue = "#14964"`, refresh `in_transit.pqc_evidence` with the `2026-12-31` read-only Cloudflare GraphQL (`487,889` TLSv1.3 / `99.93%` vs `348` TLSv1.2 / `0.07%`; trailing 24h TLSv1.2 HTTP 200 on `app.soleur.ai` (60), `soleur.ai` (26), `deploy.soleur.ai` (1)) and `ssl-mode = strict` evidence, and preserve `connection`, `enforced_at`, `tls`, `cert_verification`, `does_not_defend`, and `disclosed_as` verbatim.
- [ ] **AC4 (`#14964` `providers[3]` Cloudflare refresh):** In `scripts/encryption-posture-ledger.json`, `providers[3]` (`Cloudflare`) updates `retrieved_on` to `"2026-12-31"`, `verify_by` to `"2027-06-29"`, and `notes` with the `2026-12-31` `#14964` TLS/PQC re-evaluation summary plus the CTO Ruling T1/T3 clarification that this refresh does not discharge open `soleur:legal:clo` Cloudflare DPA checks (`Soleur Keyward`, `PA-42`).
- [ ] **AC5 (Layer A, C1 public-claim guard, probe suite, and downstream consumers green):** All of the following pass with exit 0:
  - `python3 scripts/lint-encryption-posture.py --repo-sweep --today 2026-12-31` (and default `--today` UTC)
  - `bash scripts/lint-encryption-posture.test.sh`
  - `bash scripts/pqc-public-claim-guard.test.sh`
  - `bash plugins/soleur/test/pqc-provider-probe.test.sh`
  - `bash apps/web-platform/infra/inngest-replace-preflight.test.sh`
  - `(cd apps/web-platform && npx vitest run test/seo-config-rules.test.ts)`
  - Live probe verification: `bash scripts/probe-pqc-compliance.sh` reports `verdict=clean ... regressions=0 errors=0 upgrades=0` (or, if an unrelated endpoint upgrades/blips, confirms `api.stripe.com`, `archive.ubuntu.com`, and `security.ubuntu.com` each report `outcome=ok` / `expected=X25519MLKEM768`).
- [ ] **AC6 (Infra production hold respected):** `git diff origin/main -- apps/web-platform/infra/` is empty (`apps/web-platform/infra/cloudflare-settings.tf` untouched per `#14081` hold).
- [ ] **AC7 (C1 legal-doc split respected):** `git diff origin/main -- docs/legal/ plugins/soleur/docs/pages/legal/ knowledge-base/legal/public-security-claim-ledger.md` is empty (respecting `#14967` C1 two-PR split).
- [ ] **AC8 (Issue linkage discipline):** PR body carries `Closes #14848`, `Ref #14964`, `Ref #13780` and MUST NOT contain `Closes #14964` (`#14964` remains OPEN while `connections[6]`, `connections[7]`, and `providers[3]` point `tracking_issue: "#14964"`).
- [ ] **AC9 (Surgical formatting & IP ceiling):** `scripts/encryption-posture-ledger.json` preserves its 1-space indentation and adds zero web-1 private IP literals (`10.0.1.10`) so `apps/web-platform/infra/web-hosts-generic.test.sh` stays within `IP_CEIL=292`.

## Domain Review

**Domains relevant:** Engineering, Legal (boundary verification only)

### Engineering

**Status:** reviewed
**Assessment:** CTO technical rulings T1–T3 obtained in one batched consultation on `2026-12-31` and persisted to `knowledge-base/project/specs/feat-one-shot-14848-14964-pqc-ledger-ratchet/decision-challenges.md`. Confirmed: (T1) retain `min_tls_version = "1.2"` and renew `connections[6]`/`connections[7]` to `2027-03-31` while keeping `#14964` open and scoping `providers[3].notes` to TLS/PQC only; (T2) retain `connections[18]` at `vendor-blocked` while ratcheting `providers[23]` endpoints; (T3) keep `Stripe`/`Canonical` `retrieved_on`/`verify_by` anchored at `2026-12-09`/`2027-06-07`.

### Legal

**Status:** reviewed (scope-confined; zero legal-doc edits)
**Assessment:** Zero edits to `docs/legal/**`, Eleventy legal mirrors, `article-30-register.md`, or `knowledge-base/legal/public-security-claim-ledger.md`; `disclosed_as` unchanged across all rows; `#14967` C1 two-PR split mechanically verified by `scripts/pqc-public-claim-guard.test.sh`; open `soleur:legal:clo` Cloudflare DPA checks (`Soleur Keyward`, `PA-42`) explicitly preserved as undischarged in `providers[3].notes`.

### Product

**Tier:** none — no user-facing pages, components, or copy touched.

## Test Scenarios

- **TS-1 (`unit`):** Given updated `scripts/encryption-posture-ledger.json`, when running `python3 scripts/lint-encryption-posture.py --repo-sweep --today 2026-12-31`, then exit code is `0` with `0 failing checks -> PASS` (verifying schema, `MB-P8` provider/endpoint parity for `Stripe` and `Canonical`, `MB-15` 90-day `expires_on = "2027-03-31"`, `MB-P8`/`MB-P4b` 180-day `verify_by = "2027-06-29"` on `Cloudflare`, and `MB-P2` polarity on `connections[6]`, `connections[7]`, and `connections[18]`).
- **TS-2 (`unit`):** Given the updated ledger and untouched `scripts/lint-encryption-posture.py`, when running `bash scripts/lint-encryption-posture.test.sh`, then all fixture and mutation-battery cases pass with exit `0`.
- **TS-3 (`integration`):** Given the branch diff against `origin/main` (updating `scripts/encryption-posture-ledger.json` only and zero public-copy files), when running `bash scripts/pqc-public-claim-guard.test.sh`, then the real-tree scan, CPO-3 catalog check, and two-part C1 merge-base anti-self-certification pass with exit `0`.
- **TS-4 (`unit`):** Given the updated ledger, when running `bash plugins/soleur/test/pqc-provider-probe.test.sh`, then all fixture, loopback, and workflow static/mutation cases pass with exit `0`.
- **TS-5 (`unit`):** Given the updated `connections[6]` and `connections[7]` rows (with `does_not_defend` and `disclosed_as` preserved verbatim), when running `bash apps/web-platform/infra/inngest-replace-preflight.test.sh` and `(cd apps/web-platform && npx vitest run test/seo-config-rules.test.ts)`, then both suites pass with exit `0`.
- **TS-6 (`integration`):** Given live network egress and the updated ledger, when running `bash scripts/probe-pqc-compliance.sh --ledger scripts/encryption-posture-ledger.json`, then `tls://api.stripe.com:443`, `tls://archive.ubuntu.com:443`, and `tls://security.ubuntu.com:443` report `X25519MLKEM768` matching expected with `upgrades=0` for all three endpoints.
- **TS-7 (`unit`):** Given `git diff --name-only origin/main`, when inspecting changed paths, then zero files match `apps/web-platform/infra/**`, `docs/legal/**`, `plugins/soleur/docs/pages/legal/**`, or `knowledge-base/legal/public-security-claim-ledger.md`.

## Dependencies & Risks

- **UTC clock boundary on `2026-12-31` -> `2027-01-01`:** `2027-03-31` is 90 days from `2026-12-31` and 89 days from `2027-01-01` (`<= EXCEPTION_MAX_DAYS`), and `retrieved_on: "2026-12-31"` is `<= today` UTC on `2026-12-31` and every day after. No clock-skew failure risk.
- **JSON indentation drift:** Rewriting `scripts/encryption-posture-ledger.json` via `json.dumps(..., indent=2)` would reformat all 1,933 lines. Use targeted edits or `indent=1` + verify `git diff --stat` shows only the five intended rows.
- **Unintended `IP_CEIL` regression:** Keep new prose free of `10.0.1.10` IP literals so `apps/web-platform/infra/web-hosts-generic.test.sh` stays green.
- **Follow-up cadence before `2027-03-31`:** Per CTO Ruling T1 Dissent, before the next `#14964` re-evaluation due `2027-03-31`, classify the trailing-24h TLSv1.2 HTTP 200 callers on `app.soleur.ai` and `deploy.soleur.ai` so any Soleur-owned TLSv1.2 caller can be upgraded or long-term zone policy decided.

## References

- Related issues: `#14848` (Closes), `#14964` (Ref), `#13780` (Ref), `#14081` (Ref — infra hold), `#14967` (Ref — C1 legal split)
- Governing ADRs: `knowledge-base/engineering/architecture/decisions/ADR-140-encryption-posture-as-a-design-time-default.md`, `knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md`
- Decision record: `knowledge-base/project/specs/feat-one-shot-14848-14964-pqc-ledger-ratchet/decision-challenges.md`
- Affected ledger & guards: `scripts/encryption-posture-ledger.json`, `scripts/lint-encryption-posture.py`, `scripts/lib/encryption_posture/guards_providers.py`, `scripts/pqc-public-claim-guard.test.sh`, `plugins/soleur/test/pqc-provider-probe.test.sh`
