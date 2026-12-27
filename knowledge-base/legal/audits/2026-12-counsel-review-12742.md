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
disposition: "DISCHARGED for the merge of PR #13531, conditioned on pre-merge conditions P-1 to P-4 below. These are conditions, and this review satisfies none of them. No in-PR text correction is required. Every published, template and register claim in the diff matches the ledger rows, the code named in the Method section and the cited #12742 comments. The narrowed wording claims no TLS for either scheduler leg and names no Inngest build, so it does not depend on the v1.53.0 scope that ledger row 6 does not yet record. Not external counsel. [Amended 2026-12-04, review-panel round (L1 to L8, see 'Panel round' below): the panel found in-PR corrections, now drafted in clo-drafts.py, so 'No in-PR text correction is required' no longer holds. Under P-2 a clo-drafts.py change requires a new CLO read. That re-read, against the diff re-applied from the amended drafts, is PENDING. Until it is recorded here, this disposition does not cover the diff that will merge.] [Re-read 2026-12-04 (P-5): DISCHARGED on the re-applied diff at HEAD 47857b48fe on origin/main 6bc43458c3, Method sha256 4ed0ab94a7454f59798ccb85b8b83bd3ca5d0340e68a1ccbda800c2cd7060653. No further correction. P-5 is met. P-1 to P-4 and P-6 remain conditions. See 'P-5 re-read' below.] [Re-read 2026-12-04 (P-2, after the sync with #13544 and #13387): DISCHARGED on the diff at HEAD 2b32979fa6 on origin/main 8301f2a57f, Method sha256 f4a4f0656a0cc1777e6e61d447bbca92de010df7c282d31ba59780c332a9f5f4. No further correction. P-1, P-2 and P-4 remain conditions. See 'P-2 re-read' below.]"
tier_classification: Tier 2
non_blocking:
  - "N1 — knowledge-base/engineering/architecture/nfr-register.md, the in-transit NFR's System-Level Status, still says 'the private-network Inngest sdk_url poll between the web hosts and the job scheduler is plain HTTP and has no row here, #10538'. That sentence became stale with PR #13479 and the 2026-12-03 archive, not with this PR, and CLO-Q8 ruled the NFR register out of scope. It is an engineering register, not a legal record, and it is not published. File a tracking issue for the CTO (wg-when-an-audit-identifies-pre-existing). No open issue found on 2026-12-04."
  - "N2 — The PA-13 (g)(14) marker, limb (ii), says 'Until the 2026-12-03T14:03Z archive of the private app rows, the errored private app row also received a plain-HTTP poll'. The interval's start is anchored only by context: the limb opens 'since the 2026-12-02 inngest-host-replace', and 'also' ties the clause to it. Ledger row 6 ('from that replace') and the A7 addendum (c) ('After the 2026-12-02 replace') anchor it explicitly. The superseded 2026-11-13 statement stays in the cell as history, so nothing earlier is over-written. Left as drafted. A later edit to the cell should open the clause with 'From that replace'."
  - "N3 — The same limb says the public poll was 'first measured by the 2026-12-03T14:18:05Z probe row'. That row measured the registered app URL (sdk_app_url https://app.soleur.ai/api/inngest!ok), not a handshake. Hop 1 was measured offline on 2026-12-01 (v1.45.1) and 2026-12-04 (v1.53.0), and hop 2 is ledger row 7. Read as 'the live https URL was first measured', the clause is true. Left as drafted."
  - "N4 — The new ledger row 6 sentence says PP s11 and DPD 8.1(c) 'say only that traffic between the web servers and the job scheduler is not TLS-encrypted in some conditions'. Both sections also claim verified TLS from Cloudflare to the web servers, which is hop 2 of this leg. That claim is anchored on row 7 (disclosed_as docs/legal/privacy-policy.md:Encryption in transit), and 'only' reads as 'only, as to scheduler traffic'. True as to the leg as a whole and as to hop 1. The #13203 session edits the same cell and may add a pointer to row 7. Not legal prose. [Superseded 2026-12-04 (panel L6), as to 'Left as drafted' in effect and 'True as to the leg as a whole': 'No published document claims TLS for this leg' is false as to the leg as a whole, because PP s11 claims Cloudflare-to-origin TLS, which is hop 2 of this leg. LEDGER_NEW now scopes the opening to hop 1 and names hop 2 as the published claim anchored on row 7.]"
  - "N7 — Ledger leg-1 row ('web-platform app (web hosts) -> dedicated inngest host') `does_not_defend`, which this PR does not touch, still says 'a single pinned CA file' (the artifact is a pinned self-signed CA:FALSE certificate added through NODE_EXTRA_CA_CERTS) and 'its rotation is tracked separately, #10540' (#10540 is CLOSED; it built the rotation route). The PA-13 marker no longer repeats either phrase (L5, L7). Engineering record, not published. Route to the CTO with #13203's row edits."
  - "N8 — The plan's Appendix A no longer matches clo-drafts.py after the panel round. Under the DHH-P1 ruling, clo-drafts.py wins on drift. Regenerating Appendix A is a plan-hygiene item, not a legal one."
  - "N5 — #12742 comment 7406161806 records that every web deploy since 2026-12-04T04:24Z was refused at the inngest_link self-gate. That is the fail-closed path of premise 1. While it lasts, a newly born web host would keep the http literal past its usual window. The published condition covers that ('until our first deployment to it completes': a refused deployment has not completed). No wording change. The self-gate refusals belong to the CTO."
  - "N6 — #13535 carries type/bug where the plan specified type/chore. The label does not change R2 (see 'R2: does #13535 satisfy the ruling')."
