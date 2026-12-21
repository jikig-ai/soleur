# Tasks: jump-flip-preflight connector_census two-holder branch (Ref #12867, ADR-327 step 3, PR 2)

Plan: knowledge-base/project/plans/2026-12-21-feat-preflight-two-connector-census-plan.md
Decisions (CTO F1-F26): knowledge-base/project/specs/feat-one-shot-12867-preflight-two-connector-census/decision-challenges.md

## Phase 0 - Baseline
- 0.1 Time `bash scripts/jump-flip-preflight.test.sh` before any edit; record it for the PR body.

## Phase 1 - RED (scripts/jump-flip-preflight.test.sh)
- 1.1 `two_holder_fixtures` group helper (not mk_root): real guard lib + soft-loaded siblings (keep mk_root's C2 jump-holder-gate.sh stub) + REAL scripts/lib/bearer-curl.sh; a missing file is one named FAIL row.
- 1.2 `curl` stub in $STUB: host must be de.sentry.io; log URL; record env leaks, argv token, stdin bearer; write sentry_body to -o; print sentry_code.
- 1.3 run_sut always exports the fixture Sentry values (RO unless no_sentry_cred; RW/AUTH/API/inherited ACTIONS); gh + cloudflare stubs record SENTRY_*.
- 1.4 Existing #7797 xtrace loop + "no credential set, exit 2" row: env -u all five Sentry names; X1-X5 added to the loop.
- 1.5 Helpers sentry_rows, cf_two; synthesized UUIDs only.
- 1.6 Rows S1 (full act), S2, S4, S5a, S5b, S6, S8, S8b, S8c, S9, S10, C2, C3, U1-U5, N1, F2-F4, P1-P3, T1; rewrite the old 2-holder row (full act).
- 1.7 Run: new rows RED for the right reason; existing rows green.

## Phase 2 - GREEN (scripts/jump-flip-preflight.sh)
- 2.1 After the xtrace refusal: export -n SENTRY_ISSUE_RO_TOKEN; unset RW/AUTH/API/ACTIONS. Xtrace list (${NAME:+x}), header --only-secrets, Cloudflare env -u gain the five names.
- 2.2 JFP_TEST-only JFP_ONLY_ITEM filter in item().
- 2.3 it_connector_census: committed-set gate (>1 web host bad; want web-2), `_census_two` (verdict order per plan), `_census_sent_id` (allowlist scrub, unset -f bc_curl curl jq, TMPDIR=$TMPD, bind after scrub, declare -F check, strict parse).
- 2.4 Suite green, MIN_CASES raised, <= 540 s; run sentry-events-dataset-pins.test.sh, tests/scripts/test-bastion-host-replace-gate.sh, fixture-relative-assert.test.sh (regenerate baseline only if counts moved).
- 2.5 One-time scratch mutation pass M1-M14 + H2; record table for the PR body.

## Phase 3 - Docs
- 3.1 ADR-289 `## Addendum 2026-12-21 (Ref #12867)` (both residuals) + supersede note on the 2026-12-12 addendum (additions only; never "cannot write").
- 3.2 bastion-host.md connector_census verdict table in "The tunnel connector" section + pointer from the --record-arm block.
- 3.3 `bun test plugins/soleur/test/components.test.ts`; re-read model.c4/views.c4/spec.c4 (no change) and run c4-count-parity.
- 3.4 Comment on #14301 naming `_census_sent_id` as a second consumer of `_bhrg_cg_sent_id`.

## Phase 4 - Live read-only verification and ship prep
- 4.1 Run the preflight `--act jb2-merge --jb2-pr 14397` under doppler prd_terraform with the header's --only-secrets list (no set -x); record only the connector_census line.
- 4.2 Suite runtime after (<= 540 s).
- 4.3 PR body: `Ref #12867` (no Closes), runtime before/after, mutation table, live line; J-d/J-e merges and dispatches stay owner-gated.
