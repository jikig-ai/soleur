---
title: "Counsel review audit — #12742 item 7 (PR #13531): the job-scheduler TLS carve-out narrowed in Privacy Policy Section 11 and DPD 8.1(c), the DPA template, the Article 30 register, ledger row 6 and the 10479 Q-4 marker"
type: counsel-review
date: 2026-12-04
issue: 12742
pr: 13531
related: [10390, 10136, 10538, 10479, 12887, 13203, 13479, 13535, 13387, 10540, 12743]
status: "SIGNED-OFF (CLO-agent-attested, Soleur-as-tenant-zero v1)"
signed_off_at: 2026-12-04
signed_off_by: "CLO agent function run via subagent as the CLO-Q7 pre-merge read of PR #13531 (attestation authority for the Soleur-as-tenant-zero v1 posture; the operator retains an optional veto). It can stand as the ship Phase 5.5 Counsel-Review CLO-Attestation Gate if that gate fires on this PR."
disposition: "DISCHARGED for the merge of PR #13531, conditioned on pre-merge conditions P-1 to P-4 below. These are conditions, and this review satisfies none of them. No in-PR text correction is required. Every published, template and register claim in the diff matches the ledger rows, the code named in the Method section and the cited #12742 comments. The narrowed wording claims no TLS for either scheduler leg and names no Inngest build, so it does not depend on the v1.53.0 scope that ledger row 6 does not yet record. Not external counsel."
tier_classification: Tier 2
non_blocking:
  - "N1 — knowledge-base/engineering/architecture/nfr-register.md, the in-transit NFR's System-Level Status, still says 'the private-network Inngest sdk_url poll between the web hosts and the job scheduler is plain HTTP and has no row here, #10538'. That sentence became stale with PR #13479 and the 2026-12-03 archive, not with this PR, and CLO-Q8 ruled the NFR register out of scope. It is an engineering register, not a legal record, and it is not published. File a tracking issue for the CTO (wg-when-an-audit-identifies-pre-existing). No open issue found on 2026-12-04."
  - "N2 — The PA-13 (g)(14) marker, limb (ii), says 'Until the 2026-12-03T14:03Z archive of the private app rows, the errored private app row also received a plain-HTTP poll'. The interval's start is anchored only by context: the limb opens 'since the 2026-12-02 inngest-host-replace', and 'also' ties the clause to it. Ledger row 6 ('from that replace') and the A7 addendum (c) ('After the 2026-12-02 replace') anchor it explicitly. The superseded 2026-11-13 statement stays in the cell as history, so nothing earlier is over-written. Left as drafted. A later edit to the cell should open the clause with 'From that replace'."
  - "N3 — The same limb says the public poll was 'first measured by the 2026-12-03T14:18:05Z probe row'. That row measured the registered app URL (sdk_app_url https://app.soleur.ai/api/inngest!ok), not a handshake. Hop 1 was measured offline on 2026-12-01 (v1.45.1) and 2026-12-04 (v1.53.0), and hop 2 is ledger row 7. Read as 'the live https URL was first measured', the clause is true. Left as drafted."
  - "N4 — The new ledger row 6 sentence says PP s11 and DPD 8.1(c) 'say only that traffic between the web servers and the job scheduler is not TLS-encrypted in some conditions'. Both sections also claim verified TLS from Cloudflare to the web servers, which is hop 2 of this leg. That claim is anchored on row 7 (disclosed_as docs/legal/privacy-policy.md:Encryption in transit), and 'only' reads as 'only, as to scheduler traffic'. True as to the leg as a whole and as to hop 1. The #13203 session edits the same cell and may add a pointer to row 7. Not legal prose."
  - "N5 — #12742 comment 7406161806 records that every web deploy since 2026-12-04T04:24Z was refused at the inngest_link self-gate. That is the fail-closed path of premise 1. While it lasts, a newly born web host would keep the http literal past its usual window. The published condition covers that ('until our first deployment to it completes': a refused deployment has not completed). No wording change. The self-gate refusals belong to the CTO."
  - "N6 — #13535 carries type/bug where the plan specified type/chore. The label does not change R2 (see 'R2: does #13535 satisfy the ruling')."
