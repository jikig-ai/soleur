---
title: "feat(infra): cut the inngest flip-read token over to Tier B and delete the repo secret (Ref #12158, D2-3 PR 2)"
date: 2026-12-22
slug: feat-flip-read-token-tier-b-cutover-pr2
branch: feat-one-shot-12158-flip-read-cutover-pr2
issue: 12158
closes: none
type: feat
priority: p1-high
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

<!-- iac-routing-ack: plan-phase-2-8-reviewed -->

# feat(infra): cut the inngest flip-read token over to Tier B (#12158 D2-3 PR 2)

**Does merging this alone mutate production? Yes.** The merge fires `apply-web-platform-infra.yml`, and that
apply deletes the GitHub repository secret `DOPPLER_TOKEN_INNGEST_FLIP_READ`. The merge is therefore an
owner-gated step (Phase 5, G5).

## Enhancement Summary

**Deepened on:** 2026-12-22. **Agents:** CTO (two ruling rounds), CPO, terraform-architect, architecture-strategist,
security-sentinel, learnings-researcher, test-design-reviewer (on the amended text; it also ran the planned census rules in a
disposable copy: live tree green with all 68 rows). No full suite, relay stage or Doppler read was run.

Changes the reviews forced:
1. No comment may go inside the `-target` list. It ends the command, and the merge apply would fail with nothing deleted.
2. The preflight suite must also forbid publishing this token under any other secret name, and overwriting it between the loader and its reader.
3. The A6 listing covers every config of the project, because a branch config inherits `prd`'s values.
4. SEC-9R is fixed by rejecting undeclared loader inputs, not by another case fold.
5. The merge command pins the approved head. The gates say what to do when they fail, and the undo order starts with this PR.
6. The owner-authorized `verify` was recorded on #12158 while this plan was being written. It counts for 24 hours.
7. Eight existing preflight pins and three existing relay rows go red by design. Phase 1 names them, and says which guard rows can only be seen red after the code change.

## Overview

The `inngest_host_replace` job reads one flag with a read-only Doppler token before it replaces the dedicated
Inngest host. The token reads every key of `soleur-inngest/prd`, including the Redis LUKS passphrase. Today it
arrives as a repository secret, which any workflow on any pushed branch can resolve.

