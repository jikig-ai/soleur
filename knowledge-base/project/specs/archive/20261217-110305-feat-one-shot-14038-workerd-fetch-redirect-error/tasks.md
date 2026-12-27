# Tasks — `feat-one-shot-14038-workerd-fetch-redirect-error`

Plan: `knowledge-base/project/plans/2026-12-17-feat-factory-orchestrator-workerd-fetch-redirect-error-plan.md`
Decision log: `knowledge-base/project/specs/feat-one-shot-14038-workerd-fetch-redirect-error/decision-challenges.md`
Tracking issues: `Ref #14038`, `Ref #14053` (keep both **OPEN**; zero auto-close keywords)

## Phase 1 — RED Tests First (Guard + Offline Terraform Test)

- [ ] **1.1 Add closed-set `compatibility_flags` & `ORCH_SCRIPT_ATTRS` guard + negative mutations `M77..M84` to `apps/factory-orchestrator/infra/main.test.sh`**
  - Define `ORCH_SCRIPT_ATTRS = SINK_SCRIPT_ATTRS | {"compatibility_flags", "migrations"}` and `ORCH_COMPAT_FLAGS_PINNED = ["fetch_redirect_error"]` next to `SINK_SCRIPT_ATTRS`.
  - In `scan_files()` under `elif rtype == "cloudflare_workers_script":` -> `if name == "factory_orchestrator":`, enforce `extra_attrs = sorted(set(at.keys()) - ORCH_SCRIPT_ATTRS)` and `literal(at.get("compatibility_flags", [])) == ORCH_COMPAT_FLAGS_PINNED` (catching `NonLiteral`, absent, empty, extra, negated, duplicate, and wrong-type values).
  - Append negative mutations `M77_worker_compat_flags_missing`, `M78_worker_compat_flags_empty`, `M79_worker_compat_flags_extra_nodejs_compat`, `M80_worker_compat_flags_negated`, `M81_worker_compat_flags_duplicate`, `M82_worker_compat_flags_non_literal`, `M83_sink_compat_flags_disallowed`, and `M84_worker_unauthorized_attr` to `MUTATIONS` (keep `M1..M76` and `M23` intact; add zero unpromoted bash `-lt`/`-le`/`-ge` counter floors).
  - Verify RED: `bash apps/factory-orchestrator/infra/main.test.sh --guard-only` fails on the missing `compatibility_flags` in `worker.tf`.
- [ ] **1.2 Add offline `compatibility_flags` + `compatibility_date` plan assertions to `apps/factory-orchestrator/infra/tests/supabase-pin.tftest.hcl`**
  - Inside `run "accept_dev_url_and_sb_secret_key"` (`command = plan`), add assertions:
    - `cloudflare_workers_script.factory_orchestrator.compatibility_flags == toset(["fetch_redirect_error"])`
    - `cloudflare_workers_script.factory_orchestrator.compatibility_date == "2026-11-01"`
  - Verify RED: `terraform test -no-color` in `apps/factory-orchestrator/infra/` fails on the missing `compatibility_flags`.

## Phase 2 — GREEN Implementation (`worker.tf` + `README.md`)

- [ ] **2.1 Pin `compatibility_flags = ["fetch_redirect_error"]` in `apps/factory-orchestrator/infra/worker.tf`**
  - Add `compatibility_flags = ["fetch_redirect_error"]` directly below `compatibility_date  = "2026-11-01"` on `resource "cloudflare_workers_script" "factory_orchestrator"` with a brief comment explaining the `workerd` `< 2026-12-22` `fetch({ redirect: "error" })` requirement (fixing Gate 3 DR-5/DR-7 `TypeError`).
  - Leave `apps/factory-orchestrator/infra/dispatch-sink.tf` completely unmodified (CTO T2).
  - Run `terraform fmt -check -recursive apps/factory-orchestrator/infra` to verify formatting parity.
- [ ] **2.2 Document `fetch_redirect_error` and staging apply credential provenance in `apps/factory-orchestrator/README.md`**
  - Update the `worker.tf` and `tests/supabase-pin.tftest.hcl` bullets under `## Gate 2 Staging Terraform v5 (cloudflare ~> 5.30) Root` to reflect `compatibility_flags = ["fetch_redirect_error"]` on `compatibility_date = "2026-11-01"`.
  - Document Tier-B `soleur-infra-privileged/prd` (`TF_STATE_AWS_ACCESS_KEY_ID`, `TF_STATE_AWS_SECRET_ACCESS_KEY`, `CF_FACTORY_API_TOKEN`, `DOPPLER_TOKEN_TF`) alongside read-only `soleur/dev` (`NEXT_PUBLIC_SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`) apply provenance using config/variable names only (never secret values) and an explicit warning never to source from `soleur/prd`.
  - Preserve the `ADR-166` honesty boundary verbatim in substance: merging this offline PR fixes IaC only and does not remediate live staging DR-5/DR-7 until a separately authorized staging apply (`hr-menu-option-ack-not-prod-write-auth`) and live `live-staging-dr-drill.ts --live` run; `PA-42` remains `NOT LIVE`, `L1a` counsel review stays open under `#14053`, and `docs/legal/*` remains untouched.

## Phase 3 — Verification & Pre-Review Gates

- [ ] **3.1 Run full `apps/factory-orchestrator/infra/` and Worker verification suites (offline only — zero live applies)**
  - `bash apps/factory-orchestrator/infra/main.test.sh` (expect `93 passed, 0 failed`, including `terraform fmt`, `terraform validate`, `terraform test`, bundle parity, baseline guard, and `M1..M84` + `M23`)
  - `bun test apps/factory-orchestrator/worker/`
  - `bun apps/factory-orchestrator/worker/scripts/build-worker.ts --check`
  - `node apps/factory-orchestrator/worker/scripts/probe-health.ts` (expect `"staging-qualified"`)
- [ ] **3.2 Run repo-wide guardrail & compliance checks**
  - `python3 scripts/lint-encryption-posture.py --repo-sweep`
  - `bash tests/scripts/test-infra-privileged-tier-census.sh`
  - `bash scripts/guard-vacuity-floor.test.sh`
  - `bash plugins/soleur/test/c4-count-parity.test.sh`
  - `bash /home/jean/.gemini/config/plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh --branch`
  - Run `soleur:gdpr-gate` at work Phase 2 exit (CPO C4)
- [ ] **3.3 Confirm strict scope and issue hygiene**
  - Confirm `git diff --name-only` touches only the 4 planned files under `apps/factory-orchestrator/` plus planning/spec artifacts (zero `docs/legal/*`, zero `dispatch-sink.tf`, zero `worker/src/*`, zero live applies).
  - Confirm zero auto-close keywords targeting `#14038` or `#14053` in commits, PR title, or PR body (`Ref #14038`, `Ref #14053` only).
