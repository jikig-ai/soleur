# Tasks: jump-flip-preflight connector_census two-holder branch (Ref #12867, ADR-327 step 3, PR 2)

Plan: knowledge-base/project/plans/archive/20261221-163009-2026-12-21-feat-preflight-two-connector-census-plan.md
Decisions (CTO F1-F34): knowledge-base/project/specs/archive/20261221-163009-feat-one-shot-12867-preflight-two-connector-census/decision-challenges.md

## Phase 0 - Baseline
- 0.1 Time `bash scripts/jump-flip-preflight.test.sh` before any edit; record it for the PR body.
- 0.2 Time one JFP_ONLY_ITEM-filtered run and one full-act run; write the runtime budget table (<= 540 s) before adding rows.

## Phase 1 - RED (scripts/jump-flip-preflight.test.sh)
- 1.1 `two_holder_fixtures` group helper (not mk_root): real guard lib + soft-loaded siblings (keep mk_root's C2 jump-holder-gate.sh stub) + REAL scripts/lib/bearer-curl.sh; a missing file is one named FAIL row.
- 1.2 `curl` stub in $STUB generated with ABSOLUTE paths (no JFP_FX/HOME): host must be de.sentry.io (refusal log asserted empty); log URL and -o path; read own /proc/$$/environ and cmdline, record yes/no for keys within PATH/LC_ALL/TMPDIR/HOME and for any fixture secret value; yes/no for stdin bearer = fixture-sentry-ro; write body to -o; print code.
- 1.3 run_sut always exports the fixture Sentry values (RO unless no_sentry_cred; RW/AUTH/API/inherited ACTIONS), ZZ_CANARY=fixture-canary, TMPDIR=$FX/tmp, RUNNER_TEMP=$FX/runner_temp, and forwards JFP_ONLY_ITEM from $FX/only_item; gh + cloudflare stubs check Sentry values; the group gets its own row helper.
- 1.4 Convert the WHOLE existing #7797 xtrace loop + "no credential set, exit 2" row to env -i, $STUB_SLEEP:$STUB PATH, JFP_TEST fixture, --act jb2-merge on the two-holder fixture, assert no stub call; X1-X5 added to the loop.
- 1.5 Helpers sentry_rows, cf_two; synthesized UUIDs only.
- 1.6 Rows S1 (full act), S2, S4, S5a, S5b, S6, S8, S8b, S8c, S9, S10, C2, C3, U2-U5, F2-F4, P1-P4, T1, T2, T2b, X6, AL, BF; rewrite the old 2-holder row (full act) AND its follow-on `post-C-b`/`Sentry bastion-identity` evidence assertion; tighten the existing n=1 web-2 ok evidence assertions to exact equality.
- 1.7 Run: new rows RED for the right reason; existing rows green.

## Phase 2 - GREEN (scripts/jump-flip-preflight.sh)
- 2.1 First executable line: imported-function sweep; `ulimit -c 0`. After the xtrace refusal: set +a; export -n SENTRY_ISSUE_RO_TOKEN; unset RW/AUTH/API/ACTIONS. Xtrace list (${NAME:+x}), header --only-secrets, Cloudflare env -u gain the five names.
- 2.2 `ONLY_ITEM=""` at top level; inside the existing JFP_TEST block: ONLY_ITEM from JFP_ONLY_ITEM and the live-credential/DOPPLER_ENVIRONMENT refusal (exit 78); early return in item().
- 2.3 it_connector_census: committed-set gate (>1 web host bad; want web-2), `_census_two` (verdict order per plan), `_census_sent_id` (set +a, allowlist PATH|LC_ALL|TMPDIR, TMPDIR=HOME=$TMPD, source + declare -F check, xtrace re-check, bind token last as a plain assignment, strict parse); truncate opened_at fractions before _epoch.
- 2.4 Suite green, MIN_CASES raised; run sentry-events-dataset-pins.test.sh, tests/scripts/test-bastion-host-replace-gate.sh, fixture-relative-assert.test.sh (regenerate baseline only if counts moved).
- 2.5 One-time scratch mutation pass M1-M21 + H2; record table for the PR body.

## Phase 3 - Docs
- 3.1 ADR-289 `## Addendum 2026-12-21 (Ref #12867)` (both residuals) + supersede note on the 2026-12-12 addendum (additions only; never "cannot write").
- 3.2 bastion-host.md connector_census verdict table in "The tunnel connector" section + pointer from the --record-arm block.
- 3.3 `bun test plugins/soleur/test/components.test.ts`; re-read model.c4/views.c4/spec.c4 (no change) and run c4-count-parity.
- 3.4 Comment on #14301 naming `_census_sent_id` as a second consumer of `_bhrg_cg_sent_id`.

## Phase 4 - Live read-only verification and ship prep
- 4.1 Run the preflight `--act jb2-merge --jb2-pr 14397` under doppler prd_terraform with the header's --only-secrets list (no set -x); record only the connector_census line.
- 4.2 Suite runtime after; binding number is CI's required test check per-suite duration (<= 540 s).
- 4.3 PR body: `Ref #12867` (no Closes), runtime before/after, mutation table, live line; J-d/J-e merges and dispatches stay owner-gated.
