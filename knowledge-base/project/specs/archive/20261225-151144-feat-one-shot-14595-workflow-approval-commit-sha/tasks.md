---
lane: cross-domain
issue: 14595
plan: knowledge-base/project/plans/archive/20261225-151144-2026-12-25-feat-bind-workflow-approval-to-commit-plan.md
---

# Tasks: bind workflow-start approvals to the commit

Spec lacks valid lane: defaulted to cross-domain (TR2 fail-closed). The plan is the source of truth; section numbers below
are its "Proposed Solution" sections. Write the failing test first in every task that changes code.

**Hold:** the PR is not merged and auto-merge is not armed without the operator's typed go.

## Phase 0: Preconditions

- [x] 0.1 `git fetch origin main`; confirm the approval files, `github-tools.ts`, `github-api.ts`, `trigger-workflow.ts` and
      the battery did not move; merge main if they did
- [x] 0.2 Read each file before editing it

## Phase 1: Transport and resolver (sections 1 and 2)

- [x] 1.1 `github-api.ts`: `opts.signal`, `opts.retry`, `opts.scrub`, `opts.redirect`, phase on a thrown error; tests in `test/github-api-retry.test.ts`
- [x] 1.2 `WorkflowRefError` in `server/approval/canonical.ts` (six codes, closed `stage`)
- [x] 1.3 `server/workflow-ref.ts` and `test/workflow-ref.test.ts`
  - [x] 1.3.1 Every code and stage, a mint failure included
  - [x] 1.3.2 Branch, branch with slashes, lightweight tag, annotated tag; both present; raw sha; `refs/`, `heads/` and `tags/` forms
  - [x] 1.3.3 Deadline over mint, query and body, with a transport that ignores the signal; own timer cleared
- [x] 1.4 Read the published schema of `return_run_details` again; start no workflow

## Phase 2: Canonical action and gate (section 3)

- [x] 2.1 `headSha` in the workflow spec; fixtures; the pinned hash of this tool only
- [x] 2.2 `gate-types.ts`, `gate.ts`, `agent-runner.ts`, `cc-dispatcher.ts` (pinned in `runner-census.test.ts`): required `installationId`, optional `signal`
  - [x] 2.2.1 `gate-deps.test.ts`: module mocked, exact arguments of the default resolver
- [x] 2.3 `gate-flow.ts`: record of texts by code, `stage` and `status` in the report, three reworded texts
  - [x] 2.3.1 Update `permission-callback-platform-gate-expiry.test.ts` (literal copy of one text)

## Phase 3: Handler and start (section 4)

- [x] 3.1 `ops.ts`: `ref_moved`, `ref_unverified`, three ops, two comments; `grants.ts`: texts, detail fields, comments; `grants.test.ts`
- [x] 3.2 `github-tools.ts`: grant, reserved slot, second read, session check, start, read-back, reports, tool descriptions;
      `controller.signal` from `agent-runner.ts`
- [x] 3.3 `trigger-workflow.ts`: one start shape, no run lookup, checked run read by id, three notes, log line at WARN
- [x] 3.4 `test/github-tools-workflow-grant.test.ts`: deferred second read, two grants, last slot, stopped session, hung run
      read, exact text of every row

## Phase 4: Card and old requests (section 5)

- [x] 4.1 `render.ts`: rows, single-use line, consequence text, "Not recorded" in text style
- [x] 4.2 `superseded.ts`, `view-model.ts` (pending only), `reattach.ts` (pending and approved), one condition in `page.tsx`
- [x] 4.3 Tests: render, landing page, reattach, inbox

## Phase 5: Mutation battery

- [x] 5.1 Re-anchor `G1-C11`, `G1-GD11`, `G1-8e`; check `G1-GD14`, `G1-X7`, `G1-PG1`
- [x] 5.2 Add `G1-WR1` to `G1-WR26` and six control files; recompute every literal in the plan's table (expected 466 rows, 460
      must-kill)
- [x] 5.3 Update every CI mirror (last arm `286-466`), run `ci-webplat-mutations-kb-census.py` for the two new suites, and the three easily missed literals named in the plan
- [x] 5.4 Locally only `--check-anchors` and the `--only` pattern of the plan; CI's required `test` check runs the rest

## Phase 6: Records and the wording fix

- [x] 6.1 ADR-309 (table, counts, rollback, consequences, pointer on item (g), dated addendum); runbook count history
- [x] 6.2 `compliance-posture.md`: the CLO's dated insert, word for word
- [x] 6.3 `postmerge/SKILL.md`: "a production page in Phase 5 or 5.5"; at most 48,000 bytes
- [x] 6.4 `approval-request.pen` through `soleur:product:design:ux-design-lead`: one new frame, one corrected block

## Phase 7: Follow-ups and PR

- [x] 7.1 File the two follow-up issues with neutral text
- [x] 7.2 PR body per the plan; `Closes #14595`, `Ref #9601`, `Ref #11534`; label `semver:minor`
- [ ] 7.3 Stop at the hold
