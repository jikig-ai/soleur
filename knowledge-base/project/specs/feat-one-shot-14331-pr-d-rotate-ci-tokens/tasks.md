# Tasks: #14331 PR D — Rotate CI Doppler Service Tokens on `soleur-inngest/prd`

Plan: `knowledge-base/project/plans/2027-01-02-security-14331-pr-d-rotate-ci-inngest-tokens-plan.md`
Branch: `feat-one-shot-14331-pr-d-rotate-ci-tokens` | Draft PR: `#15155` | Tracking: `Ref #14331` (never close `#14331`; PR E closes it)

## Phase 1: TDD Guard Updates (RED first)

- [ ] 1.1 Update Guard 3 in `apps/web-platform/infra/inngest-host-replace-preflight.test.sh`:
  - [ ] 1.1.1 Pin `VIOL:token-name` in `tf_viol` to exact `"inngest-ci-flip-read-2027-01-02"`
  - [ ] 1.1.2 Replace coarse `*lifecycle*|*ignore_changes*` match with a tokenized HCL check (using `scripts/lint-doppler-description-length.py`'s `tokenize`) requiring exactly one `lifecycle { create_before_destroy = true }` block on `doppler_service_token.inngest_flip_read` with zero other lifecycle attributes/blocks and zero other `lifecycle` blocks in the file
  - [ ] 1.1.3 Update `g3m11` (`ignore_changes = [name]` inside `lifecycle`) and `g3m13` (`"inngest-boot"` collision), add `g3m11b` (missing `lifecycle`), `g3m11c` (`create_before_destroy = false`), `g3m11d` (`prevent_destroy = true`), `g3m11e` (second `lifecycle` block), `g3m13b` (reverted pre-O3 `"inngest-ci-flip-read"`), and non-canonical must-PASS `ok.g3c`
  - [ ] 1.1.4 Run `bash apps/web-platform/infra/inngest-host-replace-preflight.test.sh` before `.tf` edits to confirm RED (`VIOL:token-name` and `VIOL:lifecycle`)
- [ ] 1.2 Update `#9927 D2-2` token guard in `apps/web-platform/infra/cutover-inngest-workflow.test.sh`:
  - [ ] 1.2.1 Replace the grep check at `:4665-4666` with a tokenized HCL check (using `scripts/lint-doppler-description-length.py`'s `tokenize`, zero new `lint-shell-capture-exit` S1 captures) verifying exact `name = "inngest-cutover-write-2027-01-02"`, `access = "read/write"`, by-reference `project`/`config`, and exact single `lifecycle { create_before_destroy = true }`
  - [ ] 1.2.2 Add Guard 2 mutation rows (deleted `lifecycle`, `create_before_destroy = false`, `ignore_changes = [name]`, second `lifecycle` block, reverted `name`, empty-file dispatch row) and non-canonical single-line `lifecycle` must-PASS row
  - [ ] 1.2.3 Bump `_EXACT_FLOOR` from `1111` to the exact measured assertion count and update the floor changelog comment

## Phase 2: Terraform Token Renames, Comments & Runbooks (GREEN)

- [ ] 2.1 Edit `apps/web-platform/infra/inngest-arm-write-token.tf`:
  - [ ] 2.1.1 Rename `doppler_service_token.inngest_cutover_write.name` to `"inngest-cutover-write-2027-01-02"` and add `lifecycle { create_before_destroy = true }`
  - [ ] 2.1.2 Update stale pre-O3 state-storage and rotation comments (recording `2027-01-02` O3 receipt `8303036602` and `create_before_destroy` rename semantics) while keeping `output "inngest_cutover_write_token"` (`sensitive = true`) unchanged
- [ ] 2.2 Edit `apps/web-platform/infra/inngest-flip-read-token.tf`:
  - [ ] 2.2.1 Rename `doppler_service_token.inngest_flip_read.name` to `"inngest-ci-flip-read-2027-01-02"` and add `lifecycle { create_before_destroy = true }`
  - [ ] 2.2.2 Update stale pre-O3 state-storage and rotation comments while keeping `output "inngest_flip_read_token"` (`sensitive = true`) unchanged
- [ ] 2.3 Raise `MIN_ASSERTIONS` and `MIN_MUTANTS` in `apps/web-platform/infra/inngest-host-replace-preflight.test.sh` to exact measured counts and confirm both `inngest-host-replace-preflight.test.sh` and `cutover-inngest-workflow.test.sh` pass GREEN
- [ ] 2.4 Update dated `2027-01-02` rotation notes in `knowledge-base/engineering/operations/runbooks/inngest-server.md` and `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`, and verify `python3 scripts/lint-infra-no-human-steps.py --changed` exits `0`

## Phase 3: Verification, `[ack-destroy]` Commit & Post-Merge O4 Sequencing

- [ ] 3.1 Run affected local verification suites:
  - `bash apps/web-platform/infra/inngest-host-replace-preflight.test.sh`
  - `bash apps/web-platform/infra/cutover-inngest-workflow.test.sh` (last measured `43.5 s`)
  - `bash scripts/followthroughs/inngest-write-token-revisit-12738.test.sh`
  - `bash tests/scripts/test-relay-inngest-write-token-12158.sh`
  - `bash apps/web-platform/infra/scripts/relay-inngest-flip-read-token.test.sh`
  - `bash apps/web-platform/infra/pr-stateless-plan.test.sh --projection-only` and `bash apps/web-platform/infra/pr-plan-inert-tfvars.test.sh`
  - `bun test plugins/soleur/test/terraform-target-parity.test.ts` (last measured `38.2 s`)
  - `bash scripts/guard-vacuity-floor.test.sh`
  - `python3 scripts/lint-doppler-description-length.py`
  - `python3 scripts/lint-infra-no-human-steps.py --changed`
  - `terraform -chdir=apps/web-platform/infra fmt -check inngest-arm-write-token.tf inngest-flip-read-token.tf`
  - CI's required `test` check and `infra-validation.yml` on the pushed head
- [ ] 3.2 Verify hard boundaries (`git diff --name-only origin/main...HEAD` has zero edits to `inngest-host.tf`, `relay-inngest-*.sh`, `apply-web-platform-infra.yml`, `ADR-320`, `ADR-241`, `model.c4`, or `encryption-posture-ledger.json`; zero auto-close keywords for `#14331`) and confirm implementation commit body contains `[ack-destroy]` on its own line
- [ ] 3.3 Execute pre-enqueue queue-rule Class R checks (full GraphQL `mergeQueue(branch:"main").entries(first:100)` with `hasNextPage == false` and `nodes.length == totalCount`, newest `apply-web-platform-infra.yml` push `apply=success`, latest `scheduled-terraform-drift.yml` clean), obtain the owner's typed go (`Operator-authorizes:`), merge PR `#15155`, and verify push apply logs `2 added, 0 changed, 2 destroyed`
- [ ] 3.4 Post-merge (Step O4, straight after PR D push apply): run `relay-inngest-write-token.sh` (`preflight` → `relay-env-secret` plan/approved-apply → `verify`) and `relay-inngest-flip-read-token.sh` (`preflight` → `relay-tierb-secret` plan/approved-apply → `verify`), verify `doppler configs tokens -p soleur-inngest -c prd` lists only the `-2027-01-02` CI tokens (old names absent), and record the receipt on `#14331`
