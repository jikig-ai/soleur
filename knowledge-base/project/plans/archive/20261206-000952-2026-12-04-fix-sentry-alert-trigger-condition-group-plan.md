---
title: "fix(sentry): dsar_workspace_source_unavailable rejected at create because event_frequency_count is not a workflow trigger"
date: 2026-12-04
slug: fix-sentry-alert-trigger-condition-group
branch: feat-one-shot-13559-sentry-frequency-condition
issue: 13559
lane: cross-domain
type: fix
priority: p1
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

## Enhancement Summary

**Deepened on:** 2026-12-04
**Sections enhanced:** 6 (Guard 5 solution, Research Insights baselines, Observability, User-Brand Impact, Phase 4
rollback, Acceptance Criteria/Test Scenarios via the plan-review pass)
**Agents used:** plan-review panel (DHH, Kieran, code-simplicity, architecture-strategist, spec-flow-analyzer, CTO
devex), sharp-edges catalogue pass, advisor consult, user-impact-reviewer, citation verifier, verify-the-negative /
post-edit self-audit pass. Context7 not queried: the provider schema was read from the pinned 0.15.7 generated source
and the provider docs of v0.15.7 and v0.18.0, which is stronger evidence than latest-version docs.

### Key Improvements

1. Guard 5's predicate was prototyped in jq and run against a synthesized fixture for every matrix row; outcomes are
   recorded beside the design, including the own-dispatch row that must make Guard 5 (not Guard 2) error.
