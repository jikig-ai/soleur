---
title: "security(infra): stateless PR plan and Tier-B state reads for the token relays (#14331 PR A)"
date: 2026-12-28
slug: security-stateless-pr-plan-tier-b-relays
branch: feat-one-shot-14331-inngest-tokens-out-of-state
issue: 14331
type: security
priority: p1
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# security(infra): stateless PR plan and Tier-B state reads (#14331 PR A)

## Enhancement Summary

**Deepened on:** 2026-12-28, by the architecture, security, simplicity and flow reviewers, the CPO (sign-off) and the CTO agent (rulings).

1. A PR that removes `.pr-plan-skip` now has its head planned. The first draft would have let it pass unplanned.
2. The comment has one filter for every dynamic string, shows the commit ids it compared, and names nested roots it did not compare.
3. The `plan` job is held to one Doppler call, and its checkout no longer keeps the job token on disk.
4. The write relay gets its sibling's checks, because it now holds a pair that can write state. Both relays start a clean shell.
5. The no-values test also runs in the required `test` check, and the first push comes right after the workflow change.
6. Keyward's recovery text stops naming a record that can no longer exist.

## Overview

First slice of #14331. Any pushed branch of this public repository can today read the shared Terraform state, and with it
the Inngest tokens and about 30 other generated secrets, through the read-only key pair in `soleur/prd_terraform`. A later
slice (O3) revokes that pair. This PR removes the consumers that would break:

1. The pull-request `plan` job stops reading live state. It plans the PR base and the PR head, each against an empty local
   state, and posts only names.
2. Both Inngest token relays read state with the main-only Tier-B pair. The write relay gets a durable home.
3. The keyward preflight stops reading remote state (CTO ruling F1 of 2026-12-28, which replaces "reads the Tier-B pair").
4. ADR-241, ADR-320 and ADR-341 record it, with no status change.

