---
title: "feat(keyward): read state bucket with Tier-A read-only R2 credentials in preflight"
type: feat
date: 2026-12-21
slug: feat-keyward-preflight-readonly-r2-token
branch: feat-one-shot-13822-keyward-preflight-ro-r2
issue: 13822
closes: 13822
priority: p2-medium
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: false
risk_tier: medium
---

# feat(keyward): read state bucket with Tier-A read-only R2 credentials in preflight

## Overview

`keyward-admin preflight` runs the agent-safe, read-only deploy pre-checks (Guard 6 state ETag pin verification, git cleanliness, account tripwire, PQ TLS handshake) without a terminal, keyward admin key, or deploy token. Today its state step calls the shared `stateCreds()` helper, which reads the write-capable Tier-B R2 credentials (`TF_STATE_AWS_ACCESS_KEY_ID` and `TF_STATE_AWS_SECRET_ACCESS_KEY`) from Doppler `soleur-infra-privileged/prd` — the exact write privilege Guard 6 exists to defend against, and a blocker if an agent's Doppler identity loses access to `soleur-infra-privileged`.

This plan switches `preflightCore`'s state step to a dedicated `preflightStateCreds()` helper that reads the existing Tier-A bucket-scoped **Object Read** R2 credentials (`AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY`) from Doppler `soleur/prd_terraform` — the non-privileged config `preflight` already reads for `KEYWARD_CF_ACCOUNT_ID`. `deployCore` continues reading `TF_STATE_AWS_*` from `soleur-infra-privileged/prd` via `stateCreds()`, because `terraform apply` writes state and re-pins the ETag with the same credential pair. Static tuple-level census tests (`account-census.test.js`), per-command behavioral credential-routing tests (`admin-cli.test.js`), `HELP`, `apps/keyward/README.md`, and an `ADR-341` amendment close the E2 residual cleanly with zero new R2 tokens, zero Terraform edits, and zero production apply steps.

## Research Reconciliation — Spec vs. Codebase

| Issue #13822 Claim (filed 2026-12-09 during #13809 E2) | Codebase & Live Reality (verified 2026-12-21, post-#13199 P4) | Plan Response |
|---|---|---|
| "A bucket-scoped **read-only** R2 token for the `keyward/` state object exists, managed by Terraform. It lives in a non-privileged Doppler config." | (1) `keyward/terraform.tfstate` lives in `soleur-terraform-state` on the **main Soleur Cloudflare account** (`66d4f93f7397f196544e9fe84c3557c2`, moved 2026-12-15 by `#13199 P4` / PR `#14137`), NOT the dedicated Keyward account (`ef4cdddb9aae42cb52055c99a4e8b912`, `apps/keyward/infra/variables.tf:6`). `apps/keyward/infra` cannot mint tokens on `66d4f93f...`, and Guard 3 (`apps/keyward/infra/main.test.sh`) forbids any second `cloudflare_account_token`. (2) `apps/web-platform/infra` bootstraps `soleur-terraform-state` outside Terraform (`r2-soleur-account.tf:5-8`), holds no `Account API Tokens: Write` credential (`ADR-130`), cannot derive R2 S3 keys from `cloudflare_api_token` (`workspaces-luks-header.tf:21-25`), and writes managed resources to Tier-A-readable state (`infra-privileged-environment.tf:6-20`, `ADR-241 D3`). (3) Cloudflare R2 does **not** support key-prefix-scoped (`keyward/`-only) tokens — minimum scope is one bucket (`soleur-terraform-state`), and unpinned `stateGuard` (`keyward-admin.ts:1736-1747`) must also list `env:/`. (4) A bucket-scoped Object Read R2 token for `soleur-terraform-state` **already exists** in the non-privileged Tier-A config `soleur/prd_terraform` (`AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY`, prefix `83d6221c`, minted at `#13199 P4` step 5 mint c, proven live for `apps/keyward/infra` init in P4 receipt `#13199#issuecomment-7735619195`). | Reuse the existing Tier-A `soleur/prd_terraform` `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` pair for `preflightCore` (CTO Ruling `T1`, Option A; scope adjustment transparently recorded in `decision-challenges.md` `T1a`). Zero Terraform edits, zero duplicate R2 tokens, zero operator minting/apply holds. Document the honest residuals (bucket-level read across shared roots per ADR-241 D9 R2, operator-minted per ADR-130/ADR-241 D3, `soleur/prd_terraform` branch inheritance already required by `KEYWARD_CF_ACCOUNT_ID`) in `HELP`, `README.md`, and `ADR-341`. |
| "`preflight`'s state step reads that token instead of `TF_STATE_AWS_*` from `soleur-infra-privileged/prd`." | Confirmed at `apps/keyward/bin/keyward-admin.ts:1858-1863` (`stateCreds`) and `2317` (`preflightCore`). `preflightCore` already reads `KEYWARD_CF_ACCOUNT_ID` from `soleur/prd_terraform` (`resolveDeployAccount`, line 1388). | Introduce `preflightStateCreds(get)` reading `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` from `soleur/prd_terraform`, wire `preflightCore` to it, keep `deployCore` on `stateCreds(get)` (CTO Ruling `T3`), and lock both with static tuple census + behavioral routing tests (CTO Ruling `T2`). |
| "The README, HELP and the ADR-341 residual are updated." | Confirmed stale write-capable wording in `apps/keyward/bin/keyward-admin.ts:2281-2282, 2455-2458, 2492-2493`, `apps/keyward/README.md:77, 107`, `apps/keyward/worker/test/admin-cli.test.js:4454-4460`, and `knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md:123`. | Update all four sites atomically, keeping `admin-cli.test.js:1187`'s `as the caller)$` anchor intact and replacing the old `not.toMatch(/preflight[^]{0,80}read-only/)` assertion with explicit read-only and no-`soleur-infra-privileged` assertions. |

## Research Insights

### Premise Validation (Phase 0.6)

