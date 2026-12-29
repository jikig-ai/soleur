---
title: "feat(factory-orchestrator): Wire dev Supabase staging credentials with anti-prod-ref guard into Terraform root"
type: feat
date: 2026-12-16
slug: feat-factory-orchestrator-staging-supabase-tf
branch: feat-one-shot-14038-staging-supabase-tf
issue: 14038
closes: []
priority: p1-high
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

# feat(factory-orchestrator): Wire dev Supabase staging credentials with anti-prod-ref guard into Terraform root

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-16
**Sections enhanced:** Overview / Research Insights, Technical Approach (Phases 2–4), Guard Contract, Acceptance Criteria, Test Scenarios, Dependencies/Risks/Sharp Edges (plus propagated to `knowledge-base/project/specs/feat-one-shot-14038-staging-supabase-tf/tasks.md`)
**Research & review passes used:** Plan Review Panel (`code-simplicity-reviewer` + `architecture-strategist` + Step 4.5 Scoped Advisor Consult), Deepen Pass 1 (`security-sentinel` + `data-integrity-guardian`), Deepen Pass 2 (Verify-the-Negative §4.45 + Precedent-Diff §4.4 + Attribution/PR/Lockfile Verifier), Deepen Pass 3 (`test-design-reviewer` + HCL Parser Realism Verifier)

### Key Improvements
1. **Fixed blocking Python `TypeError` in `main.test.sh` `validation.condition` check:** Wrapped normalized token lists in `tuple(norm(lex(...)))` (lists are unhashable in Python sets) with an explicit `len(vblocks) == 2` check, and scoped `nullable = false` + no-`default` strictly to `factory_supabase_url` and `factory_supabase_service_role_key` so existing `worker_origin` / `cf_factory_api_token` / `doppler_token_tf` remain valid.
2. **Closed two high-value HCL guard blind spots (`M67` & `M68`):** Changed `factory_orchestrator.bindings` `except NonLiteral: continue` to fail closed, disallowed duplicate binding names, banned any `plain_text` binding from referencing sensitive identifiers (`M67`), and banned `doppler_secret.value` from exfiltrating `doppler_token_tf` or `cf_factory_api_token` (`M68`) while verifying `sensitive = true` on both provider token variables.
3. **Eliminated `terraform test` sensitivity, vacuity, and `set -euo pipefail` traps:** Replaced `nonsensitive(...)` with `if b.name == ...` filtering (verified against `cloudflare 5.30.0` `workers_script/schema.go` and TF `1.10.5` `eval_conditions.go:Unmark()`), scrubbed both `TF_VAR_*` and `TF_CLI_ARGS*` under `|| TF_TEST_RC=$?` capture, asserted `^Success![[:space:]]+[1-9][0-9]*[[:space:]]+passed,[[:space:]]+0[[:space:]]+failed\.$`, and documented the `scripts/guard-vacuity-floor.test.sh` prohibition against unpromoted bash `-lt`/`-le`/`-ge` counter floors.

### New Considerations Discovered
- **Vector V2 empirically evaluated (`terraform console` + `gitleaks stdin`):** Keeping CTO T2's `length >= 32 && ^[!-~]+$` validator (rather than adding an HCL `base64decode` JWT claim parser) is the right call because opaque `sb_secret_...` keys carry no embedded ref and realistic HS256 JWT fixtures fire `.gitleaks.toml:jwt` + `supabase-service-role-jwt`; V2 is defended via explicit `soleur/dev` `doppler secrets get` provenance and pre-apply guidance in `apps/factory-orchestrator/README.md`.
- **Empirical verifications completed:** All 6 synthesized `.tftest.hcl` fixtures passed `gitleaks stdin --config .gitleaks.toml` (0 leaks), `scripts/lib/encryption_posture/guards_pqc.py:check_enforced_at_paths` passed on the planned `enforced_at` string (`5` non-test files, `FAILS: []`), and 15/15 Verify-the-Negative security claims confirmed against repo code.

## Overview

Wire dev Supabase staging credentials (`FACTORY_SUPABASE_URL` and `FACTORY_SUPABASE_SERVICE_ROLE_KEY`) with a strict anti-prod-ref guard into the `apps/factory-orchestrator/infra/` Terraform v5 root (`variables.tf`, `worker.tf`, `access.tf`, `main.test.sh`, new `tests/supabase-pin.tftest.hcl`, plus `apps/factory-orchestrator/README.md` and `scripts/encryption-posture-ledger.json` `enforced_at` citations) to prepare for ADR-344 Gate 3 live staging disaster-recovery qualification (`Ref #14038`). Scope is strictly offline Terraform HCL, runtime validation tests (`terraform test` with `mock_provider` and `command = plan`), static closed-set HCL AST guards, and negative mutation self-tests: zero live cloud mutations, zero live Doppler or Cloudflare calls, zero `docs/legal/*` edits, and tracking issue `#14038` remains **OPEN** (`closes: []`, `Ref #14038` only).

## Stack Skills

- `soleur:typescript-node`
- `soleur:nextjs-react` (`stack=nextjs`; `app_dirs=apps/web-platform`; `next_bundled_docs=present` — no Next.js or React files modified in this infra-only plan)

## Research Insights

### Premise Validation (Phase 0.6)

- **GitHub issue verified live (`gh issue view 14038`):** `#14038` is `OPEN` (`closedByPullRequestsReferences: []`, labels `priority/p1-high, type/feature, domain/engineering, tracking`, milestone `Phase 4: Validate + Scale`). This slice keeps `#14038` OPEN (`Ref #14038`, `closes: []`).
- **Collision pre-check (`collision-precheck.sh 14038`):**
  - `PR #14273` (`feat-one-shot-14038-staging-supabase-tf`): this branch's own WIP draft PR.
  - `PR #14210` (`feat-13199-p5-luks-header-r2-move`): unrelated LUKS header R2 move (`#13199 P5`) touching `apps/web-platform/infra/workspaces-luks-header*` and `scripts/encryption-posture-ledger.json` (zero overlap with `apps/factory-orchestrator/infra/`; only cross-references `#14038` in compliance prose; `scripts/encryption-posture-ledger.json` edits touch a distinct array entry).
  - Foreign `test-all.sh` PID `2447666` running in sibling worktree `feat-one-shot-14159-split-overcap-suites`.
- **Cited files & symbols verified on branch base (PR `#14260` commit `566dedbe0d`, `origin/main` `7a6ecfebba`):**
  - `apps/factory-orchestrator/infra/{main.tf,variables.tf,worker.tf,access.tf,storage.tf,dispatch-sink.tf,outputs.tf,main.test.sh,.pr-plan-skip,.terraform.lock.hcl}`: Cloudflare provider locked `5.30.0`, Doppler `1.24.0`, Random `3.9.1`, `required_version = ">= 1.7"`. `VARIABLES` currently has 3 vars (`cf_factory_api_token`, `doppler_token_tf`, `worker_origin`); `DATA_TYPES = set()`; `main.test.sh` baseline runs `45` assertions under `--guard-only` (`3` bundle + `1` baseline + `40` `MUTATIONS` `M1..M41` + `1` `M23`) and `47` assertions in full mode (adding `terraform fmt` + `terraform validate`).
  - `apps/factory-orchestrator/worker/src/cf-runtime.ts`: `CfRuntimeEnv` expects optional `FACTORY_SUPABASE_URL` and `FACTORY_SUPABASE_SERVICE_ROLE_KEY`; `resolveSupabaseRunRepo` trims both and returns `undefined` if empty; `runFactoryWorkflowEntrypoint` and `/v1/privacy/tenants/:id/erase` fail closed `503 run_repo_not_configured` while `/health` returns `200`.
  - `apps/factory-orchestrator/worker/scripts/live-staging-dr-drill.ts`: `assertStagingDrDrillSafe` reads `FACTORY_SUPABASE_URL` (requires `https://`, no creds/non-443 port/trailing dot, `^([a-z0-9-]+)\.supabase\.co$`, optional `PROD_SUPABASE_PROJECT_REF` refusal) and `runCli` requires non-empty `FACTORY_SUPABASE_SERVICE_ROLE_KEY`.
  - `tests/scripts/test-infra-privileged-tier-census.sh` (located under `tests/scripts/`, not `scripts/`): `tf_roots()` walks `apps/factory-orchestrator/infra`; `G7c` requires `G7_PLAIN_PROJECT` (`project = "soleur"` literal) on every `doppler_secret` / `data "doppler_secrets"`; `G8` includes this root in `dtf_roots` (`doppler_token = var.doppler_token_tf`) and is unaffected because `.pr-plan-skip` excludes it from CI `plan`/`apply`.
  - `scripts/lint-encryption-posture.py` (located as `.py`, not `.sh`) + `scripts/encryption-posture-ledger.json`: baseline passes (`28 stores, 32 connections, 0 unledgered, 0 failing checks`); all used resource types (`doppler_secret`, `cloudflare_workers_script`, etc.) are already in `non_store_types`; `connections[]` already ledgers `"factory-orchestrator Worker -> Supabase PostgREST (factory_* RPCs)"`.
  - `scripts/lib/test-affected-paths.sh`: `AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS` (`glob:apps/**.tf`, `glob:apps/*/infra/**`), `AFFECTED_APPS_FACTORY_ORCHESTRATOR_WORKER_PATHS` (`apps/factory-orchestrator/`), and `tests/scripts/infra-privileged-tier-census` (`apps/`) already select on `apps/factory-orchestrator/infra/**` diffs; `.github/workflows/infra-validation.yml` auto-runs `terraform fmt -check`, `terraform validate`, `terraform test` (when `tests/*.tftest.hcl` exists), and `bash main.test.sh` on `apps/*/infra/**`.
  - `apps/factory-orchestrator/README.md` (lives at app root, not `infra/README.md`).
- **ADR & canonical Supabase ref corpus alignment:**
  - `ADR-023` establishes the dev/prd Supabase two-project isolation model, prod web-platform ref `ifsccnjhymdmidffkzhl` (`soleur-web-platform`), and canonical hostname regex `^[a-z0-9]{20}\.supabase\.co$`.
  - Dev project ref `mlwiodleouzwniehynfz` (`soleur-dev`) is canonically pinned in `apps/web-platform/infra/mu1-cleanup-guard.mjs` (`DEV_PROJECT_REF`), `apps/web-platform/infra/supabase-advisor/scan-workflow.test.sh`, and `ADR-100`.
  - Dedicated prod Inngest Supabase ref `pigsfuxruiopinouvjwy` (`soleur-inngest-prd`) is canonically pinned in `ADR-100`, `apps/web-platform/infra/variables.tf` (`supabase_access_token`), and `apps/web-platform/infra/supabase-advisor/scan-workflow.test.sh`.
  - Prod custom domain `api.soleur.ai` (`CNAME -> ifsccnjhymdmidffkzhl.supabase.co`) is pinned in `apps/web-platform/infra/seo-rulesets.tf`.
  - Governing ADRs: `ADR-344` (`status: adopting`, Gate 3 staging DR qualification), `ADR-140` (encryption posture ledger), `ADR-166` (honesty boundary), and `ADR-241` D3/D11 (Tier-B Doppler isolation & census `G7c`/`G7k`).
- **External research decision (Phase 1.6):** Skipped external web search — pinned providers (`cloudflare 5.30.0`, `doppler 1.24.0`, `random 3.9.1`), Terraform `1.10.5` CI / `1.17.3` local, and repo-native precedents (`apps/web-platform/infra/inngest-betterstack-token.tf`, `tests/web-hosts-eu-pin.tftest.hcl`, `apps/factory-orchestrator/infra/main.test.sh`) provide complete authoritative local ground truth; `TF_VAR_*` sensitive validation redaction, `gitleaks stdin`, `terraform console`, and `check_enforced_at_paths` were verified empirically offline.
- **Functional overlap check (Phase 1.5b):** No community skill/agent overlaps this repo-specific Terraform root wiring.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List (observable outcomes required):**
1. `cloudflare_workers_script.factory_orchestrator` receives `FACTORY_SUPABASE_URL` (`plain_text`) and `FACTORY_SUPABASE_SERVICE_ROLE_KEY` (`secret_text`) via Terraform without exposing either on `factory_dispatch_sink` or in `outputs.tf` (and without exposing any sensitive ref in `plain_text` bindings).
2. `doppler_config.factory_staging` (`soleur/dev_factory_staging`) receives mirrored `FACTORY_SUPABASE_URL` and `FACTORY_SUPABASE_SERVICE_ROLE_KEY` `doppler_secret` entries pinned to literal `project = "soleur"` so `live-staging-dr-drill.ts --live` and the Worker stay in lockstep while passing `test-infra-privileged-tier-census.sh` G7c/G7k (and forbidding provider admin token exfiltration into `dev_factory_staging`).
3. No production Supabase project ref (`ifsccnjhymdmidffkzhl`, `pigsfuxruiopinouvjwy`), production custom domain (`api.soleur.ai`), non-canonical/malformed URL, or null/empty/whitespace/short service-role key can pass Terraform variable validation or static closed-set HCL guards.
4. Only the two scoped dev Supabase values enter `factory-orchestrator/terraform.tfstate` (zero bulk `soleur/dev` secret-map materialization), and zero live cloud/Doppler/Cloudflare mutations occur in this PR.
5. Both static HCL AST + mutation self-tests (`main.test.sh` `M42..M68`) and real Terraform HCL evaluation (`tests/supabase-pin.tftest.hcl` via `terraform test`) verify every positive and negative arm offline.

