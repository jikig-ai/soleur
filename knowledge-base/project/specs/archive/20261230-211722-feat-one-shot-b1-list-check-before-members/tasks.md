---
feature: feat-one-shot-b1-list-check-before-members
plan: knowledge-base/project/plans/archive/20261230-211722-2026-12-30-feat-b1-list-check-before-members-plan.md
lane: cross-domain
date: 2026-12-30
---

# Tasks: migration 216, the B-1 check reads the list first

**No push may carry the SQL before task 3 is done: the first push freezes both files on DEV.** Details are in the plan.

## 1. Tests first (local, no push)

- [x] 1.1 `216-body-edits.ts` and `216-credential-broker-b1-admission-list-first.test.ts`, red
- [x] 1.2 Two assertions and two inline fixtures in `verify-sql-string-literals.test.ts` (comments removed with `stripSqlComments`), red on verify/203
- [x] 1.3 Four live cases in `credential-broker-b1-b11.integration.test.ts`; case 3 runs the whole down as `postgres`
- [x] 1.4 `rls-authz-fuzz.yml`: floor 20 to 24, two verify files in `paths:`; `PIN_LATER` entry after 215

## 2. SQL (local, no push)

- [x] 2.1 Migration 216: 203's function plus the one insertion, `REVOKE` and `GRANT`
- [x] 2.2 Down: refusal unless the live body is 216's or 203's (md5), then 203's body; header as in the plan, no backslash
- [x] 2.3 verify/216; repair of verify/203 (keep the three strings that the shape test of 202 reads)

## 3. Review and proof before the first push

- [x] 3.1 Live cases green on a local stack
- [x] 3.2 Review of the up and the down by data-integrity-guardian and security-sentinel; fix findings
- [x] 3.3 After the last SQL edit: delete 216's row from the local ledger, apply again, live cases again
- [x] 3.4 216 is still the next free number on `origin/main`; if not, take the next free one
- [x] 3.5 Push; both `git hash-object` values in the pull request (the line for #9051 goes to the caller)

## 4. Records

- [x] 4.1 Dated marker in ADR-325 and two in the assessment, sections 2 and 11
- [x] 4.2 Section for 216 in `migration-rollback.md`
- [x] 4.3 CLO agent: attestation with `head_read`, wording of the marker, `later_review` pointers

## 5. After the release (agent, read-only on production)

- [ ] 5.1 `migrate` green; run the command of phase 5, step 2; output on PR #15032 and #13946
- [ ] 5.2 #13946: tick the box for the migration, leave the box for the public texts open, add the read before the flip
- [ ] 5.3 Comment on #9471 about verify/203
- [ ] 5.4 Part (b), the public texts: draft PR #15038 exists; merge only under `clo-rulings-2026-12-30.md`, sections 3 and 5
