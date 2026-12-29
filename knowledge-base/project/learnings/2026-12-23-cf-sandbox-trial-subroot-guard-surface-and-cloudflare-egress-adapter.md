---
title: "Arm D Cloudflare Sandbox Trial Sub-Root Guard Surface & Transport-Neutral Egress Adapter"
date: 2026-12-23
category: infrastructure-and-security
module: apps/web-platform/infra/cf-sandbox-trial, apps/web-platform/server/egress-adapters/cloudflare
issue: "#9859"
epic: "#9842"
pr: "#14585"
tags: [cloudflare, sandbox, terraform-subroot, credential-broker, egress-adapter, conformance, ci-guards]
---

# Learning: Arm D Cloudflare Sandbox Trial Sub-Root Guard Surface & Transport-Neutral Egress Adapter

## Problem

Standing up PR 1 for `#9859` (Arm D — 14-day / $50 synthetic Cloudflare Sandbox trial under Epic `#9842` and `ADR-325`) required two coupled surfaces in `jikig-ai/soleur`:

1. A disjoint Terraform sub-root (`apps/web-platform/infra/cf-sandbox-trial/`) with a `workflow_dispatch`-only runner (`.github/workflows/cf-sandbox-trial.yml`) that spends `$0.00` in PR 1 and can never trigger or reach production `apps/web-platform/infra/` state.
2. A transport-neutral Cloudflare outbound HTTPS Worker adapter (`apps/web-platform/server/egress-adapters/cloudflare/`) wired into the shared credential-broker conformance suite (`test/credential-broker/conformance/harness-cloudflare.ts`) without violating Guard 8 (`transport-boundary.test.ts`), `dark-boundary.test.ts`, or AC-B12a (`inject-host-census.test.ts`).

Because the repository enforces strict closed-world structural guards across Terraform sub-roots, GitHub workflows, and the credential broker's dark boundary, adding a fifth Terraform sub-root and a second egress adapter surfaced several coupled invariants that draft-light CI alone does not run until full review or `gh pr ready`.

## Solution

