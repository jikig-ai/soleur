---
title: "Tasks: bring an existing working copy up to the saved work (#15006)"
date: 2026-12-31
issue: 15006
lane: cross-domain
plan: knowledge-base/project/plans/2026-12-31-feat-bring-existing-copy-up-to-saved-work-plan.md
---

# Tasks, #15006

Read the plan and the rulings it names first. In each phase: failing tests, then code.

## 1. Fetch, branch reading and locks

- [x] 1.1 `git-data-client.ts`: shared core, `fetchStoreHeads` for a live copy (25 s, C5, Q4, R9); `git-data-ssh-connect-bound.test.ts` and the comment in `git-auth.ts`
- [x] 1.2 `git-auth.ts`: fixed SSH address (S2, first, through the real wrapper), token for one repository (S1), "no lazy fetch" passed through from `host-git.ts` (R9, S15)
- [x] 1.3 `connected-repo-git.ts`: the git lock's map on `globalThis` (R4)
- [x] 1.4 `ensure-workspace-repo.ts`: branch from `symbolic-ref -q HEAD`; correct the stubs in its tests
- [x] 1.5 Deepen from the resolved address, named branches only (C2, Q4, S1); async config-key helper (S4, S6)
- [x] 1.6 `--no-write-fetch-head` on the new and the two session-end fetches (S12)

## 2. The step

- [x] 2.1 `store-catch-up-state.ts`: map, network queue, reset for tests (C4, Q5, Q8, R12, R13, R18)
- [x] 2.2 `workspace-local-git.ts`: optional SIGTERM-then-SIGKILL ladder (C7)
- [x] 2.3 `store-catch-up.ts`: network phase, steps 1 to 5
- [x] 2.4 `store-catch-up.ts`: steps 6 to 11 under both locks
- [x] 2.5 Marker and event table, with the checks of R10
- [x] 2.6 Mutations M1 to M12 and H1 to H3, tried and listed

## 3. Alerts and events

- [x] 3.1 `reportCopyNotCurrent` with a fingerprint per reason and cause (Q2, R17, S9)
- [x] 3.2 `forwarded` in a clean scope (Q7, R19); WARN line of R16
- [x] 3.3 Alert contract test, census rows, comment in `issue-alerts.tf`, `infra/sentry/README.md`

## 4. Dispatchers

- [x] 4.1 `agent-runner.ts`: call; skip `syncPull` after a refusal, prune instead (R3, S11); `kb-sync-held-readers-census.test.ts`
- [x] 4.2 `cc-dispatcher.ts`: call; ask who holds the lease before the fetch (V5, replaces R11)
- [x] 4.3 Order row in `workspace-storage-notice-dispatch.test.ts`

## 5. Texts

- [x] 5.1 Card body in `chat-copy.ts` and its test (CPO B)
- [x] 5.2 Agent texts in `workspace-storage-notice.ts` (Q8; the CPO's second ruling, 2 and 3)
- [x] 5.3 `.pen` frames `RXXoE` and `AwGyI`, brief, tester template, `alpha-tester-onboarding.md`
- [x] 5.4 End-to-end tests of CPO conditions 4 and 4b

## 6. Records

- [x] 6.1 ADR-358, ADR-068, ADR-348, `model.c4`, header of `git-data-markers.ts`
- [x] 6.2 Runbook section, reason list in `git-data-luks-cutover-5274.md`
- [x] 6.3 Register part B and its five additions, with the corrections in the plan's "Legal"
- [x] 6.4 CLO agent: final read of text against code; both reads into the audit file

## 7. Before the PR is ready

- [x] 7.1 File the issue for Q1; its number into ADR-358 and the register text
- [ ] 7.2 Real-git tests on git 2.47.3; full suite; `tsc`
- [x] 7.3 No line adds `WORKTREE_CARRY_UNSAVED` to code, workflows or scripts
- [x] 7.4 PR body: `Closes #15006`, `Ref #14806`, `Ref #12870`, list of mutations

## 8. After the merge

- [ ] 8.1 Both web hosts run a build with the merge commit
- [ ] 8.2 One day later: Sentry counts as a comment on #15006
