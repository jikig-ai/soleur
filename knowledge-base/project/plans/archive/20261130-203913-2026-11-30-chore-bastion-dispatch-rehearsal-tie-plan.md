---
title: "chore(bastion): tie the real dispatch to its plan_only rehearsal on both routes"
type: chore
date: 2026-11-30
slug: bastion-dispatch-rehearsal-tie
branch: feat-one-shot-12942-bastion-dispatch-rehearsal
issue: 12942
closes: 12942
priority: p3
domain: engineering
lane: single-domain
brand_survival_threshold: none
requires_cpo_signoff: false
---

# chore(bastion): tie the real dispatch to its plan_only rehearsal on both routes

## Enhancement Summary

**Deepened on:** 2026-11-30. **Agents:** CTO (rulings, twice), kieran-rails-reviewer (cross-suite correctness),
code-simplicity-reviewer, security-sentinel (bypass and negative claims). Fan-out kept to four by instruction.

1. Re-run hole closed: attempt 2 of a real run is refused (ruling F).
2. The create callee gets the closing rows replace already has; four concrete edits stayed green without them.
3. Parsed identity added, because a decoy block scalar defeats text slicing (reproduced by the security seat).
4. Existing rows that would break or go vacuous are named (V rows, m7, E1, H-green, seven needles, Q-R6, X22).
5. Three claims corrected: the runner does print step `env:`; the refusal comes after the approval; the recovery
   printers' advice goes stale (#13196).

## Overview

The bastion is live since 2026-11-28 (run 46196464336). The replace route destroys first, so it carries the risk; the
birth route is a rebuild-from-absent path. Today nothing compares the commit a `plan_only` run printed with the commit a
real run applies, and nothing in either run boots the template first.

After this PR, on both routes:

1. A real run is refused, before any plan, unless `confirm` is `<TOKEN>@<sha>`, `<sha>` equals the run's own
   `github.sha`, and it is the run's first attempt. A forgotten `plan_only=true` is refused too, because the bare token
   is now the rehearsal's token only. This refusal comes after the approval and the credential load (ruling B).
2. The run first boots the bastion template under real cloud-init on a credential-free hosted runner, and the apply job
   (its owner approval included) starts only if that job succeeded.
3. The `plan_only` summary states the limits and prints the exact `confirm` value for the real run.

The caller `apply-web-platform-infra.yml` is not edited, so the byte ceiling, the dispatch-input count, the apply push
path and the 12931 freeze are not involved.

## Property List

- **P1** A real run on a commit other than the one named in `confirm` plans and applies nothing.
- **P2** A real run with the bare token (a forgotten `plan_only`) plans and applies nothing.
- **P2b** A re-run (attempt 2 or later) of a real run plans and applies nothing: it would keep the old commit and the old
  rehearsal result.
- **P3** No approval is requested, and no credential is loaded, unless the first-boot rehearsal of the same commit passed
  in the same run.
- **P4** The rehearsal job on both routes keeps the posture the canonical job is held to (read-only, no secret, no
  `CI`/`BRH_*` key, one bare invocation, no `if:` or `needs:`).
- **P5** The owner reads the limits and the exact real-run value before the real run's approval.
- **P6** The birth's plan flags cannot gain `-refresh=false` unnoticed.

## Cut List (ruled; see decision-challenges.md)

| Mechanism | Why cut |
|---|---|
| New dispatch input `expected_sha` in the caller | `confirm` already reaches both callees unparsed; 968 bytes of slack; frozen path; #8385 |
| Pre-approval disclosure job | the `plan_only` summary is read before the real run, and the SHA tie makes it the right one |
| `always()` gate job that names the rehearsal result | plain `needs:` refuses before approval; the suite annotates every red exit |
| Check-run or run lookup | Q26 |
| Birth: live firewall re-read before the apply | no server exists on a birth; the refreshed plan grades the firewall |
| Birth: umask, plan mask, plan delete | hosted ephemeral runner, no upload step, step list pinned |
| `STOCK_PREFLIGHT_EU_LOCATIONS` test guard | it feeds advisory text only and cannot change the verdict |
| Birth gate: refuse an attachment `no-op` | separate PR after step 6 (frozen path; unreachable while `bastion.tf` has no `ignore_changes` on it): #13196 |
| `AWS_*` fallback reads that print doppler stderr | separate issue for the class (72 reads in 12 workflows, 28 with no stderr redirect): #13197 |

