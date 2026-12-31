---
title: "chore(factory-runner): commit runner stage access (A1) and give the Terraform tests their own baseline"
type: chore
date: 2026-12-31
slug: chore-factory-runner-a1-access-stage
branch: feat-one-shot-14503-a1-access-stage
issue: 14503
pr: 15061
lane: cross-domain
priority: p2-medium
domain: engineering
brand_survival_threshold: none
requires_cpo_signoff: false
---

# Commit factory-runner stage `access` (A1)

Ref #14503. Never `Closes`: the issue stays open until A3 is verified.
Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

This is the A1 stage PR of ADR-352 (runbook `adr-344-factory-runner-tunnel-cutover.md` §3.2). It commits
`runner_stage = "access"` and `runner_enabled = true`. The merge applies nothing. The attended A1 apply reads these values
from `main` later, through `runner-apply.sh`.

`terraform test` loads the committed `runner.auto.tfvars`, so at stage `access` the runs that set no stage themselves
fail on `runner_guard`. The test files therefore get their own baseline.

> **MERGE HOLD.** Do not merge, enqueue or arm this PR for auto-merge until Apply 0 has run and been verified.
> `stage_check` in `runner-apply.sh` refuses the set `none` once `access` is on `main`, so an early merge makes Apply 0
> impossible until a revert PR lands. No record of Apply 0 was found; the owner has been asked. **The PR stays a draft
> until then**, because draft status is the hold that every session sees.

## Operator Holds

- Hold: Operator-authorizes: Apply 0 before this PR merges: `runner_apply --preflight none`, then `runner_apply none`, then `runner_apply none --apply <path printed by the plan>`, then the §3.1 verification

Remove this line only when the Apply 0 result file ends `exit=0` and the §3.1 checks pass, not when the go is given. If the
owner shows that Apply 0 already ran, record that evidence on #14503 and remove the line on the same terms. If the result file
does not end `exit=0`, do not retry: follow "After a failed apply" (§3.0) and get a ruling on #14503.

Carried forward on #14503 and not a hold of this PR, because both acts can only run after it merges: the A1 apply
(`runner_apply access --apply <path>`) and `create-betterstack-source.sh`. Each needs its own typed go (§3.2). The next PR
that depends on A1, the token rehearsal, carries the A1 apply as its hold.

## Files to Edit

All under `apps/factory-orchestrator/infra/`:

| File | Change |
|---|---|
| `runner.auto.tfvars` | `runner_stage = "access"`, `runner_enabled = true`. The other six values stay, `cx23` and `hel1` included. |
| `tests/runner-stages.tftest.hcl` | In the file-level `variables` block: `runner_stage = "none"`, `runner_enabled = false`, `runner_commit_sha = null`, `runner_betterstack_ingest_host = null`, under a one-line comment that does not name the tfvars file (see below). |
| `tests/supabase-pin.tftest.hcl` | The same block. |
| `tests/tf-1.11/runner-render.tftest.hcl` | The same block, for uniformity only: both runs in this file already set all four values. |

The review added one document: the runbook `adr-344-factory-runner-tunnel-cutover.md` (§2.2 item 2 and §3.2) now cures a capacity FAIL
in a separate tfvars PR. Nothing is created beyond this branch's plan and spec files.

**The prepared patch needs one correction.** Its comment names `runner.auto.tfvars`, and row 6d of
`apps/web-platform/infra/pr-plan-inert-tfvars.test.sh` refuses `.auto.tfvars` in every tracked file that it does not list
(1 of 93 assertions fails, measured). Use this comment in all three files:

```hcl
  # Baseline of every run, whatever stage is committed: a run that needs a stage sets it itself.
```

With that wording **no fifth file is needed**, see Measurements. The alternative, three new entries in that suite's list, would be a
fifth file.

## Implementation

1. Check that the base has not moved under the patch: `git diff --stat 242eedf6a5 origin/main -- apps/factory-orchestrator/infra`
   lists none of the four files. If it does, rebase the patch by hand.
2. RED: change `runner.auto.tfvars` only and run `terraform test` with 1.10.5. Expect 11 passed, 2 failed, 25 skipped.
3. GREEN: reset the tfvars, then make the edits in the table above, with the corrected comment. Expect 38 passed, 0 failed.
4. Run the acceptance checks, push, and write the PR body (AC7). Leave the PR a draft.

## Measurements

