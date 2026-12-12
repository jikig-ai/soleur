# J-a evidence: R4 apply-site list (C2, `ci_key_rotation_gate`)

R4 (Ruled by CTO agent, 2026-12-07): `ci_key_rotation_gate` runs on the saved-plan JSON before every `terraform apply`
of the `apps/web-platform/infra` root, in every workflow. An apply without a saved plan becomes `plan -out`, then
`show -json`, then the gate, then `apply <plan>`.

## Enumeration

The list comes from the same parser that the C2 sweep (SW2) in `tests/scripts/test-jump-holder-gate.sh` uses. It parses
each workflow's YAML, joins line continuations, drops comments, heredoc bodies and quoted strings, and resolves
`working-directory`, `env`, `cd` and `-chdir`. It also counts `scripts/lib/doppler-read.sh tf|tfapply`, which runs
from `apps/web-platform/infra`:

```bash
bash tests/scripts/test-jump-holder-gate.sh --list-apply-sites
```

A plain grep gives the same per-file counts for this root:

```bash
grep -nE '^\s*(if !\s*)?(\S*doppler-read\.sh"? +tf\w* +|terraform( -chdir=\S+)? +)apply\b' .github/workflows/*.yml
```

That grep also returns other roots, which are not R4 sites:

- `apps/web-platform/infra/git-data-root-key`
- `apps/web-platform/infra/sentry`
- `infra/github`
- the rehearsal sub-roots `lb-staging`, `rung2-rehearsal` and `inngest-provision-rehearsal`

On 2026-12-07 it found 24 sites in 112 workflow files. `validate-vector-config.yml` and `test-pretooluse-hooks.yml`
mention `terraform apply` only in text and apply nothing. `scheduled-terraform-drift.yml` and the forbidden
`git-data-cutover.yml`, `workspaces-luks-cutover.yml` and `workspaces-luks-verify.yml` apply nothing to this root.

## Sites

`Converted?` is `no` when the site already applied a saved plan, so only the gate call was added. The gate call column
shows the exact call, or `PENDING` for the next round.

