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

## Enhancement Summary

Deepened 2026-11-28 (security-sentinel, test-design-reviewer, three CTO ruling batches; all halt gates pass).
New: retire's old-token guard (R), an active replacement (S), the stamp check before the AUDIT URL, marker field
shapes, leak sentinels in the staged stub, and a narrowed Guard 1 property (T).

Spec lacks valid lane: defaulted to cross-domain (TR2 fail-closed).

## Overview

Cloudflare's Page Rules endpoint refuses account-owned tokens (HTTP 400, code 1011). The Phase 5 runbook, the committed
browser bodies, the bootstrap and the read-only wrapper did not model that answer, so a live key was swapped to a token
its consumer could not use. This PR teaches them to, before the next rotation (#13085). It makes no production write.
Rulings: `knowledge-base/project/specs/feat-one-shot-13137-cf-token-1011/decision-challenges.md` (rows A to T); this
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

**Cut List.** Negative control on the pre-swap read (A). A `--staged` wrapper flag (F9). A per-rotation pin edit in
`p5-revoke.js` and its dead legacy branch (H). A delete-and-re-mint recipe for a refused staged token (L to O). A
`supersedes=` scope record and a group id-prefix comparison (K, L). Section 2 and manifest edits now (F).

## Files to Edit

1. `S/p5-mint.js`, `S/p5-revoke.js`, `S/p5-browser.sha256`
2. `S/bootstrap.sh`
3. `S/decision-challenges.md` (the 2026-11-28 ruling row, and one row each for the amended D7, F9' and P-holds)
4. `knowledge-base/engineering/operations/runbooks/cloudflare-old-login-token-remint.md`
5. `plugins/soleur/scripts/cloudflare-readonly.sh`, `plugins/soleur/test/cloudflare-readonly.test.sh`
6. `tests/scripts/test-cf-old-login-token-remint-browser.sh`, `tests/scripts/test-cf-old-login-token-remint-bootstrap.sh`
7. `scripts/lib/test-affected-paths.sh` (the browser suite no longer reads the archived plan) and
   `scripts/test-affected-kb-consumers.baseline.txt` (remove that suite's `knowledge-base/project/plans` row: the
   oracle requires equality both ways)
8. `plugins/soleur/agents/engineering/infra/infra-security.md` (one sentence, ruling G)
9. `.claude/hooks/grep-q-pipe-guard.test.sh` (review: the bootstrap suite's `jq` shim needs a pass-through row)
10. `knowledge-base/engineering/operations/runbooks/inngest-server.md` (review: the `account-owned-unsupported` route)

## Files to Create

None.

## Open Code-Review Overlap

None (queried 2026-11-28 for each path above).

## Implementation Phases

The review rulings (the `Review:` rows of `decision-challenges.md`) supersede this section where they differ.

Write the failing rows first in each phase (`cq-write-failing-tests-before`). Mutants live in the Guard Contract
matrices; the phases list rows only.

### Phase 1 - `p5-mint.js` and `p5-revoke.js`

1. Mint: the group read path is `/api/v4/user/tokens/permission_groups` for `owner:"user"`, the account path
   otherwise. Update the header (ARGS `account_id`, FLOW, ENDPOINTS). Row M18d (user owner, the group only in the user
   list: minted, and the account group path never requested); mutant XM24 restores the account path -> M18d.
2. Revoke (H): drop `unpinned`, `soleur-name` and any legacy branch. Order: `pin`, `same-id`, then after the list
   `matches`, `name`, `new-token` (both scopes; keep `return safe({ refused: 'new-token' });` verbatim, XR6's anchor),
   `old-name`: both names match `^(cf_api_token_[a-z0-9_]+)-soleur-(\d{8})$` after `norm`, same key part, target date
   strictly smaller. `new-token` also requires the one listed replacement's `status` to be `active` (`listInPage` carries
   `status` for the new hits; ruling S). Retire (R): `old_id` becomes required; `old-pin` refuses before any request
   when `pin === old_id`; `OLD_PINS` and `isOld` go. Update ARGS, MODES, GUARDS, RETURN, `REFUSALS`.
   Fixtures: extend `withLive` (account-only today) to the user list with `status: 'active'` and apply it to R1, R1b,
   R8v, R10, R11, L3, N1's revoke arm and C1 (N1 and C1 are outside `SCORED`, so nothing else catches them). Rename
   `OLD_P` to `cf_api_token_pagerules_read-soleur-20261101`, still on page 2 (XR7). Never put `NEW_FULL` in `makeWorld`
   (R13a, R13e). Every R13 argument object gains `old_id`.
   Rows: R4c `cf_api_token_dns_read-soleur-20261101` (another key, an earlier date) -> `old-name`; R8u a same-key
   earlier name, no listed replacement -> `new-token`, zero deletes asserted instead of `nothingSent`, its id in
   `SENTINELS`; R14a a user-scope ANALYTICS pair deleted; R14b a later date; R14c `soleur-pagerules-read` and
   `...-soleur-20261101x`; R14d account scope with another key's name; R14e a listed but disabled replacement ->
   `new-token`; R13d, R13f and XR9 move to the new retire rule (a pin equal to `old_id`, a missing `old_id`, a pin
   outside the three old ones). R4c and R14a to R14d list the replacement, or they stop at `new-token`. XR4 and XR5 are
   replaced. `SCORED` and its literal count grow with every scored row.
   A same-date target is already refused by `name`, so it has no row of its own.
3. Re-pin `p5-browser.sha256` and the four runbook quotes (the section 12 quote keeps its wording: XC1's anchor).

### Phase 2 - `cloudflare-readonly.sh`

1. `cf_get` gains `400) get_400 ;;` after `404)`. `get_400` runs one
   `$(/usr/bin/env -i /usr/bin/jq -r ... < <(printf '%s' "$BODY") 2>&1)` that prints one fixed word; on rc 0 and the
   1011 word it calls `unverified account-owned-unsupported 11`, else `unverified upstream-error 14`. It requires an
   `errors` array and a numeric `errors[0].code == 1011`. Reuse `kind` and `jrc`. Its jq program must not start with
   `"if .success` or `"$JQ_DEFS` (anchors of W1.x).
2. Header: the exit 11 line; the C records entry (re-mint user-owned only after the token verifies at the account
   endpoint); the source (measured 2026-11-28, collision on other endpoints unverified, a 1011 on a user-owned token
   reopens ruling D). The existing "exit 11 and 14 reason" rule already covers Records.
3. Suite cells per GET subcommand: 400 with code 1011 -> exit 11; unchanged `upstream-error` for 1011 at index 1, code
   1012, code `"1011"`, a non-JSON body; 403 with the 1011 body stays `token-lacks-scope`; each keeps the leak scan and
   one-request assertion. Censuses: jq/date uses 9 -> 10 (jq five), `< <(` feeds 8 -> 9, the "x 15 outcomes" text, the
   floor made exact (`ALLSUBS*15` plus GET subcommands times the new cells; `>=` leaves slack).

### Phase 3 - `bootstrap.sh` staged read (A, J)

1. `staged_read <key> <new_id>`, defined below `graphql_gate` and called in `plan_swap`'s loop just before the plan
   ops, only when `mode` is not `delete`:
   - PAGERULES: `bearer_get` on `<KEY>_NEXT`, `/zones/<NEW_ZONE>/pagerules?status=active`.
   - AUDIT: the same on `/accounts/<NEW_ACCT>/logs/audit?since=&before=&limit=1&direction=desc`; the window comes from
     one `env -i` `jq -n` call and never enters a plan op. Both stamps must match the wrapper's `STAMP_RE` shape before
     the URL is built (`bearer_config` passes the URL through `awk -v` and does not escape a quote); a mismatch is
     `verdict=none` with no request.
   - ANALYTICS: the existing zone-tag query. Split the request out of `graphql_gate` so the HTTP status is kept;
     `graphql_gate`'s marker and verdict stay byte-identical, and its `"$verdict" == "match 0"` line stays the first
     such line in the file (mutant S7M).
   - any other key: `refuse`.
2. Marker `SOLEUR_P5_STAGED_READ key= new_id= verdict=pass|refuse|none http= code= [errors=]`, never a body: `http`
   matches `^[0-9]{3}$` else `000`, `code` is a number of one to five digits else `none`, `errors` (GraphQL: null or an
   array, anything else is `refuse`) is at most five digits; jq's stderr is dropped. Pass = 200,
   `success:true`, `result` an array (GraphQL `zone_tag=match errors=0`). `none` = 429, 5xx, transport, unreadable.
   Everything else is `refuse`. Only `pass` continues; the other two call `swap_refuse` with their own text (1011 is
   named), so nothing is written and the whole stage waits.
3. Suite stub: both new URLs answer 200 for any recognised kind whatever the key (G2M11, G2M12, G2M14 and NDM stage
   OLD, EXPIRED or foreign-key tokens and must still reach `SOLEUR_BOOTSTRAP_PLAN `); only flags `staged-1011`,
   `staged-403`, `staged-429`, `staged-200-false` (body `result: []`, so only `success` refuses) refuse, and only for non-OLD kinds. Rows: three passes then swap;
   1011 with only PAGERULES staged; 403; 429 is `none`; `success:false`; GraphQL 429 (new flag `graphql-429`) is `none` and 200 with errors
   `refuse`; the second key refused while the first passes (existing flag
   `graphql-errors`: manifest order is AUDIT, ANALYTICS, PAGERULES); `delete` mode sends no staged read (zero
   `SOLEUR_P5_STAGED_READ key=` lines for that key and no `/logs/audit` call: the seed stages all three keys); equal digests from two
   plan runs; a flag raised between plan and apply refuses the apply. Every refusal row asserts zero mutating calls.
   Every staged stub body carries the P-leak sentinels (actor, IP, `SYNTH-` message, a 32-hex id); one row runs with a
   `jq` whose stamps are malformed and expects `none` and no request.
   URL pin: the fragments `/pagerules?status=active`, `/logs/audit?since=`, `&before=`, `&limit=` and
   `&direction=desc` occur in both files.
4. CONTRACT comment: one bullet. `SOLEUR-STAGE` lines unchanged (the suite pins their text).

### Phase 4 - runbook

State the owning-login rule once (section 1 step 4: each sitting signs in as the login that owns the key's current
token) and point to it.

- Section 1: one sentence before the table sends a rotation to section 11 first (Q); step 2 says a bootstrap apply
  needs the normal permission mode (`operator-stage-approval.sh` denies bypass, dontAsk and auto), so a swap-only
  session sees it too; section 5 "Before the sitting" and section 6 point to it.
- Section 4: rule 1 runs with the mint's owner scope. Rule 2 runs only for an `owner=user` old token; otherwise the
  newest `P5-SCOPE` is the source. Before a user mint of a user-owned key, `p5-read.js` policies for the pin must return
  `success:true` in that login; `matches:0` is the wrong login (K). The 1011 trigger sits beside the reconcile rule.
- Section 5: "Owner and name" (no longer always account-owned); "Account-owned limits": the 1011 trigger, the vendor
  matrix link, `refuse_ids` (C), and an owner change on AUDIT or ANALYTICS stops to a CTO ruling, the GraphQL-refusal
  and missing-group sentences included (O); one mint per call with the batch rules of G; the `_NEXT` verify line uses
  the token owner's endpoint (user for PAGERULES); browser-returns rows for `new-token` (names a list without
  `status` as a stop to a CTO ruling), `old-name`, `groups`, and the
  removed `unpinned` and `soleur-name`.
- Section 6: the PAGERULES mint hold says user-owned, `owner:"user"`, `refuse_ids`; revoke holds say "signed in as the
  login that owns the old token"; the shared placeholder text adds `account_id` when `scope` is `account`, before the
  go and quoted in it (Q); the batched-go sentence points to the section 5 rules; `SOLEUR_P5_STAGED_READ` marker row.
- Section 7 step 2: the guards `p5-revoke.js` now has. Section 11: a rotation starts with its merged pin PR (manifest,
  section 2, section 6, the bootstrap suite's literal pins); the inputs and the `P5-REVOKED`-wins rule (F); `refuse_ids`
  re-derived from section 2 rows still live on the old-owner login, at least one (C); the current tokens' owners; an
  owner change refuses `new-token` and stops (B).
- Section 12: all retire objects (step 4, `name-exists`, unheld mint) gain `old_id`, copied from the key's
  `# P5-MANIFEST` line in `<B>` and quoted in the go, with R's residual in one sentence (a wrong `old_id` in the go
  defeats it; the exact name is the second check); the holder-copies step before the `_PREV`-over-`KEY` copy exactly as ruling P conditions it; step 5 names
  1011 beside the GraphQL refusal with the O stop; the refused-staged-token stop (L to O): re-run the plan once, then
  leave `_NEXT`, post the marker, CTO ruling, with the two facts for that ruling.

### Phase 5 - suite guard on the holds, records, sweep

1. Browser suite: replace P-holds and XH1 per E and I (Guard 3). The hold objects carry 32-hex ids, so pass them to the
   harness by file and print counts and field names only (the P-leak scan reds a hex run over 8). Exact floors move.
2. `S/decision-challenges.md`: the 2026-11-28 ruling row (issuecomment-7245364602) and one amendment row each for D7,
   F9' and P-holds. The `infra-security.md` sentence (G).
3. Run: both remint suites (full and `--mutants`), `cloudflare-readonly.test.sh`, `components.test.ts`,
   `terraform-target-parity.test.ts`, `scripts/test-affected-kb-consumers.test.sh`, shellcheck on edited scripts, the
   affected-paths gate.
4. At ship, before merge: a comment on #13085 carrying the section 2 and manifest item. PR body: `Closes #13137`,
   `Ref #12931`, and #13085 only as a plain reference.

## Guard Contract

### Guard 1 - the staged read

**Property.** No swap proceeds for a key unless the staged value this stage read passed its consumer read in this run.
Residual (ruling T): Doppler is read separately for the probe and the copy; the plan digest binds `new_id`,
REVOKE_READY's `new_id` must equal the `P5-MINTED` id, and verify repeats the read on the live value.

**Assembly.** The single chokepoint is `plan_swap`'s per-key loop, which every `swap` plan and apply runs and which is
the only writer of `SWAP_KEYS`; `apply_swap` writes only from that array. Section 12's `_PREV`-over-`KEY` copy is
outside it by design (it restores the old token).

**Mutation matrix.**

| # | Mutation | Must go RED |
|---|---|---|
| 1 | `staged_read`'s refusal returns 0 | the 1011 row (a plan is printed) |
| 2 | the call moved into `swap_one`, after the `<KEY>` copy (reorder) | the 1011 row at its refuse step, why `SOLEUR_BOOTSTRAP_PLAN ` |
| 3 | only the first staged key is read (second member bad) | the second-key row |
| 4 | a 200 with `success:false` accepted | the `staged-200-false` row |
| 5 | 429 treated as a pass; 408 or the JSON-object test dropped (review ruling A) | the 429, 408 and HTML 403 rows |
| 6 | the call dropped entirely (dispatch) | the pass row, which requires three `SOLEUR_P5_STAGED_READ` lines |
| 7 | reading `<KEY>` instead of `<KEY>_NEXT` | the 1011 row (only PAGERULES staged; the stub's flags spare OLD kinds) |
| 8 | the `mode` condition removed (a `delete` resume is read) | the `delete` row |
| 9 | the stamp check dropped | the malformed-stamp row |
| 10 | the response body echoed, or the vendor message appended to the marker | P-leak |

**Harness rows.** A stub that ignores the `staged-*` flags must red the 1011 row. Must-PASS that differs from the
canonical: an account-owned (`ACCT`) AUDIT token, and an interrupted swap in `mode=swap`.

**Anchor.** The URL fragments are compared with the wrapper's own `cf_get` lines, a file this guard does not own.

### Guard 2 - the revoke target

**Property.** A non-retire delete removes only the same key's strictly older token while its active replacement is
listed; a retire never removes the key's old token, as named by the hold's `old_id`, which must be listed as that key's
live, no-later token (review ruling R). Residual: the body cannot read Doppler, so an `old_id` typed without this
sitting's REVOKE_READY line can delete the same key's older token while Doppler still uses it.

**Assembly.** The single `page.request.delete` in `p5-revoke.js`, after `listInPage`; both scopes and both modes share it.

**Mutation matrix.**

| # | Mutation | Must go RED |
|---|---|---|
| 1 | the replacement check limited to account scope | R8u |
| 2 | the key comparison dropped | R4c |
| 3 | `<` becomes `!==` | R14b |
| 4 | `old-name` skipped for account scope | R14d |
| 5 | a name outside the form accepted | R14c |
| 6 | the replacement check deleted (XR6) | R7b |
| 7 | the replacement's `status` not checked | R14e |
| 8 | retire's `pin === old_id` refusal dropped (XR9) | R13d |
| 9 | each condition of retire's live-old-token check dropped (XR34 to XR44) | R13g to R13m |

**Harness rows.** XL1 and XL2 already prove the shape and serialization checks can red. Must-PASS: R14a (a user-scope
ANALYTICS pair) and R7.

**Anchor.** The listed replacement comes from the vendor's live list; the arguments come from `REVOKE_READY` and `P5-MINTED`.

### Guard 3 - the mint holds

**Property.** Every section 6 mint hold, as written, is an argument object `p5-mint.js` accepts and posts to the owner endpoint its key needs.

**Assembly.** The runbook's `- Hold:` lines as a set (each starts `- Hold: Operator-authorizes:`); exactly three carry a
`p5-mint.js` object. The expected owner per key is a literal in the suite. `refuse_ids` is non-empty, disjoint from the
`# P5-MANIFEST` pins, and each id is in the section 2 table.

Count, owner and endpoint, acceptance, and the `refuse_ids` invariant are four separate rows, each with its own failure
text, so one cannot mask another; they run in `userLogin()` (the default world's `86aa993e` would answer
`old-owner-login`).

**Mutation matrix.**

| # | Mutation | Must go RED |
|---|---|---|
| 1 | PAGERULES `owner:"account"`, `refuse_ids` dropped | the endpoint assertion |
| 2 | `refuse_ids` removed from PAGERULES | the acceptance row (`args:refuse_ids`) |
| 3 | `refuse_ids` set to the three revoked pins | the disjointness assertion |
| 4 | a mint hold deleted, or a fourth added (dispatch) | the exact count of three |

**Harness rows.** An extraction that yields nothing fails the count. Must-PASS: the AUDIT object, whose
`account_groups` is non-empty.

**Anchor.** `p5-mint.js` is sha-pinned in `p5-browser.sha256`, which the runbook quotes; the pins come from the
bootstrap and the table from section 2.

### Guard 4 - the 1011 class

**Property.** A GET answered 400 with a numeric `errors[0].code` of 1011 is reported as `account-owned-unsupported`, and no other answer is.

**Assembly.** `cf_get`'s status `case`, the only GET site (census: one).

**Mutation matrix.**

| # | Mutation | Must go RED |
|---|---|---|
| 1 | the 400 arm removed (dispatch) | the 400-with-1011 cells |
| 2 | `errors[0]` widened to any element | the index-1 cell |
| 3 | `== 1011` widened to any number | the 1012 cell |
| 4 | exit 11 becomes 14 | the exit cell |
| 5 | 403 routed to `get_400` too | the 403-with-1011 cell |
| 6 | `get_400`'s jq without `env -i` | the call-form census |
| 7 | `BODY` echoed in `get_400` | the leak scan |

**Harness rows.** The existing `mutate_suite` controls; must-PASS: the other 400 cells stay `upstream-error`.

**Anchor.** None needed: it classifies live input and compares no stored value.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Runbook `cloudflare-old-login-token-remint.md` sections 4, 5, 6, 12: add \"a consumer endpoint that refuses account-owned tokens (code 1011)\" as a user-owned trigger. The PAGERULES hold becomes `owner:\"user\"` with `refuse_ids`; its `_NEXT` verify uses the user endpoint." | Phase 4; Guard 3 | mapped (ruling O: PAGERULES' committed hold is user-owned; on another key 1011 triggers a CTO ruling, not an automatic re-mint) |
| 2 | "run `holder-copies` for the other keys before the `_PREV`-over-`KEY` copy" | Phase 4, section 12 | mapped (ruling P) |
| 3 | "bootstrap applies need the normal permission mode" | Phase 4, section 5 | mapped (section 1 step 2; sections 5 and 6 point to it) |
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
| refused-staged-token stop | - | inferred - justification: ask 5 creates a refusal that needs a next step (rulings L to O) |
| user-mint login check, rotation-start sentence, `account_id` placeholder | - | inferred - justification: review found the next rotation could not complete a user-owned revoke without them (rulings K, Q) |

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
    detection: SOLEUR_P5_STAGED_READ verdict=refuse code=1011, stage refused
    alert_route: agent transcript, runbook section 12
  - mode: endpoint unreachable
    detection: SOLEUR_P5_STAGED_READ verdict=none
    alert_route: agent transcript, re-run
  - mode: live read meets 1011
    detection: cloudflare-readonly "unverified - account-owned-unsupported", exit 11
    alert_route: agent transcript, Records line
logs:
  where: agent transcript and bootstrap-runs.jsonl beside the script
  retention: session and the local ledger
discoverability_test:
  command: grep -o -m1 "account-owned-unsupported" plugins/soleur/scripts/cloudflare-readonly.sh
  expected_output: "account-owned-unsupported"
```

## Acceptance Criteria

- AC1 `bash tests/scripts/test-cf-old-login-token-remint-browser.sh` and `--mutants` exit 0 at their new exact floors.
- AC2 `bash tests/scripts/test-cf-old-login-token-remint-bootstrap.sh` and `--mutants` exit 0; every Guard 1 row has a
  scored mutant.
- AC3 `bash plugins/soleur/test/cloudflare-readonly.test.sh` and `bash scripts/test-affected-kb-consumers.test.sh` exit 0.
- AC4 `sha256sum -c p5-browser.sha256` passes in `S`. `git grep -l` for `63f678b5ff58246c` and `950193b2afd3af7a`
  lists only this branch's own plan and spec files, if any, and archived files outside `S`.
- AC5 The runbook's PAGERULES mint hold parses as JSON once its placeholders are filled, has `owner` `user` and the
  ruling C ids (Guard 3 checks it); no `- Hold:` line names the old-account-owner login.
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
**Assessment:** CTO agent rulings A to T (decision-challenges.md). No UI surface, no legal or product impact.

## Infrastructure, encryption, ADR

No new infrastructure, store or connection. No architectural decision: ADR-264 (staged operator scripts) and ADR-289
stand, and no C4 element or edge changes; `cloudflare-readonly.sh` gains one verdict for an endpoint it already calls.

## Plan Review

Code-simplicity, correctness (Kieran) and flow reviews ran on 2026-11-28; their findings are applied through rulings H
to Q and the row corrections above. Not run: the DHH seat, the advisor consult (the CTO seat ruled the forks twice), and
community or functional discovery (internal tooling with no registry equivalent).

## Sharp Edges

- `cf_get` mutation anchors need `2??) : ;;` directly followed by `401)`.
- Capture `bearer_get` with `|| rc=$?`; never end a pipe in an early-exit reader under `pipefail`.
- Re-pin after the last edit to a body, comments included; then sweep `git grep` for both old shas.
- A plan whose `## User-Brand Impact` section is empty or omits the threshold fails deepen-plan Phase 4.6.