| Check | Terraform | Result |
|---|---|---|
| `terraform test`, `main` | 1.10.5 | 38 of 38 (brief) |
| `terraform test`, stage `access`, no baseline | 1.10.5 | 11 passed, 2 failed, 25 skipped (brief) |
| `terraform test`, baseline, tfvars at `none`, `access`, `host`, `tunnel_up` | 1.10.5 | 38 of 38 each (brief) |
| Render twin `tests/tf-1.11`, tfvars at `none` and `host` | 1.17.3 | 2 of 2 (brief) |
| Full `bash main.test.sh`, `a1.patch`, stage `access` | 1.10.5 | 349 passed, 0 failed, rc 0 (this planning run, scratch clone) |
| `terraform test` and `terraform fmt -check -recursive`, corrected patch, stage `access` | 1.10.5 | 38 of 38, and clean (this planning run) |
| `pr-plan-inert-tfvars.test.sh`, `a1.patch` as prepared | 1.10.5 | **1 of 93 failed**, row 6d (this planning run) |
| `pr-plan-inert-tfvars.test.sh`, corrected patch | 1.10.5 | pass (this planning run) |

- The full run matters because `--guard-only` (279 rows) skips the Terraform-backed rows R2 to R5, and CI runs them. They
  copy the root without `runner.auto.tfvars` or use a fixture, so the committed stage does not reach them.
- `scripts/runner-scripts.test.sh` writes its own `runner.auto.tfvars` in a sandbox, so the stage does not reach it either
  (535 passed, 0 failed, on 3e323a7fd5).
- CI does not run the render twin (1.10.5 < 1.11), so the local run is its only check.

## Merge conditions

All of these hold just before the merge:

1. **Apply 0 is verified** (`## Operator Holds`). Copy its result line, `exit=0` and the app tree id (`set none on app tree <id>`)
   to #14503 at once, because the result file is on a tmpfs.
2. **The committed type has capacity at the committed location.** `runner_apply --preflight none` printed
   `preflight ok: <type> available at <location>` at most 24 hours before the merge; otherwise run it again, with its own go. On a
   FAIL, stop. A separate PR changes only the type or location, `cpx12` at `hel1` first; a location change needs
   `soleur:legal:clo` first. Before this merge, that PR starts from `main` at stage `none`; then rebase this branch and repeat the
   preflight. After this merge and before the A1 apply, it keeps stage `access`; then run `--preflight access`. If no allowed pair
   has capacity, wait and probe again. A type or location change also edits, in the same PR, the literals it breaks. Location:
   `stage_access`, `stage_host` and row R1m19. Type: `stage_host` and row R1m21.
3. **No Worker change since the last apply.** The `access` set admits no Worker update and `steady` admits no runner row, so no set
   admits a plan with both (§3.0). This check needs no credential:

   ```bash
   top="$(git rev-parse --show-toplevel)"
   git -C "$top" fetch origin main
   git -C "$top" diff --name-only <last applied app tree> origin/main:apps/factory-orchestrator -- worker/dist ':(glob)infra/*.tf' infra/.terraform.lock.hcl
   ```

   The tree is the one of the newest apply that ended `exit=0`: Apply 0, or a later `steady`. Whatever the diff shows, run the
   `runner_apply steady` plan just before the merge (§3.0). An empty change list passes. If it lists changes, apply them with their
   own typed go and wait for `exit=0`. If it is refused, stop and get a ruling on #14503. The diff needs no credential and only gives
   an early warning, before and after the merge.
4. **The static window passes on current `main`.** With `origin/main` merged into this branch, `main.test.sh --guard-only` exits 0.
   A new digest in `apps/web-platform/Dockerfile` without the matching `runner_base_image_digest` default blocks every set,
   `steady` included (§3.0), and `validate` is not a required check, so such a mismatch can be on `main`.
5. **The heartbeat exists live.** In the newest `scheduled-terraform-drift.yml` run, at most 24 hours old, the step
   `Reconcile live heartbeats` printed `SOLEUR_HEARTBEAT_RECONCILE_OK surface=heartbeats`, which means that every declared heartbeat
   is live. If another heartbeat has a mismatch, that line is missing; then the step must have printed
   `SOLEUR_HEARTBEAT_RECONCILE_MISMATCH` lines, none of them for `soleur-factory-runner-stg`, and no `UNREACHABLE surface=heartbeats`
   or `ERROR` line. If the heartbeat is absent, do not merge: apply `apps/web-platform/infra` first. The run of 2026-12-31 06:00 UTC
   printed `checked=23 live=23`.