- **Issue `#13822` state:** Open (`priority/p2-medium`, `type/security`, `domain/engineering`, milestone `Post-MVP / Later`). References `#13809` (merged), `#13799` (merged), epic `#13780`.
- **Collision pre-check (`collision-precheck.sh 13822`):** Only open PR naming `#13822` is this branch's own draft PR `#14486`. Foreign rows are unrelated `test-all.sh` runs in other worktrees.
- **`#13199 P4` status:** PR `#14137` merged `2026-12-15T12:02:57Z` (`b6a9003d69b71305e00a7e22173cfc2f151a77a9`). Receipt `#13199#issuecomment-7735619195` confirms `soleur-terraform-state` now resides on the Soleur account (`66d4f93f7397f196544e9fe84c3557c2`), Tier-B `soleur-infra-privileged/prd` prefix is `5632610c`, Tier-A `soleur/prd_terraform` prefix is `83d6221c`, and local `terraform init` under Tier-A succeeded on `apps/keyward/infra` (6 instances).
- **ADR corpus check (`ADR-241`, `ADR-341`, `ADR-130`, `ADR-329`):** `ADR-241 D3` explicitly forbids Terraform-minted R2 tokens in `apps/web-platform/infra` (operator-minted per `ADR-130`, state is Tier-A readable). `ADR-241 D4` & `D9 R7` establish `soleur/prd_terraform` `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` as the canonical Tier-A bucket-scoped Object Read R2 pair for `soleur-terraform-state`.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**
1. Running `keyward-admin preflight` never reads `soleur-infra-privileged/prd` or any write-capable R2 state credential.
2. `keyward-admin preflight`'s Guard 6 state check (`HeadObject` on `keyward/terraform.tfstate` and `ListObjectsV2` on `env:/`) succeeds using a bucket-scoped read-only R2 token from a non-privileged Doppler config, even when the caller's Doppler identity has no access to `soleur-infra-privileged`.
3. `keyward-admin deploy` retains write-capable `TF_STATE_AWS_*` credentials from `soleur-infra-privileged/prd` for `stateGuard`, `recheckState`, `terraform`, and `applyWithRepin` so applies and re-pins never fail with 403 or suffer credential split-brain.
4. CI statically and behaviorally prevents any regression in Doppler `(project, config, name)` reads across keyward surfaces and between `preflightCore` and `deployCore`.
5. `HELP`, `apps/keyward/README.md`, and `ADR-341` accurately document the read-only credential source and its remaining residuals.

**Cut List:**
- **New Terraform-managed R2 API token resource** -> Property 2 -> Cut: structurally blocked by account isolation (`apps/keyward/infra` is on `ef4cdddb...`, not `66d4f93f...`), `ADR-130`, and `ADR-241 D3`; Property 2 is already satisfied by the live Tier-A `soleur/prd_terraform` `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` pair.
- **Second operator-minted Object Read R2 token / new Doppler project** -> Property 1 & 2 -> Cut: Cloudflare R2 cannot scope narrower than bucket `soleur-terraform-state`, and `preflight` already reads `soleur/prd_terraform` (`KEYWARD_CF_ACCOUNT_ID`), so a duplicate token buys zero blast-radius reduction while adding permanent rotation overhead (CTO Ruling `T1`).
- **Dual R2 credential loading inside `deployCore`** -> Property 3 -> Cut: `deployCore` already holds `TF_STATE_AWS_*`, `DOPPLER_TOKEN_TF`, and `deployToken`; fetching a second read-only pair adds no security boundary and introduces post-apply re-pin split-brain (CTO Ruling `T3`).

### Institutional Learnings Applied

