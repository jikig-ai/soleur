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
  - docs/legal/privacy-policy.md
  - docs/legal/gdpr-policy.md
  - docs/legal/data-protection-disclosure.md
  - plugins/soleur/docs/pages/legal/privacy-policy.md
  - plugins/soleur/docs/pages/legal/gdpr-policy.md
  - plugins/soleur/docs/pages/legal/data-protection-disclosure.md
  - apps/web-platform/lib/legal/legal-doc-shas.ts
  - knowledge-base/engineering/operations/post-mortems/2026-11-18-web-2-serve-roster-key-lease-id-mismatch-postmortem.md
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
status: "SIGNED-OFF (CLO-agent-attested, Soleur-as-tenant-zero v1; takes effect on the merge of PR #13348)"
signed_off_at: 2026-12-02
signed_off_by: "soleur:legal:clo agent (ship Counsel-Review gate)"
disposition: "DISCHARGED — public text verified against code (working copy on unencrypted root disk qualified, deletion at redeploy not an overwrite; repository store and its LUKS volume named; self-serve export qualified in Privacy §8.1, DPD §5.3(a) and GDPR §5.3, missing or older copy; DPD §10.3(b) cross-host deletion qualified); open conditions: counsel Q1-Q4 + PA-36 (f)/(g)/(h) record re-run #13350, web-2 pre-dispatch conditions #13351, trigger event binding #13352, cross-host deletion #13364 (blocks #12986), WORKTREE_ROOT onto LUKS #13365, export completeness #13366"
brand_survival_threshold: single-user incident
art_4_12_determination: "No personal-data breach. Art. 32 disclosure-accuracy gap (ruling D27) and Art. 30 record inaccuracy. No Art. 33 notification, no Art. 34 communication. Indexed in the breach register's Index of determinations, row dated 2026-12-02 (ruling D30)."
external_counsel: "NOT ADVISED NOW; advised before the first arms-length account's data reaches web-2 or the store (CPO/CLO re-ruling, #12983, 2026-12-02; ruling D31). Q1-Q4 stay drafted, tracked on #13350, not gated on web-2, no date. Engaging counsel is an operator money decision (decision row D9a)."
open_follow_ups: [13350, 13351, 13352, 13364, 13365, 13366]
re_evaluation_triggers:
  - "Every web-2 weight>0 dispatch, owner-authorized ones included. Each needs a CLO pre-dispatch re-evaluation filed first (runbook standing condition, #13351)."
  - "First arms-length account's data on web-2 — NOT FIRED (read 2026-12-02: no arms-length account; 511fee92 is an owner-controlled alias; #12983 re-ruling, comment 7342716040). Counsel is advised before it fires."
  - "Any non-EU or non-Hetzner endpoint for a web host, the git-data host or the replication leg."
  - "Volume 107059048 destroyed (write a destruction record) or reattached outside hel1."
  - "First arms-length account's repository in the store — NOT FIRED (same read). Counsel is advised before it fires."
  - "GIT_DATA_STORE_ENABLED turned off while the store holds repositories (retention question under Art. 5(1)(e) and Art. 13(2)(a))."
  - "Any request-driven row on web-2 while its pool weight is 0. A row on account delete, repo disconnect, sign-in callback or /api/workspace: disable the load balancer, then CLO and CTO rulings. Any other row: CLO re-evaluation, plus the D28 redeploy cure if that workspace is later deleted. Bound as an alert on #13352; until then a scheduled automated query (ruling D32)."
  - "Any account deletion while a web host other than the one that runs it holds, or may hold, a working copy of that workspace. Interim cure: redeploy that host; no SSH (ruling D28, #13364)."
  - "Any prd account not classified owner, alias or team member (#12983 re-ruling, comment 7342716040)."
addendum_2026_12_07: "PR #13664 (docs PR-A; conditioned on merge): Finding B (D28) / #13364 discharged; DPD §10.3(b) L2 + #13311 7-location claim sweep; CPO C3 dialog & T&C §14.1b confirmed; #13350, #13351, #13352, #13365, #13366, #13388, #13389, #13390, #13418, #13419, #13453 stay open."
addendum_2026_12_07_pr_b: "PR #13678 (docs PR-B; conditioned on merge): #13366 (PA-36 (h) / D33 / D37 DSAR export completeness) & #13390 (0-population re-offer) discharged; CLO L4 + 2026-12-06 Art. 12(3) sentence across all 6 copies + sibling sweep; CTO failed-email Sentry mirror; #13350, #13351, #13352, #13365, #13388, #13389, #13418, #13419, #13453 stay open."
addendum_2026_12_08_pr_c: "PR #13704 (docs PR-C; conditioned on merge): Finding A (D27 / D38 / CLO L3 / L7) & #13365 discharged; 2026-12-counsel-review-13311.md trigger #3 discharged (external-counsel trigger #1 stays OPEN/armed); PR-3a (#13677) + PR-3b (#13701, 8971711fe3, run 47941271063) verified live on both web-1 & web-2; Hetzner snapshots=0/backups=0 read & inflight-checkpoint.ts local-only CLO Art. 4(12)/33/34 no-breach determination recorded; web_host.container_writable_layer converted to mechanism:luks via bind_mounted_onto (R-PR3C-LEDGER-LUKS, live_coverage_floor=4); FINDING_ISSUES=(13364 13365) now both CLOSED; #13350, #13351, #13352, #13388, #13389, #13418, #13419, #13453 stay open."
addendum_2026_12_09_13388: "Step 3 CLO destruction note (#13388, #13844; Ref #13821, #12986; conditioned on merge): operator-authorized Doppler soleur/prd flip WORKSPACE_TREE_ORPHAN_SWEEP_REAP=true + redeploy (run 48384052986, v0.429.2 -> v0.429.3 build a90e84a585) verified live in Better Stack across all 4 (web-1|web-2) x (workspaces|worktree) pairs (19:52:08Z web-1, 19:53:36Z web-2: mode=reap, root_proof=ok, paused=0, owner_gone=0, reaped=0, reap_failed=0, errors=0; 10 active-account trees on web-1, 0 leftover trees on web-2 from the 2026-11-08 backfill); #13351 (PR #13821) and #12986 (serve run 48387775795, AC13/T12 live chat cc_queries=1 & relay_hello_window accepted=1) CLOSED; #13388 & #13844 close on merge; #13350, #13352, #13418 (items 1 & 3 / limb 2), #13419, #13453, standing per-dispatch gate, D31 external-counsel trigger, and permanent host-retirement destruction-record condition stay open."
---

# Counsel review audit — #13173 / PR #13348 (web-2's November 2026 serving and the live git-data store)