**Cut List (mechanisms cut before implementation):**
- *`data "doppler_secrets"` reading `soleur/dev` (Option A)* → Property 4 → Cut (CTO T1); materializes all ~100+ `soleur/dev` secrets into R2 `terraform.tfstate`, violates `DATA_TYPES = set()`, and bypasses pre-plan `variable` `validation {}` blocks; Approach B targeted no-default vars (`inngest-betterstack-token.tf` precedent) already satisfies credential reuse under `hr-tf-variable-no-operator-mint-default`.
- *Mirroring `PROD_SUPABASE_PROJECT_REF` into `access.tf`* → Property 3 → Cut (CTO T1); optional in `live-staging-dr-drill.ts` and embedding a prod ref literal in `*.tf` would collide with `FORBIDDEN_PROD_STRINGS`; positive dev-ref pin (`https://mlwiodleouzwniehynfz.supabase.co`) is strictly stronger.
- *HCL `base64decode` JWT claim parser on `factory_supabase_service_role_key`* → Property 3 → Cut (Deepen Pass 1 empirical audit); provides false security on opaque `sb_secret_...` keys, forces realistic HS256 JWT fixtures that fire `.gitleaks.toml:jwt` + `supabase-service-role-jwt`, and creates a brittle ~350-char single-line HCL expression; defended cleanly at the provenance layer (`soleur/dev` `doppler secrets get` in `README.md`).
- *Editing `scripts/lib/test-affected-paths.sh` or C4 diagrams (`model.c4`/`views.c4`)* → Properties 1–5 → Cut (CTO T4); `test-affected-paths.sh` already covers `apps/factory-orchestrator/infra/**` via `glob:apps/*/infra/**` and `apps/factory-orchestrator/`, and `model.c4` already models `factoryOrchestrator -> factoryStateStore`.
- *Adding `lifecycle { ignore_changes = [value] }` on the two new `doppler_secret` resources* → Property 2 → Cut (CTO T1); would silently desync `dev_factory_staging` from Worker bindings on key rotation and break `live-staging-dr-drill.ts`.

### Institutional Learnings Applied

- **`2026-04-27-preflight-security-gates-skip-vs-fail-defaults.md` & `2026-04-23-hostname-prefix-guard-and-strict-mode-pipefail.md` (`#2887`, `ADR-023`):** Anchor the full canonical URL (`^https://[a-z0-9]{20}\.supabase\.co$`) and positive-pin the entire dev origin (`https://mlwiodleouzwniehynfz.supabase.co`), rejecting subdomain-suffix bypasses (`<ref>.supabase.co.evil.com`), missing-dot prefixes, custom domains (`api.soleur.ai`), and placeholder hosts (`2026-04-28-oauth-supabase-url-test-fixture-leaked-into-prod-build.md`).
- **`2026-05-20-tf-operator-mint-variables-are-design-smell.md` (`#4150`) & `2026-03-21-terraform-drift-dead-code-and-missing-secrets.md` (`#987`):** Document credential reuse of existing `soleur/dev` Supabase credentials (zero net-new secret minting) and confirm `.pr-plan-skip` keeps CI `plan` green without populating CI PR-plan secrets.
- **`2026-12-10-keyward-host-review-converged-when-the-bad-state-became-unrepresentable.md` & `2026-12-15-cloudflare-access-custom-domain-probe-aliasing-and-r2-lifecycle-order.md`:** Pair static closed-set HCL AST + `M<N>_*` mutation self-tests in `main.test.sh` with real `terraform test` (`tests/supabase-pin.tftest.hcl`) evaluating Terraform's own HCL validator offline (`command = plan` with `mock_provider` so `prevent_destroy` resources never block teardown).
- **`2026-11-18-the-guard-lexer-kept-desyncing-until-the-guarded-file-was-confined-to-the-subset-it-models.md`:** `main.test.sh`'s `parse_body` terminates attribute expressions at `NL` when `depth == 0` — keep every `validation { condition = ... }` expression single-line without outer parens so the closed-set HCL parser handles it deterministically.
- **`2026-07-07-doppler-branch-config-does-not-isolate-secrets.md` & `2026-10-01-a-bootstrap-stage-trusted-its-own-marker-and-a-guard-of-spelled-patterns-had-twenty-escapes.md`:** Keep `project = "soleur"` literal on every `doppler_secret` (G7c `G7_PLAIN_PROJECT`); document honestly that `dev_factory_staging` under `environment = "dev"` is isolated from `soleur/prd`/`prd_terraform` (not from `soleur/dev`, which it branches from).
- **`2026-12-08-keyward-slice-a-three-reds-to-diagnose-outside-the-diff-first.md`:** `scripts/guard-vacuity-floor.test.sh` sweeps `git ls-files '*.test.sh'` — never add an unpromoted bash `-lt`/`-le`/`-ge` counter floor over `$pass`/`$fail` in `apps/factory-orchestrator/infra/main.test.sh`.
- **`2026-06-18-negated-close-keyword-auto-closes-issue-and-hand-rolled-ship-bypasses-scanner.md` & `2026-06-29-auto-closes-meta-content-in-commit-body-trips-github-autoclose-on-hand-rolled-merge.md`:** Use `Ref #14038` everywhere — never write any auto-close verb near `#14038` in PR title, PR body, or commit messages.

### Binding Technical, Legal & Product Rulings Summary (2026-12-16)

Full decision log persisted in `knowledge-base/project/specs/feat-one-shot-14038-staging-supabase-tf/decision-challenges.md`:

- **CTO T1 (Credential source, Worker bindings, Doppler mirroring & sensitivity):** Option B — two no-default, `nullable = false` root variables (`factory_supabase_url` non-sensitive, `factory_supabase_service_role_key` `sensitive = true`) reusing existing `soleur/dev` credentials (rejects `data "doppler_secrets"` state blast radius); bind `FACTORY_SUPABASE_URL` (`plain_text`) and `FACTORY_SUPABASE_SERVICE_ROLE_KEY` (`secret_text`) on `factory_orchestrator` only (never `factory_dispatch_sink` or `outputs.tf`); mirror both into `dev_factory_staging` via `doppler_secret` (`project = "soleur"`, `config = doppler_config.factory_staging.name`, no `visibility`, no `ignore_changes`, no `PROD_SUPABASE_PROJECT_REF`).
- **CTO T2 (Anti-prod-ref guard & key validation):** Two self-contained single-line `validation {}` blocks on `factory_supabase_url` (no `local.*` inside `validation {}` to preserve `required_version = ">= 1.7"`): canonical regex `can(regex("^https://[a-z0-9]{20}\\.supabase\\.co$", var.factory_supabase_url))` AND strict positive pin `var.factory_supabase_url == "https://mlwiodleouzwniehynfz.supabase.co"`; one single-line `validation {}` block on `factory_supabase_service_role_key`: `length(var.factory_supabase_service_role_key) >= 32 && can(regex("^[!-~]+$", var.factory_supabase_service_role_key))`.
- **CTO T3 (Offline test & guard architecture):** Extend `main.test.sh` closed-set HCL scanner (`FORBIDDEN_PROD_STRINGS` with split-literal prod app ref, prod Inngest ref, and `api.soleur.ai`; `VARIABLES` closed-set + `variable` block AST verifier + `nullable = false` on Supabase vars + `sensitive = true` on token/key vars; fail-closed `factory_orchestrator.bindings` `NonLiteral` + `plain_text` secret-ref ban; unconditional `access.tf` `doppler_secret` attrs/lifecycle + provider-token exfil ban; negative mutations `M42..M68` plus `M23`) AND add `apps/factory-orchestrator/infra/tests/supabase-pin.tftest.hcl` (`mock_provider`, `command = plan`, gitleaks-safe synthesized fixtures, 3 positive + 21 negative `expect_failures` runs) run by both `main.test.sh` (scrubbed `TF_VAR_*` + `TF_CLI_ARGS*` subshell with non-vacuous `Success! [1-9][0-9]* passed, 0 failed.` check when `--guard-only` is unset) and `.github/workflows/infra-validation.yml`.
- **CTO T4 (Ledger, affected-paths, C4 & README):** Update `scripts/encryption-posture-ledger.json` `enforced_at` on `"factory-orchestrator Worker -> Supabase PostgREST (factory_* RPCs)"` to cite `apps/factory-orchestrator/infra/worker.tf` and `apps/factory-orchestrator/infra/variables.tf` (content anchors, never test files or line numbers), and update `apps/factory-orchestrator/README.md`; leave `scripts/lib/test-affected-paths.sh` and C4 diagrams (`model.c4`/`views.c4`/`model.likec4.json`) untouched.
- **CLO `L-1`–`L-5` & Phase 2.7 `soleur:gdpr-gate`:** 0 `Critical` Art. 9 findings; PASS WITH CONDITIONS (`L-1` dev-only positive pin + zero prod data; `L-2` `sensitive = true`, least privilege, explicit `soleur/dev`-only sourcing provenance and R2 state disclosure in `README.md`; `L-3` `ADR-166` `PA-42 NOT LIVE` + offline-only honesty boundary; `L-4` zero `docs/legal/*` edits; `L-5` pre-Gate-3 `article-30-register.md` Supabase recipient forward condition tracked under `#14038`/`#14053`).
- **CPO Plan-Time Sign-Off:** APPROVED (`Product/UX Gate` tier `NONE`; `brand_survival_threshold: single-user incident`, `requires_cpo_signoff: true`) with all 4 conditions folded inline (V1 + V2 named in `## User-Brand Impact`, `soleur:gdpr-gate` executed, `soleur:engineering:review:user-impact-reviewer` required at review time, `soleur/dev` sourcing boundary documented in `README.md`, `#14038` kept OPEN).

### Precedent-Diff (§4.4)

| Surface | This Plan | Canonical Repo Precedent | Key Delta & Rationale |
|---|---|---|---|
| `variables.tf` | `nullable = false` + self-contained single-line `validation {}` (canonical regex + positive dev equality pin) + `sensitive = true` on service-role key | `apps/web-platform/infra/variables.tf` (`cf_r2_account_id` positive equality, `cf_api_token_r2_soleur` `sensitive = true` + `validation {}`, `tunnel_connector_holders` no-`local.*` `>= 1.7` note) | `nullable = false` is novel repo-wide (`>= 1.1` valid, prevents `length(null)` crash); enforced statically in `main.test.sh` (`M49`, `M53`) rather than `.tftest.hcl` `expect_failures`. |
| `access.tf` | Approach B no-default vars -> `doppler_secret` with literal `project = "soleur"`, `config = doppler_config.factory_staging.name`, no `visibility`, no `ignore_changes` | `apps/web-platform/infra/inngest-betterstack-token.tf` (Approach B state-hygiene rationale) & existing `apps/factory-orchestrator/infra/access.tf` (10 siblings) | Matches Approach B credential reuse while matching all 10 `access.tf` siblings (`project = "soleur"` for G7c, no `visibility` drift, no `ignore_changes` so Worker and `dev_factory_staging` stay in lockstep). |
| `tests/supabase-pin.tftest.hcl` | `mock_provider` (all 3 providers), `command = plan`, all 5 root vars set, `if b.name == ...`-filtered `assert {}` (no `nonsensitive()`), 3 positive + 21 negative `expect_failures` | `apps/web-platform/infra/tests/web-hosts-eu-pin.tftest.hcl` | Simpler mocking (zero `data` sources or `import` blocks); zero `nonsensitive(...)` calls avoids TF error on non-sensitive values while `cloudflare 5.30.0` `bindings[*].text` passes `==` via TF `eval_conditions.go:Unmark()`. |
| `main.test.sh` | `--guard-only`, `fmt` + `validate` + scrubbed `terraform test` (`>0 passed, 0 failed`), closed-set HCL AST + `M1..M68` + `M23` | `apps/keyward/infra/main.test.sh` | Same HCL lexer/parser core; adds `variable` AST + `terraform test` integration; deliberately omits bash `-lt`/`-ge` counter floor to stay green under `scripts/guard-vacuity-floor.test.sh`. |

