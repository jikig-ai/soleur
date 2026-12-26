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

**Item 3 is settled by experiment.** With the locked provider binaries, a version bump and the Doppler secret update are
in the same plan and the same apply. No second apply is needed. The transcript, scripts and commands are in
[item-3-evidence.md](../specs/feat-one-shot-14450-runner-access-token-rotation/item-3-evidence.md).

**One point cannot be proven offline.** Cloudflare's reference for the `PUT` that a bump sends lists no `client_secret`
in the answer. If the answer omits it, Terraform reports success and keeps the old secret. The wrapper therefore
compares the secret before and after, and the runbook adds one rehearsal at `access` before #14327 binds the token.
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
| H | both attributes removed after a bump | the same two rows as a rotation (version 2 to 1), so the pair comparison alone admits it |
| J2 | a Worker `secret_text` binding on `client_secret` | the binding is unknown in the same plan and is written in the same apply |

`client_id`, the Access policy and the Access application never move. Today no Worker binding reads the token, so the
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
- `knowledge-base/project/learnings/best-practices/2026-12-13-bootstrap-stub-flag-fidelity-and-structured-run-step-verdicts.md`:
  a stub must refuse what the real tool refuses. The Terraform stub keeps its exact argument checks.
- `knowledge-base/project/learnings/2026-12-17-the-fix-for-a-narrow-guard-shipped-a-narrow-guard-and-the-docs-commit-froze-a-count-the-code-commit-moved.md`:
  measure counts last. Raise the case floors from the final run, not from an estimate.

No community skill covers this. Functional discovery found only generic rotation skills.

### Property list

| # | Property | Mechanism | Already covered by |
|---|---|---|---|
| P1 | The runner token's secret can be changed by one reviewed PR and one attended apply | `token-rotation` set, `SETS`, stage and preflight arms | nothing |
| P2 | A plan that lowers or keeps the version is not admitted as a rotation | version rule in `runner-plan-shape.sh` | nothing (case H) |
| P3 | A rotation that changed nothing is not reported as a success | secret comparison after the apply | nothing (cases E, F) |
| P4 | A consumer added later cannot be left out of the set unnoticed | static guard derived from `client_secret` references | Guard 1 catches it only at the attended plan |
| P5 | The result of an apply survives a closed terminal | result file | nothing (HUP is ignored, output is lost) |
| P6 | The mode a reviewer approved is the mode that is applied | mode comparison of the two plans | nothing |
| P7 | A revoke never relies on a heartbeat of the previous host | `--since` in the printed commands | the automatic path already passes it |
| P8 | An erase that lands during a purge attempt gets its own purge | next attempt inside the same instance | a repeated signed erase, by hand |

### Cut list

- A second set for case G (Doppler row only): another bump repairs it through the same set.
- A replace set (`-replace`, new `client_id`): built only if the rehearsal shows case E. The trigger is in the runbook.
- Requiring a version step of exactly 1: after case F the state holds the old version, so the repair is a step of 2.
- Checking `after_unknown.client_secret` and an attribute diff on the token row: Guard 1 refuses a plan without the Doppler
  row (case D), and PR review covers the rest.
- A static "both or neither" rule: `terraform validate` enforces it.
- Comparing the `doppler_secret` value in state: in case G the state showed the new value although Doppler refused it.
- Following `client_secret` through locals in the static guard.

### Research reconciliation