open_follow_ups: ["F-1: #13203 owns two steps by the handover of 2026-12-04 (issue comment 7407002661). First, the web-1 'Rejected origin' read for host hetzner-178926546 from the first web-1 container start after a successful deploy (v0.420.0 or later). Then the ledger row 6 build-scope edit adding Inngest v1.53.0 linux amd64, in the shape #12742 comment 7406150498 Q2 requires and the order Q3 sets. Until that edit lands, row 6 records v1.45.1 only while v1.53.0 has served since 2026-12-04T04:31Z. Nothing published depends on it.", "F-2: #13535, the dispatch-order preflight. inngest-host-replace, inngest-host and deploy-inngest-image.yml refuse a pinned Inngest build that row 6 does not record as verified. Not a merge gate.", "F-3: the leg-1 residual conditions the published wording now names: the born-host http literal in cloud-init.yml, resolve_inngest_link's http_default and http_lease_expired states, and the legacy :8288 listener (#12887; key rotation #10540). Each is a re-evaluation trigger below.", "F-4: Q-3 of 2026-11-counsel-review-10479.md, the owner's own words for the 2026-11-13 acceptance, stays owner-pending on #12742 after #12742 closes. This review does not discharge it.", "F-5: N1 tracking issue for the NFR register sentence."]
re_evaluation_triggers: "Any change to sdk_url (inngest-host.tf), a private-URL app row re-created by any route, or a rollback of the adopted Cloudflare rule away from strict OR an Inngest CLI version or server-architecture change (before ledger row 6 records the new build) OR the legacy :8288 listener closing OR the born-host http literal removed from cloud-init.yml OR the http fallback states removed from resolve_inngest_link (any of these three lets the scheduler clause narrow again; all three are needed to drop it as to leg 1) OR TLS on the zot registry link (#10136, accepted to 2027-01-31) OR a merge day other than 2026-12-04 (P-1) OR first arms-length user OR EEA-out data subject OR regulated-industry user"
---

# Counsel review audit — #12742 item 7 (PR #13531)

This is the CLO-Q7 pre-merge read of PR #13531, and the v1 internal counsel-review attestation for it. Authority: the
CLO agent function (Soleur-as-tenant-zero v1). The operator keeps a veto. External counsel is reserved for the
frontmatter triggers. This output is draft material, not legal advice. It is the only file this review wrote. Any
correction would go into `clo-drafts.py` and be re-applied by `clo-check.py`, never into the target files by hand.

**Method.** The final diff (`git diff origin/main...HEAD` over `docs/`, `plugins/soleur/docs/`, `knowledge-base/legal/`,
`knowledge-base/engineering/`, `scripts/encryption-posture-ledger.json` and `apps/web-platform/lib/legal/`) was read at
word level on both surfaces. Read at HEAD `3d9efd2f20` on `origin/main` `85af3093c6` (ancestor check passed after a
fetch). The diff's sha256 is `7eebcc8f2baba093f925ff593fa05acd847e78f61849638584309b67b4b71ffa`. Each claim was
checked against these sources:

- `scripts/encryption-posture-ledger.json` `connections`, by `connection` name: 'web hosts -> zot registry
  (10.0.1.30:5000)' (zot), 'web-platform app (web hosts) -> dedicated inngest host' (leg 1), 'dedicated inngest host
  -> web-platform app sdk_url poll' (leg 2, row 6) and 'Cloudflare edge -> web hosts origin for app.soleur.ai' (row 7).