### Verify-the-Negative (§4.45)

All 15 negative security claims verified against worktree HEAD (`15/15 confirms`, `0 contradicts`):
- `factory_dispatch_sink` zero Supabase bindings (`dispatch-sink.tf`, `main.test.sh:SINK_BINDINGS_PINNED`) — **confirms**
- `outputs.tf` zero `var.*`/secret refs (`outputs.tf`, `main.test.sh:OUTPUTS_PINNED` & `SECRET_OUTPUT_RE`) — **confirms**
- `DATA_TYPES = set()` forbids `data "doppler_secrets"` (`main.test.sh:DATA_TYPES`, `*.tf`) — **confirms**
- `observability.logs.invocation_logs = false` on both Workers (`worker.tf`, `dispatch-sink.tf`, `main.test.sh`) — **confirms**
- `scripts/lib/test-affected-paths.sh` already covers `apps/factory-orchestrator/infra/**` (`glob:apps/**.tf`, `glob:apps/*/infra/**`, `apps/factory-orchestrator/`, `apps/`) — **confirms**
- `tests/scripts/test-infra-privileged-tier-census.sh` G7c/G7k/G8 passes with literal `project = "soleur"` & `.pr-plan-skip` — **confirms**
- Zero prod Supabase refs (`ifsccnjhymdmidffkzhl`, `pigsfuxruiopinouvjwy`) or `api.soleur.ai` in `apps/factory-orchestrator/infra/*.tf` — **confirms**
- Zero `hcloud_server` / `terraform_data` SSH provisioners (`main.test.sh:RESOURCE_TYPES`) — **confirms**
- `docs/legal/*` untouched; C4 `model.c4`/`views.c4` already model `factoryOrchestrator -> factoryStateStore`; `.gitleaks.toml` has no allowlist for `tests/*.tftest.hcl`; `scripts/encryption-posture-ledger.json` already classifies all used TF types in `non_store_types` and ledgers the PostgREST connection; `apps/factory-orchestrator/infra/README.md` absent; `main.tf` pins `required_version = ">= 1.7"`; `.pr-plan-skip` excludes `plan` while `validate` runs `fmt`/`validate`/`test`/`main.test.sh` — **all confirm**.

## Research Reconciliation — Spec vs. Codebase

| Brief / Spec Claim | Verified Codebase Reality | Plan Response |
|---|---|---|
| Brief mentions `scripts/test-infra-privileged-tier-census.sh` | Actual path is `tests/scripts/test-infra-privileged-tier-census.sh` | Cite and run `tests/scripts/test-infra-privileged-tier-census.sh` in verification gates. |
| Brief mentions `scripts/lint-encryption-posture.sh` | Actual script is `scripts/lint-encryption-posture.py` (unit test is `scripts/lint-encryption-posture.test.sh`) | Cite and run `python3 scripts/lint-encryption-posture.py --repo-sweep` in verification gates. |
| Brief mentions `README.md` in `apps/factory-orchestrator/infra/` | No `apps/factory-orchestrator/infra/README.md` exists; canonical README is `apps/factory-orchestrator/README.md` | Update `apps/factory-orchestrator/README.md` (`Directory Layout`, `Scripts & Verification`, `Environment Variables`, and `Gate 2 Staging Terraform v5 Root` sections). |
| Brief asks whether `data "doppler_secrets"` or TF variables + validation is cleanest | `data "doppler_secrets"` dumps all ~100+ `soleur/dev` secrets into R2 state, violates `DATA_TYPES = set()`, and skips offline `variable` `validation {}` | CTO T1 selects targeted no-default `nullable = false` TF variables (`factory_supabase_url` + `factory_supabase_service_role_key`) with strict positive dev-ref pin + canonical regex + `.tftest.hcl` runtime tests. |

## Open Code-Review Overlap

None — verified via two-stage `gh issue list --label code-review --state open --json number,title,body --limit 200` + standalone `jq --arg` across all planned file paths (`variables.tf`, `worker.tf`, `access.tf`, `main.test.sh`, `tests/supabase-pin.tftest.hcl`, `README.md`, `encryption-posture-ledger.json`) on 2026-12-16 (zero matches).

## Problem Statement

PR `#14260` landed the offline Gate 3 runtime persistence layer (`migrations/204`–`206`, `supabase-run-repo.ts`, `cf-runtime.ts`, and `live-staging-dr-drill.ts`) while intentionally deferring `FACTORY_SUPABASE_URL` and `FACTORY_SUPABASE_SERVICE_ROLE_KEY` from `apps/factory-orchestrator/infra/` (PR `#14260` CTO T3). As a result:

1. `cloudflare_workers_script.factory_orchestrator` (`worker.tf`) has no bindings for `FACTORY_SUPABASE_URL` or `FACTORY_SUPABASE_SERVICE_ROLE_KEY`, causing `cf-runtime.ts` to fail closed (`503 run_repo_not_configured`) on workflow execution and `/v1/privacy/tenants/:id/erase`.
2. Doppler `soleur/dev_factory_staging` (`access.tf`) has no `FACTORY_SUPABASE_URL` or `FACTORY_SUPABASE_SERVICE_ROLE_KEY` entries, blocking `live-staging-dr-drill.ts --live` from running end-to-end against dev Supabase once Gate 3 staging reconciliation is authorized.
3. `apps/factory-orchestrator/infra/` lacks both Terraform-native anti-prod-ref validation (`ADR-023` / `hr-dev-prd-distinct-supabase-projects`) and offline runtime + static AST/mutation guards proving that production Supabase refs (`ifsccnjhymdmidffkzhl`, `pigsfuxruiopinouvjwy`) and `api.soleur.ai` can never be bound to the staging Worker or mirrored into `dev_factory_staging`.

## Proposed Solution

Wire `FACTORY_SUPABASE_URL` and `FACTORY_SUPABASE_SERVICE_ROLE_KEY` into `apps/factory-orchestrator/infra/` using Option B (two no-default, `nullable = false` root variables reusing existing `soleur/dev` credentials) with layered defense-in-depth:

1. **Terraform HCL (`variables.tf`, `worker.tf`, `access.tf`):**
   - Declare `variable "factory_supabase_url"` (`type = string`, `nullable = false`, non-sensitive) with two self-contained single-line `validation {}` blocks: canonical regex `^https://[a-z0-9]{20}\.supabase\.co$` and positive dev pin `== "https://mlwiodleouzwniehynfz.supabase.co"`.
   - Declare `variable "factory_supabase_service_role_key"` (`type = string`, `sensitive = true`, `nullable = false`) with a single-line `validation {}` block requiring `length >= 32` and printable non-whitespace ASCII (`^[!-~]+$`).
   - Bind `FACTORY_SUPABASE_URL` (`plain_text`) and `FACTORY_SUPABASE_SERVICE_ROLE_KEY` (`secret_text`) on `cloudflare_workers_script.factory_orchestrator` only (never `factory_dispatch_sink`, never `outputs.tf`).
   - Mirror both into `doppler_config.factory_staging` (`dev_factory_staging`) with literal `project = "soleur"` (`G7c` compliant), no `visibility`, and no `lifecycle.ignore_changes`.
2. **Offline Terraform Runtime Verification (`tests/supabase-pin.tftest.hcl`):**
   - Create a credential-free `terraform test` suite (`mock_provider` for `cloudflare`, `doppler`, `random`; `command = plan`; gitleaks-safe synthesized fixtures; all 5 root variables explicitly set) asserting 3 positive arms (`sb_secret_...`, `eyJ...`, 32-char boundary + `if b.name == ...`-filtered resource/binding checks) and 21 negative `expect_failures` arms (15 URL cases + 6 key cases).
3. **Closed-Set HCL AST & Mutation Guard (`main.test.sh`):**
   - Assert `tests/supabase-pin.tftest.hcl` exists and run `terraform test -no-color` inside an ambient-`TF_VAR_*`/`TF_CLI_ARGS*`/token-scrubbed subshell (when `--guard-only` is unset), failing closed unless stdout matches `^Success![[:space:]]+[1-9][0-9]*[[:space:]]+passed,[[:space:]]+0[[:space:]]+failed\.$`.
   - Add split-literal prod Supabase refs and `api.soleur.ai` to `FORBIDDEN_PROD_STRINGS`; add full `variable` AST & unordered `tuple(norm(lex(...)))` `validation {}` verification + `seen_variables` floor; harden `factory_orchestrator.bindings` (`NonLiteral` fail-closed, no duplicate binding names, zero sensitive refs in `plain_text`); enforce unconditional `access.tf` `doppler_secret` attribute/lifecycle/admin-token-exfil guards + floors; add negative mutation self-tests `M42..M68` (preserving all existing `M1..M41` and `M23`).
4. **Ledger & Documentation Parity (`scripts/encryption-posture-ledger.json`, `apps/factory-orchestrator/README.md`):**
   - Append production HCL `enforced_at` citations (`worker.tf`, `variables.tf`) to `"factory-orchestrator Worker -> Supabase PostgREST (factory_* RPCs)"`.
   - Update `apps/factory-orchestrator/README.md` with env-var names, explicit read-only `soleur/dev` `doppler secrets get` provenance + `dev_factory_staging` branch-inheritance & R2 state disclosure (CLO `L-2`, CPO condition 4, Deepen Pass 1), `tests/supabase-pin.tftest.hcl`, non-brittle `main.test.sh` verification description (no hardcoded mutant count per Plan Review F7), and preserved `PA-42 NOT LIVE` + offline-only honesty boundary (CLO `L-3`).

## Technical Approach

### Architecture

```mermaid
flowchart LR
  DevDoppler["soleur/dev (existing creds, read-only)"] -->|"TF_VAR_factory_supabase_url<br/>TF_VAR_factory_supabase_service_role_key"| TFVars["variables.tf<br/>nullable=false + regex + dev-ref pin<br/>sensitive=true + length>=32 ASCII"]
  TFVars -->|"plain_text + secret_text"| OrchWorker["worker.tf<br/>cloudflare_workers_script.factory_orchestrator"]
  TFVars -->|"literal project='soleur'<br/>no ignore_changes"| StagingDoppler["access.tf<br/>doppler_config.factory_staging<br/>(dev_factory_staging)"]
  OrchWorker -->|"HTTPS PostgREST (redirect: error)"| DevSB["soleur-dev Supabase<br/>mlwiodleouzwniehynfz.supabase.co"]
  StagingDoppler -.->|"env vars for opt-in --live DR drill"| DRDrill["live-staging-dr-drill.ts"]
  TFVars -.->|"blocked at plan + AST + tftest"| ProdSB["FORBIDDEN:<br/>ifsccnjhymdmidffkzhl / pigsfuxruiopinouvjwy / api.soleur.ai"]
```

### Implementation Phases

#### Phase 1: Terraform HCL Wiring (`variables.tf`, `worker.tf`, `access.tf`)

1. **Edit `apps/factory-orchestrator/infra/variables.tf`:**
   - Add `variable "factory_supabase_url"` (`type = string`, `nullable = false`, no `default`, no `sensitive`, zero prod-ref literals in `description` or `error_message`) with two self-contained single-line `validation {}` blocks (no outer parens):
     - `condition     = can(regex("^https://[a-z0-9]{20}\\.supabase\\.co$", var.factory_supabase_url))`
     - `condition     = var.factory_supabase_url == "https://mlwiodleouzwniehynfz.supabase.co"`
   - Add `variable "factory_supabase_service_role_key"` (`type = string`, `sensitive = true`, `nullable = false`, no `default`) with one self-contained single-line `validation {}` block (no outer parens):
     - `condition     = length(var.factory_supabase_service_role_key) >= 32 && can(regex("^[!-~]+$", var.factory_supabase_service_role_key))`
