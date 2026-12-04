---
title: "legal: narrow the published job-scheduler TLS carve-out now that the sdk_url poll is verified TLS (#12742 item 7)"
type: docs
date: 2026-12-04
slug: docs-legal-scheduler-link-tls-wording
branch: feat-one-shot-12742-sdk-url-poll-privacy-wording
issue: 12742
closes: 12742
priority: p1-high
domain: legal
brand_survival_threshold: aggregate pattern
requires_cpo_signoff: false
lane: cross-domain
---

# legal: narrow the published job-scheduler TLS carve-out (#12742 item 7)

## Enhancement Summary

**Deepened on:** 2026-12-04 (after plan review and the CLO R1-R5 rulings)
**Sections enhanced:** 4 (Observability, Phase 3, Acceptance Criteria/Test Scenarios carried from review, Appendix A regenerated)
**Gates run:** 4.6 User-Brand Impact (pass, `aggregate pattern`), 4.7 Observability (was a "Skipped"
stub although Files to Edit holds `legal-doc-shas.ts` and the ledger JSON; replaced with the 5-field
schema, `grep` probe), 4.8 PAT (no hits), 4.9 UI (no UI file), 4.10 Encryption Posture (no new store or
connection), 4.11 Guard Contract (no guard shipped: `clo-check.py` is a spec-dir apply/verify helper,
the CI gates it relies on already exist), 4.12 Scope Check (one live section, 7 mapped asks, every
inferred row justified, `Recommendation: single PR`), 4.13 task design (no autonomous task).

### Key Improvements

1. PA-13 Article 30 marker no longer states a per-build hop-1 measurement the ledger row does not
   record (CLO R1, option (c)); verified the rollback-coupling counts and the register lint stay green.
2. `clo-check.py` is now one route: `--date` required, `--apply` refuses unless `origin/main` is an
   ancestor of `HEAD`, `--verify-applied` checks every new span plus heroes and the retired clause;
   duplicated CI checks removed.
3. Observability section made schema-compliant; preflight-issue labels and milestone pinned to
   values verified live.

### Verified live in this pass

```text
PR #13387 OPEN head 0efb311 | PR #13416 OPEN | PR #13479 MERGED | PR #12876 MERGED | PR #13531 OPEN
#12742 #13203 #10390 #10538 #12887 OPEN | #13203 milestone "Post-MVP / Later"
6eee3fd1b4 on origin/main = PR #12876 merge ("feat(inngest): sdk_sync evidence on the probe row ...")
a1677013c7 on origin/main
clo-check.py --date 2026-12-04 (dry run on origin/main 85af3093c6): ALL OK
throwaway apply: APPLIED 19 span edits + 2 heroes + 2 sha pins to 9 files; register lint 0; vitest 131/131
```

## Overview

Item 7 of #12742 asks the CLO to revisit the sentence in Privacy Policy Section 11 and Data
Protection Disclosure 8.1(c) that says "some of that traffic is not TLS-encrypted, including some
traffic between our web servers and our job scheduler", once leg 2 (the scheduler's `sdk_url` poll
of the app) is measured as TLS. Leg 2 is now recorded as verified TLS (PR #13479; ledger row
'dedicated inngest host -> web-platform app sdk_url poll', `cert_verification: on`, no exception).

