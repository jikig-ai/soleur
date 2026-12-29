---
title: "fix(factory-orchestrator): Pin workerd fetch_redirect_error compatibility flag and staging apply provenance"
type: fix
date: 2026-12-17
slug: feat-factory-orchestrator-workerd-fetch-redirect-error
branch: feat-one-shot-14038-workerd-fetch-redirect-error
issue: 14038
closes: []
priority: p1-high
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# fix(factory-orchestrator): Pin workerd `fetch_redirect_error` compatibility flag and staging apply provenance

## Enhancement Summary

**Deepened on:** 2026-12-17
**Sections enhanced:** Overview / Research Insights, Hypotheses (L3->L7), Proposed Solution & Technical Approach, Guard Contract, Acceptance Criteria, Test Scenarios, and Dependencies / Risks (propagated 1:1 to `knowledge-base/project/specs/feat-one-shot-14038-workerd-fetch-redirect-error/tasks.md`)
**Research & verification passes used:** Empirical Cloudflare provider `5.30.0` schema inspection (`terraform providers schema -json`), empirical offline `terraform test` probe (`Terraform v1.17.3` + `cloudflare 5.30.0` `mock_provider`), Worker call-graph audit across all outbound `fetch()` sites, CTO binding rulings (`T1`–`T3`), CPO plan-time brand-survival sign-off (`APPROVED WITH CONDITIONS`, C1–C4), `soleur:gdpr-gate` advisory audit, `c4-count-parity.test.sh`, and `lint-encryption-posture.py --repo-sweep`.

### Key Improvements
1. **Verified Cloudflare provider `5.30.0` `compatibility_flags` schema empirically (`["set", "string"]`, `optional: true, computed: true`):** Proved via `terraform providers schema -json` and an offline `terraform test` run in a temp directory that `cloudflare_workers_script.factory_orchestrator.compatibility_flags == toset(["fetch_redirect_error"])` passes cleanly under `command = plan`, whereas omitting `toset(...)` or asserting `== null` against the omitted computed attribute on `factory_dispatch_sink` risks type/unknown-value failures under `mock_provider`.
2. **Closed the `factory_orchestrator` attribute-drift gap symmetrically with `factory_dispatch_sink`:** Added `ORCH_SCRIPT_ATTRS` (closed 11-attribute allowlist: `SINK_SCRIPT_ATTRS | {"compatibility_flags", "migrations"}`) alongside exact literal list equality `ORCH_COMPAT_FLAGS_PINNED = ["fetch_redirect_error"]` and 8 targeted negative mutations (`M77`..`M84`), verified against existing `main.test.sh` anchors so `M1`..`M76` + `M23` (including `M24_sink_keep_bindings` on `dispatch-sink.tf`) remain undisturbed.
3. **Aligned `terraform fmt` spacing and `README.md` credential provenance precisely:** Accounted for `terraform fmt`'s alignment shift in `worker.tf` (`compatibility_date  = "2026-11-01"` when `compatibility_flags = ["fetch_redirect_error"]` sits beneath it), confirmed zero existing `worker.tf` mutations anchor on `compatibility_date`, and pinned exact Tier-B `soleur-infra-privileged/prd` (`TF_STATE_AWS_ACCESS_KEY_ID`, `TF_STATE_AWS_SECRET_ACCESS_KEY`, `CF_FACTORY_API_TOKEN`, `DOPPLER_TOKEN_TF`) + read-only `soleur/dev` (`NEXT_PUBLIC_SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`) provenance in `apps/factory-orchestrator/README.md` without exposing secret values or tripping `deepen-plan` §4.8 / `lint-infra-no-human-steps.py`.

### New Considerations Discovered
- **Future `compatibility_date` API rejection (`2026-12-22` vs today `2026-12-17`):** Cloudflare Workers enables `redirect: "error"` by default only at `compatibility_date >= "2026-12-22"` and rejects future `compatibility_date` values at upload time (`Can't set compatibility date in the future`). Keeping `compatibility_date = "2026-11-01"` and adding `compatibility_flags = ["fetch_redirect_error"]` is the only immediately deployable fix that preserves strict SSRF/credential-forwarding protection.
- **Exact root-cause trace of both Gate 3 live staging DR failures:** Both `DR-5` (`erase_status_503`) and `DR-7` (`erased_cb_500`) fail at `SupabasePostgrestRunStateRepository.rpc()` (`apps/factory-orchestrator/worker/src/supabase-run-repo.ts:337-339`) when `workerd` throws `TypeError` on `fetch(endpoint, { method: "POST", redirect: "error", ... })`: `/v1/privacy/tenants/:tenantId/erase` catches the error at `index.ts:352-361` and returns `503 art17_purge_incomplete` (`erase_status_503`), while `/v1/callbacks/stage` does not wrap `env.runRepo.getRun()` at `index.ts:787`, surfacing HTTP `500` (`erased_cb_500`).
- **`scripts/guard-vacuity-floor.test.sh` & `main.test.sh` counter discipline:** No unpromoted bash `-lt`/`-le`/`-ge` counter floor over `$pass`/`$fail` may be introduced in `apps/factory-orchestrator/infra/main.test.sh` (existing `M23_empty_dir_floor` and exact `Success! [1-9][0-9]* passed, 0 failed.` regex provide non-vacuity).

## Overview

Fix the ADR-344 Gate 3 live staging Cloudflare `workerd` `TypeError` on outbound `fetch({ redirect: "error" })` — observed during live staging DR qualification as `DR-5` (`erase_status_503`) and `DR-7` (`erased_cb_500`) — by adding `compatibility_flags = ["fetch_redirect_error"]` to `cloudflare_workers_script.factory_orchestrator` in `apps/factory-orchestrator/infra/worker.tf` (keeping `compatibility_date = "2026-11-01"`), pinning the flag and closed attribute allowlist in `apps/factory-orchestrator/infra/main.test.sh` (static HCL AST guard + negative mutations `M77`..`M84`) and `apps/factory-orchestrator/infra/tests/supabase-pin.tftest.hcl` (offline `mock_provider` `command = plan` assertions), and documenting the full staging Terraform apply provenance (`soleur-infra-privileged/prd` Tier-B credentials + read-only `soleur/dev` Supabase inputs) in `apps/factory-orchestrator/README.md`.

Scope is **strictly offline**: zero live Cloudflare, Doppler, Supabase, or Terraform remote mutations run in this PR; zero `docs/legal/*` files are edited; `PA-42` remains `NOT LIVE` for customer personal data; and both tracking issues `#14038` and `#14053` remain **OPEN** (`Ref #14038`, `Ref #14053` only; zero auto-close keywords). Merging this PR updates IaC, guards, tests, and documentation only; live staging remediation of `DR-5` and `DR-7` requires a separately authorized staging apply and live Gate 3 DR drill re-run (`ADR-166`).

## Stack Skills

- `soleur:typescript-node`
- `soleur:nextjs-react` (`stack=nextjs`; `app_dirs=apps/web-platform` — no Next.js or React files modified in this infra-only fix)

## Research Insights

### Premise Validation (Phase 0.6)

- **GitHub issues verified live (`gh issue view`):**
  - `#14038`: `OPEN` (`feat(arch): ADR-344 Factory Loop Orchestrator — Gate 1 Cloudflare Strangler Spike & Qualification`). Kept **OPEN** (`Ref #14038`).
  - `#14053`: `OPEN` (`Authorize Gate 2 Cloudflare staging spend/deploy and pre-Gate-3 legal verification (Ref #14038)`). Kept **OPEN** (`Ref #14053`).
- **Collision pre-check (`collision-precheck.sh 14038` & `14053`):**
  - `PR #14309`: this branch's own WIP draft PR (`headRefName: "feat-one-shot-14038-workerd-fetch-redirect-error"`, `files: []`). Zero foreign colliding PRs on `#14038` or `#14053`.
  - Foreign background `test-all.sh` PIDs `2563565` (`feat-one-shot-14149-break-glass-git-data-refusal`) and `2821182` (`feat-one-shot-14288-dockerhub-pulls`) running in unrelated sibling worktrees.