PR 1 (#14328) taught the Tier-B loader to withhold a copy and to deliver it on request. The owner seeded that
copy on 2026-12-22T21:09:20Z. This PR:

1. makes `inngest_host_replace` ask the loader for the copy, and removes its two repo-secret bindings;
2. deletes `github_actions_secret.doppler_token_inngest_flip_read`, so the merge apply deletes the repo secret;
3. closes or rejects all 30 residual P3 findings of PR 1, each with a reason;
4. corrects every record the cutover makes false.

Ref #12158, Ref #9927, Ref #10390. None is closed by this PR.

**Entry gate.** This plan was briefed with `--stage verify` not yet run. #12158 now records (2026-12-22T21:25:10Z) an
owner-authorized `verify` with `tierb_copy=equal` and `evidence=confirmed`, from drift run 51172828583 on `0ecfabfd7a`. The seed
worktree's ledger settles it `ok` at 21:24:45Z. Equality is a point-in-time fact, so it stays a pre-merge gate (G2): this
result expires at 2026-12-23T21:24:45Z or on any voiding event, and a re-run then needs a new owner go.

## Research Reconciliation: Spec vs. Codebase

| Claim | Reality (read on `0ecfabfd7a`) | Plan response |
|---|---|---|
| "The merge apply deletes the repo secret" once the resource block goes | True only while the bare `-target=github_actions_secret.doppler_token_inngest_flip_read` line stays in job `apply`: a `-target` on an address with no configuration plans its delete. Without the line, nothing is deleted and state orphans it | Keep the line. Add the address to `INTENDED_DESTROYS["apps/web-platform/infra"]` in the census, or row G4c goes red |
| The leftover `-target` line is dropped in a follow-up PR | Confirmed by the archived plan (N3) and two precedents (#12189 then #12270; #12878: PR #13218 then #13334). The census entry leaves with it | Phase 7 |
| The archived PR 2 scope lists everything the merge needs | It omits the destroy guard. `apply` fails if `destroy_count > 0` and no commit message in the push has `[ack-destroy]` alone on a line. The repo squashes with `COMMIT_MESSAGES`, so the PR body does not count | Phase 5, G4: an empty commit with the line in its body (as a subject it becomes `* [ack-destroy]` and does not match) |
| Both step bindings are the only delivery | True. The job has one loader step, already on environment `infra-privileged`, and no later step refuses `DOPPLER_*` names | Add one `with:` line; no reordering |
| "Before any revert of PR 1, delete the Tier-B key" is the whole revert rule | After this PR the consumer depends on that key, so deleting it first blocks every host replace | New order in the ADR, runbook and relay text: revert PR 2, confirm the repo secret exists again, delete the key, revert PR 1 |
| `IFR_OPTIN_EXPECTED` gains one entry | The live job is not in the census fixture tree, and mutant `g8k-pr2-shaped-map` matches the literal `IFR_OPTIN_EXPECTED = {}` | Split on `CHECK_GIT`, as `DTF_OPTIN_EXPECTED` does, and re-anchor the mutant |

## Research Insights

**Premise validation (2026-12-22).** #12158, #9927, #10390, #13118, #14331, #14335, #14356, #14448, #14449 and
#13790 are open; #14383 is closed. PR 1 (`719262b953`) and the relay path fix (`92cc452a`) are on `main`. The repo
secret is live (created 2026-11-05). `DOPPLER_TOKEN_INFRA_PRIVILEGED` sits in exactly four GitHub environments:
`infra-privileged`, `inngest-cutover`, `web-platform-infra-apply`, `workspaces-luks-cutover`. The last push apply
(run 51140161217, `0ecfabfd7a`) was green, ended `1 added, 0 changed, 0 destroyed`, and logged
`inngest_flip_read_token=absent` because it ran before the seed. The collision check found no other open PR for this step.

**Property list.**
- P1. After the merge apply, no branch-reachable GitHub secret holds this token.
- P2. The host-replace job gets the token from Tier B, or stops before any destroy with a message naming the repair.
- P3. No job other than `inngest_host_replace` receives it.
- P4. The change can be undone by a reviewed revert without a new credential.
- P5. Each record says what is true after the merge.

**Cut list.**
- A fallback to the repo secret when Tier B is empty: breaks P1 (ruled R2, 2026-12-17).
- A new census row for writers of the token name: `G6c-ifp` blocks Terraform writes to Tier B, and the preflight
  suite's retargeted `scan_viol` and `tf_viol` (Guard 1) cover the GitHub-secret path.
- A change to the census case fold `ci_key()`: an undeclared-input check is stricter and assumes nothing about the runner.
- `prevent_destroy` on the token resource: the delete does not reach it, and it would block #14331.
- Relay hardening: #14331's "mint outside Terraform" option removes the output the relay reads.
- A CI staleness gate: a stale token fails the preflight closed (ruled R8, 2026-12-17).

**Institutional learnings applied.**
- `2026-12-02-my-queue-read-checked-one-entry-and-called-it-the-queue.md`: read every merge-queue entry; the ack is its own body line.
- `2026-11-06-a-single-merge-ack-needs-a-recovery-line-and-i-wrote-two-claims-the-panel-measured.md`: a superseded apply has no ack; write the recovery.
- `2026-09-27-an-import-block-breaks-terraform-test-and-a-count-ack-reaches-every-destroy.md`: the ack covers a count, not an address.
- `2026-07-17-target-scoped-terraform-apply-makes-resource-deletion-a-silent-noop.md`: the block goes, the `-target` stays.
- `2026-11-05-a-gate-suite-that-pins-the-step-body-cannot-see-the-wiring-and-twelve-seats-found-it.md`: pin the step's key set and the wiring.
- `2026-03-21-github-actions-heredoc-yaml-and-credential-masking.md`: Doppler values are not auto-masked. The loader masks this one before it writes it.
- `2026-06-29-c4-source-edit-requires-regenerate-model-json-orphan-suite.md`: regenerate the C4 json in the same commit.

(All under `knowledge-base/project/learnings/`.)

**Research not run.** No external research: the change uses mechanisms already in the repo. Registry discovery was
skipped because a registry cannot hold this repo's own credential cutover.

## P3 dispositions (the 2026-12-17 list on #12158)

Ruled by the CTO agent on 2026-12-22. **FIX** lands in this PR. **DEFER** names an open issue that already owns the
work. **REJECT** closes the finding. The original full texts lived in a local run directory, so the rulings read the
one-line summaries plus the current code.

| ID | Ruling | Reason |
|---|---|---|
| SEC-9R | FIX | Row G8b rejects any loader `with:` key that is not a name the loader declares under `inputs:`, byte for byte. That covers U+212A, U+0131, U+017F and typos. `ci_key()` stays as it is |
| PERF-3 | FIX (test only) | No relay case covers a `delivered` run. If that branch broke, a rehearsal would read as `key_removal` and advise deleting the live key. The cap stays: the drift run adds non-opted runs twice a day |
| TDR2-3 | FIX (test only) | One looped preflight case over all four states, so dropping any state from the regex goes red |
| DI-6 | FIX (text) | The revert order changes (see Rollback). It goes in ADR-241, the runbook and the relay's rollback text, pinned by a test |
| AN-3, AN-4 | FIX (rewritten sentences only) | After the cutover, `unequal`, `absent` and `key_removal` mean the host replace is blocked. Each must say so and print the exact relay command |
| A6 | FIX (record) | Phase 5, G3 |
| SEC-4, SE-4 | DEFER to #14335 | That issue moves the skip and the alias check into one table read by both loops. The relay never writes to the narrow project |
| A5 | DEFER to #14331 | The other relay copies a token that issue moves |
| SEC-11 | REJECT | The window matters only while a pre-PR-1 run can be re-run (until about 2027-01-17). The runbook gains one line: run `verify` before any earlier re-seed |
| SEC-10W | REJECT | Applies only to a checkout with no seed record; the seeding checkout has one, and the path expires on the same date |
| SEC-5 | REJECT | The digest hashes each planned operation, the value is checked against the ledger, and Tier-B state is re-read just before the write |
| DI-2 | REJECT | `verify` compares the value, and G2 and the runbook require it after every write |
| DI-3 | REJECT | A hash comparison cannot prove a token works. The rehearsal (G7) does |
| DI-4 | REJECT | The apply still refuses unless the live value equals the newest recorded plan value |
| DI-5 | REJECT | `main.tf` pins the state bucket and key as literals. The relay itself checks only the backend type; a wrong state would show as `unequal` or an absent output |
| PERF-2 | REJECT | Costs time on a rarely run owner script; no safety effect |
| AN-5 | REJECT | The message already points to the runbook's removal order; fixing it means editing three refusers on the live apply path |
| A2 | REJECT | `verify` also reads each run's own state field, and a missing field gives `key_removal` |
| CS-1 | REJECT | Do not thin a writer's defences in the PR that first uses it |
| CS-3 | REJECT | The overlap is harmless; removing it edits the seed gate for no gain |
| SEC-3 | REJECT | Accepted residual in ADR-241 (E1): that writer already holds every Tier-B value |
| SE-5 | REJECT | The same equality-only limit is accepted for the R2 tokens |
| SE-2 | REJECT | `G6c-ifp` blocks Terraform writes to Tier B, and Guard 1 forbids publishing this token as a GitHub secret under any name |
| SE-3 | REJECT | The loader's `ifr.*` rows test the opt-in gate and the alias program |
| TD-3 | REJECT | Rows `ifr.1` to `ifr.3` run the real loader, so a dead skip goes red there |
| TDR2-1, TDR2-2 | REJECT | This PR does not touch those guards, and both `gh run view` sites already read `/dev/null` |
| TD-F1 | REJECT | Needs someone to redefine `check()` mid-suite, which review would show |

## Technical Approach

### Phase 0: Preconditions (read-only, at work start)

- `git fetch origin main` and merge it. Confirm no open PR deletes or adds a resource in the web-platform root.
- Confirm the loader opt-in still exists: `grep -n 'inngest-flip-read-token' .github/actions/infra-credentials/action.yml`.
- List every reference to edit. This grep is the work list, not the table below:

  ```bash
  git grep -nE 'doppler_token_inngest_flip_read|DOPPLER_TOKEN_INNGEST_FLIP_READ|inngest-flip-read-token' -- ':!knowledge-base/project'
  ```

### Phase 1: Failing tests first

All four suites are edited before the code and must be red for the named reason. In the census that reason is G8k
`missing=[inngest_host_replace]`; G4c stays green until the secret block is gone. Guard 2 rows 4, 5 and 6 can only be seen red after
Phases 2 and 3, by reverting one line each for a moment. Record those runs then.

**1a. `apps/web-platform/infra/inngest-host-replace-preflight.test.sh`** (Guard 1 below)
- `step_keys` for the inherited-done step becomes `name,run`: no `env:`.
- `flip_steps`, `env_keys` and `env_vals` become "no step, job or workflow-level `env:` in this file names the token".
  An empty step-level binding would shadow the loader's value.
- Overwrite pin: among the job's steps, only the inherited-done step's `run:` may contain the token name. No other step's
  `run`, `env` or `with` may, except the loader's own input line. This catches a write to `$GITHUB_ENV` between loader and reader.
- New wiring pin: the job has exactly one `./.github/actions/infra-credentials` step, its `with:` carries
  `inngest-flip-read-token` as the raw scalar `true` (`yaml.safe_load` also turns `yes`, `on` and `True` into true, which the loader refuses), it has no `if:` and no `continue-on-error`, and it comes before the inherited-done step.
- `scan_viol`: zero `secrets.` readers of the flip-read name anywhere under `.github` (today: one file, two references).
- `tf_viol`, scanning `apps/web-platform/infra/` recursively for `.tf` (comments stripped) and `.tf.json` (never stripped: a URL's
  `//` would hide the rest of a one-line file): no file but
  `inngest-flip-read-token.tf` refers to `doppler_service_token.inngest_flip_read`; that file refers to it exactly once in any
  form, as the output's `.key`; in every `.tf` and `.tf.json` file in the repository (C15, was `apps/` and `infra/`), the bare name `inngest_flip_read_token` (comments
  stripped) appears once, as the output declaration (CTO ruling C14; a dotted pattern would miss `outputs["inngest_flip_read_token"]`),
  because another root can reach the value through `terraform_remote_state`, a pattern this repo already uses; no resource publishes the secret name in any case; the output is `sensitive = true`. The
  token-resource pins (`access`, project, config, name, no lifecycle) stay.
- Existing pins that go red by design. Retire: `secret-resource`, `plaintext-count`, `plaintext-not-own-key`, `repository`,
  `preflight-env-name`. Invert to "zero": `secret-name`, `secret-name-unique` (`secret-resource-count` was cut at review, C21).
- The fixture copies only top-level `.tf` files; extend it, or the recursive and `.tf.json` scans are untested.
- Mutants: re-aim g1m5, g1m20, g3m3, g3m7, g3m9, g3m12 and g3m15 at the new properties; add the Guard 1 matrix rows
  that have no mutant. Write the accepted residual into the suite header: a called script, or a name built at run time, could
  still overwrite the value. Set the three floors to the measured counts, never below today's 69, 61 and 19 without a line explaining each retired row.

**1b. `plugins/soleur/test/terraform-target-parity.test.ts`**, test I1: the bundle step's `env` is exactly `GH_TOKEN`
and `INNGEST_PREFLIGHT_REHEARSAL`; the loader step's `with` has the opt-in and precedes the inherited-done step.

**1c. `tests/scripts/test-infra-privileged-tier-census.sh`** (Guard 2 below)
- `IFR_OPTIN_EXPECTED` is `{"workflows/apply-web-platform-infra.yml::inngest_host_replace": "true"}` when `CHECK_GIT`,
  else `{}`. Re-anchor `g8k-pr2-shaped-map` on the new line and keep its landing count.
- `INTENDED_DESTROYS["apps/web-platform/infra"]` gains the secret's address, reason `#12158 D2-3 PR 2`.
- G8b reads the declared input names from the loader's own `inputs:` and rejects any loader `with:` key not among them, byte for
  byte. An empty declared list is a failure. It replaces the separate spelling check for loader steps. The fixture loader
  declares only three inputs. First add `github-app-runtime-token`, `r2-account-tokens`, `doppler-token-tf` and
  `doppler-token-r2-account-tokens`, or the control goes red; `inngest-flip-read-token`, or the two must-pass rows fail; and
  `doppler-token-legacy`, so that mutants passing it have one cause.
- New mutant spelling `token` with U+212A: must red G8b. G8k stays green on it, which is expected.
- Refresh every census comment that describes the PR 1 state (`grep -nE 'PR 1|PR 2'` in the file), the G8k row title "(none in PR 1, #12158)", and the `REPO_SCOPED_PRIV` comment: the name stays as a re-add guard (N4).
- Raise `MUTANT_FLOOR` and `FLOOR` to the measured counts.

**1d. `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.test.sh`**
- Newest run `delivered`, older run `withheld`: expect `evidence=confirmed` (PERF-3).
- Preflight over a newest run reporting `absent`, `withheld`, `withheld_copy`, `delivered`: all accepted (TDR2-3).
- Rows v.3 and v.4 also require the exact relay command and the words "host replace is blocked" (AN-3, AN-4).
- A post-seed `tierb_copy=absent` case pins its remedy the same way; no row covers it today.
- Row w.19: its rollback pin (`Delete the key`) is **replaced** by the new text (DI-6), which starts with the revert. Its impact pin
  stays. Stage text must not contain `|`, because the stage table is `|`-delimited.
- Rows v.9 and v.15 pin "PR 2's consumer will not find", which becomes present tense: the host replace is blocked. Raise `MIN_CASES` from 106 to the measured count.

### Phase 2: Cutover (`.github/workflows/apply-web-platform-infra.yml`, job `inngest_host_replace`)

- Loader step `Load infra credentials (tiered)`: add `inngest-flip-read-token: true`.
- Remove the whole `env:` block of the inherited-done step, and the one token line from the `Pre-destroy interlocks` step's `env:`.
- Empty-token message: keep the phrase `DOPPLER_TOKEN_INNGEST_FLIP_READ is empty`. Replace the repair with: read the
  verdict in step `Load infra credentials (tiered)`; the owner re-runs the relay's `relay-tierb-secret` stage and then
  `verify`; then re-dispatch the replace. Re-running the apply no longer repairs this.
  Limits on the text: no `secrets.` and no word "terraform" (both are pinned); "is empty" stays on one line directly followed by
  `exit 1`; no backticks inside the double-quoted `echo`, where they would run as commands and no test would notice.
- Job `apply` keeps both `-target` lines unchanged. **Never put a comment inside that backslash-continued list**: it ends the
  command, the next `-target=` runs as a command (rc 127), and this apply and every later one fails. Put the note ("the secret's
  target is kept for the #12158 PR 2 destroy; the follow-up removes it") in the comment block above the step.
- `.github/actions/infra-credentials/action.yml`: the input description's "(none until #12158 PR 2)" becomes the job name. No executable line changes.

### Phase 3: Terraform (`apps/web-platform/infra/inngest-flip-read-token.tf`)

- Delete the `github_actions_secret` block and its two-line comment. Keep the token resource and the output.
- Rewrite the header paragraphs the cutover makes false: published-as-repo-secret, the Tier-B order, "repo-scoped
  secret", the arm-teardown note (now one `-target` line), the rotation mechanics (one `-target`, then the relay) and the
  autonomy line. Keep the state-path residual (#14331).

### Phase 4: Records

- **`apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh`:** only sentences the cutover makes false: header
  ("none in PR 1", "a stale copy breaks nothing"), the write stage's impact and rollback text, and the `unequal`,
  `absent`, `copy_only` and `key_removal` remedies. Do not add or reword a `doppler run` string:
  `doppler-no-fallback.test.sh` pins two of them and an exact count. This voids any earlier plan digest, which is expected.
- **`knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`:** the inventory row; "Who opts in";
  the re-seed paragraph (a stale copy now blocks the host replace); the revert rule; the red-run removal order, which now
  warns that step 1 blocks the host replace until the re-seed; the SEC-11 line; the A6 reader record; every future-tense "PR 2" sentence in
  the `verify` states ("PR 2's consumer will not find", "Do not start PR 2"); the outage repair order (see Rollback).
- **`knowledge-base/engineering/operations/runbooks/inngest-server.md`:** what the preflight reads; repairs 1 to 3
  (missing: relay; dead: `-replace` with one `-target`, then the outage repair order; check: the rehearsal); a dated note superseding the 2026-12-17 one.
- **`knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md`:** the inherited-done paragraph names the Tier-B source.
- ADR-241, ADR-282 and C4: see Architecture Decision.
- Issue comments at ship time: the P3 table on #12158, one line each on #14335 (SEC-4, SE-4) and #14331 (A5), and tick the boxes on #12158.

### Phase 5: Pre-merge gates (in order)

**The owner's go is a typed message quoting the exact command. A menu pick is not a go. No standing delegation is in force.**

**G1. A Tier-B run after the seed (agent).** Met by run 51172828583. A re-run of G2 after a voiding event needs a newer one whose
log carries the loader notice; if none exists, dispatch `scheduled-terraform-drift.yml` on `main` and wait.

**G2. Value equality, D16 (owner go for any re-run).** Met until 2026-12-23T21:24:45Z, measured at landing. Command for a re-run, from
the seed worktree because its ledger dates the seed:

```bash
bash /data/git-repositories/jikig-ai/soleur/.worktrees/owner-12158-tierb-seed/apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh --stage verify
```

- Pass: exit 0 with `tierb_copy=equal` and `evidence=confirmed`, recorded on #12158.
- Void after: any change to the token; any write to `soleur-infra-privileged/prd`; an executable loader change on `main`; a new
  `DOPPLER_TOKEN_INFRA_PRIVILEGED` value; a queued, running or re-run Tier-B run on a commit before PR 1.
- Otherwise: `pending` means wait for a run (G1). Any other state means stop, follow the
  relay's printed remedy, and re-seed on a new owner go. Declined: the PR waits.
- The seed worktree stays locked and unmodified until Phase 7 is done.

**G3. A6 reader set of `soleur-infra-privileged/prd`.** Two parts, both recorded on #12158:
- *Agent, from code and GitHub names.* `git grep -ln 'DOPPLER_TOKEN_INFRA_PRIVILEGED' -- .github` (shapes bounded by census rows G8h, G1,
  G7f); `git grep -lnE 'soleur-infra-privileged|tfapply' -- apps scripts infra knowledge-base/engineering`, each hit classed as
  reader, comment or test (known readers include `scripts/lib/doppler-read.sh tfapply`, `break-glass-apply.sh`, the keyward admin
  tool, `infra/github/README.md` and this relay); the four GitHub environments that hold the token, each `main`-only; no repo,
  organisation or Dependabot secret of that name. `DOPPLER_TOKEN_TF` is workplace-wide and is recorded as a reader.
- *Owner go, names only.* A branch config inherits `prd`'s values, so every config is listed:

  ```bash
  doppler configs -p soleur-infra-privileged --json | jq -r '.[].name' | while read -r c; do echo "config=$c"; if t=$(doppler configs tokens -p soleur-infra-privileged -c "$c" --json </dev/null); then jq -r '.[]?.name' <<<"$t"; else echo UNREADABLE; fi; done
  ```

- Pass: `config=prd` and one token, `gha-infra-privileged`.
- An unexpected **token** on any config stops the merge and opens the runbook's breach triage. An unexpected config with **no**
  token is recorded as a finding, not a stop (if it is `prd_r2_move_13199`, comment on #13199; deleting it needs its own go).
- `UNREADABLE`, no output at all, or declined: record it as not confirmed, never as "no token". The merge may proceed, because the agent part is done and holding the PR keeps the
  branch-reachable secret alive. The listing covers service tokens only, not project members or syncs.

**G4. A head that can be approved (agent), in this order:**
1. Archive the plan and spec, merge `main`, push, and wait for CI and the PR's Terraform plan job.
2. In that plan, compare deletes with `main`'s standing drift. The secret must be the only delete this branch adds. Otherwise stop.
3. Add an empty commit. Its body cites the SHA and run from steps 1 and 2, lists the one address, and has `[ack-destroy]` alone on a line.
4. Push, mark the PR ready, wait for the required checks to go green on this new head, and record its SHA. Push nothing afterwards.

**G5. Merge (owner go).** The go names this command with the real SHA, and says it deletes repo secret `DOPPLER_TOKEN_INNGEST_FLIP_READ`:

```bash
gh pr merge 14562 --repo jikig-ai/soleur --squash --auto --match-head-commit <sha from G4>
```

Any new head voids the go; repeat G4. Declined: the PR waits, both copies stay live, and the seed window (#14356) keeps running.

**G6. Queue and apply check (agent, immediately before running G5's command, and again right after enqueueing):**
- no run queued or running in `apply-web-platform-infra.yml` or `apply-deploy-pipeline-fix.yml`, which share one concurrency group;
- the newest push apply on `main` is green, and `main` has no newer change to `.github/actions/infra-credentials/`;
- every merge-queue entry read (nodes read equal `totalCount`); none touches the apply's push paths or carries `[ack-destroy]`
  or `[skip-web-platform-apply]`. The queue can land three entries in one push, and one ack covers them all.

If a check fails before enqueueing, wait. If it fails after, dequeue and start G6 again.

### Phase 6: Post-merge verification

1. Watch the push apply. In the step `Terraform plan (allow-list, non-SSH resources only)` the plan must read
   `Plan: 0 to add, 0 to change, 1 to destroy`, and `Terraform apply` must end `1 destroyed`. The later SSH stage prints its own
   plan line; ignore it here. The ack covers a count and the same job applies, so **a wrong number may already be applied**:
   read the acked-destroy list in the log, hold infra merges, and take a restore plan to the owner.
2. `gh secret list --repo jikig-ai/soleur | grep -c '^DOPPLER_TOKEN_INNGEST_FLIP_READ'` prints `0`.
3. The seed window (#14356) closes at the logged destroy, not at the merge. Record its length in days on #12158.
4. **G7, rehearsal (owner go, not a merge blocker).** It proves delivery on the real job and applies nothing. Dispatch it only when
   nothing is queued or running in the apply's concurrency group, because a newer pending run replaces an older one:

   ```bash
   gh workflow run apply-web-platform-infra.yml -f apply_target=inngest-host-replace -f confirm=REPLACE-INNGEST-HOST -f plan_only=true -f reason="rehearsal: prove Tier-B delivery of the flip-read token (#12158)"
   ```

   - Pass: the loader notice says `inngest_flip_read_token=delivered`, the inherited-done step succeeds, and no `names-token` or
     `names-read` fault appears. Ignore the job colour; unrelated interlocks can fail.
   - Stopped by the `sdk_url` preflight before the inherited-done step: delivery is shown, use is not. Fix that cause and repeat.
   - Failed: repair (outage order below) or revert. Phase 7 waits.
   - Declined: record on #12158 that delivery is unproven until the next real replace.
5. Record all of this on #12158.

### Phase 7: Follow-up PR (separate; tracked as step 3 of the 2026-12-22 ruling on #12158)

- **Trigger:** items 1 and 2 of Phase 6 are true, and the rehearsal has passed or been declined.
- **Contents:** drop the `-target=github_actions_secret.doppler_token_inngest_flip_read` line, the note above the step, and the `INTENDED_DESTROYS` entry.
- **Keep:** the token resource, its `-target` line, the output, and the name in `REPO_SCOPED_PRIV`. It plans no destroy and needs no ack.

## Rollback

**Before the merge:** close the PR. Nothing in production has changed.

**After the merge:** revert PR 2 with a reviewed PR, **on a typed owner go**, because it publishes a branch-readable secret again. The
push apply plans one create from the unchanged token's key in state. It needs no ack and mints no credential. The Tier-B copy may
stay; the loader still withholds it from every job that does not opt in. If Phase 7 has landed, the revert must also restore the
`-target` line, or the create is never planned. Between the revert's merge and its apply the job reads an empty secret and stops at
the preflight, which is the safe direction.

**A bad Tier-B copy does not need a revert.** Outage repair order, each write or dispatch on its own owner go:
1. re-run the relay's `relay-tierb-secret` stage (plan, then apply with its digest);
2. `verify`: `tierb_copy=equal` with evidence `confirmed` or `pending` is enough to go on. Any other evidence follows its own remedy first;
3. the rehearsal shows `delivered`; it also prints the server id the replace needs;
4. the real replace, with the command the rehearsal printed;
5. if the flag was `done`, `cutover-inngest.yml -f op=resume` on its own go, plus the environment approval;
6. `verify` again after the next ordinary Tier-B run, until `confirmed`.

A host that is gone from Hetzner takes `apply_target=inngest-host` instead of steps 1 to 4: that job does not read this token. Step 5 still applies.

**Undoing PR 1 as well:** revert PR 2, confirm the repo secret exists again, delete the Tier-B key (owner go), then revert PR 1.

**If the merge apply does not delete the secret** (superseded, failed, or no ack): the job already reads Tier B, the old secret is still
live, and every later infra merge fails the destroy guard until this is settled. If the run was superseded or failed and `main` has not moved,
re-run that push run. A re-run replays the same event, so it cannot add a missing ack.
Otherwise open a small PR that touches one of the apply's push paths and carries `[ack-destroy]` in a commit body, on a new owner go,
after its plan shows exactly this one address. Phase 7 cannot serve as that PR, because it removes the `-target`. A `manual-rerun` dispatch cannot carry an ack.

**After the delete, do not re-run an apply run from before this merge,** and do not run `break-glass-apply.sh` from an older checkout.
Either would create the secret again, and a create needs no ack.

## Files to Edit

| File | Change |
|---|---|
| `.github/workflows/apply-web-platform-infra.yml` | Opt-in, two bindings removed, repair message, one comment |
| `.github/actions/infra-credentials/action.yml` | Input description only |
| `apps/web-platform/infra/inngest-flip-read-token.tf` | Secret resource removed, header rewritten |
| `apps/web-platform/infra/inngest-host-replace-preflight.test.sh` | Phase 1a |
| `plugins/soleur/test/terraform-target-parity.test.ts` | Phase 1b |
| `tests/scripts/test-infra-privileged-tier-census.sh` | Phase 1c |
| `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh` | Sentences only |
| `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.test.sh` | Phase 1d |
| `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md` | Phase 4 |
| `knowledge-base/engineering/operations/runbooks/inngest-server.md` | Phase 4 |
| `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md` | Phase 4 |
| `knowledge-base/engineering/architecture/decisions/ADR-241-terraform-credentials-are-tiered-main-only-environment-secrets.md` | Appended entry |
| `knowledge-base/engineering/architecture/decisions/ADR-282-sole-copy-luks-volume-protection-set.md` | Appended note, two dated markers |
| `knowledge-base/engineering/architecture/diagrams/model.c4` | Two edges, and the stale ADR-241 D2 sentences (C23) |
| `knowledge-base/engineering/architecture/diagrams/model.likec4.json` | Regenerated |

Edit only if a count or pin moves: `.claude/hooks/grep-q-pipe-guard.test.sh`, `scripts/guard-vacuity-floor.test.sh`,
`apps/web-platform/infra/doppler-no-fallback.test.sh`.
Added at review (C18): `tests/scripts/lib/inngest-replace-preflight.sh` and `apps/web-platform/infra/inngest-replace-preflight.test.sh`.
Read and left alone: `apps/web-platform/infra/inngest-arm-write-token.tf` (its three mentions stay true).

## Files to Create

None beyond this plan and its spec directory.

## Open Code-Review Overlap

Three of 113 open `code-review` issues name a planned file.

- #13854 (pin graded apply lines for host-creating jobs): **acknowledge**. Different property, own cycle.
- #7098 (audit `run:` bodies whose `set` omits `-e`): **acknowledge**. This PR edits one message in such a body, not its shell options.
- #13789 (one HCL lexer for the inngest preflight): **acknowledge**. A refactor; mixing it into a PR that deletes a secret adds risk.

Open PRs that may conflict: #7390, #13557 (same workflow), #14350 (parity test), #14403, #8626, #13557 (C4 files). Resolve C4
json conflicts by regenerating.

## Alternative Approaches Considered

| Alternative | Why not |
|---|---|
| Opt in now, delete the secret in a later PR | One more merge window with a branch-reachable reader of the LUKS key. The failure it guards against (bad delivery) already stops before any destroy, and the revert re-creates the secret |
| `removed { destroy = false }` for the secret | Leaves the live repo secret in GitHub, which is the thing to remove |
| Drop the `-target` line in this PR | The delete would never be planned, and the secret would stay live and unmanaged |
| Delete the secret with `gh secret delete` | Bypasses Terraform; the next apply would re-create it |
| Rehearse before the merge | Not possible: the environment admits `main` only |

## User-Brand Impact

**If this lands broken, the user experiences:** a longer outage of scheduled and background work. A broken delivery blocks
`inngest_host_replace` at its preflight, so a broken but still existing Inngest host could not be replaced until the relay is re-run.
While the scheduler is down, an action the user approves is not carried out (`503 enqueue_unavailable`): the user must approve it again, and
an approval older than 23 hours is abandoned. Armed reminders, queued runs and pending erasure requests wait. A new reminder can fail and
must be set again. Inbound email and failed-payment events are retried by their provider for a limited, unmeasured time. **A repository
event (a push, a pull request, a CI run or an issue) is lost unless its delivery to the customer GitHub App is redelivered within 3 days** (step 5 of the outage order; limits in
`origin-tls-strict-flip.md`). On resume each
missed cron tick fires once. A step that was in flight may run twice: an accepted, unmeasured residual of any host replace. Each repair step
needs an owner go, so the owner's response time adds to the outage. A host that is gone from Hetzner is rebuilt by
`apply_target=inngest-host`, which does not read this token; it needs `op=resume` too. No running service is affected by the merge itself.

**A stale copy gives no early signal.** If a merge apply re-creates the token, the Tier-B copy is dead and nothing says so until the next
host replace. The mitigation is the runbook rule: run the relay's `verify` after any apply that creates or replaces the token.

**The `[ack-destroy]` line clears every delete in the merge plan, not only this one.** The guard counts deletes and does not compare
addresses. G4 (the plan shows exactly one destroy) and G6 (nothing else queued in the same push) are the controls.

**If this leaks, the user's data is exposed via:** the token itself. It reads `INNGEST_REDIS_LUKS_KEY`, `INNGEST_TLS_KEY`,
`INNGEST_SIGNING_KEY` and `INNGEST_EVENT_KEY`. This PR removes one route by which any pushed branch can read those keys. **It reduces
the exposure and does not close it.** A pushed branch can still reach them through Terraform state, which holds the generated key values
themselves, this token and four sibling tokens (#14331), and through the read/write repo secret `DOPPLER_TOKEN_INNGEST_ARM` (#12158
steps 4 and 5). The signing and event keys are also in `soleur/prd`, which `DOPPLER_TOKEN_PRD` and every repo-secret token on a
`prd_*` branch config read, `DOPPLER_TOKEN` (`prd_terraform`) included; neither #14331 nor the arm token's revoke closes that.
The token is not rotated here, so a copy taken since 2026-11-05 still works; rotation waits for #14331.

- **Brand-survival threshold:** single-user incident

**CPO sign-off:** yes, 2026-12-22, with four text conditions, all applied (this section, Rollback, Risks). `soleur:engineering:review:user-impact-reviewer` runs at review time.

## Observability

```yaml
liveness_signal:
  what: "the loader notice field inngest_flip_read_token=delivered in inngest_host_replace, and =withheld in every other Tier-B job"
  cadence: "per Tier-B job run, including the twice-daily scheduled-terraform-drift run; delivered only on a host-replace dispatch or rehearsal"
  alert_target: "GitHub Actions failed-run notification to the repo owner"
  configured_in: ".github/actions/infra-credentials/action.yml (unchanged by this PR)"
error_reporting:
  destination: "GitHub Actions run log and ::error:: annotation (layer 6); CI-only code, so no Sentry route"
  fail_loud: "verdict=inngest_flip_read_token_absent | _malformed | _aliased | _input_invalid from the loader; 'inherited-done preflight cannot run' or 'no verdict could be formed' from the preflight"
failure_modes:
  - mode: "Tier-B copy missing at a host-replace dispatch"
    detection: "layer 6: loader ::error:: verdict=inngest_flip_read_token_absent, before any terraform step"
    alert_route: "failed run in front of the person who dispatched it; repair is the relay"
  - mode: "Tier-B copy stale or revoked"
    detection: "layer 6: preflight ::error:: 'names list exit <rc>', before any terraform step"
    alert_route: "same; relay verify prints tierb_copy=unequal if stale"
  - mode: "merge apply superseded, or run without the ack"
    detection: "layer 6: destroy-guard ::error:: with the count and address; gh secret list still shows the name"
    alert_route: "failed-run notification; Phase 6 items 1 and 2 are checked by the agent on the merge commit"
  - mode: "withhold broken for other jobs"
    detection: "layer 6: verdict=doppler_cli_env_refused naming the key at the next refuser"
    alert_route: "failed-run notification; runbook removal order"
logs:
  where: "GitHub Actions run logs"
  retention: "90 days"
discoverability_test:
  command: "grep -c 'inngest-flip-read-token: true' .github/workflows/apply-web-platform-infra.yml"
  expected_output: "1"
```

## Encryption Posture

No new store. One connection changes its credential source.

```yaml
at_rest:
  - store: "Doppler soleur-infra-privileged/prd key DOPPLER_TOKEN_INNGEST_FLIP_READ (seeded 2026-12-22; becomes the only delivery copy)"
    mechanism: "provider-managed:Doppler-SOC2-AES-256-GCM"
    evidence: "Doppler security page (https://www.doppler.com/security), as cited in PR 1's posture block"
    defends_against: "a copy of Doppler's storage leaving Doppler's control"
    does_not_defend: "any holder of DOPPLER_TOKEN_INFRA_PRIVILEGED or DOPPLER_TOKEN_TF; a Doppler-side compromise"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable: no customer-readable probe; relay verify checks value equality, not encryption"
in_transit:
  - connection: "GitHub Actions runner (loader, inngest_host_replace) -> api.doppler.com"
    enforced_at: ".github/actions/infra-credentials/action.yml (pinned CLI, fresh HOME, DOPPLER_* steering refused)"
    tls: "HTTPS, TLS 1.2+"
    cert_verification: "on"
    does_not_defend: "a compromised runner, or a malicious later step of this job"
    disclosed_as: not-publicly-claimed
```

## Infrastructure (IaC)

### Terraform changes
One resource removed from the existing root `apps/web-platform/infra/`: `github_actions_secret.doppler_token_inngest_flip_read`.
No provider, variable or state change.

### Apply path
The push-triggered `apply` job, bare `-target`, saved plan, destroy guard with `[ack-destroy]`. No downtime. Blast radius: one
repo secret with no remaining reader once the merge commit's workflow file is on `main`.

### Host fan-out
None. No SSH provisioner or host is touched.

### Distinctness / drift safeguards
The Tier-B copy stays outside Terraform (ADR-241 D3). Until the apply runs, a drift run may report one pending delete; that is expected.

### Vendor-tier reality check
Not affected.

## Architecture Decision (ADR/C4)

### ADR
- **Amend ADR-241**, appended, no status change: the cutover; the four withheld names are unchanged and one job now opts in;
  the value reaches every later step of that job through `$GITHUB_ENV`, which adds no real reach because the job already holds
  `DOPPLER_TOKEN_TF`; the new revert order; what stays reachable (state path #14331, arm token); the A6 reader record.
- **Amend ADR-282**, appended note, plus the two dated markers its 2026-12-17 addendum promised: the consumer row of the
  2026-11-05 ledger and the "D3 not engaged" bullet.
- **ADR-228:** no change.
- **Sequencing with #13118:** it has no open PR and will also append to ADR-241. No dependency. Whichever merges second merges
  `main` and appends below the other entry; neither edits the other's text.

### C4 views
Read `model.c4`, `views.c4` and `spec.c4`. Checked: external actors (owner, contributors on a branch), external systems (GitHub,
Doppler, Hetzner), stores (`soleur-inngest/prd`, `soleur-infra-privileged/prd`) and access relationships. All elements are
modelled; no element, tag or view line is added. Two `github -> doppler` descriptions change:
- the ISOLATED `soleur-inngest/prd` edge: from two repo-level secrets to one (the arm token);
- the Tier-B loader edge: the flip-read name is delivered to `inngest_host_replace` and withheld elsewhere.

Regenerate with `bash scripts/regenerate-c4-model.sh`.

### Sequencing
Both ADR entries describe the state after the merge apply, and say so.

## Guard Contract

### Guard 1: The host-replace job reads the token from Tier B only

**Property.** The inherited-done preflight runs with the Tier-B copy delivered by the loader, and nothing in the repository
publishes the token as a GitHub secret or reads it as one.

**Assembly.** Delivery has one chokepoint: the `with:` of the job's loader step. Overrides come from `env:` at step, job or workflow
level, or from a step that writes `$GITHUB_ENV`; both must contain the token name in this job, except the residual stated in the suite header. Readers: every `secrets` reference
under `.github`, in any case or bracket spelling. Publishers: every reference to the token resource, in any form, in any `.tf` or
`.tf.json` file under `apps/web-platform/infra/`, because a publisher under another secret name must still name the resource or read the
output from remote state; both are forbidden.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete `inngest-flip-read-token: true` from the loader step | RED |
| 2 | Set it to `false`, or to `${{ inputs.plan_only }}` | RED |
| 2b | Set it to `yes` | RED |
| 3 | Move the loader step after the inherited-done step | RED |
| 4 | Add `if: ${{ false }}` or `continue-on-error: true` to the loader step | RED |
| 5 | Re-add the binding on the interlocks step only | RED |
| 6 | Add a job-level `env:` setting the name to an empty string | RED |
| 7 | A new workflow reads `secrets['doppler_token_inngest_flip_read']` | RED |
| 8 | A second `.tf` file publishes the same `secret_name` | RED |
| 9 | Another `.tf` file publishes the key as `INNGEST_RO` | RED |
| 9b | A whole-resource reference, `jsonencode(doppler_service_token.inngest_flip_read)` | RED |
| 9c | The SSH-key step appends `DOPPLER_TOKEN_INNGEST_FLIP_READ=` to `$GITHUB_ENV` | RED |
| 9d | Remove `sensitive = true` from the output | RED |
| 9e | A `.tf` file in a subdirectory names the token resource | RED |
| 9f | A `.tf.json` file names it, after a URL on the same line | RED |
| 9g | Another root reads `outputs.inngest_flip_read_token` | RED |
| 9h | Another root reads `outputs["inngest_flip_read_token"]` | RED |
| 10 | Own dispatch: point the suite at a workflow without the job | RED (step not found), not vacuous |
| 11 | Harness: `static_viol` returns nothing | RED (the mutant rows require named violations) |
| 12 | Must pass: the loader step carries extra unrelated inputs, with `true` written quoted | GREEN |

**Anchor.** The census map (Guard 2) is a second file that must also change for delivery to widen.

### Guard 2: The census names exactly one opted-in job, and the destroy is intended

**Property.** On the live tree, `inngest_host_replace` is the only job that opts in to the flip-read token, under any spelling the
runner accepts, and the only new intended destroy is the repo secret.

**Assembly.** `loader_optins()` walks every job of every workflow and compares with `IFR_OPTIN_EXPECTED` (G8k). G8b covers
non-loader steps, second loader steps, and every `with:` key of a loader step against the loader's own declared `inputs:`. `INTENDED_DESTROYS` is read by G4c and G4f against the merge base.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | A second job opts in | RED (`g8k-second-member`) |
| 2 | The input key spelled with U+212A in `token` | RED on G8b (new mutant; green today) |
| 2b | A loader step passes a mistyped input name | RED on G8b |
| 2c | The declared-input list read as empty | RED, not vacuous |
| 3 | The input key spelled with U+0131 or U+017F | RED (existing mutant) |
| 4 | Live map left empty while the job opts in | RED (G8k `extra=` on the live tree; observed after Phase 2) |
| 5 | Drop the `INTENDED_DESTROYS` entry | RED (G4c on the live tree; observed after Phase 3) |
| 6 | Drop the `-target` line, keep the entry | RED (G4c: the delete is never planned; observed after Phase 3) |
| 7 | Own dispatch: rename the input so the walker finds no opt-in | RED (observed set differs from the map) |
| 8 | Must pass: the mapped fixture job opted in with `"true"` | GREEN (`g8k-pr2-shaped-map`) |

**Anchor.** G4c compares with the merge base, which this diff cannot edit.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Opt the `inngest_host_replace` job into the loader's flip-read input so it reads the Tier-B copy, and drop both step-level repo-secret bindings" | Phase 2 | mapped |
| 2 | "Remove `github_actions_secret.doppler_token_inngest_flip_read` so the merge apply deletes the repo secret." | Phase 3, G4 to G6 | mapped |
| 3 | "Check how the destroy is reached given the workflow's -target list" | Reconciliation rows 1 to 3, Phase 7 | mapped |
| 4 | "Close or reject, each with a reason, every P3 finding in the 2026-12-17 list." | P3 dispositions | mapped |
| 5 | "Finding A6 needs the reader set of soleur-infra-privileged/prd confirmed before the repo secret goes; plan how to confirm it from code and names only." | G3, A6 method | mapped |
| 6 | "Settle whether ADR-241 and other records need an amendment." | Architecture Decision, Phase 4 | mapped |
| 7 | "plan the merge as an owner-gated step with a typed go that names the exact command. State the rollback." | G5, Rollback | mapped |
| 8 | "plan it as an explicit pre-merge gate, never as done" | G1, G2 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Phases 1 to 3 | "Opt the `inngest_host_replace` job into the loader's flip-read input" | asked |
| Relay sentences and tests | "Close or reject, each with a reason, every P3 finding" | asked |
| Runbooks, ADR-282, C4 | "ADR-241 and other records" | asked |
| Rehearsal (G7) | none | inferred: nothing else proves delivery before a real replace; owner-gated and optional |
| `[ack-destroy]` commit and queue read | none | inferred: without them the merge apply refuses, and later infra merges fail |

### Split Assessment

- Subsystems touched: 4 (`.github`, `apps/web-platform/infra`, `tests` plus `plugins/soleur/test`, `knowledge-base`)
- Planned files: 15 | Estimated changed lines: about 600, over half of it tests and records
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. The opt-in, the pins that describe it and the delete must land together, or a required check is red. The one safe split is already taken (Phase 7).

## Non-Goals

- Arm-token removal and revoke (#12158 steps 4 and 5). Token rotation and the state path (#14331).
- Any host replace, `op=resume` or `op=rollback`. #14448 and #14449.
- Adding the loader to any apply workflow's `on.push.paths`.
- Refactoring the loader's withheld names (#14335) or isolating the project further (#13790).

## Acceptance Criteria

### Pre-merge (PR)

- [x] `inngest_host_replace` sets `inngest-flip-read-token: true` on its one loader step, and `git grep -niE 'secrets(\.|\[[^]]*)doppler_token_inngest_flip_read' -- .github` prints nothing.
- [x] `git grep -n 'resource "github_actions_secret" "doppler_token_inngest_flip_read"' -- apps` prints nothing; the token resource and the output remain.
- [x] Job `apply` still has the bare `-target=github_actions_secret.doppler_token_inngest_flip_read`, and `INTENDED_DESTROYS` names the address.
- [x] Every row of both mutation matrices has a named mutant or a recorded live-tree red. Each suite was red before the code change for the reason Phase 1 names; Guard 2 rows 4 to 6 were seen red afterwards.
- [ ] The four edited suites pass, and so do the loader suite and `inngest-replace-preflight.test.sh`; CI's required `test` check is green on the pushed head.
- [x] `git diff origin/main -- .github/actions/infra-credentials/action.yml` changes only the input description.
- [ ] All 30 P3 IDs have a disposition on #12158; #14335 and #14331 carry their one-line notes.
- [x] No line inside the `-target` list is a comment: `actionlint` or ShellCheck reports no SC2215 on the workflow.
- [x] ADR-241 and ADR-282 entries are appended with no status change; `model.likec4.json` is regenerated.
- [x] No runbook, relay, Terraform or ADR sentence still says the consumer reads the repo secret, except dated history.
- [x] The revert was simulated: in a scratch worktree, `git revert --no-commit` of this branch's commits, then the four suites pass.
- [ ] G1 to G4 are recorded on #12158 for the head SHA named in the go, and G2 is not expired or void at landing.
- [ ] G5: the owner typed the exact merge command. G6 was read immediately before it ran.

### Post-merge

- [ ] The merge apply logged `Plan: 0 to add, 0 to change, 1 to destroy` and `1 destroyed`, and the repo secret list no longer shows the name.
- [ ] The rehearsal passed, or the owner's decline is recorded on #12158.
- [ ] The follow-up PR (Phase 7) is open or merged. #12158, #9927 and #10390 stay open.

## Domain Review

**Domains relevant:** Engineering, Product

### Engineering
**Status:** reviewed
**Assessment:** CTO ruled the P3 findings, both guards, the gates, the repair order and the record forms on 2026-12-22 (see
`decision-challenges.md`). terraform-architect confirmed the destroy path against run 49559314961 (`0/0/1`, `1 destroyed`) and found
the comment-in-list defect. architecture-strategist confirmed the wiring. security-sentinel found the two gaps in Guard 1.

### Product
**Status:** reviewed
**Assessment:** CPO signed off with four text conditions, all applied. No user-facing surface changes, so there is no UX gate.

### GDPR gate
Trigger (b): the declared threshold is single-user incident. Assessed inline by the planner, not by a separate `gdpr-gate` run: no new
processing, recipient or category of data; one access path to a credential is removed. No register change. The review phase runs the gate on the diff.

## Test Scenarios

- Given the opted-in job and a seeded copy, when a rehearsal runs, then the loader reports `delivered` and the preflight reads the flag.
- Given the job is opted in and the key is missing, when it is dispatched, then the loader stops with `inngest_flip_read_token_absent` before any Terraform step.
- Given a revoked copy, when it is dispatched, then the preflight stops with "names list exit" and no destroy happens.
- Given the merge commit lacks the ack line, when the apply runs, then it refuses and the secret stays live.
- Given a later infra merge after the delete, when its apply runs with the leftover `-target` line, then it plans no change for that address.

## Dependencies & Risks

| Risk | Mitigation |
|---|---|
| The seeded copy is unequal or unusable | G2 before the merge; G7 after it. Failure stops before any destroy of the host |
| The ack covers another delete | G4 evidence, G6 queue read, and the exact plan line in Phase 6 |
| The apply is superseded | G6; Rollback section, last paragraph |
| A host is lost between the merge and G7 | Gone from Hetzner: `apply_target=inngest-host`, which does not read this token, then `op=resume`. Broken but present: the preflight fails closed; relay re-run or revert. The owner may prefer to run G7 straight after the apply |
| The Tier-B key is deleted during an incident, following the old runbook | Runbook removal order and relay remedies say the host replace is blocked until the re-seed |
| #14356: the seed-to-PR-2 window | Started 2026-12-22T21:09:20Z, closes at the logged destroy. Until the merge, if this PR stalls, the recorded advice is to delete the Tier-B key; the date is the owner's to set. After the merge that advice no longer applies, because deleting the key blocks the host replace |
| #14331 says it lands before the next Inngest host replace | Ask the owner for its priority and date together with G5. The CPO recommends p1, dated near the arm-token work. The answer does not block this merge |
| A script or a run-time-built name overwrites the token between loader and reader | Accepted residual, written in the suite header. An empty value fails closed |

## Sharp Edges

- Run `verify` before a rehearsal, not after: it skips `delivered` runs and may then report `inconclusive`.
- `verify` is not proof that the token works, only that two copies match. The rehearsal is the proof.
- Do not re-run a Tier-B run whose head is before PR 1 (until about 2027-01-17).
- Editing the relay voids old plan digests. It does not affect `verify` run from the seed worktree.
- The PR's untargeted plan job also lists standing drift. Compare it with `main`'s and count only what this branch adds.
- `.claude/hooks/pre-merge-rebase.sh` can merge `main` and push when the merge command runs. That makes a new head, which `--match-head-commit` refuses; go back to G4.
- Archiving the plan and spec changes the head SHA, so do it before the ack commit and before asking for the go.