open_follow_ups: ["F-1: #13203 owns two steps by the handover of 2026-12-04 (issue comment 7407002661). First, the web-1 'Rejected origin' read for host hetzner-178926546 from the first web-1 container start after a successful deploy (v0.420.0 or later). Then the ledger row 6 build-scope edit adding Inngest v1.53.0 linux amd64, in the shape #12742 comment 7406150498 Q2 requires and the order Q3 sets. Until that edit lands, row 6 records v1.45.1 only, while v1.53.0 has been the live build since its host booted at 2026-12-04T04:31Z and has served the leg since the server started serving at 08:09:31Z (#12742 comments 7406037537 and 7406150498). Nothing published depends on it. (Superseded 2026-12-04 (#13544), as to the second step only: the row 6 build-scope edit landed with #13544, merged 2026-12-04T14:14:20Z as 37b9a6529f, and row 6 now names v1.53.0 with v1.45.1 as the earlier build. The passage above describes row 6 at the time of the earlier reads. The first step, the web-1 Rejected origin read, is not recorded as done.)", "F-2: #13535, the dispatch-order preflight. inngest-host-replace, inngest-host and deploy-inngest-image.yml refuse a pinned Inngest build that row 6 does not record as verified. Not a merge gate.", "F-3: the leg-1 residual conditions the PA-13 marker now names: the born-host http literal in cloud-init.yml, resolve_inngest_link's http_default and http_lease_expired states, the legacy :8288 listener (#12887), and the web hosts' Inngest probes' plain-HTTP fallback (_link_env_resolve). The key-rotation route is built (#10540, closed); whether to rotate is the CTO's call under #12887. Each condition is a re-evaluation trigger below.", "F-4: Q-3 of 2026-11-counsel-review-10479.md, the owner's own words for the 2026-11-13 acceptance, is owner-pending. #12742 closes on the merge of PR #13531. From that merge, Q-3's home is #10538 (OPEN; the 2026-11-13 acceptance was posted there, comment 6846245981), which stays open until Q-3 is recorded. The 10479 record carries the matching Q-3 bracket and blockquote. If PR #13531 closes unmerged, Q-3 stays on #12742. This review does not discharge it. [Superseded 2026-12-09 (#10538), as to 'is owner-pending' and 'stays open until Q-3 is recorded': Q-3 is recorded by #10538 comment 7544706139 (CLO agent ruling 2026-12-09; see the 2026-12-09 Q-3 bracket in 2026-11-counsel-review-10479.md). #10538 may close as 'not planned, superseded by #12742' on the merge of the PR carrying this bracket. 'This review does not discharge it' stays true.]", "F-5: N1 is tracked in #13541 (OPEN)."]
re_evaluation_triggers: "Any change to sdk_url (inngest-host.tf), a private-URL app row re-created by any route, or a rollback of the adopted Cloudflare rule away from strict OR an Inngest CLI version or server-architecture change (before ledger row 6 records the new build) OR the legacy :8288 listener closing OR the born-host http literal removed from cloud-init.yml OR the http fallback states removed from resolve_inngest_link (any of these three lets the scheduler clause narrow again; all three are needed to drop it as to leg 1) OR INNGEST_LINK_TLS cleared or left absent as a standing state (inngest-link-flip.yml action=off, which redeploys on http, or the Doppler secret deleted so that the next web deploy resolves http_default): correct PP s11, DPD 8.1(c), the DPA template and the PA-13 markers the same day OR TLS on the zot registry link (#10136, accepted to 2027-01-31) OR a merge day other than 2026-12-04 whose P-2 masked diff is not empty OR first arms-length user OR EEA-out data subject OR regulated-industry user"
---

