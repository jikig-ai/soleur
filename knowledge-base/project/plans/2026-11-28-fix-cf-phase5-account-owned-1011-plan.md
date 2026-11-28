---
title: "fix(cloudflare): Phase 5 token tooling handles endpoints that refuse account-owned tokens (code 1011)"
type: fix
date: 2026-11-28
slug: fix-cf-phase5-account-owned-1011
branch: feat-one-shot-13137-cf-token-1011
issue: 13137
closes: 13137
priority: p2
domain: engineering
lane: cross-domain
brand_survival_threshold: none
---

# fix(cloudflare): Phase 5 token tooling handles code 1011

Spec lacks valid lane: defaulted to cross-domain (TR2 fail-closed).

## Overview

Cloudflare's Page Rules endpoint refuses account-owned tokens (HTTP 400, code 1011). The Phase 5 runbook, the committed
browser bodies, the bootstrap and the read-only wrapper did not model that answer, so a live key was swapped to a token
its consumer could not use. This PR teaches them to, before the next rotation (#13085). It makes no production write.
Rulings: `knowledge-base/project/specs/feat-one-shot-13137-cf-token-1011/decision-challenges.md` (rows A to G); this
plan does not repeat their rationale.

## Research Insights

**Premise Validation.** #13137, #12931 and #13085 are open. Collision check: only PR #13138 (this branch). All cited
files exist on `origin/main` (branch base is current). State from the #12931 records of 2026-11-28: the three old tokens
are revoked and their `_PREV` deleted; live are PAGERULES `65c14d6c` (user-owned), AUDIT `fa2b2a53` and ANALYTICS
`0248314f` (account-owned); expiry 2027-02-20T23:09:48Z.

**Found beyond the issue text.**

- The issue says to keep `refuse_ids` as the old-owner pins. Those three tokens are deleted, so that literal can never
  match again and `old-owner-login` could not fire. Ruling C.
- The browser suite's P-holds row pins the runbook's section 6 holds to the archived plan, so a hold edit reds it.
  Ruling E.
- The vendor documents the fact: the account-owned-token compatibility matrix lists Page Rules as not supported, SSL/TLS
  and Rulesets as supported, and does not list GraphQL Analytics, Audit Logs, Zone settings or Notifications
  (https://developers.cloudflare.com/fundamentals/api/get-started/account-owned-tokens/, read 2026-11-28). It names no
  error code. Section 5 cites it; the measured read stays the evidence.

**Files** (`S` = `knowledge-base/project/specs/archive/20261127-221105-feat-one-shot-12931-phase5-token-remint`):

- `S/p5-mint.js` step 1 reads the account permission-group list for both owners; the suite stub already serves
  `/api/v4/user/tokens/permission_groups` from `world.userGroups`.
- `S/p5-revoke.js`: `unpinned` (before any request) then `soleur-name` block `65c14d6c`.
- `S/bootstrap.sh`: `bearer_get` and `graphql_gate` already take what a staged read needs; `plan_swap` runs at plan and
  at apply.
- `plugins/soleur/scripts/cloudflare-readonly.sh` `cf_get`: no 400 arm. Its suite pins `jq and date are used in exactly
  9 places`, closed name sets, and mutation anchors on `2??) : ;;` followed by `401)` in `cf_get`, so the new arm goes
  after `404)`, never between those two lines. `bash` suite mutation floors are exact counts.
- The shas of the two edited bodies are quoted in `S/p5-browser.sha256` and in the runbook (section 5 block, the
  PAGERULES mint hold, the PAGERULES revoke hold, section 12 step 4). The archived plans quote older shas and are never
  edited.

**Learnings applied.** `2026-11-03-base-image-cve-bump-is-a-pin-census-not-a-digest-edit.md` (grep every quote of the
old sha); `2026-11-27-a-procedure-written-for-a-future-pr-drew-every-review-finding.md` (runbook prose carries only what
the step needs); `patterns/mutation-score-is-not-predicate-correctness.md` (escape inputs: another code, 1011 at index
1, a string `"1011"`, a non-JSON 400); `patterns/early-exit-reader-under-pipefail.md`.

**Property List.**

1. A staged token its consumer endpoint refuses never reaches a live key.
2. A read that meets code 1011 says so, and is not mistaken for an outage.
3. A user-owned mint resolves its groups from the list that login can grant.
4. The next rotation can revoke a token this runbook minted, and only that key's older token.
5. The old-owner login is still refused for a user mint.
6. A fresh session following the runbook mints PAGERULES user-owned and does the steps in an order that works.

**Cut List.** Negative control on the pre-swap read (ruling A). A `--staged` wrapper flag (F9). A per-rotation pin edit
in `p5-revoke.js` (ruling B). Section 2 and manifest edits now (ruling F).

## Files to Edit

1. `S/p5-mint.js`, `S/p5-revoke.js`, `S/p5-browser.sha256`
2. `S/bootstrap.sh`
3. `S/decision-challenges.md` (the 2026-11-28 ruling row, and one row each for the amended D7, F9' and P-holds)
4. `knowledge-base/engineering/operations/runbooks/cloudflare-old-login-token-remint.md`
5. `plugins/soleur/scripts/cloudflare-readonly.sh`, `plugins/soleur/test/cloudflare-readonly.test.sh`
6. `tests/scripts/test-cf-old-login-token-remint-browser.sh`, `tests/scripts/test-cf-old-login-token-remint-bootstrap.sh`
7. `scripts/lib/test-affected-paths.sh` (the browser suite no longer reads the archived plan); the matching
   `scripts/test-affected-kb-consumers.baseline.txt` row only if its gate asks
8. `plugins/soleur/agents/engineering/infra/infra-security.md` (one sentence, ruling G)

## Files to Create

None.

## Open Code-Review Overlap

None (queried 2026-11-28 for each path above).

## Implementation Phases

Write the failing rows first in each phase (`cq-write-failing-tests-before`).

### Phase 1 - `p5-mint.js` and `p5-revoke.js`

1. Mint: the group read path is `/api/v4/user/tokens/permission_groups` for `owner:"user"`, the account path
   otherwise. Update the header (ARGS `account_id`, FLOW, ENDPOINTS).
   Rows: M18d (user owner, the group only in the user list: minted, and the account group path never requested); M18e
   (user owner, the group only in the account list: `{refused:"groups"}`). Mutant XM24 restores the account path -> M18d.
2. Revoke (ruling B): drop `unpinned`. `legacy` = scope `user` and `old_id` in `OLD_PINS`; a legacy target keeps
   `soleur-name` and needs no listed replacement. Every other revoke needs `new-token` to pass, then `old-name`: both
   names match `^(cf_api_token_[a-z0-9_]+)-soleur-(\d{8})$` after `norm`, the same key part, target date strictly
   smaller. The `pin`, `same-id`, `name` and retire guards are unchanged. Update GUARDS, RETURN, `REFUSALS`.
   Rows: R8u becomes "user scope, unpinned id, no listed replacement -> `new-token`, nothing deleted"; new R14a (the
   `65c14d6c` shape: deleted on `/user/tokens`), R14b another key's name, R14c same date, R14d later date, R14e a
   target name outside the form, R14f two listed `new_id` matches, R14g account scope with another key's name. R7's
   target gets the same key and an earlier date. Mutants: XR4 retargeted (the replacement check skipped for user scope
   -> R8u); XR10 key comparison dropped -> R14b; XR11 `<` becomes `<=` -> R14c; XR12 `old-name` skipped for account
   scope -> R14g.
3. Re-pin `p5-browser.sha256` and the four runbook quotes; `git grep` for the two old shas must then hit only archived
   plans and specs other than `S`.

### Phase 2 - `cloudflare-readonly.sh`

1. `cf_get` gains `400) get_400 ;;` after `404)`. `get_400` runs one
   `$(/usr/bin/env -i /usr/bin/jq -r ... < <(printf '%s' "$BODY") 2>&1)` that prints one fixed word; on rc 0 and the
   1011 word it calls `unverified account-owned-unsupported 11`, else `unverified upstream-error 14`. Reuse the names
   `kind` and `jrc` so the closed name census is unchanged.
2. Header: exit 11 line, the C records entry ("the token is account-owned and the endpoint refuses that; re-mint
   user-owned only after the token verifies at the account endpoint"), the 1011 source (measured 2026-11-28; collision
   on other endpoints unverified). The existing "exit 11 and 14 reason -> `other: <leading reason token>`" rule already
   covers Records.
3. Suite: status cells for each GET subcommand (400 + 1011 -> exit 11) and the escape inputs (1011 at index 1; code
   1012; code `"1011"`; `errors` an object; non-JSON; empty body; 200 with the 1011 body -> unchanged `api-error`;
   403 with the 1011 body -> unchanged `token-lacks-scope`; GraphQL 400 with code 1011 -> unchanged `api-error`), each
   with the leak scan and one-request assertion. jq census 9 -> 10. Mutants: the arm removed; `[0]` widened to `any`;
   `== 1011` widened to a number test; the exit code changed to 14; `BODY` echoed. Move the floors by the rows added.
4. The PAGERULES row of the bootstrap suite's wrapper stub is untouched; `run_readonly`'s line regex already admits the
   new reason.

### Phase 3 - `bootstrap.sh` staged read (ruling A)

1. `staged_read <key> <new_id>` before the plan ops of each key whose mode is not `delete`:
   - PAGERULES: `bearer_get` on `<KEY>_NEXT`, `/zones/<NEW_ZONE>/pagerules?status=active`.
   - AUDIT: the same, `/accounts/<NEW_ACCT>/logs/audit?since=&before=&limit=1&direction=desc`, window from one `jq -n`
     call (`now`), never in a plan op.
   - ANALYTICS: the existing zone-tag query. Split the request out of `graphql_gate` so both callers share it and the
     HTTP status is kept; `graphql_gate`'s marker and verdict stay byte-identical.
   - any other key: refuse (no read defined), as `consumer_read` does.
2. Verdict: pass = HTTP 200, JSON `success:true` and `result` an array (GraphQL: `zone_tag=match errors=0`). No verdict
   = 429, 5xx, transport, an unreadable value (message: run the stage again). Refuse = everything else; 1011 names the
   user-owned re-mint. Print `SOLEUR_P5_STAGED_READ key= new_id= http=<3 digits|none> code=<int|none>`; never the body.
   Refusals use `swap_refuse`, so nothing is written.
3. Suite: the curl stub answers the two new URLs by token kind and flags (`staged-1011`, `staged-403`, `staged-429`,
   `staged-503`, `staged-200-false`, `staged-redirect`, `staged-html`). Rows: pass on all three keys then swap; each
   refusal and no-verdict class with zero mutating calls; the second key refused while the first passes (nothing
   written); `delete` mode sends no staged read; the plan digest is stable across two plan runs; the apply re-reads
   (a flag raised between plan and apply refuses with no write); GraphQL 429 is no verdict, GraphQL 200 with errors
   refuses. URL pin: the PAGERULES and AUDIT path text in the bootstrap must appear in the real wrapper's `cf_get`
   lines. `verify` and `inventory` send no staged read.
4. CONTRACT comment: one bullet. `SOLEUR-STAGE` lines unchanged (the suite pins their text).

### Phase 4 - runbook

- Section 1 step 4: which login each sitting needs, for a rotation (the login that owns the key's current token).
- Section 4: the trigger beside the reconcile rule. A key to be minted user-owned also needs `p5-read.js` groups with
  `scope:"user"` to list each group exactly once, with the right scope and the account list's id prefix, else stop.
  Rule 2 stops naming the old-account-owner login for later rotations.
- Section 5: "Account-owned limits" adds the 1011 trigger, the vendor matrix link, and `refuse_ids` per ruling C; mints
  run one per call with the batch-cancel rules of ruling G; "Before the sitting" says bootstrap applies need the normal
  permission mode (`operator-stage-approval.sh` refuses bypass, dontAsk and auto), so the session must start in it;
  the `_NEXT` verify line takes the verify path of the token's owner; browser-returns rows for `old-name`, the widened
  `new-token`, and the dropped `unpinned`; `groups` names the list that was read.
- Section 6: the PAGERULES mint hold becomes `owner:"user"` with `refuse_ids`; the AUDIT and ANALYTICS mint holds stay
  account-owned; revoke holds say "signed in as the login that owns the old token"; marker rows for
  `SOLEUR_P5_STAGED_READ`; `swap` text mentions the read.
- Section 7 step 2 and section 11: the owning login; section 11 carries ruling F (inputs, records win, `pin` values
  change in that same edit, `refuse_ids` re-derived) and the owner-change stop.
- Section 12: the holder-copies-first rule before the START record; step 5 names 1011 beside the GraphQL refusal; the
  failed-staged-token bullet (ruling A2).
- The sha quotes (Phase 1 step 3).

### Phase 5 - suite guard on the holds, records, sweep

1. Browser suite: replace P-holds and XH1 per ruling E; exact floors move; header and `test-affected-paths.sh` follow.
2. `S/decision-challenges.md` rows; `infra-security.md` sentence.
3. Run: the two remint suites (full and `--mutants`), `cloudflare-readonly.test.sh`, `components.test.ts`,
   `terraform-target-parity.test.ts`, shellcheck on edited scripts, the affected-paths gate.
4. At ship, before merge: a comment on #13085 carrying the section 2 and manifest item. PR body: `Closes #13137`,
   `Ref #12931`, and #13085 only as a plain reference.

## Guard Contract

### Guard 1 - the staged read

**Property.** No `<KEY>_NEXT` value whose own consumer endpoint did not answer success in this run is copied over `<KEY>`.

**Assembly.** The single chokepoint is `plan_swap`'s per-key loop, which every `swap` plan and apply runs and which is
the only writer of `SWAP_KEYS`; `apply_swap` writes only from that array. `section 12`'s `_PREV`-over-`KEY` copy is
outside it by design (it restores the old token).

**Mutation matrix.**

| # | Mutation | Must go RED |
|---|---|---|
| 1 | `staged_read`'s refusal returns 0 | the 1011 row |
| 2 | the call is moved after the plan ops (reorder) | the plan-op-absent assertion on a refused key |
| 3 | only the first key is read (second member bad) | the second-key row |
| 4 | a 200 with `success:false` accepted | the `staged-200-false` row |
| 5 | 429 treated as a refusal, or as a pass | the no-verdict text row |
| 6 | the call dropped entirely (dispatch) | the pass row, which requires three `SOLEUR_P5_STAGED_READ` lines |
| 7 | reading `<KEY>` instead of `<KEY>_NEXT` | the 1011 row (the old token passes the stub) |

**Harness rows.** The stub answering 200 for every kind must red the 1011 row. Must-PASS that differs from the
canonical: an account-owned (`ACCT`) AUDIT token, and an interrupted swap in `mode=swap`.

**Anchor.** The URL text is compared with the wrapper's own `cf_get` lines, a file this guard does not own.

### Guard 2 - the revoke target

**Property.** A non-retire delete removes only an old pinned token, or the same key's older token while its replacement is listed.

**Assembly.** The single `page.request.delete` in `p5-revoke.js`, after `listInPage`; both scopes share the branch.

**Mutation matrix.**

| # | Mutation | Must go RED |
|---|---|---|
| 1 | replacement check skipped for user scope | R8u |
| 2 | key comparison dropped | R14b |
| 3 | `<` becomes `<=` | R14c |
| 4 | `old-name` skipped for account scope | R14g |
| 5 | the legacy branch widened to every user revoke | R8u |

**Harness rows.** XL1 and XL2 already prove the shape and serialization checks can red. Must-PASS: R14a (a name the
canonical REV does not use) and R7.

**Anchor.** The listed replacement comes from the vendor's live list; the arguments come from `REVOKE_READY` and `P5-MINTED`.

### Guard 3 - the mint holds

**Property.** Every section 6 mint hold, as written, is an argument object `p5-mint.js` accepts and posts to the owner endpoint its key needs.

**Assembly.** The `- Hold:` lines of the runbook, extracted as a set; exactly three carry a `p5-mint.js` object. The
expected owner per key is a literal in the suite (PAGERULES user, AUDIT and ANALYTICS account).

**Mutation matrix.**

| # | Mutation | Must go RED |
|---|---|---|
| 1 | PAGERULES `owner:"account"` (and `refuse_ids` dropped, so the body accepts it) | the endpoint assertion |
| 2 | `refuse_ids` removed from PAGERULES | `args:refuse_ids` |
| 3 | a fourth mint hold added, or one deleted | the exact count of three (dispatch) |
| 4 | `refuse_ids` set back to the three revoked pins | the assertion that the list equals `["bb4a334a","34acd675","9e4ce00e"]` |

**Harness rows.** An extraction that yields nothing fails the count. Must-PASS: the AUDIT object, whose
`account_groups` is non-empty.

**Anchor.** `p5-mint.js` is sha-pinned in `p5-browser.sha256`, which the runbook quotes.

### Guard 4 - the 1011 class

**Property.** A GET answered 400 with numeric `errors[0].code` 1011 is reported as `account-owned-unsupported`, and no other answer is.

**Assembly.** `cf_get`'s status `case`, the only GET site (census: one).

**Mutation matrix.**

| # | Mutation | Must go RED |
|---|---|---|
| 1 | the 400 arm removed (dispatch) | the 400+1011 cells |
| 2 | `errors[0]` widened to any element | the index-1 cell |
| 3 | `== 1011` widened to any number | the 1012 cell |
| 4 | exit 11 becomes 14 | the exit cell |
| 5 | the arm moved to run for 403 too | the 403-with-1011 cell |

**Harness rows.** The existing `mutate_suite` controls; must-PASS: all other 400 cells stay `upstream-error`.

**Anchor.** None needed: it compares live input, not a stored value.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Runbook ... sections 4, 5, 6, 12: add \"a consumer endpoint that refuses account-owned tokens (code 1011)\" as a user-owned trigger. The PAGERULES hold becomes `owner:\"user\"` with `refuse_ids`; its `_NEXT` verify uses the user endpoint." | Phase 4; Guard 3 | mapped |
| 2 | "run `holder-copies` for the other keys before the `_PREV`-over-`KEY` copy" | Phase 4, section 12 | mapped |
| 3 | "bootstrap applies need the normal permission mode" | Phase 4, section 5 | mapped (placed in "Before the sitting" so it is read first; section 6 points to it) |
| 4 | "run each mint in its own call after reading the previous key's staging result" | Phase 4, section 5 | mapped |
| 5 | "Pre-swap read: test the consumer endpoint with the staged `_NEXT` token before the swap." | Phase 3; Guard 1 | mapped (ruling A) |
| 6 | "`owner:\"user\"` resolves groups from `/user/tokens/permission_groups`. ... Re-pin the sha256 everywhere it is quoted." | Phase 1 | mapped |
| 7 | "the next rotation cannot revoke the user-owned `65c14d6c`" | Phase 1 step 2; section 11; Guard 2 | mapped |
| 8 | "Keep `refuse_ids` as the old-owner pins, never the manifest pins" | Phase 4; ruling C | mapped (the live old-owner pins) |
| 9 | "HTTP 400 with `errors[0].code` 1011 becomes `account-owned-unsupported`, exit 11, with header text and tests" | Phase 2; Guard 4 | mapped |
| 10 | "Runbook section 2 facts and `# P5-MANIFEST`: update at the next rotation" | Phase 4 section 11; Phase 5 step 4 | mapped (timed to the rotation by its own text; carried by #13085) |
| 11 | "Decision-challenges row for the 2026-11-28 ruling." | Phase 5 step 2 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Phases 1 to 4 | rows 1 to 9 above | asked |
| P-holds replacement | - | inferred - justification: ask 1 edits hold lines that row pins to an archived plan |
| `infra-security.md` sentence | - | inferred - justification: the completed re-mint made it tell agents to dismiss a real 403 (ruling G) |
| failed-staged-token bullet | - | inferred - justification: ask 5 creates a refusal that needs a next step (ruling A2) |

### Split Assessment

- Subsystems touched: 3 - the remint tooling and its runbook, the plugin wrapper, the test registry
- Planned files: 13 | Estimated changed lines: 750
- Recommendation: single PR. One pin chain; splitting the bodies from the runbook would leave a quoted sha wrong.

## Operator Holds

None. This PR makes no production write. The runbook's own holds run later, at #13085, each on its typed go.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. At the next rotation the operator's Cloudflare
  diagnostics could lose a read token, or a revoke could refuse and wait for a reviewed fix.
- **If this leaks, the user's data is exposed via:** a token value printed by the new staged read. It reuses
  `bearer_get` (value on stdin only) and prints only a status and an integer code; the suite's leak scan covers it.
- **Brand-survival threshold:** none
- **Threshold decision (challengeable):** operator-only read tokens with no user data path; the writes stay behind
  typed gos and the staged approval gate.
- `threshold: none, reason: operator-run runbook tooling and a read-only wrapper; no user-facing path or user data.`

## Observability

```yaml
liveness_signal:
  what: SOLEUR_P5_STAGED_READ per staged key in every swap plan; the wrapper's first stdout line
  cadence: per rotation sitting and per wrapper run
  alert_target: the agent transcript and the #12931 record
  configured_in: bootstrap.sh plan_swap; cloudflare-readonly.sh cf_get
error_reporting:
  destination: stdout markers and exit codes of operator-run scripts (no server process)
  fail_loud: yes, every refusal prints a marker and exits non-zero
failure_modes:
  - mode: consumer endpoint refuses the staged token
    detection: SOLEUR_P5_STAGED_READ code=1011, stage refused
    alert_route: agent transcript, runbook section 12
  - mode: endpoint unreachable
    detection: SOLEUR_P5_STAGED_READ http=429 or 5xx or none
    alert_route: agent transcript, re-run
  - mode: live read meets 1011
    detection: cloudflare-readonly "unverified - account-owned-unsupported", exit 11
    alert_route: agent transcript, Records line
logs:
  where: agent transcript and bootstrap-runs.jsonl beside the script
  retention: session and the local ledger
discoverability_test:
  command: grep -o -m1 "unverified account-owned-unsupported 11" plugins/soleur/scripts/cloudflare-readonly.sh
  expected_output: "unverified account-owned-unsupported 11"
```

## Acceptance Criteria

- AC1 `bash tests/scripts/test-cf-old-login-token-remint-browser.sh` and `--mutants` exit 0 at their new exact floors.
- AC2 `bash tests/scripts/test-cf-old-login-token-remint-bootstrap.sh` and `--mutants` exit 0; every Guard 1 row has a
  scored mutant.
- AC3 `bash plugins/soleur/test/cloudflare-readonly.test.sh` exits 0 with the raised floors.
- AC4 `sha256sum -c p5-browser.sha256` passes in `S`. `git grep -l` for `63f678b5ff58246c` and `950193b2afd3af7a`
  lists only this branch's own plan and spec files, if any, and archived files outside `S`.
- AC5 The runbook's PAGERULES mint hold parses as JSON once its placeholders are filled, has `owner` `user` and the
  ruling C list (Guard 3 proves it); no `- Hold:` line names the old-account-owner login.
- AC6 `bootstrap.sh`'s `# P5-MANIFEST` lines and the runbook section 2 table are unchanged against `origin/main`.
- AC7 `git diff origin/main --stat` shows no file outside `## Files to Edit`, this plan, its spec directory, and the
  compound learning.
- AC8 The PR body carries `Closes #13137` and `Ref #12931`, and no closing keyword beside 12931 or 13085. The #13085
  comment exists before the merge.
- AC9 No Cloudflare, Doppler or bootstrap apply ran in the session.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO agent rulings A to G (decision-challenges.md). No UI surface, no legal or product impact.

## Infrastructure, encryption, ADR

No new infrastructure, store or connection. No architectural decision: ADR-264 (staged operator scripts) and ADR-289
stand, and no C4 element or edge changes; `cloudflare-readonly.sh` gains one verdict for an endpoint it already calls.

## Test Scenarios

The row lists in Phases 1 to 3 and the Guard Contract matrices.

## Sharp Edges

- `cf_get` mutation anchors need `2??) : ;;` directly followed by `401)`; put the 400 arm after `404)`.
- `set -e` in the bootstrap: capture `bearer_get` with `|| rc=$?`; never end a pipe in an early-exit reader.
- Re-pin after the last edit to a body, comments included.
- `norm` lowercases names; the `old-name` regex runs on the normalised form on both sides.