1. **Disjoint Terraform sub-root checklist (all 6 registration surfaces):**
   - Negated path glob `"!apps/web-platform/infra/cf-sandbox-trial/**"` placed *after* `"apps/web-platform/infra/**"` in `.github/workflows/apply-web-platform-infra.yml` `on.push.paths`.
   - Admitted the negated glob in both closed-world alert guards (`apps/web-platform/test/infra/ghcr-blocked-alert.test.sh` and `apps/web-platform/test/infra/web-nic-guard-unpinned-url-alert.test.sh`).
   - Registered `.github/workflows/cf-sandbox-trial.yml` in `scripts/lint-orphan-consumed-workflows.txt` and `LINT_ORPHAN_BATTERY_PATHS` in `scripts/lib/test-relevance-paths.sh`, and added it to `.github/workflows/infra-validation.yml` `on.pull_request.paths` plus an explicit `Terraform validate and test the cf-sandbox-trial root` step (because `infra-validation.yml`'s `detect-changes` collapses nested sub-roots to `apps/web-platform/infra`).
   - Used literal `working-directory: apps/web-platform/infra/cf-sandbox-trial` (not `${{ env.TRIAL_DIR }}`) on every job step running `terraform destroy` to satisfy `terraform-target-parity.test.ts` G2.
   - Used `required_version = ">= 1.7"` (matching CI's Terraform `1.10.5`) and literal main-account R2 endpoint `https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com` with zero mention of the legacy account ID anywhere in `.tf` files (`r2-legacy-endpoint-shrink.test.ts`).
   - Passed `var.instance_type`, `var.max_instances`, and `TRIAL_EXPIRES_AT` through to `wrangler deploy`, installed `wrangler@4.141.0` with `--ignore-scripts`, hashed all `worker/src/*.mjs` files in `triggers_replace`, and verified parity between `main.tf` locals and `worker/src/spend-guard.mjs` inside `worker/test/trial.test.mjs`.

2. **Second egress adapter & conformance harness invariants:**
   - Kept every exported symbol under `server/egress-adapters/cloudflare/` `Cloudflare`/`CLOUDFLARE_`-prefixed and imported only from `@/server/credential-broker/intercept` (single import statement per file so `dark-boundary.test.ts` `KNOWN_REPEATS` stays untouched).
   - Added `"server/egress-adapters/cloudflare/": "@/server/credential-broker/intercept"` to `SANCTIONED` in `test/credential-broker/dark-boundary.test.ts`, extended `oneHeaderNormalizer` and sanctioned-seam assertions in `test/credential-broker/transport-boundary.test.ts`, and removed all literal GitHub hostnames from `infra/cf-sandbox-trial/worker/src/egress-adapter.mjs` so AC-B12a (`inject-host-census.test.ts`) remains green.
   - Removed the test-only `readBody` override and shadow `forwarded*`/`reply` fields from the adapter, driving `harness-cloudflare.ts` through a counting `request.body` getter (executing real `readBoundedStream` on every conformance row) and decoding real `decision.request` / `decision.response` wire objects.
   - Tagged WHATWG-unexpressible rows (`12j` empty authority under `rawAuthority`, `12k` valueless header key under `emptyHeaderKeys`) and verified both fail empirically on the `cloudflare` harness in Guard 9 (`conformance/run.test.ts`).

## Key Insight

1. **Draft-light CI skips full `test-webplat` unit guards.** Always run the full `apps/web-platform/test/credential-broker/` directory (not just `conformance/run.test.ts` and `transport-boundary.test.ts`) whenever adding a new file under `server/egress-adapters/` or `infra/`, because `dark-boundary.test.ts` and `inject-host-census.test.ts` scan `PRODUCTION_TREES` including `infra/` and will only fire on the full suite.
2. **A conformance harness with shadow fields or a `readBody` override tests mocks, not the adapter.** Mirror `harness-iron-proxy.ts` by injecting wire bytes through the real `Request.body` getter and reading back the real `Request`/`Response` objects produced by the adapter.
3. **Adding a nested Terraform sub-root under `apps/web-platform/infra/` is a 6-surface registration** (`apply-web-platform-infra.yml` negation, both `test/infra/*-alert.test.sh` allowlists, `lint-orphan-consumed-workflows.txt`, `test-relevance-paths.sh`, and `infra-validation.yml` `pull_request.paths` + explicit validate step).

## Session Errors

1. **Terraform `required_version = ">= 1.12"` vs CI's Terraform `1.10.5`** — Initial `main.tf` required `>= 1.12`, which failed against CI's pinned `1.10.5`.
   **Prevention:** Check `TERRAFORM_VERSION` in `.github/workflows/infra-validation.yml` before setting `required_version` in any new Terraform root.
2. **Legacy R2 account ID mentioned in a comment tripped `r2-legacy-endpoint-shrink.test.ts`** — Even prose comments naming the legacy account ID fail the shrink-list scanner.
   **Prevention:** Run `bun test plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts` immediately after authoring any new R2 backend block and never cite legacy account IDs in `.tf` files.
3. **ShellCheck SC2155 on `export TF_VAR_trial_control_token="$(node ...)"`** — Combining declaration and command substitution masks exit codes and failed `scripts/lint-workflows.sh`.
   **Prevention:** Always split assignment and `export` across two lines in workflow shell blocks and run `bash scripts/lint-workflows.sh <workflow>` before committing.
4. **WHATWG `URL`/`Headers` mismatches on conformance rows `12j` and `12k`** — Row `12k` (`emptyHeaderNames: ["Host"]`) cannot be represented in WHATWG `Headers`, and row `12j` (`host: ""`) was silently parsed as `host = "repos"` by `new URL("https:///repos/...")`.
   **Prevention:** Explicitly reject unrepresentable `RequestSpec` inputs (like `spec.host === ""`) in adapter harnesses and declare honest `expresses` flags so Guard 9 proves each excluded row fails.
5. **TypeScript narrowing (`TS2339`) on async closure in `harness-cloudflare.ts` and invalid `InjectClass` literal `"write"` in `handler.test.ts`** — `tsc --noEmit` caught both after Vitest passed.
   **Prevention:** Always run `npx tsc --noEmit --incremental false` alongside Vitest whenever editing `.ts` files under `apps/web-platform/`.
6. **Unregistered workflow & test-suite orphans (`lint-bot-statuses` step 9)** — `.github/workflows/cf-sandbox-trial.yml` referenced `main.test.sh` without being registered in `scripts/lint-orphan-consumed-workflows.txt` and `LINT_ORPHAN_BATTERY_PATHS`.
   **Prevention:** Run `bash scripts/lint-orphan-test-suites.sh` locally whenever adding a new `.github/workflows/*.yml` or `*.test.sh`.
7. **Closed sub-root negation allowlists in `ghcr-blocked-alert.test.sh` and `web-nic-guard-unpinned-url-alert.test.sh`** — Adding `!apps/web-platform/infra/cf-sandbox-trial/**` to `apply-web-platform-infra.yml` tripped both closed allowlists in CI `deploy-script-tests-fixed`.
   **Prevention:** When adding a negated glob under `apply-web-platform-infra.yml`, grep `apps/web-platform/test/infra/` for sibling sub-roots (e.g., `lb-staging`) and update every closed-world allowlist before pushing.
8. **`terraform-target-parity.test.ts` G2 failed on `working-directory: ${{ env.TRIAL_DIR }}`** — G2 statically parses literal `working-directory: apps/web-platform/infra/<subroot>` on steps containing `terraform destroy`.
   **Prevention:** Always use a literal `working-directory` on workflow steps running Terraform commands and run `bun test plugins/soleur/test/terraform-target-parity.test.ts -t G2` locally.
9. **Full-suite Vitest guards (`dark-boundary.test.ts` & `inject-host-census.test.ts`) missed until review** — Targeted Vitest runs skipped both files; `dark-boundary.test.ts` failed on unsanctioned `server/egress-adapters/cloudflare/`, and `inject-host-census.test.ts` failed on literal GitHub hostnames in `infra/.../egress-adapter.mjs`.
   **Prevention:** Always run the full `npx vitest run test/credential-broker/ test/egress-adapters/` directory (not just individual files) when touching `server/egress-adapters/` or `infra/`.
10. **Unescaped `${CLOUDFLARE_API_TOKEN:-}` inside HCL heredoc in `main.tf`** — Terraform parsed `${...}` as HCL interpolation instead of shell expansion.
    **Prevention:** Always escape shell `${...}` as `$${...}` inside Terraform heredocs and run `bash main.test.sh` (`terraform fmt`/`validate`/`test`) after every `.tf` edit.
11. **Transient CI flakes in `tenant-integration`** — Postgres `code=57014` teardown timeout on `d01f7605e6` and `Hook timed out in 20000ms` in `tenant-jwt-rls-deny.tenant-isolation.test.ts` on `f1e44073eb` (with all 372 other files green).
    **Prevention:** Inspect the exact failing test file and step log before assuming a branch regression; re-run only after verifying the failure is an unrelated integration timeout.

## Recurring vs One-Off Triage

| # | Item | Recurring? | Disposition |
|---|---|---|---|
| 1 | Terraform `required_version` mismatch (`>= 1.12` vs `1.10.5`) | One-off | Documented in Session Errors |
| 2 | Legacy R2 account ID in `.tf` comment | Recurring (already covered by `r2-legacy-endpoint-shrink.test.ts`) | Covered — fixed inline |
| 3 | ShellCheck SC2155 in workflow shell block | Recurring (already covered by `lint-workflows.sh`) | Covered — fixed inline |
| 4 | WHATWG `URL`/`Headers` mismatches on rows `12j`/`12k` | One-off (new adapter bring-up) | Fixed inline + Guard 9 pinned |
| 5 | `tsc --noEmit` narrowing / literal type errors | Recurring (already covered by `tsc --noEmit`) | Covered — fixed inline |
| 6 | Workflow orphan registration (`lint-orphan-test-suites.sh`) | Recurring (already covered by `lint-bot-statuses`) | Covered — fixed inline |
| 7 | Closed sub-root negation allowlists in `test/infra/*-alert.test.sh` | Recurring (already covered by `deploy-script-tests-fixed`) | Covered — fixed inline |
| 8 | Literal `working-directory` required by `terraform-target-parity` G2 | Recurring (already covered by `test-bun` G2) | Covered — fixed inline |
| 9 | Running full `test/credential-broker/` to catch `dark-boundary` & `inject-host-census` before undrafting | Recurring (already covered by full `test-webplat` on ready) | Covered — fixed inline |
| 10 | HCL heredoc `$${...}` escape | One-off | Fixed inline (`main.test.sh` enforces) |
| 11 | Transient `tenant-integration` 20s hook timeout flake | Recurring (different subsystem — shared dev DB contention) | Out of scope for PR #14585; note only |

## Related

- Plan: `knowledge-base/project/plans/archive/*-2026-12-23-feat-cf-sandbox-trial-9859-plan.md`
- ADR: `knowledge-base/engineering/architecture/decisions/ADR-325-sandbox-provider-architecture-and-agent-substrate.md`
- Issues: `#9859` (Arm D), `#9842` (Sandbox Epic), `#14053` (Workers/R2 Paid status)
- Related learnings: `2026-12-12-cloudflare-worker-redaction-isolation-and-review-fixes.md`, `2026-11-09-an-egress-injector-plan-must-read-the-env-the-rpc-and-the-auth-scheme-before-the-topology.md`
