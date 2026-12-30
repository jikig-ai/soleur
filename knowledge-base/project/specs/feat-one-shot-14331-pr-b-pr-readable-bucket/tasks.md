---
lane: cross-domain
plan: knowledge-base/project/plans/2026-12-30-security-pr-readable-state-bucket-and-pr-b-list-plan.md
---

# Tasks: #14331 PR B (Ref #14331, Ref #12158, Ref #9927, Ref #10390)

Branch `feat-one-shot-14331-pr-b-pr-readable-bucket`, draft PR #14986. Export `PU_TIERB=0` for every run. The plan's item table holds each file, anchor and red row. Groups 2 to 6 touch
different files and can run at the same time; the lead commits. In each group: change the test, see the row red, change the code.

## 1. Preconditions

- [ ] 1.1 Merge `origin/main` (PR #14943 edits four of our files). Read every anchor of the item table again.
- [ ] 1.2 Do not run `cleanup-merged`. Run no relay stage, no host replace, no resume or rollback, no workflow dispatch.

## 2. Group A: the bucket (one commit)

- [x] 2.1 `r2-soleur-account.test.sh`: `BUCKETS`, both counts in `p_exact_set`, texts, "a 5th". See G1 and G2 red.
- [x] 2.2 `terraform-target-parity.test.ts`: `soleurBuckets`, title, targets read from job `apply`. See it red.
- [x] 2.3 `r2-soleur-account.tf`: the resource and the header. `main.tf`: one comment.
- [x] 2.4 `apply-web-platform-infra.yml`: the `-target=` line in job `apply`, and the comment about untargeted plans.
- [x] 2.5 `encryption-posture-ledger.json`: see the sweep red, then add the row. Read both evidence pages on that day.

## 3. Group B: the comparison (one worker, one commit)

- [x] 3.1 New cases in `pr-stateless-plan.test.sh`: `state-after-comment`, `state-after-comment-end`, `state-after-no-newline` (first file ends in a `#` comment without a newline), `module-json-state`, `module-sentry`, `byte-order-mark`, `module-import`, `base-json-import`. A comment line that names the state in case `main`. Case list and `MIN_CASES`.
- [x] 3.2 `named.test.tf.json` with `{}` in case `code-only`; expected lists of the row and of `G2.14-code-unlisted`; mutant `G2.14-json-unlisted`.
- [x] 3.3 `outside_reads()`: bare `../` from the root, local modules outside `modules/`, roots with only `.tf.json`, links at any depth without `.terraform`; four new expected lines and `../m2`.
- [x] 3.4 `pr-stateless-plan.sh`: closed list per file, `byte_order_mark`, module imports, `refuse_file` with one way out per verdict and the base text of ruling F7, header (CQ4-3), "Not seen" lines.
- [x] 3.5 New anchor for the mutant `G2.3-second-state`. Rows for file name, way out and base text.
- [x] 3.6 Error output of the walk and the readers to `/dev/null`; one refusal case with a newline and `::error::` in its file name.

## 4. Group C: the relays (one commit)

- [x] 4.1 Both suites: `want`, `clean_state_env`, injected `TF_CLI_ARGS_init=-upgrade`. See the printed-init row (pf.7 write-token, pf.8b flip-read) and "zero unmodelled stub calls" red.
- [x] 4.2 Both relays: `-u TF_CLI_ARGS_init` in `TF_INIT_FIX` and `tf_output_value`.
- [x] 4.3 `scan_hex()` takes the path and removes it as a quoted literal; row lk.0b; `MIN_CASES`.

## 5. Group D: wording (one commit)

- [x] 5.1 `inngest-server.md`: UI-7, AN-14 with PAT-11, Y6 with its exception, the go for rehearsals, and the path of the ruling, R3-ARCH-1.
- [x] 5.2 `apps/keyward/README.md`: AN-13 with its stop on a mismatch, on the same line, both pinned sentences unchanged.
- [x] 5.3 `infra-validation-detect.test.sh`: TS18 header (V-2).

## 6. Group E: skills (one commit)

- [x] 6.1 `plan-sharp-edges.md`: one bullet right after "Run every literal command the plan itself prescribes".
- [x] 6.2 `ship/references/unattended-waits.md`: one paragraph before "1. **Merge order" (ruling F1).

## 7. Records (after group A, one commit)

- [x] 7.1 ADR-320: a dated progress entry, "from the merge of PR #14986".
- [x] 7.2 `model.c4`, then `scripts/regenerate-c4-model.sh`, then `c4-count-parity.test.sh`.

## 8. Verification

- [ ] 8.1 The four parts of Phase 3 at the same time, load checked first. Nothing skipped. The full comparison suite with Terraform 1.10.5 (75 s), the flip-read suite under a hex `TMPDIR` (89 s), `r2-soleur-account.test.sh` (97 s).
- [ ] 8.2 The new checks on `infra/github` of current `main` (AC 4). The commands of AC 6.
- [ ] 8.3 The affected gate of `soleur:work`, a push, and CI's required `test` check on the pushed head.
- [ ] 8.4 The `plan` comment of this PR: one added address (AC 2).

## 9. Before the merge

- [ ] 9.1 PR title, body (first line: production apply, 1/0/0, app deploy), `## Changelog`, `Ref` only, label.
- [ ] 9.2 Destroy marker: 0 hits in title, body and commits (AC 8).
- [ ] 9.3 The read-only bucket list, with the literal command of AC 10.
- [ ] 9.4 The drift reading right before enqueueing, held until the merge (AC 9, ruling F8).

## 10. After the merge

- [ ] 10.1 Started workflows, app deploy (AC 12). Apply log 1/0/0 and 0/0/0 (AC 13).
- [ ] 10.2 Comment on #14331 (AC 14).
