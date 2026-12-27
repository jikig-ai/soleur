# Tasks: keyward custody audit fails closed on unknown names (#13783)

Plan: `knowledge-base/project/plans/2026-12-17-feat-keyward-custody-audit-fail-closed-unknown-names-plan.md`.
Rulings: `decision-challenges.md` in this directory (T, R, V rows). Out of scope: O1 (#14249), O3
(#14171); no deploy, mint, revoke or Cloudflare read.

## Phase 1: Tests first (RED)

- [x] 1.1 Extend `case_` in `apps/keyward/bin/keyward-custody-audit.test.sh` to write `token_permission_groups.json`, `iam_permission_groups.json` and an optional `names.json`; default listings are a baseline joined with the case's holder names (V14c)
- [x] 1.1a `case_`: several required substrings plus `NOT=`; run with `env -u CF_AUDIT_TOKEN`; every exit-2 row asserts its branch's message
- [x] 1.1b `live_copy <names-file|absent>` helper; Guard 2, file-absent and unset-`CF_ACCOUNT_ID` rows run through it with an empty fake-curl log and a message naming the defect
- [x] 1.2 Real-file row generates listings from `permission_groups.*` and one member per `roles.*` name (custody names as custodians) at test time, exit 0 `flags=0`; stale variant drops one name and asserts `stale=1` (V20)
- [x] 1.2a `real_file_checks <path>` run on the committed file and on a copy edited with the README's canonical jq command
- [x] 1.2b Token-groups row reads `SHAPES` from `keyward-mint.js` and the watch groups from `apps/keyward/infra/tokens.tf`; control copy with a renamed group fails
- [x] 1.3 Fixture-only `names.json` for placeholder names (`Analytics` as a permission group, `Workers Routes Read`, `Workers CI Read`, `Developer Platform Content Read-Only`, `Domain DNS`) (R11). Amended at review (PAT-1, PAT-7): `Workers Routes Read`, `Workers CI Read`, `Domain DNS` and the `Analytics` role are real names and now sit in the production file.
- [x] 1.4 Update `$T/broken`, `$T/nogroups` and `$FX` to write the two listing fixtures and assert messages
- [x] 1.5 Extend the fake `curl`: `tokens/permission_groups` with no query string (own filename rule), `iam/permission_groups?per_page=50&page=N`, the 12-argument shape kept; exact-URL log count row and a direct instrument row for the query-string refusal (V14d); refusal mode (exit 22, error 9109)
- [x] 1.6 Flip `case-variant-role-flagged` and `case-variant-group-flagged` to exit 2 `unclassified` and rename the `# --- case-insensitive names ---` header (V1)
- [x] 1.7 Add every row in the plan's `## Test Scenarios` (including refusal-with-everything-classified, malformed items, `(legacy)` superstring, inverse namespace, fixture-plus-token, two-value file, and the controls), the CI canonical-form row (V6, byte equality, printable ASCII), and the floor check with its fixed length, its control copy, and one behavioural row per namespace (V9)
- [x] 1.8 Raise `EXPECTED=` to the new passing-row count, directly above its `if`; comment at the floor array
- [x] 1.9 Edit `apps/keyward/worker/test/admin-cli.test.js`: exit-2 row asserts prefix, `keyward-custody-names.json`, `keyward-revoke.js`; add an exit-127 row
- [x] 1.10 Run both suites and confirm the new rows fail against the current code, recording each row's expected failure reason (exit-127 admin row already passes: it pins the refactor)

## Phase 2: Classification file

- [x] 2.1 Create `apps/keyward/bin/keyward-custody-names.json` from published Cloudflare docs, canonical form, `source` = docs URLs + capture date, no account id (T9, R10)
- [x] 2.2 Include the custody floor (20 pairs plus any published Durable Object storage group) (R11, V13)
- [x] 2.3 Put watch-token and deploy-token read groups in `permission_groups.safe`

## Phase 3: Audit (GREEN)

- [x] 3.1 Check order: xtrace, `CF_ACCOUNT_ID`, file, fetches, structural (incl. allowed-id presence), classification, name-dependent checks (R1, V14a)
- [x] 3.2 Replace `${VAR:?}` (`CF_ACCOUNT_ID` at top level, `CF_AUDIT_TOKEN` in `fetch_all`) with `[[ -n ]] || die`; `|| die` on `HERE` and every check (errexit is off in `$(...)`); no `local v=$(...)` (V12); fixture mode decided once; fixture dir plus token exits 2
- [x] 3.3 File check: exactly one JSON value, shape, exact overlap, before the first request (V6)
- [x] 3.4 `fetch_one` for `tokens/permission_groups` with the R6 checks; `iam/permission_groups` through unchanged `fetch_all` (V3); non-empty and named items (R5)
- [x] 3.5 Partial report on a name-listing failure, with the mint-group remedy on refusal; exits 2 even with zero unknowns; header points at the line above, stderr never captured (V17, V21)
- [x] 3.6 Classification pass over the three exact name paths via `list()`/`named()`, no `?`/`objects`/`strings`/`values`/type-`select`, exact `has` lookups (V1, V11), holder scope per R7; emits one `verdict` field dispatched by `case` defaulting to 2
- [x] 3.7 Unknown report: one line per (namespace, name), all sources (ids via `tojson`), `(allowed)` marks, `(non-ASCII)` mark, remedy, `no holder verdict rendered` (V8, V16)
- [x] 3.8 Flags via custody lookup, names on `FLAG` lines via `tojson`; "carries custody" proof after classification with the new message
- [x] 3.9 One `stale permission_groups:` line; summary `scanned ... flags=N stale=N` on exit 0/1 only (V2, V7)
- [x] 3.10 Delete `DANGER`/`DANGER_ROLE`; rewrite the header comment (no names, no "case-insensitively")
- [x] 3.11 Suite green; `bash scripts/guard-vacuity-floor.test.sh` passes

## Phase 4: Caller, docs, ADR, ownership

- [x] 4.1 `apps/keyward/bin/keyward-admin.ts`: exit-2 message helper with the recovery cycle (R9, V25)
- [x] 4.2 README `## Custody` (replace "Names match case-insensitively."; classification, exact matching, stale, fast-unblock, both emergency branches, paste only `custody-audit:` lines, PR carries names only, canonical-form command), `## Deploy token lifecycle` (V17), enrollment and slice C precondition (V23)
- [x] 4.3 ADR-341: principle 5 line, `## Amendment 2026-12-17` with policy and residuals, `amended_by` entry
- [x] 4.4 `.github/CODEOWNERS` row for `apps/keyward/bin/keyward-custody-names.json`

## Phase 5: Verify

- [x] 5.1 `bash apps/keyward/bin/keyward-custody-audit.test.sh`; keyward worker tests (`admin-cli.test.js`, `account-census.test.js`)
- [x] 5.2 `bash scripts/guard-vacuity-floor.test.sh`; `bash plugins/soleur/test/c4-count-parity.test.sh`
- [x] 5.3 Re-measure the suite and update `scripts/suite-durations.tsv`
- [ ] 5.4 `npx markdownlint-cli2` on changed markdown; CI `test` green on the pushed head

## Phase 6: Ship follow-through

- [x] 6.1 Precondition comments on #14171 and Epic #13620: O5 and slice C wait for an exit-0 audit receipt (R13, V23)
- [x] 6.2 Forecast comment on #14249: first deploy after merge expected to exit 2 once (V22)
