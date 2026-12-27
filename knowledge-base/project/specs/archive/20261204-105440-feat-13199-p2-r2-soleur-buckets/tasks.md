# Tasks — feat-13199-p2-r2-soleur-buckets

Plan: `knowledge-base/project/plans/2026-12-02-feat-r2-soleur-account-buckets-p2-plan.md`
Issue: Ref #13199 (P2), Ref #12931. Draft PR #13416. Never `Closes`.

## Phase 0 — Pre-flight (read-only)

- [x] 0.1 Working tree clean on `feat-13199-p2-r2-soleur-buckets`.
- [x] 0.2 Tier-B name check + single-line full-match shape check (python one-liner printing 0/1) for `CF_API_TOKEN_R2_SOLEUR` (value never printed); else record `unverified locally` citing #13199 comment 7358108628. **Result (2026-12-03):** name present (`doppler secrets --only-names` prints a boxed table, so the plan's `grep -cx` reads 0; an unanchored `grep -c` on the name reads 1), shape check printed `1`. No value printed.

## Phase 1 — Guards first (RED)

- [x] 1.1 Write `apps/web-platform/infra/r2-soleur-account.test.sh` (Guard 1: sibling `block_of`/`attr` helpers, mutation rows 1-9, must-PASS H2, floor) → RED.
- [x] 1.2 Add drift-scanner test row A2c → RED.
- [x] 1.3 Add `infra-credentials.test.sh` fixture key and the row-3 `TF_VAR_cf_api_token_r2_soleur` assertion.
- [x] 1.4 After 2.1, run `lint-encryption-posture.py --repo-sweep` → RED (unledgered stores).

## Phase 2 — Implementation (GREEN)

- [x] 2.1 `r2-soleur-account.tf` (3 buckets, WEUR caveat, `prevent_destroy`); `main.tf` alias `cloudflare.r2_soleur`; `variables.tf` `cf_api_token_r2_soleur` + `cf_account_id` description.
- [x] 2.2 `apply-web-platform-infra.yml`: three `-target=` lines in the default push-apply block.
- [x] 2.3 `infra-validation.yml`: placeholder printf + `--preserve-env` entry; stale comments (four→five, two→three, four→five, "40 chars of [a-z0-9]" → provider rule).
- [x] 2.4 `web-hosts-eu-pin.tftest.hcl`: 40-char dummy.
- [x] 2.5 `encryption-posture-ledger.json`: three rows (`does_not_defend`: token = read/write/delete on all Soleur-account R2 via derived S3 creds; re-evaluate at cutover).
- [x] 2.6 Census `TIER_B_NAMES` += `CF_API_TOKEN_R2_SOLEUR`.
- [x] 2.7 Drift scanner `*R2_SOLEUR*` arm before `*R2*` + header comment.
- [x] 2.8 Runbook `infra-credential-tiers-8209.md` Tier-B list; `admin-ip-refresh` SKILL.md credential list (File 14).
- [x] 2.9 Raise drift-test floor (126 → 127) and `MIN_ASSERTIONS` (175 → 176), dated comments.
- [x] 2.10 Run Guard 2 mutation rows 1-4 once as scratch mutations; record results in the PR body. **Result:** row1 reorder RED (A2c), row2 delete RED (A2c), row3 retarget RED (A2c), row4 widen RED (A2 + A2b); scanner restored clean.

## Phase 3 — Local verification

- [ ] T1-T11, T13-T15 from the plan's Phase 3 table, output bounded (T5: 15 tftest runs). **Local (2026-12-03):** T1 17/17, T2 26/26, T3 62 + 49, T5 fmt/init/validate, T6 468, T7 PASS 23 stores + 139/139, T8 507, T9 127/127, T10 176, T13 (see note), T14, T15 pass. Deferred to CI by owner instruction (host contention): T4, T5 `terraform test` (local runs died at run 11 of 15 on Bus error / SIGKILL under host memory pressure; runs 1-10 passed), T11. T13: actionlint clean with shellcheck off; full actionlint clean on infra-validation.yml; on apply-web-platform-infra.yml the host terminated shellcheck, so the edited run blocks were shellchecked directly (clean).

## Phase 4 — Go evidence (read-only)

