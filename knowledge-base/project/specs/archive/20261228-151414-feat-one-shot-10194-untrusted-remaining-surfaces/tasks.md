---
feature: feat-one-shot-10194-untrusted-remaining-surfaces
issue: 10194
lane: cross-domain
plan: knowledge-base/project/plans/archive/20261228-151414-2026-12-28-feat-untrusted-remaining-surfaces-plan.md
---

# Tasks: untrusted-content labels for the remaining agent input surfaces

The plan holds the exact texts, call sites and reasons. Write each phase's tests first and see them fail. Everything built stays off after merge.

## Phase 0: setup

- [x] 0.1 Check that dependencies are installed in the worktree; load soleur:typescript-node
- [x] 0.2 Fetch `origin/main`; check whether #14839 has merged and rebase if it has

## Phase 1: the document label

- [x] 1.1 Tests: `untrusted-document-label.test.ts` (prompt, slice, routing), `cc-dispatcher-document-label.test.ts`, `agent-runner-chapter-label.test.ts`; mock the resolver in the two existing leader chapter suites
- [x] 1.2 `untrusted-content.ts`: sources `document` and `document_outline`, thresholds, texts, `documentLabelLines`
- [x] 1.3 `kb-document-resolver.ts`: `labelAsData?` on `DocumentExtractMeta`
- [x] 1.4 `cc-dispatcher.ts`: read the flag before the status write, only with chapters; pass a new object
- [x] 1.5 `soleur-go-runner.ts`: system prompt, required boolean on the chapter context (both build sites), slice, `selectChapter`
- [x] 1.6 `pdf-chapter-router.ts`: `document_outline` directly before "Table of contents:"
- [x] 1.7 `agent-runner.ts`: flag read, both sites, `selectChapter`, shared sanitiser when the label is on
- [x] 1.8 `sanitize-document.ts`: optional second argument
- [x] 1.9 `resolve-untrusted-content-flags.ts`: null error plus cause name, timeout error name, message, comment (R10); test in the wiring suite

## Phase 2: the gh note on failed commands

- [x] 2.1 Tests in `untrusted-content.test.ts` and `untrusted-content-wiring.test.ts`
- [x] 2.2 Hook handles `PostToolUseFailure`; `subagent` and `failed` declared outside the `try`, assigned right after the event check
- [x] 2.3 `emitGhFrame` gains both fields; the error text is never read
- [x] 2.4 `agent-runner-query-options.ts`: one shared hook instance, second failure entry under the same condition; update comments

## Phase 3: the weekly machinery drain

- [x] 3.1 Assertions in `cron-untrusted-preamble.test.ts`; message in `claude-pin-lockstep.test.ts`
- [x] 3.2 `scheduled-machinery-drain.yml`: `UNTRUSTED_GH_PREAMBLE` and the gated argument; run `actionlint`. Do not set the variable, do not dispatch the workflow

## Phase 4: results of write tools

- [x] 4.1 Tests in `workstream-write-tools.test.ts`; then `writeResult` in `workstream-tools.ts`, flag read started before the write, awaited and applied after its `try` (D1); run `workstream-tools.test.ts` and `approval/decide-boundary.test.ts`
- [x] 4.2 Leader result keys in `agent-on-spawn-requested-leader-loop.test.ts`; no source edit

## Phase 5: records

- [x] 5.1 ADR-287 addendum 2026-12-28 with the disposition table and the live-or-dark statement
- [x] 5.2 `model.c4` clause, then `scripts/regenerate-c4-model.sh`
- [x] 5.3 Runbook `betterstack-log-query.md`, `gh` section and `flag-unresolved`
- [x] 5.4 Comment in `lib/feature-flags/server.ts`; note in the PR body that `.env.example` was not edited, and why

## Phase 6: before the PR is ready

- [x] 6.1 Reproduce the follow-up message defect with a throwaway test; file it as its own live bug, or record that it did not reproduce
- [x] 6.2 Post on #14836 (row O1 and comment) and #10195 (three preconditions)
- [x] 6.3 Typecheck and the named test files locally; the full suite is CI's job
- [x] 6.4 PR body: opens with "Built and switched off. It protects nobody yet.", `Ref #10194`, `Ref #9601`, no `Closes`
- [x] 6.5 Check AC7 (variable not set) and AC12 (files that must not change); read the diff for public wording

## Phase 7: after the merge

- [ ] 7.1 Dated comments on #10194, #9601 and #11077