# Counsel review audit — #12742 item 7 (PR #13531)

This is the CLO-Q7 pre-merge read of PR #13531, and the v1 internal counsel-review attestation for it. Authority: the
CLO agent function (Soleur-as-tenant-zero v1). The operator keeps a veto. External counsel is reserved for the
frontmatter triggers. This output is draft material, not legal advice. It is the only file this review wrote. Any
correction would go into `clo-drafts.py` and be re-applied by `clo-check.py`, never into the target files by hand.

**Method.** The final diff (`git diff origin/main...HEAD` over `docs/`, `plugins/soleur/docs/`, `knowledge-base/legal/`,
`knowledge-base/engineering/`, `scripts/encryption-posture-ledger.json` and `apps/web-platform/lib/legal/`) was read at
word level on both surfaces. Read at HEAD `3d9efd2f20` on `origin/main` `85af3093c6` (ancestor check passed after a
fetch). The diff's sha256 is `7eebcc8f2baba093f925ff593fa05acd847e78f61849638584309b67b4b71ffa`. The exact command,
which excludes this record so that it does not hash itself (at `3d9efd2f20` the record was not yet in the diff), is:

```bash
git diff origin/main...HEAD -- docs/ plugins/soleur/docs/ knowledge-base/legal/ knowledge-base/engineering/ scripts/encryption-posture-ledger.json apps/web-platform/lib/legal/ ':!knowledge-base/legal/audits/2026-12-counsel-review-12742.md' | sha256sum
```

Each claim was checked against these sources:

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
- `[DRAFT — pending CLO/counsel review` markers (`grep -o ... | wc -l`): 6 in each Privacy Policy file and 7 in each
  Data Protection Disclosure file (on 6 lines), the same counts as `origin/main`.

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
| 8 | The registry link is plain HTTP, accepted to 2027-01-31 | Zot row: `tls` none, `exception.expires_on` 2027-01-31, `tracking_issue` #10136 | TRUE *(Superseded 2026-12-18 (#12867), as to "accepted to 2027-01-31": TRUE against the ledger fields checked, not against the acceptance's own terms. Its void "a server beyond the five attached to 10.0.1.0/24" fired on 2026-11-28, when soleur-bastion (10.0.1.70) joined the network, six days before this review was signed; that fact was not before the CLO agent. "Plain HTTP" stands. No verdict, disposition or approved wording rested on the acceptance: the kept sentences claim no TLS for the private-network links and say TLS is being evaluated, which remains true. New acceptance or TLS cure: #14368. See the 2026-12-18 addendum to knowledge-base/legal/audits/2026-11-05-zot-private-network-accepted-risk-10136.md.)* |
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

## Artifact 5 — Article 30 register (thirteen 2026-12-04 Superseded markers, as drafted after the panel round)