**Condition 3 stays open until the A1 apply ends `exit=0`.** Open PR #15026 changes both Worker bundles. Preferred order: #15026
merges before Apply 0. If it is not ready then, it waits until the A1 apply ends `exit=0` and goes out with `steady`. It must not
merge between this merge and the end of the A1 apply. If it does and no A1 apply has started (no result file holds
`apply of set access started`), use the §3.0 recovery: restore the tfvars by PR, `steady`, land this change again. If an A1 apply
started and did not end `exit=0`, or was killed, do not restore the tfvars: follow "After a failed apply" (§3.0). Nothing enforces
this, so note it on #15026.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing. The owner sees a refused Apply 0 or A1 plan on the staging runner and needs one more PR.
- **If this leaks, the user's data is exposed via:** no path. The two changed values are a stage name and a boolean, already public in the runbook.
- **Brand-survival threshold:** none
- threshold: none, reason: the diff changes two committed non-secret inputs and three test files of a staging root, the merge applies nothing, and no customer data reaches the runner before #14327.
- **Threshold decision (challengeable):** `none` and not `single-user incident`, because every live effect waits for a separate typed go.

## Observability

```yaml
liveness_signal:
  what: "the committed stage in runner.auto.tfvars; no process runs before A2, whose heartbeat betteruptime_heartbeat.factory_runner_stg exists paused"
  cadence: "per runner-apply.sh run"
  alert_target: "the attended session, by a named refusal and a non-zero exit"
  configured_in: "apps/factory-orchestrator/infra/scripts/runner-apply.sh (stage_check)"
error_reporting:
  destination: "runner-apply.sh stderr and its result file under $XDG_RUNTIME_DIR/factory-runner-apply; no Sentry, because this PR adds no running code"
  fail_loud: "refused: set none needs runner_stage = \"none\" committed (found \"access\")"
failure_modes:
  - mode: "merged before Apply 0"
    detection: "stage_check refuses the set none before any plan"
    alert_route: "the attended session"
  - mode: "stage above none with runner_enabled = false"
    detection: "the runner_guard precondition fails every plan"
    alert_route: "the attended session"
  - mode: "Worker bundle changed since Apply 0"
    detection: "the Merge conditions diff; after the merge, Guard 1 (runner-plan-shape.sh) refuses the plan"
    alert_route: "the attended session"
logs:
  where: "GitHub Actions run of infra-validation.yml; result.* file of an apply"
  retention: "Actions default; the result file until reboot or the end of the last login session, so its outcome is copied to #14503"
discoverability_test:
  command: grep -E "^runner_(stage|enabled) " apps/factory-orchestrator/infra/runner.auto.tfvars
  expected_output: "access"
```

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "runner.auto.tfvars: runner_stage = "access", runner_enabled = true. Nothing else changes" | Files to Edit row 1, AC2 | mapped |
| 2 | "the file-level variables block sets the baseline" | Files to Edit rows 2 to 4, AC3 | mapped |
| 3 | "The plan and the PR body must state the hold." | MERGE HOLD, Operator Holds, AC8, AC9 | mapped |
| 4 | "a "steady" apply must come before A1 (the "access" set admits no Worker update). Record that too." | Merge conditions item 3 | mapped |
| 5 | "If you find another file that must change for CI to pass at stage access, say so in Decisions with the evidence." | Files to Edit (none, with the corrected comment), Measurements | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Files to Edit | "exactly four files under apps/factory-orchestrator/infra" | asked |
| Merge condition 1 | "until Apply 0 has run and been verified" | asked |
| Merge condition 2 | — | inferred — justification: runbook §2.2 item 2 makes this PR the last place where type or location can change |
| Merge condition 3 | "if any bundle change merges between Apply 0 and A1" | asked |
| Merge condition 4 | — | inferred — justification: §3.0 says that a digest mismatch on `main` blocks every set, so the A1 apply could not follow the merge |
| Merge condition 5 | — | inferred — justification: the A1 preflight needs the live heartbeat, and Apply 0 never checks it (CTO ruling R5) |
| Corrected comment, AC6 | — | inferred — justification: the prepared wording fails a CI suite, measured |
| PR stays a draft | — | inferred — justification: a hold written only in the PR it protects is invisible from other checkouts (learning 2026-11-08) |

### Split Assessment

- Subsystems touched: 1 — `apps/factory-orchestrator`
- Planned files: 4 | Estimated changed lines: 22
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

