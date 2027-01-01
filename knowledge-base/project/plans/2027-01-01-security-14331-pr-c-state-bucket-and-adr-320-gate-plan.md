---
title: "security(infra): #14331 PR C — switch Sentry/rundevoo to PR-readable state bucket, add ADR-320 gate, fix stateless-plan gaps, and apply F12 wording"
type: feat
date: 2027-01-01
slug: security-14331-pr-c-state-bucket-and-adr-320-gate
branch: feat-one-shot-14331-pr-c-state-bucket
issue: 14331
priority: p1
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# security(infra): #14331 PR C — switch Sentry/rundevoo to PR-readable state bucket, add ADR-320 gate, fix stateless-plan gaps, and apply F12 wording

Spec lacks valid `lane:` — defaulted to `cross-domain` (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2027-01-01
**Sections enhanced:** Implementation Phases (Phases 1–4), Guard Contracts (Guards 1–4), Research Insights (Verify-the-Negative & Sibling-Suite Audit), Infrastructure (IaC)
**Research agents used:** `Tier-Census & Wire Deepener` (research subagent), `Stateless-Plan & Negative Verifier` (research subagent), plus live mechanical gates (`lint-guard-contract.py`, `lint-infra-no-human-steps.py`, `probe-verb-gate.sh`, `hold-gate-eval.sh`, `technical-ruling-gate.sh`, local `terraform v1.17.3` & `jq 1.8.2` verification)

### Key Improvements
1. **Closed silent HCL fail-open bugs in `G9a`/`G9b` before coding:** Existing `hcl_code_only` (`test-infra-privileged-tier-census.sh:703-728`) silently blanks to EOF on unterminated `/*` comments or heredocs, and `RES_OPEN`/`DATA_OPEN` (`:694,:2124`) miss indented blocks and hyphenated labels. Deepen-plan prescribes a fail-closed `(unterminated, scrubbed)` scrubber + string-brace scrubbing + `^[ \t]*` + `[A-Za-z0-9_-]+` + `.tf.json` parsing + non-symlink `.terraform/` exclusion for local dev.
2. **Prevented `$FIX` control-fixture & exact-floor failures in `test-infra-privileged-tier-census.sh`:** Confirmed `CENSUS_ROWS=68` (`:4237`) checks both live and control (`$FIX`), `MUTANT_FLOOR=383` (`:9504`) is an exact equality check (`-lt` OR `-gt` fails), and `$FIX` (`:4344-5331`) currently lacks `sentry`, `rundevoo-run`, and `data.terraform_remote_state.sentry`. Added exact `$FIX` additions (without `provider "doppler" { doppler_token = var.doppler_token_tf }` to keep `G8d` green).
3. **Hardened `G9c` against YAML comment false-positives and composite-action smuggling:** Verified `cf-sandbox-trial.yml:11` names `SOLEUR_R2_STATE_*` in a comment above environment-less `jobs.dry_run`, confirming `G9c` must scan parsed YAML (`doc`/`j.dump`) rather than raw text, must scan non-loader composite actions (`actions/*/action.yml` != `LOADER_REL`, 0 live hits), and must NOT grant `reusable_caller_covered(j)`.
4. **Verified exact `jq -se` expression for F9 `modules.json` (35/35 edge cases) & prevented mutant-anchor collision:** Avoided `all(. == null)` (which collides with `G2.2-backend-path` in `pr-stateless-plan.test.sh:867`), preserved `pr-plan-inert-tfvars.test.sh` Row 5/6b/6d invariants, and kept `plan_side()` free of variable-targeted redirects (`fixture-relative-assert.test.sh`).
5. **Completed Verify-the-Negative pass (§4.45) across all 5 negative claims and pinned exact line-format anchors:** Confirmed `r2-p4-fence.test.sh:993-997` (`Q1.count`) forbids shrinking `SHARED_COPY_KEYS` in `scripts/r2-state-move.sh`, pinned exact whitespace in `connector-identity.tf:19,35` (`test-bastion-host-replace-gate.sh:1825-1826`), banned `/* */` comments in `r2-soleur-account.tf` (`L1`), and confirmed zero breakage across all 6 tests reading `sentry/README.md`.

### New Considerations Discovered
- `plugins/soleur/test/c4-model-freshness.test.sh` byte-diffs `model.likec4.json` against fresh render — `bash scripts/regenerate-c4-model.sh` must run after editing `model.c4`, preserving `C1`–`C9` anchors.
- `apps/web-platform/infra/sentry/README.md` is scanned by `pr-plan-inert-tfvars.test.sh` Row 6b/6d (not under `knowledge-base/`), so new README prose must not spell `-var-file`, `terraform.tfvars`, `*.auto.tfvars`, or `*.tfvars`.

## Overview

PR C of `#14331` (Ref `#14331`, Ref `#12158`, Ref `#9927`, Ref `#10390`) implements the state-bucket cutover and automated enforcement gate specified by the `#14331` CTO design ruling (`knowledge-base/project/specs/archive/20261229-112706-feat-one-shot-14331-inngest-tokens-out-of-state/cto-ruling-2026-12-28.md` §§1, 6, 7) and the `#14331` CTO F12 ruling (`#14331` comment dated `2026-12-31T13:42:49Z`).

Prerequisites already complete on `main`:
- **PR A (`#14866`, merged `2026-12-30`):** moved `infra-validation.yml` `plan` to stateless comparison (`scripts/pr-stateless-plan.sh`) and both Inngest token relays + keyward preflight onto Tier-B `TF_STATE_AWS_*`.
- **PR B (`#14986`, merged `2026-12-31`):** created the empty `soleur-terraform-state-pr-readable` R2 bucket on the Soleur Cloudflare account (`apps/web-platform/infra/r2-soleur-account.tf`) with `prevent_destroy = true`.
- **Pre-O3 Prep (`#15097`, merged `2027-01-01`):** migrated remaining local Tier-A state readers (`scripts/capture-bastion-host-key.sh`, runbooks, `infra/github/README.md`, `admin-ip-refresh`), added the 3rd state bucket to `r2-luks-header-move.sh` and `r2-cla-evidence-move.sh`, and replaced the hardcoded `infra/rundevoo-run` exclusion with `infra/rundevoo-run/.pr-plan-skip`.
- **O1 (`#15080` + live execution `2027-01-01`):** minted and canaried both new R2 pairs — new Tier-B `TF_STATE_AWS_*` (`f5eadf32`, read/write on `soleur-terraform-state` and `soleur-terraform-state-pr-readable`, now live in `soleur-infra-privileged/prd` and verified by drift run `53145224740`) and new Tier-A `PR_READ_STATE_AWS_*` (`6034323d`, read-only on `soleur-terraform-state-pr-readable` only, staged in `soleur-infra-privileged/prd_state_14331`).

This PR executes five tightly coupled workstreams and is paired with **step O2** (state copy + Tier-A swap) in the **same sitting** before merge:

1. **Switch the two PR-planned roots and the web-platform Sentry remote-state reader onto `soleur-terraform-state-pr-readable`:**
   - `apps/web-platform/infra/sentry/main.tf` (backend bucket)
   - `infra/rundevoo-run/main.tf` (backend bucket) and `infra/rundevoo-run/README.md` (backend doc line 12)
   - `apps/web-platform/infra/main.tf` (`data "terraform_remote_state" "sentry"` bucket)
   - `plugins/soleur/test/r2-state-move.test.sh` (widen Guard 3's Soleur-host backend wire check to `{"soleur-terraform-state", "soleur-terraform-state-pr-readable"}` so all 13 roots remain host-pinned without modifying `scripts/r2-state-move.sh`)
2. **Add the ADR-320 decision 4 automated gate and flip ADR-320 status to `adopting`:**
   - `tests/scripts/test-infra-privileged-tier-census.sh` (registered in `scripts/test-all.sh`, required `test` CI check): widen `G1h` `state_roots` to cover both `soleur-terraform-state` and `soleur-terraform-state-pr-readable`, and add rows `G9a` (exact PR-readable bucket membership + remote-state confinement), `G9b` (closed resource/data allowlist in both PR-readable roots with single-address `sentry_key.bastion_identity` allowance per CTO F12 and refusal of `module`/`.tf.json`/`*override*`), and `G9c` (no workflow job without a literal main-only Tier-B `environment:` may name any Tier-B state credential), with full mutation battery and exact `CENSUS_ROWS`/`FLOOR` bumps.
   - `knowledge-base/engineering/architecture/decisions/ADR-320-terraform-minted-secrets-must-not-land-in-tier-a-readable-state.md`: flip `Status: proposed` → `Status: adopting`, update decision 4 to name the wired gate, and append a dated progress entry.
   - `knowledge-base/engineering/architecture/diagrams/model.c4` and regenerated `model.likec4.json`: update the stale R2 state-bucket description at `model.c4:666`.
3. **Fix all four `scripts/pr-stateless-plan.sh` gaps and add regression/mutation tests in `apps/web-platform/infra/pr-stateless-plan.test.sh`:**
   - `workspace` gap: add `workspace = null` to the generated `data "terraform_remote_state" "sentry"` override block in `prepare_side()`.
   - Ruling F9: parse `.terraform/modules/modules.json` after `terraform init` in `plan_side()` and refuse any `Dir` outside `modules/` (exempting root `Key == "" && Dir == "."` and `.tftest` `Key | startswith("test.")` ONLY when no `Key == "test"` module exists, blocking `module "test"` -> child `module "evil"` spoofing).
   - CQ-1: reword `"via terraform_remote_state"` → `"via remote state"` in `output "bastion_identity_dsn"` `description` inside `apps/web-platform/infra/sentry/connector-identity.tf` so the nested root does not trip `undeclared_state_read` without weakening the closed-list scanner.
   - V-2 (`refuse_import`: add `"or put a longer value on one line"`) and V-3 (`backend_not_local`: also name `override.tf.json` and `*_override.tf.json`).
4. **Apply CTO F12 wording updates:**
   - `apps/web-platform/infra/sentry/connector-identity.tf` (header wording + CQ-1 description fix; keep `sensitive = true` and `slug = "bastion-identity"`).
   - `apps/web-platform/infra/r2-soleur-account.tf` (header wording; keep all 4 `cloudflare_r2_bucket` resource blocks byte-identical).
   - `scripts/encryption-posture-ledger.json` (replace "open" wording in `cloudflare_r2_bucket.terraform_state_pr_readable_soleur` with the settled F12 ruling and update `r2.terraform_state_backend` / `terraform_state_pr_readable_soleur` state-move prose).
5. **Update `apps/web-platform/infra/sentry/README.md` onto Tier-B `TF_STATE_AWS_*`:**
   - Update `## Authentication`, `## Local invocation`, and the local-plan hints so local Terraform commands source `TF_STATE_AWS_ACCESS_KEY_ID` / `TF_STATE_AWS_SECRET_ACCESS_KEY` from `soleur-infra-privileged/prd` and document the post-O2 split (Tier-B writes, Tier-A RO on `soleur-terraform-state-pr-readable` for `sentry-destroy-required`).

**Hard boundaries:**
- Use `Ref #14331` everywhere — **never** an auto-close keyword against `#14331` (O3 revocation, PR D token renames, O4 relays, and PR E host-token rotations remain).
- **Do NOT edit** `knowledge-base/engineering/operations/runbooks/bastion-host.md` or `ADR-327` (owned by sibling draft PR `#15120`, `feat-one-shot-14331-f12-bastion-gate`).
- **Do NOT edit** `scripts/r2-state-pair.sh`, `scripts/r2-state-move.sh`, or `apps/web-platform/infra/variables.tf`.
- **Do NOT merge PR C before step O2 finishes in the same sitting** (enforced both mechanically — `sentry-destroy-required` and `rundevoo-destroy-required` fail with `403` against `soleur-terraform-state-pr-readable` until O2 copies the states and swaps Tier A — and explicitly in `## Operator Holds`).

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform)

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues & PRs (verified live via `gh`):**
  - `#14331`: `OPEN` (`security(infra): move the soleur-inngest/prd Doppler service tokens out of Tier-A-readable web-platform state (ADR-320 decision 3)`).
  - `#15124`: `OPEN` draft PR for this branch (`feat-one-shot-14331-pr-c-state-bucket`).
  - `#15120`: `OPEN` sibling draft PR (`feat-one-shot-14331-f12-bastion-gate`, `files: []` as of `2027-01-01`). Owns `bastion-host.md` and `ADR-327` — disjoint from PR C.
  - Prior merged `#14331` PRs verified: `#14866` (PR A, `2026-12-30`), `#14986` (PR B, `2026-12-31`), `#15097` (pre-O3 prep, `2027-01-01`), `#15080` (O1 helper `r2-state-pair.sh`, `2027-01-01`).
  - `collision-precheck.sh 14331` exited 10 reporting only `#15120` (sibling F12 bastion gate) and `#15124` (this PR); `foreign=none`.
- **Cited files & live state (verified in worktree):**
  - `apps/web-platform/infra/sentry/main.tf:7`, `infra/rundevoo-run/main.tf:4`, and `apps/web-platform/infra/main.tf:95` all currently hold `bucket = "soleur-terraform-state"` on Soleur endpoint `https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com`.
  - `ADR-320` (`knowledge-base/engineering/architecture/decisions/ADR-320-terraform-minted-secrets-must-not-land-in-tier-a-readable-state.md:3`) is `- Status: proposed`.
  - `scripts/pr-stateless-plan.sh:298-300` omits `workspace = null` in the `sentry` override block; empirically reproduced with local Terraform (`v1.17.3`): a `workspace = "evil"` attribute reads `terraform.tfstate.d/evil/terraform.tfstate` (`FROM_EVIL`) without `workspace = null`, and reads the placeholder default (`FROM_DEFAULT`) with `workspace = null`.
  - `scripts/pr-stateless-plan.sh:315-324` runs `terraform init` and checks `.terraform/terraform.tfstate`, with no `.terraform/modules/modules.json` check yet. Empirically verified `modules.json` output: `module "test"` -> child `module "evil"` produces `Key: "test.evil"` alongside `Key: "test"`, whereas `tests/foo.tftest.hcl` `run "r"` produces `Key: "test.tests.foo.r"` with no `Key: "test"` entry.
  - `apps/web-platform/infra/sentry/connector-identity.tf:33` literally contains `terraform_remote_state` in `output "bastion_identity_dsn"` `description` (the exact CQ-1 trigger).
  - `scripts/pr-stateless-plan.sh:203` (`refuse_import`) lacks `"or put a longer value on one line"` (V-2); line 324 (`backend_not_local`) omits `override.tf.json` and `*_override.tf.json` (V-3).
  - `apps/web-platform/infra/sentry/README.md:272-289` still documents `prd_terraform` `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY`.
  - `infra/rundevoo-run/README.md:12` still names `soleur-terraform-state` (line 28 was already updated by PR `#15097`).
  - `scripts/r2-state-pair.sh` is O1-scoped (`retain`/`canary`/`flip` for Tier-B `TF_STATE_AWS_*`) and needs zero edits for PR C.
  - `plugins/soleur/test/r2-state-move.test.sh` Guard 3 (`WIRE_PY`, lines 2459–2633) currently filters `r[2] == "soleur-terraform-state"` with `FLOOR = 13` and asserts `remote apps/web-platform/infra/main.tf soleur-terraform-state ...` — must widen to `{"soleur-terraform-state", "soleur-terraform-state-pr-readable"}` so PR C stays green while keeping `SOLEUR_HOST` pinned on all 13 roots.
  - `tests/scripts/test-infra-privileged-tier-census.sh:232,778` (`G1h`) currently filters `b == "soleur-terraform-state"` — must include `soleur-terraform-state-pr-readable` so Sentry and rundevoo apply jobs remain Tier-B write-gated.
  - Workflow audit across `.github/workflows/*.yml`: only three jobs name any Tier-B state credential (`apply-git-data-root-key.yml::apply`, `apply-rundevoo-infra.yml::apply`, `cf-sandbox-trial.yml::live_trial`), and all three already declare literal Tier-B main-only environments (`web-platform-infra-apply` or `infra-privileged`).
  - ADR corpus check: ADR-320 and ADR-241 align with every mechanism in this plan; no rejected alternative is proposed.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**
1. Sentry and rundevoo Terraform backends and web-platform's `data.terraform_remote_state.sentry` read/write `soleur-terraform-state-pr-readable` on the Soleur account endpoint.
2. No Terraform root other than `apps/web-platform/infra/sentry` and `infra/rundevoo-run` may use `soleur-terraform-state-pr-readable` as a backend.
3. Neither PR-readable root may declare any `resource` or `data` block outside its closed allowlist (with `sentry_key` allowed only for exact address `sentry_key.bastion_identity`), nor hide resources via `module`, `.tf.json`, or override files.
4. No GitHub Actions job without a literal main-only Tier-B `environment:` may name a Tier-B state credential (`TF_STATE_AWS_*`, `GIT_DATA_ROOT_STATE_AWS_*`, `OLD_TF_STATE_AWS_*`, `SOLEUR_R2_STATE_*`), and every state-writing job on `soleur-terraform-state` or `soleur-terraform-state-pr-readable` declares a Tier-B environment.
5. `scripts/pr-stateless-plan.sh` cannot read a branch-committed state file via a `workspace` attribute on `data.terraform_remote_state.sentry`, refuses any post-`init` module whose `Dir` lies outside `modules/` (without being fooled by `module "test"` -> child `module "evil"`), does not reject `apps/web-platform/infra/sentry` on its output description, and prints V-2/V-3 remedies.
6. Committed documentation, ledger rows, C4 diagram, and ADR-320 accurately reflect the post-F12, post-PR-C posture (`Status: adopting`, Tier-B `TF_STATE_AWS_*` in Sentry README).
7. PR C cannot merge before step O2 copies both states with equal sha256/lineage/serial proof and swaps Tier-A `AWS_*` to `6034323d` in the same sitting.

**Cut List:**
- **New standalone ADR-320 test script + `scripts/test-all.sh` registration** → Properties 2–4 → Already covered by extending `tests/scripts/test-infra-privileged-tier-census.sh` (which already parses every workflow job, every Terraform root, every backend/resource block, and runs in `scripts/test-all.sh` / required `test` CI check). Cut: no second parser or extra `test-all.sh` registration.
- **New O2 wrapper script in repo** → Property 7 → Cut: O2 is a one-time, two-object intra-account copy + Tier-A Doppler swap executed once in the same sitting as PR C using the already-canaried `f5eadf32` and `6034323d` pairs; building and maintaining a dedicated wrapper script for a single two-object copy violates YAGNI and would add post-O3 cleanup debt. Exact SigV4/stdin commands are documented in this plan's O2 verification section and executed under explicit `Operator-authorizes:` per-command goes.
- **Loosening `scripts/pr-stateless-plan.sh` string scanning for CQ-1** → Property 5 → Cut: rewording one description line in `apps/web-platform/infra/sentry/connector-identity.tf` (already edited for F12) solves CQ-1 without weakening `undeclared_state_read`.
- **Re-editing `infra/rundevoo-run/.pr-plan-skip` or `r2-luks-header-move.sh` / `r2-cla-evidence-move.sh`** → Already shipped in PR `#15097` (`git ls-files` confirms `.pr-plan-skip` and `TFSTATE_PR_READABLE_BUCKET` are on `origin/main`). Cut.

### Key File Paths & Existing Guard Constraints

- `apps/web-platform/infra/sentry/main.tf:1-19` — Sentry backend (`bucket = "soleur-terraform-state"` → `"soleur-terraform-state-pr-readable"`).
- `infra/rundevoo-run/main.tf:1-16` — rundevoo backend (`bucket = "soleur-terraform-state"` → `"soleur-terraform-state-pr-readable"`).
- `infra/rundevoo-run/README.md:12` — Backend bucket doc (`soleur-terraform-state` → `soleur-terraform-state-pr-readable`).
- `apps/web-platform/infra/main.tf:87-108` — `data "terraform_remote_state" "sentry"` (`bucket = "soleur-terraform-state"` → `"soleur-terraform-state-pr-readable"`). Note: `apps/web-platform/infra/git-data-root-key.test.sh:305-315` validates `key` only, not `bucket` — stays green.
- `apps/web-platform/infra/sentry/connector-identity.tf:1-36` — F12 header + CQ-1 description; `tests/scripts/test-bastion-host-replace-gate.sh:1747-1827` pins `slug = "bastion-identity"`, `sensitive = true`, and `value = sentry_key.bastion_identity.dsn["public"]` (all preserved verbatim).
- `apps/web-platform/infra/r2-soleur-account.tf:12-15` — F12 header; `apps/web-platform/infra/r2-soleur-account.test.sh` pins all 4 `cloudflare_r2_bucket` blocks (preserved byte-identical).
- `scripts/encryption-posture-ledger.json` (`stores[16]`, `stores[19]`) — F12 wording + PR C state-move wording; verified by `python3 scripts/lint-encryption-posture.py --repo-sweep` and `bash scripts/lint-encryption-posture.test.sh`.
- `apps/web-platform/infra/sentry/README.md:141,272-292,640` — update onto Tier-B `TF_STATE_AWS_*`; do not alter line 5 (`78 sentry_alert rules`) or line 38 (`33 cron monitors`).
- `scripts/pr-stateless-plan.sh:202-205,238-327` — `workspace = null`, F9 `modules.json` check, V-2, V-3. Note: `apps/web-platform/infra/pr-plan-inert-tfvars.test.sh` Row 5 pins exactly 1 line naming `bastion_identity_dsn` and 1 DSN-shaped URL in `scripts/pr-stateless-plan.sh` (preserved).
- `apps/web-platform/infra/pr-stateless-plan.test.sh:371,730-1166` — drop redundant `root != "infra/rundevoo-run"` in `outside_reads` (now covered by `.pr-plan-skip`), add `workspace-sentry`, `module-outside-dir`, `module-test-spoof`, `tftest-module-allowed`, V-2/V-3 assertions, mutants, and exact `MIN_CASES` bump.
- `tests/scripts/test-infra-privileged-tier-census.sh:232,778,1173-1182,4237,9580-9620` — `G1h` `STATE_WRITE_BUCKETS`, new `G9a`/`G9b`/`G9c` ADR-320 gate + mutations + `CENSUS_ROWS` and `FLOOR` bumps.
- `plugins/soleur/test/r2-state-move.test.sh:2459-2635` — Guard 3 `BUCKETS = {"soleur-terraform-state", "soleur-terraform-state-pr-readable"}` + line 2633 update.
- `knowledge-base/engineering/architecture/decisions/ADR-320-terraform-minted-secrets-must-not-land-in-tier-a-readable-state.md` — `Status: adopting` + decision 4 + progress entry.
- `knowledge-base/engineering/architecture/diagrams/model.c4:666` + `model.likec4.json` — update R2 state-bucket description and regenerate via `bash scripts/regenerate-c4-model.sh`.

### Institutional Learnings Applied

- **Guard vacuity & mutation anchoring (`cq-assert-anchor-not-bare-token`, ADR-193):** every new guard row (`G9a`/`G9b`/`G9c`, `workspace-sentry`, F9 `modules.json`) strips comments/heredocs before parsing, fails closed on missing files or unterminated `/*` block comments, pairs exact set identity with cardinality floors, and carries landing-verified RED mutations plus non-canonical must-PASS controls.
- **Fixture dir guard (`fixture-relative-assert.test.sh`):** every new helper in `scripts/pr-stateless-plan.sh` or test suites writing under `$WORK` calls `assert_fixture_dir` before writing.
- **Self-grep-safe ACs:** all grep-based ACs exclude `knowledge-base/project/plans/` and `knowledge-base/project/specs/` or scope to exact files so plan prose never self-matches.
- **Push-apply trigger awareness:** PR C touches `apps/web-platform/infra/main.tf`, `apps/web-platform/infra/r2-soleur-account.tf`, `apps/web-platform/infra/sentry/*`, and `infra/rundevoo-run/*`, so merging PR C triggers `apply-web-platform-infra.yml`, `apply-sentry-infra.yml`, and `apply-rundevoo-infra.yml` (and does NOT trigger `apply-deploy-pipeline-fix.yml` or `registry-host-replace-dispatch.yml`).

## Open Code-Review Overlap

None — queried `gh issue list --label code-review --state open --json number,title,body --limit 200` and searched with `jq` across all planned files (`pr-stateless-plan`, `r2-soleur-account`, `connector-identity`, `encryption-posture-ledger`, `ADR-320`, `sentry/main.tf`, `rundevoo-run/main.tf`, `sentry/README.md`, `test-infra-privileged-tier-census`); zero open matches.

## Problem Statement / Motivation

Today, `soleur/prd_terraform` (`AWS_*`, Tier A, branch-reachable via `secrets.DOPPLER_TOKEN`) still holds read access to `soleur-terraform-state`, which stores `web-platform/terraform.tfstate` containing Terraform-minted credentials (`soleur-inngest/prd` tokens, Redis LUKS passphrase, TLS key) and `factory-orchestrator/terraform.tfstate`. Moving `web-platform/sentry` and `rundevoo-run` onto `soleur-terraform-state-pr-readable` (paired with step O2 copying both states and swapping Tier A to the `6034323d` pair scoped solely to `soleur-terraform-state-pr-readable`) enables step O3 to revoke the old Tier-A pair and close ADR-241 residual R2 permanently. Without the ADR-320 decision 4 automated gate, a future PR could point another root at `soleur-terraform-state-pr-readable`, add a secret-minting resource to Sentry or rundevoo, or expose a Tier-B state credential in a branch job. Separately, four P3/F9 gaps remain in `scripts/pr-stateless-plan.sh` (`workspace` override leak, unverified post-`init` `modules.json` directories, CQ-1 description string collision, V-2/V-3 refusal hints), and CTO F12 wording updates + Sentry README Tier-B migration are due with PR C.

## Proposed Solution & Implementation Phases

### Files to Edit

1. `apps/web-platform/infra/sentry/main.tf` — switch `backend "s3"` bucket to `soleur-terraform-state-pr-readable` and update header comment.
2. `infra/rundevoo-run/main.tf` — switch `backend "s3"` bucket to `soleur-terraform-state-pr-readable` and update header comment.
3. `infra/rundevoo-run/README.md` — update line 12 Backend bucket name to `soleur-terraform-state-pr-readable`.
4. `apps/web-platform/infra/main.tf` — switch `data "terraform_remote_state" "sentry"` bucket to `soleur-terraform-state-pr-readable` and update comment.
5. `apps/web-platform/infra/sentry/connector-identity.tf` — apply CTO F12 header wording and reword `output "bastion_identity_dsn"` `description` to `"via remote state"` (CQ-1); preserve `sensitive = true`, `value`, and `slug = "bastion-identity"`.
6. `apps/web-platform/infra/r2-soleur-account.tf` — apply CTO F12 header wording; preserve all 4 `cloudflare_r2_bucket` blocks unchanged.
7. `scripts/encryption-posture-ledger.json` — update `cloudflare_r2_bucket.terraform_state_pr_readable_soleur` (`stores[19]`) and `r2.terraform_state_backend` (`stores[16]`) with CTO F12 ruling and PR C state-bucket posture.
8. `apps/web-platform/infra/sentry/README.md` — update `## Authentication`, `## Local invocation`, and local-plan instructions onto Tier-B `TF_STATE_AWS_*` (`soleur-infra-privileged/prd`).
9. `scripts/pr-stateless-plan.sh` — add `workspace = null` to `sentry` override block; add post-`init` `.terraform/modules/modules.json` guard (`verdict=module_outside_dir`, root + non-spoofed `test.` exemption); apply V-2 and V-3 refusal text updates.
10. `apps/web-platform/infra/pr-stateless-plan.test.sh` — remove redundant hardcoded `root != "infra/rundevoo-run"`, add `workspace-sentry`, `module-outside-dir`, `module-test-spoof`, `tftest-module-allowed`, V-2/V-3 checks, RED mutants, and bump `MIN_CASES`.
11. `tests/scripts/test-infra-privileged-tier-census.sh` — widen `G1h` `STATE_WRITE_BUCKETS` to include `soleur-terraform-state-pr-readable`; add ADR-320 decision 4 gate (`G9a`, `G9b`, `G9c`) + full mutation battery + exact `CENSUS_ROWS` and `FLOOR` updates.
12. `plugins/soleur/test/r2-state-move.test.sh` — widen Guard 3 `BUCKETS` to `{"soleur-terraform-state", "soleur-terraform-state-pr-readable"}` and update line 2633 remote-state assertion.
13. `knowledge-base/engineering/architecture/decisions/ADR-320-terraform-minted-secrets-must-not-land-in-tier-a-readable-state.md` — flip status to `adopting`, update decision 4, add dated progress entry.
14. `knowledge-base/engineering/architecture/diagrams/model.c4` — update R2 state-bucket description at line 666.
15. `knowledge-base/engineering/architecture/diagrams/model.likec4.json` — regenerate from `model.c4` via `bash scripts/regenerate-c4-model.sh`.

### Files to Create

None.

### Implementation Phases

#### Phase 1: Terraform Backend Switches & F12 / README / Ledger Wording
- Switch `bucket` to `"soleur-terraform-state-pr-readable"` in `apps/web-platform/infra/sentry/main.tf`, `infra/rundevoo-run/main.tf`, and `apps/web-platform/infra/main.tf` (`data.terraform_remote_state.sentry`), updating adjacent comments and `infra/rundevoo-run/README.md:12`.
- Apply CTO F12 wording updates to `apps/web-platform/infra/sentry/connector-identity.tf` (including CQ-1 description rewording `"via remote state"`), `apps/web-platform/infra/r2-soleur-account.tf`, and `scripts/encryption-posture-ledger.json`.
- Update `apps/web-platform/infra/sentry/README.md` onto Tier-B `TF_STATE_AWS_*` (`soleur-infra-privileged/prd`).
- Update `plugins/soleur/test/r2-state-move.test.sh` Guard 3 (`BUCKETS` and line 2633).

##### Research Insights (Phase 1 — Exact Anchors & Verify-the-Negative Results)
- **`apps/web-platform/infra/sentry/connector-identity.tf`:** `tests/scripts/test-bastion-host-replace-gate.sh:1825-1826` (`id_mut`) matches exact substrings `  slug         = "bastion-identity"` (line 19) and `  sensitive   = true` (line 35) with `t.count(a) == 1`. Do NOT reformat whitespace on those lines; only edit the header `#` comments and the `description = "..."` line (`"via remote state"`).
- **`apps/web-platform/infra/r2-soleur-account.tf`:** `apps/web-platform/infra/r2-soleur-account.test.sh:574-598` (`L1` `lexer_keeps_code`) compares `strip_comments` against `raw_code_lines` which strips `#`/`//` only. Use `#` line comments only — never `/* ... */` block comments — and keep all 4 `resource "cloudflare_r2_bucket"` blocks byte-identical.
- **`apps/web-platform/infra/sentry/README.md`:** Verified across all 6 tests reading or referencing this file (`09-s7-markdown.sh`, `sentry-monitors-audit.test.sh:2059-2120` T25, `c4-count-parity.test.sh`, `r2-p4-fence.test.sh:1265`, `sentry-agent-auth-failure-alert-op-contract.test.ts:309-339`, `sentry-git-data-pin-fault-alert-op-contract.test.ts:345-356`): keep `**78 \`sentry_alert\` rules** (78 alert rules total)` (line 5), `**33 cron monitors**` (line 36), `declares **33** of them` (line 363), and the `## Diagnostic rule: \`agent-auth-failure\`` section untouched. Also keep `-var-file`, `terraform.tfvars`, `*.auto.tfvars`, and `*.tfvars` out of `sentry/README.md` (scanned by `pr-plan-inert-tfvars.test.sh` Row 6b/6d).
- **`scripts/encryption-posture-ledger.json` (`stores[16]`, `stores[19]`):** Keep exact schema keys (`STORE_ALLOWED_KEYS`, `AT_REST_ALLOWED_KEYS`), `pqc_status: "symmetric-256-grover-safe"`, `symmetric_key_bits: 256`, `disclosed_as: "not-publicly-claimed"`, non-empty `attestation_url`, `retrieved_on` within `<= today` and `>= today - 365d` (`2026-07-24` and `2026-12-30` are valid), and zero boilerplate phrases (`"provider handles"`, `"the provider handles it"`, `"encrypted by default"`).
- **`plugins/soleur/test/r2-state-move.test.sh` Guard 3 (exact 3 code lines):**
  1. Line `2459`: `BUCKET = "soleur-terraform-state"` → `BUCKETS = {"soleur-terraform-state", "soleur-terraform-state-pr-readable"}`.
  2. Line `2566`: `shared = [r for r in rows if r[2] == BUCKET]` → `shared = [r for r in rows if r[2] in BUCKETS]`.
  3. Line `2633`: update regex bucket token `soleur-terraform-state` → `soleur-terraform-state-pr-readable`.
  Do NOT touch `scripts/r2-state-move.sh` `SHARED_COPY_KEYS` (`r2-p4-fence.test.sh:993-997` `Q1.count` asserts `SHARED_COUNT == 9`), and do NOT add extra assertions unless bumping `print_results 2893` and `R2SM_FLOOR_MIN`.

#### Phase 2: `scripts/pr-stateless-plan.sh` Fixes & Tests (TDD)
- Add RED test cases and mutants in `apps/web-platform/infra/pr-stateless-plan.test.sh` for:
  - `workspace-sentry` (`workspace = "evil"` attempting to read committed `terraform.tfstate.d/evil/terraform.tfstate`) + mutant removing `workspace = null`.
  - `module-outside-dir` (local module outside `modules/`, e.g. `./other/m` and `../../outside`, tested on head and base) + mutant bypassing the `modules.json` check.
  - `module-test-spoof` (`module "test"` -> child `module "evil"` at `../../outside` producing `Key: "test.evil"`).
  - `tftest-module-allowed` (must-PASS non-canonical control: `tests/check.tftest.hcl` referencing `./other/m`, producing `Key: "test.tests.check.r"` with no `Key: "test"`).
  - `modules-json-missing` (dispatch-vacuity mutant where `modules.json` check skips on absent/empty file).
  - V-2 (`put a longer value on one line`) and V-3 (`override.tf.json` and `*_override.tf.json`) refusal text checks.
- Implement the four fixes in `scripts/pr-stateless-plan.sh`:
  - Add `workspace = null` inside the generated `data "terraform_remote_state" "sentry"` override block in `prepare_side()`.
  - Add post-`init` `modules.json` verification in `plan_side()` immediately after the `backend == local` check: require `$dir/.terraform/modules/modules.json` to parse as JSON with `.Modules` array containing `{Key: "", Dir: "."}` and every other entry satisfying EITHER `(.Dir | split("/") | .[0] == "modules" and all(. != "" and . != "." and . != ".."))` OR `((.Key | startswith("test.")) and ($has_test | not))`, failing closed with `verdict=module_outside_dir`.
  - Update `refuse_import` (V-2) and `backend_not_local` (V-3) strings.
- Remove the redundant `root != "infra/rundevoo-run"` hardcode in `outside_reads` (`pr-stateless-plan.test.sh:371`) and update `MIN_CASES`.
- Verify `bash apps/web-platform/infra/pr-stateless-plan.test.sh` (full mode and `--projection-only`) and `bash apps/web-platform/infra/pr-plan-inert-tfvars.test.sh`.

##### Research Insights (Phase 2 — Verified `jq` Expression & Invariant Guardrails)
- **Exact `modules.json` check (verified 35/35 edge cases with `jq-1.8.2`):**
  ```bash
  [[ -f "$dir/.terraform/modules/modules.json" && ! -L "$dir/.terraform/modules/modules.json" ]] \
    && jq -se '
      length == 1 and (.[0] |
        type == "object"
        and (.Modules | type == "array" and length > 0
          and all(type == "object" and (.Key | type == "string") and (.Dir | type == "string"))
          and any(.Key == "" and .Dir == ".")
          and (any(.Key == "test") as $has_test |
            all(
              (.Key == "" and .Dir == ".")
              or (($has_test | not) and (.Key | startswith("test.")))
              or (.Key != "" and (.Dir | split("/") | .[0] == "modules" and all(. != "" and . != "." and . != "..")))
            )
          )
        )
      )
    ' "$dir/.terraform/modules/modules.json" > /dev/null 2>&1
  ```
- **Four non-obvious constraints verified against sibling suites:**
  1. **No `all(. == null)` in new `jq` code:** `pr-stateless-plan.test.sh:867` (`G2.2-backend-path`) mutates `'all(. == null)'` requiring `text.count(old) == 1`. The expression above avoids it completely.
  2. **No `args+=` or non-empty `args=(...)`:** `pr-plan-inert-tfvars.test.sh:385` (Row 5) asserts `args+=` / `args=(...)` occurs exactly once in `scripts/pr-stateless-plan.sh`.
  3. **No new `bastion_identity_dsn` / DSN URL / `-var-file` / `*.tfvars` mentions:** `pr-plan-inert-tfvars.test.sh:398-406,465-495` (Rows 5, 6b, 6d) pins exact counts in raw text (comments included).
  4. **No variable-targeted redirection (`> "$dir/..."`) in `plan_side()`:** `fixture-relative-assert.test.sh` flags redirects to variable paths without `assert_fixture_dir "$dir"`. Redirecting `jq` output to `/dev/null` (literal) stays clean.

#### Phase 3: ADR-320 Decision 4 Gate, `G1h` Widening, ADR-320 Status Flip & C4 Update
- In `tests/scripts/test-infra-privileged-tier-census.sh`:
  - Widen `G1h` `state_roots` to `STATE_WRITE_BUCKETS = {"soleur-terraform-state", "soleur-terraform-state-pr-readable"}`.
  - Add `G9a`, `G9b`, and `G9c` inside `ipt.py`:
    - `G9a`: exact PR-readable backend set `{"apps/web-platform/infra/sentry", "infra/rundevoo-run"}` (scanning `.tf` and `.tf.json` across `infra/` and `apps/*/infra/`, top-level and `modules/`, refusing symlinks/submodules and unterminated `/*` or heredocs) + remote-state confinement on `soleur-terraform-state-pr-readable` to `apps/web-platform/infra` reading `web-platform/sentry/terraform.tfstate`.
    - `G9b`: closed resource/data allowlist inside both PR-readable roots (`sentry`: resources `sentry_alert`, `sentry_cron_monitor`, `sentry_uptime_monitor`, `sentry_project`, plus exact single address `sentry_key.bastion_identity` ONLY; data `sentry_project`, `sentry_project_issue_stream_monitor`; `rundevoo-run`: resources `cloudflare_zone`, `cloudflare_record`, `cloudflare_zone_dnssec`; data empty), refusing any `module` block, `.tf.json`, `*override.tf*`, symlink/submodule, non-`.terraform` subdirectory, or unterminated `/*` block comment / heredoc, with non-vacuity resource floor.
    - `G9c`: no workflow job (across all `.github/workflows/*.yml`, `.yaml`, plus workflow-level `env:`/`secrets:`/`on:` parsed via YAML — never raw text — and non-loader composite actions `actions/*/action.yml` != `LOADER_REL`) without a literal Tier-B main-only `environment:` (`_is_literal_tier_b(j)`, no `reusable_caller_covered` exemption) may name any Tier-B state credential (`TF_STATE_AWS*`, `GIT_DATA_ROOT_STATE_AWS*`, `OLD_TF_STATE_AWS*`, `SOLEUR_R2_STATE*`, case-insensitive).
  - Extend `$FIX` (`:4344-5331`) with minimal compliant `apps/web-platform/infra/sentry/main.tf`, `infra/rundevoo-run/main.tf`, and `data "terraform_remote_state" "sentry"` in `$FIX/tree/apps/web-platform/infra/main.tf`, add the full mutation battery + harness controls (reusing `$T/empty-tf.tsv` and `$T/empty-gh.tsv` for empty-scan dispatch checks), and bump `CENSUS_ROWS` (`68 -> 71`), `MUTANT_FLOOR` (`383 -> exact new count`, exact equality), and `FLOOR` (`973 -> exact new count`).
- Flip `ADR-320` to `Status: adopting`, update decision 4, and add the dated progress entry.
- Update `knowledge-base/engineering/architecture/diagrams/model.c4` line 666 and run `bash scripts/regenerate-c4-model.sh`.

##### Research Insights (Phase 3 — Exact `test-infra-privileged-tier-census.sh` Pitfalls Closed)
- **Strict fail-closed HCL scrubber for `G9a`/`G9b`:** Existing `hcl_code_only` (`:703-706,721-728`) silently blanks to EOF on unterminated `/*` comments or unterminated heredocs, and `RES_OPEN` (`:694`) / `DATA_OPEN` (`:2124`) require column 0 and exclude hyphens (`-`) in HCL labels. `G9a`/`G9b` MUST use a strict `(unterminated_flag, scrubbed)` scrubber (failing closed if `unterminated_flag` is True), string-brace scrubbing (`g7_scrub`-style at `:2335`, since live `sentry/main.tf`, `issue-alerts.tf`, and `rundevoo-run/variables.tf` contain `${...}` inside strings), and patterns `^[ \t]*(?:resource|data)[ \t]+"([A-Za-z0-9_-]+)"[ \t]+"([A-Za-z0-9_-]+)"[ \t]*\{` plus `^[ \t]*module[ \t]+"([A-Za-z0-9_-]+)"[ \t]*\{`.
- **Non-symlink `.terraform/` exemption in `G9b`:** `infra/rundevoo-run/.gitignore:1` ignores `.terraform/`; a local `terraform init` creates `.terraform/` inside either root. `G9b` must skip a non-symlink `.terraform` directory while still rejecting symlinked `.terraform`, any other subdirectory, any symlink anywhere in the root, any `.tf.json`, and any `override.tf*` / `*_override.tf*`.
- **Control fixture `$FIX` safety:** Do NOT add `provider "doppler" { doppler_token = var.doppler_token_tf }` to `$FIX`'s new `sentry/main.tf` or `rundevoo-run/main.tf` (`G8d` `dtf_roots` at `:3032` expects only `apps/web-platform/infra`). Adding `resource "sentry_alert" "fixture" {}` + `resource "sentry_key" "bastion_identity" {}` in `$FIX`'s `sentry/main.tf`, `resource "cloudflare_zone" "rundevoo_run" {}` in `$FIX`'s `rundevoo-run/main.tf`, and `data "terraform_remote_state" "sentry"` in `$FIX`'s `apps/web-platform/infra/main.tf` keeps `H0`, `G4`, `G6o`, `G8d`, and `IPT_TIERB` 100% green and lets `G9a`/`G9b` enforce exact set equality on both live and control with zero `CHECK_GIT` branching.
- **`G9c` YAML-only scan + non-loader composite actions:** `.github/workflows/cf-sandbox-trial.yml:11` names `SOLEUR_R2_STATE_*` in a YAML comment while `jobs.dry_run` (`:57`) has no `environment:`. Scanning parsed YAML (`doc` / `j.dump`) — never raw file text — keeps `dry_run` green while guarding `live_trial`. All 9 non-loader live composite actions have 0 matches for the 4 state-credential prefixes, so scanning `rel.startswith("actions" + os.sep) and rel != LOADER_REL` closes composite-action smuggling cleanly.
- **Exact floors to update together:** `CENSUS_ROWS` (`:4237`, `68 -> 71`), `MUTANT_FLOOR` (`:9504`, `383 -> exact count`, fails on both `-lt` and `-gt`), and `FLOOR` (`:9610`, `973 -> exact count`).

#### Phase 4: Verification & Pre-O2 / O2 Readiness
- Run all affected local suites (`test-infra-privileged-tier-census.sh`, `pr-stateless-plan.test.sh` full + `--projection-only`, `pr-plan-inert-tfvars.test.sh`, `r2-soleur-account.test.sh`, `git-data-root-key.test.sh`, `test-bastion-host-replace-gate.sh`, `lint-encryption-posture.py --repo-sweep`, `lint-encryption-posture.test.sh`, `r2-legacy-endpoint-shrink.test.ts`, `terraform-target-parity.test.ts`, `adr-frontmatter-ordinal-guard.test.ts`, `c4-count-parity.test.sh`, `c4-code-syntax.test.ts`, `c4-render.test.ts`; note `r2-state-move.test.sh` runs in CI if host privacy hook blocks local invocation).
- Run `terraform validate` on `apps/web-platform/infra/sentry`, `infra/rundevoo-run`, and `apps/web-platform/infra` (no backend init required: `-backend=false` in a temp copy or CI `infra-validation.yml`).
- Execute **Step O2** in the same sitting before merging PR C (gated on `## Operator Holds` typed go): pause apply/drift workflows during the state copy + Tier-A swap, re-enable `apply-sentry-infra.yml` and `apply-rundevoo-infra.yml` in Step 5 to re-run `sentry-destroy-required` and `rundevoo-destroy-required` (`0/0/0`), prove pre-merge source ETag immutability and empty merge queue, merge PR C on typed go, then re-enable `scheduled-terraform-drift.yml` and verify all three post-merge push applies (`apply-sentry-infra.yml`, `apply-rundevoo-infra.yml`, `apply-web-platform-infra.yml`) converge `0/0/0`.

## Infrastructure (IaC)

### Terraform changes
- **Modified roots (no new resources, no destroys, no new providers, no new variables):**
  - `apps/web-platform/infra/sentry/main.tf` — `backend "s3" { bucket = "soleur-terraform-state-pr-readable" }` (provider `jianyuan/sentry`, unchanged version pin).
  - `infra/rundevoo-run/main.tf` — `backend "s3" { bucket = "soleur-terraform-state-pr-readable" }` (provider `cloudflare/cloudflare ~> 4.0`, unchanged).
  - `apps/web-platform/infra/main.tf` — `data "terraform_remote_state" "sentry" { config = { bucket = "soleur-terraform-state-pr-readable" } }` (unchanged provider pins).
  - `apps/web-platform/infra/sentry/connector-identity.tf` — comment + output `description` string only (zero resource diff).
  - `apps/web-platform/infra/r2-soleur-account.tf` — comment only (zero resource diff).
- **Sensitive variables:** zero new variables; existing Tier-B `TF_STATE_AWS_*` (`f5eadf32`, already live in `soleur-infra-privileged/prd` from O1) covers both `soleur-terraform-state` and `soleur-terraform-state-pr-readable`.

### Apply path
- **Zero-downtime state-bucket cutover** (backend-pointer cutover only; no compute, database, or container changes):
  1. Step O2 runs **before PR C merges** (in the same sitting, under `Operator-authorizes:` typed goes): pause `apply-sentry-infra.yml`, `apply-rundevoo-infra.yml`, and `scheduled-terraform-drift.yml`; verify 0 in-flight runs and empty merge queue; copy `web-platform/sentry/terraform.tfstate` and `rundevoo-run/terraform.tfstate` from `soleur-terraform-state` to `soleur-terraform-state-pr-readable` on the Soleur R2 endpoint using Tier-B `f5eadf32`; verify identical `sha256`, `lineage`, `serial`, and non-empty `bastion_identity_dsn` output; swap `soleur/prd_terraform` `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` to staged Tier-A `PR_READ_STATE_AWS_*` (`6034323d`).
  2. Re-enable `apply-sentry-infra.yml` and `apply-rundevoo-infra.yml` (keeping `scheduled-terraform-drift.yml` paused), re-run PR C required checks (`sentry-destroy-required`, `rundevoo-destroy-required` — both must plan `0 to add, 0 to change, 0 to destroy`), and prove pre-merge source ETag immutability + empty merge queue.
  3. Merge PR C on typed go, re-enable `scheduled-terraform-drift.yml`, and verify all three automatic post-merge push applies (`apply-sentry-infra.yml`, `apply-rundevoo-infra.yml`, `apply-web-platform-infra.yml`) report `0/0/0`.
- **Blast radius / rollback:** Before O3 revokes the old Tier-A pair AND before any post-merge apply mutates `soleur-terraform-state-pr-readable`, rollback is reverting PR C and restoring the old Tier-A pair in `soleur/prd_terraform` (the original state objects in `soleur-terraform-state` are NOT deleted in O2 or PR C; O3/PR D handles stale-copy cleanup). **Once any post-merge apply writes a newer serial to `soleur-terraform-state-pr-readable`, reverting PR C alone would regress state onto the stale retained copy in `soleur-terraform-state`**: any post-apply rollback MUST first copy the newer state objects back from `soleur-terraform-state-pr-readable` to `soleur-terraform-state` with equal `sha256`/`lineage`/`serial` proof before reverting PR C. If the Sentry state copy were missing or malformed when `apply-web-platform-infra.yml` ran, `data.terraform_remote_state.sentry[0].outputs.bastion_identity_dsn` would fail the regex parse in `bastion-identity.tf` (`""`) and `hcloud_server.bastion`'s precondition would fail the plan cleanly (fail-closed), and proving equal `sha256`/schema/pins + valid DSN regex in O2 prevents even a plan failure.

### Host fan-out
No `terraform_data` SSH provisioner is added or edited. `apps/web-platform/infra/main.tf` edits only `data.terraform_remote_state.sentry.config.bucket`, which leaves all host `user_data` hashes and provisioner triggers byte-identical once O2 has copied the identical Sentry state.

### Distinctness / drift safeguards
- `soleur-terraform-state-pr-readable` carries `lifecycle { prevent_destroy = true }` (`apps/web-platform/infra/r2-soleur-account.tf:58`).
- Both PR-readable roots remain covered by full-root PR destroy gates (`sentry-destroy-required`, `rundevoo-destroy-required`) and twice-daily `scheduled-terraform-drift.yml`.
- Pre-merge drift check for `apply-web-platform-infra.yml`: verify latest `scheduled-terraform-drift.yml` run shows zero unexpected targeted drift before merging PR C (item C5 in `decision-challenges.md`).

### Vendor-tier reality check
No new vendor resources or paid tiers are created. Cloudflare R2 bucket `soleur-terraform-state-pr-readable` already exists (created in PR `#14986`) and both R2 S3 key pairs already exist (minted and canaried in O1).

## Architecture Decision (ADR/C4)

### ADR
- **Amend `knowledge-base/engineering/architecture/decisions/ADR-320-terraform-minted-secrets-must-not-land-in-tier-a-readable-state.md`:**
  - Flip `- Status: proposed` → `- Status: adopting` (per CTO ruling §7; flips to `accepted` in PR E after O3 proof).
  - Update decision 4 to document the wired automated gate (`G9a`/`G9b`/`G9c` in `tests/scripts/test-infra-privileged-tier-census.sh`, executed in `scripts/test-all.sh` / required `test` CI check) and the single-address `sentry_key.bastion_identity` allowance under CTO F12 ruling (accepted until `2027-03-13`, owner `deruelle`).
  - Append a dated `Progress 2027-01-01 (#14331 PR C):` entry.
- **No ADR-241 edit needed in PR C:** ADR-241 residual R2 stays open until O3 proves the old Tier-A pair dead and PR E closes it (CTO ruling §7).

### C4 views
All three C4 source files (`knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, `spec.c4`) were read in full:
- **External human actors checked:** `founder`, `emailSender`, `betaContact`, `contributor`, `publicReader`, `supportUser` — no new human actor or access relationship changes.
- **External systems checked:** `cloudflare`, `sentry`, `doppler`, `github` — all already modeled and included in `views.c4` (`context` and `containers`).
- **Containers / data stores checked:** `cloudflare` (lines `666` of `model.c4`) explicitly describes the three R2 Terraform state buckets on the Soleur account, and currently says `soleur-terraform-state-pr-readable` is `"empty, no consumer, no key pair of its own; #14331 moves the Sentry and rundevoo states into it later"`.
- **Required C4 edit:** update that clause in `model.c4:666` to state that from the merge of PR `#15124` (`#14331` PR C, conditioned on O2 state copy and Tier-A swap), `soleur-terraform-state-pr-readable` holds the `web-platform/sentry` and `rundevoo-run` Terraform states (read-only Tier-A pair for the two required PR destroy checks; read/write Tier-B pair for applies and drift), enforced by the ADR-320 decision-4 gate. Regenerate `model.likec4.json` via `bash scripts/regenerate-c4-model.sh` and verify `apps/web-platform/test/c4-code-syntax.test.ts`, `apps/web-platform/test/c4-render.test.ts`, and `plugins/soleur/test/c4-count-parity.test.sh` (verified green at baseline: 13 passed, 0 failed). No new C4 elements or edges are added, so `views.c4` and `spec.c4` require no changes.

### Sequencing
`ADR-320` transitions `proposed` → `adopting` in PR C (reflecting that the decision-4 gate is wired and the bucket split lands with O2 + PR C, while O3 revocation and PR D/E token rotations remain before `accepted`).

## User-Brand Impact

- **If this lands broken, the user experiences:**
  - *Broken Sentry remote-state read (`data.terraform_remote_state.sentry` missing or 403):* `apply-web-platform-infra.yml` fails to plan bastion updates or `bastion_identity_dsn` resolves empty (failing the bastion precondition), blocking production infra convergence and bastion connector recovery.
  - *Broken Sentry or rundevoo backend cutover (`403` or empty state in `soleur-terraform-state-pr-readable`):* `apply-sentry-infra.yml` (78 production alert rules + 33 cron monitors + 1 uptime monitor) or `apply-rundevoo-infra.yml` (`rundevoo.run` DNSSEC/DNS posture) fails or attempts to re-create live objects, blinding production alerting or corrupting DNS posture.
  - *Weakened ADR-320 gate or `pr-stateless-plan.sh` bypass:* a future PR could point a secret-bearing root at `soleur-terraform-state-pr-readable`, add a secret-minting resource to Sentry/rundevoo, or read a branch-committed state file via `workspace` or an out-of-tree module.
- **If this leaks, the user's data / workflow is exposed via:**
  - Any credential minted into a PR-readable state bucket (`soleur-terraform-state-pr-readable`) becomes readable by any branch workflow using `secrets.DOPPLER_TOKEN` (`soleur/prd_terraform` Tier-A `AWS_*` pair). Because `jikig-ai/soleur` is a public repository, a leaked production credential in PR-readable state exposes tenant workspaces, git-data repos, and production infrastructure — a single-user catastrophic breach.
  - Existing F12 residual (`sentry_key.bastion_identity` DSN in Sentry state): already readable by branch credentials via Sentry API (`#8681`), mitigated by sibling PR `#15120` hardening the bastion replace guard (accepted by CTO F12 ruling until `2027-03-13`, owner `deruelle`).
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Chosen `single-user incident` (not `aggregate pattern`) because this PR touches production Terraform state backends, R2 credential boundaries (`apps/web-platform/infra/**`), and the security gate enforcing ADR-320 — a misrouted state or a secret leaking into the PR-readable bucket can compromise production infrastructure and every connected user in one incident.

`requires_cpo_signoff: true` is set in frontmatter; `soleur:engineering:review:user-impact-reviewer` runs automatically at `soleur:review`.

## Observability

```yaml
liveness_signal:
  what: "CI required checks `test` (running `tests/scripts/test-infra-privileged-tier-census.sh` including G1h/G9a/G9b/G9c and `apps/web-platform/infra/pr-stateless-plan.test.sh --projection-only`), `sentry-destroy-required`, `rundevoo-destroy-required`, `encryption-posture`, plus twice-daily `scheduled-terraform-drift.yml` across web-platform, sentry, and rundevoo"
  cadence: "per-PR (required checks) + per-merge push applies (`apply-sentry-infra.yml`, `apply-rundevoo-infra.yml`, `apply-web-platform-infra.yml`) + twice-daily scheduled drift (06:00 and 18:00 UTC)"
  alert_target: "PR merge block on required checks; Sentry cron monitor `scheduled_terraform_drift` + `cron-monitor-failure` email alert and `infra-drift` GitHub issue + `[ERROR]` email on drift/plan failures"
  configured_in: "scripts/test-all.sh:7592, .github/workflows/apply-sentry-infra.yml, .github/workflows/apply-rundevoo-infra.yml, .github/workflows/scheduled-terraform-drift.yml"

error_reporting:
  destination: "GitHub Actions job annotations (`::error title=pr-stateless-plan::verdict=...`, `::error::...` in apply/drift workflows) + Sentry `web-platform` cron monitor `scheduled_terraform_drift` (`SENTRY_INGEST_DOMAIN`/`SENTRY_PROJECT_ID`/`SENTRY_PUBLIC_KEY`) + Resend `[ERROR]` drift email"
  fail_loud: "Non-zero exit with named verdict (`verdict=module_outside_dir`, `G9a`/`G9b`/`G9c` FAIL rows in census, Terraform 403/empty-state precondition abort, `encryption-posture` FAIL)"

failure_modes:
  - mode: "O2 state copy omitted or mismatched before PR C merges (403 or empty state on `soleur-terraform-state-pr-readable`)"
    detection: "Layer 1 (CI required checks): `sentry-destroy-required` and `rundevoo-destroy-required` fail at `terraform init` (403) or plan unexpected creates/destroys; Layer 2 (Terraform precondition): `hcloud_server.bastion` precondition refuses empty `bastion_identity_dsn`"
    alert_route: "PR merge blocked in GitHub ruleset 14145388; post-merge drift failure pages via `scheduled_terraform_drift` Sentry monitor + Resend `[ERROR]` email"
  - mode: "Unlisted Terraform root pointed at `soleur-terraform-state-pr-readable`, or secret-minting `resource`/`data` added to Sentry/rundevoo, or Tier-B state credential named in a non-Tier-B workflow job"
    detection: "Layer 1 (CI static census): `tests/scripts/test-infra-privileged-tier-census.sh` rows `G9a`, `G9b`, `G9c`, and `G1h` fail in `scripts/test-all.sh` (`test` required check)"
    alert_route: "PR merge blocked by required `test` check"
  - mode: "Stateless PR plan reads a branch-committed state via `workspace` or an out-of-tree module"
    detection: "Layer 1 (CI script guard + unit/integration suite): `scripts/pr-stateless-plan.sh` overrides `workspace = null` and fails closed with `::error title=pr-stateless-plan::verdict=module_outside_dir` on any non-`modules/` `Dir` in `.terraform/modules/modules.json`; pinned by `apps/web-platform/infra/pr-stateless-plan.test.sh` in `infra-validation.yml` (`deploy-script-tests`) and `scripts/test-all.sh`"
    alert_route: "GitHub Actions error annotation in `infra-validation.yml` + PR comment (`The comparison did not finish. See the run log.`)"
  - mode: "Post-merge apply fails on `soleur-terraform-state-pr-readable` due to Tier-B credential or endpoint mismatch"
    detection: "Layer 2 (CI apply + scheduled drift): `apply-sentry-infra.yml`, `apply-rundevoo-infra.yml`, and `apply-web-platform-infra.yml` exit non-zero on push to `main`; `scheduled-terraform-drift.yml` alerts within 12h via `scheduled_terraform_drift` Sentry cron monitor + `[ERROR]` email"
    alert_route: "GitHub Actions run failure + Sentry `cron-monitor-failure` email + Resend `[ERROR]` email"

logs:
  where: "GitHub Actions workflow run logs (`ci.yml`, `infra-validation.yml`, `apply-sentry-infra.yml`, `apply-rundevoo-infra.yml`, `apply-web-platform-infra.yml`, `scheduled-terraform-drift.yml`), queried via `gh run view <id> --log-failed`"
  retention: "90 days (GitHub Actions default retention)"

discoverability_test:
  command: "grep -cE 'bucket[[:space:]]*=[[:space:]]*\"soleur-terraform-state-pr-readable\"' apps/web-platform/infra/sentry/main.tf infra/rundevoo-run/main.tf apps/web-platform/infra/main.tf"
  expected_output: "apps/web-platform/infra/sentry/main.tf:1"
```

## Encryption Posture

```yaml
at_rest:
  - store: "cloudflare_r2_bucket.terraform_state_pr_readable_soleur"
    mechanism: "provider-managed:Cloudflare-R2-SOC2-Type-II"
    symmetric_key_bits: 256
    pqc_status: "symmetric-256-grover-safe"
    evidence: "Cloudflare R2 encrypts objects at rest with AES-256-GCM (https://developers.cloudflare.com/r2/reference/data-security/); AICPA SOC 2 Type II attestation in Cloudflare Trust Hub (https://www.cloudflare.com/trust-hub/compliance-resources/soc-2/, retrieved 2026-12-30); declared in apps/web-platform/infra/r2-soleur-account.tf (cloudflare_r2_bucket.terraform_state_pr_readable_soleur, prevent_destroy = true) and ledgered in scripts/encryption-posture-ledger.json"
    defends_against: "physical-media compromise of stored Terraform state objects in Cloudflare R2 infrastructure"
    does_not_defend: "branch-reachable reads by design (Tier-A prd_terraform AWS_* pair 6034323d holds Object Read on this bucket for sentry-destroy-required and rundevoo-destroy-required), a leaked Tier-B TF_STATE_AWS_* pair (f5eadf32, read/write on both state buckets), a leaked account-wide CF_API_TOKEN_R2_SOLEUR, or accidental overwrite/delete (R2 has no object versioning); the security boundary is the ADR-320 decision-4 resource/data allowlist (G9a/G9b/G9c), not at-rest encryption; WEUR is a placement hint, not EU residency"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:provider-managed at-rest; Cloudflare SOC 2 Type II report is NDA-gated — public attestation cited via mechanism and attestation_url; no customer-side live probe of Cloudflare disk encryption"
in_transit:
  - connection: "Terraform S3 backend (CI runners & local operator invocations) -> Cloudflare R2 Soleur endpoint (66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com)"
    enforced_at: "apps/web-platform/infra/sentry/main.tf (backend s3 endpoints.s3 https://...), infra/rundevoo-run/main.tf (backend s3 endpoints.s3 https://...), apps/web-platform/infra/main.tf (data.terraform_remote_state.sentry config.endpoints.s3 https://...)"
    tls: "TLS 1.3 with Cloudflare edge hybrid PQC KEX (X25519MLKEM768) and classical TLS 1.2+ fallback negotiated by Go crypto/tls in Terraform 1.10.5+ (Go 1.23+)"
    min_tls_version: "1.2"
    cert_verification: "on"
    pqc_kex: "vendor-blocked"
    pqc_evidence: "Cloudflare R2 S3 API edge supports TLS 1.3 X25519MLKEM768, while Terraform's pinned Go stdlib client (terraform 1.10.5, Go 1.23) negotiates X25519Kyber768Draft00/X25519MLKEM768 per Go release cadence without a customer-configurable HCL KEX pin; tracked under ADR-343 Class B vendor/client cadence"
    does_not_defend: "compromised R2 S3 access keys (f5eadf32 or 6034323d), a compromised CI runner, or post-decryption exposure of state contents in runner memory"
    disclosed_as: "not-publicly-claimed"
```

## Guard Contract

### Guard 1 — ADR-320 PR-readable bucket membership and remote-state confinement (`G9a` in `tests/scripts/test-infra-privileged-tier-census.sh`)

**Property.** Only `apps/web-platform/infra/sentry` and `infra/rundevoo-run` may declare `backend "s3"` on `soleur-terraform-state-pr-readable`, and only `apps/web-platform/infra` reading `web-platform/sentry/terraform.tfstate` may declare a `data "terraform_remote_state"` against `soleur-terraform-state-pr-readable`.

**Assembly.** Every tracked and untracked `.tf` and `.tf.json` file under all Terraform roots (`apps/*/infra`, `apps/*/infra/*`, `infra/*`, enumerated structurally from the repository tree via `tf_roots()` / `git ls-files` totality check, scanning both top-level and `modules/`, refusing symlinks/submodules and unterminated block comments) inside `tests/scripts/test-infra-privileged-tier-census.sh` `ipt.py`, executed in `scripts/test-all.sh` (required `test` check).

**Threat model.** Accidental drift (a developer copying a PR-readable root's backend block into a new or existing secret-bearing root, adding an unauthorized remote-state reader, or passing `-backend-config=bucket=soleur-terraform-state-pr-readable` in a workflow/action). `G9a` walks the entire repository with a `git ls-files '*.tf' '*.tf.json'` totality check and submodule refusal, pins exact `(root, key)` pairs, and scans `.github/workflows/` and `.github/actions/` for any mention of `soleur-terraform-state-pr-readable`. Accepted residual: dynamic runtime shell construction of `-backend-config` bucket strings outside literal YAML text.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add a third Terraform root (e.g., `apps/web-platform/infra/extra/main.tf`) with `backend "s3" { bucket = "soleur-terraform-state-pr-readable" }` (and a second compliant-looking root after the two allowed ones) | RED (`G9a`) |
| 2 | Add `backend.tf.json` in a non-allowed root setting `terraform.backend.s3.bucket = "soleur-terraform-state-pr-readable"` | RED (`G9a`) |
| 3 | Add `data "terraform_remote_state" "rogue"` targeting `soleur-terraform-state-pr-readable` in a root other than `apps/web-platform/infra` (or with a key other than `web-platform/sentry/terraform.tfstate`) | RED (`G9a`) |
| 4 | Dispatch vacuity: point the scanner at an empty Terraform root directory (0 roots / 0 backends discovered) | RED (`G9a` exact-set mismatch + `n_tf >= 1` floor) |
| 5 | Harness check: weaken `G9a`'s expected set or pass a non-canonical compliant fixture with reordered HCL attributes and `#` comments mentioning `soleur-terraform-state-pr-readable` | Suite catches neutered predicate (RED); non-canonical compliant fixture PASSES |

### Guard 2 — ADR-320 PR-readable roots resource, data, and module allowlist (`G9b` in `tests/scripts/test-infra-privileged-tier-census.sh`)

**Property.** Every `resource` and `data` block inside `apps/web-platform/infra/sentry` and `infra/rundevoo-run` belongs to that root's closed allowlist (`sentry_key` permitted ONLY at exact address `sentry_key.bastion_identity` per CTO F12), and neither root contains any `module` block, `.tf.json`, `*override.tf*`, symlink, or submodule.

**Assembly.** Every file at any depth (excluding `.terraform/`) under the exact set of roots declared on `soleur-terraform-state-pr-readable` (`apps/web-platform/infra/sentry` and `infra/rundevoo-run`), lexed with comment/heredoc stripping (failing closed on unterminated `/*` block comments) inside `tests/scripts/test-infra-privileged-tier-census.sh` `ipt.py`, executed in `scripts/test-all.sh` (required `test` check).

**Threat model.** Accidental drift (adding `tls_private_key`, `random_password`, `doppler_service_token`, a second `sentry_key`, a `cloudflare_api_token`, a `data "doppler_secrets"`, or a child module hiding one of those into a PR-readable root). Accepted residual: an author with merge authority modifying both the allowlist in `test-infra-privileged-tier-census.sh` and the `.tf` file in the same PR (visible in review; mitigated by `soleur:review` and branch protection).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add a second `sentry_key` resource (`resource "sentry_key" "extra" {}`) after compliant `sentry_key.bastion_identity` in `apps/web-platform/infra/sentry/` | RED (`G9b`) |
| 2 | Add a secret-minting resource (`resource "random_password" "x" {}` or `resource "cloudflare_api_token" "x" {}`) in `infra/rundevoo-run/` or `apps/web-platform/infra/sentry/` | RED (`G9b`) |
| 3 | Add a non-allowlisted `data` source (`data "doppler_secrets" "x" {}` or `data "terraform_remote_state" "x" {}`) or a `module "m" { source = "./modules/m" }` or a `.tf.json` / `override.tf` file inside either PR-readable root | RED (`G9b`) |
| 4 | Dispatch vacuity: empty both PR-readable root directories so 0 resources are scanned | RED (`G9b` resource floor) |
| 5 | Harness + must-PASS check: add a new compliant `resource "sentry_alert" "extra_alert" {}` and a `# resource "random_password" "commented" {}` comment in `apps/web-platform/infra/sentry/` | Non-canonical compliant fixture PASSES (`G9b` ok); mutating `G9b` to skip `rundevoo-run` turns its mutant row RED |

### Guard 3 — Tier-B state credential workflow boundary (`G9c` and widened `G1h` in `tests/scripts/test-infra-privileged-tier-census.sh`)

**Property.** No GitHub Actions workflow job without a literal main-only Tier-B `environment:` may name any Tier-B state credential (`TF_STATE_AWS_*`, `GIT_DATA_ROOT_STATE_AWS_*`, `OLD_TF_STATE_AWS_*`, `SOLEUR_R2_STATE_*`), and every job applying or destroying against `soleur-terraform-state` or `soleur-terraform-state-pr-readable` declares a Tier-B environment.

**Assembly.** Every workflow file under `.github/workflows/*.{yml,yaml}` (top-level `env:`/`secrets:`/`on:` plus every job body serialized case-insensitively) joined with the Terraform-parsed `github_repository_environment_deployment_policy` (`branch_pattern = "main"`) and `deployment_branch_policy.custom_branch_policies = true` checks (`G1d`/`G1d-bis`) in `tests/scripts/test-infra-privileged-tier-census.sh`, executed in `scripts/test-all.sh` (required `test` check).

**Threat model.** Accidental drift (a branch-triggered or expression-environment job naming `TF_STATE_AWS_*`, `GIT_DATA_ROOT_STATE_AWS_*`, `OLD_TF_STATE_AWS_*`, or `SOLEUR_R2_STATE_*`, or a non-Tier-B job running `terraform apply`/`destroy` against `apps/web-platform/infra/sentry` or `infra/rundevoo-run`). Accepted residual: runtime dynamic string concatenation in an external script (covered separately by `G1k` for `.sh` state-writers and `G8h` for `DOPPLER_TOKEN_INFRA_PRIVILEGED`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add a branch/PR job (no `environment:`) naming `TF_STATE_AWS_ACCESS_KEY_ID` (or lowercase `secrets.soleur_r2_state_access_key_id`) after a compliant Tier-B job | RED (`G9c`) |
| 2 | Put `TF_STATE_AWS_ACCESS_KEY_ID` inside a job with an expression `environment: ${{ inputs.env || 'infra-privileged' }}` (non-literal) or in workflow-level `env:` where a sibling job has no Tier-B environment | RED (`G9c`) |
| 3 | Add a non-Tier-B job running `terraform apply` in `apps/web-platform/infra/sentry` or `infra/rundevoo-run` (now backed by `soleur-terraform-state-pr-readable`) | RED (`G1h`) |
| 4 | Dispatch vacuity: run against empty `.github/workflows/` | RED (`G9c` / `G1a` empty-workflow floor) |
| 5 | Harness + must-PASS check: compliant Tier-B job with literal `environment: infra-privileged` naming `TF_STATE_AWS_ACCESS_KEY_ID` | PASSES (`G9c` ok) |

### Guard 4 — Stateless PR plan workspace isolation & post-`init` `modules.json` directory confinement (`scripts/pr-stateless-plan.sh` + `apps/web-platform/infra/pr-stateless-plan.test.sh`)

**Property.** `scripts/pr-stateless-plan.sh` never reads a branch-committed state file through a `workspace` attribute on `data.terraform_remote_state.sentry`, and refuses every post-`init` Terraform module whose `Dir` is outside `modules/` (exempting only the root entry `Key == "" && Dir == "."` and `.tftest` run modules `Key | startswith("test.")` when no `Key == "test"` module exists).

**Assembly.** The single override writer in `prepare_side()` (`zz_pr_stateless_override.tf` emitting `workspace = null`) and the single post-`init` gate in `plan_side()` reading `$dir/.terraform/modules/modules.json` in `scripts/pr-stateless-plan.sh`, verified by real-Terraform fixture tests and script mutants in `apps/web-platform/infra/pr-stateless-plan.test.sh` (run in `infra-validation.yml` `deploy-script-tests` and `--projection-only` in `scripts/test-all.sh`).

**Threat model.** Accidental drift and branch-PR self-tampering without credentials (a PR setting `workspace = "evil"` or using `\uXXXX` escapes in an override file to inject a committed state file into its own comparison, or sourcing a local/remote/out-of-root `.tftest` module outside `modules/` that `prepare_side()` did not scan). Accepted residuals: `fileexists()`/`try()` dynamic path reads (documented in Ruling F9 and `pr-stateless-plan.test.sh` header), alternate state-reading data sources (`local_file`, `http`, `external`), and credential-free remote module fetches during `terraform init` prior to the post-`init` `modules.json` refusal.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove `workspace = null` from `zz_pr_stateless_override.tf` in `scripts/pr-stateless-plan.sh` and run `workspace-sentry` case (branch commits `terraform.tfstate.d/evil/terraform.tfstate` with `$PLANTED`) | RED (mutant reads evil state instead of placeholder default) |
| 2 | Bypass or weaken the post-`init` `modules.json` check and run `module-outside-dir` (module source `./other/m` after a compliant `./modules/box` module) | RED (`verdict=module_outside_dir` lost) |
| 3 | Drop the `Key == "test"` anti-spoof clause and run `module-test-spoof` (`module "test"` -> child `module "evil"` pointing to `../../outside`, producing `Key = "test.evil"`) | RED (`verdict=module_outside_dir` lost) |
| 4 | Dispatch vacuity: mutate `modules.json` check to pass when `.terraform/modules/modules.json` is absent or `.Modules` is empty | RED (missing/empty `modules.json` must refuse) |
| 5 | Harness + must-PASS control: run `tftest-module-allowed` (root with `tests/check.tftest.hcl` declaring `module { source = "./other/m" }`, no `module "test"`) | PASSES (`rc = 0`); ungraded-mutant assertion in `pr-stateless-plan.test.sh` enforces every mutant is graded |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "[brief] switch Sentry and rundevoo Terraform backends and web-platform Sentry remote state reader to soleur-terraform-state-pr-readable" | Phase 1 / Files to Edit #1, #2, #3, #4, #12 | mapped |
| 2 | "[brief] add ADR-320 decision 4 gate and set ADR-320 status to adopting" | Phase 3 / Files to Edit #11, #13, #14, #15 / Guards 1–3 | mapped |
| 3 | "[brief] fix scripts/pr-stateless-plan.sh gaps (workspace gap, Ruling F9 modules.json check, CQ-1 nested root description, V-2/V-3)" | Phase 1 (#5 CQ-1) + Phase 2 (#9, #10) / Guard 4 | mapped |
| 4 | "[brief] apply CTO F12 wording updates (apps/web-platform/infra/sentry/connector-identity.tf, scripts/encryption-posture-ledger.json, apps/web-platform/infra/r2-soleur-account.tf)" | Phase 1 / Files to Edit #5, #6, #7 | mapped |
| 5 | "[brief] update apps/web-platform/infra/sentry/README.md onto Tier-B TF_STATE_AWS_*" | Phase 1 / Files to Edit #8 | mapped |
| 6 | "[brief] Do NOT edit bastion-host.md (owned by sibling draft PR for F12 bastion gate)" | Hard boundaries (explicitly excluded; PR `#15120`) | mapped |
| 7 | "[brief] Use Ref #14331 (never Closes #14331)" | Frontmatter (no `closes:`), Overview, ACs, PR body convention | mapped |
| 8 | "[brief] Include ## Operator Holds for O2 state copy/Tier-A swap before PR C merges in the same sitting" | `## Operator Holds` + `## O2 Pre-Merge Execution Procedure` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `apps/web-platform/infra/sentry/main.tf` | "switch Sentry and rundevoo Terraform backends and web-platform Sentry remote state reader to soleur-terraform-state-pr-readable" (ask 1) | asked |
| `infra/rundevoo-run/main.tf` | "switch Sentry and rundevoo Terraform backends" (ask 1) | asked |
| `infra/rundevoo-run/README.md` | "Also check whether apps/web-platform/infra/sentry/README.md or infra/rundevoo-run/README.md still reference the old Tier-A pair" (and line 12 names the old `soleur-terraform-state` backend bucket) | asked |
| `apps/web-platform/infra/main.tf` | "and web-platform Sentry remote state reader to soleur-terraform-state-pr-readable" (ask 1) | asked |
| `apps/web-platform/infra/sentry/connector-identity.tf` | "apply CTO F12 wording updates (apps/web-platform/infra/sentry/connector-identity.tf, ...)" + "CQ-1 nested root description" (asks 3, 4) | asked |
| `apps/web-platform/infra/r2-soleur-account.tf` | "apply CTO F12 wording updates (..., apps/web-platform/infra/r2-soleur-account.tf)" (ask 4) | asked |
| `scripts/encryption-posture-ledger.json` | "apply CTO F12 wording updates (..., scripts/encryption-posture-ledger.json, ...)" (ask 4) | asked |
| `apps/web-platform/infra/sentry/README.md` | "update apps/web-platform/infra/sentry/README.md onto Tier-B TF_STATE_AWS_*" (ask 5) | asked |
| `scripts/pr-stateless-plan.sh` | "fix scripts/pr-stateless-plan.sh gaps (workspace gap, Ruling F9 modules.json check, CQ-1 nested root description, V-2/V-3)" (ask 3) | asked |
| `apps/web-platform/infra/pr-stateless-plan.test.sh` | "fix scripts/pr-stateless-plan.sh gaps" (ask 3; companion test suite + mutation rows) | asked |
| `tests/scripts/test-infra-privileged-tier-census.sh` | "add ADR-320 decision 4 gate" (ask 2; CTO ruling §7 prescribes placing it inside a suite a required check already runs, and `G1h` must include `soleur-terraform-state-pr-readable` so Sentry/rundevoo writers do not drop out of Tier-B enforcement) | asked |
| `ADR-320-...md` | "set ADR-320 status to adopting" (ask 2) | asked |
| `plugins/soleur/test/r2-state-move.test.sh` | — | inferred — justification: Guard 3 (`WIRE_PY`) currently asserts all 13 backends and `remote sentry` sit on `soleur-terraform-state`; without widening `BUCKETS` to include `soleur-terraform-state-pr-readable`, switching Sentry and rundevoo breaks CI (`FLOOR`, `MISSING`, `W6`, `W7`, `W-remote`). |
| `knowledge-base/engineering/architecture/diagrams/model.c4` + `model.likec4.json` | — | inferred — justification: `model.c4:666` explicitly states `soleur-terraform-state-pr-readable` is empty and has no consumer; plan Phase 2.10 (`wg-architecture-decision-is-a-plan-deliverable`) requires updating C4 in the same PR so recorded architecture does not contradict the shipped state, and `c4-model-freshness` requires regenerating `model.likec4.json`. |

### Split Assessment

- Subsystems touched: 5 — `apps/web-platform`, `infra`, `scripts`, `tests`, `plugins/soleur` (+ `knowledge-base`)
- Planned files: 15 | Estimated changed lines: ~420 (plus generated `model.likec4.json` diff)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — although 5 path prefixes are touched, all 15 files belong to one atomic cutover contract defined by CTO ruling §6 ("PR C: backend literals of both roots and the web root's Sentry state reader; the ADR-320 gate. Same sitting as O2") plus the PR C follow-up list on `#14331`. Splitting the backend switches from `r2-state-move.test.sh`, `G1h`, `ADR-320`, or `model.c4` would either break CI on the backend PR or leave the PR-readable bucket unguarded after cutover.

## Domain Review

**Domains relevant:** Engineering, Operations (no Product/UI, Marketing, Legal, Sales, Finance, or Support surfaces touched — zero `components/**/*.tsx`, `app/**/page.tsx`, or user-facing pages; `Product/UX Gate` is `NONE`).

### Engineering

**Status:** reviewed (grounded in CTO rulings of `2026-12-28` and `2026-12-31` F12 on `#14331`; 5 technical implementation forks C1–C5 recorded as `pending - assumed: <default>` in `knowledge-base/project/specs/feat-one-shot-14331-pr-c-state-bucket/decision-challenges.md` for one batched CTO spawn prior to `soleur:work`).
**Assessment:** Backend switches, ADR-320 decision-4 gate (`G9a`/`G9b`/`G9c` + widened `G1h`), `r2-state-move.test.sh` Guard 3 widening, `pr-stateless-plan.sh` workspace/F9/CQ-1/V-2/V-3 fixes, and ADR-320/C4 updates form one atomic, fail-closed security slice.

### Operations

**Status:** reviewed (grounded in O1 completion comments on `#14331` dated `2027-01-01T13:28:13Z` and `2027-01-01T13:33:11Z`).
**Assessment:** Step O1 is complete (`f5eadf32` live in `soleur-infra-privileged/prd` and proven on drift run `53145224740`; `6034323d` canaried and staged in `prd_state_14331`). Step O2 MUST execute before PR C merges in the same sitting with `apply-sentry-infra.yml`, `apply-rundevoo-infra.yml`, and `scheduled-terraform-drift.yml` paused so no write races the two-object state copy. Rollback stays open until O3 revokes the old Tier-A pair.

## Operator Holds

- Hold: Operator-authorizes: execute step O2 of #14331 before PR #15124 merges — verify 0 in-flight runs and empty merge queue, pause `apply-sentry-infra.yml`, `apply-rundevoo-infra.yml`, and `scheduled-terraform-drift.yml`, copy `web-platform/sentry/terraform.tfstate` and `rundevoo-run/terraform.tfstate` from `soleur-terraform-state` to `soleur-terraform-state-pr-readable` on the Soleur account using Tier-B pair `f5eadf32` with full schema/pin/DSN-regex/`sha256`/PUT-ETag/2-key-totality/source-immutability proof, and swap `soleur/prd_terraform` `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY` to staged Tier-A pair `PR_READ_STATE_AWS_*` (`6034323d`) with readback.
- Hold: Operator-authorizes: re-enable `apply-sentry-infra.yml` and `apply-rundevoo-infra.yml` (keeping `scheduled-terraform-drift.yml` paused), re-run `sentry-destroy-required` and `rundevoo-destroy-required` green (`0/0/0`) against `soleur-terraform-state-pr-readable`, prove pre-merge source ETag immutability and empty merge queue, merge PR #15124 in the same sitting, then re-enable `scheduled-terraform-drift.yml` and verify `0/0/0` push applies on `apply-sentry-infra.yml`, `apply-rundevoo-infra.yml`, and `apply-web-platform-infra.yml`.

## O2 Pre-Merge Execution Procedure (Same Sitting as PR C Merge)

Exact preconditions and agent-executed commands (each production-mutating step waits for a fresh per-command typed `go` per `hr-menu-option-ack-not-prod-write-auth`; no credentials ever appear in argv, files, or logs):

1. **Preconditions (read-only checks, run before asking for O2 go):**
   - Confirm `0` in-flight runs across `apply-sentry-infra.yml`, `apply-rundevoo-infra.yml`, `apply-web-platform-infra.yml`, `apply-deploy-pipeline-fix.yml`, and `scheduled-terraform-drift.yml`, and empty GitHub merge queue.
   - Confirm latest `scheduled-terraform-drift.yml` run shows `0/0/0` for Sentry and rundevoo and only known `#10835` host addresses for web-platform.
   - Confirm PR `#15124` has passed review, QA, and all non-O2 CI checks (only `sentry-destroy-required` and `rundevoo-destroy-required` are expected red with `403` before O2).
2. **Pause workflows during copy + Tier-A swap (typed go):**
   ```bash
   gh workflow disable apply-sentry-infra.yml && \
   gh workflow disable apply-rundevoo-infra.yml && \
   gh workflow disable scheduled-terraform-drift.yml
   ```
   Re-verify `0` in-flight runs across all three workflows and empty merge queue.
3. **Copy both states + prove schema, identity pins, DSN regex, PUT ETag, `sha256`, 2-key totality, and source immutability (typed go):**
   - Read live Tier-B `TF_STATE_AWS_ACCESS_KEY_ID` and `TF_STATE_AWS_SECRET_ACCESS_KEY` (`f5eadf32`) from `soleur-infra-privileged/prd` via `doppler run --no-fallback --only-secrets ...` (passing `user = "$ID:$SECRET"` to `curl --aws-sigv4 "aws:amz:auto:s3"` via `-K /dev/fd/N` process substitution, never argv/files).
   - Confirm `soleur-terraform-state-pr-readable` is empty before copy (`ListObjectsV2` returns 0 keys, `IsTruncated == false`).
   - For each key (`web-platform/sentry/terraform.tfstate` and `rundevoo-run/terraform.tfstate`):
     - `HEAD` source in `soleur-terraform-state` and record `src_etag_before`.
     - Stream GET from `https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com/soleur-terraform-state/<key>`, compute source `sha256`, `md5_hex`, `bytes`, `lineage`, `serial`, and assert: `md5_hex == unquoted(src_etag_before)` (stripping S3/R2 double-quotes from `ETag`), `.version == 4`, `(.lineage | test("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$"))`, `(.serial | type == "number" and . >= 0 and . == floor)`, `(.resources | type == "array" and length > 0)`, identity resource pins (`sentry_cron_monitor.scheduled_terraform_drift` + `sentry_key.bastion_identity` for Sentry; `cloudflare_zone.rundevoo_run` for rundevoo), and (for Sentry) `(.outputs.bastion_identity_dsn.value | type == "string" and test("^https://[A-Za-z0-9]+@[A-Za-z0-9.-]+/[0-9]+$"))` (boolean only — never print DSN value!).
     - PUT exact bytes to `https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com/soleur-terraform-state-pr-readable/<key>` with `Content-MD5` / `x-amz-content-sha256`, asserting HTTP `200` and response `unquoted(ETag) == md5_hex`.
     - Stream fresh GET back from `soleur-terraform-state-pr-readable/<key>` and assert `dest_sha256 == src_sha256`, `dest_lineage == src_lineage`, `dest_serial == src_serial`, `dest_bytes == src_bytes`, and identical schema/pin/DSN-regex assertions.
     - Re-`HEAD` source in `soleur-terraform-state` and assert `src_etag_after == src_etag_before` (proving zero write raced the copy).
   - Run `ListObjectsV2` on `soleur-terraform-state-pr-readable` and assert `IsTruncated == false` and exact 2-key set `{rundevoo-run/terraform.tfstate, web-platform/sentry/terraform.tfstate}`.
4. **Stage pre-swap Tier-A pair & swap Tier-A `AWS_*` in `soleur/prd_terraform` to staged `6034323d` (typed go):**
   - BEFORE overwriting `soleur/prd_terraform`, copy the current Tier-A `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` from `soleur/prd_terraform` into `soleur-infra-privileged/prd_state_14331` as `OLD_TIER_A_AWS_ACCESS_KEY_ID` and `OLD_TIER_A_AWS_SECRET_ACCESS_KEY` via stdin (never on argv; cleaned up in O3 alongside `OLD_TF_STATE_AWS_*`), preserving CLI rollback if Step 5 aborts before merge and giving O3 a programmatic handle for the post-revocation `403` probe.
   - Read staged `PR_READ_STATE_AWS_ACCESS_KEY_ID` and `PR_READ_STATE_AWS_SECRET_ACCESS_KEY` (`6034323d`) from `soleur-infra-privileged/prd_state_14331`.
   - Write secret first, then key id, via stdin (`doppler secrets set AWS_SECRET_ACCESS_KEY -p soleur -c prd_terraform` then `AWS_ACCESS_KEY_ID`, never on argv); read back prefix `6034323d` and sha256-equal verification without printing values.
   - Probe with the swapped `soleur/prd_terraform` pair: `HEAD` both keys in `soleur-terraform-state-pr-readable` → `200`; `HEAD` `web-platform/terraform.tfstate` in `soleur-terraform-state` → `403`.
5. **Re-enable PR-check workflows, re-run required checks, prove source immutability, & merge PR C (typed go):**
   - Re-enable `apply-sentry-infra.yml` and `apply-rundevoo-infra.yml` (required checks `sentry-destroy-required` and `rundevoo-destroy-required` live inside these workflows — keeping `scheduled-terraform-drift.yml` disabled until Step 6):
     ```bash
     gh workflow enable apply-sentry-infra.yml && \
     gh workflow enable apply-rundevoo-infra.yml
     ```
   - Re-run `sentry-destroy-required` and `rundevoo-destroy-required` on PR `#15124`; verify both pass with `0 to add, 0 to change, 0 to destroy`.
   - Immediately before merging PR `#15124`: verify `0` other PRs in the merge queue, `0` `push`/`workflow_dispatch` runs of `apply-sentry-infra.yml` or `apply-rundevoo-infra.yml` since Step 2, and re-`HEAD` both source keys in `soleur-terraform-state` asserting `src_etag_premerge == src_etag_before` (abort and re-copy if either changed!).
   - Mark PR `#15124` ready and merge via the ship arm check (`--squash --auto --match-head-commit <sha>`) on typed go.
6. **Re-enable drift workflow & verify post-merge convergence (typed go):**
   ```bash
   gh workflow enable scheduled-terraform-drift.yml
   ```
   - Observe the automatic push applies on `apply-sentry-infra.yml`, `apply-rundevoo-infra.yml`, and `apply-web-platform-infra.yml` (both apply workflows are already enabled from Step 5) and record all three `0/0/0` run URLs on `#14331`.
   - Record full O2 + PR C receipt comment on `#14331` (`Ref #14331`).

## Acceptance Criteria

### Functional Requirements

- [ ] **AC1 — Backend bucket switches:** `apps/web-platform/infra/sentry/main.tf` (`backend "s3"`), `infra/rundevoo-run/main.tf` (`backend "s3"`), and `apps/web-platform/infra/main.tf` (`data "terraform_remote_state" "sentry"`) each set `bucket = "soleur-terraform-state-pr-readable"` on Soleur endpoint `https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com`, and `infra/rundevoo-run/README.md:12` names `soleur-terraform-state-pr-readable`.
- [ ] **AC2 — ADR-320 decision 4 gate (`G9a`/`G9b`/`G9c`) & `G1h` widening:** `tests/scripts/test-infra-privileged-tier-census.sh` passes 100% with:
  - `G1h` enforcing Tier-B environments for state writers on BOTH `soleur-terraform-state` and `soleur-terraform-state-pr-readable`;
  - `G9a` pinning the exact PR-readable backend root set (`apps/web-platform/infra/sentry`, `infra/rundevoo-run`) and remote-state confinement (`apps/web-platform/infra` reading `web-platform/sentry/terraform.tfstate`);
  - `G9b` pinning closed `resource` and `data` allowlists for both PR-readable roots with `sentry_key` allowed ONLY at exact address `sentry_key.bastion_identity` (rejecting any other `sentry_key.*`, any secret-minting resource, any unlisted `data` source, and any `module`/`.tf.json`/`*override*`/symlink);
  - `G9c` banning any workflow job without a literal main-only Tier-B `environment:` from naming any Tier-B state credential (`TF_STATE_AWS_*`, `GIT_DATA_ROOT_STATE_AWS_*`, `OLD_TF_STATE_AWS_*`, `SOLEUR_R2_STATE_*`);
  - `CENSUS_ROWS` and `FLOOR` raised to the exact measured counts (0 slack), with every new mutant row landing and going RED.
- [ ] **AC3 — ADR-320 status & C4 sync:** `knowledge-base/engineering/architecture/decisions/ADR-320-terraform-minted-secrets-must-not-land-in-tier-a-readable-state.md` has `- Status: adopting`, documents the wired decision-4 gate + F12 single-address allowance, and carries a dated progress entry; `knowledge-base/engineering/architecture/diagrams/model.c4` and regenerated `model.likec4.json` reflect the PR C state-bucket posture; `apps/web-platform/test/c4-code-syntax.test.ts`, `apps/web-platform/test/c4-render.test.ts`, and `plugins/soleur/test/c4-count-parity.test.sh` pass.
- [ ] **AC4 — `scripts/pr-stateless-plan.sh` gaps closed:**
  - `prepare_side()` emits `workspace = null` in the `data "terraform_remote_state" "sentry"` override block;
  - `plan_side()` reads `.terraform/modules/modules.json` after `init` and fails closed (`verdict=module_outside_dir`) on missing/unparseable `modules.json`, any `Dir` outside `modules/` (except root `Key == "" && Dir == "."` and `.tftest` `Key | startswith("test.")` ONLY when no `Key == "test"` module exists);
  - `refuse_import` includes `"put a multi-line value on one line"` (V-2) and `backend_not_local` names `override.tf.json` and `*_override.tf.json` (V-3);
  - `apps/web-platform/infra/sentry/connector-identity.tf` rewords `"via terraform_remote_state"` → `"via remote state"` in `output "bastion_identity_dsn"` `description` (CQ-1);
  - `apps/web-platform/infra/pr-stateless-plan.test.sh` passes in both full mode and `--projection-only` mode with updated `MIN_CASES`, and `apps/web-platform/infra/pr-plan-inert-tfvars.test.sh` passes.
- [ ] **AC5 — CTO F12 wording updates:** `apps/web-platform/infra/sentry/connector-identity.tf` (preserving `sensitive = true`, `value`, `slug = "bastion-identity"`), `apps/web-platform/infra/r2-soleur-account.tf` (preserving all 4 `cloudflare_r2_bucket` blocks byte-identical), and `scripts/encryption-posture-ledger.json` replace the "open" / "private from branch" wording with the settled 2026-12-31 CTO F12 ruling (accepted until `2027-03-13`, owner `deruelle`). `python3 scripts/lint-encryption-posture.py --repo-sweep`, `bash scripts/lint-encryption-posture.test.sh`, `bash apps/web-platform/infra/r2-soleur-account.test.sh`, and `bash tests/scripts/test-bastion-host-replace-gate.sh` all pass.
- [ ] **AC6 — Sentry & rundevoo READMEs updated for PR-readable bucket credential split:** `apps/web-platform/infra/sentry/README.md` and `infra/rundevoo-run/README.md` document Tier-B `TF_STATE_AWS_*` (`soleur-infra-privileged/prd`) for CI apply/drift and least-privilege Tier-A `soleur/prd_terraform` `AWS_*` (post-O2 read-only on `soleur-terraform-state-pr-readable`) for PR destroy checks and local read-only plans (plus ADR-320 `G9b` allowlist and `sentry-destroy-required` job name).
- [ ] **AC7 — Non-collision & issue-reference hygiene:** `git diff --name-only origin/main...HEAD` contains ZERO edits to `bastion-host.md`, `ADR-327`, `scripts/r2-state-pair.sh`, `scripts/r2-state-move.sh`, or `apps/web-platform/infra/variables.tf`; PR title, PR body, and commit messages use `Ref #14331` and contain zero auto-close keywords (`Closes`/`Fixes`/`Resolves` targeting `#14331`).
- [ ] **AC8 — Existing parity & shrink guards green:** `plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts`, `plugins/soleur/test/terraform-target-parity.test.ts`, `plugins/soleur/test/adr-frontmatter-ordinal-guard.test.ts`, `apps/web-platform/infra/git-data-root-key.test.sh`, and `plugins/soleur/test/r2-state-move.test.sh` (via CI if host hook restricts local run) all pass.
- [ ] **AC9 — O2 + PR C live cutover (same sitting, operator-authorized):** Step O2 proves identical `sha256`/`lineage`/`serial` + non-empty `bastion_identity_dsn` in `soleur-terraform-state-pr-readable` and swaps Tier-A `AWS_*` to `6034323d`; PR `#15124` `sentry-destroy-required` and `rundevoo-destroy-required` pass (`0/0/0`); post-merge `apply-sentry-infra.yml`, `apply-rundevoo-infra.yml`, and `apply-web-platform-infra.yml` converge `0/0/0`.

### Non-Functional Requirements

- **NFR register check (`knowledge-base/engineering/architecture/nfr-register.md`):** NFR-001/NFR-003 observability preserved (`scheduled_terraform_drift` cron monitor and `sentry-alert-live-fidelity` unaffected); security boundary strengthened by moving from manual ADR-320 decision-4 review to automated CI enforcement (`G9a`–`G9c`).

## Test Scenarios

- **TS1 (`integration`, `pr-stateless-plan.test.sh` — `workspace-sentry`):** Given a PR root declaring `data "terraform_remote_state" "sentry" { workspace = "evil" ... }` and committing `terraform.tfstate.d/evil/terraform.tfstate` containing `$PLANTED`, when `scripts/pr-stateless-plan.sh` runs, then the comparison succeeds using the placeholder default and `$PLANTED` never appears in the plan JSON or comment; when `workspace = null` is mutated out of `scripts/pr-stateless-plan.sh`, the mutant row fails RED.
- **TS2 (`integration`, `pr-stateless-plan.test.sh` — `module-outside-dir` & `module-test-spoof`):** Given a PR root calling a module whose resolved `Dir` in `.terraform/modules/modules.json` lies outside `modules/` (either `./other/m` directly or `module "test"` -> child `module "evil"` at `../../outside` with `Key: "test.evil"`), when `scripts/pr-stateless-plan.sh` runs, then it exits 1 with `::error title=pr-stateless-plan::verdict=module_outside_dir`.
- **TS3 (`integration`, `pr-stateless-plan.test.sh` — `tftest-module-allowed`):** Given a PR root with no `module "test"` and a `tests/check.tftest.hcl` declaring `module { source = "./other/m" }` (producing `Key: "test.tests.check.r"`), when `scripts/pr-stateless-plan.sh` runs, then it exits 0 and compares the root cleanly.
- **TS4 (`unit`, `pr-stateless-plan.test.sh` — V-2 & V-3 refusal texts):** Given an unstrippable import block or an override backend, when `scripts/pr-stateless-plan.sh` refuses, then the `import_not_stripped` error contains `"put a multi-line value on one line"` and `backend_not_local` names `override.tf.json` and `*_override.tf.json`.
- **TS5 (`unit`, `test-infra-privileged-tier-census.sh` — `G9a` bucket & remote-state confinement):** Given a synthetic tree adding a 3rd root on `soleur-terraform-state-pr-readable` (`.tf` or `.tf.json`) or an unauthorized `terraform_remote_state` reader on `soleur-terraform-state-pr-readable`, when `ipt.py` runs, then `G9a` fails RED; given the live repo (or a non-canonical compliant fixture with comments/reordered attributes), `G9a` passes.
- **TS6 (`unit`, `test-infra-privileged-tier-census.sh` — `G9b` resource/data/module allowlist & F12 single-address `sentry_key`):** Given a synthetic tree adding `resource "sentry_key" "other" {}`, `resource "random_password" "p" {}`, `data "doppler_secrets" "d" {}`, `module "m" {}`, or a `.tf.json` / `override.tf` under `apps/web-platform/infra/sentry` or `infra/rundevoo-run`, when `ipt.py` runs, then `G9b` fails RED; given an extra compliant `resource "sentry_alert" "extra" {}`, `G9b` passes.
- **TS7 (`unit`, `test-infra-privileged-tier-census.sh` — `G9c` & `G1h` Tier-B state credential boundary):** Given a synthetic workflow with a non-Tier-B or expression-environment job naming `TF_STATE_AWS_ACCESS_KEY_ID`, `GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY`, `OLD_TF_STATE_AWS_ACCESS_KEY_ID`, or `SOLEUR_R2_STATE_ACCESS_KEY_ID`, or applying against a `soleur-terraform-state-pr-readable` root, when `ipt.py` runs, then `G9c` / `G1h` fails RED.
- **TS8 (`unit`, `r2-state-move.test.sh` Guard 3):** Given Sentry and rundevoo on `soleur-terraform-state-pr-readable` and the remaining 11 roots on `soleur-terraform-state`, when Guard 3 runs, then all 13 backends and `remote apps/web-platform/infra/main.tf soleur-terraform-state-pr-readable web-platform/sentry/terraform.tfstate` pass with `SOLEUR_HOST` pinned, and `W6`/`W7`/`W-remote` mutations remain RED.
- **TS9 (`unit`, encryption-posture + bastion + r2-soleur-account + C4 + ADR guards):** Given the updated F12 wording, CQ-1 description, ADR-320 status `adopting`, and regenerated `model.likec4.json`, when `lint-encryption-posture.py --repo-sweep`, `lint-encryption-posture.test.sh`, `test-bastion-host-replace-gate.sh`, `r2-soleur-account.test.sh`, `adr-frontmatter-ordinal-guard.test.ts`, `c4-count-parity.test.sh`, `c4-code-syntax.test.ts`, and `c4-render.test.ts` run, then all exit 0.

## Dependencies & Risks

- **O2-before-PR-C ordering risk:** Until O2 copies both states into `soleur-terraform-state-pr-readable` and swaps Tier-A `AWS_*` to `6034323d`, PR C's `sentry-destroy-required` and `rundevoo-destroy-required` checks will fail with `403`. *Mitigation:* expected fail-closed lock; O2 and PR C execute in the same sitting under `## Operator Holds`, with all three apply/drift workflows paused during the copy.
- **Stale `soleur-terraform-state-pr-readable` Sentry state breaking bastion `user_data`:** If Sentry state copy were missing `bastion_identity_dsn`, `data.terraform_remote_state.sentry` would fall back to `""`. *Mitigation:* O2 verifies equal `sha256`, `lineage`, `serial`, and non-empty `bastion_identity_dsn` before PR C merges, and `hcloud_server.bastion`'s precondition fails closed on empty DSN.
- **Collision with sibling draft PR `#15120`:** PR `#15120` owns `bastion-host.md` and `ADR-327`. *Mitigation:* zero overlap in `## Files to Edit`; verified by AC7.
- **Sharp Edge:** A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6; all sections above are complete and validated.

## References & Research

- Tracking issue: `#14331` (`Ref #14331`, never an auto-close keyword; Ref `#12158`, Ref `#9927`, Ref `#10390`)
- Binding CTO design ruling (`2026-12-28`): `knowledge-base/project/specs/archive/20261229-112706-feat-one-shot-14331-inngest-tokens-out-of-state/cto-ruling-2026-12-28.md`
- CTO F12 ruling (`2026-12-31`): `#14331` comment `2026-12-31T13:42:49Z`
- O1 completion records (`2027-01-01`): `#14331` comments `2027-01-01T03:25:21Z`, `13:28:13Z`, `13:33:11Z`
- Prior `#14331` PRs: `#14866` (PR A), `#14986` (PR B), `#15080` (O1 helper), `#15097` (pre-O3 prep)
- Sibling draft PR (disjoint): `#15120` (`feat-one-shot-14331-f12-bastion-gate`)
- ADRs: `ADR-320`, `ADR-241`, `ADR-031`, `ADR-140`, `ADR-343`
