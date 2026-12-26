---
lane: cross-domain
plan: knowledge-base/project/plans/2026-12-26-fix-push-object-isolation-plan.md
issue: 14597
---

# Tasks: run the approved push from a private, complete object store

The plan is authoritative; this list only orders the work. Stop before the merge (last task).

## 0. Preconditions

- [ ] 0.1 720 s heartbeat measurement in the product image, offline. No gap above 40 s, else use the T16 fallback
- [ ] 0.2 512 MiB memory measurement in the product image with a 100 MB delta, else use the T27 fallback
- [ ] 0.3 Store at all bounds together; set the object limit (T35)
- [ ] 0.4 Merge `origin/main`; re-read battery totals, ADR addenda, census rows and the register anchor
- [ ] 0.5 Load `soleur:typescript-node`

## 1. Copy, import, seal (commit 1)

- [ ] 1.1 Fixture helper `test/helpers/approved-push-fixture.ts` (UUID workspace, private `WORKTREE_ROOT`)
- [ ] 1.2 RED then GREEN: sealed handle and environment in `git-hardened-env.ts`
- [ ] 1.3 RED then GREEN: `approved-push-runs.ts` (run uuid as key, queue, places per process, workspace and user, promised bytes, end causes)
- [ ] 1.4 RED then GREEN: `git-env-paths.ts` move and `approved-push-copy.ts`
- [ ] 1.5 RED: store suite with stub children; real-git property tests with control arms
- [ ] 1.6 GREEN: `approved-push-store.ts`
- [ ] 1.7 Census rows and `repo-wide-suites.ts`

## 2. Switch (commit 2)

- [ ] 2.1 `git-auth.ts`: `sealed` key, excludes `hardened`, askpass before the mint, bounded mint, last check and spawn in one block
- [ ] 2.2 `push-branch.ts`: sealed form, start line and outcome line
- [ ] 2.3 Hardened suites and the census arm; run the untouched legacy suites

## 3. End events, repository check, texts (commit 3)

- [ ] 3.1 Tests from the real events, then the calls in `ws-handler.ts`, `cc-dispatcher.ts`, `agent-session-registry.ts`
- [ ] 3.2 `connected-repo-revalidate.ts`, used by the read tools and the push
- [ ] 3.3 New ending, reason texts, tool label; the missing-content remedy tested from start to end
- [ ] 3.4 Pin the log lines: plain text, closing ` {}`, no identifier; fingerprints and closed causes

## 4. Cleanup and erasure (commit 4)

- [ ] 4.1 `approved-push-reaper.ts`, start in `index.ts`; SIGTERM reports every run before the session drain
- [ ] 4.2 Erasure hook in `workspace.ts`, label in `workspace-reap-error.ts`
- [ ] 4.3 `infra/ci-deploy.sh` reap arms, header, fixtures 7e2 and 7i, parity test

## 5. Battery (commit 5)

- [ ] 5.1 Re-anchor `G1-ISO*` and `G1-HD*`
- [ ] 5.2 Add APS, APE and APR rows; `--only`, then `--check-anchors`
- [ ] 5.3 Move all seven mirrors of the totals together; re-tile the CI arms

## 6. Records and wording (commit 6)

- [ ] 6.1 ADR-309 addendum and pointers, ADR-338 pointer, handover pointer
- [ ] 6.2 C4 sentence and regenerated JSON
- [ ] 6.3 Article 30 amendment, every figure checked against the code
- [ ] 6.4 Module headers
- [ ] 6.5 Wording leftovers of comment 8068206766 (three groups)
- [ ] 6.6 File the four follow-up issues and link them in the PR body

## 7. Stop

- [ ] 7.1 CI green, review done, PR body complete (AC22)
- [ ] 7.2 Stop before the merge and ask for the operator's typed go, naming both production writes
- [ ] 7.3 After the merge: `apply-deploy-pipeline-fix.yml` green for both hosts (AC23); reaper line from each web host (AC24)