## Research Insights

**Premise Validation.** #12942 is open. Both callees exist on `origin/main` e93b86b1ae. The birth run is done (runbook
`bastion-host.md`, "State"). #12879 merged as #13111. Collision check: only our own draft PR 13189 names #12942. Open
PRs 13168 and 13154 edit the same callees. No ADR rejects carrying the SHA in `confirm`.

**Measured on e93b86b1ae.**

- Caller 487,032 bytes; per-file ceiling 488,000 (`workflow-file-size.test.ts`); 10 dispatch inputs. PR 13154 adds 56 bytes.
- The caller passes `confirm` through unparsed to both callees. Consumers of the literal: the two validate steps, their
  tests, the runbook, and two recovery printers in `scripts/lib/bastion-boot-verify.sh`, which always print
  `plan_only=true` with the bare token (the command stays valid; the trailing "re-run without `plan_only`" advice does
  not, and moves to #13196).
- The rehearsal job takes 2m02s to 2m39s in `infra-validation.yml` (ceiling 18 min).
- Both apply jobs carry `environment: web-platform-infra-apply`, so a step-level refusal runs after the approval and a
  `needs:` refusal before it. `terraform-target-parity.test.ts` refuses a job-level `if:` on the replace job (Q-R6).
- `test-infra-suite-registration.sh` slices only `infra-validation.yml`, requires the suite stem on exactly one
  comment-stripped workflow line, and runs on every PR (`pr-quality-guards.yml` -> `run-all.sh`).
- Its workflow-env allowlist is `TERRAFORM_VERSION TF_VAR_terraform_version`; both callees also declare `INFRA_DIR`.
- `test-bastion-host-replace-workflow.sh` pins one job and a closed job-key set for the replace callee (S9), the step list
  of the create callee (S10), and exact case counts (`MIN_CHECKS=227`, `MIN_MUT=201`). Its `BASE_CTX` has
  `inputs.plan_only=false` with the bare token, so every scenario's `confirm` moves to the `@sha` form.
- `main` takes about 12 merges a day, so a refusal for a moved `main` is occasional and cheap.

**Learnings applied.** `2026-11-19-a-reusable-workflow-hides-its-steps-from-every-suite-that-reads-the-caller.md` (check
every suite that reads a callee's jobs: census, kernel-currency, observability, parity, stock coverage).

**Connectivity checklist:** no connectivity symptom is in scope; "firewall" appears only as a cut gate item.

## Design

### Confirm contract (both callees, the existing validate step)

`env:` gains `PLAN_ONLY: ${{ inputs.plan_only }}`, `COMMIT_SHA: ${{ github.sha }}` and
`RUN_ATTEMPT: ${{ github.run_attempt }}` (step env, not `$GITHUB_*`: the replace suite's `RUNNER_ENV` set is closed). The
exact text `[[ "$CONFIRM_RAW" != "REPLACE-bastion" ]]` stays exactly once, so parity is untouched:

```bash
if [[ "$PLAN_ONLY" == true ]]; then
  if [[ "$CONFIRM_RAW" != "REPLACE-bastion" ]]; then
    : existing error line, unchanged; exit 1
  fi
elif [[ "$CONFIRM_RAW" != "REPLACE-bastion@${COMMIT_SHA}" ]]; then
  echo "::error::a real run needs confirm=REPLACE-bastion@<sha> with the commit its plan_only run printed, and that commit must be this run's commit. Either plan_only=true was forgotten or main moved since the rehearsal: rehearse again and copy the value from its summary (the value given is not echoed). Nothing was planned or destroyed."
  exit 1
elif [[ "$RUN_ATTEMPT" != 1 ]]; then
  echo "::error::a real run is refused on a re-run (its rehearsal result and commit are the first attempt's): rehearse again and dispatch. Nothing was planned or destroyed."
  exit 1
fi
```

The birth is the same with `BIRTH-bastion` and "Nothing was planned or created." Any `PLAN_ONLY` value but `true` is a
real run. The step's messages never echo `confirm`. (The runner prints every step's `env:`, so the value and the SHA are
visible in the log; that is not a control.) The comparison's right side stays quoted.

### Rehearsal job (both callees, placed after the apply job)

`bastion-boot-rehearsal`, byte-identical (comment-stripped) to the canonical job in `infra-validation.yml` minus its
`needs:` and `if:`. The apply job gains `needs: [bastion-boot-rehearsal]`, placed immediately AFTER its `runs-on:` line
(mutant Q-R6 needs the `bastion_host_replace:` and `runs-on:` lines adjacent), and no `if:`. It runs on `plan_only` too. GitHub
starts a job with an environment only after its `needs` succeeded; that ordering inside a reusable workflow is expected
from the docs and confirmed at the first owner-authorized `plan_only` run.
"After" keeps every mutant keyed on `jobs:\n  bastion_host_replace:` and every awk slicer working.

### Rehearsal summary (P5)

- Replace: in `plan_summary`, inside the existing `plan_only` + `success` branch; the line's "(dispatch the plan_only run
  and the real run at the same commit)" hint becomes "(a real run must name this commit in `confirm`)".
- Birth: in "Plan-only stop (rehearsal)" (`env: COMMIT_SHA`).
- Text: the real-run value `<TOKEN>@<sha>`; the approver is the owner, so the approval is not two-party; a green run is
  not monitoring (pointer to the runbook, no heartbeat claim: PR 13154 owns that wording); replace only: the old server
  and its disk are gone before the new one is proven. The prose avoids the words the S9 tripwire lists (`env`, `type`,
  `find`, `git`, `terraform`, ...).

## Files to Edit

| File | Change |
|---|---|
| `.github/workflows/bastion-host-replace.yml` | validate step, `needs:`, rehearsal job, `plan_summary` text, `confirm` input description, header dispatch lines |
| `.github/workflows/bastion-host-create.yml` | validate step, `needs:`, rehearsal job, plan-only stop text, `confirm` input description, header dispatch line |
| `.github/workflows/infra-validation.yml` | comment only: the stale "#12942 will gate" and "only CI invocation" lines |
| `.github/scripts/test/test-infra-suite-registration.sh` | posture arm: closed list of the two callees (Guard 1) |
| `.github/scripts/test/test-infra-suite-registration-mutations.sh` | callee mutation rows; `MIN_ASSERTS` |
| `tests/scripts/test-bastion-host-replace-workflow.sh` | S9/S10 job rows, executed confirm rows for both callees, plan-flag row, mutations, exact counts |
| `knowledge-base/engineering/operations/runbooks/bastion-host.md` | Birth and Replacing sections (see Phase 4) |
| `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md` | dated addendum |

## Files to Create

None (plan, tasks and decision records aside).

## Implementation Phases

### Phase 0 - Preconditions

- 0.1 `git fetch`; rebase on `origin/main`; if 13168 or 13154 merged, rebase onto them first (see Overlap).
- 0.2 Read the newest #12931 comments; record whether step 6 is green.

### Phase 1 - Tests first (RED)

`tests/scripts/test-bastion-host-replace-workflow.sh`:

- 1.1 S9 (replace): job list exactly `["bastion_host_replace", "bastion-boot-rehearsal"]`; `JOB_KEYS` gains `needs`;
  `needs` exactly `["bastion-boot-rehearsal"]`; `STEP_ENV["validate"]` gains `COMMIT_SHA PLAN_ONLY RUN_ATTEMPT`;
  `S8-no-runner-temp-expression` scoped to the apply job. Rename `S9-one-job-closed-top-level` to
  `S9-jobs-closed-top-level` in every row that names it.
- 1.2 S10 (create), the one closing pass the create callee lacks: the same `TOP_KEYS`, exact `WF_ENV` values, job list,
  `JOB_KEYS` and `needs`; `S10-create-step-shape` (every step minus `name` and `run` equals a literal list of `if`, `env`,
  `with`, `shell`, `working-directory`); `S10-create-lines-closed` (the plan step's one `terraform plan` logical line,
  whitespace-collapsed, equals the exact expected line).
- 1.3 Both callees: the parsed rehearsal job equals the parsed canonical job in `infra-validation.yml` minus
  `needs`/`if`.
- 1.4 Executed confirm rows per Guard 3, on both callees (create's validate step through `XSTEPS`). `BASE_CTX` gains
  `github.run_attempt=1` and `inputs.confirm` becomes the `@sha` form. `V-confirm-refused`, `V-birth-token-refused` and
  `V-confirm-never-echoed` run with `@inputs.plan_only=true`, so mutants m7, E1 and the echo mutant still bite; LP sets
  `lctx[inputs.confirm]` to the bare token; add a real-run never-echoed row and an echo mutant on the `elif` message.
- 1.5 Anchor the mutators that now match twice to the apply job: X22, the job-level `env:` row and the checkout-ref row
  (four step-specific rows were not probed). X23 adds a third job.

### Phase 2 - Workflows (GREEN)

- 2.1 Both validate steps. 2.2 Both `needs:` and rehearsal jobs. 2.3 Both rehearsal summaries. 2.4 `confirm` descriptions,
  headers and the `infra-validation.yml` comment.

### Phase 3 - Registration gate

- 3.1 `slice_job` gains a file argument. `DED_CALLEES` is a literal list of the two workflow paths; the stem-mention
  arm derives its expected files from it (canonical plus each callee, exactly one line each, zero elsewhere), so an
  emptied list makes both callees unexpected. For each callee: the slice, as a `$(...)` capture with trailing comments
  stripped, equals the canonical capture; `needs:`/`if:` are removed from the CANONICAL side only; a missing file or job
  is red.
- 3.2 `test-infra-suite-registration-mutations.sh`: pristine, restore and landed helpers for each callee; the needles of
  G12, G13, H17-H21 and H22 ("is mentioned on 2") follow the new counts; the "H-green the run step written as its step's
  first key" row applies its edit to all three files; new rows per Guard 1.
- 3.3 Re-measure `MIN_ASSERTS`, `MIN_CHECKS`, `MIN_MUT` from the green run.

### Phase 4 - Docs

- 4.1 `bastion-host.md`: route bullets (bare token for `plan_only`, `@sha` for real); replace the "Pre-birth boot
  evidence" interim dispatch with one paragraph (the run carries the rehearsal and refuses before approval; a red one is
  read from its log with the existing grep; the kept work dir artifact); step 2 of Birth and step 3 of Replacing (copy
  the value from the rehearsal summary; a moved `main` means rehearse again); the hold-time line (the rehearsal adds
  about 2.5 minutes, at most 18, to the time the shared group is held, and the approval is requested only after it);
  three rows in the refusal table (`confirm` on a real run; a re-run; rehearsal red or cancelled: no approval is
  requested, nothing was planned); one line that the recovery printer's "re-run without `plan_only`" advice means the
  `@sha` form (the text itself is fixed by #13196).
- 4.2 ADR-327: append an addendum dated 2026-11-30 (Q26 item 2 amended to plain `needs:`; the confirm contract; the cut
  items and where they went). Do not edit the 2026-11-20 and 2026-11-28 addenda.

### Phase 5 - Verify and ship

- 5.1 Targeted tests only (AC5). 5.2 Workflow linters (AC6). 5.3 The freeze gate (AC4).
- 5.4 Rebase on `origin/main`, push; re-read #12931 immediately before arming the merge.
- 5.5 Post one line on #12931 naming this PR and its files (the callees are named by step 6's workflow list).

## Freeze and Merge Timing

Step 6's second `git log` path list (runbook `cloudflare-account-migration.md`, Phase 3 step 6) is:
`apps/web-platform/infra`, `.github/workflows/apply-web-platform-infra.yml`, `.github/actions`, `tests/scripts/lib`,
`scripts/lib`, `scripts/check-cloudflare-token-drift.sh`, `scripts/tunnel-connector-census.sh`. The first lists
`apps/web-platform/infra`.

| Edited path | On a step 6 list | On an apply push path |
|---|---|---|
| `.github/workflows/bastion-host-{create,replace}.yml` | no | no |
| `.github/workflows/infra-validation.yml` | no | no |
| `.github/scripts/test/*` | no | no |
| `tests/scripts/test-bastion-host-replace-workflow.sh` | no (the list names `tests/scripts/lib` only) | no |
| `knowledge-base/**` | no | no |
| `scripts/lib/test-relevance-paths.sh` (ruling K) | **yes** (`scripts/lib`, second list) | no |
| `scripts/lint-orphan-consumed-workflows.txt`, `.claude/hooks/grep-q-pipe-guard.test.sh`, `tests/scripts/test-bastion-host-birth-gate.sh` | no | no |

> **Superseded 2026-11-30 (ruling K):** CI's orphan-suite lint forces `scripts/lib/test-relevance-paths.sh`, which is on
> the second step 6 list. The PR carries that one edit and is HELD (draft, unarmed) until step 6 is recorded green on
> #12931. No skip token: no apply push path is touched. This replaces "no HOLD" and condition 1 below.

**Ruled by CTO agent, 2026-11-30:** no HOLD and no skip token; a normal merge. Three conditions:

1. AC4 prints nothing before the enqueue. If any suite forces an edit on a listed path, that edit waits for step 6 green;
   this PR is not widened. `scripts/lib/test-affected-paths.sh` needs no edit (both callees are already listed for the
   workflow suite).
2. Step 6 also lists the runs of every workflow that names the shared group. Both callees do, in comments; each has zero
   runs today. A `workflow_call`-only file creates no push run, but an INVALID file would create a failed one and stop
   step 6, so `actionlint` must pass on both before the enqueue.
3. `plugins/soleur/**` is not edited (it would start a release run).

The standing constraint "an infra PR carries `[skip-web-platform-apply]`" does not apply, because no apply push path is
touched. If a later edit adds one, the token goes alone on its own line in the PR body and squash body, and the merge
holds until step 6 is recorded green on #12931.

## Overlap with open PRs

- **13168** (hunks: the `issues: write` comment, the boot-verify comment, the summary env and `COMMENT_RESULT` case) and
  **13154** (the cancel comment, the "A green run means" line) share no hunk with the edits here in either callee.
- `tests/scripts/test-bastion-host-replace-workflow.sh`: 13168 edits `STEP_ENV["summary"]`, `BASE_CTX`, `structural()` and
  the exact counts. The counts conflict by construction; whoever merges second re-measures them.
- Runbook and ADR-327: both PRs add text elsewhere in the same files. 13154's own real-dispatch text must move to the
  `@sha` form on its rebase (note it on 13154's issue #13113, not on its branch).
- Both touch `scripts/lib` (and 13154 the infra root), so both wait for step 6; this PR is expected to merge first. Their
  branches and 13006's are never touched from here.

## Open Code-Review Overlap

3 open code-review issues name `infra-validation.yml` (#8735, #8487, #7942). **Acknowledge:** the edit there is a
comment; none of them concerns the rehearsal job. No issue names the other files.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. The bastion has no consumers until #12867; a broken
  route refuses to rebuild a host nobody dials.
- **If this leaks, the user's data is exposed via:** no path. The added job has no bound secret (GitHub still mints its read-only
  token, as in the canonical job), and the step's messages never echo the confirm text.
- **Brand-survival threshold:** none
- **Threshold decision (challengeable):** none rather than single-user incident, because the host holds no user data and
  serves no user traffic.
- threshold: none, reason: the one sensitive path touched (`infra-validation.yml`) is a comment edit, and the bastion
  serves no user.

## Observability

```yaml
liveness_signal:
  what: the bastion-boot-rehearsal job's conclusion in the dispatch run, and the apply job starting only after it
  cadence: per dispatch
  alert_target: the dispatching agent's armed watch on the run (hr-dispatch-async-must-arm-watch)
  configured_in: .github/workflows/bastion-host-replace.yml and .github/workflows/bastion-host-create.yml

error_reporting:
  destination: GitHub Actions annotations on the run (layer 3, CI); no runtime code is added
  fail_loud: "::error title=bastion-boot-rehearsal:: per failed row; ::error:: from the validate step on a confirm refusal"

failure_modes:
  - mode: the rehearsal fails
    detection: the run is red, the suite's ::error rows name the stage, the work dir is kept as an artifact
    alert_route: the armed watch on the run
  - mode: the rehearsal times out or is cancelled
    detection: GitHub's own annotation; the apply job is skipped and the run is not green
    alert_route: the armed watch on the run
  - mode: main moved since the rehearsal, or plan_only was forgotten
    detection: the validate step's ::error:: line, before any plan
    alert_route: the armed watch on the run

logs:
  where: the Actions run log and its step summary; artifact bastion-boot-rehearsal-workdir on failure
  retention: 14 days for the artifact, the repository default for logs

discoverability_test:
  command: grep -c "needs. .bastion-boot-rehearsal." .github/workflows/bastion-host-create.yml .github/workflows/bastion-host-replace.yml
  expected_output: ".github/workflows/bastion-host-create.yml:1"
```

## Architecture Decision (ADR/C4)

- **ADR:** amend ADR-327 by a dated addendum (Phase 4.2). No new ADR.
- **C4:** no edit. Checked `model.c4`, `views.c4`, `spec.c4`: the actors and systems involved (the owner, `github`,
  `bastion`, Hetzner, Sentry) and the edges `github -> bastion` and `bastion -> sentry` are modeled; no relationship,
  store, vendor or access path changes, and no workflow or monitor is added. The edge's `confirm=` words name the token,
  which is unchanged; the `@sha` suffix is a dispatch detail the runbook owns (PR 13154 rewrites that element).
  `bash plugins/soleur/test/c4-count-parity.test.sh` stays green (AC5).

## Guard Contract

### Guard 1 — callee rehearsal posture (registration gate)

**Property.** The first-boot suite runs only in the canonical job and in jobs textually identical to it in the two named
callees, each with no `if:` and no `needs:`.

**Assembly.** Every comment-stripped line of `.github/workflows/**` and `.github/actions/**` that holds the suite stem
(expected files derived from `DED_CALLEES`); for each member of that list, the `bastion-boot-rehearsal` slice against the
canonical slice. The canonical job is already held to `DED_SHAPE_AWK`, so identity inherits it. Parsed identity, workflow
env values and top-level keys belong to Guard 2 (ruling H).

**Mutation matrix.**

| Mutation | Must go RED because |
|---|---|
| one byte of a callee job drifts (its `permissions:` value) | not identical to the canonical job |
| `if:` added to a callee job | a skipped rehearsal would not read as failed |
| `needs:` added to a callee job | it could be skipped through another job |
| the rehearsal job removed from the SECOND callee only | the check must not stop at the first compliant member |
| `DED_CALLEES` emptied in the sandboxed gate (its own dispatch) | both callees become unexpected mentions |

Existing rows G12 and H17-H22 keep covering a mention elsewhere. Harness: the unmutated sandbox is GREEN; must-PASS
non-canonical input: a comment line added inside one callee job, and the H-green row applied to all three files.
**Anchor:** the canonical job sits in another file; weakening both also needs `DED_SHAPE_AWK` edited.

### Guard 2 — the apply job cannot start without it (workflow suite, parsed YAML)

**Property.** In both callees the apply job starts only after a job equal to the canonical rehearsal succeeded, and
nothing outside the pinned shape can change what its steps run.

**Assembly.** The parsed document of each callee: top-level keys, workflow env values, the `jobs` map, the apply job's
key set and `needs`, the rehearsal job against the parsed canonical job, and every create step's non-body keys (replace
already has its S3/S9 equivalents).

**Mutation matrix.**

| Mutation | Must go RED because |
|---|---|
| `needs:` deleted, replace and create (two rows) | the approval would not wait |
| `if: always()` on the create apply job | overrides the default `success()` (replace: S1) |
| a third job in create (replace: X23) | the job list is closed |
| a top-level `name: \|` block scalar holding the canonical text, the real job quoted and running `true` | parsed identity, which text slicing cannot see |
| create: checkout `with: ref:` added | P1, another commit |
| create: `if: inputs.plan_only == true`, or `shell: true {0}`, on validate (two rows) | the refusal would not run |
| create: `TF_CLI_ARGS_plan: -refresh=false` in the plan step env | P6 with the line unchanged |
| create: `-refresh=false` on the plan line | P6 |
| create: the apply step's `if: inputs.plan_only != true` removed | a rehearsal would apply |
| create: `INFRA_DIR` bound to a secret in the workflow env | exact env values |

Harness: the suite's control, exact-count and `smut` rows; the create row ids must appear in the control output.
Must-PASS: the live files.

### Guard 3 — the SHA tie (workflow suite, executed)

**Property.** The validate step exits 0 only for `plan_only=true` with the bare token, or a first-attempt real run with
`<TOKEN>@<this run's SHA>`.

**Assembly.** The one validate step of each callee, executed with its own parsed env; it precedes every plan step
(`STEP_LIST`, `CREATE_STEP_LIST`, which already red on a reorder).

**Mutation matrix.**

| Input or mutation, per callee | Expected |
|---|---|
| real, bare token | refused |
| real, `@` a SHA that differs only in its last character | refused |
| real, `@` this SHA truncated to 39 | refused |
| real, `TOKEN@` with a normal SHA | refused |
| real, the right value on the last line of a multi-line `confirm` | refused, nothing echoed |
| real, right value, `run_attempt` 2 | refused |
| real, `@` this SHA, attempt 1 | must PASS |
| `plan_only=true`, bare token, attempt 1 and attempt 2 | must PASS |
| mutation: the `elif` becomes `!= "REPLACE-bastion@"*` | the "last character" row goes RED |
| mutation: the `elif` becomes `!= "REPLACE-bastion"` | the "real, bare token" row goes RED |
| mutation: the attempt arm neutered | the "run_attempt 2" row goes RED |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "expected_sha on both callees" [brief] | Confirm contract, Guard 3 | mapped |
| 2 | "a bastion-boot-rehearsal job in needs: on both" [brief] | Rehearsal job, Guard 2 | mapped |
| 3 | "pre-approval disclosure" [brief] | Rehearsal summary | mapped |
| 4 | "extend the job-posture arm in .github/scripts/test/test-infra-suite-registration.sh" [brief] | Guard 1 | mapped |
| 5 | "refuses anything but success" [brief] | Guard 2 (plain `needs:`, ruling B) | mapped |
| 6 | "the birth gate attachment no-op" [brief] | none | descoped — justification: CTO D1, frozen path, follow-up #13196 |
| 7 | "-refresh=false + live firewall re-read" [brief] | Guard 2 row (first half) | mapped (second half cut, CTO D2) |
| 8 | "umask+plan mask+delete" [brief] | none | descoped — justification: CTO D3 |
| 9 | "stock-preflight EU-locations test guard" [brief] | none | descoped — justification: CTO D4, no verdict effect |
| 10 | "AWS doppler stderr" [brief] | none | descoped — justification: CTO D5, class issue #13197 |
| 11 | "the plan must name which of its edited paths are on that list and what merge timing that implies" [brief] | Freeze and Merge Timing | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| both callees, both test files, the workflow suite | asks 1–5, 7 | asked |
| `bastion-host.md` | "Until this lands, the bastion runbook's \"Pre-birth boot evidence\" step is the gate." [issue] | asked |
| `infra-validation.yml` comment | — | inferred — justification: the comment says #12942 will do this; it becomes false |
| ADR-327 addendum | — | inferred — justification: the 2026-11-20 addendum promises this mechanism and Q26 item 2 is amended |

### Split Assessment

- Subsystems touched: 3 — `.github`, `tests`, `knowledge-base`
- Planned files: 8 | Estimated changed lines: 600
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [x] AC1 Guards 1 to 3: every row passes and every mutation is RED, on both callees (the suites of AC5).
- [x] AC2 A `plan_only` summary prints `<TOKEN>@<sha>` and the limits; executed on the replace `plan_summary` and the create plan-only step.
- [x] AC3 `bastion-host.md` no longer tells the reader to dispatch `infra-validation.yml` as birth evidence, and every real-dispatch command or step in it uses the `@sha` form; ADR-327 has the 2026-11-30 addendum; no earlier addendum is edited.
- [x] AC4 `git diff --name-only origin/main...HEAD -- apps/web-platform/infra .github/workflows/apply-web-platform-infra.yml .github/actions tests/scripts/lib scripts/lib scripts/check-cloudflare-token-drift.sh scripts/tunnel-connector-census.sh plugins/soleur` prints only `scripts/lib/test-relevance-paths.sh`, and the merge is held until step 6 is recorded green on #12931 (ruling K; was: prints nothing).
- [x] AC5 These pass, one at a time (never the full suite): `.github/scripts/test/test-infra-suite-registration.sh` and its `-mutations.sh`; `tests/scripts/test-bastion-host-replace-workflow.sh`, `test-bastion-host-birth-gate.sh`, `test-bastion-boot-verify.sh`, `test-infra-privileged-tier-census.sh`, `test-cf-account-migration-scope.sh`; `apps/web-platform/infra/kernel-currency.test.sh`, `soleur-host-bootstrap-observability.test.sh` and `BRH_STATIC_ONLY=1 bash apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh` (its rows grep both callees); `bun test` of `terraform-target-parity`, `stock-preflight-coverage`, `workflow-file-size`; the two `fixture-*-assert` baseline suites; `plugins/soleur/test/c4-count-parity.test.sh`.
- [x] AC6 `actionlint` on the two callees, the caller and `infra-validation.yml`; `scripts/lint-workflow-step-env-refs.py` and `.github/scripts/check-workflow-duplicate-keys.py`.
- [x] AC7 No `workflow_dispatch` was issued. The PR body says `Closes #12942`, names #13196 and #13197, and uses `Ref` for #12008 and #9421 if it names them.

## Follow-ups (filed)

- #13196 (blocked by #12931): birth gate attachment `no-op` (D1), the two recovery texts and the caller description (I),
  the affected-paths entry (H).
- #13197: the `AWS_*` fallback reads' stderr (D5).

## Domain Review

**Domains relevant:** none beyond engineering

Engineering (CTO) ruled the re-scope; see `specs/feat-one-shot-12942-bastion-dispatch-rehearsal/decision-challenges.md`.
No product, legal, marketing, sales, finance, support or operations implication: no user surface, no data, no spend.

## Test Scenarios

Guards 1 to 3 are the scenarios. The suite is the only executor before merge: the routes themselves are exercised only
by an owner-authorized dispatch.

## Risks

- **A bug in the callee locks the recovery route.** Bounded by `actionlint`, the strict YAML check in
  `pr-quality-guards.yml`, and the executed validate rows. The fix is a normal PR.
- **The rehearsal depends on the live Ubuntu archive and Docker Hub.** If either is unavailable, a replace now cannot proceed. Ruled
  acceptable: the replace destroys first, and the replacement boot needs the same archive. (Corrected 2026-11-30,
  review: Docker Hub, the harness and the fixture's tighter apt budget are further ways to go red. No bypass: ruling J.)
- **Anyone can type HEAD without rehearsing.** The owner's typed go and the environment approval cover it (CTO dissent
  recorded).
- **The recovery printers still say "re-run without `plan_only`"** until #13196. The old form is refused before any plan,
  with a message that names the new one; the cost is a wasted approval during a recovery (CTO dissent recorded).
- **A flaky real run costs a fresh dispatch and go** (ruling F).

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty or a placeholder fails `deepen-plan` Phase 4.6.
- The suite stem may appear on one comment-stripped line per listed file: never put it in an `::error::` text or step name.
- `MIN_CHECKS` and `MIN_MUT` are exact; re-measure, never estimate.
- `plugins/soleur/test/fixture-relative-assert.baseline.txt` pins 7 sites for the workflow suite and
  `fixture-dir-operand-assert.baseline.txt` 9 for the mutations suite. Add no new unresolvable redirect, `cp`, `rm` or
  `git -C` site: write under `$WORK`/`$SB` inline, or a `plugins/soleur` edit (forbidden here) is forced.
- `kernel-currency.test.sh` reads each apply job's `timeout-minutes` by job name and stops at the next `[a-z_]+` job; the
  hyphenated rehearsal job sits after it, so the budgets (60, 61) stay readable.
