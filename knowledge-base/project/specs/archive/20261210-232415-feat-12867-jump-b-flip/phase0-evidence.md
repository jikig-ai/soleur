# Phase 0 evidence: J-a merged (Ref #12867)

Measured 2026-12-09/10 on branch `feat-12867-jump-b-flip` at 248d864b9e (origin/main merged in, including J-a's
squash). Every line names the command or file it came from, so it can be re-run.

## The gate and the post-merge state

- J-a (#13684) merged 2026-12-09T22:51:36Z as `5071817a3464a23c320ff9c2fb589772dba082e4`
  (`gh pr view 13684 --json mergedAt,mergeCommit`). Gate `pr-merged 13684` is discharged.
- Post-merge apply: run 48424642320, "Apply web-platform infra", head `5071817a34`, completed success
  (`gh run view 48424642320 --json headSha,conclusion`).
- Probe: run 48425384220, `jump-dial-probe`, head `5071817a34`, completed success; its log carries
  `SOLEUR_JUMP_DIAL v=1 holder=web-1 verdict=PASS targets=3 ok=3` (`gh run view 48425384220 --log`).

## 0.1 Host-key pin

`apps/web-platform/infra/bastion-ssh-host-key.pub` on origin/main: one non-comment line, type `ssh-ed25519`, two
fields (`git show origin/main:apps/web-platform/infra/bastion-ssh-host-key.pub | grep -v '^#' | awk 'NF'`). Pass.

## 0.2 Names in J-a's merged code (premises that moved are marked)

- **Moved: the holder is a Terraform local, not a variable.** `apps/web-platform/infra/tunnel.tf`, line
  `  jump_holder            = "web-1"` in a `locals` block. `scripts/lib/jump-holder.sh` `jump_holder_committed()`
  reads it with the awk pattern `^  jump_holder[ \t]*=[ \t]*"(bastion|web-[0-9]+)"[ \t]*$` (exactly one line inside a
  `locals {` block). No `variable "jump_holder"` exists, and `scripts/lib/jump-holder.test.sh` and
  `tests/scripts/test-jump-holder-gate.sh` assert none does.
- **Moved: no rehearsal input or hop alias exists yet.** Generator
  `.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh`, called once from `action.yml` step "Generate the jump
  ssh_config" with `--holder "$HOLDER" --ci-key ... --out "$CFG"`. Aliases: `jump`, the holder name and IP, each
  target `<name> <ip>`, `Host *`. The bridge's `server-ip` input is a mode switch refused unless it equals web-1's
  private IP (`server_ip_refused`).
- `--holder bastion` `jump` block: `Host jump bastion 10.0.1.70`, `HostName 127.0.0.1`, `Port 2222`,
  `User soleur-jump`, `HostKeyAlias bastion`, `HostKeyAlgorithms ssh-ed25519`, `StrictHostKeyChecking yes`,
  `UserKnownHostsFile <out>.known_hosts`, `GlobalKnownHostsFile /dev/null`, no `ProxyJump`.
- Target rows: `Host <t> <ip>`, `HostName <ip>`, `Port 22`, `ProxyJump jump`, `ClearAllForwardings yes`,
  `HostKeyAlias <t>`. web-2's `User` is `root`.
- **Moved: the probe has no inputs.** `.github/workflows/jump-dial-probe.yml`: `on: workflow_dispatch:` with none;
  job gated `if: github.ref == 'refs/heads/main'`. Script `apps/web-platform/infra/scripts/jump-dial-probe.sh`
  (functions `emit`, `finish`); library `scripts/lib/jump-dial.sh` (`_jump_dial_sanitize`, `jump_dial_check`).
  Target parse: every `Host` line but `Host *`, first pattern; the first must be `jump`, the holder is its second word
  if it matches `^(bastion|web-[0-9]+)$`; every later `Host` is a target.
- Probe lines: `holder=<h> target=jump banner=n/a hostkey=<ok|mismatch|kex_closed|unreachable>`;
  `target=<t> banner=<ok|absent|skipped> hostkey=<ok|mismatch|jump_refused|unreachable|skipped>`;
  verdict `holder=<h> verdict=<PASS|FAIL> targets=<n> ok=<n>`. Library verdict words: `hostkey_mismatch`, `ok`,
  `jump_refused`, `unreachable`, `kex_closed`.
- **Moved: the header sentence.** The workflow header reads "WRITES NOTHING. It authenticates to the jump holder only
  (the CI key, ...)"; there is no "logs in to no target" sentence.
- tftest `apps/web-platform/infra/tests/jump-holder-role.tftest.hcl` runs: `default_holder_is_web_1`,
  `reject_a_web_host_keyed_bastion`, `reject_a_pin_path_outside_the_module`, `pin_mismatch_fails_the_bastion`,
  `pin_match_passes`, `pin_with_two_key_lines_fails`, `pin_with_a_trailing_comment_fails`,
  `header_only_pin_fails_once_the_key_is_known`, `pin_match_still_passes_as_a_plan`. The plan's
  `reject_an_override_to_bastion` does not exist.
- **Moved: nothing named R12** exists in the jump code; the TF_VAR override it addressed cannot occur against a local.

## 0.3 F7 set (input to the CTO ruling; the count is pinned after it)

Command: `grep -l 'cf-tunnel-ssh-bridge' .github/workflows/*.yml`, plus
`grep -lE 'INFRA_DIR|working-directory: *apps/web-platform/infra|chdir=apps/web-platform/infra|infra-credentials'
.github/workflows/*.yml` filtered to files that run `terraform` against the main root, triggers read with
`yaml.safe_load`.

| Workflow | Triggers | Match |
| --- | --- | --- |
| apply-deploy-pipeline-fix.yml | push (main, paths), dispatch | bridge; `INFRA_DIR` |
| apply-web-platform-infra.yml | push (main, paths), dispatch | bridge; `INFRA_DIR`; caller of `workflow_call`-only bastion-host-create.yml and bastion-host-replace.yml |
| git-data-cutover.yml | dispatch | bridge |
| workspaces-luks-cutover.yml | dispatch | bridge |
| workspaces-luks-verify.yml | cron `41 4 * * *`, dispatch | bridge |
| jump-dial-probe.yml | dispatch | bridge; in the union |
| cf-lb-overlay.yml | dispatch | terraform at the main root (missed by the 2026-12-08 read) |
| scheduled-terraform-drift.yml | dispatch (from Inngest) | `terraform plan` at the main root, real backend (missed by the 2026-12-08 read) |

Judgement case: infra-validation.yml (push runs `init -backend=false` + validate only; its plan job is
`pull_request`-only, real backend, `-refresh=false`, no bridge).

Ruled 2026-12-10 (plan U4): the criterion also takes the concurrency groups `terraform-apply-web-platform-host`
and `web-1-swap` (carried Ruling O), which adds key-rotate, inngest-key-rotate, inngest-provision-rehearsal and
web-platform-release (`grep -nE '^\s*group:.*(terraform-apply-web-platform-host|web-1-swap)' .github/workflows/*.yml`);
infra-validation is out. F7 = 12.

## 0.4 Merge triggers (push workflows whose paths match each PR's files)

> **Superseded 2026-12-10 (U3/U8):** the preflight shipped at `scripts/jump-flip-preflight.sh`, not under `apps/`;
> J-b1's `apps/` files are `apps/web-platform/infra/scripts/jump-dial-probe.{sh,test.sh}`, which fire the same three
> push workflows. The paragraph below is kept as written at Phase 0.

- J-b1: only `apps/web-platform/infra/scripts/jump-flip-preflight.sh` (the planned path) is under `apps/`; it alone
  triggers apply-web-platform-infra (`apps/web-platform/infra/**`), infra-validation (`apps/*/infra/**`) and
  web-platform-release (`apps/web-platform/**`). The generator, probe workflow, `tests/scripts/`, knowledge-base,
  `model.c4`/`model.likec4.json` and the ledger trigger none of them.
- J-b2 (as planned, before the Q1 ruling): `variables.tf`, the tftest and `bastion.test.sh` trigger
  apply-web-platform-infra, infra-validation and web-platform-release; `variables.tf` also wakes
  registry-host-replace-dispatch; `bastion.test.sh` triggers validate-vector-config (`apps/web-platform/infra/*.sh`);
  `terraform-target-parity.test.ts` triggers version-bump-and-release (`plugins/soleur/**`).
- Every merge also triggers the unfiltered push workflows: ci, codeql-main-alert-gate, merge-bypass-audit,
  secret-scan, skill-security-scan-corpus, skill-security-scan-postmerge, tenant-integration, vendor-pin-verify.

## 0.5 UF reads

The archived plan `knowledge-base/project/plans/archive/20261208-083217-2026-12-07-feat-bastion-jump-holder-dialer-pr-plan.md`
UF table carries no commands and no "after" delay. The definitions are in #12867 comment 7314752658; the commands and
the delay were set by the CTO ruling (plan U5).

## 0.6 C2 (R11)

`tests/scripts/lib/jump-holder-gate.sh` `ci_key_rotation_gate` refuses a plan that deletes, creates or forgets
`tls_private_key.ci_ssh` or `terraform_data.root_authorized_keys`, changes `doppler_secret.deploy_ssh_private_key`,
or deletes a bastion resource, unless `jump_holder_verdict` is `clear`. Wired into the per-merge step "Terraform plan
(allow-list, non-SSH resources only)" and the other infra applies, each followed by `ci_key_rotation_bound`.

## 0.7 Guard 2 mutations against the existing tests

Controls: `bun test plugins/soleur/test/terraform-target-parity.test.ts` 476 pass / 0 fail;
`bash apps/web-platform/infra/web-hosts-generic.test.sh` PASS (87 assertions, 0 failed). Each mutation applied to a
pristine copy, checked as landed with `cmp`, restored by copy, and the tree confirmed clean afterwards.

| Mutation | Result | Caught by |
| --- | --- | --- |
| M1 add `-target=hcloud_server.bastion` to the per-merge plan step | RED | parity: "no main-root workflow -targets a bastion address outside the stripped dispatch jobs" |
| M2 role map reads `hcloud_server.bastion.ipv4_address` | RED | web-hosts-generic: role-map structure row |
| M3 `local.bastion_private_ip = hcloud_server.bastion.ipv4_address` | RED | web-hosts-generic: literal row |
| M4 tunnel-write step "Terraform apply" gated `if: steps.bridge.outcome == 'success'` | SURVIVES | none yet; J-b2's step-order assertion |
| must-PASS: unrelated `-target=cloudflare_zero_trust_access_application.ssh` | green | n/a |

The `refClosure`-empty row has no subject until J-b2 adds that assertion.

## J-b1 revert rehearsal (2026-12-10, task 3.1)

At J-b1 head `efcca71866` (merge base with main `5071817a34`, J-a's squash; the branch holds one merge of main,
`248d864b9e`, so `git revert <base>..HEAD` refuses it as a merge and the inverse diff is used instead):

- In a scratch worktree, `git diff --binary --diff-algorithm=myers HEAD 5071817a34 | git apply --index` applied
  with no conflict: 27 files, 3650 insertions, 8716 deletions.
- `git diff --cached --name-only 5071817a34` is empty: the reverted tree is main's own tree at J-a's squash.
- Main's push runs at `5071817a34`: CI, both applies, Web Platform Release, Validate Vector config and Version Bump
  all `success`. Infra Validation run 48424642055 failed on `Failed to query available provider packages` (a
  registry fetch, not a gate); its next four main runs (`4e978cdc11` through `990e3745df`) are green.
- Forward patch-id (myers, `5071817a34..HEAD`) `238712175d66`; the inverse `0de3283b73ca`. The preflight's
  `revert_branch_green` compares the revert PR's diff against the local inverse, not these values.

Re-run at J-b1's final head (after review), then push the branch and open the draft PR stacked on J-b1.
