# Decisions: Better Stack entity in the Article 30 register (Ref #14460, PR #14783)

Exact bracket text: `knowledge-base/project/plans/2026-12-27-fix-art30-better-stack-entity-plan.md`, B1 to B6. Register
line numbers are at `f2e63bbe6a`.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| L1 PA-8 (c), line 203 | technical | Ruled by CLO agent, 2026-12-27: add bracket B1 covering the name and four stale DPA statements - the cell holds no `Better Stack, Inc.` note, and naming only some statements would imply that the rest stand |
| L2 PA-8 (d), line 206 | technical | Ruled by CLO agent, 2026-12-27: no bracket - its 2026-12-16 note already names the new entity, preserves the old name as history and points at the mapping row. The #14442 ruling sent the other mentions to one deferral issue; comment 7917878756 on #14460 is that tracker and asks for one bracket per cell, and this cell's note already does that job |
| L3 PA-8 (e), line 207 | technical | Ruled by CLO agent, 2026-12-27: add bracket B2 covering the name and "CZ" - the 2026-12-16 note supersedes the transfer conclusion but not the name |
| L4 PA-8 amendment of 2026-10-15, line 211 | technical | Ruled by CLO agent, 2026-12-27: add bracket B3 after the closing bracket on the same line - the paragraph carries no correction |
| L5 PA-31 (d), line 691 | technical | Ruled by CLO agent, 2026-12-27: add bracket B4 covering the name, "CZ" and the old cluster words - its 2026-12-16 note never says the old name is superseded. Amended at review: call `eu-fsn-3` a retained CNAME alias, as row 479 does, because `vector.toml` still ships to that hostname |
| L6 PA-36 (d), line 809 | technical | Ruled by CLO agent, 2026-12-27: add bracket B5 covering the name. Amended at review: "the vendor is", not "the recipient is" - the cell says the vendor is a recipient under PA-8 and not of this activity's personal data |
| L7 PA-39 (d), line 888 | technical | Ruled by CLO agent, 2026-12-27: add bracket B6 covering the name and "Art. 28(3) instrument not executed" - same shape as PA-42 (d) |
| L8 condition wording | technical | Ruled by CLO agent, 2026-12-27: do not write "on the merge of PR" - the entity fact has held since 2026-12-16 and does not depend on this merge |
| L9 mapping row (479) and PA-42 (d) (973) | technical | Ruled by CLO agent, 2026-12-27: leave both - already corrected, and the PA-42 sentence on other mentions stays true of #14442 |
| L10 PA-8 (g), line 209 | technical | Ruled by CLO agent, 2026-12-27: do not edit here, low-priority follow-up on #14460 - stale DPA wording but no old entity name. Line 474 joins that follow-up (added at review): it still gives the withdrawn Falkenstein locality, without the old name |
| L11 mentions outside the register | technical | Ruled by CLO agent, 2026-12-27: correct one live runbook in this PR (amended at review: the first ruling missed it), because it told readers to write the wrong name and status into legal records, and two lines of the French counsel pack (added at the second review round), because it is marked ready to send and stated the withdrawn German locality (amended at the third round: line 62 also names the Art. 28 DPA); one required follow-up (transfer memo), the low-priority ones in the table below, the rest correct as history |
| L12 notices, dates and checks | technical | Ruled by CLO agent, 2026-12-27: no notice, `TC_VERSION` bump, `last_reviewed` bump, posture row, breach entry or new check - the recipient is unchanged, and a ban on the old name would fail on correct history |

## Mentions outside the register

