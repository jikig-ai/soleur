---
title: "Counsel review audit — #13173 / PR #13348: re-evaluation of the 2026-07 counsel-review triggers for web-2's November 2026 serving and the live git-data store"
type: counsel-review
date: 2026-12-02
issue: 13173
pr: 13348
re_evaluates: knowledge-base/legal/audits/2026-07-counsel-review-6459.md
changed_artifacts:
  - knowledge-base/legal/article-30-register.md
  - knowledge-base/legal/compliance-posture.md
  - knowledge-base/legal/breach-register.md
  - knowledge-base/legal/legitimate-interest-assessments/2026-07-07-beta-crm-lia.md
  - knowledge-base/legal/legitimate-interest-assessments/2026-06-15-outbound-email-authority-lia.md
  - docs/legal/data-protection-disclosure.md
  - plugins/soleur/docs/pages/legal/data-protection-disclosure.md
  - knowledge-base/engineering/operations/post-mortems/2026-11-18-web-2-serve-roster-key-lease-id-mismatch-postmortem.md
  - scripts/lint-legal-registers.sh
  - knowledge-base/engineering/operations/runbooks/cf-lb-a-record-gaplessness-verify.md
  - knowledge-base/engineering/operations/runbooks/git-data-luks-cutover-5274.md
  - knowledge-base/engineering/operations/runbooks/web-host-replace.md
  - knowledge-base/engineering/operations/runbooks/fresh-host-bootstrap-recovery.md
  - knowledge-base/engineering/architecture/decisions/ADR-143-active-active-web-ingress-drain-gated-host-lifecycle.md
  - knowledge-base/engineering/architecture/decisions/ADR-188-a-transient-environment-decline-is-reachable-under-ci.md
  - knowledge-base/engineering/architecture/decisions/ADR-239-git-data-serves-from-luks-at-birth.md
  - knowledge-base/engineering/architecture/decisions/ADR-263-guest-side-fresh-boot-luks-for-web-hosts.md
  - knowledge-base/engineering/architecture/diagrams/model.c4
  - knowledge-base/engineering/architecture/diagrams/model.likec4.json
status: "DRAFT — pending ship Counsel-Review CLO attestation"
disposition: "pending ship attestation"
brand_survival_threshold: single-user incident
art_4_12_determination: "No personal data breach. No Art. 33 notification, no Art. 34 communication, no breach-register row (waived in NOT_TRANSCRIBED and the breach register's Excluded records)."
external_counsel: "ADVISED NOW on four questions (Q1-Q4 below). Gates the next web-2 weight>0 serve (#12986, through #13351 and the runbook standing condition). Does NOT gate the merge of PR #13348. Engaging counsel is an operator money decision (decision row D9a)."
open_follow_ups: [13350, 13351, 13352]
re_evaluation_triggers:
  - "Every web-2 weight>0 dispatch, owner-authorized ones included. Each needs a CLO pre-dispatch re-evaluation filed first (runbook standing condition, #13351)."
  - "First non-owner user id seen on web-2 — FIRED 2026-11-18 (workspace hash 511fee92, class external, rows from 12:47 UTC). Counsel advice applies now."
  - "Any non-EU or non-Hetzner endpoint for a web host, the git-data host or the replication leg."
  - "Volume 107059048 destroyed (write a destruction record) or reattached outside hel1."
  - "First non-owner repository written to the PA-36 store — FIRED 2026-11-05 (first write 14:28:35Z, workspace hash 511fee92, class external). Counsel advice applies now."
  - "GIT_DATA_STORE_ENABLED turned off while the store holds repositories (retention question under Art. 5(1)(e) and Art. 13(2)(a))."
  - "Any request-driven row on web-2 at weight 0 found by the post-ga-overlay register sweep."
---

# Counsel review audit — #13173 / PR #13348 (web-2's November 2026 serving and the live git-data store)

> **STATUS: DRAFT.** Written by the `clo` agent on 2026-12-02 as Phase 3 of the #13173 plan.
> The ship Counsel-Review CLO-Attestation gate attests this file and appends its attestation
> below. This record limits that gate to the frontmatter fields it sets (`status`,
> `signed_off_at`, `signed_off_by`, `disposition`) and to the Attestation section; the
> re-evaluation body stays as written. This is draft material for counsel review.
> It is not legal advice.