2. **Edit `apps/factory-orchestrator/infra/worker.tf`:**
   - Append two bindings at the end of `cloudflare_workers_script.factory_orchestrator.bindings` (both with trailing commas `},`, preserving all existing anchors for `M36`/`M37`/`M39`):
     - `{ type = "plain_text", name = "FACTORY_SUPABASE_URL", text = var.factory_supabase_url },`
     - `{ type = "secret_text", name = "FACTORY_SUPABASE_SERVICE_ROLE_KEY", text = var.factory_supabase_service_role_key },`
   - Leave `dispatch-sink.tf`, `storage.tf`, `main.tf`, and `outputs.tf` untouched.
3. **Edit `apps/factory-orchestrator/infra/access.tf`:**
   - Append two `doppler_secret` resources after `doppler_secret.privacy_hmac_secret` (preserving all existing anchors for `M38`/`M40`/`M41`):
     - `resource "doppler_secret" "factory_supabase_url"` (`project = "soleur"`, `config = doppler_config.factory_staging.name`, `name = "FACTORY_SUPABASE_URL"`, `value = var.factory_supabase_url`)
     - `resource "doppler_secret" "factory_supabase_service_role_key"` (`project = "soleur"`, `config = doppler_config.factory_staging.name`, `name = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"`, `value = var.factory_supabase_service_role_key`)
   - Omit `visibility` and `lifecycle` blocks (zero `ignore_changes`).

#### Phase 2: Offline Terraform Runtime Validation Suite (`tests/supabase-pin.tftest.hcl`)

1. **Create `apps/factory-orchestrator/infra/tests/supabase-pin.tftest.hcl`:**
   - Declare `mock_provider "cloudflare" {}`, `mock_provider "doppler" {}`, and `mock_provider "random" {}`.
   - Set all 5 root variables explicitly in top-level `variables {}` using gitleaks-verified synthesized fixtures (`cf_factory_api_token = "dummy"`, `doppler_token_tf = "dummy"`, `worker_origin = "https://soleur-factory-orchestrator-staging.soleur.workers.dev"`, `factory_supabase_url = "https://mlwiodleouzwniehynfz.supabase.co"`, `factory_supabase_service_role_key = "stub-test-service-role-fixture-00000000"`). Never lengthen `"dummy"` to `>= 16` chars or write `(secret|token|api_key|password|auth|cred)[:=]` before a `>= 16`-char literal in comments or expressions (zero-entropy `.gitleaks.toml:generic-api-key`).
   - Every `run` block explicitly sets `command = plan` (never `command = apply`, respecting `prevent_destroy = true`).
   - Add 3 positive `run` blocks:
     - `accept_dev_url_and_sb_secret_key` (`"sb_secret_test_fixture_0000000000000000"`, with `assert {}` blocks filtering FIRST on non-sensitive `b.name` via `if b.name == ...` — zero `nonsensitive(...)` calls and zero non-short-circuiting `&&` across `b.text`; verified against `cloudflare 5.30.0` `workers_script/schema.go` and TF `1.10.5` `eval_conditions.go:Unmark()`):
       - `[for b in cloudflare_workers_script.factory_orchestrator.bindings : { type = b.type, text = b.text } if b.name == "FACTORY_SUPABASE_URL"] == [{ type = "plain_text", text = "https://mlwiodleouzwniehynfz.supabase.co" }]`
       - `[for b in cloudflare_workers_script.factory_orchestrator.bindings : b.type if b.name == "FACTORY_SUPABASE_SERVICE_ROLE_KEY"] == ["secret_text"]`
       - `length([for b in cloudflare_workers_script.factory_dispatch_sink.bindings : b.name if strcontains(b.name, "SUPABASE")]) == 0`
       - `doppler_secret.factory_supabase_url` and `doppler_secret.factory_supabase_service_role_key` configured input assertions ONLY (`project == "soleur"`, `config == "dev_factory_staging"`, `name == "FACTORY_SUPABASE_..."`, `value == "https://mlwiodleouzwniehynfz.supabase.co"` on URL — never computed-only attrs like `id`/`computed`/`version`).
     - `accept_dev_url_and_jwt_shape_key` (`"eyJ0000000000.eyJ0000000000.0000000000000000"` — segments `< 17` chars, empirically verified 0 gitleaks hits).
     - `accept_dev_url_and_32_char_boundary_key` (`"sb_secret_0000000000000000000000"`).
   - Add 15 negative `factory_supabase_url` `run` blocks (`expect_failures = [var.factory_supabase_url]`): prod web ref (`ifsccnjhymdmidffkzhl`), prod Inngest ref (`pigsfuxruiopinouvjwy`), prod custom domain (`api.soleur.ai`), arbitrary other 20-char ref (`0123456789abcdefghij`), uppercase ref, `http://` scheme, trailing slash `/`, path+query+fragment, explicit `:443` port, embedded userinfo, subdomain suffix `.evil.com`, prefix/missing-dot `mlwiodleouzwniehynfzXsupabase.co`, trailing FQDN dot `.`, combined leading-space + trailing-`\n` (`" https://mlwiodleouzwniehynfz.supabase.co\n"`), and empty string `""`.
   - Add 6 negative `factory_supabase_service_role_key` `run` blocks (`expect_failures = [var.factory_supabase_service_role_key]`): empty string `""`, 31-char off-by-one, embedded space, trailing `\n`, embedded `\t` control char, and non-ASCII `\u00a0`.
   - Total: `3 + 15 + 6 = 24` runs (`Success! 24 passed, 0 failed.`). Format with `terraform fmt -recursive apps/factory-orchestrator/infra`.

#### Phase 3: Closed-Set HCL Scanner & Negative Mutation Self-Tests (`main.test.sh`)

1. **Edit `apps/factory-orchestrator/infra/main.test.sh`:**
   - **Bash section (`# --- 1. terraform fmt + validate + test ---`):**
     - When `GUARD_ONLY -eq 0` and `terraform` is installed, assert `[[ -f "$INFRA_DIR/tests/supabase-pin.tftest.hcl" ]]` and invoke `terraform test -no-color` safely under `set -euo pipefail` via `|| TF_TEST_RC=$?` inside a scrubbed subshell `(unset "${!TF_VAR_@}" "${!TF_CLI_ARGS@}" CLOUDFLARE_API_TOKEN DOPPLER_TOKEN; terraform test -no-color) 2>&1`, verifying `[[ "$TF_TEST_RC" -eq 0 ]]` AND `grep -qE '^Success![[:space:]]+[1-9][0-9]*[[:space:]]+passed,[[:space:]]+0[[:space:]]+failed\.$' <<<"$TF_TEST_OUT"`. Update the missing-terraform message to `"terraform not installed: fmt/validate/test not run"`. Do **not** add any bash `-lt`/`-le`/`-ge` counter floor over `$pass`/`$fail` (would trip `scripts/guard-vacuity-floor.test.sh` without `PROMOTED_FILES` enrollment).
   - **Python scanner constants & AST checks (declarative dicts per Plan Review F6):**
     - Add split-literal constants `PROD_WEB_SUPABASE_REF = "ifsccnjhym" "dmidffkzhl"` and `PROD_INNGEST_SUPABASE_REF = "pigsfuxrui" "opinouvjwy"` and add both + `"api.soleur.ai"` to `FORBIDDEN_PROD_STRINGS`.
     - Expand `VARIABLES` to `{"cf_factory_api_token", "doppler_token_tf", "worker_origin", "factory_supabase_url", "factory_supabase_service_role_key"}`.
     - Add `variable` block inspection: require `len(labels) == 1`, reject duplicate declarations, track `seen_variables` and assert `seen_variables == VARIABLES` in the floor check, reject any nested block except `validation` (`labels == []`, no nested blocks, exact attrs `{"condition", "error_message"}`, non-empty literal `error_message`), assert `sensitive = true` on `cf_factory_api_token` and `doppler_token_tf`, and pin strictly on the two Supabase variables (leaving `worker_origin`'s `default` and existing vars' omitted `nullable` valid):
       - `factory_supabase_url`: attrs subset of `{"description", "type", "nullable"}` (forbids `default` and `sensitive`), `pinned(vat.get("type", []), "string")`, `pinned(vat.get("nullable", []), "false")`, `len(vblocks) == 2`, and `{tuple(norm(attrs(vb["body"]).get("condition", []))) for vb in vblocks} == {tuple(norm(lex(r'can(regex("^https://[a-z0-9]{20}\\.supabase\\.co$", var.factory_supabase_url))'))), tuple(norm(lex(r'var.factory_supabase_url == "https://mlwiodleouzwniehynfz.supabase.co"')))}` (note `tuple(...)` wrapping avoids `TypeError: unhashable type: 'list'`).
       - `factory_supabase_service_role_key`: attrs subset of `{"description", "type", "sensitive", "nullable"}` (forbids `default`), `pinned(vat.get("type", []), "string")`, `pinned(vat.get("sensitive", []), "true")`, `pinned(vat.get("nullable", []), "false")`, `len(vblocks) == 1`, and `pinned(attrs(vblocks[0]["body"]).get("condition", []), r'length(var.factory_supabase_service_role_key) >= 32 && can(regex("^[!-~]+$", var.factory_supabase_service_role_key))')`.
     - In `cloudflare_workers_script` (`factory_orchestrator`):
       - Fail closed on `NonLiteral` binding `type`/`name`/`jurisdiction` (replace `except NonLiteral: continue` with a violation), reject duplicate binding `name`s, and reject any `plain_text` binding whose `text` expression references any sensitive identifier (`factory_supabase_service_role_key`, `cf_factory_api_token`, `doppler_token_tf`, `random_password`, `client_secret`) (Deepen Pass 1 Finding 3.1).
       - Pin exact count `== 1` each for `FACTORY_SUPABASE_URL` (`exact keys {"type","name","text"}`, `type = "plain_text"`, `text = var.factory_supabase_url`) and `FACTORY_SUPABASE_SERVICE_ROLE_KEY` (`exact keys {"type","name","text"}`, `type = "secret_text"`, `text = var.factory_supabase_service_role_key`).
     - In `doppler_secret`:
       - Enforce unconditionally on EVERY `doppler_secret` resource `set(at.keys()) == {"project", "config", "name", "value"}` (forbids `visibility`), `not blocks(body, "lifecycle")` (forbids `ignore_changes`), literal `project = "soleur"`, `config = doppler_config.factory_staging.name`, and zero references to `doppler_token_tf` or `cf_factory_api_token` in `value` (Deepen Pass 1 Finding 3.2).
       - Add exact-1 pins & floor counters (`seen_supabase_url_doppler_secrets`, `seen_supabase_key_doppler_secrets`) for `factory_supabase_url` and `factory_supabase_service_role_key`.
   - **Negative mutation self-tests (`M42..M68`, keeping all existing `M1..M41` and `M23` intact, using unique `txt.count(old) == 1` anchors, raw strings `r'...'` for `M46`, `terraform fmt`-aligned anchors for `M45..M53`, non-pinned `description` mutations for `M42..M44`, and non-forbidden dummy strings on validation-weakening mutants):**
     - `M42_prod_app_supabase_ref_in_tf`, `M43_prod_inngest_supabase_ref_in_tf`, `M44_prod_api_domain_in_tf`
     - `M45_supabase_url_pin_mutated_to_other_ref`, `M46_supabase_url_regex_validation_weakened`, `M47_supabase_url_pin_validation_dropped`, `M48_supabase_url_default_added`, `M49_supabase_url_nullable_true` (`type        = string\n  nullable    = false` anchor)
     - `M50_supabase_key_not_sensitive` (`sensitive   = true\n  nullable    = false` anchor), `M51_supabase_key_default_added`, `M52_supabase_key_validation_weakened`, `M53_supabase_key_nullable_true`
     - `M54_worker_supabase_url_missing`, `M55_worker_supabase_key_plain_text`, `M56_worker_supabase_key_miswired`, `M57_worker_supabase_key_missing`, `M58_sink_exposes_supabase_key`
     - `M59_doppler_supabase_key_misroute_prd`, `M60_doppler_supabase_url_missing`, `M61_doppler_supabase_key_missing`, `M62_doppler_supabase_key_ignore_changes`, `M63_doppler_supabase_key_visibility_unmasked`
     - `M64_output_leaks_supabase_key` (non-secret output name `supabase_diag` proving `var` ref ban), `M65_data_doppler_secrets_disallowed`, `M66_variable_deleted_floor_check`, `M67_worker_rogue_plain_text_secret_ref`, `M68_doppler_secret_exfil_tf_token`.

