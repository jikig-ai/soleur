---
title: "feat(factory-runner): rotate the runner's Cloudflare Access service token in place"
date: 2026-12-26
slug: feat-factory-runner-access-token-rotation
branch: feat-one-shot-14450-runner-access-token-rotation
issue: 14450
closes: 14450
refs: [14460, 14501, 14503, 14327]
type: feature
priority: p3
domain: engineering
brand_survival_threshold: none
requires_cpo_signoff: false
lane: cross-domain
---

# feat(factory-runner): rotate the runner's Cloudflare Access service token in place

## Enhancement Summary

**Deepened on:** 2026-12-26. **Seats:** plan review (TypeScript, simplicity, architecture, spec flow), CTO (two rounds), advisor
consult, security, test design, fact check.

1. The check after the apply also catches a disabled or expired token, and a signal cannot skip it.
2. The static guard became a two-row pin, and the expiry is judged only as a literal: two mechanisms fewer.
3. The leak path is `/rotate`, then a bump by 2. Deleting the token would strand the root.
4. The rehearsal has its own PR between A1 and A2 and a past expiry. Case E blocks A3.
5. Two defects of the result file were found by running small scripts: a false `exit=0` after a closed pipe, and a possible
   secret in one refusal text.

## Overview

The staging factory runner sits behind Cloudflare Access. Its service token has a client secret that no reviewed path
can change today: Guard 1 (ADR-352 D14) refuses every change to a runner-owned resource that is not a committed set.
This plan adds that path before stage A1 creates the token.

The change has three parts:

1. **Rotation (#14450).** A committed set `token-rotation` with two update rows, a rule that the version must rise, a
   check after the apply that the secret really changed, and the runbook procedure.
2. **Carried wrapper items (#14501).** AS-19, TDE-2, SHIP-1, SHIP-2 and SHIP-3 in `runner-apply.sh` and its suite.
3. **Carried purge items (#14460).** V-1, V-2, V-3, a new purge attempt after `acknowledged_before_erase`, and correct
   numbers in `runner_purge_acknowledged`, with rebuilt Worker bundles.

**Item 3 of the brief is settled by experiment** (does the Doppler update plan together with the bump?). With the locked provider binaries, a version bump and the Doppler secret update are
in the same plan and the same apply. No second apply is needed. The transcript, scripts and commands are in
[item-3-evidence.md](../../specs/feat-one-shot-14450-runner-access-token-rotation/item-3-evidence.md).

**One point cannot be proven offline.** Cloudflare's reference for the `PUT` that a bump sends lists no `client_secret`
in the answer. If the answer omits it, Terraform reports success and keeps the old secret. The wrapper therefore
compares the secret before and after, and the runbook adds one rehearsal between A1 and A2.
Until that rehearsal, the path is "unproven live".

Nothing here is provisioned. This PR runs no apply and no plan against real state.

## Merge gate

PR #14706 (issue #14478, the full duration regeneration) must be merged before this PR, because this PR edits
`runner-scripts.test.sh` (#14501 comment 8078608768). Another live session owns that PR, its branch and its worktree.

- Prepare, test and review this PR as a draft. Do not mark it ready and do not arm auto-merge while #14706 is open.
- After #14706 merges, merge `main` into this branch, re-run the light checks of Phase 6, then mark the PR ready.
- State on 2026-12-26: #14706 is open and a draft.

## Operator holds (#14503)

- Prepare and verify only. No `terraform apply` on real infrastructure, no plan against real state, no Hetzner resource,
  no Doppler secret read.
- `Operator-authorizes:` the rehearsal apply of `token-rotation` at stage `access`, named per command in the session of
  that apply. It is not part of this PR.
- A Doppler probe uses an invalid token (`dp.st.invalid...`) against a name that does not exist.

## Research Insights

### Premise validation

Issues #14450, #14460, #14501, #14503, #14478, #14327 and #14440 are open. PR #14706 is an open draft. No other open PR
names #14450, #14460 or #14501; #14742 is this branch's own draft. The claim "the set list is a closed whitelist in
`runner-apply.sh`" holds. Two premises are stale or false:

- "A literal `client_secret_version = 1`" alone does not validate. The provider requires both attributes or neither.
- SHIP-3 assumes a held state lock. The backend of this root has `use_lockfile = false`, so no lock exists today.

### Item 3 result

Method: real provider binaries (cloudflare 5.30.0, doppler 1.24.0, hashes equal to the committed lock file), a loopback
mock of both APIs, fake credentials, throwaway state, a network namespace that holds only `lo`. The results are the same
on Terraform 1.10.5 (the CI pin) and 1.17.3 (local).

| Case | Configuration or fault | Result |
|---|---|---|
| A, A2 | one of the two attributes without the other | `terraform validate` fails, both ways |
| B | neither attribute | create sends `client_secret_version: 1`; the state holds version 1; the next plan is clean |
| C, C2 | version 2 and an expiry | exactly two `update` rows: the token, and `doppler_secret.runner_worker_access_client_secret`. Its value is unknown at plan time. One apply writes both. The next plan is clean |
| C3 | `expires_at` moved by `POST /refresh` | no change planned |
| D | only the expiry moves | one row, the token; no set admits it |
| E | the API rotates and answers without `client_secret` | **apply says success, the old secret stays in state and Doppler, the next plan is clean** |
| F | the API rotates and the answer is lost | apply fails; a retry "succeeds" with the old secret |
| G, G2 | the token rotates and the Doppler write fails | a re-plan shows only the Doppler row, which no set admits; another bump repairs it |
| H | both attributes removed after a bump | the same two rows as a rotation (version 6 to the default 1), so the pair comparison alone admits it |
| J2 | a Worker `secret_text` binding on `client_secret` | the binding is unknown in the same plan and is written in the same apply |

`client_id` and the Access policy do not move on a bump; the mock root had no Access application. Today no Worker binding reads the token, so the
operator's description of the set is complete for this PR. From #14327 on it is not: the Worker script row joins it.

Not provable offline: the real answer to the `PUT`; whether the API re-issues a secret for an equal version; whether a
rotation moves `expires_at`; whether the API accepts an already-past expiry in the same `PUT`; the token scope of
`CF_FACTORY_API_TOKEN` for it. Cloudflare's reference says that the expiry of the previous secret may be moved into the
past to end it at once. The provider's acceptance test for versions 1, 2 and 3 asserts only that `client_secret` is not
null, never that it changed.

### Relevant learnings

- `knowledge-base/project/learnings/best-practices/2026-06-18-live-credential-rotation-and-argv-to-env-redeploy.md`: an
  apply can report success while Doppler keeps the old value. There the cause was `ignore_changes`, which the runner
  secrets do not have. This supports the check after the apply.
- `knowledge-base/project/learnings/2026-11-20-the-plan-gate-fixture-was-a-shape-the-provider-never-emits-and-a-per-shape-guard-lost-to-five-siblings.md`:
  build guard fixtures from a real provider plan. The rows below use the captured shape.
- `knowledge-base/project/learnings/test-failures/2026-10-14-a-mutation-row-is-vacuous-until-a-fixture-distinguishes-the-mutant.md`:
  each mutation row needs a fixture that separates the mutant.
- `knowledge-base/project/learnings/2026-12-13-bootstrap-stub-flag-fidelity-and-structured-run-step-verdicts.md`:
  a stub must refuse what the real tool refuses. The Terraform stub keeps its exact argument checks.
- `knowledge-base/project/learnings/2026-12-17-the-fix-for-a-narrow-guard-shipped-a-narrow-guard.md`:
  measure counts last. Raise the case floors from the final run, not from an estimate.

No community skill covers this. Functional discovery found only generic rotation skills.

### Property list

| # | Property | Mechanism | Already covered by |
|---|---|---|---|
| P1 | The runner token's secret can be changed by one reviewed PR and one attended apply | `token-rotation` set, `SETS`, stage and preflight arms | nothing |
| P2 | A plan that lowers or keeps the version is not admitted as a rotation | version rule in `runner-plan-shape.sh` | nothing (case H) |
| P3 | A rotation that changed nothing is not reported as a success | secret comparison after the apply | nothing (cases E, F) |
| P4 | A reader of the secret added later is not left out of the set unnoticed | a two-row pin whose refusal text names the rule | `scan_root` and the closed `doppler_secret` set refuse a new reader today; Guard 1 refuses it at the attended plan |
| P5 | The outcome of an apply survives a closed terminal | result file | nothing (HUP is ignored, output is lost) |
| P6 | The mode a reviewer approved is the mode that is applied | mode comparison of the two plans | nothing |
| P7 | A revoke of this run's slug never relies on a heartbeat of the previous host | `--since` in the two printed texts that name the slug | the automatic path already passes it |
| P8 | An erase that lands during a purge attempt gets its own purge | next attempt inside the same instance | a repeated signed erase, by hand |

### Cut list

- A second set for case G (Doppler row only): another bump repairs it through the same set.
- A replace set (`-replace`, new `client_id`): built only if the rehearsal shows case E. The trigger is in the runbook.
- Requiring a version step of exactly 1: after case F the state holds the old version, so the repair is a step of 2.
- Checking `after_unknown.client_secret` and an attribute diff on the token row: Guard 1 refuses a plan without the Doppler
  row (case D), and PR review covers the rest.
- A static "both or neither" rule: `terraform validate` enforces it.
- Comparing the `doppler_secret` value in state: in case G the state showed the new value although Doppler refused it.
- A static guard derived from the `client_secret` references: the closed sets already refuse a new resource that
  reads it; outputs are exempt (P4).
- Printing or judging the expiry in `runner-plan-shape.sh`: the static rule on the literal runs before every plan and apply.
- Keyed lines in the result file: the copied `say` and `die` lines already carry the slug and the outcome.
- `rollback-access-to-none` as the repair of case E: §7.3 step 4 of the cutover runbook records that Guard 1 refuses `access`
  on the way back up, because the five unstaged resources still exist.

### Research reconciliation

| Claim in the request | Reality | Plan response |
|---|---|---|
| "a literal client_secret_version = 1" at A1 | fails `terraform validate` without the expiry; the default is 1 | neither attribute until the first bump, with the procedure as a comment (CTO ruling, D1) |
| Issue text: "re-writes the runner Access client credentials to the Worker secrets" | the Worker has no runner binding; the holders are two Doppler secrets, and only one moves | two rows; the third is a written precondition on #14327 |
| "no new attempt ... needs a new erasure cycle" (#14460) | repeating the erase within the cycle works: the tombstone keeps `erasedAtIso` and the next instance starts later | the instance now retries by itself; the runbook row stays for the case that it gives up |
| SHIP-3: "A briefly held state lock fails the apply" | the backend has no lock | flag added as asked, with a comment that says it is inert today |

## Decisions

Rulings by the CTO agent on 2026-12-26, recorded in
[decision-challenges.md](../../specs/feat-one-shot-14450-runner-access-token-rotation/decision-challenges.md).

- **D1.** `runner-access.tf` carries neither attribute at A1. The A1 request then equals the one that the sibling token
  `factory_staging_dispatch` already proved live. When present, both attributes are literals.
- **D2.** The set has two `update` rows, pinned literally in the static test. It is admitted at `access`, `host` and
  `tunnel_up`, and refused at `none`.
- **D3.** The version rule lives in `runner-plan-shape.sh`, the one script that judges both the plan and the `--apply` run.
  The expiry is checked only as a literal in the static test. A past expiry is allowed, because a leaked secret needs one.
- **D4.** After the apply the wrapper compares the token's secret in the state with the one in the reviewed plan. It exits 1
  when they are equal, or when either cannot be read. It also exits 1 when the token is disabled or expired.
- **D5.** Repair for F and G is another bump in a new PR. An unchanged secret after a clean first apply is case E: do not
  bump again, and build a replace set. No other repair of E exists.
- **D6.** After `acknowledged_before_erase` the instance falls through to its existing backoff and deadline.
- **D7.** An acknowledged event for a receipt that this instance did not write carries `tenantIdHash`, the stored
  `attempts` and `receipt: "earlier"`, and nothing else.
- **D8.** The result file is one new file per `--apply` run, never overwritten and never deleted by the script. It holds the
  copied `say` and `die` lines and a last `exit=<rc>` line.
- **D9.** SHIP-3 gets `-lock-timeout=5m`. The CTO recommended cutting it; the owner's scope lists it.
- **D12.** The rehearsal has its own PR between A1 and A2 and uses a past expiry. Case E blocks A3, because the JWT probe of A3
  reads this pair.
- **D13.** For a leaked secret, `POST .../rotate` under its own hold is the documented fast path, unproven live here. The bump PR
  repairs state and Doppler afterwards.
- D10, D11, D14 and D15 (replace set later, authorization of the rehearsal, no preflight, dispatch mode) are only in that file.

## Implementation Phases

Work test-first: each phase writes its rows, sees them fail, then changes the code.

### Phase 0: read and confirm

1. Read every file in "Files to Edit" before editing it. Confirm that `git diff origin/main -- apps/factory-orchestrator`
   is empty, and merge `origin/main` if it moved.
2. Record the state of PR #14706. It decides only when the PR is marked ready, not whether work starts.

### Phase 1: the set and Guard 1 (P1, P2, P4)

1. `runner-expected-sets.json`: add `token-rotation` after `callback-rotation`, and one `_comment` line that names the
   evidence and the row that #14327 adds:

   ```json
   "token-rotation": [
     { "address": "cloudflare_zero_trust_access_service_token.factory_runner[0]", "actions": ["update"] },
     { "address": "doppler_secret.runner_worker_access_client_secret[0]", "actions": ["update"] }
   ]
   ```

2. `runner-access.tf`: comment above the token. It says: no version attribute until the first bump; a bump sets both
   attributes as literals in one PR; the version only rises; the attributes stay; the runbook has the procedure. Do not
   set the attributes.
3. `runner-plan-shape.sh`, after the pair comparison and before `ADMITTED`: when the compared pairs hold
   `cloudflare_zero_trust_access_service_token.factory_runner[0]` with `update`, require that
   `.change.before.client_secret_version` and `.change.after.client_secret_version` are both numbers and that `after` is
   the larger. Otherwise refuse and print the two numbers. The rule keys on the address, not on the set name, so it also
   binds any set that later holds this row. Correct the header: the script prints addresses, verbs and these two version
   numbers, never a secret. Add the set to the header list.
4. `tests/runner-closed-sets.sh`:
   - add the set to `want_sets`;
   - derive the baseline loop's names from the JSON (every set except `steady`), so that a new set cannot miss its row;
   - static rule on the token block: `client_secret_version`, if present, is an integer literal, and
     `previous_client_secret_expires_at`, if present, is a quoted `YYYY-MM-DDTHH:MM:SSZ` literal. A computed date would plan a
     change on every run, and `steady` would refuse every apply;
   - a pin: `token-rotation` equals its two literal rows. The refusal text says that each new reader of the token's
     `client_secret` joins this set, and that #14327 adds the Worker row;
   - the mutation rows of the Guard Contract. The two new rules are one function over (root text, sets) with its own mutation
     table, because `MUT` edits only `runner-*.tf` and `scan_root` never sees the sets. Each row asserts the message of its own
     rule, since another rule can also be red.
5. Neither fixture builder emits `before` or `after` today: `rcs_plan_from_set` in the closed-set test and `plan_json` in
   `runner-scripts.test.sh` (also behind `make_plan`). Both add the captured fields to a token row with `update`:

   ```json
   {"address": "cloudflare_zero_trust_access_service_token.factory_runner[0]", "mode": "managed",
    "change": {"actions": ["update"],
      "before": {"client_secret_version": 1, "previous_client_secret_expires_at": null, "client_secret": "FAKE-SECRET-1"},
      "after": {"client_secret_version": 2, "previous_client_secret_expires_at": "2027-11-01T00:00:00Z"},
      "after_unknown": {"client_secret": true, "enabled": true, "expires_at": true}}}
   ```

### Phase 2: the wrapper arms and the check after the apply (P1, P3)

1. `runner-apply.sh`: header list, `SETS`, `stage_check` and `preflight`.
   - `stage_check`: `token-rotation` needs `access`, `host` or `tunnel_up`; at `none` it is refused by name.
   - `preflight`: join the `steady | revert-worker` arm, because the DNS record depends on the stage.
   - `set_creds` and `need_creds` need no edit: the stage decides the DNS token, and no Better Stack credential is needed.
     The matrix rows prove it.
2. Add `check_rotated_token`. The branch that applies the reviewed plan calls it directly after `say "applied set $SET"` and
   before `exit_on_signals`. `apply_saved` returns only after a completed apply, and until `exit_on_signals` a signal is
   recorded, not obeyed. So a signal cannot skip the check, and the run then ends with the signal's code. (The first ruling put
   it after the signal exit; there a TERM during a good apply would force a second rotation.)
   It pipes `factory_tf show -json` of the state into `jq`, with the path of the reviewed `plan.json` as a second input. No
   value reaches a file, an argument list or the output: the stderr of both programs goes to `/dev/null`, because a `jq` error
   prints the value, and a closed `case` maps the answer to a word. It gives two separate results.
   - The secret, as one line that holds one of four words. `secret=changed`. `secret=unchanged`: `die 1` with "the apply
     COMPLETED, but the client secret did not change". `secret=absent` (the state was read and holds no secret): `die 1`.
     `secret=unreadable` (the `show` failed, or the reviewed plan holds no earlier secret, or any other answer): `die 1` with
     "the apply COMPLETED, but the client secret could not be checked". Each failure names the repair table of the runbook.
   - The token: `die 1` unless `enabled` is true and `expires_at` is after now. Compare UTC strings of the fixed form, so no
     `jq` date function can exit 5. A missing or malformed value counts as a failure. Cloudflare disables a token that is
     reported as leaked, and a rotation does not enable it again. The secret line is printed first, so it is never lost.
3. `runner-scripts.test.sh`:
   - matrix rows, one per admitted stage:

     ```text
     token-rotation access true hetzner - - - absent need
     token-rotation host true hetzner dns - - tunnel need
     token-rotation tunnel_up true hetzner dns - - tunnel need
     ```

   - the Terraform stub accepts `show -json` without a plan file and keeps refusing any other form. It serves the old state
     until the stub apply has run and the new state after that; a state `show` does not advance the plan counter `show.n`.
     Without this order a check that runs too early would pass;
   - rows: refused at `none`; planned at `access`, `host` and `tunnel_up`; applied with a changed secret; `unchanged`; `absent`;
     a failing state `show`; a reviewed plan without `before.client_secret` (a plain inequality would say `changed`); token
     disabled; token expired; `enabled` missing; TERM during the apply (`secret=changed`, exit 143).

### Phase 3: the carried wrapper items (P5, P6, P7)

1. **AS-19.** In `cleanup` (after `COMPLETED`) and in the `pending=` text of `token_count_and_revoke`, name the heartbeat
   check with its start time: `$PROBE_FORM --event factory-runner-heartbeat=event=runner_heartbeat --since <start>`.
   Use `$START` and `$2`. Read the texts of `mint-runner-read-token.sh`: its header says "after the new host's first
   post-apply runner_heartbeat line". Add that the check needs `--since <apply start>`. Rows: `since_ok` on both texts.
2. **TDE-2.** In the row "the checks after a host replace count no heartbeat sent before the old host was off", add
   `since_ok shutdown.at probe_cannot_answer`. The number of rows does not change. Prove it: with `START="$(utc_now)"`
   deleted from a sandbox copy, the row goes red.
3. **SHIP-1.** Keep the reviewed plan's `.variables.factory_dispatch_mode.value` beside `REVIEWED`, and refuse the minted
   re-plan when its value differs, before Guard 1 on the re-plan. An absent variable is a value of its own (`null`), so
   today's plans pass. Rows: `staging_sink` against `hetzner_tunnel` is refused and the new slug is revoked; set against
   absent is refused; equal values pass. The filter of `plan_json` reaches only the rows, so edit `.variables` after it, as
   `pv_fixture` does.
4. **SHIP-2.** For `--apply` only, create `$WORK_ROOT/result.<UTC>.<set>.<random>` with `mktemp` (mode 0600) directly before
   `trap cleanup EXIT`, and refuse the run if that fails. Every refusal above that point exits without a file, so a file
   without its last line always means a killed run. `RESULT_FILE=""` stands unconditionally beside `say`; an empty value
   writes nothing.
   - Print the path once. The first line names the set and `APP_TREE`; `apply_saved` says "apply of set <set> started <START>".
   - `say` and `die` append their line to the file first and write stderr second. `tf_errors`, the server lines and every log
     stay out.
   - `cleanup` appends `exit=<rc>` as the last line.
   - Set `trap 'exit 141' PIPE` beside `trap cleanup EXIT`. Without it a pipe that closes before the apply kills the run while
     `cleanup` reads status 0 and the file says `exit=0` (reproduced twice in a small script).
   - `apply_saved` ignores PIPE together with HUP. `exit_on_signals` resets only HUP, INT and TERM, so PIPE stays ignored. The
     script runs without `-e`, so a failed write to a closed stderr does not end it.
   - The refusal "the minted token was rejected by the Doppler download API" interpolates the last line of the answer. If
     `curl` ends before it writes the status, that line is the body, which holds `RUNNER_LUKS_KEY`. Print `no-status` unless
     the value is three digits. Row: a stub answer without a status line.
   Rows: a completed host apply (slug, "applied set", `exit=0`); a rotation whose stderr closes during the apply
   (`secret=changed`, `exit=0`); a pipe that closes before a refusal (`exit=141`, the refusal in the file, nothing written);
   a failed apply, asserted in the existing failed-apply row; a SIGKILL (the "started" line, no `exit=`); a plan-only run and
   an early refusal (no file); a file that cannot be created (refused, nothing written); one row that greps all output and
   result files for the fixture secrets.
5. **SHIP-3.** `factory_tf apply -input=false -no-color -lock-timeout=5m "$1/plan.tfplan"`, with a comment that
   `use_lockfile = false` makes it inert today. In the same commit the stub expects five arguments with the
   plan in `$5`, and the `on_signal` hook reads `$5` instead of `$4`. Without that the INT and TERM rows fail.
6. Raise `RS_MIN_CASES`, `RCS_MIN_STATIC` and `RCS_MIN_TOTAL` to the counts that the suites print at the end. The rule in
   the file is zero slack.

#### Research insights: how to build the hard rows

- **State `show`.** The stub accepts exactly two arguments for it. It serves `state.new.json` once `applied.log` exists and
  `state.old.json` before that; the rows sit under `.values.root_module.resources[].values`. An `on-show` hook can fail only
  this call (`[ "$#" -ne 2 ] || exit 1`).
- **Closed pipe.** Stderr is a FIFO whose reader exits when `on-apply` touches a file. A pipe that is closed from the start ends
  the run at "static window passed". Add `PIPE` to `--default-signal` in `apply_env`; with an inherited ignore the row proves
  nothing. The row that closes the pipe before a refusal is the only one that can see a stderr-first write order.
- **SIGKILL.** `on-apply` kills `wrapper.pid`. Expect status 137 and exactly one result file, then `drop_plans`.
- **Edited script copies** (TDE-2 without `START`, the rows that change code). An edit in `$SB/scripts` trips `tree_check`. Copy
  the scripts and `lib/` to `$SB/.terraform/`, as the row "child script receives" does, and assert that the `sed` landed.
- **Mode mismatch.** `pv_fixture` writes `show.json`, which the numbered files of `make_minted` override. Edit `show.1.json` and
  `show.2.json` with `jq` after `make_minted`.
- **Secret grep.** `drop_plans` and `reset_state` delete the evidence. `run_apply` appends output and result files to one
  collected log; the row greps that log and first proves that it is not empty.
- **AS-19.** For `cleanup`: `host-replace` with `quiesce_routes "$(now_mark shutdown.at)"` and TERM in `on-apply`. For the
  `pending=` text, `tr_run` has no mark file, so assert the literal `--since` value that it passes. Any new helper that
  `token_count_and_revoke` calls needs a stub in `tr_run`.
- **Refusal reason.** `rcs_shape_case` checks only the exit code. Give it an optional message argument for the version rows.
- **Token block rows.** Build them from text with both attributes stripped, anchored on the token's `name` line, because
  `duration` occurs twice and the first bump PR must not break them.

### Phase 4: the purge Workflow (P8)

1. `worker/test/runner-purge-workflow.test.ts` first:
   - T4, both `seeded` cases: with a script of one early acknowledgement and then `ACK`, the instance ends
     `runner-acknowledged` with 2 attempts, the receipt is acknowledged, and no `runner_purge_unacknowledged` event is emitted;
   - give-up, both `seeded` cases: with an early acknowledgement and a deadline that allows no second attempt, there is one error
     event with reason `acknowledged_before_erase` and the result is `runner-unacknowledged`. The receipt and event assertions
     of the old T4 (`attempts: 1`, `storedResult: "runner-unacknowledged"`) move here;
   - early acknowledgement, then 503 until the deadline: reason `deadline_exceeded`;
   - "T4: a replay keeps the start of the acknowledged attempt" changes meaning: with `[ACK, ACK]` and a refused put, the second
     run makes one further call (2 in total); the memoised `purge-receipt-1` reads `runner-unacknowledged` with
     `lastAt: NOW_ISO`, and the final receipt is acknowledged with a `lastAt` after the erase;
   - a finished instance that runs again makes no call and leaves the receipt unchanged;
   - an acknowledged receipt of the current cycle that this instance did not write: the event is exactly
     `{ tenantIdHash, attempts: 4, receipt: "earlier" }`. Seed it with `attempts: 4` from inside the purge call, after the new
     tombstone, because `receiptOf` always says 1 and would hide the wrong count;
   - `step.sleep("purge-backoff-1")` rejects after an early acknowledgement: the event of the final catch has no
     `instanceResult` key.
2. `worker/src/runner-purge-workflow.ts`:
   - the `writeReceipt` port returns `{ result, attempts, lastAt }`. `writeRunnerPurgeReceipt` already returns all three;
   - `finish` takes the step name. An acknowledged attempt `i` writes in `purge-receipt-<i>`; the final write keeps
     `purge-receipt`. Step results are memoised by name, so a shared name would replay the first answer;
   - when the stored result is not acknowledged: clear `instanceResult`, set `lastReason = "acknowledged_before_erase"`
     and fall through to the existing backoff. Do not prefix that reason with `deadline_exceeded:`;
   - when `stored.lastAt !== lastAtIso`, emit the reduced event of D7;
   - header (V-2): "An acknowledged instance emits the event of the receipt as stored. An instance that gives up always
     emits `runner_purge_unacknowledged`; `storedResult` says what the receipt reads. The final catch emits it without
     `storedResult`. An unacknowledged receipt can be interim while the instance retries."
3. `apps/factory-runner/test/worker-runner.integration.test.ts`: its `writeReceipt` double returns the three fields,
   with `lastAt: r.lastAtIso`; any other value takes the "earlier" path. The assertions on `attempts` and `erasedOps` stay.
4. Rebuild and check: `bun apps/factory-orchestrator/worker/scripts/build-worker.ts`, then the same with `--check`.
   Commit the bundle in the same commit as the source. It is not deployed by this PR.

### Phase 5: documents

1. `cloudflare-service-token-rotation.md`, section "Factory runner token": replace the **Rotation** bullet with the
   procedure below, and correct the sentence that `client_secret_version` is missing. State that the path is unproven live.
   1. **Which change.** A renewal near expiry is `POST .../refresh`, which keeps the secret and plans no change. A rotation
      replaces the secret and is not proven to move `expires_at`. Expired token: refresh, then rotate. Disabled token: rotate,
      then enable it through the API. Refresh and enable each run under their own hold; the request for enable is unverified.
      Never remove the attributes while the token exists and never lower an applied version. After a teardown, the PR that
      creates the token again starts with neither attribute.
   2. **The PR.** First run `runner_apply steady` and apply what it lists; skip this for a repair or a leak, because `steady` can
      refuse then.
      In one commit set `client_secret_version` to the next integer and `previous_client_secret_expires_at` to a UTC literal.
      The overlap covers the merge, the apply, the restart of each holder and one repair cycle; a repair bump may end the old
      secret at once. A merged, unapplied bump blocks every other set, so apply it next. A bump that was never applied may be
      reverted; the next one then uses a higher version.
   3. **Apply and verify.** Confirm that the committed expiry is ahead, except for a leak or the rehearsal. Run
      `runner_apply token-rotation`, then `--apply <path>` under the authorization hold. No `--preflight`: it creates a
      disposable tunnel and project and tests nothing of a token write. From Apply B on, until the mode is committed, pass
      `--dispatch-mode hetzner_tunnel` on both runs. Success is `secret=changed` and `exit=0`. At `access` there is no hostname,
      so that is the only check. From A3 on, run `runner-access-jwt-probe.sh` as well.
   4. **Leaked secret.** Close the source first. If the leak came from the state, a saved plan or `dev_factory_staging`, the HMAC
      secret sits beside this one: treat it as leaked too and use §7.2 of the cutover runbook. Otherwise, under its own hold,
      `POST .../access/service_tokens/{token_id}/rotate` with body `{}`, the answer discarded (it holds the new secret) and
      status 200 required. Cloudflare documents that the old secret then ends at once; this is unproven live here. On a timeout
      or 5xx, call it once more. On any other result, treat the old secret as live. Then merge a bump PR that raises the
      version by **2** with a past expiry, because it is not documented whether the endpoint moves the API's version counter.
      The holders fail until that apply. Access sessions that were already issued can last 15 more minutes
      (`session_duration`): revoke the application's tokens or wait before the leak counts as contained. Do not delete the
      token: no set admits the create that would follow. Outside a leak, never call `/rotate`.
   5. **Repair table.**

      | What you see | Do |
      |---|---|
      | a 4xx on the token | nothing rotated: fix the cause, then apply the same version |
      | apply failed for another reason (F, G) | bump again in a new PR, same set |
      | killed run, no `exit=` line, or `secret=unreadable` | "A killed run" in §3.0 of the cutover runbook, then bump again |
      | `secret=unchanged`, and an earlier apply of this version was attempted, or a rotation has printed `changed` before | bump again |
      | `secret=absent`, or `secret=unchanged` on the first clean apply (E) | do not bump again; the stored pair ends at the committed expiry; build a replace set |
      | `secret=changed`, token disabled or expired | the remedies of part 1 |

2. `adr-344-factory-runner-tunnel-cutover.md`:
   - §3.0: the new set in the gate list; the result file (path, contents, meaning of a missing `exit=` line, lost at reboot or
     when the last login session ends); the "After a failed apply" paragraph points to the repair table for `token-rotation`;
   - §3 table and §3.2: a **Rehearsal** row between A1 and A2, with its own PR (version 2 and a past expiry), applied before the
     A2 PR merges, because no set admits both changes at once. Its `Gate:` is `secret=changed` and `exit=0`. Case E blocks A3,
     not A2. If the API refuses the past expiry, bump again with a near one and record that `/rotate` is the only immediate
     way to end the old secret. Correct the count of bring-up PRs in the same section;
   - §5: Apply B requires the rehearsal, and the PR of #14327 adds the Worker row to `token-rotation`;
   - §6 item 6 (V-3): use an unused `tenant-staging-dr-*` tenant; read the receipt and note its `lastAt` before the second
     erase; the #14327 drill variant provides the commands that read the R2 object and send one signed erase;
   - §7.2 step 3: note that a deleted token leaves a create that no set admits;
   - "Diagnosis" step 2: `acknowledged_before_erase` now means that the instance reached its deadline directly after such an
     attempt. `deadline_exceeded` now means "without an acknowledgement that covers the current erase", which can follow an early
     acknowledgement. The remedy for both is a repeated signed erase, until the reschedule cap (`reschedule_cap_exhausted`).
     Add `receipt: "earlier"`.
3. `ADR-352`: correct the V-1 sentence in the 2026-12-25 addendum, and add an addendum of 2026-12-26 (below).

### Phase 6: verify and hand over

1. Light local checks, each under `systemd-run --user --scope -p CPUQuota=200% -p MemoryMax=4G`, in parallel where
   independent: `terraform fmt -check -recursive`; `main.test.sh`; `runner-scripts.test.sh`; `bun test` for the Worker
   and for `apps/factory-runner`; `build-worker.ts --check`; `bash -n` and shellcheck on the edited scripts. State the
   Terraform version of each result. CI runs the full battery with 1.10.5.
2. Run `terraform validate` with the bumped form (version 2 and an expiry) in a scratch copy, not in the tree.
3. Push, keep the draft, run the review. Review seats run no `gh`, `doppler` or `ssh`.
4. Post to #14501 and #14460 which items landed, and to #14327 the preconditions: the rehearsal; the Worker
   row in `token-rotation`; a new rule of #14327 in `runner-plan-shape.sh` that refuses a changed
   `FACTORY_DISPATCH_MODE` binding in every named set that is not a mode flip (`callback-rotation` already has a Worker row); the stranded create after §7.2 step 3. For SHIP-3
   say that no lock exists on this backend today.
5. Apply the merge gate.

## Files to Edit

- `apps/factory-orchestrator/infra/runner-access.tf`
- `apps/factory-orchestrator/infra/runner-expected-sets.json`
- `apps/factory-orchestrator/infra/scripts/runner-plan-shape.sh`
- `apps/factory-orchestrator/infra/scripts/runner-apply.sh`
- `apps/factory-orchestrator/infra/scripts/mint-runner-read-token.sh` (text only)
- `apps/factory-orchestrator/infra/scripts/runner-scripts.test.sh`
- `apps/factory-orchestrator/infra/tests/runner-closed-sets.sh`
- `apps/factory-orchestrator/worker/src/runner-purge-workflow.ts`
- `apps/factory-orchestrator/worker/test/runner-purge-workflow.test.ts`
- `apps/factory-orchestrator/worker/dist/index.js` (generated)
- `apps/factory-runner/test/worker-runner.integration.test.ts`
- `knowledge-base/engineering/operations/runbooks/cloudflare-service-token-rotation.md`
- `knowledge-base/engineering/operations/runbooks/adr-344-factory-runner-tunnel-cutover.md`
- `knowledge-base/engineering/architecture/decisions/ADR-352-factory-runner-execution-engine-and-runner-contract.md`

## Files to Create

No source file. The spec directory holds `tasks.md`, `decision-challenges.md` and `item-3-evidence.md`.

## Open Code-Review Overlap

103 open `code-review` issues were searched for each file name.

- #14550 (F23 heartbeat guard, P3) names `runner-scripts.test.sh` and the cutover runbook. **Acknowledge:** it concerns
  the heartbeat fixtures, another block of the suite, and needs its own cycle.
- #14541 (HCL comment-strip awk copied in five suites) names `runner-scripts.test.sh`. **Acknowledge:** this PR adds no
  sixth copy; the new static rule uses the parser that `runner-closed-sets.sh` already has.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. The staging runner is not provisioned, and the staging
  Worker still dispatches to its sink. A broken wrapper blocks the attended stages A1 to A3.
- **If this leaks, the user's data is exposed via:** the runner's Access client secret plus the dispatch HMAC secret would
  let a caller reach the staging runner. It admits synthetic `tenant-staging-*` tenants only.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** staging only, unprovisioned, synthetic tenants, and every apply is attended.

`threshold: none, reason: the touched infra and purge code serve an unprovisioned staging runner that admits synthetic tenants only, and this PR deploys nothing.`

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** the CTO agent ruled on the technical forks in two rounds on 2026-12-26. Its main risk is that a rotation can
report success and change nothing. D4 and the rehearsal answer it.

Product, legal, marketing, sales, finance, operations and support: no implication. No UI file changes. The purge change
keeps the hash-only parameters and step results, and adds no personal data, no store and no recipient, so the GDPR gate's
triggers do not fire. No legal document states the retry rule that changes.

## Infrastructure (IaC)

### Terraform changes

`runner-access.tf` gets a comment only. The rebuilt bundle changes `content_sha256` of
`cloudflare_workers_script.factory_orchestrator`. The `none` set already holds that update, so a merge before Apply 0 needs
nothing more. After a later merge, `runner_apply steady` runs before any stage or rotation set. No new resource, provider,
variable or secret. Provider pins stay (`~> 5.30`, lock file 5.30.0).

### Apply path

None in this PR. A later rotation is a reviewed PR plus one attended `runner-apply.sh token-rotation` run. No downtime:
both secrets are accepted until the committed expiry.

### Host fan-out

None. The runner host never holds this token, and no `terraform_data` provisioner is touched.

### Distinctness / drift safeguards

The secret goes only to `soleur/dev_factory_staging`. No `ignore_changes` on either row: with one, the set would miss its
second row and Guard 1 would refuse. The state is in R2 and holds the secret in cleartext, as it does today.

### Vendor-tier reality check

None: no tier limit applies to service-token updates.

## Observability

```yaml
liveness_signal:
  what: "the staging Worker answers /health; the purge Workflow emits runner_purge_acknowledged or runner_purge_unacknowledged per instance"
  cadence: "on request; once per erase"
  alert_target: "Workers Logs, read through the runbook Diagnosis step 2 query"
  configured_in: "apps/factory-orchestrator/worker/src/telemetry.ts (RUNNER_TELEMETRY_EVENTS)"

error_reporting:
  destination: "Cloudflare Workers Logs for the Worker (console sink); stderr and the result file for the wrapper"
  fail_loud: "runner-apply.sh exits 1 with 'the apply COMPLETED, but the client secret did not change'"

failure_modes:
  - mode: "a rotation applies and the secret did not change (cases E, F)"
    detection: "secret comparison after the apply; result file line with secret=unchanged"
    alert_route: "exit code 1 to the attending session"
  - mode: "the token rotated and the Doppler write failed (case G)"
    detection: "terraform apply fails; the result file holds the line terraform apply failed and exit=1"
    alert_route: "exit code 1 to the attending session; repair table in the rotation runbook"
  - mode: "the token is disabled or expired although the secret changed"
    detection: "enabled and expires_at from the state after the apply"
    alert_route: "exit code 1 to the attending session"
  - mode: "the terminal closes during an apply"
    detection: "result file; a missing exit= line means the run was killed"
    alert_route: "read by the next session from the work directory"
  - mode: "a purge instance gives up after an acknowledgement that predates the erase"
    detection: "in-Worker event runner_purge_unacknowledged, reason acknowledged_before_erase, with attempts and storedResult"
    alert_route: "runbook Diagnosis step 2; no alert rule exists for staging purge events today"
  - mode: "the token nears its expiry"
    detection: "cloudflare_notification_policy.service_token_expiry, account-wide"
    alert_route: "email to the owner"

logs:
  where: "Workers Logs; $XDG_RUNTIME_DIR/factory-runner-apply/result.* for the wrapper"
  retention: "Workers Logs as configured for the staging Worker; the result file until logout or reboot (tmpfs)"

discoverability_test:
  command: curl -s -m 10 https://soleur-factory-orchestrator-staging.soleur.workers.dev/health
  expected_output: "staging-qualified"
```

## Encryption Posture

This PR adds no store and no connection. The section records the two existing surfaces that the rotated secret touches,
copied from `scripts/encryption-posture-ledger.json`, because a `.tf` file is edited.

```yaml
at_rest:
  - store: "cloudflare_r2_bucket soleur-terraform-state (factory-orchestrator/terraform.tfstate; unchanged)"
    mechanism: "provider-managed:Cloudflare-R2-SOC2-Type-II"
    symmetric_key_bits: 256
    pqc_status: symmetric-256-grover-safe
    evidence: "scripts/encryption-posture-ledger.json, row r2.terraform_state_backend (retrieved 2026-07-24)"
    defends_against: "physical-media compromise of the Terraform state store"
    does_not_defend: "a leaked TF_STATE_AWS_* pair: the state holds the client secret in cleartext"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable:provider-managed at rest, the SOC 2 report is NDA-gated"
in_transit:
  - connection: "factory-orchestrator Worker -> factory-runner-staging.soleur.ai (unchanged, not provisioned)"
    enforced_at: "apps/factory-orchestrator/worker/src/runner-tunnel-bridge.ts (assertRunnerEndpointAllowed)"
    tls: "TLS 1.3 at the Cloudflare edge; QUIC with post-quantum key agreement from the edge to cloudflared"
    min_tls_version: "1.3"
    cert_verification: on
    pqc_kex: hybrid-mlkem
    pqc_evidence: "TUNNEL_POST_QUANTUM=true pinned in apps/factory-runner/host/factory-runner-cloudflared.service"
    does_not_defend: "a compromised Cloudflare edge; a stolen Access service token together with FACTORY_RUNNER_DISPATCH_HMAC_SECRET"
    disclosed_as: not-publicly-claimed
```

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-352 (no new ADR). Addendum 2026-12-26 (#14450) records: the `token-rotation` set, its stages and its version
rule; the check after the apply and why success alone is not evidence; the evidence limits and the rehearsal; the replace
set as the rejected alternative with its trigger; the result file (D8); the new purge attempt (D6) as an amendment of A10.
In the 2026-12-25 addendum, the V-1 sentence becomes: "An acknowledgement of a purge that started
before the erase that the receipt write reads is not stored as an acknowledgement. Unless the receipt of the current cycle is
already acknowledged, the instance purges again within its deadline. The event has reason `acknowledged_before_erase` if the
instance reaches the deadline directly after such an attempt; later failures give their own reason. An erase that lands after
the tombstone read is not covered: compare `lastAt` with `erasedAtIso`." It differs from the issue's text because D6 changes the
behaviour, and because the store has that small window today.

### C4 views

No C4 change. Checked in `model.c4`, `views.c4` and `spec.c4`: the containers `factoryOrchestrator`, `factoryRunner` and
`factoryRunnerStateStore`; the external systems `cloudflare` (Access) and `doppler`; the founder as the approving actor;
the edges orchestrator to runner (service token and HMAC), runner to Cloudflare (Access at the edge) and runner to
Doppler. The rotation adds no actor, system, store or edge, and no description becomes false.
`plugins/soleur/test/c4-count-parity.test.sh` passed 13 of 13 on 2026-12-26.

### Sequencing

The addendum describes the tree after this PR and says "unproven live" for the rotation until the rehearsal.

## Guard Contract

Threat model for all entries: accidental regression by a well-meant edit, as in ADR-352. A deliberate, obfuscated edit is
out of scope; its boundary is the reviewed PR and the attended apply.

### Guard 1 — token rotation in `runner-plan-shape.sh`

**Property.** A plan is admitted as a token rotation only if it updates exactly the token and every holder in the committed
set, and the token's secret version rises.

**Assembly.** Every non-no-op row of `resource_changes` in the saved plan, compared by address and actions with one set of
`runner-expected-sets.json`, plus the two versions of the token row. The single chokepoint is `runner-plan-shape.sh`, which
`runner-apply.sh` calls on the plan run, on `--apply` and on a minted re-plan. The existing rows G1m2b, G1m3 and G1m7
prove the pair comparison and the refusal of zero compared pairs; the rows below cover what is new. Rows 2 to 5 assert the
message of the version rule, not only the exit code.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | drop the Doppler row (cases D and G) | RED |
| 2 | version 2 to 1 with both rows present (case H) | RED |
| 3 | version 2 to 2 with both rows present | RED |
| 4 | version null before, and version a string after | RED |
| 5 | own dispatch: a sandbox table where the set `host` also holds the token update, version 2 to 1; a rule keyed on the set name would skip it | RED |
| 6 | must pass, not the canonical row: version 2 to 4, extra computed keys, reversed row order | PASS |

### Guard 2 — static rules in `tests/runner-closed-sets.sh`

**Property.** The committed set holds its two literal rows, and the rotation attributes are literals.

**Assembly.** The `token-rotation` rows of the JSON; the two attributes in the body of the token block, with comments stripped by
the parser that the file already uses. A new resource that reads the secret is refused by the existing rules `scan_root` and the closed
`doppler_secret` set.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | the set loses its Doppler row | RED |
| 2 | the set gains `doppler_secret.runner_worker_access_client_id[0]` | RED |
| 3 | `previous_client_secret_expires_at = timeadd(timestamp(), "24h")` | RED |
| 4 | the expiry is a quoted date with an offset | RED |
| 5 | `client_secret_version = var.runner_secret_generation` | RED |
| 6 | the token action becomes a replace | RED |
| 7 | own dispatch: the token block is not found (renamed), so no attribute is read | RED |
| 8 | must pass, not the canonical tree: version 3 with a UTC literal, and a comment that names `timestamp()` | PASS |

### Guard 3 — the check after the apply

**Property.** `runner-apply.sh token-rotation --apply` exits 0 only if the token's client secret in the state after the
apply differs from the one before it, and the token is enabled and not expired.

**Assembly.** The reviewed plan's `.change.before.client_secret` of the token row; `client_secret`, `enabled` and `expires_at` of
the same address in the state, read by `factory_tf show -json` after the apply; the one call after `apply_saved` in
the branch that applies the reviewed plan, before the signal exit.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | the state keeps the old secret (cases E and F) | RED |
| 2 | the state has no `client_secret`, or an empty one | RED |
| 3 | the state `show` fails, or the reviewed plan has no earlier secret | RED |
| 4 | own dispatch: the call is removed, so the check never runs and row 1 exits 0 | RED |
| 5 | the check moves before `apply_saved`: the stub still serves the old state, so a good rotation fails | RED |
| 6 | a second token in the state (`factory_staging_dispatch`) has a changed secret and the runner token does not | RED |
| 7 | changed secret, `enabled` false or missing | RED |
| 8 | changed secret, `expires_at` in the past, or malformed in a way that sorts after now (`soon`) | RED |
| 9 | must pass: a changed secret, with other resources in the state in another order | PASS |

### Guard 4 — the dispatch mode of the minted re-plan

**Property.** A minted re-plan is applied only if its `factory_dispatch_mode` value equals the reviewed plan's value.

**Assembly.** `.variables.factory_dispatch_mode.value` of the two plan JSON files in the one minted branch of
`runner-apply.sh`. A set that mints nothing applies the reviewed file itself.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | reviewed `staging_sink`, re-plan `hetzner_tunnel` | RED |
| 2 | reviewed value set, re-plan without the variable | RED |
| 3 | the variable is absent in the reviewed plan and set in the re-plan | RED |
| 4 | own dispatch: the comparison is deleted, and row 1 with equal change lists is applied | RED |
| 5 | must pass: the variable is absent in both plans (today) | PASS |

## Alternative Approaches Considered

| Approach | Why not |
|---|---|
| `client_secret_version = 1` with a literal expiry at A1 | an untested create request on the first Access apply, and an expiry that means nothing |
| Replace the token (`-replace`, new `client_id`) | no overlap for the holder; three more rows. Trigger: the rehearsal shows case E |
| A Doppler-only resume set | covers case G only |
| `POST /rotate` outside Terraform | the state and Doppler keep the old secret |
| Document "repeat the erase" only (#14460 point 1) | works, but an erase then waits for a person |
| Split #14460 and #14501 into their own PRs | the operator's brief puts them here, and each is small |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "a literal client_secret_version = 1 on cloudflare_zero_trust_access_service_token.factory_runner; previous_client_secret_expires_at set on each bump (documented procedure)" | Phase 1 item 2, Phase 5 item 1, D1 | mapped (form changed: the literal alone does not validate) |
| 2 | "a token-rotation set covering the service token and doppler_secret.runner_worker_access_client_secret, with Guard 1 mutation rows" | Phase 1, Guard 1 and 2 | mapped |
| 3 | "decide which stages the set is admitted at, and whether the operator's description of the set is complete" | D2, Item 3 result | mapped |
| 4 | "Prove OFFLINE whether Cloudflare provider 5.30.0 plans the Doppler secret update together with the version bump" | Item 3 result, `item-3-evidence.md` | mapped |
| 5 | "If a point cannot be proven offline, say so plainly and design the wrapper so either outcome is refused or handled safely" | D4, D5, Guard 3 | mapped |
| 6 | "Extend the runner section of knowledge-base/engineering/operations/runbooks/cloudflare-service-token-rotation.md" | Phase 5 item 1 | mapped |
| 7 | "V-1, V-2, V-3 (comment 8089683223), and the two points of comment 8090124041" | Phase 4, Phase 5 items 2 and 3 | mapped |
| 8 | "Rebuild and check the Worker bundles if the Worker source changes" | Phase 4 item 4 | mapped |
| 9 | "AS-19, TDE-2 (comment 7994721138), SHIP-1, SHIP-2, SHIP-3 (comment 7995597545)" | Phase 3 | mapped |
| 10 | "prepare and review the PR, but do not mark it ready or arm auto-merge until PR 14706 is merged and main is merged into this branch" | Merge gate, Phase 6 item 5 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Phase 1, `runner-access.tf`, `runner-expected-sets.json`, `runner-closed-sets.sh` | asks 1 to 3 | asked |
| Version rule in `runner-plan-shape.sh` | — | inferred — justification: case H plans the same pairs as a rotation, so the set alone would admit a version decrease |
| Phase 2, `runner-apply.sh`, `runner-scripts.test.sh` | ask 2 and ask 5 | asked |
| Rehearsal step in the cutover runbook | ask 5 | asked |
| Static pin of the set's rows | "for example whether client_id or a Worker binding also moves" | asked |
| Baseline loop derived from the JSON | — | inferred — justification: the list is hard-coded, so a new set misses its Guard 1 baseline without a red row |
| Phase 3, `mint-runner-read-token.sh` text | ask 9 ("Review the texts of `mint-runner-read-token.sh` with them" in the issue) | asked |
| Phase 4, the purge Workflow, its test, the bundle | asks 7 and 8 | asked |
| `worker-runner.integration.test.ts` | — | inferred — justification: its test double implements the port whose return type grows |
| Phase 5 runbooks and ADR-352 | asks 6 and 7 | asked |

### Split Assessment

- Subsystems touched: 3 — `apps/factory-orchestrator`, `apps/factory-runner`, `knowledge-base`
- Planned files: 14 | Estimated changed lines: 650 without the generated bundle
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Pre-merge (PR)

- [x] AC1. `runner-expected-sets.json` holds `token-rotation` with exactly the two update rows, and Guard 1 rows 1 to 6 and
      Guard 2 rows 1 to 8 behave as the matrices say in `main.test.sh`.
- [x] AC2. `runner-access.tf` sets neither `client_secret_version` nor `previous_client_secret_expires_at`; its comment
      names both and the procedure.
- [x] AC3. `runner-apply.sh token-rotation` is refused at stage `none` and planned at `access`, `host` and `tunnel_up`
      with exactly the credentials of its matrix rows.
- [x] AC4. Guard 3 rows 1 to 9 behave as stated, and no fixture secret appears in any output or result file.
- [x] AC5. AS-19: the `pending=` text and the `cleanup` text carry `--since` with the apply start (`since_ok` rows). The text
      "this set minted none" is exempt: its run has no start time of the host that holds the token.
- [x] AC6. TDE-2: the changed row goes red when `START="$(utc_now)"` is deleted from a sandbox copy, and the number of
      rows that it contributes is unchanged.
- [x] AC7. SHIP-1: Guard 4 rows 1 to 5 behave as stated; rows 1 to 3 revoke the new slug.
- [x] AC8. SHIP-2: the result-file rows of Phase 3 item 4 pass, the closed-pipe row included.
- [x] AC9. SHIP-3: the apply call carries `-lock-timeout=5m` before the plan path, with the comment on `use_lockfile`.
- [x] AC10. The purge tests of Phase 4 item 1 pass, and `build-worker.ts --check` exits 0 on the committed bundle.
- [x] AC11. Each of these prints a count of at least 1: `grep -cF 'is not covered: compare'` on ADR-352 (V-1);
      `grep -cF 'storedResult'` on the header block of `runner-purge-workflow.ts` (V-2); `grep -cF 'tenant-staging-dr-'` on
      §6 of the cutover runbook (V-3).
- [x] AC12. In the section "Factory runner token" of the rotation runbook, `grep -cF` prints at least 1 for each of `unproven live`,
      `token-rotation`, `secret=unchanged`, `/rotate` and `--dispatch-mode hetzner_tunnel`, and 0 for `no in-place rotation path`.
      In the cutover runbook the same holds for `Rehearsal`, `secret=changed` and `result.` (§3, §3.0, §3.2) and for
      `token-rotation` in §5.
- [x] AC13. `RS_MIN_CASES`, `RCS_MIN_STATIC` and `RCS_MIN_TOTAL` equal the counts that the final runs print.
- [x] AC14. The rows that change code (Guard 3 rows 4 and 5, Guard 4 row 4, TDE-2) are committed rows on an edited script copy, or
      the PR body holds the command and the red row of each.
- [ ] AC15. CI is green with Terraform 1.10.5. The PR body has `Closes #14450`, `Ref #14460`, `Ref #14501`, `Ref #14503`.
- [ ] AC16. PR #14706 is merged and `main` is merged into this branch before the PR is marked ready.

### Post-merge

- [ ] AC17. Comments on #14501, #14460 and #14327 as Phase 6 item 4 says (through `gh`, by the agent).

No apply follows from this merge. The rehearsal belongs to the A1 session under its own hold.

## Test Scenarios

- Given stage `access` and a merged bump to version 2, when the plan runs, then the set is admitted.
- Given a merged removal of the attributes after version 2, when the plan runs, then it is refused with "2" and "1".
- Given an apply that succeeds and a state that keeps the old secret, when the wrapper ends, then it exits 1, says
  COMPLETED, and the result file holds `secret=unchanged` and `exit=1`.
- Given a host apply with a closed terminal, when it ends, then the result file names the new slug and the exit code.
- Given an erase that lands while a purge attempt is on the wire, when that attempt is acknowledged, then the instance
  purges again and the stored receipt is acknowledged with a `lastAt` after the erase.

## Risks

| Risk | Answer |
|---|---|
| The real `PUT` returns no `client_secret` (case E) | exit 1 from the comparison; rehearsal before A2; replace set as the next step |
| The rehearsal's past expiry ends the old secret and case E leaves no valid pair | nothing uses the pair before A3; E blocks A3 |
| An erase lands between the tombstone read and the receipt put | existing window of the store, stated in V-1 and in the ADR; not closed here |
| The suite grows while its duration row is a floor row | merge gate on #14706; the new rows reuse the existing stubs |
| A merged bump blocks other sets | runbook: `steady` first, then the bump, applied at once; an unapplied bump may be reverted |
| The new purge attempt loops | it uses the existing backoff and deadline; results and start times are memoised |
| `say` or `die` writes a secret into the result file | one path exists today, the status of a cut-off Doppler answer, and is closed in Phase 3; one row greps every result file for every fixture secret |
| The result file vanishes with the login session | stated in the runbook; `mint-runner-read-token.sh --count` stays the fallback |

## Out of Scope

Issue #14440, issue #14327 (Apply B and the Worker binding), the Article 30 comment of #14460, #14550 and #14541.

## References

- [item-3-evidence.md](../../specs/feat-one-shot-14450-runner-access-token-rotation/item-3-evidence.md)
- Cloudflare API, update a service token: <https://developers.cloudflare.com/api/resources/zero_trust/subresources/access/subresources/service_tokens/methods/update/>
- Cloudflare One, service tokens: <https://developers.cloudflare.com/cloudflare-one/access-controls/service-credentials/service-tokens/>