| Workflow | Job | Step | Converted? | Gate call |
| --- | --- | --- | --- | --- |
| bastion-host-replace.yml | bastion_host_replace | Terraform apply (bastion replace) | no (`$PLAN_DIR/tfplan`) | plan step, after `bastion_host_replace_gate` and `bastion_replace_jump_refusal`: `if ! ci_key_rotation_gate "$PLAN_DIR/tfplan.json"; then … exit 1; fi` |
| bastion-host-create.yml | bastion_host_create | Terraform apply (bastion birth) | no (`tfplan`) | plan step, after `bastion_host_birth_gate`: `source …/jump-holder-gate.sh`; `if ! ci_key_rotation_gate tfplan.json; then … exit 1; fi` |
| cf-lb-overlay.yml | ga_overlay | Terraform apply (the graded tfplan) | no (`tfplan`) | "Plan gate (exactly the GA trio, zero destructive)": `ci_key_rotation_gate "$RUNNER_TEMP/ga-overlay-plan.json" \|\| exit 1` |
| cf-lb-overlay.yml | ga_monitor_fix | Terraform apply (the graded tfplan) | no (`tfplan`) | "Plan gate (exactly the monitor update, pinned after-shape)": `ci_key_rotation_gate "$RUNNER_TEMP/ga-monitor-fix-plan.json" \|\| exit 1` |
| cf-lb-overlay.yml | ga_monitor_https | Terraform apply (the graded tfplan) | no (`tfplan`) | "Plan gate (exactly the monitor update, pinned https after-shape)": `ci_key_rotation_gate "$RUNNER_TEMP/ga-monitor-https-plan.json" \|\| exit 1` |
| cf-lb-overlay.yml | ga_pool_update | Terraform apply (the graded tfplan) | no (`tfplan`) | "Plan gate (updates confined to the pool/LB/policy set, origins plan-resolved)": `ci_key_rotation_gate "$RUNNER_TEMP/ga-pool-update-plan.json" \|\| exit 1` |
| apply-web-platform-infra.yml | apply | Terraform apply | no (`tfplan`) | PENDING (next round): on `tfplan.json` |
| apply-web-platform-infra.yml | apply | Terraform apply (SSH-provisioned resources, over the bridge) | **needs conversion** (no saved plan) | PENDING (next round): `plan -out`, `show -json`, gate, `apply <plan>` |
| apply-web-platform-infra.yml | inngest_host | Terraform apply (inngest-host) | no (`tfplan`) | PENDING (next round): on `tfplan.json` |
| apply-web-platform-infra.yml | inngest_host_replace | Terraform apply (inngest-host -replace) — Redis-volume-preserved assert | no (`tfplan`) | PENDING (next round): on `tfplan.json` |
| apply-web-platform-infra.yml | registry_host_replace | Terraform apply (registry-host -replace) — store-volume-preserved assert | no (`tfplan`) | PENDING (next round): on `tfplan.json` |
| apply-web-platform-infra.yml | registry_region_migrate | Terraform apply (registry region migration) — scope backstop | no (`tfplan`) | PENDING (next round): on `tfplan.json` |
| apply-web-platform-infra.yml | registry_luks_recut | Terraform apply (atomic recut) — completeness backstop | no (`tfplan`) | PENDING (next round): on `tfplan.json` |
| apply-web-platform-infra.yml | git_data_host_replace | Terraform apply (git-data-host -replace) — post-apply backstop | no (`tfplan`) | PENDING (next round): on `tfplan.json` |
| apply-web-platform-infra.yml | workspaces_luks_cutover | Terraform apply (workspaces-luks first provision) — live-volume-preserved assert | no (`tfplan`) | PENDING (next round): on `tfplan.json` |
| apply-web-platform-infra.yml | workspaces_luks_recut | Terraform apply (workspaces-luks recut) — live-volume-preserved + replace assert | no (`tfplan`) | PENDING (next round): on `tfplan.json` |
| apply-web-platform-infra.yml | web_host_create | Terraform apply (web-host birth) | no (`tfplan`) | PENDING (next round): on `tfplan.json` |
| apply-web-platform-infra.yml | web_host_replace | Terraform apply (web-host replace) | no (`tfplan`) | PENDING (next round): on `tfplan.json` |
| apply-web-platform-infra.yml | git_data_host_create | Terraform apply (git-data birth) | no (`tfplan`) | PENDING (next round): on `tfplan.json` |
| apply-web-platform-infra.yml | ci_ssh_token_replace | Terraform apply | no (`tfplan`) | PENDING (next round): on `"$RUNNER_TEMP/ci-ssh-plan.json"` |
| apply-web-platform-infra.yml | inngest_link_flag | Terraform apply | no (`tfplan`) | PENDING (next round): on `"$RUNNER_TEMP/flag-plan.json"` |
| apply-web-platform-infra.yml | vector_redeliver | Terraform apply (the graded tfplan) | no (`tfplan`) | PENDING (next round): on `"$RUNNER_TEMP/vector-redeliver-plan.json"` |
| apply-deploy-pipeline-fix.yml | apply | Terraform apply (`doppler-read.sh tf apply … tfplan`) | no (`tfplan`) | PENDING (next round): on `tfplan.json` |
| apply-deploy-pipeline-fix.yml | apply | Apply the bounded re-push (#7104) | no (`tfplan-repush`) | PENDING (next round): on `tfplan-repush.json`, after its `show -json … \|\| { … }` block |

No conversion was needed outside the two workflows held for the next round. The inngest rehearsal applies
(`inngest-provision-rehearsal.yml`) target their own sub-root, so this round did not touch them. It also did not touch
the inngest host-replace window (#8620/#9927).

## The call shape for the next round

The gate goes in the step that runs `terraform show -json <the applied plan> > <J>`, after that line, in the same job,
before the apply:

```bash
          # shellcheck source=tests/scripts/lib/jump-holder-gate.sh
          source "${GITHUB_WORKSPACE}/tests/scripts/lib/jump-holder-gate.sh"
          ci_key_rotation_gate <J> || exit 1
```

`if ! ci_key_rotation_gate <J>; then …; exit 1; fi` is also accepted.

- The sweep accepts a bare call that is not blocking only with `|| …` or `if !`.
- `<J>` must be the very file that `show -json` wrote from the plan that the apply applies, with no later `plan -out`
  of the same file between them.
- The step needs `DOPPLER_TOKEN` (prd_terraform) in its env, an initialised root, and the backend `AWS_*` pair. Only a
  plan that touches `tls_private_key.ci_ssh` reads them. Without them, such a plan refuses as `live-unreadable`.

A dry run on a scratch copy inserted that call after every one-line `terraform show -json tfplan… > X` in the two files.
That made 16 of the 18 sites green. Two sites need more than the insertion:

- the SSH-stage conversion
- the re-push, whose `show -json` ends in a `|| { … }` block

## Closing reading (2026-12-12)

All 18 previously `PENDING` rows in the table above were completed and merged in J-a (`#13684`, squash commit
`5071817a3464a23c320ff9c2fb589772dba082e4`), including converting the push-apply SSH stage to a saved plan
(`apps/web-platform/infra/ssh-stage.tfplan`) and gating the bounded re-push (`tfplan-repush`).

In J-a fix round 4 (recorded in the ADR-327 addendum of 2026-12-09), the C2 call shape moved from grading a pre-written
plan JSON to grading the saved plan binary directly (`ci_key_rotation_gate <plan>`, which runs `terraform show -json`
itself and records the plan file's sha256) paired with `ci_key_rotation_bound <plan>` directly before each apply.

Live sweep reading (`bash tests/scripts/test-jump-holder-gate.sh --list-apply-sites`, 2026-12-12): `FILES=115 SITES=24`,
24/24 `gated`.
