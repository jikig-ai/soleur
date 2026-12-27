---
date: 2026-12-24
topic: opencode-stage3-dark-prep
issue: 14404
related_issues: [13980, 9773, 14514, 14416, 14417, 14491]
branch: feat-opencode-stage3-dark-prep
pr: 14629
lane: cross-domain
brand_survival_threshold: single-user incident
---

# Stage-3 Dark Prep (`§Stage-2.5b`) — OpenRouter Hosted OpenCode (`#14404`)

## What We're Building

A strictly dark, `$0.00`-incremental-spend preparation slice (`§Stage-2.5b`, flags off: `FLAG_OPENCODE_OPENROUTER_BYOK=0`, `FLAG_OPENCODE_ENGINE=0`, zero live OpenRouter keys, zero live inference calls, zero monitor arming, zero infrastructure mutations, zero edits to public `docs/legal/*` or `TC_VERSION` `2.6.2`) retiring the four unblocked Stage-3 PR D packages from `knowledge-base/engineering/operations/references/opencode-stage3-wbs-v2.5.md` while hard external and prerequisite gates (`D7` `#9773`, `OD-08` `#14514`, post-`2027-01-10` OpenRouter DPA `#14416`, `#14491`, and live spend authorizations) remain open:

1. **`W38` (End-to-End Offboarding State Machine & Authoritative Read-Back):** Additive dark-at-merge migration `212_opencode_offboarding_state.sql` (plus `.down.sql`, `verify`, `table-grants.ts`, and `check-tom4-rls-posture.sh` WORM count parity) adding persisted offboarding state (`requested` / `pending` / `confirmed` / `failed` / `unknown`), 300-second customer-direct OpenRouter revocation checkpoints, CLO legal-hold pause (`GDPR Art. 17(3)(e)`), reverse-topological `account-delete.ts` integration (`212 -> 211 -> 209 -> 208 -> 207`), and narrow `service_role`-only `STABLE` `SECURITY DEFINER` read-back RPCs across migrations `207`–`211` (zero ciphertext, zero WAL writes on GET). Exposed via one consolidated `GET /api/services/opencode/status` route and flag-independent `safe_lifecycle` local teardown endpoints (`POST /api/services/credentials/[apiKeyVersionId]/revoke`, `POST /api/services/opencode/offboard`) protected by a zero-row dark-at-merge write guard.
2. **`W31` (Dark-Gated Customer UI Surfaces & WS Provenance Delta):** Flag-off implementation of the 9 customer UI surfaces and WebSocket refusal/usage-provenance projections (`OD-02` / `OD-04` 12-frame progressive disclosure, R1–R6 refusal states, independent `confirmed` / `partial` / `unknown` read-back, canonical CFO cap arithmetic `A` / `A−R` / `R−A`, and isolated Frame 12 `Soleur-Managed Execution (Coming Later / Not Available)`), strictly server-gated behind `isOpencodeOpenRouterByokEnabled(organizationId)` with zero OpenRouter DOM rendered when dark. Backed by a single server-owned copy/policy projection contract (eliminating hardcoded model, outbox, backup, and internal-ID literals in JSX) and scrubbing the `"PR D"` label leak from `broker_validation_not_armed` in `apps/web-platform/app/api/services/candidates/[credentialId]/route.ts`.
3. **`W39` (Internal Exception Unit-Economics & Shadow-Labor Model):** Recomputed live from `knowledge-base/operations/expenses.md` and `knowledge-base/engineering/operations/references/opencode-w10-capacity-results.md` (preserving `W10` `soleur-dev` EBS `WARN` on WAN `p99=344.913ms` and live Better Stack `18/23 -> 19/23` heartbeat cliff), parameterized across `$50/$100/$150/h` shadow labor bands and `$100/$250/$500/mo` `OD-10` cohort-ceiling scenarios (`$0.00` spend authorized), encoding `OD-06` `<40%` cost-to-serve (`>=60%` net margin at 100% redemption), Segment B underwriting warning, `attempts>1` treatment, and the accounting rule that customer-paid BYOK is neither Soleur revenue nor inference COGS.
4. **`W40` (Segment B BYOK Support Readiness):** Internal OpenRouter BYOK support runbook (zero-SSH primary probes per `hr-no-ssh-fallback-in-runbooks`), 4 placeholder-only customer templates bound to `W38`'s 4-layer read-back states (`Cohort Activation & Day-14/30`, `Cap-Block / UNKNOWN_EXPOSURE`, `Incident & 4h Update`, `Offboarding Multi-State Read-Back`), Mon–Fri `09:00–18:00 CET/CEST` operational targets (non-SLA, non-statutory), CTO escalation matrix, and dark tabletop + fixture dry-run evidence.

