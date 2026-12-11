---
title: "chore(encryption-posture): convert ledger row 6 (leg-2 sdk_url poll) to verified TLS and correct the C4 inngest -> api edge (#12742 items 5 and 6)"
type: chore
date: 2026-12-03
slug: chore-convert-ledger-row6-leg2-tls-c4
branch: feat-one-shot-12742-ledger-row6-c4
issue: 12742
closes: none
priority: p1-high
domain: engineering
brand_survival_threshold: aggregate pattern
requires_cpo_signoff: false
lane: cross-domain
---

## Enhancement Summary

**Deepened on:** 2026-12-03
**Gates run:** 4.6 User-Brand Impact (pass, `aggregate pattern`), 4.7 Observability (pass; `jq` probe prints `off`
today, `on` after Phase 2), 4.8 PAT (no match), 4.9 UI (no UI surface), 4.10 Encryption Posture (pass, no exception),
4.11 Guard Contract (`lint-guard-contract.py` green, assembly names the two chokepoints), 4.12 Scope Check (one live
section, no unmapped or unjustified rows), 4.13 Task Design (no new autonomous task).
**Agents used:** soleur:engineering:cto, soleur:legal:clo, soleur:engineering:research:learnings-researcher,
soleur:engineering:review:dhh-rails-reviewer, soleur:engineering:review:kieran-rails-reviewer,
soleur:engineering:review:code-simplicity-reviewer, soleur:engineering:review:test-design-reviewer.

### Key Improvements

1. Guard 1 requires a literal, parseable `https:` URL on a public host (`sdkUrlIsPublic` alone fails open on
   interpolated or unparseable values and accepts `http://app.soleur.ai`), ties the row label to the declared
   `sdk_url`, and selects the row through a shared `selectSdkPollRow()` that throws on 0 or 2+ matches, so the
   exactly-one harness row can actually red (test-design review).
2. Every AC and the discoverability probe select ledger rows by label prefix, never by index (open PRs #13376 and #8626
   also edit the ledger).
3. Row 7's second stale sentence (`does_not_defend`: "Hop 1 of the step-call leg is unmeasured.") is now in scope and
   checked by AC 4.
4. Merge gate moved out of the ACs into Phase 5; AC 10 now also covers `apply-web-platform-infra.yml` dispatches.

### New Considerations Discovered

- The CLO requires a closure addendum and a pre-merge CLO read; the CTO had said no CLO gate. The plan follows the CLO
  on this legal-risk item (`decision-challenges.md`).
- Hop 1 covers v1.45.1 amd64 only, while main already pins v1.53.0 for the next replace: #13203 needs a hop-1 re-take
  before that replace serves.
- Cited PRs and issues verified live on 2026-12-03 (`gh pr view` / `gh issue view`): #12737, #12884, #13153, #13369,
  #13393 merged; #13376, #13479, #8626 open; #12742, #13203, #12743, #10538 open; #9139, #10479 closed. Commits
  233c690996 (#12737) and bb03ea88ad (#13369) are ancestors of this branch.

## Overview

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).


Record, in the encryption-posture ledger and the C4 model, that the dedicated Inngest host's sdk_url poll (leg 2 of
the app<->scheduler channel) no longer travels as plain HTTP on the private network. The evidence is already on
#12742: hop 1 measured on 2026-12-01, the public-sdk_url replace served on 2026-12-02, the stale private app rows
archived on 2026-12-03 at 14:03Z, and the private plaintext poll measured as stopped on 2026-12-03. This plan covers
#12742 items 5 (ledger row 6) and 6 (C4) only. Item 7 (published wording) is the CLO's later step and is out of scope.
The PR body says `Ref #12742`, never `Closes`.

Hard deadline: ledger row 6's exception expires 2026-12-10. From 2026-12-11T00:00Z the required `encryption-posture`
check fails every PR, and no renewal is possible. This PR must merge before 2026-12-10.

Hard constraint for every phase: no `inngest-host-replace`, no `inngest-host`, and no `cutover-inngest.yml` dispatch.
Every production read below is read-only (Better Stack query, probe row).

## Research Reconciliation — Spec vs. Codebase