This PR moves, rotates and destroys nothing, so it needs no typed go. **It does start a production apply when it merges**:
`apply-web-platform-infra.yml` watches `apps/web-platform/infra/**`. The expected result is 0 added, 0 changed,
0 destroyed. See [What the merge starts](#what-the-merge-starts).

Design: `knowledge-base/project/specs/archive/20261229-112706-feat-one-shot-14331-inngest-tokens-out-of-state/cto-ruling-2026-12-28.md`.
Decisions of this slice: `decision-challenges.md` in the same folder.

Spec lacks valid lane: defaulted to cross-domain (TR2 fail-closed).

## Research Insights

### Premise Validation

- Open on 2026-12-28: #14331, #12158, #9927, #10390, #14370, #14448, and PRs #14800 and #14706. No open PR covers this work
  other than our own #14866.
- "The rundevoo root keeps its stateful plan" holds through its own required check `rundevoo-destroy-required`
  (`apply-rundevoo-infra.yml`). The `plan` job of `infra-validation.yml` plans it a second time. That second plan is dropped.
- The Sentry root never enters this matrix: `apps/web-platform/infra/sentry` is nested, so a Sentry change maps to
  `apps/web-platform/infra`. Its stateful plan is `sentry-destroy-required` in `apply-sentry-infra.yml`.
- "The keyward preflight should read the Tier-B pair" does not hold. #13822 (PR #14486, merged 2026-12-21) moved it away from
  that pair on purpose, because the preflight is documented as safe for an agent to run and the Tier-B pair can write state.
  Taken to the CTO agent: ruling F1.
- "`.github/workflows/infra-validation.yml` posts no secret today" was not assumed: the job injects the whole
  `prd_terraform` config into Terraform and posts Terraform's own text.

### Measurements (2026-12-28, Terraform 1.10.5, no live credential, no remote backend, no network)

| What | Result |
|---|---|
| Cold plan of `apps/web-platform/infra` | works: 414 to add, 0 to change, 0 to destroy |
| Its live reads | only Hetzner data sources: SSH keys by label, and the server types `cpx22` (twice) and `cpx12` (served by a local stub) |
| `data.terraform_remote_state.sentry` | overridden with an empty local state plus `defaults = { bastion_identity_dsn = <placeholder> }`; without a DSN-shaped default a precondition fails |
| Cold plan of `infra/github` | works: 6 to add, about 2 s; needs a placeholder `github_plan_actions_credential`, else the provider has no auth mode and the plan fails |
| Same tree on both sides | empty comparison: it is deterministic |
| Planted secret in a `random_id` keeper | 1 hit in the plan JSON, 0 hits in the projection |
| Edits to `cloud-init.yml`, `cloud-init-inngest.yml`, `cloud-init-registry.yml` | **invisible**: `user_data` of the six main servers is unknown in both plans |
| Attributes set in config but unknown in a cold plan | 210 addresses, 12.7 kB as text |
| `git archive` of the web-platform root | 0.4 s, 22 MB (the whole repository would be 637 MB) |
| Time | 1 min 55 s for one web-platform plan on a machine at load 40; CI's current plan takes 13 to 31 s and init 7 to 13 s, so two of each fit in the 10-minute job |

Every root in the matrix can be planned cold. The fallback for a root that cannot (`terraform validate` plus a static address
list) is therefore not built. A later root that cannot plan cold gets `.pr-plan-skip`, which keeps `validate` and gives it no
credential. Never a state read.

### Property List

1. No step of the `plan` job reads Terraform state or fetches a state credential, for any root. (Its Doppler token could still fetch the old pair
   until O3; that is the accepted residual.)
2. A PR comment names what the PR adds, removes and changes, and can never carry a value.
3. A reader of the comment cannot mistake "not visible here" for "no change".
4. After O3 both relays still work, and before O3 they work the same way.
5. The keyward preflight stays safe for an agent and works after O3.
6. The write relay can run from where it is committed.
7. The merge changes no production resource.

### Cut List

- A function that picks stateful or stateless per root: dropped. Every root left in the matrix is stateless (rulings F2, F2a).
- A static address list for a root that cannot plan cold: dropped, no such root exists (measured).
- A redaction pass over Terraform text: dropped, no Terraform text is posted any more.
- A second look for remote state in the plan JSON, a generated var file, test-only flags and a separate credential check in the relays: dropped after
  review. Missing credentials, the fixture, a real merge commit in the tests and the output read itself cover them.
- A new read-only key pair for keyward: dropped (ruling F1).
- Comparing references in the configuration to find hidden `user_data` changes: dropped. The list of files that may feed them
  covers it (ruling F4).

### Constraints found in the code

- `-refresh=false` does not stop data sources, and an `import` block makes a live provider read. Both have to be handled.
- The checkout is the PR's merge commit, so `HEAD^1` is the base and the diff is exactly the PR's effect. `fetch-depth: 2`.
- A var file outranks `TF_VAR_*`, so the fixture must not name `hcloud_token`.
- An undeclared name in a var file is only a warning; an undeclared name in `-var` is an error. So `ssh_key_path` goes into the fixture.
- A Terraform override block needs its base block. Write the remote-state override only for a side that declares the data source.
- A deleted root makes `validate` fail (its directory is gone), and with it `infra-validate-required`. That check is not in
  `scripts/required-checks.txt`, so it goes red without blocking a merge.
- `infra-validation.yml` does not block a merge; the `test` check in `ci.yml` does.
- `plugins/soleur/test/*` and `ci.yml` have no Terraform. Suites under `apps/web-platform/infra/**.test.sh` are registered by
  being there (ADR-252) and run in `deploy-script-tests` with Terraform 1.10.5.
- `registry-host-replace-dispatch.yml` fires on a push that touches `apps/web-platform/infra/variables.tf`, `zot-registry.tf`
  or `cloud-init-registry.yml`. Its own gate should answer `deliver=false` for an unrelated edit, but a host replace is on hold, so
  **this PR touches none of them** and does not wake it (P1).

### Learnings applied

All under `knowledge-base/project/learnings/`.

- `security-issues/2026-05-25-terraform-show-json-leaks-sensitive-variables-into-fixtures.md`: the plan JSON holds every value in
  clear text. It never leaves the work directory.
- `2026-09-27-an-import-block-breaks-terraform-test-and-a-count-ack-reaches-every-destroy.md`: strip `import` blocks.
- `2026-12-09-a-terraform-only-stub-let-a-review-seat-reach-prd-doppler.md`: test stubs cover `doppler`, `gh` and `terraform`.
- `test-failures/2026-09-25-an-env-scoped-skipif-lets-ci-go-green-with-the-check-dark.md`: no Terraform in CI is a failure, not
  a skip.
- `2026-10-04-the-credential-switch-was-small-and-its-fixes-and-runbook-commands-were-the-defects.md` and
  `2026-10-24-credential-tier-cutover-invalidates-recipes-asymmetrically.md`: sweep the printed recipes too.
- `2026-10-23-pr-plan-skip-sentinel-and-four-review-defect-classes.md`: the exclusion logic is tested on the shipped lines.

Community registries hold no tool that does this comparison (checked 2026-12-28, nothing installed).

## Research Reconciliation: brief vs. codebase

| Brief | Reality | Plan |
|---|---|---|
| Sentry and rundevoo keep their stateful plan in this job | Sentry is not in this matrix; rundevoo is, and is also planned by its own required check | Both keep the stateful plan in their own required check. rundevoo leaves this matrix by name (F2a) |
| The preflight reads the Tier-B pair | #13822 removed that on purpose | The preflight reads no remote state (F1) |
| Two ADRs get an amendment | F1 also changes a decision in ADR-341, and two edges of the C4 model become false | ADR-341 and `model.c4` are added |
| "Its push apply must show 0/0/0" | Correct, and the merge does start that apply | Stated in the PR body and checked after the merge |
| Stale passages: only in files this PR edits | `model.c4` is now one of them, so its passage is fixed too. ADR-100 is not edited | Three of the four files are fixed; ADR-100 stays on the list |

## Proposed Solution

### Part 1: the `plan` job

**Which roots.** The `dirs` step keeps its list and changes in three ways.

- `plan_directories` drops every root with `.pr-plan-skip` (as today) and, by exact name, `infra/rundevoo-run`. The list of names
  has one entry and carries the reason. Both kinds of exclusion print a `::warning::`.
- `directories` drops roots that no longer exist in the checkout, so `validate` does not fail on a deleted root.
- `plan_directories` keeps a deleted root, so the comment can list what goes away, and drops a root that is absent on both sides (a worker
  change always adds `apps/keyward/infra`).

The job's `if:` keeps `github.event_name == 'pull_request' &&` as its first line and gains `!cancelled()`,
`needs.detect-changes.result == 'success'` and `needs.validate.result` neither `failure` nor `cancelled`. Without that, a PR
that only deletes a root would skip the job, because `validate` is then skipped. No `||`.

**What the job holds.** The "Extract backend credentials" step goes. The Doppler variables go from the plan step. `actions: read`
goes. The step "Tier-A plan credentials (bounded substitutes)" stays, with its name and its placeholders, but the GitHub value
becomes an inert literal instead of `github.token`. What is left live is the read-only Hetzner token.
The checkout sets `persist-credentials: false`, so the job's write token is not in `.git/config` while providers run. The job makes exactly one
Doppler call, `secrets get HCLOUD_TOKEN_READONLY --plain`, and `secrets.DOPPLER_TOKEN` appears in that step only.

**The script.** `scripts/pr-stateless-plan.sh --root <dir> --out <dir>`, with `scripts/lib/pr-stateless-plan.jq`:

1. Check that `HEAD` is a merge commit. If not, stop with `not_a_merge_ref`. `--out` must be under `RUNNER_TEMP`, and `comment.md` must be a
   regular file, not a link.
2. Extract the root from both sides with `git archive` into a private work directory, removed on exit. A side without the root
   counts as empty. The script never stops because of a `.pr-plan-skip`: a head that has one is excluded by the matrix, and a PR that
   removes one must have its head planned (ruling F5).
3. On each side write `zz_pr_stateless_override.tf`: a local backend and, if the side declares
   `data "terraform_remote_state" "sentry"`, an override that reads an empty local file with inert defaults. A remote-state data
   source with any other name stops the run with `undeclared_state_read`.
4. Remove `import` blocks and record their `to` addresses. If one is still found afterwards, stop with `import_not_stripped`.
5. Run Terraform with a closed environment, set by unsetting everything else in a subshell and then `exec` (never `env -i NAME=value`, which puts the
   token on an argv): `PATH`, a temporary `HOME`, `LC_ALL`, `TF_IN_AUTOMATION`,
   `CHECKPOINT_DISABLE`, `TF_PLUGIN_CACHE_DIR` and the five `TF_VAR_*` names of the credentials step. No `AWS_*`, no `DOPPLER_*`,
   no `GITHUB_*`.
6. `init -lockfile=readonly`, then check in `.terraform/terraform.tfstate` that the backend is `local`.
7. `plan -refresh=false -lock=false -input=false`, with the base fixture, then the head fixture. Both sides get the same files in the same order. The
   existing "Generate CI SSH key" step stays, because the fixture points at its public key.
8. `terraform show -json`, then the projection.
9. Write `comment.md`. Every exit path writes one; the default text is "The comparison did not finish. See the run log."

Terraform's own output goes only to the run log, between `::stop-commands::` markers with a random token. The closing marker is written on
every exit path. The comment links to the run (P3).

**The projection** reads managed resources only and returns addresses and top-level attribute names. One writer function produces `comment.md`. Every
dynamic string (addresses, attribute names, import addresses, file names, directory names) passes its filter: characters outside
`A-Z a-z 0-9 _ . - [ ] " / :` and space become `?`. Every list is inside a code fence, so nothing in it renders or notifies. Each list is capped and says
how many entries it left out; the counts are always exact.

**The comment.**

```text
### Terraform comparison: `<root>`

**Not compared with live state. Replace and destroy are not shown here.** The apply on main refuses an
unacknowledged destroy only for the addresses it plans. A resource that only a manual dispatch applies, such as
a host, can have a replace pending while that apply is green.

<headline>  (base <short id>: 414 resources, head <short id>: 415 resources)   run: <link>

Added / Removed / Changed: names only
<details> Changed files. Only attributes of managed resources are compared
<details> Attributes unknown until apply, so not compared (address: names)
<details> Import blocks left out
Changed but not compared here: <nested roots>

Not shown: drift, replacements, outputs, provisioners, lifecycle, provider and backend settings, data sources,
remote-state reads, and preconditions on values unknown until apply (for example the size of a server's user_data). A moved block shows as one address removed and one added.
```

The headline never says "no changes". With an empty comparison it says: "No address was added or removed, and no compared
attribute of a managed resource changed." If the PR changed a file of the root that is not a test, a `.tf` file included, it adds: "The files below may still
change a host." (Amended by ruling V2, 2026-12-28.) A file that the root reads from outside its directory is extracted, compared and listed too (ruling V3). A changed `.tf` file below the root's top level, except under
`modules/`, belongs to another root (`sentry/`, `git-data-root-key/`, `cf-sandbox-trial/`). Its directory is named on the "Changed but not compared
here" line. The commit ids show when a comment is older than the PR's head, for example because a later run failed before this step.

| Case | Job | Headline |
|---|---|---|
| Both sides plan | green | counts |
| New root | green | all addresses added |
| Deleted root | green | all addresses removed |
| Deleted root whose base does not plan | green, `::warning::` | "Root deleted; its base does not plan" |
| Base has `.pr-plan-skip`, the PR removes it | as for any other root: the head must plan | counts, or "Comparison not available: the base does not plan" |
| Base `terraform plan` fails, head plans | green, `::warning::` | "Comparison not available: the base does not plan", plus the head's addresses |
| Head does not plan | red | "The head does not plan without state. See the run log." |
| Checkout, init, override or import-strip failure on either side | red | "The comparison did not finish. See the run log." |
| Both sides exist and both have 0 managed resources | red | "The comparison did not finish. See the run log." |

The comment step uses the action's `path:` input, so no text from the PR is put into a workflow expression. The header stays
`terraform-plan-<root>`, so the new comment replaces an old one. "Fail job on plan failure" stays as it is.

**The fixture.** `apps/web-platform/infra/tests/pr-plan-inert.tfvars` grows from 4 names to every variable without a default,
minus the five that the credentials step sets, plus three named extras: `webhook_deploy_secret_next`, `sentry_dsn` and `ssh_key_path`
(`/tmp/ci_ssh_key.pub`, exempt from the placeholder rule). Measured shapes: `admin_ips` as a
documentation range, 32 zeros for zone and account ids, the public legacy account id for `cf_r2_account_id` (a precondition wants
it), placeholders over 20 characters for the Better Stack tokens. A new variable without a default then needs one line here, and a
test says so.

### Part 2: the relays

Both relays read the output with one shape. It follows the ADR-344 runbook (`r2-soleur-account-move-13199.md`), including its clean shell start, because
the caller's `BASH_ENV` must not run while a key that can write state is in the environment:

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd \
  --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY -- \
  /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 \
    -u TF_LOG -u TF_LOG_CORE -u TF_LOG_PROVIDER -u TF_LOG_PATH -u TF_CLI_ARGS -u TF_CLI_ARGS_output \
    -u TF_DATA_DIR -u TF_WORKSPACE -u AWS_SESSION_TOKEN -u AWS_PROFILE -u AWS_DEFAULT_PROFILE \
  /usr/bin/bash --noprofile --norc -p -c '
    export AWS_ACCESS_KEY_ID="${TF_STATE_AWS_ACCESS_KEY_ID:?}" AWS_SECRET_ACCESS_KEY="${TF_STATE_AWS_SECRET_ACCESS_KEY:?}"
    unset TF_STATE_AWS_ACCESS_KEY_ID TF_STATE_AWS_SECRET_ACCESS_KEY
    exec terraform output -no-color -raw "$1"' _ "$TF_OUTPUT" 2>/dev/null
```

Terraform then gets two secrets instead of the whole `prd_terraform` config. The pair can write, but `terraform output` does not.

- **Flip-read relay.** `tf_output_value` changes as above. `tiera_read_check`, its verdict `prd_terraform_unreadable` and the `TIERA_*` constants go: at all three
  call sites the next line is the output read, which refuses before any write. (Amended by ruling V4: a names-only read on the failure path tells `tierb_unreadable`, the login or the network, from `output_unreadable`, everything else, in both relays.) The message names the causes: this login cannot
  read `soleur-infra-privileged/prd` (run `doppler login`), or the output is not recorded yet. The printed `terraform init` remedy uses the same pair, the
  same unset list and the same shell form.
- **Write relay.** Moves with `git mv` to `apps/web-platform/infra/scripts/relay-inngest-write-token.sh`. `tf_output_hash` and `apply_relay_env_secret` both call
  one new function with the shape above. The relay also gets its sibling's `env_check`, `doppler_hygiene`, `init_check` and `dp.st.` shape check, because an
  ambient Doppler setting could otherwise steer the call that fetches a state-writing pair. It refuses the write unless the SHA-256 of the value it is about
  to write equals `RELAY_HASH`; that compares two reads made at apply time, not the planned value, and a comment in the script says so. Every
  refusal comes before `mark_changed` and `gh secret set`. The baked library path becomes the repo-relative form its sibling uses. Its messages stop naming `prd_terraform`.
- **The write relay's record.** `ENV_FILE` is a git-ignored `.env` beside the script, and it does not move with `git mv`. At the new path `verify` fails "the
  recorded relay hash matches" until O4 re-relays the token. That is expected, and the runbook says so. Nobody writes the hash by hand, and this PR runs nothing.

No relay stage is run in this PR, not even a plan. Tests use stubs for `doppler`, `terraform` and `gh`.

### Part 3: the keyward preflight

The `state` step no longer calls Doppler or R2 (F1). `state.etag.pending` present: `refused`, naming the file. Otherwise:
`skipped`, reason "live state not checked; deploy checks it", with `pinned` and `pinnedEtag`. `etag`, `lastModified`, `liveEtag` and
`liveLastModified` go from the report. A pin file that cannot be read keeps today's `refused` or `unmeasured`. The exit code rules stay; `skipped` does not change the verdict. `deployCore`, `stateCreds` and
`stateGuard` do not change.

`recoverySteps`, which `stateGuard`'s refusals print, accepts "a preflight line [...] with state.status pass and state.pinned true" as an off-machine record. No such
line can exist after this change, so that clause goes from the code, README line 52 and the test's `RECOVERY` pattern. `pinnedEtag` is not a record: it is this
machine's own pin. What counts is the ETag printed at an apply or at a re-pin.

### Part 4: records

ADR-241, ADR-320, ADR-341, two runbooks, the C4 model and the stale passages. See
[Architecture Decision](#architecture-decision-adrc4).

## What the merge starts

Taken from every workflow's `on.push.paths` against the file list below.

| Workflow | Why it fires | Expected |
|---|---|---|
| `apply-web-platform-infra.yml` | `apps/web-platform/infra/**` | 0 added, 0 changed, 0 destroyed in both stages. Any drift already waiting in that root would be applied by this merge |
| `mint-inngest-bootstrap-tag.yml` | `inngest-arm-write-token.tf` and `inngest-host.tf` (comments) | `result=noop`, as after #14793 |
| `validate-vector-config.yml`, `codex-marketplace.yml` | `apps/web-platform/infra/*.sh`, `plugins/soleur/**` | green; checks only |
| `apply-delivery-gap-follower.yml` | runs after the apply above | nothing to do; it can re-dispatch `apply-deploy-pipeline-fix.yml` if a run of that workflow was evicted |
| `web-platform-release.yml`, `version-bump-and-release.yml` | `apps/web-platform/**`, `plugins/soleur/**` | the usual release |
| `deploy-docs.yml` | `plugins/soleur/skills/**` | the usual docs build |
| `infra-validation.yml`, `ci.yml` and the unfiltered checks | always | green |

Not started, and checked before the merge (AC 11): `registry-host-replace-dispatch.yml`, `apply-rundevoo-infra.yml`,
`apply-github-infra.yml`, `apply-sentry-infra.yml`, `apply-git-data-root-key.yml`.

## Implementation Phases

Tests come first in each phase (`cq-write-failing-tests-before`). Export `PU_TIERB=0` for every local run. Keep a command to about
a minute; run slow suites as separate parts.

### Phase 0: preconditions

1. Merge `origin/main`. Read PR #14800's diff of `infra-validation.yml` and PR #14706's file list again. Do not touch their
   worktrees.
2. Check that the merge is still an ordinary one: the five workflows named above are still not started by the file list.

### Phase 1: the stateless comparison

1. Write `apps/web-platform/infra/pr-stateless-plan.test.sh` (Guards 1 and 2) and see it fail. Its jq-only rows run with `--projection-only`, without
   Terraform. Register that mode in `scripts/test-all.sh`, so Guard 1 also runs in the required `test` check (as `inngest-luks-sole-copy.test.sh` does), and add its
   `DOUBLE_COVERED_ACK` entry. The "Terraform missing while `CI=true` is a failure" rule does not apply in that mode, because `ci.yml` has no Terraform.
   Promote the suite in `scripts/guard-vacuity-floor.test.sh`; do not raise `MAX_DEFERRED`.
2. Write `scripts/lib/pr-stateless-plan.jq` and `scripts/pr-stateless-plan.sh`.
3. Extend `pr-plan-inert-tfvars.test.sh` (Guard 3) and then the fixture.

### Phase 2: the workflow

1. Extend `infra-validation-detect.test.sh` (Guard 4) and see it fail. Then edit the `dirs` step, the `plan` job, the header comment of
   the file and `pull_request.paths` (the two new files under `scripts/`).
2. Update the pins listed under Files to Edit. For each changed pin, say in the commit which state it used to refuse and what refuses
   it now.
3. **Push here and read the `plan` job on PR #14866** (AC 1). This is the first plan against the real Hetzner catalogue and the only result that could
   send the design back to the CTO agent, so it comes before the other parts.

### Phase 3: the relays

1. Change the two suites first: the argv pin, the stub, and a row where the Tier-A read is the only one that works and the relay must
   refuse. Give the write relay's suite a behavioural part with stubs.
2. `git mv` the write relay, change both relays, update every reference.

### Phase 4: keyward

Tests, code, HELP, README, ADR-341.

### Phase 5: records and stale passages

ADRs, runbooks, C4 plus the regenerated JSON, `.pr-plan-skip` text.

### Phase 6: verification

1. Run the suites named in the acceptance criteria, then the affected gate that `soleur:work` runs.
2. Push, and read the `plan` job and its comment on the final head again.
3. Merge `origin/main` again before shipping.

## Files to Edit

- `.github/workflows/infra-validation.yml`
- `.github/actions/infra-credentials/infra-credentials.test.sh` (site B: the marker and the stub for the GitHub value)
- `apps/web-platform/infra/tests/pr-plan-inert.tfvars`
- `apps/web-platform/infra/pr-plan-inert-tfvars.test.sh`
- `apps/web-platform/test/seo-config-rules.test.ts` (only if its exemption text names the old reader)
- `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh`
- `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.test.sh`
- `apps/web-platform/infra/doppler-no-fallback.test.sh` (the rows of both relays)
- `apps/web-platform/infra/inngest-arm-write-token.tf` (comments only: the relay's path, the deleted probe)
- `apps/web-platform/infra/main.tf` (comment only: the "token" auth mode no longer describes the PR plan job)
- `apps/keyward/bin/keyward-admin.ts`
- `apps/keyward/README.md`
- `apps/keyward/worker/test/admin-cli.test.js`
- `apps/keyward/worker/test/account-census.test.js`
- `apps/factory-orchestrator/infra/.pr-plan-skip` (stale text)
- `plugins/soleur/test/infra-validation-detect.test.sh`
- `plugins/soleur/test/changed-path-readers.test.sh` (a deleted root)
- `plugins/soleur/test/terraform-target-parity.test.ts` (the PR-comment redaction pins, the `actions: read` pin, and
  the list of files that must contribute Terraform steps: this workflow leaves it, and a new row pins that the `plan` job calls the script)
- `plugins/soleur/test/r2-p4-fence.test.sh` (the class rows: the `plan` job, the new script, the write relay)
- `tests/scripts/test-relay-inngest-write-token-12158.sh`
- `tests/scripts/test-infra-privileged-tier-census.sh` (only if a row names a changed site)
- `.claude/hooks/grep-q-pipe-guard.test.sh` (only if its derived count moves)
- `scripts/lib/test-affected-paths.sh`
- `scripts/test-all.sh` (registers the projection rows; the comment of the write-relay suite, if it names the old path)
- `scripts/guard-vacuity-floor.test.sh` (promotes the new suite)
- `scripts/lint-orphan-test-suites.sh` (the `DOUBLE_COVERED_ACK` entry)
- `knowledge-base/engineering/architecture/decisions/ADR-241-terraform-credentials-are-tiered-main-only-environment-secrets.md`
- `knowledge-base/engineering/architecture/decisions/ADR-320-terraform-minted-secrets-must-not-land-in-tier-a-readable-state.md`
- `knowledge-base/engineering/architecture/decisions/ADR-228-generated-operator-scripts-are-non-interactive-by-default.md`
- `knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json` (generated)
- `knowledge-base/engineering/operations/runbooks/inngest-server.md`
- `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md` (its table, and the passage "For read-only invocations
  [...] the `prd_terraform` `AWS_*` pair suffices", which ends with O3)

Not edited, on purpose: `apps/web-platform/infra/variables.tf` (see the constraint above), `infra/github/main.tf`, `infra/github/variables.tf`,
`infra/github/README.md` and `apps/web-platform/infra/git-data-root-key/*` (each would start another apply). Their comments say that the
PR plan passes `github.token`; that is stale after this PR and goes on a list on #14331 for the next PR that edits each file anyway.

## Files to Create

- `scripts/pr-stateless-plan.sh`
- `scripts/lib/pr-stateless-plan.jq`
- `apps/web-platform/infra/pr-stateless-plan.test.sh`
- `apps/web-platform/infra/scripts/relay-inngest-write-token.sh` (moved)

## Open Code-Review Overlap

- #14341 (keyward custody audit follow-ups; names `keyward-admin.ts` and ADR-341): acknowledge. It is about the custody audit, not
  the preflight.
- #13854 (pin every graded apply line in `terraform-target-parity.test.ts`): acknowledge. Different rows.
- #14542 (heartbeat `.tf` files in `test-affected-paths.sh`): acknowledge. Different entry.
- #7942 (mutation batteries that run in no gate): acknowledge. The new suite runs its mutants inside the suite, so it does not add
  to that debt.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "replace the stateful plan with a stateless comparison. Plan the PR base and the PR head, each against an empty local backend with `-refresh=false`" | Part 1, Phases 1 and 2 | mapped |
| 2 | "Post only addresses added, addresses removed and names of changed attributes; never values, never plan JSON" | Part 1 projection, Guard 1 | mapped |
| 3 | "The comment header must say: \"Not compared with live state. Replace and destroy are judged by the apply on main.\"" | Part 1 comment | mapped; the second sentence was false for hosts, so ruling V1 replaced it |
| 4 | "The Sentry and rundevoo roots keep their stateful plan" | F2a: each keeps it in its own required check | mapped |
| 5 | "`sentry-destroy-required` and `rundevoo-destroy-required` are required checks: leave them unchanged" | no edit to either workflow; AC 11 | mapped |
| 6 | "First MEASURE whether a cold plan of the web-platform root works" | Measurements | mapped |
| 7 | "If a root cannot be planned cold, that root gets `terraform validate` plus a static added/removed address list" | - | descoped - justification: measured, no root in the matrix is of that kind; a later one gets `.pr-plan-skip` and keeps `validate` |
| 8 | "Cover how the job picks stateful or stateless per root, the case where a root is new or deleted in the PR, and how the output is proven to carry no values (a test with a planted secret)" | Part 1 cases, Guards 1, 2 and 4 | mapped |
| 9 | "Both token relays read Terraform state with the Tier-B pair" | Part 2, Phase 3 | mapped |
| 10 | "Move the write relay from [the archive] to a live path and update every reference" | Part 2, Phase 3 | mapped |
| 11 | "function `preflightStateCreds`: read the Tier-B pair [...] If that raises a real design conflict with the ruling, take it to the CTO agent" | Part 3; taken to the CTO agent, ruling F1 | mapped |
| 12 | "ADR-241 and ADR-320: dated amendments that record this design. Do not flip any status" | Part 4, Phase 5 | mapped |
| 13 | "fix the stale passages listed in [the #12158 comment], only in files this PR edits anyway" | Phase 5 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| The script, its jq file, their suite, the workflow and the fixture with its suite | asks 1-3, 6, 8 | asked |
| The `dirs` step and its two suites | asks 4, 8 | asked |
| The other pin suites (`infra-credentials`, `terraform-target-parity`, `r2-p4-fence`, tier census, `grep-q-pipe-guard`, `doppler-no-fallback`, `seo-config-rules`) | - | inferred - justification: they pin the lines that asks 1 and 9 change and go red otherwise |
| `lint-orphan-test-suites.sh` | - | inferred - justification: CTO ruling R2; a suite registered in two places needs an acknowledged entry there |
| `guard-vacuity-floor.test.sh` | - | inferred - justification: its shrink-only ledger goes red when a suite with an assertion floor is added under `apps/web-platform/infra/` |
| Both relays, their suites, `test-affected-paths.sh`, `test-all.sh`, `inngest-arm-write-token.tf`, `inngest-server.md` | asks 9, 10, 13 | asked |
| `keyward-admin.ts`, its tests, its README | ask 11 | asked |
| ADR-341 | - | inferred - justification: ruling F1 changes a decision that ADR-341 records |
| ADR-228 | - | inferred - justification: CTO ruling P2; its amendment lists every standing relay and where its test lives |
| `apps/web-platform/infra/main.tf` | - | inferred - justification: CTO ruling P1; its comment describes the credential that ask 1 removes |
| `model.c4` and its JSON | ask 13 | asked |
| `infra-credential-tiers-8209.md` | - | inferred - justification: its table states which credentials the `plan` job and the relays read, and this PR changes that |
| `apps/factory-orchestrator/infra/.pr-plan-skip` | - | inferred - justification: CTO ruling F3 requires the correction; the text names credentials this job no longer has |

### Split Assessment

- Subsystems touched: 9 - `.github`, `.claude`, `apps/web-platform`, `apps/keyward`, `apps/factory-orchestrator`, `plugins/soleur`,
  `scripts`, `tests`, `knowledge-base`
- Planned files: 38 | Estimated changed lines: about 1,400
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split - the natural seam is Part 1 (the plan job) from Parts 2 and 3 (relays and keyward). Not taken: the binding
  ruling fixes PR A as one slice, none of its parts needs a typed go, and two PRs would start the production apply twice. The phases are separate commits, so the
  seam stays available.

## User-Brand Impact

- **If this lands broken, the user experiences:** a delayed recovery of scheduled jobs and reminders. The write relay delivers the token
  that `op=rollback` and `op=resume` need, so a relay that cannot read state holds up an Inngest recovery. The merge also starts a production
  apply: drift that was already waiting could change or restart a host and interrupt users' sessions. A replace of a host that only a
  dispatch applies is no longer visible on the PR; the comment says so (ruling V1).
- **If this leaks, the user's data is exposed via:** a comment on a public pull request. Today a leaked `prd_terraform` value could open users'
  stored data. After this PR the only live credential that the `plan` job gives Terraform is the read-only Hetzner token, which exposes
  infrastructure details. A branch can still read the old state pair directly until O3.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** one leaked credential in one public comment is enough to expose stored user data, so
  `aggregate pattern` would be too weak, although this PR lowers that risk.

CPO sign-off: see [Domain Review](#domain-review).

## Observability

```yaml
liveness_signal:
  what: "the `plan` job of infra-validation.yml and its sticky comment on every PR that touches a root in the matrix"
  cadence: "per pull-request push"
  alert_target: "the PR's check list, read by the PR author"
  configured_in: ".github/workflows/infra-validation.yml, job plan"

error_reporting:
  destination: "GitHub Actions: `::error::` with a fixed verdict word, and a red job. No Sentry: nothing here runs in production"
  fail_loud: "a red `plan` job; the comment says that the comparison did not finish"

failure_modes:
  - mode: "Terraform text or a value reaches the comment"
    detection: "Guard 1 in pr-stateless-plan.test.sh, on every PR that touches the infra paths"
    alert_route: "red deploy-script-tests leg on the PR; on main, notify-main-failure emails ops"
  - mode: "a side was never planned and the comment looks empty"
    detection: "the resource counts in the headline, the red rule for 0 and 0, and Guard 2"
    alert_route: "red plan job on the PR"
  - mode: "a relay cannot read state with the Tier-B pair"
    detection: "both relays print verdict=tierb_unreadable (login or network) or verdict=output_unreadable (the login works), before any write"
    alert_route: "the person or agent that runs the stage; the relays run attended only"
  - mode: "the merge apply is not 0/0/0"
    detection: "the apply run's summary, read after the merge (AC 15)"
    alert_route: "reported on #14331; no old run is re-run"

logs:
  where: "GitHub Actions run logs"
  retention: "90 days"

discoverability_test:
  command: "grep -c Not.compared.with.live.state scripts/lib/pr-stateless-plan.jq"
  expected_output: "1"
```

## Architecture Decision (ADR/C4)

### ADR

No new ADR and no status change.

- **ADR-241.** Appended entry of 2026-12-28: the PR plan reads no state; what it still holds; both relays and which pair they read; the
  accepted loss (a forced replace no longer shows before merge); what this does not close (the pair is still readable by a branch until O3).
  Dated markers beside the two D4 bullets that become false ("State keys", "The PR plan") and beside residual R4. R2 stays open.
- **ADR-320.** A dated progress paragraph: the chosen path (remove the branch-readable read, move two states, evict nothing), with a link
  to the ruling. Status stays `proposed`.
- **ADR-228.** Dated entry: the write relay is one more standing relay under `infra/scripts/`; its test stays in `tests/scripts/`, an exception to "test
  beside it", because the suite registry and shard tables name it there.
- **ADR-341.** Dated amendment: the preflight reads no remote state; "superseded in part" markers on the amendment of 2026-12-21 and
  on the State, State recovery and Fix-round-3 passages; the
  frontmatter line. Rejected alternatives: the Tier-B pair, a new read-only pair now, waiting for O3.

### C4 views

`model.c4`, `views.c4` and `spec.c4` were searched for every state, tier, plan and relay claim, and the elements were listed. Actors and systems
checked: Contributor / PR Author, Founder / Operator, GitHub, Doppler, Cloudflare (both state buckets), Hetzner, Sentry, Inngest Redis. No element
and no edge is added or removed. Three edge descriptions change:

- `github -> ...` provider-auth edge: "token mode (the PR plan job's own read-only GITHUB_TOKEN ...)" becomes an inert placeholder.
- `github -> cloudflare`, state-backend part: the PR `plan` job no longer reads the state bucket; two required checks and the drift job still do.
- the CI credentials edge into `soleur-inngest/prd`: the destroy of the arm token is a fact (run 52041368175), not a condition.

Then regenerate `model.likec4.json` with the pinned LikeC4 version and run `plugins/soleur/test/c4-count-parity.test.sh`.

### Sequencing

The ADR entries describe what is true when this PR merges. The later slices are named as planned, not as done.

## Encryption Posture

No new store and no new connection. The two `.tf` files in the diff (`inngest-arm-write-token.tf`, `main.tf`) change in comments only (AC 10). The relays read the same
R2 state bucket over the same HTTPS endpoint as before, with a different key pair. The plan files of the `plan` job stay in the runner's temporary directory and
are removed when the script ends.

## Guard Contract

### Guard 1 - no value reaches the comment

**Property.** The comment holds only addresses, attribute names, file and directory names, commit ids, counts and fixed text, on every exit path.

**Assembly.** One chokepoint: `comment.md` is written by one function of `scripts/pr-stateless-plan.sh`, and every dynamic string passes that function's filter. The
workflow posts that file through `path:` and has no other public output: no `message:`, no `GITHUB_STEP_SUMMARY`, no artifact upload. The suite runs the real script on
a scratch git repository with a real merge commit, and the real jq file on synthetic plan JSON. The planted secret uses only characters that the filter keeps
(`A-Z a-z 0-9 _ -`) and sorts first in every list, and the suite asserts both. Otherwise a changed or cut-off copy would look like no leak. The same run
asserts at least 1 hit in the plan JSON before it asserts 0 hits in the comment.

**Threat model.** Accidental drift, such as an added field. Not deliberate evasion: someone who can push a branch can edit the workflow and
read the credential directly. O3 closes that. Accepted: literal strings used as `for_each` keys show up inside an address.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | the projection also returns the attribute's new value | RED |
| 2 | the projection returns nested keys of a map attribute (the planted secret is a map key) | RED |
| 3 | the failure path appends Terraform's error text to the comment (the planted secret is in a variable validation message) | RED |
| 4 | data sources are included again (the planted secret is in a data source's attribute name map) | RED |
| 5 | the filter runs on added addresses only, and a removed address holds a backtick, a newline and `${{` | RED |
| 6 | a changed file name with a backtick and a newline skips the filter | RED |
| 7 | an import address skips the filter | RED |
| 8 | the workflow gains a second public output (`message:`, the step summary or an artifact) | RED |
| 9 | the suite's search for the planted secret is given an empty string | RED |
| 10 | must PASS: a nested module address with a quoted `for_each` key | PASS |

### Guard 2 - the comparison is honest and reads no state

**Property.** A green comment means that both sides were planned from the code of that side, without remote state, with the same inputs.

**Assembly.** The two calls of one function `plan_side`, the backend check after `init`, the refusal of an unknown remote-state source before `init`, the list of files read from outside the root, the closed
environment list, and the case table in Part 1. Fixtures use `terraform_data`, which needs no provider download.

**Threat model.** Accidental drift. A root that computes something from the clock would differ between the sides; none does today (searched).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | the head is planned twice, the base never | RED |
| 2 | the backend override is not written (the fixture declares an S3 backend) | RED |
| 3 | a second `terraform_remote_state` with another name is added next to the known one | RED |
| 4 | the import strip stops at the first block (the fixture has two) | RED |
| 5 | an `AWS_ACCESS_KEY_ID` of the caller reaches Terraform, or the live token appears on an argv (a stub records both) | RED |
| 6 | either side misses either fixture | RED |
| 7 | a base plan failure turns the job red, or a base init failure turns it green | RED |
| 8 | both sides have 0 resources and the job is green | RED |
| 9 | the headline says "no changes" when only a cloud-init file changed | RED |
| 10 | Terraform is missing while `CI=true` and the suite skips | RED |
| 11 | the script ends green without planning the head because the base has a `.pr-plan-skip` that the PR removes | RED |
| 12 | the closing `::stop-commands::` marker is missing after a failed plan | RED |
| 13 | only a nested root's `.tf` file changed, and the comment does not name its directory | RED |
| 15 | an import block of an unexpected shape is accepted | RED |
| 16 | an attribute that is unknown until apply, or goes from null to unknown, is no longer reported (index, module, null) | RED |
| 17 | a root reads a file from outside its directory that is not on the list, or the list has a stale entry | RED |
| 18 | a link committed under the override's name is followed | RED |
| 19 | only top-level `.tf` code changed (a backend, an output) and the headline has no warning | RED |
| 14 | must PASS: a new root, a deleted root, a deleted root whose base does not plan, a base without the fixture | PASS |

### Guard 3 - the fixture is complete, inert and read by one consumer

**Property.** The fixture names exactly the variables that the cold plan needs, every value is a placeholder, and only the comparison script reads it.

**Assembly.** `pr-plan-inert-tfvars.test.sh`: the set of variables without a default, from every `.tf` file of the root, minus the names that the
credentials step writes (read from the workflow, not typed), plus three named extras. The consumer sets run over `git ls-files`.

**Threat model.** Accidental drift, above all an apply that starts to read the fixture. Same accepted residuals as the suite's header states today.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | a new variable without a default and no line in the fixture | RED |
| 2 | `hcloud_token` is added to the fixture (it would outrank the live token) | RED |
| 3 | a value with high entropy and no placeholder mark | RED |
| 4 | a second consumer, in an apply workflow, after the allowed one | RED |
| 5 | the walk over the tree sees no files | RED |
| 6 | must PASS: the lines of the fixture in another order | PASS |

### Guard 4 - which roots are planned

**Property.** The matrix holds every changed root except those with a sentinel and the one named root, and the job has exactly one way to a secret: one Doppler call that fetches `HCLOUD_TOKEN_READONLY`.

**Assembly.** The `dirs` step (the shipped lines are extracted and run, not a copy) and the whole `plan` job as parsed YAML: every step's `env`, `run`,
`uses` and `with`, and the job's `permissions`. The check allows one Doppler call and one step with `secrets.DOPPLER_TOKEN`, and refuses all others. It does not look
for forbidden names, because `doppler run --name-transformer tf-var` or the `infra-credentials` action would bring the pair back without naming it.

**Threat model.** Accidental drift, for example PR C or a revert that brings the backend step back.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | the name list is emptied, or gets a second entry | RED |
| 2 | the name is matched as a prefix (`infra/rundevoo-run-2` must stay in) | RED |
| 3 | a deleted root is dropped from `plan_directories`, or stays in `directories`, or a root absent on both sides is planned | RED |
| 4 | a second Doppler call appears after the compliant one: `secrets get AWS_ACCESS_KEY_ID`, `doppler run`, or the `infra-credentials` action | RED |
| 5 | `actions: read` or a second write scope comes back, or `persist-credentials: false` goes | RED |
| 6 | the `if:` loses the pull-request condition or gains `||` | RED |
| 7 | the extraction of the shipped lines returns nothing | RED |
| 8 | must PASS: an ordinary root next to an excluded one | PASS |

## Acceptance Criteria

### Before the merge

- [x] 1. On PR #14866 the `plan` job for `apps/web-platform/infra` is green, and its comment has the exact header text of Part 1 (amended by
  ruling V1) and non-zero resource counts for both sides.
  Met on `65b6251c9c`: 414 resources on both sides.
- [x] 2. The run log of that job shows the backend check with `local` for both sides. The job makes one Doppler call, and its
  permissions are exactly `contents: read` and `pull-requests: write` (Guard 4).
  Met on `65b6251c9c`, run 52365644306.
- [x] 3. `apps/web-platform/infra/pr-stateless-plan.test.sh`, `pr-plan-inert-tfvars.test.sh` and `plugins/soleur/test/infra-validation-detect.test.sh` pass, and
  every RED row of Guards 1 to 4 goes red for its own reason.
  Met on `e761a84546`: the suites carry the mutant rows, and the test-design seat re-ran a sample by hand.
- [x] 4. Guard 1's jq-only rows run in the required `test` check on PR #14866, and `MAX_DEFERRED` is unchanged.
  Met: `MAX_DEFERRED` is 47.
- [x] 5. Neither relay names `prd_terraform` or the `soleur` project as a source of state credentials, and `terraform output` runs only through the Tier-B
  read. Each suite has a row that sets `BASH_ENV`, `TF_DATA_DIR`, `TF_WORKSPACE` and `AWS_PROFILE` and shows that none takes effect. The write relay refuses when the
  second read differs from the first. Both relay suites pass, with stubs for `doppler`, `terraform` and `gh`. No relay stage was run.
  Met: 126 and 54 rows, with stubs.
- [x] 6. `git grep` for the old archive path of the write relay finds only plans, specs and archives. The relay's `--list` works from its new path in a clean
  environment, and `git check-ignore` matches `.env` and `bootstrap-runs.jsonl` beside it.
  Met.
- [x] 7. `keyward-admin.ts` has no `preflightStateCreds`; a preflight run in the tests makes exactly one Doppler call (`KEYWARD_CF_ACCOUNT_ID`) and opens no
  store. No text names a preflight line as a record of the ETag. The deploy tests are unchanged and pass. `cd apps/keyward/worker && bun test` passes.
  Met on `8f19388bfb`; the files have not changed since.
- [x] 8. ADR-228, ADR-241, ADR-320 and ADR-341 have their dated entries, and `git diff` shows no change of a status line.
  Met.
- [x] 9. The stale passages in `inngest-arm-write-token.tf`, `inngest-server.md` (three `op=arm` passages, including step 3b) and `model.c4` are fixed. ADR-100 stays
  listed on #12158. `c4-count-parity.test.sh` passes on the regenerated JSON.
  Met.
- [x] 10. The diffs of `inngest-arm-write-token.tf`, `inngest-host.tf` and `main.tf` have comment lines only (amended by ruling V6), and no other `.tf` file is in the diff.
  Met on `a77e35dd1a`.
- [x] 11. The diff touches none of: `apps/web-platform/infra/variables.tf`, `zot-registry.tf`, `cloud-init-registry.yml`, `infra/github/**`, `infra/rundevoo-run/**`,
  `apps/web-platform/infra/sentry/**`, any `apply-*.yml`, and the infra-credentials loader's `action.yml`. On the final diff, no workflow
  in the "Not started" list matches a changed path.
  Met on `a77e35dd1a`.
- [x] 12. `origin/main` is merged in before shipping. If #14800 or #14706 landed first, both their changes and ours are present.
  Met on `a1b3ce408e` (main `614dd77850`): #14800 is in; #14706 was still open on 2026-12-29. Read again just before the merge.
- [x] 13. The first line of the PR body says that the merge starts the web-platform apply and that 0/0/0 is expected. The body uses Ref, never Closes, for #14331,
  #12158, #9927 and #10390.
  Met on the live body, 2026-12-29: GitHub lists no closing reference.

- [ ] 14. (Amended by rulings Y1 and Y4.) The latest drift run for `apps/web-platform/infra` started after the last green push apply finished, and lists no address
  that the push apply plans (its targets and their dependencies). Every address that it lists is named in the PR body. Read just before the merge. Stop when the
  run lists an address beyond the nine of #10835 named in rulings Y1 and Y4, or another action for one of the nine, when an apply (push or dispatch) is red, queued, running or newer than the run, when `main` has a
  newer commit on a path that starts the push apply, or when the marker that acknowledges a destroy is in the PR or the merge message.

### After the merge

- [ ] 15. The push apply of `apply-web-platform-infra.yml` reads 0 added, 0 changed, 0 destroyed in both stages. If not: stop, report the numbers on #14331, and
  re-run nothing. `mint-inngest-bootstrap-tag.yml` reads `result=noop`.
- [ ] 16. A comment on #14331 records the merge, both run links, and four lists. The other readers of the old pair, which move before O3. The PR B list of `tasks.md`. For PR C: replace the named rundevoo exclusion with `.pr-plan-skip` and fix
  line 28 of its README. For the next PR that edits each file: the stale comments about `github.token` in the files under "Not edited", and the stale
  passages about the PR plan in `inngest-tls.tf`, `server.tf` and `apply-web-platform-infra.yml` (ruling V6).

## Test Scenarios

- unit: given two synthetic plan JSON files with a planted secret in a value, a variable, an output and a map key, when the projection runs, then only names come out.
- integration: given a scratch repository whose head renames one resource and adds one, when the script runs, then the comment lists one removed and two added.
- integration: given a head that only changes a cloud-init file, when the script runs, then the headline does not say "no changes" and the file is listed.
- integration: given a base that does not plan, when the script runs, then it ends green with a warning and lists the head's addresses.
- integration: given a base whose `init` fails, then it ends red.
- unit: given only a Tier-A login (the stub refuses the Tier-B project), when a relay's preflight runs, then it refuses, names the login as a possible cause and writes nothing.
- unit: given `state.etag.pending`, when the keyward preflight runs, then `state` is `refused`, the exit code is 1 and no store was opened.
- end to end: the PR's own CI run (AC 1). No browser test.

## Domain Review

**Domains relevant:** Engineering, Product (sign-off only)

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled the design on 2026-12-28 and six forks of this slice (rows F1 to F6 of `decision-challenges.md`).

### Product

**Status:** reviewed, signed off 2026-12-28
**Assessment:** The CPO agent signed off on the threshold and the two harms. It asked for two changes, both applied: name the production apply as a harm, and make a clean
drift run a condition of the merge (AC 14). On 2026-12-28 it confirmed the sign-off for the amended AC 14 (ruling Y1): the drift run is not clean, but no
pending change is one that this merge applies. The sign-off does not cover applying the six; #10835 stays open.
On 2026-12-29 it extended the sign-off to the nine addresses of ruling Y4, for this merge only. The replace of the Inngest host is not approved by it: that needs the operator's typed go,
after #14331, and first a proof that the moved write relay can read the main-only state, because `op=resume` needs its token.

No user interface is touched, so there is no Product/UX gate and no wireframe.

## GDPR / Compliance

No schema, migration, route or authentication code. The threshold triggers the check anyway: the PR adds no processing of personal data, no recipient and no
new store. It narrows what a public comment can carry. No register entry changes.

## Stack Skills

- soleur:typescript-node (for `apps/keyward/bin/keyward-admin.ts`; the project's own conventions win: no new dependency, `bun test`)
- soleur:nextjs-react (detector: `stack=nextjs`, `app_dirs=apps/web-platform`; does not apply, no file of the app is changed)

## Risks

| Risk | Handling |
|---|---|
| A change that forces a replace no longer shows before the merge | Accepted by the design ruling. The apply on main stops an unacknowledged destroy only for the addresses it plans (its targets and their dependencies). A host that only a dispatch applies (git-data, Inngest, registry, bastion) is judged when that dispatch runs; until then the drift job shows the pending replace. The comment says so, and its lists say where to look (ruling V1) |
| The owner's login cannot read `soleur-infra-privileged/prd`, so a relay fails during a recovery | An owner-authorized `verify` on 2026-12-22 read that config (archived plan of the flip-read cutover, `tierb_copy=equal`). The next owner-approved relay `preflight` measures it again. A relay names this cause as `tierb_unreadable` (rulings V4, V5) |
| The real Hetzner catalogue answers differently from the stub | The PR's own `plan` run measures it (AC 1). If the web-platform root cannot plan cold in CI, stop and take it to the CTO agent; do not restore a state read |
| A pin suite outside the affected set goes red only in CI | Files to Edit names the pins found by search; the full required checks run on the pushed head |
| PR #14800 changes the same workflow | Merge main before shipping; run Guards 3 and 4 again after the merge |
| Drift already waiting in the web-platform root is applied by this merge | AC 14 (amended by rulings Y1 and Y4): the drift run may list only addresses that the push apply does not plan, each named in the PR body; else report and do not merge |

## Rollback

Revert the merge commit. That brings back the state read in the `plan` job and the Tier-A reads. Both work until O3. After O3 a revert would break the `plan` job, so
from then on fix forward. The revert also touches `apps/web-platform/infra/**`, so it starts the same apply, with the same expected 0/0/0.

## Out of scope

PR B (the bucket), O1 to O3 (keys), PR C (backends and the ADR-320 gate), PR D and O4 (token rotation), PR E (the host replace). All are tracked on #14331, so no new issue is
filed here.

**Other readers of the old pair, found in the sweep.** They keep working until O3 and are not named in the scope of PR A. They must be moved before O3, so AC 16's comment
lists them too: `scripts/capture-bastion-host-key.sh`; the runbooks `bastion-host.md`, `inngest-luks-cutover-6894.md`, `cf-lb-a-record-gaplessness-verify.md` and
`vector-redeliver.md`; `apps/web-platform/infra/sentry/README.md`; `infra/github/README.md`; `plugins/soleur/skills/admin-ip-refresh/SKILL.md`; `scripts/lib/doppler-read.sh`, mode `tf`.