## User-Brand Impact

- **Artifact:** Hosted OpenCode BYOK dark customer UI (`W31`), end-to-end credential offboarding and Art. 17 read-back state machine (`W38`), internal exception unit-economics underwriting model (`W39`), and Segment B BYOK support templates/runbook (`W40`).
- **Vector:** Prematurely exposing unapproved OpenRouter UI or writing dark rows while `FLAG_OPENCODE_OPENROUTER_BYOK=0`, leaking internal stage/ID strings or stale preview-model/`64 MiB`/unverified-backup disclosures in customer DOM, falsely reporting local deletion as upstream OpenRouter key revocation, silently dropping a CLO legal hold during account erasure, or locking a partner out of status read-back/revocation during an emergency kill-switch flip.
- **Threshold:** `single-user incident` (unconditional per #5175; carried forward into `spec.md` and `plan`).

## Why This Approach

Three candidate approaches were evaluated:

1. **Approach 1 (Chosen) — Unified `§Stage-2.5b` Dark Prep (`W38` + `W31` + `W39` + `W40`):** Retires all four unblocked dark Stage-3 packages in one coordinated spec/plan so migration `212` read-back RPCs, `W38` offboarding states, `W31` UI projections, and `W40` multi-state templates share one verified contract, leaving only hard-gated tracks (`D7` `#9773`, `OD-08` `#14514`, post-`2027-01-10` `#14416`, `W27`–`W30`/`W32`/`W35`).
2. **Approach 2 (Rejected) — Two-PR Split (Code `W38`+`W31` now; Non-Code `W39`+`W40` follow-up PR):** Smaller code PR, but adds a second review cycle and decouples `W40` template/dry-run verification from `W38` state contracts.
3. **Approach 3 (Rejected) — Foundation-First (`W38`+`W39`+`W40` now; defer `W31` UI until post-`2027-01-10`):** Avoids pre-`2027-01-10` UI copy handling, but leaves the largest engineering package (`W31`, `4.0–7.5d` HOLD) on the post-`2027-01-10` critical path alongside `W27`–`W30`/`W32`/`W35`; the server-owned copy projection contract already eliminates JSX copy churn across `2027-01-10`.

## Key Decisions

| Decision | Outcome & Rationale | Authority |
|---|---|---|
| **Scope & sequencing** | Execute unified dark prep slice (`W38` + `W31` + `W39` + `W40`) at `$0.00` spend with `FLAG_OPENCODE_OPENROUTER_BYOK=0` and `FLAG_OPENCODE_ENGINE=0`; keep `D7` (`#9773`), `OD-08` (`#14514`), `D4` (`#14416` post-`2027-01-10`), `#14417` CWV enrollment, `#14491`, and live `W27`–`W30`/`W32`/`W35` held. | Operator (`2026-12-24`) |
| **`W38` persistence & read-back schema** | Author additive dark-at-merge migration `212_opencode_offboarding_state.sql` (`.down.sql`, `verify`, `table-grants.ts`, `check-tom4-rls-posture.sh` WORM count parity, reverse-topological `account-delete.ts` `212 -> 211 -> 209 -> 208 -> 207`) for persisted offboarding/300s-checkpoint/CLO-legal-hold state plus narrow `service_role`-only `STABLE` `SECURITY DEFINER` read-back RPCs across `207`–`211` (zero ciphertext, zero WAL writes on GET). | Ruled by CTO agent (`2026-12-24`, Item 1) |
| **Visual design & `W31` copy projection** | Reuse committed `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding-delta-v2.pen` (`6ef57ccd…`, 18 frames / 18 Retina PNGs in `delta-v2-screenshots/`, Gate 4 PASS WITH CONDITIONS) as structural blueprint with zero layout/flow changes. Enforce a single server-owned copy/policy projection contract in `W31` (zero hardcoded model, provider-pin, outbox-cap, backup-window, or internal-ID literals in JSX; scrub `"PR D"` from `broker_validation_not_armed` in `candidates/[credentialId]/route.ts`). Document the 2 copy errata (`mistralai/mistral-5-flash` -> GA MIT `openrouter/deepseek/deepseek-v4.1-flash` on `google-vertex/global` Verified ZDR; `64 MiB` / unverified backups -> `512 MiB` `w17-outbox-v2` / 7d Supabase `pitr_enabled=false` & 0 Hetzner backups) and hold one text-only `.pen` errata sync + light-mode/mobile live-browser WCAG 2.2 AA QA (`N04`) as a pre-enablement gate after `2027-01-10`. | Ruled by CTO agent (`2026-12-24`, Item 2) |
| **Asymmetric dark vs `safe_lifecycle` API boundary** | Keep all create/configure/policy-write routes strictly flag-gated (`403 provider_rollout_hidden`). Keep consolidated `GET /api/services/opencode/status` (`STABLE`, zero WAL writes, zero ciphertext) and local teardown routes (`POST /api/services/credentials/[apiKeyVersionId]/revoke`, `POST /api/services/opencode/offboard`, plus existing `POST /api/services/grants/[grantId]/withdraw` and `DELETE /api/services`) flag-independent so kill-switch flips never trap active partners — paired with a strict zero-row dark-at-merge guard refusing writes (`403`/`404`, 0 DB writes) when dark and the workspace has zero OpenCode rows. | Ruled by CTO agent (`2026-12-24`, Item 3) |
| **`W39` financial parameters** | Ship parameterized sensitivity tables now (`$50/$100/$150/h` shadow labor; `$100/$250/$500/mo` `OD-10` two-tier cohort ceiling scenarios; `$0.00` spend authorized), recomputed live from `expenses.md` and `opencode-w10-capacity-results.md`. Lock exact founder numbers once `W28` measures live cost per run before Partner #1. | Operator (`2026-12-24`) + CFO |
| **`W40` owner & `OD-06` bar** | Carry forward Jean as primary Mon–Fri `09:00–18:00 CET/CEST` custodian under CPO ownership until Paid Partner #2 (matching `segment-b-takeover-offboarding.md`), CTO as escalation co-owner, operational targets framed strictly as non-SLA/non-statutory, and unchanged `OD-06` Day-14/30 stop/scale criteria (`>=2/3` partners shipping `>=1` PR + verified `<40%` cost-to-serve / `>=60%` net margin + Model 1 WTP). | Carried forward (`OD-05` / `OD-06`) |
| **WBS v2.5 conservation & actuals window** | Book effort solely in a distinct append-only `§Stage-2.5b` actuals window (never mixed into `§Stage-2.5a`, archived `§PR C`, or live `§PR D`). Preserve zero-summing, 45-package conservation (`W01`–`W45`), `W29`/`W45` `UNESTIMATED` locks, non-zero Stage-3 live residuals (`W31` live WCAG/`#14417` enrollment, `W38` live 300s/provider proof, `W39` post-`W28` lock, `W40` live partner onboarding), `W18` in `§Ongoing operations`, and separate `D1`–`D10` / `D7` (`#9773`) / `OD-08` (`#14514`) tracks. | CTO + CFO (`opencode-stage3-wbs-v2.5.md`) |
| **Legal publication freeze & GDPR gate** | Zero edits to public `docs/legal/*`, Eleventy mirrors, `LEGAL_DOC_SHAS`, or `TC_VERSION` (`2.6.2`). Run `soleur:gdpr-gate` at plan Phase 2.7 and work Phase 2 exit (`hr-gdpr-gate-on-regulated-data-surfaces`). Obtain CLO sign-off on migration `212` internal DPA Schedule 4 TOM 7 parity and N3-equivalent `safe_lifecycle` posture during plan/PR review. | CLO (`2026-12-24`) |
| **Productize checkpoint (Phase 2.5)** | Not a recurring workflow pattern — one-off Stage-3 dark-prep slice for `#14404` (recurring probes `W36`/`W37` were already productized in Stage-2.5a PR `#14603`). No new skill candidate filed. | Brainstorm Phase 2.5 |

## Open Questions

- **For `soleur:plan` (within scope):**
  1. Exact column/RPC contract for migration `212_opencode_offboarding_state.sql` (table names, `opencode_offboarding_events` WORM trigger function name updating `check-tom4-rls-posture.sh` from 25 -> 26 WORM functions, `account-delete.ts` legal-hold check behavior, and exact `STABLE` read-back RPC signatures across `207`–`211`).
  2. CLO review of internal `data-processing-agreement-template.md` TOM 7 parity (25 -> 26 WORM functions) and N3-equivalent dark-at-merge sign-off for `POST .../revoke` and `POST /api/services/opencode/offboard` without touching public `docs/legal/*` or `TC_VERSION` (`2.6.2`).
  3. Exact list of `W31` component/hook file paths and WebSocket error-code/reducer extensions (`lib/ws-zod-schemas.ts`, `lib/ws-client.ts`, `lib/chat-state-machine.ts`) preserving `ADR-255` `Button`/nav-pending ratchets and Solar Radiance light-mode contrast tokens (`amber-800` on `#f4eedf`, `text-soleur-accent-gold-text` for `<=10px` gold text).
- **Parked pre-enablement gates (out of scope for `§Stage-2.5b`; already tracked in open GitHub issues):**
  - `D7` (`#9773` OPEN — out of scope): triggered per-tenant executor isolation (`UNESTIMATED; weeks-scale`), hard-blocks `W27` & PR D customer enablement.
  - `OD-08` (`#14514` OPEN — out of scope): standalone public/outbound/legal/in-app financial-claim reconciliation (`brand-guide.md`, `soleur.ai`, `docs/legal/*`, `api-usage-section.tsx`, `delegation-funded-pane.tsx`).
  - `D4` / `W36` live (`#14416` OPEN — out of scope): `2027-01-03` keep-vs-swap gate and post-`2027-01-10` CLO live public OpenRouter DPA read-back + `W32` public legal lockstep.
  - `W37` live (`#14417` OPEN — out of scope): post-enablement CWV field RUM enrollment (`earliest=<deploy>+1d`, `CWV_RUM_RELEASE` pin, `SENTRY_ACTIONS_RO_TOKEN`).
  - `CLO L2` (`#14491` OPEN — out of scope): prior-session OpenRouter/Mistral account classification.
  - Live `W27` / `W28` / `W29` / `W30` / `W35` + Hetzner `hel1` multi-workspace `W10` soak + single post-`2027-01-10` `.pen` text errata sync & live-browser WCAG 2.2 AA QA (`N04`) + exact founder `W39` shadow-labor/`OD-10` ceiling lock + spend approvals (`W18` armed monitoring, `W28` test spend, `OD-13` `web-2` `$22.83/mo`) — tracked under `#14404` (out of scope).
  - Post-PR operational hygiene: `expenses.md` Hetzner host count update (`4/10` -> `6/10` per `OD-12`) and overdue `verify_by` refresh via `soleur:operations:ops-advisor` (out of scope).

## Domain Assessments

**Assessed:** Marketing, Engineering, Operations, Product, Legal, Sales, Finance, Support

*(Sales / CRO omitted: zero outbound pipeline, deal negotiation, or public pricing-page launch in this dark `$0.00` prep slice; Segment B partner charter terms remain frozen by `OD-01`/`OD-06`/`OD-10`.)*

### Product

**Summary:** Segment B (`#13980`) remains Hypothesis/Building with 0 validated partners, so dark prep cleanly retires non-credential PR D work while `#9773`, `#14514`, and `#14416` hold live enablement. Flagged two verified copy drifts in `delta-v2.pen` (`mistralai/mistral-5-flash` -> `deepseek-v4.1-flash` on `google-vertex/global`; `64 MiB`/unverified backups -> `512 MiB`/7d Supabase & 0 Hetzner backups), requiring server-parameterized copy binding in `W31` plus a single post-`2027-01-10` text-only `.pen` sync and live-browser WCAG 2.2 AA QA (`N04`) before flag-on.

### Legal

**Summary:** Conditional pass for dark-only ship behind `FLAG_OPENCODE_OPENROUTER_BYOK=0` / `FLAG_OPENCODE_ENGINE=0` with a strict freeze on public `docs/legal/*`, Eleventy mirrors, `LEGAL_DOC_SHAS`, and `TC_VERSION` (`2.6.2`). Requires `W31` copy to reflect GA MIT `deepseek-v4.1-flash` (`google-vertex/global` Verified ZDR, never DeepSeek PRC API, customer-selected BYOK provider, pre-`2027-01-10` DPA hold), `W38` read-back to cite verified 7d Supabase backups (`pitr_enabled=false`), `0` Hetzner backups, `min(7d, 512 MiB)` outbox, and 7-year BYOK vs 10-year L123-22 retention separation, and mandatory `soleur:gdpr-gate` at plan Phase 2.7 and work Phase 2 exit.

### Engineering

**Summary:** Verified fail-closed dark containment (`rolloutHidden: true` unchanged, `W31` server-gated behind `isOpencodeOpenRouterByokEnabled`, `#14417` stays unenrolled) and issued three binding rulings (`2026-12-24`): author additive dark-at-merge migration `212_opencode_offboarding_state.sql` with `STABLE` read-back RPCs across `207`–`211` and `account-delete.ts` reverse-topological wiring; enforce one server-owned copy/policy projection contract + `"PR D"` API leak scrub while reusing `delta-v2.pen`; and enforce the asymmetric flag-gated create/configure vs zero-row-guarded `safe_lifecycle` read-back/teardown API boundary.

### Finance

**Summary:** Confirmed `$0.00` incremental spend and scoped `W39` to live `expenses.md` recomputation, `OD-06` `<40%` cost-to-serve (`>=60%` net margin at 100% redemption + Segment B underwriting warning), `OD-10` two-tier cohort ceiling, `attempts>1` accounting treatment, and vendor-cliff headroom (1 Better Stack heartbeat slot post-`factory_runner_stg`, `10/10` uptime, `W10` EBS `WARN` unpromoted). Parameterized sensitivity tables satisfy dark prep while deferring exact founder rate/ceiling lock until `W28`; effort books strictly in `§Stage-2.5b` under WBS v2.5 zero-summing and conservation rules.

### Operations

**Summary:** Go for dark prep with zero monitor, host, seat, or DNS headroom consumption. Enforces `hr-no-ssh-fallback-in-runbooks` across `W38`/`W40` runbooks (no-SSH primary probes only), grounds `W38` 4-layer read-back in verified `OD-12` backup reality (7d Supabase physical, 0 Hetzner backups), and flags post-PR `expenses.md` hygiene (`6/10` Hetzner hosts vs stale `4/10`, overdue `verify_by` rows).

### Support

**Summary:** Confirmed `knowledge-base/support/templates/` currently lacks OpenRouter BYOK templates and runbook (`segment-b-takeover-offboarding.md` covers baseline Segment B ops under Jean as solo custodian until Paid Partner #2). Scoped `W40` (`Q12` / `OD-05`) to CPO-owned runbook + CTO escalation matrix, Mon–Fri `09:00–18:00 CET/CEST` operational targets (non-SLA), 4 placeholder-only customer templates bound to `W38` multi-state read-back, and a dark tabletop + synthetic fixture dry run.

### Marketing

**Summary:** Pass with guardrails for dark prep with zero public announcements or docs publication. Locks `W31`/`W40` verbatim to `OD-02` offering names (`Bring Your Own OpenRouter Key (Design-Partner Exception)` vs isolated Frame 12 `Soleur-Managed Execution (Coming Later / Not Available)`), enforces Segment B plain-language register with zero internal IDs in DOM, strictly isolates `#14514` (`OD-08`)-owned files, and flags Solar Radiance light-mode/mobile parity for pre-enablement WCAG QA.

## Capability Gaps

1. **Missing authenticated/service read-back RPCs on migrations `208`/`209`/`211` and `api_key_leases` (Engineering):** Verified by inspecting `apps/web-platform/supabase/migrations/207_opencode_credential_lifecycle.sql` (`REVOKE ALL` on `api_key_leases`/`api_key_lifecycle_events`), `208_opencode_residency_policy.sql`, `209_opencode_customer_authorization.sql` (`public.customer_authorization_grants`), and `211_opencode_request_cap_ledger.sql` (`REVOKE ALL` with zero read RPCs), plus stubbed `readActivePolicy` (`server/opencode-residency-policy.ts`) and `readGrant` (`server/customer-authorization.ts`) and zero read methods on `server/opencode-cap-ledger.ts`. Also zero GET OpenCode endpoints exist under `apps/web-platform/app/api/services/` or `apps/web-platform/app/api/admin/opencode-*/`. Addressed by migration `212` + `GET /api/services/opencode/status`.
2. **Missing persisted `W38` offboarding/300s-checkpoint/CLO-legal-hold state and `safe_lifecycle` local teardown routes (Engineering / Legal):** Verified across `migrations/207`–`211`, `apps/web-platform/server/account-delete.ts` (invokes `anonymise_opencode_*` without legal-hold guard), and `apps/web-platform/app/api/services/` (only `grants/[grantId]/withdraw/route.ts` exists as `safe_lifecycle`). Addressed by migration `212`, `POST .../revoke`, and `POST /api/services/opencode/offboard`.
3. **Internal `"PR D"` label leak in customer-reachable error path (Engineering / Product):** Verified at `apps/web-platform/app/api/services/candidates/[credentialId]/route.ts` (`broker_validation_not_armed` returns `"Broker validation execution requires PR D provider qualification enablement"`), violating `UX-OD04`. Addressed in `W31` alongside the server-owned copy/policy projection contract.
4. **Missing `W39` exception unit-economics & `W40` OpenRouter BYOK support artifacts (Finance / Support):** Verified via `ls` across `knowledge-base/finance/` and `knowledge-base/support/templates/` (contains only `git-data-unavailable-tester-message.md`). Addressed directly by `W39` and `W40` in this slice.

## Roadmap Drift

```text
none
```

roadmap.md was not edited by this brainstorm.

## Next Steps

→ Proceed to `soleur:plan` to author the phased implementation plan and `tasks.md` for `feat-opencode-stage3-dark-prep` (Ref `#14404`, PR `#14629`), running `soleur:gdpr-gate` at plan Phase 2.7.