> **STATUS: SIGNED-OFF (CLO-agent-attested, 2026-12-02; takes effect on the merge of PR #13348).** Written by the `clo` agent on 2026-12-02 as Phase 3 of the #13173 plan and attested by the same agent at the ship Counsel-Review gate (see Attestation). The body was amended twice after the Phase 3 draft, each time with a dated note: at the gate (ruling D33, sections 4 and 6) and in the fix round (rulings D37-D39, markers in sections 4 and 6). No other body text changed. This is draft material for counsel review. It is not legal advice.

This record re-evaluates the July audit `knowledge-base/legal/audits/2026-07-counsel-review-6459.md`.
That audit is left untouched. Three of its seven limbs fired, on two occasions: 2026-11-05 (the
GA flip and the shared-topology transport limbs) and 2026-11-08 (pooling). Nobody re-evaluated
them at the time. This file is that re-evaluation, filed late. It also carries the Art. 4(12)
determination for the November events.

The rulings cited as D-numbers are in
`knowledge-base/project/specs/archive/20261202-120618-feat-one-shot-13173-web2-november-serving-register/decision-challenges.md`.
The `clo` agent made all of them on 2026-12-02. D27-D36 were made in the review round and
reconciled with the CPO/CLO re-ruling on #12983 (comment 7342716040), which rests on the owner's
classification of the accounts. The operator was not asked a legal question.
The measurements cited as M-numbers (M1, M3, M5) are the read-only reads of 2026-12-02 in
`knowledge-base/project/plans/archive/20261202-120618-2026-12-02-fix-legal-web2-november-serving-register-plan.md`,
"Post-ruling measurements M1-M6".

## 1. Which 6459 trigger limbs fired

The 6459 trigger is one sentence with seven limbs.

| Limb (6459 wording, shortened) | Fired? | When | Evidence |
|---|---|---|---|
| Re-run the transfer and balancing analysis at the ADR-068 Phase-3 GA flip, when the drafted cross-host replication row becomes present tense | **FIRED** | 2026-11-05T14:08:13Z | `git-data-cutover.yml mode=flip`, run 42042079868, set `GIT_DATA_STORE_ENABLED=true`. Every precondition step passed. Startup lines read `git_data_store=enabled` on both hosts from about 14:12Z. First store write 14:28:35Z. |
| A web host key moved to a non-hel1 or non-EU data centre | Not fired | — | web-1, web-2 and the git-data host are all in `hel1`. |
| web-2 taken into the serving rotation at weight>0, or added to a Cloudflare load-balancer pool | **FIRED** | Pool member at weight 0 by 2026-11-01 (ADR-068 addendum 2026-11-01, verified live); exact join not read. Weight 1 from 2026-11-08T14:38:32Z. | Serve run 42488889045 (`weight = 1`, apply complete). |
| User personal data on web-2's `/workspaces` volume before its LUKS cutover (#6931) | Not fired | — | The volume was converted to LUKS-at-boot on 2026-10-11 (#9372), before either window. luks-monitor read 2 OK / 0 non-OK on every day of both windows (M1). This limb is about the volume; the working copies on web-2's root disk are ruling D27 (section 4). |
| The replication leg activating on a basis other than Art. 6(1)(b), or adding a recipient beyond Hetzner | Not fired | — | Same basis, Hetzner only (section 4). |
| A shared git-data topology (#6570) moving bare git objects between hosts on a transport not covered by PA-2 (g)(17)-(20) | **FIRED** | 2026-11-05T14:08:13Z (same flip) | The plan did not list this limb. Pushes run over SSH on the Hetzner private network. That transport is recorded at PA-36 (g)(5) and (g)(14), not at PA-2 (g)(17)-(20). The register said so from 2026-09-21 (#7226 marker on PA-2 (g)(18)). Re-evaluated in section 4. |
| Any EEA-out transfer not covered by the disclosed DPF or SCCs | Not fired | — | No new endpoint outside the EEA. |

Three of its seven limbs fired, on two occasions: 2026-11-05 (the GA flip and the
shared-topology transport limbs; 27 days before this record) and 2026-11-08 (pooling; 24 days
before it). None was re-evaluated at the time. The process gap is tracked at #13352 (rulings
D11, D11a).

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
  Serve 1 (2026-11-08T21:32Z → 2026-11-09T20:35Z). One turn by an owner-alias workspace
  (511fee92) on 2026-11-18 reached the model (a model-cost row at 12:47:54Z).
- **Workspace files — measured.** `workspaces_populated=true` from 2026-11-09T06:01:28Z to
  2026-11-10T23:59:27Z. At least 3 replication pushes from web-2. All resolve (measured or
  inferred) to the owner's workspace. That workspace has two members classed as team members
  (owner's classification 2026-12-02). Their contributions to it, if any, were in those files.
  The working copies that agent sessions read and wrote sat on web-2's unencrypted root disk
  (container writable layer), not on the LUKS volume (ruling D27, section 4).
- **Rows of the Soleur synthetic live-verify principal (ADR-064) — measured.** 4 rows in Serve 1.
- **Inbound-email metadata (third parties) — measured as received.** About 20 Resend deliveries
  failed `inngest.send` on both hosts in the same window. All 20 were processed later (M3).
  The payload is metadata only.
- **GitHub webhook payloads (contributor and bot handles) — measured as received; contents
  inferred.**
- **Request metadata, IP addresses, auth cookies — inferred.** There is no app access log.
- **Attachments — unknown.**

### Account classification (rulings D13, D22, D36)

One minimised read-only query on 2026-12-02. Only the hash prefix, the class and the month the
account was created were recorded. No id, email or name was printed, logged or committed. The
classes are the owner's classification of 2026-12-02, adopted by the CPO/CLO re-ruling on
#12983 (comment 7342716040). An external user is an arms-length account (a customer or an alpha
tester); a team member is not external. The 511fee92 hash was recomputed over prd accounts.

| Workspace hash prefix | Class | Account created | Seen on |
|---|---|---|---|
| 0b53517b | Owner's own account; workspace has two members, class team member (owner's classification) | 2026-03 | web-1, web-2, store |
| 511fee92 | Owner (alias; owner-confirmed 2026-12-02) | 2026-11 | web-1, web-2 (2026-11-18), store (first write) |
| 7bfce131 | Team member (owner's classification 2026-12-02; engagement basis not recorded) | 2026-11 | web-1; store (inferred) |
| 27bb07d9 | Team member (owner's classification 2026-12-02; engagement basis not recorded) | 2026-11 | web-1 only |
| 45323ff5 | Team member (owner's classification 2026-12-02; engagement basis not recorded) | 2026-11 | web-1 only |
| aaedd895 | Team member (owner's classification 2026-12-02; engagement basis not recorded) | 2026-10 | web-1 only |

The two members of the owner's workspace are aaedd895 and 45323ff5 (`workspace_members` read on
#12983 at 10:19Z).

No hash was unmatched. So there is no deleted account whose repository may remain in the store,
no Art. 17 or Art. 5(1)(e) erasure gap, and no erasure re-drive issue.

Two further accounts signed in during the last 14 days, ed86d6d6 and 133b3805: owner's own
account (owner's classification 2026-12-02; 133b3805 is the Soleur-owned synthetic live-verify
principal, ADR-064, and ed86d6d6 the founder account). So all six accounts that signed in during the last
14 days are classified. None is arms-length, and none has `cohort_key=alpha`. Only those active
accounts were classified; this record makes no statement about the class of the other prd
accounts.

Record the engagement basis of each team member before any team member gets access to other
users' data (a follow-up, not a blocker).

The post-mortem of 2026-11-18 said "No external users". That stands: 511fee92 is an
owner-controlled alias. The post-mortem carries a dated verification note (ruling D36, which
supersedes D17).

## 3. The git-data store (PA-36) and the replication leg (PA-2)

- The flag went on at the flip, run 42042079868 (2026-11-05T14:08:13Z); the store has held data
  since the first write at 14:28:35Z, by the owner-alias workspace (511fee92) from web-1.
- Measured pushes: at least 6 from web-1 (2026-11-05T14:28:35Z → 2026-11-09T16:34:35Z) and at
  least 3 from web-2 (2026-11-08T21:36:26Z → 2026-11-09T20:46:52Z). The success marker is capped
  at one per 60 seconds per process, so these are lower bounds.
- The store's weekly GC counted 0 repositories on 2026-11-01, 2 on 2026-11-08 and 2026-11-15,
  and 3 on 2026-11-22 and 2026-11-29. The three are inferred to be the owner's, the alias's
  (511fee92) and one team member's (7bfce131).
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

**Art. 32 at rest (rulings D3, D3a, rescoped by D27).** LUKS held on volume 107059048 on every
day of both windows; working trees and session files on web-2 sat on its unencrypted root disk
(container writable layer). The volume finding is M1: the volume was LUKS-backed and opened on
every day of both windows. #13159 does not bear on this: it went red on 2026-11-29, after both
windows, and closed green on 2026-11-30.

**Finding A: the working copy on the unencrypted root disk (ruling D27).** Since
2026-11-05T14:08:13Z, on every web host, the working copy of each workspace that agent sessions
read and write sits at `WORKTREE_ROOT=/var/lib/soleur/worktrees` (set when
`GIT_DATA_STORE_ENABLED` is on; `getWorkspaceWorktreeRoot` in
`apps/web-platform/server/workspace-resolver.ts`). That path is not mounted from the volume: the
production `docker run` in `apps/web-platform/infra/ci-deploy.sh` binds only
`/mnt/data/workspaces`, the plugins, the Inngest CA file and the egress tokens. So the working
copy is in the container writable layer on the host's root disk, which is not LUKS-encrypted.
Every production swap runs `docker stop` and `docker rm soleur-web-platform`, so the copy is
removed when the application is redeployed. This is an Art. 32 and Art. 5(1)(a)
disclosure-accuracy defect: the public text described LUKS at rest without that scope. It is not
an Art. 4(12) breach, and there is no Art. 33 notification or Art. 34 communication. The public
text is qualified in this PR (section 6). Engineering cure: #13365 (P1) moves `WORKTREE_ROOT`
onto LUKS, after which the public sentence is reverted with a dated note; it also checks whether
any web-host root-disk snapshot was taken since 2026-11-05 and whether the redeploy checkpoint
pushes every change.

> **Superseded 2026-12-02 (#13173, fix round, ruling D38), as to "so the copy is removed when the application is redeployed":** `docker rm` deletes the container writable layer; it does not overwrite its blocks on the unencrypted root disk, which may hold working-copy contents until reused or the server is replaced (not measured; no disk read or SSH). The public sentences now say so.

**Residual data on volume 107059048 (ruling D3b, reasoning restated by D28).** No erasure is
owed. Art. 17 is not engaged: no data subject has asked, and no account of the population has
been deleted. Since 2026-11-05 the working copies were not on volume 107059048 but on web-2's
root disk, which the 2026-11-16 server replace destroyed. The `/workspaces` root directories
read populated from 2026-11-09T06:01:28Z to 2026-11-10T23:59:27Z and empty from
2026-11-16T12:04Z. Nothing identifiable was measured as remaining. Non-directory entries and
freed blocks in the LUKS container were not measured; the encryption bears only on that
residual risk. The volume is kept as web-2's standby. Hetzner keeps nothing from a deleted disk
beyond what its AVV provides. Write a destruction record if the volume is ever destroyed.

> **Superseded 2026-12-02 (#13173, fix round, ruling D39), as to "Since 2026-11-05 the working copies were not on volume 107059048 but on web-2's root disk, which the 2026-11-16 server replace destroyed":** that covers only working copies written before the 2026-11-16 replace. web-2 served again from 2026-11-18T12:44:04Z to 14:08:06Z on the replacement root disk. The account the section 2 table records as seen on web-2 on 2026-11-18 is 511fee92, an owner-controlled alias; its readiness self-stop recorded the workspace absent at 12:47:46Z (`gitKind=absent`). Whether a working copy was written on web-2 later in that window is not measured. "No erasure owed" stands on Art. 17 not being engaged (no request, no account deleted), not on the destruction. The window closes on a read, without SSH or a volume probe, of the first completed production container swap on web-2 after 2026-11-18T14:08:06Z (the `ci-deploy` swap row for host `soleur-web-2` in Better Stack, corroborated by a later startup line of `soleur-web-platform` there), recorded on #13364. Until that read this limb is INCONCLUSIVE. If no swap has run, redeploy web-2 (no SSH) before the next serve; if 511fee92 is deleted first, the D28 interim cure applies.

**Finding B: account deletion reaps only on the host that runs it (ruling D28).**
`deleteWorkspace` (`apps/web-platform/server/workspace.ts`) removes the working copy only on the
web host that runs the deletion. A working copy on another web host stays until that host is
redeployed. Tracked at #13364 (P1, blocks #12986). Interim cure, on any account deletion while
another web host holds or may hold a working copy of that workspace: redeploy that host (no
SSH). Before the next serve: a count-only read of all entries on volume 107059048, or a
crypto-erase, with a record (in #13364).

**TS-1 / T-1 items (ruling D6).** Both were OPEN while web-2 served. Their enforcement had
shipped (PR #5893), so serving while they were open was not a control failure. Both stay OPEN.

**The PA-36 (f) retention reading, the class (ii) LIA and the item-by-item PA-36 (g) re-run
(ruling D5a).** Owed now, independent of #12986. Tracked at #13350. Not re-opened here.

**PA-36 (h), the self-serve export (ruling D33).** The (h) cell said the reaped-checkout gap
must be closed or disclosed before the cutover. The flip ran with it neither closed nor
disclosed. Since then the export reads `<WORKTREE_ROOT>/<id>` on the host that runs it, and that
copy is removed at redeploy. When the folder is missing, `enumerateWorkspaceFiles` returns no
files and records no skip. The export does not read the store. Whether any export ran in that
state is not measured. In-cell marker on PA-36 (h); item (h) added to #13350; fix and
measurement on #13366 (P1).
The public export text is qualified at ship (Counsel-Review gate): Privacy Policy section 8.1
and data-protection disclosure section 5.3(a) now say that the export reads workspace files from
the working copy, can contain none of them without saying so, and that the repository-store copy
is provided on request at legal@. *(Added at the ship Counsel-Review gate, 2026-12-02, ruling D33, after the Phase 3 draft.)*

> **Superseded 2026-12-02 (#13173, fix round, ruling D37), as to "Privacy Policy section 8.1 and data-protection disclosure section 5.3(a)" and "can contain none of them without saying so":** GDPR Policy section 5.3 carries the same qualification, on the canonical and on the published page, which gains the self-serve bullet; all three also say the export may contain an older copy when it is prepared on a different web server from the one that ran the user's latest session; GDPR section 3.7, Privacy section 4.7 and data-protection disclosure section 2.3(l) point to it. The qualification does not discharge #13366.

## 5. Art. 4(12) determination: no personal data breach

No personal data breach occurred. Nothing shows unauthorised disclosure or access, or accidental
or unlawful loss, alteration or destruction, caused by a breach of security. The events:

1. **The 511fee92 turn on web-2, 2026-11-18 (ruling D14).** 511fee92 is an owner-controlled
   alias. The turn's readiness self-stop at 12:47:46Z (the workspace was not present on web-2,
   `gitKind=absent`) did not prevent the model call: a model-cost row followed at 12:47:54Z. At
   12:59:18Z a one-time-code verify failed, and the git-data write was denied, fail-closed
   (`indeterminate`). The census counted 5 rows for this hash from 12:47:47Z to 12:59:19Z; the
   census read is one second later at each end than the event read, which changes no finding.
   The write-deny is the access control working. No dropped user message was found.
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
5. **The destruction of web-2's root disk, 2026-11-16 (ruling D27).** The server replace
   (runs 43862065138, 43862798565) destroyed web-2's root disk, which held the working copies of
   the workspaces web-2 had served (container writable layer, not LUKS-encrypted). The
   destruction was the controller's decision, executed by Hetzner as processor under the AVV. It
   was neither unauthorised nor accidental, so it is not a breach. **INCONCLUSIVE limbs:** the
   contents of web-2's working copies (never measured); whether the redeploy checkpoint
   (`apps/web-platform/server/inflight-checkpoint.ts`) pushed every change before the
   destruction (the 2026-11-16 delta).

There is no Art. 33 notification and no Art. 34 communication. The determination is indexed in
the breach register's Index of determinations, in a row dated 2026-12-02: NO PERSONAL-DATA
BREACH; an Art. 32 disclosure-accuracy gap (D27) and an Art. 30 record inaccuracy; inconclusive
limbs recorded (ruling D30, which supersedes the D19 waiver).

## 6. Public documents

**No retention-bullet change.** There is no retention-bullet change to the Privacy Policy or the
GDPR Policy. The reason: PA-36 (g)(3), the application-layer erasure boundary, is code-closed by
PR #8442 (#8094) and #8211. The register text that still says otherwise is tracked at #13350.
The public bullets already cover the store copy on account deletion: Privacy Policy section 4.16
("Pending-erasure record after account deletion") and GDPR Policy section 3.18
("Pending-erasure record for the repository store") say that deleting a Web Platform account
asks the repository store to remove the copy, and that a pending erasure is recorded, on a
best-effort basis, and retried until the store confirms. They do not cover working copies on web
hosts or other hosts' leftovers (ruling D28, #13364); that is added to Q2.

**Working-copy qualification (ruling D27).** One dated sentence is added after the existing
"*(qualified November 5, 2026, ref #8624)*" sentence in Privacy Policy sections 5.7 and 11
("Encrypted workspace storage"), GDPR Policy section 2.2 (Hetzner), and data-protection
disclosure sections 4.2 (Hetzner row) and 6.4 (Hetzner entry): since November 5, 2026 the working
copy is kept on the system disk of the web server that runs the session, which is not
LUKS-encrypted, and it is removed when the application is redeployed. Privacy Policy section 4.7
("Workspace data") now includes that working copy.

> **Superseded 2026-12-02 (#13173, fix round, rulings D38 and D39), as to "and it is removed when the application is redeployed" and as to the LUKS sentence the qualification follows:** the five sentences now say the application deletes the working copy at a redeploy without overwriting the disk; the LUKS sentence no longer says workspace git data is served from the web server's volume, and names each web server's LUKS volume and the repository store (a separate Hetzner server in hel1 on a LUKS volume), with the #8624 passphrase qualification for both; Privacy Policy section 4.7 also counts the repository-store copy; data-protection disclosure section 10.3(b) says deletion reaches the working copy only on the web server that runs it.

**Self-serve export (ruling D33, ship Counsel-Review gate).** A dated sub-bullet is added under
the Self-serve bullet of Privacy Policy section 8.1 and the "Workspace files" bullet of
data-protection disclosure section 5.3(a): since November 5, 2026 the export reads workspace files
from the working copy on the web server that prepares it; that copy is removed at redeploy, and
if it is absent the export contains no workspace files and the manifest does not say so; the
repository-store copy is provided manually on request. Both Last Updated notes name the section.
Engineering fix: #13366. *(Added at the ship Counsel-Review gate, 2026-12-02, ruling D33, after the Phase 3 draft; widened by ruling D37, see the section 4 marker.)*

**Each serving host (rulings D18, D24, D29).** The single-host sentences become
host-count-agnostic: Privacy Policy sections 5.7, 10 and 11; GDPR Policy sections 2.2 and 6;
data-protection disclosure sections 2.3(m), 4.2 and 6.4. The location, recipients,
sub-processors and transfers do not change.

**Last Updated (ruling D34).** All three documents carry a Last Updated note dated December 2,
2026 that names the sections, the periods in which the previous text was inaccurate, and states
that there is no new purpose, sub-processor, recipient, location or international transfer.
Canonical and mirror change together; the three SHAs are re-pinned. The dated "Previous:" entries
stay untouched (ruling D7).

## 7. External counsel

**Ruling (D31, superseding D9, D15 and D23(b)).** Not advised now (CPO/CLO re-ruling, #12983,
2026-12-02). Advised before the first arms-length account's data reaches web-2 or the store.
Q1-Q4 stay drafted below, tracked on #13350, not gated on web-2, with no date. This merge makes
the record truer. Creating a pool adds no recipient, transfer or data category: web-2 is a
disclosed Hetzner `hel1` host under the same AVV, its volume's LUKS state is measured, and the
store is live fleet-wide regardless (ruling D18).

The runbook standing condition (`cf-lb-a-record-gaplessness-verify.md`) holds every web-2
weight>0 dispatch, owner-authorized ones included, until (a) a CLO pre-dispatch re-evaluation is
filed as `knowledge-base/legal/audits/YYYY-MM-DD-clo-predispatch-ISSUE.md`; (b) that file records
whether any arms-length account exists, citing the latest classification read, and, if one
exists, counsel has answered Q1-Q4 on #13350 or the owner's decline is recorded in the
frontmatter of that pre-dispatch file, never in this dated counsel review (quoting the owner's
own typed message), and in a compliance-posture Active Items row (ruling D23 form); and (c)
findings A (ruling D27, #13365) and B (#13364) are dispositioned.

Engaging and paying counsel is an operator money decision (row D9a). Nothing in this PR waits on it.

**Questions for counsel:**

- **Q1 — Notice.** The git-data store went live on 2026-11-05 and holds copies of users'
  repositories. Did Art. 13(3) require notice to existing users before that activation? Does the
  current wording of the Privacy Policy and the data-protection disclosure meet Art. 13(1)(e) and
  13(2)(a) for the store?
- **Q2 — Retention.** Is the store copy's retention adequately disclosed and limited under
  Art. 5(1)(e) and Art. 13(2)(a), given that the (f) backup-retention reading is still open
  (#13350)? Is it enough that account deletion removes the working copy only on the web host
  that runs it, leaving web-host leftovers until a redeploy (#13364)?
- **Q3 — Retroactive Art. 30 correction.** Is a dated, append-only correction made on 2026-12-02,
  covering 2026-11-05 to 2026-12-02, an adequate record under Art. 30 and Art. 5(2)? Does the
  27-day gap need anything further?
- **Q4 — Art. 32 for cross-tenant risk.** Are LUKS at rest, workspace-membership authorization and
  the fail-closed git-data write-deny sufficient under Art. 32 for a store and serving hosts shared
  by several tenants, given that the working copies sit in plaintext on each web host's root disk
  (#13365)?

## 8. Rulings this record relies on

D1 (no Chapter V change), D2 (same Art. 6 bases), D3, D3a (Art. 32; scope rescoped by D27), D3b
(residual data; reasoning restated by D28), D4, D4a (no breach from the email deliveries), D5,
D5a (PA-2/PA-36 live since 2026-11-05; re-runs on #13350), D6 (TS-1/T-1), D7 (dated "Previous:"
entries untouched; "public pages unchanged" superseded by D27), D9a (operator money row: engaging
counsel), D11, D11a (the process gap, #13352), D13 (the minimised classification read), D14 (no
breach on 2026-11-18), D18 (counsel does not gate this merge), D24, D25 (ruled in Phase 3), and
D27 (working copy on the root disk), D28 (per-host deletion), D29 (each serving host), D30
(breach-register Index row), D31 (counsel), D32 (weight-0 rows), D33 (PA-36 (h) export), D34
(Last Updated notes), D35 (audit fixes), D36 (records match the #12983 re-ruling). Superseded:
D9, D15 and D23(b) by D31; D16, D17, D22 and D26 by D36 (D22's triggers also by D31); D19 by D30.

## 9. Non-blocking notes

- **N1.** PA-2 (g)(19) and (g)(20) still call the git-data plane "unborn" and assert no
  present-tense measure. The host was born on 2026-09-14. The fail-closed write-deny of
  2026-11-18 suggests a membership check is active for writes. The fetch check of (g)(19) and the
  proxied-session check of (g)(20) are unverified. Add both items to #13350's re-run (ruling D25).
- **N2.** PA-2 (g)(17) carries a 2026-09-30 marker saying the store holds no repository. It is
  dated and was true at its date. The PA-36 Status marker of 2026-12-02 governs.
- **N3.** Withdrawn (superseded by D29: the disclosure's Hetzner row and entry now say "each such
  host" and "each of those hosts").

## Attestation

**Attested 2026-12-02 by the `soleur:legal:clo` agent** (ship Counsel-Review CLO-Attestation gate, then the fix round on the 9-seat review). Soleur-as-tenant-zero v1 internal sign-off; the operator keeps an optional veto; external counsel per section 7.

**Checked against code, by symbol:** `getWorkspaceWorktreeRoot`, `WORKTREE_ROOT_DEFAULT` and `isGitDataStoreEnabled` (`apps/web-platform/server/workspace-resolver.ts`); the production `docker run` binds in `apps/web-platform/infra/ci-deploy.sh`; `resolveDsarWorkspacePath` → `workspacePathForWorkspaceId` and `enumerateWorkspaceFiles` (`apps/web-platform/server/dsar-export.ts`; no store read); `deleteWorkspace` → `reapWorkspace` (`apps/web-platform/server/workspace.ts`; local host only); the git-data store's LUKS device (ADR-239; PA-36 (g)(1) activation marker of 2026-09-30; boot row 2026-10-31 `luks_mounted=yes`, M5) and its passphrase delivery through the Doppler token in `/etc/default/git-data-doppler` (`apps/web-platform/infra/cloud-init-git-data.yml`). Each web host's newest `luks-monitor` row, read from Better Stack at 2026-12-02T12:04Z without SSH (web-1 `soleur-web-platform`: OK at 2026-12-02T00:13:21Z; web-2 `soleur-web-2`: OK at 2026-12-02T00:14:10Z; no non-OK row in the 48 h window), as ruling D38 requires.

**Per-artifact verdict:** Privacy Policy, GDPR Policy and data-protection disclosure (canonical and mirror): PASS as amended by rulings D33 and D37-D39. Article 30 register (PA-36 Status, (g), (h)): PASS. Compliance posture (#13365, #13366 rows): PASS. Breach register Index row: PASS. Runbook legal condition: PASS as prose; enforcement is tracked on #13351. This record: PASS.

**Disposition: DISCHARGED**, on the condition that the D37-D39 edits land in PR #13348 exactly as ruled, the five legal gates and the SHA re-pin are green, and a prose re-read confirms the published text says what the code does. If any of those fails, this attestation is void and the gate re-runs.

**Open conditions:** #13350 (PA-36 (f)/(g)/(h) re-run, class (ii) LIA, Q1-Q4), #13351 (pre-dispatch conditions and their enforcement), #13352 (trigger binding), #13364 (cross-host deletion, the 2026-11-18 window read, T&C §14.1b and the dialog), #13365 (`WORKTREE_ROOT` onto LUKS, root-disk residue end events), #13366 (export completeness; not discharged by the disclosure). External counsel is not advised now (D31).

## Addendum — 2026-12-02 (PR #13387; #13364, #13365, #13366)

*Appended after the attestation above; nothing above is edited. This addendum takes effect on the merge
of PR #13387 and is void if that PR does not merge. The rulings it applies are the CLO agent's L1-L7 of
2026-12-02 and its re-confirmation after CTO B-3, recorded in
`knowledge-base/project/specs/archive/20261203-180622-feat-one-shot-web2-followups-erasure-export-ship-guards/decision-challenges.md`
(the spec directory is archived at ship).*

**Finding A extension: session transcripts and the export temp copy (CLO L3, L7).** Finding A named the
working copy under `WORKTREE_ROOT`. Two more kinds of tenant content sit in the same container writable
layer on each web host's root disk, which is not LUKS-encrypted:

- **Session transcripts** ("the record the agent keeps to resume a conversation"): the CLI writes them
  under `$HOME/.claude/projects` (`sessionTranscriptDirs` in
  `apps/web-platform/server/agent-runner-sandbox-config.ts`), and `$HOME` has never been bound to a
  volume. `<T0>` was derived from `git log` of `apps/web-platform/infra/ci-deploy.sh`,
  `apps/web-platform/Dockerfile` and `apps/web-platform/server/agent-env.ts`: no revision of the production
  `docker run` binds `$HOME`, `$HOME/.claude` or `CLAUDE_CONFIG_DIR` (the only `/home/soleur` bind ever
  present was `/mnt/data:/home/soleur/data`, introduced by #825 and removed with the Telegram bridge by #1586),
  and the agent subprocess has received the container `HOME` since the web platform MVP (commit
  `5b8e24206c`, 2026-03-18; the allowlist kept `HOME` from #872, 2026-03-20). `<T0>` is therefore
  **2026-03-18**, the earliest date the code could have written a transcript, not a measured first write.
  This window is wider than Finding A's (2026-11-05): before the git-data cutover the transcripts were
  also outside the LUKS volume while the published text described workspace data as LUKS-encrypted.
  The public text is corrected in present tense in PR #13387 (DPD 4.2 and 6.4, Privacy Policy 5.7 and
  11, GDPR Policy 2.2), with no revert of any December 2 qualification.
- **The DSAR export temp copy**: from PR #13387, an export prepared from the repository store
  materializes the workspace files into `<WORKTREE_ROOT>/.dsar-export-<workspace_id>-<uuid>` (mode 0700),
  removed in a `finally`, by a stale-dir reaper within 2 hours, and on account deletion; log lines carry
  the workspace hash prefix, never the path (CLO L7 (a)-(d) and the re-confirmation). The L7 sentence is
  added in the same places.

The same Art. 32 and Art. 5(1)(a) disclosure-accuracy characterisation applies: no Art. 4(12) breach, no
Art. 33 notification, no Art. 34 communication. One encryption-posture `plaintext-exception` row
(`web_host.container_writable_layer`, tracking #13365, expires 2027-03-01) records all three kinds of
content. The cure for all three is #13365 (PR-3: bind a per-generation directory on the LUKS volume
onto `WORKTREE_ROOT`, with the transcripts moved alongside); the public revert (CLO L3) is a later docs
PR after PR-3's deploy evidence on both hosts. Runbook condition (c) widens finding A to name session
transcripts and the export temp copy.

**#13364 disposition path (Finding B).** PR #13387 adds a per-host erasure ledger (migration
`195_workspace_tree_erasure_ledger`: one request row per deletion, one confirmation row per web host),
an in-process reconciler on every web host that reaps the working copy, its move-aside siblings, the
session transcripts and the export temp dirs once the owner is proven gone, and a report-only orphan
sweep that removes nothing. The ledger disclosure (CLO L1) lands in the same PR: DPD 10.3(k), Privacy
Policy 4.16, GDPR Policy 3.18, 8.4, 9 and 10(14), and Art. 30 PA-39 (c), (d), (f), (g). Binding condition
added by the CLO re-ruling: a web host leaves the roster only after a destruction record for its disk
is filed. **Finding B is not discharged by the merge.** The DPD 10.3(b) qualification stays until the
five L2 conditions are met (merge; reconciler lines from the merged build for `soleur-web-1` and
`soleur-web-2` in Better Stack; transcript reaping; the D39 read recorded on #13364; the orphan-sweep
count recorded on #13364), and is then reverted in docs PR-A with the CLO-drafted L2 text. If the sweep
count is above 0, #13364 stays open until the reap authorized on #13388 runs and a count-only
destruction record is filed. PR #13387 references #13364 and does not close it.

**#13366 disposition path.** PR #13387 makes the export read the local working copy only when this
host holds every live lease, and otherwise build it from the repository store's worktree heads; a store
that cannot be read fails the job with `workspace_source_unavailable` (no partial archive, a Sentry
event and an email) rather than completing silently without workspace files. The DPD 5.3(a), Privacy
Policy 8.1 and GDPR Policy 5.3 qualifications stay until the fix is live on both hosts; the CLO L4
replacement is then applied in docs PR-B, with the clause on an unreadable store re-worded by the CLO
to match the fail-the-job behaviour. The count-only read of earlier exports with no workspace files is
recorded on #13366; the re-offer of a complete export to affected accounts is an operator act tracked
on #13390. PR #13387 references #13366 and does not close it.

**Still open after this addendum:** #13350, #13351 (enforced in part by the R5 gate in PR #13387; the
dispatch stays an operator authorization), #13352, #13364, #13365, #13366, #13388, #13389, #13390.

*Recorded 2026-12-02 by the work phase of PR #13387 from the CLO agent's rulings; not a new attestation.
The ship Counsel-Review gate re-reads it.*

### Ship-time attestation — 2026-12-03

**Verdict: DISCHARGED, with two in-PR conditions.** The CLO agent read the PR #13387 legal diff
(Privacy Policy, GDPR Policy and DPD, canonical and mirror; Art. 30 PA-39, PA-36 and PA-2 and Register
Maintenance item 18; compliance posture; DPA template). It checked that prose against migrations `195`,
`196` and `197` (`record_workspace_tree_erasure_request`, `list_workspace_tree_erasure_open`,
`finalize_workspace_tree_erasure`, `workspace_tree_erasure_owner_gone`,
`revoke_invitations_and_read_members`, the `retained_reason` column and the LAWFUL_BASIS lines),
`deleteAccount` in `server/account-delete.ts` (steps 1.2, 1.3 and 3.0, the logo purge gated on
`membersRemain`, the fail-closed refusals), `reapIfOwnerGone` in `server/workspace-tree-erasure-reconciler.ts`,
the report-only `server/workspace-tree-orphan-sweep.ts`, `resolveDsarWorkspaceSource`,
`storeDisabledVerdict`, `DSAR_EXPORT_TEMP_MAX_AGE_MS` plus `DSAR_EXPORT_TEMP_REAPER_INTERVAL_MS` (together
2 hours) in `server/dsar-workspace-source.ts`, `renderDsarExportReadme` and `dsarFailureReasonFor` in
`server/dsar-export.ts`, the `workspace_source_unavailable` email copy in `server/notifications.ts`,
`isIntendedInvitee` on the accept-invite route ("no one can accept it"), and the replacement-owner
promotion of migration `081` (PP "one of them becomes its Owner"). The CLO agent found no misstatement of
the implementation, no missing disclosure and no lawful-basis gap beyond what Register Maintenance item 18
already holds open. The drift-baseline, scope-block and SHA-pin gates exit 0. The "Since December 3, 2026"
phrases agree between canonical and mirror.

**In-PR conditions.** (1) The PR merges on 2026-12-03 UTC. If it does not, every "Since December 3, 2026"
and "(added/qualified December 3, 2026" phrase, plus each `**Last Updated:**` date, is re-dated to the
actual merge date before merge. The SHA pin is then re-pinned. (2) The deploy of the merged build follows
the merge on the same day. If it does not, the behaviour-start date is re-dated to the deploy date in a
follow-up docs PR.

**Observation (non-blocking, P3).** `mark_workspace_tree_erasure_done` does not check
`retained_reason`. Suppose a host reaps before a late member joins, but writes its confirmation row only
after `finalize_workspace_tree_erasure` has marked the request retained. In that sub-second race, that row
is also kept with the retained request. The published sentence, "confirmation records … written before
the request was marked as kept", does not list that row. The row's fields are already disclosed and the
window is sub-second, so this is not a misstatement that blocks the merge. It is closed in code by a
follow-up that makes the RPC refuse a retained request, not by changing the text.

*Recorded 2026-12-03 by the CLO agent as the v1 internal counsel-review attestation for PR #13387; the
operator keeps an optional veto. External re-review follows this audit's frontmatter re-evaluation
triggers.*

**Ship-time addendum — 2026-12-03 (delta review).** The legal-compliance-auditor seat found 13 inline
annotations per copy that the PR adds but still dated December 2, 2026 (`(qualified … ref #13365)`,
`(added … ref #13366)` and `(added December 2, 2026, rewritten December 3, 2026, ref #13387)`). None of that
text was ever published on December 2, so each now reads December 3, 2026, in `docs/legal/` and
`plugins/soleur/docs/pages/legal/`, and `legal-doc-shas.ts` is re-pinned. Condition (1) above therefore
covers every "Since December 3, 2026" phrase, every inline "(added …" or "(qualified … December 3, 2026,
ref #13365, #13366 or #13387)" annotation, and each `**Last Updated:**` date, in both copies. The
pre-existing `ref #13173` annotations dated December 2 are unchanged: they were published that day.

**Merge-date addendum — 2026-12-04 (condition (1) applied).** The PR did not merge on 2026-12-03 UTC: CI on
the armed head (98d9fb3f30, CI run started 21:26 UTC) failed late on 2026-12-03 UTC. Under condition (1), every date phrase that this PR adds
and that read December 3, 2026 now reads December 4, 2026, in both `docs/legal/` and
`plugins/soleur/docs/pages/legal/`: each "Since …" phrase, each inline "(added …" or "(qualified …" annotation
with ref #13365, #13366 or #13387, and each `**Last Updated:**` date. `legal-doc-shas.ts` is re-pinned. The
one line left at December 3 in each copy is the `**Amended:** December 3, 2026` notice for hosted semantic
search (#13311), which `main` published that day; this PR does not change it. Condition (2), a same-day
deploy, now means December 4, 2026 UTC. If the merge slips again, apply condition (1) again before merging.

---

## Addendum — 2026-12-07 (PR #13664; docs PR-A — Finding B / #13364 discharge)

**Conditioned on the merge of PR #13664.** Every discharge, status change, and publication record in this addendum fires on the merge of PR #13664 (closing #13364). If PR #13664 closes unmerged, this addendum is void. Existing frontmatter keys and all sections above remain verbatim as the signed historical record.

### 1. Preconditions verified for Finding B (D28) / #13364 discharge

1. **PR #13387 merged and deployed:** `8301f2a57f364ca0f2d6193f0532bffe673a146c` merged `2026-12-04T14:57:05Z` and deployed to both `soleur-web-1` and `soleur-web-2` on **December 4, 2026** (release run `47359980662`; migrations 195, 196, 197 applied; `/health` serving `8301f2a57f`).
2. **Live reconciler healthy on both hosts:** `workspace-tree-erasure-status.sh --since 20m --build 8301f2a57f364ca0f2d6193f0532bffe673a146c` returned `RECONCILER_OK open=0 failed=0 oldest_open_age_s=0` on both `soleur-web-1` and `soleur-web-2` (`#13364` `issuecomment-7415848146`, 2026-12-04).
3. **Reconciler cadence & reap scope verified in code:** `startWorkspaceTreeErasureReconciler` (`apps/web-platform/server/workspace-tree-erasure-reconciler.ts`) runs an immediate tick at startup and every `RECONCILER_INTERVAL_MS` (5 minutes), calling `reapIfOwnerGone` → `reapWorkspaceTenantArtifacts` (`apps/web-platform/server/workspace.ts`), removing `WORKSPACES_ROOT` and `WORKTREE_ROOT` working copies (evicting any in-memory semantic index via `abortAndEvictWorkspaceSemanticIndex`), tenant-scoped `<id>.orphaned-<digits>` siblings (matched strictly via `isOrphanOf`), CLI session transcripts (`transcriptTargets` / `sessionTranscriptDirs` / `claudeProjectSlug`, including `<slug>-*` and `<slug>.orphaned-<digits>` siblings via `isOrphanOf`), and `.dsar-export-<id>-<uuid>` temp directories.
4. **D39 read recorded:** `#13364` `issuecomment-7385909007` — first completed production swap on `soleur-web-2` at `2026-11-18T16:07:28Z`, closing the `2026-11-18T12:44:04Z`–`14:08:06Z` window.
5. **Report-only orphan-sweep count recorded (`owner_gone=0`):** `#13364` `issuecomment-7415848146` (December 4, 2026) — `owner_gone=0, errors=0` across all four roots (`web-1 workspaces: scanned=10`, `web-1 worktree: 0`, `web-2 workspaces: 0`, `web-2 worktree: 0`). Because `owner_gone=0`, `#13364` does not wait on `#13388`.
6. **AC-P5 Sentry rule closed:** `#13559` (`dsar_workspace_source_unavailable`) closed via PR `#13561` (merged 2026-12-06).

### 2. Scope discharged on merge of PR #13664

- **Finding B (D28) and `#13364`:** discharged and closed (`Closes #13364` in PR `#13664` body). Also satisfies the `#13364` limb of `FINDING_ISSUES` in `scripts/cf-lb-predispatch-audit-check.sh` (conjunctive with `#13365`; see §3 under `#13351`).
- **D39 window (`2026-11-18T12:44:04Z`–`14:08:06Z`):** closed by the recorded `2026-11-18T16:07:28Z` swap.
- **Published legal disclosures & register (canonical + Eleventy mirrors + `LEGAL_DOC_SHAS` re-pin):**
  - DPD §10.3(b) L2 replacement (cross-host deletion since December 4, 2026, 5-minute + startup cadence, CTO B-3 pending/confirmation wording matching §10.3(k), co-member cross-reference, non-overwrite reality while `#13365` is open, anchored November 5–December 4 working-copy window and March 18–December 4 conversation-resume-record window, December 4 count=0 directory check).
  - Claim sweep across all 7 sibling December 3, 2026 `#13311` / `#13364` hosted KB semantic search single-host clauses (DPD §10.3(b) & §2.3(ak), Privacy Policy §4.7 & §7, GDPR Policy §3.7 & §8.4, canonical + mirrors, plus append-only `Superseded` marker under Art. 30 PA-2), distinguishing cross-host account deletion from host-local whole-workspace deletion outside account deletion (`deleteWorkspace`). Discharges trigger 4 of `knowledge-base/legal/audits/2026-12-counsel-review-13311.md` without modifying that signed record.
- **Delete Account dialog (CPO C3 / CLO re-confirmation (4)) and T&C §14.1b:** re-read and confirmed accurate with no edit required (`TC_VERSION` remains `2.6.1`, `TC_DOCUMENT_SHA` untouched; co-member dialog/tool/login copy stays tracked on `#13419`).

### 3. Scope that stays OPEN (NOT discharged by PR #13664)

- `#13350` (PA-36 `(f)` retention, class (ii) LIA, `(g)`/`(h)` re-run, Q1–Q4)
- `#13351` (web-2 pool / weight-gate / operational follow-up — operational note: `scripts/cf-lb-predispatch-audit-check.sh` evaluates `FINDING_ISSUES=(13364 13365)` conjunctively, so while `#13365` stays OPEN, any `cf-lb-overlay.yml mode=serve` pre-dispatch audit must still carry `finding_b: "accepted-for-dispatch; interim_cure: D28"` and a non-empty `d39_read:` as a mechanical form requirement to avoid refusing and spending the single-use audit path, even though Finding B itself is discharged on merge of PR `#13664`)
- `#13352` (web-2 weight-0 request-driven row alert instrument and D32 triggers — `#13364` limb superseded in `compliance-posture.md`, row remains OPEN)
- `#13365` (working copies and agent conversation-resume records on each web server's unencrypted system disk; non-overwrite on delete)
- `#13366` (DSAR export working-copy/completeness follow-up and docs PR-B when preconditions are met)
- `#13388` (orphan-sweep live reap arm, once enabled/needed)
- `#13389` (follow-up from PR `#13387`)
- `#13390` (follow-up from PR `#13387`)
- `#13418` (erasure when the last remaining member of a shared workspace leaves)
- `#13419` (shared-workspace / co-member copy in Delete Account dialog, `account_delete_initiate`, and login notice — invitations OFF in production)
- `#13453` (`accept_workspace_invitation` RPC intended-invitee check when invitee email is NULL + revocation at anonymisation)
- **Permanent CLO condition (unchanged):** removing a serving web host from `SOLEUR_HOST_ROSTER` / the serving fleet requires an Art. 5(2) destruction/decommission record before retirement.

### 4. Ship-time attestation

**Verdict: DISCHARGED, conditioned on the merge of PR `#13664` and Merge-Date Condition (1) below.** On `2026-12-07` UTC, the `soleur:legal:clo` agent audited the full `origin/main...HEAD` diff on PR `#13664` (`ae2e8a357b`, docs PR-A, closing `#13364`; `brand_survival_threshold: single-user incident`) across all 10 changed legal, SHA-pin, register, posture, and audit files: `docs/legal/{data-protection-disclosure,privacy-policy,gdpr-policy}.md`, their Eleventy mirrors in `plugins/soleur/docs/pages/legal/`, `apps/web-platform/lib/legal/legal-doc-shas.ts`, `knowledge-base/legal/article-30-register.md`, `knowledge-base/legal/compliance-posture.md`, and this file.

- **Code and disclosure accuracy verified:** Every statement across DPD §10.3(b) and §2.3(ak), Privacy Policy §4.7 and §7, GDPR Policy §3.7 and §8.4 (canonical and mirror), Art. 30 PA-2, `compliance-posture.md`, and Addendum §§1–3 above checks accurately against the implementing code in the worktree: `RECONCILER_INTERVAL_MS` (5 minutes), `startWorkspaceTreeErasureReconciler` (immediate startup tick plus interval), `reapIfOwnerGone`, and `finalizeWorkspaceTreeErasure` in `apps/web-platform/server/workspace-tree-erasure-reconciler.ts`; `reapWorkspaceTenantArtifacts`, `deleteWorkspace` (`reapWorkspace` with `tenantArtifacts: false`), `isOrphanOf`, `isDsarExportTempOf`, `transcriptTargets`, `sessionTranscriptDirs`, `claudeProjectSlug`, and `abortAndEvictWorkspaceSemanticIndex` in `apps/web-platform/server/workspace.ts`; `deleteAccount` (`recordWorkspaceTreeErasureRequestWithRetry` and `reapWorkspaceTenantArtifacts`) in `apps/web-platform/server/account-delete.ts`; `runOrphanSweep`, `ORPHAN_MIN_AGE_MS` (1 hour), and `UUID_RE` in `apps/web-platform/server/workspace-tree-orphan-sweep.ts`; `loadHostRoster` (`SOLEUR_HOST_ROSTER`) in `apps/web-platform/server/host-roster.ts`; and `FINDING_ISSUES=(13364 13365)` in `scripts/cf-lb-predispatch-audit-check.sh`.
- **Preconditions and rulings satisfied verbatim:** All five CLO L2 preconditions on `#13364`, AC-P5 (`#13559`, closed via PR `#13561`), and the review-round rulings (`R-L2-DPD-r1` Dec 4 directory-check exclusions, `R-L2-SEMANTIC-r1` distinction between cross-host account deletion and host-local whole-workspace deletion outside account deletion, and `R-L2-AUDIT-CODE-SYMBOLS` for `SOLEUR_HOST_ROSTER` and `isOrphanOf`-scoped orphan patterns) are satisfied verbatim. Zero `[DRAFT — pending CLO/counsel review` markers are added in the diff.
- **Lockstep, SHA pins, untouched invariants, and append-only record verified:** Every changed body line is byte-identical between canonical and Eleventy mirrors; all three mirror hero dates read `Effective February 20, 2026 | Last Updated December 7, 2026`; `LEGAL_DOC_SHAS` match the raw bytes of all eight canonical legal docs; `TC_VERSION` stays `2.6.1` with `TC_DOCUMENT_SHA`, `docs/legal/terms-and-conditions.md` §14.1b, `apps/web-platform/components/settings/delete-account-dialog.tsx`, `apps/web-platform/lib/legal/account-deletion-copy.ts`, and `knowledge-base/legal/audits/2026-12-counsel-review-13311.md` untouched (CPO C3 / `R-L2-DIALOG-TC` discharged; co-member UI copy stays on `#13419`). This audit file is strictly append-only (0 lines modified or deleted in the signed frontmatter or signed body above this addendum). All read-only legal CI gates (`check-tc-document-sha.sh`, `lint-legal-scope-block-placement.sh`, `lint-legal-mirror-drift-baseline.sh`, `lint-legal-registers.sh`, and `probe-legal-corpus-truth.sh`) pass with 0 violations and 0 new drift (non-blocking pre-existing `#7465` 67-line drift advisory unchanged).
- **In-PR condition — Merge-Date Condition (1):** PR `#13664` merges on `2026-12-07` UTC. If merge slips past `2026-12-07` UTC, re-date only the newly added publication and amendment dates (`December 7, 2026`, `2026-12-07`, `addendum_2026_12_07`, and PA-2's `Authority:` heading reference) across canonical docs, Eleventy mirrors, mirror hero lines, Art. 30 PA-2, `compliance-posture.md`, and this addendum, re-pin `LEGAL_DOC_SHAS`, and re-run all legal CI gates before merge; fixed historical dates (`March 18, 2026`, `November 5, 2026`, `December 4, 2026`, and historical `**Amended:** December 3, 2026` notices) never move.

*Recorded 2026-12-07 by `soleur:legal:clo` as the Phase 5.5 internal counsel-review attestation for PR `#13664` (Soleur-as-tenant-zero v1 posture; the operator retains an optional veto). External counsel re-review follows the frontmatter re-evaluation triggers of this audit and of `knowledge-base/legal/audits/2026-12-counsel-review-13311.md`. Draft material for counsel review, not legal advice.*

---

## Addendum — 2026-12-07 (PR #13678; docs PR-B — #13366 & #13390 discharge)

**Conditioned on the merge of PR #13678.** Every discharge, status change, and publication record in this addendum fires on the merge of PR #13678 (closing `#13366` and `#13390`). If PR #13678 closes unmerged, this addendum is void. Existing frontmatter keys and all sections above remain verbatim as the signed historical record.

### 1. Preconditions verified for `#13366` (PA-36 `(h)` / D33 / D37) & `#13390` discharge

1. **PR `#13387` merged and deployed to both serving web hosts:** `8301f2a57f364ca0f2d6193f0532bffe673a146c` merged `2026-12-04T14:57:05Z` and deployed to both `soleur-web-platform` and `soleur-web-2` on **December 4, 2026** (release run `47359980662`; migrations 195–197 applied; `/health` serving `8301f2a57f`).
2. **Export code behavior verified by symbol:** `resolveDsarWorkspaceSource`, `withDsarWorkspaceSource`, `storeDisabledVerdict`, `materializeExportTrees`, and `WorkspaceSourceUnavailableError` in `apps/web-platform/server/dsar-workspace-source.ts`; `resolveDsarWorkspacePath`, `ManifestRoot` (`workspace_source`, `uncommitted_changes_not_included`, `workspace_aliases`, `workspace_source_reason`, `co_member_worktrees_excluded`), `renderDsarExportReadme`, `dsarFailureReasonFor`, `sendJobEmailBounded`, and `runExport` in `apps/web-platform/server/dsar-export.ts`; and `DSAR_FAILURE_COPY.workspace_source_unavailable` / `sendDsarExportFailedEmail` in `apps/web-platform/server/notifications.ts`.
3. **Post-deploy count-only export read recorded (`0` rows):** `#13366` `issuecomment-7480822635` (`2026-12-07T11:36Z`, count-only PostgREST `Prefer: count=exact`, `Range: 0-0`, no row content, no SSH): `public.dsar_export_jobs` = **0 rows** total; WORM 24-month `public.dsar_export_audit_pii` = **0 rows** total (neither table deletes rows on account erasure per migration `041_dsar_export_jobs.sql`); positive control `public.users` = **23 rows**. Conclusive `0`-account affected population during `2026-11-05`–`2026-12-04` and post-deploy through `2026-12-07`.
4. **AC-P5 Sentry rule and gap count closed:** `#13559` (`dsar_workspace_source_unavailable`) closed via PR `#13561` (rule live `2026-12-06T04:41:53Z`, `apply-sentry-infra` run `47609392036`); `#13601` closed `2026-12-06` (`issuecomment-7451720641`: `0` `workspace_source_unavailable` job rows, `0` `op:dsar-workspace-source-unavailable` Sentry events, `0` `pin_fault` events in the `2026-12-04T14:57Z`–`2026-12-06T04:41:53Z` unpaged window; discharges `2026-12-counsel-review-13559.md` trigger 2 without firing triggers 1 or 3 and without editing that signed record).
5. **CTO failed-email Sentry mirror landed in PR `#13678`:** failed `sendDsarExportFailedEmail` (missing email address or Resend error) and thrown errors in `sendJobEmailBounded` are mirrored to Sentry via `reportSilentFallback` / `warnSilentFallback` with zero email-address interpolation and unit-test coverage, making the `"we email you"` failure statement operationally observable (with `knowledge-base/engineering/operations/runbooks/dsar-export-failed-job.md` updated in lockstep).

### 2. Scope discharged on merge of PR `#13678`

- **PA-36 `(h)` / D33 / D37 and `#13366`:** discharged and closed (`Closes #13366`).
- **`#13390` (re-offer tracker):** discharged and closed (`Closes #13390` per CLO ruling `R-L4-13390`) because the `2026-11-05`–`2026-12-04` defect window is permanently closed and the post-deploy count-only read across `dsar_export_jobs` and WORM `dsar_export_audit_pii` proves `0` affected accounts (`0` emails owed).
- **Published legal disclosures & register (canonical + Eleventy mirrors + `LEGAL_DOC_SHAS` re-pin x3):**
  - CLO `R-L4-EXPORT` replacement in DPD §5.3(a), Privacy Policy §8.1, and GDPR Policy §5.3 (present-tense behavior anchored at `December 4, 2026`, verbatim CLO `2026-12-06` Art. 12(3) sentence `"We will still answer your original request within one month of receiving it."`, historical `November 5, 2026`–`December 4, 2026` defect window, and `December 7, 2026` count-only check + standing `<legal@jikigai.com>` contact fallback).
  - CLO `R-L4-SIBLING-SWEEP` across DPD §2.3(l), §2.3(ak), §5.3(a) parent bullet & exclusion list; Privacy Policy §4.7 (both hosted KB semantic search and Right of access / portability); GDPR Policy §3.7 (both Data-subject-rights fulfilment and hosted KB semantic search) & §5.3 parent bullet (canonical + mirrors), plus append-only `Superseded` markers in Art. 30 PA-36 `(h)` and PA-2 (`#13311` amendment). Updates the `#13311` export-qualification cross-references without modifying `knowledge-base/legal/audits/2026-12-counsel-review-13311.md`.
  - Five L7 export-temp-copy sentences (`DPD §4.2/§6.4`, `PP §5.7/§11`, `GP §2.2`) intentionally kept untouched while `#13365` stays OPEN.
- **T&C, `TC_VERSION`, and Privacy Settings UI (`R-L4-AUDIT-CLOSE`):** `docs/legal/terms-and-conditions.md`, `TC_VERSION` (`2.6.1`), `TC_DOCUMENT_SHA`, `apps/web-platform/app/(dashboard)/dashboard/settings/privacy/page.tsx`, `apps/web-platform/components/settings/dsar-export-dialog.tsx`, and `apps/web-platform/components/settings/dsar-export-job-list.tsx` verified accurate with no edit required.

### 3. Scope that stays OPEN (NOT discharged by PR `#13678`)

- `#13350` (PA-36 `(f)` retention, class (ii) LIA, `(g)`/`(h)` re-run, external counsel Q1–Q4)
- `#13351` (web-2 pool / weight-gate / operational follow-up)
- `#13352` (web-2 weight-0 request-driven row alert instrument and D32 triggers — `#13366` limb superseded in `compliance-posture.md`, row remains OPEN)
- `#13365` (working copies, agent conversation-resume records, and export temp copies on each web server's unencrypted system disk; non-overwrite on delete; docs PR-C)
- `#13388` (orphan-sweep live reap arm)
- `#13389` (follow-up from PR `#13387`)
- `#13418` (erasure when the last remaining member of a shared workspace leaves)
- `#13419` (shared-workspace / co-member copy in Delete Account dialog, `account_delete_initiate`, and login notice)
- `#13453` (`accept_workspace_invitation` RPC intended-invitee check when invitee email is NULL + revocation at anonymisation)
- **Permanent CLO condition (unchanged):** removing a serving web host from `SOLEUR_HOST_ROSTER` / the serving fleet requires an Art. 5(2) destruction/decommission record before retirement.

### 4. Pre-merge condition — Merge-Date Condition (1)

PR `#13678` is drafted for merge on `2026-12-07` UTC. If merge slips past `2026-12-07` UTC, re-date **only** the newly added publication and amendment dates (`**Last Updated:**`, Eleventy mirror hero lines, inline `amended December 7, 2026` tags, `2026-12-07` register/posture/addendum headers, and the `addendum_2026_12_07_pr_b` frontmatter key) to the actual UTC merge date, re-pin `LEGAL_DOC_SHAS`, and re-run all five legal CI gates before merge. Fixed historical and measurement dates (`November 5, 2026`, `December 2, 2026`, `December 4, 2026`, `December 6, 2026`, `"A count-only check on December 7, 2026"`, and all `**Amended:** December 3, 2026` / `Previous:` entries) never move. Ship-time CLO attestation runs on the final PR `#13678` diff at Phase 5.5.

### 5. Ship-time attestation

**Verdict: DISCHARGED, conditioned on the merge of PR `#13678` (with standalone `Closes #13366` and `Closes #13390` lines in the PR body) and Merge-Date Condition (1) below.** On `2026-12-07` UTC, the `soleur:legal:clo` agent audited the full `origin/main...21ba965499` diff on PR `#13678` (docs PR-B, closing `#13366` and `#13390` + CTO Sentry email-failure mirror; `brand_survival_threshold: single-user incident`) across all changed legal, SHA-pin, register, posture, audit, server-code, test, and runbook files: `docs/legal/{data-protection-disclosure,privacy-policy,gdpr-policy}.md`, their Eleventy mirrors in `plugins/soleur/docs/pages/legal/`, `apps/web-platform/lib/legal/legal-doc-shas.ts`, `knowledge-base/legal/{article-30-register,compliance-posture}.md`, this file, `apps/web-platform/server/{notifications,dsar-export}.ts`, `apps/web-platform/test/{dsar-notifications,dsar-export-workspace-source}.test.ts`, and `knowledge-base/engineering/operations/runbooks/dsar-export-failed-job.md`.

- **Code, observability, and disclosure accuracy verified by symbol:** Every statement across DPD §5.3(a), §2.3(l), and §2.3(ak), Privacy Policy §8.1 and §4.7, GDPR Policy §5.3 and §3.7 (canonical and mirror), Art. 30 PA-36 `(h)` and PA-2, `compliance-posture.md`, `dsar-export-failed-job.md`, and Addendum §§1–3 above checks accurately against the implementing code in the worktree: `resolveDsarWorkspaceSource`, `withDsarWorkspaceSource`, `storeDisabledVerdict`, `materializeExportTrees`, `WorkspaceSourceUnavailableError`, `UNAVAILABLE_OP`, `DSAR_EXPORT_TEMP_MAX_AGE_MS`, and `DSAR_EXPORT_TEMP_REAPER_INTERVAL_MS` in `apps/web-platform/server/dsar-workspace-source.ts`; `resolveDsarWorkspacePath`, `ManifestRoot` (`workspace_source`, `uncommitted_changes_not_included`, `workspace_aliases`, `workspace_source_reason`, `co_member_worktrees_excluded`), `renderDsarExportReadme`, `dsarFailureReasonFor`, `sendJobEmailBounded` (mirroring sync/async throws via `reportSilentFallback` as `op: "dsar-export-email-throw"` with `afterTimeout`, without a preceding `log.error` per `#8629`, and keeping `warnSilentFallback` as `op: "dsar-export-email-timeout"`), and `runExport` in `apps/web-platform/server/dsar-export.ts`; `DSAR_FAILURE_COPY.workspace_source_unavailable`, `sendDsarExportReadyEmail` (`op: "dsar-export-ready-email-missing-address"` and `op: "dsar-export-ready-email-send-error"` via `reportSilentFallback`), and `sendDsarExportFailedEmail` (`op: "dsar-export-failed-email-missing-address"` and `op: "dsar-export-failed-email-send-error"` via `reportSilentFallback`) in `apps/web-platform/server/notifications.ts`; and `reportSilentFallback` / `redactErrorForEmit` / `hashExtraUserId` (`userId` → `userIdHash` via `SENTRY_USERID_PEPPER`, ADR-029; zero email-address interpolation) in `apps/web-platform/server/observability.ts`. All 79 tests across `dsar-notifications.test.ts`, `dsar-export-workspace-source.test.ts`, and `dsar-export-runbook-vocabulary.test.ts` pass, and `dsar-export-failed-job.md` matches all five new email-failure ops in lockstep while preserving `"do not assume the user was told"`.
- **Preconditions and binding rulings satisfied verbatim:** All binding CLO rulings (`R-L4-EXPORT`, `R-L4-SIBLING-SWEEP`, `R-L4-13390`, and `R-L4-AUDIT-CLOSE`) and the verbatim CLO `2026-12-06` Art. 12(3) sentence (`"We will still answer your original request within one month of receiving it."`) are verified across all six published copies, with zero remaining stale working-copy export qualification pointers and zero `[DRAFT — pending CLO/counsel review` markers added in any legal, register, posture, audit, code, or runbook file.
- **Lockstep, SHA pins, untouched invariants, and append-only record verified:** Every changed line in `docs/legal/{data-protection-disclosure,privacy-policy,gdpr-policy}.md` is byte-identical to its Eleventy mirror in `plugins/soleur/docs/pages/legal/`; all three mirror hero lines read `Effective February 20, 2026 | Last Updated December 7, 2026`; `LEGAL_DOC_SHAS` match the raw bytes of all eight canonical legal docs; all five L7 export-temp-copy sentences (`DPD §4.2/§6.4`, `PP §5.7/§11`, `GP §2.2`, `ref #13366`) remain untouched while `#13365` stays OPEN; `TC_VERSION` stays `2.6.1` with `TC_DOCUMENT_SHA`, `docs/legal/terms-and-conditions.md`, `/dashboard/settings/privacy` UI (`page.tsx`, `dsar-export-dialog.tsx`, `dsar-export-job-list.tsx`), `knowledge-base/legal/audits/2026-12-counsel-review-13311.md`, and `knowledge-base/legal/audits/2026-12-counsel-review-13559.md` untouched (and no new `2026-12-counsel-review-13366.md` created). This audit file is strictly append-only (0 lines modified or deleted in the signed frontmatter or signed body above this addendum). All five read-only legal CI gates (`check-tc-document-sha.sh`, `lint-legal-scope-block-placement.sh`, `lint-legal-mirror-drift-baseline.sh`, `lint-legal-registers.sh`, and `probe-legal-corpus-truth.sh`) exit `0` with 0 violations and 0 new drift (pre-existing `#7465` 67-line drift advisory unchanged).
- **In-PR condition — Merge-Date Condition (1):** Satisfied for `2026-12-07` UTC. If merge slips past `2026-12-07` UTC, re-date only the newly added publication and amendment dates (`**Last Updated:**`, Eleventy mirror hero lines, inline `amended December 7, 2026` tags, `2026-12-07` register/posture/addendum headers, and the `addendum_2026_12_07_pr_b` frontmatter key) to the actual UTC merge date, re-pin `LEGAL_DOC_SHAS`, and re-run all five legal CI gates before merge; fixed historical and measurement dates (`November 5, 2026`, `December 2, 2026`, `December 4, 2026`, `December 6, 2026`, `"A count-only check on December 7, 2026"`, and all `**Amended:** December 3, 2026` / `Previous:` entries) never move.

*Recorded 2026-12-07 by `soleur:legal:clo` as the Phase 5.5 internal counsel-review attestation for PR `#13678` (Soleur-as-tenant-zero v1 posture; the operator retains an optional veto). External counsel re-review follows the frontmatter re-evaluation triggers of this audit and of `knowledge-base/legal/audits/2026-12-counsel-review-13311.md` and `knowledge-base/legal/audits/2026-12-counsel-review-13559.md`. Draft material for counsel review, not legal advice.*

---

## Addendum — 2026-12-08 (PR #13704; docs PR-C — Finding A / #13365 discharge)

**Conditioned on the merge of PR #13704 (docs PR-C).** Every discharge, status change, and publication record in this addendum fires on the merge of PR #13704 (closing `#13365`). If PR #13704 closes unmerged, this addendum is void. Existing frontmatter keys and all sections above remain verbatim as the signed historical record.

### 1. Preconditions verified for Finding A (D27 / D38 / CLO L3 / L7) & `#13365` discharge

1. **PR-3a (`#13677`) & PR-3b (`#13701`) merged and deployed to both serving web hosts:** PR-3a (`#13677`, `52b4e703555e9a7dcb7b302e79c91c9f1c0f6e61`, merged `2026-12-07T15:41:55Z`; `apply-deploy-pipeline-fix.yml` run `47857249596` `success`, `workspaces-luks-verify` run `47864713602` `success`) + PR-3b (`#13701`, `8971711fe31f4ea5063b603b475485683f3e43f1`, merged `2026-12-07T23:05:46Z`, deployed `December 7, 2026` via `Web Platform Release` run `47941271063` green on `deploy` + `live-verify` + `verify-peer-deploy`, `Apply web-platform infra` run `47940896148` `success`, `Apply sentry infra` run `47940895945` `success`, `deploy-arm.sh served 8971711fe3` -> `CONTAINS BUILD_SHA=8971711fe31f4ea5063b603b475485683f3e43f1`) bind-mount disjoint sibling per-container-generation directories on `/dev/mapper/workspaces` (`/mnt/data/worktrees/<gen>/worktrees` → `/var/lib/soleur/worktrees` and `<gen>/claude` → `/home/soleur/.claude`, with `claude/projects` pre-created `1001:1001 0700`) in `apps/web-platform/infra/ci-deploy.sh` and `apps/web-platform/infra/cloud-init.yml`, with host-side `findmnt` deploy gating before canary and swap, post-swap generation reaping, and unconditional `NODE_ENV=production` `/internal/readyz` 4-boolean enforcement (`apps/web-platform/server/readiness.ts`, independent of `GIT_DATA_STORE_ENABLED`, failing closed HTTP 503 with per-reason 15-min rate-limited Sentry `workspaces-luks-drift`).
2. **Live deploy evidence verified on BOTH `soleur-web-platform` and `soleur-web-2` (no SSH):**
   - **`soleur-web-platform` (`web-1`, container `beb22e978aff`, `2026-12-07T23:19:02Z`–`23:19:21Z`, Better Stack):** all 8 `WORKTREES_LUKS_CHECK: ok` phases (`source=/dev/mapper/workspaces`); `2026-12-07T23:19:12.042639Z` `WORKTREES_LUKS_CANARY: ok http=200 worktrees_on_luks=true worktrees_writable=true transcripts_on_luks=true transcripts_writable=true gen=canary-20261207T231902Z-2244488` (explicitly not `probe_absent`); `2026-12-07T23:19:19.116251Z` `WORKTREES_REAP: mode=except target=prod-20261207T231902Z-2244488 reaped_count=2 freed_bytes=838877184` (zero `WORKTREES_REAP_WARN`); `2026-12-07T23:19:21.222321Z` (`app_container`) `worktrees_luks_probe enforced=1 host=web-1 worktrees_on_luks=true worktrees_writable=true transcripts_on_luks=true transcripts_writable=true workspaces_writable=true workspaces_populated=true`.
   - **`soleur-web-2` (`web-2`, container `17ff763fd062`, `2026-12-07T23:20:38Z`–`23:20:52Z`, Better Stack):** all 8 `WORKTREES_LUKS_CHECK: ok` phases (`source=/dev/mapper/workspaces`); `2026-12-07T23:20:46.041082Z` `WORKTREES_LUKS_CANARY: ok http=503 worktrees_on_luks=true worktrees_writable=true transcripts_on_luks=true transcripts_writable=true gen=canary-20261207T232038Z-1062294` (explicitly not `probe_absent`); `2026-12-07T23:20:50.826073Z` `WORKTREES_REAP: mode=except target=prod-20261207T232038Z-1062294 reaped_count=2 freed_bytes=49152` (zero `WORKTREES_REAP_WARN`); `2026-12-07T23:20:52.461457Z` (`app_container`) `worktrees_luks_probe enforced=1 host=web-2 worktrees_on_luks=true worktrees_writable=true transcripts_on_luks=true transcripts_writable=true workspaces_writable=true workspaces_populated=false`.
   - **Sentry (`jikigai-eu` / `web-platform`):** `0` new `workspaces-luks-drift` (`feature:workspaces-luks op:workspaces-luks-drift`) events on either host after deploy (sole historical issue `135268270`, `lastSeen: 2026-09-30T11:48:57Z`). Note on `web-2` behavior: while `workspaces_populated=false`, `readiness.ts` stays silent on `workspaces-luks-drift` only when all 4 LUKS checks are `true` (while returning HTTP 503 on `/internal/readyz` and emitting `worktrees_luks_probe`); if any of the 4 LUKS checks fail on `web-2`, `readiness.ts` DOES emit rate-limited `workspaces-luks-drift` alerts.
3. **Read 1 — Hetzner snapshots & backups (`#13365` comment 3, `2026-12-07T11:36Z`, Hetzner Cloud API, no SSH):** `GET /v1/images?type=snapshot` → `snapshot_count=0`; `GET /v1/images?type=backup` → `backup_count=0`; `soleur-web-platform` (`123931471`, created `2026-03-17`) and `soleur-web-2` (`178132793`, created `2026-11-28`) both read `backup_window=null` (`backups = false` in Terraform) and `0` snapshot/backup actions in Hetzner's retained action history. *Honest evidentiary boundary:* the Hetzner API enumerates currently existing snapshots/backups and retained action history; it cannot independently prove whether an ad-hoc snapshot was created and deleted outside Hetzner's retained action window (though backups were never enabled in Terraform and no automated snapshot workflow exists).
4. **Read 2 — Redeploy checkpoint `inflight-checkpoint.ts` (`#13365` comment 2, `2026-12-03`) & CLO Art. 4(12) / Art. 33 / Art. 34 determination:** `apps/web-platform/server/inflight-checkpoint.ts` saves uncommitted in-flight edits only to a local git ref (`refs/checkpoints/<conversationId>`) and `apps/web-platform/server/git-data-replication.ts` pushes only `refs/soleur/worktrees/<id>/heads/*` and `/tags/*` (not `refs/checkpoints/*`), so uncommitted changes at container redeploy or host replace are discarded. **CLO determination (`R-L3-CHECKPOINT-ART412`):** **NO personal-data breach under Art. 4(12), NO Art. 33 notification, NO Art. 34 communication.** Planned redeploys and the controller-authorized `2026-11-16` `soleur-web-2` replace are intentional lifecycle operations (not a breach of security). For `2026-11-16` specifically, zero arms-length accounts existed (owner workspace `0b53517b` with two owner-classified team members), committed state replicated to PA-36, conversation messages persisted in Supabase, and the last measured user-driven turn in Serve 1 was `2026-11-09T20:35Z` (~7 days before the drained replace); whether any uncommitted local checkpoint existed on `2026-11-16` remains unmeasured, but even assuming an uncommitted owner scratch edit was discarded, risk to natural persons' rights and freedoms is nil/unlikely. This resolves the second INCONCLUSIVE limb of §5 item 5 above (no new breach-register entry required). Prospectively, non-replication of `refs/checkpoints/*` is an ephemeral-durability limitation, not a breach; non-blocking follow-up before first arms-length multi-host GA to either replicate `refs/checkpoints/*` or scope `CHECKPOINT_REFUSED_MESSAGE` so it does not imply cross-redeploy durability.
5. **CLO L7 & `os.tmpdir()` scope verified:** Container `/tmp` is mounted RAM-backed `--tmpfs /tmp:rw,nosuid,nodev,size=256m` in both `ci-deploy.sh` and `cloud-init.yml` (host swap posture unmeasured), so `buildArchiveToDisk` ZIP staging (`os.tmpdir()/dsar-exports`), `pdf-linearize.ts`, and `inflight-checkpoint.ts` temp indexes do not write to the unencrypted system disk. CLO L7 covers `<raw WORKTREE_ROOT>/.dsar-export-<workspace_id>-<uuid>` (`dsar-workspace-source.ts`), now on `/dev/mapper/workspaces`.

### 2. Scope discharged on merge of PR #13704 (docs PR-C)

- **Finding A (D27 / D38 / CLO L3 / L7) and `#13365`:** discharged and closed (`Closes #13365` in PR `#13704` body).
- **`knowledge-base/legal/audits/2026-12-counsel-review-13311.md` trigger #3:** PR `#13704` discharges **trigger #3** of `knowledge-base/legal/audits/2026-12-counsel-review-13311.md` (`#13365` relocation of `WORKTREE_ROOT` onto LUKS) without modifying that signed record.
- **`scripts/cf-lb-predispatch-audit-check.sh` `FINDING_ISSUES=(13364 13365)`:** both issues are now **CLOSED** (`findings_closed=1`), so future `cf-lb-overlay.yml mode=serve` pre-dispatch audits emit `findings=closed` and no longer require the temporary `finding_a`, `finding_b`, or `d39_read` acceptance keys. (A single-use CLO pre-dispatch audit under `#13351` and the `NO_BYPASS_ISSUES=(13389)` product blocker still gate any `mode=serve` dispatch.)
- **Published legal disclosures, ledger, and register (canonical + Eleventy mirrors + `LEGAL_DOC_SHAS` re-pin x3):**
  - CLO `R-L3-AT-REST-REVERT` across DPD §4.2, §6.4, §10.3(b), §2.3(ak); Privacy Policy §5.7, §11, §4.7, §7; GDPR Policy §2.2, §3.7, §8.4 (canonical + mirrors; mirror hero lines read `Last Updated December 8, 2026`), preserving the `#8624` host-held-passphrase qualification verbatim, all three historical unencrypted windows (`November 5, 2026`–`December 7, 2026`, `March 18, 2026`–`December 7, 2026`, `December 4, 2026`–`December 7, 2026`), D38 historical system-disk non-overwrite residue, and accurate present-tense non-overwrite wording for freed blocks on the encrypted volume. Updates the `#13311` semantic search encryption/non-overwrite clauses without modifying `knowledge-base/legal/audits/2026-12-counsel-review-13311.md`.
  - `scripts/encryption-posture-ledger.json` (CTO `R-PR3C-LEDGER-LUKS` + CLO `R-L3-LEDGER`): `web_host.container_writable_layer` is converted (not deleted) from `plaintext-exception` to `mechanism: luks`, `kind: guest-luks-volume`, with a schema-validated, fail-closed `bind_mounted_onto` object (`mapper: workspaces`, `stores: ["hcloud_volume.workspaces_luks", "hcloud_volume.workspaces"]`, `mount_points` verified against `ci-deploy.sh` and `cloud-init.yml`, `enforced_by` verified against `ci-deploy.sh` and `readiness.ts`), added to `non_iac_stores`, `disclosed_as: docs/legal/data-protection-disclosure.md:kept on that server's **LUKS-encrypted volume**`, and `live_verification: available` (ratcheting `live_coverage_floor` from `3` to `4`), with full PR-3a/3b live evidence, `#8624`, D38, `--tmpfs /tmp`, and `web-2` `readiness.ts` honesty notes; `hcloud_volume.workspaces_luks` and `hcloud_volume.workspaces` carry matching `#13365` cross-references.
  - Append-only Art. 30 PA-1 `(g)`, PA-2 `(g)` (plus `#13311` amendment blockquote), and PA-36 `(g)` markers and `compliance-posture.md` closure of `#13365` + `#13352` `#13365`-limb `Superseded` marker.
- **Standing D38 historical-residue end-event (recorded, non-blocking):** pre-`2026-12-07` unoverwritten system-disk blocks clear on each host's next server replace (`soleur-web-platform` `123931471`, created `2026-03-17`; `soleur-web-2` `178132793`, created `2026-11-28`); zero arms-length accounts existed in the historical windows and the public notices disclose this residue.
- **T&C and `TC_VERSION`:** `docs/legal/terms-and-conditions.md`, `TC_VERSION` (`2.6.1`), and `TC_DOCUMENT_SHA` untouched.

### 3. Scope that stays OPEN (NOT discharged by PR #13704)

- **External-counsel trigger #1 of `knowledge-base/legal/audits/2026-12-counsel-review-13311.md` (still OPEN / armed):** enabling `kb-semantic-search` for any first arms-length customer account outside Soleur-as-tenant-zero / Jikigai operator workspaces (alongside triggers #2, #5, #6, and #7 of `2026-12-counsel-review-13311.md` and the `#13173` D31 external-counsel trigger) remains **OPEN / armed** and is NOT discharged by closing `#13364`, `#13365`, or `#13366`.
- `#13350` (PA-36 `(f)` retention, class (ii) LIA, `(g)`/`(h)` re-run, external counsel Q1–Q4)
- `#13351` (web-2 pool / weight-gate / operational follow-up — single-use CLO pre-dispatch audit remains required for `cf-lb-overlay.yml mode=serve`)
- `#13352` (web-2 weight-0 request-driven row alert instrument and D32 triggers — `#13365` limb superseded in `compliance-posture.md`, row remains OPEN)
- `#13388` (orphan-sweep live reap arm)
- `#13389` (product blocker in `NO_BYPASS_ISSUES` from PR `#13387`)
- `#13418` (erasure when the last remaining member of a shared workspace leaves)
- `#13419` (shared-workspace / co-member copy in Delete Account dialog, `account_delete_initiate`, and login notice)
- `#13453` (`accept_workspace_invitation` RPC intended-invitee check when invitee email is NULL + revocation at anonymisation)
- **Permanent CLO condition (unchanged):** removing a serving web host from `SOLEUR_HOST_ROSTER` / the serving fleet requires an Art. 5(2) destruction/decommission record before retirement.

### 4. Pre-merge condition — Merge-Date Condition (1)

PR `#13704` (docs PR-C) is dated `2026-12-08` UTC for publication and amendment (Merge-Date Condition (1) applied after UTC midnight rollover from the initial `2026-12-07` draft), updating **only** newly added publication and amendment dates (`**Last Updated:**`, Eleventy mirror hero lines, inline `Updated/Amended` tags, register/posture/addendum headers, and the `addendum_2026_12_08_pr_c` frontmatter key) while preserving the verified PR-3b deploy & behavior-change date (`December 7, 2026` / `2026-12-07`) verbatim for `"Since December 7, 2026"` / `"until December 7, 2026"` / `"before December 7, 2026"` windows and live deploy timestamps. If merge slips past `2026-12-08` UTC, apply the same rule to move only those publication and amendment dates to the actual UTC merge date, re-pin `LEGAL_DOC_SHAS`, and re-run all five legal CI gates plus `scripts/lint-encryption-posture.py` before merge. Fixed historical and deploy dates (`March 18, 2026`, `November 5, 2026`, `December 2, 2026`, `December 3, 2026`, `December 4, 2026`, `December 7, 2026`, and all `Previous:` entries) never move. Ship-time CLO attestation runs on the final PR `#13704` diff at Phase 5.5.

### 5. Ship-time attestation

**Verdict: DISCHARGED, conditioned on the merge of PR `#13704` (with a standalone `Closes #13365` line in the PR body) and Merge-Date Condition (1) below.** On `2026-12-08` UTC, the `soleur:legal:clo` agent audited the full `origin/main...50ead0a87a` diff on PR `#13704` (docs PR-C, closing `#13365`; `brand_survival_threshold: single-user incident`) across all changed legal, SHA-pin, register, posture, audit, ledger, schema, and linter files: `docs/legal/{data-protection-disclosure,privacy-policy,gdpr-policy}.md`, their Eleventy mirrors in `plugins/soleur/docs/pages/legal/`, `apps/web-platform/lib/legal/legal-doc-shas.ts`, `knowledge-base/legal/{article-30-register,compliance-posture}.md`, this file, `scripts/encryption-posture-ledger.json`, `scripts/encryption-posture-ledger.schema.json`, `scripts/lint-encryption-posture.py`, `scripts/lint-encryption-posture.test.sh`, and `scripts/lib/test-affected-paths.sh`.

- **Verified live deploy evidence (`R-L3-MERGE-GATE` items 1–4) and code-symbol accuracy:** PR-3a (`#13677`, `52b4e70355`, `apply-deploy-pipeline-fix.yml` run `47857249596`, `workspaces-luks-verify` run `47864713602`) and PR-3b (`#13701`, `8971711fe3`, `Web Platform Release` run `47941271063`, `apply-web-platform-infra` run `47940896148`, `apply-sentry-infra` run `47940895945`) evidence — all 8 `WORKTREES_LUKS_CHECK: ok` phases (`source=/dev/mapper/workspaces`), `WORKTREES_LUKS_CANARY: ok` (explicitly not `probe_absent`; `http=200` on `web-1`, `http=503` on `web-2`), `WORKTREES_REAP` (`reaped_count=2` on both hosts, zero `WORKTREES_REAP_WARN`), and `worktrees_luks_probe enforced=1` with all 4 LUKS booleans (`worktrees_on_luks`, `worktrees_writable`, `transcripts_on_luks`, `transcripts_writable`) `true` on BOTH `soleur-web-platform` (`beb22e978aff`, `2026-12-07T23:19:02Z`–`23:19:21Z`) and `soleur-web-2` (`17ff763fd062`, `2026-12-07T23:20:38Z`–`23:20:52Z`), plus `0` new Sentry `workspaces-luks-drift` events post-deploy — is accurately recorded in `scripts/encryption-posture-ledger.json`, `article-30-register.md`, `compliance-posture.md`, and this file. Implementing symbols (`verify_worktrees_luks_mount`, `WORKTREES_LUKS_EXPECTED_SOURCE`, `WORKTREES_LUKS_CHECK`, `WORKTREES_LUKS_CANARY`, `WORKTREES_REAP`, and `--tmpfs /tmp:rw,nosuid,nodev,size=256m` in `apps/web-platform/infra/ci-deploy.sh` and `cloud-init.yml`; `worktrees_on_luks`, `worktrees_writable`, `transcripts_on_luks`, `transcripts_writable`, `worktrees_luks_probe`, and `workspaces-luks-drift` in `apps/web-platform/server/readiness.ts`; `refs/checkpoints/` in `apps/web-platform/server/inflight-checkpoint.ts`; `refs/soleur/worktrees/` in `apps/web-platform/server/git-data-replication.ts`; and `FINDING_ISSUES=(13364 13365)` / `NO_BYPASS_ISSUES=(13389)` in `scripts/cf-lb-predispatch-audit-check.sh`) check accurately against the worktree.
- **Finding A (`#13365`), `R-PR3C-LEDGER-LUKS`, both reads, and `#13311` trigger accounting verified:** Finding A (`D27` / `D38` / CLO `L3` / `L7` / `#13365`), `R-L3-MERGE-GATE`, `R-L3-AT-REST-REVERT`, `R-L3-LEDGER`, `R-PR3C-LEDGER-LUKS`, and `R-L3-CHECKPOINT-ART412` are satisfied verbatim. In `scripts/encryption-posture-ledger.json`, `web_host.container_writable_layer` is converted (not deleted) from `plaintext-exception` to `mechanism: luks` (`kind: guest-luks-volume`) with fail-closed `bind_mounted_onto` (`mapper: workspaces`, `stores: ["hcloud_volume.workspaces_luks", "hcloud_volume.workspaces"]`), added to `non_iac_stores`, and ratchets `live_coverage_floor` from `3` to `4`; `python3 scripts/lint-encryption-posture.py --repo-sweep` exits `0` (`24 stores, 18 connections, 0 unledgered, 0 failing checks -> PASS`). Both `#13365` reads are accurately recorded with honest evidentiary boundaries: Read 1 (Hetzner Cloud API `2026-12-07T11:36Z`, `#13365` comment 3: `snapshot_count=0`, `backup_count=0`, `backup_window=null`, `0` retained snapshot/backup actions) and Read 2 (`inflight-checkpoint.ts`, `#13365` comment 2: local-only `refs/checkpoints/*`, CLO `R-L3-CHECKPOINT-ART412` no Art. 4(12) personal-data breach and no Art. 33/34 duty, resolving §5 item 5's second INCONCLUSIVE limb). Trigger #3 of `knowledge-base/legal/audits/2026-12-counsel-review-13311.md` is recorded discharged without modifying that signed record, while external-counsel trigger #1 (`kb-semantic-search` for any first arms-length customer account, alongside triggers #2/#5/#6/#7 and `#13173` D31) remains explicitly **OPEN / armed**. Zero `[DRAFT — pending CLO/counsel review` markers are added in the diff.
- **Lockstep, SHA pins, untouched invariants, and append-only record verified:** Every changed body line in `docs/legal/{data-protection-disclosure,privacy-policy,gdpr-policy}.md` is byte-identical to its Eleventy mirror in `plugins/soleur/docs/pages/legal/`; all three mirror hero lines read `Effective February 20, 2026 | Last Updated December 8, 2026`; `LEGAL_DOC_SHAS` match the raw SHA-256 bytes of all eight canonical legal docs; the `#8624` host-held-passphrase qualification, all three historical unencrypted windows (`November 5, 2026`–`December 7, 2026`, `March 18, 2026`–`December 7, 2026`, `December 4, 2026`–`December 7, 2026`), and D38 historical system-disk non-overwrite residue are preserved; `TC_VERSION` stays `2.6.1` with `TC_DOCUMENT_SHA`, `docs/legal/terms-and-conditions.md`, and `knowledge-base/legal/audits/2026-12-counsel-review-13311.md` untouched. This audit file is strictly append-only (0 lines modified or deleted in the signed frontmatter or signed body above this addendum). All five read-only legal CI gates (`apps/web-platform/scripts/check-tc-document-sha.sh`, `scripts/lint-legal-scope-block-placement.sh`, `scripts/lint-legal-mirror-drift-baseline.sh`, `scripts/lint-legal-registers.sh`, and `scripts/probe-legal-corpus-truth.sh`) plus `python3 scripts/lint-encryption-posture.py --repo-sweep` exit `0` with 0 violations and 0 new drift (pre-existing `#7465` 67-line drift advisory unchanged).
- **In-PR condition — Merge-Date Condition (1):** Satisfied for `2026-12-08` UTC (`date -u +%Y-%m-%d` = `2026-12-08`). All newly added publication and amendment dates (`**Last Updated:** December 8, 2026`, Eleventy mirror hero lines `Effective February 20, 2026 | Last Updated December 8, 2026`, inline `Updated/amended December 8, 2026, ref #13365`, register/posture/addendum headers, and `addendum_2026_12_08_pr_c`) read `2026-12-08` / `December 8, 2026`, while all verified PR-3b deploy and behavior-change dates (`Since December 7, 2026`, `until December 7, 2026`, `before December 7, 2026`, `since 2026-12-07`, `pre-2026-12-07`, live timestamps `2026-12-07T...`, and all `Previous:` / historical dates) remain fixed at `December 7, 2026` / `2026-12-07` and their original historical dates. If merge slips past `2026-12-08` UTC, re-date only those newly added publication and amendment dates to the actual UTC merge date, re-pin `LEGAL_DOC_SHAS`, and re-run all five legal CI gates plus `scripts/lint-encryption-posture.py --repo-sweep` before merge.

*Recorded 2026-12-08 by `soleur:legal:clo` as the Phase 5.5 internal counsel-review attestation for PR `#13704` (Soleur-as-tenant-zero v1 posture; the operator retains an optional veto). External counsel re-review follows the frontmatter re-evaluation triggers of this audit and of `knowledge-base/legal/audits/2026-12-counsel-review-13311.md` and `knowledge-base/legal/audits/2026-12-counsel-review-13559.md`. Draft material for counsel review, not legal advice.*

---

## Addendum — 2026-12-09 (Step 3 CLO destruction note — `#13388` live `mode=reap` verification & `#12986` serve)

**Conditioned on the merge of the `#13388` close-out PR (closing `#13388` and `#13844`).** Existing frontmatter keys and all sections above remain verbatim as the signed historical record (strictly append-only). Executed production activations and read-only Better Stack observations below are recorded as observed facts on `2026-12-09` UTC.

### 1. `#13388` Step 1–3 execution & Art. 5(2) destruction note (2026-11-08 backfill)

1. **Reviewed opt-in reap arm merged & deployed (`PR #13821`):** PR `#13821` (`d66776abf81cbcdeb915ad2cb44c962cb0695686`, merged `2026-12-09T17:45Z`, deployed `v0.429.0` via deploy arm `48366209628`) shipped the opt-in `WORKSPACE_TREE_ORPHAN_SWEEP_REAP === "true"` reap arm in `apps/web-platform/server/workspace-tree-orphan-sweep.ts` (default `false` / `mode=report_only`), routing every deletion solely through the Guard-5 chokepoint `reapIfOwnerGone` behind `workspace-tree-erasure-reconciler-paused` (fail-closed), `proveReapRoots()`, migration 197 `workspace_tree_erasure_owner_gone` (excluding any workspace with a `workspace_members` row per `#13418` item 2), and `holdsWorktreeLeaseFor`.
2. **Operator-authorized production activation (Step 2):** Following explicit per-command operator authorization in session on `2026-12-09`, `WORKSPACE_TREE_ORPHAN_SWEEP_REAP=true` was set in Doppler `soleur/prd` (verified via `doppler secrets get`) and redeployed to both serving hosts via `web-platform-release.yml` run `48384052986` (`v0.429.2`, `success` on both `deploy` / `web-1` and `verify-peer-deploy` / `web-2`; subsequent `main` release `v0.429.3`, `build=a90e84a5855cd5d09baa93f686b53051f6334333`, restarted `web-1` at `19:42:09Z` and `web-2` at `19:43:37Z` with `WORKSPACE_TREE_ORPHAN_SWEEP_REAP=true` active).
3. **Live `mode=reap` Better Stack verification (Step 3, read-only, no SSH, zero PII):** Ten minutes post-boot (`ORPHAN_SWEEP_FIRST_DELAY_MS`), all four `(web-1|web-2) x (workspaces|worktree)` pairs emitted clean `mode=reap` rows on `build=a90e84a5855cd5d09baa93f686b53051f6334333` (recorded on `#13388` `issuecomment-7563965462`):
   - `web-1` (`2026-12-09T19:52:08.574105Z`, `root=workspaces`): `scanned=10 owner_gone=0 reaped=0 skipped_live=0 not_gone=10 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes=`
   - `web-1` (`2026-12-09T19:52:08.574105Z`, `root=worktree`): `scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes=`
   - `web-2` (`2026-12-09T19:53:36.514645Z`, `root=workspaces`): `scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes=`
   - `web-2` (`2026-12-09T19:53:36.514645Z`, `root=worktree`): `scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes=`
4. **Destruction disposition & evidentiary boundary:** Across both serving hosts (`soleur-web-platform` / `web-1` and `soleur-web-2` / `web-2`), **zero** orphaned workspace trees existed under `WORKSPACES_ROOT` or `WORKTREE_ROOT` for deleted accounts from the `2026-11-08` backfill window (`owner_gone=0`, `reaped=0`, `reap_failed=0`, `errors=0`, `hash_prefixes=` empty; all 10 scanned directories on `web-1` belong to active non-deleted accounts, `not_gone=10`, and `web-2` held 0 directories). Ongoing `mode=reap` sweeps run every 6 hours on both hosts behind the emergency stop flag (`workspace-tree-erasure-reconciler-paused`). Unoverwritten freed-block residue on encrypted LUKS volumes or pre-`2026-12-07` system disks is not measured here and remains governed by ruling D38 (cleared at each host's next server replace).

### 2. Linked serve & audit status (`#13351`, `#12986`) and remaining open items

- **Closed on `2026-12-09`:**
  - `#13351` — closed on merge of PR `#13821` (`knowledge-base/legal/audits/2026-12-09-clo-predispatch-12986.md`, single-use audit spent by run `48387775795`).
  - `#12986` — closed (`issuecomment-7563778713`) after explicit operator-authorized `cf-lb-overlay.yml mode=serve` dispatch (run `48387775795`, GA pool weights `{web-1: 1, web-2: 1}`) and live AC13/T12 verification on `soleur-web-2` (`19:46:36Z`–`19:50:36Z` `agent_sessions_live=1 cc_queries=1`; `19:50:40.628360Z` `relay_hello_window accepted=1 denied=0 suppressed=0`; `host_key resolved=web-1` / `web-2` with no fallback).
  - `#13388` & `#13844` — close on merge of this close-out PR (follow-through probe `scripts/followthroughs/orphan-sweep-reap-13388.sh` + `.test.sh` retired).
- **Unchanged / remaining OPEN:**
  - `#13350` (counsel Q1–Q4 + PA-36 (f)/(g)/(h) re-run), `#13352` (weight-0 request-driven row alert instrument / D32), `#13418` (items 1 & 3 and trigger limb 2 — erasure once a shared workspace's last member leaves), `#13419` (shared-workspace copy), `#13453` (`accept_workspace_invitation` RPC intended-invitee check).
  - Standing `#13351` per-dispatch CLO pre-dispatch audit gate (`scripts/cf-lb-predispatch-audit-check.sh`) for every future `cf-lb-overlay.yml mode=serve` dispatch.
  - Standing D31 external-counsel trigger (before any first arms-length account's data reaches `web-2` or the git-data store) and `2026-12-counsel-review-13311.md` external-counsel Trigger #1.
  - Permanent CLO host-retirement condition: removing any serving web host from `SOLEUR_HOST_ROSTER` requires an Art. 5(2) destruction/decommission record before retirement.
- **Untouched:** `docs/legal/*`, Eleventy mirrors in `plugins/soleur/docs/pages/legal/*`, `LEGAL_DOC_SHAS`, `TC_VERSION` (`2.6.1`), and all prior signed sections of this audit file.

*Recorded 2026-12-09 as the Step 3 Art. 5(2) destruction note for `#13388` (Soleur-as-tenant-zero v1 posture; brand-survival threshold: single-user incident). Draft material for counsel review, not legal advice.*