The CLO agent ruled on 2026-12-04 (agent ruling, not counsel advice) to **narrow** the clause, not
drop it: leg 1 (web app -> scheduler) is TLS in the normal state but still has three plaintext
conditions on `main` (a newly born web host's first container, a flag-absent deploy fallback, and
the scheduler's legacy `:8288` listener). Dropping the scheduler from the sentence would
under-disclose. The same narrowing goes into the DPA template; the Article 30 register gets
append-only Superseded markers; one ledger sentence that becomes false on merge is replaced; a
dated ADR-294 note records the leg-2 change; a CLO pre-merge read writes a counsel-review record.

Every drafted byte lives in `knowledge-base/project/specs/feat-one-shot-12742-sdk-url-poll-privacy-wording/clo-drafts.py`
and is reproduced verbatim in Appendix A. `clo-check.py` in the same directory applies them
from `origin/main` (`--date <merge-day> --apply`) after asserting each old span occurs exactly once,
and re-pins the SHA literals; plan time verified the pinned rollback-coupling counts do not move.

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Research Reconciliation — Spec vs. Codebase

| Brief / issue claim | Reality on `main` (2026-12-04) | Plan response |
|---|---|---|
| "Leg 2 is now measured as TLS" | True. Row 6 `cert_verification: on`, no exception (PR #13479); hop 1 measured for v1.45.1 amd64 (2026-12-01) and, since this morning, v1.53.0 amd64 (#12742 comment 7406037537, CLO read 7406150498). The live host has run v1.53.0 since 2026-12-04T04:31Z (run 47266976435, dispatched by another session). | Wording makes no TLS claim for either scheduler leg, so it does not depend on the build scope. |
| The sentence is only about leg 2 | False. The clause names all web-server/scheduler traffic. Leg 1 residuals still exist: `cloud-init.yml` starts a born host's first container with `INNGEST_BASE_URL=http://10.0.1.40:8288`; `resolve_inngest_link` in `ci-deploy.sh` resolves http on a clean flag absence or lapsed `pending:` lease; `cloud-init-inngest.yml` still accepts `:8288` from web hosts (counter `legacy_8288`); 12 packets measured 2026-11-16 (#12887). | Narrow, not drop (CLO-Q1). |
| "There are often two copies of legal docs" | Canonical `docs/legal/*.md` + Eleventy mirror `plugins/soleur/docs/pages/legal/*.md`; the edited lines are byte-identical today (PP 731/732, DPD 470/479, Last Updated PP 20/29, DPD 21/30) plus the mirror hero `<p>` (line 11). | Identical edits on both surfaces; drift ratchet stays flat. |
| DPA template and Art 30 register "keep the carve-out until then" | DPA lines 180 and 373; Art 30 at PA-1 (64), PA-2 (84), PA-3 (115), PA-4 (131), PA-13 (g)(14) (279), Cross-Cutting (480, 482). | Rewrite DPA; append-only markers in the register (CLO-Q4, Q5). |
| `disclosed_as` flips if the wording discloses leg 2 | The narrowed wording claims no TLS for leg 2. `seo-config-rules.test.ts` also asserts exactly one ledger row carries `docs/legal/privacy-policy.md:Encryption in transit`. | Keep `not-publicly-claimed` on both scheduler rows (CLO-Q6a/b). |
| Issue item 9 (stale comment in `inngest-bootstrap.sh`) still open | Already done in PR #12876 (commit 6eee3fd1b4); the file now says "the server polls the PUBLIC serve URL". | Nothing to do; say so in the PR body. |
| Nothing else stale | ADR-294 line 21 and its Consequences bullet still say leg 2 polls over plain HTTP. | Append-only dated note (CTO-T2). |

## Research Insights

**Premise Validation.** #12742 is OPEN with no closing PR; epic #10390 OPEN. The cited addendum
(`knowledge-base/legal/audits/2026-11-17-a7-leg2-owner-renewal-inngest-sdk-url-poll.md`,
"Addendum — 2026-12-03") and the ledger row exist on `main` (commit 345a3fa6d6). The collision
pre-check found only this branch's own draft PR #13531. Overlapping open PRs: #13387 (checked
2026-12-04, open, blocked, head 0efb311) edits `docs/legal/privacy-policy.md`,
`docs/legal/data-protection-disclosure.md`, both mirrors, `gdpr-policy.md`, `article-30-register.md`,
the DPA template, the ledger and `legal-doc-shas.ts`, and rewrites both Last Updated lines with its
own December 4, 2026 entry (all 19 of our spans still apply on its head - plan review); #13416 edits
`scripts/encryption-posture-ledger.json`. The #13203 session owes an edit to the same ledger row's
cells (v1.53.0 build scope) and a web-1 `Rejected origin` read for host `hetzner-178926546`
(#12742 comment 7406150498 Q2/Q3). Stale premise found and absorbed: item 9 is already done.

**Property List.**
1. A reader of the Privacy Policy and DPD gets no statement that is false about traffic between
   the web servers and the job scheduler: no TLS over-claim (worse) and no stale unconditional
   plaintext claim.
2. Canonical and Eleventy mirror say the same thing, with the same Last Updated date on the
   canonical body, mirror body and mirror hero, equal to the publish (merge) day.
3. The internal records (DPA template, Article 30 register, ledger prose, ADR-294, the 10479
   counsel review's open follow-up Q-4) agree with the published text after merge.
4. Existing CI guards stay green without being weakened (SHA pins re-generated, coupling counts
   unchanged, drift ratchet flat, encryption lint green).
5. #12742 can close with every remaining owed step tracked somewhere live.

**Cut List.**
- Flip `disclosed_as` of row 6 (asked conditionally) -> property 1/3 -> not bought: the wording
  discloses nothing about leg 2 (CLO-Q6a); cut.
- A FORBIDDEN sentinel for the retired clause -> property 1 -> already covered by the re-pinned
  `LEGAL_DOC_SHAS` drift pin and conflicts with the quoting notes (CTO-T1); cut.
- A new guard or test -> no property needs one; the rollback-coupling test, SHA guard, drift
  ratchet and encryption lint already cover property 4; cut.

**Relevant files.** `docs/legal/privacy-policy.md:731`, `plugins/soleur/docs/pages/legal/privacy-policy.md:732`,
`docs/legal/data-protection-disclosure.md:470`, `plugins/soleur/docs/pages/legal/data-protection-disclosure.md:479`,
Last Updated lines PP 20/29 and DPD 21/30, mirror heroes line 11;
`knowledge-base/legal/data-processing-agreement-template.md:180,373`;
`knowledge-base/legal/article-30-register.md` (sites above);
`scripts/encryption-posture-ledger.json` (row 'dedicated inngest host -> web-platform app sdk_url poll');
`apps/web-platform/lib/legal/legal-doc-shas.ts`;
`knowledge-base/engineering/architecture/decisions/ADR-294-inngest-link-tls-terminator-and-flagged-flip.md`;
`knowledge-base/legal/audits/2026-11-counsel-review-10479.md` (frontmatter `open_follow_ups` Q-4, `addenda`).

**Gates that read these files** (repo research, verified):
- `apps/web-platform/scripts/check-tc-document-sha.sh` + `LEGAL_DOC_SHAS` (re-pin both docs; mirrors are not hashed; `TC_VERSION` untouched).
- `apps/web-platform/test/seo-config-rules.test.ts` "rollback coupling" — counts `CERT_CLAIM`/`TLS_CLAIM` phrases across PP/DPD/DPA/Art 30 (pinned 36 flexible / 21 full); `*(Updated …)*` notes are stripped by `PAST_NOTE`, Last Updated "now says" notes are counted. Plan-time measurement on the applied tree: per-file counts unchanged (PP 2/2, DPD 4/2, DPA 2/2, Art 30 5/5) and the test passes 131/131.
- `apps/web-platform/test/legal-doc-consistency.test.ts:175-204` — date equal across canonical body, mirror body, mirror hero.
- `scripts/lint-legal-mirror-drift-baseline.sh` — asymmetric edits count as drift growth.
- `scripts/lint-encryption-posture.py` — resolves `disclosed_as` only for `cert_verification: off` rows.
- `.github/workflows/pr-quality-guards.yml` `enforce-legal-lockstep` — fires only on DSAR surfaces; not triggered.

**Institutional learnings applied.**
- `2026-11-02-mirror-legal-doc-carries-its-own-last-updated-chain.md` and `2026-03-20-eleventy-mirror-dual-date-locations.md`: three date sites per document.
- `2026-07-16-removing-a-false-claim-can-strengthen-the-false-claim-that-leaned-on-it.md`: the CLO kept the neighbouring "this notice does not say whether the other links are" and "We are evaluating TLS" sentences.
- `2026-09-27-a-status-flip-sweep-must-include-the-legal-registers-that-state-the-mechanism.md`: Art 30 append-only markers, not edits.
- `2026-08-02-the-retraction-pr-was-itself-over-claiming-...`: the CLO pre-merge read must run on the final, post-rebase diff.
- `2026-10-27-legal-correction-notes-quote-the-phrase-they-remove.md`: absence greps must strip the `*(Updated …)*` notes, which quote the old clause.
- `2026-05-12-public-legal-doc-annotations-no-pr-numbers.md`: displaced by the live "Ref #N." house form (CLO-Q3).

**External research:** none. Strong local context; the decision is a legal ruling on internal measurements.

**Functional overlap:** community registries hold generic privacy-policy drafters only; none cover this; nothing installed.

## Proposed Solution

Apply the CLO's drafted spans with the checked script (which also re-pins the two SHA literals), add the ADR-294
note, hand the owed v1.53.0 steps to #13203, file the preflight issue, and let the CLO agent read
the final diff and write the counsel-review record.

### Implementation Phases

#### Phase 1 — Apply the CLO spans (one commit)

There is ONE route for producing (and re-producing) the edit, so re-dating and every rebase are the
same command (advisor consult + plan review, 2026-12-04):

```bash
git fetch origin main && git rebase origin/main
S=knowledge-base/project/specs/feat-one-shot-12742-sdk-url-poll-privacy-wording/clo-check.py
python3 -I $S --date <merge-day-UTC>                     # dry run against origin/main: must print ALL OK
python3 -I $S --date <merge-day-UTC> --apply             # writes the 9 files (8 targets + legal-doc-shas.ts)
python3 -I $S --date <merge-day-UTC> --verify-applied    # every new span once, heroes dated, retired clause gone
```

- The script always reads its inputs from `origin/main` (`git show`), applies the 19 span edits from
  `clo-drafts.py`, rewrites the two mirror hero dates by regex and re-pins both `LEGAL_DOC_SHAS`
  literals itself. `--date` is required; `--apply` refuses unless `origin/main` is an ancestor of
  `HEAD` (rebase first). It overwrites the 9 files; nothing else in this PR edits them.
- The Last Updated edit is an INSERTION after the stable anchor `**Last Updated:** `, so whatever
  entry `main` carries (including the one PR #13387 adds) becomes `Previous: <that entry>`.
- Verified at plan time in a throwaway worktree of `origin/main`: `APPLIED 19 span edits + 2 heroes + 2 sha pins to 9 files`,
  `--verify-applied` ALL OK (and FAIL on today's `main`), `check-tc-document-sha.sh` 0, the three
  vitest files 131/131, drift ratchet 0, register lint 0, `lint-encryption-posture.py --repo-sweep` 0,
  `lint-encryption-posture.test.sh` 0, markdown lint 0.
- **Corrections go into `clo-drafts.py`, never into the target files** (a hand edit is wiped by the
  next `--apply`). That includes every BLOCKED fix from the Phase 5 CLO read.
- Re-run it after every rebase and as the last step before Phase 5. After the CLO read, a rebase
  needs a NEW CLO read unless a mechanical masked diff is empty: mask the `DATE_BOUND` dates, the
  two `HERO`-regex mirror hero dates, the `Previous:` tail of the Last Updated lines and the two
  64-hex SHA literals in both the read diff and the re-applied `origin/main...HEAD` diff, then diff
  them. Any other delta, any `SPAN COUNT` other than 1, or any `clo-drafts.py` change means a new
  read (CTO ruling 2026-12-04, decision-challenges row 34). Phase 1's first command stays
  `git fetch origin main` (the ancestor check does not fetch).
- `SPAN COUNT 0` on a body span (s11, 8.1(c), DPA, Art 30, ledger sentence, 10479) means `main`
  rewrote text the CLO drafted against: stop and get a new CLO ruling; never patch by hand.

#### Phase 2 — ADR-294 dated note (CTO-T2)

Insert this blockquote as a new paragraph directly after the `> **Superseded 2026-11-17 (#12742), as to "the acceptance runs to 2026-11-20":** …` paragraph (before `## Context`), with one blank line on each side. Do not edit the `This ADR covers **leg 1 only**` paragraph or the `- **Residual plaintext remains**` bullet in place.

````text
> **Superseded 2026-12-04 (#12742), as to "Leg 2 (the Inngest server polling the app's `sdk_url` over plain HTTP) is a dated disposition to 2026-12-10, tracked as #10538" above and "on leg 2 until the dated step (#10538)" under Consequences:** leg 2 no longer travels as plain HTTP. Since the 2026-12-02 `inngest-host-replace` the server polls `https://app.soleur.ai/api/inngest` through Cloudflare, and the leg-2 acceptance ended by cure on the merge of PR #13479. The authoritative record, with its measurements and per-build hop-1 scope, is the ledger row 'dedicated inngest host -> web-platform app sdk_url poll' (`scripts/encryption-posture-ledger.json`). The leg-1 residuals in this ADR are unchanged; the published wording is narrowed, not turned into a TLS claim, by PR #13531.
````

#### Phase 3 — Hand-over and follow-up issue (CTO-T4, CLO-Q9)

1. Before posting, check `main`: if the #13203 session's row-6 v1.53.0 build-scope edit and the
   web-1 `Rejected origin` read for `hetzner-178926546` are already on `main`/#12742, cite them in
   the PR body and skip the hand-over. Otherwise post one comment on #13203 saying this PR "assigns
   both owed steps to the #13203 session" (CLO R1): the web-1 `Rejected origin` read for the
   2026-12-04 host, then the row-6 build-scope edit in the shape #12742 comment 7406150498 Q2
   requires (cite Q2 and Q3 by reference, not by copy). Post it BEFORE merge (CLO-Q9) and record its
   URL in the PR body next to `Closes #12742`.
2. File the dispatch-order preflight issue with `--milestone "Post-MVP / Later"` (the milestone of
   #13203) and `--label domain/engineering --label type/chore --label priority/p2-medium` (all four
   verified to exist 2026-12-04; it is a new gap, not a scope-out, so not `deferred-scope-out`): `inngest-host-replace` and
   `deploy-inngest-image.yml` refuse a dispatch whose pinned Inngest version is not the build named
   in row 6's `verified for Inngest vX.Y.Z` sentence; Why: run 47266976435 booted v1.53.0 before
   its hop-1 re-take (#12742 comment 7406150498). A separate issue, not a paragraph on #13203,
   which closes with the flip (CLO R2). Not a merge gate. Link it from #13203.
3. Neither step dispatches any workflow. Never dispatch `inngest-host-replace`, `inngest-host`,
   `cutover-inngest.yml` (any op) or any production-mutating workflow.

#### Phase 4 — Verify (local, each fast)

```bash
git diff --stat origin/main...HEAD   # exactly Files to Edit + Files to Create + this plan + knowledge-base/project/specs/feat-one-shot-12742-sdk-url-poll-privacy-wording/**
python3 -I knowledge-base/project/specs/feat-one-shot-12742-sdk-url-poll-privacy-wording/clo-check.py --date <merge-day-UTC> --verify-applied   # must print ALL OK
bash apps/web-platform/scripts/check-tc-document-sha.sh
cd apps/web-platform && npx vitest run test/legal-doc-consistency.test.ts test/legal-doc-shas-guard.test.ts test/seo-config-rules.test.ts; cd -
python3 scripts/lint-encryption-posture.py --repo-sweep
bash scripts/lint-encryption-posture.test.sh
bash scripts/lint-legal-registers.sh
bash scripts/lint-legal-mirror-drift-baseline.sh
bash scripts/markdown-lint.sh docs/legal/privacy-policy.md docs/legal/data-protection-disclosure.md plugins/soleur/docs/pages/legal/privacy-policy.md plugins/soleur/docs/pages/legal/data-protection-disclosure.md knowledge-base/legal/data-processing-agreement-template.md knowledge-base/legal/article-30-register.md knowledge-base/legal/audits/2026-11-counsel-review-10479.md knowledge-base/legal/audits/2026-12-counsel-review-12742.md knowledge-base/engineering/architecture/decisions/ADR-294-inngest-link-tls-terminator-and-flagged-flip.md
```

`--verify-applied` asserts every new span (all 9 files, re-dated to `--date`) occurs exactly once,
both mirror heroes carry the date, and the retired clause is absent from the 4 published files once
the past-tense notes (which quote it by design) are stripped with the test's own `PAST_NOTE` rule.

#### Phase 5 — CLO pre-merge read (CLO-Q7)

After the final rebase, spawn `soleur:legal:clo` ("do NOT use AskUserQuestion") with the final diff,
the ledger rows (leg 1, leg 2, zot, Cloudflare origin), the A7 record and the 13 premises below. It
returns DISCHARGED or BLOCKED and writes `knowledge-base/legal/audits/2026-12-counsel-review-12742.md`
modelled on `2026-11-counsel-review-10479.md`: frontmatter `type: counsel-review`, `issue: 12742`,
`pr: 13531`, `related`, `status`, `signed_off_at`, `signed_off_by`, `disposition`,
`tier_classification: Tier 2`, `non_blocking`, `open_follow_ups`, `re_evaluation_triggers` (any
`sdk_url` change, private app row or rollback away from strict; a CLI version or architecture
change; the legacy `:8288` listener closing; the born-host http literal being removed; registry
TLS; first arms-length user, EEA-out data subject, regulated industry); a Method section citing
code by function or constant name; claim-by-claim artifact tables for PP s11, DPD 8.1(c), both Last
Updated entries, the DPA template, the Art 30 markers and the ledger sentence; required in-PR
corrections, pre-merge conditions (the date re-bump rule) and open conditions carried. BLOCKED
findings are fixed in `clo-drafts.py`, re-applied and re-read; never routed to the operator. This read can double as the
`soleur:ship` Counsel-Review CLO-Attestation Gate when it fires.

**Premises the read checks** (CLO list): (1) leg 1 TLS 1.2+ to :8443 since 2026-10-26, pinned CA,
fail-closed with the flag set — ledger leg-1 row, `resolve_inngest_link`; (2) born-host first
container plain HTTP — `cloud-init.yml` `soleur-web-platform` docker run; (3) resolver http on clean
flag absence / lapsed lease — `http_default`, `http_lease_expired` states; (4) legacy :8288 still
accepts from web hosts — `cloud-init-inngest.yml` counter `legacy_8288`; (5) 12 packets 2026-11-16,
not a personal data breach — breach register 2026-11-17 row, #12887; (6) leg 2 https via Cloudflare
since 2026-12-02 (configuration-inferred), private poll stopped after 2026-12-03T14:03Z — leg-2 row,
#12742 comments 7380826902, 7383483658; (7) hop 1 is measured per build and the wording and the
PA-13 marker claim no build (CLO R1); the ledger row records the verified builds; live host x86
`cpx22`, probe lists only the public URL — 7406161806; (8) registry link plain HTTP accepted to 2027-01-31 — zot row exception; (9) hop 2
strict since 2026-11-07/08 — Cloudflare origin row; (10) poll carries only an HMAC — leg-2 row, A7
addendum (c); (11) no published sentence claims TLS for either scheduler leg; (12) coupling counts
unchanged, `PAST_NOTE` strips `Updated`; (13) item 9 done — commit 6eee3fd1b4.

## Files to Edit

- `docs/legal/privacy-policy.md` — s11 bullet span, Last Updated prefix (Appendix A1, A3).
- `plugins/soleur/docs/pages/legal/privacy-policy.md` — same bytes + hero (A1, A3).
- `docs/legal/data-protection-disclosure.md` — 8.1(c) span, Last Updated prefix (A2, A3).
- `plugins/soleur/docs/pages/legal/data-protection-disclosure.md` — same bytes + hero (A2, A3).
- `knowledge-base/legal/data-processing-agreement-template.md` — lines 180, 373 (A4).
- `knowledge-base/legal/article-30-register.md` — 6 markers (A5).
- `scripts/encryption-posture-ledger.json` — one sentence in row 'dedicated inngest host -> web-platform app sdk_url poll' `in_transit.does_not_defend` (A6).
- `knowledge-base/legal/audits/2026-11-counsel-review-10479.md` — Q-4 bracket and `addenda` entry (A7).
- `apps/web-platform/lib/legal/legal-doc-shas.ts` — `privacy-policy`, `data-protection-disclosure`.
- `knowledge-base/engineering/architecture/decisions/ADR-294-inngest-link-tls-terminator-and-flagged-flip.md` — Phase 2 note.

## Files to Create

- `knowledge-base/legal/audits/2026-12-counsel-review-12742.md` — written by the CLO pre-merge read (Phase 5).

## Open Code-Review Overlap

None. (100 open `code-review` issue bodies checked on 2026-12-04 against every path in Files to Edit/Create plus `ADR-294`; zero matches.)

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-294 (append-only dated note, Phase 2). No new ADR: the leg-2 decision is ADR-100's
remedy (c), already amended 2026-12-02; this PR only records its outcome in ADR-294.

### C4 views

No C4 impact. Read all three of `model.c4`, `views.c4`, `spec.c4`: the actors and systems this
change describes (web hosts `api`, scheduler `inngest`, Cloudflare edge, zot registry) and their
edges are already modeled; the `inngest -> api` edge already names `https://app.soleur.ai/api/inngest`
(PR #13479), and `api -> inngest` already carries the LEGACY :8288 and ADOPTING TLS edges (leg-1
residual). No element description is falsified by wording. `plugins/soleur/test/c4-count-parity.test.sh`:
`ALL TESTS PASSED` (2026-12-04).

### Sequencing

None; the decision is already true on `main`.

## Domain Review

**Domains relevant:** Legal

### Legal

**Status:** reviewed
**Assessment:** CLO agent ruled Q1-Q9 (decision-challenges.md): narrow, not drop; status of DPD
8.1(c) unchanged; Tier 2; DPA and Art 30 updated in the same PR; `disclosed_as` unchanged; counsel
review record and pre-merge read required; closing #12742 requires the v1.53.0 hand-over.

Engineering was consulted only for the four technical forks (CTO-T1..T4), not as a domain leader:
no architecture, infrastructure or code path changes. Product/UX: NONE (no UI surface; legal page
copy only, no new interactive surface). Marketing, Operations, Sales, Finance, Support: not relevant.

## User-Brand Impact

- **If this lands broken, the user experiences:** a Privacy Policy or DPD on soleur.ai that either
  claims TLS on scheduler traffic that can still be plain HTTP (under-disclosure of a security
  measure), or a mirror/canonical mismatch with two different Last Updated dates.
- **If this leaks, the user's data is exposed via:** nothing new — the change is text. The
  underlying residual (event payloads, event key and signing key in clear on leg 1 in the named
  conditions) is unchanged and remains disclosed.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** a wording error misleads every reader at once rather than
  harming one user's data, and the change only narrows an over-disclosure; matches the sibling
  #12742 items 5-6 plan.

## Observability

Not a pure-docs plan under deepen-plan Phase 4.7: it edits `apps/web-platform/lib/legal/legal-doc-shas.ts`
and `scripts/encryption-posture-ledger.json`. Nothing runs at runtime; the surface is the CI gates
over the published text and the live published page.

```yaml
liveness_signal:
  what: "required CI over the legal docs: the tc-document-sha-guard member step of the guards-ruleset job (check-tc-document-sha.sh), test-webplat (legal-doc-consistency, seo-config-rules rollback coupling), encryption-posture (lint-encryption-posture.py --repo-sweep)"
  cadence: "per PR / per push to main"
  alert_target: "red required check on the PR; ci-required aggregate fails"
  configured_in: ".github/workflows/ci.yml: guards-ruleset step id tc-document-sha-guard; jobs test-webplat and encryption-posture"
error_reporting:
  destination: "GitHub Actions check annotations and job logs"
  fail_loud: "non-zero exit from check-tc-document-sha.sh (SHA mismatch line), vitest assertion failure naming the file and count, FAIL lines from lint-encryption-posture.py"
failure_modes:
  - mode: "canonical edited without re-pinning LEGAL_DOC_SHAS (hand edit after --apply)"
    detection: "check-tc-document-sha.sh exits non-zero"
    alert_route: "red guards-ruleset check (member tc-document-sha-guard)"
  - mode: "canonical and mirror Last Updated dates or hero date diverge (merge-day slip, partial re-date)"
    detection: "apps/web-platform/test/legal-doc-consistency.test.ts date-equality assertions"
    alert_route: "red test-webplat check"
  - mode: "a reword adds or removes a TLS/cert claim phrase outside a past-tense note"
    detection: "rollback-coupling counts 36/21 in apps/web-platform/test/seo-config-rules.test.ts"
    alert_route: "red test-webplat check"
  - mode: "ledger sentence edit breaks the row schema or a citation"
    detection: "scripts/lint-encryption-posture.py --repo-sweep"
    alert_route: "red encryption-posture check"
logs:
  where: "GitHub Actions job logs for the three jobs; the published page at https://soleur.ai/legal/privacy-policy/ after the docs deploy"
  retention: "GitHub Actions default (90 days)"
discoverability_test:
  command: "grep -c 'in some conditions this includes traffic between our web servers and our job scheduler' docs/legal/privacy-policy.md"
  expected_output: "1"
```

## Encryption Posture

Skipped: no new persistent store and no new connection. The one ledger edit changes
`does_not_defend` prose only; `cert_verification`, `disclosed_as` and `exception` are untouched on
every row.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Revisit the Privacy Policy s11 / DPD 8.1(c) sentence 'some traffic between our web servers and our job scheduler … is not TLS-encrypted' with the CLO once leg 2 is measured as TLS" [issue #12742 item 7] | CLO-Q1/Q2, Phase 1, A1-A2 | mapped |
| 2 | "The DPA template and the Article 30 register keep the carve-out until then" [issue #12742 item 7] | CLO-Q4/Q5, A4-A5 | mapped |
| 3 | "spawn soleur:legal:clo … have it rule on and draft the replacement wording" [brief] | decision-challenges.md CLO rows, Appendix A | mapped |
| 4 | "Find every published copy of the sentence … two copies of legal docs that must stay in sync, and a \"last updated\" date to bump" [brief] | Research Reconciliation, A3, Files to Edit | mapped |
| 5 | "The ledger row's `disclosed_as` stays not-publicly-claimed … flip it in this same PR only if the CLO rules the wording discloses it" [brief] | CLO-Q6a (keep) | mapped |
| 6 | "PR body will use Closes #12742" [brief] | Phase 3, CLO-Q9, AC4 | mapped |
| 7 | "never dispatch inngest-host-replace, inngest-host, cutover-inngest (any op) or any production-mutating workflow; do not touch .mcp.json in the bare root" [brief] | Phase 3 step 3 (no AC: a dispatch leaves no trace in the diff; the constraint is a standing instruction to the work phase) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| PP/DPD/LU/DPA/Art 30 edits | "Revisit the Privacy Policy s11 / DPD 8.1(c) sentence" | asked |
| SHA re-pin | "two copies of legal docs that must stay in sync" | inferred — justification: required by `check-tc-document-sha.sh` for any canonical edit |
| Ledger sentence replacement | "The ledger row's `disclosed_as` stays not-publicly-claimed until this wording lands" | inferred — justification: the row's own prose says the documents over-disclose "until #12742 item 7", false on merge (CLO-Q6c) |
| 10479 counsel-review Q-4 markers, new counsel review record | — | inferred — justification: CLO-Q7 legal-record ruling; Q-4 is the open follow-up this PR discharges |
| ADR-294 note | — | inferred — justification: CTO-T2, wg-architecture-decision-is-a-plan-deliverable |
| #13203 hand-over comment, preflight issue | "PR body will use Closes #12742" | inferred — justification: CLO-Q9 condition for closing; wg-when-deferring-a-capability-create-a |

### Split Assessment

- Subsystems touched: 3 — `docs/legal` + mirror, `knowledge-base/legal`, `scripts/` ledger + `apps/web-platform/lib/legal` pin (+ one ADR)
- Planned files: 11 (10 edits + 1 create) plus the plan/spec artifacts | Estimated changed lines: ~30 (most are single long lines) plus the new audit file
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] AC1: after the final rebase, `clo-check.py --date <merge-day-UTC> --apply` prints `APPLIED 19 span edits + 2 heroes + 2 sha pins to 9 files` and `ALL OK`, and `clo-check.py --date <merge-day-UTC> --verify-applied` prints `ALL OK` (every new span once, heroes dated, `retired-outside-notes=0` on the 4 published files).
- [ ] AC2: the Phase 4 block exits 0 end to end (SHA guard, the three vitest files with the pinned 36/21 coupling counts unchanged in the test source, both encryption-posture lints, register lint, drift ratchet, markdown lint).
- [ ] AC3: `git diff --stat origin/main...HEAD` lists exactly the Files to Edit, the Files to Create, this plan and `knowledge-base/project/specs/feat-one-shot-12742-sdk-url-poll-privacy-wording/**`; in particular `git diff -U0 origin/main...HEAD -- scripts/encryption-posture-ledger.json | grep -cE '^[-+][^-+]'` prints `2` and its `+` line contains `No published document claims TLS for this leg`, and the ADR-294 diff has no `-` content line and one `+` line starting `> **Superseded 2026-12-04 (#12742)`.
- [ ] AC4: the PR body has `Closes #12742`, the URL of the #13203 comment that assigns both owed steps to the #13203 session (posted before merge), the new preflight issue number, and the note that item 9 was done in PR #12876.
- [ ] AC5: `knowledge-base/legal/audits/2026-12-counsel-review-12742.md` exists with `disposition` DISCHARGED from the CLO agent's read of the merged diff (a later rebase that changes the diff outside dates, the `Previous:` tail and the SHA literals needs a new read).

## Test Scenarios

1. Re-date path: `clo-check.py --date 2026-12-05` (dry) prints `ALL OK` and changes only the
   `DATE_BOUND` spans and the hero dates (verified at plan time).
2. Rebase after #13387 merges: resolve every conflict in the 9 files by taking `origin/main`, then
   re-run Phase 1. Our entry is inserted first and #13387's same-day entry becomes `Previous:`;
   separate entries, never combined (CLO R5). If the merge day is later, only our dates move. If
   #13387 is still open when we merge, comment on it that it must regenerate its Last Updated entry
   and SHA pin on top of ours.
3. Rebase after #13416 or the #13203 row-6 edit lands: same command; `SPAN COUNT 0` on the ledger
   sentence = stop and get a new CLO ruling (CTO-T3).

## Sharp Edges

- **Date binding.** The Last Updated date, hero date and `Updated` note date are the merge day
  (UTC). If the merge slips, re-run Phase 1 with `--date <day>` (the script re-pins the
  shas). The Art 30 markers, ledger sentence and 10479 markers keep 2026-12-04 (CLO-Q3).
- **Do not hand-merge the ledger line.** `does_not_defend` is one JSON line; always regenerate with
  Phase 1 (CTO-T3). The replacement must never contain `verified for Inngest`.
- **Appendix A3 is the inserted text**, not a replacement: the existing entry after `**Last Updated:** `
  becomes `Previous: <entry>`; separate same-day entries are intended if #13387 lands first (CLO R5).
- **Coupling phrases.** Any reword that adds or removes `verifies our servers' certificate`,
  `forwards requests to our web servers over TLS`, `TLS from Cloudflare to our web servers` or
  `FULFILLED as to the Cloudflare-to-origin connection` outside a `*(Updated …)*` note moves the
  pinned 36/21 counts in `seo-config-rules.test.ts`; the CLO drafts are verified to move none.
- **Mirror-only hero.** The hero `<p>` exists only in the mirrors (line 11); the canonical has none.
- **Absence greps** must strip the `*(Updated …)*` notes, which quote the retired clause by design.
- A plan whose `## User-Brand Impact` section is empty, contains only `TBD`/`TODO`/placeholder text,
  or omits the threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or
  `soleur:work`.

## Appendix A — CLO-drafted spans, verbatim (source of truth: `clo-drafts.py`)

Generated from `clo-drafts.py` after the plan-review rulings (CLO R1 applied to the PA-13 marker). `clo-check.py --apply` performs these replacements in `EDITS` order on `origin/main` content; canonical and mirror get the same bytes; a marker's leading space is significant. Dates shown are for a 2026-12-04 merge; `--date` re-dates the `DATE_BOUND` spans and the heroes.

### A1. Privacy Policy Section 11 (canonical and mirror)

**Old span**

````text
some of that traffic is not TLS-encrypted, including some traffic between our web servers and our job scheduler (a self-hosted Inngest server, whose run-history and event store is described in Section 4.13), and this notice does not say whether the other links are. We are evaluating TLS for those private-network links. *(Added 2026-11-16
````

**New span**

````text
some of that traffic is not TLS-encrypted, and in some conditions this includes traffic between our web servers and our job scheduler (a self-hosted Inngest server, whose run-history and event store is described in Section 4.13), for example from a newly created web server until our first deployment to it completes; this notice does not say whether the other links are. We are evaluating TLS for those private-network links. *(Updated 2026-12-04, ref #12742: this bullet previously read "some of that traffic is not TLS-encrypted, including some traffic between our web servers and our job scheduler".)* *(Added 2026-11-16
````

### A2. Data Protection Disclosure 8.1(c) (canonical and mirror)

**Old span**

````text
some of that traffic is not TLS-encrypted, including some traffic between our web servers and our job scheduler (the self-hosted Inngest server described in Sections 2.3(o) and 2.3(aa)), and this document does not say whether the other links are. **FULFILLED as to the Cloudflare-to-origin connection. NOT FULFILLED as to server-to-server transport.** *(Added 2026-11-16
````

**New span**

````text
some of that traffic is not TLS-encrypted, and in some conditions this includes traffic between our web servers and our job scheduler (the self-hosted Inngest server described in Sections 2.3(o) and 2.3(aa)), for example from a newly created web server until our first deployment to it completes; this document does not say whether the other links are. **FULFILLED as to the Cloudflare-to-origin connection. NOT FULFILLED as to server-to-server transport.** *(Updated 2026-12-04, ref #12742: this item previously read "some of that traffic is not TLS-encrypted, including some traffic between our web servers and our job scheduler".)* *(Added 2026-11-16
````

### A3. Last Updated entries (inserted right after `**Last Updated:** `, canonical and mirror) and mirror heroes

The existing entry that follows becomes `Previous: <entry>` because each inserted text ends with ` Previous: `. The mirror hero `<p>Effective February 20, 2026 | Last Updated <date></p>` (line 11 of both mirrors) gets the same date by regex.

**Privacy Policy inserted text**

````text
December 4, 2026 *(Section 11 now says that traffic between our web servers and our job scheduler is not TLS-encrypted in some conditions, for example from a newly created web server until our first deployment to it completes; it previously said, without naming a condition, that some of that traffic is not TLS-encrypted. Section 11 still does not claim TLS for all server-to-server traffic on our hosting provider's private network. **This brings the description up to date with a measured change in how we operate; there is no new purpose, sub-processor, recipient or international transfer.** Ref #12742.)* Previous: 
````

**DPD inserted text**

````text
December 4, 2026 *(Section 8.1(c) now says that traffic between our web servers and our job scheduler is not TLS-encrypted in some conditions, for example from a newly created web server until our first deployment to it completes; it previously said, without naming a condition, that some of that traffic is not TLS-encrypted. The item remains NOT FULFILLED as to server-to-server transport. **This brings the description up to date with a measured change in how we operate; there is no new purpose, sub-processor, recipient or international transfer.** Ref #12742.)* Previous: 
````

### A4. DPA template (knowledge-base/legal/data-processing-agreement-template.md)

**Line 180 old**

````text
some of that traffic is not TLS-encrypted, including some traffic between Jikigai's web servers and its job scheduler. Minimum protocol version to be verified before execution.
````

**Line 180 new**

````text
some of that traffic is not TLS-encrypted, and in some conditions this includes traffic between Jikigai's web servers and its job scheduler, for example from a newly created web server until Jikigai's first deployment to it completes. Minimum protocol version to be verified before execution.
````

**Line 373 old**

````text
some of that traffic is not TLS-encrypted, including some traffic between Jikigai's web servers and its job scheduler; whether other such links are TLS-encrypted is not stated in this draft.
````

**Line 373 new**

````text
some of that traffic is not TLS-encrypted, and in some conditions this includes traffic between Jikigai's web servers and its job scheduler, for example from a newly created web server until Jikigai's first deployment to it completes; whether other such links are TLS-encrypted is not stated in this draft.
````

### A5. Article 30 register markers (knowledge-base/legal/article-30-register.md)

Each in-cell marker is inserted directly after the closing `This marker fires on the merge of PR #12737.]**` of the 2026-11-13 (#10479) marker at that site (PA-1, PA-2, PA-3, PA-4, PA-13 (g)(14)); the Cross-Cutting blockquote is a new line after the 2026-11-13 note that ends with CC_ANCHOR.

**PA-1 (g) marker**

````text
 **[Superseded 2026-12-04 (#12742), as to "including events sent to the job scheduler, is not TLS-encrypted" in the 2026-10-15 marker above and "some of it, including the Inngest `sdk_url` poll between the web hosts and the job scheduler (#10538), is not TLS-encrypted" in the 2026-11-13 marker above: traffic between the web hosts and the job scheduler is TLS-encrypted in the normal state and is not TLS-encrypted in some conditions; the conditions and the measurements are recorded at PA-13 (g)(14). Other private-network links stay as recorded. See Privacy Policy Section 11. This marker fires on the merge of PR #13531.]**
````

**PA-2, PA-3, PA-4 (g) marker (same text at each site)**

````text
 **[Superseded 2026-12-04 (#12742), as to "some of it, including the Inngest `sdk_url` poll between the web hosts and the job scheduler (#10538), is not TLS-encrypted" in the 2026-11-13 marker above: traffic between the web hosts and the job scheduler is TLS-encrypted in the normal state and is not TLS-encrypted in some conditions; the conditions and the measurements are recorded at PA-13 (g)(14). Other private-network links stay as recorded. See Privacy Policy Section 11. This marker fires on the merge of PR #13531.]**
````

**PA-13 (g)(14) marker**

````text
 **[Superseded 2026-12-04 (#12742), as to "over plain HTTP on the Hetzner private network, with no TLS" and "The event key (in the `/e/<key>` path) also crosses that hop in clear, and so does the signing key as the bearer on the app's run-list reads" in item (14), and as to "the Inngest `sdk_url` poll between the web hosts and the job scheduler stays plain HTTP on the private network (#10538)" in the 2026-11-13 marker above: traffic between the web hosts and the job scheduler is TLS-encrypted in the normal state and is not TLS-encrypted in some conditions. (i) Web app to scheduler (ledger row 'web-platform app (web hosts) -> dedicated inngest host'): TLS 1.2+ to the scheduler's TLS terminator on port 8443 since 2026-10-26; the app verifies the terminator's certificate against a single pinned CA and, with the `INNGEST_LINK_TLS` flag set, fails the deployment rather than downgrading (`resolve_inngest_link` in `apps/web-platform/infra/ci-deploy.sh`). It is still plain HTTP to port 8288 in three conditions (code and configuration read 2026-12-04, not a wire capture): a newly created web host's first container, which `apps/web-platform/infra/cloud-init.yml` starts with the plain-HTTP address, until the first deployment to that host; a deployment that finds the `INNGEST_LINK_TLS` flag cleanly absent, or its `pending:` lease lapsed; and the scheduler's legacy port-8288 listener, which still accepts connections from the web hosts' private addresses (`apps/web-platform/infra/cloud-init-inngest.yml`, counter `legacy_8288`). In those conditions the event payloads listed in this item, the event key and the signing key cross in clear. 12 packets reached the legacy listener on 2026-11-16 (breach register, 2026-11-17 row: not a personal data breach; #12887). (ii) Scheduler to web app, the `sdk_url` poll (ledger row 'dedicated inngest host -> web-platform app sdk_url poll'): `https://app.soleur.ai/api/inngest` through Cloudflare, over TLS on both hops, since the 2026-12-02 inngest-host-replace (inferred from a configuration read; first measured by the 2026-12-03T14:18:05Z probe row). Until the 2026-12-03T14:03Z archive of the private app rows, the errored private app row also received a plain-HTTP poll on the private network; that poll was measured as stopped after the archive (#12742 comments 7380826902 and 7383483658), and on the host serving from 2026-12-04 the probe listed only the public URL (#12742 comment 7406161806). The scheduler's certificate check toward the Cloudflare edge is measured per Inngest build and server architecture, and holds only for the builds that ledger row records as verified; a CLI version change, a non-amd64 server type or a trust-store override re-opens it until re-measured. The poll carries an HMAC signature and no user content; Cloudflare terminates TLS and sees it in plaintext. A private-URL app row re-created later would bring back a plain-HTTP poll on the private network on each 60 s tick while that row errors. Other private-network links stay as recorded, including the plain-HTTP registry pulls (accepted to 2027-01-31, #10136). See Privacy Policy Section 11. This marker fires on the merge of PR #13531.]**
````

**Cross-Cutting blockquote**

````text
  > **Superseded 2026-12-04 (#12742)**, as to "including event payloads sent to the dedicated Inngest host, port 8288 (INNGEST_BASE_URL), is not TLS-encrypted" in the 2026-10-15 note above and "some of it, including the Inngest `sdk_url` poll between the web hosts and the job scheduler (#10538), is not TLS-encrypted" in the 2026-11-13 note above: traffic between the web hosts and the job scheduler is TLS-encrypted in the normal state and is not TLS-encrypted in some conditions; the conditions and the measurements are recorded at PA-13 (g)(14). Not asserted: TLS for all server-to-server traffic on the Hetzner private network; some of it is not TLS-encrypted, including the plain-HTTP registry pulls (accepted to 2027-01-31, #10136). The line "TLS 1.2+ enforced everywhere" is still not asserted. This marker fires on the merge of PR #13531.
````

**CC_ANCHOR**

````text
The line "TLS 1.2+ enforced everywhere" is still not asserted. This marker fires on the merge of PR #12737.
````

### A6. Ledger (scripts/encryption-posture-ledger.json, row 'dedicated inngest host -> web-platform app sdk_url poll', in_transit.does_not_defend)

**Old sentence**

````text
The published documents over-disclose this leg as not TLS-encrypted until #12742 item 7 (CLO).
````

**New sentence**

````text
No published document claims TLS for this leg: Privacy Policy Section 11 and DPD 8.1(c) say only that traffic between the web servers and the job scheduler is not TLS-encrypted in some conditions, which covers a re-created private-URL app row (#12742 item 7; CLO agent ruling 2026-12-04).
````

### A7. knowledge-base/legal/audits/2026-11-counsel-review-10479.md (frontmatter)

**Q-4 old**

````text
and the DPA template and register equivalents"
````

**Q-4 new**

````text
and the DPA template and register equivalents [Superseded 2026-12-04 (#12742), as to Q-4 being open: discharged on the merge of PR #13531, which carries the revised wording; see 2026-12-counsel-review-12742.md. If PR #13531 closes unmerged, Q-4 stays open.]"
````

**addenda old**

````text
from its old wording '(2026-11-20) without an owner-typed record'"]
````

**addenda new**

````text
from its old wording '(2026-11-20) without an owner-typed record'", "2026-12-04 Q-4 discharge marker (#12742; fires on the merge of PR #13531): see the Q-4 bracket in open_follow_ups and 2026-12-counsel-review-12742.md"]
````
