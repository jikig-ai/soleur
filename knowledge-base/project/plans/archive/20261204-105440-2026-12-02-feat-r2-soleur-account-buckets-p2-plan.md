---
title: "infra(cloudflare): #13199 P2 - create the three Terraform-managed R2 buckets on the Soleur account"
date: 2026-12-02
slug: feat-r2-soleur-account-buckets-p2
branch: feat-13199-p2-r2-soleur-buckets
issue: 13199
closes: none
refs: [13199, 12931]
pr: 13416
type: feat
priority: p2
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# infra(cloudflare): #13199 P2 - three Terraform-managed R2 buckets on the Soleur account

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed). (No `spec.md` exists for this branch.)

## Enhancement Summary

**Deepened on:** 2026-12-02 (after a 4-seat plan review: DHH, Kieran, code-simplicity, CTO devex).
**Sections enhanced:** 9. **Agents used:** terraform-architect (offline Terraform 1.10.5 + cloudflare 4.52.7
experiments), security-sentinel, a verify-the-negative sweep, learnings-researcher; live `gh` checks of every
cited issue/PR, label and milestone.

### Key Improvements

1. **Targeted-plan feasibility measured, not assumed.** An offline experiment shows `-target` skips
   configuring every provider outside the targeted subgraph (an invalid hcloud token and a `"short"`
   cloudflare token on an untargeted alias both still reach `Plan: 1 to add`); only every no-default root
   variable must still be set. The 4b/4d fallbacks stay but are now unlikely; the realistic failure points
   are backend `init` and a missing variable.
2. **Token blast radius corrected.** A Cloudflare API token carrying an R2 permission can be turned into
   S3 credentials, so a leaked `CF_API_TOKEN_R2_SOLEUR` reads, writes and deletes every R2 object and bucket
   on the Soleur account — not "write only". After cutover that reach covers the privileged state and the
   LUKS escrow; the ledger rows say so and P3+ must re-evaluate (bucket-scoped credentials).
3. **Evidence-run hygiene hardened.** `doppler run --no-fallback` (no on-disk fallback copy of
   `prd_terraform`), `TF_LOG*` unset, `init` output bounded, the whole run under `timeout` so the `EXIT`
   trap fires before the tool's kill, and the plan file described as deleted (not "shredded") on tmpfs/CoW.
4. **Phase 0.2 shape check made exact**: a one-line, full-match test printing only `0`/`1`.

### New Considerations Discovered

- `location` (and `name`) force replacement in provider 4.52.7, and `prevent_destroy` turns that into a
  plan-time error: a later rename or relocation needs a new address, not an edit.
- `cloudflare_r2_bucket` in 4.x has no `jurisdiction` argument; the WEUR caveat comment is the only
  residency statement and must not be read as a safeguard.
- The three names equal the legacy buckets' names on the other account; Terraform keys on the address, so
  there is no state collision, but reviewers must not "fix" `var.cf_account_id` back to `cf_r2_account_id`.
- `infra-validation.yml`'s existing comment says an R2 token is "40 chars of [a-z0-9]"; the minted token is
  53 chars and the placeholder holds an uppercase `A` — corrected in File 6.

## Overview

Phase P2 of #13199 (Ref #12931, Ref-only epic). It adds, in `apps/web-platform/infra`:

- a provider alias `cloudflare.r2_soleur` bound to a new Tier-B token variable `cf_api_token_r2_soleur`;
- a new file `r2-soleur-account.tf` with three **empty** target buckets on the Soleur account
  (`var.cf_account_id`): `soleur-terraform-state-privileged`, `soleur-workspaces-luks-header`,
  `soleur-workspaces-luks-header-web`;