- **`2026-12-09-two-correct-rulings-composed-into-a-laundering-path.md` (#13799, #13822):** Keep `preflight`'s refused state ETag reported strictly as `liveEtag` (leaving `etag: null`) so a refused preflight can never be laundered into an off-machine recovery record; test wiring at the `preflightCore`/`deployCore` boundary rather than only on isolated helpers.
- **`2026-07-07-doppler-branch-config-does-not-isolate-secrets.md`:** Acknowledge explicitly in `ADR-341` and `README.md` that `soleur/prd_terraform` is a branch config of `soleur/prd` (non-privileged Tier-A relative to `soleur-infra-privileged`, already required by `resolveDeployAccount` for `KEYWARD_CF_ACCOUNT_ID`), never overclaiming project-level isolation from `soleur/prd`.

### CTO Technical Rulings (2026-12-21, `decision-challenges.md`)

- **T1:** Ruled by CTO agent, 2026-12-21: Option A — reuse existing Tier-A `soleur/prd_terraform` `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` via `preflightStateCreds`, keep `deployCore` on Tier-B `TF_STATE_AWS_*`, document residuals in `HELP`, `README.md`, and `ADR-341`; during implementation/QA, verify live `keyward-admin preflight` against `soleur-terraform-state` and verify `#13199` P4 receipt / Object Read-only scope before closing `#13822`.
- **T2:** Ruled by CTO agent, 2026-12-21: Option A — enforce BOTH a static `(project, config, name)` tuple census in `apps/keyward/worker/test/account-census.test.js` AND per-command behavioral wiring assertions in `apps/keyward/worker/test/admin-cli.test.js` (recording `(project, config, name)` on `deployWorld.dopplerGet` and `(accessKeyId, secretAccessKey)` on `deployWorld.store`).
- **T3:** Ruled by CTO agent, 2026-12-21: Option A — keep `deployCore` using `stateCreds` (`TF_STATE_AWS_*` from `soleur-infra-privileged/prd`) for `stateGuard`, `recheckState`, `applyWithRepin`, and `terraform` `env`; restrict `preflightStateCreds` exclusively to `preflightCore`.

## Open Code-Review Overlap

- `#14341` (*keyward custody audit: review follow-ups after #14322*): **Acknowledge** — touches `apps/keyward/bin/keyward-custody-audit.sh` and `keyward-custody-names.json`, which this plan does not modify. Remains open for its own cycle.

## Problem Statement / Motivation

In PR `#13809`, CTO ruling E2 accepted a temporary residual: `keyward-admin preflight` reused `stateCreds()` (`soleur-infra-privileged/prd` `TF_STATE_AWS_ACCESS_KEY_ID` / `TF_STATE_AWS_SECRET_ACCESS_KEY`), which grants **read/write** access to `soleur-terraform-state`. That left two concrete weaknesses:

1. **Privilege inversion against Guard 6:** Guard 6 (`stateGuard`) exists specifically to detect unauthorized writes to `keyward/terraform.tfstate`, yet the agent-run preflight check held write-capable credentials to that exact bucket.
2. **Operational fragility:** When an agent's Doppler identity is narrowed to exclude Tier-B `soleur-infra-privileged/prd`, `preflight`'s state check degrades to `unmeasured` (exit 2) even though read-only Tier-A credentials already exist in `soleur/prd_terraform`.

## Proposed Solution

### Architecture

Split state-credential fetching in `apps/keyward/bin/keyward-admin.ts` along the existing Tier-A / Tier-B boundary (`ADR-241`):

1. **`stateCreds(get: DopplerGet)` (Tier B, deploy-only):** unchanged — reads `TF_STATE_AWS_ACCESS_KEY_ID` and `TF_STATE_AWS_SECRET_ACCESS_KEY` from `("soleur-infra-privileged", "prd", ...)`. Called exclusively by `deployCore`.
2. **`preflightStateCreds(get: DopplerGet)` (Tier A, preflight-only):** new helper — reads `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` from `("soleur", "prd_terraform", ...)`. Called exclusively by `preflightCore`.

No Terraform root is modified:
- `apps/keyward/infra/` targets the dedicated Keyward account (`ef4cdddb9aae42cb52055c99a4e8b912`) and stays untouched (Guard 3 `main.test.sh` remains 100% unchanged and green).
- `apps/web-platform/infra/` stays untouched (`soleur-terraform-state` and its Tier-A Object Read pair live outside Terraform per `r2-soleur-account.tf`, `ADR-130`, and `ADR-241 D3`).

### Implementation Details

#### 1. `apps/keyward/bin/keyward-admin.ts`

- Update comment above `stateCreds` to state it is deploy-only (write-capable backend + guard credentials from `soleur-infra-privileged/prd`).
- Add `preflightStateCreds(get: DopplerGet)`:
  ```ts
  // The bucket-scoped read-only R2 keys of the shared state bucket (ADR-241 D4, #13822):
  // read by preflight only, from Tier-A soleur/prd_terraform (never soleur-infra-privileged/prd).
  function preflightStateCreds(get: DopplerGet) {
    return {
      accessKeyId: get("soleur", "prd_terraform", "AWS_ACCESS_KEY_ID"),
      secretAccessKey: get("soleur", "prd_terraform", "AWS_SECRET_ACCESS_KEY"),
    };
  }
  ```
- In `preflightCore`:
  - Update the doc comment above `preflightCore` to state that the state guard reads the bucket-scoped read-only R2 keys (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`) from Doppler `soleur/prd_terraform` with the caller's own Doppler identity (never `soleur-infra-privileged/prd`).
  - Replace `const creds = stateCreds(d.dopplerGet);` with `const creds = preflightStateCreds(d.dopplerGet);`.
- In `HELP`:
  - Under `preflight`: replace `The state guard reads the state-backend R2 credentials (write-capable) from Doppler soleur-infra-privileged/prd with the caller's own Doppler identity.` with:
    `The state guard reads the bucket-scoped read-only R2 state credentials (AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY) from Doppler soleur/prd_terraform with the caller's own Doppler identity (never soleur-infra-privileged/prd).`
  - Under `Agent-safe`: replace `and preflight (it reads no keyward key or token file; it does read the write-capable state-backend R2 keys from Doppler as the caller).` with:
    `and preflight (it reads no keyward key or token file; it reads the bucket-scoped read-only R2 state keys from Doppler soleur/prd_terraform as the caller).`
    (Preserves the `as the caller)` sentence ending pinned by `admin-cli.test.js` `firstSentence(safe)`.)

#### 2. `apps/keyward/worker/test/account-census.test.js`

- Update `ALLOWED_DOPPLER[ADMIN]` to exact sorted list:
  `["AWS_ACCESS_KEY_ID", "AWS_SECRET_ACCESS_KEY", "DOPPLER_TOKEN_TF", "KEYWARD_CF_ACCOUNT_ID", "TF_STATE_AWS_ACCESS_KEY_ID", "TF_STATE_AWS_SECRET_ACCESS_KEY"]`.
- Add `ALLOWED_DOPPLER_TUPLES` and `dopplerTuples(src)` extractor capturing exact `(project, config, name)` triples from every `dopplerGet(...)` / `get(...)` three-literal call:
  ```js
  const ALLOWED_DOPPLER_TUPLES = {
    [ADMIN]: [
      "soleur/prd_terraform/AWS_ACCESS_KEY_ID",
      "soleur/prd_terraform/AWS_SECRET_ACCESS_KEY",
      "soleur/prd_terraform/KEYWARD_CF_ACCOUNT_ID",
      "soleur-infra-privileged/prd/DOPPLER_TOKEN_TF",
      "soleur-infra-privileged/prd/TF_STATE_AWS_ACCESS_KEY_ID",
      "soleur-infra-privileged/prd/TF_STATE_AWS_SECRET_ACCESS_KEY",
    ].sort(),
  };
  ```
- Assert `dopplerTuples(code(f, read(f)))` equals `ALLOWED_DOPPLER_TUPLES[f] ?? []` AND raw-file `uniq(dopplerTuples(read(f)))` has zero extra entries (same dual-pass stripper-desync defense as `dopplerNames`).
- Add harness rows proving `dopplerTuples` catches a mutated project (`soleur-infra-privileged/prd/AWS_ACCESS_KEY_ID`), mutated config (`soleur/prd/KEYWARD_CF_ACCOUNT_ID`), and stripper-desync raw fallback.

#### 3. `apps/keyward/worker/test/admin-cli.test.js`

- In `deployWorld(opts)`:
  - Record `dopplerCalls` (`{ project, config, name }[]`) and `storeCreds` (`{ accessKeyId, secretAccessKey }[]`) alongside `events`.
  - Keep `events.push(\`doppler:${name}\`)` intact for existing event-sequence assertions, return `SYNTHETIC-${project}/${config}/${name}` for secret values (or support optional `opts.doppler` callback / `opts.denyPrivileged` flag that throws `new Unmeasured(...)` when `project === "soleur-infra-privileged"`).
- Add/update tests in `describe("keyward-admin preflight (CTO D7)")`:
  - Assert `preflightCore` calls `dopplerGet` with ONLY `("soleur", "prd_terraform", "KEYWARD_CF_ACCOUNT_ID")`, `("soleur", "prd_terraform", "AWS_ACCESS_KEY_ID")`, and `("soleur", "prd_terraform", "AWS_SECRET_ACCESS_KEY")` — never `soleur-infra-privileged` and never `TF_STATE_AWS_*` or `DOPPLER_TOKEN_TF`.
  - Assert `preflightCore` passes `("soleur", "prd_terraform", "AWS_ACCESS_KEY_ID")` and `("soleur", "prd_terraform", "AWS_SECRET_ACCESS_KEY")` values to `d.store(accessKeyId, secretAccessKey)`.
  - Assert `preflightCore` returns exit 0 (`preflight: "pass"`) when `dopplerGet` denies every read from `soleur-infra-privileged` (`denyPrivileged: true`, simulating an agent identity without Tier-B access — directly testing `#13822` §Re-evaluate when).
  - Assert `preflightCore` returns `state.status === "unmeasured"` (exit 2) when `soleur/prd_terraform` `AWS_ACCESS_KEY_ID` or `AWS_SECRET_ACCESS_KEY` cannot be read (e.g. missing/unreadable credential).
  - Update the `--help` test (`preflight takes no flags...`): assert `HELP` states `preflight` reads the bucket-scoped read-only R2 state keys from `soleur/prd_terraform`, assert `HELP`'s `preflight` entry and `Agent-safe` sentence do NOT mention `write-capable` or `soleur-infra-privileged/prd` as the source it reads (`never soleur-infra-privileged/prd` is fine in the `preflight` entry — assert the exact updated phrasing cleanly).
- Add test in `describe("keyward-admin deployCore wiring (Guards 1, 4, 6)")`:
  - Assert `deployCore` reads `TF_STATE_AWS_ACCESS_KEY_ID`, `TF_STATE_AWS_SECRET_ACCESS_KEY`, and `DOPPLER_TOKEN_TF` from `soleur-infra-privileged/prd` (plus `KEYWARD_CF_ACCOUNT_ID` from `soleur/prd_terraform`), NEVER reads `AWS_ACCESS_KEY_ID` or `AWS_SECRET_ACCESS_KEY` from Doppler, and passes the exact `soleur-infra-privileged/prd` `TF_STATE_AWS_*` values to BOTH `d.store(...)` and every Terraform invocation's `env.AWS_ACCESS_KEY_ID` / `env.AWS_SECRET_ACCESS_KEY`.
- Add README anchor check verifying `apps/keyward/README.md` no longer describes `preflight` as reading write-capable credentials or `soleur-infra-privileged/prd`.

#### 4. `apps/keyward/README.md`

- §Deploy step 2: update `preflight` description to state its state step reads the bucket-scoped read-only R2 state credentials (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, Object Read on `soleur-terraform-state` only, operator-minted per ADR-130 / ADR-241 D3) from Doppler `soleur/prd_terraform` with the caller's own Doppler identity (never `soleur-infra-privileged/prd`). Note the honest residual: R2 tokens scope to the bucket (not a key prefix), so the pair can read the other shared roots in `soleur-terraform-state` (Tier-A posture, ADR-241 D9 R2), and `soleur/prd_terraform` is the same non-privileged Tier-A config `preflight` already reads for `KEYWARD_CF_ACCOUNT_ID`.
- §Operating (`Agent-safe` paragraph): update `(it does read the write-capable state-backend R2 keys from Doppler as the caller)` to `(it reads the bucket-scoped read-only R2 state keys from Doppler soleur/prd_terraform as the caller)`.

#### 5. `knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md`

- Add `amended_by` entry in frontmatter:
  `- "#13822 (2026-12-21) — preflight reads Tier-A bucket-scoped read-only R2 state credentials (soleur/prd_terraform AWS_*); see ## Amendment 2026-12-21"`
- Add a brief superseded pointer immediately under `**Residual added by the fix round (E2, amends D7).**` pointing to `## Amendment 2026-12-21`.
- Append `## Amendment 2026-12-21: preflight uses Tier-A read-only R2 state credentials (#13822)` documenting:
  - Closure of the E2 write-capable-preflight residual (`preflightCore` reads `soleur/prd_terraform` `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY`; `deployCore` keeps `soleur-infra-privileged/prd` `TF_STATE_AWS_*`).
  - CTO rulings `T1`–`T3` and why no new Terraform-managed or duplicate R2 token was minted (dedicated vs Soleur account, `ADR-130`, `ADR-241 D3`, Cloudflare R2 bucket-minimum scope, unpinned `stateGuard` `env:/` list).
  - Remaining honest residuals: bucket-level Object Read covers the 9 shared roots in `soleur-terraform-state` (Tier-A accepted per `ADR-241 D9 R2`), token is operator-minted (`ADR-130` / `ADR-241 D3`), and `soleur/prd_terraform` is a branch config of `soleur/prd` (already required by `resolveDeployAccount` for `KEYWARD_CF_ACCOUNT_ID`).

## Alternative Approaches Considered

| Alternative | Verdict | Why Rejected |
|---|---|---|
| **Option B:** Operator-mint a second bucket-scoped Object Read R2 token on `soleur-terraform-state` into a new Doppler project or new secret names | Rejected (CTO `T1`) | Identical Cloudflare R2 blast radius (R2 cannot scope narrower than bucket `soleur-terraform-state`), adds an operator minting/rotation burden and a second standing R2 token, consumes a Doppler project slot, and still leaves `preflight` reading `soleur/prd_terraform` for `KEYWARD_CF_ACCOUNT_ID`. |
| **Option C:** Manage the R2 read-only token in Terraform (`apps/keyward/infra` or `apps/web-platform/infra`) | Rejected (CTO `T1`) | Structurally blocked: `apps/keyward/infra` targets dedicated account `ef4cdddb...` (not `66d4f93f...` where `soleur-terraform-state` lives) and Guard 3 pins every resource to `local.cf_account_id`; `apps/web-platform/infra` holds no `Account API Tokens: Write` token (`ADR-130`), cannot derive R2 S3 creds from `cloudflare_api_token` (`workspaces-luks-header.tf:21-25`), and stores managed resources in Tier-A-readable state (`ADR-241 D3`). |
| **Dual credentials inside `deployCore`:** fetch read-only `AWS_*` for `deployCore`'s `stateGuard` and `TF_STATE_AWS_*` for `terraform` | Rejected (CTO `T3`) | Zero security gain (same process already holds `TF_STATE_AWS_*`, `DOPPLER_TOKEN_TF`, and `deployToken`), adds two Doppler CLI round-trips per deploy, and introduces post-apply ETag re-pin split-brain during partial rotations. |

## Files to Edit

1. `apps/keyward/bin/keyward-admin.ts` — add `preflightStateCreds()`, wire `preflightCore` to it, keep `deployCore` on `stateCreds()`, update comments and `HELP`.
2. `apps/keyward/worker/test/account-census.test.js` — update `ALLOWED_DOPPLER[ADMIN]`, add `dopplerTuples()` and `ALLOWED_DOPPLER_TUPLES` static `(project, config, name)` census + harness rows.
3. `apps/keyward/worker/test/admin-cli.test.js` — record `(project, config, name)` on `deployWorld.dopplerGet` and `(accessKeyId, secretAccessKey)` on `deployWorld.store`; add behavioral routing tests for `preflightCore` (including `denyPrivileged` and unreadable `AWS_*`) and `deployCore`; update `HELP` assertions and add README anchor assertions.
4. `apps/keyward/README.md` — update §Deploy step 2 and §Operating `Agent-safe` paragraph for `preflight`'s read-only `soleur/prd_terraform` R2 credentials and honest residuals.
5. `knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md` — add `amended_by` entry, superseded pointer under E2 residual, and `## Amendment 2026-12-21`.

## Files to Create

None (planning artifacts only: this plan and `knowledge-base/project/specs/feat-one-shot-13822-keyward-preflight-ro-r2/{spec.md,tasks.md,decision-challenges.md}`).

## Attack Surface Enumeration

Code paths touching the keyward R2 state bucket credential boundary:

1. **`keyward-admin preflight` (`preflightCore`, agent-run):** Previously fetched `soleur-infra-privileged/prd` `TF_STATE_AWS_*` (write-capable). **Fixed** by switching to `preflightStateCreds` (`soleur/prd_terraform` `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY`, Object Read only).
2. **`keyward-admin deploy` (`deployCore`, operator-attended):** Fetches `soleur-infra-privileged/prd` `TF_STATE_AWS_*` (write-capable) and `DOPPLER_TOKEN_TF`. **Safe (by design, CTO `T3`)**: `deploy` runs attended by the operator with KEK custody (`deployToken`) and must write `keyward/terraform.tfstate`.
3. **`keyward-admin` other commands (`keygen`, `rotate-admin-keys`, `window`, `lock`, `arm`, `status`, `ack-recovery`, `reset-label`, `smoke`):** Never call `dopplerGet`, `stateCreds`, `preflightStateCreds`, or `r2StateStore`. **Checked** by `account-census.test.js` (only 6 exact Doppler tuples in `keyward-admin.ts`, zero in any other keyward surface).
4. **Doppler/TLS interception env vars (`DOPPLER_TOKEN`, `DOPPLER_API_HOST`, `DOPPLER_CONFIG_DIR`, `HTTPS_PROXY`, etc.):** Already refused by `refuseInterceptionEnv` before any Doppler call in `preflightCore` and `deployCore`; `toolEnv` isolates `doppler` subprocess env to `PATH`, passwd `HOME`, `DBUS_SESSION_BUS_ADDRESS`, `XDG_RUNTIME_DIR`. **Unchanged and preserved.**
5. **Remaining residuals (documented, not hidden):**
   - `soleur/prd_terraform` `AWS_*` has Object Read over the entire `soleur-terraform-state` bucket (all 9 shared roots) because R2 has no prefix-scoped tokens (`ADR-241 D9 R2` accepted Tier-A posture).
   - `soleur/prd_terraform` is a branch config of `soleur/prd` (already required by `resolveDeployAccount` for `KEYWARD_CF_ACCOUNT_ID`).
   - `soleur-terraform-state` lives on the main Soleur account (`66d4f93f...`), outside keyward's custody audit; Guard 6's local ETag pin (`state.etag`) remains the tamper-detection control.

## User-Brand Impact

- **If this lands broken, the user experiences:** A broken `keyward-admin preflight` or `deploy` state check blocks attended keyward deployments (admin key rotation, emergency patches, slice C cutover), delaying security updates or break-glass recovery for the git-data host holding user repositories.
- **If this leaks, the user's repositories / git-data LUKS custody is exposed via:** If `preflight` continued holding write-capable `TF_STATE_AWS_*` credentials, a compromised agent session running `preflight` could overwrite `keyward/terraform.tfstate` (or other shared roots' Terraform state) before an attended apply; switching to bucket-scoped Object Read removes that write vector.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Keyward guards the LUKS passphrase for the git-data host storing user repositories, so a regression in keyward's deploy/preflight custody guards or an unauthorized state write threatens single-user (and multi-user) repository availability and confidentiality rather than being a zero-impact internal chore.

## Observability

```yaml
liveness_signal:
  what: "keyward-admin preflight JSON line ({preflight,env,git,account,pq,state}) + exit code (0 pass, 1 refused, 2 unmeasured)"
  cadence: "per-run (invoked before every attended keyward deploy and post-deploy ETag recording)"
  alert_target: "operator / agent session stdout and post-merge follow-through issue; live Worker health remains monitored by betteruptime_monitor.keyward_health and cron-keyward-deploy-watch"
  configured_in: "apps/keyward/bin/keyward-admin.ts (preflightCore) and apps/web-platform/infra/uptime-alerts.tf (keyward_health)"

error_reporting:
  destination: "CLI stdout JSON (state.status=unmeasured|refused + state.reason) and stderr via formatFatal; no Sentry event emitted by local CLI preflight"
  fail_loud: "Missing or denied soleur/prd_terraform AWS_ACCESS_KEY_ID/AWS_SECRET_ACCESS_KEY throws Unmeasured -> state.status='unmeasured', preflight='unmeasured', exit 2; ETag mismatch throws StateRefused -> state.status='refused', etag=null, liveEtag=<etag>, exit 1"

failure_modes:
  - mode: "soleur/prd_terraform AWS_ACCESS_KEY_ID or AWS_SECRET_ACCESS_KEY missing, revoked, or Doppler CLI unauthenticated"
    detection: "preflightCore catches Unmeasured from dopplerGet/liveHead, sets state.status='unmeasured' and exits 2"
    alert_route: "blocking pre-mint gate halts attended deploy before any token is minted"
  - mode: "preflight regresses to reading soleur-infra-privileged/prd or deploy regresses to read-only AWS_*"
    detection: "CI fails account-census.test.js tuple census and admin-cli.test.js credential-routing tests"
    alert_route: "required CI check blocks PR merge"

logs:
  where: "single-line JSON on stdout (no secrets ever logged; only check statuses, account id, kex, etag/liveEtag, and non-secret reason strings)"
  retention: "session output and follow-through issue comment when posted by operator/agent"

discoverability_test:
  command: "bun --no-env-file apps/keyward/bin/keyward-admin.ts preflight"
  expected_output: "preflight"
  credentials_required: "Doppler soleur/prd_terraform — live keyward-admin preflight requires caller Doppler auth to read soleur/prd_terraform AWS_ACCESS_KEY_ID/AWS_SECRET_ACCESS_KEY and stat soleur-terraform-state/keyward/terraform.tfstate"
```

## Encryption Posture

No new persistent data store or new network connection is introduced. `keyward-admin preflight` continues reading the existing `soleur-terraform-state` R2 bucket (`r2.terraform_state_backend` in `scripts/encryption-posture-ledger.json`) over HTTPS via Bun's `S3Client`, narrowing only the S3 credential from Tier-B read/write (`TF_STATE_AWS_*`) to Tier-A read-only (`AWS_*`).

```yaml
at_rest:
  - store: "r2.terraform_state_backend (soleur-terraform-state)"
    mechanism: "provider-managed:Cloudflare-R2-SOC2-Type-II"
    symmetric_key_bits: 256
    pqc_status: "symmetric-256-grover-safe"
    evidence: "scripts/encryption-posture-ledger.json:r2.terraform_state_backend (Cloudflare R2 AES-256-GCM; AICPA SOC 2 Type II attestation https://www.cloudflare.com/trust-hub/compliance-resources/soc-2/, retrieved_on 2026-09-23)"
    defends_against: "physical-media compromise of the shared Terraform state bucket on Cloudflare R2"
    does_not_defend: "a holder of Tier-A AWS_* reading state contents in soleur-terraform-state (ADR-241 D9 R2), a holder of Tier-B TF_STATE_AWS_* or CF_API_TOKEN_R2_SOLEUR overwriting state (defended by Guard 6 local ETag pin state.etag), or Cloudflare itself"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:provider-managed at-rest; SOC 2 Type II report is NDA-gated"
in_transit:
  - connection: "operator/agent workstation (keyward-admin preflight) -> Cloudflare R2 S3 API (66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com)"
    enforced_at: "apps/keyward/bin/keyward-admin.ts:STATE_ENDPOINT and r2StateStore (HTTPS literal endpoint + refuseInterceptionEnv blocking proxy/extra-CA/NODE_TLS_REJECT_UNAUTHORIZED)"
    tls: "TLS 1.3 (Bun fetch/S3Client HTTPS with system/bundled CA verification; Cloudflare R2 edge negotiates TLS 1.3 with classical TLS 1.2 fallback)"
    min_tls_version: "1.2"
    cert_verification: "on"
    pqc_kex: "classical-exception"
    pqc_evidence: "Bun S3Client connects over HTTPS to STATE_ENDPOINT; server edge accepts TLS 1.2+ and R2 S3 API metadata calls (HeadObject/ListObjectsV2) carry no LUKS passphrase or KEK (KEK never enters Terraform state per Guard 3)"
    pqc_exception:
      justification: "R2 S3 metadata calls (HeadObject/ListObjectsV2) carry only the public ETag/key list and SigV4 headers, never a KEK or passphrase, and Cloudflare R2 S3 endpoint does not enforce TLS 1.3 minimum"
      tracking_issue: "#13762"
      reevaluate_when: "Cloudflare R2 S3 endpoint enforces TLS 1.3 + X25519MLKEM768 minimum or Bun S3Client exposes explicit curve pinning"
      expires_on: "2027-03-21"
    does_not_defend: "a transparent intercepting proxy trusted by the OS root store, or a compromised local process/bunfig preload"
    disclosed_as: "not-publicly-claimed"
```

## Guard Contract

### Guard 1 — Static Doppler `(project, config, name)` Tuple Census

**Property.** Every literal-argument Doppler secret read across all keyward surfaces (`apps/keyward/bin/*.{ts,js,sh}`, `apps/keyward/worker/src/*.js`, `apps/keyward/infra/*.tf`, and `cron-keyward-deploy-watch.ts`) matches an exact reviewed `(project, config, name)` allowlist in both comment-stripped code and raw source.

**Assembly.** `apps/keyward/worker/test/account-census.test.js` walks the closed `SURFACES` array derived dynamically from `readdirSync` over `apps/keyward/bin`, `apps/keyward/worker/src`, `apps/keyward/infra`, plus `WATCHER`. `dopplerTuples(src)` extracts every `(project, config, name)` three-string-literal call to `dopplerGet`/`get` (single, double, or backtick quotes, arbitrary whitespace) and compares the comment-stripped sorted list for exact equality against `ALLOWED_DOPPLER_TUPLES[f]`, while also verifying the raw-file pass has zero extra tuples (closing any comment-stripper desync), alongside the existing `dopplerNames` pass.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Change `preflightStateCreds` to read `AWS_ACCESS_KEY_ID` from `"soleur-infra-privileged", "prd"` instead of `"soleur", "prd_terraform"` | RED |
| 2 | Empty `SURFACES` or drop `apps/keyward/bin/keyward-admin.ts` from `SURFACES` (anti-vacuity dispatch check) | RED |
| 3 | Add a second Doppler read after a compliant first read in `keyward-admin.ts` (e.g., `get("soleur", "prd", "KEYWARD_CF_ACCOUNT_ID")`), or hide it behind a regex-literal comment-stripper desync | RED |

### Guard 2 — Per-Command Behavioral Credential-Tier Routing (`preflightCore` vs `deployCore`)

**Property.** `preflightCore` reads R2 state credentials exclusively from Tier-A `soleur/prd_terraform` (`AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY`), passes them to `store`, and never touches `soleur-infra-privileged/prd`; `deployCore` reads R2 state credentials exclusively from Tier-B `soleur-infra-privileged/prd` (`TF_STATE_AWS_ACCESS_KEY_ID` / `TF_STATE_AWS_SECRET_ACCESS_KEY`) and passes them to both `store` and `terraform`.

**Assembly.** `apps/keyward/worker/test/admin-cli.test.js` instruments `deployWorld`'s `dopplerGet` to record every `(project, config, name)` invocation and return `SYNTHETIC-${project}/${config}/${name}`, and instruments `deployWorld`'s `store(accessKeyId, secretAccessKey)` to record the exact pair received. Both `preflightCore` and `deployCore` are driven end-to-end through this harness so swapping helpers or changing project/config arguments fails immediately.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Call `stateCreds(d.dopplerGet)` inside `preflightCore` instead of `preflightStateCreds(d.dopplerGet)` | RED |
| 2 | Call `preflightStateCreds(d.dopplerGet)` inside `deployCore` instead of `stateCreds(d.dopplerGet)` | RED |
| 3 | Make `preflightCore` read `TF_STATE_AWS_ACCESS_KEY_ID` as a fallback after a denied `soleur/prd_terraform` read (or read from `soleur-infra-privileged/prd` when `denyPrivileged: true`) | RED |

## Domain Review

- **Engineering (CTO):** Spawned dedicated CTO agent (`soleur-cto`) for `T1`–`T3`. All three technical forks ruled (`Option A` on each, zero dissent).
- **Operations:** Zero new vendors, zero new expenses, zero new standing credentials, zero operator holds or production applies. Rotation of the existing Tier-A `soleur/prd_terraform` `AWS_*` pair automatically covers `preflight` with no separate rotation runbook.
- **Legal:** No new processor, bucket, storage location, or public claim (`disclosed_as: "not-publicly-claimed"`). No legal document edits required.
- **Product:** Tier `NONE` — internal operator/agent CLI (`apps/keyward/bin/keyward-admin.ts`), zero UI files or end-user screens touched.
- **Marketing / Sales / Finance / Support:** Not applicable (internal security/CLI credential-boundary narrowing).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "[issue #13822] A bucket-scoped **read-only** R2 token for the keyward/ state object exists, managed by Terraform. It lives in a non-privileged Doppler config." | Research Reconciliation + CTO Ruling `T1` / `T1a` (`preflightStateCreds` reuses existing Tier-A bucket-scoped Object Read token in `soleur/prd_terraform`) | descoped — justification: `soleur-terraform-state` lives in the main Soleur account (moved at `#13199 P4`), not the keyward account; Cloudflare R2 has no prefix-scoped tokens and unpinned `stateGuard` lists `env:/`; `ADR-130` & `ADR-241 D3` forbid Terraform-minted R2 tokens; the exact bucket-scoped Object Read token already exists in non-privileged `soleur/prd_terraform` (`AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY`, prefix `83d6221c`) |
| 2 | "[issue #13822] preflight's state step reads that token instead of TF_STATE_AWS_* from soleur-infra-privileged/prd." | `apps/keyward/bin/keyward-admin.ts` (`preflightStateCreds`, `preflightCore`), `admin-cli.test.js`, `account-census.test.js` | mapped |
| 3 | "[issue #13822] The README, HELP and the ADR-341 residual are updated." | `apps/keyward/bin/keyward-admin.ts` (`HELP`), `apps/keyward/README.md`, `ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/keyward/bin/keyward-admin.ts` (`preflightStateCreds`, `preflightCore`, `HELP`) | asks 2–3 ("preflight's state step reads that token instead of TF_STATE_AWS_* from soleur-infra-privileged/prd"; "The README, HELP and the ADR-341 residual are updated") | asked |
| `apps/keyward/README.md` | ask 3 ("The README, HELP and the ADR-341 residual are updated") | asked |
| `knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md` | ask 3 ("The README, HELP and the ADR-341 residual are updated") | asked |
| `apps/keyward/worker/test/account-census.test.js` (update `ALLOWED_DOPPLER` + add `(project, config, name)` tuple census) | — | inferred — justification: existing Guard 1 census fails CI unless `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY` are allowlisted, and CTO Ruling `T2` requires static tuple enforcement so no keyward surface can drift across Doppler projects/configs |
| `apps/keyward/worker/test/admin-cli.test.js` (credential-routing tests + updated `HELP`/README assertions) | — | inferred — justification: existing `HELP` test pins old write-capable text and would fail; CTO Ruling `T2` requires behavioral routing assertions proving `preflightCore` never touches `soleur-infra-privileged` while `deployCore` keeps `TF_STATE_AWS_*` |

### Split Assessment

- Subsystems touched: 2 — `apps/keyward`, `knowledge-base`
- Planned files: 5 | Estimated changed lines: ~170
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] `apps/keyward/bin/keyward-admin.ts` defines `preflightStateCreds(get)` reading `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` from `("soleur", "prd_terraform", ...)` and `preflightCore` uses `preflightStateCreds(d.dopplerGet)` exclusively (never `stateCreds` or `soleur-infra-privileged/prd`).
- [ ] `deployCore` continues using `stateCreds(d.dopplerGet)` (`TF_STATE_AWS_ACCESS_KEY_ID` / `TF_STATE_AWS_SECRET_ACCESS_KEY` from `soleur-infra-privileged/prd`) for `stateGuard`, `recheckState`, `applyWithRepin`, and `terraform` `env` (never `AWS_*` from `soleur/prd_terraform`).
- [ ] `apps/keyward/worker/test/account-census.test.js` pins exact `ALLOWED_DOPPLER[ADMIN]` names AND exact `ALLOWED_DOPPLER_TUPLES[ADMIN]` `(project, config, name)` triples across both comment-stripped and raw passes, with negative harness tests.
- [ ] `apps/keyward/worker/test/admin-cli.test.js` proves (a) `preflightCore` calls `dopplerGet` only on `soleur/prd_terraform` (`KEYWARD_CF_ACCOUNT_ID`, `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`) and passes the Tier-A pair to `store`, (b) `preflightCore` still passes when any `soleur-infra-privileged` call throws `Unmeasured`, (c) `preflightCore` reports `state.status: "unmeasured"` (exit 2) when `soleur/prd_terraform` `AWS_*` is unreadable, and (d) `deployCore` passes Tier-B `TF_STATE_AWS_*` to both `store` and `terraform` `env`.
- [ ] `HELP`, `apps/keyward/README.md`, and `ADR-341` (frontmatter `amended_by`, E2 superseded note, and `## Amendment 2026-12-21`) accurately reflect the read-only `soleur/prd_terraform` credential source and its remaining honest residuals, verified by test assertions.
- [ ] All keyward test suites (`bun test apps/keyward/worker/` and `bash apps/keyward/infra/main.test.sh --guard3-only`) pass with 0 failures; `apps/keyward/infra/` has zero unintended diffs.
- [ ] CTO `T1` read-only verification completed during implementation/QA before closing `#13822`: (1) confirm `#13199` P4 receipt/mint-(c) scope for `soleur/prd_terraform` `AWS_*` (Object Read on `soleur-terraform-state` only; documented in `#13199#issuecomment-7732587629`, `#13199#issuecomment-7732634547`, `#13199#issuecomment-7735619195`), and (2) verify `bun --no-env-file apps/keyward/bin/keyward-admin.ts preflight` against live R2 if caller Doppler auth is present (or document clean skip/post-merge check without reading or printing any secret values).

## Test Scenarios

- **Unit (`admin-cli.test.js`):** Given a clean checkout, valid pin, and `dopplerGet` configured to throw `Unmeasured` on any `soleur-infra-privileged` read, when `preflightCore` runs, then it exits `0`, reports `state.status: "pass"`, calls `dopplerGet` exclusively with `("soleur", "prd_terraform", "KEYWARD_CF_ACCOUNT_ID")`, `("soleur", "prd_terraform", "AWS_ACCESS_KEY_ID")`, and `("soleur", "prd_terraform", "AWS_SECRET_ACCESS_KEY")`, and passes those exact Tier-A values to `store`.
- **Unit (`admin-cli.test.js`):** Given `dopplerGet` succeeds for `KEYWARD_CF_ACCOUNT_ID` but throws `Unmeasured` for `AWS_ACCESS_KEY_ID` (or `AWS_SECRET_ACCESS_KEY`) in `soleur/prd_terraform`, when `preflightCore` runs, then `report.state.status` is `"unmeasured"`, `report.preflight` is `"unmeasured"`, exit code is `2`, and `soleur-infra-privileged` is never queried as a fallback.
- **Unit (`admin-cli.test.js`):** Given a valid attended deploy setup, when `deployCore` runs, then `dopplerGet` reads `TF_STATE_AWS_ACCESS_KEY_ID`, `TF_STATE_AWS_SECRET_ACCESS_KEY`, and `DOPPLER_TOKEN_TF` from `soleur-infra-privileged/prd` (plus `KEYWARD_CF_ACCOUNT_ID` from `soleur/prd_terraform`), never reads `AWS_ACCESS_KEY_ID` or `AWS_SECRET_ACCESS_KEY`, and passes the Tier-B `TF_STATE_AWS_*` values to both `store` and every `terraform` subprocess env.
- **Unit (`account-census.test.js`):** Given a fixture reading `AWS_ACCESS_KEY_ID` from `soleur-infra-privileged/prd` or `KEYWARD_CF_ACCOUNT_ID` from `soleur/prd`, when `dopplerTuples` runs (including behind a regex-literal stripper desync), then the census reports the unauthorized tuple and fails.
- **Unit (`admin-cli.test.js`):** Given `HELP` and `apps/keyward/README.md`, when doc-anchor tests run, then `preflight` is described as reading the bucket-scoped read-only R2 state keys from `soleur/prd_terraform`, never write-capable keys from `soleur-infra-privileged/prd`, and `HELP`'s `Agent-safe` first sentence retains its exact structure (`as the caller)$`) excluding `status`, `rotate-admin-keys`, and `reset-label`.
- **Integration (local verification commands):**
  - `bun test apps/keyward/worker/` — expects 0 failures across all keyward unit, parity, static, and census suites.
  - `bash apps/keyward/infra/main.test.sh --guard3-only` — expects Guard 3 green with zero diffs under `apps/keyward/infra/`.

## Verification & Rollout

- **Zero infrastructure changes or bootstrap steps:** Because `soleur/prd_terraform` `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` is already provisioned and live on the Soleur account (`#13199 P4`, prefix `83d6221c`), this change takes effect immediately on merge with zero production infrastructure mutations.
- **Zero rollout holds:** No `Operator-reserved:` or `Operator-authorizes:` holds are needed (`wg-block-pr-ready-on-undeferred-operator-steps` is satisfied cleanly with zero post-merge steps).

## References

- Issue: `#13822` (follow-up from `#13809` / `#13799`, epic `#13780`)
- Governing ADRs: `ADR-341` (`knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md`), `ADR-241` (`knowledge-base/engineering/architecture/decisions/ADR-241-terraform-credentials-are-tiered-main-only-environment-secrets.md`), `ADR-130`, `ADR-329`
- `#13199 P4` receipt: PR `#14137` (`b6a9003d69b71305e00a7e22173cfc2f151a77a9`), `#13199#issuecomment-7732587629`, `#13199#issuecomment-7732634547`, `#13199#issuecomment-7735619195`
- Runbooks: `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`, `knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md`
- Decision challenges: `knowledge-base/project/specs/feat-one-shot-13822-keyward-preflight-ro-r2/decision-challenges.md`