Run every command from the repository root unless it names a directory. Before the PR may leave draft:

- [x] AC1: `git diff --name-only origin/main...HEAD -- . ':!knowledge-base'` prints exactly the four files.
- [x] AC2: `git diff -U0 origin/main...HEAD -- apps/factory-orchestrator/infra/runner.auto.tfvars` changes two lines only, to `runner_stage = "access"` and `runner_enabled = true`.
- [x] AC3: `git diff -U0 origin/main...HEAD -- apps/factory-orchestrator/infra/tests` removes no line, adds the four baseline assignments once per file, and adds no text `.auto.tfvars`.
- [x] AC4: in `apps/factory-orchestrator/infra` with Terraform 1.10.5, `terraform test` prints `38 passed, 0 failed` and `terraform fmt -check -recursive` is clean.
- [x] AC5: there with Terraform >= 1.11, `terraform test -test-directory=tests/tf-1.11` prints `2 passed, 0 failed`. CI never runs this one.
- [x] AC6: `bash apps/web-platform/infra/pr-plan-inert-tfvars.test.sh` passes.
- [ ] AC7: on the pushed head, every job of the `infra-validation.yml` run is green, read by name, `validate (apps/factory-orchestrator/infra)` and all `deploy-script-tests` legs included. They are not required checks, so a mergeable PR does not prove them.
- [x] AC8: the PR body says `Ref #14503` and has no closing keyword for it, states the merge hold and its reason, the #15026 rule, and that the merge applies nothing.
- [ ] AC9: the five merge conditions hold, with the evidence on #14503. Until then `gh pr view 15061 --json isDraft,autoMergeRequest` shows `true` and `null`.

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** three CTO rulings, recorded in `knowledge-base/project/specs/feat-one-shot-14503-a1-access-stage/decision-challenges.md`:
accept the lost implicit coverage, record only Apply 0 as a hold, and always run the `steady` plan just before the merge (T3 as
amended in review). The other rulings on the review findings are rows R1, R2 and R4 to R7 there.

## Risks

- **Lost implicit coverage (accepted).** The tests no longer plan the committed pair, so a stage above `none` with
  `runner_enabled = false` would pass CI. `runner_guard` still refuses it at every plan, and `refuse_stage_without_enabled`
  tests that rule. The inheritance was not a usable check: it failed a correct `access` pair.

## Gates that do not apply

- Architecture decision: none. ADR-352 already defines the stages.
- Encryption posture: this PR adds no store or connection. The volume that the A1 apply creates, and the runner's connections,
  already have rows in `scripts/encryption-posture-ledger.json`.
- Guard contract, task design, UI, GDPR: no such surface.

## Open Code-Review Overlap

#14541 (HCL comment-strip awk copied across five suites) names files under this root, but none of these four. Acknowledged; it
needs its own change.

## Research Insights

- **Premise validation (2026-12-31):** #14503 and #15026 are open, and #15026 touches none of the four files. The F23 heartbeat
  PR #14530 merged on 2026-12-22; the A1 preflight proves that the heartbeat exists.
- **Properties:** the attended A1 apply can read stage `access` from `main`; the tests give the same result at every committed stage.
- **Learning:** `2026-11-08-a-hold-that-lives-only-in-the-pr-it-protects-holds-nothing-and-a-shell-text-matcher-needs-allow-rows.md`
  ("Draft status was the only hold that worked in every checkout").
- **Deepen pass (2026-12-31):** two review seats (architecture with a check of each claim against the code, and simplicity), not the
  full panel, because the change is four data-only files. They found the comment that fails row 6d, merge condition 4, and
  the directory-dependent `git diff` in condition 3.

## Constraints for the work phase

- No `terraform apply`, no plan against real state, no Hetzner resource and no Doppler secret read without a typed go for
  each command. A Doppler probe uses an invalid token against a name that does not exist.
- CI is the gate for the full battery only. Pre-ready checks, the ratchet lane and its workflow suites run locally under
  `systemd-run` (2 cores, 4 GB), one lane at a time, started only when the load is below 16. No test is dropped to save time.
- `Review-Evidence` uses the machine format. Review seats run no `gh`, `doppler` or `ssh`.

## References

- Runbook: `knowledge-base/engineering/operations/runbooks/adr-344-factory-runner-tunnel-cutover.md` §2.2, §3.0, §3.1, §3.2
- ADR: `knowledge-base/engineering/architecture/decisions/ADR-352-factory-runner-execution-engine-and-runner-contract.md`
