---
title: "security(infra): the empty bucket soleur-terraform-state-pr-readable, and the PR B list of #14331"
date: 2026-12-30
slug: security-pr-readable-state-bucket-and-pr-b-list
branch: feat-one-shot-14331-pr-b-pr-readable-bucket
issue: 14331
type: security
priority: p1
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# security(infra): the empty PR-readable state bucket, and the PR B list (#14331 PR B)

## Overview

Second slice of #14331. It does two things:

1. It creates one empty R2 bucket, `soleur-terraform-state-pr-readable`, on the Soleur Cloudflare account. A later step moves the
   two states there that required pull-request checks read (Sentry and rundevoo). Nothing reads or writes the bucket yet.
2. It closes the "PR B list": check gaps and wrong wording that the review of PR A (#14866) left for this PR.

It moves, rotates and destroys no credential and no state, so it needs no typed go. **Merging it starts a production apply**:
`apply-web-platform-infra.yml` watches `apps/web-platform/infra/**`. Expected: 1 to add (the bucket), 0 to change, 0 to destroy.
The merge also releases and deploys the app, as every change under `apps/web-platform/**` does.

References are `Ref`, never `Closes`: #14331, #12158, #9927, #10390. PRs C, D and E and steps O1 to O4 still follow.

Binding design: `knowledge-base/project/specs/archive/20261229-112706-feat-one-shot-14331-inngest-tokens-out-of-state/` (`cto-ruling-2026-12-28.md`,
`decision-challenges.md`, `tasks.md`) and the rulings Y6 to Y11 in the comments of #14331. This plan does not reopen it. Rulings made for this
PR (F1 to F8) are in `knowledge-base/project/specs/feat-one-shot-14331-pr-b-pr-readable-bucket/decision-challenges.md`.

No spec exists for this branch, so the lane defaults to `cross-domain` (fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-30. All deepen-plan gates pass (user impact, observability, encryption, guard contract, scope check; no UI, no PAT, no autonomous task).
**Agents used:** CTO (rulings F1 to F8), CPO (sign-off), architecture-strategist, code-simplicity-reviewer, spec-flow-analyzer, security-sentinel, one advisor consult, one pass over the sharp-edges catalogue, one pass
over negative claims and consistency. The panel was kept proportionate, because the design is ruled: no per-skill or per-learning agents, and no TypeScript reviewer for the one changed test array.

1. The merge also deploys the app. That is now a named harm with a check (AC 12).
2. The refusals of the comparison give an exit to every author (F7), and planned test rows that could not fail were corrected.
3. The recovery texts for keyward and for the Inngest replace end in a stop, not in accepting an unknown state or skipping a go.
4. The drift reading is tied to the merge queue (F8), and a read of the bucket list rules out a name clash (AC 10).

## Research Insights

### Premise Validation

- Open on 2026-12-30: #14331, #12158, #9927, #10390, #14370. PR A is merged (9c6d8d517c), with a 0/0/0 apply.
- The bucket name occurs nowhere outside `knowledge-base/project`. The address `terraform_state_pr_readable_soleur` is new.
- The collision check found only our own PR #14986. Another worktree runs `test-all.sh` on this machine.
- The PR B list still applies in full: every anchor in the item table was read in its file on 2026-12-30.
- "`mint-inngest-bootstrap-tag.yml` gives a noop if it starts": it does **not** start. See [What the merge starts](#what-the-merge-starts).
- "The drift run is clean" is still false. Run 52691472268 is green and lists 9 pending changes (below).

### Measurements (2026-12-30, unchanged tree)

| What | Result |
|---|---|
| `r2-soleur-account.test.sh` | 44 passed, 97 s |
| `pr-stateless-plan.test.sh --projection-only` / full, Terraform 1.10.5 | pass, 11 s / 75 s |
| `test-relay-inngest-write-token-12158.sh` | 54 passed, 56 s |
| `infra-validation-detect.test.sh` | pass, 28 s |
| `lint-encryption-posture.py --repo-sweep` | 31 stores, 0 unledgered, 9 s |
| `relay-inngest-flip-read-token.test.sh` with `TMPDIR=/tmp/0123456789abcdef` | 125 passed, **1 failed: lk.2**, 89 s. This is PAT-12 |
| Terraform 1.10.5, import block after a byte order mark | accepted: "1 to import". `strip_imports` does not see it |
| Terraform 1.10.5, import block in a module | refused by Terraform. 1.17.3 accepts it: "1 to import" |
| Terraform 1.17.3, `data "terraform_remote_state"` after a comment on its line, after a file without a final newline, or in a module's `.tf.json` | read by Terraform ("Unable to find remote state") |
| `ship/SKILL.md` | 273,837 bytes; ceiling 273,955. **118 bytes free**, and the ceiling only goes down |
| Real tree: byte order marks, links, `.tf.json` files, or local modules outside `modules/` in a planned root | none, so no new refusal fires on it |
| Real uses of `terraform_remote_state` in the planned roots | `main.tf` (the `sentry` block), `bastion-identity.tf` (one comment line, one reference) |

Drift run 52691472268 (2026-12-30 06:03 to 06:08 UTC, head 13c35752cc) started after the last push apply finished (52673602838, 03:51 UTC). Its
job log says `Drift detected in web-platform`. The log shows a cut-off list (4 of 9). The full list is in the newest comment on #10835, "7 to add, 2 to
change, 5 to destroy": `cloudflare_load_balancer_pool.web_1[0]`, `hcloud_firewall_attachment.bastion`, `hcloud_server.bastion`,
`hcloud_server_network.bastion`, `hcloud_server.inngest`, `hcloud_server_network.inngest`, `hcloud_volume_attachment.inngest_redis_luks`,
`terraform_data.host_kernel_marker_install`, `terraform_data.host_kernel_marker_install_web2`. None of the nine is among the 326 `-target=` addresses
of the `apply` job (parsed from the workflow), and the last push apply left them alone. The other drift jobs report no drift.

### Property List

1. An empty bucket with the ruled name exists on the Soleur account, no plan can destroy it, and every census lists it.
2. The comparison refuses every remote state other than `sentry`, wherever Terraform would read it, and every import that it cannot strip.
3. The census of files that a root reads from outside its folder reports what it cannot follow, and the PR comment lists a changed `.tf.json` file whatever its name.
4. A refusal names the file and the way out. When the base is refused, it says when merging clears that.
5. No `TF_CLI_ARGS_init` from Doppler or the caller can change the `init` of either relay.
6. The flip-read suite passes from any sandbox path, with the same strictness.
7. The texts that a person follows in a recovery are true.
8. The merge adds the bucket and changes no other infrastructure. The app is deployed as at every such merge.

### Cut List

- An HCL parser for the comparison script: dropped. A closed list of allowed forms per file gives property 2 without one.
- An edit of either relay for AN-14: dropped by ruling X2. One runbook line covers it.
- Merging the shared code of the two relays: dropped until O4 (ruling X2, SIM-2).
- An entry in ADR-241: dropped (ruling F6). No credential, tier or reader changes.
- A test row that pins `TERRAFORM_VERSION`: dropped (ruling F2). It would go red on every raise and close nothing.
- An exact-count gate in the apply job (advisor consult): not taken, new scope. The parity test, the PR's own plan and the reading of the log (AC 2, 5, 13) cover this merge.
- A new expectation in the keyward CLI test for AN-13: dropped. The ruled item is wording, and the edit would add the keyward root to the CI matrix.
- A new bucket census: dropped. The two suites and the encryption ledger already enumerate these buckets.

### Learnings applied

All under `knowledge-base/project/learnings/`.

- `2026-12-28-the-guard-banned-names-and-the-green-drift-run-was-not-clean.md`: for a guard with an "only" in its property, list what is allowed. A
  check that passes on empty output needs a line that proves it ran. Read a drift run from its log.
- `2026-09-27-an-import-block-breaks-terraform-test-and-a-count-ack-reaches-every-destroy.md`: what the destroy marker releases.
- `test-failures/2026-09-25-an-env-scoped-skipif-lets-ci-go-green-with-the-check-dark.md`: a missing tool in CI is a failure, not a skip.

### Constraints found in the code

- **`apps/web-platform/infra/variables.tf` must not change**: it wakes `registry-host-replace-dispatch.yml`. Two of its texts say "three" buckets (at
  "refreshes these three buckets and fails" and "the three target R2 buckets"). They go on the stale-text list of #14331 (ruling F5).
- No `apps/web-platform/infra/inngest*` file changes, so `mint-inngest-bootstrap-tag.yml` stays asleep.
- `apps/web-platform/infra/server.tf` must not change either: it wakes `apply-deploy-pipeline-fix.yml` (ruling V6).
- Ruling V6 left `apply-web-platform-infra.yml` unedited in PR A, for comment edits. The `-target=` line of this PR is in scope and needed.
- The script must keep exactly one DSN-shaped URL, on the placeholder host (rulings Y8, Y10; checked by `pr-plan-inert-tfvars.test.sh`).
- `MIN_CASES` of both relay suites is exact, and the comparison suite has a floor too (`MIN_CASES=$((66 + 152 * FULL_RAN))`) and an explicit list of cases to start. A new row raises the floor and adds
  its case in the same edit.
- `main` uses a merge queue and merges by squash. "Right before the merge" means right before enqueueing, and `main` gets one commit.
- The scan of Part 2 stays at the top level plus `modules/`. `sentry/connector-identity.tf` names the word in a description, so a scan of nested roots
  would refuse the web-platform root.
- Community and functional-overlap searches were not run: the scope is a fixed, ruled list of edits to existing files.

## Research Reconciliation: brief vs. codebase

| Brief | Reality | Plan |
|---|---|---|
| "every census that enumerates such resources" | Three enumerate the Soleur-account buckets: `r2-soleur-account.test.sh`, `terraform-target-parity.test.ts`, `encryption-posture-ledger.json`. The other files that name `terraform_state_privileged_soleur` describe that bucket's role or a finished move | The three get the bucket. The others stay |
| One bullet in `ship` | `ship/SKILL.md` has 118 free bytes and its ceiling may not rise | F1: `ship/references/unattended-waits.md`, which Phase 7 requires "Before ANY arm" |
| Two refusals say "this PR may be the repair and merging it clears it" | The base is checked first and the script then stops, so the head was not looked at. If the head has the same shape, merging clears nothing | F4: one helper for all four refusals, with a condition in the sentence |
| "Whoever raises `TERRAFORM_VERSION` extends the import strip to modules" | It is an instruction to a later author, and the gap would open in silence | F2: refuse such a block now; the comment says that the refusal may become a strip |
| `mint-inngest-bootstrap-tag.yml` "gives a noop if it starts" | No changed path matches | Checked again on the final file list (AC 3) |

## Proposed Solution

### Part 1: the bucket

In `apps/web-platform/infra/r2-soleur-account.tf`, after `terraform_state_privileged_soleur`:

```hcl
resource "cloudflare_r2_bucket" "terraform_state_pr_readable_soleur" {
  provider   = cloudflare.r2_soleur
  account_id = var.cf_account_id
  name       = "soleur-terraform-state-pr-readable"
  # WEUR is a PLACEMENT HINT, not a jurisdiction (see the header, #7624).
  location = "WEUR"

  lifecycle {
    prevent_destroy = true
  }
}
```

The header of that file says "three" in four places. Each becomes "four", with one sentence: from the merge of PR #14986 this bucket exists, is empty, and has
no consumer and no key pair of its own (the account-wide `CF_API_TOKEN_R2_SOLEUR` reaches it); a later step of #14331 moves the Sentry and rundevoo states there. "SAME NAMES AS THE LEGACY BUCKETS" does not hold for the new one, so
that paragraph names it as the exception. The token-expiry sentence says that it covers all four. The comment in `main.tf` at the alias `r2_soleur` ("the three empty
*_soleur target buckets") is corrected too.

### Part 2: the comparison script

`prepare_side` in `scripts/pr-stateless-plan.sh` gets a closed list, applied to each file on its own (ruling F3). It is a scan: "drop" and "remove" below act on the text that is searched, never on the
file. The only write to a file stays the import strip of today. A walk or a read that fails still refuses with `extract_failed`. The error output of the walk and of the readers goes to
`/dev/null`, because it can carry a raw file name into the log; only the helper below reports, through `printable`. One refusal case gets a file name with a newline and `::error::` in it, and expects no forged line. The files are every `.tf` and
`.tf.json` at the root's top level and at any depth under `modules/`. In this order, before the import strip:

1. The file starts with a byte order mark: refuse `byte_order_mark`.
2. A `.tf.json` file has an import or a remote state: refuse `unread_tf_json` (today only at the top level).
3. In a `.tf` file:
   - Drop a whole-line `#` or `//` comment, unless the line holds `*/`. (Terraform reads the state in `# */ data "terraform_remote_state" "other" {` when a block
     comment was open.)
   - Remove the exact declaration `data "terraform_remote_state" "sentry" {` at the start of a line. Top level only, because the inert override acts on the root only.
   - Remove the reference `data.terraform_remote_state.sentry` when the next character is not an identifier character (`-` counts as one) or the line ends.
   - If the word `terraform_remote_state` is still there, refuse `undeclared_state_read`.

After the strip, an import block left in any of these files, `modules/` included, is refused with `import_not_stripped` (ruling F2). The override for `sentry` is written only
when the top-level declaration was found.

Each file is read alone, so a missing final newline cannot join two files any more. The two present "Not seen" comments go. One shape stays unseen and is named once: a label
spelled with string escapes.

All four refusals go through one helper, `refuse_file <side> <file> <verdict> <what> <way out>`. It prints the path relative to the root, through `printable`, and one way out per verdict:

| Verdict | Way out |
|---|---|
| `import_not_stripped` | write the block in a `.tf` file at the root's top level, with `import {` and `}` on lines of their own at the same indentation, a `to` line, every other line of it `name = value`, a quoted key or element, a closing bracket, a comment or empty, and none of `/*`, `*/` and `<<`; or remove the block if its import has already been applied; or, if it is text in a heredoc, move the text to a file |
| `unread_tf_json` | move the import, or the `sentry` state, into a `.tf` file at the root's top level. For any other state: a `.pr-plan-skip` with its reason |
| `undeclared_state_read` | for `sentry`: write the declaration exactly as above, at the start of a line, at the top level. For another state at the top level: an inert default in the script, or else a `.pr-plan-skip` with its reason (it drops the comparison for the whole root). In a module: a `.pr-plan-skip`. A mention in a comment goes on a line of its own that starts with `#` or `//` and holds no `*/`; in a string, reword it |
| `byte_order_mark` | save the file without the mark |

On the base side it adds (rulings F4, F7): "The head was not checked. This check is not required, so it does not block the merge. If this pull request removes this from the file, merging it clears the refusal. If it
does not, repair it here or in another pull request. When the repair is on main, update this branch; a re-run compares the old commits." A comment beside that text says: if the `plan` job becomes a
required check, "does not block the merge" is false and ruling Z1 reverses. Exit codes do not change.

### Part 3: the relays

`-u TF_CLI_ARGS_init` follows `-u TF_CLI_ARGS_output` in `TF_INIT_FIX` and in `tf_output_value` of both relays. No relay stage is run for this PR, not even a plan.

### Part 4: wording and skills

See the item table and the list after it.

## The PR B list, item by item

Paths: `SCRIPT` = `scripts/pr-stateless-plan.sh`, `SUITE` = `apps/web-platform/infra/pr-stateless-plan.test.sh`, `FLIP` and `WRITE` =
`apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh` and `relay-inngest-write-token.sh`, `RUNBOOK` =
`knowledge-base/engineering/operations/runbooks/inngest-server.md`.

Push paths (path-filtered workflows only; the unfiltered ones always run): A = `apply-web-platform-infra.yml`, I = `infra-validation.yml`,
V = `validate-vector-config.yml`, W = `web-platform-release.yml`, P = `version-bump-and-release.yml` and `codex-marketplace.yml`, D = `deploy-docs.yml`. No item starts
`mint-inngest-bootstrap-tag.yml`.

| Item | File and content anchor | Row that is red without the change | Push paths |
|---|---|---|---|
| Bucket | `apps/web-platform/infra/r2-soleur-account.tf`, after the block `"terraform_state_privileged_soleur"`; header texts "three TARGET R2", "Still exactly three buckets here", "refuses anything but the three buckets", "Keep the three -target= lines". `apps/web-platform/infra/main.tf`, "the three empty *_soleur target buckets" | `r2-soleur-account.test.sh`: "G1 each ruled bucket is on var.cf_account_id ..." and "G2 exactly four ..." | A I W |
| Bucket census | `apps/web-platform/infra/r2-soleur-account.test.sh`: `BUCKETS=(`; both `= "3"` in `p_exact_set`; texts "exactly three"; rows "a 4th ... bucket" become "a 5th"; "count (3)" | the same two rows, when only the `.tf` changes | A I V W |
| Bucket allow-list | `.github/workflows/apply-web-platform-infra.yml`, job `apply`, after the line `-target=cloudflare_r2_bucket.terraform_state_privileged_soleur \` | `terraform-target-parity.test.ts`: the general "-target line" test, and "#13199 P2: ... Soleur-account R2 buckets are created by the DEFAULT push apply" | A |
| Bucket parity row | `plugins/soleur/test/terraform-target-parity.test.ts`, the test "#13199 P2: the three Soleur-account R2 buckets ...": array `soleurBuckets`, title, and the target check reads the `apply` job only (`extractAllTargets(extractJobBlock(wfText, "apply"))`, as the test "#13623-A" below it does) | the same test, when the `.tf` or the target line is missing, or the line sits in another job | P |
| Bucket ledger | `scripts/encryption-posture-ledger.json`, after `"store": "cloudflare_r2_bucket.terraform_state_privileged_soleur"` | `lint-encryption-posture.py --repo-sweep` ("unledgered"), a step of `ci.yml` | none |
| CQ4-1 | `SCRIPT`, `prepare_side`: comment "The remote-state check reads lines. Not seen:", the `names="$(` pipeline, the `find ... '*.tf.json'` test | `SUITE`, new cases `state-after-comment`, `state-after-comment-end`, `state-after-no-newline`, `module-json-state`, `module-sentry`. Same edit: the case list, `MIN_CASES`, and a new anchor for the mutant `G2.3-second-state`, whose text `&& "$names" != sentry ]]` goes | A I V W (suite) |
| CQ4-2, S8 | `SUITE`, `outside_reads()` and the comment "Not seen: an absolute path" above it | "G2.17: a read or a file that the census cannot follow is reported", with four new expected lines | A I V W |
| S9 | `SCRIPT`, comment "Not seen: a block after a byte order mark" at `strip_imports`; new verdict in `prepare_side` | `SUITE`, new case `byte-order-mark` (green today, and the import is not listed) | A I V W (suite) |
| R4-TDR-3 | `SCRIPT`, the line `grep -qE '(^\|\*/)[[:space:]]*import` in `prepare_side`, and the comment "It reads the root's top level only" at `strip_imports` | `SUITE`, new case `module-import` (today Terraform 1.10.5 stops it with another verdict) | A I V W (suite) |
| R4-TDR-1 | `SUITE`, case `code-only`, beside the loop `for c in named.test.b.tf modules/test/main.tf`: write `named.test.tf.json` on its own line with the content `{}` (the loop writes HCL). The expected lists of "code only: the .tf file is listed" and of the mutant `G2.14-code-unlisted` get the file | the script lists the file already, so the red row is a new mutant `G2.14-json-unlisted`, anchored on `auto\\.tfvars)(\\.json)?$` in `list_changed_files` | A I V W |
| Z2 | `FLIP` and `WRITE`: `readonly TF_INIT_FIX=` and `tf_output_value()`, after `-u TF_CLI_ARGS_output` | "zero unmodelled stub calls" (lk.3 in the flip-read suite, lk.2 in `test-relay-inngest-write-token-12158.sh`) and every row that needs an output read, once the pinned `want` list, `clean_state_env` and an injected `TF_CLI_ARGS_init=-upgrade` are in the stubs | A I W |
| PAT-12 | `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.test.sh`, `scan_hex()`: it takes the sandbox path as an argument and removes it as a quoted literal, not as a pattern | lk.2 under a hex `TMPDIR`; new control row lk.0b with a folder and a path of its own: output that holds only that path, with 16 hex characters in it, is not flagged; the same path beside a stray hex run is | A I W |
| V-2 | `plugins/soleur/test/infra-validation-detect.test.sh`, comment above `echo "TS18: ..."`: "step is pinned by a digest" | none, a comment. AC 6 | P |
| CQ4-3 | `SCRIPT`, header: "Exit 0: compared", "The caller supplies the five TF_VAR_* names" | none, a comment. AC 6 | none |
| UI-7 | `RUNBOOK`, "If `relay-env-secret` prints `Nothing to change for this stage`" | none, prose. AC 6 | none |
| AN-13 | `apps/keyward/README.md`, "every refusal and post-apply message that can lead here names it: compare the live ETag the refusal prints" (one line; the test block "R1: the record is only the ETag printed" pins two of its sentences word for word) | none, prose. AC 6 | none |
| AN-14, PAT-11 | `RUNBOOK`, flip section, "If `verify` refuses before it prints `tierb_copy=`" | none, prose. AC 6 | none |
| AN-15, Z1 | `SCRIPT`, the refusals `import_not_stripped` (two) and `unread_tf_json` | `SUITE`, new rows on the log text: file name and way out; the base sentence in new case `base-json-import`, and its absence in `json-import` | A I V W (suite) |
| Y6 | `RUNBOOK`, "The dispatch:" above `-f apply_target=inngest-host-replace -f confirm=REPLACE-INNGEST-HOST -f expected_inngest_server_id=` | none, prose. AC 6 | none |
| R3-ARCH-1 | `RUNBOOK`, "The source key is what every **untargeted** plan reads (the drift detector, infra-validation," | none, prose. AC 6 | none |
| Skill edit 1 | `plugins/soleur/skills/plan/references/plan-sharp-edges.md`, new bullet right after the one that starts "Run every literal command the plan itself prescribes" (the file forbids a new last line: it conflicts in the merge queue) | none, prose. AC 6 | P D W |
| Skill edit 2 | `plugins/soleur/skills/ship/references/unattended-waits.md`, after the paragraph "Only comments with `own` true and `edited` false are records", before "1. **Merge order" | none, prose. AC 6 | P D W |
| List 4, because the file is edited anyway | `.github/workflows/apply-web-platform-infra.yml`, comment "The key is what every UNTARGETED plan reads (drift detector, infra-validation, an operator full apply)" | none, a comment. AC 6 | A |

`SCRIPT` matches no push path filter. It is on the `pull_request` paths of `infra-validation.yml`, so this PR's own `plan` job runs the new version.

### Wording, item by item

- **V-2.** "The digest covers the credentials step's `run` only. A new `continue-on-error` on that step is not seen."
- **CQ4-3.** The header names two more inputs from the caller: `PATH` (it picks `terraform`, `jq` and `git`) and `TF_PLUGIN_CACHE_DIR`. Two more exits: 78 under xtrace, 2
  when a work directory fails its shape check.
- **UI-7.** If a dispatch after `Nothing to change for this stage` refuses with exit 3: stop, do not replace the token. The environment binding is at fault; fix it in a PR. Exit 5 whose
  message sends the reader back to this step: run the stage from a new checkout of `main`, as for exit 4. Today only the paragraph after a reported write has a stop.
- **AN-13.** Some messages print no live ETag, for example `empty pin file`, or a state ETag that could not be read. Then: remove the two pin files and deploy with `--accept-state-etag <the ETag in your off-machine record>`. By
  the code of `stateGuard`, a match is accepted, a mismatch refuses and prints the live ETag, and an absent state refuses with "nothing to accept". (Without the flag, an absent state would start a first deploy.) If
  the empty file is `state.etag.pending`: use the ETag that the failed apply printed, and check that the change is that apply's own. If it does not match, or the state is absent: stop and escalate to the owner. Do not pass the ETag that the refusal prints, and do not deploy without the
  flag. Each attempt uses up its deploy token. No code edit.
- **AN-14, PAT-11.** "If `verify` or `relay-tierb-secret` gives the same refusal again after you did what its text says: stop, keep the token, escalate to the owner. `d1_list_at_limit` has its own exit: step 1 of the
  outage repair order."
- **Y6.** "One replace serves #14331, #14370 and #13778 (ruling Y6). Do not dispatch it before every item of section 4 of `cto-ruling-2026-12-28.md` (with its path) is done. Exception: a lost host, an outage that
  needs a replace, or evidence that a host token was used; then ask the owner at once. `plan_only` rehearsals are not held by this ruling; each still needs the owner's go for its exact command."
- **R3-ARCH-1.** The list becomes "the drift detector, a full untargeted apply", plus "since 2026-12-28 the PR plan reads no source key (#14331)". Same change in the workflow comment. The next sentence of the runbook, "every untargeted plan would see the variable unset", becomes "each of these plans".
  The same stale list in `infra-credential-tiers-8209.md` (the row `::inngest_link_flag`) and in `inngest-tls.tf` goes on the list of #14331, because this PR does not edit those files.
- **Skill edit 1.** Run each acceptance criterion's command once while planning. One that is already false on `main` tests the wrong thing. Example: "the drift run is clean" has not
  been true since October (#10835), and that workflow ends green when it finds drift.
- **Skill edit 2.** Before the merge, search the PR title, the PR body and every branch commit message for the destroy marker, because the squash message is built from them. Read a
  drift run from its log and the standing issue, not from its conclusion. The file may quote the marker inside a line, never alone on one. This PR's texts and commits describe it only.

## What the merge starts

From every workflow's `on.push.paths` against the file list below (computed 2026-12-30), plus the workflows that follow those by `workflow_run`.

| Workflow | Why it starts | Expected |
|---|---|---|
| `apply-web-platform-infra.yml` | `apps/web-platform/infra/**` and its own file | first stage 1 added, 0 changed, 0 destroyed; SSH stage 0/0/0 |
| `infra-validation.yml`, `validate-vector-config.yml` | infra files, `infra/*.test.sh` | green, checks only |
| `web-platform-release.yml` | `apps/web-platform/**`, `plugins/soleur/**` | **a production deploy of the app**, as at the merge of PR A (run 52651808259: `deploy` and `live-verify` green). The app container restarts, so a live session can be cut |
| `version-bump-and-release.yml`, `codex-marketplace.yml`, `deploy-docs.yml` | `plugins/soleur/**` | the usual plugin release and docs build |
| By `workflow_run`: `web-platform-release.yml` and `post-merge-monitor.yml` (after `ci.yml`), `image-cve-verdict.yml` (after the release), `apply-delivery-gap-follower.yml` (after the infra apply), `npm-publish.yml` and `deploy-docs.yml` (after the version bump) | a finished run on `main` | as at every merge. The follower may dispatch `apply-deploy-pipeline-fix.yml` only for an evicted run of that workflow |
| `ci.yml`, `codeql-main-alert-gate.yml`, `jump-drain-keeper.yml`, `merge-bypass-audit.yml`, `secret-scan.yml`, `skill-security-scan-corpus.yml`, `skill-security-scan-postmerge.yml`, `tenant-integration.yml`, `vendor-pin-verify.yml` | no path filter | green |

**Not started by this merge:** `mint-inngest-bootstrap-tag.yml` (its paths are `apps/web-platform/infra/inngest*`, `vector.*`, `cat-inngest-*` and the image build files; the relays
are under `infra/scripts/`), `registry-host-replace-dispatch.yml`, `apply-deploy-pipeline-fix.yml`, `apply-sentry-infra.yml`, `apply-github-infra.yml`,
`apply-rundevoo-infra.yml`, `apply-git-data-root-key.yml`.

## Implementation Phases

Export `PU_TIERB=0` for every run. Tests come first in each group. Run the full comparison suite with Terraform 1.10.5, as CI does; the machine's default is 1.17.3.

### Phase 0: preconditions

1. Merge `origin/main`. PR #14943 (not a draft) edits four of our files: the workflow, `terraform-target-parity.test.ts`, `model.c4` and `plan-sharp-edges.md`. PR #14957 edits
   the infra duration table. Whoever merges second resolves; both sides of each list are kept, and generated files are generated again.
2. Read every anchor of the item table again after that merge.

### Phase 1: five groups at the same time

The groups touch different files, so they can be worked on at the same time in this one worktree. Only the lead commits.

| Group | Items | Files |
|---|---|---|
| A bucket | all bucket rows, the list 4 comment | `r2-soleur-account.tf`, `main.tf`, `r2-soleur-account.test.sh`, `apply-web-platform-infra.yml`, `terraform-target-parity.test.ts`, `encryption-posture-ledger.json` |
| B comparison | CQ4-1, CQ4-2, S8, S9, R4-TDR-3, R4-TDR-1, CQ4-3, AN-15, Z1 | `SCRIPT`, `SUITE`. **One worker**, because every item is in the same two files |
| C relays | Z2, PAT-12 | `FLIP`, `WRITE` and their two suites |
| D wording | V-2, UI-7, AN-13, AN-14, PAT-11, Y6, R3-ARCH-1 | `infra-validation-detect.test.sh`, `RUNBOOK`, `apps/keyward/README.md` |
| E skills | the two bullets | `plan-sharp-edges.md`, `unattended-waits.md` |

Order inside a group: change the test, see the named row red, then change the code.

### Phase 2: records (after group A)

`ADR-320`, `model.c4`, then `bash scripts/regenerate-c4-model.sh` for `model.likec4.json`.

### Commit order

1. A: `security(infra): add the empty bucket soleur-terraform-state-pr-readable`. Test, resource, target line and ledger row in one commit, because each census is red without the others.
2. B: `fix(infra): the PR comparison refuses every unknown remote state and names the file`.
3. C: `fix(infra): both relays unset TF_CLI_ARGS_init; lk.2 ignores the sandbox path`.
4. D: `docs(infra): correct the recovery texts of the PR B list`.
5. E: `docs(skills): run each acceptance command while planning; search for the destroy marker before the merge`.
6. Records: `docs(adr): ADR-320 progress for the PR-readable bucket`.
7. Generated tables, only if a registry check asks for them, written by their generator.

`main` gets one squash commit; the order serves review and bisecting on the branch. Commits 2 to 5 do not depend on each other. Every commit message ends with the `Co-Authored-By` line. None quotes the destroy marker.

### Phase 3: verification

Run in independent parts at the same time, at most four, and check the load first (other sessions run on this machine). No check is skipped or shortened.

- Part 1: `r2-soleur-account.test.sh`; `lint-encryption-posture.py --repo-sweep` and `lint-encryption-posture.test.sh`.
- Part 2: `pr-stateless-plan.test.sh --projection-only`, then the full mode; `pr-plan-inert-tfvars.test.sh`; `test-bastion-host-replace-gate.sh`; the script on `infra/github` of current `main` (AC 4).
- Part 3: both relay suites, the flip-read suite under a `TMPDIR` with 16 hex characters (CI covers the plain path).
- Part 4: `bun test` for `terraform-target-parity`, `components` and `workflow-file-size`; `infra-validation-detect.test.sh`; `c4-count-parity.test.sh`; the keyward `admin-cli.test.js`;
  `.claude/hooks/grep-q-pipe-guard.test.sh`; `guard-vacuity-floor.test.sh`; `r2-p4-fence.test.sh`; `r2-state-move.test.sh`; `lint-skill-body-budget.py --base origin/main`.

Then the affected gate of `soleur:work`, a push, and the `plan` job of this PR.

## Files to Edit

- `apps/web-platform/infra/r2-soleur-account.tf`
- `apps/web-platform/infra/main.tf` (one comment)
- `apps/web-platform/infra/r2-soleur-account.test.sh`
- `.github/workflows/apply-web-platform-infra.yml`
- `plugins/soleur/test/terraform-target-parity.test.ts`
- `scripts/encryption-posture-ledger.json`
- `scripts/pr-stateless-plan.sh`
- `apps/web-platform/infra/pr-stateless-plan.test.sh`
- `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh`
- `apps/web-platform/infra/scripts/relay-inngest-write-token.sh`
- `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.test.sh`
- `tests/scripts/test-relay-inngest-write-token-12158.sh`
- `plugins/soleur/test/infra-validation-detect.test.sh`
- `knowledge-base/engineering/operations/runbooks/inngest-server.md`
- `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md` (one step of the outage repair order, added in fix round 1: hold issue #15009 of this PR would stop it)
- `knowledge-base/engineering/operations/runbooks/inngest-luks-cutover-6894.md`, `vector-redeliver.md` and `zot-registry-revert.md` beside it (fix round 2: they still stopped the rehearsal, or a replace that the owner has cleared, on any open hold issue)
- `scripts/lib/pr-stateless-plan.jq` (one sentence of the footer, fix round 2)
- `apps/keyward/README.md`
- `plugins/soleur/skills/plan/references/plan-sharp-edges.md`
- `plugins/soleur/skills/ship/references/unattended-waits.md`
- `knowledge-base/engineering/architecture/decisions/ADR-320-terraform-minted-secrets-must-not-land-in-tier-a-readable-state.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json` (generated)
- Only if their own check asks, and then by the generator or the measured value: `apps/web-platform/infra/suite-durations.tsv`, `scripts/suite-durations.tsv`, `.claude/hooks/grep-q-pipe-guard.test.sh`

## Files to Create

None.

## Open Code-Review Overlap

Two open issues name files of this plan. Both are acknowledged, not folded in.

- #13854 (pin every graded apply line and workflow-level keys for host-creating jobs) names `apply-web-platform-infra.yml`. We add one target line and correct one comment there.
- #7098 (audit `run:` bodies without `-e`) names the same workflow. No `run:` logic changes.

**Changed by the review (rulings F9 to F14 in `decision-challenges.md`).** The Y6 text moved to the start of "Before any replace, rehearse" and covers the token rotation; a lost host is no longer an exception. Skill edit 1 became a part of the
bullet above it: a criterion for the change must fail on `main`, one for something the PR must not disturb must hold there. Skill edit 2 counts only a marker on a line of its own and says what to do when it is wanted, or already pushed.

## User-Brand Impact

- **If this lands broken, the user experiences:** a production apply that changes more than the bucket could restart a host and cut off users' sessions. A relay that cannot read
  its token would delay the recovery of scheduled jobs and reminders. Even when all goes well, the merge deploys the app, and the container restart can cut a live session. That is the same as at every merge
  that touches `apps/web-platform/**`; the deploy result is read after the merge (AC 12).
- **If this leaks, the user's data is exposed via:** a Terraform state that a pull request can read. The new bucket is empty and has no key pair of its own, so this PR exposes nothing.
  One credential reaches it from the first moment, `CF_API_TOKEN_R2_SOLEUR`, as it does its three siblings; no pull-request job holds it.
  The old pair can still read the shared state until step O3; that is unchanged.
- **If the comparison misses a shape,** a reviewer reads a plan comment that leaves out a change, and merges an infrastructure change that can restart a user's host. The shapes known to pass are listed in Guards 1 and 2; the apply workflow's own plan and gates still run after the merge.
- **If the hold on the Inngest replace is read too widely,** the repair of a dark scheduler waits, and users' scheduled jobs and reminders stay off. The runbooks therefore say that a hold issue stops the replace and not the rehearsal, and that an outage goes to the owner at once. This holds for `inngest-server.md` and for the runbooks that send a reader to it.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** the PR starts a production apply and edits two scripts that handle a key pair with write access to state, so `aggregate pattern` would be too
  weak, although nothing here moves a secret.

CPO sign-off: see [Domain Review](#domain-review).

## Infrastructure (IaC)

### Terraform changes

One resource in an existing root (`apps/web-platform/infra`), on the existing provider alias `cloudflare.r2_soleur` (provider 4.52.7) and the existing token variable
`cf_api_token_r2_soleur`. No new variable, no secret, no output.

### Apply path

The push apply of `apply-web-platform-infra.yml` creates the bucket when the PR merges. No dispatch, no downtime. The token expires on 2027-03-02 and already refreshes the three siblings.

### Host fan-out

None. No host resource or provisioner changes.

### Distinctness / drift safeguards

`prevent_destroy = true`. `account_id`, `name` and `location` force a replacement, so the address and the name are permanent. Undoing it is a `removed` block with
`destroy = false`, never a revert (header of the file). No secret value enters state.

### Vendor-tier reality check

An empty R2 bucket costs nothing, and three siblings exist on the same account. No tier gate.

## Downtime & Cutover

No resource of this PR takes a serving surface offline: a new empty bucket has no user, and no host, network or database changes. The one interruption is the ordinary app deploy of
`web-platform-release.yml`, which every merge under `apps/web-platform/**` starts and which this PR does not change. A way around it, a merge without that deploy, would need an edit of the release
workflow, which is outside this PR. Check after the merge: `deploy` and `live-verify` are green (AC 12).

## Observability

```yaml
liveness_signal:
  what: "the scheduled Terraform drift run plans the root and compares the bucket with the real one"
  cadence: "twice a day, about 06:00 and 18:00 UTC"
  alert_target: "the standing drift issue #10835, and an email to ops when an apply on main fails"
  configured_in: ".github/workflows/scheduled-terraform-drift.yml; .github/workflows/apply-web-platform-infra.yml"

error_reporting:
  destination: "GitHub Actions: an ::error:: line with a fixed verdict word and a red job. No Sentry, because nothing here runs in the product"
  fail_loud: "a red apply run on main; a red plan job on a pull request, with the file name in the refusal"

failure_modes:
  - mode: "the merge apply adds, changes or destroys something other than the bucket"
    detection: "the summary lines of the apply run's log, read after the merge (AC 13)"
    alert_route: "reported on #14331"
  - mode: "the bucket is not created because its target line is missing"
    detection: "terraform-target-parity.test.ts in the required test check"
    alert_route: "red check on the pull request"
  - mode: "the comparison refuses the base of a later pull request"
    detection: "the plan job is red; the refusal names the file, the way out and when merging clears it"
    alert_route: "the author of that pull request"
  - mode: "a relay cannot read its token"
    detection: "verdict=tierb_unreadable or verdict=output_unreadable, before any write"
    alert_route: "the person or agent that runs the stage"

logs:
  where: "GitHub Actions run logs"
  retention: "90 days"

discoverability_test:
  command: "grep -o cloudflare_r2_bucket.terraform_state_pr_readable_soleur .github/workflows/apply-web-platform-infra.yml"
  expected_output: "cloudflare_r2_bucket.terraform_state_pr_readable_soleur"
```

## Architecture Decision (ADR/C4)

### ADR

No new ADR, no status change (ruling F6). ADR-320's progress entry of 2026-12-28 says that the bucket is planned. It gets one short dated entry: from the merge of PR #14986 the bucket exists and is
empty, on the Soleur account, created by the push apply; no key pair of its own and no consumer (the account-wide R2 token reaches it); decisions 1 to 4 and the status are unchanged. ADR-320 becomes `adopting` in PR C, as section 7 of the design ruling says.

### C4 views

`model.c4`, `views.c4` and `spec.c4` were searched for state buckets. `views.c4` and `spec.c4` name none. Checked: the Cloudflare node (the state buckets), the edge from GitHub to
Cloudflare (which credential reads which bucket), the Contributor and Founder actors, Doppler. No actor, system, store element or edge is added, because the bucket has no reader. One description
changes: in the Cloudflare node, "R2: both Terraform state buckets are on the Soleur account" becomes "both Terraform state buckets in use", with a clause on the third one: empty, no consumer, no key pair of its own, from the merge of
PR #14986. Then regenerate `model.likec4.json` and run `plugins/soleur/test/c4-count-parity.test.sh`. The edge that says "there are TWO state buckets" is about buckets that a credential reads. It stays true until O2.

### Sequencing

Each text is dated "from the merge of PR #14986", because the bucket exists only after the apply. Later steps are named as planned.

## Encryption Posture

```yaml
at_rest:
  - store: cloudflare_r2_bucket.terraform_state_pr_readable_soleur
    mechanism: provider-managed:Cloudflare-R2-SOC2-Type-II
    symmetric_key_bits: 256
    pqc_status: symmetric-256-grover-safe
    evidence: "Cloudflare R2 encrypts objects at rest with AES-256-GCM (developers.cloudflare.com/r2/reference/data-security/); SOC 2 Type II, https://www.cloudflare.com/trust-hub/compliance-resources/soc-2/. retrieved_on is the day on which the author of the ledger row reads both pages"
    defends_against: "physical-media compromise of stored objects in Cloudflare's infrastructure"
    does_not_defend: "a leaked CF_API_TOKEN_R2_SOLEUR, the credential that reaches this bucket: read, write and delete on every bucket of the account (the ledger row reuses the sibling row's text, which lists the indirect holders). The bucket is empty. After the move a branch can read its content on purpose, so no secret that grants write, root or production access may enter it (ADR-320 decision 1, F12); whether the client DSN of the bastion is in that class is open, and is ruled on before O2. WEUR is a placement hint, not a jurisdiction"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable:provider-managed at-rest; the SOC 2 Type II report is under NDA"
in_transit: []
```

No new connection: Terraform already talks to the Cloudflare API with this token.

## Guard Contract

### Guard 1 — the comparison reads no unknown state and no unstripped import

**Property.** A side is planned only if the one remote state that its code can read is `data "terraform_remote_state" "sentry"` of the root, which the script overrides with an empty one, from a backend that is local and has no settings of its own, and only if no import block is left and the removal of the import blocks took nothing else away. This holds for the code that the walk reads and the spellings that it knows; the accepted ones are listed under the threat model (ruling F9).

**Assembly.** `extract_side` writes every tracked file at the root and at the listed outside paths, whatever `.gitattributes` says. `refuse_links` reads the commit of both sides, before the script asks whether a side has the root at all. Then `prepare_side`, called by `plan_side` for base and head before `init`; after `init`, `plan_side` reads the type and the settings of the backend. `prepare_side` walks every `.tf` and `.tf.json` file at the top level of the root and at any depth under `modules/`, one
file at a time. A link or a submodule at, above or below a path that is read is refused, and so is a file with the name of the override that the script writes. Local modules elsewhere are reported by Guard 2 when their `source` has the usual spelling.

**Threat model.** Accidental drift, not evasion: whoever can push a branch can edit the workflow. The job holds no state credential, so a miss gives a red plan, not a leak. Accepted (F9; the last item in the fix rounds; all listed on #14331): a label or a JSON key spelled with string escapes, any module
that is not local, a state read in another way than `terraform_remote_state` (`http`, `external`, `file()`), and a whole import block that stands as text in a heredoc or a comment, or inside another block: it is taken out and listed. PR C reads `.terraform/modules/modules.json` after `init` and refuses a `Dir` outside `modules/` (F9). Open for PR C, not ruled on: the file also holds an entry for the root itself (empty `Key`) and entries for test files (`Key` starts with `test.`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | the declaration pattern accepts any name | RED (`second-state`; this is the re-anchored mutant `G2.3-second-state`, verdict `head_unplanned`) |
| 2 | text before the declaration on its line is ignored again | RED (`state-after-comment`) |
| 3 | a comment line is dropped although it holds `*/` | RED (`state-after-comment-end`) |
| 4 | the files are joined before the check | RED (`state-after-no-newline`: the last line of the first file is a `#` comment without a newline, so a joined line would be dropped as a comment) |
| 5 | the walk stops at the top level, so a second member under `modules/` is not read | RED (`module-json-state`; also `state-after-no-newline`, `module-import`) |
| 6 | the `sentry` form is accepted in a module | RED (`module-sentry`) |
| 7 | the byte order mark test is removed | RED (`byte-order-mark`) |
| 8 | the guard's own walk points at a folder that does not exist, so it checks 0 files | RED (`second-state` gives `head_unplanned` in place of `undeclared_state_read`) |
| 9 | the base sentence is printed for the head, or not for the base | RED (`json-import`, `base-json-import`) |
| 11 | a link is not refused | RED, one mutant each (`root-link`, `parent-link`: a root that is a link, or stands below one, counts as deleted, and the run is green; `submodule`) |
| 12 | the `sentry` form is accepted in an override file | RED (`override-state`) |
| 13 | on a line of an import block, one of these is not refused: a `*/`, a `/*`, a `<<`, a line outside the accepted list | RED, one mutant each (`import-in-comment`, `import-open-comment`, `import-heredoc`, `odd-import`: a resource leaves the code and the plan is green) |
| 15 | a local backend with a path is accepted | RED (`override-backend`) |
| 16 | the links are looked up in the root only | RED (`variant-outside-link`, a link at a listed path outside the root, on the base) |
| 17 | a cut write of the strip counts as done | RED (the row "a cut write is reported"; `unwritten`, for the caller) |
| 18 | a file under the override's name is overwritten | RED (`reserved-name`) |
| 19 | a change of the inert values is not listed | RED (`inert-change`) |
| 14 | a mutant is registered and no row reads it | RED (the row "every mutant is graded by a row") |
| 10 | must PASS: the `sentry` block, a reference to it (also at the end of a line), and a comment line that names it, in one root | PASS (`main`) |

### Guard 2 — the census of reads that leave a planned root

**Property.** Every file that a planned root reads from outside its folder is on the script's `OUTSIDE` list, and the forms that the census prints as "cannot follow" are reported; the ones under "Not seen" in the comment of `outside_reads` are accepted. It reads common spellings, not HCL (ruling F9).

**Assembly.** `outside_reads()` in `pr-stateless-plan.test.sh`: the roots under `apps/*/infra` and `infra/*` that have a `.tf` or a `.tf.json` file, without a sentinel that has a text (as in the workflow), except `infra/rundevoo-run`, which the suite leaves out by name (PR C replaces that with a `.pr-plan-skip`). For each, the files of the top level and of
`modules/`, and a walk of the whole folder for links. A `source` resolves from its file. Any other bare `../` string resolves from the root, as Terraform does. A local source that does not end up under the root's
`modules/` is reported. The walk skips `.terraform`, which a local `init` fills with links.

**Threat model.** Accidental drift. Accepted: an absolute path, a read made by a script inside the root, and the spellings that the comment of `outside_reads` lists.
A file outside the root that is not on the list does not exist when Terraform plans, so a miss ends in a red plan, unless `fileexists()` or `try()` hides it; then the plan changes and nothing says so.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | a bare `../` in a module resolves from the module's folder again | RED (fixture line "not listed: infra/b infra/pin") |
| 2 | a root with only `.tf.json` files is skipped again | RED (fixture root `infra/c`) |
| 3 | links are looked up at the top level only | RED (fixture link `infra/b/files/deep`) |
| 4 | a second local module, outside `modules/`, after a compliant first one is not reported | RED (fixture `./other/m`) |
| 5 | the census crashes or finds fewer than two roots | RED (it prints a line, and the real-tree row expects none) |
| 7 | an empty `.pr-plan-skip` takes a root out of the census | RED (fixture root `infra/c`) |
| 6 | must PASS: `source = "../m2"` between two folders of `modules/` | PASS |

### Guard 3 — the buckets of the Soleur account

**Property.** `r2-soleur-account.tf` declares exactly the four ruled buckets in the ruled shape, and the push apply creates each of them.

**Assembly.** `BUCKETS` and `p_exact_set` in `r2-soleur-account.test.sh` for the file; `terraform-target-parity.test.ts` for the target list; the encryption ledger for the store list.

**Threat model.** Accidental drift.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | the new block is removed, or gets another account, provider or name | RED (G1, G2) |
| 2 | a fifth bucket is appended after the four compliant ones | RED (G2 row 5) |
| 3 | the target line of the new bucket is removed, or moved to another job | RED (`terraform-target-parity.test.ts`) |
| 4 | the suite is pointed at a missing file and finds 0 blocks | RED (G2 row 8) |
| 5 | the ledger row is removed | RED (`lint-encryption-posture.py --repo-sweep`) |

### Guard 4 — Terraform in the relays starts from a clean environment

**Property.** When a relay or its printed `init` line starts Terraform, no `TF_CLI_ARGS*` variable that `init`, `output` or `version` reads is set.

**Assembly.** Two lists per relay, `TF_INIT_FIX` and `tf_output_value`, and the version check of the flip-read relay (the other relay has none). The `doppler` stub compares both, element by element, with one pinned list. The `terraform` stub refuses a call when one of the named variables is set.

**Threat model.** Accidental: a value in a Doppler config or in the caller's shell. Accepted, as in PR A: `AWS_CONFIG_FILE`, `AWS_SHARED_CREDENTIALS_FILE`, `AWS_ENDPOINT_URL*`, `TF_CLI_CONFIG_FILE`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `-u TF_CLI_ARGS_init` is removed from `TF_INIT_FIX` in one relay | RED (the printed-init row: pf.7 in the write-token suite, pf.8b in the flip-read suite) |
| 2 | it is removed from `tf_output_value` only, the second member | RED (the "zero unmodelled stub calls" row) |
| 4 | the version check of the flip-read relay keeps `TF_CLI_ARGS` | RED (pf.7b) |
| 3 | the suite's own `want` list loses the name | RED (the `doppler` stub refuses the call) |

## Operator limits that stay in force

These do not gate this merge, and each act is outside this PR. They are listed here and not as gated holds, because a hold on an act that can only follow the merge would block the merge for good
(`operator-holds.md`, section 1).

- "HOLDS, all in force: no relay stage (not even a plan), no host replace, no op=resume, no op=rollback and no workflow dispatch (a drift dispatch included) without the operator's typed go naming the exact command.
  No inngest-host-replace before section 4 of the design ruling is done. No standing delegation is in force."
- `cleanup-merged` is not run in this work. Other sessions own about 85 worktrees.

## Domain Review

**Domains relevant:** Engineering, Product (sign-off only)

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled the design on 2026-12-28 and the forks of this slice on 2026-12-30 (rows F1 to F8 of `decision-challenges.md`). Its risks are in this plan: the target line, the apply at the merge, the new checks on the
base, the scope of the scan, and the marker in commit messages.

### Product

**Status:** signed off with changes by the CPO agent, 2026-12-30. The changes are in this plan.
**Assessment:** The threshold is right: the bucket is harmless, but the merge starts a production apply. Changes: name the app deploy as a harm and check it after the merge (AC 12); take the drift list from the run's own comment on #10835, because the log
shows 4 of 9 addresses (AC 9); stop and report on anything other than 1/0/0 and 0/0/0 (AC 13). Not covered: any of the nine pending changes, the Inngest host replace, moving the two states, keys, any new drift address.

No user interface is touched, so there is no Product/UX gate and no wireframe.

## GDPR / Compliance

The bucket is empty and holds no personal data, so `article-30-register.md` and `compliance-posture.md` do not change. The step that moves the two states (O2) has to look at them again.

## Risks

- **The new checks also run on the base.** A hit on current `main` would turn every later PR on that root red. AC 2 and AC 4 run them over both planned roots first.
- **A merge in between makes the drift reading old.** Any merge that touches the watched paths starts a new push apply. The reading of AC 9 counts only if no push apply started after it. #14943 is such a merge. Drift runs come twice a day and a drift dispatch is held, so a merge in between costs up to 12 hours. That wait is accepted (AC 9).
- **The closed list refuses a harmless mention**, for example in a trailing comment. The refusal names the file and what to write instead. No tracked file has one today.
- **A name clash would show only in the production apply.** One read-only list of the account's buckets before the merge rules it out (AC 10).
- **The R2 token expires on 2027-03-02.** After that every push apply fails on the refresh of these buckets. Tracked in #13505; this PR adds one bucket to it.
- **Stale texts stay in `variables.tf`** until a PR has another reason to edit that file.

## Rollback

Never revert the squash commit once the apply has run: a revert leaves the bucket in state while `prevent_destroy` is gone (header of `r2-soleur-account.tf`). Fix forward in a new PR, also for a script or
a text of this PR. Before the merge there is nothing to roll back.

## Out of scope

- A key pair for the bucket (O1), the state copy (O2), the backend change and the gate of ADR-320 decision 4 (PR C), the revocation (O3), the rotations and the host replace (O4, PR D, PR E).
- List 1 of comment 8205693967 (other readers of the old pair, due before O3), list 3 (PR C), and list 4 except in files that this PR edits anyway.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "create the empty R2 bucket `soleur-terraform-state-pr-readable`" [brief] | Part 1, group A | mapped |
| 2 | "wired into the push apply's allow-list and every census that enumerates such resources" [brief] | item table, five bucket rows | mapped |
| 3 | "refuse every `terraform_remote_state` that is not the known `sentry` one" [doc tasks.md] | CQ4-1, Guard 1 | mapped |
| 4 | "the census resolves a bare `../` in a module from the root, and reports local modules outside `modules/`, roots with only `.tf.json` files, and links below the top level" [doc tasks.md] | CQ4-2, S8, Guard 2 | mapped |
| 5 | "refuse a byte order mark. Whoever raises `TERRAFORM_VERSION` extends the import strip to modules" [doc tasks.md] | S9, R4-TDR-3 | mapped |
| 6 | "a row for a changed `named.test.tf.json`" [doc tasks.md] | R4-TDR-1 | mapped |
| 7 | "`-u TF_CLI_ARGS_init` in `TF_INIT_FIX` and `tf_output_value` of both relays, with a row that fails without it" [doc tasks.md] | Z2, Guard 4 | mapped |
| 8 | "row lk.2 of the flip-read suite removes the sandbox path before its scan. Do not loosen the pattern" [doc tasks.md] | PAT-12 | mapped |
| 9 | "The whole \"PR B list\" section of that tasks.md" [brief], part "Wording" | V-2, CQ4-3, UI-7, AN-13, AN-14 with PAT-11, AN-15 with Z1, Y6, R3-ARCH-1 | mapped |
| 10 | "Skill edits from the learning [...] (one bullet each" [doc tasks.md] | group E | mapped |
| 11 | "PR B needs its own reading of the drift run" [doc tasks.md] | AC 9 | mapped |
| 12 | "read the apply run's log and confirm exactly that" [brief] | AC 13 | mapped |
| 13 | "PR title, body and commits must not contain the destroy-ack marker" [brief] | AC 8 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Bucket, target line, parity row, ledger row | "wired into the push apply's allow-list and every census that enumerates such resources" | asked |
| Comparison script and its suite; both relays and their suites; runbook, keyward README, TS18 header, skill bullets | "The whole \"PR B list\" section of that tasks.md" | asked |
| Comment about untargeted plans in `apply-web-platform-infra.yml` | "except in files this PR edits anyway" | asked |
| Comment in `main.tf`, ADR-320 entry, `model.c4` text, generated JSON | — | inferred — justification: they say "three", "planned" or "both" about these buckets, and each is false once the apply has run (rulings F5, F6) |

### Split Assessment

- Subsystems touched: 7 — `apps/web-platform/infra`, `.github/workflows`, `scripts`, `tests/scripts`, `plugins/soleur`, `apps/keyward` (docs), `knowledge-base`
- Planned files: 20 | Estimated changed lines: about 450
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. The first threshold is met, but the design ruling fixes this slice as one PR, and each push apply needs its own drift reading, so a split would double the production step.

## Test Scenarios

- Given a head with `/* why */ data "terraform_remote_state" "other" {`, when the script runs, then it stops with `undeclared_state_read` and names the file (integration).
- Given a top-level `main.tf` that ends in a `#` comment without a newline and a module whose first line is a foreign remote state, when the script runs, then it stops with `undeclared_state_read` (integration). The top level is read first today, so this
  order is red without the change on every file system.
- Given a base with a `.tf.json` import that the head removes, when the script runs, then the refusal says that the head was not checked and when merging clears it (integration).
- Given a Doppler config with `TF_CLI_ARGS_init`, when a person pastes the printed `init` line, then Terraform starts without it (integration, stubs).
- Given a sandbox path with 16 hex characters, when the flip-read suite runs, then all rows pass (integration).
- Given the merged PR, when the push apply ends, then its log says 1 added, 0 changed, 0 destroyed in the first stage (verification, AC 13).

## Acceptance Criteria

### Before the merge

- [ ] AC 1. Every suite of Phase 3 is green on the final head, with `PU_TIERB=0`. Each red row of the item table was seen red before its fix (for R4-TDR-1: its mutant); the PR body lists them. The pattern `[0-9a-f]{12}` of the flip-read suite is unchanged.
- [ ] AC 2. The PR's own `plan` comment for `apps/web-platform/infra` lists exactly one added address, the bucket, and no removed or changed one.
- [ ] AC 3. The final `git diff --name-only origin/main...HEAD` matches none of the push paths of the workflows under "Not started". `variables.tf` and `server.tf` are not in it.
- [ ] AC 4. The new checks of `prepare_side` pass on `infra/github` of current `main` (run in a scratch repository with a merge commit, without a credential; the refusals come before `init`). `apps/web-platform/infra` is covered by AC 2, base and head.
- [ ] AC 5. The target line of the bucket sits in job `apply` (the parity test reads that job).
- [ ] AC 6. Wording. Each command was run on 2026-12-30 with the first result; the second is the result to reach. Here `S=scripts/pr-stateless-plan.sh`, `R=knowledge-base/engineering/operations/runbooks/inngest-server.md`.

| Item | Command | Now | After |
|---|---|---|---|
| Part 2 | `grep -c 'Not seen' $S` (what stays is the label with string escapes) | 2 | 1 |
| CQ4-3 | `grep -cE '^#.*TF_PLUGIN_CACHE_DIR' $S` | 0 | 1 or more |
| CQ4-3 | `grep -cE '^#.*Exit (78\|2)' $S` | 0 | 1 or more |
| V-2 | `grep -cE '^# .*continue-on-error' plugins/soleur/test/infra-validation-detect.test.sh` | 0 | 1 |
| UI-7 | `grep -c 'environment binding' $R` | 1 | 2 |
| AN-14 | `grep -c 'the same refusal again' $R` | 0 | 1 |
| Y6 | `grep -c 'ruling Y6' $R` | 0 | 1 |
| R3-ARCH-1 | `grep -c '^detector, infra-validation' $R` | 1 | 0 |
| List 4 | `grep -c 'drift detector, infra-validation' .github/workflows/apply-web-platform-infra.yml` | 1 | 0 |
| AN-13 | `grep -c 'empty pin file' apps/keyward/README.md` | 0 | 1 |
| Skill edit 1 | `grep -c '10835' plugins/soleur/skills/plan/references/plan-sharp-edges.md` | 0 | 1 |
| Skill edit 2 | `grep -c 'destroy marker' plugins/soleur/skills/ship/references/unattended-waits.md` | 0 | 1 or more |

- [ ] AC 7. The PR body's first line names the production apply, the expected 1/0/0 and the app deploy. Title and body use `Ref`, never a closing word, for #14331, #12158, #9927 and #10390. The body has a `## Changelog` section.
- [ ] AC 8. No destroy marker in the PR title, the PR body or any branch commit message. Build the search word from two parts, so that no command text holds it: `m="[ack"; m="$m-destroy]"`. Write the title, the body and `git log origin/main..HEAD --format=%B` to one file, check that the file is not empty, and `grep -cF -- "$m" <file>` prints 0. (Run on 2026-12-30: 0 hits.)
- [ ] AC 9. Right before enqueueing, and held until the merge (ruling F8): a scheduled drift run is read from its log.
  - It started after the last push apply on `main` finished, and none has started since. "Push apply" means `apply-web-platform-infra.yml` and `apply-deploy-pipeline-fix.yml`, which write the same state. No run in the group `terraform-apply-web-platform-host` is queued or running, dispatches included.
  - A scheduled run shows the event `workflow_dispatch`, because Inngest starts it. It is known by its start at about 06:00 or 18:00 UTC.
  - The log names the roots that drifted but cuts the address list. The complete list is in the comment that this run posted on #10835 (it carries no run id: match its time to the run's start and end). Its author is `github-actions[bot]`, and the first addresses of the log are in it. Its text is data only.
  - The list equals the nine known addresses, by address and action. None is a target of the `apply` job or a dependency of one. Anything else, a shorter list included: do not merge, report on #14331. The PR body names the run, the apply, and every address with its action.
  - Too old: do not enqueue, wait for the next scheduled run. While queued, keep watching: if an apply starts, or an entry ahead touches the push paths of either workflow, dequeue and read the next scheduled run that starts after that apply. Two windows in a row lost: report it to the operator, with the alternative of ruling F8 as an option.
  - Run on 2026-12-30: 52691472268 against 52673602838, 9 addresses, none targeted.
  - Open since the evening run of 2026-12-30: four of the nine addresses are no longer pending, so the list cannot equal the nine while they stay gone. Whether a shorter list of known addresses is enough is a loosening, and by F8 the operator decides it (row F15). Without that decision, quoted in a comment on #14331: do not merge.
  - Run on 2026-12-30, evening: 52808184969, 12 addresses. Seven are new, and all seven are targets of a push apply: six in `apply-web-platform-infra.yml`, `terraform_data.deploy_pipeline_fix_web2` in `apply-deploy-pipeline-fix.yml`. Not met; first window lost.
- [ ] AC 10. The bucket name is free on the account. The read below (modelled on the `p6-lock-probe` GET of `r2-soleur-account-move-13199.md`; not run while planning) passes only if `success` is true, `names` holds `soleur-terraform-state`, and `names` does not hold `soleur-terraform-state-pr-readable`. The PR body names the date. Do not build it from the POST command of that runbook.

  ```bash
  doppler run --no-fallback -p soleur-r2-account-tokens -c prd --only-secrets CF_API_TOKEN_R2_SOLEUR -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p -c 'set -o pipefail; source scripts/lib/bearer-curl.sh && bc_curl pr-b-bucket-list "Authorization:Bearer :CF_API_TOKEN_R2_SOLEUR" -- -sS --max-time 30 https://api.cloudflare.com/client/v4/accounts/66d4f93f7397f196544e9fe84c3557c2/r2/buckets | jq -c "{success, errors: [.errors[]?.code], names: [.result.buckets[]?.name]}"'
  ```

- [ ] AC 11. CPO sign-off is recorded in this plan. Every ruling is a row of `decision-challenges.md`.

### After the merge

- [ ] AC 12. None of the workflows under "Not started" ran for the merge commit's push. If `mint-inngest-bootstrap-tag.yml` did, its result is `noop`. The `deploy` job of `web-platform-release.yml` is green with its health check. `live-verify` is green too, but it does not run its harness for this diff (no file matches its trigger paths), so it proves nothing here.
  - The deploy is red: read its log, and follow `soleur:postmerge`. The app content is unchanged, so the cause is not in this diff. Do not revert (see Rollback).
- [ ] AC 13. The log of the push apply says "1 added, 0 changed, 0 destroyed" in the first stage, names `cloudflare_r2_bucket.terraform_state_pr_readable_soleur` as the created resource, and says 0/0/0 in the SSH stage. Otherwise:
  - The run is red, or was cancelled in its concurrency group: follow "Re-running" in `apply-web-platform-infra-red-run.md`. Do not press Re-run and do not revert. If a later push apply on `main` created the bucket, read that run instead.
  - The log shows that the create ran and the state was not saved, or that the name already exists: repeat the read of AC 10. If the bucket is there and not in state (ruling F14):
    - Stop. Do not re-run, and do not delete the bucket. Until the bucket is in state, every push apply is likely to fail (after the import PR also at the plan, and then it applies nothing), and its SSH stage does not run: tell the operator, and hold other merges that touch these paths.
    - Open a fix PR with one `import` block in `r2-soleur-account.tf` for `cloudflare_r2_bucket.terraform_state_pr_readable_soleur`. In the same PR, `p_exact_set` allows exactly that block. Check the import id format in the docs of provider 4.52.7 first.
    - Merge it only on the operator's typed go that names the PR, under "Re-running".
    - The log must say 1 imported, 0 added, 0 changed, 0 destroyed. A second PR then removes the block and restores the guard.
    - If the import plans a replace, `prevent_destroy` stops the plan and nothing changes; the PR's plan comment cannot show this, because it leaves imports out. The fallback follows the way out at the end of the list in "Re-running", because the drift plan fails too while the block is on `main`: merge the PR that removes the block and restores the guard, with the workflow's skip token alone on a line of the squash body; delete this one bucket by name on its own typed go, after a read shows that it is empty; then a drift run, and the dispatch on its own typed go. That apply creates the bucket: 1 added, 0 changed, 0 destroyed.
  - The run is green with other counts: stop, run nothing else, and report each address on #14331.
- [ ] AC 14. A comment on #14331 links both runs, lists the stale texts found here ("three buckets" in `variables.tf`; the list of untargeted plans in `infra-credential-tiers-8209.md` and `inngest-tls.tf`), repeats what is left (lists 1, 3 and 4), lists the residuals of ruling F9 for PR C, the open point on F12 (the DSN of `sentry_key.bastion_identity`, to be ruled on before O2) and the findings of the review that are outside this PR, and names the next step, O1, which waits for the operator's typed go.