- **Cited files & symbols verified at worktree HEAD (`20fac98654` — PR `#14273`):**
  - `apps/factory-orchestrator/infra/worker.tf:10-126`: `cloudflare_workers_script.factory_orchestrator` pins `compatibility_date = "2026-11-01"` with no `compatibility_flags` and `lifecycle { prevent_destroy = true }`.
  - `apps/factory-orchestrator/infra/dispatch-sink.tf:11-46`: `cloudflare_workers_script.factory_dispatch_sink` pins `compatibility_date = "2026-11-01"` with no `compatibility_flags`; `apps/factory-orchestrator/worker/src/dispatch-sink.ts:1-364` makes **zero** outbound `fetch()` calls.
  - `apps/factory-orchestrator/infra/main.test.sh`: runs `81 passed, 0 failed` under `--guard-only` (`M1..M76` + `M23`; note `M23` is separate at line 1703 and `M24_sink_keep_bindings` anchors on `dispatch-sink.tf` `compatibility_date`, NOT `worker.tf`). `SINK_SCRIPT_ATTRS` (lines 271-281) enforces a closed 9-attribute set on `factory_dispatch_sink`, while `factory_orchestrator` currently has no `ORCH_SCRIPT_ATTRS` and no `compatibility_flags` check.
  - `apps/factory-orchestrator/infra/tests/supabase-pin.tftest.hcl`: 24 offline `command = plan` runs (`3` positive + `21` negative `expect_failures`) under `mock_provider` for `cloudflare`, `doppler`, and `random`.
  - `apps/factory-orchestrator/infra/.terraform.lock.hcl`: locks `cloudflare/cloudflare` `5.30.0` (`~> 5.30`), `dopplerhq/doppler` `1.24.0` (`~> 1.21`), `hashicorp/random` `3.9.1` (`~> 3.6`). Local CLI is `Terraform v1.17.3`.
  - `apps/factory-orchestrator/README.md:102-107`: documents `soleur/dev` Supabase credential provenance and `ADR-166` offline boundary, but omits Tier-B `soleur-infra-privileged/prd` (`TF_STATE_AWS_ACCESS_KEY_ID`, `TF_STATE_AWS_SECRET_ACCESS_KEY`, `CF_FACTORY_API_TOKEN`, `DOPPLER_TOKEN_TF`) apply provenance.
  - `apps/factory-orchestrator/worker/scripts/probe-health.ts`: exits `0` locally with `{"status":"ok","surface":"factory-orchestrator-gate2","mode":"staging-qualified"}`.
  - `scripts/lint-encryption-posture.py --repo-sweep`: baseline `28 stores, 32 connections, 0 unledgered, 0 failing checks -> PASS`.
  - `plugins/soleur/test/c4-count-parity.test.sh`: baseline `13 passed, 0 failed`.
- **ADR corpus alignment:**
  - `ADR-344` (`status: adopting`, Gate 3 staging DR qualification), `ADR-241` (`soleur-infra-privileged/prd` Tier-B Terraform apply credentials: `TF_STATE_AWS_ACCESS_KEY_ID`, `TF_STATE_AWS_SECRET_ACCESS_KEY`, `DOPPLER_TOKEN_TF`), `ADR-166` (honesty boundary; `PA-42 NOT LIVE`), `ADR-140` (encryption posture ledger; `redirect: "error"` already declared on `factory-orchestrator Worker -> Supabase PostgREST (factory_* RPCs)`).
- **External research decision (Phase 1.6):** Targeted web verification confirmed Cloudflare `workerd` `fetch_redirect_error` compatibility flag semantics: enabled by default only at `compatibility_date >= "2026-12-22"`, opted in on earlier dates via `compatibility_flags = ["fetch_redirect_error"]`, inverse opt-out is `"no_fetch_redirect_error"`, and Cloudflare Workers rejects future `compatibility_date` values (`Can't set compatibility date in the future`).

### Mechanism Minimality Gate (Phase 0.6b)

**Property List (observable outcomes required):**
1. `cloudflare_workers_script.factory_orchestrator` declares `compatibility_flags = ["fetch_redirect_error"]` on `compatibility_date = "2026-11-01"` so `workerd` supports `fetch(..., { redirect: "error" })` across all five outbound fetch boundaries without weakening redirect refusal.
2. `cloudflare_workers_script.factory_dispatch_sink` remains untouched with zero `compatibility_flags`, preserving its minimal 9-attribute surface.
3. Static closed-set HCL AST guards + negative mutation self-tests in `apps/factory-orchestrator/infra/main.test.sh` fail closed on missing, empty, extra, negated, duplicate, or non-literal `compatibility_flags` on `factory_orchestrator`, on any unauthorized attribute on `factory_orchestrator`, and on any `compatibility_flags` added to `factory_dispatch_sink`.
4. Offline `terraform test` (`apps/factory-orchestrator/infra/tests/supabase-pin.tftest.hcl`) verifies provider-typed `compatibility_flags == toset(["fetch_redirect_error"])` and `compatibility_date == "2026-11-01"` under `cloudflare 5.30.0` `mock_provider` (`command = plan`).
5. `apps/factory-orchestrator/README.md` documents Tier-B `soleur-infra-privileged/prd` (`TF_STATE_AWS_ACCESS_KEY_ID`, `TF_STATE_AWS_SECRET_ACCESS_KEY`, `CF_FACTORY_API_TOKEN`, `DOPPLER_TOKEN_TF`) + read-only `soleur/dev` apply provenance by name only while preserving the `ADR-166` offline honesty boundary.

**Cut List (mechanisms cut before implementation):**
- *Bumping `compatibility_date` to `>= "2026-12-22"`* -> Property 1 -> Cut (CTO T1); rejected by Cloudflare Workers API on `2026-12-17` (future date) and bundles unrelated runtime changes.
- *Weakening Worker `fetch()` `redirect: "error"` to `"manual"` or `"follow"`* -> Property 1 -> Cut (CTO T1); degrades SSRF and `Authorization`/HMAC header protection and contradicts `scripts/encryption-posture-ledger.json`.
- *Adding `compatibility_flags` to `dispatch-sink.tf`* -> Property 2 -> Cut (CTO T2); `dispatch-sink.ts` makes zero outbound `fetch()` calls and is retired at Gate 3.
- *Creating a second `.tftest.hcl` file or editing `scripts/encryption-posture-ledger.json` / `model.c4` / `worker/src/*.ts`* -> Properties 1–5 -> Cut (CTO T3 + empirical check); `tests/supabase-pin.tftest.hcl` already exercises `cloudflare_workers_script.factory_orchestrator` with `mock_provider`, `encryption-posture-ledger.json` already cites `worker.tf` + `redirect: error`, C4 already models `factoryOrchestrator`, and Worker code already pins `redirect: "error"` correctly.

### Precedent-Diff (§4.4)

| Surface | This Plan | Canonical Repo Precedent | Key Delta & Rationale |
|---|---|---|---|
| `worker.tf` `compatibility_flags` | `compatibility_flags = ["fetch_redirect_error"]` on `cloudflare_workers_script.factory_orchestrator` | No existing `apps/*/infra/*.tf` sets `compatibility_flags` (novel in repo TF roots); Cloudflare provider `5.30.0` schema verified live via `terraform providers schema -json` | Schema is `["set", "string"]`, `optional: true, computed: true`; HCL list literal `["fetch_redirect_error"]` coerces cleanly to `set(string)` and parses via `main.test.sh`'s `literal()`. |
| `main.test.sh` closed-set script guard | `ORCH_SCRIPT_ATTRS` (11 attrs) + `ORCH_COMPAT_FLAGS_PINNED = ["fetch_redirect_error"]` + `M77..M84` | `SINK_SCRIPT_ATTRS` (9 attrs) in `apps/factory-orchestrator/infra/main.test.sh:271-281` & `M1..M76` + `M23` | Symmetric closed-set attribute guard across both Workers; exact list equality catches duplicates/extra/negated flags while `literal()` rejects non-literal expressions. |
| `tests/supabase-pin.tftest.hcl` | `compatibility_flags == toset(["fetch_redirect_error"])` & `compatibility_date == "2026-11-01"` in `accept_dev_url_and_sb_secret_key` | Existing `assert {}` blocks in `apps/factory-orchestrator/infra/tests/supabase-pin.tftest.hcl:26-74` | Verified empirically with `Terraform v1.17.3` + `cloudflare 5.30.0` (`25 passed, 0 failed`); avoids asserting `== null` on omitted computed `factory_dispatch_sink.compatibility_flags` under `mock_provider`. |
| `README.md` Tier-B provenance | Document `soleur-infra-privileged/prd` (`TF_STATE_AWS_*`, `CF_FACTORY_API_TOKEN`, `DOPPLER_TOKEN_TF`) + `soleur/dev` by name only | `ADR-241` + `apps/web-platform/scripts/bootstrap-live-verify.sh` + existing `apps/factory-orchestrator/README.md:102-107` | Completes apply provenance alongside existing `soleur/dev` Supabase sourcing while retaining `ADR-166` offline boundary and explicit ban on `soleur/prd`. |