2. `#13559` is referenced, not closed, by the PR: the workflow closes its own auto-filed issue on a green apply.
3. The constraint's recipes live in one README section; the threshold recipe is marked blocked on the projection's
   `condition_kinds` mapping (#13563 scope).
4. The discoverability probe prints only the latest push run's conclusion (`failure` today, `success` after the fix)
   and passes Check 10's verb and shell-metacharacter gates.

### New Considerations Discovered

- Guard 5 can freeze the whole Sentry root when any legacy rule plans a write (editor change, unknown monitor id,
  provider bump); the remedy is migrating that rule in the blocking PR.
- The repair apply of a drifted user-protecting legacy rule (art17) is refused by Guard 5; that drift is a
  single-user incident to migrate the same day.
- The gap count must be windowed to the workflow's `dateCreated` and re-run on rollback.

## Overview

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

The Sentry infra apply on `main` fails at create time for one new alert rule. Sentry's workflow API now checks
that every trigger condition belongs to the trigger handler group, and `event_frequency_count` belongs to the
action-filter group. This plan fixes the rule, records the constraint beside the art17 comment block, and adds a
plan-time check so the next rule with this shape is refused before apply.

Three changes, one PR:

1. `sentry_alert.dsar_workspace_source_unavailable` gets `trigger_conditions = []`. An empty trigger group fires on
   every event, so the rule still re-pages on every repeat (throttled to one email per issue per 48 minutes). Ruled
   by the CTO agent (D1).
2. A comment beside the art17 block (and a README line) records the constraint and the two native recipes.
3. Tripwire Guard 5 in `scripts/sentry-issue-alert-create-tripwire.sh` refuses, at PR time and again before apply,
   any `sentry_alert` create or update whose `trigger_conditions` carries a type outside Sentry's trigger group.
   Fixture rows land first, RED.

The 37 live rules that still store the old shape are left untouched (they still page); their migration is tracked in
#13563.

## Research Insights

### Premise Validation

- #13559 is OPEN; its only comment (deruelle, 2026-12-04) carries the root cause and the three-part fix ask.
  PR #13387 (the DSAR workspace-source PR that added the rule) MERGED 2026-12-04T14:57Z.
- Collision pre-check: the one open PR naming #13559 is #13561, this branch's own auto-created draft. No foreign run.
- `sentry_alert.dsar_workspace_source_unavailable` exists in `apps/web-platform/infra/sentry/issue-alerts.tf`
  (block directly after `art17_workspace_tree_erasure_incomplete`) and is ABSENT from live Sentry (read-only
  census below: it is the only `.tf` rule name with no live workflow). Premise holds: fix, not build.
- **Stale premise corrected: the blast radius is 37 live rules, not ~11.** The brief says "~11 existing rules with
  this shape". The live census (below) shows 37 live Terraform-managed workflows carrying `event_frequency_count`
  in `triggers.conditions`: 13 in the art17 shape (three transitions + `event_frequency_count {1h, 0}`) and 24 with
  `event_frequency_count` as their ONLY trigger. Two more (the frozen pair) carry `event_unique_user_frequency_count`,
  which is in the same (action-filter) handler group. The repo-research census agrees from the `.tf` side: 38
  `sentry_alert` blocks put `event_frequency_count` in `trigger_conditions` (14 art17-shape incl. the dsar rule, 24
  frequency-only).
- #7985 (frozen-pair native conversion) is OPEN; its premise is affected (see Deferrals).

### What Sentry's workflow API accepts now (the core question)

Sources, in order of authority:

1. **The validator that produced the 400**: getsentry/sentry commit `d2db845133` (PR #129225, merged
   2026-11-19T18:46Z, "Validate workflow condition handler groups and boolean results"). It sets
   `WorkflowValidator.triggers = BaseDataConditionGroupValidator(handler_group=WORKFLOW_TRIGGER)` and
   `ActionFilterValidator.handler_group = ACTION_FILTER`. `_validate_handler_group` in
   `src/sentry/workflow_engine/endpoints/validators/base/data_condition_group.py` raises
   `Condition type '<t>' is not a valid <group> condition`, byte-identical to the run 47359405259 error. The merge
   date sits between `origin-tls-event`'s create (2026-11-09) and this apply (2026-12-04), matching the #13559
   timeline.
2. **The handler registry**: `src/sentry/workflow_engine/handlers/condition/*.py`, each handler's base class:
   - `WORKFLOW_TRIGGER` group (`WorkflowTriggerDataConditionHandler`): `first_seen_event`, `reappeared_event`,
     `regression_event`, `issue_resolved_trigger`, `issue_resolution_change`, `every_event`,
     `new_high_priority_issue`, `existing_high_priority_issue`, `activity_type_in`, `seer_activity_trigger`.
   - `ACTION_FILTER` group (`ActionFilterDataConditionHandler`): `event_frequency_count`,
     `event_unique_user_frequency_count`, `event_frequency_percent`, `event_unique_user_frequency_percent`,
     `percent_sessions_count`, `percent_sessions_percent`, `tagged_event`, `level`, `issue_occurrences`,
     `age_comparison`, `assigned_to`, `event_attribute`, `issue_category`, `issue_type`, `latest_release`,
     `latest_adopted_release`, `issue_priority_*`, `event_seen_count`, `event_created_by_detector`.
3. **`every_event`**: `every_event_handler.py`, added by getsentry/sentry PR #121100 (merged 2026-08-03, "Add
   every_event data condition for alert triggers", user-selectable in Sentry's alert editor).
   `comparison_json_schema = {"type": "boolean"}`, `evaluate_value` returns `True` unconditionally.
4. **Evaluation order and the empty trigger group**: `src/sentry/workflow_engine/models/workflow.py`
   `evaluate_trigger_conditions` ("If there aren't any workflow trigger conditions, the workflow is considered
   triggered") and `processors/data_condition_group.py` `evaluate_data_conditions` ("if there are no conditions on
   the group, always return True"). That empty-list branch returns BEFORE the logic type is applied, so an empty
   group is triggered under `any-short` (what provider 0.15.7 always sends) as under any other type; and
   `process_data_condition_group` only short-circuits to "not triggered" when there are slow conditions and no fast
   ones, which an empty group does not have. Action filters are evaluated only for workflows whose triggers fired.
   Sentry's own `test_create__validate_triggers_empty` accepts an empty trigger list on create. Provider side
   (CTO-verified): `getCreateJSONRequestBody` builds `Triggers{LogicType: any-short, Conditions: append([]...{},
   ...)}`, a non-nil empty slice, so the wire body is `"triggers":{"logicType":"any-short","conditions":[]}`, never
   an omitted group; Sentry therefore creates a `when_condition_group` with zero conditions rather than none (and
   a workflow with NO group is also "considered triggered" per the same docstring).
5. **The same validator guards UPDATE.** PR #129225 adds `test_update_rejects_operator_condition_in_triggers`
   (PUT `/workflows/{id}/` returns 400 with the same message), and provider v0.15.7's `getUpdateJSONRequestBody`
   re-sends the full trigger list on every Update. So an in-place update of ANY of the 37 live rules (any `.tf`
   edit to that block, not only to its triggers) is rejected at apply. Stored conditions are NOT re-validated at
   evaluation time (`evaluate_trigger_conditions` does not filter by handler group), so the 37 still page today.
6. **The pinned provider**: jianyuan/sentry `0.15.7` (`apps/web-platform/infra/sentry/.terraform.lock.hcl`).
   `docs/resources/alert.md` at `v0.15.7`: `trigger_conditions` (Optional+Computed) offers ONLY `first_seen_event`,
   `issue_resolved_trigger`, `reappeared_event`, `regression_event`, `event_frequency_count`. No `every_event`.
   `action_filters[].conditions[]` DOES offer `event_frequency_count` and `event_unique_user_frequency_count`
   (example `resource-15-event_frequency_count.tf` puts it there). `internal/provider/resource_alert_impl.go`:
   `getTriggerConditions` re-sends each `legacy_trigger_conditions` string as `{type, comparison: true,
   conditionResult: true}`; `getCreateJSONRequestBody` sends an empty trigger list as `[]`; `Fill` reads an empty
   trigger list back as a known empty list and any unmodeled type into `legacy_trigger_conditions`.
7. **Newer providers do not help.** Latest release `v0.18.0` (2026-11-29) `docs/resources/alert.md`: still no
   `every_event`, and `trigger_conditions` now ALSO offers `event_unique_user_frequency_count`,
   `event_frequency_percent`, `percent_sessions_*`, every one an ACTION_FILTER type Sentry now rejects there. A
   provider bump widens the rejectable surface; it is not a fix.

### Answers to the two research questions

- **2(a) Is `event_frequency_count` accepted in `action_filters[].conditions`?** YES. It is an
  `ActionFilterDataConditionHandler` (source 2), `ActionFilterValidator.handler_group = ACTION_FILTER` admits it
  (source 1), and the pinned provider models it there (source 6).
- **2(b) With triggers = first_seen / reappeared / regression only, does the rule fire on every event?** NO. Triggers
  are evaluated first with `any-short`; action filters run only for a triggered workflow (source 4). An event on an
  already-open, already-seen issue sets none of `is_new`, `has_escalated`, or regression, so the workflow never
  reaches its action filters. Moving `event_frequency_count {1h, 0}` into `action_filters` therefore does NOT
  restore re-paging: it only adds a filter that is always true after a transition. **A combination that re-pages on
  every event does exist**: a trigger group that always fires (the `every_event` trigger, source 3, or an empty
  trigger group, source 4), then the `op` action filter, then the per-issue `frequency_minutes` throttle. That is
  the art17 shape's semantics minus the delayed-processing hop `event_frequency_count` needed as a slow condition.
  **Semantics lost: none** for the `{1h, 0}` (`> 0`) case. For a threshold (`value > 0`, e.g.
  `auth_callback_no_code_burst` 15m/3) the equivalent is an always-firing trigger plus `event_frequency_count` as an
  ACTION FILTER; that is the migration shape for the frequency-only rules (out of scope here, see Deferrals).

### Live census (read-only GET, 2026-12-04)

`GET https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/workflows/` with the IaC token from Doppler
`prd_terraform` (`SENTRY_IAC_AUTH_TOKEN`, read-only use; no POST/PUT/DELETE issued). 59 workflows:

| Trigger set | Count | Examples |
|---|---|---|
| `event_frequency_count` only | 24 | `auth-callback-no-code-burst`, `git-data-boot-warning`, `web-host-private-nic-boot-gate` |
| art17 shape (3 transitions + `event_frequency_count`) | 13 | `art17-erasure-incomplete`, `origin-tls-event` (1472932), `ops-email-delivery-failure` |
| `event_unique_user_frequency_count` (frozen pair) | 2 | `auth-per-user-loop`, `sandbox-startup-failure` |
| 3 transitions | 15 | `byok-art-33-breach`, `kb-db-error`, `cron-monitor-failure` |
| `first_seen_event` only | 3 | `byok-cap-exceeded` |
| vendor defaults (`new/existing_high_priority_issue`, `seer_activity_trigger`) | 2 | not Terraform-owned |
| `every_event` or empty | 0 | (none) |

(Counts from `jq -r '.[] | ([.triggers.conditions[]?.type]|sort|join("+"))' | sort | uniq -c` over the response;
the CTO brief said 36 from a hand count, corrected here to 37 = 24 + 13.)

Workflow 1472932 (`origin-tls-event`, `dateCreated` 2026-11-09T12:37:04Z, `dateUpdated` equal, so never PUT since)
stores `{"type":"event_frequency_count","comparison":{"value":0,"interval":"1h"}}` under `triggers.conditions`,
confirming the stored shape predates the validation and survives because nothing re-PUTs it.

### Steady-state plan on `main` (run 47359405259, apply job)

`gh run view 47359405259 --log` shows `Plan: 1 to add, 0 to change, 0 to destroy.` with the single create being
`sentry_alert.dsar_workspace_source_unavailable`, and the tripwire `PASS ... in 87 plan row(s)`. So none of the 37
live rules carrying `event_frequency_count` plans a perpetual in-place update today; Guard 5, scoped to
create/update rows, would have refused exactly the one failing write and nothing else.

Baseline: `bash tests/scripts/test-sentry-alert-adoption-guards.sh` on this branch before any edit reports
`=== 70 passed, 0 failed ===` (2026-12-04). No existing fixture carries `trigger_conditions` (they use `after:{}`, `monitor_ids`, `legacy_trigger_conditions` or a
null delete `after`), so
Guard 5's "absent counts as empty" arm keeps all 70 rows green.

Provider schema (jianyuan/sentry 0.15.7 generated resource schema, `trigger_conditions` block): the list is
`Optional+Computed`; every nested attribute (`first_seen_event` ... `event_frequency_count`, and its `value` /
`interval`) is `Optional` or `Required`, none `Computed`. So a nested `true` in `after_unknown.trigger_conditions`
can only come from an unknown config expression, never from the provider, and a literal three-transition create plans
fully known (spec-flow review gap 7 settled).

`npx vitest run test/sentry-dsar-workspace-source-alert-op-contract.test.ts` (from `apps/web-platform`) on the
same baseline: 7 passed; it pins the art17 trigger set today, so Phase 1 must turn it RED before the `.tf` edit.

### Projection / guard machinery (repo research)

- `.github/workflows/apply-sentry-infra.yml`: `plan_pr` (PR-time) and `apply` (push) both run `terraform show -json`
  and then a fixed guard sequence. `scripts/sentry-issue-alert-create-tripwire.sh` runs unconditionally in both jobs,
  before apply. Its Guard 2 (#8451) already quantifies over `sentry_alert` rows whose actions include `create` or
  `update`, and reads `legacy_trigger_conditions` only, never `trigger_conditions`.
- `tests/scripts/test-sentry-alert-adoption-guards.sh` unit-tests the tripwire with synthesized plan fixtures
  (`_row`, `_lrow`, `_plan`, `_write`) and asserts its wiring (A8/A9 both jobs, A10 before apply, A11 unconditional
  via the `GUARDS` list). Registered in `scripts/test-all.sh` via `run_suite`.
- `tests/scripts/lib/sentry-alert-projection.jq`: `trigger_kinds = lifecycle + ["event_frequency_count"]`;
  `tf_legacy_floor` errors on any legacy trigger type outside `excluded`. Verified in this session against
  synthesized fixtures: an empty `trigger_conditions` projects to `triggerConditions: []`,
  `triggerLogicType: "single"` on the tf side, and a live workflow with `triggers.conditions: []` OR
  `triggers: null` projects identically. Empty triggers need no projection change.
- `apps/web-platform/test/sentry-dsar-workspace-source-alert-op-contract.test.ts` pins the art17 trigger set
  literally (`ART17_TRIGGERS`, via `triggersOf`, whose regex needs a newline inside the brackets and so does not
  match a one-line `[]`) and the reference entry's four trigger types; both change with the fix.
  `apps/web-platform/infra/sentry/alert-reference.json` key `dsar-workspace-source-unavailable` is regenerated with
  `REGEN_CMD` in `scripts/sentry-alert-reference-gate.sh`.
- `apps/web-platform/test/sentry-git-data-pin-fault-alert-op-contract.test.ts` pins the art17 shape for the two
  art17 rules and `git_data_host_key_pin_fault`; untouched by this plan.

### Institutional learnings applied

- `2026-09-07-my-guard-pinned-the-three-attributes-the-vendor-already-refuses.md`: a guard that only restates a
  vendor refusal pins nothing. Here the vendor refusal fires at APPLY on push to `main` (a partial apply), so moving
  it to PR time has value; but the property the vendor does NOT check ("this rule still fires on every event") is
  the one the op-contract test must pin.
- `2026-09-08-my-guard-could-not-fire-and-the-sweep-stopped-at-the-gate.md`: jq/grep zero-match exits under
  `pipefail`; the new check's jq must not turn "no finding" into a silent step failure.
- `2026-07-23-terraform-destroy-guard-address-vs-physical-id-and-replace-recovery-arm.md`: partition
  `resource_changes` by action and fail closed on what is unclassified.
- `2026-05-25-terraform-show-json-leaks-sensitive-variables-into-fixtures.md` + `cq-test-fixtures-synthesized-only`:
  fixtures are synthesized, never captured plans.
- `2026-05-17-sentry-issue-alert-create-dedup-on-action-match-not-conditions.md`: POST-time exact-duplicate dedup keys
  on action shape + frequency; the dsar rule keeps its unique `frequency_minutes = 48`.
- `2026-07-15-sentry-event-frequency-threshold-unreachable-and-data-source-scope-403.md`: `event_frequency` counts the
  whole issue group; relevant to the future migration of threshold rules, not to `{1h, 0}`.

### Property List

1. P1: The DSAR workspace-source-unavailable event pages a human on every occurrence (throttled per issue),
   including repeats on an already-open issue.
2. P2: `apply-sentry-infra` on `main` succeeds again, and AC17 shows the dsar address in state.
3. P3: The next author of a rule cannot copy a shape Sentry rejects without being told before merge (PR time), not
   after (apply on `main`).
4. P4: The constraint and its reason are written where the next author copies from (the art17 comment block).
5. P5: Existing live paging rules are not changed by this PR.
6. P6: The monitoring gap is recorded for the regulator-facing record: a dated note on the #13366 row of
   `compliance-posture.md` and a counted list of affected requests (CLO musts).

### Cut List

- "Move `event_frequency_count` into `action_filters` beside the three transitions" -> meant to buy P1 -> does not
  buy it (2(b)); cut.
- "Provider bump" -> meant to buy P1/P3 -> v0.18.0 still lacks `every_event` and widens the rejectable surface; cut.
- "A new sibling lint script with its own wiring" -> buys P3 -> the tripwire already quantifies over `sentry_alert`
  create/update rows, runs unconditionally in both jobs before apply, and has a fixture suite; the existing
  chokepoint covers it (ruling D2).
- "Migrate the 37 live rules now" -> buys nothing in the property list (they page today) and violates P5; deferred
  with a tracking issue (ruling D4).
- "Re-implement the legacy-trigger refusal inside Guard 5" -> Guard 2 already refuses every create/update whose
  before/after `legacy_trigger_conditions` is non-empty; cut from Guard 5 to avoid two owners of one property.

## Research Reconciliation: Brief vs. Codebase

| Brief claim | Reality | Plan response |
|---|---|---|
| "~11 existing rules with this shape" | 37 live rules carry `event_frequency_count` in triggers (24 frequency-only + 13 art17-shape), plus the frozen pair with `event_unique_user_frequency_count` | Guard 5 is scoped to create/update rows so the 37 no-op rows pass; migration tracked in #13563 |
| "consider a pre-apply lint ... at minimum for resources not yet in state" | Sentry rejects UPDATE too (PR #129225), so "not yet in state" is too narrow: an edit to any of the 37 fails at apply | Guard 5 refuses create AND update (CTO D3) |
| "whether the frequency condition can go in action_filters" | It can (2(a)), but with transition triggers it does not re-page (2(b)) | Fix uses an empty trigger group instead |
| "record the constraint next to the art17 comment" | The art17 comment (`(2026-09-28, #8572)` paragraph) currently says `event_frequency_count {1h, 0}` "fires on every event"; true for stored rules, now unwritable | Append a dated `(2026-12-04, #13559)` paragraph; do not rewrite history |

## Problem Statement

Run 47359405259 (push of PR #13387's merge `8301f2a57f`) planned cleanly and then failed at `terraform apply` on one
resource: Sentry answered the create of `sentry_alert.dsar_workspace_source_unavailable` with HTTP 400. `terraform
plan` cannot see this: the provider schema accepts `event_frequency_count` in `trigger_conditions`, and Sentry's
validator only runs on the write. Since then:

- the DSAR "workspace source unavailable" page does not exist (the event is still emitted and is routed by no rule of
  its own: no page from this rule's action. Sentry's built-in "Send a notification for high priority issues"
  workflow (566201, emails `issue_owners`) may or may not have fired for it; not measured; read-only query on 2026-12-04 found ZERO such issues in the last 14 days);
- every push that runs `apply` re-attempts the create and fails the same way; AC17 reports the address as declared
  but absent from state;
- nothing stops the next rule (or an edit to any of 37 live rules) from failing the same way, after merge.

## Proposed Solution

### Fix the rule (CTO D1)

In `apps/web-platform/infra/sentry/issue-alerts.tf`, `resource "sentry_alert" "dsar_workspace_source_unavailable"`:

```hcl
  # Empty, on purpose (#13559): an empty trigger group fires on EVERY event.
  trigger_conditions = []
```

Everything else in the block stays byte-identical (`name`, `enabled`, `frequency_minutes = 48`, `monitor_ids`, the
single `op` `tagged_event` filter, the `email` action, `lifecycle`). Semantics: every event the `op` filter matches
fires the email action, at most once per issue per 48 minutes, the same as the art17 shape intended. The
delayed-processing hop that `event_frequency_count` needed as a slow condition disappears, so the page can only get
faster.

### Record the constraint beside the art17 comment

The recipe has ONE home, the README section below; the art17 paragraph, the dsar comment and Guard 5's message point
to it, so three copies cannot drift (plan review: DHH, code-simplicity, CTO devex). Append to the art17
`art17_erasure_incomplete` comment block (after the `(2026-09-28, #8572)` paragraph, before the `pin_fault` note):

```hcl
# (2026-12-04, #13559) DO NOT COPY THE TRIGGER SET BELOW. Since getsentry/sentry PR #129225 (2026-11-19) every
# workflow create AND update rejects a trigger outside Sentry's WORKFLOW_TRIGGER group with HTTP 400, and
# `event_frequency_count` is an ACTION_FILTER condition. This rule survives only because Terraform never re-PUTs
# it; any attribute edit is refused by tripwire Guard 5 until the rule is migrated (#13563). Recipes:
# README.md "Trigger conditions Sentry accepts (#13559)".
```

Rewrite the `dsar_workspace_source_unavailable` comment's trigger sentence (currently "the art17 trigger set (three
transitions + event_frequency_count 1h/0 ...)") to: empty trigger group on purpose, fires on every event the `op`
filter matches; the vendor-semantics dependency and its flip criterion (native `every_event` when a provider models
it; see User-Brand Impact); "resolve the Sentry issue after the fix, never archive it (an archived issue fires
nothing); runbook `dsar-export-failed-job.md`". The CLO's longer legal prose goes in the compliance-posture note
(Phase 3 step 8), not in Terraform comments.

In `apps/web-platform/infra/sentry/README.md`, add a section `## Trigger conditions Sentry accepts (#13559)` next to
the "A new rule takes an UNUSED `frequency_minutes`" guidance, holding:

- the rule: `trigger_conditions` may carry only `first_seen_event`, `reappeared_event`, `regression_event`,
  `issue_resolved_trigger` (Sentry's WORKFLOW_TRIGGER group as provider 0.15.7 models it); Guard 5 enforces it on
  every create and update;
- page on every event: `trigger_conditions = []` (an empty group always fires), as `dsar_workspace_source_unavailable`;
- page past a threshold: `trigger_conditions = []` plus `event_frequency_count {interval, value}` in `action_filters`.
  NOT usable yet: the projection maps only `tagged_event` in `condition_kinds`
  (`tests/scripts/lib/sentry-alert-projection.jq`), so this shape reds the reference gate until both projection sides
  and a shape-parity row map it (#13563 scope);
- transitions plus an action-filter frequency does NOT re-page (action filters run only after a trigger fires);
- migrating one of the 37 legacy rules (Guard 5 refused your edit): in the same PR, (1) art17 shape -> `[]`;
  frequency-only `{i, v>0}` -> blocked on the projection mapping above (#13563); frozen pair -> #7985; (2) regenerate
  that rule's `alert-reference.json` entry (`REGEN_CMD` in `scripts/sentry-alert-reference-gate.sh`; or edit the two
  keys and let the PR-time gate prove them); (3) update any op-contract test pinning the shape
  (`grep -l event_frequency_count apps/web-platform/test/sentry-*op-contract*.test.ts`);
- the check loop: Guard 5 needs a full-root plan, so the `plan_pr` job is the loop; a downloaded saved-plan JSON can
  be checked locally with `bash scripts/sentry-issue-alert-create-tripwire.sh <plan.json>`;
- provider bump: re-derive the provider's native trigger keys, then move the Guard 5 allowlist, the suite's
  set-identity pin and the `every_event` RED row together.

In `knowledge-base/engineering/operations/runbooks/dsar-export-failed-job.md`, `workspace_source_unavailable` row of
step 3, add one sentence: "Resolve the Sentry issue after the fix, never archive it; after a re-enqueue, confirm the
outcome in `dsar_export_jobs` rather than by waiting for a page (the rule throttles to one page per issue per 48
minutes)."

In `scripts/sentry-alert-live-fidelity.sh`, the final remedy line ("DELETED and DRIFT are repaired by an apply") gains
the clause: "except a rule whose `.tf` `trigger_conditions` carries an action-filter type: Guard 5 refuses that
apply; migrate the rule first (#13563, README 'Trigger conditions Sentry accepts')".

### Guard 5 in the tripwire (CTO D2, D3)

`scripts/sentry-issue-alert-create-tripwire.sh` gains a third jq pass (Guard 5; Guard 3 is #8630's binding gate and
Guard 4 is #8451's frozen pin in `sentry-alert-live-fidelity.sh`, so the next free number is 5):

- rows: `.resource_changes[] | select(.type == "sentry_alert") | select(actions | index("create") or index("update"))`
  (same wide selector as Guard 2; replace in both orderings is covered);
- per row, refuse when EITHER:
  - `change.after_unknown.trigger_conditions` contains a `true` anywhere (`[.. | select(. == true)] | length > 0`),
    reading that key only: a real create's `after_unknown` is `{"id":true,"monitor_ids":[false],
    "trigger_conditions":[]}` (Kieran's local `terraform plan` against 0.15.7), so scanning all of `after_unknown`
    would refuse every create;
  - an element of `change.after.trigger_conditions` has a non-null key outside the allowlist `["first_seen_event",
    "reappeared_event", "regression_event", "issue_resolved_trigger"]` (the provider-0.15.7-native subset of Sentry's
    WORKFLOW_TRIGGER group; fail closed on anything else, including a key a future provider adds). Real elements carry
    exactly one non-null key (lifecycle types render as `{}`) and the other four as `null`, verified on a real plan;
    shape checks beyond the allowlist were cut at plan review (Terraform type-checks the attribute before any JSON
    exists, and a non-object element makes jq error into the refusal arm);
- `null`/absent `trigger_conditions` in `after` with nothing unknown counts as empty (no existing suite fixture
  carries `trigger_conditions` or `after_unknown.trigger_conditions`, so the 70 baseline rows stay green; a real plan with the attribute omitted renders `after=null` and
  `after_unknown=true`, which the first arm refuses);
- reads `after` only, not `before`: the write is what Sentry validates, and the migration itself (`before` art17
  shape, `after` `[]`) must pass. This is the opposite of Guard 2's `before` read, and the header says why;
- `legacy_trigger_conditions` is NOT re-checked here: Guard 2 already refuses every write carrying one;
- output: its own prefix `sentry_alert trigger-group guard (Guard 5):` (not the `sentry_issue_alert create
  tripwire:` prefix, which names a resource type Guard 5 does not check; no consumer matches either text, grep of
  `.sh`/`.yml`/`.ts`/`.md`); finding line `sentry_alert.<name> actions=<a,b> trigger_conditions=[<keys>]` or
  `... trigger_conditions=(unknown at plan time)` on stderr as `::error::`; then one remedy block: "Sentry rejects
  this write with HTTP 400 (getsentry/sentry PR #129225). If the named rule is one of the legacy rules, any edit to it
  re-sends its triggers: migrate that rule in THIS PR, or, if the update comes from a change made in Sentry's alert
  editor, undo that change. If the value is unknown, write `trigger_conditions = []` explicitly. Recipes and the
  migration checklist: apps/web-platform/infra/sentry/README.md 'Trigger conditions Sentry accepts (#13559)';
  tracking #13563.";
- the jq evaluation sits in an `|| { ::error::...; exit 1; }` arm like the two existing passes, so a jq error is a
  refusal, never a silent PASS;
- the early-exit PASS test at the `[[ -z "$creates" && -z "$legacy_writes" ]]` line gains Guard 5's variable (else
  it exits PASS before Guard 5's findings are read), and the PASS line names all three checks and the row count;
- header: lines 1-9 (summary, Exit 0/1 meanings) widened to all three guards; a guard map (A(ii), 2, 5 here; 3 in
  the adoption script; 4 in `sentry-alert-live-fidelity.sh`); a `GUARD 5` section with its own "WHICH STATES IT
  READS" and a provider-bump note (re-derive native trigger keys; move the allowlist, the suite's set-identity pin
  and the `every_event` RED row together).

No workflow edit is needed: the tripwire already runs unconditionally in `plan_pr` and `apply` before
`terraform apply` (A8-A11 assert it). This PR's own `plan_pr` run exercises Guard 5 against the real full-root plan.

#### Research Insights (deepen-plan, 2026-12-04)

**Precedent diff.** Guard 2's pass (`legacy_writes=$(jq -r '...' "$PLAN") || { ...; exit 1; }`, tripwire lines
112-126) is the precedent: same row selector, same `after_unknown` object-guard idiom
(`if type == "object" then (.<attr> // false) else false end`), same finding-line shape and error arm. Guard 5
differs in two deliberate places: it reads `after` only (Guard 2 also reads `before`), and it quantifies over each
element's non-null keys against an allowlist (Guard 2 tests list length).

**Implementation sketch, run against synthesized fixtures of every matrix row (jq 1.8.2).**

```jq
def allow: ["first_seen_event", "reappeared_event", "regression_event", "issue_resolved_trigger"];
[ .resource_changes[]?
  | select(.type == "sentry_alert")
  | select((.change.actions // []) | (index("create") or index("update")))
  | ((.change.after_unknown // {}) | if type == "object" then (.trigger_conditions // false) else false end
     | [.. | select(. == true)] | length > 0) as $unknown
  | ((.change.after // {}) | (.trigger_conditions // [])
     | [ .[] | to_entries[] | select(.value != null) | .key ]) as $keys
  | select($unknown or ([ $keys[] | select(. as $k | allow | index($k) | not) ] | length > 0))
  | "\(.address) actions=\((.change.actions // []) | join(",")) trigger_conditions=\(if $unknown then "(unknown at plan time)" else "[\($keys | join(","))]" end)" ]
| .[]
```

Measured outcomes with the real element shape (one non-null key, four `null`) and the real create `after_unknown`:
G5-1, G5-2, G5-3, both G5-4 orderings, G5-5 (names only `sentry_alert.bad`), G5-6 and both G5-7 variants each emit
exactly one finding line; G5-8 (`trigger_conditions: [1]`) exits 5 with `number (1) has no keys`, which the
`|| { ...; exit 1; }` arm turns into a refusal; G5-P1, G5-P2, G5-P3 (two `no-op` rows), G5-P4 (migration update) and G5-P5 (cron
update with unknown `monitor_ids`) emit nothing; an `update` whose `after` has no `trigger_conditions` (the shape of
every existing suite fixture) emits nothing. Prototype at `g5.jq` in the planning session's scratchpad; the implementation
re-derives it under RED-first, it is not pasted as-is.

## Files to Edit

- `apps/web-platform/infra/sentry/issue-alerts.tf`: dsar block `trigger_conditions = []` and comment; art17 constraint
  paragraph.
- `apps/web-platform/infra/sentry/alert-reference.json`: key `dsar-workspace-source-unavailable` ->
  `"triggerConditions": []`, `"triggerLogicType": "single"`. Produce the entry by running the projection
  (`jq -S --arg side tf -f tests/scripts/lib/sentry-alert-projection.jq`) over a synthesized single-resource
  `planned_values` document carrying the new block's values, and paste its output for that key; never type the
  value by hand. The PR-time reference gate then checks it against the real plan.
- `apps/web-platform/test/sentry-dsar-workspace-source-alert-op-contract.test.ts`: replace `ART17_TRIGGERS` with an
  empty-trigger assertion; reference assertions to `[]`/`single`; new negative controls (see Test Scenarios).
- `scripts/sentry-issue-alert-create-tripwire.sh`: Guard 5 (header section, jq pass, messages).
- `tests/scripts/test-sentry-alert-adoption-guards.sh`: G5 rows (written first, RED against today's tripwire).
- `apps/web-platform/infra/sentry/README.md`: section "Trigger conditions Sentry accepts (#13559)" (the single home
  of the recipes, the legacy-rule migration checklist, the check loop and the provider-bump note).
- `knowledge-base/engineering/operations/runbooks/dsar-export-failed-job.md`: one sentence in the
  `workspace_source_unavailable` row (resolve, never archive; confirm re-enqueues in `dsar_export_jobs`).
- `scripts/sentry-alert-live-fidelity.sh`: one clause in the final remedy line (Guard 5 refuses the repair apply of a
  legacy-trigger rule).
- `knowledge-base/legal/compliance-posture.md`: dated note appended inside the #13366 row cell (CLO must 2).

## Files to Create

None.

## Implementation Phases

### Phase 1: RED tests

1. `tests/scripts/test-sentry-alert-adoption-guards.sh`: add a `_trow <name> <actions-json> <trigger-json|absent>
   [after_unknown-json]` fixture builder (synthesized; real element shape and real create `after_unknown` by default,
   see Guard Contract) and the G5 rows; register each in the run list; bump `EXPECTED_TESTS`. Run
   `bash tests/scripts/test-sentry-alert-adoption-guards.sh`: rows G5-1..8 must FAIL (today's tripwire passes them),
   rows G5-9 and G5-10 and every must-PASS row (G5-P1..P5) must pass. Commit the rows alone and note the failing count for the PR body.
2. `apps/web-platform/test/sentry-dsar-workspace-source-alert-op-contract.test.ts`: change the trigger assertions to
   the target shape; run `cd apps/web-platform && npx vitest run test/sentry-dsar-workspace-source-alert-op-contract.test.ts`
   and confirm it fails on the current `.tf` (RED).

### Phase 2: GREEN

3. Guard 5 in the tripwire; re-run the suite until all rows pass.
4. `issue-alerts.tf` dsar block + comments; `alert-reference.json`; README section; runbook sentence; live-fidelity
   remedy clause. Re-run the op-contract test and
   `apps/web-platform/test/sentry-git-data-pin-fault-alert-op-contract.test.ts` (must stay green: art17 blocks
   unchanged).
5. Run the projection on a synthesized plan carrying the new dsar block (or rely on the gate suite):
   `bash tests/scripts/test-sentry-alert-reference-gate.sh`, `bash tests/scripts/test-sentry-alert-live-fidelity.sh`,
   `bash tests/scripts/test-sentry-alert-drift-workflow.sh`, then `bash scripts/test-all.sh --affected` (test-all has
   no per-label selector) to cover
   `tests/scripts/sentry-alert-*`.
6. `terraform fmt -check` and `terraform validate` in `apps/web-platform/infra/sentry` (validate needs `init
   -backend=false`).

### Phase 3: PR-time proof and compliance note

7. Push; the `plan_pr` job of `apply-sentry-infra.yml` must show, in its saved-plan step summary: exactly one create
   (`sentry_alert.dsar_workspace_source_unavailable`), zero updates and zero deletes for `sentry_alert`, the tripwire
   PASS line with Guard 5 counted, and the reference gate PASS (CTO D5.2).
8. `knowledge-base/legal/compliance-posture.md` #13366 row: append (do not rewrite) a dated note: no page from this rule's own action for
   `op=dsar-workspace-source-unavailable` (the built-in high-priority workflow 566201 was not measured) from 2026-12-04T14:57Z until the rule is read back live; effective on the
   merge of PR #13561; the count of affected exports is posted by AC M3 in the #13559 verification comment, which the
   note links (the count does not exist before merge). The CLO's operator-facing points (each event is an Art. 15/20
   request that produced no archive; one page can cover several subjects, so affected requests are listed from
   `dsar_export_jobs`, not by counting pages) live in this note. The row's close condition is unchanged.

### Phase 4: Post-merge (automated, in the one-shot postmerge step)

9. The push-triggered `apply-sentry-infra` run succeeds: apply `success`, AC17 clean, post-apply live-fidelity probe
   `clean`.
10. Read-only GET of the live workflow named `dsar-workspace-source-unavailable`: `triggers.conditions == []`,
    `config.frequency == 48`, one action filter with the `op` condition, `enabled == true`.
11. Count failures in the gap (CLO must 1). Window: 2026-12-04T14:57Z (the failed apply) to the live workflow's
    `dateCreated` read in step 10; events after that were paged. Sources: Sentry issues matching
    `op:dsar-workspace-source-unavailable` in the window (read-only issues API, `SENTRY_IAC_AUTH_TOKEN` from Doppler
    `prd_terraform`) and `public.dsar_export_jobs` rows with `failure_reason = 'workspace_source_unavailable'` and
    `created_at` in the window (read-only SELECT through Doppler `prd`, the same no-SSH path as step 1 of
    `knowledge-base/engineering/operations/runbooks/dsar-export-failed-job.md`). Report counts and job ids only. A
    non-zero count opens an `action-required` issue assigned to the operator that lists each job id with its
    Art. 12(3) deadline (`created_at` + 1 month) and points to step 5 (re-enqueue) of that runbook.
12. Post the verification (steps 9-11) as a comment on #13559. The issue is the workflow's own auto-filed
    `ci/apply-sentry-infra` issue, and `apply-sentry-infra.yml` closes it itself on the first green apply (step
    `gh issue close "$STALE"`), so the PR body says `Ref #13559`, not `Closes`: a merge-time close would precede
    the apply it depends on. If step 10 or 11 fails, reopen #13559 with the finding.
13. Rollback, if Sentry refuses `[]` at create (apply red again, AC17 still reports the address absent): revert this
    PR so `apply` stops retrying a known-bad create, and re-plan under #13563 with option (A) (transitions +
    `legacy_trigger_conditions = ["every_event"]` behind a Guard 2 carve-out), which is the CTO D1 flip path.
    On rollback, #13559 stays open, step 11 runs with window end = now and re-runs after every later failed apply,
    and the `action-required` issue gains each new job id until the rule is read back live.

## Alternative Approaches Considered

| Option | Verdict | Why |
|---|---|---|
| (A) transitions + `legacy_trigger_conditions = ["every_event"]` | Rejected (CTO D1) | Explicit, but needs a Guard 2 carve-out (weakening the frozen-pair guard) plus projection and live-parity changes for one rule |
| (C) three transitions only | Rejected | Loses re-paging on an open issue (2(b)) |
| (D) transitions + action-filter `event_frequency_count {1h, 0}` | Rejected | Same loss as (C): action filters only run after a trigger |
| Provider bump | Rejected | v0.18.0 has no `every_event` and exposes more action-filter types as triggers |
| Separate lint script | Rejected (CTO D2) | Four new wiring points; tripwire already sits at the chokepoint |
| Migrate the 37 live rules now | Deferred to #13563 (CTO D4) | They page today; 37 live PUTs of paging rules is blast radius with no current benefit |
| Post-apply synthetic event to prove the page fires | Not done | Precedent: the BYOK Art. 33 liveness step deliberately emits no synthetic event (`apply-sentry-infra.yml` "BYOK Art.33 detector liveness assertion", plan D2 of #4656); a synthetic event would page the founder and create an issue to clean up. Existence + field fidelity are asserted instead |

## User-Brand Impact

- **If this lands broken, the user experiences:** a data subject whose DSAR export (Art. 15/20) fails because the
  git-data host is misconfigured receives the in-band "Please request the export again later. If it keeps failing,
  contact `legal@jikigai.com`." email (`apps/web-platform/server/notifications.ts`, `workspace_source_unavailable`),
  retries, hits the same host, and nobody on our side is paged to fix it, so their one-month Art. 12(3) response
  window can lapse.
- **If this leaks, the user's data is exposed via:** nothing new. The rule routes an event that carries the host key,
  a failure class, an attempt count, a temp-dir uuid and a workspace hash prefix (no path, no content); Guard 5 reads
  only plan JSON in CI. No new data flow.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Ruled by CTO agent, 2026-12-04: one identifiable data subject can miss a
  statutory deadline if the page silently fails; flips to `aggregate pattern` only on proof that a failed export is
  retried on a healthy host without an operator.
- **Vendor-semantics dependency (CPO condition 4).** The fix relies on Sentry's workflow engine treating an empty
  trigger group as always-triggered (`Workflow.evaluate_trigger_conditions` docstring; `evaluate_data_conditions`;
  Sentry's own `test_create__validate_triggers_empty`). It is in code and tests, not in Sentry's public API docs.
  How we would learn it changed: (1) if Sentry starts refusing empty trigger groups, the next write to the rule
  fails at apply and files the `[ci/apply-sentry-infra]` issue; (2) if Sentry starts storing a different trigger
  shape for it, the daily `scheduled-sentry-alert-drift.yml` probe reports the rule as drifted against
  `alert-reference.json`; (3) a silent change of meaning (empty group stored but never fires) is NOT mechanically
  detectable without a synthetic event; the residual is accepted per the precedent above and closed by the
  `every_event` flip criterion recorded in #13563 and in the rule's comment.
- **Guard 5 can freeze the root (user-impact review).** If any of the 37 legacy rules plans a write (an edit in
  Sentry's alert editor, an unknown `issue_stream_monitor` id, a provider bump), every Sentry rule change is blocked,
  including a new rule that protects other users. Remedy: migrate that rule in the blocking PR per the README
  checklist; Guard 5 is never bypassed. For the 6 frequency-only rules with a threshold above 0 the interim is `[]`,
  which over-pages until #13563 (review of #13561; decision row 2026-12-05). Whether the first such red also moves #13563 into
  the current milestone is the pending operator priority row in `decision-challenges.md`.
- **Repair of a user-protecting legacy rule is refused.** If `art17-erasure-incomplete` or another legacy rule that
  pages for one subject (e.g. `ops-email-delivery-failure`) is disabled or changed in the editor, the daily drift
  issue reports it and Guard 5 refuses the repair apply. That drift issue is a single-user incident for the affected
  subject; the remedy is migrating the rule (art17 shape -> `[]`) the same day, not waiting for #13563.
- **The 37 legacy rules depend on vendor leniency.** They page only because Sentry evaluates stored ACTION_FILTER
  triggers without re-validating them. A change to the stored shape surfaces in the drift probe; a rule that keeps its
  stored shape but stops firing is not detectable. Accepted until #13563, whose body already says to migrate all 37 "if Sentry starts re-validating or disabling
  stored workflows".
- **An archived Sentry issue silences later requesters (accepted residual).** The rule pages per issue; if the
  `op=dsar-workspace-source-unavailable` issue is archived or ignored, every later requester on the same misconfigured
  host gets no page, and no probe watches issue status. Mitigation: the runbook says resolve, never archive, and gives
  the resolve call. Revisit if an archive is observed.
- **The gap count must survive the auto-close of #13559.** The green apply closes #13559, so the M3 count is tracked
  on #13601 instead.
- CPO sign-off: approved-with-conditions (2026-12-04); conditions folded in as AC P1 (no runtime app file changes),
  AC M3 (gap count), this bullet (vendor dependency), and decision row "milestone of #13563" (operator, priority).
- `soleur:engineering:review:user-impact-reviewer` runs at review time (single-user-incident threshold).

## Observability

```yaml
liveness_signal:
  what: "apply-sentry-infra push run conclusion on main, its AC17 state-vs-.tf check, its post-apply live-fidelity probe, and the daily scheduled-sentry-alert-drift probe comparing live workflows to alert-reference.json"
  cadence: "per push to main touching the Sentry root; daily for the drift probe"
  alert_target: "GitHub issue [ci/apply-sentry-infra] apply failed on main (auto-filed, like #13559) and the daily drift issue"
  configured_in: ".github/workflows/apply-sentry-infra.yml; .github/workflows/scheduled-sentry-alert-drift.yml"

error_reporting:
  destination: "Sentry project web-platform (DSN SENTRY_DSN); the DSAR emitter is reportSilentFallback op=dsar-workspace-source-unavailable in apps/web-platform/server/dsar-workspace-source.ts"
  fail_loud: "plan_pr/apply step log lines '::error::sentry_issue_alert create tripwire: ... trigger_conditions=[...]' from Guard 5; apply step HTTP 400 text if Sentry refuses"

failure_modes:
  - mode: "a new or edited sentry_alert carries a non-trigger condition in trigger_conditions"
    detection: "Guard 5 in scripts/sentry-issue-alert-create-tripwire.sh, plan_pr and apply jobs"
    alert_route: "red required check on the PR; red apply run plus auto-filed ci issue on main"
  - mode: "Sentry refuses the empty trigger group at create"
    detection: "apply step failure; AC17 reports the dsar address declared but absent"
    alert_route: "auto-filed [ci/apply-sentry-infra] issue"
  - mode: "live rule drifts from the reference (deleted, disabled, trigger shape changed)"
    detection: "post-apply live-fidelity probe and daily drift probe (tests/scripts/lib/sentry-alert-projection.jq both sides)"
    alert_route: "daily drift GitHub issue; for one of the 37 legacy rules the repair apply is refused by Guard 5, so the remedy is migrating that rule (live-fidelity remedy line, README)"
  - mode: "provider read-back returns triggers null for the empty group"
    detection: "apply step error 'Provider produced inconsistent result after apply'; the next run plans a replace, which Guard 5 passes for []"
    alert_route: "auto-filed [ci/apply-sentry-infra] issue"
  - mode: "rule exists but Sentry changes empty-group semantics to never-fire"
    detection: "not mechanically detectable; accepted residual (see User-Brand Impact), flip criterion recorded in #13563"
    alert_route: "none automated; documented residual"

logs:
  where: "GitHub Actions logs for apply-sentry-infra runs; Sentry issue stream for the DSAR event"
  retention: "GitHub Actions 90 days; Sentry per plan retention"

discoverability_test:
  command: "python3 -c \"print(__import__('json').load(__import__('urllib.request').request.urlopen('https://api.github.com/repos/jikig-ai/soleur/actions/workflows/apply-sentry-infra.yml/runs?' + __import__('urllib.parse').parse.urlencode(dict(branch='main', event='push', status='completed', per_page=1))))['workflow_runs'][0]['conclusion'])\""
  expected_output: "success"
  # Prints only the latest completed push run's conclusion: "failure" on 2026-12-04 (main broken by #13559), "success"
  # after the fix applies. Verb python3 (Check 10 allowlist), no shell metacharacters, so the raw-JSON "success"
  # inside a commit message cannot satisfy it (verified: the curl+raw-JSON form matched "success" on a failed run).
```

## Encryption Posture

```yaml
at_rest: []   # no new persistent store; the change edits an existing Sentry workflow definition and a CI script
in_transit:
  - connection: "GitHub Actions runner (terraform, jianyuan/sentry 0.15.7) -> https://jikigai-eu.sentry.io/api/0/ (existing, unchanged)"
    enforced_at: "apps/web-platform/infra/sentry/main.tf provider \"sentry\" base_url (https)"
    tls: "HTTPS, TLS 1.2+ (vendor-terminated)"
    cert_verification: "on"
    does_not_defend: "a leaked SENTRY_IAC_AUTH_TOKEN, which can rewrite paging rules from anywhere"
    disclosed_as: "not-publicly-claimed"
```

## Guard Contract

### Guard 1 — tripwire Guard 5: no write of a non-trigger condition into `trigger_conditions`

**Property.** No plan the `plan_pr` or `apply` job runs creates, updates or replaces a `sentry_alert` whose planned
`trigger_conditions` contains a condition type outside the provider-native subset of Sentry's WORKFLOW_TRIGGER
group, or whose `trigger_conditions` is unknown at plan time.

**Assembly.** One chokepoint: `.resource_changes[]` of the `terraform show -json` saved plan, filtered
`type == "sentry_alert"` and `actions` containing `create` or `update`; per row the elements of
`change.after.trigger_conditions` (each element's single non-null key) and `change.after_unknown.trigger_conditions`.
Every `sentry_alert` in the root flows through it (`issue-alerts.tf` 57 blocks, `cron-monitor-alerts.tf` 1). Two
call sites of the one script: `plan_pr` and `apply` in `.github/workflows/apply-sentry-infra.yml`, both already
pinned unconditional and before apply by suite rows A8-A11. Not covered by design: `legacy_trigger_conditions`
(Guard 2's property), delete-only rows, `sentry_issue_alert` (Guard A).

**Mutation matrix:** (every RED row anchors on the FINDING LINE regex
`sentry_alert\.<name> actions=<a> trigger_conditions=\[[^]]*<key>`, never on a bare key: the remedy text itself names
`event_frequency_count` and `every_event`, so a bare-token grep passes with no finding, the trap the suite's A5
comment records.)

| # | Mutation | Expected |
|---|---|---|
| G5-1 | `create` row with the art17 trigger set (the exact pre-fix dsar block) | RED, finding line names `sentry_alert.dsar_workspace_source_unavailable actions=create` and `event_frequency_count` |
| G5-2 | `update` row on an existing rule whose `after` keeps the art17 set (an unrelated edit to a live rule) | RED |
| G5-3 | `create` row whose only trigger is `event_frequency_count {15m, 3}` (frequency-only shape) | RED |
| G5-4 | replace row in both orderings (`["delete","create"]`, `["create","delete"]`) with `event_frequency_count` | RED in both |
| G5-5 | Multi-row plan: a compliant `[]` create row first, then a row whose `trigger_conditions` is `[first_seen_event, event_frequency_count]` | RED; the finding names only the second row (the first row's address is absent from the findings) |
| G5-6 | Key outside the allowlist: `event_unique_user_frequency_count` natively, and separately an `every_event` key | RED in both (fail closed) |
| G5-7 | `after_unknown.trigger_conditions = true`, and separately a nested `[false, {"event_frequency_count": true}]` | RED in both, finding says `(unknown at plan time)` |
| G5-8 | Own dispatch: `trigger_conditions: [1]` (only Guard 5's jq errors on it: "number has no keys"; a string `actions` does not error because `index` substring-matches, and a malformed `actions` errors in Guard 2's pass first) | RED with Guard 5's own `::error::` text, never PASS |
| G5-9 | Own dispatch: zero-row plan | RED (existing vacuity floor, row A6) |
| G5-10 | Frozen-pair create: `legacy_trigger_conditions` set, `trigger_conditions` null | RED, and the finding comes from Guard 2 (Guard 5 passes it by design), so narrowing Guard 2 at #7985 cannot silently open a gap |
| G5-P1 | must-PASS: `create` with `[]` and the real create `after_unknown` (`{"id":true,"monitor_ids":[false],"trigger_conditions":[]}`) | PASS |
| G5-P2 | must-PASS: `create` with the three transitions, same real `after_unknown` | PASS |
| G5-P3 | must-PASS: two `no-op` rows, one art17 shape, one frequency-only (live rules untouched) | PASS |
| G5-P4 | must-PASS: the migration itself, `update` with `before` art17 shape and `after` `[]` | PASS |
| G5-P5 | must-PASS: `update` of `cron_monitor_failure` (three transitions) with `after_unknown.monitor_ids = [false,true]` (a cron monitor created in the same plan) | PASS |

`_trow` builds the real element shape by default (one non-null key, the other four `null`, lifecycle keys as `{}`)
and the real create `after_unknown`. `EXPECTED_TESTS` (line 40 of the suite, today 70) is bumped by the number of
rows added.

**Harness.** The must-PASS rows are the harness against an over-broad guard: a guard without the create/update
selector reds G5-P3, one reading `before` reds G5-P4, one scanning all of `after_unknown` reds G5-P1/P2/P5. Against a vacuous
guard, the Phase 1 run commits rows G5-1..8 RED against the unmodified tripwire (G5-9 and G5-10 already pass today: they
pin existing Guard A6/Guard 2 behaviour) as their own commit, and the PR
body quotes that failing count. RED fixtures are built by `_trow` from literals, never as `jq` edits of a must-PASS
fixture, and G5-P1 differs from G5-1 only in its `trigger_conditions`, so a guard keyed on anything else (name, action)
cannot satisfy both. (Neutered-copy harness rows H1/H2 were cut at plan review: DHH and code-simplicity both flagged
them as testing the test machinery, and the rows above cover the same failure modes.)

**Anchor.** The allowlist is a stored value. Its outer anchor is Sentry itself: widening the allowlist to admit an
action-filter type turns a PR-time refusal back into an apply-time 400, which files the `[ci/apply-sentry-infra]`
issue. Inside the repo the suite pins the allowlist by set identity (exactly the four lifecycle keys), so widening it
needs a visible test edit, not only a script edit.

### Guard 2 — dsar op-contract: the rule re-pages on every event

**Property.** `sentry_alert.dsar_workspace_source_unavailable` declares an always-firing trigger group (empty
`trigger_conditions`, no `legacy_trigger_conditions`), filters on the emitted `op` alone, and
`alert-reference.json` carries the same empty trigger list.

**Assembly.** The rule block extracted from comment-stripped `issue-alerts.tf` by `ruleBlock`, its
`trigger_conditions` and `legacy_trigger_conditions` lines, and the `dsar-workspace-source-unavailable` key of
`alert-reference.json`. One block, one reference key; the frequency-uniqueness assertion already spans every `.tf`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Restore the art17 trigger set (any non-empty list takes the same assertion path) | RED |
| 2 | Delete the `trigger_conditions` line (Optional+Computed: plans unknown, Guard 5 refuses; contract must also refuse) | RED |
| 3 | Add `legacy_trigger_conditions = ["every_event"]` | RED |
| P1 | must-PASS: `trigger_conditions = []` written across lines (`[\n  ]`) | PASS (extractor must not key on one spelling) |

The reference entry is asserted `[]`/`single` directly; a non-empty-reference mutant was cut because the PR-time
reference gate compares the plan with the reference.

**Harness rows.** The existing self-mutant ("dropping a trigger changes the trigger set") is replaced by negative
controls that run the extractor over rows 1-3 as literal block edits and assert each is rejected, plus P1 as a
must-PASS literal, so an extractor that returns `""` for everything (today's `triggersOf` on a one-line `[]`) fails
P1.

## Infrastructure (IaC)

### Terraform changes

`apps/web-platform/infra/sentry/issue-alerts.tf` only (existing root, R2 backend, provider `jianyuan/sentry 0.15.7`
unchanged). No new variables or secrets.

### Apply path

Merge to `main`; the push-triggered `apply-sentry-infra` `apply` job creates the one resource. No manual apply, no
`-target`, no `workflow_dispatch` (the #13559 body explains why a dispatch cannot carry an ack). Blast radius: one
create; zero updates (CTO D5.2, AC P5). The same merge also fires `apply-web-platform-infra.yml` (push paths
`apps/web-platform/infra/**` do not exclude `sentry/`); its last push run on this tree (47359405441, merge
`8301f2a57f`) succeeded, so it is expected to plan no change. M1 checks that run too.

### Host fan-out

No `terraform_data` or SSH provisioners in this root.

### Distinctness / drift safeguards

`lifecycle { ignore_changes = [environment] }` kept. Drift is covered by the post-apply live-fidelity probe and the
daily drift probe against `alert-reference.json`.

### Vendor-tier reality check

Workflows are not tier-gated on the current Sentry plan (59 live workflows exist).

## Domain Review

**Domains relevant:** Engineering, Legal, Product

### Engineering

**Status:** reviewed
**Assessment:** CTO agent rulings D1-D5 and the threshold (see `decision-challenges.md`): empty trigger group; Guard 5
in the tripwire; create+update scope with a fail-closed allowlist; leave the 37 live rules and track them (#13563);
annotate #7985 (done).

### Legal

**Status:** reviewed
**Assessment:** CLO agent, 2026-12-04: a monitoring gap, not a personal-data breach; the subject was still emailed.
Must: count failed exports in the gap from `dsar_export_jobs` and Sentry (AC M3); append a dated note to the #13366
row of `compliance-posture.md` (Phase 3 step 8). Should: one legal line in the rule comment (folded into the compliance-posture note and the runbook sentence); no Art. 30 register
change; migrate the two art17 rules in place without a paging gap (recorded on #13563). Pre-check done 2026-12-04:
Sentry has zero `op:dsar-workspace-source-unavailable` issues in the last 14 days.

### GDPR gate (plan Phase 2.7)

Invoked because the plan declares a `single-user incident` threshold (trigger (b)). Path scan: 7 planned files
examined, 0 match the canonical regulated-data regex; none of the five v1 checks (Art. 6, 5(1)(e), 17, Chapter V,
Art. 9) fire. No Critical finding. Advisory only; the CLO assessment above is the legal review.

### Product/UX Gate

**Tier:** none (no UI surface; no `components/`, `app/` or user-facing copy file in the lists)
**Decision:** reviewed
**Agents invoked:** soleur:product:cpo (plan-time sign-off, single-user-incident threshold)
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface)

#### Findings

CPO: approved-with-conditions. User-facing contract preserved; 48-minute throttle acceptable; conditions folded in
(AC P1, AC M3, vendor-dependency bullet, #13563 milestone as an operator priority row).

## Deferrals

- #13563: migrate the 37 live rules off `event_frequency_count` in triggers (filed 2026-12-04, milestone
  "Post-MVP / Later"; CPO recommends Phase 4, recorded as an operator priority decision).
- #7985: annotated (issuecomment-7416267589) that `event_unique_user_frequency_count` must go into `action_filters`;
  its provider-release premise may be out of date.

## Open Code-Review Overlap

None (checked after Files to Edit were written; see Phase 1.7.5 run in this session).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Find out what Sentry's create API accepts now" [brief] | Research Insights, sources 1-7 | mapped |
| 2 | "whether the frequency condition can go in action_filters" [brief] | Research Insights 2(a) | mapped |
| 3 | "whether the rule can still page on every event" [brief] | Research Insights 2(b); Proposed Solution (empty trigger group) | mapped |
| 4 | "then fix the rule" [brief] | `issue-alerts.tf` dsar block; `alert-reference.json`; op-contract test | mapped |
| 5 | "record the constraint next to the art17 comment" [brief] | art17 `(2026-12-04, #13559)` paragraph pointing to the README section | mapped |
| 6 | "consider a pre-apply lint for this shape" [brief] | Guard 5 in the tripwire + G5 suite rows | mapped |
| 7 | "If it can't, write down the semantics we lose." [issue #13559 comment] | Research Insights 2(b) ("Semantics lost: none" for `{1h,0}`; threshold mapping) | mapped |
| 8 | "Consider a plan-time lint that rejects `event_frequency_count` in `trigger_conditions` for resources not yet in state." [issue #13559 comment] | Guard 5 (widened to update per CTO D3) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `issue-alerts.tf` dsar block | "then fix the rule" | asked |
| art17 paragraph | "record the constraint next to the art17 comment" | asked |
| `README.md` section | — | inferred — justification: the single home of the recipes, so the art17 comment, the dsar comment and Guard 5's message point to one text instead of three drifting copies |
| runbook sentence | — | inferred — justification: the paged operator reads the runbook, not the `.tf` comment; "resolve, never archive" is what keeps the rule able to page (spec-flow review) |
| live-fidelity remedy clause | — | inferred — justification: its "repaired by an apply" text becomes false for the 37 legacy rules once Guard 5 exists (architecture review) |
| `alert-reference.json` | — | inferred — justification: the PR-time reference gate and the daily drift probe compare against it; leaving it stale reds the gate |
| op-contract test | — | inferred — justification: it pins the old trigger set literally and would fail; it is also where the re-page property is enforced |
| Guard 5 + G5 rows | "consider a pre-apply lint for this shape" | asked |
| `compliance-posture.md` note | — | inferred — justification: CLO must 2 (dated note on the #13366 row for the gap) |
| #13563, #7985 annotation | — | inferred — justification: CTO D4; deferral tracking rule `wg-when-deferring-a-capability-create-a` |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform/infra/sentry/`, `scripts/` + `tests/scripts/`, `knowledge-base/legal/`
- Planned files: 9 | Estimated changed lines: ~260 (Guard 5 ~70, G5 rows ~120, tf/comments ~20, README ~25, test ~20, runbook/live-fidelity ~3)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Pre-merge (PR)

- [x] P1. `git diff --name-only origin/main...HEAD` lists only the nine Files to Edit plus this plan,
      `knowledge-base/project/specs/feat-one-shot-13559-sentry-frequency-condition/*` and any
      `knowledge-base/project/learnings/**` file the compound step writes; no file under
      `apps/web-platform/server/`, `apps/web-platform/app/`, `apps/web-platform/components/` (CPO condition 1).
      (2026-12-05: met. Review added six files beyond the nine: ADR-031, `apply-sentry-infra.yml`,
      `scheduled-sentry-alert-drift.yml`, `sentry-alert-live-fidelity.sh`, the DSAR runbook and
      `compliance-posture.md`, all Guard 5 or #13559 records. 2026-12-06: ship added a seventh, the counsel
      review `knowledge-base/legal/audits/2026-12-counsel-review-13559.md`. None is under the three forbidden directories.)
- [x] P2. `resource "sentry_alert" "dsar_workspace_source_unavailable"` has `trigger_conditions = []`, no
      `legacy_trigger_conditions`, and every other attribute byte-identical to `origin/main`
      (`git diff origin/main...HEAD -- apps/web-platform/infra/sentry/issue-alerts.tf` shows only the trigger lines and comments
      in that block plus the art17 paragraph).
- [x] P3. The art17 block carries the `(2026-12-04, #13559)` paragraph naming PR #129225, Guard 5, #13563 and the
      README section title `Trigger conditions Sentry accepts (#13559)`; that README section carries both recipes
      (threshold one marked blocked on the projection mapping), the "transitions + action-filter frequency does not
      re-page" warning, the legacy-rule migration checklist and the provider-bump note.
- [x] P4. `bash tests/scripts/test-sentry-alert-adoption-guards.sh` passes with every G5 row present and
      `EXPECTED_TESTS` bumped; the RED rows land as their own commit before the Guard 5 commit, and the PR body quotes
      that commit's failing count.
- [x] P5. (Met 2026-12-06, run 47580482430: Plan 1 to add, 0 to change, 0 to destroy; tripwire PASS names Guard 5 over 87 rows; reference gate PASS, 56 rules.) The `plan_pr` run for this PR shows exactly one `create` among `sentry_alert` rows (the dsar address), zero
      `update`, zero `delete`; the tripwire PASS line counts Guard 5; the reference gate passes.
- [x] P6. `apps/web-platform/test/sentry-dsar-workspace-source-alert-op-contract.test.ts` and
      `sentry-git-data-pin-fault-alert-op-contract.test.ts` pass.
- [x] P7. `alert-reference.json` key `dsar-workspace-source-unavailable` has `"triggerConditions": []` and
      `"triggerLogicType": "single"`; no other key changes.
- [x] P8. `compliance-posture.md` #13366 row has the appended dated note and nothing else changed: from
      `git diff -U0 origin/main...HEAD -- knowledge-base/legal/compliance-posture.md`, the single `+` row with the
      new note removed equals the single `-` row, and no other `-` line appears.
- [x] P9. (Met 2026-12-06: `closingIssuesReferences` `[]` after the body and title edits; the title no longer carries the issue number.) PR body carries `Ref #13559` and `Ref #13563`, and no `Closes`/`Fixes` keyword for #13559 (the green
      apply closes it; Phase 4 step 12); `gh pr view 13561 --json closingIssuesReferences` returns `[]` after every
      body edit (verified `[]` on 2026-12-04 for the draft).

### Post-merge (automated)

- [ ] M1. The push-triggered `apply-sentry-infra` run concludes `success`; AC17 reports no declared-but-absent address;
      the post-apply live-fidelity probe is clean; the `apply-web-platform-infra.yml` run of the same merge commit
      concludes `success`.
- [ ] M2. Read-only GET of the live workflow named `dsar-workspace-source-unavailable` returns `triggers.conditions`
      empty, `config.frequency` 48, `enabled` true, and one action filter whose only condition is
      `tagged_event op eq dsar-workspace-source-unavailable`.
- [ ] M3. Gap count (count only, no job ids: public repo) posted on #13601 and linked from #13559 (CLO must 1), windowed 2026-12-04T14:57Z to the workflow's `dateCreated`, from
      Sentry issues for `op:dsar-workspace-source-unavailable` and `dsar_export_jobs` rows with
      `failure_reason = 'workspace_source_unavailable'`; non-zero opens the operator-assigned `action-required` issue
      of Phase 4 step 11. (The art17 rules' survival is proven by AC P5's zero updates/deletes
      plus M1's live-fidelity probe.)

## Test Scenarios

- unit (bash suite): Given a synthesized plan with a `create` of the pre-fix dsar shape, when the tripwire runs, then
  exit 1 and the finding line names `sentry_alert.dsar_workspace_source_unavailable actions=create` and
  `event_frequency_count` (G5-1). Rows G5-2..G5-10 and G5-P1..P5 as in the Guard Contract matrix.
- unit (vitest): Given `issue-alerts.tf`, the dsar block's triggers are empty and the reference is `[]`/`single`;
  negative controls reject the art17 set, a deleted trigger line and a legacy `every_event`; a multi-line `[]`
  passes.
- integration (CI, this PR): `plan_pr` saved plan -> tripwire (Guard 5) PASS on the real full-root plan; reference gate
  PASS; one create, zero updates.
- regression (#13559): the pre-fix dsar block is mutation row 1 and must RED.
- API verify (post-merge, read-only):
  `doppler run -p soleur -c prd_terraform -- bash -c 'curl -s -H "Authorization: Bearer $SENTRY_IAC_AUTH_TOKEN" "https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/workflows/?per_page=100" | jq -c ".[] | select(.name == \"dsar-workspace-source-unavailable\") | {t: [.triggers.conditions[]?.type], f: .config.frequency, e: .enabled, af: [.actionFilters[] | {l: .logicType, c: [.conditions[] | {type, comparison}]}], created: .dateCreated}"'`
  expects `t` `[]`, `f` `48`, `e` `true`, and `af`
  `[{"l":"all","c":[{"type":"tagged_event","comparison":{"key":"op","match":"eq","value":"dsar-workspace-source-unavailable"}}]}]`
  (the shape read back for workflow 1472932 on 2026-12-04); `created` is the M3 window end.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will
  fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- `triggersOf` in the op-contract test needs a newline inside the brackets; it returns `""` for a one-line `[]`. The
  new assertion must parse both spellings (Guard 2, P1).
- Do not name the new guard "Guard 3": that is #8630's binding gate in the same suite (`t_g3_*`); Guard 4 is #8451's
  frozen pin. Use Guard 5 / `t_g5_*` / `G5-*`.
- Guard 5 must read `after`, not `before`: reading `before` would refuse the migration that #13563 needs (P5).
- The tripwire runs under `set -uo pipefail` without `-e`; keep Guard 5's jq in the same
  `$(jq ...) || { ::error::; exit 1; }` shape as the two existing passes.
- `alert-reference.json`: `REGEN_CMD` needs a real full-root plan (prd credentials), so the two keys are produced by
  the projection over a synthesized `planned_values` document (Files to Edit) and the PR-time reference gate proves
  them against the real plan.
- Guard 5 turns one rule's apply-time 400 into a refusal of the whole Sentry root: any plan that writes one of the 37
  legacy rules (an attribute edit, an edit made in Sentry's alert editor that Terraform plans to undo, an unknown
  `issue_stream_monitor` id that all 57 blocks bind, a provider bump) reds `plan_pr` on EVERY PR and every `apply`
  until that rule is migrated or the editor change is undone. Today such a write already fails at apply for that one
  resource; the cost of Guard 5 is that it also stops the other resources' writes. This supports the CPO's Phase 4
  recommendation for #13563 (decision-challenges row).
- The threshold recipe (`[]` + `event_frequency_count` in `action_filters`) is not usable in one PR yet: the
  projection's `condition_kinds` is `["tagged_event"]` only, so it reds the reference gate until #13563 maps it on
  both sides with a parity row.
- The 37 live rules are now un-editable without migration; a reviewer asking to "tidy" a comment inside one of those
  blocks is safe (comments do not change the plan), but any attribute edit will be refused by Guard 5 by design.