| Claim in the request | Reality | Plan response |
|---|---|---|
| "a literal client_secret_version = 1" at A1 | fails `terraform validate` without the expiry; the default is 1 | neither attribute until the first bump, with the procedure as a comment (CTO ruling, D1) |
| Issue text: "re-writes the runner Access client credentials to the Worker secrets" | the Worker has no runner binding; the holders are two Doppler secrets, and only one moves | two rows; the derived guard forces the third with #14327 |
| "no new attempt ... needs a new erasure cycle" (#14460) | repeating the erase within the cycle works: the tombstone keeps `erasedAtIso` and the next instance starts later | the instance now retries by itself; the runbook row stays for the case that it gives up |
| SHIP-3: "A briefly held state lock fails the apply" | the backend has no lock | flag added as asked, with a comment that says it is inert today |

## Decisions

Rulings by the CTO agent on 2026-12-26, recorded in
[decision-challenges.md](../specs/feat-one-shot-14450-runner-access-token-rotation/decision-challenges.md).

- **D1.** `runner-access.tf` carries neither attribute at A1. The A1 request then equals the one that the sibling token
  `factory_staging_dispatch` already proved live. When present, both attributes are literals.
- **D2.** The set has two `update` rows. It is admitted at `access`, `host` and `tunnel_up`, and refused at `none`.
- **D3.** The version rule lives in `runner-plan-shape.sh`, the one script that judges both the plan and the `--apply`
  run. It prints the expiry of the previous secret and says when it is already past. It does not refuse a past expiry,
  because a leaked secret needs one.
- **D4.** After the apply the wrapper compares the token's secret in the state with the one in the reviewed plan. It exits 1
  when they are equal, or when either cannot be read.
- **D5.** Repair for F and G is another bump in a new PR. An unchanged secret after a clean first apply is case E: do not
  bump again, and build a replace set.
- **D6.** After `acknowledged_before_erase` the instance falls through to its existing backoff and deadline.
- **D7.** An acknowledged event for a receipt that this instance did not write carries `tenantIdHash`, the stored
  `attempts` and `receipt: "earlier"`, and nothing else.
- **D8.** The result file is one new file per `--apply` run, never overwritten and never deleted by the script.
- **D9.** SHIP-3 gets `-lock-timeout=5m`. The CTO recommended cutting it; the owner's scope lists it.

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
   the larger. Otherwise refuse and print the two numbers. Require a string in
   `.change.after.previous_client_secret_expires_at`. Print it, and say so if it is not after now. The rule keys on the
   address, not on the set name, so it also binds any set that later holds this row. Correct the header sentence that says
   the script prints only addresses and verbs, and add the set to the header list.
4. `tests/runner-closed-sets.sh`:
   - add the set to `want_sets` and to the baseline loop;
   - derive the baseline loop's names from the JSON (every set except `steady`), so that a new set cannot miss its row;
   - static rule on the token block: `client_secret_version`, if present, is an integer literal, and
     `previous_client_secret_expires_at`, if present, is a quoted UTC timestamp literal. A computed date would plan a
     change on every run, and `steady` would refuse every apply;
   - static rule on the set: its addresses equal the token plus every resource of the root whose body references
     `cloudflare_zero_trust_access_service_token.factory_runner[0].client_secret`, matched as a whole attribute name so
     that `client_secret_version` does not count. The instance key follows from whether the resource has `count`;
   - the mutation rows of the Guard Contract.
5. The baseline fixture of `token-rotation` needs the two versions and the expiry. Build it from the captured row shape:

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
2. Add `secret_changed` and call it in the final `case "$SET"` after the signal check. It pipes
   `factory_tf show -json` of the state into `jq`, with the reviewed `plan.json` as a second input, and prints one word:
   `changed`, `unchanged` or `unreadable`. No value reaches a file, an argument list or the output.
   - `changed`: say that the secret in state differs from the previous one, and that the edge has not been probed.
   - `unchanged`: `die 1` with "the apply COMPLETED, but the client secret did not change", and the runbook section.
   - `unreadable` (missing, null or empty on either side, or a failing `show`): `die 1` with "the apply COMPLETED, but the
     client secret could not be checked".
   - A signal that skips the check: the `COMPLETED` text in `cleanup` adds "the client secret was not checked".
3. `runner-scripts.test.sh`:
   - matrix rows, one per admitted stage:

     ```text
     token-rotation access true hetzner - - - absent need
     token-rotation host true hetzner dns - - tunnel need
     token-rotation tunnel_up true hetzner dns - - tunnel need
     ```

   - the Terraform stub accepts `show -json` without a plan file and answers with a state fixture; it keeps refusing any
     other form;
   - rows: refused at `none`; planned at `access`; applied with a changed secret; `unchanged`; `unreadable`; a failing
     state `show`; TERM during the apply; and one row that greps the whole output for the fixture secrets and finds none.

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
   absent is refused; equal values pass.
4. **SHIP-2.** For `--apply` only, after the argument and tree checks and before the mint, create
   `$WORK_ROOT/result.<UTC>.<set>.<random>` with `mktemp` (mode 0600). Refuse the run if that fails. Then:
   - print its path once;
   - `say` and `die` also append their line to it. `tf_errors`, the server lines and every log stay out;
   - add keyed lines: `set=`, `plan_tree=`, `started=`, `minted_slug=`, `apply=started|completed|failed`,
     `revoke=done|pending|failed|not_needed`, `secret=changed|unchanged|unreadable|not_checked`, and `exit=<rc>` as the
     last line of `cleanup`;
   - a file without an `exit=` line means that the run was killed.
   Rows: a completed host apply holds the slug, `apply=completed` and `exit=0`; a run whose stderr is closed after HUP
   still leaves the full file; a failed apply holds `apply=failed`; a SIGKILL leaves no `exit=` line; no fixture secret
   appears in any result file; a plan-only run creates no file; two runs leave two files.
5. **SHIP-3.** `factory_tf apply -input=false -no-color -lock-timeout=5m "$1/plan.tfplan"`, with a comment that
   `use_lockfile = false` makes it inert today. Update the stub's exact argument check in the same commit.
6. Raise `RS_MIN_CASES`, `RCS_MIN_STATIC` and `RCS_MIN_TOTAL` to the counts that the suites print at the end. The rule in
   the file is zero slack.

### Phase 4: the purge Workflow (P8)

1. `worker/test/runner-purge-workflow.test.ts` first:
   - T4: with a script of one early acknowledgement and then `ACK`, the instance ends `runner-acknowledged` with 2
     attempts, the receipt is acknowledged, and no `runner_purge_unacknowledged` event is emitted;
   - give-up: with an early acknowledgement and a deadline that allows no second attempt, there is one error event with
     reason `acknowledged_before_erase` and the result is `runner-unacknowledged`;
   - early acknowledgement, then 503 until the deadline: reason `deadline_exceeded`;
   - replay: a second run of the same instance makes no further purge call and stores the same receipt;
   - an acknowledged receipt of the current cycle that this instance did not write: the event is exactly
     `{ tenantIdHash, attempts: <stored>, receipt: "earlier" }`;
   - a throw after an early acknowledgement: the final catch does not claim `instanceResult: "runner-acknowledged"`.
2. `worker/src/runner-purge-workflow.ts`:
   - the `writeReceipt` port returns `{ result, attempts, lastAt }`. `writeRunnerPurgeReceipt` already returns all three;
   - `finish` takes the step name. An acknowledged attempt `i` writes in `purge-receipt-<i>`; the final write keeps
     `purge-receipt`. Step results are memoised by name, so a shared name would replay the first answer;
   - when the stored result is not acknowledged: clear `instanceResult`, set `lastReason = "acknowledged_before_erase"`
     and fall through to the existing backoff. Do not prefix that reason with `deadline_exceeded:`;
   - when `stored.lastAt !== lastAtIso`, emit the reduced event of D7;
   - header (V-2): "An acknowledged instance emits the event of the receipt as stored. An instance that gives up always
     emits `runner_purge_unacknowledged`; `storedResult` says what the receipt reads." Add one sentence on the new attempt.
3. `apps/factory-runner/test/worker-runner.integration.test.ts`: its `writeReceipt` double returns the three fields. The
   assertions on `attempts` and `erasedOps` stay.
4. Rebuild and check: `bun apps/factory-orchestrator/worker/scripts/build-worker.ts`, then the same with `--check`.
   Commit the bundle in the same commit as the source. It is not deployed by this PR.

### Phase 5: documents

1. `cloudflare-service-token-rotation.md`, section "Factory runner token": replace the **Rotation** bullet with the
   procedure below, and correct the sentence that `client_secret_version` is missing. State that the path is unproven live.
   1. **Which change.** A renewal near expiry is `POST /refresh`, which keeps the secret and plans no change. A rotation
      replaces the secret. A rotation is not proven to move `expires_at`, so read it afterwards.
   2. **Before the PR.** Run `runner_apply steady` and apply what it lists. A merged, unapplied bump blocks every other set.
   3. **The PR.** In one commit set `client_secret_version` to the next integer and `previous_client_secret_expires_at` to a
      UTC literal. Choose an overlap that covers the merge, the apply and the restart of each holder. For a leaked secret use a
      past time; whether the API takes it in the same request is unproven, so check it. Until then, §7.2 of the cutover
      runbook (delete the token) is the proven way to end access at once.
   4. **The apply.** `runner_apply --preflight token-rotation`, `runner_apply token-rotation`, then
      `--apply <path>` under the authorization hold. The wrapper says `secret=changed`.
   5. **Verify.** At `access` there is no hostname, so the state comparison is the only check. From A3 on, run
      `runner-access-jwt-probe.sh` as well.
   6. **Repair table.** Failed apply (F), failed Doppler write (G): bump again in a new PR; this is the engineering ruling
      that §3.0 of the cutover runbook asks for. Clean first apply with an unchanged secret (E): do not bump again; treat the
      Doppler pair as dying at the committed expiry; build a replace set, or use `rollback-access-to-none` and back up.
   7. **Never:** Cloudflare's `/rotate` endpoint; removing the attributes while the token exists; lowering the version.
      After a teardown, the PR that creates the token again starts with neither attribute.
2. `adr-344-factory-runner-tunnel-cutover.md`:
   - §3.0: the new set in the gate list; the result file (path, keys, meaning of a missing `exit=` line, lost at reboot);
     the "After a failed apply" paragraph points to the repair table for `token-rotation`;
   - §3.2: a **Rehearse one rotation** step after A1, with its authorization hold and its `Gate:` (`secret=changed`);
   - §5: Apply B requires that rehearsal, and the PR of #14327 adds the Worker row to `token-rotation`;
   - §6 item 6 (V-3): use an unused `tenant-staging-dr-*` tenant; read the receipt and note its `lastAt` before the second
     erase; the #14327 drill variant (tooling (iv)) provides the commands that read the R2 object and send one signed erase;
   - "Diagnosis" step 2: `acknowledged_before_erase` now means that the instance also had no later acknowledged attempt
     before it gave up. The remedy, a repeated signed erase, stays. Add `receipt: "earlier"`.
3. `ADR-352`: correct the V-1 sentence in the 2026-12-25 addendum, and add an addendum of 2026-12-26 (below).
4. `runner-access.tf` header, `main.tf` and other comments that list the sets: read each and add the set where the list
   claims to be complete.

### Phase 6: verify and hand over

1. Light local checks, each under `systemd-run --user --scope -p CPUQuota=200% -p MemoryMax=4G`, in parallel where
   independent: `terraform fmt -check -recursive`; `main.test.sh`; `runner-scripts.test.sh`; `bun test` for the Worker
   and for `apps/factory-runner`; `build-worker.ts --check`; `bash -n` and shellcheck on the edited scripts. State the
   Terraform version of each result. CI runs the full battery with 1.10.5.
2. Run `terraform validate` with the bumped form (version 2 and an expiry) in a scratch copy, not in the tree.
3. Push, keep the draft, run the review. Review seats run no `gh`, `doppler` or `ssh`.
4. Post to #14501 and #14460 which items landed, and to #14327 the two preconditions (rehearsal, Worker row). For SHIP-3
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
**Assessment:** the CTO agent ruled on nine forks and two follow-ups on 2026-12-26. Its main risk is that a rotation can
report success and change nothing. D4 and the rehearsal answer it.

Product, legal, marketing, sales, finance, operations and support: no implication. No UI file changes. The purge change
keeps the hash-only parameters and step results, and adds no personal data, no store and no recipient, so the GDPR gate's
triggers do not fire. No legal document states the retry rule that changes.

## Infrastructure (IaC)

### Terraform changes

`runner-access.tf` gets a comment only; `terraform plan` output for this root does not change. No new resource, provider,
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
    detection: "secret comparison after the apply; result file line secret=unchanged"
    alert_route: "exit code 1 to the attending session"
  - mode: "the token rotated and the Doppler write failed (case G)"
    detection: "terraform apply fails; result file line apply=failed"
    alert_route: "exit code 1 to the attending session; repair table in the rotation runbook"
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
    evidence: "scripts/encryption-posture-ledger.json, the R2 rows with mechanism provider-managed:Cloudflare-R2-SOC2-Type-II (retrieved 2026-12-02)"
    defends_against: "physical-media compromise of stored objects in Cloudflare's infrastructure"
    does_not_defend: "a leaked state key pair: the state holds the client secret in cleartext"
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
    does_not_defend: "a stolen Access service token together with FACTORY_RUNNER_DISPATCH_HMAC_SECRET"
    disclosed_as: not-publicly-claimed
```

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-352 (no new ADR). Addendum 2026-12-26 (#14450) records: the `token-rotation` set, its stages and its version
rule; the check after the apply and why success alone is not evidence; the evidence limits and the rehearsal before
#14327; the replace set as the rejected alternative with its trigger; the result file (D8); the new purge attempt (D6) as
an amendment of A10. In the 2026-12-25 addendum, the V-1 sentence becomes: "An acknowledgement of a purge that started
before the current erase is never stored as an acknowledgement. Unless the receipt of the current cycle is already
acknowledged, the instance purges again within its deadline; the event has reason `acknowledged_before_erase` if it gives
up there." The last clause differs from the issue's text because D6 changes the behaviour.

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
`runner-expected-sets.json`, plus the version and expiry of the token row. The single chokepoint is
`runner-plan-shape.sh`, which `runner-apply.sh` calls on the plan run, on `--apply` and on a minted re-plan.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | drop the Doppler row (cases D and G) | RED |
| 2 | add a third update, `doppler_secret.runner_worker_access_client_id[0]` | RED |
| 3 | version 2 to 1 with both rows present (case H) | RED |
| 4 | version 2 to 2 with both rows present | RED |
| 5 | version missing or a string on either side | RED |
| 6 | expiry missing or null after the change | RED |
| 7 | token row as `["create","delete"]` | RED |
| 8 | own dispatch: every row is `no-op`, so zero pairs are compared | RED |
| 9 | the same rotation plan judged as `steady` | RED |
| 10 | must pass, not the canonical row: version 2 to 4, expiry in the past, extra computed keys, reversed row order | PASS |
| 11 | harness: a sandbox copy of the script without the version rule admits row 3, so the row's fixture separates the two | RED |

### Guard 2 — static rules in `tests/runner-closed-sets.sh`

**Property.** The committed set names every resource that reads the token's client secret, and the rotation attributes are
literals.

**Assembly.** All resource blocks of all `*.tf` files of the root, with comments stripped, read by the parser that the file
already uses; the `token-rotation` rows of the JSON; the token block's two attributes. References through a local are
not followed; Guard 1 refuses such a plan at the attended run.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | a `secret_text` binding in `worker.tf` references `client_secret` and the set is unchanged | RED |
| 2 | a second `doppler_secret` with `count` references it after a compliant first | RED |
| 3 | the set loses its Doppler row | RED |
| 4 | the set gains `doppler_secret.runner_worker_access_client_id[0]`, which reads only `client_id` | RED |
| 5 | `previous_client_secret_expires_at = timeadd(timestamp(), "24h")` | RED |
| 6 | `client_secret_version = var.runner_secret_generation` | RED |
| 7 | own dispatch: the reference pattern matches nothing (token renamed), so the derived set is only the token | RED |
| 8 | must pass, not the canonical tree: version 3 with a UTC literal, and a comment that names `client_secret` | PASS |
| 9 | harness: a set in the JSON without a baseline row in R5 | RED |

### Guard 3 — the secret comparison after the apply

**Property.** `runner-apply.sh token-rotation --apply` exits 0 only if the token's client secret in the state after the
apply differs from the one before it.

**Assembly.** The reviewed plan's `.change.before.client_secret` of the token row; the state's `client_secret` read by
`factory_tf show -json` after the apply; the one `case "$SET"` arm after `apply_saved`; the signal exit before it.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | the state fixture keeps the old secret (cases E and F) | RED |
| 2 | the state fixture has no `client_secret`, or an empty one | RED |
| 3 | the state `show` fails | RED |
| 4 | own dispatch: the arm for `token-rotation` is removed, so the check never runs | RED |
| 5 | the check moves before `apply_saved`, so it reads the state before the change | RED |
| 6 | a second token in the state (`factory_staging_dispatch`) has a changed secret and the runner token does not | RED |
| 7 | must pass: a changed secret, with other resources in the state in another order | PASS |

### Guard 4 — the dispatch mode of the minted re-plan

**Property.** A minted re-plan is applied only if its `factory_dispatch_mode` value equals the reviewed plan's value.

**Assembly.** `.variables.factory_dispatch_mode.value` of the two plan JSON files in the one minted branch of
`runner-apply.sh`. A set that mints nothing applies the reviewed file itself.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | reviewed `staging_sink`, re-plan `hetzner_tunnel` | RED |
| 2 | reviewed value set, re-plan without the variable | RED |
| 3 | own dispatch: the comparison is deleted and the change lists are equal | RED |
| 4 | must pass: the variable is absent in both plans (today) | PASS |
| 5 | must pass: `hetzner_tunnel` in both | PASS |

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
| Derived static set guard | "for example whether client_id or a Worker binding also moves" | asked |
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

- [ ] AC1. `runner-expected-sets.json` holds `token-rotation` with exactly the two update rows, and Guard 1 rows 1 to 11 and
      Guard 2 rows 1 to 9 behave as the matrices say in `main.test.sh`.
- [ ] AC2. `runner-access.tf` sets neither `client_secret_version` nor `previous_client_secret_expires_at`; its comment
      names both and the procedure.
- [ ] AC3. `runner-apply.sh token-rotation` is refused at stage `none` and planned at `access`, `host` and `tunnel_up`
      with exactly the credentials of its matrix rows.
- [ ] AC4. Guard 3 rows 1 to 7 behave as stated, and no fixture secret appears in any output or result file.
- [ ] AC5. AS-19: both `pending revoke` texts carry a `--since` with the apply start (`since_ok` rows).
- [ ] AC6. TDE-2: the changed row goes red when `START="$(utc_now)"` is deleted from a sandbox copy, and the number of
      rows that it contributes is unchanged.
- [ ] AC7. SHIP-1: Guard 4 rows 1 to 5 behave as stated; rows 1 and 2 revoke the new slug.
- [ ] AC8. SHIP-2: the six result-file rows of Phase 3 item 4 pass.
- [ ] AC9. SHIP-3: the apply call carries `-lock-timeout=5m` before the plan path, with the comment on `use_lockfile`.
- [ ] AC10. The purge tests of Phase 4 item 1 pass, and `build-worker.ts --check` exits 0 on the committed bundle.
- [ ] AC11. V-1, V-2 and V-3 are in the ADR, the source header and the runbook.
- [ ] AC12. The rotation runbook holds the seven parts of Phase 5 item 1, says "unproven live", and no longer says that no
      in-place path exists. The cutover runbook holds the rehearsal with its hold and the two Apply B preconditions.
- [ ] AC13. `RS_MIN_CASES`, `RCS_MIN_STATIC` and `RCS_MIN_TOTAL` equal the counts that the final runs print.
- [ ] AC14. CI is green with Terraform 1.10.5. The PR body has `Closes #14450`, `Ref #14460`, `Ref #14501`, `Ref #14503`.
- [ ] AC15. PR #14706 is merged and `main` is merged into this branch before the PR is marked ready.

### Post-merge

- [ ] AC16. Comments on #14501, #14460 and #14327 as Phase 6 item 4 says (through `gh`, by the agent).

No apply follows from this merge. The rehearsal belongs to the A1 session under its own hold.

## Test Scenarios

- Given stage `access` and a merged bump to version 2, when the plan runs, then the set is admitted and the expiry printed.
- Given a merged removal of the attributes after version 2, when the plan runs, then it is refused with "2" and "1".
- Given an apply that succeeds and a state that keeps the old secret, when the wrapper ends, then it exits 1, says
  COMPLETED, and the result file reads `secret=unchanged`.
- Given a host apply with a closed terminal, when it ends, then the result file names the new slug and the exit code.
- Given an erase that lands while a purge attempt is on the wire, when that attempt is acknowledged, then the instance
  purges again and the stored receipt is acknowledged with a `lastAt` after the erase.

## Risks

| Risk | Answer |
|---|---|
| The real `PUT` returns no `client_secret` (case E) | exit 1 from the comparison; rehearsal at `access`; replace set as the next step |
| The suite grows while its duration row is a floor row | merge gate on #14706; the new rows reuse the existing stubs |
| A merged bump blocks other sets | runbook: `steady` first, then the bump, applied at once |
| The new purge attempt loops | it uses the existing backoff and deadline; results and start times are memoised |
| `say` writes a secret into the result file | `say` never prints a value today; one row greps every result file for every fixture secret |
| The result file vanishes with the tmpfs | stated in the runbook; `mint-runner-read-token.sh --count` stays the fallback |

## Out of Scope

Issue #14440, issue #14327 (Apply B and the Worker binding), the Article 30 comment of #14460, #14550 and #14541.

## References

- [item-3-evidence.md](../specs/feat-one-shot-14450-runner-access-token-rotation/item-3-evidence.md)
- Cloudflare API, update a service token: <https://developers.cloudflare.com/api/resources/zero_trust/subresources/access/subresources/service_tokens/methods/update/>
- Cloudflare One, service tokens: <https://developers.cloudflare.com/cloudflare-one/access-controls/service-credentials/service-tokens/>