### Verify-the-Negative (§4.45)

All negative security claims verified against worktree HEAD:
- `apps/factory-orchestrator/worker/src/dispatch-sink.ts` makes zero outbound `fetch()` calls (lines 1-364 audited) — **confirms**.
- `apps/factory-orchestrator/infra/dispatch-sink.tf` omits `compatibility_flags` and `SINK_SCRIPT_ATTRS` (`main.test.sh:271-281`) rejects adding it — **confirms**.
- Zero `worker.tf` mutations in `main.test.sh` anchor on `compatibility_date` (`grep -n compatibility_date main.test.sh` shows only `SINK_SCRIPT_ATTRS`, shared check, and `M24_sink_keep_bindings` on `dispatch-sink.tf`) — **confirms**.
- Zero `docs/legal/*`, `apps/web-platform/`, `worker/src/`, or `scripts/encryption-posture-ledger.json` files are modified — **confirms**.
- Zero live cloud, Doppler, Supabase, or Terraform remote mutations run in this PR — **confirms**.
- Zero `hcloud_server` or SSH provisioners exist in `apps/factory-orchestrator/infra/` (`RESOURCE_TYPES` closed set in `main.test.sh:124-139`) — **confirms**.

### Binding Technical & Product Rulings Summary (2026-12-17)

Full decision log persisted in `knowledge-base/project/specs/feat-one-shot-14038-workerd-fetch-redirect-error/decision-challenges.md`:

- **CTO T1:** Add `compatibility_flags = ["fetch_redirect_error"]` to `cloudflare_workers_script.factory_orchestrator` in `apps/factory-orchestrator/infra/worker.tf` while keeping `compatibility_date = "2026-11-01"` (rejects bumping `compatibility_date >= "2026-12-22"` and weakening `redirect: "error"`).
- **CTO T2:** Leave `apps/factory-orchestrator/infra/dispatch-sink.tf` untouched with no `compatibility_flags` and preserve `SINK_SCRIPT_ATTRS`, pinning that omission with a negative mutation test.
- **CTO T3:** Add `ORCH_SCRIPT_ATTRS` + exact literal `ORCH_COMPAT_FLAGS_PINNED = ["fetch_redirect_error"]` + mutations `M77..M84` in `main.test.sh`, pin `compatibility_flags == toset(["fetch_redirect_error"])` and `compatibility_date == "2026-11-01"` in `tests/supabase-pin.tftest.hcl`, and document `soleur-infra-privileged/prd` + `soleur/dev` apply provenance in `apps/factory-orchestrator/README.md`.
- **CPO Plan-Time Sign-Off:** `APPROVED WITH CONDITIONS` (`brand_survival_threshold: single-user incident`, `requires_cpo_signoff: true`, `Product/UX Gate` tier `NONE`; conditions C1–C4 folded inline below).

## Hypotheses

Triggered by `503` (`erase_status_503`) in the feature description per `plan/SKILL.md` §1.4 / `deepen-plan/SKILL.md` §4.5 (`hr-ssh-diagnosis-verify-firewall`). Verified in strict L3->L7 order:

1. **L3 — Firewall allow-list:** Opt-out with artifact — zero Hetzner/SSH firewall boundaries sit on the staging Worker -> Supabase PostgREST path (`apps/factory-orchestrator/infra/main.test.sh:124-139` `RESOURCE_TYPES` contains zero `hcloud_server` or SSH provisioners; Cloudflare edge outbound HTTPS reaches public `mlwiodleouzwniehynfz.supabase.co` directly, and `DR-7` bad-HMAC `401` + `/health` `200` confirmed inbound reachability to the staging Worker).
2. **L3 — DNS / routing:** Opt-out with artifact — staging Worker (`soleur-factory-orchestrator-staging.soleur.workers.dev`) received both `DR-5` and `DR-7` requests and returned application-formatted HTTP responses (`503` on erase, `401` on bad HMAC, `500` on erased callback), proving DNS and routing to Cloudflare edge were healthy.
3. **L7 — TLS / proxy layer:** Opt-out with artifact — TLS handshake to the staging Worker succeeded on every `live-staging-dr-drill.ts` probe (`DR-7` returned `401` on bad HMAC before failing on `getRun`), and the Worker threw `TypeError` inside `workerd` prior to outbound TLS negotiation with Supabase PostgREST.
4. **L7 — Application / `workerd` runtime layer (ROOT CAUSE — verified against source & runtime spec):** `apps/factory-orchestrator/infra/worker.tf:18` sets `compatibility_date = "2026-11-01"` without `compatibility_flags`. On `workerd` dates before `2026-12-22`, calling `fetch(endpoint, { method: "POST", redirect: "error", ... })` in `apps/factory-orchestrator/worker/src/supabase-run-repo.ts:337-339` throws `TypeError`:
   - In `DR-5` (`POST /v1/privacy/tenants/:tenantId/erase`), `index.ts:351-361` catches the `canEraseTenant()` exception and returns HTTP `503 { reason: "art17_purge_incomplete" }` -> `live-staging-dr-drill.ts:381` reports `erase_status_503`.
   - In `DR-7` (`POST /v1/callbacks/stage`), `index.ts:787` awaits `env.runRepo.getRun(cleanPayload.runId)` without a surrounding try/catch, letting the `TypeError`-wrapped transport error bubble to HTTP `500` -> `live-staging-dr-drill.ts:470` reports `bad_hmac_401_erased_cb_500` (`erased_cb_500`).

## Open Code-Review Overlap

None — verified via two-stage `gh issue list --label code-review --state open --json number,title,body --limit 200` + standalone `jq` across all four planned file paths (`apps/factory-orchestrator/infra/worker.tf`, `apps/factory-orchestrator/infra/main.test.sh`, `apps/factory-orchestrator/infra/tests/supabase-pin.tftest.hcl`, `apps/factory-orchestrator/README.md`) on 2026-12-17 (zero matches).

## Problem Statement

Live ADR-344 Gate 3 staging DR qualification failed on two checks (`DR-5`: `erase_status_503`, `DR-7`: `erased_cb_500`) because `cloudflare_workers_script.factory_orchestrator` runs on `compatibility_date = "2026-11-01"` without the `fetch_redirect_error` compatibility flag. All five outbound `fetch()` call sites in `apps/factory-orchestrator/worker/src/` (`supabase-run-repo.ts:337-339`, `cf-runtime.ts:202`, `workflow.ts:413-415`, `runner-tunnel-bridge.ts:253-255`, `github-merge-queue-client.ts:175-177`) intentionally pin `redirect: "error"` to prevent SSRF and credential-forwarding leaks. On `workerd` compatibility dates before `2026-12-22`, `redirect: "error"` throws `TypeError` unless `"fetch_redirect_error"` is explicitly listed in `compatibility_flags`.

Additionally:
1. `apps/factory-orchestrator/infra/main.test.sh` neither pins `compatibility_flags` on `factory_orchestrator` nor enforces a closed attribute allowlist on `factory_orchestrator` (unlike `SINK_SCRIPT_ATTRS` on `factory_dispatch_sink`).
2. `apps/factory-orchestrator/infra/tests/supabase-pin.tftest.hcl` does not yet assert `compatibility_flags` or `compatibility_date` against the Cloudflare `5.30.0` provider schema.
3. `apps/factory-orchestrator/README.md` documents `soleur/dev` Supabase input provenance but does not yet document the Tier-B `soleur-infra-privileged/prd` credentials (`TF_STATE_AWS_ACCESS_KEY_ID`, `TF_STATE_AWS_SECRET_ACCESS_KEY`, `CF_FACTORY_API_TOKEN`, `DOPPLER_TOKEN_TF`) paired with `soleur/dev` for staging Terraform applies.

## Proposed Solution & Technical Approach

### Files to Edit

1. `apps/factory-orchestrator/infra/worker.tf`
2. `apps/factory-orchestrator/infra/main.test.sh`
3. `apps/factory-orchestrator/infra/tests/supabase-pin.tftest.hcl`
4. `apps/factory-orchestrator/README.md`

### Files to Create

None (zero new code/infra files; planning artifacts live under `knowledge-base/project/{plans,specs}/`).

### Implementation Phases

#### Phase 1 — Terraform HCL (`apps/factory-orchestrator/infra/worker.tf`)

Add `compatibility_flags = ["fetch_redirect_error"]` immediately after `compatibility_date` inside `resource "cloudflare_workers_script" "factory_orchestrator"`, formatted per `terraform fmt`:

```hcl
  compatibility_date  = "2026-11-01"
  compatibility_flags = ["fetch_redirect_error"]
```