#### Phase 4: Encryption Posture Ledger & Documentation Parity

1. **Edit `scripts/encryption-posture-ledger.json`:**
   - On the existing `connections[]` entry `"factory-orchestrator Worker -> Supabase PostgREST (factory_* RPCs)"`, append `; apps/factory-orchestrator/infra/worker.tf (FACTORY_SUPABASE_URL + FACTORY_SUPABASE_SERVICE_ROLE_KEY); apps/factory-orchestrator/infra/variables.tf (factory_supabase_url + factory_supabase_service_role_key validation)` to `enforced_at` (empirically verified against `check_enforced_at_paths`: 5 non-test files, `FAILS: []`; preserve `disclosed_as: "not-publicly-claimed"`, `min_tls_version: "1.2"`, `pqc_kex: "vendor-blocked"`).
2. **Edit `apps/factory-orchestrator/README.md`:**
   - Update `Directory Layout` (`tests/supabase-pin.tftest.hcl`), `Scripts & Verification` (reflect `terraform test` + closed-set HCL guard & negative mutation self-tests without brittle hardcoded mutant count per Plan Review F7), `Environment Variables` (document `FACTORY_SUPABASE_URL` and `FACTORY_SUPABASE_SERVICE_ROLE_KEY`, names only, and align `PRIVACY_HMAC_SECRET` note with PR `#14260`), and `Gate 2 Staging Terraform v5 Root` (document `variables.tf`/`worker.tf`/`access.tf`/`tests/supabase-pin.tftest.hcl`, explicit read-only `doppler secrets get -p soleur -c dev --plain NEXT_PUBLIC_SUPABASE_URL` / `SUPABASE_SERVICE_ROLE_KEY` provenance — never `soleur/prd`, opaque `sb_secret_...` vs. legacy JWT `ref`/`role` check note, accurate `dev_factory_staging` branch-config inheritance & rotation-drift disclosure + Gate 3+ dedicated Doppler project note per `ADR-241` D3, R2 Terraform state persistence disclosure per CLO `L-2` and CPO condition 4, and preserved `PA-42 NOT LIVE` / offline-only status per CLO `L-3`).

## Files to Create

- `apps/factory-orchestrator/infra/tests/supabase-pin.tftest.hcl`

## Files to Edit

- `apps/factory-orchestrator/infra/variables.tf`
- `apps/factory-orchestrator/infra/worker.tf`
- `apps/factory-orchestrator/infra/access.tf`
- `apps/factory-orchestrator/infra/main.test.sh`
- `scripts/encryption-posture-ledger.json`
- `apps/factory-orchestrator/README.md`

## Alternative Approaches Considered

| Approach | Why Rejected |
|---|---|
| `data "doppler_secrets"` reading `soleur/dev` (Option A) | Materializes the entire ~100+ secret `soleur/dev` map into R2 `factory-orchestrator/terraform.tfstate` (same state-blast-radius hazard rejected in `apps/web-platform/infra/inngest-betterstack-token.tf` Approach B), breaks `DATA_TYPES = set()`, and skips Terraform's pre-plan `variable` `validation {}` gate (CTO T1). |
| Denylist-only `validation {}` (`!= ifsccnjhymdmidffkzhl && != pigsfuxruiopinouvjwy`) | Weaker than positive dev-ref pinning (accepts unknown Supabase projects) and forces prod ref string literals into `variables.tf`, colliding with `main.test.sh` `FORBIDDEN_PROD_STRINGS` (CTO T2). |
| Conditional HCL `base64decode` JWT `ref`/`role` validation on `factory_supabase_service_role_key` | Bypassed identically by opaque `sb_secret_...` keys, forces realistic HS256 JWT fixtures that fire `.gitleaks.toml:jwt` + `supabase-service-role-jwt`, and creates a brittle ~350-char single-line HCL expression; provenance defense (`soleur/dev` `doppler secrets get`) is the right layer (Deepen Pass 1). |
| Referencing `local.dev_supabase_project_ref` inside `validation {}` | Cross-object references inside variable `validation {}` require Terraform `>= 1.9`, breaking `main.tf`'s `required_version = ">= 1.7"` contract (CTO T2). |
| Mirroring `PROD_SUPABASE_PROJECT_REF` into `access.tf` `dev_factory_staging` | Optional in `live-staging-dr-drill.ts` and embeds a prod project ref literal in `*.tf` (violating `FORBIDDEN_PROD_STRINGS`); positive dev-ref pin in `variables.tf` is strictly stronger (CTO T1). |
| Adding `lifecycle { ignore_changes = [value] }` on `doppler_secret.factory_supabase_*` | Causes silent drift between Cloudflare Worker bindings and `dev_factory_staging` on key rotation, breaking `live-staging-dr-drill.ts` (CTO T1). |

## Infrastructure (IaC)

### Terraform changes

- **Existing Terraform root:** `apps/factory-orchestrator/infra/` (R2 remote state backend already configured in `main.tf`: bucket `soleur-terraform-state`, key `factory-orchestrator/terraform.tfstate`, literal Soleur account endpoint `https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com`). Zero new Terraform roots created.
- **Files modified / created:**
  - `apps/factory-orchestrator/infra/variables.tf` — adds two no-default, `nullable = false` root variables (`factory_supabase_url` non-sensitive with two self-contained single-line `validation {}` blocks; `factory_supabase_service_role_key` `sensitive = true` with one single-line length + printable-ASCII `validation {}` block; zero `local.*` references inside `validation {}` to preserve `required_version = ">= 1.7"`).
  - `apps/factory-orchestrator/infra/worker.tf` — adds `FACTORY_SUPABASE_URL` (`plain_text`, `var.factory_supabase_url`) and `FACTORY_SUPABASE_SERVICE_ROLE_KEY` (`secret_text`, `var.factory_supabase_service_role_key`) to `cloudflare_workers_script.factory_orchestrator.bindings` only (`factory_dispatch_sink` and `outputs.tf` stay untouched).
  - `apps/factory-orchestrator/infra/access.tf` — adds `doppler_secret.factory_supabase_url` (`FACTORY_SUPABASE_URL`) and `doppler_secret.factory_supabase_service_role_key` (`FACTORY_SUPABASE_SERVICE_ROLE_KEY`) targeting literal `project = "soleur"` and `config = doppler_config.factory_staging.name` (`dev_factory_staging`), matching all 10 existing siblings (no `visibility`, no `lifecycle.ignore_changes`).
  - `apps/factory-orchestrator/infra/tests/supabase-pin.tftest.hcl` (new) — offline `terraform test` suite (`command = plan`, `mock_provider` for `cloudflare`, `doppler`, `random`; zero `override_resource` needed) exercising 3 positive runs and 21 negative `expect_failures` runs against prod refs, custom domains, malformed URLs, and weak/whitespace keys.
  - `apps/factory-orchestrator/infra/main.test.sh` — extends the closed-set HCL AST guard (`VARIABLES`, `FORBIDDEN_PROD_STRINGS`, variable `validation {}` + `nullable = false` AST check, fail-closed `worker.tf` bindings + `plain_text` secret-ref ban, unconditional `access.tf` `doppler_secret` pin + admin-token exfil ban + floors, scrubbed `terraform test` execution) and adds negative mutation self-tests `M42..M68`.
- **Required providers & locked versions (`.terraform.lock.hcl`, unchanged):**
  - `cloudflare/cloudflare` `~> 5.30` (locked `5.30.0`)
  - `DopplerHQ/doppler` `~> 1.21` (locked `1.24.0`)
  - `hashicorp/random` `~> 3.6` (locked `3.9.1`)
  - Terraform CLI: `required_version = ">= 1.7"`, CI `.github/workflows/infra-validation.yml` pinned `1.10.5`
- **Input variables & credential source (reuses existing `soleur/dev` Supabase project `mlwiodleouzwniehynfz` credentials; zero net-new credential minting per `hr-tf-variable-no-operator-mint-default`):**
  - `TF_VAR_factory_supabase_url` (non-sensitive, no default, `nullable = false`) — sourced via read-only Doppler service token read from `soleur/dev` `NEXT_PUBLIC_SUPABASE_URL` (`https://mlwiodleouzwniehynfz.supabase.co`).
  - `TF_VAR_factory_supabase_service_role_key` (`sensitive = true`, no default, `nullable = false`) — sourced via read-only Doppler service token read from `soleur/dev` `SUPABASE_SERVICE_ROLE_KEY` (never printed in plan output or exported in `outputs.tf`).
  - Existing root credentials (`TF_VAR_cf_factory_api_token`, `TF_VAR_doppler_token_tf`) unchanged.

### Apply path

- **PR scope (strictly offline):** This PR adds HCL declarations, offline `terraform test` fixtures, static AST/mutation guards (`main.test.sh`), ledger `enforced_at` citations, and `README.md` documentation only. Zero live Cloudflare, Doppler, or Supabase API calls execute during this PR, and `.pr-plan-skip` continues to exclude this root from CI PR `plan` runs while CI `validate` runs `terraform fmt -check -recursive`, `terraform validate`, `terraform test`, and `bash main.test.sh`.
- **Future Gate 3 reconciliation path (serverless in-place update):** Because this root provisions zero compute hosts, neither host cloud-init, `terraform apply -replace`, nor a host bootstrap script applies. When Gate 3 live staging qualification is scheduled, an attended `terraform apply` gated by explicit per-command approval (`hr-menu-option-ack-not-prod-write-auth`) updates `cloudflare_workers_script.factory_orchestrator` in place with the two bindings and performs pure additive creates for `doppler_secret.factory_supabase_url` and `doppler_secret.factory_supabase_service_role_key` in `soleur/dev_factory_staging`.
- **Downtime & blast radius:** Zero downtime (Cloudflare Workers script version updates are atomic per request; SQLite Durable Object namespaces `MainGuardDOEntrypoint` / `CallbackInboxDOEntrypoint` and R2 bucket `soleur-factory-artifacts-staging-eu` remain intact under `prevent_destroy = true`). Blast radius is confined to staging Worker `soleur-factory-orchestrator-staging` and Doppler branch config `soleur/dev_factory_staging` (isolated from `soleur/prd` / `prd_terraform`); `factory_dispatch_sink`, `soleur/prd`, `apps/web-platform/infra/`, and `Soleur Keyward` are untouched.

### Host fan-out

None — serverless root. `apps/factory-orchestrator/infra/` declares zero `hcloud_server` resources and zero `terraform_data` SSH provisioners, and this plan makes zero edits under `apps/web-platform/infra/`. No fleet host (`web-1`, `web-2`, `inngest`, `git-data`, `registry`, `bastion`) requires `twin`, `role-only`, or `birth-covered` classification.

### Distinctness / drift safeguards

- **`dev != prd` positive pin + canonical origin regex (`hr-dev-prd-distinct-supabase-projects`, ADR-023):** `variable "factory_supabase_url"` enforces two self-contained `validation {}` blocks: (1) canonical origin regex `^https://[a-z0-9]{20}\.supabase\.co$` (blocking paths, ports, trailing dots/slashes, subdomain-suffix spoofs, and custom domains such as `api.soleur.ai`), and (2) exact positive equality pin `== "https://mlwiodleouzwniehynfz.supabase.co"` (`soleur-dev`), refusing both production Supabase project refs (`ifsccnjhymdmidffkzhl` `soleur-web-platform`, `pigsfuxruiopinouvjwy` `soleur-inngest-prd`) and any other non-dev ref before provider planning begins. `variable "factory_supabase_service_role_key"` enforces `length >= 32` and printable non-whitespace ASCII (`^[!-~]+$`) with `sensitive = true` and `nullable = false` (redacted on validation error and plan diff).
- **Static AST & Tier-B census enforcement:** `main.test.sh` enforces `FORBIDDEN_PROD_STRINGS` (adding both prod Supabase refs and `api.soleur.ai`), closed-set `VARIABLES` + `validation {}` + `nullable = false` AST equality, fail-closed `factory_orchestrator` bindings + `plain_text` secret-ref ban, zero Supabase bindings on `factory_dispatch_sink` (`SINK_BINDINGS_PINNED`), zero secret/var outputs in `outputs.tf`, and literal `project = "soleur"` + `config = doppler_config.factory_staging.name` + zero admin-token exfiltration on `doppler_secret` resources. `tests/scripts/test-infra-privileged-tier-census.sh` G6/G7c/G7k/G8 stay green because `project = "soleur"` satisfies `G7_PLAIN_PROJECT` and touches none of the narrow Tier-B D11 projects.
- **Lifecycle & drift prevention:** `lifecycle { prevent_destroy = true }` remains enforced on `cloudflare_workers_script.factory_orchestrator` and `cloudflare_r2_bucket.factory_artifact_store_eu`. Zero `lifecycle { ignore_changes = ... }` blocks are placed on any `doppler_secret` resource (statically enforced unconditionally by `main.test.sh`), preventing silent desync between `dev_factory_staging` and the Worker bindings on key rotation.
- **State-storage blast radius:** Only the two scoped dev Supabase values (`FACTORY_SUPABASE_URL` and `FACTORY_SUPABASE_SERVICE_ROLE_KEY`) enter `factory-orchestrator/terraform.tfstate` in the Soleur account's encrypted R2 state bucket (`soleur-terraform-state`, SSE-AES-256 at rest, TLS in transit); `DATA_TYPES = set()` precludes bulk `data "doppler_secrets"` materialization of the ~100+ `soleur/dev` secret map.

