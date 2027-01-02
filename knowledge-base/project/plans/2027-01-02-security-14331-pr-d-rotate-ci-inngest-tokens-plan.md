---
title: "security(infra): #14331 PR D — rotate CI Doppler service tokens on soleur-inngest/prd via create_before_destroy rename"
type: feat
date: 2027-01-02
slug: security-14331-pr-d-rotate-ci-inngest-tokens
branch: feat-one-shot-14331-pr-d-rotate-ci-tokens
issue: 14331
priority: p1
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# security(infra): #14331 PR D — rotate CI Doppler service tokens on soleur-inngest/prd via create_before_destroy rename

Spec lacks valid `lane:` — defaulted to `cross-domain` (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2027-01-02
**Sections enhanced:** Research Insights (Premise Validation, Mechanism Minimality, Precedent Diff, Verify-the-Negative, Empirical Terraform Proof), Proposed Solution & Implementation Phases, Guard Contract (Guards 1–2), Infrastructure (IaC), Downtime & Cutover, Observability, Encryption Posture, Operator Holds
**Research & verification executed:** Repo-wide `git grep` across all `.tf`, `.yml`, `.sh`, `.ts`, and `knowledge-base/` files; live GitHub Class R checks (`gh issue view 14331`, `gh api` on O3 receipt `8303036602`, `gh pr view 15155`/`15120`, `apply-web-platform-infra.yml` run `53238527471` job-level `apply=success`, `scheduled-terraform-drift.yml` run `53177184633`, live `mergeQueue` GraphQL query); empirical local `terraform v1.17.3` `create_before_destroy` + `prevent_destroy`-parent plan test; baseline test runs (`inngest-host-replace-preflight.test.sh` 128/128, `inngest-write-token-revisit-12738.test.sh` 35/35, `terraform-target-parity.test.ts` 624/624, `c4-count-parity.test.sh` 13/13, `lint-doppler-description-length.py` OK); and all mechanical plan-quality linters (`lint-guard-contract.py`, `lint-infra-no-human-steps.py`, `probe-verb-gate.sh`, `hold-gate-eval.sh`, `technical-ruling-gate.sh`, PAT-shaped variable check).

### Key Improvements
1. **Caught hard test-suite traps before coding:** `apps/web-platform/infra/inngest-host-replace-preflight.test.sh:456,458` rejects both any `name` other than `"inngest-ci-flip-read"` (`VIOL:token-name`) AND any `lifecycle` block (`case "$norm" in *lifecycle*|*ignore_changes*) printf 'VIOL:lifecycle\n' ;; esac`), and `apps/web-platform/infra/cutover-inngest-workflow.test.sh:4666` pins literal `name    = "inngest-cutover-write"`. Replacing the coarse `*lifecycle*` ban with a tokenized structural check requiring exact `lifecycle { create_before_destroy = true }` (and still rejecting `ignore_changes`, `prevent_destroy`, `create_before_destroy = false`, extra lifecycle attributes, or a second `lifecycle` block) closes both traps while tightening the guard.
2. **Empirically proved Terraform `create_before_destroy` + `prevent_destroy` parent compatibility:** Both tokens reference `doppler_project.inngest.name` and `doppler_environment.inngest_prd.slug`, which carry `lifecycle { prevent_destroy = true }`. Local `terraform v1.17.3` verification confirmed that a child resource with `lifecycle { create_before_destroy = true }` referencing a `prevent_destroy = true` parent plans `actions: ["create", "delete"]` on the child, `["no-op"]` on the parent, and `["update"]` on the sensitive root `output`.
3. **Verified `[ack-destroy]` squash-merge mechanics and queue rule:** Confirmed `gh api repos/jikig-ai/soleur` has `squash_merge_commit_message = "COMMIT_MESSAGES"`, meaning `[ack-destroy]` placed on its own line in a branch commit body survives GitHub squash-merge into `main` and satisfies `apply-web-platform-infra.yml`'s own-line anchor (`(^|\n)\[ack-destroy\]($|\n)`). Documented the complete pre-enqueue merge-queue read (`hasNextPage == false` and `nodes.length == totalCount`) and newest push-apply job verdict check.
4. **Confirmed zero churn required on relay scripts, workflows, or C4/ADR files:** Both `relay-inngest-write-token.sh` and `relay-inngest-flip-read-token.sh` bind to Terraform output names (`inngest_cutover_write_token`, `inngest_flip_read_token`) and resource addresses, never to the Doppler token `name` attribute; `-target=` entries in `apply-web-platform-infra.yml:517-518` remain unchanged; ADR-320/ADR-241 status flips belong to PR E per CTO ruling §6; and C4 model inspection + `c4-count-parity.test.sh` (13/13) confirmed zero C4 drift.

### New Considerations Discovered
- `apps/web-platform/infra/inngest-host-replace-preflight.test.sh` is in `PROMOTED_FILES` of `scripts/guard-vacuity-floor.test.sh`, so its `MIN_ASSERTIONS` (128), `MIN_MUTANTS` (118), and `MIN_CONTROL_ROWS` (19) anti-vacuity floors must stay enforced via `printf` + `exit 1` and be raised to the exact new measured counts.
- `apps/web-platform/infra/cutover-inngest-workflow.test.sh` enforces `_EXACT_FLOOR=1111` (both under- and over-counts fail loud) and is baselined in `scripts/lint-shell-capture-exit.baseline.txt`; new checks must avoid bare `X=$(grep ...)` S1 captures.
- Per `operator-holds.md` §1, PR D's `## Operator Holds` must NOT record Step O4 (a post-merge act) as a standalone blocking hold on PR D's merge; instead, the single `Operator-authorizes:` hold governs PR D's `[ack-destroy]` merge (with queue-rule proof) and names the immediate post-merge O4 relays in the same sequence, while each O4 write stage carries its own harness-approved `--apply --plan-digest` gate.

## Overview

PR D of `#14331` (`Ref #14331` — **do NOT close `#14331`**; PR E closes it after host-token rotation and ADR status flips) implements steps 3 and 4 of section 3 and row `PR D` of section 6 in the binding CTO design ruling (`knowledge-base/project/specs/archive/20261229-112706-feat-one-shot-14331-inngest-tokens-out-of-state/cto-ruling-2026-12-28.md`):

- Rotate `doppler_service_token.inngest_cutover_write` in `apps/web-platform/infra/inngest-arm-write-token.tf` by renaming `name` from `"inngest-cutover-write"` to `"inngest-cutover-write-2027-01-02"` and adding `lifecycle { create_before_destroy = true }`.
- Rotate `doppler_service_token.inngest_flip_read` in `apps/web-platform/infra/inngest-flip-read-token.tf` by renaming `name` from `"inngest-ci-flip-read"` to `"inngest-ci-flip-read-2027-01-02"` and adding `lifecycle { create_before_destroy = true }`.
- Update the pinned static/mutation guards in `apps/web-platform/infra/inngest-host-replace-preflight.test.sh` (Guard 3) and `apps/web-platform/infra/cutover-inngest-workflow.test.sh` so they enforce the exact `-2027-01-02` token names AND require exact `lifecycle { create_before_destroy = true }` while continuing to reject `ignore_changes`, `prevent_destroy`, `create_before_destroy = false`, extra lifecycle attributes, or duplicate `lifecycle` blocks.
- Update the dated token-rotation documentation in `knowledge-base/engineering/operations/runbooks/inngest-server.md` and `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`.

**Precondition already met (Step O3, `2027-01-02`, `#14331` comment `8303036602`):** Both old Cloudflare R2 state key pairs (`83d6221c` old Tier-A and `5632610c` old Tier-B) were deleted on the Soleur account (`66d4f93f7397f196544e9fe84c3557c2`) and proven `401 Unauthorized` across all buckets; active Tier-A (`6034323d`) returns `403 AccessDenied` on `soleur-terraform-state` and `200 OK` only on `soleur-terraform-state-pr-readable`. Tier-A state exposure of `web-platform/terraform.tfstate` is closed, so rotating these two CI tokens now mints fresh Doppler keys that are stored only in Tier-B-readable state and have never been exposed to Tier A.

**Merge & Post-Merge Sequence:**
1. Merge PR D with `[ack-destroy]` on its own line in a branch commit body (after confirming empty/non-qualifying merge queue and clean latest `apply-web-platform-infra.yml` push `apply` job, under the owner's typed go).
2. `apply-web-platform-infra.yml` push apply executes `Plan: 2 to add, 0 to change, 2 to destroy`, creating `"inngest-cutover-write-2027-01-02"` and `"inngest-ci-flip-read-2027-01-02"` first (`create_before_destroy`), updating both sensitive root outputs in `web-platform/terraform.tfstate`, and revoking the old `"inngest-cutover-write"` and `"inngest-ci-flip-read"` tokens in Doppler.
3. Immediately after PR D's push apply succeeds, **Step O4** executes both standing owner-gated relay scripts (`apps/web-platform/infra/scripts/relay-inngest-write-token.sh` and `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh`), one stage at a time with per-stage harness approval on `--apply --plan-digest`, copying the fresh keys to GitHub environment `inngest-cutover` (`DOPPLER_TOKEN_INNGEST_CUTOVER_WRITE`) and Tier-B Doppler `soleur-infra-privileged/prd` (`DOPPLER_TOKEN_INNGEST_FLIP_READ`), followed by each relay's `verify` stage and a read-only `doppler configs tokens` check confirming only the `-2027-01-02` tokens exist (and old names are gone).

**Hard Boundaries:**
- Use `Ref #14331` everywhere — **never** an auto-close keyword against `#14331` (PR E owns host-token rotation in `#14370` and ADR status transitions).
- **Do NOT touch** `doppler_service_token.inngest` (`inngest-boot`) or `doppler_service_token.inngest_flip` (`inngest-flip`) in `apps/web-platform/infra/inngest-host.tf` — those are host credentials rotated inside `#14370` / PR E.
- **Do NOT touch** `apps/web-platform/infra/scripts/relay-inngest-write-token.sh`, `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh`, `.github/workflows/apply-web-platform-infra.yml`, `ADR-320`, `ADR-241`, `scripts/encryption-posture-ledger.json`, or C4 diagrams (`model.c4`, `views.c4`, `spec.c4`).

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform)

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues & PRs (verified live via `gh`):**
  - `#14331`: `OPEN` — `security(infra): move the soleur-inngest/prd Doppler service tokens out of Tier-A-readable web-platform state (ADR-320 decision 3)`.
  - `#14331` comment `8303036602` (`2027-01-02`): confirms Step O3 complete — old Tier-A (`83d6221c`) and old Tier-B (`5632610c`) R2 pairs revoked and proven `401 Unauthorized` across all buckets; active Tier-A (`6034323d`) proven `403 AccessDenied` on `soleur-terraform-state` and `200 OK` only on `soleur-terraform-state-pr-readable`; active Tier-B (`f5eadf32`) proven `200 OK` on both.
  - `collision-precheck.sh 14331` exited `10` with `prs=15155,15120 foreign=none`:
    - PR `#15155` (`OPEN`, draft, `headRefName: feat-one-shot-14331-pr-d-rotate-ci-tokens`) is this branch's own draft PR.
    - PR `#15120` (`OPEN`, `headRefName: feat-one-shot-14331-f12-bastion-gate`) touches only bastion-gate files (`ADR-327`, `bastion-host.md`, `web-host-replace.md`, `bastion-boot-verify.sh`, `bastion-host-replace-gate.sh`, and their tests) — zero file overlap with PR D.
  - Prior `#14331` PRs merged on `main`: `#14866` (PR A, `2026-12-29`), `#14986` (PR B, `2026-12-31`), `#15097` (pre-O3 prep, `2027-01-01`), `#15080` (O1, `2027-01-01`), `#15124` (PR C, `2027-01-01`).
- **Live CI / Queue baseline (Class R read-only checks on `2027-01-02`):**
  - Newest push run of `apply-web-platform-infra.yml` on `main`: run `53238527471` (`2027-01-02T02:54:01Z`, `headSha: 3d8e44f7557a8c195c23c824ffcce8c4c9a4d9ee`) — job `apply` completed with `conclusion: "success"` (not `skipped`).
  - Newest `scheduled-terraform-drift.yml` on `main`: run `53177184633` (`2027-01-01T18:00:36Z`) — all 12 jobs `success`.
  - Live `main` merge queue (`gh api graphql` on `repository.mergeQueue(branch:"main").entries(first:20)`): `totalCount: 0`, `hasNextPage: false`, `nodes: []`. (Must be re-read immediately prior to enqueueing PR D per the queue rule.)
  - Repo squash-merge configuration (`gh api repos/jikig-ai/soleur`): `squash_merge_commit_title: "COMMIT_OR_PR_TITLE"`, `squash_merge_commit_message: "COMMIT_MESSAGES"`.
- **Cited files & symbols (verified in worktree):**
  - `apps/web-platform/infra/inngest-arm-write-token.tf`: declares `resource "doppler_service_token" "inngest_cutover_write"` (`name = "inngest-cutover-write"`, `access = "read/write"`, by-reference `project` and `config`, no `lifecycle` block) and `output "inngest_cutover_write_token"` (`sensitive = true`).
  - `apps/web-platform/infra/inngest-flip-read-token.tf`: declares `resource "doppler_service_token" "inngest_flip_read"` (`name = "inngest-ci-flip-read"`, `access = "read"`, by-reference `project` and `config`, no `lifecycle` block) and `output "inngest_flip_read_token"` (`sensitive = true`).
  - `.github/workflows/apply-web-platform-infra.yml:517-518`: already targets `-target=doppler_service_token.inngest_cutover_write` and `-target=doppler_service_token.inngest_flip_read` in the main push `apply` job.
  - `apps/web-platform/infra/.terraform.lock.hcl`: pins `registry.terraform.io/dopplerhq/doppler` at `1.21.2` (`constraints = "~> 1.21"`), where `name` on `doppler_service_token` is `ForceNew` (confirmed by repo precedents `workspaces-luks.tf:139` and `web-probe-read-token.tf:31`).
  - `apps/web-platform/infra/inngest-host-replace-preflight.test.sh`: passes 128/128 (118 mutants, 19 control rows) today; pins literal `"inngest-ci-flip-read"` at `:456,:980` and bans `*lifecycle*` at `:458`.
  - `apps/web-platform/infra/cutover-inngest-workflow.test.sh`: pins literal `name    = "inngest-cutover-write"` at `:4666` with `_EXACT_FLOOR=1111`.
  - `scripts/followthroughs/inngest-write-token-revisit-12738.sh` & `.test.sh`: checks only `-target=doppler_service_token.inngest_cutover_write` and `resource "doppler_service_token" "inngest_cutover_write"` (passes 35/35; completely unaffected by `name` or `lifecycle` edits).
  - `apps/web-platform/infra/scripts/relay-inngest-write-token.sh` & `tests/scripts/test-relay-inngest-write-token-12158.sh`: reads `TF_OUTPUT="inngest_cutover_write_token"` and checks `resource "doppler_service_token" "inngest_cutover_write"` (unaffected by `name` or `lifecycle` edits).
  - `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh` & `.test.sh`: reads `TF_OUTPUT="inngest_flip_read_token"`; `:1029` asserts `# SOLEUR-STAGE` impact text prefix `"Copies the inngest-ci-flip-read"` (unaffected when relay scripts stay untouched).
  - `tests/scripts/test-infra-privileged-tier-census.sh`, `apps/web-platform/infra/pr-stateless-plan.test.sh`, `apps/web-platform/infra/pr-plan-inert-tfvars.test.sh`, and `plugins/soleur/test/terraform-target-parity.test.ts` (624/624 pass): none pin the Doppler `name` literal of either token.
- **ADR corpus check:** ADR-320, ADR-241, ADR-282, ADR-100, and CTO ruling `2026-12-28` align with every change here; no rejected alternative is proposed.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**
1. Merging PR D with `[ack-destroy]` replaces `doppler_service_token.inngest_cutover_write` and `doppler_service_token.inngest_flip_read` on `soleur-inngest/prd` in `create_before_destroy` order (`Plan: 2 to add, 0 to change, 2 to destroy`), minting fresh keys stored only in Tier-B-readable state and revoking both pre-O3 tokens in Doppler.
2. Both Terraform resource addresses, sensitive root outputs, by-reference `project`/`config` bindings, and `-target=` allow-list entries remain unchanged so both standing O4 relay scripts and the `#12738` follow-through probe work without modification.
3. Static and mutation tests (`inngest-host-replace-preflight.test.sh` and `cutover-inngest-workflow.test.sh`) enforce the exact new `-2027-01-02` names and exact `lifecycle { create_before_destroy = true }` while rejecting `ignore_changes`, `prevent_destroy`, `create_before_destroy = false`, extra lifecycle attributes, or duplicate `lifecycle` blocks.
4. Runbooks (`inngest-server.md`, `infra-credential-tiers-8209.md`) accurately document the `2027-01-02` rotation and post-O3 token names without introducing human-run infra steps (`lint-infra-no-human-steps.py`).
5. PR D cannot merge unattended past `[ack-destroy]`: the merge requires an explicit `Operator-authorizes:` typed go after verifying an empty/non-qualifying merge queue and clean latest push `apply` job, followed immediately by Step O4's two staged relays.

**Cut List:**
- **Editing `relay-inngest-write-token.sh` or `relay-inngest-flip-read-token.sh` prose to append `-2027-01-02`** → Property 2 → Cut: neither script inspects the Doppler token `name` attribute; both bind strictly to Terraform output names (`inngest_cutover_write_token`, `inngest_flip_read_token`) and resource address (`doppler_service_token.inngest_cutover_write`), and `relay-inngest-flip-read-token.test.sh:1029` pins the family-name impact prefix. Editing them churns owner-gated operator scripts for zero functional gain.
- **Adding a new standalone token-rotation test suite or verification script (mirroring `web-probes-token-rotation.test.sh`)** → Property 3 → Cut: `inngest-host-replace-preflight.test.sh` (Guard 3) and `cutover-inngest-workflow.test.sh` already guard these two resources and run in `infra-validation.yml`; extending their existing guards avoids duplicate parsers and extra suite registration.
- **Updating `ADR-320`, `ADR-241`, `model.c4`, or `scripts/encryption-posture-ledger.json` in PR D** → Cut: CTO ruling §6 assigns ADR status transitions to PR E (after PR D + O4 + host-token rotation proof), C4 models zero per-token date suffixes (`c4-count-parity.test.sh` 13/13), and ledger entries record post-apply run IDs rather than pre-apply plans.

### Precedent Diff (Deepen-Plan §4.4)

Canonical precedent for rotating a `doppler_service_token` in `apps/web-platform/infra/` by ForceNew `name` rename with `create_before_destroy = true`:
- `apps/web-platform/infra/workspaces-luks.tf:147-156` (`workspaces-luks-boot` → `workspaces-luks-boot-2026-09-24`)
- `apps/web-platform/infra/web-probe-read-token.tf:61-70` (`web-probes-read` → `web-probes-read-2026-09-24`)

```diff
# Precedent (web-probe-read-token.tf)        vs  PR D (inngest-arm-write-token.tf & inngest-flip-read-token.tf)
 resource "doppler_service_token" "web_probes"   resource "doppler_service_token" "inngest_cutover_write" / "inngest_flip_read"
   project = "soleur"                             project = doppler_project.inngest.name         # by-reference (kept)
   config  = "prd"                                config  = doppler_environment.inngest_prd.slug # by-reference (kept)
   name    = "web-probes-read-2026-09-24"         name    = "inngest-cutover-write-2027-01-02" / "inngest-ci-flip-read-2027-01-02"
   access  = "read"                               access  = "read/write" / "read"                # unchanged
+  lifecycle {                                    lifecycle {
+    create_before_destroy = true                   create_before_destroy = true
+  }                                              }
```

Key difference verified empirically (`terraform v1.17.3`): unlike `web_probes` / `workspaces_luks` (which use string-literal `project`/`config`), our two resources use by-reference `doppler_project.inngest.name` and `doppler_environment.inngest_prd.slug`, whose parents carry `lifecycle { prevent_destroy = true }`. Empirical test confirmed `terraform plan -target=terraform_data.child` produces:
```json
{"actions":[{"addr":"terraform_data.child","actions":["create","delete"]},{"addr":"terraform_data.parent","actions":["no-op"]}],"output_actions":["update"]}
```
No `prevent_destroy` conflict occurs on the parent when replacing the child with `create_before_destroy = true`, and the sensitive root `output` updates atomically in state.

### Verify-the-Negative Pass (Deepen-Plan §4.45)

| Negative Claim | Target File(s) Grep'd | Verdict & Citation |
|---|---|---|
| Neither `inngest_cutover_write` nor `inngest_flip_read` is referenced by `apply-deploy-pipeline-fix.yml` (so no unintended replace can fire on unrelated pipeline-fix pushes) | `.github/workflows/apply-deploy-pipeline-fix.yml` | **Confirms** — 0 matches for `inngest_cutover_write`, `inngest_flip_read`, `inngest-arm-write-token`, or `inngest-flip-read-token`. |
| Neither token's `.key` is published as a `github_actions_secret` | `apps/web-platform/infra/*.tf` | **Confirms** — `inngest-arm-write-token.tf:139-142` and `inngest-flip-read-token.tf:65-68` expose only `sensitive = true` root `output` blocks; `inngest-host-replace-preflight.test.sh` Guard 3 (`tf_refs`) enforces zero `github_actions_*` publication across all roots. |
| Neither token is read by live production web hosts or the running `soleur-inngest` host | `apps/web-platform/infra/inngest-host.tf`, `apps/web-platform/infra/server.tf`, `apps/web-platform/infra/cloud-init*.yml` | **Confirms** — `inngest-host.tf:280,307` uses `inngest` (`inngest-boot`) and `inngest_flip` (`inngest-flip`); zero references to `inngest_cutover_write` or `inngest_flip_read` in any host or cloud-init file. |
| Adding `lifecycle { create_before_destroy = true }` does not trip any non-ackable HALT in `destroy-guard-filter-web-platform.jq` | `tests/scripts/lib/destroy-guard-filter-web-platform.jq`, `.github/workflows/apply-web-platform-infra.yml:750-910` | **Confirms** — `doppler_service_token` is outside `luks_passphrase_addrs`, `relay_hello_key_addrs`, `git_data_volume_addrs`, `hcloud_server`, `cloudflare_zero_trust_tunnel_cloudflared*`, and `access_family_table`; `["create", "delete"]` increments `resource_deletes` by 2 and nothing else (`destroy_count = 2`), gated strictly by `[ack-destroy]`. |
| `scripts/pr-stateless-plan.sh` and `pr-plan-inert-tfvars.test.sh` do not fail or leak token values on this diff | `scripts/pr-stateless-plan.sh`, `apps/web-platform/infra/pr-stateless-plan.test.sh`, `apps/web-platform/infra/pr-plan-inert-tfvars.test.sh` | **Confirms** — stateless plan compares only attribute names (`["name"]`) on managed resources, never values or outputs, and no variables or `.tfvars` entries change. |

## Open Code-Review Overlap

None — verified via `gh issue list --label code-review --state open --json number,title,body --limit 200` + standalone `jq` across all planned files (`inngest-arm-write-token.tf`, `inngest-flip-read-token.tf`, `inngest-host-replace-preflight.test.sh`, `cutover-inngest-workflow.test.sh`, `inngest-server.md`, `infra-credential-tiers-8209.md`). Zero matches.

## Files to Edit

1. `apps/web-platform/infra/inngest-arm-write-token.tf` — rename `doppler_service_token.inngest_cutover_write.name` to `"inngest-cutover-write-2027-01-02"`, add `lifecycle { create_before_destroy = true }`, and update stale pre-O3 header/rotation comments.
2. `apps/web-platform/infra/inngest-flip-read-token.tf` — rename `doppler_service_token.inngest_flip_read.name` to `"inngest-ci-flip-read-2027-01-02"`, add `lifecycle { create_before_destroy = true }`, and update stale pre-O3 header/rotation comments.
3. `apps/web-platform/infra/inngest-host-replace-preflight.test.sh` — update Guard 3 (`tf_viol` + `tf_refs` / tokenized HCL lifecycle checker + mutation rows `g3m11`, `g3m11b`–`g3m11e`, `g3m13`, `g3m13b`, non-canonical must-PASS `ok.g3c`, and `MIN_ASSERTIONS`/`MIN_MUTANTS` floors).
4. `apps/web-platform/infra/cutover-inngest-workflow.test.sh` — update `#9927 D2-2` token declaration assertion (`:4665-4666`) to verify exact `"inngest-cutover-write-2027-01-02"`, `access = "read/write"`, and exact `lifecycle { create_before_destroy = true }` (with zero `ignore_changes`/`prevent_destroy`/extra lifecycle attributes) via tokenized HCL check + mutation rows, bumping `_EXACT_FLOOR` from `1111` to the exact measured count.
5. `knowledge-base/engineering/operations/runbooks/inngest-server.md` — add dated `2027-01-02` rotation notes for both tokens (`inngest-cutover-write-2027-01-02`, `inngest-ci-flip-read-2027-01-02`), update stale "no standalone rotation before #14331" and `doppler configs tokens` verification comments.
6. `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md` — update dated references to `inngest-ci-flip-read` (lines `110` and `1435`) with the `2027-01-02` rename note (`inngest-ci-flip-read-2027-01-02`).

## Files to Create

None.

## Proposed Solution & Implementation Phases

### Phase 1: TDD Guard Updates (RED first, then GREEN)

1. **Update Guard 3 in `apps/web-platform/infra/inngest-host-replace-preflight.test.sh` (Decision `D1`):**
   - Replace line 456 (`case "$norm" in *' name = "inngest-ci-flip-read" '*)`) with exact pin `"inngest-ci-flip-read-2027-01-02"`.
   - Replace line 458 (`case "$norm" in *lifecycle*|*ignore_changes*) printf 'VIOL:lifecycle\n' ;; esac`) with a Python tokenized HCL checker (importing `tokenize` from `scripts/lint-doppler-description-length.py`, identical to `apps/web-platform/infra/web-probes-token-rotation.test.sh` Guard 2) inside `tf_refs` (or a dedicated helper called by `tf_viol`) that inspects `inngest-flip-read-token.tf` and emits `VIOL:lifecycle` unless ALL of:
     - `resource "doppler_service_token" "inngest_flip_read"` appears exactly once;
     - Inside that block, there is **exactly one** top-level `lifecycle { ... }` block;
     - Inside that `lifecycle` block, the **only** statement is `create_before_destroy = true` (zero `ignore_changes`, `prevent_destroy`, `replace_triggered_by`, `precondition`, `postcondition`, or any other attribute/nested block, and `create_before_destroy` is strictly `true`, not `false` or an expression);
     - Zero `lifecycle` blocks appear anywhere else in `inngest-flip-read-token.tf` (e.g., on the `output` block or a second block).
   - Update/add Guard 3 mutation rows & harness rows:
     - `g3m11`: add `ignore_changes = [name]` inside the `lifecycle` block → `VIOL:lifecycle` (RED).
     - `g3m11b`: delete the entire `lifecycle { create_before_destroy = true }` block → `VIOL:lifecycle` (RED).
     - `g3m11c`: flip `create_before_destroy = true` → `create_before_destroy = false` → `VIOL:lifecycle` (RED).
     - `g3m11d`: add `prevent_destroy = true` inside the `lifecycle` block → `VIOL:lifecycle` (RED).
     - `g3m11e`: append a second `lifecycle { ignore_changes = [access] }` block after the compliant first `lifecycle` block → `VIOL:lifecycle` (RED, second-member row).
     - `g3m13`: mutate `name = "inngest-ci-flip-read-2027-01-02"` → `name = "inngest-boot"` → `VIOL:token-name` (RED).
     - `g3m13b`: mutate `name = "inngest-ci-flip-read-2027-01-02"` → `name = "inngest-ci-flip-read"` (the pre-O3 name) → `VIOL:token-name` (RED).
     - `ok.g3c` (non-canonical must-PASS): reformat `lifecycle { create_before_destroy = true }` onto one line or with extra whitespace/comments → stays GREEN (empty violation output).
     - Dispatch-vacuity row (`g3m27c`): empty `inngest-flip-read-token.tf` or missing resource block → `VIOL:tf-missing` / `VIOL:token-resource` + `VIOL:lifecycle` (already verified alongside `g3m27`/`g3m27b`).
   - Run `bash apps/web-platform/infra/inngest-host-replace-preflight.test.sh` BEFORE editing `.tf` files and confirm it goes **RED** (`VIOL:token-name` and `VIOL:lifecycle` on unmutated `inngest-flip-read-token.tf`).

2. **Update `#9927 D2-2` token guard in `apps/web-platform/infra/cutover-inngest-workflow.test.sh` (Decision `D1`):**
   - Replace the grep-only check at `:4665-4666` with a tokenized HCL helper (reusing `scripts/lint-doppler-description-length.py`'s `tokenize` via `python3`, avoiding any new S1 `X=$(grep ...)` capture per `lint-shell-capture-exit.baseline.txt`) verifying on `apps/web-platform/infra/inngest-arm-write-token.tf` that `resource "doppler_service_token" "inngest_cutover_write"` appears exactly once and declares:
     - `project = doppler_project.inngest.name`
     - `config = doppler_environment.inngest_prd.slug`
     - `name = "inngest-cutover-write-2027-01-02"`
     - `access = "read/write"`
     - **exactly one** `lifecycle` block containing **only** `create_before_destroy = true` (rejecting absent `lifecycle`, `create_before_destroy = false`, `ignore_changes`, `prevent_destroy`, extra lifecycle attributes, or a second `lifecycle` block).
   - Add targeted mutation & must-PASS assertions against temporary copies of `inngest-arm-write-token.tf` (deleted `lifecycle`, `create_before_destroy = false`, added `ignore_changes = [name]`, added second `lifecycle` block, reverted `name` to `"inngest-cutover-write"`, empty file dispatch check, and non-canonical single-line `lifecycle { create_before_destroy = true }` must-PASS).
   - Bump `_EXACT_FLOOR` from `1111` to the exact measured assertion count and document the delta in the floor changelog comment.

### Phase 2: Terraform Token Renames + `create_before_destroy`

1. **`apps/web-platform/infra/inngest-arm-write-token.tf`:**
   ```hcl
   resource "doppler_service_token" "inngest_cutover_write" {
     project = doppler_project.inngest.name         # by-reference (builds the dep edge; NOT a bare string literal)
     config  = doppler_environment.inngest_prd.slug # by-reference (NOT "prd")
     name    = "inngest-cutover-write-2027-01-02"
     access  = "read/write"

     lifecycle {
       create_before_destroy = true
     }
   }
   ```
   - Update stale comments in `inngest-arm-write-token.tf` (header `State storage` and `#12158` `Rotation / staleness` paragraphs): note O3 completion (`2027-01-02`, `#14331` comment `8303036602`: old Tier-A pair revoked, state is Tier-B-only), record the `2027-01-02` ForceNew rename rotation from `inngest-cutover-write` to `inngest-cutover-write-2027-01-02` with `create_before_destroy = true` (`[ack-destroy]`), note that reverting a rename mints a third token (roll forward with a new date suffix instead), and keep the post-rotation relay requirement (`relay-inngest-write-token.sh`).

2. **`apps/web-platform/infra/inngest-flip-read-token.tf`:**
   ```hcl
   resource "doppler_service_token" "inngest_flip_read" {
     project = doppler_project.inngest.name         # by-reference (builds the dep edge; NOT a bare string literal)
     config  = doppler_environment.inngest_prd.slug # by-reference (NOT "prd")
     name    = "inngest-ci-flip-read-2027-01-02"    # distinct from inngest-boot, inngest-cutover-write-* and the on-host inngest-flip
     access  = "read"

     lifecycle {
       create_before_destroy = true
     }
   }
   ```
   - Update stale comments in `inngest-flip-read-token.tf` (`What access = "read" buys...` and `Rotation waits for #14331`): record O3 closure (`2027-01-02`, `#14331` comment `8303036602`), document the `2027-01-02` rename rotation with `create_before_destroy = true` (`[ack-destroy]`), note that reverting a rename mints a third token, and keep the post-rotation relay requirement (`relay-inngest-flip-read-token.sh`).

3. **Runbooks:**
   - `knowledge-base/engineering/operations/runbooks/inngest-server.md`: update lines around `:202`, `:309`, `:369` with a dated `2027-01-02 (#14331 PR D)` note recording the rename to `inngest-ci-flip-read-2027-01-02` and `inngest-cutover-write-2027-01-02` after O3 closed Tier-A state exposure, updating the `doppler configs tokens` verification expectation so it expects the `-2027-01-02` names and absence of the old pre-O3 names. Keep every existing `lint-infra-ignore` region balanced and run `python3 scripts/lint-infra-no-human-steps.py --changed`.
   - `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`: update lines `:110` and `:1435` with a dated `2027-01-02 (#14331 PR D)` parenthetical noting the rotated Doppler token name `inngest-ci-flip-read-2027-01-02`.

### Phase 3: Verification, `[ack-destroy]` Commit & Post-Merge O4 Sequencing

1. **Run all affected verification suites locally:**
   - `bash apps/web-platform/infra/inngest-host-replace-preflight.test.sh` (verify new `MIN_ASSERTIONS` and `MIN_MUTANTS` floors)
   - `bash apps/web-platform/infra/cutover-inngest-workflow.test.sh` (last measured `43.5 s`; verify `_EXACT_FLOOR` exact match)
   - `bash scripts/followthroughs/inngest-write-token-revisit-12738.test.sh`
   - `bash tests/scripts/test-relay-inngest-write-token-12158.sh`
   - `bash apps/web-platform/infra/scripts/relay-inngest-flip-read-token.test.sh`
   - `bash apps/web-platform/infra/pr-stateless-plan.test.sh --projection-only` and `bash apps/web-platform/infra/pr-plan-inert-tfvars.test.sh`
   - `bun test plugins/soleur/test/terraform-target-parity.test.ts` (last measured `38.2 s`)
   - `python3 scripts/lint-doppler-description-length.py`
   - `python3 scripts/lint-infra-no-human-steps.py --changed`
   - `bash scripts/guard-vacuity-floor.test.sh` (affected check for promoted `inngest-host-replace-preflight.test.sh`)
   - `terraform -chdir=apps/web-platform/infra fmt -check inngest-arm-write-token.tf inngest-flip-read-token.tf`
   - CI's required `test` check and `infra-validation.yml` (`plan`, `deploy-script-tests`, `sentry-destroy-required`, `rundevoo-destroy-required`) on the pushed head.
2. **Branch commit message `[ack-destroy]` contract:**
   - The implementation commit that renames the two tokens includes `[ack-destroy]` on its own line in the commit body (matching `#14722` precedent):
     ```text
     security(infra): rotate CI Inngest Doppler tokens via create_before_destroy rename (Ref #14331)

     Expected apply-web-platform-infra.yml plan: 2 to add, 0 to change, 2 to destroy
     (doppler_service_token.inngest_cutover_write and doppler_service_token.inngest_flip_read).

     [ack-destroy]
     ```
   - Because the repository uses `squash_merge_commit_message = "COMMIT_MESSAGES"`, GitHub preserves that own-line `[ack-destroy]` in the squash commit on `main`, where `apply-web-platform-infra.yml` matches `(^|$'\n')\[ack-destroy\]($|$'\n')` across `ALL_MSGS`.
3. **Pre-enqueue queue rule & owner go (`## Operator Holds`):**
   - Immediately before asking for the owner's typed go and enqueueing PR D:
     - Read EVERY entry of `repository.mergeQueue(branch:"main").entries(first:100)` (assert `hasNextPage == false` and `nodes.length == totalCount`); confirm zero entries ahead of PR D carry `[skip-web-platform-apply]` or touch `apply-web-platform-infra.yml` push paths.
     - Read the newest push run of `apply-web-platform-infra.yml` on `main` and confirm its `apply` job is `conclusion == "success"` (not `skipped`, not in-flight).
     - Read the newest `scheduled-terraform-drift.yml` run on `main` and confirm zero pending targeted push-apply drift, reboot-forcing updates, or host retirements on `web-platform`.
4. **Post-merge verification & immediate Step O4 (outside PR D's diff):**
   - Watch PR D's push run of `apply-web-platform-infra.yml` on `main` and confirm `Plan: 2 to add, 0 to change, 2 to destroy` and `Apply complete! Resources: 2 added, 0 changed, 2 destroyed.` for `doppler_service_token.inngest_cutover_write` and `doppler_service_token.inngest_flip_read`.
   - Execute **Step O4** straight after PR D's push apply succeeds (per CTO ruling §6, one harness-approved go per relay write stage):
     - O4a: `bash apps/web-platform/infra/scripts/relay-inngest-write-token.sh --stage preflight` → `--stage relay-env-secret` (plan) → harness-approved `--stage relay-env-secret --apply --plan-digest <d>` → `--stage verify`.
     - O4b: `bash apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh --stage preflight` → `--stage relay-tierb-secret` (plan) → harness-approved `--stage relay-tierb-secret --apply --plan-digest <d>` → `--stage verify` (`tierb_copy=equal`, `evidence=confirmed`).
   - Confirm via `doppler configs tokens -p soleur-inngest -c prd --json | jq -r '.[].name' | sort` that `inngest-cutover-write-2027-01-02` and `inngest-ci-flip-read-2027-01-02` are present and old `inngest-cutover-write` and `inngest-ci-flip-read` are absent, and record the receipt on `#14331`.

## Infrastructure (IaC)

### Terraform changes
- **Existing root:** `apps/web-platform/infra/` (R2 backend `soleur-terraform-state`, key `web-platform/terraform.tfstate`, Soleur account endpoint).
- **Modified resources (2 existing, 0 added, 0 removed from config):**
  - `doppler_service_token.inngest_cutover_write` (`apps/web-platform/infra/inngest-arm-write-token.tf`): `name = "inngest-cutover-write-2027-01-02"`, `lifecycle { create_before_destroy = true }`.
  - `doppler_service_token.inngest_flip_read` (`apps/web-platform/infra/inngest-flip-read-token.tf`): `name = "inngest-ci-flip-read-2027-01-02"`, `lifecycle { create_before_destroy = true }`.
- **Providers & pins:** `registry.terraform.io/dopplerhq/doppler` locked at `1.21.2` (`~> 1.21`) in `apps/web-platform/infra/.terraform.lock.hcl`; Terraform `1.10.5` pinned in `.github/workflows/apply-web-platform-infra.yml`.
- **Variables:** Zero new variables added (`hr-tf-variable-no-operator-mint-default`); `apply-web-platform-infra.yml` already injects `DOPPLER_TOKEN_TF` and Tier-B R2 state credentials (`TF_STATE_AWS_*`) via `.github/actions/infra-credentials` under `environment: infra-privileged`.

### Apply path
- **Chosen path:** Existing per-merge CI push apply (`.github/workflows/apply-web-platform-infra.yml`, job `apply`, `environment: infra-privileged`) with `[ack-destroy]` on its own line in a branch commit body. Both resources are already in the `-target=` allow-list (`apply-web-platform-infra.yml:517-518`).
- **Expected plan & blast radius:** `Plan: 2 to add, 0 to change, 2 to destroy` (create-before-destroy replace of the two Doppler service tokens). Zero host replacements, zero SSH provisioner fires, zero running-service downtime. Between push apply and Step O4, only rare owner-dispatched `cutover-inngest.yml` (`op=rollback`/`op=resume`) and `apply_target=inngest-host-replace` fail closed until O4 relays the fresh keys.

### Host fan-out
- None — neither `doppler_service_token.inngest_cutover_write` nor `doppler_service_token.inngest_flip_read` has a `terraform_data` SSH provisioner or feeds any host `user_data`.

### Distinctness / drift safeguards
- Both tokens remain scoped by-reference to the isolated `soleur-inngest/prd` project/environment (`doppler_project.inngest.name`, `doppler_environment.inngest_prd.slug`) with zero `ignore_changes` (enforced by Guard 1 and Guard 2 below).
- State storage: `.key` values land in `soleur-terraform-state/web-platform/terraform.tfstate` (Tier-B-only since Step O3 revoked old Tier-A pair `83d6221c` on `2027-01-02`).
- Deposed-object note: if Doppler's create succeeds and delete of an old token fails mid-apply, Terraform keeps the old token as a deposed object in state, and the next push apply halts on the unacked delete until acknowledged or cleared.

### Vendor-tier reality check
- Doppler allows multiple service tokens with distinct `name`s simultaneously on the same config (`soleur-inngest/prd`), which is why `create_before_destroy = true` paired with a ForceNew `name` rename succeeds on the current Doppler tier (already proven in production by `workspaces-luks-boot-2026-09-24` and `web-probes-read-2026-09-24`).

## Architecture Decision (ADR/C4)

- **ADR:** No ADR created or amended in PR D. The binding architectural decision is already recorded in `ADR-320` (`adopting`), `ADR-241`, and the `2026-12-28` CTO ruling (`cto-ruling-2026-12-28.md` §§3, 6). Per CTO ruling §6, `ADR-320` (`adopting → accepted`) and `ADR-241` residual R2 closure land in **PR E** once host-token rotation rehearsal also completes.
- **C4 views:** No C4 impact. All three C4 source files (`knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, `spec.c4`) were read in full and verified against:
  - **(a) External human actors:** `founder` (owner authorizing merge + O4 relays) — already modeled; unchanged.
  - **(b) External systems / vendors:** `doppler`, `github`, `cloudflare` (R2 state backend) — all already modeled; no new vendor or integration.
  - **(c) Containers / data stores:** `platform.infra.inngest` and `platform.infra.inngestRedis` — unchanged; neither token changes topology or storage boundary.
  - **(d) Actor↔surface access relationships:** `cutover-inngest.yml` (`inngest-cutover` environment) and `apply-web-platform-infra.yml` (`infra-privileged` Tier-B loader opt-in) retain identical read/write and read-only edges to `doppler` (`soleur-inngest/prd`).
  - **Embedded-count parity check:** `bash plugins/soleur/test/c4-count-parity.test.sh` ran live in this worktree and passed **13/13** (`Failed: 0`).

## Downtime & Cutover

- **Affected surfaces:**
  - **Live production web platform & dedicated Inngest scheduler (`soleur-inngest`):** **Zero downtime.** Neither running web hosts nor the running Inngest host authenticate with `inngest_cutover_write` or `inngest_flip_read` (the host uses `inngest-boot` and `inngest-flip`, untouched here).
  - **CI control-plane dispatches (`cutover-inngest.yml` `op=rollback`/`op=resume`, and `apply-web-platform-infra.yml` `apply_target=inngest-host-replace`):** Both dispatches are rare, owner-initiated operations (not automated cron/request paths). Between PR D's merge push apply (which revokes the old keys) and Step O4 (which relays the new keys to GitHub environment `inngest-cutover` and Tier-B `soleur-infra-privileged/prd`), both dispatches fail closed cleanly (`verdict=write_token_stale` and `names list exit` / `tierb_copy=unequal`).
- **Zero-downtime-first path evaluated:**
  - Doppler-side atomicity uses `lifecycle { create_before_destroy = true }` with a new distinct `name`, so Terraform creates each new token before revoking the old one (preventing a failed create from deleting the existing token).
  - Full zero-gap overlap on the consumer copies (GitHub environment secret + Tier-B Doppler key) is impossible in one single Terraform apply because (a) the Terraform GitHub App receives `403` on environment secrets and (b) ADR-241 D3 forbids Terraform from writing directly to `soleur-infra-privileged/prd`. Therefore, the two-step sequence (PR D push apply → immediate Step O4 relays in the same sitting, per CTO ruling §6) is the minimal bounded window (~2–5 minutes of fail-closed control-plane unavailability, zero user-facing impact).
- **Per-stage verification & rollback:**
  - Stage 1 (PR D merge push apply): verify `Apply complete! Resources: 2 added, 0 changed, 2 destroyed.` in `apply-web-platform-infra.yml`.
  - Stage 2 (O4a write relay): `relay-inngest-write-token.sh` `preflight` → `relay-env-secret` plan/apply → `verify` (exits `0`, recorded SHA-256 matches Terraform output).
  - Stage 3 (O4b flip-read relay): `relay-inngest-flip-read-token.sh` `preflight` → `relay-tierb-secret` plan/apply → `verify` (`tierb_copy=equal`, `evidence=confirmed`).
  - **Rollback note:** Reverting PR D's rename is **not** a restore of the revoked old keys — Terraform treats reverting `name` as a second ForceNew rename that mints a third key pair (requiring `[ack-destroy]` and re-running both O4 relays). If a rotated token is ever bad, roll forward with a new date/counter suffix (e.g. `-2027-01-02-b`) and re-run O4.

## User-Brand Impact

- **If this lands broken, the user experiences:** Emergency Inngest cutover recovery (`op=rollback` / `op=resume`) or dedicated Inngest host replacement (`inngest-host-replace`) fails closed, delaying recovery of background agent/cron automation for all users if an Inngest incident occurs during an unrepaired staleness window; worse, an accidental `[ack-destroy]` coalesced with an unrelated pending delete in the merge queue could destroy unrelated production infrastructure serving `app.soleur.ai`.
- **If this leaks, the user's workflow and data are exposed via:** Both rotated tokens authenticate against `soleur-inngest/prd`, which holds `INNGEST_REDIS_LUKS_KEY` (the sole-copy Redis AOF volume passphrase containing user prompts and agent run state), `INNGEST_POSTGRES_URI` (direct read/write Postgres DSN), `INNGEST_TLS_KEY`, and `INNGEST_SIGNING_KEY`/`INNGEST_EVENT_KEY`. Leaving the pre-O3 keys unrotated preserves any attacker's earlier Tier-A state copy; conversely, leaking a newly minted key through logs, a repo secret, or an unguarded `ignore_changes` drift would re-open full read/write access to `soleur-inngest/prd`.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Both tokens can read `soleur-inngest/prd` (containing `INNGEST_REDIS_LUKS_KEY` and `INNGEST_POSTGRES_URI`, where user prompts and scheduled-job state live) and PR D merges with `[ack-destroy]` on the production `apply-web-platform-infra.yml` path, so a single leaked credential or mis-scoped destroy compromises user confidentiality or live platform availability immediately rather than only in aggregate.
- **Sign-off & review enforcement:** `requires_cpo_signoff: true` is declared in frontmatter (CPO sign-off required before `soleur:work`), and `soleur:engineering:review:user-impact-reviewer` will run automatically at `soleur:review` time alongside the escalated `single-user incident` panel.

## Observability

```yaml
liveness_signal:
  what: "PR D push apply of apply-web-platform-infra.yml (2 added, 0 changed, 2 destroyed) plus post-merge O4 relay verify stages (relay-inngest-write-token.sh verify + relay-inngest-flip-read-token.sh verify tierb_copy=equal, evidence=confirmed) and write-token / flip-read fail-closed preflights on cutover-inngest.yml and apply_target=inngest-host-replace"
  cadence: "Per merge push apply + per O4 relay verification + every cutover-inngest.yml (op=rollback/resume) and inngest-host-replace dispatch"
  alert_target: "GitHub Actions run failure notification (notify-apply-failure job -> ops email / Sentry / GitHub issue mirror) and fail-closed workflow step errors"
  configured_in: ".github/workflows/apply-web-platform-infra.yml, .github/workflows/cutover-inngest.yml, apps/web-platform/infra/scripts/relay-inngest-write-token.sh, apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh"

error_reporting:
  destination: "GitHub Actions apply-web-platform-infra.yml notify-apply-failure job + workflow ::error:: annotations (verdict=write_token_stale / verdict=write_token_unverified / verdict=inngest_flip_read_token_* / SOLEUR_RELAY_VERDICT)"
  fail_loud: "apply-web-platform-infra.yml exits 1 on unacked destroy or failed Doppler replace; cutover-inngest.yml fails closed with verdict=write_token_stale (exit 3/4) before touching Doppler; inngest_host_replace fails closed on inherited-done preflight if Tier-B copy is stale or dead"

failure_modes:
  - mode: "PR D merge commit omits own-line [ack-destroy], or a coalesced merge-queue PR injects [skip-web-platform-apply]"
    detection: "apply-web-platform-infra.yml plan step fails loudly with 'terraform plan shows 2 destructive change(s)' or preflight skips apply (verified in post-merge job status check)"
    alert_route: "notify-apply-failure job + post-merge apply check before O4"
  - mode: "Step O4 relay not run (or failed) after PR D push apply, leaving GitHub environment secret or Tier-B Doppler copy pointing at revoked pre-O3 key"
    detection: "relay-inngest-write-token.sh --stage verify fails stale-hash check; relay-inngest-flip-read-token.sh --stage verify reports tierb_copy=unequal; cutover-inngest.yml refuses verdict=write_token_stale; inngest-host-replace plan_only rehearsal fails inherited-done names-list read"
    alert_route: "Immediate O4 verify output + workflow failure annotation"
  - mode: "Doppler create succeeds but delete of old token fails mid-apply, leaving a deposed object in state"
    detection: "apply-web-platform-infra.yml exits non-zero in leg1_apply; subsequent push apply halts on unacked delete; doppler configs tokens lists both old and -2027-01-02 names"
    alert_route: "notify-apply-failure job + post-O4 doppler configs tokens read"

logs:
  where: "GitHub Actions run logs for apply-web-platform-infra.yml (values masked via sensitive = true; Acked destroy group lists resource addresses only) and local git-ignored bootstrap-runs.jsonl beside each relay script (digests/status only, never token values)"
  retention: "90 days in GitHub Actions logs; local relay ledger retained per checkout"

discoverability_test:
  command: python3 -c "import pathlib,sys; a=pathlib.Path('apps/web-platform/infra/inngest-arm-write-token.tf').read_text(); b=pathlib.Path('apps/web-platform/infra/inngest-flip-read-token.tf').read_text(); ok=('inngest-cutover-write-2027-01-02' in a and 'create_before_destroy = true' in a and 'inngest-ci-flip-read-2027-01-02' in b and 'create_before_destroy = true' in b); print('OK' if ok else 'DRIFT'); sys.exit(0 if ok else 1)"
  expected_output: "OK"
```

## Encryption Posture

```yaml
at_rest:
  - store: "cloudflare_r2_bucket.terraform_state (soleur-terraform-state/web-platform/terraform.tfstate)"
    mechanism: "provider-managed:Cloudflare R2 AES-256-GCM server-side encryption (SSE-S3 default, Cloudflare R2 Data Security docs https://developers.cloudflare.com/r2/reference/data-security/ retrieved_on=2026-12-30)"
    symmetric_key_bits: 256
    pqc_status: "symmetric-256-grover-safe"
    evidence: "scripts/encryption-posture-ledger.json:r2.terraform_state_backend"
    defends_against: "Physical disk seizure or media reuse at Cloudflare R2 storage nodes"
    does_not_defend: "A holder of the Tier-B R2 state key pair (TF_STATE_AWS_*, soleur-infra-privileged/prd) or any pre-O3 copy extracted before 2027-01-02 revocation of 83d6221c/5632610c"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:R2 server-side encryption is provider-managed and verified via Cloudflare security attestation rather than client ciphertext readback"
  - store: "doppler_project.inngest / doppler_environment.inngest_prd (soleur-inngest/prd service token store)"
    mechanism: "provider-managed:Doppler AES-256-GCM envelope encryption (Doppler Security Architecture https://docs.doppler.com/docs/security retrieved_on=2026-12-30)"
    symmetric_key_bits: 256
    pqc_status: "symmetric-256-grover-safe"
    evidence: "apps/web-platform/infra/inngest-arm-write-token.tf:doppler_service_token.inngest_cutover_write"
    defends_against: "Offline database or backup disclosure of Doppler service token hashes and config secrets"
    does_not_defend: "A leaked live Doppler service token value (dp.st.*), a compromised Tier-B runner, or a leaked DOPPLER_TOKEN_TF workplace credential"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:Doppler server-side storage encryption is provider-managed and verified via vendor attestation"

in_transit:
  - connection: "GitHub Actions apply-web-platform-infra.yml -> Doppler API (api.doppler.com) & Cloudflare R2 S3 endpoint (66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com)"
    enforced_at: "apps/web-platform/infra/main.tf:backend_s3"
    tls: "HTTPS TLS 1.3 (Cloudflare R2 edge negotiates X25519MLKEM768 hybrid PQC when client supports it; Go stdlib crypto/tls in Terraform 1.10.5 and Doppler provider 1.21.2 enforces system CA verification with TLS 1.2+ fallback)"
    min_tls_version: "1.2"
    cert_verification: "on"
    pqc_kex: "vendor-blocked"
    pqc_evidence: "Terraform 1.10.5 (Go 1.23) + dopplerhq/doppler 1.21.2 use vendor-compiled Go crypto/tls; Cloudflare R2 supports X25519MLKEM768 while api.doppler.com PQC KEX support is vendor-controlled (tracked under ADR-343 provider probe)"
    does_not_defend: "Compromised runner memory/environment, or an attacker holding a valid Tier-B R2 or Doppler credential"
    disclosed_as: "not-publicly-claimed"
```

## Guard Contract

### Guard 1 — `doppler_service_token.inngest_flip_read` name & `create_before_destroy` lifecycle invariant (`inngest-host-replace-preflight.test.sh` Guard 3)

**Property.** `apps/web-platform/infra/inngest-flip-read-token.tf` declares `doppler_service_token.inngest_flip_read` with exact `name = "inngest-ci-flip-read-2027-01-02"`, `access = "read"`, by-reference `project`/`config`, and a single `lifecycle` block whose sole attribute is `create_before_destroy = true` (zero `ignore_changes`, `prevent_destroy`, `create_before_destroy = false`, extra lifecycle attributes, or duplicate `lifecycle` blocks).

**Assembly.** Structural HCL tokenization chokepoint: `tf_viol` in `apps/web-platform/infra/inngest-host-replace-preflight.test.sh` delegates lifecycle inspection to a Python token walker importing `tokenize` from `scripts/lint-doppler-description-length.py` across the entire `inngest-flip-read-token.tf` file (parsing every top-level block and every nested `lifecycle` block at arbitrary formatting/whitespace, ignoring `#`/`//`/`/* */` comments), paired with `tf_refs`'s repo-wide `.tf`/`.tf.json` walk and `tf_viol`'s exact normalized attribute checks.

**Threat model.** accidental drift (a future edit deleting `create_before_destroy`, re-introducing `ignore_changes` or `prevent_destroy`, reverting `name` to the pre-O3 value, or colliding with a sibling token name on `soleur-inngest/prd`). Accepted residual: a `.tf` override file in another directory outside the web-platform root is outside `tf_viol`'s single-file scope (covered instead by `tf_refs` and `pr-stateless-plan.test.sh`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `g3m11`: insert `ignore_changes = [name]` inside `lifecycle` of `doppler_service_token.inngest_flip_read` | RED (`VIOL:lifecycle`) |
| 2 | `g3m11b`: delete the entire `lifecycle { create_before_destroy = true }` block | RED (`VIOL:lifecycle`) |
| 3 | `g3m11c`: flip `create_before_destroy = true` to `create_before_destroy = false` | RED (`VIOL:lifecycle`) |
| 4 | `g3m11d`: add `prevent_destroy = true` beside `create_before_destroy = true` inside `lifecycle` | RED (`VIOL:lifecycle`) |
| 5 | `g3m11e` (second-member row): append a second `lifecycle { ignore_changes = [access] }` block after the compliant first `lifecycle` block | RED (`VIOL:lifecycle`) |
| 6 | `g3m13` & `g3m13b`: mutate `name` to `"inngest-boot"` (collision) or `"inngest-ci-flip-read"` (pre-O3 name) | RED (`VIOL:token-name`) |
| 7 | `g3m27` / `g3m27b` / empty-file dispatch row: run `tf_viol` against an empty file or empty infra root (dispatch vacuity) | RED (`VIOL:tf-missing` / `VIOL:tf-scan-empty`) |
| 8 | Harness row (suite mutation): lowering `MIN_ASSERTIONS` or `MIN_MUTANTS` / dropping a check trips `guard-vacuity-floor.test.sh` or the `printf`+`exit 1` floor | RED |
| 9 | Harness row (non-canonical must-PASS `ok.g3c`): reformat `lifecycle { create_before_destroy   =   true }` onto one line with trailing comment | GREEN (empty output) |

### Guard 2 — `doppler_service_token.inngest_cutover_write` name & `create_before_destroy` lifecycle invariant (`cutover-inngest-workflow.test.sh` D2-2 check)

**Property.** `apps/web-platform/infra/inngest-arm-write-token.tf` declares `doppler_service_token.inngest_cutover_write` with exact `name = "inngest-cutover-write-2027-01-02"`, `access = "read/write"`, by-reference `project`/`config`, and a single `lifecycle` block whose sole attribute is `create_before_destroy = true` (zero `ignore_changes`, `prevent_destroy`, `create_before_destroy = false`, extra lifecycle attributes, or duplicate `lifecycle` blocks).

**Assembly.** Structural HCL tokenization chokepoint: a Python helper in `apps/web-platform/infra/cutover-inngest-workflow.test.sh` (importing `tokenize` from `scripts/lint-doppler-description-length.py`) parses every top-level block in the target `.tf` file, locates `resource "doppler_service_token" "inngest_cutover_write"`, and validates all four attributes plus exact `lifecycle` block cardinality and contents (no regex-fragile `awk` formatting assumptions).

**Threat model.** accidental drift (reverting `name` to `"inngest-cutover-write"`, removing `create_before_destroy = true`, adding `ignore_changes` or `prevent_destroy`, or changing `access`). Accepted residual: cross-file override blocks in `.tf.json` are outside this single-file helper and are refused by `apply-refusals.sh` at apply time.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete `lifecycle { create_before_destroy = true }` from a temp copy of `inngest-arm-write-token.tf` | RED |
| 2 | Flip `create_before_destroy = true` to `create_before_destroy = false` | RED |
| 3 | Add `ignore_changes = [name]` inside `lifecycle` | RED |
| 4 | Append a second `lifecycle { prevent_destroy = true }` block after the compliant first `lifecycle` block (second-member row) | RED |
| 5 | Revert `name` to `"inngest-cutover-write"` | RED |
| 6 | Pass an empty `.tf` file (dispatch-vacuity row — 0 matching resource blocks must fail, never pass) | RED |
| 7 | Harness row (suite mutation): adding or removing an `assert` without updating `_EXACT_FLOOR` fails the exact-floor gate | RED |
| 8 | Harness row (non-canonical must-PASS): reformat `lifecycle { create_before_destroy   =   true }` onto one line with comments | GREEN |

## Operator Holds

- Hold: Operator-authorizes: merge PR `#15155` (`#14331` PR D) with `[ack-destroy]` after live queue-rule verification confirms zero merge-queue entries ahead carry `[skip-web-platform-apply]` or `apply-web-platform-infra.yml` push paths, the newest push run of `apply-web-platform-infra.yml` on `main` has `apply=success`, and latest `scheduled-terraform-drift.yml` shows zero pending targeted drift (triggers live `2 added, 2 destroyed` Doppler token rotation on `soleur-inngest/prd`, followed straight away in the same sitting by Step O4's two harness-approved relay write stages `relay-inngest-write-token.sh` and `relay-inngest-flip-read-token.sh`).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[brief] rotate the two CI Doppler service tokens on soleur-inngest/prd (`doppler_service_token.inngest_cutover_write` and `doppler_service_token.inngest_flip_read`) by renaming their `name` attribute with `lifecycle { create_before_destroy = true }` (producing 2 added, 2 destroyed on merge push apply via `[ack-destroy]`), per the binding CTO design ruling in `cto-ruling-2026-12-28.md` sections 3, 4, and 6." | Phase 2 (`inngest-arm-write-token.tf`, `inngest-flip-read-token.tf`) + Phase 3 (`[ack-destroy]` commit + queue-rule merge) | mapped |
| 2 | "[brief] Ref #14331 — do NOT close #14331; PR E closes it" | Overview Hard Boundaries + Phase 3 commit body (`Ref #14331`, no `closes:` frontmatter key) | mapped |
| 3 | "[brief] verify whether existing tests or scripts hardcode the old token names `inngest-cutover-write` or `inngest-ci-flip-read`!" | Research Insights + Phase 1 (`inngest-host-replace-preflight.test.sh` Guard 3 + `cutover-inngest-workflow.test.sh` D2-2) | mapped |
| 4 | "[brief] After PR D merges, Step O4 will run both owner-gated relay scripts (`apps/web-platform/infra/scripts/relay-inngest-write-token.sh` and `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh`) to copy the newly minted tokens to GitHub environment `inngest-cutover` and Tier-B Doppler `soleur-infra-privileged/prd`." | Phase 3 step 4 + Downtime & Cutover + Operator Holds (post-merge sequence; zero changes needed to relay scripts) | mapped |
| 5 | "[issue #14331] `inngest` and `inngest_flip` are host credentials; their move needs an Inngest host replace (owner-gated)." | — | descoped — justification: CTO ruling `2026-12-28` §§3 & 6 assigns `inngest` and `inngest_flip` rotation to PR E and `#14370`, explicitly outside PR D. |
| 6 | "[issue #14331] Sweep inventory: the root holds 16 `doppler_service_token` resources in total; list the other 11 and classify each against ADR-320 decision 1." | — | descoped — justification: Already completed in `cto-ruling-2026-12-28.md` §5; all 11 are closed via O3 Tier-A state-bucket revocation and not rotated here. |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/infra/inngest-arm-write-token.tf` edit | ask 1 ("rotate the two CI Doppler service tokens on soleur-inngest/prd (`doppler_service_token.inngest_cutover_write` and `doppler_service_token.inngest_flip_read`) by renaming their `name` attribute with `lifecycle { create_before_destroy = true }`") | asked |
| `apps/web-platform/infra/inngest-flip-read-token.tf` edit | ask 1 ("rotate the two CI Doppler service tokens on soleur-inngest/prd (`doppler_service_token.inngest_cutover_write` and `doppler_service_token.inngest_flip_read`) by renaming their `name` attribute with `lifecycle { create_before_destroy = true }`") | asked |
| `apps/web-platform/infra/inngest-host-replace-preflight.test.sh` Guard 3 update | ask 3 ("verify whether existing tests or scripts hardcode the old token names `inngest-cutover-write` or `inngest-ci-flip-read`!") | asked |
| `apps/web-platform/infra/cutover-inngest-workflow.test.sh` D2-2 update | ask 3 ("verify whether existing tests or scripts hardcode the old token names `inngest-cutover-write` or `inngest-ci-flip-read`!") | asked |
| `knowledge-base/engineering/operations/runbooks/inngest-server.md` & `infra-credential-tiers-8209.md` dated rotation notes | — | inferred — justification: both runbooks name the old literals `inngest-cutover-write` / `inngest-ci-flip-read` in post-rotation verification commands (`inngest-server.md:202,309,369`, `infra-credential-tiers-8209.md:110,1435`); leaving them stale would tell an operator the rotated `-2027-01-02` tokens are wrong or that rotation still waits for `#14331`. |
| `[ack-destroy]` own-line commit body + pre-enqueue queue-rule check | ask 1 ("producing 2 added, 2 destroyed on merge push apply via `[ack-destroy]`, per the binding CTO design ruling in `cto-ruling-2026-12-28.md` sections 3, 4, and 6") | asked |

### Split Assessment

- Subsystems touched: 2 — `apps/web-platform`, `knowledge-base`
- Planned files: 6 | Estimated changed lines: ~180
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] `apps/web-platform/infra/inngest-arm-write-token.tf` declares `resource "doppler_service_token" "inngest_cutover_write"` with `project = doppler_project.inngest.name`, `config = doppler_environment.inngest_prd.slug`, `name = "inngest-cutover-write-2027-01-02"`, `access = "read/write"`, and `lifecycle { create_before_destroy = true }` (zero `ignore_changes` or `prevent_destroy`), keeping `output "inngest_cutover_write_token"` (`sensitive = true`) unchanged.
- [ ] `apps/web-platform/infra/inngest-flip-read-token.tf` declares `resource "doppler_service_token" "inngest_flip_read"` with `project = doppler_project.inngest.name`, `config = doppler_environment.inngest_prd.slug`, `name = "inngest-ci-flip-read-2027-01-02"`, `access = "read"`, and `lifecycle { create_before_destroy = true }` (zero `ignore_changes` or `prevent_destroy`), keeping `output "inngest_flip_read_token"` (`sensitive = true`) unchanged.
- [ ] `apps/web-platform/infra/inngest-host-replace-preflight.test.sh` passes (`exit 0`) with Guard 3 enforcing exact `"inngest-ci-flip-read-2027-01-02"` and tokenized exact `lifecycle { create_before_destroy = true }`, covering all 9 Guard 1 mutation/harness rows, with `MIN_ASSERTIONS` and `MIN_MUTANTS` raised to exact measured counts.
- [ ] `apps/web-platform/infra/cutover-inngest-workflow.test.sh` passes (`exit 0`) with tokenized Guard 2 checking `inngest_cutover_write` exact `"inngest-cutover-write-2027-01-02"`, `access = "read/write"`, and exact `lifecycle { create_before_destroy = true }`, covering all 8 Guard 2 mutation/harness rows, with `_EXACT_FLOOR` raised to the exact measured count and zero new `lint-shell-capture-exit` S1 violations.
- [ ] All sibling suites pass untouched: `scripts/followthroughs/inngest-write-token-revisit-12738.test.sh`, `tests/scripts/test-relay-inngest-write-token-12158.sh`, `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.test.sh`, `apps/web-platform/infra/pr-stateless-plan.test.sh --projection-only`, `apps/web-platform/infra/pr-plan-inert-tfvars.test.sh`, `plugins/soleur/test/terraform-target-parity.test.ts`, `scripts/guard-vacuity-floor.test.sh`, `scripts/lint-doppler-description-length.py`, and `scripts/lint-infra-no-human-steps.py --changed`.
- [ ] `knowledge-base/engineering/operations/runbooks/inngest-server.md` and `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md` carry dated `2027-01-02` rotation notes naming `inngest-cutover-write-2027-01-02` and `inngest-ci-flip-read-2027-01-02`, and pass `python3 scripts/lint-infra-no-human-steps.py --changed`.
- [ ] Hard boundaries hold (`git diff --name-only origin/main...HEAD` has zero edits to `apps/web-platform/infra/inngest-host.tf`, `apps/web-platform/infra/scripts/relay-inngest-*.sh`, `.github/workflows/apply-web-platform-infra.yml`, `ADR-320`, `ADR-241`, `model.c4`, or `scripts/encryption-posture-ledger.json`; PR body and commits use `Ref #14331` and zero auto-close keywords for `#14331`).
- [ ] The implementation commit carries `[ack-destroy]` on its own line in the commit body; pre-enqueue queue-rule verification confirms zero qualifying merge-queue entries ahead, newest push `apply-web-platform-infra.yml` `apply=success`, and clean latest `scheduled-terraform-drift.yml`; PR D merges only on the owner's typed go (`Operator-authorizes:`).
- [ ] Post-merge verification (recorded on `#14331`): `apply-web-platform-infra.yml` push run completes with `2 added, 0 changed, 2 destroyed`, both Step O4 relays (`relay-inngest-write-token.sh` and `relay-inngest-flip-read-token.sh`) complete `verify` cleanly, and `doppler configs tokens -p soleur-inngest -c prd` lists `inngest-cutover-write-2027-01-02` and `inngest-ci-flip-read-2027-01-02` with old `inngest-cutover-write` and `inngest-ci-flip-read` absent.

## Domain Review

**Domains relevant:** Engineering, Operations, Product (threshold sign-off only — Product/UX Gate tier: NONE)

### Engineering

**Status:** reviewed (CTO design ruling `2026-12-28` §§3, 4, 6; pending Guard 3 / naming ruling `D1`/`D2` recorded in `decision-challenges.md` for batched CTO confirmation before `work`)
**Assessment:** Matches the binding `#14331` rotation sequence (PR D immediately after O3 revocation proof `8303036602`). Renaming both CI tokens with `lifecycle { create_before_destroy = true }` produces exact `2 added, 2 destroyed` on the existing `-target=` allow-list with zero host impact and preserves both relay scripts untouched.

### Operations

**Status:** reviewed
**Assessment:** Zero new vendor accounts, zero recurring spend, zero new secrets or workflows. Operational discipline rests on the `[ack-destroy]` queue rule before merge and executing Step O4 (both standing relays) immediately after PR D's push apply succeeds so the fail-closed staleness window on `cutover-inngest.yml` and `inngest-host-replace` closes in the same sitting.

### Product / Brand

**Status:** pending CPO sign-off (`requires_cpo_signoff: true` per `brand_survival_threshold: single-user incident`; zero UI files touched, so Product/UX Gate tier is `NONE` and no `.pen` wireframe is required).

## Test Scenarios

- **Unit (`inngest-host-replace-preflight.test.sh` Guard 3):** Given `inngest-flip-read-token.tf` with `name = "inngest-ci-flip-read-2027-01-02"` and `lifecycle { create_before_destroy = true }`, when `tf_viol` runs on the unmutated file and on non-canonical formatting `ok.g3c`, then output is empty (GREEN); when mutated via `g3m11` (`ignore_changes`), `g3m11b` (missing `lifecycle`), `g3m11c` (`create_before_destroy = false`), `g3m11d` (`prevent_destroy = true`), `g3m11e` (second `lifecycle` block), `g3m13` (`"inngest-boot"`), or `g3m13b` (`"inngest-ci-flip-read"`), then each fails RED with its exact `VIOL:` code.
- **Unit (`cutover-inngest-workflow.test.sh` Guard 2):** Given `inngest-arm-write-token.tf` with `name = "inngest-cutover-write-2027-01-02"` and `lifecycle { create_before_destroy = true }`, when the tokenized D2-2 check runs on the real file and non-canonical single-line `lifecycle`, then it passes GREEN; when mutated (missing `lifecycle`, `create_before_destroy = false`, `ignore_changes`, second `lifecycle`, reverted `name`, or empty file), then every mutant fails RED.
- **Integration (Terraform + CI stateless plan):** Given `pr-stateless-plan.test.sh --projection-only`, `pr-plan-inert-tfvars.test.sh`, `terraform-target-parity.test.ts`, `test-relay-inngest-write-token-12158.sh`, `relay-inngest-flip-read-token.test.sh`, and `inngest-write-token-revisit-12738.test.sh`, when run against the edited tree, then all pass with zero regressions, and `infra-validation.yml`'s `plan` job reports only `name` changed on `doppler_service_token.inngest_cutover_write` and `doppler_service_token.inngest_flip_read`.
- **Integration (post-merge live verification after O4):**
  - `gh run view <apply-run-id> --repo jikig-ai/soleur --log` confirms `2 added, 0 changed, 2 destroyed` on the two addresses.
  - `bash apps/web-platform/infra/scripts/relay-inngest-write-token.sh --stage verify` exits `0`.
  - `bash apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh --stage verify` prints `tierb_copy=equal` and `evidence=confirmed` and exits `0`.
  - `doppler configs tokens -p soleur-inngest -c prd --json | jq -r '.[].name' | sort` lists `inngest-cutover-write-2027-01-02` and `inngest-ci-flip-read-2027-01-02` and omits `inngest-cutover-write` and `inngest-ci-flip-read`.

## Dependencies & Risks

| Risk | Mitigation |
|---|---|
| `[ack-destroy]` coalesced in the merge queue with an unrelated pending delete or `[skip-web-platform-apply]` | Strictly execute the full GraphQL `mergeQueue(branch:"main").entries(first:100)` pagination read and confirm latest push `apply-web-platform-infra.yml` `apply=success` and clean drift right before enqueueing; dequeue if any qualifying PR sits ahead. |
| Forgetting or delaying Step O4 after PR D merges leaves `op=rollback`/`op=resume` and `inngest-host-replace` failing closed | Run both relays (`relay-inngest-write-token.sh` and `relay-inngest-flip-read-token.sh`) in the same sitting immediately after PR D's push apply completes; both relays are already migrated to Tier-B `TF_STATE_AWS_*` (PR A `#14866`) and verified by tests. |
| Doppler API fails mid-replace between create and delete (deposed object left in state) | `lifecycle { create_before_destroy = true }` ensures the new token exists before the old token is deleted; if delete fails, Terraform keeps the deposed object in state and surfaces the unacked delete loudly on the next plan rather than silently orphaning it. |
| `inngest-host-replace-preflight.test.sh` or `cutover-inngest-workflow.test.sh` exact/vacuity floors break in CI | Measure exact assertion and mutant counts locally and run `bash scripts/guard-vacuity-floor.test.sh` before pushing. |

## References

- Issue `#14331` (OPEN) & O3 completion receipt comment `8303036602` (`2027-01-02`)
- Binding CTO design ruling: `knowledge-base/project/specs/archive/20261229-112706-feat-one-shot-14331-inngest-tokens-out-of-state/cto-ruling-2026-12-28.md` (§§3, 4, 6)
- Precedent token rotations: `apps/web-platform/infra/web-probe-read-token.tf` (`#8705`), `apps/web-platform/infra/workspaces-luks.tf` (`#8632`)
- Queue rule: `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md` (`Enqueue read for an [ack-destroy] PR`)
- Related issues: `Ref #14331`, `Ref #12158`, `Ref #9927`, `Ref #10390`, `Ref #14370`, `Ref #12738`