| Brief claim | Reality (verified 2026-12-03) | Plan response |
|---|---|---|
| "Point ledger row 6's tracking_issue at #12742" | Row 6 (`connections[6]`, 0-based) already has `exception.tracking_issue: "#12742"` (set by PR #12737, 233c690996). The schema allows `tracking_issue` only inside `exception`, and a converted row (`cert_verification: on`) carries no exception block (row-7 precedent, PR #12737). | Ruled by CTO (item 1): delete the exception block and carry #12742 in `enforced_at` and in the dated `tls` history ("exception closed under #12742"). The ask is met in prose, not in a field the schema forbids. |
| "Hop 1 (item 3) status must be checked before the row claims TLS end to end" | Hop 1 is recorded as measured: #12742 comment 7317031018 (2026-12-01), accepted by the CLO agent's R4 (comment 7317174349), scoped to Inngest v1.45.1 linux amd64, tarball sha256 `52c07d83…a4e5`. The live host is `hetzner-178644626`, `cli_version=1.45.1-9059f14a7`, cpx22 (amd64), no trust-store override (comment 7342490880). #13153 (v1.53.0 pin) merged at 16:29Z and #13393 at 20:35Z on 2026-12-02, both after the 10:27Z replace, so no R4 void condition fired. | Convert now. State the build scope in `tls` and `does_not_defend`. The work phase comments on #13203 to add a hop-1 re-take for v1.53.0 as a pre-dispatch gate (CTO item 2, CLO item 3). |
| "the C4 model `inngest -> api` edge" | `model.c4` line ~909 prose still says "The dedicated host's --sdk-url (http://10.0.1.10:3000/api/inngest) is the registration poll only". A second stale mention sits in the `github -> sentry` edge (~line 1071: "sdk_url 10.0.1.10:3000 is the registration poll — ADR-243"). The `technology` string already reads "HTTPS via Cloudflare (app.soleur.ai/api/inngest)". | Prose-only edits to both edges; no new edge; no ADR (ADR-100 already carries the 2026-12-02 addendum). Regenerate `model.likec4.json`. |
| Row 7 (Cloudflare edge -> web hosts origin) | Says twice that hop 1 of the step-call leg is "unmeasured against the deployed server build (#9139, #12742)". | CTO item 3: fold a minimal correction into this PR so the ledger does not contradict itself. `cert_verification` and `disclosed_as` of row 7 stay untouched (`seo-config-rules.test.ts` couples on them). |
| "every 60 s" | Under `inngest start` (Poll=false), `pollSDKs` re-pings a stored app row only while it carries an error, plus one boot PUT per `--sdk-url` (1 on v1.45.1, 2 on v1.53.0). | The converted `tls` text says this; "every 60 s" appears only for errored rows (CTO 2026-12-02 correction). |

## Research Insights

**Premise Validation.** #12742 is OPEN (`gh issue view 12742`). Every cited measurement was read from the issue's
comments: 7317031018 and 7317174349 (hop 1 and its CLO read), 7342490880 (replace served), 7343424983 (F7, poll
cadence), 7344383702 (CTO ruling and text correction), 7380826902 (archive), 7383483658 (poll stopped). The ledger
row, the C4 edges and the schema were read on this branch (based on main at 50ee694656). The brief's file paths all
exist. One premise was stale: the `tracking_issue` already reads #12742 (see Reconciliation). Collision pre-check:
the only open PR naming #12742 is this branch's own draft #13479. Open PRs #13376 and #8626 also touch
`encryption-posture-ledger.json` and `model.c4`/`model.likec4.json` but not row 6 or either edge: a merge-time
re-render of `model.likec4.json` may be needed if one merges first.

**Property List.**
- P1: the ledger states the live posture of leg 2 (verified TLS, both hops) with dated, scoped evidence.
- P2: the encryption-posture required check stays green after 2026-12-10 without any acceptance.
- P3: the C4 model no longer names the private URL as the live poll target.
- P4: the A7 legal record says how and when the acceptance ends (CLO item 1).
- P5: a later rollback of `sdk_url` to a private URL cannot leave row 6 claiming verification unnoticed (CTO item 6).
- P6: the #13203 v1.53.0 replace cannot silently make row 6 false (CTO item 2, CLO item 3).

**Cut List.** The brief proposed no new mechanism. Cut: keeping an exception block on a converted row (P1 is served
by prose; a leftover block would claim an accepted risk that no longer exists, CTO item 1). Cut: a new C4 edge for
the poll (the existing edge already carries the HTTPS-via-Cloudflare technology, CTO item 5). Cut: an ADR (ADR-100's
2026-12-02 addendum already records the archive op).

**Relevant files.**
- `scripts/encryption-posture-ledger.json` — `connections[6]` (leg 2) and `connections[7]` (Cloudflare edge).
- `scripts/encryption-posture-ledger.schema.json` — `definitions.connection`, `definitions.exception`.
- `scripts/lint-encryption-posture.py` — `check_connection`, `check_exception_block` (MB-4, MB-9). Baseline today:
  `20 stores, 15 connections, 0 unledgered, 0 failing checks -> PASS` plus one `::warning::` that row 6 expires in 7 days.
- `apps/web-platform/test/seo-config-rules.test.ts` — "rollback coupling" describe block: `COUPLED_DOCS`,
  `LEDGER_DISCLOSED_AS`, `sdkUrlIsPublic()`, `rollbackCouplingViolations()`; reads `inngest-host.tf` `sdk_url`.
- `knowledge-base/engineering/architecture/diagrams/model.c4` — `inngest -> api` edge and `github -> sentry` edge.
- `scripts/regenerate-c4-model.sh` (wraps `plugins/soleur/scripts/render-c4-model.sh`); gate
  `plugins/soleur/test/c4-model-freshness.test.sh` (pinned likec4 1.60.0); `plugins/soleur/test/c4-count-parity.test.sh`
  (baseline 13/13 pass); `apps/web-platform/test/c4-code-syntax.test.ts`, `c4-render.test.ts`.
- `knowledge-base/legal/audits/2026-11-17-a7-leg2-owner-renewal-inngest-sdk-url-poll.md` — target of the CLO addendum;
  frontmatter precedent for `addenda:` in `2026-11-13-a7-leg2-owner-extension-inngest-sdk-url-poll.md`.
- `scripts/lint-legal-registers.sh` — `DETERMINATION_PATTERN` (Art. 33 / 4(12) / 33(5) shapes) scans `audits/**`;
  baseline rc 0. The addendum must not add determination-shaped text.
- `knowledge-base/engineering/operations/runbooks/inngest-server.md` §"The stored app `url` rows" — the pass predicate
  (`sdk_app_url` exactly `https://app.soleur.ai/api/inngest!ok`, `redis_key_patterns` well under 400 B).

**Institutional learnings applied.**
- `2026-10-12-a-ledger-renewal-restated-the-plans-unmeasured-claims-as-facts.md` — the lint checks shape and dates,
  not truth: label every sentence the row adds as measured, policy or inherited, and date each measurement.
- `2026-10-18-a-record-pr-said-measured-where-the-evidence-was-printed.md` — say "measured" only where a run printed it.
- `2026-06-29-c4-source-edit-requires-regenerate-model-json-orphan-suite.md` and `2026-09-13-c4-verification-path.md` —
  regenerate `model.likec4.json` in the same commit; run `c4-model-freshness.test.sh` from the repo root.
- `2026-09-23-arming-an-advisory-gate-turns-its-soft-defaults-into-bypasses.md` — the 14-day expiry warning is why
  the lint warns today; conversion removes it.
- Sharp edge "status flip must sweep `knowledge-base/legal/`": swept. Hits (Article 30 register TOMs rows, Privacy
  Policy "Encryption in transit", DPD 8.1(c), `2026-11-counsel-review-10479.md` Q-2/Q-3) all belong to item 7 (CLO)
  and stay unedited here.

**Conventions.** `Ref #12742` in the PR body (`wg-use-closes-n-in-pr-body-not-title-to`); rulings recorded in
`knowledge-base/project/specs/feat-one-shot-12742-ledger-row6-c4/decision-challenges.md`; cite code by function or
constant name, not line number (`cq-cite-content-anchor-not-line-number`).

**External research.** None: strong local context; no new library or API.

## Problem Statement

Ledger row 6 still reads `tls: "none (plain HTTP on the Hetzner private network, every 60 s)"`,
`cert_verification: "off"`, with an A7 accepted-risk exception expiring 2026-12-10. That was true until 2026-12-03
14:03Z. It is no longer true, the "every 60 s" clause was never right for a healthy row, and the exception cannot be
renewed. The C4 model also still names `http://10.0.1.10:3000/api/inngest` as the live poll target in two edges.

## Proposed Solution

1. Write the guard test first (RED on today's tree), then convert row 6 and correct row 7's hop-1 sentences.
2. Correct the two C4 edge texts and regenerate `model.likec4.json`.
3. Add the CLO's closure addendum to the 2026-11-17 A7 record.
4. Before merge: two read-only re-reads, one comment on #13203, and a CLO read of the diff.

## Files to Edit

- `scripts/encryption-posture-ledger.json` — row 6 converted; row 7 hop-1 sentences corrected.
- `knowledge-base/engineering/architecture/diagrams/model.c4` — `inngest -> api` edge prose; `github -> sentry` edge prose.
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json` — regenerated, never hand-edited.
- `apps/web-platform/test/seo-config-rules.test.ts` — one new guard (Guard 1) and the `ROLLBACK COUPLING` header comment.
- `knowledge-base/legal/audits/2026-11-17-a7-leg2-owner-renewal-inngest-sdk-url-poll.md` — closure addendum.

Pipeline-written files (also in the diff): this plan,
`knowledge-base/project/specs/feat-one-shot-12742-ledger-row6-c4/{tasks.md,session-state.md,decision-challenges.md}`.

## Files to Create

None.

## Implementation Phases

### Phase 0 — Setup

- `cd apps/web-platform && npm ci` if `node_modules/.bin/vitest` is absent (it is absent in this worktree today).
- Baselines: `python3 scripts/lint-encryption-posture.py --repo-sweep` (PASS + 1 warning naming row 6),
  `bash plugins/soleur/test/c4-count-parity.test.sh` (13/13).

### Phase 1 — Guard 1 first (RED)

In `apps/web-platform/test/seo-config-rules.test.ts`, inside the existing "rollback coupling" describe block, add:

- a named constant `SDK_POLL_ROW_PREFIX = "dedicated inngest host -> web-platform app sdk_url poll"` (the same string the
  ACs' `jq` selectors use; a comment notes the known cost: rewording the label prefix reds the guard, by design);
- `selectSdkPollRow(connections)`, which returns the single row whose `connection` starts with the prefix and throws on
  0 or 2+ matches. Both the real-tree case and the fixture cases call it;
- a pure `sdkPollRowViolations({ rowCert, rowLabel, sdkUrl })`, kept separate from `rollbackCouplingViolations()` so the
  existing exact counts (36 for flexible, 21 for full) do not move. When `rowCert === "on"` it returns a violation if
  the `sdk_url` is interpolated (contains `${`), does not parse as a URL, is not `https:`, or fails `sdkUrlIsPublic`
  (`sdkUrlIsPublic` fails open on interpolated and unparseable values and accepts `http://app.soleur.ai/...`, so it
  cannot be the whole predicate here). Independently of `rowCert`, it returns a violation when `rowLabel` does not
  contain the declared `sdk_url` (this ties the label to the `.tf` target and catches `10.0.1.10:3000`, `10.0.1.11` or
  any other drift).

Also extend the `ROLLBACK COUPLING` header comment in the same file: a rollback PR must now also set the sdk_url poll
row off, which needs an exception block, and the A7 record says no acceptance can ever be granted again on this leg.

Real-tree test: `selectSdkPollRow` over the real ledger, `sdk_url` from `inngest-host.tf` (already asserted unique by
the existing test), and `sdkPollRowViolations(...)` must be empty. Add `test.each` rows from the Guard Contract matrix.

RED run: the real-tree case must fail today with the label violation (the label names `10.0.1.10:3000/api/inngest`
while `sdk_url` is `https://app.soleur.ai/api/inngest`). A failure for any other reason (selector count, JSON shape)
is not the RED this step needs. Only the label clause can red on today's tree (row 6 is `off`); the `on` clauses are
proven by matrix rows 1, 1b, 1c and 1d. *(Review 2026-12-03: row 1 never reached the private-host clause; see
[Review amendments](#review-amendments-2026-12-03).)*

### Phase 2 — Convert row 6

Edit `connections[6]` in `scripts/encryption-posture-ledger.json`. Rules (CTO item 4): every sentence is dated and
labelled by its kind (measured / policy / inherited); "measured" only where a run printed the value.

- `connection`: keep the prefix `dedicated inngest host -> web-platform app sdk_url poll`; replace
  `10.0.1.10:3000/api/inngest` with `https://app.soleur.ai/api/inngest`; keep "leg 2 of the app<->scheduler channel".
- `enforced_at`: `apps/web-platform/infra/inngest-host.tf` (`sdk_url` = `https://app.soleur.ai/api/inngest`, live since
  the 2026-12-02 `inngest-host-replace`, exception closed under #12742); `apps/web-platform/app/api/inngest/route.ts`
  (the polled serve endpoint); `apps/web-platform/infra/inngest-archive-stale-apps.sh` (the gated archive of the private
  rows); `scripts/inngest-host-state.sh` (the `probe_schema=10` `sdk_sync` / `sdk_app_url` read). Every path must exist.
- `in_transit.tls` must carry, in this order:
  1. `https://app.soleur.ai/api/inngest`: public-CA TLS from the dedicated host to the Cloudflare edge (hop 1), then
     Cloudflare strict TLS to the web hosts' Origin CA certificate (hop 2, see the "Cloudflare edge -> web hosts
     origin" row).
  2. Cadence (policy, from source read): under `inngest start` the server sends one PUT per `--sdk-url` at boot and
     re-pings a stored app row on the 60 s tick only while that row carries an error; a healthy row is not re-pinged.
     Do not state a boot-PUT count (1 on v1.45.1, 2 on v1.53.0). *(Superseded by CLO B1, 2de6f761df: the row states
     both counts, scoped to their builds.)*
  3. Hop 1 (measured 2026-12-01, #12742 comments 7317031018 and 7317174349): both the poll and the step client refused
     untrusted, other-CA and wrong-name certificates; verified for Inngest v1.45.1 linux amd64 only.
  4. Live since the 2026-12-02 `inngest-host-replace` (host `hetzner-178644626`, `cli_version=1.45.1-9059f14a7`,
     comment 7342490880).
  5. Honest window: the errored private row `http://10.0.1.10:3000/api/inngest` kept a signed plaintext PUT alive
     from the 2026-12-02 replace until the 2026-12-03T14:03Z archive (`cutover-inngest.yml op=archive-stale-apps`,
     run 47121247807, functions_total 77 before and after; comment 7380826902).
  6. Measured stop (comment 7383483658): the 14:18:05Z dedicated probe row read `sdk_sync=ok`, `registry_fns=77`, and
     `sdk_app_url` exactly `https://app.soleur.ai/api/inngest!ok` (841 B row, `redis_key_patterns` 128 B); the first
     web-1 container start after the archive (14:51:14Z) logged 0 `Rejected origin` rows naming `10.0.1.10:3000` in
     10 minutes, against a positive control of 1 row for the 13:47:29Z start.
  7. History (inherited): the A7 accepted-risk exception (2026-11-02, new acceptance 2026-11-13, renewal 2026-11-17 to
     2026-12-10; records under `knowledge-base/legal/audits/`) closed under #12742 on this conversion.
- `in_transit.cert_verification`: `"on"`.
- `in_transit.does_not_defend` must name: Cloudflare terminates TLS at the edge and sees the poll in plaintext (a
  disclosed processor); Inngest->app requests carry only an HMAC; hop 1 is verified for v1.45.1 linux amd64 only, and a
  CLI version change (#13203, v1.53.0), a non-amd64 server type, or a trust-store override such as `SSL_CERT_FILE`
  re-opens it; port 80 open on the web hosts and no Authenticated Origin Pulls (#12743); a rollback of the adopted
  rule from strict to full or flexible downgrades hop 2; a private-URL app row re-created by a later `--sdk-url`
  change, a registration from a private URL, or a hand-run `createApp` brings back a plaintext PUT every 60 s while
  that row errors, and app rows live in the dedicated Supabase Postgres so no host replace clears them (the op only
  archives, no restore; ADR-100 addendum 2026-12-02); a non-Jikigai peer joining 10.0.1.0/24; a compromised endpoint
  on either side; the published documents over-disclose this leg as not TLS-encrypted until #12742 item 7 (CLO).
- `in_transit.disclosed_as`: `"not-publicly-claimed"` (unchanged; CLO item 2).
- Delete `in_transit.exception`.

Then correct row 7 (the row whose label starts `Cloudflare edge -> web hosts origin`): replace both stale sentences,
in `tls` ("...unmeasured against the deployed server build (#9139, #12742)") and in `does_not_defend` ("Hop 1 of the
step-call leg is unmeasured."), with
"Hop 1 of the step-call leg (dedicated inngest host->CF edge) was measured 2026-12-01 for Inngest v1.45.1 linux amd64
only (#12742 comments 7317031018, 7317174349); later builds are unmeasured until re-taken (#13203)". Touch nothing
else in row 7.

Run Guard 1: GREEN. Run the lint: PASS with no `::warning::` naming the sdk_url poll row.

### Phase 3 — Legal record (CLO item 1)

Append to `knowledge-base/legal/audits/2026-11-17-a7-leg2-owner-renewal-inngest-sdk-url-poll.md`:
- frontmatter `addenda:` list with one entry naming the 2026-12-03 closure addendum and this PR;
- a section `## Addendum — 2026-12-03 (closure on conversion, PR #13479)` with: (a) conditioned wording, "the
  acceptance ends on the merge of PR #13479, which converts ledger row 6" (never "ended"; by cure, not by lapse);
  (b) the evidence pointers with date and scope (7317031018 v1.45.1 amd64; 7317174349; 7342490880; 7380826902
  2026-12-03T14:03Z; 7383483658 with its values); (c) the interval the acceptance covered: the errored private row
  polled in plaintext from the 2026-12-02 replace until the 2026-12-03T14:03Z archive; (d) "no further renewal" still
  stands: a fallback to plaintext cannot be re-accepted under A7; (e) what it does not do: no published wording change
  (item 7), does not close #12742, does not discharge Q-3, signs nothing.
- No determination-shaped text (none of `DETERMINATION_PATTERN`'s shapes), no TBD/TODO tokens. Leave the 2026-11-02
  and 2026-11-13 records as filed.

### Phase 4 — C4 model

- `inngest -> api` edge: replace "The dedicated host's --sdk-url (http://10.0.1.10:3000/api/inngest) is the
  registration poll only, not the step path" with "The dedicated host's --sdk-url (https://app.soleur.ai/api/inngest,
  #12742) is the registration poll only, not the step path". Runtime cadence and archive history stay in the ledger
  and ADR-100. Keep the `technology` string. The comment lines above the edge carry no URL and stay.
- `github -> sentry` edge: replace "sdk_url 10.0.1.10:3000 is the registration poll" with "the sdk_url poll
  (https://app.soleur.ai/api/inngest) is registration only".
- `bash scripts/regenerate-c4-model.sh` (or let the lefthook `c4-model-regenerate` hook do it on commit) and commit
  `model.likec4.json` in the same commit.

### Phase 5 — Pre-merge gates (all read-only or comment-only; no dispatch)

1. Re-read the newest dedicated probe row, within 24 h of merge:
   `doppler run -p soleur -c prd_terraform -- scripts/inngest-host-state.sh` — must show `cli_version=1.45.1-*`,
   `sdk_sync=ok`, and a single `sdk_app_url` entry `https://app.soleur.ai/api/inngest!ok` with `redis_key_patterns`
   well under 400 B.
2. Re-read Better Stack: 0 `[resolve-origin] Rejected origin` rows naming `10.0.1.10:3000` since 2026-12-03T14:51:14Z
   (same query as comment 7383483658, run with `BETTERSTACK_QUERY_*` only), with a live-read control (any web-host row
   in the same window).
3. Post one comment on #13203 adding a pre-dispatch item: re-take the hop-1 certificate-failure test on the v1.53.0
   linux amd64 tarball for both the poll and the step client (method of #12742 comment 7317031018), get a CLO read,
   and after the replace repeat the `sdk_app_url` and `Rejected origin` reads; a ledger edit after the replace moves
   row 6's build scope to v1.53.0. Comment only; nothing authorizes a dispatch.
4. Spawn `soleur:legal:clo` for the narrow read (row 6 `in_transit` cell, the addendum, the C4 edge labels, summary
   nouns against the evidence comments). Merge only on DISCHARGED. Never routed to the operator.

If read 1 or 2 fails, stop: nothing merges, and the failure is posted to #12742. Merge gate: the PR merges before
2026-12-10 and only after reads 1 and 2 pass (posted on #12742), the #13203 comment is posted, and the CLO verdict is
DISCHARGED.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly; the failure is in the compliance record. A
  converted row that overclaims would be the basis for item 7's published wording, so a later Privacy Policy sentence
  could tell users the scheduler traffic is TLS-protected when it is not. A broken ledger JSON would red the required
  `encryption-posture` check on every PR.
- **If this leaks, the user's data is exposed via:** no new exposure. The poll carries an HMAC-signed request with no user content.
  Its response was not measured; under an in-band sync the pinned SDK returns the function configuration and
  key-derived values (`event_key_hash`, a 12-character prefix of the hashed signing key), not the keys (ADR-294; CLO
  re-read 2026-12-03). The residual vector is Cloudflare's edge plaintext view, an
  existing disclosed processor.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** not `single-user incident`, because no user data crosses this leg and the
  change adds no new path; not `none`, because a false posture claim compounds across the legal documents built on it.
- **Added at review (2026-12-03):**
  - The diff also edits the 'Cloudflare edge -> web hosts origin' row's hop-1 sentences. That row's step-call leg does
    carry user content (inbound email, billing and GitHub events) under the published "Encryption in transit" claim.
    This PR does not change that leg's posture, but its hop 1 is measured for v1.45.1 linux amd64 only, so a v1.53.0
    host makes both rows' hop-1 claims unmeasured. Mitigation: the #13203 pre-dispatch item re-takes hop 1 for both
    the poll client and the step client, and the hop-1 scope test reds when the `inngest.tf` pin moves again without
    the row naming it.
  - The v1.53.0 build can go live without a replace: a `deploy-inngest-image.yml` in-place deploy runs the bootstrap
    with the pinned version. The #13203 item covers that path too (comment posted at review).
  - A strict-flip rollback now has to set this row off, and no A7 acceptance is available; the rollback runbook
    (`origin-tls-strict-flip.md` item 6) says so and makes a CLO ruling a precondition.

## Observability

```yaml
liveness_signal:
  what: "the required encryption-posture CI job (lint-encryption-posture.py --repo-sweep) on every PR and push"
  cadence: "per PR / per push to main"
  alert_target: "red required check on the PR; ci-required aggregate fails"
  configured_in: ".github/workflows/ci.yml job encryption-posture"
error_reporting:
  destination: "GitHub Actions check annotations (FAIL lines and ::warning:: lines from the lint)"
  fail_loud: "FAIL: <row> ... lines and a non-zero exit from scripts/lint-encryption-posture.py"
failure_modes:
  - mode: "row 6 left with cert_verification off and an expired exception after 2026-12-10"
    detection: "lint MB-9 expiry check fails the required check"
    alert_route: "red required check on every PR"
  - mode: "sdk_url rolled back to a private URL while row 6 still claims on"
    detection: "Guard 1 in apps/web-platform/test/seo-config-rules.test.ts"
    alert_route: "red test-webplat CI job"
  - mode: "a private-URL app row re-created on the live host"
    detection: "SOLEUR_INNGEST_SERVER_PROBE sdk_sync=error and a second sdk_app_url entry (scripts/inngest-host-state.sh)"
    alert_route: "read, not paged (deferred sdk_sync=error page, #12742 comment 7005655634)"
logs:
  where: "GitHub Actions job logs; Better Stack source 2457081 for the probe rows"
  retention: "GitHub Actions default; Better Stack plan retention"
discoverability_test:
  command: "jq -r '.connections[] | select(.connection | startswith(\"dedicated inngest host -> web-platform app sdk_url poll\")) | .in_transit.cert_verification' scripts/encryption-posture-ledger.json"
  expected_output: "on"
```

## Encryption Posture

The single source for the row's text is Phase 2 (all four `enforced_at` paths, the seven `tls` parts, the full
`does_not_defend` list). Summary of the resulting posture:

```yaml
in_transit:
  - connection: "dedicated inngest host -> web-platform app sdk_url poll (https://app.soleur.ai/api/inngest; leg 2)"
    enforced_at: "see Phase 2 (four paths)"
    tls: "hop 1 public-CA TLS to the Cloudflare edge (verified 2026-12-01, v1.45.1 linux amd64 only); hop 2 Cloudflare strict TLS to the Origin CA certificate"
    cert_verification: on
    does_not_defend: "see Phase 2 (full list); headline: Cloudflare sees the poll in plaintext at the edge, and a re-created private-URL app row revives a plaintext PUT every 60 s while it errors"
    disclosed_as: not-publicly-claimed
```

No exception block: `cert_verification` is on.

## Architecture Decision (ADR/C4)

### ADR

None. No new decision: the public `sdk_url` is ADR-100 Decision 1 as amended (remedy (c), #10538), and the archive op
is ADR-100's 2026-12-02 addendum. Ruled by the CTO agent (item 5).

### C4 views

Prose-only edits to two existing relationships in `model.c4` (`inngest -> api`, `github -> sentry`); no element, view
or `include` changes. Checked against all three sources: actors and systems touched are `inngest`, `api` and
`cloudflare` (all modeled; `cloudflare` is in the context and container views in `views.c4`); no new external system
(Cloudflare already carries the step path); no access relationship changes; `spec.c4` kinds unaffected. The edge
prose carries no cardinality, and `c4-count-parity.test.sh` must stay green.

### Sequencing

None needed: the state is live today.

## Guard Contract

### Guard 1 — leg-2 row claims verification only while sdk_url is public

**Property.** The ledger row for the dedicated host's sdk_url poll never reads `cert_verification: on` while
`inngest-host.tf` declares an `sdk_url` that is not a parseable, literal, public `https:` URL, and its label always names
the declared `sdk_url` (so it can never name the private `10.0.1.10:3000` target while the declaration is public).

**Assembly.** Chokepoints: `selectSdkPollRow()` over `connections[]` in `scripts/encryption-posture-ledger.json` (the
single row whose `connection` starts with `SDK_POLL_ROW_PREFIX`; 0 or 2+ matches throw), and the single
`sdk_url = "..."` assignment in `apps/web-platform/infra/inngest-host.tf` (already asserted unique by the existing
real-tree test), judged by `sdkPollRowViolations()`.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | `sdk_url` `http://10.0.1.10:3000/api/inngest` with the row `on` | Guard 1's own `test.each` row expects the cert violation (the pre-existing strict-mode `sdkUrlIsPublic` assertion also reds on the real tree; that red is not counted as Guard 1's) |
| 1b | `sdk_url` `http://app.soleur.ai/api/inngest` (public host, plaintext scheme) with the row `on` | one violation; no existing assertion catches this |
| 1c | `sdk_url` `https://${local.app_host}/api/inngest` (interpolated) with the row `on` | one violation (`sdkUrlIsPublic` fails open here) |
| 1d | `sdk_url` `not a url` with the row `on` | one violation |
| 2 | row label names `10.0.1.10:3000/api/inngest` (or any target other than the declared `sdk_url`) | one label violation |
| 3 | fixture `connections` with two rows carrying the prefix, the second `on` with a private label | `selectSdkPollRow` throws |
| 4 | fixture `connections` with zero rows carrying the prefix (guard dispatch) | `selectSdkPollRow` throws, never a vacuous pass |
| 5 | `sdkPollRowViolations` body replaced by `return []` | rows 1, 1b, 1c, 1d and 2 red |

**Harness rows.**
- Suite mutation that must red: delete the count check inside `selectSdkPollRow` (return the first match); fixture
  rows 3 and 4 then fail their `toThrow` expectation.
- Must-PASS non-canonical input: row `on`, `sdkUrl` `https://APP.soleur.ai./api/inngest` (uppercase, trailing dot)
  and a label containing that exact string returns no violation; row `off` with a private `sdkUrl` and a label naming
  it returns no violation (a plaintext row is the lint's business, not this guard's).

**Anchor.** Both inputs are repo files edited in the same diff, so this guard proves consistency, not truth. Truth is
anchored outside the commit by the live probe row (`sdk_app_url`) and the Better Stack read in Phase 5, and by the CLO
read.

### Review amendments (2026-12-03)

The review panel found the guard narrower than its property: matrix row 1 was caught by the scheme check before the
private-host clause, `sdkUrlIsPublic` treats an unknown host as public (safe for the rollback test, unsafe here), the
label check was a substring test, nothing coupled a public `sdk_url` back to the row being `on`, and only
`inngest-host.tf` was read. It is renamed the **SDK POLL ROW guard** (the file already had a "Guard 1") and now checks:

- row `on` requires `sdk_url` to equal the measured `https://app.soleur.ai/api/inngest`, and that URL requires the row
  `on` with no exception (both directions);
- the label's `(…)` slot equals the declared `sdk_url`, and the label names no second target;
- the wiring: exactly one `sdk_url` token in `inngest-host.tf`, exactly one `"SDK_URL=${sdk_url}"` in
  `cloud-init-inngest.yml`, exactly one `--sdk-url @@SDK_URL@@` in `inngest-bootstrap.sh`, no `-u` on the launch path,
  and every bootstrap `SDK_URL=` assignment loopback;
- the hop-1 scope: the row's "verified for Inngest vX linux <arch> only" must match the `inngest.tf` pin and the arch
  derived from `inngest_server_type`, or `does_not_defend` must name the pinned version with a tracker (an unmeasured
  arch always reds).

Each check has must-FAIL rows asserting the violation message and must-PASS rows. Real-tree mutations in a sandbox (row
off with an exception, a hardcoded cloud-init `SDK_URL`, a second `--sdk-url`, a pin bump, a metadata-IP `sdk_url`)
all red; the unmutated tree is green. Runtime routes stay out of reach of any static guard (Doppler `INNGEST_SDK_URL`
or `INNGEST_SERVE_ORIGIN`, a second `serve()` handler, a hand-run `createApp`); the row's `does_not_defend` names them.

## Domain Review

**Domains relevant:** Engineering, Legal

### Engineering

**Status:** reviewed
**Assessment:** CTO agent rulings 2026-12-03 (items 1 to 6): exception removed with #12742 in prose; convert now with
the v1.45.1 amd64 scope and a #13203 pre-dispatch hop-1 item; fold row 7's hop-1 correction; approved `tls` /
`does_not_defend` content and label; prose-only C4 edits on two edges, no ADR; pre-merge probe and Better Stack
re-reads plus one guard test.

### Legal

**Status:** reviewed
**Assessment:** CLO agent rulings 2026-12-03 (items 1 to 4): closure addendum on the 2026-11-17 record only; keep
`disclosed_as: not-publicly-claimed`; build scope does not block, hop-1 re-take is a #13203 precondition; a narrow
CLO read is required before merge (DISCHARGED or BLOCKED, agent-filed). Item 7 follows the merge.

Reconciled conflict: the CTO said a CLO read is not a gate; the CLO ruled one is required because the PR writes a
legal record. The plan follows the CLO on this legal-risk item.

No Product/UX surface: no UI file is created or edited.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "convert ledger row 6 (the accepted-risk row for the plaintext private sdk_url poll, leg 2)" [brief] | Phase 2 | mapped |
| 2 | "update the C4 model `inngest -> api` edge (model.c4 and model.likec4.json)" [brief] | Phase 4 | mapped |
| 3 | "Point ledger row 6's tracking_issue at #12742." [brief] | Phase 2 (`enforced_at` and `tls` history cite #12742; the field itself is removed with the exception, CTO item 1) | mapped |
| 4 | "Carry the measurements recorded on #12742 on 2026-12-03" [brief] | Phase 2 `tls` items 5 and 6 | mapped |
| 5 | "apply the CTO's 2026-12-02 ledger text correction" [brief] | Phase 2 `tls` item 2 | mapped |
| 6 | "Do not touch the Privacy Policy / DPD wording (item 7, a CLO step) in this PR." [brief] | AC 8 | mapped |
| 7 | "Body uses `Ref #12742`, never `Closes`." [brief] | AC 9 | mapped |
| 8 | "no inngest-host-replace, inngest-host or cutover-inngest.yml dispatch from this work" [brief] | AC 10, Phase 5 | mapped |
| 9 | "no acceptance runs past 2026-12-10" [brief] | AC 11 | mapped |
| 10 | "Ledger row 6 converted in its own PR that carries the measurements above" [issue #12742 item 5] | Phases 2, 5 | mapped |
| 11 | "C4 diagram. The `inngest -> api` edge in the C4 model and `model.likec4.json`." [issue #12742 item 6] | Phase 4 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `scripts/encryption-posture-ledger.json` row 6 | asks 1, 3, 4, 5 | asked |
| `scripts/encryption-posture-ledger.json` row 7 hop-1 sentences | — | inferred — justification: CTO item 3; row 6 would otherwise contradict row 7 inside the same source-of-truth file |
| `model.c4` `inngest -> api` edge + `model.likec4.json` | ask 2 | asked |
| `model.c4` `github -> sentry` edge | — | inferred — justification: CTO item 5; the same stale private-URL claim, and the freshness gate regenerates one artifact for both |
| `apps/web-platform/test/seo-config-rules.test.ts` Guard 1 | — | inferred — justification: CTO item 6; no existing check catches a rollback that leaves row 6 claiming verification |
| `2026-11-17-a7-leg2-owner-renewal-...md` addendum | — | inferred — justification: CLO item 1; deleting the exception removes the only ledger copy of the A7 history |
| Phase 5 re-reads | ask 4 | asked (the measurements must still hold at merge, CTO item 6) |
| Phase 5 #13203 comment | — | inferred — justification: CTO item 2 and CLO item 3; without it the v1.53.0 replace silently falsifies row 6 |
| Phase 5 CLO read | — | inferred — justification: CLO item 4; the PR writes a legal record |

### Split Assessment

- Subsystems touched: 3 — `scripts`, `knowledge-base`, `apps/web-platform`
- Planned files: 5 (plus 4 pipeline-written) | Estimated changed lines: ~150 (excluding the regenerated JSON)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Open Code-Review Overlap

None (checked the 5 planned paths against open `code-review` issues on 2026-12-03).

## Acceptance Criteria

1. `jq -r '.connections[] | select(.connection | startswith("dedicated inngest host -> web-platform app sdk_url poll")) | .connection, .in_transit.cert_verification, (.in_transit | has("exception"))' scripts/encryption-posture-ledger.json`
   (exactly one row selected) prints a label starting `dedicated inngest host -> web-platform app sdk_url poll`, containing
   `https://app.soleur.ai/api/inngest` and not `10.0.1.10:3000`, then `on`, then `false`.
2. Selected by the same prefix, row 6 `tls` contains `47121247807`, `14:18:05Z`, `https://app.soleur.ai/api/inngest!ok`, `14:51:14Z`, `13:47:29Z`,
   `v1.45.1`, `7317031018` and `#12742` (ask 4: the measurements are carried), and `.tls | test("every 60 s") | not`
   is `true` (the cadence sentence names the 60 s tick only for errored rows). Row 6 `does_not_defend` contains
   `#13203`, `#12743`, `SSL_CERT_FILE` and `createApp`. `enforced_at` names `inngest-archive-stale-apps.sh` and
   `inngest-host-state.sh`, and `for f in apps/web-platform/infra/inngest-host.tf apps/web-platform/app/api/inngest/route.ts apps/web-platform/infra/inngest-archive-stale-apps.sh scripts/inngest-host-state.sh; do test -f "$f" || echo MISSING "$f"; done`
   prints nothing (the lint does not resolve connection `enforced_at` paths).
3. `python3 scripts/lint-encryption-posture.py --repo-sweep` exits 0 with `0 failing checks` and prints zero
   `::warning::` lines (baseline today: exactly one, row 6's expiry).
4. Row 7: `jq -r '.connections[] | select(.connection | startswith("Cloudflare edge -> web hosts origin")) | .in_transit | .tls + .does_not_defend' scripts/encryption-posture-ledger.json | grep -cE 'unmeasured against the deployed server build|step-call leg is unmeasured'`
   prints 0 (both the `tls` and the `does_not_defend` sentence are corrected; run it unchained, since `grep -c` exits 1 on 0); `cert_verification` and `disclosed_as` of row 7 unchanged against the merge-base.
5. `cd apps/web-platform && npx vitest run test/seo-config-rules.test.ts` passes, including Guard 1's real-tree case
   and its matrix rows.
6. `grep -c '10.0.1.10:3000' knowledge-base/engineering/architecture/diagrams/model.c4` prints 0;
   `bash plugins/soleur/test/c4-model-freshness.test.sh` (from the repo root), `bash plugins/soleur/test/c4-count-parity.test.sh`,
   and `npx vitest run test/c4-code-syntax.test.ts test/c4-render.test.ts` (in `apps/web-platform`) pass.
7. The 2026-11-17 A7 record has an `addenda:` frontmatter entry and a `## Addendum — 2026-12-03` section with parts
   (a) to (e); it contains "ends on the merge of PR", `grep -qw ended` on the addendum section finds nothing; `bash scripts/lint-legal-registers.sh` exits 0.
8. `git diff --name-only origin/main...HEAD` lists none of `docs/legal/**`, `knowledge-base/legal/article-30-register.md`,
   or any DPA template, and its file set is a subset of Files to Edit plus the pipeline-written files.
9. The PR body contains `Ref #12742` and no `Closes #12742` / `Fixes #12742` / `Resolves #12742`.
10. No `cutover-inngest.yml` run, and no `apply-web-platform-infra.yml` run with `inngest-host-replace` or
    `inngest-host` as its target, has a `created_at` after this branch's first commit and was dispatched from this
    work (`gh run list --workflow cutover-inngest.yml --json createdAt,event --limit 10` and
    `gh run list --workflow apply-web-platform-infra.yml --event workflow_dispatch --json createdAt --limit 10`).
11. `bash scripts/lint-encryption-posture.test.sh` passes.

## Test Scenarios

- Guard 1 matrix rows 1 to 5 and the harness rows above (Vitest, `seo-config-rules.test.ts`).
- Lint sweep on the converted ledger: PASS, no expiry warning.
- C4: freshness byte-identical after regeneration; count parity 13/13; syntax and render suites green.
- Legal-registers lint stays rc 0 after the addendum.

## Dependencies & Risks

- Risk: an open PR (#13376) touching `model.c4` merges first and `model.likec4.json` conflicts. Mitigation: re-run
  `bash scripts/regenerate-c4-model.sh` after the rebase; never hand-merge the JSON.
- Risk: the Phase 5 re-read shows a second `sdk_app_url` entry or a new `Rejected origin` row. Then the conversion is
  false: stop, post on #12742, and get a CTO ruling before 2026-12-10.
- #10538 is still OPEN. Per the CLO ruling of 2026-11-17 it closes only as "not planned, superseded by #12742" once the
  live poll moves. That close is not part of this PR: the PR body names neither `Closes #10538` nor `Closes #12742`.
- Risk: the #13203 replace, or a `deploy-inngest-image.yml` in-place deploy, lands v1.53.0 without the hop-1 re-take.
  Mitigation: the #13203 comments (Phase 5.3, and the review comment naming the in-place path) and row 6's
  `does_not_defend` scope sentence, which the hop-1 scope test ties to the `inngest.tf` pin.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold fails
  `deepen-plan` Phase 4.6.
- The lint checks shape and dates, not truth: every row sentence must be traceable to a dated #12742 comment.
- Never hand-edit `model.likec4.json`.
- `decision-challenges.md` rows must start exactly `Ruled by CTO agent, <date>:` and contain no literal pipe.
- Sharp-edge catalogue: applied by keyword sweep (status-flip legal sweep, diff-scope ACs list pipeline files, ruling
  briefs name disqualifying facts, ACs are checkable post-conditions, decision-challenges row format); the full
  ~280 KB catalogue did not fit this run's context budget.