- Leave `apps/factory-orchestrator/infra/dispatch-sink.tf` completely untouched (CTO T2: zero outbound `fetch()` calls).
- Add a concise inline comment above `compatibility_flags` citing why `"fetch_redirect_error"` is pinned (enables `fetch(..., { redirect: "error" })` on `workerd` prior to `2026-12-22` without bumping `compatibility_date`, fixing Gate 3 DR-5/DR-7 `TypeError`).

#### Research Insights — Phase 1
- **Provider schema verified empirically (`cloudflare/cloudflare` `5.30.0`):** `compatibility_flags` is `type = ["set", "string"]`, `optional = true`, `computed = true`. Passing an HCL list literal `["fetch_redirect_error"]` coerces cleanly to `set(string)` and remains parseable by `main.test.sh`'s `literal()`.
- **`terraform fmt` alignment:** Adding `compatibility_flags` right after `compatibility_date` aligns both `=` signs (`compatibility_date  = "2026-11-01"`). Verified zero existing mutations in `main.test.sh` anchor on `compatibility_date` in `worker.tf`.

#### Phase 2 — Closed-Set HCL AST Guard & Negative Mutation Self-Tests (`apps/factory-orchestrator/infra/main.test.sh`)

1. Define two closed-set constants next to `SINK_SCRIPT_ATTRS` (`main.test.sh:271-281`):
   ```python
   ORCH_SCRIPT_ATTRS = SINK_SCRIPT_ATTRS | {"compatibility_flags", "migrations"}
   ORCH_COMPAT_FLAGS_PINNED = ["fetch_redirect_error"]
   ```
2. Inside `elif rtype == "cloudflare_workers_script":` -> `if name == "factory_orchestrator":` (after the shared `for forbidden_attr in ("logpush", "tail_consumers", "keep_bindings"):` guard so existing diagnostic messages stay intact):
   - Enforce closed attribute allowlist:
     ```python
     extra_attrs = sorted(set(at.keys()) - ORCH_SCRIPT_ATTRS)
     if extra_attrs:
         out.append(f"{where}: disallowed attribute(s) {extra_attrs}")
     ```
   - Enforce exact literal `compatibility_flags` equality (fail closed on absent, empty, duplicate, extra, negated, wrong-type, or non-literal expression):
     ```python
     try:
         cflags = literal(at.get("compatibility_flags", []))
     except NonLiteral:
         cflags = None
     if cflags != ORCH_COMPAT_FLAGS_PINNED:
         out.append(f"{where}: compatibility_flags must be literal {ORCH_COMPAT_FLAGS_PINNED!r}")
     ```
3. Append negative mutation self-tests `M77`..`M84` to `MUTATIONS` (preserving `M1`..`M76` and `M23` untouched):
   - `M77_worker_compat_flags_missing` (`worker.tf`): delete `  compatibility_flags = ["fetch_redirect_error"]\n` -> expects `compatibility_flags must be literal ['fetch_redirect_error']`.
   - `M78_worker_compat_flags_empty` (`worker.tf`): replace `["fetch_redirect_error"]` with `[]` -> expects `compatibility_flags must be literal ['fetch_redirect_error']`.
   - `M79_worker_compat_flags_extra_nodejs_compat` (`worker.tf`): replace `["fetch_redirect_error"]` with `["fetch_redirect_error", "nodejs_compat"]` -> expects `compatibility_flags must be literal ['fetch_redirect_error']`.
   - `M80_worker_compat_flags_negated` (`worker.tf`): replace `["fetch_redirect_error"]` with `["no_fetch_redirect_error"]` -> expects `compatibility_flags must be literal ['fetch_redirect_error']`.
   - `M81_worker_compat_flags_duplicate` (`worker.tf`): replace `["fetch_redirect_error"]` with `["fetch_redirect_error", "fetch_redirect_error"]` -> expects `compatibility_flags must be literal ['fetch_redirect_error']`.
   - `M82_worker_compat_flags_non_literal` (`worker.tf`): replace `["fetch_redirect_error"]` with `toset(["fetch_redirect_error"])` -> expects `compatibility_flags must be literal ['fetch_redirect_error']`.
   - `M83_sink_compat_flags_disallowed` (`dispatch-sink.tf`): add `  compatibility_flags = ["fetch_redirect_error"]` below `  compatibility_date = "2026-11-01"` -> expects `disallowed attribute(s) ['compatibility_flags']`.
   - `M84_worker_unauthorized_attr` (`worker.tf`): add `  dispatch_namespace  = "rogue"` below `  compatibility_flags = ["fetch_redirect_error"]` -> expects `disallowed attribute(s) ['dispatch_namespace']`.

#### Research Insights — Phase 2
- **No `set` coercion on `cflags`:** Comparing Python lists (`cflags != ORCH_COMPAT_FLAGS_PINNED`) catches duplicates (`["fetch_redirect_error", "fetch_redirect_error"]`), extra flags (`nodejs_compat`), negated flags (`no_fetch_redirect_error`), and wrong types (`"fetch_redirect_error"`, `null`, `{}`).
- **Anchor uniqueness:** `main.test.sh:1691` enforces `cnt == 1` for every mutation anchor (`old`). In `worker.tf`, `'  compatibility_flags = ["fetch_redirect_error"]'` appears exactly once; in `dispatch-sink.tf`, `'  compatibility_date = "2026-11-01"'` appears exactly once (already proven by `M24_sink_keep_bindings`).
- **`guard-vacuity-floor.test.sh` compliance:** Do NOT add any unpromoted bash `-lt`/`-le`/`-ge` counter floor over `$pass`/`$fail`.

#### Phase 3 — Offline Mock-Provider Terraform Test (`apps/factory-orchestrator/infra/tests/supabase-pin.tftest.hcl`)

Add two plan-level assertions inside `run "accept_dev_url_and_sb_secret_key"` (`command = plan`) in `apps/factory-orchestrator/infra/tests/supabase-pin.tftest.hcl`:

```hcl
  assert {
    condition     = cloudflare_workers_script.factory_orchestrator.compatibility_flags == toset(["fetch_redirect_error"])
    error_message = "factory_orchestrator must pin compatibility_flags = [\"fetch_redirect_error\"] so workerd allows outbound fetch({ redirect: \"error\" })."
  }

  assert {
    condition     = cloudflare_workers_script.factory_orchestrator.compatibility_date == "2026-11-01"
    error_message = "factory_orchestrator must keep compatibility_date pinned to 2026-11-01 alongside explicit compatibility_flags."
  }
```

#### Research Insights — Phase 3
- **Empirically verified:** Running `terraform test` against a temporary copy of `apps/factory-orchestrator/infra/` with `Terraform v1.17.3` and `cloudflare 5.30.0` passed with `Success! 25 passed, 0 failed.` (with the two assertions evaluated cleanly under `command = plan`).
- **Avoid asserting on omitted computed attributes under `mock_provider`:** `factory_dispatch_sink.compatibility_flags` is omitted and `computed = true`, so its absence is statically enforced by `SINK_SCRIPT_ATTRS` + `M83_sink_compat_flags_disallowed` in `main.test.sh` rather than asserting `== null` against a mock-computed set.

#### Phase 4 — Staging Apply Provenance & Honesty Documentation (`apps/factory-orchestrator/README.md`)

1. Update the `worker.tf` bullet under `## Gate 2 Staging Terraform v5 (cloudflare ~> 5.30) Root` to note `compatibility_date = "2026-11-01"` + `compatibility_flags = ["fetch_redirect_error"]` (required by `workerd` prior to `2026-12-22` so outbound `fetch({ redirect: "error" })` succeeds across Supabase PostgREST, tunnel dispatch, and GitHub App API calls).
2. Update the `tests/supabase-pin.tftest.hcl` bullet to reflect pinning `compatibility_flags` and `compatibility_date` alongside the dev Supabase bindings.
3. Expand `### Dev Supabase Credential Provenance & State Disclosure (Staging Only)` (or add a sibling subsection `### Staging Terraform Apply Credential Provenance`) to document by **config and variable name only** (zero secret values):
   - **Tier-B `soleur-infra-privileged/prd` apply credentials (`ADR-241`):**
     - `TF_STATE_AWS_ACCESS_KEY_ID` and `TF_STATE_AWS_SECRET_ACCESS_KEY` — R2 Terraform state backend read/write credentials mapped to `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` for `soleur-terraform-state/factory-orchestrator/terraform.tfstate`.
     - `CF_FACTORY_API_TOKEN` — scoped main-`Soleur` Cloudflare API token mapped to `TF_VAR_cf_factory_api_token` (`cf_factory_api_token`).
     - `DOPPLER_TOKEN_TF` — Doppler Terraform token mapped to `TF_VAR_doppler_token_tf` (`doppler_token_tf`) managing `soleur/dev_factory_staging`.
   - **Read-only `soleur/dev` Supabase inputs (never `soleur/prd`):**
     - `NEXT_PUBLIC_SUPABASE_URL` -> `TF_VAR_factory_supabase_url` (pinned strictly to `https://mlwiodleouzwniehynfz.supabase.co`).
     - `SUPABASE_SERVICE_ROLE_KEY` -> `TF_VAR_factory_supabase_service_role_key`.
   - **Explicit warning (`#2887` prevention):** Never source apply or Supabase inputs from `soleur/prd`.
   - **ADR-166 offline boundary (CPO C2):** Explicitly state that merging the `fetch_redirect_error` HCL/test/README PR updates the offline Terraform definition only and does **not** remediate live staging `DR-5` (`erase_status_503`) or `DR-7` (`erased_cb_500`) until a separately authorized staging apply (`hr-menu-option-ack-not-prod-write-auth`) and live `live-staging-dr-drill.ts --live` verification run; `PA-42` remains `NOT LIVE` for customer data, `L1a` counsel clearance remains open under `#14053`, and `docs/legal/*` remains untouched.

