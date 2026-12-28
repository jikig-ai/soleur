# Runbook — Terraform credential tiers (#8209, ADR-241)

**Status:** current as of 2026-09-23 (#8209, ADR-241). Phase 2 (Terraform) has merged; no credential
has moved yet.
**O0 completed 2026-09-24.** The first four push applies after the merge (35912754656, 35921899265,
35927849285, 35951193547) failed creating `doppler_project.infra_privileged`: its description was
273 characters against Doppler's 255 cap. Everything else in O0 applied in the first of them. The
fix (#8668) merged and push apply 35963237090 created the project and its `prd` environment (plan
`3 to add, 1 to change, 0 to destroy`). O2 is unblocked. `scripts/lint-doppler-description-length.py`
now fails a PR carrying an over-cap `doppler_*` description.
**Applies to:** the three Terraform roots `apps/web-platform/infra`, `infra/github` and
`apps/web-platform/infra/git-data-root-key`, the `rung2-rehearsal` root, and every workflow job that
reads Doppler `soleur/prd_terraform`.

**This file is the CANONICAL copy of the Operator Sequence.** The PR body and the generated
bootstrap script (`soleur:operator-bootstrap`, ADR-228) link here and deliberately do **not**
restate it. One copy of an ordered, partly irreversible credential sequence is the whole point: two
copies drift, and the drift is only discovered at the step that has no rollback.
It is likewise the canonical copy of the #8609 runtime-App-key sequence (R-steps 0–9), in §Runtime App
key (#8609) below (added 2026-09-30), and of the #9321 release-job App source sequence, in §Release-job App
source (#9321) below (added 2026-10-01).

## What the two tiers are

**Tier A** is whatever a workflow on any branch of this public repository can reach by naming a
repository-level secret. It keeps only credentials whose disclosure is bounded: a **read-only**
Hetzner token, a **read-only** bucket-scoped R2 state key, and the `prd_terraform` values that are
not in the Tier-B set.

**Tier B** is write- and root-equivalent credentials. They live in the Doppler **project**
`soleur-infra-privileged` (a project, **not** a `prd_*` branch config — a branch config inherits
from its root, which is how these became branch-reachable in the first place; learning
`2026-07-07-doppler-branch-config-does-not-isolate-secrets.md`). They are delivered **only** as
GitHub **environment secrets**, on environments whose deployment-branch policy admits `main` only:
`infra-privileged`, `web-platform-infra-apply`, `inngest-cutover`, `workspaces-luks-cutover`.

The Tier-B names in the Doppler project (the census's `TIER_B_NAMES`,
`tests/scripts/test-infra-privileged-tier-census.sh`) are `DOPPLER_TOKEN_TF`, `HCLOUD_TOKEN`
(read/write), `CF_API_TOKEN_R2`, `CF_API_TOKEN_R2_SOLEUR` (Soleur-account R2, #13199), the
Terraform GitHub App identity (`GITHUB_INFRA_APP_ID` / `GITHUB_INFRA_APP_INSTALLATION_ID` /
`GITHUB_INFRA_APP_PRIVATE_KEY`), the read/write R2 state pairs `TF_STATE_AWS_ACCESS_KEY_ID` /
`TF_STATE_AWS_SECRET_ACCESS_KEY` and `GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID` /
`GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY`, and the deploy-channel trio `WEBHOOK_DEPLOY_SECRET` /
`CF_ACCESS_CLIENT_ID` / `CF_ACCESS_CLIENT_SECRET` (copied one-way into `soleur-deploy-channel`, which
is what the loader's deploy-channel arm reads; ADR-241). `DOPPLER_TOKEN_WRITE` and
`DOPPLER_TOKEN_GIT_DATA_ROOT` are GitHub secrets read directly by their jobs (the census still
classes both as repo-scoped), not keys of the Doppler project. The two R2 account tokens are
Tier-B names the loader does **not** hand to every Tier-B job: see §R2 account tokens: withheld by
default (#13199 P3).

**Dated note, decided 2026-12-08 (#13623-B, #13626), effective from PR-B's (#13788) merge.** The two
R2 account tokens are copied into their own Doppler project, `soleur-r2-account-tokens` (R2-O3, done).
From #13788's merge the loader reads them only from there; a loader from before that merge still
reads the broad copies. The broad copies stay in `soleur-infra-privileged/prd` until owner step R2-O4
deletes them; from that merge the loader never exports them. From the same merge `DOPPLER_TOKEN_TF`
is withheld too: only jobs that opt in get the real value. See §DOPPLER_TOKEN_TF: withheld by default (#13626). The reasoning and the exact reach are in
ADR-241's 2026-12-08 amendment.

**Dated note, 2026-12-14 (#13199 P4), effective at the merge of PR #14137, which follows the pre-merge
per-object proof; the move is complete only once the receipt on #13199 is posted.** Tier-B `TF_STATE_AWS_*` (`soleur-infra-privileged/prd`) and Tier-A `AWS_*`
(`soleur/prd_terraform`) become Soleur-account tokens scoped to `soleur-terraform-state` only (Object Read
& Write and Object Read respectively); the legacy-account tokens they replace are revoked at T0. The
legacy-account endpoint in §State migration is historical (its 2026-12-13 note). Record: ADR-241's 2026-12-14
amendment; procedure: [r2-soleur-account-move-13199.md](r2-soleur-account-move-13199.md).

**Dated note, 2026-12-15 (#10582 G1b).** The SSH bridge credential trio (`CI_SSH_ACCESS_TOKEN_ID`,
`CI_SSH_ACCESS_TOKEN_SECRET`, `DEPLOY_SSH_PRIVATE_KEY`) moved into its own narrow Tier-B Doppler project
`soleur-ssh-bridge/prd`, delivered exclusively via the `main`-only environment secret
`DOPPLER_TOKEN_SSH_BRIDGE` on `ssh-bridge`, `infra-privileged`, `web-platform-infra-apply`, and
`workspaces-luks-cutover` (PR-A `#14123`, PR-B `#14163`, PR-C `#14194`, Stage O-SSH-1/O-SSH-2, PR-D).
All three names are enrolled in `TIER_B_NAMES` (`test-infra-privileged-tier-census.sh`) and in the
unified 6-stem `tests/scripts/trio-baseline.tsv` (covering twice-daily `deploy-channel-absent-check`).
Both Terraform-minted secrets were evicted from Tier-A-readable state (ADR-320) and rotated out-of-band;
zero copies remain in `soleur/prd_terraform`. Record: ADR-241's 2026-12-15 amendment; key rotation runbook:
[ci-ssh-key-rotation.md](ci-ssh-key-rotation.md).

**Residual R1, stated up front because it bounds every claim below.** The `soleur-ai` App's
*runtime* private key stays in Doppler `prd`, readable by `DOPPLER_TOKEN_PRD` and by every `prd_*`
branch-config repository secret, and that App holds `administration:write` on `jikig-ai/soleur` — so
a holder can rewrite an environment's deployment-branch policy. **The Tier-B boundary is nominal
until R1 closes.** Assessed at
`knowledge-base/legal/audits/2026-09-8209-prior-exposure-assessment.md`.

**Dated note, 2026-09-30 (#8609).** R1's mechanism is ADR-241 D10: the runtime key moves, rotated, to
the isolated Doppler project `soleur-github-app`, through §Runtime App key (#8609) below. ADR-241 marks
residual R1 OPEN — mechanism merged (D10); it closes on that section's gates G1–G4. The paragraph above
stays true until they hold.

## Consumer inventory

Derived from the workflow files themselves, job by job, not from prose. **Classification rule**
(plan Phase 1 item 2): a job that runs `terraform plan|apply|import|destroy` against a root whose
variables include a Tier-B variable is **Tier B** (the census classifies `destroy` with `apply`: both
write the state object and need the same credentials); a job that only reads Hetzner is **Tier A** and uses
`HCLOUD_TOKEN_READONLY`; a job that mints a GitHub App token for writes is **Tier B**.

Scope of the sweep: every job in `.github/workflows/` referencing `secrets.DOPPLER_TOKEN`,
`secrets.DOPPLER_TOKEN_PRD`, `secrets.DOPPLER_TOKEN_WRITE` or `secrets.DOPPLER_TOKEN_GIT_DATA_ROOT`.
Jobs whose only credential is `DOPPLER_TOKEN_PRD` read the `prd` **root** config, not
`prd_terraform`, and are outside the Tier-B credential set — they are listed anyway, because "it
reads Doppler" is the wrong discriminator and the inventory has to show that it was applied.

### Group 1 — `apply-web-platform-infra.yml` (`push` on `main` + infra paths, and `workflow_dispatch`)

| `workflow.yml::job` | Triggers reaching the job | `environment:` today | Credential(s) used | Read or write | Tier after |
|---|---|---|---|---|---|
| `apply-web-platform-infra.yml::apply` | push, workflow_dispatch | **(none)** — removed deliberately (PR #4220 note in the file) | `DOPPLER_TOKEN` → `prd_terraform` (`--name-transformer tf-var` ×3), `DOPPLER_TOKEN_WRITE`, R2 state `AWS_*` | **write** — 11 apply invocations plus 6 plans | **B** — production apply of the web-platform root, and it holds a read/write Doppler token |
| `::inngest_host` | workflow_dispatch | (none) | `DOPPLER_TOKEN` tf-var, R2 state `AWS_*` | **write** — plan ×6 then apply ×2 | **B** — apply |
| `::inngest_host_replace` | workflow_dispatch | (none) | `DOPPLER_TOKEN`, `HCLOUD_TOKEN`, R2 state `AWS_*` | **write** — plan then apply/`-replace` | **B** — replaces a production host |
| `::inngest_host_replace` (flip-read token, row added 2026-12-17, #12158) | workflow_dispatch | **`infra-privileged`** | `DOPPLER_TOKEN_INNGEST_FLIP_READ`, the read-only `inngest-ci-flip-read` token on `soleur-inngest/prd`. It is the Tier-B key of that name, delivered by the loader opt-in `inngest-flip-read-token: true` (#12158 PR 2, 2026-12-24) and read by `Preflight - inherited-done check, fails closed on a blind instrument (#8252, #9927)` and `Pre-destroy interlocks (#10544, #13204, #13535, #13663)`. No step binds the name in `env:`; a binding would shadow the loader's value | **read** — a names list in each step and one flag `get`; the token itself reads the whole config, LUKS passphrase included | **B** (until 2026-12-24 a repo secret, ADR-282 addendum 2026-11-05). See §Inngest flip-read token: withheld by default (#12158) |
| `::registry_host_replace` | workflow_dispatch | (none) | `DOPPLER_TOKEN`, `HCLOUD_TOKEN`, R2 state `AWS_*` | **write** | **B** — apply |
| `::registry_region_migrate` | workflow_dispatch | (none) | `DOPPLER_TOKEN`, `HCLOUD_TOKEN`, R2 state `AWS_*` | **write** | **B** — apply |
| `::registry_pull_path_gate` | workflow_dispatch (gated on `apply_target == registry-luks-recut`) | (none) | `DOPPLER_TOKEN` → `HCLOUD_TOKEN`, `api.hetzner.cloud` GETs | **read** — the job carries no `-target` and performs no Terraform action at all (its own header says so) | **A** — read-only existence probe → `HCLOUD_TOKEN_READONLY` |
| `::registry_luks_recut` | workflow_dispatch | (none) | `DOPPLER_TOKEN`, `HCLOUD_TOKEN`, R2 state `AWS_*` | **write** — destructive | **B** — apply |
| `::registry_store_restore` | workflow_dispatch (`needs: registry_luks_recut`) | (none) | `DOPPLER_TOKEN_PRD` only — reads the `prd` **root**, deliberately not `prd_terraform` | **read** (then a GHCR → zot image push) | **A** — never touches `prd_terraform`; outside the Tier-B credential set |
| `::git_data_host_replace` | workflow_dispatch | **(none)** — and its own comment says so | `DOPPLER_TOKEN` tf-var, `HCLOUD_TOKEN`, R2 state `AWS_*` | **write** — plan then apply/`-replace` | **B**, and this is the U5 row: a Tier-B job with no `environment:` can read no environment secret, so Phase 4 item 1 gives it `infra-privileged`. It is one of the two paths that recovers the product |
| `::workspaces_luks_cutover` | workflow_dispatch | (none) | `DOPPLER_TOKEN` tf-var, R2 state `AWS_*` | **write** | **B** — apply |
| `::workspaces_luks_recut` (#8385 slice 3) | workflow_dispatch (`apply_target=workspaces-luks-recut`). A thin caller; the retired body is `workspaces-luks-recut.yml::workspaces_luks_recut` (reusable; caller passes `DOPPLER_TOKEN_INFRA_PRIVILEGED` and `DOPPLER_TOKEN` by name and retains `concurrency: web-1-swap`) | **`workspaces-luks-cutover`** (set on the called job) | `DOPPLER_TOKEN` tf-var, R2 state `AWS_*` | **write** | **B** — apply, already on a Tier-B environment |
| `::web_host_create` | workflow_dispatch | **`web-platform-infra-apply`** | `DOPPLER_TOKEN` tf-var, `HCLOUD_TOKEN`, R2 state `AWS_*` | **write** — host birth | **B** |
| `::web_host_replace` | workflow_dispatch | **`web-platform-infra-apply`** | `DOPPLER_TOKEN` tf-var, `HCLOUD_TOKEN`, R2 state `AWS_*` | **write** — host replace | **B**, and the second U5 recovery path |
| `::git_data_host_create` | workflow_dispatch | **`web-platform-infra-apply`** | `DOPPLER_TOKEN` tf-var, `HCLOUD_TOKEN`, R2 state `AWS_*` | **write** — host birth | **B** |
| `::bastion_host_create` (#12866) | workflow_dispatch (`apply_target=bastion-host-create`). A thin caller; the body is `bastion-host-create.yml::bastion_host_create` (reusable; the caller passes three secrets by name: `DOPPLER_TOKEN_INFRA_PRIVILEGED`, `DOPPLER_TOKEN`, `SENTRY_ACTIONS_RO_TOKEN`) | **`web-platform-infra-apply`** (set on the called job) | `DOPPLER_TOKEN_INFRA_PRIVILEGED` → loader `HCLOUD_TOKEN` (read/write; the job refuses the legacy read-only arm), `DOPPLER_TOKEN` tf-var, R2 state `AWS_*`, `SENTRY_ACTIONS_RO_TOKEN` | **write** — host birth, then a power-off of a not-ready bastion | **B** |
| `::bastion_host_replace` (#12879) | workflow_dispatch (`apply_target=bastion-host-replace`). A thin caller; the body is `bastion-host-replace.yml::bastion_host_replace` (reusable; the caller passes three secrets by name: `DOPPLER_TOKEN_INFRA_PRIVILEGED`, `DOPPLER_TOKEN`, `SENTRY_ACTIONS_RO_TOKEN`) | **`web-platform-infra-apply`** (set on the called job) | `DOPPLER_TOKEN_INFRA_PRIVILEGED` → loader `HCLOUD_TOKEN` (read/write; the job refuses the legacy read-only arm), `DOPPLER_TOKEN` tf-var, R2 state `AWS_*`, `SENTRY_ACTIONS_RO_TOKEN` | **write** — destroys and recreates the pinned bastion (plan then apply), then a power-off of a not-ready replacement | **B** |
| RETIRED 2026-12-15 (#10582 PR-C): `::ci_ssh_token_replace` | deleted in PR-C `#14194` (job and dispatch input removed from `apply-web-platform-infra.yml`) | (none — deleted) | none — retired after evicting `cloudflare_zero_trust_access_service_token.ci_ssh` from state; routine rotation uses `cf-access-deploy-token-mint.sh --target ci-ssh --rotate-secret` | **retired** | **B (retired)** |
| `::inngest_link_flag` (#10136, ADR-241 D8) | workflow_dispatch (`apply_target=inngest-link-flag`; driven by `inngest-link-flip.yml`) | **`infra-privileged`** | `DOPPLER_TOKEN_WRITE` (a step after the plan gate and just before the apply records the key's prior state, then sets or deletes the source key `INNGEST_LINK_TLS` in `soleur/prd_terraform`, read-verified; a post-apply step verifies it and an on-failure-or-cancel step restores the prior state if the apply did not succeed), `DOPPLER_TOKEN` tf-var (`--preserve-env`), R2 state `AWS_*`. The requested value is passed to the plan as `env TF_VAR_inngest_link_tls=<value>` after `doppler run` (empty for `off`), so the explicit variable drives the plan and the gate | **write** — one prd_terraform source key plus one prd Doppler secret (`doppler_secret.inngest_link_tls`, `-target`ed, absent from the per-merge list) | **B** — the only route that changes which URL the web tier dials the scheduler on. No new token is minted: the job reuses the Tier-B write token already bound to `infra-privileged`. The source key must exist while the flag is on because `prd_terraform` does **not** inherit a Terraform-written `prd` key created after the branch (measured 2026-10-19: `REGISTRY_PUSH_ACCESS_TOKEN_ID`/`_SECRET` are in `prd`, absent from `prd_terraform`); without it every untargeted plan (drift detector, infra-validation, a full untargeted apply) would plan to destroy the live flag. A key in `prd_terraform` is therefore the normal source while the flag is on; never create or delete it outside this job. For `off` the key is deleted (a failed delete is not swallowed) and the job fails if it is still present after the apply; a cancel mid-apply can leave `prd` applied while the key is restored, so re-check `prd` (`action=off` is the idempotent rollback). Its plan gate admits exactly `doppler_secret.inngest_link_tls[0]` (`off` plans at most one delete and a zero-change plan is `already_absent`; any other value exactly one create or update). `infra-privileged` has no required reviewer, so the owner's dated go for a flag write is procedural, not a technical gate; the 30-minute `pending:<epoch>` lease in the `ci-deploy.sh` resolver bounds only how long a stuck `pending` can make NEW deploys resolve https |
| `::vector_redeliver` | workflow_dispatch | **`web-platform-infra-apply`** | `DOPPLER_TOKEN` tf-var, R2 state `AWS_*` | **write** | **B** — apply |
| `::entrypoint_audit` | workflow_dispatch | (none) | `DOPPLER_TOKEN` → `GITHUB_APP_ID` + `GITHUB_APP_PRIVATE_KEY` from `prd_terraform` (inline mint) | **write-capable** — mints an installation token | **B** — mints a GitHub App token |

*Dated note, 2026-10-01 (#9360), on `::entrypoint_audit`:* it no longer mints an App token; it
posts with the job's own `github.token` (`issues: write`). Its Doppler reads are now the CF ones only.
The row's "(none)" predates the job's `environment: infra-privileged` binding.

### Group 2 — single-root apply workflows

| `workflow.yml::job` | Triggers reaching the job | `environment:` today | Credential(s) used | Read or write | Tier after |
|---|---|---|---|---|---|
| `apply-deploy-pipeline-fix.yml::apply` | push, workflow_dispatch | (none) | `DOPPLER_TOKEN` tf-var, R2 state `AWS_*` | **write** | **B** |
| `apply-github-infra.yml::apply` | push, workflow_dispatch | (none) | `DOPPLER_TOKEN` tf-var, R2 state `AWS_*`, inline App-key mint (`GITHUB_APP_ID` / `GITHUB_APP_PRIVATE_KEY`) | **write** | **B** — apply plus an App key |
| `apply-git-data-root-key.yml::apply` | workflow_dispatch | **`web-platform-infra-apply`** | `DOPPLER_TOKEN`, tf-var, `HCLOUD_TOKEN`, `api.hetzner.cloud`, R2 state `AWS_*` | **write** | **B** — apply of the root-key root |
| RETIRED 2026-12-16 (Track B PR B): `apply-ci-ssh-key-root.yml::apply` (#13786) | deleted after live teardown run `49782295370` (`deleted=8 remaining=0`) | (none — deleted) | none — retired after Track A (`soleur-ssh-bridge/prd`, `#10582` CLOSED) superseded Track B and teardown destroyed all 8 resources | **retired** | **B (retired)** |
| `git-data-rung2-rehearsal.yml::rehearse` | workflow_dispatch | **`web-platform-infra-apply`** | `DOPPLER_TOKEN` tf-var, `HCLOUD_TOKEN`, `api.hetzner.cloud`, R2 state `AWS_*` | **write** | **B** — applies the rehearsal root |
| `git-data-rung2-rehearsal.yml::teardown` | workflow_dispatch (`needs: rehearse`, `if: always()`) | **`infra-privileged`** | `DOPPLER_TOKEN` tf-var, `HCLOUD_TOKEN`, `api.hetzner.cloud`, R2 state `AWS_*` | **write** — `terraform destroy` of the rehearsal root | **B** — destroys against the privileged state bucket; no reviewer, so teardown never waits on a second approval |
| `apply-sentry-infra.yml::plan_pr` | **pull_request** | (none) | `DOPPLER_TOKEN` → `prd_terraform`, R2 state `AWS_*` | **read** — plan only | **A work on Tier-B credentials.** PR-reachable, so it must not hold a Tier-B secret: `-refresh=false`, placeholders, `github.token`. Unlike `infra-validation::plan` since #14331, it still reads its state |
| `apply-sentry-infra.yml::apply` | push, merge_group, workflow_dispatch | (none) | `DOPPLER_TOKEN` → `prd_terraform`, R2 state `AWS_*` | **write** | **B** — production apply |

*Dated note, 2026-10-01 (#9360), on `apply-github-infra.yml::apply`:* the inline App-key mint is
gone. The credential is `DOPPLER_TOKEN_INFRA_PRIVILEGED` → `.github/actions/mint-infra-app-token`
(soleur-infra, `administration:write` on `soleur-marketplace` only), run before Terraform. *Dated note,
2026-10-03 (#9321):* the composite's default source is now the narrow `soleur-infra-app` project, so this
job names the whole Tier-B project explicitly with `doppler-project: soleur-infra-privileged` beside the
broad token (it already holds that token for Terraform); the shape suite pins both lines, and dropping the
`doppler-project` line would make every `infra/github` apply stop at this mint step. The two
`soleur` ruleset probes use the job's `github.token`. None of these failures is a key problem, and
none is fixed by setting anything in `prd_terraform`. The mint's message names the cause; it does not
print the HTTP status, so match on the text:

| Message (mint step or the check before it) | Cause | Remedy |
|---|---|---|
| `title=infra-app-installation` | loader on its legacy arm, or a different installation id | restore the `infra-privileged` environment secret, or reconcile `GITHUB_INFRA_APP_INSTALLATION_ID` |
| `…not accessible…` / `…not installed…` (relayed from GitHub) | the installation's repository grant no longer covers `soleur-marketplace` | operator-authorized grant change |
| `…permissions requested are not granted…` (relayed) | the App or installation lost `administration:write`, or a permission change was not accepted | operator-authorized App change |
| grant-mismatch lines (exact-grant check) | the App's permissions drifted from `apps/web-platform/infra/github-infra-app-manifest.json` | operator-authorized App change |

Diagnose (agent, read-only): `gh api --paginate /orgs/jikig-ai/installations --jq
'.installations[]|select(.app_slug=="soleur-infra")|{repository_selection,permissions}'`. Remedy: the
operator authorizes the change in the App or installation settings
(`hr-menu-option-ack-not-prod-write-auth`). Verify (agent): dispatch `apply-github-infra.yml` from
`main` and find `app=soleur-infra` in the `app-token` notice.

*Dated note, 2026-12-16 (Track B decommission PR B, #13786, #14105):* Live teardown completed on 2026-12-16 in run
`49782295370` (`SOLEUR_CI_SSH_KEY_ROOT_TEARDOWN result=destroyed deleted=8 remaining=0`, `soleur-ci-ssh` absent,
Cloudflare `ssh.soleur.ai` back to precedence 1 only). Under Case C, the empty 0-resource (`serial=2`, 618-byte) R2
state object `web-platform/ci-ssh-key-root/terraform.tfstate` in `soleur-terraform-state-privileged` was deleted on
2026-12-16 (`HEAD` verified `404` on `ci-ssh-key-root/terraform.tfstate`, `200` on `git-data-root-key/terraform.tfstate`).
Track B PR B deleted `apps/web-platform/infra/ci-ssh-key-root/`, `.github/workflows/apply-ci-ssh-key-root.yml`,
`apps/web-platform/infra/ci-ssh-key-root.test.sh`, and its census/guard rows; `GIT_DATA_ROOT_STATE_*` again guards
`git-data-root-key` alone. The historical 2026-12-13 / 2026-12-15 notes below are retained for audit history.

*Dated note, 2026-12-13 (#13786), on `apply-ci-ssh-key-root.yml::apply` (historical — retired 2026-12-16):* the `GIT_DATA_ROOT_STATE_*` pair now
guards **two** roots, `git-data-root-key` and `ci-ssh-key-root`, both in `soleur-terraform-state-privileged`. Rotating
the pair touches both: dispatch both workflows from `main` after the new pair is set, before the old one is deleted.
The extract step reads only that pair, never the loader's `AWS_*` alias and never `prd_terraform` (census row G1i-ck).

*Dated note, 2026-12-15 (Track B decommission PR A, ADR-327 addendum 2026-12-15, CTO rulings T1–T7 — historical, retired 2026-12-16):* Track A (G1b
`#10582`, `soleur-ssh-bridge/prd`) superseded `ci-ssh-key-root`. The `apply` job now accepts either
`APPLY-CI-SSH-KEY-ROOT` (`mode=apply`) or `TEARDOWN-CI-SSH-KEY-ROOT` (`mode=teardown`). Teardown mode runs
`teardown-preconditions` before planning — failing closed unless `soleur-ci-ssh/prd` has 0 Doppler service tokens
(live `bc_curl` HTTPS GET on `api.doppler.com/v3/configs/config/tokens` with `DOPPLER_TOKEN_TF`, rejecting stand-in,
non-200 including HTTP 404, pagination, or malformed JSON) and `HEAD` has 0 callers referencing `soleur-ci-ssh`
outside the five allowed self/test/KB paths — then plans a destroy, enforces the unconditional mode-aware allowlist
(deletes/no-ops with at least one delete across the 8 declared addresses) and C2 rotation gate, applies the saved
plan, and verifies 0 remaining state resources (`SOLEUR_CI_SSH_KEY_ROOT_TEARDOWN`).

**Teardown pre-dispatch & post-teardown verification (`apply-ci-ssh-key-root.yml`, Track B PR A — historical, retired 2026-12-16):**

- **Pre-dispatch checks (read-only, before asking for typed go):**
  1. Confirm `local.jump_holder == "web-1"` in `apps/web-platform/infra/tunnel.tf` (C2 gate `ci_key_rotation_gate` requires the web-1 window when deleting `tls_private_key.ci_ssh` and `doppler_secret.deploy_ssh_private_key`).
  2. Confirm the post-merge no-op push run of `apply-web-platform-infra.yml` (triggered by editing `apps/web-platform/infra/ci-ssh-key-root.test.sh`, which is outside `!apps/web-platform/infra/ci-ssh-key-root/**`) completed green on `main`.
  3. Confirm no concurrent `GIT_DATA_ROOT_STATE_*` rotation is in flight.
  4. Take read-only pre-snapshots confirming 0 service tokens in `soleur-ci-ssh/prd` and recording the precedence-2 policy id on `ssh.soleur.ai` (`51557936-6eca-4062-94e3-2ba0f8aec58f`).
- **Recovery after a partial teardown:**
  - **Case A — HTTP 404 deadlock after Doppler project deletion (CTO T3b):** `teardown-preconditions` intentionally fails closed on HTTP `404` from `GET /v3/configs/config/tokens`. If an earlier teardown deleted `doppler_project.ci_ssh` but failed before destroying the Cloudflare Access policy or token (or writing empty state), re-dispatching `TEARDOWN-CI-SSH-KEY-ROOT` will refuse with `verdict=ci_ssh_key_root_teardown_tokens_http_404`. **Do NOT run `APPLY-CI-SSH-KEY-ROOT` to recreate `soleur-ci-ssh`.** Instead, inspect remaining live objects read-only and finish cleanup via a reviewed PR (or operator-authorized targeted API deletion of **only** Track B's precedence-2 policy `Allow GitHub Actions CI SSH (ci-ssh-key-root)` and service token `github-actions-ci-ssh-key-root` — never touching Track A's precedence-1 policy `Allow GitHub Actions CI SSH` or `github-actions-ci-ssh` — followed by PR B cleanup and explicit R2 state object retirement below).
  - **Case B — Cloudflare provider `v4.52.7` 404-on-delete gotcha:** In `cloudflare/cloudflare` `v4.52.7`, `cloudflare_zero_trust_access_service_token` does not clear state (`d.SetId("")`) on a 404 Read and does not ignore `*cloudflare.NotFoundError` on Delete. If `github-actions-ci-ssh-key-root` was deleted out-of-band before teardown, a destroy run fails on token Read/Delete (and merely deleting the `resource` block in `access.tf` still plans `["delete"]` and hits the same 404). Recover via a reviewed PR adding `removed { from = cloudflare_zero_trust_access_service_token.ci_ssh; lifecycle { destroy = false } }` while temporarily admitting that `removed` block / `["forget"]` action in `allowlist` and `ROOT.census` (never via ad-hoc `terraform state rm` in this workflow, which remains banned) — or, if all other Track B live objects are already verified absent, skip further Terraform runs and retire the stale R2 state object in PR B.
  - **Case C — Empty-state & R2 state object fate:** After a green teardown run prints `SOLEUR_CI_SSH_KEY_ROOT_TEARDOWN result=destroyed deleted=<N> remaining=0`, `web-platform/ci-ssh-key-root/terraform.tfstate` in `soleur-terraform-state-privileged` holds 0 resources (`verify-teardown` enforces empty state; a second `TEARDOWN-CI-SSH-KEY-ROOT` dispatch fails closed first at `teardown-preconditions` with HTTP 404 once `soleur-ci-ssh` is gone, or at `allowlist` on omitted/empty `resource_changes` if `soleur-ci-ssh/prd` still existed with empty state). PR B deletes `apps/web-platform/infra/ci-ssh-key-root/`, `.github/workflows/apply-ci-ssh-key-root.yml`, `apps/web-platform/infra/ci-ssh-key-root.test.sh`, and remaining registry rows, retires/deletes the R2 state object `web-platform/ci-ssh-key-root/terraform.tfstate` (mandatory if Case A's API-deletion path bypassed writing empty state, since that object still holds `tls_private_key.ci_ssh` and `client_secret`), and closes `#14105`.
- **Post-teardown verification (read-only):** Confirm `SOLEUR_CI_SSH_KEY_ROOT_TEARDOWN result=destroyed ... remaining=0` in the run summary, confirm `soleur-ci-ssh/prd` is absent (0 secrets/tokens), and confirm Cloudflare `ssh.soleur.ai` (`51557936-6eca-4062-94e3-2ba0f8aec58f`) holds only the Track A precedence-1 policy (`Allow GitHub Actions CI SSH`) via read-only `curl -K -`.

**Recovery after a partial apply (`apply-ci-ssh-key-root.yml` — historical pre-2026-12-15 `mode=apply` reference; Track B is superseded by Track A `#10582` and `APPLY-CI-SSH-KEY-ROOT` must not be used to recreate `soleur-ci-ssh`).** R2 has no lock, and the apply takes seconds, so a
cancel, a timeout or a lost runner can leave objects that exist live but are not in state. Which recovery applies depends
on one question first.

**Step 0: has any run ever succeeded?** `gh run list -w apply-ci-ssh-key-root.yml --status success --limit 1 --json
databaseId` (distinguish `mode=apply` runs printing `SOLEUR_CI_SSH_KEY_ROOT_APPLY` from `mode=teardown` runs printing `SOLEUR_CI_SSH_KEY_ROOT_TEARDOWN`; run `49519295434` already succeeded on 2026-12-15T10:30:47Z).

- **A run has succeeded.** The 8 resources were provisioned (`49519295434`); Track A (`soleur-ssh-bridge/prd`, `#10582`) has since superseded Track B, so do not recreate `soleur-ci-ssh` via apply mode — use the teardown and partial-teardown recovery steps above. An
  `already exists` error means the STATE was lost or overwritten, not that an orphan was left. **Stop. Delete
  nothing.** Escalate to the owner; recovery is a reviewed PR (an `import` arm or a `removed {}` block), never a blind delete.
- **No run has succeeded (first-apply recovery).** Nothing was published or read yet. Recovery is one reset, not a
  per-object repair, because a single cancel can orphan several objects at once (project, environment, secrets,
  token and the precedence-2 policy that admits it), and picking "the orphan token" by policy membership can point at
  the wrong one. Under ONE owner's typed go naming each command:
  1. Delete the Doppler project `soleur-ci-ssh` (this removes its environment and secrets):
     `doppler projects delete soleur-ci-ssh --yes`.
  2. Delete the policy named `Allow GitHub Actions CI SSH (ci-ssh-key-root)` on the ssh application
     (`51557936-6eca-4062-94e3-2ba0f8aec58f`) first, so no policy still references a token being deleted. List
     with `GET /zones/$CF_ZONE_ID/access/apps/<app id>/policies`, filtered by name and precedence; the main root's
     precedence-1 policy is never touched.
  3. Delete every Access service token named `github-actions-ci-ssh-key-root`. List them (read-only) with
     `GET /accounts/$CF_ACCOUNT_ID/access/service_tokens`, filtered by `jq` on `.name` to `id`, `client_id` and
     `created_at`; `CF_API_TOKEN`, `CF_ACCOUNT_ID` and `CF_ZONE_ID` come from `prd_terraform`.
  4. Re-dispatch. Refresh drops every in-state object whose live copy is gone, the plan becomes creates (the
     `tls_private_key` stays a no-op), and the allowlist admits it. No import is needed, and imports stay refused.

  *`unverified`:* that the doppler and cloudflare providers drop a resource from state on a 404 during refresh. Check
  it on the first recovery; if a resource is not dropped, stop and escalate as above.

Other failure shapes:

- **Precedence clash.** Terraform plans a create without asking Cloudflare, so a live policy already holding
  precedence 2 on the ssh application fails the FIRST APPLY's policy create, after the key, project, environment,
  secrets and token exist. Fix the precedence in a PR, then re-dispatch (the allowlist admits the remaining create).
  Before the first dispatch, the read-only policies listing above shows whether precedence 2 is free.
- **Doppler plan limit.** The workplace plan caps projects. On 2026-12-08 the cap was 10 and all 10 were used (R2-O0
  below freed one; `soleur-r2-account-tokens` took it). A names-only read on 2026-12-13 counted 11, so that cap no
  longer describes the workplace and the current one is `unverified`. A full plan fails the project create with a
  plan-limit error while the key, token and policy are created. Before asking for the first dispatch's go, the agent
  records the count and confirms `soleur-ci-ssh` is absent; if the create hits the limit, freeing a slot is an owner
  step (R2-O0) with its own typed go, then the first-apply reset.
- **Tainted resource.** A cancel during a create can save a resource as tainted, and every later apply plan then wants to
  replace it: the allowlist refuses the replace (`prevent_destroy` was dropped in Track B decommission PR A). No workflow can `untaint`.
  Before first success the reset above recovers it (subject to the same `unverified` refresh behaviour), except a
  tainted `tls_private_key.ci_ssh`: it exists only in state, so no live delete drops it, and its taint is a reviewed
  PR. After first success every taint is a reviewed PR (or, during Track B decommission, proceed directly with `TEARDOWN-CI-SSH-KEY-ROOT`).
- **In-place drift.** An edit in the Doppler or Cloudflare UI makes an apply plan carry an `update`, which the allowlist
  refuses (`ci_ssh_key_root_non_additive`). Because Track B is superseded by Track A (`#10582`), do not recreate drifted objects via apply mode; tear down the superseded root via `TEARDOWN-CI-SSH-KEY-ROOT` (or Cases A/B above).

**Reading the run log.** The step script is echoed into the log, so a bare grep for `verdict=` or for a marker prefix
also matches the source text. Read refusals from the check-run annotations or anchor on `##[error]`; extract the M2
public key only with the anchored recipe in the plan's M2 handoff (job-logs API, CR and BOM stripped, one
`^<timestamp>Z SOLEUR_CI_SSH_KEY_ROOT_PUBKEY=ssh-ed25519 …$` line, cross-checked against the `fingerprint=` field).

### Group 3 — drift, validation and Hetzner-read jobs

| `workflow.yml::job` | Triggers reaching the job | `environment:` today | Credential(s) used | Read or write | Tier after |
|---|---|---|---|---|---|
| `scheduled-terraform-drift.yml::drift-check` | **`workflow_dispatch` only** — the file carries no `schedule:`; the twice-daily fire is Inngest-dispatched (ADR-033) | (none) | `DOPPLER_TOKEN` tf-var, R2 state `AWS_*` | **read** — the only Terraform call is `terraform plan -detailed-exitcode` | **B** by the rule (it plans a Tier-B root), but read-only: a **read**-scoped Tier-B token is sufficient, and that is what `DOPPLER_TOKEN_INFRA_PRIVILEGED` is |
| `scheduled-terraform-drift.yml::heartbeat-live-reconcile` | workflow_dispatch | (none) | `DOPPLER_TOKEN` → `BETTERSTACK_API_TOKEN_READONLY` | **read** — no Terraform at all | **A** |
| `scheduled-terraform-drift.yml::rung2-rehearsal-orphan-sweep` | workflow_dispatch; job-gated `github.ref == 'refs/heads/main'` | (none) — no `environment:` and no `infra-credentials` loader step (both removed 2026-10-23, Ref #10664) | `DOPPLER_TOKEN` → `HCLOUD_TOKEN_READONLY` from `soleur/prd_terraform` (no fallback to the read/write name), `api.hetzner.cloud` GETs, a Doppler config listing; `notify-ops-email` on failure | **read** — no write is executed or printed (the echoed `DELETE` recipe was removed, #9927 item 8c) | **A** — reads the Hetzner Read-permission token only. An absent, timed-out or shape-invalid read ends the job red with a named error and a failure email; since 2026-10-24 (Ref #10952) the sweep first proves the token can see the pinned production volume (one GET by id); an unproven or unreachable answer ends the job red with a named slug, a distinct failure-email subject and no orphan listing for that run |
| `scheduled-terraform-drift.yml::inngest-rehearsal-orphan-sweep` (row added 2026-10-23, Ref #10664) | workflow_dispatch; job-gated `github.ref == 'refs/heads/main'` | (none) — no `environment:` and no `infra-credentials` loader step | `DOPPLER_TOKEN` → `HCLOUD_TOKEN_READONLY` from `soleur/prd_terraform` (no fallback to the read/write name), `api.hetzner.cloud` GETs only; `notify-ops-email` on failure | **read** — GETs only; the filer prints a read-only listing recipe | **A** — same shape as the rung-2 sweep, including the project-identity proof (2026-10-24, Ref #10952) |
| `scheduled-terraform-drift.yml::orphan-sweeps-checkin` (row added 2026-10-24, Ref #10952) | workflow_dispatch; job-gated `always() && github.ref == 'refs/heads/main'` | (none) — no `environment:` and no `infra-credentials` loader step; job-level `permissions: contents: read` | the three `SENTRY_*` ingest secrets and `RESEND_API_KEY` only; no Hetzner or secret-store credential and no Hetzner host name | **none** — one Sentry check-in POST (slug `scheduled-orphan-sweeps`, `ok` only when both sweeps succeeded) and, when either sweep is not `success`, one `notify-ops-email` | **A** — holds no Tier-B credential |
| `scheduled-terraform-drift.yml::sole-copy-protection-check` (added 2026-10-18, #10424, #9927 item 9) | workflow_dispatch; job-gated `github.ref == 'refs/heads/main'` | (none) — no `environment:` and no `infra-credentials` loader step | `DOPPLER_TOKEN` → `HCLOUD_TOKEN_READONLY` from `soleur/prd_terraform` (no fallback to the read/write `HCLOUD_TOKEN`), one `api.hetzner.cloud` GET by name per matrix leg (the Inngest store volume and, since 2026-11-10 (#10432), the web-1 workspaces volume; same token, same tier); `github.token` (workflow-level `contents: read` and `issues: write`; the filers need `issues: write`) for the issue filers and the commit-time read | **read** — one GET per attempt, up to three attempts per leg (six per run); the job spells no write and prints no command ([ADR-282](../../architecture/decisions/ADR-282-sole-copy-luks-volume-protection-set.md), addendum 2026-10-16) | **A** — reads the Hetzner Read-permission token only. If step O5 was never done or `HCLOUD_TOKEN_READONLY` is absent, the job reports `no-token` and files its own could-not-perform issue instead of reading the read/write token |
| `scheduled-terraform-drift.yml::deploy-channel-absent-check` (added 2026-12-06, #13587) | workflow_dispatch; job-gated `github.ref == 'refs/heads/main'` | (none) — no `environment:` and no `infra-credentials` loader step | `DOPPLER_TOKEN`, bound in the probe step's env only, → `doppler secrets --only-names --json -p soleur -c prd_terraform` (names only; the script requires every value to be exactly `{}` and unsets the token after the listing); `github.token` for the issue filers and the clear step; `notify-ops-email` when a filer or the clear step fails, on every present verdict, and once when a could-not-read issue is created | **read**, names only — no value is read into the shell, printed or written; the job spells no write ([cloudflare-service-token-rotation.md](cloudflare-service-token-rotation.md#names-only-absence-check-13587)) | **A** — the token CAN read every value of the config (Doppler has no names-only scope, CTO ruling F7); the closed-vocabulary printer, the `{}` check and `plugins/soleur/test/deploy-channel-absent-check.test.sh` keep values out of the public log |
| `infra-validation.yml::check-secrets` | push, pull_request, workflow_dispatch | (none) | `DOPPLER_TOKEN` presence probe — never reads a value | **read** | **A** |
| `infra-validation.yml::plan` | **pull_request only**, deliberately | (none) | `DOPPLER_TOKEN` (one read: `HCLOUD_TOKEN_READONLY`). No R2 state key since 2026-12-28 (#14331) | **none on state** — plans the PR base and head against an empty local backend | **A.** This is the job the whole Tier-A design is built around: `-refresh=false`, a read-only Hetzner token, and inert placeholders for the Doppler, R2 and GitHub providers (ADR-241 entry of 2026-12-28) |
| `jump-dial-probe.yml::probe` (#10582 PR-B) | workflow_dispatch (owner-dispatched, no `schedule:` trigger) | **`ssh-bridge`** (`main`-only, 0 reviewers) | `DOPPLER_TOKEN_SSH_BRIDGE` → `soleur-ssh-bridge/prd` via `.github/actions/cf-tunnel-ssh-bridge` | **read** — SSH host-key/reachability dial probe | **B (narrow)** — SSH bridge credentials only, `main`-only |
| `workspaces-luks-cutover.yml::preflight` (#10582 PR-B) | workflow_dispatch | **`ssh-bridge`** (`main`-only, 0 reviewers) | `DOPPLER_TOKEN_SSH_BRIDGE` → `soleur-ssh-bridge/prd` via `.github/actions/cf-tunnel-ssh-bridge` | **read** | **B (narrow)** — SSH bridge credentials only, `main`-only |
| `workspaces-luks-cutover.yml::cutover_dry_run` (#10582 PR-B) | workflow_dispatch (`mode == 'dry-run'`) | **`ssh-bridge`** (`main`-only, 0 reviewers) | `DOPPLER_TOKEN_SSH_BRIDGE` → `soleur-ssh-bridge/prd` via `.github/actions/cf-tunnel-ssh-bridge`; `DOPPLER_TOKEN` → `HCLOUD_TOKEN_READONLY` | **read** — dry-run only | **B (narrow)** — SSH bridge credentials only, `main`-only |
| `workspaces-luks-cutover.yml::cutover_apply` (#10582 PR-B; formerly `::cutover`) | workflow_dispatch (`mode == 'cutover'`) | **`workspaces-luks-cutover`** (reviewer-gated, `main`-only) | `DOPPLER_TOKEN_SSH_BRIDGE` → `soleur-ssh-bridge/prd` via `.github/actions/cf-tunnel-ssh-bridge`; `DOPPLER_TOKEN` → `HCLOUD_TOKEN_READONLY` alone (a volume-id lookup; no read/write fallback since #9927 item 8b, 2026-10-20) | **write** on host (read-only on Hetzner) | **B** — reviewer-gated Tier-B environment for host-side LUKS cutover mutation |
| `workspaces-luks-verify.yml::verify` (#10582 PR-B) | schedule, workflow_dispatch | **`ssh-bridge`** (`main`-only, 0 reviewers) | `DOPPLER_TOKEN_SSH_BRIDGE` → `soleur-ssh-bridge/prd` via `.github/actions/cf-tunnel-ssh-bridge` | **read** — read-only LUKS verify probe | **B (narrow)** — SSH bridge credentials only, `main`-only |
| RETIRED 2026-10-12: `web-host-reboot.yml::reboot` (#9372) | workflow_dispatch only; job-gated `github.ref == 'refs/heads/main'`; `needs: validate` | **`web-platform-infra-apply`**, with job concurrency `web-1-swap` | `DOPPLER_TOKEN_INFRA_PRIVILEGED` through `.github/actions/infra-credentials` (`HCLOUD_TOKEN`, R2 state `AWS_*`), plus the marker-config token bound to the never-pooled step only; `terraform init` and `terraform state pull` only (no plan, apply or `-target`) | **write** — one `POST /servers/{id}/actions/reboot` for the allow-listed web-2 server, after every refusal; the four steps that run repo code beyond the loader (never-pooled, snapshot, reboot, summary) each run under an `env -i` allow-list; `validate` and the re-check step refuse a re-run (`github.run_attempt` must be 1) | **B** — a new consumer of the Tier-B Hetzner write token. The environment's only reviewer is the owner's own login with `prevent_self_review` off (measured 2026-10-07), so the approval's independence is a rule, not a platform control (ADR-241 dated section 2026-10-07; two-party question: #8044) |
| RETIRED 2026-10-12: `web-host-reboot.yml::observe` (#9372) | same run (`needs: reboot`, `!cancelled()` and a non-empty anchor output; a cancelled run starts no poll) | (none) | `BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}` repo secrets only; no credential action, no Doppler, no Hetzner token | **read** — Better Stack rows through `scripts/web-host-reboot-evidence.sh grade` | **A**-class: references no Tier-B secret and is not classified by the census; listed because "it reads Better Stack" is the wrong discriminator |

*Dated note, 2026-10-07 (#9372), on `web-host-reboot.yml`:* the two rows above are a new Tier-B consumer for a dispatch-only soft reboot of one allow-listed host, retiring with the web-2 rebirth workflow (rebirth runbook, closing row 5; mark the rows retired then). The loader exports the whole Tier-B project into the gated job's later steps (`TF_VAR_doppler_token_tf`, a workplace-scope Doppler token, among them), so the never-pooled, snapshot, reboot and summary steps each run under an `env -i` allow-list of what they need, pinned by `apps/web-platform/infra/web-host-reboot-workflow.test.sh`. A 403 on the POST names the loader's legacy arm (it exports the read-only Hetzner token first). Operations: [web-host-reboot.md](./web-host-reboot.md).

*Dated note, 2026-10-12 (#9372), on `web-host-reboot.yml`:* both rows above are retired: the workflow was deleted on 2026-10-12 with the web-2 rebirth workflow (ADR-263 addendum 2026-10-12, ADR-241 entry 2026-10-12). The rows are kept so the tier inventory stays readable; the `web-platform-infra-apply` environment and the Tier-B secrets they used are shared with live workflows and are unchanged.

### Group 4 — App-token minters and the remaining `prd_terraform` readers

| `workflow.yml::job` | Triggers reaching the job | `environment:` today | Credential(s) used | Read or write | Tier after |
|---|---|---|---|---|---|
| `board-status-sync.yml::sync` | `issues`, `pull_request` | (none) | `DOPPLER_TOKEN` → `GITHUB_APP_ID` + `GITHUB_APP_PRIVATE_KEY` inline mint | **write** — mints an installation token and writes board Status | **B** by the rule, and the highest-exposure row in this table: a write-capable App mint reachable from `pull_request`. **This is why O1b exists** — it gets its own least-privilege `soleur-board` App (`apps/web-platform/infra/github-board-app-manifest.json`) whose credentials stay Tier A, rather than a Tier-B carrier it cannot reach from a PR event |
| `build-inngest-bootstrap-image.yml::bump-cloud-init-pin` (re-tiered by #9262) | workflow_dispatch only — #9262 removed the `push: tags` trigger (ADR-232 A5), so every build is dispatched from `main` | **`infra-privileged`** (#9262) | `DOPPLER_TOKEN_INFRA_APP` (since 2026-10-03, #9321; `DOPPLER_TOKEN_INFRA_PRIVILEGED` from #9262 until then) → `.github/actions/mint-infra-app-token`, which reads `GITHUB_INFRA_APP_ID` / `GITHUB_INFRA_APP_PRIVATE_KEY` from its default source, the narrow project `soleur-infra-app`, config `prd` (no `doppler-project` input; before 2026-10-03 the fixed source was `soleur-infra-privileged`); installation `166065653`, scoped to `permissions: {"contents":"write","pull_requests":"write"}`, `repositories: soleur` | **write** — scoped `contents:write` + `pull_requests:write` installation token of the `soleur-infra` App | **B** — App token for writes. **Before #9262:** push (tags) and workflow_dispatch, no `environment:`, `DOPPLER_TOKEN` → `.github/actions/mint-soleur-ai-app-token` (renamed `mint-infra-app-token` in #9262; project `soleur`, config `prd_terraform`), unscoped |
| `weakness-miner.yml::open-pr` (added 2026-10-11, #9454 item 4, ADR-285) | schedule (Sunday 06:00 UTC), workflow_dispatch; job-gated `github.ref == 'refs/heads/main'`; `needs: mine`, a job that holds no environment and no secret and hands over one file (the digest) | **`infra-privileged`** | `DOPPLER_TOKEN_INFRA_APP` → `.github/actions/mint-infra-app-token` (default source `soleur-infra-app`/`prd`), installation `166065653`, scoped to `permissions: {"contents":"write","pull_requests":"write"}`, `repositories: soleur`, passed to `.github/actions/bot-pr-with-synthetic-checks` as `pr-token`; the job's `GITHUB_TOKEN` (`contents: read`, `checks: write`) posts the synthetic check-runs only | **write** — a branch push, a PR, and arming auto-merge for one digest file, all as the App | **B** — the third narrow-source consumer of the mint composite (the fourth caller overall). The job runs no inline script (the miner runs in `mine`), so no content-producing step shares it with the credential |
| `scheduled-provider-skills-sync.yml::open-pr` (added 2026-12-12, #14052, ADR-347) | schedule (Tuesday 10:23 UTC), workflow_dispatch; job-gated `github.ref == 'refs/heads/main' && needs.check.outputs.updated_count != '0'`; `needs: check`, an unprivileged job that downloads/scans upstream tarballs and hands over only `providers.lock.json` + `report.json` | **`infra-privileged`** | `DOPPLER_TOKEN_INFRA_APP` → `.github/actions/mint-infra-app-token` (default source `soleur-infra-app`/`prd`), installation `166065653`, scoped to `permissions: {"contents":"write","pull_requests":"write"}`, `repositories: soleur`; pushed via `GIT_CONFIG_COUNT` (never argv, ADR-280) and revoked in an `if: always()` step | **write** — pushes `ci/provider-skills-sync` and opens/updates a human-reviewed PR for `plugins/soleur/providers.lock.json` (never arms auto-merge) | **B** — the fourth narrow-source consumer of the mint composite (the fifth caller overall). Upstream tarball parsing and `skill-security-scan` run strictly in the unprivileged `check` job |
| `build-inngest-bootstrap-image.yml::build` | workflow_dispatch (the `push: tags` trigger was removed by #9262) | (none) | `DOPPLER_TOKEN_PRD` | **read** | **A** — `prd` root config |
| `mint-inngest-bootstrap-tag.yml::mint` (added by #4326; re-tiered by #9262) | push to `main` (paths), workflow_dispatch; job-gated `github.ref == 'refs/heads/main'` | **`infra-privileged`** (#9262) | Two, never in one step: `DOPPLER_TOKEN_INFRA_APP` (since 2026-10-03, #9321; `DOPPLER_TOKEN_INFRA_PRIVILEGED` from #9262 until then) → `.github/actions/mint-infra-app-token` (default source `soleur-infra-app`/`prd`; before 2026-10-03 the fixed source was `soleur-infra-privileged`/`prd`), installation `166065653`, scoped to `permissions: {"actions":"write"}`, `repositories: soleur`, minted BEFORE the tag step and read only by the dispatch step (then revoked); and the job's `GITHUB_TOKEN` (`contents: write`) for the tag write only | **write** — a tag ref, then one `workflow_dispatch` | **B** — a push-to-`main` job, so the `main` policy admits it. **Before #9262:** no `environment:`, and its App step read the soleur-ai key from `prd_terraform` through `DOPPLER_TOKEN`, so O10's sentinel would have failed it with `verdict=legacy_app_key_evicted` before any tag was cut (ADR-232 §8) |
| `cutover-inngest.yml::cutover` (generation anchor) | workflow_dispatch, push | **`inngest-cutover`** | Since 2026-09-24 the G3 generation anchor (`GET /v1/servers?name=soleur-inngest`) on op=resume (op=arm, op=reflush and op=luks-* also consumed it until they were retired, #9927 item 8, 2026-11-05), which reads `HCLOUD_TOKEN_READONLY` alone (no read/write fallback since #10891, 2026-10-23; `scripts/lint-hcloud-token-readonly-no-fallback.sh` keeps one from returning) | **read** on the Hetzner side; no Terraform | **A** for the Hetzner read → `HCLOUD_TOKEN_READONLY`; keeps its Tier-B environment gate |
| `cutover-inngest.yml::cutover` (`op=backup`, split from the row above 2026-10-08, #8767; re-plumbed to Tier B by #9755 on 2026-10-28) | workflow_dispatch | **`inngest-cutover`** (the `environment:` ternary lists rollback, resume, backup and archive-stale-apps, the last since #12742 with no credential step of its own, its write riding the deploy-channel webhook trio; arm, reflush and luks-cutover were retired by #9927 item 8 on 2026-11-05, and `luks-rollback` by #8285 PR B) | `DOPPLER_TOKEN_INFRA_PRIVILEGED` → `.github/actions/infra-credentials` (the `if: inputs.op == 'backup'` step, no `doppler-token-legacy`) → `HCLOUD_TOKEN` job env (`${HCLOUD_TOKEN:-}`), masked with `::add-mask::` immediately after the read and shape-checked before first use; the response body is never printed, only the HTTP code | **write** — a Hetzner `create_image` | **B** — the read/write name lives in `soleur-infra-privileged`/`prd` and arrives only on a reviewer-approved backup dispatch |
| `git-data-cutover.yml::cutover` | workflow_dispatch | **`web-platform-infra-apply`** | `DOPPLER_TOKEN_PRD`, `DOPPLER_TOKEN`, **`DOPPLER_TOKEN_GIT_DATA_ROOT`** | **read** of all three; host-side cutover write | **B** — it holds `DOPPLER_TOKEN_GIT_DATA_ROOT`. Since #9294 PR-2 the job ALSO runs the Tier-B loader (privileged mode, both token inputs) in the flip, rollback and redeploy modes for the webhook trio, behind a fail-closed trio preflight; the whole-project export that follows is an accepted, recorded residual (ADR-241, 2026-10-23 amendment). It already declares a Tier-B environment, and an environment secret overrides a repository secret of the same name |
| `git-data-cutover.yml::wipe` (added 2026-10-14, #10138) | workflow_dispatch; `mode` is `wipe_check`, `wipe`, `wipe_finish` or `snapshot_clear`, and the `cutover` job is skipped for all four (`snapshot_clear` loads no Tier-B credential and makes no provider write: it uses `DOPPLER_TOKEN_PRD` only to write the host-key pin, and the git-data root key for one ssh session) | **`web-platform-infra-apply`** | `DOPPLER_TOKEN`, `DOPPLER_TOKEN_PRD`, `DOPPLER_TOKEN_GIT_DATA_ROOT`, and `DOPPLER_TOKEN_INFRA_PRIVILEGED` through `.github/actions/infra-credentials` (one loader call, with only the Tier-B token: `doppler-token-legacy` is omitted, so only the Tier-B arm can run) | **write** — `mode=wipe`: one detach and one delete of the allow-listed plaintext volume `soleur-git-data-store`; `mode=wipe_finish`: no detach and at most one delete (none when the volume is already absent). The loader's `HCLOUD_TOKEN` is a value source in exactly two steps; every read uses `HCLOUD_TOKEN_READONLY`. `mode=wipe_check` only reads | **B** — the first loader consumer in `git-data-cutover.yml`: the `::cutover` row above only checks that the Tier-B secret is present and never calls the loader, and it is not edited. Every step after the loader runs under an `exec env -i` allow-list, a credential reaches a child on stdin, and the job's only remote `uses:` is `actions/checkout`, pinned by SHA (the two local actions are composite with no `post:` hook; ADR-241, amendment 2026-10-14). Runbook: `git-data-luks-cutover-5274.md`, "The wipe" |
| `inngest-key-rotate.yml::guard` (added 2026-10-27, #10540) | workflow_dispatch; job-gated on the event; writes nothing (the refusal ladder only) | (none) | `DOPPLER_TOKEN` → the link flag `INNGEST_LINK_TLS` and `HCLOUD_TOKEN_READONLY` from `soleur/prd_terraform` (no fallback to the read/write token), the `BETTERSTACK_QUERY_*` repo secrets, the job's own `github.token` (`contents`, `actions`, `issues` read) | **read** — the Hetzner token is used through `scripts/lib/bearer-curl.sh` (ADR-280) for a server lookup only | **A** — read-only; no Terraform and no environment secret |
| `inngest-key-rotate.yml::apply1` (added 2026-10-27, #10540) | workflow_dispatch; `needs: guard`, run only when the guard's `go` and `run_apply1` outputs are true | **`infra-privileged`** | `DOPPLER_TOKEN_INFRA_PRIVILEGED` through `.github/actions/infra-credentials` (R2 state `AWS_*`, tf-var project), `DOPPLER_TOKEN` tf-var; concurrency group `terraform-apply-web-platform-host` | **write** — Phase 1, the dedicated copy of the Inngest signing and event keys (`mode=plan` stops at the plan gates and applies nothing) | **B** — apply on the web-platform root, already on a Tier-B environment |
| `inngest-key-rotate.yml::reboot` (added 2026-10-27, #10540) | workflow_dispatch; `needs: [guard, apply1]` | **`infra-privileged`** | `DOPPLER_TOKEN_INFRA_PRIVILEGED` through the loader (which exports `HCLOUD_TOKEN`, the Hetzner read/write token, into the job). Only the one reboot step passes `HCLOUD_TOKEN` on, under an `env -i` allow-list; the verify step reads the `BETTERSTACK_QUERY_*` repo secrets and no Hetzner token; concurrency group `deploy-inngest-restart` | **write** — one Hetzner reboot POST per run, no retry; then a read-only verify | **B** — holds the Hetzner write token, already on a Tier-B environment |
| `inngest-key-rotate.yml::apply2` (added 2026-10-27, #10540) | workflow_dispatch; `needs: [guard, apply1, reboot]` | **`infra-privileged`** | `DOPPLER_TOKEN_INFRA_PRIVILEGED` through the loader (R2 state `AWS_*`, tf-var project), `DOPPLER_TOKEN` tf-var; concurrency group `terraform-apply-web-platform-host` | **write** — Phase 2, the app copies of the keys in `soleur/prd`; it never mints a key | **B** — apply on the web-platform root, already on a Tier-B environment |
| `inngest-key-rotate.yml::redeploy` (added 2026-10-27, #10540) | workflow_dispatch; `needs: [guard, apply1, reboot, apply2]`, run only when the guard's `run_redeploy` output is true | (none) — names the deploy-channel trio in a job with no Tier-B environment | `WEBHOOK_DEPLOY_SECRET`, `CF_ACCESS_CLIENT_ID`, `CF_ACCESS_CLIENT_SECRET` repo secrets (the deploy webhook trio; no Doppler, no Hetzner token), the job's own `github.token` (`issues: write`) | **write** — the canary-then-prod fleet redeploy through `track.sh`, no Terraform | **A** — the same tier as the trio's other readers, so it carries the three `tier-a` rows in `tests/scripts/trio-baseline.tsv` (expiry 2026-11-30) and ends with the trio's own move to Tier B (#9294). *Superseded 2026-12-01 (`383dc19865`, #13006):* the environment is **`deploy-channel`** (Tier B, main-only), the credentials come from the narrow loader and not from repo secrets, and no baseline row exists for this workflow |
| `key-rotate.yml::guard` (PR opened 2026-11-02, #11294) | workflow_dispatch; job-gated on the event; writes nothing (a redaction sanity step, then the refusal ladder) | (none) | none: no Doppler credential and no Hetzner or Better Stack credential; the job's own `github.token` (`contents`, `actions`, `issues` read) for run lists, labels and open owner-step issues | **read** — GitHub API reads only | **A** — read-only; no Terraform, no secret |
| `key-rotate.yml::apply` (PR opened 2026-11-02, #11294) | workflow_dispatch; `needs: guard`, run only when the guard's `go`, `run_apply` and `redaction_ok` outputs are true | **`infra-privileged`** | `DOPPLER_TOKEN_INFRA_PRIVILEGED` through `.github/actions/infra-credentials` (R2 state `AWS_*`, tf-var project), `DOPPLER_TOKEN` tf-var; concurrency group `terraform-apply-web-platform-host` for `mode=rotate` only; never names the deploy trio | **write** — the chosen key's `random_id` (and, for the four `inngest_*` secrets, its `doppler_secret`); `mode=plan` applies nothing | **B** — apply on the web-platform root, already on a Tier-B environment (ADR-317) |
| `key-rotate.yml::redeploy` (PR opened 2026-11-02, #11294) | workflow_dispatch; `needs: [guard, apply]`, run only when the guard's `run_redeploy` output is true and the apply succeeded | (none) — names the deploy-channel trio in a job with no Tier-B environment | `WEBHOOK_DEPLOY_SECRET`, `CF_ACCESS_CLIENT_ID`, `CF_ACCESS_CLIENT_SECRET` repo secrets in the `track.sh` step's env only (no `GH_TOKEN`, no Doppler token in that step); the job's own `github.token` (`contents`, `actions` read) for the re-checks | **write** — the canary-then-prod fleet redeploy through `track.sh`, no Terraform | **A** — the same tier as the trio's other readers, so it carries the three `tier-a` rows in `tests/scripts/trio-baseline.tsv` (expiry 2026-11-30) and ends with the trio's own move to Tier B (#9294). *Superseded 2026-12-01 (`383dc19865`, #13006):* the environment is **`deploy-channel`** (Tier B, main-only), the credentials come from the narrow loader and not from repo secrets, and no baseline row exists for this workflow; they are ambient in every step after the loader, not in the `track.sh` step alone |
| `key-rotate.yml::notify` (PR opened 2026-11-02, #11294) | workflow_dispatch; `always()` after a `mode=rotate` whose guard said go | (none) | the job's own `github.token` (`issues: write`); the only job in the workflow with that scope | **write** — files the one `action-required` issue after a write that did not end green and closes a key's earlier open key-rotate issues on `rotate_ok` or `owner_step_pending`, or `rotate_ok_no_redeploy` for a soleur/dev key whose redeploy was skipped (#11927) | **A** — issues only; no credential |
| `inngest-config-drift.yml::compare` | workflow_dispatch | (none) | `DOPPLER_TOKEN` → ClickHouse / Better Stack read credentials from `prd_terraform` | **read** | **A** |
| `scheduled-inngest-health.yml::connector_census` | schedule, workflow_dispatch | (none) | `DOPPLER_TOKEN` — already the read-only token for this config | **read** | **A** |
| `build-inngest-config-bundle.yml::build-sign-publish` | workflow_dispatch | **`inngest-config-signing`** | `DOPPLER_TOKEN_PRD` | **read** | **A** — `prd`, not `prd_terraform` |
| `registry-zot-inventory.yml::inventory` | workflow_dispatch, push | (none) | `DOPPLER_TOKEN_PRD` | **read** | **A** |
| `reusable-release.yml::release` | `workflow_call` | (none) | `DOPPLER_TOKEN_PRD` | **read** | **A** |
| `web-platform-release.yml::migrate`, `::verify-migrations`, `::verify-doppler-secrets`, `::live-verify` | push, workflow_dispatch, workflow_run | (none) | `DOPPLER_TOKEN_PRD` | **read** (plus DB migrations; no Terraform) | **A** — `prd` app config, outside the Tier-B credential set |

### Three things the sweep found that the plan's prose did not carry

1. **`apply-sentry-infra.yml` is a fourth apply root and a second PR-reachable `prd_terraform`
   reader.** Its `plan_pr` job runs on `pull_request` and its `apply` job does a production apply
   with no `environment:`. Both need the same Tier-A / Tier-B split as `infra-validation::plan` and
   `apply-web-platform-infra::apply`.
2. **`scheduled-terraform-drift.yml` has no `schedule:` trigger** despite the name — the reachable
   trigger is `workflow_dispatch`, and the twice-daily fire comes from Inngest (ADR-033). Any step
   below that says "dispatch the drift check" means exactly that, and there is no cron to wait for.
3. **`registry_pull_path_gate` is Tier A, not Tier B.** It carries no `-target` and runs no
   Terraform action; it is a Hetzner existence probe. Its own abort message names
   `registry-luks-recut` rather than itself, which is a copy-paste label worth not being misled by
   when reading its log.

### `environment:` coverage, which is what AC2b asserts

Tier-B jobs that declare **no** `environment:` today, and therefore fail closed the moment O10
removes the legacy fallback (O10 done 2026-10-20; the fallback is removed): `apply-web-platform-infra::apply`, `::inngest_host`,
`::inngest_host_replace`, `::registry_host_replace`, `::registry_region_migrate`,
`::registry_luks_recut`, `::git_data_host_replace`, `::workspaces_luks_cutover`,
`::ci_ssh_token_replace`, `::entrypoint_audit`, `apply-deploy-pipeline-fix::apply`,
`apply-github-infra::apply`, `apply-sentry-infra::apply`, `board-status-sync::sync`,
`scheduled-terraform-drift::drift-check`.
Phase 4 binds each to a member of the Tier-B environment set; the census row is RED until it does.
*Updated 2026-09-30 (#9262):* `build-inngest-bootstrap-image::bump-cloud-init-pin` and
`mint-inngest-bootstrap-tag::mint` (#4326) left this list. Both declare `infra-privileged` and read
`DOPPLER_TOKEN_INFRA_PRIVILEGED`, so the census's G1b/G1c rows now cover them. *Dated note, 2026-10-03
(#9321):* they now read `DOPPLER_TOKEN_INFRA_APP`, which is also an `ENV_SECRETS` member, so G1b/G1c still
cover them; census row G7f pins their call shape. *Dated note, 2026-10-22 (#9927 item 8b review): the list above is the
pre-Phase-4 state and is historical. Every one of the 32 jobs that call the loader now declares a Tier-B `environment:`
(census G1j, which derives the set from the workflow files, so a count written here would go stale).*
*Dated note, 2026-10-23 (Ref #10664): the two orphan sweeps in `scheduled-terraform-drift.yml` left the loader and the `infra-privileged` environment (see their rows in Group 3); census G1j derives its population from the workflow files, so it follows the change without an edit.*
*Dated note, 2026-12-08 (#13623-B): `DOPPLER_TOKEN_R2_ACCOUNT_TOKENS` is the seventh `ENV_SECRETS` member, held on `infra-privileged`. Census row G8e pins that exactly three jobs name it. No inventory row changes.*

`infra-privileged` exists: O0's push apply created it with its `main` policy, and it is referenced
by `apply-web-platform-infra.yml`, `apply-github-infra.yml`, `apply-sentry-infra.yml`,
`apply-deploy-pipeline-fix.yml`, `scheduled-terraform-drift.yml` and, since #9262,
`build-inngest-bootstrap-image.yml` (job `bump-cloud-init-pin`) and `mint-inngest-bootstrap-tag.yml`
(job `mint`). All four Tier-B environments
(`infra-privileged`, `web-platform-infra-apply`, `inngest-cutover`, `workspaces-luks-cutover`) are
live; none carries `DOPPLER_TOKEN_INFRA_PRIVILEGED` until O3.
*Dated note, 2026-09-30 (#9262):* O3 done (measured 2026-09-30: the secret exists on
`infra-privileged`, and on the other three Tier-B environments, all set 2026-09-29).

### No read/write fallback in the Hetzner read-only readers (#9927 item 8b, 2026-10-20)

Four readers of the read-only Hetzner token no longer fall back to the read/write `HCLOUD_TOKEN`: the
loader's legacy arm (`.github/actions/infra-credentials/action.yml`), the PR-plan step "Tier-A plan
credentials (bounded substitutes)" in `infra-validation.yml`, the volume-id lookup in
`workspaces-luks-cutover.yml::cutover`, and (since #10664, 2026-10-23) the generation anchor
`_inngest_server_created_epoch` in `scripts/cutover-inngest.sh`. The fallback was the before-state of O5 and O10; both are done
(measured 2026-10-20 by a names-only listing of `soleur/prd_terraform`: `HCLOUD_TOKEN_READONLY` listed,
`HCLOUD_TOKEN` absent; the O5 write-probe was last recorded 2026-09-29 and was not re-run, because it
calls the Hetzner API). A reader that can reach the destroy-capable token silently stops being read-only
the day the read-only secret goes missing; now it fails by name instead.

What each reader does when the read-only secret is absent, empty or not a plain one-line bearer token:

| Reader | Verdict | Effect |
| --- | --- | --- |
| Loader legacy arm | `::error` `verdict=legacy_hcloud_readonly_absent` (names `privileged_source_missing` as the likelier root cause) or `legacy_hcloud_readonly_unusable` | exit 0, **nothing exported**; each Hetzner consumer fails closed on its own empty token, and the three callers that never touch Hetzner (`apply-github-infra`, `apply-sentry-infra`, `web-host-escrow-diagnose`) are unaffected |
| PR-plan step | `::error` `verdict=pr_plan_hcloud_readonly_absent` or `pr_plan_hcloud_readonly_unusable` | the step fails; nothing reaches `$GITHUB_ENV` |
| `workspaces-luks-cutover` volume lookup | `SOLEUR_CREDENTIAL_REFUSED script=workspaces-luks-cutover reason=readonly_absent` (or `token_shape`) | the step stops before any request and before anything is delivered to web-1 |
| `cutover-inngest.sh` generation anchor (job `DOPPLER_TOKEN`, `prd_terraform`) | `::warning::` `doppler returned nothing for HCLOUD_TOKEN_READONLY in prd_terraform` (empty), the value-free `unusable shape` warning plus marker, or the 401/403 warning naming the variable sent | the anchor is `__UNREADABLE__`; `op=resume` refuses (exit 1) and writes nothing (`op=arm`, `op=reflush` and `op=luks-cutover` did the same until they were retired, #9927 item 8, 2026-11-05). Empty read: check the Doppler read (auth or network) first and re-dispatch if that was transient; restore the secret (owner, step O5) only when it is truly absent. Unusable shape: the stored value is not a plain one-line bearer token, so re-mint it (owner, step O5). 401/403: the read-only token was rejected, so verify the stored token is still valid before re-dispatching |

**Break-glass: an incident PR needs a plan, or a rollback needs the lookup, and a verdict above fired.** Find the first
column of the row for the reader that fired, then do the steps in order. The verdicts are `::error` annotations on the run, not only log
lines: `gh api repos/jikig-ai/soleur/check-runs/<job_id>/annotations --jq '.[]|select(.title=="infra-privileged")|.message'`.
The loader legacy arm exits 0, so the job can stay green until a consumer fails: read the annotation, not the run conclusion.

| Reader that fired | Which credential it uses to read `prd_terraform` | First check | Then |
| --- | --- | --- | --- |
| Loader legacy arm (`legacy_hcloud_readonly_*`) | the Tier-A `DOPPLER_TOKEN` (`DP_LEGACY`); the arm is reached because the job's Tier-B environment secret `DOPPLER_TOKEN_INFRA_PRIVILEGED` is missing or empty | restore the environment secret (mint and set by O3) | if the environment secret is fine, step 2 |
| PR-plan step (`pr_plan_hcloud_readonly_*`) | the repo-level Tier-A `DOPPLER_TOKEN` directly; **no environment secret is involved** | re-run once; check the `DOPPLER_TOKEN` repo secret and Doppler status (this read cannot tell absent from rejected from unreachable) | step 2 |
| `workspaces-luks-cutover` lookup (`readonly_absent`, `token_shape`) | the same repo-level Tier-A `DOPPLER_TOKEN`; **no environment secret is involved** | as the PR-plan row | step 2 |

1. (Per the table.) Do not mint a Hetzner token until the first check is done: a rejected or unreachable Doppler read prints the
   same "absent" text, and a re-mint would be the wrong remedy.
2. Mint a **new** read-only token in the Hetzner console by the O5 procedure and store it in `prd_terraform` **before** deleting the
   old one; never mint it as read/write. An agent can do everything except the console mint (token creation has no API), so the
   one owner action is: create a read-only token in the Hetzner console and hand it over through the owner's own terminal. After
   it is stored (stdin, never argv), run the O5 write-probe (it must answer `forbidden`) before relying on it.
3. If the verdict is `*_unusable` or `token_shape`, treat the stored value as possible tampering, not only as a typo: the
   branch-nameable `DOPPLER_TOKEN_WRITE` repo secret can write `prd_terraform` until operator step O11, so read the config's activity
   log (names and timestamps only) before re-minting.
4. There is no path that substitutes the read/write token, and none should be added in an incident: a destroy-capable token on a
   read path is exactly what this change removes. No read/write Hetzner token exists in Tier A at all now (O10 done), so
   a legacy-arm job cannot write to Hetzner; a Hetzner-writing job depends solely on its Tier-B environment secret. Since
   #9755 (2026-10-28) no executable code reads the old read/write name through `doppler secrets get` at all: `scripts/cutover-inngest.sh`'s
   `op=backup` arm — the last reader, allowlisted until then — now reads the loader-delivered `$HCLOUD_TOKEN` env behind the `inngest-cutover`
   environment (the same shape `git-data-cutover.yml` uses), and `scripts/lint-hcloud-token-readonly-no-fallback.sh` is a pure
   zero-tolerance ratchet with no allowlist (see the ADR-241 2026-10-28 entry for the missed-deadline retrospective).

Residuals, stated plainly: a read/write token stored under the read-only name is undetectable by these readers; the control is
the O5 write-probe, **last recorded 2026-09-29 and not re-run in this change**, so that residual is stated and not bounded in
time (re-run the write-probe before the next token re-mint, owner action). The census guards the invariant with G1g (no read of a
Tier-B name from `prd_terraform` that the scanner can see: a literal name in a `run:` body with `-c prd_terraform` or a
`DOPPLER_CONFIG` env; quoted names, variable names, `doppler run -- printenv` and `secrets download` forms are not scanned) and G1j
(every job that calls the loader declares a Tier-B `environment:`, so the legacy arm is reachable only in the degraded state of a
missing environment secret; G1j does not prove each job takes the Tier-B arm). The orphan sweeps in
`scheduled-terraform-drift.yml` (`rung2-rehearsal-orphan-sweep`, `inngest-rehearsal-orphan-sweep`) no longer use the loader (changed
2026-10-23, Ref #10664): each reads `HCLOUD_TOKEN_READONLY` alone, and each sends a `notify-ops-email` message when a step after checkout
fails, so a red sweep (an unreadable secret, an unreachable API, a filer that could not file) reaches a person. Since 2026-10-24
(Ref #10952) each sweep also proves the token can see the pinned production volume before it lists, and the `orphan-sweeps-checkin` job
posts one Sentry check-in (slug `scheduled-orphan-sweeps`, `ok` only when both sweeps succeeded) and sends a `notify-ops-email` on every
slot where either sweep is not `success`, so a failed checkout, a cancel or a timeout now reaches a person too. Stated residuals:
the monitor was created unrouted under the two-PR rule and was then DESTROYED by the #6590 silence-doctrine prune
(feat-observability-vendor-eval PR-B — the routing follow-up #10972 is OBE: the tracker asked for a routed monitor and got a removed one), so a missed or failed slot reaches a person ONLY through the
notify-ops-email paths — the check-in still posts to the pruned slug (void-post per spec NG4), while
the aggregator email and the sweeps' own emails share one mail key — a dead key silences every surviving cover together since the destroyed monitor was the only signal that did not use it; if the aggregator itself never runs nothing is sent from it; an unproven identity suppresses the orphan listing
for that run; `ok` means job success and not delivery (a dead scratch-config filer plus a rejected email in one run still reads `ok`);
and the sole-copy job still has no check-in (#10430).

### Triage — the orphan sweeps (added 2026-10-24, Ref #10952)

Keyed on what the run or the mail shows. Commands are read-only and print names or counts, never values; run them in your own terminal.

- **Error slug `orphan_sweep_project_identity_unproven` (email subject "cannot prove the production volume is visible to this token"):** read `identity_http` and `identity_reason` in the email. `401`/`403` means Hetzner refused the token; the owner re-issues it (this workflow cannot). `404` is not measured to separate a deleted volume from a token of another project: list the server names the token sees, `doppler secrets get HCLOUD_TOKEN_READONLY --plain --project soleur --config prd_terraform | { read -r t; printf 'header = "Authorization: Bearer %s"\n' "$t" | curl -sS --max-time 30 -K - 'https://api.hetzner.cloud/v1/servers?per_page=50' | jq -r '.servers[].name'; }`, and compare with the production server names the Terraform root declares. The `sole-copy-protection-check` p1 issue is the primary page for a gone volume. On a 404 day up to four messages arrive for one slot: each sweep's failure email, the aggregator email and that issue.
- **Same slug, `identity_reason=id_mismatch` or `malformed`, or an `identity_http` other than 401/403/404 (for example 400):** Hetzner answered, but the answer did not match the pinned volume or could not be read. This is the stale-pin shape after a recreate (use the "volume recreated" checklist in `inngest-luks-cutover-6894.md`) or an API change; nothing here says the token is wrong.
- **Error slug `orphan_sweep_project_identity_unreachable` (`identity=unreachable`):** Hetzner did not answer the identity request after two attempts (`identity_reason` is `transport` for no answer, `http` for a 429 or 5xx); nothing is claimed about the token's project. Re-run `gh workflow run scheduled-terraform-drift.yml --ref main` once Hetzner status is green.
- **Email "Orphan sweep did not complete (rung-2 X, inngest Y)" with a result of `failure` and no named slug in either sweep's log:** a step before the sweep (checkout, the Doppler install) failed, or a step hit its own timeout. Open the run, read the first failed step of each sweep, and `gh run view <id> --json jobs --jq '.jobs[] | {name, conclusion}'` for the conclusions. A `cancelled` result means a deliberate cancel or a job-level timeout.
- **No mail at all for a slot, or `gh run list --workflow scheduled-terraform-drift.yml --limit 10 --json databaseId,conclusion,createdAt,event` shows no run for the slot, or a `cancelled` run with no jobs:** either no run started (a pending run replaced in the `terraform-drift` concurrency group starts no jobs, so it also sends no email; the same slot is then missing on `scheduled-heartbeat-reconcile` too) or the mail path is down. For a missing run, re-dispatch from main. The sweeps' emails and the aggregator's share one mail key, so a dead key silences all of them — the Sentry monitor `scheduled-orphan-sweeps` was destroyed by the #6590 PR-B prune (#10972 OBE) and was the only monitoring path that did not use that key; if independent cover is wanted back, the vehicle is reopening the prune verdict, not this runbook.
- **A sanctioned volume recreate:** the sweeps (and the sole-copy probe) stay red until the id pin is bumped; use the "volume recreated" checklist in `inngest-luks-cutover-6894.md`.

## Operator Sequence (canonical copy — verbatim from the plan)

> One cell differs from the plan: O5's expected string is `forbidden`, not `token_readonly` (Hetzner's wording changed; measured 2026-09-29, #8209). Everything else below is verbatim.

Reproduced verbatim from `knowledge-base/project/plans/archive/20261013-051752-2026-09-22-feat-evict-privileged-terraform-credentials-plan.md` §Operator Sequence. This runbook is the canonical copy; the plan section is its origin. There is no O9 — the numbering skips it. Rows and cells marked "added by #9262" or "changed by #9262" are not from that plan: their origin is `knowledge-base/project/plans/archive/20261004-100500-2026-09-30-infra-retier-pin-bump-and-automint-to-infra-privileged-plan.md` §Operator Sequence addition.

<!-- markdownlint-disable MD034 -->
**Conventions.**

- `R=jikig-ai/soleur`.
- No step prints a value. A value moves shell variable → stdin: `v="$(doppler secrets get K … --plain)"; printf '%s' "$v" | …; unset v`. Command substitution strips the trailing newline that `--plain` emits (measured: `doppler secrets get … --plain | od -c` ends in `\n`). A bare pipe would store that newline.
- Every token mint first lists and revokes a token of the same name (`doppler configs tokens -p … -c … --json | jq -r '.[] | select(.name=="<name>") | .slug'`), so reruns are idempotent. The slug of each **old** token to revoke later is recorded in the bootstrap ledger (names and slugs, never values).
- Steps marked **(irreversible)** must not be reordered.
- The runbook `infra-credential-tiers-8209.md` is the canonical copy. The PR body and the generated bootstrap script link to it.

| # | Step | Exact command(s) | Verify (read-only) | Rollback |
|---|---|---|---|---|
| O0 | Merge the PR. The push apply creates: the `infra-privileged` environment and its `main` policy; the `workspaces-luks-cutover` policy; the empty Doppler project; and the privileged state bucket. It also forgets the 2 `doppler_secret.github_app_*` mirrors and the write-token pair. | merge in GitHub | **Hard gate before O3/O7**, on all four Tier-B environments: `for e in infra-privileged web-platform-infra-apply inngest-cutover workspaces-luks-cutover; do gh api repos/$R/environments/$e --jq '"\(.name) custom=\(.deployment_branch_policy.custom_branch_policies)"'; gh api repos/$R/environments/$e/deployment-branch-policies --jq '[.branch_policies[].name]'; done`. Each must print `custom=true` and `["main"]`. This includes `web-platform-infra-apply`, whose TF state shows drift (M9). If the live value is not `["main"]`, stop. Also run `doppler projects get soleur-infra-privileged --json \| jq -r .name`. **Plus the U1 live-key gate, run immediately before the merge click and again the moment the push apply is green:** (a) `doppler secrets get GITHUB_APP_PRIVATE_KEY -p soleur -c prd --plain \| sha256sum` and the same for `GITHUB_APP_ID` — record both digests **before** the merge in the ledger, and both must be byte-identical afterwards (this is the `prd` runtime key, not the `prd_terraform` one; never compare across configs, they differ by M3); (b) the push apply's plan JSON contains **no** `delete` action for `doppler_secret.github_app_id` or `doppler_secret.github_app_private_key` — `jq -r '.resource_changes[]\|select(.address\|test("^doppler_secret\\.github_app_(id\|private_key)$"))\|"\(.address) \(.change.actions\|join(","))"'` must print `no-op` for both or print nothing at all, and **anything containing `delete` means stop and do not proceed to O1**; (c) **the web app can still mint an installation token**, proved through the App's own runtime path rather than by re-reading Doppler: fire `cron/github-app-drift-guard.manual-trigger` through `POST /api/internal/trigger-cron` (the `soleur:trigger-cron` skill; the event is allowlisted because every entry of `EXPECTED_CRON_FUNCTIONS` is). That handler mints an App JWT from the `prd` `GITHUB_APP_ID`/`GITHUB_APP_PRIVATE_KEY` via `createAppJwtOctokit()` and calls `GET /app` plus the installation-grant diff (`apps/web-platform/server/github/probe-octokit.ts`, `server/github/app-private-key.ts`). A clean run proves the runtime key is intact; a `401` on App-JWT discovery means the key is wrong or gone — **stop and restore before O1**. `cron/oauth-probe.manual-trigger` is the fallback probe, and it also exercises `GET /repos/{owner}/{repo}/installation`. **Dated note, 2026-09-30 (#8609):** limb (a) reads the runtime key from `-p soleur -c prd`. After §Runtime App key (#8609) R-step 6 the key is no longer there: read it from `-p soleur-github-app -c prd`, and treat a not-found from `soleur/prd` as the expected state, not as a changed hash | **Not a plain revert.** A revert deletes the resource blocks, and `prevent_destroy` with them, so the next apply would destroy the project (with O2's secrets), the environment (with O3's secret) and the bucket. Roll back with a follow-up PR that swaps each new resource for `removed { from = … lifecycle { destroy = false } }` and restores the forgotten ones with `import` blocks (both listed in the runbook) |
| O1 | Provide the Tier-B GitHub identity. **Recommended:** create the `soleur-infra` App from the committed manifest `apps/web-platform/infra/github-infra-app-manifest.json` and install it on `jikig-ai` (selected repos). **Allowed alternative** (decision-challenges DC-4): reuse the existing soleur-ai Terraform key under the `GITHUB_INFRA_APP_*` names. That option defers the 403 fix to R6 and keeps a customer-reaching key in Tier B. | manifest flow, with one browser consent (the runbook gives the form-post helper) | `gh api --paginate /orgs/jikig-ai/installations --jq '.installations[]\|select(.app_slug=="soleur-infra")\|.permissions'` | delete the App |
| O1b | Create the least-privilege `soleur-board` App from `apps/web-platform/infra/github-board-app-manifest.json` and install it on `jikig-ai`. Store `SOLEUR_BOARD_APP_ID` and `SOLEUR_BOARD_APP_PRIVATE_KEY` in `prd_terraform` by stdin from the downloaded PEM file, then `shred -u` the file | as O1 | the next `board-status-sync` run carries no `legacy` warning | delete the two names; board sync falls back to legacy until O10 |
| O2 | Populate `soleur-infra-privileged/prd` | `for k in DOPPLER_TOKEN_TF HCLOUD_TOKEN CF_API_TOKEN_R2; do v="$(doppler secrets get "$k" -p soleur -c prd_terraform --plain)"; printf '%s' "$v" \| doppler secrets set "$k" -p soleur-infra-privileged -c prd --silent; unset v; done`, then `GITHUB_INFRA_APP_ID`, `GITHUB_INFRA_APP_INSTALLATION_ID` and `GITHUB_INFRA_APP_PRIVATE_KEY` from O1 by stdin | the names are listed; for each copied name, source and destination hash equal in-process (`[ "$(… \| sha256sum)" = "$(… \| sha256sum)" ] && echo equal`) | `doppler secrets delete … -p soleur-infra-privileged -c prd` |
| O3 | Mint the Tier-B read token and seed the four environments (after O0's hard gate and O2) | `T="$(doppler configs tokens create gha-infra-privileged -p soleur-infra-privileged -c prd --access read --plain)"; for e in infra-privileged web-platform-infra-apply inngest-cutover workspaces-luks-cutover; do printf '%s' "$T" \| gh secret set DOPPLER_TOKEN_INFRA_PRIVILEGED --env "$e" -R $R; done; unset T` | `gh api --paginate repos/$R/environments/$e/secrets --jq '[.secrets[].name]'` shows the name on all four | `gh secret delete … --env $e`; `doppler configs tokens revoke gha-infra-privileged -p soleur-infra-privileged -c prd` |
| O4 | Canary before any eviction. Dispatch from `main`: `scheduled-terraform-drift.yml`, and a **no-op apply** each of `apply-github-infra.yml` and `apply-web-platform-infra.yml` (the runbook names the no-op `apply_target`) | `gh workflow run … -R $R --ref main` | every run carries the `source=tier_b` annotation. Pass means plan exit `0` or `2` (the known drift is expected) **and** the no-op applies are green. The infra App's write scopes are exercised by the apply. `gh api repos/$R/rulesets` confirms the pin-bump identity is in any bypass list it needs | none needed |
| O4b | **U5, the incident-recovery rehearsal.** A no-op apply does not exercise the two paths that recover the product: `web_host_replace` (environment `web-platform-infra-apply`) and `git_data_host_replace` (which declares **no** environment today, so Phase 4 item 1 gives it `infra-privileged`). Both must be proved reachable **before** O10 removes the legacy fallback that is currently hiding any breakage. Dispatch each from `main` in **plan-only** mode: `gh workflow run apply-web-platform-infra.yml -R $R --ref main -f apply_target=web-host-replace -f web_host_key=web-2 -f confirm=REPLACE-web-2 -f reason=tier-b-credential-probe -f plan_only=true`, then the same with `apply_target=git-data-host-replace` and that target's own confirm token. `plan_only=true` (Phase 4 item 1b) makes both jobs run checkout → loader → `terraform plan` → the path's existing gate in **report** mode, then exit 0 **before** any apply, any `-replace`, any SSH and any host contact. It is a strict subset of the real path: nothing that a `terraform plan` does not already do | both runs green; each log carries `source=tier_b` and `plan_only=1`; the gate reports its verdict without aborting; `gh api repos/$R/actions/runs/<id>/jobs --jq '.jobs[].steps[]\|select(.name\|test("Apply"))'` returns **nothing**, proving no apply step ran. If `git_data_host_replace` reports `source=legacy`, its `environment:` is missing or unseeded — **fix before O10** | none; the probe applies nothing. If a run fails, do not proceed to O10: the recovery path is already broken and O10 makes it permanent |
| O4c | **(added by #9262; not in the 2026-09-22 plan.)** Widen the `soleur-infra` App to the committed manifest (adds `actions: write`, `pull_requests: write`) and accept the change on the jikig-ai installation; then prove the re-tiered consumers on Tier B. Preconditions: O1, O3. **Recommended before merging #9262** (merging first is safe — releases fail at the mint step with nothing published until this step is done). Probe precondition: the pin drift guard is green on `main` (AC6 of `apps/web-platform/infra/cloud-init-inngest-bootstrap.test.sh`, which asserts the cloud-init pin equals the semver-max `vinngest-v*` tag merged into `main`), otherwise the probe opens a real (held) pin PR. A separate check, that no mint is pending: `git fetch --tags origin && bash .github/scripts/mint-inngest-bootstrap-tag.sh --dry-run` prints `result=noop` (otherwise an auto-mint's build and bump are due and would overlap the probe) | App settings → Permissions (Actions: Read and write; Pull requests: Read and write) → Save; org → Installed GitHub Apps → soleur-infra → accept (`automation-status: UNVERIFIED` — Playwright route in the #9262 plan's §Apply path, `knowledge-base/project/plans/archive/20261004-100500-2026-09-30-infra-retier-pin-bump-and-automint-to-infra-privileged-plan.md`). After #9262 merges: `gh workflow run build-inngest-bootstrap-image.yml -R jikig-ai/soleur --ref main -f ref=<current max vinngest tag> -f mirror_only=true`. **Writes it performs:** a digest-preserving crane re-copy of the existing GHCR manifest to zot (idempotent), a cosign signature on that digest, and a deployment record on `infra-privileged`; no PR (pin already at max; `--mirror-only` would hold one anyway) | `gh api --paginate /orgs/jikig-ai/installations --jq '.installations[]\|select(.app_slug=="soleur-infra")\|.permissions'` shows `actions:"write"` and `pull_requests:"write"`; `gh run view <id> -R jikig-ai/soleur --log \| grep 'app=soleur-infra installation=166065653'` finds the `app-token` notice in the `bump-cloud-init-pin` job, `gh run view <id> -R jikig-ai/soleur --json jobs --jq '.jobs[]\|select(.name=="bump-cloud-init-pin")\|.conclusion'` prints `success`, and the bump ends `result=noop`. If the build job goes red for a zot/tunnel reason the bump is skipped and the probe proved nothing — re-run after the registry is healthy. The mint job's admission: `gh run list -R jikig-ai/soleur --workflow mint-inngest-bootstrap-tag.yml --event push --branch main -L1 --json headSha,conclusion` shows #9262's merge SHA and `success`; its token path is proven end to end by the next real auto-mint's notice | Step rollback: revert the two permissions in App settings; the jobs then fail at the mint step with nothing published. Code rollback: `git revert` of #9262 works until O10. Between O10 and the earlier of #8609 R-step 6 and O13's App-key delete, it works only with O10's rollback (dropping the `prd_terraform` override), and the reverted jobs then mint with the soleur-ai RUNTIME key inherited from `prd`. After either, fix-forward only (restore the App permissions, or rotate the `soleur-infra` key in `soleur-infra-privileged/prd`). Before reverting, close and delete any open `soleur/inngest-pin-*` PR authored by `soleur-infra[bot]`; after reverting, also revert O4c's two permissions so the manifest and the live App match. If the App token path is dead, the pin fallback is a pin PR written by a human (a human author passes CLA) |
| O5 | Mint `HCLOUD_TOKEN_READONLY` (Hetzner **Read** permission; console-minted, no API) and store it in `prd_terraform` by stdin from a 0600 file, then `shred -u` the file | as described | `curl -s -X DELETE -H @"$HDR" "https://api.hetzner.cloud/v1/ssh_keys/$NOPE" \| jq -r .error.code` must print `forbidden` (Hetzner said `token_readonly` when this was written; measured `forbidden` on 2026-09-29, #8209), where `NOPE=999999999` is an id chosen NOT to exist and `$HDR` is a 0600 file holding the auth header so the token never reaches argv. **The id matters.** This probe proves a token cannot write by ASKING IT TO WRITE, and it runs precisely when you are not yet sure which token you pasted — so on the branch it exists to catch (you pasted the read/WRITE one) it must not succeed. Against a real id it would: this check previously named `ssh_keys/1`, and a wrong paste would have DELETED that key from production. Against a nonexistent id both branches are inert — read-only gets `403 forbidden` (permission is evaluated before the lookup), read/write gets `404 not_found` and destroys nothing. Any code other than `forbidden` — including `not_found` — is inconclusive: stop, you are holding a writable token. Then confirm the token still READS: a GET on `/v1/servers` returns `200` | delete the name |
| O5b | **R7, the state key.** Mint a bucket-scoped **read-only** R2 token for `soleur-terraform-state` (ADR-130: operator-minted). Move the current read/write pair into Tier B as `TF_STATE_AWS_ACCESS_KEY_ID`/`TF_STATE_AWS_SECRET_ACCESS_KEY` (O2 pattern). Then replace `prd_terraform` `AWS_*` with the read-only pair | as described | the O4 canary is green again, and its apply writes state. A PR plan is green. With the Tier-A pair, `PutObject` to a scratch key returns `403` and `GET` of `web-platform/terraform.tfstate` returns `200` | restore the read/write pair into `prd_terraform` `AWS_*` (the source is still in Tier B) |
| O6 | Move `DOPPLER_TOKEN_WRITE` to Tier B | `v="$(doppler configs tokens create gha-prd-terraform-write -p soleur -c prd_terraform --access read/write --plain)"; printf '%s' "$v" \| gh secret set DOPPLER_TOKEN_WRITE --env infra-privileged -R $R; unset v` | environment secret listed; the next push apply's `Verify DOPPLER_TOKEN_WRITE present` step passes | `gh secret delete DOPPLER_TOKEN_WRITE --env infra-privileged -R $R` |
| O7 | Move `DOPPLER_TOKEN_GIT_DATA_ROOT` to its environment | `v="$(doppler configs tokens create gha-git-data-root-read -p soleur-git-data-root -c prd --access read --plain)"; printf '%s' "$v" \| gh secret set DOPPLER_TOKEN_GIT_DATA_ROOT --env web-platform-infra-apply -R $R; unset v` | a `git-data-cutover.yml` dry run from `main` reads `role=git-data-auth` as before | `gh secret delete DOPPLER_TOKEN_GIT_DATA_ROOT --env web-platform-infra-apply -R $R` |
| O8 | Migrate the git-data root-key state, and in the same dispatch apply the 2 custody forgets. Mint a bucket-scoped R2 token for `soleur-terraform-state-privileged`. Disable `apply-git-data-root-key.yml` behind a `trap` that re-enables it on any exit. Copy the object server-side (the runbook's `--aws-sigv4` `x-amz-copy-source` helper, which prints no key). **Then** set `GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID`/`…_SECRET_ACCESS_KEY` together; the loader treats the pair as all-or-none and refuses a half-set pair. Then set the repo variable `GIT_DATA_ROOT_STATE_MIGRATED=1` (`gh variable set`), after which the loader refuses the legacy bucket. Re-enable the workflow and dispatch it from `main` | runbook §State migration | Compared in-process, printing only `equal`: `sha256`, `lineage` and `serial` of source and destination. With the Tier-A pair, `GET` on the new object → `403`. The dispatch plans **exactly 2 forgets** (`github_actions_secret.doppler_token_git_data_root`, `doppler_service_token.git_data_root_read`) under arm `8209_custody_forget`, applies them and reads `git_data_root_state=privileged` | before the dispatch: unset the pair and the variable, and the legacy bucket works. After the dispatch the old object is stale: the rollback only goes forward (fix the new bucket's credentials). A forget changes only state, so no import is needed |
| O10 | Evict from Tier A **(irreversible)**. Preconditions: O1b, O3, O4, O5, O5b and O8 all done; **added by #9262:** #9262 merged and O4c done | `for k in DOPPLER_TOKEN_TF HCLOUD_TOKEN CF_API_TOKEN_R2; do doppler secrets delete "$k" -p soleur -c prd_terraform --yes; done`; `printf '%s' EVICTED_SEE_ADR_241 \| doppler secrets set GITHUB_APP_PRIVATE_KEY -p soleur -c prd_terraform --silent` | the three names are absent; `[ "$(printf '%s' "$(doppler secrets get GITHUB_APP_PRIVATE_KEY -p soleur -c prd_terraform --plain)" \| sha256sum)" = "$(printf '%s' EVICTED_SEE_ADR_241 \| sha256sum)" ] && echo equal`; a PR touching `apps/web-platform/infra/` is green; push apply, drift and board sync are green; **changed by #9262** (this limb read "and the pin bump are green", which tests nothing unless a build happens to run): re-run O4c's `mirror_only` probe after the sentinel is set — its `bump-cloud-init-pin` job is green with the `app-token` notice (`app=soleur-infra installation=166065653`) | re-set the three from Tier B (O2 pattern); `doppler secrets delete GITHUB_APP_PRIVATE_KEY -p soleur -c prd_terraform` drops the override |
| O11 | Delete the old repo secrets and revoke the old tokens **(irreversible)**. Preconditions: O6, O7 and O8 | **First resolve each slug back to its name (U4).** A slug is opaque and the ledger is the only thing that binds it to a token; a wrong slug on the `soleur-git-data-root` line revokes the token the **running** git-data host uses to reach its root key. For each project/config pair, print the full name↔slug table and require an exact name match before revoking: `doppler configs tokens -p soleur-git-data-root -c prd --json \| jq -r '.[]\|"\(.name)\t\(.slug)"'` — the slug to revoke **must** be the row whose `name` the ledger recorded (the old `gha-git-data-root-read`, **not** the O7 mint of the same name, which is why O7's mint is listed first in the ledger with its creation timestamp, and not the git-data **host** boot token). Abort if the table shows two rows with the ledger's name, or none. Repeat for `-p soleur -c prd_terraform`. Then: `gh secret delete DOPPLER_TOKEN_GIT_DATA_ROOT -R $R`; `gh secret delete DOPPLER_TOKEN_WRITE -R $R`; `doppler configs tokens revoke <confirmed slug> -p soleur-git-data-root -c prd`; `doppler configs tokens revoke <confirmed slug> -p soleur -c prd_terraform` | `gh api --paginate repos/$R/actions/secrets --jq '[.secrets[].name]'` lacks both; the cutover dry run and the push apply are still green. **Plus the git store's own health (U4), which the CI dry run does not test** — the dry run carries its own credential and proves nothing about the running store. Read it from the observability layer and from the store's own endpoint, with no operator shell on the host: (a) the git-data heartbeat and its dedicated Better Stack log source (#7772) are still reporting, queried read-only with the established idiom `doppler run -p soleur -c prd_terraform -- bash -c 'printf "Authorization: Bearer %s\n" "$BETTERSTACK_API_TOKEN_READONLY" | curl --disable --noproxy "*" -sS --max-time 30 --header @- https://uptime.betterstack.com/api/v2/heartbeats'`; (b) `gh workflow run scheduled-terraform-drift.yml -R $R --ref main` — its `heartbeat-live-reconcile` job reads Better Stack's live heartbeats and is the existing instrument for a host going dark; (c) a `git ls-remote` against one repository through the store's normal endpoint returns refs. Run all three within minutes of the revoke, while a rollback is still cheap | mint again and re-set (this re-opens the reach; last resort). If the **host's** token was revoked by mistake, mint a replacement of the same name into the same project/config and redeliver it to the host before its next restart — the host keeps running on its cached environment until then, and that window is the whole rollback budget |
| O12 | Delete the git-data root-key object from `soleur-terraform-state` **(irreversible)** | runbook §State migration, delete step | a Tier-A listing no longer shows the key | none |
| O12b | **U3, the host-read service tokens. A read-only gate on O13's `DOPPLER_TOKEN_TF` revocation — no action, and O13 does not start until it passes.** Terraform, running as `DOPPLER_TOKEN_TF` (a workplace **personal** token), created the Doppler service tokens the production hosts read their own configuration with: `doppler_service_token.git_data` (`git-data-luks-boot`, `git-data-luks.tf:161`), `doppler_service_token.ghcr_minter` (`ghcr-minter-write-*` on `soleur/prd`, `ghcr-minter-doppler-token.tf`, anchor `resource "doppler_service_token" "ghcr_minter"`) and `doppler_service_token.registry` (the zot boot token, `zot-registry.tf:299`). The question O13 must not assume the answer to: **does revoking the creating personal token invalidate the service tokens it created?** | (1) Enumerate the creator-bound set from state, not from memory: `terraform state list \| grep '^doppler_service_token\.'` in each root, and record every name in the ledger. (2) Settle the vendor behaviour **on the vendor side**, not by inference: Doppler's service-token documentation on token lifecycle and ownership, plus a written confirmation from Doppler support quoting the token names, filed in the runbook §Rotation as the citation for this step. A service token is a distinct object with its own slug and its own config scope, so the expected answer is that it survives; **an expected answer is not a confirmed one, and this step is what turns one into the other.** (3) A live negative control, which is decisive on its own: mint a throwaway `read` service token with a **second, disposable** personal token, revoke that personal token, then read a secret with the service token. A `200` proves no cascade; a `401` proves there is one and **O13's `DOPPLER_TOKEN_TF` revocation must not run** until every host token above has been re-minted by a surviving identity | n/a — nothing is changed |
| O13 | Rotate each public-branch-reachable credential (R5, **required**), **one at a time**: set the new value in Tier B → run the O4 canary → only then delete the old value. Order: Hetzner R/W; `CF_API_TOKEN_R2` (Cloudflare roll API, piped); `DOPPLER_TOKEN_TF` (new personal token, then revoke the old — **gated on O12b**); the R2 read/write state key; finally **delete the soleur-ai App key that `prd_terraform` held** (App settings → Private keys; no API exists) | runbook §Rotation. **Two additions.** (a) **After the `DOPPLER_TOKEN_TF` revocation (U3):** prove each host still reads its own config, because O12b establishes the expectation and this establishes the fact. Read it from CI and from the observability layer, never from an operator shell on the host: each host's Better Stack heartbeat and log source still report (the O11 read-only query), `scheduled-terraform-drift.yml`'s `heartbeat-live-reconcile` is green on a `main` dispatch, a `git ls-remote` against the store returns refs, and a `docker pull` of the current pin from ghcr succeeds. **Then force the case a cached environment hides:** the tokens under test are *boot* tokens, so a live host keeps working on the environment it already read. Dispatch `apply-web-platform-infra.yml` with `apply_target=entrypoint-audit` for the CI-side read, and schedule the real proof — the next host replace, dispatched from `main` through the workflow — as a deliberate, announced step rather than letting it arrive during an unrelated incident. O12b's negative control is what makes this a confirmation rather than the first time the question is asked. (b) **Before the App-key click (U2):** the two soleur-ai keys are distinguishable **only** by fingerprint, and the App settings UI lists fingerprints, so compare rather than guess. Compute the Terraform key's fingerprint from the value the operator captured to a 0600 file at the start of O13 — GitHub shows the SHA-256 of the DER public key, so `openssl rsa -in "$f" -pubout -outform DER \| openssl dgst -sha256 -binary \| base64` — and compute the **runtime** key's the same way from `doppler secrets get GITHUB_APP_PRIVATE_KEY -p soleur -c prd --plain`. The two **must** differ (M3 says they do; if they match, the two configs are not holding distinct keys and the whole delete is wrong — stop). Delete **only** the row whose fingerprint equals the `prd_terraform` one, and `shred -u` both files. (c) **After the `DOPPLER_TOKEN_TF` revocation:** list the Tier-B project's tokens — `doppler configs tokens -p soleur-infra-privileged -c prd --json \| jq -r '.[].name'` must print exactly `gha-infra-privileged`. `DOPPLER_TOKEN_TF` is a workplace personal token that can mint service tokens in this project, a branch-reachable copy of it existed from O0 to O10, and O12b expects a service token to survive the revocation of the token that minted it — so any other name is a token minted in that window: revoke it and open the breach-triage path. **Dated note, 2026-09-30 (#8609), on (b):** after §Runtime App key (#8609) R-step 6, compute the runtime key's fingerprint from `-p soleur-github-app -c prd`, not `-p soleur -c prd`; before R-step 6 both hold it. The row to delete is still the one equal to the `prd_terraform` fingerprint, which R-step 0 of that section also recorded | AC16's per-credential `401`/verify-failure probes. **Plus, immediately after the App-key delete (U2):** the runtime key must still work — a JWT signed with the **`prd`** key gets `200` from `GET /app` (`slug=soleur-ai`), a runtime **installation-token mint** succeeds on a `jikig-ai` installation, and the `cron/github-app-drift-guard.manual-trigger` probe from O0 runs clean. The old **Terraform** key's JWT must get `401` from the same `GET /app`, which is AC16's first limb; a `401` from *both* means the runtime key was deleted — **page immediately**, every connected user is disconnected | each old value stays valid until its own delete. The App-key delete has **no rollback**: GitHub cannot restore a deleted private key, only issue a new one. If the runtime key was the one deleted, recovery is: generate a new key in App settings, write it to `prd` (`GITHUB_APP_PRIVATE_KEY`, by stdin from the downloaded PEM), `shred -u` the file, restart the web app, and re-run the O0 mint check. **Dated note, 2026-09-30 (#8609):** after §Runtime App key (#8609) R-step 6, never write a key back to `prd` — it is branch-readable there, so the key would be burned. The recovery is R-step 7's short recovery in that section: store the new key in `soleur-github-app/prd` and ship a release |

**Order constraints** (the bootstrap ledger enforces them):

- O2 precedes O3.
- O0's hard gate precedes O3 and O7. **Its U1 limb (the `prd` App-key hashes, the no-delete plan
  assertion and the installation-token mint) is a stop, not a note: a `delete` on either
  `doppler_secret.github_app_*` address, or a changed `prd` hash, halts the sequence at O0.**
- O3 and O4 precede O5b, O10 and every later step.
- **O4b precedes O10.** Between O3 and O10 the legacy fallback hides a broken recovery path, and
  O10 is what removes the fallback. *(Added note 2026-10-23: O10 done 2026-10-20; the fallback is removed. The bullet itself is the plan's verbatim text.)* Rehearsing both host-replace paths after O10 would be
  rehearsing them for the first time during an incident.
- **O12b precedes O13's `DOPPLER_TOKEN_TF` revocation.** If the vendor answer or the negative
  control shows a cascade, the host boot tokens are re-minted by a surviving identity first.
- **O11's name↔slug confirmation precedes each `doppler configs tokens revoke`,** and its
  post-revoke git-store health read follows within minutes.
- **O13's App-key fingerprint comparison precedes the click,** and its runtime proof follows
  immediately. This is the one irreversible step with no rollback.
- **O4c precedes O10** (added by #9262). Before O4c the `soleur-infra` App lacks `actions:write` and
  `pull_requests:write`, so the auto-mint and the pin bump fail at their mint step; O10's pin-bump
  verify limb re-runs O4c's probe, which can only pass once O4c is done. The chain is **#9262 merge
  → O4c → O10 → O13's `DOPPLER_TOKEN_TF` rotation → #8609 R-step 1** (§Runtime App key gates R-step 1
  on #8209 O10 done **and** O13's `DOPPLER_TOKEN_TF` rotation done). O4c's App widening may run
  before the merge; its probe dispatch runs after it.
- O1b, O5 and O5b precede O10. Without O5 the PR plan's Hetzner fallback is empty. *(Dated note, 2026-10-20, #9927 item 8b: O5 and O10 are both done and the PR plan no longer has a fallback; an absent read-only token now FAILS the plan step by name. See "No read/write fallback in the Hetzner read-only readers" above.)* Without O1b,
  board sync mints with the sentinel. The fallback refuses the sentinel with
  `verdict=legacy_app_key_evicted`.
- O6, O7 and O8 precede O11.
- O8 precedes O12.
- The evidence limbs of the prior-exposure assessment (Phase 5 item 5) precede O12 and O13. The
  Actions logs expire at 90 days.
- O13's last delete (the App key) follows O10 and a green O4.
- Merging (O0) and stopping there leaves every workflow on the legacy path, which is today's
  behavior.

**Dated note, 2026-09-30 (#9262), on O13.** O13's App-key delete concerns only the `soleur-ai` key
that `prd_terraform` held. #9262 does not change it: after #9262 no inngest-release job reads that
key, because both mint the `soleur-infra` App from `soleur-infra-privileged/prd`. #9262 mints no
Doppler token either: both jobs reuse `DOPPLER_TOKEN_INFRA_PRIVILEGED`, the O3 token
`gha-infra-privileged`. *(Dated 2026-10-03, #9321: superseded; once the switch change merges both jobs
hold only `DOPPLER_TOKEN_INFRA_APP`, the read token `release-app-mint` of `soleur-infra-app`, and no longer
the O3 token.)* **Reconciling O13(c) with #8609 (#9263).** §Runtime App key R-step 2 stores
`GITHUB_APP_RUNTIME_DOPPLER_TOKEN` in `soleur-infra-privileged/prd`. That value is a **secret**
holding a service token of the `soleur-github-app` project (`web-host-github-app-read`, which R-step
8 lists under `-p soleur-github-app -c prd`). It is not a service token of `soleur-infra-privileged`,
so O13(c)'s listing (`doppler configs tokens -p soleur-infra-privileged -c prd`) must still print
exactly `gha-infra-privileged`. Any change that mints a second token **in** `soleur-infra-privileged`
must update O13(c)'s expected set in the same change. Separately,
since #9263 every holder of `DOPPLER_TOKEN_INFRA_PRIVILEGED` can read `GITHUB_APP_RUNTIME_DOPPLER_TOKEN`,
and that now includes the two unattended jobs #9262 re-tiered (ADR-241 Amendment log, #9262). *(Dated
2026-10-03, #9321: after the switch change merges those two jobs no longer hold that token; only the
other Tier-B jobs, including `apply-github-infra.yml::apply`, do.)*

**Dated note, 2026-10-01 (#9360), on O4 and O13.** After O10, `apply-github-infra.yml` failed at its
`prd_terraform` App-key fetch (`verdict=legacy_app_key_evicted`, run 36839787788), so O4's
`apply-github-infra` no-op has been red since O10, and every O13 sub-step re-runs the O4 canary. The
chain is therefore **O10 → #9360 merged and its proof run green → O13**. #9360 moves the job to the
soleur-infra App (ADR-241 Amendment log, 2026-10-01). O4's bypass-list limb stays **open for the
marketplace ruleset** until #9361 lands: its App bypass actor is still soleur-ai, so a manifest write
made as soleur-infra is refused with a 409. That is the known gap, not a fault of the canary.

**One rendering defect is inherited from the verbatim source, and is recorded rather than
silently repaired.** O11's verify cell contains a single UNESCAPED `|` — the shell pipe in
`printf "Authorization: Bearer %s\n" "$BETTERSTACK_API_TOKEN_READONLY" | curl …` — while every
other pipe in the table is written `\|`. GitHub therefore splits that one row into six cells
instead of five, so O11's rollback text appears shifted. **The command is correct as written**:
the pipe is part of it, and that is exactly why it was not escaped away here. Read O11's row as
four fields regardless of how the table renders it. Escaping it is a correction to make in the
plan and here together, not in one copy.
<!-- markdownlint-enable MD034 -->

## State migration

*Dated note, 2026-12-14 (#13199 P4):* this whole section is historical, a one-shot #8209 procedure (O8 and
O12; see the 2026-12-13 note at its end). Its snippets set `ACCOUNT` to the legacy account and read
`SRC=soleur-terraform-state` there. From the merge of PR #14137 the shared state bucket is read and written on
the Soleur account and the legacy copy is stale until its T+30 deletion, so do not re-run these snippets; the
current procedure is [r2-soleur-account-move-13199.md](r2-soleur-account-move-13199.md).

The one state object `web-platform/git-data-root-key/terraform.tfstate` moves from
`soleur-terraform-state` to `soleur-terraform-state-privileged`. This section is what O8 and O12
refer to.

**Why it moves at all.** A distinct **key** inside a **shared** bucket was never isolation:
listing `soleur-terraform-state` with the Tier-A `prd_terraform` `AWS_*` pair returns all seven
state objects, this one included (plan M7). That object holds the SSH private key that is root on
the host storing every connected user's repositories. The Tier-A pair is bucket-scoped
(`ListBuckets` returns `AccessDenied`), so a bucket it is not scoped to is genuinely out of reach
rather than merely un-referenced.

**No key is ever printed, and no key reaches `argv`.** Every call below reads its credentials from
a `curl` config file created with `umask 077`, passed as `-K "$CFG"`. That is the same discipline
as O5's `-H @"$HDR"` header file, and it is stronger than `--user "$AK:$SK"`, which would put the
secret in the process table for anything on the machine to read.

### The credential the copy needs

A server-side copy is a single request that **reads the source and writes the destination**, so it
needs one credential scoped to **both** buckets. Neither the Tier-A pair (source only, and
read/write until O5b makes it read-only) nor the O8 bucket-scoped destination pair can do it alone.
Mint a **temporary** R2 API token scoped to exactly the two buckets — Object Read on
`soleur-terraform-state`, Object Read & Write on `soleur-terraform-state-privileged` — use it for
this section only, and delete it at the end. ADR-130: no credential held here can mint a
bucket-scoped R2 token programmatically, so this one comes from the Cloudflare dashboard like the
others.

```bash
set -euo pipefail
umask 077

ACCOUNT=4d5ba6f096b2686fbdd404167dd4e125
EP="https://$ACCOUNT.r2.cloudflarestorage.com"
SRC=soleur-terraform-state
DST=soleur-terraform-state-privileged
KEY=web-platform/git-data-root-key/terraform.tfstate

# The temporary two-bucket pair goes into a 0600 curl config and nowhere else.
CFG="$(mktemp)"; chmod 600 "$CFG"
trap 'shred -u "$CFG" 2>/dev/null || rm -f "$CFG"' EXIT
{
  printf 'aws-sigv4 = "aws:amz:auto:s3"\n'
  printf 'user = "%s:%s"\n' "$R2_TMP_ACCESS_KEY_ID" "$R2_TMP_SECRET_ACCESS_KEY"
  printf 'silent\nshow-error\ndisable\nnoproxy = "*"\n'
} > "$CFG"
unset R2_TMP_ACCESS_KEY_ID R2_TMP_SECRET_ACCESS_KEY
```

`aws-sigv4 = "aws:amz:auto:s3"` is the R2 form: R2's region is the literal `auto`. `curl` computes
and sends `x-amz-content-sha256` itself for the empty body, so it is not set by hand here.

### The server-side copy (O8)

```bash
# PUT the destination object with x-amz-copy-source — the bytes never transit this machine.
code="$(curl -K "$CFG" --fail-with-body \
  -X PUT "$EP/$DST/$KEY" \
  -H "x-amz-copy-source: /$SRC/$KEY" \
  -o /dev/null -w '%{http_code}')"
[ "$code" = "200" ] && echo copied || { echo "copy failed: $code"; exit 1; }
```

A `200` with a `CopyObjectResult` body is success; the body is discarded to `/dev/null` because it
is not needed and printing bodies is how a state object ends up in a terminal scrollback. Any other
code stops the sequence: O8 is reversible only while both objects exist.

### The equality proof — `sha256`, `lineage` and `serial`, printing only `equal`

The state object contains the root key. It is compared **in process** and only the verdict is
printed. Nothing here writes the object to disk.

```bash
# (1) byte-identity
a="$(curl -K "$CFG" --fail-with-body "$EP/$SRC/$KEY" | sha256sum | cut -d' ' -f1)"
b="$(curl -K "$CFG" --fail-with-body "$EP/$DST/$KEY" | sha256sum | cut -d' ' -f1)"
[ "$a" = "$b" ] && echo equal || { echo differ; exit 1; }
unset a b

# (2) Terraform's own identity fields — lineage and serial — read with jq, never echoed
la="$(curl -K "$CFG" --fail-with-body "$EP/$SRC/$KEY" | jq -r '.lineage')"
lb="$(curl -K "$CFG" --fail-with-body "$EP/$DST/$KEY" | jq -r '.lineage')"
sa="$(curl -K "$CFG" --fail-with-body "$EP/$SRC/$KEY" | jq -r '.serial')"
sb="$(curl -K "$CFG" --fail-with-body "$EP/$DST/$KEY" | jq -r '.serial')"
{ [ "$la" = "$lb" ] && [ "$sa" = "$sb" ]; } && echo equal || { echo differ; exit 1; }
unset la lb sa sb
```

Both limbs are required and neither implies the other. `sha256` alone would pass on two copies of a
**stale** object; `lineage`/`serial` alone would pass on two objects that differ in resource
content. Terraform refuses a state whose `lineage` changed under it, which is the failure this
proves against before the backend is repointed.

### The negative probe, before anything is deleted

```bash
# With the TIER-A prd_terraform pair (a separate 0600 config, $CFG_A), the new object must be
# unreachable. 403 is the expected answer; a 200 means the new bucket is not actually isolated.
curl -K "$CFG_A" -o /dev/null -w '%{http_code}\n' "$EP/$DST/$KEY"
```

`403` (or `404`) passes. `200` stops the sequence — the whole point of the second bucket is that
the Tier-A pair is not scoped to it.

### The delete (O12) — irreversible

Preconditions: O8 landed, the `GIT_DATA_ROOT_STATE_*` pair is set, the repo variable
`GIT_DATA_ROOT_STATE_MIGRATED=1` is set, the dispatch of `apply-git-data-root-key.yml` from `main`
was green against the new bucket, and the two proofs above printed `equal`.

```bash
code="$(curl -K "$CFG" -X DELETE "$EP/$SRC/$KEY" -o /dev/null -w '%{http_code}')"
[ "$code" = "204" ] && echo deleted || { echo "delete returned: $code"; exit 1; }

# Verification: a Tier-A listing no longer shows the key. Names only; no object is fetched.
curl -K "$CFG_A" "$EP/$SRC?list-type=2&prefix=web-platform/git-data-root-key/" \
  | grep -c '<Key>' || true   # expect 0
```

Then delete the temporary two-bucket R2 token in the Cloudflare dashboard, and confirm it is gone
by re-running the copy command and reading `403`.

R2 does not implement the S3 object-versioning API (measured under #7836 and recorded at Art. 30
PA-12 §(f)), so this delete has no vendor-side undo. The destination copy is the only copy from
that moment, which is why the equality proof is a gate and not a formality.

*Dated note, 2026-12-13 (#13199 P3):* O8 and O12 are historical. The object now moves again: its endpoint moves from the legacy Cloudflare account to the Soleur account with PR #14068, same bucket name. The procedure for that move is [r2-soleur-account-move-13199.md](r2-soleur-account-move-13199.md), not this section.

## Rotation

Every credential in the Tier-B set was readable from any branch of a public repository for an
as-yet-undated window. Tiering stops that going forward; **rotation is what makes the past stop
mattering**, and it is required rather than recommended (plan R5, AC16, a CPO condition).

### The invariant

**One credential at a time, and in this shape:** set the new value in Tier B → dispatch the O4
canary from `main` → only then delete the old value. Never two at once: a canary that goes red
after two changes does not say which one broke it, and the rollback budget is the window in which
the old value is still valid.

### Order

| # | Credential | Where the new value lands | Canary | The old value's negative probe (AC16) |
|---|---|---|---|---|
| 1 | Hetzner read/write token | `HCLOUD_TOKEN` in `soleur-infra-privileged/prd` | O4 | `GET /v1/servers` with the old token returns `401` |
| 2 | `CF_API_TOKEN_R2` | `soleur-r2-account-tokens/prd` only. *Dated note, 2026-12-10 (#13873): since R2-O3 (#13623) the copy the loader delivers is the one in `soleur-r2-account-tokens/prd`; set the new value there, and until R2-O4 also here (check 4 of `r2_premerge_checks` must then print `equal`); after R2-O4 set it only there and never re-create this copy.* *Update 2026-12-10 (#13909): R2-O4 done; `r2_premerge_checks` is retired; "here" in the #13873 note above means `soleur-infra-privileged/prd`.* | O4 | the old token fails `GET /user/tokens/verify` |
| 3 | `DOPPLER_TOKEN_TF` (a new **personal** token, then revoke the old one) | `DOPPLER_TOKEN_TF` in `soleur-infra-privileged/prd` | O4 | `doppler me` with the old token returns `401` |
| 4 | the read/write R2 state key (`TF_STATE_AWS_*`) | `TF_STATE_AWS_*` in `soleur-infra-privileged/prd` | O4, whose apply writes state | the old pair's `PutObject` to a scratch key returns `403` |
| 5 | **the `soleur-ai` App key that `prd_terraform` held** — deleted in the App's settings | nowhere; it is a delete, not a rotation | O4 must already be green | a JWT signed with the old Terraform key returns `401` from `GET /app` |

**Step 3 does not start until §O12b below is answered.** **Step 5 is the one irreversible step with
no rollback**, follows O10 and a green O4, and is preceded by the fingerprint comparison in O13(b)
and followed immediately by O13's runtime proof — a `401` from *both* keys means the runtime key
was deleted, and that is a page.

Cloudflare's token **roll** endpoint returns the new value in its response body, so step 2 is piped
straight into `doppler secrets set … --silent` from the shell variable holding it and never
rendered. Hetzner and Doppler personal tokens have no roll API; their new values are minted in the
vendor's own console and arrive by stdin from a 0600 file that is `shred -u`'d after.

### O12b — the determination this rotation's step 3 is gated on

The question, stated so it cannot be answered by assumption: **does revoking the creating personal
token invalidate the Doppler service tokens it created?** Terraform ran as `DOPPLER_TOKEN_TF`, a
workplace **personal** token, and created the service tokens the production hosts read their own
configuration with — `doppler_service_token.git_data` (`git-data-luks-boot`, `git-data-luks.tf`),
`doppler_service_token.ghcr_minter` (`ghcr-minter-write-*` on `soleur/prd`,
`ghcr-minter-doppler-token.tf`; destroyed by #8714 task 5.4, so it drops out of this check) and `doppler_service_token.registry` (the zot boot token,
`zot-registry.tf`). These are **boot** tokens: a live host keeps working on the environment it has
already read, so a cascade would surface at the next restart of a host, not at the revocation.

A service token is a distinct object with its own slug and its own config scope, so the **expected**
answer is that it survives. **An expected answer is not a confirmed one.** This block is where the
confirmation is recorded, and step 3 above does not run until all three rows are filled.

| Limb | How it is established | Recorded result |
|---|---|---|
| (1) The creator-bound set, from state rather than memory | `terraform state list \| grep '^doppler_service_token\.'` in each root; every name goes into the bootstrap ledger | **NOT YET RUN** |
| (2) Vendor-side citation | Doppler's service-token documentation on token lifecycle and ownership (URL + retrieval date), **plus** a written confirmation from Doppler support quoting the token names above (ticket id + the quoted sentence) | **NOT YET RUN** — the citation is filed here verbatim, not summarised |
| (3) Live negative control, decisive on its own | Mint a throwaway `read` service token using a **second, disposable** personal token; revoke that disposable personal token; then read one secret with the service token | **NOT YET RUN** — `200` proves no cascade; `401` proves there is one |

**If (3) returns `401`**, step 3 of the rotation order **must not run** until every host token in
(1) has been re-minted by a surviving identity. If (2) and (3) disagree, (3) governs: it is the
behaviour of the live workplace, and (2) is a description of it.

Nothing in O12b changes anything. It is a read-only gate, and O13 does not start until it passes.

### After step 3, prove the hosts still read their own configuration

O12b establishes the expectation; this establishes the fact. It is read from CI and from the
observability layer, with no shell on any host: each host's Better Stack heartbeat and dedicated log
source still report (the O11 read-only query), `heartbeat-live-reconcile` is green on a `main`
dispatch of `scheduled-terraform-drift.yml`, a `git ls-remote` against the store returns refs, and a
`docker pull` of the current pin from ghcr succeeds. Then force the case a cached environment hides:
dispatch `apply-web-platform-infra.yml` with `apply_target=entrypoint-audit` for the CI-side read,
and schedule the real proof — the next host replace, dispatched from `main` through the workflow —
as a deliberate, announced step rather than letting it arrive during an unrelated incident.

## Runtime App key (#8609)

**This section is the CANONICAL copy of the #8609 operator sequence (R-steps 0–9, ADR-241 D10).** It was moved verbatim from `knowledge-base/project/plans/archive/20261013-051752-2026-09-30-security-evict-runtime-app-key-from-prd-reachability-plan.md` §Operator Sequence, which now points here, and revised in place by the PR-A review (2026-09-30; this section is new in that PR). The generated bootstrap script, `knowledge-base/project/specs/archive/20261013-051752-feat-one-shot-8609-evict-runtime-app-key-prd/bootstrap.sh`, stages every row with a per-command go-ahead and runs each row's verification; it links here and does not restate the reasoning.

**Labels.** The rows below are **R-steps** ("R-step 7" is the GitHub delete). ADR-241's **residuals** R1–R8 are a different namespace ("residual R7" is the state key closed at #8209 O5b). Always write the qualifier.

Every step that writes to production or dispatches a production workflow is shown as the exact
command and runs only after its own go-ahead (`hr-menu-option-ack-not-prod-write-auth`). No secret
value is printed; every `doppler secrets set`/`delete` ends `>/dev/null` and is verified by a
separate read that prints a hash comparison or a count. A read that fails, or returns a shape the
check does not know, is **UNREADABLE / INCONCLUSIVE — never a pass**.

**Gate before R-step 1:** #8209 O10 is done (`DOPPLER_TOKEN_TF` gone from `prd_terraform`) **and** O13's
`DOPPLER_TOKEN_TF` rotation is done (the old personal token revoked). Before that, the new key would
be branch-reachable at birth through `DOPPLER_TOKEN_TF` (architecture review P0). PR-A may merge and
R-step 0 may run before the gate.

**The reads every row uses** (no SSH, no dashboard):

- **web-1 deploy state:** `doppler run -p soleur -c prd_terraform -- bash apps/web-platform/scripts/github-app-key-status.sh`. It prints `github_app_key_source=`, `_fetch=`, `_probe=` plus `tag=`, `exit_code=`, `reason=` and `component=`. "`isolated`/`ok`/`ok`" means all three **and** `exit_code=0`, `component=web-platform` and `tag=v<the version https://app.soleur.ai/health reports>`, so a verdict left by an older or failed deploy cannot pass. Exit 3 (credentials not injected) and exit 6 (the read failed) are UNREADABLE, never a verdict.
- **web-2 boot verdict (Sentry):** the host is named `soleur-web-2` (`server.tf` names hosts `soleur-${each.key}`; the bare `web-2` matches nothing). For each stage `github_app_key_{ok,ok_fallback,rejected,missing,transport,probe_absent,exec_failed}` run `doppler run -p soleur -c prd -- scripts/sentry-issue.sh --host-events soleur-web-2 --stage <stage> --start <YYYY-MM-DDTHH:MM:SS> --end <YYYY-MM-DDTHH:MM:SS>` and take the **newest** event across all seven. **The R-step 5 discriminator:** only `github_app_key_ok` means the isolated key was fetched and accepted. `github_app_key_ok_fallback` means the container runs on the `prd` fallback key (the isolated fetch failed, was withheld or found no token), and it is a **fail**. Exit 77/78 from `sentry-issue.sh` is a token-scope problem: UNREADABLE, not "no event".
- **web-2 boot verdict (Better Stack fallback):** when Sentry has no event or is unreadable, `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 2h --grep GITHUB_APP_KEY_BOOT` and keep the rows with `host_name=soleur-web-2`. The journald line carries the overlay's `source=`/`fetch=` detail; `source=isolated fetch=ok` is the same discriminator. The line is written whatever the Sentry DSN, so its absence means the check never ran.

<!-- lint-infra-ignore start: GitHub exposes no API to list, generate or delete an App private key; these rows name the one gated page action each and automate everything around it -->
| R-step | What | Mechanism | Verification (pass condition) | Rollback |
|---|---|---|---|---|
| R0 | **Key inventory (K0) and park the old key.** Read every private-key row on the App settings page (fingerprint, added date) and record R-step 0's installation-id set from `GET /app/installations`. Pipe `soleur/prd` `GITHUB_APP_PRIVATE_KEY` straight into `doppler secrets set GITHUB_APP_PRIVATE_KEY_RETIRED -p soleur-github-app -c prd_retired --silent >/dev/null` (no file on disk; the host's `prd`-scoped token cannot read `prd_retired`). Compute the DER-SHA-256 fingerprints of the `prd` and `prd_terraform` values in memory. This one-time move parks from `soleur/prd`; every later rotation parks from `soleur-github-app/prd` (§Routine rotation) | Playwright read of the App page; Doppler CLI; `openssl pkey -pubout -outform DER \| openssl dgst -sha256 -binary \| base64` | Every row maps to a holder. **Stop** if the `prd` and `prd_terraform` fingerprints are equal, or a row is unmapped (breach triage); treat a value that does not parse as a key as NOT a key (openssl on it yields `47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU=`, the SHA-256 of empty input, which reads as a distinct fingerprint; a sentinel in `prd_terraform` is expected after #8209 O13) | delete the parked name |
| R0b | **Evidence limbs K1–K3 (CLO, read-only).** Non-`main` run census naming a `prd`-reading token (ids/counts only), Doppler access-log retention and entries for `soleur/prd*`, org audit log for `soleur-ai[bot]` admin actions | `gh api` + Doppler CLI activity logs | Recorded in the new assessment; `API-UNAVAILABLE` is INCONCLUSIVE, not clean | n/a |
| R1 | **New key into the isolated project** (after the gate). **Already done?** Only a `200` from `GET /app` (right slug and id) with the key already in `soleur-github-app/prd` means done; a `401` means generate again; **any other answer (timeout, 5xx, another App) stops the step** — it is not "not done", and generating again would add a live row. Generate a key on the App page (the gated click; Playwright's download directory on `$XDG_RUNTIME_DIR` tmpfs under `umask 077`), then `doppler secrets set GITHUB_APP_PRIVATE_KEY -p soleur-github-app -c prd --silent < "$PEM" >/dev/null`. **The PEM is deleted only after** the read-back fingerprint equals the file's **and** `GET /app` accepts the stored value; on any failure the file stays on tmpfs at mode 0600 (GitHub never shows a private key twice) and the step prints how to resume or abandon. Then clear the browser's download history (`shred` is not relied on — it is not reliable on copy-on-write filesystems or SSDs). Before the store, the raw values of **every** `soleur` config hold no `${soleur-github-app.` reference (count only) — this count, repeated at R-step 6, replaces the dropped R0c scratch-project probe: it runs whether or not Doppler resolves cross-project references | Playwright to the click; Doppler CLI | The fingerprint of the value read back from Doppler equals the downloaded key's and the new row's on the App page; a JWT signed with it gets `200` from `GET /app` with `slug=soleur-ai` and `id=3261325`; the cross-project reference count is `0` | delete the new row + the secret |
| R2 | **Read token into Tier B.** Under `set -o pipefail`: `doppler configs tokens create web-host-github-app-read -p soleur-github-app -c prd --access read --plain \| tr -d '\n' \| doppler secrets set GITHUB_APP_RUNTIME_DOPPLER_TOKEN -p soleur-infra-privileged -c prd --silent >/dev/null`; if the set fails, revoke the just-minted token | Doppler CLI, piped | With the stored value passed through the environment (never `--token`, never shell history): the key it reads has the live key's fingerprint (prints `equal`), and a read of `soleur/prd` with it is refused | revoke the token; delete the Tier-B name |
| R3 | **Deliver to web-1.** A one-line PR bumping `"github_app_runtime_token_generation=N"` in `apps/web-platform/infra/server.tf` (the bootstrap script opens it). A bare `gh workflow run apply-deploy-pipeline-fix.yml` replaces nothing: the `deploy_pipeline_fix` trigger hashes the KEYLESS render plus that generation literal, so every plan context computes the same trigger. Merging fires the opted-in apply | Tier-B job, `environment: infra-privileged`, triggered by the merge (`server.tf` is in its paths filter) | The first run after the merge concludes `success` (not `cancelled` — the shared `terraform-apply-web-platform-host` concurrency group keeps only the newest pending run); its log shows the loader at `source=tier_b`; web-1's infra-config state shows `/etc/default/soleur-doppler-token` with a **changed** digest | set the Tier-B name empty and bump the generation again in a new PR: the file re-renders without the line (SSH-free) |
| R4 | **Ship on the new key.** `gh workflow run web-platform-release.yml --ref main -f bump_type=patch` | release → `ci-deploy.sh` | The web-1 deploy-state read above is `isolated`/`ok`/`ok` for the serving release; `GET /app/installations` with the new key returns a **superset** of R-step 0's installation ids; one installation-token mint on `jikig-ai` returns `201`; `cron/github-app-drift-guard.manual-trigger` and `cron/oauth-probe.manual-trigger` (via `soleur:trigger-cron`) are accepted **and**, five minutes later, Sentry holds **zero** events for `feature:cron-github-app-drift-guard level:[error,fatal]` and for `feature:cron-oauth-probe level:[error,fatal]` over [trigger − 1 min, now] (org discover endpoint, `SENTRY_ISSUE_RO_TOKEN` from `soleur/prd`). Zero errors does not prove the run happened; the drift guard's cron monitor pages on a missed check-in | R-step 3 rollback + release (falls back to the still-valid `prd` key); list failed webhook deliveries for the window (`GET /app/hook/deliveries`) and redeliver them (`POST /app/hook/deliveries/{id}/attempts`) |
| R5 | **Replace standby web-2 from `main`.** Preconditions: web-1 healthy and serving `isolated`/`ok`/`ok`, web-2 not in the traffic path; the image the replace pins (by default web-1's running tag, read from `/health` — input `image_tag`) is R-step 4's release or later, R-step 4's release fanned out to web-2 **before** the replace (its `ci-deploy` wrote the pinned-identity verified-digest record to web-2's `/mnt/data/github-app-key-verified-ref`; `hcloud_volume.workspaces` survives the replace, so the reborn host boots with `vref=match` — without it the boot reports `github_app_key_ok_fallback` with `vref=absent` and the key arrives only at the next fan-out deploy), **and** its baked host-scripts hash equals `local.host_scripts_content_hash` on `main`; cpx22 in stock in hel1. `gh workflow run apply-web-platform-infra.yml --ref main -f apply_target=web-host-replace -f web_host_key=web-2 -f confirm=REPLACE-web-2 -f reason=8609-github-app-token` | Tier-B job, reviewer-gated `web-platform-infra-apply` | The web-2 boot read above, from the dispatch time: the **newest** `github_app_key_*` event for `soleur-web-2` is `github_app_key_ok`. `github_app_key_ok_fallback` fails (the prd fallback key); no event fails (read Better Stack to tell "never ran" from "POST failed"); UNREADABLE fails. Private NIC reachable per the immutable-redeploy learning | web-2 is cattle; re-replace |
| R5b | **Re-pin web-2's SSH host key** (deployment review). A replaced web-2 presents a new host key, and `deploy_pipeline_fix_web2` trusts only the committed pin, so every later `apply-deploy-pipeline-fix` run — web-1's leg included — fails closed until it is re-captured. Run `scripts/capture-web-2-host-key.sh <web-2-ipv4>` (the IPv4 from the Hetzner read of `servers?name=soleur-web-2`; egress in `var.admin_ips`; if not, the operator types `/soleur:admin-ip-refresh` first), commit the pin file in a PR, merge | `scripts/capture-web-2-host-key.sh` + PR | The next `apply-deploy-pipeline-fix` run's web-2 leg is green. **R-step 5b precedes R-step 6** | re-capture |
| R6 | **Evict from `prd`.** Preconditions: AC-R6a and AC-R6b hold; the web-1 deploy-state read **immediately before** is `isolated`/`ok`/`ok` for the serving release (an operator-local or legacy-arm apply between R-steps 3 and 6 would silently strip the line); web-2's newest boot event since R-step 5 is `github_app_key_ok`. Then `doppler secrets delete GITHUB_APP_PRIVATE_KEY -p soleur -c prd --yes >/dev/null`. **Accepted consequences, recorded here:** (1) after this step, rolling back to an older image signed only from a tag (not from a `refs/heads/main` run) gets **no** key: the canary refuses promotion (`canary_github_app_key_missing`) and the running container keeps serving — fail-safe, no outage; roll forward instead. (2) A cosign verification outage (for example a rate-limited pull of the verifier image, `cosign_absent`) now withholds the key, so releases are refused until verification works again; the running release keeps serving. Retry the release; do not restore a key to `prd` | Doppler CLI | Every `prd`/`prd_*` config in `apps/web-platform/infra/doppler-config-inventory.txt` returns not-found, except `prd_terraform` (its own sentinel/override, #8209); raw values in **every** `soleur` config hold no `${soleur-github-app.` reference (count only); Doppler webhooks and syncs on `soleur/prd` listed (`GET /v3/webhooks?project=soleur`, `GET /v3/integrations`); a fresh release is `isolated`/`ok`/`ok` and the R-step 4 probes pass | restore a key to `prd` from the isolated project — this **burns** the new key (branch-readable again): restart at R-step 1 with a fresh key; PR-B may not cite a burned key |
| R7 | **Kill the old key at GitHub.** Preconditions: a release **other than R-step 4's** has shipped on `isolated`; web-1 (deploy state) and web-2 (newest boot event) both report the isolated key after R-step 6; the row's fingerprint equals R-step 0's `prd` fingerprint, **differs** from R-step 1's, and **differs** from R-step 0's `prd_terraform` fingerprint. Delete that row (the gated click) | Playwright to the click | A JWT from the new key → `200` (`slug=soleur-ai`); a JWT from `GITHUB_APP_PRIVATE_KEY_RETIRED` (read from `prd_retired`) → `401`; then delete the parked name; the R-step 4 cron probes clean. **1-hour watch:** Sentry holds **zero** events for `feature:github-app op:generate-installation-token` over [the delete, +1 h]. Every agent git push / PR step mints its token through that function, so the one query covers both | **none** — a wrong delete disconnects every user. Short recovery: generate a key → `doppler secrets set` into the isolated project → release (R-step 3 is not needed; the token is unchanged) → redeliver failed webhook deliveries for the window |
| R8 | **Gate G4** (after #8209 O13's App-key delete, and after R-step 7's 1-hour watch) | Playwright read; Doppler CLI/API; Sentry | R-step 7's mint-failure query returns `0`; the App lists exactly one key, the live one (R-step 1's, or R-step 9's once it ran); `doppler configs tokens -p soleur-github-app -c prd --json \| jq -r '.[].name'` prints exactly `web-host-github-app-read`; `prd_retired` has no token; the project's members hold no service account or group; `GET /v3/webhooks?project=soleur-github-app` lists none and no sync in `GET /v3/integrations` reads `soleur-github-app`. An unreadable Doppler API answer is INCONCLUSIVE, not a pass | n/a |
| R9 | **Closure rotation (gate G3; conditional).** Runs only once G1 and G2 have both closed, and only if the live key was born **before** the later of the two closures (a key that existed while a branch-reachable path to it was open is treated as taken). If R-step 1 ran after both closed, R-step 1 was the closure rotation and R-step 9 records "skipped". Otherwise: park the live key from **`soleur-github-app/prd`** into `prd_retired`; generate one more key and store it as R-step 1 does (PEM deleted only after the read-back and `GET /app` pass); mint a second `web-host-github-app-read` token and store it in Tier B (new before old — the old token could read the new key); R-step 3's push; R-step 4's release; R-step 5's web-2 replace and R-step 5b's re-pin; delete the previous row at GitHub (the gated click); revoke the old token's slug after matching it in the name↔slug table; delete the parked name | Doppler CLI; Playwright to the click; the R-step 3–5b dispatches | A JWT from the new key → `200`; from the parked previous key → `401`; the old token slug is gone and the Tier-B token reads the new key; the key's birth time is later than both closures; after the 1-hour watch, R-step 8's checks pass against the new key | before the delete: restore the parked key to `soleur-github-app/prd` and ship a release. After it: **none**, as R-step 7 |
<!-- lint-infra-ignore end -->

Order: R-step 0 before R-steps 1 and 7 (a delete destroys the "added" date); R-step 0b's K1 before the 90-day Actions
retention; the gate before R-step 1; R-steps 1 → 2 → 3 → 4 → 5 → 5b → 6 → 7 strictly; R-step 8 after R-step 7's 1-hour watch; R-step 9 once G1 and G2 have closed.
Installation tokens minted before R-step 7 are expected to stay valid until their ~1 h expiry; R-step 7's 1-hour
mint-failure query is what confirms it rather than assumes it. **Do not delay R-steps 1–7 for G1/G2:** the old key is
directly readable from `prd` today, R-steps 6 and 7 only remove paths, and the cost of not waiting is at most R-step 9.

### Closure gates G1–G4 (before PR-B)

ADR-241 residual R1 stays **OPEN** — mechanism merged (D10) — until all four hold. PR-B (D2 and D10 → `accepted`,
`Closes #8609`) is **not opened** until G1–G3 are evidenced with links in its body: the two issue closures, and
the live key's birth time compared against their closure times.

| Gate | Holds when | Evidence |
|---|---|---|
| G1 | #9294 is closed: the deploy channel (`WEBHOOK_DEPLOY_SECRET` and the CF Access client pair in `soleur/prd_terraform`) is out of branch reach (Tier B) and rotated. Until then `/hooks/infra-config` can replace `ci-deploy.sh`, the enforcer of D10's gate | `gh issue view 9294 --json state,closedAt` |
| G2 | #9295 is closed: no branch-nameable token can write `soleur/prd`. Until then a Tier-A writer can inject unenumerated names or change the values of allowed ones; the env-class refusal is defence in depth | `gh issue view 9295 --json state,closedAt` |
| G3 | The live key was born after both closures, or R-step 9 has rotated it (and the read token) and the previous key gets `401` | R-step 9's output: birth time vs `closedAt` |
| G4 | R-step 8 passes: old key `401`, one App key, one project token after #8209 O13, no attachments | R-step 8's output |

### Routine rotation (steady state)

After the one-time move, rotating the key is R-step 9's sub-sequence without its G3 condition: park the **current** key from `soleur-github-app/prd` (not `soleur/prd`, which is empty once R-step 6 has run — R-step 0 as written refuses there), generate the new key into `soleur-github-app/prd`, mint the new read token, push it (R-step 3), ship a release so the canary proves the key (`isolated`/`ok`/`ok`), replace web-2 from `main` (R-step 5, then R-step 5b's host-key re-pin), then delete the old row at GitHub with the `401` proof, revoke the old token and delete the parked name. R-steps 2 and 6 are one-time as written: the key never returns to `prd`, and R-step 1's birth gate stays met once #8209 O13 has run.

**The read token rotates with every key rotation**, never on its own schedule, so one release and one web-2 replace cover both. Mint new before revoking old (learning `security-issues/2026-09-25-doppler-token-rotation-with-a-secret-consumer-and-revoke-first-removes-the-blanket-ack.md`): record the current `web-host-github-app-read` slug (names and slugs only), mint a second token of the same name through R-step 2's pipe, deliver it with R-step 3's dispatch, and ship the release and the web-2 replace. Only then revoke the recorded slug, after confirming it against the name↔slug table as O11 does. Revoking earlier strands web-2, whose credentials change only at a replace. R-step 8's token listing (exactly one `web-host-github-app-read`) is the check that the old one is gone.

### Customer GitHub App private-key rotation (#14426)

`CUSTOMER_GITHUB_APP_PRIVATE_KEY` (`soleur-customer`) shares the `ADR-241` D10 Tier-B custody boundary (`soleur-github-app/prd` for the live PEM; `soleur-github-app/prd_retired` for the parked rollback/proof copy `CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED`; non-secret `CUSTOMER_GITHUB_APP_ID` in `soleur/prd`). It is **strictly distinct** from Terraform-managed `customer_github_webhook_secret` (`key-rotate.yml`, inheriting `ADR-241` Residual R8 `#9277`) and from ops `GITHUB_APP_PRIVATE_KEY` (`soleur-ai`). Never rotate `CUSTOMER_GITHUB_APP_PRIVATE_KEY` via `key-rotate.yml`, and never store either `CUSTOMER_GITHUB_APP_PRIVATE_KEY` or `CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED` in `soleur/prd` or any Terraform file (enforced by `test-infra-privileged-tier-census.sh` `G6c3`).

Every stage below runs via `scripts/bootstrap-customer-github-app.sh` (using `scripts/lib/bearer-curl.sh` stdin `--config -`, canonical `https://api.github.com` origin pinning, `GET /app` `slug=soleur-customer` verification, SPKI public-key DER-SHA-256 base64 fingerprints, and shredded `0600` RAM tmpfs). Every mutating stage defaults to dry-run and requires `--apply-doppler` (under per-command operator authorization per `hr-menu-option-ack-not-prod-write-auth`):

1. **Park the live customer PEM into `soleur-github-app/prd_retired`:**

   ```bash
   bash scripts/bootstrap-customer-github-app.sh --stage rotate-key-park
   bash scripts/bootstrap-customer-github-app.sh --stage rotate-key-park --apply-doppler
   ```

   Records `live_fingerprint=<fp_old>`, verifies `soleur/prd` holds neither `CUSTOMER_GITHUB_APP_PRIVATE_KEY` nor `CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED`, refuses to overwrite a stale retired key (`stale_retired_key_present`), and verifies read-back fingerprint parity. If interrupted after parking, re-run with `--resume`.
2. **Generate a replacement key on GitHub for `soleur-customer`:** GitHub exposes no REST API to generate or delete App private keys (`[human-only: org owner via GitHub UI]`: `soleur-customer` App settings -> Private keys -> Generate a private key). Save the downloaded `.pem` into RAM tmpfs (`chmod 600`); never commit it or pass PEM bytes on argv.
3. **Validate and install the new customer PEM into `soleur-github-app/prd`:**

   ```bash
   bash scripts/bootstrap-customer-github-app.sh --stage rotate-key-install --pem-file <ram-tmpfs-path.pem>
   bash scripts/bootstrap-customer-github-app.sh --stage rotate-key-install --pem-file <ram-tmpfs-path.pem> --apply-doppler
   ```

   Requires `CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED` to already match the live key, verifies `GET /app` `200` (`slug=soleur-customer`, `id=CUSTOMER_GITHUB_APP_ID`) **before** writing Doppler, writes via stdin, and verifies read-back SPKI DER-SHA-256 fingerprint + live `GET /app` `200`. Caller's `--pem-file` is never modified or deleted by the script; if post-write verification fails after Doppler accepted the write (`doppler_write=committed_verify_failed`), re-run with `--resume` rather than re-generating a second key.
4. **Runtime pickup gate (mandatory BEFORE deleting the old key on GitHub):**
   Because `ci-deploy.sh` intentionally does not abort ops deploys on a customer overlay error and `github-app-key-probe.mjs` probes `soleur-ai` only, you MUST prove both web hosts picked up the new customer PEM before revoking the old key:
   - Ship a fleet release (`gh workflow run web-platform-release.yml --ref main -f bump_type=patch`) — or, when coupling with a `web-host-github-app-read` token rotation (required if rotating after a suspected host/token compromise; mint new before revoking old per `### Routine rotation (steady state)`), run the R-step 3 generation bump PR, ship the release, replace `web-2` (R-step 5), and re-pin `web-2`'s SSH host key (R-step 5b) before revoking the old token slug.
   - Verify Better Stack `GITHUB_APP_KEY` overlay logs show `class=customer_ok` (and zero `customer_fetch_failed` / `customer_merge_failed`) for **both** `soleur-web-1` and `soleur-web-2`:

     ```bash
     doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 2h --grep "GITHUB_APP_KEY"
     ```

   - Trigger the customer drift guard over HTTP (`POST https://app.soleur.ai/api/internal/trigger-cron` with `{"event":"cron/github-app-drift-guard.manual-trigger"}` via `soleur:trigger-cron`) and confirm `scheduled-github-app-drift-guard` reports `ok` with zero `ci/auth-broken` / `ci/guard-broken` issues and zero Sentry errors for `feature:cron-github-app-drift-guard`.
5. **Revoke the old key on GitHub (`soleur-customer`):** `[human-only: org owner via GitHub UI]` confirm the row's fingerprint matches `retired_fingerprint` from Step 3 and differs from `new_fingerprint`, then delete that old key row.
6. **Prove exact `401` revocation (read-only first) and prune `prd_retired`:**

   ```bash
   # Read-only verification first (proves live 200, 0 tokens on prd_retired, and exact 401 on retired key):
   bash scripts/bootstrap-customer-github-app.sh --stage rotate-key-verify \
     --expect-retired-revoked --expected-retired-fingerprint <retired_fingerprint>

   # After confirming retired_revoked=verified, prune prd_retired under per-command go-ahead:
   bash scripts/bootstrap-customer-github-app.sh --stage rotate-key-verify \
     --expect-retired-revoked --expected-retired-fingerprint <retired_fingerprint> \
     --prune-retired --apply-doppler
   ```

   Verifies live key `GET /app` `200` + `GET /app/installations?per_page=1` `200`, `soleur/prd` clean, `soleur-github-app/prd_retired` holds `0` service tokens, the parked key's SPKI DER-SHA-256 fingerprint equals `<retired_fingerprint>` AND receives exact HTTP `401` (`retry_401=0`), then deletes `CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED` and confirms absence. Remove the local downloaded `.pem` from tmpfs and clear browser download history.
7. **1-hour watch:** Confirm zero Sentry events for `feature:github-app op:generate-installation-token` over `[delete_time, +1h]`.

**Honesty disclosures (CLO Ruling L5):**

- **Doppler secret-version-history (`DL-01`):** Deleting `CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED` from `soleur-github-app/prd_retired` removes the active config entry, but prior secret versions may remain accessible in Doppler's version history depending on plan retention. **GitHub-side key deletion + Step 6's exact `401` proof is the load-bearing cryptographic revocation control**, not Doppler deletion alone.
- **`prd_retired` zero-token invariant:** `soleur-github-app/prd_retired` MUST hold `0` service tokens and `0` active secrets outside an in-progress rotation window (verified by Step 6).
- **CoW/SSD `shred` honesty:** Stage cleanup runs `shred -u -z -n 1` on RAM tmpfs (`/dev/shm` or `XDG_RUNTIME_DIR`). On disk-backed CoW filesystems or SSDs (such as a browser download directory or `--allow-disk-tmp`), `shred` cannot overwrite underlying physical blocks — keep downloaded `.pem` files strictly on RAM tmpfs and treat GitHub revocation as the security boundary.

**Rollback & emergency recovery:**

- **Before Step 5 (old key still valid on GitHub):** Re-install the parked rollback key from `soleur-github-app/prd_retired` back into `soleur-github-app/prd` (dry-run first, then `--apply-doppler`) and redeploy the fleet:

  ```bash
  bash scripts/bootstrap-customer-github-app.sh --stage rotate-key-install --rollback-from-retired
  bash scripts/bootstrap-customer-github-app.sh --stage rotate-key-install --rollback-from-retired --apply-doppler
  ```

  Verifies `GET /app` `200` (`slug=soleur-customer`) on the parked key and `soleur/prd` non-leakage before writing `soleur-github-app/prd`, then verifies read-back SPKI fingerprint + `GET /app` `200`.
- **After Step 5 (wrong key deleted on GitHub):** Immediately generate a fresh replacement key on GitHub (`soleur-customer`) saved to RAM tmpfs (`chmod 600`), install it via `--emergency-replace` (dry-run first, then `--apply-doppler`), ship a release, verify `class=customer_ok` on both hosts + drift-guard `ok`, and recover any dropped customer webhook deliveries using `bash scripts/bootstrap-customer-github-app.sh --stage redeliver-webhooks --since <ISO-8601-UTC>` (see [key-rotation.md](./key-rotation.md)):

  ```bash
  bash scripts/bootstrap-customer-github-app.sh --stage rotate-key-install --pem-file <ram-tmpfs-path.pem> --emergency-replace
  bash scripts/bootstrap-customer-github-app.sh --stage rotate-key-install --pem-file <ram-tmpfs-path.pem> --emergency-replace --apply-doppler
  ```

  `--emergency-replace` is gated on proving the current live key in `soleur-github-app/prd` returns exact HTTP `401` (`retry_401=0`) on `GET /app` (preventing bypass of normal Step 1 parking while a live key still works) while still verifying `soleur/prd` non-leakage, replacement PEM `GET /app` `200` (`slug=soleur-customer`), and post-write read-back parity.

## R2 account tokens: withheld by default (#13199 P3)

`CF_API_TOKEN_R2_SOLEUR` and `CF_API_TOKEN_R2` are account-wide: either one can be turned into S3
credentials for every R2 bucket of its account. The infra-credentials loader therefore withholds
both (plain names and their `TF_VAR_` forms) from every job that does not opt in. The reasoning is
recorded once, in ADR-241's amendment log (2026-12-06, #13199 P3); this section is the operating
manual.

**From #13788's merge (#13623-B, decided 2026-12-08)** an opted-in job gets both tokens from the
isolated project `soleur-r2-account-tokens/prd`, never from `soleur-infra-privileged/prd`. There is no fallback to the
broad copies. Reasoning and reach: ADR-241's 2026-12-08 amendment.

**Do not revert #13615 once any object sits in a `*_soleur` bucket** (for example, once the first
#13199 cutover PR has merged). A revert puts `CF_API_TOKEN_R2_SOLEUR` back into the environment of
every Tier-B job. Fix forward instead.

**The input.** A loader step opts in with `r2-account-tokens: true`. The value must be exactly
`true` or `false`; anything else stops the job (verdict below). `github-app-runtime-token` is held
to the same rule (`github_app_runtime_token_input_invalid`). Opted in today, and pinned by the
census row G8a:

| Job | Value | Why |
|---|---|---|
| `apply-web-platform-infra.yml::apply` | `true` | the push apply refreshes the R2 buckets |
| `apply-deploy-pipeline-fix.yml::apply` | `true` | its post-apply full-root drift plan refreshes them |
| `scheduled-terraform-drift.yml::drift-check` | `${{ matrix.directory == 'apps/web-platform/infra' }}` | only the web-root leg plans them |

**The read-token input (#13623-B).** An opted-in job also passes
`doppler-token-r2-account-tokens: ${{ secrets.DOPPLER_TOKEN_R2_ACCOUNT_TOKENS }}` on the same loader
step. The drift job passes it on its web leg only:
`${{ matrix.directory == 'apps/web-platform/infra' && secrets.DOPPLER_TOKEN_R2_ACCOUNT_TOKENS || '' }}`.
The secret is a read service token for `soleur-r2-account-tokens/prd`, named `gha-r2-account-tokens`
in Doppler, held on the environment `infra-privileged`. Census row G8e pins that exactly the three jobs
above name it, and only on that input.

A job that only reads or writes objects never opts in: it uses a bucket-scoped S3 pair. A job that
targets `doppler_secret.workspaces_luks_header_bucket` or `doppler_secret.workspaces_luks_web_header_bucket`
(they read the R2 bucket resources) needs the opt-in as well.

**What a job that does not opt in gets.** Both names, and both `TF_VAR_` forms, set to the inert
stand-in `0000000000tierAplaceholder0000000000zzzz`. It passes the `cf_api_token_r2_soleur`
validation and the provider's token-length check, so plans that never touch R2 run unchanged, and
it authenticates as nobody. It is not a secret and is not masked. Because the two names are no
longer in the generic export, the Tier-B notice's `exported=` count is 2 lower than before this
change.

**The notice field.** Every loader run that gets past its input checks prints
`r2_account_tokens=<state>` (on the Tier-B notice, the deploy-channel notice and the legacy
warning); an input refusal stops before it:

| State | Meaning |
|---|---|
| `delivered` | opted in, both real values exported |
| `withheld` | not opted in (since #13623-B, whatever the broad project holds), or the deploy-channel or legacy arm (which never deliver, even for an opted-in job); stand-ins exported |
| `absent` | before #13623-B only: not opted in, and neither token was in the Doppler project. A current loader never prints it |
| `refused` | on `::error` lines only: the run stopped; the line names the verdict |
| (no field) | the loader step predates #13615, or the job never ran the loader |

**The `r2_broad_copy_present` warning (#13623, after R2-O4).** No R2 copy belongs in
`soleur-infra-privileged/prd` any more. The loader treats as a copy any stem key: a broad key whose
ASCII-upper-cased name contains `CF_API_TOKEN_R2` (`cf_api_token_r2`, `TF_VAR_cf_api_token_r2`,
`CF_API_TOKEN_R2_OLD`, ...). When that payload holds one with a non-empty value, every Tier-B run not refused before the warning
(the aliased and isolated-read refusals stop a run first) prints
`::warning title=infra-privileged::verdict=r2_broad_copy_present names=<keys>` (names only, sorted,
never a value). The rule reads the NAME only, so a stem key that is not an R2 token draws it too. It
is not a refusal: the generic export skips every such key, so the loader never exports it, and it is
never refused as an alias. Nothing pages on this warning; an issue-filing check is
#13912. Fix: run §R2 alias sweep (names-only) and act on each line it prints.
*Since #13909 (2026-12-10) the deploy-channel arm skips any stem key, silently: that arm has no
`r2_broad_copy_present` warning.* *Removed 2026-12-10
(#13909): the `r2_broad_copies=` field and the `r2_broad_copy_differs` warning (a differing copy is a
present copy); a loader from before that change still prints them. Recovery ref:
`git show 2b999e179dd2:knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`.*

**Refusals, by verdict.**

- `r2_account_tokens_input_invalid` (and `github_app_runtime_token_input_invalid`) — the input is not
  exactly `true` or `false`. Checked before any Doppler call and before anything is written to
  `$GITHUB_ENV`. Fix: set `true` on a job that needs it, or delete the line.
- `r2_name_stem_drift` — a code-edit-only refusal: an entry of the loader's `R2_NAMES` does not
  contain `R2_NAME_STEM` (`CF_API_TOKEN_R2`), so the export skip, the alias exclusion and the
  `r2_broad_copy_present` warning would all miss that name. Checked before any Doppler call and
  before anything is written to `$GITHUB_ENV`; no Doppler or secret change can cause it. Fix: correct
  the constants `R2_NAMES` or `R2_NAME_STEM` in `.github/actions/infra-credentials/action.yml`.
- `r2_account_tokens_absent project=<p> missing=<names>` — opted in, but the named token(s) are not in
  that project's `prd` config (since #13623-B, `soleur-r2-account-tokens`). Nothing was delivered. Fix:
  re-mint the missing token into that project, under its own go-ahead (`CF_API_TOKEN_R2`: §Rotation
  row 2; `CF_API_TOKEN_R2_SOLEUR`: the RE-MINT block in
  `scripts/followthroughs/r2-soleur-token-expiry-13505.sh`). There is no broad copy to copy back:
  R2-O4 deleted the ones R2-O3 copied from.
- `r2_account_tokens_token_missing` — opted in, but the `doppler-token-r2-account-tokens` input is
  empty. The environment secret `DOPPLER_TOKEN_R2_ACCOUNT_TOKENS` is missing or misnamed, or the job
  does not pass it. Nothing was exported. Fix: owner step R2-O1+O2, or add the secret line to the job.
- `r2_account_tokens_read_failed rc=<n> cause=<auth|network|empty|unknown|runner_temp>` — the read of
  `soleur-r2-account-tokens/prd` failed. The other two reads print the same `cause=` set with the
  same meanings: `deploy_channel_read_failed rc=<n> cause=...` (`soleur-deploy-channel/prd`, token
  `DOPPLER_TOKEN_DEPLOY_CHANNEL`) and `privileged_read_failed rc=<n> cause=...`
  (`soleur-infra-privileged/prd`, token `DOPPLER_TOKEN_INFRA_PRIVILEGED`); for those, `auth` means
  re-mint that token. The CLI's stderr goes to a fresh `mktemp`-named file under
  `$RUNNER_TEMP`, is never echoed (only matched against fixed substrings to pick `cause=`), and is
  deleted when the step exits. The CLI exits 1 for a refused token and an outage alike, so `cause=` is
  inferred from those substrings; only the label set is closed. A status code counts only as a whole
  number (so an IPv6 group or a port in a dial error is never read as one). Act on `cause=`:
  - `auth` — the stderr says `Invalid Auth token` or `Unauthorized`, or carries the CLI's `HTTP 401` or
    `HTTP 403`. Doppler rejected the read token: it is revoked or mistyped. Re-mint it (R2-O1+O2 and
    its recovery).
  - `network` — a dial error (`dial tcp`, `no such host`, connection refused or reset), a timeout
    (`timeout`, `timed out`, `deadline exceeded`), a rate limit (`rate limit` or `429`) or a Doppler
    5xx (`500` to `509`). The read did not reach Doppler, or Doppler failed it; the token was not
    judged. Re-run the job once before re-minting anything; if it repeats, check Doppler's status
    page.
  - `empty` — the read exited 0 with an empty payload. Re-run once; if it repeats, check that the
    project's `prd` config exists and holds both names.
  - `unknown` — anything else. A token bound to another project or config usually lands here: Doppler
    answers with its own message, not a status code. Re-run once; if it repeats and Doppler's status
    page is green, re-mint the read token.
  - `runner_temp` — the stderr file could not be created, so nothing reached Doppler. Re-run once.
- `<arm>_read_failed shape=invalid`, for each of the three reads: `deploy_channel_read_failed`
  (`soleur-deploy-channel/prd`), `privileged_read_failed` (`soleur-infra-privileged/prd`) and
  `r2_account_tokens_read_failed` (`soleur-r2-account-tokens/prd`) — the download exited 0 but did not
  return one JSON object of string values. Nothing was printed or exported. Fix: re-run once; if it
  repeats, the Doppler CLI or API output changed: pin or upgrade the CLI (`DOPPLER_CLI_VERSION` in
  the loader's `Install Doppler CLI (pinned)` step, `.github/actions/infra-credentials/action.yml`).
- `r2_account_tokens_unexpected_keys keys=<names>` — the isolated project holds a key other than the
  two R2 names, apart from the loader's exact metadata names (`META_NAMES`: `DOPPLER_PROJECT`,
  `DOPPLER_CONFIG`, `DOPPLER_ENVIRONMENT`, `DOPPLER_TOKEN`, `DOPPLER_API_HOST`,
  `DOPPLER_DASHBOARD_HOST`, `DOPPLER_VERIFY_TLS`; a prefix is not dropped, so a `DOPPLER_TOKEN_TF` copy
  is refused). Fix: delete the stray key from
  `soleur-r2-account-tokens/prd`.
- `doppler_key_probe_failed` — the loader's check for unknown `DOPPLER_`-prefixed keys (the
  staleness probe) failed on a payload that had already passed the shape check, on the deploy-channel
  or the broad read. Nothing was exported. The probe's own `jq` program failed, not Doppler; the usual
  cause is an edit to `META_NAMES` or the probe. Fix: run
  `.github/actions/infra-credentials/infra-credentials.test.sh` (row an.6) and repair the program.
- `r2_account_tokens_token_unrequested` — a job passes the read token but does not opt in, or runs
  on the deploy-channel or legacy arm. The loader refuses it before any Doppler call. Fix: remove the
  secret line, or add the opt-in.
- **No refusal, by ruling: an R2 opt-in on the deploy-channel arm.** A job on the narrow
  deploy-channel arm that sets `r2-account-tokens: true` (and passes no read token) exits 0 with
  `r2_account_tokens=withheld` and the stand-ins; loader row `p_r2_5` pins that. The same mis-wiring
  with `doppler-token-tf: true` is refused (`doppler_token_tf_deploy_channel_arm`). The asymmetry is
  known and accepted (review 2026-12-09, quality Q9; the CTO ruling covers `DOPPLER_TOKEN_TF` only).
  If a deploy-channel job ever needs the R2 tokens, its first plan fails with `Authentication error
  (10000)` and the symptom map below applies (`r2_account_tokens=withheld`).
- `::warning` `r2_broad_copy_present names=<keys>` — not a refusal: a stem key (upper-cased name
  contains `CF_API_TOKEN_R2`) is back in `soleur-infra-privileged/prd` (the paragraph above). Fix: as in that paragraph.
- `r2_account_tokens_legacy_arm` — opted in, but the job ran on the legacy arm, where the tokens are
  never delivered. That arm runs when `DOPPLER_TOKEN_INFRA_PRIVILEGED` is empty in the job: either the
  job has no Tier-B `environment:` (or ran outside `main`), or that environment's secret is missing.
  Fix whichever applies.
- `r2_account_tokens_aliased aliased=<keys>` — another key in `soleur-infra-privileged/prd` holds
  exactly the value of an R2 token, or of a stem key (an alias, upper- or lower-case; since #13909
  trailing newlines are ignored on both sides, as the export drops them), which the generic export would
  hand to every Tier-B job. Nothing was exported. Since #13623-B an opted-in job also compares the
  broad keys against the isolated values. Since #13909 a key whose upper-cased name contains
  `CF_API_TOKEN_R2` is an R2 copy, as for the export skip: it is never refused as an alias, its
  non-empty value joins the compared values, and it draws `r2_broad_copy_present`.
  Fix: run §R2 alias sweep (names-only) first (it shows which stem key holds the value), then delete
  the alias key(s); if a stem key is not an R2 token, rename that key instead. Residuals this check does not catch: a value that merely *contains* a token (the token with anything added: a prefix or suffix, a trailing CR or space, a leading newline, an embedded NUL byte; the checks strip trailing newlines only), and an alias in
  `soleur-deploy-channel` (that arm never reads the R2 values, so it cannot compare them; it does
  skip a lower-case R2 or App-runtime key name), and a copy under a name that does not contain
  `CF_API_TOKEN_R2` (say `CF_R2`) while no stem key with its value is in the payload: a job that does
  not opt in has no value to compare it with, so it exports it. The detection bound in force: the
  `apps/web-platform/infra` leg of `scheduled-terraform-drift.yml` opts in and runs twice daily, so
  within about 12 hours (sooner if an opted-in push apply runs first) it refuses as
  `r2_account_tokens_aliased` a stemless copy of a live isolated value; a stemless key equal to a stem
  key's value in the payload is refused by every Tier-B run (loader test row r2.13 in `.github/actions/infra-credentials/infra-credentials.test.sh`). A stemless key holding a superseded but unrevoked token matches nothing, and
  no check compares it (#13912). Refusing stops only that leg: every job that does not opt in keeps
  exporting the copy until someone deletes the key, and while it stays the leg's plan and token-drift
  scan do not run. That refusal files no issue: the drift job's issue filer (`Create or update drift
  issue`) keys on the plan step's exit code, and a loader refusal stops the leg before the plan runs
  (the loader step has no `id:`). Its signals are the leg's generic `[ERROR] Terraform init failed`
  email (`Email notification (drift/error)`; it does not name the verdict), which is the persistent
  channel, and a Sentry check-in `status=error` on a monitor slug the sibling legs share, so a
  sibling's `ok` can clear it (#13538). Routing it to an issue is #13912.

**Reading the loader's notice (the one query every check in this runbook uses).** The loader's
final Tier-B notice is a space-separated `key=value` line starting `source=`, posted as a check-run
annotation titled `infra-privileged`. Read it from the annotations, never from a bare log grep (the
step's own script text is echoed into the log, so `grep r2_account_tokens=` over a log matches the
script several times), and never from `gh run view --log-failed` (a loader step that succeeded is
not in that output). First the job id, from the run id and the job's name (`gh run view <run>
--json jobs -q '.jobs[].name'` lists them; for the drift matrix leg the name is
`drift-check (apps/web-platform/infra)`):

```bash
JID=$(gh run view <run> --repo jikig-ai/soleur --json jobs -q '.jobs[]|select(.name=="<job>")|.databaseId')
gh api repos/jikig-ai/soleur/check-runs/$JID/annotations \
  --jq '.[]|select(.title=="infra-privileged")|.message|select(startswith("source="))'
```

To test one field, pipe that to `grep -oE '(r2_account_tokens|doppler_token_tf)=[a-z]+'`.
Refusals are `::error` annotations with the same title; they carry `verdict=` and free text after
` — `, and the query above (anchored on `source=`) does not print them: drop the last `select` to see
them.

**Symptom map.** A plan or apply fails with `Error: failed reading R2 bucket` and
`Authentication error (10000)` (Terraform shows no HTTP status). First read the loader state with the
query above.

- `r2_account_tokens=withheld` → the job is missing its opt-in (or ran on the deploy-channel or
  legacy arm). Add it, and its G8a row. Any **new** advisory full-root plan step on the web root must
  opt in too: a quiet 401 there is the one failure this design does not refuse up front (ADR-241
  amendment 2026-12-06, "The one quiet failure").
- `r2_account_tokens=absent` → a loader from before #13623-B: neither token was in the project, and
  the job is also missing its opt-in. Both need fixing.
- `r2_account_tokens=delivered` → the token itself is expired, revoked, or mis-scoped (a live token
  without R2 permission or the right account also returns `10000`). Rotate or re-scope it in place;
  never delete either name, or every opted-in job stops at `r2_account_tokens_absent`. Since R2-O4
  (2026-12-10) the only copy is the one in `soleur-r2-account-tokens/prd`: rotate it there, and never
  re-create it in `soleur-infra-privileged/prd`.
- the job failed on the loader step with `verdict=r2_account_tokens_token_missing` → the environment
  secret is missing or misnamed (R2-O1+O2 not done, or the job lacks the secret line);
  `verdict=r2_account_tokens_read_failed` → act on its `cause=` or `shape=` (above): `auth` is the
  read token; `network`, `empty`, `unknown`, `runner_temp` and `shape=invalid` are a re-run first.
- no `r2_account_tokens=` field → the run used a loader from before #13615.

**Adding a job.** In one PR: the `r2-account-tokens:` line on the job's loader step; since #13623-B,
the `doppler-token-r2-account-tokens:` secret line on the same step and the job's entry in census row
G8e; the job's entry in `R2_OPTIN_EXPECTED` in `tests/scripts/test-infra-privileged-tier-census.sh`; this section's table;
and, if the job widens who can see the tokens, the reach sentence in
`scripts/encryption-posture-ledger.json`. The job must have exactly one loader step, spelled
`./.github/actions/infra-credentials` (census G8b): a second step would export the stand-in over the
real value. No other action may wrap or copy the loader (also G8b).

**The operator lever `scripts/lib/doppler-read.sh tfapply`.** It nests three `doppler run
--preserve-env` layers, outermost `soleur-r2-account-tokens/prd`, so the outermost layer that sets a
name wins. Before any layer runs it lists the R2 project's names with `doppler secrets --only-names`
(no value is printed, stored or exported; the CLI may still fetch values internally, so Doppler's
access log can record a secrets read) and refuses unless they are exactly `CF_API_TOKEN_R2` and
`CF_API_TOKEN_R2_SOLEUR`, besides the three metadata names Doppler generates in every config
(`DOPPLER_PROJECT`, `DOPPLER_CONFIG`, `DOPPLER_ENVIRONMENT`; exact names, not a prefix). Any other
`DOPPLER_*` name is an extra name: a `DOPPLER_TOKEN_TF` copy would shadow the real provider token, and
a CLI setting such as `DOPPLER_API_HOST` would reconfigure the inner layers. This mirrors the loader's
`r2_account_tokens_absent` and `r2_account_tokens_unexpected_keys`. A missing name would otherwise
fall through to the broad project, where a re-added copy would win (R2-O4 deleted the last ones on
2026-12-10), and an extra one would shadow the inner layers. Its
refusals:

- `tfapply refused (r2_names_unreadable)` — the listing failed, was not a JSON object, or `jq` is
  missing. Doppler's own reason is discarded, so a lost login, no access to the project and a network
  failure look the same. Fix: run `doppler secrets --only-names -p soleur-r2-account-tokens -c prd`
  yourself to see Doppler's reason (it prints names only), or install `jq`.
- `tfapply refused (r2_names_mismatch)` with the names it found. Fix: re-mint the missing token into
  that project (`CF_API_TOKEN_R2`: §Rotation row 2; `CF_API_TOKEN_R2_SOLEUR`: the RE-MINT block in
  `scripts/followthroughs/r2-soleur-token-expiry-13505.sh`) or delete the extra name.

Either way nothing ran. `doppler-read.sh run` serves only the projects its callers use, `soleur` and
`soleur-deploy-channel` (exact strings), and refuses any other with `run refused (privileged_project)`
before a Doppler call: it has no `--preserve-env`, so pointed at `soleur-infra-privileged` or
`soleur-r2-account-tokens` it would replace the loader's stand-ins with real values. `get` and `hash`
still accept those projects.

**Retiring a token.** The PR that retires `CF_API_TOKEN_R2` (removing `variable "cf_api_token_r2"`
and the `cloudflare.r2` alias) also drops the name from `R2_NAMES` in
`.github/actions/infra-credentials/action.yml`. Otherwise every opted-in job stops at
`r2_account_tokens_absent`. *Dated note, 2026-12-10 (#13909): keep `R2_NAME_STEM` unchanged
(`CF_API_TOKEN_R2`); narrowing it would re-expose copies of the retired token.*

**Residuals, each with its gating issue** (each blocks #13199):

- #13623 — the two tokens still sit in `soleur-infra-privileged/prd`, which every Tier-B job's
  Doppler token can read directly. Moving them to their own project is necessary, not sufficient.
  When it lands, the delivery path must mask the values itself (today it relies on the Tier-B mask
  loop over the payload).
  *Update 2026-12-08 (#13623-B):* half closed from #13788's merge. From that merge the loader
  reads both tokens from `soleur-r2-account-tokens/prd` and masks every line itself. The broad copies stay until R2-O4, and
  #13623 stays open until then.
  *Update 2026-12-10 (R2-O4):* the broad copies are deleted (#13623 comment 7589411468); #13623 closes after
  #13909 lands. The remaining Doppler-level route to the R2 tokens is the two-hop `DOPPLER_TOKEN_TF` route,
  #13790. A check that files an issue when a broad copy comes back is #13912.
  *Dated note, 2026-12-10 (#13909):* an R2 S3 key pair derived from an account-wide R2 token matches no
  name and no value check of the loader, so the state pair (`TF_STATE_AWS_*`,
  `GIT_DATA_ROOT_STATE_AWS_*`) must be bucket-scoped.
- #13626 — `DOPPLER_TOKEN_TF` is delivered to every Tier-B job, and it is a personal token that can
  read every Doppler project, the R2 tokens' included.
  *Update 2026-12-08:* closes with PR-B's (#13788) withhold, from its merge (§DOPPLER_TOKEN_TF: withheld by default). 35 jobs still get the token; replacing it, or moving it
  into its own project, is #13790. The exact reach is in ADR-241's 2026-12-08 amendment.
- #13627 — closed for the loader's own two steps by PR-A (one route, not every route: what it protects
  is `DOPPLER_TOKEN_INFRA_PRIVILEGED` while the loader holds it). Both loader steps launch
  under `env -u BASH_ENV -u SHELLOPTS -u BASH_XTRACEFD -u ENV -u BASHOPTS -u PS4 bash --noprofile
  --norc -p -eo pipefail {0}`, the load step clears `TMOUT`, refuses `DOPPLER_CONFIG_DIR`,
  `DOPPLER_PASSPHRASE` and the proxy and `SSL_CERT_*` names (naming the one set), moves `HOME` to a
  fresh directory it removes on exit, and the Tier-B download passes `--no-fallback` (the deploy-channel
  download does not: its fallback copy is token-keyed and removed with the directory); the install step unsets `TAR_OPTIONS`,
  and each Doppler download's stderr (deploy-channel, Tier-B and R2) goes to a fresh `mktemp`-named
  file under `$RUNNER_TEMP`, removed by the step's exit trap. Pinned by
  `infra-credentials.test.sh` (rows S.1-S.4, E1-E7, E9, H1-H6, I1, F1 and their mutants) and proven on
  a real runner by `shell-launch-smoke.yml` (its own advisory, secretless workflow: `infra-validation.yml`'s
  guard seam bans the env names it must plant).
- #13696 — the #13627 residuals, still open, and the one place their list is kept. Among them: every
  value the loader EXPORTS to `$GITHUB_ENV` is held by every later step of the job under the runner's
  default shell, which honours a planted `BASH_ENV`, `SHELLOPTS` or `BASH_FUNC_*`; and
  `mint-infra-app-token` holds the same Tier-B token under plain `bash`.
  *Update 2026-12-12 (#13696):* closed (unblocks `#13199` cutover; full details in ADR-241's 2026-12-12
  amendment). All four composite `run:` steps (`infra-credentials` install + load, `shell-launch-smoke`,
  and `mint-infra-app-token`) now launch under absolute
  `/usr/bin/env -u BASH_ENV -u SHELLOPTS -u BASH_XTRACEFD -u ENV -u BASHOPTS -u PS4 -u POSIXLY_CORRECT -u GLOBIGNORE -u CDPATH -u OPENSSL_CONF -u OPENSSL_MODULES -u GCONV_PATH -u LD_PRELOAD -u LD_LIBRARY_PATH -u LD_AUDIT /usr/bin/bash --noprofile --norc -p -eo pipefail {0}`.
  Both `infra-credentials` `load` and `mint-infra-app-token` enforce NUL-delimited `/proc/self/environ`
  deny-by-default refusal (allowing exact-case `DOPPLER_TOKEN_TF_OPT_IN`/`DOPPLER_TOKEN_TF` in the
  loader and `DOPPLER_TOKEN`/`DOPPLER_SOURCE`/`DOPPLER_TOKEN_TF` in `mint-infra-app-token`, refusing all
  other `DOPPLER_*`/`DOPPLER-*`, proxy/CA, `LD_*`, `GODEBUG`, `SSLKEYLOGFILE`, and DNS/curl/OpenSSL
  steering variables — note that adding any new `DOPPLER_*` secret to `soleur-infra-privileged/prd` will
  fail closed downstream loader/mint steps with `verdict=doppler_cli_env_refused` unless reviewed).
  `mint-infra-app-token` isolates `HOME` under `${RUNNER_TEMP:?}` before `jq` and cleans `APP_PEM_FILE`
  then `mint_home` on exit; Arm 1 (`legacy_err_file`) reuses `new_err_file` under the unified `EXIT` trap;
  install `curl` passes leading `-q --proto =https --proto-redir =https`. Census row `G8i` enforces the
  S5 3-layer pre-loader trust boundary across all 58 loader jobs (27 reviewed pre-loader steps across 13
  jobs, removing/replacing the two unpinned pre-loader `cli-action` steps); census row `G8j` enforces
  `unset TAR_OPTIONS` immediately before every CI Doppler CLI `tar` extract (8 sites); `infra-credentials.test.sh`
  `S.2` is a closed command allow-list and `S.3` runs local behavioral `S3.exec.*` + 8 deletion mutants;
  replacing `DopplerHQ/cli-action` in the 3 narrow non-loader `mint-infra-app-token` callers is tracked
  in non-gating follow-up `#14047`.
  Any suspected credential exposure or unexpected `verdict=doppler_cli_env_refused` in production follows
  `soleur:incident` and is logged in `knowledge-base/legal/breach-register.md`.

## DOPPLER_TOKEN_TF: withheld by default (#13626)

`DOPPLER_TOKEN_TF` is a workplace personal token that reads every Doppler project. From #13788's
merge (decided 2026-12-08) the infra-credentials loader withholds it, and `TF_VAR_doppler_token_tf`,
from every job that does not opt in; a loader from before that merge still exports it to every
Tier-B job. The reasoning, the needs criterion in full and the exact reach are in ADR-241's 2026-12-08
amendment; this section is the operating manual.

**The input.** A loader step opts in with `doppler-token-tf: true`. The default is `false`. The value
must be exactly `true` or `false`; anything else stops the job with `doppler_token_tf_input_invalid`.

**Who opts in.** 35 of the 48 broad-arm loader jobs: 34 with `true`, plus the drift job on its
`apps/web-platform/infra` leg only. The one list is census row G8c's map `DTF_OPTIN_EXPECTED` in
`tests/scripts/test-infra-privileged-tier-census.sh`; G8d derives the same set from the tree, so the
jobs not in the map are the withheld ones. Print the map:

```bash
sed -n '/^DTF_OPTIN_EXPECTED = /,/^DTF_OPTIN_EXPECTED\[/p' tests/scripts/test-infra-privileged-tier-census.sh
```

The deploy-channel arm never exports the token.
*Dated note, 2026-12-10 (#13909): by name only; a copy under another name in `soleur-deploy-channel` is
not compared (that arm runs no value check).*

**The needs criterion, in one line.** A job needs the token if it runs a terraform plan, apply,
destroy, import or refresh on a root with a `doppler` provider, or a step or script it runs reads
either name. Census row G8d derives that set from the tree and reds on any job that needs the token
without the opt-in.

**What a job that does not opt in gets.** Both names set to the inert stand-in
`dp.pt.tierAplaceholderNotARealToken0000000000`. It is not empty, because the provider would read an
empty token as unset. It is not a secret and is not masked. It matches `^dp\.pt\.` on purpose, so a
shape-only check accepts it. Each of the six current readers refuses it by comparing against that
literal. Census row G8g checks that the literal is present in every script or `run:` body that reads
the token (or in a file it sources); it does not prove a refusal before each read. Every refusal text
contains `DOPPLER_TOKEN_TF is the loader's withheld stand-in; the job did not opt in to
doppler-token-tf` and ends `Fix: add \`doppler-token-tf: true\` to this job's infra-credentials
step.`; what sits between, and the verdict token, are each reader's own:

| Reader | How the stand-in refusal surfaces |
|---|---|
| `scripts/inngest-key-rotate.sh` | `verdict=credential_absent` before a write (`Nothing was run.`), or a `kr_post_write_failure` with `credential_absent` after phase 1's apply or at phase 2 |
| `scripts/key-rotate.sh` | `verdict=credential_absent` (the sourced refusal) |
| `scripts/mint-origin-ca-cert.sh` | `verdict=no_provider_token`; its text adds `; nothing was written` before `Fix:` |
| `scripts/web-host-escrow-preflight.sh` | a bare `::error::escrow preflight: ...`; the birth aborts before any change |
| `apps/web-platform/infra/scripts/web-probes-token-rotation-verify.sh` | `UNAVAILABLE: soleur/<config> (src=...): could not read the token listing (DOPPLER_TOKEN_TF is the loader's withheld stand-in; ...); inconclusive`, exit 2: not a pass |
| `.github/workflows/inngest-provision-rehearsal.yml`, teardown step | a bare `::error::` that adds `, so the scratch-environment check has no verdict`, before any Doppler call |

So a `credential_absent` or `no_provider_token` whose text names the stand-in is a missing opt-in,
not a missing secret. Fix: add `doppler-token-tf: true` to the job's loader step and its G8c entry. Because the name left the generic export, the Tier-B notice's `exported=` count is
1 lower than before this change.

**The notice field.** The Tier-B notice prints `doppler_token_tf=<state>`; the deploy-channel notice
prints `doppler_token_tf=withheld`.

| State | Meaning |
|---|---|
| `delivered` | opted in, the real value exported |
| `withheld` | not opted in, or the deploy-channel arm; the stand-in exported |
| `absent` | not opted in, and the key is not in `soleur-infra-privileged/prd` |
| (no field) | the loader step predates #13626, or the job never ran the loader |

**Refusals, by verdict.** Each one stops the job before the generic export, so nothing is partly
delivered.

- `doppler_token_tf_input_invalid` — the input is not exactly `true` or `false`.
- `doppler_token_tf_absent` — opted in, but `DOPPLER_TOKEN_TF` is not in `soleur-infra-privileged/prd`.
  Fix: restore the key, under its own go-ahead.
- `doppler_token_tf_aliased aliased=<names>` — another key in `soleur-infra-privileged/prd` holds
  exactly the token's value, so the generic export would hand it to every job. Fix: delete the alias
  key. This refusal stops all 48 broad jobs. Its one-off pre-merge check (check 5 of the retired
  `r2_premerge_checks`) is recoverable from the R2-O4 row's Done note in §R2 account-token project owner
  steps.
  *Dated note, 2026-12-10 (#13909): trailing newlines are ignored on both sides since #13909.*
- `doppler_token_tf_legacy_arm` — opted in, but the job ran on the legacy arm. Fix the job's Tier-B
  `environment:` or its missing environment secret.
- `doppler_token_tf_deploy_channel_arm` — opted in on the deploy-channel arm, which never delivers
  it. Remove the opt-in.

**Symptom map.** A Doppler `401` in a job that runs terraform on a root with a `doppler` provider,
with `doppler_token_tf=withheld` in the job's annotations, means the job lacks the opt-in. So does a
script that stops with the stand-in text above, whatever its verdict token. Read the state with the
query in §R2 account tokens, "Reading the loader's notice".

**Adding a job.** In one PR: the `doppler-token-tf: true` line on the job's loader step and the job's
entry in census row G8c's map in `tests/scripts/test-infra-privileged-tier-census.sh`. The job must have exactly one loader step (census G8b). A script the job runs that
reads the token must refuse the stand-in before its first read (census G8g checks only that the
literal is present; the refusal itself is reviewed).

**Who holds the broad token.** Any holder of `DOPPLER_TOKEN_INFRA_PRIVILEGED` can read the real
`DOPPLER_TOKEN_TF` (and, until R2-O4 deleted them on 2026-12-10, the broad R2 copies) from `soleur-infra-privileged/prd`
directly, opt-in or not. Census row G8h therefore pins the only four shapes in which a workflow may
bind `secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED`: a loader step's `doppler-token-infra-privileged` input;
`mint-infra-app-token`'s `doppler-token` with `doppler-project: soleur-infra-privileged`
(`apply-github-infra.yml::apply`); a same-named `secrets:` pass-through to a local reusable workflow
(the bastion create/replace calls); and the presence boolean `${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED != '' }}`
in an `env:` (`git-data-cutover.yml::cutover`). Any other binding reds G8h, naming the job and the
path. A new shape is a reviewed edit to G8h, not a workaround.

**Residual.** 35 jobs still get the token, and it still sits in `soleur-infra-privileged/prd`, where
any holder of `DOPPLER_TOKEN_INFRA_PRIVILEGED` can read it. Replacing it, or moving it to its own
project, is #13790. *Dated note, 2026-12-10 (#13909): a copy of `DOPPLER_TOKEN_TF` or
`GITHUB_APP_RUNTIME_DOPPLER_TOKEN` under a re-spelled name is not caught by name; that is #13921.*

### First post-merge run checks (#13626)

The census proves the opt-in map against the tree; it cannot prove a job's first live run. Two groups
of jobs are checked once, on the first run of each after #13788's merge. A withheld job always
passes its loader step (it gets the stand-in), so "the credential step passed" proves nothing; a
misclassified job fails later, inside its own steps. Hence the criterion.

**Pass criterion, per job.** On the first run after the merge in which the job ran at all (any
conclusion but `skipped`; a run whose loader refused counts, and FAILs): the job concluded `success`
with no failed step, AND its `infra-privileged` notice carries the expected `doppler_token_tf=` state,
AND none of its non-notice annotations or `##[error]` log lines shows `credential_absent`,
`no_provider_token`, a `doppler_token_tf_*` verdict or the stand-in refusal text. The first clause
is what catches a Doppler 401 from Terraform: Terraform writes its error unprefixed to stderr, so it
is not an `##[error]` line, but it fails the step and the job. The pattern clause catches the
scripts' own `::error` refusals. Read-only; no typed go. Define the two helpers once per shell:

```bash
MERGED_AT=$(gh pr view 13788 --repo jikig-ai/soleur --json mergedAt -q .mergedAt)
# first_run <workflow file> <job name>: "<run> <job id>" of the first run after the merge in which the job ran
first_run() {
  local ids n run jid
  # Every run created since the merge, bounded by date, oldest first. The run listing API returns at
  # most 1000 runs for a filtered query; a full window is reported rather than read as "first".
  ids=$(gh run list --repo jikig-ai/soleur --workflow "$1" --branch main --created ">=$MERGED_AT" \
        --limit 1000 --json databaseId,createdAt -q 'sort_by(.createdAt)[].databaseId')
  n=$(printf '%s\n' "$ids" | grep -c .)
  [ "$n" -lt 1000 ] || { echo "window-full $1::$2 (narrow --created to a range ending soon after the merge)"; return 1; }
  for run in $ids; do
    jid=$(gh run view "$run" --repo jikig-ai/soleur --json jobs \
      -q ".jobs[]|select(.name==\"$2\" and .conclusion!=\"skipped\")|.databaseId")
    [ -n "$jid" ] && { echo "$run $jid"; return 0; }
  done
  echo "not-yet-run $1::$2"; return 1
}
# check_job <job id> <delivered|withheld>: PASS only if every clause of the criterion holds;
# WAITING (return 2) while the job is still running
check_job() {
  local c bad st hits
  c=$(gh api "repos/jikig-ai/soleur/actions/jobs/$1" --jq .conclusion)
  if [ -z "$c" ] || [ "$c" = null ]; then echo "WAITING $1 (in progress)"; return 2; fi
  bad=$(gh api "repos/jikig-ai/soleur/actions/jobs/$1" \
        --jq '[.steps[]|select(.conclusion!="success" and .conclusion!="skipped")]|length')
  st=$(gh api "repos/jikig-ai/soleur/check-runs/$1/annotations" \
        --jq '.[]|select(.title=="infra-privileged")|.message|select(startswith("source="))' \
       | grep -oE 'doppler_token_tf=[a-z]+')
  hits=$( { gh api "repos/jikig-ai/soleur/check-runs/$1/annotations" --jq '.[]|select(.annotation_level!="notice")|.message'
            gh run view --repo jikig-ai/soleur --job "$1" --log | grep -F '##[error]'; } \
          | grep -cE "credential_absent|no_provider_token|doppler_token_tf_[a-z_]+|withheld stand-in")
  if [ "$c" = success ] && [ "$bad" = 0 ] && [ "$st" = "doppler_token_tf=$2" ] && [ "$hits" = 0 ]; then
    echo "PASS $1"
  else
    echo "FAIL $1 conclusion=$c failed_steps=$bad state=${st:-none} verdict_hits=$hits"; return 1
  fi
}
```

The log grep is anchored on `##[error]` because a bare grep also matches the echoed script text of
each step. A job whose loader refused has no `source=` notice, so it FAILs with `state=none`; read the
refusal from its annotations. Then run the two groups; the loop ends with one summary line per
group, `group (a): PASS=<n> FAIL=<n> WAITING=<n>` and the same for group (b), where `WAITING` counts
`not-yet-run`, `window-full` and in-progress jobs. A group is done when its `FAIL` and `WAITING` are
both 0; until then its open lines stay on the follow-through issue:

```bash
i=0; declare -A tally=()
while IFS='|' read -r wf job want; do
  i=$((i + 1)); g=a; [ "$i" -gt 13 ] && g=b
  if r=$(first_run "$wf" "$job" </dev/null); then
    printf '%s::%s run=%s ' "$wf" "$job" "${r%% *}"; out=$(check_job "${r#* }" "$want" </dev/null); echo "$out"
    v=${out%% *}
  else
    echo "$r"; v=WAITING
  fi
  tally[$g.$v]=$(( ${tally[$g.$v]:-0} + 1 ))
done <<'EOF'
apply-github-infra.yml|apply|withheld
apply-rundevoo-infra.yml|apply|withheld
apply-sentry-infra.yml|apply|withheld
apply-web-platform-infra.yml|registry_pull_path_gate|withheld
apply-web-platform-infra.yml|registry_store_restore|withheld
apply-web-platform-infra.yml|entrypoint_audit|withheld
cf-lb-overlay.yml|staging_record|withheld
cf-lb-overlay.yml|staging_overlay|withheld
cf-lb-overlay.yml|staging_teardown|withheld
cutover-inngest.yml|cutover|withheld
git-data-cutover.yml|cutover|withheld
git-data-cutover.yml|wipe|withheld
scheduled-terraform-drift.yml|heartbeat-live-reconcile|withheld
apply-web-platform-infra.yml|web_host_replace|delivered
apply-web-platform-infra.yml|git_data_host_replace|delivered
apply-web-platform-infra.yml|inngest_host_replace|delivered
apply-web-platform-infra.yml|registry_host_replace|delivered
apply-web-platform-infra.yml|bastion_host_replace / bastion_host_replace|delivered
apply-web-platform-infra.yml|workspaces_luks_cutover|delivered
apply-web-platform-infra.yml|workspaces_luks_recut / workspaces_luks_recut|delivered
apply-web-platform-infra.yml|registry_luks_recut|delivered
inngest-key-rotate.yml|apply1|delivered
inngest-key-rotate.yml|reboot|delivered
inngest-key-rotate.yml|apply2|delivered
key-rotate.yml|apply|delivered
key-rotate.yml|clear|delivered
EOF
for g in a b; do
  echo "group ($g): PASS=${tally[$g.PASS]:-0} FAIL=${tally[$g.FAIL]:-0} WAITING=${tally[$g.WAITING]:-0}"
done
```

- **(a) Withheld (`withheld`), the first 13 lines.** Exactly the 13 broad-arm loader jobs not in
  `DTF_OPTIN_EXPECTED` (census G8d derives the same split). All but the three single-root applies
  are dispatch-only or conditional, so their first post-merge run may come during an incident:
  `git-data-cutover`'s `cutover` and `wipe`, `registry_store_restore` (it runs after
  `registry_luks_recut` when a refill is needed), `cutover-inngest::cutover`, and the three
  `cf-lb-overlay` staging arms most of all.
- **(b) Opted in (`delivered`), the last 13 lines.** The multi-apply owner jobs: the host replaces
  (`bastion_host_replace` runs as a reusable-workflow call, hence its `caller / callee` name), the LUKS
  jobs and the key rotations. Their readers refuse the stand-in before any write, so a missing opt-in
  stops at the first step that reads the token, not between two applies.

A `FAIL` on a group (a) job means it needs the token: add its opt-in and G8c entry (§Adding a job). A
`FAIL` on a group (b) job with `state=doppler_token_tf=withheld` means its opt-in was lost. Any other
`FAIL` is read from its annotations first.

## Inngest flip-read token: withheld by default (#12158)

`DOPPLER_TOKEN_INNGEST_FLIP_READ` is the read-only Doppler service token `inngest-ci-flip-read`. It
reads every key of `soleur-inngest/prd`, including the Redis LUKS passphrase. D2-3 (#12158, Ref
#9927) moved its delivery from a repo secret to a key of the same name in
`soleur-infra-privileged/prd`: PR 1 withheld it, the owner seeded it on 2026-12-22, and PR 2 opted
the one consumer in and retired the repo secret. The secret is gone once PR 2's merge apply has
logged the destroy. The reasoning, the D3 deviation (accepted until #14331 closes) and the residuals
are in ADR-241's amendments of 2026-12-17 and 2026-12-22; this section is the operating manual.

**What a job gets.** The loader withholds every key whose upper-cased name contains
`INNGEST_FLIP_READ`. This applies to both export loops, so a `…_NEXT`, `…_OLD` or lower-case
copy is withheld too, and to the `exporting DOPPLER_-prefixed keys` notice. There is no stand-in and no `TF_VAR_` twin. A loader step
that sets `inngest-flip-read-token: true` (default `false`; anything other than exactly `true`
or `false` is refused) gets exactly `DOPPLER_TOKEN_INNGEST_FLIP_READ`, masked, on the Tier-B arm
only.

**Who opts in.** One job, `apply-web-platform-infra.yml::inngest_host_replace`. The one list is
census map `IFR_OPTIN_EXPECTED` in `tests/scripts/test-infra-privileged-tier-census.sh`. Adding a job
needs the opt-in line and the census entry in one PR. The loader writes the value to `$GITHUB_ENV`,
so every later step of an opted-in job can read it. Print the map:

```bash
grep -n -A3 '^IFR_OPTIN_EXPECTED' tests/scripts/test-infra-privileged-tier-census.sh
```

**The notice field.** The Tier-B notice prints `inngest_flip_read_token=<state>`. The
deploy-channel notice and the legacy-arm warning print a fixed `inngest_flip_read_token=withheld`.

| State | Meaning |
|---|---|
| `delivered` | opted in; the real value exported |
| `withheld` | not opted in, and the canonical key `DOPPLER_TOKEN_INNGEST_FLIP_READ` (the loader's `IFR_NAME`, exact name) holds a value in `soleur-infra-privileged/prd` |
| `withheld_copy` | not opted in, the canonical key is empty or missing, and some other key whose name contains `INNGEST_FLIP_READ` (any case, `_NEXT` copies included) holds a value. That copy is withheld too, and the Inngest host replace is blocked: it reads the canonical name only |
| `absent` | not opted in, and no key whose name contains `INNGEST_FLIP_READ` holds a value in the project (the state before the seed). The Inngest host replace is blocked |
| (no field) | the loader step predates PR 1. After the seed, such a run must not be re-run (below) |

**Refusals, by verdict.** Each one stops the job before the generic export, so nothing is partly
delivered.

- `inngest_flip_read_token_input_invalid`: the input is not exactly `true` or `false`.
- `inngest_flip_read_token_malformed`: opted in, but the value is multi-line or not a bearer-shaped
  token. Nothing is written for the name. Fix: re-run the relay (below).
- `inngest_flip_read_token_absent`: opted in, but the key is not in the project. The same verdict
  is returned for an opt-in on the legacy or deploy-channel arm, which never deliver it. Fix: seed
  with the relay, or fix the job's arm.
- `inngest_flip_read_token_aliased aliased=<names>`: another key holds the value of a stem-named
  key, so the generic export would hand it to every job. The check runs whether or not the job
  opted in, so it stops every broad-arm job. Fix: delete the alias key, under its own go-ahead.
- `doppler_cli_env_refused` naming the key, in the loader, `mint-infra-app-token` or
  `cf-tunnel-ssh-bridge`: the withhold is broken and the name reached a later step's environment.
  The name is deliberately not allow-listed. Act on it with the removal order below.

**Seed and re-seed (owner-gated production write).** The seed uses the relay
`apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh`, which copies the Terraform
output `inngest_flip_read_token` over stdin. Run it from a fresh `main` checkout with the
web-platform root initialised. The relay reads that output with the Tier-B pair `TF_STATE_AWS_*` from
`soleur-infra-privileged/prd` (#14331), so the Doppler login on that machine must be able to read that
project; in a fresh checkout `preflight` refuses with `root_uninitialised` and prints the exact
`terraform init` command. The write stage runs only on the owner's explicit in-session go; a
menu acknowledgement is not that go. Its preflight and write stage refuse until `main`'s loader carries the
withhold, no queued or running run on `main` predates PR 1, and no finished Tier-B run on a pre-PR-1
commit was re-run after PR 1 landed. Each refusal prints `SOLEUR_RELAY_VERDICT stage=<stage>
verdict=<code>` and names the next action. A refusal about a run names it as `run=<id>
workflow=<name> head=<sha>`. The loader check reads the loader's structure, not its exact text. If a
loader refactor (for example the withheld-family fold, #14335) makes it refuse with `d1_skip_count`,
update the relay's `d1_loader_verdict` in the same PR. The relay suite runs that check against the
real `action.yml`.

```bash
bash apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh --list
bash apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh --stage preflight
bash apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh --stage relay-tierb-secret
bash apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh --stage relay-tierb-secret --apply --plan-digest <digest printed by the previous command>
bash apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh --stage verify
```

`verify` prints `equal` or `unequal`, never a digest. It also prints `SOLEUR_RELAY_VERIFY
evidence=<state>`, read from the loader logs of the finished Tier-B runs on `main` since the seed.
It lists runs per Tier-B workflow, so the narrow deploy-channel runs, such as
`scheduled-inngest-health.yml`, are not counted. The seed is dated by the checkout's run ledger. A
checkout with no seed record counts every run since PR 1 landed as post-seed. The loader prints
`withheld` only when the canonical name `DOPPLER_TOKEN_INNGEST_FLIP_READ` holds a value where it
reads. A stem-named copy alone prints `withheld_copy`. So a `withheld` run is itself post-seed
evidence that the key sits where the consumer reads it. Before it reads any evidence, `verify` runs
the same in-flight check as preflight. While a queued or running run (or re-run) on `main` sits on a
pre-PR-1 commit, it refuses with `d1_pre_pr1_run` naming the run, never `confirmed`. Cancel that
run, then re-run `verify`: once the run has finished, `verify` reads its log.
**Gate on exit 0 together with `SOLEUR_RELAY_VERIFY evidence=confirmed`.** Every other state exits
non-zero and prints `SOLEUR_RELAY_VERDICT stage=verify verdict=evidence_<state>`:

- `confirmed`: the newest post-seed run that logged the loader's notice reported
  `inngest_flip_read_token=withheld`, without the name in the exporting-keys notice.
- `copy_only`: a post-seed run reported `withheld_copy`. Tier B holds only a non-canonical copy
  where the loader reads, so the Inngest host replace is blocked.
  Either `DOPPLER_TOKEN_INFRA_PRIVILEGED` reads a different config from the one the relay wrote, or
  the canonical key was deleted or renamed after the seed. Re-seed the canonical name where that
  token reads, dispatch a fresh run, then re-run `verify`.
- `pending`: no finished Tier-B run since the seed yet. Dispatch one with
  `gh workflow run scheduled-terraform-drift.yml --repo jikig-ai/soleur --ref main`, watch it with
  `gh run watch <run-id> --repo jikig-ai/soleur`, then re-run `verify`. Left alone, the twice-daily
  drift run supplies one within about 12 hours.
- `key_removal`: a post-seed run ran on a pre-PR-1 commit (a re-run or a late start), named the key
  in its exporting notice, or logged no state field. Follow the removal order below. With no seed
  record in the checkout, a run on a pre-PR-1 commit is judged by its own log, not by its commit.
  Every loader on `main` since 2026-09-23 prints its DOPPLER_-prefixed key notice before it
  exports, so the key's name appears there if and only if the run exported it. A run that logged
  its tier_b notice without the name in that notice exported nothing, and is skipped.
- `possible_exposure_undated`: no seed record in the checkout, and a run on a pre-PR-1 commit
  finished after PR 1 landed, but its log cannot decide (no tier_b notice, no loader job this
  checkout can name, or a loader without the notice). Decide by time. Compare the run's
  completion (`gh run view <run-id> --repo jikig-ai/soleur --json updatedAt`) with the seed time,
  read from the `tierb_seeded` line in the run ledger of the checkout that seeded, or from the
  key's creation in the Doppler activity log. If the run finished before the seed, nothing was
  exposed: run `verify` from the seeding checkout. Otherwise, or if you cannot tell, follow the
  removal order below.
- `loader_absent`: a post-seed run reported `absent`, so Tier B does not hold the key where the
  loader reads it, and the Inngest host replace is blocked. Either the key was deleted after the
  seed, or `DOPPLER_TOKEN_INFRA_PRIVILEGED` reads a different config from the one the relay wrote.
  Check which config that token is scoped to, and re-seed if the key is gone.
- `absent_undated`: the same `absent`, seen from a checkout with no seed record, so the run may
  predate the seed. Dispatch a fresh run as for `pending`, then re-run `verify`.
- `inconclusive`: no post-seed run logged the loader's notice, or a run's commit is not in this
  checkout (run `git fetch origin`). Dispatch a fresh run, then re-run `verify`.

The deciding run is printed as `SOLEUR_RELAY_VERIFY run=<id> workflow=<file> attempt=<n>
head=<sha>`. **Re-seed** after any change to the token's key (the dead-token repair in `inngest-server.md`,
or the #14331 rotation): the Tier-B copy is stale until the relay is re-run. **A stale or missing
copy blocks every Inngest host replace**: the job reads this copy only, and its preflight fails
closed. (After a state-loss recovery the old key stays valid until its orphan is revoked, so the stale copy
still works until then: re-run the relay before that revoke.) `verify` skips a run that reported `delivered` (it says nothing about the withhold on the
other jobs) and lets an older run decide.

**Outage repair order (the Tier-B copy is missing, stale or dead).** This needs no revert. Each write
or dispatch below needs its own owner go that names the command, so the owner's response time is part
of the outage.

0. Is the host gone from Hetzner? Then skip steps 1 to 4: take the matching row of the state to dispatch
   matrix in `inngest-server.md` (usually `apply_target=inngest-host`, which does not read this token), then
   do step 5. A new host inherits `done` too, and that job is green without a running scheduler.
1. Re-run the relay's `relay-tierb-secret` stage: plan, then the apply command it prints. If the
   token itself is dead, do repair 2 in `inngest-server.md` (§The inherited-done preflight) first; that
   section says how to tell a dead token from a stale copy or a Doppler fault. If the relay refuses with
   `d1_list_at_limit` and the outage cannot wait, the fallback is the revert of PR 2 (Revert rule below),
   which makes the token readable from any pushed branch again. Do steps 1 and 2 of that rule only. Then skip `verify`
   (step 2 of this order), and in step 3 expect only the green inherited-done step, not `delivered`. If that rehearsal
   fails, decide here, not from the case list in `inngest-server.md` (its cases need `delivered` and `verify`). A timeout
   (`names list exit 124`) or a Doppler incident says nothing about the token, so do not rotate. If the token reads empty,
   go back to step 2 of the Revert rule. Only if it fails with another `names list exit <N>` twice while Doppler is healthy
   is the token dead: then do repair 2 of that section, without its `verify` sentence and with a second
   `-target=github_actions_secret.doppler_token_inngest_flip_read`, because Terraform carries the key to that secret
   again, and leave out repair 1. Step 6 waits until PR 2 is back and the relay has run.
2. Run `verify`. `tierb_copy=equal` with evidence `confirmed` or `pending` is enough to go on. Any
   other evidence follows its own remedy above first.
3. First check that no issue whose title starts with "Inngest host replace on hold" is open (the command is in
   "Before any replace, rehearse" in `inngest-server.md`); if one is, stop and escalate to the owner,
   because the replace can destroy the last working volume key (`inngest-luks-cutover-6894.md`, "Before any host replace
   after a restore from state"). Then dispatch the plan-only rehearsal, which applies nothing. It must show
   `inngest_flip_read_token=delivered` and a green inherited-done step, and it prints the server id
   the real replace needs: `gh workflow run apply-web-platform-infra.yml -f apply_target=inngest-host-replace -f confirm=REPLACE-INNGEST-HOST -f plan_only=true -f reason="rehearsal: Tier-B delivery of the flip-read token"`.
4. Dispatch the real replace with the command the rehearsal printed. It carries the server id; without
   `expected_inngest_server_id` the dispatch is refused.
5. If `INNGEST_CUTOVER_FLIP` was `done`, the new host does not start the scheduler. Dispatch
   `gh workflow run cutover-inngest.yml --repo jikig-ai/soleur --ref main -f op=resume`, get the `inngest-cutover` environment
   approval, and confirm that the scheduler runs. The outage is not over before this step. If it refuses with a
   `write_token_*` verdict, follow "Recovery order" in `inngest-server.md`; for any other refusal, do what its message says. Then, in this order, because the first limit is the shorter one:
   - Run the replay check in `inngest-server.md`, "Window controls". Only the user can send an approval again, by
     clicking it again within 23 hours of the first click, so give the owner the list of affected users at once. An
     older approval is lost: a click after that archives the draft.
   - On the owner's go, redeliver the failed GitHub deliveries of the **customer** App, all event types
     (`origin-tls-strict-flip.md`, "After any 525/526 window"). GitHub does not retry, and allows a redelivery for 3 days
     only; after that the event is lost.

   Do not re-fire missed cron ticks by hand; each fires once on resume.
6. Run `verify` again after the next ordinary Tier-B run, until it reports `confirmed`.

`equal` proves that two copies match, not that the token works. The rehearsal is that proof.

**Never re-run a pre-PR-1 Tier-B run after the seed.** A re-run uses the loader of its own head
commit, so a run on a commit before PR 1 would export the seeded key to every later step. GitHub
re-runs a run for up to 30 days, and `infra-privileged` has no reviewers, so the rule holds for 30
days after the seed. Dispatch a fresh run from `main` instead (for the drift check:
`gh workflow run scheduled-terraform-drift.yml --repo jikig-ai/soleur --ref main`).
`apply-web-platform-infra.yml` sets `cancel-in-progress: false`, so a queued older run is not
cancelled for you: the relay refuses to seed while one is queued.

**The operator rule:** after the seed, never `gh run rerun` (or click "Re-run" on) a run whose head
commit predates PR 1's merge commit. Dispatch a fresh run from `main` instead. This applies even
when an issue or a drift report says "re-run it".

Nothing prevents such a re-run. The relay only DETECTS one after it has happened. GitHub allows a
re-run for 30 days, and this is an accepted residual (ADR-241, #13790). The detection works like
this:

- `verify` reports `key_removal` naming the run, but only if `verify` runs after the re-run has
  finished. While the re-run is queued or running, `verify` refuses with `d1_pre_pr1_run`.
- `verify` reads `attempt` and `updatedAt` for each Tier-B workflow's runs created from 31 days
  before the seed onward. The window goes back at most 62 days, so run `verify` within a month of
  the seed.
- Preflight and the write stage refuse with `d1_pre_pr1_rerun` while a pre-PR-1 run that was
  re-run after PR 1 landed is on that list.

A re-run made after the last `verify` is not seen by anything.

**Revert rule.** Reverting PR 2 alone is safe for the key: the loader withholds it from every job
that does not opt in. It needs a typed owner go, because its apply publishes a branch-readable repo
secret again. Undoing PR 1 as well has a fixed order (it replaces the 2026-12-17 rule, which was
written before the cutover):

1. Revert the code of PR 2 only and keep its documentation changes, or this order goes with the revert. Wait for the
   apply. If the follow-up PR that drops the secret's `-target` line has merged, the revert must also restore that
   line, or the create is never planned.
2. Confirm that the repo secret exists again, whatever the apply's result was (a newer run can displace it, or can
   already have created the secret):
   `gh secret list --repo jikig-ai/soleur --json name --jq '[.[]|select(.name=="DOPPLER_TOKEN_INNGEST_FLIP_READ")]|length'`
   must print `1`. No output means the read failed: read again. Dispatch no host replace before it prints `1`: the reverted
   job would read an empty secret. If it prints `0` and the revert did not restore the
   `-target` line (step 1), a PR restores it, on its own owner go, and its apply creates the secret. If the line is there,
   follow § Re-running in `apply-web-platform-infra-red-run.md`. It is the only way to a new apply; a create needs no ack,
   so the dispatch it allows is enough. Do not re-run the old run.
3. Delete the Tier-B key with the command below, then confirm with a names-only read that the name is absent.
4. Revert PR 1.

Deleting the key while PR 2 is in force blocks every Inngest host replace.

```bash
doppler secrets delete DOPPLER_TOKEN_INNGEST_FLIP_READ -p soleur-infra-privileged -c prd --yes >/dev/null
```

The delete is an owner-gated production write. The rule also lives in ADR-241's 2026-12-22 entry.

**After PR 2's destroy, never re-run an apply run or a host-replace run from before PR 2's merge**, and never
run `break-glass-apply.sh` from an older checkout. An old apply creates the repo secret again, and a create
needs no `[ack-destroy]`. An old host-replace run reads an empty secret, and its message still advises
re-running the apply. Dispatch a fresh run from `main` instead.

**The same holds for the Inngest arm token (destroyed 2026-12-27, #14722).** Never re-run an apply run from before the merge of
#14722, and never run `break-glass-apply.sh` from a checkout older than it: either can create
`doppler_service_token.inngest_arm_write` and the repo secret `DOPPLER_TOKEN_INNGEST_ARM` again, and a create needs no
`[ack-destroy]`. No alert names either item, and the merge apply no longer looks at them; the 12-hour drift check may list
them, but absence there proves nothing (next paragraph). The command further down looks for the
flip-read secret only. After such a run, do the two reads in "Removal of
the arm token" (`inngest-server.md`). If either item is there, follow the recovery below with these changes: use the two arm reads
wherever it says to run the command, and count the token as gone only when both reads are clean. #14793 removed both arm
`-target` lines and the `A12-arm-token` exemption, so the recovery PR restores the lines and undoes all of #14793's changes to
`tests/scripts/test-cf-account-migration-scope.sh` (exemption, names, rows and floor). Once both reads are clean, the follow-up PR puts all of
that back as #14793 left it. A revert of #14722 needs the same lines and the same full undo of that suite in the same push. If state does not hold an
item, remove it by hand, each on its own owner go: the secret
`DOPPLER_TOKEN_INNGEST_ARM` at GitHub, and the token `inngest-cutover-arm` at Doppler, by its slug.

**PR 2's merge apply deleted the repo secret** on 2026-12-24 (run 51562837430), and a follow-up PR removed its `-target`
line and its census `INTENDED_DESTROYS` entry. If an old run creates it again, no alert names it. The 12-hour drift check
may list it in the general drift report, but absence there proves nothing: the report can be cut at 60,000 bytes and never
shows a secret that Terraform state does not hold. After such a run,
`gh secret list --repo jikig-ai/soleur --json name --jq '[.[]|select(.name=="DOPPLER_TOKEN_INNGEST_FLIP_READ")]|length'`
must print `0`; no output means the read failed. (While PR 2 is reverted, `1` is right: Revert rule, step 2.)

If it prints `1`, a PR must restore the bare `-target` line and carry `[ack-destroy]` alone on a line of a commit body, on a
new owner go. That ack releases every pending destroy, so the go must name each one. A PR that also deletes the resource block (PR 2 landed again after a revert) needs the census entry too. The
ack counts only for that one push, and a `manual-rerun` dispatch cannot carry it.

If that push's apply is displaced or fails, do not re-run it: follow § Re-running in `apply-web-platform-infra-red-run.md`.
Run the command above again first, because it decides what the fix PR carries:

- `0`: the secret is gone. No ack is needed for it; a follow-up PR removes the `-target` line again.
- `1`: later infrastructure applies stop at the destroy guard. The fix PR is another acked PR on a push path. It releases
  every pending destroy, so the owner's go must name each one on the drift list not marked "will not run". Never ack while
  a reboot-forcing update or a host retirement is on that list and not marked "will not run".

If the apply is green but planned no destroy and the command still prints `1`, state does not hold the secret: delete it with
`gh secret delete DOPPLER_TOKEN_INNGEST_FLIP_READ --repo jikig-ai/soleur`, on its own owner go. Once the command prints
`0`, a follow-up PR removes the line again.

**If a post-seed Tier-B run is red with the key named** (a refuser's `doppler_cli_env_refused`, or a
`verify` that prints the key-removal sentence), act in this order:

1. Remove the key with the command above, then confirm the name is absent. **From here until step 4
   the Inngest host replace is blocked.** Finish any replace that is in flight first, and do not leave
   the order half done.
2. Dispatch a fresh Tier-B run from `main`, for example the drift check
   (`gh workflow run scheduled-terraform-drift.yml --repo jikig-ai/soleur --ref main`, then
   `gh run watch <run-id> --repo jikig-ai/soleur`), and confirm it is green with
   `inngest_flip_read_token=absent`.
3. Fix the loader forward.
4. Re-seed with the relay. Run `verify` before any re-seed made before 2027-01-17, while a pre-PR-1
   run can still be re-run: it names such a run before the key exists again.
5. Re-run `verify` until it reports `confirmed`.

**Residuals** (ADR-241, 2026-12-17). Once the key is seeded, `DOPPLER_TOKEN_INFRA_PRIVILEGED`
reaches `soleur-inngest/prd` in one hop, so #13790 must move this key too. Nothing signals a stale copy
before the next host replace: a merge apply that re-creates the token is green, and the loader notice
says `withheld` for a live and a dead value alike. Run `verify` after any apply that creates or
replaces `doppler_service_token.inngest_flip_read`. Owner-side whole-config
`doppler run --name-transformer tf-var` processes carry an unused `TF_VAR_` copy. The token's `.key`
stays in Tier-A-readable state until #14331. The read/write arm token (repo secret `DOPPLER_TOKEN_INNGEST_ARM`) was removed
from config by #14722; for whether it is live, see "Removal of the arm token" in `inngest-server.md`.

**Who can read `soleur-infra-privileged/prd` (finding A6, recorded 2026-12-22 from code and GitHub
names).** Each of these can read the seeded key at the Doppler level:

| Reader | How it reaches the project |
|---|---|
| Tier-B CI jobs | `DOPPLER_TOKEN_INFRA_PRIVILEGED`, an environment secret on `infra-privileged`, `web-platform-infra-apply`, `inngest-cutover` and `workspaces-luks-cutover`. All four admit `main` only. No repo, organisation or Dependabot secret has that name |
| Holders of `DOPPLER_TOKEN_TF` | the token is workplace-wide |
| Owner processes, with the owner's own Doppler login | `scripts/lib/doppler-read.sh tfapply`, `apps/web-platform/infra/scripts/break-glass-apply.sh`, `apps/web-platform/scripts/bootstrap-live-verify.sh`, `apps/web-platform/infra/scripts/web-probes-token-rotation-verify.sh`, `apps/cla-evidence/infra/bootstrap.sh`, the `apps/factory-orchestrator/infra/scripts/` tools, the keyward admin tool, `scripts/r2-p4-fence.sh`, `apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh`, the `infra/github/README.md` recipes and the relay |

The service tokens that exist on the project's configs were **not** listed here. That names-only
Doppler listing is an owner-gated step on #12158 and covers every config, the branch config
`prd_r2_move_13199` included, because a branch config resolves its root's secrets; until it is recorded there, read this table as "the
readers the code names", not as "every reader".

## Release-job App source (#9321)

**This section is the canonical order for giving the two App-token release jobs
(`build-inngest-bootstrap-image.yml::bump-cloud-init-pin`, `mint-inngest-bootstrap-tag.yml::mint`) a
credential that reads only `GITHUB_INFRA_APP_ID` and `GITHUB_INFRA_APP_PRIVATE_KEY`.** The decision, its
measured reach, its cost and its boundary are ADR-241 D11; this section holds the sequence only.

The work is two changes, because one cannot land safely: the credential can be minted only after
Terraform has created its container, and the release jobs run `main`'s YAML the moment the switch
merges.

| # | Step | Done by | The release jobs meanwhile |
|---|---|---|---|
| 1 | Merge the first change (container, script, census, ADR text). Merging it runs the push apply, which creates two **empty** Doppler containers, and (the file is under `apps/web-platform/`) also starts `web-platform-release.yml` and `infra-validation.yml`. A `[skip-web-platform-apply]` line in the squash message suppresses the apply only, not the release | the operator's merge decision | unchanged, on the broad token |
| 2 | The push apply creates `soleur-infra-app` and its `prd` environment | CI | unchanged |
| 3 | The agent runs `knowledge-base/project/specs/archive/20261013-062704-feat-one-shot-9321-scoped-app-token-doppler/bootstrap.sh` one stage at a time with `bash <script> --stage <name>`, in this order: `preflight`; `copy-app-values` (its plan first, then `--apply --plan-digest <d>`); `prove-live-app`; `mint-and-store-token` (its plan first, then `--apply --plan-digest <d>`); `verify`. Together they check the sources, copy the two values, prove the copy is the live App, mint the read token and store it as the `infra-privileged` **environment** secret `DOPPLER_TOKEN_INFRA_APP`, and finish with a read-only verification. The two read stages and the two plans need no approval. Each of the two writes (`copy-app-values --apply`, `mint-and-store-token --apply`) is approved by the person at the Claude Code approval prompt, on the exact command shown there; no terminal is needed. Re-running is safe | the agent runs it; the operator approves each write at the approval prompt | unchanged |
| 4 | Open and merge the second change (the composite's validated `doppler-project` input with its narrow default; both release workflows passing `secrets.DOPPLER_TOKEN_INFRA_APP`; `apply-github-infra.yml` naming `doppler-project: soleur-infra-privileged` explicitly; the three fixture suites; census row G7f; `Closes #9321`) only after step 3 printed `SOLEUR_BOOTSTRAP_READY_FOR_PR2`. Before merging, re-run the two read-only checks under "Verification reads" below (the environment-secret listing prints `DOPPLER_TOKEN_INFRA_APP`; the token-name listing prints `release-app-mint`) and the `verify` stage (`bash knowledge-base/project/specs/archive/20261013-062704-feat-one-shot-9321-scoped-app-token-doppler/bootstrap.sh --stage verify`: rc 0 and a line starting `SOLEUR_BOOTSTRAP_READY_FOR_PR2`) | the operator's merge decision | switched to the narrow token |
| 5 | Prove the switch with the dispatch block below, run after step 4 merges. The evidence is on the run, not in its green colour alone | the agent runs it and watches the run; the operator approves the dispatch (a GitHub write) at the Claude Code approval prompt on the exact command | on the narrow token |

**Proof dispatch and evidence (step 5).** Dispatch the build workflow from `main` in `mirror_only` mode,
the command of step O4c, and check the run it produced. One block, in order; each check prints what its
comment says, and any other output means the proof has not passed:

```bash
R=jikig-ai/soleur; WF=build-inngest-bootstrap-image.yml
MERGE_SHA="$(gh pr view 9453 -R "$R" --json state,mergeCommit --jq 'select(.state=="MERGED")|.mergeCommit.oid')"   # a 40-hex sha: this PR's merge commit on main (the PR itself, never a search)
[[ "$MERGE_SHA" =~ ^[0-9a-f]{40}$ ]] || { echo "PR 9453 is not merged: stop"; exit 1; }   # no output
git fetch origin main >/dev/null 2>&1
git show --name-only --format= "$MERGE_SHA" | grep -qx .github/actions/mint-infra-app-token/action.yml || { echo "that commit is not the second change: stop"; exit 1; }   # no output
TAG="$(git fetch --tags origin >/dev/null 2>&1; git tag --list 'vinngest-v*' --sort=-v:refname | head -1)"   # the current max tag
PREV="$(gh run list -R "$R" --workflow "$WF" --event workflow_dispatch --limit 1 --json databaseId --jq '.[0].databaseId')"
gh workflow run "$WF" -R "$R" --ref main -f ref="$TAG" -f mirror_only=true                  # the write the person approves
ID=""; for _ in $(seq 1 30); do   # bounded: up to 5 minutes for the new run to be listed
  ID="$(gh run list -R "$R" --workflow "$WF" --event workflow_dispatch --limit 1 --json databaseId --jq '.[0].databaseId')"
  [ -n "$ID" ] && [ "$ID" != "$PREV" ] && break; ID=""; sleep 10; done
[ -n "$ID" ] || { echo "no new run was listed in 5 minutes: stop"; exit 1; }                # expected: no output
gh run watch "$ID" -R "$R" --exit-status; echo "run rc=$?"                                  # run rc=0
git fetch origin main >/dev/null 2>&1
git merge-base --is-ancestor "$MERGE_SHA" "$(gh run view "$ID" -R "$R" --json headSha --jq .headSha)"; echo "ancestor rc=$?"   # ancestor rc=0
gh run view "$ID" -R "$R" --json jobs --jq '.jobs[]|select(.name=="bump-cloud-init-pin")|.steps[]|select(.name=="Verify DOPPLER_TOKEN_INFRA_APP present")|.conclusion'   # success
gh run view "$ID" -R "$R" --log | grep -F '##[notice]app=soleur-infra' | grep -o 'source=[^ ]*' | sort -u   # exactly one line: source=soleur-infra-app/prd
```

Side effects, so nobody is surprised: the `bump-cloud-init-pin` job mints a **real** installation token of the
`soleur-infra` App with `contents:write` and `pull_requests:write` on `soleur`, from the narrow source. The bump
targets the semver-max tag whatever tag was dispatched, so with the pin already at the max (the drift guard
green is the precondition, as in O4c) it ends `result=noop`: no push and no pull request. A `mirror_only`
run never arms auto-merge. The build job's own effects are O4c's (a digest-preserving mirror copy and a
cosign signature). The four outputs are the evidence: the run is green, its `headSha` descends from the
second change's merge (a stale pre-merge run cannot pass), the credential check passed, and the `app-token`
notice names the narrow project and never `source=soleur-infra-privileged/prd`. The `source=` grep is anchored on
`##[notice]app=soleur-infra`, the runner's rendering of the annotation: GitHub also echoes the composite's script
text into the log, and that echo (`source=${DOPPLER_SOURCE}/prd"`), like unrelated `source=` hits from other steps,
must not be counted. Read `source=` for what it
is: the project the run **requested**, derived from the validated input, not a value Doppler attested. The
proof that the narrow source is what served the credentials is the combination of the G7f pairing of the token
and the project (census), the `verify` stage (it lists the stored token's name and slug and compares the copies
with their sources; it never uses the token), and the successful mint with that token, which is what shows the
token is bound to `soleur-infra-app`. This run exercises the build job's caller only. The mint job's
credential steps run only when its `Decide` step returns `would-mint`, so its caller is proven by the next real
auto-mint's notice (the same `source=` field), and `apply-github-infra.yml::apply` keeps its token and now
also names `doppler-project: soleur-infra-privileged` explicitly. ADR-241 D11 flipped from `adopting` to
`accepted` on 2026-10-04 (#9462, run 37222544138) on the build-job proof plus the static suites.

**When a release run fails on the source, which stage fixes it.** The composite cannot tell these causes
apart (the Doppler CLI's stderr is suppressed so no value can leak; the two `not readable` lines carry only
the CLI's exit status, `doppler rc=<n>`) and does not guess; this table does. Read the failing line with
`gh run view <id> -R jikig-ai/soleur --log-failed | grep -F '##[error]mint-infra-app-token:'` (the runner
prefixes the real annotation with `##[error]`; the echoed script text has `::error::` and lists every alternative message, so it must not be matched). **First diagnostic for every
row: `bash knowledge-base/project/specs/archive/20261013-062704-feat-one-shot-9321-scoped-app-token-doppler/bootstrap.sh --stage verify`**
(read-only, needs no approval; its first red check names the cause). Only then pick a write stage.

| What the run shows | Cause | Remedy |
|---|---|---|
| `Verify DOPPLER_TOKEN_INFRA_APP present` fails (`DOPPLER_TOKEN_INFRA_APP is not available`) | the environment secret is missing or was deleted | agent re-runs `--stage mint-and-store-token` (plan, then `--apply --plan-digest <d>`; the person approves the write at the prompt) |
| the mint step reports `GITHUB_INFRA_APP_ID not readable from Doppler soleur-infra-app/prd` and `verify` shows the token missing or the slug mismatched | the stored read token is missing, revoked or out of step with the live one | `--stage mint-and-store-token` (add `--rotate-token` when a token exists but is rejected), then `--stage verify` |
| the same line, and `verify` shows the project or a value missing or unequal to its source | the project was emptied, or a value was lost | `--stage copy-app-values` (its plan, then `--apply --plan-digest <d>`), then `prove-live-app` |
| the same line, and `verify` is green | a transient Doppler outage (or a network failure on the runner) | re-run the failed job; nothing to change in Doppler. If the re-run fails the same way, the stored token is listed but rejected, which `verify` cannot see: run `--stage mint-and-store-token` with `--rotate-token` (plan, then `--apply --plan-digest <d> --rotate-token`; the person approves the write) |
| `... GITHUB_INFRA_APP_PRIVATE_KEY not readable ...` or `GitHub App credentials empty ...` | a value is missing from `soleur-infra-app/prd` | `--stage copy-app-values` (its plan, then `--apply --plan-digest <d>`), then `prove-live-app` |
| `... is not a valid RSA PEM` or `the installation-token exchange ... returned no token` | the copied key is stale or corrupted after an App key rotation | `--stage copy-app-values`, then `prove-live-app`; the rotation order below prevents it |
| `doppler-project must be exactly soleur-infra-app or soleur-infra-privileged` | a caller passed an unlisted source (a code regression, which census row G7f also reds) | fix the caller; nothing to re-run in Doppler |

After the remedy, re-run the failed job or re-dispatch.

If the second change merges before step 3, the failure is safe by construction: the
`Verify DOPPLER_TOKEN_INFRA_APP present` step fails before the App-token mint, and both jobs mint before
the tag and before the push, so no tag is created, nothing is pushed and no pull request is opened,
and the existing Slack failure post fires. It surfaces at the next carrier change or build dispatch, not at
merge, and the build job has by then already published its image, so the second change's description must
paste the `SOLEUR_BOOTSTRAP_READY_FOR_PR2` line the script printed. Running the script and re-running the job
recovers it.

**Do not run the #8609 R-step 2 (storing the runtime key's read token in the Tier-B project) before the second
change has merged.** Until then both release jobs still hold the broad token and would read it, which is the
reach this section removes. *(Dated 2026-10-03: this gate is satisfied once the second change merges; from then on
the two release jobs hold only the narrow token.)*

**Verification reads (names and counts only; no value is printed).**

```bash
doppler projects get soleur-infra-app --json >/dev/null && echo project-exists                          # project-exists
gh api --paginate repos/jikig-ai/soleur/environments/infra-privileged/secrets --jq '.secrets[].name' | grep -x DOPPLER_TOKEN_INFRA_APP   # DOPPLER_TOKEN_INFRA_APP
REPOL="$(gh api --paginate repos/jikig-ai/soleur/actions/secrets --jq '.secrets[].name')" || echo "repo secret listing failed: not clear"; printf '%s\n' "$REPOL" | grep -cx DOPPLER_TOKEN_INFRA_APP   # prints 0, and no "failed" line
doppler configs tokens -p soleur-infra-app -c prd --json | jq -r '[(. // [])[].name] | sort | join(",")'   # release-app-mint (empty output when no token exists: Doppler prints null for an empty list)
```

**The script is permanent for this feature.** It stays at its spec path as the rotation tool; census G7d
finds it by its content, including under `specs/archive/`, and fails if no such script exists. If it is
ever replaced, move it and keep the `soleur-infra-app` literal in the new file. Its `.env` record sits beside the
script and is gitignored, so it goes when the worktree that ran the bootstrap is removed; `verify` then reads one check
red ("the recorded slug is the live token and was stored") while its other lines, which are live, still pass. Only a
later `mint-and-store-token` re-records it, by minting a replacement and revoking the current token.

**Rotation.** After any rotation of the `soleur-infra` App private key, have the agent re-run the staged commands
(`preflight`, `copy-app-values`, `prove-live-app`, `mint-and-store-token`, `verify`, in that order; the person
approves each write at the Claude Code approval prompt on the exact command): `copy-app-values`
re-copies the two values on a hash difference and `prove-live-app` proves the copy with `GET /app`. Rotate in
this order so no release run sees a stale copy: add the new App key at GitHub, update both copies, prove
both, and only then delete the old key at GitHub (GitHub Apps accept several keys at once). To rotate the
read token on its own, the agent runs `--stage mint-and-store-token`, then the same stage again with
`--apply --plan-digest <d> --rotate-token`, which the person approves at the prompt on the exact command: it mints
a second token, stores it, and revokes the first only after the new one is stored and verified (new before old). A re-run that finds one
token it cannot show is the stored one (a lost `.env`, a crash between the steps) does the same
automatically; with two or more tokens it stops and prints the revoke commands. The read token is created
without an expiry (accepted: it is read-only on a project holding two values, and it is rotated on demand,
with every App key rotation or on any suspicion of exposure, rather than expiring on its own in the middle
of a release). Do not revoke the old read
token while a release run is in flight or queued (`gh run list -R jikig-ai/soleur --workflow build-inngest-bootstrap-image.yml --status in_progress`
and `--status queued`, `waiting`, `requested` and `pending` (an environment-approval hold is `waiting`), and the same five for `mint-inngest-bootstrap-tag.yml`, must all list nothing), because that run would fail at
its mint. A stale copy of the App key is detected only at the next release run, not before.

**Rollback, in this order.** A stale or rejected token, or a stale copy, is fixed forward first, with the
remedy column of the table above; roll back only when no remedy recovers. Each step gives its command and
what it must print. If #8609 R-step 2 has already run (the runtime key's read token is stored in
`soleur-infra-privileged/prd`), do not roll back: the revert hands both unattended release jobs the whole
project again, re-opening the D10 gate on `GITHUB_APP_RUNTIME_DOPPLER_TOKEN`; fix forward with the table above.

**Every fence below runs verbatim in a fresh shell** (an agent's Bash calls do not share variables): each one
derives what it needs from GitHub, and each gate ends in `exit 1`, so a pasted block stops at the first failed gate.

**(a) Revert the second change and push the revert.** This also reverts the bootstrap script fix carried in the
same diff, so a later re-run of the script needs it re-applied. The second change is looked up as PR 9453 itself
(a search for its issue number also matches unrelated pull requests), and the commit must touch the composite.

```bash
R=jikig-ai/soleur; BR=revert-release-app-source
MERGE_SHA="$(gh pr view 9453 -R "$R" --json state,mergeCommit --jq 'select(.state=="MERGED")|.mergeCommit.oid')"   # a 40-hex sha: the second change's merge commit
[[ "$MERGE_SHA" =~ ^[0-9a-f]{40}$ ]] || { echo "PR 9453 is not merged: stop"; exit 1; }   # no output
git fetch origin main >/dev/null 2>&1
git show --name-only --format= "$MERGE_SHA" | grep -qx .github/actions/mint-infra-app-token/action.yml || { echo "that commit is not the second change: stop"; exit 1; }   # no output
git switch -c "$BR" origin/main || { echo "branch setup failed: stop"; exit 1; }       # no output beyond git's own
git revert --no-edit "$MERGE_SHA" || { echo "revert failed: stop"; exit 1; }           # one new commit
git push -u origin HEAD || { echo "push failed: stop"; exit 1; }
gh pr create -R "$R" --fill || { echo "pr create failed: stop"; exit 1; }
gh pr merge -R "$R" --squash --auto || { echo "auto-merge not armed: stop"; exit 1; }
```

The merge waits for the required checks. This second fence re-derives the revert PR from its branch, so it can be
run again as often as needed; it prints a state other than `MERGED` until the merge lands:

```bash
R=jikig-ai/soleur; BR=revert-release-app-source
PR="$(gh pr list -R "$R" --head "$BR" --state all --json number --jq '.[0].number')"     # the revert PR, found from its branch
[[ "$PR" =~ ^[0-9]+$ ]] || { echo "no revert PR found: stop"; exit 1; }                  # no output
STATE=""; for _ in $(seq 1 27); do   # bounded: about 9 minutes
  STATE="$(gh pr view "$PR" -R "$R" --json state --jq .state)"; [ "$STATE" = MERGED ] && break; sleep 20; done
echo "state=$STATE"                                                                      # state=MERGED
```

**(b) Prove the broad token works again, BEFORE anything is revoked.** A complete block of its own, driven by three
variables: the run must descend from the revert's merge (so a run from before it cannot pass), the credential step
is the reverted one and must conclude `success`, and the reverted composite prints no `source=` field. The notice
itself must be present exactly once, so an empty or absent log cannot read as zero. The block sets `PROVED=1` only
when every check holds, and prints `PROVED=1` as its last line; any other last line means the proof has not passed.

```bash
R=jikig-ai/soleur; WF=build-inngest-bootstrap-image.yml; BR=revert-release-app-source
VERIFY_STEP="Verify DOPPLER_TOKEN_INFRA_PRIVILEGED present"     # the step name on main before the second change
EXPECT=0                                                        # the number of source= fields in the notice
BASE_SHA="$(gh pr list -R "$R" --head "$BR" --state merged --json mergeCommit --jq '.[0].mergeCommit.oid')"   # the revert's merge commit
[[ "$BASE_SHA" =~ ^[0-9a-f]{40}$ ]] || { echo "revert not merged: stop"; exit 1; }       # no output
TAG="$(git fetch --tags origin >/dev/null 2>&1; git tag --list 'vinngest-v*' --sort=-v:refname | head -1)"   # the current max tag
PREV="$(gh run list -R "$R" --workflow "$WF" --event workflow_dispatch --limit 1 --json databaseId --jq '.[0].databaseId')"
gh workflow run "$WF" -R "$R" --ref main -f ref="$TAG" -f mirror_only=true                  # the write the person approves
ID=""; for _ in $(seq 1 30); do   # bounded: up to 5 minutes for the new run to be listed
  ID="$(gh run list -R "$R" --workflow "$WF" --event workflow_dispatch --limit 1 --json databaseId --jq '.[0].databaseId')"
  [ -n "$ID" ] && [ "$ID" != "$PREV" ] && break; ID=""; sleep 10; done
[ -n "$ID" ] || { echo "no new run was listed in 5 minutes: stop"; exit 1; }                # no output
gh run watch "$ID" -R "$R" --exit-status; RUN_RC=$?; echo "run rc=$RUN_RC"                  # run rc=0
git fetch origin main >/dev/null 2>&1
git merge-base --is-ancestor "$BASE_SHA" "$(gh run view "$ID" -R "$R" --json headSha --jq .headSha)"; ANC_RC=$?; echo "ancestor rc=$ANC_RC"   # ancestor rc=0 (the run is newer than the revert's merge)
STEP_CONCL="$(gh run view "$ID" -R "$R" --json jobs --jq ".jobs[]|select(.name==\"bump-cloud-init-pin\")|.steps[]|select(.name==\"$VERIFY_STEP\")|.conclusion")"; echo "$STEP_CONCL"   # success
NOTICE="$(gh run view "$ID" -R "$R" --log | grep -F '##[notice]app=soleur-infra')"
NCOUNT="$(printf '%s\n' "$NOTICE" | grep -c .)"; echo "notices=$NCOUNT"                      # notices=1 (the notice is present, once)
PROVED=0
if [ "$RUN_RC" = 0 ] && [ "$ANC_RC" = 0 ] && [ "$STEP_CONCL" = success ] && [ "$NCOUNT" = 1 ] \
   && [ "$(printf '%s\n' "$NOTICE" | grep -c 'source=')" = "$EXPECT" ]; then PROVED=1; echo "source count ok"; fi   # source count ok
echo "PROVED=$PROVED"                                                                       # PROVED=1
```

**(c) Run only after (b) printed `PROVED=1`.** Only now remove the narrow credentials. The fence re-proves (b) from
the runs already on GitHub (a variable does not survive between shells): a successful run of the build workflow
that descends from the revert's merge, whose reverted credential step concluded `success` and whose notice appears
once with no `source=` field. It then stops at the first failed gate: the revert must be merged, a post-revert
proof must exist, no release run may be queued, waiting or in flight (it would fail at its mint once the secret
is gone; a failed or non-numeric listing counts as a failed gate, never as zero), and exactly one token slug must
be found. The slug gate comes before the first deletion, so an abort leaves nothing half done.

```bash
R=jikig-ai/soleur; BWF=build-inngest-bootstrap-image.yml; BR=revert-release-app-source
REVERT_SHA="$(gh pr list -R "$R" --head "$BR" --state merged --json mergeCommit --jq '.[0].mergeCommit.oid')"   # the revert's merge commit
[[ "$REVERT_SHA" =~ ^[0-9a-f]{40}$ ]] || { echo "revert not merged: stop"; exit 1; }     # no output
PROVED=0
for RID in $(gh run list -R "$R" --workflow "$BWF" --status success --limit 10 --json databaseId --jq '.[].databaseId'); do
  git merge-base --is-ancestor "$REVERT_SHA" "$(gh run view "$RID" -R "$R" --json headSha --jq .headSha)" || continue
  [ "$(gh run view "$RID" -R "$R" --json jobs --jq '.jobs[]|select(.name=="bump-cloud-init-pin")|.steps[]|select(.name=="Verify DOPPLER_TOKEN_INFRA_PRIVILEGED present")|.conclusion')" = success ] || continue
  PN="$(gh run view "$RID" -R "$R" --log | grep -F '##[notice]app=soleur-infra')"
  [ "$(printf '%s\n' "$PN" | grep -c .)" = 1 ] && [ "$(printf '%s\n' "$PN" | grep -c 'source=')" = 0 ] && { PROVED=1; break; }
done
[ "$PROVED" = 1 ] || { echo "no green post-revert run proves the broad token: run (b) first: stop"; exit 1; }   # no output
BUSY=0; for WF in build-inngest-bootstrap-image.yml mint-inngest-bootstrap-tag.yml; do for ST in in_progress queued waiting requested pending; do
  N="$(gh run list -R "$R" --workflow "$WF" --status "$ST" --json databaseId --jq length)" || { echo "run listing failed: stop"; exit 1; }
  [[ "$N" =~ ^[0-9]+$ ]] || { echo "run count is not a number: stop"; exit 1; }
  BUSY=$((BUSY + N)); done; done
[ "$BUSY" = 0 ] || { echo "release runs in flight or queued: stop"; exit 1; }                # no output
SLUG="$(doppler configs tokens -p soleur-infra-app -c prd --json | jq -r '(. // [])[] | select(.name=="release-app-mint") | .slug')"   # exactly one slug
[ -n "$SLUG" ] && [ "$(printf '%s\n' "$SLUG" | wc -l)" = 1 ] || { echo "not exactly one release-app-mint token: stop"; exit 1; }   # no output
gh secret delete DOPPLER_TOKEN_INFRA_APP --env infra-privileged -R "$R"; echo "rc=$?"    # rc=0
ENVL="$(gh api --paginate repos/$R/environments/infra-privileged/secrets --jq '.secrets[].name')" || { echo "listing failed: stop"; exit 1; }
printf '%s\n' "$ENVL" | grep -cx DOPPLER_TOKEN_INFRA_APP                                   # 0
doppler configs tokens revoke "$SLUG" -p soleur-infra-app -c prd >/dev/null; echo "rc=$?"   # rc=0
TOKS="$(doppler configs tokens -p soleur-infra-app -c prd --json)" || { echo "token listing failed: stop"; exit 1; }
LEFT="$(printf '%s' "$TOKS" | jq -r '[(. // [])[].name] | sort | join(",")')" || { echo "token listing unreadable: stop"; exit 1; }
echo "tokens left=[$LEFT]"                                                                  # tokens left=[]
# the person approves the next write; the line must end in the redirect
doppler secrets delete GITHUB_INFRA_APP_ID GITHUB_INFRA_APP_PRIVATE_KEY -p soleur-infra-app -c prd --yes > /dev/null
NAMES="$(doppler secrets -p soleur-infra-app -c prd --only-names)" || { echo "name listing failed: stop"; exit 1; }
echo "names left=$(printf '%s\n' "$NAMES" | grep -c GITHUB_INFRA_APP)"                      # names left=0 (names only, never values)
```

The `doppler secrets delete` line MUST end `> /dev/null`: the CLI prints every remaining secret of the config to
stdout on a delete, and the repo hook refuses the command without the redirect; the separate `--only-names`
read is the verification. A live credential with no consumer is exposure with no purpose, and revoking before
(b) has passed breaks the release jobs that still name it. The empty containers can stay; both Terraform
resources carry `prevent_destroy`, so removing them needs a PR that drops that guard first.

**Exposure the script cannot close.** An organisation-level secret named `DOPPLER_TOKEN_INFRA_APP`
would also be reachable from any branch's workflow. The script lists it when the `gh` login can read
the organisation's secrets and says INCONCLUSIVE otherwise. In that case run
`ORGL="$(gh api --paginate orgs/jikig-ai/actions/secrets --jq '.secrets[].name')" && printf '%s\n' "$ORGL" | grep -cx DOPPLER_TOKEN_INFRA_APP` (expected `0`; a failed listing prints nothing and must be read as unchecked, never as clear).
Listing organisation secrets needs the `admin:org` scope; a 403 means this login lacks it, so the exposure
stays unchecked and must be reported as unchecked, never read as clear.

## Local Terraform invocation

After the cutover the local invocation is **two nested loaders**, and the inner one carries
`--preserve-env`:

```bash
cd apps/web-platform/infra
doppler run -p soleur-infra-privileged -c prd --name-transformer tf-var -- \
  doppler run -p soleur -c prd_terraform --name-transformer tf-var --preserve-env -- terraform plan
```

**The inner `--preserve-env` is the safety, and it is load-bearing.** `doppler run` overrides
existing environment variables by default. Without the flag the inner (Tier-A) loader would
overwrite the outer (Tier-B) values, and a branch actor holding `DOPPLER_TOKEN_WRITE` could plant
`HCLOUD_TOKEN=<their own account>` in `prd_terraform` and have a privileged run plan against it.
With the flag, the outer values win **by construction** — it is not a property of what
`prd_terraform` happens to contain, and no census can read Doppler's contents to check.

Measured (plan Phase 2.8 sentinel): bare `--preserve-env` and `--preserve-env=TF_VAR_hcloud_token`
both keep the environment's value; the **source** name `HCLOUD_TOKEN` does not, because the
transformer has already renamed the key; and there is no `DOPPLER_PRESERVE_ENV` variable form. The
flag must be on the **inner** command — on the outer one it would preserve whatever the ambient
shell held, which is the opposite of the intent.

The same nesting applies to `infra/github` (`cd infra/github`). Every `doppler run` in a Tier-B CI
job carries the same flag, asserted by the census (Guard 2).

**The loaders inject `TF_VAR_*` only — the S3 backend's bare `AWS_*` is a separate, ambient leg.**
The `--name-transformer tf-var` flag renames every injected secret to `TF_VAR_*`, so neither
loader ever sets `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY`; terraform reads the backend
credentials from the already-exported shell env. For a state-**writing** invocation (`apply`,
`import`, `destroy`, `untaint`, `refresh`, `taint`, `state push`, `state mv`, `state rm`,
`state replace-provider`, `workspace new`, `workspace delete`) export the Tier-B read/write
pair first — the
`prd_terraform` pair is intentionally read-only post-O5b and its `PutObject` 403s mid-apply:

```bash
export AWS_ACCESS_KEY_ID=$(doppler secrets get TF_STATE_AWS_ACCESS_KEY_ID -p soleur-infra-privileged -c prd --plain)
export AWS_SECRET_ACCESS_KEY=$(doppler secrets get TF_STATE_AWS_SECRET_ACCESS_KEY -p soleur-infra-privileged -c prd --plain)
```

For read-only invocations (`plan`, `init`, `state pull`, `refresh`) the `prd_terraform` `AWS_*`
pair suffices today. *Dated note, 2026-12-28 (#14331):* that ends when the pair loses its read of
`soleur-terraform-state` (planned, on the owner's go). Write nothing new that depends on it; use the
Tier-B pair above. One wrinkle worth naming so it is not mistaken for the credential path: the inner
loader also injects `prd_terraform`'s `AWS_*` as `TF_VAR_aws_access_key_id`/
`TF_VAR_aws_secret_access_key` — undeclared-var noise the backend never reads.

*Dated note, 2026-12-10 (#13909):* since R2-O4 neither loader here supplies `cf_api_token_r2` or `cf_api_token_r2_soleur`, and neither variable has a default, so this recipe and `apps/web-platform/scripts/bootstrap-live-verify.sh` (its `doppler run -p soleur-infra-privileged -c prd --name-transformer tf-var` loader) stop at plan with a missing required variable. If a copy is re-added to `soleur-infra-privileged/prd`, they would hand it to Terraform instead. Use `scripts/lib/doppler-read.sh tfapply <args>`, which nests `soleur-r2-account-tokens/prd` outermost. The script's repoint is #13912.

### The `git-data-root-key` root now needs `-backend-config=bucket=…`

That root's `backend "s3"` block no longer pins a bucket literal — it is a **partial** backend, so
`init` fails without the bucket:

```bash
cd apps/web-platform/infra/git-data-root-key

# BEFORE the O8 migration:
terraform init -input=false -backend-config=bucket=soleur-terraform-state

# AFTER the O8 migration (and after GIT_DATA_ROOT_STATE_MIGRATED=1, which makes the loader
# refuse the legacy bucket so a late run cannot write back to the object O12 deletes):
terraform init -input=false -backend-config=bucket=soleur-terraform-state-privileged
```

Passing the wrong bucket is not a silent error: `init` reports the state as empty and the next plan
proposes to create every resource in the root. That is the shape to stop on, not to confirm.

The backend credentials are the `AWS_*` pair for whichever bucket is named — Tier-A `prd_terraform`
before O5b, `TF_STATE_AWS_*` from Tier B after it, and `GIT_DATA_ROOT_STATE_AWS_*` for the
privileged bucket. The PR plan job never initializes this nested root (detect-changes collapses it
into its parent, ADR-220 D2.2), so no PR-side backend config exists or is needed.

*Dated note, 2026-12-13 (#14068):* the `-backend-config=bucket=…` line above is unchanged (the endpoint move is noted under §State migration). A working directory initialised before #14068 still records the legacy endpoint: re-run init with `-reconfigure`, never `-migrate-state`, which would write the state object through a second, unproven path.

## R2 account-token project owner steps (#13623)

The isolated `soleur-r2-account-tokens` project (`apps/web-platform/infra/r2-account-tokens-project.tf`, ADR-241
2026-12-07 entry) has its own owner steps. They are prefixed `R2-` because O0-O12 above already name the Tier-B
rollout's steps. Each production-mutating step needs the owner's own typed go naming the exact command; an agent
checks names and sha256 digests only and never prints a value.

| Step | What | Done when |
|---|---|---|
| R2-O0 | Before PR-A merged: free one Doppler project slot (the free plan lists 10). A names-only `doppler projects --json \| jq -r '.[].name'` had to show 9 or fewer names, include `soleur`, `soleur-cla-evidence` and `soleur-infra-privileged`, and NOT include `soleur-r2-account-tokens`. Before deleting a project, check its integrations tab: deleting a project deletes its integrations. | **Done 2026-12-08**, before PR-A (#13690, `4b01b43de3`) merged that day; the merge's push apply then created `soleur-r2-account-tokens`. Kept as the record, and for the recovery below if a later project create hits the cap. |
| R2-O1 + R2-O2 | **Before PR-B (#13788) merges, after its review.** The merge's own push apply is the first opted-in run, so the secret must exist first. Mint the read service token `gha-r2-account-tokens` (access `read`) for `soleur-r2-account-tokens/prd`, prove it reads that project, and store it as the environment secret `DOPPLER_TOKEN_R2_ACCOUNT_TOKENS` on `infra-privileged`, in one pipe so the value is never printed. The exact pipe and its recovery are in §R2-O1+O2: the pre-merge pipe, below. *Amended 2026-12-08 (#13623-B): this replaces the earlier post-merge wording and its `<SECRET>`/`<ENV>` placeholders.* | The pipe prints `R2-O1+O2 stored`, and the pre-merge checks below pass. *Both done before #13788 landed (2026-12-09T22:59Z); recorded in #13623 comment 7572018519 on 2026-12-10. The pre-merge checks are retired; see the R2-O4 row's Done note.* |
| R2-O3 | Copy `CF_API_TOKEN_R2` and `CF_API_TOKEN_R2_SOLEUR` into `soleur-r2-account-tokens/prd`, one name at a time, without printing: `doppler secrets get <NAME> -p soleur-infra-privileged -c prd --plain \| doppler secrets set <NAME> -p soleur-r2-account-tokens -c prd --silent >/dev/null` (a bare `doppler secrets set` prints the config's values). Delete nothing yet. | The names exist in both projects and their sha256 digests match. **Done 2026-12-08**, on the owner's typed go: both names copied, both digests match the source, nothing deleted (#13623 comment 7531854906). The per-name sha256 check is re-run before the merge (below). *That re-run was check 4 of `r2_premerge_checks`, retired 2026-12-10; recovery ref in the R2-O4 row's Done note.* |
| R2-O4 | Irreversible. Only after PR-B's three opted-in jobs are green AND every other reader of the old copies is repointed: the operator lever `scripts/lib/doppler-read.sh tfapply` (it injects `soleur-infra-privileged/prd` into a break-glass apply, and neither variable has a default), the re-mint instructions in `scripts/followthroughs/r2-soleur-token-expiry-13505.sh`, the broad-copy note in the comment block above `variable "cf_api_token_r2"` in `apps/web-platform/infra/variables.tf` (stale, not broken, once the copy is gone), and the old-login census in `cloudflare-old-login-token-remint.md` (its script initialises `r2=absent`, sets it only when it lists `soleur-infra-privileged/prd/CF_API_TOKEN_R2`, requires `bb4a334a:active`, and so stops on `CF_API_TOKEN_R2 is absent` once the name is gone: repoint it to `soleur-r2-account-tokens/prd`, or retire that check, before the delete). *Amended 2026-12-08 (#13623-B): PR-B repoints the first three readers; the census script is the fourth, and stays open. The rest of the precondition is PR-B's three opted-in jobs green and the one-off names-only sweep (§R2-O4: the alias sweep). After R2-O4 a job that does not opt in has no isolated value to compare against (ADR-241, 2026-12-08).* *Amended 2026-12-10 (#13873, CTO rulings): the census script now reads `CF_API_TOKEN_R2` from `soleur-r2-account-tokens/prd`, so the fourth reader is closed and step (2)'s census check passes once that is on `origin/main`. Step (4) is chained to `r2_premerge_checks` (§The merging session's checks, before PR-B merges; define its block in the same shell first): its check 4 is the only comparison of the two copies in R2-O4, and a rotation that updated one copy only would otherwise go unnoticed before an irreversible delete. Checks 1, 2, 3 and 5 still hold after PR-B, so a `HALT` on any of them also stops the delete.* *Done 2026-12-10; the follow-up is #13909: see the R2-O4 row's Done note.* *Dated note, 2026-12-10 (#13909): "§R2-O4: the alias sweep" above is now §R2 alias sweep (names-only); the steps (1)–(4), the census check and the `r2_premerge_checks` block that the notes above cite are retired (recovery ref in this row's Done note); one more reader of the broad copies is still open, `apps/web-platform/scripts/bootstrap-live-verify.sh` (its nested loader reads `soleur-infra-privileged/prd`; §Local Terraform invocation); its repoint is tracked in #13912.* | Both: (a) `doppler secrets --only-names -p soleur-infra-privileged -c prd --json \| jq -r 'keys[]' \| grep -cx -e CF_API_TOKEN_R2 -e CF_API_TOKEN_R2_SOLEUR` prints `0`; (b) the next push apply's `apply` notice, read with §R2 account tokens, "Reading the loader's notice", carries `r2_broad_copies=absent`. Then #13623 closes. **Done 2026-12-10**, each step on the owner's typed go (#13623 comment 7589411468): (a) the names-only check found neither name in `soleur-infra-privileged/prd`, and both in `soleur-r2-account-tokens/prd`; (b) run 48568379728 (`apply-web-platform-infra.yml`, job `apply` 149230167864, event `push`, conclusion `success`) printed `r2_account_tokens=delivered r2_broad_copies=absent`, read from its annotations. The follow-up change is #13909. Recovery ref for the retired procedure (steps (1)-(4), `r2_premerge_checks`, `r2_o4_precondition`): `git show 2b999e179dd2:knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`. Of `r2_premerge_checks`, checks 1, 3 and 5 run on every opted-in job as loader refusals (`r2_account_tokens_token_missing`, `r2_account_tokens_unexpected_keys`, `doppler_token_tf_aliased`); check 2 (exactly one read token, `gha-r2-account-tokens`) has no on-demand form any more; check 4 compared the two copies R2-O4 deleted. |

**If the push apply fails on the project.**

- **The free plan is full:** the create fails. Then every later push apply stops at `Terraform apply`, and steps after
  it are skipped, among them the CF Access CI-SSH token sync, the tunnel verify, the SSH bridge and the SSH-provisioned
  apply. So host-provisioning changes merged after it are not delivered. Recover by freeing a slot (R2-O0) and
  re-running the push apply, or by merging a PR that drops only the two `-target=` lines (reverting the whole merge
  would also undo the #13627 loader hardening).
- **A project with that name already exists** (made by hand, or a create that succeeded at Doppler but timed out in the
  client): Terraform does not adopt it. Import the project, and its `prd` environment if one exists, rather than deleting them,
  with an `import` block in the same PR-and-apply path as any other change. The import ID format is given at the
  bottom of each resource's page in the DopplerHQ/doppler provider docs; it was not checked when this was written.

### R2-O1+O2: the pre-merge pipe

Run only on the owner's typed go naming this command. The session never prints a value.

```bash
T="$(doppler configs tokens create gha-r2-account-tokens -p soleur-r2-account-tokens -c prd --access read --plain 2>/dev/null)" \
  && [[ "$T" == dp.st.* ]] \
  && HOME="$(mktemp -d)" DOPPLER_TOKEN="$T" doppler secrets --only-names -p soleur-r2-account-tokens -c prd >/dev/null 2>&1 \
  && printf '%s' "$T" | gh secret set DOPPLER_TOKEN_R2_ACCOUNT_TOKENS --env infra-privileged --repo jikig-ai/soleur \
  && echo "R2-O1+O2 stored"; unset T
```

Each guard closes a hole:

- The `dp.st.` guard stops an empty `T`. Otherwise `DOPPLER_TOKEN=""` reads as unset and the CLI falls
  back to the owner's logged-in personal token, so the read proof passes vacuously.
- The throwaway `HOME` removes that fallback login.
- `2>/dev/null` keeps any token prefix in a Doppler auth error out of the transcript.

**Recovery from a half-failed pipe.** The token is created first, so a failed read check or
`gh secret set` leaves a live read token with no holder. Recover in three steps:

1. List the config's tokens by name, slug and creation time only (Doppler returns `null`, not `[]`,
   for an empty list, hence `(. // [])`):
   `doppler configs tokens -p soleur-r2-account-tokens -c prd --json | jq -r '(. // [])[] | "\(.name)\t\(.slug)\t\(.created_at)"'`.
2. Revoke the orphan (the newest `gha-r2-account-tokens` with no stored secret behind it) by its slug,
   on its own typed go naming the command:
   `doppler configs tokens revoke --slug <slug> -p soleur-r2-account-tokens -c prd`.
3. Re-run the pipe.

Without this, a re-run leaves two `gha-r2-account-tokens` entries. Before 2026-12-10 the
exactly-one check (check 2 of the retired `r2_premerge_checks`, recovery ref in the R2-O4 row's Done
note) halted on it.

### The merging session's checks, before PR-B merges

*Retired 2026-12-10 (#13909).* `r2_premerge_checks` gated #13788's landing (it printed `PASS`, #13623
comment 7572018519) and then R2-O4's delete (`PASS`, comment 7589411468). Procedure and recovery ref:
the R2-O4 row's Done note (§R2 account-token project owner steps).

### R2 alias sweep (names-only)

Run it on demand, and after any `r2_broad_copy_present` warning. It downloads both configs in-process
(`--no-fallback`, so no on-disk copy of either; `python3 -I`, so a stray `json.py` in the working
directory cannot load into a process holding both tokens) and prints names and tags only:

- `r2-broad-copies:` every broad stem key whose value is non-empty (the loader warning's rule; only
  ASCII letters are upper-cased, as jq's `ascii_upcase`; values are compared with trailing newlines
  removed, as the loader compares them), tagged `=equal:<NAME>` with the name of the live isolated token it equals, else
  `=differs` (names only either way). Then delete the key, after:
  - `=equal:<NAME>`: rotate that token in `soleur-r2-account-tokens/prd` (`CF_API_TOKEN_R2`: §Rotation
    row 2; `CF_API_TOKEN_R2_SOLEUR`: the RE-MINT block in
    `scripts/followthroughs/r2-soleur-token-expiry-13505.sh`). Every holder of the broad project's read
    token could read the live value.
  - `=differs`: the copy may still be a working account token (an unrevoked `_OLD`, a staged `_NEW`),
    and a stem key may hold something that is not an R2 token. With the verify recipe below, in order:
    1. Run it on each isolated token (`CF_API_TOKEN_R2`, `CF_API_TOKEN_R2_SOLEUR` in
       `soleur-r2-account-tokens/prd`). If either token gets no `success=true status=active` line with
       an id on either endpoint: STOP. The loader's own source is not live: repair it first (§Rotation row 2 / the RE-MINT
       block), then rerun the sweep. Revoke nothing.
    2. Run it on the copy (in `soleur-infra-privileged/prd`):
       - `success=true`, id equal to a live isolated id: the copy is a working credential of that token,
         readable by every `DOPPLER_TOKEN_INFRA_PRIVILEGED` holder. Delete the key and rotate that
         token, as for `=equal:<NAME>`.
       - `success=true`, id differs from both live isolated ids (any status: active, disabled,
         expired): confirm from its policies (`GET /accounts/<account_id>/tokens/{id}`, or
         `GET /user/tokens/{id}` for a user-owned token) that it is an R2 account token; if it is not,
         rename that stem key and keep it; stop. Otherwise revoke that token id (§Revoke recipe in
         `cloudflare-account-migration.md`), then delete the key.
       - `success=false` on both endpoints: the value authenticates nowhere and there is no id to
         revoke. Delete the key, or rename it and keep it if its owner says it holds something other
         than a Cloudflare token.
       - `verdict=no-read` or `refused: bad shape` on either endpoint: the check did not run. Stop and
         rerun; never conclude dead.
- `r2-aliases:` every broad key whose upper-cased name does NOT contain the stem and whose value is in
  the loader's comparison set: the two isolated values plus the non-empty values of the broad stem
  keys. A broad stem key is never itself reported as an alias. An opted-in job refuses such a key as
  `r2_account_tokens_aliased`, and so does a job that does not opt in when a stem key with that value
  is in the payload. Each is tagged, names only: `=equal:<NAME>` when it holds a live isolated value,
  else `=as:<COPY>[,<COPY>...]` naming the broad stem keys that hold the same value. Then delete it,
  after:
  - `=equal:<NAME>`: rotate that token, as for an `=equal:<NAME>` copy.
  - `=as:<COPY>`: confirm first, as for `=differs`, that the `<COPY>` token is an R2 account token: a
    stem key may hold something else. If it is not an R2 token, rename that stem key and keep the
    alias; stop. Otherwise follow that copy's own tag on the
    `r2-broad-copies:` line.

A clean pair prints `r2-broad-copies: none` and `r2-aliases: none`, and exits 0. If the isolated
project does not hold two distinct non-empty values, it also prints `isolated: want 2 distinct
non-empty values, got <n>` and exits 1:

```bash
python3 -I -c '
import json, subprocess, sys
def dl(p):
    r = subprocess.run(["doppler", "secrets", "download", "--no-file", "--no-fallback", "--format", "json", "-p", p, "-c", "prd"], capture_output=True, text=True)
    if r.returncode: sys.exit("download failed: " + p)
    return json.loads(r.stdout)
b = dl("soleur-infra-privileged"); i = dl("soleur-r2-account-tokens")
UP = str.maketrans("abcdefghijklmnopqrstuvwxyz", "ABCDEFGHIJKLMNOPQRSTUVWXYZ")
up = lambda k: k.translate(UP)
stem = "CF_API_TOKEN_R2"
nl = lambda v: v.rstrip("\n")
iso = {n: nl(i[n]) for n in ("CF_API_TOKEN_R2", "CF_API_TOKEN_R2_SOLEUR") if nl(i.get(n, ""))}
vals = set(iso.values())
copies = {k: nl(v) for k, v in b.items() if stem in up(k) and v}
tag = lambda v: "=equal:" + ",".join(sorted(n for n, x in iso.items() if x == v)) if v in vals else "=differs"
c = sorted(k + tag(v) for k, v in copies.items())
cmp = vals | {v for v in copies.values() if v}
atag = lambda v: tag(v) if v in vals else "=as:" + ",".join(sorted(k for k, x in copies.items() if x == v))
m = sorted(k + atag(nl(v)) for k, v in b.items() if stem not in up(k) and nl(v) in cmp)
print("r2-broad-copies:", " ".join(c) or "none"); print("r2-aliases:", " ".join(m) or "none")
if len(vals) != 2: print("isolated: want 2 distinct non-empty values, got", len(vals))
sys.exit(1 if (c or m or len(vals) != 2) else 0)'
```

**The verify recipe (a `=differs` copy, without printing it).** For a key `<KEY>` in `<PROJECT>`
(`soleur-infra-privileged` for the copy, `soleur-r2-account-tokens` for a live isolated token), ask the
account endpoint first, then the user endpoint (`<account_id>`: the Cloudflare account the token was
minted in), as `cloudflare-old-login-token-remint.md` does. The value is shape-checked before it
reaches a header, and the header is fed on stdin (`--header @-`, as in `cloudflare-account-migration.md`
§Revoke recipe), so the value never reaches argv or the output:

```bash
set -o pipefail; doppler run -p <PROJECT> -c prd --no-fallback --only-secrets <KEY> -- bash -c 'v="$(printf "%s" "$<KEY>")"; (LC_ALL=C; case "$v" in ""|*[!A-Za-z0-9._~+/=-]*) exit 1;; esac) || { echo "refused: bad shape" >&2; exit 1; }; printf "Authorization: Bearer %s\n" "$v" | curl --disable --noproxy "*" -sS --max-time 30 --header @- https://api.cloudflare.com/client/v4/accounts/<account_id>/tokens/verify' | jq -er '"success=\(.success) status=\(.result.status // "unknown") id=\(.result.id // "none")"' || echo verdict=no-read
set -o pipefail; doppler run -p <PROJECT> -c prd --no-fallback --only-secrets <KEY> -- bash -c 'v="$(printf "%s" "$<KEY>")"; (LC_ALL=C; case "$v" in ""|*[!A-Za-z0-9._~+/=-]*) exit 1;; esac) || { echo "refused: bad shape" >&2; exit 1; }; printf "Authorization: Bearer %s\n" "$v" | curl --disable --noproxy "*" -sS --max-time 30 --header @- https://api.cloudflare.com/client/v4/user/tokens/verify' | jq -er '"success=\(.success) status=\(.result.status // "unknown") id=\(.result.id // "none")"' || echo verdict=no-read
```

Each line prints `success=<bool> status=<status> id=<id>` (the id is an identifier, not a credential),
never the value. Only `success=true status=active`, on either endpoint, means live; `success=true` with
another status still names the token's id. `success=false` on both endpoints means the value
authenticates nowhere; on one endpoint alone it means nothing (an account-owned token is unknown to
`/user/tokens/verify`). `verdict=no-read`, `refused: bad shape` or no line means the check did not run:
never conclude the token is dead. The value is read through `$(printf ...)`, which drops trailing
newlines as the loader's export does, and never reaches argv. `verify`
proves only that the token is live, not what it may do: the policies
(`GET /accounts/<account_id>/tokens/{id}`, or `GET /user/tokens/{id}`) say whether it is an R2 token.

### R2-O4: before the delete

*Retired 2026-12-10 (#13909).* `r2_o4_precondition` gated R2-O4's delete; it printed `PASS` after the
`apply-deploy-pipeline-fix.yml` dispatch, run 48562391214 (#13623 comment 7589411468). It required
`r2_broad_copies=present`, which no loader prints after #13909, so it cannot pass again. Procedure and
recovery ref: the R2-O4 row's Done note (§R2 account-token project owner steps).

## Rollback

Each step's own rollback is in its row of the Operator Sequence. This section is O0's, because O0's
is the one that is not what it looks like.

### O0's rollback is NOT a plain revert

A revert of the Phase 2 commit deletes the new resource blocks **and their `prevent_destroy`
lifecycle pins with them**. Terraform would then read six live objects with no HCL declaring them
and plan a **destroy**: the `soleur-infra-privileged` project (with every secret O2 put in it), the
`infra-privileged` environment (with the Tier-B secret O3 put in it), and the
`soleur-terraform-state-privileged` bucket (which after O8 holds the **only** copy of the git-data
root-key state). `prevent_destroy` cannot save any of them, because a revert deletes the pin in the
same diff as the resource. *Dated note, 2026-12-13 (#14068):* after the #13199 P3 cutover that bucket
holds the stale legacy copy until its T+30 deletion; the live copy is in the Soleur-account bucket of the
same name.

**The rollback only goes forward.** It is a follow-up PR that does two things.

#### Set 1 — swap each resource this PR CREATED for a `removed` block that forgets, never destroys

All in `apps/web-platform/infra`:

```hcl
removed { from = github_repository_environment.infra_privileged                          lifecycle { destroy = false } }
removed { from = github_repository_environment_deployment_policy.infra_privileged_main   lifecycle { destroy = false } }
removed { from = github_repository_environment_deployment_policy.workspaces_luks_cutover_main lifecycle { destroy = false } }
removed { from = doppler_project.infra_privileged                                        lifecycle { destroy = false } }
removed { from = doppler_environment.infra_privileged_prd                                lifecycle { destroy = false } }
removed { from = cloudflare_r2_bucket.terraform_state_privileged                         lifecycle { destroy = false } }
```

(Written on one line each for readability; the committed form is the multi-line block the four
existing forgets already use.) `destroy = false` is the whole difference between a rollback and an
outage — without it `removed` means DELETE.

`github_repository_environment_deployment_policy.workspaces_luks_cutover_main` is on the list
because this PR created it too: that environment's live `deployment_branch_policy` was measured
`null`, so a run on any branch that cleared its reviewer click could deploy to it. Forgetting it
leaves the live policy in place, which is the safe direction; a revert would remove the policy and
re-open the branch reach.

#### Set 2 — restore the resources this PR FORGOT, with their resource blocks plus `import` blocks

Four in `apps/web-platform/infra`:

| Address | Import id form |
|---|---|
| `doppler_secret.github_app_id` | `soleur.prd.GITHUB_APP_ID` |
| `doppler_secret.github_app_private_key` | `soleur.prd.GITHUB_APP_PRIVATE_KEY` |
| `doppler_service_token.write` | `soleur.prd_terraform.<slug>` |
| `github_actions_secret.doppler_token_write` | `soleur:DOPPLER_TOKEN_WRITE` |

Two in `apps/web-platform/infra/git-data-root-key`:

| Address | Import id form |
|---|---|
| `doppler_service_token.git_data_root_read` | `soleur-git-data-root.prd.<slug>` |
| `github_actions_secret.doppler_token_git_data_root` | `soleur:DOPPLER_TOKEN_GIT_DATA_ROOT` |

The `<project>.<config>.<name>` and `<repository>:<SECRET_NAME>` shapes are the ones this repository
already uses (`apply-github-infra.yml`'s two import-id shapes, and the
`doppler_config.git_data_prd soleur.prd_git_data` recipe in `apply-web-platform-infra.yml`).

**Two of those six restore MANAGEMENT but not the VALUE relationship, and that is a real limit, not
a footnote.** A `doppler_service_token`'s `key` is returned by the API only at create time, and a
`github_actions_secret`'s `plaintext_value` is never readable back. So an adoption of
`doppler_service_token.write` leaves `key` unknown, and the `github_actions_secret` that consumes it
plans a rewrite with a value Terraform does not have. For those two pairs the honest rollback is to
**re-create** — a fresh service token and a fresh repository secret written from it, exactly as the
original resources did on first apply — with the adoption form kept here for the case where the
follow-up PR is restoring the declaration rather than the value. The two `doppler_secret.github_app_*`
addresses adopt cleanly: they pin `config = "prd"`, they carry `ignore_changes = [value]`, and the
live values are untouched by a forget.

#### Why the target list must not be tidied in the same PR

`apply-web-platform-infra.yml` applies this root with a `-target=` allow-list, and a `removed` block
is planned **only when its address is targeted**. The `-target=` lines for the four forgotten
addresses therefore stay until the forget has actually landed — an untargeted `removed` block leaves
the resource in state with no HCL declaring it, which the next untargeted apply reads as a plain
destroy. Removing those lines is R6 work, after the forget is confirmed, not rollback work.

#### The gate that makes O0 recoverable at all

O0's verification is a **stop, not a note**. If the push apply's plan JSON shows a `delete` action on
`doppler_secret.github_app_id` or `doppler_secret.github_app_private_key`, or if the `prd` key hashes
recorded before the merge have changed, the sequence halts at O0 — because that pair **is** the
`soleur-ai` App's live runtime identity, and its loss disconnects every connected user with no
rollback beyond pasting a key back. That is U1, and it is the reason this section exists in a
runbook rather than in a commit message.

## Related

- ADR-241 — the decision this runbook executes.
- `knowledge-base/legal/audits/2026-09-8209-prior-exposure-assessment.md` — the Art. 33 assessment.
  **Its L1 evidence limb must be gathered before O12 and O13**: GitHub Actions logs and run records
  expire at 90 days.
- `apps/web-platform/infra/github-infra-app-manifest.json`,
  `apps/web-platform/infra/github-board-app-manifest.json` — the two App manifests O1 and O1b use.
- `knowledge-base/engineering/operations/runbooks/github-app-provisioning.md` — the manifest flow,
  including the form-post helper and the permission-widening re-acceptance click.
- `tests/scripts/test-infra-privileged-tier-census.sh` — the PR-time guard for everything in
  §Consumer inventory.