- [x] 4.1 Push first; run the Phase 4 script as one invocation with the scratchpad path (set -euo pipefail, `timeout 480` + tool timeout >= 600000 ms, TF_LOG* unset, `doppler run --no-fallback`, EXIT-trap deletion, boxed-error filter, plan exit code, jq-only extraction, evidenced head SHA).
- [x] 4.2 Record `Plan: 3 to add, 0 to change, 0 to destroy`, three `create` on `cloudflare.r2_soleur`, account `66d4f93f` — or `fallback evidence: <reason>`. **Result (2026-12-03T09:13Z, evidenced head ebb07d2671b6090f17d1c94b8035dc77bab8497b, Terraform v1.10.5):** `Plan: 3 to add, 0 to change, 0 to destroy`; three `create` (`soleur-terraform-state-privileged`, `soleur-workspaces-luks-header`, `soleur-workspaces-luks-header-web`), `acct` `66d4f93f`, `location` `WEUR`, `provider_config_key` `cloudflare.r2_soleur` on all three. Deviations: inert placeholders added for the deploy-channel trio (`TF_VAR_webhook_deploy_secret`, `TF_VAR_cf_access_client_id`, `TF_VAR_cf_access_client_secret`: Tier B since #9294, absent from `prd_terraform`, so the as-written run failed `No value for required variable`); the filter also keeps unboxed `Error:` headings and the `variable "<name>"` line (with `-no-color` Terraform does not box diagnostics, so the as-written filter hid the error); `TF_PLUGIN_CACHE_DIR` pointed at a local provider cache and `timeout 1500` instead of 480 (host load ~60 timed out two runs; the EXIT trap removed the plan file every time).

## Phase 5 — Blast-radius read

- [x] 5.1 Read latest web-platform drift comment on #10835; `grep -F` against the default `-target=` block + one-hop `git grep`; name `registry-host-replace-dispatch.yml`; one PR-body line; re-read at go time. **Read 2026-12-03T07:59Z** (comment 7369394778, drift run 06:02Z, `Plan: 8 to add, 1 to change, 6 to destroy`): 9 changed addresses (git-data + inngest server/network/volume-attachment replacements, `hcloud_firewall_attachment.git_data` update, `terraform_data.host_kernel_marker_install{,_web2}` creates); 0 in the default `-target=` block, 0 referenced by any default-block resource (one hop; transitive closure not computed). `registry-host-replace-dispatch.yml` wakes on the `variables.tf` push (expect `deliver=false`).

## Phase 6 — Follow-ups and PR body

- [x] 6.1 Re-check duplicates, then file ONE issue: Tier-B drift-scanner coverage of `CF_API_TOKEN_R2` + `CF_API_TOKEN_R2_SOLEUR`, #13086 `expires_on` AC, milestone Post-MVP / Later, "Re-evaluate by 2027-02-01". **Filed #13505 (2026-12-03).**
- [x] 6.2 Comment on #13086 noting the 2027-03-02 expiry. **Posted 2026-12-03 (comment 7394635774).**
- [x] 6.2a CTO ruling 2026-12-04 (review security F1): P3 scope addition posted on #13199 — loader withholds `CF_API_TOKEN_R2_SOLEUR` and `CF_API_TOKEN_R2` by default, R2-managing jobs opt in, loader test row, bucket-scoped S3 creds for object consumers. **Posted 2026-12-04 (comment 7405905577).**
- [x] 6.2b CTO ruling 2026-12-04 (review architecture F1): expiry consequence added to the #13505 body (edited 2026-12-04).
- [ ] 6.2c Separate small PR (Ref #13505, does not gate this merge): notify-only follow-through script `scripts/followthroughs/r2-soleur-token-expiry-13505.sh` modelled on `arm-token-revisit-12229.sh` (exit 5 within 30 days of the recorded 2027-03-02 expiry, never 0), plus the `follow-through` label and `<!-- soleur:followthrough script=scripts/followthroughs/r2-soleur-token-expiry-13505.sh earliest=2027-02-01T00:00:00Z -->` directive on #13505.
- [ ] 6.3 PR body: production-mutation first line; `Ref #13199`, `Ref #12931`; Go evidence + head SHA; blast-radius line; same-names note; follow-up issue; go command `gh pr merge 13416 --squash`.
- [ ] 6.4 `gh pr ready 13416` and stop: no `--auto`, no merge.

## Operator holds (never agent-run)

- Merge of #13416 (= the apply) only on the owner's typed go naming `gh pr merge 13416 --squash`; the agent then checks the PR head equals the evidenced SHA and runs that command byte-identical.
- No auto-merge, no `terraform apply`, no dispatch, no Doppler/Cloudflare/GitHub-secret writes.