### Vendor-tier reality check

- **Cloudflare Workers (`plain_text` / `secret_text` bindings):** Cloudflare Workers permits up to 128 environment variables/secrets per script (max 5 KiB per value) on both Free and Workers Paid plans. Adding 1 `plain_text` + 1 `secret_text` binding brings `soleur-factory-orchestrator-staging` to 16 total bindings (3 `plain_text`, 8 `secret_text`, 2 DO, 1 Workflow, 1 R2, 1 Queue) — well below the 128-binding ceiling and 5 KiB value limit; no paid-tier gate is required.
- **Doppler (`soleur/dev_factory_staging` branch config):** The `dev_factory_staging` branch config under `soleur/dev` is already live (Gate 2 PR `#14213`). Adding 2 `doppler_secret` entries raises the config from 10 to 12 managed secrets; omitting `visibility` avoids plan-tier attribute drift, and no new Doppler project, environment, or paid tier upgrade is required.
- **Supabase (`soleur-dev`, ref `mlwiodleouzwniehynfz`):** Reuses the existing dev Free-tier Supabase project (already carrying migrations `204`–`206`); creates zero new Supabase projects and does not consume an additional Free-tier project slot.
- *Pricing note:* Provider tier limits reflect known documentation; verify current limits at the Cloudflare, Doppler, and Supabase pricing pages before capacity or budget decisions.

## Architecture Decision (ADR/C4)

### ADR

No new ADR or ADR amendment is required: this slice directly implements the existing decisions in `ADR-023` (dev/prd Supabase project isolation), `ADR-344` (`status: adopting`, Gate 3 staging DR qualification), `ADR-140` (encryption posture ledger), `ADR-166` (honesty boundary), and `ADR-241` D3/D11 (Tier-B Doppler isolation & census `G7_PLAIN_PROJECT`).

### C4 views

No C4 edit required (verified by reading all three model files in full — `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}` — and running `bash plugins/soleur/test/c4-count-parity.test.sh` -> `Passed: 13, Failed: 0, ALL TESTS PASSED`):

- **External human actors:** None added or changed (`founder` already modeled in `model.c4`).
- **External systems / vendors:** `cloudflare`, `doppler`, and `platform.infra.supabase` are already modeled in `model.c4` and included in `views.c4`.
- **Containers / data stores:** `platform.infra.factoryOrchestrator`, `platform.infra.factoryArtifactStore`, and `platform.infra.factoryStateStore` (with `PA-42 NOT LIVE` staging notes) are already modeled in `model.c4` and rendered in `view containers of platform` (`views.c4`).
- **Actor/container relationships:** `platform.infra.factoryOrchestrator -> platform.infra.factoryStateStore` (`HTTPS PostgREST`, fail-closed `503` when unbound) is already modeled in `model.c4` and rendered in `views.c4`. No counts or cardinalities referenced by `c4-count-parity.test.sh` change.

## User-Brand Impact

- **If this lands broken, the user experiences:** On a loud validation or runtime failure, Terraform `validate` / `test` / `main.test.sh` blocks the config pre-apply and `cf-runtime.ts` fails closed `503 run_repo_not_configured` while `/health` returns `200` (zero customer impact on staging). On a silent anti-prod-ref failure during a future staging apply (**Vector V1**), `live-staging-dr-drill.ts --live` or the staging Worker would execute RLS-bypassing `service_role` writes and `eraseTenantState` deletions against production customer Supabase (`ifsccnjhymdmidffkzhl`, `soleur-web-platform`), corrupting or deleting live founder data.
- **If this leaks, the user's data / workflow is exposed via:**
  - **Vector V1 (prod URL misrouting):** A weakened URL guard binding `ifsccnjhymdmidffkzhl.supabase.co` or `api.soleur.ai` into `worker.tf` / `dev_factory_staging` routes synthetic staging DR drills and `eraseTenantState` calls against production customer Postgres.
  - **Vector V2 (cross-environment key-paste bleed):** Even with `factory_supabase_url` pinned to dev `mlwiodleouzwniehynfz`, passing a production `SUPABASE_SERVICE_ROLE_KEY` into `TF_VAR_factory_supabase_service_role_key` persists a live production RLS-bypassing credential into three lower-trust staging/dev surfaces (`soleur-terraform-state/factory-orchestrator/terraform.tfstate`, staging Worker `soleur-factory-orchestrator-staging`, and Doppler `soleur/dev_factory_staging` under `environment = "dev"`). Empirically evaluated in `deepen-plan` Pass 1: because modern `sb_secret_...` keys are opaque, V2 is defended at the credential-provenance layer via explicit read-only `doppler secrets get -p soleur -c dev` sourcing instructions in `apps/factory-orchestrator/README.md`, `sensitive = true`, `secret_text`, `invocation_logs = false`, and zero `outputs.tf` / `factory_dispatch_sink` / `plain_text` exposure.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** A single cross-environment breach writing or erasing production customer Postgres rows (`#2887` class) or leaking a production `service_role` key into dev/staging surfaces destroys Soleur's core Segment B trust promise before Partner #1.

CPO plan-time sign-off obtained (`requires_cpo_signoff: true`; Product/UX Gate tier `NONE`). At PR review time, `soleur:engineering:review:user-impact-reviewer` MUST be invoked per `plan/SKILL.md` §2.6 Step 3.

## Observability

```yaml
liveness_signal:
  what: "Factory Orchestrator Worker /health readiness metadata plus offline Terraform HCL AST, mutation, and runtime validation gates"
  cadence: "Per-PR and push-to-main via .github/workflows/infra-validation.yml validate matrix; on-demand /health probe"
  alert_target: "PR required check infra-validate-required and main-branch Resend ops email via .github/workflows/infra-validation.yml notify-main-failure"
  configured_in: ".github/workflows/infra-validation.yml (validate + infra-validate-required + notify-main-failure) and apps/factory-orchestrator/worker/scripts/probe-health.ts"

error_reporting:
  destination: "Sentry (structured allowlisted telemetry sink in apps/factory-orchestrator/worker/src/telemetry.ts) and GitHub Actions check annotations / Resend ops email on infra-validation.yml failure"
  fail_loud: "Terraform validation exits non-zero with descriptive error_message before plan/apply; Worker emits run_repo_misconfigured / run_repo_not_configured telemetry and returns HTTP 503 when FACTORY_SUPABASE_* bindings are missing or invalid"

failure_modes:
  - mode: "Production Supabase ref, custom domain api.soleur.ai, or malformed URL supplied to TF_VAR_factory_supabase_url"
    detection: "Terraform variable validation {} fails pre-plan, tests/supabase-pin.tftest.hcl expect_failures verifies runtime rejection, and main.test.sh FORBIDDEN_PROD_STRINGS + AST guard rejects any .tf drift"
    alert_route: "GitHub Actions infra-validate-required check failure and notify-main-failure ops email"
  - mode: "Weak, whitespace-bearing, or non-sensitive FACTORY_SUPABASE_SERVICE_ROLE_KEY or secret leaked to plain_text / dispatch_sink / outputs.tf / dev_factory_staging"
    detection: "Terraform variable validation {} + main.test.sh closed-set HCL scanner and negative mutations M50..M68"
    alert_route: "GitHub Actions infra-validate-required check failure and notify-main-failure ops email"
  - mode: "Doppler dev_factory_staging secret desync (missing secret, prd misroute, or ignore_changes added)"
    detection: "main.test.sh access.tf doppler_secret floor & AST pin (M59..M63, M68) plus tests/scripts/test-infra-privileged-tier-census.sh G7c"
    alert_route: "GitHub Actions infra-validate-required and test workflow failures"
  - mode: "Worker deployed without valid Supabase bindings at runtime"
    detection: "cf-runtime.ts resolveSupabaseRunRepo emits run_repo_misconfigured / run_repo_not_configured telemetry and fails closed 503 on workflow execution and /v1/privacy/tenants/:id/erase"
    alert_route: "Sentry structured alert + non-200 failure in opt-in live-staging-dr-drill.ts --live"

logs:
  where: "Cloudflare Workers Logs (observability.logs.enabled = true, invocation_logs = false in apps/factory-orchestrator/infra/worker.tf) and GitHub Actions infra-validation.yml job logs"
  retention: "Cloudflare Workers Logs default retention (7 days on Workers Paid; invocation_logs = false ensures zero request bodies, headers, or bearer keys are logged) and GitHub Actions 90-day log retention"

discoverability_test:
  command: node apps/factory-orchestrator/worker/scripts/probe-health.ts
  expected_output: "ok"
```

## Encryption Posture

```yaml
at_rest:
  - store: "r2.terraform_state_backend (soleur-terraform-state / factory-orchestrator/terraform.tfstate)"
    mechanism: "provider-managed:AICPA SOC 2 Type II (Cloudflare R2 AES-256-GCM)"
    evidence: "apps/factory-orchestrator/infra/main.tf backend s3 + https://www.cloudflare.com/trust-hub/compliance-resources/soc-2/ (retrieved_on: 2026-07-24; ledgered in scripts/encryption-posture-ledger.json)"
    defends_against: "Physical-media compromise of Cloudflare R2 disks storing factory-orchestrator/terraform.tfstate (which holds the two scoped dev Supabase inputs alongside staging random_password secrets)"
    does_not_defend: "A leaked TF_STATE_AWS_* / CF_API_TOKEN_R2_SOLEUR key reading R2 state, an accidental production service-role key passed into TF_VAR_factory_supabase_service_role_key, or unversioned R2 overwrite (#7992)"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:R2 server-side encryption settings are Cloudflare-managed without a customer-facing live encryption toggle API"
  - store: "doppler_secret.factory_supabase_service_role_key (soleur/dev_factory_staging)"
    mechanism: "provider-managed:AICPA SOC 2 Type II (Doppler AES-256-GCM envelope encryption)"
    evidence: "apps/factory-orchestrator/infra/access.tf resource doppler_secret.factory_supabase_service_role_key + https://trust.doppler.com/ (retrieved_on: 2026-07-24; vendor DPA AUTO in knowledge-base/legal/compliance-posture.md)"
    defends_against: "Unauthorized physical or storage-layer reads of staging Doppler secret values at rest"
    does_not_defend: "Any token with read access to soleur/dev_factory_staging or soleur workplace admin token var.doppler_token_tf, or an accidental production key written into dev_factory_staging"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:Doppler storage encryption is provider-managed without a customer-facing live inspection endpoint"
in_transit:
  - connection: "factory-orchestrator Worker -> Supabase PostgREST (factory_* RPCs)"
    enforced_at: "apps/factory-orchestrator/worker/src/supabase-run-repo.ts (SupabasePostgrestRunStateRepository); apps/factory-orchestrator/worker/src/cf-runtime.ts (resolveSupabaseRunRepo); apps/web-platform/supabase/migrations/204_factory_orchestrator_state.sql; apps/factory-orchestrator/infra/worker.tf (FACTORY_SUPABASE_URL + FACTORY_SUPABASE_SERVICE_ROLE_KEY); apps/factory-orchestrator/infra/variables.tf (factory_supabase_url + factory_supabase_service_role_key validation)"
    tls: "HTTPS / TLS 1.2+ to Supabase PostgREST edge with Bearer service_role auth and redirect: error"
    cert_verification: "on"
    does_not_defend: "A leaked FACTORY_SUPABASE_SERVICE_ROLE_KEY, Supabase edge TLS termination, or classical TLS KEX while Supabase edge lacks ML-KEM (vendor-blocked per ADR-343)"
    disclosed_as: "not-publicly-claimed"
```