## Infrastructure (IaC)

### Terraform changes
- **Root:** `apps/factory-orchestrator/infra/` (`worker.tf`, `main.test.sh`, `tests/supabase-pin.tftest.hcl`).
- **Providers & pins (unchanged in `.terraform.lock.hcl`):** `cloudflare/cloudflare` `5.30.0` (`~> 5.30`), `dopplerhq/doppler` `1.24.0` (`~> 1.21`), `hashicorp/random` `3.9.1` (`~> 3.6`), Terraform `>= 1.7`.
- **Sensitive variables (unchanged; zero new variables added):** `cf_factory_api_token` (`TF_VAR_cf_factory_api_token` from `soleur-infra-privileged/prd`), `doppler_token_tf` (`TF_VAR_doppler_token_tf` from `soleur-infra-privileged/prd`), `factory_supabase_service_role_key` (`TF_VAR_factory_supabase_service_role_key` from `soleur/dev`).

### Apply path
- **In this PR:** Offline-only (`terraform fmt -check`, `terraform validate`, `terraform test`, `bash apps/factory-orchestrator/infra/main.test.sh`). Zero live cloud, Doppler, or Terraform remote mutations run in this PR.
- **Future separately authorized staging reconciliation (`decision-challenges.md` T4):** In-place atomic Cloudflare Workers script version update on `cloudflare_workers_script.factory_orchestrator` (zero downtime, zero host replacement, zero `prevent_destroy` conflict).

### Host fan-out
None — `apps/factory-orchestrator/infra/` contains zero Hetzner hosts (`hcloud_server`) and zero `terraform_data` SSH provisioners.

### Distinctness / drift safeguards
- Staging-only `Soleur` account (`66d4f93f7397f196544e9fe84c3557c2`) and `soleur-dev` Supabase project (`mlwiodleouzwniehynfz`) remain hard-pinned; `Soleur Keyward`, legacy retiring account, and production Supabase refs remain forbidden by `FORBIDDEN_PROD_STRINGS` and `validation {}` blocks.
- Zero `lifecycle.ignore_changes` on `compatibility_flags` so any out-of-band Cloudflare flag drift surfaces on plan.
- State stays in R2 `soleur-terraform-state/factory-orchestrator/terraform.tfstate` (AES-256-GCM at rest, TLS in transit).

### Vendor-tier reality check
Cloudflare Workers Paid and R2 Paid are already active on the main `Soleur` account (`$0` incremental spend); `fetch_redirect_error` is a standard `workerd` runtime compatibility flag with zero tier surcharge.

## Architecture Decision (ADR/C4)

- **ADR:** No new ADR or ADR-344 amendment required — this is a targeted runtime-flag bug fix on the already-architected `ADR-344` staging Terraform root that preserves `ADR-344`'s `redirect: "error"` security invariant rather than introducing or reversing an architectural decision.
- **C4 views:** Checked `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}` (`factoryOrchestrator`, `factoryArtifactStore`, and `factoryStateStore` already modeled; zero new external human actors, external systems, containers, or actor-to-surface access edges) and confirmed `bash plugins/soleur/test/c4-count-parity.test.sh` passes (`13 passed, 0 failed`). No C4 edit required.

## User-Brand Impact

- **If this lands broken, the user experiences:**
  - *Erasing tenant / founder (GDPR Art. 17):* `POST /v1/privacy/tenants/:tenantId/erase` fails closed with HTTP `503 art17_purge_incomplete` because `workerd` throws `TypeError` on `SupabasePostgrestRunStateRepository.rpc()` (`fetch({ redirect: "error" })`), leaving R2 prefixes (`v1/forensic-transcripts/<tenantId>/*`, `v1/structured-evidence/<tenantId>/*`, `v1/stage-manifests/<tenantId>/*`, `v1/erased-tenants/<tenantId>.tombstone`) and Supabase tenant erasure/run-state rows stalled in incomplete deletion once Gate 3 activates.
  - *Erased tenant subject to late callbacks:* `POST /v1/callbacks/stage` returns HTTP `500` instead of the contracted `410 tenant_erased` when `env.runRepo.getRun()` throws `TypeError`, breaking deterministic erased-tenant refusal.
  - *Mitigation:* Pinning `compatibility_flags = ["fetch_redirect_error"]` in `worker.tf`, guarded by `main.test.sh` (`M77..M84`) and `tests/supabase-pin.tftest.hcl` (`toset(["fetch_redirect_error"])`), ensures the flag cannot drift silently before or after staging reconciliation.
- **If this leaks, the user's data / workflow is exposed via:**
  - *Redirect-based credential forwarding:* Relaxing `redirect: "error"` (rejected alternative CTO T1 Option C) would allow a redirect response on Supabase PostgREST, runner tunnel, or GitHub API endpoints to forward `FACTORY_SUPABASE_SERVICE_ROLE_KEY`, `Cf-Access-Client-*`, or HMAC headers to an unintended destination.
  - *Cross-environment credential mis-sourcing (`#2887` class):* Sourcing staging apply credentials from `soleur/prd` instead of Tier-B `soleur-infra-privileged/prd` + read-only `soleur/dev` could target production Soleur customer resources or expose production Supabase/Cloudflare credentials in staging R2 state; mitigated by explicit config/variable-name-only provenance + anti-`soleur/prd` warning in `README.md` and strict `soleur-dev` URL pin in `variables.tf`.
  - *Scope-out justification (`dispatch-sink.tf`):* `apps/factory-orchestrator/infra/dispatch-sink.tf` remains without `compatibility_flags` because `worker/src/dispatch-sink.ts` makes zero outbound `fetch()` calls (pure inbound verifier), so omitting `fetch_redirect_error` cannot cause a silent failure or credential leak on the dispatch sink.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Touches `apps/factory-orchestrator/infra/` sensitive IaC governing GDPR Art. 17 erasure, `FACTORY_SUPABASE_SERVICE_ROLE_KEY` redirect-refusal enforcement, and Tier-B apply credential provenance — a single tenant's erasure failure or credential leak is a brand-survival incident even though `PA-42` currently remains `NOT LIVE` (synthetic staging only).
- **Review-time gate:** `soleur:engineering:review:user-impact-reviewer` is mandatory at review time (`plan-signoff-lifecycle.md`; CPO condition C4).

## Observability