*(Corrected 2026-12-04, panel L1: this heading read "six 2026-12-04 Superseded markers". The first read missed the
seven 2026-10-15 `[Added ... crosses the plain-HTTP hop described at PA-13 (g)(14) ...]` notes, in PA-3, PA-17, PA-16,
PA-21, PA-22, PA-27 and PA-29. Each is a live copy of the superseded characterisation of the hop, so R4 ("a marker
under every copy") required a marker under each. The drafts now add seven, one per cell, from `HOP_HEAD`/`HOP_TAIL`.)*

| Check | Result |
|---|---|
| Every quoted superseded phrase occurs exactly once in its own cell, before the marker | As drafted (in-memory apply from `origin/main` `85af3093c6`, counted programmatically on the text before each marker): TRUE for PA-1 (two quotes), PA-2, PA-3 (the 2026-11-13 quote and the Stripe-note quote), PA-4, PA-13 (g)(14) (three quotes), PA-16, PA-17, PA-21, PA-22 (two quotes, including "a forwarded copy of the original event plus the error message also crosses it"), PA-27, PA-29 and the Cross-Cutting blockquote (two quotes). Each hop-note marker quotes its own cell's wording ("cross" in PA-17, "for manual runs, the run event" in PA-29). To be re-confirmed on the applied diff |
| Every live copy of the superseded scheduler sentence has a marker (#7791, #8153) | As drafted: TRUE in the register, 13 markers. After the in-memory apply, no `plain-HTTP hop described at PA-13` note is left without a 2026-12-04 marker. The only other copy outside the published documents and their notes is the NFR register (N1, #13541). The GDPR Policy, compliance-posture and the breach register carry none. *(Corrected 2026-12-04, panel L1: this cell read "TRUE in the register" for six markers; that verdict was false.)* |
| Each marker is conditioned "This marker fires on the merge of PR #13531" (#8207) | TRUE, all thirteen as drafted. No past-tense claim about the merge |
| The pointer markers (PA-1 to PA-4, the seven hop notes, Cross-Cutting) make no TLS claim of their own | As drafted: each says only that the link "is not TLS-encrypted in some conditions" and defers "those conditions, where and for which builds it is TLS-encrypted, and the measurements" to PA-13 (g)(14). *(Panel L2: the first drafts said the link "is TLS-encrypted in the normal state", a summary written in parallel to PA-13's limbs, unscoped to build and inconsistent with CLO-Q1 in a record producible under Art. 30(4). Corrected in `M_PA1`, `M_PA234`, `M_CC`, the hop-note template and the `M_PA13` opener.)* |
| PA-13 (i): TLS 1.2+ to :8443 since 2026-10-26; a pinned self-signed certificate (CA:FALSE, SAN IP:10.0.1.40) that `NODE_EXTRA_CA_CERTS` adds to Node's default trust store; fail-closed with `INNGEST_LINK_TLS` set (`resolve_inngest_link`); four plaintext conditions "code and configuration read 2026-12-04, not a wire capture" | Premises 1 to 4; `inngest-tls.tf` header (one self-signed leaf, `is_ca_certificate = false`, the only SAN the private IP); `_link_env_resolve` in `inngest-registry-probe.sh` and `inngest-doublefire-probe.sh` (missing or invalid `inngest-link.env` gives `http://10.0.1.40:8288`; the probes' curl carries only `Content-Type`; the queries select functions, or run id, function id, status and times); `hashSigningKey` and the `Authorization: Bearer` header in `apps/web-platform/lib/inngest/list-runs.ts` | As drafted: TRUE. The read is labelled as a read. *(Panel L5: the first draft said "a single pinned CA", "three conditions" and "the signing key"; it omitted the probe fallback and did not say the bearer is the hashed key.)* |
| PA-13 (i): clearing `INNGEST_LINK_TLS` as a standing state makes plain HTTP the normal state and corrects this marker, PP s11, DPD 8.1(c) and the DPA template the same day | `inngest-link-flip.yml` input `action` ("off = remove the flag and redeploy on http"); `resolve_inngest_link` `http_default`. Same form as the existing same-day duty in the PA-13 2026-11-13 marker | As drafted: conforms (panel L3) |
| PA-13 (i): 12 packets on 2026-11-16, breach register 2026-11-17 row, #12887 | Premise 5 | TRUE |
| PA-13 (ii): https through Cloudflare on both hops since the 2026-12-02 replace (inferred); private poll until the 2026-12-03T14:03Z archive, then measured stopped; the 2026-12-04 host's probe lists only the public URL | Premise 6; 7406161806 | TRUE (N2, N3) |
| PA-13 (ii): the certificate check "holds only for the builds that ledger row records as verified"; a CLI version change, a non-amd64 server type or a trust-store override re-opens it | Row 6 `does_not_defend`; R1 option (c) | TRUE. No per-build statement in the marker |
| PA-13 (ii): HMAC and no user content; Cloudflare sees the poll in plaintext; a re-created private-URL row restores a plain-HTTP poll on each 60 s tick | Premise 10; row 6 | TRUE |
| "Other private-network links stay as recorded, including the plain-HTTP registry pulls (accepted to 2027-01-31, #10136)" | Premise 8 | TRUE *(Superseded 2026-12-18 (#12867), as to "accepted to 2027-01-31, #10136": the premise 8 note applies. Both register copies, at Processing Activity 13 (g)(14) and in the Cross-Cutting encryption-in-transit block, carry their own 2026-12-18 markers.)* |
| Cross-Cutting: "The line 'TLS 1.2+ enforced everywhere' is still not asserted." | The 2026-10-15 marker under that line | TRUE |
| No `last_reviewed` bump | CLO-Q5 | Conforms |

**Verdict: accurate as drafted after the panel round; to be re-confirmed on the applied diff (P-5).** *(Re-read
2026-12-04: confirmed on the applied diff at HEAD `47857b48fe`.)*

## Artifact 6 — Ledger row 6 `in_transit.does_not_defend`, the replaced sentence

| Claim | Checked against | Verdict |
|---|---|---|
| Old: "The published documents over-disclose this leg ... until #12742 item 7 (CLO)." | Becomes false on merge (CLO-Q6c) | Replacing it in the same commit is correct |
| New (as drafted after the panel round): "No published document claims TLS for this leg's hop 1 (the dedicated inngest host to the Cloudflare edge); hop 2 is the published Cloudflare-to-origin claim, anchored on the 'Cloudflare edge -> web hosts origin' row. As to scheduler traffic, ..." | Premise 11; row 7 `disclosed_as` `docs/legal/privacy-policy.md:Encryption in transit`; row 6 `disclosed_as` stays `not-publicly-claimed` (CLO-Q6a) | TRUE as drafted. *(Corrected 2026-12-04, panel L6: the first draft opened "No published document claims TLS for this leg", which is false as to hop 2; this cell read "TRUE (N4)".)* |
| "... not TLS-encrypted in some conditions, which covers a re-created private-URL app row" | A private-URL poll is traffic between the scheduler and a web server | TRUE |
| The sentence does not contain "verified for Inngest" | CTO-T3 (`hop1ScopeViolations` reads the first match) | Conforms |

**Verdict: accurate as drafted after the panel round (L6); to be re-confirmed on the applied diff (P-5).** *(Re-read
2026-12-04: confirmed on the applied diff at HEAD `47857b48fe`.)*

## Artifact 7 — `2026-11-counsel-review-10479.md` (Q-4 bracket and `addenda` entry) and the ADR-294 note

- The Q-4 bracket is conditioned "discharged on the merge of PR #13531 ... If PR #13531 closes unmerged, Q-4 stays
  open." It names this file, so this file must land in the same PR (P-4). The `addenda` pointer follows the #8207
  practice (R3 ruling). TRUE.
- As drafted after the panel round (L8, L7): a body blockquote under the Q-1 blockquote that follows "Q-1 to Q-6, as
  listed in the frontmatter `open_follow_ups`" supersedes, as to Q-4, both that line and "Q-2 to Q-6 stay open as
  written", on the same merge condition. It continues the existing blockquote rather than starting a new one, so
  that it does not leave a blank line between two blockquotes. Q-3 gets a frontmatter bracket and a body blockquote
  under "Q-3 in particular: ... go on #12742". Both move Q-3 to #10538 on the merge of PR #13531, which closes
  #12742, and keep it on #12742 if the PR closes unmerged. The `addenda` entry now points at both. In-memory apply:
  the frontmatter parses as YAML (6 `open_follow_ups`, 3 `addenda`).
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

None at the first read. *(Superseded 2026-12-04, panel round: the corrections below are required. The first six are
drafted in `clo-drafts.py`, and they reach the target files only through `clo-check.py --apply`.)*

1. L1: seven hop-note markers (`M_HOP_PA3`, `M_HOP_PA17`, `M_HOP_SPAWN` twice, `M_HOP_PA22`, `M_HOP_PA27`,
   `M_HOP_PA29`, built from `HOP_HEAD`/`HOP_TAIL`).
2. L2: no TLS claim in any pointer marker (`M_PA1`, `M_PA234`, `M_CC`, the hop-note template), and the `M_PA13`
   opener now derives from limbs (i) and (ii).
3. L3: the same-day correction duty on clearing `INNGEST_LINK_TLS` (`M_PA13`), mirrored in `re_evaluation_triggers`.
4. L5: `M_PA13` limb (i): the pinned self-signed certificate, the hashed signing key, and the fourth condition (the
   probe fallback).
5. L6: `LEDGER_NEW` opening scoped to hop 1.
6. L7 and L8: `CR_Q4_BODY_*`, `CR_Q3_*`, `CR_Q3_BODY_*` and the amended `CR_ADD_NEW` in the 10479 record.
7. L3 (not a drafted span; outside the hashed scope): the `action` input description of
   `.github/workflows/inngest-link-flip.yml` gains the duty. The operator makes this one-line edit.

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
  change, also requires a new read (CTO ruling, decision-challenges). *(Amended 2026-12-04, P-5 re-read: from that
  re-read on, "this read's diff" means the diff at HEAD `47857b48fe` on `origin/main` `6bc43458c3`, sha256
  `4ed0ab94a7454f59798ccb85b8b83bd3ca5d0340e68a1ccbda800c2cd7060653` by the Method command. The PR head on GitHub was
  `47857b48fe` at the time of the re-read.)* *(Amended 2026-12-04, P-2 re-read: from that re-read on, "this read's
  diff" means the diff at HEAD `2b32979fa6` on `origin/main` `8301f2a57f`, sha256
  `f4a4f0656a0cc1777e6e61d447bbca92de010df7c282d31ba59780c332a9f5f4` by the Method command.)*
- **P-3. PR body (CLO-Q9).** The body is a placeholder at the time of this read. Before merge it must carry
  `Closes #12742` with the handover URL (#13203 comment 7407002661) and #13535 beside it. It must state that item 9
  was done in commit `6eee3fd1b4` and that item 8 is superseded. It must not use a closing keyword for #10538, which
  closes only as "not planned, superseded by #12742".
- **P-4. This record ships in PR #13531,** because the 10479 Q-4 bracket cites it.
- **P-5. The CLO re-read of the re-applied diff is recorded here** (panel round). It follows the operator's
  `clo-check.py --date <merge-day> --apply` from the amended drafts and the operator's `--verify-applied`. The
  re-read records the new diff sha256, using the command in Method, and the new HEAD. P-2's masked-diff exemption
  does not apply to this round, because `clo-drafts.py` changed. **MET 2026-12-04** by the 'P-5 re-read' section
  below.
- **P-6. #10538 is told that it holds Q-3** (panel L7). Before merge, a comment on #10538 records that, from the
  merge of PR #13531, it is the home of Q-3 of the 10479 review and is not to be closed until Q-3 is recorded. It
  cites this record and the 10479 Q-3 bracket. P-3's ban on a closing keyword for #10538 stands.

## Open conditions carried (not merge-gating)

- F-1 to F-5, as listed in the frontmatter `open_follow_ups`.
- The scheduler clause can narrow further, or be dropped as to leg 1, only after the born-host literal, the
  resolver's http states and the legacy :8288 listener are all gone. Leg 2 stays covered by "in some conditions" for
  as long as a private-URL app row can be re-created.

## `[DRAFT — pending CLO/counsel review` markers

Six in each Privacy Policy file and seven in each Data Protection Disclosure file (two share one line), the same counts
as `origin/main`. *(Corrected 2026-12-04, panel L7: this line read "Six in each of the four published files"; the DPD
count was taken per line, not per occurrence.)* None sits in a span this PR touches. This
review does not discharge them.

## Decision record

**Decision:** discharge the CLO-Q7 pre-merge read for PR #13531 on the text as drafted, conditioned on P-1 to P-4.
*(Amended 2026-12-04, panel round: conditioned on P-1 to P-6. The discharge covers the amended drafts and is not
effective for the merging diff until the P-5 re-read is recorded.)* *(Re-read 2026-12-04: recorded. DISCHARGED on the
diff at HEAD `47857b48fe`, conditioned on P-1 to P-4 and P-6.)* *(P-2 re-read 2026-12-04: DISCHARGED on the diff at
HEAD `2b32979fa6`, sha256 `f4a4f065…`, after the sync with #13544 and #13387; conditioned on P-1, P-2 and P-4.)*

**Rationale:** the retired clause stated, without condition, that some scheduler traffic is not TLS-encrypted. Since
leg 2 moved to https, that reads as a standing plaintext link. The new text discloses the real residuals: one example
and "some conditions" (premises 2 to 4, and a re-created private-URL app row). It claims nothing about TLS for either
scheduler leg, so it holds whichever Inngest build is live and whatever row 6's build scope says. Dropping the
scheduler from the sentence would under-disclose leg 1, and this text does not. The internal records (DPA, Art 30
markers, ledger sentence, 10479 Q-4 and ADR-294) agree with the published text. Each merge-dependent statement is
conditioned on the merge of PR #13531.

## Panel round — 2026-12-04 (rulings on the review panel's legal findings L1 to L8)

Ruled by the CLO agent at about 10:05Z on 2026-12-04, on `origin/main` `85af3093c6` and HEAD `3aa4f5836f`. The merge
day stays 2026-12-04. `clo-check.py --date 2026-12-04` (dry run) printed ALL OK on the amended drafts. **A re-read
against the diff re-applied from these drafts is pending (P-5).** The verdicts above marked "as drafted" describe
the drafts as checked in memory. They do not describe the applied files. *(Superseded 2026-12-04, as to "is
pending (P-5)" and "They do not describe the applied files": the P-5 re-read below found the applied files byte-equal
to these drafts, so the "as drafted" verdicts now describe the applied files at HEAD `47857b48fe`.)*

| Item | Ruling | Reason |
|---|---|---|
| L1 | Uphold | R4 requires a marker under every copy, and the seven 2026-10-15 hop notes are copies. The first read's "every live copy ... TRUE" was false. |
| L2 | Amend (adopted, with "those conditions" kept) | An unscoped TLS claim in a record producible under Art. 30(4) contradicts CLO-Q1, and it was a summary written in parallel to PA-13's limbs. The M_PA13 opener changed with it. |
| L3 | Uphold (trigger, M_PA13 duty and the workflow description) | With the flag cleared, plain HTTP becomes the normal state, so "in some conditions" would understate it. The only signal is an unrouted Sentry warning (#10556). |
| L4 | Amend (reworded, not deleted) | Re-dating with an empty masked diff needs no new read (CTO row 34; P-2). The reword keeps the trigger for a re-dated diff whose masked diff is not empty. |
| L5 | Uphold | Verified against `inngest-tls.tf`, `list-runs.ts` (`hashSigningKey`) and `_link_env_resolve` in both probe scripts. The doublefire probe's fallback is included. |
| L6 | Uphold | PP s11's Cloudflare-to-origin claim is hop 2 of this leg. The new opening does not contain "verified for Inngest". |
| L7 | Uphold (all six) | Each was verified: the `grep -o` counts, comments 7406037537 and 7406150498, #13541 OPEN, #10540 CLOSED, #10538 OPEN and the PR body's "#10538 is not closed by this PR". Extended to the 10479 record's own Q-3 home (P-6). |
| L8 | Uphold | A marker under every copy applies to the record's body as well as to its frontmatter. |

Premise 1's "against a pinned CA" quotes the leg-1 ledger row. Read it as the pinned self-signed certificate (N7).

## P-5 re-read — 2026-12-04 (CLO agent, on the re-applied diff)

**Disposition: DISCHARGED.** No correction is required, and `clo-drafts.py` is unchanged by this re-read.

Read at HEAD `47857b48fe`, which is also the PR head on GitHub (PR #13531 OPEN, draft). `origin/main` is `6bc43458c3`,
and the ancestor check passed after a fetch. The Method command gives sha256
`4ed0ab94a7454f59798ccb85b8b83bd3ca5d0340e68a1ccbda800c2cd7060653`, which matches the coordinator's figure.

| Check | Result |
|---|---|
| `origin/main` movement `85af3093c6..6bc43458c3` inside the hashed scope | None (empty `--stat`). The rebase brought in nothing that the legal text depends on |
| Hashed-scope delta from the first read's HEAD (`3d9efd2f20`) to `47857b48fe`, this record excluded | Four files: the Art 30 register (12 lines), the 10479 record, the ledger (one line) and the ADR-294 note. The published documents, the DPA template and both `LEGAL_DOC_SHAS` pins are unchanged since the first read |
| Every target regenerated in memory from `origin/main` with the committed `clo-drafts.py` (HERO rewrite at December 4, 2026), compared with `HEAD` | Byte-equal for all eight files: PP and DPD on both surfaces, the DPA template, the Art 30 register, the ledger and the 10479 record. Both SHA pins equal the regenerated files' sha256. The working-tree `clo-drafts.py` equals `HEAD`'s |
| `clo-check.py --date 2026-12-04 --verify-applied` (hardened version, re-run by this review) | ALL OK. The retired clause occurs 0 times outside past-tense notes on all four published files |
| Art 30: 13 markers dated 2026-12-04, one quote per cell, all before the marker; no unmarked `plain-HTTP hop described at PA-13` note | TRUE on the applied file. "normal state" occurs once among the 2026-12-04 markers, in the intended flag-clear duty in PA-13 (i) |
| Ledger row 6: the new opening (hop 1 / hop 2) | Applied as drafted. It does not contain "verified for Inngest"; the hop-1 scope sentence ("verified for Inngest v1.45.1 linux amd64 only") and its v1.53.0 tracker (#13203) are untouched. *(Superseded 2026-12-04 (#13544): this describes row 6 before #13544 merged at 37b9a6529f; row 6 now names v1.53.0, with v1.45.1 as the earlier build. See the P-2 re-read below.)* |
| 10479 record: the Q-4 body blockquote, the Q-3 bracket and blockquote, the amended `addenda` entry | Applied as drafted, each conditioned on the merge of PR #13531 |
| ADR-294 note (commit `9f1171ed67`; inside the hashed scope) | Confirmed. "Leg 2 no longer travels as plain HTTP while no private-URL app row exists" is true today (premise 6; 7406161806). "The errored private app row was still polled in plain HTTP on each 60 s tick until its 2026-12-03T14:03Z archive" anchors its start through "Since the 2026-12-02 `inngest-host-replace` ... still". This is the N2 pattern, and it matches row 6's "from that replace ... until the 2026-12-03T14:03Z archive". The note leaves to row 6 the label that the start is inferred from the stored row, and it names row 6 as the authoritative record. "A private-URL app row re-created later would bring that poll back" matches row 6. Both superseded quotes stay greppable. No legal defect |
| `.github/workflows/inngest-link-flip.yml` `action` description (outside the hashed scope) | Carries the L3 text byte for byte |
| Gates reported by the coordinator, not re-run here except `--verify-applied`: `check-tc-document-sha`, `lint-encryption-posture --repo-sweep` and its test (139/139), `lint-legal-registers`, the mirror-drift baseline, markdownlint on the three legal files, and vitest 131/131 | Accepted. Per #7349 they measure agreement, not truth, so the prose was read as set out above |

`clo-check.py` hardening (date normalisation, the `DATE_BOUND` sentinel, and the check that a replaced old span does
not survive) changes how the drafts are applied and verified, not what they say. It does not change this ruling.

**Remaining pre-merge conditions:** P-1 (merge on 2026-12-04 UTC, or re-date under P-1 and P-2 against the new
baseline above), P-2 (the merging diff is this diff), P-3 (PR body), P-4 (this record ships in PR #13531) and P-6
(the #10538 Q-3 comment, which the coordinator owns). P-5 is met.

## P-2 re-read — 2026-12-04 (CLO agent, after the sync with #13544 and #13387)

**Disposition: DISCHARGED.** This is an agent ruling, not counsel advice. No correction is required, and
`clo-drafts.py` is unchanged: it was only renamed into `specs/archive/`, and its sha256 is `14de5916…` on both sides.

#13544 merged at `37b9a6529f` and #13387 merged at `8301f2a57f`, both ahead of this PR. Both conflicted with it, so
auto-merge was disarmed. The branch merged `origin/main` `8301f2a57f`, with the six conflicted files resolved to
main's side. It then re-ran `clo-check.py --date 2026-12-04 --apply`: 29 span edits and 2 SHA pins, rebuilt from that
main. The dry run found every span exactly once (no CTO-T3 drift), and `--verify-applied` printed ALL OK. Read at
HEAD `2b32979fa6`, which is also the PR head on GitHub. The Method command gives sha256
`f4a4f0656a0cc1777e6e61d447bbca92de010df7c282d31ba59780c332a9f5f4`, recomputed by this review.

| Check | Result |
|---|---|
| Ledger row 6 `does_not_defend` on top of #13544 | Our span replaces only the trailing over-disclosure sentence. #13544's v1.53.0 scope, its #13535 sentence, the names-only Doppler listing and the `/etc/default/inngest-server` gap are kept byte for byte. "No published document claims TLS for this leg's hop 1" is still true, and the span names no build. The JSON parses |
| Last Updated chain, all four files | Our entry, then ` Previous: `, then main's whole Last Updated body unchanged: #13387's December 4 entry, then December 2. Nothing is lost or combined (R5). Canonical equals mirror. Both mirror heroes already read December 4, 2026 on main, so their hunks dropped out. The pins match the HEAD files: PP `53fa65d3…`, DPD `7b849d49…` |
| #13387 text next to our spans | The s11 "Encryption in transit" bullet and 8.1(c) are byte-identical between the two diffs. The neighbouring #13387 text is about storage at rest and makes no in-transit claim. Its cross-host erasure runs through a Supabase ledger and `workspace-tree-erasure-reconciler.ts` in-process on each web host, so it adds no new private link and nothing on the scheduler link |
| Scope against the P-5 read | Same file set. The only differences are the two SHA pin pairs, the four Last Updated lines (their old side is now #13387's entry), the dropped mirror hero hunks and the row-6 line (its base is now #13544's text) |
| Gates (coordinator) | `lint-legal-registers`, the mirror-drift baseline, `lint-encryption-posture --repo-sweep` (PASS), `check-tc-document-sha`, vitest legal suites 131/131 |

Two December 4, 2026 entries now sit back to back, and both mention Section 11. #13387's is about storage at rest
and ours is about traffic in transit. Each names its subject, so this is correct under R5.

**Remaining pre-merge conditions:** P-1 (merge on 2026-12-04 UTC), P-2 (the merging diff is this diff; any further
main movement into these files needs a re-apply and a new read unless the masked diff against this baseline is empty)
and P-4 (this record ships in PR #13531). P-3 and P-6 are met.

## External counsel re-review triggers

Any of the `re_evaluation_triggers` in the frontmatter re-opens this review. When the trigger is a first arms-length
user, an EEA-out data subject or a regulated-industry user, the review goes to external counsel.