- `apps/web-platform/infra/ci-deploy.sh`, function `resolve_inngest_link`: the constants `INNGEST_LINK_HTTP_URL` and
  `INNGEST_LINK_HTTPS_URL` (`https://10.0.1.40:8443`), the states `http_default` (flag cleanly absent),
  `http_lease_expired` (a lapsed `pending:` lease), `https_flag` and `https_pending`, and `INNGEST_LINK_CA_STRICT`.
  Any other flag value, an unreadable snapshot, a mis-bound scope or a failed self-gate (`_inngest_link_selfgate`)
  fails the deploy and leaves the old container serving.
- `apps/web-platform/infra/cloud-init.yml`, the `soleur-web-platform` `docker run` at stage `docker_run`, which passes
  `-e INNGEST_BASE_URL=http://10.0.1.40:8288`.
- `apps/web-platform/infra/cloud-init-inngest.yml`, the nftables table with `counter legacy_8288`, which accepts
  `tcp dport { 8288, 8289 }` from `${web_host_private_ips}`, and the `tls-health` phone-home fields
  `legacy_8288_packets` and `tls_8443_packets`.
- `apps/web-platform/infra/inngest-bootstrap.sh`, the comment that the server "polls the PUBLIC serve URL" (commit
  `6eee3fd1b4`, PR #12876, on `main`).
- `PAST_NOTE` and `rollbackCouplingViolations` in `apps/web-platform/test/seo-config-rules.test.ts`.
- `REJECTED_ORIGIN_LOG_CAP` in `apps/web-platform/lib/auth/resolve-origin.ts`, as cited by row 6.
- `knowledge-base/legal/breach-register.md`, the 2026-11-17 row.
- `knowledge-base/legal/audits/2026-11-17-a7-leg2-owner-renewal-inngest-sdk-url-poll.md`, 'Addendum — 2026-12-03'.
- #12742 comments 7380826902, 7383483658, 7406037537, 7406150498 and 7406161806, and #13203 comment 7407002661, read
  through the GitHub API on 2026-12-04. #13535 and PRs #13479, #13531 and #13387 were read the same way.
- The CLO and CTO rows in this PR's `decision-challenges.md` (CLO-Q1 to Q9, R1 to R5).

Live state was not re-read by this review. Measurements are cited from the records named.

**Gates run by this review (read-only), 2026-12-04:**

- `clo-check.py --date 2026-12-04 --verify-applied`: ALL OK. The retired clause occurs 0 times outside past-tense
  notes on all four published files.
- `check-tc-document-sha.sh`: exit 0.
- `lint-legal-scope-block-placement.sh --base origin/main`: exit 0.
- vitest `seo-config-rules.test.ts` with `legal-doc-consistency.test.ts`: 125/125 pass.
- `[DRAFT — pending CLO/counsel review` markers: 6 in each of the four published files, the same count as `origin/main`.

The session reported the mirror-drift ratchet, `lint-legal-registers`, `lint-encryption-posture` (sweep and test),
`legal-doc-shas-guard.test.ts` and markdown lint green. This review did not re-run them. Per #7349 these gates measure
agreement between the surfaces, not truth, so the prose was read in full.

## Premises (CLO list, plan Phase 5)

| # | Premise | Checked against | Verdict |
|---|---|---|---|
| 1 | Leg 1 has been TLS 1.2+ to :8443 since 2026-10-26, against a pinned CA, and fails closed with the flag set | Leg-1 row `tls` (flip run 40333905086, 2026-10-26T13:48:55Z) and `does_not_defend` (single pinned CA; rejects CA:TRUE, a second certificate, an expired PEM). `resolve_inngest_link`: `https_flag` sets `INNGEST_LINK_CA_STRICT=1`, and any failure returns non-zero | TRUE |
| 2 | A born host's first container runs plain HTTP | `cloud-init.yml` `soleur-web-platform` `docker run`: `INNGEST_BASE_URL=http://10.0.1.40:8288`; leg-1 row names it | TRUE |
| 3 | The resolver picks http on a clean flag absence or a lapsed lease | `resolve_inngest_link`: an empty flag gives `http_default`; `pending:` at or past epoch+1800 s gives `http_lease_expired`; both map to `INNGEST_LINK_HTTP_URL`. A flag absent with the scope lines missing also gives `http_default` unless the host last ran https | TRUE |
| 4 | The legacy :8288 listener still accepts from web hosts | `cloud-init-inngest.yml`: `counter legacy_8288` and the accept on `{ 8288, 8289 }` from `${web_host_private_ips}` | TRUE |
| 5 | 12 packets on 2026-11-16, not a personal data breach | Breach register 2026-11-17 row; A7 record 'Leg-1 plaintext event' (the determination is recorded there and indexed by the breach register; this review cites it and makes none); #12887 OPEN | TRUE |
| 6 | Leg 2 has been https via Cloudflare since 2026-12-02 (inferred from configuration), and the private poll stopped after 2026-12-03T14:03Z | Row 6 `tls` ('Live since ... inferred from a configuration read'; 'Stop (measured 2026-12-03 ...)'); comments 7380826902 and 7383483658; A7 addendum (b) and (c) | TRUE, with the inference labelled in every record that states it |
| 7 | Hop 1 is measured per build. Neither the wording nor the PA-13 marker claims a build. The live host is x86 `cpx22`, and its probe lists only the public URL | Row 6 records v1.45.1 linux amd64 only. The v1.53.0 re-take (7406037537) was accepted by the CLO read 7406150498 but is not yet in the row (F-1). 7406161806: `cpx22`, `x86`, `cli_version=1.53.0-d7720d230`, `sdk_app_url=https://app.soleur.ai/api/inngest!ok` (the only entry). The PA-13 marker defers to "the builds that ledger row records as verified" (R1 option (c)). PP, DPD and DPA name no build | TRUE. The gap between the row and the live build is evidentiary and owed to #13203. It is not a published claim |
| 8 | The registry link is plain HTTP, accepted to 2027-01-31 | Zot row: `tls` none, `exception.expires_on` 2027-01-31, `tracking_issue` #10136 | TRUE |
| 9 | Hop 2 has been strict since 2026-11-07/08 | Row 7 `tls`: strict written 2026-11-07T23:43:43.865Z, first proven 23:44:39Z; published as "Since November 8, 2026 (UTC)" (ruling C1 of the 10479 review) | TRUE |
| 10 | The poll carries only an HMAC | Row 6 `does_not_defend` ("Inngest->app requests carry only an HMAC"); A7 addendum (c). The response may carry key-derived values (`event_key_hash`, a 12-character prefix of the hashed signing key), and Cloudflare sees them. They are not personal data | TRUE as to the request |
| 11 | No published sentence claims TLS for either scheduler leg | A sentence-level search of every `docs/legal/*.md` file for Inngest or scheduler sentences that also mention TLS, encryption or https, with past-tense notes stripped. The only hits are the s11 and 8.1(c) carve-outs, the Last Updated history, and a Supabase DPA link | TRUE |
| 12 | Coupling counts unchanged, and `PAST_NOTE` strips `Updated` | `PAST_NOTE` matches `*(Updated`; `seo-config-rules.test.ts` passes (rollback coupling 36/21 included) | TRUE |
| 13 | Item 9 is done | Commit `6eee3fd1b4` is on `main`; `inngest-bootstrap.sh` says "the server polls the PUBLIC serve URL" | TRUE |

## Artifact 1 — Privacy Policy Section 11 "Encryption in transit" (canonical and Eleventy mirror)

| Claim | Checked against | Verdict |
|---|---|---|
| "some of that traffic is not TLS-encrypted, and in some conditions this includes traffic between our web servers and our job scheduler" | Premises 2, 3 and 4 (leg 1), and row 6's re-created private-URL app row (leg 2) | TRUE. "In some conditions" is accurate: leg 1 is TLS in the normal state, and leg 2 is https |
| "for example from a newly created web server until our first deployment to it completes" | Premise 2. A deploy that resolves `https_flag` replaces the container. A refused deploy has not completed (N5) | TRUE |
| No TLS claim for the scheduler, and no build named | Premises 7 and 11 | TRUE. Over-disclosure is the safe side while row 6 lags the live build |
| Kept: "this notice does not say whether the other links are" and "We are evaluating TLS for those private-network links." | CLO-Q1; the zot row (premise 8) | TRUE. Keeping them avoids the removal-strengthens-a-neighbour defect (learning 2026-07-16) |
| In-section note "*(Updated 2026-12-04, ref #12742: this bullet previously read "...")*" | `origin/main` text; the quote is byte-exact | TRUE. Dated on the publish day (P-1) |
| Canonical equals mirror on the bullet | `cmp` of the two lines | TRUE |

**Verdict: accurate.**

## Artifact 2 — Data Protection Disclosure 8.1(c) (canonical and Eleventy mirror)

| Claim | Checked against | Verdict |
|---|---|---|
| The same narrowing as Artifact 1, with the cross-reference to Sections 2.3(o) and 2.3(aa) unchanged | As Artifact 1 | TRUE |
| "**FULFILLED as to the Cloudflare-to-origin connection. NOT FULFILLED as to server-to-server transport.**" unchanged | Row 7; the zot row and the leg-1 residual conditions | TRUE (CLO-Q2) |
| In-section "*(Updated 2026-12-04 ...)*" note quoting the retired clause | `origin/main` text | TRUE |
| Canonical equals mirror | `cmp` | TRUE |

**Verdict: accurate.**

## Artifact 3 — Last Updated entries (both documents; canonical body, mirror body, mirror hero)

| Claim | Checked against | Verdict |
|---|---|---|
| New leading entry "December 4, 2026"; previous entry "December 2, 2026" kept after "Previous:" | Inserted after the stable "Last Updated" anchor (`clo-check.py`); heroes read "Last Updated December 4, 2026"; `legal-doc-consistency.test.ts` date equality passes | TRUE |
| "now says that traffic between our web servers and our job scheduler is not TLS-encrypted in some conditions ...; it previously said, without naming a condition, that some of that traffic is not TLS-encrypted" | The old and new bullet text | TRUE. "Some of that traffic" is a fair paraphrase of "including some traffic between our web servers and our job scheduler" |
| PP: "Section 11 still does not claim TLS for all server-to-server traffic on our hosting provider's private network" | s11 text | TRUE |
| DPD: "The item remains NOT FULFILLED as to server-to-server transport." | 8.1(c) status | TRUE |
| "a measured change in how we operate; there is no new purpose, sub-processor, recipient or international transfer" | Leg 2's conversion was measured (premise 6). Cloudflare is already a disclosed processor (PP 5.8). No new processing | TRUE. No Art. 13 change notice is owed (CLO-Q8) |
| "Ref #12742." | CLO-Q3 house form | Conforms |
| Canonical equals mirror on both lines | `cmp` | TRUE |

**Verdict: accurate, subject to P-1.**

## Artifact 4 — DPA template (Annex TOM rows)

Both rows carry the Artifact 1 narrowing in the third person ("Jikigai's web servers", "until Jikigai's first
deployment to it completes"). The "Minimum protocol version to be verified before execution" sentence and the
Annex row's `[Draft note: reconcile with Privacy Policy Section 11 ...]` are kept word for word (CLO-Q4). Both rows are TRUE against premises 2 to 4 and 8. **Verdict:
accurate.**

## Artifact 5 — Article 30 register (six 2026-12-04 Superseded markers)

| Check | Result |
|---|---|
| Every quoted superseded phrase occurs exactly once in its own cell, before the marker | TRUE for PA-1 (two quotes), PA-2, PA-3, PA-4, PA-13 (g)(14) (three quotes) and the Cross-Cutting blockquote (two quotes), counted programmatically |
| Every live copy of the superseded scheduler sentence has a marker (#7791, #8153) | TRUE in the register. The only other copy outside the published documents and their notes is the NFR register (N1). The GDPR Policy, compliance-posture and the breach register carry none |
| Each marker is conditioned "This marker fires on the merge of PR #13531" (#8207) | TRUE, all six. No past-tense claim about the merge |
| PA-13 (i): TLS 1.2+ to :8443 since 2026-10-26; single pinned CA; fail-closed with `INNGEST_LINK_TLS` set (`resolve_inngest_link`); three plaintext conditions "code and configuration read 2026-12-04, not a wire capture" | Premises 1 to 4 | TRUE. The read is labelled as a read |
| PA-13 (i): 12 packets on 2026-11-16, breach register 2026-11-17 row, #12887 | Premise 5 | TRUE |
| PA-13 (ii): https through Cloudflare on both hops since the 2026-12-02 replace (inferred); private poll until the 2026-12-03T14:03Z archive, then measured stopped; the 2026-12-04 host's probe lists only the public URL | Premise 6; 7406161806 | TRUE (N2, N3) |
| PA-13 (ii): the certificate check "holds only for the builds that ledger row records as verified"; a CLI version change, a non-amd64 server type or a trust-store override re-opens it | Row 6 `does_not_defend`; R1 option (c) | TRUE. No per-build statement in the marker |
| PA-13 (ii): HMAC and no user content; Cloudflare sees the poll in plaintext; a re-created private-URL row restores a plain-HTTP poll on each 60 s tick | Premise 10; row 6 | TRUE |
| "Other private-network links stay as recorded, including the plain-HTTP registry pulls (accepted to 2027-01-31, #10136)" | Premise 8 | TRUE |
| Cross-Cutting: "The line 'TLS 1.2+ enforced everywhere' is still not asserted." | The 2026-10-15 marker under that line | TRUE |
| No `last_reviewed` bump | CLO-Q5 | Conforms |

**Verdict: accurate.**

## Artifact 6 — Ledger row 6 `in_transit.does_not_defend`, the replaced sentence

| Claim | Checked against | Verdict |
|---|---|---|
| Old: "The published documents over-disclose this leg ... until #12742 item 7 (CLO)." | Becomes false on merge (CLO-Q6c) | Replacing it in the same commit is correct |
| New: "No published document claims TLS for this leg" | Premise 11; `disclosed_as` stays `not-publicly-claimed` (CLO-Q6a) | TRUE (N4) |
| "... not TLS-encrypted in some conditions, which covers a re-created private-URL app row" | A private-URL poll is traffic between the scheduler and a web server | TRUE |
| The sentence does not contain "verified for Inngest" | CTO-T3 (`hop1ScopeViolations` reads the first match) | Conforms |

**Verdict: accurate.**

## Artifact 7 — `2026-11-counsel-review-10479.md` (Q-4 bracket and `addenda` entry) and the ADR-294 note

- The Q-4 bracket is conditioned "discharged on the merge of PR #13531 ... If PR #13531 closes unmerged, Q-4 stays
  open." It names this file, so this file must land in the same PR (P-4). The `addenda` pointer follows the #8207
  practice (R3 ruling). TRUE.
- ADR-294 note: both superseded quotes are greppable in the ADR (each occurs once in the source and once in the note).
  "the leg-2 acceptance ended by cure on the merge of PR #13479" matches A7 addendum (a), and #13479 merged
  2026-12-04T05:51:57Z. The note states no build and defers to row 6. It is a CTO record; no legal defect.

## R2: does #13535 satisfy the ruling

**Yes.** R2 required a separate issue, not a paragraph on #13203, for a preflight that refuses a dispatch whose
pinned Inngest version is not row 6's measured build. It is not a merge gate, and #13203 links to it. #13535 (OPEN,
filed 2026-12-04T08:36:34Z, milestone "Post-MVP / Later") covers the `inngest_host_replace` and `inngest_host` jobs
of `apply-web-platform-infra.yml` and `deploy-inngest-image.yml`. It reads row 6's verified build scope from `main`,
refuses a pinned `inngest_cli_version` outside that scope, fails closed when the row cannot be read, and is pinned by
a test row. #13203 links it in the handover comment 7407002661, which also says it is not a merge gate. Reusing it
instead of filing a duplicate is correct. The label difference (N6) is immaterial.

## Required in-PR corrections

None.

## Pre-merge conditions (not satisfied by this review)

- **P-1. Publish day.** All dated spans read 2026-12-04 / December 4, 2026. If the merge lands on any other UTC day,
  run `clo-check.py --date <merge-day> --apply` (it re-dates the four `DATE_BOUND` spans and both heroes and re-pins
  `LEGAL_DOC_SHAS`; the Art 30, ledger and 10479 markers keep 2026-12-04 per CLO-Q3). Then apply the plan's
  masked-diff rule.
- **P-2. The diff that merges is the diff read.** This review read local HEAD `3d9efd2f20`; the PR head on GitHub was
  `348b3544f1` at the time of the read. Push before merge. After any rebase (for example onto PR #13387, which edits
  the same files and both Last Updated lines), re-run `clo-check.py --apply`. A new CLO read is required unless the
  masked diff against this read's diff (sha256 above) is empty. The mask covers the `DATE_BOUND` dates, the two hero
  dates, the `Previous:` tail and the two 64-hex SHA literals. Any `SPAN COUNT` other than 1, or any `clo-drafts.py`
  change, also requires a new read (CTO ruling, decision-challenges).
- **P-3. PR body (CLO-Q9).** The body is a placeholder at the time of this read. Before merge it must carry
  `Closes #12742` with the handover URL (#13203 comment 7407002661) and #13535 beside it. It must state that item 9
  was done in commit `6eee3fd1b4` and that item 8 is superseded. It must not use a closing keyword for #10538, which
  closes only as "not planned, superseded by #12742".
- **P-4. This record ships in PR #13531,** because the 10479 Q-4 bracket cites it.

## Open conditions carried (not merge-gating)

- F-1 to F-5, as listed in the frontmatter `open_follow_ups`.
- The scheduler clause can narrow further, or be dropped as to leg 1, only after the born-host literal, the
  resolver's http states and the legacy :8288 listener are all gone. Leg 2 stays covered by "in some conditions" for
  as long as a private-URL app row can be re-created.

## `[DRAFT — pending CLO/counsel review` markers

Six in each of the four published files, the same count as `origin/main`. None sits in a span this PR touches. This
review does not discharge them.

## Decision record

**Decision:** discharge the CLO-Q7 pre-merge read for PR #13531 on the text as drafted, conditioned on P-1 to P-4.

**Rationale:** the retired clause stated, without condition, that some scheduler traffic is not TLS-encrypted. Since
leg 2 moved to https, that reads as a standing plaintext link. The new text discloses the real residuals: one example
and "some conditions" (premises 2 to 4, and a re-created private-URL app row). It claims nothing about TLS for either
scheduler leg, so it holds whichever Inngest build is live and whatever row 6's build scope says. Dropping the
scheduler from the sentence would under-disclose leg 1, and this text does not. The internal records (DPA, Art 30
markers, ledger sentence, 10479 Q-4 and ADR-294) agree with the published text. Each merge-dependent statement is
conditioned on the merge of PR #13531.

## External counsel re-review triggers

Any of the `re_evaluation_triggers` in the frontmatter re-opens this review. When the trigger is a first arms-length
user, an EEA-out data subject or a regulated-industry user, the review goes to external counsel.