```yaml
liveness_signal:
  what: "Factory Orchestrator Worker /health endpoint returning status=ok and mode=staging-qualified (plus offline probe-health.ts Check 10 mirror and live-staging-dr-drill.ts DR-5/DR-7 assertions when authorized)"
  cadence: "on-demand per PR verification (offline) and per authorized live staging DR drill run"
  alert_target: "CI infra-validation workflow check + allowlisted Sentry-compatible telemetry sink in worker/src/telemetry.ts"
  configured_in: "apps/factory-orchestrator/infra/worker.tf (observability.logs.enabled = true, invocation_logs = false) and apps/factory-orchestrator/worker/scripts/probe-health.ts"

error_reporting:
  destination: "Cloudflare Workers Logs (structured allowlisted telemetry via worker/src/telemetry.ts createDefaultSentrySink, invocation_logs = false)"
  fail_loud: "supabase_rpc_error (reason=supabase_rpc_transport_error, errName=TypeError) + art17_purge_incomplete HTTP 503 on /v1/privacy/tenants/:tenantId/erase; HTTP 500 on /v1/callbacks/stage; non-zero exit + FAIL lines from main.test.sh / terraform test on any compatibility_flags drift"

failure_modes:
  - mode: "compatibility_flags missing, empty, negated (no_fetch_redirect_error), duplicated, or non-literal on factory_orchestrator"
    detection: "apps/factory-orchestrator/infra/main.test.sh closed-set HCL AST guard + M77..M82 and tests/supabase-pin.tftest.hcl toset([\"fetch_redirect_error\"]) assertion in .github/workflows/infra-validation.yml"
    alert_route: "PR CI failure on infra-validation check before merge"
  - mode: "Unauthorized compatibility_flags added to factory_dispatch_sink or unauthorized attribute added to factory_orchestrator"
    detection: "SINK_SCRIPT_ATTRS (M83) and ORCH_SCRIPT_ATTRS (M84) in apps/factory-orchestrator/infra/main.test.sh"
    alert_route: "PR CI failure on infra-validation check before merge"
  - mode: "Live staging Worker still running pre-fix bundle/flags before authorized apply"
    detection: "live-staging-dr-drill.ts --live DR-5 (erase_status_503) and DR-7 (erased_cb_500) + structured supabase_rpc_transport_error logs"
    alert_route: "DR drill non-zero exit verdict blocking ADR-344 Gate 3 promotion on #14038"

logs:
  where: "Cloudflare Workers Logs for soleur-factory-orchestrator-staging (observability.enabled = true, logs.enabled = true, invocation_logs = false)"
  retention: "Cloudflare Workers Logs account retention window (structured allowlisted metadata only; request bodies and secrets never logged)"

discoverability_test:
  command: node apps/factory-orchestrator/worker/scripts/probe-health.ts
  expected_output: "staging-qualified"
```

## Encryption Posture

```yaml
at_rest:
  - store: "r2.terraform_state_backend"
    mechanism: "provider-managed:Cloudflare-R2-SOC2-Type-II"
    evidence: "apps/factory-orchestrator/infra/main.tf backend s3 (soleur-terraform-state/factory-orchestrator/terraform.tfstate); ledgered in scripts/encryption-posture-ledger.json (retrieved_on 2026-12-13, https://www.cloudflare.com/trust-hub/compliance-resources/soc-2/)"
    defends_against: "physical-media compromise of Cloudflare R2 disks holding Terraform state (AES-256-GCM)"
    does_not_defend: "a leaked TF_STATE_AWS_ACCESS_KEY_ID/TF_STATE_AWS_SECRET_ACCESS_KEY pair or an authorized Terraform state reader"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:provider-managed at-rest encryption; SOC 2 Type II report is NDA-gated"
  - store: "cloudflare_r2_bucket.factory_artifact_store_eu"
    mechanism: "provider-managed:Cloudflare-R2-SOC2-Type-II"
    evidence: "apps/factory-orchestrator/infra/storage.tf resource cloudflare_r2_bucket.factory_artifact_store_eu (jurisdiction = eu, location = weur); ledgered in scripts/encryption-posture-ledger.json"
    defends_against: "physical-media compromise in Cloudflare EU R2 infrastructure (AES-256-GCM)"
    does_not_defend: "a leaked R2/Workers API token, an application-layer read via the bound Worker, or Cloudflare US corporate importer Chapter V posture (tracked #14053)"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:provider-managed at-rest encryption; SOC 2 Type II report is NDA-gated"
  - store: "factory_orchestrator.durable_objects"
    mechanism: "provider-managed:Cloudflare-Durable-Objects-LUKS-AES-256"
    evidence: "apps/factory-orchestrator/infra/worker.tf new_sqlite_classes (MainGuardDOEntrypoint, CallbackInboxDOEntrypoint) pinned to EU jurisdiction; ledgered in scripts/encryption-posture-ledger.json"
    defends_against: "physical-media compromise of retired or seized Cloudflare disks holding Durable Object SQLite storage"
    does_not_defend: "a compromised Worker deployment, a leaked Cloudflare API token with Workers Scripts Write, or Cloudflare as runtime operator"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:provider-managed LUKS encryption at Cloudflare edge"
in_transit:
  - connection: "factory-orchestrator Worker -> Supabase PostgREST (factory_* RPCs)"
    enforced_at: "apps/factory-orchestrator/worker/src/supabase-run-repo.ts (SupabasePostgrestRunStateRepository); apps/factory-orchestrator/infra/worker.tf (compatibility_flags = [\"fetch_redirect_error\"])"
    tls: "HTTPS / TLS 1.2+ to Supabase PostgREST edge with Bearer service_role auth and workerd-enforced redirect: error"
    cert_verification: "on"
    does_not_defend: "a leaked FACTORY_SUPABASE_SERVICE_ROLE_KEY, Supabase edge TLS termination, or classical TLS KEX while Supabase edge lacks ML-KEM (already ledgered as vendor-blocked in scripts/encryption-posture-ledger.json)"
    disclosed_as: "not-publicly-claimed"
```

Note: Zero new persistent stores or network connections are introduced by this PR; all stores and connections above are already ledgered and verified passing under `python3 scripts/lint-encryption-posture.py --repo-sweep`.

## Guard Contract

### Guard 1 — Factory Orchestrator Closed-Set `compatibility_flags` & Attribute Guard (`apps/factory-orchestrator/infra/main.test.sh`)

**Property.** `cloudflare_workers_script.factory_orchestrator` declares exact literal `compatibility_flags = ["fetch_redirect_error"]` and only attributes in the closed 11-attribute `ORCH_SCRIPT_ATTRS` allowlist, while `cloudflare_workers_script.factory_dispatch_sink` remains confined to the closed 9-attribute `SINK_SCRIPT_ATTRS` allowlist without `compatibility_flags`.

