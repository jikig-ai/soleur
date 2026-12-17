# Tasks: keyward custody audit fails closed on unknown names (#13783)

Plan: `knowledge-base/project/plans/2026-12-17-feat-keyward-custody-audit-fail-closed-unknown-names-plan.md`.
Rulings: `decision-challenges.md` in this directory (T, R, V rows). Out of scope: O1 (#14249), O3
(#14171); no deploy, mint, revoke or Cloudflare read.

## Phase 1: Tests first (RED)

- [ ] 1.1 Extend `case_` in `apps/keyward/bin/keyward-custody-audit.test.sh` to write `token_permission_groups.json`, `iam_permission_groups.json` and an optional `names.json`; default listings are a baseline joined with the case's holder names (V14c)
- [ ] 1.2 Real-file row generates its listing fixtures from `apps/keyward/bin/keyward-custody-names.json` at test time; a copy with one appended custody name stays at exit 0 (V20)
- [ ] 1.3 Fixture-only `names.json` for placeholder names (`Analytics`, `Workers Routes Read`, `Workers CI Read`, `Developer Platform Content Read-Only`, `Domain DNS`) (R11)
- [ ] 1.4 Update `$T/broken`, `$T/nogroups` and `$FX` to write the two listing fixtures and assert messages
- [ ] 1.5 Extend the fake `curl`: `tokens/permission_groups` with no query string, `iam/permission_groups?per_page=50&page=N`, a logged query-string refusal line (V14d), and a refusal mode (exit 22, error 9109)
- [ ] 1.6 Flip the existing case-insensitive rows to exit 2 `unclassified` (V1)
- [ ] 1.7 Add every row in the plan's `## Test Scenarios`, the CI canonical-form row (V6), and the floor check with its fixed length plus one behavioural row per namespace (V9)
- [ ] 1.8 Raise `EXPECTED=` to the new passing-row count, directly above its `if`; comment at the floor array
- [ ] 1.9 Edit `apps/keyward/worker/test/admin-cli.test.js`: exit-2 row asserts prefix, `keyward-custody-names.json`, `keyward-revoke.js`; add an exit-127 row
- [ ] 1.10 Run both suites and confirm the new rows fail against the current code

## Phase 2: Classification file

- [ ] 2.1 Create `apps/keyward/bin/keyward-custody-names.json` from published Cloudflare docs, canonical form, `source` = docs URLs + capture date, no account id (T9, R10)
- [ ] 2.2 Include the custody floor (20 pairs plus any published Durable Object storage group) (R11, V13)
- [ ] 2.3 Put watch-token and deploy-token read groups in `permission_groups.safe`

## Phase 3: Audit (GREEN)

- [ ] 3.1 Check order: xtrace, `CF_ACCOUNT_ID`, file, fetches, structural (incl. allowed-id presence), classification, name-dependent checks (R1, V14a)
- [ ] 3.2 Replace `${VAR:?}` with `[[ -n ]] || die`; `|| die` on `HERE` and every new jq/cat call; no `local v=$(...)` (V12)
- [ ] 3.3 File check: parse, shape, exact overlap, before the first request (V6)
- [ ] 3.4 `fetch_one` for `tokens/permission_groups` with the R6 checks; `iam/permission_groups` through unchanged `fetch_all` (V3); non-empty and named items (R5)
- [ ] 3.5 Partial report on a name-listing failure, with the mint-group remedy on refusal (V17, V21)
- [ ] 3.6 Classification pass over the three exact name paths, exact `has` lookups (V1, V11), holder scope per R7
- [ ] 3.7 Unknown report: one line per (namespace, name), all sources, `(allowed)` marks, remedy, `no holder verdict rendered` (V8, V16)
- [ ] 3.8 Flags via custody lookup; "carries custody" proof after classification with the new message
- [ ] 3.9 One `stale permission_groups:` line; summary `scanned ... flags=N stale=N` on exit 0/1 only (V2, V7)
- [ ] 3.10 Delete `DANGER`/`DANGER_ROLE`; rewrite the header comment (no names, no "case-insensitively")
- [ ] 3.11 Suite green; `bash scripts/guard-vacuity-floor.test.sh` passes

## Phase 4: Caller, docs, ADR, ownership

- [ ] 4.1 `apps/keyward/bin/keyward-admin.ts`: exit-2 message helper with the recovery cycle (R9, V25)
- [ ] 4.2 README `## Custody` (classification, exact matching, stale, fast-unblock, both emergency branches, paste only `custody-audit:` lines, canonical-form command), `## Deploy token lifecycle` (V17), enrollment and slice C precondition (V23)
- [ ] 4.3 ADR-341: principle 5 line, `## Amendment 2026-12-17` with policy and residuals, `amended_by` entry
- [ ] 4.4 `.github/CODEOWNERS` row for `apps/keyward/bin/keyward-custody-names.json`

## Phase 5: Verify

- [ ] 5.1 `bash apps/keyward/bin/keyward-custody-audit.test.sh`; keyward worker tests (`admin-cli.test.js`, `account-census.test.js`)
- [ ] 5.2 `bash scripts/guard-vacuity-floor.test.sh`; `bash plugins/soleur/test/c4-count-parity.test.sh`
- [ ] 5.3 Re-measure the suite and update `scripts/suite-durations.tsv`
- [ ] 5.4 `npx markdownlint-cli2` on changed markdown; CI `test` green on the pushed head

## Phase 6: Ship follow-through

- [ ] 6.1 Precondition comments on #14171 and Epic #13620: O5 and slice C wait for an exit-0 audit receipt (R13, V23)
- [ ] 6.2 Forecast comment on #14249: first deploy after merge expected to exit 2 once (V22)
