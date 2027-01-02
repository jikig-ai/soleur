# Tasks: fix store save refused after merging an older branch (#15060)

Plan: [2027-01-01-fix-store-save-refused-after-merging-older-branch-plan.md](../../../plans/2027-01-01-fix-store-save-refused-after-merging-older-branch-plan.md).
Evidence: [measurements.md](./measurements.md). Rulings: [decision-challenges.md](./decision-challenges.md).

Hold: no production act and no merge without the user's typed go that names the exact command. No auto-merge. No file under `apps/web-platform/infra/`.

## 0. Preconditions

- [x] 0.1 Add this plan's line to `BASELINE_DECLARED_PROBES` in `plugins/soleur/test/preflight-discoverability-test.test.ts` (red until then)
- [x] 0.2 Fetch `origin/main`; if PR 15091 has merged, merge `main` in and reconcile the three shared files
- [x] 0.3 Re-read the functions the plan names

## 1. Failing test first

- [x] 1.1 Build the fixture (fork at C1, store from C5) in `git-data-replication-old-fork-real-git.test.ts` and assert it
- [x] 1.2 Control (a): today's push is refused with `unresolved delta`
- [x] 1.3 Row (b): the save lands. Commit it failing (AC1)
- [x] 1.4 Make `git-data-local-transport.ts` take production's whole fourth argument

## 2. The typed option

- [x] 2.1 Tests, then `pushShallowFile` in `host-git.ts` (Guard 1)
- [x] 2.2 Tests, then `shallowBoundaries` and the three `push.*` settings in `gitWithPrivateKeyAuth` (AC7, AC8, AC17)

## 3. The helper module

- [x] 3.1 Tests, then `planCarrier` in `git-data-push-carrier.ts`
- [x] 3.2 Tests, then `makeCarrier` with planted name, encoding and commit-graph

## 4. The save

- [x] 4.1 Full listing, with the fallback for a too-large answer (AC18)
- [x] 4.2 Helper push before step 1, lease from the newest listing (AC2 to AC6)
- [x] 4.3 Classification and the single repair, with the turn of the heads and the cap of 100 (AC9, AC10, AC13)
- [x] 4.4 Delete after the marker clear, and of a leftover (AC12)
- [x] 4.5 Shutdown rules (AC14)
- [x] 4.6 Report fields `carrier` and `refusal`, op `git_data_push_cut_failed`, slot-time comment
- [x] 4.7 Later reads (AC11), real key-auth path (AC16), 25 seeded histories (AC19)

## 5. Proof

- [x] 5.1 The confirmed line (AC15)
- [x] 5.2 The follow-through script and its suite (Guard 3)
- [x] 5.3 Registrations: `test-all.sh`, shard and duration lists, affected paths, emitter-read lint, `repo-wide-suites.ts`, push census

## 6. Records

- [x] 6.1 ADR-068 and ADR-050 addenda; `model.c4` descriptions and the regenerated JSON
- [x] 6.2 Runbook lines
- [x] 6.3 Follow-up issue for the git-data host (stale `shallow.lock`, helper ref in `git-data-refs-assert.sh`)
- [x] 6.4 Comments on #13350 and #14713

## 7. Verification before review

- [x] 7.1 Suites, affected gate, `tsc --noEmit`
- [x] 7.2 Git 2.47.3 and 2.53.0 in throwaway containers, with two saves at the same moment
- [x] 7.3 Time a repair with 100 old tags; lower the cap if needed
- [x] 7.4 Every guard mutation once, with the test that went red (AC20)
- [x] 7.5 The script once, read-only, against the live rows
- [x] 7.6 PR body: `Ref #15060`, the merge command that waits for the typed go (AC23)

## 8. After the merge (typed go needed)

- [ ] 8.1 Read the deployed version
- [ ] 8.2 Enrol the follow-through with `autoclose=never`
- [ ] 8.3 Read the result from telemetry; close #15060 as the plan says (AC24), then remove the confirmed line
