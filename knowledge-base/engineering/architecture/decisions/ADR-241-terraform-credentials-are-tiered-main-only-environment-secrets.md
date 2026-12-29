---
title: "ADR-241: Terraform credentials are tiered; Tier B is delivered only through main-only environment secrets"
status: adopting
date: 2026-09-22
issue: 8209
supersedes: []
amends:
  - ADR-220
  - ADR-169
tags: [credentials, terraform, doppler, github-environments, r2, secrets, security]
---

# ADR-241: Terraform credentials are tiered; Tier B is delivered only through main-only environment secrets

## Status

`adopting` in frontmatter (moved from `proposed` on 2026-12-17, #8609), because the frontmatter holds
one value and the decisions below do not share one. Each decision's own status is in the **Statuses**
table. This follows ADR-220's convention: `architecture list` shows the frontmatter's single status,
which is the least-advanced one — now `adopting` (D1, D3, D5–D8) after D2 and D10 flipped to
`accepted`.

- **D1, D3 and D5–D8 are `adopting`; D4 is `accepted` (2026-10-12, see the Amendment log).** The adopting decisions are implemented by the PR that carries this ADR
  (references #8209; it does not close it). The others flip to `accepted` when the runbook's post-operator
  verification passes — AC12 through AC16 of the plan.
- **D2 is `accepted` (2026-12-17, #8609; see the Amendment log).** Previously held at `proposed` until
  residual R1 closed (the CPO sign-off condition), because an actor holding a `prd` repo-secret token
  could reach the runtime App key (`administration:write`) and rewrite the deployment-branch policy D2
  rests on. With G1 (#9294), G1b (#10582), G2 (#9295), and G3/G4 (#8609 R6–R9) closed and verified
  live, that enforcement-bypass path is closed.
- **D9's residuals are standing constraints.** They are not accepted as closed; each is discharged
  by the issue named with it (R1 is now closed by #8609; R6 #8610, R8 #9277, and non-R1 follow-ups
  #14265 and #14247 remain open, alongside #8209 R5's prior-exposure assessment).
- **D10 is `accepted` (2026-12-17, #8609; see the Amendment log).** Added 2026-09-30 (#8609, `adopting`);
  flips with D2 in PR-B closing #8609 now that residual R1's gates G1–G4 all hold.
- **D11 is `accepted`** (added 2026-10-01, #9321; `adopting` 2026-10-03; `accepted` 2026-10-04, #9462;
  see the Amendment log). The first change added the container, the bootstrap script and census Guard 7
  and switched nothing; the second change (the composite action and both release workflows) is the
  switch. A `main`-dispatched build run after that merge (run 37222544138) was green through the narrow credential,
  which that run's `app-token` notice showed by its `source=soleur-infra-app/prd` field; the `mint` job's caller is
  covered by the static suites until the next real auto-mint.

The ordinal was chosen after enumerating every `origin/*` ref: `feat-8322-affected-test-gate`
already claims ADR-238. Re-run that probe immediately before merge — a parallel #8211 session may
claim 239.

## Context

`jikig-ai/soleur` is a public repository. Any workflow on any branch of it can name the
`DOPPLER_TOKEN` repo secret, and that token reads Doppler `soleur/prd_terraform`. Measurement
(#8209, recorded in the plan's Research Reconciliation table) found that `prd_terraform` is a
**branch config of `prd`**, not an isolated config, and that it holds four credentials whose reach
goes far past Terraform:

1. `DOPPLER_TOKEN_TF` — a workplace **personal** token that reads every Doppler project, including
   the isolated `soleur-git-data-root` (from #13788's merge, delivered only to opted-in jobs, #13626;
   see the 2026-12-08 amendment).
2. `CF_API_TOKEN_R2` — account-wide R2.
3. `HCLOUD_TOKEN` — read/write Hetzner, which is root on any host through rescue, rebuild or a
   volume re-attach.
4. `GITHUB_APP_PRIVATE_KEY` — a distinct private key of the soleur-ai App, which has three
   installations, two of them outside `jikig-ai`.

Two further paths reach the git-data root key, which is root on the host that stores every connected
user's repositories: the repo secret `DOPPLER_TOKEN_GIT_DATA_ROOT`, and the state object
`web-platform/git-data-root-key/terraform.tfstate`, which the `prd_terraform` R2 backend keys read.
A separate measurement showed those backend keys are **read/write** on `soleur-terraform-state`, so a
branch actor could also tamper with state a later `main` run acts on.

ADR-220's amendment already named this: its D2 entry records that "the custody goal is nominal
today", that the separate root "does not protect against a repo-secret holder", and that closing
that gap is #8209 and "needs its own ADR". This is that ADR.

Two constraints shape what the fix can be:

- **Doppler service-account identities and OIDC need the Team or Enterprise plan**, and the
  workplace is on the Developer plan. ADR-220's amendment already rejected OIDC for this reason and
  took the repo-secret fallback.
- **The Terraform GitHub identity cannot write environment secrets.** The soleur-ai App holds
  `administration:write` and `secrets:write` but no `environments` permission, which is consistent
  with the measured 403 on `environments/<env>/secrets/public-key`.

A reviewer-gated environment is not a substitute. ADR-220's own finding stands: an environment gate
is a single-human acknowledgement on branch bytes, not a secret boundary. What *is* a boundary is
the deployment-branch policy, because GitHub evaluates it before the job starts and before any
environment secret is materialized.

## Decision

### D1 — Two tiers

Credentials are split by what their disclosure costs, not by what they are named.

- **Tier A is branch-reachable.** It is repo secrets plus every Doppler config a repo-secret token
  reads. It holds only credentials whose disclosure is bounded: read-only, placeholder, or
  bucket-scoped to the non-privileged state bucket.
- **Tier B is main-only.** It holds every credential that writes infrastructure, reads another
  tier's secrets, or reaches third-party installations.

Tiering is by measured config and access, never by a secret's name (learning
`2026-05-15-token-namespace-divergence-across-secret-stores.md`).

> **Amended 2026-09-30 (#8609), D1 census:** `WEBHOOK_DEPLOY_SECRET` and the CF Access client ID
> and secret in `soleur/prd_terraform` are **Tier B**, not Tier A. Together they authenticate
> `/hooks/infra-config`, which can rewrite `ci-deploy.sh` on the production host and read the host's
> credential file, so they write infrastructure. Their eviction to Tier B and their rotation is
> [#9294](https://github.com/jikig-ai/soleur/issues/9294) (gate G1 of residual R1). This is a tier
> classification change, recorded here rather than as a new ADR. See the Amendment log.

### D2 — The boundary is a main-only environment secret

**A Tier-B credential is delivered only as a GitHub environment secret, on an environment whose
deployment-branch policy admits `main` only.** This holds whether or not the environment also has
required reviewers: the reviewers are a human gate, the branch policy is the secret boundary.

A new environment, **`infra-privileged`**, carries the `main` policy and has **no reviewers**. It
serves the unattended Tier-B jobs — apply-on-merge and the scheduled drift check — which a reviewer
gate would deadlock. *(Note, 2026-09-28, #6604 step 7: it also serves one dispatched state-forget,
`workspaces-plaintext-forget.yml`, a `terraform state rm` that only forgets addresses whose object is
measured gone; the census now classifies `terraform state rm|mv|push` as a state write.)* *(Note, 2026-10-01, #6604 PR B (#9348): `workspaces-plaintext-forget.yml` stays on `main` until #6604 PR B merges and is deleted by that PR, after its run from `main`, run 37803274724; from that merge it is cited by name at `59abf6a76c` and this environment no longer serves it.)* *(Note,
2026-09-30, #9262: it also serves the two inngest-release App-token consumers, the auto-mint
`mint-inngest-bootstrap-tag.yml::mint` and the pin bump
`build-inngest-bootstrap-image.yml::bump-cloud-init-pin`. Both mint the `soleur-infra` App token
through `.github/actions/mint-infra-app-token` and are unattended. The build's `push: tags` trigger
was removed in the same change, because this environment's `main` policy refuses a tag-ref run.)* *(Note, 2026-10-04, #9377: it also serves one dispatched, read-only diagnostic, `web-host-escrow-diagnose.yml`, which lists Doppler secret names and changes nothing; the residual it shares with them is stated in full in the 2026-10-04 entry of the Amendment log.)* Jobs that already declare a reviewer-gated environment keep it; that
environment then carries the same Tier-B secret and **must** have a `main` policy of its own. The
four Tier-B environments are `infra-privileged`, `web-platform-infra-apply`, `inngest-cutover` and
`workspaces-luks-cutover`. *(Note, 2026-11-04, #8780: a fifth `github_repository_environment`,
`release-publish`, has since joined the web-platform root — an ADMISSION gate, not a Tier-B store.
It carries no environment secret by construction, so "four Tier-B environments" stays the count of
secret carriers; `inngest-config-signing` also gained a `main` policy in the same change, reviewers
retained. See the 2026-11-04 Amendment log entry.)* The last of these had **no** deployment-branch
policy when measured, so a
branch run with reviewer approval passed; this ADR gives it one.

Both halves of the policy are required and both are load-bearing: `deployment_branch_policy {
protected_branches = false, custom_branch_policies = true }` says "this environment uses a named
list", and the named list itself is a separate
`github_repository_environment_deployment_policy` resource. Omitting the block leaves the
environment open to every branch; omitting the policy resource leaves the list empty, which GitHub
reads as "no branch may deploy". An environment a job references but that does not yet exist is
**auto-created by GitHub with no protection at all**, which is why the runbook's O0 step reads the
live policy back on all four environments before any secret is seeded.

**A stated consequence, not a side effect: `git_data_host_replace` gains an environment, and
therefore a non-`main` dispatch of that incident-recovery path is refused.** That job shipped with
no `environment:` key deliberately, so that a `workflow_dispatch` ran the *selected ref* and the
branch it polices supplied its own gate. As a Tier-B job it can read no environment secret without
one, so it gets `infra-privileged` — and with it the `main` policy. This is the right trade (the
job's own header already concedes that the no-environment shape "does NOT hold against a deliberate
actor with repository write access"), but it changes the behaviour of a path that recovers the
product, so it is recorded here as a decision. It is also why the runbook rehearses both
host-replace paths from `main`, in plan-only mode, **before** the eviction step removes the legacy
fallback that is currently masking any breakage. See U5 below.

### D3 — Carrier: a Doppler project, not a branch config

A new Doppler **project**, `soleur-infra-privileged` (environment and config `prd`), holds the
Tier-B values:

- `DOPPLER_TOKEN_TF`;
- `HCLOUD_TOKEN` (read/write);
- `CF_API_TOKEN_R2`;
- `GITHUB_INFRA_APP_ID`, `GITHUB_INFRA_APP_INSTALLATION_ID`, `GITHUB_INFRA_APP_PRIVATE_KEY`;
- `GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID` and `GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY`;
- `TF_STATE_AWS_ACCESS_KEY_ID` and `TF_STATE_AWS_SECRET_ACCESS_KEY` — the read/write key for
  `soleur-terraform-state` (D9, R7).

`GITHUB_INFRA_APP_ID` and `GITHUB_INFRA_APP_PRIVATE_KEY` also have a second copy in the project
`soleur-infra-app` (D11), and a rotation of the App key updates both.

A **project**, not a `prd_*` branch config, because a branch config resolves its root's secrets
(learning `security-issues/2026-07-07-doppler-branch-config-does-not-isolate-secrets.md`) — that is
exactly how the four credentials became branch-reachable. Its read service token is the environment
secret `DOPPLER_TOKEN_INFRA_PRIVILEGED`.

**Terraform creates the containers; it never mints the token or the values.** The project and the
environment are declared in `apps/web-platform/infra/infra-privileged-environment.tf`, which
deliberately declares **no** `doppler_secret` and **no** `doppler_service_token`. Anything the
web-platform root mints lands in a state object the Tier-A backend keys read, so a secret minted
there would be readable by exactly the tier this decision exists to evict it from. A container's
existence is not a secret; its contents are. The file's header comment states this so a later edit
cannot re-add one by accident, and a census row greps for it.

Bucket names are likewise not secret and stay in code (ADR-130 governs the token: no credential we
hold can mint a bucket-scoped R2 token programmatically, so that one is operator-minted).

### D4 — Tier-A substitutes

Eviction without substitutes would break the PR plan, so every Tier-A consumer gets a bounded
replacement first.

- **State keys.** `prd_terraform` `AWS_*` becomes a **read-only**, bucket-scoped key for
  `soleur-terraform-state`. The read/write key moves to Tier B as `TF_STATE_AWS_*`. PR plans only
  read state, so a branch can no longer forge state that a later `main` run acts on.
  > **Amended 2026-12-28 (#14331):** the `infra-validation.yml` PR plan no longer reads state. See the 2026-12-28 entry.
- **Hetzner.** Tier A gains `HCLOUD_TOKEN_READONLY`, a Hetzner Read-permission token. A **different
  name**, deliberately, so it can never shadow the Tier-B value.
- **Removals.** Tier A loses `DOPPLER_TOKEN_TF`, `HCLOUD_TOKEN` and `CF_API_TOKEN_R2` outright.
- **The App key.** `GITHUB_APP_PRIVATE_KEY` is inherited from `prd`, so it cannot be deleted from
  `prd_terraform`. It gets a **sentinel override**, `EVICTED_SEE_ADR_241`, which shadows the
  inherited runtime key for the Tier-A token. A sentinel rather than an empty value, because Doppler
  may treat an empty branch-config value as "inherit"; a non-empty non-PEM value can be mistaken for
  neither inheritance nor a usable key. Both legacy App-token fallbacks refuse it with
  `verdict=legacy_app_key_evicted`. `EVICTED_SEE_ADR_241` is the literal byte string as it already
  appears in `apps/web-platform/infra/variables.tf`, in `main.tf`'s auth-mode comment and in the
  runbook's eviction step; its ordinal is one below this ADR's and that is **not** to be "corrected"
  in place, because the post-eviction check (AC12) compares a sha256 of that exact string. If the
  ordinal is ever realigned, the code, the runbook and the check change together in one PR.
- **The PR plan.** `infra-validation.yml`'s plan job runs `terraform plan -refresh=false` with
  well-formed placeholders for the Doppler and R2 providers and the GitHub provider in token mode,
  carrying `--preserve-env` for those variables so the placeholders win in the before state too and
  the PR's own CI exercises the Tier-A path. This was measured: a `-refresh=false` plan of the
  web-platform root succeeds with placeholders and a `GITHUB_TOKEN`-shaped token, and differs from a
  full-refresh plan by exactly one drifted address, which is the drift job's concern.
  > **Amended 2026-12-28 (#14331):** superseded for this job. It now plans the PR base and the PR head against an empty local
  > backend, and the GitHub provider gets an inert literal instead of `GITHUB_TOKEN`. See the 2026-12-28 entry.

### D5 — GitHub identity

- **Three auth modes, selected by which variables are non-empty.** The selector is the
  configuration, because Terraform cannot tell a plan from an apply and so cannot be given a `tier`
  variable it could precondition on. The `dynamic "app_auth"` block's `for_each` is the exact
  complement of the `token` condition, so exactly one of `token`/`app_auth` always resolves. That
  construction is load-bearing: HCL cannot precondition a provider, and `integrations/github` v6
  silently falls back to an ambient `GITHUB_TOKEN` or `gh auth token` when neither resolves, which
  would authenticate as whoever the runner happens to be rather than failing.
  - **infra** — `github_infra_app_private_key` set: the dedicated Tier-B App.
  - **token** — `github_plan_actions_credential` set and no infra key: the PR plan job's own
    `GITHUB_TOKEN`.
  - **legacy** — neither set: the soleur-ai key from `prd_terraform`. This is the before state only.
- **A dedicated App, `soleur-infra`,** installed on `jikig-ai` alone, on the selected repositories
  Terraform manages, with permissions derived from the resource types Terraform manages —
  `environments:write` included, which is what eventually lets R6 (#8610) close.

  > **Amended 2026-09-30 (#9262):** `soleur-infra` also serves the two inngest-release App-token
  > consumers above (D2's note), and its committed manifest
  > (`apps/web-platform/infra/github-infra-app-manifest.json`) carries `pull_requests: write` and
  > `actions: write` for them: the pin bump opens and auto-merges a PR, and the auto-mint dispatches
  > the build. Its permissions are therefore **no longer purely derived from the resource types
  > Terraform manages**. The widening applies to **every unscoped token minted from this App**, not
  > only to the two new consumers: that includes the Terraform provider's `app_auth` tokens in every
  > Tier-B root (`apps/web-platform/infra/main.tf`, `infra/github`), which now carry `actions:write`
  > and `pull_requests:write` too. The two new consumers each request a scoped token
  > (`{"contents":"write","pull_requests":"write"}` or `{"actions":"write"}` on `soleur`), and the
  > composite's exact-grant check bounds only them. `actions:write` (dispatch and re-run workflows)
  > and `pull_requests:write` (open, review and merge PRs) are new capabilities, not implied by the
  > `administration:write` or `contents:write` the App already holds. The blast radius is
  > comparable, because `administration:write` already allows ruleset and repository
  > administration. No API changes a live App's permissions, so the widening is #8209 runbook step
  > O4c.
- **Board sync does not use it.** `board-status-sync.yml` runs on `pull_request`/`issues`, stays
  Tier A, and mints from its own least-privilege App, `soleur-board`
  (`organization_projects:write` plus the read scopes its GraphQL queries need), whose key lives in
  `prd_terraform`. A leak there reaches the org project board and nothing else. Giving an
  admin-capable App to a fork-triggerable job was the single largest new attack surface in the first
  draft, and both the CTO and the advisor reviews rejected it.
- **The soleur-ai key that Terraform used is deleted in the App settings after the switch.** There
  is no API for that delete, and the App's two keys are distinguishable only by fingerprint. See U2.

### D6 — Integrity: the loader's values win by construction

`doppler run` **overrides** existing environment variables by default. A Tier-B job that loads Tier-B
values and then runs `doppler run -c prd_terraform` would therefore have its values replaced by
whatever `prd_terraform` holds — and `DOPPLER_TOKEN_WRITE`, a Tier-A repo secret, was measured
read/write on `prd_terraform`. A branch actor could plant `HCLOUD_TOKEN=<their own account>` there
and a Tier-B run would act on it.

- **Every `doppler run` in a Tier-B job carries `--preserve-env`.** The flag makes precedence a
  property of the code rather than of an external config's contents. It was measured: bare
  `--preserve-env` and the explicit-list form both keep the environment value; the source name does
  not, and there is no environment-variable form of the flag. Under `--name-transformer tf-var`
  every Doppler key becomes `TF_VAR_*`, and the only `TF_VAR_*` in a Tier-B job's environment are the
  loader's, so "all" is exactly "the loader's". This makes the before and after states identical: the
  eviction becomes hygiene rather than a correctness condition, and a later same-named secret
  appearing in `prd` cannot shadow Tier B either.
- **`DOPPLER_TOKEN_WRITE` moves to Tier B,** which removes the only measured Tier-A write path into
  `prd_terraform`.
- **The loader checks its auth mode in shell before any plan.** When `source=tier_b` it requires
  `TF_VAR_github_infra_app_private_key` to be non-empty and refuses otherwise. This is in shell
  because HCL cannot precondition a provider, and because a composite action cannot unset a variable
  for later steps.

A sha-compare guard against `prd_terraform` was considered and cut: it made correctness depend on an
external config's contents, and it hard-failed apply-on-merge whenever an unrelated same-named secret
appeared in `prd`, which `prd_terraform` inherits.

### D7 — The privileged state bucket and the partial backend

The git-data root key is the highest-value credential in this system, and the two paths to it are a
repo secret and a state object. Both move.

- **The read token keeps its name.** `DOPPLER_TOKEN_GIT_DATA_ROOT` becomes an environment secret on
  `web-platform-infra-apply` under the **same name**, so the #8211-owned `git-data-cutover.yml` needs
  no edit: its `cutover` job already declares that environment, and an environment secret overrides
  a repo secret of the same name. The Terraform-minted token and the repo secret are **forgotten** by
  Terraform (`removed` blocks with `lifecycle { destroy = false }`), then revoked and deleted out of
  band. Forget-not-destroy is what makes the merge safe: the live token and secret keep working until
  they are replaced.
- **A second state bucket.** `web-platform/git-data-root-key/terraform.tfstate` moves to a new R2
  bucket, `soleur-terraform-state-privileged`, declared as
  `cloudflare_r2_bucket.terraform_state_privileged`. The Tier-A backend keys are **bucket-scoped**
  (measured: `ListBuckets` returns `AccessDenied`, `ListObjectsV2` returns the seven objects), so a
  bucket they are not scoped to is genuinely out of reach rather than merely un-referenced. The
  bucket-scoped token for it is Tier-B only and operator-minted (ADR-130). This supersedes ADR-220's
  D2.1 reversal, which put the root-key state in the shared bucket precisely because no credential
  could mint a bucket-scoped token — the token is still operator-minted; what changed is that the
  bucket is now worth having anyway, because the Tier-A keys are scoped rather than account-wide.
- **A partial backend, so both states work.** `git-data-root-key/main.tf` drops its literal `bucket`,
  so `terraform init` takes `-backend-config=bucket=$BUCKET`. `$BUCKET` is the privileged bucket when
  the loader exported the `GIT_DATA_ROOT_STATE_*` key pair and the legacy bucket otherwise; the pair
  is all-or-none and a half-set pair is refused (`verdict=git_data_root_state_half_set`). Once the
  repo variable `GIT_DATA_ROOT_STATE_MIGRATED=1` is set, the legacy bucket is **refused**
  (`verdict=git_data_root_state_legacy_after_migration`), so the fallback cannot silently outlive the
  migration. The PR plan job never initializes this nested root — `detect-changes` collapses it into
  its parent (ADR-220 D2.2) — so no PR-plan backend config is needed.
- **Fail-closed after the old object is gone.** If the legacy fallback were ever taken after the old
  object is deleted, `init` would yield an empty state and a create would be planned. The existing
  `git_data_root_key_remint_refused` gate, which keys on the committed fingerprint file, refuses that
  plan. A re-mint is structurally unreachable, not merely unlikely.

### D8 — The census is the enforcement mechanism

A decision that lives only in prose is not a boundary. **One CI suite,
`tests/scripts/test-infra-privileged-tier-census.sh`, runs on every PR** and asserts the property
over every workflow file and every composite action. It is registered in `scripts/test-all.sh`
beside the existing git-data root-token census, whose harness conventions it follows: an instrument
self-test, floors, `mutant_red` rows, and an input-tree seam so the suite can be driven against a
synthesized tree.

The contract it enforces, and the four guards that stand beside it:

1. **Guard 1 — tier census.** Every job naming `DOPPLER_TOKEN_INFRA_PRIVILEGED`, `DOPPLER_TOKEN_WRITE`
   or `DOPPLER_TOKEN_GIT_DATA_ROOT` (case-insensitively, including `secrets[<expr>]`,
   `toJSON(secrets)` and `secrets: inherit`) declares an environment; every arm of that declaration
   is a Tier-B environment; every such environment has a Terraform-declared `main` deployment policy,
   parsed from the `.tf` sources; no step outside the loader reads a Tier-B name from
   `prd_terraform`; and a Tier-B job with **no** `environment:` key is red.
2. **Guard 2 — Tier-B precedence.** Every `doppler run` inside a Tier-B job carries `--preserve-env`,
   including runs inside scripts those jobs invoke (the census resolves one level of `bash
   <repo-path>` indirection and fails closed on an unresolvable path), and the loader step precedes
   every one of them.
3. **Guard 3 — the root-key allowlist arm.** `apply-git-data-root-key.yml` admits exactly a forget of
   the two custody addresses and nothing else. The arm is one-shot; R6 (#8610) deletes it.
4. **Guard 4 — `removed` blocks forget, never destroy.** Every `removed` block names an address that
   exists in that root's state, carries `lifecycle { destroy = false }`, and appears in the
   `-target=` list of the workflow that plans it. This has a guard of its own rather than a bullet in
   Guard 1 because of U1: getting it wrong is not a failed run, it is every connected user
   disconnected.
5. **Guard 5 — `plan_only` only ever subtracts.** In the two recovery jobs, every mutating step
   carries the guard, no step is *enabled* by it, and the input-validation, typo-guard and
   environment gates stay unconditional.

**The anchor matters more than the lists.** The Tier-B job set is derived from references to the
Tier-B secret, and the environment set from what those jobs declare — never from a hand-kept
allowlist. A new job therefore cannot escape the rule by omission, and a list-weakening edit has
nothing to weaken. What the census cannot see is live state (it holds no credential at PR time), so
the live limb is the runbook's O0 hard gate: read all four environments' live policies back before
any secret is seeded.

### D9 — Residuals, recorded with a status each

These are **not** accepted as closed.

| # | Residual | Status |
|---|---|---|
| R1 | The soleur-ai **runtime** key in Doppler `prd` is readable by `DOPPLER_TOKEN_PRD` and by every `prd_*` branch-config repo-secret token. The App holds `administration:write` on `jikig-ai/soleur`, so a holder can rewrite an environment's deployment-branch policy — which defeats D2 — and can use `contents:write` plus its ruleset-bypass listing to change scripts that `main` jobs run. | **OPEN — [#8609](https://github.com/jikig-ai/soleur/issues/8609).** Filed at `p1-high`, `type/security`, ranked on its own risk (the runtime key reaches two third-party installations **today**), not merely as a cutover precondition. Blocks #8211 and the first real git-data cutover. **D2 stays `proposed` until it closes.** Detective control meanwhile: `scheduled-terraform-drift.yml` (Tier B) plans the `github_repository_environment*` resources and the `infra/github` rulesets, so a rewritten policy or bypass list surfaces as drift on that job's existing email and Sentry route. |
| R2 | Web-platform root state is Tier-A readable and holds other Terraform-minted secrets. | **PRE-EXISTING, accepted by ADR-220.** Narrowed here: the two `doppler_secret.github_app_*` mirrors leave that state. |
| R3 | Tier-B dry runs can no longer be dispatched from a branch ref. | **ACCEPTED.** A branch-ref Tier-B dispatch is exactly the reach this ADR closes. |
| R4 | The PR plan no longer shows live drift. | **ACCEPTED.** `scheduled-terraform-drift.yml` owns drift; the plan comment header says so. Amended 2026-12-28 (#14331): the comment no longer compares with state at all; see the 2026-12-28 entry. |
| R5 | The four credentials were branch-reachable in a public repository before this change. Moving them does not revoke copies taken earlier. | **OPEN until rotation completes.** Rotation is **required**, not optional (CPO condition): each credential is rotated one at a time, new value first, canary, then delete. #8209 does not close until the per-credential invalidation probes (AC16) pass. A dated Art. 33 **assessment** — REACHABILITY-ONLY disposition, evidence limbs INCONCLUSIVE until shown clean — is filed in `knowledge-base/legal/audits/` and indexed in the breach register. |
| R6 | The Tier-B environment secrets are operator-seeded, because the Terraform identity cannot write environment secrets until the infra App exists. | **OPEN — [#8610](https://github.com/jikig-ai/soleur/issues/8610).** Target design: keep `doppler_service_token.git_data_root_read` in the (by then Tier-B) root-key state and publish it with `github_actions_environment_secret` under the infra App. That issue also drops the dangling `-target=` lines of the forgotten addresses and deletes Guard 3's one-shot arm. |
| R7 | Before this change the Tier-A backend keys were **read/write** on `soleur-terraform-state`, so a branch actor could tamper with web-platform state — for example by swapping a `doppler_service_token.key` that a later `main` run publishes. | **FOLDED IN; closes at the runbook's state-key step (O5b).** D4's read-only Tier-A key plus `TF_STATE_AWS_*` in Tier B, with every backend-credential extraction in a Tier-B job preferring the Tier-B pair. Every **writer** of that bucket must be Tier B before the swap, `apply-sentry-infra.yml`'s apply job included. Required in-PR by both the CTO and the architecture reviews. |
| R8 | `GITHUB_APP_WEBHOOK_SECRET` and `GITHUB_CLIENT_SECRET` stay in Doppler `prd`, as branch-reachable as R1's key was. A holder can forge inbound webhook deliveries or act as the App's OAuth client; neither signs an App JWT or mints an installation token. The webhook secret is minted by `random_id.github_webhook_secret` in the Tier-A-readable web-platform state (`github-app.tf`), so moving its Doppler copy closes nothing until its minting moves. | **OPEN — [#9277](https://github.com/jikig-ai/soleur/issues/9277)** (added 2026-09-30, #8609). Move the webhook secret's minting out of the web-platform root, then both names into `soleur-github-app` (D10). Re-evaluate when #8610 lands. |

> **Superseded 2026-09-30 (#8609), as to R1's status:** **OPEN — mechanism merged (D10); closes on
> G1–G4.** The mechanism is D10; the residual closes only when all four gates hold, because two
> branch-to-key chains outlive the merge (the deploy channel and Tier-A writes to `prd`, both in D10's
> residuals):
>
> - **G1** — [#9294](https://github.com/jikig-ai/soleur/issues/9294) closed: the deploy channel
>   (`WEBHOOK_DEPLOY_SECRET` and the CF Access client pair) is out of branch reach and rotated.
> - **G2** — [#9295](https://github.com/jikig-ai/soleur/issues/9295) closed: no branch-nameable token
>   can write `soleur/prd`.
> - **G3** — the live key was born after G1 and G2 closed. If it was not, the runbook's R-step 9
>   (closure rotation) mints one more key and read token, and the previous key gets `401`.
> - **G4** — the existing probes pass: the old key's JWT gets `401`, the App lists exactly one key,
>   and the project lists exactly one token after #8209 O13 (the runbook's R-step 8).
>
> The runbook's §Runtime App key (#8609) holds the gates' evidence commands. See the Amendment log.

> **Superseded 2026-12-17 (#8609), as to R1's status:** **CLOSED.** All four closure gates G1
> ([#9294](https://github.com/jikig-ai/soleur/issues/9294) + G1b
> [#10582](https://github.com/jikig-ai/soleur/issues/10582)), G2
> ([#9295](https://github.com/jikig-ai/soleur/issues/9295)), G3 (R-step 9 closure rotation: post-G1/G1b/G2
> Key C `key/5876068` born `2026-12-16T17:16:55Z` + Token 2 `dcdce505-9a7e-47a8-85bd-dc7e07d8adf5`;
> Keys A and B proven `401`; Token 1 revoked), and G4 (R-step 8: 1-hour Sentry mint-failure watch
> `0` events, 1 App key, 1 read token, 0 attachments, `soleur/prd` evicted) hold and are verified live.
> D2 and D10 flip to `accepted`. Open non-R1 residuals (`#9277` R8, `#8610` R6, `#14265`
> `workspaces-luks-marker-write`) remain tracked separately. See the 2026-12-17 Amendment log entry.

### D10 — The runtime App key lives in its own Doppler project, `soleur-github-app`

*Added 2026-09-30 (#8609); see the Amendment log. This is R1's mechanism.*

**The key leaves the `soleur` project.** A new Doppler **project**, `soleur-github-app` (config
`prd`), holds the soleur-ai runtime `GITHUB_APP_PRIVATE_KEY`. A project, not a `prd_*` branch
config, for D3's reason: no `prd` or `prd_*` reader can see it, whatever branch config is added
later (#6167). `GITHUB_APP_ID` stays in `prd`; it is a public identifier. Terraform declares the
project, its `prd` environment and a `prd_retired` branch config
(`apps/web-platform/infra/github-app-runtime-project.tf`) and, as in D3, mints nothing into them.
The census (Guard 6) enforces it.

**Moved and rotated together.** Every copy of the old key was branch-reachable, and Doppler keeps
the value in `prd`'s version history after a delete, so a move alone closes nothing against a copy
already taken. A **new** key is generated straight into the project and never touches `prd`. It is
born only after #8209 O10 and O13 take `DOPPLER_TOKEN_TF`, a workplace token that reads every
project, out of branch reach. The old key is parked in `prd_retired`, which the host's token cannot
read, for the final `401` probe, and is deleted at GitHub last, after both web hosts are proven on
the new one.

**The web host reads it with its own token.** An operator-minted, read-only service token for
`soleur-github-app/prd` is stored only in Tier B, as `GITHUB_APP_RUNTIME_DOPPLER_TOKEN`.
Operator-minted, because a `doppler_service_token` in the web-platform root would land in
Tier-A-readable state (D3). The loader always exports its `TF_VAR_` name and fills it only for the
jobs that opt in, so the `prd_terraform` legacy arm cannot supply it under `--preserve-env` (D6). It
reaches the host as one conditional line of the existing `soleur-doppler-token.tmpl` render; an
empty variable renders byte-identical content. That render feeds cloud-init for fresh hosts and the
`terraform_data.deploy_pipeline_fix` push to the running web-1 (#7095). That push's trigger hashes
the KEYLESS render plus a committed `"github_app_runtime_token_generation=N"` literal, so every plan
context (Tier-A PR plan, the drift job, the push apply, the opted-in applies) computes the same
trigger whether or not it holds the token; delivery, re-delivery and roll-back are each a one-line
PR bumping N. The value never reaches Tier-A-readable state, because the locked `hcloud` provider
(1.63.0) stores `user_data` as a hash and the token travels only in the provisioner's
`environment {}`. A provider bump that drops that hashing invalidates this
paragraph.

**A11's "immutable redeploy" is superseded for web-1** by that Terraform-declared, generation-bumped
credential push, until #6730 gives web-1 an automated replace path. The push shares its source with
cloud-init and is not an SSH or rescue edit, so `hr-prod-host-config-change-immutable-redeploy`
holds. web-2, whose credentials are birth-frozen, gets the line only through an immutable
`web_host_replace` from `main`.

**The key is handed only to images signed from `main`.** The deploy overlays exactly one name:
`ci-deploy.sh` and the boot path download `prd` as before, then fetch `GITHUB_APP_PRIVATE_KEY` from
the isolated project and let it win — only for an image signed by `reusable-release.yml` from a run
whose ref is `refs/heads/main` of `jikig-ai/soleur`. The verifier pins that on the caller's run
(`--certificate-github-workflow-ref=refs/heads/main` and
`--certificate-github-workflow-repository=jikig-ai/soleur`, next to the SAN and issuer), whatever the
global `IMAGE_VERIFY_MODE` (#6129). The SAN alone is not enough: it names the reusable workflow's
ref, which a branch run satisfies by calling `reusable-release.yml@main`; and the identity no longer
admits a `refs/tags/v…` arm. The pin holds on **every hand-off arm**:

- **the deploy** — the digest `verify_image_signature` returned with rc 0, and nothing else, is the
  overlay's verified ref;
- **the local-cache arm** — the reused image is re-verified by its digest, or overlaid with an empty
  ref, which means no key;
- **boot** — the key goes only to the digest `ci-deploy.sh` last verified with the pinned identity,
  recorded 0600 by the `deploy` user on the host's persistent volume
  (`/mnt/data/github-app-key-verified-ref` — `webhook.service` runs `ci-deploy.sh` as `deploy` under
  `ProtectSystem=strict`, so a root-only path is unwritable, and the volume survives a host replace);
  any other image reference boots keyless (`unverified_image`, in Sentry).

The overlay refuses a `prd` env that carries a runtime-hijack name, by **prefix class** rather than
by a list of names: `NODE_*` except `NODE_ENV`, `LD_*`, `GLIBC_*`, `GIT_*` except the app's own
`GIT_(DATA|PROVISION|REMOVE|TRANSPORT)_*` names (six in `prd`; git reads none of those prefixes),
`BASH_*`, `ENV`, `PATH`,
`SHELL`, `HOME`, `TMPDIR`, `SSL_*`, `OPENSSL_*`, `CURL_*`, `*_PROXY`/`*_proxy`,
`NPM_CONFIG_*`/`npm_config_*`, `PYTHON*` and `PERL*`. A collision fails safe: the `prd` key before
eviction, a refused canary after. Before promotion, the canary proves GitHub accepts the key
(`GET /app` returns `slug=soleur-ai` and the expected `id`). The probe runs as an absolute-path node
under `env -i`, which passes only `GITHUB_APP_ID` and `GITHUB_APP_PRIVATE_KEY`, so a planted `node`
or an environment hook cannot answer for it. The probe is code inside the image under test: `ok`
proves key acceptance for an image whose provenance the pin above already established, and is never
provenance evidence itself. A missing or rejected key leaves the running container serving. Until the
key is evicted from `prd`, a failed or withheld fetch falls back to the still-valid `prd` key, says so
in Sentry, and reports at boot as `github_app_key_ok_fallback`, never as `github_app_key_ok`.

**A key that existed while a branch-reachable path to it was open is treated as taken.** That is why
the old key is rotated rather than moved, and it applies to the new key too: if it was born before
residual R1's gates G1 and G2 closed, the runbook's R-step 9 mints one more key (and read token) and
retires the previous one with a `401` proof.

**Residuals D10 does not close**, recorded so that they are not read as closed:

- **Host, container and unit environment.** The key is in the web container's environment, and the
  token is in the host's credential file — the class today's full-`prd` host token already occupies.
  Eight units load that file; each carries `UnsetEnvironment=GITHUB_APP_DOPPLER_TOKEN` (applied after
  `EnvironmentFile=`), so only `ci-deploy.sh` and the boot download, which parse the file themselves,
  see the token. What remains is host-compromise class.
- **The gate's enforcer is replaceable through the deploy channel.** `/hooks/infra-config`
  authenticates only by the Tier-A HMAC secret and CF Access pair, and can rewrite `ci-deploy.sh` and
  read the host's token. Until that pair leaves branch reach, the host-side gates above are defence in
  depth. **Closure gate G1**, [#9294](https://github.com/jikig-ai/soleur/issues/9294).
- **Tier A can write `prd`.** The prefix-class refusal is defence in depth: a `prd` writer can still
  use a name outside the classes, or change the value of an allowed one. **Closure gate G2**,
  [#9295](https://github.com/jikig-ai/soleur/issues/9295).
- **Signer-side guards.** There is no tag ruleset for `v*`/`web-v*`, and neither `reusable-release.yml`
  nor `web-platform-release.yml`'s `workflow_dispatch` checks its ref before signing. The verifier pin
  makes this hygiene, not a gate, because a signer runs code the branch controls and so cannot be the
  boundary: [#8780](https://github.com/jikig-ai/soleur/issues/8780).
- **Hetzner metadata.** For web hosts born after the token is seeded, it is in `user_data`, which
  the metadata endpoint serves to host processes, so an SSRF in the app could reach it. web-1's
  `user_data` is birth-frozen and never carries it. The web-host drop of `169.254.169.254` is
  [#9278](https://github.com/jikig-ai/soleur/issues/9278); web-2 is not promoted to serving traffic
  until it exists.
- **The branch-reachable deploy channel for every other `prd` secret.** The signed-image condition
  closes that path for this key only; the general fix is #6129.
- **The two opt-in Tier-B jobs carry the token** (not the key): the deploy-pipeline push and the
  web-host create/replace jobs. Same reasoning as A3.
- **`DOPPLER_TOKEN_TF` and workplace administrators** read every project. The birth gate above and
  gate G4 (exactly one project token after O13) bound the first; the second is the
  vendor-side trust every Doppler-held secret already rests on.

The canonical operator sequence is
`knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md` §Runtime App key
(#8609).

### D11 — The release jobs' App values live in their own Doppler project, `soleur-infra-app`

*Added 2026-10-01 (#9321); see the Amendment log. This decision lands in two changes: the first added the
dormant container, the bootstrap script, census Guard 7 and this text; the second (2026-10-03) switches
the consumers and is built as described below. Sentences about the consumers were written as the target
state; they are now the as-built state of the change that carries this note, and were `adopting` until
a `main`-dispatched build run proved the build job's caller (`accepted` 2026-10-04, #9462; Statuses table).*

**What.** Two unattended release jobs, `build-inngest-bootstrap-image.yml::bump-cloud-init-pin` and
`mint-inngest-bootstrap-tag.yml::mint`, need exactly two values to mint the `soleur-infra`
installation token: `GITHUB_INFRA_APP_ID` and `GITHUB_INFRA_APP_PRIVATE_KEY`. Today both jobs are handed
`DOPPLER_TOKEN_INFRA_PRIVILEGED`, which reads the whole `soleur-infra-privileged/prd` project
*(superseded 2026-10-03, #9321: that was the state before the switch change; the two jobs now hold only
`DOPPLER_TOKEN_INFRA_APP`, see "As built" below)*. A new
Doppler **project**, `soleur-infra-app` (config `prd`), holds a copy of only those two values, and a
read-only service token scoped to it, `release-app-mint`, is stored as the environment secret
`DOPPLER_TOKEN_INFRA_APP` on `infra-privileged` only. In the second change the composite action
`mint-infra-app-token` and both jobs switch to it. The composite has a third caller since the
2026-10-01 (#9360) amendment, `apply-github-infra.yml`, which mints for the marketplace ruleset verify
and stays on the Tier-B token: it already holds that token for Terraform, so narrowing it gains
nothing. The switch therefore cannot repoint the composite's fixed project unconditionally. **As
built (2026-10-03):** the composite gains one optional input, `doppler-project`, whose default is
`soleur-infra-app` and which is validated against exactly `soleur-infra-app` and
`soleur-infra-privileged` before any Doppler call (anything else, an empty value included, is
refused). Both reads carry `--project "$DOPPLER_SOURCE" --config prd` in argv, and the per-run
`app-token` notice gains a `source=<project>/prd` field. The two release jobs pass only
`doppler-token: ${{ secrets.DOPPLER_TOKEN_INFRA_APP }}` and inherit the narrow default (a new caller
that forgets the input also lands on the narrow source); `apply-github-infra.yml` passes
`doppler-project: soleur-infra-privileged` with `DOPPLER_TOKEN_INFRA_PRIVILEGED`, which keeps its
current source. A sibling composite was rejected: it would copy the JWT recipe a third time. Census
row G7f pins which callers may use which shape and the composite's allow-list and reads. The notice's
`source=` field records the project the run **requested** (derived from the validated input), not a value
Doppler attested; the proof that the narrow source served the credentials is G7f's pairing of token and
project and the successful mint with that token (which is what shows the token is bound to
`soleur-infra-app`; the runbook's read-only `verify` stage only lists names and slugs and compares the
copies, it never uses the token). The read token `release-app-mint` is created without an expiry (accepted: it is read-only
on a project holding two values, and it is rotated on demand, with every App key rotation or on suspicion
of exposure).

**A project, not a config.** D3's reason: a branch config resolves its root's secrets, so a token
scoped to one still reads them. A token scoped to the `prd` root config of a separate project reads
nothing else.

**What the broad token reaches, measured.** A read-only names listing of `soleur-infra-privileged/prd`
on 2026-10-01 shows `DOPPLER_TOKEN_TF` (a workplace token that reads and writes every project),
`HCLOUD_TOKEN` (read/write), `CF_API_TOKEN_R2`, both R2 state key pairs, and the three
`GITHUB_INFRA_APP_*` names. `GITHUB_APP_RUNTIME_DOPPLER_TOKEN`, the read token for the soleur-ai
runtime key (D10), is not stored there yet; it arrives with D10's operator sequence. The narrowing
therefore removes more reach than the day D10's token lands, and does not wait for it. **Ordering with
D10:** do not run the runbook's R-step 2 (which stores that token in Tier B) before the switch change
has merged; until then both release jobs still hold the broad token and would read it. *(Dated
2026-10-03: this gate is satisfied once the switch change merges; the two release jobs then hold only
`DOPPLER_TOKEN_INFRA_APP`.)*

**Terraform creates the containers only.** `apps/web-platform/infra/infra-app-project.tf` declares the
project and its `prd` environment, and no `doppler_secret`, `doppler_service_token`, data source,
variable or output, for D3's reason: this root's state is readable by the Tier-A backend keys. The two
values and the token are put there by an operator-run, re-runnable script
(`knowledge-base/project/specs/archive/20261013-062704-feat-one-shot-9321-scoped-app-token-doppler/bootstrap.sh`), which is
the part Terraform cannot hold. The script is permanent for this feature: it is also the rotation tool
(`--rotate-token`, and a re-run after an App key rotation), so it stays at that path. Census Guard 7
enforces the container half (G7c: no stateful `doppler_*` resource on the project through any alias of
it; G7e: no `${soleur-infra-app.` cross-project reference) and the token half (G7d: no CI mint, and the
script stores the token only with `gh secret set --env infra-privileged`). It is a census of spelled
patterns, not a proof over every spelling; its header says what it does not cover.

**The cost is a second copy of the infra App private key.** The two values cannot move: the Terraform
roots read them whole from the Tier-B project through the infra-credentials loader. Mitigation: GitHub
Apps accept several private keys at once, so a rotation adds the new App key, updates both copies (the
script's copy stage), proves both with `GET /app`, and only then deletes the old key at GitHub. A copy
that is stale anyway fails closed at the next release run, with a stage-named error and the existing
Slack post, before any tag, push or pull request. That run may be days later; the residual is accepted
and stated. Who can read the new project is Doppler's own access model: workplace administrators and
`DOPPLER_TOKEN_TF` read it, exactly as they read the original. The script does not enumerate project
members, webhooks or syncs (the CLI has no read for them); compare the new project's members with
`soleur-infra-privileged`'s before running it.

**The honest boundary.** The narrowing is least privilege by reference. GitHub passes a secret to a
job only when the workflow names it ("GitHub Actions can only read a secret if you explicitly include the
secret in a workflow", docs.github.com/en/actions/concepts/security/secrets), so a compromised step in
these two jobs cannot read a secret the jobs no longer name. It does not hold against a step with
runner root, which can harvest referenced secrets from memory (docs.github.com/en/actions/concepts/
security/compromised-runners). It is also narrower than "the key is no longer Tier-B-equivalent":
the `soleur-infra` App keeps `administration:write`, `environments:write` and `secrets:write` (committed
manifest), and residual R1 records that `administration:write` lets a holder rewrite an
environment's deployment-branch policy, the very policy the main-only boundary rests on. What the change removes is the release jobs' direct reach to
`DOPPLER_TOKEN_TF`, `HCLOUD_TOKEN` and the other Tier-B names, not the reach of whoever holds the App
key. It is not a boundary against a change merged to `main`, which can name any secret of the
environment: the `main`-only deployment policy remains that boundary, and it stays nominal while
residual R1 is open. The structural follow-up is a release-scoped App (contents, pull requests and
actions only) in place of the full-grant `soleur-infra` App for these two jobs; it is not part of this
decision.

**Rejected here.** A separate fifth GitHub environment for the two jobs (the jobs run `main`'s YAML,
so it adds no property and adds a policy resource and census churn). A cross-project Doppler
reference to avoid the second copy (unmeasured, not refuted: its resolution behaviour could not be
probed without a write, and it would put a reader-resolved reference to the key into another project;
revisit it with a scratch-config measurement). A Terraform-minted token (it would sit in
Tier-A-readable state). A fallback to the broad token in the composite (it keeps the broad token
reachable and cannot serve two projects with fixed argv). A `main`-dispatched workflow that does the
copy, mint and store (it would need `DOPPLER_TOKEN_TF`-class authority in a job any `main` writer can
trigger, re-creating the reach D11 removes).

**Landing order.** Two changes (the second is the 2026-10-03 amendment), because one cannot be made safe without an availability outage: the
credential can only be minted after the containers exist, and the release jobs run `main`'s YAML the
moment the switch merges. The first change is dormant; the operator runs the script; the second change is
opened after the script prints `SOLEUR_BOOTSTRAP_READY_FOR_PR2`. The runbook's §Release-job App source
(#9321) is the canonical sequence. **Rollback:** reverting the second change restores the broad token;
then (in this order: revert, prove a release run green on the broad token, only then revoke; the
runbook's Rollback is the canonical sequence) revoke the `release-app-mint` token, delete the
`DOPPLER_TOKEN_INFRA_APP` environment secret and delete the two copies, because a live credential with no
consumer is exposure with no purpose. If #8609 R-step 2 has already run, the revert re-opens the D10 gate
on `GITHUB_APP_RUNTIME_DOPPLER_TOKEN` (both release jobs would again hold the whole project), so fix forward
instead.

## Statuses

| Decision | Status | Flips when |
|---|---|---|
| D1 tiers | `adopting` | AC12–AC16 pass: the three names are absent from `prd_terraform`, the App key there hashes equal to the sentinel, and the per-credential invalidation probes return `401`/verify-failure. |
| D2 boundary | `accepted` | **Met 2026-12-17 (#8609).** R7 closed at O5b (2026-09-29, recorded 2026-10-12) and R1 (#8609) closed on 2026-12-17 with G1 (#9294 + G1b #10582), G2 (#9295), G3 (R-step 9 closure rotation), and G4 (R-step 8) all verified live. All 5 Tier-B environments (`infra-privileged`, `web-platform-infra-apply`, `inngest-cutover`, `workspaces-luks-cutover`, `ssh-bridge`) verified `custom_branch_policies=true`, `branches=["main"]` after old-key `401` proofs. |
| D3 carrier | `adopting` | The Tier-B project is populated and its read token is seeded on all four environments, and the canary reads `source=tier_b`. |
| D4 Tier-A substitutes | `accepted` | **Met 2026-09-29 (O5, O5b; accepted 2026-10-12).** The read-only Hetzner token is refused on a write (`forbidden`; the plan's `token_readonly` is the older Hetzner wording), and the Tier-A state pair returns `403` on a put and `200` on a get. |
| D5 GitHub identity | `adopting` | The infra App's write scopes are exercised by a green no-op apply-on-merge from `main`, and board sync runs with no legacy warning. **Amended 2026-09-30 (#9262):** and O4c's evidence (#9262 plan AC15): one `main`-dispatched build whose `bump-cloud-init-pin` job is green under `infra-privileged` with the `app-token` notice naming `app=soleur-infra`. D5 cannot reach `accepted` until the new scopes have been exercised. **Amended 2026-10-01 (#9360):** and the marketplace bypass-actor follow-up (#9361) has landed, with a manifest write exercised as soleur-infra. |
| D6 integrity | `adopting` | The loader's sentinel row and Guard 2 are green on the PR, and a planted same-named `prd_terraform` value is measured to have no effect. |
| D7 state custody | `adopting` | The privileged bucket's object matches the source by sha256, lineage and serial; a Tier-A key gets `403` on it; the two custody forgets have applied. |
| D8 census | `adopting` | Every mutation row of the Guard Contract is measured RED, and the suite is green on the PR head. |
| D9 residuals | Standing constraints | Not accepted. Each is discharged by the issue named with it. |
| D10 runtime App key | `accepted` | **Met 2026-12-17 (#8609).** Residual R1's gates G1–G4 all hold: G1 (#9294 closed `2026-12-13T16:57:01Z`, G1b #10582 closed `2026-12-16T10:46:18Z`), G2 (#9295 closed `2026-12-16T11:05:56Z`), G3 (R-step 9 closure rotation: Key C `key/5876068` born `2026-12-16T17:16:55Z` + Token 2 `dcdce505-9a7e-47a8-85bd-dc7e07d8adf5` delivered to `web-1` and `web-2`; Keys A and B both proven `401`; Token 1 revoked), and G4 (R-step 8: 1-hour Sentry `dataset=errors` watch `0` mint failures, 1 App key, 1 read token, 0 non-user members/webhooks/integrations, `soleur/prd` evicted). Flipped to `accepted` with D2 in PR-B closing #8609. |
| D11 release-job App source | `accepted` | The first change (container, bootstrap script, census Guard 7) is merged and its bootstrap has run; the switch change (2026-10-03) moved D11 to `adopting`. It flipped to `accepted` on 2026-10-04 (#9462): a `main`-dispatched build run at or after the switch merge (run 37222544138) was green through `Verify DOPPLER_TOKEN_INFRA_APP present` and the mint, and its `app-token` notice carried `source=soleur-infra-app/prd` (the notice's `source=` field is the discriminator between the narrow and the broad source). That run exercises the build job's caller only; the mint job's credential steps run only when its `Decide` step returns `would-mint`, and `apply-github-infra.yml` keeps its token and reads the same project, now named explicitly, so `accepted` is claimed on the build-job proof plus the static suites (the two release suites, the shape suite, census G7f) for the others. |

> **Superseded 2026-09-30 (#8609), as to D2's row:** D2 flips when **residual R1 closes (G1–G4)**
> and residual R7 closes at #8209 O5b. "R7" in D2's row is the residual (the state key), not the
> runbook's R-step 7. D2 and D10 flip together, in PR-B.

## Consequences

**Easier:**

- A branch workflow can no longer obtain a credential that writes infrastructure, reads another
  tier's secrets, or reaches a third-party installation — by construction, before the job starts.
- A branch can no longer forge the *state* a later `main` run acts on, nor plant a value a Tier-B run
  would read.
- The carrier is swappable. If the workplace later moves to a Doppler plan with service-account
  identities, only the delivery mechanism changes; the boundary design is unchanged.
- Rotation gains an audit trail: Tier-B values live in one project rather than scattered across repo
  secrets.

**Harder or newly true:**

- **A Tier-B job that loses its environment binding fails closed.** That is the point, and it is why
  the census has an explicit row for a Tier-B job with no `environment:`.
- **A non-`main` dispatch of `git_data_host_replace` is refused** (D2). Recorded in the job header,
  here, and in the runbook.
- **Environment deployments create a deployment record for every Tier-B run.** Cosmetic.
- **The merge itself mutates production.** Apply-on-merge fires on push to `main` for the
  web-platform root's `.tf` files and creates the environment, its policy, the Doppler project and
  environment, and the R2 bucket — and plans the four forgets. The merge click is the authorization
  for that, and the PR body's first line says so.
- **Revert is not the rollback.** A plain revert deletes the new resource blocks and their
  `prevent_destroy` with them, so the next run would destroy the project, the environment and the
  bucket. Rolling back means a follow-up PR that swaps each new resource for `removed { … lifecycle {
  destroy = false } }` and restores the forgotten ones with `import` blocks.
- **Nine operator-sequenced steps stand between the merge and the property.** Merging and stopping
  leaves every workflow on the legacy path, which is today's behaviour — the code half works in both
  states by construction. But the property is not bought until the sequence completes, and #8209
  cannot close on the merge alone.

### What this decision must not break

Five user-facing failure modes were found by the user-impact review at the `single-user incident`
threshold. Each is guarded in code and in the operator sequence; they are recorded here because the
guards are only legible next to the harm they bound.

- **U1 — the live GitHub App key must not be destroyed.** `doppler_secret.github_app_id` and
  `doppler_secret.github_app_private_key` pin `config = "prd"`. That pair is not a Terraform
  bookkeeping copy: it **is** the soleur-ai App's runtime identity, which the web app reads to mint
  every connected user's installation token. Replacing those resources with `removed` blocks
  destroys them if the address is misspelled, if the `-target=` list omits the address (the forget
  never plans, the resource stays managed with no HCL declaring it, and the next untargeted run
  destroys it), or if `destroy = false` is omitted. `ignore_changes = [value]` protects the value,
  never the resource. The moment they are gone, every connected user's GitHub connection stops,
  every inbound webhook is rejected, and no repository operation succeeds — and after the sentinel
  lands, a naive recreate would write a non-PEM sentinel over the runtime key. Guarded by: addresses
  copied from `terraform state list` rather than typed, Guard 4, AC2c, the destroy-guard forget rows,
  and the runbook's O0 gate (before/after `prd` key hashes, a no-`delete` assertion on the plan JSON,
  and a live installation-token mint proved through the App's own runtime path).
- **U2 — the wrong App private key must not be deleted.** The soleur-ai App has three installations,
  two outside `jikig-ai`, and its runtime key serves all three. Deleting the Terraform key is a click
  in App settings on a list of fingerprints; there is no API. Deleting the runtime key instead
  produces U1's outcome with no Terraform involvement and **no rollback** — GitHub issues a new key,
  it does not restore one. Guarded by: a DER-SHA-256 fingerprint comparison of both keys before the
  click, and a runtime proof after it.
- **U3 — the hosts must not lose their configuration at the next restart.** Terraform, running as
  `DOPPLER_TOKEN_TF`, created the Doppler **service tokens the production hosts read their own
  configuration with**: the git store's boot token, the ghcr minter's, and the zot registry's. D9's
  R5 rotation revokes `DOPPLER_TOKEN_TF`. If Doppler cascades a personal token's revocation to the
  service tokens it created, a running host keeps working on its cached environment and then fails at
  its next restart or replace — and the git store comes back with no secrets and no LUKS passphrase.
  A cascade is therefore **silent until the worst possible moment**. Guarded by a read-only gate
  before the revocation: enumerate the creator-bound set from state, settle the vendor behaviour in
  writing rather than by inference, and prove it with a disposable-personal-token negative control.
  An expected answer is not a confirmed one.
- **U4 — a revocation must not take out the running git store.** Two tokens are revoked by *slug*, an
  opaque string that names nothing. A wrong slug on the `soleur-git-data-root` line revokes the token
  the **running** git-data host uses to reach its root key — and the stated verification, a cutover
  dry run, runs in CI with its own credential and never exercises the host's own access, so it passes
  while the store is broken. Guarded by: printing the full `name`/`slug` table and requiring an exact
  ledger-name match before each revoke (aborting on a duplicate or a missing name), then reading the
  store's health from the observability layer and its own endpoint within minutes.
- **U5 — incident recovery must not fail closed unnoticed.** Between seeding the Tier-B secret and
  the eviction, the legacy fallback hides a broken recovery path; the eviction is what removes the
  fallback. `web_host_replace` declares a reviewer-gated environment and is seeded; **`git_data_host_replace`
  declares no environment at all**, so as a Tier-B job it can read no environment secret until D2
  gives it one — and D2 giving it one is precisely what makes a non-`main` dispatch refuse. A no-op
  apply-on-merge canary exercises neither path. Guarded by: the census's environment-binding row at
  PR time, a `plan_only` dispatch arm that only ever *subtracts* steps (Guard 5), and a rehearsal of
  both recovery paths from `main` before the eviction. Rehearsing them for the first time during an
  incident is the failure this bullet exists to prevent.

## Alternatives considered

| # | Alternative | Why not |
|---|---|---|
| A1 | Doppler Team plan plus OIDC service-account identities bound to the environment `sub` | **A cost decision, not a design one.** Service-account identities need Team or Enterprise; the workplace is on the Developer plan, and the recurring cost has not been approved. ADR-220's amendment already recorded that limit and took the repo-secret fallback. The environment-secret design buys the same property on the current plan, and is plan-agnostic: a later upgrade replaces only the carrier, not the boundary. |
| A2 | A dedicated **read-only plan** GitHub App for the PR plan | The workflow's own `GITHUB_TOKEN` in token mode is enough for a `-refresh=false` plan (measured). A second App is a second identity to provision, install and revoke for no property gained. |
| A3 | Per-environment distinct privileged tokens | One token set on N environments already meets the property. Per-environment tokens only refine revocation granularity, at the cost of N mints and N rotations per credential. Deferred, not rejected on principle. |
| A4 | Put the four credentials directly into GitHub environment secrets, with no Doppler hop | Loses AP-008 (Doppler is the source of truth). Every rotation becomes a multi-environment `gh secret set` with no audit trail in Doppler. |
| A5 | Keep full-refresh PR plans with read-only credentials | No read-only Doppler credential exists on the Developer plan, and an account-level R2 read token reads every bucket's objects. The placeholder path was measured instead. |
| A6 | Move the PR plan behind a reviewer-gated environment with an all-branches policy | Branch bytes execute with the credentials (providers, `external` data). A human acknowledgement on branch bytes is not a secret boundary — ADR-220's own finding. |
| A7 | Terraform-manage `DOPPLER_TOKEN_GIT_DATA_ROOT` as an environment secret now | The correct end state, adopted by R6 (#8610). Not merge-safe here: until the infra App exists the provider is still the soleur-ai App (403 on environment secrets), and a partially applied rotation arm could revoke the old token before the new environment secret exists. |
| A8 | Keep the sha-compare integrity guard instead of `--preserve-env` | It made correctness depend on an external config's contents, and hard-failed apply-on-merge whenever an unrelated same-named secret appeared in `prd`, which `prd_terraform` inherits. `--preserve-env` makes precedence a code property. |
| A9 | Board sync on `pull_request_target` with the infra App | Hands an App with administration and environment write to a fork-triggerable job. A board-only App in Tier A is least privilege. |
| A10 | Grant `environments:write` to the soleur-ai App | Widens the permissions of a customer-installed App, and every installation must re-approve. |
| A11 | Evict the soleur-ai runtime key from `prd` in this change | Needs runtime and host bootstrap changes (hash-bound cloud-init, immutable redeploy). Deferred as R1 (#8609) — and R1 is why D2 is not `accepted`. **Superseded by D10** (2026-09-30, #8609). |
| A12 | A `tier` variable plus an apply-refusing precondition in HCL | Terraform cannot tell a plan from an apply in configuration. A token-mode run that tried to write would fail anyway: the PR `GITHUB_TOKEN` is read-only and the Doppler and R2 placeholders are rejected by the vendor APIs. No property needs it. |

## Amendment log

### 2026-09-30 (#8609): D10 — the runtime App key moves to its own project

R1's mechanism lands. The PR carries `Ref #8609`; the key itself moves only through the operator
sequence in the runbook's §Runtime App key (#8609), which is the canonical copy.

- **D10 added, `adopting`.** The decision, its supersession of A11 for web-1 and its residuals are
  in D10 above.
- **R1 → OPEN — mechanism merged (D10); closes on G1–G4.** The 2026-09-22 cell stays verbatim; the
  new status is the `Superseded 2026-09-30` blockquote under the D9 table. It is OPEN, not closing,
  while two branch-to-key chains exist: the deploy channel (G1, #9294) and Tier-A writes to `prd`
  (G2, #9295). G3 is the closure rotation (runbook
  R-step 9) and G4 the existing probes (runbook R-step 8).
- **D1 census amendment.** `WEBHOOK_DEPLOY_SECRET` and the CF Access client pair are reclassified
  Tier B (blockquote under D1); their eviction and rotation is #9294. A tier classification change,
  not a new ADR.
- **D10 residuals added:** the deploy channel can replace the gate's enforcer (G1, #9294); Tier A can
  write `prd` (G2, #9295); no signer-side or tag guards (hygiene, #8780). The host unit-environment
  residual records the `UnsetEnvironment=GITHUB_APP_DOPPLER_TOKEN` narrowing this PR applies.
- **R8 added** (webhook and client secrets, #9277), because moving their Doppler copies closes
  nothing until the webhook secret's minting moves.
- **A11 annotated, not rewritten.** It records the deferral as it was decided.
- **D2 stays `proposed`.** D2 and D10 flip to `accepted` in the follow-up PR (PR-B) that closes
  #8609, after the runbook's R-steps 7 and 8 pass and gates G1–G4 hold. PR-B is not opened until
  G1–G3 are evidenced with links (the two issue closures, and the live key's birth time against their
  closure times). That PR also records the #8209 limb of ADR-220 D2–D3, naming it "ADR-241 D2
  `accepted`" (residual R1 **and** residual R7), never by runbook R-step labels.
- **Labels.** In this ADR, R1–R8 are residuals. The runbook's steps are written "R-step N"
  (R-step 7 is the GitHub key delete); an unqualified "R7" here always means the residual.

Plan: `knowledge-base/project/plans/archive/20261013-051752-2026-09-30-security-evict-runtime-app-key-from-prd-reachability-plan.md`.

### 2026-09-30 (#9262): the inngest-release App-token consumers move to Tier B

The pin bump (`build-inngest-bootstrap-image.yml::bump-cloud-init-pin`) and the auto-mint
(`mint-inngest-bootstrap-tag.yml::mint`) minted the `soleur-ai` App token from `soleur/prd_terraform`
through a repository secret, with no `environment:`. O10's sentinel would have failed both, so O10
was held on them. They now declare `environment: infra-privileged` and mint the `soleur-infra` App
token from `soleur-infra-privileged/prd` (ADR-232, amended the same day) *(superseded 2026-10-03, #9321:
they now mint from `soleur-infra-app/prd` by default; see the 2026-10-03 entry below)*. The dated notes in D2 and
D5 and the D5 Statuses row carry the decision text.

- **Census:** G4e's floor moves from 4 to 3, because the renamed composite no longer reads
  `GITHUB_APP_PRIVATE_KEY`. G1b/G1c pick up both jobs through their reference to
  `secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED`; no row is added. *(Superseded 2026-10-03, #9321: they pick
  the jobs up through `secrets.DOPPLER_TOKEN_INFRA_APP`, an `ENV_SECRETS` member.)*
- **Runbook:** the new step O4c (widen the live App and prove the consumers on Tier B) precedes O10;
  the chain is #9262 merge → O4c → O10 → O13's `DOPPLER_TOKEN_TF` rotation → #8609 R-step 1
  (the runbook's §Runtime App key gates R-step 1 on both).
- **Exposure, stated plainly:** both jobs hold `DOPPLER_TOKEN_INFRA_PRIVILEGED`, which reads the
  **whole** Tier-B project. Since #8609 PR-A (#9263) that project also holds
  `GITHUB_APP_RUNTIME_DOPPLER_TOKEN` (D10), so these two unattended jobs can read the path to the
  soleur-ai runtime key without naming it. They share that reach with every other Tier-B job, and
  it is bounded by the `main`-only policy, which stays nominal until residual R1 closes. The
  structural fix is a narrower Doppler source holding only the two `GITHUB_INFRA_APP_*` names,
  recorded as a deferral in the #9262 plan. *(Superseded 2026-10-03, #9321: the exposure described in
  this bullet is removed for these two jobs; the narrower source is adopted, see the 2026-10-03 entry
  below. Everything above in this bullet is the state as of 2026-09-30.)*
- No decision's status changes here.

Plan: `knowledge-base/project/plans/archive/20261004-100500-2026-09-30-infra-retier-pin-bump-and-automint-to-infra-privileged-plan.md`.

### 2026-10-01 (#9360): apply-github-infra and entrypoint_audit leave the soleur-ai key

O10 replaced `GITHUB_APP_PRIVATE_KEY` in `soleur/prd_terraform` with the `EVICTED_SEE_ADR_241`
sentinel. `apply-github-infra.yml` still fetched the soleur-ai pair from that config for its
post-apply verify, so every ruleset apply failed with `verdict=legacy_app_key_evicted`
(run 36839787788). Its Terraform already ran as soleur-infra through the loader; only the fetch and
the verify's inline mint used the evicted key.

- **Apply path:** no step consumes the soleur-ai pair (the tf-var layer still injects the sentinel,
  inert under infra mode). The marketplace verify's token comes from
  `.github/actions/mint-infra-app-token` (`administration:write` on `soleur-marketplace` only: that
  ruleset's `bypass_actors` are returned only to a writer); the two `soleur` ruleset probes need
  Metadata read and use the job's `github.token`. The mint runs **before** Terraform, after a check
  that refuses a loader on its legacy arm or with a different installation id. A final `always()`
  step revokes the token. Shape pins: `tests/scripts/test-apply-github-infra-mint-shape.sh`.
- **`apply-web-platform-infra.yml::entrypoint_audit`:** posts with the job's own `github.token`
  (`issues: write`), because soleur-infra holds no `issues` permission.
- **Census:** G4e moves from a floor of 3 to an exact 1 read (board-status-sync's legacy arm). It
  gains a tier clause: no read may sit in a job that can resolve to a Tier-B environment, including
  a composite through its callers. The row counts `doppler secrets get` fetches only; `doppler run`
  injection of `prd_terraform` is out of its scope and inert, as above.
- **Known gap:** the `soleur-marketplace` ruleset's App bypass actor is still soleur-ai (3261325), so a
  manifest write made as soleur-infra is refused (409, repository rule violations). Swapping the
  actor is a production ruleset write, tracked as #9361. It also narrows D9 residual R1: the
  soleur-ai runtime key loses its ruleset-bypass listing on the marketplace.
- **Pre-existing, unchanged here:** the tf-var `doppler run` over `prd_terraform` still lets a value
  planted there (`ACTIONS_INTEGRATION_ID`, `CODEQL_INTEGRATION_ID`, `GH_OWNER`, `GH_REPO`) rebind the
  required checks in place; tracked as #9362.
- **D5 evidence, by limb:** O4c is done (an O10 precondition). Board sync is green on 2026-10-01 with
  `source=soleur-board` and no legacy warning (runs 36853754168, 36858491319). The apply has only a
  *dispatched no-op* (#9360 plan AC12, not the #8209 plan's AC12-AC16), not an apply-on-merge; the
  run will be recorded on #8209 after merge. The D5 Statuses row gains one dated condition.
- No decision's status changes here.

Plan: `knowledge-base/project/plans/archive/20261001-161547-2026-10-01-fix-retier-apply-github-infra-app-identity-plan.md`.

### 2026-10-01 (#9321): D11 — the release jobs' App values move to their own project

The two release jobs named in the 2026-09-30 entry above stop holding the whole-project Tier-B token.
This record is the first of two changes: it adds the dormant container, the bootstrap script, census
Guard 7 and this decision. It carries `Ref #9321`, not a closing keyword, because the credential is
not narrowed until the second change (the switch) merges; that one carries the close.
*(Marker, 2026-10-03, #9321: "dormant" and "the first of two changes" describe the state on 2026-10-01. The
switch has merged, so the container is no longer dormant, and this record is the first of the two changes
now that the second is the 2026-10-03 entry below.)*

- **D11 added, `proposed`.** The decision, its measured reach, its cost and its boundary are in D11; its consumer half is not implemented by this change.
- **Census:** `DOPPLER_TOKEN_INFRA_APP` joins `ENV_SECRETS` (any job naming it must declare a main-only
  Tier-B environment); Guard 7 adds G7c, G7d and G7e.
- **The 2026-09-30 entry's "structural fix is a narrower Doppler source" sentence stays as written.** It
  records the deferral as it was decided; the dated marker that it is now adopted lands with the switch.
  *(Marker, 2026-10-03, #9321: it is now adopted. The marker sits inline on that sentence in the 2026-09-30
  entry, and the 2026-10-03 entry below lists what it supersedes.)*
- No other decision's status changes here.

Plan: `knowledge-base/project/plans/archive/20261013-062704-2026-10-01-security-scoped-doppler-source-for-app-token-release-jobs-plan.md`.

### 2026-10-02 (#8211): `RESEND_API_KEY` is Tier A

- **D1 census, one line.** The repo secret `RESEND_API_KEY` is **Tier A**: it can send a notification
  email through `./.github/actions/notify-ops-email` and nothing else. It reads no other tier, writes
  no infrastructure and reaches no third-party installation, so its disclosure is bounded to spam from
  the ops sender. The census previously named it nowhere; it is already bound by Tier A and Tier B
  jobs (`apply-git-data-root-key.yml`, `infra-validation.yml`).
- **Consequence for the cutover workflow.** `git-data-cutover.yml` gains a `notify-failure` job with
  **no `environment:`** that binds only this secret (plus the job's own `GITHUB_TOKEN` with
  `issues: write`). It never holds a `prd` or git-data credential; the census suite pins that
  (Guard 2 rows 4 and 5 in the #8211 plan). No other decision's status changes here.

Plan: `knowledge-base/project/plans/archive/20261003-090828-2026-10-02-feat-git-data-cutover-residual-real-mode-gaps-plan.md`.

### 2026-10-03 (#9321): D11 — the switch; the release jobs read the narrow source

The second of the two D11 changes. The composite `mint-infra-app-token` reads the App id and key from
`soleur-infra-app/prd` by default, the two release jobs pass `DOPPLER_TOKEN_INFRA_APP`, and the third
caller keeps its source through one explicit, validated input. D11's text is amended in place (what
was built, the Ordering-with-D10 note, the landing order) and D11 moves to `adopting`.

- **As built:** D11's "As built (2026-10-03)" paragraph is the single statement of the composite input,
  the two release callers, the explicit third caller and census row G7f with the per-suite
  `no-broad-tier-b` rows; this entry does not restate it.
- **Statements this amendment supersedes** (each also carries an inline dated marker at its own site), all of
  which named the broad token as the release jobs' composite source. In the 2026-09-30 inngest-release re-tier
  entry: "mint the `soleur-infra` App token from `soleur-infra-privileged/prd`"; "G1b/G1c pick up both jobs
  through their reference to `secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED`"; and the Exposure bullet ("both jobs hold
  `DOPPLER_TOKEN_INFRA_PRIVILEGED`" and its closing sentence that the narrower source is a recorded deferral).
  The two jobs now hold only the narrow token, G1b/G1c pick them up through `DOPPLER_TOKEN_INFRA_APP` (an
  `ENV_SECRETS` member), and the deferral is adopted here. In the 2026-10-01 first-change entry above:
  "dormant", "the first of two changes", and the sentence that the dated marker lands with the switch. In D11:
  "Today both jobs are handed `DOPPLER_TOKEN_INFRA_PRIVILEGED`" (it describes the state before this change).
  The 2026-10-01 marketplace-verify entry's statement that its token comes from the composite stays true:
  that caller names the broad project explicitly.
- **Unchanged:** the App's own grant, the second copy of the App key and its rotation order, the boundary
  statement (least privilege by reference under a main-only policy), and the loader.
- D11 moves to `adopting`; no other decision's status changes here.

Plan: `knowledge-base/project/plans/archive/20261004-015859-2026-10-03-security-switch-app-token-release-jobs-to-infra-app-doppler-token-plan.md`.

### 2026-10-04 (#9377): D2 — a dispatched, read-only escrow diagnostic joins `infra-privileged`

`.github/workflows/web-host-escrow-diagnose.yml` is dispatch-only, `permissions: contents: read`, with one job on
`infra-privileged`. It loads credentials through the loader with only `doppler-token-infra-privileged` and runs
`scripts/web-host-escrow-preflight.sh`, so an agent can ask whether web-host escrow is ready before it starts a
birth, with no human step. It lists Doppler secret NAMES, writes a scrubbed verdict to the job summary and, with the run
context (commit, dispatcher, UTC time), to the run log, and changes nothing. A green run is necessary, not sufficient: names cannot tell a bucket-scoped R2 pair from web-1's pair
pasted under new names.

- **Where its token comes from.** No environment secret on `infra-privileged` reads both Doppler configs the check lists
  (`prd` and `prd_workspaces_luks_web`): `DOPPLER_TOKEN_INFRA_PRIVILEGED` reads only the carrier project, and
  `DOPPLER_TOKEN_INFRA_APP` only the App project. The working route is the loader's Tier-B export of `DOPPLER_TOKEN_TF` (the
  workplace personal token, held in the carrier project) as `TF_VAR_doppler_token_tf`. Nothing is minted. The preflight's own
  fallback, a read of `DOPPLER_TOKEN_TF` from `soleur/prd_terraform`, is dead since step O10 evicted that name. Not verifiable
  before the first dispatch: that step O2 seeded the carrier with the token, and that the O13 rotation left a valid value
  there. A loader failure with no summary, a NO TOKEN verdict or an UNREADABLE one is how that shows.
- **The residual, at full strength.** (a) The job holds the workplace personal token, which reads and writes every Doppler
  project, and the whole Tier-B set the loader exports beside it. "Read-only" is a property of the workflow's steps, not of the
  token. (b) Anyone who can merge to `main` can change what this no-reviewer job does, and no ruleset on this repository requires a
  pull-request review or a code-owner approval today (the CODEOWNERS header calls enforcement an admin follow-up). The bound is
  the main-only branch policy, which this ADR itself calls nominal until residual R1 closes. (c) Anyone with repository write
  access can dispatch the job, as they can every other workflow on this environment (all nine others carry
  `workflow_dispatch`), and can re-run any retained run of it for 30 days: GitHub re-runs a run at its original commit, so the
  `main` policy passes and today's Tier-B secrets run whatever step text existed then, including a leaky intermediate version
  that was merged and later reverted. There is no `concurrency:` group, so a burst of dispatches costs runner minutes and
  Doppler read calls on the one workplace token the apply jobs also use; it fails closed. (d) `::add-mask::` does not apply
  inside the job summary, and summaries on a public repository are world-readable, so the explicit token-shape redaction and
  the output prefix filter in the step are the only controls there; the full checker output, redacted only by the two `sed`
  expressions, also goes to the public run log. The step also drops every exported variable and exported function with a valid
  name but a short allowlist before the check runs; that is hygiene against accidental inheritance, not a boundary (the parent
  step shell keeps its environment readable at `/proc/$PPID/environ`, and a readonly exported variable such as `SHELLOPTS`
  survives the unset). The suite's command allow-list is consistency, not integrity: one pull request can change the workflow
  and the suite together, and no review is required to merge it.
- **Reconciliation with D11's rejected alternative.** D11 rejected "a `main`-dispatched workflow that does the copy, mint and
  store (it would need `DOPPLER_TOKEN_TF`-class authority in a job any `main` writer can trigger, re-creating the reach D11
  removes)". D11 removed that reach from the two release jobs. `infra-privileged` already hosts jobs that hold it (apply-on-merge,
  the drift check, the dispatched forget and teardown); this job is one more consumer of the same class and adds no new reach,
  and dispatchability is not new either (the residual above). It is accepted because the alternative is a person reading a
  stale runbook command.
- **Deferred, by decision, with its trigger.** A narrower credential (a D11-style project that holds only a names-read token) is
  tracked by #9461 and stays open for the birth and replace jobs. A scheduled or Inngest-dispatched escrow check is not built:
  the drift check has no `schedule:` trigger either (an Inngest function dispatches it), so a scheduled run would need a TypeScript
  function, an allowlist entry and a monitor, for early warning of drift between births only. Revisit it when births become
  frequent, or when escrow drift is observed between two births.
- No decision's status changes here; D2 stays `proposed`.

Plan: `knowledge-base/project/plans/archive/20261004-155440-2026-10-04-chore-web-host-escrow-readiness-diagnostic-workflow-plan.md`. Shape suite:
`plugins/soleur/test/web-host-escrow-diagnose-workflow.test.sh`.

### 2026-10-04 (#9462): D11 — `accepted` on a `main`-dispatched build run

The runbook's step-5 proof was dispatched from `main` (`build-inngest-bootstrap-image.yml`, tag `vinngest-v1.1.44`;
the build step was skipped and the mirror steps ran, i.e. `mirror_only=true`), run 37222544138. Measured on that run:
it concluded `success`; its `headSha` (`fa8bc5961f`) descends from the switch merge `bbf95a3f19` (#9453); in job
`bump-cloud-init-pin`, step `Verify DOPPLER_TOKEN_INFRA_APP present` and step `Mint soleur-infra App token` concluded
`success`; and the rendered `##[notice]app=soleur-infra` lines carry exactly one source, `source=soleur-infra-app/prd`.
The mint with the narrow token succeeded, which is what shows the token is bound to `soleur-infra-app` (runbook step 5).
The read-only `verify` stage, run on 2026-10-04, reported: the environment secret is listed, the repository level does not
list it, `soleur-infra-app/prd` holds exactly one token, `release-app-mint`, and both copies equal their sources.

- **One `verify` check read red for a bookkeeping reason, not a live one:** "the recorded slug is the live token and was
  stored". It compares the token's slug with the `TOKEN_SLUG` and `TOKEN_STORED` lines in the script's gitignored `.env`,
  which lived in the script's own directory in the worktree of the original bootstrap run, and that worktree is gone.
  Every other `verify` check passed, so the only mismatch is that missing local record. Only the next
  `--stage mint-and-store-token` re-creates it, and it does so by treating a lost `.env` as "nothing proves the live token is
  the stored one": it mints and stores a replacement, then revokes the current `release-app-mint` token, with or without
  `--rotate-token`. No such write was made here. `verify` prints `SOLEUR_BOOTSTRAP_READY_FOR_PR2` only when every check
  passes, so that run did not print it and it is not claimed here; the PR that made the switch (#9453) recorded the line
  from before it merged.
- **Not checked:** the issue's item 4 also asked for the organization-level secret listing. This agent's token cannot
  read it (HTTP 403, needs `admin:org`), so it is not claimed. GitHub resolves a same-named secret at the lowest level
  (environment over repository over organization), and the run read the narrow source, as the notice shows.
- **Not proven by this run, and unchanged:** the `mint` job's caller. Its credential steps run only when `Decide` returns
  `would-mint`; the next real auto-mint's `##[notice]app=soleur-infra` line must show `source=soleur-infra-app/prd`, and
  `source=soleur-infra-privileged/prd` there would falsify D11 for that caller. No tracker is filed: the flip criterion in
  the Statuses table already accepts the static suites for it (decided 2026-10-03).
- D11 moves to `accepted`; no other decision's status changes here.

Run: <https://github.com/jikig-ai/soleur/actions/runs/37222544138>.

### 2026-10-07 (#9372): `web-host-reboot.yml::reboot` is a new Tier-B consumer

One dated line, no status change: the dispatch-only `web-host-reboot.yml` job `reboot` consumes the Tier-B Hetzner write token through the loader behind `web-platform-infra-apply` (one soft reboot of the allow-listed web-2 server), and its `observe` job holds Better Stack read credentials only. Inventory rows: `infra-credential-tiers-8209.md` (Group 3). It retires with the rebirth workflow.

**The approval gate on this consumer is a rule, not a platform separation (measured 2026-10-07).** `web-platform-infra-apply` has a custom deployment branch policy that lists exactly `main`, a single required reviewer whose login is `deruelle` (the owner), and `prevent_self_review` false. The dispatching agent's `gh` identity is that same login, so the platform enforces only the branch (a run from another ref never starts the gated job) and does not separate dispatching from approving. The separation is the owner's explicit per-dispatch go-ahead naming the production write (`hr-menu-option-ack-not-prod-write-auth`) and the owner doing the approving; an agent never approves its own dispatch. The issue records the same property for the other gated environments. Whether destructive dispatches should be two-party (`prevent_self_review` and a distinct agent identity, a `.tf` change) is tracked on #8044 and is not decided here. A re-run of the workflow is refused by design (a `github.run_attempt` guard), so an approval is never silently reused for a second request.

### 2026-10-12 (#9372): `web-host-reboot.yml` is retired, and its Tier-B consumer with it

One dated line, no status change: the dispatch-only `web-host-reboot.yml` (jobs `reboot` and `observe`), recorded as a Tier-B consumer in the 2026-10-07 entry above, was deleted on 2026-10-12 together with the web-2 rebirth workflow (ADR-263 addendum 2026-10-12). The 2026-10-07 entry stays as the dated record. The `web-platform-infra-apply` environment and the Tier-B secrets it served are shared with live workflows and are not changed by the retirement.

### 2026-10-08 (#8767): `cutover-inngest.yml` `op=backup` is Tier B, and currently ungated

`op=backup`'s Hetzner `create_image` is a **write**, so its `HCLOUD_TOKEN` read is **Tier B**; the generation-anchor read stays Tier A (`HCLOUD_TOKEN_READONLY`). The runbook row for `cutover-inngest.yml::cutover` is split in two accordingly (a tier classification change, recorded here rather than as a new ADR, as the 2026-09-30 and 2026-10-02 entries do).

**Open gap, stated plainly.** The workflow's `environment:` expression lists arm, rollback, resume, reflush, luks-cutover and luks-rollback and not `backup`, so today the write runs on a repo-secret-reachable Doppler token with no reviewer-gated environment, and step O10 (which removes the token from `prd_terraform`) breaks `op=backup` outright. The classification is not enforced by anything yet: the tier census cannot see a script-level read. Closing it changes the workflow expression and the pinned infra suite that asserts the membership list, both under `apps/web-platform/infra/**` (merging them fires the production apply), so it is tracked as #9755, with the O10 re-plumb, and is not part of the argv-credential sweep slice that found it (#9597). An in-script ref check was considered and rejected: the dispatched ref supplies the script, so it is not a boundary.

What the same slice did change for this consumer: the token is masked before first use and shape-checked, the HTTP code is the only response data printed, and the action-error branch no longer prints the action body.

### 2026-10-10 (#9362): `apply-github-infra.yml` feeds no Terraform variable from `prd_terraform`, and a pre-apply gate checks the required checks by value

This supersedes the 2026-10-01 bullet "Pre-existing, unchanged here" for the apply path (the earlier entry is kept as written). It changes no decision's status. It also qualifies D6: "the loader's values win by construction" holds only for names that also exist in the Tier-B project, and `ACTIONS_INTEGRATION_ID`, `CODEQL_INTEGRATION_ID`, `GH_OWNER` and `GH_REPO` were never shadowed, which is why removing the injection, not shadowing it, was the fix.

- **The injection is gone.** The job's four Terraform invocations (the two imports, the plan, the apply) no longer run under
  `doppler run` over `prd_terraform` with the tf-var name transformer, and the now-unused step `DOPPLER_TOKEN` env is removed from
  those three steps. Every `infra/github/variables.tf` input has a default and every provider input arrives from the Tier-B loader, so the
  set this root needs from `prd_terraform` is empty; the only Tier-A reads left in the job are the two backend keys in
  `Extract backend credentials`. Those two reach `$GITHUB_ENV` as `K=V` lines, so the step now refuses a value that is not a
  single-line credential (a multi-line value would otherwise write further environment lines); the drift workflow's copy of the step
  has the same check. A value planted in that config can therefore no longer change `ACTIONS_INTEGRATION_ID`,
  `CODEQL_INTEGRATION_ID`, `GH_OWNER` or `GH_REPO`. An `--only-secrets` allowlist was rejected: the set is empty, and
  `knowledge-base/project/learnings/2026-03-21-doppler-tf-var-naming-alignment.md` records that it fails with the tf-var transformer.
- **O11 does not cover it.** O11 ran on 2026-10-04 and removed repo secrets and revoked two tokens; `prd_terraform` stays Tier A by D1
  because the PR plan jobs need it, so no O-step removes this path.
- **A pre-apply by-value gate.** A step between plan and apply pipes `terraform show -json tfplan` into
  `scripts/verify-ruleset-required-checks.sh`, once per ruleset, comparing the planned `{context, integration_id}` set with the committed
  canonical files. A mismatch fails the job before any write. The gate checks required-check bindings only; the destroy guard still owns
  deletes and the daily ruleset audit still owns after-the-fact drift. **Intended behaviour, not to be removed under pressure:** the
  gate has no override. A legitimate change to a required check updates the canonical file in the same reviewed PR; the
  `[skip-github-apply]` kill switch skips the whole job. A canonical-only fix matches none of the workflow's push paths, so after it
  merges the apply is re-run by `workflow_dispatch`; a re-run of the red run replays its own canonical. The two addresses are the
  only gated ones: a new ruleset resource with required checks is ungated until the workflow lists it, and retiring one of the two
  needs the workflow edited in the same PR. Enforcement, bypass actors and the target repository are outside the gate.
- **Who can plant, and the replay window.** Writing `prd_terraform` is what the gate defends against; it does not defend against a
  PR that edits the `.tf` and the canonical together (CODEOWNERS and review own that). The tree-equals-main assertion now also covers
  the gate script, its projection library and both canonicals, so a replay of a post-merge run cannot use a stale gate. A pre-merge
  apply run still replays the old workflow if re-run (GitHub allows it for 30 days); deleting those runs is the owner's call. The same assertion has a fail-closed cost: the gate's inputs are not push paths, so a `.tf` apply that is queued or running when a canonical-only or gate-only PR merges sees a diff against `origin/main` and refuses; the `.tf` change then waits for a `workflow_dispatch`. Adding them to the push paths was rejected: it would make this change itself fire an apply on merge.
- **Pins.** `tests/scripts/test-apply-github-infra-mint-shape.sh` pins both the absence of any Tier-A injection in the apply job and the gate
  (its position, its two invocations, its paths), and drives the script over plans built from a real `terraform show -json` capture. The
  script, the CLA canonical and the suite carry CODEOWNERS rows.
- **The drift detector matches the apply.** The scheduled drift workflow's `infra/github` leg runs its read-only plan with the same
  inputs as the apply (no `doppler run`, no tf-var transformer), so a planted value cannot change what the detector measures.
- **Left open, tracked in #9914.** The PR plan job (`infra-validation.yml`) still reads `prd_terraform` under the tf-var layer for the
  `infra/github` root, and the root's README still carries stale local-apply recipes. Neither can write; a planted value shows up there as a
  plan difference.
  > **Superseded 2026-12-28 (#14331):** the PR plan job now reads one name there, `HCLOUD_TOKEN_READONLY`. See the entry of that date.

### 2026-10-11 (#9454): `weakness-miner.yml::open-pr` is a fourth composite caller (narrow source, `infra-privileged`)

One dated line, no status change: the weekly digest PR is authored, pushed and armed as the `soleur-infra` App from the new `open-pr` job (narrow source `soleur-infra-app`, `DOPPLER_TOKEN_INFRA_APP`, scoped to `contents:write` + `pull_requests:write` on `soleur`; ADR-285). Read D11's "release jobs" as "unattended App-token jobs" from here (D11's text is not rewritten); census row G7f counts four callers. Inventory row: `infra-credential-tiers-8209.md` (Group 4).

### 2026-10-12 (#8209): D4 `accepted`; where D1 and D2 stand, measured

D4 flips to `accepted`. Its condition was met on 2026-09-29 and is recorded on #8209: the read-only Hetzner token's write
attempt was refused with `forbidden` (the plan's `token_readonly` is the older Hetzner wording; a differential probe with the
read/write token, which got `not_found` for the same nonexistent id, shows the permission is checked before the lookup), and the
Tier-A state pair returned `403` on a put and `200` on a get (O5b; the drift canary, run 36574141712, was green on the read-only pair).
The table's condition for D4 is those two probes, and both are recorded. D4's body also describes the removals, the App-key sentinel and the PR
plan: the removals and the sentinel are checked under D1's AC12 below, and the PR plan was not re-measured today. D4's own evidence is
thirteen days old and was not re-run today either.

Nothing else flips. Measured read-only on 2026-10-12 (names and access levels only; no value was read):

- **D1 stays `adopting`.** AC12's name limb holds: `DOPPLER_TOKEN_TF`, `HCLOUD_TOKEN`, `CF_API_TOKEN_R2` and `DOPPLER_TOKEN_GIT_DATA_ROOT` are absent
  from `soleur/prd_terraform`; `GITHUB_APP_PRIVATE_KEY` is there as the `EVICTED_SEE_ADR_241` sentinel (O10 recorded its sha256 as equal; it
  was not re-hashed today, because that reads the value), so AC12's name limb holds today and its hash limb is as O10 recorded it. AC16 is
  **not shown**. An old-value invalidation probe is recorded for `DOPPLER_TOKEN_TF` only (old token `401`, O13, 2026-10-01). For the App key
  the deletion of the old key row is recorded (2026-10-03) but the runbook's old-key probe (`GET /app` returning `401`) is not. The Hetzner
  read/write token and the R2 token were **moved, not rotated**: hash-equal copies went into Tier B (O2, O10), and the Tier-A substitutes are
  new read-only tokens. The Tier-A `403` probes in O5b and O8 test isolation, not invalidation, so nothing in the record shows the old Hetzner
  or R2 value dead. The runbook's Rotation step 4 (the read/write R2 state key, `TF_STATE_AWS_*`) is likewise unrecorded. R5 therefore stays
  OPEN.
- **D2 stays `proposed`.** G1 ([#9294](https://github.com/jikig-ai/soleur/issues/9294)) and G2 ([#9295](https://github.com/jikig-ai/soleur/issues/9295))
  are open. The G2 census (a comment on #9295) found no write-capable service token on `soleur/prd` itself (its four tokens are all `read`); across all 16 `soleur` configs there are exactly
  two write tokens, `gha-prd-terraform-write` on `prd_terraform` (the O6 mint) and `workspaces-luks-marker-write` on `prd_workspaces_luks_marker`.
  The unresolved parts are the personal-token proxy (not listed by that command) and `workspaces-luks-marker-write`, a write token a branch
  workflow can name through `DOPPLER_TOKEN_WORKSPACES_LUKS_MARKER`, on `prd_workspaces_luks_marker` rather than `prd`. G1 has not started: the
  three deploy-channel credentials are still in `soleur/prd_terraform` and at repo level, and the consumer set (34 files; a comment on
  #9294) is larger than that issue lists, including the `dispatch-web-redeploy` composite action.
- **D3 and D5–D8 were not re-measured today.** Their evidence is the dated O-steps on #8209 and the PR-time suites; they flip on the
  table's own conditions.

### 2026-10-14 (#10138): `git-data-cutover.yml::wipe` is the first Tier-B loader consumer in a mixed-tier workflow

No status change: D1 stays `adopting` and D2 stays `proposed`. The dispatch-only `wipe` job (modes `wipe_check`, `wipe`, `wipe_finish`; the owner-gated retirement of the plaintext rollback volume, ADR-239 DL-2) consumes the Tier-B Hetzner write token through the loader behind `web-platform-infra-apply`, inside a workflow whose other job and notifier hold Tier-A repo secrets (`DOPPLER_TOKEN`, `DOPPLER_TOKEN_PRD`, `DOPPLER_TOKEN_GIT_DATA_ROOT`, `RESEND_API_KEY`). It does not change the ADR-239 statement. Inventory row: `infra-credential-tiers-8209.md` (Group 4); the existing `git-data-cutover.yml::cutover` row there is not edited. The decisions cited are D1, D2, D4, D6, D8 and D9.

- **First, not second (a correction of the merged design).** The merged wipe design (`design-wipe-body-pr.md`, section 10, "ADR-241 amendment note") called this "a second Tier-B loader consumer inside a mixed-tier workflow". That count was wrong, and this entry replaces it without editing the design: `git-data-cutover.yml::cutover` only checks that `secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED` is non-empty (`precondition_8209_open`) and never calls the loader, and the other loader consumer in the design's reckoning, `web-host-reboot.yml`, was retired on 2026-10-12 (see that entry above). `wipe` is the FIRST job in this file to call `.github/actions/infra-credentials`.
- **One loader call, Tier-B arm only (V-14).** The loader runs once, after the flag re-read and before the detach marker, with `doppler-token-infra-privileged` and WITHOUT `doppler-token-legacy`. With both token inputs empty the loader exits `no_credential_source`, so the legacy arm cannot run and `outputs.source` is `tier_b` or the step fails. The detach-marker step asserts `source == 'tier_b'` BEFORE it writes `detach_attempted`, so a refusal never emits a marker.
- **The post-loader containment convention.** The loader exports the whole privileged project into `$GITHUB_ENV` (the plain and `TF_VAR_` names, `TF_STATE_AWS_*`, `DOPPLER_TOKEN_TF`). That export is D9's residual and stays a residual, contained by convention, not closed. The convention for every step after the loader that executes anything: the step begins with the xtrace refusal and then `exec env -i <allow-list> bash ...`, so the step's own shell, which holds the loader's environment, is replaced; no allow-list carries `TF_VAR_*`, `AWS_*`, `TF_STATE_AWS_*` or `DOPPLER_*`; and a credential reaches a child on STDIN (`IFS= read -r` in a `bash -c` child), never as `NAME=$value` on an `env -i` line, which is argv (the class ADR-280 ratchets). The Tier-A `DOPPLER_TOKEN` reaches a post-loader child only through that one stdin-handoff shape (the provider re-read and the read-back). `env -u` is not containment against an open-ended environment and is not used after the loader. The earlier design's blanking step for the plain `HCLOUD_TOKEN` name (W11b) was deliberately dropped (plan 4.3, CTO ruling) as false assurance, so no post-loader step blanks anything and containment is `exec env -i` per step alone: it blanked one of about forty exported names while `TF_VAR_hcloud_token`, `DOPPLER_TOKEN_TF` and the state keys remained; once every post-loader step is `exec env -i`, nothing reads the plain name.

  > **Amended 2026-12-08 (#13626):** from #13788's merge the loader does not export `DOPPLER_TOKEN_TF` to a job
  > that does not opt in; `wipe` does not, so it gets the inert stand-in. See the 2026-12-08 entry below.

- **The pre-loader reads run in a closed environment.** The identity and boot-signal reads precede the SSH bridge and the loader, and no step before them writes `$GITHUB_ENV`, so the three-flag `env -u` form the boot-signal library uses (`DOPPLER_TOKEN`, `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`) strips everything that environment can carry. This is valid only while that ordering holds; the census suites pin it.
- **The Tier-B write token is a value source in exactly two steps.** Only the detach and the delete steps read `HCLOUD_TOKEN` (from the loader's environment, handed to the helper on stdin). Every read uses `HCLOUD_TOKEN_READONLY` (D4), and there is no fall-back from the read-only token to the write token: the retired `workspaces-luks-cutover.yml` job fell back, and that behaviour is not reused.
- **One remote `uses:`, pinned by SHA.** The job's `uses:` set is `actions/checkout` (the one remote action, pinned by commit SHA), `./.github/actions/cf-tunnel-ssh-bridge` and `./.github/actions/infra-credentials`; neither local action declares a `post:` hook (`runs.using: composite`). The Doppler CLI is installed by an inline pinned step whose version and sha256 equal the loader's two literals (the `cutover` job's unpinned `DopplerHQ/cli-action` installs the latest CLI and is not used here).
- **Safeguards of the retired `workspaces-luks-cutover.yml` wipe job that this job does not carry over, recorded as accepted or deferred.** The retired job (PR #9348) is the precedent for the Hetzner calls and not for these four. (1) *The verify-run baseline* (a same-day green `workspaces-luks-verify.yml` run at or above its inventory baseline): accepted as not applicable, since that workflow verifies the workspaces volume; the replacement is the `boot_complete` evidence row of the current server plus the same-session host read before the detach. (2) *The write-capability probe* (an idempotent labels PUT before the host is touched): accepted; the first write of this job is the detach POST, which a token without write rights is refused (`wipe_detach_rejected`) with nothing changed, and the detach-gate step asserts `source == tier_b` before it writes its marker. (3) *`::stop-commands::` fencing of host-printed lines*: carried by the existing `_access_stderr`, not re-implemented: a successful host answer is matched against an anchored pattern in full and never echoed, and the stderr of a FAILED read is relayed capped, filtered and inside a `::stop-commands::` fence; the host script writes only fixed words and digits to its stderr (a no-names test pins this). (4) *The post-API live-mount re-check* (a host session after the API step): accepted as not carried, by decision of the second-reviewer gate on the review of PR #10294: the delete removes only the detached plaintext volume, which the mapper never uses; the host reads the mapper before the detach and again after it (before the delete), and the read-back after the delete confirms at the provider that the LUKS volume is still the one attached. A host session after the delete would add an ssh round trip whose only new fact is what the mapper already answered a moment earlier, so none is added; adding one is an owner choice, not a gap.
- **Approval independence is a rule, not a platform separation (D2).** The environment's sole reviewer is the owner, who is also the dispatching identity, so the platform enforces only the `main` branch policy (the 2026-10-07 entry above). The separation is the owner's per-dispatch go-ahead naming the production write and the owner doing the approving; an agent never approves its own dispatch, and the headless `pending_deployments` approval form is never valid for any wipe mode (#8044).
- **Census scope.** `tests/scripts/test-infra-privileged-tier-census.sh` derives the Tier-B job set from references to the loader (`LOADER_USES`), so `wipe` joins it by existing; the `git-data-cutover` census suites carry the per-step pins (the step order, the `exec env -i` first statement of every post-loader step, the exact `uses:` set, the single loader call and its single input). The convention above is stated here in prose so that a diff that weakens the census and the workflow together is still reviewable against this entry.
- **Left open, tracked in #10300.** A single-name carrier (a direct narrow read of only the write token by a stdin child) would shrink the whole-project export, but it is a new carrier pattern needing its own amendment and census rows; the wipe uses the loader because D3 names the loader's project as the carrier.

### 2026-10-15 (#9294): G1 — the deploy-channel trio inventory, the narrow carrier, and a census gap

Single-sourced rationale and the PR sequence: `knowledge-base/project/plans/archive/20261019-163644-2026-10-15-feat-g1-webhook-trio-tier-b-plan.md`. This amendment records measured facts and two decisions; it changes no behaviour.

- **D1 census, inventory (measured 2026-10-15 on `origin/main`).** The trio (`WEBHOOK_DEPLOY_SECRET`, `CF_ACCESS_CLIENT_ID`, `CF_ACCESS_CLIENT_SECRET`) is named by 27 files in the census (counts differ by definition and the census emitter is the authority: the 2026-10-12 case-sensitive `git grep` over `.github scripts apps/web-platform/scripts apps/web-platform/infra` returns 34 files, of which 9 are tests and 25 non-test; the census matches case-insensitively, so the lowercase Terraform variable names in `variables.tf`, `server.tf` and `hooks.json.tmpl` count, and it skips comment-only mentions, which gives 25 − 1 + 3 = 27 in the first PR-0 measurement; the review rounds widened the scanned population, and the current baseline has 112 rows over 39 files, 86 `tier-a` and 26 `sink`), in three consumer groups: **PR-2** the Terraform-fed jobs, the shared `dispatch-web-redeploy/track.sh` composite and the infra scripts and templates (70 rows, including the agent-executed skill docs and test files that hold a read shape); **PR-3** the release chain, `web-platform-release.yml` and `canary-status.yml` (6 rows); **PR-4** the inngest workflows and the followthrough probes (36 rows). The full list is `tests/scripts/trio-baseline.tsv`, derived by `bash tests/scripts/test-trio-baseline-census.sh --emit-baseline` and never hand-listed.
- **A census gap, narrowed (Guard 1a; Ruled by CTO agent, 2026-10-15, after a ten-seat review of the first PR-0 commit; the rulings are archived in `knowledge-base/project/specs/archive/20261019-163644-feat-g1-webhook-trio-tier-b-9294/cto-ruling-guard-1a.md`).** The 2026-09-30 amendment above reclassified the trio Tier B, but `TIER_B_NAMES` in `tests/scripts/test-infra-privileged-tier-census.sh` does not contain them, and that census classifies only one read shape (`doppler secrets get <name> ... prd_terraform`); a `secrets.X` read or an env passthrough is invisible to it. Adding the names there now would redden its row G1g on the live tree, so a separate suite, `tests/scripts/test-trio-baseline-census.sh`, carries the trio as a **name-reference census, a regression ratchet over where the names are written, not a proof that no job can reach the values**. It scans every file `git ls-files` returns (minus binaries by a pinned extension list, so a NUL byte never hides a file; minus documents under `knowledge-base/` and `docs/`, whose code-extension files and shebang scripts ARE scanned; and minus a structural test class, pinned in the baseline, that is never exempt under `.github/` and still needs rows for a direct-store read shape), matches the names as a token family (so `WEBHOOK_DEPLOY_SECRET_NEXT` and `TF_VAR_*` count) and pins the three stems in the baseline header. Every (file, name) needs a row; the baseline only shrinks against its merge-base copy, comparing tag, class and expiry as well as the key, and failing closed when it cannot resolve the base; a new key is admitted only through an `@allow` line already present at the merge-base, which in turn is added only in a baseline-and-ADR-only diff with an `Allow: <file> <NAME> ... Ruled by <owner>` line in this ADR (the `tier-a` expiry can likewise be moved only by a `Re-date: <date> ... Ruled by <owner>` line, and a file whose class moves from `sink` to `tier-a` because it gained a `doppler run` or `doppler secrets get|download` command needs a `Reclass: <file> <NAME> ... Ruled by <owner>` line in a diff that touches only the baseline, this ADR and that file); both lines are self-attested, because the repository rulesets carry no pull-request review rule, so the "reviewed" in those rules is an owner practice, not a mechanical gate. Rows carry a computed class: `tier-a` (expiring), `tier-b` (a workflow file proven to declare a Tier-B environment) and `sink` (a non-workflow file with no direct-store read shape, such as `variables.tf`). The trio moves into `TIER_B_NAMES` in the PRs that migrate its consumers. The `tier-a` expiry is 2026-11-30 (after the 2026-11-12 plaintext-volume date; the plan sequences G1 behind the git-data rehearsal and wipe); past it, the date is a hard failure only for a pull request that touches a `tier-a` file, the baseline or this ADR, and a non-blocking annotation on a main push, so it can never stop a tenant deploy through `ci_not_green`; re-dating needs a `Re-date: <date> ... Ruled by <owner>` line in this ADR in a baseline/ADR-only change. The final G1 PR asserts zero `tier-a`, `FALLBACK:*` and `ALIAS:*` rows rather than an empty baseline (migrated files keep naming the secret as a parameter or sink), plus the owner-run postcondition that the live Tier-A and repo-secret copies are gone. There is no permanent allowlist for readers (D8).
- **Known blind spots of the census.** It does not see reach without naming: `doppler run -c prd_terraform` whole-config injection, `secrets: inherit`, `toJSON(secrets)`, computed names, callers of self-fetching scripts, and host-side readers of `hooks.json`. Those are closed by deleting the Tier-A and repo-secret copies (a consumer that never named the trio then stops receiving the value; per consumer that is a clean error, for example a Terraform variable with no default stops with "No value for required variable", or a fall back to another credential, which the `FALLBACK:*` rows track) and by the main-only environment policy that G1b to G1d and G1h of the existing census already guard. A test-class file run under a secret-bearing job is seen only if it holds a direct-store read shape.
- Allow: .github/workflows/inngest-key-rotate.yml WEBHOOK_DEPLOY_SECRET (max-expiry 2026-11-30; #10540 key-rotation route; read by the redeploy job's single step as a repo-level Tier-A secret, expected to be bound to that job only; the tier-a row is retired or re-homed by the G1 migration, planned and tracked by #9294). Ruled by CTO agent, 2026-10-27.
- Allow: .github/workflows/inngest-key-rotate.yml CF_ACCESS_CLIENT_ID (max-expiry 2026-11-30; #10540 key-rotation route; read by the redeploy job's single step as a repo-level Tier-A secret, expected to be bound to that job only; the tier-a row is retired or re-homed by the G1 migration, planned and tracked by #9294). Ruled by CTO agent, 2026-10-27.
- Allow: .github/workflows/inngest-key-rotate.yml CF_ACCESS_CLIENT_SECRET (max-expiry 2026-11-30; #10540 key-rotation route; read by the redeploy job's single step as a repo-level Tier-A secret, expected to be bound to that job only; the tier-a row is retired or re-homed by the G1 migration, planned and tracked by #9294). Ruled by CTO agent, 2026-10-27.
- Allow: apps/web-platform/infra/inngest-key-rotate-workflow.test.sh WEBHOOK_DEPLOY_SECRET (max-expiry 2026-11-30; #10540 key-rotation route; the test asserts the redeploy job's secret set; the tier-a row is retired or re-homed by the G1 migration, planned and tracked by #9294). Ruled by CTO agent, 2026-10-27.
- Allow: apps/web-platform/infra/inngest-key-rotate-workflow.test.sh CF_ACCESS_CLIENT_ID (max-expiry 2026-11-30; #10540 key-rotation route; the test asserts the redeploy job's secret set; the tier-a row is retired or re-homed by the G1 migration, planned and tracked by #9294). Ruled by CTO agent, 2026-10-27.
- Allow: apps/web-platform/infra/inngest-key-rotate-workflow.test.sh CF_ACCESS_CLIENT_SECRET (max-expiry 2026-11-30; #10540 key-rotation route; the test asserts the redeploy job's secret set; the tier-a row is retired or re-homed by the G1 migration, planned and tracked by #9294). Ruled by CTO agent, 2026-10-27.
- Allow: .github/workflows/key-rotate.yml WEBHOOK_DEPLOY_SECRET (max-expiry 2026-11-30; #11294 non-tunnel key-rotation workflow; read by the redeploy job's single step as a repo-level Tier-A secret, expected to be bound to that job only; the tier-a row is retired or re-homed by the G1 migration, planned and tracked by #9294). Ruled by CTO agent, 2026-11-02.
- Allow: .github/workflows/key-rotate.yml CF_ACCESS_CLIENT_ID (max-expiry 2026-11-30; #11294 non-tunnel key-rotation workflow; read by the redeploy job's single step as a repo-level Tier-A secret, expected to be bound to that job only; the tier-a row is retired or re-homed by the G1 migration, planned and tracked by #9294). Ruled by CTO agent, 2026-11-02.
- Allow: .github/workflows/key-rotate.yml CF_ACCESS_CLIENT_SECRET (max-expiry 2026-11-30; #11294 non-tunnel key-rotation workflow; read by the redeploy job's single step as a repo-level Tier-A secret, expected to be bound to that job only; the tier-a row is retired or re-homed by the G1 migration, planned and tracked by #9294). Ruled by CTO agent, 2026-11-02.
- Allow: apps/web-platform/infra/key-rotate-workflow.test.sh WEBHOOK_DEPLOY_SECRET (max-expiry 2026-11-30; #11294 non-tunnel key-rotation workflow; the test asserts the redeploy job's secret set; the tier-a row is retired or re-homed by the G1 migration, planned and tracked by #9294). Ruled by CTO agent, 2026-11-02.
- Allow: apps/web-platform/infra/key-rotate-workflow.test.sh CF_ACCESS_CLIENT_ID (max-expiry 2026-11-30; #11294 non-tunnel key-rotation workflow; the test asserts the redeploy job's secret set; the tier-a row is retired or re-homed by the G1 migration, planned and tracked by #9294). Ruled by CTO agent, 2026-11-02.
- Allow: apps/web-platform/infra/key-rotate-workflow.test.sh CF_ACCESS_CLIENT_SECRET (max-expiry 2026-11-30; #11294 non-tunnel key-rotation workflow; the test asserts the redeploy job's secret set; the tier-a row is retired or re-homed by the G1 migration, planned and tracked by #9294). Ruled by CTO agent, 2026-11-02.
- Allow: scripts/key-rotate.sh CF_ACCESS_CLIENT_ID (max-expiry 2026-11-30; #11920 no-SSH vector restart lever; the script names the trio as deploy-status/webhook env keys, never values; the tier-a row is retired or re-homed by the G1 migration, planned and tracked by #9294). Ruled by CTO agent, 2026-11-05.
- Allow: scripts/key-rotate.sh CF_ACCESS_CLIENT_SECRET (max-expiry 2026-11-30; #11920 no-SSH vector restart lever; the script names the trio as deploy-status/webhook env keys, never values; the tier-a row is retired or re-homed by the G1 migration, planned and tracked by #9294). Ruled by CTO agent, 2026-11-05.
- Allow: scripts/key-rotate.sh WEBHOOK_DEPLOY_SECRET (max-expiry 2026-11-30; #11920 no-SSH vector restart lever; the script names the trio as deploy-status/webhook env keys, never values; the tier-a row is retired or re-homed by the G1 migration, planned and tracked by #9294). Ruled by CTO agent, 2026-11-05.
- Allow: scripts/cutover-inngest.sh WEBHOOK_DEPLOY_SECRET (no expiry — the row lands as sink; #9294 PR-B consumer migration renames the script's WEBHOOK_SECRET env reads to the canonical trio name, making the (file, name) key new to the census; the key is spent by the consumer-migration diff on the PR-B branch, planned and tracked by #9294). Ruled by CTO agent, 2026-11-27.
- Allow: apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh CF_ACCESS_CLIENT_ID (max-expiry 2026-11-30; #12931 zot-bridge migration; the operator-run mint writes the newly minted deploy Access client id under the canonical trio key in Doppler and GitHub, and the tier-a row is retired or re-homed by the G1 migration, planned and tracked by #9294). Ruled by CTO agent, 2026-11-28.
- Allow: apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh CF_ACCESS_CLIENT_SECRET (max-expiry 2026-11-30; #12931 zot-bridge migration; the operator-run mint writes the newly minted deploy Access client secret under the canonical trio key in Doppler and GitHub, and the tier-a row is retired or re-homed by the G1 migration, planned and tracked by #9294). Ruled by CTO agent, 2026-11-28.
- Allow: apps/web-platform/infra/cf-access-deploy-token-mint.test.sh CF_ACCESS_CLIENT_ID (max-expiry 2026-11-30; #12931 zot-bridge migration; the test asserts the mint script's canonical client-id writes, and the tier-a row is retired or re-homed by the G1 migration, planned and tracked by #9294). Ruled by CTO agent, 2026-11-28.
- Allow: apps/web-platform/infra/cf-access-deploy-token-mint.test.sh CF_ACCESS_CLIENT_SECRET (max-expiry 2026-11-30; #12931 zot-bridge migration; the test asserts the mint script's canonical client-secret writes, and the tier-a row is retired or re-homed by the G1 migration, planned and tracked by #9294). Ruled by CTO agent, 2026-11-28.
- Allow: tests/scripts/argv-bearer-sweep/02-s2a-hmac.sh CF_ACCESS_CLIENT_ID (max-expiry 2026-11-30; #13099 mechanical argv-bearer split; content naming this key moves byte-for-byte from tests/scripts/test-argv-bearer-sweep.sh into the sourced fragment, and the tier-a row is retired or re-homed by the G1 migration, planned and tracked by #9294). Ruled by CTO agent, 2026-11-28.
- Allow: tests/scripts/argv-bearer-sweep/02-s2a-hmac.sh CF_ACCESS_CLIENT_SECRET (max-expiry 2026-11-30; #13099 mechanical argv-bearer split; content naming this key moves byte-for-byte from tests/scripts/test-argv-bearer-sweep.sh into the sourced fragment, and the tier-a row is retired or re-homed by the G1 migration, planned and tracked by #9294). Ruled by CTO agent, 2026-11-28.
- Allow: tests/scripts/argv-bearer-sweep/06-s4-guard2-rows13-24.sh CF_ACCESS_CLIENT_ID (max-expiry 2026-11-30; #13099 mechanical argv-bearer split; content naming this key moves byte-for-byte from tests/scripts/test-argv-bearer-sweep.sh into the sourced fragment, and the tier-a row is retired or re-homed by the G1 migration, planned and tracked by #9294). Ruled by CTO agent, 2026-11-28.
- Allow: tests/scripts/argv-bearer-sweep/06-s4-guard2-rows13-24.sh CF_ACCESS_CLIENT_SECRET (max-expiry 2026-11-30; #13099 mechanical argv-bearer split; content naming this key moves byte-for-byte from tests/scripts/test-argv-bearer-sweep.sh into the sourced fragment, and the tier-a row is retired or re-homed by the G1 migration, planned and tracked by #9294). Ruled by CTO agent, 2026-11-28.
- Allow: tests/scripts/argv-bearer-sweep/06-s4-guard2-rows13-24.sh WEBHOOK_DEPLOY_SECRET (max-expiry 2026-11-30; #13099 mechanical argv-bearer split; content naming this key moves byte-for-byte from tests/scripts/test-argv-bearer-sweep.sh into the sourced fragment, and the tier-a row is retired or re-homed by the G1 migration, planned and tracked by #9294). Ruled by CTO agent, 2026-11-28.
- **G1b: a branch-to-root chain D1 never classified.** `DEPLOY_SSH_PRIVATE_KEY` (`tls_private_key.ci_ssh`, also in Tier-A-readable state) and `CI_SSH_ACCESS_TOKEN_ID` / `_SECRET` (read by `.github/actions/cf-tunnel-ssh-bridge/action.yml`) are Tier A and appear nowhere in this ADR. They are a second path to root on web-1. Tracked as G1b under #9294, executed in a separate window from the webhook trio (the SSH bridge is the recovery path if a webhook rotation strands web-1), and it blocks #8609 (Ruled by CTO agent, 2026-10-12).
- **An orphan repo secret.** `CF_TUNNEL_TOKEN` is a repo-level Actions secret with no non-doc consumer in `.github`, `scripts` or `apps` (0 files, 2026-10-15), nameable from any branch. It is deleted in the final G1 step.
- **The narrow carrier (Ruled by CTO agent, 2026-10-15).** The Tier-B loader exports the whole selected Doppler project into every job bound to a Tier-B environment, so binding the unattended release, inngest and followthrough jobs to `infra-privileged` would hand them `HCLOUD_TOKEN` read/write to deliver a deploy-trigger credential. The non-Terraform consumers therefore read a narrow Tier-B project in the D11 shape: Doppler project `soleur-deploy-channel` holding only the trio, a main-only environment `deploy-channel` carrying its own read token `DOPPLER_TOKEN_DEPLOY_CHANNEL`, and a `doppler-project` loader input allowlisted to exactly two names whose narrow mode fails closed on an empty token. The Terraform-fed group keeps the trio in `soleur-infra-privileged` as the source of truth and the narrow project is a one-way copy. It is not folded into `soleur-infra-app`, whose App key has a different compromise meaning. The Access token ids live in a committed Terraform list variable, because the policy `include` is an authorization boundary that must change through a reviewed PR.
- **Host coverage (verified 2026-10-15).** The webhook secret reaches web-1 through `terraform_data.deploy_pipeline_fix`, web-2 through `terraform_data.deploy_pipeline_fix_web2`, and fresh web hosts through `cloud-init.yml` (`WEBHOOK_DEPLOY_SECRET='...' sh soleur-host-bootstrap.sh`). `cloud-init-inngest.yml` and `cloud-init-registry.yml` carry no webhook secret and no `hooks.json` (0 matches each).
- **Status.** D1 stays `adopting`. G1 closes with the final PR of the sequence, after the rotation; D2 and D10 do not flip here (G1b and #8609 remain open).

### 2026-10-15 (#10138, #8609): the separated wipe inherits the runtime-App-key residual (R1)

Appended; the 2026-10-14 entry above is not edited. No status change: D1 stays `adopting`, D2 stays `proposed`, D10 stays `adopting`. ADR-239 Amendment 2026-10-15 separates the `wipe` job from the flip chain (#8573 and #8609 no longer gate it as sequencing dependencies; the Tier-B loader seam that #8209 provided is still a runtime dependency of the `wipe` job's W8 step, and its environment secret was present on 2026-10-15). That removes a sequencing dependency, not the residual this entry records: while #8609 is open (R1 above), a holder of the soleur-ai runtime App key can rewrite deployment-branch policy (the App holds `administration:write` on `jikig-ai/soleur`, measured by #8609 on 2026-09-22 and inherited here, not re-measured), so the boundary that D2 relies on, "a Tier-B credential is delivered only to an environment whose deployment-branch policy admits `main`", is not a secret boundary against that holder for ANY Tier-B consumer, `git-data-cutover.yml::wipe` included. The `wipe` job's destructive step is additionally bounded by the owner naming the exact command and approving the environment (D2: approval independence is a rule, not a platform separation). The owner accepted the residual for the separated wipe on 2026-10-15 (recorded on #6897, comment 6188355137; the CLO attested the wording as final on 2026-10-15, A.11, comment 6196825174); that is an acceptance for one owner-named destructive dispatch, not a status change for R1. Ref #8609, #6897.

### 2026-10-20 (#9927 item 8b): the Hetzner read-only readers no longer fall back to the read/write token

Appended; D4's body and its row in the Statuses table are not edited, and D4 stays `accepted`. No status change elsewhere. This entry records that D4's end state ("Tier A loses `HCLOUD_TOKEN` outright" at O10) is now enforced in code ahead of, and independently of, any further operator step, because O5 and O10 are both done: a names-only listing of `soleur/prd_terraform` on 2026-10-20 shows `HCLOUD_TOKEN_READONLY` listed and `HCLOUD_TOKEN` absent.

- **Three readers changed.** The loader's legacy arm (`.github/actions/infra-credentials/action.yml`), the PR-plan step "Tier-A plan credentials (bounded substitutes)" in `infra-validation.yml` and the volume-id lookup in `workspaces-luks-cutover.yml::cutover` read `HCLOUD_TOKEN_READONLY` alone. Absent, empty or not a plain one-line bearer token is a named verdict (`legacy_hcloud_readonly_absent`, `legacy_hcloud_readonly_unusable`, `pr_plan_hcloud_readonly_absent`, `pr_plan_hcloud_readonly_unusable`, and the `readonly_absent` / `token_shape` refusal reasons of the lookup), never a silent downgrade.
- **The loader still exits 0 in the legacy arm and exports nothing.** Three callers (`apply-github-infra`, `apply-sentry-infra`, `web-host-escrow-diagnose`) never reference Hetzner, and the loader takes no per-caller input. Each Hetzner consumer fails closed on its own empty token. Exporting an empty `HCLOUD_TOKEN` was rejected, and the ruling stands on a corrected basis (CTO, 2026-10-22: the F6 flip clause fired because O10 landed first): no read/write Hetzner token exists in Tier A (names-only listing 2026-10-20), so a Hetzner-writing job that reaches the legacy arm cannot write from it and depends solely on its Tier-B environment secret; exporting nothing is harmless, and an empty export would still win under `--preserve-env` over a read/write value that is ever re-minted into Tier A. An earlier draft of this entry named a residual "until the owner evicts the read/write token (O10)"; that residual does not exist.
- **Enforcement.** Census G1g loses its read-only-first allowance and now also reads the config from a step `env:` (`DOPPLER_CONFIG: prd_terraform`); G1j asserts that every job calling the loader declares a Tier-B `environment:`, so the legacy arm is reachable only in the degraded state (a missing or empty environment secret, verdict `privileged_source_missing`); it does not prove that each job takes the Tier-B arm, because the loader picks the arm on whether the environment secret is set. Behavioural rows drive the loader arm, the PR-plan step and the lookup against stubs that log every Doppler call.
- **Left open.** `scripts/cutover-inngest.sh` (`_inngest_server_created_epoch`) keeps its read-only-then-read/write fallback because the census reads workflow `run:` bodies only; removal and a census row or script scan over `scripts/` are tracked in #10664. The same script's `op=backup` path (`doppler secrets get HCLOUD_TOKEN --plain`, then `create_image`, a write) is not a loader job and is invisible to the census; since O10 it refuses, so a `cutover-inngest` run cannot take a pre-snapshot recovery point. It is recorded in #10664 and #9755 and is not fixed here (CTO, 2026-10-22: it needs a reviewer-gated Tier-B environment for that op). A read/write token stored under the read-only name is undetectable here; the control is the O5 write-probe (last recorded 2026-09-29, not re-run). *(Superseded 2026-10-23, #10664 Site C: closed, see the entry below; the `op=backup` half stays open.)*

### 2026-10-23 (#10664 Site C): the generation anchor no longer falls back, and the tree is scanned

Appended; D4's body and its row in the Statuses table are not edited, and D4 stays `accepted`. No status change.

- **Site C removed.** `scripts/cutover-inngest.sh` (`_inngest_server_created_epoch`) reads `HCLOUD_TOKEN_READONLY` alone. O10 was measured done (names-only listing of `soleur/prd_terraform`, 2026-10-20: `HCLOUD_TOKEN_READONLY` listed, `HCLOUD_TOKEN` absent); the O5 write-probe was last recorded 2026-09-29 and not re-run. The fallback therefore had no live member. An absent, empty or unusable read-only token is `unreadable`, with one warning naming it. ADR-225 carries a matching dated amendment.
- **Scan.** `scripts/lint-hcloud-token-readonly-no-fallback.sh` (suite `tests/scripts/test-hcloud-token-readonly-no-fallback-scan.sh`, always-on) fails CI on any read of the bare `HCLOUD_TOKEN` through `doppler secrets get` outside test-class files and documentation (workflow files are scanned too; a drift ratchet, not an adversarial defense). Its header holds the population, the finding rule and the named blind spots, so they are not restated here.
- **One allowlisted read, expiring.** The `op=backup` read in `scripts/cutover-inngest.sh` is the single exception, keyed on its normalized text and an exact count of one, with trackers #9755 and #10664. The expiry is warning-only: a warning from 2026-11-24, expiry date 2026-12-15, and the date never turns the scan red (it deliberately has no event or diff decision, unlike the trio census, because a hard stop would block unrelated pull requests that append to this ADR). Removal together with `op=backup` is the end state; renewal is a new dated entry citing this one, never an edit of it.
- **Runtime backstop.** The bare name is absent from `prd_terraform` (names-only listing, 2026-10-20), so a re-added fallback also fails closed at runtime; the scan covers a new site plus a re-minted name.
- **Still open.** `op=backup` itself (it refuses since O10 and needs a reviewer-gated Tier-B environment, #9755), and the retention comment in `inngest-server-flip-guard.sh`, which rides the host-replace window because that file feeds `user_data`.
- **Residual.** A read/write token stored under the read-only name is undetectable by the scan; the control is the O5 write-probe (last recorded 2026-09-29, not re-run).

### 2026-10-24 (#10952; the move itself landed in #10936 on 2026-10-23): the two orphan sweeps leave the Tier-B environment set

Appended; D4's body and its row in the Statuses table are not edited, and D4 stays `accepted`. No status change.

- **What changed earlier.** `rung2-rehearsal-orphan-sweep` and `inngest-rehearsal-orphan-sweep` in `scheduled-terraform-drift.yml` left the credential loader and the `infra-privileged` environment: each holds the Hetzner Read-permission token only (`HCLOUD_TOKEN_READONLY`, no fallback to the read/write name), reached through the repository `DOPPLER_TOKEN`, and sends a failure email when a step after checkout fails. Census G1j derives its population from the workflow files, so it follows the move without an edit.
- **What this entry adds.** Each sweep first proves the token can see the pinned production volume (one GET by id, ADR-282's pin) and ends red with a named slug, a distinct email subject and no orphan listing when it cannot. It proves "this token can see the volume", never "this token is project X": a 404 is not measured to separate a deleted volume from a volume of another project, so the failure text names both. A 401 or 403 reads as a refused token. A new job, `orphan-sweeps-checkin`, posts one Sentry check-in (slug `scheduled-orphan-sweeps`, `ok` only when both sweeps succeeded) and sends an email on every slot where either sweep is not `success`; the rule is in the comment block above that job. The job holds the three Sentry ingest secrets and the mail key, `permissions: contents: read`, and no Hetzner or secret-store credential. The monitor is created unrouted under the two-PR rule; routing is #10972.
- **Residuals, stated plainly.** (1) The scratch-config issue filer failing AND Resend rejecting its email in the same run reaches no one, on a standing condition tracked by #10829 and #7233; the aggregator reads `ok` because the sweep job succeeded. (2) While the identity is unproven the orphan listing is suppressed, so during a sanctioned volume recreate (when the pin is stale) rehearsal-orphan detection is blind until the pin bump lands. (3) There is no second pinned anchor, so a deleted volume and a token of another project are not separated. (4) The sole-copy job still has no check-in (#10430). (5) `ok` means job success, not delivery. (6) If the aggregator itself never runs, nothing is sent from it. Whether Sentry reports a missed check-in for a monitor that has never checked in was not measured. (7) The two sweeps' failure emails and the aggregator email share one mail key, so a dead key silences all three at once; until the monitor is routed (#10972) the emails are not independent cover for each other.

### 2026-10-28 (#9755): `op=backup` re-plumbed to the Tier-B loader; the Hetzner allowlist retires

Appended; no status or earlier entry is edited.

- **What changed.** `op=backup` in `cutover-inngest.yml` — the op that writes a Hetzner `create_image` server snapshot with the read/write credential — was the one remaining reader of the bare name through `doppler secrets get`, the single entry the 2026-10-23 entry allowlisted. The read is removed: the arm reads the loader-exported `HCLOUD_TOKEN` job env (`${HCLOUD_TOKEN:-}`), exported by a new `if: inputs.op == 'backup'` `infra-credentials` step that passes only `doppler-token-infra-privileged` and no `doppler-token-legacy`, so a missing environment secret is the loader's `verdict=no_credential_source` refusal, never a silent Tier-A fallback (the `git-data-cutover.yml::wipe` precedent). The job's `environment:` ternary gained `inputs.op == 'backup'`, binding the op to the existing `inngest-cutover` environment (required reviewer, `main`-only deployment-branch policy) — a `create_image` with a read/write token is the same prod-write class as arm, held behind the same ack.
- **The allowlist is retired, not renewed.** With the read gone, `scripts/lint-hcloud-token-readonly-no-fallback.sh` is back to a pure zero-tolerance ratchet: every `doppler secrets get` of the bare name in a scanned file is a finding. The `ALLOW_*` constants, the match arm and count check, the expiry warning and the `HCLOUD_SCAN_TODAY` seam are deleted with it; its battery drops the allowlist-semantics rows (the reintroduced-read-is-a-finding row stays as M1) and the live expectation loses `allowlisted=`.
- **The missed deadline, stated plainly.** The 2026-10-23 entry scoped this read as "delete when op=backup is re-plumbed" ahead of O10, and O10 landed first. For the window between O10 and this change the op refused — the bare name was already absent from `prd_terraform`, so the read returned empty and the arm failed closed before any request, exactly the backstop the ratchet's header describes. The retrospective: the fail-closed shape held, but the sequencing was inverted from the plan's intent — credential re-plumbing should precede eviction, not trail it. The cost was one dead op for the window and this amendment; the post-merge dispatch is operator-run and restores the op.
- **Where it is pinned.** The op-set parity (`environment:` == arm-token ops ∪ Tier-B loader ops, with `backup ∉ arm-token`), the loader step's gating and inputs, and the arm's refusal/mask/request order are pinned by `apps/web-platform/infra/cutover-inngest-workflow.test.sh`. In the census, `env_arms` reads `==`/`!=` predicate operands as comparisons (never environment names) and an empty `||` arm as "no environment" — safe only because every ungated fallback path is separately banned (G1g prd_terraform reads, G1h state writes, and a new G1j clause: `|| ''` combined with a `doppler-token-legacy` input is red).

### 2026-11-04 (#8209): the three remaining rotations are recorded, the orphan repo secret is deleted, and residual R2 becomes a rule

Appended; no status or earlier entry is edited.

- **Rotations.** The Hetzner read/write token and `CF_API_TOKEN_R2` were rotated on 2026-11-04 (old values dead, probes and canaries in [the #8209 rotation record](https://github.com/jikig-ai/soleur/issues/8209#issuecomment-6638708947)). The read/write R2 state pair (`TF_STATE_AWS_*`) is the bucket-scoped token `r2-tf-state-rw-20261022`, minted 2026-10-22 and accepted by the owner as the rotation; it has no old value left to probe.
- **The orphan repo secret is gone.** `CF_TUNNEL_TOKEN` (repo-level Actions secret, no consumer in `.github`, `scripts` or `apps`, no environment copy) was deleted on 2026-11-04, ahead of the "final G1 step" the 2026-10-15 entry named, because nothing consumes it. The Doppler `prd_terraform` copy of the same name was not touched.
- **R2 as a rule.** Residual R2 above (web-platform state is Tier-A readable and holds other Terraform-minted secrets) is restated as a rule for new resources in ADR-320, so it stops growing. `tls_private_key.ci_ssh` (G1b, #10582) remains the known instance.

### 2026-11-04 (#8780): the admission-gate environment class — `release-publish`, and `inngest-config-signing` gains the policy

Appended; no status or earlier entry is edited. D2 stays `proposed`: residual R1 is unchanged — a `prd` repo-secret holder can still rewrite these very policies.

- **What changed.** Three publish paths admitted a `workflow_dispatch` from any ref:
  `build-inngest-config-bundle.yml` (reviewer-gated but branch-open), `reusable-release.yml`'s
  `release` job (the publish chokepoint for both callers, `web-platform-release.yml` and
  `version-bump-and-release.yml`), and `build-inngest-bootstrap-image.yml`'s `build` job. A
  dispatch executes the *selected ref's* workflow bytes, so a YAML-side ref check is
  self-disarming; D2's deployment-branch policy — evaluated by GitHub before the job starts,
  against the run's ref — is the only control outside that blast radius, and it is now applied
  to all three via `environment:` declarations. (Amended at review: the POLICY is outside the
  ref's bytes, but the `environment:` BINDING is inside them — residual (3) below.)
- **The admission-gate environment class.** `release-publish`
  (`apps/web-platform/infra/release-publish-environment.tf`) is a fifth
  `github_repository_environment` in the web-platform root — reviewer-less by design (the
  publish jobs are unattended; a required reviewer would deadlock them, the same reasoning D2
  records for `infra-privileged`) and carrying **no** Tier-B secret and no environment secret
  at all. It is an admission gate, not a credential carrier: `infra-privileged` as its
  environment was rejected, because declaring it would hand the publish jobs the broad
  `DOPPLER_TOKEN_INFRA_PRIVILEGED` to buy an admission property a secrets-free environment buys
  for free. The "four Tier-B environments" enumeration in D2 is annotated in place so this
  fifth member is not misread as a fifth Tier-B store.
- **`inngest-config-signing` gains the `main` policy, reviewers retained.** The reviewer gate
  stays — the human ack is what that environment exists for (`REVIEWERS_RATCHET` requires it) —
  and the branch policy is additive, the same reviewers-plus-policy shape
  `web-platform-infra-apply` already carries.
- **The mechanism.** `deployment_branch_policy { protected_branches = false;
  custom_branch_policies = true }` plus a `github_repository_environment_deployment_policy`
  with `branch_pattern = "main"` — D2's two-half construction verbatim. A non-`main` dispatch
  of a gated workflow shows as a refused environment deployment before any step runs.
- **Residuals, stated plainly.** (1) The auto-create window: a dispatch between merge and the
  targeted apply could hit a not-yet-created `release-publish` and auto-create it unprotected —
  bounded because the apply runs on merge and environments are create-or-update, so the
  unprotected state self-heals at apply; the live read-back of both environments'
  `deployment-branch-policies` is the post-merge verification. (2) R1 stands for the new
  surface exactly as for the old: these policies are rewritable by the actor R1 names.
  (3) The binding-voluntary residual (recorded 2026-11-04 at review): the `environment:`
  declaration lives in the dispatched ref's own bytes, so a ref that omits it — a stale
  branch cut before this merge, or a deliberately edited one — skips the admission check
  entirely. Because `release-publish` is secrets-free, no credential lever forces the
  declaration (contrast `infra-privileged`, where stripping it forfeits the Tier-B token).
  What the gate durably closes is therefore the UNMODIFIED non-main dispatch — #8780's
  defect class. The narrower "land bytes on `main`" bound apply-web-platform-infra.yml
  states for `infra-privileged` holds there only because its Tier-B secret FORCES the
  binding; a secrets-free env has no such lever, so this env's honest residual is "bytes
  on ANY dispatchable ref" (and stale pre-merge refs need no byte-landing at all).
  For signed artifacts the durable main-binding is the cosign
  identity regexp (`reusable-release.yml@refs/heads/main`); the UNSIGNED surface —
  `contents:write` tag/release creation and `packages:write` GHCR tag mutation via
  GITHUB_TOKEN — gets no such check and is the open residual. A server-side tag/ruleset
  control is the shape that would close it; it is not built here.
- Plan: `knowledge-base/project/plans/2026-11-04-chore-ci-infra-hygiene-batch-plan.md`.
  Ref #8780, epic #10390.

### 2026-11-13 (#12158, #9927 step D2-2): the inngest write path moves to an `inngest-cutover` environment secret

No status change (D1 `adopting`, D2 `proposed`). Per CTO rulings D1/D1b/D1c of 2026-11-06 (arm-token-replacement-design-12158).

- **A second read/write credential arrives in conforming form.** `doppler_service_token.inngest_cutover_write` (read/write on the isolated `soleur-inngest/prd`) is delivered to `cutover-inngest.yml`'s rollback and resume ops as the `inngest-cutover` **environment secret** `DOPPLER_TOKEN_INNGEST_CUTOVER_WRITE` — the D2 boundary (main-only deployment policy plus required-reviewer gate), not a repo secret. This removes the advisory-deviation class the repo-scoped arm secret carries for the write path; the arm secret itself stays until the step-4 revoke change. `inngest-cutover` is one of the four D2 environments, and the census gains an environment-scoped-name clause (G1k): the name may appear only in that workflow, only on rollback/resume-gated steps, and never in the shared Tier-B loader. D3 is not engaged (same reasoning as the ADR-282 addendum of 2026-11-05: the token is not a member of the privileged project).
- **Carrier.** The Terraform GitHub App cannot write environment secrets (the 403 recorded in `inngest-arm-write-token.tf`), so a staged `soleur:operator-bootstrap` script relays the sensitive Terraform output over stdin to `gh secret set --env`; the workflow's first credential step refuses `write_token_stale` when the secret is unset or stale — a `-replace` mints a new key and strands it, so the runbook order is replace, then re-run the relay. *(2026-12-23, #12158: the runbook order changed: dispatch again, then the relay, and replace only a token that is proven dead; `inngest-server.md`, dated note of 2026-11-13.)*
- **Revisit.** The new token is a standing read/write credential on `soleur-inngest/prd` with the same per-config blast radius as the arm token (the gain is delivery, not scope); tracker #12738 and `scripts/followthroughs/inngest-write-token-revisit-12738.sh` carry its revisit coverage from 2027-01-08.

## References

- Plan: `knowledge-base/project/plans/archive/20261013-051752-2026-09-22-feat-evict-privileged-terraform-credentials-plan.md`
  (Decision, Guard Contract, Operator Sequence, User-Brand Impact)
- Runbook: `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`
- Terraform: `apps/web-platform/infra/infra-privileged-environment.tf` (the Tier-B carriers and the
  privileged bucket), the provider auth modes in `apps/web-platform/infra/main.tf`,
  `infra/github/main.tf` and `apps/web-platform/infra/git-data-root-key/main.tf`, the `removed`
  blocks in `github-app.tf`, `doppler-write-token.tf` and `git-data-root-key/access.tf`
- Guard: `tests/scripts/test-infra-privileged-tier-census.sh`; loader
  `.github/actions/infra-credentials/action.yml`
- ADR-220 (git-data root access; its D2 custody goal is carried here, its D4 repo-secret-reach
  residual is addressed here — see its Amendment log entry dated 2026-09-22),
  ADR-130 (no programmatic bucket-scoped R2 token), ADR-168 (a mis-bound service token errors
  loudly), ADR-065 (Terraform variables exist before an IaC merge), ADR-231 (workflow byte budget),
  ADR-228 (generated operator scripts), ADR-237 (host keys are pinned; its #8209 residual is in
  scope here)

### 2026-10-23 (#9294 PR-2): `git-data-cutover.yml::cutover` joins the Tier-B loader, and the deploy token leaves state

No status change (D1 `adopting`, D2 `proposed`). Ruled by CTO agent, 2026-10-23.

- **A correction of the 2026-10-14 entry.** That entry says `cutover` "only checks" the Tier-B token and never calls the loader, and pins "the single loader call and its single input" for the file. Both are per-job statements now: the `cutover` job has ONE loader call (id `tiered_creds`, modes flip, rollback and redeploy only, with BOTH token inputs, the legacy one being the loud-failure verifier), and the `wipe` job keeps its own. `proof` and `unfreeze` never load it (they dispatch no redeploy, so a revoked Tier-B token must not stop an unfreeze).
- **Why.** The same-version redeploy (and the finalizer's unwind of a flipped store) needs the webhook HMAC key and the Cloudflare Access pair, which are Tier-B reads after #9294. A `Webhook trio preflight` step (the loader's `source` output must be `tier_b`, then `track.sh` in `TRACK_PREFLIGHT=1` mode applies its own credential checks and sends nothing) runs BEFORE the freeze and every flag write, so a missing trio is a named precondition (`precondition_trio_absent`) and never a failure discovered after production was written. A rollback whose flag-off landed and whose redeploy never confirmed (`redeploy_confirmed` marker absent) now ends `RECOVERY_FAILED` instead of "unwind complete".
- **The accepted residual.** The loader exports the whole privileged project into the job env for every later step (the plain and `TF_VAR_` names including `HCLOUD_TOKEN` read/write, `DOPPLER_TOKEN_TF`, `CF_API_TOKEN_R2`, the infra GitHub App key and `TF_STATE_AWS_*`, aliased to `AWS_*`). This job is reviewer-gated and, by a grep of its steps on 2026-10-23, no post-loader step reads those names. It is NOT contained by the `exec env -i` convention the `wipe` job follows: rewriting the steps of a roughly 1,700-line job on the certified flip path was judged the larger risk. The exposure is recorded, not closed. The follow-up is to move the job to the narrow carrier (three names) once the narrow loader mode exists (PR-1d); the pin on the job's `uses:` set (now the bridge, the loader and the notifier) is the only bounded check until then.

  > **Amended 2026-12-08 (#13626):** `cutover` does not opt in to `doppler-token-tf`, so from #13788's merge it
  > gets the inert stand-in for `DOPPLER_TOKEN_TF`, as it already does for the R2 tokens (2026-12-06 entry). The rest of this
  > residual stands. See the 2026-12-08 entry below.

- **Two Doppler CLIs in one job.** The pre-loader reads use the unpinned `DopplerHQ/cli-action`; the loader installs the pinned 3.75.3 and prepends it to `PATH`, so the flag write, the Better Stack readback and the finalizer run the pinned one.
- **The deploy Access token leaves Terraform state, forward-fix only.** `cloudflare_zero_trust_access_service_token.deploy` becomes `removed { destroy = false }`; the policy admits the committed constant `local.deploy_service_token_ids` (a `locals` value, not a variable, because a root variable is overridable through `TF_VAR_*` and the web-platform plan runs under `--name-transformer tf-var` against `prd_terraform`). The web-platform apply gains a deploy-policy gate OUTSIDE the `[ack-destroy]` sum (`tests/scripts/lib/deploy-policy-gate.sh`: an unsafe policy or a stray Access-token forget is refused, an in-place include change needs an own-line `[ack-deploy-policy]`). A targeted apply does not prune the two deleted root outputs, so their stored values may remain in state until an untargeted apply: the apply job warns when they do, and the old token is then treated as exposed and rotated first. Runbook: `cloudflare-service-token-rotation.md`.

### 2026-11-27 (#9294 PR-B): the deploy-channel consumers migrate to the narrow carrier

No status change (D1 stays `adopting`, D2 stays `proposed`). This is the consumer half of the 2026-10-15
narrow-carrier decision; PR-A (#12810, squash `9cfcc7f47`) carried the carrier itself — the `deploy-channel`
GitHub environment with its main-only deployment policy, the `soleur-deploy-channel/prd` Doppler project, the
loader's two-name `doppler-project` allowlist arm and census rows G7c2/G7i. Single-sourced rationale and the
CTO rulings: `knowledge-base/project/plans/2026-11-20-feat-deploy-trio-consumer-migration-prb-plan.md` and
`knowledge-base/project/specs/feat-one-shot-9294-deploy-trio-prb/decision-challenges.md` (D-1 through D-8).

- **Consumers migrated (measured on the PR head).** No workflow or composite action binds
  `secrets.WEBHOOK_DEPLOY_SECRET`, `secrets.CF_ACCESS_CLIENT_ID` or `secrets.CF_ACCESS_CLIENT_SECRET` anywhere —
  the Phase-9 sweep counts zero `secrets.<trio>` binds under `.github/`, and census row G1l pins that no job
  names the trio without declaring a literal Tier-B `environment:`. The non-Terraform consumers — the release
  chain (`web-platform-release.yml`, `canary-status.yml`), the inngest set (`deploy-inngest-image.yml`,
  `restart-inngest-server.yml`, `scheduled-inngest-health.yml`), `cutover-inngest.yml` (every `op` arm now
  binds a Tier-B environment: `inngest-cutover` for the reviewer-gated write ops, `deploy-channel` for the
  rest), and the two key-rotation workflows — call `.github/actions/infra-credentials` with
  `doppler-project: soleur-deploy-channel` behind `environment: deploy-channel` and read the three names as
  ordinary environment variables (`WEBHOOK_DEPLOY_SECRET` for the HMAC key — the CI spelling, with
  `WEBHOOK_SECRET` retained only by the host-side scripts `infra-config-verify.sh` and
  `verify-tunnel-ingress-origin.sh`; `CF_ACCESS_CLIENT_{ID,SECRET}` for the Access pair). The narrow arm
  fails closed on an empty token (`no_credential_source` before any Doppler call), never falls back to
  `prd_terraform`, and the loader's case dispatch refuses any third project name.
- **The Terraform-fed group reads the trio through `soleur-infra-privileged`**, per the 2026-10-15 decision
  (the privileged project is the source of truth; `soleur-deploy-channel` is a one-way copy seeded by the
  operator). `apply-deploy-pipeline-fix.yml` stays on `infra-privileged` and reads the trio as Terraform
  variables through `scripts/lib/doppler-read.sh`, a generic Doppler helper that names no trio member.
  `git-data-cutover.yml::cutover` keeps its `infra-privileged` loader call: the narrow mode now exists, but
  moving a roughly 1,700-line reviewer-gated job on the certified flip path to a second carrier mid-arc was
  out of this PR's scope, so the 2026-10-23 accepted residual (the whole-project export into that job's env)
  stands and its "move the job to the narrow carrier" follow-up remains open.
- **Census end-state.** `tests/scripts/trio-baseline.tsv` re-derives clean: 18 `tier-b` rows (the migrated
  workflow consumers), 52 `sink` rows, and a **residual of 3 `tier-a` rows, all on
  `tests/scripts/test-argv-bearer-sweep.sh`** (expiry 2026-11-30), with zero new `Allow:`/`Reclass:`/`Re-date:`
  requirements — no trio name-reference moved to Tier A. The residual is structural, not a migration
  remainder: that suite is the anti-bearer fixture monolith whose purpose is holding trio names and
  `doppler` command shapes as byte-exact test fixtures (~170 sites), and the scanner is syntactic — it
  cannot prove a fixture never executes against a real store. De-shaping it (split literals at every
  fixture site, the technique the census suite uses on itself) was scoped out of this PR: each fixture is
  byte-load-bearing to the mutation harness, the file is the one shellcheck cannot parse (#13098/#13099),
  and the change belongs in a focused PR with its own review, tracked in #13102. Past the
  2026-11-30 expiry the rows red hard on any diff touching the file, the baseline or this ADR — the fuse
  this follow-up must defuse, by de-shape or by a ruled `Re-date:` in a baseline/ADR-only change. The
  anti-vacuity floor ratchets to the realized count (619 assertions). The name census remains a where-the-names-are-written ratchet, not a
  proof that no job can reach the values; that limb still closes with the deletions below.
- **The wrapper-relay amplification of that residual, disclosed (review round, user-impact seat).**
  `scripts/lib/doppler-read.sh` invocations are invisible to the census even inside files that DO
  name the trio: the scanner's glued-suffix rule (`doppler` in `doppler-read.sh` is part of a
  hyphenated name, never an invocation head) excludes them before classification. During the
  residual window this is the accepted read limb — the wrapper reads `soleur/prd` and
  `soleur/prd_terraform`, whose trio copies the operator tail deletes. But the wrapper is also the
  permanent broker for the two SURVIVING carriers: a future `doppler-read.sh run soleur-deploy-channel prd`
  or `... soleur-infra-privileged prd` in any file bulk-reads the trio post-deletion with zero
  census visibility, and the deletion limb closes nothing there. Teaching the census to classify
  wrapper invocations by their underlying shapes was evaluated in this PR and rejected as
  mechanically impossible inside it: full visibility flips `web-platform-release.yml` rows
  tier-b -> tier-a, a regression the ratchet has no lane for, and partial visibility (counting only
  the two surviving carriers) is inconsistent with the literal-shape counting it mirrors. The ruled
  disposition: post-deletion the pinned set shrinks to the two surviving carriers and the wrapper
  gains visibility for exactly those pairs, in the same baseline/ADR-only change the operator tail
  already requires — a new file bulk-reading a surviving carrier through the wrapper then produces
  the same tier-a row the literal shape would. Until then the control is review discipline on the
  wrapper's call sites plus the environment-gating of every job that runs one.
- **D-2 scanner refinement, corrected after fix-round review.** `test-trio-baseline-census.sh` counts bulk
  Doppler exposure shapes inside files that already name the trio without exempting literal non-carrier pairs:
  branch-config inheritance can make a non-root `prd_*` config carry the root trio values, and Doppler cross-project
  secret references make a non-carrier project/config data-dependent rather than a static proof that the trio cannot be read. `doppler run`,
  `doppler secrets download`, value-bearing bare `doppler secrets` forms and `doppler secrets substitute` therefore
  count regardless of pair flags; `doppler secrets --only-names` is not counted because it omits values. A targeted
  `doppler secrets get` counts unless it uses `--raw` (suppressing recursive `${...}` reference resolution) and every
  positional name is a bare literal outside the trio family and alias stems. That residual is a name-reference
  threat-model ruling, not a claim about secret data copied under another name. Shell redirections are tokenized as
  redirections rather than command terminators, and expansion-bearing redirection targets fail closed. Residual
  `prd_terraform` bulk reads are resolved per file — targeted raw single-name reads where few names are needed,
  canonical wrappers such as `scripts/dev.sh` and `doppler-read.sh`, per-file splits for generic helpers — never by
  exempting `prd_terraform` wholesale.
- **The `inngest-soak-6178` followthrough probes are retired** (3 files deleted; `test-all.sh` and
  `grep-q-pipe-guard.test.sh` updated): their soak window closed with the cutover, and their trio reads
  would have needed re-homing for no remaining purpose.
- **Operator-reserved, post-merge** (the PR body carries the named tail slot): seeding `soleur-deploy-channel/prd`
  with the trio on both environments and the `DOPPLER_TOKEN_DEPLOY_CHANNEL` environment secret; deleting the
  Tier-A copies in `prd_terraform` and the repo-level secrets once canaries run green on
  `source=tier_b_deploy_channel`; the trio rotation itself; rotation machinery and the stale-state
  reconciliation (`terraform_data.deploy_pipeline_fix*` re-push after the copies go) remain owner steps —
  nothing in this PR touches live state, because the carrier file declares containers only.
- **G1b is untouched.** The `DEPLOY_SSH_PRIVATE_KEY` / `CI_SSH_ACCESS_TOKEN_*` chain tracked as G1b stays a
  separate window (the SSH bridge is the recovery path if a webhook rotation strands web-1) and still blocks
  #8609.
- **Status.** D1 stays `adopting`: the name limb of AC12 is unchanged (the trio is still present in
  `prd_terraform` — the deletions are the operator tail), and AC16's invalidation probes belong to the
  rotation, not this migration. G1 closes with the rotation; D2 and D10 still flip together with residual
  R1.

- Issues: #8209, #6167, #8189, #8211, #8385, #8093
- Cutover joins the Tier-B loader; deploy token leaves state (2026-10-23): #9294, #10300, #8211
- D10 (2026-09-30): #8609, #9277, #9278, #6730, #6129, #7095, #9294 (G1), #9295 (G2), #8780
- D2/D5 amendment (2026-09-30): #9262; ADR-232 (amended the same day)
- D5 apply-path note (2026-10-01): #9360, #9361, #9362
- D11 (2026-10-01, switch 2026-10-03, `accepted` 2026-10-04): #9321, #9462
- D2 note (2026-10-04): #9377, #9461
- `op=backup` tier note (2026-10-08): #8767, #9755
- Apply-path injection removed and by-value gate (2026-10-10): #9362, #9914
- D4 `accepted`; D1/D2 measured state (2026-10-12): #8209, #9294, #9295
- `git-data-cutover.yml::wipe` loader consumer (2026-10-14): #10138, #6897, #10300, #8044; ADR-239 (DL-2), ADR-280
- G1 deploy-channel trio inventory, narrow carrier and census gap (2026-10-15): #9294, #8609, #10300, #9295; D11 (the narrow-project precedent)
- Separated wipe inherits R1 (2026-10-15): #10138, #8609, #6897; ADR-239 Amendment 2026-10-15
- Deploy-channel consumers migrate to the narrow carrier (2026-11-27): #9294 PR-B, #12810 (PR-A); D11 precedent
- Deploy Access token to rotate through Cloudflare's native `/rotate` once #13756 merges; mint rows re-dated to 2027-01-31 (2026-12-09): #9294, #13756, #13805
- Native `/rotate` is the routine path; the id swap is the new-id fallback (2026-12-10): #13824, #9294, #13756, #13805
- Deploy-channel trio rotation complete and G1 closed; G1b tracked separately (2026-12-13): #9294, #10582, #8609, #13842, #13973, #13986, #14030, #14033, #14065

### 2026-12-01 (#13102): argv-bearer tier-a residual re-dated to 2026-12-15

No status change. The seven expired `tier-a` rows — three on
`tests/scripts/argv-bearer-sweep/06-s4-guard2-rows13-24.sh` and four on the
`cf-access-deploy-token-mint` script/test pair — are re-dated from 2026-11-30 to 2026-12-15.
The argv-bearer residual still lands as the focused #13102 de-shape PR; the token-mint rows
remain rotation machinery rather than migration residue. This defers only the fuse; it does not
retire any row.

Re-date: 2026-12-15 all seven expired tier-a trio-baseline rows (three argv-bearer fixture rows plus four cf-access-deploy-token-mint rows) defer to the focused #13102 de-shape PR and the rotation tail. Ruled by deruelle.

### 2026-12-02 (#9294): rotation-preparation render and census refinements

No status change. Three review-governed refinements are recorded before the rotation tail:

- **Empty-next webhook render.** The original PR-1 byte-compat expectation (empty-next renders the
  pre-existing top-level `match`) is superseded. Measured webhook v2.8.2 behavior turns a top-level HMAC
  mismatch into HTTP 500 even with `trigger-signature-soft-failures`; inside an `or`, the soft-failed arm
  evaluates false and the configured mismatch response remains HTTP 403. Every hook therefore renders a
  one-arm `or` in steady state and a primary-first two-arm `or` while `WEBHOOK_DEPLOY_SECRET_NEXT` is set.
- **Fresh-host rotation freeze.** Fresh web-host creation remains forbidden during the rotation window.
  The birth renderer therefore evaluates the empty-next shape only; `WEBHOOK_DEPLOY_SECRET_NEXT` is not
  placed in birth-frozen cloud-init user-data. Existing hosts receive dual-secret renders through the
  generation-triggered delivery paths.
- **Census reservation spend.** A finite-expiry `@allow` may spend forward into an expiry-less
  `tier-b`/`sink` row when the scanner-computed class has improved; expiry remains binding for a `tier-a`
  spend. This is a class-rule refinement only, not permission to redate a `tier-a` row.

Ruled by deruelle.

### 2026-12-06 (#13199 P3): the two account-wide R2 tokens are withheld by default

No status change. The infra-credentials loader stops handing `CF_API_TOKEN_R2_SOLEUR` and
`CF_API_TOKEN_R2` (plain and `TF_VAR_`) to every Tier-B job. A job gets the real values only when its
loader step sets `r2-account-tokens: true`, on the Tier-B arm, with both tokens present; every other
job gets an inert stand-in that passes the variable validation and the provider's token-length check
and authenticates as nobody. Three jobs opt in: `apply-web-platform-infra.yml::apply`,
`apply-deploy-pipeline-fix.yml::apply`, and the `apps/web-platform/infra` leg of
`scheduled-terraform-drift.yml::drift-check`. Census rows G8a and G8b pin that set and the one-loader-step
rule. Operating detail (input, notice states, refusals, symptom map): runbook
`infra-credential-tiers-8209.md` §R2 account tokens: withheld by default (#13199 P3).

- **Reach, stated exactly.** This removes the R2 tokens' plaintext from the environment of every Tier-B
  job except three. It narrows who *sees* them, not who can *read* them: `DOPPLER_TOKEN_INFRA_PRIVILEGED`
  still reads the whole project, and any job holding `DOPPLER_TOKEN_TF` (every Tier-B job; a personal
  token that reads every Doppler project) can still fetch them. This PR is therefore one part of the
  #13199 P3 precondition, not all of it. The remaining parts block #13199: #13623 (move both tokens into
  their own Doppler project, read only by the three jobs, after the D10/D11 precedent — necessary, not
  sufficient), #13626 (`DOPPLER_TOKEN_TF` reach) and #13627 (startup variables `BASH_ENV`/`SHELLOPTS` at
  the loader's shell launch).

  > **Superseded 2026-12-08 (#13623-B, #13626), as to reach:** from #13788's merge the R2 tokens come from
  > `soleur-r2-account-tokens/prd`, and `DOPPLER_TOKEN_TF` reaches 35 opted-in jobs, not every Tier-B job.
  > The current reach is stated in the 2026-12-08 entry below.

- **The 2026-10-23 accepted residual, superseded in part.** The #9294 PR-2 entry above lists
  `CF_API_TOKEN_R2` among the names the loader exports into `git-data-cutover.yml::cutover`. From this
  entry on, that job (not opted in) receives the stand-in for both R2 tokens; the rest of that residual
  stands as written.
- **Residual inside an opted-in job (accepted).** An opted-in job exposes both tokens to every later
  step, every third-party action and every Terraform provider or plugin run under
  `doppler run --preserve-env` through `$GITHUB_ENV` — the same residual as the App-runtime token (D10).
- **The one quiet failure (CTO dissent, recorded).** A non-opted job whose plan refreshes an R2 bucket
  fails with a 401 rather than a named refusal. The provider fails such a Read loudly, so every case is
  an error, not a silent change; the quiet case is an *advisory* untargeted plan, and today both advisory
  full-root plans of the web root (`apply-deploy-pipeline-fix`'s post-apply plan and the drift job's web
  leg) are opted in. A census row for it was rejected as false-red-prone.
- **Review hardening (CTO rulings D1-D5, 2026-12-06).** Both opt-in inputs are exactly `true` or `false`,
  refused before any `$GITHUB_ENV` write; any other Tier-B key holding an R2 value is refused
  (`r2_account_tokens_aliased`); key names are compared upper-cased, so a lower-case R2 or App-runtime
  key never reaches the generic export.
  > **Amended 2026-12-10 (#13909):** see the 2026-12-10 (#13623 R2-O4) entry.
- **No revert after the cutover.** Once any object sits in a `*_soleur` bucket, a revert of this change
  puts `CF_API_TOKEN_R2_SOLEUR` back into every Tier-B job; fix forward.
- **Provider-version note.** The stand-in's safety rests on two facts measured on cloudflare provider
  4.52.7: the R2 bucket Read turns any error into a diagnostic and never removes the resource from state,
  and the provider's `api_token` check is `^[0-9A-Za-z_-]{40,80}$`. A provider bump must re-check both
  (the loader suite's row r2.0 pins the second against the stand-in).

Ruled by the CTO agent, 2026-12-06; rulings in
`knowledge-base/project/specs/archive/20261206-183523-feat-one-shot-13199-p3-r2-token-withhold/decision-challenges.md`.

### 2026-12-07 (#9294, #13587): the D1 absence check becomes a continuous control

No status change. The one-time D1 absence check (no deploy-channel name left in `soleur/prd_terraform`) is now a
continuous twice-daily control: the job `deploy-channel-absent-check` of `.github/workflows/scheduled-terraform-drift.yml`
(#13587) lists that config's names only and files an `infra-drift` issue when a family name is present. It replaces
the PR-plan signal that #13586 removed. Its input is the `@stems` record of `tests/scripts/trio-baseline.tsv`, read at
run time, so neither the job nor its script spells a stem. Procedure: `cloudflare-service-token-rotation.md`, section
"Names-only absence check".

- **A new scheduled reader of the repository-level token.** The job is a new consumer of the repository-level
  `DOPPLER_TOKEN`, run twice daily, and it reads names only. Its main-only job gate is hygiene, not a boundary: the
  token's branch reachability is unchanged (any write-access branch can already reach it through the other steps of this
  workflow that bind it), and this job neither widens nor narrows that reach.
- **Reconciliation with the deferred scheduled check.** The 2026-10-04 (#9377) entry above deferred a scheduled or
  Inngest-dispatched check ("Deferred, by decision, with its trigger"). That deferral concerned the escrow check and a
  narrower names-read credential (#9461), which stay deferred. This job builds neither: it reads `soleur/prd_terraform`
  with the same token the drift plan step of this workflow already uses, inside a workflow Inngest already dispatches.
- **Expected first-run verdict: `clean`.** The #13587 plan measured zero family names in `soleur/prd_terraform` on
  2026-12-06 (a names-only listing of 196 names). A first run that reports `present` is a re-plant, not a baseline.

### 2026-12-07 (#13623-A): a third narrow D11 project is declared for the two R2 account tokens

No status change. `apps/web-platform/infra/r2-account-tokens-project.tf` declares the third narrow D11 project,
`soleur-r2-account-tokens`, and its `prd` environment (`doppler_project.r2_account_tokens`,
`doppler_environment.r2_account_tokens_prd`), in the same carrier shape as `infra-app-project.tf`. It is the future
home of `CF_API_TOKEN_R2_SOLEUR` and `CF_API_TOKEN_R2`, the two tokens the 2026-12-06 (#13199 P3) entry withholds by
default.

- **Nothing reads it yet.** The merge-triggered push apply creates the project empty, once that apply succeeds (both
  addresses are in the `apply` job's `-target=` list; on the free Doppler plan the create needs a free project slot,
  and until it succeeds every later push apply re-plans it and stops at `Terraform apply`). The owner copies the two
  values in (R2-O3, runbook `infra-credential-tiers-8209.md`); the loader's READ path is unchanged here and still reads
  them from `soleur-infra-privileged/prd`. The read path that repoints the loader lands in PR-B.

  > **Superseded 2026-12-08 (#13623-B):** from #13788's merge the loader reads the two tokens from this project.
  > R2-O3 is done. See the 2026-12-08 entry below.

- **No secret, token or data source in Terraform.** As for the other two narrow projects, the values are
  operator-supplied and never in tfstate, and the read token is operator-minted.
- **Guard 7 covers it.** The project joins `G7_PROJECTS` in `tests/scripts/test-infra-privileged-tier-census.sh`, so
  G7c, G7c2, G7d and G7e apply to it. A new row, G7k, requires every G7 project to resolve at least one
  `doppler_project` and one `doppler_environment`, each with `lifecycle { prevent_destroy = true }`. A pinned row in
  `plugins/soleur/test/terraform-target-parity.test.ts` requires both addresses inside the push-triggered `apply` job.
- **What this does not change.** Until PR-B merges and the tokens are removed from `soleur-infra-privileged/prd`, the
  isolation this project is for does not exist; the residuals named in the 2026-12-06 entry stay open, except #13627,
  which the same PR closes for the loader's own two steps (hardened launch shell). Its residuals, and the routes that
  hardening does not reach (values the loader exports, held by later default-shell steps; the same Tier-B token held
  by `mint-infra-app-token`), are listed in #13696, which now gates the #13199 cutover in #13627's place.

### 2026-12-08 (#13623-B, #13626): the R2 tokens are read from their own project; DOPPLER_TOKEN_TF is withheld by default

No status change. Two loader changes, both pinned by the Tier-B census. Decided 2026-12-08; both take effect only
from the merge of PR-B (#13788), so every "gets", "reads" and "reaches" below describes the tree from that merge
on, and a loader on `main` before it behaves as the 2026-12-06 entry says. This entry is the one place their
reasoning and reach are recorded; the runbook, the C4 model, the posture ledger and `variables.tf` point here.
Operating detail (inputs, notice states, refusals, symptom maps, owner steps): runbook
`infra-credential-tiers-8209.md`, §R2 account tokens and §DOPPLER_TOKEN_TF: withheld by default (#13626).

- **The R2 read path (#13623-B).** From #13788's merge, a job that sets `r2-account-tokens: true` gets `CF_API_TOKEN_R2_SOLEUR` and
  `CF_API_TOKEN_R2` from `soleur-r2-account-tokens/prd` only. The loader reads that project through the new input
  `doppler-token-r2-account-tokens`. Its value is the read service token `gha-r2-account-tokens`, held as the
  environment secret `DOPPLER_TOKEN_R2_ACCOUNT_TOKENS` on `infra-privileged` (the seventh census `ENV_SECRETS`
  member). Exactly three jobs name that secret, only on their loader step: `apply-web-platform-infra.yml::apply`,
  `apply-deploy-pipeline-fix.yml::apply`, and the `apps/web-platform/infra` leg of
  `scheduled-terraform-drift.yml::drift-check`. Census row G8e pins that set.
- **No fallback, every failure named.** There is no fallback to the broad copies. Each refusal fires before the
  generic export, so nothing is partly delivered; the verdicts are listed once, in the runbook's §R2 account tokens,
  "Refusals, by verdict". Every line of every isolated value is masked before any other use. A broad copy whose
  value differs from the isolated one gives a warning, not a refusal. The generic export skips the two R2 names for
  good.
  > **Amended 2026-12-10 (#13909):** see the 2026-12-10 (#13623 R2-O4) entry.
- **The DOPPLER_TOKEN_TF withhold (#13626).** A new input, `doppler-token-tf` (default `false`), decides which jobs
  get the real token. 35 of the 48 broad-arm loader jobs opt in: 34 with `true`, plus
  `scheduled-terraform-drift.yml::drift-check` on its `apps/web-platform/infra` leg only. Every other loader job gets
  the inert stand-in `dp.pt.tierAplaceholderNotARealToken0000000000` for both `DOPPLER_TOKEN_TF` and
  `TF_VAR_doppler_token_tf`. It is not empty, because the provider would read an empty token as unset. Its refusals are
  listed once, in the runbook's §DOPPLER_TOKEN_TF, "Refusals, by verdict". The Tier-B notice gains
  `r2_account_tokens=`, `r2_broad_copies=` and `doppler_token_tf=`; its `exported=` count drops by one.
  > **Amended 2026-12-10 (#13909):** see the 2026-12-10 (#13623 R2-O4) entry.
- **The needs criterion (CTO ruling D4).** A job needs the token if it runs a terraform plan, apply, destroy, import
  or refresh on any of the five roots with a `doppler` provider, whatever its `-target` list, or if a run step or a
  script it calls reads either name. `terraform output`, `state`, `init`, `validate` and `fmt` do not count. An
  untraced reader counts as needs. Census row G8c pins the exact opt-in map; G8d derives the needs set from the tree
  and reds on any job that needs the token without the opt-in (its unseen-instance mutant is G8f); G8g requires the
  stand-in literal to be present in every script or `run:` body that reads the token (or a file it sources). It checks
  presence, not a refusal before each read; each reader's refusal is reviewed.
- **Why withhold, not replace (CTO ruling D1).** A non-personal Doppler identity needs a paid plan: service accounts
  are Team or Enterprise only. Nor is it shown that one would narrow reach. ADR-168 measured one thing: a service
  account with a `viewer` project membership and no workplace permission could neither list nor read its project
  (workplace-level visibility was a precondition for that shape). It also states, without a probe of its own, that
  the one workplace listing permission it weighed, `all_enclave_projects`, reaches every project in the workplace,
  and that whether any workplace permission would have worked was unmeasured. Whether a narrower
  workplace permission, another project role, or per-project membership could let the provider manage
  `soleur-r2-account-tokens` (and the other managed projects) without reading every project was not measured.
  Moving the token into its own project needed a free project slot, and on 2026-12-08, when this was decided, 10 of
  10 were used. Both are deferred to
  #13790, whose first step is that measurement.
- **Reach, stated exactly (after this change and owner acts R2-O1 to R2-O3).**
  - **The R2 tokens** are readable by:
    - the three R2 jobs, through `DOPPLER_TOKEN_R2_ACCOUNT_TOKENS`;
    - any holder of `DOPPLER_TOKEN_TF`, which reads every project: the 35 opted-in jobs (the drift job on its web
      leg only) and the operator lever `scripts/lib/doppler-read.sh tfapply`;
    - any holder of `DOPPLER_TOKEN_INFRA_PRIVILEGED`, at the Doppler level. Until R2-O4 it reads the broad copies
      directly. **After R2-O4 it still has a two-hop route:** it reads `DOPPLER_TOKEN_TF` from
      `soleur-infra-privileged/prd`, and that token reads the R2 project. This route closes only with #13790. The
      holders are every broad loader job plus the holders outside the loader: the `git-data-cutover.yml::cutover`
      preflight steps, `apply-github-infra.yml::apply`'s `mint-infra-app-token` step, and the bastion jobs'
      "Require the Tier-B credential source" step;
    - workplace members.
  - **`DOPPLER_TOKEN_TF` itself** reaches 35 jobs' `$GITHUB_ENV`, and every broad-token holder at the Doppler level.
    It is still readable by any `DOPPLER_TOKEN_INFRA_PRIVILEGED` holder, because it sits in that project. Narrowing
    that is deferred to #13790.
  - **"Held only by the three jobs" is least privilege by reference** under the main-only policy, pinned by G8e.
    `infra-privileged` is bound by 35 jobs, and GitHub hands a job only the secrets its text names. It is not a
    boundary against a change merged to main.
- **The residual after R2-O4 (accepted, named).** A job that does not opt in never reads the isolated values. Once
  the broad copies are gone, its alias check has nothing to compare against, so it cannot catch a broad key that
  holds an R2 token value. R2-O4's precondition is a one-off names-only sweep that no broad key other than the two R2
  names holds an R2 value. After it, this residual is accepted.
  > **Amended 2026-12-10 (#13909):** see the 2026-12-10 (#13623 R2-O4) entry.
- **Owner acts.** R2-O3 is done: on 2026-12-08, on the owner's typed go, both values were copied into
  `soleur-r2-account-tokens/prd`, their sha256 digests match the source, and nothing was deleted (#13623 comment
  7531854906). R2-O1+O2 (mint and store the read token) is a pre-merge step, because the merge's own push-apply is
  the first opted-in run. R2-O4 (delete the broad copies) follows in its own step; #13623 stays open until then.
  #13626 closes with this change; its residual is #13790.
  > **Amended 2026-12-10 (#13909):** see the 2026-12-10 (#13623 R2-O4) entry.

Ruled by the CTO agent, 2026-12-08; rulings in
`knowledge-base/project/specs/archive/20261209-170032-feat-one-shot-13626-13623b-r2-token-read-path/decision-challenges.md`.

### 2026-12-09 (#9294): the deploy Access token is to rotate through Cloudflare's native `/rotate`

No status change. Once #13756 merges, the deploy Access service token (`github-actions-deploy`) rotates through
Cloudflare's native `POST .../access/service_tokens/{id}/rotate`; until then the two-PR id swap in the
`cloudflare-service-token-rotation` runbook is the procedure. `/rotate` keeps the token id and client id and changes
only the client secret, so `local.deploy_service_token_ids` and the deploy Access policy do not change and no
`[ack-deploy-policy]` PR is involved. The previous secret keeps working until the `previous_client_secret_expires_at`
the caller sets; omitting that field revokes it at once, which is also how a leaked secret is cut off without a new
token id. The two-PR id swap stays the fallback when a new token id is wanted.

Re-date: 2027-01-31 the four cf-access-deploy-token-mint tier-a rows (the mint script's literal `doppler secrets get` readback of CF_ACCESS_CLIENT_ID/SECRET and its test stub) are rotation machinery, not migration residue; running the rotation does not retire them, so before this date they are retired by removing those read shapes or re-dated again (tracked in #13805); the three argv-bearer rows stay with #13102. Ruled by CTO agent, 2026-12-08.

### 2026-12-10 (#13824, #9294): native `/rotate` merged; it is the routine rotation path

No status change. #13756 merged to `main` on 2026-12-10 as commit `990e3745df`, so the condition the 2026-12-09
entry set ("Once #13756 merges") is met and this entry supersedes its "until then" clause. Merging rotated
nothing: each rotation is still an owner-named `--apply`, following the runbook section "Routine rotation:
in-place `/rotate`" in `cloudflare-service-token-rotation.md`. From here:

- Routine rotation of the deploy Access service token: `cf-access-deploy-token-mint.sh --rotate-secret --expires-at
  <RFC3339Z>` (dry run, then `--apply`). The previous secret keeps working until that time.
- A leaked secret: `cf-access-deploy-token-mint.sh --rotate-secret --revoke-previous-now`, which revokes the previous
  secret at once and keeps the token id.
- The two-PR id swap in the `cloudflare-service-token-rotation` runbook is the fallback only when a new token id is
  wanted.

Running a rotation does not retire the four cf-access-deploy-token-mint tier-a census rows. They retire only when the
script's literal readback shapes (and their test stub) leave the files, before the 2027-01-31 fuse the 2026-12-09
entry set; tracked in #13805.

### 2026-12-10 (#13623 R2-O4): the broad R2 copies are deleted; a re-added one draws a run warning

No status change. Owner step R2-O4 ran on 2026-12-10, each step on the owner's typed go (#13623 comment
7589411468): `CF_API_TOKEN_R2` and `CF_API_TOKEN_R2_SOLEUR` are deleted from `soleur-infra-privileged/prd` and live
only in `soleur-r2-account-tokens/prd`. The first push apply after the delete (run 48568379728, job `apply`) printed
`r2_account_tokens=delivered r2_broad_copies=absent`.

- **Retired by #13909.** The Tier-B notice's `r2_broad_copies=` field and the `r2_broad_copy_differs` warning
  (2026-12-08 entry) described the window before the delete; both are gone.
- **What replaces them (CTO ruling; widened by ruling Q7 in #13909's review).** A Tier-B run whose broad payload
  holds a non-empty value under any key whose upper-cased name contains `CF_API_TOKEN_R2` prints a names-only
  `r2_broad_copy_present` warning, unless the run is refused earlier (alias, isolated-read refusals). It is not a
  refusal: the generic export skips every such key and the alias refusal excludes them the same way, so the loader
  never exports such a key, and it never stops a job by itself; a stem key (one whose upper-cased name contains
  `CF_API_TOKEN_R2`) that is not an R2 token can cause an
  aliased refusal of a legitimate key (rename it). The runbook's names-only sweep tags each copy `=equal:<NAME>` or
  `=differs`.
- **Residual now in force.** From #13909's merge, no Tier-B job is handed an R2 value from the broad
  project under a key whose upper-cased name contains `CF_API_TOKEN_R2` (`TF_VAR_`, `_OLD` and `_NEW` spellings
  included): the export skips it and `r2_broad_copy_present` names it. (Run 48568379728, on the previous loader,
  showed the two exact names absent after R2-O4.) A copy under a name without that stem (say `CF_R2`) is still
  exported to every job that does not opt in, which never reads the isolated value and so cannot compare, unless a
  stem key with that value is in the payload. The detection bound in force: the twice-daily
  `scheduled-terraform-drift.yml` web leg detects, by value, such a copy of a live isolated value; it does not end the
  exposure, and routing its refusal to an issue is #13912 (mechanics: the runbook's `r2_account_tokens_aliased`
  entry). A stemless key holding a value that merely contains a token
  (the token with anything added: a prefix or suffix, a trailing CR or space, a leading newline, an embedded NUL byte; the checks strip trailing newlines only) matches no value check
  either. An R2 S3 key pair derived from an account-wide R2 token matches no name and no value check, so the state
  pair must be bucket-scoped. Re-spelled copies of `GITHUB_APP_RUNTIME_DOPPLER_TOKEN` and `DOPPLER_TOKEN_TF` are
  #13921. While no copy is re-added, the remaining Doppler-level route is two-hop: `DOPPLER_TOKEN_TF`, still
  delivered to 35 jobs, can read every project (#13790); a re-added copy is directly readable by every
  `DOPPLER_TOKEN_INFRA_PRIVILEGED` holder.

### 2026-12-11 (#13102, #9294): the argv-bearer tier-a residual re-dated to 2027-01-31

No status change. The three `tier-a` rows on `tests/scripts/argv-bearer-sweep/06-s4-guard2-rows13-24.sh` (one per
deploy-channel name) would expire on 2026-12-15. At that date the deploy Access secret is mid-rotation, and the webhook
HMAC rotation (Phases A to C) and the closure entry it needs here are still ahead. The rows still resolve through the
focused #13102 de-shape PR, which edits about 170 byte-critical fixture sites and cannot land safely before then. They
move to 2027-01-31, the same fuse as the four `cf-access-deploy-token-mint` rows (#13805). This defers only the fuse; it
retires no row, and #13102 stays open.

Re-date: 2027-01-31 the three argv-bearer tier-a rows (tests/scripts/argv-bearer-sweep/06-s4-guard2-rows13-24.sh) defer to the focused #13102 de-shape PR; this defers the fuse only and retires no row. Ruled by CTO agent, 2026-12-11.

### 2026-12-12 (#13696): S5 pre-loader trust boundary, loader & `mint-infra-app-token` hardening, and `G8j` tar parity (unblocks #13199 cutover)

Appended; no status or earlier entry is edited. Per CTO rulings R1–R7 (2026-12-12, `decision-challenges.md` on `#13696`), this entry closes `#13696` and removes it as a cutover gate on `#13199`.

- **S5 3-layer pre-loader trust boundary (`G8i`, `tests/scripts/test-infra-privileged-tier-census.sh`).** Every step preceding any `./.github/actions/infra-credentials` call — and through any broad `./.github/actions/mint-infra-app-token` call (`doppler-project: soleur-infra-privileged`, covering `apply-github-infra.yml::apply[4]` `Verify required secrets present` ahead of broad mint `apply[5]`) — across all 58 loader jobs (cross-checked for exact set equality against `G1j`) is closed to:
  1. **Layer 1 (`uses:`):** exact 40-hex SHA-pinned `actions/checkout` and `hashicorp/setup-terraform` globally, plus job-scoped `./.github/actions/cf-tunnel-ssh-bridge` on `git-data-cutover.yml::wipe` (statically audited in `G8i` and paired with `bridge-run-bodies.test.sh` `B3`/`T5`/`G1` and `git-data-wipe-access.test.sh`) and `oven-sh/setup-bun` / `actions/setup-node` on `scheduled-terraform-drift.yml::heartbeat-live-reconcile` (CTO R2). The two pre-loader third-party Doppler CLI actions are removed/replaced (`cutover-inngest.yml::cutover` dropped redundant `dopplerhq/cli-action`; `git-data-cutover.yml::cutover` replaced `DopplerHQ/cli-action` with pinned inline Doppler CLI 3.75.3 tar install).
  2. **Layer 2 (`run:`):** closed `(workflow, job, step_name)` set of 27 reviewed steps across 13 jobs (bidirectional staleness enforced under `CHECK_GIT=1`), `shell` in `{None, "bash"}`, zero `GITHUB_ENV` writes, `GITHUB_PATH` limited to the two pinned Doppler CLI installs in `git-data-cutover.yml::{cutover,wipe}`, zero `sudo`, zero `/etc/ld.so.preload`, zero remote pipe-to-shell, and `npm ci --ignore-scripts` only on `heartbeat-live-reconcile`.
  3. **Layer 3 (`env:` & `defaults.run.shell`):** workflow, job, and `idx <= last_protected_idx` step `env:` blocks must be mappings carrying zero shell-launch, linker, TLS/DNS/proxy/curl/Go-debug, interpreter, `GIT_*`/`SSH_*`, or unapproved `DOPPLER_*`/`DOPPLER-*` steering keys (with per-step reviewed exceptions scoped strictly to `apply-github-infra.yml::apply::Verify required secrets present` and `git-data-cutover.yml::{cutover,wipe}`); `_G8StrLoader` rejects duplicate YAML mapping keys.
- **Repo-wide CI Doppler tar `unset TAR_OPTIONS` guard (`G8j`).** Single CI-wide owner asserting `unset TAR_OPTIONS` immediately precedes every command-position `tar` referencing Doppler across `.github/workflows/*.y*ml` and `.github/actions/**/action.y*ml` (`TAR_SITES_FLOOR = 8` live: 2 composites, 4 `scheduled-terraform-drift.yml` lockstep steps, `git-data-cutover.yml::wipe` and `git-data-cutover.yml::cutover`).
- **Loader, smoke & sibling `mint-infra-app-token` defense-in-depth.** All four composite `run:` steps (`infra-credentials` install + load, `shell-launch-smoke`, `mint-infra-app-token`) launch under byte-identical absolute `RULED_SHELL` (`/usr/bin/env -u BASH_ENV -u SHELLOPTS -u BASH_XTRACEFD -u ENV -u BASHOPTS -u PS4 -u POSIXLY_CORRECT -u GLOBIGNORE -u CDPATH -u OPENSSL_CONF -u OPENSSL_MODULES -u GCONV_PATH -u LD_PRELOAD -u LD_LIBRARY_PATH -u LD_AUDIT /usr/bin/bash --noprofile --norc -p -eo pipefail {0}`). Both `infra-credentials` `load` and `mint-infra-app-token` perform a NUL-delimited `/proc/self/environ` deny-by-default refusal (allowing exact-case `DOPPLER_TOKEN_TF_OPT_IN`/`DOPPLER_TOKEN_TF` in `infra-credentials` and `DOPPLER_TOKEN`/`DOPPLER_SOURCE`/`DOPPLER_TOKEN_TF` in `mint-infra-app-token`, refusing every other `DOPPLER_*`/`DOPPLER-*`, proxy/CA, `LD_*`, `GODEBUG`, `SSLKEYLOGFILE`, DNS/curl/OpenSSL steering key). **Dual-step coupling note:** adding any new `DOPPLER_*` secret to `soleur-infra-privileged/prd` will cause downstream loader/mint steps (`cutover-inngest.yml::cutover` `op=backup`, `apply-github-infra.yml::apply`) to fail closed with `verdict=doppler_cli_env_refused` unless reviewed and allow-listed. Install `curl` passes leading `-q --proto =https --proto-redir =https`; Arm 1 (`legacy_err_file`) reuses parameterized `new_err_file` under `${RUNNER_TEMP:?}` cleaned by the unified `EXIT` trap; `mint-infra-app-token` isolates `HOME` under `${RUNNER_TEMP:?}` before `jq` and cleans `APP_PEM_FILE` then `mint_home` on exit.
- **Non-vacuous `S.2` and `S.3` (`infra-credentials.test.sh`).** `S.2` replaces the spelled denylist with a stateful closed command allow-list (recursing into `$(...)`, `<(...)`, `>(...)`, backticks, and `trap`; pinning `doppler` sub-commands, `sed` `e`/`w`/`-f`/`-i`, and `tar` exec flags); `S.3` adds local behavioral execution (`S3.exec.*`) using real `jq` and 8 per-check deletion mutants.
- **Residuals closed by S5 or explicitly deferred (CTO R1–R4).** Body-level `PATH` reset, `mktemp -d` replacing `${RUNNER_TEMP}/doppler-cli` (`seam:dbin-exact`), and refusing `BASH_FUNC_*` in `load` (`E5` inert check) are closed structurally by S5 (`G8i`) without breaking existing seams; the 11+ repo-owned pre-loader steps stay before the loader under main branch protection plus `G8i` body invariants; `.github/workflows/apply-web-platform-infra.yml` (196 bytes below ADR-231 ceiling) is untouched; replacing `DopplerHQ/cli-action` in the 3 narrow non-loader `mint-infra-app-token` callers is tracked as non-gating follow-up issue `#14047`.

### 2026-12-13 (#9294): deploy-channel trio rotation complete (G1 closed; G1b tracked in #10582)

Appended; no status or earlier entry is edited. D1 stays `adopting`, D2 stays `proposed`, and D10 stays `adopting`: this entry closes `#9294` (gate G1 for the deploy-channel webhook trio), while G1b (`DEPLOY_SSH_PRIVATE_KEY` / `CI_SSH_ACCESS_TOKEN_*`, the separate SSH bridge chain) remains open in `#10582` and continues to gate `#8609` alongside the remaining R1 gates (G2–G4). Completed rotation evidence is recorded on `#9294` (comments `7619037844`, `7619165980`, `7651673328`, and `7672618870`); no secret or digest value is recorded here.

- **Cloudflare Access deploy service token (`github-actions-deploy`, token id `1755f023-7f9b-456b-90ca-97ce27d3420e`).**
  - Rotated on 2026-12-11 via `cf-access-deploy-token-mint.sh --rotate-secret --expires-at 2026-12-12T11:31:00Z --apply` (`verdict=ok`, `written=2` across `soleur-infra-privileged/prd` and `soleur-deploy-channel/prd`; step-4 dry-run readback confirmed `token_expires_at` unchanged at `2027-11-27T22:18:01Z`, establishing that `/rotate` does not renew token expiry).
  - Step 5 revoked the rotation token: `CF_API_TOKEN_ACCESS_ROTATE` deleted from `soleur-infra-privileged/prd` (names-only check: `absent`) and deleted in Cloudflare (`ops-9294-access-rotate-user-2026-12-11`).
  - Overlap canaries (2026-12-11): `canary-status.yml` run `48774401754` (`soleur-deploy-channel`) and `git-data-cutover.yml mode=redeploy` run `48774346663` (`soleur-infra-privileged`, environment-reviewer approved), both `success`.
  - Post-expiry canaries after `2026-12-12T11:31:00Z`: `git-data-cutover.yml mode=redeploy` run `48974567768` (`soleur-infra-privileged`, dispatched `2026-12-12T12:31:57Z`, environment-reviewer approved) and `canary-status.yml` run `48974641194` (`soleur-deploy-channel`, dispatched `2026-12-12T12:32:45Z`), both `success`.
  - Evidence classification and client-id ruling: labelled **vendor-attested, not independently probed** (the previous secret was not retained; expiry passed, both post-expiry canaries succeeded, and `CF_API_TOKEN_ACCESS_ROTATE` is confirmed absent). The client id is kept by design under `/rotate` and counts as rotated unless found leaked as a secret (Ruled by CTO agent, PR `#13973`). `#13842` closed.
- **`WEBHOOK_DEPLOY_SECRET` three-generation rotation (2026-12-12 to 2026-12-13; runbook `cloudflare-service-token-rotation.md`).**
  - **Phase 0 (retain, 2026-12-12):** old primary retained locally in `~/.local/state/soleur-rotation-9294` (`0700`/`0600`) with its fingerprint kept locally and never posted; merge freeze announced on `#9294`.
  - **Phase A (stage, generation `"1"`, 2026-12-12):** fresh 64-hex-char secret staged to `WEBHOOK_DEPLOY_SECRET_NEXT` in `soleur-infra-privileged/prd`; PR `#14030` merged (`ae8ca29ecfa5ab41c619bb397a03710138fd04d8`); `apply-deploy-pipeline-fix.yml` run `48986657427` `success` (`delivered=3/3`: `deploy_pipeline_fix`, `deploy_pipeline_fix_web2`, `infra_config_handler_bootstrap`); `apply-web-platform-infra.yml` run `48986657398` `success`; `P=A` probe on web-1: `new_key_http=200 old_key_http=200 new_key_again_http=200 random_key_http=403` (as expected).
  - **Phase B (promote, generation `"2"`, 2026-12-12–13):** pre-write fingerprint compare `equal`; `W=1..3` promoted the new secret to both primaries (`soleur-deploy-channel/prd` and `soleur-infra-privileged/prd`) and moved the old secret to `WEBHOOK_DEPLOY_SECRET_NEXT` in `soleur-infra-privileged/prd`; PR `#14033` merged (`ec3853a5f96b263bef1265c4f0abaf77a600bf30`); `apply-deploy-pipeline-fix.yml` run `49059146067` `success` (`delivered=3/3`); `apply-web-platform-infra.yml` run `49059146124` `success`; `canary-status.yml` run `49089484201` (dispatched `2026-12-13T08:52:47Z`) `success`; post-gen-2 `web-platform-release.yml` run `49075963510` (`2026-12-13T06:18:28Z`, `v0.440.0`) `deploy` + `verify-peer-deploy` (job `150962691131`, `peer 10.0.1.11 reported v0.440.0 complete`) + `live-verify` all `success`; rerun of `web-platform-release.yml` run `49059146004` (`release / release`) also `success`.
  - **Phase C (retire, generation `"3"`, 2026-12-13):** `WEBHOOK_DEPLOY_SECRET_NEXT` deleted from `soleur-infra-privileged/prd` and verified `absent` in both `soleur-infra-privileged/prd` and `soleur-deploy-channel/prd`; PR `#14065` merged (`3f18aaa775b23e733015e7abf4bee9c55373d7a6`); `apply-deploy-pipeline-fix.yml` run `49107861246` `success` (`delivered=3/3`); `apply-web-platform-infra.yml` run `49107861146` `success`; `P=C` probe on web-1 (retained key verified against `webhook-old.sha256`): `new_key_http=200 old_key_http=403 new_key_again_http=200 random_key_http=403` (as expected).
  - **Probe limits (per runbook, stated explicitly):**
    1. `deploy.soleur.ai` is pinned to web-1's private address (`tunnel.tf`), so the probe proves web-1 only; web-2's acceptance of the new key is evidenced by post-gen-2 release `49075963510`'s `verify-peer-deploy`, and web-2's rejection of the old key rests on its gen-3 `deploy_pipeline_fix_web2` delivery line in run `49107861246` alone (**not independently probed**).
    2. Cloudflare Access also returns `403` for a bad Access pair, so the old-key `403` is controlled by the before/after new-key `200` and the random-key `403` in the same run (proving the Access pair is valid and the hook enforces HMAC).
    3. `403` (not `500`) on `deploy-status` confirms the probed hook kept the HMAC arm inside an `or` with `trigger-signature-soft-failures` (matching the shared `hooks.json` render shape in `server.tf`; webhook v2.8.2 turns a top-level mismatch into `500`).
  - **Cleanup and freeze lift:** retained files (`webhook-old`, `webhook-old.sha256`) shredded (`shred -u`) and `~/.local/state/soleur-rotation-9294` removed; final observed state `retained=absent`, primaries=`dc` (`soleur-deploy-channel/prd` and `soleur-infra-privileged/prd`), `_NEXT=none`; merge freeze lifted. `#13986` closed.
- **Closure boundary and remaining trackers.** All three deploy-channel credentials are out of branch reach (Doppler `soleur-deploy-channel/prd` and `soleur-infra-privileged/prd` only; repo- and org-level Actions secrets measured absent, not continuously monitored; workflow references pinned by census row `G1l` and `soleur/prd_terraform` absence continuously checked by `deploy-channel-absent-check`) and rotated, closing `#9294`. G1b (`DEPLOY_SSH_PRIVATE_KEY` / `CI_SSH_ACCESS_TOKEN_*`) is tracked independently in `#10582` (superseding the earlier note on `#9294`) and continues to gate `#8609`. The seven `tier-a` rows in `tests/scripts/trio-baseline.tsv` remain re-dated to `2027-01-31` under `#13102` and `#13805` and are unchanged here.

### 2026-12-13 (#13199 P3): the `GIT_DATA_ROOT_STATE_*` pair becomes a Soleur-account token

Appended; no status or earlier entry is edited. Takes effect at the merge of #14068.

- `GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID` and `GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY` in
  `soleur-infra-privileged/prd` hold a bucket-scoped token on the Soleur account (Object Read & Write on
  `soleur-terraform-state-privileged` only). The legacy-account pair they replace is revoked during the
  cutover.
- No `_PREV` key and no temporary pair is stored in `prd`: the loader exports every key there to every
  Tier-B job. The temporary pairs used for the copy live only in a short-lived branch config,
  `prd_r2_move_13199`, which no CI job reads and which is deleted before the merge.
- Procedure: `knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md`.

### 2026-12-14 (#13199 P4): the `TF_STATE_AWS_*` and Tier-A `AWS_*` pairs become Soleur-account tokens

Appended; no status or earlier entry is edited. Takes effect at the merge of PR #14137, which follows the
pre-merge per-object proof (fence steps 2 to 6); the two pairs below are the Soleur-account tokens from that
merge on. The move is complete only once the receipt on #13199 is posted.

- Tier B: `TF_STATE_AWS_ACCESS_KEY_ID` / `TF_STATE_AWS_SECRET_ACCESS_KEY` in `soleur-infra-privileged/prd`
  hold a bucket-scoped token on the Soleur account (Object Read & Write on `soleur-terraform-state` only).
- Tier A: `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` in `soleur/prd_terraform` hold a bucket-scoped
  Soleur-account token (Object Read on `soleur-terraform-state` only). Tier A stays read-only (D4).
- The two legacy-account tokens they replace are revoked together at T0. `CF_API_TOKEN_R2_SOLEUR` is not
  revoked and still reaches the bucket account-wide (CTO P4-5, P4-16f). As in P3, the temporary legacy-read
  pair lives only in the branch config `prd_r2_move_13199`, deleted before the merge.
- Procedure: `knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md`.

### 2026-12-15 (#10582): G1b SSH bridge trio moved to narrow Tier B, evicted from state, rotated, and enrolled in 6-stem census

Appended; no status or earlier entry is edited. D1 stays `adopting`, D2 stays `proposed`, and D10 stays `adopting`: G1b closes the SSH bridge branch-to-root chain (`#10582`, pending Stage O-SSH-3 bastion rebake + negative probe), while `#8609` stays open until G2 (`#9295`) and the G3/G4 runtime App key closure rotation complete. No secret or raw secret digest is recorded here.

- **Narrow Tier-B container (PR-A `#14123`, `16d86911b4`; Stage O-SSH-1):** Created container-only `doppler_project.ssh_bridge` (`soleur-ssh-bridge`), `doppler_environment.ssh_bridge_prd` (`prd`, both `prevent_destroy = true`), and `main`-only GitHub Environment `ssh-bridge` (0 reviewers, `custom_branch_policies = true`, `protected_branches = false`, `branch_pattern = "main"`) in `apps/web-platform/infra/ssh-bridge-environment.tf`. Seeded `soleur-ssh-bridge/prd` and read-only `DOPPLER_TOKEN_SSH_BRIDGE` across the four Tier-B environments (`ssh-bridge`, `infra-privileged`, `web-platform-infra-apply`, `workspaces-luks-cutover`) via `g1b-ssh-trio-bootstrap.sh --stage seed`.
- **Consumer cutover & census (PR-B `#14163`, `580efdab8c`):** Cut `.github/actions/cf-tunnel-ssh-bridge/action.yml` and every caller (`apply-web-platform-infra.yml`, `apply-deploy-pipeline-fix.yml`, `git-data-cutover.yml`, `jump-dial-probe.yml`, `workspaces-luks-verify.yml`, split `workspaces-luks-cutover.yml::{preflight,cutover_dry_run,cutover_apply}`, `scheduled-terraform-drift.yml`) strictly to `soleur-ssh-bridge/prd` with zero `prd_terraform` fallback; enrolled `CI_SSH_ACCESS_TOKEN_ID`, `CI_SSH_ACCESS_TOKEN_SECRET`, and `DEPLOY_SSH_PRIVATE_KEY` in `TIER_B_NAMES` and `tests/scripts/test-infra-privileged-tier-census.sh` (`G1j-ssh`, `G8h-ssh`, `G1l`).
- **ADR-320 state eviction & dual-key overlap (PR-C `#14194`, `d14b8a332b`, apply run `49559314961`):** Forgot `cloudflare_zero_trust_access_service_token.ci_ssh` and `tls_private_key.ci_ssh` from Tier-A-readable state (`removed { destroy = false }`), destroyed Tier-A `doppler_secret.deploy_ssh_private_key`, retired `ci_ssh_token_replace` and `sync-ci-ssh-access-token.sh`, and reconciled `[old_pub, new_pub]` onto both `web-1` and `web-2` via `terraform_data.root_authorized_keys{,_web2}` while `local.jump_holder = "web-1"` (`#14049`, C2 `clear`).
- **Live rotation & Tier-A deletion (Stage O-SSH-2, 2026-12-15):**
  - Rotated CF Access token `72661962-376e-4f77-8b9a-5205d6bab3f4` in place via `cf-access-deploy-token-mint.sh --target ci-ssh --rotate-secret --expires-at 2026-12-17T14:37:17Z --apply` (`verdict=ok`, `written=1` to `soleur-ssh-bridge/prd`; `token_expires_at=2027-11-28T17:01:04Z` unchanged); temporary `soleur-ci-ssh-rotate-10582-tmp` revoked in Cloudflare and `CF_API_TOKEN_ACCESS_ROTATE` deleted from `soleur-infra-privileged/prd` (`absent`).
  - Promoted out-of-band ED25519 `new_priv` to `soleur-ssh-bridge/prd:DEPLOY_SSH_PRIVATE_KEY` via `g1b-ssh-trio-bootstrap.sh --stage promote-ssh-key` (`outcome=ok`, SHA-256 readback verified, local `new_priv` shredded, `old_priv` retained locally for O-SSH-3 negative probe).
  - Live overlap canaries passed green on `main`: `apply-web-platform-infra.yml` (`49566700881`, `target_login_ok` on both `jump`/`web-1` and `web-2`), `jump-dial-probe.yml` (`49566707720`), `workspaces-luks-verify.yml` (`49566714383`).
  - Deleted remaining Tier-A copies (`CI_SSH_ACCESS_TOKEN_ID`, `CI_SSH_ACCESS_TOKEN_SECRET`) from `soleur/prd_terraform` via `g1b-ssh-trio-bootstrap.sh --stage delete-tier-a` (`outcome=ok`; names-only verification confirmed 0 of 6 trio stems present in `soleur/prd_terraform`).
- **Stage C shrink & 6-stem trio-baseline enrollment (PR-D):** Shrunk `local.ci_ssh_public_keys` to `[new_pub]`, removed converged `removed {}` blocks and retired Stage-1 `-target=` lines, added narrow verified `tier-b` classification for `.github/actions/cf-tunnel-ssh-bridge/action.yml`, and widened `tests/scripts/trio-baseline.tsv` `@stems` to all 6 Tier-B stems (enrolling the SSH trio in twice-daily `deploy-channel-absent-check` and `sweep-followthroughs.sh`).
- Widen-stems: CI_SSH_ACCESS_TOKEN_ID,CI_SSH_ACCESS_TOKEN_SECRET,DEPLOY_SSH_PRIVATE_KEY (#10582 G1b PR-D) — Ruled by CTO agent
- Plan: `knowledge-base/project/plans/archive/20261213-231435-2026-12-13-feat-g1b-ssh-trio-tier-b-plan.md`.

### 2026-12-17 (#8609): Residual R1 closed — G3/G4 runtime App key closure rotation complete; D2 and D10 flip to `accepted`

Appended; no earlier amendment entry is edited. **D2** flips from `proposed` → `accepted`, **D10** flips from `adopting` → `accepted`, frontmatter `status:` moves from `proposed` → `adopting` (least-advanced remaining status across D1, D3, D5–D8), and **D9 Residual R1** closes. Zero secrets or raw secret digests are recorded here.

- **CTO sequencing & evidence ruling (`Ruled by CTO agent`, 2026-12-16):** Approved the consolidated single-pass R6 + R7 + R9 sequence (deferring Key A's irreversible GitHub delete until after the post-R6 release and `web-2` replace so R7's post-R6 verification held on both hosts before either delete, followed by one 1-hour Sentry watch covering `[Key A delete, Key B delete + 1h]`), direct `plan_only=false` dispatch for `web_host_replace` on `web-2`, and direct Sentry `/api/0/organizations/jikigai-eu/events/?dataset=errors` queries (with shape, `< 100` truncation, and positive-control guards) while `#14247` updates `scripts/sentry-issue.sh`.
- **Gate G1 (`#9294` + G1b `#10582`):** Closed `2026-12-13T16:57:01Z` (`#9294`, deploy-channel trio moved to `soleur-deploy-channel/prd` and rotated) and `2026-12-16T10:46:18Z` (`#10582`, SSH bridge trio moved to `soleur-ssh-bridge/prd`, evicted from state, SSH key rotated and old key rejected, bastion rebaked, `local.jump_holder` restored to `"bastion"` in `#14266` / apply `49851286309`; G1b CF Access previous secret expires `2026-12-17T14:37:17Z`, non-blocking post-expiry canary tracked separately).
- **Gate G2 (`#9295`):** Closed `2026-12-16T11:05:56Z` (refreshed Doppler Workplace > Tokens audit confirmed no branch-nameable token can write `soleur/prd`; least-privilege follow-up `#14265` filed for `workspaces-luks-marker-write`).
- **R-step 6 (evict `soleur/prd`, `2026-12-16T17:11:39Z`):** Deleted `GITHUB_APP_PRIVATE_KEY` from `soleur/prd` (operator-authorized). Verified `absent` across every `prd`/`prd_*` config in `apps/web-platform/infra/doppler-config-inventory.txt` (`prd`, `prd_cla`, `prd_ghcr`, `prd_git_data`, `prd_kb_drift_walker`, `prd_scheduled`, `prd_workspaces_luks`, `prd_workspaces_luks_marker`, `prd_workspaces_luks_web`), leaving only `soleur/prd_terraform`'s non-key `#8209` sentinel; `0` `${soleur-github-app.` cross-project refs across `soleur`; `0` `soleur` webhooks; `0` Doppler integrations reading `soleur-github-app`.
- **Gate G3 (R-step 9 closure rotation, `2026-12-16`–`2026-12-17`, all prod writes operator-authorized):**
  - Parked prior isolated Key B (born `2026-10-03T19:54:00Z`, pre-G1/G2) into `soleur-github-app/prd_retired` (`GITHUB_APP_PRIVATE_KEY_RETIRED_B`, keeping Key A in `GITHUB_APP_PRIVATE_KEY_RETIRED`).
  - Generated **Key C** (`key/5876068`, born `2026-12-16T17:16:55Z` — strictly after G1, G1b, and G2 closures), stored into `soleur-github-app/prd` (`2026-12-16T17:17:19Z`), verified read-back equality and `GET /app` `200` (`slug=soleur-ai`, `id=3261325`), shredded/deleted downloaded PEM.
  - Minted read-only **Token 2** (`web-host-github-app-read`, slug `dcdce505-9a7e-47a8-85bd-dc7e07d8adf5`, created `2026-12-16T17:17:59Z`) directly into Tier-B `soleur-infra-privileged/prd` `GITHUB_APP_RUNTIME_DOPPLER_TOKEN`; verified Token 2 reads Key C and is refused on `soleur/prd` and `soleur-github-app/prd_retired`.
  - **R3:** Merged PR `#14277` (`6a801b4a77`, `github_app_runtime_token_generation=2`); `apply-deploy-pipeline-fix.yml` run `49887470267` concluded `success` (`source=tier_b`, `github_app_runtime_token=delivered`, `25/25` files written, `/etc/default/soleur-doppler-token` `changed=true`).
  - **R4:** Post-R6/R3 release `v0.461.1` (`6a801b4a77`, run `49888134661`) deployed cleanly (`web-1` `isolated`/`ok`/`ok`, `verify-peer-deploy` confirmed `10.0.1.11` complete, Key C installations superset `4` total / `0` missing, `201` mint on `jikig-ai`, both cron probes clean with `0` Sentry `dataset=errors` errors). Subsequent live releases (`v0.461.2`, `v0.462.2`) likewise deployed `isolated`/`ok`/`ok` with `soleur/prd` empty.
  - **R5 + R5b:** Replaced `soleur-web-2` via `apply-web-platform-infra.yml` run `49906764724` (`179983042` → `181190882`, `2026-12-16T21:20:24Z`); Sentry `dataset=errors` (all 7 `github_app_key_*` stages) and Better Stack `GITHUB_APP_KEY_BOOT` both confirmed `stage=github_app_key_ok source=isolated fetch=ok present=1 vref=match probe=ok rc=0 up=1` (`2026-12-16T21:24:13Z`), Cloudflare tunnel `healthy`. Re-pinned `web-2` SSH host key in PR `#14286` (`a39f80bb30`); `apply-deploy-pipeline-fix.yml` run `49948055024` concluded `success` (`target_login_ok` on `web-1` and `web-2`, `deploy_pipeline_fix_web2` `Creation complete`).
  - **R7 + R9 retire (`2026-12-17T09:03Z`–`09:09Z`):** Deleted Key A (`key/3392063`, `2026-05-29T15:15:46Z`) at `09:03:28Z` → Key C `200`, parked Key A `401`; deleted Key B (`key/4715426`, `2026-10-03T19:54:00Z`) at `09:04:43Z` → Key C `200`, parked Key B `401`. Deleted both parked secrets from `soleur-github-app/prd_retired`, revoked Token 1 (`1977b2bc-6ab0-494d-bdfe-8e2b00f36de3`) at `09:09:05Z`, verified post-delete cron probes `0` errors (`09:08:12`–`09:14:49Z`), and re-verified K3(b) across all 5 Tier-B environments (`custom_branch_policies=true`, `branches=["main"]`).
- **Gate G4 (R-step 8, verified `2026-12-17T10:05:48Z`):**
  - 1-hour Sentry `dataset=errors` mint-failure watch (`feature:github-app op:generate-installation-token`, `2026-12-17T09:03:28Z`–`10:05:48Z`, `HTTP 200`, valid shape, `< 100` rows, positive control `host_name:soleur-web-2 stage:github_app_key_ok` `count=2`): **`0` events**.
  - App `/key_pairs` lists **1** key (`key/5876068`, born `2026-12-16T17:16:55Z`, `GET /app` `200`); `soleur-github-app/prd` lists **1** token (`web-host-github-app-read`, `dcdce505-9a7e-47a8-85bd-dc7e07d8adf5`); `prd_retired` holds `0` tokens and `0` `_RETIRED*` secrets; `soleur-github-app` holds `0` non-user members, `0` webhooks, `0` integrations.
- **Open non-R1 residuals (explicitly preserved):** `#9277` (ADR-241 R8 webhook/OAuth client secrets in `soleur/prd`), `#8610` (ADR-241 R6), `#14265` (`workspaces-luks-marker-write`), `#14247` (remaining Sentry `/events/` `dataset=errors` callers), and the post-`2026-12-17T14:37:17Z` non-blocking G1b CF Access post-expiry canary.
- **Legal closure records:** `knowledge-base/legal/audits/2026-09-30-8609-runtime-app-key-exposure-assessment.md` (2026-12-17 closure addendum), `knowledge-base/legal/breach-register.md`, `knowledge-base/legal/compliance-posture.md`, and `knowledge-base/legal/article-30-register.md` (Cross-Cutting `Secrets management` and PA-12 §(g)(3)).

### 2026-12-17 (#12158, #9927 step D2-3 PR 1): the inngest flip-read token is withheld by default and seed-capable in Tier B

Appended; no status changes and no earlier entry is edited, including the 2026-11-13 entry's sentence that D3 is not engaged for the inngest tokens. That sentence still describes the write token; this entry covers only the flip-read token, from the seed onward. No secret or raw secret digest is recorded here. This entry holds the reasoning. The runbook (`infra-credential-tiers-8209.md` §Inngest flip-read token: withheld by default (#12158)), the ADR-282 addendum of the same date, `inngest-server.md` and the C4 Tier-B loader edge carry short statements and point here. Ruled by the CTO agent, 2026-12-17; the rulings are rows of `knowledge-base/project/specs/archive/20261217-230839-feat-one-shot-12158-flip-read-tier-b/decision-challenges.md`.

- **What PR 1 changes.** `doppler_service_token.inngest_flip_read` (Doppler name `inngest-ci-flip-read`, `access = "read"` on `soleur-inngest/prd`) reads every key of that config: the Redis LUKS passphrase, the TLS key, and the Inngest signing and event keys. Today it reaches its one consumer, `apply-web-platform-infra.yml::inngest_host_replace`, as the repo secret `DOPPLER_TOKEN_INNGEST_FLIP_READ`, and any workflow on any pushed branch can resolve that secret. D2 was accepted on 2026-12-17, so D2-3 moves delivery to a key of the same name in `soleur-infra-privileged/prd`, read only through the main-only `infra-privileged` environment. PR 1 makes that copy possible to seed and changes what no job receives:
  - **The fourth withheld name.** The loader `.github/actions/infra-credentials` now withholds every key whose upper-cased name contains `INNGEST_FLIP_READ`. It does this in both export loops (the broad arm and the narrow deploy-channel arm) and in the `exporting DOPPLER_-prefixed keys` notice. Unlike DTF, no stand-in is exported. The withheld families are now the runtime App token (`GITHUB_APP_RUNTIME_DOPPLER_TOKEN`), the R2 account-token stem, `DOPPLER_TOKEN_TF` and this stem. Folding the four into one table is #14335.
  - **Opt-in.** A loader step that sets `inngest-flip-read-token: true` (default `false`, bound as `INNGEST_FLIP_READ_OPT_IN`, a name the loader's own `DOPPLER_*` environ refusal cannot match) gets exactly `DOPPLER_TOKEN_INNGEST_FLIP_READ`. It gets one plain-name line, masked first, with no `TF_VAR_` twin, on the Tier-B arm only. No job opts in in PR 1. The census map `IFR_OPTIN_EXPECTED` in `tests/scripts/test-infra-privileged-tier-census.sh` is empty, and PR 2 adds the one consumer.
  - **Verdicts.** `inngest_flip_read_token_input_invalid`, `inngest_flip_read_token_malformed`, `inngest_flip_read_token_absent` (also returned for an opt-in on the legacy or deploy-channel arm) and `inngest_flip_read_token_aliased`. Each refusal fires before the generic export. The alias check runs whether or not the job opted in. Its reference set is the value of every key whose name carries the stem, with trailing newlines stripped (CTO E1). The Tier-B notice carries a computed `inngest_flip_read_token=absent|withheld|withheld_copy|delivered`. The deploy-channel notice and the legacy-arm warning carry a fixed `inngest_flip_read_token=withheld`.
  - **Not allow-listed.** The three `/proc/self/environ` refusers of #14045 are the loader, `mint-infra-app-token` and `cf-tunnel-ssh-bridge`. None of them allow-lists the name. If the withhold breaks, the per-merge apply should turn red with `doppler_cli_env_refused` (CTO R3, F1).
  - **Terraform.** A `sensitive = true` output `inngest_flip_read_token` sits on the existing token. The value already sits in state as `.key`, so the output adds no new state exposure.
  - **The relay.** `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh` (a v2 operator script with stages `preflight`, `relay-tierb-secret` and `verify`) copies the output over stdin into the Tier-B key. The copy is owner-gated and is never a Terraform `doppler_secret` (CTO T1).
- **Seed order: withhold, then seed, then PR 2.** The withhold has to be on `main`, and in every Tier-B run that could still execute, before the key exists. If the key were seeded under the old loader, every Tier-B job would receive a LUKS-key reader. Every job that runs a refuser after the broad loader would also turn red. The relay's write stage refuses to write unless three things hold, each measured in that run. First, `origin/main`'s loader carries the stem skip in both loops. Second, no queued, in-progress, pending, waiting or requested run on `main` is at a commit that lacks the PR 1 merge. Third, the newest finished Tier-B run on `main` logged the state field (CTO D1). PR 2 opts `inngest_host_replace` in, removes the two step-level `secrets.` bindings and deletes `github_actions_secret.doppler_token_inngest_flip_read`. It starts only after a verify `equal` and an observed `withheld` state are both recorded on #12158 (CTO D16). PR 2 cannot be folded into PR 1, because the seed has to happen between the two merges (CTO R5).
- **D3 deviation, accepted until #14331 closes.** D3 keeps values minted by the web-platform root out of the Tier-B carrier, because that root's state is readable by Tier A. The seed puts one such value there. The token stays Terraform-minted (Terraform mints it; the relay only copies it), so the copy in `soleur-infra-privileged/prd` has a twin in Tier-A-readable state. The deviation ends when #14331 moves the five `soleur-inngest/prd` service tokens out of that state (CTO G3 as worded by D13).
- **State-path correction.** #12158 item 2 claimed that, after the arm revoke, this secret would be the only repo-wide read path to the LUKS, TLS and signing keys. That premise is wrong (#12158 comment, 2026-12-17; CTO G1). All five `doppler_service_token` resources on `soleur-inngest/prd`, three of them write-capable, keep `.key` in `web-platform/terraform.tfstate`. The Tier-A pair in `prd_terraform` can read that state, and `infra-validation.yml::plan` (pull_request, no environment) runs `terraform init` on the root with it. Residual R2 (D9) still covers this token. D2-3 removes the repo-wide **secret** delivery path and leaves the **state** path to #14331 (ADR-320 decision 3). D2-3's brand-risk reduction is therefore partial.
- **N5 revised.** The earlier plan to rotate the token with a standalone `-replace` after the cutover burns nothing: the new key lands in the same readable state. Rotation is folded into #14331 (rotate and evict together). Before #14331 lands, there is no standalone `-replace` of `doppler_service_token.inngest_flip_read` except as the dead-token repair in `inngest-server.md`, or for a key that is known to have left state (same repair, exception). After any key change, the Tier-B copy is stale until the relay is re-run.
- **After the seed, forward-fix only (CTO D10).** Reverting PR 1 would restore the loader that exports the whole project, and the seeded key would then reach every Tier-B job. Before any revert of PR 1, delete the Tier-B key first:

  > **Superseded 2026-12-22 (#12158 PR 2):** revert PR 2 first and confirm that the repo secret exists again; only then delete this key. With PR 2 in force, this delete blocks every Inngest host replace. See the 2026-12-22 entry.

  ```bash
  doppler secrets delete DOPPLER_TOKEN_INNGEST_FLIP_READ -p soleur-infra-privileged -c prd --yes >/dev/null
  ```

  Then confirm with a names-only read that the name is absent. A revert also deletes the relay and the runbook section. That is why this entry is the place this rule lives, and why the relay has no `unseed` stage.
- **The re-run horizon.** GitHub re-runs a run for up to 30 days, and `infra-privileged` has no reviewers. A re-run of a Tier-B run whose head predates PR 1 would run the old loader against the seeded key. For 30 days after the seed, do not re-run such a run; dispatch a fresh one from `main`. The relay's `verify` flags a post-seed run with `run_attempt > 1` on a pre-PR-1 head.
- **The one-hop residual (CTO R9).** Once the key is seeded, a holder of `DOPPLER_TOKEN_INFRA_PRIVILEGED` reaches `soleur-inngest/prd` in one hop by reading this key. Today that route takes two hops, through `DOPPLER_TOKEN_TF`. Any isolation that #13790 does for `DOPPLER_TOKEN_TF` has to move this key as well. The opt-in narrows CI delivery, not reach at the Doppler level.
- **The owner-side residual (CTO D14).** Owner processes that run `doppler run --name-transformer tf-var` over the whole Tier-B config carry a `TF_VAR_doppler_token_inngest_flip_read` copy that no Terraform variable consumes. These processes are `scripts/lib/doppler-read.sh tfapply`, `apps/web-platform/scripts/bootstrap-live-verify.sh` and the recipes in `infra/github/README.md`. This is accepted: the opt-in properties are CI-job properties, and those owner processes can already read the token. PR 1 changes no recipe.
- **The rename residual (CTO E1).** The alias check compares values, so it catches a copy under a homoglyph, zero-width or split-stem name. It does not catch a privileged Doppler writer who renames the token and leaves no key with the stem name: the reference set is then empty. That writer already holds every Tier-B value. The loader adds no refusal on key names. The relay prints names that fail `^[A-Za-z0-9_]+$` as a notice that refuses nothing, as input for #14335.
- **Recorded elsewhere.** The two-PR shape and the owner seed are on #12158. The isolation consequence for this key is on #13790. The D2-4 arm-token revoke (#12158 step 1, which silences the #12229 probe) stays owner-reserved. Plan: `knowledge-base/project/plans/archive/20261217-230839-2026-12-17-feat-flip-read-token-tier-b-seed-capable-plan.md`.

### 2026-12-22 (#12158, #9927 step D2-3 PR 2): the inngest flip-read token is read from Tier B only

Appended; no status changes. The one edit above is a dated marker on the delete command of the 2026-12-17 entry. This entry describes the state after PR 2's merge apply has logged the destroy of `github_actions_secret.doppler_token_inngest_flip_read`. Until that log line exists, the repo secret is still live. No secret or raw secret digest is recorded here. Ruled by the CTO agent, 2026-12-22 and 2026-12-23; the rulings are rows C1 to C26 of `decision-challenges.md` in the spec directory of branch `feat-one-shot-12158-flip-read-cutover-pr2`.

- **The cutover.** The owner seeded the Tier-B copy on 2026-12-22, and the relay's `verify` reported `equal` and `confirmed`. PR 2 then opted `apply-web-platform-infra.yml::inngest_host_replace` in, removed both step-level `secrets.` bindings and deleted the `github_actions_secret` block. The token resource and its sensitive output stay, because the relay copies from the output.
- **The four withheld names are unchanged; one job now opts in.** The census map `IFR_OPTIN_EXPECTED` holds that one job. Census row G8b now refuses any loader `with:` key that the loader does not declare, byte for byte, so a look-alike spelling or a typo is refused and not silently ignored.
- **Reach inside the job.** The loader writes the value to `$GITHUB_ENV`, so every later step of the job can read it, where two steps could before. This adds no real reach: the same job already holds `DOPPLER_TOKEN_TF`, which reads the same config.
- **The revert order changes.** The 2026-12-17 entry said to delete the Tier-B key before any revert of PR 1. With the cutover in force that deletion blocks every Inngest host replace. The order is now: revert PR 2, confirm that the repo secret exists again, delete the Tier-B key (owner go), then revert PR 1. Reverting PR 2 alone needs no key change, because the loader withholds the copy from every job that does not opt in; it needs a typed owner go, because it publishes a branch-readable secret again. Once the follow-up PR has dropped the secret's `-target` line, a revert must restore that line too, or the create is never planned. After the destroy, no apply or host-replace run from before PR 2's merge is re-run: an old apply creates the secret again without an ack.
- **What stays reachable.** D2-3 closes one route, the repo secret of this name. Still open to a pushed branch: the token's `.key` and those of its four siblings, and the generated values of the keys themselves (the Redis LUKS passphrase, the TLS key, the signing and event keys), all in Tier-A-readable `web-platform/terraform.tfstate` (#14331); and the read/write arm token, a repo secret until its owner-reserved revoke. Evicting the tokens from state does not evict the key values, so #14331 has to cover both. The signing and event keys are also in `soleur/prd`, which `DOPPLER_TOKEN_PRD` and every repo-secret token on a `prd_*` branch config read, `DOPPLER_TOKEN` (`prd_terraform`) included (row R1); neither #14331 nor the arm token's revoke closes that. Not branch-readable, but still a route: `DOPPLER_TOKEN_INNGEST_CUTOVER_WRITE`, behind the reviewer-gated `inngest-cutover` environment, and the tokens on the host itself.
- **What the static guards do not see.** They name every `env:` binding that reaches the job, every other step of the job, every `secrets` reference under `.github`, and every Terraform reference to the token resource or its output. They also refuse a `github_actions_*` resource that directly names a token or generated key value declared in the web root's `.tf` files with `project = doppler_project.inngest.*`; the arm secret may name only the arm token. For those siblings they do not see a value passed through `locals`, a module or another root's output, a literal project name, or a block that is not at column 0; the suite header names the other known shapes, and that list is not complete. They do not see a called script or an environment dump that overwrites, reads or publishes the value, a name built at run time, or Terraform that passes a whole remote-state `outputs` object on (C14). An empty value fails closed at the preflight.
- **The reader set of `soleur-infra-privileged/prd` (finding A6).** Recorded from code and GitHub names: the Tier-B jobs through `DOPPLER_TOKEN_INFRA_PRIVILEGED`, an environment secret on four `main`-only environments with no repo, organisation or Dependabot twin; every holder of the workplace-wide `DOPPLER_TOKEN_TF`; and owner processes under the owner's own Doppler login. The table is in `infra-credential-tiers-8209.md`, §Inngest flip-read token. The Doppler listing of the service tokens on the project's configs is an owner-gated step and is recorded on #12158, not here.

### 2026-12-25 (#12158, consumer PR): no workflow exports the Inngest arm token

`cutover-inngest.yml` no longer exports `DOPPLER_TOKEN_INNGEST_ARM`, so the op-set parity is now: the `environment:` ops equal the ops that hold the write token (`DOPPLER_TOKEN_INNGEST_CUTOVER_WRITE`), plus the ops that load Tier-B credentials, plus the literal webhook-write list. The check on the write token now has two verdicts, `write_token_stale` (empty or rejected) and `write_token_unverified` (anything else); its recovery is "Recovery order" in `inngest-server.md`. Both arm resources and the repo secret stay until the revoke PR. The revoke PR does not silence the #12229 probe; the cleanup PR that removes the `-target` lines does. This corrects "Recorded elsewhere" in the 2026-12-17 entry above.

### 2026-12-26 (#12158, revoke PR #14722): the Inngest arm token leaves config

#14722 removes `doppler_service_token.inngest_arm_write` and `github_actions_secret.doppler_token_inngest_arm` from config and keeps both `-target` lines, so its merge apply plans exactly two destroys. The proof is the record on #12158; until that apply has logged 2 destroyed, the token is live. The merge must carry `[ack-destroy]`. That marker releases every pending delete of the push and is also read by the Sentry, GitHub and rundevoo applies, so the PR follows the queue rule in `apply-web-platform-infra-job-rationale.md` for an entry that joins behind it. **The cleanup PR, not this one, silences the #12229 probe**: the probe exits 5 while either `-target` line is present. The D2 deviation (a repo secret where D2 asks for an environment secret) ends for this token with that apply. No status or decision in this ADR changes.

### 2026-12-28 (#14331, PR A): the PR plan reads no state, and both Inngest relays read it with the Tier-B pair

Appended; no status and no decision in this ADR changes, and **R2 stays open**. The design is the CTO ruling in `knowledge-base/project/specs/archive/20261229-112706-feat-one-shot-14331-inngest-tokens-out-of-state/cto-ruling-2026-12-28.md`.

- **The PR plan.** The `plan` job of `infra-validation.yml` runs `scripts/pr-stateless-plan.sh`. It plans the PR base and the PR head, each against an
  empty local backend with `-refresh=false`, and posts the addresses added, the addresses removed and the names of changed attributes. It
  posts no value and no plan text. The job no longer extracts the `AWS_*` pair, and it lost `actions: read`. It still holds the Tier-A
  `DOPPLER_TOKEN` (for `HCLOUD_TOKEN_READONLY`) and `pull-requests: write`.
- **Accepted loss.** A replace or a destroy that only live state shows is no longer visible before the merge, and neither is a failed
  precondition on a value that is unknown until apply (for example the size of a server's `user_data`; the budget jobs measure that offline). The
  comment says so. The destroy guard of the apply on `main` judges only the addresses that apply plans: its targets and what they
  depend on. The git-data, Inngest, registry and bastion hosts are not among them: they are judged when their own dispatch runs, and until then the drift job is what shows a pending
  replace. `sentry-destroy-required` and `rundevoo-destroy-required` keep their stateful plans.
- **The relays.** `relay-inngest-flip-read-token.sh` and `relay-inngest-write-token.sh` read the Terraform output with `TF_STATE_AWS_*` from
  `soleur-infra-privileged/prd`, under `--only-secrets`, in a clean shell. Neither uses `prd_terraform` for state any more. That pair can write state; the
  relays run `terraform output` only.
- **What this does not close.** The Tier-A `AWS_*` pair can still read `soleur-terraform-state`, so a branch still can. It ends when the last Tier-A
  reader has moved and the old pair is revoked. Planned, not done: a second bucket for the Sentry and rundevoo states, the only two that Tier A
  may read afterwards; then the revocation; then the rotation of the tokens that sat in the readable state. Each step that touches a credential or a state needs
  its own owner go.