- the CI, test, ledger, scanner and runbook edits listed in the binding CTO ruling of 2026-12-02
  (#13199 comment 7359531352), plus the rulings of the follow-up consult recorded in
  `knowledge-base/project/specs/feat-13199-p2-r2-soleur-buckets/decision-challenges.md`.

**Does merging this PR alone mutate production? Yes.** `apply-web-platform-infra.yml` push-applies on
any `apps/web-platform/infra/*.tf` change to `main`, and this PR adds the three bucket addresses to its
default `-target=` list (target-parity #5566). Merging PR #13416 **is** the apply that creates the three
buckets, so the merge click is itself the production authorization (see the holds section below).
Rollback after merge is fix-forward: the buckets are empty and cost $0.

Nothing moves in P2. Every consumer (the state backends, the LUKS header escrow `doppler_secret`s,
`local.r2_s3_endpoint`, `cf_r2_account_id`, every `backend` block, the `apps/cla-evidence` root) keeps
pointing at the legacy account. The shared `soleur-terraform-state` bucket is not Terraform-managed and
is bootstrapped on its own owner go, outside this diff. `soleur-cla-evidence` waits for P6.

PR body uses `Ref #13199` and `Ref #12931`, never `Closes` (#13199 has P3-P7 remaining; #12931 is a
Ref-only epic).

## Research Reconciliation — Spec vs. Codebase

| Claim (brief / ruling) | Reality on `HEAD` 4565b6e7f0 (= main a2a8949cd6 + init) | Plan response |
|---|---|---|
| `main.tf` has a `cloudflare` provider pattern with retries 6 / 15 / 120 | True: default + `zone_settings`, `rulesets`, `bot_management`, `r2` (the block after the "Separate provider for Cloudflare R2" comment), `pages` all carry the trio; `cloudflare-provider-retry.test.sh` enumerates every block | New alias copies the `r2` block shape verbatim |
| `cf_account_id` description says R2 is NOT on this account | True: `variable "cf_account_id"` description ends "R2 is NOT on this account: see cf_r2_account_id." No test pins the text (`git grep` finds only `variables.tf`) | Reword per CTO fork 5 |
| WEUR caveat comment exists in `workspaces-luks-header.tf` | True: the #7624 paragraph inside `resource "cloudflare_r2_bucket" "workspaces_luks_header"` | Carry the same caveat into the new file |
| Three `-target=` lines go into `apply-web-platform-infra.yml` | The default push-apply block holds `-target=cloudflare_r2_bucket.terraform_state_privileged`, `.workspaces_luks_header`, `.workspaces_luks_header_web` | Add the three new targets next to them |
| `infra-validation.yml` PR plan needs a placeholder + `--preserve-env` | True: step "Tier-A plan credentials (bounded substitutes)" prints `TF_VAR_cf_api_token_r2`; the plan step's `--preserve-env=` lists four names | Add `TF_VAR_cf_api_token_r2_soleur` to both; the comment "the four Tier-A substitutes" becomes five |
| `web-hosts-eu-pin.tftest.hcl` needs the variable | True: its `variables {}` block sets every no-default root var (`cf_api_token_r2 = "0123…"`); a missing one fails all three run blocks | Add a 40-char dummy |
| Ledger needs three rows | True: `lint-encryption-posture.py --repo-sweep` FAILs an unledgered `cloudflare_r2_bucket` (baseline: 20 stores, PASS) | Add three `stores[]` rows |
| Census `TIER_B_NAMES` | True: `TIER_B_NAMES = ["DOPPLER_TOKEN_TF", "HCLOUD_TOKEN", "CF_API_TOKEN_R2", …]` in `tests/scripts/test-infra-privileged-tier-census.sh` | Append `CF_API_TOKEN_R2_SOLEUR` |
| Drift scanner pins `*R2*` to the legacy account | True: `verify_account_for()` arm `*R2*) REPLY="$CF_VERIFY_R2_ACCOUNT"`; `PROJECT="${DOPPLER_PROJECT:-soleur}"` so Tier B is never scanned | Add `*R2_SOLEUR*` arm before `*R2*` + test row A2c |
| `infra-credentials.test.sh` mapping row | The loader maps every key generically (`action.yml`: `tfk="TF_VAR_$(printf '%s' "$k" \| tr '[:upper:]' '[:lower:]')"`); row 3 asserts `TF_VAR_hcloud_token` only | Add the fixture key + a row-3 assertion; no Site-B row (the PR's own `infra-validation` plan job covers the placeholder, AC-P5; plan review) |
| Runbook Tier-B list | True: `infra-credential-tiers-8209.md` paragraph "The Tier-B names are …" | Add `CF_API_TOKEN_R2_SOLEUR` |
| `CF_API_TOKEN_R2_SOLEUR` must exist in Tier B before merge (ADR-065) | Already minted 2026-12-02 into `soleur-infra-privileged/prd` (#13199 comment 7358108628: 53 chars, Workers R2 Storage Write on `66d4f93f…` only, expires 2027-03-02) | Pre-merge name + shape check (value never printed), AC-P10 |
| "Not checked: whether `-target` avoids configuring unrelated providers" | Unmeasured | Phase 4 runs it; fallback evidence path ruled (CTO fork 4d) |

## Research Insights

**Premise validation (Phase 0.6).** #13199 OPEN (P2 of P2-P7); #12931 OPEN; PR #13416 is this branch's
draft. #13113 OPEN (bastion heartbeat) — the CTO read the 18:02Z drift comment on #10835 ("Plan: 10 to
add, 2 to change, 8 to destroy": bastion / git-data / inngest server, network and volume-attachment
replacements, `host_kernel_marker_install{,_web2}`) and found 0 of the 12 drifted addresses in the
default push-apply block; `betteruptime_heartbeat.bastion` is not pending. ADR-329 already carries
"Amendment 2026-12-01 (#13199): R2 moves to the Soleur account (target)". Collision pre-check: open PRs
naming #13199 are #13416 (this) and #13372 (runbook docs: `cloudflare-account-migration.md`, its test and
the plan sharp-edges file) — no file overlap; acknowledged. Foreign `test-all.sh` processes belong to the
`feat-one-shot-13315-inngest-doppler-pin-p3` worktree, unrelated.

**Property List (Phase 0.6b).**

1. P1 — Three empty R2 buckets with the ruled names exist on the Soleur account after the merge apply.
2. P2 — They are created only through a credential scoped to Soleur-account R2 (never the legacy
   `cloudflare.r2` alias, never the default token), and no plan that keeps their blocks can destroy them
   (`prevent_destroy`; removing a block, or the token itself outside Terraform, is not covered).
3. P3 — Every job that plans this root can still resolve the new no-default variable (Tier-B loader
   jobs from the real value; the Tier-A PR plan from a bounded placeholder; the tftest from a dummy).
4. P4 — The new token, if it is ever scanned, is verified against the account it belongs to.
5. P5 — The owner's merge go rests on evidence that the merge changes exactly these three addresses,
   plus a read of what else the default target set carries.
6. P6 — Repo guards that census stores, Tier-B names and apply targets stay green and know the new members.

**Cut List (Phase 0.6b).**

- A new account-id variable → P1/P2 → `var.cf_account_id` already is the Soleur account (CTO 7359531352).
- Workflow edits to export `TF_VAR_cf_api_token_r2_soleur` in Tier-B jobs → P3 → the loader exports the
  whole Tier-B project generically (`action.yml` TF_VAR loop).
- A `doppler_secret` for the new buckets' names/endpoints → no property in P2 (no consumer moves) → cut.
- Drift-scanner Tier-B coverage → P4 is only "if ever scanned"; real coverage needs a Tier-B read
  credential → follow-up issue (CTO fork 6), not this PR.

**Value-proposition (0.6c):** no cost/perf claim; skipped.

**Relevant learnings.**

- `workflow-patterns/2026-06-17-operator-mint-tf-var-must-sequence-before-auto-applied-iac.md` — a
  no-default var must be in Doppler before the auto-applied IaC merges. Satisfied: minted 2026-12-02.
- `security-issues/2026-07-23-new-tf-resource-in-target-scoped-apply-root-…` — a new resource in this
  root is never applied without a `-target=` line. Handled by the three target lines; the
  `terraform-target-parity.test.ts` #5566 test enforces it.
- `2026-04-21-cloudflare-waf-ua-allowlist-and-narrow-token-plan-vs-apply.md` + sharp edge "API SURFACE
  … PROBE, not assume" — a `-refresh=false` plan of a pure create never calls the API, so a green plan is
  compatible with a 403 at apply. The token's capability was probed live at mint (`GET
  /accounts/66d4f93f…/r2/buckets` success, legacy account denied); a bucket CREATE was not probed and
  cannot be without a write. Residual recorded in Risks.
- Sharp edge "extend a hand-maintained allow-list → derive Files to Edit from `git grep`": swept
  `git grep -ln -- '-target=' tests/ scripts/ plugins/soleur/test/ apps/web-platform/infra/*.test.sh`
  and `cloudflare_r2_bucket|cloudflare\.r2\b|cf_api_token_r2` across `*.sh *.ts *.py`; only the files in
  `## Files to Edit` key on the members this PR adds (`tests/scripts/test-cf-old-login-token-remint-bootstrap.sh`
  seeds `CF_API_TOKEN_R2` as a fixture only — reviewed, not affected).
- Sharp edge "enumerate EVERY workflow that can apply it": the only push-triggered workflow whose
  `paths:` match the edited `.tf` files and whose `-target` graph reaches the buckets is
  `apply-web-platform-infra.yml`; `apply-deploy-pipeline-fix.yml` triggers on five named scripts only.
  `registry-host-replace-dispatch.yml` also wakes on a `variables.tf` push, but its render-diff gate
  decides delivery and the render inputs do not change (Phase 5, AC-M1).
  Every other workflow that plans this root uses the Tier-B loader, except the PR plan (File 6).

**Conventions.** ADR-130 narrow tokens (one alias per credential class); ADR-241 tiering (Tier-B names
reach jobs only through `.github/actions/infra-credentials`, every `doppler run` in a Tier-B job carries
`--preserve-env`); `hr-tf-variable-no-operator-mint-default`; `cq-test-fixtures-synthesized-only`
(placeholders, never real values); `hr-never-run-commands-with-unbounded-output`.

**Measured baselines (2026-12-02, this worktree):** `cloudflare-provider-retry.test.sh` 23/23;
`check-cloudflare-token-drift.test.sh` 126/126 (floor 126, ~47s); `infra-credentials.test.sh` 175 passed
(floor `MIN_ASSERTIONS=175`); `test-infra-privileged-tier-census.sh` 507 passed (~67s);
`lint-encryption-posture.py --repo-sweep` PASS (20 stores, 15 connections). `mise` has terraform
1.10.5 (the CI pin); the default local binary is 1.17.2.

## Proposed Solution

### Files to Create

1. `apps/web-platform/infra/r2-soleur-account.tf` — header comment (purpose: #13199 P2 target buckets;
   empty until each group's cutover; no `doppler_secret` and no consumer here by design — consumers land
   in their group's file at cutover; the `*_soleur` addresses are permanent, so a later rename needs
   `moved {}` blocks plus the target list, ledger and Guard 1 edits; the WEUR paragraph from
   `workspaces-luks-header.tf` in substance; a note that the names equal the legacy buckets' on purpose and
   `account_id = var.cf_account_id` is the point of the file, not a typo; and the repo's
   `# autonomy-considered: provider-mint-applied (...)` convention line naming `cloudflare.r2_soleur` and the
   pre-merge mint on #13199), then three blocks:

   ```hcl
   resource "cloudflare_r2_bucket" "terraform_state_privileged_soleur" {
     provider   = cloudflare.r2_soleur
     account_id = var.cf_account_id
     name       = "soleur-terraform-state-privileged"
     # WEUR is a PLACEMENT HINT, not a jurisdiction (the workspaces-luks-header.tf paragraph, #7624): …
     location   = "WEUR"

     lifecycle {
       prevent_destroy = true
     }
   }
   # …workspaces_luks_header_soleur     -> "soleur-workspaces-luks-header"
   # …workspaces_luks_header_web_soleur -> "soleur-workspaces-luks-header-web"
   ```

2. `apps/web-platform/infra/r2-soleur-account.test.sh` — file-scoped shape guard (CTO fork 2), in the
   `block_of` / `attr` style of `workspaces-luks-header-web.test.sh`, auto-registered by
   `run-registered-suites.sh`'s glob. Predicates and mutation rows: `## Guard Contract` Guard 1.
   Ends with an anti-vacuity floor (`if [[ "$TOTAL" -lt <realized> ]]`) of the shape
   `scripts/guard-vacuity-floor.test.sh` recognises.

### Files to Edit

3. `apps/web-platform/infra/main.tf` — after the `r2` alias, a comment (Soleur-account R2, token scope,
   #13199 P2, consumer `r2-soleur-account.tf`) and:

   ```hcl
   provider "cloudflare" {
     alias     = "r2_soleur"
     api_token = var.cf_api_token_r2_soleur

     # 5xx retry budget … (same three-line comment as the siblings)
     retries     = 6
     min_backoff = 15
     max_backoff = 120
   }
   ```

4. `apps/web-platform/infra/variables.tf`
   - after the closing `}` of `variable "cf_api_token_r2"` and before the Pages token's `# SCOPE LEDGER`
     comment: a short scope-ledger comment (permission: one policy, Workers R2
     Storage Write on `66d4f93f…` only — which in practice is read, write and delete on every R2 bucket of
     that account, since an R2-permissioned token derives S3 credentials; delivered, like `CF_API_TOKEN_R2`,
     to every step of every job that runs the Tier-B loader; user-owned; expiry 2027-03-02, monitored nowhere yet → follow-up
     issue; one value, two names: Doppler `soleur-infra-privileged/prd CF_API_TOKEN_R2_SOLEUR` →
     `TF_VAR_cf_api_token_r2_soleur`) and:

     ```hcl
     variable "cf_api_token_r2_soleur" {
       description = "Cloudflare API token for R2 on the Soleur account only (provider alias cloudflare.r2_soleur; r2-soleur-account.tf) — #13199 P2. Tier B: Doppler soleur-infra-privileged/prd CF_API_TOKEN_R2_SOLEUR. No default (hr-tf-variable-no-operator-mint-default)."
       type        = string
       sensitive   = true

       validation {
         condition     = can(regex("^[A-Za-z0-9_-]{40,}$", var.cf_api_token_r2_soleur))
         error_message = "cf_api_token_r2_soleur must be 40 or more characters from [A-Za-z0-9_-]. Its value comes from Doppler soleur-infra-privileged/prd CF_API_TOKEN_R2_SOLEUR (#13199)."
       }
     }
     ```

     `error_message` is a fixed string, no interpolation (CTO fork 5).
   - `variable "cf_account_id"` description → "Cloudflare account that homes every zone-bound resource
     (DNS, rulesets, lists, Pages, tunnel, Access, notifications) - the Soleur account since #12931 - and,
     since #13199 P2, the three target R2 buckets in r2-soleur-account.tf (provider cloudflare.r2_soleur).
     The live R2 consumers (state backends, LUKS header escrow, CLA evidence) still use cf_r2_account_id
     until their cutover." Validations unchanged.

5. `.github/workflows/apply-web-platform-infra.yml` — in the default push-apply `-target=` block, directly
   after `-target=cloudflare_r2_bucket.workspaces_luks_header_web \`, add:

   ```text
                 -target=cloudflare_r2_bucket.terraform_state_privileged_soleur \
                 -target=cloudflare_r2_bucket.workspaces_luks_header_soleur \
                 -target=cloudflare_r2_bucket.workspaces_luks_header_web_soleur \
   ```

   No other job in the file gains them (dispatch jobs keep their own sets).

6. `.github/workflows/infra-validation.yml` — step "Tier-A plan credentials (bounded substitutes)": add
   `printf 'TF_VAR_cf_api_token_r2_soleur=%s\n' "0000000000tierAplaceholder0000000000zzzz"` next to the
   `cf_api_token_r2` placeholder (an in-line literal: cannot carry a newline; 40 chars of the validated
   charset). Plan step: append `TF_VAR_cf_api_token_r2_soleur` to `--preserve-env=`. Keep the step's three
   comments true: "rather than four separate ones" → "five", "The two placeholders above are in-line
   literals" → "three", "the four Tier-A substitutes" → "five"; and correct the placeholder rationale that
   says an R2 token is "40 chars of [a-z0-9]" to the provider's real rule (40+ of `[A-Za-z0-9_-]`).

7. `apps/web-platform/infra/tests/web-hosts-eu-pin.tftest.hcl` — `variables {}`: add
   `cf_api_token_r2_soleur = "0123456789012345678901234567890123456789"` in the aligned CF block.

8. `scripts/encryption-posture-ledger.json` — three `stores[]` rows,
   `cloudflare_r2_bucket.{terraform_state_privileged_soleur,workspaces_luks_header_soleur,workspaces_luks_header_web_soleur}`,
   `kind: provider-bucket`, `mechanism: provider-managed:Cloudflare-R2-SOC2-Type-II`, the same evidence /
   `attestation_url` as the legacy siblings, `retrieved_on: 2026-12-02`, evidence naming the Soleur
   account and "empty until its group's cutover (#13199)", `does_not_defend` naming a leaked
   `CF_API_TOKEN_R2_SOLEUR` (read, write and delete on every R2 bucket of the Soleur account via derived S3
   credentials, not bucket-scoped; re-evaluate at cutover) and the Chapter V
   point the WEUR caveat carries, `disclosed_as: not-publicly-claimed`, `live_verification:
   unavailable:…` as the siblings. `live_coverage_floor` unchanged. Content mirrors the `stores` of `## Encryption Posture`.

9. `tests/scripts/test-infra-privileged-tier-census.sh` — `TIER_B_NAMES`: insert `"CF_API_TOKEN_R2_SOLEUR"`
   after `"CF_API_TOKEN_R2"`. `CENSUS_ROWS` unchanged (no row added; G1g now also covers the new name).

10. `scripts/check-cloudflare-token-drift.sh` — `verify_account_for()`:

    ```bash
    case "$1" in
      *R2_SOLEUR*) REPLY="$CF_VERIFY_ACCOUNT" ;;   # #13199: Soleur-account R2 token
      *R2*)        REPLY="$CF_VERIFY_R2_ACCOUNT" ;;
      *)           REPLY="$CF_VERIFY_ACCOUNT" ;;
    esac
    ```

    Header ACCOUNT BINDING list gains the `*R2_SOLEUR*` line, and the one-line comment above the function
    ("R2 did not move") is narrowed to the legacy R2 token. No new literal: the arm reuses
    `CF_VERIFY_ACCOUNT`.

11. `scripts/check-cloudflare-token-drift.test.sh` — after A2b, row **A2c**:
    `run_sut a2c 200 "prd|CF_API_TOKEN_R2_SOLEUR|synthetic-r2-soleur-not-real"` with
    `MOCK_HTTP_BODY='{"success":false}' MOCK_ACCT_VERIFY_BODY='{"success":true}'`; pass iff `RC==0`, the
    curl log has `client/v4/accounts/${NEW_ACCT}/tokens/verify` and has no `accounts/${OLD_ACCT}/`.
    Floor 126 → 127 with a dated line in the floor comment.

12. `.github/actions/infra-credentials/infra-credentials.test.sh` — `full_payload()` gains
    `CF_API_TOKEN_R2_SOLEUR: "cf-soleur-fixture"`; row 3 gains
    `env_has "TF_VAR_cf_api_token_r2_soleur" && pass "row3: maps CF_API_TOKEN_R2_SOLEUR -> TF_VAR_cf_api_token_r2_soleur" || fail …`
    (the asked mapping row; no plain-name twin, no Site-B row — the PR's own `infra-validation` plan job
    already fails with "No value for required variable" if the placeholder is missing, AC-P5).
    `MIN_ASSERTIONS` 175 → 176, with a dated line in the floor comment.

13. `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md` — paragraph "The
    Tier-B names are …": add `CF_API_TOKEN_R2_SOLEUR` (Soleur-account R2, #13199) after `CF_API_TOKEN_R2`.

14. `plugins/soleur/skills/admin-ip-refresh/SKILL.md` — bullet "A local apply also needs credentials
    `prd_terraform` does not hold": add `cf_api_token_r2_soleur` to the list of Tier-B variables a local plan
    of this root needs (it would otherwise go stale on merge; docs-only).

Unchanged by ruling (asserted by AC-P8): `workspaces-luks-header.tf`, `workspaces-luks-header-web.tf`,
`infra-privileged-environment.tf` (old bucket resources, `doppler_secret` header resources,
`local.r2_s3_endpoint`), `cf_r2_account_id`, every `backend` block, `apps/cla-evidence/**`, ADR-329,
`model.c4`. The comment above `variable "cf_r2_account_id"` ("R2 stays on the legacy account …") stays
as is: it remains true for every live consumer, and the operator's constraint keeps `cf_r2_account_id`
untouched; the first cutover PR rewrites it.

## Implementation Phases

### Phase 0 — Pre-flight (read-only)

- 0.1 `git status` clean; branch `feat-13199-p2-r2-soleur-buckets`.
- 0.2 Tier-B presence and shape of the new key, value never printed:
  `doppler secrets --only-names -p soleur-infra-privileged -c prd | grep -cx 'CF_API_TOKEN_R2_SOLEUR'`
  → `1`; then a single-line full-match test that prints only `0`/`1` (a per-line `grep -c` would pass a
  multi-line value):
  `doppler secrets get CF_API_TOKEN_R2_SOLEUR -p soleur-infra-privileged -c prd --plain | python3 -c 'import re,sys; d=sys.stdin.read().rstrip("\n"); print(int("\n" not in d and re.fullmatch(r"[A-Za-z0-9_-]{40,}", d) is not None))'`
  → `1`. If the local CLI cannot read the project, record `unverified locally` and cite #13199 comment
  7358108628 (53 chars, minted); do not widen any credential to find out.

### Phase 1 — Guards first (RED)

- 1.1 Write `r2-soleur-account.test.sh` (Guard 1) before the file exists → RED (blocks absent).
- 1.2 Add drift-scanner row A2c → RED (the `*R2*` arm sends it to the legacy account).
- 1.3 Add the `infra-credentials.test.sh` fixture key and row-3 assertion. It passes at once because the
  loader is generic: record that this row pins existing behaviour (the ask) rather than driving a change.
- 1.4 After 2.1 lands and before 2.5, run `lint-encryption-posture.py --repo-sweep` → RED (unledgered
  stores), proving the ledger rows are load-bearing.

### Phase 2 — Implementation (GREEN)

- 2.1 `r2-soleur-account.tf`, `main.tf` alias, `variables.tf` (variable + `cf_account_id` description).
- 2.2 `apply-web-platform-infra.yml` three targets.
- 2.3 `infra-validation.yml` placeholder + `--preserve-env`.
- 2.4 `web-hosts-eu-pin.tftest.hcl` dummy.
- 2.5 Ledger rows; 2.6 census `TIER_B_NAMES`; 2.7 drift-scanner arm + header; 2.8 runbook line.
- 2.9 Raise the two floors to the realized counts.

### Phase 3 — Local verification (every touched test)

Run from the worktree root, each with bounded output (`| tail -n 5`):

| # | Command | Expect |
|---|---|---|
| T1 | `bash apps/web-platform/infra/r2-soleur-account.test.sh` | all pass, every mutation row RED-as-expected |
| T2 | `bash apps/web-platform/infra/cloudflare-provider-retry.test.sh` | 26/26 (23 + 3 for the new block) |
| T3 | `bash apps/web-platform/infra/workspaces-luks-header.test.sh` and `bash apps/web-platform/infra/workspaces-luks-header-web.test.sh` | unchanged green (regression: file-scoped) |
| T4 | `bash apps/web-platform/infra/run-registered-suites.test.sh` and `bash .github/scripts/test/test-infra-suite-registration.sh` | new suite registered |
| T5 | in `apps/web-platform/infra`, with `TF_DATA_DIR` in the scratchpad: `mise exec terraform@1.10.5 -- terraform fmt -check -recursive .`, `… init -backend=false -input=false`, `… validate`, `… test` | fmt clean, valid, `terraform test` 15 passed, 0 failed |
| T6 | `bun test plugins/soleur/test/terraform-target-parity.test.ts` | green (#5566 coverage includes the 3) |
| T7 | `python3 scripts/lint-encryption-posture.py --repo-sweep` and `bash scripts/lint-encryption-posture.test.sh` | PASS, 23 stores, 0 unledgered |
| T8 | `bash tests/scripts/test-infra-privileged-tier-census.sh` | 0 failed |
| T9 | `bash scripts/check-cloudflare-token-drift.test.sh` | 127/127 |
| T10 | `bash .github/actions/infra-credentials/infra-credentials.test.sh` | 0 failed, floor met |
| T11 | `bash scripts/guard-vacuity-floor.test.sh` | new suite's floor recognised; raised floors still bite |
| T13 | `actionlint .github/workflows/apply-web-platform-infra.yml .github/workflows/infra-validation.yml` | clean |
| T14 | `python3 scripts/lint-guard-contract.py knowledge-base/project/plans/2026-12-02-feat-r2-soleur-account-buckets-p2-plan.md` | PASS |
| T15 | `python3 scripts/lint-infra-no-human-steps.py <each touched .md: this plan, tasks.md, decision-challenges.md, infra-credential-tiers-8209.md>` | OK for the touched files (the repo-wide default scope has 10+ pre-existing ADR hits on main, not this PR's) |

### Phase 4 — Go evidence: Tier-A targeted plan (read-only; CTO forks 4a-4d)

Reads `prd_terraform` only, never Tier B; prints nothing but the counted fields; no `apply`. Run as ONE
bash invocation from the worktree, with the session scratchpad's absolute path as `$1`, under
`timeout 480` and a Bash-tool timeout of at least 600000 ms, so the `EXIT` trap runs on a stall instead of
the tool's SIGKILL. The plan file holds every real `prd_terraform` `TF_VAR` value; the trap deletes it on
every path (`shred` is best-effort on tmpfs / copy-on-write, so treat it as deletion).

```bash
set -euo pipefail
SCRATCH="${1:?absolute session scratchpad path}"
ROOT="$(git rev-parse --show-toplevel)"; cd "$ROOT/apps/web-platform/infra"
HEAD_SHA="$(git rev-parse HEAD)"   # the evidenced head; must equal the PR head (checked below)
[[ "$HEAD_SHA" == "$(gh pr view 13416 --json headRefOid --jq .headRefOid)" ]] || { echo "push first: local HEAD != PR head"; exit 1; }
unset TF_LOG TF_LOG_PATH TF_LOG_CORE TF_LOG_PROVIDER   # provider debug logs can carry tokens
umask 077
S="$(mktemp -d -p "$SCRATCH" p2-evidence.XXXXXXXX)"
trap 'shred -u "$S/p2.tfplan" 2>/dev/null || true; rm -rf "$S"; unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY' EXIT
export TF_DATA_DIR="$S/tfdata"
TF=(mise exec terraform@1.10.5 -- terraform)
# Backend: the prd_terraform pair is the post-O5b READ-ONLY pair; enough for init + plan. Never echoed.
AWS_ACCESS_KEY_ID="$(doppler secrets get AWS_ACCESS_KEY_ID -p soleur -c prd_terraform --plain)"
AWS_SECRET_ACCESS_KEY="$(doppler secrets get AWS_SECRET_ACCESS_KEY -p soleur -c prd_terraform --plain)"
export AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY
"${TF[@]}" init -input=false -lockfile=readonly 2>&1 | tail -n 3
# Placeholders for every Tier-B variable (and the PR-plan credential), as infra-validation.yml does.
# Both cf placeholders must match the new variable's ^[A-Za-z0-9_-]{40,}$ validation.
export TF_VAR_doppler_token_tf="dp.pt.tierAplaceholderNotARealToken0000000000"
export TF_VAR_cf_api_token_r2="0000000000tierAplaceholder0000000000zzzz"
export TF_VAR_cf_api_token_r2_soleur="0000000000tierAplaceholder0000000000zzzz"
export TF_VAR_hcloud_token="$(printf '0%.0s' $(seq 64))"
export TF_VAR_github_plan_actions_credential="tierA-placeholder-not-a-token"
set +e
doppler run -p soleur -c prd_terraform --no-fallback \
  --preserve-env=TF_VAR_github_plan_actions_credential,TF_VAR_doppler_token_tf,TF_VAR_cf_api_token_r2,TF_VAR_cf_api_token_r2_soleur,TF_VAR_hcloud_token \
  --name-transformer tf-var -- \
  "${TF[@]}" plan -refresh=false -input=false -no-color \
    -var=ssh_key_path=tests/dummy-id_ed25519.pub \
    -target=cloudflare_r2_bucket.terraform_state_privileged_soleur \
    -target=cloudflare_r2_bucket.workspaces_luks_header_soleur \
    -target=cloudflare_r2_bucket.workspaces_luks_header_web_soleur \
    -out="$S/p2.tfplan" 2>&1 | grep -v '::add-mask::' | grep -E '^(Plan:|No changes|│ (Error|Warning):|  # )' | head -n 20
PLAN_RC="${PIPESTATUS[0]}"
set -e
# Terraform 1.10 boxes diagnostics ("│ Error: ..."), so the filter above keeps them; a non-zero plan stops here.
[[ "$PLAN_RC" -eq 0 ]] || { echo "targeted plan exit $PLAN_RC -> fallback evidence (4d)"; exit "$PLAN_RC"; }
# Only named fields leave the pipe; the full JSON never touches disk (it carries every TF_VAR value).
"${TF[@]}" show -json "$S/p2.tfplan" | jq -c '{
  changes: [.resource_changes[] | {address, actions: .change.actions,
            acct: ((.change.after.account_id // "")[0:8]), name: .change.after.name, location: .change.after.location}],
  providers: [.configuration.root_module.resources[] | select(.address | endswith("_soleur"))
              | {address, provider_config_key}] }'
echo "evidenced head: $HEAD_SHA; $("${TF[@]}" version | head -n 1)"
```

Pass criteria, recorded in the PR body (`## Go evidence`): `Plan: 3 to add, 0 to change, 0 to destroy`;
exactly 3 `changes`, each `actions == ["create"]`, `acct == "66d4f93f"`, names and `WEUR` as ruled;
`providers` shows `cloudflare.r2_soleur` for all three (`provider_config_key`, not `resource_changes[].provider_name`,
which carries no alias). Record the terraform version, the UTC time and the evidenced head SHA. Any later
push to the PR invalidates the evidence: re-run Phase 4 before any go request.

- **Measured (deepen, offline):** `-target` does not configure providers outside the targeted subgraph, so
  hcloud/github/doppler/betteruptime placeholders cannot fail it; every no-default root variable must still
  be set. `grep -v '::add-mask::'` is inert locally (nothing emits those lines) — kept for parity with CI,
  not counted as a control.
- **hcloud fallback (4b):** only if the plan fails authenticating to hcloud, switch `TF_VAR_hcloud_token`
  to `HCLOUD_TOKEN_READONLY` from `prd_terraform` (never echoed) and record the switch.
- **Evidence fallback (4d):** if the targeted plan cannot run (e.g. an unrelated provider fails to
  configure), use this PR's CI PR-plan change set against a `main` baseline plus the T1 shape test, record
  `fallback evidence: <reason>` in the PR body, and say so in the go wording.

### Phase 5 — Blast-radius read (CTO fork 3; re-read at go time)

- Read the latest web-platform drift comment on #10835 (the comment body, never the run conclusion —
  the drift run reports `success` while drift is present). List its changed addresses.
- `grep -F` each address against the default push-apply `-target=` block in `apply-web-platform-infra.yml`
  (direct), and `git grep -n '<type>.<name>'` across `apps/web-platform/infra/*.tf` to see whether any
  targeted resource references it (one hop). `-target` also pulls transitive dependencies; that closure
  is not computed here (CTO fork 3: unverified, the destroy / host-create halts are the backstop), and the
  PR-body line says so.
- Also name `registry-host-replace-dispatch.yml`: its `push: paths:` includes `variables.tf`, so this merge
  wakes it; its render-diff gate should conclude `deliver=false` (render inputs unchanged). AC-M1 checks it.
- PR body: one line for the owner — "Merge-apply blast radius (read <UTC time>): the default target set
  also carries <none | list> pending drift; any replace or host create in it halts the apply." If the
  read finds a drifted address in the default block, stop and route to the CTO before any go request.

### Phase 6 — Follow-ups and PR body (work/ship)

- 6.1 File ONE issue (CTO fork 6): "Tier-B token-drift coverage for `CF_API_TOKEN_R2` and
  `CF_API_TOKEN_R2_SOLEUR`" — why (the scanner reads only project `soleur`; both tokens live in
  `soleur-infra-privileged/prd`; needs a Tier-B read credential); AC requiring #13086's `expires_on`
  window to apply to the Tier-B rows; milestone `Post-MVP / Later`; a line "Re-evaluate by 2027-02-01
  (CF_API_TOKEN_R2_SOLEUR expires 2027-03-02)". Re-run `gh issue list --state open --search` for a
  duplicate first (none found 2026-12-02).
- 6.2 One comment on #13086 noting the 2027-03-02 expiry of `CF_API_TOKEN_R2_SOLEUR` and the new issue.
- 6.3 PR body (authored by `ship`): first line "Merging this PR creates three empty R2 buckets on the
  Soleur account through the push apply"; `Ref #13199`, `Ref #12931`; `## Go evidence` (Phase 4); the
  blast-radius line (Phase 5); a note that same-named buckets now exist on both accounts and every
  consumer still reads the legacy ones (CTO fork 1 dissent); the follow-up issue number; the evidenced head
  SHA; the exact command the owner's go must name: `gh pr merge 13416 --squash`. `ship` then runs
  `gh pr ready 13416` and stops: no `--auto`, no merge.

## Operator Holds

<!-- lint-infra-ignore start: authorization holds the brief mandates in this exact form; they prescribe no human-run step, every evidence step in this plan is agent-run and read-only -->
- Hold: Operator-authorizes: the merge of PR #13416, which is the production apply that creates the
  three Soleur-account R2 buckets. Requires the owner's own typed go naming the exact command
  `gh pr merge 13416 --squash`, given after the Phase 4 evidence (with its head SHA) and the Phase 5 read
  are in the PR body. Before that go, nothing merges and nothing arms auto-merge (`ship` marks the draft
  ready with `gh pr ready 13416` so CI runs, and stops there). After the go, the agent first confirms the
  PR head still equals the evidenced SHA (else it re-runs Phase 4 and asks again), then runs the named
  command byte-identical. The owner may instead name `gh pr merge 13416 --squash --match-head-commit <sha>`
  (decision-challenges row: head pin).
- Hold: Operator-authorizes: any `terraform apply` of this root, any workflow dispatch, and any write to
  Doppler, Cloudflare or GitHub secrets. None is part of this plan; all evidence is read-only.
- Hold: Operator-authorizes: the `soleur-terraform-state` bootstrap (outside Terraform, own go) — not in
  this PR. Tracked on #13199 (CTO ruling 7279117255 item 5 and comment 7359531352: its own typed go,
  before the P3 state cutover).
<!-- lint-infra-ignore end -->

## Infrastructure (IaC)

### Terraform changes

- Root `apps/web-platform/infra` (existing; R2 backend unchanged). New file `r2-soleur-account.tf`; edits
  to `main.tf` (alias) and `variables.tf`. Provider `cloudflare/cloudflare` 4.52.7 (lockfile, unchanged).
- Sensitive variable: `cf_api_token_r2_soleur` ← `TF_VAR_cf_api_token_r2_soleur` ← Doppler
  `soleur-infra-privileged/prd CF_API_TOKEN_R2_SOLEUR` (Tier B, minted 2026-12-02), delivered only through
  `.github/actions/infra-credentials` on main-only environments. PR plan: inert placeholder.

### Apply path

No host involved: the merge-triggered push apply (`apply-web-platform-infra.yml`, default `-target=` set)
creates three empty buckets. No downtime, no host contact, no SSH. Blast radius: three new account
objects; anything else the default set carries is pre-existing drift, read in Phase 5.

### Host fan-out

None: no `terraform_data` SSH provisioner is added or reached.

### Distinctness / drift safeguards

- Distinct account by construction: `account_id = var.cf_account_id` (validated `!= legacy`), provider
  `cloudflare.r2_soleur` whose token is scoped to `66d4f93f…` only (a request for the legacy account is
  refused, measured at mint). Guard 1 asserts both.
- `prevent_destroy = true` on all three; no `ignore_changes`.
- State: bucket metadata only (names, location, account id) lands in the web-platform state in the shared
  bucket; these resources store no secret value.
- After merge, `scheduled-terraform-drift.yml` refreshes the three with the real Tier-B token twice daily.

### Vendor-tier reality check

R2 Paid is active on the Soleur account (subscription read back 2026-12-02, #13199 comment 7357865718);
three empty buckets cost $0 under the included 10 GB / operation quotas.

## Architecture Decision (ADR/C4)

Ruled by CTO agent, 2026-12-02: **no ADR or C4 edit in P2.** ADR-329's 2026-12-01 amendment already names
the target and keeps the legacy endpoint, bucket and pin "until each group's cutover is recorded"; P2
records no cutover. C4 check over `model.c4`, `views.c4`, `spec.c4`: external actors — none new; external
systems — Cloudflare (already modeled, one node spanning two accounts per ADR-329); containers / data
stores — the R2 buckets are folded into the `cloudflare` node and the `hetzner -> cloudflare` LUKS edge,
whose "stays on the LEGACY account" text stays true because no data path moves; access relationships —
unchanged (no consumer reads the new buckets). AC-P8 asserts `model.c4` and the ADR are not in
the diff. The cutover PRs (P3 onward) edit both.

## Encryption Posture

```yaml
at_rest:
  - store: cloudflare_r2_bucket.terraform_state_privileged_soleur
    mechanism: provider-managed:Cloudflare-R2-SOC2-Type-II
    evidence: "Cloudflare R2 encrypts objects at rest with AES-256-GCM (developers.cloudflare.com/r2/reference/data-security/); SOC 2 Type II with R2 in scope, https://www.cloudflare.com/trust-hub/compliance-resources/soc-2/, retrieved_on 2026-12-02. Empty at creation; becomes the Tier-B state bucket only at its #13199 cutover."
    defends_against: "physical-media compromise of stored objects in Cloudflare's infrastructure"
    does_not_defend: "a leaked CF_API_TOKEN_R2_SOLEUR (read, write and delete on every R2 bucket of the Soleur account through derived S3 credentials, not bucket-scoped; after cutover that includes this state bucket - P3 must re-evaluate with bucket-scoped credentials) or a leaked bucket-scoped S3 pair minted later; a provider-managed key is not customer-held; custody by Cloudflare, Inc. (US) is a Chapter V transfer wherever the bytes rest"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable:provider-managed at-rest; SOC 2 report NDA-gated, public attestation cited"
  - store: cloudflare_r2_bucket.workspaces_luks_header_soleur
    mechanism: provider-managed:Cloudflare-R2-SOC2-Type-II
    evidence: "same attestation as above; empty at creation; target for the web-1 LUKS header escrow at its cutover"
    defends_against: "physical-media compromise of escrowed LUKS headers in Cloudflare's infrastructure"
    does_not_defend: "a leaked CF_API_TOKEN_R2_SOLEUR; a header alone cannot open a volume without the passphrase held in a separate Doppler config"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable:provider-managed at-rest; SOC 2 report NDA-gated, public attestation cited"
  - store: cloudflare_r2_bucket.workspaces_luks_header_web_soleur
    mechanism: provider-managed:Cloudflare-R2-SOC2-Type-II
    evidence: "same attestation as above; empty at creation; target for the web-class LUKS header escrow at its cutover"
    defends_against: "physical-media compromise of escrowed LUKS headers in Cloudflare's infrastructure"
    does_not_defend: "a leaked CF_API_TOKEN_R2_SOLEUR; the ADR-263 residual of the legacy web-class bucket carries over at cutover (passphrase in the same Doppler config as the bucket credentials)"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable:provider-managed at-rest; SOC 2 report NDA-gated, public attestation cited"
in_transit:
  - connection: "Terraform (push-apply runner) -> Cloudflare API v4 (R2 bucket management)"
    enforced_at: "apps/web-platform/infra/main.tf provider cloudflare alias r2_soleur (provider default https endpoint)"
    tls: "https, TLS 1.2+"
    cert_verification: on
    does_not_defend: "a leaked Tier-B token; TLS protects the channel, not the credential"
    disclosed_as: not-publicly-claimed
```

The `in_transit` entry is the same connection class every `cloudflare` provider alias in this root already
uses (including the legacy `cloudflare.r2`); the ledger's `connections[]` carries no row for it today, so
this PR adds none. Only the three `stores[]` rows are added (File 8).

## Observability

```yaml
liveness_signal:
  what: "apply-web-platform-infra.yml push-apply run on main (creates the buckets at merge), then scheduled-terraform-drift.yml refreshing the three addresses with the real Tier-B token"
  cadence: "per merge to main touching apps/web-platform/infra; drift twice daily (0 6,18 * * *)"
  alert_target: "apply failure -> notify-ops-email (asserted by terraform-target-parity.test.ts 'apply-web-platform-infra has a failure channel'); drift -> the recurring drift issue #10835 comment"
  configured_in: ".github/workflows/apply-web-platform-infra.yml; .github/workflows/scheduled-terraform-drift.yml"
error_reporting:
  destination: "GitHub Actions run log + notify-ops-email; no Sentry surface (CI-only change)"
  fail_loud: "a red apply-web-platform-infra run on main; a 'No value for required variable' or a validation error naming cf_api_token_r2_soleur; a 403 from the R2 create"
failure_modes:
  - mode: "CF_API_TOKEN_R2_SOLEUR absent or malformed in Tier B at merge"
    detection: "the push apply fails at variable resolution/validation before any change (fail-closed)"
    alert_route: "notify-ops-email"
  - mode: "token lacks create permission (bucket create 403)"
    detection: "push apply step fails on the cloudflare_r2_bucket create"
    alert_route: "notify-ops-email"
  - mode: "a bucket deleted or changed outside Terraform after creation"
    detection: "scheduled-terraform-drift plan shows a create/update on a *_soleur address"
    alert_route: "drift issue #10835"
  - mode: "token expires 2027-03-02 unmonitored"
    detection: "follow-up issue (Phase 6.1) with a 2027-02-01 re-evaluate line; until then the first apply or drift refresh after expiry fails"
    alert_route: "notify-ops-email / drift issue"
logs:
  where: "GitHub Actions logs for apply-web-platform-infra.yml and scheduled-terraform-drift.yml"
  retention: "90 days (GitHub Actions default)"
discoverability_test:
  command: curl -s "https://api.github.com/repos/jikig-ai/soleur/actions/workflows/apply-web-platform-infra.yml/runs?branch=main&per_page=1"
  expected_output: "\"conclusion\""
```

## Guard Contract

### Guard 1 — r2-soleur-account.tf shape guard

**Property.** Every R2 bucket declared in `r2-soleur-account.tf` is created on the Soleur account through
the `cloudflare.r2_soleur` alias, whose token is `var.cf_api_token_r2_soleur`, with a ruled name, the WEUR
hint and `prevent_destroy = true`, and the file declares nothing else.

**Assembly.** The chokepoint is the file `apps/web-platform/infra/r2-soleur-account.tf` (every resource
block in it, enumerated with the `block_of` / `attr` helpers copied from `workspaces-luks-header-web.test.sh`
— no new parser; if those helpers are not comment-aware, the suite strips `#` comments first, which H2 proves),
plus the one `provider "cloudflare"` block with `alias = "r2_soleur"`, enumerated across all top-level
`*.tf` (Terraform merges the directory). The expected name set is the ruled three; the bucket count is
asserted EXACTLY (3), and the resource-type set is asserted to be `{cloudflare_r2_bucket}`. The failure
message for a foreign resource says consumers belong in their group's file at cutover, so P3+ authors are
pointed away from this file rather than at the guard.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `account_id = var.cf_account_id` → `var.cf_r2_account_id` in one block | RED |
| 2 | `provider = cloudflare.r2_soleur` line deleted (falls back to the default provider) | RED |
| 3 | `provider` → `cloudflare.r2` (legacy alias) | RED |
| 4 | `prevent_destroy = true` removed / set to false | RED |
| 5 | a 4th compliant-looking `cloudflare_r2_bucket` appended after the three | RED (exact count) |
| 6 | a `doppler_secret` appended to the file | RED (type set) |
| 7 | alias block's `api_token = var.cf_api_token_r2_soleur` → `var.cf_api_token_r2` | RED |
| 8 | suite's own dispatch: the file path points at a missing file (0 blocks found) | RED (exact count 3 + floor) |
| 9 | `name` set to `"soleur-terraform-state"` (the unmanaged shared bucket) | RED (name set) |

Deleting the alias block from `main.tf` is not a row: `terraform validate` (T5 and the CI plan) already
fails on a reference to an undeclared provider. Must-PASS row (H2): a variant that differs only in
permitted ways (attribute order shuffled, extra whitespace, a `#` comment containing `cloudflare.r2`) →
GREEN.
Anchor: the expected names and the account variable are literals in the suite; changing both the file
and the suite in one diff is visible in review, and `cf_account_id`'s `!= legacy` validation in
`variables.tf` is an independent second check.

> **Addendum — 2026-12-04 (#13199 P2 review, PR #13416).** The review widened Guard 1. The text above is
> kept as the plan-time record. The structural review seat found that the stated property covers the whole
> root, while the predicates read one file (18 sandbox escapes stayed green). Three fix rounds followed.
> The suite (`apps/web-platform/infra/r2-soleur-account.test.sh`, 44 assertions) now has:
>
> - **G1** pins each block to its exact ruled lines, with each attribute assigned once.
> - **G4** checks root isolation across every top-level `*.tf`:
>   - no override or `.tf.json` file;
>   - no binding to the alias outside the file, whether `=` or `:`, quoted or not;
>   - no non-legacy R2 bucket elsewhere;
>   - no `moved`/`import`/`removed` block naming a `_soleur` address;
>   - an identifier census that pins `var.cf_api_token_r2_soleur` to one reference in `main.tf` and one in
>     `variables.tf`.
> - **G3** refuses any other provider block naming the token.
> - **L1**, a positive control: the comment stripper keeps every real block header and assignment line.
> - An ADR-193 harness self-test.
>
> "No new parser" no longer holds. `strip_comments` is now a small HCL lexer with a stack of string,
> interpolation and brace states, blanked heredoc bodies, and a fail-closed sentinel for an unterminated
> comment. Rounds 1 and 2 each found a real blinding in the lexer, which is why L1 exists. The suite
> header states its residuals: `terraform validate` and the CI plan are the engine of record, and a new
> mis-read shape becomes a G4 row. Matrix rows 1-9 above remain, now joined by the G1, G2, G3 and G4
> rows listed in the suite.

### Guard 2 — drift-scanner account binding for `*R2_SOLEUR*`

**Property.** A token stored under a key containing `R2_SOLEUR` is verified at the Soleur account, never
the legacy account, while every other `*R2*` key stays bound to the legacy account.

**Assembly.** The single chokepoint `verify_account_for()` in `scripts/check-cloudflare-token-drift.sh`,
whose arms one `case` evaluates in order; every verify call goes through `verify_value()`, which calls it.
Rows A2 (legacy R2), A2b (memo key carries the account) and new A2c (Soleur R2) quantify over it.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | the `*R2_SOLEUR*` arm moved AFTER `*R2*` (reorder) | RED (A2c: legacy verify call) |
| 2 | the `*R2_SOLEUR*` arm deleted | RED (A2c) |
| 3 | the arm's target changed to `$CF_VERIFY_R2_ACCOUNT` | RED (A2c) |
| 4 | the `*R2*` arm widened so `CF_API_TOKEN_R2` also maps to the Soleur account | RED (A2) |
| 5 | A2c's `run_sut` call removed (the row's own dispatch) | RED (floor 127) |

Rows 1-4 are scratch mutations of the scanner, run once during work and recorded in the PR body; only A2c
is committed (drift-test count 126 → 127).

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly — no consumer reads the new buckets.
  A broken merge apply turns `apply-web-platform-infra` red on `main`, which blocks later infra applies
  until a fix-forward PR lands; no running host, page or data path changes.
- **If this leaks, the user's data is exposed via:** no new user data exists in these buckets (empty at
  creation). The credential `CF_API_TOKEN_R2_SOLEUR` already exists in Tier B; this PR only references it
  by name and adds an inert placeholder to the PR plan.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** empty buckets with no consumer cannot affect one user; the
  later cutover PRs that move escrow and state carry the user-adjacent risk and set their own threshold.

`threshold: none, reason: the touched apps/web-platform/infra and workflow paths only declare three empty, unconsumed R2 buckets and a token reference; no user-facing or user-data path changes until a later #13199 cutover PR.`

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO ruling 2026-12-02 (comment 7359531352) sets scope; the follow-up consult (same date)
ruled ADR/C4 unchanged, a new shape guard, a blast-radius read, evidence mechanics (terraform 1.10.5,
64-char hcloud placeholder, jq-only extraction, shredded plan file), the `cf_account_id` wording and one
follow-up issue plus a #13086 comment. Legal (CLO gate B) applies only to `soleur-cla-evidence`, which is
P6. Operations/finance: R2 Paid already bought; empty buckets $0. Product/marketing/sales/support: none.
GDPR gate (Phase 2.7): skipped — no regulated-data surface and none of triggers (a)-(d): no new
processing, threshold `none`, no learnings/specs reader, no distribution surface.

## Open Code-Review Overlap

Checked 98 open `code-review` issues (2026-12-02) against every path in Files to Create/Edit. 4 touch
these files; all **acknowledged** (different concern; the edit here is a three-line target addition and a
one-line placeholder/`--preserve-env` addition, none of which changes the surface they track):

- #7098 (`apply-web-platform-infra.yml`: `set` without `-e` audit) — acknowledge: no `run:` body's shell options change.
- #8735 (`infra-validation.yml`: notify-main-failure misses cancelled jobs) — acknowledge: notify job untouched.
- #8487 (`infra-validation.yml`: capability-gate corpus follow-ups) — acknowledge: capability gate untouched.
- #7942 (`infra-validation.yml`: `*.mutation.sh` batteries run in no gate) — acknowledge: the new guard is
  `*.test.sh`, auto-registered, so it does not join that class.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "add provider alias `cloudflare.r2_soleur` (main.tf; api_token = var.cf_api_token_r2_soleur; retries 6 / min_backoff 15 / max_backoff 120)" | File 3 | mapped |
| 2 | "sensitive variable `cf_api_token_r2_soleur` (variables.tf; no default; charset validation ^[A-Za-z0-9_-]{40,}$; also fix the cf_account_id description" | File 4 | mapped |
| 3 | "a NEW file r2-soleur-account.tf with three buckets on var.cf_account_id via cloudflare.r2_soleur" | File 1 | mapped |
| 4 | "Do NOT touch the old bucket resources, doppler_secret header resources, local.r2_s3_endpoint, cf_r2_account_id, any backend block, or the cla-evidence root" | Unchanged list under Files to Edit; AC-P8 | mapped |
| 5 | "three -target= lines in .github/workflows/apply-web-platform-infra.yml" | File 5 | mapped |
| 6 | "PR-plan placeholder TF_VAR_cf_api_token_r2_soleur + --preserve-env entry in .github/workflows/infra-validation.yml" | File 6 | mapped |
| 7 | "apps/web-platform/infra/tests/web-hosts-eu-pin.tftest.hcl variables" | File 7 | mapped |
| 8 | "scripts/encryption-posture-ledger.json (three rows)" | File 8 | mapped |
| 9 | "tests/scripts/test-infra-privileged-tier-census.sh TIER_B_NAMES" | File 9 | mapped |
| 10 | "scripts/check-cloudflare-token-drift.sh `*R2_SOLEUR*` arm before `*R2*` pinning the Soleur account + a row in scripts/check-cloudflare-token-drift.test.sh" | Files 10-11 | mapped |
| 11 | "a mapping row in .github/actions/infra-credentials/infra-credentials.test.sh asserting CF_API_TOKEN_R2_SOLEUR -> TF_VAR_cf_api_token_r2_soleur" | File 12 | mapped |
| 12 | "knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md Tier-B list" | File 13 | mapped |
| 13 | "the plan must list every touched test to run locally" | Phase 3 table T1-T15 (T12 cut at plan review) | mapped |
| 14 | "Include a task to file a follow-up issue for Tier-B drift-scanner coverage of CF_API_TOKEN_R2 and CF_API_TOKEN_R2_SOLEUR plus a 2027-03-02 expiry monitor, if no open issue already covers it (check first)" | Phase 6.1-6.2 | mapped |
| 15 | "the plan must include running the Tier-A targeted plan from the ruling … and recording in the PR body: exactly 3 create, 0 other actions, all on cloudflare.r2_soleur" | Phase 4, AC-P11 | mapped |
| 16 | "Never print secret values; filter ::add-mask:: lines." | Phase 0.2, Phase 4 pipeline | mapped |
| 17 | "put them under `## Operator Holds` in the plan as `- Hold: Operator-authorizes: ...` items" | `## Operator Holds` | mapped |
| 18 | "PR body uses \"Ref #13199\" and \"Ref #12931\", never Closes" | Phase 6.3, AC-P12 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Files 1, 3-13 | asks 1-12 | asked |
| File 2 `r2-soleur-account.test.sh` | — | inferred — justification: CTO ruling 2026-12-02 fork 2: the account id is the invariant P2 exists for and no guard covers it outside the two LUKS files (`cq-write-failing-tests-before`) |
| Phase 5 blast-radius read | — | inferred — justification: CTO ruling 2026-12-02 fork 3: the merge applies the full default target set, so the owner's go needs the pending-drift read the targeted plan excludes |
| #13086 comment (6.2) | ask 14 "plus a 2027-03-02 expiry monitor, if no open issue already covers it (check first)" | asked (#13086 covers the expiry mechanism for project `soleur`) |
| Floor raises (Phase 2.9) | — | inferred — justification: the suites' anti-vacuity floors must equal realized counts or the new rows can be dropped silently |

### Split Assessment

- Subsystems touched: 4 — `apps/web-platform/infra`, `.github/{workflows,actions}`, `scripts`+`tests/scripts`, `knowledge-base/engineering`
- Planned files: 16 | Estimated changed lines: ~250
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the four roots are touched by one cross-cutting member addition; splitting
  would leave a merged resource with no target line (the #5566 guard would RED) or targets with no resource.

## Acceptance Criteria

### Pre-merge (PR)

- [x] AC-P1 `r2-soleur-account.tf` declares exactly three `cloudflare_r2_bucket` resources with the ruled
  addresses/names, `provider = cloudflare.r2_soleur`, `account_id = var.cf_account_id`, `location = "WEUR"`,
  `prevent_destroy = true`, carrying the WEUR placement-hint caveat; T1 green.
- [x] AC-P2 `main.tf` has `provider "cloudflare" { alias = "r2_soleur" … }` with `api_token =
  var.cf_api_token_r2_soleur`, retries 6, min_backoff 15, max_backoff 120; T2 green.
- [ ] AC-P3 `variables.tf` declares `cf_api_token_r2_soleur` sensitive, no default, validation
  `^[A-Za-z0-9_-]{40,}$` with a fixed `error_message`; the `cf_account_id` description no longer says
  "R2 is NOT on this account"; T5 green.
- [x] AC-P4 The default push-apply `-target=` block contains the three addresses; T6 green.
- [ ] AC-P5 `infra-validation.yml` exports the placeholder and lists `TF_VAR_cf_api_token_r2_soleur` in
  `--preserve-env=`; the PR's own `infra-validation` plan job is green.
- [x] AC-P6 Ledger has three new rows; T7 PASS with 0 unledgered.
- [x] AC-P7 `TIER_B_NAMES` has `CF_API_TOKEN_R2_SOLEUR` (T8); drift scanner arm + A2c (T9); mapping rows
  (T10); the runbook Tier-B list names `CF_API_TOKEN_R2_SOLEUR`.
- [x] AC-P8 `git diff --name-only origin/main...HEAD` lists none of `workspaces-luks-header.tf`,
  `workspaces-luks-header-web.tf`, `infra-privileged-environment.tf`, `apps/cla-evidence/`, the ADR-329
  file, `model.c4`; `git diff origin/main...HEAD -- apps/web-platform/infra/variables.tf` touches no line
  of `variable "cf_r2_account_id"`; no `backend` block changes.
- [ ] AC-P9 T1-T11 and T13-T15 all green locally, output bounded.
- [x] AC-P10 Phase 0.2 recorded: name present and shape `1` (or `unverified locally` with the mint
  comment cited). No value printed anywhere.
- [ ] AC-P11 PR body `## Go evidence`: `Plan: 3 to add, 0 to change, 0 to destroy`, three `create` on
  `cloudflare.r2_soleur`, account prefix `66d4f93f`, terraform 1.10.5 — or `fallback evidence: <reason>`
  per Phase 4.
- [ ] AC-P12 PR body: first line answers the production-mutation question; `Ref #13199` and `Ref #12931`,
  no `Closes`/`Fixes`/`Resolves`; the Phase 5 blast-radius line with its read time; the same-names note;
  the follow-up issue number; the exact go command `gh pr merge 13416 --squash`.
- [ ] AC-P13 Follow-up issue filed (or an existing one cited after re-check) and the #13086 comment posted.
- [ ] AC-P14 No merge, no auto-merge, no `terraform apply`, no dispatch, no Doppler/Cloudflare/GitHub
  secret write by any agent before the owner's go (`gh pr view 13416 --json autoMergeRequest,state` reads
  `null`, `OPEN`).

### Post-merge (owner's go only; not run by this pipeline)

- [ ] AC-M1 The `apply-web-platform-infra` run for the merge commit is green and its plan summary lists
  the three `cloudflare_r2_bucket.*_soleur` creates; the `registry-host-replace-dispatch` run woken by the
  same push concluded `deliver=false`.
- [ ] AC-M2 The next `scheduled-terraform-drift` comment on #10835 shows no change on any `*_soleur` address.

## Test Scenarios

- (unit) Given the new file, when T1 runs, then all shape predicates hold and every mutation row is RED.
- (unit) Given key `CF_API_TOKEN_R2_SOLEUR` refused by the user endpoint, when the scanner verifies it,
  then it asks `/accounts/66d4f93f…/tokens/verify` and never the legacy account (A2c); `CF_API_TOKEN_R2`
  still goes to the legacy account (A2).
- (unit) Given a Tier-B payload carrying `CF_API_TOKEN_R2_SOLEUR`, when the loader runs, then
  `$GITHUB_ENV` has `TF_VAR_cf_api_token_r2_soleur` (row 3).
- (integration) Given placeholders for every Tier-B var, when the targeted Tier-A plan runs, then exactly
  three creates on `cloudflare.r2_soleur` appear (Phase 4).
- (integration) Given the tftest variables block, when `terraform test` runs, then all 15 EU-pin run
  blocks still pass (no "No value for required variable").
- (regression) Legacy file-scoped guards (T3), the Tier-B census (T8) and the ledger sweep (T7) stay green.

## Dependencies & Risks

- **Create permission not probed.** The mint probes proved list access on the Soleur account and denial
  on the legacy one, not a bucket CREATE, and a `-refresh=false` plan cannot show it. If the token cannot
  create, the apply fails on those three addresses; Terraform applies independent resources in parallel,
  so other pending changes in the default set may still land in the same run. Mitigation: the Phase 5
  read names what else is pending; "Workers R2 Storage Write" is Cloudflare's bucket-edit permission group.
- **Real token shape at merge.** The variable's validation runs against the real 53-char value only at
  the merge apply; Phase 0.2 checks the shape beforehand without printing it.
- **Unrelated provider configuration in the targeted plan** (the ruling's "Not checked"): fallback
  evidence path defined (Phase 4).
- **Drift comment staleness** (up to 12h): re-read at go time (Phase 5).
- **Token expiry 2027-03-02 unmonitored** until the follow-up lands; re-evaluate line 2027-02-01.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- Terraform resolves every root variable before `-target` pruning: a missing `cf_api_token_r2_soleur`
  anywhere (tftest, PR plan, Tier B) fails the whole plan, not one resource.
- The Tier-A placeholder must stay a 40+ char literal of `[A-Za-z0-9_-]` or the new validation fails the
  PR plan; it must never be built from a Doppler read (newline injection into `$GITHUB_ENV`).
- The drift-scanner `case` is first-match: `*R2_SOLEUR*` must precede `*R2*`.
- The three `-target=` lines stay even if a bucket block is later removed: in this target-scoped root,
  dropping both the block and its target makes the deletion a silent no-op
  (`learnings/2026-07-17-target-scoped-terraform-apply-makes-resource-deletion-a-silent-noop.md`).
- `location` and `name` force replacement (provider 4.52.7); with `prevent_destroy` that is a plan-time
  error, so a later move is a new address plus `moved {}`, and every `moved` base must also be in the
  push-apply `-target=` set (learning of 2026-07-02 on `moved` blocks wedging targeted CI applies).
- The plan file written in Phase 4 holds every `TF_VAR` value; it lives under `umask 077` in the session
  scratchpad and the `EXIT` trap deletes it on every path; only `jq`-selected fields are printed.
