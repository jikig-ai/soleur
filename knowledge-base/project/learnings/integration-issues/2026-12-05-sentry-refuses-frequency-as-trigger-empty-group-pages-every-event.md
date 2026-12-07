---
title: Sentry refuses event_frequency_count as a trigger; an empty trigger group pages on every event
date: 2026-12-05
category: integration-issues
module: apps/web-platform/infra/sentry
tags: [sentry, terraform, workflow-api, tripwire, plan-json-guard, dsar]
issues: ["#13559", "#13563", "#13601"]
pr: "#13561"
---

# Learning: a vendor tightened write-time validation, and stored objects kept working

## Problem

`apply-sentry-infra.yml` failed on `main` with HTTP 400 when creating `sentry_alert.dsar_workspace_source_unavailable`
(run 47359405259). The rule copied the art17 trigger set: three lifecycle triggers plus
`event_frequency_count {1h, 0}`. getsentry/sentry PR #129225 (2026-11-19) restricts a workflow's trigger group to the
WORKFLOW_TRIGGER handler group on create and on update. `event_frequency_count` is an ACTION_FILTER condition.

## Solution

- `trigger_conditions = []`. An empty trigger group always fires (`Workflow.evaluate_trigger_conditions`; Sentry test
  `test_create__validate_triggers_empty`), so the rule pages on every event the `op` filter matches, throttled per
  issue by `frequency_minutes`.
- Moving the frequency condition into `action_filters` does NOT re-page: action filters run only after a trigger
  fires, so an open issue swallows every later event.
- Tripwire Guard 5 (`scripts/sentry-issue-alert-create-tripwire.sh`) refuses, at `plan_pr` and before apply, any
  `sentry_alert` write whose `trigger_conditions` holds an element that is not exactly one of the four lifecycle keys,
  or whose list is unknown at plan time. It reads `after` and `after_unknown.trigger_conditions` only. Reading
  `before` would refuse the migration itself.
- The 37 legacy rules were not touched. A read-only GET showed frequency-only rules with `lastTriggered` 2026-11-29,
  after #129225: Sentry validates on write, not on evaluation. Any write to one of them would now be a 400, so Guard 5
  refuses those writes too, and the README carries the per-shape migration (#13563).

## Key Insight

When a vendor starts rejecting a shape, stored objects of that shape can keep working, and every write path
(Terraform, a runbook PUT, a UI save) becomes the failure point. Settle "do the stored ones still work?" by
measurement (`lastTriggered`), not by reading the vendor's source. Then guard the write, not the object. A plan-JSON
guard has to judge each element by its ONE type, and must fail closed on every shape it cannot read: a typeless
element, a non-list value, an `after_unknown` that is a string, number, `true` or array, a non-array
`resource_changes`. Review found each of these passing at first. Two shapes are read as empty on purpose: a null
`trigger_conditions` is the empty group, and a `false` or `null` `after_unknown` reads as `{}` (Terraform emits a
scalar there only on delete rows, which Guard 5 does not select).

## Session Errors

1. **Inherited planning friction** (the `gh --comments`/`--json` combo, a 36 vs 37 count, the Guard 3 to 5 rename).
   Recovery: corrected in the plan phase. **Prevention:** re-derive counts with `jq` over live data before writing
   them.
2. **The vitest key regex over-matched nested keys.** Recovery: anchored at the element level. Review later found key
   extraction fails open on unusual spellings, so the positive pin became an exact-empty match. **Prevention:** pin an
   expected-empty value by matching emptiness, never by extracting keys and comparing to `[]`.
3. **`test-all.sh` was killed for low memory.** Recovery: `--jobs=1`, then CI. **Prevention:** run the scoped suites
   locally and leave the full affected run to CI.
4. **A hook blocked `pgrep -f`.** Recovery: `plugins/soleur/scripts/lib/proc.sh`. **Prevention:** use `proc.sh` for
   process listing.
5. **A `cd` landed in the bare repo** (read-only). **Prevention:** absolute worktree paths in every command.
6. **The scratchpad was wiped between turns.** **Prevention:** keep anything needed across turns in the worktree or in
   the PR.
7. **The plan predicted 8 RED rows; 10 failed.** Recovery: recorded in the commit and the PR. **Prevention:** count
   RED rows by running them, not by reading the plan.
8. **`gh run view --log --job` printed nothing, and `gh api …/jobs/<id>/logs` refused output with escape sequences.**
   Recovery: `gh api --allow-escape-sequences … | sed 's/\x1b\[[0-9;]*m//g'`. **Prevention:** use that form for job
   logs.
9. **A Python multi-replace aborted on a non-unique anchor**, which also matched the function definition. The whole
   batch was lost and redone. **Prevention:** write edit scripts to a file and anchor on the full line including its
   newline.
10. **The issue-filing hook refused three times**: a `$F` body-file path, no user-impact or mandate line, and the
    `follow-through` label without its directive. Recovery: literal path, a `Mandated-By:` line, no follow-through
    label. **Prevention:** the hook messages name each exit; write the body file first, with a literal path.
11. **A local actionlint run hung.** Recovery: stopped; CI `lint` runs it. **Prevention:** run actionlint under
    `timeout`.
12. **Two false doc claims were drafted** (`sentry-issue.sh` searching by query; "undo the editor change" for a legacy
    rule, which would itself be a 400). Recovery: caught by checking each claim before commit. **Prevention:** run the
    command a doc line names before writing the line.
13. **Unmeasured or overstated prose reached review**: "the 37 rules page only because Terraform never re-PUTs them",
    present tense for a post-merge step, and job ids promised on a public issue. Recovery: measured `lastTriggered`,
    future tense, count-only on #13601. **Prevention:** for each causal claim the diff adds, name and run the command
    that would falsify it. Before promising to post data, check whether the repository is public.
14. **The G5-14 loop let a failing case pass**: `rc` was set to the failing value, and that value could be 0.
    Recovery: collect failures into a message string and assert it is empty. **Prevention:** in a multi-case row,
    record each failure; never overwrite one status variable.
15. **The SAST receipt showed `files=4` against `scanned=3`.** Explained: `scanned` counts shell inputs only, and the
    fourth file is a `.ts` test. **Prevention:** quote what each receipt field counts when you claim the scan is clean.
16. **The PR title `fix(sentry): … (#13559)` made GitHub list #13559 as a closing reference** while the body held
    only `Ref #13559`. Neither the body scan nor the commit scan saw it. Recovery: dropped the number from the title;
    the field read `[]` on the next check. **Prevention:** assert `closingIssuesReferences` after the title edit too,
    not only after body edits, and keep issue numbers out of a `fix(...)` title when the issue must stay open.
17. **Ship spent a third and fourth CTO ruling spawn** (preflight Check 10, then three review rows with no ruling
    shape) past the remedy's two-spawn cap. Recovery: disclosed in the PR body. **Prevention:** when review applies
    a finding that changes a ruled decision, write the row in `Ruled by CTO agent` shape at review time, inside the
    review's own spawn, so ship's gate has nothing to send back.

## Tags

category: integration-issues
module: apps/web-platform/infra/sentry