**Assembly.** Every `.tf` file under `apps/factory-orchestrator/infra/` flows through `scan_files()` in `apps/factory-orchestrator/infra/main.test.sh` (dispatched by `.github/workflows/infra-validation.yml` and local `bash apps/factory-orchestrator/infra/main.test.sh`), which lexes and parses all top-level blocks into AST items, routes every `resource "cloudflare_workers_script"` block through the closed script-name switch (`factory_orchestrator` vs `factory_dispatch_sink`), validates `compatibility_flags` via `literal()` against `ORCH_COMPAT_FLAGS_PINNED`, checks `set(at.keys()) - ORCH_SCRIPT_ATTRS` / `set(at.keys()) - SINK_SCRIPT_ATTRS`, and rejects non-`.tf` escape formats (`.tf.json`, `.tofu`, `.tfvars`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `M77_worker_compat_flags_missing` — delete `compatibility_flags = ["fetch_redirect_error"]` from `worker.tf` | RED (`compatibility_flags must be literal ['fetch_redirect_error']`) |
| 2 | `M78_worker_compat_flags_empty` — replace `["fetch_redirect_error"]` with `[]` in `worker.tf` | RED (`compatibility_flags must be literal ['fetch_redirect_error']`) |
| 3 | `M79_worker_compat_flags_extra_nodejs_compat` — add a SECOND flag after the compliant first (`["fetch_redirect_error", "nodejs_compat"]`) in `worker.tf` | RED (`compatibility_flags must be literal ['fetch_redirect_error']`) |
| 4 | `M80_worker_compat_flags_negated` — replace with inverse flag `["no_fetch_redirect_error"]` in `worker.tf` | RED (`compatibility_flags must be literal ['fetch_redirect_error']`) |
| 5 | `M81_worker_compat_flags_duplicate` — duplicate the compliant flag `["fetch_redirect_error", "fetch_redirect_error"]` in `worker.tf` | RED (`compatibility_flags must be literal ['fetch_redirect_error']`) |
| 6 | `M82_worker_compat_flags_non_literal` — wrap in HCL expression `toset(["fetch_redirect_error"])` in `worker.tf` | RED (`compatibility_flags must be literal ['fetch_redirect_error']`) |
| 7 | `M83_sink_compat_flags_disallowed` — add `compatibility_flags = ["fetch_redirect_error"]` to `dispatch-sink.tf` | RED (`disallowed attribute(s) ['compatibility_flags']`) |
| 8 | `M84_worker_unauthorized_attr` — add an unallowlisted attribute (`dispatch_namespace = "rogue"`) to `worker.tf` | RED (`disallowed attribute(s) ['dispatch_namespace']`) |
| 9 | Own-dispatch vacuity check (`M23_empty_dir_floor`) — call `scan_files({})` with 0 `.tf` files | RED (`floor: scanned 0 .tf files`) |
| 10 | Harness row — alter a mutation's `old` anchor in `main.test.sh` so `txt.count(old) != 1` | RED (`anchor count=0 ... (must be 1)`) |
| 11 | Must-PASS non-canonical input — format `compatibility_flags` across multiple lines with a trailing comma (`[\n  "fetch_redirect_error",\n]`) in `worker.tf` | PASS (`literal()` strips `NL` and accepts trailing comma per HCL spec) |

**Anchor.** `main.test.sh` is paired with Guard 2 (`tests/supabase-pin.tftest.hcl`) evaluated independently by `terraform test` against the pinned `cloudflare/cloudflare` `5.30.0` provider binary in `.terraform.lock.hcl` and enforced by `.github/workflows/infra-validation.yml`.

### Guard 2 — Offline Terraform Provider Schema & Plan Assertion Guard (`apps/factory-orchestrator/infra/tests/supabase-pin.tftest.hcl`)

**Property.** Under the locked `cloudflare/cloudflare` `5.30.0` provider schema (`command = plan`), `cloudflare_workers_script.factory_orchestrator` plans with `compatibility_flags == toset(["fetch_redirect_error"])` and `compatibility_date == "2026-11-01"`.

**Assembly.** `.github/workflows/infra-validation.yml` and `apps/factory-orchestrator/infra/main.test.sh` (full mode, scrubbed `TF_VAR_*` / `TF_CLI_ARGS*` environment) execute `terraform test -no-color` across all `tests/*.tftest.hcl` files under `apps/factory-orchestrator/infra/` and require stdout to match `^Success![[:space:]]+[1-9][0-9]*[[:space:]]+passed,[[:space:]]+0[[:space:]]+failed\.$`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove `compatibility_flags` from `worker.tf` and run `terraform test -no-color` | RED (`accept_dev_url_and_sb_secret_key` fails `compatibility_flags == toset(["fetch_redirect_error"])`) |
| 2 | Add a second flag (`["fetch_redirect_error", "nodejs_compat"]`) in `worker.tf` and run `terraform test -no-color` | RED (`toset` equality fails on extra element) |
| 3 | Bump `compatibility_date` to `"2026-12-01"` in `worker.tf` and run `terraform test -no-color` | RED (`compatibility_date == "2026-11-01"` assertion fails) |
| 4 | Own-dispatch vacuity check — run `terraform test` with zero test files (`0 passed, 0 failed`) | RED (`main.test.sh` regex `^Success! [1-9][0-9]* passed, 0 failed\.$` rejects `0 passed`) |
| 5 | Must-PASS non-canonical input — run `accept_dev_url_and_jwt_shape_key` / `accept_dev_url_and_32_char_boundary_key` with distinct valid dev key shapes while `compatibility_flags` stays pinned | PASS (all positive runs pass `command = plan`) |

**Anchor.** Provider schema typing (`set(string)`) is externally anchored by `registry.terraform.io/cloudflare/cloudflare` `5.30.0` hashes in `apps/factory-orchestrator/infra/.terraform.lock.hcl` and Terraform's own HCL evaluator (`terraform test`).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Fix ADR-344 Gate 3 live staging workerd TypeError on outbound fetch({ redirect: \"error\" }) (DR-5 erase_status_503 & DR-7 erased_cb_500) by adding compatibility_flags = [\"fetch_redirect_error\"] to cloudflare_workers_script.factory_orchestrator in apps/factory-orchestrator/infra/worker.tf" | Phase 1 / `apps/factory-orchestrator/infra/worker.tf` | mapped |
| 2 | "pinning it in apps/factory-orchestrator/infra/main.test.sh (closed-set HCL AST guard + negative mutation tests)" | Phase 2 / Guard 1 / `apps/factory-orchestrator/infra/main.test.sh` | mapped |
| 3 | "and apps/factory-orchestrator/infra/tests/supabase-pin.tftest.hcl" | Phase 3 / Guard 2 / `apps/factory-orchestrator/infra/tests/supabase-pin.tftest.hcl` | mapped |
| 4 | "documenting soleur-infra-privileged/prd (TF_STATE_AWS_*, CF_FACTORY_API_TOKEN, DOPPLER_TOKEN_TF) + soleur/dev apply provenance in apps/factory-orchestrator/README.md" | Phase 4 / `apps/factory-orchestrator/README.md` | mapped |
| 5 | "Ref #14038, Ref #14053 (keep both OPEN; zero auto-close keywords; zero docs/legal/* edits; zero live cloud/Doppler/Terraform applies in this PR)" | Overview / Frontmatter `closes: []` / Acceptance Criteria AC6–AC7 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/factory-orchestrator/infra/worker.tf` (`compatibility_flags = ["fetch_redirect_error"]`) | Ask 1: "adding compatibility_flags = [\"fetch_redirect_error\"] to cloudflare_workers_script.factory_orchestrator in apps/factory-orchestrator/infra/worker.tf" | asked |
| `apps/factory-orchestrator/infra/main.test.sh` (`ORCH_COMPAT_FLAGS_PINNED` + `M77..M83`) | Ask 2: "pinning it in apps/factory-orchestrator/infra/main.test.sh (closed-set HCL AST guard + negative mutation tests)" | asked |
| `apps/factory-orchestrator/infra/main.test.sh` (`ORCH_SCRIPT_ATTRS` + `M84_worker_unauthorized_attr`) | — | inferred — justification: CTO T3 binding ruling closes `factory_orchestrator` attribute-drift symmetry with `SINK_SCRIPT_ATTRS` so unreviewed attributes cannot be added alongside `compatibility_flags`. |
| `apps/factory-orchestrator/infra/tests/supabase-pin.tftest.hcl` (`compatibility_flags` + `compatibility_date` asserts) | Ask 3: "and apps/factory-orchestrator/infra/tests/supabase-pin.tftest.hcl" | asked |
| `apps/factory-orchestrator/README.md` (Tier-B `soleur-infra-privileged/prd` + `soleur/dev` provenance & ADR-166 honesty note) | Ask 4 & Ask 5: "documenting soleur-infra-privileged/prd (TF_STATE_AWS_*, CF_FACTORY_API_TOKEN, DOPPLER_TOKEN_TF) + soleur/dev apply provenance in apps/factory-orchestrator/README.md" | asked |

### Split Assessment

- Subsystems touched: 1 — `apps/factory-orchestrator`
- Planned files: 4 | Estimated changed lines: ~140
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Functional Requirements

- [ ] **AC1 (`worker.tf`):** `cloudflare_workers_script.factory_orchestrator` in `apps/factory-orchestrator/infra/worker.tf` sets `compatibility_date  = "2026-11-01"` and `compatibility_flags = ["fetch_redirect_error"]`, while `apps/factory-orchestrator/infra/dispatch-sink.tf` remains unmodified (zero `compatibility_flags`).
- [ ] **AC2 (`main.test.sh` closed-set guard + mutations):** `apps/factory-orchestrator/infra/main.test.sh` enforces `ORCH_SCRIPT_ATTRS` and exact literal `ORCH_COMPAT_FLAGS_PINNED = ["fetch_redirect_error"]` on `factory_orchestrator`, adds negative mutations `M77`..`M84` (missing, empty, extra `nodejs_compat`, negated `no_fetch_redirect_error`, duplicate, non-literal, sink `compatibility_flags` rejected, unauthorized `factory_orchestrator` attribute rejected), and passes both `bash apps/factory-orchestrator/infra/main.test.sh --guard-only` (`89 passed, 0 failed`) and full `bash apps/factory-orchestrator/infra/main.test.sh` (`93 passed, 0 failed`).
- [ ] **AC3 (`supabase-pin.tftest.hcl`):** `apps/factory-orchestrator/infra/tests/supabase-pin.tftest.hcl` asserts `cloudflare_workers_script.factory_orchestrator.compatibility_flags == toset(["fetch_redirect_error"])` and `cloudflare_workers_script.factory_orchestrator.compatibility_date == "2026-11-01"` under `command = plan`, and `terraform test -no-color` passes (`Success! 24 passed, 0 failed.`).
- [ ] **AC4 (`README.md` provenance & honesty):** `apps/factory-orchestrator/README.md` documents `compatibility_flags = ["fetch_redirect_error"]` on `worker.tf`, documents Tier-B `soleur-infra-privileged/prd` (`TF_STATE_AWS_ACCESS_KEY_ID`, `TF_STATE_AWS_SECRET_ACCESS_KEY`, `CF_FACTORY_API_TOKEN`, `DOPPLER_TOKEN_TF`) + read-only `soleur/dev` (`NEXT_PUBLIC_SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`) apply provenance by name only with an explicit ban on `soleur/prd`, and preserves the `ADR-166` offline honesty boundary (stating that merging this offline PR does not remediate live staging DR-5/DR-7 until a separately authorized apply and live DR drill run; `PA-42` remains `NOT LIVE`).

### Non-Functional & Quality Gates

- [ ] **AC5 (Regression & sibling gates):** All existing suites remain green:
  - `bash apps/factory-orchestrator/infra/main.test.sh`
  - `bun test apps/factory-orchestrator/worker/`
  - `bun apps/factory-orchestrator/worker/scripts/build-worker.ts --check`
  - `node apps/factory-orchestrator/worker/scripts/probe-health.ts` (stdout includes `"staging-qualified"`)
  - `python3 scripts/lint-encryption-posture.py --repo-sweep`
  - `bash tests/scripts/test-infra-privileged-tier-census.sh`
  - `bash scripts/guard-vacuity-floor.test.sh`
  - `bash plugins/soleur/test/c4-count-parity.test.sh`
- [ ] **AC6 (Strict scope & issue hygiene):** Zero edits to `docs/legal/*`, `apps/factory-orchestrator/worker/src/*`, `apps/factory-orchestrator/infra/dispatch-sink.tf`, or `apps/web-platform/*`; zero live cloud, Doppler, or Terraform remote applies; zero auto-close keywords targeting `#14038` or `#14053` anywhere in commits, PR title, or PR body (`Ref #14038`, `Ref #14053` only).
- [ ] **AC7 (Review & compliance gates):** `soleur:gdpr-gate` runs at work Phase 2 exit (CPO C4) and `soleur:engineering:review:user-impact-reviewer` runs during review (`brand_survival_threshold: single-user incident`).

## Domain Review

**Domains relevant:** Engineering, Product, Legal/Compliance (advisory `soleur:gdpr-gate`)

### Engineering
**Status:** reviewed
**Assessment:** CTO ruled T1–T3 (`decision-challenges.md`): pin `compatibility_flags = ["fetch_redirect_error"]` on `factory_orchestrator` keeping `compatibility_date = "2026-11-01"`, leave `dispatch-sink.tf` untouched, enforce `ORCH_SCRIPT_ATTRS` + exact literal equality + `M77..M84` in `main.test.sh`, assert `toset(["fetch_redirect_error"])` + `compatibility_date` in `tests/supabase-pin.tftest.hcl`, and document `soleur-infra-privileged/prd` + `soleur/dev` apply provenance in `README.md`.

### Product
**Status:** reviewed
**Assessment:** CPO plan-time sign-off `APPROVED WITH CONDITIONS` (C1–C4 folded into `## User-Brand Impact`, `## Acceptance Criteria`, and Phase 4). `brand_survival_threshold: single-user incident` (`requires_cpo_signoff: true`), `Product/UX Gate` tier `NONE` (zero UI-surface files touched), review-time `soleur:engineering:review:user-impact-reviewer` required.

### Legal/Compliance (Phase 2.7 `soleur:gdpr-gate` Advisory Audit)
**Status:** reviewed (advisory)
**Assessment:**

**This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**

- Audited planned diff (`worker.tf`, `main.test.sh`, `tests/supabase-pin.tftest.hcl`, `README.md`) against all 5 mandatory v1 checks (`GDPR-Art-6`, `GDPR-Art-5e`, `GDPR-Art-17`, `GDPR-Art-17-caller`, `GDPR-Chapter-V`, `GDPR-Art-9`): **0 Critical**, **0 Important**, **0 new regulated-data surfaces**.
- No SQL schema changes, no new personal data columns, no new subprocessors or cross-border transfers, and zero `docs/legal/*` edits. Enabling `fetch_redirect_error` strengthens Art. 17 erasure reliability and Art. 32 in-transit credential confidentiality on the already-provisioned synthetic staging Worker while `PA-42` remains `NOT LIVE` and pre-Gate-3 `L1a` counsel review stays open under `#14053`.

## Test Scenarios

### Acceptance Tests (RED -> GREEN targets)

- **[unit / HCL AST guard]** Given `apps/factory-orchestrator/infra/worker.tf` omits `compatibility_flags`, when `bash apps/factory-orchestrator/infra/main.test.sh --guard-only` runs after adding the guard (RED phase), then the baseline scan fails with `compatibility_flags must be literal ['fetch_redirect_error']`.
- **[unit / HCL AST guard]** Given `apps/factory-orchestrator/infra/worker.tf` declares `compatibility_flags = ["fetch_redirect_error"]` and `main.test.sh` enforces `ORCH_SCRIPT_ATTRS` + `ORCH_COMPAT_FLAGS_PINNED` + `M77..M84` (GREEN phase), when `bash apps/factory-orchestrator/infra/main.test.sh --guard-only` runs, then all 89 checks pass (`89 passed, 0 failed`).
- **[integration / offline Terraform plan]** Given `apps/factory-orchestrator/infra/worker.tf` sets `compatibility_flags = ["fetch_redirect_error"]` and `compatibility_date = "2026-11-01"`, when `terraform test -no-color` runs in a scrubbed environment (`tests/supabase-pin.tftest.hcl`), then `accept_dev_url_and_sb_secret_key` passes both `compatibility_flags == toset(["fetch_redirect_error"])` and `compatibility_date == "2026-11-01"` assertions (`Success! 24 passed, 0 failed.`).

### Regression & Edge-Case Tests

- **[unit / negative mutations `M77..M84`]** Given each of the 8 negative mutations (missing flag, empty `[]`, extra `"nodejs_compat"`, negated `"no_fetch_redirect_error"`, duplicate flag, non-literal `toset(...)`, `compatibility_flags` added to `dispatch-sink.tf`, unauthorized attribute on `factory_orchestrator`), when `scan_files()` evaluates the mutated HCL map, then every mutation is caught with its exact expected violation substring.
- **[unit / dispatch-sink isolation]** Given `apps/factory-orchestrator/infra/dispatch-sink.tf` remains unmodified, when `main.test.sh` runs `M17..M27`, `M58`, and `M83`, then `factory_dispatch_sink` passes baseline and rejects any injected `compatibility_flags` or Supabase binding.
- **[integration / CI sibling gates]** Given the final diff, when `bash apps/factory-orchestrator/infra/main.test.sh`, `python3 scripts/lint-encryption-posture.py --repo-sweep`, `bash tests/scripts/test-infra-privileged-tier-census.sh`, `bash scripts/guard-vacuity-floor.test.sh`, `node apps/factory-orchestrator/worker/scripts/probe-health.ts`, and `bun test apps/factory-orchestrator/worker/` run, then every suite exits `0`.

## Dependencies & Risks

- **Risk 1 — Offline merge mistaken for live staging remediation (`ADR-166`):** Mitigated by explicit offline-vs-live wording in `README.md`, PR body, and `decision-challenges.md` T4 (live apply + `live-staging-dr-drill.ts --live` require separate per-command authorization after merge).
- **Risk 2 — `terraform fmt` alignment mismatch breaking mutation anchors:** Mitigated by running `terraform fmt -check -recursive` inside `main.test.sh` and verifying exact `cnt == 1` anchor matches for `M1..M84`.
- **Risk 3 — `guard-vacuity-floor.test.sh` regression in `main.test.sh`:** Mitigated by preserving `main.test.sh`'s exact summary/exit structure without adding unpromoted bash `-lt`/`-le`/`-ge` counter comparisons.
- **Sharp Edges:**
  - A plan whose `## User-Brand Impact` section is empty, contains placeholder text, or omits the threshold fails `deepen-plan` Phase 4.6.
  - Keep `#14038` and `#14053` **OPEN** (`Ref #14038`, `Ref #14053` only — never write any auto-close verb near either issue number).

## References & Research

- Tracking issues: `Ref #14038`, `Ref #14053` (both OPEN)
- Governing ADRs: `knowledge-base/engineering/architecture/decisions/ADR-344-factory-loop-orchestrator-and-internal-workflows.md`, `ADR-241`, `ADR-166`, `ADR-140`
- Precedent merged PR: `#14273` (`20fac98654` — dev Supabase staging TF bindings & anti-prod-ref guards)
- Cloudflare Workers `fetch_redirect_error` compatibility flag documentation: [Cloudflare Workers Compatibility Flags](https://developers.cloudflare.com/workers/configuration/compatibility-flags/)
- Decision log: `knowledge-base/project/specs/feat-one-shot-14038-workerd-fetch-redirect-error/decision-challenges.md`
- Task list: `knowledge-base/project/specs/feat-one-shot-14038-workerd-fetch-redirect-error/tasks.md`