Searched: every tracked file, for the old name (also `s.r.o.` alone, because the name can wrap), then for the vendor name
within about 200 characters, across line breaks, of the old status (pending, not executed, #7529, DPA), the old location
(Czech, CZ, Falkenstein, Germany, intra-EU) or the old transfer basis (Chapter V, third country, EU-resident). Line
numbers are at this branch's head.

The table lists the hits that needed a ruling; it is not a list of every hit. These have no row: register lines, which
are ruled in L1 to L10; text that states only current values; `eu-fsn-3` used only as a hostname or cluster name, with no
country or city; further lines of a dated audit or attestation that already has a row, when they repeat the same old
value and the row's verdict fits them; and this PR's own plan, spec and planning-rule files.

| Location | CLO verdict |
|---|---|
| `compliance-posture.md` 26, 223 | Correct as history |
| `breach-register.md` 191, 433 | Correct as history |
| `audits/2026-08-counsel-review-7440.md` 21 | Follow-up (low): a re-evaluation trigger still reads as pending |
| `audits/2026-09-03-clo-attestation-7717-art-33-5-register.md` 230 | Correct as history |
| `audits/2026-09-counsel-review-7717.md` 310-311 (name wraps over two lines, so the grep misses it) | Correct as history |
| `audits/2026-09-04-betterstack-source-split-7772.md` 61-62, 181-192 | Follow-up (low): the transfer reasoning rests on Czech establishment, and the open items still ask for the DPA and put the Chapter V question to counsel; both were settled on 2026-12-16 and there is no forward marker |
| `audits/2026-10-15-dpia-screening-addendum-egress-audit-rollup.md` 196 | Follow-up (low): still a draft awaiting counsel |
| `audits/2026-12-15-cloudflare-factory-tia-controller-memo.md` 28 | Follow-up (required before Gate 3): records the telemetry leg as intra-EU, which PA-42 (e) contradicts |
| `audits/2026-12-counsel-review-wave-3a-1-subprocessors-legal-hub.md` 13, 16, 30, 37 | Correct as history |
| `audits/2026-12-counsel-review-wave-3a-2-gate-a-better-stack.md` 26 | Correct as history |
| `docs/legal/`: data protection disclosure 21, 212 (twice); GDPR policy 22; privacy policy 20, 578 | Correct as history: each mention is itself a correction note |
| `plugins/soleur/docs/pages/legal/`: the mirrors, 30, 221 (twice); 31; 29, 587 | Correct as history |
| `audits/2026-12-26-d7-02b-french-counsel-retention-pack.md` 62, 79 | Corrected in this PR: marked ready to send, and it stated the withdrawn German locality. Line 62 now also names the Art. 28 DPA |
| `audits/2026-08-counsel-review-7440.md` 159-160 | Follow-up (low): the transfer reasoning rests on Czech establishment |
| `audits/2026-08-counsel-review-7440.md` 166, 416, 424, 436, 452, 459 | Correct as history: dated, signed statements |
| `audits/2026-09-07-clo-attestation-7786-off-host-log-claims.md` 30 | Follow-up (low): the trigger was met on 2026-12-16 and nothing records it |
| `audits/2026-09-07-clo-attestation-7786-off-host-log-claims.md` 432; `audits/2026-09-08-clo-attestation-7500-zot-last-err-redaction.md` 263 | Correct as history: dated checks |
| `audits/2026-08-20-clo-review-7624-corpus-transfer-reconciliation.md` 235 | Correct as history: proposed text; the live DPA template is already corrected |
| `compliance-posture.md` 34, 328, 370 | Correct as history |
| `compliance-posture.md` 212 | Follow-up (low): still gives the withdrawn Falkenstein locality, like register line 474 |
| `docs/legal/`: data protection disclosure 26; GDPR policy 27; privacy policy 25; and the mirrors in `plugins/soleur/docs/pages/legal/`, 35, 36, 34 | Follow-up (low): the note of 2026-09-07 says "that instrument is not executed, so that incorporation is retracted" with no later marker; the same pages give the current status elsewhere |
| `audits/2026-08-counsel-review-7440.md` 349-353; `audits/2026-09-03-clo-attestation-7717-art-33-5-register.md` 508-509; `audits/2026-09-counsel-review-7717.md` 174-177; `audits/2026-09-07-clo-attestation-7786-off-host-log-claims.md` 449-462 | Correct as history: dated, signed statements |
| ADR-211, 359; ADR-218, 495 | Correct as history: dated 2026-10-16 |
| `apps/web-platform` | No mention of the old name. `infra/vector.toml` 955 and `infra/zot-registry.tf` 118 still call `eu-fsn-3` a Falkenstein cluster: follow-up (low), with the next edit of each file |
| `engineering/operations/runbooks/registry-clientip-rfc1918-7530.md` 54 | Corrected in this PR: a live instruction, not a record |
| `product/design/legal/wave-3a-legal-hub-and-sub-processors.pen` 507 | Leave: design mock; the published `docs/legal/sub-processors.md` row is correct |
| ADR-352, 937 | Leave: accurate record of what #14442 covered |
| `scripts/lint-encryption-posture.test.sh`, `scripts/lint-subprocessors-parity.test.sh` | Leave: test fixtures |
| `knowledge-base/project/` | Leave: archived files and dated learnings, one of which states the correction |
| `finance/cost-model.md` 104; `product/roadmap.md` 32, 375; `product/business-validation.md` 32 (old status, not the old name) | Follow-up (low): still list the DPA as outstanding |
| ADR-198, 277-278 | Follow-up (low): says "Chapter V is not engaged: both sinks are EU-resident", with no later marker |
| `audits/2026-09-counsel-review-8043.md` 43 | Correct as history: a dated approval |
| `audits/2026-08-counsel-review-7440.md` 359, 444; `audits/2026-09-03-clo-attestation-7717-art-33-5-register.md` 243; `audits/2026-09-counsel-review-7717.md` 321; `audits/2026-09-08-clo-attestation-7500-zot-last-err-redaction.md` 270-271 | Correct as history: dated, signed statements |
| ADR-260, 66-67 ("unsigned Better Stack DPA") | Leave: a dated decision |

## Review findings not taken

- Date label of "remains NOT EXECUTED (#7529)" in B1: the label is right. The nested 2026-10-15 bracket closes before the
  quote, which sits in the outer 2026-10-14 block.
- "Ten lines" in the plan: right. Nine lines carry the old name, and PA-8 (g) is the tenth line the plan relies on.
- A remark in the counsel pack that the vendor does not attest the member state: declined by the CLO agent. Row 479 says
  only that our own old locality did not come from a vendor attestation, which is a narrower claim.
- Shorter brackets, and "processor" for "recipient" in B1: upheld as written by the CLO agent.
