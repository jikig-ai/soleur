# shellcheck shell=bash
# apply-refusals.sh -- the refusals both Terraform apply steps of apply-web-platform-infra.yml run before any
# terraform plan or apply (#13737 ruling E1; extracted from two byte-identical inline copies, CTO ruling A on PR #13826).
#
# CALLED WITH `source`, never `bash`: the first command of the main `Terraform apply` step and of the bridge step
# (`Terraform apply (SSH-provisioned resources, over the bridge)`) after `set -euo pipefail`. Sourcing matters two ways:
# each `exit 1` below must stop the step's shell, and the step pipes through the `tf_redact_random_ids` function this
# file sources last (a deliberate coupling). Runs nothing that writes, and no Terraform except the read-only
# `terraform workspace show`.
#
# REFUSES Terraform config injected by an exported TF_* name outside the allow-set (or TERRAFORM_CONFIG, the legacy
# CLI-config alias), an auto-loaded tfvars/override file, any local change in the infra dir, a *.tf not in the commit
# (git status hides an ignored one), an index flag that hides an edit, or a non-default workspace. Each git/terraform
# read that fails refuses on its own, pointing to the red-run runbook; every refusal after the TF_* allow-set prints `$rec` (a
# re-run replays the same commit, so the fix is a PR). The main step runs it before its C2 bound and the graded apply, so a refusal cannot
# leave a half-apply; the bridge step's call is the recheck ahead of its plan.
#
# PINNED, line for line (comment-stripped logical lines), by plugins/soleur/test/terraform-target-parity.test.ts
# (APPLY_PRELUDE), which also pins the call line in both steps (APPLY_CALL) and runs this file through that call.
# The auto-load line is also matched by its exact text in apps/web-platform/infra/pr-plan-inert-tfvars.test.sh
# (AUTOLOAD_REFUSAL). Rationale: knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md
# ("Bridge-apply refusals", under ## apply).
bad="$(compgen -e | grep -E '^(TF_|TERRAFORM_CONFIG$)' | grep -vE '^(TF_VAR_[A-Za-z0-9_]+|TF_IN_AUTOMATION|TF_STATE_AWS_ACCESS_KEY_ID|TF_STATE_AWS_SECRET_ACCESS_KEY)$' || true)"; [[ -z "$bad" ]] || { echo "::error::a Terraform-read name outside the allow-set is exported, refusing the apply (remove or rename that Doppler key or \$GITHUB_ENV write, or add it to the allow-set per the Consumer (#13737) comment in .github/actions/infra-credentials/action.yml): ${bad//$'\n'/ }"; exit 1; }
rec="a re-run replays the same commit, so fix it in a PR to main; to unwedge main meanwhile, put a line containing exactly '[skip-web-platform-apply]' in the body of a commit on each PR merged before the fix (the fix PR itself must not carry it): it skips the apply, it does not perform it"
for g in terraform.tfvars terraform.tfvars.json '*.auto.tfvars' '*.auto.tfvars.json' override.tf override.tf.json '*_override.tf' '*_override.tf.json'; do m="$(compgen -G "$g")" || continue; printf "::error::Terraform auto-loads %q here, refusing the apply (%s)\n" "$m" "$rec"; exit 1; done
st="$(git status --porcelain --no-renames --untracked-files=all -- .)" || { echo "::error::could not read git status here; see the Re-running section of apply-web-platform-infra-red-run.md (the read failed, so the check it feeds did not run)"; exit 1; }; [[ -z "$st" ]] || { echo "::error::infra dir has local changes, refusing the apply ($rec): ${st//$'\n'/ }"; exit 1; }
ign="$(git ls-files --others -- ':(glob)*.tf' ':(glob)*.tf.json' ':(glob)modules/**/*.tf' ':(glob)modules/**/*.tf.json')" || { echo "::error::could not read git ls-files --others here; see the Re-running section of apply-web-platform-infra-red-run.md (the read failed, so the check it feeds did not run)"; exit 1; }; [[ -z "$ign" ]] || { echo "::error::a .tf file Terraform loads here is not in the commit (untracked or git-ignored), refusing the apply ($rec): ${ign//$'\n'/ }"; exit 1; }
lsv="$(git ls-files -v -- .)" || { echo "::error::could not read git ls-files here; see the Re-running section of apply-web-platform-infra-red-run.md (the read failed, so the check it feeds did not run)"; exit 1; }
hid="$(grep '^[a-zS]' <<<"$lsv" || true)"; [[ -z "$hid" ]] || { echo "::error::tracked files flagged assume-unchanged or skip-worktree, refusing the apply ($rec): ${hid//$'\n'/ }"; exit 1; }
ws="$(terraform workspace show)" || { echo "::error::could not read the Terraform workspace; see the Re-running section of apply-web-platform-infra-red-run.md (the read failed, so the check it feeds did not run)"; exit 1; }
[[ "$ws" == default ]] || { printf "::error::Terraform workspace is %q, not default, refusing the apply (%s)\n" "$ws" "$rec"; exit 1; }
# shellcheck source=tests/scripts/lib/tf-redact-random-ids.sh
source "${GITHUB_WORKSPACE}/tests/scripts/lib/tf-redact-random-ids.sh"
