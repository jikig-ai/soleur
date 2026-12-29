---
feature: feat-broker-flag-on-prep-11637
lane: cross-domain
plan: knowledge-base/project/plans/2026-12-29-feat-broker-flag-on-prep-11637-plan.md
issue: 11637
pr: 14924
---

# Tasks: credential broker, first preparation pull request

One commit per phase. The plan holds the detail; the numbers match its steps. Broker off everywhere: no Flagsmith or Doppler change.

## 0. Before the first change

- [x] 0.1 `npm ci` in `apps/web-platform` (this worktree has no `node_modules`)
- [x] 0.2 Read the plan's "Sharp Edges" and the list of files other sessions hold

## 1. A used approval stays remembered (#13618, note 2)

- [x] 1.1 Probe the migration number again: main, every origin ref, every worktree, dev's `_schema_migrations`
- [x] 1.2 Migration test and edit list, red first
- [x] 1.3 Migration 214
- [x] 1.4 Down file (refuses when the function is gone) and verify file
- [x] 1.5 `service.ts` and `vend-create.ts`
- [x] 1.6 Unit tests (the signature check reads 214) and the conformance world
- [x] 1.7 Integration test on the real database; raise the floor in `rls-authz-fuzz.yml`
- [x] 1.8 `migration-rollback.md`, the comments of three older downs, and `dev-ledger-parity.test.sh`
- [x] 1.9 Before the first push with 214: SQL review, and 1.7 green on a throwaway database (the up file is frozen after dev has applied it)

## 2. The battery: six body rules (#13946, T16) and five rows for phase 1

- [x] 2.1 Six body-rule rows, each run on its own with `--only`
- [x] 2.2 Each mutant accepts what the rule refuses
- [x] 2.3 Five rows for phase 1
- [x] 2.4 Two `FLOOR` entries
- [x] 2.5 Every count and the arm boundary, in all files, in this one commit

## 3. A failed flag read while the mirror is 1 (P-1, P-2, Q8)

- [x] 3.1 Decision table in `b1-seam.test.ts`, red first
- [x] 3.2 `storeSaysNotListed` and the branch in `resolveBrokerPosture`
- [x] 3.3 Comments and the event text
- [x] 3.4 Real-factory tests: not listed with web access off and on; one refusing answer
- [x] 3.5 Enrolment order in the comment (the ADR text is 6.3)

## 4. Inbox cost (#13946, T22)

- [x] 4.1 Cost before the change, three runs
- [x] 4.2 Tests, red first
- [x] 4.3 `verifyStoredApproval`; the inbox uses it and gives way every ten approval rows
- [x] 4.4 Reader scan knows the new name
- [x] 4.5 Cost after the change, for the pull request text

## 5. Runbook: off after 72 hours without a scan (Q5)

- [x] 5.1 The rule, its three definitions, and the scan by hand on the first missed day
- [x] 5.2 The four table rows point to it
- [x] 5.3 The open item is marked done

## 6. Decision records

- [x] 6.1 ADR-309 addendum
- [x] 6.2 ADR-309 in-text correction of the ruling ranges
- [x] 6.3 ADR-325 amendment and three in-text markers
- [x] 6.4 Three C4 labels; regenerate the model; `c4-count-parity.test.sh`

## 7. Legal texts (CLO rulings of 2026-12-29)

- [x] 7.1 Register: PA-44 with `#14930`, and two Vendor Mapping additions
- [x] 7.2 Five replacements in three documents and three mirrors; three hashes; the compliance-posture note
- [x] 7.3 Claim ledger row I7
- [x] 7.4 The seven texts M1 to M7 from the rulings file, section "Markers for PR #14924" (memo, PA-43, LIA)
- [x] 7.5 Hash check, the two legal suites, no `b11-v1` left in public documents
- [ ] 7.6 After every rebase: compute the hashes again
- [x] 7.7 The CLO agent reads the final diff of the legal files (approved at 855e10d42f, no corrections)

## 8. Before the merge

- [ ] 8.1 Typecheck, the named suites, `--check-anchors`; CI's required `test` check on the pushed head
- [ ] 8.2 Migration number and overlapping pull requests checked once more
- [ ] 8.3 Pull request text: `Ref` for #11637, #13946, #13618; `Closes #13322`; inbox cost; the `TC_VERSION` assessment

## 9. After the merge

- [ ] 9.1 Release jobs migrate, verify-migrations, deploy and verify-peer-deploy pass; `verify/214` reads bad=0
- [ ] 9.2 Comments on #13946 (with the two conditions before mirror 1), #13618, #11637 and #13322 (text 1d with `#14930`)
- [ ] 9.3 Count the two inbox events (AC19) for the 24 hours before the deploy and the first full 24 hours after it, on #13946