## Guard Contract

### Guard 1 — Factory Orchestrator Staging Supabase Anti-Prod-Ref & Credential Isolation Guard (`apps/factory-orchestrator/infra/main.test.sh` + `tests/supabase-pin.tftest.hcl`)

**Property.** No Terraform configuration in `apps/factory-orchestrator/infra/` can reference a production Supabase project ref or custom domain, relax the dev-only `factory_supabase_url` pin or `factory_supabase_service_role_key` sensitivity/validation, leak Supabase or provider credentials into `plain_text` bindings, `factory_dispatch_sink`, `outputs.tf`, or `dev_factory_staging`, materialize bulk `data "doppler_secrets"`, or misroute/desync `doppler_secret` mirrors outside `soleur/dev_factory_staging`.

**Assembly.** Structural two-layer chokepoint covering every `*.tf` file under `apps/factory-orchestrator/infra/` (`infra_root.rglob("*")` filtered to `*.tf` plus `extra_names` refusal of `.tf.json`/`.tofu`/`.tofu.json`): (1) `main.test.sh`'s closed-set Python HCL lexer/AST scanner `scan_files()` walks every string token (`FORBIDDEN_PROD_STRINGS`), every top-level `variable` block (`VARIABLES` allowlist, `seen_variables` floor, `nullable = false`, `sensitive`, unordered `tuple(norm(lex(...)))` `validation {}` condition pins), every `data` block (`DATA_TYPES = set()`), every `cloudflare_workers_script` binding list (`factory_orchestrator` fail-closed `NonLiteral` + duplicate-name + `plain_text` secret-ref ban + required Supabase pins; `factory_dispatch_sink` `SINK_BINDINGS_PINNED`), every `doppler_secret` block (unconditional `project = "soleur"`, `config = doppler_config.factory_staging.name`, exact attrs, zero `lifecycle`, zero provider-token exfiltration), and every `output` block (`OUTPUTS_PINNED` + `var`/secret ref ban); (2) real Terraform HCL runtime evaluation via `terraform test -no-color` executing `apps/factory-orchestrator/infra/tests/supabase-pin.tftest.hcl` (both invoked by `main.test.sh` in a `TF_VAR_*`/`TF_CLI_ARGS*`-scrubbed subshell asserting `Success! [1-9][0-9]* passed, 0 failed.` and auto-discovered by `.github/workflows/infra-validation.yml`'s `validate` matrix job).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Empty directory passed to `scan_files({})` (`M23_empty_dir_floor`), deleting `variable "factory_supabase_url"` (`M66`), or deleting `tests/supabase-pin.tftest.hcl` — targets guard dispatch & positive-work floor so "0 checked" / "0 passed" never exits 0 | RED |
| 2 | Adding a second unauthorized binding (`FACTORY_SUPABASE_SERVICE_ROLE_KEY` on `factory_dispatch_sink` `M58`, rogue `plain_text` binding referencing `var.factory_supabase_service_role_key` on `factory_orchestrator` `M67`), a `doppler_secret` exfiltrating `var.doppler_token_tf` (`M68`), or a `data "doppler_secrets"` block after compliant declarations (`M65`) — proves the scanner quantifies over EVERY block/binding, never stopping at the first compliant member | RED |
| 3 | Injecting prod web Supabase ref (`ifsccnjhymdmidffkzhl`, `M42`), prod Inngest ref (`pigsfuxruiopinouvjwy`, `M43`), or `api.soleur.ai` (`M44`) into any `*.tf` string literal, OR supplying any of those 3 values to `var.factory_supabase_url` in `tests/supabase-pin.tftest.hcl` | RED |
| 4 | Weakening `factory_supabase_url` validation (changing dev ref pin to another non-forbidden 20-char ref `M45`, relaxing canonical regex `M46`, dropping validation block `M47`, adding `default` `M48`, or setting `nullable = true` `M49`) | RED |
| 5 | Weakening `factory_supabase_service_role_key` security (`sensitive = false` `M50`, adding `default` `M51`, weakening length/ASCII regex `M52`, `nullable = true` `M53`, flipping Worker binding to `plain_text` `M55`, or leaking via `outputs.tf` `M64`) | RED |
| 6 | Misrouting or desyncing Doppler mirror (`config = "prd"` `M59`, deleting `doppler_secret.factory_supabase_*` `M60`/`M61`, adding `lifecycle { ignore_changes = [value] }` `M62`, or adding `visibility = "unmasked"` `M63`) | RED |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Wire dev Supabase staging credentials (FACTORY_SUPABASE_URL, FACTORY_SUPABASE_SERVICE_ROLE_KEY) with strict anti-prod-ref guard into apps/factory-orchestrator/infra/ Terraform root (worker.tf, access.tf, variables.tf, main.test.sh, and README.md/ledger if required) for ADR-344 Gate 3 live staging DR qualification (Ref #14038)." | Phases 1–4 (`variables.tf`, `worker.tf`, `access.tf`, `tests/supabase-pin.tftest.hcl`, `main.test.sh`, `scripts/encryption-posture-ledger.json`, `apps/factory-orchestrator/README.md`) | mapped |
| 2 | "Strictly offline Terraform + guard tests only: zero live terraform apply, zero live Doppler/Cloudflare mutations, keep #14038 OPEN (Ref #14038, never Closes #14038)." | Phase 2–3 offline `terraform validate` / `terraform test` (`mock_provider`, `command = plan`) + `main.test.sh`; frontmatter `closes: []`; AC-6 offline & issue-open invariant | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/factory-orchestrator/infra/variables.tf` | Ask 1: "Wire dev Supabase staging credentials (FACTORY_SUPABASE_URL, FACTORY_SUPABASE_SERVICE_ROLE_KEY) with strict anti-prod-ref guard into apps/factory-orchestrator/infra/ Terraform root (worker.tf, access.tf, variables.tf, main.test.sh, and README.md/ledger if required)" | asked |
| `apps/factory-orchestrator/infra/worker.tf` | Ask 1: "(worker.tf, access.tf, variables.tf, main.test.sh, and README.md/ledger if required)" | asked |
| `apps/factory-orchestrator/infra/access.tf` | Ask 1: "(worker.tf, access.tf, variables.tf, main.test.sh, and README.md/ledger if required)" | asked |
| `apps/factory-orchestrator/infra/main.test.sh` | Ask 1: "(worker.tf, access.tf, variables.tf, main.test.sh, and README.md/ledger if required)" and Ask 2: "Strictly offline Terraform + guard tests only" | asked |
| `apps/factory-orchestrator/infra/tests/supabase-pin.tftest.hcl` | — | inferred — justification: CTO T2/T3 & learning `2026-12-10-keyward-host-review-converged-when-the-bad-state-became-unrepresentable.md` require real Terraform HCL evaluation (`terraform test`, auto-run by `infra-validation.yml`) proving `validation {}` rejects prod refs, custom domains, and malformed inputs offline rather than relying solely on regex/AST self-checks. |
| `scripts/encryption-posture-ledger.json` | Ask 1: "and README.md/ledger if required" | asked |
| `apps/factory-orchestrator/README.md` | Ask 1: "and README.md/ledger if required" | asked |

### Split Assessment

- Subsystems touched: 2 — `apps/factory-orchestrator`, `scripts`
- Planned files: 7 | Estimated changed lines: ~440
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Functional Requirements

- [ ] **AC-1 (`variables.tf` dev Supabase inputs & strict anti-prod-ref guard):** `apps/factory-orchestrator/infra/variables.tf` declares `variable "factory_supabase_url"` (`type = string`, `nullable = false`, no `default`, non-sensitive, two self-contained single-line `validation {}` blocks enforcing `can(regex("^https://[a-z0-9]{20}\\.supabase\\.co$", var.factory_supabase_url))` AND `var.factory_supabase_url == "https://mlwiodleouzwniehynfz.supabase.co"`) and `variable "factory_supabase_service_role_key"` (`type = string`, `sensitive = true`, `nullable = false`, no `default`, one self-contained single-line `validation {}` block enforcing `length(var.factory_supabase_service_role_key) >= 32 && can(regex("^[!-~]+$", var.factory_supabase_service_role_key))`), with zero prod ref literals (`ifsccnjhymdmidffkzhl`, `pigsfuxruiopinouvjwy`, `api.soleur.ai`) anywhere in `apps/factory-orchestrator/infra/*.tf`.
- [ ] **AC-2 (`worker.tf` bindings & sink/output isolation):** `apps/factory-orchestrator/infra/worker.tf` binds `FACTORY_SUPABASE_URL` (`type = "plain_text"`, `text = var.factory_supabase_url`) and `FACTORY_SUPABASE_SERVICE_ROLE_KEY` (`type = "secret_text"`, `text = var.factory_supabase_service_role_key`) on `cloudflare_workers_script.factory_orchestrator` only; `dispatch-sink.tf` (`factory_dispatch_sink`) and `outputs.tf` remain untouched with zero Supabase bindings or secret/var outputs.
- [ ] **AC-3 (`access.tf` Doppler `dev_factory_staging` mirror & G7c compliance):** `apps/factory-orchestrator/infra/access.tf` declares `doppler_secret.factory_supabase_url` (`name = "FACTORY_SUPABASE_URL"`, `value = var.factory_supabase_url`) and `doppler_secret.factory_supabase_service_role_key` (`name = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"`, `value = var.factory_supabase_service_role_key`), both pinning literal `project = "soleur"`, `config = doppler_config.factory_staging.name`, exact attribute set `{"project","config","name","value"}` (no `visibility`), and zero `lifecycle` blocks; `data "doppler_secrets"` remains disallowed (`DATA_TYPES = set()`).
- [ ] **AC-4 (`tests/supabase-pin.tftest.hcl` offline Terraform runtime tests):** `apps/factory-orchestrator/infra/tests/supabase-pin.tftest.hcl` runs credential-free via `terraform test -no-color` (`mock_provider` for `cloudflare`, `doppler`, `random`; every `run` block uses `command = plan`; all 5 root variables declared with gitleaks-safe synthesized fixtures; `if b.name == ...`-filtered assertions with zero `nonsensitive()` calls and configured-input-only `doppler_secret` assertions) passing `Success! 24 passed, 0 failed.` (3 positive runs + 15 URL negative runs + 6 key negative runs).
- [ ] **AC-5 (`main.test.sh` closed-set HCL scanner, scrubbed `terraform test` & mutations `M42..M68`):** `bash apps/factory-orchestrator/infra/main.test.sh` passes `terraform fmt -check -recursive .`, `terraform init -backend=false && terraform validate`, scrubbed-env `terraform test -no-color` (asserting `tests/supabase-pin.tftest.hcl` exists and `^Success![[:space:]]+[1-9][0-9]*[[:space:]]+passed,[[:space:]]+0[[:space:]]+failed\.$`), bundle parity, closed-set HCL scan (including `FORBIDDEN_PROD_STRINGS`, `VARIABLES` + `tuple(norm(lex(...)))` `validation {}` + `nullable = false` + `seen_variables` floor, fail-closed `worker.tf` bindings + `plain_text` secret-ref ban, unconditional `access.tf` `doppler_secret` attrs/lifecycle + provider-token exfil ban + floors), and all negative mutations `M1..M68` + `M23` with `0 failed` (`bash main.test.sh --guard-only` also passes cleanly; zero unpromoted bash `-lt`/`-le`/`-ge` counter floors).
- [ ] **AC-6 (Ledger, README parity, offline-only boundary & `#14038` open):** `scripts/encryption-posture-ledger.json` appends `worker.tf` and `variables.tf` content anchors to `"factory-orchestrator Worker -> Supabase PostgREST (factory_* RPCs)"` `enforced_at` (keeping `disclosed_as: "not-publicly-claimed"`); `apps/factory-orchestrator/README.md` documents `FACTORY_SUPABASE_URL`/`FACTORY_SUPABASE_SERVICE_ROLE_KEY`, read-only `soleur/dev` sourcing commands + opaque key/JWT guidance + `dev_factory_staging` branch-inheritance/rotation-drift & R2 state disclosure (CLO `L-2`, CPO condition 4, Deepen Pass 1), `tests/supabase-pin.tftest.hcl`, non-brittle `main.test.sh` description, and `PA-42 NOT LIVE` + offline-only honesty boundary (CLO `L-3`); zero live `terraform apply` or Doppler/Cloudflare writes occur; zero `docs/legal/*` edits occur; `#14038` stays OPEN (`Ref #14038`, zero auto-close keywords anywhere in PR title, PR body, or commit messages).

### Non-Functional Requirements

- [ ] **NFR-023 / NFR-024 / NFR-041 (Security, Secret Handling & Isolation — `nfr-register.md`):** Zero production Supabase refs in `*.tf`, zero secret values in `outputs.tf` or `plain_text` bindings or `factory_dispatch_sink`, `sensitive = true` + `nullable = false` on `factory_supabase_service_role_key`, `invocation_logs = false` preserved, zero bulk `data "doppler_secrets"` state bloat, zero provider-token exfiltration into `dev_factory_staging`, zero gitleaks hits on `tests/supabase-pin.tftest.hcl`.
- [ ] **NFR-001 / NFR-003 (Observability & CI Drift Detection — `nfr-register.md`):** `node apps/factory-orchestrator/worker/scripts/probe-health.ts` prints JSON containing `"status":"ok"` in `< 1s` without SSH or network; `.github/workflows/infra-validation.yml` auto-runs `terraform fmt`, `terraform validate`, `terraform test`, and `bash main.test.sh`.

### Quality Gates

- [ ] `bash apps/factory-orchestrator/infra/main.test.sh` passes (`0 failed`, including `terraform fmt -check -recursive`, `terraform validate`, `terraform test`, and `M1..M68` + `M23`).
- [ ] `python3 scripts/lint-encryption-posture.py --repo-sweep` exits `0` (`0 unledgered, 0 failing checks`).
- [ ] `bash tests/scripts/test-infra-privileged-tier-census.sh` exits `0` (G6, G7c, G7k, G8 all PASS).
- [ ] `bash scripts/guard-vacuity-floor.test.sh` exits `0` (confirms `main.test.sh` does not trip the floor-bearing census).
- [ ] `bun test apps/factory-orchestrator/worker/` passes (zero Worker regressions).
- [ ] `gitleaks` / secret scan reports `0` leaks on all added/modified files (especially `apps/factory-orchestrator/infra/tests/supabase-pin.tftest.hcl`).
- [ ] `soleur:engineering:review:user-impact-reviewer` invoked at PR review time (`brand_survival_threshold: single-user incident`).

## Domain Review

**Domains relevant:** Engineering, Legal, Product

### Engineering (CTO — Technical Rulings T1–T4)

**Status:** reviewed
**Assessment:** Ruled Option B (two targeted no-default `nullable = false` root variables reusing `soleur/dev` creds; rejected `data "doppler_secrets"` state blast radius), `plain_text` URL + `secret_text` key on `factory_orchestrator` only, literal `project = "soleur"` `doppler_secret` mirrors in `dev_factory_staging` without `ignore_changes`, two self-contained `validation {}` blocks (`required_version = ">= 1.7"` safe) + key length/ASCII validation, `tests/supabase-pin.tftest.hcl` (`command = plan` respecting `prevent_destroy`) + `main.test.sh` `M42..M68`, ledger `enforced_at` + `README.md` update, and zero edits to `test-affected-paths.sh` or C4 diagrams.

### Legal (CLO + Phase 2.7 `soleur:gdpr-gate`)

**Status:** reviewed
**Assessment:** Phase 2.7 `soleur:gdpr-gate` found **0 Critical** findings (`GDPR-Art-9` clear; 0 canonical SQL/auth/API paths matched; advisory Art. 32 R2 state/key-provenance note folded into CLO `L-2`). CLO verdict: **PASS WITH CONDITIONS (`L-1`–`L-5`)** — dev-only positive pin (`L-1`), `sensitive = true` + least privilege + `soleur/dev`-only sourcing provenance and R2 state disclosure in `README.md` (`L-2`), `ADR-166` `PA-42 NOT LIVE` + offline-only honesty boundary (`L-3`), zero `docs/legal/*` edits (`L-4`), and non-blocking forward Gate 3 condition to add Supabase Inc to `article-30-register.md` `PA-42` prior to live customer cutover (`L-5`).

### Product (CPO Plan-Time Sign-Off)

**Status:** reviewed
**Assessment:** Confirmed `Product/UX Gate` tier is **`NONE`** (zero UI surfaces, zero `apps/web-platform/**` / React / copy edits). Approved `brand_survival_threshold: single-user incident` (`requires_cpo_signoff: true`) with all 4 conditions folded into this plan (V1 + V2 named in `## User-Brand Impact`, `soleur:gdpr-gate` executed, `soleur:engineering:review:user-impact-reviewer` required at review time, `soleur/dev` sourcing boundary documented in `README.md`, `#14038` kept OPEN).

## Test Scenarios

### Acceptance Tests (RED phase targets)

1. **`unit` — Valid dev Supabase URL & key accepted (`tests/supabase-pin.tftest.hcl`):**
   - Given `factory_supabase_url = "https://mlwiodleouzwniehynfz.supabase.co"` and a valid `>= 32`-char printable ASCII key (`sb_secret_...`, gitleaks-safe `eyJ...`, or exact 32-char boundary), when `terraform test` runs `command = plan` with `mock_provider`, then all 3 positive runs succeed and `if b.name == ...`-filtered assertions verify `FACTORY_SUPABASE_URL` `plain_text`, `FACTORY_SUPABASE_SERVICE_ROLE_KEY` `secret_text`, `doppler_secret` configured inputs (`project = "soleur"`, `config = "dev_factory_staging"`, `name`), and zero Supabase bindings on `factory_dispatch_sink`.
2. **`unit` — Anti-prod-ref & canonical URL rejection (`tests/supabase-pin.tftest.hcl`):**
   - Given any of the 15 invalid URLs (prod web ref `ifsccnjhymdmidffkzhl`, prod Inngest ref `pigsfuxruiopinouvjwy`, `api.soleur.ai`, arbitrary 20-char ref, uppercase, `http://`, trailing slash, path/query/fragment, `:443`, userinfo, `.evil.com` suffix, prefix bypass, trailing dot, whitespace+newline `" https://mlwiodleouzwniehynfz.supabase.co\n"`, empty), when `terraform test` runs `command = plan`, then every run fails on `var.factory_supabase_url` (`expect_failures = [var.factory_supabase_url]`).
3. **`unit` — Weak/malformed service-role key rejection (`tests/supabase-pin.tftest.hcl`):**
   - Given any of the 6 invalid keys (empty `""`, 31-char off-by-one, embedded space, trailing `\n`, `\t` control char, non-ASCII `\u00a0`), when `terraform test` runs `command = plan`, then every run fails on `var.factory_supabase_service_role_key` (`expect_failures = [var.factory_supabase_service_role_key]`).
4. **`unit` — Closed-set HCL AST & negative mutation battery (`apps/factory-orchestrator/infra/main.test.sh`):**
   - Given the modified `apps/factory-orchestrator/infra/*.tf` files, when `bash apps/factory-orchestrator/infra/main.test.sh` runs, then baseline `scan_files` passes with 0 violations and all negative mutations `M1..M68` + `M23` (empty-dir floor) are caught with their exact expected error substrings.

### Edge Cases & Integration Verification (Offline — for `soleur:qa`)

- **`integration` — Full offline Terraform + guard + census + ledger verification:**
  - `bash apps/factory-orchestrator/infra/main.test.sh` → exits `0`, `0 failed`
  - `bash apps/factory-orchestrator/infra/main.test.sh --guard-only` → exits `0`, `0 failed`
  - `python3 scripts/lint-encryption-posture.py --repo-sweep` → exits `0`, `0 unledgered, 0 failing checks`
  - `bash tests/scripts/test-infra-privileged-tier-census.sh` → exits `0`
  - `bash scripts/guard-vacuity-floor.test.sh` → exits `0`
  - `bun test apps/factory-orchestrator/worker/` → exits `0`
  - `node apps/factory-orchestrator/worker/scripts/probe-health.ts` → exits `0`, prints JSON `{"status":"ok","surface":"factory-orchestrator-gate2","mode":"staging-qualified"}` (contains `"ok"`)
- **`unit` — Ambient `TF_VAR_*` / `TF_CLI_ARGS*` isolation edge case:**
  - Given `TF_VAR_factory_supabase_url=https://invalid.example` exported in the caller's shell, when `bash apps/factory-orchestrator/infra/main.test.sh` runs, then its scrubbed subshell unsets `TF_VAR_*` / `TF_CLI_ARGS*` and `terraform test` still passes cleanly (`Success! 24 passed, 0 failed.`).

## Dependencies, Risks & Sharp Edges

- **User-Brand Impact gate reminder (Phase 2.6 Step 4):** A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. Keep all 4 required bullets concrete and non-empty.
- **Gitleaks zero-entropy `generic-api-key` hygiene (`tests/supabase-pin.tftest.hcl`):** `.gitleaks.toml` has no allowlist for `apps/factory-orchestrator/infra/tests/*.tftest.hcl` and `generic-api-key` carries no entropy floor. Keep `cf_factory_api_token = "dummy"` and `doppler_token_tf = "dummy"` (`< 16` chars — empirically verified `>= 16` chars on `cf_factory_api_token` fires `generic-api-key`!), use the 6 gitleaks-verified fixtures, avoid `(secret|token|api_key|access_key|auth|password|cred)[:=]` before any `>= 16`-char literal even in comments, and run `gitleaks` before commit.
- **`main.test.sh` Python `tuple(norm(lex(...)))`, raw strings `r'...'`, and `parse_body` single-line `condition` invariant:** `norm()` returns a `list` (unhashable in sets — MUST wrap in `tuple(...)`); `parse_body` breaks on `NL` at `depth == 0` (every `condition` MUST be single-line without outer parens); raw strings `r'...'` are mandatory for both `pinned()`/`lex()` and `M46`'s raw `txt.count(old)` match against `\\.`.
- **`scripts/guard-vacuity-floor.test.sh` compatibility:** Do NOT add a bash `-lt`/`-le`/`-ge` counter floor over `$pass`/`$fail` in `main.test.sh` without enrolling in `PROMOTED_FILES` (`guard-vacuity-floor.test.sh` sweeps `git ls-files '*.test.sh'`).
- **`FORBIDDEN_PROD_STRINGS` zero-prod-literal invariant in `*.tf`:** `main.test.sh` checks every `STR` token across all `*.tf` files (including `description` and `error_message`). Keep all prod Supabase refs and `api.soleur.ai` completely absent from `*.tf`, use split Python strings in `main.test.sh`, mutate non-pinned `description` in `M42..M44`, and keep prod-ref test inputs inside `tests/supabase-pin.tftest.hcl` (not scanned by `base_tf`).
- **`command = plan` only & zero `nonsensitive()` in `.tftest.hcl`:** Never use `command = apply` (`prevent_destroy = true`); never call `nonsensitive(...)` on non-sensitive values or use non-short-circuiting `&&` across `b.text`; assert only configured inputs on `doppler_secret` (never computed-only `id`/`computed`/`version`).
- **`nullable = false` static enforcement:** Do not place `null` in `.tftest.hcl` `expect_failures` (Terraform `1.10.5` vs `1.17.3` nullability diagnostic skew); enforce `nullable = false` statically in `main.test.sh` (`M49`, `M53`) scoped strictly to `factory_supabase_url` and `factory_supabase_service_role_key`.
- **`Ref #14038` auto-close safety:** Never write any auto-close verb near `#14038` in PR title, PR body, commit messages, or docs (`wg-use-closes-n-in-pr-body-not-title-to`).

## References

- Tracking issue (stays OPEN): `#14038` (`Ref #14038`)
- Governing ADRs: `ADR-344`, `ADR-023`, `ADR-100`, `ADR-140`, `ADR-166`, `ADR-241`
- Prior PRs: `#14119` (Gate 2 TF root), `#14213` (staging dispatch sink + R2 lifecycle), `#14236` (EC-4 privacy contract), `#14260` (Gate 3 offline runtime prep)
- Precedents: `apps/web-platform/infra/inngest-betterstack-token.tf` (Approach B), `apps/web-platform/infra/tests/web-hosts-eu-pin.tftest.hcl` (`.tftest.hcl` `mock_provider` pattern), `apps/factory-orchestrator/infra/main.test.sh` & `apps/keyward/infra/main.test.sh` (closed-set HCL guards)