This record re-evaluates the July audit `knowledge-base/legal/audits/2026-07-counsel-review-6459.md`.
That audit is left untouched. Its re-evaluation triggers fired twice in November 2026. Nobody
re-evaluated them at the time. This file is that re-evaluation, filed late. It also carries the
Art. 4(12) determination for the November events.

The rulings cited as D-numbers are in
`knowledge-base/project/specs/feat-one-shot-13173-web2-november-serving-register/decision-challenges.md`.
The `clo` agent made all of them on 2026-12-02. The operator was not asked a legal question.
The measurements cited as M-numbers (M1, M3, M5) are the read-only reads of 2026-12-02 in
`knowledge-base/project/plans/2026-12-02-fix-legal-web2-november-serving-register-plan.md`,
"Post-ruling measurements M1-M6".

## 1. Which 6459 trigger limbs fired

The 6459 trigger is one sentence with seven limbs.

| Limb (6459 wording, shortened) | Fired? | When | Evidence |
|---|---|---|---|
| Re-run the transfer and balancing analysis at the ADR-068 Phase-3 GA flip, when the drafted cross-host replication row becomes present tense | **FIRED** | 2026-11-05T14:08:13Z | `git-data-cutover.yml mode=flip`, run 42042079868, set `GIT_DATA_STORE_ENABLED=true`. Every precondition step passed. Startup lines read `git_data_store=enabled` on both hosts from about 14:12Z. First store write 14:28:35Z. |
| A web host key moved to a non-hel1 or non-EU data centre | Not fired | — | web-1, web-2 and the git-data host are all in `hel1`. |
| web-2 taken into the serving rotation at weight>0, or added to a Cloudflare load-balancer pool | **FIRED** | Pool member at weight 0 by 2026-11-01 (ADR-068 addendum 2026-11-01, verified live); exact join not read. Weight 1 from 2026-11-08T14:38:32Z. | Serve run 42488889045 (`weight = 1`, apply complete). |
| User personal data on web-2's `/workspaces` volume before its LUKS cutover (#6931) | Not fired | — | The volume was converted to LUKS-at-boot on 2026-10-11 (#9372), before either window. luks-monitor read 2 OK / 0 non-OK on every day of both windows (M1). |
| The replication leg activating on a basis other than Art. 6(1)(b), or adding a recipient beyond Hetzner | Not fired | — | Same basis, Hetzner only (section 4). |
| A shared git-data topology (#6570) moving bare git objects between hosts on a transport not covered by PA-2 (g)(17)-(20) | **FIRED** | 2026-11-05T14:08:13Z (same flip) | The plan did not list this limb. Pushes run over SSH on the Hetzner private network. That transport is recorded at PA-36 (g)(5) and (g)(14), not at PA-2 (g)(17)-(20). The register said so from 2026-09-21 (#7226 marker on PA-2 (g)(18)). Re-evaluated in section 4. |
| Any EEA-out transfer not covered by the disclosed DPF or SCCs | Not fired | — | No new endpoint outside the EEA. |

Two triggers fired without a re-evaluation: the store flip on 2026-11-05 (27 days before this
record) and the pooling on 2026-11-08 (24 days before it). The process gap is tracked at #13352
(rulings D11, D11a).

## 2. What web-2 served, and when

| Interval (UTC) | web-2 state | Evidence |
|---|---|---|
| 2026-11-01T04:12Z | Load balancer created, web-1 only | run 41269242088 |
| by 2026-11-01 → 2026-11-08T14:38:32Z | Pool member at weight 0 by 2026-11-01 (ADR-068 addendum 2026-11-01, verified live); exact join not read. | run 42488889045 plan |
| **2026-11-08T14:38:32Z → 2026-11-16T11:58:21Z** | **Serving at weight 1** | serve run 42488889045, drain run 43862065138 |
| 2026-11-16T11:58:21Z → 2026-11-18T12:44:04Z | Drained, weight 0. Server replaced on 2026-11-16; volume 107059048 kept. | runs 43862065138, 43862798565 |
| **2026-11-18T12:44:04Z → 2026-11-18T14:08:06Z** | **Serving at weight 1**, owner-authorized | runs 44304068922, 44320672915 |
| 2026-11-18T14:08:06Z → 16:23:52Z | Drained, weight 0 | run 44320672915 |
| 2026-11-18T16:23:52Z → read date | No load balancer. `app.soleur.ai` resolves to web-1 only. | zone moved to the Soleur Cloudflare account (ADR-329) |

No request-driven row was logged on web-2 after 2026-11-18T14:08:06Z (read 2026-12-02). Once a
pool is re-created (#12983), web-2 can take requests at weight 0 on failover (ADR-068 addendum
of 2026-11-29: "weight 0 is not a wall").

When web-2 began serving on 2026-11-08, it ran the same release image as web-1. That image was
first seen on both hosts at 2026-11-08T05:36Z and was built after PR #11304 merged on 2026-10-27.

### Data categories that reached web-2

- **Conversation content — measured.** 7 user-driven turns across 3 owner conversations in
  Serve 1 (2026-11-08T21:32Z → 2026-11-09T20:35Z). One turn by workspace 511fee92 on 2026-11-18
  reached the model (a model-cost row at 12:47:54Z).
- **Workspace files — measured.** `workspaces_populated=true` from 2026-11-09T06:01:28Z to
  2026-11-10T23:59:27Z. At least 3 replication pushes from web-2. All resolve (measured or
  inferred) to the owner's workspace. That workspace has two external members (accounts created 2026-10 and 2026-11).
  Their contributions to it, if any, were in those files.
- **Rows of the Soleur synthetic live-verify principal (ADR-064) — measured.** 4 rows in Serve 1.
- **Inbound-email metadata (third parties) — measured as received.** About 20 Resend deliveries
  failed `inngest.send` on both hosts in the same window. All 20 were processed later (M3).
  The payload is metadata only.
- **GitHub webhook payloads (contributor and bot handles) — measured as received; contents
  inferred.**
- **Request metadata, IP addresses, auth cookies — inferred.** There is no app access log.
- **Attachments — unknown.**

### Account classification (rulings D13, D22)

One minimised read-only query on 2026-12-02. Only the hash prefix, the class and the month the
account was created were recorded. No id, email or name was printed, logged or committed.

| Workspace hash prefix | Class | Account created | Seen on |
|---|---|---|---|
| 0b53517b | Owner's workspace, with two external members (accounts created 2026-10 and 2026-11) | 2026-05 | web-1, web-2, store |
| 511fee92 | External (measured). A separate identity, not an owner alias. | 2026-11 | web-1, web-2 (2026-11-18), store (first write) |
| 7bfce131 | External (measured) | 2026-11 | web-1; store (inferred) |
| 27bb07d9 | External (measured) | 2026-11 | web-1 only |
| 45323ff5 | External (measured) | 2026-11 | web-1 only |
| aaedd895 | External (measured) | 2026-10 | web-1 only |

No hash was unmatched. So there is no deleted account whose repository may remain in the store,
no Art. 17 or Art. 5(1)(e) erasure gap, and no erasure re-drive issue.

The post-mortem of 2026-11-18 said "No external users". That is wrong. Hash 511fee92 is external.
The post-mortem carries a dated correction (ruling D17). Do not cite its original sentence as
evidence.

## 3. The git-data store (PA-36) and the replication leg (PA-2)

- The flag went on at the flip, run 42042079868 (2026-11-05T14:08:13Z); the store has held data
  since the first write at 14:28:35Z, by workspace 511fee92 from web-1.
- Measured pushes: at least 6 from web-1 (2026-11-05T14:28:35Z → 2026-11-09T16:34:35Z) and at
  least 3 from web-2 (2026-11-08T21:36:26Z → 2026-11-09T20:46:52Z). The success marker is capped
  at one per 60 seconds per process, so these are lower bounds.
- The store's weekly GC counted 0 repositories on 2026-11-01, 2 on 2026-11-08 and 2026-11-15,
  and 3 on 2026-11-22 and 2026-11-29. The three are inferred to be the owner's workspace,
  511fee92 and 7bfce131.
- The git-data host was born LUKS-backed. Its last boot row (2026-10-31T07:31:03Z) reads
  `luks_mounted=yes`. No later boot row exists, so the LUKS state is inferred unchanged (M5).
- A web-1 push for 511fee92 failed on 2026-11-17, and 7bfce131 failed to configure its remote on
  2026-11-16. Each left the store copy stale. web-1 kept the data. Nothing was lost.

## 4. Re-evaluation

**Chapter V transfer, re-run of PA-36 (e) and the replication leg (rulings D1, D5a).** No change.
web-1, web-2 and the git-data host are Hetzner hosts in `hel1` under the signed Hetzner AVV.
Pushes travel over SSH on the Hetzner private network, with forced-command keys (PA-36 (g)(5))
and a pinned host key that fails closed on mismatch (PA-36 (g)(14), active since 2026-09-25).
The leg adds no recipient and makes no transfer. Art. 44 is not engaged. The load balancer is
part of Cloudflare's existing edge, under the disclosed Art. 45 (DPF) and Art. 46 (SCC) bases.

**Art. 6 lawful basis (ruling D2).** No change. User data on web-2 and in the store is processed
under Art. 6(1)(b), as on web-1. Third-party data in transit (email metadata, GitHub handles)
uses the bases web-1 already uses for the same flows.

**Art. 32 at rest (rulings D3, D3a).** Sufficient for both windows. web-2's volume was LUKS-backed
and opened on every day of both windows. #13159 does not bear on this: it went red on
2026-11-29, after both windows, and closed green on 2026-11-30.

**Residual data on volume 107059048 (ruling D3b).** The `/workspaces` root directories read
populated from 2026-11-09T06:01:28Z to 2026-11-10T23:59:27Z and empty from 2026-11-16T12:04Z.
The probe counts root directories only. Worktrees and session files were not measured. The
2026-11-16 server replace destroyed web-2's root disk and kept the volume. The mount layout was
not checked. Hetzner keeps nothing from a deleted disk beyond what its AVV provides. No erasure
is owed now: no data subject has asked, and the volume is LUKS-encrypted. Write a destruction
record if the volume is ever destroyed.

**TS-1 / T-1 items (ruling D6).** Both were OPEN while web-2 served. Their enforcement had
shipped (PR #5893), so serving while they were open was not a control failure. Both stay OPEN.

**The PA-36 (f) retention reading, the class (ii) LIA and the item-by-item PA-36 (g) re-run
(ruling D5a).** Owed now, independent of #12986. Tracked at #13350. Not re-opened here.

## 5. Art. 4(12) determination: no personal data breach

No personal data breach occurred. Nothing shows unauthorised disclosure or access, or accidental
or unlawful loss, alteration or destruction, caused by a breach of security. The events:

1. **The 511fee92 turn on web-2, 2026-11-18 (ruling D14).** The turn's readiness self-stop at
   12:47:46Z (the workspace was not present on web-2, `gitKind=absent`) did not prevent the model
   call: a model-cost row followed at 12:47:54Z. At 12:59:18Z a one-time-code verify failed, and the git-data write was denied,
   fail-closed (`indeterminate`). The census counted 5 rows for this hash from 12:47:47Z to
   12:59:19Z; the census read is one second later at each end than the event read, which changes no finding. The
   write-deny is the access control working. No dropped user message was found. So no Art. 33(5)
   documentation row is added.
2. **The 20 inbound-email deliveries of 2026-11-11 and 2026-11-12 (ruling D4a).** An Inngest
   send outage on both hosts. All 20 were processed later. Metadata only.
3. **Stale store copies (section 3).** web-1 kept the data. No loss.
4. **An owner conversation's agent resume file.** After Serve 1, web-1 logged "Persisted session
   has zero messages" for one owner conversation (`applyPrefillGuard` in
   `apps/web-platform/server/agent-prefill-guard.ts`, op `prefill-guard-empty-history`). The agent's
   resume file was written on web-2 and is host-local. The guard resets the model context for that
   conversation. The resume file is not the user's message history. This is a design property
   of host-local resume files, affecting owner data only, not a breach of security. The product
   requirement "no session or history loss across hosts" is tracked at #13351.

There is no Art. 33 notification and no Art. 34 communication. There is no breach-register row.
The waiver is recorded in both copies that `scripts/lint-legal-registers.sh` check (d) compares:
the `NOT_TRANSCRIBED` array and the breach register's `## Excluded records` table (ruling D19).

## 6. Public documents

**No retention-bullet change.** There is no retention-bullet change to the Privacy Policy or the GDPR Policy. The reason: PA-36 (g)(3), the application-layer
erasure boundary, is code-closed by PR #8442 (#8094) and #8211. The register text that still says
otherwise is tracked at #13350. The public bullets already cover the store copy: Privacy Policy
section 4.16 ("Pending-erasure record after account deletion") and GDPR Policy section 3.18
("Pending-erasure record for the repository store") say that deleting a Web Platform account
asks the repository store to remove the copy, and that a pending erasure is recorded and retried
until the store confirms. So the Privacy Policy and the GDPR Policy are unchanged.

**Data-protection disclosure (ruling D18, extended by D24).** The Hetzner processor-table row and
the Hetzner bullet of the international-transfers section each describe one serving host. Both
become host-count-agnostic in this PR. The location, recipients, sub-processors and transfers do
not change. The page's dated "Previous:" entries stay untouched (ruling D7).

## 7. External counsel

**Ruling (D9, D15, D18).** External counsel is advised now, because external accounts' data
reached web-2 (511fee92) and the store (511fee92 measured; 7bfce131 inferred). Counsel gates the next web-2
weight>0 serve (#12986). It does not gate this merge. This merge makes the record truer. Creating
a pool adds no recipient, transfer or data category: web-2 is a disclosed Hetzner `hel1` host
under the same AVV, its LUKS state is measured, and the store is live fleet-wide regardless.

The runbook standing condition (`cf-lb-a-record-gaplessness-verify.md`) holds every web-2
weight>0 dispatch, owner-authorized ones included, until (a) a CLO pre-dispatch re-evaluation is
filed as `knowledge-base/legal/audits/YYYY-MM-DD-clo-predispatch-ISSUE.md`, and (b) counsel has
answered the questions below, or the owner's decline is recorded in the frontmatter of that pre-dispatch file, never in this dated counsel review
(quoting the owner's own typed message) and in a compliance-posture Active Items row (ruling D23).

Engaging and paying counsel is an operator money decision (row D9a). Nothing in this PR waits on it.

**Questions for counsel:**

- **Q1 — Notice.** The git-data store went live on 2026-11-05 and holds copies of external users'
  repositories. Did Art. 13(3) require notice to existing users before that activation? Does the
  current wording of the Privacy Policy and the data-protection disclosure meet Art. 13(1)(e) and
  13(2)(a) for the store?
- **Q2 — Retention.** Is the store copy's retention adequately disclosed and limited under
  Art. 5(1)(e) and Art. 13(2)(a), given that the (f) backup-retention reading is still open (#13350)?
- **Q3 — Retroactive Art. 30 correction.** Is a dated, append-only correction made on 2026-12-02,
  covering 2026-11-05 to 2026-12-02, an adequate record under Art. 30 and Art. 5(2)? Does the
  27-day gap need anything further?
- **Q4 — Art. 32 for cross-tenant risk.** Are LUKS at rest, workspace-membership authorization and
  the fail-closed git-data write-deny sufficient under Art. 32 for a store and serving hosts shared
  by several tenants?

## 8. Rulings this record relies on

D1 (no Chapter V change), D2 (same Art. 6 bases), D3, D3a, D3b (Art. 32 and residual data), D4,
D4a (no breach from the email deliveries), D5, D5a (PA-2/PA-36 live since 2026-11-05; re-runs on
#13350), D6 (TS-1/T-1), D7 (cells to correct; dated "Previous:" entries untouched), D9 (counsel),
D9a (operator money row: engaging counsel), D11, D11a (the process gap, #13352), D13 (the
minimised classification read), D14 (no breach on 2026-11-18), D15 (scope; counsel gates #12986),
D17 (post-mortem correction), D18 (counsel does not gate this merge; DPD fixed now), D19 (lint
waiver), D22 (fired triggers; classification outcomes), D23 (runbook condition scope), and D24-D26
(ruled in Phase 3).

## 9. Non-blocking notes

- **N1.** PA-2 (g)(19) and (g)(20) still call the git-data plane "unborn" and assert no
  present-tense measure. The host was born on 2026-09-14. The fail-closed write-deny of
  2026-11-18 suggests a membership check is active for writes. The fetch check of (g)(19) and the
  proxied-session check of (g)(20) are unverified. Add both items to #13350's re-run (ruling D25).
- **N2.** PA-2 (g)(17) carries a 2026-09-30 marker saying the store holds no repository. It is
  dated and was true at its date. The PA-36 Status marker of 2026-12-02 governs.
- **N3.** The disclosure's Hetzner Data Processed cell says "the volume from which the serving
  host serves workspace git data". With the row now naming each serving host, "the serving host"
  reads generically. No change.

## Attestation

Pending. The ship Counsel-Review CLO-Attestation gate appends it here and sets `status`,
`signed_off_at`, `signed_off_by` and `disposition` in the frontmatter. This record does not
permit it to rewrite the re-evaluation body above.
